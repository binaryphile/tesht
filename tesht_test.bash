# Because we are being run by tesht, it is already loaded and doesn't need to be sourced.
IFS=$'\n'
set -o noglob

NL=$'\n'
CR=$'\r'
Tab=$'\t'

# Path to the tesht script under test. Captured at source time before any test cd's away.
TESHT_PATHT=$(realpath -- "${BASH_SOURCE%/*}/tesht")

# mockUnixMilli is a deterministic clock for tests: it always reports 0.
mockUnixMilli() { return 0; }

# test_Main tests that Main finds a test file executes it.
test_Main() {
  local -A case1=(
    [name]='run passing and failing tests from a file'

    [commandLines]='tesht.Main "" dummy_test.bash'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_success$CR--- $PassT${Tab}0ms${Tab}test_success
=== $RunT$Tab$Tab${Tab}test_failure$CR--- $FailT${Tab}0ms${Tab}${YellowT}test_failure$ResetT
=== $RunT$Tab$Tab${Tab}test_thirdWheel$CR--- $PassT${Tab}0ms${Tab}test_thirdWheel
$FailT$Tab${Tab}0ms
2/3"
  )

  local -A case2=(
    [name]='name filter alternation runs two tests and skips a third'

    [commandLines]='tesht.Main "test_success|test_failure" dummy_test.bash'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_success$CR--- $PassT${Tab}0ms${Tab}test_success
=== $RunT$Tab$Tab${Tab}test_failure$CR--- $FailT${Tab}0ms$Tab${YellowT}test_failure$ResetT
$FailT$Tab${Tab}0ms
1/2"
  )

  local -A case3=(
    [name]='report FAIL and exit 2 when no tests match filter'

    [commandLines]='tesht.Main "test_nonexistent" dummy_test.bash'
    [wantLines]="${FailT}${Tab}${Tab}0ms
0/0"
    [wantrc]=2
  )

  local -A case4=(
    [name]='anchored name filter runs only exact match'

    [commandLines]='tesht.Main "^test_success\$" dummy_test.bash'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_success$CR--- $PassT${Tab}0ms${Tab}test_success
$PassT$Tab${Tab}0ms
1/1"
  )

  local -A case5=(
    [name]='unanchored name filter matches by partial name'

    [commandLines]='tesht.Main "succ" dummy_test.bash'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_success$CR--- $PassT${Tab}0ms${Tab}test_success
$PassT$Tab${Tab}0ms
1/1"
  )

  subtest() {
    local casename=$1

    ## arrange

    UnixMilliFuncT=mockUnixMilli
    eval "$(tesht.Inherit $casename)"

    # temporary directory
    local dir
    tesht.MktempDir dir || return 128  # fatal if can't make dir
    cd $dir

    # test file
    echoLines 'test_success() { :; }' \
      'test_failure() { return 1; }' \
      'test_thirdWheel() { :; }' \
      >dummy_test.bash

    ## act
    local gotLines rc
    gotLines=$(eval "$commandLines") && rc=$? || rc=$?

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertGot "$gotLines" "$wantLines"
      [[ -z ${wantrc:-} ]] || tesht.AssertRC $rc $wantrc
    END
  }

  tesht.Run ${!case@}
}

# test_MainFatal tests that a FATAL test (rc 128) fails the overall verdict and exit status.
test_MainFatal() {
  local -A case1=(
    [name]='fatal test fails the overall verdict'

    [bodyLines]='test_fatal() { return 128; }'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_fatal$CR--- $FatalT${Tab}0ms${Tab}test_fatal
=== $RunT$Tab$Tab${Tab}test_ok$CR--- $PassT${Tab}0ms${Tab}test_ok
$FailT$Tab${Tab}0ms
1/2"
  )

  local -A case2=(
    [name]='fatal subtest fails the overall verdict'

    [bodyLines]='test_fatal() { local -A c=([name]=x); subtest() { return 128; }; tesht.Run c; }'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_fatal/x$CR--- $FatalT${Tab}0ms$Tab${YellowT}test_fatal/x$ResetT
=== $RunT$Tab$Tab${Tab}test_ok$CR--- $PassT${Tab}0ms${Tab}test_ok
$FailT$Tab${Tab}0ms
1/2"
  )

  subtest() {
    local casename=$1

    ## arrange
    UnixMilliFuncT=mockUnixMilli
    eval "$(tesht.Inherit $casename)"

    local dir
    tesht.MktempDir dir || return 128
    cd $dir
    echoLines "$bodyLines" 'test_ok() { :; }' >fatal_test.bash

    ## act
    local gotLines rc
    gotLines=$(tesht.Main '' fatal_test.bash) && rc=$? || rc=$?

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertGot "$gotLines" "$wantLines"
      tesht.AssertRC $rc 1
    END
  }

  tesht.Run ${!case@}
}

# test_AssertGot tests that AssertGot identifies whether two inputs are equal.
test_AssertGot() {
  local -A case1=(
    [name]='return 0 and no output if inputs match'

    [commandLines]='tesht.AssertGot match match'
    [wantLines]=''
    [wantrc]=0
  )

  local -A case2=(
    [name]='return 1 and show a diff if inputs do not match'

    [commandLines]='tesht.AssertGot no match'
    [wantLines]=$'\n\ngot does not match want:\n< no\n---\n> match\n\nuse this line to update want to match:\n    want=\'no\''
    [wantrc]=1
  )

  subtest() {
    local casename=$1

    ## arrange
    UnixMilliFuncT=mockUnixMilli
    eval "$(tesht.Inherit $casename)"

    ## act
    local gotLines # can't combine with below when getting rc
    gotLines=$(eval "$commandLines") && local rc=$? || local rc=$?

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertRC $rc $wantrc
      tesht.AssertGot "$gotLines" "$wantLines"
    END
  }

  tesht.Run ${!case@}
}

# test_AssertRC tests that AssertRC identifies whether two result codes are equal.
test_AssertRC() {
  local -A case1=(
    [name]='return 0 and no output if inputs match'

    [commandLines]='tesht.AssertRC 1 1'
    [wantLines]=''
    [wantrc]=0
  )

  local -A case2=(
    [name]='return 1 and show an error message if inputs do not match'

    [commandLines]='tesht.AssertRC 0 1'
    [wantLines]=$'\n\nerror: rc = 0, want: 1'
    [wantrc]=1
  )

  subtest() {
    local casename=$1

    ## arrange
    UnixMilliFuncT=mockUnixMilli
    eval "$(tesht.Inherit $casename)"

    ## act
    local gotLines rc # can't combine with below when getting rc
    gotLines=$(eval "$commandLines") && rc=$? || rc=$?

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertRC $rc $wantrc
      tesht.AssertGot "$gotLines" "$wantLines"
    END
  }

  tesht.Run ${!case@}
}

# test_Smoke tests that Smoke asserts a command's exit code matches the expected value.
test_Smoke() {
  local -A case1=(
    [name]='return 0 and no output when expected rc matches actual'

    [commandLines]='tesht.Smoke 0 true'
    [wantLines]=''
    [wantrc]=0
  )

  local -A case2=(
    [name]='return 0 when an intentionally-failing command matches expected nonzero rc'

    [commandLines]='tesht.Smoke 1 false'
    [wantLines]=''
    [wantrc]=0
  )

  local -A case3=(
    [name]='return 1 and report the mismatch when actual rc differs from expected'

    [commandLines]='tesht.Smoke 0 false'
    [wantLines]=$'\n\nFAIL: expected rc=0, got rc=1 from: false\n\n\n  output: '
    [wantrc]=1
  )

  local -A case4=(
    [name]='accept optional -- separator before the command'

    [commandLines]='tesht.Smoke 0 -- true'
    [wantLines]=''
    [wantrc]=0
  )

  subtest() {
    local casename=$1

    ## arrange
    UnixMilliFuncT=mockUnixMilli
    eval "$(tesht.Inherit $casename)"

    ## act
    local gotLines rc # can't combine with below when getting rc
    gotLines=$(eval "$commandLines") && rc=$? || rc=$?

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertRC $rc $wantrc
      tesht.AssertGot "$gotLines" "$wantLines"
    END
  }

  tesht.Run ${!case@}
}

# test_ListOf tests that ListOf joins arguments with newlines.
test_ListOf() {
  local -A case1=(
    [name]='no arguments returns empty string'

    [commandLines]='tesht.ListOf'
    [wantLines]=''
  )

  local -A case2=(
    [name]='single argument returns the argument'

    [commandLines]='tesht.ListOf "hello"'
    [wantLines]='hello'
  )

  local -A case3=(
    [name]='multiple arguments joined with newlines'

    [commandLines]='tesht.ListOf "first" "second" "third"'
    [wantLines]=$'first\nsecond\nthird'
  )

  local -A case4=(
    [name]='handles arguments with spaces'

    [commandLines]='tesht.ListOf "hello world" "foo bar"'
    [wantLines]=$'hello world\nfoo bar'
  )

  subtest() {
    local casename=$1

    ## arrange
    eval "$(tesht.Inherit $casename)"

    ## act
    local gotLines=$(eval "$commandLines")

    ## assert
    tesht.AssertGot "$gotLines" "$wantLines"
  }

  tesht.Run ${!case@}
}

# test_declareVar tests that declareVar detects arrays by value shape, not
# merely by a name ending in 's' (era memory a69e08ff25be; tesht #67489).
test_declareVar() {
  local -A case1=(
    [name]='plural name with array-shaped value declares an array'

    [commandLines]='tesht.declareVar names "(a b c)"'
    [wantLines]="declare -a names='(a b c)'"
  )

  local -A case2=(
    [name]='name ending in s but scalar value declares a scalar, not an array'

    [commandLines]='tesht.declareVar showStatus foo'
    [wantLines]="declare showStatus='foo'"
  )

  local -A case3=(
    [name]='trailing-underscore name with array-shaped value declares an array'

    [commandLines]='tesht.declareVar names_ "(a b)"'
    [wantLines]="declare -a names_='(a b)'"
  )

  local -A case4=(
    [name]='ordinary scalar name and value declares a scalar'

    [commandLines]='tesht.declareVar name foo'
    [wantLines]="declare name='foo'"
  )

  subtest() {
    local casename=$1

    ## arrange
    eval "$(tesht.Inherit $casename)"

    ## act
    local gotLines=$(eval "$commandLines")

    ## assert
    tesht.AssertGot "$gotLines" "$wantLines"
  }

  tesht.Run ${!case@}
}

# test_Inherit tests that Inherit creates an array from array notation when a key is plural.
test_Inherit() {
  ## arrange
  local -A map=([values]='( 0 1 )')

  ## act
  local gotLines rc
  eval "$(tesht.Inherit map)" && rc=$? || rc=$?
  gotLines=$(declare -p values)

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" 'declare -a values=([0]="0" [1]="1")'
  END
}

# test_test tests that test tests.
test_test() {
  local -A case1=(
    [name]='report a failing subtest'

    [commandLines]='tesht.test "$testSource" test_fail'
    [testSource]='test_fail() {
      local -A case=([name]=slug)
      subtest() { return 1; }
      tesht.Run case
    }'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_fail/slug$CR--- $FailT${Tab}0ms${Tab}${YellowT}test_fail/slug$ResetT"
  )

  local -A case2=(
    [name]='report a fatal subtest'

    [commandLines]='tesht.test "$testSource" test_fatal'
    [testSource]='test_fatal() {
      local -A case=([name]=slug)
      subtest() { return 128; }
      tesht.Run case
    }'
    [wantLines]="=== $RunT$Tab$Tab${Tab}test_fatal/slug$CR--- $FatalT${Tab}0ms${Tab}${YellowT}test_fatal/slug$ResetT"
  )

  subtest() {
    local casename=$1

    ## arrange
    UnixMilliFuncT=mockUnixMilli
    eval "$(tesht.Inherit $casename)"

    ## act
    local gotLines rc
    gotLines=$(eval "$commandLines") && rc=$? || rc=$?

    ## assert
    tesht.AssertGot "$gotLines" "$wantLines"
  }

  tesht.Run ${!case@}
}

# test_StartHttpServer tests that StartHttpServer starts a server and handles errors.
test_StartHttpServer() {
  ## arrange

  # temporary directory
  local dir
  tesht.MktempDir dir || return 128  # fatal if can't make dir
  cd $dir

  # Create a test file for the server to serve
  echo 'test content' >index.html

  local -i pid
  pid=$(tesht.StartHttpServer 8080) || return 128   # fatal if can't start server
  tesht.Defer "kill $pid"

  ## act
  local gotLines rc
  gotLines=$(curl -fsSL http://localhost:8080/index.html) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" "test content"
  END
}

# test_cli_positional_file verifies a positional file arg is recognized + executed end-to-end.
test_cli_positional_file() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  echoLines 'test_one() { :; }' >dummy_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT dummy_test.bash 2>&1) && rc=$? || rc=$?

  [[ $gotLines == *test_one* ]] || { tesht.Log "expected 'test_one' in output, got: $gotLines"; return 1; }
  [[ $gotLines == *PASS* ]] || { tesht.Log "expected 'PASS' marker in output, got: $gotLines"; return 1; }
  tesht.AssertRC $rc 0
}

# test_Defer_failingCommandDoesNotCorruptVerdict verifies tesht #67543's fix:
# a Defer'd cleanup command that fails on a redundant invocation (e.g. a
# second `kill` on an already-reaped PID) must not abort the EXIT trap under
# `set -e` and flip an already-passing test's reported verdict to FAIL.
test_Defer_failingCommandDoesNotCorruptVerdict() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  echoLines \
    'test_passes() {' \
    '  tesht.Defer "false"' \
    '  return 0' \
    '}' \
    >defer_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT defer_test.bash 2>&1) && rc=$? || rc=$?

  [[ $gotLines == *PASS* ]] || { tesht.Log "expected 'PASS' despite failing Defer, got: $gotLines"; return 1; }
  tesht.AssertRC $rc 0
}

# test_cli_multiple_positional_files verifies that two positional files are both executed.
test_cli_multiple_positional_files() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  echoLines 'test_foo() { :; }' >foo_test.bash
  echoLines 'test_bar() { :; }' >bar_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT foo_test.bash bar_test.bash 2>&1) && rc=$? || rc=$?

  [[ $gotLines == *test_foo* ]] || { tesht.Log "expected 'test_foo' in output, got: $gotLines"; return 1; }
  [[ $gotLines == *test_bar* ]] || { tesht.Log "expected 'test_bar' in output, got: $gotLines"; return 1; }
  tesht.AssertRC $rc 0
}

# test_cli_obsoleteFlags_rejected verifies the removed Go-style spellings (-run,
# -run=, bare -j, -j=N) and malformed -j/--jobs/--run values exit 2 with a message
# naming the problem, before any test runs.
test_cli_obsoleteFlags_rejected() {
  local -A case1=([name]='-run REGEXP'         [args]=$(tesht.ListOf -run test_one dummy_test.bash)   [want]='-run was removed; use --run')  # obsolete-flag-reject-test
  local -A case2=([name]='-run=REGEXP'         [args]=$(tesht.ListOf -run=test_one dummy_test.bash)   [want]='-run was removed; use --run')  # obsolete-flag-reject-test
  local -A case3=([name]='bare -j before file' [args]=$(tesht.ListOf -j dummy_test.bash)              [want]='requires a non-negative integer')  # obsolete-flag-reject-test
  local -A case4=([name]='-j last'             [args]=$(tesht.ListOf dummy_test.bash -j)              [want]='requires a non-negative integer')  # obsolete-flag-reject-test
  local -A case5=([name]='-j then flag'        [args]=$(tesht.ListOf -j -x dummy_test.bash)           [want]='requires a non-negative integer')  # obsolete-flag-reject-test
  local -A case6=([name]='-j=N'                [args]=$(tesht.ListOf -j=4 dummy_test.bash)            [want]='use -j N or --jobs=N')  # obsolete-flag-reject-test
  local -A case7=([name]='--jobs last'         [args]=$(tesht.ListOf dummy_test.bash --jobs)          [want]='--jobs requires a non-negative integer')
  local -A case8=([name]='--jobs=abc'          [args]=$(tesht.ListOf --jobs=abc dummy_test.bash)      [want]='--jobs requires a non-negative integer')
  local -A case9=([name]='--run last'          [args]=$(tesht.ListOf dummy_test.bash --run)           [want]='--run requires a regexp')
  local -A case10=([name]='--run then --'      [args]=$(tesht.ListOf --run -- dummy_test.bash)        [want]='--run requires a regexp')
  local -A case11=([name]='-j non-digit'       [args]=$(tesht.ListOf -jx dummy_test.bash)             [want]='-j requires a non-negative integer, got: x')

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    cd $dir
    echoLines 'test_one() { :; }' >dummy_test.bash

    ## act
    local got_ rc
    got_=$($TESHT_PATHT $args 2>&1) && rc=$? || rc=$?

    ## assert
    tesht.AssertRC $rc 2
    [[ $got_ == *"$want"* ]] || { tesht.Log "expected '$want' in: $got_"; return 1; }
    [[ $got_ != *test_one* ]] || { tesht.Log "no test should run: $got_"; return 1; }
  }

  tesht.Run ${!case@}
}

# test_cli_posixFlags_accepted verifies the POSIX/GNU spellings of the name filter
# (--run REGEXP, --run=REGEXP) and the job count (-j N, -jN, --jobs N, --jobs=N).
test_cli_posixFlags_accepted() {
  local -A case1=([name]='--run separate'       [args]=$(tesht.ListOf --run test_one dummy_test.bash)      [want]=one)
  local -A case2=([name]='--run equals'         [args]=$(tesht.ListOf --run=test_one dummy_test.bash)      [want]=one)
  local -A case3=([name]='--run empty = all'    [args]=$(tesht.ListOf --run= dummy_test.bash)              [want]=both)
  local -A case4=([name]='--run dash-led value' [args]=$(tesht.ListOf --run '-*test_one' dummy_test.bash)  [want]=one)
  local -A case5=([name]='-j N'                 [args]=$(tesht.ListOf -j 4 dummy_test.bash)                [want]=both)
  local -A case6=([name]='-jN attached'         [args]=$(tesht.ListOf -j4 dummy_test.bash)                 [want]=both)
  local -A case7=([name]='--jobs N'             [args]=$(tesht.ListOf --jobs 4 dummy_test.bash)            [want]=both)
  local -A case8=([name]='--jobs=N'             [args]=$(tesht.ListOf --jobs=4 dummy_test.bash)            [want]=both)
  local -A case9=([name]='--run after file'     [args]=$(tesht.ListOf dummy_test.bash --run test_one)      [want]=one)

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    cd $dir
    echoLines 'test_one() { :; }' 'test_two() { :; }' >dummy_test.bash

    ## act
    local got_ rc
    got_=$($TESHT_PATHT $args 2>&1) && rc=$? || rc=$?

    ## assert
    tesht.AssertRC $rc 0
    [[ $got_ == *test_one* ]] || { tesht.Log "expected test_one to run: $got_"; return 1; }
    case $want in
      one  ) [[ $got_ != *test_two* ]] || { tesht.Log "expected test_two filtered out: $got_"; return 1; };;
      both ) [[ $got_ == *test_two* ]] || { tesht.Log "expected test_two to run: $got_"; return 1; };;
    esac
  }

  tesht.Run ${!case@}
}

# test_cli_non_file_positional_errors verifies the inverted guard catches test-name-style positionals.
test_cli_non_file_positional_errors() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local gotLines rc=0
  gotLines=$($TESHT_PATHT test_MyFunc 2>&1) || rc=$?

  tesht.AssertRC $rc 2
  [[ $gotLines == *"does not look like a test file"* ]] \
    || { tesht.Log "missing 'does not look like a test file' in stderr: $gotLines"; return 1; }
  [[ $gotLines == *"did you mean: tesht --run test_MyFunc"* ]] \
    || { tesht.Log "missing 'did you mean: tesht -run' in stderr: $gotLines"; return 1; }
}

# test_cli_positional_directory verifies a directory arg expands to *_test.bash files (shallow).
test_cli_positional_directory() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  mkdir -p sub
  echoLines 'test_a() { :; }' >sub/a_test.bash
  echoLines 'test_b() { :; }' >sub/b_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT sub/ 2>&1) && rc=$? || rc=$?

  tesht.AssertRC $rc 0
  [[ $gotLines == *test_a* ]] || { tesht.Log "expected 'test_a' in output, got: $gotLines"; return 1; }
  [[ $gotLines == *test_b* ]] || { tesht.Log "expected 'test_b' in output, got: $gotLines"; return 1; }
}

# test_cli_positional_directory_shallow verifies discovery does NOT recurse.
test_cli_positional_directory_shallow() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  mkdir -p sub/nested
  echoLines 'test_top() { :; }' >sub/top_test.bash
  echoLines 'test_deep() { :; }' >sub/nested/deep_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT sub/ 2>&1) && rc=$? || rc=$?

  tesht.AssertRC $rc 0
  [[ $gotLines == *test_top* ]] || { tesht.Log "expected 'test_top' in output, got: $gotLines"; return 1; }
  [[ $gotLines != *test_deep* ]] || { tesht.Log "test_deep should NOT have been discovered (no recursion), got: $gotLines"; return 1; }
}

# test_cli_positional_directory_empty verifies an empty dir reports a clear error.
test_cli_positional_directory_empty() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  mkdir -p empty

  local gotLines rc=0
  gotLines=$($TESHT_PATHT empty/ 2>&1) || rc=$?

  tesht.AssertRC $rc 2
  [[ $gotLines == *"no *_test.bash files in directory: empty/"* ]] \
    || { tesht.Log "missing expected empty-dir error in stderr: $gotLines"; return 1; }
}

# test_cli_positional_directory_and_file verifies dir + explicit file both run.
test_cli_positional_directory_and_file() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  mkdir -p sub
  echoLines 'test_in_dir() { :; }' >sub/x_test.bash
  echoLines 'test_explicit() { :; }' >other_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT sub/ other_test.bash 2>&1) && rc=$? || rc=$?

  tesht.AssertRC $rc 0
  [[ $gotLines == *test_in_dir* ]] || { tesht.Log "expected 'test_in_dir' in output, got: $gotLines"; return 1; }
  [[ $gotLines == *test_explicit* ]] || { tesht.Log "expected 'test_explicit' in output, got: $gotLines"; return 1; }
}

# test_cli_positional_directory_with_run_filter verifies --run filters tests discovered from a dir.
test_cli_positional_directory_with_run_filter() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  mkdir -p sub
  echoLines 'test_keep() { :; }' 'test_skip() { :; }' >sub/x_test.bash

  local got_ rc
  got_=$($TESHT_PATHT --run test_keep sub/ 2>&1) && rc=$? || rc=$?

  tesht.AssertRC $rc 0
  [[ $got_ == *test_keep* ]] || { tesht.Log "expected 'test_keep' in output, got: $got_"; return 1; }
  [[ $got_ != *test_skip* ]] || { tesht.Log "test_skip should be filtered out, got: $got_"; return 1; }
}

# test_cli_TESHT_TEST_FILE_env_var verifies tesht exports the test file's
# absolute path so test bodies can locate adjacent scripts without falling
# back to $PWD or git rev-parse. Inside the eval'd test source, $BASH_SOURCE
# refers to tesht itself, not the test file -- $TESHT_TEST_FILE is the fix.
test_cli_TESHT_TEST_FILE_env_var() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir
  mkdir -p sub
  echoLines \
    'test_envvar() {' \
    '  [[ -n ${TESHT_TEST_FILE:-} ]] || { echo "TESHT_TEST_FILE unset"; return 1; }' \
    '  [[ $TESHT_TEST_FILE == /* ]] || { echo "TESHT_TEST_FILE not absolute: $TESHT_TEST_FILE"; return 1; }' \
    '  [[ $TESHT_TEST_FILE == */sub/dummy_test.bash ]] || { echo "TESHT_TEST_FILE wrong: $TESHT_TEST_FILE"; return 1; }' \
    '  [[ -f $TESHT_TEST_FILE ]] || { echo "TESHT_TEST_FILE does not exist: $TESHT_TEST_FILE"; return 1; }' \
    '}' >sub/dummy_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT sub/dummy_test.bash 2>&1) && rc=$? || rc=$?

  tesht.AssertRC $rc 0 || { tesht.Log "output: $gotLines"; return 1; }
}

# test_assertion_failure_fails_test verifies that a mid-body assertion failure
# causes the test to FAIL even when a later command returns 0 (#25287).
# Pre-fix, $testname && rc=$? || rc=$? suppressed set -e inside the test body,
# so a failing AssertGot followed by a passing `:` would silently report PASS.
test_assertion_failure_fails_test() {
  local -A case1=(
    [name]='non-subtest: mid-body AssertGot failure overrides rc=0 from final cmd'

    [bodyLines]='test_silent_fail() {
      tesht.AssertGot a b
      :
    }'
    [testname]='test_silent_fail'
  )

  local -A case2=(
    [name]='non-subtest: mid-body AssertRC failure overrides rc=0 from final cmd'

    [bodyLines]='test_silent_fail_rc() {
      tesht.AssertRC 0 1
      :
    }'
    [testname]='test_silent_fail_rc'
  )

  local -A case3=(
    [name]='subtest: mid-body AssertGot failure inside tesht.Run subtest fails test'

    [bodyLines]='test_silent_fail_sub() {
      local -A case=([name]=slug)
      subtest() {
        tesht.AssertGot a b
        :
      }
      tesht.Run case
    }'
    [testname]='test_silent_fail_sub'
  )

  subtest() {
    local casename=$1

    ## arrange
    eval "$(tesht.Inherit $casename)"

    local dir
    tesht.MktempDir dir || return 128
    cd $dir

    echoLines "$bodyLines" >dummy_test.bash

    ## act
    local got_ rc=0
    got_=$($TESHT_PATHT --run $testname dummy_test.bash 2>&1) || rc=$?

    ## assert: tesht's overall exit was non-zero AND the test was reported FAIL
    tesht.Softly <<'    END'
      [[ $rc -ne 0 ]] || { tesht.Log "expected non-zero rc, got rc=$rc; output: $got_"; return 1; }
      [[ $got_ == *FAIL* ]] || { tesht.Log "expected FAIL marker in output, got: $got_"; return 1; }
      [[ $got_ == *$testname* ]] || { tesht.Log "expected '$testname' in output, got: $got_"; return 1; }
    END
  }

  tesht.Run ${!case@}
}

# test_Retry verifies the composable retry middleware (#37012 follow-up).
# Covers: success on first call, --on-exhaust warn (cleanup-race policy used
# by tesht.MktempDir), --on-exhaust fail (default), --on-exhaust silent,
# attempt-count contract, missing-command guard, and unknown-option guard.
# The exhaust-policy cases stub the wrapped command + sleep inside a capture
# subshell so the contract is exercised deterministically without depending
# on filesystem race timing.
test_Retry() {
  local -A case1=(
    [name]='success on first call returns 0 with no output'
    [commandLines]='tesht.Retry -- true'
    [wantrc]=0
    [wantLines]=''
  )

  local -A case2=(
    [name]='on-exhaust warn logs warning and returns 0'
    [commandLines]='sleep() { :; }; tesht.Retry --attempts 3 --on-exhaust warn -- false 2>&1'
    [wantrc]=0
    [wantSubstr]='warning: tesht.Retry: 3 attempts exhausted: false'
  )

  local -A case3=(
    [name]='on-exhaust fail (default) returns 1 with no output'
    [commandLines]='sleep() { :; }; tesht.Retry --attempts 3 -- false'
    [wantrc]=1
    [wantLines]=''
  )

  local -A case4=(
    [name]='on-exhaust silent returns 0 with no output'
    [commandLines]='sleep() { :; }; tesht.Retry --attempts 3 --on-exhaust silent -- false'
    [wantrc]=0
    [wantLines]=''
  )

  local -A case5=(
    [name]='attempts the command N times before giving up'
    # Counts attempts via a stub that appends to a file; expects exactly N.
    [commandLines]='counter=$(mktemp); attempt() { echo x >>"$counter"; return 1; }; sleep() { :; }; tesht.Retry --attempts 4 --on-exhaust silent -- attempt; wc -l <"$counter" | tr -d " "'
    [wantrc]=0
    [wantLines]='4'
  )

  local -A case6=(
    [name]='missing command after options errors with rc=2'
    [commandLines]='tesht.Retry --attempts 2 2>&1'
    [wantrc]=2
    [wantSubstr]='missing command after options'
  )

  local -A case7=(
    [name]='unknown option errors with rc=2'
    [commandLines]='tesht.Retry --bogus foo -- true 2>&1'
    [wantrc]=2
    [wantSubstr]='unknown option: --bogus'
  )

  local -A case8=(
    [name]='accepts trailing command without -- separator'
    [commandLines]='tesht.Retry --attempts 1 true'
    [wantrc]=0
    [wantLines]=''
  )

  subtest() {
    local casename=$1
    local wantSubstr=''
    eval "$(tesht.Inherit $casename)"

    ## act
    local gotLines rc=0
    gotLines=$(eval "$commandLines") && rc=$? || rc=$?

    ## assert: rc always; substring opt-in; exact-want opt-in (skipped if wantSubstr set)
    tesht.AssertRC $rc $wantrc || return 1
    [[ -z $wantSubstr ]] || [[ $gotLines == *"$wantSubstr"* ]] \
      || { tesht.Log "missing substring '$wantSubstr' in: $gotLines"; return 1; }
    [[ -n $wantSubstr ]] || tesht.AssertGot "$gotLines" "$wantLines"
  }

  tesht.Run ${!case@}
}

# test_cli_j_parallel_pass_count verifies -j N produces the same overall
# pass count and exit code as the serial path for the same file (#37833).
test_cli_j_parallel_pass_count() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  echoLines \
    'test_a() { :; }' \
    'test_b() { :; }' \
    'test_c() { :; }' \
    'test_d() { :; }' \
    'test_e() { :; }' \
    >many_test.bash

  local serialTail_ parallelTail_
  serialTail_=$($TESHT_PATHT many_test.bash 2>&1 | tail -1)
  parallelTail_=$($TESHT_PATHT -j 4 many_test.bash 2>&1 | tail -1)

  tesht.Softly <<'  END'
    tesht.AssertGot "$serialTail_" "5/5"
    tesht.AssertGot "$parallelTail_" "5/5"
  END
}

# test_cli_j_parallel_mixed_pass_fail verifies pass/fail bookkeeping and
# overall exit code under -j N when some tests fail (#37833). Without
# per-worker counter capture, the parent would see PassCountT=TestCountT=0
# (workers mutate local copies) and the `failed=1` signal would be lost.
test_cli_j_parallel_mixed_pass_fail() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  echoLines \
    'test_a() { :; }' \
    'test_b() { return 1; }' \
    'test_c() { :; }' \
    'test_d() { :; }' \
    'test_e() { return 1; }' \
    >mixed_test.bash

  local gotLines rc=0
  gotLines=$($TESHT_PATHT -j 3 mixed_test.bash 2>&1) || rc=$?

  tesht.Softly <<'  END'
    tesht.AssertRC $rc 1
    [[ $gotLines == *3/5* ]] || { tesht.Log "expected '3/5' in output, got: $gotLines"; return 1; }
    [[ $gotLines == *test_a* ]] || { tesht.Log "expected 'test_a' in output, got: $gotLines"; return 1; }
    [[ $gotLines == *test_e* ]] || { tesht.Log "expected 'test_e' in output, got: $gotLines"; return 1; }
  END
}

# test_cli_j_parallel_isolation verifies 20 replicated tests all pass under
# -j 4, exercising the per-test MktempDir + fail-flag isolation under
# concurrent execution (#37833 acceptance criterion 2).
test_cli_j_parallel_isolation() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  {
    local -i i
    for (( i = 1; i <= 20; i++ )); do
      printf 'test_rep%d() {\n  local d\n  tesht.MktempDir d || return 128\n  echo hello >"$d/marker"\n  [[ -f "$d/marker" ]] || return 1\n  [[ $(cat "$d/marker") == hello ]] || return 1\n}\n' $i
    done
  } >rep_test.bash

  local gotLines rc
  gotLines=$($TESHT_PATHT -j 4 rep_test.bash 2>&1) && rc=$? || rc=$?

  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    [[ $gotLines == *20/20* ]] || { tesht.Log "expected '20/20' in output, got: $gotLines"; return 1; }
  END
}

# test_cli_j_runs_tests_concurrently verifies -j N runs a file's tests at the
# same time. Each fixture test marks itself started, then waits for all four
# marks: that rendezvous completes only if the tests overlap, however loaded
# the host is. The serial run is the control: there the first test waits
# alone, so it must fail.
test_cli_j_runs_tests_concurrently() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local test
  for test in s1 s2 s3 s4; do
    echo "test_$test() { touch \$BarrierDir/$test; barrierWait; }"
  done >barrier_test.bash
  cat >>barrier_test.bash <<'  END'
  barrierWait() {
    local -i try
    for (( try = 0; try < BarrierTries; try++ )); do
      [[ -e $BarrierDir/s1 && -e $BarrierDir/s2 && -e $BarrierDir/s3 && -e $BarrierDir/s4 ]] && return 0
      sleep 0.1
    done
    return 1
  }
  END

  local parallelOut_ serialOut_
  mkdir par ser
  parallelOut_=$(BarrierDir=$dir/par BarrierTries=100 $TESHT_PATHT -j 4 barrier_test.bash 2>&1 | tail -1)
  serialOut_=$(BarrierDir=$dir/ser BarrierTries=3 $TESHT_PATHT barrier_test.bash 2>&1 | tail -1)

  tesht.Softly <<'  END'
    tesht.AssertGot "$parallelOut_" "4/4"
    [[ $serialOut_ != 4/4 ]] || { tesht.Log "control: serial run must not rendezvous, got $serialOut_"; return 1; }
  END
}

# test_cli_p_matches_serial verifies -p N prints the same results on stdout,
# the same stderr, the same totals and the same exit code as the serial run,
# across a pass, a failure, a skip, a test that writes to stderr and subtests
# that make temp dirs (there tesht.Defer rebuilds the worker's inherited EXIT
# trap, which must not run in the subtest's subshell).
test_cli_p_matches_serial() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  echoLines 'test_a1() { :; }' 'test_a2() { echo a2 complains >&2; }' >a_test.bash
  echoLines 'test_b1() { return 1; }' 'test_b2() { tesht.Skip "not here"; }' >b_test.bash
  # 'tesht''.Run' below is split so this test's own source does not read as a
  # subtest parent to tesht's subtest detection.
  echoLines 'test_c1() { :; }' \
    'test_c2() {' \
    "  local -A case1=([name]='one')" \
    "  local -A case2=([name]='two')" \
    '  subtest() { local d; tesht.MktempDir d; }' \
    '  tesht''.Run ${!case@}' \
    '}' >c_test.bash

  local serialLines parallelLines serialRC=0 parallelRC=0
  serialLines=$($TESHT_PATHT a_test.bash b_test.bash c_test.bash 2>serial.err) || serialRC=$?
  parallelLines=$($TESHT_PATHT -p 3 a_test.bash b_test.bash c_test.bash 2>parallel.err) || parallelRC=$?

  tesht.Softly <<'  END'
    tesht.AssertRC $parallelRC $serialRC
    tesht.AssertRC $parallelRC 1
    tesht.AssertGot "$(normalizeRun "$parallelLines")" "$(normalizeRun "$serialLines")"
    tesht.AssertGot "$(<parallel.err)" "$(<serial.err)"
    tesht.AssertGot "$(<parallel.err)" 'a2 complains'
    [[ $(tail -1 <<<$parallelLines) == 5/6 ]] || { tesht.Log "expected 5/6, got: $parallelLines"; return 1; }
  END
}

# test_cli_p_keeps_argument_order verifies results print in argument order, not
# completion order: the first file's test waits for the last file's mark, so it
# finishes last, yet its results still print first.
test_cli_p_keeps_argument_order() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  barrierFile f1 'f3' >f1_test.bash
  barrierFile f2 '' >f2_test.bash
  barrierFile f3 '' >f3_test.bash

  local gotLines
  gotLines=$(BarrierDir=$dir BarrierTries=100 $TESHT_PATHT -p 3 f1_test.bash f2_test.bash f3_test.bash 2>&1)

  local orderLines
  orderLines=$(normalizeRun "$gotLines" | grep -E -- '^--- ' | grep -oE 'test_f[0-9]')
  tesht.Softly <<'  END'
    tesht.AssertGot "$orderLines" $'test_f1\ntest_f2\ntest_f3'
    tesht.AssertGot "$(tail -1 <<<$gotLines)" '3/3'
  END
}

# test_cli_p_runs_files_concurrently verifies -p N runs files at the same time.
# Each file's test marks itself, then waits for all three marks: the rendezvous
# completes only if the files overlap, however loaded the host is. The serial
# run is the control: there the first file waits alone, so it must fail.
test_cli_p_runs_files_concurrently() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local name
  for name in f1 f2 f3; do
    barrierFile $name 'f1 f2 f3' >${name}_test.bash
  done

  local parallelOut_ serialOut_
  mkdir par ser
  parallelOut_=$(BarrierDir=$dir/par BarrierTries=100 $TESHT_PATHT -p 3 f1_test.bash f2_test.bash f3_test.bash 2>&1 | tail -1)
  serialOut_=$(BarrierDir=$dir/ser BarrierTries=3 $TESHT_PATHT f1_test.bash f2_test.bash f3_test.bash 2>&1 | tail -1)

  tesht.Softly <<'  END'
    tesht.AssertGot "$parallelOut_" "3/3"
    [[ $serialOut_ != 3/3 ]] || { tesht.Log "control: serial run must not rendezvous, got $serialOut_"; return 1; }
  END
}

# test_cli_p_caps_concurrency verifies -p N runs exactly N files at once, at
# most and at least. Each file's test marks itself live, waits until two files
# are live (or two have finished, for the last one), records how many are live,
# then leaves. With -p 2 the highest count recorded must be exactly 2: serial
# never reaches 2 (the first file's wait times out), and an uncapped run
# records 3.
test_cli_p_caps_concurrency() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local name
  for name in f1 f2 f3; do
    cat >${name}_test.bash <<END
test_$name() {
  touch \$LiveDir/$name
  local -i try
  for (( try = 0; try < 100; try++ )); do
    (( \$(ls \$LiveDir | wc -l) >= 2 || \$(ls \$MarkDir | grep -c done) >= 2 )) && break
    sleep 0.1
  done
  sleep 0.3
  ls \$LiveDir | wc -l >\$MarkDir/$name.hw
  sleep 0.3
  rm \$LiveDir/$name
  touch \$MarkDir/$name.done
  (( try < 100 ))
}
END
  done

  local gotOut_
  mkdir live marks
  gotOut_=$(LiveDir=$dir/live MarkDir=$dir/marks $TESHT_PATHT -p 2 f1_test.bash f2_test.bash f3_test.bash 2>&1 | tail -1)

  local highWater_
  highWater_=$(cat marks/f1.hw marks/f2.hw marks/f3.hw | sort -n | tail -1)  # noglob: name them

  tesht.Softly <<'  END'
    tesht.AssertGot "$gotOut_" '3/3'
    tesht.AssertGot "$highWater_" '2'
  END
}

# test_cli_p_flag_forms verifies each accepted spelling honors its value (two
# files rendezvous only if both run at once) and each rejected one exits 2 with
# its own message.
test_cli_p_flag_forms() {
  local -A case1=([name]='-p N'          [args]=$'-p\n2'          [wantOut]='2/2' [tries]=100)
  local -A case2=([name]='-pN'           [args]='-p2'             [wantOut]='2/2' [tries]=100)
  local -A case3=([name]='--file-jobs N' [args]=$'--file-jobs\n2' [wantOut]='2/2' [tries]=100)
  local -A case4=([name]='--file-jobs=N' [args]='--file-jobs=2'   [wantOut]='2/2' [tries]=100)
  local -A case5=([name]='-p 02 is decimal' [args]=$'-p\n02'      [wantOut]='2/2' [tries]=100)
  local -A case6=([name]='-p 1 is serial'   [args]=$'-p\n1'       [wantOut]='1/2' [tries]=5)
  local -A case7=([name]='-p 0 is serial'   [args]=$'-p\n0'       [wantOut]='1/2' [tries]=5)
  local -A case8=([name]='-p=N'          [args]='-p=2'            [wantRC]=2 [wantErr]='-p=N is not supported')
  local -A case9=([name]='-p word'       [args]=$'-p\nx'          [wantRC]=2 [wantErr]='got: x')

  subtest() {
    local casename=$1 wantOut='' wantRC=0 wantErr='' tries=5
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    barrierFile x 'x y' >$dir/x_test.bash
    barrierFile y 'x y' >$dir/y_test.bash

    ## act
    local gotLines rc=0
    gotLines=$(cd $dir && BarrierDir=$dir BarrierTries=$tries $TESHT_PATHT $args x_test.bash y_test.bash 2>$dir/err) || rc=$?

    ## assert
    if [[ -n $wantErr ]]; then
      tesht.AssertRC $rc $wantRC
      [[ $(<$dir/err) == *"$wantErr"* ]] || { tesht.Log "want stderr containing '$wantErr', got: $(<$dir/err)"; return 1; }
    else
      tesht.AssertGot "$(tail -1 <<<$gotLines)" $wantOut
    fi
  }

  tesht.Run ${!case@}
}

# test_cli_p_after_files verifies -p is honored after the file arguments too.
test_cli_p_after_files() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  barrierFile x 'x y' >x_test.bash
  barrierFile y 'x y' >y_test.bash

  local gotOut_
  gotOut_=$(BarrierDir=$dir BarrierTries=100 $TESHT_PATHT x_test.bash y_test.bash -p 2 2>&1 | tail -1)

  tesht.AssertGot "$gotOut_" '2/2'
}

# test_cli_p_composes_with_j verifies -p and -j multiply: four tests, two in
# each of two files, rendezvous only when both files and both tests per file run
# at once. -p 2 alone is the control: each file's two tests run one at a time.
test_cli_p_composes_with_j() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local file
  for file in a b; do
    {
      barrierFile ${file}1 'a1 a2 b1 b2'
      echo "test_${file}2() { touch \$BarrierDir/${file}2; barrierWait 'a1 a2 b1 b2'; }"
    } >${file}_test.bash
  done

  local bothOut_ filesOnlyOut_
  mkdir both files
  bothOut_=$(BarrierDir=$dir/both BarrierTries=100 $TESHT_PATHT -p 2 -j 2 a_test.bash b_test.bash 2>&1 | tail -1)
  filesOnlyOut_=$(BarrierDir=$dir/files BarrierTries=5 $TESHT_PATHT -p 2 a_test.bash b_test.bash 2>&1 | tail -1)

  tesht.Softly <<'  END'
    tesht.AssertGot "$bothOut_" '4/4'
    [[ $filesOnlyOut_ != 4/4 ]] || { tesht.Log "control: -p 2 alone must not rendezvous four tests, got $filesOnlyOut_"; return 1; }
  END
}

# test_cli_p_with_temp_dirs verifies tests that use tesht.MktempDir keep their
# own directories under -p and -j together: a worker's cleanup must not remove
# another worker's results or temp dirs.
test_cli_p_with_temp_dirs() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local file
  for file in a b c d; do
    {
      local -i i
      for (( i = 1; i <= 3; i++ )); do
        printf 'test_%s%d() {\n  local d\n  tesht.MktempDir d || return 128\n  echo %s >$d/marker\n  sleep 0.2\n  [[ $(<$d/marker) == %s ]]\n}\n' $file $i $file $file
      done
    } >${file}_test.bash
  done

  local gotLines rc=0
  gotLines=$($TESHT_PATHT -p 4 -j 2 a_test.bash b_test.bash c_test.bash d_test.bash 2>&1) || rc=$?

  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$(tail -1 <<<$gotLines)" '12/12'
  END
}

# test_testFiles_reports_a_killed_worker verifies a worker that dies without
# reporting fails the run, while the other files' results still print.
test_testFiles_reports_a_killed_worker() {
  local gotLines rc=0
  # shellcheck disable=SC2030,SC2031 # the stub runs in this $( ) on purpose: tesht.testFiles reads the counters it sets there
  gotLines=$(
    tesht.testFile() {
      [[ $1 == b ]] && kill -9 $BASHPID
      echo "ran $1"
      (( TestCountT += 1 ))
      (( PassCountT += 1 ))
    }
    local -i TestCountT=0 PassCountT=0 SkipCountT=0 CacheT=0  # in-process: not the outer run's --cache
    tesht.testFiles '' 1 3 a b c && rc=$? || rc=$?
    echo "rc=$rc counts=$PassCountT/$TestCountT"
  )

  tesht.AssertGot "$gotLines" $'ran a\nran c\nrc=1 counts=2/2'
}

# test_testFiles_reports_an_early_exit verifies a worker whose file exits early
# still reports the counts it had and fails the run, while the other files print.
test_testFiles_reports_an_early_exit() {
  local gotLines rc=0
  # shellcheck disable=SC2030,SC2031 # the stub runs in this $( ) on purpose: tesht.testFiles reads the counters it sets there
  gotLines=$(
    tesht.testFile() {
      (( TestCountT += 1 ))
      (( PassCountT += 1 ))
      [[ $1 == b ]] && exit 3
      echo "ran $1"
    }
    local -i TestCountT=0 PassCountT=0 SkipCountT=0 CacheT=0  # in-process: not the outer run's --cache
    tesht.testFiles '' 1 3 a b c && rc=$? || rc=$?
    echo "rc=$rc counts=$PassCountT/$TestCountT"
  )

  tesht.AssertGot "$gotLines" $'ran a\nran c\nrc=1 counts=3/3'
}

# test_cli_p_term_leaves_no_processes verifies TERM to a -p run stops every
# process its tests started, even a test that keeps respawning children.
test_cli_p_term_leaves_no_processes() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local marker=29.$RANDOM
  local name
  for name in r1 r2; do
    echo "test_$name() { touch $dir/$name.up; while :; do sleep $marker & wait; done; }" >${name}_test.bash
  done

  $TESHT_PATHT -p 2 r1_test.bash r2_test.bash >/dev/null 2>&1 &
  local -i pid=$! try
  for (( try = 0; try < 100; try++ )); do
    [[ -e r1.up && -e r2.up ]] && break
    sleep 0.1
  done
  [[ -e r1.up && -e r2.up ]] || { kill $pid 2>/dev/null; tesht.Log 'both files must be running before TERM'; return 1; }
  sleep 0.3
  kill -TERM $pid
  wait $pid
  sleep 0.5

  local -i survivors
  survivors=$(pgrep -fc "^sleep $marker\$" || true)
  (( survivors == 0 )) || { pkill -f "^sleep $marker\$"; tesht.Log "survivors: $survivors"; return 1; }
}

# test_cli_p_workers_read_dev_null verifies a worker's tests read stdin from
# /dev/null, as in a serial background run, not the caller's input.
test_cli_p_workers_read_dev_null() {
  local dir
  tesht.MktempDir dir || return 128
  cd $dir

  local name
  for name in a b; do
    echo "test_$name() { local line=''; read -r line; [[ -z \$line ]]; }" >${name}_test.bash
  done

  local gotOut_
  gotOut_=$(echo caller input | $TESHT_PATHT -p 2 a_test.bash b_test.bash 2>&1 | tail -1)

  tesht.AssertGot "$gotOut_" '2/2'
}

# test_liveWorkers_ignores_pids_that_are_not_running_jobs verifies the stop
# targets only this shell's running jobs: a pid that is not one (a finished
# worker's, possibly reused by another process) is never signalled.
test_liveWorkers_ignores_pids_that_are_not_running_jobs() {
  local gotLines
  gotLines=$(
    sleep 5 &
    local job=$!
    echo "job=$(tesht.liveWorkers $job) other=$(tesht.liveWorkers $$)"
    kill $job
  )

  [[ $gotLines =~ ^job=[0-9]+\ other=$ ]] || { tesht.Log "want the job listed and the other pid not, got: $gotLines"; return 1; }
}

# test_liveWorkers_lists_a_stopped_job verifies a stopped worker is still stopped
# on interrupt and still holds its slot: it is unreaped, so its pid is its own.
test_liveWorkers_lists_a_stopped_job() {
  # A shell of its own with job control, as an interactive caller has: only under
  # job control does bash record that a job stopped.
  local gotLines
  gotLines=$(bash -c 'set -m; source "$1"; sleep 5 & job=$!; kill -STOP $job; sleep 0.3; echo "job=$(tesht.liveWorkers $job)"; kill -KILL $job' _ $TESHT_PATHT)

  [[ $gotLines =~ ^job=[0-9]+$ ]] || { tesht.Log "want the stopped job listed, got: $gotLines"; return 1; }
}

# test_testFiles_ignores_the_callers_jobs verifies a caller that sourced tesht and
# holds a background job of its own gets its results without waiting for that job,
# and gets its own TERM trap back. TERM, not INT: a caller started with `&` from a
# non-interactive shell (loadslot run, `tesht ... &`) has SIGINT ignored on entry,
# and bash refuses to trap a signal ignored on entry, so an INT trap could never
# be observed there; testFiles restores INT, TERM and HUP by the same path.
test_testFiles_ignores_the_callers_jobs() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  local name
  for name in one two; do
    echo "test_$name() { :; }" >$dir/${name}_test.bash
  done

  ## act
  local gotLines
  gotLines=$(
    sleep 30 &
    local callerJob=$!
    trap 'echo mine' TERM
    local -i TestCountT=0 PassCountT=0 SkipCountT=0 start=$SECONDS rc=0
    tesht.testFiles '' 1 1 $dir/one_test.bash $dir/two_test.bash >/dev/null 2>&1 || rc=$?
    echo "rc=$rc passed=$PassCountT secs=$(( SECONDS - start )) caller=$(tesht.liveWorkerCount $callerJob) trap=$(trap -p TERM)"
    kill $callerJob
  )

  ## assert
  local want="rc=0 passed=2 secs=[0-9] caller=1 trap=trap -- 'echo mine' SIGTERM"
  [[ $gotLines =~ ^$want$ ]] || { tesht.Log "want: $want"; tesht.Log "got:  $gotLines"; return 1; }
}

# test_workerCounts_requires_five_integers verifies a worker's counter file is
# trusted only when complete: a truncated one counts as a failed worker.
test_workerCounts_requires_five_integers() {
  local -A case1=([name]='complete'  [content]='3 3 0 0 0' [wantRC]=0)
  local -A case2=([name]='truncated' [content]='3 3'       [wantRC]=1)
  local -A case3=([name]='garbage'   [content]='3 x 0 0 0' [wantRC]=1)
  local -A case4=([name]='six'       [content]='3 3 0 0 0 0' [wantRC]=1)
  local -A case5=([name]='negative'  [content]='3 -3 0 0 0' [wantRC]=1)
  local -A case6=([name]='empty'     [content]=''          [wantRC]=1)

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    echo $content >$dir/0.cnt

    ## act
    local rc=0
    tesht.workerCounts $dir/0.cnt >/dev/null || rc=$?

    ## assert
    tesht.AssertRC $rc $wantRC
  }

  tesht.Run ${!case@}
}

# barrierFile prints a test file whose one test, test_`name`, marks itself in
# $BarrierDir and then waits for every mark in `waitFor` (space-separated; empty
# waits for nothing). barrierWait tries $BarrierTries times, 0.1s apart.
barrierFile() {
  local name=$1 waitFor=$2
  echo "test_$name() { touch \$BarrierDir/$name; barrierWait '$waitFor'; }"
  cat <<'  END'
  barrierWait() {
    local -i try ready
    local mark IFS=' '  # tesht runs test sources under IFS=$'\n'; the marks are space-separated
    for (( try = 0; try < BarrierTries; try++ )); do
      ready=1
      for mark in $1; do
        [[ -e $BarrierDir/$mark ]] || ready=0
      done
      (( ready )) && return 0
      sleep 0.1
    done
    return 1
  }
  END
}

# normalizeRun strips what legitimately differs between runs of the same files:
# colors, durations and carriage-return progress lines.
normalizeRun() {
  tr '\r' '\n' <<<$1 | sed 's/\x1b\[[0-9;]*m//g; s/[0-9][0-9]*ms/Nms/g' | grep -v '^[[:space:]]*$'
}


# cacheRepo makes a git repo in `dir`/repo holding one test file, a_test.bash,
# whose test_a appends a line to `dir`/runs each time it executes (outside the
# repo, so counting runs does not change the cache key), then runs `body`.
cacheRepo() {
  local dir=$1 body=${2:-:}
  mkdir $dir/repo
  git -C $dir/repo init -q --template=
  echo "test_a() { echo ran >>$dir/runs; $body; }" >$dir/repo/a_test.bash
  echo helper >$dir/repo/lib.txt
  git -C $dir/repo add -A
  git -C $dir/repo -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm first
}

# runCached runs tesht --cache (plus `args`) on a_test.bash in `dir`/repo with
# the cache under `dir`/cache, and prints the last line of its output.
runCached() {
  local dir=$1
  local -a args=( "${@:2}" )
  (cd $dir/repo && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache "${args[@]}" a_test.bash 2>&1) | tail -1
}

# runCount prints how many times a fixture test has executed.
runCount() {
  local dir=$1
  [[ -e $dir/runs ]] && grep -c . $dir/runs || echo 0
}

# test_cli_cache_replays_a_pass verifies --cache runs an unchanged passing file
# once: the second run replays its results, marked CACHED, without executing it.
test_cli_cache_replays_a_pass() {
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir

  local firstOut_ secondLines
  firstOut_=$(runCached $dir)
  secondLines=$(cd $dir/repo && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache a_test.bash 2>&1)

  tesht.Softly <<'  END'
    tesht.AssertGot "$firstOut_" '1/1'
    tesht.AssertGot "$(tail -1 <<<$secondLines)" '1/1'
    [[ $secondLines == *'--- CACHED'*a_test.bash* ]] || { tesht.Log "want a CACHED line, got: $secondLines"; return 1; }
    tesht.AssertGot "$(runCount $dir)" '1'
  END
}

# test_cli_cache_misses_when_an_input_changes verifies each input in the key
# makes the next run execute the file again.
test_cli_cache_misses_when_an_input_changes() {
  local -A case1=([name]='test file edited'     [change]='echo "test_b() { :; }" >>a_test.bash')
  local -A case2=([name]='other tracked file'   [change]='echo x >other.txt; git add other.txt')
  local -A case3=([name]='untracked file'       [change]='echo x >scratch.txt')
  local -A case4=([name]='new commit'           [change]='echo y >more.txt; git add more.txt; git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm second')
  local -A case5=([name]='--run filter'         [change]=':' [runArgs]=$'--run\ntest_a')
  local -A case6=([name]='TESHT_CACHE_KEY'      [change]=':' [env]='TESHT_CACHE_KEY=v2')
  local -A case7=([name]='TESHT_NO_SKIP'        [change]=':' [env]='TESHT_NO_SKIP=1')
  local -A case8=([name]='-j value'             [change]=':' [runArgs]=$'-j\n2')
  local -A case10=([name]='tracked file edited, unstaged' [change]='echo x >>lib.txt')
  local -A case9=([name]='-x trace mode'        [change]=':' [runArgs]='-x')
  local -A case11=([name]='untracked file mode' [change]='chmod -x tool.sh' [setup]='printf "#!/bin/sh\n" >tool.sh; chmod +x tool.sh')

  subtest() {
    local casename=$1 runArgs='' env='' setup=':'
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    cacheRepo $dir
    (cd $dir/repo && eval $setup)
    runCached $dir >/dev/null
    runCached $dir >/dev/null
    # Unchanged, the second run is a hit: a miss below is caused by the change.
    [[ $(runCount $dir) == 1 ]] || { tesht.Log "want a hit before the change, got $(runCount $dir) runs"; return 1; }

    ## act
    (cd $dir/repo && eval $change)
    (cd $dir/repo && env $env XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache $runArgs a_test.bash >/dev/null 2>&1)

    ## assert
    tesht.AssertGot "$(runCount $dir)" '2'
  }

  tesht.Run ${!case@}
}

# test_cli_cache_never_stores_a_failure verifies a failing file runs every time.
test_cli_cache_never_stores_a_failure() {
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir 'return 1'

  local firstOut_ secondOut_
  firstOut_=$(runCached $dir)
  secondOut_=$(runCached $dir)

  tesht.Softly <<'  END'
    tesht.AssertGot "$firstOut_" '0/1'
    tesht.AssertGot "$secondOut_" '0/1'
    tesht.AssertGot "$(runCount $dir)" '2'
  END
}

# test_cli_cache_is_opt_in verifies a run without --cache neither reads a
# matching stored entry nor creates a cache.
test_cli_cache_is_opt_in() {
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir
  runCached $dir >/dev/null

  (cd $dir/repo && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT a_test.bash >/dev/null 2>&1)
  (cd $dir/repo && XDG_CACHE_HOME=$dir/fresh $TESHT_PATHT a_test.bash >/dev/null 2>&1)

  tesht.Softly <<'  END'
    tesht.AssertGot "$(runCount $dir)" '3'
    [[ ! -e $dir/fresh ]] || { tesht.Log 'a run without --cache wrote a cache'; return 1; }
  END
}

# test_cli_cache_outside_git_runs_uncached verifies a file outside any git work
# tree runs every time, with a warning on stderr.
test_cli_cache_outside_git_runs_uncached() {
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/plain
  echo "test_a() { echo ran >>$dir/runs; }" >$dir/plain/a_test.bash
  # Precondition: the temp dir is outside every git work tree (tesht ignores GIT_CEILING_DIRECTORIES).
  ! git -C $dir/plain rev-parse --is-inside-work-tree >/dev/null 2>&1 || { tesht.Log "precondition: $dir is inside a git work tree"; return 128; }

  local errLines
  (cd $dir/plain && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache a_test.bash >/dev/null 2>$dir/err)
  (cd $dir/plain && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache a_test.bash >/dev/null 2>&1)
  errLines=$(<$dir/err)

  tesht.Softly <<'  END'
    tesht.AssertGot "$(runCount $dir)" '2'
    [[ $errLines == *'not in a git work tree'* ]] || { tesht.Log "want a warning, got: $errLines"; return 1; }
  END
}

# test_cli_cache_runs_when_an_entry_is_partial verifies a stored entry missing a
# part (here its stdout) is not replayed: the file runs again.
test_cli_cache_runs_when_an_entry_is_partial() {
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir
  runCached $dir >/dev/null

  local entry_
  entry_=$(find $dir/cache/tesht -mindepth 1 -maxdepth 1 -type d ! -name '.tmp.*' | head -n 1)
  [[ -n "$entry_" ]] || { tesht.Log 'the first run stored no entry'; return 1; }
  rm -- "$entry_"/out
  runCached $dir >/dev/null

  tesht.AssertGot "$(runCount $dir)" '2'
}

# test_cli_cache_replays_output_faithfully verifies a replay prints what the run
# printed: its result lines on stdout, its stderr, and its skip count.
test_cli_cache_replays_output_faithfully() {
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir 'echo note >&2'
  echo 'test_s() { tesht.Skip "later"; }' >>$dir/repo/a_test.bash
  git -C $dir/repo add -A

  local firstLines secondLines
  firstLines=$(cd $dir/repo && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache a_test.bash 2>$dir/first.err)
  secondLines=$(cd $dir/repo && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache a_test.bash 2>$dir/second.err)

  tesht.Softly <<'  END'
    tesht.AssertGot "$(normalizeRun "$secondLines" | grep -v -- '--- CACHED')" "$(normalizeRun "$firstLines")"
    tesht.AssertGot "$(<$dir/second.err)" "$(<$dir/first.err)"
    [[ $(<$dir/first.err) == *note* ]] || { tesht.Log "the fixture's stderr never reached tesht's stderr: $(<$dir/first.err)"; return 1; }
    [[ $secondLines == *'(1 skipped)'* ]] || { tesht.Log "want the skip count, got: $secondLines"; return 1; }
    tesht.AssertGot "$(runCount $dir)" '1'
  END
}

# test_cli_runs_without_home verifies plain tesht, without --cache, needs no HOME.
test_cli_runs_without_home() {
  local dir
  tesht.MktempDir dir || return 128
  echo 'test_a() { :; }' >$dir/a_test.bash

  local gotOut_
  gotOut_=$(cd $dir && env -u HOME -u XDG_CACHE_HOME $TESHT_PATHT a_test.bash 2>&1 | tail -1)

  tesht.AssertGot "$gotOut_" '1/1'
}

# test_cli_cache_misses_an_unstaged_edit_before_any_commit verifies a repo with
# no commit yet still keys its work tree: editing a staged helper without
# staging the edit makes the next run execute.
test_cli_cache_misses_an_unstaged_edit_before_any_commit() {
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/repo
  git -C $dir/repo init -q --template=
  echo "test_a() { echo ran >>$dir/runs; }" >$dir/repo/a_test.bash
  echo helper >$dir/repo/lib.txt
  git -C $dir/repo add -A
  runCached $dir >/dev/null

  echo x >>$dir/repo/lib.txt
  runCached $dir >/dev/null

  tesht.AssertGot "$(runCount $dir)" '2'
}

# test_cli_cache_does_not_store_a_run_that_changed_the_repo verifies the key is
# checked again after the run: a file whose test edits the repo is not stored.
test_cli_cache_does_not_store_a_run_that_changed_the_repo() {
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir "echo x >>$dir/repo/lib.txt"
  runCached $dir >/dev/null
  (cd $dir/repo && git checkout -q -- lib.txt)
  runCached $dir >/dev/null

  tesht.AssertGot "$(runCount $dir)" '2'
}

# test_cli_cache_composes_with_p verifies --cache under -p replays both files
# on the second run, in argument order.
test_cli_cache_composes_with_p() {
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir
  echo "test_b() { echo ran >>$dir/runs; }" >$dir/repo/b_test.bash
  git -C $dir/repo add -A

  local secondLines
  (cd $dir/repo && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache -p 2 a_test.bash b_test.bash >/dev/null 2>&1)
  secondLines=$(cd $dir/repo && XDG_CACHE_HOME=$dir/cache $TESHT_PATHT --cache -p 2 a_test.bash b_test.bash 2>&1)

  local cachedLines
  cachedLines=$(grep -oE 'CACHED.*' <<<$secondLines | tr -s '\t ' ' ')

  tesht.Softly <<'  END'
    tesht.AssertGot "$cachedLines" $'CACHED a_test.bash\nCACHED b_test.bash'
    tesht.AssertGot "$(tail -1 <<<$secondLines)" '2/2'
    tesht.AssertGot "$(runCount $dir)" '2'
  END
}

# test_replayEntry_keeps_trailing_newlines verifies a replay writes the stored
# output byte for byte.
test_replayEntry_keeps_trailing_newlines() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/e
  echo '1 1 0' >$dir/e/cnt
  printf 'a\n\n' >$dir/e/out
  : >$dir/e/err

  ## act
  local got_
  got_=$(CacheDirT=$dir; local -i TestCountT=0 PassCountT=0 SkipCountT=0; tesht.replayEntry $dir/e f; echo x)

  ## assert
  tesht.AssertGot "$got_" $'a\n\n--- CACHED\tf\nx'
}

# test_cacheKey_fails_closed_when_a_hash_fails verifies an unreadable tesht binary
# yields no key rather than a key that omits it.
test_cacheKey_fails_closed_when_a_hash_fails() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir

  ## act
  local got_
  got_=$(TeshtPathT=$dir/missing; tesht.cacheKey $dir/repo/a_test.bash '' 1 2>/dev/null)

  ## assert
  tesht.AssertGot "$got_" ''
}

# test_git_ignores_inherited_locations verifies git runs on the given repo even
# when a caller exported variables that point elsewhere.
test_git_ignores_inherited_locations() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir

  ## act
  local got_
  git init -q --template= $dir/other
  got_=$(GIT_DIR=$dir/other/.git GIT_WORK_TREE=$dir/other GIT_INDEX_FILE=$dir/other/.git/index GIT_COMMON_DIR=$dir/nowhere GIT_OBJECT_DIRECTORY=$dir/nowhere tesht.git $dir/repo rev-parse --show-toplevel 2>&1)

  ## assert
  tesht.AssertGot "$got_" "$(realpath $dir/repo)"
}

# test_cacheKey_fails_closed_when_the_file_cannot_be_read verifies an unreadable
# test file yields no key. Git's own read of the file fails first, so this covers
# the contract, not the file hash line in particular.
test_cacheKey_fails_closed_when_the_file_cannot_be_read() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir
  chmod 000 $dir/repo/a_test.bash
  [[ ! -r $dir/repo/a_test.bash ]] || return 128  # root reads anything

  ## act
  local got_
  got_=$(TeshtPathT=$TESHT_PATHT; tesht.cacheKey $dir/repo/a_test.bash '' 1 2>/dev/null)
  chmod 644 $dir/repo/a_test.bash

  ## assert
  tesht.AssertGot "$got_" ''
}

# test_cli_cache_dir_with_a_space verifies a cache path holding a space is used
# as one path: the second run is a hit and nothing is made beside it.
test_cli_cache_dir_with_a_space() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir
  mkdir "$dir/my cache"

  ## act
  local i
  for i in 1 2; do
    (cd $dir/repo && XDG_CACHE_HOME="$dir/my cache" $TESHT_PATHT --cache a_test.bash >/dev/null 2>&1)
  done

  ## assert
  local entries_
  entries_=$(find $dir -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort | paste -sd ' ')
  tesht.Softly <<'  END'
    tesht.AssertGot "$(runCount $dir)" '1'
    tesht.AssertGot "$entries_" 'my cache repo runs'
    [[ ! -e $dir/repo/cache ]] || { tesht.Log 'a cache dir was made in the repo'; return 1; }
  END
}

# test_cli_cache_does_not_read_an_untracked_fifo verifies an untracked FIFO never
# blocks a run (git does not list FIFOs as untracked; tesht reads only regular files).
test_cli_cache_does_not_read_an_untracked_fifo() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir
  mkfifo $dir/repo/pipe

  ## act
  local rc=0
  (cd $dir/repo && XDG_CACHE_HOME=$dir/cache timeout 20 $TESHT_PATHT --cache a_test.bash >/dev/null 2>&1) || rc=$?

  ## assert
  tesht.AssertRC $rc 0
}

# test_cli_cache_untracked_nested_repo_runs_uncached verifies a file in a repo
# holding an untracked nested repo is never replayed: git does not list the
# nested repo's files, so an edit there could not change the key.
test_cli_cache_untracked_nested_repo_runs_uncached() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir
  git init -q --template= $dir/repo/sub
  echo one >$dir/repo/sub/data.txt

  ## act
  runCached $dir >/dev/null
  echo two >$dir/repo/sub/data.txt
  runCached $dir >/dev/null

  ## assert
  tesht.AssertGot "$(runCount $dir)" '2'
}

## helpers

echoLines() {
  local IFS=$NL
  echo "$*"
}

# skipRun writes `bodyLines` to a test file in `dir` and runs tesht on it as a
# subprocess (TESHT_NO_SKIP unset unless `noSkip` is 1). It prints the result
# lines normalized for comparison: one line per `---` result, then the result
# and P/T lines, with colors stripped, durations as Nms and tabs as one space.
# Its own exit status is tesht's; stderr goes to `dir`/err.
skipRun() {
  local dir=$1 bodyLines=$2 noSkip=${3:-0}
  local -a args=( "${@:4}" )
  echoLines "$bodyLines" >$dir/case_test.bash
  local outLines rc
  if (( noSkip )); then
    outLines=$(cd $dir && TESHT_NO_SKIP=1 $TESHT_PATHT "${args[@]}" case_test.bash 2>$dir/err) && rc=$? || rc=$?
  else
    outLines=$(cd $dir && env -u TESHT_NO_SKIP $TESHT_PATHT "${args[@]}" case_test.bash 2>$dir/err) && rc=$? || rc=$?
  fi
  local normLines
  normLines=$(tr '\r' '\n' <<<"$outLines" | sed 's/\x1b\[[0-9;]*m//g; s/[0-9][0-9]*ms/Nms/g; s/\t\t*/ /g' | grep -v '^=== RUN' | grep -v '^[[:space:]]*$')
  grep '^--- ' <<<"$normLines" || true
  grep -v '^--- ' <<<"$normLines" | tail -2
  return $rc
}

# test_MainSkip checks tesht.Skip's reporting and the FAIL-wins rule, plus the
# failures that skipping depends on no longer being masked.
test_MainSkip() {
  local -A case1=([name]='skipped test'
    [bodyLines]=$'test_ok() { :; }\ntest_s() { tesht.Skip "not yet"; return 1; }'
    [wantLines]=$'--- PASS Nms test_ok\n--- SKIP Nms test_s: not yet\nPASS Nms (1 skipped)\n1/1' [wantRC]=0)
  local -A case2=([name]='skipped subtest'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b); subtest() { [[ $1 == a ]] || tesht.Skip why; }; tesht.Run a b; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- SKIP Nms test_t/b: why\nPASS Nms (1 skipped)\n1/1' [wantRC]=0)
  local -A case3=([name]='fail then skip in a test is FAIL'
    [bodyLines]=$'test_f() { tesht.AssertGot a b >/dev/null; tesht.Skip late; }'
    [wantLines]=$'--- FAIL Nms test_f\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case4=([name]='fail then skip in a subtest is FAIL'
    [bodyLines]=$'test_t() { local -A x=([name]=x); subtest() { tesht.AssertGot a b >/dev/null; tesht.Skip late; }; tesht.Run x; }'
    [wantLines]=$'--- FAIL Nms test_t/x\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case5=([name]='fail then exit 0 is FAIL'
    [bodyLines]=$'test_f() { tesht.AssertGot a b >/dev/null; exit 0; }'
    [wantLines]=$'--- FAIL Nms test_f\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case6=([name]='late skip after a failed subtest is refused'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b); subtest() { [[ $1 == b ]]; }; tesht.Run a b; tesht.Skip late; }'
    [wantLines]=$'--- FAIL Nms test_t/a\n--- PASS Nms test_t/b\nFAIL Nms\n1/2' [wantRC]=1 [wantErr]='tesht.Skip: ignored')
  local -A case7=([name]='failed subtest then a 0-returning command is FAIL'
    [bodyLines]=$'test_t() { local -A a=([name]=a); subtest() { return 1; }; tesht.Run a; tesht.Log done; }'
    [wantLines]=$'--- FAIL Nms test_t/a\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case8=([name]='assertion before Run with a passing subtest is FAIL'
    [bodyLines]=$'test_t() { tesht.AssertGot a b >/dev/null; local -A a=([name]=a); subtest() { :; }; tesht.Run a; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FAIL Nms test_t\nFAIL Nms\n1/2' [wantRC]=1)
  local -A case9=([name]='assertion before Run with a skipped subtest is FAIL'
    [bodyLines]=$'test_t() { tesht.AssertGot a b >/dev/null; local -A a=([name]=a); subtest() { tesht.Skip s; }; tesht.Run a; }'
    [wantLines]=$'--- SKIP Nms test_t/a: s\n--- FAIL Nms test_t\nFAIL Nms (1 skipped)\n0/1' [wantRC]=1)
  local -A case10=([name]='assertion after Run is FAIL'
    [bodyLines]=$'test_t() { local -A a=([name]=a); subtest() { :; }; tesht.Run a; tesht.AssertGot a b >/dev/null; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FAIL Nms test_t\nFAIL Nms\n1/2' [wantRC]=1)
  local -A case11=([name]='dashes in a reason are rendered safely'
    [bodyLines]=$'test_s() { tesht.Skip "waiting on --- FAIL and ---- FATAL"; }'
    [wantLines]=$'--- SKIP Nms test_s: waiting on -- FAIL and -- FATAL\nPASS Nms (1 skipped)\n0/0' [wantRC]=0)
  local -A case12=([name]='one failing subtest counts once'
    [bodyLines]=$'test_t() { local -A x=([name]=x); subtest() { tesht.AssertGot a b >/dev/null; }; tesht.Run x; }'
    [wantLines]=$'--- FAIL Nms test_t/x\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case13=([name]='middle of three subtests fails'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b) c=([name]=c); subtest() { [[ $1 != b ]] || tesht.AssertGot a b >/dev/null; }; tesht.Run a b c; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FAIL Nms test_t/b\n--- PASS Nms test_t/c\nFAIL Nms\n2/3' [wantRC]=1)
  local -A case14=([name]='failed subtest survives a later exit 0'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b); subtest() { [[ $1 == b ]]; }; tesht.Run a b; exit 0; }'
    [wantLines]=$'--- FAIL Nms test_t/a\n--- PASS Nms test_t/b\nFAIL Nms\n1/2' [wantRC]=1)
  local -A case15=([name]='skip in a Defer is refused'
    [bodyLines]=$'test_d() { tesht.Defer "tesht.Skip late"; :; }'
    [wantLines]=$'--- PASS Nms test_d\nPASS Nms\n1/1' [wantRC]=0 [wantErr]='tesht.Skip: ignored')
  local -A case16=([name]='fail then skip in the last subtest'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b); subtest() { [[ $1 == a ]] && return; tesht.AssertGot x y >/dev/null; tesht.Skip s; }; tesht.Run a b; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FAIL Nms test_t/b\nFAIL Nms\n1/2' [wantRC]=1)
  local -A case17=([name]='skip after all subtests skipped is refused'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b); subtest() { tesht.Skip s; }; tesht.Run a b; tesht.Skip late; }'
    [wantLines]=$'--- SKIP Nms test_t/a: s\n--- SKIP Nms test_t/b: s\nPASS Nms (2 skipped)\n0/0' [wantRC]=0 [wantErr]='tesht.Skip: ignored')
  local -A case18=([name]='failing subtest then skipped subtest'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b); subtest() { [[ $1 == b ]] && tesht.Skip s; return 1; }; tesht.Run a b; }'
    [wantLines]=$'--- FAIL Nms test_t/a\n--- SKIP Nms test_t/b: s\nFAIL Nms (1 skipped)\n0/1' [wantRC]=1)
  local -A case19=([name]='skipped subtest then failing subtest'
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b); subtest() { [[ $1 == a ]] && tesht.Skip s; return 1; }; tesht.Run a b; }'
    [wantLines]=$'--- SKIP Nms test_t/a: s\n--- FAIL Nms test_t/b\nFAIL Nms (1 skipped)\n0/1' [wantRC]=1)
  local -A case20=([name]='nested $() skip is refused'
    [bodyLines]=$'test_n() { local x_; x_=$(tesht.Skip inner); :; }'
    [wantLines]=$'--- PASS Nms test_n\nPASS Nms\n1/1' [wantRC]=0 [wantErr]='tesht.Skip: ignored')
  local -A case21=([name]='a newline in a reason prints on one line'
    [bodyLines]=$'test_s() { tesht.Skip "two\nlines"; }'
    [wantLines]=$'--- SKIP Nms test_s: two lines\nPASS Nms (1 skipped)\n0/0' [wantRC]=0)
  local -A case22=([name]='TESHT_NO_SKIP runs a passing body'
    [bodyLines]=$'test_s() { tesht.Skip x; :; }' [noSkip]=1
    [wantLines]=$'--- PASS Nms test_s\nPASS Nms\n1/1' [wantRC]=0 [wantErr]='tesht.Skip: ignored')
  local -A case23=([name]='TESHT_NO_SKIP runs a failing body'
    [bodyLines]=$'test_s() { tesht.Skip x; return 1; }' [noSkip]=1
    [wantLines]=$'--- FAIL Nms test_s\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case25=([name]='test-level 128 after passing subtests is FATAL'
    [bodyLines]=$'test_t() { local -A a=([name]=a); subtest() { :; }; tesht.Run a; return 128; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FATAL Nms test_t\nFAIL Nms\n1/2' [wantRC]=1)
  local -A case26=([name]='test-level 128 after passing subtests is FATAL under -j 2' [jobsArg]=2
    [bodyLines]=$'test_t() { local -A a=([name]=a); subtest() { :; }; tesht.Run a; return 128; }\ntest_u() { :; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FATAL Nms test_t\n--- PASS Nms test_u\nFAIL Nms\n2/3' [wantRC]=1)
  local -A case27=([name]='skip before tesht.Run is a plain skip'
    [bodyLines]=$'test_t() { tesht.Skip early; local -A a=([name]=a); subtest() { :; }; tesht.Run a; }'
    [wantLines]=$'--- SKIP Nms test_t: early\nPASS Nms (1 skipped)\n0/0' [wantRC]=0)
  local -A case28=([name]='passing subtests then return 1 is FAIL'
    [bodyLines]=$'test_t() { local -A a=([name]=a); subtest() { :; }; tesht.Run a; return 1; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FAIL Nms test_t\nFAIL Nms\n1/2' [wantRC]=1)
  local -A case29=([name]='failing assertion in a Defer is FAIL'
    [bodyLines]=$'test_d() { tesht.Defer "tesht.AssertGot a b >/dev/null"; :; }'
    [wantLines]=$'--- FAIL Nms test_d\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case30=([name]='a nested run does not disarm the outer test'
    [bodyLines]=$'test_o() { echo "test_in() { :; }" >"$TESHT_TEST_FILE.in_test.bash"; tesht.Main "" "$TESHT_TEST_FILE.in_test.bash" >/dev/null; tesht.AssertGot a b >/dev/null; }'
    [wantLines]=$'--- FAIL Nms test_o\nFAIL Nms\n0/1' [wantRC]=1)
  local -A case31=([name]='a carriage return in a reason prints as a space'
    [bodyLines]=$'test_s() { tesht.Skip "a\rb"; }'
    [wantLines]=$'--- SKIP Nms test_s: a b\nPASS Nms (1 skipped)\n0/0' [wantRC]=0)
  local -A case24=([name]='middle of three subtests fails under -j 2' [jobsArg]=2
    [bodyLines]=$'test_t() { local -A a=([name]=a) b=([name]=b) c=([name]=c); subtest() { [[ $1 != b ]] || tesht.AssertGot a b >/dev/null; }; tesht.Run a b c; }\ntest_u() { :; }'
    [wantLines]=$'--- PASS Nms test_t/a\n--- FAIL Nms test_t/b\n--- PASS Nms test_t/c\n--- PASS Nms test_u\nFAIL Nms\n3/4' [wantRC]=1)

  subtest() {
    local casename=$1
    unset -v wantErr noSkip jobsArg
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    local -a jobArgs=()
    [[ -z ${jobsArg:-} ]] || jobArgs=( -j $jobsArg )

    ## act
    local gotLines rc
    gotLines=$(skipRun $dir "$bodyLines" ${noSkip:-0} "${jobArgs[@]}") && rc=$? || rc=$?

    ## assert
    tesht.AssertGot "$gotLines" "$wantLines"
    tesht.AssertRC $rc $wantRC
    [[ -z ${wantErr:-} ]] || [[ $(<$dir/err) == *"$wantErr"* ]] || { tesht.Log "stderr lacks '$wantErr': $(<$dir/err)"; return 1; }
  }

  tesht.Run ${!case@}
}

# test_MainSkipParallel checks that -j 2 over two files counts a skip in the
# first file once, as a serial run does.
test_MainSkipParallel() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  echoLines 'test_s() { tesht.Skip later; }' 'test_a() { :; }' >$dir/a_test.bash
  echoLines 'test_b() { :; }' >$dir/b_test.bash

  ## act
  local serialLines parallelLines
  serialLines=$(cd $dir && env -u TESHT_NO_SKIP $TESHT_PATHT a_test.bash b_test.bash 2>&1 | sed 's/\x1b\[[0-9;]*m//g; s/[0-9][0-9]*ms/Nms/g' | tail -2)
  parallelLines=$(cd $dir && env -u TESHT_NO_SKIP $TESHT_PATHT -j 2 a_test.bash b_test.bash 2>&1 | sed 's/\x1b\[[0-9;]*m//g; s/[0-9][0-9]*ms/Nms/g' | tail -2)

  ## assert
  tesht.AssertGot "$serialLines" $'PASS\t\tNms\t(1 skipped)\n2/2'
  tesht.AssertGot "$parallelLines" "$serialLines"
}

## the exit reaper (docs/use-cases.md UC-3)

# TopLevelT runs a command outside this run, so a tesht it starts is top-level
# (owns and reaps a run of its own) and a bare tmux in it ignores the caller's
# tmux session.
TopLevelT=( env -u TESHT_RUN_ID -u TESHT_RUN_DIR -u TMUX_TMPDIR -u TMUX )

# needTmux skips the current test when tmux is not installed.
needTmux() {
  command -v tmux >/dev/null || tesht.Skip 'tmux is not installed'
}

# serverAlive reports whether `pid` is a live (not zombie) process named
# "tmux: server".
serverAlive() {
  local pid=$1 stat_='' comm_=''
  { read -r stat_ </proc/$pid/stat; } 2>/dev/null || return 1
  { read -r comm_ </proc/$pid/comm; } 2>/dev/null || return 1
  stat_=${stat_##*) }
  [[ ${stat_:0:1} != Z && $comm_ == 'tmux: server' ]]
}

# processAlive reports whether `pid` is a live (not zombie) process.
processAlive() {
  local pid=$1 stat_=''
  { read -r stat_ </proc/$pid/stat; } 2>/dev/null || return 1
  stat_=${stat_##*) }
  [[ ${stat_:0:1} != Z ]]
}

# serversFixture writes to `file` a test file whose test starts three tmux
# servers the run must reap -- one on `-L x`, one on the default socket and one
# on `-S` inside a tesht.MktempDir dir -- and one it must spare, on a socket in
# $Outside. It records each server's pid in $Out (x.pid, bare.pid, s.pid,
# keep.pid), touches $Out/up, then runs $Hold (default `:`).
serversFixture() {
  local file=$1
  sed 's/^  //' >$file <<'  END'
  test_servers() {
    unset TMUX
    [[ ${TMUX_TMPDIR:-} == /tmp/tesht.run.* ]] || return 1  # never the default socket
    local d
    tesht.MktempDir d || return 128
    tmux -f /dev/null -L x new-session -d sleep 300
    tmux -f /dev/null new-session -d sleep 300
    tmux -f /dev/null -S $d/s new-session -d sleep 300
    tmux -f /dev/null -S $Outside/keep new-session -d sleep 300
    tmux -L x display -p '#{pid}' >$Out/x.pid
    tmux display -p '#{pid}' >$Out/bare.pid
    tmux -S $d/s display -p '#{pid}' >$Out/s.pid
    tmux -S $Outside/keep display -p '#{pid}' >$Out/keep.pid
    touch $Out/up
    eval "${Hold:-:}"
  }
  END
}

# serversGone prints which of the servers serversFixture recorded in `out` are
# still alive, as "name=alive" or "name=gone", one per line.
serversGone() {
  local out=$1 name pid_
  for name in x bare s keep; do
    pid_=''
    [[ ! -s $out/$name.pid ]] || pid_=$(<$out/$name.pid)
    if [[ -n $pid_ ]] && serverAlive "$pid_"; then
      echo $name=alive
    else
      echo $name=gone
    fi
  done
}

# serversEndMs waits up to `limitMs` milliseconds after `startUs` (microseconds,
# from EPOCHREALTIME) for the x, bare and s servers recorded in `out` to be gone,
# and prints the milliseconds it took. It returns 1 if they outlast the limit.
serversEndMs() {
  local out=$1 startUs=$2 limitMs=$3 name
  local -i elapsedMs alive
  while :; do
    elapsedMs=$(( (${EPOCHREALTIME/[.,]/} - startUs) / 1000 ))
    alive=0
    for name in x bare s; do
      ! serverAlive "$(<$out/$name.pid)" || alive=1
    done
    (( alive )) || { echo $elapsedMs; return 0; }
    (( elapsedMs < limitMs )) || { echo $elapsedMs; return 1; }
    sleep 0.05
  done
}

# test_reap_ends_its_tmux_servers_at_exit verifies a run that ends normally ends
# every tmux server listening inside its run directory, whether started with -L,
# with no socket option or with -S under tesht.MktempDir, and spares a server on
# a socket outside it.
test_reap_ends_its_tmux_servers_at_exit() {
  needTmux

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  serversFixture $dir/servers_test.bash
  tesht.Defer "tmux -S $dir/keep kill-server 2>/dev/null"

  ## act
  local rc
  (cd $dir && Out=$dir/out Outside=$dir "${TopLevelT[@]}" $TESHT_PATHT servers_test.bash >stdout 2>stderr) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$(serversGone $dir/out)" $'x=gone\nbare=gone\ns=gone\nkeep=alive'
    tesht.AssertGot "$(<$dir/stderr)" ''
  END
}

# test_reap_runs_when_the_run_is_terminated verifies TERM to a backgrounded
# run's process group ends the run's own tmux servers within the default 2 s
# grace, while a test is still running, exits 143, and signals nothing else: a
# server the test started on a socket outside the run directory survives.
test_reap_runs_when_the_run_is_terminated() {
  needTmux

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  serversFixture $dir/servers_test.bash
  tesht.Defer "tmux -S $dir/keep kill-server 2>/dev/null"

  set -m
  Out=$dir/out Outside=$dir Hold='sleep 30' "${TopLevelT[@]}" $TESHT_PATHT $dir/servers_test.bash >$dir/stdout 2>$dir/stderr &
  local -i pid=$! try
  set +m
  for (( try = 0; try < 100; try++ )); do
    [[ -e $dir/out/up ]] && break
    sleep 0.1
  done
  [[ -e $dir/out/up ]] || { kill -KILL -- -$pid 2>/dev/null; tesht.Log 'the fixture never started its servers'; return 1; }

  ## act
  local -i startUs=${EPOCHREALTIME/[.,]/} rc=0 endedMs inTime=0
  kill -TERM -- -$pid
  # Measured kill-to-gone, serial: 323-1033 ms idle, 511-890 ms with 4 busy loops on 4 CPUs.
  endedMs=$(serversEndMs $dir/out $startUs 2000) && inTime=1
  wait $pid || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 143
    tesht.AssertGot "$(serversGone $dir/out)" $'x=gone\nbare=gone\ns=gone\nkeep=alive'
    (( inTime )) || { tesht.Log "the servers outlived the 2 s grace: ${endedMs}ms"; return 1; }
  END
}

# test_reap_runs_when_the_run_is_signalled verifies INT, TERM and HUP end the
# run's own tmux servers at once while a test is still running, serially and
# under -p, whether the signal goes to the run's process group (Ctrl-C at a
# terminal, a caller tearing down a job) or to the tesht process alone; the run
# exits 128 plus the signal number, and a server on a socket outside the run
# directory survives. (INT to the tesht process alone, serially, waits for the
# running test by bash's design; see docs/design.md "When it runs".)
test_reap_runs_when_the_run_is_signalled() {
  needTmux

  local -A case1=([name]='INT to the group, serial'  [sig]=INT  [to]=group [par]=0 [want]=130 [limitMs]=2000)
  local -A case2=([name]='HUP to tesht, serial'      [sig]=HUP  [to]=pid   [par]=0 [want]=129 [limitMs]=2000)
  local -A case3=([name]='TERM to tesht, serial'     [sig]=TERM [to]=pid   [par]=0 [want]=143 [limitMs]=2000)
  local -A case4=([name]='TERM to tesht, -p'         [sig]=TERM [to]=pid   [par]=2 [want]=143 [limitMs]=4000)
  local -A case5=([name]='INT to tesht, -p'          [sig]=INT  [to]=pid   [par]=2 [want]=130 [limitMs]=4000)
  local -A case6=([name]='INT to the group, -p'      [sig]=INT  [to]=group [par]=2 [want]=130 [limitMs]=4000)
  local -A case7=([name]='HUP to the group, -p'      [sig]=HUP  [to]=group [par]=2 [want]=129 [limitMs]=4000)

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    mkdir $dir/out
    serversFixture $dir/servers_test.bash
    echo 'test_other() { sleep 30; }' >$dir/other_test.bash
    tesht.Defer "tmux -S $dir/keep kill-server 2>/dev/null"
    local -a args=( $dir/servers_test.bash )
    (( par == 0 )) || args=( -p $par $dir/servers_test.bash $dir/other_test.bash )

    # A shell ignores signals that were ignored when it started, and a launcher
    # such as loadslot starts this suite with INT ignored, so restore INT first.
    set -m
    Out=$dir/out Outside=$dir Hold='sleep 30' "${TopLevelT[@]}" --default-signal=INT $TESHT_PATHT "${args[@]}" >$dir/stdout 2>$dir/stderr &
    local -i pid=$! try
    set +m
    # A signal to tesht alone leaves its foreground test running; end it with the group.
    tesht.Defer "kill -KILL -- -$pid 2>/dev/null"
    for (( try = 0; try < 100; try++ )); do
      [[ -e $dir/out/up ]] && break
      sleep 0.1
    done
    [[ -e $dir/out/up ]] || { kill -KILL -- -$pid 2>/dev/null; tesht.Log 'the fixture never started its servers'; return 1; }

    ## act
    local -i startUs=${EPOCHREALTIME/[.,]/} rc=0 endedMs inTime=0
    if [[ $to == group ]]; then
      kill -$sig -- -$pid
    else
      kill -$sig $pid
    fi
    # Serially the reap starts at once: the 2 s grace bounds it. Under -p the
    # workers' groups are stopped first (up to 2 s, then KILL), so the bound is
    # 4 s; measured kill-to-exit under -p: 754-1636 ms idle, 1252-1961 ms with
    # 4 busy loops on 4 CPUs.
    endedMs=$(serversEndMs $dir/out $startUs $limitMs) && inTime=1
    wait $pid || rc=$?

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertRC $rc $want
      tesht.AssertGot "$(serversGone $dir/out)" $'x=gone\nbare=gone\ns=gone\nkeep=alive'
      (( inTime )) || { tesht.Log "the servers outlived ${limitMs}ms: ${endedMs}ms"; return 1; }
    END
  }

  tesht.Run ${!case@}
}

# test_reap_covers_a_killed_worker verifies a -p worker killed before it could
# reap leaves nothing behind: the top-level run reaps its subdirectory.
test_reap_covers_a_killed_worker() {
  needTmux

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  serversFixture $dir/servers_test.bash
  echo 'test_other() { :; }' >$dir/other_test.bash
  tesht.Defer "tmux -S $dir/keep kill-server 2>/dev/null"

  ## act
  # The worker leads its own process group: the test kills its group leader only.
  local rc
  # shellcheck disable=SC2016 # $BASHPID expands in the fixture, not here
  (cd $dir && Out=$dir/out Outside=$dir Hold='kill -KILL $(( $(ps -o pgid= -p $BASHPID) ))' "${TopLevelT[@]}" $TESHT_PATHT -p 2 servers_test.bash other_test.bash >stdout 2>stderr) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 1
    tesht.AssertGot "$(serversGone $dir/out)" $'x=gone\nbare=gone\ns=gone\nkeep=alive'
  END
}

# test_reap_ends_a_workers_servers_when_its_file_ends verifies a -p worker reaps
# its own subdirectory when its file ends, while a sibling worker still runs and
# keeps its server.
test_reap_ends_a_workers_servers_when_its_file_ends() {
  needTmux

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_a() {
    unset TMUX
    [[ ${TMUX_TMPDIR:-} == /tmp/tesht.run.* ]] || return 1  # never the default socket
    tmux -f /dev/null -L a new-session -d sleep 300
    tmux -L a display -p '#{pid}' >$Out/a.pid
  }
  END
  sed 's/^  //' >$dir/b_test.bash <<'  END'
  test_b() {
    unset TMUX
    [[ ${TMUX_TMPDIR:-} == /tmp/tesht.run.* ]] || return 1  # never the default socket
    tmux -f /dev/null -L b new-session -d sleep 300
    tmux -L b display -p '#{pid}' >$Out/b.pid
    local -i try
    for (( try = 0; try < 100; try++ )); do
      [[ -s $Out/a.pid ]] && break
      sleep 0.1
    done
    for (( try = 0; try < 100; try++ )); do
      alive $(<$Out/a.pid) || break
      sleep 0.1
    done
    { alive $(<$Out/a.pid) && echo a=alive || echo a=gone; } >$Out/result
    { alive $(<$Out/b.pid) && echo b=alive || echo b=gone; } >>$Out/result
  }
  alive() {
    local stat_='' comm_=''
    { read -r stat_ </proc/$1/stat; read -r comm_ </proc/$1/comm; } 2>/dev/null || return 1
    stat_=${stat_##*) }
    [[ ${stat_:0:1} != Z && $comm_ == 'tmux: server' ]]
  }
  END

  ## act
  local rc
  (cd $dir && Out=$dir/out "${TopLevelT[@]}" $TESHT_PATHT -p 2 a_test.bash b_test.bash >stdout 2>stderr) && rc=$? || rc=$?

  ## assert
  local -i bPid
  bPid=$(<$dir/out/b.pid)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$(<$dir/out/result)" $'a=gone\nb=alive'
    ! serverAlive $bPid || { tesht.Log "b's server outlived the run"; return 1; }
  END
}

# test_reap_spares_the_server_TMUX_names verifies a bare tmux in a test run from
# inside a tmux session reaches the server TMUX names, and the run never
# signals that server.
test_reap_spares_the_server_TMUX_names() {
  needTmux

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  tmux -f /dev/null -S $dir/op new-session -d sleep 300
  tesht.Defer "tmux -S $dir/op kill-server 2>/dev/null"
  local -i opPid
  opPid=$(tmux -S $dir/op display -p '#{pid}')
  echo 'test_bare() { tmux -f /dev/null new-session -d -s fromtest sleep 300; }' >$dir/bare_test.bash

  ## act
  local rc
  (cd $dir && env -u TESHT_RUN_ID -u TESHT_RUN_DIR -u TMUX_TMPDIR TMUX=$dir/op,$opPid,0 $TESHT_PATHT bare_test.bash >stdout 2>stderr) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    serverAlive $opPid || { tesht.Log 'the TMUX server was signalled'; return 1; }
    tmux -S $dir/op has-session -t fromtest || { tesht.Log 'the bare tmux did not reach the TMUX server'; return 1; }
  END
}

# test_reap_leaves_nested_runs_to_their_owner verifies a tesht started inside a
# run reaps nothing of it -- the outer test's server and the nested test's
# server both outlive the nested tesht -- while a tesht started under env -i is a
# run of its own and reaps its own server; the owning run reaps the rest.
test_reap_leaves_nested_runs_to_their_owner() {
  needTmux

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  sed 's/^  //' >$dir/outer_test.bash <<'  END'
  test_outer() {
    unset TMUX
    [[ ${TMUX_TMPDIR:-} == /tmp/tesht.run.* ]] || return 1  # never the default socket
    tmux -f /dev/null -L outer new-session -d sleep 300
    tmux -L outer display -p '#{pid}' >$Out/outer.pid
    $Tesht nested_test.bash >/dev/null 2>&1 || true
    env -i PATH=$PATH HOME=$HOME Out=$Out $Tesht own_test.bash >/dev/null 2>&1 || true
    { alive $(<$Out/outer.pid) && echo outer=alive || echo outer=gone; } >$Out/result
    { alive $(<$Out/nested.pid) && echo nested=alive || echo nested=gone; } >>$Out/result
    { alive $(<$Out/own.pid) && echo own=alive || echo own=gone; } >>$Out/result
  }
  alive() {
    local stat_='' comm_=''
    { read -r stat_ </proc/$1/stat; read -r comm_ </proc/$1/comm; } 2>/dev/null || return 1
    stat_=${stat_##*) }
    [[ ${stat_:0:1} != Z && $comm_ == 'tmux: server' ]]
  }
  END
  sed 's/^  //' >$dir/nested_test.bash <<'  END'
  test_nested() {
    unset TMUX
    [[ ${TMUX_TMPDIR:-} == /tmp/tesht.run.* ]] || return 1  # never the default socket
    tmux -f /dev/null -L nested new-session -d sleep 300
    tmux -L nested display -p '#{pid}' >$Out/nested.pid
  }
  END
  sed 's/^  //' >$dir/own_test.bash <<'  END'
  test_own() {
    [[ ${TMUX_TMPDIR:-} == /tmp/tesht.run.* ]] || return 1  # never the default socket
    tmux -f /dev/null -L own new-session -d sleep 300
    tmux -L own display -p '#{pid}' >$Out/own.pid
  }
  END

  ## act
  local rc
  (cd $dir && Out=$dir/out Tesht=$TESHT_PATHT "${TopLevelT[@]}" $TESHT_PATHT outer_test.bash >stdout 2>stderr) && rc=$? || rc=$?

  ## assert
  local -i outerPid nestedPid
  outerPid=$(<$dir/out/outer.pid)
  nestedPid=$(<$dir/out/nested.pid)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$(<$dir/out/result)" $'outer=alive\nnested=alive\nown=gone'
    ! serverAlive $outerPid || { tesht.Log "the outer server outlived its run"; return 1; }
    ! serverAlive $nestedPid || { tesht.Log "the nested server outlived the owning run"; return 1; }
  END
}

# DaemonPyT is a python program that listens on the unix socket named by its
# first argument, writes its pid to the file named by its second, and sleeps.
# Its third argument, when given, is a name it takes for itself and a promise
# to ignore TERM.
DaemonPyT='
import ctypes, os, signal, socket, sys, time
if len(sys.argv) > 3:
    ctypes.CDLL(None).prctl(15, sys.argv[3].encode(), 0, 0, 0)
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen(1)
with open(sys.argv[2] + ".tmp", "w") as f:
    f.write(str(os.getpid()))
os.rename(sys.argv[2] + ".tmp", sys.argv[2])
time.sleep(60)
'

# daemonFixture writes to `file` a test file whose test starts the python
# daemon in $DaemonPy on $TESHT_RUN_DIR/`sock` (with $DaemonName as its extra
# argument when set), waits for its pid in $Out/d.pid, and a test that fails.
daemonFixture() {
  local file=$1 sock=$2
  # Indented here and stripped on the way out: a test_ name at column 0 would be
  # discovered as a test of this file.
  sed 's/^  //' >$file <<END
  test_daemon() {
    setsid python3 -c "\$DaemonPy" \$TESHT_RUN_DIR/$sock \$Out/d.pid \${DaemonName:-} </dev/null >/dev/null 2>&1 &
    local -i try
    for (( try = 0; try < 100; try++ )); do
      [[ -s \$Out/d.pid ]] && return 0
      sleep 0.1
    done
    return 1
  }
  test_fails() { return 1; }
END
}

# test_reap_names_a_daemon_it_does_not_signal verifies a non-tmux process holding
# a socket inside the run directory is named on stderr, before the result
# lines, and never signalled; that the gates' formats hold (FAIL lines start
# with "--- FAIL<TAB>", the P/T tally is the last line); and that no
# environment text reaches the output.
test_reap_names_a_daemon_it_does_not_signal() {
  command -v python3 >/dev/null || tesht.Skip 'python3 is not installed'

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  daemonFixture $dir/daemon_test.bash d.sock
  local sentinel=tesht-sentinel-$RANDOM$RANDOM

  ## act
  local rc
  (cd $dir && Out=$dir/out DaemonPy=$DaemonPyT TESHT_SENTINEL=$sentinel "${TopLevelT[@]}" $TESHT_PATHT daemon_test.bash >all 2>&1) && rc=$? || rc=$?

  ## assert
  local daemonPid_=''
  [[ ! -s $dir/out/d.pid ]] || daemonPid_=$(<$dir/out/d.pid)
  # A missing pid must never become `kill 0`, which signals this whole group.
  [[ $daemonPid_ =~ ^[1-9][0-9]*$ ]] || { tesht.Log "the daemon never started (rc=$rc)"; return 1; }
  local daemonPid=$daemonPid_
  tesht.Defer "kill $daemonPid 2>/dev/null"
  local allLines
  allLines=$(sed 's/\x1b\[[0-9;]*m//g' $dir/all | tr '\r' '\n' | grep -v '^[[:space:]]*$')
  local leftLine_
  leftLine_=$(grep -n '^tesht: left running: ' <<<"$allLines" || true)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 1
    processAlive $daemonPid || { tesht.Log 'the daemon was signalled'; return 1; }
    [[ $leftLine_ =~ ^[0-9]+:'tesht: left running: d.sock held by '$daemonPid'(python3'[^\)]*')'$ ]] || { tesht.Log "want one left-running line naming the daemon, got: $leftLine_"; return 1; }
    (( ${leftLine_%%:*} < $(grep -n -P '^(PASS|FAIL)\t' <<<"$allLines" | cut -d: -f1) )) || { tesht.Log "the left-running line must precede the result line: $allLines"; return 1; }
    tesht.AssertGot "$(grep -cP '^--- FAIL\t' <<<"$allLines")" 1
    [[ $(tail -n 1 <<<"$allLines") =~ ^[0-9]+/[0-9]+$ ]] || { tesht.Log "the tally must be the last line: $allLines"; return 1; }
    [[ $allLines != *"$sentinel"* ]] || { tesht.Log 'environment text reached the output'; return 1; }
  END
}

# test_reap_kills_a_server_that_ignores_term verifies a tmux server still
# holding its socket when TESHT_REAP_GRACE ends is killed.
test_reap_kills_a_server_that_ignores_term() {
  command -v python3 >/dev/null || tesht.Skip 'python3 is not installed'

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  daemonFixture $dir/daemon_test.bash stubborn.sock

  ## act
  local rc
  (cd $dir && Out=$dir/out DaemonPy=$DaemonPyT DaemonName='tmux: server' TESHT_REAP_GRACE=0.3 "${TopLevelT[@]}" $TESHT_PATHT --run test_daemon daemon_test.bash >stdout 2>stderr) && rc=$? || rc=$?

  ## assert
  local daemonPid_=''
  [[ ! -s $dir/out/d.pid ]] || daemonPid_=$(<$dir/out/d.pid)
  # A missing pid must never become `kill -KILL 0`, which kills this whole group.
  [[ $daemonPid_ =~ ^[1-9][0-9]*$ ]] || { tesht.Log "the server stand-in never started (rc=$rc)"; return 1; }
  local daemonPid=$daemonPid_
  tesht.Defer "kill -KILL $daemonPid 2>/dev/null"
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    ! processAlive $daemonPid || { tesht.Log 'a server that ignores TERM survived the grace period'; return 1; }
    tesht.AssertGot "$(<$dir/stderr)" ''
  END
}

# test_endServers_spares_a_process_that_let_go_of_the_socket verifies the reaper
# sends no signal, TERM included, to a target that is still the same process but
# no longer holds the socket inode it was found holding.
test_endServers_spares_a_process_that_let_go_of_the_socket() {
  ## arrange
  sleep 60 &
  local -i pid=$!
  tesht.Defer "kill $pid 2>/dev/null"
  local state_='' start_=''
  tesht.procStat $pid state_ start_
  [[ -n $start_ ]] || { tesht.Log 'could not read the stand-in start time'; return 1; }

  ## act
  # Inode 4294967295 is held by no process.
  TESHT_REAP_GRACE=0.2 tesht.endServers "$pid $start_ 4294967295"

  ## assert
  processAlive $pid || { tesht.Log 'a process that no longer holds the socket was signalled'; return 1; }
}

# test_reapDir_refuses_a_path_that_climbs_out_of_a_run_dir verifies the reap
# removes nothing when handed a path that starts like a run directory but holds
# "..": the directory it would resolve to survives.
test_reapDir_refuses_a_path_that_climbs_out_of_a_run_dir() {
  ## arrange
  local anchor_ victim
  anchor_=$(mktemp -d /tmp/tesht.run.XXXXXX) || return 128
  [[ $anchor_ == /tmp/tesht.run.?* ]] || return 128
  local anchor=$anchor_
  tesht.Defer "rm -rf -- $anchor"
  tesht.MktempDir victim || return 128
  [[ $victim == /tmp/* ]] || return 128

  ## act
  tesht.reapDir $anchor/../${victim#/tmp/}

  ## assert
  [[ -d $victim ]] || { tesht.Log "a path climbing out of $anchor removed $victim"; return 1; }
}

# test_reapDir_spares_a_sibling_sharing_the_run_dirs_prefix verifies a server
# listening in a directory whose name only starts with the run directory's name
# (/tmp/tesht.run.abcdefx beside /tmp/tesht.run.abcdef) is never signalled.
test_reapDir_spares_a_sibling_sharing_the_run_dirs_prefix() {
  command -v python3 >/dev/null || tesht.Skip 'python3 is not installed'

  ## arrange
  local runDir_ dir
  runDir_=$(mktemp -d /tmp/tesht.run.XXXXXX) || return 128
  [[ $runDir_ == /tmp/tesht.run.?* ]] || return 128
  local runDir=$runDir_
  mkdir ${runDir}x
  tesht.Defer "rm -rf -- $runDir ${runDir}x"
  tesht.MktempDir dir || return 128
  # The stand-in names itself "tmux: server" and ignores TERM, so only KILL would end it.
  # shellcheck disable=SC9003 # DaemonPyT is a multi-line program and must stay one word
  setsid python3 -c "$DaemonPyT" ${runDir}x/s $dir/d.pid 'tmux: server' </dev/null >/dev/null 2>&1 &
  local -i try
  for (( try = 0; try < 100; try++ )); do
    [[ -s $dir/d.pid ]] && break
    sleep 0.1
  done
  local daemonPid_=''
  [[ ! -s $dir/d.pid ]] || daemonPid_=$(<$dir/d.pid)
  [[ $daemonPid_ =~ ^[1-9][0-9]*$ ]] || { tesht.Log 'the stand-in never started'; return 1; }
  local daemonPid=$daemonPid_
  tesht.Defer "kill -KILL $daemonPid 2>/dev/null"

  ## act
  local errLines
  errLines=$(TESHT_REAP_GRACE=0.2 tesht.reapDir $runDir 2>&1)

  ## assert
  tesht.Softly <<'  END'
    processAlive $daemonPid || { tesht.Log "a server in ${runDir}x was signalled by the reap of $runDir"; return 1; }
    tesht.AssertGot "$errLines" ''
  END
}

# test_run_exports_a_private_dir_and_marker verifies a top-level run gives its
# tests a private run directory of at most 48 bytes as TESHT_RUN_DIR and
# TMUX_TMPDIR, puts tesht.MktempDir dirs inside it, marks the run as
# TESHT_RUN_ID=<boot_id>.<pid>.<starttime> naming the tesht process, and removes
# the directory at exit.
test_run_exports_a_private_dir_and_marker() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  sed 's/^  //' >$dir/env_test.bash <<'  END'
  test_env() {
    local d
    tesht.MktempDir d || return 128
    printf '%s\n' "$TESHT_RUN_DIR" "$TMUX_TMPDIR" "$TESHT_RUN_ID" "$d" "$(stat -c '%a %U' $TESHT_RUN_DIR)" >$Out/env
    local pid=${TESHT_RUN_ID#*.} stat_='' f
    pid=${pid%%.*}
    read -r stat_ </proc/$pid/stat
    stat_=${stat_##*) }
    IFS=' ' read -ra f <<<"$stat_"
    echo ${f[19]} >$Out/start
  }
  END

  ## act
  (cd $dir && Out=$dir/out "${TopLevelT[@]}" $TESHT_PATHT env_test.bash >stdout 2>stderr) &
  local -i pid=$! rc=0
  wait $pid || rc=$?

  ## assert
  local -a env
  mapfile -t env <$dir/out/env
  local bootId=''
  read -r bootId </proc/sys/kernel/random/boot_id
  local runDir=${env[0]}
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    [[ $runDir =~ ^/tmp/tesht\.run\.[A-Za-z0-9]{6}$ ]] || { tesht.Log "unexpected run dir: $runDir"; return 1; }
    (( ${#runDir} <= 48 )) || { tesht.Log "run dir longer than 48 bytes: $runDir"; return 1; }
    tesht.AssertGot "${env[1]}" "$runDir"
    [[ ${env[2]} =~ ^${bootId//-/}\.[0-9]+\.$(<$dir/out/start)$ ]] || { tesht.Log "unexpected marker: ${env[2]}"; return 1; }
    [[ ${env[3]} == "$runDir"/* ]] || { tesht.Log "MktempDir outside the run dir: ${env[3]}"; return 1; }
    tesht.AssertGot "${env[4]}" "700 $(id -un)"
    [[ ! -e $runDir ]] || { tesht.Log "the run dir outlived the run: $runDir"; return 1; }
  END
}

# test_reap_returns_a_sourcing_caller_its_state verifies a shell that sources
# tesht and calls tesht.Main gets its servers reaped before tesht.Main returns,
# gets TESHT_RUN_DIR, TESHT_RUN_ID and TMUX_TMPDIR back as they were, and keeps
# its own EXIT trap.
test_reap_returns_a_sourcing_caller_its_state() {
  needTmux

  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  mkdir $dir/out
  sed 's/^  //' >$dir/src_test.bash <<'  END'
  test_src() {
    unset TMUX
    [[ ${TMUX_TMPDIR:-} == /tmp/tesht.run.* ]] || return 1  # never the default socket
    tmux -f /dev/null -L src new-session -d sleep 300
    tmux -L src display -p '#{pid}' >$Out/src.pid
  }
  END
  sed 's/^  //' >$dir/caller <<'  END'
  source "$1" src_test.bash
  trap 'echo caller-exit-trap' EXIT
  tesht.Main '' src_test.bash >/dev/null
  pid=$(<$Out/src.pid) stat_=''
  { read -r stat_ </proc/$pid/stat; } 2>/dev/null
  stat_=${stat_##*) }
  [[ -n $stat_ && ${stat_:0:1} != Z ]] && echo server=alive || echo server=gone
  echo "dir=${TESHT_RUN_DIR-unset} id=${TESHT_RUN_ID-unset} tmuxdir=${TMUX_TMPDIR-unset}"
  END

  ## act
  local gotLines rc
  gotLines=$(cd $dir && Out=$dir/out "${TopLevelT[@]}" bash caller $TESHT_PATHT 2>&1) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" $'server=gone\ndir=unset id=unset tmuxdir=unset\ncaller-exit-trap'
  END
}

# test_reap_restores_a_callers_values_exactly verifies a sourcing caller that went
# back to bash's default IFS gets its own TMUX_TMPDIR back byte for byte, runs of
# spaces included, after tesht.Main.
test_reap_restores_a_callers_values_exactly() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  echo 'test_a() { :; }' >$dir/a_test.bash
  sed 's/^  //' >$dir/caller <<'  END'
  source "$1" a_test.bash
  IFS=$' \t\n'
  export TMUX_TMPDIR='/tmp/two  spaces'
  tesht.Main '' a_test.bash >/dev/null
  printf 'tmuxdir=[%s]\n' "$TMUX_TMPDIR"
  END

  ## act
  local gotLines rc
  gotLines=$(cd $dir && "${TopLevelT[@]}" bash caller $TESHT_PATHT 2>&1) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" 'tmuxdir=[/tmp/two  spaces]'
  END
}

## test environment isolation (docs/use-cases.md UC-5)

# What show (see showFixture) prints inside a test that has the caller's
# environment, and inside one that is isolated from it.
CallerLineT='global=caller sock=set email=real@example.org key0=x.y nosystem=unset prompt=1 user=real@example.org'
IsolatedLineT='global=per-test sock= email=unset key0=unset nosystem=1 prompt=0 user=test@example.com'

# callerFixture writes under `dir` a caller environment hostile to a test run and
# sets CallerT to the command words that run a command in it, top-level. Its git
# config signs through a FAIL stub and names a real-looking identity; its
# variables name an agent socket, a token, another identity, a hook template and
# a decoy repository. The stubs record a call in $dir/signed, $dir/asked or
# $dir/hookran. Nothing in it reaches the developer's own configuration.
# Fixtures write to $dir/out, and $dir/tmp is TMPDIR.
callerFixture() {
  local dir=$1
  mkdir -p $dir/home $dir/xdg $dir/hooks $dir/template/hooks $dir/out $dir/tmp
  printf '#!/bin/sh\necho "$@" >>%s/signed\nexit 1\n' $dir >$dir/signer
  printf '#!/bin/sh\necho "$@" >>%s/asked\nexit 1\n' $dir >$dir/askpass
  printf '#!/bin/sh\ntouch %s/hookran\n' $dir >$dir/template/hooks/pre-commit
  chmod +x $dir/signer $dir/askpass $dir/template/hooks/pre-commit
  echo 'ssh-ed25519 AAAAfixture' >$dir/key.pub
  printf '%s\n' '[user]' 'name = Real Person' 'email = real@example.org' "signingkey = $dir/key.pub" \
    '[commit]' 'gpgsign = true' '[gpg]' 'format = ssh' '[gpg "ssh"]' "program = $dir/signer" \
    '[core]' "hooksPath = $dir/hooks" >$dir/user.gitconfig
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git init -q --template= $dir/decoy
  CallerT=(
    "${TopLevelT[@]}"
    -u TESHT_NO_ISOLATE -u TESHT_REALENV_FLAGS
    -u GIT_CONFIG_NOSYSTEM -u GIT_CONFIG_SYSTEM -u GIT_CONFIG_PARAMETERS
    -u GIT_SSH -u GIT_SSH_COMMAND -u SSH_ASKPASS
    HOME=$dir/home TMPDIR=$dir/tmp Out=$dir/out XDG_CONFIG_HOME=$dir/xdg
    GIT_CONFIG_GLOBAL=$dir/user.gitconfig SSH_AUTH_SOCK=$dir/agent.sock
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=x.y GIT_CONFIG_VALUE_0=canary-5a1d
    'GIT_AUTHOR_NAME=Real Person' GIT_AUTHOR_EMAIL=real@example.org
    'GIT_COMMITTER_NAME=Real Person' GIT_COMMITTER_EMAIL=real@example.org
    EMAIL=real@example.org
    GIT_AUTHOR_DATE=2001-01-01T00:00:00Z GIT_COMMITTER_DATE=2001-01-01T00:00:00Z
    GIT_TEMPLATE_DIR=$dir/template GIT_DIR=$dir/decoy/.git GIT_INDEX_FILE=$dir/decoy/.git/index
    GIT_CONFIG=$dir/user.gitconfig GIT_DEFAULT_HASH=sha256
    GIT_ASKPASS=$dir/askpass GIT_TERMINAL_PROMPT=1
  )
}

# designIsolated prints, one per line, each variable that a row of design.md's
# git-environment table marks isolate, as the table writes it.
designIsolated() {
  awk -F'|' '/^### The git-environment table/ { t = 1; next } /^#/ { t = 0 } t && $4 ~ /^ isolate/ { print $3 }' \
    ${TESHT_PATHT%/*}/docs/design.md | grep -oE '`[^`]+`' | tr -d '`'
}

# isolatedList prints the entries of the list `name` of the tesht under test,
# one per line, from a shell that sources it.
isolatedList() {
  bash -c 'source "$1" "$1"; declare -n list=$2; printf "%s\n" ${list[@]+"${list[@]}"}' _ $TESHT_PATHT $1
}

# showFixture appends to `file` a show function that prints on one line how a
# test's git environment looks.
showFixture() {
  sed 's/^  //' >>$1 <<'  END'
  show() {
    local g=${GIT_CONFIG_GLOBAL-unset}
    case $g in
      */user.gitconfig ) g=caller;;
      *.gitconfig ) g=per-test;;
    esac
    echo "global=$g sock=${SSH_AUTH_SOCK:+set} email=${GIT_AUTHOR_EMAIL-unset} key0=${GIT_CONFIG_KEY_0-unset}" \
      "nosystem=${GIT_CONFIG_NOSYSTEM-unset} prompt=${GIT_TERMINAL_PROMPT-unset} user=$(git config --global user.email || echo none)"
  }
  END
}

# test_run_isolates_git_and_agent guards UC-5 steps 2-3 and its minimal and
# success guarantees: under a hostile caller environment a test commits unsigned
# as Test <test@example.com> in its own repo, reaching no signer, hook, agent or
# repository of the caller's.
test_run_isolates_git_and_agent() {
  local -A case1=([name]='serial' [argList]='' [fileList]=a_test.bash)
  local -A case2=([name]='-j 2'   [argList]=$'-j\n2' [fileList]=a_test.bash)
  local -A case3=([name]='-p 2'   [argList]=$'-p\n2' [fileList]=$'a_test.bash\nb_test.bash')

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir file
    tesht.MktempDir dir || return 128
    callerFixture $dir
    sed 's/^    //' >$dir/a_test.bash <<'    END'
    test_commits() {
      local d sigs
      tesht.MktempDir d || return 128
      git init -q $d/r
      echo x >$d/r/file
      git -C $d/r add file
      git -C $d/r commit -qm one
      sigs=$(git -C $d/r cat-file commit HEAD | grep -c '^gpgsig' || :)
      {
        git -C $d/r log -1 --format='author=%an <%ae>%ncommitter=%cn <%ce>'
        echo sigs=$sigs
        echo year=$([[ $(git -C $d/r log -1 --format=%ad --date=format:%Y) == 2001 ]] && echo 2001 || echo current)
        echo agent=${SSH_AUTH_SOCK-unset}
        echo xy=$(git -C $d/r config --get x.y || echo unset)
        echo hooks=$(git -C $d/r config --get core.hooksPath || echo unset)
        echo nosystem=${GIT_CONFIG_NOSYSTEM-unset}
        echo format=$(git -C $d/r rev-parse --show-object-format)
        echo prompt=${GIT_TERMINAL_PROMPT-unset}
      } >$Out/${TESHT_TEST_FILE##*/} 2>&1
    }
    END
    cp $dir/a_test.bash $dir/b_test.bash
    local oneLines wantLines=''
    oneLines=$(echoLines 'author=Test <test@example.com>' 'committer=Test <test@example.com>' \
      sigs=0 year=current agent=unset xy=unset hooks=unset nosystem=1 format=sha1 prompt=0)
    for file in ${fileList}; do wantLines+=$oneLines$NL; done

    ## act
    local gotLines rc runLines
    runLines=$(cd $dir && "${CallerT[@]}" $TESHT_PATHT ${argList} ${fileList} 2>&1) && rc=$? || rc=$?
    gotLines=$(cd $dir/out && cat ${fileList} 2>&1)

    ## assert
    local stubLines decoyLines
    stubLines=$(cd $dir && ls signed asked hookran 2>/dev/null)
    decoyLines="commits=$(git -C $dir/decoy rev-list --all --count) index=$([[ -e $dir/decoy/.git/index ]] && echo yes || echo no)"
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$gotLines" "${wantLines%$NL}"
      tesht.AssertGot "$stubLines" ''
      tesht.AssertGot "$decoyLines" 'commits=0 index=no'
    END
  }

  tesht.Run ${!case@}
}

# test_every_isolated_name_is_cleared guards UC-5's minimal guarantee: no name on
# tesht's isolation list, and no command-level config slot, keeps the caller's
# value in a test's environment.
test_every_isolated_name_is_cleared() {
  ## arrange
  local dir name namesList
  tesht.MktempDir dir || return 128
  callerFixture $dir
  namesList=$(isolatedList IsolatedVarsT)
  [[ -n $namesList ]] || { tesht.Log 'IsolatedVarsT is empty: nothing is isolated'; return 1; }
  local -a assignments=()
  for name in $namesList GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_7 GIT_CONFIG_VALUE_7; do
    assignments+=( "$name=canary-$name" )
  done
  echo 'test_env() { env >$Out/env; }' >$dir/a_test.bash

  ## act
  local runLines rc
  runLines=$(cd $dir && "${CallerT[@]}" env "${assignments[@]}" $TESHT_PATHT a_test.bash 2>&1) && rc=$? || rc=$?

  ## assert
  local leakedLines setLines
  leakedLines=$(grep '=canary-' $dir/out/env | cut -d= -f1 | LC_ALL=C sort)
  setLines=$(grep -E '^(GIT_CONFIG_GLOBAL|GIT_CONFIG_NOSYSTEM|GIT_TERMINAL_PROMPT)=' $dir/out/env |
    sed 's|=.*\.gitconfig$|=per-test|' | LC_ALL=C sort)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$leakedLines" ''
    tesht.AssertGot "$setLines" $'GIT_CONFIG_GLOBAL=per-test\nGIT_CONFIG_NOSYSTEM=1\nGIT_TERMINAL_PROMPT=0'
  END
}

# test_isolation_list_matches_the_design_table guards UC-5's minimal guarantee:
# tesht's two isolation lists and the rows design.md marks isolate hold the same
# entries, so neither can change without the other.
test_isolation_list_matches_the_design_table() {
  ## arrange
  local namesList prefixesList
  namesList=$(designIsolated | grep -v '<n>$' | LC_ALL=C sort)
  prefixesList=$(designIsolated | grep '<n>$' | sed 's/<n>$//' | LC_ALL=C sort)
  [[ -n $namesList && -n $prefixesList ]] || { tesht.Log 'no isolate rows read from docs/design.md'; return 1; }

  ## act
  local gotList gotPrefixList
  gotList=$(isolatedList IsolatedVarsT | LC_ALL=C sort)
  gotPrefixList=$(isolatedList IsolatedPrefixesT | LC_ALL=C sort)

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertGot "$gotList" "$namesList"
    tesht.AssertGot "$gotPrefixList" "$prefixesList"
  END
}

# test_EMAIL_is_cleared guards UC-5's minimal guarantee for EMAIL, git's
# last-resort address, which it reads only when no user.email is set.
test_EMAIL_is_cleared() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  callerFixture $dir
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_ident() {
    git config --global --unset user.email || return 1
    git var GIT_AUTHOR_IDENT >$Out/ident 2>&1 || :
  }
  END

  ## act
  local runLines rc
  runLines=$(cd $dir && "${CallerT[@]}" env -u GIT_CONFIG -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL \
    EMAIL=email-var@example.org $TESHT_PATHT a_test.bash 2>&1) && rc=$? || rc=$?

  ## assert
  local foundLines
  foundLines=$(grep -o 'email-var@example\.org' $dir/out/ident)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    [[ -s $dir/out/ident ]] || { tesht.Log "no identity was printed: $runLines"; return 1; }
    tesht.AssertGot "$foundLines" ''
  END
}

# test_real_values_stay_out_of_test_environments guards UC-5's minimal guarantee
# for the values tesht keeps: no child process and no file holds them, and
# tesht.RealEnv (2a) gives them back to the calling test.
test_real_values_stay_out_of_test_environments() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  callerFixture $dir
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_values() {
    env >$Out/env
    grep -rlF -e canary-5a1d -e canary-params-7c2e $TESHT_RUN_DIR $TMPDIR >$Out/files || :
    mkfifo $Out/go
    bash -c 'read -r _ <"$1"; env >"$2"' _ $Out/go $Out/before &
    tesht.RealEnv
    echo >$Out/go
    wait
    {
      [[ ${SSH_AUTH_SOCK-} == "${Out%/out}/agent.sock" ]] && echo sock=match || echo sock=mismatch
      [[ ${GIT_CONFIG_PARAMETERS-} == "'p.q=canary-params-7c2e'" ]] && echo params=match || echo params=mismatch
      [[ ${GIT_CONFIG_VALUE_0-} == canary-5a1d ]] && echo value=match || echo value=mismatch
    } >$Out/restored
  }
  END

  ## act
  local runLines rc
  runLines=$(cd $dir && "${CallerT[@]}" env "GIT_CONFIG_PARAMETERS='p.q=canary-params-7c2e'" \
    $TESHT_PATHT a_test.bash 2>&1) && rc=$? || rc=$?

  ## assert
  local envLines beforeLines fileLines restoredLines
  envLines=$(grep -E 'agent\.sock|canary-|GIT_CONFIG_(KEY|VALUE)_' $dir/out/env)
  beforeLines=$(grep -E 'agent\.sock|canary-|GIT_CONFIG_(KEY|VALUE)_' $dir/out/before)
  fileLines=$(cat $dir/out/files)
  restoredLines=$(cat $dir/out/restored)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    [[ -s $dir/out/env && -s $dir/out/before ]] || { tesht.Log "no child environment was recorded: $runLines"; return 1; }
    tesht.AssertGot "$envLines" ''
    tesht.AssertGot "$beforeLines" ''
    tesht.AssertGot "$fileLines" ''
    tesht.AssertGot "$restoredLines" $'sock=match\nparams=match\nvalue=match'
  END
}

# test_no_isolate_escape guards UC-5 1a: TESHT_NO_ISOLATE=1 warns once, leaves
# the caller's values in place, lets tesht.RealEnv pass, and neither replays nor
# stores --cache entries.
test_no_isolate_escape() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  callerFixture $dir
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_sees_the_caller() {
    [[ ${SSH_AUTH_SOCK-} == "${Out%/out}/agent.sock" ]] && echo sock=match >$Out/got || echo sock=mismatch >$Out/got
    echo email=${GIT_AUTHOR_EMAIL-unset} global=${GIT_CONFIG_GLOBAL##*/} prompt=${GIT_TERMINAL_PROMPT-unset} >>$Out/got
    tesht.RealEnv
    echo after=${GIT_AUTHOR_EMAIL-unset} >>$Out/got
  }
  END
  cacheRepo $dir
  local -a plain=( "${TopLevelT[@]}" -u TESHT_NO_ISOLATE -u TESHT_REALENV_FLAGS
    GIT_CONFIG_GLOBAL=/dev/null XDG_CACHE_HOME=$dir/cache )
  cachedCount() { (cd $dir/repo && "${plain[@]}" "$@" $TESHT_PATHT --cache a_test.bash 2>/dev/null) | grep -c -- '--- CACHED' || :; }

  ## act
  local runLines rc
  runLines=$(cd $dir && "${CallerT[@]}" env TESHT_NO_ISOLATE=1 $TESHT_PATHT a_test.bash 2>$dir/err) && rc=$? || rc=$?
  # an isolated run stores, two escaped runs neither replay nor store, an isolated run replays
  local cachedLines
  cachedLines="$(cachedCount) $(cachedCount env TESHT_NO_ISOLATE=1) $(cachedCount env TESHT_NO_ISOLATE=1) $(cachedCount) runs=$(runCount $dir)"

  ## assert
  local gotLines warnLines
  gotLines=$(cat $dir/out/got)
  warnLines=$(grep TESHT_NO_ISOLATE $dir/err)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" $'sock=match\nemail=real@example.org global=user.gitconfig prompt=1\nafter=real@example.org'
    tesht.AssertGot "$warnLines" 'tesht: TESHT_NO_ISOLATE=1: tests see your git identity, signing and ssh agent'
    tesht.AssertGot "$cachedLines" '0 0 0 1 runs=3'
  END
}

# test_test_settings_win guards UC-5 2b: a setting a test or its file makes wins
# over tesht's.
test_test_settings_win() {
  local -A case1=(
    [name]='a file-wide GIT_CONFIG_GLOBAL pin'
    [topLine]='export GIT_CONFIG_GLOBAL=/dev/null'
    [command]='git config --get user.email || echo unset'
    [want]='unset'
  )
  local -A case2=(
    [name]='GIT_AUTHOR_EMAIL set by the test'
    [topLine]=''
    [command]='export GIT_AUTHOR_EMAIL=own@example.org; git var GIT_AUTHOR_IDENT | cut -d "<" -f 2 | cut -d ">" -f 1'
    [want]='own@example.org'
  )
  local -A case3=(
    [name]='a -c flag'
    [topLine]=''
    [command]='git -c user.email=flag@example.org var GIT_AUTHOR_IDENT | cut -d "<" -f 2 | cut -d ">" -f 1'
    [want]='flag@example.org'
  )

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    printf '%s\n' '[user]' 'name = Caller' 'email = caller@example.org' >$dir/caller.gitconfig
    echoLines $topLine "test_own() { { $command; } >\$Out/got 2>&1; }" >$dir/a_test.bash

    ## act
    local runLines rc
    runLines=$(cd $dir && "${TopLevelT[@]}" -u TESHT_NO_ISOLATE -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS \
      -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u EMAIL \
      GIT_CONFIG_GLOBAL=$dir/caller.gitconfig GIT_CONFIG_NOSYSTEM=1 Out=$dir $TESHT_PATHT a_test.bash 2>&1) && rc=$? || rc=$?

    ## assert
    local gotLines
    gotLines=$(cat $dir/got)
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$gotLines" "$want"
    END
  }

  tesht.Run ${!case@}
}

# test_RealEnv_restores_the_callers_environment guards UC-5 2a: the calling test
# gets the caller's exported values back, and the next test does not.
test_RealEnv_restores_the_callers_environment() {
  local -A case1=([name]='GIT_CONFIG_GLOBAL set'   [argList]='' [global]=set   [fileList]=a_test.bash)
  local -A case2=([name]='GIT_CONFIG_GLOBAL unset' [argList]='' [global]=unset [fileList]=a_test.bash)
  local -A case3=([name]='-j 2'        [argList]=$'-j\n2' [global]=set [fileList]=a_test.bash)
  local -A case4=([name]='-p 2'        [argList]=$'-p\n2' [global]=set [fileList]=$'a_test.bash\nb_test.bash')
  local -A case5=([name]='--cache'     [argList]=--cache [global]=set [fileList]=a_test.bash)
  local -A case6=([name]='--cache -p 2' [argList]=$'--cache\n-p\n2' [global]=set [fileList]=$'a_test.bash\nb_test.bash')

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir file
    tesht.MktempDir dir || return 128
    callerFixture $dir
    mkdir -p $dir/fix $dir/home/.config
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git init -q --template= $dir/fix
    showFixture $dir/fix/a_test.bash
    sed 's/^    //' >>$dir/fix/a_test.bash <<'    END'
    test_first() {
      set -e
      tesht.RealEnv
      show >$Out/first-${TESHT_TEST_FILE##*/}
    }
    test_second() {
      show >$Out/second-${TESHT_TEST_FILE##*/}
    }
    END
    cp $dir/fix/a_test.bash $dir/fix/b_test.bash

    local -a unsetWords=( -u GIT_CONFIG ) setWords=( XDG_CACHE_HOME=$dir/cache )  # env takes -u first
    local restoredLine=$CallerLineT
    [[ $global == set ]] || {
      printf '%s\n' '[user]' 'email = home@example.org' >$dir/home/.gitconfig
      unsetWords+=( -u GIT_CONFIG_GLOBAL )
      setWords+=( XDG_CONFIG_HOME=$dir/home/.config )
      restoredLine=${CallerLineT/global=caller/global=unset}
      restoredLine=${restoredLine%user=*}user=home@example.org
    }
    local wantLines=''
    for file in ${fileList}; do wantLines+=$restoredLine$NL$IsolatedLineT$NL; done

    ## act
    local runLines rc gotLines
    runLines=$(cd $dir/fix && "${CallerT[@]}" env "${unsetWords[@]}" "${setWords[@]}" $TESHT_PATHT ${argList} ${fileList} 2>&1) && rc=$? || rc=$?
    gotLines=$(cd $dir/out && for outName in ${fileList}; do cat first-$outName second-$outName 2>&1; done)

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$gotLines" "${wantLines%$NL}"
    END
  }

  tesht.Run ${!case@}
}

# test_RealEnv_restores_under_set_u guards UC-5 2a for a test under set -u whose
# caller has no agent socket and no command-level config slots.
test_RealEnv_restores_under_set_u() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  callerFixture $dir
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_nounset() {
    set -u
    echo before=${GIT_AUTHOR_EMAIL-unset} >$Out/got
    tesht.RealEnv
    echo after=${GIT_AUTHOR_EMAIL-unset} sock=${SSH_AUTH_SOCK-unset} count=${GIT_CONFIG_COUNT-unset} >>$Out/got
  }
  END

  ## act
  local runLines rc
  runLines=$(cd $dir && "${CallerT[@]}" env -u SSH_AUTH_SOCK -u GIT_CONFIG_COUNT -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 \
    $TESHT_PATHT a_test.bash 2>&1) && rc=$? || rc=$?

  ## assert
  local gotLines
  gotLines=$(cat $dir/out/got)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" $'before=unset\nafter=real@example.org sock=unset count=unset'
  END
}

# test_RealEnv_is_not_traced guards UC-5's minimal guarantee under tesht -x:
# neither the isolation nor tesht.RealEnv writes a kept value to the trace.
test_RealEnv_is_not_traced() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  callerFixture $dir
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_traced() {
    env >$Out/before
    tesht.RealEnv
    env >$Out/after
  }
  END

  ## act
  local rc
  (cd $dir && "${CallerT[@]}" $TESHT_PATHT -x a_test.bash >/dev/null 2>$dir/err) && rc=$? || rc=$?

  ## assert
  local beforeLines afterLines traceLines
  beforeLines=$(grep -ohE 'agent\.sock|canary-5a1d' $dir/out/before | LC_ALL=C sort -u)
  afterLines=$(grep -ohE 'agent\.sock|canary-5a1d' $dir/out/after | LC_ALL=C sort -u)
  traceLines=$(grep -E 'agent\.sock|canary-5a1d' $dir/err)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    grep -q 'tesht\.RealEnv' $dir/err || { tesht.Log 'the run was not traced'; return 1; }
    tesht.AssertGot "$beforeLines" ''
    tesht.AssertGot "$afterLines" $'agent.sock\ncanary-5a1d'
    tesht.AssertGot "$traceLines" ''
  END
}

# test_RealEnv_exports_only_exported_values guards UC-5's minimal guarantee for a
# sourcing caller: a variable it set but did not export never reaches a child.
test_RealEnv_exports_only_exported_values() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_child() {
    child() { bash -c 'echo author=${GIT_AUTHOR_EMAIL-unset} committer=${GIT_COMMITTER_EMAIL-unset}'; }
    child >$Out/got
    tesht.RealEnv
    child >>$Out/got
  }
  END
  sed 's/^  //' >$dir/caller <<'  END'
  source "$1" a_test.bash
  export -n GIT_AUTHOR_EMAIL
  GIT_AUTHOR_EMAIL=unexported@example.org
  export GIT_COMMITTER_EMAIL=exported@example.org
  tesht.Main '' a_test.bash >/dev/null
  END

  ## act
  local runLines rc
  runLines=$(cd $dir && "${TopLevelT[@]}" -u TESHT_NO_ISOLATE GIT_CONFIG_GLOBAL=/dev/null Out=$dir \
    bash caller $TESHT_PATHT 2>&1) && rc=$? || rc=$?

  ## assert
  local gotLines
  gotLines=$(cat $dir/got)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" $'author=unset committer=unset\nauthor=unset committer=exported@example.org'
  END
}

# test_RealEnv_outside_a_run_fails guards UC-5 2a1: where tesht kept no values
# the request fails with a one-line reason.
test_RealEnv_outside_a_run_fails() {
  ## act
  local gotLines
  gotLines=$(env -u TESHT_FAIL_FLAG bash -c 'source "$1" "$1"; tesht.RealEnv; echo rc=$?' _ $TESHT_PATHT 2>&1)

  ## assert
  tesht.AssertGot "$gotLines" "$NL${NL}tesht.RealEnv: no caller values were kept; call it from a test tesht runs${NL}rc=1"
}

# test_repo_config_beats_the_test_identity guards UC-5 2b: a repo's own identity
# and signing config apply over tesht's.
test_repo_config_beats_the_test_identity() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  echo 'ssh-ed25519 AAAAfixture' >$dir/key.pub
  sed 's/^  //' >$dir/signer <<'  END'
  #!/bin/sh
  for last; do :; done
  echo called >>"${0%/*}/signed"
  printf '%s\n' '-----BEGIN SSH SIGNATURE-----' AAAA '-----END SSH SIGNATURE-----' >"$last.sig"
  END
  chmod +x $dir/signer
  sed 's/^  //' >$dir/a_test.bash <<'  END'
  test_repo() {
    local d
    tesht.MktempDir d || return 128
    git init -q $d/r
    git -C $d/r config user.name Local
    git -C $d/r config user.email local@example.org
    git -C $d/r config user.signingkey $Out/key.pub
    git -C $d/r config gpg.format ssh
    git -C $d/r config gpg.ssh.program $Out/signer
    git -C $d/r config commit.gpgsign true
    git -C $d/r commit -q --allow-empty -m one
    git -C $d/r log -1 --format='email=%ae' >$Out/got
    echo sigs=$(git -C $d/r cat-file commit HEAD | grep -c '^gpgsig' || :) >>$Out/got
  }
  END

  ## act
  local runLines rc
  runLines=$(cd $dir && "${TopLevelT[@]}" -u TESHT_NO_ISOLATE -u GIT_CONFIG_COUNT -u GIT_CONFIG_PARAMETERS \
    -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 Out=$dir $TESHT_PATHT a_test.bash 2>&1) && rc=$? || rc=$?

  ## assert
  local gotLines signedLines
  gotLines=$(cat $dir/got)
  signedLines=$(cat $dir/signed 2>&1)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$gotLines" $'email=local@example.org\nsigs=1'
    tesht.AssertGot "$signedLines" 'called'
  END
}

# test_nested_run_stays_isolated guards UC-5 2c: a nested run's tests are
# isolated, and tesht.RealEnv there gives that run's own caller's values.
test_nested_run_stays_isolated() {
  local -A case1=([name]='without RealEnv' [mode]=nested   [after]=$IsolatedLineT [outer]='')
  local -A case2=([name]='after RealEnv'   [mode]=restored [after]=$CallerLineT   [outer]='')
  local -A case3=([name]='tesht.Main in the test keeps its kept values'
    [mode]=inProcess [after]=$IsolatedLineT [outer]=$CallerLineT)

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    callerFixture $dir
    showFixture $dir/outer_test.bash
    sed 's/^    //' >>$dir/outer_test.bash <<'    END'
    test_outer() {
      case $Mode in
        nested ) $TeshtBin inner_test.bash >$Out/inner.log 2>&1;;
        restored ) tesht.RealEnv; $TeshtBin inner_test.bash >$Out/inner.log 2>&1;;
        inProcess )
          tesht.Main '' inner_test.bash >$Out/inner.log 2>&1
          tesht.RealEnv
          show >$Out/outer
          ;;
      esac
    }
    END
    showFixture $dir/inner_test.bash
    sed 's/^    //' >>$dir/inner_test.bash <<'    END'
    test_inner() {
      show >$Out/before
      tesht.RealEnv
      show >$Out/after
    }
    END
    local wantLines=$IsolatedLineT$NL$after
    [[ -z $outer ]] || wantLines+=$NL$outer

    ## act
    local runLines rc gotLines
    runLines=$(cd $dir && "${CallerT[@]}" env -u GIT_CONFIG Mode=$mode TeshtBin=$TESHT_PATHT \
      $TESHT_PATHT outer_test.bash 2>&1) && rc=$? || rc=$?
    gotLines=$(cd $dir/out && cat before after $([[ -z $outer ]] || echo outer) 2>&1)

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$gotLines" "$wantLines"
    END
  }

  tesht.Run ${!case@}
}

# test_global_writes_stay_in_the_test guards UC-5 2d: a global-scope write
# reaches neither another test nor the caller's config.
test_global_writes_stay_in_the_test() {
  local -A case1=([name]='serial' [argList]='')
  local -A case2=([name]='-j 2'   [argList]=$'-j\n2')

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    callerFixture $dir
    cp $dir/user.gitconfig $dir/user.before
    sed 's/^    //' >$dir/a_test.bash <<'    END'
    test_writes() {
      git config --global x.z mine
      touch $Out/written
    }
    test_reads() {
      local -i try
      for (( try = 0; try < 100; try++ )); do
        [[ -e $Out/written ]] && break
        sleep 0.05
      done
      echo written=$([[ -e $Out/written ]] && echo yes || echo no) xz=$(git config --global --get x.z || echo empty) >$Out/got
    }
    END

    ## act
    local runLines rc
    runLines=$(cd $dir && "${CallerT[@]}" env -u GIT_CONFIG $TESHT_PATHT ${argList} a_test.bash 2>&1) && rc=$? || rc=$?

    ## assert
    local gotLines configLines
    gotLines=$(cat $dir/out/got)
    configLines=$(diff $dir/user.before $dir/user.gitconfig)
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$gotLines" 'written=yes xz=empty'
      tesht.AssertGot "$configLines" ''
    END
  }

  tesht.Run ${!case@}
}

# test_Main_restores_a_sourcing_callers_git_environment guards UC-5 step 4: a
# shell that sources tesht gets every isolated variable back byte for byte,
# export attribute included, after tesht.Main.
test_Main_restores_a_sourcing_callers_git_environment() {
  local -A case1=([name]='set to awkward values'  [mode]=set     [want]=same)
  local -A case2=([name]='unset'                  [mode]=unset   [want]=same)
  local -A case3=([name]='under set -x'           [mode]=traced  [want]=same)
  local -A case4=([name]='unset under set -u'     [mode]=nounset [want]=$'rc=0\nsame')

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    echo 'test_a() { :; }' >$dir/a_test.bash
    sed 's/^    //' >$dir/caller <<'    END'
    source "$1" a_test.bash
    names=( $2 GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1 TESHT_REALENV_FLAGS TESHT_NO_ISOLATE )
    snapshot() {
      local name
      for name in "${names[@]}"; do
        declare -p "$name" 2>/dev/null || echo "unset $name"
      done
    }
    for name in "${names[@]}"; do
      case $Mode in
        set | traced ) export "$name=two  spaces of $name"$'\n'"-second line";;
        * ) unset "$name";;
      esac
    done
    case $Mode in
      set | traced )
        export SSH_AUTH_SOCK=mark-sock GIT_CONFIG_VALUE_0=mark-canary
        export -n GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM
        ;;
    esac
    IFS=$' \t\n'
    before=$(snapshot)
    [[ $Mode != nounset ]] || set -u
    [[ $Mode != traced ]] || set -x
    tesht.Main '' a_test.bash >/dev/null
    rc=$?
    set +x
    after=$(snapshot)
    [[ $Mode != nounset ]] || echo rc=$rc
    [[ $before == "$after" ]] && echo same || diff <(echo "$before") <(echo "$after")
    END

    ## act
    local gotLines rc namesList
    namesList=$(designIsolated | grep -v '<n>$')
    gotLines=$(cd $dir && "${TopLevelT[@]}" Mode=$mode bash caller $TESHT_PATHT "$namesList" 2>$dir/err) && rc=$? || rc=$?

    ## assert
    local traceLines
    traceLines=$(grep -E 'mark-sock|mark-canary' $dir/err)
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$gotLines" "$want"
      tesht.AssertGot "$traceLines" ''
      [[ $mode != traced ]] || grep -q 'tesht\.Main' $dir/err || { tesht.Log 'the run was not traced'; return 1; }
    END
  }

  tesht.Run ${!case@}
}

# test_Main_restores_a_sourcing_callers_kept_values guards UC-5 step 4 for an
# in-process run: RealEnvT and RealEnvSavedT are as before after tesht.Main.
test_Main_restores_a_sourcing_callers_kept_values() {
  local -A case1=([name]='never set'      [state]=unset)
  local -A case2=([name]='declared empty' [state]=empty)
  local -A case3=([name]='holding values' [state]=values)

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    echo 'test_a() { :; }' >$dir/a_test.bash
    sed 's/^    //' >$dir/caller <<'    END'
    source "$1" a_test.bash
    unset RealEnvT RealEnvSavedT
    case $State in
      empty ) declare -A RealEnvT=();;
      values )
        declare -A RealEnvT=( [a]=$'-n\nsecond line' [-b]=x )
        RealEnvSavedT=noisolate
        ;;
    esac
    snapshot() {
      declare -p RealEnvT 2>/dev/null || echo 'unset RealEnvT'
      echo saved=${RealEnvSavedT-unset}
    }
    before=$(snapshot)
    tesht.Main '' a_test.bash >/dev/null
    after=$(snapshot)
    [[ $before == "$after" ]] && echo same || diff <(echo "$before") <(echo "$after")
    END

    ## act
    local gotLines rc
    gotLines=$(cd $dir && "${TopLevelT[@]}" -u TESHT_NO_ISOLATE State=$state bash caller $TESHT_PATHT 2>&1) && rc=$? || rc=$?

    ## assert
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$gotLines" 'same'
    END
  }

  tesht.Run ${!case@}
}

# test_cli_cache_never_stores_a_RealEnv_file guards UC-2 3c: a file in which a
# test asked for the real environment is run again, directly or through a nested
# run, while another file replays.
test_cli_cache_never_stores_a_RealEnv_file() {
  local -A case1=([name]='a direct call' [file]=direct_test.bash)
  local -A case2=([name]='a nested run'  [file]=outer_test.bash)
  local -A case3=([name]='two calls under noclobber' [file]=noclobber_test.bash)

  subtest() {
    local casename=$1
    eval "$(tesht.Inherit $casename)"

    ## arrange
    local dir
    tesht.MktempDir dir || return 128
    mkdir $dir/repo
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git init -q --template= $dir/repo
    echo 'test_direct() { tesht.RealEnv; echo direct >>$Runs; }' >$dir/repo/direct_test.bash
    echo 'test_inner() { tesht.RealEnv; echo inner >>$Runs; }' >$dir/repo/inner.bash
    echo 'test_outer() { $TeshtBin --cache inner.bash >/dev/null || return 1; echo outer >>$Runs; }' >$dir/repo/outer_test.bash
    printf '%s\n' 'set -o noclobber' 'test_one() { tesht.RealEnv; }' 'test_two() { tesht.RealEnv; }' >$dir/repo/noclobber_test.bash
    echo 'test_control() { echo control >>$Runs; }' >$dir/repo/control_test.bash
    local -a plain=( "${TopLevelT[@]}" -u TESHT_NO_ISOLATE -u TESHT_REALENV_FLAGS
      GIT_CONFIG_GLOBAL=/dev/null XDG_CACHE_HOME=$dir/cache Runs=$dir/runs TeshtBin=$TESHT_PATHT )

    ## act
    local firstLines secondLines rc
    firstLines=$(cd $dir/repo && "${plain[@]}" $TESHT_PATHT --cache $file control_test.bash 2>&1) || :
    secondLines=$(cd $dir/repo && "${plain[@]}" $TESHT_PATHT --cache $file control_test.bash 2>&1) && rc=$? || rc=$?

    ## assert
    local cachedLines
    cachedLines=$(grep -- '--- CACHED' <<<$secondLines)
    tesht.Softly <<'    END'
      tesht.AssertRC $rc 0
      tesht.AssertGot "$cachedLines" $'--- CACHED\tcontrol_test.bash'
    END
  }

  tesht.Run ${!case@}
}

# test_cli_cache_runs_uncached_under_an_unlistable_path guards UC-2 1: a cache
# path that TESHT_REALENV_FLAGS cannot list (':' separates it) is not used, with a
# warning, so a marked file is never stored.
test_cli_cache_runs_uncached_under_an_unlistable_path() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128
  cacheRepo $dir

  ## act
  local firstLines secondLines rc
  firstLines=$(cd $dir/repo && XDG_CACHE_HOME=$dir/a:b $TESHT_PATHT --cache a_test.bash 2>&1) || :
  secondLines=$(cd $dir/repo && XDG_CACHE_HOME=$dir/a:b $TESHT_PATHT --cache a_test.bash 2>&1) && rc=$? || rc=$?

  ## assert
  local warnLines runs_
  warnLines=$(grep -- '--cache:' <<<$secondLines)
  runs_=$(runCount $dir)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$warnLines" 'tesht: --cache: the cache path holds a newline or a colon; running uncached'
    tesht.AssertGot $runs_ 2
  END
}

# test_writeTestConfig_without_a_run_directory guards UC-5 2e's fallback: with no
# run directory the config is a private file of its own, written even where the
# calling shell has noclobber set.
test_writeTestConfig_without_a_run_directory() {
  ## act
  local gotLines
  gotLines=$(env -u TESHT_RUN_ID -u TESHT_RUN_DIR bash -c '
    source "$1" "$1"
    set -o noclobber
    tesht.writeTestConfig path name || exit 1
    stat -c %a -- "$path"
    git config -f "$path" user.email
    rm -f -- "$path"' _ $TESHT_PATHT 2>&1)

  ## assert
  tesht.AssertGot "$gotLines" $'600\ntest@example.com'
}
