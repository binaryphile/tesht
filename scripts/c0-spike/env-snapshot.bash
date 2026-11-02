#!/usr/bin/env bash
# env-snapshot.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Records what a cache key could see of the calling session, without values:
#
#   var<TAB>NAME<TAB>sha256 of the value      one line per exported variable
#   tool<TAB>WORD<TAB>path<TAB>sha256 of file one line per word in WORDSFILE
#                                             that is not a builtin or keyword
#                                             (path and hash are - when the
#                                             word does not resolve)
#
# A value goes from bash straight into sha256sum through a pipe; it is never
# printed, logged or written. OUT is created mode 0600.
#
# Usage: env-snapshot.bash OUT [WORDSFILE]

Prog=${0##*/}

# main writes the snapshot of this session to `out`.
main() {
  (( $# == 1 || $# == 2 )) || fatal 'usage: env-snapshot.bash OUT [WORDSFILE]' 2
  local out=$1 words=${2:-}

  ( umask 077; : >$out )
  local kvLines='' name hash=''
  while IFS='' read -r -d '' kvLines; do
    name=${kvLines%%=*}
    IFS=' ' read -r hash _ < <(printf '%s' "${kvLines#*=}" | sha256sum)
    printf 'var\t%s\t%s\n' $name $hash >>$out
  done < <(env -0)

  [[ -n $words ]] || return 0
  local word='' path_ kind_
  while IFS='' read -r word; do
    [[ -n $word ]] || continue
    kind_=$(type -t -- $word 2>/dev/null) || kind_=''
    [[ $kind_ != builtin && $kind_ != keyword ]] || continue
    path_=$(type -P -- $word 2>/dev/null) || path_=''
    if [[ -z $path_ ]]; then
      printf 'tool\t%s\t-\t-\n' $word >>$out
      continue
    fi
    IFS=' ' read -r hash _ < <(sha256sum <"$path_")
    printf 'tool\t%s\t%s\t%s\n' $word "$path_" $hash >>$out
  done <$words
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
