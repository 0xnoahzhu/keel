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
chk "socket networking code only in SocketTransport.swift (rule 13)" 'import +Network|NWConnection|NWListener|CFStream|getaddrinfo|[^a-zA-Z.]socket\(' --exclude=SocketTransport.swift Sources
chk "URLSession only in ReleaseTransport.swift (rule 13)" 'URLSession' --exclude=ReleaseTransport.swift Sources
# H01 & A192: the lock on what leaves. One socket, one release transport, and one listener.
n=$(ls Sources/**/SocketTransport.swift Sources/**/ReleaseTransport.swift Tests/**/SocketListener.swift 2>/dev/null | tr '\n' ' ')
if [ "$n" != "Sources/KeelGateway/ReleaseTransport.swift Sources/KeelGateway/SocketTransport.swift Tests/KeelRehearsalKit/SocketListener.swift " ]; then echo "FAIL one socket, one release transport, and one listener (rule 13): $n"; fail=1; else echo "ok   one socket, one release transport, and one listener (rule 13)"; fi
n=$(python3 - <<'PY'
import re
path = "Sources/KeelGateway/ReleaseTransport.swift"
text = open(path, encoding="utf8").read()
allowed = {"api.github.com", "github.com", "githubusercontent.com", ".githubusercontent.com"}
bad = []
# Check URLs and bare host/IP literals anywhere in the file (comments and code alike).
for i, line in enumerate(text.splitlines(), 1):
    for m in re.finditer(r'(?i)\bhttps?://([^\s/"\'\)\]\}>,]+)', line):
        scheme = m.group(0).split("://", 1)[0].lower()
        host = m.group(1).split(":", 1)[0].lower()
        if scheme != "https" or (host not in allowed and not host.endswith(".githubusercontent.com")):
            bad.append(f"{path}:{i}: disallowed URL {m.group(0)}")
    for m in re.finditer(r'(?i)(?<![0-9.])\d{1,3}(?:\.\d{1,3}){3}(?![0-9.])|\blocalhost\b|::1', line):
        bad.append(f"{path}:{i}: disallowed host literal {m.group(0)}")
    for m in re.finditer(r'"((?:[^"\\]|\\.)*)"', line):
        s = m.group(1)
        for hm in re.finditer(r'(?i)(?:^|[\s/@])(\.?[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+)', s):
            cand = hm.group(1).lower()
            if cand not in allowed and not cand.endswith(".githubusercontent.com"):
                bad.append(f"{path}:{i}: disallowed host in string {cand}")
for item in bad[:10]:
    print(item)
PY
)
if [ -n "$n" ]; then echo "FAIL ReleaseTransport.swift names only allowed GitHub hosts (rule 13)"; print -r -- "$n"; fail=1; else echo "ok   ReleaseTransport.swift names only allowed GitHub hosts (rule 13)"; fi
chk "nothing is written to a transport past the lock (rule 1)" '[tT]ransport[a-zA-Z]*[?!]?\.send|\.sendFrame|\.sendMessage|\.sendEvent|@testable +import' --exclude=IBFrameCodec.swift --exclude=IBMessageCodec.swift Sources/KeelWire Sources/KeelIB Sources/KeelGateway
chk "the app knows no code of IB but GatewayMarket (rule 12)" 'import +(KeelWire|KeelIB|KeelMock)' Sources/KeelCore Sources/KeelUI Sources/KeelApp
n=$(grep -rnE 'lock[?!]?\.open\(\)' Sources | grep -v '^Sources/KeelIB/IBClient.swift:'; grep -rnE 'admitsLiveAccounts' Sources | grep -vE '^Sources/KeelIB/IBClient.swift:[0-9]+:( *package var admitsLiveAccounts = false$|.*configuration\.admitsLiveAccounts \|\|)|^Sources/KeelGateway/GatewayMarket.swift:[0-9]+: *session\.admitsLiveAccounts = !isForced && rehearsal == nil$')
if [ -n "$n" ]; then echo "FAIL only IBClient opens the lock, and only the owner's own run and tests let a live account in (rule 1)"; print -r -- "$n" | head -5; fail=1; else echo "ok   only IBClient opens the lock, and only the owner's own run and tests let a live account in (rule 1)"; fi
# A118: a run that may send although the hidden hand opened it gets in with the invented accounts only. One line says so, and only for a rehearsal.
n=$(grep -rnE 'onlyAccounts' Sources | grep -vE '^Sources/KeelIB/IBClient.swift:[0-9]+: *(package var onlyAccounts: \[String\]\?$|if let only = configuration\.onlyAccounts [{])|^Sources/KeelGateway/GatewayMarket.swift:[0-9]+: *if rehearsal\?\.maySend == true [{] session\.onlyAccounts = Rehearsal\.accounts [}]$'; grep -rnE 'Rehearsal\(' Sources | grep -vE '^Sources/KeelApp/AppDelegate.swift:[0-9]+:.*Rehearsal\(environment: environment\)')
if [ -n "$n" ]; then echo "FAIL the invented accounts count only in a rehearsal of the hidden hand (rule 1)"; print -r -- "$n" | head -5; fail=1; else echo "ok   the invented accounts count only in a rehearsal of the hidden hand (rule 1)"; fi
# A193: one file may ask macOS about code signatures, and about nothing else of Security: no key, no item, no identity, no certificate.
keychain='"Security"|SecItem|SecKey|SecKeychain|SecAccess|SecACL|SecCertificate|SecIdentity|SecTrust|SecPKCS12|SecImport|SecExport|kSecClass|kSecAttr|kSecMatch|kSecReturn|kSecValue|kSecUse|URLCredentialStorage'
chk "no Keychain (rule 21)" "import +([a-z]+ +)?Security|kSec[A-Z]|$keychain" --exclude=CodeProof.swift Sources Tests Package.swift
chk "no Keychain in CodeProof.swift either (rule 21)" "$keychain" Sources/KeelUpdate/CodeProof.swift
n=$(find Sources Tests -name CodeProof.swift | grep -vx 'Sources/KeelUpdate/CodeProof.swift'; grep -noE '\bk?Sec[A-Z][A-Za-z]*' Sources/KeelUpdate/CodeProof.swift | grep -vE ':(Security|Sec(Code|StaticCode|Requirement|CSFlags)[A-Za-z]*|kSec(CS|CodeInfo|GuestAttribute)[A-Za-z]*)$')
if [ -n "$n" ]; then echo "FAIL CodeProof.swift only proves signatures (rule 21)"; print -r -- "$n" | head -5; fail=1; else echo "ok   CodeProof.swift only proves signatures (rule 21)"; fi
# A join of two steps can leave the marks of a conflict in a file. In a language file the reader skips every text between them without a word.
n=$(git grep --untracked -nE '^(<<<<<<<|=======|>>>>>>>|[|]{7})( |$)' -- Sources Tests docs/dev Package.swift | head -5)
if [ -n "$n" ]; then echo "FAIL no mark of a conflict is left"; print -r -- "$n"; fail=1; else echo "ok   no mark of a conflict is left"; fi
n=$(python3 - <<'PY'
import json, re, subprocess
keys = {}
for lang in ("en", "zh-Hans"):
    path = f"Sources/KeelCore/Resources/{lang}.lproj/Localizable.strings"
    written = re.findall(r'^"((?:[^"\\]|\\.)+)"\s*=', open(path, encoding="utf8").read(), re.M)
    twice = sorted({k for k in written if written.count(k) > 1}) if len(set(written)) != len(written) else []
    read = json.loads(subprocess.run(["plutil", "-convert", "json", "-o", "-", path], capture_output=True, text=True).stdout or "{}")
    for k in twice[:5]: print(f"{lang}: {k} stands twice")
    lost = [k for k in written if k not in read]
    if lost: print(f"{lang}: {len(lost)} texts are not read, the first one is {lost[0]}")
    keys[lang] = set(written)
for k in sorted(keys["en"] ^ keys["zh-Hans"])[:5]: print(f"{k} stands in one language only")
PY
)
if [ -n "$n" ]; then echo "FAIL every text stands once and is read, in both languages (rule 16)"; print -r -- "$n" | head -8; fail=1; else echo "ok   every text stands once and is read, in both languages (rule 16)"; fi
# A194: every icon is one of the prototype's (KeelIcon). Menus, panels and windows of macOS bring their own signs and need no name here.
n=$(python3 - <<'PY'
import glob, re
listed = {tuple(l.rstrip("\n").split("\t")[:2]) for l in open("docs/dev/symbol-exceptions.tsv", encoding="utf8") if "\t" in l and not l.startswith("#")}
call = re.compile(r"systemSymbolName|NSImage\(\s*symbolName|systemImage")
# A text that is the name of a symbol: one of the words that only symbols have, or words joined by points of which each is one of theirs.
alone = {"checkmark", "xmark", "magnifyingglass", "gearshape", "exclamationmark", "questionmark", "ellipsis", "trash", "briefcase", "paperplane"}
words = set("""arrow arrowshape arrowtriangle bell bolt book bookmark briefcase calendar chart chevron checkmark circle circlepath clock clockwise compact
    counterclockwise cpu crop doc dollarsign down ellipsis envelope exclamationmark eye eyeglasses fill flag folder forward backward gear gearshape globe grid
    hand handle heart house info keyboard left leading line lines link list bullet lock magnifyingglass minus moon network octagon open pause pencil person
    pin play plus power questionmark rectangle right trailing shield sidebar slash slider horizontal vertical sparkles split square star stop sun switch
    tag text on to triangle trash tray turn uptrend up wave waveform wifi window xaxis xmark badge and 2x2 3x3 1 2 3""".split())
found = set()
for f in sorted(glob.glob("Sources/KeelUI/**/*.swift", recursive=True) + glob.glob("Sources/KeelApp/**/*.swift", recursive=True)):
    for i, l in enumerate(open(f, encoding="utf8"), 1):
        if l.lstrip().startswith("//"): continue
        hits = set(call.findall(l))
        for s in re.findall(r'"([a-z][a-z0-9.]*)"', l):
            parts = s.split(".")
            if s in {"grid.chart", "lock.pin"}: continue  # what the keyboard goes to on Charts, and a text of the lock screen
            if s in alone or (len(parts) > 1 and all(p in words for p in parts)): hits.add(s)
        for h in sorted(hits):
            if (f, h) in listed: found.add((f, h))
            else: print(f"{f}:{i}: {h}")
for f, h in sorted(listed - found): print(f"docs/dev/symbol-exceptions.tsv: {f} no longer names {h}")
PY
)
if [ -n "$n" ]; then echo "FAIL every icon comes from KeelIcon, none from Apple's symbols (symbol-exceptions.tsv): $(print -r -- "$n" | wc -l | tr -d ' ')"; print -r -- "$n" | head -8; fail=1; else echo "ok   every icon comes from KeelIcon, none from Apple's symbols"; fi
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
# A74: the date of a candle, a fill or an alert comes from its time. The three files that define the numbers of the sample day are the exception.
chk "nothing outside the simulated market counts days from its day (rule 12)" 'mockDayOffset|canonicalMockToday' --exclude=TradeDate.swift --exclude=BrokerModels.swift --exclude=Clock.swift Sources/KeelDomain Sources/KeelStorage Sources/KeelCore Sources/KeelUI Sources/KeelApp Sources/KeelIB Sources/KeelGateway
chk "no default value names the sample day (rule 12)" '= *(TestClock\.canonicalNow|\.canonicalMockToday|TradeDate\.canonicalMockToday)' --exclude=Clock.swift Sources/KeelDomain Sources/KeelStorage Sources/KeelCore Sources/KeelUI Sources/KeelApp
chk "the time comes from KeelClock (rule 12)" '(^|[^a-zA-Z.`])Date\(\)|Date\.now' --exclude=Clock.swift Sources
# H03: nothing of a real account or a real network stands in the repository, which is public, and the app has no way to a Gateway of its own.
chk "no networking and no code of IB in the store and the app (rules 12, 13)" 'import +([a-z]+ +)?(KeelIB|KeelWire|KeelMock|Network)([^A-Za-z]|$)' Sources/KeelCore Sources/KeelUI Sources/KeelApp
n=$(git ls-files -z --cached --others --exclude-standard | python3 -c '
import re, sys
# The invented account numbers. Another one of a test takes one of these, or zeros with at most two other digits at the end.
invented = set("""U0001234 U0007306 U1234567 U1234821 U7651234 U7654321 U7654322 DU0000100 DU0000101 DU1234567 DU555000 DU5550001 DU5550002
    DU7000000 DU7000001 DU7654321 DU7654322 DU7654323 DU7659876 DU7744110 DF1234567 DF7654322 F1234567 I1234567""".split())
account = re.compile(r"(?<![A-Za-z0-9#])(?:D[UFI]?|[UFI])[0-9]{5,9}(?![A-Za-z0-9])")
zeros = re.compile(r"[A-Z]+0{4,}[0-9]{0,2}")
# Addresses of private networks. A new one of a test or a document comes from the range for examples, 192.0.2.0 to 192.0.2.255.
examples = {"10.0.0.7", "10.11.12.13", "192.168.1.23"}
private = re.compile(r"(?<![0-9.])(?:10\.[0-9]{1,3}|192\.168|172\.(?:1[6-9]|2[0-9]|3[01])|169\.254|100\.(?:6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7]))\.[0-9]{1,3}\.[0-9]{1,3}(?![0-9.])")
for f in filter(None, sys.stdin.read().split("\0")):
    try: lines = open(f, encoding="utf8").read().split("\n")
    except (OSError, UnicodeDecodeError): continue
    for i, l in enumerate(lines, 1):
        # The place and not the number: this output is read by many.
        if any(a not in invented and not zeros.fullmatch(a) for a in account.findall(l)): print(f"{f}:{i}: an account number")
        if any(a not in examples for a in private.findall(l)): print(f"{f}:{i}: an address of a private network")
')
if [ -n "$n" ]; then echo "FAIL no real account number and no address (rule 11): $(print -r -- "$n" | wc -l | tr -d ' ')"; print -r -- "$n" | head -5; fail=1; else echo "ok   no real account number and no address (rule 11)"; fi
n=$(cd Sources/KeelCore/Resources && ls -d *.lproj | tr '\n' ' ')
if [ "$n" != "en.lproj zh-Hans.lproj " ]; then echo "FAIL only English and Simplified Chinese (rule 16): $n"; fail=1; else echo "ok   English and Simplified Chinese only (rule 16)"; fi
n=$(python3 - <<'PY'
import glob, re
entry = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"', re.M)
keys = {}
for f in sorted(glob.glob("Sources/KeelCore/Resources/*.lproj/Localizable.strings")):
    found = entry.findall(open(f, encoding="utf8").read())
    keys[f] = set(found)
    for k in sorted({k for k in found if found.count(k) > 1}): print(f"{f}: {k} stands twice")
every = set.intersection(*keys.values())
for f, own in keys.items():
    for k in sorted(own - every): print(f"{f}: {k} is missing in another language")
used = re.compile(r'(?:localizer|loc|self\.localizer)\??\.(?:string|slotted|plural)\(\s*"([A-Za-z][A-Za-z0-9_.-]*\.[A-Za-z0-9_.-]+)"')
for f in sorted(glob.glob("Sources/**/*.swift", recursive=True)):
    for k in used.findall(open(f, encoding="utf8").read()):
        if k not in every: print(f"{f}: {k} is in no language file")
PY
)
if [ -n "$n" ]; then echo "FAIL every text once, in both languages (rule 16): $(print -r -- "$n" | wc -l | tr -d ' ')"; print -r -- "$n" | head -8; fail=1; else echo "ok   every text once, in both languages (rule 16)"; fi
chk "none of the languages that are gone (rule 16)" '\.(hindi|spanish|french|arabic|bengali)\b' Sources Tests
[ -f docs/dev/reports/A23.md ] && chk "no mirrored layout (rule 16)" 'rightToLeft|RightToLeft|isRTL|isMirrored|[lL]ayoutDirection' Sources Tests
[ -f docs/dev/reports/A23.md ] && chk "no known issue is left (rule 19)" 'withKnownIssue' Tests
exit $fail
