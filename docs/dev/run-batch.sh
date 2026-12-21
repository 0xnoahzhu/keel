#!/bin/zsh
# The coordinator's driver. Runs milestones of docs/dev/PLAN.md one after another through agy,
# checks each one itself, allows one retry with the failure log, and commits what passes.
# usage: KEEL_DEV_LOGS=<a folder outside the repository> zsh docs/dev/run-batch.sh T01 T02 ...
cd "$(dirname "$0")/../.." || exit 2
L="${KEEL_DEV_LOGS:?set KEEL_DEV_LOGS}"; mkdir -p "$L"
typeset -A MSG
MSG=(
  T01 "feat(domain): add package scaffold and domain model"
  T02 "feat(hours): add trading hours and trade-date calendar"
  T03 "feat(orders): add order types, validation and review sentences"
  T04 "feat(charts): add chart data, indicators and option strategy math"
  T05 "feat(portfolio): add portfolio and account figures"
  T06 "feat(alerts): add alert engine with repeat rules"
  T07 "feat(storage): add watchlists, settings, ledgers and undo storage"
  T08 "feat(lock): add lock state, PIN handling and lock symbol list"
  T09 "feat(wire): add transport, framing and wire codecs"
  T10 "feat(wire): add typed request and response messages"
  T11 "feat(ib): add session actor, pacing and recovery"
  T12 "feat(mock): add mock gateway that plays a trading day"
  T13 "feat(core): add replay engine, store and preview models"
)
gate() {
  local m=$1 b t a r o
  swift build --disable-sandbox -Xswiftc -warnings-as-errors > "$L/$m-build.log" 2>&1; b=$?
  swift test --disable-sandbox -Xswiftc -warnings-as-errors > "$L/$m-test.log" 2>&1; t=$?
  zsh docs/dev/accept.sh > "$L/$m-accept.log" 2>&1; a=$?
  [ -s "docs/dev/reports/$m.md" ]; r=$?
  o=$(git status --porcelain | grep -v -E '^.. "?(Package\.swift|Package\.resolved|Sources/|Tests/|docs/dev/)' | head -5)
  { echo "build exit $b, test exit $t, accept exit $a, report $([ $r = 0 ] && echo present || echo MISSING)"
    [ -n "$o" ] && { echo "FILES CHANGED OUTSIDE Package.swift, Sources/, Tests/, docs/dev/ (not allowed; undo them):"; echo "$o"; }
    [ $b != 0 ] && { echo "--- build log (tail)"; tail -40 "$L/$m-build.log"; }
    [ $t != 0 ] && { echo "--- test log (tail)"; tail -60 "$L/$m-test.log"; }
    [ $a != 0 ] && { echo "--- accept.sh"; cat "$L/$m-accept.log"; }
  } > "$L/$m-gate.txt"
  [ $b = 0 ] && [ $t = 0 ] && [ $a = 0 ] && [ $r = 0 ] && [ -z "$o" ]
}
for m in "$@"; do
  ok=0
  for try in 1 2; do
    echo "$(date '+%H:%M:%S') $m try $try: agy starts"
    agy -p "Read docs/dev/tasks/MILESTONE.md in this repository and do exactly what it says for milestone $m." --model gemini-4-carbon-high --mode auto --sandbox --print-timeout 0 > "$L/$m-agy-$try.log" 2>&1
    if gate $m; then ok=1; rm -f "docs/dev/reports/$m-gate.log"; echo "$(date '+%H:%M:%S') $m PASS on try $try: $(grep -E 'Test run with|Executed [0-9]+ tests' "$L/$m-test.log" | tail -1)"; break
    else cp "$L/$m-gate.txt" "docs/dev/reports/$m-gate.log"; echo "$(date '+%H:%M:%S') $m FAIL on try $try: $(head -1 "$L/$m-gate.txt")"; fi
  done
  [ $ok = 1 ] || { echo "STOP at $m"; break; }
  git add -A . && git commit -q -m "${MSG[$m]:-feat: $m}" && echo "committed: $(git log --oneline | head -1)"
done
echo "done $(date '+%H:%M:%S')"; git log --oneline | head -6; find Sources Tests -name '*.swift' 2>/dev/null | xargs wc -l 2>/dev/null | tail -1
