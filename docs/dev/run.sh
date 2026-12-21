#!/bin/zsh
# The coordinator's unattended driver; docs/dev/README.md says what it does.
# usage: KEEL_DEV_LOGS=<folder outside the repository> [KEEL_REVIEW_DIR=<folder for the review worktree>] zsh docs/dev/run.sh
SELF="$0"
main() {
  local m rc=0 audits before lane="" hook waited=0
  REPO="${KEEL_REPO:-$(cd "$(dirname "$SELF")/../.." && pwd)}"
  L="${KEEL_DEV_LOGS:?set KEEL_DEV_LOGS to a folder outside the repository}"
  R="${KEEL_REVIEW_DIR:-}"
  AGY="${KEEL_AGY:-agy}"
  MODEL="${KEEL_MODEL:-gemini-4-carbon-high}"
  FALLBACK="${KEEL_FALLBACK_MODEL:-claude-opus-5-5-high}"
  POLL="${KEEL_POLL:-10}"
  IDLE="${KEEL_IDLE_WAIT:-600}"
  TSV="$REPO/docs/dev/milestones.tsv"
  QUOTA=""
  mkdir -p "$L" || return 2
  cd "$REPO" || return 2
  touch "$L/done.txt" "$L/review-queue.txt" "$L/review-finished.txt" "$L/review-ready.txt" "$L/review-in.txt"
  cp "$L/review-finished.txt" "$L/review-seen.txt"
  rm -f "$L/main-finished"

  say() { print -r -- "$(date '+%m-%d %H:%M:%S') $*" | tee -a "$L/run.log" }
  subject_of() { awk -F'\t' -v m="$1" '$1==m{print $2; exit}' "$TSV" }
  kind_of() { awk -F'\t' -v m="$1" '$1==m{gsub(/[ \r]+$/,"",$3); print $3; exit}' "$TSV" }
  scope_of() { subject_of "$1" | sed -n 's/^[a-z]*(\([^)]*\)).*/\1/p' }
  next_id() {
    local id
    awk -F'\t' 'NF>=3 && $1 !~ /^#/ {print $1}' "$TSV" | while read -r id; do
      grep -qxF -- "$id" "$L/done.txt" || { print -r -- "$id"; return 0 }
    done
  }
  requeue() { [[ $1 == *'#'* ]] || print -r -- "$1#2" >> "$L/review-queue.txt" }

  tmo() {  # tmo <seconds> <command ...>: the command's exit code, or 124 when it had to be killed
    local lim=$1 p t=0; shift
    "$@" &
    p=$!
    while kill -0 $p 2>/dev/null; do
      sleep 2; t=$((t+2))
      if (( t >= lim )); then
        pkill -TERM -P $p 2>/dev/null; kill -TERM $p 2>/dev/null; sleep 2; kill -KILL $p 2>/dev/null
        wait $p 2>/dev/null; return 124
      fi
    done
    wait $p
  }

  quota_guard() {  # waits when agy's five-hour quota is nearly used; 1 when the week's quota is gone
    local out five week reset now secs
    out=$(tmo 90 "$AGY" usage 2>/dev/null)
    five=$(print -r -- "$out" | grep 'Gemini' | grep -i 'five hour' | grep -oE '[0-9]+%' | head -1 | tr -d '%')
    week=$(print -r -- "$out" | grep 'Gemini' | grep -i 'weekly' | grep -oE '[0-9]+%' | head -1 | tr -d '%')
    reset=$(print -r -- "$out" | grep 'Gemini' | grep -i 'five hour' | grep -oE '20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z' | head -1)
    QUOTA="agy quota left: five hours ${five:-?}%, week ${week:-?}%"
    if [[ -n $week ]] && (( week <= 1 )); then say "STOP: the week's agy quota is used up"; return 1; fi
    if [[ -n $five ]] && (( five <= 3 )); then
      now=$(date +%s); secs=1800
      [[ -n $reset ]] && secs=$(( $(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$reset" +%s 2>/dev/null || print $((now+1800))) - now + 120 ))
      (( secs < 120 )) && secs=120
      (( secs > 18600 )) && secs=18600
      say "agy's five-hour quota is at ${five}%: waiting $((secs/60)) minutes for its reset"
      sleep $secs
    fi
    return 0
  }

  run_agy() {  # run_agy <folder> <log> <minutes> <model> <prompt>; 99 = no quota, 124 = killed
    local dir=$1 log=$2 lim=$(( $3 * 60 )) model=$4 prompt=$5 p t=0
    quota_guard || return 99
    ( cd "$dir" && exec "$AGY" -p "$prompt" --model "$model" --mode auto --sandbox --print-timeout 0 ) > "$log" 2>&1 &
    p=$!
    while kill -0 $p 2>/dev/null; do
      sleep $POLL; t=$((t+POLL))
      if (( t >= lim )); then
        pkill -TERM -P $p 2>/dev/null; kill -TERM $p 2>/dev/null; sleep 3; kill -KILL $p 2>/dev/null
        print "KILLED by the driver after $3 minutes" >> "$log"; wait $p 2>/dev/null; return 124
      fi
    done
    wait $p
  }

  gate() {  # gate <folder> <milestone> <kind> <tag>; the verdict is written to $L/<milestone>-<tag>-gate.txt
    local dir=$1 mm=$2 kind=$3 tag=$4 b t=1 a r=0 s=0 o snap sv="not needed" pre="$L/$2-$4"
    cd "$dir" || return 2
    tmo 1800 swift build --disable-sandbox -Xswiftc -warnings-as-errors > "$pre-build.log" 2>&1; b=$?
    if (( b == 0 )); then tmo 1500 swift test --disable-sandbox -Xswiftc -warnings-as-errors > "$pre-test.log" 2>&1; t=$?; else : > "$pre-test.log"; fi
    zsh docs/dev/accept.sh > "$pre-accept.log" 2>&1; a=$?
    if [[ $tag == try* ]]; then [[ -s "docs/dev/reports/$mm.md" ]] || r=1; fi
    if [[ $kind == ui ]] && (( b == 0 )); then
      snap="$REPO/reference/snap/current"; [[ $dir == $REPO ]] || snap="$L/snap-review"
      rm -rf "$snap"; mkdir -p "$snap"
      if [[ -f scripts/snapshot.sh ]]; then
        tmo 900 zsh scripts/snapshot.sh "$snap" > "$pre-snap.log" 2>&1 || s=1
        python3 docs/dev/check-snapshots.py docs/dev/snapshots.tsv "$snap" "$mm" >> "$pre-snap.log" 2>&1 || s=1
      else
        print "scripts/snapshot.sh does not exist" > "$pre-snap.log"; s=1
      fi
      sv=ok; (( s != 0 )) && sv=FAILED
    fi
    o=$(git status --porcelain | cut -c4- | grep -E '^"?(design/|CLAUDE\.md|\.gitignore|docs/[^d]|docs/d[^e])' | head -5)
    {
      print -r -- "build exit $b, test exit $t, accept exit $a, report $( (( r == 0 )) && print ok || print MISSING ), snapshots $sv"
      if [[ -n $o ]]; then print "FILES CHANGED THAT A MILESTONE MUST NOT TOUCH (undo these changes):"; print -r -- "$o"; fi
      if (( b != 0 )); then print -- "--- build: the first errors"; grep -E 'error:' "$pre-build.log" | head -40; print -- "--- build: the end of the log"; tail -30 "$pre-build.log"; fi
      if (( b == 0 && t != 0 )); then print -- "--- tests: the failures"; grep -E '✘|error:|[Ff]atal|recorded an issue' "$pre-test.log" | head -60; print -- "--- tests: the end of the log"; tail -30 "$pre-test.log"; fi
      if (( a != 0 )); then print -- "--- accept.sh"; cat "$pre-accept.log"; fi
      if (( s != 0 )); then print -- "--- snapshots"; tail -50 "$pre-snap.log"; fi
    } > "$pre-gate.txt" 2>/dev/null
    cd "$REPO"
    (( b == 0 && t == 0 && a == 0 && r == 0 && s == 0 )) && [[ -z $o ]]
  }

  do_milestone() {  # 0 = built and committed; anything else ends the run
    local mm=$1 kind try model arc lim=60 ok=0
    kind=$(kind_of "$mm"); [[ $kind == ui ]] && lim=100; [[ $kind == ib ]] && lim=80
    mkdir -p docs/dev/reports
    for try in 1 2 3 4; do
      model=$MODEL; (( try == 4 )) && model=$FALLBACK
      run_agy "$REPO" "$L/$mm-agy-$try.log" $lim "$model" "Read docs/dev/tasks/MILESTONE.md in this repository and do exactly what it says for milestone $mm."; arc=$?
      (( arc == 99 )) && return 4
      say "$mm try $try ($model) ended with $arc; $QUOTA"
      if gate "$REPO" "$mm" "$kind" "try$try"; then ok=1; break; fi
      say "$mm try $try FAILED the check: $(head -1 "$L/$mm-try$try-gate.txt")"
      if [[ -z "$(git status --porcelain)" ]]; then say "$mm: agy changed nothing; waiting $((IDLE/60)) minutes"; sleep $IDLE; fi
      cp "$L/$mm-try$try-gate.txt" "docs/dev/reports/$mm-gate.log"
    done
    if (( ok == 0 )); then
      git stash push -u -q -m "$mm failed four tries $(date '+%m-%d %H:%M')"
      say "STOP at $mm: four tries failed the check; the last attempt is in git stash"; return 5
    fi
    rm -f "docs/dev/reports/$mm-gate.log"
    git add -A . && git commit -q -m "$(subject_of "$mm")" || { say "STOP at $mm: the commit failed"; return 6 }
    say "$mm PASS on try $try: $(git log --oneline -1) | $(grep -E 'Test run with|Executed [0-9]+ tests' "$L/$mm-try$try-test.log" | tail -1)"
    print -r -- "$mm" >> "$L/done.txt"
    [[ -n $R ]] && print -r -- "$mm" >> "$L/review-queue.txt"
    return 0
  }

  review_lane() {  # runs beside the main loop: reviews each committed milestone in the worktree $R
    local n mm kind sha sc files msg fails=0
    while :; do
      [[ -f "$L/STOP" ]] && break
      n=$(grep -vxF -f "$L/review-seen.txt" "$L/review-queue.txt" | head -1)
      if [[ -z $n ]]; then [[ -f "$L/main-finished" ]] && break; sleep 20; continue; fi
      print -r -- "$n" >> "$L/review-seen.txt"
      mm=${n%%#*}; kind=$(kind_of "$mm")
      if ! { git -C "$R" checkout -q --detach main && git -C "$R" reset -q --hard main && git -C "$R" clean -fdq } >> "$L/review.log" 2>&1; then
        say "REVIEW LANE OFF: its worktree cannot be updated"; break
      fi
      run_agy "$R" "$L/$mm-review-agy.log" 45 "$MODEL" "Read docs/dev/tasks/REVIEW.md in this repository and do exactly what it says for milestone $mm."
      (( $? == 99 )) && break
      if [[ ! -s "$R/docs/dev/reviews/$mm.md" ]]; then
        fails=$((fails+1)); say "review $n: no review was written"
        print -r -- "$n" >> "$L/review-finished.txt"
        (( fails >= 3 )) && { say "REVIEW LANE OFF: three reviews in a row wrote nothing"; break }
        continue
      fi
      fails=0
      if ! gate "$R" "$mm" "$kind" review; then
        cp "$L/$mm-review-gate.txt" "$R/docs/dev/reviews/$mm-gate.log"
        run_agy "$R" "$L/$mm-review-agy2.log" 30 "$MODEL" "Read docs/dev/tasks/REVIEW.md in this repository. Your review of milestone $mm failed the coordinator's check: read docs/dev/reviews/$mm-gate.log, repair what you broke and finish as the task says."
        rm -f "$R/docs/dev/reviews/$mm-gate.log"
        if ! gate "$R" "$mm" "$kind" review2; then
          say "review $n: discarded, the check fails after it"
          git -C "$R" reset -q --hard; git -C "$R" clean -fdq
          print -r -- "$n" >> "$L/review-finished.txt"; continue
        fi
      fi
      cd "$R"; git add -A .
      if git diff --cached --quiet; then
        say "review $n: nothing changed"
      else
        files=$(git diff --cached --name-only); sc=$(scope_of "$mm"); [[ -n $sc ]] && sc="($sc)"
        if print -r -- "$files" | grep -qvE '^(docs/|Tests/)'; then msg="fix$sc: address review findings for $mm"
        elif print -r -- "$files" | grep -q '^Tests/'; then msg="test$sc: add tests from the review of $mm"
        else msg="docs(dev): add the review of $mm"; fi
        git commit -q -m "$msg"; sha=$(git rev-parse HEAD)
        print -r -- "$n $sha" >> "$L/review-ready.txt"; say "review $n: ready ($msg)"
      fi
      cd "$REPO"
      print -r -- "$n" >> "$L/review-finished.txt"
    done
  }

  integrate_reviews() {  # at a safe point (clean tree): take the finished reviews into main, one commit each
    local n sha mm kind
    grep -vxF -f "$L/review-in.txt" "$L/review-ready.txt" > "$L/review-todo.txt"
    while read -r n sha; do
      [[ -n $sha ]] || continue
      print -r -- "$n $sha" >> "$L/review-in.txt"
      mm=${n%%#*}; kind=$(kind_of "$mm")
      if git cherry-pick "$sha" >> "$L/review.log" 2>&1; then
        if gate "$REPO" "$mm" "$kind" merge; then
          say "review $n: merged, $(git log --oneline -1)"
        else
          git reset -q --hard HEAD~1
          say "review $n: dropped, the check fails with it ($(head -1 "$L/$mm-merge-gate.txt"))"; requeue "$n"
        fi
      else
        git cherry-pick --abort >> "$L/review.log" 2>&1
        say "review $n: dropped, it no longer applies"; requeue "$n"
      fi
    done < "$L/review-todo.txt"
  }

  do_audit() {  # an audit writes documents only and may add milestones
    local n=$1 lines
    lines=$(wc -l < "$TSV" | tr -d ' ')
    run_agy "$REPO" "$L/audit-$n-agy.log" 70 "$MODEL" "Read docs/dev/tasks/AUDIT.md in this repository and do exactly what it says for round $n."
    (( $? == 99 )) && return 4
    if [[ -n "$(git status --porcelain | cut -c4- | grep -vE '^"?docs/dev/')" ]]; then
      git stash push -u -q -m "audit $n changed files outside docs/dev $(date '+%m-%d %H:%M')"
      say "audit $n: it changed files outside docs/dev; all of it is in git stash"; return 0
    fi
    git add -A .
    git diff --cached --quiet || git commit -q -m "docs(dev): add completeness audit $n"
    say "audit $n: $(( $(wc -l < "$TSV" | tr -d ' ') - lines )) milestone(s) added; $QUOTA"
    return 0
  }

  while pgrep -f "${KEEL_WAIT_FOR:-docs/dev/run-batch.sh}" > /dev/null 2>&1; do sleep 20; done
  if [[ -n "$(git status --porcelain)" ]]; then
    git stash push -u -q -m "found at the start of run.sh $(date '+%m-%d %H:%M')"
    say "the working tree was not clean at the start: put into git stash"
  fi
  if [[ -n $R ]]; then
    git worktree prune
    if [[ ! -e "$R/.git" ]]; then
      mkdir -p "${R:h}"
      git worktree add -q --detach "$R" main >> "$L/review.log" 2>&1 || { say "no review worktree: reviews are off"; R="" }
    fi
    if [[ -n $R ]]; then ln -sfn "$REPO/reference" "$R/reference"; review_lane & lane=$!; fi
  fi
  audits=$(cat "$L/audits.txt" 2>/dev/null); audits=${audits:-0}
  say "run starts at $(git log --oneline -1)"
  while :; do
    if [[ -f "$L/STOP" ]]; then say "STOP file found"; rc=1; break; fi
    if [[ -f "$L/pre-hook.sh" ]]; then
      hook="$L/hook-$(date '+%m%d-%H%M%S').sh"; mv "$L/pre-hook.sh" "$hook"; say "running the hook"
      zsh "$hook" >> "$L/run.log" 2>&1 || say "the hook failed"
    fi
    if [[ -n "$(git status --porcelain)" ]]; then say "STOP: the working tree is not clean at a safe point"; rc=3; break; fi
    if [[ ! -f "$TSV" ]]; then say "STOP: docs/dev/milestones.tsv is missing"; rc=7; break; fi
    integrate_reviews
    m=$(next_id)
    if [[ -z $m || "$(kind_of "$m")" == ib ]] && (( audits < 3 )) && [[ ! -f "$L/audit-dry" ]]; then
      audits=$((audits+1)); print -r -- $audits > "$L/audits.txt"
      before=$(wc -l < "$TSV" | tr -d ' ')
      do_audit $audits; rc=$?
      (( rc != 0 )) && break
      [[ "$(wc -l < "$TSV" | tr -d ' ')" == "$before" ]] && : > "$L/audit-dry"
      continue
    fi
    [[ -z $m ]] && break
    do_milestone "$m"; rc=$?
    (( rc != 0 )) && break
  done

  if (( rc == 0 )); then
    : > "$L/main-finished"
    if [[ -n $lane ]]; then
      while kill -0 $lane 2>/dev/null && (( waited < 7200 )); do
        sleep 30; waited=$((waited+30))
        [[ -z "$(git status --porcelain)" ]] && integrate_reviews
      done
      if kill -0 $lane 2>/dev/null; then pkill -TERM -P $lane 2>/dev/null; kill -TERM $lane 2>/dev/null; fi
      [[ -z "$(git status --porcelain)" ]] && integrate_reviews
    fi
    if [[ -f scripts/make-app.sh ]]; then tmo 1200 zsh scripts/make-app.sh > "$L/make-app.log" 2>&1; say "scripts/make-app.sh ended with $?"; fi
    say "ALL DONE"
  else
    if [[ -n $lane ]]; then pkill -TERM -P $lane 2>/dev/null; kill -TERM $lane 2>/dev/null; fi
    say "ENDED EARLY with code $rc"
  fi
  say "$(git log --oneline | wc -l | tr -d ' ') commits; the last is $(git log --oneline -1); next milestone: $(next_id)"
  return $rc
}
main "$@"
