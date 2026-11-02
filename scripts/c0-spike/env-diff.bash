#!/usr/bin/env bash
# env-diff.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Measure (c), cross-session key drift: compares two env-snapshot.bash outputs
# and classifies each variable or tool that differs (or is present in only one):
#
#   genuine   a sampled closure or test top level names the variable (NAMESFILE
#             lists those names), or it is a tool identity (path or hash)
#   spurious  in the C1 allowlist (HOME TMPDIR LANG LC_* TZ TERM CI GIT_*
#             GNUPGHOME SSH_AUTH_SOCK XDG_* and behaviour-changing TESHT_*),
#             but no sampled function names it
#   unkeyed   neither named nor allowlisted: outside a C1 key either way
#   excluded  never keyed by C1: PATH, TESHT_RUN_*, reap, audit and REAL_*
#             settings, variables bash itself maintains
#
# Prints one line per differing entry: class<TAB>var|tool<TAB>NAME, then
# key=value counts. Names only; snapshots hold no values.
#
# Usage: env-diff.bash SNAPSHOT1 SNAPSHOT2 NAMESFILE

Prog=${0##*/}

# main prints the classified differences between two snapshots.
main() {
  (( $# == 3 )) || fatal 'usage: env-diff.bash SNAPSHOT1 SNAPSHOT2 NAMESFILE' 2
  gawk -F'\t' "$DiffAwkLines" $3 $1 $2
}

read -rd '' DiffAwkLines <<'AWKEND'
function excluded(n) {
  return n == "PATH" || n ~ /^TESHT_(RUN_|REAP_|AUDIT)/ || n ~ /^REAL_/ ||
         n ~ /^(SHLVL|PWD|OLDPWD|_|BASHPID|BASH_.*|LINENO|RANDOM|SRANDOM|SECONDS|EPOCHSECONDS|EPOCHREALTIME|SHELLOPTS|BASHOPTS|PPID|UID|EUID|COLUMNS|LINES)$/
}
function allowed(n) {
  return n ~ /^(HOME|TMPDIR|LANG|TZ|TERM|CI|GNUPGHOME|SSH_AUTH_SOCK)$/ || n ~ /^(LC_|GIT_|XDG_|TESHT_)/
}
{ pass = ARGIND }
pass == 1 { Named[$1] = 1; next }
pass == 2 { V1[$1 "\t" $2] = ($1 == "tool") ? $3 "\t" $4 : $3; next }
pass == 3 { V2[$1 "\t" $2] = ($1 == "tool") ? $3 "\t" $4 : $3; next }
END {
  for (k in V1) All[k] = 1
  for (k in V2) All[k] = 1
  for (k in All) {
    if ((k in V1) && (k in V2) && V1[k] == V2[k]) continue
    split(k, z, "\t"); kind = z[1]; n = z[2]
    if (kind == "tool") cls = "genuine"
    else if (excluded(n)) cls = "excluded"
    else if (n in Named) cls = "genuine"
    else if (allowed(n)) cls = "spurious"
    else cls = "unkeyed"
    print cls "\t" kind "\t" n
    Count[cls]++
  }
  printf "genuine=%d\nspurious=%d\nunkeyed=%d\nexcluded=%d\n", Count["genuine"], Count["spurious"], Count["unkeyed"], Count["excluded"]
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
