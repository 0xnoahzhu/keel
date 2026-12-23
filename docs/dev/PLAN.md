# Keel Development Plan

Native macOS 27 trading client for US stocks, ETFs, and their listed options (plus view-only US indices), built with Swift 6.4, Swift Package Manager, and programmatic AppKit (no SwiftUI, no `.xib`/`.storyboard`, no third-party packages, no socket or network code in `Sources` or `Tests`). Every feature and the complete AppKit interface are built and verified first on deterministic simulated data (`SimulatedBroker`); the clean-room IB Gateway wire client and `IBBroker` adapter form the final block, and nothing above the broker boundary depends on them.

---

## 1. Architecture

### 1.1 Swift Package Manager Targets
`Package.swift` uses `swift-tools-version: 6.4`, targets `.macOS("27.0")`, enables Swift 6 strict concurrency across every target, and declares zero external `.package` dependencies (Rules 1, 2, 12–17).

| Target | Kind | Depends On | System Frameworks | Purpose |
|---|---|---|---|---|
| `KeelDomain` | Library | — | `Foundation` | Immutable `Sendable` entities (`Contract`, `Quote`, `Bar`, `Order`, `Position`, `AccountFigures`, `AlertRule`, `Watchlist`, `NotificationItem`), trading hours, 18+10 order types & review math, chart geometry, indicators, patterns, option strategy math, portfolio/what-if/risk alerts, `KeelClock`, and the single `KeelBroker` protocol. |
| `KeelStorage` | Library | `KeelDomain` | `Foundation`, `CryptoKit`, `Security`, `LocalAuthentication` | Configurable-root `DiskStore` (watchlists, 6-pane settings, 90-day notifications, daily fill/cancel ledgers, IB Flex XML/CSV importer, contract/bar caches, per-area `UndoStack`) and `LockManager` (salted PIN via `SecretStore`, exponential lockout, `BiometricAuth`, `Reset Keel`, `LockSymbolList`). |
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
- **Silent tests and snapshots (Rule 15):** Audio chimes (`SoundOutput`), macOS notifications (`UserNotifier`), Keychain (`SecretStore`), Touch ID (`BiometricAuth`), and disk paths (`DiskStore` root URL) sit behind `Sendable` protocols. Tests and `--snapshot` inject silent in-memory/temp-dir implementations so runs never open a visible window, play audio, post to Notification Center, prompt Touch ID/Keychain, or touch `~/Library`.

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
  3. `events()` gives every caller a stream of its own that starts with the current state (connection, gateway information, account, positions, orders), so nothing falls between a first read and the stream. Connection, account, position, order and execution events are never dropped. For a slow reader quotes, books and greeks are merged to the newest per contract, so memory stays bounded. Put this into one reusable `BrokerEventHub` in `KeelDomain/Broker`, used by `SimulatedBroker` now and by `IBBroker` in `T20`.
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
  4. *Secrets and Touch ID:* `KeychainSecretStore` and `LocalAuthenticationBiometricAuth`, which exist. Without a sensor, or when the check is not possible, the button is not offered and the PIN is asked for; it never unlocks without a check. The service name of the Keychain is the identifier of the bundle.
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
- **Goal:** a damaged file, a refused Keychain or a statement from IB costs nobody their data, and the lock cannot be walked round.
- **Findings:** money-3 money-5 money-6 money-7 money-8 money-9 money-11 keeping-1 keeping-2 keeping-3 keeping-16
- **How:**
  1. *A file that cannot be read is put aside* (a name with the date beside it), never deleted; what can be read of it is kept, line by line; one notification names it. A file of a newer version is left alone.
  2. *Reset Keel* does what its question promises: the broker is disconnected and everything of the account leaves the screen before the lock screen goes; Keel is then as on its first day, and the connection is made again by the person. On the simulated market that is a fresh start of the example day.
  3. *A Keychain that gives nothing* leads to the lock screen with the reason and `Try Again`, never to an app without a window. A lock that fails to close counts as closed.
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
  6. *Accounts:* a statement of another account than the connected one is refused in the window, with both numbers masked as everywhere. The simulated market has no account of its own: there History shows the invented trades of the prototype until the person imports a statement, and then only what was imported, whatever its account is. The invented trades are never written into the person's database.
  7. *A trade whose symbol or day the market cannot give* (delisted, renamed, an expired option, a day outside the simulated market) has its row, its tile and its preview without a chart and says so; Replay This Moment is dimmed with the reason.
- **Pictures:** `portfolio-history`, `portfolio-history-result`, `portfolio-history-statements`, `portfolio-history-gallery`, `portfolio-history-preview`, `portfolio-history-empty`, `portfolio-import`, `portfolio-import-wrong-file`, `portfolio-past-day`; `portfolio-filled`, `trade-replay*`, `peek-trading-day*` and `settings-connection` change.
- **Not yours:** the lists of positions and orders (`A44`), the chart (`A43`).

### A43 — Finished Candles Are Kept, and the Chart Draws Only What Changed (`ui`, after `A39`, `A41`)
- **Goal:** a chart that was seen before stands there at once, IBKR is asked only for what is missing, and moving the pointer costs next to nothing.
- **How:**
  1. *The store* (`caches/candles.sqlite`, layer of `A41`): candles by contract, kind of price, interval and hours, with the trade dates that are complete. Only whole finished trade dates out of a historical answer are kept, never the running candle, never one that Keel built from ticks, never a running day, week or month. Finished means that the last session of that trade date is over by the clock of the broker.
  2. *Reading:* the chart, the small charts, the preview and the lock screen take what is there first and ask the broker only for the missing end (and for the missing older part when somebody scrolls back). One question can serve several of them. A gap is asked for, not drawn over.
  3. *Trust:* the first answer for a series is asked with a few candles more than needed; where they overlap with kept ones and a price differs (a split, a correction), what was kept of that contract is thrown away and asked for again. Volumes that differ replace the old ones.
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
- **Yours:** `Sources/KeelUI/Layers/`, `Sources/KeelApp/Workspace/`, `SettingsViewModel`, `LockScreenViewModel`, the account of `Sources/KeelSimulate/`.

### A48 — Fractions of a Share Are Shown (`ui`, after `A42`, `A44`, `A45`)
- **Goal:** a holding with a fraction (dividends that were reinvested, orders in dollars placed elsewhere) stands in Keel as IBKR has it.
- **How:**
  1. IBKR sends positions and fills as decimals; Keel cuts them to whole shares today. The exact quantity goes from the wire to the position, the fill, the averages, the sums, the preview and the alerts; it is shown with up to four decimals and without zeros at the end.
  2. IBKR takes no orders with a fraction over its interface (10243). Close, Reduce and the buttons by percent work with whole shares, and the review says what stays: "0.0371 shares stay. IBKR sells them only in its own apps."
  3. The simulated market gets no fraction in its canonical day; a test market has some.
- **Tests:** a position of 10.0371 shares through mapper, store, table, preview, order window and alert; closing sells 10.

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
| `FEATURE-SPEC` §9.2 | `HOURS-SPEC.md` 23-hour order trading hours: `Regular hours / Extended hours / Early / Early + Day`, 8:00 PM–8:00 PM 5-segment coverage bar & sentence, dimmed incompatible choices with verbatim reasons (`sv 228` Early gate, options RTH-only, working orders immutable hours), 8:00 PM ET (Sunday 6:00 PM) trade-date roll | `T02, T03, T14, T18, A04, A05, A06, T10, T20` |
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
3. **Behavioral drift between `SimulatedBroker` and real IB Gateway quirks (`IB-INTERFACES.md` §7):** `Early + Day` (`10378`), `BAG` combo what-if (`360`), `$LEDGER-` currency keys, `Cushion` fraction vs percent, tick `21` volume units, SMART `useRTH=0` omitting the 8:00 PM bar, and `SNAP MID`/`SNAP MKT`/`TRAIL MIT` offset signs have conflicting IB documentation. `KeelBroker` normalizes these inside `SimulatedBroker` (`T14`) and `IBBroker` (`T20`) so `KeelCore` and `KeelApp` stay insulated.
4. **Wire-number verification & Rule 13 socket prohibition:** Public IB pages omit numeric message IDs, `MIN_SERVER_VER_*`, and `.proto` field tags; `T09`–`T10` must verify every constant against read-only `reference/` (Rule 3). Because Rule 13 forbids `Network`/`NWConnection`/socket APIs anywhere in `Sources`, the final IB block terminates cleanly at `IBTransport`; a ~60-line live TCP `IBTransport` adapter is added only when the owner lifts Rule 13 for real Gateway testing.
5. **Shared IB pacing and 100-line ceiling (`T11`, `T20`):** A 16-chart grid, live option chain, and 33-kind alert watcher can easily exceed 100 market-data lines or 60 historical requests / 10 min; ref-counted `conId` sharing and shedding alert-only lines first on error `101` are essential.
6. **Core Graphics redraw density:** Simultaneous 16-tile charts, Bezier rail de-collision (`PANEL.md`), and 5-day 1h indicator backtests (`ALERTS2.md`) must precompute geometry in `KeelDomain`/`KeelCore` value structs and draw via lightweight `CALayer`/CGPath batches without main-thread frame drops.
