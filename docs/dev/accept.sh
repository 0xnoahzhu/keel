#!/bin/zsh
# Mechanical acceptance checks, run by the coordinator from anywhere.
cd "$(dirname "$0")/../.." || exit 2
[ -d Sources ] || { echo "no Sources/ yet"; exit 0; }
fail=0
chk() { local name="$1" pat="$2"; shift 2
  local n=$(grep -rEn -e "$pat" "$@" 2>/dev/null | wc -l | tr -d ' ')
  if [ "$n" != "0" ]; then echo "FAIL $name: $n"; grep -rEn -e "$pat" "$@" 2>/dev/null | head -5; fail=1; else echo "ok   $name"; fi }
chk "no SwiftUI" 'import +SwiftUI' Sources Tests
chk "no third-party package" '\.package\(' Package.swift
chk "no Gateway port in tests" '(^|[^0-9])(4001|4002|7496|7497)([^0-9]|$)' Tests
chk "no real network in tests" 'NWConnection|CFStream|getaddrinfo|URLSession' Tests
chk "no private strings" '/[U]sers/|@[g]mail|AI[z]a' Sources Tests Package.swift
chk "no networking code (rule 13)" 'import +Network|NWConnection|URLSession|CFStream|getaddrinfo' Sources
chk "no storyboard or xib (rule 14)" '\.(storyboard|xib)"' Package.swift
n=$(git ls-files -z --cached --others --exclude-standard | python3 -c '
import re, sys
other = re.compile("[\u0590-\u06ff\u0900-\u0dff\u2e80-\u9fff\uac00-\ud7af\uf900-\ufaff\uff00-\uffef]")
for f in filter(None, sys.stdin.read().split("\0")):
    if ".lproj/" in f or f.endswith((".png", ".jpg", ".icns")): continue
    try: lines = open(f, encoding="utf8").read().split("\n")
    except (OSError, UnicodeDecodeError): continue
    if other.search(f): print(f)
    for i, l in enumerate(lines, 1):
        if other.search(l): print(f"{f}:{i}")
')
if [ -n "$n" ]; then echo "FAIL English only, other languages in *.lproj (rule 9): $(print -r -- "$n" | wc -l | tr -d ' ')"; print -r -- "$n" | head -5; fail=1; else echo "ok   English only (rule 9)"; fi
exit $fail
