# tesht design

How tesht keeps the promises in [use-cases.md](use-cases.md). This document covers the
run directory and marker, the exit reaper (UC-3) and the consumer survey (UC-4). Test
authoring is in [tesht.md](tesht.md).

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
