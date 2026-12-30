---
applies-to: ["**/*_test.bash"]
scope: global
summary: "Tesht table-driven bash test framework — test_* discovery, table-driven pattern, tesht.Run/Inherit, sourcing-test guard."
---

# tesht

Tesht is the table-driven testing framework for bash scripts in this user's
ecosystem. Use it whenever you write or modify bash code that needs tests.
The `tesht` binary is on PATH; tests live in `*_test.bash` files alongside
the script under test.

## Invocation

```bash
tesht                              # run all test_* in *_test.bash files in cwd
tesht my_test.bash                 # run tests in one file
tesht foo_test.bash bar_test.bash  # multiple files
tesht scripts/                     # all *_test.bash in scripts/ (shallow)
tesht --run TestMyFunction         # filter test names by regex (any file)
tesht my_test.bash --run TestFoo   # file + name filter
tesht --run=TestFoo my_test.bash   # equals-syntax variant
tesht -j 4 my_test.bash            # run up to 4 tests concurrently within the file
tesht -j "$(nproc)"                # one worker per CPU
tesht -p 4 dir/                    # run up to 4 test files at once
tesht -x                           # trace mode for debugging
```

**`-x`/`--trace` security note**: enables `set -x` for the rest of script
execution (not scoped to tesht's internals) — subsequent commands,
including the test file's own body, print fully-expanded argv to stderr.
Don't pipe/log traced output somewhere persistent or credential-shaped
argv can leak. Full warning: README.md.

Positional args are test files or directories; `--run REGEXP` filters test names via bash native regex (`=~`). Empty regex matches every test. The flag accepts both `--run REGEXP` and `--run=REGEXP`. Options use POSIX/GNU syntax and may come before or after the files.

**Changed flags.** The Go-style spellings are no longer accepted and exit 2 with a pointer to the replacement:

| Old | Use instead |
|---|---|
| `-run REGEXP`, `-run=REGEXP` | `--run REGEXP`, `--run=REGEXP` |
| bare `-j` (meaning all CPUs) | `-j "$(nproc)"` |
| `-j=N` | `-j N`, `-jN`, `--jobs N` or `--jobs=N` |

Directory args expand to `*_test.bash` files at one level deep (shallow; non-recursive). An empty directory errors. For nested test trees, pass an explicit glob (e.g. `tesht path/**/*_test.bash` with `shopt -s globstar`); built-in recursive discovery is deferred until a real use case surfaces.

## Within-file parallelism: `-j N` (#37833)

`-j N` (also `-jN`, `--jobs N`, `--jobs=N`) runs up to N tests concurrently
**within each file**. N is required. Default (`-j` absent or `-j 1`) is serial.
For one worker per CPU, pass `-j "$(nproc)"`.

Each test still runs inside its own subshell (per "Subshell isolation"
below), and each worker captures its own stdout+stderr to a per-test buffer
plus a per-test counter file (`TestCountT`/`PassCountT`/`failed` deltas).
After all workers in a file complete, the parent serializes the buffers in
source-file order and accumulates the counters. The printed output and
pass/fail totals therefore match the serial path exactly; only wall-clock
changes.

Composition with cross-file parallelism (e.g. agent-orchestration's `bin/mk
test --parallel=N`, which fans out files across N tesht invocations): the
two axes compose multiplicatively. A `bin/mk test --parallel=4` that
internally runs `tesht -j 4 …` gets up to 16-way concurrency: 4 files
running × 4 tests-per-file.

Caveats:

- **Tests must be isolated.** Per-test `tesht.MktempDir` is the standard
  pattern. Tests that mutate shared filesystem state outside a temp dir, or
  that depend on global mutables across tests, may surface flakes under
  `-j N` that did not appear serial. Run a flaky test under `--run` to
  reproduce; fix isolation at the source — do not lower N to hide it.
- **No cross-test output ordering guarantee during execution.** The parent
  re-serializes output in source-file order after all workers finish, so
  end-of-file output looks the same as serial. There is no "live" streaming
  per test under `-j N > 1` because each test's stdout is buffered until the
  whole file completes.
- **Stable exit codes.** A failure in any worker propagates to the file's
  `failed` flag and to `tesht.Main`'s overall exit code, same as serial.

## Cross-file parallelism: `-p N`

`-p N` (also `-pN`, `--file-jobs N`, `--file-jobs=N`) runs up to N test files
at once; the default is serial. Each file runs in a worker that buffers its
stdout, stderr and counts; the parent replays them in argument order, so
results, totals and exit code match the serial run. `-p` and `-j` compose:
`tesht -p 4 -j 4 dir/` keeps up to 16 tests in flight. Ctrl-C stops the
workers.

Caveats: files must be isolated from each other (no fixed paths outside a temp
dir, no fixed ports, no functions one file leaves for the next); output appears
only when all files finish (with more than one file), each file's stderr after
its stdout; workers read stdin from `/dev/null`; tests asserting on elapsed time
see more host load. Each worker runs in its own process group: Ctrl-C or TERM
to tesht stops the workers and everything they started, but `kill -KILL` to
tesht cannot, and a daemon that left its group and parent is out of reach.
Because that group is not the terminal's foreground group, a test that reads
from or configures the controlling terminal (`/dev/tty`, `stty`) stops under
`-p`; run such files serially. A sourcing caller's own background jobs neither
take worker slots nor delay the result.

## Result caching: `--cache`

With `--cache`, tesht stores each fully passing file's results and, when nothing
the file could read has changed, replays them instead of running it, marked
`--- CACHED <file>`. The key covers the tesht binary, bash's version, the
working directory, the file, its git repo's HEAD, index, tracked changes and
untracked files, `-j`, `--run`, `TESHT_NO_SKIP` and `TESHT_CACHE_KEY`; the key
is checked again after the run, so a file edited mid-run is not stored.
Failures are never stored, nor is a file in which `tesht.RealEnv` ran. `-x`,
`TESHT_NO_ISOLATE=1` and a cache path holding a `:` or a newline always run.
Entries live, private to you, in `${XDG_CACHE_HOME:-~/.cache}/tesht/` and
accumulate; delete it to start over.

Caching is opt-in because the key cannot see what a test reads outside the
repo's tracked and untracked files: ignored files (build outputs, `.env`), a
server, the network, tools on PATH, environment variables other than the keyed
ones (`CI`, `LANG`, your project's own). Pass those in `TESHT_CACHE_KEY` (for
example, tool versions), or leave `--cache` off for such suites. A file outside
any git work tree, or next to an untracked nested repo, runs uncached, with a
warning. Under `--cache` a file's output
appears when it finishes, run or replayed. Also outside the key: edits inside an
already dirty submodule, paths marked assume-unchanged or skip-worktree,
edits a clean filter hides, tracked mode changes under `core.fileMode=false`,
and empty untracked directories.
Skipped tests are stored like passes, though a skip's reason may lie outside
the key. A symlinked test file is keyed by its target's repo. Touching a
tracked file without changing it can cause a miss, never a stale hit.

## Processes a run leaves behind

A run exports `TESHT_RUN_ID` and a private `TESHT_RUN_DIR`, also its `TMUX_TMPDIR`
and `tesht.MktempDir` base. At exit tesht ends tmux servers listening there (grace
`TESHT_REAP_GRACE`), names other holders, spares a `TMUX` server. See docs/design.md.

## Test discovery

Test files end in `_test.bash`. Test functions are named `test_*`. Tesht
picks them up automatically.

## Two patterns

**Single test** -- one case:

```bash
test_doThing() {
  ## arrange
  local input='foo' want='bar'

  ## act
  local got
  got=$(doThing "$input")

  ## assert
  tesht.AssertGot "$got" "$want"
}
```

**Table-driven** -- multiple cases sharing a body:

```bash
test_doThing() {
  local -A case1=([name]='basic'  [input]='foo' [want]='bar')
  local -A case2=([name]='edge'   [input]=''    [want]='')

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"
    local got
    got=$(doThing "$input")
    tesht.AssertGot "$got" "$want"
  }

  tesht.Run ${!case@}
}
```

## Core API

- `tesht.AssertGot got want` -- compare strings, diff + copy-paste fix line on mismatch
- `tesht.AssertRC rc want` -- compare return codes
- `tesht.Smoke expected_rc [--] cmd [args...]` -- run a CLI smoke check; succeed iff actual rc matches expected. Use for ad-hoc CLI checks outside test functions where naive shell chains would propagate an intentional-failure rc as the script's overall exit code.
- `tesht.Skip reason` -- mark the current test or subtest skipped and stop it (see "Skipping a test")
- `tesht.Softly <<'END' ... END` -- run multiple assertions, continue on failure
- `tesht.Run ${!case@}` -- iterate table cases through `subtest`
- `tesht.Inherit $casename` -- unpack an associative-array case into locals
- `tesht.Log msg` -- print from a test
- `tesht.MktempDir dir` -- temp dir with auto-cleanup; writes path into the
  named variable (out-param), registers a retrying `rm -rf` via `tesht.Defer`
  (see "Cleanup race tolerance" below)
- `tesht.Defer "command"` -- stack a command on the EXIT trap (FIFO)
- `tesht.Retry [options] [--] cmd [args...]` -- composable retry middleware
  (see "Retry middleware" below)
- `tesht.Diff a b` -- unified diff
- `tesht.ListOf arg...` -- join arguments with newlines into an IFS-serialized
  list string (handy for building multi-line case fields like `[want]`)
- `tesht.StartHttpServer [port]` -- HTTP fixture for tests
- `tesht.RealEnv` -- give the calling test the caller's git and agent
  environment back (see "Git identity, signing and the ssh agent")

## Sourcing the script under test

If the script is meant to be executed directly, give it a test guard so
sourcing skips `main`:

```bash
# in the script:
[[ ${__MYSCRIPT_TESTING:-} ]] && return 2>/dev/null
```

In the test file, source with the guard set to bring functions into scope:

```bash
sourceHelpers() {
  __MYSCRIPT_TESTING=1 source "$ResumeListScript"
}
```

## Script discovery

Test files that need to locate adjacent scripts (or other files relative to
themselves) cannot rely on `$BASH_SOURCE`. Tesht reads each test file's source
and runs it with `eval`, so inside test functions `BASH_SOURCE[0]` resolves to
the `tesht` binary, not the test file's path. The common idiom

```bash
Script=$(cd "$(dirname "$BASH_SOURCE")"; pwd)/scriptname  # WRONG under tesht
```

silently produces the wrong path.

Use `$TESHT_TEST_FILE` instead. Tesht exports it before evaluating each test
file's source; its value is the absolute path to the test file currently being
run:

```bash
Script=$(dirname "$TESHT_TEST_FILE")/scriptname
```

## Subshell isolation

Each test runs inside `( ... )`. Variable changes, `cd`, `set -e`/`-u`/
`pipefail`, function redefs, traps, `exec`, and `exit` all stay confined to
the test's subshell -- they cannot affect other tests or the runner.
Filesystem state outside `tesht.MktempDir` is shared, so clean up explicitly
when writing outside a temp dir.

## Git identity, signing and the ssh agent

Each test gets its own global git config (`Test <test@example.com>`, signing
off, default branch `main`), no system config, no terminal credential prompt,
no `SSH_AUTH_SOCK` and none of the caller's git variables that supply identity,
config, credentials or behavior (tracing, transport, editor and pager variables
pass through). Repo
config and whatever the test sets still win, and `git config --global` writes
stay in that test. A test that needs the caller's exported values calls
`tesht.RealEnv`; `--cache` then does not store that file. `TESHT_NO_ISOLATE=1`
turns isolation and caching off for a run, for a suite still adapting. Not
covered: `env -i`, a test's own `GIT_CONFIG_GLOBAL` or faked `HOME`, ssh
`IdentityAgent` routing by the ssh client config or `GIT_SSH_COMMAND` /
`GIT_SSH`, and signing a test configures itself. Mechanism:
[design.md](design.md) "Test environment isolation".

Since 0.18, suites that relied on the developer's global git config
(`init.defaultBranch`, `core.hooksPath`, `user.*`, url rewrites) or on the
agent may turn red: set what the test needs in its own repo, or call
`tesht.RealEnv`. A test that fakes `HOME` and wants git to read it exports
`GIT_CONFIG_GLOBAL="$HOME/.gitconfig"`; it never unsets
`GIT_CONFIG_GLOBAL`. In a nested run `tesht.RealEnv` gives that run's own
caller's values, so a suite whose inner tests need the developer's environment
calls it in the outer test first.

## Mid-body assertion failures

A failing `tesht.AssertGot`, `tesht.AssertRC`, or `tesht.Smoke` anywhere in a
test body causes the test (or subtest) to FAIL, even if a later command in the
same body returns 0. Earlier versions of tesht silently passed such tests
because bash suppresses `set -e` inside functions invoked from `&& ||` compound
lists (the test runner's invocation shape), so an assertion's nonzero return
was masked by the function's final command. Tesht now sets a per-test
fail-flag sentinel that the assertion helpers touch on failure; the runner
checks it after the body returns and overrides `rc=0` to `rc=1` when set.

Practically, this means a test like

```bash
test_thing() {
  tesht.AssertGot "$got" "$want"   # mid-body — used to silent-pass
  : # final command rc=0
}
```

is now reported FAIL, as you'd expect. You can drop the per-assertion
`{ tesht.Log msg; return 1; }` boilerplate that older test files use to force
mid-body failures through.

The fail-flag is scoped to the test's BASHPID, so an assertion deliberately
exercised inside a nested `$(...)` or `(...)` -- e.g. when a helper's
self-tests capture its failure output -- runs at a different BASHPID and does
not taint the outer verdict.

Subtest failures inside `tesht.Run` are also propagated to tesht's overall
exit code (previously the subtest's FAIL marker reached stdout but the runner
still reported overall PASS / exit 0).

A test or subtest that returns 128 is reported FATAL and fails the overall
verdict: the summary line reads FAIL and `tesht` exits 1.

Since 0.16 a failure also counts when the body later calls `exit 0`, when it
is recorded before or after `tesht.Run`, or in a `tesht.Defer` cleanup; a test
whose subtests failed stays FAIL even if its last command succeeds. Suites
that passed before may turn red on upgrade.

## Skipping a test

`tesht.Skip "reason"` stops the current test or subtest and reports it as
`--- SKIP <dur> <name>: <reason>`. A skip is neither PASS nor FAIL: it is left
out of the final `P/T` line, and the result line shows the count, e.g.
`PASS<TAB><TAB>421ms<TAB>(1 skipped)`. A run in which every test skips passes.

- A failure already recorded in the test wins: it still reports FAIL.
- Call it from the test's own shell. Inside `$(...)`, after the test's subtests
  have run, or in a `tesht.Defer` cleanup it is refused with a stderr warning and
  the test continues (`out=$(probe || tesht.Skip x)` does not skip).
- `TESHT_NO_SKIP=1` turns every skip into that warning, so skipped tests run.
- In the reason, runs of three or more dashes print as `--`, so a SKIP line
  never contains `--- FAIL`.

## Retry middleware

`tesht.Retry` wraps any command in a retry loop. Options precede the command;
the command + its args follow (optionally after a `--` separator). Shape
borrowed from fluentfp/web's `Adapt(handler, opts...)` — a core operation
modified by composable options rather than a fan-out of per-call wrappers.

```bash
tesht.Retry --attempts 5 --delay 0.2 --on-exhaust warn -- rm -rf -- "$dir"
```

Options:

- `--attempts N` — number of attempts (default 5)
- `--delay SEC` — sleep between attempts (default 0.2; fractional seconds OK)
- `--on-exhaust MODE` — behavior after attempts are exhausted (default `fail`):
  - `fail` — return 1
  - `warn` — log a warning to stderr + return 0
  - `silent` — return 0

The command's stderr from each attempt is suppressed; surface failures via
the exhaust policy or by wrapping a command that logs its own diagnostics.

## Cleanup race tolerance

`tesht.MktempDir`'s deferred cleanup is best-effort. If a test forks a child
process that outlives the test body (e.g. a background watcher), that child
may still be writing into the tmpdir when the EXIT trap fires. The cleanup
delegates to `tesht.Retry --attempts 5 --delay 0.2 --on-exhaust warn --
rm -rf -- <dir>`, which retries on `ENOTEMPTY`/`EBUSY` up to 5 times at 200ms
intervals (1s total) before giving up. On give-up it logs `warning:
tesht.Retry: 5 attempts exhausted: rm -rf -- <dir>` to stderr and returns 0,
so the test verdict reflects assertion results, not cleanup luck. If you see
the warning, look for a forked child that should be reaped before the test
body returns.

## When to write a tesht test

- Whenever you change a bash script's behavior. The bash style guide treats
  test coverage as part of the change.
- Use Khorikov-aligned thinking: integration tests on the controller (the
  script's `main`), not unit tests on every internal helper. Assert
  observable stdout, mock only inter-system boundaries (commands like
  `tmux`, `date`), use the real filesystem inside `tesht.MktempDir`.
