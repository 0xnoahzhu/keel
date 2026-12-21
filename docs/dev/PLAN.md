# Keel Development Plan

Native macOS 27 trading client for US stocks, ETFs, and their listed options over IB Gateway. Built with Swift 6.4, Swift Package Manager, and AppKit (no SwiftUI, no third-party dependencies). During development, no test, script, or executable connects to IB Gateway or TWS; all tests run deterministically against an in-memory mock transport.

---

## 1. Architecture

### 1.1 Swift Package Manager Targets
`Package.swift` uses `swift-tools-version: 6.4`, targets `.macOS(.v27)` (or `.macOS("27.0")`), enables Swift 6 strict concurrency on every target, and declares zero external `.package` dependencies.

| Target | Kind | Depends On | System Frameworks | Purpose |
|---|---|---|---|---|
| `KeelDomain` | Library | — | `Foundation` | Immutable `Sendable` models (`Contract`, `Quote`, `Bar`, `Order`, `Position`, `AccountFigures`, `AlertRule`, `Watchlist`, `NotificationItem`), trading hours, order validation & sentences, chart geometry, indicators, option payoff math, risk alerts, `KeelClock`. |
| `KeelWire` | Library | `KeelDomain` | `Foundation` | `IBTransport` protocol, `v100+` length-prefix framing, classic NUL-delimited field codec, custom binary Protocol Buffers wire reader/writer, server-version gates, and typed request/response message schemas. |
| `KeelIB` | Library | `KeelDomain`, `KeelWire` | `Foundation` | `IBClient` actor: handshake state machine, 30 s `reqCurrentTime` heartbeat, request/order ID allocator, token-bucket & sliding-window pacing queues, 100-line market-data budget manager, error classifier, reconnect replay. |
| `KeelSocket` | Library | `KeelWire` | `Foundation`, `Network` | Production `NWSocketTransport` (`NWConnection` TCP). Isolated in its own target so no test target or mock runner links `Network` or references Gateway ports. |
| `KeelStorage` | Library | `KeelDomain` | `Foundation`, `CryptoKit`, `Security`, `LocalAuthentication` | Configurable-root disk store (watchlists, settings, 90-day notifications, daily fill/cancel ledgers, IB Flex/statement importer, contract/candle caches, multi-step `UndoStack`) plus `LockManager` (6-char PIN, lockout, Touch ID protocol, `Reset Keel`, lock stock list). |
| `KeelMock` | Library | `KeelDomain`, `KeelWire` | `Foundation` | Paired in-memory `MockTransport` byte pipes and deterministic `MockGateway` actor serving the `DATA-KIT` v1.1 universe (`DU0000000`) and replaying a full 24-hour trade date. |
| `KeelCore` | Library | `KeelDomain`, `KeelIB`, `KeelStorage` | `Foundation` | `ReplayEngine`, `@MainActor KeelStore` coordinating live/mock streams, `AlertEngine` runner, `⌘K` command dispatcher, and view-models for all Peek preview panel kinds. |
| `KeelApp` | Executable | `KeelCore`, `KeelMock`, `KeelSocket` | `AppKit`, `QuartzCore`, `UserNotifications` | AppKit phase only: macOS 27 Liquid Glass windows, toolbars, tables, `CALayer` charts, Peek preview panel, Order Window, Settings window, and Lock screen cover. |
| `*Tests` | Tests | Respective target + `KeelMock` | `Foundation`, `Testing` | `KeelDomainTests`, `KeelWireTests`, `KeelIBTests`, `KeelStorageTests`, `KeelCoreTests`. Never depend on `KeelSocket` or `KeelApp`. |

### 1.2 Transport Abstraction and Mock Gateway
```swift
public protocol IBTransport: Sendable {
    func connect() async throws -> AsyncThrowingStream<Data, Error>
    func send(_ bytes: Data) async throws
    func disconnect() async
}
```
`IBClient` reads and writes raw wire bytes exclusively through `IBTransport`. `MockTransport.makePair()` creates two cross-wired `AsyncThrowingStream<Data, Error>` endpoints in memory: one attached to `IBClient`, one to `MockGateway`. Every test exercises real `KeelWire` framing and Protobuf/classic serialization byte-for-byte without opening any OS socket. `NWSocketTransport` in `KeelSocket` is compiled by `swift build` but never instantiated in tests or automated runs.

### 1.3 Concurrency Model
- **Strict isolation:** All domain entities, wire messages, and UI snapshots are immutable `Sendable` `struct` or `enum` values.
- **Actors for stateful I/O:** `IBClient`, `MockGateway`, and `DiskStore` are `actor` types serializing socket buffers, pacing queues, subscription maps, and atomic file writes.
- **Pure synchronous engines:** Trading-hours math, order checks, chart frames, technical indicators, payoff curves, and single-step alert evaluation are pure synchronous functions over `Sendable` inputs—fast, deterministic, and trivially unit-tested.
- **Main-actor store:** `KeelStore` is `@MainActor`, consuming async streams from `IBClient` and `KeelClock`, updating immutable state slices, freezing table row order while a pointer hovers (`keepOrder`), and driving AppKit views on the main thread without data races.
- **Deterministic time:** Every timer, arming delay (0.6 s review), lockout countdown, and replay tick goes through `KeelClock: Sendable` (`SystemClock` in production, `TestClock` with manual `advance(by:)` in tests).

### 1.4 Disk Storage Layout
In production, `DiskStore` writes under `~/Library/Application Support/Keel/`, split into two trees so **Forgot PIN? → Reset Keel** (`LOCK-SPEC.md` §5) can wipe settings, caches, logs, and PIN while preserving user data. In all tests, `DiskStore` receives an ephemeral temporary directory URL and a mock `SecretStore`, writing nothing to the user's home folder or repository.
- **`data/` (kept on Reset Keel):**
  - `watchlists.json` — shared Watchlist / Charts sets, order, hidden flags for `All` / `Held` / `With alerts`, scanner lists.
  - `alerts.json` — user alerts, armed/re-arm state, quiet-time timestamps, current trade-date fire history.
  - `notifications.json` — notification history retained for 90 days; deleting a notification never deletes fills/orders.
  - `lock-symbols.json` — `Added by You` lock-screen symbols (up to 20 US stocks/ETFs) and active lock symbol.
  - `ledger/<account>/fills.jsonl` & `cancelled.jsonl` — Keel's recorded fills (`source: .keel`), imported IB Flex/statement fills (`.statement`), and daily cancelled orders (kept from first connect, since IB serves today's cancellations only).
  - `ledger/held-option-bars/` — intraday bars recorded by Keel for held options so expired contracts remain replayable.
- **`config/`, `caches/`, `logs/` & Keychain (cleared on Reset Keel):**
  - `config/settings.json` — 6 Settings panes, column orders/widths, window frames, popped-out chart set layouts.
  - `caches/contracts.json`, `market-rules.json`, `lock-bars.json` — cached `ContractDetails`, `PriceIncrement` tables, and last 15m lock-chart candles for pre-connect launch while locked.
  - `logs/keel.log` — redacted diagnostic log (never logs account IDs, keys, or personal strings).
  - **macOS Keychain (`SecretStore`):** PBKDF2-HMAC-SHA256 salted 6-char PIN verifier, failed-attempt count & lockout deadline (persisted across relaunch), and optional Flex Query token.

### 1.5 How AppKit Sits on Top Later
`KeelApp` is a thin presentation layer over `@MainActor KeelStore`, following `LIQUID-GLASS-RULES.md` (macOS 27) and Peek (`r13`):
- **Two visual layers:** System Liquid Glass for navigation/controls (`NSToolbar` with `.tabs`-role page switcher, bare `DU0000000` / `PAPER` / session status text, badged bell + Lock item group, expandable search field; edge-to-edge glass `NSSplitViewItem` sidebar; system menus, popovers, alerts) over opaque Graphite content views (`NSTableView`, `CALayer` charts, sheets).
- **Peek preview panel (`PANEL.md`):** Pressing `Space` (`⌘Y`, toolbar eye, or context-menu Quick Look) opens a 520 pt opaque column beside the list; the table/gallery reflows into the remaining width so nothing is covered. Dragging its title bar detaches it into a floating `NSPanel`; double-clicking docks it home.
- **Large Order Window (`TICKET.md`, `ORDER-WINDOW-TYPES.md`):** Replaces the right drawer. Opens centered (~880 × 600) over a dimmed window with live quote, draggable-line chart, and book on the left, 18-stock / 10-option type form on the right, and in-window Review (0.6 s arming delay).
- **Lock cover (`LOCK-SPEC.md`, `LOCK-LIST.md`):** Opaque full-window `NSView` drawing 15m candles, neutral last-price tag, time on the X axis only, stock picker, and 6 PIN cells + Touch ID while hiding underlying views from Accessibility (`setAccessibilityHidden(true)`).

---

## 2. The IB Client

### 2.1 Public IB TWS API Web Pages Read (Read-Only, No Downloads or Agreements)
- Handshake & framing: `https://www.interactivebrokers.com/docs/tws-api/doc/architecture.md`, `.../doc/connectivity/establishing-an-api-connection.md`, `.../doc/connectivity/e-reader-thread.md`, `.../doc/next-valid-id.md`, `.../doc/connectivity/broken-api-socket-connection.md`
- Protocol Buffers & schemas: `https://www.interactivebrokers.com/docs/tws-api/protobuf/introduction.md`, `.../protobuf/place-order-request.md`, `.../protobuf/tick-price.md`, `.../protobuf/tick-size.md`, `.../protobuf/tick-option-computation.md`, `.../protobuf/config-request.md`, `.../protobuf/update-config-request.md`, `.../protobuf/execution-filter.md`, `.../doc/setting-management.md`
- Server versions & release notes: `https://www.ibkrguides.com/releasenotes/api.htm` (2025–2026 production release notes: 10.35.01 through 10.53.01), `https://www.interactivebrokers.com/docs/tws-api/doc/notes-limitations/requirements.md`
- Pacing & market-data limits: `https://www.interactivebrokers.com/docs/tws-api/doc/pacing-limitations.md`, `.../doc/md/market-data-limitations.md`, `.../doc/md/live-ticks.md`, `.../doc/contracts/stock-symbol-search.md`, `.../doc/market-scanner/understanding-market-scanners.md`, `.../doc/accounts/summary.md`, `https://www.interactivebrokers.com/docs/market-data/market-data-lines.md`, `.../nasdaq-market-depth.md`

### 2.2 Bidirectional Messages Needed by Keel (`IB-INTERFACES.md`)
- **Session, time & Gateway config:**
  - *Client → Gateway:* `StartApiRequest`, `ManagedAccountsRequest`, `IdsRequest`, `CurrentTimeRequest`, `CurrentTimeInMillisRequest` (`sv 197`), `ConfigRequest` (`sv 219`), `UpdateConfigRequest` (`sv 221`).
  - *Gateway → Client:* `ManagedAccounts`, `NextValidId`, `CurrentTime`, `CurrentTimeInMillis`, `ErrorMessage` (with `errorTime` `sv 194`, `advancedOrderRejectJson`), `ConfigResponse`, `UpdateConfigResponse`.
- **Contracts, chains & price rules:**
  - *Client → Gateway:* `ContractDataRequest` (`reqContractDetails`), `CancelContractData` (`sv 215`), `MatchingSymbolsRequest`, `SecDefOptParamsRequest`, `MarketRuleRequest`, `SmartComponentsRequest`.
  - *Gateway → Client:* `ContractData` (`tradingHours`, `liquidHours`, `orderTypes`, `marketRuleIds`, `minTick`, `stockType`, `ineligibilityReasonList`), `ContractDataEnd`, `SymbolSamples`, `SecDefOptParameter`, `SecDefOptParameterEnd`, `MarketRule`, `SmartComponents`.
- **Live quotes, option greeks, depth & time-and-sales:**
  - *Client → Gateway:* `MarketDataTypeRequest` (1..4), `MarketDataRequest` (generics `100, 101, 105, 106, 165, 225, 232, 233, 236, 292, 318, 411, 456, 577, 595, 623`), `CancelMarketData`, `CalculateImpliedVolatilityRequest` & cancel, `CalculateOptionPriceRequest` & cancel, `MarketDepthRequest` (`isSmartDepth=true`) & cancel, `MarketDepthExchangesRequest`, `TickByTickRequest` (`Last`/`AllLast`, stocks only) & cancel.
  - *Gateway → Client:* `MarketDataType`, `TickPrice` (bid/ask/last/high/low/close/open/mark/52wk/auction/NAV), `TickSize` (decimal string size, OI, avg vol), `TickOptionComputation` (ticks 10–13, 53), `TickGeneric` (halted 49, HV 58), `TickString` (last trade time 45/88, RTVolume/VWAP 48, dividends 59, exchange letters 32/33/84), `TickReqParams`, `TickSnapshotEnd`, `TickNews`, `MarketDepth`, `MarketDepthL2` (both handled), `MarketDepthExchanges`, `TickByTickData`.
- **History, volume profile, scanners & news:**
  - *Client → Gateway:* `HistoricalDataRequest` (`TRADES`, `ADJUSTED_LAST`, `OPTION_IMPLIED_VOLATILITY`, `SCHEDULE`, `keepUpToDate`) & cancel, `HeadTimestampRequest` & cancel, `HistogramDataRequest` & cancel, `HistoricalTicksRequest` (`BID_ASK` at fill time) & cancel, `ScannerParametersRequest`, `ScannerSubscriptionRequest` & cancel, `NewsProvidersRequest`, `HistoricalNewsRequest`, `NewsArticleRequest`, `NewsBulletinsRequest` & cancel.
  - *Gateway → Client:* `HistoricalData`, `HistoricalDataUpdate`, `HistoricalDataEnd`, `HistoricalSchedule`, `HeadTimestamp`, `HistogramData`, `HistoricalTicksBidAsk`, `ScannerParameters`, `ScannerData`, `NewsProviders`, `HistoricalNews`, `HistoricalNewsEnd`, `NewsArticle`, `NewsBulletin`.
- **Orders, previews, fills, commissions & exercise:**
  - *Client → Gateway:* `PlaceOrderRequest` (18 stock / 10 option types, `BAG` combos, `whatIf=true` previews, brackets via `parentId`/`transmit`, conditions, `Adaptive` & algos, adjustable stops, `includeEarly` at `sv 228`), `CancelOrderRequest` (`OrderCancel`), `GlobalCancelRequest`, `OpenOrdersRequest`, `AllOpenOrdersRequest`, `AutoOpenOrdersRequest` (client 0 opt-in), `CompletedOrdersRequest`, `ExecutionRequest` (`lastNDays=7` / `specificDates`), `ExerciseOptionsRequest`.
  - *Gateway → Client:* `OpenOrder` (carrying `OrderState` before/change/after & `OutsideRTH` margins, `commissionMin`/`Max`, `rejectReason`, `suggestedSize`, `warningText`), `OpenOrdersEnd`, `OrderStatus` (`whyHeld`, `mktCapPrice`), `OrderBound`, `CompletedOrder`, `CompletedOrdersEnd`, `ExecutionDetails` (`isLiquidation`, `pendingPriceRevision`), `ExecutionDetailsEnd`, `CommissionAndFeesReport`.
- **Account, positions & P&L:**
  - *Client → Gateway:* `AccountSummaryRequest` & cancel, `AccountDataRequest` (`reqAccountUpdates` on/off), `PositionsRequest` & cancel, `PnLRequest` & cancel, `PnLSingleRequest` & cancel.
  - *Gateway → Client:* `AccountSummary`, `AccountSummaryEnd`, `AccountValue` (stripping `$LEDGER-`, reading `BASE`, `Leverage-S`, `DayTradesRemainingT+1..T+4`, `PostExpiration*`, `SettledCashByDate`), `PortfolioValue`, `AccountUpdateTime`, `AccountDataEnd`, `Position`, `PositionEnd`, `PnL`, `PnLSingle`.

### 2.3 Handshake, Framing, Server Versions, Classic & Protobuf Encoding, and Pacing
1. **Handshake & framing (`v100+`):** Client sends literal `"API\0"` (4 bytes) followed immediately by a 4-byte big-endian UInt32 length-prefixed ASCII range `"v221..228"` (or `"v193..228"` if classic fallback is enabled). Gateway replies with one 4-byte big-endian length-prefixed frame `<serverVersion>\0<connectionTime>\0`. Only after reading `serverVersion` does the frame decoder start, because payload headers depend on `serverVersion >= 201`. Client then sends `StartApiRequest(clientId, optionalCapabilities: "")`. Outbound calls wait until `NextValidId` arrives; if `ManagedAccounts` has not arrived 2 s after `NextValidId`, client sends `ManagedAccountsRequest`. Request IDs start at `1_000_000_000` so they never collide with `orderId`.
2. **Server versions:** IB's API reports only an integer `serverVersion`, never the Gateway build (`10.50.1k`). Following `IB-INTERFACES.md` §8, Keel's default minimum is **`sv 221`** (Stable 10.50+: every request/response is Protobuf from `213`, full `OrderState` from `195`, `ExecutionFilter.lastNDays` from `200`, `ConfigRequest`/`UpdateConfigRequest` from `219`/`221`). `Early` and `Early + Day` require **`sv 228`** (Latest 10.53+). `BAG` combo what-if is attempted on any `sv` and falls back to `"Keel estimate"` on error `360`.
3. **Classic vs Protocol Buffers encoding:** Every post-banner frame is `[4-byte BE length][payload]`.
   - *Classic (`sv < 201`, and handshake reply):* NUL-delimited UTF-8 fields `<decimalMsgId>\0<field1>\0...`, using empty strings or `Int32.max`/`Int64.max`/`Double.greatestFiniteMagnitude` for unset fields (`-1`/`-2` for uncomputed greeks).
   - *Binary ID & Protobuf (`sv >= 201`):* Payload starts with a **4-byte big-endian binary `rawMsgId`**. When `rawMsgId > 200` (`PROTOBUF_MSG_ID = 200`), the message ID is `rawMsgId - 200` and the remaining bytes are standard binary Protocol Buffers wire format (`varint`, `64-bit`, `length-delimited`, `32-bit`). In TWS API 10.40+ (`sv >= 213`, and 10.50/10.53), **all** requests and responses—including `StartApi`, order flow, streaming `TickPrice`/`TickSize`/`TickOptionComputation`, history, account/positions, and `Config`—use Protobuf. Per IB's Protobuf Introduction, `ProtoWriter` **never serializes unset/unused fields**. `ClassicFieldCodec` stays in `KeelWire` for the handshake frame and optional `< 213` compatibility tests.
4. **Pacing & budgets:** Outbound queue enforces `45 msg/s` (under IB's `lines / 2 = 50 msg/s` default; halves to `22 msg/s` for 10 s on error `100` so 3 strikes never drop the socket). Market-data allocator caps at `95` of `100` shared lines (ref-counted per `conId`; alert-only lines shed first on error `101`), `3` depth streams, `3` tick-by-tick streams (`<= 5%` of lines, max 1 request per contract per 15 s), `10` scanners (`<= 50` rows), `reqMatchingSymbols` spaced `>= 1.0 s`, `2` account summaries (3-min IB refresh), and historical queue enforcing `< 60` requests per 10 min (`BID_ASK` counted twice), `> 15 s` between identical requests, and `< 6` requests per contract/exchange/tickType within 2 s.

### 2.4 What Must Be Confirmed Against the Official TWS API Source (`reference/`) Before Trusting
IB's public web pages omit wire-level numbers. Before any real Gateway connection is ever attempted by the owner, read-only inspection of official TWS API 10.53 source (`reference/`) must confirm:
1. Exact **numeric outbound and inbound message IDs** (especially `100..108`: `CancelContractData`, `CurrentTimeInMillis`, `ConfigRequest`/`Response`, `UpdateConfigRequest`/`Response`) and whether `StartApiRequest` uses binary `71 + 200` at `sv >= 213`.
2. Exact **`MIN_SERVER_VER_*` integer constants** (`176..228`) and which `serverVersion` IB Gateway Stable `10.50` negotiates.
3. Exact **`.proto` field tag numbers, wire types, `optional` presence vs defaults, and repeated/sub-message layouts** for every message in `protobuf/*.md` (e.g., `Order` fields `1..147` incl. `includeEarly`/`conditionsIncludeEarly`, `ExecutionFilter.specificDates` type discrepancy, `TickSize.size` string format, `OrderCondition` encoding, and 10.53 `OrderState` fields).
4. Exact **unset-value sentinels inside Protobuf** (how explicit `0`, `false`, or `""` is distinguished from "do not modify / unset" in `PlaceOrderRequest` and `UpdateConfigRequest`, and greek sentinels `-1` / `-2` / `DBL_MAX` in `TickOptionComputation`).

---

## 3. Milestones of the Logic Phase (No Interface, No Gateway)

Every milestone is a single self-contained coding-agent task of a few hours, depends only on accepted tasks, runs mock-only tests, and ends only when `swift build && swift test && zsh docs/dev/accept.sh` passes and `docs/dev/reports/T<nn>.md` is written.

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

### T05 — Portfolio, Account Figures, What-If Stress Test, and Risk Alerts
- **Goal:** Compute live position rows, underlying grouping, beta-weighted SPY delta from daily bars, 18 account figures (live `reqPnL` vs 3-min `asOf` snapshot, cushion 25%/10% bands, look-ahead & post-expiry, `$LEDGER-` normalization), `−20%..+20%` What-If stress curves, and position-derived option risk alerts.
- **Depends on:** T03, T04.
- **Files:** `Sources/KeelDomain/Portfolio/{PortfolioCalculator,AccountProjection,WhatIfEngine,OptionRiskEvaluator}.swift`, `Tests/KeelDomainTests/PortfolioAndAccountTests.swift`.
- **Public interface:** `PortfolioCalculator.rows(positions:quotes:orders:dailyBars:) -> [PositionRow]`, `AccountProjection.make(raw:livePnL:now:) -> AccountView`, `WhatIfEngine.simulate(movePct:ivShift:days:portfolio:account:) -> StressScenario`, `OptionRiskEvaluator.evaluate(positions:quotes:today:) -> [RiskAlert]`.
- **Tests:** Pin canonical `DATA-KIT` v1.1 figures (account day P&L `+5,640.20`, NVDA `+3,295.00`, TSLA put `−20.00`, 3-position net-liq share `92.9%`), pointer-hover `keepOrder` stability, full-close stop cancellation list, stress curve & risk alerts.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T06 — Alert Engine and Humane Repeat Rules
- **Goal:** Implement `ALERTS.md` & `ALERT-CONDITIONS.md`: 20 first-version condition items (30 conditions incl. 1-sec `FastMoveWindow` and 6 indicators), event semantics (no instant fire on creation/resume when already true), family re-arm bands & quiet times, `Turn Itself Off` / `Once a Trading Day` / `Every Time`, `Not Again Today`, `Move Level`, repeat coalescing, Do Not Disturb, locked redaction, and missed-while-closed 1m-bar gap check.
- **Depends on:** T02, T04, T05.
- **Files:** `Sources/KeelDomain/Alerts/{AlertCondition,AlertRule,AlertEvaluator,FastMoveWindow,MissedAlertScanner}.swift`, `Tests/KeelDomainTests/AlertEngineTests.swift`.
- **Public interface:** `public struct AlertEngineState: Sendable`, `AlertEvaluator.step(state:input:now:schedule:) -> (AlertEngineState, [AlertFireEvent])`, `MissedAlertScanner.scan(alerts:barsBySymbol:closedInterval:) -> [MissedAlertSummary]`.
- **Tests:** Walk the 5 scripted `Q-A-Add` NVDA 185.00 price steps (`185.02, 184.86, 185.10, 184.88, 185.06`) across all 3 repeat rules verifying exact sound/silent reasons (`184.90` dip band, 5-min quiet window, 8:00 PM ET trade-date roll), indicator once-per-bar cap, DND, frozen/delayed handling, and closed-gap summary.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T07 — Watchlists, Settings, Ledgers, Statement Import, and Undo Storage
- **Goal:** Build `KeelStorage` disk persistence (temp-dir root in tests): shared Watchlists / Charts sets, 6-pane `SettingsStore`, multi-step `UndoStack` with per-area inline notes, 90-day `NotificationStore`, daily fill/cancelled `OrderLedger` with IB Flex/CSV statement import and per-day `DataSourceTag` (`IB Gateway` / `Recorded by Keel` / `IB statement`), and contract/bar caches.
- **Depends on:** T03.
- **Files:** `Sources/KeelStorage/{DiskStore,WatchlistStore,SettingsStore,UndoStack,NotificationStore,OrderLedger,StatementImporter}.swift`, `Tests/KeelStorageTests/StorageAndUndoTests.swift`.
- **Public interface:** `public actor DiskStore`, `public struct UndoStack<State: Sendable>: Sendable`, `OrderLedger.mergedFills(ibFills:range:today:) -> [TradeDayGroup<FillRecord>]`, `StatementImporter.parseFlexXML(_:)` / `parseCSV(_:)`.
- **Tests:** Watchlist/Charts set rename/reorder/delete + `⌘Z`/`⇧⌘Z` redo, 90-day notification pruning, Wednesday 8:14 PM fill grouped under Thursday trade date with honest source tags, crash-safe atomic write recovery in temp dir.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T08 — Lock State, PIN Security, Lockout, Reset Keel, and Lock Symbol List
- **Goal:** Implement `LOCK-SPEC.md` and `LOCK-LIST.md` in `KeelStorage`: salted PBKDF2 6-char PIN verification via `SecretStore`, Touch ID via `BiometricAuth` protocol, 5-attempt exponential lockout (30 s doubling to 15 m, persisted across relaunch), message priority order, idle/launch auto-lock, `Reset Keel` (`Type RESET` preserving `data/`), and `LockSymbolList` (9 built-in + up to 20 user US stocks/ETFs, `BRK.B`→`BRK B`, undoable remove).
- **Depends on:** T02, T07.
- **Files:** `Sources/KeelStorage/Lock/{LockManager,SecretStore,LockSymbolList}.swift`, `Tests/KeelStorageTests/LockAndPinTests.swift`.
- **Public interface:** `public protocol SecretStore: Sendable`, `public protocol BiometricAuth: Sendable`, `public struct LockState: Sendable`, `LockManager` methods `typeCharacter(_:)`, `unlockWithBiometrics()`, `lock()`, `resetKeel(confirmation:)`, `addSymbol(_:)`, `removeSymbol(_:)`.
- **Tests:** 6th-char auto-submit (`123456` unlocks, spaces rejected, Caps Lock warning), 5 wrong PINs → 30 s→60 s..15 m lockout surviving reload, picker usable during lockout, `Reset Keel` wiping `config/`+`caches/`+PIN while keeping `data/`, list cap at 20 + double-remove guard + `⌘Z`.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T09 — IB Client Layer 1: Transport, Framing, Classic, and Protobuf Wire Codecs
- **Goal:** Build `KeelWire` core framing (`"API\0"`, 4-byte BE frame length, handshake reply, 4-byte binary `rawMsgId` with `+ 200` Protobuf offset), `MockTransport` byte-stream pair, `ClassicFieldCodec`, zero-dependency `ProtoReader`/`ProtoWriter` (omitting unset fields), and `IBServerVersion` (`176..228`).
- **Depends on:** T01.
- **Files:** `Sources/KeelWire/{IBTransport,IBFrameCodec,ProtoCodec,ClassicFieldCodec,IBServerVersion}.swift`, `Sources/KeelMock/MockTransport.swift`, `Tests/KeelWireTests/WireCodecTests.swift`.
- **Public interface:** `public struct IBFrameCodec: Sendable`, `public struct ProtoWriter: Sendable`, `public struct ProtoReader: Sendable`, `public struct ClassicFieldCodec: Sendable`, `public struct IBServerVersion: Sendable, Comparable`.
- **Tests:** Fragmented/coalesced TCP chunk reassembly over `MockTransport`, varint/zigzag/fixed64/double/string/nested sub-message round-trips, zero-bytes emitted for `nil` optional fields, classic NUL-field & sentinel decoding.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T10 — IB Client Layer 2: Typed Request and Response Message Schemas
- **Goal:** Encode and decode all bidirectional IB messages listed in §2.2 (Protobuf for `sv >= 213`, plus classic fallback codecs for handshake and `< 213` compatibility), and add isolated `KeelSocket` (`NWSocketTransport`, compiled only, never linked by tests).
- **Depends on:** T02, T03, T09.
- **Files:** `Sources/KeelWire/Messages/{SessionMessages,ContractMessages,MarketDataMessages,HistoryScannerNewsMessages,OrderMessages,AccountPositionMessages}.swift`, `Sources/KeelSocket/NWSocketTransport.swift`, `Tests/KeelWireTests/MessageSchemaTests.swift`.
- **Public interface:** `public enum IBRequest: Sendable`, `public enum IBEvent: Sendable`, `IBMessageCodec.encode(_:serverVersion:) throws -> Data`, `IBMessageCodec.decode(frame:serverVersion:) throws -> IBEvent`.
- **Tests:** Golden byte-level round-trips for every `IBRequest` and `IBEvent` (all 18+10 order types, `BAG` legs, conditions, `OrderState` OutsideRTH margins, `TickSize` decimal strings, `-1`/`-2` uncomputed greeks, `ConfigResponse`, `sv 228` `includeEarly` gate).
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T11 — IB Client Layer 3: Session Actor, Pacing, Line Budget, and Recovery
- **Goal:** Implement `IBClient` actor in `KeelIB`: handshake (`NextValidId` gate + 2 s `ManagedAccounts` fallback), 30 s `reqCurrentTime` heartbeat detecting hung connections, `PacingScheduler` (45/s rate with error-100 halving, 60/10m history window with `BID_ASK` 2× & 15 s/2 s rules, 1 s symbol-search debounce), `MarketDataBudget` (95/100 shared ref-counted lines, shedding alerts on 101), error router (`321`, `354/10167`, `10197`, `1100/1101/1102/2110`, farms), and reconnect subscription replay.
- **Depends on:** T10.
- **Files:** `Sources/KeelIB/{IBClient,PacingScheduler,MarketDataBudget,IBErrorClassifier}.swift`, `Tests/KeelIBTests/IBClientSessionTests.swift`.
- **Public interface:** `public actor IBClient`, `public func events() -> AsyncStream<IBClientEvent>`, typed methods `placeOrder(_:whatIf:)`, `subscribeQuote(_:generics:)`, `fetchHistory(_:)`, `searchSymbols(_:)`, `fetchConfig()`.
- **Tests:** Out-of-order `ManagedAccounts` after `NextValidId`, hung-socket timeout after 2 missed heartbeats, 61st history request queued/paced without error 162, error 100 halving throughput, line 96 shedding background alert stream, full subscription restore on `1101` vs kept on `1102`.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T12 — Mock IB Gateway Playing a Full Trading Day
- **Goal:** Build `MockGateway` actor in `KeelMock` speaking real `KeelWire` frames over `MockTransport`: serves the `DATA-KIT` v1.1 universe (44 symbols, account `DU0000000`, 8 positions, 4 working orders, option chains, depth, news, 5-session bars) and plays a complete 24-hour trading day (8:00 PM ET Early through After-hours and nightly restart) with realistic order matching, `>= 500`-share partial fills, bracket OCA, `whatIf` margins, `10378` `Early + Day` refusal, `321` Read-Only, delayed `F`/`PFE` lines, and scripted outages.
- **Depends on:** T05, T10.
- **Files:** `Sources/KeelMock/{MockGateway,CanonicalDataset,MockOrderMatcher,TradingDayScenario}.swift`, `Tests/KeelIBTests/MockGatewayDayTests.swift`.
- **Public interface:** `public actor MockGateway`, `public struct MockGatewayConfig: Sendable` (`serverVersion`, `readOnly`, `scenario`), `MockGateway.advanceTo(tradeDay:minute:)`, `MockGateway.simulateOutage(restoreWithDataLost:)`.
- **Tests:** Connect `IBClient` to `MockGateway` via `MockTransport`, step across all 5 sessions of a trade date, place/modify/cancel stock & option orders, verify partial fills, margin rejection 1 tick after `PreSubmitted`, `10378` fix flow, and outage recovery.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

### T13 — Day Replay Engine, App Store Integration, and Peek Preview Models
- **Goal:** Build `KeelCore`: `ReplayEngine` (8:00 PM–8:00 PM timeline, 1×/10×/60× playback, monthly P&L calendar, `canTrade` lock while live `AlertEngine` continues in background), `@MainActor KeelStore` wiring `IBClient`, `DiskStore`, `LockManager`, `AlertEngine`, `UndoStack`, and `PeekPanelPresenter` (view-models for all Peek preview kinds in `PANEL.md` including multi-row kind 11).
- **Depends on:** T06, T07, T08, T11, T12.
- **Files:** `Sources/KeelCore/{KeelStore,ReplayEngine,PeekPanelPresenter,TradingGate}.swift`, `Tests/KeelCoreTests/KeelStoreIntegrationTests.swift`.
- **Public interface:** `@MainActor public final class KeelStore`, `public struct PeekPanelModel: Sendable`, `store.openPeek(selection:)`, `store.startReplay(day:minute:)`, `store.beginOrderDraft(_:)`, `store.openReview()`, `store.confirmReview()`.
- **Tests:** End-to-end trading day through `KeelStore` ↔ `IBClient` ↔ `MockTransport` ↔ `MockGateway`: live ticks, order draft → 0.6 s armed review → fill → ledger persistence, alert fire while replaying a past day (with trading gated), lock/unlock preserving selection, and all Peek preview kinds matching canonical figures.
- **Done command:** `swift build && swift test && zsh docs/dev/accept.sh`

---

## 4. Milestones of the AppKit Phase (Outline Only)

Starts only after `T01`–`T13` are accepted and the owner confirms the open `r13` prototype items.
- **A01 — App Shell & Liquid Glass Chrome:** `KeelApp` target, `NSWindow`, unified `NSToolbar` (`.tabs` switcher, bare `DU0000000`/`PAPER`/session text, badged bell + Lock group, search field), edge-to-edge glass sidebar, full menu bar, persistent connection banner, inline Undo notes, Graphite light/dark + accessibility modes.
- **A02 — Portfolio Page & What-If:** `NSTableView` for Positions / Orders / Filled / Cancelled (drag-reorder/resize columns, pointer-hover freeze, row hover actions), Gallery tiles keeping all 4 tabs, account tiles, margin outlook popover, What-If stress pane.
- **A03 — Chart Renderer & Multi-Chart Grid:** `CALayer`/Core Graphics candle & line view (hollow rising candles, session bands, 8:00 PM separators, draggable order/alert lines, Measure & Patterns), 1–16 `Charts` grid with `Lens`, interval/crosshair sync, pop-out auxiliary `NSWindow`s.
- **A04 — Trade Page, Watchlist & Day Replay Bar:** Watchlist sections/tabs, Manage Lists sheet, draggable market index strip (with ETF night stand-ins), collapsible 24h replay timeline & P&L calendar popover.
- **A05 — Peek Preview Panel:** Docked 520 pt opaque column reflowing adjacent tables/galleries without overlap, detachable floating `NSPanel`, arrow-key walk, plot + 24 pt leader rail, Overview / Book / News / Details tabs across all preview kinds.
- **A06 — Large Order Window, Palette & Options:** Centered ~880 × 600 order window (left chart/book, right 18-stock / 10-option menu & form, in-window Review with 0.6 s arming), Modify popover, Cancel alert, `⌘K` palette popover, Option Chain & Strategy Builder.
- **A07 — Alerts UI & Notifications Page:** Chart right-click / `⌥`-click instant alert, quick alert popover with level chips, sentence-row Alert Editor sheet with dot/ring diagram, bell popover, `⇧⌘N` 3-column reading page, `UNUserNotificationCenter` actions.
- **A08 — Lock Screen, Settings Window & App Icon:** Opaque candle lock cover (`setAccessibilityHidden(true)` on underlying views, 15m chart, stock picker, 6 PIN cells + `LAContext` Touch ID + lockout + Reset Keel), 6-pane Settings `NSWindow`, Shortcuts & About windows, macOS 27 6-appearance layered icon.

---

## 5. Risks, and Questions for the Owner

### 5.1 Risks
1. **Unverified wire numbers without `reference/`:** IB's public docs omit numeric `MIN_SERVER_VER_*` values, message IDs, and `.proto` field tags. `KeelWire` works against `MockGateway`, but every tag and ID must be verified against read-only TWS API 10.53 source in `reference/` before the owner ever connects a real Gateway.
2. **Untested IB Gateway behaviors & doc conflicts (`IB-INTERFACES.md` §7):** `Early + Day` (`includeEarly`) returned `10378` on every live what-if; `ExecutionFilter.lastNDays=7` contradicts IB's "today only" guide; `ConfigRequest` is documented for TWS only; `Cushion` fraction vs percent and tick `21` volume multiplier vs `sv 220` shares conflict in IB's docs; SMART `useRTH=0` omits the 8:00 PM Early bar; `TRAIL MIT`, `SNAP MID`, and `SNAP MKT` are undocumented in the API.
3. **macOS 27 SDK & toolchain alignment:** `RULES.md` specifies Swift 6.4 and macOS 27 (`NSGlassEffectView`, `.tabs` segmented role, `NSMenuItem.preferredImageVisibility`). Logic targets (`T01`–`T13`) import only system non-UI frameworks so `swift test` has no AppKit dependency, but `Package.swift` platform availability must match the host toolchain.
4. **Shared IB pacing & line ceilings:** Multi-chart grids, option chains, indicator alerts, and missed-alert history checks share 100 data lines and 60 history requests / 10 min; central ref-counting and alert-line shedding in `T11` are critical to avoid errors `100`, `101`, and `162`.
5. **GPL v3 boundary on TWS API 10.49+:** Reading `reference/` solely for wire numbers and writing clean-room Swift (`RULES.md` Rule 3) avoids GPL code copying.

### 5.2 Questions for the Owner
1. **Official API reference & server-version floor:** Will read-only TWS API 10.53 source (`.proto` files and `EClient`/`EDecoder` constants) be placed under `reference/` before `T09`/`T10`, and do you approve `sv 221` (pure-Protobuf session messages, Stable 10.50+) as Keel's minimum Gateway version?
2. **Alerts design (`Q-A-Add`, `ALERTS.md` §8 & §10):** Do you approve the alerts design (including replacing instant watchlist `+3%` with the quick popover and removing the visible trash button on alert rows) and its six defaults: (a) `Turn Itself Off` after sounding; (b) `Once a Trading Day` stays silent next trade date unless price dipped back first; (c) `Pre-market to After-hours` default hours; (d) no symbol/price in notifications while locked; (e) 5-minute quiet time for `Every Time`; (f) no alerts on indices (`SPX`, `VIX`)?
3. **Lock screen & stock list (`STATUS.md` #176, `LOCK-LIST.md` §10, `LOCK6-REVIEW.md`):** Do you confirm `Q-L6-Stock` as the single lock screen, should user symbols be added/removed in `Settings › Privacy & Security` (while unlocked, lead's recommendation) or on the lock screen's own picker (`Q-L6-List`), and do the defaults hold (the 9 built-in symbols incl. ADR `TSM`, `NVDA` default, max 20 own symbols kept across `Reset Keel`, no session bands or closed/delayed status labels on the lock chart)?
4. **Order types & one-click exit pair (`ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md` §8.3):** Do you confirm the 18-stock / 10-option order-type menus (leaving the 11 algos beyond IB Adaptive for later), should the order window add a one-click Stop + Target exit pair for an existing position, and should `Snap to Midpoint` / `Snap to Market` offsets subtract on Buy and add on Sell?
5. **Unconfirmed readings (`DECISIONS.md` §4, `FEATURE-SPEC.md` §9):** Do you confirm keeping `SPX`/`NDX`/`RUT`/`VIX` as read-only strip context with `SPY`/`QQQ`/`IWM` stand-ins outside regular hours, using `"Recorded by Keel"` as the third `Filled` source label, and opening Settings only from `Keel › Settings…` (`⌘,`) with no toolbar gear button?
