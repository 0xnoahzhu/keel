# Keel Development Plan

Native macOS 27 trading client for US stocks, ETFs, and their listed options (plus view-only US indices), built with Swift 6.4, Swift Package Manager, and programmatic AppKit (no SwiftUI, no `.xib`/`.storyboard`, no third-party packages, no socket or network code in `Sources` or `Tests`). Every feature and the complete AppKit interface are built and verified first on deterministic simulated data (`SimulatedBroker`); the clean-room IB Gateway wire client and `IBBroker` adapter form the final block, and nothing above the broker boundary depends on them.

---

## 1. Architecture

### 1.1 Swift Package Manager Targets
`Package.swift` uses `swift-tools-version: 6.4`, targets `.macOS("27.0")`, enables Swift 6 strict concurrency across every target, and declares zero external `.package` dependencies (Rules 1, 2, 12–17).

| Target | Kind | Depends On | System Frameworks | Purpose |
|---|---|---|---|---|
| `KeelDomain` | Library | — | `Foundation` | Immutable `Sendable` entities (`Contract`, `Quote`, `Bar`, `Order`, `Position`, `AccountFigures`, `AlertRule`, `Watchlist`, `NotificationItem`), trading hours, 18+10 order types & review math, chart geometry, indicators, patterns, option strategy math, portfolio/what-if/risk alerts, `KeelClock`, and the single `KeelBroker` protocol. |
| `KeelStorage` | Library | `KeelDomain` | `Foundation`, `CryptoKit`, `LocalAuthentication` | Configurable-root `DiskStore` (watchlists, 6-pane settings, 90-day notifications, daily fill/cancel ledgers, IB Flex XML/CSV importer, contract/bar caches, per-area `UndoStack`) and `LockManager` (salted PIN via `SecretStore`, exponential lockout, `BiometricAuth`, `Reset Keel`, `LockSymbolList`). |
| `KeelSimulate` | Library | `KeelDomain` | `Foundation` | Deterministic port of `keel-data.js` (`DATA-KIT` v1.1 + `KD-FIX` + 35 `LOCK-SYMBOLS` stocks/ETFs, account `DU0000000`) and in-memory `SimulatedBroker` actor playing the 24-hour trading day on `KeelClock` with order matching, partial fills, rejections, budget telemetry, and connection outages. |
| `KeelCore` | Library | `KeelDomain`, `KeelStorage`, `KeelSimulate` | `Foundation` (+ bundled `.lproj` resources) | Testable without AppKit and with zero `KeelWire`/`KeelIB` imports (Rule 12): `@MainActor KeelStore`, `ReplayEngine`, `CommandRouter` (menus & shortcuts), `Localizer` for the two languages (Rule 16), `AccessibilityLabels`, silent-in-test `SystemEffects` protocols (Rule 15), and view models for every page, panel, sheet, popover, and window. |
| `KeelUI` | Library | `KeelDomain`, `KeelCore` | `AppKit`, `QuartzCore` | Written once for every interface step (`A13`, `A12`): theme tokens, controls, the table, dragging into order, menus, popovers and sheets, the chart canvas, drawing without a window. No state of the app, no wording of its own. |
| `KeelApp` | Executable | `KeelDomain`, `KeelStorage`, `KeelSimulate`, `KeelCore`, `KeelUI` | `AppKit`, `QuartzCore`, `UserNotifications` | Thin programmatic AppKit layer (zero `KeelWire`/`KeelIB` imports, Rule 12; zero `.xib`/`.storyboard`, Rule 14): macOS 27 Liquid Glass window/toolbar/sidebar/menus over opaque Graphite tables, Core Graphics charts, Peek panel, Order Window, New Alert Window, Option Chain, Settings, Lock cover, and headless `--snapshot <folder>` renderer. |
| `KeelWire` | Library | `KeelDomain` | `Foundation` | Built in the IB block (`T09`–`T10`): `IBTransport` byte-stream protocol, `v100+` length-prefix framing, classic NUL codec, zero-dependency binary Protobuf codec, `IBServerVersion`, and typed `IBRequest`/`IBEvent` schemas. Zero `Network`/socket code (Rule 13). |
| `KeelIB` | Library | `KeelDomain`, `KeelWire` | `Foundation` | Built in the IB block (`T11`, `T20`): `IBClient` actor (handshake, 30 s heartbeat, pacing queues, 95/100 shared line budget, error classifier, reconnect replay) and `IBBroker` conforming to `KeelBroker`. Zero `Network`/socket code (Rule 13). |
| `KeelMock` | Library | `KeelDomain`, `KeelWire` | `Foundation` | Built in the IB block (`T09`, `T12`): paired in-memory `MockTransport` pipes and wire-level `MockGateway` actor speaking real `KeelWire` frames solely to test `KeelWire`, `KeelIB`, and `IBBroker`. |
| `*Tests` | Tests | Respective target | `Foundation`, `Testing` | `KeelDomainTests`, `KeelStorageTests`, `KeelSimulateTests`, `KeelCoreTests`, and (in the IB block) `KeelWireTests`, `KeelIBTests`. Never open windows, play sounds, or touch `~/Library`, Keychain, Touch ID, Notification Center, or sockets (Rules 4, 13, 15). |

### 1.2 The Single Broker Protocol (`KeelBroker`) and `SimulatedBroker`
Everything above the broker boundary reaches market, account, and order state exclusively through `KeelBroker` in `KeelDomain`:
```swift
public protocol KeelBroker: Sendable {
    func connect() async throws
    func disconnect() async
    func events() -> AsyncStream<BrokerEvent> // connection/outage recovery, account/PnL, positions, orders/fills, quotes, depth, prints, live bars, option ticks, headlines, bulletins, budget

    func connectionState() async -> BrokerConnectionState // connected(accountId, paper/live, serverVersion, readOnly, farms) | reconnecting(lostAt, attempt) | disconnected
    func gatewayInfo() async -> GatewayInfoSnapshot       // read-only Connection pane metadata & active BrokerDataBudget meters
    func accountFigures() async -> AccountFigures         // 18 figures + asOf timestamp + live daily/unrealized/realized P&L
    func positions() async -> [Position]                  // stocks, ETFs, options with live P&L and per-contract greeks
    func openOrders() async -> [Order]                    // working, held, pending-cancel, and foreign-clientId orders
    func completedOrders() async -> [Order]               // today's filled and cancelled IB orders
    func executions(lastNDays: Int) async -> [OrderExecution] // fills with commission reports, liquidation & pending-revision flags
    func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot?

    func subscribeQuotes(_ contracts: [Contract]) async
    func unsubscribeQuotes(_ contracts: [Contract]) async
    func subscribeDepth(_ contract: Contract, rows: Int) async
    func unsubscribeDepth(_ contract: Contract) async
    func subscribeTimeAndSales(_ contract: Contract) async
    func unsubscribeTimeAndSales(_ contract: Contract) async

    func bars(contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool) async throws -> [Bar]
    func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket]
    func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec]
    func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot
    func calculateOptionModel(contract: Contract, optionPrice: Double?, impliedVol: Double?, spot: Double) async throws -> OptionModelQuote

    func newsProviders() async -> [NewsProvider]
    func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline]
    func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody
    func bulletins() async -> [ExchangeBulletin]
    func scannerDescriptors() async -> [ScannerDescriptor]
    func runScanner(code: String, limit: Int) async throws -> [ScannerRow]
    func searchSymbols(query: String) async throws -> [SymbolSearchMatch]
    func contractMetadata(for contract: Contract) async throws -> ContractMetadata // hours, liquidHours, PriceIncrement rule, orderTypes, fundamentals, ineligibility

    func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview // margins, OutsideRTH, commission range, 10378 refusal, 360 estimate fallback
    func placeOrder(_ request: BrokerOrderRequest) async throws -> Order                // 18 stock + 10 option types, parent/OCA brackets, BAG combos, conditions
    func modifyOrder(id: String, patch: BrokerOrderPatch) async throws -> Order
    func cancelOrder(id: String) async throws
    func cancelAllOrders() async throws
    func exerciseOption(_ request: OptionExerciseRequest) async throws
}
```
- **`SimulatedBroker` (`KeelSimulate`):** Implements `KeelBroker` (and `BrokerSimulationControl` for the `Simulate` menu: `stepTick()`, `setHoldPrices(_:)`, `setConnectionUp(_:)`, `setReadOnly(_:)`, `resetToCanonicalMoment()`) in memory over `KeelClock`. Starts at `Fri Dec 4 2026, 1:52 PM ET` (`minute = 832`, account `DU0000000`), ticks quotes/depth/prints/greeks, fills/partially-fills/ratchets/rejects/cancels orders, enforces `10378` (`Early + Day`) and `321` (Read-Only), and replays missed bars/fills when reconnecting after a simulated outage.
- **`IBBroker` (`KeelIB`, built in `T20`):** Implements `KeelBroker` on top of `IBClient`. `MockGateway` in `KeelMock` exists strictly to test `KeelWire`, `KeelIB`, and `IBBroker` over `MockTransport`.

### 1.3 Testable View Models in `KeelCore`, Localization, and Side-Effect Isolation
- **View models before views:** Every screen, panel, popover, and sheet has a deterministic state & presentation struct in `KeelCore` (formatted strings, tone semantic tags, disabled reasons, command closures/IDs, keyboard shortcut routing, and `Escape` stack) tested in `KeelCoreTests` without `AppKit`.
- **Two languages in `swift build` (Rule 16):** `KeelCore` bundles `.lproj/Localizable.strings` (copied/processed via `Package.swift` `resources` and read through `Bundle.module`) for English (`en`, base) and Simplified Chinese (`zh-Hans`), requiring no Xcode-only `.xcstrings` build step. Until 2026-12-22 there were five more; the owner had them taken out.
- **Silent tests and snapshots (Rule 15):** Audio chimes (`SoundOutput`), macOS notifications (`UserNotifier`), the files of the lock (`SecretStore`), Touch ID (`BiometricAuth`), and disk paths (`DiskStore` root URL) sit behind `Sendable` protocols. Tests and `--snapshot` inject silent in-memory/temp-dir implementations so runs never open a visible window, play audio, post to Notification Center, prompt Touch ID/Keychain, or touch `~/Library`.

### 1.4 Thin Programmatic AppKit Layer and Headless Snapshot Mode
- **macOS 27 Liquid Glass & Graphite (`LIQUID-GLASS-RULES.md`, `MACOS27-MEASURED.md`):** System Liquid Glass is used strictly for navigation and transient chrome (floating 52 pt `NSToolbar` capsules, 264 pt edge-to-edge sidebar (212 to 340), menus, popovers, confirmation alerts). All data surfaces (tables, sticky 80 pt headers, Core Graphics/`CALayer` charts, 520 pt docked/floating Peek panel, `1040 × 680` Order Window sheet, `1180 × 744` New Alert sheet, Settings window, `Q-L6-Stock` lock cover) are opaque Graphite views in `Auto`, `Light`, and `Dark` (`⇧⌘L`).
- **Off-screen snapshots (`A01`–`A11`):** `KeelApp --snapshot <folder>` constructs an off-screen `1440 × 900` pt root view hierarchy backed by `SimulatedBroker` at the canonical `1:52 PM ET` moment, steps into each registered state, renders both `.aqua` (`<name>-light.png`) and `.darkAqua` (`<name>-dark.png`) via `bitmapImageRepForCachingDisplay(in:)` / `cacheDisplay(in:to:)` without ever ordering an `NSWindow` onto the screen, and exits `0`. `docs/dev/snapshots.tsv` tracks `<milestone>\t<name>` (or `-`).

### 1.5 Storage Layout and Concurrency Model
- **`DiskStore` split (`LOCK-SPEC.md` §5):** Under `~/Library/Application Support/Keel/` in interactive production (temp dir in tests/snapshots): `data/` (`watchlists.json`, `alerts.json`, `notifications.json`, `lock-symbols.json`, `ledger/<account>/{fills,cancelled}.jsonl`, `ledger/held-option-bars/`) survives **Forgot PIN? → Reset Keel**; `config/settings.json`, `caches/{contracts,market-rules,lock-bars}.json`, `logs/keel.log`, and `SecretStore` PIN/lockout keys are wiped on Reset.
- **Swift 6 concurrency:** Domain models and view-model snapshots are `Sendable` value types; `SimulatedBroker`, `DiskStore`, `IBClient`, `IBBroker`, and `MockGateway` are `actor`s; `KeelStore` is `@MainActor`; all timers (0.6 s review arming, PIN lockout, alert quiet windows, replay playback) run on `KeelClock`.

### 1.6 IB Wire Protocol Reference (Final Block Only: `T09`–`T12`, `T20`)
`KeelWire` and `KeelIB` implement clean-room `v100+` framing (`"API\0"` + 4-byte BE version range `"v221..228"`, server-version banner, 4-byte BE `rawMsgId` with `+ 200` Protobuf offset for `sv >= 213` omitting unset fields, plus classic NUL codec for handshake/fallback), `StartApiRequest` (`NextValidId` + 2 s `ManagedAccounts` fallback), 30 s `reqCurrentTime` heartbeat, 45 msg/s pacing (halving on error `100`), `< 60` history requests / 10 min (`BID_ASK` 2×, 15 s/2 s spacing), 1 s symbol-search spacing, and 95/100 shared ref-counted market-data lines (shedding alert-only lines on `101`). Exact message IDs, `MIN_SERVER_VER_*`, and `.proto` field tags are verified read-only against `reference/` (Rule 3), with zero socket imports (Rule 13).

---

## 2. Milestones

> `T01` and `T02` are already committed; `T03` and `T04` are in flight. Subsections `T01`–`T04` below are kept verbatim for reference and omitted from `docs/dev/milestones.tsv`. Execution resumes at `T05` and runs strictly in the order listed below.

### T01 — Package Scaffold and Domain Model
- **Goal:** Create `Package.swift` and `KeelDomain` core `Sendable` value types enforcing the US stocks/ETFs/options scope, `DU0000000` account model, tabular US formatters (real minus `U+2212`), and `KeelClock`.
- **Depends on:** T00.
- **Files:** `Package.swift`, `Sources/KeelDomain/{Models,Contracts,Quotes,Orders,Account,Formatting,Clock}.swift`, `Tests/KeelDomainTests/DomainModelTests.swift`.
- **Public interface:** `public enum AssetKind: Sendable { case stock, etf, option, index }`, `public struct Contract: Sendable, Hashable, Codable`, `public struct Quote: Sendable`, `public struct Bar: Sendable`, `public struct Position: Sendable`, `public struct AccountFigures: Sendable`, `public protocol KeelClock: Sendable`, `public enum KeelFormat`.
- **Tests:** Asset-scope construction invariants, decimal/signed/compact formatting with `U+2212`, `Codable` round-trips, `TestClock` stepping.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T02 — Trading Hours and Trade-Date Calendar
- **Goal:** Implement `HOURS-SPEC.md` completely: 8:00 PM ET trade-date roll (Sunday 6:00 PM for Monday), 5 sessions + `closed`, IB `tradingHours`/`liquidHours` parser (post-23x5 `2100-2000`, half days, holidays), 4 `TradingHoursChoice` options, coverage-bar segments, and status sentences.
- **Depends on:** T01.
- **Files:** `Sources/KeelDomain/Hours/{TradeDate,SessionSchedule,HoursParser,CoverageBar,HoursSentences}.swift`, `Tests/KeelDomainTests/TradingHoursTests.swift`.
- **Public interface:** `public struct TradeDate: Sendable, Comparable`, `public enum SessionKind: String, Sendable`, `public enum TradingHoursChoice: String, CaseIterable, Sendable`, `public struct SessionSchedule: Sendable`, `SessionSchedule.coverage(for:tradeDate:now:) -> CoverageBar`, `SessionSchedule.statusSentence(choice:tif:now:) -> String`.
- **Tests:** Thursday 8:14 PM → Friday trade date; Friday 1:52 PM, Tuesday 8:20 PM, Sunday 6:30 PM, half-day 1:00 PM/5:00 PM, holiday schedules; AAPL `20261207:2100-20261208:2000` gap detection; verbatim sentences.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T03 — Order Types, Validation, Ticket Math, Typed Orders, and Review Sentences
- **Goal:** Implement all 18 stock/ETF and 10 option order types (`ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md`), `BAG` combos, `MKT+OPG`/`LMT+OPG` derivation, bidirectional inert matrix (`R1`–`R8` + `More from IB`), increment snapping, shares/`$`/`Risk $` sizing, quote-following drafts, `describeOrder`, review rows, warnings `W1`–`W10` (0.6 s arming), and `⌘K` `OrderCommandParser`.
- **Depends on:** T02.
- **Files:** `Sources/KeelDomain/Orders/{OrderMenu,OrderDraft,OrderValidation,TicketCalculator,OrderSentences,OrderCommandParser}.swift`, `Tests/KeelDomainTests/OrderValidationTests.swift`.
- **Public interface:** `OrderValidator.check(_:context:) -> OrderCheckResult`, `TicketCalculator.evaluate(_:quote:account:rule:) -> TicketMetrics`, `OrderDescriber.sentence(_:context:) -> String`, `OrderDescriber.warnings(_:quoteAtReview:position:) -> [ReviewWarning]`, `OrderCommandParser.parse(_:universe:quotes:account:) -> ParsedCommand`.
- **Tests:** All 18 stock and 10 option types (8 dimmed reasons verbatim), `R1`–`R8` and reverse hours/TIF/bracket rules, `sv < 228` Early gate, type-switch price isolation (`D10`, `S2`), `W1`–`W10`, typed commands (`mit`, `lit`, `trail offset`, `moc gtc` block).
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T04 — Chart Data, Geometry, Indicators, and Option Strategy Math
- **Goal:** Implement framework-free chart geometry (`CHART-KIT-SPEC.md` + Peek 24 pt leader rail de-collision), 1–16 multi-chart `GridLayout` & `Lens`, cross-interval `indexAtTime`, Volume Profile, Measure & Pattern tools (Triangle/Wedge/Channel, Elliott 3/5/8, H&S, Double Top/Bottom), indicators (`MA`, `EMA`, `MACD`, `RSI`, `KDJ`, `Bollinger`), and option chain / multi-leg payoff & risk stats.
- **Depends on:** T02.
- **Files:** `Sources/KeelDomain/Charts/{ChartFrame,LevelSpreader,GridLayout,Indicators,Patterns}.swift`, `Sources/KeelDomain/Options/{OptionChainModel,StrategyPayoff}.swift`, `Tests/KeelDomainTests/{ChartGeometryTests,IndicatorAndOptionTests}.swift`.
- **Public interface:** `ChartGeometry.frame(bars:box:options:) -> ChartFrame`, `ChartGeometry.grid(count:box:gap:lensFocus:) -> [CellRect]`, `Indicators.macd(_:fast:slow:signal:)`, `PatternDetector.analyze(kind:bars:from:to:)`, `StrategyCalculator.evaluate(legs:spot:iv:dte:) -> StrategySummary`.
- **Tests:** 0/1/2/400-bar frames without `NaN`, non-overlapping Y/X ticks and Peek rail entries (36 pt min pitch), 1–16 grid coverage, Futu/TDX indicator parity, iron condor / covered-call payoff & breakevens.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T05 — Portfolio, Account Figures, What-If Stress Test, and Risk Alerts (`logic`)
- **Goal:** Compute live position rows, underlying grouping, beta-weighted SPY delta from daily bars, 18 account figures (live P&L vs 3-min `asOf` snapshot, cushion 25%/10% bands, look-ahead & post-expiry, `$LEDGER-` normalization), `−20%..+20%` What-If stress curves, and position-derived option/concentration risk alerts.
- **Read:** `design/docs/FEATURE-SPEC.md` (§1, §2, §6, §8), `design/kit/v11/DATA-KIT.md`, `design/mockup-src/app/parts/{account,portfolio}.js`, `design/mockup-src/kit/{keel-data,keel-ui}.js`.
- **Create:** `Sources/KeelDomain/Portfolio/{PortfolioCalculator,AccountProjection,WhatIfEngine,OptionRiskEvaluator}.swift`, `Tests/KeelDomainTests/PortfolioAndAccountTests.swift` (`PositionRow`, `AccountView`, `StressScenario`, `RiskAlert`, `PortfolioCalculator`, `AccountProjection`, `WhatIfEngine`, `OptionRiskEvaluator`).
- **Test:** Canonical `DATA-KIT` v1.1 figures (`FEATURE-SPEC.md` §2, Rule 11 `DU0000000`: day P&L `+5,640.20`, NVDA `+3,295.00`, TSLA put `−20.00`, 3-position net-liq share `92.9%`), pointer-hover `keepOrder` stability (§2), full-close working-stop cancel list (§2), `−20%..+20%` stress curves (§2), and ITM/DTE/pin/concentration risk alerts (§1, §6).

### T06 — Alert Engine, 33-Kind Catalog, Humane Repeat Rules, and 5-Day Preview Backtester (`logic`)
- **Goal:** Implement both the `ALERTS2.md` 33-kind condition catalog with 5-trading-day 1-hour/5-minute bar historical backtest counting and the `ALERTS.md` live evaluation engine (event semantics, 0.05% re-arm band, quiet windows, `Only Once` / `Once a Day` / `Every Time`, `Not Again Today`, `Move Level`, coalescing, DND, locked redaction, missed-while-closed 1m-bar scan).
- **Read:** `docs/dev/ANSWERS.md`, `design/r13/{ALERTS2,ALERTS,ALERT-CONDITIONS}.md`, `design/docs/{FEATURE-SPEC,LOCK-SPEC}.md` (`FEATURE-SPEC` §1, §3, §7), `design/mockup-src/app/parts/alertwin.js`, `design/mockup-src/alerts/{qa-model.js,conditions.json}`.
- **Create:** `Sources/KeelDomain/Alerts/{AlertKindCatalog,AlertCondition,AlertRule,AlertEvaluator,AlertPreviewBacktester,FastMoveWindow,MissedAlertScanner}.swift`, `Tests/KeelDomainTests/AlertEngineTests.swift` (`AlertSubject`, `AlertKindSpec`, `AlertRule`, `AlertEngineState`, `AlertEvaluator`, `AlertPreviewBacktester`, `MissedAlertScanner`).
- **Test:** All 33 `ALERTS2.md` condition kinds across `Symbol`/`My Position`/`Option`/`My Account` groups, inline token parsing & smart defaults (`ALERTS2.md` §3–5); 5-day 1h preview counts & indicator warmup (`alertwin.js`); 5 scripted NVDA `185.00` steps (`185.02, 184.86, 185.10, 184.88, 185.06`) across all 3 repeat rules (`ALERTS.md` §3, `184.90` dip band, 5 m quiet window, 8:00 PM roll); DND, locked redaction (`LOCK-SPEC.md` §4), and closed-gap summary (`ALERTS.md` §7).

### T07 — Watchlists, Settings, Ledgers, Statement Import, and Undo Storage (`logic`)
- **Goal:** Build `KeelStorage` persistence (temp-dir root in tests/snapshots, Rule 15): shared Watchlists / Charts sets & scanner lists, 6-pane `SettingsStore` (incl. 7-language choice, launch page defaulting to Portfolio, & Market Strip symbol order), multi-step `UndoStack` with per-area inline notes, 90-day `NotificationStore`, daily fill/cancelled `OrderLedger` with IB Flex XML/CSV statement import and honest `DataSourceTag`s, and held-option bar / contract caches.
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, `design/docs/FEATURE-SPEC.md` (§1–3, §5, §7, §8, §9.1, §9.3, §9.6), `design/mockup-src/app/parts/{watchlist,settings,strip,portfolio,notifications}.js`.
- **Create:** `Sources/KeelStorage/{DiskStore,WatchlistStore,SettingsStore,UndoStack,NotificationStore,OrderLedger,StatementImporter}.swift`, `Tests/KeelStorageTests/StorageAndUndoTests.swift` (`DiskStore`, `WatchlistStore`, `SettingsStore`, `UndoStack`, `NotificationStore`, `OrderLedger`, `StatementImporter`).
- **Test:** Shared Watchlist/Charts set add/rename/reorder/delete + Market Strip reorder + `⌘Z`/`⇧⌘Z` (`FEATURE-SPEC.md` §1, §3, §5, §8, §9.6), 90-day notification pruning while preserving fills (§7), Wednesday 8:14 PM fill grouped under Thursday trade date with `Today (from IBKR)` / `Recorded by Keel` / `IB statement` tags (§2, §9.2–9.3, `HOURS-SPEC.md` §1), Flex XML/CSV deduplication (§2, §9.3), atomic temp-dir writes with zero `~/Library` access (Rule 15).

### T08 — Lock State, PIN Security, Lockout, Reset Keel, and Lock Symbol List (`logic`)
- **Goal:** Implement `LOCK-SPEC.md` and `r13/LOCK-SYMBOLS.md` in `KeelStorage`: salted PBKDF2 6-char PIN verification via `SecretStore`, Touch ID via `BiometricAuth` (mocked in tests/snapshots, Rule 15), 5-attempt exponential lockout (30 s doubling to 15 m, persisted across relaunch), message priority order, idle/sleep/launch auto-lock, `Reset Keel` (`Type RESET` preserving `data/`), and `LockSymbolList` (9 built-in + up to 20 user US stocks/ETFs in added order, `NVDA` fallback on active-symbol removal, Settings-only editing).
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, `design/docs/{LOCK-SPEC,FEATURE-SPEC}.md` (`FEATURE-SPEC` §9.4–9.5), `design/r13/{LOCK-SYMBOLS,LOCK6-IB}.md`, `design/mockup-src/app/parts/{lock,locklist}.js`.
- **Create:** `Sources/KeelStorage/Lock/{LockManager,SecretStore,LockSymbolList}.swift`, `Tests/KeelStorageTests/LockAndPinTests.swift` (`SecretStore`, `BiometricAuth`, `LockState`, `LockManager`, `LockSymbolList`).
- **Test:** 6th-char auto-submit (`123456` unlocks, spaces rejected, Caps Lock warning, `LOCK-SPEC.md` §3), 5 wrong PINs → 30 s→60 s..15 m lockout surviving reload (§3.4), stock picker & letter-jump/digit pass-through during lockout (`LOCK-SYMBOLS.md` §2), `Reset Keel` wiping `config/`+`caches/`+PIN while preserving `data/` (`LOCK-SPEC.md` §5), 20-symbol cap, `BRK.B`→`BRK B`, `NVDA` fallback, and undoable removal (`LOCK-SYMBOLS.md` §3, Rule 15).

### T13 — `KeelBroker` Protocol and Canonical `KeelSimulate` Market Dataset (`logic`)
- **Goal:** Define the single `KeelBroker` & `BrokerSimulationControl` boundary in `KeelDomain` (Rule 12) and build the deterministic `KeelSimulate` dataset porting `keel-data.js` (`DATA-KIT` v1.1 + `r13/KD-FIX.md` + 35 `LOCK-SYMBOLS.md` stocks/ETFs) at `Fri Dec 4 2026, 1:52 PM ET` for account `DU0000000` (Rule 11).
- **Read:** `docs/dev/RULES.md` (Rules 2, 11–13), `design/docs/FEATURE-SPEC.md` (§9.1), `design/kit/v11/DATA-KIT.md`, `design/r13/{KD-FIX,LOCK-SYMBOLS}.md`, `design/mockup-src/kit/keel-data.js`, `design/mockup-src/app/parts/locklist.js`.
- **Create:** `Package.swift` (add `KeelSimulate`, `KeelSimulateTests`), `Sources/KeelDomain/Broker/{KeelBroker,BrokerModels,BrokerEvents}.swift`, `Sources/KeelSimulate/{CanonicalMarket,BarGenerator,ChainAndBookGenerator,NewsAndScannerDataset}.swift`, `Tests/KeelSimulateTests/CanonicalMarketTests.swift`.
- **Test:** Exact parity with `DATA-KIT.md` & `KD-FIX.md` (44 core symbols + 4 indices + 35 lock-search symbols, US stocks/ETFs/options/indices scope only per `FEATURE-SPEC` §9.1, `DU0000000` figures, 8 positions, 4 working orders, multi-day fills/cancellations, non-overlapping 5-session `1m..1M` & 400 daily bars, option expiries/chains/greeks, 10-level depth & prints, 16 news articles/bulletins, 8 scanners, 60-day replay curves; Rules 11–13).

### T14 — In-Memory `SimulatedBroker` Actor with Matching, What-If, and Outages (`logic`)
- **Goal:** Implement `SimulatedBroker` conforming to `KeelBroker` and `BrokerSimulationControl` over `KeelClock`, reproducing live quote/depth/tape/bar ticking, all 18+10 order types, partial fills, brackets, trailing ratchets, what-if/`10378`, Read-Only mode, data-budget counters, and connection loss/recovery.
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, `design/docs/FEATURE-SPEC.md` (§1, §2, §4, §8, §9.2, §9.6), `design/r13/{ORDER-TYPES,ORDER-WINDOW-TYPES}.md`, `design/mockup-src/app/core.js`, `design/mockup-src/app/parts/{ticket,review,portfolio}.js`.
- **Create:** `Sources/KeelSimulate/{SimulatedBroker,SimulatedOrderMatcher,SimulatedSubscriptionTracker}.swift`, `Tests/KeelSimulateTests/SimulatedBrokerTests.swift` (`SimulatedBroker`).
- **Test:** Price ticks & `Hold Prices` on `TestClock` (`core.js`), market/limit/stop/MIT/LIT/trailing/OCA bracket/combo fills & `>= 500`-share partial fills (`ORDER-WINDOW-TYPES.md`), margin rejection 1 tick after `PreSubmitted`, `10378` `Early + Day` refusal & fix (`FEATURE-SPEC.md` §9.2, `review.js`), `321` Read-Only block (`core.js`), foreign-`clientId` single-cancel refusal (`portfolio.js`), delayed `F`/`PFE` quotes, budget meters (`settings.js`), and outage freeze + reconnect catch-up bar/fill counts (`FEATURE-SPEC.md` §1, §9.6).

### T21 — Contract Identity in Market Data Events, Live-Bar Lifecycle, and Raw Values Beside Ready-Made Text (`logic`, built right after `T14`)
- **Goal:** Close the gaps of the `KeelBroker` boundary found when `T13` was accepted, before the store, the view models and the IB adapter are built on it:
  1. Every market data event names its contract. `Contract.id` is the identity: `quoteUpdated(contractId:quote:)`, `depthUpdated(contractId:book:)`, `tradePrint(contractId:print:)`. An option and its underlying stock are both found under the stock's `symbol`, so a symbol is never the key of a quote, a book or a print.
  2. Live bars can be ended. Add `stopLiveBars(contract:interval:extendedHours:)`, the counterpart of `bars(…, keepUpToDate: true)`; `liveBarUpdated` also carries `extendedHours`. Quotes, depth, prints and live bars are counted: two readers of the same thing share one subscription and one line of the budget, and the last reader to leave ends it.
  3. `events()` gives every caller a stream of its own that starts with the current state (connection, gateway information, account, positions, orders), so nothing falls between a first read and the stream. Connection, account, position, order and execution events are never dropped. For a slow reader quotes, books and greeks are merged to the newest per contract, so memory stays bounded. The reader that watches alerts (`eventFeed()`) also gets the prices and deltas at which the course turned while it did not read, at most sixteen for each contract: a level that was crossed and left again meanwhile still sounds (2026-12-23). Put this into one reusable `BrokerEventHub` in `KeelDomain/Broker`, used by `SimulatedBroker` now and by `IBBroker` in `T20`.
  4. `ContractMetadata.schedule` answers for past trade dates too, as far back as the daily bars reach (chart bands, day replay, alert preview). The simulated broker fills it from the calendar in `BarGenerator`; `T20` fills it from the SCHEDULE request of `T11`.
  5. Beside every ready-made English text in the broker and account models (`timeLabel`, `label`, `longLabel`, `lastTradeTimeLabel`, `nightlyRestartLabel`, `extraLabel`, the permission labels, `atLabel`, `expiryLabel`, `asOfLabel`) there is the raw value it was made from: a date, a trade date, a minute, a number, or an enum. Add what is missing.
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, section 1.2 of this plan, `design/docs/HOURS-SPEC.md`, `Sources/KeelDomain/Broker/`, `Sources/KeelSimulate/`.
- **Change:** `Sources/KeelDomain/Broker/{KeelBroker,BrokerModels,BrokerEvents}.swift`, `Sources/KeelDomain/Broker/BrokerEventHub.swift` (new), `Sources/KeelSimulate/` where the protocol asks for it, `Tests/KeelDomainTests/BrokerEventHubTests.swift` (new), `Tests/KeelSimulateTests/`.
- **Test:** TSLA stock and a TSLA option subscribed together give events that differ by contract id; a stopped live bar sends nothing more and frees its line, a second reader keeps it alive; a late caller of `events()` first gets the current state; a reader that does not read for 10,000 quotes still gets every execution, and at most one waiting quote per contract; the schedule names Thu Nov 26 2026 a holiday and Fri Nov 27 2026 a half day; every ready-made text has its raw value.

### T22 — Hours, Option Sessions and Search as the Paper Gateway Really Answers (`logic`, built right after `T21`)
- **Goal:** Make the finished logic agree with `docs/dev/GATEWAY-FACTS.md`:
  1. The recorded hour strings become golden tests of `HoursParser` and `SessionSchedule`: stocks; the last listed day, whose `liquidHours` is the whole span; the half day; the closed days; the weekend range of `EARLY`; both kinds of option strings; the index in Central time.
  2. Options take their sessions from their own contract details. An option whose `tradingHours` go beyond the regular session has an extended session (7:30 to 9:25 AM and until 4:15 PM, closed from 9:25 to 9:30 AM); the others trade in regular hours only. `SessionSchedule.usOptions` stays the fallback while no details are known. The session at a moment, the next open and close, the sentences and the sessions of an alert on an option follow from it.
  3. The order rules offer Regular hours and Extended hours (`outsideRth`) for an option with an extended session, as `HOURS-SPEC.md` section 2 now says; for the others the read-only line stays. Early and Early + Day never apply to an option.
  4. Symbol search turns `.`, `/` and `-` before a share class into a space before it asks.
  5. Paper or live comes from the account number (paper numbers start with D), never from the port.
  6. The cushion is ExcessLiquidity divided by NetLiquidation, never IB's rounded field.
  7. The simulated data: options on AAPL, TSLA, SPY, QQQ, F and PFE have the extended session, all others do not; their bars and quotes follow it.
- **Read:** `docs/dev/{RULES,ANSWERS,GATEWAY-FACTS}.md`, `design/docs/HOURS-SPEC.md`, `Sources/KeelDomain/Hours/`, `Sources/KeelDomain/Orders/`, `Sources/KeelSimulate/`.
- **Change:** `Sources/KeelDomain/{Hours,Orders,Alerts,Portfolio}/` and `Sources/KeelSimulate/` where the points above ask for it, and their tests.
- **Test:** each point above, the golden strings word for word; Tue Dec 22 2026 at 7:29, 7:30, 9:25, 9:30 AM, 4:00, 4:14 and 4:15 PM for an AAPL and a KO option; an AAPL option order with Extended hours passes the checks and a KO option order cannot choose it.

### T23 — What Real Orders Showed (`logic`, built right after `T22`)
- **Goal:** Make the finished logic agree with the section "Real orders" of `docs/dev/GATEWAY-FACTS.md` and with the owner's decision of 2026-12-22 that a feature whose data the interface does not give is not built:
  1. **Cancelled orders are what the broker reports, nothing else.** Remove Keel's own record of them: `CancelledOrderRecord`, `TradeDayCancelGroup`, `recordCancellation`, `cancelGroups`, `earliestRecordedCancelTradeDate`, `cancelledProvenanceSentence` and their file from `OrderLedger` (a file that is already on disk is ignored, not deleted); the cancelled orders of earlier days from `CanonicalMarket`; every mark of a cancelled order on a past day. One sentence goes with the list: "Cancelled orders come from IBKR and cover today only."
  2. **Finished orders.** `KeelBroker.completedOrders()` returns finished orders with what the pages need: the `Order`, the time it finished, the outcome (filled, cancelled, rejected, expired) and the broker's own words. `SimulatedBroker.cancelledOrders()` goes away. A filled order may come without a total quantity; its total is then the filled quantity. No time of placing and no earlier prices exist: nothing asks for them.
  3. **Average cost includes the commission** of the fills that opened the position: 1 share at 145.58 with 1.00 commission costs 146.58. The simulated broker computes it so after a fill; the canonical positions keep their figures.
  4. **Groups.** Orders that share an entry (`parentId` of the same client, or the parent's permId) or an OCA group form one group, whoever placed them: entry, target, stop. Every order that is not active yet has a waiting reason: from `whyHeld` (`child`: waits for the entry to fill; `trigger`: waits for its trigger price; `locate`: shares to borrow are being located), or from its hours (`PreSubmitted` without outsideRth outside the regular session: IB says nothing, Keel names the next open from `SessionSchedule`).
  5. **A stop with a gap.** A stop that works in regular hours only, attached to an entry that also works outside them, carries the warning "This stop works in regular hours only. If the entry fills before 9:30 AM ET, nothing protects it until then." with the time from the schedule. Keel's own attached stops are stop-limit orders with the hours of their entry and do not need it.
  6. **Symbol search** keeps contracts of type STK in USD whose primary exchange is not VALUE; indexes come only from Keel's own list.
  7. **Option sessions of the simulated market** follow the list "Which options trade when" in `GATEWAY-FACTS.md`, all four groups (point 7 of `T22` named only six symbols). A symbol that is not in the list trades 9:30 AM to 4:00 PM.
- **Read:** `docs/dev/{RULES,ANSWERS,GATEWAY-FACTS}.md`, `design/docs/FEATURE-SPEC.md` section 2, `Sources/KeelStorage/OrderLedger.swift`, `Sources/KeelDomain/Orders.swift`, `Sources/KeelDomain/Account.swift`, `Sources/KeelDomain/Broker/`, `Sources/KeelSimulate/`.
- **Change:** those files where the points above ask for it, and their tests.
- **Test:** each point above. The recorded bracket (entry `Submitted`, target `child`, stop `child,trigger`) gives one group with the right waiting reasons and the warning of point 5; a finished order without a total; a cancelled one with time and words; the average cost after a buy, after adding and after a partial close.

### T24 — The Reviews of the Broker Models, the Market Data and the Events (`logic`)
- **Goal:** A second session reviewed `T13` and `T21`, found faults and repaired them. Its commits could not be brought in, because later steps had changed the same files, so none of these repairs is in the code. Bring in every repair that is still needed.
- **Sources:** the findings are in `docs/dev/reviews/T13.md` and `docs/dev/reviews/T21.md`; the changes themselves, made against an older state, are `reference/review-patches/T13.patch` and `reference/review-patches/T21.patch` (read only).
- **How:** Take the findings one after the other, every single point in them. Look in today's code whether the fault is still there: write the test first (take the patch's test where it still fits) and see it fail; then repair it in the way today's code is built. Do not apply a patch as a whole. Do not bring back anything that a later step removed or changed: Keel's own record of cancelled orders, the older option sessions, the older shape of the events. Where a document has changed since the review, the document wins (`ANSWERS.md`, `GATEWAY-FACTS.md`, `design/docs/HOURS-SPEC.md`).
- **Files:** `T25` works at the same time on `SimulatedBroker.swift`, `SimulatedOrderMatcher.swift` and `SimulatedSubscriptionTracker.swift` with their tests in `SimulatedBrokerTests.swift`: leave these four alone. A point of your reviews that needs a change there: name it in your report under "For T25".
- **Read:** `docs/dev/{RULES,ANSWERS,GATEWAY-FACTS}.md`, the two reviews and patches, `Sources/KeelDomain/`, `Sources/KeelSimulate/`.
- **Change:** the sources in `Sources/KeelDomain/` and `Sources/KeelSimulate/` where a finding still holds, except the three files of `T25`, and their tests.
- **Test:** each repaired fault has a test that fails without the repair. The report lists every point of the findings as "repaired", "was already right", "no longer applies" or "for T25", with one line of reason each.

### T25 — The Review of the Simulated Order Matching (`logic`)
- **Goal:** The same for the review of `T14`: orders that do not expire (`DAY`, Early, `GTD`, `OPG`, `LOC`), auctions at the wrong time, prices off the tick, combinations of order type, duration and hours that are not allowed, the day's P&L lost when a position is closed, the sign of a combo with a net credit, exercise and lapse, quote subscriptions that push themselves out at the line limit.
- **Also (seen in the picture of the iron condor, 2026-12-22):** the preview of a combination. `computeWhatIfPreview` takes ten percent of the underlying for every option contract of a SELL combination, so one iron condor "uses" 7,374 of buying power although it can lose 387 at most (the mockup says 387). Take the figure of the domain, `StrategySummary.buyingPower` in `Sources/KeelDomain/Options/StrategyPayoff.swift`, for BUY and SELL alike, with shares held for a covered call counted, and nothing for a combination that closes held legs. Test: iron condor, bull call spread, covered call with and without the shares, closing a held spread.
- **Sources:** the findings are in `docs/dev/reviews/T14.md`; the change itself, made against an older state, is `reference/review-patches/T14.patch` (read only). `docs/dev/reviews/T21.md` (findings 2 and 3) concerns the subscription tracker and the broker as well: those points are yours.
- **How:** Take the findings one after the other, every single point in them. Look in today's code whether the fault is still there: write the test first (take the patch's test where it still fits) and see it fail; then repair it in the way today's code is built. Do not apply a patch as a whole. Do not bring back anything that a later step removed or changed: Keel's own record of cancelled orders, the older option sessions, the older shape of the events. Where a document has changed since the review, the document wins (`ANSWERS.md`, `GATEWAY-FACTS.md`, `design/docs/HOURS-SPEC.md`).
- **Files:** only `SimulatedBroker.swift`, `SimulatedOrderMatcher.swift`, `SimulatedSubscriptionTracker.swift` in `Sources/KeelSimulate/` and `Tests/KeelSimulateTests/SimulatedBrokerTests.swift`. `T24` works on the other files of the two targets at the same time.
- **Read:** `docs/dev/{RULES,ANSWERS,GATEWAY-FACTS}.md`, the review and the patch, `design/r13/{ORDER-TYPES,ORDER-WINDOW-TYPES}.md`, `design/docs/HOURS-SPEC.md`, the three files.
- **Test:** each repaired fault has a test that fails without the repair. The report lists every point as "repaired", "was already right" or "no longer applies", with one line of reason each.

### T15 — Localization, Store, Replay Engine, and Menu Router (`logic`)
- **Goal:** Create `KeelCore` (zero `AppKit`/`KeelWire`/`KeelIB` imports, Rule 12) with `Bundle.module` localization (`en`, `zh-Hans`, Rule 16), `PhraseBook`, `AccessibilityLabels`, silent-in-test `SystemEffects` (Rule 15), `ReplayEngine`, `MarketStripViewModel`, `CommandRouter` (menus/shortcuts/`Escape`), and `@MainActor KeelStore` (defaulting to Portfolio launch page per `FEATURE-SPEC` §2, §8).
- **Read:** `docs/dev/RULES.md` (Rules 12, 15, 16), `design/docs/{FEATURE-SPEC,HOURS-SPEC,LIQUID-GLASS-RULES}.md` (`FEATURE-SPEC` §1–3, §8, §9.1, §9.5–9.6), `design/kit/GLASS-KIT.md`, `design/r13/{FORMAT,TOOLBAR-FIX}.md`, `design/mockup-src/app/core.js`, `design/mockup-src/app/parts/{chrome,strip,timeline}.js`.
- **Create:** `Package.swift` (add `KeelCore` with `.process("Resources")`, `KeelCoreTests`), `Sources/KeelCore/Resources/{en,zh-Hans}.lproj/Localizable.strings`, `Sources/KeelCore/{Localizer,PhraseBook,AccessibilityLabels,SystemEffects,ReplayEngine,CommandRouter,MarketStripViewModel,KeelStore}.swift`, `Tests/KeelCoreTests/{LocalizationTests,KeelStoreAndReplayTests}.swift`.
- **Test:** Non-empty localized lookup in both languages via `swift build` `Bundle.module` (Rule 16); Portfolio default launch page (`FEATURE-SPEC.md` §2, §8); full `KG.menus` & `KG.match` shortcut dispatch incl. `⌃⌘S` sidebar & `⇧⌘L` theme (`GLASS-KIT.md` §6, `FEATURE-SPEC` §1, §9.6); `Escape` priority stack; night ETF strip proxies (`SPY/QQQ/IWM`), optional mini-chart state, & inverse VIX tone (§1, §9.1); 24h Replay `1×/10×/60×` gating orders while live `AlertEvaluator` keeps running (§3, §8); zero OS sound/notification calls (Rule 15).

### T16 — Portfolio, Watchlist, Trade, and Multi-Chart Grid View Models (`logic`)
- **Goal:** Build testable `KeelCore` view models for the Portfolio page (Account header, Margin Outlook, What-If, 4 tabs in List & Gallery, column drag/resize, hover freeze, cell pencil-edit, Modify popover), Watchlists (one list on screen, the popover of lists, sorting by the column heads, scanner figures, order by dragging, the add field, `Manage Lists`, scanners: all as `ANSWERS.md` describes it, with `WatchlistStore` brought up to date), Trade page (Chart tools/tags, Book/Tape/News/Facts/Activity, `Hide Details` `⇧⌘Y`, Trade Gallery), and `Charts` 1–16 grid (`Lens`, sync, pop-outs).
- **Read:** `docs/dev/ANSWERS.md`, `design/docs/FEATURE-SPEC.md` (§2, §3, §5, §8, §9.1, §9.3), `design/mockup-src/app/parts/{account,portfolio,watchlist,chart,timeline,detail,hours,grid}.js`.
- **Create:** `Sources/KeelCore/ViewModels/{AccountHeaderViewModel,PortfolioViewModel,WatchlistViewModel,TradeChartViewModel,TradeDetailViewModel,ChartsGridViewModel}.swift`, `Tests/KeelCoreTests/{PortfolioViewModelTests,TradeAndChartsViewModelTests}.swift`.
- **Test:** Portfolio tab counts, `All/Stocks/Options` filter, column reorder/resize + Undo, `keepOrder` hover freeze, pencil-edit opening draft without sending, `MODK` Modify fields, two-step `Cancel All` (`FEATURE-SPEC.md` §2, `portfolio.js`); Watchlist/Charts shared set & scanner switching and `Manage Lists` reorder (§3, §5, §8, `watchlist.js`); the sort cycle on every field with each list's own sorting, the order held under the pointer, moving a list and a symbol to a new place incl. automatic, scanner, sorted and hidden lists with `Esc` and undo, and column widths with Chg left out below 248 pt (`ANSWERS.md`); pinned bar readout, chart tag drag → Modify/Move Level, instant alert snap, tape hover pause, `Hide Details` toggle (`ANSWERS.md`, `timeline.js`, `detail.js`); 1–16 grid last-row stretch, `Lens`, crosshair sync, and pop-out descriptors (§5, `grid.js`).

### T17 — Space Quick Look (`Peek`) Preview Panel View Models for All 11 Kinds (`logic`)
- **Goal:** Build `PeekPanelViewModel` and `PeekStageBuilder` in `KeelCore` implementing `r13/PANEL.md` and every `inc/r13/kinds/*.js` preview kind (docked/floating state, arrow-key walk, R4 unread preservation, `320 × 178` stage + 24 pt Bezier rail de-collision, tabs, coverage bar, and capsule commands).
- **Read:** `design/r13/PANEL.md`, `design/mockup-src/inc/r13/panel.js`, `design/mockup-src/inc/r13/kinds/{position,optionpos,symbol,order,fill,cancelled,notification,index,several}.js`, `design/mockup-src/app/parts/inspector.js`, `design/mockup-src/app/core.js`.
- **Create:** `Sources/KeelCore/Peek/{PeekPanelViewModel,PeekStageBuilder,PeekPositionKinds,PeekOrderAndFillKinds,PeekMarketAndNoticeKinds}.swift`, `Tests/KeelCoreTests/PeekPanelViewModelTests.swift`.
- **Test:** All 11 `PANEL.md` §3.2 kinds (stock position `QK1`, option position `QK2` time-left strip & assignment sentence, symbol `QK3`, working order `QK4` closest-since-placed & `QP.coverage`, fill `QK5`, cancelled order `QK6` active-span fade/cap, option contract `Payoff | Price`, notification `QK8` incl. rejected-stop gap bracket & R4 unread invariant, replay day P&L curve, index `QK10`, `Several` multi-position `%` comparison `QK11`), 36 pt rail pitch, replay `"this moment"` inspector card (`FEATURE-SPEC.md` §3), and tab fallback across `↑/↓/←/→` walk (`PANEL.md` R1–R12).

### T18 — Order Window, In-Window Review, Command Palette, and Option Chain View Models (`logic`)
- **Goal:** Build `KeelCore` view models for the `1040 × 680` Order Window (18 stock + 10 option types, Modify mode, chart/book left pane, `R1`–`R8`, `Shares/$/Risk $`, hours bar, bracket, `More from IB` & conditions), in-window Review (Place/Modify/Close/Combo/Exercise, `10378` fix, `W1`–`W10`, 0.6 s arming, Cancel alert), `⌘K` Command Palette, and Option Chain + Strategy Builder.
- **Read:** `docs/dev/ANSWERS.md`, `design/r13/{TICKET,ORDER-TYPES,ORDER-WINDOW-TYPES}.md`, `design/docs/FEATURE-SPEC.md` (§1, §4, §6, §8, §9.2), `design/mockup-src/app/parts/{ticket,review,palette,options}.js`.
- **Create:** `Sources/KeelCore/Trading/{OrderTicketViewModel,OrderReviewViewModel,CommandPaletteViewModel,OptionChainViewModel,StrategyBuilderViewModel}.swift`, `Tests/KeelCoreTests/{OrderTicketAndReviewTests,PaletteAndOptionsViewModelTests}.swift`.
- **Test:** Fresh/Modify/parked-draft lifecycle, 18+10 menu type-select & dimmed reasons, `R1`–`R8` inert messages, forgiving `bid+0.05`/`1.5k`/`$5000`/`25%` input (`FEATURE-SPEC.md` §4, §9.2, `ticket.js`); Review 0.6 s arming on `TestClock`, must-tick `W1`–`W10`, `10378` two-button fix, `"Do not ask again today"` Cancel alert (§8, `review.js`); `⌘K` typed order → Review (never 1-step send, §1, §8) & `replay 10:15` routing (`palette.js`); chain expiry `←/→`, 8-column chooser, Ask/Bid leg stacking & netting, `Buy/Sell 100 sh` stock leg, Exercise review, and 6 strategy templates → Combo Review (§6, `options.js`).

### T19 — New Alert Window, Notifications, 6-Pane Settings, and Lock Screen View Models (`logic`)
- **Goal:** Build `KeelCore` view models for the `1180 × 744` `New Alert` / `Edit Alert` sheet (`ALERTS2.md`), Bell popover (`Notifications | Alerts`), `⇧⌘N` 3-column Notifications page, 6-pane `Settings` window (incl. `Lock Screen Stocks` & draggable Market Strip), `Q-L6-Stock` Lock Screen, `Keyboard Shortcuts` (`?`), and `About Keel`.
- **Read:** `docs/dev/ANSWERS.md`, `design/r13/{ALERTS2,ALERTS,LOCK-SYMBOLS,LOCK6-IB}.md`, `design/docs/{LOCK-SPEC,FEATURE-SPEC}.md` (`FEATURE-SPEC` §1, §7, §9.4–9.6), `design/mockup-src/app/parts/{alertwin,notifications,settings,locklist,lock,chrome}.js`.
- **Create:** `Sources/KeelCore/Workspace/{AlertWindowViewModel,NotificationsViewModel,SettingsViewModel,LockScreenViewModel,ShortcutsAndAboutViewModel}.swift`, `Tests/KeelCoreTests/{AlertAndNotificationsViewModelTests,SettingsAndLockViewModelTests}.swift`.
- **Test:** `New Alert` grid `←/→/↑/↓` & `1/2/3` navigation, inline token editing, 5-day 1h preview chart/subpane series & `"Would have sounded"` text (`ALERTS2.md`, `alertwin.js`); Bell & `⇧⌘N` Notifications filters, `Needs Action` default open & `"I've Handled It"`, post-fire `Not Again Today`/`Move Level` (`FEATURE-SPEC.md` §1, §7, `notifications.js`); all 6 Settings panes + Undo notes, 400 ms `Lock Screen Stocks` search debounce & offline `+` disable (`LOCK-SYMBOLS.md`), Market Strip `⌘←`/`⌘→` & mini-chart toggle (`FEATURE-SPEC` §1, `settings.js`); Lock 15m live-last-bar frame, letter-jump/digit pass-through, lockout, and `Type RESET` (`LOCK-SPEC.md`).

### Working at the same time (since 2026-12-22)
The owner: "Develop in parallel wherever that is possible, to go faster". Several sessions build different steps at the same time, each in its own copy of the repository. `needs.tsv` says what a step waits for; the driver puts finished steps into `main` one after the other and checks each again together with what has come in meanwhile. What you miss in your copy may be under construction elsewhere at this moment. So:
1. **Own files.** A step creates and changes the files that its section names. In a file that others use too (`KeelStore.swift`, `CommandRouter.swift`, `PhraseBook.swift`, `Package.swift`, the strings) it adds one block of its own and leaves the rest alone: nothing renamed, reordered, reformatted or moved.
2. **Strings.** New strings stand at the end of both `Localizable.strings` (`en` and `zh-Hans`; there are no others), under a comment with the step's id, each key once; a key begins with the step's area (`portfolio.`, `ticket.`, `alertwin.`).
3. **Surfaces.** `A01` makes one file for every surface in the table below, with its final type name, wired to everything that opens it (page switch, menu, shortcut, toolbar, palette, overlay state of `KeelStore`), showing only its name on the right ground and in the right size. The step in the second column fills it and touches no other step's surface.
4. **Pictures.** `SnapshotHarness.swift` joins one list per area, `Sources/KeelApp/<Area>/<Area>Snapshots.swift` (`static let cases`). `A01` creates all of them, empty except its own. A step adds cases to its own list only, and its lines at the end of `docs/dev/snapshots.tsv`.
5. **Shared pieces.** Colours, controls, tables, menus, popovers and sheets come from `KeelUI` (`A13`), every chart from `ChartCanvasView` (`A12`). A piece that is missing there goes into the step's own folder, and the report says so.
6. **The IB client** (`T09` to `T12`, `T20`) has targets of its own and needs nothing of the interface. Its steps are a chain of their own beside it. The app does not depend on them.
7. **The computer is shared.** Always pass `--jobs 4` to `swift build` and `swift test`.

| Surface, a file in `Sources/KeelApp/` that `A01` creates | Filled by |
|---|---|
| `Portfolio/PortfolioPageViewController` | `A02` |
| `Trade/TradePageViewController` (its regions: quote header, chart, replay bar, detail; it switches to the gallery and to the options view), `Trade/ListPaneView` (the lists, for the sidebar and for the pane of the Trade page) | `A03` |
| `Trade/ReplayTimelineBarView`, `Trade/TradeDetailViewController` (Book, News, Facts, Activity), `Trade/TradeGalleryView`, `Charts/ChartsPageViewController` | `A04` |
| `Peek/PeekContainerController` | `A05` |
| `Trading/OrderWindowSheetController`, `Trading/CommandPalettePopover` | `A06` |
| `Options/OptionChainViewController` | `A07` |
| `Alerts/AlertWindowSheetController`, `Alerts/BellPopoverController`, `Alerts/NotificationsPageViewController` | `A08` |
| `Workspace/SettingsWindowController`, `Workspace/LockScreenCoverView`, `Workspace/ShortcutsWindowController`, `Workspace/AboutWindowController` | `A09` |

### A13 — Theme Tokens and the Shared AppKit Controls (`logic`, built right after `T15`)
- **Goal:** Create the library target `KeelUI` (AppKit, QuartzCore; depends on `KeelDomain` and `KeelCore`): everything that more than one interface step needs, written once. It holds no state of the app and no wording of its own: callers pass localized strings.
  1. **Theme:** the Graphite colours in light and dark as dynamic `NSColor`s, rise and fall colours with the swap, text styles with tabular figures, spacing, radii, the glass materials, and what Reduce Transparency, Increase Contrast, Show Borders and Reduce Motion change.
  2. **Controls:** push button (plain, default, destructive), glass capsule with several buttons, icon button, segmented control, tabs with counts, pop-up and pull-down button, switch, checkbox, text and number field with stepper and error state, search field, chip with ×, tag (`PAPER`, `IB`, the order tags), badge, meter, a value label that flashes on a tick, sparkline, empty state.
  3. **Table:** one table for positions, orders, fills, lists, option chains and notifications: a column model, a sticky head, sorting by a click on the head, resizing at the edge, groups with subtotals, selection, the keyboard, buttons that show while the pointer is on a row, a footer with totals.
  4. **Dragging into order:** one controller for rows, columns, tabs and chips, as `ANSWERS.md` describes it: lifted after 4 pt, the others make room in 0.16 s, Esc puts it back, `⌥↑` / `⌥↓` do the same, one drop is one undo step.
  5. **Layers:** menus built from `ContextMenuItemSpec` and `MenuEntry`, a glass popover at an anchor, an opaque window sheet in the middle over dimmed ground, the confirmation alert from `ConfirmationAlertOverlay`, a tooltip, the note bar with Undo.
  6. **Drawing without a window:** `OffscreenRenderer` draws any view in light and in dark into a PNG at 2x. Glass has no backdrop there: it draws a plain fill of the same tone. Tests and the snapshot runner use it.
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, `design/kit/GLASS-KIT.md`, `design/docs/{LIQUID-GLASS-RULES,MACOS27-MEASURED}.md`, `design/r13/{FORMAT,TOOLBAR-FIX}.md`, the styles in `design/mockup-src/Q-Peek.src.html` and `design/mockup-src/app/parts/*.css`, `Sources/KeelCore/{KeelStore,CommandRouter,AccessibilityLabels}.swift`, the pictures in `reference/ui-shots/`.
- **Create:** `Package.swift` (library and target `KeelUI` right after `KeelCore`, test target `KeelUITests` at the end), `Sources/KeelUI/{Theme,Controls,Table,Reorder,Layers,Offscreen}/`, `Tests/KeelUITests/ControlsTests.swift`.
- **Test:** every control draws in light and dark and is not blank; the table sorts, resizes within its bounds, moves a column and a row by dragging and takes it back with Esc; the keyboard moves the selection; a menu built from the specs has the same items, states and shortcuts. The tests write their pictures to `.build/pictures/` (`controls-light.png`, `controls-dark.png`, `table-light.png`, …) for the coordinator's eye.

### A12 — The Chart Canvas (`logic`, built right after `A13`)
- **Goal:** `ChartCanvasView` in `Sources/KeelUI/Chart/`: the one chart of the whole app, drawn with Core Graphics and `CALayer` from the chart geometry, indicators and patterns of `KeelDomain`. The Trade page, the Charts grid, the preview panel, the order window, the alert window and the lock screen use it with a `ChartCanvasModel` (a value: bars, interval, session bands, previous close, averages, volume, volume profile, sub-pane, lines with tags, marks, shaded zones, pinned bar, crosshair) and a `ChartStyle` (`full`, `tile`, `stage`, `order`, `alert`, `lock`).
  - **Draws:** hollow or filled candles and a line mode; the five session bands with separators at 8:00 PM; MA 5/10/20/50/200, BOLL; volume and the volume profile at the right edge; RSI, MACD and KDJ in a pane below; callouts at the visible high and low; the last price with its countdown; price and time axes with crisp hairlines; lines for average cost, orders, alerts and drafts with their tags, which never cover each other; the measure ruler; pattern overlays; dots and rings of the alert preview.
  - **Interaction, all through closures:** hover (bar, price), click to pin a bar and Esc to let go, dragging a line with snapping to the price step, right click and `⌥` click with the price, measuring, scroll and pinch to zoom, dragging to pan.
  - **Speed:** a tick redraws the last bar and the labels, not the whole chart; sixteen tiles update without a visible delay.
- **Read:** `design/kit/CHART-KIT-SPEC.md`, `design/docs/FEATURE-SPEC.md` (§3 to §5), `design/docs/HOURS-SPEC.md`, `design/r13/{ALERTS2,LOCK6-IB}.md`, `design/mockup-src/kit/keel-chart.js`, `design/mockup-src/app/parts/chart.*`, the chart files in `Sources/KeelDomain/`, `Sources/KeelUI/Theme/`, the pictures `trade-*` and `charts-*` in `reference/ui-shots/`.
- **Create:** `Sources/KeelUI/Chart/{ChartCanvasView,ChartCanvasModel,ChartDrawing,ChartOverlays,ChartInteraction}.swift`, `Tests/KeelUITests/ChartCanvasTests.swift`.
- **Test:** each style draws the canonical NVDA day in light and dark, with rise and fall swapped too, without `NaN` and not blank, into `.build/pictures/chart-<style>-light.png` and `-dark.png`; a pinned bar, a dragged line and a right click report the right bar and price; no two tags overlap; a tick changes only the region of the last bar.

### A01 — macOS 27 App Shell, Liquid Glass Chrome, Menus, Snapshot Runner, and App Bundler (`ui`)
- **Goal:** Create programmatic `KeelApp` executable (on top of `KeelUI`, whose theme, controls, layers and `OffscreenRenderer` it uses), with all surfaces of the table in "Working at the same time" as wired, empty files and one list of pictures per area. In detail: 1440×900 macOS 27 `NSWindow` (launching on Portfolio by default, `FEATURE-SPEC` §2, §8), edge-to-edge Liquid Glass sidebar (4 places + badges + the list on screen: title, column heads and rows as `ANSWERS.md` describes them, `A03` completes that view; `⌃⌘S`), floating 52 pt `NSToolbar` (sidebar toggle, title/subtitle, bare `DU0000000` `PAPER` & session text with no green dot or gear button, `List | Gallery` switcher, Quick Look eye, `Back to Today`, `Bell + Lock` capsule, search field), market index strip, 4 page hosts, persistent connection banner & inline Undo note bar, full menu bar (`Simulate` included) & shortcuts, `Auto/Light/Dark` (`⇧⌘L`) Graphite themes, `SimulatedBroker` wired in, headless `scripts/snapshot.sh`, `scripts/make-app.sh`, and `docs/dev/snapshots.tsv`.
- **Read:** `docs/dev/{RULES,ANSWERS}.md` (Rules 12, 14–16), `design/docs/{LIQUID-GLASS-RULES,MACOS27-MEASURED,FEATURE-SPEC}.md` (§1, §8, §9.1, §9.5–9.6), `design/kit/GLASS-KIT.md`, `design/r13/TOOLBAR-FIX.md`, `design/mockup-src/{Q-Peek.src.html,app/core.js}`, `design/mockup-src/app/parts/{chrome,strip}.*`, `design/icon/`.
- **Create:** `Package.swift` (add `KeelApp`), `Sources/KeelApp/{main,AppDelegate,MainWindowController,SidebarViewController,ToolbarController,MarketStripView,BannerAndNoteBarView,MenuController,SnapshotHarness}.swift`, the surfaces and `<Area>Snapshots.swift` files of "Working at the same time", `scripts/snapshot.sh`, `scripts/make-app.sh`, `docs/dev/snapshots.tsv`.
- **Test:** Headless `--snapshot` renders 1440×900 Light & Dark PNGs with `lum(light) - lum(dark) >= 20` and zero on-screen windows/audio/Keychain/`~/Library` side effects (Rule 15, `check-snapshots.py`); `make-app.sh` produces ad-hoc signed `build/Keel.app` with icon and the two `.lproj` folders (`FEATURE-SPEC.md` §1, §8, §9.5–9.6, `TOOLBAR-FIX.md`).
- **Snapshots:** `shell-portfolio`, `shell-trade`, `shell-charts`, `shell-notifications`, `shell-offline-banner`.

### A02 — Portfolio Page: Account Figures, Margin Outlook, What-If, Tables, and Gallery (`ui`)
- **Goal:** Build the Portfolio page in AppKit: 6 hero account tiles, collapsible 7 detail figures, `Margin Outlook` popover, `What-If` stress bar & chart, `Positions` / `Orders` / `Filled` / `Cancelled` `NSTableView`s with sticky 80 pt headers, column chooser, drag-reorder (>4 pt) & edge-resize headers (Symbol pinned first, double-click edge reset), pointer-hover row freeze + price-tick flash, cell pencil-edit, hover actions (`Add…`/`Reduce…`/`Close…`/`Options`), `Modify…` popover, `Cancel Order` alert (`R5`) & two-step `Cancel All`, trade-date groups with subtotals & source pills, and 4-tab `Gallery` tile view.
- **Read:** `design/docs/FEATURE-SPEC.md` (§2, §8, §9.3), `design/kit/GLASS-KIT.md` (R5, R9), `design/mockup-src/app/parts/{account,portfolio}.*`.
- **Create:** `Sources/KeelApp/Portfolio/{PortfolioPageViewController,AccountSummaryView,MarginOutlookPopover,WhatIfStressView,PortfolioTableView,PortfolioGalleryView,ColumnChooserPopover,ModifyOrderPopover,CancelOrderAlert}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** Column header drag (>4 pt) & bounded resize (up to 640 pt, double-click reset, `Esc` revert) + Undo, hover `keepOrder` stability, pencil-edit → Order Window handoff, `Cancel Order` alert having no default Return button (`LIQUID-GLASS-RULES.md` R5, `FEATURE-SPEC.md` §2, §9.3).
- **Snapshots:** `portfolio-positions`, `portfolio-whatif`, `portfolio-orders`, `portfolio-filled`, `portfolio-cancelled`, `portfolio-gallery`, `portfolio-modify-popover`.

### A03 — Watchlist Pane and Core Graphics / `CALayer` Interactive Chart (`ui`)
- **Goal:** Build the lists (`ListPaneView`) and the Trade page around `ChartCanvasView` of `A12`, which draws the chart; this step feeds it, adds the quote header, the chart toolbar and the readouts, and connects its closures to the store. In detail: the list view of `ANSWERS.md`, one view for the sidebar and for the Trade pane (the name with the popover of lists, sortable column heads, bounded drag/resize columns, the add field with its results, list and row menus, IB scanner lists with their own figure, dragging of symbols and lists, `⌥↑`/`⌥↓`), `Manage Lists` sheet, Trade quote header, intervals & pinned `★` toolbar favorites, hollow/filled candles & line mode, 5-session bands & 8:00 PM separators, MA 5/10/20/50/200, Volume & right-edge Volume Profile (`VAP`), visible High/Low leader callouts, click-to-pin bar & volume readout, crosshair, draggable draft/order/alert tags, right-click/`⌥`-click `"Alert at <price>"`, `Measure` ruler, and `Pattern` overlays.
- **Read:** `docs/dev/ANSWERS.md`, `design/docs/{FEATURE-SPEC,HOURS-SPEC}.md` (`FEATURE-SPEC` §3, §4), `design/kit/CHART-KIT-SPEC.md`, `design/mockup-src/app/parts/{watchlist,chart}.*`, `design/mockup-src/kit/keel-chart.js`.
- **Create:** `Sources/KeelApp/Trade/{TradePageViewController,WatchlistPaneView,AddSymbolPopover,ManageListsSheet,ChartToolbarView,ChartReadoutView}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** Crisp Core Graphics rendering in Light/Dark/ud-swap without `NaN`, click-to-pin bar readout (`Esc` unpins), order/alert line drag interactions, right-click 0.05-snapped instant alert + Undo, Watchlist column min/max bounds & `Manage Lists` drag reorder (`CHART-KIT-SPEC.md`, `FEATURE-SPEC.md` §3, §4).
- **Snapshots:** `trade-chart-candles`, `trade-chart-extended-vap`, `trade-chart-measure-pattern`, `trade-manage-lists`, `sidebar-list-sorted`, `sidebar-list-popover`, `sidebar-list-scanner`, `sidebar-add-symbol`, `sidebar-drag-symbol`, `sidebar-drag-list`, `sidebar-drag-refused`.

### A04 — Day Replay Bar, Hide Details, Book/News/Facts/Activity, and Charts Multi-Chart Grid (`ui`)
- **Goal:** Complete the Trade page lower half and the `Charts` multi-chart gallery: collapsible (`⇧⌘R`) 24h Day Replay timeline bar (session bands, P&L curve, event pins, `⌥←`/`⌥→` day step, `1×/10×/60×` controls, monthly P&L calendar popover with `½` half-days, `Back to Today`, and right-end `Hide Details` chevron `⇧⌘Y`), `Book` (mirrored SMART depth ladder + hover-pausable Time & Sales tape), `News` (provider filter, headlines, full article reader, bulletins), `Facts` (fundamentals + 5-session hours bar), `Activity`, Trade `Gallery` mode, and `Charts` 1–16 grid (last-row auto-stretch, `Lens` hover/pin, separate Interval & Crosshair `Sync`, `Arrange`, set tabs that are dragged into their order, `+ Add symbol` `A` `N/16`, `Frozen` offline marks, `Pop Out` auxiliary `NSWindow`s with `⧉` badge, `Keep on Top`, & `Back to Main Window`).
- **Read:** `docs/dev/ANSWERS.md`, `design/docs/{FEATURE-SPEC,HOURS-SPEC}.md` (`FEATURE-SPEC` §3, §5, §8), `design/mockup-src/app/parts/{timeline,detail,hours,grid}.*`.
- **Create:** `Sources/KeelApp/Trade/{ReplayTimelineBarView,ReplayCalendarPopover,OrderBookAndTapeView,NewsReaderView,SymbolFactsAndHoursView,SymbolActivityView,TradeGalleryView}.swift`, `Sources/KeelApp/Charts/{ChartsPageViewController,MultiChartGridView,ChartPopoutWindowController}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** `Hide Details` (`⇧⌘Y`) collapsing lower pane and `⇧⌘R` collapsing replay bar (`ANSWERS.md`, `FEATURE-SPEC.md` §3), tape hover pause & queued badge (`detail.js`), replay calendar day switch gating trading (§3, §8), 1–16 grid last-row stretch, `Lens`, and cross-interval crosshair sync (§5).
- **Snapshots:** `trade-book-and-tape`, `trade-news-reader`, `trade-facts-and-hours`, `trade-replay-calendar`, `trade-hide-details`, `trade-gallery`, `charts-grid-4up`, `charts-grid-lens`.

### A05 — Space Quick Look (`Peek`) Preview Panel Across All 11 Kinds (`ui`)
- **Goal:** Build the 520 pt opaque `Peek` preview panel in AppKit: `Space` / `⌘Y` / toolbar eye / context-menu `Quick Look` docks beside Portfolio, Trade, Charts, and Notifications reflowing tables/galleries without overlap (`PANEL.md` R1), detaches on title-bar drag into a floating `NSPanel` and double-clicks home (`R2`), walks lists/tiles/strip via `↑/↓/←/→` (`R3`) leaving unread notifications unread (`R4`), and renders the `qp-well` plot, 24 pt Bezier leader rail, tabs (`Overview/Book/News/Details`), coverage bar, option time-left strip, cancelled span fade/cap, rejected-stop gap bracket, `Several` comparison table, and bottom command capsules across all 11 kinds.
- **Read:** `design/r13/PANEL.md`, `design/mockup-src/inc/r13/{panel.js,panel.css,panel-*.html}`, `design/mockup-src/inc/r13/kinds/*`, `design/mockup-src/app/parts/inspector.*`.
- **Create:** `Sources/KeelApp/Peek/{PeekContainerController,PeekFloatingPanel,PeekHeaderAndTabsView,PeekStageCanvasView,PeekFactsAndDetailsView,PeekBookAndNewsView,PeekCommandBarView}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** Zero content overlap when docked at 1440 pt (`PANEL.md` R1), zero rail label collisions (36 pt min pitch, `PANEL.md` W.4), Overview zero-scroll fit (`R9`), float/dock round-trip (`R2`), and R4 unread preservation across all 11 kinds.
- **Snapshots:** `peek-stock-position`, `peek-option-position`, `peek-symbol-book`, `peek-working-order`, `peek-fill`, `peek-cancelled`, `peek-notification-reject`, `peek-index`, `peek-several-positions`.

### A06 — Large Order Window (`1040 × 680`), In-Window Review, and `⌘K` Command Palette (`ui`)
- **Goal:** Build the centered `1040 × 680` opaque Order Window sheet over dimmed scrim and the `⌘K` Command Palette popover: header with live quote & `DU0000000` `PAPER`, 440 pt left column (draggable-line candle chart with shaded stop/target zones + Order Book or Option Quote), right 2-column form (18 stock / 10 option flat 6-group type menu with type-select & dimmed reasons, `Shares | $ | Risk $`, `R1`–`R8` inert notes, Bracket Stop & Target, TIF, Trading Hours 5-segment coverage bar, `More from IB` & conditions popover, Modify mode), 112 pt impact footer, in-window Review (`IB preview`/`Keel estimate`, `10378` two-button fix, must-tick `W1`–`W10`, 0.6 s arming delay), and `⌘K` palette.
- **Read:** `docs/dev/ANSWERS.md`, `design/r13/{TICKET,ORDER-TYPES,ORDER-WINDOW-TYPES}.md`, `design/docs/FEATURE-SPEC.md` (§1, §4, §8, §9.2), `design/mockup-src/app/parts/{ticket,review,palette}.*`, `design/mockup-src/Q-Peek.src.html`.
- **Create:** `Sources/KeelApp/Trading/{OrderWindowSheetController,OrderLeftChartAndBookView,OrderFormView,OrderTypeMenuView,OrderConditionsPopover,OrderReviewView,CommandPalettePopover}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** Dragging chart lines updates price fields and vice versa (`FEATURE-SPEC.md` §4, `TICKET.md`), type-select & dimmed reasons in 18+10 menus (`ORDER-TYPES.md`), `W1`–`W10` checkboxes & 0.6 s arming gate (`FEATURE-SPEC` §8, `ORDER-WINDOW-TYPES.md`), `10378` fix buttons (§9.2), and `⌘K` typed order → Review (§1).
- **Snapshots:** `ticket-stock-limit-bracket`, `ticket-order-type-menu`, `ticket-trailing-and-more`, `ticket-review-armed`, `ticket-review-10378`, `palette-typed-order`.

### A07 — Option Chain, Multi-Leg Strategy Builder, and Exercise Flow (`ui`)
- **Goal:** Build the Trade `Options` view (`⌘O`) and right-split Strategy Builder: underlying IV/IV rank/HV/expected-move bar (`Buy shares`/`Sell shares`), expiry chips with DTE/expected-move/Weekly/Monthly/earnings & `←/→`, `Calls | Strike | Puts` table with ITM shading, spot `Buy 100 sh`/`Sell 100 sh` stock-leg row, dashed `±1σ` lines & yellow strike bars, held (`+5`/`−2P`), working (`W`), and non-standard (`Adj`) tags, 8-column chooser popover, Ask/Bid leg click & context menu (single-leg Option Ticket & `Exercise Option` review), and Strategy Builder (6 templates incl. held-stock `Covered Call` & `Protective Put`, 1–4 leg editor, Core Graphics interactive expiry/today `Payoff` chart, 9 risk/greek tiles & naked-call/DTE warnings → Order Window Combo Review).
- **Read:** `docs/dev/ANSWERS.md`, `design/docs/FEATURE-SPEC.md` (§6), `design/mockup-src/app/parts/options.*`.
- **Create:** `Sources/KeelApp/Options/{OptionChainViewController,OptionExpiryStripView,OptionChainTableView,OptionColumnChooserPopover,StrategyBuilderView,StrategyPayoffCanvasView}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** Expiry chip `←/→` stepping, `±1σ` expected-move lines & held `+5`/`−2P` badges, Ask/Bid stacking & `Buy 100 sh` buy-write/collar leg addition, Strategy Builder payoff hover readout & Combo Review handoff, and early Exercise confirmation (`FEATURE-SPEC.md` §6).
- **Snapshots:** `options-chain`, `options-strategy-iron-condor`, `options-strategy-covered-call`, `options-ticket-review`.

### A08 — New Alert Window (`1180 × 744`), Bell Popover, and Notifications Reading Page (`ui`)
- **Goal:** Build the `1180 × 744` `New Alert` / `Edit Alert` sheet (`ALERTS2.md`), toolbar Bell popover (`Notifications | Alerts` with red urgent badge), and `⇧⌘N` 3-column Notifications page: subject picker, left 5-day 1h Core Graphics preview chart (level/range/MA/BOLL overlay or RSI/MACD/KDJ subpane, filled sound dots & hollow quiet rings, `"Would have sounded ..."` summary), right 33-kind grouped `"Alert me when"` grid (`←/→/↑/↓`), inline editable sentence tokens & pop-ups, `Only Once`/`Once a Day`/`Every Time` buttons with preview counts (`1/2/3`), `Hours`, `Note`; Bell popover filters/switches/Undo; and 3-column Notifications page (`Needs Action` open by default, `Today / Yesterday / This Week` middle list, right reading detail with primary fix button, timeline, alert sparkline, and `↑/↓/Return/U/Delete`).
- **Read:** `docs/dev/ANSWERS.md`, `design/r13/{ALERTS2,ALERTS}.md`, `design/docs/FEATURE-SPEC.md` (§1, §7), `design/mockup-src/app/parts/{alertwin,notifications}.*`.
- **Create:** `Sources/KeelApp/Alerts/{AlertWindowSheetController,AlertPreviewChartView,AlertKindGridView,AlertSentenceRowView,BellPopoverController,NotificationsPageViewController}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** Grid keyboard navigation & live preview dot/ring recounting as tokens/repeat rules change (`ALERTS2.md`), `Edit…` round-trip from Bell/Chart tag, `Delete` Undo note without touching fills/orders (`FEATURE-SPEC.md` §7), and `Needs Action` → `"Fix and Send Again…"` / `"I've Handled It"` flow (§1, §7).
- **Snapshots:** `alert-window-price`, `alert-window-rsi-pane`, `alert-window-position`, `bell-popover-alerts`, `notifications-page-reject`.

### A09 — 6-Pane Settings Window, Lock Screen (`Q-L6-Stock`), Shortcuts, and About (`ui`)
- **Goal:** Build the `Settings` auxiliary `NSWindow` (`⌘,`), `Q-L6-Stock` opaque Lock Screen cover (`⌘L`), `Keyboard Shortcuts` searchable 4-column window (`?`), and `About Keel`: all 6 Settings panes (`General` with launch-page choice, the language (Follow macOS, English, Simplified Chinese), & drag-to-reorder Market Strip chips + mini-chart/hide switches; `Trading`; `Notifications`; `Privacy and Security` with Change PIN & `Lock Screen Stocks` `+` 400 ms search popover and `-`/Delete list; `Connection` with read-only Gateway info & Flex XML/CSV import; `Data Budget` meters); opaque Lock cover hiding app from Accessibility (`setAccessibilityHidden(true)`), drawing 15m live-last-bar candles, neutral last tag, time-only X axis, 9 built-in + user stock picker, 6 PIN cells, lockout timer, Touch ID button, and `Forgot PIN?` → `Type RESET` dialog.
- **Read:** `docs/dev/{RULES,ANSWERS}.md` (Rules 15, 16), `design/docs/{LOCK-SPEC,FEATURE-SPEC}.md` (`FEATURE-SPEC` §1, §2, §9.4–9.6), `design/r13/{LOCK-SYMBOLS,LOCK6-IB}.md`, `design/kit/GLASS-KIT.md` (R7, R8), `design/mockup-src/app/parts/{settings,locklist,lock,redact,chrome}.*`.
- **Create:** `Sources/KeelApp/Workspace/{SettingsWindowController,MarketStripReorderView,LockScreenStocksView,ChangePinSheet,LockScreenCoverView,LockCandleChartView,ResetKeelDialog,ShortcutsWindowController,AboutWindowController}.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Test:** Main window inactive styling when Settings is key (`GLASS-KIT.md` R7), Market Strip drag & `⌘←`/`⌘→` reorder (`ANSWERS.md`), `Lock Screen Stocks` `+` search & Undo remove (`LOCK-SYMBOLS.md`), Lock cover hiding underlying accessibility tree & menus while keeping stock picker usable during lockout (`LOCK-SPEC.md` §2–5, Rule 15).
- **Snapshots:** `settings-general-strip`, `settings-privacy-lockstocks`, `settings-connection-budget`, `lock-screen-stock`, `lock-screen-picker-lockout`, `shortcuts-sheet`.

### A14 — The Faults Found While Building the Pages (`ui`, beside `A10`)
- **Goal:** Each page was built and checked alone. What their builders found outside their own files, and what the coordinator saw when the pictures were laid beside the prototype's, is repaired here. `A10` works at the same time on the two languages, VoiceOver and the wording of all pages: keep every change of yours small and in its place, do not move or rename code, and do not reformat.
- **The list, first part:** every point under `A14` in `docs/dev/ANSWERS.md`, and the countdown in the tiles of Charts (the line after it).
- **Second part, seen in the pictures** (`reference/snap/current/<name>-dark.png` beside `reference/ui-shots/<name>-dark.png`; the prototype's picture has a menu bar of 24 pt on top):
  1. Portfolio beside the docked panel (`peek-stock-position`, `peek-option-position`): the buttons of the selected row cover the percentage of `Unrealized`. The prototype keeps 198 pt for them, with 2 pt between the buttons and 4 pt inside (`fitPos` and `.pk-dock .pf-acts` in `design/mockup-src/Q-Peek.src.html`). `Columns...` is cut off at the right edge, because `All | Stocks | Options` is wider than the prototype's. The account line needs three rows, the prototype two.
  2. The eye in the toolbar stays an open eye while the panel is open and only looks pressed (`shell.eyeCls`). The shut eye belongs to the locked window (`design/mockup-src/app/parts/redact.css`, section 5).
  3. The sidebar marks the row of the selected symbol on every page while the panel previews it (`peek-symbol-book`: `AMZN`).
  4. Preview of an alert (`alert-window-rsi-pane`): the filled dot looks smaller than the quiet ring. Both have the radius 4.5 and a rim of 1.5 in `warning`; only the filling differs, `warning` when it sounds and `panel` when it stays quiet (`.aw-mk` in `alertwin.css`; `ChartOverlays.drawAlertPreviewCircle`).
  5. The sample alerts carry the dates of the prototype's data: `NVDA rises above 190.00` was set on Nov 30, not on Dec 4 (`trade-activity`).
  6. Rows that are current or highlighted: `theme.selectedRowOverlay` on every surface (sidebar, popover, sheet, settings list), `glassSelectedPill` only for the chosen segment of a glass control, `selectedRowUnfocused` only where a fill must cover text. The icon of the Trade page is `KeelDrawing.candlesSymbolName`, also in menus and in the palette.
  7. The `IB` tag of the scanner lists in the list popover is lighter than the popover, and its text has the ink color (`sidebar-list-popover`).
  8. Order review and ticket (`ticket-review-armed`): the strip `If it fills` and the table above it show the same range for the commission (`Est. $0.35 – $0.65`), which `TicketCalculator.estimateWhatIf` gives.
  9. Palette with a typed order (`palette-typed-order`): the lines are `Order  Limit 184.00 · stop 180.00`, `Time in force  Day`, `Trading hours`, `Amount`, `Loss at the stop`; the chosen card is filled as a whole.
  10. Prices with four digits (`peek-index`: SPX): the last-price label on the axis is cut off (`6,151....`). The axis is as wide as its widest label needs, in every chart and tile.
  11. The chosen index in the strip has the gray fill of the prototype, not the accent color (`peek-index`). In the line above the chart, the date is the first thing to go when the width is short, so that `MA 20` and `MA 50` stay.
- **How:** One point after the other: see whether it is still there, in the code and in the picture; where a view model or a calculation decides, write the test first and see it fail; repair it; draw the picture again and compare it with the prototype's. A point that turns out to be right already is not changed. Where a point says to measure, the report gives the numbers before and after.
- **Do not:** change the design, add features, begin with the languages or with VoiceOver (`A10`), or touch `Sources/KeelIB/` (`T12` and `T20` work there at the same time).
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, the reports `A02` to `A09`, the files of the points.
- **Snapshots:** new names for what no picture shows yet: `charts-set-overflow-menu` (the pull-down with the scanner lists), `menu-submenu-open`, `portfolio-peek-narrow` (Portfolio beside the panel at the smallest window width).
- **Report:** a table with one line for each point: repaired (where), already right, or not possible (why).

### A15 — Refresh Only What Is on Screen (`ui`, beside `A10`, `A14` and `A16`)
- **Why:** On 2026-12-22 the app was opened for the first time (simulated data, Portfolio, nothing touched). It kept 70 to 85 % of a core busy, the optimized build as much as the debug build, and clicks had to wait. Every message of the broker ends in `KeelStore.bumpVersion()`, which calls all 24 observers, and each rebuilds its whole view model: also Trade with its chart and gallery (10 % of the time), the closed preview panel (22 %) and the closed Settings window (15 %). `MenuController` even puts up a new `NSApp.mainMenu` with every price, so a menu that was just opened is gone before anything can be chosen: the menu bar cannot be used. A real Gateway sends many times more messages.
- **Goal:** The work depends on what is on screen and on the clock, not on the number of messages.
- **The rules:**
  1. *Numbers are collected.* Messages that only change numbers (`quoteUpdated`, `depthUpdated`, `tradePrint`, `liveBarUpdated`, `optionGreeksUpdated`, positions, account values, P&L, the data budget) change the store at once, but the observers hear of them together, at most five times a second. The last change of a burst always arrives. Everything else is told at once, with the numbers collected so far: what the user did, orders, fills, rejections, the connection, notifications, an alert that sounds, frames of a replay.
  2. *Only what can be seen is refreshed.* A page that is not open, the lower tab that is not chosen, a closed window, panel, popover, sheet or palette builds nothing. What becomes visible is refreshed before it is drawn.
  3. *No work twice.* One refresh builds a view model once, also when two views need it. What does not change with a price (menus, names of lists, settings, texts, the theme) is not built again with every price. The menu bar is replaced only when its content has changed, and never while one of its menus is open. A fifth of the time went into `Contract.normalizeUSSymbol` and `OptionSpec.normalizeExpiry`, which run again for every quote that is looked up: a contract is made normal once, when it is created or decoded. `BarGenerator.quote` and `CanonicalMarket.timelineEvents` of the simulated market are asked once for each step of the market.
  4. *No alert is missed.* The alerts on a symbol are evaluated with every message of that symbol, also between two refreshes; a price does not set off the evaluation of alerts on other symbols.
- **How:** `addObserver` takes a closure that says whether its surface can be seen; the store asks it before it calls. The pace is a parameter of the store's initializer, and "at once" is its default, so tests and pictures stay as they are; `AppDelegate` passes five a second. The interval is measured with the store's `KeelClock`, so that a test can step it. In the controllers change little more than the line that registers the observer: `A10` and `A14` change the same files at the same time.
- **Two numbers for one thing, seen in the opened app at the same moment:** the row of NVDA says `+4,824.00`, the preview panel `+4,740.00`; `Total` of the positions says `+6,159.60` for the day, the account line above `+5,644.60` (that one may come from the wrong day, see `A16`). A position has one value, one day P&L and one unrealized P&L in the store, and every surface shows those (`reqPnLSingle` and `reqPnL` send them once a second); the total of the rows and the account line come from the same moment. The simulated broker keeps them equal: the P&L of the account is the sum of its positions plus what was realized today.
- **Two lines on the console when it opens:** `Illegal NSTableView data source (PortfolioCanvasNSTableView) ... Must implement numberOfRowsInTableView:` and `This NSLayoutConstraint is being configured with a constant that exceeds internal limits`. Find both causes. A row chosen through accessibility (`AXSelected` on the row) becomes the selected row of the store.
- **Test:** five hundred quotes inside one interval call an observer once; a fill inside the interval calls it at once and brings the quotes along; a surface that cannot be seen is never called, and is called when it becomes visible; an alert that only one quote in the middle of an interval touches does sound; the last quote of a burst arrives; the numbers of a position are equal in the row, the panel, the ticket and the total.
- **Report:** the number of view models built for one hundred quotes with Portfolio, Trade, and Charts with nine tiles on screen, before and after. The coordinator measures the opened app; the aim there is less than a tenth of a core on Portfolio with nothing touched.
- **Do not:** change the design, open the app with a window (Rule 15), or touch `Sources/KeelIB/`.
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, `Sources/KeelCore/KeelStore.swift` (`start`, `processBrokerEvent`, `bumpVersion`), every caller of `addObserver`.
- **Snapshots:** no new names; all pictures stay as they are.

### A16 — The Real Effects of the Opened App (`ui`, beside `A10`, `A14` and `A15`)
- **Why:** `AppDelegate` opens the window with `SystemEffects.silent()`, the stand-ins of the tests. So nothing sounds, macOS shows no notification and no badge, `Copy` copies nothing, the PIN is forgotten when the app quits, and `Unlock with Touch ID` unlocks without asking for a finger.
- **Goal:** The opened app has the real effects. Tests, `isHeadless` and `--snapshot` keep the silent ones (Rule 15).
- **Create:** `Sources/KeelApp/Support/LiveSystemEffects.swift` (`SystemEffects.live()`):
  1. *Sound:* short sounds that macOS brings along (`NSSound(named:)`), one for each `KeelSoundCue`, easy to tell apart: a fill, an alert and a rejection never sound alike; locking and unlocking are two soft clicks (`LOCK-SPEC.md`). A sound that is playing is not started again on top of itself.
  2. *Notifications:* `UNUserNotificationCenter`, one entry for each `SystemNotificationRequest`, removed when it is read in Keel. macOS is asked for permission when the first one is to be posted or when the user turns `Send to macOS` on, never at launch. Without permission Keel goes on alone, and Settings says so in the line that is there. A click on a notification brings the window to the front and opens what the entry in Keel opens. The badge is the number of unread entries.
  3. *Clipboard:* `NSPasteboard.general`.
  4. *Secrets and Touch ID:* `FileSecretStore` (the Keychain until 2026-12-23, when the owner ruled it out: Rule 21) and `LocalAuthenticationBiometricAuth`. Without a sensor, or when the check is not possible, the button is not offered and the PIN is asked for; it never unlocks without a check.
- **The sample day:** the simulated broker lives on the day of the prototype (Friday, December 4, 2026, 1:52 PM in New York), but the opened app gives it the clock of the Mac: `Filled` is empty although something was realized today, the account values are `as of 1:50 PM` while it is 12:14, and the option of the sample position has expired. With the simulated broker the app runs on a clock that starts at `TestClock.canonicalNow` and goes on at the pace of the real one (a small `KeelClock` in `KeelDomain`), for the broker and for the store. Where a view asks `Date()` it asks the store's clock.
- **What stays from one start to the next:** settings, lists, layouts, alerts and the symbols of the lock screen. The fills, the finished orders and the notifications of the simulated account belong to the sample day: they lie in a folder of their own inside Keel's, and every start begins with the sample again. A second start after orders were placed, and one after a crash in the middle of writing, open with everything in place.
- **Quit:** what is still being written is finished before the app ends (`applicationShouldTerminate` answers later, two seconds at most), and the broker is disconnected.
- **The bundle:** `scripts/make-app.sh` builds with `-c release`; `--debug` keeps today's way. The checks of the bundle use what is there already.
- **Test:** which sound belongs to which cue, and that all differ where they must; the content of a notification for each kind; no permission asked at launch; no biometric check means no unlocking; the clock of the sample day starts at the right moment and runs; two starts on one folder with orders placed in between; quitting waits for a write. The live classes themselves are never used by a test: what decides stands in small functions of its own.
- **Do not:** change the design, open the app with a window, play a sound, post a notification, or touch the Keychain, Touch ID or the Library folder (Rule 15).
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, `design/docs/LOCK-SPEC.md`, `Sources/KeelCore/SystemEffects.swift`, `Sources/KeelStorage/{DiskStore,Lock/SecretStore}.swift`, `Sources/KeelApp/AppDelegate.swift`, `scripts/make-app.sh`.
- **Snapshots:** no new names; all pictures stay as they are.

### One Source for Every Number: `T26`, `T27`, `A17` to `A20`, `A22`
**Why (2026-12-22, seen in the opened app):** the order book and the trades never move, because nobody subscribes to them. The cause is wider: `KeelCore` and `KeelApp` ask the invented market of `KeelSimulate` directly, about 280 times in 24 files (`CanonicalMarket`, `BarGenerator`, `ChainAndBookGenerator`, `NewsAndScannerDataset`), although section 1.2 says that everything above the broker boundary reaches market, account and order state exclusively through `KeelBroker`. The app never calls `subscribeDepth`, `subscribeTimeAndSales`, `unsubscribeQuotes`, `volumeProfile`, `calculateOptionModel`, `scannerDescriptors` or `quoteAtFill`. With a real account it would show invented numbers.
**The rule from now on:** a number, a name, a time or a symbol on screen comes from `KeelBroker`, from Keel's own files, or from a calculation with those. What has not arrived yet is shown as not there (`—`; a chart keeps its frame and says `phrase.waitingHistory`), what the Gateway refuses says so in one sentence, and nothing is ever made up. `docs/dev/accept.sh` checks which files name the invented market: `docs/dev/sample-exceptions.tsv` lists those that still may, each with the step that cleans it; when that step's report exists its files are no longer excused.
**The order:** `T26` and `T27` now, side by side; then `A17`, `A18`, `A19` and `A20` side by side, each with its own files; `A22` shuts the boundary.

### T26 — What the Broker Still Has to Offer (`logic`, beside `T27`)
- **Goal:** What views take from the invented market because `KeelBroker` has no function for it, or because nobody has written the calculation, exists.
- **`KeelBroker`** (each with a default in the protocol extension that throws, so nothing else has to change, and an implementation in `SimulatedBroker` that gives the values the views show today):
  1. `func tradingSchedule(for contract: Contract, lastDays: Int) async throws -> [HistoricalDaySchedule]`: the sessions of past days, for `SessionSchedule.applyingHistoricalSchedule` (IB: historical data, `SCHEDULE`; `GATEWAY-FACTS.md`, "Past sessions").
  2. `func volatilityHistory(for contract: Contract, kind: VolatilityKind, lastDays: Int) async throws -> [VolatilityPoint]` with the kinds implied and realized (IB: daily bars of `OPTION_IMPLIED_VOLATILITY` and `HISTORICAL_VOLATILITY`).
  3. `func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async` with the roles `foreground` and `alert`; the old function means `foreground`. The simulated broker counts them the way `MarketDataBudget` does: a line that only an alert needs is the first to go.
- **Calculations in `KeelDomain`** (pure, new files, no singletons, no sample):
  1. `Charts/BarStatistics.swift`: out of bars and, where it is there, a quote: open, high, low, close, volume, VWAP and change of a trade date up to a moment; 52-week range and average volume out of daily bars; `n` points for a small chart; volume by price in `n` bins for one day, by session; IV rank and percentile.
  2. `Hours/TradingCalendar.swift`: over a `SessionSchedule` and the store's clock: today's trade date, the trading day before and after, half days, holidays with their names, the sessions of a trade date with their times, which trade date and session a moment belongs to, the weeks of a month for the calendar of the replay. `TradeDate` everywhere; no number of days counted from the sample day (`mockDayOffset`).
  3. `Portfolio/PastAccount.swift`: positions, day P&L, realized P&L and net liquidation at a past moment, out of the positions and the account now, the fills since then, and a price for each contract at that moment. It says which trade dates are known: a day whose fills are not all known (`OrderLedger` remembers the trade dates it was given a complete answer for, from the Gateway or a statement) has candles but no positions and no P&L.
- **Test:** the sample gives the numbers that `CanonicalMarket` and `BarGenerator` give (`dayStats`, `week52Range`, `sparkline`, `volumeProfile`, `dayInfo`, `replayCalendar`, `accountAt`, `positionsAt`), and a second market made up in the test, with another account, other symbols and another year, gives its own; a day without fills in the ledger is unknown, not empty.
- **Do not:** touch `Sources/KeelCore/`, `Sources/KeelApp/` or `Sources/KeelIB/`.
- **Read:** `docs/dev/{RULES,ANSWERS,GATEWAY-FACTS}.md`, `design/docs/HOURS-SPEC.md`, `Sources/KeelDomain/{Broker,Hours,Portfolio,Charts}/`, `Sources/KeelSimulate/{CanonicalMarket,BarGenerator,SimulatedBroker}.swift`.

### T27 — One Place for Market Data (`logic`, beside `T26`)
- **Goal:** `MarketHub` in `Sources/KeelCore/Market/` is the only reader of the market functions of `KeelBroker`. It keeps what arrived in memory, so that view models can go on being built at once, without waiting; it asks for exactly what the surfaces on screen need, and gives it back when nobody needs it.
- **Create:** `Sources/KeelCore/Market/{MarketHub,MarketNeed,SeriesStore,SymbolDirectory}.swift`, `Tests/KeelCoreTests/{MarketHubTests,OtherMarketBroker}.swift`. In `KeelStore.swift` only this: it owns a hub (`market`), starts and stops it, hands it every event of the broker, and tells its observers when the hub changed. No view model changes in this step.
- **Needs.** A surface says as a whole what it needs, `setNeeds(_ needs: Set<MarketNeed>, for: MarketSurface)`, and `release(_:)` when it is hidden. A need is one of: the facts of a symbol, a quote, a quote for an alert, the order book, the trades, a series of bars (contract, interval, hours, live or not), volume by price, the past sessions, the volatility history, the expirations, one chain, the headlines, a scan. The hub takes them all together:
  1. What is new is asked for once, however many surfaces need it; what nobody needs any more is given back three seconds later, so that turning a page and coming back asks nothing again.
  2. At most three books and five streams of trades at a time (IB's limits): the surface that asked last gets one, the oldest loses it and its reading says why. A book is given back only after its first rows have arrived: IB ignores an earlier cancel and keeps the place occupied (`IB-INTERFACES.md`, "Depth").
  3. After a lost connection everything that is needed is asked for again; what was there stays readable, with the time it is from. The facts of a symbol are asked for once a trade date and kept in `contracts.json` and `market-rules.json` (`DiskStore`).
  4. An answer that comes late, for something that has been asked for again since, never replaces the newer one.
  5. Series that nobody needs stay in memory up to sixty; of the trades the last five hundred for each contract.
- **Reading** never waits and starts nothing: `facts(_:)`, `contract(_:)`, `quote(_:)`, `book(_:)`, `trades(_:)`, `bars(_:)`, `volumeByPrice(_:)`, `volatility(_:)`, `expirations(_:)`, `chain(_:expiry:)`, `headlines(_:)`, `scan(_:)`. What is asked for has three states: `waiting`, `ready(value, asOf)`, `refused(BrokerError)`. `loadOlder(_:)` brings the bars before the first one, `search(_:)` the matches of a text (one question a second, the newest text wins), `article(_:)` a story. `settled()` returns when nothing is on its way: tests and `SnapshotHarness` wait for it before they draw.
- **What moves:** `liveBarUpdated` replaces or adds the last bar; the last point of a series without a live stream follows the quote; `depthUpdated`, `tradePrint`, `quoteUpdated` and `optionGreeksUpdated` go where they belong, by contract id.
- **Instead of the invented market** (for `A17` to `A20`; if a view needs something that is missing here, add it to the hub, not around it):
  - `CanonicalMarket.instrument`, `.contract`, `.allSymbols` → `facts`, `contract`, the lists and positions of the store, `search`
  - `BarGenerator.quote`, `.price` → `quote`; the price at a past moment → the bars of that day
  - `BarGenerator.bars` → a need and `bars`; `.dayStats`, `.week52Range`, `.sparkline`, `.volumeProfile` → `BarStatistics` (`T26`) over the quote, the facts and the bars; `.volatilityHistory` → `volatility`
  - `.dayInfo`, `.sessionSchedule`, `.tradeDateOffset`, `.isTradingDay`, `.previousTradingDay`, `.closeMinuteET`, `.canonicalTradeDate`, `.canonicalMinuteET`, `TradeDate(mockDayOffset:)` → `TradingCalendar` (`T26`) with the store's clock
  - `.accountAt`, `.positionsAt` → `PastAccount` (`T26`); `.timelineEvents` → the fills, orders, alerts and notifications Keel has of that day
  - `ChainAndBookGenerator.optionChain`, `.orderBook`, `.timeAndSales` → `chain`, `book`, `trades`; `NewsAndScannerDataset` → `headlines`, `article`, `scan`, and `store.liveBulletins`
  - `CanonicalMarket.accountFigures` → `store.liveAccount`; the sample's lists, alerts and notifications → `DemoContent` (`A18`)
- **Test,** with `OtherMarketBroker`, a broker for tests that has nothing in common with the sample (other account, symbols like `ZZTA`, prices around 7 and 3,000, another date; it can be slow, silent, or refuse) and counts what it is asked: a need of two surfaces is one question; giving back after three seconds, and not when it is needed again before; the fourth book; asking again after an outage; the late answer; the silent broker gives `waiting` and no number; facts come from the disk on the next start; paging back joins without a gap or a double bar; `settled()`.
- **Read:** `docs/dev/{RULES,ANSWERS,GATEWAY-FACTS}.md`, `Sources/KeelDomain/Broker/`, `Sources/KeelCore/KeelStore.swift`, `Sources/KeelStorage/DiskStore.swift`, `Sources/KeelIB/{PacingScheduler,MarketDataBudget}.swift` (what a question costs).

### What `A17`, `A18`, `A19` and `A20` Have in Common
- Each takes its files off the invented market, with the list at the end of `T27`, and changes no design: every picture stays as it is (`SnapshotHarness` waits for `settled()`), except where the picture showed something that was never asked for.
- A surface gives its needs when it becomes visible and releases them when it is hidden, at the place where `A15` decides whether it is refreshed.
- Each view model is tested with `OtherMarketBroker` as well: it shows that market's numbers, then its next numbers after a step, `—` with the silent one, and the sentence of a refusal; no symbol, number or date of the sample appears.
- They run at the same time. `KeelStore.swift` belongs to `A18`; the others add to it only the lines they need. When a view model needs a new function of the hub, it goes into a file of its own (`Sources/KeelCore/Market/MarketHub+<Step>.swift`).

### A17 — Charts and Replay from the Broker (`ui`, beside `A18`, `A19`, `A20`)
- **Files:** `ViewModels/{TradeChartViewModel,ChartsGridViewModel}.swift`, `ReplayEngine.swift`, `Workspace/{LockScreenViewModel,AlertWindowViewModel,NotificationsViewModel}.swift` (they ask the broker themselves: through the hub now), `KeelApp/Trade/{TradePageViewController,ReplayTimelineBarView,ReplayCalendarPopover}.swift`, `KeelApp/Workspace/LockScreenCoverView.swift`, `KeelApp/Charts/`.
- **Charts:** the bars that fit the width first, older ones when the user scrolls or zooms out to the left edge, live ones at the right; the interval menu, the hours and the comparison ask for their own series. Options have no daily, weekly or monthly bars at IB: those intervals are dimmed with the reason. Volume by price is IB's for the last five days and Keel's own for one chosen day.
- **Replay:** a past day is a `TradeDate`; the candles are the one-minute bars of that day with its real sessions (`tradingSchedule`); positions, account and P&L come from `PastAccount`; a day whose fills are not known shows candles and `—`, and its cell in the calendar has no colour. The marks on the timeline come from Keel's own files. The simulated ledger holds the fills of the sample's past days, so the pictures of the replay stay.
- **From the report of `T26` (2026-12-22):**
  1. No trade date counts as known yet. The replay needs it: `OrderLedger.recordGatewayExecutions` is called with every complete answer of the broker for a day, once more after 8:00 PM Eastern, and the simulated ledger marks its past days.
  2. For past days of the sample, `PastAccount` gives another day P&L and net liquidation than `CanonicalMarket.accountAt`, because the sample took them from an invented curve that its own fills and prices do not add up to. The computed figures are right: the pictures of the replay change with them, and the report says which. Today's figures of the sample fit with `countsCommissions: false`; the default stays true, because IB's average cost includes commissions.

### A18 — The Store, Lists, Strip and Portfolio from the Broker (`ui`, beside `A17`, `A19`, `A20`)
- **Files:** `KeelStore.swift`, `MarketStripViewModel.swift`, `ViewModels/{WatchlistViewModel,PortfolioViewModel,AccountHeaderViewModel}.swift`, `Workspace/EngineText.swift`, `KeelApp/Trade/{ListPaneView,AddSymbolPopover}.swift`, `KeelApp/Portfolio/`.
- **The store:** `quote(for:)` returns what the broker sent and nothing else. `DemoContent` (in `KeelSimulate`) holds the sample's lists, alerts and notifications; only who chooses the simulated broker passes it to the store. Without it a first start has one empty list called `Mine`, the index strip, no alert and no notification, and every page has its empty state.
- **Names and search:** the name and the exchange of a symbol are IB's (`facts`), kept on disk. Adding a symbol searches at IB; symbols of the lists and positions come first, at once.
- **Lists and strip:** quotes for the rows of the list that is shown (all of them: it can be sorted by change), the strip, the positions, the working orders and the alerts; the small charts are today's five-minute bars. Scanner lists come from `runScanner`, their names from `scannerDescriptors`.
- **Portfolio:** every figure of the account from `AccountFigures`; the figures of a position from the position and its quote; the gallery's small charts from bars.

### A19 — Book, Trades, Options and the Order Window from the Broker (`ui`, beside `A17`, `A18`, `A20`)
- **Files:** `ViewModels/TradeDetailViewModel.swift`, `Trading/KeelStoreTrading.swift`, `Trading/{OptionChainViewModel,StrategyBuilderViewModel,OrderTicketViewModel}.swift`, `KeelApp/Options/`, `KeelApp/Trading/{OrderWindowSheetController,OrderLeftChartAndBookView}.swift`, `KeelApp/Trade/TradeDetailViewController.swift`, `KeelApp/Trade/NewsReaderView.swift`.
- **Book and trades** are subscribed while they can be seen (the Book tab, the left side of the order window), move with every message, and are given back; the sentence about exchanges without a depth subscription is IB's notice 2152. A fourth book says that IB gives three at a time.
- **Options:** expirations, strikes, quotes and Greeks through the hub, quotes only for the rows that can be seen; the price at a volatility and the volatility at a price from `calculateOptionModel`; IV rank from the volatility history; the days left are counted from the store's clock.
- **Order window:** last, bid, ask, the small chart and the book of the contract in the ticket; `OptionContract` and expirations never from the sample. A fill shows the quote at that moment (`quoteAtFill`) where the design has it.

### A20 — The Preview Panel from the Broker (`ui`, beside `A17`, `A18`, `A19`)
- **Files:** `KeelCore/Peek/`, `KeelApp/Peek/`.
- The panel needs only what its open tab shows, and only while it is open; moving to the next row with the arrow keys keeps what is there until the new values have arrived, and marks nothing as new that is old. Its book, chart, chain, news and facts are the hub's; the sentence about past days follows `PastAccount`.

### A21 — The Commands of macOS and What the Walk Through the App Showed (`ui`)
- **Why:** the coordinator opened the app and walked through it on 2026-12-22. The items below were seen there; none can be seen in a picture.
- **Points:**
  1. *The commands every Mac app has do nothing:* the items `Quit`, `Hide`, `Close Window`, `Minimize`, `Zoom`, `Enter Full Screen` and `Help` have no action (`KeelMenus.swift`), so ⌘Q does not quit. They get AppKit's own selectors with no target (`terminate:`, `hide:`, `performClose:`, `performMiniaturize:`, `performZoom:`, `toggleFullScreen:`); macOS then stops adding a second `Enter Full Screen`. `Hide Others` and `Show All` belong into the menu too. `Help` holds what has an effect; an item without one is removed. ⌘W closes what lies in front.
  2. *The Edit menu takes the keys away from text fields:* `Cut`, `Copy`, `Paste`, `Select All` and, while text is being edited, `Undo` and `Redo` go to the first responder. Outside a text field `Copy` copies what the menu of the selected row copies; without a selection it is dimmed.
  3. *Two boxes for one popover:* beside the real popover the shell draws a second card with the raw id (`portfolio.columns`, `portfolio.modify`), because `MainWindowController` makes a box for every id it does not know. The boxes for unknown popovers and sheets go away (`SimpleNamedSurfaceView`). A test opens every popover, sheet and window that the code can open and finds exactly one real view for each.
  4. `Export…` and `Customize Toolbar…` are dimmed (decided on 2026-12-20: no design exists); today they open an empty sheet.
  5. *Settings, Keyboard Shortcuts and About are windows of their own* in the opened app: they can be moved and closed, stand in the Window menu and do not cover the main window. The pictures keep the drawn card.
  6. *Locking without a PIN:* the note that asks for one is posted inside Settings, which is closed, so the lock button seems dead. It opens Settings at `Privacy and Security`, where the note stands.
  7. While a sheet or a question is open, what lies behind it is not reachable for VoiceOver either, and neither is the page behind the lock screen. A button has a spoken name in every state (`portfolio.hideHint` was read out as a key).
  8. The note `Sent to IBKR…` changes with its order: filled, cancelled or rejected, it says so or goes away.
  9. The review says `IB preview` above, and `Initial margin … Keel estimate` below: one word for one source (`OrderReviewViewModel`; mockup: `ticket-review-armed-dark.png`).
- **Test:** the selector of each standard item, and that no enabled item of the menu bar is without an effect (every `CommandId` the menu holds); the list of ids of point 3; copying in a text field and outside; the states of the note.
- **Do not:** change the design, or open the app with a window (Rule 15).
- **Read:** `docs/dev/{RULES,ANSWERS}.md`, `Sources/KeelUI/Layers/KeelMenus.swift`, `Sources/KeelCore/CommandRouter.swift`, `Sources/KeelApp/{MainWindowController,MenuController,AppDelegate}.swift`, `design/docs/LIQUID-GLASS-RULES.md` (menus, windows).
- **Snapshots:** no new names; all pictures stay as they are.
- **Also (found on 2026-12-22, when several sessions tested at once):** the check in `Tests/KeelUITests/ChartCanvasTests.swift` that sixteen chart tiles are drawn in less than 100 ms measures the time on the clock and fails when the computer is busy. It measures the time of its own work instead (`clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)`), with the same limit.
- **Also (from the reports of `A10`, `A14` and `A15`, 2026-12-22):**
  1. A main window that is minimized or fully covered still refreshes. It does not (`NSWindow.occlusionState`); what changed meanwhile is there when it is seen again.
  2. The heading of an index in the preview panel shows `Show SPY` and `Alert...` where the prototype has the sentence that an index cannot be traded (`peek-index`).
  3. Text still cut off: the title of a rejected order in the narrow list (in both languages), a long company name in Add Symbol, the header behind the small alert window; in English also `5 streams max (shared with TWS)` beside the preview panel and long titles in the list of notifications.
  4. In Chinese, the row for the regular session in the preview of an index has no progress bar; in English it has one.

### T28 — A Person in Front of the Real Window (`logic`, brought in by the coordinator)
- **What it is:** `Tests/KeelAppTests/Support/AppUser.swift` opens the whole app on the simulated market in a window that is never shown, and uses it with real events: `click`, `press`, `type`, `drag`, `chooses("View", "Trade")`; it says what can be seen (`nowSees`, `nowMisses`) and who has the keyboard. While a button is down the market moves, as in life. `Tests/KeelAppTests/Using/` holds the tests that use it, one file per area. Rule 19 says when to use it.
- **State on 2026-12-22:** the worst findings of the first walk are written down as tests inside `withKnownIssue`; the step that repairs one takes the wrapper away.

### What the First Walk Showed: `A24` to `A32` (`ui`, side by side, after `A17` to `A21`)
On 2026-12-22 the opened app was used by six sessions the way a person uses it, for the first time. 750 tests and 326 pictures were green, and yet nobody could type a quantity into the order window. `docs/dev/reviews/WALK-1.md` lists the 164 findings (`S` window, `P` Portfolio, `T` Trade, `O` orders, `C` Charts and preview, `A` alerts and settings). Each belongs to exactly one of the steps below. For all of them:
- **Repeat first.** Open your copy with the hidden hand (`docs/dev/hand/README.md`) and do the steps of your findings before you change anything. What the newest `main` has repaired already is only noted. What cannot be repeated is said, with what you tried.
- **Repair the cause.** Many findings are one mistake seen in several places. Look for the same mistake where nobody has looked yet, inside your area.
- **Test like a person.** Every finding gets a test that uses the real window (`Tests/KeelAppTests/Support/AppUser.swift`, Rule 19) in the file of its area under `Tests/KeelAppTests/Using/`; the name of the test begins with the number of the finding. A known issue of yours (`withKnownIssue`) loses its wrapper. If your change also ends a known issue of another step, take that wrapper away too.
- **Stay in your part.** The first three steps own a mechanism in the whole app, the others own pages. Meet a fault that belongs to another step's mechanism, leave it, and name it in your report. The texts and the layout are those of the prototype; where a repair needs a new sentence it exists in both languages. Where the prototype has the same fault, the app does it right, and the report says so under Questions.
- **At the end** go through your findings once more with the hand, at 1440 x 900 and at 960 x 600, and in Chinese where a text changed. The report has one line per finding: repaired, was repaired already, or not repaired and why.

### A24 — Orders Can Be Typed, Reviewed, Changed and Closed (`ui`)
- **Goal:** the order window, its review and the way to change or close what exists work from the first key to the fill.
- **Findings:** O1 O2 P2 T1 C2 O4 S15 O12 P7 P1 P23 A1 O11 S10 T18 O14 O16 O21 O22 O23 O24 O25 P14 T25
- **How:**
  1. *The form lives as long as the order it shows.* `OrderFormView.configure` rebuilds every row at each quote and at each focus. Rows are made when the kind of the order changes; everything else updates texts, states and positions of what is there. A field that is being edited keeps its text, selection and keyboard; the price of the moment changes only labels beside it. What is typed is read when the field is left or Return is pressed, and while typing the footer already counts with it.
  2. *One way to change a working order.* The row's `Modify…`, the dragged line on the chart, `Modify…` and `Modify Stop…` of the preview all end in the same review, which shows the order, what changes (old and new) and what IB says about it; confirming changes that order and never sends a new one. The function that opens an empty review goes away.
  3. *The menu acts on what it names.* `Close Position…`, `Attach Stop and Target…`, `Buy…`, `Sell…` use one function for the symbol in question (the selected row, else the symbol of the page), the same that writes the menu's title.
  4. `Attach Stop and Target…` as in the prototype (`chrome.js`, `stopTarget`): 3 percent away, good till cancelled. `Place Again` takes everything from the old order. `Fix and Send Again…` takes the quantity of the rejected order.
  5. A price that Keel proposes follows the market until the person touches the field.
  6. A note belongs to one order: it says what became of it (`SentOrderNote` of `A21`), can be dismissed, and does not stand in the window of another symbol. Sending, filling, cancelling and rejecting arrive in Notifications as Settings promises.
  7. Texts that are cut off (`A21`): two lines in the pictures `ticket-review-10378` and `ticket-stock-early-day`.
- **Yours:** `Sources/KeelApp/Trading/`, `Sources/KeelCore/Trading/`, `ModifyOrderPopover`, the commands of the menu `Trade`. **Not yours:** which control has the keyboard when the window opens and where Tab goes (`A26`), Return and Esc (`A25`), the sums and sentences of `KeelDomain` (`A32`).

### A25 — One Owner for Every Key (`ui`)
- **Goal:** one press of a key does one thing, and the person can tell which.
- **Findings:** P4 P5 P13 P17 C1 C3 C4 C5 C6 C12 T10 T11 T12 T14 S19 S20 S21 O5 O8 O17 O18 A8 A11
- **How:** today `KeyRoutingWindow.sendEvent` starts a task that gives the key to the store, and then AppKit gives the same press to the view with the keyboard; both act, and the store acts late and judges by what the view has already changed. From now on a press goes one way, and who takes it is decided before anything acts:
  1. an open menu; 2. an open question; 3. the field being edited (everything but Esc, Tab and what has Command or Control); 4. the menu bar, for keys with Command, Control or Option, once; 5. the popover, sheet or window on top; 6. the view that has the keyboard; 7. the page (the store: B, S, A, Space, arrows, Return).
  A view that uses a key handles it, and nobody else hears of it; what nobody used arrives at the window, and only there the store is asked. What lies under a question, a sheet or a menu hears nothing. Presses are answered in the order in which they came, also when the answer takes a moment.
  - *Lists, tables, grids, galleries:* an arrow moves the selection by one in the order in which things are drawn; the preview follows the selection and has no order of its own; Return opens, Space previews, Delete does what the documents say. Letters never select a row, and Return never edits a cell (`allowsTypeSelect`, `shouldEdit`).
  - *A click on a button leaves the keyboard where it was* (Tab still reaches buttons); so does a click on a segment, a column head or a tab.
  - *Esc closes what lies on top and nothing more:* the menu in the order window, then its popover, then the window; the PIN sheet before Settings; a tool of the chart, as its banner says.
  - *Return* confirms the review after its 0.6 seconds, chooses the highlighted entry of a menu, and presses the default button of a question; a question without one ignores it.
- **Yours:** `MainWindowController` (keys only), `KeelStore.handleKeyEvent`, `handlePeekKeyEvent` and the walking of the preview, every `keyDown` in `Sources`, `KeelButtons.swift`, `KeelChoiceControls.swift`. **Test also:** for every page and every open surface a table of keys and what each does, checked through the window; two quick presses act in their order.
- **Read:** `design/mockup-src/app/parts/chrome.js` (`esc`, `key`), `design/docs/FEATURE-SPEC.md` section 8, `design/r13/PANEL.md` R4.

### A26 — What Opens Takes the Keyboard and Gives It Back (`ui`)
- **Goal:** whatever opens can be typed into at once, and when it closes the person goes on where they were.
- **Findings:** S2 S3 S4 S5 S13 S22 S29 C16 P6 O3 O6 O7 O19 T9 A9 A10 A12 A13 A27
- **How:**
  1. One small mechanism for every popover, sheet, card, window and field that appears in place: it names what gets the keyboard (its first field, else its list), remembers who had it, and gives it back when it closes; if that view is gone, the list or chart of the page gets it. No surface calls `makeFirstResponder` on its own.
  2. *Return commits, leaving does not.* `controlTextDidEndEditing` counts every end as Return: a click elsewhere, Esc, and the removal of the field. The control tells its owner which it was. The add field closes without adding (`ANSWERS.md`), a name being edited is kept, a number in a form is taken over but the form is not submitted.
  3. *Tab* goes from field to field in reading order, stays inside the open surface, and goes round; Shift-Tab goes back. In the order window everything from the first field to `Review` and `Confirm` can be reached without the mouse (`design/r13/TICKET.md`).
  4. Results under a field are walked with Up and Down, and Return takes the one that is highlighted (Add to List, search, Lock Screen Stocks).
  5. The search field of the toolbar and the palette are one thing: a click, Command-K and Command-F open it empty with the cursor in it; Esc closes it, empties it, and the next click opens it again.
- **Yours:** `KeelInputControls.swift`, the fields of `ListPaneView`, `CommandPalettePopover`, `ToolbarController`, `AddSymbolPopover`, `ChangePinSheet`, `ResetKeelDialog`, `LockScreenStocksView`, the calendar, the first field of the order window. **Test also:** a table of everything that can be opened: the keyboard is inside it, a typed letter arrives, Esc closes it alone, and the keyboard is back where it was.

### A27 — Nothing Is Rebuilt under the Pointer, and Everything Opens Where It Was Asked For (`ui`)
- **Goal:** a click does what the thing under the pointer says, and what opens appears beside it.
- **Findings:** S1 P3 T4 S9 S8 T5 A2 C26 A7 S6 A14 S7 S25 S14 T2 T15 T24 A23 S27 P21 O15 A3 A19
- **How:**
  1. *A view that can be pressed lives as long as what it offers.* An update changes its text and its state. The buttons of a question, the menu of a row, the chips of the market strip in Settings and the panes of Settings are thrown away and made anew at every change of the store, so the press and the release meet different views. A menu keeps the handler it was opened with.
  2. *One function for the place.* `PageOverlaySupport.rootView(of:)` finds the root; the copies that climb to the frame view of the window (which counts from below) go away. A menu opens with its corner at the pointer, a popover at its button, both inside the window, also at 960 x 600.
  3. *No event waits for an effect.* A sound, a notification of macOS and the question for permission get their own order of work; the next quote is handled at once.
  4. *One note, one place, one function that changes a list.* What the right-click menu does to a list goes the way the Delete key goes, with note and Undo; an Undo also refreshes Settings. A note about the chart stands on the chart only, any other in the bar only, and it is readable in full in the sidebar.
  5. Sorting by a head takes effect at once, also while the pointer rests on the list, and by the head that was pressed.
  6. What lies behind an open sheet or window does not react to the pointer.
  7. *No command that opens a placeholder:* `Replay Day…` goes to the replay of the Trade page, `Exercise…` opens the exercise review everywhere, the number beside `Alert…` opens the alerts of that symbol.
- **Yours:** the overlays in `MainWindowController` (`sync…`), `KeelSheetsAndAlerts.swift`, `KeelMenus.swift`, `PageOverlaySupport`, `MarketStripReorderView`, the event loop of `KeelStore`, `LiveSystemEffects`. **Test also:** on every page and in every surface, press each control, let the market move, release: its action ran once. For every menu and popover: its distance from what opened it.

### A28 — The Portfolio Page (`ui`)
- **Findings:** P8 P9 P10 P11 P18 P20 P22 P24 P25 P26 P27 P28 S23 T22
- **How:** the menus of the gallery and of the rows are made by one function from the same row, so that both offer the same and act on the same order, position, symbol and moment (`Replay This Moment` opens that symbol at that minute). The table has room for the buttons of a row at the end of its columns. Where macOS always shows scroll bars (a mouse), the bar takes its width from the content, in every scrolling pane of the app. VoiceOver reads each cell with the name of its column.
- **Yours:** `Sources/KeelApp/Portfolio/`, `PortfolioViewModel` (not the orders: `A24`), scroll views in all pages.

### A29 — The Trade Page and the Option Chain (`ui`)
- **Findings:** T3 T6 T7 T8 T13 T16 T19 T20 T21 S18 C7 C8 A15 A24
- **How:**
  1. The chart keeps the view the person gave it; new prices are added to it, and it follows the newest bar only while that is in sight.
  2. Every interval shows its own bars. IB has bars of 1, 5, 10, 15 and 30 seconds, 1, 2, 3, 5, 10, 15, 20 and 30 minutes, 1, 2, 3, 4 and 8 hours, a day, a week and a month (`IB-INTERFACES.md`): those are asked for as they are. 45 seconds, quarters and years are built from the next smaller size. The simulated market gives the same sizes.
  3. In a replay nothing knows what comes later: high, low, volume, news, notifications and activity end at the moment shown. The close of a half day is named with its own time.
  4. The builder of strategies never disappears while a click on a price adds legs: in a narrow window the chain gives up its outer columns first.
  5. The chain opens at the expiry of the contract it was asked for and marks it; its rows can be previewed. Its rows, chips and legs can be read by VoiceOver.
  6. `Data Budget` counts what is open, and the page does not show a book it has not subscribed.
  7. The marks of the replay timeline have their texts in both languages (`A17`: they are English in both).
- **Yours:** `Sources/KeelApp/{Trade,Options}/` (not `ListPaneView`), `TradeChartViewModel`, `TradeDetailViewModel`, `OptionChainViewModel`, `ChartCanvasView`, `ChartInteraction`, `BarInterval`.

### A30 — Charts, the Preview Panel and the Window (`ui`)
- **Findings:** C9 C10 C11 C13 C14 C15 C17 C18 C20 C23 C24 C25 S12 S16 S17 S24 P19
- **How:**
  1. The preview shows the row that is selected, in the list as it is filtered. When that is gone (an order cancelled), it goes on showing what became of it, never another stock.
  2. At 960 x 600 the panel fits: its middle part scrolls, its buttons and its foot are always in sight. What the page behind it does with its remaining width stays as it is (a question to the owner is open).
  3. A chart window of its own is a window like the main one: keys, `Keep on Top`, `Back to Main Window`, `Window > Keel`. `Open Chart in New Window` makes one from every page, or is dimmed.
  4. The app comes back as it was left: size and place of the windows, the open chart windows, the set, interval, sync and arrangement of Charts.
  5. VoiceOver finds every button and every number of the panel, and the names on Charts are right.
  6. The preview of a fill shows `Quote at fill time` as the mockup does (`design/mockup-src/app/parts/inspector.js`, the facts of a fill): `KeelBroker.quoteAtFill` answers it, and nobody asks it today (`A19`). While it is on its way, or when IB has none, `—`.
  7. The tiles of Charts load older bars when they are scrolled to their left end, as the chart of the Trade page does (`A17`).
  8. Texts that are cut off in the panel (`A21`): `Sell stop × 600` and `Buy limit × 200`, the notes in the pictures `peek-working-order`, `peek-order-details-coverage` and `peek-trading-day`.
- **Yours:** `Sources/KeelApp/{Peek,Charts}/`, `Sources/KeelCore/Peek/` (not the walking with keys: `A25`), `ChartsGridViewModel`, the frame and the commands of the windows.

### A31 — Alerts, Notifications, Settings, the Lock Screen and the Frame of the Window (`ui`)
- **Findings:** A4 A5 A6 A16 A17 A18 O26 A21 A22 A25 A26 A28 A29 A30 S11 S26 S28 C21 C22
- **How:**
  1. *Every setting does what it says.* `Text size`: `Small` is one point smaller and `Large` one point larger in every text (`KeelTypography`), measured again, with nothing cut off at 1440 x 900 in either language. `Order wording`: `Short` writes orders as `Buy 100 NVDA LMT 184.30 DAY` wherever an order is written as a sentence (`A32` makes the short form). `Hide balances while sharing the screen`: macOS does not tell an app that its screen is shared; leave the switch as it is and put it under Questions.
  2. *A button has the name that is written on it.* `KeelButton` and the pull-down buttons renew their spoken name with their title; a test looks for controls without a name on every page and in every surface.
  3. The lock screen can be used with VoiceOver, and nothing behind it can be read. A wrong PIN shakes the places and leaves them where they were.
  4. A rising VIX is red wherever its change is coloured. The price of an index fits into the sidebar at its normal width. The note `Removed IWM from Index ETFs.` can be read in full in the picture `charts-empty` (`A21`).
- **Yours:** `Sources/KeelApp/{Alerts,Workspace}/` (not the fields: `A26`; not the places of menus: `A27`), `KeelTypography`, `SidebarViewController`.

### A32 — Sentences, Steps and Sums (`ui`)
- **Findings:** O9 O10 O13 O20 P12 P15 P16 T17 T23 C19 A20, and from `docs/dev/reviews/CODE-1.md` money-1 money-2 money-10
- **How:** numbers and sentences that disagree with each other, all below the interface.
  1. A price that does not fit the contract's price step is refused with the reason, wherever it was typed; a price that Keel proposes always fits.
  2. The sentence of an order says everything that was set: that it waits until a time, that it shows only a part, and what is already held or sold short. A short form for every order type (`Order wording`), made by the same function in both languages.
  3. The warning about a call that is not covered counts the shares that are held and not yet promised to another call. The curve of a payoff passes through its strikes, so that its lowest point is the largest loss beside it.
  4. The simulated broker sets margin and commission for an order with several legs the way its own preview did, and the footer, the review and the account name one commission.
  5. One number for one thing: the day's profit in the preview and `now` in the alert window are the number of the account header; the small chart of an order draws trades, not the order's price.
  6. A leg without a quote has no price (`money-1`): the chain shows a dash, the builder proposes no price and says which leg has none, and Review stays dimmed with that reason. A bid of 0.00 that IB sends is a price; a missing one is not.
  7. A short call is covered by shares or by a long call that lives at least as long, by nothing else (`money-2`); warning, largest loss and buying power use the same function.
  8. The builder calculates from the store's clock to the closing minute of the day of expiry (`money-10`).
- **Yours:** `Sources/KeelDomain/{Orders,Options}/`, `SimulatedBroker`, the lines that use them.
- **Pictures:** only those whose numbers or sentences change; the report names them.

### What the Code Review Showed: `A33` to `A37` (`ui`, beside the other repairs)
On 2026-12-22 five sessions read the parts of the code line by line that will handle real orders, money, the connection and what Keel keeps; four others tried to refute what they had found. 58 of 59 findings stood (`docs/dev/reviews/CODE-1.md`, each with its scenario, its cause, a repair and a test). All of them passed the tests that existed. Together with `docs/dev/RULES.md` this holds for the steps `A33` to `A37`:
- **The test comes first.** Every finding names a test that fails today: write it, see it fail, then repair. The connection is tested over the mock gateway (`KeelMock`) with the test clock, not with a stand-in of the broker.
- **Repair the cause,** and look inside your part for the same mistake elsewhere. The review names one place each; it was not complete.
- **What is not known is said.** No sentence claims more than Keel knows (an order whose answer is missing, a price without a line, an alert that nobody watches), and nothing that was typed disappears.
- **The mock answers like the real one:** where a finding rests on the order of IB's messages, `design/docs/IB-INTERFACES.md`, `docs/dev/GATEWAY-FACTS.md` and the official source decide.
- New sentences come in both languages and in the manner of those beside them. The design does not change. What a person can see is tried with the hidden hand as in the steps before.

### A33 — Orders, Positions and the Connection Stay True (`ui`)
- **Goal:** whatever a Gateway answers, refuses or leaves unanswered, Keel shows the orders, positions and the connection as they are.
- **Findings:** orders-1 orders-6 orders-7 orders-11 client-4 client-5 client-6 client-7 messages-3 messages-4 messages-5
- **How:**
  1. *An order ends only when IB says so.* A refused change leaves the order working, says that the change was refused and why, and reads the open orders again. The mark that its end was told is taken back with the end itself.
  2. *Sent, and no answer yet* is a result of its own, different from "not sent": the review says that it is not known whether the order arrived, the draft is not offered again before the open orders, the finished orders and the fills of the next connection have been compared, and then the review or the notifications say what became of it.
  3. *Closing a position* cancels Keel's own working orders of that contract first and waits until each is confirmed (all at once, a few seconds); a cancellation that fails or stays unanswered stops the close, and the message names it. When the closing order is refused after that, the message says which protection is gone. The simulated broker does it in the same order, so that the app behaves the same on both.
  4. *The connection has one state.* Loading ends with a question to the client whether it is still the same healthy connection. Every request that waits for an answer has a time limit and fails when its error comes.
  5. *Positions, orders and account of a new connection replace the old ones;* what is not named any more is gone.
  6. Orders and cancellations go before everything else in the queue. One burst of "too many messages" halves the speed once, and it recovers.
  7. A message that Keel does not know or cannot read is counted and skipped; only a broken frame ends the connection. The settings pane of the connection shows the count if there is one.
  8. A corrected fill and a late commission reach the list, the ledger and the sums as a change of the same fill, without a second note or sound.
  9. An account that is not kept in dollars is refused with a sentence; no figure of it is shown.
- **Yours:** `Sources/KeelIB/` (orders, positions, connection), `Sources/KeelWire/`, `Sources/KeelMock/`. `A34` works at the same time on the market data lines in the same files: leave quotes, books, tapes, bars and their budget to it.

### A34 — A Price Without a Line Is Not Live (`ui`)
- **Goal:** what Keel shows as live is live, and a line that is lost is said, given back and opened again.
- **Findings:** client-1 client-2 client-3 client-8 client-9 client-10 client-11 client-12 client-13 messages-6 messages-7 messages-8
- **How:**
  1. *One owner.* The broker knows for every quote, book, tape and live bar whether it has a line; the hub counts readers, once each, also over an outage; the budget decides who gets a line. When a line is taken away, everyone who shows it learns it: the price stands as frozen, the book says that it waits, and the line comes back by itself when one is free or somebody opens that symbol.
  2. The symbol of the order window that is open, and the position that is being closed, never lose their line.
  3. An alert without a line is shown as `docs/dev/PLAN.md` and `design/r13/ALERTS.md` section 5 want it (one entry in the bell, `Not watched` in the list); the engine has the sentence already (`unwatchedAlertIdsNoLine`).
  4. One number of tapes and books in the whole app, the one IB gives.
  5. A request that is no longer wanted is not sent; a reader that leaves does not take the line of another one with it.
  6. The last price comes from the ticks that count as last, a greek of exactly -1 is a value, an article that is a PDF is not shown as letters.
- **Yours:** the market data part of `Sources/KeelIB/` and `Sources/KeelCore/Market/`. `A33` works at the same time on orders, positions and the connection.

### A35 — A Typed Order Is Never Another Order (`ui`, after `A24`)
- **Goal:** the line that a person types becomes exactly that order, or none.
- **Findings:** orders-2 orders-3 orders-4 orders-5 orders-8 orders-9 orders-10
- **How:**
  1. *Every word counts.* The parser marks each word it has used. A word that is left, a condition that is not complete, a price or an offset that the order type does not take, a second size: the line cannot be sent, and the message quotes the words and says how it is written. Only words without a meaning of their own ("at", "shares", "for") may be passed over.
  2. *No guess without a price.* When the kind of an order depends on where the market is and there is no price, the line says so and waits.
  3. *Options* in the usual short forms are understood or refused, never read as shares.
  4. *A close never turns a position round:* it is limited to what is held, also after a change in the window, and the review names working orders of the same contract that Keel cannot cancel, with the place where they can be cancelled.
  5. A test feeds a few thousand made-up lines (all order types, with one word added, left out or exchanged) and checks that every number that was typed is either in the draft or in a message.
- **Yours:** `Sources/KeelDomain/Orders/OrderCommandParser.swift`, the palette, the closing part of `OrderReviewViewModel`.

### A36 — Nothing Kept Is Lost, and the Lock Holds (`ui`)
- **Goal:** a damaged file, a PIN file that cannot be read or a statement from IB costs nobody their data, and the lock cannot be walked round.
- **Findings:** money-3 money-5 money-6 money-7 money-8 money-9 money-11 keeping-1 keeping-2 keeping-3 keeping-16
- **How:**
  1. *A file that cannot be read is put aside* (a name with the date beside it), never deleted; what can be read of it is kept, line by line; one notification names it. A file of a newer version is left alone.
  2. *Reset Keel* does what its question promises: the broker is disconnected and everything of the account leaves the screen before the lock screen goes; Keel is then as on its first day, and the connection is made again by the person. On the simulated market that is a fresh start of the example day.
  3. *A PIN file that cannot be read* (the Keychain, when this was written) leads to the lock screen with the reason and `Try Again`, never to an app without a window. A lock that fails to close counts as closed.
  4. The wait after wrong PINs also runs on a clock that nobody can set.
  5. *Statements and fills:* an order row and its parts are one trade; all line ends are read; an expired, assigned or exercised option is left out with a line in the summary; the trade date of a fill comes from its time; a moment of an earlier day opens that day. July 2, 2026 is a full day.
  6. Hiding the sidebar does not write back an older page (`KeelStore`, last page).
- **Yours:** `Sources/KeelStorage/`, `Sources/KeelDomain/Hours/TradingCalendar.swift`, the places in `KeelStore` that load and save. `A31` works at the same time on the settings and the lock screen as they look, `A37` on the alerts.

### A37 — An Alert Sounds When Its Sentence Says, and Only Then (`ui`)
- **Findings:** keeping-4 keeping-5 keeping-6 keeping-7 keeping-8 keeping-9 keeping-10 keeping-11 keeping-12 keeping-13 keeping-14 keeping-15
- **How:**
  1. *Nothing sounds without a crossing that Keel has seen.* A rule that is new, turned on, brought back by Undo or cut off by an outage or a new day does not know its side: its first value sets the side, silently. What was crossed meanwhile is told by the search for missed alerts, silently, in one entry.
  2. *The level belongs to the crossing.* When the level itself moves (previous close, high and low of the day, average price), the side is taken anew.
  3. *A bar has closed when its time is over,* and only bars of the hours that the alert asked for count.
  4. *Missed alerts* (`ALERTS.md` section 5): after a start and after an outage the one-minute bars of the gap are asked for the symbols that have alerts, a few at a time, and the summary is written. The setting then does what it says.
  5. *Positions:* a closed position ends its alerts as `ALERTS.md` says; the loss of the day is the number of the position's row; at 8:00 PM ET nothing sounds because of the old day's number.
  6. Silence of a live line is an unchanged price. A reminder is for its time, and a missed one is told, not sounded.
  7. Two small ones seen beside the findings: an implied volatility above 300 percent is not a percent number; "Resumed" needs a halt that was seen.
  8. A test plays a whole day, from 8:00 PM to 8:00 PM, with an outage, a night, a day roll and a quiet stock, with one alert of every kind, and compares every sound with a list written by hand.
- **Yours:** `Sources/KeelDomain/Alerts/`, the places in `KeelStore` that run the alerts. `A31` works at the same time on the alert window and its texts, `A34` on the line of an alert.

### What the Second Walk Showed: `A38` to `A40` (`ui`)
In the evening of 2026-12-22 three sessions used the app again after the first repairs (`docs/dev/reviews/WALK-2.md`, `N1` to `N40`). The rules of the first walk hold for these steps as well: repeat a finding first, because `A28`, `A32`, `A34` or `A37`, which came in later, may have repaired it already; repair the class of the fault, not the one place; test it through the real window (rule 19); try it with the hidden hand at the end. The design does not change. New sentences come in both languages.

### A38 — Only the Window in Front Answers (`ui`)
- **Goal:** what is typed, undone, clicked or chosen reaches the thing in front and nothing else, and the sidebar says what it shows.
- **Findings:** N1 N2 N3 N4 N5 N6 N7 N8 N9 N10 N11 N12 N13 N14
- **How:**
  1. *Undo while typing* (`N1`, the app hangs for good). A field that is being edited is not touched while a change of it is told: neither its text, its look and placeholder nor its selection is set again from `controlTextDidChange`. One rule for `KeelTextField`, the search panel and the notes, with a test that types, undoes and redoes in every field of the app, with a limit of time.
  2. *One layer that takes the whole pointer* (`N2`, `N3`). Sheets, questions and the dimming behind them take every kind of press, the scroll wheel and the menu of the right button; a right click on a sheet opens nothing of the page. One place for all of them, also for those that come later.
  3. *A command brings what it opens in front* (`N4`): the rule that `A30` made for chart windows holds for Settings, Keyboard Shortcuts, About and a main window in the Dock.
  4. `Reset Columns`, Undo and Redo of columns are seen at once; Delete removes only a row that is marked and has the keyboard; `What-If…` is dimmed in a replay with its reason; the sidebar's lists, the rows of the list popover and those of Manage Lists speak (name, price, change, selected or not).
- **Yours:** `Sources/KeelUI/Controls/KeelInputControls.swift`, `Sources/KeelUI/Layers/`, `Sources/KeelApp/Trade/ListPaneView.swift`, `ManageListsSheet`, `CommandPalettePopover`, the frame of `Sources/KeelApp/Portfolio/`, `MainWindowController`. **Not yours:** the inside of the order window and of the preview panel.

### A39 — The Chart and the Options Page Show What Is True Now (`ui`)
- **Goal:** prices never stand still without saying so, candles stand where the axis says, and every order of a strategy is described as it is sent.
- **Findings:** N15 N16 N17 N18 N19 N20 N21 N22 N23 N24 N25 N26 N27 N28
- **How:**
  1. *Lines* (`N15`). `A34` changed how a lost line is told and asked for again: repeat first. What must hold: chain rows that nobody sees any more cost no line that a visible price needs, going through twenty expiries included, and a price that did lose its line says so and comes back by itself.
  2. *The chart's stored picture* (`N16`) is keyed by everything it was drawn from. Look through all of `ChartCanvasView` for other inputs that are missing in its keys.
  3. *The simulated market gets new candles* (`N17`), at every interval, also over the turn of an hour and at the change of the trading hours; an index has no volume (`N25`, `N26`). The canonical pictures at 1:52 PM stay as they are.
  4. *Strategies* (`N20`, `N21`): name, distance and time in force of a combination come from one place, for the builder, the review, the note, the list of orders and the notification. `A32` made the sentences of single orders.
- **Yours:** `Sources/KeelUI/Chart/`, `Sources/KeelDomain/Charts/`, `Sources/KeelCore/Market/`, `Sources/KeelSimulate/`, the chain and the strategy builder, `ChartsGridViewModel`, and in `Sources/KeelApp/Trading/` only what the findings name.

### A40 — The Preview Shows the Selected Thing, and Nothing over the Lock (`ui`)
- **Goal:** the panel shows what is selected on the page in front, as it is at this moment, and never when the account is covered.
- **Findings:** N29 N30 N31 N32 N33 N34 N35 N36 N37 N38 N39 N40
- **How:**
  1. *Out of its place it is still the panel of this window* (`N29`, `N30`, `N33`): hidden with the account at the lock and while a sheet or a question is open, back afterwards at its place, in the appearance that was chosen (chart windows as well).
  2. *One rule for what is shown* (`N34`, `N35`, `N36`, `N39`): the page in front and its tab decide, a selection of another page or tab does not count, and the first Up or Down goes on from what is shown. A table of tests over all pages, tabs and kinds.
  3. *One figure for one day* (`N37`): the closes of a past day come from one source for preview, replay bar and calendar.
  4. `Add to Strategy` adds the leg (`N31`); frozen prices say so (`N32`); no English is left in the Chinese panel (`N38`).
- **Yours:** `Sources/KeelCore/Peek/`, `Sources/KeelApp/Peek/`, `PeekFloatingPanel`, `ChartsWindow` (its appearance only). **Not yours:** the sheets themselves (`A38`).

### What the Owner Decided on the Evening of 2026-12-22: `A41`, `A42`, `A43` and `A48`
`docs/DECISIONS.md` has the words. In short: Filled shows the current day only. The history of trades comes from IBKR's official activity statement, imported as a CSV file, each trade once, and the import window says how to export it. Keel keeps data that grows in a database (SQLite, which is part of macOS), not in files. A finished candle never changes, so it is kept there and not asked for again. The prototype has the new pages since the same evening (`design/mockup-src/`); the pictures `portfolio-history*`, `portfolio-import*`, `portfolio-past-day`, `portfolio-filled`, `trade-replay-calendar` and `trade-replay-past-day` in `reference/ui-shots/` show them.

### A41 — A Database, and a Statement That Is Read Right (`logic`)
- **Goal:** Keel reads an activity statement completely and keeps its trades in a database, each once. No screen uses it yet; `A42` and `A43` build on it.
- **Read:** `docs/dev/STATEMENT-CSV.md` (every rule of the file and of the double trades), `Sources/KeelStorage/DamagedFile.swift` and `docs/dev/reports/A36.md` (what happens to a damaged file), `Sources/KeelStorage/StatementImporter.swift` (the old reader: it skips expired options and fractions, knows no Chinese and writes into the ledger; it stays as it is until `A42` takes it out, and nothing new calls it).
- **Create:** `Sources/KeelStorage/Database/SQLiteDatabase.swift`, `Sources/KeelDomain/Portfolio/RecordedTrade.swift`, `Sources/KeelStorage/History/{ActivityStatementReader,TradeHistoryStore}.swift`, their tests.
- **How:**
  1. *The database* is a small layer of our own over `import SQLite3` (no third-party package): one connection for each file, used by one actor; prepared statements that are kept; values only as bound parameters; transactions that roll back when anything throws; `PRAGMA user_version` with numbered migrations; write-ahead log, `synchronous=NORMAL`, foreign keys on. A file that is no database or fails `quick_check` is put aside like every damaged file and a new one is begun; a file of a newer version is left alone and nothing is written. No SQLite call on the main thread. Opening a file that is not there costs a few milliseconds.
  2. *A trade* (`RecordedTrade`): account, contract (stock, or option with underlying, expiry, strike, side and multiplier), time and trade date (`TradingCalendar`), bought or sold, quantity, price, amount, commission, realized profit (none for a trade that only opened), the end of an option (expired, assigned, exercised), the codes. Quantity, price and money are `Decimal`, stored as text, so sums are exact and fractions of a share stay.
  3. *The reader* takes the bytes and gives a statement (account, period, time it was made, trades, what was left out with its number and reason) or one of these errors: a Transactions export, a statement of another kind (with its title), no statement at all, a table whose columns it does not know, another base currency than dollars, several accounts. The option comes from the table of the instruments, and from its symbol when it stands there not. A line that cannot be read is counted with its number, never dropped in silence and never a reason to refuse the rest.
  4. *The store* (`data/history.sqlite`): import with the summary (new, already there, changed, taken out by `Ca`, left out), all trades of an account newest first, trades of one underlying, the statements with their periods, the days between the first statement and yesterday that no statement covers, removing a statement, removing everything. An import is one transaction. Reset Keel removes the file with the rest.
  5. *Speed:* a statement of 5,000 trades is read and stored in less than a second; the same again as well.
- **Tests:** a small writer in the tests builds invented statements (account `DU0000000`), in English and in Chinese: fractions, thousands separators, expiry, assignment, exercise, a line that closes and opens, two trades that are alike in one file, a file that overlaps another, the same file again, an older file after a newer one, `Ca` and `Co`, other currencies, a renamed stock, `Trade` lines beside `Order` lines, CRLF, no byte order mark, quoted fields, an empty period, a Transactions export, a damaged and a newer database, two imports at the same time.
- **Yours:** the new files; nothing in the app.

### A42 — Today's Fills, and the History of Trades (`ui`, after `A38`, `A40`, `A41`)
- **Goal:** the Portfolio page, the replay, the calendar and Settings are as in the prototype: fills of today from IBKR, earlier trades from statements.
- **Read:** `design/docs/FEATURE-SPEC.md` (sections 2, 3 and 9.3), `docs/dev/STATEMENT-CSV.md`, `design/mockup-src/app/parts/{portfolio,timeline}.*` (`history`, `hist`, `importVals`, `stmVals`), `design/mockup-src/Q-Peek.src.html` (`allFills`, `hist`), `design/mockup-src/inc/r13/kinds/fill.js` (`rec`).
- **How:**
  1. *Filled* shows the fills since midnight in New York and starts anew at midnight, while the app is open too. The choice of days, its hint, the words about sources in the groups, and the groups Flex Query and statement import in Settings go. So do `OrderLedger`, `FillHistoryRange`, `DataSourceTag` as far as it names sources of fills, `executions(lastNDays:)` (a question without days takes its place), the old `StatementImporter`, the invented past fills of the simulated market and every test, string and picture of them. An old ledger folder on the disk is left where it is and not read.
  2. *A replay of an earlier day* shows prices, news, alerts and notices of that day and the trades of the history. The tabs Positions, Orders, Filled and Cancelled show one sentence (prototype: `portfolio-past-day`), the preview button is off there, and no profit or loss is shown, neither in the replay bar nor in the calendar, on Trade or in the preview. A replay of today keeps account, positions, orders and fills, from midnight in New York on. Back to Today stands in the toolbar only.
  3. *The calendar* is a plain month; a dot marks a day with trades, its help says how many.
  4. *The tab History:* the list by month with the sums, the search field for one symbol, the period with the list of imported statements (Remove, with Undo), the line that names days which are not imported yet (several gaps too), the gallery with one tile for a trade date, the preview, the arrow keys, the right-click menu, Replay This Moment. The list scrolls smoothly with 10,000 trades. A fraction of a share is shown as IBKR states it, up to four decimals.
  5. *Import Statement…* opens the window with the three steps and the place for the file: a file can be dropped there and on the History tab, or chosen. A wrong file is named in the window and the step that helps is marked; a line above the list says what an import brought (new, already there, left out). While a large file is read the window says so and does not block. Client Portal opens in the browser (`https://www.interactivebrokers.com/sso/Login`); Keel does not sign in and does not download anything. The steps in Chinese use the names that IBKR's Chinese pages use.
  6. *Accounts:* a statement is filed under the account whose number it carries. When that is not the account that is shown, the page says so, with the number masked as everywhere ("This statement is of LIVE U•••7306. 7 new trades are in the History of that account."). The switch between accounts comes with `A49`. Until then the simulated market, which has one account of its own, shows in History the invented trades of the prototype until the person imports a statement, and then only what was imported, whatever its account is. The invented trades are never written into the person's database.
  7. *A trade whose symbol or day the market cannot give* (delisted, renamed, an expired option, a day outside the simulated market) has its row, its tile and its preview without a chart and says so; Replay This Moment is dimmed with the reason.
  8. *Reset Keel* deletes the imported trades (`A41`): its question says so (`lock.reset.clears`, `lock.reset.keeps`, both languages), as `design/docs/LOCK-SPEC.md` section 5 has it now.
- **Pictures:** `portfolio-history`, `portfolio-history-result`, `portfolio-history-statements`, `portfolio-history-gallery`, `portfolio-history-preview`, `portfolio-history-empty`, `portfolio-import`, `portfolio-import-wrong-file`, `portfolio-past-day`; `portfolio-filled`, `trade-replay*`, `peek-trading-day*` and `settings-connection` change.
- **Not yours:** the lists of positions and orders (`A44`), the chart (`A43`).

### A43 — Finished Candles Are Kept, and the Chart Draws Only What Changed (`ui`, after `A39`, `A41`)
- **Goal:** a chart that was seen before stands there at once, IBKR is asked only for what is missing, and moving the pointer costs next to nothing.
- **How:**
  1. *The store* (`caches/candles.sqlite`, layer of `A41`): candles by contract, kind of price, interval and hours, with the trade dates that are complete. Only whole finished trade dates out of a historical answer are kept, never the running candle, never one that Keel built from ticks, never a running day, week or month. Finished means that the last session of that trade date is over by the clock of the broker.
  2. *Reading:* the chart, the small charts, the preview and the lock screen take what is there first and ask the broker only for the missing end (and for the missing older part when somebody scrolls back). One question can serve several of them. A gap is asked for, not drawn over.
  3. *Trust:* the first answer for a series is asked with a few candles more than needed; where they overlap with kept ones, two cases are told apart. A few candles that differ by a cent or in their volume are corrections of IBKR (seen: 2 of 64 five-minute candles by one cent, a volume by 2 shares, `docs/dev/GATEWAY-FACTS.md`): that trade date is replaced. When most of them differ by the same factor, there was a split: what was kept of that contract is thrown away and asked for again. A trade date can begin on a Friday evening (`A51`); the store takes its limits from the hours of the contract, never from a fixed hour.
  4. *Limits:* 200 MB; what was not looked at for the longest time goes first; candles of an expired option go after 30 days. Paper and live share them (the owner, 2026-12-22: "something like the candles should be common to both"): a finished candle is the same for every account, and the comparison in 3 finds it when it is not. Only the candles of the simulated market are kept apart from those of IBKR. `Settings › Data Budget` shows the size with a button that clears it. Reset Keel clears it.
  5. *When the history server of IBKR does not answer* (it was seen from about 1 AM ET, `docs/dev/GATEWAY-FACTS.md`), kept candles stay on the screen with a short note, and the question is repeated in growing distances without using up the 60 questions in ten minutes.
  6. *Drawing:* a move of the pointer redraws the crosshair and the readout, nothing else, and tells no other view; a new price redraws the last candle, its label and what depends on it. Averages and indicators of finished candles are computed once and continued with the last one.
  7. *Measure* with the optimized build before and after: 1,200 candles, five minutes, a price five times a second; the pointer moving for ten seconds; opening a chart that was seen before; the time from click to candles. The report has the numbers. Today: about 38 ms for one move of the pointer, 3.6 to 5.3 percent of a core with moving prices.
- **Yours:** `Sources/KeelStorage/Database/CandleStore.swift`, `Sources/KeelCore/Market/`, `Sources/KeelCore/ViewModels/{ChartSeries,TradeChartViewModel}.swift`, `Sources/KeelUI/Chart/`, the history part of `Sources/KeelIB/`.

### What the Second Half of the Walk Showed: `A44` to `A47` (`ui`)
`docs/dev/reviews/WALK-2.md`, `N41` to `N98`. The rules of the first walk hold: repeat a finding first, because `A35`, `A38`, `A39` or `A40`, which came in later, may have repaired it; repair the class of the fault, not the one place; test through the real window (rule 19); try it with the hidden hand at the end. The design does not change. New sentences come in both languages.

### A44 — The Lists of Portfolio Say Everything They Know (`ui`, after `A35`, `A38`)
- **Findings:** N41 N42 N43 N44 N45 N46 N47 N48 N49 N50 N51 N52 N53 N54 N55 N56
- **How:**
  1. *A rejected order* stands under Orders among what was done today, with its reason and Clear, and its notification names side, quantity, symbol and price (N41 and N42 are the same fault, seen by two sessions).
  2. *What identifies a row is never cut:* expiry, strike and side of an option, the type and both prices of an order, the label of a working order beside a position (N46, N47, N48, N52). The column gives way, a second line or a shorter word helps; a tooltip alone does not.
  3. *Notifications of orders in Chinese* have sentences of their own for placed, changed, cancelled, rejected and filled orders, not replaced words (N49, N50). A test goes through every kind of notification in both languages and finds no word of the other one.
  4. A click acts where the sign is drawn (N43); what says "type" has a field (N44); nothing disappears by a click on nothing (N45); Esc takes back an armed question (N51).
- **Yours:** `Sources/KeelApp/Portfolio/` without the tab Filled, `PortfolioViewModel` (positions, orders, cancelled), `EngineText`, `TradingPhrases` for notifications. `A42` works on the rest of the page.

### A45 — The Order Window Sends What It Shows, and Shows What It Sends (`ui`, after `A35`, `A38`, `A39`)
- **Findings:** N57 N58 N59 N60 N61 N62 N63 N64 N65 N66 N67 N68 N69 N70 N71 N72 N73 N74
- **How:**
  1. *Good till a date* works (N57): the window hands on a date, not a label, to every broker; a test places it, changes it and lets it end.
  2. *Every condition that is sent stands in the review sentence* (the one-time adjustment of a stop, N58), and prices that cannot be are refused with a sentence that names the field: attached stops and targets against the market as well as against the entry (N60, N71).
  3. *Return* in a field of the window opens the review (N59), as `docs/dev/ANSWERS.md` and the prototype have it; `A35` decided what a wrong field does.
  4. *States after a change* are those of the order type (N62); a trailing order announces the stop that it will have (N61).
  5. *Exercising an option that is out of the money* is warned of, with the loss in dollars (N63). Closing a short option frees margin, and the review says so (N64).
- **Yours:** `Sources/KeelApp/Trading/`, `Sources/KeelCore/Trading/`, `Sources/KeelDomain/Orders/TicketCalculator.swift`, the orders of `Sources/KeelSimulate/`.

### A46 — An Alert Is Written without a Trap (`ui`, after `A38`)
- **Findings:** N75 N76 N77 N78 N79 N80 N81 N82 N83 N84
- **How:**
  1. *The sentence is built anew when its kind changes* (N75): no control of the kind before stays; the value field does not blink while the next price comes (N83).
  2. *The keyboard* goes to the value first, Esc closes the menu and then the window (N76, N77). A wrong value says why beside the field, and Add Alert is dimmed with the reason (N78).
  3. *An index* offers only what an index has (N80). A range is saved in its order (N82).
  4. *A notification shows what the alert was at that moment:* its level and its own chart, for an option the price of the option (N79, N81).
- **Yours:** `Sources/KeelApp/Alerts/`, `AlertWindowViewModel`, `NotificationsViewModel`, `AlertKindCatalog`.

### A47 — Menus, the Keyboard, VoiceOver, Settings and the Lock (`ui`, after `A38`, `A39`, `A40`)
- **Findings:** N85 N86 N87 N88 N89 N90 N91 N92 N93 N94 N95 N96 N97 N98
- **How:**
  1. *A menu closes with a click elsewhere, and that click does nothing else* (N85): one place for the menus of every page. Its rows are elements that VoiceOver reads and presses (N86).
  2. *Tab goes round through the whole window* and comes back where it began, on every page, with a test that presses it until it is round (N87).
  3. *The candles of the lock screen go on* with the clock (N88); `A39` gave the simulated market new candles, repeat first.
  4. *Units are said* where a number is typed (N89). VoiceOver reads the lists, messages and values that it does not get (N92), in the language that is chosen now (N93).
  5. *The simulated account* computes margin, buying power and "as of" from what is held and from the clock (N90, N91); the canonical numbers at 1:52 PM stay as they are.
  6. *A narrow window* (question of `A38`; decided by the assistant, the owner sees it in the app): with the preview docked, a window of 960 points leaves the page about 160. When the page would get less than 440 points, the sidebar goes out of the way, as it does in the apps of macOS, and comes back when there is room again or the preview closes. A sidebar that the person hid stays hidden; one that the person calls back in that state lies over the page and goes with a click beside it. None of this is stored as a wish of the person.
  7. *Small things from the last reports:* at 960 x 600 `Frozen` in the market strip lies over the price of SPX and touches narrow tiles of Charts (`A40`); in Add Symbol on Charts, Return pressed before the search has answered adds nothing and says nothing (`A39`): it adds the symbol when the answer is there, if it is exactly the one that was typed; Undo in the field of Reset Keel on the lock screen (`A38`); in the simulated market the high and low of a quote follow the prices after 1:52 PM (`A39`).
  8. *A switch says what it does* (N99; the prototype has it): macOS does not tell an app that its screen is shared, so "Hide balances while sharing the screen" cannot be kept and goes, with the group Sharing in Privacy and Security. What it really did was to leave amounts out of notifications of macOS. That becomes a switch where it belongs, in Notifications under macOS, in place of the line "Notification text": "Leave balances and positions out of macOS notifications", with the help "Others can read them on a locked or shared screen."; it is on at first, and a value that was stored for the old switch is taken over. With the switch off the notifications name them, in both languages.
  9. *Left over from the alerts* (`A46`): the window New Alert does not offer New Headline for an index, because IBKR has none (`GATEWAY-FACTS.md`), and the News of an index says so in one sentence; when the file of the alerts cannot be written, the window stays open and says why, and a second try does not make a second alert.
- **Yours:** `Sources/KeelUI/Layers/`, `Sources/KeelApp/Workspace/`, `SettingsViewModel`, `LockScreenViewModel`, the account of `Sources/KeelSimulate/`.

### A48 — Fractions of a Share Are Shown (`ui`, after `A42`, `A44`, `A45`)
- **Goal:** a holding with a fraction (dividends that were reinvested, orders in dollars placed elsewhere) stands in Keel as IBKR has it.
- **How:**
  1. IBKR sends positions and fills as decimals; Keel cuts them to whole shares today. The exact quantity goes from the wire to the position, the fill, the averages, the sums, the preview and the alerts; it is shown with up to four decimals and without zeros at the end.
  2. IBKR takes no orders with a fraction over its interface (10243). Close, Reduce and the buttons by percent work with whole shares, and the review says what stays: "0.0371 shares stay. IBKR sells them only in its own apps."
  3. The simulated market gets no fraction in its canonical day; a test market has some.
- **Tests:** a position of 10.0371 shares through mapper, store, table, preview, order window and alert; closing sells 10.

### A49 — Each Account Has Its Own Data (`ui`, after `A42`, `A44`, `A46`)
- **Goal:** Keel shows one account, and nothing of another one ever stands beside it. What belongs to the market or to the person is common to all accounts.
- **Read:** `design/docs/FEATURE-SPEC.md` 9.8 (what is kept apart, what is common), `docs/DECISIONS.md` (2026-12-22, about 22:53), `design/mockup-src/app/parts/move.*`, `account` and `liveBook` in `design/mockup-src/app/core.js`, `docs/dev/GATEWAY-FACTS.md` (account numbers), the reports of `A41`, `A42` and `A46`.
- **How:**
  1. *The key* is the account number that the broker names when the connection stands, never the port, the address or the words PAPER and LIVE; a number that begins with D is a paper account. A type of its own carries it, through `KeelBroker` too, so that nothing can leave it out: what belongs to an account cannot be read or written without one.
  2. *Another account* comes in two ways: the person picks one, or IB Gateway is signed in to another one when the connection comes back. Either way the old numbers go first, and the new ones are drawn when they are there: order windows, reviews, popovers and menus with data of the account, the preview (docked and floating), order lines in chart windows, the selection, What-If, a replay and the undo list end. An order that was not sent is closed, never taken along.
  3. *Late answers:* a message of the broker that belongs to an account is taken only when its number, or the request it answers, belongs to the account that is shown. While an order is being sent and its answer is not there, a switch waits for it or for the loss of the connection.
  4. *The popover and the menu* as in 9.8. An account whose Gateway does not answer can be picked too: its History and its notices are there, everything else says that it is not connected. A Gateway with several accounts gives one row for each. After a choice of the person the tag at the title says enough; after a change by IB Gateway one line says so.
  5. *Sending:* the order window, the review and the order carry the account of the moment they were opened. When it is not the connected one any more, nothing is sent and a sentence says why. Every order names its account to the broker.
  6. *Alerts* on a position, an order or an account figure belong to the account they were made in and are watched while it is shown; price alerts and all others on a symbol are watched in every account.
  7. *What is stored already* has no number: notices of orders and alerts on positions go to the first account that connects. Files of the older form are read once and written in the new one, and nothing is lost when that is interrupted.
  8. *The simulated market* gets a second account, LIVE with an invented number, three holdings and no orders, as in the prototype, and a command in the Simulate menu that signs its Gateway in to the other one. The special rule of `A42` for the simulated market goes: the account of an imported statement becomes a row in the popover, with its History only, and the line after such an import has a button that goes there.
  9. Every place that names an account says the right one after a switch: title, order window, review, Settings, notices of macOS, VoiceOver.
- **Tests:** through the real window: orders, fills, notices, a position alert and a price alert in one account, then the other: nothing of the first on any page, tab, popover or menu, in the preview, in chart windows or in notices of macOS, and everything back afterwards. Late answers of every kind. A switch by the Gateway while an order window, a review, a sheet, the lock or a replay is open. Two quick switches. Send after a switch. The older files.
- **Pictures:** `account-popover`, `account-ask-live`, `account-live`, `account-live-history`, `account-gateway-changed`, `menu-keel-account`; every picture with the title changes a little (the button).
- **Not yours:** the address of a real Gateway for each account (it belongs to the hookup); `design/`.

### A56 — Joining the Data of Two Macs (`logic`, after `A41`, `A46`)
- **Goal:** the rule by which two Macs come to the same data, as pure functions with types of their own, before `A50` builds the stores, the file on the disk and the windows on it. Taken out of `A50` on 2026-12-23 so that it can be built beside `A49`.
- **Read:** the whole of `A50` below, `design/docs/FEATURE-SPEC.md` 9.9, `docs/DECISIONS.md` (2026-12-22, 22:48 to 22:54), the types that `Sources/KeelStorage/` keeps today, the report of `A41`.
- **How:** in a folder of its own in `KeelDomain`.
  1. The stamp of point 1 of `A50` (time, number of the Mac, always newer than the one it replaces, also after a clock was set back), a value with its stamp, a deletion with its stamp and its two years.
  2. The joining of point 2 for every kind of thing that `A50` names.
  3. The content of the file of point 3 as `Codable` types with the number of its form; what must not be in it has no field. Reading refuses what point 7 names, each with a reason of its own.
  4. What an import brings, as a value that the window of `A50` can put into words: new, changed, deleted, by kind and by name, and whether anything is new at all.
- **Tests:** two states with two clocks and a few hundred changes on both sides from a fixed random seed, files in any order, then a comparison; joining in both directions gives the same, joining twice changes nothing; each kind of thing new, changed, deleted, changed on both; a clock that was set back; equal times; a newer, a damaged and a foreign file; a file with fields that this version does not know.
- **Not yours:** `KeelStorage`, `KeelCore`, `KeelApp` (`A49` moves the stores at this moment); trades are joined by the store of `A41`, here they only have their place in the file.

### A50 — One File for Another Mac (`ui`, after `A41`, `A46`, `A47`, `A49`, `A56`)
- **Built before by `A56`:** the stamp, the joining and the form of the file as types and pure functions, with their tests. This step puts the stamps into the stores, writes and reads the file, and builds the windows.
- **Goal:** somebody who works on one Mac for some weeks and then on another takes everything along in one file, back and forth, and nothing gets lost on either side.
- **Read:** `design/docs/FEATURE-SPEC.md` 9.9, `docs/DECISIONS.md` (2026-12-22, 22:48 to 22:54), `design/mockup-src/app/parts/move.*` (`expVals`, `impVals`), `Sources/KeelStorage/`, the reports of `A36`, `A41` and `A49`.
- **How:**
  1. *Stamps.* Everything the person makes knows when it was changed last and on which Mac (a random number drawn at the first start, never the serial number): each list, each symbol in a list, each alert, each lock screen stock, each setting, each layout, the risk per trade of each account. What nobody has touched since the first start has no stamp and loses against everything that has one. What is deleted leaves a mark with its time for two years. A stamp is always newer than the one it replaces, also when the clock was set back. New identifiers are random, so two Macs never give one to two things; what Keel brings along itself has the same one everywhere.
  2. *Joining* is one pure function in `KeelDomain`: of two versions the newer one; the symbols of a list one by one, in the order of the newer list; a deletion counts like a change; with equal times the larger number of the Mac decides, so that both come to the same result; trades through the store of `A41`, which knows double ones. Joining twice changes nothing, and after one file in each direction both Macs hold the same.
  3. *The file* is one JSON document: number of its form, version of Keel, name and number of the Mac, time, then the content with its stamps. A test proves that the PIN and everything in `config/lock/` (its check value, the count of wrong ones), the settings of the lock, the address of the Gateway, notices, orders, positions and places of windows are not in it. The export window says that it holds account numbers and trades.
  4. *Export:* Save… through the Mac's own window, Share… through the Mac's own menu (AirDrop). The dimmed `Export…` of the File menu becomes `Export for Another Mac…`.
  5. *Import* from Settings, from the File menu, by a double click on the file and by a drop on Keel's icon (a document type of Keel's own, `app.nevorix.keel.file` with the extension `keel`, in the `Info.plist` that `scripts/make-app.sh` writes). While Keel is locked, or a question or a sheet is open, the file waits. Keel reads a file only when the person opens it and never looks into folders. The window names what is new in words while it is little, in numbers when it is much; with nothing new it has only Close.
  6. *Undo:* an import is one step of the undo list; the line above the page offers it too until something else is changed.
  7. *Refusals*, one sentence each: no file of Keel, a damaged one, one of a newer form. A file of the same Mac is taken; what was deleted here later stays deleted, and the window says so.
  8. What comes in takes effect at once, appearance and language as if they were chosen in Settings. An alert that came along does not sound for something that happened before the import.
- **Tests:** two folders with two clocks; a few hundred changes on both sides from a fixed random seed, files in any order, then a comparison; joining gives the same in both directions; each kind of thing new, changed, deleted, changed on both; a clock that was set back; a newer, a damaged and a foreign file; undo gives back the same bytes; through the window: menu, Settings, double click, while locked, while the order window is open.
- **Pictures:** `mac-export`, `mac-export-done`, `mac-import`, `mac-import-done`, `mac-import-nothing-new`, `settings-another-mac`, `menu-file`.

### A57 — 24/7 and Weekends, Below the Window (`ui`, after `A45`, `A46`)
- **Goal:** everything of `A51` that is not drawn: the weekend as a session, the three choices of hours, the way of such an order to IBKR and back, the simulated market at weekends. Taken out of `A51` on 2026-12-23 so that it need not wait for the chart (`A43`) and the menus (`A47`), which are still at work.
- **Read:** what `A51` below names.
- **How:** of `A51` the points 1 (the session), 2 (the choice, its route and its rules, the words of both languages), 3 (orders of other programs), 4 (what the store and the broker know and answer), 6 (typed orders), 7 (the sentences), of point 9 what the broker does (the exchange `EARLY` for quotes and candles), 10 (the simulated market and the mock gateway).
  What the windows show changes only as far as the types force it: the order window offers the three choices with the hints and reasons that the rules give, so that everything builds and works; its drawing, the bar, the bands, the pages and the pictures are `A51`'s.
- **Tests:** of `A51` everything that needs no window, and one through the window: choose 24/7, review, send, find it in Orders.
- **Not yours:** the files of the chart (`A43` changes them now), the menus, the lock and Settings (`A47`); `design/`; a real Gateway.

### A51 — 24/7 and Weekends (`ui`, after `A43`, `A45`, `A46`, `A47`, `A57`)
- **Built before by `A57`:** everything below the window. This step draws it: the order window, the bar, the bands of the charts, every place that names a session, the candles of the weekend in the store of `A43`, and the pictures. Read the report of `A57` first.
- **Goal:** an order has the three trading hours that IBKR has since 2026-12-17, and the weekend is a session like the others wherever Keel says what time it is. "Early" and "Early + Day" can no longer be chosen anywhere.
- **Read:** `design/docs/HOURS-SPEC.md` (the whole page is new since 2026-12-22), `design/docs/FEATURE-SPEC.md` 9.2, the section on the upgrade in `docs/dev/GATEWAY-FACTS.md`, `design/r13/ORDER-WINDOW-TYPES.md` (R4, 2.2 to 2.4, section 6), `design/mockup-src/kit/keel-data.js` (`wknd`, `sess`, `tdSegs`, `TRADING_HOURS`, `hoursCheck`, `hoursStatus`, `coverage`), `design/mockup-src/app/parts/{hours,ticket,timeline,settings,portfolio}.*`, the reports of `A43`, `A45`, `A46`.
- **How:**
  1. *The session.* `SessionKind` gets `weekend`: Friday 8:00 PM to Sunday 9:00 PM, all of it Monday's trade date. It comes from the hours of the contract on the exchange `EARLY`: `HoursParser.clampWeekendClosedWindow`, which cuts such a range down to Sunday 6:00 PM, goes, and so does the hour 6:00 PM on Sunday wherever it stands as a number (`TradeDate.sundayEarlyStartMinuteET` has thirteen uses). Where the hours name no weekend there is none, and that time is closed. A weekend may begin on a Friday without trading, and it lasts 48 or 50 hours when the clocks change.
  2. *The choice.* `TradingHoursChoice` has `regular`, `extended`, `always` ("24/7"): `SMART` with `includeEarly`, server version 228, DAY and GTC, limit orders, never a default. Labels, hints, marks, status sentences and the table of what does not combine word for word from the specification, in both languages; no sentence names a release of IB Gateway. IOC works with Extended hours now. An old word in a stored file is never read as an order's choice.
  3. *Orders of other programs* that went to the exchange `EARLY` alone keep a value of their own that no menu offers: mark `EARLY`, "Early hour and weekend only", cancel yes, change of price yes on their own exchange, change of hours no. The time in force `EARLY + DAY` that IBKR sends back is DAY.
  4. *Stocks that IBKR does not trade around the clock:* the contract on the exchange `EARLY` is asked for once for each symbol and trade date, when its order window opens or its hours are needed; error 200 means no. Then 24/7 is dimmed with its sentence. While the answer is not there nothing is dimmed. If the preview comes back with 10378 all the same, the review says so and offers Extended hours, as it did for Early + Day. 10375 and 10376 are refusals with IBKR's words.
  5. *The bar:* the weekend is drawn as wide as seven hours with a cut, at the end of a Friday (filled only for 24/7 with GTC) and at the beginning of a Monday; ticks `Fri 8 PM`, `Sun 9 PM`; "now" moves through it evenly.
  6. *Typed orders:* `24/7`; `early`, `overnight`, `early+day`, `early + day`, `overnight+day` refuse the line with the sentence of section 5.
  7. *An order that stays* (GTC, GTD) says its hours from when to when, not until when, as section 2 has it now, in the review, the lists, the preview, notices and VoiceOver, also for a combination.
  8. *Everywhere else a session is named:* toolbar and lock screen, the session beside a quote, bands and separators of all charts, the replay of a day (the weekend before a Monday is one short block), the venue column of Filled, notices, alerts (All Sessions means weekends too; "once a day" counts by trade date), the market strip (the ETFs, as at night), Settings › Trading and › Connection (`228`).
  9. *Candles and quotes:* what is traded in the weekend and in the Early hour comes from the exchange `EARLY` and is joined with the candles of `SMART`, as the Early hour is today (`IBBroker+History.swift`); the store of `A43` keeps both. Time without trades is not drawn.
  10. *The simulated market* trades at weekends from the evening of its today on, thinly and with wide spreads; none of its past candles changes. A 24/7 limit order can fill there, an order for extended hours waits until Sunday 9:00 PM, a DAY order that began in the weekend ends on Monday at 8:00 PM. One of its stocks is not traded around the clock. The preview of 24/7 is accepted (Early + Day was always refused). The mock gateway answers as the real one did: 10052, 201, 10378, 200, and the hours string of the upgrade.
- **Tests:** the strings of `GATEWAY-FACTS.md` as golden tests; every row of the table in section 2 in both directions; the status sentences for the clock of the prototype and for Tuesday 8:20 PM, Friday 8:30 PM, Saturday noon, Sunday 8:59 PM and 9:00 PM; a holiday on Friday, on Monday, a half day before a weekend, both changes of the clocks; a DAY and a GTC order that live through a weekend, their fills in Monday's Filled; the two old words of a stored file; typed lines; an order on the exchange `EARLY` from another program. Through the window: choose 24/7, see the types, the times in force and Stop and target dimmed with their reasons, review, send, find the mark in Orders; the same in Chinese; the clock of the simulated market moved to a Saturday, then every page looked at.
- **Pictures:** `ticket-stock-247` in the place of `ticket-stock-early-day`, `ticket-stock-247-gtc`, `ticket-247-types-menu`, `ticket-review-247`, `palette-247`, `palette-early-refused`, `orders-247`, `toolbar-weekend`, `timeline-weekend`; `ticket-review-10378` with its new sentence. The prototype's are in `reference/ui-shots/` (`hours-247-*`).
- **Not yours:** `design/`, a real Gateway.

### A Log That Explains a Fault Afterwards: `A52`, `A53` (`ui`)
The owner, 2026-12-23: "Is there a log too? That makes it easier to analyse problems later". Until now there is a folder and a function (`DiskStore.appendLogLine`) that nothing calls. The aim of both steps: somebody who was not there finds the cause of a fault from the log alone, in the simulated market and later with a real account. `A52` is the log of the app and of every broker, `A53` the part below it, IB Gateway, and the command that marks a moment. Two critics read the first draft of this plan; what stands here is the second one.

### A55 — The Log: Its Interface, Its Writer, Its Form (`logic`, after `A42`, `A46`)
- **Goal:** the part of the log that needs neither the app nor IB Gateway, so that `A52` and `A53` can be built on it at the same time. Taken out of `A52` on 2026-12-23.
- **Read:** the whole of `A52` and `A53` below, `design/docs/FEATURE-SPEC.md` 9.10, `Sources/KeelStorage/DiskStore.swift` (`logs/`), `docs/dev/RULES.md` (rule 20).
- **How:** the points 1, 2, 3, 6 and 7 of `A52` and point 9 (`docs/dev/LOG.md`), with the kinds of point 4 and those of `A53` (`in`, `out`, questions, `line`, `gateway`, `mark`) as a type, so that both steps only add calls. What is counted instead of written (prices, repeated values) is counted here, by contract and minute. The replacing of account numbers and the leaving out of point 6 happen here, in one place, whatever the caller hands over. The small helper of point 5 for an error that nobody is told about stands here too. A reader for tests gives the lines of a run by kind, order or symbol.
- **Tests:** one invented word in each field that point 6 names, then a search for all of them in the files; midnight, a clock set back while it runs, a new time zone; the limits of days and size; a full disk and a folder without permission; an end by force in the middle of a line (a program of the test's own) and the next start; two copies at once; 1,000 prices a second cost less than one percent of a core and nothing on the thread that calls; a call that waits longer than 5 milliseconds.
- **Not yours:** the calls in `KeelCore`, `KeelApp` (`A52`) and `KeelIB` (`A53`); Settings.

### A52 — The Log of the App (`ui`, after `A42`, `A43`, `A44`, `A46`, `A47`, `A55`)
- **Built before by `A55`:** the points 1, 2, 3, 6, 7 and 9 with their tests. This step calls it: the points 4, 5 and 8, and the eight situations of the tests. What is in main of `A45`, `A47`, `A48` and `A49` when it begins has its lines too, of `A49` the switch of accounts (asked, waited for, done) and each late answer that was thrown away. `A53` is built at the same time in `KeelIB`.
- **Read:** `design/docs/FEATURE-SPEC.md` 9.10, `design/mockup-src/app/parts/settings.js` (`budget`, group On This Mac), `Sources/KeelStorage/DiskStore.swift` (`logs/`), `Sources/KeelApp/{main,AppDelegate}.swift`, `Sources/KeelDomain/Broker/{KeelBroker,BrokerEventHub}.swift`, `Sources/KeelDomain/Alerts/AlertEvaluator.swift`, `docs/dev/reviews/WALK-1.md` and `WALK-2.md` (the faults a log has to explain).
- **How:**
  1. *One interface, one writer.* The interface is a type in `KeelDomain`: one synchronous call with kind, event and fields, handed in from outside and silent when nobody hands one in, so that a test without a folder of its own writes nothing. The writer stands in `KeelStorage`: a `final class` with a `Mutex`, no actor. A call puts the values into a buffer and returns; cleaning and JSON happen on the writer's own thread. `appendLogLine`, `readLog` and `logs/keel.log` go: they read and rewrite the whole file for each line.
  2. *The file* is `logs/keel-2026-12-23.jsonl`, a JSON object in each line, a file for each day of New York. It stands in the root folder, never in the folder of the sample day, which is emptied at each start. Each line has the time in New York with its offset, to the millisecond; the run (a random number drawn at the start); a running number; the seconds since the start (`ContinuousClock`); the broker (simulated, paper, live); kind, event, fields. Time, name of the file and age come from the clock of the Mac, never from `KeelClock`, whose sample day begins at the same moment at each start; where the two differ by more than a second, the line has Keel's time too. A change of the Mac's clock or time zone has a line, and a run never goes back to an older file. Lines about orders, fills, candles and alerts name the trade date. The first line of each run and of each file has the number of the form, version and commit, macOS, language and time zone.
  3. *When it is written:* the writer works as soon as something is handed over and collects only counted streams for a second. What the person does, orders and faults are written by the caller itself, together with what waits before them, in one plain `write` that ends with a line break (measured on this Mac: 1 microsecond, at most 36), because a crash often follows them by less than a millisecond. If such a write takes longer than 5 milliseconds, the caller only hands over for the rest of the run, and a line says so. A `write` that has returned survives a crash and an end by force; there is no `fsync`, and a power failure may cost the last seconds. When the log cannot be written, everything goes on without it, and one notice says so.
  4. *The kinds:*
     - `app`: opened in `main.swift` before anything else; each part of the start with its duration or its error; quit, sleep, wake, lock, unlock, screens; whether the last run ended in order; memory and processor every five minutes.
     - `press`: each click, key and shortcut, once, in `sendEvent` of the window classes: the window, the sheet, popover or menu in front, name and identifier of the control or row under the pointer, the place, the size of the window. While Keel is locked or a text field has the keyboard, only that something was typed, never what.
     - `do`: what came of it: the command or change, its subject, and done, refused and why, or opened what. In `dispatchCommand`, which turns away a dimmed or locked command without a word today, and in the functions of `KeelStore` and the view models that change something. A `press` without a `do` is a press that did nothing, the most frequent fault of both walks.
     - `view`: each change of page, symbol, tab, interval, filter, moment of the replay, sheet, popover and preview; the range of the chart, and who set it.
     - `broker`: the same for every broker. A wrapper around the one that `chooseMarket` returns logs each call with its subject, who asked, the time it took and its result in short or its error; `BrokerEventHub.publish` logs each event. Quotes, depth, prints, running candles, profit and loss and repeated account values are counted for each contract and minute, with the first and the last. The simulated broker also says what it decides by itself: a line it takes away, the candle a price goes into, each match of an order.
     - `order`: one thread for each order, with one number of Keel's own from the opening of the window on, and the numbers of the broker, the parent and the group as soon as they are known: what was typed and understood, what the review showed (each field, the quote and its age), the answer to the preview, Confirm, sent, each status, fill, commission, change and cancel, each refusal, those of the trade gate and of Keel's own checks too.
     - `state`: what Keel holds and shows: the connection; the figures of the account with their time; each position with the price used, its age and where its day's profit comes from; the open orders; for each symbol on the screen the price, its age and whether it counts as live, delayed or frozen; for each alert that is on its value, level, side, and why it is not measured. After each load, after each outage, at the opening and at Confirm of a review, and every five minutes.
     - `alert`: made, changed, sounded, or crossed in silence, with the value before and after, the level, time and source of the quote, and each channel that was left out and why. `AlertEvaluator` names what it passes over with `continue` today (no line, price not live, outside its hours, a value missing, waits for the candles of the day, side not known, level moved, not armed), and a line is written when that reason changes.
     - `data`: read, written, damaged, put aside, imported (the kinds of rows that were left out, with their number), undone.
     - `fault`: what cannot be (the fills against the filled quantity of an order, the positions after a load against those before, more lines than the budget has), and each error the person is not told about.
  5. *No error vanishes.* About 250 `try?` stand in `KeelCore`, 50 in `KeelStorage`, 19 in `KeelApp`; beside them `guard … else { return }`, `default: break`, `catch` that only sets a state, the 19 of `MarketHub` first. Where nothing is an ordinary answer (reading typed text, a cancelled sleep) they stay; everywhere else the error or the branch gets a line, through one small helper, so that the place reads as before.
  6. *What does not stand in it:* the PIN and anything out of `config/lock/`, passwords, typed text other than orders and symbols, notes, headlines and articles, the address and the name of the Gateway (both are `gateway`), the home folder (`~`). An account number is replaced, in its field and in free texts as a whole with its letters, by an invented one that keeps the letters in front and counts the accounts in its last digits (`DU0000000` for the first one on paper); which is which is kept in `data/`, outside `logs/` and outside every export. Amounts, positions and orders do stand in it. Only the person can read the folder.
  7. *Keeping:* 30 days, at most 500 MB, the oldest first; one day of ordinary use stays under 15 MB. Reset Keel deletes it through the writer, which closes its file and begins a new one. Two copies of Keel may run: files are opened with `O_APPEND`, and nobody deletes what belongs to a running copy. After half a line at the end the writer begins with a line break, and readers skip that half.
  8. *Settings › Data Budget › On This Mac* as in the prototype: `Log` with its size and days, and Show in Finder, below the candles of `A43`.
  9. `docs/dev/LOG.md` describes the form, each kind and its fields, and how to ask it.
- **Tests:** eight situations are played on the simulated market and then told from the log alone: an order is refused; an order fills at a price that surprises; a cancel comes too late; a price stands still; an alert did not sound, or sounded twice; a list was not saved; a click did nothing; Keel was ended by force. Further: a whole session through the real window, and one invented word put into each field of point 6, then a search for all of them; midnight and a clock set back while Keel runs; the limits; a full disk and a folder without permission; an end by force in the middle of a line, and the next start; two copies at once; 1,000 prices a second cost less than one percent of a core and nothing on the main thread. The report has the size of an ordinary day by kinds, and a list of what a person can do that leaves no line.
- **Pictures:** `settings-budget` changes.
- **Not yours:** `KeelWire`, `KeelIB` and the Help menu (`A53`); the behaviour that is logged: a fault that the log shows goes into the report.

### A53 — The Log of IB Gateway, and Note a Problem (`ui`, after `A45`, `A47`, `A55`)
- **Goal:** what Keel sent and what IBKR answered can be read afterwards, the last minutes completely; the person can mark the moment of a fault; hanging and crashing leave something behind. It has to be in before Keel meets a real Gateway.
- **Read:** the report of `A55` and `docs/dev/LOG.md`, `Sources/KeelIB/` (`IBClient`, `IBBroker*`, `IBOrderRegistry`, `IBErrorClassifier`, `PacingScheduler`, `MarketDataBudget`), `docs/dev/GATEWAY-FACTS.md`, the reports of `A33` and `A34`, `design/mockup-src/app/parts/problem.*`.
- **How:**
  1. *Messages.* `in` is written in `IBClient.runInboundLoop` after decoding, `out` in `IBClient.send`, `sendRawWithoutSessionGate` and the handshake: name of the message, number of the connection, request or order, what that number stands for, the fields that are set. Not in `IBFrameConnection`, which knows none of this and serves the mock too; it only counts frames and bytes, so that the log can prove that no message is missing. In full: everything that goes out, and of what comes in the session, settings, orders, statuses, fills, commissions and errors. All other kinds are counted for each request and minute with the first and the last; of the account values one line for each round, with those that changed; answers with candles, contracts and option parameters with their number, first and last. A kind that Keel does not know stands there in full, at most ten a minute; a message that cannot be decoded with its number, its length and its first 64 bytes.
  2. *Questions.* Each question to IBKR has one number from the place that asked to the answer: asked, waiting and for which limit, sent, dropped before it was sent and why, answered, given up, answer thrown away because it came too late. What has been open for more than ten seconds is named every ten seconds. Further `line` (each line opened, closed or taken away, for whom, the budget), `gateway` (each attempt to connect, versions, client number, port, whether it is this Mac, the loss and its reason, each attempt to come back, the data farms, the heartbeat, the distance of the two clocks) and `error` (number and text of IBKR, what it belonged to, and what `IBErrorClassifier` and each branch of `IBBroker+Orders.handle` made of it).
  3. *Orders:* `IBOrderRegistry` writes the old and the new status, the message that caused it, and whether it was published, held back or not understood. The line of an order is written before its bytes leave, by the actor that sends; when that fails, the order goes out all the same.
  4. *Cleaning* happens on the decoded message, before it is encoded again: besides what `A52` replaces also `customerAccount`, `submitter`, `model`, `trustedIPs`, an `orderRef` that Keel did not make, the pattern of a symbol search, headlines, articles and bulletins, in both forms of messages. Account numbers are learned from every field that has one.
  5. *The last minutes, complete:* cleaned messages with time and direction, for the simulated broker its events, in two binary files of 32 MB that take turns. They are put aside as a copy, with the reason, when the person notes a problem, an order is refused or gets no answer, a fault gets a line, the connection is lost or Keel hangs: at most five copies and 200 MB, inside the 500 MB. A start first puts aside those of a run that did not end in order.
  6. *Hanging and crashing:* a thread of its own asks the main thread once a second and measures with `SuspendingClock`, so that sleep is no hang. More than half a second gives a line with the command before it; after three seconds macOS takes a sample (`/usr/bin/sample <own pid> 1 10 -mayDie`, at most three a day; tried on this Mac with a small program of our own, ad hoc signed as Keel is). A start after a run that did not end in order names the new reports of Keel in `~/Library/Logs/DiagnosticReports`, and looks once more a minute later.
  7. *Help › Note a Problem…* as in the prototype: one sentence, the pictures of Keel's windows, taken before the sheet opens, and Save: a `mark` with a `state`, and the last minutes put aside. *Save and Export…* makes one zip (`NSFileCoordinator`, `.forUploading`, from a folder that is deleted afterwards): the last seven days, what was put aside, the pictures, the reports of macOS, and a page with versions and settings, written from the settings as the app knows them: never a copy of `config/`, and nothing of `config/lock/`. A test sets a PIN and finds neither its salt nor its check value in the log, in the zip and in the file for another Mac. It says that orders and amounts are in it. Nothing is ever sent by Keel.
  8. *Reading it:* a script beside `docs/dev/LOG.md` answers for one order, one symbol, one run, one minute, and prints the last minutes decoded. A helper for tests gives the order messages of a log to `IBOrderRegistry` and shows each order after each message, so that a fault from a real Gateway becomes a test. A whole session is not played back into `IBClient`: request numbers, waiting turns and counted streams are against it, and `LOG.md` says so.
  9. `A52` is built at the same time and gives the app its lines (`main.swift`, `AppDelegate`, `KeelStore`, the windows): a change of yours there stays small and in a block of its own.
- **Tests:** `KeelStore` over `IBBroker` over the mock gateway (`KeelIBTests`) for what needs messages: an order stays at Sending; the connection is lost at night and comes back; a chart has a hole; the figures of the account differ from TWS; a search is never answered; each is told from the log alone. A session with three orders, a refusal and a lost connection gives the same last state of each order from its log. A hang of five seconds and an end by force leave what point 6 says. A whole day of the mock with 20 positions, a chain and candles stays under 15 MB. One invented word in each field of point 4, then a search through the day, the last minutes and the zip. The sheet through the real window, in both languages.
- **Pictures:** `problem`, `problem-noted`, `menu-help`.
- **Not yours:** `design/`; the settings of IB Gateway's own log.

### A54 — Return Takes What Stands in the Field (`ui`, after `A45`, `A47`)
- **Goal:** a symbol that is typed and confirmed with Return in one go is the one that is opened or added, however late IBKR answers.
- **Found on 2026-12-23** by typing without a pause (`AppUser.pressQuickly`): "V" and Return adds VIX to a list, and opens VIX from the search panel, because Keel knows VIX already and Visa only when IBKR has answered. "MU" and Return in the search panel does nothing at all: no row is highlighted yet, the Return is lost and the panel stays open. The simulated market answers at once, so nobody saw it; a real Gateway answers one search a second. Only the add field of a list remembers a Return (`addWhenFoundQuery`), and only while it has no row at all.
- **Read:** `CommandPalettePopover`, `CommandPaletteViewModel`, `ListPaneView`, `AddSymbolPopover`, `commitWatchlistAddSymbol` and `commitAddWhenFound`, `ChartsAddSymbolPopover` and `commitChartsAddSymbol`, in `SettingsViewModel` the search of the lock stocks and the field of the market strip, `MarketHub.search`, the reports of `A40` and `A47`.
- **How:** one rule in one place of `KeelCore`, and all five fields ask it.
  1. When the highlight has been moved since the last letter, by an arrow key or the pointer, Return takes the highlighted row.
  2. Otherwise it takes the row whose symbol is exactly the text. When there is none and the answer for this text is still on its way (also while the question waits for its turn or for the rest after the last letter), the Return is remembered, and the field shows that Keel is still searching, in the words it has for that.
  3. When the answer comes, the exact symbol is taken, or else the first row that can be taken. An answer that names nothing leaves the field as it is, with its sentence.
  4. A remembered Return ends with the next letter, any other key, a click, the closing of the field, the lock, a lost connection, a refused search, and after five seconds on the clock of the store. After that nothing opens and nothing is added by itself.
  5. A typed order whose symbol Keel does not know yet ("buy 10 mu 110") opens the order window with it when IBKR has named the contract. An order is never sent from the panel.
- **Tests:** in each of the five fields, with the keys struck in one go: a symbol that begins another one Keel knows; one that Keel does not know; an answer that comes late, never, refused, and after the text has changed; an arrow key and then Return; Esc while Keel waits. One test with a broker that takes a second for each search, as the Gateway does.
- **Not yours:** the ranking and the look of the results; `design/`.

### What the Early Comparison Showed
`docs/dev/reports/AUDIT-0.md`, 2026-12-23: the app beside its specification, by reading only. Each step below repeats its findings first, because a step that came in later may have repaired one; repairs the class of the fault, not the one place; and is tried with the hidden hand at the end (rule 19). The design does not change. New sentences come in both languages. What is not told to the person gets its line in the log as soon as `A52` is in (rule 20). The numbers of lines are those of `3c73813`.

### G01 — What IBKR Says about an Order Reaches the Person (`ui`)
- **Goal:** nobody believes that an order is cancelled while it works on, and Keel offers for an order only what it can do.
- **Read:** `design/docs/IB-INTERFACES.md` 2.2 and 2.7, "Real orders" in `docs/dev/GATEWAY-FACTS.md`, `design/r13/PANEL.md` (working order), the reports of `A33`, `A35` and `A44`.
- **Repair:**
  1. *A cancel that fails.* `KeelStore` drops the error of `cancelOrder` and `cancelAllOrders` at three places (`try?`), and a refusal that comes later (161, 10147, 10148) ends in `.brokerNotice`, which nobody reads. Refused at once: a note where the orders stand, with the order, the reason in IBKR's words and "It is still working."; for Cancel All one note that names how many are left. Refused later: a notification of the kind Orders, whatever page is open. An order that filled or ended meanwhile is said to have done so, not to be still working. A lost connection says that nobody knows yet, and the lists of the next connection settle it.
  2. *Whose order it is.* Orders of TWS and IBKR Mobile can come with client number 0 and order number 0, and 0 is Keel's own client number too. `OrderReviewViewModel.isOfKeel` has the rule (the own client number and an order number that is not 0). It moves to `Order` in `KeelDomain`, and every place asks it: Portfolio (rows, menu, Modify, Cancel), the preview with its sentence "Placed in another app…" (it compares with a fixed 0 today), the question before a cancel, `KeelStore`. The chart is `G07`'s. Finished orders keep their rule (`permId`): after a restart they have neither number.
  3. *Notices about an accepted order* (399, 404, 2109, 2161 and every other one that is no failure): the event carries the order it is about. The order keeps the latest one while it works, and the preview shows it under State as `IBKR: <message as sent>`; once per order and message it is a notification of the kind Orders. A notice that repeats what the waiting reason says already is not told twice.
  4. *Margin warnings:* message 2148 becomes a notification of the kind "IB margin warnings" with IBKR's text as it came, its three switches and its sound. The simulated market can send one for a test.
  5. *The advice under a rejection:* "Reduce the size or free up margin…" only when the reason speaks of margin, equity or buying power; otherwise "Change the order and send it again."
- **Tests:** over the simulated broker through the real window, and over the mock gateway for the messages: a cancel that is refused at once, after a second, after a fill, and with a lost connection; Cancel All with one order that stays; an order with client 0 and order number 0, and Keel connected as client 7, in the list, the menu, the preview and the question; 399 on an accepted order; 2148 with each switch off; a rejection for margin and one for a wrong stop. In Chinese no sentence of Keel's own is English.
- **Pictures:** `orders-cancel-refused`; `peek-working-order` changes only when the order has a notice.
- **Not yours:** `TradeChartViewModel`, `Sources/KeelUI/Chart/` (`A43`, `G07`); the order window.

### G02 — The Option Chain Has Every Strike (`ui`)
- **Goal:** the chain of a real expiry reaches as far as IBKR lists it, and its head says what the prototype's says.
- **Read:** `design/docs/FEATURE-SPEC.md` 6, `design/mockup-src/app/parts/options.js` (lines 115 to 124), `design/docs/IB-CAPABILITIES.md` (lines, option chain), the reports of `T20`, `A19` and `A29`.
- **Repair:**
  1. `IBBroker.optionChain` cuts the expiry to 15 strikes on each side (`strikesEachSide`). The chain gets a row for every strike of the expiry from the contract details. One-time quotes are asked for the nearest ones as today, and for held and working contracts wherever they lie; the others are empty (`—`) until they are in sight, when `syncOptionChainNeeds` gives them a line, as it does already. Scrolling quickly over a hundred strikes must not ask for a hundred lines: a row gets one when the scrolling rests, and the budget of `MarketDataBudget` holds.
  2. The marks of the expected move, of held and of working contracts stand on their strikes however far out; Open Chain on such a contract scrolls to it. The chain opens at the price as today.
  3. The templates of the strategy builder take their strikes from the whole expiry; a leg without a quote says so until it has one, and a strategy is not sent with a leg that has no price.
  4. The simulated market and the mock gateway get one expiry with at least 120 strikes in a test market; the canonical day keeps its chains.
  5. *Option volume:* the line of the underlying asks for the generic ticks 100 and 105 as well (answers 29, 30 and 87); today's volume is calls and puts together. Both numbers go through `Quote` to `OptionChainEnvironment.optionVolumeToday` and `optionVolumeAverage`; the simulated broker gives them too. When one is missing, the line is shortened or left out, as the view model does already.
  6. *Tool tips in the head* for IV, IV rank, expected move, option volume and Greeks, in the words of the prototype without its names of messages and tick numbers, and as help for VoiceOver.
- **Tests:** an expiry with 1-dollar strikes through the mock gateway: number of rows, number of requests, lines given back after scrolling; a held and a working contract 40 strikes away, opened from Portfolio; an iron condor on it; the volume with both numbers, one, none; an index.
- **Pictures:** `options-chain` changes (the volume in the head); `options-chain-far-strike` is new.
- **Not yours:** which columns are saved (`G07`).

### G03 — A Risk of an Option Is Told, and a Notice Can Be Answered (`ui`)
- **Goal:** what the bell, its red badge and the switches in Settings promise happens.
- **Read:** `design/docs/FEATURE-SPEC.md` 1, 6 and 7, `design/r13/ALERTS.md` 3.6 and line 194, `design/mockup-src/app/parts/notifications.js`, `Sources/KeelDomain/Portfolio/OptionRiskEvaluator.swift`, the reports of `A37` and `A46`, the plan of `A49`.
- **Build:**
  1. *Option risk.* `positionRisks()` only fills rows of the bell's Alerts tab; `RiskAlert.toNotificationItem` has no caller. In a file of its own beside `KeelStore`: the risks are looked at again when a position or a price that counts for one changes, at most once a second. A new one (assignment, expiry, pin) is delivered through `deliverCategoryNotification` as Option Risk, with its sound, under Needs Action when it is urgent, and its button opens the option chain. The concentration of a stock stays a row of the Alerts tab.
  2. *Once means once:* for each account, contract, kind and trade date, and once more when it becomes urgent; also after a restart (the notifications that are kept tell). A price that swings around the strike does not repeat it. A frozen or missing price starts nothing. When the position is closed or the risk is over, the notice no longer needs action, but stays readable. The sample day already has one such notice: it is not doubled.
  3. *Text* in both languages through `EngineText`; on the lock screen and in locked notices no symbol, as with alerts.
  4. *Buttons in the notices of macOS:* one `UNNotificationCategory` for each repeat rule with the two buttons of 3.6, in the language that is chosen now, registered at the start and when the language changes. A press does what the same button in the bell does. While Keel is locked a notice is neutral and has no buttons, and a button of an earlier notice changes nothing and leads to the lock screen (`design/docs/LOCK-SPEC.md`, 6). An alert that is gone does nothing.
  5. *In a replay* the badges of the bell and of the sidebar and what VoiceOver says count what had arrived by the moment shown (`effectiveNotificationEntries`); the badge in the Dock stays that of now.
  6. *An alert on an option* names its contract in the chosen language in the sentence of New Alert, in the list, in the bell and in the notice (`contract.displayLabel` in `AlertKindCatalog` is English); what is stored stays as it is.
- **Tests:** a short call whose price moves into the money: bell, badge, Needs Action, sound and notice, each switch off in turn; the swing, the restart, the closed position, the frozen price; each button of each rule with a stand-in for the notification center, locked and unlocked; a replay of the morning; an option alert in Chinese.
- **Pictures:** `bell-popover-option-risk`; `trade-replay` changes (the badges).
- **Not yours:** the switches of macOS notices in Settings (`A47`); no test and no run posts a real notice (rule 15).

### G04 — The Window Comes First, and an Open Question Is Kept (`ui`, after `A49`)
- **Goal:** Keel always opens and says what is wrong; an order whose answer is missing is not forgotten; an account number is never written out.
- **Read:** `docs/dev/reviews/CODE-1.md` (keeping-3), the reports of `A22`, `A33`, `A36` and `A49`, `Sources/KeelApp/AppDelegate.swift`.
- **Repair:**
  1. *The start.* `AppDelegate` connects before it builds the store, and `KeelStore.start()` connects before there is a window; when the broker does not answer, or refuses the account because it is not kept in dollars, nothing opens. The store and the window are built first, the connection comes afterwards; until then the window says "Not connected" with Connect, as after a reset, and no page shows a number that nobody sent. A refusal stands there with its reason. The first connection that stands names the account, as `A49` has it.
  2. *A file that cannot be loaded* (settings, lists, notifications, alerts, lock stocks): it is put aside as a damaged one is today, Keel starts with what the rest says, and a line names what is missing. When the folder itself cannot be used, a question says so with the reason of macOS and Quit. The lock is never open because its file could not be read.
  3. *An order without an answer.* `trading.unanswered` and `IBBroker.lostAnswers` are in memory only. When an answer is lost, the draft, the time, the number and whether it is a change go to the disk, with the account, before anything else happens. After the next start and the first lists they are resolved as they are without a restart: arrived, or never arrived and the draft is offered again. What was resolved is deleted; what the lists of a later New York day can no longer tell is said to be unknown, not lost. Nothing is ever sent by itself.
  4. *The account number* in the masked form of History (`HistoryWords.masked`) wherever it is shown or read aloud: title bar, order window, review, About, Settings › Connection, the popover of accounts, notices. One function, moved to a common place; `accountId` itself stays what the broker and the files use. The width of the title follows the shorter text.
- **Tests:** a broker that never answers, one that answers after ten seconds, one that refuses; each file damaged and unreadable, the folder without permission; quit between the loss of the connection and the next one, with an order that arrived and one that did not, a changed order, another account; a search for the whole number through every text of the window and of VoiceOver.
- **Pictures:** `start-not-connected`; every picture with the title changes a little (the number).
- **Not yours:** a real transport and the address of a Gateway (the hookup step).

### G05 — Portfolio Shows Prices as They Are (`ui`, after `A48`)
- **Goal:** the same price reads the same in the list, the order window, the chart, the preview and the notices.
- **Read:** `design/mockup-src/app/parts/portfolio.js`, `Sources/KeelCore/Trading/TradingPhrases.swift` (`price`), `Sources/KeelCore/Peek/PeekStageBuilder.swift` (`priceDecimals`), the reports of `A44` and `A48`.
- **Repair:**
  1. *One format for prices,* in `KeelDomain` beside `KeelFormat`: two decimals; four when the price is below a dollar or has more than cents. An average cost of a dollar and more keeps two, because it nearly always has a remainder. `TradingPhrases.price` and `PeekStageBuilder.priceDecimals` use it. Portfolio formats prices with a fixed 2 in the cells of positions, the titles and prices of orders, trail and offset, fills and the gallery; so do `OrderSentences` (titles and rows of the review), `TradingPhrases.distance`, `SentOrderNote`, the Activity tab and the title of a fill's notification. Money (values, P&L, commissions) keeps two decimals. The columns stay aligned at the point and wide enough.
  2. *Cancel if:* the note of a waiting order says "Held at IB until …" for a condition that cancels it (`OrderSentences`, `stateNote`). It says what holds the order, or nothing, and the sentence keeps "cancel if".
  3. *IV* in Positions is multiplied by 100 always; the guess "below 2 is a fraction" goes.
  4. *Gallery:* the percent beside the unrealized profit when the tile stands for one stock position alone, as in the prototype.
  5. *"Rel ≤"* comes from the language file, as Mid does.
  6. *Not connected* (after a reset, or before the first connection): instead of "No positions yet…" the page says that Keel is not connected and does not know the positions, with Connect; sums and counts are `—`. The other tabs likewise.
- **Tests:** a stock at 0.4567 and a fill at 184.355 through position, order, review, fill, gallery, preview, Activity, notice and VoiceOver; a trail of 0.0050; an average cost of 176.2033; a stop with Cancel if; IV of 45% and 250%; a reset, then each tab; the canonical day unchanged except the gallery.
- **Pictures:** `portfolio-gallery` changes; `portfolio-not-connected` is new.
- **Not yours:** `OrderTicketViewModel`, `OrderReviewViewModel` (`G06`); in `KeelStore` only the title of a fill.

### G06 — The Order Window Says the Whole Order (`ui`, after `A57`)
- **Goal:** what the window and the review say is what IBKR gets.
- **Read:** `design/r13/ORDER-WINDOW-TYPES.md` (F7, F8, sections 4 and 12), `design/mockup-src/app/parts/ticket.js` (line 199), the reports of `A35`, `A45` and `A57`.
- **Repair:**
  1. *Taking away a price cap.* `OrderTicketViewModel.patch` cannot say that a field was emptied, so an emptied cap of a working MidPrice or Relative order is not sent, while the review shows the order without one. `BrokerOrderPatch` gets a value of its own for "no cap"; the row of changes reads `Price cap: 185.00 → None`; `IBOrderMapper.applying` sends the order without `lmtPrice`; the simulated broker and the mock do it too. That IBKR takes it is not known: when it refuses, the order keeps its cap and the refusal is shown. List it as untested in the report.
  2. *Attached stop:* when it is a stop limit, the review and the strip under the form name both prices ("Sell stop 180.67, then limit 180.67"), and "Loss at the stop" says that the order may stay unfilled below its limit. The default and the prices stay: they are a question to the owner (`AUDIT-0.md`).
  3. *Relative, $ to %:* at least 0.01%, and back to dollars on the price step of the contract, at least one step.
  4. *Closing while another program sells:* the open review compares the working orders of the contract at each update. A new one that can fill beside it is named, with the box to tick, and Confirm waits for it; one that goes away takes its line along.
  5. *The small chart* shows as many of the last candles as fit at the width that Trade gives a candle (4.2 points), instead of a whole trade date pressed together; the lines of the draft and its scale follow. `A51` draws its bands on it.
- **Seen by hand in the joined version of 2026-12-23:**
  6. *Return changed a typed quantity.* In a sell order Tab leads from the quantity to `25%`, and Return presses it: 50 NVDA became 152 without a word. Return in the order window always goes on as it does in a field, also when a button that only fills in a value has the keyboard (`25%`, `50%`, `All`, the choices of a price); Space presses such a button.
  7. *The review is read out.* VoiceOver speaks the head and the foot of the review only (`OrderWindowSheetController.speakHead`), not side, quantity, price, time in force, what is cancelled with it and the figures of IBKR's preview. What `OrderReviewView` draws is spoken from the same lines, in their order, and again when the figures arrive. The question about cancelling and the sheet of an exercise are looked at with it.
  8. *One order can be cancelled with the keyboard.* Delete on the chosen row of Orders asks the question that its button asks (`KeelTableView.onDeleteRequested` has no listener anywhere), and Tab reaches the buttons of the preview (Modify, Cancel Order, Open on Trade), which it goes round today.
- **Tests:** Tab, Return and Space after a typed quantity, in a sale of a long and of a short position; the spoken text of a review before and after the preview, of a close that cancels a stop, in both languages; an order cancelled from the list and from the preview without the mouse; emptying the cap alone and together with a quantity, at the simulated broker, at the mock, and refused; both kinds of attached stop in the review, in both languages; the units to and fro at 0.01 on prices of 5, 221.26 and 900; an order that appears and one that goes during a review; the number of candles at both sizes of the window.
- **Pictures:** `ticket-review-armed`, `ticket-stock`, `ticket-option` and `ticket-stock-limit-bracket` change; `ticket-modify-cap-removed` is new.
- **Not yours:** `OrderSentences`, `TradingPhrases` (`G05`), except new sentences.

### G07 — The Chart Keeps Its Drawings and Explains Its Tags (`ui`, after `A43`, `G01`)
- **Goal:** what somebody drew on the chart stays where it was drawn, and what stands on the chart can be asked.
- **Read:** `design/docs/FEATURE-SPEC.md` 3 and 5, `design/mockup-src/app/parts/chart.js` (`tip`), `chart.html` (`data-tip`), the reports of `A39` and `A43`.
- **Repair:**
  1. *Measure and Patterns* keep only the numbers of their candles (`ChartToolAnchor.barIndex`). Both ends are kept by time and price, like the pinned candle, and found again in the candles shown: after older ones were loaded, after a new one, with other hours, in another interval (the candle that contains the moment). When a moment is not among the candles, the drawing is not shown and comes back with them. It belongs to its symbol: another symbol does not show it, a replay to a moment before its end neither. The numbers are those of the candles it stands on now.
  2. *Swiping:* `ChartInteraction.handleScroll` rounds each single event to whole candles and forgets the rest. The rest is added up, forgotten when the gesture ends or turns round, and the end of the swipe (momentum) counts too. A wheel with steps moves at least one candle a step. The same on the tiles of Charts and in the chart windows.
  3. *Tool tips:* the canvas shows `tooltip` of the line or tag under the pointer after the usual wait of macOS, on Trade, on tiles and in chart windows, not while something is dragged; the head of Trade shows those that the view model has for the last price, the session and Frozen.
  4. *An index:* the sentence in the head comes from `phraseBook.indexNotTradable`.
  5. *Zoom In and Zoom Out* on 1M, 3M, YTD, 1Y, 5Y and Max begin from the range that is shown, as pinching does; at the limit they are dimmed.
  6. *Whose order it is:* the lines on the chart ask the rule of `G01`; one of another program cannot be dragged, and its tool tip says why.
  7. *After a restart* the Trade chart has its interval and the option chain its columns: two fields more in the record of the layout; a file without them loads.
  8. *Charts:* choosing another set gives back the mark of a pinned lens (`updateChartsTransientMarker`), so that the next Esc does something.
- **Tests:** through the real window: a ruler, then 15m, 1D and back, another symbol and back, older candles, Extended Hours off, a new candle, a replay; a slow swipe of 40 events of 1 point against one of 40 points, and one to and fro; the tool tip of each kind of tag; an index in Chinese; zoom on 1Y; a restart; the lens and Esc.
- **Pictures:** none new; `trade-chart-measure-pattern`, `trade-chart-ruler-overlay` and `trade-chart-pattern-overlay` stay as they are.
- **Not yours:** the bands of the sessions (`A51`).

### G08 — Lists That Stay True, and Small Things (`ui`, after `A47`, `A54`)
- **Goal:** a list shows the right symbol first, today's ranking and all of its marks; then what fits nowhere else.
- **Read:** `docs/dev/ANSWERS.md` (the lists in the sidebar), `design/mockup-src/kit/keel-data.js` (`search`), `design/docs/IB-CAPABILITIES.md` (Scanners, Tick-by-tick), the reports of `A18`, `A34` and `A54`.
- **Repair:**
  1. *One ranking for every symbol field* (search panel, add field of a list, Charts, lock stocks, market strip): the exact symbol, the beginning of a symbol, the beginning of the name, the beginning of a word of the name, then from three letters on anywhere in the name; within one rank the present order. What IBKR adds is ranked with the rest, without moving a row that was highlighted by hand. The rule of Return is `A54`'s and stays.
  2. *Scanner lists* are asked again every 60 seconds while they are in sight (sidebar, Charts), one request at a time, never while Keel is locked, hidden or not connected, within the ten scanners of the budget. While the pointer is over the list its order is held, as in a sorted one. An empty or refused answer keeps the last ranking.
  3. *In a list that scrolls* the symbol column keeps room for a symbol of five letters and for a bell beside one of four, at the default width: the gaps and then the figure columns give way, and Chg as in a narrow sidebar. No symbol of up to five letters is cut.
  4. *Trades:* the tape of a stock that was left is kept for 15 seconds as long as there is a free place; when it must go earlier, the next question for the same stock waits until 15 seconds have passed since the last one, and the panel says that it is waiting.
- **Small things:**
  5. Clicks, keys and scrolling in the floating preview count as activity for the automatic lock (`PeekFloatingPanel.onUserActivity`).
  6. Keyboard Shortcuts gets the rows it lacks beside the prototype's picture (double click, right click, drag, Space in a replay, Option-Up and Option-Down in lists), each only if the app does it.
  7. Hide Toolbar and Show Toolbar have Option-Command-T.
  8. "Let alerts through Focus" is dimmed as long as the app is not signed with the permission of macOS for it, and says so; the stored value stays. Look up the rule in the headers of the SDK and write in the report what you found.
  9. *Changing the PIN:* after "Incorrect PIN" the keyboard goes back to the current PIN, which is empty; today what is typed next is added to the new PIN. The note "Set a 6-character PIN…" goes as soon as a PIN is set.
  10. *New Alert at 960 × 600 with large text:* the two buttons of a pair stand under one another where the pair alone is wider than the line (`AlertKindGridView.arrange`); "Bounces 2% From Its Low" is cut today.
  11. *Account figures in two rows:* the bar under Excess liquidity keeps its distance from the number (`AccountSummaryView`, the place of the bar).
  12. *Closing Settings never ends Keel.* With the main window closed Esc in Settings ends the app without a word, and with it the alerts (`applicationShouldTerminateAfterLastWindowClosed`). Keel goes on, and its icon in the Dock opens the window again.
  13. *A list that is deleted takes its chart window along,* as the question says, and Undo brings both back. Today the window stays as "Set · Charts" without a chart, also after a restart (`WatchlistViewModel.confirmPendingWatchlistDeletion`; the way over Charts does it right). A set that no longer exists opens no window at the start.
  14. *A history file that was put aside:* the notice says that the imported trades are not shown and that the statements have to be imported again; "What could be read is in use" is true only for the other files. The name of the file that is kept has the real date, not that of the simulated day.
- **Tests:** "mic", "app", "mu", "tai" in each of the five fields, with an answer of the broker that comes later; a scan whose ranking changes, under the pointer and without it; the budget with two windows; GOOGL and a bell in a list of fifty at 264 points, with and without a visible scroll bar; leaving a stock and coming back after 5 and after 20 seconds, with one stream and with five; the lock after its time while only the floating preview is used.
- **Pictures:** `sidebar-add-symbol`, `sidebar-list-scanner`, `shortcuts-sheet`, `menu-view` and `settings-notifications` change.
- **Not yours:** `design/`.

### The Hookup to the Paper Gateway: `H01`, `H02`, `H03`
Decided on 2026-12-23: Keel is connected to the owner's paper Gateway as soon as the steps at work are finished. Reading first. `H01` begins as soon as `A53` is in, `H02` and `H03` side by side after `A50`, `A52` and `G04`, each on its own files. They come into main in the order `H01`, `H03`, `H02`; the joint tests of `H02` run on top of the other two. What a first look at the real market does not need stands under Later in `HOOKUP.md`. No session, test or script of these steps connects to a real Gateway. The numbers of lines below are those of the train folder on 2026-12-23 and will have moved.

**What holds for all three**
- *Reading only* has three possible causes: Keel's own switch, the word in the environment, the Gateway's own switch. On the first connection Keel's own is on.
- *Paper only:* every account that the Gateway names has to begin with D. The rule is a constant, not a setting.
- *The address* stands only in Keel's own folder on this Mac, in `config/gateway.json` and beside the account in `config/accounts.json`, and during the trial in the folder of the hidden copy: no test, document, log line, error text, export or environment holds it. Tests over a socket use the loopback address of this Mac and a port that macOS picks; a document that needs an address takes one from the range reserved for examples.
- *The numbers of clients:* 41 for the app, 42 for a copy of the trial. 0 belongs to TWS and 7 is Tape's default; Keel takes neither.
- *Two markets, never both in one run.* A change of the market counts when Keel opens again.

**Before the three: one commit of the coordinator.** It lets the steps start together; nobody changes these names afterwards without telling the other two.
1. `Sources/KeelDomain/Broker/GatewayControl.swift`:
```swift
/// Where an IB Gateway is. The person types it; it never goes into a log, an export or an error.
public struct GatewayPlace: Sendable, Hashable { public let host: String; public let port: Int; public let clientId: Int }
public enum ReadOnlyReason: Sendable, Hashable, Codable { case keel, forced, gateway }
/// Why there is no connection. No case carries an address or an account.
public enum GatewayProblem: Sendable, Hashable, Codable {
    case refused, noAnswer, unknownName, localNetwork, endedAtOnce, namedNoAccount        // worth another attempt
    case clientNumberInUse, notPaper, tooOld, notInDollars                                // not by itself
    public var isFinal: Bool
}
/// What only a real Gateway has. The simulated broker does not conform.
public protocol BrokerGatewayControl: Sendable {
    func setReadOnly(_ isOn: Bool) async               // without effect in a run that is forced to read only
    func use(_ place: GatewayPlace) async throws       // only while there is no connection
}
```
2. `BrokerError.gatewayProblem(GatewayProblem)`; `GatewayInfoSnapshot` gets `readOnlyReasons` (empty), `problem` (nil) and `showsOrders` (true) with these defaults, also when an older text without them is read. `BrokerEventHub` (line 88) and `KeelStore` (line 2988) copy that snapshot field by field: the new ones go along.
3. `Package.swift`: the target `KeelGateway` (on `KeelDomain`, `KeelWire`, `KeelIB`), on which `KeelApp` depends, and the test target `KeelGatewayTests` (on `KeelApp`, `KeelGateway`, `KeelIB`, `KeelMock` and what `KeelAppTests` has). `Sources/KeelGateway/GatewayMarket.swift` holds one function, `broker(place:isReadOnly:isForced:autoReconnect:clock:log:)`, whose transport throws `notConnected` until `H01` is in.

### H01 — The Way to the Gateway, and the Lock on It (`logic`, after `A53`, `G04`)
- **Goal:** Keel can open a real connection, and as long as it may only read, nothing leaves it that places, changes, cancels or exercises. A Gateway with any account that is not a paper account is left before anything is asked of it.
- **Read:** `Sources/KeelWire/IBFrameCodec.swift` (`IBFrameConnection`), `Sources/KeelWire/Messages/IBMessageCodec.swift` (`IBRequest`, `sendRequest`), `Sources/KeelIB/` (`IBClient`, `IBBroker*`, `IBErrorClassifier`, `MarketDataBudget`), `docs/dev/GATEWAY-FACTS.md`, the reports of `A33`, `A34`, `A53` and `G04`, rules 1, 12 and 13 of `RULES.md`.
- **Files:** `Sources/KeelWire/`, `Sources/KeelIB/`, `Sources/KeelMock/`, `Sources/KeelGateway/`, `Tests/KeelWireTests/`, `Tests/KeelIBTests/`, in `Tests/KeelGatewayTests/` what begins with `Socket`, rules 1, 12 and 13, and the network lines of `accept.sh`.
- **How:**
  1. *The lock.* Every `IBRequest` is `reads`, `previews` or `changes`, told by one exhaustive `switch` without `default`, so that a new message does not compile before somebody has decided. `changes` are: `placeOrder`, `cancelOrder`, `reqGlobalCancel`, `exerciseOptions`, `updateConfig`, `setServerLogLevel`, `reqAutoOpenOrders`. A `placeOrder` is a preview only when `whatIf` is true in the order and it has no attached orders. `IBFrameConnection.sendRequest` asks the lock directly before it encodes and writes; the lock is shut in every new `IBFrameConnection`, and only `IBClient` opens it, after the accounts were checked and only when Keel may send. So a request that waited for its turn is stopped too when the switch goes on meanwhile. `sendFrame`, `sendMessage` and the `transport` of the connection become internal to `KeelWire`; `accept.sh` finds no other place in `KeelIB` that writes to a transport.
  2. *What the lock refuses* is an error of its own (`IBClientError.readOnly`). It counts as "never left Keel" in `requestsFailed` (`IBBroker+Orders.swift:326`), becomes `BrokerError.readOnlyAPI`, leaves nothing in `lostAnswers`, `cancelsAsked` and `exercises`, and gets its line in the log.
  3. *Two states instead of one.* `IBBroker.isReadOnly` is overwritten at each load by what the Gateway says (lines 323 and 347). Keel's own state and the Gateway's stand apart; `readOnlyReasons` names each that is on, and `connected(readOnly:)` is true with any of them. `setReadOnly` takes effect at once, for the running connection and all later ones. A run that is forced has a constant: `setReadOnly(false)` changes nothing. A preview needs only a connection and the right account (`requireTrading` at 583 goes for it); when the Gateway refuses it because of its own switch, that comes back in IB's words. Placing, changing, cancelling and exercising go out only when none of the three causes is on. `showsOrders` is false when the Gateway refused to show orders (`canReadOrders`).
  4. *Paper only.* `IBClient.establishSession` checks the raw texts of the list right behind the handshake (line 1014), before the state becomes connected, before the heartbeat and before any standing line is asked for again (line 1047). Every name has to begin with D; one other name, also one that `AccountNumber` could not read, and the connection is closed with `notPaper`. An empty piece after the last comma is not a name. When no list came within two seconds, Keel asks for it (`reqManagedAccts`, as today) and waits for it until the limit of the handshake; it no longer opens a session with an empty list, but ends with `namedNoAccount`. `handleManagedAccounts` (line 2285) checks again in a running session: the lock shuts in the same moment, the connection ends. `notPaper` is final, also in the middle of a recovery: no attempt follows by itself. Tests that need another account get a `package` argument whose default is paper only; `accept.sh` finds it nowhere else in `Sources/`.
  5. *The socket.* `Sources/KeelGateway/SocketTransport.swift`, on `NWConnection`, is the only file with networking code; `accept.sh` excepts it by name, and one helper of the tests that listens on this Mac. One attempt ends after ten seconds at the latest with a reason: refused, no answer, name unknown, no way there or not allowed in the local network, ended at once. macOS may ask the person during the first attempt, so a missing way is waited for until the ten seconds are over; a refusal ends it at once. `close` wakes who reads; bytes keep their order; no error text holds the address, because `IBClient` writes the text of an error into its state and the log.
  6. *Reasons.* Each failure becomes a `GatewayProblem` in the thrown error and in `GatewayInfoSnapshot.problem`, also when a session ends by itself. A taken client number (326) at a first connection is tried five times, a second apart, then it is final; after an outage it goes on being tried, because the Gateway frees the old number late. A successful connection clears the problem. `use(_:)` replaces host, port and client number of a broker without a connection; host and port of `IBBrokerConfiguration`, the client number of `IBClient` and the transport take the new ones at the next attempt. 0 is refused as a client number.
  7. *The right instrument.* `look(up:)` (`IBBroker+Reference.swift:39`) compares kind and symbol of the answer with what was asked for, and for an option also expiry, strike and right. When a contract number was handed in and the answer is unknown or something else, Keel asks once more without the number; still something else is `unknownSymbol`. An order uses the same way.
  8. *Lines and delayed prices.* Over a real Gateway Keel begins with a soft limit of 50 lines (95 since `A201`) and 30 one-time quotes at once (`quotesAtOnce` is 62 today), both in the configuration that `GatewayMarket` makes; the first trial measures and raises them. 10089 is treated like 10168: ask for delayed prices, and say so when none come.
- **Tests:**
  - *Nothing leaves.* Over the mock gateway, which keeps every message it got, with the lock shut by the switch, and again with the switch off but the run forced: a new order; one with target and stop; a change; a change of the target and of the stop; a cancel; a closing order that first cancels a stop; Cancel All with one account and with two; exercise and lapse; `updateConfig`, `setServerLogLevel`, `reqAutoOpenOrders`; an order that waits for its turn while the switch goes on; the same through `IBClient.send` without the broker; all of it again after an outage, after 1101, and after `use(_:)`. The mock has seen no such message, only previews, and each caller got the read-only error, never "answer unknown". A test counts the kinds of `IBRequest` and tries every one that is `changes`.
  - The switch goes on between the parts of an order with target and stop: the first part stays untransmitted, and the lists of IB tell what became of it. The switch goes off: the same order goes through.
  - A preview passes in both cases; one with attached orders and one whose `whatIf` is false or missing do not.
  - *Paper only.* One live account; a paper and a live one in both orders; an empty name; no list at all, a late list; a new login while Keel is away, with lines open; a new list in a running session. In each the mock has seen the greeting, `startApi` and at most `reqManagedAccts`, no heartbeat, no line, no question about an account, and no further attempt in ten minutes of the test clock. For the running session: nothing after the new list.
  - The socket with the mock gateway behind it on this Mac: a whole connection with positions and a chart, pieces of any size, an end in the middle of a message, refused, no answer, ended at once, close while reading. The text of every error is searched for the host.
  - 326 once and for good; a contract number of another instrument; 10089 with and without delayed prices behind it.
- **Pictures:** none.
- **Not yours:** the app, the store, Settings, the files on the disk; the behaviour of orders that `G01` and `G04` repaired.

### H02 — The Person Chooses the Market (`ui`, after `A50`, `A52`, `G04`; beside `H01`)
- **Goal:** the person types the address of an IB Gateway in Settings, opens Keel again and is connected, or reads in one sentence why not. Until they turn Keel's own switch off, every button that would send something is dimmed and says why.
- **Read:** `design/mockup-src/app/parts/settings.js` (`connection`), `Sources/KeelApp/AppDelegate.swift`, `Sources/KeelCore/KeelStore.swift` (`start`, `connectToBroker`, `reconnectNow`, `currentTradeGate`, the order functions from 2243 on), `Sources/KeelCore/PhraseBook.swift` (`connectionBanner`, `tradeGate`), `Sources/KeelCore/Workspace/SettingsViewModel.swift` (`connectionSections`), the reports of `A47`, `A52` and `G04`.
- **Files:** `AppDelegate`, `KeelStore.swift` (all but what `H03` names), `PhraseBook`, `SettingsViewModel` and the views of Settings, the places that open or send an order, a new `Sources/KeelStorage/GatewayChoiceFile.swift`, `Tests/KeelGatewayTests/` but for `Socket…`.
- **How:**
  1. *`config/gateway.json`:* number of its form, market (`simulated` or `gateway`), host, port, client number, reading only. It is read before the store is built, only the user may read it, and it is written in one piece. Missing or damaged means: simulated market, no address, reading only; a damaged one is put aside and named, as `G04` does it. The defaults of `gatewayHost`, `gatewayPort` and `gatewayClientId` in `settings.json` are nobody's choice and are not taken over. Reset Keel deletes the file with `config/`, so the next start is simulated, and reading only when a Gateway is chosen again.
  2. *`AppDelegate.chooseMarket`* stays the only place that chooses. With `gateway` and an address it returns `GatewayMarket.broker`, `simulationControl` nil, one `SystemClock` for the client and the store, and `FirstStartContent.empty`; otherwise what it returns today. Snapshots and runs without a window never read the file. A closure in the initializer lets a test hand in a broker over the mock gateway.
  3. *The word in the environment* is `KEEL_READ_ONLY=1`. It is read here once and handed on as a constant. With a Gateway a copy opened by the hidden hand (`KEEL_HAND`) is forced as well, also when the word was forgotten. Nothing in the app can undo it. The simulated market does not ask for the word: hidden copies go on trying orders there.
  4. *Settings › Connection* gets, above what the prototype has, the choice Simulated Market or IB Gateway, and fields for host, port and client number in place of the three lines that could only be read; port 1 to 65535, client number 1 to 999, 41 at first. The help under the client number says that Keel sees the orders of other programs but changes and cancels only those placed under its own number. A new switch "View only in Keel" stands above the line Read-Only API, which stays the Gateway's own; it works at once in both directions and is saved before it takes effect. In a forced run it is on and dimmed: "This copy was opened for reading only." Another market, or another address while connected, says "Takes effect when Keel opens again" with Quit Keel, which takes the ordinary way out; another address without a connection is used by the next attempt.
  5. *Dimmed with the right reason.* `TradeActionGate` keeps its meaning: while any of the three causes is on, every place that opens or sends an order is dimmed, as it is today with the Gateway's own switch. Its sentence names the cause: Keel's own switch with the way to Settings, the forced run, or the Gateway's switch. In the simulated market nothing changes. (A window that opens for a preview although nothing may be sent is for later.)
  6. *The first connection.* On top of `G04`: until one has succeeded, each attempt goes through `connectToBroker`, never through `broker.connect` alone, because only then somebody listens. It is repeated after 1, 2, 4, 8, 15 and then every 30 seconds while `autoReconnect` is on and the problem is not final. Reconnect Now begins at once and also after a final problem. The banner says "Not connected" with the reason, one sentence for each `GatewayProblem` in both languages, without a time and without an attempt that nobody makes (today it says 1:52 PM, `PhraseBook.swift:198`). `localNetwork` names the place in System Settings; `clientNumberInUse` names the number; `notPaper` says that Keel works with paper accounts only for now and has closed the connection.
  7. *Orders that cannot be shown.* With `showsOrders` false, Orders and Filled say that IB Gateway does not show orders while its Read-Only API is on, instead of "no orders". The number of messages Keel could not read stands in Settings as today.
  8. The log gets: which market, which cause of reading only, each change of the switch, each attempt with its problem. Never the address.
- **Tests:** through the real window: type an address, see the note, quit, open again, connected; a wrong port, corrected without a restart; each problem in both languages; the switch on, then every button, menu command, key and drag that sends something, each dimmed with its reason; the switch off, and an order goes through its review to the mock; the forced run, in which nothing turns it off, neither the file, Settings nor Reset Keel. A Gateway that appears a minute after Keel. **Joint, on top of `H01` and `H03`:** the whole app over `IBBroker` over the mock gateway: every page, tab, window and popover opened; nothing of the simulated market appears (the test of `A22`); a Gateway that sends no price at all, where no page and no chart shows 0; the messages the mock got in a whole forced session with every button pressed: no order at all; simulated, Gateway, simulated on one folder, then the comparison of files of `H03`.
- **Pictures:** `settings-connection`, `settings-connection-gateway`, `start-not-paper`, `start-number-taken`. Pictures of the simulated market change only in `settings-connection`.
- **Not yours:** `Sources/KeelIB/`, `Sources/KeelWire/`; the files below; `design/` (the coordinator takes the group into the prototype).

### H03 — Two Markets on One Disk, and a Hand for the Real One (`ui`, after `A50`, `A52`, `G04`; beside `H01` and `H02`)
- **Goal:** nothing invented is ever taken for real, nothing the person made is lost on the way from the simulated market to the Gateway and back, and the hidden hand can open a reading-only copy on a real Gateway without giving away its address.
- **Read:** `Sources/KeelStorage/DiskStore.swift`, `Sources/KeelCore/KeelStore+Account.swift`, `KeelStore+AlertWatch.swift`, `Sources/KeelCore/History/TradeHistory.swift`, `LockScreenViewModel` (lines 440 to 505), `docs/dev/hand/`, the reports of `A36`, `A49`, `A50`, `A52` and `G04`.
- **Files:** these, and of `KeelStore.swift` only the disks made in the initializer, the first lines of `loadKept` and `saveAlertRules`; `Sources/KeelStorage/Lock/LockSymbolList.swift`; `docs/dev/hand/`; a block of its own in `accept.sh`.
- **What becomes of every file** (root is `~/Library/Application Support/Keel`):

| File | Simulated market | IB Gateway |
| --- | --- | --- |
| `data/watchlists.json`, `config/settings.json`, `config/layout.json`, `config/lock/` | common | common, unchanged |
| `data/lock-symbols.json` | common | common; stored contract numbers are dropped once, the stocks stay |
| `data/history.sqlite` (imported statements) | common | common, each trade under the account of its statement |
| `data/alerts.json`, `data/alerts-watched.json` | moved once to `simulated/data/`, used there from then on | begins empty |
| `data/notifications.json`, `data/ledger/` left by early versions | moved once to `simulated/data/` | begins empty |
| the file of `G04` with unanswered orders | in `sample-day/` | in the root |
| `caches/` (contracts, price rules, candles, lock candles) | in `sample-day/` | emptied once, then IB's |
| `config/accounts.json` | in `sample-day/` | in the root |
| `sample-day/` | emptied at each simulated start, as today | not touched |
| `config/gateway.json` | common | common; in no export |
| `logs/` | common; each line names its broker | the same |

- **How:**
  1. *The move.* Before anything is loaded, whichever market opens, a root without `simulated/moved.json` is put in order once: each file of the table is moved by renaming, never copied and deleted; `caches/` is emptied (IB or the simulated market gives all of it again); the mark is written last. A start that was interrupted goes on where it stopped. A name that is taken gets a number; nothing is overwritten. When the disk refuses, the Gateway is not connected and a line says why. The first start with a Gateway says in one line that the alerts of the simulated market stay there. A new folder gets only the mark.
  2. *The disk of the market.* One property says where alerts, the time until which they were watched, lock candles and the unanswered orders of `G04` are read and written; no place asks `diskStore` for them any more. `simulated/` is never emptied, not by a start and not by Reset Keel. Tests that open a market without a folder of its own keep one folder.
  3. *The file for another Mac* (`A50`) takes and brings only real alerts, from the root, also while the simulated market is open; the alerts it brings are then there at the next start with a Gateway, and the window of the import says so. `gateway.json`, `accounts.json` and `simulated/` are not in it. The stamps of `A50` and the time of an import come from the clock of the Mac in both markets: the simulated day is Dec 4, and a change made in it would lose against every real one.
  4. *Contract numbers* made up by the simulated market are no longer written into `lock-symbols.json`.
  5. *The history of another account.* With a Gateway, an account that it does not name is only looked at: the History tab shows its statements and names it, everything else stays with the connected account, and `broker.showAccount` is not called. Today that ends the connection, quotes and the watch over alerts (`KeelStore+Account.swift:211`, `IBBroker.swift:218`). The simulated market keeps its two accounts as they are.
  6. *`open.sh NAME gateway`:* only names that begin with `real-`, not together with `new`, `long` or `trouble`; a home that a simulated copy has used is refused. It takes `gateway.json` from the Keel folder of the person at this Mac, the only file it reads there, and writes it into the home of the copy with client number 42 and reading only. It passes `KEEL_READ_ONLY=1`. It never prints the address, never takes it as an argument, and stops when there is none. `H02` has the form of the file; until it is in, a test file stands for it.
  7. *What the hand says and shows.* In a real copy it replaces the host by `(gateway)` and every account number by `(account)` in all it prints, also in the errors that `do.sh` adds. It takes no picture while one of these words can be read in a window. `quit.sh NAME forget` deletes the home, pictures and output of the copy. The commands that press Confirm, Cancel Order, Cancel All or Exercise are refused in a real copy by the title of the button; that is a third line of defence, not the lock.
  8. *`accept.sh`* looks in all files of the repository for account numbers other than the invented ones that a short list names, and for addresses of private networks; no import of `KeelIB`, `KeelWire`, `KeelMock` or `Network` in `KeelCore`, `KeelUI` and `KeelApp`.
- **Tests:** a folder like that of today, with lists, alerts on prices and on a position, settings, a layout, a PIN, two imported statements and old caches: simulated, Gateway, simulated, Gateway, with changes in each; then every common file is as the person left it, byte for byte where nobody touched it, each market has its own alerts, and no simulated alert was measured by the other. The move interrupted after each file; a full disk; a second start; Reset Keel between the markets. The lock with the Gateway away shows no invented candle. An alert file of the simulated clock leads to no search for missed alerts. Export and import in both markets. History of an unnamed account while the connection holds. The hand: a home with a made-up host and number, then a search for both in everything it printed.
- **Pictures:** `history-other-account`, `import-alerts-simulated`.
- **Not yours:** `AppDelegate`, the connection, Settings; how trades are joined.

### After the Hookup: `A58` to `A61`
What the owner asked for on 2026-12-23 (`docs/DECISIONS.md`). All four stand in the prototype `Q-Peek`. They can be built side by side: `A58` owns `KeelDomain/Portfolio/TrueCost.swift`, `A59` owns `KeelDomain/Portfolio/TradeSums.swift` and the page, `A60` the toolbar, the search field, the side bar's rows and the lock screen, `A61` owns `KeelDomain/Cards/` and its window. The second of `A58` and `A59` brings the tile with the diluted cost, the second of `A59` and `A61` the button on History.

### A58 — The Diluted Cost of a Stock (`ui`, after `A42`, `A48`, `A49`, `G05`, `H02`)
- **Goal:** beside IBKR's average cost stands what a stock really cost over every trade that Keel knows of it, with the way it came about; when the trades do not add up to the shares held, a dash and the reason, never a wrong number.
- **Read:** `design/r13/DILUTED-COST.md` (formula, cases, words in both languages), `design/mockup-src/app/parts/portfolio.js` (`costRounds`, `costOf`, `costs`, the column `tc`, `HIST`), `design/mockup-src/inc/r13/kinds/position.js` (`tc`), `design/mockup-src/Q-Peek.src.html` (`fitPos`), `docs/dev/STATEMENT-CSV.md`, the reports of `A42`, `A48` and `A49`.
- **How:**
  1. *The calculation first,* in `KeelDomain/Portfolio/TrueCost.swift`, with its tests before anything is drawn: trades in the order of their time and the shares held go in, rounds and either the number or the reason come out. Quantities, prices and money are `Decimal`; the sum of the quantities is compared with the position exactly; only what is shown is rounded. It knows no text and no store.
  2. *What goes in:* the imported trades of the account that is shown and today's fills, of the stock itself, matched by the contract number where the statement has one, else by symbol. A fill that a statement has too counts once. A fill whose commission is not there yet counts without it and again when it comes. Nothing is asked of IBKR.
  3. *When:* anew after an import, its removal or undo, a fill, a correction of a fill, a change of the shares held or of the account; not with each price. The position and its fill can come one after the other: until both are there the last number stays for up to two seconds, then the dash. A history of 10,000 trades does not hold up the window.
  4. *The preview of a stock position:* "Held 600 @ 176.20 · Diluted cost 145.46" in the head on every tab; the share of net liquidation leaves this line. A click opens Details, where the group with the rounds follows Position. At most ten lines, as in the prototype.
  5. *Positions:* the column after Avg cost, on by default, in Columns…, sorted by its number with the dashes last in both directions; the reason is the help of the cell. With the default columns it goes first when there is no room (window of 960 x 600, open preview, large text). Columns that a person has chosen before stay as they are, and Columns… offers the new one.
  6. *Prices* have the one format of `G05`, quantities that of `A48`. VoiceOver reads the number with its name, a dash with its reason, and each round as one sentence.
  7. *The invented trades* of the simulated account become those of the prototype (`HIST`, 100 with both statements, 95 at the start); sums, tests and pictures of History follow.
- **Tests:** every case and every example of `DILUTED-COST.md`, long and short; more than five closed rounds; the round that a trade closes and turns; a fraction such as 10.0371; a split while held; two statements that overlap; days that are missing; two accounts with the same stock; a replay of today before and after a fill; the rule Diluted cost = Avg cost − realized ÷ shares on the sample account within a cent; both languages; through the real window: click on the number, back with a tab, the arrow keys to a stock with a dash, the column off, on and sorted.
- **Pictures:** `portfolio-true-cost`, `portfolio-true-cost-narrow`, `peek-position-true-cost`, `peek-position-true-cost-missing` (light and dark, both languages) are new; the pictures of Positions, of History and of the preview of a position change.
- **Not yours:** options and dividends in the number; the parser of the statements; the lines of the chart and the gallery; `design/`.

### A59 — History Is a Page of Its Own (`ui`, after `A42`, `A49`, `G04`, `H02`)
- **Goal:** one place that shows every stock ever traded, what it earned and what it cost in commissions, with a summary and every single trade. It stands in the side bar after Charts and is no tab of Portfolio any more.
- **Read:** `design/mockup-src/Q-Peek.src.html` (the page `page-history`, the object `HS`, the styles with the prefix `hs-`), `design/mockup-src/app/parts/portfolio.js` (`history`, `hist`), `docs/DECISIONS.md` (2026-12-23), `docs/dev/STATEMENT-CSV.md`, the reports of `A42`, `A49` and `G05`.
- **How:**
  1. *The page:* `history` joins `portfolio`, `trade`, `charts` in the side bar, in View (Command-4) and in the pages that are remembered. Portfolio has the tabs Positions, Orders, Filled, Cancelled. A window that was left with the tab History opens the page History. The gallery of the old tab goes with it; List and Gallery are dimmed on this page, with the reason.
  2. *The sums first,* in `KeelDomain/Portfolio/TradeSums.swift`, with their tests: trades and a period go in; for each stock the number of trades, commissions and realized result come out, and the same for all. An option counts for its stock. The result is IBKR's realized one, commissions already taken off; an entry has none. Money is `Decimal`, rounded only where it is shown. It knows no text and no store.
  3. *What counts:* the imported trades of the account that is shown and today's fills. A trade that is in both counts once.
  4. *The bar:* a field that filters by symbol; one pop-up menu with the period (All Time, Today, This Month, Last 3 Months, then each year that has trades with its result, then Choose Dates…, which shows two date fields); the days marked in the curve as a chip with a cross; what the statements cover (opens the list of the statements); Make Card… (step `A61`; not there before it); Import Statement….
  5. *Left:* All, then every stock of the period, with Symbol, Trades, Commission and Realized; the heads sort, Realized with the highest first at the start. A click shows one stock on the right, a double click opens it on Trade. A stock that Keel cannot ask IBKR about stays in the list and says so, as in `A42`.
  6. *Right:* five tiles (Realized P&L, Commission, Bought and sold, Trades, and Still held, which becomes "Diluted cost of 600" for a stock that is held, once `A58` is in); the curve of what had been earned in all, a step for each trade that closed something, a dot in the colour of its result; under it every trade with Date, Symbol, Side, Qty, Price, Amount, Commission, Realized. The heads sort. Expired, assigned and exercised trades have the word instead of a price.
  7. *The curve:* the pointer shows the day and the sum; dragging marks days, and tiles, stocks and trades follow; a click takes the mark away. With the keyboard: Left and Right move the pointer by a day with trades, Shift extends the mark, Esc takes it away.
  8. *A trade* is selected like a row anywhere: Space or the eye opens its preview, the arrow keys move on, the right-click menu is the one of `A42` with Replay This Moment.
  9. *Narrow:* beside the docked preview the stocks and the column Amount give way first. At 960 x 600 and with large text nothing is cut in the figure columns.
  10. *Empty:* no statement and no fill: one sentence and Import Statement…. A period without trades: "No trades here in this period." While an earlier day is replayed the page stays, today's fills are those of that moment, and Still held is a dash with the reason.
- **There is no calendar** (the owner took that wish back), no typed period, no tabs for the years, no second search field.
- **Tests:** the sums against a list added up by hand: long, short, options, a year change in New York time, fractions of a share, a trade in the statement and in today's fills; 10,000 trades and 400 stocks without holding up the window; the menu with one year, with five, with none; two accounts; through the real window: page by key, side bar and menu, sort, filter, mark in the curve by mouse and by keyboard, preview, a restart on this page, the old tab in the settings of an earlier version; both languages (the page has the name the tab had in the language file, and so have the columns).
- **Pictures:** `history-page`, `history-page-stock`, `history-page-marked`, `history-page-narrow`, `history-page-empty` (light and dark, English and Chinese) are new; those of the old tab go; the pictures with the side bar and with the tabs of Portfolio change.
- **Not yours:** the parser of the statements, the import window, the diluted cost, the cards, `design/`.

### A60 — The Toolbar, a Search Field for Symbols, and Lock and Unlock in One Place (`ui`, after `A46`, `A54`, `G04`, `H02`)
- **Goal:** the toolbar has three clear places (what I look at on the left, the search in the middle, the bell and the lock on the right), the search finds symbols and companies and nothing else, and the button that unlocks stands exactly where the Lock button was.
- **Read:** `design/mockup-src/Q-Peek.src.html` (the part `tb`, the styles `--tb-well`), `design/mockup-src/app/parts/palette.*`, `design/mockup-src/app/parts/lock.*` and `locklist.*`, `docs/DECISIONS.md` (2026-12-23), the reports of `A34`, `A45` and `A54`.
- **How:**
  1. *Places:* the side bar button and the title with account and hours on the left; the search field in the middle of the window's content, 320 points wide at most, and it gives way before the title does; the bell and the lock at the right edge, in this order. Back to Today stands left of the bell while a day is replayed. Hide Toolbar, full screen, a narrow window and large text keep working.
  2. *Flat controls:* the field and the groups have the flat ground of the prototype in light and in dark, without glass over glass. Look at both, above all at light: the owner refused the earlier field on white.
  3. *One field:* it opens where it stands and its results hang under it, as wide as the field. There is never a second search field above or below it. Command-K and Command-F, where a page has no field of its own, put the keyboard into it; Esc closes and gives the keyboard back.
  4. *What it finds:* symbols and companies, in the ranking of `G08`, with the rules for Return of `A54`; while it is empty the five symbols looked at last. Placeholder "Search symbol or company". Return, or a click, opens the symbol on Trade.
  5. *What leaves it:* typed orders ("buy 10 mu 110"), commands, pages and times. `OrderCommandParser`, its texts, tests and pictures go when nothing else uses them. Every command that was only there gets a place in the menu bar if it has none; write the list into the report. Going to a time stays where the replay has it.
  6. *The side bar* has no row Notifications any more. The bell opens the list, and "Open Notifications" ("See All" since `A209`) at its foot opens the page; the page keeps its command in View, without a number. The numbers are Portfolio 1, Trade 2, Charts 3, History 4 (`A59`).
  7. *The lock screen:* the unlock button stands exactly on the place and in the size of the Lock button, in every width of the window, in full screen, with the toolbar hidden, and with both writing sizes: click, leave the pointer, click again. The pop-up with the stock is in the middle of the top row. A second click that belongs to the first one (a double click on Lock) does not unlock: the button takes clicks after 0.6 seconds.
- **Tests:** the places by their frames: the two buttons are the same rectangle at three widths and in full screen; the field in the middle, and what gives way first; the search with "buy 10 mu 110" finds nothing and opens no order; every old command by its menu item; a double click on Lock leaves Keel locked; Command-K from every page, with a sheet open, while an earlier day is replayed, while Keel is locked; VoiceOver names; both languages.
- **Pictures:** every picture of the main window changes (say so, look at ten of them in light and ten in dark); new `toolbar-search`, `toolbar-search-empty`, `lock-unlock-place`.
- **Not yours:** the ranking, the page History, the look of the lock screen's chart, `design/`.

### A61 — Result Cards (`ui`, after `A42`, `A49`, `H02`; Make Card… on History comes with `A59`)
- **Goal:** a finished trade, a stock, a day or a year becomes a card that is good to look at and good to send: the person picks one of 30 styles, sees it move like a real card, and copies or saves a still picture of it.
- **Read:** `design/r13/cards/CASES.md` (every case and what the card says), the folder `CARDS` of the brief (`cards.js`, `fit.js`, `window.html`, `window.css`, `make.py`, `calm.py`, `boards/`), `docs/DECISIONS.md` (2026-12-23), the reports of `A42` and `A48`.
- **How:**
  1. *The facts first,* in `KeelDomain/Cards/`, with their tests: a trade that closed something, a position, a stock, today, a month, a year, all, marked days go in; title, kind (long, short, call, put, bought or sold), percentage, amount, the three lines, first and last day come out, or the reason why there is no card. `closed`, `sums` and `card` in `cards.js` are the model: the average cost comes out of IBKR's realized result; the round begins on the day the shares go from none to some; exercised and assigned options have no card. `Decimal`, no text, no store.
  2. *A percentage is never invented.* For a trade and a stock it is the result by what was paid (or received, for a short sale). For a year and for all time it is IBKR's own rate of return from the statement; where the statement does not have it, the amount is the large number. `STATEMENT-CSV.md` gets the place of that number, with an invented example.
  3. *The drawing* is the one that the owner approved: the pages of the design, in one `WKWebView` that exists only while the window Make Card is open. `docs/dev/cards/build.py` makes one file per style out of `CARDS` and puts them into `Sources/KeelApp/Resources/Cards/`; it is run by hand, not by the build. The words are taken out into the language files (English in the code, Chinese only in `zh-Hans.lproj`). The view loads nothing from outside: no address but the bundle's, no script but these, a content security policy that says so, and a test that proves it.
     Checked on 2026-12-23 on macOS 27.3: a gain in Chinese and a loss in English of all 30 styles look the same in WebKit as in the prototype. On a busy Mac a style can need more than a third of a second for its first drawing, so the picture waits until the page says that it is drawn.
  4. *The window:* as in the prototype: the card on the left, at the right Card about (a pop-up with what fits the place it was opened from), the styles as small pictures in two groups (Quiet, With Wick), Amount and Shares or Contracts as switches, Copy and Save. Arrow keys move through the styles, Return saves, Esc closes. The style, and what is shown, are remembered.
  5. *What is switched off is nowhere on the card,* also not on an axis, in a small number or in what VoiceOver reads. A card without a percentage keeps its amount, and the switch says why.
  6. *Private:* never an account number or a name. A paper account says PAPER, also in the picture.
  7. *Under the pointer* the card tilts, light runs over it, and its edge shows, as thick as a sheet of paper; from the front no edge is seen. With Reduce Motion it stands still.
  8. *Copy* and *Save* give the same PNG bytes: still, seen from the front, in full colour, 960 x 1360 pixels, a plain square-cornered rectangle without an alpha channel and with no ground around it (`A197`). *Copy* puts it on the pasteboard, and *Save* asks where it goes with the card's file name filled in (`A120`).
  9. *Candles:* four styles (Chart, White, Glass, Ink) draw the days of the trade. They use finished daily candles that Keel has or gets from IBKR within the budget; while they are on their way the style shows its frame. Where there are none (an expired option), the style is dimmed with the reason. A period draws the sum of its results. Sand and Linen follow the candles where they are there, else a straight line from the first price to the last, and are never dimmed.
  10. *Where it opens:* File, Make Card… (Shift-Command-K); a button on History; the right-click menu of a position and of a trade in Filled, as its last item (a trade that closed nothing shows it dimmed: "This trade closed nothing, so it has no result yet."); a small button beside Day P&L. The rows of History have no such item, because the button stands on that page.
  11. *The language* follows the app; there is no choice of it here, and the words on the card cannot be changed.
- **Tests:** every line of `CASES.md`; a percentage of four digits, an amount of eight, BRK B, a fraction of a share, a trade of today that is not in a statement yet; one style after another in both languages with gain and loss: no text is cut (measure it in the page), nothing that was switched off is in the text of the page; the picture has the size and no transparent pixel; a name that exists; no network (a page that asks for an address outside fails the test); the memory is given back after the window was closed.
- **Pictures:** `card-window` (light and dark, both languages) and one sheet with all 30 styles for each language.
- **Not yours:** new styles, new words, the moving picture as an export (the owner does not want it), `design/`.

### A22 — The Boundary Is Shut (`ui`, after `A17` to `A21`)
- **Goal:** The compiler and the tests keep the invented market below the broker.
- **Points:**
  1. `KeelCore` no longer depends on `KeelSimulate` in `Package.swift`; what tests need stands in the tests. In `KeelApp` only `AppDelegate`, `SnapshotHarness` and the files `*Snapshots.swift` name it; `AppDelegate` chooses the broker at one place. `docs/dev/sample-exceptions.tsv` is empty.
  2. No default value names the sample day: `now: Date = TestClock.canonicalNow` and `referenceDate: TradeDate = .canonicalMockToday` disappear from `KeelDomain`; the compiler shows each caller, and it passes the store's clock. `Date()` is not asked for outside `KeelClock`.
  3. A test starts the whole workspace without a window on `OtherMarketBroker`, opens every page, tab, popover, sheet and window, and collects every text: nothing of the sample appears (its symbols, its account number, its names, its dates). The same with the silent broker: no number appears that nobody sent.
  4. A test lets that market move one step and finds a change on every surface that shows prices: list, strip, positions, account, chart, small charts, book, trades, chain, order window, preview panel.
  5. After every surface was opened and closed, the broker has no subscription left but those of the page on screen, the positions, the orders and the alerts, and `Settings › Data Budget` shows that number.
- **Snapshots:** no new names; all pictures stay as they are.
- **Also (found on 2026-12-22, when `A16` met `T27`):** outside the sample day, a damaged `caches/contracts.json` is ignored at the start and never replaced, so what the broker says about a symbol is not kept again until Reset Keel. The next write replaces it; a test begins with a damaged file.
- **Also (from the reports of `A17` to `A21`):** `AppDelegate` passes the number of the account that the broker reports to the store (`accountId:`): today the ledger of the opened app is that of `DU0000000`. The menu `Simulate` exists only with the simulated broker. A replay asks one-minute and daily bars of every contract in the lists, in sight or not. The IB client holds such questions back (`PacingScheduler`, 60 in ten minutes), so a list of fifty symbols would fill in for minutes: a replay asks for what the chart, the strip and the positions show and for the rows in sight, and for others when they come into sight.

### A23 — One Reading Direction (`ui`, the last of all)
- **Goal:** Both languages are read from left to right (Rule 16), so nothing mirrors the interface any more. About 370 places in 90 files still ask for the direction.
- **Take out:** the type `LayoutDirection`, `SupportedLanguage.layoutDirection`, `Localizer.layoutDirection`, `KeelTheme.layoutDirection` and `appKitLayoutDirection`; every `isRTL`, `isMirrored` and `isRightToLeft` with the branch that belongs to it; every assignment of `userInterfaceLayoutDirection` that comes from them; the parameters, comments and tests that only serve them. What stays is the left-to-right branch, unchanged. A `let align = isRTL ? .right : .left` becomes `.left` where it is used.
- **Not yours:** anything else in these files. Keep every change in its place, do not move, rename or reformat code.
- **Test:** the pictures prove it. Before the first change render all of them into one folder (`zsh scripts/snapshot.sh <folder in .build>`), at the end into another: every file is identical, byte for byte or, where the PNG differs, pixel for pixel. Say so in the report with the number of pictures compared. `accept.sh` checks from this report on that no such word is left, and that no test is wrapped in `withKnownIssue` any more: take away what is left of those, or say why one still fails.
- **Snapshots:** no new names.

### A10 — The Two Languages, Accessibility Modes, and Mockup Consistency Pass (`ui`)
- **Changed on 2026-12-22, about 09:45, while this milestone was being built: the owner wants English and Simplified Chinese only.** The other five languages and the mirrored layout are gone from this milestone. If the working tree holds an unfinished session of it: keep what it did for English, Chinese, VoiceOver, the display modes and the wording; take out what it wrote for the five languages and for right to left (`RTLMirroringSupport.swift`, `WorkspaceShellFrames` for a mirrored window, assignments of `userInterfaceLayoutDirection`, arrow keys that turn around). Mirrored branches that were in `main` before stay as they are: `A23` takes them out.
- **Not yours:** the faults listed under `A14` (above, and in `ANSWERS.md`). Another session repairs them at the same time; leave those places as they are, or change only their words.
- **Goal:** Every text of every AppKit surface comes from the two catalogs (`en`, `zh-Hans`, Rule 16) and the Chinese reads as a Chinese trader would say it; full VoiceOver accessibility roles/labels/values and visual accessibility modes (`Reduce Transparency`, `Increase Contrast`, `Show Borders`, `Reduce Motion`, `ud-swap`); and a whole-app spacing, typography, wording, and Light/Dark consistency pass against `design/mockup-src/`.
- **Read:** `docs/dev/RULES.md` (Rules 15, 16), `design/docs/{LIQUID-GLASS-RULES,MACOS27-MEASURED,FEATURE-SPEC}.md` (§8, §9.5–9.6), `design/r13/{FORMAT,TOOLBAR-FIX,PANEL,TICKET,ALERTS2,LOCK-SYMBOLS}.md`, `design/mockup-src/Q-Peek.src.html`.
- **Create:** `Sources/KeelApp/Support/AppearanceAndAccessibilityApplier.swift`, complete `Sources/KeelCore/Resources/*.lproj/Localizable.strings`, `Tests/KeelCoreTests/StringCoverageAuditTests.swift`, its cases in its area's `…Snapshots.swift`, its lines in `docs/dev/snapshots.tsv`.
- **Speed:** a label or role is set when its control is made or its text changes. Nothing walks through the whole view tree at every change of the store (`A15` works against exactly that).
- **Test:** Zero hardcoded untranslated UI labels in both `.lproj` catalogs (Rule 16), no Chinese text that is cut off or runs over its neighbor, non-empty VoiceOver labels on every interactive control (`LIQUID-GLASS-RULES.md`), and exact `MACOS27-MEASURED.md` / `FORMAT.md` geometry & wording parity (no critical info pinned solely to window bottom edge, `FEATURE-SPEC` §9.6).
- **Snapshots:** `i18n-zh-hans-trade`, `i18n-zh-hans-portfolio`, `a11y-high-contrast-reduced`, `consistency-light-dark-audit`.

### A11 — Final App Packaging, Layered Icon Pipeline, and Bundle Smoke Verification (`ui`)
- **Goal:** Finalize `scripts/make-app.sh` and bundle metadata so `build/Keel.app` is a self-contained, ad-hoc signed macOS 27 application bundle containing the SwiftPM binary, `Info.plist` (version, bundle ID, high-DPI, both `CFBundleLocalizations`, dark/light icon entries), compiled icon assets from `design/icon/`, and bundled `.lproj` resources, verified end-to-end alongside the full cumulative snapshot suite.
- **Read:** `docs/dev/RULES.md` (Rules 13–16), `design/icon/`, `design/docs/LIQUID-GLASS-RULES.md`.
- **Create:** `Sources/KeelApp/Resources/Info.plist`, `scripts/build-icons.py` (invoked by `scripts/make-app.sh` to assemble `.icns` / layered icon resources from `design/icon/`), `Tests/KeelCoreTests/BundlePackagingCheckTests.swift`, update `docs/dev/snapshots.tsv` (`A11\t-`).
- **Test:** `zsh scripts/make-app.sh` builds `build/Keel.app`, `codesign --verify --deep --strict build/Keel.app` passes, both `.lproj` bundles and icon resources exist inside `Contents/Resources/`, and `Keel.app/Contents/MacOS/KeelApp --snapshot <tmp>` renders every `A01`–`A10` screen cleanly with exit code `0` (Rules 14–16).
- **Snapshots:** `-` (verifies the complete `A01`–`A10` snapshot suite via `build/Keel.app` / `scripts/snapshot.sh`).

### T09 — IB Client Layer 1: `IBTransport`, `v100+` Framing, Classic and Protobuf Wire Codecs (`logic`)
- **Goal:** Build `KeelWire` core framing (`"API\0"`, 4-byte BE frame length, handshake banner reply, 4-byte binary `rawMsgId` with `+ 200` Protobuf offset), `MockTransport` in-memory byte-pipe pair in `KeelMock`, `ClassicFieldCodec`, zero-dependency `ProtoReader`/`ProtoWriter` (omitting unset fields), and `IBServerVersion` (`176..228`) with zero socket/network imports (Rule 13).
- **Read:** `docs/dev/RULES.md` (Rules 3, 12, 13), `design/docs/IB-INTERFACES.md` (§1, §8), read-only `reference/` wire framing constants (if present).
- **Create:** `Package.swift` (add `KeelWire`, `KeelMock`, `KeelWireTests`), `Sources/KeelWire/{IBTransport,IBFrameCodec,ProtoCodec,ClassicFieldCodec,IBServerVersion}.swift`, `Sources/KeelMock/MockTransport.swift`, `Tests/KeelWireTests/WireCodecTests.swift`.
- **Test:** Fragmented/coalesced stream reassembly over `MockTransport`, varint/zigzag/fixed64/double/string/sub-message Protobuf round-trips, zero bytes emitted for `nil` fields, classic NUL & sentinel decoding, and `accept.sh` zero-network check (`IB-INTERFACES.md` §1, §8; Rules 3, 13).

### T10 — IB Client Layer 2: Typed Classic and Protobuf Request and Event Message Schemas (`logic`)
- **Goal:** Encode and decode all bidirectional US stock/ETF/option/index IB messages in `KeelWire` (Protobuf for `sv >= 213`, plus handshake/classic fallback codecs), confirming numeric message IDs, `MIN_SERVER_VER_*` gates, and `.proto` field tags against read-only `reference/` (Rule 3), with zero `Network` or socket code (Rule 13).
- **Read:** `docs/dev/RULES.md` (Rules 1–3, 12, 13), `design/docs/IB-INTERFACES.md` (§2–8), `design/r13/ORDER-TYPES.md`, read-only `reference/` `.proto` and message-ID definitions.
- **Create:** `Sources/KeelWire/Messages/{SessionMessages,ContractMessages,MarketDataMessages,HistoryScannerNewsMessages,OrderMessages,AccountPositionMessages,IBMessageCodec}.swift`, `Tests/KeelWireTests/MessageSchemaTests.swift`.
- **Test:** Golden byte-level round-trips for every `IBRequest` and `IBEvent` (handshake/`StartApi`, `ConfigRequest`/`UpdateConfig`, all 18+10 order types, `BAG` legs, conditions, `OrderState` OutsideRTH margins, `TickSize` decimal strings, `-1`/`-2` uncomputed greeks, `sv 228` `includeEarly` gate; `IB-INTERFACES.md` §2–8, Rules 3, 13).

### T11 — IB Client Layer 3: `IBClient` Session Actor, Pacing, Line Budget, and Recovery (`logic`)
- **Goal:** Implement `IBClient` actor in `KeelIB`: handshake (`NextValidId` gate + 2 s `ManagedAccounts` fallback, `reqIds` starting at `1_000_000_000`), 30 s `reqCurrentTime` heartbeat, `PacingScheduler` (45 msg/s with error-`100` halving, `< 60`/10m history queue with `BID_ASK` 2× & 15 s/2 s rules, 1 s symbol-search spacing), `MarketDataBudget` (95/100 ref-counted lines, shedding alert lines first on `101`, 3 depth, 3 tick-by-tick, 10 scanners), error classifier (`321`, `354/10167`, `10197`, `1100/1101/1102/2110`, `10378`, `360`, farm codes), and reconnect subscription replay.
- **Read:** `docs/dev/RULES.md` (Rules 3, 4, 12, 13), `design/docs/IB-INTERFACES.md` (§1, §6–8), `design/docs/FEATURE-SPEC.md` (§1, §9.6).
- **Create:** `Package.swift` (add `KeelIB`, `KeelIBTests`), `Sources/KeelIB/{IBClient,PacingScheduler,MarketDataBudget,IBErrorClassifier}.swift`, `Tests/KeelIBTests/IBClientSessionTests.swift`.
- **Test:** Out-of-order `ManagedAccounts` after `NextValidId`, hung-transport timeout after 2 missed heartbeats on `TestClock`, 61st history request queued without error `162`, error `100` rate halving, 96th quote line shedding alert-only stream first, and full restore on `1101` vs kept subscriptions on `1102` (`IB-INTERFACES.md` §6–8, Rules 4, 13).

### T12 — Wire-Level `MockGateway` Actor for Testing `KeelIB` (`logic`)
- **Goal:** Build `MockGateway` actor in `KeelMock` speaking real `KeelWire` frames over `MockTransport` pipes solely to test `KeelIB`: serves account `DU0000000`, US stock/ETF/option/index contracts, quotes, depth, prints, 5-session bars, option chains, news, scanners, order previews/fills/cancellations, `10378` `Early + Day` refusal, `360` combo what-if error, `321` Read-Only mode, delayed quotes, and scripted outages (`1100` → `1101`/`1102`).
- **Read:** `docs/dev/RULES.md` (Rules 4, 11–13), `design/docs/IB-INTERFACES.md`, `design/kit/v11/DATA-KIT.md`.
- **Create:** `Sources/KeelMock/{MockGateway,WireScenarioBuilder,WireOrderBookEngine}.swift`, `Tests/KeelIBTests/MockGatewaySessionTests.swift`.
- **Test:** `IBClient` ↔ `MockTransport` ↔ `MockGateway` full-day wire session: Protobuf handshake at `sv 221` & `sv 228`, quote/depth/tape/bar/chain/scanner/news streams, order placement/partial fill/bracket OCA/cancel, `10378` & `321` error frames, and `1100`→`1101` recovery (`IB-INTERFACES.md` §2–8, Rules 4, 11–13).

### T20 — `IBBroker` Adapter Conforming to `KeelBroker` End-to-End Over `MockGateway` (`logic`)
- **Goal:** Implement `public actor IBBroker: KeelBroker` in `KeelIB` translating every `KeelBroker` stream and command to `IBClient` without `KeelCore` or `KeelApp` ever importing `KeelWire` or `KeelIB` (Rule 12), normalizing IB quirks (`$LEDGER-` currency tags, `Cushion` fraction vs percent, tick `21` volume units, `360` combo preview fallback to `.keelEstimate`, `10378` mapping, `reqPnL` + 3-min `AccountSummary` merge, outage catch-up counts), and passing a shared `KeelBroker` conformance suite against `MockGateway`. The functions that `T26` added to the protocol belong to it (`SCHEDULE`, `OPTION_IMPLIED_VOLATILITY`, `HISTORICAL_VOLATILITY`, the role of a reader of quotes).
- **Repair first** (found while `T12` was built, see its report):
  1. After 1101 `IBClient` asks for everything again inside the loop that reads. With more than about 45 lines it reads nothing until the pacing lets the last question go. Asking again gets a task of its own; what arrives meanwhile is read at once.
  2. An order condition of a type the client does not know is read as a price condition. It stays unknown, and the order says that it waits for a condition Keel does not show.
  3. `settlementMethod` of an option (delivery or cash) is read and kept with the contract.
  4. Code 420 belongs to a category. `TestClock.waitForSleepers` ends when its task is cancelled.
- **Read:** `docs/dev/{RULES,ANSWERS,GATEWAY-FACTS}.md` (Rules 12, 13), `docs/dev/reports/{T11,T12}.md`, `Tests/KeelIBTests/MockGatewayRig.swift`, `design/docs/IB-INTERFACES.md` (§2–7), `design/docs/FEATURE-SPEC.md` (§1–4, §6, §9.1–9.3), `design/r13/LOCK6-IB.md`.
- **Create:** `Sources/KeelIB/{IBBroker,IBContractMapper,IBOrderMapper,IBAccountAggregator}.swift`, `Tests/KeelIBTests/IBBrokerConformanceTests.swift`.
- **Test:** Shared `KeelBroker` behavior suite run over `IBBroker` ↔ `IBClient` ↔ `MockTransport` ↔ `MockGateway`: connection/outage recovery event counts, 18 account figures + `$LEDGER-`/`Cushion` normalization, positions & greeks, all 18+10 order types + brackets + `BAG` `360` fallback + `10378` preview + `exerciseOption`, quotes/depth/prints/bars/VAP/chains/news/scanners/search/metadata, and budget telemetry (`IB-INTERFACES.md` §7, Rules 12, 13).

---

### A62 - The Account Follows the Login of IB Gateway (`ui`, after `A59`, `A60`)
- **Goal:** Keel shows which account IB Gateway is signed in to, and never offers to change it. Live or paper is read from the account number, not from a choice and not from the port.
- **Read:** `design/r13/ACCOUNT.md` (the design and every text in both languages), `design/mockup-src/app/parts/login.js` and `settings.js` (`connection`), `design/mockup-src/app/core.js` (`ACCTS`, `LOGINS`, `ACT.login`, `ACT.account`), `design/mockup-src/Q-Peek.src.html` (`tb-acct`, `HS.acct`, `hs-acct`, `hs-away`), the reports of `A49`, `G04`, `H01`, `H02`, `A59` and `A60`.
- **How:**
  1. *What the login is:* `KeelCore/KeelStore+Account.swift` keeps one thing, the accounts that the broker reported in this session (`managedAccounts`) and which of them is shown. `AccountDesk.offered`, `picked` and `goesToHistory`, `accountChoices`, `placeText`, `chooseAccount`, `goToPicked` go. The kind comes from `AccountNumber` alone; no code asks the port. The account shown is one of the login; the last one used, if it is among them, else the first. `config/accounts.json` stays: its first entry is the account a start without a connection shows, frozen. An account from it is never offered as a choice, only the ones the login names. As long as no account was ever named (a first start that finds no Gateway, or only a live one), the toolbar shows neither number nor tag, only the hours.
  2. *Toolbar* (`ToolbarController.swift`, `Shell/AccountPopover.swift`): the popover, its rows and the question go; the file becomes `Shell/AccountTitle.swift`. One account: a plain label, number then tag, no arrow, no press, one sentence as help. Several: a button with an arrow that opens an `NSMenu` with exactly these numbers, the shown one checked; it opens with Space, Return and the down arrow (while this button has the keyboard, Space opens the menu and not the preview), and the keyboard stays on the button afterwards. VoiceOver says "Account: PAPER DU...4821".
  3. *Several accounts:* an account taken in this menu changes everything on the page, as `leaveAccount` does today, and every order, preview and cancel carries the number of the account shown (`accountId`). The menu holds no account that the login does not name.
  4. *The login changes while Keel runs* (`follow`, `settleAccount`, `TradingWorkspace.leaveAccount()`): order windows and an open review close, nothing is sent, also not a review whose preview is still awaited. What was typed is kept in memory by account number and is offered again as a draft when that account is back; it is not written to disk and never opens for another account. An order that was already sent and waits for an answer is no draft: it stays the open question of `G04`, with its account. The bar is `account.changed.title`, with the sentence about the kept order only if there is one. Settings stays open.
  5. *Demo:* the simulated market shows one account, tag DEMO, without a number, in every place that shows the tag (toolbar, order window, review, cards, notifications). The choice on disk keeps its raw value `simulated`. The invented live account of `SimulatedBroker` and the command "IB Gateway Signs In to the Other Account" leave the app; the simulator and `KeelMock` keep `signIn(to:)` as a control for tests. The data of the demo account stays apart from every real number, as before.
  6. *Settings, Connection* (`Workspace/SettingsViewModel.swift`, `connectionSections`, `marketRows`): Keel works with IB Gateway or Demo; with IB Gateway the fields Host, Port and Client ID, then the line "Signed in to" with tag and masked number (several: separated by commas), or since when there is no connection, why, and Reconnect Now. The group `connection` at the end of the page (state and Reconnect Now) goes, because this line says the same. The port is accepted as typed. What differs from the running choice shows "Takes effect when Keel opens again." with Quit Keel in the place of the line and as high as the line, so that nothing moves while one types; none of these four settings leaves the note with Undo. With Demo the sentence of `account.help.demo` stands in a row of its own below the choice (the choice itself keeps its place), and the groups read from IB Gateway are not shown. View only in Keel, the check of the three fields and the app's own help of Client ID stay.
  7. *A live login while only paper is allowed* stays refused as `H01` built it, with `gateway.problem.notPaper` in the bar and in Settings. Nothing in this step widens it: no account whose number does not begin with D is read or traded.
  8. *History* (`Portfolio/HistoryPart.swift`, `History/TradeHistory.swift`): `look(at:)` stays, but as the choice of this page. A pop-up menu beside the period, only when more than one account has trades (today's fills of the login count), the login's account first. After an import the page shows the account of the statement, with the period All Time. In a narrow page (the preview is open, two date fields) the buttons of the bar go to a second line; nothing is cut off. If it is not the login's: one line under the bar (which never names a login while there is no connection), no fills of today, Still held is a dash with its reason, the preview of a trade has no average cost and no shares held, and the diluted cost of `A58` is not mixed in. A change of the login puts the choice back. If the login's account has no trades and one other has, that one is shown with the line and without a menu.
  9. *The menu bar:* Keel > Account goes (`MenuController.swift`, `CommandRouter.swift`), and so do all states, tests and pictures of switching. A command stands in one place.
- **Strings that go:** `account.title`, `account.foot`, `account.place.*`, `account.button.help`, `account.row.shown`, `account.ask.*`, `account.changed.order`, `account.changed.text`, `menu.item.account`, `menu.item.simulateGateway`, `history.note.goThere`, `history.note.newOther`, `history.note.newOtherOne`, `history.note.ofAccount`, `markets.history.*` (its sentence is replaced by `history.otherAccount`), `settings.gateway.account` with its row. Check `account.unreachable.*`: the bar with it goes with `goToPicked`, but `OrderReviewViewModel` also uses the title for an order whose account is not reachable; keep what is still used. The rows `connection.*` of Settings go with their group.
- **Strings that come** (English and Chinese in the table of `ACCOUNT.md`): `account.help.paper`, `.live`, `.several.paper`, `.several.live`, `.demo`, `.notConnected`; `account.changed.titleMore`, `account.changed.kept`, `.keptMany`, `.stillHere`; `account.demo.nothingSent`; `settings.gateway.port.help`, `settings.gateway.signedIn`, `settings.gateway.follows`; `history.otherAccount`, `history.otherAccount.demo`, `history.otherAccount.notConnected`; `toolbar.demo` DEMO / \u6f14\u793a. Changed: `settings.market.simulated` Demo / \u6f14\u793a, `settings.market.noAddress` and the `markets.*` texts that say simulated market (the demo market / \u6f14\u793a\u5e02\u573a), and `notifications.otherAccount.text`: "Sign in to IB Gateway with this account to open it." / "\u7528\u8fd9\u4e2a\u8d26\u6237\u767b\u5f55 IB Gateway \u540e\u624d\u80fd\u6253\u5f00\u3002" The tags stay `toolbar.paper` \u6a21\u62df\u76d8 and LIVE \u5b9e\u76d8.
- **Tests** (against the mock and the simulator, never a real Gateway):
  - the kind by number: `DU`, `DF`, `D`, `U`, `F`, lower case, empty; port 4001 with a paper number is PAPER, port 4002 with a live number is refused;
  - no account named yet: no number, no tag, no empty gap; one account: the title is no button, has no menu and takes no focus; its help in the five cases, both languages;
  - a login with three accounts: the menu has three rows, one checked; choosing one changes positions, orders and the account in the order that is sent; a fourth number never appears; the next login with one account has no arrow;
  - the login changes with an order window open, with a review open, and while its preview is awaited: closed, nothing sent, the bar, the typed values back after the return, and not to be seen in the other account; untouched windows leave no sentence;
  - a live statement imported while signed in to paper: History shows the live account with the line and the menu; today's paper fills are not in its sums; Portfolio still shows paper; back to paper by the menu; removing the statement takes the menu away;
  - Demo: tag, no number, no groups of IB Gateway; an old choice file with `simulated` still opens Demo;
  - no text of the app contains "Switch to" an account; no unused key; rewrite `UsingAccountsTests`, `AccountChangeTests`, `UsingTheHistoryTests`, `UsingTheChoiceOfTheMarketTests`, `TwoMarketsTests`, `SettingsAndLockViewModelTests`, `MacCommandsTests`, `PortfolioPageTests`.
- **Pictures** (light and dark, both languages; lines for `docs/dev/snapshots.tsv`, name after a tab): `A62	account-title-paper`, `A62	account-title-live`, `A62	account-title-demo`, `A62	account-menu-several`, `A62	account-login-changed`, `A62	account-login-changed-order-kept`, `A62	order-demo`, `A62	settings-connection-signed-in`, `A62	settings-connection-refused`, `A62	settings-connection-demo`, `A62	history-account-menu`, `A62	history-other-account-line`. Gone: `account-popover`, `account-ask-live`, `account-live-history`, `account-gateway-changed`, `menu-keel-account`, `history-other-account`. Every picture with the toolbar changes: look at ten in light and ten in dark.
- **Not yours:** trading on a live account, the rule that only paper is allowed, the parser of the statements, `design/`.

### A63 — Sounds of Keel's Own (`ui`, after `A27`, `A37`, `H02`)
- **Goal:** Keel has ten sounds of its own, simple and crisp; each begins at the moment of what it tells, and none of macOS's old alert sounds is left. Lock and unlock are the sound of a lock. The rest is one to three plain strokes: fill high once, an order's news a tick, any other notice the middle one softly, price alert middle-high, connection lost high-low, refused order low twice, option about to expire middle twice, thin margin low three times. The owner on 2026-12-23, about the old lock sound: "awful"; about ten families with tunes: "too complicated".
- **Read:** `docs/DECISIONS.md` (2026-12-23, 13:38), `design/sounds/README.md` (the chosen lock and strokes, how they are made, what was measured), `Sources/KeelApp/Support/LiveSystemEffects.swift`, `Sources/KeelCore/SystemEffects.swift` and `SystemEffectsDesk.swift`, where `KeelStore` asks for a cue, the switches in Settings › Notifications and Settings › Privacy and Security.
- **How:**
  1. *The files* stand in the resources of the app, one for each case of `KeelSoundCue` and with its name: `Sounds/<cue>.caf`, 48 kHz, stereo, Apple Lossless. They are found by name in the bundle; another lock or other strokes are chosen by exchanging the files (`docs/dev/sounds.sh <folder>`), without a change of code. `make-app.sh` puts them into the finished app and its check counts them.
  2. *Playing:* the ten sounds are read and decoded once, soon after the start and off the main thread. From the call of `play` to the start of the sound it takes at most 30 ms; nothing is read from the disk then. They play through the output the person hears everything else on, at the volume of the Mac: what the owner heard on the page of sounds is what Keel plays. Nothing holds the audio device while Keel is silent (measure it: `kAudioDevicePropertyDeviceIsRunningSomewhere` with a file of silence), so headphones that change between devices are left in peace.
  3. *Together:* a cue that still sounds is not begun again. Two different cues may overlap, three may not: the more serious ones win, in the order margin, reject, connection, option risk, price alert, fill, order, notice. Lock and unlock always sound, and end nothing. Ten fills within a second are one sound.
  4. *Settings:* whoever switches a sound on hears it once, there and then; so does whoever switches the lock sound on. No further button.
  5. *Without sound:* no device, a device that goes away while it plays, a file that cannot be read: Keel goes on, the log says so once.
  6. `SoundCueSpec` with its names of macOS sounds and its pause between two clicks go; the lock sound is one file with all of its contacts in it.
- **Tests:** never a sound (Rule 15). Every cue has its file, in the build and in the finished app; each file: 48 kHz, stereo, begins within 5 ms, ends in silence, no longer than its group allows, peak and loudness in the limits of `design/sounds/README.md`; no two files are the same. Which cues sound in a burst of ten fills, a rejection in it, a margin warning after it. A switch turned on plays its cue once, turned off none. A search through `Sources` finds no `NSSound(named:`.
- **Pictures:** none.
- **Not yours:** which event asks for which cue, the levels of the notices, `design/`.

### A64 to A71 — The App Looks and Moves Like the Prototype (`ui`, after `A51`, `G06`, `G07`, `G08`, `H02`)
- **Goal:** whoever has the prototype beside the app finds no difference that is not meant. The owner on 2026-12-23, after opening the app: "Much of the app is not in line yet."
- **How:** each part in two halves. First somebody puts every screen, menu, popover and state of the part beside the prototype, in dark and in light, and writes down each difference with its place, both values and its weight. Then somebody else brings the app in line, from the heavy ones to the light ones, and compares again. The values are read from the prototype's styles (`design/mockup-src/`), not from pictures.
- **What wins:** the prototype, for look, measures, words, order and what a click does. The app keeps what the prototype cannot know: real data, more states, larger text, high contrast, narrow windows, VoiceOver, and every decision in `docs/DECISIONS.md` that is younger than the prototype. A difference that stays has its reason in the report.

| Step | Part | Where |
|---|---|---|
| `A64` | the chart: toolbar, popovers, candles, axes, labels, drawings, patterns, replay | `Sources/KeelUI/Chart`, `ChartToolbarView`, `ChartReadoutView` |
| `A65` | the rest of Trade, the list in the side bar, the strip of indexes | `Sources/KeelApp/Trade`, `MarketStripView` |
| `A66` | the order window with every order type, its review, changing and cancelling, the what-if | `Sources/KeelApp/Trading`, three files of `Portfolio` |
| `A67` | options: chain, strategies, exercising | `Sources/KeelApp/Options` |
| `A68` | Charts, notifications, the bell, the window for alerts | `Sources/KeelApp/Charts`, `Alerts` |
| `A69` | Settings, the smaller windows, the menu bar, the lock screen | `Sources/KeelApp/Workspace`, `Problem`, `MenuController` |
| `A70` | what all pages share: colours, type, buttons, tabs, fields, menus, popovers, tables, sheets | `Sources/KeelUI` without `Chart` |
| `A71` | Portfolio and the preview; after `A58`, `A59`, `A60`, `A61` | `Sources/KeelApp/Portfolio`, `Peek` |

- **Tests:** the measures of the shared controls stand in tests (height, radius, padding, size and weight of the text, colours in dark and light), so that they stay as they are; what a click does differently now is clicked in a test.
- **Pictures:** most pictures change. Each is looked at beside the prototype, in dark and in light.
- **Not yours:** the toolbar and the search field (`A60`), History (`A59`), the account (`A62`), the sounds (`A63`), `design/`.

### A72 An Order Is Sent as It Was Said
From the reading review before the first real Gateway (`docs/dev/reviews/READ-1.md`), all findings `OUT` except `OUT-3`, `OUT-8`, `OUT-X4`, and all findings `ORD`.

- **Rule:** what the window and the review say is what goes to IBKR, and what IBKR answers is what Keel says. Where both could be changed, the words follow the order that is sent; a new field on the wire comes only where the finding asks for it.
- **First the heaviest:** `ORD-1`: stops and touch orders on options leave the trigger method to IBKR (double bid and ask); the number 2 goes, also from the simulated broker and the tests that expect it.
- **Decided for the open choices:** `ORD-2`: when IBKR refuses the stop or the target of an entry, Keel says it loudly (kind "a rejected order"), names the entry and what the position is missing, and offers what the notice of a rejected order offers; it never cancels the entry by itself. `ORD-3`: only the words change. `ORD-4`: a refusal of the preview of a change is a warning beside Confirm, other faults still block. `ORD-6`: the words say what to look at, and the next list of open orders is compared. `OUT-10`: the review of Cancel All names what stays.
- **Also here:** Keel knows the parts of a bracket it has just sent as held from the first moment, not only after IBKR's echo; the unclear `OUT-4` is judged against the mock and closed or repaired. Found in `A63`: Lock Keel runs through twice within a millisecond (`adoptLockState` while `lockWorkspace` waits), so a confirmation that was open when Keel was locked can be lost: it runs once, and the confirmation comes back.
- **Tests:** each finding gets one that fails without the repair, over the mock gateway where a message is at stake, with the real window where a word or a button is. The list of all order kinds: the encoded fields of each, stock and option, against a table.

### A73 What Comes From the Gateway Is Shown as What It Is
From `docs/dev/reviews/READ-1.md`: all findings `IN` except `IN-1`, `IN-12`, `IN-X3`, and `OUT-3`, `OUT-8`, `OUT-X4`.

- **Rule:** a price that nothing keeps up to date does not look live, a figure IBKR did not send is a dash and not 0.00, and whatever was refused says so where the person waits for it. What was open before an outage is open once afterwards, not twice and not never.
- **Decided for the open choices:** the two unclear ones (`IN-19`, `IN-20`) are repaired when the careful way costs a few lines, else they become lines in `HOOKUP.md`, "The First Trial". The mock learns each new answer of the Gateway that a test needs, with the words of `GATEWAY-FACTS.md` or `IB-INTERFACES.md`.
- **Tests:** each finding gets one over the mock gateway that fails without the repair. One long one: connect, open quotes, book, tape, chain and charts, lose the line in each of the known ways (1100 and 1102, 1100 and 1101, the socket, 2103), and compare what is subscribed and what is shown before and after.

### A74 Dates of Candles, Alerts That Were Missed, and Files
From `docs/dev/reviews/READ-1.md`: `IN-1`, `IN-12`, `IN-X3` and all findings `DISK`.

- **First the heaviest:** `IN-1`: the date under a candle comes from its time stamp, never from a day counted from the sample day. Nothing outside `KeelSimulate`, `KeelMock` and the tests may count days from the simulated market's day (`ChartFrame`, `PortfolioCalculator`, `BarStatistics`, the alert window): look for every caller of `mockDayOffset` and `canonicalMockToday`.
- **Decided for the open choices:** `DISK-2` and `DISK-3`: an alert that could not be looked up waits and is looked up again when the history answers; until then it says so in the list of alerts, and nothing sounds from a guess. `DISK-4`: the way back to an older app is not supported; Keel writes the version that must not be opened any more into the file that the older app reads first, when that is possible without harm, else the report says why not. `DISK-6` stays as it is when the second reader's doubt holds.
- **Tests:** each finding gets one that fails without the repair. Charts: bars as the gateway sends them on 2026-12-23, on both sides of 8 PM New York time, over the change of the year and of the clock, with the Mac in Pacific time.

### A75 Numbers and Time
From `docs/dev/reviews/READ-1.md`: all findings `NUM` except `NUM-7` (it is `IN-X3`, in `A74`) and `NUM-12` (it is `IN-X4`, in `A73`).

- **Rule:** a figure that Keel works out is worked out in one place, says that it is Keel's own estimate, and gives way to IBKR's figure as soon as that is there. A figure that is not known is a dash, also in a sum: a sum with a part missing says so.
- **Together:** commission and buying power (`NUM-1`, `NUM-2`, `NUM-3`, `NUM-8`) in one place of `KeelDomain/Orders`, used by the order window, the review, the preview of an order and What-If. Days and time to an expiry (`NUM-5`, `NUM-6`, `NUM-X3`) from one function that takes the moment and the close of the day of expiry. The time that is typed (`NUM-4`) from one function for the order window, its sentences and the wire.
- **Decided for the open choices:** the commission range covers both plans of IBKR (fixed and tiered), with the fees of a sale, because the interface does not say which plan the account has. `NUM-X1`: What-If prices the options anew at the moved price and never lets one lose or gain more than it can. `NUM-X2`: on a day without a close the daily chart counts down to the next close, and a chart of minutes counts nothing while nothing trades. `NUM-9`: hours of a contract in another time zone are turned into New York time once, where they arrive.
- **Not here:** what only a real Gateway answers goes into `HOOKUP.md`, "The First Trial": when the results of the day start again and whether fields then come unset, the date of the running weekly and monthly bar, whether hourly bars of regular hours begin at 9:30, when the previous close changes in the evening and at the weekend.
- **Tests:** the numbers of each finding as written there, and for the time: a weekday at 9 PM, Friday 9 PM, Saturday, Christmas Day, the day of expiry before and after the close, both changes of the clock.

### A76 Small Things Left Over (`ui`, after `A58` to `A70`)
What the reports of the steps left open. Open the code for each point first: what has been repaired since is only named in the report. Each repair gets a test that fails without it.

- **What is lost or wrong:**
  1. An order partly filled when the statement was written and filled further afterwards: its later fills are missing from History until the next statement (`A59`). The fills of today count from the moment the statement ends, not from the order.
  2. An order whose answer was lost is forgotten when Keel is quit before it reconnects (`G04`). The open question is kept on disk for its account and market, with what is needed to ask about it again; at the next start it is asked, answered or stays open, and it goes when it is settled. Nothing is ever sent again because of it.
  3. The simulated market's invented live account is written with ones instead of zeros; it becomes `U0007306` everywhere (the shown form stays the same), also in the list of `docs/dev/accept.sh`.
  4. `IBOrderRegistry`: a part of a bracket counts as held from the moment Keel sends it, not only after the echo of IBKR.
- **What costs time:**
  5. The replay bar of a running day computes its whole curve of the day's P&L again with every quote (`ReplayHistorySource.replayDayPnLCurve`): only the last point changes.
  6. A charts window that is covered or minimized asks for its scan once a minute: it stops, and asks once when it is seen again.
  7. Requests for the same tape within fifteen seconds are spaced or answered from what is there (`design/docs/IB-INTERFACES.md`).
- **One command, one place (the owner's rule):**
  8. The menu at the column heads of the option chain repeats the button Columns: the menu goes, dragging and the button stay.
  9. The list popover with the submenu of the scanner open closes with one click beside it.
- **Words and drawing:**
  10. Chinese: the note of a thin order book is Chinese in one piece, without an English rest; the sentence of an alert on an option names the option as the rest of the app does; the tag of a trailing stop on the chart is Chinese.
  11. The table of orders names the kind of an order with the words of the order window (`Sell TRAIL`, `Buy LOO` go), and `TradeChartViewModel` takes the same words from the same place.
  12. The bell keeps the count of today while an earlier day is replayed.
  13. With an empty or wrong price the line under the field and the tag on the chart say so; they do not use the last good price.
  14. The pixel card cuts a long company name some points before the mast.
  15. Captions of the account figures stand at one height in a row.
  16. Code without a caller goes: `KeelMenuView.resume(from:)`, `KeelStore.init(accountId:)`, the texts of `ChartMark.tooltip` in the preview of an alert (show them if the prototype does).
- **Tests that are missing:** a damaged `lock-bars.json`, a damaged `market-rules.json`, Add Alert on an order for an option, an order that a silent gateway never answers (against the mock).
- **Not yours:** `Sources/KeelApp/Portfolio` and `Peek` beyond the points above (`A71`), numbers of Keel's own (`A75`), the account (`A62`), what is sent (`A72`), what comes in (`A73`), files and dates (`A74`).

### A79 — The Second Look: Trade, Charts, Options and Alerts (`ui`, after `A64`, `A65`, `A67`, `A68`)
Sessions with fresh eyes put every screen of the joined app beside the prototype once more; this step brings in line what they found on Trade, Charts, the option chain, Notifications and the alerts.

- **Colors:** marks and areas take the `Fill` colors, words the inks, labels on glass `glassLabel`. **Sizes:** the intervals of Charts have the width that the control asks for, tags are 16 high everywhere, lines of a paragraph stand as far apart as they say.
- **Also:** an account number in the facts of a notification comes out masked; a symbol without a name yet is not written twice; the chip of an expiry has no year until it is a year away.

### A80 — The Second Look: Orders, Settings, History and Cards (`ui`, after `A59`, `A61`, `A66`, `A69`)

After the steps `A64` to `A71` were joined, sessions with fresh eyes put every screen beside the prototype once more. This step repairs what they found in
the order window and its review, What If, Settings and the other windows, the lock screen, the menus, a start without a connection, the page History, and
the result cards, which show the font and the figures of the approved drawings (`docs/dev/cards/build.py`, `SEEN`). `docs/dev/reports/A80.md` says what stays different.

### A78 — The Second Look: What All Pages Share (`ui`, after `A70`)
After the parts were joined, somebody with fresh eyes put every screen beside the prototype again. This step repairs what all pages share: buttons, segments, switches, tabs, fields, search fields, icons and chevrons, popovers with their gap and arrow, note bars, tags, empty pages, and the frame of the window (toolbar, side bar). It also takes the ink colours, which are for words, away from signs, lines, bars and dots in the whole app.
- **Done when:** each value is measured in the prototype and stands in one place in `Sources/KeelUI`, `SecondLookTests` hold the ones that had come apart, and what stays different is in `docs/dev/reports/A78.md` with its reason.

### A77 The Rehearsal: The Whole App on a Mock Gateway Behind a Real Socket (`ui`, after `H03`)
Every page has been used on the simulated market, and the way to IB Gateway has been tested without a window. The opened app over `IBBroker` was never seen. Before the owner's paper Gateway is touched, all of it is used once over the whole way: window, `KeelStore`, `IBBroker`, socket, wire, `MockGateway`, and back, on this Mac only. This step builds what that needs; the walk through the pages comes after the repairs of `A72` to `A76`, by other sessions.

- **The program.** `Tests/KeelRehearsal`, an executable target like `KeelLogProbe`, no part of the app and never in `Keel.app`. It carries the bytes between a socket and `MockGateway`, as `SocketListener` of `KeelGatewayTests` does (one place for both, in a target of the tests). It listens on 127.0.0.1 only, at a port that macOS picks; it refuses 4001, 4002, 7496 and 7497 and any other address; it writes its port into a file that is named to it, and it ends when the process it was started for ends.
- **A market that lives.** Seeded, the same every time: trades and quotes for everything that the app has asked for, at a pace like the real one (several a second for NVDA and SPY, one a minute for a quiet stock), the book, prints, indexes, options that follow their stock, the bars that go on under a chart, the five-second bars, the account every three minutes and after a fill. History ends at the present moment and joins the live trades without a jump. The account of `WireScenarioBuilder.paperDay()` with positions, working orders and fills of today, enough of each to fill every page (stocks, one short sale, calls and puts, a vertical, an order of another program).
- **The time.** The app uses the clock of the Mac when it is on a Gateway, and a rehearsal in the evening would never see the regular hours. `KEEL_TEST_CLOCK=<moment>` lets the clock of the app run from that moment on; the program gets the same moment, so both agree to the second. The app honours it only together with the word for a rehearsal (below).
- **What happens while it runs.** One line each through `docs/dev/hand/gateway.sh NAME <words>`: `quiet` and `lively` (no prices any more, prices again), `drop` (the socket ends), `server off`, `server on`, `server on lost` (1100, 1102, 1101), `data off|on` (2103, 2104), `history off|on` (2105, 2106), `restart`, `sleep` (nothing answers), `fill SYMBOL PRICE [SHARES]`, `price SYMBOL PRICE`, `foreign …` (an order of TWS), `refuse CODE TEXT` (the next order), `compete on|off` (10197), `halt SYMBOL`, `news SYMBOL HEADLINE`, `bulletin TEXT`, `account KEY VALUE`; and to look: `messages` (each kind of message that came in, reading or changing, with its number), `orders`, `faults` (what the mock could not read, and every rule of IB that was broken: too many messages in a second, too many lines, too many questions for history).
- **The hand.** `open.sh NAME rehearse`: NAME begins with `mock-`. It starts the program, writes `config/gateway.json` for 127.0.0.1 and that port, reading only, and opens the copy on it; with further words: `orders` (Keel may send), `at 2026-12-22T10:30` (New York time), `chinese`, `new`, and one of `noprices`, `delayed`, `readonly` (the Gateway's own switch), `live` (an account that does not start with D), `two` (two accounts), `euro`, `old` (an older server version), `shut` (nobody listens). `quit.sh` ends both. It reads nothing of the person's own Keel. A copy may be opened again with the same folder on the simulated market and on the rehearsal in turns.
- **Safety.** A copy of the hand only reads, whatever the file says (`AppDelegate`). A rehearsal with `orders` is the one exception, and only when all of this holds: the host is 127.0.0.1, the port is not one of the four, the word `KEEL_TEST_REHEARSAL` names the same port, and the account that the Gateway names is `DU0000000`, which no real login has; anything else ends the connection as a login does that is not a paper one. The finished app without the hand knows none of these words. `accept.sh` keeps its rules on addresses.
- **Tests.** The program refuses the four ports and any other address, and ends with its process. The app of a window test connects to it, shows positions, orders and a chart, and nothing that changes anything went out while reading only. A copy that may send refuses another account number, another host, another port. `KEEL_TEST_CLOCK` without a rehearsal does nothing.
- **In the end** `docs/dev/hand/README.md` tells the rehearsal in at most fifteen lines, and the second session walks once through Portfolio, Trade, the chain, Charts, History, Notifications, Settings › Connection, the lock and one order on it, in English, at 10:30 and in the evening, and writes what it finds wrong in the app into the report with the place in the code. It repairs only what is wrong in this step; what belongs to the app is repaired after `A72` to `A76` are joined, because many faults are repaired there already.

### A81 Every Text Read Once More (`ui`, after `A78`, `A79`, `A80`)
Four readers and an editor went through all 4,390 texts of the app in both languages as somebody would who trades for a living, and wrote 691 corrections: 618 Chinese, 73 English. 71 of them change what a sentence says (a cap that was called the upper limit on a sale, a click in the chain that was said to buy, a price label that was called a time). The corrected lines stand in both `Localizable.strings`; this step makes the code agree with them.

- **Lines that Swift writes too.** An English sentence that stands in Swift and in the table is one sentence: where the correction changed it in the table, the line in Swift changes with it, or the Chinese falls out of the phrase book. A test walks through every sentence that Swift writes (rule 16) and fails when one has no entry.
- **Texts that no table can mend.** Two questions that say whether an order may be sent again (`start.question.unknown`, `start.question.notKept`) stand in no phrase book and are shown in English: first of all. Then: `9:00 PM ET` and ` ET` inside Chinese lines; English names of days and dates in two help texts; the tag Market of a headline that becomes the word for a market order; labels that a pattern for distances catches; a sentence that is half translated; lists inside Chinese sentences joined with a comma and a semicolon of English; the time of an alert with ET; two texts that speak of choosing an account, though the login decides it; keys that nobody uses.
- **New texts.** What the steps `A59` to `A80` added after the reading is read against the same words: one word for one thing, no sentence translated word by word, Apple's words for Apple's things, IBKR's words for IBKR's.
- **Room.** 39 Chinese texts became longer: every picture that shows one of them is looked at in Chinese, in light and dark, at 960 points and with large text; nothing is cut off, wrapped badly or covered.
- **Tests** that hold an old text are changed with it; a test that holds the wording for a stop (not for a trigger of a limit if touched) stays.
- **Decided by the coordinator while the step was being built:** labels for VoiceOver are joined with the list separator of the language, not with an English comma; "Cost at the cancel" stands only at a cancelled order, a refused one says "Cost at the refusal" in both languages; notifications kept from an earlier version stay in the words they were written in. The general patterns ("Waits for %@", "Waits until %@", "IBKR (%@): %@", "%@ – %@ ET") are tried against every sentence of the English table: none may catch a sentence that has an entry of its own.

### A82 The Start and the Look Around Under IB's Limits (`logic`, after `A73`, `A77`)
The first run of the opened app on a mock Gateway behind a socket (report of `A77`) showed: in seven of eight starts prices were missing, because more than 50 messages reached the Gateway within one second and nothing asked again; the chart of Trade came 14 to 16 seconds after the page; and a start with one visit of Trade used 52 to 57 of the 60 questions for history that Keel allows itself in ten minutes, so whoever then looks at one symbol after the other waits for minutes.

What IB's documentation says (read again on 2026-12-23). *Messages:* half as many requests a second as the account has lines, so 50. With the Gateway's switch "Reject messages above maximum allowed message rate" a message too many is refused with 100, and at the third time the session ends; without the switch the Gateway slows down by itself. *History:* the three rules (the same question within 15 seconds; six or more for the same contract, exchange and kind of price within two seconds; more than 60 within ten minutes, `BID_ASK` counted twice) stand under the heading "Pacing Violations for Small Bars (30 secs or less)". For larger bars no number is given. A question for the earliest date counts as an ongoing one and has to be cancelled.

- **Messages a second.** However the Gateway counts its second, it never sees more than 45 of Keel within it: a message is counted when it is handed to the socket, not when it is allowed to go, and two groups keep a distance that forgives at least a quarter of a second on the way. Orders, cancels and the heartbeat keep going first. Proved by the mock's own count over the real socket, not by Keel's.
- **After a 100.** The error may name no request (`-1`). Every subscription and every reading question that left within the last two seconds and has no answer yet is asked again, once, what is on show first. Nothing that places, changes, cancels or exercises is ever repeated: that keeps the way of `A72` (asked for, never sent twice). The second 100 of a session leaves Keel slower for the rest of it, so that a third never comes. The log tells each of these.
- **Questions for history.** Toward the 60 in ten minutes count only bars of 30 seconds or less, ticks of the past and questions for the earliest date. Bars of a minute and more, daily bars and `SCHEDULE` get a ceiling of Keel's own, in one place and named as Keel's own (at most 8 open at the same time, 240 in ten minutes); the rules of 15 and of two seconds stay for all. Answers the Gateway a larger bar with 162 and "pacing violation" all the same, Keel counts every question toward the 60 for the rest of the session and says so in the log. The mock follows the documentation, with a switch for a Gateway that counts everything; a test for each. `docs/dev/HOOKUP.md` gets a point for the first trial: read from the log how many questions for larger bars were answered within ten minutes and whether such a 162 came.
- **What is looked at comes first.** The order of the waiting questions: the chart, the preview and the order window in front of the person; then the rest of the page in sight; then what is out of sight (small charts below the edge, hours of other days, alerts looked up again, lists). Whoever goes to another symbol does not wait for the one before: what has not left yet is taken back, and what was asked for the new one goes in front.
- **An answer that came is used.** Find why the first answer for the chart of Trade is thrown away (log: `answer-not-used`; `launchGenerationGuardedOperation` in `MarketHub.swift`). A question that is the same as one on its way joins it. An answer that arrives after everybody left is still kept with the finished candles: it cost a question.
- **Fewer questions.** Look at what a start asks and why. The same thing is asked once: for example the hours of 35 days for every stock, when the hours in their contract details read alike and `design/docs/HOURS-SPEC.md` allows it. A second start asks only for what is missing since the first.
- **Small things.** A cancel leaves only for a question that is still open (366 otherwise). On a second visit of Trade the order book of the first visit is not shown as if it were of now.
- **Measured** with the hidden hand and `open.sh mock-NAME rehearse at 2026-12-22T10:30`, before and after, and written into the report as a small table: ten starts, ten symbols on Trade one after the other, Charts, the option chain, the preview of five positions. Wanted: no 100, no 162, no dash where the mock has a price, the chart in front of the person within three seconds of the click. While the computer is busy a slow time proves nothing: note the load beside each number, and count messages and waiting instead of seconds where that is possible.
- **Tests.** The scheduler with the test clock (the groups, the two kinds of history, the order, taking back, the fallback after a 162); the store with the mock (a question joins the one on its way, an answer is kept); one test over the real socket for the count within a second. No automatic test shows the whole paper day with a chart under IB's limits today (`RehearsalAppTests` run without them): now one does.
- **Added while the step was being built** (from the walk of the second session of `A77` through the opened app; its report has the places in the code). Whoever builds or checks this step does these too, the first one before all others:
  - **Connected again means connected.** After a lost connection, while the questions for history are used up, Keel stays on "Not connected, prices are frozen" with Buy and Sell disabled although the session stands again: `replayAllActiveSubscriptions` in `IBClient.swift` waits for the turn of a history question, so `reconnect()` does not return, by the code for up to ten minutes. The return of the connection waits for nothing of the market: account, positions, orders and quotes go first, everything for history follows in the background. A test with the ten minutes used up, and by hand with `gateway.sh NAME drop` and `restart`.
  - **What nobody waits for any more leaves the queue.** 28 of 28 questions sent after minute ten had been given up minutes before (`IBClient+Answers.swift`, `send(_:asLine:)`): a question taken back or run out of time is never sent.
  - **The clock of a question runs from its sending**, not from the asking: "IB Gateway did not answer in time." and "IBKR's history is not answering." stood there though nothing had been sent (`finishBarHistory` in `IBBroker+History.swift`). While a question waits for its turn the page says that it waits.
  - **A question taken back is not an error to show**: "The operation couldn't be completed. (Swift.CancellationError error 1.)" stood where the chart of AAPL should be (`MarketHub.asBrokerError`).
  - **Yesterday is not now.** Some minutes after the start the chart of NVDA on Trade ended on the day before with "Latest" and "Live", the candles of today were gone, and the tile in Charts did the same without a word. Find out what takes them away; as long as candles of today are missing the chart says so and does not call the last one the latest.
  - **The option chain does not wait for history.** Expirations, strikes and quotes show as soon as they are there; the level of the volatility and the IV rank follow (`IBBroker+Reference.swift`: `marketLevel` and the 252 days).
  - The chart of the lock screen says that it waits, instead of standing empty without a word.

### A83 What the Second Reading Found (`ui`, after `A72`, `A74`, `A75`)
From `docs/dev/reviews/READ-2.md`: all findings `OUT2`, `ORD2` and `DISK2`. `OUT2-3` and `ORD2-1` are one fault, `OUT2-X4` and `ORD2-X2` are one, and so are `DISK2-1` and `DISK2-2`.

- **Rule:** once Confirm has been pressed, nothing takes the review away or begins it anew before IBKR has answered or the time for an answer is over, and no second order for the same contract leaves meanwhile. A refusal is told once, in IBKR's words, where the person waits for it; nothing asks the same refused question again by itself. A date that says until when something was watched is never written before the old one was read.
- **Decided for the open choices:** `OUT2-1` gets both locks. `OUT2-3`: a code nobody knows during a change is kept with the change; the echo ends the wait as a success and the words go out as a notice, without an echo the list decides and the words come with the refusal. `ORD2-2`: the refused preview of a closing order becomes a line to tick that names the orders it cancels. `ORD2-5`: at the root, the option that is held covers the sold one, where the builder knows it. `ORD2-X1`: one leg is priced by its own quote, one common multiplier divides the sum, with mixed multipliers no net price is offered and the reason is said.
- **The mock** refuses a new order number that is not above the last one it saw from this client (103), as IBKR documents it.
- **Tests:** each finding gets one that fails without the repair, with the real window where the finding is about keys or clicks, over the mock where it is about an answer of IBKR.
- **Added while the step was being built**, from the areas read later: `NUM2-3` (with `ORD2-3`, the same function: a side of the market whose sign differs from that of the middle has no price; its button shows a dash and cannot be picked, and the word in the field gives none), `JOIN2-X1` (the account that is left is told which orders a failed closing order had cancelled) and `JOIN2-X2` (the preview of a change asks for what is still to be filled, so that IBKR's figures and Keel's mean the same).
- **Decided by the coordinator while the step was being built:** an order on its way counts by the contracts in it, a combination by its legs. Shares of the underlying wait for its answer only when the combination has a leg of shares; another strategy on the same underlying waits only when it holds one of the same option contracts.

### A84 Small Things Left Over, the Second List (`ui`, after `A71` to `A80`)
What the reports of `A71` to `A80` and the first walk of the rehearsal (`A77`) named and nobody repaired. Look at each in the code first; one that no longer holds is named so in the report.

1. Excess liquidity below zero is called "low". Below zero has a word of its own, in the colour of danger, and a help tag that says what IBKR does then (it may close positions); the notice about the margin comes for it, too.
2. A bulletin of IBKR stands twice in News: its text once as the headline and once more in the reader. The reader says when it came and does not repeat it.
3. A Gateway that is too old: the banner speaks of its API settings only. It names the version that is needed and what to do, as Settings does.
4. A new folder of Keel shows two symbols under "Added by You" in the list of the lock screen. Nobody added them: that part begins empty outside the simulated market.
5. A new PIN in Settings takes more than six characters. It stops at six, like the field of the lock screen.
6. An alert whose symbol has no history says "Not looked back yet" for good. When IBKR has said that there is none, the line says that, and nothing asks again before the next start.
7. A notice about another account of the same login says to sign in with it. When the login has that account, it says to choose it in the title.
8. A file for another Mac calls the simulated account PAPER in its table. It says DEMO there, as everywhere.
9. While the price in the order window cannot be read, the dimmed chart of Trade behind it keeps the line of the draft at the last good price. It shows none then, like the chart in the window.
10. After Keel was opened again, the question about a closing order without an answer does not name the orders that were cancelled for it, and an exercise sent today is forgotten. Both are kept with the unanswered orders and thrown away with them at the end of the trade date.
11. The figures of the account at the top of Portfolio say nothing to VoiceOver. Each is read with its name, and the state of the bar with it.
12. The bar of the replay says Live while there is no connection.
13. The change window of a working order may name the coming evening for a "Good after" time that lies in the past. It names the day IBKR sent.
14. `StrategyCalculator` is an hour off over a change of the clock; a simulated sale is charged without the fees of a sale (`OrderEstimates` has them).
15. The bar of a day that is still running works out its whole curve of the profit again with every quote. Only its last point changes.
16. The menu at the column heads of the option chain repeats the button Columns. By the rule of one place for a command the menu goes; dragging and the button stay.
17. With Large text and the docked preview the buttons of the selected row lie over its Unrealized. They come where nothing is covered.
18. Scroll bars: 17 views let them lie over what they show, 14 take room for them (Portfolio, lists, the option chain). One scroll view for all, in `KeelUI`, that lies over the content and moves nothing when it appears, as macOS does it with a trackpad; with "Show scroll bars: always" it has room of its own everywhere.
19. `KeelApp --snapshot <folder> --only A B C` draws only `A` and does not say so. It takes several names.
20. Added while the step was being built, from `docs/dev/reviews/READ-2.md`: `JOIN2-4`, `JOIN2-7`, `JOIN2-8`, `JOIN2-X3`. What is remembered of an exercise and of a closing order without an answer: it is kept by account; an exercise stays until its position has changed or the next regular session has opened, not until 8:00 PM; a refusal whose number is known is always told; and when the login changes, the account that is left is told of every closing order and every exercise without an answer, with the names of the orders that were cancelled for it.

- **Not yours:** the wording of both languages (`A81`), the limits of IB and lost connections (`A82`: `MarketHub`, `IBClient`), the reading direction (`A23`), orders after Confirm and the strategy builder (`A83`).
- **Tests:** one for each point that can be seen or read by a test, with the real window for 1, 5, 7, 9, 12, 16 and 17. The pictures of the pages with a scroll bar are looked at before and after.
- **Decided by the coordinator while the step was being built:** *point 6:* an alert whose symbol has no history shows its distance from the market like every other one as soon as a price is there; that the time before could not be looked back stands in the row only until then, and afterwards in the help tag of the row. *Point 2* holds for the notifications page and the panel at the bell as well: a bulletin never shows its text twice. *Point 17:* the figure of the day gives way only where the buttons really need the room.

### A85 Numbers and Joins, Read Again (`ui`, after `A62`, `A72` to `A76`)
From the last two areas of `docs/dev/reviews/READ-2.md`: `NUM2-1`, `NUM2-2`, `NUM2-4`, `NUM2-5`, `NUM2-6`, `NUM2-X1`, `NUM2-X2`, `NUM2-X3`, `JOIN2-2`, `JOIN2-9`, `JOIN2-X4`, `JOIN2-X5`. `JOIN2-1` is `NUM2-1`, `JOIN2-3` is `NUM2-2`, `JOIN2-5` is `NUM2-6`.

- **Rule:** a figure that IBKR has not sent is a dash everywhere until it comes, never a zero, and nothing is worked out from it; a sum that lacks a part says so, as the last line of the table does. What two places show is worked out in one.
- **Decided for the open choices:** `NUM2-1`: the sum of the rows stands for the day of the account only while every row has its figure and nothing was closed today. `NUM2-2`: the store has one property for the known Day P&L; the card, the bar of the day, the alerts and the preview of a running day use it. `NUM2-4`: a position without a price is a dash, a beta that nobody could work out is taken as 1 and said, and both mark the totals. `NUM2-5`: a fill is kept while its calendar date or its trade date is the current one; Filled goes on showing the calendar day. `NUM2-X1`: how much of a fill closed something follows from the position, going back over the fills of the day. `NUM2-X2`: the previous close comes from the quotes, as in the table. `JOIN2-2`: a notice bears the calendar date of New York, and an option that has stopped trading is told no more. `JOIN2-X5`: both places take the price steps that IBKR sent.
- **Not yours:** the strategy builder and the review (`A83`), exercises and orders without an answer (`A84`), IB's limits (`A82`), the wording of everything else (`A81`).
- **Tests:** each finding gets one that fails without the repair. Where the simulated market sends more than IBKR does (`NUM2-X2`), over the mock gateway. The figures at the top of Portfolio are looked at in the opened app in the moment after the start, with the mock holding back the profit of the account.

### A86 The Icon Follows Light and Dark (`ui`, after `A11`)
Found by the final audit: the owner asked for the icon in a light and a dark version, "so that the app icon on the Dock can switch with light and dark" (2026-12-21), and chose the pair "Refinement 1" (`design/icon/icon-light-source.png`, `icon-dark-source.png`). The Dock always shows the dark one: `AppIcon.icns` is made from it, the folder `AppIcon.icon` is in a form of our own that macOS does not read, the two names in the `Info.plist` are keys of iOS, and nothing sets the picture while Keel is open.

- **While Keel is open**, the picture in the Dock and in the switcher of macOS is the one of the look Keel has at this moment: that of Settings › General › Theme, with Auto that of macOS. It changes at once with it, the number on the badge stays, and the About window and Keel's own panels show the same one. It goes through the place for effects on the system (`LiveSystemEffects`), so that tests, pictures and hidden copies never touch the real Dock.
- **While Keel is closed**, the Dock, the Finder and the notices of macOS draw the icon of the bundle. Write `AppIcon.icon` in the form that Icon Composer of this Xcode really has, compile it with `xcrun actool` in `scripts/make-app.sh` into `Assets.car` with both appearances (since December 24, 2026 both show the white one, `docs/DECISIONS.md`), and keep the `.icns` as the fallback. What macOS makes of it must be the chosen pictures, not a new design: draw both appearances with `ictool` and with `NSWorkspace.shared.icon(forFile:)`, in 1024, 128 and 32 points, and put them beside the two sources. Where the glass of the system changes the look, turn it off for the layer, or use one finished picture for each appearance. If the chosen look cannot be kept that way, leave the bundle with the `.icns` alone and say so in the report: the look the owner chose wins.
- The keys of iOS leave the `Info.plist`; `scripts/build-icons.py` writes only what is used.
- **Tests:** a change of the theme, and with Auto a change of macOS, gives the other picture exactly once; the badge survives it; the packaged app holds a compiled icon with two appearances (`assetutil --info`), and the pictures in it have the margins of a macOS icon.

### A87 Closing, Changing and Telling (`ui`, after `A72`, `A74`, `A75`)
The most serious faults that the final audit (`docs/dev/reviews/AUDIT-1.md`) and the rehearsal (`docs/dev/reviews/REHEARSAL-1.md`) found around orders. Each has its own entry there, with steps, files and what is needed; here stands what was decided and the order of the work. Look at each in the code first; one that no longer holds is named so in the report.

1. **A row acts on its own contract** (`PORTFOLIO-1`). `Close…` on an option opens the review of that option, never that of the shares or of another option of the same underlying. Go through every caller that hands on only a symbol where a contract is known (table, gallery, menus, notices, alerts, the search) and hand on the contract; the function that closes by symbol stays only where there is nothing but a symbol, and then the shares alone count.
2. **One letter, one side** (`REH-P17`): B buys and S sells, in every place. For a short position `Add…` therefore carries S and `Reduce…` B, on the buttons, in the menus, in the help tags and in Keyboard Shortcuts.
3. **A closing order follows the market until Confirm** (`REH-O1`). While its review is open the limit is the bid of this moment (the ask when buying back); what is sent is the number that stands there when Confirm is pressed. Where the price is old, delayed or missing, the limit stands still and the review says of when it is. When the limit is no longer within the market at Confirm, the review says so before anything is cancelled. The note after the sending names the protective order that was cancelled for it and says that the position has no stop until this one fills; if it has not filled after ten seconds, the note says so with the price of now and offers `Change Price…`.
4. **The stop from the menu** (`DECISIONS-2`, `ORDERS-X1`): `Trade › Add Stop…`, or `Modify Stop…` when a stop is working, which opens the change of that order. The same function finds the stop and proposes the price as in the preview (2 % from the bid, or from the ask for a short position). No menu text promises a target.
5. **One question before a cancel** (`PORTFOLIO-6`), with "Do not ask again today", from the row, the menus, Trade and the preview.
6. **Which order is meant** (`REH-P1`): orders and fills are joined by `permId` where both have one, else by number and client together, with a number that is not 0. Look at every place that compares order numbers.
7. **Orders of other programs** (`REH-P2`): the preview promises to cancel only what Keel can cancel; for the others it says what the review says. A strategy order is no order on the shares, in the preview, the small charts and the search for a stop (`PORTFOLIO-X3`), and its amount counts the multiplier of its legs (`PORTFOLIO-X2`).
8. **What was done is said as it was** (`REH-O2`, `REH-O8`, `REH-O9`): a change is told as a change, with the old and the new value; an order that was sent and refused is told so, not as a refused preview; IBKR's last words about an order are the reason that review, banner and row give when its state ends in `Inactive`.
9. **Stop and target of another size than the entry** (`REH-O3`): the notice is Keel's own and says so in its title; it stands under Needs Action with a banner until the sizes agree, and is looked at once more when the entry fills.
10. **"Closest"** (`REH-O4`, `REH-P12`): above or below by its sign, and only prices since the order was placed and within its hours; else no line.
11. `Cancel All…` is lit as long as an order works that Keel can cancel, whatever the filter shows (`REH-P9`), and its question comes from the one place that knows which these are (`PORTFOLIO-X1`).
12. **Not to exercise** (`ORDERS-X2`): the review for it is there and nothing leads to it. `Do Not Exercise…` stands beside `Exercise…` in the menu of a long option position, and only there.

**Added while the step was being built** (the last finds of the tester of orders). Whoever builds or checks this step does these too:

13. `Exercise…` asks for the number of contracts (all of them is proposed), says when the money for the shares is not there, and calls commission and margin Keel's estimate, not IBKR's preview (`REH-O24`). `Do Not Exercise…` has the same field.
14. `Cancel All…` asks once (`REH-O32`): the button opens the dialog, which names the orders. When it is done, the note on top says how many were cancelled; it takes the place of an older note that is no longer true, as every newer note does (`REH-O31`).
15. The review of a closing order lists the orders that are cancelled for it once, the protective stop first, with one tick for all of them (`REH-O33`).
16. A second Return on `Confirm` does not reach the window behind the review.

- **Not yours:** the wording of both languages as a whole (`A81`), orders after Confirm and unknown answers (`A83`), the order window itself (`A88`), the tables and History (`A89`).
- **Tests:** one for each point, with the real window for 1, 2, 3, 5 and 11, and an account that holds shares and two options of one stock, a short position and an order of another program.
17. Decided at 21:46, after the first session: `B` and `S`, as keys and in the menu Trade, name and trade the contract of the selected row, an option's too (`Buy NVDA Jan 15 200 Call…`), as the row's own buttons and the preview do. With nothing selected, or on Trade and Charts, they are the symbol in sight as before. The order window then opens with that contract; for a short position the letters keep their meaning (B buys back, S sells more).

### A88 The Order Window and What Orders Are Called (`ui`, after `A72`, `A74`)
From `AUDIT-1.md` and `REHEARSAL-1.md`; look at each in the code first.

1. A condition may be on any stock IBKR knows (`ORDERS-1`): an unknown symbol is looked up, "Unknown symbol." is said only after IBKR found none, and an answer for an earlier text is ignored.
2. Conditions of other programs are told by their kind (`ORDERS-2`): time, percent, volume, margin; never with an empty name or 0.00.
3. An emptied offset is a mistake in the field, not 0 (`ORDERS-3`).
4. An order for the opening or closing auction waits for the auction and says when (`REH-O5`); "Good till date" says the date everywhere (`REH-O7`).
5. The note of IBKR that such an order does not execute at once is shown without a tick (`REH-O18`). Every text IBKR sends that Keel does not know keeps its tick.
6. The draft has the colour of its side, on every chart (`REH-O13`) *(replaced by `A209`: the draft is black and white on every chart, and the first word of its tag says the side)*; in the small chart of the order window the tags of the draft and of the two nearest orders carry text, the others only their price (`REH-O11`).
7. In the review nothing stands still that says "now" (`REH-O14`).
8. `Risk $` without a stop says it once (`REH-O15`); a line that IBKR gives no value for is left out (`REH-O16`).
9. The menu `Order type` gives VoiceOver its entries (`REH-O12`); so do the other menus that are drawn the same way.
10. A share of a net liquidation that is zero or less is a dash (`REH-P24`).
11. In the table of orders `TIF` and `Hours` stay; a long name of an order type is shortened, with a help tag (`REH-O6`).

**Added while the step was being built** (the last finds of the tester of orders). Whoever builds or checks this step does these too, the first one before all others:

12. **No stop and target by themselves on an order that reduces or closes a position** (`REH-O21`). Today selling 100 of 200 held shares attaches standing buy orders without a word. They are attached by themselves only when the order opens a position or adds to one, and the question is asked again when side, quantity or account of the draft change. Switched on by hand for a reducing order, the window says in words that the attached orders buy the shares back (or sell them again), and that needs a tick.
13. An order that waits says for what (`REH-O22`, `REH-O5`): "Waits for SPY above 620.00 and 2:30 PM ET", in the row, the badge, the preview, the window and the review; never `Working now`.
14. A limit more than ten percent through the market needs a tick (`REH-O25`).
15. Point 5 holds for every type of order, not only for auctions: this one note is routine (`REH-O18`).
16. A typed fraction of a share says what became of it, like a rounded price (`REH-O29`).
17. Stops and trails proposed for an option stand ten percent away and at least three times the spread (`REH-O34`).
18. The line under a field has its room from the start, so that no button moves away under the pointer (`REH-O35`).

- **Not yours:** `A87` changes the review of a closing order, the notes after sending and the preview of orders; `A89` the tables of positions and History.
- **Tests:** one for each point; the real window for 1, 6, 7 and 9.

### A89 Positions, Previews and History (`ui`, after `A74`, `A75`, `A78`)
From `AUDIT-1.md` and `REHEARSAL-1.md`; look at each in the code first.

1. The card of a stock that is still held shows its diluted cost (`PORTFOLIO-2`), and follows it.
2. The explanations of the account figures in both languages, also at the two rows of the margin outlook (`PORTFOLIO-3`, `PORTFOLIO-5`).
3. The preview of a cancelled or refused order for an option speaks of the option: contract, multiplier, no level on the chart of the stock (`PORTFOLIO-4`).
4. "Since 8:00 PM" says nothing until the candles since then are there (`REH-P3`).
5. Beside the docked preview the price of an order and its two buttons can be read at 1440 points (`REH-P6`); the buttons of a selected row do not lie over its texts (`REH-O17`). `A84` moves the buttons for large text: keep to one way.
6. A new subject starts `Details` at the top; a click on a figure in the head scrolls to its section (`REH-P7`). Values are shown whole, in two lines if need be (`REH-P8`).
7. History: a fraction is shown whole (`REH-P13`); when the list of stocks is hidden, the stock whose figures are shown stands in the field Symbol with its x (`REH-P21`). A replay does not change History: it always shows all fills, today's too (`REH-P22`).
8. `Show on Chart` in History is dimmed only for its own reason (`PORTFOLIO-X4`).

- **Tests:** one for each point; the real window for 5, 6 and 7, in both appearances and in Chinese.

### A90 Menus, Lists and Alerts (`ui`, after `A69`, `A71`, `A79`)
From `AUDIT-1.md`; look at each in the code first.

1. The Option Chain and Depth and Time & Sales open the symbol that Buy, Sell and Add Alert act on (`FRAME-1`).
2. The figures of the strip can be read and pressed with VoiceOver (`FRAME-2`).
3. On History Command-F goes to the field of the page; Command-K stays with the search of the toolbar (`FRAME-3`).
4. `Show Inspector` goes, with its key and its row in Keyboard Shortcuts (`FRAME-4`). The rows for the keys of a list are added there (`FRAME-X3`).
5. The command for the timeline is dimmed where there is none (`FRAME-5`).
6. The demo market says DEMO, without a number, in notices too (`FRAME-6`).
7. Whole sentences in both languages (`FRAME-7`, `TRADE-5`).
8. Alerts on volume and turnover propose figures of the stock's own size, and what is shown is what is watched (`ALERTS-1`); alerts that could not be watched say so after a gap (`ALERTS-2`); the three channels of a bulletin are independent (`ALERTS-3`); an alert on headlines without a provider of news, and one on a stop that is gone, say what is the matter (`ALERTS-X1`, `ALERTS-X2`).
9. A list scrolls while something is dragged to its end, in all three places (`TRADE-2`).
10. Prices in a list have the decimals of `KeelFormat` (`TRADE-3`).
11. Seen once in the rehearsal, cause not found: the number at the bell stood still at 34 while three fills came with Keel in the background. Find out what the number counts by `ANSWERS.md` and the prototype, and whether it does.

- **Tests:** one for each point; the real window for 2, 3 and 9.

### A91 Charts After the Audit (`ui`, after `A76`, `A82`)
From `AUDIT-1.md` and `REHEARSAL-1.md`; look at each in the code first.

1. A set of charts in a window of its own shows candles like the page: up to four symbols and enough room for a cell, lines otherwise; with the read-out, the lines of orders and alerts, zoom, menu, older bars and the linked crosshair (`DECISIONS-X1`).
2. The marks of the highest and the lowest price stay when a tag stands in their place (`DECISIONS-X2`).
3. The day timeline says at the pointer the time and the Day P&L of that moment, in the same text the highest and the lowest of the day; the figure at its end has its name where there is room (`DECISIONS-3`). None of its marks lies in the future, and marks of the same minutes are joined (`REH-O10`).
4. The chart writes its prices with the decimals of the symbol (`TRADE-4`).
5. A price is drawn only into the candle whose time holds it, after an outage too (`REH-X23`: `Bar.following` and its callers; `SeriesStore.swift` does it right). A candle of yesterday is never "Latest"; while today's candles are missing, the chart says that it waits (`REH-P18`, `REH-P19`, `REH-F8`).
6. Tiles and previews of one symbol share their candles; a tile without history says that it waits (`REH-P14`).
7. The replay of a past day does not write "As of" over the book of today (`REH-P23`).
8. The lock screen asks again for candles that were taken back while the account was read (`REH-F7`).
9. The time in the head of a small tile is whole or absent (`TRADE-X1`). `Extended Hours` shows whether it is on (`TRADE-X2`), like the chosen interval, but quieter.

- **Tests:** one for each point; the real window for 1, 3 and 5.

### A92 What IBKR Sends and Keel Does Not Take (`ui`, after `A82`)
From `AUDIT-1.md`, "What IB gives". The simulated market sends all of this, so nobody saw that the real connection gives nothing. Look at each in the code first.

1. The figure of a scanner list comes from the quote of the row (`IB-1`).
2. The next dividend is passed on when it comes, kept over the trade date, and "None expected" is said only when IBKR said so (`IB-2`).
3. The date of the next earnings (`IB-5`) is **built**: an estimate out of the scan `SCAN_nextEarningsDateTime_ASC` with both bounds (`IB-INTERFACES.md`, "Scanner and news"), a day found by halving the time ahead, up to 120 days, within a band around the price so that the stock is not cut off by the limit of 50 rows. The day is enough. It is asked for the stock whose facts, preview or option chain is open, once a trade date, kept on the disk with the shared data, never more than three scans open at a time, always behind quotes, orders and what else is looked at. It is marked as an estimate everywhere; what the scan does not find is a dash, not "None given".
4. Venues at the bid, at the ask and of the last trade come from IBKR's own ticks and their letters (`IB-6`); without them there is no line.
5. Indicative value of an ETF and the figures of an auction (`IB-3`, `IB-4`): asked for while the facts of that stock are open, and shown only once a figure has come; no promise before. `HOOKUP.md` gets a point for each: look whether this account receives them.
6. The cap IBKR puts on the price of an order (`IB-8`).
7. The sentence under the book names the exchanges whose depth is missing, for every stock the same way (`IB-X5`).
8. The mock and the rehearsal: the second account of a login has figures of its own (`REH-F14`), previews start from the margin of now (`REH-P16`, `REH-O20`), the trigger of a trailing buy lies above the market only where it belongs (`REH-O19`), History counts by the clock of the copy (`REH-P25`).

- **Tests:** every point over `IBBroker` and the mock gateway, never over the simulated broker alone.

### A93 Options on a Real Connection (`ui`, after `A82`)
From `AUDIT-1.md` and `REHEARSAL-1.md`; look at each in the code first.

1. One volatility for an expiry (`IB-X1`): with its chain open, header, chip, band and payoff use its volatility at the money; an expiry not opened yet uses the 30-day figure and says so. It moves when IBKR sends a new one (`IB-X2`), and is a dash while it is unknown (`IB-10`).
2. Historical volatility comes from the same source as in the facts, also at night (`IB-X3`).
3. An adjusted option that is held or ordered has its row with `Adj`; quotes find their row by contract (`IB-9`).
4. Option rows of Portfolio show bid, ask, range, volume and the realized result of their own quote (`REH-P4`), and the distance of an option order (`REH-P10`).
5. The preview of an option takes bid, ask, last and volume from the option's own line at once, and the chain only for what that lacks; the chain does not wait for the history of the volatility (`REH-P20`). It names the working order of the contract, as the preview of a stock does (`REH-P11`).
6. The estimate of the margin of a covered short option is not that of a naked one (`REH-P5`): net long against short and held shares of the same underlying, else a dash. The line about the margin preview names no version of the Gateway (`REH-O28`).

- **Tests:** over `IBBroker` and the mock gateway, with tick 24 at 45 % and the money at 90 %, without tick 58, with an adjusted contract; the real window for 4 and 5.

### A94 The Connection, Said Right (`ui`, after `A73`, `A79`, `A82`)
From `REHEARSAL-1.md` and `AUDIT-1.md`; this is the first thing the owner does with a real Gateway. Look at each in the code first.

1. After a corrected address, port or client number Keel connects with the new ones at once, and an old refusal is never said of the new ones (`REH-F2`). A wrong entry stays in the field with the reason beside it (`REH-F10`). The small texts of `REH-F12` are put right.
2. Settings stays in front when the connection stands (`REH-F6`). After a refused login the title names no account of the last time (`REH-F9`).
3. What the login may see comes from what was answered: streaming, delayed, not subscribed, unknown until the first answer, stocks and options apart (`FRAME-X1`, `IB-7`, `REH-F3`). Where prices are missing or stand still, the place itself says why in a few words: not subscribed, another session has taken the data, not live (`REH-F5`, `REH-F4`, `IB-X4`): the head of Trade, the strip, the book, the facts, and the head of the preview, where the reason must not lie over the position (`REH-P26`).
4. `Reconnect automatically` is a setting of Keel and works: a switch beside address and port, on by default (`FRAME-X2`).
5. With the toolbar hidden the window still says PAPER or LIVE and the account, the way macOS shows a title then (`FRAME-X4`).
6. When several banners apply, the one about orders and money comes first; `View only` is not hidden behind the news about the alerts of the demo market (`REH-F11`).
7. One question for finished orders after a cancel, not two (`REH-P15`).
8. A question for history that nobody waits for any more leaves the queue and is never sent (`REH-F1`). `A82` works on this: look first whether the task that waits for its turn is really ended with the waiter, and write the test that fills the allowance, takes a waiting question back and moves the clock by ten minutes. The same for the limit of messages at the opening of an option chain (`REH-O26`).

- **Tests:** over the mock gateway behind a socket; the real window for 1, 2, 3 and 5, and in Chinese.

### A95 Orders Across a Restart (`ui`, after `A83`, `A84`, `A87`)
From `REHEARSAL-1.md`; look at each in the code first.

1. **An order is written down before it leaves** (`REH-O23`), with its account, its sentence and the time, and struck out when the answer has come. After the next start and the first list of open orders a banner names it by its sentence: it is working, it was filled, or it did not reach IBKR. The line at the bell says the same and leads to it. Quitting while an order is being sent asks first.
2. The time at which Keel sent an order is kept by the number that identifies it, and is the time of placing wherever that is shown, after a restart too (`REH-O30`).
3. What a strategy takes from the buying power is the change of the margin less the change of the equity with loan value: a debit takes at least its price (`REH-O27`). Shares in the strategy panel are estimated as in the order window (`REH-F13`).
4. **The mock can lose the answer of an order that has arrived**, keeps its orders when the program is opened again, and can refuse a cancel (`135`, `202`, `10147`). With it the most dangerous case is tried in the opened app: the order arrived, its answer was lost, Keel was closed and opened again. Nothing is sent twice, and Keel finds the order.
5. **"Sent" is said only when IBKR has said its first word about the order** (`REH-X17`, `REH-R7`): until then the line, the tag on the chart, the row and the notice say that it is on its way and, after some seconds, that IBKR has not confirmed it. An order that IBKR never knew is not told as cancelled.
6. **A preview that got no answer can be asked again** (`REH-R3`, `REH-X16`): one button, and once by itself as soon as the Gateway answers anything.
7. What the reports of `A83` and `A84` leave open about orders without an answer.

- **Tests:** over the mock gateway behind a socket, with the program ended hard between Confirm and the answer; the real window for the banner and the question at quitting.

### A96 What Comes From the Gateway, Read Again (`logic`, after `A82`)
From `READ-2.md`, area "What comes from the Gateway"; each point has its entry there with the place, the proof and the smallest repair. Everything is proved over `IBBroker` and the mock gateway, the first three points also once behind a socket.

1. **An account without positions sees the next one after an outage of IB's servers** (`IN2-1`, weight 3). After `1100` and `1102` a fill is shown within a second, also when everything had been sold before; an outage in the middle of the first list still says nothing before its end.
2. **An order book without rows gives its place back** (`IN2-2`): a refused book has nothing to end and is asked for anew when it is opened again; a book that stays empty is ended after some seconds; a lost socket drops what waits. After three empty books a fourth one opens.
3. **The readers of a running candle series are counted right** (`IN2-3`): a question that fails takes its reader back, a chart that leaves never ends the series of an alert, and nothing stays open when all have left.
4. A refusal for good shows that the history answers: the others are asked at once (`IN2-4`).
5. An option looked up by its words is the standard one, not an adjusted one with the same words (`IN2-5`).
6. The mark of an option that is opened again never comes from the last visit (`IN2-6`); the proposed price of a closing order rests on it.
7. A replay after `1101` that another outage broke off is finished (`IN2-7`).
8. A question asked again after a `100` frees its first place (`IN2-8`); after a short outage the places of unanswered questions are free at once (`IN2-X4`); a clock set back stops nothing (`IN2-9`); questions nobody waits for any more never leave (`IN2-10`).
9. **What failed for the moment is asked again while its page is open** (`IN2-X1`): chain, expiries, volatility, volume by price, headlines; the pause grows, and a word about the farm asks at once. A refusal for good is not asked again. What is missing says why.
10. Volume by price is renewed while it is in sight, about every fifteen minutes and on a new trade date (`IN2-X2`).
11. The time of the Gateway's daily restart is shown as the Gateway gives it, without a time zone, until the first contact has told whose time it is; a loss at that minute in New York time or in the time of this Mac counts as the restart (`IN2-X3`). `HOOKUP.md` gets the point to compare.
12. Left open by `A82` and `A76`, in the same code: a cancel for a market line that IB turned away with a `100` is sent once more, so that no line stays open; after a reconnect the same tape is not asked for twice within fifteen seconds.
13. **After `1100` and `1102` the running line of the candles is open again** (weight 3): `LinesAndFiguresTests` `everythingOnce(.kept)` once found it gone for two minutes. The way there is found and has a test that goes it for certain.

- **Not yours:** the display of the connection and of the farms (`A94`), new ticks (`A92`), orders (`A83`), the candle under the price of the moment (`A91`).
- **Tests:** a failing test first for every point, named after it. The suites of `KeelIB`, `KeelGateway`, `MarketHub` and the alerts pass whole.

### A97 Who Gets a Line (`ui`, after `A82`)
From `REHEARSAL-1.md`, second half, on the app that holds `A82`: with a list, the strip, the positions and one option chain open, Keel's fifty lines are used up, and the stock of the page itself loses its line to a far strike. Look at each in the code first.

1. **One order decides who has a line** (`REH-V1`, `REH-V6`, `REH-X1`, `REH-X2`): first the contract of an open order window or review and the legs of the strategy that is being built; then the stock of the page in front, the stock of the open chain included; positions, working orders and price alerts; the strip; the rows of a list and the tiles in sight; the strikes in sight, nearest to the money first; last what has just left the sight. A line is never taken from a higher place for a lower one; within a place the older one gives way. What a page needs is handed over as an ordered list, not as a set. The hub reckons with the ceiling that holds, not with a hundred.
2. The chain asks for no more strikes than lines are left, from the money outwards. The others are renewed by one-time quotes in turn, stand dim with their time, and one line of the page says how many are live and why.
3. The legs of a strategy have lines of their own as long as it is open, those of another expiry too (`REH-V2`).
4. **The strikes stand there as soon as the contracts are known**; the prices come with the lines (`REH-V7`). The mock ends a one-time quote as late as IB does, up to eleven seconds (`REH-V30`).
5. Another expiry replaces the table only: the row of expiries stays in use, no key is lost, the question for the expiry that was left is taken back (`REH-V8`). Coming back within some minutes loads nothing again (`REH-V19`).
6. After a reconnect the lines come back in the same order (`REH-V3`, `REH-X1`); what the pages no longer need is struck out while the connection is away, not opened first and ended afterwards (`REH-X24`).
7. One margin preview for a template, not two (`REH-V9`). The log names the whole option (`REH-V24`) and writes a refused preview of a chain once, not at every drawing (`REH-V25`, `REH-X12`).

- **Not yours:** the marks on prices that stand still (`A98`), the filters and columns of the chain (`A93`), the words of the connection (`A94`).
- **Tests:** over the mock gateway with a ceiling of fifty lines: list, strip, positions, chain and a strategy with a leg of another expiry; the stock, the strip, the positions and the legs go on moving while the chain is scrolled and the expiry is changed, and after a reconnect.

### A98 What Stands Still Says So (`ui`, after `A82`)
From `REHEARSAL-1.md`, second half. A price that no longer moves must never look like one that does.

1. **One truth for every quote, kept in the hub:** live, or standing since the time of its last tick, with the reason: no line, a broken farm (`2103`, stocks and options apart), a lost connection, another session on the login, nothing yet on this visit. The mark goes with the first new tick of that very quote, never with the connection (`REH-V3`) and never because a page was opened again (`REH-V4`).
2. **Every place that shows a price reads it** (`REH-X1`, `REH-X8`, `REH-C9`): the head of Trade and of the chain, the row at the price, the strikes; the list, the strip, positions and account figures; the tiles; the order window and the review (`REH-X10`); the preview, which names the time of the price and not of now (`REH-X21`); the lock screen (`REH-C17`). It looks like the dim rows of the chain today, with the time in the help tag and for VoiceOver. The green `Live` of the day strip goes out (`REH-X15`).
3. A strategy with a leg that stands says so at the leg, at the net price and at its figures, and `Review` waits for a fresh price instead of taking the old one (`REH-V2`). Delayed legs bear the tag (`REH-V15`). The review of a strategy shows bid, mid and ask of the legs together, not the market of the stock (`REH-V10`).
4. The order book after an outage is empty until its first row (`REH-X3`).
5. Without any price the chain has no row at the price, begins at the last close, and its templates name the true reason (`REH-V13`).

- **Not yours:** who gets a line (`A97`), the banner and the words about farms and permissions (`A94`), the mark price of an option from the last visit (`A96`, point 6), the hang of a Gateway (`A99`).
- **Tests:** over the mock gateway: ceiling reached, farm broken and back, server away and back, another session; every place of point 2 in the real window.

### A99 A Gateway That Hangs, and What Is Said After an Outage (`ui`, after `A82`)
From `REHEARSAL-1.md`, second half.

1. **A line on which nothing comes is asked at once** (`REH-R1`, `REH-X5`): when nothing at all has come for ten seconds although lines are open and a market is open, or when a question has run out of time, the heartbeat goes out at once with a wait of five seconds; without an answer it is an outage. In quiet hours the thirty seconds stay.
2. A heartbeat counts as missed only when nothing at all has come since (`REH-X19`): a busy connection is never cut.
3. **An outage begins with the last message that came** (`REH-R2`, `REH-X5`): in the banner, on the marks, for the search of candles and of missed alerts.
4. IBKR's servers away (`1100`, `2110`) is said as that, in the banner and in Settings, without a button to reconnect (`REH-X6`).
5. "Nothing was missed" is said only when everything has been looked through and nothing was found; the counts are right, and one is one (`REH-X9`, `REH-C11`). The banner of a connection that is back leaves by itself after a minute (`REH-R11`).
6. **A missed alert is found in the minute in which the outage began as well** (`REH-C10`, `REH-X4`): the search starts from the last value the alert saw and takes every candle that ends after it. The same function serves the time while Keel was closed.
7. `Reconnect Now` shows that a try is running and does not begin the count anew (`REH-X20`).
8. No line is ended twice, and nothing is cancelled that was never asked for (`REH-X11`, `REH-C7`).
9. The lock screen keeps its candles during an outage (`REH-X22`).
10. The mock: with the farm off prices stop, with the servers away nothing is filled (`REH-X18`), and a Gateway that sleeps sends no price (`REH-R20`).
11. Interruptions that follow each other within ten minutes are one entry at the bell with their number; the sound of a loss waits some seconds, so that a hiccup of one second is not heard (`REH-X26`). A lost connection and a question without an answer are ordinary lines of the log, not faults (`REH-X27`).

- **Not yours:** the marks on prices (`A98`), orders and previews without an answer (`A95`), addresses and permissions (`A94`), the first position after an outage (`A96`).
- **Tests:** over the mock gateway behind a socket, on the test clock: a hang of 8, 40 and 200 seconds, a slow but busy Gateway, an alert crossed and left again within the first minute of an outage.

### A100 Candles Are Asked for Once (`logic`, after `A82`)
From `REHEARSAL-1.md`, second half. Three minutes of going back and forth between the pages use up Keel's own ceiling for history, and then a new chart is empty for seven minutes.

1. **A running series stays for some minutes after its page was left** (`REH-C1`): it costs neither a line nor a question. IB allows fifty open questions for history at a time: the oldest one out of sight ends first, well below that number.
2. **After a reconnect only the gap is asked for**, from the last candle Keel has; what is out of sight is asked when it comes into sight; the search for missed alerts goes first, does not share its place in the queue with candles nobody looks at, and is tried again at once when the connection or the history is back, not after minutes (`REH-X7`: some interruptions were looked through only 45 minutes later).
3. A replay reads the candles that are there, and the live series stay while today is replayed (`REH-T6`).
4. The hour of `EARLY` is asked once a trade date (`REH-C1`).
5. A share of the ceiling is kept for what is in front. When Keel itself is waiting, the place says so and for how long, never that IBKR does not answer (`REH-C1`, `REH-X7`).
6. At weekends and in the early hour the running candle comes from `EARLY`, with its opening and its volume whole (`REH-C18`).
7. A question for candles is answered from a series that another place holds already with the same symbol, size and hours and at least the same span, running or not; an open window never waits for the fifteen seconds of its own twin (`REH-R8`: `New Alert` opened from Trade waits up to fifteen seconds for the candles of the chart behind it).
8. The day strip asks for its candles once a day and symbol: answers that come after the page was left are kept, and the three questions for SPY are one (`REH-R9`). `Data Budget` says which candles its counter counts.
9. **The chart in front always has room** (`REH-T16`: after six minutes of looking around no chart opened any more): a change of symbol waits a third of a second before it asks, so that running through a list costs one question and not sixty; volume by price does not count with the candles; a reserve of the ceiling belongs to the chart in front alone. When it has to wait all the same, the note says that Keel waits, for which limit, and how many seconds.
10. Paging back asks only for the older candles; the running series stays open as it is, and the chart moves with the first swipe as soon as they are there (`REH-T19`).

- **Not yours:** sessions and shades of past days (`A101`), the candle under the price of the moment on Trade (`A91`), lines for quotes (`A97`).
- **Tests:** over the mock gateway: ten rounds through Charts, Trade and Portfolio within three minutes and ten short outages within five minutes, with the number of questions written down before and after; a new chart afterwards stands within two seconds.

### A101 The Hours of a Day That Is Over (`ui`, after `A82`)
From `REHEARSAL-1.md`, second half.

1. **The answer for regular hours gives the regular session and nothing else** (`REH-C2`, `REH-T1`, `REH-R4`): the trading hours of a past day come from the answer for all hours, or stay empty, so that the standard hours of `HOURS-SPEC.md` hold. After 8 PM the day that has just ended keeps its hours.
2. Candles that were kept as closed are named again when they are read, once, without a new question to IBKR; nothing is lost. Alerts, counts and previews with extended hours take them in.
3. Night, pre-market and after hours are shaded and named on past days: Trade, tiles, preview, replay. A fill of the evening is called After-hours the next day too.
4. **After the close, at the weekend and on a half day the sentence of an order names the session in which it works, with its day** (`REH-V5`, `REH-R6`): form, review, note, the line under `DAY`, for one contract and for strategies.
5. A replayed day that has reached its end keeps its last prices (`REH-C6`).
6. The lock screen shows the candles of the early hour and of the weekend, and the last price closes a candle only while that candle runs (`REH-C15`).
7. An option whose time is over is expired: chance 0 or 100 percent, no templates, no warning of today (`REH-V12`).
8. "Candles until" names the time when the day is today (`REH-T11`, `REH-X14`).

- **Not yours:** the questions for history (`A100`), the marks on prices (`A98`).
- **Tests:** over the mock gateway on a day that is over, after 8 PM, on Saturday, on December 24 after 1 PM; a kept file of the older version is read right.

### A102 Trade, the Gallery and the Day Strip After the Rehearsal (`ui`, after `A91`, `A98`)
From `REHEARSAL-1.md`, second half; look at each in the code first.

1. Whoever pages back sees the year on the daily chart and the day on a chart of minutes, on the axis and in the line of the pointer (`REH-T2`).
2. Moving averages are reckoned over all loaded candles and then cut to the shown ones (`REH-T3`).
3. The tags of cost and orders never lie over the last candles of the daily chart (`REH-T4`).
4. The countdown is right for every length of candle: from the start of the last candle and its length, cut at the end of the session; none above one day (`REH-T5`).
5. Symbols added one after the other: a Return that comes before the answer of IBKR waits as an entry of its own, the field is free at once (`REH-T7`).
6. The head of Trade keeps bid and ask in every session and at 960 points; the row does not change with the ticks (`REH-T8`, `REH-R18`). The buttons of a chosen position do not cover its numbers beside the docked preview.
7. **A halted stock is marked wherever its price stands large** (`REH-T12`, `REH-X25`): the head of Trade, the order window; the countdown of the candle stops, and the review says that trading is halted and that the order waits.
8. The gallery takes the list of the side bar with its order, options included (`REH-T13`); a line without a quote is coloured from its candles (`REH-T14`); Return works at once (`REH-T9`); a tile draws only candles of the day it shows (`REH-T10`).
9. The knob of the day strip can be pulled away from an event that lies under it (`REH-C20`). Marks are pushed apart to the left of Now and joined when they do not fit (`REH-R16`); the overnight session is not the brightest piece in light (`REH-R17`).
10. The total of a column is never cut (`REH-X13`, `REH-V22`).
11. The first visit of Charts opens a set that has something in it (`REH-C24`). VoiceOver hears what an empty chart says (`REH-C23`).
12. Words on the chart do not stand on each other: volume by price, names of the hours, days, extremes, tags, at 1024 points too (`REH-T17`). The date of a dividend is written in the language of the app (`REH-T18`). A replay of today says the right sentence about the book and shows no empty bid and ask in the head (`REH-T20`).
13. The mock refuses the order book when it refuses quotes (`REH-T15`), and its first candle has the volume of its share (`REH-T21`).

- **Tests:** one for each point; the real window for 5, 6, 8 and 9.

### A103 The Words of Alerts and Other Small Things (`ui`, after `A81`, `A90`, `A99`)
From `REHEARSAL-1.md`, second half; look at each in the code first.

1. The notice of macOS says what the alert is about; the neutral sentence is only for amounts of money (`REH-C3`).
2. A range that the price jumped across is told as that (`REH-C4`); headlines and halts have sentences of their own (`REH-C5`); a reminder names its stock (`REH-C14`); an alert that sounded on another day names the day (`REH-C16`); sign and amount stay on one line (`REH-R19`).
3. `New Alert` says before `Add Alert` that the condition is true already (`REH-C13`), and that nothing is watched before the chosen hours begin (`REH-R15`). For an option it shows the quote of the contract, and no number of a tick stands in a text (`REH-C22`). The preview names the day of the candle, not its trade date (`REH-C19`).
4. The filter of the page holds for the rows of positions too (`REH-C8`).
5. A bulletin of IBKR stands under the name of IBKR and says its sentence once; macOS tells it when Keel is behind other windows (`REH-C12`, `REH-X28`).
6. Alerts that are off are neither judged nor written to the log; `data/alerts.json` is written when something changed that has to last, and the last value seen at the end and every few minutes (`REH-C21`, `REH-R10`). The errors of market data have words of their own in the log. A day of running stays under the limit that the log sets itself.
7. History does not call the running day missing (`REH-R12`). Zero has the neutral colour everywhere (`REH-R13`). `Filled`, `Cancelled` and the realized profit of today speak of the same day, and name it when it is not today (`REH-R14`).
8. What `A81` left: the parts of a VoiceOver label are joined with the list separator of the language; a refused order says `Cost at the refusal`, not `Cost at the cancel`; `docs/dev/cards/build.py` no longer writes old words back into the two language files.

- **Tests:** one for each point; the real window for 3, 4 and 7, and in Chinese.

### A104 Options and Strategies, the Details (`ui`, after `A83`, `A84`, `A93`, `A97`, `A98`)
From `REHEARSAL-1.md`, second half; look at each in the code first.

1. **`What If` starts from the price of the market**: the volatility is solved from it, and the price after the change comes from the same model; an option of weeks is never worth 0.00 at five percent (`REH-R5`).
2. **Exercise names a sell order that still works on the same contracts, and what the option would bring if it were sold** (`REH-V14`); the row says that the exercise has been sent.
3. The preview of a working strategy order says its name and its legs, and compares its price with the price of the combination (`REH-V11`).
4. After sending, the builder is empty, with Undo (`REH-V21`); the note about cleared legs goes when a leg is added (`REH-V16`).
5. The order part of the builder stands at the foot and does not move with the legs (`REH-V28`).
6. Prices of legs in the step of the contract, option prices with two decimals (`REH-V17`, `REH-V26`).
7. The deepest point of the payoff and `Largest loss` are the same number (`REH-V18`).
8. The refusal of a sent order does not stand under `IB preview` (`REH-V27`). Columns that do not fit are named in the chooser (`REH-V20`). The words for an index offer no chain (`REH-V23`).
9. The mock: margins of spreads by their largest loss, options on a half day and at the weekend by their own hours (`REH-V29`, `REH-V31`).
10. **Closing or selling an option whose exercise was sent** has the line that a second exercise gets, to tick, as soon as both together are more than what is held (`JN3-C8`).

- **Tests:** one for each point; the real window for 2, 4 and 5.

### A105 Closing, and What Works Beside It (`core`, after `A87`, `A88`, `A95`)
From `reviews/READ-3.md`, the reading of the joined order code; each entry there has the way it happens, the place and the smallest repair. Look at each in the code first.

1. **Closing sees every order on the contract** (`JN3-C1`, `JN3-C5`), before all others. One function beside `Order.isOnShares` gives the side and the quantity that an order still has on a contract: a single order by its contract, a strategy by its legs. The review of a closing, the line about working orders, the comparison while the review is open, the foot of the preview and the cover that the strategy builder counts all ask it. A strategy of Keel with a leg on the option that is closed is named with its name and its legs and is cancelled first at a full close; at a part, and for one of another program, there is the line to tick. Closing shares leaves a strategy without a leg of these shares alone. Preview and review name the same orders.
2. **The closing order leaves only when every order that the review named is gone** (`JN3-C2`): stop and target of an entry that filled in part too. Else the review says which one is not.
3. **The position of now decides** (`JN3-C9`, `JN3-C-X1`, `JN3-S-X1`). The broker compares it before the first cancel and after the last. An order that was to be cancelled and has filled stops the closing until the position shows it. In the review of a new order, a change or a combination a changed position makes the warnings anew, takes back the ticks of the lines that changed and lets the waiting time of Confirm run again.
4. **A cancel that has left and has no answer** (`JN3-C3`, `JN3-C-X3`) is never told as one that could not be done. It is followed like any other cancel, and when such a stop ends, the entry at the bell needs action and says that the closing order was not sent and that the position has no stop. A stop that filled in part has its own words.
5. **No price, no order** (`JN3-S1`). `Close…` waits shortly for the first price. While a limit order has no limit there is no preview and no Confirm, and the review says why; the preview is asked when the limit comes. The broker refuses a limit order without a limit before anything is cancelled. A bid of zero has its own words.
6. `Close…` asks once more after its wait whether it may open (`JN3-S4`): not when Keel is locked, a review is being sent or another sheet has opened since. `openClosePositionReview` without a caller goes.

- **Tests:** one for each point over the mock gateway, for 1 with a strategy of Keel and one of another program, for 2 and 3 with the messages in both orders; the real window for 1, 3 and 5.

### A106 What Became of an Order, Said as It Was (`core`, after `A87`, `A88`, `A95`)
From `reviews/READ-3.md`; look at each in the code first.

1. **An exercise whose answer was lost** ends its review as unknown (`JN3-S2`): no second one from the same sheet, and the number of those already sent is always that of now. The text says when it will be known: after IBKR has worked on it in the evening.
2. **Stop and target are looked at when their entry has ended** (`JN3-C4`, `JN3-C-X2`): after a change of its size, after an answer that was lost, and when it ends with a part filled. Another size has its notice; a stop that went with the entry has one too. The question before such an entry is cancelled names its stop and target.
3. **A closing order that ends without a fill** is told with the stop that went for it (`JN3-C6`), at the bell too, also when its answer had been lost, and across a restart.
4. **A part that filled is named everywhere** (`JN3-C10`, `JN3-C-X4`): `400 of 600 filled` in the note after ten seconds, in the note about the end, at the bell and after Cancel All, which counts only after it has read the orders (`JN3-C7`). The price in the note has its own time (`JN3-S6`).
5. **Cancel All** asks again when an order has come since its question (`JN3-C11`); a question about orders does not come back after unlocking.
6. A parked change goes when IBKR shows that it is in force (`JN3-C12`).
7. An answer that was lost belongs to the review that sent it, not to its sentence (`JN3-S3`).
8. Selling shares that cover a sold call has a line with their number, to tick (`JN3-C-X5`).

- **Tests:** one for each point; the real window for 2, 4 and 5.

### A107 Alerts, Accounts and Outages, the Seams (`core`, after `A94`, `A99`, `A103`)
From `reviews/READ-3.md`; look at each in the code first.

1. **An alert that crossed its level while the Mac slept is told, also when the connection breaks on waking** (`JN3-A1`), when an account returns, when the outage ends outside the hours of the alert and over 8 PM.
2. **What Keel does not know it does not claim**: orders that the Gateway does not show are not "no working stop order" (`JN3-A2`); positions that have not come yet are not "closed" and not "none" (`JN3-A-X1`).
3. **The same outage goes on until a connection stands** (`JN3-A3`), and an open entry of an earlier run gets its end at the next start. Fills count from the loss, those of another account not at all (`JN3-A10`).
4. **What needs action is always kept in Keel and is as loud as a rejection** (`JN3-A4`), and it is told once (`JN3-A-X2`).
5. Alerts on positions of an account stay with that account in collective notices, and those that found no place in one are kept one by one (`JN3-A5`).
6. **Missed alerts**: hours that could not be asked for stay open (`JN3-A6`); another login is asked anew (`JN3-A7`); after more than ten trade dates the earlier part is looked up by days, or the entry says since when it looked (`JN3-A-X3`); an alert is told either as missed or by its sound (`JN3-A-X4`).
7. An alert without history shows its distance from the market as soon as there is a price; the remark goes into its help (`JN3-A8`).
8. The notice that excess liquidity is below zero ends when it is above zero again (`JN3-A9`).

- **Tests:** one for each point.

### A108 What a Preview Says, and What a Replay Knows (`core`, after `A89`, `A92`)
From `reviews/READ-3.md`, "One Thing Named by Two Steps"; each entry there has the way it happens, the place and the smallest repair. Look at each in the code first.

1. **The preview of a notice says what the notice says** (`JN3-W1`, `JN3-W3`): its large words, its title bar and its texts come from the same source as the bell and the page, in both languages. An order that never arrived, was cancelled or expired is never called placed.
2. **A level on its chart only where the notice tells of a price of this stock** (`JN3-W2`): never the premium of an option, a percentage or a volume.
3. **The notice that the margin is not met is Chinese in the Chinese app** (`JN3-W4`). A test goes over every text that `EngineText` reads back, so that a template that can never match is found.
4. **Words that are not Keel's stay letter for letter** (`JN3-W7`, `JN3-W-X4`): bulletins, reasons of IBKR, a note that a person typed, the name of a company.
5. **A replay of today knows the positions** (`JN3-W5`, `JN3-W9`): their quantities stand there without any price, what hangs on a missing price is a dash, and no figure of now stands under the clock of the replay.
6. A refused stop beside a working one (`JN3-W8`), the names of auction orders (`JN3-W14`), the first step of an order that never left (`JN3-W15`) in the preview of a notice and of an order.
7. **Alerts**: no breakeven without a premium (`JN3-W6`), no `usual 0` and no proposal from a result that is missing (`JN3-W12`).
8. **Exercise**: a buying power that IBKR has not sent is not named (`JN3-W10`), and `Show in Positions` leads there (`JN3-W11`).
9. The four texts of the table of positions that are English in the Chinese app (`JN3-W13`).
10. **Figures**: `unlimited` instead of a dash for day trades, a dash for an excess liquidity that did not come and for the parts of the margin outlook that did not come (`JN3-W-X1`, `JN3-W-X3`); a card says that the result has not come yet, not that the trade closed nothing (`JN3-W-X2`).

- **Tests:** one for each point; the real window for 1, 2 and 5, in both languages.

### A109 Orders, After the Proof by Hand (`core`, after `A104`, `A105`, `A106`)
From `reviews/PROOF-1.md`, "Closing, Changing, Cancelling, Sending"; each entry there has the steps, the place and the smallest repair. Look at each in the code first.

1. **A size that comes from a stop asks whether there is one** (`PRF-orders-5`): with `Risk $` and no stop there is no number of shares, no Review and no "Loss at the stop".
2. **Selling a held spread ends both legs** (`PRF-orders-3`): a bought leg that buys back a held short option counts as a closing one, in the gain and loss, the curve, the chance, the margin and the words of the builder, the review and the order's row.
3. **`Change Price...` leads to the price** (`PRF-orders-2`): the keyboard is in the limit price and its text is selected, from every place that opens a change for the price. A number with decimals typed into Quantity of whole contracts is never cut to a number of shares in silence.
4. **A stock that is halted** (`PRF-orders-1`): the order window and the review say that the order waits until trading goes on; when a stop is cancelled for the close, that line is to be ticked.
5. **Sold calls that lose the long call behind them** (`PRF-orders-4`) are named, as those that lose their shares are.
6. **A stop that is cancelled late** (`PRF-orders-8`): the open sheet, the page and the title at the bell say that the position stands without its stop, and Review Again is offered. An older note does not come back in its place.

- **Tests:** one for each point, over the mock where the fault was one of the whole way; a test that fails without the repair.

### A110 Candles, Hours, Replay and the Connection, After the Proof by Hand (`core`, after `A98`, `A99`, `A100`)
From `reviews/PROOF-1.md`, "The Connection" and "Candles and Hours", `reviews/READ-4.md`, and `GATEWAY-FACTS.md` (the outage of Dec 24): every find of weight 3 and 2, and those of weight 1 of these two parts that take a few lines.

1. **After an outage the candles in sight always go on** (`PRF-outage-1`), whichever pages were opened and closed while the connection was away, and for each page that comes into sight later. Work out all ways through `leaveBarsBehind`, `endKeptSeries`, `runsSinceTheOutage` and `askHistoryQuestionsAgain`, and prove them with one test that walks through them.
2. **At 9 PM the open charts go on** (`PRF-candles-10`): a line that ends with "no data" is asked for again until it runs; the same for the lines that feed alerts, at 4 AM, 9:30 AM, 4 PM, 8 PM and after the weekend.
3. **History that stays away.** The real Gateway came back with 1102 and named a history farm as not connected; for more than ten minutes no question for candles was answered. The two lists of farms in that text count as reports of the farms, as 2105 and 2106 do. While the farm is away nothing is asked but the trial of `A100`; every chart, tile, list and window says that IBKR's history does not answer and since when, none says "IB Gateway is not connected." or "did not answer in time"; a tile that has never had a candle says it too. When the farm is back, everything in sight is there within seconds. The mock can do the same: 1102 with a farm away, for as long as a test wants.
4. The time in "Candles until" is that of the last candle that came (`PRF-candles-1`); one candle for a month and a week (`-2`); "Done today" after 8 PM (`-3`); the averages have what they need from the first picture on (`-11`).
5. **A replay is of its moment** (`PRF-fates-2`, `-3`, `-4`, `-13`, `-14`, `PRF-candles-6`): net liquidation, working orders, the strategy panel, Facts and Activity.
6. **Running through a list with Facts or News open** asks for nothing of the symbols that are only passed (`JN4-L3`).

- **Tests:** one for each point, over the mock.

### A111 Words and Small Things, After the Proof by Hand (`ui`, after `A102`, `A103`, `A107`, `A108`)
From `reviews/PROOF-1.md`: "The Whole App in Chinese and in Light" and "What Nobody Had Tried" whole, except the finds that `A114` and `A115` name; from "What Became of an Order, Previews, History, Replay" `PRF-fates-1`, `-8`, `-10`, `-11`, `-15` to `-20`, `-22`, `-25` to `-28`; and `PRF-orders-6`, `-7`, `-16`, `-20`. Every find of weight 2, and those of weight 1 that take a few lines; the report names what was left and why.

- **Tests:** one for each point; the real window in Chinese where a text was cut or English.

### A112 One Market: IB Gateway (`core`, after `A62`, `A107`)
The owner, 2026-12-24, looking at Settings, Connection: "And take everything about the demo out of the settings; I see that Connection has a Demo." Keel is a client of IB Gateway and of nothing else. The simulated market stays in the code for tests, for pictures and for hidden copies; a person never comes into it.

1. **Settings, Connection** has no choice of a market and no word of a demo. It has `Host`, `Port`, `Client ID`, `Reconnect automatically`, one line about the connection, `View only in Keel`, then what IB Gateway says of itself and the group of the data, as they are now.
2. **Keel always opens with IB Gateway.** Nothing in a file and nothing in the window leads into the simulated market. It is opened by the parameters of a test, by `--snapshot`, and by a word in the environment that counts only beside `KEEL_HAND`, as the words of a rehearsal do; `docs/dev/hand/open.sh` gives it, and opens the same copies as before with the same words.
3. **`gateway.json` of an earlier Keel** is read whatever its `market` says: host, port, client number and `View only in Keel` count. A file without a market is written; `real.py` and `rehearse.py` of the hidden hand follow. Nothing that a person typed is lost.
4. **Without an address** the window opens at once with what Keel has itself (lists, imported trades, finished candles) and without a price. Nothing is tried and nothing is written as an attempt. The banner of `G04` says `Not connected.` and `Type the host and the port of your IB Gateway.`, with the one button `Connection Settings...`, which opens that pane with the keyboard in `Host`. `Reconnect` and the like are dimmed with this as their reason. The empty pages say what they say before a first connection.
5. **With the address complete Keel connects at once**, without being opened again. When one of the fields is changed while Keel is connected, the line says that Keel is still connected to the former address, and its button `Connect` ends this connection and begins the other one; the account follows the login as after every outage. `Takes effect when Keel opens again.` and the button that quits are gone from this pane, also for the client number.
6. **Reset Keel** ends in the state of point 4, reading only.
7. No sentence that a person can meet speaks of a demo market: the files for another Mac (`markets.import.alerts`, `markets.export.alerts`), the line at the first connection (`markets.alerts.*`), the help of the account, History. The alerts that somebody made in the simulated market of an earlier Keel stay in its folder and never sound with real prices (`H03` stays); nothing in the folder of a person is deleted.
8. `View only in Keel` is on until somebody turns it off, as now.

- **Tests:** the first start of a new person from the empty window to the first price over the mock gateway, with the keyboard only; each earlier form of `gateway.json`; host typed before port and port before host; an address changed while connected, and changed back; a wrong address, then the right one; Reset Keel; the switch `Reconnect automatically` off; that no file and no setting opens the simulated market; both languages. Every suite that chose the market in Settings is changed to the new pane, none is dropped without another in its place.

### A113 The Option Chain on a Real Gateway (`core`, after `A82`, `A97`, `A104`)
On the owner's paper Gateway the chain of AAPL stood on "Loading the option chain..." for 71 seconds and then said that IB Gateway had not answered in time. `GATEWAY-FACTS.md`, "The App Itself on the Paper Gateway", has what was measured: a question about a whole expiration can hang for more than a minute, and with it every question about the same stock's options; a question for one strike is answered in 2 seconds, dozens of them at once too.

1. **Keel never asks for the contracts of a whole expiration**, nowhere. The strikes come from the option parameters; which of them this expiration has is learnt with one question for each strike without a side, those in sight first, from the price outwards, then the others in groups while nothing more important waits. The lines of `A97` may be asked for with the description alone at the same time. Goal over a mock that answers as slowly as the real one: the rows around the price with their first prices within 4 seconds after an expiration is chosen, within 1 second when it was seen before.
2. **A strike that this expiration does not have is no row that one could click.** Until it is known the row shows that it is being looked up; it goes without the rows under the pointer or around the price jumping. The step between the strikes, the expected move, the templates of the builder and the keyboard count with the strikes that exist.
3. **What was learnt stays:** for the trade date, across pages, symbols and a new start (contract numbers and the strikes that do not exist). A strike that IBKR lists later is found on the next trade date.
4. **A question that hangs holds up nothing else.** An exact option (order window, preview, alert, position) is asked for by itself with a time limit of its own, asked again once, and said plainly when it does not come. Nothing about options holds up a stock.
5. **The mock answers as the Gateway did:** the union of the strikes in the parameters, 200 for a strike that the expiration does not have, the delays, a whole expiration that gives 60 contracts and then hangs, quotes by description.
6. From `reviews/PROOF-1.md`, "The Option Chain, Lines, Prices That Stand Still": every find of weight 3 and 2 (first `PRF-chain-1`: a preview must not show delayed prices as if they were of now) and those of weight 1 on the way; `PRF-fates-9`; `JN4-L5`, `JN4-L7`.

- **Tests:** each point over the mock with the real delays; the test of the time fails when somebody asks for a whole expiration again.

### A114 Orders, the Second Half (`core`, after `A109`)
From `reviews/PROOF-1.md` and `reviews/READ-4.md`. Look at each in the code first; `A109` works on other finds of the same files at the same time.

1. **Keel ends while it closes a position** (`PRF-orders-9`): the next start knows of it and says that the position stands without its stop; the question at quitting says what is really on its way.
2. **A market order with Extended hours says one thing** (`PRF-loose-7`), in the window and in the review: it fills in regular hours only (IBKR's notice 2109 says that it ignores the attribute), so it waits for 9:30 AM. The mock holds it until then.
3. **Closing without a bid or without prices** (`PRF-orders-12`, `-13`, `-15`): never a limit from a stale last price above the ask; a way on when no price will come; a warning from the last price that Keel knows.
4. **What is not known yet is not nothing** (`JN4-S2`, `JN4-O1`, `JN4-S1`): while the orders or the positions have not come after a connection, a closing order says so and does not go out on the old ones.
5. **IBKR away for a moment while a close waits for its cancels** (`PRF-orders-14`): the sheet can be left, and the banner goes with the outage.
6. **An order or an exercise that did not arrive** is a notice of macOS, a sound and an entry at the bell (`PRF-fates-5`, `-6`, `-12`, `-23`, `PRF-loose-9`).
7. The finds of weight 1 about orders: `PRF-orders-17`, `-18`, `-19`, `-21`, `PRF-fates-21`, `-24`, `PRF-loose-12`, `PRF-chinese-19`, `JN4-O2` to `JN4-O6`, `JN4-O-X1` to `JN4-O-X3`, `JN4-S4`, `JN4-S5`.

- **Tests:** one for each point, over the mock where the fault was one of the whole way.

### A115 What the Paper Gateway Showed (`core`, after `A92`, `A98`, `A107`)
From `GATEWAY-FACTS.md`, "The App Itself on the Paper Gateway", and the owner's word of 2026-12-24: "For amounts it is enough to show two decimals."

1. **Two decimals everywhere:** prices, changes, average prices, amounts, commissions, the midpoint, the tags and scales of the charts, the tape, the lists, the previews, the cards, the notices, the spoken words, what is copied. A price below one dollar keeps up to four. One place in the code decides it. Keel calculates with what IBKR sent, a field in which a price is typed takes what the contract's step allows, and a price that goes to IBKR is never rounded for show. Strikes, percentages, Greeks and rates (`0.005` for a share) are not amounts and stay.
2. **The line under the order book** names what is missing: only the exchanges behind `Need additional market data permissions`; those behind `Top:` give their best bid and ask, which is said in a few words. The mock sends the real text.
3. **The same headline stands once**, with the first of its feeds; opening it asks that feed.
4. **The strip has a price as soon as the Gateway has said one:** a last price of 0 without a time is none, and the close stands there with the tag of the closed market; a price that comes before Keel listens is not lost (`PRF-loose-5`); an index that was refused with 354 is asked for as delayed at once.
5. **Sizes are shares**, in every place, whole (`PRF-chinese-1`); the names of the exchanges in the book are not cut; prints that came before the first bid and ask have no mark; a volume before the open is not "0% of usual".
6. **No price at all for any symbol** is said once and plainly (`PRF-outage-10`).
7. From `reviews/READ-4.md`: `JN4-F1` to `JN4-F5`, `JN4-F-X1`, `JN4-L1`, `-L2`, `-L4`, `-L6`, `-L8`, `JN4-L-X1`, `-L-X2`, `JN4-S3`, `JN4-S-X1`, `-S-X2`.

- **Tests:** one for each point; for point 1 a test that walks through the formats, and one that looks at the pages for a third decimal.

### A116 What the Paper Gateway Showed, the Second List (`ui`, after `A110`, `A111`, `A113`, `A114`, `A115`)
Seen by the coordinator on the owner's paper Gateway in the morning of 2026-12-24, with the finished states of `A113` and `A115`. `GATEWAY-FACTS.md` has what the Gateway sends.

1. **Last is the last trade.** The column Last of Positions, the big price in the preview of a position and every other place that says Last showed the price that IBKR values the position at, 13 cents beside the last trade that the list next to it had. As soon as a quote is there they show the last trade; value and P&L stay IBKR's own. IBKR's price stands there without a quote, and for an option whose last trade is of an earlier day. The prototype calls that price "mark" in the preview: so does Keel where it shows it.
2. **A stock that has not traded today** (an OTC stock at 7:38 AM ET: no tick 4, bid and ask -1.00, volume 0, only the close in tick 9). Keel wrote a dash with "0.00 0.00%" and an arrow. The price of the last close stands there, named as the close, with a dash for the change: in the head of Trade, in lists, tiles, search rows, previews, the head of the option chain and the strip. A change is never written without a price, and never with an arrow while it is unknown.
3. **The tag of an index.** VIX said Closed and moved all the same: its value changes from 3:15 AM ET on. An index whose value moves outside regular hours is Delayed (or has no tag when it is live); one that stands still keeps Closed.
4. **The margin outlook without an option in the account** said "After the options expiring Upcoming expiry" with 0.00, because IBKR sends zeros. Without an expiring option that part is not there, and "Upcoming expiry" is never a word in a sentence.
5. **The line under the order book:** `SMART` is no exchange and is left out; in Chinese the venues are joined with the mark of the language, as in the line above it (`Localizer.list`).
6. **Prints of a stock that is opened again** stood directly above those of six minutes ago. The gap between them is marked with its two times, in the way the list already marks a break, and nothing is said when no print is missing.
7. **The restart of IB Gateway is a daily one**, at the time the person has chosen there (the owner's is at 9:00 AM ET). No text calls it nightly any more, in both languages; notices that an earlier Keel has stored are still read back and shown in Chinese (`NoticeSource.swift`).
8. **The order window says "Loading the order book..."** while the book has not come, as the page Trade does, and no dashes for a moment.
9. **A closing order is never impossible because of a silent list** (`IBBroker+ListsFirst.swift`, `A114`). IBKR's list of open orders came within three seconds of every login on the paper Gateway. When it has not come after ten seconds the review says so in a line that must be ticked: Keel does not know whether another order for this position still works, and one that fills as well would open a position the other way. With the tick the order goes out; without it nothing changes from `A114`. The same for an exercise.
10. **On a one-hour chart the label of the highest price** can lie over the date at the top. It stands beside or below it.

- **Tests:** one for each point, over the mock where the broker takes part; the real window in Chinese for 2, 4, 5 and 6. The opened app over the mock gateway for 1, 2, 6 and 9.

### A117 What the Steps Left Open: Charts, Cards, the Chain and the Banner (`ui`, after `A110`, `A111`, `A113`)
Finds of `docs/dev/reviews/PROOF-1.md` that no step has repaired; their steps, places and repairs stand there under the ids named here. Look first whether a later step has taken one along.

1. **The small chart of the order window** (`chinese-24`, `orders-20`): the labels of the highest and lowest price lie on the tag of the order, on a line or on each other. A label goes to the free side of its mark and is left out without room; the note about option prices has a place of its own.
2. **Cards.** The preview fits above its note at 960 by 600 (`chinese-15`). A card about more than one trade has no first and last day under trades and commission (`chinese-20`; the coordinator changes the design). The card about Today draws the line of the day when Keel knows its points, and otherwise the case without a curve (`loose-13`). The ring of the chosen style is whole in the right column (`loose-17`).
3. **The option chain.** Closed stands in the head of the order window and of the review of an option too (`chain-3`). A click on an adjusted contract says why it is no leg (`chain-9`). No heading of a review stays English in Chinese (`chain-10`). The buying power of a debit strategy goes with its net price (`chain-11`). The row of expiries does not jump when IV and the marks of the earnings come (`chain-19`).
4. **The connection, said once and right.** From the outage to "Reconnected" the page does not jump twice (`chain-14`). The text of the banner takes a second line, or leaves the number of the attempt out first (`outage-5`). While only IBKR's servers are away nothing says that IB Gateway is not connected: the book, the review, the command palette, the preview (`chain-16`). The day strip does not say Live beside a stock without a price, says Not connected and not Frozen before the first price, and Latest is not there beside a price that stands still; a list without rows has no line about frozen prices (`chain-15`, `outage-7`). The lock screen says in a word that its price stands still (`chain-17`).
5. **Words, letters and keys.** One way to write dollars, and no line breaks before AM, PM and ET (`chinese-25`). After an import the keyboard is back on the page (`chinese-27`). With large text at 960 points and the docked preview no figure of Positions is cut, and the selected row is in sight (`loose-1`). The marks of a new day in a chart are in the language of the app and stand on the left side of their line at the right edge (`candles-7`). The names of the chart patterns write prices like everything else (`ChartOverlays.swift`, two places with four decimals).

- **Tests:** one for each point, in the real window where it is about a place or a width. Pictures of the order window, a card, the chain and the lock screen beside the prototype, light and dark, both languages.

### A118 What the Steps Left Open: Orders, Questions and the Mock (`core`, after `A109`, `A110`, `A114`, `A115`)
From the last parts of the reports `A105.md`, `A106.md`, `A109.md`, `A110.md`, `A113.md`, `A114.md` and `A115.md`.

1. **Sold calls and the long calls beside them.** A new sold call is covered by a held long call of the same stock that expires on the same day or later, up to its number: the review does not call it naked, and names what covers it and the largest loss when the long strike is higher. Exercising a long call, letting it lapse or selling it says which sold calls stand without it afterwards (`A109` does it for a sale).
2. **An order of several legs** has a line about working orders on its legs, as an order for one contract has. A closing strategy keeps its name after it has filled.
3. **What a sheet says while time passes.** After a cancel that came too late it does not say "Working now". The note about a closing order that waits names a halt. A notice about an exercise whose answer was lost leads to the page that its button names.
4. **One key for a position.** `OrdersOnTheirWay.swift`, `ClosingAtTheMarket.tellClosingWaits` and `PartsOfAnotherSize.swift` compare `contract.id`; everything about a holding goes by `Contract.holdingKey`.
5. **Change an order.** The window asks for the facts of its contract when it opens, so that the step of its price is the real one at the first key. The second wait for the hours (`SCHEDULE`) does not hold the other facts back.
6. **The first questions go out in their order.** Every line has a task of its own, so a strike can be asked for before the stock of the page (`PlacesInTheHubTests`, "The page, the strip and the legs keep their lines", fails now and then for this reason). One place sends them, the highest place first.
7. **The lock screen builds the newest candle from the same series as Trade** (`outage-8`).
8. **The log.** A round of one-time quotes of an idle chain is one line (`chain-18`: 127 KB a minute).
9. **The mock** (`chinese-28`, `loose-18`, `candles-9`, `candles-12`): the best venues are those of its own book; a spread needs its largest loss as margin; after the close and on a closed day the last price is the last trade of its own history, and no live price comes; `two` together with `orders` lets the two invented accounts in.
10. **Tests that are missing:** the store's side of `F2` with `F-X1`, `F3`, `F5`, `L2`, `L-X1`, `L6`, `L8`, `S-X1` of `READ-4.md`; the whole way of the question after 1102 with fills that came meanwhile; a second Cancel All on the parts of an entry.

- **Tests:** one for each point, over the mock where the broker takes part. The opened app over the mock gateway for 1, 2, 3 and 5.

### A119 The Chart Moves with the Fingers (`ui`, after `A110`, `A111`, `A115`)
The owner used the chart on 2026-12-24 and asked for three things: dragging and the wheel should be as in Tape; what are the dashed lines; is a time on the axis the beginning or the end of its candle. Their log and the code say what is wrong: (a) `ChartInteraction.handleScroll` zooms by 1.04 to the power of every point, about 26 times what Tape does (15 candles became 168 in a second and a half); (b) everything moves by whole candles (`applyZoomFactor`, `.panOrClick`, `ChartSwipe.bars`), so with 15 candles in view one step is 50 points; (c) at the outer limit the interaction asks for more candles than the frame can draw (722 against 542, `minStep` in `ChartFrame.swift`), and the picture jumps between the two at every event; (d) every event writes two lines into the log. The rules below are those of Tape, read there and written down here; nothing is copied from it, and nobody needs to look there.

1. **The part in view is continuous.** It is the moment of the candle at the right edge with a fraction of a candle, and the number of candles as a real number. Older candles that arrive in front and a new candle behind do not move a chart that was moved; a chart that follows the newest candle goes on following it. `ChartFrame` takes fractional bounds; the first and the last candle may be cut by the edge of the plot. Bodies and wicks still lie on whole device pixels, and no body changes its width while the chart moves. What is stored of a view (`ChartViewedPart`) reads what older versions wrote.
2. **Dragging** follows the pointer point by point and begins after 5 points; a click stays a click. A drag that starts sideways stays sideways. One that starts up or down also moves the prices, within the room that a zoom of the prices has left. Lines, tags, rulers and the menu keep what they do today.
3. **Two fingers and the wheel.** Up and down zoom about the pointer: the number of candles times exp(-deltaY x 0.0015) for each point, with AppKit's sign (up = in); a notch of a wheel without precise deltas counts 40 points. Sideways, and Shift with the wheel, move the chart point by point, the momentum of the trackpad included. A gesture that began sideways stays sideways and the other way round (`ChartSwipe` knows the rule). Pinching follows the fingers. What a gesture up or down does over a tile of Charts when the page can scroll stays as it is.
4. **The axes.** Over the axis of time the wheel zooms about the pointer and a drag along it changes the width: exp(-dx x 0.006); a double click gives back the automatic width. Over the axis of prices the wheel and a drag up or down zoom the prices: exp(dy x 0.006); no candle in view is ever cut: the prices are never tighter than the fit. A double click fits them again, and so does a small button Auto under that axis which stands there only while they are not fitted.
5. **Past the newest candle** there is empty room with its times on the axis and at the pointer, until one candle is left at the left edge. There is nothing before the oldest candle. Older candles are asked for when the view comes within one screen of the oldest.
6. **One limit.** From 5 candles to all that are loaded, at least one point for a candle. The frame says the limit and the interaction asks it; at the limit further events change nothing. A candle narrower than 3 points is a line from its low to its high.
7. **Back to the newest:** a double click on the plot of Trade and of a window of its own gives the newest candles, the automatic width and the fitted prices. On a tile the double click still opens the chart. The commands Zoom In and Zoom Out and the keys + and - change the number of candles by a quarter; the arrow keys keep their meaning.
8. **It costs little.** At most one drawing for a frame of the display. The store hears of the part in view when the gesture rests or when older candles are needed, and the log has one line for a gesture (first and last range), not one for an event.
9. **New trade dates** are a quiet solid hairline in the colour of the grid, on the left edge of their first candle, and only where a trade date is at least 90 points wide. Narrower: only the first trade date of a week, then of a month, by the same measure. The name of the day stands at the line on the axis. Dashes belong to the pointer and to prices. The lock screen follows the same rule.
10. **Times of the axis.** For candles shorter than a day a label stands under the left edge of the candle that begins at that time. The pointer's tag and the line above the chart say the whole span: "Fri, Dec 4 · 3:45–4:00 PM ET", with both halves of the day where it passes noon ("11:30 AM–12:30 PM"); a session boundary, midnight or an early close cuts it short; a candle of one minute has one time. VoiceOver says the span too. Days and longer stay under the middle. In the prototype: `barEnd` and the ticks of `keel-chart.js`, `spanOf` in `chart.js`. Both languages.
11. **The same everywhere:** Trade, windows of their own, tiles, the chart of the order window, of the preview and of an alert, the lock screen.
12. **Finds of `docs/dev/reviews/PROOF-2.md` at the same places:** `trade-3`, `trade-11`, `trade-12`, `trade-13`, `trade-14`.

- **Tests:** through the real window, with 15, 100 and 500 candles in view: a drag of 1 point moves a given candle by 1 point; 40 events of 1 point are one of 40; a zoom keeps the candle under the pointer within a point; at both limits fifty more events change nothing; older candles in front and a new one behind leave a moved chart where it is, to a hundredth of a candle; labels and spans at 9:30, at 4 PM, at 8 PM and on a half day; day lines on 5m, 15m, 1h and 4h; one line in the log for a gesture. Pictures of the chart beside the prototype, light and dark, both languages. The hidden hand: scroll, drag and pinch on Trade, on a tile and in the order window.

### A120 Settings Say What Is, a Card Asks Where It Goes (`ui`, after `A111`, `A112`, `A115`)
The owner on 2026-12-24, with pictures of their Keel: the field for a symbol of the market strip offers nothing to choose from; typing an address and a port and then pressing Return is not friendly, a button Connect belongs there; the rows about subscriptions are odd for an account that has subscriptions; Save of a card should let them choose the folder. The prototype has all four (`design/mockup-src`: the parts `locklist`, `settings`, `cards`); what follows says what it does.

1. **One search for a symbol, everywhere.** The market strip gets a button "Add…" behind its chips instead of the field. It opens the search popover of the lock screen's list, with a head "Suggested" before anything is typed (strip: SPX, NDX, RUT, VIX, SPY, QQQ, IWM, DIA that are not there yet, then the held stocks; lock screen: held stocks and the person's lists). A row has the symbol, the name and what it is (Index, ETF, or the exchange); what is there already is dimmed with "On the strip" or "In the list". Arrow keys, Return, a click; the popover stays open for the next one; Esc closes it and the button has the keyboard. With 8 symbols the button is dimmed and says why; without a connection too. The other field that takes a symbol blindly, the price condition of an order (`OrderConditionsPopover.swift`), offers the same matches. Dragging the chips stays.
2. **Connection.** First group "IB Gateway": Host, Port and one row that is always there. At its left the state (not connected with what to type; connecting to where; signed in to which kind of account; still connected to the former address; not connected since when), at its right the button Connect in the accent colour, dimmed with its reason while host or port is missing, or a green dot with "Connected" when what stands in the fields is what Keel is connected to. The button takes what stands in a field that still has the keyboard. Return in Port presses it; Return in Host goes to Port when that is empty. Leaving a field never connects. Placeholders 127.0.0.1 and 4002. Without an address the pane opens with the keyboard in Host. No button to disconnect. Second group "How Keel Connects": reconnect automatically, view only, client ID. Then what Keel reads from IB Gateway. `connectToTypedAddress` has to serve the first connection as well.
3. **Market data.** The rows about subscriptions leave Connection. Data Budget gets a first group "Your Market Data" with what IBKR has really answered since Keel connected: US stocks and ETFs, US options (OPRA) (before the first chain: "Not asked yet: open an option chain."), indexes (for example "Delayed 15–20 min" with "SPX, NDX, RUT and VIX: no subscription."), the order book (the venues whose depth came, and which have none). The meter of the depth lines names the books that are open and what a further one closes. Nothing there speaks of a subscription that nobody has asked IBKR about.
4. **A card asks where it goes.** Save… (and Return) opens the save panel of the system every time, with the name filled in; macOS remembers the last folder, the first time it is Pictures. Cancel leaves nothing behind and says nothing. Afterwards a line that cannot be overlooked: "Saved in “folder”.", in the colour of the text; while the picture is drawn "Saving…". Texts that no longer appear go.

- **Tests:** in the real window, by keyboard and by pointer, both languages: adding three symbols in a row, a full strip, no connection; Connect with a field that still has the keyboard, a wrong port and then the right one, the first connection over the mock; the market data rows with live, delayed and unasked kinds; a card saved to a folder, one cancelled (the panel behind a closure; no file outside of the test's folder). Pictures of the panes beside the prototype, light and dark, both languages. The opened app over the mock gateway for all four.

### A121 What the Testers Found: Alerts, the Mock and the First Hours at the Paper Gateway (`core`, after `A110`, `A111`, `A114`, `A115`)
Finds of `docs/dev/reviews/PROOF-2.md` under the ids named here, with their steps, places and repairs.

1. **Alerts told once and nowhere lost:** `alerts-1`, `alerts-2`, `alerts-9`, `alerts-11`.
2. **What an alert says:** `alerts-3`, `alerts-4`, `alerts-5`, `alerts-6`, `alerts-7`, `alerts-8`, `alerts-10`, `alerts-14`, `alerts-15`.
3. **The mock:** `alerts-12`, `trade-18`, `trade-19`, and `docs/dev/hand/prepare.sh` builds the mock program `KeelRehearsal` from the same source as the app it prepares, or says that it could not (`strategies-11`, `trade-17`, `alerts-13`).
4. **The first hours of the owner at the paper Gateway.** The builder of strategies asks IBKR for a preview when the clicks have rested for 0.3 s, not at each of them (six in one second were counted); the first preview after a template comes at once. `reqSmartComponents` is not asked for the exchange map of an option: the Gateway refuses it. The line "gateway lost" in the log has the code of the system's error. Notice 2188 ("Up-to-the-second historical data requires additional subscription for the API.") came for the candles of the four indexes only, whose quotes are delayed too: candles that came with it are marked Delayed wherever a delayed quote is.
5. **A question that is not needed is not asked:** the short view of `ANT@EARLY` and the like ("HMDS query returned no data") is taken as an empty answer without a word.

- **Tests:** one for each point, over the mock where the broker takes part. The opened app over the mock gateway for 1, 2 and the builder.

### A122 What the Testers Found: Trade, the Gallery and Strategies (`ui`, after `A109`, `A111`, `A113`, `A115`)
Finds of `docs/dev/reviews/PROOF-2.md` under the ids named here, with their steps, places and repairs.

1. **The stock with the ring is the stock the keys act on** (`trade-1`, weight 3): as soon as the gallery draws a ring it has selected that tile; without a tile of the current symbol there is no ring. With the gallery open, a search, Return and a double click on a row show the chosen stock (`trade-2`).
2. **States of a price are said at every place:** `trade-4`, `trade-5`, `trade-7`, `trade-16`, `strategies-4`, `trade-8`.
3. **Heads, buttons and lines that jump or lie on each other:** `trade-6`, `trade-9`, `trade-10`, `strategies-2`, `strategies-7`, `strategies-10`.
4. **Strategies:** `strategies-3`, `strategies-5`, `strategies-6`, `strategies-8`, `strategies-9`. In a replay the head of Time & sales does not speak of the book (`trade-15`).

- **Tests:** one for each point, in the real window where it is about a place, a width or a key. Pictures of the gallery, the builder and the preview beside the prototype, light and dark. The opened app over the mock gateway for 1 and 4.

### A123 The Columns of the Positions Are Tape's, and One of Keel's Own (`ui`, after `A110`, `A116`, `A117`)
The owner, 2026-12-24: the table has many columns less than Tape's, the names should agree with Tape's, the date of the earnings is useful, "Maint. margin (Keel estimate)" is a long-winded name, and Diluted cost stays because it was asked for on purpose. The prototype has all of it: `design/mockup-src/app/parts/portfolio.js` (the table of columns with id, group, name, help, width, format and order; `portfolio.html` and `portfolio.css` for the chooser). Take names, helps, groups, order, widths and formats from there, word for word; what follows is what the prototype cannot show. Nobody needs to look into Tape.

1. **The columns.** 114 in nine groups: *Position:* Symbol, Name, Type, Position, Avg cost, Diluted cost, Cost basis, Price, Value, % of net liq, Day P&L, Day P&L %, Unrl. P&L, Unrl. P&L %, Realized P&L. *Quote:* Last, Change, Change %, Chg. since open, Chg. since open %, Last size, Last time, Last exch, Bid, Ask, Bid size, Ask size, Bid exch, Ask exch, Mid, Spread, Open, High, Low, Day range, Prev close, Volume, VWAP, Last RTH, Halted, Data. *Dividends & earnings:* Earnings, Next div. date, Next div., Div. next 12m, Div. past 12m, Div. yield. *Statistics:* 52w, 26w and 13w high and low, Avg volume, IV 30d, HV 30d, IV/HV, Call volume, Put volume, Put/call vol., Call OI, Put OI, Put/call OI, Avg opt. volume, Trades, Trades/min, Volume/min, Vol 3m, 5m and 10m, Auction price, Auction volume, Imbalance, Reg. imbalance. *Risk:* Beta, Beta-weighted delta, Position delta, gamma, theta and vega, Maint. margin. *Short selling:* Shortable, Shortable shares, Borrow fee. *Options:* Underlying, Expiry, Strike, C/P, Days to last trade, IV, Delta, Gamma, Theta, Vega, Und. price, Model price, PV dividends, OI, Mult., Last trade. *ETF:* NAV, NAV high, NAV low. *Contract:* Exchange, Class, Local symbol, Con ID, Industry, Category, Subcategory, Stock type, Min tick, Trading hours, Regular hours. That Keel worked a figure out itself (Beta, the risk group, Diluted cost) stands in the help of its head and nowhere else.
2. **The start.** Symbol, Position, Avg cost, Diluted cost, Last, Day P&L, Unrl. P&L, Value, % of net liq, Earnings. While a person has chosen nothing and the room is short, first Earnings and then Diluted cost stay away; a choice of a person is never changed, also not by this step: whoever has a saved set keeps exactly that set, under the new names. Old ids stay valid.
3. **What a cell says.** Empty where the column has no meaning for this position (a strike for a stock, NAV for anything but an ETF); "–" where IBKR has not sent the value; never a zero that nobody sent. Prices and amounts with two decimals (below one dollar up to four), greeks and ratios as in the prototype. Earnings reads "Feb 24 · 82 d": the date of Keel's reading of IBKR's calendar (`A92`), a day that is only an estimate says so in its help.
4. **Where the values come from.** Price is IBKR's own valuation price, Last the last trade (`A116` keeps the two apart). Value and Unrl. P&L come from `reqPnLSingle`, else from the portfolio update; Realized P&L stays the sum of today's closing trades (`ANSWERS.md` forbids that field of `reqPnLSingle`); Day P&L only from `reqPnLSingle`. Change is last less previous close, since open last less today's open; Unrl. P&L % is against the amount of the cost basis; Day P&L % against yesterday's value (Value less Day P&L); Div. yield the next twelve months' dividends by the price; Put/call is puts by calls; IV/HV tick 24 by tick 58; Mid and Spread only from a quote whose ask is not below its bid; Days to last trade counts days of the calendar in New York; the open interest of an option is tick 27 or 28 (generic 101), its other figures tick 13. Statistics, short selling, dividends and NAV need generic ticks: they are asked for on the line that the position has anyway, once, when the first column that needs them is shown, only for positions they can apply to; hiding a column asks for nothing, and no column ever takes a line of its own. A borrow fee is asked for only while its column is shown (`A111`). Look into `docs/dev/GATEWAY-FACTS.md` for what the paper Gateway really sent.
5. **The chooser** as in the prototype: 600 wide; on the left "Shown, in order" (drag, ×), on the right the field "Find a column" that has the focus and searches names and helps (Return adds the first hit; "… is shown already.", "No column with this name.", "Every column is shown."), below it the groups; Reset to Default and Done. The arrow keys and VoiceOver reach every column.
6. **It stays quick.** Only the columns that are shown are worked out, only the cells that changed are drawn: with all 114 shown and forty positions a second of quotes costs at most a tenth of one core in a release build (measure it, say the number).

- **Tests:** the table of columns against the prototype's (id, group, name, order, start); every formula with invented figures and with a value missing; a saved set of the old version; the start set in a narrow and a wide window; the generic ticks that leave Keel when a column is shown and hidden (mock gateway); the chooser by keyboard; every name in both languages fits its head. Pictures of the table (start set, all groups, options), the chooser with and without a search, light and dark, beside the prototype.

### A124 What Keel Has to Say Comes out of the Bell and Goes by Itself (`ui`, after `A116`, `A117`, `A119`, `A120`, `A122`)
The owner, 2026-12-24: the line at the top of a page has to be closed by hand every time, a nuisance; one that appears at the top and goes by itself is welcome if it is designed well; the long bar is odd; in Settings none at all; and Undo goes away everywhere. The prototype has all of it: `design/mockup-src/app/parts/notice.js`, `notice.css`, `notice.html`; its head comment, `told()` and `lasting()` are the rules.

1. **The capsule.** The round well of the bell grows to the left into a capsule of the toolbar's height and goes back into it: a round icon, a head (12, semibold) and a quieter second line (11), or one text over at most two lines; at most one plain button; no cross. It takes the free room between the search field and the bell and never more: 268 at the most in the ordinary window, up to 400 in a wide one; it covers no price and moves nothing on the page. The bell swings once. With Reduce Motion it fades. It stays 4.5 s, a good news 5.5 s, one with a button 7 s, a warning 9 s, an error 12 s; the pointer over it holds it, 1.8 s after it has left it goes. One at a time: up to three wait, each stands at least 1.9 s (a warning or error 4 s), and a newer word about the same order takes the place of the older one. A click opens what it speaks about (Orders, Filled, the connection). VoiceOver speaks each one, warnings and errors at once.
2. **What is told:** orders (sent, partly filled, filled, changed, cancel requested, cancelled, rejected, and what Keel did by itself), an alert added or changed, a symbol that went into a list that is not in sight, a draft that was kept, the result of an import, a warning or error that cannot be seen where it happened, and once per start "Space shows a preview / of the selected row, with its chart". **What is not told:** what the person did and can see: anything in Settings, columns, sorting, moving, renaming, removing, deleting, clearing, discarding, turning an alert on or off, templates of strategies.
3. **The connection.** The banner above the pages is gone. While there is no connection the capsule stays out and says so in two short lines with Reconnect ("Not connected / since 1:52 PM · attempt 2"); it does not wait for a hint; then "Connected again" with what was caught up. Go through every case of `connectionBanners` and give each a head of at most 34 characters and one short second line in both languages; what is longer goes into the entry at the bell and to the place in Settings, Connection, that can mend it. View only is a small tag beside PAPER (`parts/login.js`, `login.css`), not a message.
4. **Nothing gets lost by going.** A warning or an error that goes by itself also stands at the bell or, visibly, at the row it speaks about: go through every place that posts one (`postNote`, `noteText:`; about a hundred) and write the list into the report. A refusal of a field in Settings stands at that field. A sheet keeps one quiet line at its own foot, without a box and a button, and it goes by itself as well. While the screen is locked nothing comes out.
5. **No Undo.** No button, line, tip or sentence offers it any more ("(with Undo)", "Undo brings both back.", "You can undo it.", the line in Manage Lists after a deletion, the button after an import). The stack itself and Undo and Redo in the menu Edit with Command-Z stay, named as today. The text line of the lists' and alerts' own deletions goes with it.
6. The rows that the lines at the top took are given to the page; `KeelNoteBarView` and the banner's view go when nobody uses them any more.

- **Tests:** the queue, the times and the replacing with a clock of the test's own; what is told and what is not, one test for each kind in 2; every banner case in both languages within its length; each posted warning reaches the bell or its row; no visible text of the app but the menu Edit contains Undo (a test over both language files with its list of allowed keys); the capsule in a narrow, ordinary and wide window, in light and dark, with Reduce Motion, spoken; the opened app over the mock gateway: an order sent, filled and rejected, the connection cut and back, a list deleted, a setting changed. `user.notes(…)` of the tests reads what was told.

### A125 Close Is Said of Positions Only; a Black That Is Black; a Fold That Moves as One; Hours with Names (`ui`, after `A116`, `A117`, `A118`)
Four things the owner said on 2026-12-24 while using the app (`docs/DECISIONS.md`, 9:42 to 10:35 AM). The prototype has the first, second and fourth: `design/mockup-src/inc/r13/panel-bar.html`, `panel.css` (`.x-ctl`), `panel-cmds.html`, `design/mockup-src/app/parts/ticket.*`, `review.js`, `hours.*`.

1. **The word.** Close is said of positions only, in every visible text, tip and spoken label of both languages. `portfolio.action.close` on a row stays, "Close Window" in the menu File stays, the preview's command reads Close Position… (its More is an ellipsis icon, so that the row fits in 520). What changes: `menu.item.closeQuickLook` Hide Quick Look; `a11y.quickLookCloseHelp` and `peek.fact.t.closePreview` Hide the preview; `portfolio.columnsWhatIfBlocked` "What If uses its own columns. End What If to choose columns."; `portfolio.whatif.close` Done, `portfolio.whatif.tip.close` End What If (Esc); `mac.import.close` Done; `alertwin.cancel.tip` Leave without adding (Esc); `notifications.risk.closeRoll` and `closeExercise` "Expiry {day}. Close the position, …"; `notifications.text.riskGuide` "… close the position, …"; `notifications.text.noLineBody` "Show fewer charts or free a line …"; `settings.budget.depth.help` "One more book takes the place of the one you looked at least recently."; `portfolio.quickLookHint` and `peek.hint.firstUse` "… Esc hides the preview."; `chartsPage.backTip` Show this set on the Charts page; `gateway.problem.clientNumberInUse` (two) "Quit it, or …"; `shortcuts.pointer.escape` Cancel, leave or unpin; `shortcuts.lists.quickLook` Show or hide Quick Look. A test goes over both language files: a text that says Close (in Chinese the word for shutting) without speaking of a position, an order, a market or a price must stand on its short list of exceptions.
2. **The button.** The preview (docked and floating), the order window (also while it shows the review) and Make Card get the button that the system's own preview panel has: at the top left a round grey disc with a cross, always visible, no word, no tooltip. It is an `NSButton` without border with the system's symbol `xmark.circle.fill` (about 15 points, secondary label colour, stronger under the pointer and when pressed, an area of at least 28 by 28 to hit), spoken as "Close this panel"; Esc works as before. The drawing of a red window button in `PeekHeaderAndTabsView` goes, and so do the word Close at the foot of the order window (Clear and Review… stay; Discard Change stays for the change of a working order) and the cross of `MakeCardSheet` at its right. In the review the button leaves the review and the window, and the draft is kept, as Esc does. Settings, Keyboard Shortcuts, About and the chart windows are windows of the system and keep its buttons.
3. **The colours.** Dark: ground 1E1E20 becomes **16161C**, side bar 18181A 101015, cards 252528 1E1E25, sunk 2E2E32 27272F, line 38383D 32323B, chart grid 29292D 212129, accent soft 253145 1D2A40, selection 2A3A55 233352, green soft 263C31 1B342A, red soft 442E2E 3C252A, warning soft 40362B 382D22, tips 3A3A3E 32323A, edge 242426 1C1C23. Light: ground F5F5F7 becomes **F4F6F4**, side bar ECECEE EAEDEA, cards stay FFFFFF, sunk EBEBEE E9ECE9, line DEDEE3 DCE0DC, chart grid ECECEF E9EDE9, tips F2F2F4 F1F3F1. Glass and what stands in for it with Reduce Transparency follow: dark 48484F, 1D1D24, 3E3E45 (opaque 34343C, 1D1D24, 2B2B33), light F8FAF8, EBEEEB, F6F8F6 (opaque FBFCFB, EAEDEA, F6F8F6). Text, accent, green, red and warning keep theirs. No ground of the old greys stays anywhere: chart, lock screen, order book, sheets, the pictures of the appearance in Settings, the window before its first drawing. The contrast tests hold: on the dark ground text 14.5, muted 6.6, accent 7.7, green 8.2, red 6.5; on the light one 15.5, 4.9, 4.8, 4.3 (large figures), 5.0.
4. **The fold.** The button beside Live on Trade folds the lower half. Today the chart, its toolbar's readout and its drawing jump to the new height at once (`TradePageViewController.layoutRegions`) and only the replay bar and the lower half glide (`PageMotion`). From now on one height moves: over the same 0.2 s, eased, the chart's height goes from the old to the new value, and the canvas, the bar and the lower half are laid out from it at every frame, so that the lower edge of the chart, the bar and the upper edge of the lower half are the same line at every moment; the chart is really drawn at each height, not stretched as a picture. A second click on the way turns round from where it stands; resizing the window ends it. No motion with Reduce Motion and in a window nobody sees. Then go through every other place where something folds or a page makes room (the replay bar's own small form, the side bar, the docked preview beside the table, More from IB in the order window, the groups of Today) and hold them to the same rule: either everything moves together or everything changes at once. Write the list into the report.
5. **The hours.** The large bar of trading hours (`FormHoursRadioRowView`, `FormHoursHeaderView`, `SymbolFactsAndHoursView`) as `design/docs/HOURS-SPEC.md` now says it under "The coverage bar" and "Status sentence": the names in the pieces, the mark of now beside a name and never through it, and a day that closes early in words, ticks and sentences, everywhere an end is named (choices, order sentence, footer, review, Facts). The days come from the contract's own `tradingHours` and `liquidHours`, never from a list of holidays in Keel; note that the last row of `liquidHours` can be a whole day of 23 hours, which is not regular hours.

- **Tests:** the word (above); the button in all three panels by pointer, Esc and VoiceOver, with a draft and in the review; every pair of colours; the fold frame by frame with a clock of the test's own (the three edges are one line at each step, the end is right, a second click on the way, a resize, Reduce Motion); a half day, the day after it, a Friday and a weekend in the bar and in every sentence, in both languages. Pictures of every page, the preview, the order window, the review and Make Card in light and dark beside the prototype. The opened app for the fold: pictures at five moments on the way.

### A126 The Recorder of Hangs Asks No Question (`logic`, after `A118`)

On December 24, at 10:50 AM Pacific, Keel hung for three seconds on the owner's Mac and started `/usr/bin/sample` for itself. Keel stood on an external drive, so macOS put a question on the screen: may Keel read files on a removable volume. Builds are signed ad hoc, so every version would ask again. Since that day the recorder does not start `sample` when the program stands on a volume that is not internal and writes `not-sampled`. This step gives the record back, without a child process and without a question, wherever Keel stands.

1. *A recorder of Keel's own.* `MainThreadStack` in `Sources/KeelStorage/Log`: the thread of `HangWatch` stops the main thread for a moment (`thread_suspend`), reads its registers (`thread_get_state`, `ARM_THREAD_STATE64`), follows the frame pointers with `vm_read_overwrite` into memory taken beforehand, and lets it go on (`thread_resume`). **Between stopping and going on nothing may allocate, lock, log, or call Objective-C or the Swift runtime:** the main thread may be holding the lock of `malloc`, and Keel would then stand still for good. At most 128 frames a look; a hundred looks, 10 ms apart, as `sample` did. The recorder takes any thread, so that a test need not stop the real main thread. On another processor than arm64 it writes `not-sampled`.
2. *Names come afterwards.* `dladdr` gives image, function and offset once the thread runs again; addresses signed by the system are cut to their 47 bits first. Equal stacks are counted and written as a tree, the most frequent first, into `sample.txt` of the folder put aside: at most 200 lines, names of images and functions only, no paths. The lines `sampled` and `not-sampled` of the log, the three records a day and the cleaning of names stay as they are.
3. *`/usr/bin/sample` goes.* So does the check of the volume. `docs/dev/RULES.md` says from now on that Keel starts no other program. A test reads the sources of the app and finds no `Process(`; if one is there for a reason the plan names, the test names it too.
4. *Tests.* A thread of the test that works in a named function for 300 ms: the name stands in the record, and the thread ends with the right result. A thread that takes and frees memory without a pause: two hundred records in a row, a watchdog of ten seconds beside it. A thread that ends in the middle of the looks: a record or `not-sampled`, no crash. The count of a day as before.
5. *By hand,* in a hidden copy that runs from the inner disk with the mock: make it hang for four seconds (an argument that only a debug build knows, if none is there yet), and read the record; the function that hung is named in its first lines, and the app goes on.

### A127 Orders, Closing and Exercise: What the Proof Left Open (`ui`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of five sessions at the same time.

The finds stand in `docs/dev/reviews/PROOF-1.md` and `PROOF-2.md` under these names (steps to repeat, what is seen, what it should be). Later steps (A109 to A126, reports in `docs/dev/reports/`) may have repaired some of them in passing: check each one first. Take them in this order, a find with weight 3 or 2 before one with 1:
`PRF-strategies-1` (3), `PRF-orders-13` (2), `PRF-orders-15` (2), `PRF-fates-6` (2), `PRF-fates-7` (2), `PRF-orders-19` (1), `PRF-fates-12` (1), `PRF-fates-24` (1).
These decide what a person sends to a broker: a wrong side, size, price or contract is the worst fault there is. The two presses that send an order, its keyboard and its lock stay exactly as they are.

### A128 Replay, Chain, Candles and Outages: What the Proof Left Open (`ui`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of five sessions at the same time.

The finds stand in `docs/dev/reviews/PROOF-1.md` under these names (steps to repeat, what is seen, what it should be). Later steps (A109 to A126, reports in `docs/dev/reports/`) may have repaired some of them in passing: check each one first. Take them in this order:
`PRF-candles-2` (2), `PRF-candles-13` (2), `PRF-candles-3` (2), `PRF-fates-3` (2), `PRF-fates-4` with `PRF-chain-13` (2), `PRF-chain-2` (2), `PRF-chain-4` (2), `PRF-fates-13`, `PRF-fates-14`, `PRF-chain-12`, `PRF-outage-2`, `PRF-outage-3`, `PRF-outage-4`, `PRF-candles-4`, `PRF-candles-5` (1 each).
In a replay a figure of now never stands beside a figure of then: where Keel has no value of that moment, it says so in few words or leaves the place empty. Trading hours come from `design/docs/HOURS-SPEC.md` only.

### A129 Alerts, the Bell and Portfolio: What Earlier Steps Left Open (`ui`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of five sessions at the same time.

1. Alerts (left open in `docs/dev/reports/A121.md`): a row says "Sounded 10:33 AM" although Do Not Disturb kept it silent: it says what happened, in as few words. The switch Do Not Disturb stands at the end of the scrolled list: it stands where it is always in sight. The timeline of an alert has no time beside "Alert set" when it was set on another day: it shows the date.
2. The title of an alert on an index says "Orders cannot be sent right now": nobody orders an index, the title says what the alert is about.
3. Portfolio (left open in `A122.md`): tiles and rows of a halted stock say Halted, in the way the side list and the gallery of Trade do since A122 (use the same component and words). What If goes on behind the docked preview: it ends where the preview begins. In Filled, in a window 960 wide, the sum of the day lies under "Today (from IBKR)" when it has six figures: they never lie on each other.
4. From `docs/dev/reviews/PROOF-1.md`: `PRF-outage-9` (the total of Day P&L is cut off), `PRF-fates-26` with `PRF-loose-15` (options inside a group stand without their symbol in Chinese). Check first whether a later step has repaired them.
Another session is replacing the notes at the bell (a capsule that goes by itself): leave the notes, `KeelNoteAndBannerView` and the bell button in the toolbar alone.

### A130 Words: Chinese, Short Names and Texts That Are Cut (`ui`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of five sessions at the same time.

The finds stand in `docs/dev/reviews/PROOF-1.md` under these names (what is seen, what it should be). Later steps (A109 to A126) may have repaired some of them in passing: check each one first.
`PRF-chinese-6`, `-7`, `-8`, `-10`, `-11`, `-12`, `-13`, `-18`, `-22`, `-23`, `-26`, `PRF-fates-15`.
Then: a suggested symbol that Keel has not met yet stands without a name and an exchange (left open in `docs/dev/reports/A120.md`): ask the broker layer for it the way the search does, once, and show the symbol alone only while the answer is out. In the narrowest window (960, preview docked) the head of Trade cuts "Delayed 15-..." when Halted stands beside it (`A122.md`): then the tag says only Delayed, its help keeps the sentence.
At the end read both `Localizable.strings` once against each other: every key in both files, the same placeholders in the same meaning, no English word left in Chinese except names of products, exchanges and order types that IBKR writes in English too. Chinese is short, plain and the word a trader uses; one thing has one word everywhere.

### A131 Tests That Hold under Load, and a Mock That Answers like the Gateway (`logic`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of five sessions at the same time.

1. Some tests fail or hang now and then when the computer is busy, and pass alone: `OptionsOnARealConnectionTests` ("More rows in sight", "IB sends a new volatility"), `LiveEffectsAndLifecycleTests` ("Two starts on one folder"), a hang once in `EventDelivery`, in `KeelIBTests` "A page that changes what it needs" and "a lost socket drops the books". For each: find the cause by reading and by repeating it under load of its own (many repeats at once, `nice -n 15`, at most four processes, at most three minutes a time). If the app is at fault, repair the app; if the test guesses a time, let it wait for the event itself. Never a longer limit as the only change. Say in the report what is proven and what is a guess.
2. The mock gateway (`Sources/KeelMock`, what the real one answered stands in `docs/dev/GATEWAY-FACTS.md`): `PRF-orders-21`, `PRF-fates-29`, `PRF-fates-30`, `PRF-chain-7`, `PRF-candles-8` from `docs/dev/reviews/PROOF-1.md`; `PRF-trade-17`, `PRF-trade-18`, `PRF-trade-19`, `PRF-strategies-11` from `PROOF-2.md`. Check each first, some may be repaired. The mock never invents what `GATEWAY-FACTS.md` contradicts.

### A132 Glass of the Controls 1: Toolbar, Lock Screen, Search and Preview (`ui`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of three sessions at the same time. The samples it names (`sample/`) stand outside the repository.

The owner of Keel, on 2026-12-24: "The Liquid Glass effect of the controls has not been made." The app only imitates it with a blur and a tint, and its toolbar is flat. Now the controls get the real glass of macOS 27. Three sessions do it at the same time; this is part 1 of 3.

**What is there already** (commit HEAD of ``, the same in all three rooms): `Sources/KeelUI/Theme/KeelGlassBody.swift` (one piece of glass under a control, plain where there can be no glass), `Sources/KeelUI/Theme/KeelGlassLens.swift` (clear glass that glides to the chosen word like a drop; `hold(at:)` for dragging), and the tones `glassWell` to `glassSwitchedOn` in `KeelTheme.swift`. These files belong to you: repair or extend them where you must, but keep every name and meaning, because the other two sessions use them. They have no tests yet: write them first (the way of the drop begins and ends where it should and never leaves its edges; the body is plain in every case its comment names and glass in a window; a click in its middle reaches the control).
**What to look at:** `sample/look.png` shows the aim, real glass in dark and light. `sample/Sources/` is the small program that drew it: `Parts.swift` has a button, a group, a search field, a row of tabs, a segmented control and a popover with an arrow, all on this glass, and says in its comments what went wrong before it was right. `sample/INVENTORY.md` lists every control of the app with file and line (its lines are those of a slightly older commit); its section 5 says how a control gets its glass and which 15 mistakes to avoid; its section 8 holds the plan; `sample/glass.css` and `glass.js` are the same in the prototype. Read sections 2, 5 and 8 first.

**Rules of the glass:**
- Size, place, words, keyboard, VoiceOver name and behavior of every control stay as they are. Buttons in the bars of a page become capsules.
- Only controls and what floats above content are glass. Tables, rows, buttons inside a row, charts, cards, figures and sheets never. No glass on glass (`theme.isOnGlass`).
- What a control drew into itself it draws into `KeelGlassBody.onDraw`, or its words vanish below the glass. What reaches beyond the glass (focus ring, the number on the bell) goes into a view of its own above it.
- The content of the glass takes the click and hands it up to the control (that is what makes the glass answer a press). So `hitTest` in the middle of a control now gives a view inside it: where a test or the test support asks for the control itself, let it look at the views above too.
- Views are kept and changed, not thrown away and made anew: otherwise the glass flickers and the lens jumps. When another view shows the same row, `put` sets the lens down without a way.
- A container (`NSGlassEffectContainerView`) only holds bare bodies, never a bar together with its lens. This plan wants melting nowhere but between a popover and its arrow.
- All parts of one motion move together. Reduce Motion, Reduce Transparency, Increase Contrast, an inactive window and a control that is off are looked at too.
- Pictures (`--snapshot`) show no glass: they prove places, words and the plain ground.

**Decided already:** the tools of a chart are one strip of glass, not five pieces. The switch stays Keel's own and gets the lens as its knob while it is held (the system's switch takes the accent colour of the Mac). Pop-up buttons, text fields, minus and plus stay as they are. The arrow of a popover is a second small piece of glass that melts into the card, as in the sample. A slider is `NSSlider` with `trackFillColor` of the theme. The eleven main buttons of windows in section 9, question 5 of the inventory are tinted glass, no other `.primary`. Confirm of an order keeps its two seconds, its keyboard, its amber face on a live account and its tests exactly as they are.

**Your part:** step 1 of section 8 of the inventory, without its first commit.
1. `KeelButton` and `KeelIconButton` get a value `glass` (`.none`, `.regular`, `.tinted`), `.none` by default, set where a button is made and never by its role. The other two sessions add the same value at their places after you, under exactly this name: write it early, `public enum KeelButtonGlass: Sendable { case none, regular, tinted }` and `public var glass: KeelButtonGlass`.
2. Toolbar: `KeelGlassCapsuleGroup` stands on a body; the button of the side bar, back to today, bell and lock are pieces of their own; the search field is a capsule of glass that looks clean on white. The number on the bell lies above the glass. When the bell swings only its icon turns. (A capsule with messages that grows out of the bell comes from another session: leave room for it, do not build it.)
3. Lock screen: both buttons, from the same body as the Lock button of the toolbar. The test that lock and unlock are one rectangle stays.
4. The search that opens on the field: field and panel are one piece, the panel begins in the frame of the field. The title row of Keyboard Shortcuts.
5. The preview, docked and floating: `PeekHeaderAndTabsView` and `PeekCommandBarView` get bodies and a lens that a refresh does not make anew.
6. The camera of the sample (`Stage.swift`: `CARenderer`, a window that never comes to a screen) becomes test support, with a test that finds real glass in the toolbar in dark and in light.
Your files: those named under step 1 in section 8, and `KeelGlassBody.swift`. Do not touch `KeelChoiceControls.swift`, `Sources/KeelUI/Layers/` and the pages: they belong to the other two.

### A133 Glass of the Controls 2: Tabs, Segments, Switches and the Buttons of the Pages (`ui`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of three sessions at the same time. The samples it names (`sample/`) stand outside the repository.

The commit it stands on, what to look at, the rules of the glass and what is decided: as in `A132`.

**Your part:** step 2 of section 8 of the inventory.
1. `KeelTabBar`: a bar of glass, a lens under the chosen word that glides like a drop, the words above both. It lies on glass in some places: there a plain bar with a plain pill that glides.
2. `KeelSegmentedControl`: at rest the shape of the system as today; while it is held the thumb becomes the lens, follows the pointer, and goes to the nearest part when it is let go; let go more than 32 points above or below the control it goes home and nothing changes. It chooses on the release now, not on the press (keyboard as before). A second look "tabs" for the time frames of Trade and Charts.
3. `KeelSwitch`: the knob is a lens while it is held, and can be dragged.
4. `KeelPullDownButton` and `ChartBarControl` (More, Indicators, Measure, Patterns, Extended Hours, Alert...), the pinned time frames, `ChartToolbarView` (one strip, lifted above the readout: section 5, point 15), the sets of Charts (dragging and renaming stay; a tab that is carried is the lens).
5. The buttons in the bars of the pages Portfolio, Trade, Charts, Options and History (Columns..., the eye, Cancel All... with a breath of red, Fit, Buy Shares, Sell Shares and so on: section 3 of the inventory names each). The two buttons on a small chart tile lie on one piece of glass, plain themselves. The slider of What If.
`KeelButton` and `KeelIconButton` get their value `glass` from part 1: `public enum KeelButtonGlass: Sendable { case none, regular, tinted }` and `public var glass: KeelButtonGlass`. Until the parts are joined, add exactly that yourself in `KeelButtons.swift` in the smallest way that works; the version of part 1 replaces it.
Your files: those named under step 2 in section 8. Do not touch the toolbar, the lock screen, the preview, `Sources/KeelUI/Layers/`, the order window and the sheets.

### A134 Glass of the Controls 3: Menus, Popovers, Questions and the Main Button of Each Window (`ui`, after `A123`, `A125`)

Built by agy (Gemini Neon), one of three sessions at the same time. The samples it names (`sample/`) stand outside the repository.

The commit it stands on, what to look at, the rules of the glass and what is decided: as in `A132`.

**Your part:** step 3 of section 8 of the inventory.
1. `KeelLayerSurfaceView`: real glass instead of the masked blur, for popovers, menus and questions; everything on it is plain. The arrow of a popover is the second small piece that melts into the card (`Parts.swift`, "Popover and menu"). Words on it are as easy to read as today over a bright chart and over white: measure the contrast with the camera of the sample (4.5 to 1 for text), and give the glass a tint where it is not enough. Menus and popovers look right although their window may never become key. The popovers of Settings have a transparent window of their own: look at them.
2. Tinted glass for the main button of each window: the eleven of section 9, question 5 (two of them, Review of a strategy and Import Statement..., lie on pages of part 2: do them here, one line each). Off means a flat fill and no glass; in a window that is behind, a plain fill.
3. The arrows beside a number in New Alert become `NSStepper`.
`KeelButton` gets its value `glass` from part 1: `public enum KeelButtonGlass: Sendable { case none, regular, tinted }` and `public var glass: KeelButtonGlass`. Until the parts are joined, add exactly that yourself in `KeelButtons.swift` in the smallest way that works; the version of part 1 replaces it.
Your files: those named under step 3 in section 8. Do not touch the toolbar, the preview, `KeelChoiceControls.swift` and the pages (but for the two lines above).

### A135 The Capsule of the Bell on Glass (`ui`, after `A124`, `A132`)

Built by agy (Gemini Neon).

Two steps met at the bell and were built apart: `A124` lets what Keel has to say grow out of the bell as a capsule, `A132` put the bell, the lock and the search field on real glass. This step makes one thing of them.

1. **One piece of glass.** While a message is out, the capsule and the well of the bell are one `KeelGlassBody`: the capsule's own ground goes, the group of the bell hides its body (`showsGlassBody`, made for this), and the bell, its number and its focus ring stay above the glass exactly where they were. At no moment of the way out or back are there two rims, two shadows, a seam, or glass on glass.
2. **One motion.** Frame, corner, the edge that hides the words, and the glow come from one clock. The words are written at their full width from the beginning and never stand outside the glass, never shrink, never wrap anew. A message that takes the place of another goes on from the width that stands there. With Reduce Motion it fades. Only the icon of the bell swings (`swingBell()`), once.
3. **Easy to read.** Head and second line at least 4.5 to 1, the icon 3 to 1, over the dark ground, the light ground and a bright chart that is scrolled below, measured with the camera (`Tests/KeelAppTests/Support/GlassCamera.swift`). A button in the capsule is plain (`theme.isOnGlass`).
4. **The hand.** The pointer over any part of the capsule holds it, also over its rim. The bell stays a button while a message is out. A click on the message does what `A124` decided, a click on its button does only that. VoiceOver is told the message once and finds the button.
5. **Where there is no glass** (Reduce Transparency, Increase Contrast, a snapshot) it is the plain ground of `A124`.

- **Tests:** at five moments of the way out and five of the way back, with a clock of the test's own, in dark and light: one visible body behind the bell, the rectangle of the bell has not moved, no word outside the body; a message replaced on the way; the narrow, the ordinary and the wide window; Reduce Motion; a lock and an account change in the middle of it. The camera's pictures of these moments beside those of `design/mockup-src/app/parts/notice.*`.

### A136 to A140 Fresh Eyes on the Joined Version (`ui`, after `A124`, `A127` to `A135`)

Built by agy (Gemini Neon).

Twelve steps were built at the same time by sessions that did not see each other's work, and joined by git. Five new sessions read and use the result, each from one side; none of them has written any of it. All five work in the same way:

1. **Look first, repair later.** Go through the whole field and write every suspicion down with file and line. Begin with the reports of the steps that touch the field (`docs/dev/reports/A123.md` to `A135.md`): does what they say still hold in the joined version? A join can lose a line without a conflict.
2. **Refute it.** Show it in a test with real windows (`AppUser`), draw it, or measure it. What cannot be shown is no find.
3. **Weigh it.** 3: a wrong order, price, amount or account, lost data, a crash, the main thread busy for more than half a second. 2: a person stumbles, misreads something, or cannot do something. 1: ugly.
4. **Repair** all of weight 3 and 2, and of weight 1 what is small, each with a test that failed before. What needs a decision of the owner is written down and not done. No taste: a thing that a document or the prototype wants as it is stays as it is.
5. **The report** names every find with its weight, file and line, what was seen, what it is now, and its test; then in one line each what was suspected and refuted; then what was not looked at.

**A136 What it looks like.** Every screen, sheet, popover, menu and message in light and dark: the snapshots, the camera's pictures of real glass, and the pictures of the prototype beside them. A text that is cut or touches an edge; two rims or two shadows; glass below glass; a shadow or a focus ring cut off by a parent view; a control that is higher, lower or rounder than its neighbours in the same row, centre lines that do not meet; text below 4.5 to 1 and icons below 3 to 1; a colour of the old grounds (`1E1E20`, `F5F5F7` and their family) that `A125` should have replaced; a tint in a window that is behind; a control that is off; the window at 960 by 600 and at 2560 wide; large text; Chinese; popovers at the edges of the window and the side their arrow points to; columns of numbers that do not stand below each other, more or fewer decimals than two.

**A137 The hand, the keyboard and the voice.** Every control that got glass, and what stands beside it. Pointer: press, leave, come back, release; release on the neighbour; double and right click; a click on the rim of a capsule; the lens of a tab, a segment and a switch held and dragged while quotes arrive, while the window loses the keyboard, while the row is rebuilt; the wheel over glass; a click through a clear part that should reach what lies below, and one that should not; a pointed-at look that stays when the view goes away. Keyboard: Tab through every page, sheet and popover in the order of reading, Space and Return on each, a ring that is seen on glass, arrows in tabs and segments, Esc from the inside to the outside one step at a time. VoiceOver: each control once, with its role, name and value; the inner views of the glass are never found; the element below a point is the control. One find is known: of a `KeelGlassCapsuleGroup` with one item (bell, lock, side bar, Back to Today) the capsule is 36 high and its button 28; a press on the rim lights the glass, and the release does nothing. The whole capsule is the button.

**A138 What it costs.** Measure, then change, then measure the same again, three runs each; no change without a gain that can be shown. How many glass views and layers a page has, at rest and with everything open. What is drawn and laid out when ten quotes a second arrive and nothing but a few numbers changes: controls that did not change are not drawn (one place to look at: `PeekCommandBarView.draw` places its glass bodies while it draws). Timers, display links and animations that go on when nothing moves or the window is hidden. Every popover, menu, sheet, message, preview and window of its own opened and closed two hundred times, the lock a hundred times: nothing of it is left in memory. Work on the main thread longer than 50 ms with real sizes: sixteen charts, 4,000 candles, 500 rows of history, 300 alerts, a full chain; files and the database are never read or written there.

**A139 The way of an order.** From the first click to the last message, in the joined version, over the simulated broker and Keel's own mock gateway: Buy, Sell, Close, Add, Reduce, Modify by the window, by the row and by dragging, Cancel, Cancel All, a strategy, an exercise, Place Again, Fix and Send Again. Side, size, price, contract, hours and account are the same in the ticket, the sentence, the review, the order that leaves, the row, the bell and the message. The two presses, the wait of Confirm and the refusal of a held Return are as they were. Every way out in every state: Esc, a click beside it, the lock, another account, a lost connection, the end of the app, IBKR's refusal, no answer at all. Messages now go by themselves and Undo is gone: whatever needs a decision, a refusal, an order that may or may not have arrived, still stands somewhere that is seen, and nothing a person has typed is lost without a way to it. Main buttons are glass now: none of them can be pressed while it is off, twice, or through another surface.

**A140 The words.** Both languages, every visible text, tip and spoken label. No Undo but in the menu Edit; Close only of a position ("Close Window" in the menu File stays); no name of the operating system, no demo; one thing has one name in each language everywhere, short, and no two things share one; no promise that is no longer true and no sentence about a control that is gone or moved (moving a chart, columns, hours, sounds, messages); the same format specifiers in both languages, plurals, no key without a text and none that nobody uses; dates, times, prices and amounts the same way everywhere (two decimals; stocks below one dollar four). Chinese that a Chinese trader would write, checked sentence by sentence against the English. Every text in the narrowest window and with large text.

- **Tests:** as the finds need them; each session runs the suites of its field and of everything it changed.

### A141 The Line of a Chart and Its Values Mean the Same Candle (`ui`, after `A128`)

Built by agy (Gemini Neon), from a fault that a test of the joined version showed.

Two places measured the chart of Trade, each in its own way: the core took the price axis as always 58 points wide, the canvas makes it as wide as its widest label needs (63 for `192.50`, about 74 for `1,240.50`, about 80 for an index at `25,000.00`). So the same x meant another candle for each of them, and with the arrow keys the values above the chart could speak of the neighbour of the candle under the line.

1. **One truth.** Either the store learns the real size of the plot from the canvas that draws it, or it never turns a place into a candle or a price for a chart that a canvas draws. No other constant.
2. The vertical line, the tag at the time axis, the values and the candle the canvas means are the same: for every candle in sight, in windows of 560 to 1,400 points, for prices of two to five digits, at the newest candles and paged back, at once, after a new quote and after a new candle. Left and Right go exactly one candle, the horizontal line stands at its close.
3. The same question for a pinned candle, the tools, the right click, the tiles and windows of Charts, the charts of the order window, of the alert window and of the preview.
4. What stays: the axis stands still while the chart is moved or zoomed (`A119`), a chart at rest builds nothing anew, and nothing measures text at every frame.

- **Tests:** the ones above, written before the repair; how often the view model is built for one move of the pointer, one quote and one press of a key.

### MEM1 The Grounds in Layers (`ui`, after `A135`)

Built by agy (Gemini Neon) in a room of its own, beside the readings.

The window took 300 to 500 MB where its content needs a third of that: every page, sheet and popover drew its plain ground into a picture of its own as large as the window (15 to 57 MB each on a large screen). A view that fills itself with one colour is a `KeelGroundView` from now on: the colour and the hairlines are layers, only the parts with words or curves are drawn, each in a view of its own size. The report (`docs/dev/reports/MEM1.md`) has the numbers of eleven states before and after.

- **Tests:** `UsingTheGroundsTests` goes through every page, the option chain and the order window and fails when a view paints more than a third of the window.

### A142 to A144 Every Button Is Glass (`ui`, after `A136` to `A140`)

Built by agy (Gemini Neon): three rooms for the app, and one for the prototype at the same time.

The owner, 2026-12-25, about 3:12 AM: "Let us make all buttons Liquid Glass after all. Some places are and some are not: it looks uneven and messy." Until then a segment, a small button in a row or a chip got its glass only while it was held, as the system's own do and as Apple advises ("sparingly", not in the layer of the content). The owner's word is the rule here, and `docs/DECISIONS.md` says where it departs.

- **Glass at rest:** every button with a symbol or words, pop-ups and pull-downs, rows of choices (the whole row one capsule), chips that can be clicked, the days of expiry, templates, the kinds of an alert, quick picks, minus and plus (one capsule, two halves), the plus above the list, the round close.
- **Only while held:** the knobs of switches and sliders. **Never:** tables and their rows, charts, cards, figures, text fields, tick boxes, tags, links in a line, grounds.
- **One look:** a capsule, a circle for a single symbol; the chosen value of a row a capsule tinted with the accent with two points of air around it; the chosen tab a clear lens; the main button tinted; Buy green, Sell red; what deletes or cancels has a breath of red; what is off lets no light through and has none. The same on a popover as on a page. Words at 4.5 to 1.
- **The round close** is a circle of 24 points with a cross of 9 to 10 points. Its distance to the left is its distance to the top. The preview's head is 40 points high, so both are 8.

**A142 The shared controls:** `Sources/KeelUI/Controls`, `Theme`, `Layers`, and every place that uses them. **A143 What the pages draw themselves:** the buttons of a row in Portfolio, days of expiry, the bar of the replay, order types, kinds of an alert, the pop-ups of Settings, chips. **A144 The preview and the round close:** a preview that was dragged off the main window lost its glass, because its panel never takes the keyboard and the glass then draws itself as in a window that is behind. It takes the look of its main window now, and still never the keyboard.

- **Tests:** a list of every control of every page, sheet and popover with what it is made of at rest; the heights within a row; the distances of the close in each head; the preview before and after it was dragged, with Keel in front and behind; the camera's pictures in dark and light.

### A145 and A146 Fresh Eyes on the Glass (`ui`, after `A142` to `A144` and `A147`)

Built by agy: two sessions that have written none of the glass read and use the joined version. They look first, refute what they suspect, weigh it, and repair the rest, each find with a test that failed before.

- **A145 What it looks like:** a test that opens every page, sheet, popover and kind of preview and finds each button without glass; every screen beside the picture of the prototype, dark and light; what three sessions can leave in two forms (hairlines, chosen chips, what is off, the breath of red) gets one number in one place; shadows and rings that are cut off, words below 4.5 to 1, Chinese and large text in the narrowest window.
- **A146 The hand, the keyboard, the voice:** presses whose control goes away before the release, the one moving set of buttons over the rows of Portfolio, which may never act for another position than the one it stands on, a key that is held, each control once for VoiceOver, windows that are not in front, the dragged preview.

### A147 The Round Close Where the System Has It, Fields and Switches of Glass (`ui`, after `A142` and `A144`)

The owner, 2026-12-25, of the prototype, in five messages: the round close is too large, it has to be as large as the system's and as far from the edges; the field "Symbol" of History could be glass; all input fields too; can the switch be glass. The circle is 14 points, 19 from the left and 19 from the top, in heads of 52 points, and hears the click on 28. Every shared field (`KeelSearchField`, `KeelTextField`, `KeelNumberField`) stands on one and the same glass with its states: at rest, under the pointer, with the keyboard, wrong, switched off, on a chosen row. The knobs of switches and sliders are glass at rest and the clear lens while they are held, their tracks stay solid; tick boxes and round choices get the rim. The controls in the bars of Portfolio and History all get the 28 points and the words of 12 that they have in the prototype.

### A148 The Fields the Pages Draw Themselves (`ui`, after `A143` and `A147`)

The same glass behind the fields that do not use the shared controls: quantity and prices of the order form, the numbers in the sentence of an alert, the net price of a strategy, a value written into a cell of a table, the text of a problem, the two days of History, the places of the PIN on the lock screen and in Change PIN. What the person does in them stays as it is.

### A149 The Buttons of a Window Where macOS Puts Them (`ui`, after `A142`)

Main window, chart windows, Settings, About Keel and Keyboard Shortcuts get an empty unified toolbar, so that macOS places the red, yellow and green button itself: 19 and 19 instead of 9 and 9. Clicks and drags in the upper 52 points, full screen, sizes and menus stay as they are; the pictures of the tests take place and size of the three dots from the same constant, and a test compares it with a real window.

### A150, A153, A154 and A155 One Size of Text, Figures in Menlo (`ui`, after `A147` to `A149`)

Built by agy (Gemini Neon) in four rooms. The owner chose the sizes in the prototype on 2026-12-25: as in Tape, the names of the pages two sizes larger. `design/docs/TEXT-SIZES.md` has every size, height and width. The choice "Text size" and the factor behind it are gone, so a size is said once and is what stands on the screen. Controls and rows grow with their text; what would have been cut gets room (side bar 296 points, preview 560, order window 1060 by 706) or gives way as a whole, never as half a word.

- **A150** the sizes themselves, the frame of the window, Portfolio and History. **A153** Trade, Charts and options. **A154** the order window, the alerts and Keel's questions, all in one style. **A155** the preview, Settings, sheets and the lock screen.
- **Tests:** for each page the sizes and the font of what is drawn, nothing cut from 960 points up in both languages, and that a price that comes in moves nothing.

### A151 The Lower Half of Trade Is Dragged (`ui`, after `A147`)

Its upper edge is a grip of 8 points: drag, double click for the usual height, arrow keys by 16 points, Home and End, VoiceOver; the height is kept for the next start. Every arrow of a popover points at the middle of the control that opened it.

### A152 The Chosen One Is a Grey Lens (`ui`, after `A147`)

In every row of choices the chosen piece is one neutral lens that glides, always wider than high; its words have weight 600, and the room for that is kept, so nothing moves. The bar of the trading hours gets even distances.

### A156 A Candle Ends Where the Gateway Ends It (`ui`, after `A151`)

With extended hours a candle of one hour runs from full hour to full hour over the opening bell; without them the first one is the half hour from 9:30. One rule serves the times under the pointer, the candles to come, the countdown, the shared crosshair and the live price. The starts of candles of two, three, four and eight hours have not been measured on a real Gateway.

### A157 Four Groups in the Bar of the Chart (`ui`, after `A158`)

How far back a chart looks and how long a candle is were one list. They are two things now, in a bar of four groups with 16 points between them.

- **Range:** 5D 1M 3M YTD 1Y 5Y Max, each with its own candles (30 minutes, day, week or month). Five days are trading days. The averages begin at the first candle shown. Moving or zooming the chart in time puts the range out without a jump; the scale of the prices, a pinned candle, another symbol and a replay leave it lit.
- **Interval:** D W M Q Y always stand in the bar and cannot be pinned; seconds, minutes and hours can. A layout of an earlier version is taken over, also one from another Mac: `r1Y` becomes days with 1Y lit, ranges and D among the pins go.
- **Narrow:** first Range becomes one button, then Q Y, W M and D go into More, then the tools become one button, then the pinned ones go. The line with the figures of a candle leaves out whole figures and cuts none.
- **Left for `A186`:** Charts, its windows, the order window and the preview keep their names and their buttons.

### A158 What the Joined Sizes Left Over (`ui`, after `A153` to `A155`)

Ten small places that only the joined version showed: the filters of the bell use the shared row of choices, a label of a line in the chart drops whole parts instead of ending in three dots, an expiry in Chinese keeps its days, a day of last year has its right weekday, no English word is left in a Chinese alert. A moving chart under the pointer plans its labels once for each frame instead of five times.

### A168 One Step for a Short Press (`ui`, after `A143`)

The − and + of the order window and the arrows of an alert's number go on stepping while they are held (`A143`). Found in the finished app: when the main thread stood still during a short press, the first further step sometimes came before the release that waited in the queue of events, and a quantity grew by two instead of one; with Shift that is a hundred shares too many. The review and the order carried the number that stood in the field.

Before every further step the button now asks whether the left button is really down at that moment and whether a release already waits (`KeelPointer.isStillHeld`). Holding still goes on every 80 ms after 380 ms. `UsingHeldStepsA168Tests` keeps it; the finished app is tried with `stall` of the hidden hand.

### A159 The Replay Row and the Expiries in a Narrow Pane (`ui`, after `A158`)

The row of the replay gives way in one order: the words `Day P&L` go, the speeds fold into one button, the track gets shorter, the figure goes, then the time; the speeds never leave. A narrow option chain shows two expiries without their days before it shows one with them, and the arrows beside them get smaller before an expiry goes, while what can be clicked stays 28 by 28. Bid and ask are never cut: the strike and the padding give way first, then the strategy lends width, then the figures get smaller. The chain finds its widest figure and its changed rows in the raw numbers, so a quote works out no strike that nobody sees, and the help tag of the replay track is worked out only while the pointer rests on it. A quote costs one percent fewer instructions on the Trade page and six percent fewer with the option chain open (debug build, 300 quotes each). In the full run one test failed that `A159` does not touch: "Two starts on one folder" now and then finds no price of AAPL, because Keel asks for prices before it listens, and the simulated market does not say again what came in between. On the way of the real connection no price is lost: `IBBroker` says the last quote of every line again as soon as Keel listens, tried over the mock gateway with each quote sent once, not on a real one. What can be lost there is an order book, until its next change, and the word that a line was refused. `A177` repairs both and the simulated market; the test stays as it is.

### A164 The Preview of an Alert (`ui`, after `A158`)

Space on an alert used to show the stock it is about. It now shows the alert: its sentence, the chart in the length of candle that the alert is measured on, with its line and, for an indicator, the pane of that indicator, the figures of the market, and the group Alert with what it measures now, how often it sounds, its state, when it sounded last and its note. An alert about the account shows the account and no stock. The buttons do the same as those of the list, and Command-Z brings a deleted one back. When the alert in the preview is deleted anywhere, the next one of the list takes its place, never the stock of the deleted one. Without such a preview a quote costs about one percent more (instructions, 2,000 quotes, 40 alerts). On every chart two labels of lines now keep at least two points between them, and the chosen one stays at its price.

### A170 Space in the Bell (`ui`, after `A164`)

With a row chosen in the bell, Space did nothing. It now closes the bell and opens the preview of that row in one movement: an alert, a position that is at risk, or a notification about trading; notices about the connection and about Keel have no preview there. Up and Down then walk the list as the bell showed it, with its tab, its filter and its symbol, while the page behind stays as it is. Escape closes the preview, and Space opens the same one again until something else is chosen. A button, a switch, a tab or a field that has the keyboard keeps its Space, and Space held down opens and closes nothing twice. Looking at a notification marks it neither read nor handled.

### A166 A Button Belongs to Its Row (`ui`, after `A170`)

On the Portfolio page a button of a row acted on the press and found its row by number. When an order was filled and the rows moved up, a click meant for one order could meet the next, and the question before a cancel then named that other order. Every button and every link of a row, the label of a working order included, now acts when the mouse is let go, on the thing it was pressed on, and does nothing when the pointer was pulled away or the row moved, changed or went. When rows move under a resting pointer without its hand, the buttons take no press for 0.6 seconds; scrolling by hand does not count as such. What is not drawn can neither be pressed nor give a tip, a click that brings Keel to the front presses nothing, two clicks on two rows are no double click, and an item of a menu acts only while its row is still there. The label on a draft and on an order without a position never led anywhere and is now a plain label. "Do not ask again today" stays without effect until `A165` has made the second line of a row safe on all pages. The report lists the other lists that still act on the press: Activity, watchlists, notifications, alerts, option chain, History and the preview.

### A180 An Exercise Without a Price of the Stock (`logic`, after `A166`)

An exercise cannot be taken back, and its review asks for a tick when it costs more than the market. While the price of the stock was unknown, as at a weekend or right after connecting, that line was missing without a word. The review now says that Keel has no price and asks for a tick, for Exercise and for Do Not Exercise. A frozen or delayed price, or one of a session that has ended, is compared as before and called old or delayed, with its time where Keel knows it and never with an invented one. When a price comes, goes, or changes between new and old, the tick is taken back and Confirm waits its 0.6 seconds again; ordinary movements of the price keep the tick. Confirm first takes the state of that very moment, and sends nothing when a line has changed. A price that arrives frozen no longer lends its time of arrival to "since".

### A181 Add Stop Keeps the Way Back (`ui`, after `A180`)

Command-Z after a draft was replaced did nothing once the order window was closed, because the draft that took the place was kept there. The way back now replaces that draft, and only that one: a draft changed since then stays, and the step of Undo is used up without a word. This holds for every command that records such a step. `Add Stop…` in the preview of a position that is gone at that very moment, and `Fix and Send Again…` of a refused stop of which only the title is left, recorded no step at all; both now open the order window the way every other command does. Tried in a hidden copy with `Add Stop…` of a held stock: Undo and Redo after the window was closed, and Undo after the stop was changed. While the order window is open the menu offers no Undo, and nothing on the screen says that a draft was replaced except the name of the step, `Undo Discard Draft`. Other ways that replace a draft without a step are listed in the report and not repaired: a click on a price of the order book, a price written into a row, and a kept draft that is resumed.

### A177 What the Broker Says Before Keel Listens (`ui`, after `A166`)

Between the opening of a line and the moment Keel listens lie some milliseconds, and more when the computer is busy. What came in that gap was lost: the order book, a refused line and the greeks on a real connection, and every first price on the simulated market, where an alert could then not be saved. This was also the cause of the test "Two starts on one folder" that failed now and then. The hub of the broker now keeps the newest word of every open line and hands it to a new listener under the lock under which it begins to listen; those who listen already hear nothing twice. The number of questions to IB Gateway stays the same, and an alert does not sound for a price that is told again. An order book must begin with the first row of a side: when the beginning or a row between is missing, it counts as waiting. Reset Keel releases the lines of before. Not kept in the gap: single trades of the tape, a notice of the broker and a margin warning.

### A183 Rows Belong to the Request They Came For (`logic`, after `A177`)

IB sends an order book row by row under the number of a request. After a short loss of the line Keel asks anew, and rows of the old request could still come: the book then flickered for a moment and the log told of a gap that was none. A row now counts only for the newest request of its line, and the first row of a newer one begins the book anew. When a row is really missing the book shows as waiting, as since `A177`, and Keel now asks for it again, at most once a minute for a line; before, it waited until something else renewed the line. No clock runs while a book is whole. The test "a change of a row that is not there is no row" (`A73`) asked for the opposite of the first rule of `A177` and says the new one now.

### A172 The Preview's Buttons (`ui`, after `A166`)

The preview goes on by itself when its order fills or its position is closed, and `Cancel…`, `Close…`, `Buy…` and `Sell…` then stood under the pointer for something else. They now follow the rules of `A166`: a button acts when the mouse is let go, only for the target and the command it was pressed for, and one that came under a resting pointer takes no press for 0.6 seconds. Whoever moves on to another button need not wait, nor whoever changed the preview by a click on the bar itself. An open `More` menu closes when the target changes; before, it stayed open and acted on the new one. The preview in a window of its own takes a first click only while the main window has the keyboard. The rules stand in one place, `KeelPointerGuard`, which other lists can use later. Still open: the head of the preview and the preview of an alert take a first click also from another app, and the table of the Portfolio page keeps its own copy of the rules.

### A176 Keys Typed On After the PIN (`ui`, after `A173`)

The PIN opens Keel at its last figure, and what was typed after it went to the page that lay below: a letter could open an order window. After an unlock by PIN every window of Keel now takes no key until the hand has rested for 0.3 seconds, measured by the times of the presses, and for one second at most. A key that is still held repeats into nothing until it is let go. Only Command-Q works at once, and so do clicks and scrolling. An unlock by Touch ID and the reset of a forgotten PIN do not wait. The log says how many keys were dropped and never which. Two older tests (`A167`, `A173`) wait 0.35 seconds after the PIN because of this rule.

### A178 A Change of an Alert That Was Not Saved (`ui`, after `A164`)

When the disk refused, an alert moved on the chart looked moved, offered Undo, and was back at its old price after the next start; other ways said nothing. Every change of an alert, Undo and Redo included, now goes one way: it is written first and shown when it stands on the disk. When it cannot be written the alert stays what it was and goes on watching, a notice says that it could not be saved and goes by itself, and nothing is kept for Undo. A sound or a second change that comes while a slow disk writes is not lost. The window New Alert keeps saying it inside. Tried with a disk that refuses in the tests; not with a full disk. What Keel changes by itself, as an alert that turns itself off, is written to the log only, as before. The report lists what other parts do when the disk refuses: settings, lists, columns and the stocks of the lock screen look changed and say nothing.

### A187 One Colour for Both Side Bars (`ui`, after `A147`)

The owner wants the side bar of the main window in the colour of the one in Settings. It was glass that took on what lay behind the window; it is now the same solid ground, `#101015` in dark and `#EAEDEA` in light, with the same line of one pixel at its edge. The list title, the `+` and the button that hides the bar stay Liquid Glass. The rows of Settings now show where the pointer is, as those of the main window do, and forget it when the window closes or Keel locks. With Increase Contrast both bars take the ground of that setting. Checked for contrast: what is below the wanted ratio was so before, mostly figures of a chosen row in light and frozen prices; the report lists them.

### A189 The Picture Is the Card (`app`, after `A120`)

The owner found a white border around a saved card, and another icon on its button than in the prototype.

- **Picture:** `card.js` and `CardPageView.picture()` give the card at its own size, 480 x 680, at 960 x 1360 pixels, with nothing around it, identical from dark and light Keel, at 1x and 2x, and after a tilt. (`A197` replaced the outline cut, alpha channel, transparent corners and boat-ticket notches with an opaque plain rectangle without an alpha channel, square thumbnails and square shadow/tilt.)
- **Icon:** a card with a line of prices, drawn by Keel (`KeelDrawing.cardSymbolName`). `docs/dev/reports/A189-icons.md` compares every button that shows only an icon with the prototype; nothing else was changed there.
- **Moment:** a card of today carries the calendar day and the clock of New York. Where the trade date is another day, at a weekend or in the evening, the line under the title says "Trade date Dec 28".
- **Small results:** two digits below 0.1 %, and `0.00%` without a sign below 0.005 %. Colour and words of a gain or a loss appear only with a sign.

### A179 A Missing Button Is Missing (`tests`, after `A180`)

The hidden hand made up a button when it found none, and that button said it could be pressed. It now returns nothing, so a test fails where the button is missing, and it lays the window out after its pause and not before it, so what a test reads is what stands there. This was the reason why the test of an exercise out of the money failed now and then. No source of the app was touched. On the way it proved two faults of the app: an exercise without a price of the stock (`A180`), and a review that opens blank while nothing moves (`A188`).

### A188 A Review Shows at Once (`ui`, after `A179`)

An exercise told the window that a review was open before the review was there. While prices moved nobody noticed. While they stood still, the window kept the review that had been open before, or stayed blank when there had been none, and Return sent the new one: an exercise that the person had not read, of another contract or in the other direction. Two safeguards, each enough by itself: the store installs a review before it tells the window, once, and the window hands over the identity and the version of what it has really drawn, without which nothing is sent. A review that differs is drawn anew and waits its 0.6 seconds again; so does one whose order, warnings or kind of price change in the moment of sending. The seconds count only while the review can be seen, not under the lock, not in the Dock. Questions with buttons work the same way, and Return held down confirms nothing. What an ended review drew is wiped.

### A163 The Search Goes to Pages and Settings (`ui`, after `A188`)

Command-K found symbols only. It now also finds the four pages, the tabs of Portfolio, Notifications, Keyboard Shortcuts, the panes of Settings and each single setting, by their names and by a few other words for them, in English and in Chinese.

- **It only goes there:** a place is a value of its own (`PalettePlace`) and no command; no order, connection, lock, list or setting changes by it.
- **Order:** an exact symbol first, then places that begin with the word, then the other symbols. A row that was chosen by hand stays where it is when late answers of IBKR arrive, and Return waits up to five seconds while a short word may still be a symbol.
- **Settings:** the row that was looked for is scrolled into view and lights up in grey for about a second. Command-comma and `Settings` open the pane that was open last.
- **Index:** built from the settings that are really shown, and built again only when the language, a setting or the connection changes. Pages and settings are found without a connection too.

### A165 Portfolio Down to 960 (`ui`, after `A166`)

In a narrow window, or beside the docked preview, the buttons of a row lay over its figures: `Replay This Moment` covered the realized result of a fill.

- **Rows:** the columns are chosen without regard to the buttons. Where these do not fit behind the last figure, the chosen row is 66 points high and has them on a second line. The other rows stay at 36 and show no buttons under the pointer. This holds for Positions, Orders, Filled and Cancelled.
- **Columns:** at 960 with the side bar Positions keeps average cost, the day's result and the percentage; Orders keeps the time and the whole state; Cancelled keeps the time in force. Beside the preview Positions shows four columns.
- **Bar:** never more than two lines; `Cancel All…` stands at the right, beside the tools.
- **Order mark:** *(changed in A195)* no mark is shortened or left out for A165; every order, exercise, lapse, and count mark stands whole behind the name when it fits or whole on a second line (66 pt, or 96 pt with buttons on a third line when chosen and they do not fit 8 pt apart), while option names use a uniform short form (symbol, strike, right) so no name is cut.
- **Steady:** prices and the choice of a row never move a column. A second click that lands on a button which has just moved under the pointer does nothing (`A166`).

### A174 Reduce of a Stock Keeps the Draft (`ui`, after `A169`)

Whoever opens the order window now says what happens to a draft of the same contract that is open or kept: it stays and only its side turns, it stays and otherwise a quantity is suggested, or it is replaced. Until now this was guessed from the quantity, so `Reduce…` of a stock could replace a draft, and `Buy Again…` of a fill could open the old one with its old quantity. A suggested quantity that nobody touched leaves no draft behind, and it is a number of shares also when Settings count in dollars. One way in the preview still replaced a kept draft without a way back; `A181` repairs that.

### A167 After the Lock a Window Lies Where It Lay (`ui`, after `A168`)

The lock took the chart windows and Settings off the screen and brought them back in front of the main window. `LockWindowCoordinator` now reads the order of the windows once before the lock hides them and restores it once after it, without giving the keyboard to anybody. While Keel is locked, the content of every chart window and of Settings, Keyboard Shortcuts and About is hidden, and the Dock gets the name Keel and the icon of the app, so that a minimized one shows nothing, not even while it is opened; opened from the Dock it goes away again and lies behind the main window after the lock. Tried in a hidden copy with `minimize`, `unminimize` and `stack` of the hidden hand; the tile in the real Dock was not looked at. The main window had the same hole until `A173`.

### A173 The Main Window in the Dock While Keel Is Locked (`ui`, after `A167`)

A main window that was minimized kept the picture of the account in the Dock when Keel locked, and opened from there it showed that picture for a moment. While Keel is locked its picture in the Dock is now the icon of the app, and what the window holds is the lock screen, drawn at once when the lock comes and when the window goes into the Dock. After the lock the window gets back the picture it had, which is none of its own, and stays where it is. Whether a window shows what it holds follows from the lock alone, at every opening and every change; only the picture and the name in the Dock are kept in a book, because only those have to be put back. AppKit crashes when the name of a window in the Dock is taken away, so an empty name is written as Keel. No test reaches the Dock: tried in hidden copies on simulated data, in every order of minimizing, locking, opening and starting locked, and after `Reset Keel`; the tile in the real Dock was not looked at.

### A169 Where a Kept Draft Is (`ui`, after `A168`)

Closing the order window told of a draft that "shows under Pending", which no page has. Now the message names the stock or the option and says that its order window goes on with it, and it comes only when the draft really was kept. `Add…` and `Reduce…` of a position and `Buy…` and `Sell…` of the preview opened a new order over the kept draft of an option; they turn its side and leave quantity and price. The capsule of the bell never tears the name of an option at the end of a line, and works the two lines out once for a text and a width, not for every frame of its way.

## 3. Complete Feature, `r13`, and Mockup Mapping Table

### 3.1 `design/docs/FEATURE-SPEC.md` and Core Design Specifications
| Spec Section | Feature / Requirement | Milestones |
|---|---|---|
| `FEATURE-SPEC` §1 | Top bar & navigation (`Portfolio`/`Trade`/`Charts`/`Notifications`, `⌘1`–`⌘3`, `⇧⌘N`), bare `DU0000000` `PAPER` & session text, `Auto/Light/Dark` (`⇧⌘L`, no toolbar theme button), `⌘K` Command Palette (symbol search, typed orders → Review, never 1-step send), Market Strip (`SPX/NDX/RUT/VIX`, inverse red VIX, optional mini-chart, Edit/hide), Bell popover (`Notifications \| Alerts`, red urgent badge, computed risk alerts), and lost-connection / nightly-restart notices | `T03, T05, T06, T07, T13, T14, T15, T18, T19, A01, A06, A08, A09, T11, T20` |
| `FEATURE-SPEC` §2 | `Portfolio` (`⌘1`, default launch page): full-page `Positions / Orders / Filled / Cancelled` tabs + `Gallery`, 6 hero + 7 detail account figures & `Margin Outlook`, `Last` flash & pointer-hover row-order freeze, `Columns` chooser + >4 pt drag-reorder & 640 pt edge-resize (Symbol pinned first, double-click reset), underlying grouping & subtotals, beta-weighted SPY delta, working-order chips, hover `Add/Reduce/Close/Options` (stop-cancel notice), `Modify…` popover, `Cancel` confirmation & two-step `Cancel All`, `What-If` stress test, and daily `Filled`/`Cancelled` source tags + Flex/statement import | `T02, T03, T05, T07, T14, T15, T16, T18, A01, A02, A09, T20` |
| `FEATURE-SPEC` §3 | `Trade` (`⌘2`): one list at a time, shared with the Charts sets (`All`/`Held`/`With alerts` auto; the name opens the popover of lists, sortable column heads, order by dragging, `Manage Lists`, bounded column drag/resize, right-click row menu, add field: `ANSWERS.md`), chart intervals (`1m..1M` + `★` pinned favorites), MA 5/10/20/50/200 & green/red Volume, click-to-pin bar & volume readout, visible High/Low leader lines, `Measure` & `Patterns` (Triangle/Wedge/Channel, Elliott 3/5/8, H&S, Double Top/Bottom), collapsible (`⇧⌘R`) Day Replay timeline & monthly P&L calendar (`⌥←`/`⌥→`, `½` half-days), `"this moment"` replay card, `Replaying` trade gate, `Hide Details` (`⇧⌘Y`), and `Book`/`News`/`Facts`/`Activity` | `T02, T04, T07, T13, T14, T15, T16, T17, A03, A04, A05, T20` |
| `FEATURE-SPEC` §4 | `Trade` Order Ticket (`B`/`S`, centered `1040 × 680` Order Window per `TICKET.md` & `ANSWERS.md`): synced draggable entry/stop/target lines & shaded risk/reward zones on chart, `Shares / $ / Risk $` sizing, live impact footer (% net liq, post-fill position/avg, buying power, stop loss, target R), trading-hours selector & market-order RTH notice, 0.6 s armed Review with must-tick warnings, and post-send Working line drag-to-modify | `T02, T03, T14, T16, T18, A03, A06` |
| `FEATURE-SPEC` §5 | `Charts` (`⌘3`) 1–16 multi-chart grid: full-page layout auto-stretching partial last row, `+ Add symbol` (`A`, `N/16`), candles `<= 4` vs sparklines + `Lens` hover/click-pin zoom, `Arrange` (change, alert distance, position size), shared sets (tabs dragged into order, `+N` only when they do not fit), tile header/bar readout/countdown, Avg/Order/Alert lines, separate Interval & time-aligned Crosshair `Sync`, `Frozen` offline marks, and `Pop Out` auxiliary windows (`⧉`, `Keep on Top`, `Back to Main Window`) | `T04, T07, T16, A04` |
| `FEATURE-SPEC` §6 | `Options` (`⌘O` / row `Options` / `⌘K`): underlying quote, IV, IV rank & expected `±$` move, `Buy/Sell shares`, expiry chips with DTE & expected move (`←`/`→`), `Call \| Strike \| Put` ITM shading, spot `Buy/Sell 100 sh` stock-leg bar, `±1σ` dashed lines & yellow strike bars, held `+5` & working `W` & `Adj` tags, Ask/Bid leg stacking & netting, right-split Strategy Builder (templates incl. held-stock Covered Call & Protective Put, expiry & today Payoff chart with hover readout, 9 risk/greek metrics, naked-call/DTE warnings), Combo Review, and early Exercise | `T04, T05, T13, T14, T18, A07, T20` |
| `FEATURE-SPEC` §7 | `Notifications` full reading page (`⇧⌘N`): 3-column layout (`Needs Action` default open + `All / Unread` + 7 kind filters \| `Today / Yesterday / This Week` list with unread dot & red action bar \| full reading pane with `"I've Handled It"`, direct fix buttons, facts, timeline, alert sparkline, outage timeline), `↑/↓/Return/U/Delete` keys, and 90-day local retention independent of `Portfolio` trade records | `T05, T06, T07, T15, T19, A08` |
| `FEATURE-SPEC` §8 | Shared invariants: Portfolio default launch page; `PAPER`/`LIVE` + account always visible with no always-on connection indicator; universal 0.6 s armed Review sheet (never 1-click/1-key order send); IB contract-driven hours; Day Replay trade lock; unified Watchlist/Charts sets; honest provenance copy (`"Keel watches this while it is open"`, etc.); calm tabular English base UI + Simplified Chinese (Rule 16), no emoji | `T01, T02, T03, T07, T15, T16, T18, A01, A02, A04, A06, A10` |
| `FEATURE-SPEC` §9.1 | US stocks, ETFs, and listed options scope only (no futures, FX, bonds, crypto, funds, multi-currency, or 10Y yield); read-only `SPX/NDX/RUT/VIX` strip switching to `SPY/QQQ/IWM` ETF stand-ins outside regular hours (`VIX` `Closed`) | `T01, T13, T15, A01, T10, T20` |
| `FEATURE-SPEC` §9.2 | `HOURS-SPEC.md` 23-hour order trading hours: `Regular hours / Extended hours / 24/7` (`A51`; before it four choices), 8:00 PM–8:00 PM 5-segment coverage bar & sentence, dimmed incompatible choices with verbatim reasons (`sv 228` Early gate, options RTH-only, working orders immutable hours), 8:00 PM ET (Sunday 6:00 PM) trade-date roll | `T02, T03, T14, T18, A04, A05, A06, T10, T20` |
| `FEATURE-SPEC` §9.3 | Multi-day fill & cancellation provenance: `ExecutionFilter.lastNDays=7` + Keel daily ledger + IB Flex/CSV statement import with per-day `Today (from IBKR)` / `Recorded by Keel` / `IB statement` pills | `T07, T14, T16, A02, A09, T10, T20` |
| `FEATURE-SPEC` §9.4 | `LOCK-SPEC.md` redesigned privacy lock screen: hides all account/price/status data, 2-digit hour clock with centered colon (or `Q-L6-Stock` approved round-6 candle lock cover), Touch ID or 6-char PIN returning to prior view | `T08, T19, A09` |
| `FEATURE-SPEC` §9.5 | Liquid Glass toolbar rules: toolbar `Lock` button next to `Bell` (`⌘L`), `Settings` opened via `Keel › Settings…` (`⌘,`) only (no toolbar gear), bare account/`PAPER`/session text, no green dot, no light/dark button | `T15, A01, A09, A10` |
| `FEATURE-SPEC` §9.6 | Liquid Glass macOS 27 refinements: auxiliary `Settings` window (`⌘,`), persistent top connection banner + `Frozen` tags (kept after reconnect until dismissed), per-area inline `Undo` note (`⌘Z`), `⌃⌘S` sidebar shortcut, no critical controls pinned solely to window bottom edge | `T07, T14, T15, T19, A01, A09, A10` |
| `LIQUID-GLASS-RULES.md`, `MACOS27-MEASURED.md`, `GLASS-KIT.md` | Two-layer glass-over-Graphite visual system, measured macOS 27 metrics, recipes `R1`–`R10`, `KG` menus/shortcuts/phrase book, accessibility modes | `T15, A01, A02, A06, A09, A10` |
| `CHART-KIT-SPEC.md`, `DATA-KIT.md` | Chart frame/indicator/payoff/pattern math and canonical `Fri Dec 4 2026, 1:52 PM ET` (`DU0000000`) dataset | `T01, T02, T03, T04, T05, T13, T14, A03` |
| `IB-INTERFACES.md` | Clean-room IB Gateway `v100+` framing, Protobuf (`sv >= 213`, floor `sv 221`, Early `sv 228`) & classic codecs, pacing & 95/100 line budget, `MockGateway`, and `IBBroker` | `T09, T10, T11, T12, T20` |

### 3.2 `design/r13/` Documents (Every File Mapped)
| `r13` Document | Scope | Milestones |
|---|---|---|
| `PANEL.md` (`PANEL-v1.md` superseded) | 520 pt docked & floating Space Quick Look (`Peek`) panel, rules `R1`–`R12`, 24 pt Bezier rail de-collision, and all 11 preview kinds | `T04, T17, A05` |
| `TICKET.md` | Centered Large Order Window sheet replacing right drawer (left chart + book/option quote, right 2-column form, in-window Review) | `T03, T18, A06` |
| `ORDER-TYPES.md` | 18 stock/ETF & 10 option order types, 6 flat groups, `OPG` derivation, 8 verbatim dimmed reasons, `More from IB` | `T03, T18, A06, T10, T20` |
| `ORDER-WINDOW-TYPES.md` | Per-type field table, bidirectional inert matrix `R1`–`R8`, `MODK` modify field map, price isolation `D10`/`S2`, warnings `W1`–`W10` | `T03, T14, T16, T18, A02, A06` |
| `ALERTS2.md` | `1180 × 744` `New Alert` sheet, 33 condition kinds in 9 subject-filtered groups, inline editable tokens, 5-day 1h preview chart & counts | `T06, T19, A08` |
| `ALERTS.md`, `ALERT-CONDITIONS.md` | Live alert engine, event semantics, 0.05% re-arm band, quiet windows, repeat rules, post-fire commands, closed-gap scan (`Q-A-Add` popover retired by `ALERTS2.md`) | `T06, T15, T19, A08` |
| `LOCK-SYMBOLS.md` (`LOCK-LIST.md` superseded) | Lock picker chooses only (9 built-in + 20 user US stocks/ETFs in added order, `NVDA` fallback); add/remove solely in `Settings › Privacy and Security › Lock Screen Stocks` | `T08, T13, T19, A09` |
| `LOCK6-IB.md`, `LOCK6-REVIEW.md` | Approved round-6 `Q-L6-Stock` 15m live-last-bar candle lock screen, neutral last tag, time-only X axis, pre-login bar cache, IB symbol search rules | `T08, T13, T19, A09, T20` |
| `LOCK.md`, `LOCK3.md`, `LOCK4.md`, `LOCK5.md` | Earlier lock-screen design rounds superseded by `Q-L6-Stock` (`LOCK6-IB.md` & `ANSWERS.md`), retaining core `LOCK-SPEC.md` PIN/lockout/Touch ID/`Reset Keel` invariants | `T08, T19, A09` |
| `FORMAT.md` | Tabular figures, `U+2212` minus, thousands grouping, non-breaking `4:00 PM` & parentheticals, symbol decimals, compact `vol`/`k` | `T01, T15, T17, A01, A10` |
| `KD-FIX.md` | Non-overlapping 5-session intraday bar intervals and 8:00 PM trade-date roll alignment | `T02, T13` |
| `TOOLBAR-FIX.md` | macOS 27 floating toolbar groups, bare `DU0000000` `PAPER` status text, `List\|Gallery`, Quick Look eye, `Bell + Lock`, trailing search, no gear icon | `T15, A01, A10` |

### 3.3 `design/mockup-src/` and `design/icon/` (Every Part and File Mapped)
| Mockup Path | Surface / Logic | Milestones |
|---|---|---|
| `Q-Peek.src.html`, `README.md`, `app/STAMP.txt`, `app/parts/ORDER.txt` | Full 1440×900 app composition, CSS tokens, 4-place sidebar, toolbar, sheets, popovers, z-order | `T15, A01, A10` |
| `app/core.js` | Central store slices, selection, navigation, `Simulate` actions, command/key router, inline notes & Undo, Peek dispatch (incl. option-contract & trading-day Peek adapters) | `T14, T15, T17, A01, A05` |
| `app/parts/chrome.js` (`.html`, `.css`) | Menu bar, context menus, modal confirmation alerts, `Keyboard Shortcuts` (`?`) sheet, `About Keel` | `T15, T19, A01, A09` |
| `app/parts/strip.js` (`.html`, `.css`) | Market index strip (`SPX`, `NDX`, `RUT`, `VIX`, night ETF proxies, inverse VIX tone, click → Peek index) | `T15, A01` |
| `app/parts/account.js` (`.html`, `.css`) | 6 hero account tiles, 7 detail figures, `Margin Outlook` popover, `What-If` stress bar & chart | `T05, T16, A02` |
| `app/parts/portfolio.js` (`.html`, `.css`) | `Positions`, `Orders`, `Filled`, `Cancelled` tables & `Gallery` tiles, column chooser, drag/resize headers, hover freeze, pencil-edit, hover actions, `Modify…` popover, `Cancel` / `Cancel All`, compact `list` & `working` | `T05, T07, T16, A02` |
| `app/parts/watchlist.js` (`.html`, `.css`) | One list at a time in the sidebar and the Trade pane, popover of lists, sortable heads, auto & scanner lists, column drag/resize, add field, order by dragging, `Manage Lists` (`ANSWERS.md`) | `T07, T16, A01, A03` |
| `app/parts/chart.js` (`.html`, `.css`) | Candle/line chart, intervals & stars, session bands & 8:00 PM lines, MA/Volume/VAP, High/Low callouts, pinned readout, crosshair, Measure, Patterns, draggable draft/order/alert tags, right-click/`⌥`-click alert | `T04, T16, A03` |
| `app/parts/timeline.js` (`.html`, `.css`) | 24h Day Replay bar, P&L curve, event pins, `1×/10×/60×`, monthly P&L calendar popover, right-end `Hide Details` chevron (`⇧⌘Y`) | `T02, T15, T16, A04` |
| `app/parts/detail.js` (`.html`, `.css`) | `Book` (SMART depth + hover-pausable tape), `News` (list, article reader, bulletins), `Facts` (fundamentals + hours bar), `Activity` | `T13, T14, T16, A04` |
| `app/parts/hours.js` (`.html`, `.css`) | 5-session 24h trading-hours bar, live `Now` needle, countdown, and status sentence | `T02, T16, T17, A04, A05, A06` |
| `app/parts/grid.js` (`.html`, `.css`) | `Charts` 1–16 multi-chart grid, set tabs, `Lens` hover/pin, interval & crosshair sync, `Arrange`, `+ Add symbol`, `Pop Out` windows | `T04, T16, A04` |
| `app/parts/options.js` (`.html`, `.css`) | Option Chain (`Calls \| Strike \| Puts`, expiry strip, spot bar, `±1σ` lines, 8-column chooser, `B/S` mode, Exercise) & right-split Strategy Builder + payoff chart | `T04, T18, A07` |
| `app/parts/ticket.js` (`.html`, `.css`) | `1040 × 680` Order Window sheet (left chart + book/option quote, right 18+10 type form, `R1`–`R8`, `Shares/$/Risk $`, hours coverage, bracket, `More from IB`, Modify mode) | `T03, T18, A06` |
| `app/parts/review.js` (`.html`, `.css`) | In-window Order Review (Place, Modify, Close, Combo, Exercise; `IB preview`/`Keel estimate`; `10378` fix; warnings `W1`–`W10`; 0.6 s arming) | `T03, T14, T18, A06, A07` |
| `app/parts/palette.js` (`.html`, `.css`) | `⌘K` Command Palette popover (typed orders, symbols, `replay <time>`, commands, pages) | `T03, T18, A06` |
| `app/parts/alertwin.js` (`.html`, `.css`), `alerts/qa-model.js`, `alerts/conditions.json` | `1180 × 744` `New Alert` / `Edit Alert` sheet, subject picker, 33-kind grouped grid, inline tokens, 5-day 1h preview chart/subpanes/counts, repeat rules | `T06, T19, A08` |
| `app/parts/notifications.js` (`.html`, `.css`) | Toolbar Bell popover (`Notifications \| Alerts`) & `⇧⌘N` 3-column Notifications reading page, filters, `Needs Action`, timeline, sparkline | `T05, T06, T07, T19, A08` |
| `app/parts/settings.js` (`.html`, `.css`) | 6-pane `Settings` window (`⌘,`), pinned titles, inline Undo notes, language picker (Follow macOS, English, Simplified Chinese), draggable Market Strip chips, PIN change, Flex import, Connection & Data Budget meters | `T07, T15, T19, A09` |
| `app/parts/locklist.js` (`.html`, `.css`) | `Settings › Privacy and Security › Lock Screen Stocks` (`+` 400 ms search popover, `"In the list"` rows, `-`/Delete with Undo, offline guard) | `T08, T13, T19, A09` |
| `app/parts/lock.js` (`.html`, `.css`), `app/parts/redact.css` (`redact.html`, `redact.ready`) | `Q-L6-Stock` opaque candle lock cover, `is-locked` window redaction, 15m live-last-bar chart, stock picker, 6 PIN cells, lockout, Touch ID, `Reset Keel` | `T08, T19, A09` |
| `app/parts/inspector.js` (`.html`, `.css`) | Selection facts, inline Modify form, parked drafts, replay-moment `"this moment"` activity feed | `T17, T19, A05` |
| `inc/r13/panel.js`, `panel.css`, `panel-bar.html`, `panel-cmds.html`, `panel-details.html`, `panel-facts.html`, `panel-head.html`, `panel-stage.html`, `panel-tabs.html` | Peek shared stage (`QP`), 24 pt Bezier leader rail (`36 pt` pitch), tabs, fact rows, hours coverage bar, command bar | `T04, T17, A05` |
| `inc/r13/kinds/{position.js,optionpos.js,optionpos.css,optionpos-time.html,symbol.js,booknews.html}` | Peek kinds 1–3: stock/ETF position (`QK1`), option position + calendar time-left strip (`QK2`), stock/ETF symbol + Book/News (`QK3`) | `T17, A05` |
| `inc/r13/kinds/{order.js,fill.js,cancelled.js,cancelled.css,cancelled-marks.html}` | Peek kinds 4–6: working order (`QK4`), fill on trade date (`QK5`), cancelled order with active-span fade & end cap (`QK6`) | `T17, A05` |
| `inc/r13/kinds/{notification.js,notification.css,index.js,several.js,several.css,several-table.html}` | Peek kinds 8, 10, 11 (plus kind 7 option contract & kind 9 trading day in `core.js`): notification + rejected-stop bracket (`QK8`), strip index (`QK10`), `Several` multi-position comparison (`QK11`) | `T17, A05` |
| `kit/keel-data.js` | Deterministic `DATA-KIT` v1.1 market universe, `DU0000000` account, positions, orders, fills, cancellations, bars, chains, depth, prints, news, scanners, formatters | `T01, T02, T03, T05, T13, T14` |
| `kit/keel-chart.js` | `CHART-KIT` frame scaling, ticks, candles/line/area, session shading, VAP, depth bars, payoff curves, pattern geometry | `T04, A03, A05, A07, A08, A09` |
| `kit/keel-ui.js` | `KU` popover placement, drag threshold & `Escape` cancel, forgiving `price`/`qty`/`step`, `keepOrder`, `undo` | `T03, T05, T07, T15, T16, T18, A01` |
| `design/icon/{icon-layers.svg,icon-light-512.png,icon-dark-512.png,icon-light-source.png,icon-dark-source.png}` | Layered SVG and 512 px Light/Dark app icon sources assembled into `build/Keel.app` and `About Keel` | `A01, A09, A11` |

---

## 4. Risks

1. **Headless AppKit off-screen rendering & macOS 27 APIs (Rule 15):** `scripts/snapshot.sh` must render 1440×900 Light and Dark PNGs with `lum(light) - lum(dark) >= 20` (`check-snapshots.py`) without ordering any `NSWindow` onto the owner's screen. Off-screen `NSView` trees do not always inherit effective `NSAppearance` or Liquid Glass backdrop fills automatically; `A01` must wrap each snapshot render in `NSAppearance.performAsCurrentDrawingAppearance` over an explicit opaque Graphite root layer and fall back gracefully if any macOS 27 beta glass API requires an active window server backing store.
2. **Localization in `swift build` (Rule 16):** `.xcstrings` catalogs require Xcode's `xcstringstool`, which plain `swift build` may not invoke; bundling UTF-8 `.lproj/Localizable.strings` via SwiftPM `resources` (`Bundle.module`) avoids Xcode-only steps.
3. **Behavioral drift between `SimulatedBroker` and real IB Gateway quirks (`IB-INTERFACES.md` §7):** `24/7` (`10378` for a stock that is not traded around the clock), `BAG` combo what-if (`360`), `$LEDGER-` currency keys, `Cushion` fraction vs percent, tick `21` volume units, SMART `useRTH=0` omitting the 8:00 PM bar, and `SNAP MID`/`SNAP MKT`/`TRAIL MIT` offset signs have conflicting IB documentation. `KeelBroker` normalizes these inside `SimulatedBroker` (`T14`) and `IBBroker` (`T20`) so `KeelCore` and `KeelApp` stay insulated.
4. **Wire-number verification & Rule 13 socket prohibition:** Public IB pages omit numeric message IDs, `MIN_SERVER_VER_*`, and `.proto` field tags; `T09`–`T10` must verify every constant against read-only `reference/` (Rule 3). Because Rule 13 forbids `Network`/`NWConnection`/socket APIs anywhere in `Sources`, the final IB block terminates cleanly at `IBTransport`; a ~60-line live TCP `IBTransport` adapter is added only when the owner lifts Rule 13 for real Gateway testing.
5. **Shared IB pacing and 100-line ceiling (`T11`, `T20`):** A 16-chart grid, live option chain, and 33-kind alert watcher can easily exceed 100 market-data lines or 60 historical requests / 10 min; ref-counted `conId` sharing and shedding alert-only lines first on error `101` are essential.
6. **Core Graphics redraw density:** Simultaneous 16-tile charts, Bezier rail de-collision (`PANEL.md`), and 5-day 1h indicator backtests (`ALERTS2.md`) must precompute geometry in `KeelDomain`/`KeelCore` value structs and draw via lightweight `CALayer`/CGPath batches without main-thread frame drops.

### A186 Range and Interval on Charts and in the Order Window (`ui`, after `A163`)

The second half of `A157`: the other charts tell a range from an interval too.

- **The bar of Charts:** five groups of glass with 16 points between them. In a narrow page whole groups go to a second or third row, and none is cut off.
- **One button elsewhere:** a tile, a window of its own and the order window open one menu with two parts, Range and Interval. With Sync › Interval on, a small tile shows only the words.
- **Kept apart:** Charts, each window, each tile and the order window keep their own range, in the layout file and in the file for another Mac. An earlier Keel that reads such a layout takes its usual interval where it does not know the name.
- **Without a jump:** the interval that is lit already puts only the range out, and the candles stay where they are. A tile that is a small line cannot be moved, so it goes back to the usual length of its interval.
- **Over a review:** a price drew the review anew and closed the menu each time. Now only a review that opens or closes does that (found when the step was joined).

### A196 A Weekend on the Chart Carries Its Own Dates (`ui`, after `A186`)

IB trades a weekend as a part of Monday's trade date, so a chart wrote Monday's date over Saturday's candles. The time axis now asks the schedule which candles belong to a weekend and names them by their own days.

- **The words:** `Dec 26–27`, `Oct 31–Nov 1`, and the first day alone where there is little room, in both languages.
- **What stays:** the trade date of a candle, how candles are cut, sums and orders. A candle of four hours that reaches over Sunday 9 PM belongs to the weekend, and Monday begins with the next one.
- **Without a weekend nothing changes:** 5,312 texts and pictures of charts are the same byte for byte as before the step.
- **One change on other days too:** the tip of a dot in the preview of an alert names the day of its clock time, so Sunday 9 PM is `Dec 27`.
- **Left:** the date button under the chart, Filled, Activity, the dates above the preview of an alert, and Trading hours today.

### A182 The Same Safety Elsewhere, First Part (`ui`, after `A172`)

What `A166` and `A172` did for the rows of Portfolio and the previews now holds for the bell, the order book and the option chain.

- **Bell:** rows are kept by the identity of their alert or notice, no more by their number. Press and release must meet on the same button of the same row. A notice opens on the release.
- **Order book:** the press keeps the price and the side, the release inside the book fills them in. There is no wait, because the book moves all the time.
- **Option chain:** a leg is added on the release. After another expiration, symbol, set of columns or number of rows a click counts only after 0.6 seconds; quotes never cause that.
- **Left for a later step:** Activity, the watchlists, Add Symbol and History.

### A195 The Marks of an Option Stay in Sight (`ui`, after `A165`)

`A165` alone hid the mark of an order or of a sent exercise on some rows. Every mark now stands whole on the first or the second line, in a wide and in a narrow window and beside the docked preview.

- **Names:** where there is no room the contract is written shorter, never without symbol, strike and right. Two contracts that would read alike keep their dates, with the year where only that tells them apart.
- **Prices:** a new price measures no text. Only when it has more characters than its column holds are the columns laid out again, and they grow only.
- **Wide windows:** the same pixel for pixel as before `A165`.

### A198 At the Weekend No Place Says That Today Is Monday (`ui`, after `A196`)

Finishes what `A196` left open: every remaining surface beside the chart now asks `ChartDayBlock.of` instead of writing Monday's trade date while Saturday or Sunday is live.

- **Five places:** the timeline date button shows the playhead's calendar day (`Sat, Dec 26`); Portfolio › Filled and Trade › Activity head the weekend under `Weekend, Dec 26–27` (with weekdays on every timed weekend row and weekend alerts sorted by their own moment); the alert preview header ends on `Dec 26–27`; and Trade › Facts writes `Trading hours, Mon, Dec 28 (from IBKR)`.
- **Multi-day sessions:** every session spanning more than a day names both weekdays from `start` and `end` (`Fri 8:00 PM to Sun 9:00 PM ET`, or Monday on a holiday) in Facts, coverage bar tooltips/VoiceOver, Peek, order hints, and Portfolio's `Trading hours` column (sorted chronologically by start).
- **Wrapping and widths:** `Localizer.nonBreakingClock` keeps times, weekdays, zone, and span connectors intact so narrow rows break before `to` / the Chinese equivalent and never split a clock; `SymbolActivityView` caches its time-column width per list change; and Portfolio's `Trading hours` column fits without cutting under `A195`.
- **Live clock and parity:** `beginNewDayAtMidnight()` also wakes at weekend boundaries without adding a timer; weekday runs stay byte for byte the same except the four `facts_sun9pm_*` texts where the weekend row now names both weekdays.

### A199 A Wide Window Keeps the Buttons in the Row (`ui`, after `A195`)

`A165` moved the buttons of Orders to a second line in a wide window as well when an option or a mark made a column wide, and a long type of order pushed out TIF and Hours.

- **Without a docked preview** the columns give way in the order of before `A165`: distance first, then a long name of an order takes two lines, then TIF and Hours. The buttons stay in the row. The second line is for windows where even that does not fit.
- **Cancelled and Filled** follow the same rule. A reason that is cut stands whole in the help tag.
- **Orders that are done today:** the button to replay no longer covers the time.

### A197 The Result Cards Are Plain Rectangles (`ui`, after `A189`)

All 30 styles have square corners and fill the picture, in the preview, in the list of styles and in the file. Copy and Save give the same opaque picture of 960 x 1360 pixels.

- **Still open, from the prototype:** at a result of zero some styles keep words of a gain (5, 6, 14); five digits touch a line (8); a long name of a company touches the umbrella on a short sale with a loss (2); the row of the amount stands low (27).

### A202 No Missing Piece in Any Candle Chart (`logic`, after `A198`)

The owner's chart of SPX went from 4 PM straight to 9:30 AM: Keel asked every index for regular hours only.

- **One rule for all charts:** an index is asked like a stock, and what comes is drawn. Only a whole answer over a normal trading day without a candle outside regular hours switches Extended Hours off for it, for that trade date; the choice for stocks stays.
- **Questions:** the end of a question about the past is written in UTC, more than 365 days go out as years, and a refusal that cannot change (321, 10314) is not asked again by scrolling. The chart says that no older candles came.
- **Kept candles of an index** are judged day by day; a day without its night is asked for again, and nothing on the disk is deleted.
- **The replay row** always spans the whole trade date, whichever symbol the chart shows.
- **Open:** the real Gateway (`docs/dev/reports/A202.md`, the list of what to try).

### A204 Both Wicks of the Newest Candle (`ui`, after `A202`)

The newest candle is drawn by itself (`A138`) and lost its upper wick. Now both are drawn.

### A161, A162 A Time Zone and 12 or 24 Hours (`ui`, after `A204`)

Both go together: alone, one half of the app would speak of another time than the other.

- **One clock for what is shown** (`ShownClock`, handed through `Localizer`): twelve choices of a zone, System among them, and 12 or 24 hours. New York with 12 hours is the default and reads as before, letter for letter.
- **New York stays underneath:** trade dates, sessions, alerts, storage, the log, exports and every byte to IBKR. A typed time is changed into New York time before it is kept, for the day on which it falls, also over a change to or from summer time.
- **Another day is named:** a time whose day differs from the one it stands under has its weekday, and Review shows the New York time of a Good after as well.
- **An alert at a time** can have any time; it sounds once for its trade date, also when its few minutes of grace pass 8:00 PM.

### A192 About, and Looking for a New Version (`ui`, after `A162`)

- **The last page of Settings** has the icon, the version, one button and what is new. The window About is gone; Keel, About Keel and Keel, Check for Updates... lead to the page.
- **One file may use the network beside the IB client** (`ReleaseTransport.swift`, rule 13): https, GitHub's hosts only, checked again at every redirect, no cookies, at most 1 MB.
- **Only the app opened in the ordinary way has an address.** Tests, pictures, hidden copies and rehearsals have none, and open no browser.
- **Open:** a real answer of GitHub. Putting it in place is `A193`.

### A205 The Running Week and Month in a Silence (`logic`, after `A192`)

- **While IBKR's history does not answer**, the weeks or months after the last kept one come from the kept daily candles. The line under the chart says so; they are never kept, and no question more is asked.
- **Older candles** of weeks to years come twenty years at a time, and no question goes over sixty. The week or month at the joint is drawn once.
- **Open:** how many years a real Gateway gives at once.

### A201 TWS Beside IB Gateway (`logic`, after `A205`)

- **The two names** stand together in Settings, Connection, on the start page and where the connection fails. All other texts speak of IBKR or of the connection.
- **The settings of the program are asked for and not waited for:** TWS gives none. Read-Only API may therefore be shown a moment after the connection stands; until then IBKR refuses an order with 321.
- **Keel begins with 95 lines** and goes down by itself after 101.
- **Open:** a real TWS (`docs/dev/HOOKUP.md`).

### A206 Undo Right After a Change of an Alert (`logic`, after `A201`)

- **⌘Z waits** for a change of an alert that is still on its way to the disk, and takes back this change. When the disk refuses it, the change before it stays.
- **Held to it:** adding, editing, deleting, on and off, Not Again Today, Move Level, and adding or dragging on the chart. Lists, columns, settings and imported trades followed with `A207`.
- **Found at joining:** in English the State column of Orders and the line of Modify Order kept New York's time after another zone or 24 hours was chosen.

### A207 Undo Right After Any Other Change (`logic`, after `A206`)

- **One count of what is on its way** (`ChangesOnTheWay`) for everything that Undo can take back: lists, symbols, columns, settings, notices, removed statements. Undo and Redo go one after the other.
- **Only the disk keeps Undo waiting,** never an answer of IBKR. Drafts of orders come with `A185`.

### A193 Putting a New Version in Place (`ui`, after `A207`)

- **Download** only from GitHub's own hosts, with the exact length and the digest of the release.
- **Proof:** the signature, the team and the identifier are those of the running app; it is looked at twice before the change and once after it. `Security` is used in `CodeProof.swift` alone, to check signatures (`RULES.md`, rules 21 and 22).
- **Change:** `KeelPlacer`, a small program inside the app, exchanges the two folders in one step when Keel has ended. If the new one does not say within a minute that it stands, the old one is put back.
- **A copy without a certificate** opens the page of the release.
- **Open:** a formal release needs one `.zip` with GitHub's digest and `KeelPlacer` signed before the app; nobody has tried a really signed one.

### A200 Words, Dates and Counting of the Result Cards (`ui`, after `A193`)

- **A result of zero** has calm words in all 30 styles; styles 2, 5, 8 and 27 were drawn better.
- **The date of a card:** at the weekend the day of the calendar, else the trade date. It is only written so: every trade counts on its trade date.
- **One rule for periods** (`TradePeriod.days`) for History and the cards.

### A203 A Smooth Preview in All Styles (`ui`, after `A200`)

- **Whatever a filter draws is a finished picture** in the page (108 of them, 5.83 MB together), made by `docs/dev/cards/build.py`; the pages are never changed by hand. A page that nobody sees draws no frame.
- **Copy and Save** take the card in four strips, each until two in a row are the same, and save nothing otherwise.
- **Open:** the memory of style 12 with a loss, a screen of 1x, Reduce Motion with the setting of the system.

### A208 No Ring After a Click, Two Lines in About (`ui`, after `A203`)

- **A click leaves no blue ring** on the link of About, on Auto of the chart, on the track of the replay and on the empty list of the lock screen. The keyboard draws it. The frame in the option chain stays: it says which contract B and S take.
- **About** has one line for the version and one for the state. The card and the button stay where they are in every state.

### A171 `Do not ask again today` Works, and Stays Safe (`ui`, after `A208`)

- **It counts only where one press is proven to mean one order** (`askCancelOrder(id:mayRest:)`): a row of Positions and Orders, Delete, the menu of a row, the preview. The tiles of the gallery and Activity on Trade go on asking.
- **Only for a plain cancel** (`warningBeforeCancel(of:)`): whatever the question warns of is asked about every time, without the box.
- **The second press of a double click**, and any press within 0.6 seconds after something over the page has closed, cancels nothing while Keel does not ask.

### A194 One Set of Icons, the Prototype's (`ui`, after `A171`)

- **`Sources/KeelUI/Icons/`** holds the path data of the prototype letter by letter; `KeelDrawing.drawIcon` is the only way to an icon. `KeelIcon.named(_:)` knows the names that KeelCore gives its notices; one it does not know draws nothing and stands in the log, so a test looks up every symbol that KeelCore names.
- **What is filled gets two empty points beyond its corners:** a window cuts a filled path softly at its bounds, and round dots looked square.
- Replay This Moment kept Apple's symbol until it became a button with words (`A190`).

### A185 No Draft Goes Without a Word (`ui`, after `A194`)

- **A click in the order book** opens the kept draft with the clicked price, as it does with an open one (and with the clicked side: `A212`). A clicked price no longer follows the market.
- **Whatever replaces a touched draft records it** (`recordDiscard`), and Undo waits for that record. Undo and Redo leave a newer draft of the same contract alone.
- **Never offered again:** a draft whose order was sent and has no answer.

### A212 The Order Window Opens as Clicked (`ui`, after `A185`)

- **What was clicked decides side, symbol and contract,** never a kept draft; `turned(_:to:)` is the only code that turns one. `reports/A212.md` lists every way that opens the window.
- **A window that closes as it was opened changes nothing** (`draftThatStays`): what Keel filled in is no draft, and a kept draft stays as it was.
- **A trigger that is reached already** is said in the order window for Market if Touched too.

### A184 No Price Is No Price on the Chart of the Order Window (`ui`, after `A212`)

- Without a price of the stock the chart of the order window and of an exercise shows a dash and no tag, line or `Latest`; the last candle only decides the scale. An old price says of when it is.

### A191 Every Notice Reads to Its End (`ui`, after `A184`)

- The capsule takes the free width up to 400 points; after that whole last parts stay away, never half a word. IBKR's own words are never shortened. `EveryNoticeReadsToItsEndA191Tests` wants a sample of every `notice.*` text; the 30 kinds in `endsEarlier` may be shortened without a failure.

### A210 Undo Right After Clear in the Order Window (`ui`, after `A191`)

- Command-Z there takes back typing first, then the Clear of this very draft, and nothing else. Nothing happens in the review, while an order is on its way and behind the lock.

### A209 Seven Places as in the Prototype (`ui`, after `A210`)

- The measures are in `reports/A209.md`. A drafted order is black and white on every chart (tone `draftEntry`), and its tag begins with Buy or Sell.

### A211 No Price Is No Price on Every Chart (`logic`, after `A209`)

- `PriceOfNow` is the one rule for every chart but two: the lock screen keeps the grey tag of the last candle, and the order window keeps the rule of `A184`. Alerts sound as before.

### A190 Replay This Moment in Words, Buttons Beside One's Own Columns (`ui`, after `A211`)

- The widths alone decide whether the buttons of the chosen row take a second line, with columns of one's own too. The pause of 0.6 s before a moved button counts (`A166`) is unchanged.

### A213 A Result Card Leaves the Lists Alone (`ui`, after `A190`)

- `KeelScrollView` keeps the style of the choice in System Settings, whoever asks for another one: AppKit does it without a notice as soon as a web view draws. Tests that want a wide bar set `styleForTests`.

### A216 A Stop That Goes After It Was Said to Work (`logic`, after `A213`)

- A closing order is given up while the cancel of its stop has no answer. Keel may say meanwhile that the stop still works; when IBKR cancels it after all and the position is left without one, that is an unread warning with a sound, and the open sheet offers Review Again.
- The record of such a stop goes only when the closing order has left, the position is gone, the stop has filled, or its end was told. It survives an outage and a new start; without a record the lists that are read again decide.
- The same for a stop that somebody cancelled by hand, alone or with Cancel All, once Keel has said that it still works. Asked for once more, its end is what the person wanted.
- No warning while the stop works, when another stop works for the position, when the position is gone (two seconds are left for that news: a target that fills takes its stop along), and when a day order has run until the end of its day. A stop for a part of the shares counts as a stop, as everywhere.
- The end of a list keeps its free room when AppKit reads the rows again: until now it jumped by 10 points, and the buttons under the pointer were shut for 0.6 s (`A166`).
- It looks again every second until the end is clear. `NotificationItem.sign` keeps the red sign for what stands under Order, and no switch for orders silences a position without its stop.

### A214, A215 Candles of Hours Begin Anew with Each Session (`logic`, after `A216`)

- `SessionCandles` is the only place of the rule: 1, 2, 3, 4 and 8 hours count from the beginning of a session and end with it; Early and Overnight are one night. They are folded from half hours: Keel no longer asks IBKR for candles of an hour. `reports/A215.md`.

### A217 Five Small Faults (`ui`, after `A215`)

- `discardChange(ofOrder:)` puts a dropped change of a working order on the list for Undo; it comes back only while the order works on the same terms, and nothing is sent. `reports/A217.md`.

### A218 The Login Is in Use Elsewhere (`logic`, after `A217`)

- One chart asks for all of them, after 15 to 300 seconds; the first answer, or the prices when they come back, wakes the others (`MarketHub+A218.swift`). `reports/A218.md`.

### A219 A Card That Lives Goes On Moving (`ui`, after `A218`)

- `keel.show` in `card.js` writes only what differs into the page. `reports/A219.md`.

### A220 A Stop That Is Cancelled Outside Keel (`logic`, after `A219`)

- Told like the late end of a stop (`A216`): two seconds are left for the news about the position, and nothing is said when the target filled, the position is gone, the stop was changed, its time was over, or Keel has cancelled it itself.
- Several stops are added up; those of one group count once, those held for an entry not at all (`KeelStore.stopCoverage`).
- `config/watched-stops.json` keeps the stops at work, apart for every account. It is written when they change and never while the lists are incomplete, and it is no part of the file for the other Mac.
- "Cancelled outside Keel." stands there only when IBKR calls the order cancelled. An order that no list names any more is `CompletedOrder.isEndedUnseen`: nobody knows why it went. A day order belongs to the day on which it was first seen. `reports/A220.md`.

### A221 The Button That Drops a Changed Order (`ui`, after `A219`)

- The tag keeps one width, so that nothing moves with the pointer, and the gap between the tag and the button does nothing. `reports/A221.md`.

### A222 A Disk Image, and an Update Tried With the Real Signature (`build`, after `A219`)

- `scripts/package-dmg.sh` and the step "Try the update with the real signature" of the workflow. The shared part, `release-common.sh`, runs in zsh and in bash: no variable may be called `status` there. `reports/A222.md`.
