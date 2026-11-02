#!/usr/bin/env bash
# run-sample.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Draws the seeded sample of a repository's bin/*_test.bash files and traces
# each one (trace-file.bash) as its own `loadslot run --wait 0` admission, then
# attributes it (attribute.bash). A file that hits the time limit is replaced by
# the next file in the seeded order. Writes under OUTROOT:
#
#   order        every bin/*_test.bash basename, in the seeded order
#   <file>/      trace-file.bash and attribute.bash output per traced file
#   budget.tsv   file, trace rc, admission seconds (queue wait included),
#                traced seconds, substituted-for
#   sample       the files whose traces count, one per line
#
# Usage: run-sample.bash MODE REPO TESHT OUTROOT [SERVE_BIN GO_BIN]
#
#   MODE  era    run from REPO/bin against a fresh ephemeral era-serve
#                (with-era-serve.bash, which needs SERVE_BIN and GO_BIN)
#         plain  run from REPO with the caller's environment
#
# SampleSize (default 10) and Seed (default c0-3202dd84) set the draw:
# `shuf --random-source=<(yes SEED)` over the sorted basenames.

Prog=${0##*/}
Here=${BASH_SOURCE[0]%/*}

# main traces the sample of `repo` into `outroot`.
main() {
  (( $# == 4 || $# == 6 )) || fatal 'usage: run-sample.bash MODE REPO TESHT OUTROOT [SERVE_BIN GO_BIN]' 2
  local mode=$1 repo=$2 tesht=$3 outroot=$4 serveBin=${5:-} goBin=${6:-}
  [[ $mode == era || $mode == plain ]] || fatal "unknown MODE $mode" 2
  [[ $mode == plain || -n $serveBin ]] || fatal 'era mode needs SERVE_BIN and GO_BIN' 2
  [[ -d $outroot ]] || mkdir -m 0700 -- $outroot

  local -i size=${SampleSize:-10}
  local seed=${Seed:-c0-3202dd84}
  ( cd -- $repo/bin && set +o noglob && printf '%s\n' *_test.bash ) | LC_ALL=C sort \
    | shuf --random-source=<(yes $seed) >$outroot/order

  local orderList
  orderList=$(<$outroot/order)
  local -a order=( $orderList )
  local -i next=$size counted=0 i rc
  local cwd=$repo
  [[ $mode == plain ]] || cwd=$repo/bin
  : >$outroot/sample
  [[ -e $outroot/budget.tsv ]] || printf 'file\trc\tadmission_s\ttraced_s\tsubstituted_for\n' >$outroot/budget.tsv

  local file start end traced_
  local -A subFor=()
  for (( i = 0; i < ${#order[@]} && counted < size; i++ )); do
    (( i < next )) || break
    file=${order[i]}
    start=$EPOCHREALTIME
    if [[ $mode == era ]]; then
      loadslot run --wait 0 -- bash $Here/with-era-serve.bash $repo $serveBin $goBin $outroot -- \
        bash $Here/trace-file.bash $tesht $repo/bin/$file $cwd $outroot/$file && rc=$? || rc=$?
    else
      loadslot run --wait 0 -- bash $Here/trace-file.bash $tesht $repo/bin/$file $cwd $outroot/$file && rc=$? || rc=$?
    fi
    end=$EPOCHREALTIME
    traced_=$(sed -n 's/^wall_us=//p' $outroot/$file/meta 2>/dev/null) || traced_=''
    local -i traceRc
    traceRc=$(sed -n 's/^rc=//p' $outroot/$file/meta 2>/dev/null) || traceRc=255
    printf '%s\t%d\t%s\t%s\t%s\n' $file $traceRc "$(seconds $start $end)" "$(usToS "${traced_:-0}")" ${subFor[$i]:-} >>$outroot/budget.tsv
    if (( traceRc == 124 || traceRc == 137 )); then
      subFor[$next]=$file
      next+=1
      continue
    fi
    (( rc == 0 || traceRc != 0 )) || echo "$Prog: $file: admission rc=$rc" >&2
    bash $Here/attribute.bash $outroot/$file $repo
    echo $file >>$outroot/sample
    counted+=1
  done
}

# seconds prints the difference `end` minus `start` of two EPOCHREALTIME values. (C)
seconds() {
  awk -v s=$1 -v e=$2 'BEGIN { printf "%.1f", e - s }'
}

# usToS prints microseconds `us` as seconds. (C)
usToS() {
  awk -v u=$1 'BEGIN { printf "%.1f", u / 1e6 }'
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
