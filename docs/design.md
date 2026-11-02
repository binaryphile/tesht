# tesht design

How tesht keeps the promises in [use-cases.md](use-cases.md). This document covers the
run directory and marker, the exit reaper (UC-3) and the consumer survey (UC-4), and
records the Stage C0 feasibility result for a per-test-function cache. Test authoring is
in [tesht.md](tesht.md).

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
those, or its closure names a clock or random variable or calls `tesht.RealEnv`.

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
