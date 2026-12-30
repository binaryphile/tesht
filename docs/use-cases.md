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
- **Owner**: answers for a consumer suite, and may hold it where the Maintainer cannot see
  it.
- **Operator**: decides whether and when a change to tesht reaches its users.
- **Host**: the other sessions and services on the same machine, including loadslot's
  slot pool (dotfiles UC-45) and the operator's own tmux server.

## Actor-goal list

| Actor | Goal | Level | UC |
|---|---|---|---|
| Developer | Run a suite and read its verdict | User goal | UC-1 |
| Developer | Replay unchanged passing files from the cache | User goal | UC-2 |
| Developer | Leave no tmux server behind after a test run | Subfunction | UC-3 |
| Maintainer | Change tesht without breaking or silencing the suites that use it | Summary | UC-4 |
| Developer | Run each test isolated from the developer's git identity, signing and ssh agent | Subfunction | UC-5 |

## UC-1: Run a suite and read its verdict

Brief. The Developer runs `tesht` on files or directories; tesht runs each `test_*`
function in its own subshell, serially or with `-j`/`-p`, and prints one line per test,
a result line, and a `P/T` tally as the last line. It exits 0 only when every test that
ran passed. Reference: [tesht.md](tesht.md).

## UC-2: Replay unchanged passing files from the cache

- **Primary Actor:** Developer
- **Goal:** After a change, files whose dependencies did not change are replayed from
  their stored passing results, and files whose dependencies did change are run, so the
  run is fast and every green can be trusted.
- **Scope:** tesht
- **Level:** User goal
- **Secondary Actors:** the project's repository and the tools its tests use, which
  supply the files and tools a test file depends on.
- **Trigger:** The Developer runs tesht with caching on: asked for by name, or on by
  default once the default-on rule below is met.
- **Preconditions:** Each test file is inside a repository's work tree. A file's
  dependencies are the test file, the sources it reads or loads, and anything its
  author declares for it.
- **Stakeholders:**
  - Developer -- wants a cached pass to mean what a fresh pass would mean, and wants
    runs after a commit to replay every file the commit did not affect.
  - Test author -- wants to declare a dependency tesht cannot see (a tool, an
    environment variable) and have it count.
  - Maintainer -- wants evidence that caching is reliable before it becomes the
    default, and a standing signal if it stops being so.
- **Main Success Scenario:**
  1. Developer runs tesht with caching on over a suite.
  2. tesht determines, for each file, what the file depends on.
  3. tesht replays each file that passed in full earlier with every dependency
     unchanged since, marked as cached, and runs every other file.
  4. tesht stores the results of each file that ran and passed in full.
  5. tesht prints the result lines and tally as for a run without caching, and exits as
     UC-1 states.
- **Extensions:**
  - 2a. A file is outside any repository work tree: tesht warns and runs the file
    uncached. Rejoins at step 4 without storing it.
  - 2b. A dependency changed since the stored pass, whether that is the test file, a
    source it reads or loads, or a declared dependency: tesht treats the file as
    changed. Rejoins at step 3 and runs it.
  - 2c. Only unrelated files changed, including a commit that touched none of the
    file's dependencies: tesht keeps the stored pass valid. Rejoins at step 3 and
    replays it.
  - 2d. The file depends on something tesht cannot see, such as a tool on the search
    path or an environment variable, and the Test author declared it: tesht counts the
    declared item as a dependency. Rejoins at step 3.
  - 2e. The file depends on something tesht cannot see and nobody declared it: a change
    there is not noticed, and a stored pass may replay though a fresh run would fail.
    This is the known blind spot; the Developer turns caching off for such a file or
    suite, or declares the dependency. Fails to meet the success guarantee for that
    file until then. A test that escapes the isolation of UC-5 is one such file: it
    reads git settings that caching cannot see.
  - 3a. A file failed, or a file changed while it ran: tesht does not store its
    results. Rejoins at step 5.
  - 3b. The Developer asks for a run that must execute everything: tesht runs every
    file and replays none. Rejoins at step 4.
  - *a. Caching is not on and the default-on rule is not met: tesht runs every file as
    UC-1 states and keeps nothing.
- **Technology & Data Variations:** How dependencies are found and keyed, where results
  are stored and which options select the behavior are in
  [tesht.md](tesht.md) section "Result caching" and in design.md.
- **Default-on rule:** Caching becomes the default only after reliability data shows it
  is reliable: paired runs of the same tree, one cached and one uncached, with every
  false green (a cached pass where the uncached run failed) recorded, and an adoption
  threshold of clean pairs set in the design doc. Until then caching is opt-in. After
  adoption, paired runs continue as a standing check, and a false green withdraws the
  default until it is understood and fixed.
- **Minimal Guarantee:** tesht never replays a pass for a file whose declared or
  discovered dependencies changed: a stale green is the worst failure. Failures are
  never stored and always shown as run. Results are private to the Developer.
- **Success Guarantee:** A file is replayed exactly when none of its dependencies
  changed since its stored pass, and run exactly when one did. Replayed files are
  marked as cached. A commit that changes no dependency of a file does not cause that
  file to re-run.
- **Known gap (current behavior):** the stored pass is today keyed on the repository's
  HEAD, index and working-tree state as a whole, so any commit makes every file miss and
  nothing carries across commits (121 files re-ran after a merge in a dotfiles run on
  2026-12-29). This amendment closes that gap; the mechanism is for the design doc to
  settle.

Reference: [tesht.md](tesht.md) section "Result caching".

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

## UC-4: Change tesht without breaking or silencing the suites that use it

- **Primary Actor:** Maintainer
- **Goal:** A change to tesht reaches its users with every difference it makes to a
  consumer suite known and settled first, a test that stopped testing included.
- **Scope:** tesht and the suites that run it
- **Level:** Summary (it waits on the Owners' reports, which can take days)
- **Secondary Actors:** the Owners; the Operator.
- **Trigger:** The Maintainer has a change to tesht that is ready for review.
- **Preconditions:** Every user runs one shared tesht, so a change reaches all of them at
  once.
- **Stakeholders:**
  - Owner -- wants to learn of a break before the change reaches the suite, not after.
  - Developer -- wants no signing or agent prompt from the comparison.
  - Operator -- wants to be asked for a decision, and not left waiting.
- **Main Success Scenario:**
  1. Maintainer finishes every review that could still change the runner, then fixes the
     exact version to compare.
  2. Maintainer runs every consumer suite the Maintainer may see under the old and the new
     version, at the same commit and with the same settings.
  3. Maintainer settles each difference: a new failure, a new skip, a test that no longer
     runs, or a failure whose text changed.
  4. Maintainer settles each test that still passes but may no longer test anything.
  5. Owners of the suites the Maintainer may not see do steps 2 to 4 with the same
     version, and report both versions, the settings, and how they settled each difference
     and each such test.
  6. Maintainer releases the change to its users, with the Operator's approval.
- **Extensions:**
  - 1a. The runner changes after this step, for any reason:
    1. Maintainer returns to step 1.
  - 2a. A test already fails under the old version:
    1. Maintainer compares the two failures, so an old failure does not hide a new one.
       Resume at step 3.
  - 3a. The runner is at fault:
    1. Maintainer fixes the runner and returns to step 1.
  - 3b. The test relied on the old behavior:
    1. Maintainer or Owner fixes the test so that it passes under both versions, and lands
       the fix before step 6.
    2. Maintainer or Owner compares that suite again. Resume at step 3.
  - 3c. The difference does not come back when the tests run again:
    1. Maintainer records it as unsteady, and the change does not wait for it. Resume at
       step 4.
  - 4a. The test's result could depend on what changed:
    1. Maintainer breaks, on purpose, the code the test guards, and sees the test fail.
       Resume at step 5.
    - 4a1. The test does not fail:
      1. Maintainer handles the test as in 3b.
  - 5a. An Owner reports a difference or a marked test that is not settled:
    1. The change waits until the Owner reports it settled. Resume at step 5.
  - 5b. No report arrives by the agreed date:
    1. The change waits, and Maintainer asks the Operator for a new date or to drop it.
    2. Operator sets a new date. Resume at step 5.
    - 5b1. The Operator drops the change:
      1. Maintainer withdraws it. Use case fails.
  - 6a. A suite breaks after the change reached its users:
    1. Maintainer or Owner fixes the test. Use case ends.
    - 6a1. The runner is at fault, or too many suites break to fix one by one:
      1. Maintainer withdraws the change for everyone, on the Operator's decision. Use case
         fails.
- **Minimal Guarantee:** The comparison blocks the usual paths to the Developer's signer
  and agent; a test that goes another way is not stopped. What the comparison records of a
  test's output or commands is closed to other users of the machine, and is deleted when
  the change is closed.
- **Success Guarantee:** When the change reaches its users, every known difference in every
  consumer suite has been settled, and every Owner has reported.

Mechanism: [design.md](design.md) section "Consumer survey".

## UC-5: Run each test isolated from the developer's git identity, signing and ssh agent

- **Primary Actor:** Developer
- **Goal:** A test run never prompts the Developer to sign or to unlock a key, and never
  writes the Developer's name or email into a test repository.
- **Scope:** tesht
- **Level:** Subfunction (part of UC-1)
- **Secondary Actors:** the Test author; the Host's ssh agent and signer (for example
  1Password).
- **Trigger:** The Developer runs tesht.
- **Preconditions:** None. The Developer's environment may configure commit signing, an
  ssh agent, a git identity and other git settings.
- **Stakeholders:**
  - Developer -- wants no signing or agent prompt from a test run, and the real name and
    email never in a test repository.
  - Test author -- wants every test to start from the same known git setup, and wants a
    test that sets up its own identity, signing or agent to keep working.
  - Host -- wants its agent and signer not reached through anything tesht hands a test.
- **Main Success Scenario:**
  1. Developer runs tesht.
  2. tesht gives every test a test-only git configuration (identity
     Test / test@example.com, signing off) and no ssh agent socket variable.
  3. Tests commit and tag in their own repositories without reaching the signer or the
     agent.
  4. The run ends, and a caller that sourced tesht gets its own environment back.
- **Extensions:**
  - 2b. A test sets its own identity, signing configuration or agent: its own settings
    apply. A test that needs a particular git config, identity, signer or agent sets up its
    own. tesht has no call or setting that gives a test the developer's.
  - 2c. A test runs tesht (a nested run): the nested run's tests are isolated in the same
    way.
  - 2d. A test writes git configuration at global scope: the write lands in that test's own
    test-only configuration and reaches neither another test nor the developer's
    configuration.
  - 2e. tesht cannot write a test's test-only configuration (in the run's private
    directory, or in the private temporary file it falls back to): tesht reports that test
    FATAL with a one-line reason and does not run its body, so no test runs without
    isolation. No test exercises this extension; review covers it
    ([design.md](design.md) section "Test environment isolation").
  - 3a. A test goes around tesht's environment in one of the ways listed under Escapes: it
    is outside the guarantee and the Test author's to handle. Faking `HOME` is not enough to
    make git read the configuration there, because the test-only configuration takes its
    place: the test points git at it with `export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"`, or
    at `/dev/null` when it expects no configuration at all.
- **Minimal Guarantee:** No test inherits from tesht's caller:

  - the ssh agent socket variable;
  - the global or system git configuration;
  - the git identity and date variables (`GIT_AUTHOR_*`, `GIT_COMMITTER_*`, `EMAIL`);
  - command-level git configuration (`GIT_CONFIG_PARAMETERS`, `GIT_CONFIG_COUNT` and
    every `GIT_CONFIG_KEY_n` and `GIT_CONFIG_VALUE_n`);
  - any other git environment variable that supplies configuration, credentials, a
    credential prompt, hooks or templates, an external diff program, the repository a
    command acts on, or a format or behavior setting (the variables design.md's
    git-environment table marks isolate).

  Not covered, and passed through: tracing, git's own installation (`GIT_EXEC_PATH`),
  network transport (`GIT_SSH*`, `GIT_PROXY_COMMAND`, proxies, SSL trust), and interactive
  editors and pagers (`GIT_EDITOR`, `GIT_SEQUENCE_EDITOR`, `GIT_PAGER`). So a default
  commit or tag never reaches the developer's signer, and an agent lookup through
  `SSH_AUTH_SOCK` never reaches the developer's agent. For a caller that sourced tesht,
  tesht holds the caller's values in its own memory until the run ends. It never prints
  them, writes them to a file, or puts them in the environment of a test or of anything a
  test starts.
- **Escapes** (each is the Test author's to handle; tesht claims no protection against any
  of them):

  - `env -i`, or a login or interactive shell a test starts, which reads the developer's
    profile again;
  - an inherited `BASH_ENV`, whose file every bash script a test starts reads first, or a
    developer's own stand-in for a command: an exported function, or a program on `PATH`;
  - a test that sets its own `GIT_CONFIG_GLOBAL`, or unsets it, which brings back the
    developer's XDG git configuration;
  - a process started through a service that was already running, which has that service's
    environment and not the test's: `systemd-run --user`, or a tmux server started before
    the run;
  - ssh transport: an ssh client configuration that names an `IdentityAgent`, or an
    inherited `GIT_SSH_COMMAND` or `GIT_SSH`;
  - an agent socket found without `SSH_AUTH_SOCK`;
  - signing a test sets up itself: a key, `-S`, a repo-local `gpg.ssh.program`, or gpg
    through `GNUPGHOME`;
  - a direct call to a signer or a credential tool (`op-ssh-sign`, `op`, `ssh-keygen`), and
    any credential file a tool reads under the real `HOME`;
  - the variables passed through, above: tracing, `GIT_EXEC_PATH`, transport, editors and
    pagers;
  - reading the values tesht still holds: its own memory, from a test body, or the
    environment the tesht process started with, through `/proc/<pid>/environ`, where
    clearing a variable does not erase it.

- **Success Guarantee:** Every commit that a test makes without its own signing or identity
  settings is unsigned with the identity `Test <test@example.com>`, and a caller that
  sourced tesht has its environment as it was before the run.
