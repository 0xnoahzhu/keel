# IB Gateway interfaces: what Keel uses, what was wrong, what must be tested

Reference for the Keel design and for development. Keel: a native macOS client for IB Gateway and TWS [2026-12-27, A201]; US stocks, ETFs and their listed options only; ordinary runs admit live accounts as well as paper (forced read-only runs and rehearsals stay paper-only) [2026-12-29, A223].

> **Changed again on 2026-12-17 (written here on 2026-12-22).** IBKR trades US stocks at weekends too, and its order window has three choices: Regular Hours, Extended (23/5), 24/7 Trading. The lines below on Early, Early + Day, `EARLY` and `includeEarly` describe the state before. `docs/HOURS-SPEC.md` has the rules, `docs/dev/GATEWAY-FACTS.md` of the repository what a Gateway answered.

Source notation used in brackets throughout:
- **M** `path` = the official documentation mirror, `keel-work/ib-api-docs/` (paths start `tws-api/` or `market-data/`). `codes.tsv` = `keel-work/ib-audit/extracts/error-codes.tsv` (the mirror's error table).
- **T** `path` = the owner's app Tape 1.3.0, `~/GitHub/tape/`. **ARCH** = T `docs/ARCHITECTURE.md`.
- **RN24 / RN25 / RN26** = IBKR API production release notes 2024 / 2025 / 2026, saved in `keel-work/ib-audit/work/versions/pages/`.
- **P** `name` = audit part file `ib-audit/parts/name.md`. **S** `id` = sceptic verdict (A = orders, B = order states, C = market data, D = account and system).
- Keel docs in this folder: **FS** FEATURE-SPEC.md, **IBC** IB-CAPABILITIES.md, **IBF** IB-FEATURES.md, **IBS** IB-SESSIONS.md, **HOURS** HOURS-SPEC.md.
- "sv" = server version. Every sv number comes from Tape's constants [T `src/main/ib/tws/messageIds.ts`]; the mirror names no server versions [P versions, intro].

"Verified" is used only for something a real Gateway answered. Where an observation by Tape on a real Gateway contradicts a page, the observation is reported as the stronger evidence, and the page is still named.

---

## 1. What was compared, and how

**Sources.** (1) The mirror of IB's TWS API and market-data documentation, fetched 2026-12-13 [M `_manifest.json`, 539 entries]: wire messages (protobuf pages), reference structures, order-type pages, contract pages, guides, error table and 32 dated changelog pages (2023-10-18 to 2026-12-07) [P versions, intro]. (2) IBKR's API release notes 2024-2026 (10.30 to 10.53), fetched read-only 2026-12-13 [P versions, intro]. (3) Tape 1.3.0, released 2026-12-09 [T git `89c321d`], its code and its documentation of what real Gateways answered (paper account at sv 193 until 2026-12-08, then sv 228; one live account for the 23-hour checks) [ARCH:237-271, 468-485]. (4) The Keel design documents listed above.

**Method.** An inventory of every mirror item [`ib-audit/inventory-names.json`] was split into eight areas. Each auditor wrote one row per item: what IB gives, what Tape does, what the Keel design says, a verdict. Their structured summaries are in `ib-audit/audit-results.json`. Four sceptics then re-checked 54 capabilities the designer wants to draw (S A1-A12, B1-B11, C1-C17, D1-D14) against the mirror and Tape, each returning confirmed or partly, with evidence, needs, what is untested, and what the UI must not promise. No sceptic returned "refuted"; the parts of claims they rejected are listed in section 4.

**Verdicts** (as the auditors applied them): KEEP = the design already uses it correctly; ADD = worth adding to the design; FIX = a design document states it wrongly; HOLD = may be useful but must be tested first; PLUMBING = client work the user never sees; SKIP-scope = outside stocks and options; SKIP = no value for Keel.

| Area (part file) | Rows | KEEP | ADD | FIX | HOLD | PLUMBING | SKIP-scope | SKIP |
|---|---|---|---|---|---|---|---|---|
| Order flow (ord-flow) | 109 | 33 | 10 | 2 | 8 | 29 | 14 | 13 |
| Order types (ord-types) | 106 | 19 | 11 | 11 | 2 | 10 | 23 | 30 |
| Order object (ord-object) | 261 | 66 | 30 | 5 | 10 | 32 | 49 | 69 |
| Contracts, options (contracts-options) | 214 | 52 | 27 | 10 | 6 | 40 | 53 | 26 |
| History, scanners, news (md-hist) | 233 | 80 | 37 | 5 | 32 | 48 | 15 | 16 |
| Live market data (md-live) | 296 | 89 | 53 | 5 | 32 | 51 | 20 | 46 |
| Account and system (acct-system) | 321 | 64 | 63 | 2 | 45 | 64 | 36 | 47 |
| Versions (versions) | 191 | 58 | 12 | 9 | 11 | 32 | 19 | 50 |
| **Total** | **1,731** | **461** | **243** | **49** | **146** | **306** | **229** | **297** |

[`ib-audit/audit-results.json`, field `verdicts` per area]

---

## 2. What the design now uses from IB Gateway

Standing: **confirmed** = the sceptic confirmed the claim as drawn; **partly** = the sceptic confirmed it with a correction (given); **untested** = the sceptic's "partly" rests on nobody ever having seen the interface answer on a Gateway, while the documentation supports the drawing. Every row ends with what is still untested. Capabilities a sceptic placed under "not available" (S D14) are in section 6.

### 2.1 Order ticket and review sheet

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| Margin outside regular hours in the IB preview | OrderState `initMarginBeforeOutsideRTH` and 8 sibling fields [M `tws-api/ref/order-state.md:25-33`] | "Margin outside regular hours (IBKR estimate)" or "IBKR sent no outside-hours margin for this order" | sv 195 FULL_ORDER_PREVIEW_FIELDS [T messageIds.ts:45]; API 10.33 [M `tws-api/changelog/2024/12/17.md:12`]; contract lists WHATIF | **untested**: never seen with a value (Tape's paper checks ran at sv 193 [ARCH:328]). They describe the account's expected margin outside RTH, not the order's session. Test: filled for every order? different for Extended / Early? [S A1] |
| Price steps (snap prices and dragged lines) | `ContractDetails.marketRuleIds` [M `tws-api/ref/contract-details.md:30`], reqMarketRule → `PriceIncrement.lowEdge/increment` [M `tws-api/ref/price-increment.md:10-11`]; refusal 110 [codes.tsv] | "Price step 0.05 above 3.00 (from IBKR)" | One reqMarketRule per rule id, cached; rule chosen by its position in validExchanges [M `tws-api/doc/orders/minimum-price-increment.md:30`] | **partly**: Tape never sends reqMarketRule; no answer ever seen. Fixed bands must not be drawn as general rules; no step shown before the rule arrives [S A2] |
| Order types the contract takes | `ContractDetails.orderTypes` [M `tws-api/ref/contract-details.md:12`] | "Not offered by IBKR for this contract" | Code mapping (MIDPX, STPLMT, TRAILLMT, ADJUST, COND…) [T `src/main/ib/tws/__fixtures__/gateway-193.json`] | **partly**: a filter, not a promise: stocks list CASHQTY, which the API refuses (10244) [ARCH:327]. Untested: whether the list varies with session or permissions [S A3] |
| Adjustable stop | `adjustedOrderType`, `triggerPrice`, `adjustedStopPrice`, `adjustedStopLimitPrice`, `adjustedTrailingAmount`, `adjustableTrailingUnit` [M `tws-api/ref/order.md:102-107`] | "At 231.00, IBKR moves this stop to 225.00 (once)" | orderTypes lists ADJUST; parent STP, STP LMT or TRAIL [T `src/shared/orderRules.ts:161`]; trigger on the profitable side (362-364) [ARCH:352] | **partly**: one-time only [M `tws-api/order-types/adjustable-stop-orders.md:8`]. Accepted on paper; never seen to fire; editing on a working order unchecked [S A4] |
| Stop trigger method | `Order.triggerMethod` 0-8 [M `tws-api/doc/orders/trigger-methods.md:11-25`] | "Trigger on: Last (IBKR default for stocks)"; options default double bid/ask [same:25] | None | **partly**: ignored when the stop is held natively [same:38]; 7 is for iBot alerts [same:18]; cannot change on modify [ARCH:379]. Untested: which US stops are simulated [S A5] |
| Valid-by-construction ticket (types, TIF, hours) | TRAIL LIMIT `lmtPriceOffset` [M `tws-api/order-types/trailing-stop-limit.md:21-24`]; MIDPRICE [M `…/ib-algorithms/midprice.md:8`]; algos regular hours [M `…/understanding-algorithmic-orders.md:10`]; `orderRef` [M `tws-api/ref/order.md:37`] | Inert choices with IB's reason: "Regular hours only (IBKR)"; a note field | Rules observed on paper at sv 193: MIDPRICE regular only (321) [ARCH:337]; MIT regular only (2109) [ARCH:330]; MOC/LOC DAY only [ARCH:331]; algos DAY (GTC for Adaptive) [ARCH:349]; FOK options only, IOC/FOK/OPG drop outsideRth (2109) [ARCH:279-282] | **partly**: TRAIL / TRAIL LIMIT / LIT outside RTH answers not recorded; orderRef "intended for institutional customers" and its appearance on fills unchecked; the TIF matrix is not in the mirror [S A6] |
| Suggested size | `OrderState.suggestedSize` [M `tws-api/ref/order-state.md:34`] | "IBKR suggests at most 120 shares" only when sent | sv 195 | **untested**: no value seen; not documented as tied to a margin failure; units unknown [S A7] |
| Cancel-if condition | `conditionsCancelOrder`; six condition types [M `tws-api/order-types/order-conditioning.md:8`]; `conditionsIgnoreRth` [M `tws-api/ref/order.md:111`] | "Cancel if SPY falls below 600 (limit and midprice orders only)" | LMT or MIDPRICE (148) [codes.tsv] | **partly**: set at placement only (a modify silently ignores condition changes [ARCH:350]); refused in Early (10379) [ARCH:268]; never seen to fire [S A9] |
| Trading hours (three choices, HOURS) | `outsideRth`; `Order.includeEarly`; `Contract.exchange=EARLY` for the hours only [M `tws-api/doc/orders/place-order.md:333-367`] | HOURS section 2 | `includeEarly`: sv 228, protobuf only [M `tws-api/changelog/2026/12/1.md:8`] | 24/7 (`includeEarly`): LMT DAY and GTC accepted as a what-if on the paper Gateway 10.50.1l, 2026-12-22; a stock not traded around the clock: 10378 |
| Whole shares; no amount orders | Refusals 10243, 10244 [codes.tsv] | "Whole shares only" | None | **confirmed** (paper, sv 193) [ARCH:360]. Contract details still list minSize 0.0001 [T gateway-193.json] [S A12] |
| Account cannot trade this | `ContractDetails.ineligibilityReasonList` [M `tws-api/ref/contract-details.md:67`] | "IB says your account cannot trade this: <reason>" | sv 186 [T messageIds.ts:36]; API 10.30 [RN24] | **untested**: never non-empty; field texts copied from other fields [M `tws-api/ref/ineligibility-reason.md`]; an empty list proves nothing [S D7] |

### 2.2 Orders and Filled

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| IB's rejection reason | Error 201 text after an Inactive openOrder [ARCH:297]; `OrderState.rejectReason` [M `tws-api/ref/order-state.md:35`] | "Rejected by IBKR: <reason>" / "IBKR gave no reason" | rejectReason sv 195; error path any sv | **partly**: in practice reasons came as 201, 387, 10255, 10378 up to a second after the status; rejectReason never seen [S A8] |
| Modify a working order | placeOrder with same id [M `tws-api/doc/orders/modify-order.md:6`] | Locked session; TIF only DAY⇄GTC or to IOC | Same client id; whole order resent | **partly**: 462 for GTD/OPG changes, 105 venue, 462 includeOvernight [T `src/shared/orderTiming.ts:149-150`; ARCH:289-291]; refusing Regular⇄Extended is Keel's own rule, untested at IB [S A11] |
| Liquidated by IBKR | `Execution.isLiquidation` [M `tws-api/ref/execution.md:20`] | "Liquidated by IBKR" | Possibly Master Client ID to receive it | **partly**: means "IB-initiated liquidation", not "margin call"; guide calls it integer, reference bool; never non-zero [S B1] |
| Held for a short locate | `whyHeld="locate"` [M `tws-api/doc/order-management/order-status.md:74`]; 404 [M `tws-api/doc/error/codes.md:196`] | "Held: IBKR is locating shares to borrow" | Stocks | **confirmed** from docs; never seen live, only in Tape's synthetic test [S B2] |
| Price capped | `orderStatus.mktCapPrice` [M `…/order-status.md:80`]; 2161 [M `…/codes.md:389`] | "IBKR capped this order's price at X; it may not fill" | Any current sv | **partly**: docs say only "if an order has been capped"; 0 = no cap; never seen [S B3] |
| Status words | orderStatus statuses [M `…/order-status.md:135-142`] | "Cancel requested. May still fill until IBKR confirms." | None | **partly**: duplicates normal [same:10]; PreCancelled documented, not handled by Tape; ApiPending (Gateway-held, permId 0) is a Tape observation [T `src/main/ib/orders.ts:53-55`], not in the mirror [S B4] |
| Placed outside Keel | `Execution.clientId` [M `tws-api/ref/execution.md:19`]; reqAllOpenOrders | "Placed in another app. Keel can only cancel it with Cancel all." | Fills of others need Master API client ID [M `tws-api/doc/order-management/master-client-id.md:10`] | **partly**: Mobile/TWS/web orders arrive as order 0, client 0 [ARCH:136]; orderId is not unique, use permId (can be 0) [S B5] |
| Price may be revised | `Execution.pendingPriceRevision` [M `…/execution-details.md:66`]; correction = new execId suffix [same:20,34] | "Price may be revised by IBKR" | API 10.25 [M `tws-api/changelog/2023/10/18.md:8`]; sv 178 | **partly**: flag and correction documented separately; the link is an inference; never seen [S B6] |
| Fills: today from IB, earlier days from an imported activity statement | `ExecutionFilter.lastNDays` (max 7) changes nothing: the Gateway gives the fills of the current New York day only (paper, 2026-12-23, `docs/dev/GATEWAY-FACTS.md`) | "Filled": today; "History": trades of imported statements (`docs/dev/STATEMENT-CSV.md`) | none | **settled** (owner, 2026-12-22) |
| Completed orders today | reqCompletedOrders, `apiOnly` [M `…/completed-orders.md:10,20`] | "Done today: filled, cancelled or rejected (from IBKR)" | Read-Only API off (321 otherwise) [ARCH:101-102] | **partly**: "not retrievable later" is inference; survival across a Gateway restart untested [S B8] |
| Commission | commissionAndFeesReport [M `tws-api/ref/commission-and-fees-report.md:10-13`]; what-if min/max [M `tws-api/ref/order-state.md:21-22`] | "Commission: waiting for IBKR"; "Est. $1.00 – $1.35" | Own executions (or Master Client ID) | **partly**: arrives after the fill [ARCH:175]; what-if sends placeholder 0 first [ARCH:357]; "realizedPNL only on closing fills" undocumented [S B9] |
| Quote at fill time | reqHistoricalTicks BID_ASK [M `tws-api/doc/md/historical-ticks.md:13-16,55`] | "Quote at fill time (to the second): bid / ask" | Level 1; within 3 years; option not expired [M `tws-api/doc/md/market-data-limitations.md:29`] | **partly**: never requested; not documented as NBBO; one-second resolution; option sizes come as 1 [S B10] |

### 2.3 Chart, quotes and watchlist

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| Regular close beside after-hours price | Generic 318 → tick 57 [M `tws-api/doc/md/streaming-data.md:189`] | "Close 4:00 PM 243.10 · After hours 244.02 +0.38%" | Live Level 1 (not on delayed lines) [T `src/shared/sessionQuote.ts:15`] | **confirmed**. Tick 9 rolls to today's close at 20:00 [same:73]. Untested: tick 57 through the night [S C1] |
| Last trade time | Tick 45, delayed 88 [M `…/streaming-data.md:178,220`] | "Last trade 7:58 PM ET" | Default tick; 88 needs build 970+ | **confirmed** [T `src/main/market/tickMap.ts:425-428`]. Untested: updates for night trades [S C2] |
| Delayed / frozen states | reqMarketDataType 2/3/4 [M `tws-api/doc/md/delayed-data.md:10-29`]; 10186 | "Delayed 15–20 min"; "Market closed · last quote from 4:00 PM" | Frozen needs live subscriptions | **partly**: delay stated as 15-20, 10-15 and 15 min on three pages; type 4 streamed type 3 during the session [ARCH:889]; SMART delayed while the primary exchange was live [ARCH:834-836] [S C6] |
| Option volume vs average | Generic 100/101/105 → ticks 29/30, 27/28, 87 [M `…/streaming-data.md:160-163,219`] | "Options volume today 182K · avg 140K" | Underlying's line; 87 build 970+ | **confirmed** [ARCH:758, 1940]; averaging window undocumented [S C7] |
| Auction figures | Generic 225 → ticks 34, 35, 36, 61 [M `…/streaming-data.md:167-169,193`] | "Closing auction (indicative): 2.1M at 243.05 · imbalance 310K" | Subscription not stated | **untested**: Tape marks them unverified; nothing seen around the open or close [ARCH:1945-1946]; imbalance side not documented [S C8] |
| ETF NAV | Generic 577 → tick 96; 623 → 97 (NASDAQ ETFs) [M `…/streaming-data.md:222-223`] | "Indicative NAV 412.31 · premium +0.04%" | Live data | **untested**: never seen (Tape checked outside RTH) [ARCH:1947]; changelog numbering conflicts [M `tws-api/changelog/2026/10/16.md:10`] [S C9] |
| Symbol facts (ranges, avg volume, dividends, shortable, HV/IV) | Generics 165, 456, 236, 106, 411 [M `…/streaming-data.md:148-157,179,221,239-242`] | "52-wk range · Avg vol (90d) · Next dividend (IB estimate)" | 456 live lines only [ARCH:724-725]; use 411 not 104 [ARCH:729] | **partly**: HV tick 58 stops outside RTH [ARCH:731]; tick 21 "×100" vs shares in Tape's probe [ARCH:1940]; borrow fee (499 → 111) undocumented [ARCH:764] [S C10] |
| Scanner lists and filters | reqScannerSubscription; filters [M `tws-api/protobuf/scanner-subscription.md:14-30`] | "Top 50 results (IB's limit)" | Max 50 rows, 10 scans [M `tws-api/doc/market-scanner/understanding-market-scanners.md:14`] | **partly**: abovePrice is documented as the maximum, works as the minimum [T earningsScanner.ts:99-100]; rows carry no prices; earnings scan works without WSH but rows carry no date [ARCH:981-983] [S C11] |
| Chart bars (incl. night, adjusted) | reqHistoricalData; ADJUSTED_LAST [M `tws-api/doc/md/historical-bars.md:425,523`] | "Extended hours: 9:00 PM (prior day) – 8:00 PM ET"; "1-30 s bars: last 6 months only" | Permissions; pacing for ≤30 s bars [M `…/market-data-limitations.md:38-52`] | **partly**: SMART useRTH 0 = 21:00-20:00, no 20:00 bar [ARCH:621-623]; WAP only for TRADES [M `tws-api/protobuf/historical-data-bar.md:16`]; no keepUpToDate for adjusted [M `…/historical-bars.md:253`] [S C12]. Updated: 1h–8h candles are built from 30m bars per session instead of IB's hour grid [2026-12-28, A215]; indices also ask for extended/overnight bars using UTC end timestamps and >365 D → Y conversion [2026-12-27, A202]; running week–year candles assemble from daily bars while history is silent with 20-year left-scroll chunks [A205]; login-in-use refusals (162/10197) keep candles and auto-recover [A218] |
| Volume at price | reqHistogramData (no end date) [M `tws-api/doc/md/histogram-data.md:14`] | "Volume profile: last 5 days (IB)"; past days computed by Keel | History permission | **partly**: period always ends now; value is "number of trades" [same:91] or "volume" [M `tws-api/protobuf/histogram-data-entry.md`]; never used [S C13] |
| News headlines | Generic `292:<code>` → tickNews; BRFG, BRFUPDN, DJNL free [M `tws-api/doc/news/introduction.md:8-12`, `…/live-headlines.md:26,186`] | "Headlines: Briefing.com, Dow Jones (free with IB)" | Providers enabled in Gateway; paid BZ, FLY | **untested**: no headline ever received (paper account has none) [ARCH:506-507] [S C14] |
| NYSE breadth tiles | IND `TICK-NYSE`, `TRIN-NYSE`, `AD-NYSE`, `VOL-NYSE` [M `tws-api/contracts/market-indicators.md:27-78`] | "NYSE TICK +412 · TRIN 0.86" | One line each; subscription undocumented | **confirmed** from docs; never requested; NYSE only [S C17] |

### 2.4 Book and time and sales

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| SMART book with its sources | reqMktDepth isSmartDepth [M `tws-api/doc/md/market-depth.md:14,214`]; 2152 [M `…/codes.md:380`] | "Book: IEX only. NASDAQ, NYSE and ARCA need depth subscriptions." · "Depth lines 2 of 3" | 3 depth lines at 100 lines [M `market-data/market-data-lines.md:62`]; NASDAQ: TotalView-OpenView + EDS + all three L1 networks [M `market-data/nasdaq-market-depth.md:15-18`] | **partly**: only an IEX book seen; 2152 can arrive 12 s late [ARCH:894]; first updates 6-13 s [ARCH:800-801]; NYSE / ARCA product names not in the mirror; handle both depth callbacks [S C3] |
| Time and sales (stocks) | reqTickByTickData Last / AllLast; `pastLimit`, `unreported` [M `tws-api/doc/md/live-ticks.md:12-13,26,146`] | "Time & sales · 3 streams max" (`(shared with TWS)` removed [2026-12-27, A201]; 3 observed on paper Gateway, `GATEWAY-FACTS.md`); "Halted (IB flag)" | Level 1; 5 streams at 100 lines documented (3 observed); not for options or combos | **untested**: Tape never implemented it; halt = zero price, zero size, pastLimit [same:26]; condition codes undocumented [S C4] |
| Venues at bid / ask / last | Ticks 32, 33, 84; reqSmartComponents [M `…/streaming-data.md:165,638`; M `tws-api/doc/md/component-exchanges.md`] | "At bid: NASDAQ, ARCA · At ask: NYSE" | Live subscription | **confirmed**; letter map never fetched from a real Gateway; no per-venue sizes [S C5] |

### 2.5 Option chain and strategy builder

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| Chain and greeks | reqSecDefOptParams [M `tws-api/doc/contracts/option-chains.md:12-17`]; ticks 10-13 [M `tws-api/doc/md/option-greeks.md:12,16`] | "Greeks: IB model"; "—" while IB has not computed | OPRA and the underlying's subscription; one line per option | **partly**: not every strike × expiry exists [option-chains.md:17]; -1/-2 sentinels are library convention [T `src/main/ib/tws/decoder.ts:182-191`], not mirror [S D9] |
| IB model price / IV at the limit | calculateOptionPrice, calculateImpliedVolatility [M `…/option-greeks.md:226,297`] | "IB model price at 32% IV"; "3.20 = IV 41.2% (IB model)" | An option contract | **partly**: greeks with the answer only implied by tick 53 [M `…/streaming-data.md:185`]; never called by Tape [S D10] |
| IB mark | Generic 232 (221 same) → tick 37 [M `…/streaming-data.md:170`; ARCH:740] | "IB mark price (theoretical)" | OPRA line | **partly**: behaviour with no quotes undocumented [S D11] |
| IB margin for a spread | What-if on SMART BAG [RN26 10.53]; NonGuaranteed [M `tws-api/order-types/combo-market.md:19`] | "IB margin preview (IB Gateway 10.53+)" else "Keel estimate" | 10.53 Gateway; eligible combo | **partly**: 10.53 change is from release notes; mirror still lists 360 [M `…/codes.md:152`]; never sent (Tape skips BAG what-if [ARCH:1701-1702]) [S D12] |
| Non-standard classes; last trade time | `tradingClass` [M `tws-api/doc/contracts/object.md:37`]; time inside lastTradeDateOrContractMonth [T `src/main/market/ibContract.ts:108-110`] | "Non-standard option class: check with IB"; "Last trade 16:00 ET" | Contract details | **partly**: "adjusted = different class/multiplier" is inference; realExpirationDate is a date only; form at sv 228 unchecked [S D13] |

### 2.6 Portfolio and account

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| Margin outlook and day trades | Summary tags [M `tws-api/ref/account-summary-tags.md:24-37`]; update keys only: PostExpiration*, DayTradesRemainingT+1..T+4, AccountReady, SettledCashByDate [M `tws-api/doc/accounts/updates.md:85-184`] | "Updated by IB about every 3 minutes"; "Cushion 94.2% (IB's figure)" | reqPnL needs "Prepare portfolio PnL data" [M `tws-api/doc/accounts/pnl.md:26`] | **partly**: 3-minute updates [M `tws-api/doc/accounts/summary.md:10`]; live account sent no Leverage tag [T `src/main/ib/account.ts:21-23`]; Cushion scale disputed (section 4) [S D4] |
| Exercise / let lapse | exerciseOptions, action 1/2, `ovrd` [M `tws-api/doc/orders/exercise-options.md:19,25,35`] | "Exercise / Do not exercise (lapse): sent to IB as an instruction" | Option position; Gateway finalise setting | **confirmed** from docs; no cut-off time in the mirror; never sent [ARCH:371-373] [S D8] |

### 2.7 Notifications and connection

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| Order notices quoted from IB | 201, 202, 399, 404, 2109, 2161, 10147, 10148, 163, 10329, 321, 387 [M `tws-api/doc/error/codes.md` lines 32-532] | "IBKR: <message as sent>" | 163, 10329 depend on Gateway precautions | **partly**: 399 and 321 are generic texts; 10329 refused orders with the redirect precaution off [ARCH:283-284]; 202/399/404/2109/2161 are not failures [S B11] |
| Data permission and farm states | 10089, 10090, 10091, 10186, 354, 10197, 2103, 2105, 2157 [M `…/codes.md:146,336-338,385,443-451`] | "Quotes paused: this IB login is active in another live session (10197)" | None | **partly**: 10167 has no official text [T `src/main/ib/errorCodes.ts:22`]; 2103 reads "disconnected"; 2157 is security definitions [S C15] |
| Connection states | 502/504 (client library), 326, 1100/1101/1102, 1300, 2110, 503, 2172 [M `…/codes.md:118,245-247,343,398,565-568`] | "IBKR link lost (1100): orders held until IB Gateway reconnects" | Auto restart in Gateway | **partly**: 2172 is an advance desupport warning, not "too old"; weekly re-login day contradicts between pages [S D3] |
| IB margin warning | 2148 "text … generated by TWS at runtime" [M `…/codes.md:376`] | "IB margin warning (IB's text shown as received)" | None | **untested**: never seen; text, frequency and whether Gateway sends it unknown [S D5] |
| IB's time on notices | `errorTime` (sv 194), reqCurrentTimeInMillis (sv 197) [M `tws-api/protobuf/error-message.md:11`; M `tws-api/changelog/2025/2/7.md:10`] | "Time reported by IB Gateway" | sv 194 / 197 | **partly**: errorTime unit unstated; time is "reflected from Trader Workstation", not IB's server clock [S D6] |

### 2.8 Settings

| Capability | IB interface | User sees | Needs | Standing |
|---|---|---|---|---|
| Gateway check (read; Fix needs update) | ConfigRequest → lockAndExit, api.settings, api.precautions, orders [M `tws-api/protobuf/config-response.md:11-14`, `api-settings-config.md`, `lock-and-exit-config.md:10-12`]; UpdateConfigRequest [M `tws-api/protobuf/update-config-request.md:10-16`] | Settings group "This Connection"; "Auto restart at 11:45 PM (from the Lock and Exit settings)"—read non-blocking because TWS never answers ConfigRequest, omitting Auto restart and version rows when absent [2026-12-27, A201] | Read sv 219, update sv 221 [T messageIds.ts:69,71]; Read-Only off for updates [M `tws-api/doc/setting-management.md:12`] | **untested**: never sent to any Gateway; the docs speak of TWS only; API 10.43 [RN26] vs 10.44 [setting-management.md:10] [S D1] |
| View-only state | `api.settings.readOnlyApi`; fallback 321 with "Read-Only" [T `src/main/ib/connection.test.ts:942`] | "View only: Read-Only API is on. Orders and cancels are refused." [2026-12-27, A201] | 321 route any sv | **partly**: 321 is generic, match the text; refused at the handshake for reqCompletedOrders, reqId -1 [ARCH:101-103] [S D2] |
| Market data lines | 100 lines shared across the login [M `market-data/market-data-lines.md:12,30`]; 101 [M `…/codes.md:24`] | "Market data lines: 63 of 95" (`(shared with TWS)` removed; tooltip notes "Other programs on the same IBKR login use them too."); "Chain rows stream only while visible" [2026-12-27, A201] | Allocation formula [same] | **partly**: not fixed at 100; whether depth, tick-by-tick, snapshots, news and scans hold a regular line is undocumented; Keel begins with 95 lines (up from 50) [2026-12-27, A201] [S C16] |

Row counts: ticket 11 (1 confirmed, 7 partly, 3 untested); Orders and Filled 12 (2, 10, 0); chart 12 (4, 5, 3); book 3 (1, 1, 1); chain 5 (0, 5, 0); portfolio 2 (1, 1, 0); notifications 5 (0, 4, 1); settings 3 (0, 2, 1). Total 53: 9 confirmed, 35 partly, 9 untested.

---

## 3. What the owner's app already observed on a real Gateway

These outrank the web pages where they differ.

**Connection and handshake.** `managedAccounts` can come after nextValidId [ARCH:70-74]. All subscriptions end with the socket; everything is re-requested after a handshake and after 1101 [T `src/main/ib/account.ts:267`; ARCH:70-71, 707]. A socket connecting during an outage hears 2110, never 1100 [ARCH:81-85]. A hung Gateway keeps its socket open; only an unanswered reqCurrentTime shows it [ARCH:85-90]. Gateway's Live/Paper switch shows as a different managedAccounts list [ARCH:115-117]. Farm notices 2104, 2106, 2107, 2158 at every handshake; 2119 before 2104 [T `src/main/ib/tws/__fixtures__/gateway-193.json`]. Connection time arrived in the operator's zone ("… China Standard Time") [same]. Read-Only API: 321 with "Read-Only" for orders and cancels, and for reqCompletedOrders at the handshake with reqId -1 [ARCH:101-108]. A 193 and a 228 session gave the same positions, account values, contract details, option parameters, history, orders and statuses [ARCH:480-482].

**Order placement and refusals (paper unless noted).** Early venue what-if, live, 2026-12-08 02:40 ET: LMT DAY accepted (also with outsideRth); MKT, STP 387; GTC, IOC 201; iceberg 10255, AON 10257, sweep 10267; price condition with conditionsIncludeEarly 10379 [ARCH:258-268]. SMART + includeEarly: 10378 for every what-if [ARCH:263-270]. EARLY unknown below sv 228 (200) [ARCH:246-250]. Directed routes need "Bypass Redirect Order warning for Stock API orders", else 10329 [ARCH:282-284]. TIFs for stocks: DAY, GTC, GTD, IOC, OPG accepted; FOK only for options; OPG not for SMART options; IOC/FOK/OPG ignore outsideRth (2109) [ARCH:278-281]. MOC, LOC, MIT, MTL ignore outsideRth (2109); MIDPRICE refuses it (321) [T `src/shared/orderRules.ts:145-155`]. MIDPRICE: US stocks only (387 for options) [ARCH:337]. REL, SNAP MID, SNAP MKT accepted on paper; SNAP cap ignored [ARCH:338-339]. Refused: MKT PRT, STP PRT, PEG MKT, PASSV REL (387), TIF AUC, AccuDistr (201), hedge children (10063) [ARCH:359-361]. Algos: regular hours only, DAY (GTC for Adaptive and AD), no good-after, hidden, sweep, discretion, display size, minQty, AON [ARCH:349; T `src/shared/orderRules.ts:611-621`]. Conditions: submit for LMT, MKT, MIDPRICE, REL, SNAP; cancel for LMT, MIDPRICE (148); time conditions "after" only [ARCH:350; orderRules.ts:684-691]. Adjustable stop accepted on standalone and bracket stops [ARCH:352]. Brackets: children take the parent's TIF, stop child with IOC/FOK refused (201), trailing children only under LMT / STP LMT (328), no AON (10257) [ARCH:281-282, 351]. Stocks refuse cash quantity (10244) and fractions (10243) [ARCH:360]. A MIT / LIT trigger already through the market fills at once [ARCH:341].

**Order life cycle.** IB sends the client's own open orders and an end on every connect, before any request, without other apps' orders [T `src/main/ib/orders.ts:1832-1841`]. Mobile, TWS and web orders arrive as order 0, client 0 [ARCH:134-136]. No updates of other clients' orders; Tape polls every 30 s [ARCH:203-221]. Global cancel hits every order of every account of the login [ARCH:156-171]. Some rejections follow acceptance: Inactive then 201, or PreSubmitted then reject 0.5 s later [ARCH:297-303]. ApiPending with permId 0 after a margin rejection, until Gateway quit (2026-10-29) [T `src/main/ib/orders.ts:52-58`]. A refused modify returns the unchanged order, then 201 [ARCH:382-384]. TIF change only DAY⇄GTC or to IOC (462 otherwise); session cannot change (105, 462) [T `src/shared/orderTiming.ts:147-155`]; a modify replaces the whole order (AON dropped when not resent) [T `src/shared/orderRules.ts:900-906`]; algo add 439, drop 440; OCA 10326/10327 [ARCH:349, 353]. MOC/LOC modifies get no openOrder echo [ARCH:333]. What-if: parts a few ms apart, placeholder commission 0 and price-band notice first, then margin, a range for limits; no orderStatus [ARCH:357, 390-398].

**Executions and commissions.** Fills of other clients never reach a non-master client; Tape learns of them from completedOrder [ARCH:211-214]. The commission report follows the execution; Tape holds the notice up to 3 s [T `src/main/ib/orders.ts:171, 760-774`]. Tape requests executions with an empty filter only [T `src/main/ib/tws/encoder.ts:481`].

**Quotes.** Type 4 set after each handshake; SPX answered 354, then type 3 and 10167 half a second later [ARCH:706-708, 887-890]. AAPL SMART delayed (10168) while NASDAQ's own line was live [ARCH:834-837]. Data served directly on NASDAQ, NYSE, ARCA, AMEX, BATS [ARCH:863-864]. 321 lists the legal generic ticks, the same 30 for every sec type; 104, 576, 578 refused; 258 and 787 ended the line (sv 193) [ARCH:735-742; T `src/main/market/subscriptions.ts:66-95`]. 411 stops outside RTH [ARCH:731]. Dividends only on live lines [ARCH:721-725]. 221 and 232 give the same mark [ARCH:739-740]. 10197 stops data without ending lines [ARCH:708-709, 937-940]. Tick 9 rolls to today's close at 20:00 [T `src/shared/sessionQuote.ts:73`]. Day volume (tick 8) treated as shares, rolls at 20:00 [ARCH:1051]. On an option line only the open-interest tick of its right carries a value [T `src/main/market/tickMap.ts:338,346`].

**Depth.** SPY SMART depth started after 6-13 s; an early cancel is ignored, a later one answers 310, and the slot stays used until the session ends [ARCH:800-806]. Without Level 2 the book came from IEX only, and 2152 named the missing exchanges, up to 12 s late [T `src/shared/depthPermissions.ts:1-4`; ARCH:894, 905].

**History.** 1-second bars: over 2000 S refused; 5-second over 1 D returned 11,520 bars in 15 s [T `src/main/market/historyParams.ts:87`; ARCH:603-604]. Options have no daily, weekly or monthly bars (162 EODChart) [historyParams.ts:156-163]. Windows without trades answer 162 "HMDS query returned no data" [T `src/main/market/historyPages.ts:14-16`]. 'N D' = last N sessions; 'N S' counts session time; flat bars fill empty buckets; 2-8 h bars on the UTC grid; endDateTime needs a zone (2174) [historyPages.ts:5-25]. Paper served ≤30 s bars older than six months [ARCH:615-617]. Pacing violation arrives as 162 [T `src/main/market/history.ts:164`]. 162 can carry "Trading TWS session is connected from a different IP address" [gateway-193.json:116].

**Scanner and news.** 50 rows maximum, 165 "50 out of 435 items retrieved" [ARCH:986-988]. Scan cancel acknowledged with 162 [ARCH:514-515]. SCAN_nextEarningsDateTime_ASC with both bounds works without WSH [ARCH:979-983]. A scan costs about 0.55 s [ARCH:1011-1013]. stockTypeFilter "ALL" accepted [T `src/main/market/earningsScanner.ts:101`]. Paper login: no news providers, WSH 10276 [ARCH:506-507, 973-974]. Headlines may carry a "{A:…}" prefix [T `src/main/market/news.ts:54`].

**Account.** Live account answered no Leverage tag; Leverage-S comes with account updates [T `src/main/ib/account.ts:22`]. Paper sends per-currency values only as `$LEDGER-` keys; only BASE is the total [ARCH:1836; account.ts:72-97]. updateAccountTime arrived as "10:19" [gateway-193.json]. 2100 followed an account-updates round [same].

**Contracts and options.** AAPL tradingHours `20261207:2100-20261208:2000;…` (2026-12-08) [ARCH:237]. liquidHours listed a full `20261213:2100-20261214:2000` Monday [ARCH:276]. Concurrent symbol searches are dropped silently; Tape sends one per second [T `src/main/market/contracts.ts:102`]. Strike lists are a union over the trading class; other expiries answer 200 [T `src/renderer/src/features/options/listing.ts:1-5`]. sv 193 sent "20261016 16:00:00 US/Eastern" as the last trade date [T `src/main/market/ibContract.ts:109`]. Symbol search returns IND and CRYPTO too [ibContract.ts:181]. Open interest only on the option's own line (101) [T `src/main/market/positioning.ts:1-31`].

---

## 4. What was wrong before

Three counts appear for the corrections and they are not the same thing: the eight parts mark 49 rows FIX (the table in section 1); the areas' summaries in `audit-results.json` list 57 corrections, because several areas report the same error; this section merges them into 42 numbered items. They were not reconciled one by one: nobody has checked that each of the 49 rows is covered by one of the 42 items.

### 4.1 Hours and sessions (FIX rows in ord-types, ord-object, contracts-options, md-hist, versions)
1. **FS:80** offered "Regular / + Pre-market and after-hours / + Overnight". Right: Regular, Extended hours (outsideRth, 21:00 T-1 to 20:00), Early (exchange EARLY, 20:00-21:00), Early + Day (SMART + includeEarly) [M `tws-api/doc/orders/place-order.md:280-392`; T `src/shared/orderTiming.ts:1-110`]. Now HOURS section 2.
2. **FS:143** "overnight 8:00 PM to 3:50 AM, 10-minute break, pre-market 4:00". Right: outside RTH 21:00 (T-1) to 20:00; no 03:50 break [M `…/place-order.md:327-340`]; AAPL tradingHours observed [ARCH:237].
3. **FS:94, FS:42** "Overnight" / "Overnight" labels. IBKR's session names [IBS:9]. The audit [P versions FIX 1] says "Pre-market (21:00 the evening before to 09:30)"; HOURS keeps Tape's names "Overnight" 21:00-04:00 and "Pre-market" 04:00-09:30. The sources disagree; HOURS records the owner's decision.
4. **IBF:10** "IB is changing the overnight windows" → took effect 2026-12-06 [M `…/place-order.md:284`].
5. **IBC:260, IBS:87** Early + Day as a working choice → 10378 on every what-if [ARCH:258-271].
6. **IBS:106** conditionsIncludeEarly for rows 3-4 → 10379 / 10378 observed; disable conditions in Early [ARCH:268].
7. **IBC:14 (fact 1)** "Day + Pre-Market is TWS / Desktop only" → the TWS-only window is "Pre-Market + RTH", 21:00-16:00; allowPreOpen (API 10.41) may give it, untested; 437 makes it exclusive with outsideRth [RN26; M `…/codes.md` 437].
8. **IBC:115, IBS:37 (156, 178)** example strings and "untested after 23x5" → post-change strings observed [ARCH:237, 276]; the mirror documents only the pre-969 liquidHours format [M `tws-api/ref/contract-details.md:22-23`].
9. **IBC:169, IBC:467, IBC:428, IBS:64, IBS:190** night bars on SMART unknown / never included → SMART useRTH 0 returns 21:00-20:00, no 20:00 bar [ARCH:621-627].
10. **IBS:101** "Connected: 10.50" → the API gives a server version, not the build; say "needs server version 228" [T `src/renderer/src/features/settings/ConnectionSection.tsx:247`].

### 4.2 Orders
11. **IBC:79** stocks "LMT takes all but AUC" → FOK refused for stocks (201) [ARCH:279-281].
12. **IBC:81, 260** outsideRth works "with DAY, GTC or IOC" → IOC drops it (2109) [ARCH:281].
13. **IBC:77, 438, 564** REL "not on paper", SNAP unsupported → both accepted on paper [ARCH:338-339].
14. **IBC:87** algos take GTC and GTD → GTD refused for all, GTC only Adaptive and AD [ARCH:349].
15. **IBC:268** 148 list without Snap → official text includes Snap [codes.tsv 148].
16. **IBF:26 (M6)** "at the close" as a TIF → MOC / LOC order types, DAY only [M `tws-api/order-types/market-on-close.md`; T `src/shared/orderRules.ts:117-118`].
17. **IBC:72** modify changes "price, size, TIF" → limits in section 3 [T `src/shared/orderTiming.ts:147-155`].
18. **IBC:300, IBF:40** "Take control" binds one order → no request binds one order; client 0 reqOpenOrders binds all, reqAutoOpenOrders future ones; binding cancels and resubmits [M `tws-api/doc/order-management/open-orders.md`; M `tws-api/doc/orders/modify-order.md`]. Seeing them needs no client 0.
19. **IBC:80** timed activation format "yyyymmdd hh:mm:ss" → documented for goodAfterTime only [M `tws-api/ref/order.md`].
20. **IBC:91** `Order.orderComboLegs` → protobuf uses `ComboLeg.perLegPrice` [M `tws-api/protobuf/combo-leg.md`].
21. **IBC:462** "What-if needs transmit=true" → not in the mirror [M `tws-api/doc/orders/whatif.md`; M `tws-api/changelog/2026/10/8.md`]; Tape cites 321 [P ord-object, observed]. Unsettled.
22. **IBF:13** what-if refused for SMART combos → on 10.53 eligible combos supported [RN26]; Stable still 360. Mirror still lists 360.

### 4.3 Executions
23. **IBC:15 (fact 2), 106, 463, 472; IBF:8, 47, 50, 53; FS:47 (68, 144)** "Gateway returns today only" as verified, and "last one or two days from IB Gateway" → official pages disagree (lastNDays up to 7 [M `tws-api/protobuf/execution-filter.md:17-18`] vs today since midnight [M `…/execution-details.md:14,78`] vs "last 24 hours" [same:131]); untested.

### 4.4 Market data and history
24. **IBF:21 (M1)** depth on updateMktDepthL2 only → handle both callbacks; the page contradicts itself [M `tws-api/doc/md/market-depth.md`; T `src/main/market/depth.ts:228-235`].
25. **IBF:21** time and sales for any symbol → none for options or combos [M `tws-api/doc/md/live-ticks.md:12`].
26. **IBF:21** "needs Level 2" → NASDAQ needs TotalView-OpenView + EDS + three L1 networks; without EDS no NASDAQ data via API [M `market-data/nasdaq-market-depth.md:15-18`].
27. **IBF:50** "Delayed 15 min (no subscription)" → 15-20 / 10-15 / 15 min on three pages; delayed only after reqMarketDataType(3/4) [M `tws-api/doc/md/delayed-data.md`; M `…/streaming-data.md:45`].
28. **IBC:21 (fact 8), 125, 358, 388** Non-Professional as an entry condition → not on the requirements page; add compliance questionnaires and "demo accounts cannot subscribe" [M `market-data/requirements.md`; M `market-data/compliance/understanding-certification.md`].
29. **IBF:27 (M7)** IB volume profile for a chosen day → no end date; past days by Keel [M `tws-api/protobuf/histogram-data-request.md`].
30. **FS:64, 68, 144** replay any past day from IB bars → ≤30 s bars six months only; expired options no history (166); options no daily bars [M `tws-api/doc/md/market-data-limitations.md`; T historyParams.ts:156-163].
31. **FS:17** every mini chart under 60 per 10 minutes → that rule is stated for ≤30 s bars (and head timestamps) [M `…/market-data-limitations.md`]; Tape applies it to all by choice [T `src/main/ib/tws/pacing.ts:28-48`].

### 4.5 Contracts, account, system
32. **IBC:438, 113** conId stability "from memory" → documented [M `tws-api/contracts/introduction.md`].
33. **IBC:114, 320** last trade time only in legacy field → `Contract.lastTradeDate`; time inside lastTradeDateOrContractMonth at sv 193 [T ibContract.ts:107-120].
34. **IBC:195** "unset = max double" → also -1 / -2 "not computed" [T `src/main/ib/tws/protoDecoder.ts:564-581`].
35. **FS:89** search finds futures → stock search; futures out of scope [M `tws-api/doc/contracts/stock-symbol-search.md`].
36. **IBF:41** restart at 11:45 PM → each Gateway's Lock and Exit setting, may log off instead [M `tws-api/protobuf/lock-and-exit-config.md`].
37. **FS:38** maintenance margin per position from IB → no position message carries margin [M `tws-api/protobuf/portfolio-value.md`, `position.md`, `pn-l-single.md`].
38. **IBC:51** Cushion "Tape received a fraction" → [P acct-system FIX 3] says Tape only assumes it (commit 5f1468e: live test "was not run against IB"); [S D4] says sent as a fraction (IB's own example 0.993764 [M `tws-api/sync-doc/account-summary.md:67`]). The official tag text says percentage. Unsettled: test 12.
39. **IBC:52** $LEDGER tags unverified → paper answered `$LEDGER-…` tags (2026-10-04, sv 193) [T gateway-193.json].
40. **IBC:44, 443, 450** Tape offers 176..193, no protobuf → 176..228, protobuf from 201 [T messageIds.ts:9-15; ARCH:468-485].
41. **IBC:359** Fix button for auto restart → updates documented for Orders, Precautions and API settings only [M `tws-api/doc/setting-management.md`].
42. **IBC:41, 431** codes missing from the table → add 10168, 10349, 10378, 10379 [codes.tsv; T `src/main/ib/errorCodes.ts:23`].

### 4.6 Claims the sceptics rejected (parts of "partly" verdicts)
- Option steps "0.05 / 0.10 around 3.00" and stock "0.0001 below $1" as general rules: not in the mirror; penny-program options differ [S A2].
- Outside-RTH margin as the order's own session figure [S A1]; suggestedSize tied to margin failure [S A7].
- Early: Sunday 18:00 start presented as API-documented (it is in IB's FAQ [ARCH:250] and the 2026 release notes [RN26:46, 54], not the mirror) [S A10].
- IB refusing a Regular⇄Extended modify: Keel's own rule [S A11].
- isLiquidation = margin call [S B1]; mktCapPrice only for marketable orders [S B3]; ApiPending / ApiCancelled as documented statuses [S B4]; "revised flag then correction" as documented [S B6]; realized P&L only on closing fills [S B9]; historical BID_ASK as NBBO [S B10]; 399 = "held until the open" and 321 = Read-Only [S B11, D2].
- pastLimit alone = halted [S C4]; one exact delay [S C6]; HV through generic 104, tick 21 in hundreds without test [S C10]; abovePrice as documented maximum [S C11]; WAP for non-TRADES bars [S C12]; histogram for a past range [S C13]; 2103 as "connection broken", 10167 official text [S C15]; a fixed 100 lines [S C16]; NYSE / ARCA depth product names as official [S C3].
- Config read from API 10.44 only (release notes say 10.43); precautions under Orders (they are api.precautions) [S D1]. 502 / 504 as IB messages; 2172 as "too old" [S D3]. errorTime as IB's server clock in ms [S D6]. Greeks from calculateOptionPrice as documented [S D10]. Adjusted options detectable by class or multiplier [S D13].

---

## 5. Trading hours after the 23-hour change

The decision is in **HOURS** (HOURS-SPEC.md): sessions per trade date (including the weekend session since 2026-12-22), three order choices (Regular, Extended, 24/7), the coverage bar, the refusals, session-aligned 1h–8h candles built from 30m bars [2026-12-28, A215], and extended/overnight requests on indices too [2026-12-27, A202]. The audit adds:

- **Strings observed.** AAPL SMART tradingHours `20261207:2100-20261208:2000;…` on 2026-12-08: one range 21:00-20:00 per day, the Early hour a gap [ARCH:237]. liquidHours listed `20261213:2100-20261214:2000` for a Monday, a full day, not 09:30-16:00 [ARCH:276]. The mirror's tradingHours example is cut off and its only liquidHours format is "until TWS 969" [M `tws-api/ref/contract-details.md:22-23`]. Whether the long liquidHours span comes from "Expose entire trading schedule to the API" is untested [P contracts-options, conflicts]. Options and option strings after the change: untested.
- **Bars at night.** SMART useRTH 0 returns 21:00 (T-1) to 20:00 for a US stock in one request (AAPL 1-hour bars 21:00-00:00 on 12/07, none at 20:00); OVERNIGHT answers 200 [ARCH:621-627]. Tape treats a stock's extended-hours bars as final from 20:30 to 21:00, and keeps 04:00-20:00 for options and indexes [same].
- **Early hour missing from SMART history.** No 20:00 bar on SMART [ARCH:621-623]; nobody has asked exchange EARLY for bars or quotes [P md-live, conflicts]. Whether reqMktData on SMART streams quotes 21:00-04:00 is untested (Tape saw bars only) [same].
- **Early + Day refusals.** 10378 "EARLY order is not supported." for every SMART + includeEarly what-if, live, 2026-12-08 02:40 ET, outside the Early hour [ARCH:258-271]. IB's example sets no outsideRth [M `…/place-order.md:365-383`]; Tape sets it [T `src/shared/orderTiming.ts:30`]. 10378 and 10379 are not in IB's table [codes.tsv].
- **Session names disagree.** HOURS uses Overnight 21:00-04:00 and Pre-market 04:00-09:30 (Tape); the audit reads IBKR's names as Pre-market 21:00-09:30 [P versions FIX 1, IBS:9], and IBKR's release notes say "Pre-market, which used to start at 4:00 AM ET, now starts at 9:00 PM ET the evening before" [RN26:50].
- **Margin outside regular hours.** OrderState carries nine OutsideRTH margin fields [M `tws-api/ref/order-state.md:25-33`], sv 195; never seen filled [S A1]. Whether they cover the Early hour is unknown.
- **Trade date edges.** "Current day since midnight" for executions and "the given day" for completed orders are undefined after 23-hour trading [P ord-flow, conflicts 2]. When reqPnL resets is untested [P acct-system, conflicts]. Day volume and tick 9 roll at 20:00 [ARCH:1051; T `src/shared/sessionQuote.ts:73`].

---

## 6. Not available through IB Gateway

| What | Evidence | What Keel does instead |
|---|---|---|
| Price alerts held at IB | No alert request in the mirror [S D14] | Alerts kept by Keel on this Mac: "not at IBKR" |
| Fundamentals, financial statements | Removed in 10.47 (reqFundamentalData, tick 47) [RN26] | None shown |
| Beta | No beta tick or field [S D14] | None shown |
| Analyst ratings and price targets | Not in the mirror; only Briefing.com analyst-action headlines (BRFUPDN) [M `tws-api/doc/news/introduction.md:10`] | Headlines only |
| Confirmed earnings dates without WSH | WSH subscription required [M `tws-api/doc/wall-street-horizon/introduction.md`]; WSH answered 10276 [ARCH:973-974] | Window estimated from the earnings scan, labelled "estimated" [ARCH:979-983] |
| Fractional shares, dollar amounts | 10243, 10244 [ARCH:360] | Whole shares |
| Time and sales, depth for options | [M `tws-api/doc/md/live-ticks.md:12`; S C3] | "No time and sales for options at IB" |
| History of expired options; option daily bars | [M `…/market-data-limitations.md:29`; T historyParams.ts:156-163] | Keel records held options' bars; daily from 8-hour bars |
| A past day's IB volume profile | No end date [M `tws-api/protobuf/histogram-data-request.md`] | Computed by Keel from bars |
| Per-position margin | Not in position or P&L messages [P acct-system FIX 2] | What-if per position, labelled Keel estimate |
| Binding one chosen outside order | [M `tws-api/doc/order-management/open-orders.md`] | Account-wide choice, with the queue-loss warning |
| Pre-Market + RTH window | TWS / IBKR Desktop only [RN26]; allowPreOpen untested | Regular or Extended hours |
| Odd-lot quotes | 787 ended the line at sv 193 [T `src/main/market/subscriptions.ts:92`] | Not shown until re-tested |
| ETF NAV high / low | Removed 2026-10-16 [M `tws-api/changelog/2026/10/16.md`] | Not designed |
| NASDAQ or other breadth indicators | Only four NYSE indicators named [M `tws-api/contracts/market-indicators.md`] | NYSE only |
| Exercise cut-off time; option deliverables | None in the mirror [S D8, D13] | "IB's cut-off applies"; "check with IB" |
| Gateway build number | No call returns it [P versions `ui:connected-version`] | Show the server version and what it allows |
| Fills of other apps without Master Client ID | [M `…/master-client-id.md:10`; ARCH:211-214] | Settings line explaining the setting; completedOrder summary |

Executions beyond today are not in this table: the pages disagree and the test is open (section 7, test 2).

---

## 7. Conflicts in IB's own documentation and open tests

Each test runs on a paper Gateway at sv 228 unless it says live. Most important first.

State on 2026-12-22, read from the owner's paper Gateway without placing an order: 3 (reading), 5, 6, 7 (the night, not the Early hour), 12, 13, 14, 16 and 17 are answered; 1, 4, 9 and 10 as far as a what-if preview can answer them. 2, 8, 11, 15 and everything inside the Early hour are open. The answers are in `docs/dev/GATEWAY-FACTS.md`.

1. **Early + Day without outsideRth.** Send placeOrder (what-if, then a real 1-share order) AAPL, SMART, LMT DAY below the bid, `includeEarly=true`, `outsideRth` unset; once inside 20:00-21:00 ET, once outside. Look for 10378 against a margin answer. Conflict: IB's example omits outsideRth [M `…/place-order.md:365-383`]; Tape set it [ARCH:235].
2. **Executions range.** ExecutionRequest with `lastNDays=7`, then `specificDates=[a past trading day]`, then empty. Compare counts. Conflict: [M `tws-api/protobuf/execution-filter.md:17-18`] vs [M `…/execution-details.md:14,78,131`]. **Done** (2026-12-23, paper): only the current New York day comes back, whatever is asked.
3. **Config on IB Gateway.** ConfigRequest; check that an answer comes, and that `lockAndExit`, `api.settings.readOnlyApi`, `masterClientId`, `prepareDailyPnL`, `exposeTradingScheduleToApi`, `maintainAndResubmitOrdersOnReconnect` are filled. Then UpdateConfigRequest changing one harmless field with Read-Only on, then off. Conflict: 10.43 [RN26] vs 10.44 [M `tws-api/doc/setting-management.md:10`].
4. **What-if preview fields.** What-if for AAPL LMT DAY with outsideRth, and for an order too large for the account. Read the nine OutsideRTH fields, `suggestedSize`, `rejectReason`, `warningText` [M `tws-api/ref/order-state.md:25-37`].
5. **Combo what-if.** SMART BAG of two AAPL options (vertical), LMT, whatIf, on Latest; then on a Stable 10.50 Gateway. Look for margin against 360 [RN26; M `…/codes.md:152`].
6. **Market rules.** reqMarketRule for each id in AAPL's marketRuleIds and for an AAPL option's (25 seen [T gateway-193.json]). Record bands; check whether SMART's position covers EARLY.
7. **Night and Early quotes.** reqMktData AAPL SMART at 23:00 ET and at 20:30 ET; reqHistoricalData exchange EARLY at 20:30. Look at ticks 1, 2, 4, 45, 57 and bars.
8. **Session change on a working order.** Modify a resting LMT DAY to flip outsideRth. Look for 105 / 462 or acceptance [S A11].
9. **Options outside regular hours.** AAPL option LMT DAY with outsideRth. Expect 2109 or a refusal; nothing recorded [P ord-types, conflicts].
10. **Stops and market orders at night.** AAPL STP, MKT, TRAIL and TRAIL LIMIT with outsideRth, what-if then 1 share. Conflict: IBKR FAQ vs Tape's allowance [P ord-types, conflicts].
11. **Master Client ID.** Set Gateway's Master API client ID to Keel's id; fill a 1-share order from IBKR Mobile; look for execDetails, commission and `isLiquidation` [M `…/master-client-id.md:10-11`].
12. **Cushion and Leverage (live).** reqAccountSummary with Cushion, Leverage; compare with TWS. Conflict: "percentage" [M `tws-api/ref/account-summary-tags.md:26`] vs fraction example [M `tws-api/sync-doc/account-summary.md:67`].
13. **Volume units.** Compare ticks 8 and 21 with TWS. Conflict: "multiplier of 100" [M `…/streaming-data.md:148-154`] vs sv 220 MARKET_DATA_VOLUMES_IN_SHARES [T messageIds.ts].
14. **Historical ticks.** reqHistoricalTicks AAPL BID_ASK, 100 ticks ending at a known fill time; check timestamps and sizes.
15. **Exercise (paper).** exerciseOptions action 2 (lapse) on an OTM option position, then action 1; watch openOrder (price 0), orderStatus, executions, 2133 / 2138 / 10333 [M `tws-api/doc/orders/exercise-options.md:11`].
16. **Depth.** reqMktDepth SPY SMART numRows 10; reqMktDepthExchanges; which callback carries SMART rows [M `tws-api/doc/md/market-depth.md`].
17. **Trading schedule.** reqHistoricalData whatToShow SCHEDULE for AAPL; check 21:00 starts and the Early hour [P md-hist, conflicts].

Other documented conflicts, unresolved: PnLSingle realized "since inception" vs current day; summary tag spellings (PreviousEquityWithLoanValue vs PreviousDayEquityWithLoanValue, Reg vs Req); weekly re-login Saturday-night reset [M `tws-api/doc/download-tws.md:32`] vs Monday [M `tws-api/doc/tws-settings/daily-weekly-reauthentication.md:22`]; OVERNIGHT redirected for ≤10.52.01 [M `…/place-order.md:288`] vs rejected [RN26] (Tape saw rejection); OrderCancel 10.30 [RN24] vs 10.33 [M `tws-api/changelog/2024/12/17.md`]; ETF NAV tick numbers; AD time format "YYYYMMDD-hh:mm:ss TMZ" vs 10315 "hh:mm:ss" UTC; MOC with wrong TIF 113 vs observed 201; histogram value trades vs volume; abovePrice maximum vs observed minimum [P acct-system, md-hist, md-live, ord-types, versions: conflicts].

---

## 8. Version line

Server versions from Tape's constants; API releases only where a source states them [P versions, timeline].

| sv | Adds (for Keel) | API release |
|---|---|---|
| 176 | Tape's floor (bond issuer id) | not stated |
| 178 | Execution pendingPriceRevision | 10.25 [M `tws-api/changelog/2023/10/18.md`] |
| 182 | Contract.lastTradeDate | not stated |
| 186 | ineligibilityReasonList | 10.30 [RN24] |
| 189 | includeOvernight (now retired) | not stated |
| 191 | permId as 64-bit | 10.32 [RN24] |
| 194 | error errorTime | 10.33 [M `…/2024/12/17.md`] |
| 195 | Full what-if OrderState: before/change/after, OutsideRTH, commission min/max, rejectReason, suggestedSize | 10.33 [same] |
| 196 | historicalDataEnd with start and end | not stated |
| 197 | reqCurrentTimeInMillis | 10.34.01 [M `tws-api/changelog/2025/2/7.md`] |
| 198 | Submitter on orders and fills | 10.34.01 [same] |
| 200 | ExecutionFilter lastNDays / specificDates | not stated |
| 201 | Protobuf framing; executions first | 10.35.01 [M `tws-api/protobuf/introduction.md`; RN25] |
| 203-213 | Requests moved to protobuf by group (orders 203 … ids and time 213) | 10.37-10.40 [RN25]; per-group mapping inferred |
| 215 | CancelContractData | not stated |
| 216 | postOnly, allowPreOpen, ignoreOpenAuction, deactivate | 10.41 [RN25] |
| 218 | AttachedOrders (PRESET only) | 10.42 [RN25] |
| 219 | ConfigRequest | 10.43 [RN26] (10.44 per [M `tws-api/doc/setting-management.md:10`]) |
| 220 | Market data volumes in shares (name only) | not stated |
| 221 | UpdateConfigRequest | 10.44 [RN26] |
| 222 | Fractional last size | 10.44 [RN26; M `tws-api/changelog/2026/1/26.md`] |
| 224 | IB price precision fields (inferred) | not stated |
| 225 | Odd-lot quotes (787) | 10.46 [RN26] |
| 226 | conditionsIncludeOvernight (retired 10.53) | 10.50 [RN26] |
| 227 | Combo implied bid / ask ticks 112/113 | 10.53 [RN26] |
| 228 | includeEarly, conditionsIncludeEarly | 10.53 / 10.53.01 [RN26; M `tws-api/changelog/2026/12/1.md`] |

Releases without their own sv: 10.40 resubmit-on-reconnect setting; 10.45 resets "Enable ActiveX and Socket Clients" and "localhost only" once on upgrade; 10.47 `$LEDGER-` prefix setting and fundamentals removed; 10.48 de-activated orders in reqOpenOrders; 10.52 warning 2189 (algo time moved); 10.53 combo what-if and 13 OrderState fields [RN26 via P versions].

Current lines on 2026-12-13: API Stable 10.50.02, Latest 10.53.01; IB Gateway Stable 10.50.1k, Latest 10.53.1e [P versions `ver:*`]. IB's floor since 2025-03-20 is Gateway 10.30 [M `tws-api/changelog/2025/1/13.md`]; requirements ask for the current Stable or Latest [M `tws-api/doc/notes-limitations/requirements.md`]. No source states which sv a 10.50 Gateway speaks; by Tape's table 10.50 features reach sv 226 (inference).

**Proposed minimum for Keel.** Connect at sv 221 or higher: every request is protobuf from 213 (one codec), what-if fields from 195, executions filter from 200, config read and update from 219 / 221; a current Stable Gateway should meet it (inference above, to be confirmed by connecting one). Offer Early and Early + Day only at sv 228 [ARCH:246-250]. Combo what-if: try it on any Gateway and fall back to "Keel estimate" on 360, since no sv is tied to it [RN26].

---

## 9. Out of scope

229 rows were SKIP-scope because Keel trades US stocks, ETFs and their listed options only: order flow 14, order types 23, order object 49, contracts and options 53, history 15, live data 20, account and system 36, versions 19 [audit-results.json]. They cover futures and futures options, forex and cash quantity for FX, bonds (issuer id, accrued interest, bond hours), mutual funds, CFDs, crypto, event contracts, index options as trading products, CME tagging and manual-order fields, RFQ fields, financial-advisor profiles and allocations, institutional and broker fields (customerAccount, professionalCustomer), ND Omni accounts, multi-currency accounts, and Quantitative Brokers and Fox River algos [P parts, SKIP-scope rows]. A further 297 rows were SKIP for having no value to Keel (documentation layout, Python-only notes, the Sync API wrapper).

---

## 10. Where the details are

All in `ib-audit/`:
- `parts/ord-flow.md`: placing, ids, open / bound / completed orders, status, modify, cancel, executions, commissions.
- `parts/ord-types.md`: every order type and algo page, sessions and TIF, matrices for US stocks and options.
- `parts/ord-object.md`: every Order field, conditions, OrderState, OrderCancel, ComboLeg.
- `parts/md-live.md`: quotes, market data types, tick and generic tick tables, market rules, depth, tick-by-tick, real-time bars, line budgets, market-data errors.
- `parts/md-hist.md`: historical bars, schedule, head timestamp, histogram, historical ticks, pacing, scanners, news, bulletins, WSH.
- `parts/acct-system.md`: handshake, error and notice codes, account summary and updates, positions, P&L, Gateway configuration read and change.
- `parts/contracts-options.md`: contracts, contract details, symbol search, option chains, option model and calculators, exercise.
- `parts/versions.md`: 32 changelog entries, sv 176-228 timeline, release notes, retired interfaces, protobuf migration, Stable vs Latest.
- `audit-results.json`: per area: counts, add, fix, observed, conflicts, open. `inventory.json`: the item list (the copy in the owner's repository holds the names only, as `inventory-names.json`, because the descriptions are IBKR's text). `extracts/error-codes.tsv`: IB's error table (IBKR's text: it stays outside the repository).
