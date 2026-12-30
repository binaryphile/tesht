# tesht design

How tesht keeps the promises in [use-cases.md](use-cases.md). This document covers the
run directory and marker, test environment isolation (UC-5), the exit reaper (UC-3) and
the consumer survey (UC-4), and records the Stage C0 feasibility result for a
per-test-function cache. Test authoring is in [tesht.md](tesht.md).

## Run directory and marker

A tesht with no `TESHT_RUN_ID` in its environment is top-level. When `tesht.Main` starts,
a top-level tesht creates `/tmp/tesht.run.XXXXXX` (mode 0700, from `mktemp -d`) and
exports three variables to everything it runs:

| Variable | Value |
|---|---|
| `TESHT_RUN_DIR` | the run directory |
| `TESHT_RUN_ID` | `<boot_id>.<pid>.<starttime>` |
| `TMUX_TMPDIR` | the run directory |

The marker is the literal form `TESHT_RUN_ID=<boot_id>.<pid>.<starttime>`.
`<boot_id>` is `/proc/sys/kernel/random/boot_id` without its dashes, `<pid>` is the
process that created the run (the tesht process, or a shell that sourced tesht and called
`tesht.Main`), and `<starttime>` is field 22 of `/proc/<pid>/stat`, counted from the
fields after the last `)` so a command name holding spaces or parentheses cannot shift
it. Together the three identify one process on one boot. The marker is a contract for
readers outside tesht: loadslot's reclaim (dotfiles UC-45 5b) reads it from a leaked
slot holder's environment to tell whether that holder belongs to a finished run, and
change-scoped selection leaves it out of its cache key. tesht itself never reads another
process's environment and never parses a marker.

`tesht.MktempDir` creates its directories under `$TESHT_RUN_DIR` when that names a
directory, and under `/tmp` otherwise. The run directory path is 21 bytes, so a socket
path such as `$TESHT_RUN_DIR/tmux-1000/default` stays far inside the 107 usable bytes
of `sun_path` even a few directories deeper.

**Nested runs.** A tesht that finds `TESHT_RUN_ID` set and `TESHT_RUN_DIR` naming an
existing directory, not a symlink, owned by the current user and of mode 0700, is
nested: it uses that directory, creates none, changes no trap and never reaps it. The
tesht that owns the directory reaps it. (Under `-p` a nested run's workers still make
and reap subdirectories of their own, which hold only what their own files started.) A test that runs tesht therefore cannot get the
outer run's servers killed early. Anything else is top-level and starts a run of its
own, so `env -i tesht ...` inside a test starts and reaps a separate run.

**`-p` workers.** Each file worker creates `$TESHT_RUN_DIR/w<N>.XXXXXX` (mode 0700) and
exports it as its own `TESHT_RUN_DIR` and `TMUX_TMPDIR`; `TESHT_RUN_ID` stays the run's.
The random suffix keeps two `-p` runs nested in one directory (a test that calls
`tesht.testFiles` itself, say) from sharing a worker directory.

**Sourcing callers.** A shell that sources tesht and calls `tesht.Main` is the creating
process. Before returning, `tesht.Main` reaps and puts `TESHT_RUN_DIR`, `TESHT_RUN_ID`
and `TMUX_TMPDIR` back as they were, so a second call starts a fresh run. Its EXIT
trap stays installed, ahead of the caller's own trap commands, and does nothing once
the run is reaped; it is installed only once per shell.

## Test environment isolation (UC-5)

A test must not inherit the developer's git identity, signing setup or ssh agent. tesht
applies the isolation for every run, top-level or nested, serial, `-j` or `-p`.

There is no switch: no call, option or variable gives a test the caller's values back. A
call to opt in and a variable to turn the isolation off were built and removed before
release, by Ted's decision (event `88a6f081`). A test that needs a git config, an identity,
a signer or an agent sets up its own.

### Run-level variables

`tesht.Main` calls `tesht.isolateEnv` after it has started a run or found it is nested.
The function is driven by one data list, `IsolatedVarsT`, which holds exactly the names the
table below marks isolate. It exports `GIT_CONFIG_GLOBAL=/dev/null` (replaced per test,
below), `GIT_CONFIG_NOSYSTEM=1` and `GIT_TERMINAL_PROMPT=0`, and unsets every other
isolated name, plus every `GIT_CONFIG_KEY_<n>` and `GIT_CONFIG_VALUE_<n>` it finds by
prefix-name expansion (`${!GIT_CONFIG_KEY_@}`, `${!GIT_CONFIG_VALUE_@}`; `compgen` is not
available in every bash build). Each name is unset once for every
scope that can hold it, `${#FUNCNAME[@]}` plus one times: where a sourcing
caller's function has a local of that name, or puts an assignment in front of the
`tesht.Main` call, one `unset` only uncovers the outer variable. The bound also ends the
loop where unsetting never removes the name, as with a nameref. `localvar_unset` is off
for these unsets and put back after them: under it a caller's local stays in place, unset,
and a child process gets the value of the variable behind it. A name the sourcing
shell made readonly cannot be unset: bash says so on stderr, and that value stays.

- Leaving the slots exported after unsetting `GIT_CONFIG_COUNT` would keep a token injected
  that way (`http.extraheader`) in every test and child environment.
- The identity and date variables outrank any config file: an inherited `GIT_AUTHOR_EMAIL`
  beats the generated `user.email`, and an inherited `GIT_AUTHOR_DATE` fixes every
  commit's date. `EMAIL` is git's last-resort address.
- An inherited `GIT_TEMPLATE_DIR` copies a developer's hooks into every repository a test
  inits, and the hook runs on an ordinary unsigned commit.

The runner's own git calls (`tesht.cacheKey`) run after this, so they see no developer
config either.

### The git-environment table

Source: every variable named in the man pages of git 2.56.1 (`man git` section ENVIRONMENT
VARIABLES, plus every other git man page rendered and searched for `GIT_*`, `SSH_ASKPASS`,
`EMAIL` and the proxy variables). Rule: isolate what supplies identity, dates, config,
credentials, a credential prompt, hooks or templates, an external diff program, the
repository a command acts on, or a repository format or behavior knob that is an
environment form of config the generated config masks; pass through what only traces,
selects git's own installation, tunes network transport, or picks an interactive editor or
pager; out of scope is what git sets for its own children or servers, or what is not an
environment input at all.

| Class | Variables | Disposition | Reason |
|---|---|---|---|
| Config sources | `GIT_CONFIG_GLOBAL` | isolate: set per test | the generated config is the only global config a test sees |
| Config sources | `GIT_CONFIG_NOSYSTEM` | isolate: set to 1 | no system config |
| Config sources | `GIT_CONFIG_SYSTEM`, `GIT_CONFIG` | isolate | another system file; `GIT_CONFIG` is the default file of `git config`, so `git config --get user.email` would read the developer's file |
| Config sources | `GIT_CONFIG_PARAMETERS`, `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_<n>`, `GIT_CONFIG_VALUE_<n>` | isolate | command-level config outranks repo config and can carry a token |
| Identity and dates | `GIT_AUTHOR_NAME`, `GIT_AUTHOR_EMAIL`, `GIT_AUTHOR_DATE`, `GIT_COMMITTER_NAME`, `GIT_COMMITTER_EMAIL`, `GIT_COMMITTER_DATE`, `EMAIL` | isolate | the developer's identity, and fixed dates that change every commit a test makes |
| Credentials and prompts | `SSH_AUTH_SOCK`, `GIT_ASKPASS`, `SSH_ASKPASS` | isolate | the agent, and the programs git and ssh run to ask for a credential |
| Credentials and prompts | `GIT_SSL_CERT`, `GIT_SSL_KEY`, `GIT_SSL_CERT_PASSWORD_PROTECTED`, `GIT_PROXY_SSL_CERT`, `GIT_PROXY_SSL_KEY`, `GIT_PROXY_SSL_CERT_PASSWORD_PROTECTED` | isolate | client certificates and keys, and the passphrase prompt for them |
| Credentials and prompts | `GIT_TERMINAL_PROMPT` | isolate: set to 0 | a test fails at once rather than waiting on a terminal credential prompt |
| Hooks, templates, programs | `GIT_TEMPLATE_DIR` | isolate | a template supplies hooks to every new repository |
| Hooks, templates, programs | `GIT_EXTERNAL_DIFF`, `GIT_EXTERNAL_DIFF_TRUST_EXIT_CODE` | isolate | a developer program run inside an ordinary `git diff`, changing its output; the environment form of `diff.external` |
| Repository location | `GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_OBJECT_DIRECTORY`, `GIT_ALTERNATE_OBJECT_DIRECTORIES`, `GIT_COMMON_DIR`, `GIT_NAMESPACE`, `GIT_CEILING_DIRECTORIES`, `GIT_DISCOVERY_ACROSS_FILESYSTEM` | isolate | a run started from a git hook hands these to tests, which then act on the outer repository; `tesht.git` already clears the same set for the cache key |
| Format and behavior | `GIT_DEFAULT_HASH`, `GIT_DEFAULT_REF_FORMAT`, `GIT_REFERENCE_BACKEND`, `GIT_INDEX_VERSION` | isolate | the format of every repository a test makes; environment forms of `init.*` and `index.version` config |
| Format and behavior | `GIT_ATTR_SOURCE`, `GIT_NO_REPLACE_OBJECTS`, `GIT_NOTES_REF`, `GIT_NOTES_DISPLAY_REF`, `GIT_NOTES_REWRITE_REF`, `GIT_NOTES_REWRITE_MODE` | isolate | change what a command reads; environment forms of attribute, replace-ref and notes config |
| Format and behavior | `GIT_LITERAL_PATHSPECS`, `GIT_GLOB_PATHSPECS`, `GIT_NOGLOB_PATHSPECS`, `GIT_ICASE_PATHSPECS`, `GIT_DIFF_OPTS`, `GIT_MERGE_VERBOSITY`, `GIT_MERGE_AUTOEDIT`, `GIT_ADVICE`, `GIT_PRINT_SHA1_ELLIPSIS`, `GIT_OPTIONAL_LOCKS`, `GIT_REF_PARANOIA`, `GIT_COMMIT_GRAPH_PARANOIA`, `GIT_NO_LAZY_FETCH`, `GIT_REFLOG_ACTION`, `GIT_ALLOW_PROTOCOL`, `GIT_PROTOCOL_FROM_USER` | isolate | change what a command matches, does or prints, so a test's result would depend on the developer's shell; the protocol allowlists are environment forms of `protocol.allow` and also decide local `file://` clones and submodules |
| Tracing | `GIT_TRACE`, `GIT_TRACE2` and every `GIT_TRACE_*` and `GIT_TRACE2_*`, `GIT_TRACE_REDACT`, `GIT_FLUSH`, `GIT_PROGRESS_DELAY` | pass through | the developer's deliberate debugging, written only where the developer points it; progress shows only on a terminal |
| Installation | `GIT_EXEC_PATH`, `PATH` | pass through | select git's own programs; unsetting can break a relocated git, and neither carries identity |
| Transport | `GIT_SSH`, `GIT_SSH_COMMAND`, `GIT_SSH_VARIANT` | pass through | ssh transport, which UC-5 names under Escapes |
| Transport | `GIT_PROXY_COMMAND`, `http_proxy`, `https_proxy`, `all_proxy`, `no_proxy`, `GIT_SSL_NO_VERIFY`, `GIT_SSL_CAINFO`, `GIT_SSL_CAPATH`, `GIT_SSL_CIPHER_LIST`, `GIT_SSL_VERSION`, `GIT_SSL_CERT_TYPE`, `GIT_SSL_KEY_TYPE`, `GIT_PROXY_SSL_CAINFO`, every `GIT_HTTP_*`, `GIT_USER_AGENT`, `GIT_CURL_FTP_NO_EPSV` | pass through | network reach, trust and tuning, no identity; a test that goes to the network is network and credential work, the test author's |
| Editors and pager | `GIT_EDITOR`, `GIT_SEQUENCE_EDITOR`, `GIT_PAGER`, `GIT_MAN_VIEWER`, `GIT_MERGETOOL_GUI`, `GIT_GUITOOL` | pass through | `EDITOR`, `VISUAL` and `PAGER` would remain anyway; git pages only to a terminal; a test that opens an editor sets its own (which wins) or is broken either way |
| Not git's, unchanged | `HOME`, `TMUX`, `GNUPGHOME`, `XDG_CONFIG_HOME` | pass through | see Not changed below |
| Set by git or a server | `GIT_DIFF_PATH_COUNTER`, `GIT_DIFF_PATH_TOTAL`, `GIT_PREFIX`, `GIT_PUSH_CERT*`, `GIT_PUSH_NONCE`, `GIT_PUSH_OPTION_*`, `GIT_EXT_SERVICE*`, `GIT_HTTP_EXPORT_ALL`, `GIT_PROJECT_ROOT`, `GIT_PROTOCOL`, `GIT_CVSSERVER_*`, `GIT_SVN_ID`, `GIT_SENDEMAIL_FILE_*`, `GIT_TRANSLOOP_DEBUG`, `GIT_COMMIT` | out of scope | git sets them for its own hooks, filters and helpers, or a server side reads them |
| Not environment inputs | `GIT_AUTHOR_IDENT`, `GIT_COMMITTER_IDENT`, `GIT_DEFAULT_BRANCH`, `GIT_SHELL_PATH`, `GIT_ATTR_GLOBAL`, `GIT_ATTR_SYSTEM`, `GIT_TOKEN`, `GIT_BINDIR`, `GIT_URL`, `GIT_REDIRECT_STDIN`, `GIT_REDIRECT_STDOUT`, `GIT_REDIRECT_STDERR` | out of scope | `git var` output names; names in documentation examples or gitweb config; Windows-only handles |

`IsolatedVarsT` is the exact names of the isolate rows, in table order. The two pattern
entries, `GIT_CONFIG_KEY_<n>` and `GIT_CONFIG_VALUE_<n>`, are
`IsolatedPrefixesT=(GIT_CONFIG_KEY_ GIT_CONFIG_VALUE_)`, expanded by prefix-name
expansion. A test in `tesht_test.bash` reads this table and checks that the isolate rows and
the two lists hold the same entries, so the lists cannot drift from the table. The test
takes the rows whose Disposition cell starts with `isolate` and every backquoted name in
their Variables cell.

### Per-test config

`tesht.test` writes `$TESHT_RUN_DIR/<fail flag name>.gitconfig` with a `printf`
redirection (no fork) inside the run's 0700 directory, which top-level runs make and
nested runs and `-j` workers inherit. It keeps the caller's umask: a `umask` call would
persist into every test body. A global git config can run programs (`core.fsmonitor`,
`core.pager`, `core.sshCommand`, credential helpers), so unlike the touched sentinels its
integrity matters, and it does not go in world-writable `/tmp`. When `TESHT_RUN_DIR` does
not pass the nested-run test (a directory, not a symlink, owned by the user, mode 0700), as
for a top-level run that could not make one, tesht falls back to
`mktemp /tmp/tesht.gitconfig.XXXXXX` (exclusive create, mode 0600; one fork on this path
only). The residual risk on the fallback path is that another process of the same user can
write the file, which it could do to the developer's own config too.

The test's subshell exports `GIT_CONFIG_GLOBAL` as that path before it evaluates the test
source, and tesht removes the file with the other sentinels. The file holds:

```text
[user]
name = Test
email = test@example.com
[commit]
gpgsign = false
[tag]
gpgsign = false
[core]
excludesFile = /dev/null
attributesFile = /dev/null
[init]
defaultBranch = main
```

The two `/dev/null` paths stop git's default XDG `ignore` and `attributes` files, which git
reads whenever those keys are unset. A repo's own `.gitignore`, `.gitattributes` and local
config still apply. Every test, including each `-j` worker's and each nested run's, has its
own writable copy, so a `git config --global` write stays in that test. If the write fails,
tesht reports the test FATAL with a one-line reason and skips its body: a failed write costs
availability, loudly, and never runs a test without isolation.

A test stays in control: anything the test or its file sets after the export wins, and so
does repo-local config. A file's top-level code runs after the export too, because
`tesht.test` evaluates the whole file text inside each test's subshell, so a file-wide pin
such as `export GIT_CONFIG_GLOBAL=/dev/null` applies to every test of that file.

### Nested runs

A nested run isolates its tests in the same way, whether it is a separate tesht process or
a `tesht.Main` call inside a test. Each of its tests gets a config file of its own. The
outer test's own config and settings are in place again when the nested run returns: a
separate process cannot change them, and `tesht.Main` restores them as for any caller that
sourced tesht.

### Sourcing callers

On entry `tesht.Main` records the isolated variables (the slot names found by prefix-name
expansion included), one restore line each:

| On entry | Restore line |
|---|---|
| exported | `export NAME=<@Q value>` |
| set, not exported | `export -n NAME; NAME=<@Q value>` |
| unset | `unset NAME` |

A plain assignment keeps an export attribute the isolation added, hence `export -n`. The
run directory's own restore list exports every set variable, so this list does not reuse
its form. Before returning, `tesht.Main` puts them back byte for byte, export attribute
included, and unsets any slot that was not there on entry, for top-level and nested runs
alike. One case is out of reach: when the caller is a function with a local of an isolated
name, the function sees its value again, but as a global variable, which keeps that value
after the function returns.

The lines live in an array local to `tesht.Main` that is never exported and never written
to disk, so a run killed with KILL leaves nothing behind. No child process inherits it. A
test body can read it, because each test runs in a `( ... )` subshell of the tesht process;
that is in-process code, the test author's own act. So a value such as the agent socket
path, or a token carried in `GIT_CONFIG_PARAMETERS` or a `GIT_CONFIG_VALUE_<n>`, is in no
test's or child's environment.

### Trace and set -u rule

Two units handle the caller's values: `tesht.saveEnv` and `tesht.restoreEnv`, which
`tesht.Main` calls on entry and before it returns. Each starts with
`{ local -; set +xv; } 2>/dev/null`, and `local -` puts the caller's options back when it
returns, so neither `tesht -x` nor a sourcing caller's `set -x` or `set -v` prints a value
(under `set -v`, bash prints each line it evaluates, the restore lines among them).
`tesht.saveEnv` tests a name with `[[ -v $NAME ]]` before reading it, so a sourcing caller
under `set -u` is safe.

`tesht.isolateEnv` only unsets names and exports fixed values, so it needs no guard. Nor
does anything else that touches the mechanism: `tesht.test` writes only the Test identity,
the run directory's restore list covers only its own variables, and `tesht.cacheKey` runs
after the isolation and reads no isolated name. `IsolatedVarsT` holds names only, and
`tesht.git` names the repository-location variables only to clear them.

### Cache key

`tesht.git` adds `-c core.excludesFile=/dev/null -c core.attributesFile=/dev/null`, so
neither the developer's global nor XDG ignore and attributes files reach the key. The
untracked listing is then a superset of what any test's git ignores (a repo-local
`core.excludesFile` can only hide more from a test), so extra files mean more misses, never
a stale hit.

What a test reads after an escape (below) is outside the key, so a file with such a test
can replay a stale pass. A dotfiles test that uses `env -i` is one case. Its author runs it
without `--cache`, or names the input in `TESHT_CACHE_KEY`.

### Escape classes

These stay the test author's. tesht claims no protection against any of them.

| Escape | Mechanism |
|---|---|
| `env -i`, or a login or interactive shell a test starts | `env -i` drops tesht's exports, so git falls back to the files under `HOME`; the shell reads the developer's profile, which can export the agent socket and git settings again |
| an inherited `BASH_ENV`, or an exported function or a program on `PATH` that stands in for a command (`git`) | tesht passes all three through: every bash script a test starts reads the file `BASH_ENV` names, which can export the agent socket or an identity again, and a stand-in for `git` can do anything the real one does |
| a test's own `GIT_CONFIG_GLOBAL`, or unsetting it | the variable is what masks the other global files: set, git reads the file it names; unset, git reads `$HOME/.gitconfig` and the XDG config again, signing included |
| a process started through a service already running (`systemd-run --user`, a tmux server older than the run) | the service, not the test, is the parent, so the process gets the service's environment, which may hold `SSH_AUTH_SOCK` |
| ssh transport | ssh uses an `IdentityAgent` named in its client config whatever `SSH_AUTH_SOCK` holds; `GIT_SSH_COMMAND` and `GIT_SSH` pass through and can name one too |
| an agent socket found without `SSH_AUTH_SOCK` | the socket is a file at a path; clearing the variable does not remove it |
| signing a test sets up itself (a key, `-S`, a repo-local `gpg.ssh.program`, gpg through `GNUPGHOME`) | repo config and command flags outrank the generated config |
| a direct call to a signer or credential tool (`op-ssh-sign`, `op`, `ssh-keygen`), or a credential file read under the real `HOME` | git's config is not involved, and `HOME` stays |
| the variables the table above passes through | tracing, `GIT_EXEC_PATH`, transport, editors and pagers reach the test as the caller set them |
| reading what tesht holds | the restore lines are in the memory a test's subshell copies; `/proc/<pid>/environ` of the tesht process shows the environment it started with, which clearing a variable does not change |

A test that fakes `HOME` and expects git to read `$HOME/.gitconfig` sets
`export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"`, which reads that file and no XDG file, or
`/dev/null` when it expects no config at all. Unsetting `GIT_CONFIG_GLOBAL` is not the
remedy: wherever `XDG_CONFIG_HOME` is exported, git then reads the developer's XDG config,
and `--cache` cannot see it.

### Not changed

`TMUX`, `HOME` and `GNUPGHOME` stay: signing is off, so no gpg or ssh signer is reached
through them by default. `GIT_SSH_COMMAND` and `GIT_SSH` drive ssh transport, not signing,
and stay like the ssh client config, because tests drive ssh through their own fixtures.
`XDG_CONFIG_HOME` stays too: a set `GIT_CONFIG_GLOBAL` already masks the XDG git config.

## Exit reaper

### When it runs

- A top-level run reaps its directory after its files finish and before it prints its
  result lines, so anything the reaper prints comes before the tally, which stays the
  last line.
- A top-level run also installs an EXIT trap that reaps if that has not happened yet. It
  runs only in the creating process (it compares `$BASHPID`), because test subshells see
  the trap through `tesht.Defer`'s `trap -p`. A sourcing caller's existing EXIT trap is
  kept and runs after the reap, with the exit status unchanged: the trap calls
  `tesht.exitReap && :`, which hands a non-zero status on without tripping `set -e`
  inside the trap.
- Serially, INT, TERM and HUP exit through that trap. tesht sets no trap of its own for
  them: bash runs the EXIT trap when an untrapped fatal signal arrives and then exits
  with 128 plus the signal number. TERM and HUP act at once, even while a test is
  running in the foreground. INT acts at once when the foreground test dies of it too,
  as with Ctrl-C at a terminal, which signals the whole foreground group. An INT sent
  to the tesht process alone waits for the running test: bash waits for a foreground
  child and exits on INT only if the child died of it. A trap for the signal would
  instead wait for the running test to end in every case.
- Under `-p`, `tesht.testFiles` traps INT, TERM and HUP while its workers run. The trap
  stops each worker's process group (TERM, up to 2 s, then KILL) and calls `exit` with
  128 plus the signal number, which runs the same EXIT trap. The workers are gone before
  the reap reads `/proc/net/unix`, so no worker test can start a server after the scan.
  The one residual is a server that a killed `tmux` client had already forked but that
  had not yet bound its socket.
- A `-p` worker reaps its own subdirectory after its file finishes and before it writes
  its counts, appending anything it prints to that file's buffered stderr. A worker that
  was killed before it could reap is covered by the top-level reap, which takes in every
  subdirectory.
- A nested tesht never reaps the directory it was given.

### What it signals

The reap of a directory `D`:

1. Read `/proc/net/unix` and keep each listening socket (flags `00010000`) whose path
   starts with `D/`. A socket stays listed after its file is deleted, so servers whose
   `tesht.MktempDir` directory was already removed are still found.
2. If there is none, skip to step 6. Otherwise list the processes the user owns and read
   their `fd` links, keeping every holder of each socket's inode.
3. A holder whose `comm` is `tmux: server` is a target. Record its pid and start time.
4. Send TERM to each target, re-reading its start time and its fd links just before
   the signal and skipping it if the pid now belongs to another process or no longer
   holds the socket's inode. Poll every 0.1 s until every target is gone (no `/proc`
   entry, a different start time, or a zombie) or `TESHT_REAP_GRACE` seconds pass
   (default 2). Then send KILL to each target that still holds the same socket inode,
   re-reading its start time again just before the signal.
5. For each socket with no tmux server holding it, print one line on stderr and signal
   nothing: `tesht: left running: <path relative to D> held by <pid>(<comm>)`, listing
   every holder, or `holder unknown` when no readable process holds it. Control
   characters in the path or `comm` print as `?`.
6. Remove `D`, but only when its path has the exact shape tesht creates:
   `/tmp/tesht.run.` and six letters or digits, then any number of
   `/w<N>.` plus six letters or digits for worker subdirectories. The reap refuses
   any other path, so a path holding `..` never reaches `rm -rf`.

Only the socket path, the fd links, `comm` and the start time are read; never a
process's environment or command line, and nothing is written outside `D`.

**Residual window.** The start-time re-read narrows pid reuse but cannot close it: a
target can exit between the re-read and `kill`, and its pid can be reused in that gap.
Ordinary pid wrap-around that fast is not a practical risk; a process running as the same
user could fork into the gap on purpose, but such a process can already signal every
process of that user directly. Bash has no pidfd, which would close the window.

### The TMUX decision

tesht leaves `TMUX` alone. A test run from inside a tmux session inherits `TMUX`, and a
bare `tmux` command then talks to the server `TMUX` names, ignoring `TMUX_TMPDIR`. That
server is the operator's own, outside the run directory, so it is never signalled.
Unsetting `TMUX` for tests would change which server consumers' tests reach, so tesht
documents the case instead. A test that wants a private server unsets `TMUX` or passes
`-L` or `-S`.

### Escape classes

The reaper cannot see these, and they stay the test author's to clean up:

- a server reached through `TMUX` (above);
- a server on a socket outside the run directory (`-S /elsewhere/sock`, or a test that
  sets its own `TMUX_TMPDIR` or runs under `env -i`);
- a server started outside tesht's process tree, for example under `systemd-run --user`;
- any process that holds no socket inside the run directory;
- a tmux server that closes its listening socket after TERM but does not exit: KILL goes
  only to a process that still holds the socket, so such a server keeps running.

Non-tmux holders of a socket inside the run directory are named but never signalled.

## Consumer survey

`scripts/consumer-survey` answers one question before a tesht change reaches the live
tree: does any consumer suite turn red or change a verdict under the new tesht?

**Discovery.** Main checkouts (a `.git` directory, so linked worktrees are left out)
under `~/projects`, `~/icarus`, `~/dotfiles` and `~/digi`, up to three levels deep, whose
HEAD holds a `*_test.bash` file containing `tesht.`. `--root DIR` replaces the list.

**One pass.** For each repository, at its recorded HEAD in a detached temporary worktree
(created with hooks disabled, removed afterwards), the survey runs
`<tesht> -p 2 <test files>` from the worktree root, with `TMUX`, `TMUX_PANE`,
`TMUX_TMPDIR`, `TESHT_RUN_ID` and `TESHT_RUN_DIR` removed from its environment (so each
suite is a top-level run with private sockets, whatever shell launched the survey), where the test files are the
`*_test.bash` files that contain `tesht.` (a file that never calls tesht, such as a
standalone script's own self-test, is left out), one repository per
`loadslot run --wait 0` admission, the same way for every tesht. The admission's own
process holds the slot; the suite runs with the slot's file descriptor closed and
`LOADSLOT_HELD` unset, so a process a suite leaves running (a tmux server under the
current tesht) cannot keep the slot after the admission ends. Each suite has a time
limit, `--timeout SECS` (default 3600).

**The record.** `--out NAME` is written under
`${XDG_STATE_HOME:-~/.local/state}/tandem/survey/` (directory 0700, files 0600). It
holds `key=value` header lines (`head=<sha>` of the tesht that ran, its path and
sha256), one `repo` line per repository (path, HEAD, pass, skip and fail counts, exit
status, wall and CPU seconds, and tmux servers that appeared and outlived the suite;
that count takes in any of the user's tmux servers, so it is an upper bound),
one `test` line per test name with its verdict, and `key=value` summary lines. Test
output is never recorded. A name that repeats in one suite gets a `#2`, `#3` suffix in
output order, which `-p` keeps stable.

**Comparing.** `--baseline FILE` makes the pass a comparison. A repository whose HEAD
moved since the baseline is re-run with the baseline tesht at its current HEAD, so both
sides ran the same commit; the baseline tesht is the file the baseline names if its
sha256 still matches, else its blob at the baseline's `head=`. Candidates per test:

- a new red: FAIL or FATAL now, PASS, SKIP or missing in the baseline;
- a fix: FAIL or FATAL in the baseline, PASS now;
- a verdict change: any other difference;
- a suite whose exit status went from 0 to non-zero with no test-level difference.

The confirm rule: each repository with candidates is re-run once under each tesht,
limited with `--run` to the candidates' test functions (the whole suite for a suite-level
candidate). A candidate, a fix included, counts only if it reproduces under the new
tesht and not under the baseline; otherwise it is flaky. The summary lines are
`new_reds=`, `verdict_changes=`, `fixed=` (confirmed fixes), `flaky=`,
`cpu_regressions=` (CPU above 1.25 times the
baseline plus 10 s, at the same commit) and `slot_hours=`, the summed wall time of
every admission of the pass, re-runs included. The command prints the summary lines,
the record's path and its sha256 on stdout; test names stay in the file.

**Canary.** `--canary` runs two fixture repositories from `scripts/testdata/` through a
baseline pass and a comparison pass in a scratch state directory, without loadslot. The
new tesht is a wrapper that sets `SURVEY_CANARY_NEW=1`, under which one fixture test
turns red, one turns a pass into a skip, one fails only on its first run, and one that
fails under the baseline passes. The canary must print `new_reds=1`, `verdict_changes=1`,
`fixed=1` and `flaky=1`.

### Around the survey

UC-4 needs more than `scripts/consumer-survey` does by itself. A wrapper supplies the
settings and a stand-in signer, and a logging `git` finds tests that go silent. Neither is
part of the script: both are kept beside the survey's records, and are saved in the
project's notebook at closeout.

**The frozen version** (step 1) is named by commit and by the sha256 of `tesht`. Every
record carries that sha256, and a record with another one counts for nothing.

**Settings** (step 2). Both halves, old tesht and new, run inside one sandbox wrapper, so
their settings cannot differ. The settings themselves can hide a break. A fixture with three
planted breaks was surveyed four ways:

| Setting | Planted breaks reported |
|---|---|
| `GIT_CONFIG_GLOBAL` exported | 0 of 3 |
| Signing turned off through `GIT_CONFIG_COUNT` | 1 of 3 |
| Both unset, `SSH_AUTH_SOCK` unset | 2 of 3 |
| Both unset, `SSH_AUTH_SOCK` at its usual path, which is masked | 3 of 3 |

The last row is the rule: change no variable the runner itself changes, and mask what lies
behind it. The mask puts empty directories over `~/.1password` and `~/.ssh/agent`, and a
stand-in over every `op-ssh-sign`. It covers only those paths: a test that starts a user
service (`systemd-run --user`) still reaches the real signer and agent.

**The stand-in signer** records the call, writes a fake signature and succeeds, so a test
that signs is green in the old half and can turn red in the new one. Each half has its own
record of calls.

**Verdicts and counts** (step 3). The survey reports a pass that became a skip, and a test
that is missing, as verdict changes; both are settled like a new red. A root that does not
exist, and a suite that runs out of time in both halves, report no difference at all. So a
survey counts only if every record names the repositories expected and no suite ended on its
time limit.

**Tests red in both halves** (2a). They are run once more under each version, and their
failure text is compared after times, temp paths and hashes are removed. That rerun leaves
the logging `git` off, because the logger can itself fail a test in both halves. A test
whose text or verdict differs is settled like a new red.

**The logging `git`** (step 4) finds tests that fake a home, and so can go on passing while
they test nothing. It is a `git` first on `PATH` in both halves that runs the real one. It
logs a call when the test has faked `HOME` or `XDG_CONFIG_HOME` and left
`GIT_CONFIG_GLOBAL` to tesht, so no list of files is needed. A logged read is asked a second
time against the fake home's own config:

| Mark | Meaning | To settle |
|---|---|---|
| `same` | the answer and exit status match, so tesht's config made no difference to that call | nothing |
| `plain` | the call cannot be asked twice, and the fake home holds no git config | nothing |
| `differs` | the two answers do not match | break the code the test guards and see the test fail (4a) |
| `write`, `nested` | the call cannot be asked twice, or came from inside another git call, and the fake home holds a git config | as for `differs` |

Three rules keep the logger from running away. Without them, a test's own `git` stub and the
logger called each other until the host ran out of processes:

- the real git is a fixed absolute path, never looked up;
- a nested call goes straight to the real git;
- each half runs in a systemd scope with a limit on its processes (`TasksMax`).

**What it cannot see:**

- git called by absolute path, from a git hook, or after the test resets `PATH`;
- a script under test that sets its own `GIT_CONFIG_GLOBAL` (dotfiles `nas-mirror-sync`);
- a test asserting that a signer, agent or identity is absent without planting one, which
  goes silent because the developer's own is no longer there. Such tests are found by
  searching the suites, and settled as in 4a.

**Records.** The survey's own record holds test names, verdicts and times, and is kept. The
signer record, the `git` log (arguments, which can hold names and URLs) and the failure
texts sit in directories closed to other Unix users, though not to other processes of this
one. They are deleted at closeout.

**Delivery to Owners** (step 5). The branch is pushed. The request names the commit, the
sha256 of the old and the new `tesht`, and this section, and carries the wrapper and the
logging `git`. The Owners' report names both sha256s and the settings, and says how each
difference and each marked test was settled.

## Stage C0 result

Stage C0 measured, before any cache code exists, whether a result cache keyed per test
function could pay off on two consumer suites: era's `bin` tests and cascadia's `bin`
tests. Both repositories are private, so this section carries aggregates only. The
harness is in `scripts/c0-spike/` (its README has the reproduction command). Measured
2026-11-01 and 2026-11-02 with tesht 0.17.

**The go rule.** Build the per-function cache only if (a)+(b), the lenient cacheable
share, is at least 70% on each suite, and (d), the median per-commit selected share
over the last 40 era commits, is at most 10%. Otherwise stop. The result goes to the
operator as `inconclusive`, with options to widen the sample, stop, re-scope to file
granularity, or go, when any of these holds:

- a suite's file-level bootstrap 90% interval straddles 70%;
- the lenient share reaches 70% but the static-resolution share or the strict share
  does not;
- a suite's excluded (failing or skipped) functions exceed 20% of its functions;
- (d)'s median lies within the re-trace divergence of 10%;
- fewer than 10 of the 40 commits select any sampled function.

Decision: **stop**, by the operator on 2026-11-02. The mechanical reading was
inconclusive (era bootstrap interval straddles 70%, era excluded share 23.6%, 9 of 40
commits select any sampled function), and on the point estimates the rule reads
`stop`: neither suite reaches 70%. Cascadia's upper bounds (47.2% function-weighted,
67.8% file-weighted) stay under 70%, so a wider era sample could not change the
outcome. Most uncacheable functions are disqualified by process-inspection and runtime
start-up reads of `/proc` and `/sys`, and by connects to servers the tests start
themselves; a future attempt would need a key that treats such reads as stable, and it
would still have to clear 70% with start-up probes ignored (63.6% era, 46.4% cascadia
here). No per-function cache is built.

### Sample and run

- **Sample.** 10 files per suite, drawn with
  `shuf -n 10 --random-source=<(yes c0-3202dd84)` over the sorted `bin/*_test.bash`
  list (66 files in era, 33 in cascadia). Each test function in a sampled file is one
  unit. Both suites were cloned (`--no-hardlinks`) at their local `main` heads.
- **Trace.** Each file ran once under the current tesht inside
  `strace -f --seccomp-bpf` (file, process and network syscalls), with xtrace exported
  to every bash through the environment. Syscalls and calls were attributed to a test
  by process ancestry from its test subshell.
- **Substitutions.** One per suite: a file that hit the 10-minute limit was replaced by
  the next file in the seeded order.
- **Budget.** 3,809 s of traced time against the 7,200 s allowance: era 1,173 s,
  cascadia 2,039 s, the two re-traces 597 s. The two files that reached the 600 s limit were the ones
replaced.

| | era | cascadia |
|---|---|---|
| Test functions | 144 | 259 |
| Passing under trace | 110 | 220 |
| Failing under trace (excluded) | 34 (23.6%) | 39 (15.1%) |
| Skipped | 0 | 0 |

All 73 functions that failed under trace passed when re-run untraced with `--run` on
the same clones. Tracing itself caused the failures (the cause per function was not
examined), so they say nothing about the suites. The plan excludes them
from the denominators all the same, and the era exclusion share is one of the
inconclusive triggers. Counting them as passing, classified from their traced inputs,
moves the lenient share to 50.7% (era) and 33.2% (cascadia).

### (a) Closure resolution

The share of passing functions whose reachable function set can be found by static
analysis of `declare -f` text, and the share once the calls observed by xtrace are
added:

| | era | cascadia |
|---|---|---|
| Static | 62.7% (69/110) | 28.6% (63/220) |
| Observed | 100% (110/110) | 100% (220/220) |

Static resolution fails on calls through expansions in command position, dispatchers
given an expansion, `eval` of an expansion, `FUNCNAME` and function listings. Every
traced function had complete xtrace coverage, so the observed closure resolved
everything; a key that relies on it inherits the trace's coverage.

### (b) Cacheable share

A passing function is uncacheable when its process tree reads, stats or executes
anything under `/proc` (other than its own pids), `/sys`, `/run` or `/tmp` outside the
run directory and paths it created first, connects to anything but a Unix socket inside
those, or its closure names a clock or random variable or calls `tesht.RealEnv` (a marker
the spike looked for; tesht defines no such function).

| | era | cascadia |
|---|---|---|
| Lenient, function-weighted | 47.3% (52/110) | 31.8% (70/220) |
| 90% interval | 37.1% - 76.5% | 20.6% - 47.2% |
| Lenient, file-weighted | 47.1% | 47.1% |
| 90% interval | 22.4% - 72.9% | 28.2% - 67.8% |
| Static resolution instead of observed | 30.0% (33/110), file 44.2% | 14.5% (32/220), file 27.2% |
| Strict, the tests' own calls | 36.4% (40/110), file 40.6% | 25.0% (55/220), file 34.8% |
| Strict, any caller | 5.5% (6/110), file 11.3% | 0% (0/220), file 0% |
| Library-init reads ignored | 63.6% (70/110), file 69.7% | 46.4% (102/220), file 61.2% |

Intervals come from a file-level bootstrap: files resampled with replacement, 1,000
draws, fixed seed. Per-file lenient shares, sorted: era
0, 0, 0, 0, 41, 83, 100, 100, 100% (nine files with a passing function); cascadia
0, 0, 7, 17, 41, 54, 60, 92, 100, 100%.

Reasons among uncacheable passing functions (a function can have several): `/proc`
reads 52 in era and 138 in cascadia, `/sys` 44 and 134, network connects 5 and 44,
`/tmp` reads 12 and 12, `/run` 0 and 26, clock or random variables 5 and 1. Most `/proc`
and `/sys` reads are process inspection and runtime start-up probes (cgroup, CPU count,
SELinux). Ignoring the start-up probes, which are the same for every test on a host,
still leaves both suites under 70%.

**Strict share.** The strict share also counts an exec of `date`, `uuidgen`, `shuf` or
`mktemp`, or a read of `/dev/urandom` or `/dev/random`, as uncacheable. The decision
counts such functions as cacheable, as if the dependency were injected. Twelve era
functions and fifteen cascadia functions are uncacheable only under the strict share.
Every one of their hits is a `mktemp` (five call sites in all, each creating a fresh
temporary file or directory); none is a clock or `/dev/urandom` read. "Any
caller" also counts `mktemp` calls made by tesht itself (`tesht.MktempDir`), which every
test using a temporary directory makes, so it is not a fair measure of the tests. Until
those call sites are fixed, C1 must treat a traced exec of `date`, `uuidgen`, `shuf` or
`mktemp`, or a read of `/dev/urandom` or `/dev/random`, as uncacheable.

### (c) Cross-session key drift

Not measured. The first snapshot (variable names and value hashes, tool paths and
hashes) was taken in the measuring session. The second was to come from a headless
session started in another project, but an operator-side guard on unapproved project
instruction files blocked its shell call. (c) was never a decision input, so the C1
allowlist corrections it would have produced remain open.

### (d) History replay

Era only, as approved. For each of the last 40 first-parent commits, a passing sampled
function is selected if the commit changes a file its trace read or executed, a function
in its closure, or the top level of a file its test file sources. HEAD traces stand in
for each commit's inputs.

| Per-commit share | Median | p75 | Max |
|---|---|---|---|
| Selected / passing (decision, n=110) | 0% | 0% | 64.5% |
| Selected / cacheable (n=52) | 0% | 0% | 51.9% |
| Run share: selected plus uncacheable / passing | 52.7% | 52.7% | 77.3% |
| Files selected / files with a passing function (n=9) | 0% | 0% | 33.3% |
| Files run / files with a passing function | 66.7% | 66.7% | 66.7% |

The decision share leaves out functions that always run because they are uncacheable,
so the real run share is the higher figure. 9 of the 40 commits select any sampled
function: 7 select one or two functions, and 2 select 71 of 110. No commit touched a
path absent at HEAD. No file needed the whole-file fallback.

**Re-trace divergence: 0 points.** The two sampled files whose HEAD read sets intersect
the most paths changed in the window were traced again at `HEAD~20`. Substituting
either older trace changed no commit's selected share. In the older trace of the larger
file, 30 more functions classify as uncacheable. That comes from the harness layout,
not the suite: the older checkout was a linked worktree whose git metadata sits under
the main clone, outside the checkout, in `/tmp`.

Cascadia has no (d), so a `go` would leave its selection rate unvalidated for C1.

### Harness deviations and caveats

- xtrace goes to descriptor 199 instead of 9, since several tools under test take
  `flock 9`. strace runs with `-q`, not `-qq`.
- Each era file ran against its own fresh ephemeral server, as the suite's harness
  expects. Connections to it count as uncacheable network connects.
- Not counted as `/tmp` reads: paths inside the clone and the directories above it
  (the clones lived under `/tmp`), and tesht's own per-test fail-flag sentinels.
  tesht's own functions are opaque to the closure analysis.
- One harness defect was found and fixed during the spike: the aggregator split its
  tab-separated input on spaces, which miscounted functions with more than one
  unresolvable site. A canary check now covers it, and every figure here comes from
  the fixed version.
- Canary: a fixture file and a fixture repository with known answers for every measure
  pass all 40 checks. Run against deliberately wrong expectations, each measure
  (closure, cacheability, strict, attribution, drift, replay, aggregation) fails once.
- Ten files per suite is a small sample. The era interval is wide (37% - 77%) because
  a single file carries two thirds of its passing functions.
