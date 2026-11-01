# tesht use cases

What tesht promises its users. How it keeps each promise is in
[design.md](design.md).

## Actors

- **Developer**: a person or an agent session running a project's suite. Reads the
  result lines and the exit status.
- **Test author**: writes `*_test.bash` files. Expects tests that start helper processes
  (tmux servers, daemons) to keep working.
- **Maintainer**: changes tesht itself and must know what a change does to every suite
  that runs it.
- **Host**: the other sessions and services on the same machine, including loadslot's
  slot pool (dotfiles UC-45) and the operator's own tmux server.

## Actor-goal list

| Actor | Goal | Level | UC |
|---|---|---|---|
| Developer | Run a suite and read its verdict | User goal | UC-1 |
| Developer | Replay unchanged passing files from the cache | User goal | UC-2 |
| Developer | Leave no tmux server behind after a test run | Subfunction | UC-3 |
| Maintainer | Compare every consumer suite under two teshts | User goal | UC-4 |

## UC-1: Run a suite and read its verdict

Brief. The Developer runs `tesht` on files or directories; tesht runs each `test_*`
function in its own subshell, serially or with `-j`/`-p`, and prints one line per test,
a result line, and a `P/T` tally as the last line. It exits 0 only when every test that
ran passed. Reference: [tesht.md](tesht.md).

## UC-2: Replay unchanged passing files from the cache

Brief. With `--cache`, a file that passed in full is replayed instead of run while
nothing in its key changed. Reference: [tesht.md](tesht.md) section "Result caching".

## UC-3: Leave no tmux server behind after a test run

- **Primary Actor:** Developer
- **Goal:** When a run ends, no tmux server that the run's tests started on a socket
  inside the run's own directory is still running.
- **Scope:** tesht
- **Level:** Subfunction (part of UC-1)
- **Secondary Actors:** tmux servers started by tests; loadslot, whose slot a leftover
  server would hold.
- **Trigger:** The run finishes its files; or tesht receives INT, TERM or HUP; or a `-p`
  worker finishes its file.
- **Preconditions:** The run is top-level: no enclosing tesht run owns it.
- **Stakeholders:**
  - Developer -- wants the run to end cleanly and its loadslot slot freed, with the tally
    still the last line.
  - Host -- wants no leftover server holding a slot or memory, and wants nothing of its own
    signalled: not the operator's tmux server, not another run's servers, not a daemon.
  - Test author -- wants tests that start tmux servers to work unchanged, without writing
    cleanup for the servers.
  - Readers outside tesht (loadslot's reclaim, change-scoped selection) -- want a stable
    marker that identifies a run's processes.
- **Main Success Scenario:**
  1. Developer starts tesht.
  2. tesht creates a private run directory, marks the run in its environment, and points
     tests' tmux at the directory.
  3. Tests run and start tmux servers, whose sockets land inside the run directory.
  4. tesht finishes the files and finds every listening socket inside the run directory
     and the processes holding it.
  5. tesht ends each tmux server holding such a socket, confirming before each signal that
     the process is still the one it found and still holds the socket.
  6. tesht names, on stderr, every other process holding a socket there, without
     signalling it.
  7. tesht removes the run directory and prints its result lines, the tally last.
- **Extensions:**
  - 1a. tesht starts inside another tesht's run (a test runs tesht):
    1. tesht uses the enclosing run's directory, creates none and never reaps it; the
       run that owns the directory reaps it. Use case ends.
  - 3a. The run uses `-p`:
    1. Each file worker gets its own subdirectory of the run directory.
    2. When a worker finishes its file, it runs steps 4-7 on its subdirectory before
       reporting its counts, so its servers end while sibling workers still run. Resume
       at step 4 for the rest of the run directory.
  - 3b. A test reaches a tmux server through `TMUX`, through a socket outside the run
    directory, or starts one outside tesht's reach (for example under
    `systemd-run --user`):
    1. That server is not inside the run directory; tesht never signals it, and the test
       author cleans it up. Resume at step 4.
  - 4a. tesht receives INT, TERM or HUP:
    1. tesht runs steps 4-7 on its way out and exits with the signal's status. Use case
       ends.
  - 4b. A `-p` worker is killed with KILL before it reaps:
    1. The top-level run reaps that worker's subdirectory at step 4. Resume at step 4.
  - 4c. tesht itself is killed with KILL:
    1. Nothing reaps the run. Its servers stay until the operator ends them or the host
       reboots; loadslot's reclaim (dotfiles UC-45 5b) frees the slot without killing
       anything. Use case fails.
  - 4d. The process table cannot be read:
    1. tesht signals nothing and resumes at step 7.
  - 5a. A tmux server is still running when the grace period ends:
    1. If the same process still holds the same socket, tesht kills it. Resume at step 6.
  - 5b. The process at that pid is no longer the one tesht found, or no longer holds the
    socket:
    1. tesht does not signal it. Resume at step 6.
- **Technology & Data Variations:**
  - 3. A server may be started with `-L name`, with no socket option, or with
    `-S path` under a `tesht.MktempDir` directory; all three land inside the run
    directory.
- **Minimal Guarantee:** tesht signals only tmux servers listening on a socket inside the
  run's own dir. A server reached through `TMUX`, a non-tmux daemon and every process of
  another run are never signalled. tesht never prints, logs or stores environment text.
- **Success Guarantee:** No tmux server listening on a socket inside the run directory is
  still running, the run directory is gone, and the tally is the last line of the output.

## UC-4: Compare every consumer suite under two teshts

Brief. Before a change to tesht reaches the live tree, the Maintainer runs
`scripts/consumer-survey` once with the current tesht (the baseline) and once with the
changed one. The survey runs every consumer repository's suite at a fixed commit in a
detached worktree, one repository per loadslot admission, re-runs each difference once
under each tesht, and reports the differences that reproduce: new reds and other verdict
changes, plus the unreproduced ones as flaky. It records test names, verdicts and timings
in a private file and never records test output. Mechanism: [design.md](design.md)
section "Consumer survey".
