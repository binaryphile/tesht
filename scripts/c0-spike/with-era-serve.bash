#!/usr/bin/env bash
# with-era-serve.bash -- one-off C0 measurement harness (tesht per-function
# cache feasibility spike); not used by tesht at runtime.
#
# Runs a command against a fresh ephemeral era-serve, with the environment era's
# own test harness (bin/mk, mk.testBashOrchestrate) gives tesht: a throwaway
# store, state and code directories, an empty config path, the server's
# address, the ERA_TEST_EPHEMERAL marker, the clone's bin first on PATH, and
# task routing, clock pin and evtctl bypasses removed. Stops the server and
# removes its directory afterwards.
#
# Usage: with-era-serve.bash ERA_REPO SERVE_BIN GO_BIN STATE_PARENT -- CMD [ARG...]

Prog=${0##*/}

# main starts the server under `stateParent`, runs the command, stops the server.
main() {
  (( $# >= 6 )) && [[ $5 == -- ]] || fatal 'usage: with-era-serve.bash ERA_REPO SERVE_BIN GO_BIN STATE_PARENT -- CMD [ARG...]' 2
  local repo=$1 serveBin=$2 goBin=$3 stateParent=$4
  shift 5

  local dir
  safeRun dir mktemp -d $stateParent/serve.XXXXXX
  ServeDir=$dir
  trap stopServer EXIT
  : >$dir/era.log

  PATH=${goBin%/*}:$PATH \
  ERA_QUERY_SCAN_CAP='' \
  ERA_EMBEDDER_BACKEND=varied \
  ERA_DB_PATH=$dir/era.db \
  ERA_EVENTS_PATH=$dir/events.db \
  ERA_STATE_DIR=$dir/state \
  ERA_CODE_PATH=$dir/state/code \
  ERA_CONFIG_PATH=$dir/config.toml \
  ERA_SERVER_ADDR=127.0.0.1:0 \
    $serveBin >>$dir/era.log 2>&1 </dev/null &
  ServePid=$!

  local addr_='' i
  for (( i = 0; i < 120; i++ )); do
    addr_=$(grep -m1 -oE '^era-serve: listening tcp [^[:space:]]+' $dir/era.log | awk '{print $4}') || addr_=''
    [[ -z $addr_ ]] || break
    kill -0 $ServePid 2>/dev/null || fatal 'era-serve died during startup' 1
    sleep 0.25
  done
  [[ -n $addr_ ]] || fatal 'era-serve startup timeout' 1

  local -i rc
  ERA_SERVER_ADDR=http://$addr_ ERA_STATE_DIR=$dir/state \
  ERA_TEST_EPHEMERAL=$dir ERA_TEST_SCAN_CAP='' \
  ERA_TEST_SERVE_BIN=$serveBin ERA_TEST_EMBEDDER_BACKEND=varied \
  PATH=$repo/bin:$PATH \
    env -u TASK_HASH -u ERA_NOW_NS -u EVTCTL_CLAIM_FORCE -u EVTCTL_CLAIM_FORCE_REASON \
      -u EVTCTL_CLAIM_FORCE_LIVE -u EVTCTL_IDENTITY_GUARD_SKIP "$@" && rc=$? || rc=$?
  return $rc
}

# stopServer sends TERM, then KILL, to the server and removes its directory.
stopServer() {
  local status=$?
  if [[ -n ${ServePid:-} ]] && kill -0 $ServePid 2>/dev/null; then
    kill -TERM $ServePid 2>/dev/null
    wait $ServePid 2>/dev/null
    ! kill -0 $ServePid 2>/dev/null || kill -KILL $ServePid 2>/dev/null
  fi
  [[ ${ServeDir:-} != */serve.?????? ]] || rm -rf -- $ServeDir
  exit $status
}

# safe writes `2` into the caller's variable named `1` if it is non-empty and IFS-clean.
safe() {
  (( $# == 2 )) || { echo "safe: expected 2 args, got $#" >&2; exit 1; }
  local -n DST=$1
  [[ $1 == DST ]]       && { echo "safe: destination name 'DST' collides with safe's own nameref" >&2; exit 1; }
  [[ $2 == *[$IFS]* ]]  && { echo "safe: $1 contains IFS characters" >&2; exit 1; }
  [[ -z $2 ]]           && { echo "safe: $1 is empty" >&2; exit 1; }
  DST=$2
}

# safeRun runs CMD and writes its output into the caller's variable named `1` via safe.
safeRun() {
  (( $# >= 2 )) || { echo "safeRun: expected DEST and a command, got $# args" >&2; exit 1; }
  [[ $1 == safeRunOutLines ]] && { echo "safeRun: destination name 'safeRunOutLines' is reserved by safeRun" >&2; exit 1; }
  local safeRunOutLines
  safeRunOutLines=$("${@:2}") || { echo "safeRun: $1: command failed (rc=$?)" >&2; exit 1; }
  safe "$1" "$safeRunOutLines"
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
