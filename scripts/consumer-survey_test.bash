# Because we are being run by tesht, it is already loaded and doesn't need to be sourced.
IFS=$'\n'
set -o noglob

Tab=$'\t'

# The survey under test and the tesht beside it, found from this file (tesht runs
# test sources with eval, so BASH_SOURCE names tesht, not this file).
SurveyT=$(dirname $TESHT_TEST_FILE)/consumer-survey
TeshtSourceT=$(realpath -- "$(dirname $TESHT_TEST_FILE)/../tesht")

# makeRepo makes a git repo at `dir` with one commit holding `file` whose content
# is `bodyLines`.
makeRepo() {
  local dir=$1 file=$2 bodyLines=$3
  mkdir -p $dir
  git -C $dir init -q --template=
  echo "$bodyLines" >$dir/$file
  git -C $dir add -A
  git -C $dir -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm first
}

# commitFile adds `file` with `bodyLines` to the repo at `dir` in a new commit.
commitFile() {
  local dir=$1 file=$2 bodyLines=$3
  echo "$bodyLines" >$dir/$file
  git -C $dir add -A
  git -C $dir -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm more
}

# teshtRepo commits a copy of the tesht under test into `dir`/teshtrepo, so the
# survey sees a committed tesht with a head, and writes the copy's path into the
# nameref `TESHT_PATH`.
teshtRepo() {
  local dir=$1
  local -n TESHT_PATH=$2
  mkdir $dir/teshtrepo
  cp $TeshtSourceT $dir/teshtrepo/tesht
  makeRepo $dir/teshtrepo README tesht >/dev/null
  TESHT_PATH=$dir/teshtrepo/tesht
}

# admitStub writes an executable `dir`/loadslot that stands in for loadslot: it
# logs each admission's arguments up to `--` to `dir`/admissions, holds a slot
# file open as loadslot does (LOADSLOT_HELD=fd:path), and runs the command.
admitStub() {
  local dir=$1
  cat >$dir/loadslot <<END
#!/usr/bin/env bash
args=''
while [[ \$1 != -- ]]; do args+="\$1 "; shift; done
shift
echo "\$args" >>$dir/admissions
exec {slot}>>$dir/slotfile
export LOADSLOT_HELD=\$slot:$dir/slotfile
exec "\$@"
END
  chmod +x $dir/loadslot
}

# test_canary_reports_each_planted_difference verifies the canary finds the red,
# the pass-to-skip change, the fix and the first-run flake it plants, counts the
# always-red test as no difference, prints counts but no test names, and leaves
# the real state directory alone.
test_canary_reports_each_planted_difference() {
  ## arrange
  local dir
  tesht.MktempDir dir || return 128

  ## act
  local gotLines rc
  gotLines=$(XDG_STATE_HOME=$dir/state $SurveyT --canary 2>$dir/err) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    grep -qx 'new_reds=1' <<<"$gotLines" || { tesht.Log "want new_reds=1 in: $gotLines" "stderr: $(<$dir/err)"; return 1; }
    grep -qx 'verdict_changes=1' <<<"$gotLines" || { tesht.Log "want verdict_changes=1 in: $gotLines"; return 1; }
    grep -qx 'fixed=1' <<<"$gotLines" || { tesht.Log "want fixed=1 in: $gotLines"; return 1; }
    grep -qx 'flaky=1' <<<"$gotLines" || { tesht.Log "want flaky=1 in: $gotLines"; return 1; }
    [[ $gotLines != *test_* ]] || { tesht.Log "stdout must carry no test names: $gotLines"; return 1; }
    [[ ! -e $dir/state ]] || { tesht.Log 'the canary wrote to the real state dir'; return 1; }
  END
}

# test_comparison_confirms_a_fix_before_counting_it verifies a test that failed in
# the baseline and passes now is re-run under both teshts like any other
# difference, and counts as flaky, not fixed, when it passes under the baseline
# tesht on the re-run.
test_comparison_confirms_a_fix_before_counting_it() {
  ## arrange
  local dir tesht
  tesht.MktempDir dir || return 128
  teshtRepo $dir tesht
  admitStub $dir
  # test_a fails on its first run only, so the baseline records FAIL and every later run passes.
  makeRepo $dir/root/a a_test.bash "test_a() { [[ ! -e $dir/ran ]] || return 0; touch $dir/ran; return 1; }"
  loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --out base.tsv >/dev/null 2>$dir/err || return 128

  ## act
  local gotLines rc
  gotLines=$(loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --baseline base.tsv --out cmp.tsv 2>>$dir/err) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    grep -qx 'fixed=0' <<<"$gotLines" || { tesht.Log "want fixed=0 in: $gotLines" "stderr: $(<$dir/err)"; return 1; }
    grep -qx 'flaky=1' <<<"$gotLines" || { tesht.Log "want flaky=1 in: $gotLines"; return 1; }
    grep -qx 'new_reds=0' <<<"$gotLines" || { tesht.Log "want new_reds=0 in: $gotLines"; return 1; }
  END
}

# test_pass_surveys_main_checkouts_into_a_private_record verifies one pass: it
# takes only main checkouts whose test files call tesht, admits one repo per
# loadslot run, records head, repo, test and summary lines in a 0700 dir and a
# 0600 file, prints the record's path and sha256, and leaves no worktree and no
# change behind in the checkout.
test_pass_surveys_main_checkouts_into_a_private_record() {
  ## arrange
  local dir tesht
  tesht.MktempDir dir || return 128
  teshtRepo $dir tesht
  admitStub $dir
  makeRepo $dir/root/a a_test.bash 'test_a() { tesht.AssertRC 0 0; }'
  git -C $dir/root/a worktree add -q $dir/root/a-linked
  makeRepo $dir/root/b b_test.bash 'test_b() { :; }'
  makeRepo $dir/root/c README x

  ## act
  local gotLines rc
  gotLines=$(loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --out t.tsv 2>$dir/err) && rc=$? || rc=$?

  ## assert
  local record=$dir/state/tandem/survey/t.tsv
  local want_
  want_=$(sha256sum <$record | cut -d ' ' -f 1)
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    grep -qx "head=$(git -C $dir/teshtrepo rev-parse HEAD)" $record || { tesht.Log "want the tesht head in: $(<$record)"; return 1; }
    tesht.AssertGot "$(grep '^repo' $record | cut -f 2,3)" "$dir/root/a$Tab$(git -C $dir/root/a rev-parse HEAD)"
    tesht.AssertGot "$(grep '^test' $record)" "test$Tab$dir/root/a${Tab}test_a${Tab}PASS"
    grep -qE '^slot_hours=[0-9]+(\.[0-9]+)?$' $record || { tesht.Log "want slot_hours in: $(<$record)"; return 1; }
    tesht.AssertGot "$(<$dir/admissions)" 'run --wait 0 '
    tesht.AssertGot "$(stat -c %a $dir/state/tandem/survey) $(stat -c %a $record)" '700 600'
    grep -qx "record=$record" <<<"$gotLines" || { tesht.Log "want the record path in: $gotLines"; return 1; }
    grep -qx "sha256=$want_" <<<"$gotLines" || { tesht.Log "want the record sha256 in: $gotLines"; return 1; }
    tesht.AssertGot "$(git -C $dir/root/a worktree list | wc -l)" 2
    tesht.AssertGot "$(git -C $dir/root/a status --porcelain)" ''
  END
}

# test_suite_runs_without_the_slot_fd verifies a suite cannot keep the loadslot
# slot: its processes see neither the slot's file descriptor nor LOADSLOT_HELD.
test_suite_runs_without_the_slot_fd() {
  ## arrange
  local dir tesht
  tesht.MktempDir dir || return 128
  teshtRepo $dir tesht
  admitStub $dir
  # The fixture fails if any fd of its own process points at the slot file.
  makeRepo $dir/root/a a_test.bash 'test_slotless() { tesht.AssertRC 0 0; [[ -z ${LOADSLOT_HELD:-} ]] || return 1; ! ls -l /proc/$BASHPID/fd | grep -q slotfile; }'

  ## act
  local rc
  loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --out t.tsv >/dev/null 2>$dir/err && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "$(grep '^test' $dir/state/tandem/survey/t.tsv | cut -f 3,4)" "test_slotless${Tab}PASS"
  END
}

# test_suite_runs_without_the_callers_tmux_or_run verifies a suite starts as a
# top-level run of its own with private sockets, whatever the survey's caller
# has: no TMUX or TMUX_PANE reaches it, and a caller's TESHT_RUN_ID,
# TESHT_RUN_DIR and TMUX_TMPDIR do not make it a nested run.
test_suite_runs_without_the_callers_tmux_or_run() {
  ## arrange
  local dir tesht
  tesht.MktempDir dir || return 128
  teshtRepo $dir tesht
  admitStub $dir
  mkdir -m 0700 $dir/callerrun
  makeRepo $dir/root/a a_test.bash "test_env() { printf '%s\\n' \"\${TMUX-unset}\" \"\${TMUX_PANE-unset}\" \"\$TESHT_RUN_DIR\" \"\$TMUX_TMPDIR\" >$dir/env; }"

  ## act
  local rc
  TMUX=/tmp/caller-tmux,1,0 TMUX_PANE=%9 TESHT_RUN_ID=caller.1.1 TESHT_RUN_DIR=$dir/callerrun TMUX_TMPDIR=$dir/callerrun \
    loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --out t.tsv >/dev/null 2>$dir/err && rc=$? || rc=$?

  ## assert
  local -a env_=( '' '' '' '' )
  [[ ! -s $dir/env ]] || mapfile -t env_ <$dir/env
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    tesht.AssertGot "${env_[0]}" unset
    tesht.AssertGot "${env_[1]}" unset
    [[ ${env_[2]} == /tmp/tesht.run.* && ${env_[2]} != "$dir"/* ]] || { tesht.Log "want a run dir of its own, got TESHT_RUN_DIR=${env_[2]}"; return 1; }
    tesht.AssertGot "${env_[3]}" "${env_[2]}"
  END
}

# test_comparison_reruns_a_moved_repo_with_the_baseline_tesht verifies a repo
# whose HEAD moved after the baseline is compared at its new HEAD under both
# teshts: a test added since the baseline is no difference, and the pass costs
# two admissions for that repo.
test_comparison_reruns_a_moved_repo_with_the_baseline_tesht() {
  ## arrange
  local dir tesht
  tesht.MktempDir dir || return 128
  teshtRepo $dir tesht
  admitStub $dir
  makeRepo $dir/root/a a_test.bash 'test_a() { tesht.AssertRC 0 0; }'
  loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --out base.tsv >/dev/null 2>$dir/err || return 128
  commitFile $dir/root/a b_test.bash 'test_b() { tesht.AssertRC 0 0; }'

  ## act
  local gotLines rc
  gotLines=$(loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --baseline base.tsv --out cmp.tsv 2>>$dir/err) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 0
    grep -qx 'new_reds=0' <<<"$gotLines" || { tesht.Log "want new_reds=0 in: $gotLines" "stderr: $(<$dir/err)"; return 1; }
    grep -qx 'verdict_changes=0' <<<"$gotLines" || { tesht.Log "want verdict_changes=0 in: $gotLines"; return 1; }
    grep -qx 'flaky=0' <<<"$gotLines" || { tesht.Log "want flaky=0 in: $gotLines"; return 1; }
    tesht.AssertGot "$(wc -l <$dir/admissions)" 3
  END
}

# test_pass_refuses_an_uncommitted_tesht verifies a pass will not survey a tesht
# whose file differs from its commit, since the record names it by its head.
test_pass_refuses_an_uncommitted_tesht() {
  ## arrange
  local dir tesht
  tesht.MktempDir dir || return 128
  teshtRepo $dir tesht
  admitStub $dir
  echo '# local edit' >>$tesht
  makeRepo $dir/root/a a_test.bash 'test_a() { tesht.AssertRC 0 0; }'

  ## act
  local errLines rc
  errLines=$(loadslot=$dir/loadslot XDG_STATE_HOME=$dir/state $SurveyT --root $dir/root --tesht $tesht --out t.tsv 2>&1 >/dev/null) && rc=$? || rc=$?

  ## assert
  tesht.Softly <<'  END'
    tesht.AssertRC $rc 1
    [[ $errLines == *'uncommitted'* ]] || { tesht.Log "want an uncommitted-tesht refusal, got: $errLines"; return 1; }
    [[ ! -e $dir/admissions ]] || { tesht.Log 'no suite may run'; return 1; }
  END
}
