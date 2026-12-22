#!/bin/zsh
# The coordinator's unattended driver; docs/dev/README.md says what it does.
# usage: KEEL_DEV_LOGS=<folder outside the repository> KEEL_WORK_DIR=<folder whose last part is keel-copies> [KEEL_SLOTS=4] zsh docs/dev/run.sh [status|lane|take <step>|extra <n>]
#   without an argument: builds the steps of docs/dev/milestones.tsv, several at the same time, each session in its own full copy of
#     the repository; docs/dev/needs.tsv gives the order and what each step waits for; a finished step goes into main as one commit,
#     one after the other, checked again together with what others have built meanwhile
#   status: says what is going on
#   lane: the review lane, a further session that reviews each committed step in a copy of its own; started when KEEL_REVIEW_MODEL is set
# In the log folder: STOP ends the run when the sessions at work have finished, STOP-NOW at once (the unfinished work stays in the copies
#   and the next start goes on from it), pre-hook.sh is run once in the main checkout as soon as nobody is writing there.
# When agy's quota has no room for one more session, the session is offered to Claude (the owner, 2026-12-22): the file
#   relay/<step>.ask names the folder and the task; `run.sh take <step>` accepts it, the Claude session writes relay/<step>.done at its
#   end, and the driver checks the result like any other. An offer nobody has taken goes back to agy as soon as it has quota again.
SELF="$0"
MODE="${1:-main}"
zmodload zsh/system
main() {
  local s id rc=0 now asked=0 audits before running told="" p stopping=0 k
  REPO="${KEEL_REPO:-$(cd "$(dirname "$SELF")/../.." && pwd)}"
  L="${KEEL_DEV_LOGS:?set KEEL_DEV_LOGS to a folder outside the repository}"
  K="${KEEL_WORK_DIR:?set KEEL_WORK_DIR to the folder of the working copies}"
  R="${KEEL_REVIEW_DIR:-}"
  AGY="${KEEL_AGY:-agy}"
  MODEL="${KEEL_MODEL:-gemini-4-carbon-high}"
  RMODEL="${KEEL_REVIEW_MODEL:-}"
  FALLBACK="${KEEL_FALLBACK_MODEL:-claude-opus-5-5-high}"
  POLL="${KEEL_POLL:-10}"
  SLOTS="${KEEL_SLOTS:-4}"
  SHARE="${KEEL_SHARE:-10}"      # about how much of the five-hour quota one session uses in an hour, in percent
  JOBS="${KEEL_JOBS:-4}"
  AUDITS="${KEEL_AUDITS:-1}"
  TICK="${KEEL_TICK:-15}"
  RELAY="${KEEL_RELAY:-3}"      # at most so many sessions are offered to Claude at the same time
  BY=""
  TSV="$REPO/docs/dev/milestones.tsv"
  NEEDS="$REPO/docs/dev/needs.tsv"
  FIVE=""; WEEK=""; RESET=0
  [[ $K == /* && ${K:t} == keel-copies ]] || { print "KEEL_WORK_DIR must be an absolute path that ends in keel-copies"; return 2 }
  mkdir -p "$L/snap" "$L/relay" "$L/agy.d" "$K" || return 2
  cd "$REPO" || return 2
  for k in done failed claims review-queue review-finished review-ready review-in review-seen; do touch "$L/$k.txt"; done
  for k in main turn heavy agy claims; do touch "$L/$k.lock"; done

  say() { print -r -- "$(date '+%m-%d %H:%M:%S') $*" | tee -a "$L/run.log" }
  subject_of() { awk -F'\t' -v m="$1" '$1==m{print $2; exit}' "$TSV" }
  kind_of() { awk -F'\t' -v m="$1" '$1==m{gsub(/[ \r]+$/,"",$3); print $3; exit}' "$TSV" }
  scope_of() { subject_of "$1" | sed -n 's/^[a-z]*(\([^)]*\)).*/\1/p' }
  is_done() { grep -qxF -- "$1" "$L/done.txt" }
  is_claimed() { grep -qxF -- "$1" "$L/claims.txt" }  # a place added with "extra" has it
  is_failed() { grep -qxF -- "$1" "$L/failed.txt" && ! is_claimed "$1" }
  given_up() { sort -u "$L/failed.txt" | while read -r n; do [[ -z $n ]] || is_claimed $n || print -r -- $n; done }
  all_ids() { awk -F'\t' 'NF>=3 && $1 !~ /^#/ {print $1}' "$TSV" }
  slot_id() { cat "$L/slot-$1.id" 2>/dev/null }
  slot_state() { cat "$L/slot-$1.state" 2>/dev/null }
  busy() { local i; for i in {1..$SLOTS}; do [[ "$(slot_id $i)" == "$1" ]] && return 0; done; return 1 }
  needs_of() {  # what a step waits for: its line in needs.tsv; without a line everything before it in milestones.tsv
    local id=$1 n
    if [[ "$(kind_of $id)" == ib ]]; then awk -F'\t' 'NF>=3 && $1 !~ /^#/ && $3 !~ /^ib/ {print $1}' "$TSV" | while read -r n; do is_failed $n || print -r -- $n; done; fi
    if awk -F'\t' -v m="$id" '$1==m{f=1} END{exit !f}' "$NEEDS" 2>/dev/null; then
      awk -F'\t' -v m="$id" '$1==m{gsub(/[, \r]+/,"\n",$2); print $2; exit}' "$NEEDS"
    else
      all_ids | while read -r n; do [[ $n == $id ]] && break; print -r -- $n; done
    fi
  }
  ready() {  # the first step that may start now, in the order of needs.tsv, then of milestones.tsv
    local id n ok; local -a order
    order=($(awk -F'\t' '$1 !~ /^#/ && $1 != "" {print $1}' "$NEEDS" 2>/dev/null) $(all_ids))
    for id in ${(u)order}; do
      [[ -n "$(kind_of $id)" ]] || continue
      is_done $id && continue; is_failed $id && continue; is_claimed $id && continue; busy $id && continue
      ok=1; for n in $(needs_of $id); do is_done $n || { ok=0; break }; done
      (( ok )) && { print -r -- $id; return 0 }
    done
    return 1
  }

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

  agy_room() {  # is there quota for one more agy session until the five-hour quota resets (or for 75 minutes)?
    local f n=0 left
    quota; (( WEEK > 1 && FIVE > 3 )) || return 1
    for f in "$L"/agy.d/*(N); do kill -0 ${f:t} 2>/dev/null && n=$((n+1)) || rm -f "$f"; done
    left=$(( RESET - $(date +%s) )); (( left > 4500 || left < 0 )) && left=4500
    (( FIVE * 3600 >= (n + 1) * SHARE * left ))
  }
  take_agy() { ( zsystem flock "$L/agy.lock"; agy_room || exit 1; : > "$L/agy.d/$1" ) }  # keeps a share of the quota for the process $1
  no_offer() { local -a f; f=("$L/relay/$1".*(N)); (( ${#f} )) && rm -f $f; return 0 }
  relay_open() { local -a f; f=("$L"/relay/*.(ask|taken)(N)); print ${#f} }

  ask_quota() {  # asks agy what is left and writes it to quota.txt for everybody: five-hour percent, week percent, reset time
    local out five week reset at
    out=$(tmo 90 "$AGY" usage 2>/dev/null | grep Gemini)
    five=$(print -r -- "$out" | grep -i 'five hour' | grep -oE '[0-9]+%' | head -1 | tr -d '%')
    week=$(print -r -- "$out" | grep -i 'weekly' | grep -oE '[0-9]+%' | head -1 | tr -d '%')
    reset=$(print -r -- "$out" | grep -i 'five hour' | grep -oE '20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z' | head -1)
    [[ -n $five && -n $week ]] || return 1
    at=$(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$reset" +%s 2>/dev/null)
    print -r -- "$five $week ${at:-0}" > "$L/quota.$sysparams[pid]" && mv "$L/quota.$sysparams[pid]" "$L/quota.txt"
  }
  quota() { read -r FIVE WEEK RESET < "$L/quota.txt" 2>/dev/null; FIVE=${FIVE:-100}; WEEK=${WEEK:-100}; RESET=${RESET:-0} }
  quota_text() { quota; print -r -- "agy quota left: five hours $FIVE%, week $WEEK%" }

  run_agy() {  # run_agy <folder> <log> <minutes> <model> <who> <prompt>: one session, by agy or, when it has no quota, by Claude
               # 99 = STOP-NOW, 98 = cut off by agy's quota, 124 = killed after its time; BY says who did it
    local dir=$1 log=$2 lim=$(( $3 * 60 )) model=$4 who="${5//[^A-Za-z0-9]/-}" prompt=$6 p t=0 rc offered=0 me=$sysparams[pid] ask
    ask="$L/relay/$who"
    while :; do
      [[ -f "$L/STOP-NOW" ]] && return 99
      kill -0 $$ 2>/dev/null || exit 99  # the run itself is gone
      if [[ -f "$ask.taken" ]]; then
        if [[ -f "$ask.done" ]]; then BY="Claude"; cp "$ask.done" "$log"; no_offer "$who"; return 0; fi
        if (( $(date +%s) - $(stat -f %m "$ask.taken") > 10800 )); then say "$who: nothing from the Claude session for three hours"; no_offer "$who"; offered=0; fi
        sleep $POLL; continue
      fi
      if take_agy $me; then
        (( offered )) && ! mv "$ask.ask" "$ask.back" 2>/dev/null && { rm -f "$L/agy.d/$me"; sleep 1; continue }  # taken in this very moment
        no_offer "$who"; break
      fi
      if (( offered == 0 )); then
        print -l -r -- "$dir" "$prompt" > "$ask.new" && mv "$ask.new" "$ask.ask"; offered=1
        say "$who: agy has no room for one more session ($(quota_text)): offered to Claude"
      fi
      sleep $POLL
    done
    BY=$model
    ( cd "$dir" && exec nice -n 5 "$AGY" -p "$prompt" --model "$model" --mode auto --sandbox --print-timeout 0 ) > "$log" 2>&1 &
    p=$!
    while kill -0 $p 2>/dev/null; do
      sleep $POLL; quota; (( FIVE > 1 )) && t=$((t+POLL))
      if [[ -f "$L/STOP-NOW" ]] || (( t >= lim )) || ! kill -0 $$ 2>/dev/null; then
        pkill -TERM -P $p 2>/dev/null; kill -TERM $p 2>/dev/null; sleep 3; kill -KILL $p 2>/dev/null; wait $p 2>/dev/null
        rm -f "$L/agy.d/$me"
        kill -0 $$ 2>/dev/null || exit 99
        [[ -f "$L/STOP-NOW" ]] && return 99
        print "KILLED by the driver after $3 minutes" >> "$log"; return 124
      fi
    done
    wait $p; rc=$?; rm -f "$L/agy.d/$me"
    if (( rc != 0 )) || tail -c 3000 "$log" | grep -qiE 'quota|rate.?limit|resource.?exhausted|too many requests|limit reached'; then
      ask_quota; quota; (( FIVE <= 2 || WEEK <= 1 )) && return 98
    fi
    return $rc
  }

  leftovers() {  # ends what an ended session left behind in <folder>: a stuck test keeps SwiftPM's lock and every later build waits for it
    local p k d
    for p in $(pgrep -x swift-test) $(pgrep -x swift-build); do
      d=$(lsof -a -p $p -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)
      [[ $d == $1 || $d == $1/* ]] || continue
      k=($(pgrep -P $p)); kill $k $p 2>/dev/null; sleep 2; kill -KILL $k $p 2>/dev/null
      say "ended a test or build that a session left behind in ${1:t}"
    done
    return 0
  }

  gate() { ( zsystem flock "$L/heavy.lock"; gate_body "$@" ) }  # one check at a time: the sessions build as well
  gate_body() {  # <folder> <step> <kind> <tag> [<commit it is built on>]; the verdict is written to $L/<step>-<tag>-gate.txt
    local dir=$1 mm=$2 kind=$3 tag=$4 base=${5:-} b t=1 a r=0 s=0 o snap sv="not needed" pre="$L/$2-$4"
    cd "$dir" || return 2
    leftovers "$dir"
    tmo 1800 nice -n 5 swift build --disable-sandbox --jobs $JOBS -Xswiftc -warnings-as-errors > "$pre-build.log" 2>&1; b=$?
    if (( b == 0 )); then tmo 1500 nice -n 5 swift test --disable-sandbox --jobs $JOBS -Xswiftc -warnings-as-errors > "$pre-test.log" 2>&1; t=$?; else : > "$pre-test.log"; fi
    zsh docs/dev/accept.sh > "$pre-accept.log" 2>&1; a=$?
    if [[ $tag == try* || $tag == merge* ]]; then [[ -s "docs/dev/reports/$mm.md" ]] || r=1; fi
    if [[ $kind == ui ]] && (( b == 0 )); then
      snap="$L/snap/$mm"; rm -rf "$snap"; mkdir -p "$snap"
      if [[ -f scripts/snapshot.sh ]]; then
        tmo 900 zsh scripts/snapshot.sh "$snap" > "$pre-snap.log" 2>&1 || s=1
        python3 docs/dev/check-snapshots.py docs/dev/snapshots.tsv "$snap" "$mm" >> "$pre-snap.log" 2>&1 || s=1
      else
        print "scripts/snapshot.sh does not exist" > "$pre-snap.log"; s=1
      fi
      sv=ok; (( s != 0 )) && sv=FAILED
    fi
    o=$( { git status --porcelain | cut -c4-; [[ -n $base ]] && git diff --name-only "$base" HEAD } | grep -E '^"?(design/|CLAUDE\.md|\.gitignore|docs/[^d]|docs/d[^e])' | sort -u | head -5)
    {
      print -r -- "build exit $b, test exit $t, accept exit $a, report $( (( r == 0 )) && print ok || print MISSING ), snapshots $sv"
      if [[ -n $o ]]; then print "FILES CHANGED THAT A MILESTONE MUST NOT TOUCH (undo these changes):"; print -r -- "$o"; fi
      if (( b != 0 )); then print -- "--- build: the first errors"; grep -E 'error:' "$pre-build.log" | head -40; print -- "--- build: the end of the log"; tail -30 "$pre-build.log"; fi
      if (( b == 0 && t != 0 )); then print -- "--- tests: the failures"; grep -E '✘|error:|[Ff]atal|recorded an issue' "$pre-test.log" | head -60; print -- "--- tests: the end of the log"; tail -30 "$pre-test.log"; fi
      if (( a != 0 )); then print -- "--- accept.sh"; cat "$pre-accept.log"; fi
      if (( s != 0 )); then print -- "--- snapshots"; tail -50 "$pre-snap.log"; fi
    } > "$pre-gate.txt" 2>/dev/null
    (( b == 0 && t == 0 && a == 0 && r == 0 && s == 0 )) && [[ -z $o ]]
  }

  copy_ready() {  # a full copy with its own .git and its own reference folder: in unattended mode agy ends a session whose tool follows a link out of its folder, and a git worktree and a linked folder are such links
    local d=$1 k v
    if [[ ! -d "$d/.git" ]]; then
      rm -rf "$d"; mkdir -p "${d:h}"
      git clone -q --no-hardlinks "$REPO" "$d" >> "$L/copies.log" 2>&1 || return 1
    fi
    for k in user.name user.email; do v=$(git -C "$REPO" config "$k"); [[ -n $v ]] && git -C "$d" config "$k" "$v"; done
    print -l '*.strings merge=union' 'docs/dev/snapshots.tsv merge=union' > "$d/.git/info/attributes"
    [[ -d "$REPO/reference" ]] && mkdir -p "$d/reference" && rsync -a --delete --exclude snap "$REPO/reference/" "$d/reference/" >> "$L/copies.log" 2>&1
    return 0
  }
  fresh() {  # the copy is at the newest main and nothing of an earlier step is left in it (.build stays)
    git -C "$1" cherry-pick --abort > /dev/null 2>&1
    { git -C "$1" reset -q --hard && git -C "$1" clean -fdq && git -C "$1" fetch -q "$REPO" main && git -C "$1" checkout -q --detach FETCH_HEAD && git -C "$1" update-ref refs/keel/base HEAD } >> "$L/copies.log" 2>&1
  }

  work() {  # work <step> <slot>: 0 = it is in main, 4 = STOP-NOW, anything else = given up
    local mm=$1 s=$2 d="$K/w$2" kind lim=90 try=1 model arc ok=0 g cuts=0 state
    kind=$(kind_of "$mm"); [[ $kind == ui ]] && lim=120; [[ $kind == ib ]] && lim=100
    g="$d/docs/dev/reports/$mm-gate.log"; state=$(slot_state $s)
    copy_ready "$d" || { say "$mm: its copy cannot be made"; return 6 }
    if [[ "$(slot_id $s)" == "$mm" && $state == built* ]]; then
      git -C "$d" cherry-pick --abort > /dev/null 2>&1
      { git -C "$d" reset -q --hard && git -C "$d" clean -fdq && git -C "$d" checkout -q --detach "${state#built }" } >> "$L/copies.log" 2>&1 || return 6
      say "$mm was built before the interruption: it goes into main now"
      integrate "$mm" $s "$d" "$kind"; return $?
    elif [[ "$(slot_id $s)" == "$mm" && $state == try* ]]; then
      try=${state#try }; mkdir -p "${g:h}"
      say "$mm was interrupted: a new session goes on from its unfinished work (try $try)"
      print -r -- "NOTE: the last session of this milestone was interrupted before it finished; no check has run since. The working tree holds its unfinished work: look at what is there, keep what is right and finish the milestone." >> "$g"
    else
      fresh "$d" || { say "$mm: its copy cannot be updated"; return 6 }
      say "$mm starts in w$s: $(subject_of "$mm")"
    fi
    while (( try <= 4 )); do
      print -r -- "try $try" > "$L/slot-$s.state"
      model=$MODEL; (( try == 4 )) && model=$FALLBACK
      run_agy "$d" "$L/$mm-agy-$try.log" $lim "$model" "$mm" "Read docs/dev/tasks/MILESTONE.md in this repository and do exactly what it says for milestone $mm."; arc=$?
      (( arc == 99 )) && return 4
      if (( arc == 98 )); then
        cuts=$((cuts+1)); (( cuts > 5 )) && return 5
        say "$mm: the quota ended in the middle of the session"
        mkdir -p "${g:h}"; print -r -- "NOTE: the last session of this milestone was cut off before it finished. The working tree holds its unfinished work: look at what is there, keep what is right and finish the milestone." >> "$g"
        continue
      fi
      say "$mm try $try ($BY) ended with $arc; $(quota_text)"
      if gate "$d" "$mm" "$kind" "try$try"; then ok=1; break; fi
      say "$mm try $try FAILED the check: $(head -1 "$L/$mm-try$try-gate.txt")"
      mkdir -p "${g:h}"; cp "$L/$mm-try$try-gate.txt" "$g"
      grep -q 'auto-denied' "$L/$mm-agy-$try.log" 2>/dev/null && print "NOTE: your last session was ended at once because one of your tools asked for a path outside this folder. Stay inside this folder." >> "$g"
      try=$((try+1))
    done
    (( ok )) || { say "$mm GIVES UP: four tries failed the check; the last attempt stays in ${d:t} until another step needs the place"; git -C "$d" stash push -u -q -m "$mm failed four tries"; return 5 }
    rm -f "$g"; git -C "$d" reset -q --soft refs/keel/base  # one commit, whatever a session may have committed itself
    git -C "$d" add -A . && git -C "$d" commit -q -m "$(subject_of "$mm")" || { say "$mm: the commit failed"; return 6 }
    print -r -- "built $(git -C "$d" rev-parse HEAD)" > "$L/slot-$s.state"
    say "$mm passes the check in its copy on try $try: $(grep -E 'Test run with|Executed [0-9]+ tests' "$L/$mm-try$try-test.log" | tail -1)"
    integrate "$mm" $s "$d" "$kind"
  }

  integrate() {  # brings the commit at HEAD of the copy into main, on top of what others have built meanwhile
    local mm=$1 s=$2 d=$3 kind=$4 mine base round files left rc turn fix g="$3/docs/dev/reports/$1-gate.log" arc
    mine=$(git -C "$d" rev-parse HEAD)
    zsystem flock -f turn "$L/turn.lock"      # one at a time; released when this function gives it back or the process ends
    for round in {1..12}; do
      git -C "$d" fetch -q "$REPO" main >> "$L/copies.log" 2>&1; base=$(git -C "$d" rev-parse FETCH_HEAD)
      if git -C "$d" merge-base --is-ancestor "$base" HEAD; then
        ( zsystem flock "$L/main.lock"; cd "$REPO" || exit 9
          [[ "$(git rev-parse main)" == "$base" ]] || exit 3
          [[ -z "$(git status --porcelain)" ]] || exit 7
          git -c gc.auto=0 fetch -q "$d" HEAD >> "$L/copies.log" 2>&1 && git merge -q --ff-only FETCH_HEAD >> "$L/copies.log" 2>&1 || exit 8
          print -r -- "$mm" >> "$L/done.txt" ); rc=$?
        case $rc in
          0) rm -f "$L/slot-$s.id" "$L/slot-$s.state"
             [[ $kind == ui ]] && mkdir -p "$REPO/reference/snap/current" && rsync -a "$L/snap/$mm/" "$REPO/reference/snap/current/" >> "$L/copies.log" 2>&1
             [[ -n $RMODEL ]] && print -r -- "$mm" >> "$L/review-queue.txt"
             say "$mm PASS: $(git -C "$REPO" log --oneline -1); $(sort -u "$L/done.txt" | grep -c .) of $(all_ids | grep -c .) steps are in main"
             zsystem flock -u $turn; return 0 ;;
          3) continue ;;
          7) say "$mm waits: the main checkout is not clean"; sleep 60; continue ;;
          *) say "$mm: main could not take the commit (code $rc)"; zsystem flock -u $turn; return 6 ;;
        esac
      fi
      git -C "$d" checkout -q --detach "$base" >> "$L/copies.log" 2>&1
      if ! git -C "$d" cherry-pick "$mine" >> "$L/copies.log" 2>&1; then
        files=$(git -C "$d" diff --name-only --diff-filter=U)
        [[ -n $files ]] || { say "$mm: its commit cannot be put on top of main"; zsystem flock -u $turn; return 6 }
        say "$mm meets other work in: $(print -r -- $files | tr '\n' ' ')"
        for fix in 1 2; do
          { print "CONFLICT: the milestone was finished on an older state of main. These files hold conflict markers; the part above ======= is what main has now, the part below is this milestone:"; print -r -- "$files" } > "$g"
          run_agy "$d" "$L/$mm-merge-$round-$fix.log" 40 "$MODEL" "$mm" "Read docs/dev/tasks/MERGE.md in this repository and do exactly what it says for milestone $mm."; arc=$?
          (( arc == 99 )) && { zsystem flock -u $turn; return 4 }
          rm -f "$g"
          left=$(cd "$d" && print -r -- "$files" | while read -r k; do [[ -f $k ]] && grep -lE '^(<<<<<<<|>>>>>>>)( |$)' -- "$k"; done)
          [[ -z $left ]] && break
        done
        [[ -n $left ]] && { say "$mm GIVES UP: conflicts are left in $(print -r -- $left | tr '\n' ' ')"; git -C "$d" cherry-pick --abort > /dev/null 2>&1; zsystem flock -u $turn; return 5 }
        git -C "$d" add -A . && git -C "$d" -c core.editor=true cherry-pick --continue >> "$L/copies.log" 2>&1 || { say "$mm: the merged commit failed"; zsystem flock -u $turn; return 6 }
      fi
      for fix in 1 2 3 4; do
        gate "$d" "$mm" "$kind" "merge$round-$fix" "$base" && break
        say "$mm fails the check together with main: $(head -1 "$L/$mm-merge$round-$fix-gate.txt")"
        (( fix == 4 )) && { say "$mm GIVES UP: it does not work together with main"; zsystem flock -u $turn; return 5 }
        { print "FAILED TOGETHER: the milestone passed alone; on top of what main has now the check says:"; cat "$L/$mm-merge$round-$fix-gate.txt" } > "$g"
        run_agy "$d" "$L/$mm-together-$round-$fix.log" 40 "$MODEL" "$mm" "Read docs/dev/tasks/MERGE.md in this repository and do exactly what it says for milestone $mm."; arc=$?
        (( arc == 99 )) && { zsystem flock -u $turn; return 4 }
        rm -f "$g"; git -C "$d" add -A . && git -C "$d" commit -q --amend --no-edit >> "$L/copies.log" 2>&1
      done
      mine=$(git -C "$d" rev-parse HEAD); print -r -- "built $mine" > "$L/slot-$s.state"
    done
    say "$mm GIVES UP: main moved twelve times while it was being checked"; zsystem flock -u $turn; return 5
  }

  alive() { [[ -f "$L/$1.pid" ]] && kill -0 "$(cat "$L/$1.pid" 2>/dev/null)" 2>/dev/null }

  review_lane() {  # reviews each committed step in the copy $R with the model $RMODEL; ends when the main run has ended and nothing is queued
    local n mm kind sha sc files msg ref fails=0
    [[ -n $R && $R == /* && ${R:t} == *review* && $R != $REPO ]] || { say "REVIEW LANE OFF: KEEL_REVIEW_DIR must be an absolute path whose last part contains the word review"; return 2 }
    alive lane && { say "review lane: one is running already"; return 0 }
    print -r -- $$ > "$L/lane.pid"; rm -f "$L/STOP-LANE"
    cp "$L/review-finished.txt" "$L/review-seen.txt"
    say "review lane starts ($RMODEL)"
    while :; do
      [[ -f "$L/STOP" || -f "$L/STOP-NOW" || -f "$L/STOP-LANE" ]] && break
      n=$(grep -vxF -f "$L/review-seen.txt" "$L/review-queue.txt" | head -1)
      if [[ -z $n ]]; then
        [[ -f "$L/main-finished" ]] && break
        alive main || break
        sleep 20; continue
      fi
      print -r -- "$n" >> "$L/review-seen.txt"
      mm=${n%%#*}; kind=$(kind_of "$mm")
      copy_ready "$R" && fresh "$R" || { say "REVIEW LANE OFF: its copy cannot be updated"; break }
      run_agy "$R" "$L/$mm-review-agy.log" 60 "$RMODEL" "review $n" "Read docs/dev/tasks/REVIEW.md in this repository and do exactly what it says for milestone $mm."
      (( $? == 99 )) && break
      if [[ ! -s "$R/docs/dev/reviews/$mm.md" ]]; then
        fails=$((fails+1)); say "review $n: no review was written ($(head -c 150 "$L/$mm-review-agy.log" | tr '\n' ' '))"
        print -r -- "$n" >> "$L/review-finished.txt"
        (( fails >= 3 )) && { say "REVIEW LANE OFF: three reviews in a row wrote nothing"; break }
        continue
      fi
      fails=0
      if ! gate "$R" "$mm" "$kind" review; then
        cp "$L/$mm-review-gate.txt" "$R/docs/dev/reviews/$mm-gate.log"
        run_agy "$R" "$L/$mm-review-agy2.log" 30 "$RMODEL" "review $n" "Read docs/dev/tasks/REVIEW.md in this repository. Your review of milestone $mm failed the coordinator's check: read docs/dev/reviews/$mm-gate.log, repair what you broke and finish as the task says."
        rm -f "$R/docs/dev/reviews/$mm-gate.log"
        if ! gate "$R" "$mm" "$kind" review2; then
          say "review $n: discarded, the check fails after it"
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
        git commit -q -m "$msg"; sha=$(git rev-parse HEAD); ref="refs/keel-review/${n//\#/-}"
        git update-ref "$ref" "$sha"
        print -r -- "$n $sha" >> "$L/review-ready.txt"; say "review $n: ready ($msg)"
      fi
      cd "$REPO"
      print -r -- "$n" >> "$L/review-finished.txt"
    done
    rm -f "$L/lane.pid"
    say "review lane ends"
  }

  take_reviews() {  # takes finished reviews into main, one commit each, when no step is on its way into main
    local n sha mm kind
    [[ -n $R ]] || return 0
    grep -vxF -f "$L/review-in.txt" "$L/review-ready.txt" > "$L/review-todo.txt" || return 0
    ( zsystem flock -t 1 "$L/turn.lock" || exit 0
      zsystem flock "$L/main.lock"; cd "$REPO" || exit 0
      [[ -z "$(git status --porcelain)" ]] || exit 0
      while read -r n sha; do
        [[ -n $sha ]] || continue
        print -r -- "$n $sha" >> "$L/review-in.txt"
        mm=${n%%#*}; kind=$(kind_of "$mm")
        git cat-file -e "$sha^{commit}" 2>/dev/null || git -c gc.auto=0 -c maintenance.auto=false fetch -q "$R" "refs/keel-review/${n//\#/-}" >> "$L/review.log" 2>&1
        if git cherry-pick "$sha" >> "$L/review.log" 2>&1; then
          if [[ -z "$(git diff --name-only HEAD~1 HEAD | grep -vE '^docs/dev/reviews/')" ]] || gate "$REPO" "$mm" "$kind" review-in; then
            say "review $n: merged, $(git log --oneline -1)"
          else
            git reset -q --hard HEAD~1
            say "review $n: DROPPED, the check fails with it ($(head -1 "$L/$mm-review-in-gate.txt")); its commit is $sha in ${R:t}"
          fi
        else
          git cherry-pick --abort >> "$L/review.log" 2>&1
          say "review $n: DROPPED, it no longer applies; its commit is $sha in ${R:t}"
        fi
      done < "$L/review-todo.txt" )
  }

  do_audit() {  # an audit writes documents only and may add steps; nobody else is at work then
    local n=$1 lines arc
    lines=$(wc -l < "$TSV" | tr -d ' ')
    run_agy "$REPO" "$L/audit-$n-agy.log" 70 "$MODEL" "audit $n" "Read docs/dev/tasks/AUDIT.md in this repository and do exactly what it says for round $n."; arc=$?
    (( arc == 99 )) && return 4
    if [[ -n "$(git status --porcelain | cut -c4- | grep -vE '^"?docs/dev/')" ]]; then
      git stash push -u -q -m "audit $n changed files outside docs/dev $(date '+%m-%d %H:%M')"
      say "audit $n: it changed files outside docs/dev; all of it is in git stash"; return 0
    fi
    git add -A .
    git diff --cached --quiet || git commit -q -m "docs(dev): add completeness audit $n"
    say "audit $n: $(( $(wc -l < "$TSV" | tr -d ' ') - lines )) step(s) added; $(quota_text)"
    return 0
  }

  status() {
    local i st n
    alive main && print "the run is alive" || print "the run is NOT alive"
    print "$(sort -u "$L/done.txt" | grep -c .) of $(all_ids | grep -c .) steps are in main"
    for i in {1..$SLOTS}; do
      [[ -n "$(slot_id $i)" ]] || { print "w$i free"; continue }
      st=$(slot_state $i); n=$(stat -f %B "$L/$(slot_id $i)-agy-${st#try }.log" 2>/dev/null)
      print "w$i $(slot_id $i) ${st[1,12]} ${n:+since $(date -r $n '+%H:%M')} | $(git -C "$K/w$i" status --porcelain -uall 2>/dev/null | grep -c .) files changed"
    done
    for i in "$L"/relay/*.(ask|taken)(N); do print "${${i:t}%.*}: ${${${i:e}/ask/waits for a Claude session}/taken/a Claude session has it} since $(date -r $i '+%H:%M')"; done
    [[ -n "$(given_up)" ]] && print "given up: $(given_up | tr '\n' ' ')"
    quota_text; quota; print "the five-hour quota resets at $(date -r $RESET '+%H:%M' 2>/dev/null); next to start: $(ready || print none)"
  }

  take() {  # accepts an offered session: prints its folder and its task; fails when agy has it again
    mv "$L/relay/$1.ask" "$L/relay/$1.taken" 2>/dev/null || { print "$1 is not on offer"; return 1 }
    touch "$L/relay/$1.taken"; cat "$L/relay/$1.taken"; print -r -- "at the end: $L/relay/$1.done"; say "$1: taken by a Claude session"
  }

  unclaim() { ( zsystem flock "$L/claims.lock"; for f in claims ${2:-failed}; do grep -vxF -- "$1" "$L/$f.txt" > "$L/$f.tmp"; mv "$L/$f.tmp" "$L/$f.txt"; done ) }
  claim() {  # the claim stands first; then a look whether the run took the step in this very moment
    local i
    ( zsystem flock "$L/claims.lock"; print -r -- "$1" >> "$L/claims.txt"; print -r -- "$1" >> "$L/failed.txt" )
    sleep 3
    for i in {1..$SLOTS}; do [[ "$(slot_id $i)" == "$1" ]] && { unclaim "$1"; return 1 }; done
    is_done "$1" && { unclaim "$1"; return 1 }
    return 0
  }
  extra() {  # extra <n>: n more places beside a run that is going, without disturbing it. When the run ends for want of
             # steps that only wait for these places, the added places finish and then go on as the run, with all places
    local n=$1 s id p rc first last run stop=0 over=0 running
    typeset -A pid crash has  # has: the step of a place; a worker removes slot-N.id itself when its step is in main
    run=$(cat "$L/main.pid" 2>/dev/null)
    [[ -n $run ]] && kill -0 $run 2>/dev/null || { print "no run is going"; return 8 }
    p=$(cat "$L/extra.pid" 2>/dev/null); [[ -n $p ]] && kill -0 $p 2>/dev/null && { print "places have been added already (process $p)"; return 8 }
    print -r -- $$ > "$L/extra.pid"
    first=$((SLOTS+1)); last=$((SLOTS+n)); SLOTS=$last
    [[ -f "$REPO/docs/dev/watchdog.sh" ]] && { zsh "$REPO/docs/dev/watchdog.sh" $$ "$L/run.log" $K/w{$first..$last} >> "$L/watchdog.out" 2>&1 & }
    say "places $first to $last are added"
    while :; do
      running=0
      for s in {$first..$last}; do
        [[ -n ${pid[$s]} ]] || continue
        id=${has[$s]}
        if [[ -f "$L/slot-$s.rc" ]]; then
          rc=$(cat "$L/slot-$s.rc"); rm -f "$L/slot-$s.rc" "$L/slot-$s.pid"; pid[$s]=""
          case $rc in
            0) unclaim "$id" ;;
            4) unclaim "$id"; stop=1 ;;
            *) unclaim "$id" claims; say "$id is given up (code $rc)" ;;
          esac
          rm -f "$L/slot-$s.id" "$L/slot-$s.state"
        elif ! kill -0 ${pid[$s]} 2>/dev/null; then
          sleep 1; [[ -f "$L/slot-$s.rc" ]] && continue
          pid[$s]=""; crash[$s]=$(( ${crash[$s]:-0} + 1 )); say "$id: its process is gone; it starts again"
          (( crash[$s] >= 3 )) && { unclaim "$id" claims; say "$id is given up: its process went three times"; rm -f "$L/slot-$s.id" "$L/slot-$s.state"; crash[$s]=0 }
        else
          running=$((running+1))
        fi
      done
      [[ -f "$L/STOP" || -f "$L/STOP-NOW" ]] && stop=1
      kill -0 $run 2>/dev/null || over=1
      if (( stop || over )); then (( running == 0 )) && break; sleep $TICK; continue; fi
      if [[ ! -f "$L/pre-hook.sh" && -z "$(git status --porcelain)" ]]; then
        for s in {$first..$last}; do
          [[ -n ${pid[$s]} ]] && continue
          id=$(slot_id $s)
          if [[ -n $id ]] && is_done "$id"; then unclaim "$id"; rm -f "$L/slot-$s.id" "$L/slot-$s.state"; id=""; fi
          if [[ -z $id ]]; then
            agy_room || (( $(relay_open) < RELAY )) || break
            id=$(ready) || break
            claim "$id" || continue
            rm -f "$L/slot-$s.state"; print -r -- "$id" > "$L/slot-$s.id"
          fi
          rm -f "$L/slot-$s.rc"
          ( work "$id" $s; print -r -- $? > "$L/slot-$s.rc" ) &
          p=$!; pid[$s]=$p; has[$s]=$id; print -r -- $p > "$L/slot-$s.pid"; running=$((running+1)); sleep 2
        done
      fi
      sleep $TICK
    done
    rm -f "$L/extra.pid"
    if (( over && ! stop )); then say "the run had nothing left to start; the added places go on with all $last places"; KEEL_SLOTS=$last exec zsh "$SELF"; fi
    say "the added places are closed"
  }

  case $MODE in lane) review_lane; return $?;; status) status; return 0;; take) take "${2:?which step?}"; return $?;; extra) extra "${2:-1}"; return $?;; esac
  p=$(cat "$L/main.pid" 2>/dev/null)
  if [[ -n $p && $p != $$ ]] && kill -0 $p 2>/dev/null; then say "a main run is going already (process $p)"; return 8; fi
  print -r -- $$ > "$L/main.pid"; rm -f "$L/main-finished" "$L/STOP" "$L/STOP-NOW"
  for s in "$L"/slot-*.pid(N); do  # what outlived an earlier run
    p=$(cat "$s"); rm -f "$s"
    [[ -n $p ]] && ps -o command= -p $p 2>/dev/null | grep -q 'zsh' && { pkill -KILL -P $p 2>/dev/null; kill -KILL $p 2>/dev/null; say "ended a worker of an earlier run ($p)" }
  done
  for p in $(pgrep -f 'docs/dev/tasks/(MILESTONE|MERGE).md'); do  # sessions that outlived an earlier run
    k=$(lsof -a -p $p -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)
    [[ $k == $K/* ]] && { kill $p 2>/dev/null; say "ended a session of an earlier run in ${k:t}" }
  done
  sleep 1; for s in "$L"/slot-*.rc(N); do rm -f "$s"; done
  p=$(cat "$L/extra.pid" 2>/dev/null)
  if [[ -z $p ]] || ! kill -0 $p 2>/dev/null; then for k in $(cat "$L/claims.txt"); do unclaim $k; done; fi  # places of an earlier run
  typeset -A pid crash
  [[ -f "$REPO/docs/dev/watchdog.sh" ]] && { zsh "$REPO/docs/dev/watchdog.sh" $$ "$L/run.log" "$REPO" $K/w{1..$SLOTS} $R >> "$L/watchdog.out" 2>&1 & }
  if [[ -n $RMODEL && -n $R ]] && ! alive lane; then zsh "$SELF" lane >> "$L/lane.out" 2>&1 & fi
  audits=$(cat "$L/audits.txt" 2>/dev/null); audits=${audits:-0}
  say "run starts with $SLOTS places at $(git log --oneline -1)"
  while :; do
    now=$(date +%s)
    if (( now - asked >= 180 )); then ask_quota; asked=$now; fi
    quota
    running=0
    for s in {1..$SLOTS}; do
      [[ -n ${pid[$s]} ]] || continue
      if [[ -f "$L/slot-$s.rc" ]]; then
        rc=$(cat "$L/slot-$s.rc"); rm -f "$L/slot-$s.rc" "$L/slot-$s.pid"; pid[$s]=""
        case $rc in
          0) ;;
          4) stopping=4 ;;
          *) id=$(slot_id $s); print -r -- "$id" >> "$L/failed.txt"; say "$id is given up (code $rc)"; rm -f "$L/slot-$s.id" "$L/slot-$s.state" ;;
        esac
        rc=0
      elif ! kill -0 ${pid[$s]} 2>/dev/null; then
        sleep 1; [[ -f "$L/slot-$s.rc" ]] && continue
        id=$(slot_id $s); pid[$s]=""; crash[$s]=$(( ${crash[$s]:-0} + 1 ))
        say "$id: its process is gone; it starts again"
        (( crash[$s] >= 3 )) && { print -r -- "$id" >> "$L/failed.txt"; say "$id is given up: its process went three times"; rm -f "$L/slot-$s.id" "$L/slot-$s.state"; crash[$s]=0 }
      else
        running=$((running+1))
      fi
    done
    [[ -f "$L/STOP" || -f "$L/STOP-NOW" ]] && (( stopping == 0 )) && { stopping=1; say "STOP file found: $running session(s) at work" }
    if (( stopping )); then
      (( running == 0 )) && { rc=$stopping; break }
      sleep $TICK; continue
    fi
    if [[ -f "$L/pre-hook.sh" ]]; then
      ( zsystem flock "$L/main.lock"; cd "$REPO"
        k="$L/hook-$(date '+%m%d-%H%M%S').sh"; mv "$L/pre-hook.sh" "$k"; say "running the hook"
        zsh "$k" >> "$L/run.log" 2>&1 || say "the hook failed" )
    fi
    if [[ -n "$(git status --porcelain)" ]]; then
      [[ $told == dirty ]] || { told=dirty; say "the main checkout is not clean: nothing new starts" }
      sleep $TICK; continue
    fi
    for s in {1..$SLOTS}; do
      [[ -n ${pid[$s]} ]] && continue
      id=$(slot_id $s)
      if [[ -n $id ]] && is_done "$id"; then rm -f "$L/slot-$s.id" "$L/slot-$s.state"; id=""; fi
      if [[ -z $id ]]; then
        agy_room || (( $(relay_open) < RELAY )) || break
        id=$(ready) || break
        rm -f "$L/slot-$s.state"; print -r -- "$id" > "$L/slot-$s.id"
      fi
      rm -f "$L/slot-$s.rc"
      ( work "$id" $s; print -r -- $? > "$L/slot-$s.rc" ) &
      p=$!; pid[$s]=$p; print -r -- $p > "$L/slot-$s.pid"; running=$((running+1)); told=""; sleep 2  # not pid[$s]=$! in one go: zsh would store the two characters
    done
    take_reviews
    if (( running == 0 )); then
      id=$(ready)
      if [[ -z $id || "$(kind_of "$id")" == ib ]] && (( audits < AUDITS )) && [[ ! -f "$L/audit-dry" ]] && [[ ! -s "$L/claims.txt" && -z "$(given_up)" ]]; then
        audits=$((audits+1)); print -r -- $audits > "$L/audits.txt"
        before=$(wc -l < "$TSV" | tr -d ' ')
        do_audit $audits; rc=$?
        (( rc != 0 )) && break
        [[ "$(wc -l < "$TSV" | tr -d ' ')" == "$before" ]] && : > "$L/audit-dry"
        continue
      fi
      [[ -z $id && -s "$L/claims.txt" ]] && { sleep $TICK; continue }  # an added place is still at work
      [[ -z $id ]] && { [[ -n "$(given_up)" ]] && rc=5; break }
    fi
    sleep $TICK
  done

  : > "$L/main-finished"
  if (( rc == 0 )); then
    take_reviews
    if [[ -f scripts/make-app.sh ]]; then tmo 1200 zsh scripts/make-app.sh > "$L/make-app.log" 2>&1; say "scripts/make-app.sh ended with $?"; fi
    say "ALL DONE"
  else
    say "ENDED EARLY with code $rc; given up: $(given_up | tr '\n' ' ')"
  fi
  say "$(git log --oneline | wc -l | tr -d ' ') commits; the last is $(git log --oneline -1); next step: $(ready || print none)"
  rm -f "$L/main.pid"
  return $rc
}
main "$@"
