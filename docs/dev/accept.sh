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
chk "no real network in tests, but for the helper that listens on this Mac" 'import +Network|NWConnection|NWListener|CFStream|getaddrinfo|URLSession' --exclude=SocketListener.swift Tests
chk "no private strings" '/[U]sers/|@[g]mail|AI[z]a' Sources Tests Package.swift
chk "networking code only in SocketTransport.swift (rule 13)" 'import +Network|NWConnection|NWListener|URLSession|CFStream|getaddrinfo|[^a-zA-Z.]socket\(' --exclude=SocketTransport.swift Sources
# H01: the lock on what leaves. One place opens it, nobody writes past it, and no live account gets in.
n=$(ls Sources/**/SocketTransport.swift Tests/**/SocketListener.swift 2>/dev/null | tr '\n' ' ')
if [ "$n" != "Sources/KeelGateway/SocketTransport.swift Tests/KeelGatewayTests/SocketListener.swift " ]; then echo "FAIL one socket and one listener (rule 13): $n"; fail=1; else echo "ok   one socket and one listener (rule 13)"; fi
chk "nothing is written to a transport past the lock (rule 1)" '[tT]ransport[a-zA-Z]*[?!]?\.send|\.sendFrame|\.sendMessage|\.sendEvent|@testable +import' --exclude=IBFrameCodec.swift --exclude=IBMessageCodec.swift Sources/KeelWire Sources/KeelIB Sources/KeelGateway
chk "the app knows no code of IB but GatewayMarket (rule 12)" 'import +(KeelWire|KeelIB|KeelMock)' Sources/KeelCore Sources/KeelUI Sources/KeelApp
n=$(grep -rnE 'lock[?!]?\.open\(\)' Sources | grep -v '^Sources/KeelIB/IBClient.swift:'; grep -rnE 'admitsLiveAccounts' Sources | grep -vE '^Sources/KeelIB/IBClient.swift:[0-9]+:( *package var admitsLiveAccounts = false$|.*configuration\.admitsLiveAccounts \|\|)')
if [ -n "$n" ]; then echo "FAIL only IBClient opens the lock, and only tests let a live account in (rule 1)"; print -r -- "$n" | head -5; fail=1; else echo "ok   only IBClient opens the lock, and only tests let a live account in (rule 1)"; fi
chk "no Keychain (rule 21)" 'import +([a-z]+ +)?Security|"Security"|SecItem[A-Z]|SecKey[A-Z]|SecKeychain|SecCertificate|SecIdentity|SecPKCS12|kSec[A-Z]|URLCredentialStorage' Sources Tests Package.swift
chk "no storyboard or xib (rule 14)" '\.(storyboard|xib)"' Package.swift
chk "system fonts only from KeelTypography (rule 14)" 'NSFont\.([a-zA-Z]*[sS]ystemFont|preferredFont|userFont|userFixedPitchFont)' --exclude=KeelTypography.swift Sources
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
n=$(python3 - <<'PY'
import glob, os, re
word = re.compile(r"\b(CanonicalMarket|BarGenerator|ChainAndBookGenerator|NewsAndScannerDataset|mockDayOffset|canonicalMockToday|SimulatedBroker|DemoContent)\b|import KeelSimulate")
late = dict(l.rstrip("\n").split("\t") for l in open("docs/dev/sample-exceptions.tsv", encoding="utf8") if "\t" in l)
for f in sorted(glob.glob("Sources/KeelCore/**/*.swift", recursive=True) + glob.glob("Sources/KeelApp/**/*.swift", recursive=True)):
    if f.endswith(("Snapshots.swift", "/SnapshotHarness.swift", "/AppDelegate.swift")): continue
    if f in late and not os.path.exists(f"docs/dev/reports/{late[f]}.md"): continue
    for i, l in enumerate(open(f, encoding="utf8"), 1):
        if word.search(l): print(f"{f}:{i}")
PY
)
if [ -n "$n" ]; then echo "FAIL the interface names the invented market (rule 12, sample-exceptions.tsv): $(print -r -- "$n" | wc -l | tr -d ' ')"; print -r -- "$n" | head -5; fail=1; else echo "ok   the interface asks only the broker (rule 12)"; fi
chk "no default value names the sample day (rule 12)" '= *(TestClock\.canonicalNow|\.canonicalMockToday|TradeDate\.canonicalMockToday)' --exclude=Clock.swift Sources/KeelDomain Sources/KeelStorage Sources/KeelCore Sources/KeelUI Sources/KeelApp
chk "the time comes from KeelClock (rule 12)" '(^|[^a-zA-Z.`])Date\(\)|Date\.now' --exclude=Clock.swift Sources
n=$(cd Sources/KeelCore/Resources && ls -d *.lproj | tr '\n' ' ')
if [ "$n" != "en.lproj zh-Hans.lproj " ]; then echo "FAIL only English and Simplified Chinese (rule 16): $n"; fail=1; else echo "ok   English and Simplified Chinese only (rule 16)"; fi
chk "none of the languages that are gone (rule 16)" '\.(hindi|spanish|french|arabic|bengali)\b' Sources Tests
[ -f docs/dev/reports/A23.md ] && chk "no mirrored layout (rule 16)" 'rightToLeft|RightToLeft|isRTL|isMirrored|[lL]ayoutDirection' Sources Tests
[ -f docs/dev/reports/A23.md ] && chk "no known issue is left (rule 19)" 'withKnownIssue' Tests
exit $fail
