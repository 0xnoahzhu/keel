#!/bin/zsh
# The complete check of this folder: the build without warnings, every test once in many small parts at the same time (tests.py
# beside this file), the pictures of all screens, accept.sh.
# usage: zsh docs/dev/check.sh [step] [packaging]    prints what fails and one line for each of the four; the logs are in .build/check
# The last line also goes to .build/check/result.txt. When commands have a time limit: start it in the background and wait for that file.
# "packaging" also builds and signs the finished app, which then draws the pictures (the driver does it for every step).
# KEEL_CHECK_FOLDER names another copy to check with the scripts of this one. Exit 0 = everything passed.
zmodload zsh/system
setopt no_bg_nice  # what everybody waits for must not run behind everything else
HERE="${0:A:h}"; cd "${KEEL_CHECK_FOLDER:-${0:A:h:h:h}}" || exit 2
export KEEL_CHECK_FOLDER="$PWD"
STEP="${1:-A01}"; O="$PWD/.build/check"; mkdir -p "$O/pictures"; rm -rf "$O"/*(.N) "$O"/pictures/*(N); begin=$(date +%s)
plain() { sed 's/\x1b\[[0-9;]*m//g' "$1" }
finish() { print -r -- "$1: $(date '+%H:%M:%S'), $(( $(date +%s) - begin )) s in all" | tee "$O/result.txt" }

# Copies that are still being worked on build behind the check that is running; a finished step on its way into main does not.
B=(taskpolicy -d utility nice -n $(( ${#KEEL_CHECK_FIRST} ? 0 : 8 )) swift build --disable-sandbox --jobs ${KEEL_JOBS:-4} -Xswiftc -warnings-as-errors)
"${B[@]}" > "$O/build.log" 2>&1 && "${B[@]}" --build-tests >> "$O/build.log" 2>&1; r=$?; print $r > "$O/build.rc"
if (( r )); then
  print "build: FAILED"; plain "$O/build.log" | grep -E '(error|warning): ' | sort -u | head -40 | cut -c1-260
  finish "FAILED: build"; exit 1
fi
print "build: ok, $(( $(date +%s) - begin )) s"

# Copies of the repository that lie beside each other check one after the other: four at once took four times as long, filled the
# memory, and tests that wait for the clock failed. They queue with tickets: who waits longest goes next, and a finished step on its
# way into main (KEEL_CHECK_FIRST) goes before the others, because everybody behind it waits for it. The lock ends with this process,
# and tickets of processes that have died are thrown away, so nobody waits for a check that no longer runs.
LOCK="${PWD:h}/check.lock"; QUEUE="${PWD:h}/check.queue"
if : >> "$LOCK" 2>/dev/null && mkdir -p "$QUEUE" 2>/dev/null; then
  since=$(date +%s); told=0
  ticket="$QUEUE/$(( ${#KEEL_CHECK_FIRST} ? 0 : 1 ))-$since-$$"; : > "$ticket"
  while (( $(date +%s) - since < ${KEEL_CHECK_WAIT:-7200} )); do
    for next in "$QUEUE"/*(N); do
      [[ "$(ps -o command= -p "${next##*-}" 2>/dev/null)" == *check.sh* ]] && break
      rm -f "$next"
    done
    [[ $next == "$ticket" ]] && zsystem flock -t 0 "$LOCK" 2>/dev/null && break
    (( told )) || { print "another copy is being checked: waiting for my turn"; told=1 }
    sleep 1
  done
  rm -f "$ticket"
  (( told )) && print "my turn after $(( $(date +%s) - since )) s"
fi

python3 "$HERE/tests.py" all "$O" ${${(M)@:#packaging}:+--packaging}; print $? > "$O/tests.rc"
python3 docs/dev/check-snapshots.py docs/dev/snapshots.tsv "$O/pictures" "$STEP" > "$O/pictures.log" 2>&1; print $? > "$O/pictures.rc"
print "pictures: $( [[ $(<"$O/pictures.rc") == 0 ]] && print ok || print FAILED ), $(head -1 "$O/pictures.log" | cut -c1-200)"
[[ $(<"$O/pictures.rc") == 0 ]] || sed -n '2,20p' "$O/pictures.log" | cut -c1-240
zsh docs/dev/accept.sh > "$O/accept.log" 2>&1; print $? > "$O/accept.rc"
print "accept: $( [[ $(<"$O/accept.rc") == 0 ]] && print ok || print FAILED )"
[[ $(<"$O/accept.rc") == 0 ]] || grep -v '^ok' "$O/accept.log" | head -20 | cut -c1-240
bad=0; for f in "$O"/*.rc; do [[ $(<"$f") == 0 ]] || bad=1; done
finish "$( (( bad )) && print FAILED || print 'ALL GOOD' )$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(": %d tests" % d["ran"] + (", unsteady: " + ", ".join(d["unsteady"]) if d["unsteady"] else ""), end="")' "$O/tests.json" 2>/dev/null)"
exit $bad
