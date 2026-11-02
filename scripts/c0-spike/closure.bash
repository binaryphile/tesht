#!/usr/bin/env bash
# closure.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Measure (a), closure resolution, and the per-test classification of measure
# (b), for one traced file (trace-file.bash and attribute.bash output).
#
# The function table is functions.bash's index. Each non-runner function's
# `declare -f` text, quoted strings included, is split into words; the words that
# name a table function are its calls. A test's static closure is the fixed
# point of calls from the test function. Runner functions (the tesht binary's
# own, keyed by its hash) are left opaque. A function in the closure is
# statically unresolvable if its text holds any of:
#
#   dynamic   an expansion in command position (`$fn args`, `"$cmd"`)
#   dispatch  an expansion as the command argument of a dispatcher (env,
#             command, exec, timeout, xargs, nohup, setsid, nice, stdbuf, sudo,
#             flock, builtin, watch, tesht.Retry, tesht.Smoke) or as the handler
#             or script of trap, tesht.Defer, bash -c, sh -c
#   eval      eval of an expansion, except eval "$(tesht.Inherit ...)"
#   funcname  ${FUNCNAME...}
#   listing   declare -F, typeset -F, compgen -A function
#
# The observed closure adds the table functions xtrace saw run in the test's
# processes and closes over their calls again. A test is observed-resolved if it
# is statically resolved, or if xtrace recorded its processes and was never
# switched off in them.
#
# A test also counts uncacheable when its observed closure, or the top level of
# a file defining a closure function, names RANDOM, SRANDOM, SECONDS,
# EPOCHSECONDS or EPOCHREALTIME, or calls tesht.RealEnv.
#
# Writes TRACEDIR/analysis/classify.tsv, one line per test:
#
#   test verdict static_resolved observed_resolved sites var lenient
#   strict_any strict_test cacheable strict_cacheable_any strict_cacheable_test
#   static_size observed_size
#
# Also TRACEDIR/analysis/cmdwords.tsv (test, a command word in command position
# in its observed closure that is not a table function) and varnames.tsv (test,
# a variable its observed closure or its file's top level expands): measure (c)
# inputs.
# strict_any counts every strict.tsv row; strict_test leaves out rows whose
# caller is a runner function. And TRACEDIR/analysis/closure.tsv: test,
# function, defining file, static|observed.
#
# Usage: closure.bash TRACEDIR

Prog=${0##*/}

# main classifies every test of the trace in `traceDir`.
main() {
  (( $# == 1 )) || fatal 'usage: closure.bash TRACEDIR' 2
  local traceDir=$1
  local fdir=$traceDir/functions adir=$traceDir/analysis

  rm -f -- $adir/classify.tsv $adir/closure.tsv $adir/cmdwords.tsv $adir/varnames.tsv
  gawk -v fdir=$fdir -v adir=$adir "$ClosureAwkLines" \
    $fdir/index $adir/verdicts.tsv $adir/observed.tsv $adir/xoff.tsv $adir/lenient.tsv $adir/strict.tsv $fdir/tests
  sort -o $adir/classify.tsv $adir/classify.tsv
  local f
  for f in closure cmdwords varnames; do
    [[ -e $adir/$f.tsv ]] || : >$adir/$f.tsv
    sort -o $adir/$f.tsv $adir/$f.tsv
  done
}

read -rd '' ClosureAwkLines <<'AWKEND'
function slurp(path,    s, l) {
  s = ""; while ((getline l < path) > 0) s = s l "\n"; close(path); return s
}
function toplevel(path,    s, l, infn) {
  if (path in TopMemo) return TopMemo[path]
  s = ""; infn = 0
  while ((getline l < path) > 0) {
    if (!infn && l ~ /^(function +)?[A-Za-z_][A-Za-z0-9_.:-]*[ \t]*\(\)[ \t]*[{(]?[ \t]*$/) { infn = 1; continue }
    if (infn) { if (l ~ /^[})]/) infn = 0; continue }
    s = s l "\n"
  }
  close(path); TopMemo[path] = s; return s
}
function firstArg(rest,    w) {
  w = rest; sub(/^ +/, "", w); return w
}
function isDyn(w) { return w ~ /^"?\$[^(]/ || w ~ /^"?\$\([^(]/ }
function argvCmd(name, rest,    n, a, i, w, seenDash) {
  n = split(rest, a, " ")
  for (i = 1; i <= n; i++) {
    w = a[i]
    if (w == "") continue
    if (name == "tesht.Retry") { if (w == "--") { seenDash = 1; continue }; if (!seenDash) continue }
    if (w == "--") continue
    if (w ~ /^-/) continue
    if (w ~ /^[A-Za-z_][A-Za-z0-9_]*=/) continue
    if (name == "timeout" && w ~ /^[0-9.]+[smhd]?$/) continue
    if (name == "tesht.Smoke" && w ~ /^[0-9]+$/) continue
    if (name == "flock" && !Flocked) { Flocked = 1; continue }
    return w
  }
  return ""
}
function cmdStarts(t, S,    n, i, c, c2, c3, st, sp, top, dbr, ar, len, hd, j, dl, ln) {
  n = 0; S[++n] = 1; sp = 0; dbr = 0; ar = 0; hd = ""; len = length(t)
  for (i = 1; i <= len; i++) {
    c = substr(t, i, 1); c2 = substr(t, i, 2); c3 = substr(t, i, 3)
    top = (sp > 0) ? st[sp] : ""
    if (top == "'") { if (c == "'") sp--; continue }
    if (c == "\\") { i++; continue }
    if (top == "\"") {
      if (c == "\"") { sp--; continue }
      if (c2 == "$(" && c3 != "$((") { st[++sp] = "("; S[++n] = i + 2; i++ }
      continue
    }
    if (c == "'") { st[++sp] = "'"; continue }
    if (c == "\"") { st[++sp] = "\""; continue }
    if (c3 == "$((" || (c2 == "((" && ar == 0 && c3 != "(((")) { ar++; i += (c3 == "$((") ? 2 : 1; continue }
    if (c2 == "))" && ar > 0) { ar--; i++; continue }
    if (ar > 0) continue
    if (c == "<" && c2 == "<<" && c3 != "<<<") {
      j = i + 2; if (substr(t, j, 1) == "-") j++
      dl = substr(t, j); sub(/^ +/, "", dl); sub(/[ ;|&)>\n].*/, "", dl); gsub(/['"\\]/, "", dl)
      if (dl != "") hd = hd " " dl
      i++; continue
    }
    if (c == "\n") {
      S[++n] = i + 1; dbr = 0
      while (hd != "") {
        sub(/^ /, "", hd); dl = hd; sub(/ .*/, "", dl); hd = (index(hd, " ") ? substr(hd, index(hd, " ")) : "")
        while (i < len) {
          j = index(substr(t, i + 1), "\n"); if (j == 0) { i = len; break }
          ln = substr(t, i + 1, j - 1); i += j
          sub(/^\t+/, "", ln)
          if (ln == dl) break
        }
        S[n] = i + 1
      }
      continue
    }
    if (c2 == "[[") { dbr = 1; i++; continue }
    if (c2 == "]]") { dbr = 0; i++; continue }
    if (c2 == "$(" || c2 == "<(" || c2 == ">(") { st[++sp] = "("; S[++n] = i + 2; i++; continue }
    if (c == ")" && top == "(") { sp--; continue }
    if (dbr) continue
    if (c2 == "&&" || c2 == "||") { S[++n] = i + 2; i++; continue }
    if (c == "|" || c == ";" || c == "&") { S[++n] = i + 1; continue }
  }
  return n
}
function sitesOf(text,    n, S, k, w, rest, a, sites, nl, c, sk) {
  sites = ""
  if (text ~ /FUNCNAME/) sites = sites " funcname"
  if (text ~ /(declare|typeset) +-[a-zA-Z]*F|compgen +-A +function/) sites = sites " listing"
  nl = index(text, "\n"); text = substr(text, nl + 1)
  n = cmdStarts(text, S)
  for (k = 1; k <= n; k++) {
    w = substr(text, S[k], 400); nl = index(w, "\n"); if (nl) w = substr(w, 1, nl - 1)
    sub(/^[ \t({]+/, "", w)
    while (match(w, /^(then|do|else|elif|if|while|until|time|!|\{|\() +/)) w = substr(w, RLENGTH + 1)
    sk = 0
    while (match(w, /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=("[^"]*"|'[^']*'|"[^"]*$|'[^']*$|[^ "';|&]+)*( +|$)/)) {
      if (substr(w, 1, RLENGTH) ~ /\$\(|`/) { sk = 1; break }
      w = substr(w, RLENGTH + 1)
    }
    if (sk || w == "") continue
    a = w; sub(/[ ;|&)].*/, "", a); rest = w; sub(/^[^ ]*/, "", rest)
    if (a ~ /^"?\$\(\(/) continue
    if (isDyn(a)) { sites = sites " dynamic"; continue }
    if (a ~ /^[A-Za-z0-9_.\/+-]+$/ && !(a in Table)) Words[CurFn, a] = 1
    if (a == "eval") {
      if (rest ~ /\$/ && rest !~ /^ +"\$\(tesht\.Inherit /) sites = sites " eval"
      continue
    }
    if (a == "trap" || a == "tesht.Defer") {
      w = firstArg(rest); sub(/^["']/, "", w)
      if (isDyn(w) || w ~ /^\$/) sites = sites " dispatch"
      continue
    }
    if ((a == "bash" || a == "sh") && match(rest, / -c +("|')?([^ ]*)/, c)) {
      if (c[2] ~ /^\$/) sites = sites " dispatch"
      continue
    }
    if (a in Dispatchers) {
      Flocked = 0
      w = argvCmd(a, rest)
      if (w != "" && isDyn(w)) sites = sites " dispatch"
    }
  }
  return sites
}
function close_over(seed, out,    q, h, f, n, m, nb, i) {
  delete out
  h = 0; n = 0
  for (f in seed) { out[f] = 1; q[++n] = f }
  while (h < n) {
    f = q[++h]
    if (f in Runner) continue
    m = split(Adj[f], nb, " ")
    for (i = 1; i <= m; i++) if (!(nb[i] in out)) { out[nb[i]] = 1; q[++n] = nb[i] }
  }
}

BEGIN {
  split("command exec builtin env nohup setsid timeout xargs nice stdbuf sudo flock watch tesht.Retry tesht.Smoke", d, " ")
  for (i in d) Dispatchers[d[i]] = 1
  pass = 0
}
{ pass = ARGIND }
pass == 1 {
  split($0, fld, "	"); Name[FNR] = fld[1]; Table[fld[1]] = FNR; FileOf[fld[1]] = fld[3]
  if (fld[2] == 1) Runner[fld[1]] = 1
  next
}
pass == 2 { split($0, fld, "	"); Verdict[fld[1]] = fld[2]; next }
pass == 3 { split($0, fld, "	"); if (fld[2] in Table) Obs[fld[1], fld[2]] = 1; HasX[fld[1]] = 1; next }
pass == 4 { Xoff[$1] = 1; next }
pass == 5 { split($0, fld, "	"); if (!((fld[1], fld[2]) in LenSeen)) { LenSeen[fld[1], fld[2]] = 1; Len[fld[1]] = Len[fld[1]] (Len[fld[1]] == "" ? "" : ",") fld[2] }; next }
pass == 6 {
  split($0, fld, "	"); SAny[fld[1]] = 1; if (fld[5] == 0) STest[fld[1]] = 1; next
}
pass == 7 { Tests[++NT] = $1; next }
END {
  for (nm in Table) {
    if (nm in Runner) continue
    Body[nm] = slurp(fdir "/bodies/" Table[nm])
    nw = split(Body[nm], ws, /[^A-Za-z0-9_.:-]+/)
    for (j = 1; j <= nw; j++) {
      w = ws[j]; sub(/[.:-]+$/, "", w)
      if (w != nm && (w in Table) && !((nm, w) in Calls)) { Calls[nm, w] = 1; Adj[nm] = Adj[nm] " " w }
    }
    CurFn = nm; Sites[nm] = sitesOf(Body[nm])
    nv = split(Body[nm], vs, /\$\{?/)
    for (j = 2; j <= nv; j++) if (match(vs[j], /^[A-Za-z_][A-Za-z0-9_]*/)) Vars[nm, substr(vs[j], 1, RLENGTH)] = 1
  }
  for (ti = 1; ti <= NT; ti++) {
    t = Tests[ti]
    delete seed; seed[t] = 1
    close_over(seed, st)
    sres = 1; sl = ""
    for (f in st) if (Sites[f] != "") { sres = 0; sl = sl Sites[f] }
    delete seed; for (f in st) seed[f] = 1
    for (k in Obs) { split(k, z, SUBSEP); if (z[1] == t) seed[z[2]] = 1 }
    close_over(seed, ob)
    ores = (sres || ((t in HasX) && !(t in Xoff))) ? 1 : 0
    txt = toplevel(FileOf[t])
    for (f in ob) { if (!(f in Runner)) txt = txt Body[f]; if (FileOf[f] != "" && FileOf[f] != "?") txt = txt toplevel(FileOf[f]) }
    var = ""
    if (txt ~ /\$\{?(RANDOM|SRANDOM|SECONDS|EPOCHSECONDS|EPOCHREALTIME)([^A-Za-z0-9_]|$)/) var = "clockvar"
    if (txt ~ /(^|[^A-Za-z0-9_.])tesht\.RealEnv([^A-Za-z0-9_.]|$)/) var = var (var == "" ? "" : ",") "RealEnv"
    v = (t in Verdict) ? Verdict[t] : "MISSING"
    lu = (t in Len) ? Len[t] : ""
    cache = (v == "PASS" && ores && lu == "" && var == "") ? 1 : 0
    sa = (t in SAny) ? 1 : 0; stt = (t in STest) ? 1 : 0
    ns = 0; for (f in st) ns++; no = 0; for (f in ob) no++
    gsub(/^ +/, "", sl)
    printf "%s\t%s\t%d\t%d\t%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n", t, v, sres, ores, (sl == "" ? "-" : sl), (var == "" ? "-" : var), (lu == "" ? "-" : lu), sa, stt, cache, cache && !sa, cache && !stt, ns, no > (adir "/classify.tsv")
    for (f in ob) printf "%s\t%s\t%s\t%s\n", t, f, FileOf[f], ((f in st) ? "static" : "observed") > (adir "/closure.tsv")
    for (k in Words) { split(k, z, SUBSEP); if (z[1] in ob) WT[t, z[2]] = 1 }
    for (k in Vars) { split(k, z, SUBSEP); if (z[1] in ob) VT[t, z[2]] = 1 }
    nv = split(toplevel(FileOf[t]), vs, /\$\{?/)
    for (j = 2; j <= nv; j++) if (match(vs[j], /^[A-Za-z_][A-Za-z0-9_]*/)) VT[t, substr(vs[j], 1, RLENGTH)] = 1
  }
  for (k in WT) { split(k, z, SUBSEP); print z[1] "\t" z[2] > (adir "/cmdwords.tsv") }
  for (k in VT) { split(k, z, SUBSEP); print z[1] "\t" z[2] > (adir "/varnames.tsv") }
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
