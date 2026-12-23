#!/bin/zsh
# The coordinator's unattended driver; docs/dev/README.md says what it does.
# usage: KEEL_DEV_LOGS=<folder outside the repository> KEEL_WORK_DIR=<folder whose last part is keel-copies> [KEEL_SLOTS=6] [KEEL_SESSIONS=4] zsh docs/dev/run.sh [status|take <step>|extra <n>]
#   without an argument: builds the steps of docs/dev/milestones.tsv, several at the same time, each session in its own full copy of
#     the repository; docs/dev/needs.tsv gives the order and what each step waits for; a finished step goes into main as one commit,
#     one after the other, checked again together with what others have built meanwhile
#   status: says what is going on
# Every session is a Claude session with the Opus model (the owner, 2026-12-22). The driver starts none itself: the file relay/<step>.ask
#   in the log folder names the folder and the task; `run.sh take <step>` accepts it, the session writes relay/<step>.done at its end, and
#   the driver checks the result. When the run dies, the sessions go on, and the next run waits for them.
# In the log folder: STOP ends the run when the sessions at work have finished, STOP-NOW at once (the unfinished work stays in the copies
#   and the next start goes on from it), pre-hook.sh is run once in the main checkout as soon as nobody is writing there.
SELF="$0"
MODE="${1:-main}"
zmodload zsh/system
main() {
  local s id rc=0 audits before running told="" p stopping=0 k
  REPO="${KEEL_REPO:-$(cd "$(dirname "$SELF")/../.." && pwd)}"
  L="${KEEL_DEV_LOGS:?set KEEL_DEV_LOGS to a folder outside the repository}"
  K="${KEEL_WORK_DIR:?set KEEL_WORK_DIR to the folder of the working copies}"
  POLL="${KEEL_POLL:-10}"
  SLOTS="${KEEL_SLOTS:-6}"
  JOBS="${KEEL_JOBS:-4}"
  AUDITS="${KEEL_AUDITS:-1}"
  TICK="${KEEL_TICK:-15}"
  SESSIONS="${KEEL_SESSIONS:-4}"      # at most so many sessions are on offer or at work at the same time
  HOURS="${KEEL_SESSION_HOURS:-4}"     # after so many hours without an end a step is offered again
  TSV="$REPO/docs/dev/milestones.tsv"
  NEEDS="$REPO/docs/dev/needs.tsv"
  [[ $K == /* && ${K:t} == keel-copies ]] || { print "KEEL_WORK_DIR must be an absolute path that ends in keel-copies"; return 2 }
  mkdir -p "$L" "$K" && : >> "$L/heavy.lock" && ln -sfn "$L/heavy.lock" "$K/check.lock"  # the checks of the sessions (docs/dev/check.sh) and those of this run take turns
  mkdir -p "$L/snap" "$L/relay" "$K" || return 2
  cd "$REPO" || return 2
  for k in done failed claims; do touch "$L/$k.txt"; done
  for k in main turn heavy claims; do touch "$L/$k.lock"; done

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

  no_offer() { local -a f; f=("$L/relay/$1".*(N)); (( ${#f} )) && rm -f $f; return 0 }
  relay_open() { local -a f; f=("$L"/relay/*.(ask|taken)(N)); print ${#f} }


  session() {  # session <folder> <log> <who> <prompt>: offers one session and waits until it has ended; 99 = STOP-NOW
    local dir=$1 log=$2 who="${3//[^A-Za-z0-9]/-}" prompt=$4 ask
    ask="$L/relay/$who"
    [[ -f "$ask.taken" ]] && say "$who: a Claude session has it already: the run waits for it"
    while :; do
      [[ -f "$L/STOP-NOW" ]] && return 99
      kill -0 $$ 2>/dev/null || exit 99  # the run is gone; the session goes on and the next run waits for it
      if [[ -f "$ask.taken" ]]; then
        if [[ -f "$ask.done" ]]; then cp "$ask.done" "$log"; no_offer "$who"; return 0; fi
        if (( $(date +%s) - $(stat -f %m "$ask.taken") > HOURS * 3600 )); then say "$who: nothing from its session for $HOURS hours"; no_offer "$who"; fi
      elif [[ ! -f "$ask.ask" ]]; then
        no_offer "$who"; print -l -r -- "$dir" "$prompt" > "$ask.new" && mv "$ask.new" "$ask.ask"
        say "$who: offered to a Claude session"
      fi
      sleep $POLL
    done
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
    local dir=$1 mm=$2 kind=$3 tag=$4 base=${5:-} b t=1 a r=0 s=0 n o snap sv="not needed" pre="$L/$2-$4"
    cd "$dir" || return 2
    leftovers "$dir"
    tmo 1800 nice -n 5 swift build --disable-sandbox --jobs $JOBS -Xswiftc -warnings-as-errors > "$pre-build.log" 2>&1; b=$?
    : > "$pre-test.log"; rm -f "$pre"-part-*(N)
    if (( b == 0 )); then tmo 1500 nice -n 5 swift build --build-tests --disable-sandbox --jobs $JOBS -Xswiftc -warnings-as-errors > "$pre-test.log" 2>&1; t=$?; fi
    if (( b == 0 && t == 0 )); then  # the parts of the tests and the pictures at the same time
      AA='MacCommandsTests|AlertsAndNotificationsTests|TradeDetailsPageTests|RefreshScopeTests|LiveEffectsAndLifecycleTests|LanguageAndAccessibilityTests'
      WA='UsingTheWindowTests|UsingKeysTests|UsingPortfolioTests'; WB='UsingOrdersTests|UsingChartsTests|UsingTheLockTests'
      part() { local n=$1; shift; tmo 1200 nice -n 5 swift test --skip-build --ignore-lock --disable-sandbox "$@" > "$pre-part-$n.log" 2>&1; print $? > "$pre-part-$n.rc" }
      part 1 --filter KeelCoreTests --skip BundlePackaging &
      # the tests of the app wait for each other inside one process, so they run in five; the last of a group takes what the others leave
      part 2 --filter "KeelAppTests.($AA)" --skip BundlePackaging &
      part 5 --filter KeelAppTests --skip KeelAppTests.Using --skip "$AA" --skip BundlePackaging &
      part 6 --filter "KeelAppTests.($WA)" &
      part 7 --filter "KeelAppTests.($WB)" &
      part 8 --filter KeelAppTests.Using --skip "$WA|$WB" &
      part 3 --skip KeelCoreTests --skip KeelAppTests --skip BundlePackaging &
      part 4 --filter BundlePackaging &
      [[ $kind == ui && -f scripts/snapshot.sh ]] && { rm -rf "$L/snap/$mm"; mkdir -p "$L/snap/$mm"; ( tmo 900 zsh scripts/snapshot.sh "$L/snap/$mm" > "$pre-snap.log" 2>&1; print $? > "$pre-part-snap.rc" ) & }
      wait
      cat "$pre"-part-[1-8].log >> "$pre-test.log"
      for n in 1 2 3 4 5 6 7 8; do [[ "$(cat "$pre-part-$n.rc" 2>/dev/null)" == 0 ]] || t=$(cat "$pre-part-$n.rc" 2>/dev/null || print 1); done
    fi
    zsh docs/dev/accept.sh > "$pre-accept.log" 2>&1; a=$?
    if [[ $tag == try* || $tag == merge* ]]; then [[ -s "docs/dev/reports/$mm.md" ]] || r=1; fi
    if [[ $kind == ui ]] && (( b == 0 )); then
      snap="$L/snap/$mm"
      if [[ ! -f "$pre-part-snap.rc" ]]; then print "the pictures were not made, because the tests do not build" > "$pre-snap.log"; s=1
      elif [[ -f scripts/snapshot.sh ]]; then
        [[ "$(cat "$pre-part-snap.rc")" == 0 ]] || s=1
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

  copy_ready() {  # a full copy with its own .git and its own reference folder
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
    local mm=$1 s=$2 d="$K/w$2" kind try=1 arc ok=0 g state skip=0
    kind=$(kind_of "$mm")
    g="$d/docs/dev/reports/$mm-gate.log"; state=$(slot_state $s)
    copy_ready "$d" || { say "$mm: its copy cannot be made"; return 6 }
    if [[ "$(slot_id $s)" == "$mm" && $state == built* ]]; then
      git -C "$d" cherry-pick --abort > /dev/null 2>&1
      { git -C "$d" reset -q --hard && git -C "$d" clean -fdq && git -C "$d" checkout -q --detach "${state#built }" } >> "$L/copies.log" 2>&1 || return 6
      say "$mm was built before the interruption: it goes into main now"
      integrate "$mm" $s "$d" "$kind"; return $?
    elif [[ "$(slot_id $s)" == "$mm" && $state == try* ]]; then
      try=${state#try }; mkdir -p "${g:h}"
      if [[ ! -f "$L/relay/$mm.taken" ]]; then
        say "$mm was interrupted: a new session goes on from its unfinished work (try $try)"
        print -r -- "NOTE: the last session of this milestone was interrupted before it finished; no check has run since. The working tree holds its unfinished work: look at what is there, keep what is right and finish the milestone." >> "$g"
      fi
    elif [[ "$(slot_id $s)" == "$mm" && $state == check* ]]; then
      try=${state#check }; skip=1; say "$mm: its session had ended before the interruption; the check runs again (try $try)"
    else
      fresh "$d" || { say "$mm: its copy cannot be updated"; return 6 }
      say "$mm starts in w$s: $(subject_of "$mm")"
    fi
    while (( try <= 4 )); do
      if (( skip )); then skip=0
      else
        print -r -- "try $try" > "$L/slot-$s.state"
        session "$d" "$L/$mm-session-$try.log" "$mm" "Read docs/dev/tasks/MILESTONE.md in this repository and do exactly what it says for milestone $mm."; arc=$?
        (( arc == 99 )) && return 4
        say "$mm try $try: its session has ended"
      fi
      print -r -- "check $try" > "$L/slot-$s.state"
      [[ -s "$d/docs/dev/reports/$mm.md" ]] && { ok=1; break }  # its session ran the check itself; ours comes once, together with main
      say "$mm try $try left no report"
      mkdir -p "${g:h}"; print "the session ended without docs/dev/reports/$mm.md" > "$g"
      try=$((try+1))
    done
    (( ok )) || { say "$mm GIVES UP: four tries failed the check; the last attempt stays in ${d:t} until another step needs the place"; git -C "$d" stash push -u -q -m "$mm failed four tries"; return 5 }
    rm -f "$g"; git -C "$d" reset -q --soft refs/keel/base  # one commit, whatever a session may have committed itself
    git -C "$d" add -A . && git -C "$d" commit -q -m "$(subject_of "$mm")" || { say "$mm: the commit failed"; return 6 }
    print -r -- "built $(git -C "$d" rev-parse HEAD)" > "$L/slot-$s.state"
    say "$mm is built (try $try) and waits for its turn"
    integrate "$mm" $s "$d" "$kind"
  }

  integrate() {  # brings the commit at HEAD of the copy into main, on top of what others have built meanwhile
    local mm=$1 s=$2 d=$3 kind=$4 mine base round files left rc turn fix g="$3/docs/dev/reports/$1-gate.log" arc checked="" bad=0
    mine=$(git -C "$d" rev-parse HEAD)
    zsystem flock -f turn "$L/turn.lock"      # one at a time; released when this function gives it back or the process ends
    for round in {1..12}; do
      git -C "$d" fetch -q "$REPO" main >> "$L/copies.log" 2>&1; base=$(git -C "$d" rev-parse FETCH_HEAD)
      if [[ $checked == "$(git -C "$d" rev-parse HEAD)" ]] && git -C "$d" merge-base --is-ancestor "$base" HEAD; then
        ( zsystem flock "$L/main.lock"; cd "$REPO" || exit 9
          [[ "$(git rev-parse main)" == "$base" ]] || exit 3
          [[ -z "$(git status --porcelain)" ]] || exit 7
          git -c gc.auto=0 fetch -q "$d" HEAD >> "$L/copies.log" 2>&1 && git merge -q --ff-only FETCH_HEAD >> "$L/copies.log" 2>&1 || exit 8
          print -r -- "$mm" >> "$L/done.txt" ); rc=$?
        case $rc in
          0) rm -f "$L/slot-$s.id" "$L/slot-$s.state"
             [[ $kind == ui ]] && mkdir -p "$REPO/reference/snap/current" && rsync -a "$L/snap/$mm/" "$REPO/reference/snap/current/" >> "$L/copies.log" 2>&1
             say "$mm PASS: $(git -C "$REPO" log --oneline -1); $(sort -u "$L/done.txt" | grep -c .) of $(all_ids | grep -c .) steps are in main"
             zsystem flock -u $turn; return 0 ;;
          3) continue ;;
          7) say "$mm waits: the main checkout is not clean"; sleep 60; continue ;;
          *) say "$mm: main could not take the commit (code $rc)"; zsystem flock -u $turn; return 6 ;;
        esac
      fi
      if ! git -C "$d" merge-base --is-ancestor "$base" HEAD; then
        git -C "$d" checkout -q --detach "$base" >> "$L/copies.log" 2>&1
        if ! git -C "$d" cherry-pick "$mine" >> "$L/copies.log" 2>&1; then
          files=$(git -C "$d" diff --name-only --diff-filter=U)
          [[ -n $files ]] || { say "$mm: its commit cannot be put on top of main"; zsystem flock -u $turn; return 6 }
          zsystem flock -u $turn  # others go on while a session puts the two together
          say "$mm meets other work in: $(print -r -- $files | tr '\n' ' ')"
          for fix in 1 2; do
            { print "CONFLICT: the milestone was finished on an older state of main. These files hold conflict markers; the part above ======= is what main has now, the part below is this milestone:"; print -r -- "$files" } > "$g"
            session "$d" "$L/$mm-merge-$round-$fix.log" "$mm" "Read docs/dev/tasks/MERGE.md in this repository and do exactly what it says for milestone $mm."; arc=$?
            (( arc == 99 )) && return 4
            rm -f "$g"
            left=$(cd "$d" && print -r -- "$files" | while read -r k; do [[ -f $k ]] && grep -lE '^(<<<<<<<|>>>>>>>)( |$)' -- "$k"; done)
            [[ -z $left ]] && break
          done
          [[ -n $left ]] && { say "$mm GIVES UP: conflicts are left in $(print -r -- $left | tr '\n' ' ')"; git -C "$d" cherry-pick --abort > /dev/null 2>&1; return 5 }
          git -C "$d" add -A . && git -C "$d" -c core.editor=true cherry-pick --continue >> "$L/copies.log" 2>&1 || { say "$mm: the merged commit failed"; return 6 }
          mine=$(git -C "$d" rev-parse HEAD); print -r -- "built $mine" > "$L/slot-$s.state"
          zsystem flock -f turn "$L/turn.lock"; continue  # main may have moved meanwhile
        fi
      fi
      mine=$(git -C "$d" rev-parse HEAD); print -r -- "built $mine" > "$L/slot-$s.state"
      if gate "$d" "$mm" "$kind" "merge$round" "$base"; then checked=$mine; continue; fi
      bad=$((bad+1)); say "$mm FAILED the check: $(head -1 "$L/$mm-merge$round-gate.txt")"
      zsystem flock -u $turn
      (( bad == 4 )) && { say "$mm GIVES UP: four checks failed"; return 5 }
      { print "FAILED TOGETHER: on top of what main has now the check says:"; cat "$L/$mm-merge$round-gate.txt" } > "$g"
      session "$d" "$L/$mm-together-$round.log" "$mm" "Read docs/dev/tasks/MERGE.md in this repository and do exactly what it says for milestone $mm."; arc=$?
      (( arc == 99 )) && return 4
      rm -f "$g"; git -C "$d" add -A . && git -C "$d" commit -q --amend --no-edit >> "$L/copies.log" 2>&1
      mine=$(git -C "$d" rev-parse HEAD); print -r -- "built $mine" > "$L/slot-$s.state"
      zsystem flock -f turn "$L/turn.lock"
    done
    say "$mm GIVES UP: main moved twelve times while it was being checked"; zsystem flock -u $turn; return 5
  }

  alive() { [[ -f "$L/$1.pid" ]] && kill -0 "$(cat "$L/$1.pid" 2>/dev/null)" 2>/dev/null }



  do_audit() {  # an audit writes documents only and may add steps; nobody else is at work then
    local n=$1 lines arc
    lines=$(wc -l < "$TSV" | tr -d ' ')
    session "$REPO" "$L/audit-$n-session.log" "audit $n" "Read docs/dev/tasks/AUDIT.md in this repository and do exactly what it says for round $n."; arc=$?
    (( arc == 99 )) && return 4
    if [[ -n "$(git status --porcelain | cut -c4- | grep -vE '^"?docs/dev/')" ]]; then
      git stash push -u -q -m "audit $n changed files outside docs/dev $(date '+%m-%d %H:%M')"
      say "audit $n: it changed files outside docs/dev; all of it is in git stash"; return 0
    fi
    git add -A .
    git diff --cached --quiet || git commit -q -m "docs(dev): add completeness audit $n"
    say "audit $n: $(( $(wc -l < "$TSV" | tr -d ' ') - lines )) step(s) added"
    return 0
  }

  status() {
    local i st n
    alive main && print "the run is alive" || print "the run is NOT alive"
    print "$(sort -u "$L/done.txt" | grep -c .) of $(all_ids | grep -c .) steps are in main"
    for i in {1..$SLOTS}; do
      [[ -n "$(slot_id $i)" ]] || { print "w$i free"; continue }
      st=$(slot_state $i); n=$(stat -f %m "$L/slot-$i.state" 2>/dev/null)
      print "w$i $(slot_id $i) ${st[1,12]} ${n:+since $(date -r $n '+%H:%M')} | $(git -C "$K/w$i" status --porcelain -uall 2>/dev/null | grep -c .) files changed"
    done
    for i in "$L"/relay/*.(ask|taken)(N); do print "${${i:t}%.*}: ${${${i:e}/ask/waits for a Claude session}/taken/a Claude session has it} since $(date -r $i '+%H:%M')"; done
    [[ -n "$(given_up)" ]] && print "given up: $(given_up | tr '\n' ' ')"
    print "next to start: $(ready || print none)"
  }

  take() {  # accepts an offered session: prints its folder and its task; fails when it is not on offer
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
            (( $(relay_open) < SESSIONS )) || continue
            id=$(ready) || continue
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

  case $MODE in status) status; return 0;; take) take "${2:?which step?}"; return $?;; extra) extra "${2:-1}"; return $?;; esac
  p=$(cat "$L/main.pid" 2>/dev/null)
  if [[ -n $p && $p != $$ ]] && kill -0 $p 2>/dev/null; then say "a main run is going already (process $p)"; return 8; fi
  print -r -- $$ > "$L/main.pid"; rm -f "$L/main-finished" "$L/STOP" "$L/STOP-NOW"
  for s in "$L"/slot-*.pid(N); do  # what outlived an earlier run
    p=$(cat "$s"); rm -f "$s"
    [[ -n $p ]] && ps -o command= -p $p 2>/dev/null | grep -q 'zsh' && { pkill -KILL -P $p 2>/dev/null; kill -KILL $p 2>/dev/null; say "ended a worker of an earlier run ($p)" }
  done
  sleep 1; for s in "$L"/slot-*.rc(N); do rm -f "$s"; done
  p=$(cat "$L/extra.pid" 2>/dev/null)
  if [[ -z $p ]] || ! kill -0 $p 2>/dev/null; then for k in $(cat "$L/claims.txt"); do unclaim $k; done; fi  # places of an earlier run
  typeset -A pid crash
  [[ -f "$REPO/docs/dev/watchdog.sh" ]] && { zsh "$REPO/docs/dev/watchdog.sh" $$ "$L/run.log" "$REPO" $K/w{1..$SLOTS} >> "$L/watchdog.out" 2>&1 & }
  audits=$(cat "$L/audits.txt" 2>/dev/null); audits=${audits:-0}
  say "run starts with $SLOTS places at $(git log --oneline -1)"
  while :; do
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
        (( $(relay_open) < SESSIONS )) || continue
        id=$(ready) || continue
        rm -f "$L/slot-$s.state"; print -r -- "$id" > "$L/slot-$s.id"
      fi
      rm -f "$L/slot-$s.rc"
      ( work "$id" $s; print -r -- $? > "$L/slot-$s.rc" ) &
      p=$!; pid[$s]=$p; print -r -- $p > "$L/slot-$s.pid"; running=$((running+1)); told=""; sleep 2  # not pid[$s]=$! in one go: zsh would store the two characters
    done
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
