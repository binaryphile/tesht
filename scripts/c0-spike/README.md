# C0 spike harness

A one-off measurement harness for the Stage C0 feasibility spike of a per-test-function result cache (results in `docs/design.md`, section "Stage C0 result"). tesht never runs these scripts; they are kept so the measurement can be repeated or extended.

The harness traces sampled test files of a consumer suite and answers four questions:

- (a) closure resolution: can each test function's set of reachable functions be found statically, or only with the calls a traced run observed?
- (b) cacheability: does the test read anything outside what a key could cover (`/proc`, `/sys`, `/run`, `/tmp` outside the run, the network)?
- (c) cross-session key drift: which environment variables and tool identities differ between two sessions?
- (d) history replay: over recent commits, what share of test functions would a per-function key select?

## Scripts

| Script | Does |
|---|---|
| `run-sample.bash` | draws the seeded sample and traces each file as its own `loadslot run --wait 0` admission |
| `trace-file.bash` | runs one test file under `strace -f` with xtrace exported to every bash |
| `functions.bash` | dumps the function table a test file defines, the way tesht builds it |
| `with-era-serve.bash` | wraps a command in a fresh ephemeral server, for suites whose harness provides one |
| `attribute.bash` | attributes syscalls and xtrace lines to test functions by process ancestry |
| `closure.bash` | measure (a) and the per-test cacheability classification |
| `aggregate.bash` | per-suite shares, file-level bootstrap intervals, sensitivities |
| `env-snapshot.bash` | names and sha256 of values of the session's environment, plus tool identities |
| `env-diff.bash` | measure (c): classifies differences between two snapshots |
| `replay.bash` | measure (d): history replay against the traces |
| `canary.bash` | every measure on fixtures with known answers; `--wrong` must fail each one |

Each script's header states its inputs, outputs and rules.

## Reproducing

Requirements: bash 5, gawk, strace with `--seccomp-bpf`, git, `loadslot`, and the tesht under measurement. Work in a mode 0700 scratch directory; traces hold command lines and paths.

```bash
H=path/to/tesht/scripts/c0-spike
SCRATCH=path/to/scratch            # mode 0700
TESHT=path/to/tesht/tesht

# canary first; the second run must report failures for every measure
loadslot run --wait 0 -- bash $H/canary.bash $TESHT $SCRATCH/canary
loadslot run --wait 0 -- bash $H/canary.bash $TESHT $SCRATCH/canary-wrong --wrong

# a suite run from its repository root with the caller's environment
bash $H/run-sample.bash plain path/to/repo $TESHT $SCRATCH/traces/repo

# a suite whose own harness runs tests from bin/ against an ephemeral server
bash $H/run-sample.bash era path/to/server-repo $TESHT $SCRATCH/traces/server-repo \
  path/to/built/server path/to/go

for d in $SCRATCH/traces/repo/*/; do [[ -e $d/analysis/summary ]] && bash $H/closure.bash $d; done
bash $H/aggregate.bash $(sed "s#^#$SCRATCH/traces/repo/#" $SCRATCH/traces/repo/sample)
bash $H/replay.bash path/to/repo 40 $SCRATCH/replay $(sed "s#^#$SCRATCH/traces/repo/#" $SCRATCH/traces/repo/sample)

# functions that failed under trace: re-run them untraced to tell trace-induced
# failures from real ones; IncludeFailed=1 is the matching aggregate sensitivity
loadslot run --wait 0 -- $TESHT bin/some_test.bash --run '^(test_x|test_y)$'
IncludeFailed=1 bash $H/aggregate.bash $(sed "s#^#$SCRATCH/traces/repo/#" $SCRATCH/traces/repo/sample)

# re-trace divergence: trace a file again at an older commit, then substitute it
ReplayAlt=some_test.bash=$SCRATCH/traces/older/some_test.bash \
  bash $H/replay.bash path/to/repo 40 $SCRATCH/replay-alt $(sed "s#^#$SCRATCH/traces/repo/#" $SCRATCH/traces/repo/sample)

# drift: a snapshot here and one from a session started elsewhere, then the diff
bash $H/env-snapshot.bash $SCRATCH/snap1 $SCRATCH/words
bash $H/env-diff.bash $SCRATCH/snap1 $SCRATCH/snap2 $SCRATCH/names
```

For the older trace, use a separate clone rather than a linked worktree when the scratch directory is under `/tmp`: a worktree's git metadata lives in the main clone, outside the checkout, so its reads count as `/tmp` reads.

`words` lists the command words of the sampled closures (the union of each trace's `analysis/cmdwords.tsv` second column) and `names` the variables they expand (`analysis/varnames.tsv`).

## Privacy

Traces, xtrace logs and snapshots stay in the scratch directory and are deleted once aggregated. A snapshot holds variable names and value hashes, never values. Aggregates published from a private suite carry no file names, function names or commit identifiers.
