#!/usr/bin/env bash
# trace-file.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Runs one test file under tesht with strace following every process and with
# xtrace exported to every bash it starts, then dumps the function table the
# file defines. Writes into OUTDIR:
#
#   strace.log   strace -f -q -ttt -y output (file, process and network
#                syscalls; -q keeps the exit records that split reused pids)
#   xtrace.log   xtrace lines, PS4 = +<EPOCHREALTIME>|<BASHPID>|<FUNCNAME chain>|
#   tesht.out    tesht's own stdout and stderr
#   functions/   output of functions.bash for the same file
#   meta         key=value lines: rc, wall microseconds, file, cwd
#
# Usage: trace-file.bash TESHT TESTFILE CWD OUTDIR
#
# The caller supplies any suite environment (an ephemeral server address, say)
# in the environment. TraceTimeout (seconds, default 600) bounds the run.
# xtrace goes to fd 199: suites that `flock 9` would otherwise receive the
# trace in their lock files, since bash writes xtrace to whatever fd
# BASH_XTRACEFD names.

Prog=${0##*/}
Here=${BASH_SOURCE[0]%/*}

# main traces `testfile` from `cwd` and dumps its function table into `outdir`.
main() {
  (( $# == 4 )) || fatal 'usage: trace-file.bash TESHT TESTFILE CWD OUTDIR' 2
  local tesht=$1 testfile=$2 cwd=$3 outdir=$4

  [[ -x $tesht && -f $testfile && -d $cwd ]] || fatal 'TESHT, TESTFILE or CWD missing' 2
  [[ -d $outdir ]] || mkdir -m 0700 -- $outdir

  bash $Here/functions.bash $tesht $testfile $cwd $outdir/functions

  local -i start end rc
  start=${EPOCHREALTIME/./}
  (
    cd -- $cwd
    exec 199>$outdir/xtrace.log
    timeout --kill-after=10 ${TraceTimeout:-600} \
      strace -f --seccomp-bpf -q -ttt -y -s 4096 \
        -e trace=%file,%process,%network -o $outdir/strace.log -- \
        env SHELLOPTS=xtrace BASH_XTRACEFD=199 \
          PS4='+${EPOCHREALTIME}|${BASHPID}|${FUNCNAME[@]-}|' \
          $tesht $testfile
  ) >$outdir/tesht.out 2>&1 && rc=$? || rc=$?
  end=${EPOCHREALTIME/./}

  cat >$outdir/meta <<END
rc=$rc
wall_us=$(( end - start ))
file=$testfile
cwd=$cwd
END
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
