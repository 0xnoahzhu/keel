#!/bin/zsh
# Ends stuck and left-over tests and builds of the unattended run. A test that deadlocks never ends by itself:
# the session that started it waits for it, and because it keeps SwiftPM's lock on .build, every later build in
# that folder waits as well, even after the session is gone.
# usage: zsh docs/dev/watchdog.sh <process id of the run> <run.log> <folder> [<folder> ...]; it ends with the run
RUN=${1:?}; LOG=${2:?}; shift 2
FOLDERS=("$@")
STEP=${KEEL_WATCH_STEP:-20}         # seconds between two looks
STUCK=${KEEL_WATCH_STUCK:-180}      # a test process without any progress for this long is stuck
ORPHAN=${KEEL_WATCH_ORPHAN:-60}     # a build or test whose session has ended, without progress for this long
LONGEST=${KEEL_WATCH_LONGEST:-900}  # a program built in one of the folders runs at most this long
HAND=${KEEL_WATCH_HAND:-5400}       # a copy of the app that a session uses with the hidden hand (docs/dev/hand)
typeset -A last since first seen

say() { print -r -- "$(date '+%m-%d %H:%M:%S') watchdog: $*" >> "$LOG" }

folder_of() {  # the watched folder in which a process works
  local d f
  d=$(lsof -a -p "$1" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)
  for f in "${FOLDERS[@]}"; do [[ $d == $f || $d == $f/* ]] && { print -r -- "$f"; return 0 }; done
  return 1
}

end_process() {  # the process and its children
  local k kids
  kids=($(pgrep -P "$1"))
  kill $kids "$1" 2>/dev/null; sleep 2
  for k in $kids "$1"; do kill -0 $k 2>/dev/null && kill -KILL $k 2>/dev/null; done
  return 0
}

write_stack() {  # what each thread of a stuck process is doing: Keel's own frames and the innermost call
  local full
  [[ -d "$2/.build" ]] || return 0
  full=$(mktemp -t keel-stuck) || return 0
  # "sample" can hang itself, when the process ends meanwhile or somebody else looks at it as well
  local s n=0
  sample "$1" 1 -file "$full" > /dev/null 2>&1 &
  s=$!
  while kill -0 $s 2>/dev/null && (( n++ < ${KEEL_WATCH_SAMPLE:-20} )); do sleep 1; done
  kill -KILL $s 2>/dev/null; wait $s 2>/dev/null
  {
    print -r -- "$(date '+%m-%d %H:%M:%S'): this test process made no progress for $3 seconds and was ended."
    awk 'function flush() {if (inthread && inner != "") print "    ... " inner; inner = ""}
      /^Total number/ || /^Sort by/ {inthread = 2}
      inthread == 2 {next}
      / Thread_[0-9]/ {flush(); sub(/^ +[0-9]+ /, ""); print ""; print; inthread = 1; next}
      inthread == 1 && /[a-z]/ {line = $0; sub(/^[ +!:|]*[0-9]+ /, "", line); if (line ~ /\(in Keel/) {print "    " line; inner = ""} else inner = line}
      /^$/ {if (inthread == 1) {flush(); inthread = 2}}
      END {if (inner != "") print "    ... " inner}' "$full"
  } > "$2/.build/stuck-test.txt"
  rm -f "$full"
}

while kill -0 "$RUN" 2>/dev/null; do
  now=$(date +%s); table=$(ps -axo pid=,ppid=,time=,command=); seen=(); hands=()
  for d in "${FOLDERS[@]}"; do hands+=("$(readlink "$d/.build/hand/run" 2>/dev/null)"); done  # once a look, not once a process
  print -r -- "$table" | while read -r pid ppid used cmd; do
    kind=""; f=""
    case ${${cmd%% *}:t} in
      swift-test|swift-build) kind=tool ;;
      swiftpm-testing-helper|xctest) kind=test ;;
      *) [[ $cmd == .build/* || $cmd == ./.build/* ]] && kind=program
         [[ -n $kind || $cmd == *(/.build/|/keel-hand-)* ]] || continue
         for i in {1..$#FOLDERS}; do   # the copies of the hidden hand run from the inner disk (docs/dev/hand/prepare.sh)
           d=$FOLDERS[i]; h=$hands[i]; [[ $cmd == $d/.build/* || ( -n $h && $cmd == *$h/* ) ]] && { kind=program; f=$d }
         done ;;
    esac
    [[ -n $kind ]] || continue
    [[ -n $f ]] || f=$(folder_of $pid) || continue
    seen[$pid]=1; [[ -n ${first[$pid]} ]] || first[$pid]=$now
    [[ $kind == tool ]] && used="$used $(print -r -- "$table" | awk -v p=$pid '$2 == p {printf "%s ", $3}')"
    if [[ "${last[$pid]}" != "$used" ]]; then last[$pid]=$used; since[$pid]=$now; fi
    idle=$(( now - since[$pid] ))
    if [[ $kind == test ]] && (( idle >= STUCK )); then
      write_stack $pid "$f" $idle; end_process $pid
      say "ended a stuck test in ${f:t} (no progress for $idle seconds; the stack is in .build/stuck-test.txt)"
    elif [[ $kind == tool && $ppid == 1 ]] && (( idle >= ORPHAN )); then
      end_process $pid; say "ended a left-over ${${cmd%% *}:t} in ${f:t}"
    elif [[ $kind == program ]] && (( now - first[$pid] >= ${${${(M)cmd:#*/(.build/hand|keel-hand-*)/*}:+$HAND}:-$LONGEST} )); then
      end_process $pid; say "ended ${${cmd%% *}:t} in ${f:t}: it ran for $(( now - first[$pid] )) seconds"
    fi
  done
  for pid in ${(k)first}; do [[ -n ${seen[$pid]} ]] || unset "first[$pid]" "last[$pid]" "since[$pid]"; done
  sleep $STEP
done
