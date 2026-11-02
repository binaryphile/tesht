#!/usr/bin/env bash
# replay.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Measure (d), history replay. For each of the last N first-parent commits C on
# REPO's HEAD, a passing sampled test function F is selected if:
#
#   (i)   C changes a path F's trace read or executed, other than a file the
#         test file sources (a file that defines a function in its table);
#   (ii)  a function whose text differs between C^ and C, in a file the test
#         file sources or in the test file itself, is in F's observed closure;
#   (iii) C changes the non-function top level of a file the test file sources,
#         or of F's own test file.
#
# Function text is compared after dropping comment-only and blank lines and
# trailing blanks. A sourced file that fails `bash -n` at C^ or C falls back
# to whole-file: any change to it selects every test of a file that sources
# it. Nothing from REPO is executed.
#
# Writes into OUTDIR:
#
#   commits.tsv  commit, selected, passing, selected_cacheable, cacheable,
#                run (selected or uncacheable), files_selected, files,
#                files_run, absent_at_head (1 if C touches a path absent at
#                HEAD), fallbacks
#   selected.tsv commit, test file, test (one line per selection)
#   summary      key=value: median, p75 and max of each share, commits that
#                select any test, commits touching paths absent at HEAD,
#                fallback count
#
# Usage: replay.bash REPO N OUTDIR TRACEDIR...
#
# A TRACEDIR is one trace-file.bash/attribute.bash/closure.bash output; files
# are named by their test file. ReplayAlt=FILE=TRACEDIR (one pair) substitutes
# another trace (an older re-trace, say) for the sampled file FILE.

Prog=${0##*/}

# main replays the last `n` commits of `repo` against the traces given.
main() {
  (( $# >= 4 )) || fatal 'usage: replay.bash REPO N OUTDIR TRACEDIR...' 2
  local repo=$1 n=$2 outdir=$3
  shift 3
  [[ -d $outdir ]] || mkdir -m 0700 -- $outdir
  local work=$outdir/work
  [[ -d $work ]] || mkdir -m 0700 -- $work

  local traceDir file
  : >$work/model
  for traceDir in "$@"; do
    file=${traceDir%/}
    file=${file##*/}
    if [[ -n ${ReplayAlt:-} && ${ReplayAlt%%=*} == "$file" ]]; then
      traceDir=${ReplayAlt#*=}
    fi
    model $file $traceDir >>$work/model
  done

  local commitList
  commitList=$(git -C $repo rev-list --first-parent -n $n HEAD)
  : >$work/changes
  local c
  for c in $commitList; do
    changes $repo $c $work >>$work/changes
  done

  gawk -v out=$outdir "$ReplayAwkLines" $work/model $work/changes
}

# model prints the replay model of test file `file` from `traceDir`.
#
# Lines: T file test cacheable | R file test path | C file test path-of-closure-fn fn |
# S file sourced-path | F file test-file-path. Paths are relative to the
# checkout the trace ran in, so a trace from another worktree of `repo` fits.
model() {
  local file=$1 traceDir=$2
  local abs root
  safeRun abs sed -n 's/^file=//p' $traceDir/meta
  safeRun root git -C ${abs%/*} rev-parse --show-toplevel
  echo "F	$file	${abs#"$root"/}"
  awk -F'\t' -v f=$file -v repo=$root '
    FILENAME ~ /index$/ { if (index($3, repo "/") == 1) print "S\t" f "\t" substr($3, length(repo) + 2); next }
    FILENAME ~ /classify.tsv$/ { if ($2 == "PASS") print "T\t" f "\t" $1 "\t" $10; next }
    FILENAME ~ /reads.tsv$/ { print "R\t" f "\t" $1 "\t" $3; next }
    FILENAME ~ /closure.tsv$/ { if (index($3, repo "/") == 1) print "C\t" f "\t" $1 "\t" substr($3, length(repo) + 2) "\t" $2 }
  ' $traceDir/functions/index $traceDir/analysis/classify.tsv $traceDir/analysis/reads.tsv $traceDir/analysis/closure.tsv | sort -u
}

# changes prints, for commit `c` of `repo`, its changed paths and, for each
# changed bash-looking file, the functions whose text differs and whether its
# top level differs or it fell back to whole-file.
#
# Lines: P commit path absent | D commit path fn | L commit path | W commit path
changes() {
  local repo=$1 c=$2 work=$3
  local parent
  safeRun parent git -C $repo rev-parse $c^
  local pathList
  pathList=$(git -C $repo diff --name-status -M $parent $c | awk -F'\t' '{ for (i = 2; i <= NF; i++) print $i }' | sort -u)
  local path absent
  for path in $pathList; do
    absent=0
    git -C $repo cat-file -e HEAD:$path 2>/dev/null || absent=1
    echo "P	$c	$path	$absent"
    [[ $path == *.bash || $path == *.sh || $path == bin/* || $path == lib/* ]] || continue
    git -C $repo show $parent:$path >$work/old 2>/dev/null || : >$work/old
    git -C $repo show $c:$path >$work/new 2>/dev/null || : >$work/new
    if ! bash -n $work/old 2>/dev/null || ! bash -n $work/new 2>/dev/null; then
      echo "W	$c	$path"
      continue
    fi
    gawk -v c=$c -v p=$path "$ExtractAwkLines" $work/old $work/new
  done
}

read -rd '' ExtractAwkLines <<'AWKEND'
function clean(l) { sub(/[ \t]+$/, "", l); return l }
{ side = ARGIND }
{
  l = $0
  if (!(side in InFn)) InFn[side] = ""
  if (InFn[side] == "") {
    if (match(l, /^(function +)?([A-Za-z_][A-Za-z0-9_.:-]*)[ \t]*\(\)[ \t]*[{(][^}]*[})][ \t;]*$/, m)) { Body[side, m[2]] = clean(l); Seen[side]++; Names[m[2]]; next }
    if (match(l, /^(function +)?([A-Za-z_][A-Za-z0-9_.:-]*)[ \t]*\(\)[ \t]*[{(]?[ \t]*$/, m)) { InFn[side] = m[2]; Body[side, m[2]] = clean(l); Seen[side]++; Names[m[2]]; next }
    if (l !~ /^[ \t]*(#|$)/) Top[side] = Top[side] clean(l) "\n"
    next
  }
  if (l !~ /^[ \t]*(#|$)/) Body[side, InFn[side]] = Body[side, InFn[side]] "\n" clean(l)
  if (l ~ /^[})]/) InFn[side] = ""
}
END {
  for (n in Names) if (Body[1, n] != Body[2, n]) print "D\t" c "\t" p "\t" n
  if (Top[1] != Top[2]) print "L\t" c "\t" p
}
AWKEND

read -rd '' ReplayAwkLines <<'AWKEND'
function pct(arr, n, q,    i, s, k) {
  if (n == 0) return 0
  for (i = 1; i <= n; i++) s[i] = arr[i]
  asort(s); k = int(q * (n - 1) + 1.5); if (k > n) k = n
  return s[k]
}
{ pass = ARGIND }
pass == 1 {
  split($0, f, "\t")
  if (f[1] == "F") { TestFile[f[2]] = f[3]; IsTestFile[f[3]] = f[2] }
  else if (f[1] == "S") Sourced[f[2], f[3]] = 1
  else if (f[1] == "T") { Pass[f[2], f[3]] = f[4]; NPass++; if (f[4] == 1) NCache++; FilesOf[f[2]] = 1 }
  else if (f[1] == "R") Reads[f[2], f[3], f[4]] = 1
  else if (f[1] == "C") Clo[f[2], f[3], f[4], f[5]] = 1
  next
}
pass == 2 {
  split($0, f, "\t"); c = f[2]
  if (!(c in Seen)) { Seen[c] = 1; Order[++NC] = c }
  if (f[1] == "P") { Chg[c, f[3]] = 1; if (f[4] == 1) Absent[c] = 1 }
  else if (f[1] == "D") Diff[c, f[3], f[4]] = 1
  else if (f[1] == "L") Lev[c, f[3]] = 1
  else if (f[1] == "W") { Whole[c, f[3]] = 1; Fallbacks++; FbCommit[c] = 1 }
  next
}
END {
  nf = 0; for (fl in FilesOf) nf++
  for (ci = 1; ci <= NC; ci++) {
    c = Order[ci]; sel = 0; selC = 0; run = 0; delete FSel; delete FRun
    for (k in Pass) {
      split(k, z, SUBSEP); fl = z[1]; t = z[2]; tf = TestFile[fl]; hit = 0
      for (q in Chg) {
        split(q, y, SUBSEP); if (y[1] != c) continue; p = y[2]
        src = ((fl, p) in Sourced) || p == tf
        if (!src && ((fl, t, p) in Reads)) { hit = 1; break }
        if (src && (((c, p) in Lev) || ((c, p) in Whole))) { hit = 1; break }
        if (src) for (d in Diff) {
          split(d, x, SUBSEP)
          if (x[1] == c && x[2] == p && ((fl, t, p, x[3]) in Clo)) { hit = 1; break }
        }
        if (hit) break
      }
      if (hit) { sel++; FSel[fl] = 1; if (Pass[k] == 1) selC++; printf "%s\t%s\t%s\n", c, fl, t > (out "/selected.tsv") }
      if (hit || Pass[k] != 1) { run++; FRun[fl] = 1 }
    }
    nfs = 0; for (fl in FSel) nfs++
    nfr = 0; for (fl in FRun) nfr++
    S[ci] = (NPass ? sel / NPass : 0); SC[ci] = (NCache ? selC / NCache : 0); R[ci] = (NPass ? run / NPass : 0)
    FSel2[ci] = (nf ? nfs / nf : 0); FRun2[ci] = (nf ? nfr / nf : 0)
    if (sel > 0) Any++
    if (c in Absent) NAbs++
    printf "%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n", c, sel, NPass, selC, NCache, run, nfs, nf, nfr, (c in Absent), (c in FbCommit) > (out "/commits.tsv")
  }
  printf "commits=%d\npassing=%d\ncacheable=%d\nfiles=%d\n", NC, NPass, NCache, nf > (out "/summary")
  printf "share_median=%.4f\nshare_p75=%.4f\nshare_max=%.4f\n", pct(S, NC, .5), pct(S, NC, .75), pct(S, NC, 1) > (out "/summary")
  printf "cacheable_share_median=%.4f\ncacheable_share_p75=%.4f\ncacheable_share_max=%.4f\n", pct(SC, NC, .5), pct(SC, NC, .75), pct(SC, NC, 1) > (out "/summary")
  printf "run_share_median=%.4f\nrun_share_p75=%.4f\nrun_share_max=%.4f\n", pct(R, NC, .5), pct(R, NC, .75), pct(R, NC, 1) > (out "/summary")
  printf "file_share_median=%.4f\nfile_share_p75=%.4f\nfile_share_max=%.4f\n", pct(FSel2, NC, .5), pct(FSel2, NC, .75), pct(FSel2, NC, 1) > (out "/summary")
  printf "file_run_share_median=%.4f\nfile_run_share_p75=%.4f\nfile_run_share_max=%.4f\n", pct(FRun2, NC, .5), pct(FRun2, NC, .75), pct(FRun2, NC, 1) > (out "/summary")
  printf "commits_selecting_any=%d\ncommits_touching_absent_at_head=%d\nfallbacks=%d\n", Any, NAbs, Fallbacks > (out "/summary")
}
AWKEND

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
