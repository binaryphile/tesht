#!/usr/bin/env bash
# functions.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Dumps the function table a test file defines, the way tesht builds it: in a
# subshell, source the tesht binary, then eval the file's text without its
# trailing `tesht.Main "$@"` line. Writes into OUTDIR:
#
#   index      name<TAB>runner<TAB>file<TAB>line, one line per function;
#              runner=1 for a function the tesht binary defines and the test
#              file leaves unchanged (keyed by tesht's own hash, so opaque)
#   bodies/N   `declare -f` text of the function on line N of index
#   tests      the file's test_* names, in tesht's discovery order
#   rc         exit status of the top-level eval
#
# Usage: functions.bash TESHT TESTFILE CWD OUTDIR

Prog=${0##*/}

# main writes the function table of `testfile` into `outdir`.
main() {
  (( $# == 4 )) || fatal 'usage: functions.bash TESHT TESTFILE CWD OUTDIR' 2
  local tesht=$1 testfile=$2 cwd=$3 outdir=$4

  [[ -d $outdir ]] || mkdir -m 0700 -- $outdir
  [[ -d $outdir/bodies ]] || mkdir -m 0700 -- $outdir/bodies
  awk '/^test_[-_.a-zA-Z0-9]+()/ { sub(/\(.*/, "", $1); print $1 }' $testfile >$outdir/tests

  ( dumpTable $tesht $testfile $cwd $outdir ) </dev/null >/dev/null 2>$outdir/stderr
}

# dumpTable sources `tesht`, evals `testfile` and writes index, bodies and rc.
#
# Runs in its own subshell: the eval defines the file's functions here.
dumpTable() {
  local tesht=$1 testfile=$2 cwd=$3 outdir=$4

  cd -- $cwd
  TESHT_TEST_FILE=$(realpath -- $testfile)
  export TESHT_TEST_FILE
  # tesht's top level runs without errexit (its `read -rd ''` returns 1).
  set +e
  # shellcheck disable=SC1090 # the tesht under measurement, named at run time
  source $tesht $testfile
  set -e

  local -A runnerTextLines=()
  local name
  for name in $(declare -F | awk '{print $3}'); do
    runnerTextLines[$name]=$(declare -f -- $name)
  done

  local sourceLines
  sourceLines=$(grep -v '^tesht\.Main "\$@"$' $testfile)
  local -i rc
  set +e
  eval "$sourceLines"
  rc=$?
  set -e
  echo $rc >$outdir/rc

  shopt -s extdebug
  local -i n=0
  local runner where_ file_='' line_='' textLines
  : >$outdir/index
  for name in $(declare -F | awk '{print $3}'); do
    n+=1
    textLines=$(declare -f -- $name)
    runner=0
    [[ -v runnerTextLines[$name] && ${runnerTextLines[$name]} == "$textLines" ]] && runner=1
    where_=$(declare -F -- $name)
    IFS=' ' read -r _ line_ file_ <<<"$where_"
    [[ $file_ == "${BASH_SOURCE[0]}" || $file_ == main || $file_ == environment ]] && file_=$TESHT_TEST_FILE
    printf '%s\t%s\t%s\t%s\n' $name $runner "${file_:-?}" "${line_:-0}" >>$outdir/index
    printf '%s\n' "$textLines" >$outdir/bodies/$n
  done
}

# fatal writes `msg` to stderr and exits with `rc` (default $?, never 0).
fatal() {
  local msg=$1 rc=${2:-$?}
  echo "${Prog:-${0##*/}}: fatal: $msg" >&2
  [[ $rc =~ ^[0-9]+$ ]] && (( 10#$rc % 256 )) || rc=1
  exit $rc
}

IFS=$'\n'
set -o noglob
set -uo pipefail

return 2>/dev/null

set -e
main "$@"
