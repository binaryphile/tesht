#!/usr/bin/env bash
# attribute.bash -- one-off C0 measurement harness (tesht per-function cache
# feasibility spike); not used by tesht at runtime.
#
# Attributes the syscalls and xtrace lines of one traced file (trace-file.bash
# output) to the test functions that caused them, and writes per-test records
# into TRACEDIR/analysis:
#
#   verdicts.tsv   test, PASS|FAIL|SKIP (from tesht's own output)
#   lenient.tsv    test, class, path: inputs measure (b) counts uncacheable --
#                  a read, stat or exec under /proc (not the test's own pids),
#                  /sys, /run or /tmp outside the run directory and outside
#                  any path the test created first, and any connect() except
#                  to an AF_UNIX path inside those
#   strict.tsv     test, kind, detail, calling function, runner: exec of date,
#                  uuidgen, shuf or mktemp, or an open of /dev/urandom or
#                  /dev/random; runner=1 when the calling function belongs to
#                  the tesht binary (tesht.MktempDir's mktemp, say)
#   reads.tsv      test, read|exec, path relative to REPO (files the test read
#                  or executed inside the repository; measure (d) input)
#   observed.tsv   test, function name xtrace saw run in the test's processes
#   xoff.tsv       test: xtrace was switched off somewhere in its processes
#   summary        key=value: instances, test roots, unattached instances
#
# A test's processes are its subshell (found through xtrace: the first line
# whose FUNCNAME chain starts `test_X tesht.test`, for a test_X the file itself
# defines, so a tesht a test runs on fixtures cannot claim a root) and every
# process descended from it in strace's own clone records, so a backgrounded or
# setsid child that outlives its test stays with that test. A pid reused after an exit record
# starts a new process instance. Paths inside REPO are repository inputs and
# never count as /tmp reads, wherever the checkout lives, and neither do the
# directories above REPO when the checkout itself sits under /tmp. Paths under
# /tmp/tesht.failflag. are tesht's own per-test sentinels and are ignored.
#
# Usage: attribute.bash TRACEDIR REPO

Prog=${0##*/}

# main writes TRACEDIR/analysis for the trace in `traceDir`.
main() {
  (( $# == 2 )) || fatal 'usage: attribute.bash TRACEDIR REPO' 2
  local traceDir=$1 repo=$2
  local out=$traceDir/analysis
  [[ -d $out ]] || mkdir -m 0700 -- $out
  rm -f -- $out/*.tsv

  local cwd
  safeRun cwd sed -n 's/^cwd=//p' $traceDir/meta

  verdicts $traceDir/tesht.out >$out/verdicts.tsv
  gawk -v out=$out -v repo=$repo -v rootCwd=$cwd -v runnerIndex=$traceDir/functions/index \
    -v testList=$traceDir/functions/tests \
    "$AttributeAwkLines" $traceDir/xtrace.log $traceDir/strace.log $traceDir/xtrace.log
  local f
  for f in lenient strict reads observed xoff; do
    [[ -e $out/$f.tsv ]] || : >$out/$f.tsv
    sort -o $out/$f.tsv $out/$f.tsv
  done
}

# verdicts prints test<TAB>verdict for each test function in tesht output `file`.
#
# A test with any FAIL or FATAL line (its own or a subtest's) is FAIL; else any
# PASS makes it PASS; a test with only SKIP lines is SKIP.
verdicts() {
  sed -e 's/\x1b\[[0-9;]*m//g' -e 's/\r/\n/g' $1 | gawk -F'\t' '
    /^--- (PASS|FAIL|SKIP|FATAL)/ {
      split($1, w, " "); v = w[2]; name = $NF
      sub(/:.*/, "", name); sub(/\/.*/, "", name)
      if (name !~ /^test_/) next
      if (v == "FAIL" || v == "FATAL") st[name] = "FAIL"
      else if (v == "PASS" && st[name] != "FAIL") st[name] = "PASS"
      else if (v == "SKIP" && !(name in st)) st[name] = "SKIP"
    }
    END { for (n in st) print n "\t" st[n] }' | sort
}

read -rd '' AttributeAwkLines <<'AWKEND'
function unq(s) {
  gsub(/\\"/, "\"", s); gsub(/\\\\/, "\\", s); return s
}
function norm(p,    n, a, i, o, k) {
  n = split(p, a, "/"); k = 0
  for (i = 1; i <= n; i++) {
    if (a[i] == "" || a[i] == ".") continue
    if (a[i] == "..") { if (k > 0) k--; continue }
    o[++k] = a[i]
  }
  p = ""; for (i = 1; i <= k; i++) p = p "/" o[i]
  return p == "" ? "/" : p
}
function resolve(base, p) {
  if (p ~ /^\//) return norm(p)
  return norm(base "/" p)
}
function newInst(pid, ts, par) {
  NI++; IPid[NI] = pid; IStart[NI] = ts; Cur[pid] = NI; Alive[NI] = 1
  Parent[NI] = par
  ICwd[NI] = (par != "" && (par in ICwd)) ? ICwd[par] : rootCwd
  InstsOf[pid] = InstsOf[pid] " " NI
  return NI
}
function instAt(pid, ts,    n, a, i, best) {
  n = split(InstsOf[pid], a, " "); best = ""
  for (i = 1; i <= n; i++) if (IStart[a[i]] <= ts + 0.05) best = a[i]
  if (best == "" && n > 0) best = a[1]
  return best
}
function inRepo(path) { return path == repo || index(path, repo "/") == 1 }
function keep(path) {
  return path ~ /^\/(proc|sys|run|tmp)(\/|$)/ || path ~ /^\/dev\/u?random$/ || inRepo(path)
}
function addEv(inst, ts, kind, path, x) {
  NE++; EInst[NE] = inst; ETs[NE] = ts; EKind[NE] = kind; EPath[NE] = path; EX[NE] = x
}
function testOf(i,    j) {
  if (i in TestMemo) return TestMemo[i]
  j = i
  while (j != "" && !(j in RootTest)) j = Parent[j]
  TestMemo[i] = (j == "") ? "" : RootTest[j]
  return TestMemo[i]
}
function exempt(p, t,    c, d) {
  if (RunDir != "" && (p == RunDir || index(p, RunDir "/") == 1)) return 1
  if (p != "/tmp" && index(repo "/", p "/") == 1) return 1
  if (p ~ /^\/tmp\/tesht\.failflag\./) return 1
  if (p ~ /^\/proc\/(self|thread-self)(\/|$)/) return 1
  if (match(p, /^\/proc\/([0-9]+)(\/|$)/, d) && ((t, d[1]) in Pids)) return 1
  for (c in Created) if (p == c || index(p, c "/") == 1) return 1
  return 0
}

BEGIN {
  pass = 0
  while ((getline line < runnerIndex) > 0) {
    split(line, f, "\t"); if (f[2] == 1) Runner[f[1]] = 1
  }
  Strict["date"]; Strict["uuidgen"]; Strict["shuf"]; Strict["mktemp"]
  while ((getline line < testList) > 0) OwnTest[line] = 1
}
{ pass = ARGIND }

pass == 1 {
  if (!match($0, /^\++([0-9]+\.[0-9]+)\|([0-9]+)\|([^|]*)\|/, m)) next
  n = split(m[3], ch, " ")
  if (n >= 2 && (ch[1] in OwnTest) && ch[2] == "tesht.test" && !(ch[1] in RootPid)) {
    RootPid[ch[1]] = m[2]; RootTs[ch[1]] = m[1]
  }
  next
}

pass == 2 {
  if (!match($0, /^([0-9]+) +([0-9]+\.[0-9]+) (.*)$/, m)) next
  pid = m[1]; ts = m[2]; rest = m[3]
  if (rest ~ /^\+\+\+ (exited with|killed by)/) {
    if (pid in Cur) { Alive[Cur[pid]] = 0; IEnd[Cur[pid]] = ts }
    next
  }
  if (rest ~ /^---/) next
  if (rest ~ / <unfinished \.\.\.>$/) { sub(/ <unfinished \.\.\.>$/, "", rest); Pending[pid] = rest; next }
  if (match(rest, /^<\.\.\. [a-z0-9_]+ resumed>(.*)$/, r)) { rest = Pending[pid] r[1]; delete Pending[pid] }
  inst = (pid in Cur && Alive[Cur[pid]]) ? Cur[pid] : newInst(pid, ts, "")
  if (!match(rest, /^([a-z0-9_]+)\((.*)\) += (-?[0-9]+|\?|0x[0-9a-f]+)(.*)$/, s)) next
  sc = s[1]; args = s[2]; ret = s[3]

  if (sc ~ /^(clone|clone3|fork|vfork)$/) {
    if (ret + 0 <= 0) next
    c = ret
    if ((c in Cur) && Parent[Cur[c]] == "" && Cur[c] != 1) { Parent[Cur[c]] = inst; if (!Cwdset[Cur[c]]) ICwd[Cur[c]] = ICwd[inst] }
    else newInst(c, ts, inst)
    next
  }
  if (sc == "connect") {
    addr = args; sub(/^[^,]*, /, "", addr); sub(/, [0-9]+$/, "", addr)
    if (match(addr, /sun_path="([^"]*)"/, a)) addEv(inst, ts, "connect_unix", resolve(ICwd[inst], unq(a[1])), ret)
    else addEv(inst, ts, "connect", "", addr)
    next
  }
  path = ""; base = ICwd[inst]
  if (match(args, /^(AT_FDCWD|[0-9]+)<([^>]*)>, "((\\.|[^"\\])*)"/, a)) { base = a[2]; path = unq(a[3]) }
  else if (match(args, /^"((\\.|[^"\\])*)"/, a)) path = unq(a[1])
  if (path == "") next
  full = resolve(base, path)

  if (sc == "chdir") { if (ret == 0) { ICwd[inst] = full; Cwdset[inst] = 1 } ; next }
  if (sc == "mkdir" || sc == "mkdirat") {
    if (ret == 0 && full ~ /^\/tmp\/tesht\.run\.[A-Za-z0-9]{6}$/ && RunDir == "") RunDir = full
    if (ret == 0 && keep(full)) addEv(inst, ts, "create", full, "")
    next
  }
  if (sc ~ /^(rename|renameat|renameat2|link|linkat|symlink|symlinkat)$/) {
    if (ret != 0) next
    t = ""
    if (match(args, /, (AT_FDCWD|[0-9]+)<([^>]*)>, "((\\.|[^"\\])*)"[^"]*$/, b)) t = resolve(b[2], unq(b[3]))
    else if (match(args, /^"(\\.|[^"\\])*", "((\\.|[^"\\])*)"/, b)) t = resolve(ICwd[inst], unq(b[2]))
    if (t != "" && keep(t)) addEv(inst, ts, "create", t, "")
    next
  }
  if (sc == "execve") {
    if (ret != 0) next
    nm = full; sub(/.*\//, "", nm)
    if (nm in Strict) addEv(inst, ts, "strict_exec", full, nm)
    if (keep(full)) addEv(inst, ts, "exec", full, "")
    next
  }
  if (!keep(full)) next
  if (sc ~ /^open/ && args ~ /O_CREAT/ && args ~ /O_EXCL|O_TRUNC/ && ret + 0 >= 0) { addEv(inst, ts, "create", full, ""); next }
  if (full ~ /^\/dev\/u?random$/) { if (sc ~ /^open/) addEv(inst, ts, "strict_rand", full, ""); next }
  rd = (sc ~ /^open/ && ret + 0 >= 0 && args !~ /O_WRONLY/) ? "read" : "access"
  addEv(inst, ts, rd, full, ret)
  next
}

pass == 3 {
  if (!match($0, /^\++([0-9]+\.[0-9]+)\|([0-9]+)\|([^|]*)\|(.*)$/, m)) next
  if (!Mapped) {
    Mapped = 1
    for (t in RootPid) { i = instAt(RootPid[t], RootTs[t]); if (i != "") RootTest[i] = t }
  }
  i = instAt(m[2], m[1]); if (i == "") next
  t = testOf(i); if (t == "") next
  split(m[3], ch, " "); fn = (ch[1] == "") ? "(top)" : ch[1]
  Obs[t, fn] = 1
  cmd = m[4]
  if (cmd ~ /^set (\+x|\+o xtrace|\+[a-wyz]*x)/ || cmd ~ /^shopt -u -o xtrace/) Xoff[t] = 1
  w = cmd; sub(/ .*/, "", w); sub(/.*\//, "", w)
  if (w in Strict) { NX++; XPid[NX] = m[2]; XTs[NX] = m[1]; XName[NX] = w; XFn[NX] = fn }
  next
}

END {
  if (!Mapped) for (t in RootPid) { i = instAt(RootPid[t], RootTs[t]); if (i != "") RootTest[i] = t }
  for (i = 1; i <= NI; i++) { t = testOf(i); if (t != "") Pids[t, IPid[i]] = 1; else if (Parent[i] == "" && i != 1) Unattached++ }
  for (k = 1; k <= NE; k++) { t = testOf(EInst[k]); if (t == "") continue; Idx[t] = Idx[t] " " k }
  for (t in Idx) {
    n = split(substr(Idx[t], 2), ks, " ")
    for (jj = 1; jj <= n; jj++) srt[jj] = sprintf("%020.6f %d", ETs[ks[jj]], ks[jj])
    asort(srt); delete Created
    for (jj = 1; jj <= n; jj++) {
      split(srt[jj], q, " "); k = q[2]; p = EPath[k]; kind = EKind[k]
      if (kind == "create") { Created[p] = 1; continue }
      if (inRepo(p)) { if (kind == "read" || kind == "exec") Reads[t, kind, substr(p, length(repo) + 2)] = 1; continue }
      if (kind == "strict_exec") {
        best = ""; bts = -1; pp = IPid[EInst[k]]; par = Parent[EInst[k]]; ppid = (par == "") ? "" : IPid[par]
        for (x = 1; x <= NX; x++)
          if ((XPid[x] == pp || XPid[x] == ppid) && XName[x] == EX[k] && XTs[x] <= ETs[k] + 0.001 && XTs[x] > bts) { bts = XTs[x]; best = XFn[x] }
        rn = ((best in Runner) || best ~ /^tesht\./) ? 1 : 0
        printf "%s\texec\t%s\t%s\t%d\n", t, EX[k], (best == "" ? "?" : best), rn > (out "/strict.tsv")
        continue
      }
      if (kind == "strict_rand") { printf "%s\trandom\t%s\t?\t0\n", t, p > (out "/strict.tsv"); continue }
      if (kind == "connect") { Len[t, "connect", EX[k]] = 1; continue }
      if (kind == "connect_unix") { if (!exempt(p, t)) Len[t, "connect", "unix:" p] = 1; continue }
      if (p ~ /^\/(proc|sys|run|tmp)\/./ && !exempt(p, t)) { c = p; sub(/^\//, "", c); sub(/\/.*/, "", c); Len[t, c, p] = 1 }
    }
    delete srt
  }
  for (key in Len) { split(key, z, SUBSEP); print z[1] "\t" z[2] "\t" z[3] > (out "/lenient.tsv") }
  for (key in Reads) { split(key, z, SUBSEP); print z[1] "\t" z[2] "\t" z[3] > (out "/reads.tsv") }
  for (key in Obs) { split(key, z, SUBSEP); print z[1] "\t" z[2] > (out "/observed.tsv") }
  for (t in Xoff) print t > (out "/xoff.tsv")
  nr = 0; for (t in RootPid) nr++
  printf "instances=%d\ntest_roots=%d\nunattached_instances=%d\nrun_dir=%s\nevents=%d\n", NI, nr, Unattached, RunDir, NE > (out "/summary")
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
