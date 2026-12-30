# tesht — Table-Driven Testing for Bash

![Version](assets/version.svg)
![Tests](assets/tests.svg)
![Coverage](assets/coverage.svg)
![Lines](assets/lines.svg)

A lightweight testing framework for Bash scripts inspired by Go’s testing package. Write
clean, maintainable table-driven tests for your shell functions with automatic test
discovery and clear failure reporting.

![tesht in action](assets/tesht.gif)

## Why Test Bash?

- Bash code is infrastructure and needs to be reliable
- Prevent regressions when refactoring shell scripts
- Verify intended behavior regardless of experience level
- Explore and learn bash with confidence

## Features

- **Automatic discovery** of `*_test.bash` files and `test_*` functions
- **Table-driven testing** with reusable test logic across multiple cases
- **Test isolation** - each test runs in its own subshell
- **Clear output** - detailed pass/fail status with timing and colored results
- **Helpful assertions** with diff output and suggested fixes
- **Built-in utilities** for HTTP servers, temp directories, and common test needs

## Quick Start

1.  **Install tesht**:

    ``` bash
    cp tesht /usr/local/bin/
    # or
    ln -s "$PWD/tesht" ~/bin/
    ```

2.  **Make your script testable** by adding this line after your functions:

    ``` bash
    return 2>/dev/null  # allows sourcing without execution
    ```

3.  **Write a test file** (e.g., `myScript_test.bash`):

    ``` bash
    #!/usr/bin/env bash
    source ./myScript || exit 1

    test_MyFunction() {
        local -A case1=(
            [name]='basic functionality'
            [input]='test input'
            [want]='expected output'
        )

        local -A case2=(
            [name]='edge case'
            [input]='edge input'
            [want]='edge output'
        )

        subtest() {
            local casename=$1
            eval "$(tesht.Inherit $casename)"

            local got
            got=$(MyFunction "$input")

            tesht.AssertGot "$got" "$want"
        }

        tesht.Run ${!case@}
    }
    ```

4.  **Run tests**:

    ``` bash
    tesht                              # run all tests in *_test.bash files
    tesht myScript_test.bash           # run tests from a specific file
    tesht foo_test.bash bar_test.bash  # multiple files
    tesht scripts/                     # all *_test.bash in scripts/ (shallow)
    tesht --run TestMyFunction         # filter test names by regex
    tesht myScript_test.bash --run TestFoo # file + name filter
    tesht -j 4 myScript_test.bash      # run up to 4 tests at once within the file
    tesht -p 4 dir/                    # run up to 4 test files at once
    tesht --cache dir/                 # replay unchanged passing files
    ```

    Positional args are test files or directories; `--run REGEXP` (or `--run=REGEXP`) filters by name (bash native regex). Directories expand to `*_test.bash` one level deep (shallow). Options use POSIX/GNU syntax and may come before or after the files; see `tesht --help`.

## Writing Tests

### Basic Test Structure

Tests are functions named `test_*` that tesht discovers automatically:

``` bash
test_BasicFunction() {
    ## arrange
    local input="test data"
    local expected="expected result"
    
    ## act
    local result
    result=$(MyFunction "$input")
    
    ## assert
    tesht.AssertGot "$result" "$expected"
}
```

### Table-Driven Tests

For multiple test cases sharing the same logic:

``` bash
test_CalculatorTable() {
    local -A case1=([name]='addition' [a]=2 [b]=3 [op]='+' [want]=5)
    local -A case2=([name]='subtraction' [a]=5 [b]=2 [op]='-' [want]=3)
    local -A case3=([name]='multiplication' [a]=4 [b]=3 [op]='*' [want]=12)

    subtest() {
        local casename=$1
        eval "$(tesht.Inherit $casename)"
        
        local got
        got=$(Calculator "$a" "$op" "$b")
        
        tesht.AssertGot "$got" "$want"
    }

    tesht.Run ${!case@}
}
```

### Testing Return Codes

``` bash
test_ErrorHandling() {
    local got rc
    got=$(SomeFunction "invalid input") && rc=$? || rc=$?
    
    tesht.Softly <<'END'
        tesht.AssertRC $rc 1
        tesht.AssertGot "$got" "Error: invalid input"
END
}
```

### Smoke Testing CLIs

For ad-hoc CLI smoke checks outside test functions — e.g. verifying
a binary's validation paths after a build — naive shell chains
propagate the *last* command's exit code as the script's. A script
ending with an intentional-failure probe (a command that's *supposed*
to exit nonzero) reports an overall nonzero exit, even though the
probe behaved exactly as designed. `tesht.Smoke` inverts that: it
runs a command and succeeds iff the command's exit code matches the
expected value.

``` bash
# After building, verify the CLI's validation paths.
tesht.Smoke 1 mytool --required        # missing required arg → expect rc=1
tesht.Smoke 1 mytool --bad-flag        # unknown flag → expect rc=1
tesht.Smoke 0 mytool --version         # success path → expect rc=0
echo 'all smoke checks passed'
```

Each call returns 0 if the command's actual rc matches the expected;
nonzero otherwise (with the actual rc and captured output reported on
stderr via `tesht.Log`). The script's overall exit code now reflects
*unexpected* failures only.

The optional `--` separator can disambiguate when the command starts
with a flag-like token: `tesht.Smoke 1 -- mytool --help`.

### Mocking Commands

``` bash
test_WithMockedCommand() {
    # Mock external command
    curl() {
        echo "mocked response"
        return 0
    }
    
    local result
    result=$(FunctionThatUsesCurl)
    
    tesht.AssertGot "$result" "processed: mocked response"
}
```

## API Reference

### Core Functions

- **`tesht.Run ${!case@}`** - Execute table-driven subtests
- **`tesht.Inherit $casename`** - Load associative array into local variables
- **`tesht.AssertGot actual expected`** - Compare strings with diff on failure
- **`tesht.AssertRC actual expected`** - Compare return codes
- **`tesht.Smoke expected_rc [--] cmd [args...]`** - Run a CLI smoke check; succeed iff actual rc matches expected
- **`tesht.Skip reason`** - Skip the current test or subtest; reported as SKIP, counted on the result line, never PASS or FAIL
- **`tesht.Softly`** - Run multiple assertions, continue on failure
- **`tesht.Log message...`** - Print message from test
- **`tesht.RealEnv`** - Give the calling test the caller's git and ssh agent environment back

### Utilities

- **`tesht.MktempDir`** - Create temporary directory (auto-cleanup)
- **`tesht.StartHttpServer [port]`** - Start HTTP server for testing
- **`tesht.Diff expected actual`** - Show unified diff

## Usage

``` bash
tesht [-x] [-f file1,file2,...] [test_name...]
```

- **No arguments**: Runs all `test_*` functions in all `*_test.bash` files
- **With test names**: Runs only the specified tests and their subtests
- **`-f` flag**: Constrain execution to specific test files (comma-separated)
- **`-x` flag**: Enable trace output for debugging test discovery and execution

**Security warning**: `-x`/`--trace` enables bash's `set -x` for the
remainder of script execution, not just tesht's own internals — every
subsequent command, including whatever the test file's own body runs, is
printed to stderr with arguments fully expanded, including any
credentials passed as command-line arguments. Since tesht runs other
projects' test suites, some of which exercise commands with
credential-shaped arguments, don't redirect stderr to a persistent log
file while tracing, and be aware that pasting traced output (e.g. into a
bug report or chat) can leak secrets that appeared in a traced command's
argv.

## Example Output

    === RUN         test_Calculator/addition
    --- PASS    2ms test_Calculator/addition
    === RUN         test_Calculator/subtraction  
    --- PASS    1ms test_Calculator/subtraction
    === RUN         test_Calculator/division by zero

    got does not match want:
    < Error: division by zero
    ---
    > Expected error message

    use this line to update want to match:
        want='Error: division by zero'

    --- FAIL    3ms test_Calculator/division by zero
    FAIL        6ms
    1/3

A skipped test is left out of the final count and noted on the result line:

    --- SKIP    1ms test_Upload: needs network
    PASS        9ms     (1 skipped)
    4/4

Since 0.16, failures that earlier versions let through also count (an
assertion before or after `tesht.Run`, before `exit 0`, or in a
`tesht.Defer` cleanup), so a suite that passed before may turn red.

Since 0.18, tests run without your git identity, signing config or ssh agent;
see [docs/tesht.md](docs/tesht.md#git-identity-signing-and-the-ssh-agent).

## Test Isolation

Each test function runs inside a subshell (`( ... )`), forked from the
runner. This gives strong process-level isolation between tests.

**Cannot leak between tests:**

- Variable changes (`local`, `export`, plain assignments)
- Working directory (`cd`)
- Shell options (`set -e`, `set -o noglob`, ...)
- Function redefinitions, sourced files
- `EXIT` / `ERR` / signal traps

**Cannot affect the parent test runner:**

- `exec` replaces only the subshell's process; the runner is the parent
  and is unaffected
- `exit` terminates only the subshell; the runner records the rc and
  continues
- Resource limits (`ulimit`) apply only inside the subshell

**Can leak — use the cleanup helpers:**

- Filesystem changes outside a temp dir → use `tesht.MktempDir`
- Background child processes → register cleanup with `tesht.Defer` (or a
  `trap "kill $pid" EXIT` for single-test scripts)
- External state (network listeners, shared databases, system files)

**Genuinely shared:**

- The terminal `stdout`/`stderr` (the runner serializes test output)
- Resources reachable through `kill $PPID` or `/proc/$PPID/...` —
  isolation only protects against ordinary test misbehavior, not
  deliberate sabotage

The practical guarantee: write each test assuming a clean process state
(it gets one), but treat the filesystem and external resources as shared
and clean them up explicitly.

## Processes a run leaves behind

Each run gets a private directory, `/tmp/tesht.run.XXXXXX` (mode 0700),
and exports three variables to its tests:

- `TESHT_RUN_DIR` -- the run directory; `tesht.MktempDir` creates its
  directories inside it
- `TMUX_TMPDIR` -- the same directory, so a tmux server a test starts
  with `-L name` or no socket option puts its socket there
- `TESHT_RUN_ID` -- `<boot_id>.<pid>.<starttime>`, a marker that names
  the run for tools outside tesht

When the run ends, including on Ctrl-C, TERM or HUP, tesht ends every
tmux server listening on a socket inside the run directory (TERM, then
KILL after `TESHT_REAP_GRACE` seconds, default 2), names any other
process holding a socket there on stderr (`tesht: left running: ...`)
without signalling it, and removes the directory. The result lines and
tally still come last. Under `-p` each file worker reaps its own
subdirectory when its file ends. A tesht started by a test uses the
outer run's directory and leaves the reaping to the outer run.

tesht never touches a server outside the run directory: the one `TMUX`
names (a bare `tmux` inside a tmux session reaches it), one on a `-S`
path elsewhere, or one started outside tesht, such as under
`systemd-run --user`. Clean those up in the test. A tesht killed with
`kill -KILL` cannot reap; its servers stay until you end them or reboot.
Design: [docs/design.md](docs/design.md).

## Best Practices

1.  **Test file naming**: Use `*_test.bash` suffix matching the script name
2.  **Test function naming**: Prefix with `test_` for auto-discovery
3.  **Case naming**: Use descriptive names that explain what’s being tested
4.  **Arrange-Act-Assert**: Structure tests with clear sections
5.  **Edge cases**: Test boundary conditions and error scenarios
6.  **Isolation**: Don’t rely on test execution order
7.  **Cleanup**: Use temp directories and trap for resource cleanup

## Real-World Example

``` bash
# test_HttpClient tests HTTP request functionality
test_HttpClient() {
    ## arrange
    local dir
    dir=$(tesht.MktempDir) || return 128
    cd "$dir"
    
    echo "test content" > index.html
    
    local pid
    pid=$(tesht.StartHttpServer 8080) || return 128
    trap "kill $pid" EXIT
    
    ## act
    local response rc
    response=$(HttpGet "http://localhost:8080/index.html") && rc=$? || rc=$?
    
    ## assert
    tesht.Softly <<'END'
        tesht.AssertRC $rc 0
        tesht.AssertGot "$response" "test content"
END
}
```

## License

MIT License
