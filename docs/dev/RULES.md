# Keel development: rules for the coding agent

Keel is a native macOS trading client for US stocks, ETFs and their listed options, working through IB Gateway. Its design exists as clickable mockups and specifications; `docs/README.md` is the index. You write the code. A coordinator checks every task before the next one starts.

1. **Never connect to IB Gateway or TWS.** Never open a socket to port 4001, 4002, 7496 or 7497 or to any real host, never place an order, never sign in anywhere. Every test and every run uses the in-memory mock transport. The real socket transport may be written, but no test, script or run may open it.
2. **AppKit, not SwiftUI** (the owner's decision, 2026-12-21). UIKit only if an iPhone or iPad target is ever added. No `import SwiftUI` anywhere.
3. **The IB Gateway client is our own code**, written in Swift from IB's current API documentation and from the official TWS API source in `reference/ib-api-1054.01/` (read `reference/README.md`; Java in `source/javaclient/com/ib/client/`, Python in `source/pythonclient/ibapi/`). That source is licensed under the GNU GPL: read it only to learn the wire protocol (message ids, field order, types, version gates) and write our own implementation. Never copy or translate its code, comments or structure, never execute anything in `reference/`, never change it. No third-party IB library and no third-party package at all unless the coordinator agrees.
4. **Scope:** US stocks, ETFs and their listed options. No futures, forex, bonds, crypto, funds, multi-currency.
5. **Trading hours** only from `design/docs/HOURS-SPEC.md`. Never assume 9:30 to 16:00.
6. **Behaviour comes from the documents**: `design/docs/FEATURE-SPEC.md`, `IB-INTERFACES.md`, `HOURS-SPEC.md`, `LOCK-SPEC.md`, and `design/r13/*.md` (order types, order window, alerts, lock screen, preview panel). Where a document is silent or two disagree, do not guess: write it under Questions in your report.
7. **Stay inside this repository.** Read nothing and write nothing outside it. `docs/` and `design/` are the record: read them, change only `docs/dev/`. Do not open `design/project/*.dc.html` (built boards, megabytes each); the readable mockup source is under `design/kit/`.
8. **No git commit, no push, no installs, no downloads, no accepting of agreements.**
9. **Swift 6.4, macOS 27, Swift Package Manager**, strict concurrency, no warnings, no force unwraps outside tests. Names and comments in US English.
10. **Every task ends** with `swift build` and `swift test` passing and a report `docs/dev/reports/<task>.md`: what was built, the public interface, the tests, what is not done, Questions. Say plainly what fails or was skipped.
11. **No personal data anywhere:** no names, mail addresses, account numbers or keys. Test accounts look like `DU0000000`.

## Added 2026-12-21 for the full implementation

12. **The app never talks to IB code directly.** Everything above the broker boundary (KeelCore, KeelApp) uses one broker protocol. `SimulatedBroker` is the only implementation the app is built with in this run. KeelCore and KeelApp never import KeelWire or KeelIB.
13. **No networking code in this run.** No `import Network`, `NWConnection`, `URLSession`, sockets or `CFStream` anywhere under `Sources/`. The IB client is written against the transport protocol and tested with in-memory bytes only; the socket transport is not written yet.
14. **Interface code is programmatic AppKit**: no storyboards, no xib files, no SwiftUI, no third-party interface code. Charts are drawn by Keel itself (Core Graphics or layers). Liquid Glass follows `design/docs/LIQUID-GLASS-RULES.md`; where that conflicts with the mockup or an owner decision, the owner decision wins: say so in the report.
15. **Nothing shows up on the owner's screen while you work.** Never launch the app with a window, never play a sound, never post or request a system notification, never touch the Keychain, Touch ID or the user's Library folder from tests or from snapshot mode. Tests and snapshot mode use a temporary folder and the test clock. Look at the interface only through tests and `scripts/snapshot.sh`.
16. **Every string the user sees is localizable** in English (the base), Simplified Chinese, Hindi, Spanish, French, Arabic and Bengali, and must load in a `swift build` product (no step that only Xcode performs). Arabic lays out right to left.
17. **Keep to the mockup.** `design/mockup-src/` is the approved design: wording, order of controls, sizes, colours and behaviour come from it and from the documents. Do not invent features and do not drop any. No toasts: feedback appears in place, as in the mockup.
