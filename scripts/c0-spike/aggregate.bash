#!/usr/bin/env bash
# aggregate.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Per-suite aggregates of measures (a) and (b) over traced files (closure.bash
# output). Prints key=value lines, with no file or function names:
#
#   functions, passing, failing, skipped, missing, excluded_share
#   static_resolved, observed_resolved            measure (a), over passing
#   lenient_fw, lenient_filew                     cacheable / passing, function-
#                                                 and file-weighted
#   lenient_fw_ci90, lenient_filew_ci90           file-level bootstrap: files
#                                                 resampled with replacement,
#                                                 Draws draws (default 1000),
#                                                 seed BootSeed
#   static_fw (+ _filew, _ci90)                   lenient, but static resolution
#   strict_any_fw, strict_test_fw                 lenient, and no strict hit
#     (+ _filew, _ci90)                           (any caller / test callers only)
#   libinit_fw                                    lenient, ignoring library-init
#                                                 reads (LibInitRe)
#   reason_<class>                                uncacheable passing functions
#                                                 per lenient class, clockvar
#   file_shares                                   per-file lenient shares,
#                                                 sorted, as percentages
#
# IncludeFailed=1 counts failing functions as passing, classified from the
# inputs their traced runs recorded (for failures a trace itself induced).
#
# Usage: aggregate.bash TRACEDIR...

Prog=${0##*/}

# main prints the aggregates over the given trace directories.
main() {
  (( $# >= 1 )) || fatal 'usage: aggregate.bash TRACEDIR...' 2
  local args=() d
  for d in "$@"; do
    args+=( $d/analysis/classify.tsv $d/analysis/lenient.tsv )
  done
  # Tab-separated: the sites column can hold several space-separated words.
  gawk -F'\t' -v draws=${Draws:-1000} -v seed=${BootSeed:-20261101} -v includeFailed=${IncludeFailed:-0} \
    -v libre=${LibInitRe:-$LibInitDefault} \
    "$AggregateAwkLines" "${args[@]}"
}

# LibInitDefault matches reads a C library or language runtime makes when a
# program starts (SELinux, cgroup CPU-limit and CPU-count probes), the same for
# every test on a host.
LibInitDefault='^/proc/(filesystems|mounts)$|^/sys/fs/selinux(/|$)|^/sys/fs/cgroup/cgroup[.]controllers$|^/sys/devices/system/cpu/(online|possible|present)$'

read -rd '' AggregateAwkLines <<'AWKEND'
function pct(arr, n, q,    i, s, k) {
  for (i = 1; i <= n; i++) s[i] = arr[i]
  asort(s); k = int(q * (n - 1) + 1.5); if (k > n) k = n; if (k < 1) k = 1
  return s[k]
}
function ci(col,    d, i, j, f, num, den, mean, nf2, fw, filew) {
  for (d = 1; d <= draws; d++) {
    num = 0; den = 0; mean = 0; nf2 = 0
    for (i = 1; i <= NF_; i++) {
      j = int(rand() * NF_) + 1; f = FileIdx[j]
      num += Num[f, col]; den += Pass[f]
      if (Pass[f] > 0) { mean += Num[f, col] / Pass[f]; nf2++ }
    }
    fw[d] = den ? num / den : 0; filew[d] = nf2 ? mean / nf2 : 0
  }
  return sprintf("%.4f-%.4f %.4f-%.4f", pct(fw, draws, .05), pct(fw, draws, .95), pct(filew, draws, .05), pct(filew, draws, .95))
}
function share(col,    f, num, den, mean, n) {
  num = 0; den = 0; mean = 0; n = 0
  for (f in Pass) { num += Num[f, col]; den += Pass[f]; if (Pass[f] > 0) { mean += Num[f, col] / Pass[f]; n++ } }
  return sprintf("%.4f %.4f", den ? num / den : 0, n ? mean / n : 0)
}
BEGIN { srand(seed) }
FILENAME ~ /classify\.tsv$/ {
  f = FILENAME; sub(/\/analysis\/classify\.tsv$/, "", f)
  if (!(f in Seen)) { Seen[f] = 1; FileIdx[++NF_] = f; Pass[f] = 0 }
  Fns++; v = $2
  if (v != "PASS") Ex[v]++
  if (v != "PASS" && !(includeFailed && v == "FAIL")) next
  if (v == "FAIL") $10 = ($4 && $6 == "-" && $7 == "-") ? 1 : 0
  Pass[f]++; Passing++
  key = f SUBSEP $1
  Sres[key] = $3; Ores[key] = $4; Var[key] = $6; Len[key] = $7; SAny[key] = $8; STest[key] = $9; Cache[key] = $10
  if ($3) NS++; if ($4) NO++
  next
}
FILENAME ~ /lenient\.tsv$/ {
  f = FILENAME; sub(/\/analysis\/lenient\.tsv$/, "", f)
  key = f SUBSEP $1
  if ($3 !~ libre) NonLib[key] = 1
  Cls[key, $2] = 1
  next
}
END {
  for (key in Cache) {
    split(key, z, SUBSEP); f = z[1]
    c = Cache[key]
    Num[f, "len"] += c
    Num[f, "static"] += (c && Sres[key])
    Num[f, "sany"] += (c && !SAny[key])
    Num[f, "stest"] += (c && !STest[key])
    Num[f, "libinit"] += (Ores[key] && Var[key] == "-" && !(key in NonLib))
    if (!c) {
      if (Var[key] != "-") Reason["clockvar"]++
      if (!Ores[key]) Reason["unresolved"]++
      for (k in Cls) { split(k, y, SUBSEP); if (y[1] == f && y[2] == z[2]) Reason[y[3]]++ }
    }
  }
  excl = Ex["FAIL"] + Ex["SKIP"] + Ex["MISSING"]
  printf "files=%d\nfunctions=%d\npassing=%d\nfailing=%d\nskipped=%d\nmissing=%d\nexcluded_share=%.4f\n", NF_, Fns, Passing, Ex["FAIL"], Ex["SKIP"], Ex["MISSING"], Fns ? excl / Fns : 0
  printf "static_resolved=%.4f\nobserved_resolved=%.4f\n", Passing ? NS / Passing : 0, Passing ? NO / Passing : 0
  split(share("len"), a, " "); printf "lenient_fw=%.4f\nlenient_filew=%.4f\n", a[1], a[2]
  split(ci("len"), b, " "); printf "lenient_fw_ci90=%s\nlenient_filew_ci90=%s\n", b[1], b[2]
  split(share("static"), a, " "); printf "static_fw=%.4f\nstatic_filew=%.4f\n", a[1], a[2]
  split(share("sany"), a, " "); printf "strict_any_fw=%.4f\nstrict_any_filew=%.4f\n", a[1], a[2]
  split(share("stest"), a, " "); printf "strict_test_fw=%.4f\nstrict_test_filew=%.4f\n", a[1], a[2]
  split(ci("stest"), b, " "); printf "strict_test_fw_ci90=%s\nstrict_test_filew_ci90=%s\n", b[1], b[2]
  split(ci("sany"), b, " "); printf "strict_any_fw_ci90=%s\nstrict_any_filew_ci90=%s\n", b[1], b[2]
  split(ci("static"), b, " "); printf "static_fw_ci90=%s\nstatic_filew_ci90=%s\n", b[1], b[2]
  split(share("libinit"), a, " "); printf "libinit_fw=%.4f\nlibinit_filew=%.4f\n", a[1], a[2]
  for (r in Reason) printf "reason_%s=%d\n", r, Reason[r]
  n = 0; for (f in Pass) if (Pass[f] > 0) { n++; fs[n] = Num[f, "len"] / Pass[f] }
  asort(fs); line = ""
  for (i = 1; i <= n; i++) line = line (i > 1 ? "," : "") sprintf("%.0f%%", fs[i] * 100)
  printf "file_shares=%s\n", line
}
AWKEND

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
