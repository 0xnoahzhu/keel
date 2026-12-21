# Report PLAN2

## What Changed
1. **Architecture & broker boundary (`docs/dev/PLAN.md` §1):** Introduced `KeelBroker` (and `BrokerSimulationControl`) in `KeelDomain` as the single market, account, chain, news, scanner, search, hours, what-if, and order protocol. `KeelCore` and `KeelApp` never import `KeelWire` or `KeelIB` (Rule 12). Removed `KeelSocket` so zero `Network`/socket code exists anywhere in `Sources` or `Tests` (Rule 13).
2. **Simulated-first execution order (`docs/dev/PLAN.md` §2, `docs/dev/milestones.tsv`):**
   - Kept `T01`–`T04` subsections verbatim in `PLAN.md` and omitted them from `milestones.tsv`.
   - Kept `T05` and `T07` scopes intact (adding explicit read lists and Rule 15 temp-dir guarantees); updated `T06` for `r13/ALERTS2.md` (`1180 × 744` 33-kind catalog + 5-day 1h backtester) and `T08` for `r13/LOCK-SYMBOLS.md` (Settings-only editing of Lock Screen Stocks).
   - Added `T13`–`T19` (`logic`): `KeelSimulate` (`keel-data.js` + `KD-FIX` + 35 lock symbols + `SimulatedBroker`), `Bundle.module` 7-language localization incl. Arabic RTL (Rule 16), silent-in-test `SystemEffects` protocols (Rule 15), `@MainActor KeelStore`, `ReplayEngine`, and view models for every page, all 11 `PANEL.md` Peek kinds, `1040 × 680` Order Window, Option Chain/Strategies, `New Alert`, Notifications, 6-pane Settings, and Lock cover.
   - Added `A01`–`A11` (`ui`): programmatic AppKit shell, headless `scripts/snapshot.sh` (1440×900 Light/Dark PNGs), `scripts/make-app.sh`, `docs/dev/snapshots.tsv`, every mockup surface, 7-language/RTL + Accessibility + whole-app consistency pass (`A10`), and final `build/Keel.app` packaging (`A11`).
   - Moved the IB block (`T09`–`T12` + `T20` `IBBroker`, `ib`) to the very end so `run.sh` runs its pre-IB audit across the complete app first; `MockGateway` exists strictly to test `KeelWire`/`KeelIB`/`IBBroker`.
3. **Exhaustive mapping (`PLAN.md` §3):** Mapped every section of `FEATURE-SPEC.md`, every `design/r13/` doc, and every file/part of `design/mockup-src/` and `design/icon/` to milestones.

## What Could Not Be Decided
1. **Exact IB wire numbers (`T09`–`T10`):** Numeric outbound/inbound IDs (`100..108`), `MIN_SERVER_VER_*` constants, and `.proto` field tags cannot be finalized from public web docs alone and must be confirmed read-only against `reference/` when `T09`–`T10` execute (Rule 3).
2. **Live TCP `IBTransport` placement (Rule 13):** Rule 13 forbids socket/network APIs anywhere in `Sources`, so the plan ends at `IBBroker` over `IBTransport`; how/when to add the live TCP `IBTransport` adapter remains for the owner after automated development finishes.
3. **Undocumented IB Gateway 10.53 edge semantics (`IB-INTERFACES.md` §7):** Offset sign conventions for `SNAP MID`/`SNAP MKT` and live `TRAIL MIT` encoding are fixed deterministically in `SimulatedBroker`/`OrderValidator` following `ORDER-WINDOW-TYPES.md`, pending live Gateway verification by the owner.
