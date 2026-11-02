#!/usr/bin/env bash
# canary.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Runs every C0 measure on fixtures with known answers and checks each answer.
# With --wrong, each measure is checked against one deliberately wrong
# expectation instead, and must report FAIL: a check never seen failing is not
# evidence.
#
#   (a)  closure resolution: a static helper call resolves; a call through a
#        built name ("${fn}Helper") and an eval of an expansion do not, and the
#        observed closure picks up the helper the built name ran
#   (b)  uncacheable inputs: a /proc read, a pre-existing /tmp read, a TCP
#        connect; a create-then-read of a fresh /tmp file and an allowlisted
#        variable read stay cacheable
#   strict  a date exec is uncacheable only in the strict share
#   attribution  a backgrounded child, a double-forked setsid daemon and a
#        bash -c child's EXIT trap reached through eval each read /tmp after
#        their test returned; each read lands on its own test, and the test
#        running at that moment stays clean
#   (c)  env drift: a named variable is genuine, an allowlisted unnamed one is
#        spurious, an unlisted one is unkeyed, a tool that resolves elsewhere
#        is genuine
#   (d)  history replay over a fixture repository, one commit per branch:
#        (ii) a helper only test_a reaches, (i) an executed script,
#        (iii) a sourced file's top level, a rename, and an unsourceable file
#        (whole-file fallback, twice)
#   aggregate  per-suite shares over a synthetic classification whose sites
#        column holds a space
#
# Usage: canary.bash TESHT OUTDIR [--wrong]
#
# Run it as one `loadslot run --wait 0` admission: it runs tesht twice.

Prog=${0##*/}
Here=${BASH_SOURCE[0]%/*}

# main builds the fixtures under `outdir`, runs the measures and checks them.
main() {
  (( $# == 2 || $# == 3 )) || fatal 'usage: canary.bash TESHT OUTDIR [--wrong]' 2
  local tesht=$1 outdir=$2
  [[ ${3:-} != --wrong ]] || Wrong=1
  [[ -d $outdir ]] || mkdir -m 0700 -- $outdir

  local repo=$outdir/fixture
  [[ ! -e $repo ]] || fatal "$repo exists; use a fresh OUTDIR" 2
  buildFixture $repo

  local pre
  safeRun pre mktemp /tmp/c0canary.pre.XXXXXX
  echo pre >$pre
  export C0_PRE=$pre

  local f
  for f in canary_test.bash replay_test.bash; do
    bash $Here/trace-file.bash $tesht $repo/bin/$f $repo $outdir/$f
    bash $Here/attribute.bash $outdir/$f $repo
    bash $Here/closure.bash $outdir/$f
  done
  rm -f -- $pre

  checkA $outdir/canary_test.bash/analysis
  checkB $outdir/canary_test.bash/analysis
  checkStrict $outdir/canary_test.bash/analysis
  checkAttribution $outdir/canary_test.bash/analysis
  checkC $outdir
  checkD $repo $outdir
  checkAggregate $outdir

  echo "checks=$CHECKS failures=$FAILURES wrong=$Wrong"
  (( FAILURES == 0 ))
}

## fixtures

# buildFixture creates the fixture repository at `repo` with its replay history.
buildFixture() {
  local repo=$1
  mkdir -p -- $repo/bin
  git -C $repo init -q
  git -C $repo config user.email canary@example.invalid
  git -C $repo config user.name canary
  cat >$repo/bin/canary_test.bash <<'END'
IFS=$'\n'
set -o noglob

fixHelper() {
  echo helped
}

test_bgChildTmp() {
  ( sleep 0.3; cat "$C0_PRE" >/dev/null ) &
}

test_setsidDaemon() {
  ( setsid bash -c 'sleep 0.3; cat "$C0_PRE" >/dev/null' </dev/null >/dev/null 2>&1 & )
}

test_bashCTrapEval() {
  local cmd="bash -c 'trap \"sleep 0.3; cat \$C0_PRE >/dev/null\" EXIT; true' &"
  eval "$cmd"
}

test_staticHelper() {
  local got
  got=$(fixHelper)
  sleep 1
  tesht.AssertGot "$got" helped
}

test_dynamicCall() {
  local fn=fix got
  got=$("${fn}Helper")
  tesht.AssertGot "$got" helped
}

test_procRead() {
  cat /proc/loadavg >/dev/null
}

test_tmpPreexisting() {
  cat "$C0_PRE" >/dev/null
}

test_tmpCreateThenRead() {
  local f=/tmp/c0canary.fresh.$BASHPID
  echo x >$f
  cat $f >/dev/null
  rm -f $f
}

test_dateExec() {
  date +%s >/dev/null
}

test_tcpConnect() {
  { exec 3<>/dev/tcp/127.0.0.1/9; } 2>/dev/null || true
}

test_allowlistedVar() {
  local lang=${LANG:-none}
  [[ -n $lang ]]
}
END
  cat >$repo/bin/lib.bash <<'END'
LibVar=1

helperA() {
  echo a
}

helperB() {
  echo b
}
END
  cat >$repo/bin/replay_test.bash <<'END'
IFS=$'\n'
set -o noglob
source "${TESHT_TEST_FILE%/*}/lib.bash"

test_a() {
  local got
  got=$(helperA)
  tesht.AssertGot "$got" a
}

test_b() {
  local got
  got=$(helperB)$("${TESHT_TEST_FILE%/*}/script.sh")
  tesht.AssertGot "$got" bs
}

test_c() {
  local got
  got=$(cat "${TESHT_TEST_FILE%/*}/data.txt")
  tesht.AssertGot "$got" d
}
END
  printf '%s\n' '#!/usr/bin/env bash' 'echo s' >$repo/bin/script.sh
  chmod +x $repo/bin/script.sh
  echo d >$repo/bin/data.txt
  commit $repo 'c0 base'

  sed -i 's/^  echo a$/  printf "%s\\n" a/' $repo/bin/lib.bash
  commit $repo 'c1 helperA body'
  sed -i 's/^echo s$/printf "s\\n"/' $repo/bin/script.sh
  commit $repo 'c2 executed script'
  sed -i 's/^LibVar=1$/LibVar=2/' $repo/bin/lib.bash
  commit $repo 'c3 lib top level'
  git -C $repo mv bin/data.txt bin/data2.txt
  sed -i 's#/data.txt#/data2.txt#' $repo/bin/replay_test.bash
  commit $repo 'c4 rename'
  sed -i 's/^  printf "%s\\n" a$/  printf "%s\\n" a (/' $repo/bin/lib.bash
  commit $repo 'c5 unsourceable lib'
  sed -i 's/^  printf "%s\\n" a ($/  printf "%s\\n" a/' $repo/bin/lib.bash
  commit $repo 'c6 lib fixed'
}

# commit records every change in repo `1` as one commit with message `2`.
commit() {
  git -C $1 add -A
  git -C $1 commit -q -m "$2"
}

## checks

# expect records one check named `label` under `measure`: `got` against `want`,
# or against `wrong` in --wrong mode.
expect() {
  local measure=$1 label=$2 got_=$3 want_=$4 wrong_=${5:-}
  CHECKS+=1
  if (( Wrong )) && [[ -n $wrong_ ]]; then
    want_=$wrong_
  fi
  if [[ $got_ == "$want_" ]]; then
    echo "PASS $measure $label"
  else
    echo "FAIL $measure $label: got '$got_' want '$want_'"
    FAILURES+=1
  fi
}

# col prints column `3` of the classify.tsv row for test `2` in analysis dir `1`.
col() {
  awk -F'\t' -v t=$2 -v n=$3 '$1 == t { print $n }' $1/classify.tsv
}

# has prints 1 if analysis file `1` has a row for test `2` of kind `3` (any
# kind if omitted), else 0.
has() {
  awk -F'\t' -v t=$2 -v k=${3:-} '$1 == t && (k == "" || $2 == k) { f = 1 } END { print f + 0 }' $1
}

# checkA checks measure (a) in analysis dir `a`.
checkA() {
  local a=$1
  expect a 'static helper resolves'  "$(col $a test_staticHelper 3)" 1
  expect a 'built-name call unresolved'   "$(col $a test_dynamicCall 3)"  0 1
  expect a 'built-name call observed'   "$(col $a test_dynamicCall 4)"  1
  expect a 'observed closure adds the helper' \
    "$(awk -F'\t' '$1 == "test_dynamicCall" && $2 == "fixHelper" { print $4 }' $a/closure.tsv)" observed
  expect a 'eval of an expansion unresolved' "$(col $a test_bashCTrapEval 3)" 0
}

# checkB checks measure (b) in analysis dir `a`.
checkB() {
  local a=$1
  expect b '/proc read'                "$(has $a/lenient.tsv test_procRead proc)"       1 0
  expect b 'pre-existing /tmp read'    "$(has $a/lenient.tsv test_tmpPreexisting tmp)"  1
  expect b 'TCP connect'               "$(has $a/lenient.tsv test_tcpConnect connect)"  1
  expect b 'fresh /tmp file cacheable' "$(col $a test_tmpCreateThenRead 10)" 1
  expect b 'allowlisted var cacheable' "$(col $a test_allowlistedVar 10)"    1
  expect b 'static helper cacheable'   "$(col $a test_staticHelper 10)"      1
  expect b '/proc read uncacheable'    "$(col $a test_procRead 10)"          0
}

# checkStrict checks the strict share in analysis dir `a`.
checkStrict() {
  local a=$1
  expect strict 'date exec lenient-cacheable'  "$(col $a test_dateExec 10)"    1
  expect strict 'date exec strict hit'         "$(col $a test_dateExec 9)"     1 0
  expect strict 'date exec strict-uncacheable' "$(col $a test_dateExec 12)"    0
  expect strict 'static helper no strict hit'  "$(col $a test_staticHelper 9)" 0
}

# checkAttribution checks that late reads land on the test that started them.
checkAttribution() {
  local a=$1
  expect attribution 'backgrounded child'      "$(has $a/lenient.tsv test_bgChildTmp tmp)"    1 0
  expect attribution 'setsid daemon'           "$(has $a/lenient.tsv test_setsidDaemon tmp)"  1
  expect attribution 'bash -c trap via eval'   "$(has $a/lenient.tsv test_bashCTrapEval tmp)" 1
  expect attribution 'concurrent test clean'   "$(has $a/lenient.tsv test_staticHelper)"      0
  expect attribution 'no unattached processes' "$(sed -n 's/^unattached_instances=//p' $a/summary)" 0
}

# checkC checks measure (c) with two synthetic snapshots under `outdir`.
checkC() {
  local outdir=$1
  local c=$outdir/c
  mkdir -p -- $c/bin1 $c/bin2
  printf '%s\n' '#!/bin/sh' 'echo one' >$c/bin1/c0canarytool
  printf '%s\n' '#!/bin/sh' 'echo two' >$c/bin2/c0canarytool
  chmod +x $c/bin1/c0canarytool $c/bin2/c0canarytool
  printf '%s\n' c0canarytool cat >$c/words
  echo LANG >$c/names
  env LANG=a TERM=a C0FOO=a PATH=$c/bin1:$PATH bash $Here/env-snapshot.bash $c/snap1 $c/words
  env LANG=b TERM=b C0FOO=b PATH=$c/bin2:$PATH bash $Here/env-snapshot.bash $c/snap2 $c/words
  bash $Here/env-diff.bash $c/snap1 $c/snap2 $c/names >$c/diff
  expect c 'named var genuine'        "$(awk -F'\t' '$3 == "LANG" { print $1 }' $c/diff)"         genuine
  expect c 'allowlisted var spurious' "$(awk -F'\t' '$3 == "TERM" { print $1 }' $c/diff)"         spurious genuine
  expect c 'unlisted var unkeyed'     "$(awk -F'\t' '$3 == "C0FOO" { print $1 }' $c/diff)"        unkeyed
  expect c 'moved tool genuine'       "$(awk -F'\t' '$3 == "c0canarytool" { print $1 }' $c/diff)" genuine
  expect c 'unmoved tool absent'      "$(awk -F'\t' '$3 == "cat" { print $1 }' $c/diff)"          ''
  expect c 'no values in snapshots'   "$(awk -F'\t' '$1 == "var" && ($3 == "a" || $3 == "b")' $c/snap1 $c/snap2 | wc -l)" 0
}

# checkD checks measure (d) on the fixture history in `repo`.
checkD() {
  local repo=$1 outdir=$2
  bash $Here/replay.bash $repo 6 $outdir/d $outdir/replay_test.bash
  local commitList
  commitList=$(git -C $repo rev-list --first-parent -n 6 --reverse HEAD)
  local -a commits=( $commitList )
  local -a wants=( test_a test_b 'test_a,test_b,test_c' test_c 'test_a,test_b,test_c' 'test_a,test_b,test_c' )
  local -a labels=( '(ii) helper only test_a reaches' '(i) executed script' '(iii) sourced top level' rename
    'unsourceable file, broken' 'unsourceable file, fixed' )
  local i got_ wrong_
  for (( i = 0; i < 6; i++ )); do
    got_=$(awk -F'\t' -v c=${commits[i]} '$1 == c { print $3 }' $outdir/d/selected.tsv | sort | paste -sd,)
    wrong_=''
    (( i != 0 )) || wrong_=test_a,test_b
    expect d ${labels[i]} "$got_" ${wants[i]} "$wrong_"
  done
  expect d 'fallbacks reported' "$(sed -n 's/^fallbacks=//p' $outdir/d/summary)" 2
  expect d 'commits touching paths absent at HEAD' "$(sed -n 's/^commits_touching_absent_at_head=//p' $outdir/d/summary)" 1
}

# checkAggregate checks aggregate.bash on a synthetic classification under
# `outdir`, one of whose rows has a sites value holding a space.
checkAggregate() {
  local outdir=$1
  local g=$outdir/agg/f1/analysis
  mkdir -p -- $g
  cat >$g/classify.tsv <<'END'
test_a	PASS	0	1	dynamic eval	-	-	0	0	1	1	1	2	3
test_b	PASS	1	1	-	-	-	1	1	1	0	0	1	1
test_c	PASS	1	1	-	-	proc	0	0	0	0	0	1	1
test_d	FAIL	1	1	-	-	-	0	0	0	0	0	1	1
END
  printf 'test_c\tproc\t/proc/loadavg\n' >$g/lenient.tsv
  bash $Here/aggregate.bash $outdir/agg/f1 >$outdir/agg/out
  expect aggregate 'passing count'        "$(sed -n 's/^passing=//p' $outdir/agg/out)"        3
  expect aggregate 'excluded share'       "$(sed -n 's/^excluded_share=//p' $outdir/agg/out)" 0.2500
  expect aggregate 'lenient share'        "$(sed -n 's/^lenient_fw=//p' $outdir/agg/out)"     0.6667 0.5000
  expect aggregate 'static share'         "$(sed -n 's/^static_fw=//p' $outdir/agg/out)"      0.3333
  expect aggregate 'strict share, tests'  "$(sed -n 's/^strict_test_fw=//p' $outdir/agg/out)" 0.3333
}

## helpers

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

declare -i CHECKS=0 FAILURES=0 Wrong=0

IFS=$'\n'
set -o noglob
set -uo pipefail

return 2>/dev/null

set -e
main "$@"
