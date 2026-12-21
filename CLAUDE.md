# Keel: standing rules for an assistant working in this repository

Read `docs/STATUS.md` and `docs/DECISIONS.md` before doing anything. `docs/README.md` is the index of everything else.

Rules 1 to 6 and 10 to 13 come from the owner; `docs/DECISIONS.md` has the owner's words and dates, and marks where a rule is the assistant's reading of them. Rules 7 to 9 are the project's safety and working rules.

1. **Development has started (owner, 2026-12-21).** All code is written by `agy` (the Antigravity command-line agent) with the Gemini Carbon model; the assistant coordinates and accepts the work and uses its own model as little as possible. `docs/dev/README.md` says how. The owner, later that day: "Organize it yourself and build all the features, except the hookup to IB Gateway": every feature is built, the interface included, on simulated data, without further questions; only the hookup to IB Gateway is left out. Design changes still go into the prototype on the design canvas first (`docs/CANVAS.md`) and are shown early, page by page: on 2026-12-14 the owner had waited many hours without seeing one.
2. **Stocks and options only.** US stocks, ETFs and their listed options. No futures, forex, bonds, crypto, funds or multi-currency features, anywhere.
3. **IB Gateway only, and used fully.** Every feature must be buildable on IB Gateway's API plus what Keel computes or stores itself. `design/docs/IB-INTERFACES.md` is the reference; its section 7 lists what is still untested.
4. **New designs keep the approved features** (`design/docs/FEATURE-SPEC.md`) and change only layout and interaction. Read `docs/HISTORY.md` before proposing a direction: several were turned down.
5. **Trading hours** come from `design/docs/HOURS-SPEC.md`, nowhere else. Never assume 9:30 to 16:00.
6. **Apple's official style means macOS 27** (`design/docs/LIQUID-GLASS-RULES.md`). Where it conflicts with a decision of the owner, the owner's decision wins; say so instead of resolving it silently.
7. **Tape** (`~/GitHub/tape`) is a read-only reference that changes quickly. Read its git log and its `docs/` again at the start of a session. Never write, install, build or run tests there: its live tests talk to a real Gateway.
8. **Never** place an order, sign in to a brokerage account or connect to a Gateway.
9. **Report honestly.** The owner writes in Chinese: answer in Chinese. Say what was checked and what was not, and on which evidence (a local render, a document, or nothing).
10. **Keep the record current.** At a milestone, update `docs/STATUS.md` and run the copy described in `docs/CANVAS.md` section 7.
11. **AppKit, not SwiftUI.** The owner, 2026-12-21: "use UIKit, AppKit, not SwiftUI". UIKit only if an iPhone or iPad target is ever added (the assistant's reading).
12. **The IB Gateway client is Keel's own code**, written from IB's current documentation or the official API source, with no third-party IB library. For now it is tested only against Keel's own mock gateway: the owner said not to connect to IB Gateway for tests yet, and rule 8 stands.
13. **Git.** The owner, 2026-12-21: "Initialize the git repository, follow Conventional Commits, everything in English". Commits follow Conventional Commits and everything in the repository is written in English (the owner's words are quoted in translation). One branch, `main`, kept clean (the owner: "put everything on main", "Just keep the single branch main clean"). The driver commits a milestone when its check passes; the assistant accepts afterwards and has faults repaired in later commits; agy does not commit. `reference/` is never committed.
