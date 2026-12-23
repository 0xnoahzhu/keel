#!/bin/zsh
# The complete check of this folder: the build without warnings, every test in parts at the same time, the pictures, accept.sh.
# usage: zsh docs/dev/check.sh [step] [packaging]    prints one line for each part and what failed; the logs are in .build/check
# The last line also goes to .build/check/result.txt. When commands have a time limit: start it in the background and wait for that file.
# "packaging" also builds and signs the finished app (three minutes; the driver does it for every step). Exit 0 = everything passed.
# The last part of a group takes what the others leave out, so a new suite is never forgotten.
zmodload zsh/system
cd "${0:A:h:h:h}" || exit 2
STEP="${1:-A01}"; O="$PWD/.build/check"; mkdir -p "$O/pictures"; rm -f "$O"/*(.N) "$O"/pictures/*(.N); begin=$(date +%s)
plain() { sed 's/\x1b\[[0-9;]*m//g' "$1" }
B=(nice -n 5 swift build --disable-sandbox --jobs ${KEEL_JOBS:-4} -Xswiftc -warnings-as-errors)
"${B[@]}" > "$O/build.log" 2>&1 && "${B[@]}" --build-tests >> "$O/build.log" 2>&1 ||
  { print "build: FAILED"; plain "$O/build.log" | grep -E '(error|warning): ' | sort -u | head -20 | cut -c1-260; print "FAILED: build" > "$O/result.txt"; exit 1 }
print "build: ok, $(( $(date +%s) - begin )) s"
# Copies of the repository that lie beside each other check one after the other: four at once took four times as long, filled the
# memory, and tests that wait for the clock failed. The lock ends with this process, so nobody waits for a check that has died.
LOCK="${PWD:h}/check.lock"
if : >> "$LOCK" 2>/dev/null && ! zsystem flock -t 2 "$LOCK" 2>/dev/null; then
  print "another copy is being checked: waiting for my turn"; zsystem flock -t ${KEEL_CHECK_WAIT:-2400} "$LOCK" 2>/dev/null
  print "my turn after $(( $(date +%s) - begin )) s"
fi
part() {
  local n=$1 s=$(date +%s) r; shift
  nice -n 5 swift test --skip-build --ignore-lock --disable-sandbox "$@" > "$O/$n.log" 2>&1; r=$?; print $r > "$O/$n.rc"
  print -r -- "$n: exit $r, $(( $(date +%s) - s )) s, $(plain "$O/$n.log" | grep -oE 'Test run with [0-9]+' | awk '{s+=$4} END {print s+0}') tests"
  (( r )) && plain "$O/$n.log" | grep -E '✘|recorded an issue|Fatal error|error:' | grep -v 'known issue' | sort -u | head -15 | cut -c1-320
}
WA='UsingTheWindowTests|UsingKeysTests'; WB='UsingOrdersTests|UsingChartsTests|UsingTheLockTests'; WC='UsingTradeTests|UsingPortfolioTests'
AA='MacCommandsTests|AlertsAndNotificationsTests|TradeDetailsPageTests|RefreshScopeTests|LiveEffectsAndLifecycleTests'
AB='LanguageAndAccessibilityTests|WholeWorkspaceTests|WorkspaceAndLockTests'
part core --filter KeelCoreTests --skip BundlePackaging &
part rest --skip KeelCoreTests --skip KeelAppTests --skip BundlePackaging &
part app-a --filter "KeelAppTests.($AA)" --skip BundlePackaging &
part app-b --filter "KeelAppTests.($AB)" --skip BundlePackaging &
part app-c --filter KeelAppTests --skip KeelAppTests.Using --skip "$AA|$AB" --skip BundlePackaging &
part window-a --filter "KeelAppTests.($WA)" &
part window-b --filter "KeelAppTests.($WB)" &
part window-c --filter "KeelAppTests.($WC)" &
part window-d --filter KeelAppTests.Using --skip "$WA|$WB|$WC" &
[[ " $* " == *" packaging "* ]] && part packaging --filter BundlePackaging &
BIN="$("${B[@]}" --ignore-lock --show-bin-path 2>/dev/null)"
names=("${(@f)$(awk -F'\t' '$1 !~ /^#/ && NF > 1 && $2 != "-" {print $2}' docs/dev/snapshots.tsv)}")
for k in 0 1; do
  only=(); i=0; for n in "${names[@]}"; do (( i++ % 2 == k )) && only+=(--only "$n"); done
  ( nice -n 5 "$BIN/KeelApp" --snapshot "$O/pictures" "${only[@]}" > "$O/pictures-$k.log" 2>&1; print $? > "$O/pictures-$k.rc" ) &
done
wait
python3 docs/dev/check-snapshots.py docs/dev/snapshots.tsv "$O/pictures" "$STEP" > "$O/pictures.log" 2>&1; print $? > "$O/pictures.rc"
print "pictures: exit $(<"$O/pictures.rc"), $(tail -1 "$O/pictures.log" | cut -c1-200)"; [[ $(<"$O/pictures.rc") == 0 ]] || head -20 "$O/pictures.log" | cut -c1-240
zsh docs/dev/accept.sh > "$O/accept.log" 2>&1; print $? > "$O/accept.rc"
print "accept: exit $(<"$O/accept.rc")"; [[ $(<"$O/accept.rc") == 0 ]] || grep -v '^ok' "$O/accept.log" | head -20 | cut -c1-240
bad=0; for f in "$O"/*.rc; do [[ $(<"$f") == 0 ]] || bad=1; done
last="$( (( bad )) && print FAILED || print 'ALL GOOD' ): $(cat "$O"/*.log | sed 's/\x1b\[[0-9;]*m//g' | grep -oE 'Test run with [0-9]+' | awk '{s+=$4} END {print s+0}') tests, $(( $(date +%s) - begin )) s, $(date '+%H:%M:%S')"
print -r -- "$last" | tee "$O/result.txt"
exit $bad
