# Live market data: quotes, depth, ticks, bars, subscriptions

This part covers streaming Level 1 quotes (`MarketDataRequest` and the tick messages), market data types (live, frozen, delayed, delayed frozen), snapshots and regulatory snapshots, the tick type table and its generic tick ids, quote-venue decoding (`SmartComponents`, `TickReqParams`), market rules (price increments), market depth (Level 2), tick-by-tick data, 5-second real-time bars, and the market-data section of the documentation site (lines, depth and tick-by-tick allowances, entry conditions, NASDAQ depth, licence). Sources: the mirror pages on the reading list (tws-api/protobuf, tws-api/ref, tws-api/doc/md, market-data), the error table (tws-api/doc/error/codes.md, used for error rows only), Tape 1.3.0 source and docs/ARCHITECTURE.md, and Keel's FEATURE-SPEC.md, IB-FEATURES.md, IB-CAPABILITIES.md and IB-SESSIONS.md. The checklist has 105 keys; every one has a row. Extra rows cover every tick id and generic tick id the tick table lists (plus the ids Tape meets that the table does not list), the market-data site's budgets and entry conditions, quotes in the night and Early sessions, server versions 220 to 227, and the error codes of this area. Counts per verdict are at the end of the comparison.

Abbreviations in cells: FS = FEATURE-SPEC.md, IBF = IB-FEATURES.md, IBC = IB-CAPABILITIES.md (its section 2 items are research proposals, not yet the approved design), IBS = IB-SESSIONS.md, ARCH = Tape docs/ARCHITECTURE.md. Mirror paths are relative to ib-api-docs. "Tape" paths are relative to the Tape repository.

## Comparison

### Streaming quotes: request, cancel, snapshot

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `MarketDataRequest` | reqMktData: a stream of aggregate snapshots of a contract (several per second, not tick-by-tick) through tickPrice, tickSize, tickString, tickGeneric, tickOptionComputation. Real-time data only with a matching subscription; delayed data after reqMarketDataType(3/4). One market data line per stream (doc/md/streaming-data.md). | uses: src/main/market/quotes.ts:485 (one line per contract, union of owners' generic ticks), every quote surface. observed: at most 95 lines kept (src/main/market/subscriptions.ts:11). | FS 1 market strip, FS 2 positions, FS 3 watchlist, FS 5 chart tiles, FS 6 chain; IBF M2, M9 | KEEP | Update interval: 250 ms US stocks and indices, 100 ms US options (streaming-data.md table). Stream visible rows only (IBF 4). |
| `MarketDataRequest.reqId` | Request id that every tick, marketDataType, tickReqParams and error of the stream carries. | uses (quotes.ts). | not used | PLUMBING | Cancel with the same id; 300 when the id is unknown. |
| `MarketDataRequest.contract` | The contract to quote (STK, OPT, IND, BAG...). SMART gives the consolidated quote; a direct exchange gives that exchange's quote. | uses: SMART first, then a 10 s side line on the primary exchange when SMART answers delayed (quotes.ts:43-46). observed: AAPL SMART delayed, NASDAQ live, same subscriptions (ARCH 834-837). | FS 1 (IND for SPX, NDX, RUT, VIX), FS 3, FS 6 | KEEP | The fallback itself is not in Keel: see row `tape:primary-exchange-fallback`. |
| `MarketDataRequest.genericTickList` | Comma-separated generic tick ids that add ticks to the default set (table in streaming-data.md). Not allowed with snapshot. | uses: per profile lists from src/main/market/subscriptions.ts:132-149 and src/shared/quoteProfiles.ts:33-43; steps down full, core, none on error 321 (ARCH 774-783). | IBF M2 (165, 456, 236, 106, 411), IBF 3 (233, 49, 100, 101), IBF M4 (292) | KEEP | Tape observed 30 legal ids, the same for every sec type; 104, 576, 578 refused; 258 and 787 ended the line (ARCH 735-742). |
| `MarketDataRequest.snapshot` | true: one snapshot of what was available in the last 11 s, then tickSnapshotEnd; needs an existing subscription; not all tick types; may not be sent with a genericTickList (streaming-data.md). | sends a fixed value: false (quotes.ts:485, marketCheck.ts). | IBC 2.2 (12) rotating snapshots for off-screen rows, IBC 2.11 (5) prices in Cmd-K results; not in FS or IBF | HOLD | Whether a snapshot holds a line for its 11 s is not documented. Test: line count while 20 snapshots are in flight. |
| `MarketDataRequest.regulatorySnapshot` | true: a paid NBBO snapshot, USD 0.01 each; non-professional cap 150 per network per month, after which the network's streaming subscription is added for the month (streaming-data.md, market-data/regulatory-snapshots.md). | sends a fixed value: false ("regulatory snapshots cost money", src/main/market/marketCheck.ts:4). | IBC 2.5 (15) "Refresh NBBO (1 cent)", rated low value | SKIP | Costs money per click and the pages disagree on scope (stocks and options vs common US stocks only). Never trigger automatically. |
| `MarketDataRequest.marketDataOptions` | Internal use (map of key and value). | sends a fixed value: empty. | not used | PLUMBING | Send empty. |
| `MarketDataRequest.MarketDataOptionsEntry` | key / value pair of marketDataOptions; no description. | not implemented (empty map). | not used | PLUMBING | Internal use. |
| `CancelMarketData` | cancelMktData(reqId): ends a stream and frees its line. | uses: quotes.ts (lines nobody wants; an unused line lingers 30 s). | IBF 4 "rows off screen are paused" | PLUMBING | Error 300 for an id with no stream. |
| `TickSnapshotEnd` | End marker of a snapshot request (reqId). | decodes, not shown (src/main/ib/tws/protoDecoder.ts:585); no snapshots are requested. | IBC 2.2 (12), 2.11 (5) only | HOLD | Only matters if Keel uses snapshots (see snapshot row). |
| `RerouteMarketDataRequest` | rerouteMktDataReq(reqId, conId, exchange): for a CFD request, the underlying that has market data (streaming-data.md). | decodes, not shown (protoDecoder.ts:591). | not used | SKIP-scope | CFDs are out of scope. |
| `tape:primary-exchange-fallback` | Not documented by IB. Follows from the contract field: a direct-exchange request returns that exchange's quote. | uses: side line on the primary exchange when the SMART line answers delayed (3/4, 10167, 354, 10168); "Live · NASDAQ" label (ARCH 832-870). | not used | ADD | Watchlist, chart header, ticket quote line: a live quote where SMART answers delayed, labelled "Live · NASDAQ: that exchange's bid/ask, not the NBBO". Needs the primary exchange from contract details. |

### Market data type: live, frozen, delayed

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `MarketDataTypeRequest` | reqMarketDataType(1 live, 2 frozen, 3 delayed, 4 delayed frozen): applies to the market data requests made after it (doc/md/delayed-data.md). | uses: type 4 after every handshake and after 1101 (quotes.ts:1234; ARCH 706-707). | IBF M9 (Delayed state), IBC 2.1 (1), 2.2 (5) | KEEP | Without it, a symbol without a subscription answers 354 or 10186 instead of delayed data. |
| `MarketDataType` | marketDataType(reqId, type): which type a request actually returns; sent even when reqMarketDataType was never called (delayed-data.md). | uses: quotes.ts:1257, shown as LIVE / DELAYED tags (Settings › Market data, chart header, ticket). observed: may arrive after the first ticks; with type 4 IB answered 354 then type 3 and 10167 half a second later (ARCH 887-890). | IBF M9 badge, IBC 2.1 (1), 2.9 (4) | KEEP | Per request, so each row, tile and strip item carries its own badge. |
| `md:live` | Type 1: real-time streaming; needs market data subscriptions (delayed-data.md). | uses. | IBF M9 | KEEP | - |
| `md:frozen` | Type 2: the last data recorded at market close, so bid/ask are not -1 when the market is closed; needs the same subscriptions as live (delayed-data.md). | uses implicitly (type 4 also returns frozen to live-entitled lines); Settings shows frozen as LIVE "Market closed" (ARCH 934). | not used | ADD | Watchlist and chain after hours: last known bid/ask instead of blanks, labelled "Frozen at close". Requesting type 2 or 4 gives it. |
| `md:delayed` | Type 3: "15 – 20 minutes" delayed, free, tick ids 66-76 (delayed-data.md). The same site says "10-15 minutes delayed" (streaming-data.md) and the delayed page's introduction says 15-minute delayed data for US network exchanges. | uses: Settings › Market data DELAYED "15–20 min delay" (ARCH 934). | IBF M9 "Delayed for a symbol without a subscription"; IBF 5 phrase "Delayed 15 min (no subscription)" | FIX | IB-FEATURES.md line 50 phrase "Delayed 15 min" is narrower than the official text (15-20 min on the delayed page, 10-15 on the streaming page). Use "Delayed (15-20 min)". IBC fact 7 (line 20): delayed US stock quotes are not assured, so "not subscribed" must also exist. |
| `md:delayed-frozen` | Type 4: delayed frozen data for a user without subscriptions; during the session it returns the previous day's data; the current day's is available 15 minutes after the close (delayed-data.md). | uses: always type 4. observed: Tape streams delayed quotes with type 4 during the session (marketDataType 3 arrives), against the official text (ARCH 887-890, IBC line 126). | not used explicitly | KEEP | Request type 4 as Tape does; the observed behaviour (delayed streaming, not yesterday's data) is the stronger evidence. |

### Tick messages and request parameters

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `TickPrice` | tickPrice: all price ticks. A price of -1 or 0 followed by size 0 means no data; a positive size with price 0 is a real 0 quote (combos) (streaming-data.md). | uses: protoDecoder.ts:548-556, mapped in src/main/market/tickMap.ts. | every quote surface | PLUMBING | Tape also rejects Double.MAX and values above 1e100 as no value (tickMap.ts). |
| `TickPrice.reqId` | Request id. | uses. | not used | PLUMBING | - |
| `TickPrice.tickType` | Tick id from the tick table. | uses (tickMap.ts PRICE_FIELDS). | see tick rows | PLUMBING | - |
| `TickPrice.price` | The price value. | uses. | see tick rows | PLUMBING | - |
| `TickPrice.size` | Size carried with bid, ask, last price ticks (protobuf message; size is a decimal string). | uses: emitted as tickSize 0/3/5 or 69/70/71 (protoDecoder.ts:553-554). | see tick rows 0, 3, 5 | PLUMBING | - |
| `TickPrice.attrMask` | Protobuf text: "Defines TickAttrib.canAutoExecute". The guide names the attributes canAutoExecute, pastLimit and preOpen. Bit layout not documented in the mirror. | decodes, not shown: collapsed to one boolean (protoDecoder.ts:552). | not used | HOLD | preOpen could label a pre-open quote, pastLimit a price beyond a limit. Test which bits arrive on a stock in the pre-market. |
| `TickSize` | tickSize: size ticks. Official text: "US stocks have a multiplier of 100" (streaming-data.md). | uses (tickMap.ts SIZE_FIELDS). | see tick rows | PLUMBING | Unit conflict with server version 220: see `sv:220`. |
| `TickGeneric` | tickGeneric(reqId, tickType, value double): generic evaluations (halted, shortable, IV, trade rate...). | uses (tickMap.ts applyGeneric). | see tick rows | PLUMBING | - |
| `TickString` | tickString(reqId, tickType, value string): exchanges, timestamps, RTVolume, dividends, news. | uses (tickMap.ts applyString). | see tick rows | PLUMBING | - |
| `TickReqParams` | Sent after a request for an instrument covered by subscriptions: minTick, bboExchange (exchange map code such as "a6"), snapshotPermissions (streaming-data.md, component-exchanges.md). | decodes, not shown (protoDecoder.ts:588). | IBC 1.6 only | PLUMBING | Arrives only with a subscription, so its absence is a hint that a line is not entitled. |
| `TickReqParams.reqId` | Request id. | decodes. | not used | PLUMBING | - |
| `TickReqParams.minTick` | Minimum increment of market data values; can differ from ContractDetails.minTick (combos: 0.01 for data, 0.05 for orders) (streaming-data.md). | decodes, not shown. | not used | PLUMBING | For price formatting only; order prices need market rules (see MarketRule). |
| `TickReqParams.bboExchange` | Exchange map code to pass to reqSmartComponents (component-exchanges.md). | decodes, not shown. | IBC 2.5 (12) proposal | PLUMBING | Input to the venue chips (see SmartComponents). |
| `TickReqParams.snapshotPermissions` | "Market data permissions to retrieve instrument data"; values not documented. | decodes, not shown. | not used | SKIP | Values undocumented; nothing to show. |
| `TickReqParams.lastPricePrecision` | "The decimal precision for supported prices." Values not documented further. | not implemented: in protoSchema.ts:978, dropped by protoDecoder.ts:588. | not used | HOLD | Could set the number of decimals per symbol (sub-penny stocks). Test what a stock under USD 1 and an option return. Probably tied to server version 224 (not documented). |
| `TickReqParams.lastSizePrecision` | "The decimal precision supported for order sizes." | not implemented (protoSchema.ts:979). | not used | HOLD | Whole shares only through the API (IBC fact 3), so likely 0 for US stocks; test. |

### Tick ids of the tick type table (streaming-data.md)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `tick:0` | Bid size; default tick; stocks and options. | uses: Quote.bidSize; alerts "Bid size exceeds" (src/renderer/src/features/alerts). | not used | ADD | Ticket quote line "184.32 x 300": shows how much is offered at the price the ticket defaults to (FS 1 default price at ask/bid). |
| `tick:1` | Bid price; default. | uses (bid). | FS 1 Cmd-K default price, FS 2 bid/ask column, FS 6 chain Bid | KEEP | - |
| `tick:2` | Ask price; default. | uses (ask). | FS 1, FS 2, FS 6 chain Ask | KEEP | - |
| `tick:3` | Ask size; default. | uses (askSize). | not used | ADD | As tick:0. |
| `tick:4` | Last price; default; "does not include some trades in RTVolume". | uses (last). | FS 1 strip, FS 2, FS 3 | KEEP | - |
| `tick:5` | Last size; default. A decimal since API 10.44 (changelog 2026-01-26). | uses (lastSize), not shown on screens. | not used | SKIP | Sampled; time and sales should come from tick-by-tick (IBF M1). |
| `tick:6` | Day high; default. | uses (high). | FS 2 day range column | KEEP | - |
| `tick:7` | Day low; default. | uses (low). | FS 2 day range column | KEEP | - |
| `tick:8` | Day volume ("native volume": includes delayed trades, busted trades, combos; does not update with every tick). | uses (volume). observed: treated as shares, extended hours included, new day from IB's 20:00 roll (ARCH 1051). | FS 2 volume column; IBF 3 relative volume | KEEP | Unit: see `sv:220`. |
| `tick:9` | Prior close; adjusted for splits and cash and stock dividends for US equities. | uses (close), every change. observed: sent with the first ticks and then only on change; sometimes never arrives after a 10197 episode; Tape re-requests after 12 s (ARCH 819-830). | FS 3 Chg, FS 1 strip | KEEP | IBF should keep the backfill from daily bars (IBC 2.2). |
| `tick:10` | Bid option computation (greeks and IV from the bid). Options. | decodes, not used (tickMap.ts takes 13 and 83 only). | not used | SKIP | Model (13) is what TWS shows; bid/ask greeks add little for a discretionary trader. |
| `tick:11` | Ask option computation. Options. | decodes, not used. | not used | SKIP | As tick:10. |
| `tick:12` | Last option computation. Options. | decodes, not used. | not used | SKIP | As tick:10. |
| `tick:13` | Model option computation; corresponds to greeks shown in TWS. Options; default. | uses: iv, delta, gamma, vega, theta, undPrice, optPrice, pvDividend (tickMap.ts applyOption). | FS 2 greek columns, FS 6 chain and strategy | KEEP | Message itself belongs to the options area. Greeks need both OPRA and the underlying's subscription (market-data/requirements.md). |
| `tick:14` | Open: current session's opening price; before the open, the previous day's. Official open needs the native exchange's subscription. | uses (open), not shown in a column. | not used | SKIP | Daily bars give the open; the "previous day before open" rule makes the tick ambiguous pre-market. |
| `tick:15` | Low 13 weeks; generic 165; stocks only. | uses: Positions column low13w (src/renderer/src/features/portfolio/columns.ts:711). | not used | SKIP | 52-week range is the one Keel shows (IBF M2). |
| `tick:16` | High 13 weeks; generic 165; stocks only. | uses (columns.ts:710). | not used | SKIP | As tick:15. |
| `tick:17` | Low 26 weeks; generic 165; stocks only. | uses (columns.ts:709). | not used | SKIP | As tick:15. |
| `tick:18` | High 26 weeks; generic 165; stocks only. | uses (columns.ts:708). | not used | SKIP | As tick:15. |
| `tick:19` | Low 52 weeks; generic 165; stocks only. | uses (columns.ts:707). observed: also sent on delayed lines (tickMap.ts:198-201). | IBF M2 52-week range bar, IBF 3 | KEEP | - |
| `tick:20` | High 52 weeks; generic 165; stocks only. | uses (columns.ts:706). | IBF M2, IBF 3 | KEEP | - |
| `tick:21` | Average daily volume over 90 days, "multiplier of 100"; generic 165; stocks only. | uses (columns.ts:712). | IBF M2 average vs today, IBF 3 relative volume | KEEP | Unit (x100 or shares) must be checked against tick 8 before showing a ratio: see `sv:220`. |
| `tick:22` | Open interest: "deprecated, not currently in use". | not implemented. | not used | SKIP | Deprecated; use 27 / 28. |
| `tick:23` | 30-day historical volatility of the underlying; generic 104; "currently for stocks". | uses if sent (histVol); never requests 104. observed: 104 refused with 321 on Tape's Gateway (ARCH 728-730). | not used (IBF M2 uses 411) | SKIP | Official table offers it, Tape's Gateway refused it: the observation is the stronger evidence. Keel already uses 411 or HISTORICAL_VOLATILITY bars. |
| `tick:24` | 30-day implied volatility of the underlying; generic 106. | uses (impliedVol; options desk header). | IBF M2, FS 6 header IV, IBC 2.2 (7) | KEEP | observed: also on delayed lines (tickMap.ts:198-201). |
| `tick:25` | Option bid exchange: "Not Used". | not implemented. | not used | SKIP | Not used by IB. |
| `tick:26` | Option ask exchange: "Not Used". | not implemented. | not used | SKIP | Not used by IB. |
| `tick:27` | Call open interest; generic 101; on the underlying. | uses (callOpenInterest; on an option line only the tick matching its right carries its OI, tickMap.ts:338). | IBF 3 chain OI column, FS 6 | KEEP | No OI history from IB (IBC 4). |
| `tick:28` | Put open interest; generic 101. | uses (putOpenInterest). | IBF 3, FS 6 | KEEP | As tick:27. |
| `tick:29` | Call option volume for the day; generic 100. | uses (callVolume; on an option line it repeats the option's own volume, tickMap.ts:346). | IBF 3 chain volume column | KEEP | - |
| `tick:30` | Put option volume for the day; generic 100. | uses (putVolume). | IBF 3 | KEEP | - |
| `tick:31` | Index future premium; generic 162. | not implemented. | IBC 2.1 (4) futures tile | SKIP-scope | Futures. |
| `tick:32` | Bid exchange(s): letters for stocks and options, decoded with reqSmartComponents. Default. | uses: raw letters in Positions column bidExch (columns.ts:674); not decoded. | IBC 2.5 (12) proposal | ADD | Ticket quote line: venue chips "ARCA, NSDQ" at the bid; needs SmartComponents and a live subscription. |
| `tick:33` | Ask exchange(s); default. | uses: raw letters (columns.ts). | IBC 2.5 (12) proposal | ADD | As tick:32. |
| `tick:34` | Auction volume (shares that would trade now); generic 225. | uses: Positions column, marked unverified (columns.ts:728). | IBC 2.5 (11) proposal | ADD | Ticket for MOC / LOC / OPG orders: indicative auction price, volume and imbalance before sending. Subscription that feeds it is not stated in the mirror. |
| `tick:35` | Auction price (indicative); generic 225. | uses: column, unverified (columns.ts:727). | IBC 2.5 (11) | ADD | As tick:34. |
| `tick:36` | Auction imbalance (unmatched shares); generic 225. | uses: column, unverified (columns.ts:729). | IBC 2.5 (11) | ADD | As tick:34. |
| `tick:37` | Mark price: IB's calculated theoretical value; generic 232. | uses: requested through generic 221 (not in the table) on options and positions (subscriptions.ts:127-134); options strategy panel. observed: 221 and 232 give the same mark (ARCH 739-740). | not used | ADD | Chain and positions: value an option at IB's mark when bid/ask is wide or absent (after hours), labelled "IB mark". Use 232, the documented id. |
| `tick:38` | Bid EFP computation. | not implemented. | not used | SKIP-scope | Futures. |
| `tick:39` | Ask EFP computation. | not implemented. | not used | SKIP-scope | Futures. |
| `tick:40` | Last EFP computation. | not implemented. | not used | SKIP-scope | Futures. |
| `tick:41` | Open EFP computation. | not implemented. | not used | SKIP-scope | Futures. |
| `tick:42` | High EFP computation. | not implemented. | not used | SKIP-scope | Futures. |
| `tick:43` | Low EFP computation. | not implemented. | not used | SKIP-scope | Futures. |
| `tick:44` | Close EFP computation. | not implemented. | not used | SKIP-scope | Futures. |
| `tick:45` | Last trade time (UNIX); default tickString. | uses (lastTime): chart header and Positions column (columns.ts:669; src/renderer/src/features/chart/ChartView.tsx). | not used | ADD | Watchlist row and chart header in extended and night sessions: "last trade 19:58" so a stale price is not read as live. |
| `tick:46` | Shortable indicator: above 2.5 at least 1000 shares, above 1.5 on locate, else not shortable; generic 236. | uses (shortable; columns.ts). | IBF M2, IBC 2.5 (6) | KEEP | - |
| `tick:47` | Not in the current table (Tape names it fundamental ratios, generic 258). | not requested (NEVER_REQUESTED, subscriptions.ts:95). observed: 258 ended the line. | IBF 1 item 4 (no fundamentals) | SKIP | Removed from the API (IBC fact 4). |
| `tick:48` | RT Volume: "price;size;time;totalVolume;VWAP;singleTrade", all trades incl. unreportable; generic 233. Sampled, no trade conditions. | uses: VWAP only (tickMap.ts applyString); turnover alerts. | IBF 3 day VWAP line | KEEP | Tape marks its vwap column unverified (columns.ts:726). |
| `tick:49` | Halted: -1 not available, 0 not halted (only for contracts in a TWS watchlist), 1 general halt, 2 volatility halt; default. | uses: halt column and halt alerts (columns.ts:684). | IBF 3 halt mark, IBC 2.2 (6) | KEEP | On Gateway, treat absence as not halted. |
| `tick:50` | Bid yield (bonds). | uses (bond lines only). | not used | SKIP-scope | Bonds. |
| `tick:51` | Ask yield (bonds). | uses (bond lines). | not used | SKIP-scope | Bonds. |
| `tick:52` | Last yield (bonds). | uses (bond lines). | not used | SKIP-scope | Bonds. |
| `tick:53` | Custom option computation (greeks from a user price). | not implemented. | not used | SKIP | No documented way to set the custom price in this area. |
| `tick:54` | Trade count for the day; generic 293. | uses (tradeCount column). | IBC 2.2 (8) proposal | ADD | Watchlist optional column "activity"; low value. |
| `tick:55` | Trades per minute; generic 294. | uses (columns.ts:721). | IBC 2.2 (8) | ADD | "Moving now" sort; low value. |
| `tick:56` | Volume per minute; generic 295. | uses (columns.ts:722). observed: also on delayed lines (tickMap.ts:198-201). | IBC 2.2 (8) | ADD | As tick:55. |
| `tick:57` | Last regular-trading-hours trade price; generic 318. | uses: chart header session quote (src/shared/sessionQuote.ts), dashed line (ChartView.tsx). observed: not on delayed lines (ARCH 791). | IBC 2.1 (2), 2.3 (12) proposals; FS 5 labels Pre-market / After-hours | ADD | Most valuable in 23-hour trading: chart header and watchlist show "close 184.20, after hours +0.8%" separately from the day change. Live lines only; fall back to the last daily bar. |
| `tick:58` | Real-time 30-day historical volatility; generic 411. | uses (rtHistVol; Positions column unverified, options Volatility tab). observed: stops outside regular hours (ARCH 731). | IBF M2 (106 / 411) | KEEP | - |
| `tick:59` | IB dividends "past12m,next12m,nextDate,nextAmount"; generic 456; sometimes needs direct routing. | uses (dividends; Positions columns, options math). observed: live lines only (ARCH 724-725); ",,," for no dividend. | IBF M2, IBF 3 | KEEP | Cache per symbol (IBC 1.7). |
| `tick:60` | Bond factor multiplier; generic 460. | uses (bond lines). | not used | SKIP-scope | Bonds. |
| `tick:61` | Regulatory imbalance; generic 225. | uses: column regImbalance, unverified (columns.ts:730). | IBC 2.5 (11) | ADD | With tick:34-36. |
| `tick:62` | News; generic 292. | not requested (NEVER_REQUESTED). | IBF M4 (tickNews, generic 292) | KEEP | News area covers tickNews. Can be combined with mdoff to save default ticks. |
| `tick:63` | Volume of the last 3 minutes; generic 595; stocks only; may be interpolated. | uses (volume3m column). | IBC 2.2 (8) | ADD | Low value; with tick:55. |
| `tick:64` | Volume of the last 5 minutes; generic 595. | uses (volume5m). | IBC 2.2 (8) | ADD | As tick:63. |
| `tick:65` | Volume of the last 10 minutes; generic 595. | uses (volume10m). | IBC 2.2 (8) | ADD | As tick:63. |
| `tick:66` | Delayed bid (after reqMarketDataType(3)). | uses (as bid). | IBF M9 Delayed | KEEP | - |
| `tick:67` | Delayed ask. | uses. | IBF M9 | KEEP | - |
| `tick:68` | Delayed last. | uses. | IBF M9 | KEEP | - |
| `tick:69` | Delayed bid size. | uses. | IBF M9 | KEEP | - |
| `tick:70` | Delayed ask size. | uses. | IBF M9 | KEEP | - |
| `tick:71` | Delayed last size (decimal since 10.44). | uses. | IBF M9 | KEEP | - |
| `tick:72` | Delayed high. | uses. | IBF M9 | KEEP | - |
| `tick:73` | Delayed low. | uses. | IBF M9 | KEEP | - |
| `tick:74` | Delayed volume. | uses. | IBF M9 | KEEP | - |
| `tick:75` | Delayed prior close. | uses (close). | IBF M9 | KEEP | - |
| `tick:76` | Delayed open; returned 15 minutes after the open is available. | uses. | IBF M9 | KEEP | - |
| `tick:77` | RT Trade Volume: like RT Volume but without unreportable, average-price and derivative trades; generic 375. | not requested (NEVER_REQUESTED). | not used | SKIP | 233 already gives VWAP; 375 adds a second, different volume figure. |
| `tick:78` | Creditman mark price: "Not currently available". | not implemented. | not used | SKIP | Not available. |
| `tick:79` | Creditman slow mark price; generic 619. | not requested. | not used | SKIP | Slower copy of the mark; 232 suffices. |
| `tick:80` | Delayed bid option computation. | not used. | not used | SKIP | As tick:10. |
| `tick:81` | Delayed ask option computation. | not used. | not used | SKIP | As tick:10. |
| `tick:82` | Delayed last option computation. | not used. | not used | SKIP | As tick:10. |
| `tick:83` | Delayed model option computation. | uses (tickMap.ts applyOption). | FS 6 with IBF M9 Delayed | KEEP | Delayed chain greeks. |
| `tick:84` | Last exchange (letter); default. | uses: raw letter column lastExch (columns.ts:676). | IBC 2.5 (12) | ADD | Venue of the last trade beside the last price; decode with SmartComponents. |
| `tick:85` | Last regulatory time (ms), with a regulatory snapshot. | not implemented. | not used | SKIP | Only with regulatory snapshots (SKIP). |
| `tick:86` | Futures open interest; generic 588. | uses (futures column). | not used | SKIP-scope | Futures. |
| `tick:87` | Average option volume; generic 105; TWS build 970+. | uses (avgOptionVolume column). | IBC 2.2 (7) "options volume 3.2x average" | ADD | Chain header and watchlist: today's option volume (29+30) against average; spots unusual activity. |
| `tick:88` | Delayed last trade time. | uses (lastTime). | not used | ADD | As tick:45 on delayed lines. |
| `tick:89` | Shortable shares; generic 236; TWS build 974+. | uses (shortableShares column). | IBF M2 | KEEP | - |
| `tick:90` | Not in the table. Tape names it delayed halted. | uses (tickMap.ts applyGeneric, as halted). | not used | HOLD | Seen by Tape, not documented: test on a delayed line of a halted stock. |
| `tick:92` | Not in the current table (legacy ETF NAV close; generic 578). | not requested; 578 refused (ARCH 738). | not used | SKIP | Refused on Tape's Gateway. Applies to 93, 94, 95 too (generic 576 / 578). |
| `tick:96` | ETF NAV last (NAV from the ETF's holdings); generic 577. | uses (etfNav column). | not used | ADD | ETF symbol facts card (IBF M2): NAV and premium or discount of the last price. |
| `tick:97` | ETF NAV frozen last, NASDAQ-listed ETFs; generic 623. | uses (etfNav until 96 arrives). | not used | ADD | Same place as tick:96, outside hours. |
| `tick:98` | Not in the current table (ETF NAV high; Tape requests it with generic 614). | uses (etfNavHigh column). | not used | SKIP | Removed from the table on 2026-10-16 (changelog); do not design on it. Applies to tick 99 too. |
| `tick:101` | Estimated IPO midpoint; generic 586. | not requested. | not used | SKIP | IPO pricing is not a Keel workflow. |
| `tick:102` | Final IPO price; generic 586. | not requested. | not used | SKIP | As tick:101. |
| `tick:103` | Delayed bid yield (bonds). | uses (bond). | not used | SKIP-scope | Bonds. |
| `tick:104` | Delayed ask yield (bonds). | uses (bond). | not used | SKIP-scope | Bonds. |
| `tick:105` | Odd lot bid price; generic 787; TWS and API 10.46+. | not requested. observed: 787 ended the line on Tape's server-193 client (ARCH 739-740). | IBC 2.5 (15) low value | HOLD | Tape now negotiates 228 (above ODD_LOT_BID_ASK_QUOTES 225): retest whether 787 still ends the line. |
| `tick:106` | Odd lot ask price; generic 787. | not requested. | IBC 2.5 (15) | HOLD | As tick:105. |
| `tick:107` | Odd lot bid size; generic 787. | not requested. | IBC 2.5 (15) | HOLD | As tick:105. |
| `tick:108` | Odd lot ask size; generic 787. | not requested. | IBC 2.5 (15) | HOLD | As tick:105. |
| `tick:109` | Odd lot bid exchange; generic 787. | not requested. | IBC 2.5 (15) | HOLD | As tick:105. |
| `tick:110` | Odd lot ask exchange; generic 787. | not requested. | IBC 2.5 (15) | HOLD | As tick:105. |
| `tick:111` | Not in the table. Tape: "SLB Rate - Fee", from generic 499. | uses (borrowFee column, unverified; tickMap.ts:81-82). | IBF M2 uses FEE_RATE bars instead | HOLD | A live borrow fee would be useful in the short-sale panel, but the id is undocumented. |
| `tick:112` | Not in the mirror. IBC line 144 says comboImpliedBid, added in API 10.53 (release notes). | not implemented. | not used | HOLD | Combo quotes for FS 6 strategies; how to request and when it arrives is undocumented. |
| `tick:113` | Not in the mirror. IBC: comboImpliedAsk. | not implemented. | not used | HOLD | As tick:112. |

### Generic tick ids (genericTickList values in the table)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `generic:mdoff` | Disables the default market data so the line carries only the listed generic ticks. | not requested. | not used | PLUMBING | For a news-only line (with 292). |
| `generic:100` | Ticks 29 / 30 option volume. | uses (underlying and option profiles). | IBF 3 | KEEP | - |
| `generic:101` | Ticks 27 / 28 open interest. | uses. | IBF 3 | KEEP | - |
| `generic:104` | Tick 23 historical volatility. | not requested. observed: refused (321). | not used | SKIP | Refused on Tape's Gateway. |
| `generic:105` | Tick 87 average option volume. | uses (optionFlow add-on). | IBC 2.2 (7) | ADD | See tick:87. |
| `generic:106` | Tick 24 implied volatility. | uses. | IBF M2 | KEEP | - |
| `generic:162` | Tick 31 index future premium. | not requested. | not used | SKIP-scope | Futures. |
| `generic:165` | Ticks 15-21 week ranges, average volume; stocks only. | uses (range add-on and underlying). | IBF M2 | KEEP | - |
| `generic:225` | Ticks 34, 35, 36, 61 auction. | uses (auction add-on, columns unverified). | IBC 2.5 (11) | ADD | See tick:34. |
| `generic:232` | Tick 37 mark price. | not requested (uses 221 instead). | not used | ADD | See tick:37. |
| `generic:233` | Tick 48 RT Volume. | uses (vwap add-on). | IBF 3 | KEEP | - |
| `generic:236` | Ticks 46, 89 shortable. | uses. | IBF M2 | KEEP | - |
| `generic:292` | Tick 62 news. | not requested. | IBF M4 | KEEP | News area. |
| `generic:293` | Tick 54 trade count. | uses (activity add-on). | IBC 2.2 (8) | ADD | Low value. |
| `generic:294` | Tick 55 trade rate. | uses. | IBC 2.2 (8) | ADD | Low value. |
| `generic:295` | Tick 56 volume rate. | uses. | IBC 2.2 (8) | ADD | Low value. |
| `generic:318` | Tick 57 last RTH trade. | uses (every stock line). | IBC 2.1 (2) | ADD | See tick:57. |
| `generic:375` | Tick 77 RT trade volume. | not requested. | not used | SKIP | See tick:77. |
| `generic:411` | Tick 58 real-time HV. | uses. | IBF M2 | KEEP | - |
| `generic:456` | Tick 59 dividends. | uses. | IBF M2, IBF 3 | KEEP | - |
| `generic:460` | Tick 60 bond factor. | uses (bonds). | not used | SKIP-scope | Bonds. |
| `generic:577` | Tick 96 ETF NAV last. | uses (etfNav add-on). | not used | ADD | See tick:96. |
| `generic:586` | Ticks 101 / 102 IPO prices. | not requested. | not used | SKIP | See tick:101. |
| `generic:588` | Tick 86 futures open interest. | uses (futures). | not used | SKIP-scope | Futures. |
| `generic:595` | Ticks 63-65 short-term volume. | uses. | IBC 2.2 (8) | ADD | Low value. |
| `generic:619` | Tick 79 slow mark. | not requested. | not used | SKIP | See tick:79. |
| `generic:623` | Tick 97 frozen NAV. | uses. | not used | ADD | See tick:97. |
| `generic:787` | Ticks 105-110 odd lots; API 10.46+. | not requested (ended the line at server 193). | IBC 2.5 (15) | HOLD | Retest at server 228. |
| `generic:221` | Not in the current table (legacy text: mark price). | uses for the mark on options and positions (subscriptions.ts:127-134). | not used | SKIP | Same mark as 232 (observed); use the documented 232. |
| `generic:499` | Not in the table. | uses for tick 111 borrow fee. | not used | HOLD | See tick:111. |
| `generic:614` | Removed from the table on 2026-10-16. | uses (etfNav add-on). | not used | SKIP | See tick:98. |
| `generic:258` | Not in the table (fundamentals). | never requested; ended the line. | not used | SKIP | Removed from the API. |

### Quote venue decoding (component exchanges)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `SmartComponentsRequest` | reqSmartComponents(reqId, bboExchange): the letter-to-exchange map for the code from tickReqParams. "Can only be used when the exchange is open" (component-exchanges.md). | not implemented (no request method in src/main/ib/tws/client.ts). | IBC 2.5 (12) proposal | ADD | Ticket quote line and depth ladder header: name the venues at the bid, ask and last. Cache the map per code because it fails while the exchange is closed. |
| `SmartComponents` | smartComponents(reqId, map of bit number to exchange and letter). | decodes, not shown (protoDecoder.ts:621-626). | IBC 2.5 (12) | ADD | As SmartComponentsRequest. |
| `SmartComponent` | Structure: bitNumber, exchange, exchangeLetter. | decodes. | IBC 2.5 (12) | ADD | As above. |
| `SmartComponent.bitNumber` | "Bit number to uniquely distinguish value." | decodes. | not used | PLUMBING | Map key. |
| `SmartComponent.exchange` | Exchange name (e.g. ARCA). | decodes. | IBC 2.5 (12) | ADD | The text on a venue chip. |
| `SmartComponent.exchangeLetter` | Single letter used in ticks 32, 33, 84 (e.g. P for ARCA in the doc's example). | decodes. | not used | PLUMBING | Lookup key for tick letters. |

### Market rules (price increments)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `MarketRuleRequest` | reqMarketRule(marketRuleId): rule ids come from ContractDetails.marketRuleIds in the order of validExchanges (doc/orders/minimum-price-increment.md). No pacing stated. | not implemented (only marketRuleIds is decoded, decoder.ts:396). | IBC 2.3 (6), 2.5 (5), 2.11 (2) proposals | ADD | Ticket, chart order-line drags, Cmd-K typed prices: snap and validate to the real increment for that price and exchange, instead of a rejection after send. Cache per rule id. |
| `MarketRule` | marketRule(marketRuleId, PriceIncrement[]). | not implemented. | IBC proposals | ADD | As MarketRuleRequest. |
| `PriceIncrement` | One band of a rule: from lowEdge upward, prices move in steps of increment. | not implemented. | IBC proposals | ADD | As MarketRuleRequest. |
| `PriceIncrement.lowEdge` | "The minimum value for triggering the affiliate increment." | not implemented. | not used | PLUMBING | Band start. |
| `PriceIncrement.increment` | "The change in price or size value." | not implemented. | not used | PLUMBING | Step inside the band. |

### Market depth (Level 2)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `MarketDepthRequest` | reqMktDepth(tickerId, contract, numRows, isSmartDepth, options): the order book; not sampled; odd lots not included; check availability with reqMktDepthExchanges; watch error 317 (doc/md/market-depth.md). | uses: one line at a time, SMART depth (src/main/market/depth.ts:99). observed: first updates after 6-13 s for SPY (ARCH 800-801). | IBF M1 Book | KEEP | Allowance: 3 books up to 400 lines (market-data-lines.md); 309 when exceeded. |
| `MarketDepthRequest.reqId` | Request id. | uses. | not used | PLUMBING | - |
| `MarketDepthRequest.contract` | Contract; SMART when isSmartDepth is true. | uses (SMART). | IBF M1 | KEEP | - |
| `MarketDepthRequest.numRows` | Rows per side. No maximum stated in the mirror. | sends a fixed value: 5 (src/main/market/depthBook.ts:6). | IBF M1: 10 levels | KEEP | 10 is not documented as allowed or refused; test. |
| `MarketDepthRequest.isSmartDepth` | true: aggregated book like TWS BookTrader, only with exchange SMART; false: direct-routed book like TWS Market Depth. | sends a fixed value: true. | IBF M1 SMART depth | KEEP | Cancel must repeat the same flag. |
| `MarketDepthRequest.marketDepthOptions` | Internal use; leave empty. | sends a fixed value: empty. | not used | PLUMBING | - |
| `MarketDepthRequest.MarketDepthOptionsEntry` | key / value pair; no description. | not implemented. | not used | PLUMBING | - |
| `MarketDepth` | updateMktDepth(tickerId, position, operation, side, price, size). The page says it is returned when isSmartDepth=True, and in the same page "Used for direct routed requests only". | uses: listened to as well as L2 (depth.ts:228-230). | IBF M1 names only updateMktDepthL2 | FIX | IB-FEATURES.md line 21 (M1): "reqMktDepth (SMART depth) → updateMktDepthL2". The official page contradicts itself on which callback carries SMART depth, so the design must state that both are handled (IBC line 151 already says so). |
| `MarketDepthL2` | updateMktDepthL2(..., marketMaker, ..., isSmartDepth): marketMaker is the exchange when smart depth, else the MPID. | uses (depth.ts:231-235); venue not shown in the Book (src/renderer/src/features/ticket/DepthBlock.tsx). | IBF M1 (venue column) | KEEP | - |
| `MarketDepthData` | Row data: position, operation, side, price, size, marketMaker, isSmartDepth. | uses. | IBF M1 | KEEP | - |
| `MarketDepthData.position` | Protobuf: "The number of positions held"; guide: the book row being updated. | uses (row index). | not used | PLUMBING | Protobuf description is wrong; the guide's meaning is the one that works (Tape). |
| `MarketDepthData.operation` | 0 insert, 1 update, 2 delete (guide). | uses (src/main/market/depthBook.ts). | not used | PLUMBING | - |
| `MarketDepthData.side` | 0 ask, 1 bid. | uses. | not used | PLUMBING | - |
| `MarketDepthData.price` | Price of the row. | uses. | IBF M1 | KEEP | Click a level to set the limit price (IBF M1). |
| `MarketDepthData.size` | Size of the row (decimal string). | uses. | IBF M1 size and cumulative bar | KEEP | - |
| `MarketDepthData.marketMaker` | Exchange holding the order (smart depth) or the market maker's MPID. | decodes into the book (depthBook.ts:30), not shown. | IBF M1 "venue" | KEEP | - |
| `MarketDepthData.isSmartDepth` | Whether the row belongs to a smart depth response. | decodes. | not used | PLUMBING | - |
| `CancelMarketDepth` | cancelMktDepth(tickerId, isSmartDepth). | uses, only after the first update. observed: a cancel before the stream starts is ignored, the stream starts anyway, a later cancel answers 310 and the line holds one of the 3 books until the session ends (ARCH 802-806). | not used | PLUMBING | Designer consequence: closing a ladder may not free its book for up to 60 s. |
| `MarketDepthExchangesRequest` | reqMktDepthExchanges(): venues for which depth is available (no parameters). | not implemented (decoder exists, no request). | IBC 2.12 (2) "depth sources" | HOLD | Whether the list reflects the user's entitlements is not documented. Tape relies on the 2152 notice instead (see err:2152). |
| `MarketDepthExchanges` | List of DepthMarketDataDescription. | decodes, not shown (protoDecoder.ts:607-618). | IBC 2.12 (2) | HOLD | As above. |
| `DepthMarketDataDescription` | exchange, secType, listingExch, serviceDataType, aggGroup per depth venue. | decodes. | IBC 2.12 (2) | HOLD | As above. |
| `DepthMarketDataDescription.exchange` | Exchange offering depth. | decodes. | IBC 2.12 (2) | HOLD | As above. |
| `DepthMarketDataDescription.secType` | Security type (STK, OPT, FUT...). | decodes. | not used | PLUMBING | Filter to STK and OPT. |
| `DepthMarketDataDescription.listingExch` | "The primary exchange where the contract is listed." | decodes. | not used | PLUMBING | - |
| `DepthMarketDataDescription.serviceDataType` | Protobuf: "A list containing all available exchanges offering market depth"; guide: whether the exchange gives only direct-routed Level 2 (Deep2) or supports smart depth. | decodes. | not used | HOLD | The two official descriptions disagree; values not listed. |
| `DepthMarketDataDescription.aggGroup` | Smart-routing group; -1 when the contract cannot be smart-routed. | decodes. | not used | SKIP | No use in a depth UI. |
| `RerouteMarketDepthRequest` | rerouteMktDepthReq: for a CFD depth request, the underlying's conId and exchange. | decodes, not shown. | not used | SKIP-scope | CFDs. |

### Tick-by-tick (time and sales)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `TickByTickRequest` | reqTickByTickData: Last, AllLast, BidAsk or MidPoint ticks. Not for options, not for combos, indices only CME; 1 request per instrument per 15 s; needs Level 1 (doc/md/live-ticks.md). Allowance 5 at 100 lines (market-data-lines.md). | not implemented (no request; event names only in src/main/ib/tws/enums.ts:96-98). | IBF M1 time and sales ('AllLast') | KEEP | 10189 on refusal. NASDAQ-routed tick data needs TotalView-OpenView plus EDS (market-data/nasdaq-market-depth.md). |
| `TickByTickRequest.reqId` | Request id. | not implemented. | not used | PLUMBING | - |
| `TickByTickRequest.contract` | Contract. "Real time tick-by-tick data is not available for options." | not implemented. | IBF M1 "time and sales for the focused symbol" | FIX | IB-FEATURES.md line 21 (M1) gives time and sales for the focused symbol without saying an option has none. The design needs a state "No time and sales for options at IB" when the focused symbol is an option or a combo. |
| `TickByTickRequest.tickType` | Case-sensitive "Last", "AllLast", "BidAsk", "MidPoint"; AllLast adds combo, derivative and average-price trades. | not implemented. | IBF M1 'AllLast' | KEEP | - |
| `TickByTickRequest.numberOfTicks` | Non-zero: first returns that many historical ticks (max 1000), then live ones. | not implemented. | not used | ADD | Time and sales opens full (up to 1000 recent prints) instead of empty. |
| `TickByTickRequest.ignoreSize` | Omit size-only updates; BidAsk only. | not implemented. | not used | SKIP | Keel uses AllLast. |
| `TickByTickData` | Tick-by-tick message: one of historicalTickLast, historicalTickBidAsk, historicalTickMidPoint. | not implemented. | IBF M1 | KEEP | Halted tick: price 0, size 0, pastLimit set; the next such tick is unhalted (live-ticks.md). |
| `TickByTickData.reqId` | Request id. | not implemented. | not used | PLUMBING | - |
| `TickByTickData.tickType` | Type of tick: for the last callback 1 Last, 2 AllLast; other values not documented. | not implemented. | not used | PLUMBING | - |
| `TickByTickData.historicalTickLast` | time, tickAttribLast, price, size, exchange, specialConditions (tws-api/ref/historical-tick-last.md). | not implemented. | IBF M1 prints | KEEP | Trade-condition decoding link removed 2026-09-24: show specialConditions raw or not at all. |
| `TickByTickData.historicalTickBidAsk` | time, tickAttribBidAsk, bid/ask price and size. | not implemented. | IBC 2.5 (2) mentions 'BidAsk' | SKIP | Uses a second of the 5 streams for quote changes the ladder already shows. |
| `TickByTickData.historicalTickMidPoint` | time, price (midpoint), size. | not implemented. | not used | SKIP | Low value. |
| `CancelTickByTick` | cancelTickByTickData(reqId). | not implemented. | not used | PLUMBING | Needed to give the stream back to the 5-stream budget. |
| `TickAttribLast` | Attributes of a last tick: pastLimit, unreported. | not implemented. | IBC 2.3 (9) halt markers | ADD | Time and sales and chart: halt and resume markers, and unreported prints shown muted. |
| `TickAttribLast.pastLimit` | "Price is beyond the prior limit"; with price 0 and size 0 it marks a halt. | not implemented. | IBC 2.3 (9) | ADD | Halt marker in time and sales and on the chart. |
| `TickAttribLast.unreported` | "Flag if the tick was initially unreported." | not implemented. | not used | ADD | Mute or tag such prints so a late print is not read as a price move. |
| `TickAttribBidAsk` | Attributes of a BidAsk tick: bidPastLow, askPastHigh. | not implemented. | not used | SKIP | Only with BidAsk ticks (SKIP). |
| `TickAttribBidAsk.bidPastLow` | Bid below the day's low. | not implemented. | not used | SKIP | As above. |
| `TickAttribBidAsk.askPastHigh` | Ask above the day's high. | not implemented. | not used | SKIP | As above. |

### 5-second real-time bars

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `RealTimeBarsRequest` | reqRealTimeBars: one 5-second OHLC bar every 5 s. Same pacing as historical requests (60 per 600 s); counts as a Level 1 line (doc/md/5-second-bars.md). | not implemented (live candle built from quotes, history reloaded every 60 s; ARCH 621). | IBF 3 "Keel records today's ... 5-second bars"; IBC 2.3 (2), 2.9 (1) | KEEP | Recording bars for many symbols costs one line each; error 10225 after a bust means resubscribe. |
| `RealTimeBarsRequest.reqId` | Request id. | not implemented. | not used | PLUMBING | - |
| `RealTimeBarsRequest.contract` | Contract. | not implemented. | IBF 3 | KEEP | - |
| `RealTimeBarsRequest.barSize` | "Currently being ignored"; only 5 s. | not implemented. | not used | PLUMBING | Send 5. |
| `RealTimeBarsRequest.whatToShow` | TRADES, MIDPOINT, BID, ASK. | not implemented. | IBF 3 (TRADES implied) | KEEP | Volume, WAP and count only with TRADES; options or quiet symbols may need MIDPOINT. |
| `RealTimeBarsRequest.useRTH` | 1 regular hours only; 0 includes data outside regular hours. | not implemented. | not used | HOLD | Whether useRTH 0 covers 21:00-04:00 and the Early hour on SMART is not documented for real-time bars (IBS question 13). |
| `RealTimeBarsRequest.realTimeBarsOptions` | Internal use. | not implemented. | not used | PLUMBING | - |
| `RealTimeBarsRequest.RealTimeBarsOptionsEntry` | key / value pair; no description. | not implemented. | not used | PLUMBING | - |
| `RealTimeBarTick` | realtimeBar(reqId, time, open, high, low, close, volume, WAP, count). | not implemented (event name only, enums.ts:83). | IBF 3 | KEEP | - |
| `RealTimeBarTick.reqId` | Request id. | not implemented. | not used | PLUMBING | - |
| `RealTimeBarTick.time` | Guide: the bar's start time, epoch seconds. Protobuf: "Formatted as HH:MM:ss (UTC assumed...)" with type int64. | not implemented. | IBF 3 | KEEP | Pages disagree; int64 matches epoch seconds. Test. |
| `RealTimeBarTick.open` | Bar open. | not implemented. | IBF 3 | KEEP | - |
| `RealTimeBarTick.high` | Bar high. | not implemented. | IBF 3 | KEEP | - |
| `RealTimeBarTick.low` | Bar low. | not implemented. | IBF 3 | KEEP | - |
| `RealTimeBarTick.close` | Bar close. | not implemented. | IBF 3 | KEEP | - |
| `RealTimeBarTick.volume` | Volume; TRADES only. | not implemented. | IBF 3 | KEEP | - |
| `RealTimeBarTick.WAP` | Weighted average price rounded to the minimum increment; TRADES only. | not implemented. | not used | ADD | A VWAP line from bars (WAP x volume) when generic 233 is not on the line. |
| `RealTimeBarTick.count` | Trades in the bar; TRADES only. | not implemented. | IBC 2.3 (2) "true volume and trade count" | ADD | Chart reading line: trades in the forming bar. Low value. |
| `CancelRealTimeBars` | cancelRealTimeBars(tickerId). | not implemented. | not used | PLUMBING | Frees the line. |

### Budgets and entry conditions (market-data section of the documentation site)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `md:lines` | Simultaneous lines per username, counted across TWS watchlists and all API connections; over the cap new requests get an error (101). At least 100; after the first month max(commissions / 8, equity x 100 / 1,000,000, 100) (market-data/market-data-lines.md). | uses: cap 95 (subscriptions.ts:11), visible owners first (ARCH 704-706). | IBF M9 "lines in use of 100", IBF 4, IBC 3 line 369 | KEEP | 5-second bar streams count as lines too. |
| `md:depth-allowance` | Max Level II books: 3 up to 400 lines, 4 at 401-500, ... 10 at 1001-1100, 11-60 above (market-data-lines.md). Error 309 text: several requests for the same security count once. | uses: 1 book, the market data check may hold a second for seconds (ARCH 797-799). | IBF M1 "1 of 3 books", IBF M9, IBC line 371 | KEEP | - |
| `md:tbt-allowance` | Tick-by-tick: 5 at 100 lines, 10 at 101-200, ... 55 at 1001-1100, 60-500 above (market-data-lines.md). | not implemented. | IBF M9 "5 tick-by-tick streams", IBF 4 | KEEP | IBC line 372 keeps "plan for 3" because a legacy page differed; the current page says 5. |
| `md:quote-booster` | Table column "Number of subscribed Quote Booster packs": 0 at 100 lines up to 10 at 1001-1100; "special offer" above. Price not on the page. | not implemented. | IBC line 369 (USD 30, at most 10 packs) | SKIP | Account purchase, not an API feature; the price comes from a page outside the mirror. |
| `md:update-frequency` | Watchlist data is sampled: US stocks, futures, bonds, indices 250 ms; US options 100 ms; forex 5 ms (streaming-data.md). | not stated in code; renderer batches quote changes every 100 ms (ARCH 709-711). | IBC line 125 | KEEP | Flash effects (FS 2 "Last flashes") can never exceed 4 per second per stock. |
| `md:requirements` | Requirements: an opened IB account (demo accounts cannot subscribe), IBKR PRO, USD 500 besides the cost of subscriptions, subscribe in Client Portal, enable the Market Data API Acknowledgement (market-data/requirements.md); compliance questionnaires completed, else API market data is denied (compliance/understanding-certification.md). | uses: Settings › Market data shows the API acknowledgement tip when a market is delayed or not subscribed (ARCH 945-946). | IBC fact 8 (line 21), lines 125, 358, 388 list Non-Professional status as an entry condition | FIX | Non-Professional status is not on the requirements page; it is a classification (default Professional) that changes fees and the regulatory snapshot cap. Add the compliance questionnaires and "demo accounts cannot subscribe". |
| `md:api-ack` | Market Data API Acknowledgement required for any API data; without it requests answer "not subscribed"; log out of all platforms and back in after signing (compliance/api-acknowledgement.md). | uses (tip in Technical details). | IBC 2.12 (2) checklist | KEEP | - |
| `md:pro-status` | All users are Professional by default; individuals update their status in Client Portal (market-data/professional-vs-non-professional.md). | not implemented. | IBC line 10 (prices), fact 8 | KEEP | Correct as a fee and cap fact; wrong as an entry condition (see md:requirements). |
| `md:min-equity` | USD 500 minimum for individual accounts, not counting fees; services terminated after a Market Data Violator notice when equity falls below it (requirements.md). | not implemented. | IBC line 388 | KEEP | - |
| `md:fees` | Subscriptions paid each calendar month, not pro-rated, no usage fees afterwards (requirements.md). | not implemented. | not used | SKIP | Account matter; no API surface. |
| `md:per-user` | Data is provisioned per username; a second user on the account does not inherit it (market-data/market-data-users.md). | not implemented. | IBC line 388 | KEEP | - |
| `md:paper-sharing` | One live user can share data with one paper user; both Gateways must run on the same machine; not with the Web API (market-data-users.md). | uses: hint "share the live account's market data, which takes up to a day" when nothing is live on paper (ARCH 940-942). | not used | ADD | Settings › Market data on a paper login with no live data: say why and how to share. |
| `md:tws-vs-api` | Free on-platform data is often TWS-only; API is off-platform and may need the paid bundle with the same name (market-data/tws-data-vs-api-data.md). | uses: 10089 shown as NO DATA "Not subscribed" (ARCH 935). | IBC fact 8, line 125 | KEEP | - |
| `md:l1-vs-l2` | Level 1 subscriptions give watchlist data, tick-by-tick, historical bars and ticks; Level 2 only for depth; OPRA for all US options; greeks need the underlying's subscription too (requirements.md). | uses (Settings rows per market). | IBC 1.7 / 1.8 | KEEP | - |
| `md:nasdaq-depth` | NASDAQ depth or tick data off-platform needs all three US Level 1 networks (or the Add-On Streaming Bundle), NASDAQ TotalView-OpenView and TotalView-OpenView EDS. With Network C and TotalView but no EDS, "NASDAQ data will not be available whatsoever through the API" (market-data/nasdaq-market-depth.md). | not implemented; 2152 lists the missing exchanges. | IBF M1 not-subscribed text "needs a Level 2 subscription at IB"; IBC fact 9 | FIX | IB-FEATURES.md line 21 (M1): the not-subscribed text must name the NASDAQ requirement (TotalView-OpenView plus its EDS add-on plus all three Level 1 networks), and warn that TotalView without EDS removes NASDAQ data from the API entirely. |
| `md:index-subs` | Options or futures subscriptions do not include the underlying index; values based on the underlying need the network subscription as well (popular-market-data-subscriptions.md). | uses: SPX on CBOE in the market data check (ARCH 883). | FS 1 strip SPX / NDX / RUT / VIX; IBC 2.1 | KEEP | Each strip tile needs its own no-data state. |
| `md:regsnap` | Regulatory snapshot: USD 0.01; caps 150 per network per month for non-professionals (4500 / 2300 / 2300 professional); auto-subscribe at the network fee; "not available for ETFs, Options, Futures" (regulatory-snapshots.md) against "US stocks and options" (streaming-data.md). | not implemented. | IBC lines 129, 276, 385 | HOLD | IBC says "not on paper accounts" and "1 per minute" citing a "current page"; neither appears on the current mirror pages. Test on paper before any design use. |
| `md:licence` | Data is for the account holder's trading-related use; local storage allowed; no display to others, no shared signals, no derived models; historical pacing is separate and does not grow with lines (market-data/faq.md). | not applicable. | IBC line 389 | KEEP | - |

### Quotes in the night and Early sessions (23-hour trading)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `session:night-smart` | Not documented in the mirror's market data pages: no page says whether reqMktData on SMART streams 21:00-04:00. | uses: treats the night as trading through SMART, last price is live (src/shared/sessionQuote.ts:12-14). observed: SMART useRTH 0 bars cover 21:00-20:00 for AAPL, tradingHours 21:00-20:00 (ARCH 236-238, 621-623). | IBS lines 126-127, IBS question 13 (line 190); FS 1 line 18 | HOLD | Bars on SMART through the night are observed; streaming quotes on SMART at night are not explicitly recorded. Test reqMktData on SMART for a stock and an ETF at 23:00 ET. |
| `session:early` | Not documented in the mirror's market data pages. IBS: Early (20:00-21:00) trades only on IBKR's venues; a TWS chart of that hour needs the Early exchange; "free overnight market data" with US stock permission, API untested (IBS lines 62-64). | observed: no SMART bar at 20:00 (AAPL 1 hour bars from 21:00, ARCH 622-623). Not requested on exchange EARLY. | IBS line 126 venue tag "EARLY" and empty state "No Early quotes, last 20:00" | HOLD | Test reqMktData and reqHistoricalData on exchange EARLY at 20:30 ET, and whether that data is free. |
| `session:overnight-venue` | Exchange OVERNIGHT was retired on 2026-12-06 (IBS line 32). | observed: history on OVERNIGHT answers 200 "No security definition" (ARCH 623). | IBC line 450 marks it obsolete | SKIP | Never request quotes or bars on OVERNIGHT. |

### Server versions 220 to 227 (market data)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `sv:220` | MARKET_DATA_VOLUMES_IN_SHARES: not documented in the mirror. The mirror still says sizes of US stocks have "a multiplier of 100" (TickSize) and average volume "Multiplier of 100" (tick 21). | negotiates up to 228 (src/main/ib/tws/messageIds.ts:70); shows volume as received, as shares (ARCH 1051). | IBF 3 relative volume; FS 2 volume | HOLD | Test at server 228: tick 8, 21, 74 and bid/ask sizes for AAPL against TWS. If shares, the "multiplier of 100" text is stale. |
| `sv:222` | FRACTIONAL_LAST_SIZE: the mirror's changelog (2026-01-26) says ticks 5 and 71 return a decimal from API 10.44. | negotiates; sizes decoded as decimals. | not used | PLUMBING | Parse sizes as decimals. |
| `sv:224` | USE_PRECISION_FROM_SEC_DEF: not documented. TickReqParams has lastPricePrecision and lastSizePrecision. | negotiates; precision fields dropped. | not used | HOLD | See TickReqParams.lastPricePrecision. |
| `sv:225` | ODD_LOT_BID_ASK_QUOTES: the tick table says ticks 105-110 need TWS and API 10.46+. | negotiates; generic 787 never requested. | IBC 2.5 (15) | HOLD | See tick:105. |
| `sv:227` | COMBO_IMPLIED_BID_ASK: not documented in the mirror. | negotiates; ticks 112 / 113 not mapped. | not used | HOLD | See tick:112. |

### Error codes of this area (tws-api/doc/error/codes.md)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `err:101` | Max number of tickers reached (TWS and API lines together). | uses: own -1 "line limit" before IB says 101 (subscriptions.ts:13). | IBF M9, IBC 2.2 (5) "paused: line limit" | KEEP | - |
| `err:300` | Can't find EId with ticker id (cancel of an unknown stream). | observed: a cancel after an IB-dropped line only answers 300 (ARCH 774-775). | not used | PLUMBING | - |
| `err:309` | Max number (3) of market depth requests; several requests for the same security allowed. | uses: retried once when this client's own lines are gone (ARCH 806-807). | IBF M9, IBF 4 "a fourth is refused with the reason" | KEEP | - |
| `err:310` | Can't find the subscribed market depth (cancel). | observed: after a cancel sent before the stream started (ARCH 802-805). | not used | PLUMBING | - |
| `err:316` | Market depth HALTED; re-subscribe. | not handled specially. | not used | PLUMBING | Re-subscribe the ladder automatically. |
| `err:317` | Market depth RESET; empty the book before applying new entries. | uses (depth.ts:29-30). | not used | PLUMBING | - |
| `err:321` | Server error validating a request; Tape reads its text for legal generic ticks. | uses: steps generic list down full, core, none (ARCH 774-783). | not used | PLUMBING | Official text is generic; the "Legal ones" list is observed only. |
| `err:354` | Requested market data not subscribed (or delayed data not available). | uses: NO DATA "Not subscribed"; with type 4 a delayed line may follow (ARCH 887-890). | IBF M9 | KEEP | - |
| `err:420` | Invalid real-time query; pacing information. | not handled specially. | not used | PLUMBING | - |
| `err:2152` | "Market depth smart depth exchanges." Official description empty. | uses: parses the exchanges with and without depth (src/shared/depthPermissions.ts:1-4, 26-33). observed: text "Exchanges - Depth: IEX; Top: ...; Need additional market data permissions - Depth: NASDAQ; ...", may arrive 12 s after the request (ARCH 894). | IBC 2.12 (2) "depth sources" | ADD | Book header: "Book from IEX only. NASDAQ, NYSE, ARCA need Level 2 at IB." A partial book otherwise misleads (ARCH 905). |
| `err:10089` | API data requires subscription: the user's data does not extend to API use. | uses: NO DATA "Not subscribed" (ARCH 935). | IBC 2.1 (1), 2.2 (5) | ADD | Settings › Market data: distinguish "subscribed in TWS but not for API" from "not subscribed". |
| `err:10090` | Part of requested data not subscribed (e.g. option greeks without the underlying's subscription). | uses (NO DATA). | IBC 2.2 (5) | ADD | Chain: "Greeks need the stock's subscription too" instead of blank greeks. |
| `err:10091` | Part of requested data requires additional subscription for API. | uses (NO DATA). | not used | ADD | As err:10089. |
| `err:10186` | Not subscribed; delayed data is not enabled. | uses (a dead code, quotes.ts:103). | IBF M9 | PLUMBING | Means reqMarketDataType(3/4) was not sent. |
| `err:10189` | Failed to request tick-by-tick: other IP session or no permissions. | not implemented. | IBF M1 | PLUMBING | Time and sales "not available" state. |
| `err:10197` | No market data during competing session (paper and live of the same user at once). | uses: shown red with "log out of the other session" (ARCH 937-940); lines kept open. observed: after it ends some lines never get tick 9 (ARCH 825-826). | not used | ADD | Settings and a sticky notice: why every price stopped while connected, and what to do. |
| `err:10213` | Regulatory snapshot not permitted for the symbol via API. | not implemented. | IBC line 129 | SKIP | Regulatory snapshots skipped. |
| `err:10225` | Bust event; real-time bars subscription deactivated; resubscribe. | not implemented. | IBC line 153 | PLUMBING | Resubscribe automatically. |
| `err:10167` | Not in the official table. Tape: delayed data shown on a line. | uses (DELAYED_FALLBACK_CODE, quotes.ts:105). | IBC 2.1 (1) | HOLD | Observed only. |
| `err:10168` | Not in the official table. Tape: SMART delayed while type 1 requested. | uses (quotes.ts:103-107). | not used | HOLD | Observed only. |

Verdict counts (all rows, checklist and extra): KEEP 89, ADD 53, FIX 5, HOLD 32, PLUMBING 51, SKIP-scope 20, SKIP 46. Total 296 rows (105 checklist keys, 191 extra rows).

## What this area adds to the design

Ranked by value for one person trading US stocks, ETFs and their options.

1. Last regular-hours trade (generic 318, tick 57). Chart header, watchlist Chg and the market strip: in 23-hour trading, show the regular close and the move since it separately from the day change ("Close 184.20 · After hours +0.8%"), plus a dashed close line on the chart. Spares the user from mistaking a night move for the day's change. Live lines only (not on delayed lines, Tape); fall back to the last daily bar. Needs Level 1.
2. Market rules (`MarketRuleRequest`, `MarketRule`, `PriceIncrement`). Ticket price fields, chart order-line drags, Cmd-K typed prices: snap to the real increment for the price band and exchange (sub-penny below USD 1, option nickel or penny bands). Spares rejections after send. No subscription; cache per rule id.
3. Primary-exchange fallback (`tape:primary-exchange-fallback`). Watchlist row, chart header, ticket: when SMART answers delayed but the listing exchange is live with the same subscriptions (observed on Tape's paper account), show the exchange's live quote labelled "Live · NASDAQ, not the NBBO". Needs primary exchange from contract details; one extra line for 10 s.
4. Competing-session state (`err:10197`). A sticky notice and the Settings market rows: "No prices: this username is using market data in another session (paper and live at once). Log out of the other one." Spares the user a silent freeze that looks like a Keel fault.
5. Partial-book disclosure (`err:2152`). Depth ladder header: name the exchanges the book comes from and those that need Level 2 ("Book from IEX only"). Spares misreading a one-venue book as the market. Arrives up to 12 s late (Tape).
6. Time and sales prefilled (`TickByTickRequest.numberOfTicks`, up to 1000). Opens with recent prints instead of an empty list. Same subscription as tick-by-tick.
7. Halt and unreported marks in time and sales (`TickAttribLast.pastLimit`, `unreported`). Halt / resume rows and chart markers; unreported prints muted. Tick-by-tick only (stocks).
8. Last trade time (tick 45, delayed 88). Watchlist and chart header in extended and night hours: "last trade 19:58" so a stale price is visible as stale. Default tick, no extra cost.
9. Venue chips (`SmartComponentsRequest`, ticks 32, 33, 84). Ticket quote line and ladder header: which exchanges hold the bid, the ask and printed the last trade. Needs a live subscription; the map request works only while the exchange is open, so cache it.
10. Bid and ask sizes (ticks 0, 3). Ticket quote line "184.32 x 300 / 184.35 x 500": how much stands at the price the ticket defaults to. Default ticks.
11. IB mark (generic 232, tick 37). Chain and positions: value options at IB's mark when the spread is wide or quotes are absent after hours, labelled "IB mark". Tape uses 221 for the same value; use the documented 232.
12. Subscription-specific no-data reasons (`err:10089`, `err:10091`, `err:10090`). Settings › Market data and the chain: "subscribed for TWS but not for the API", "greeks need the stock's subscription too".
13. Frozen data (`md:frozen`). Watchlist and chain after the close: last known bid/ask instead of blanks, labelled "at close". Same subscription as live; type 4 already includes it.
14. Average option volume (generic 105, tick 87). Chain header and watchlist: today's option volume against its average. Level 1 on the underlying.
15. Auction data (generic 225, ticks 34, 35, 36, 61). Ticket for MOC / LOC / at-the-open orders: indicative price, volume, imbalance. The feeding subscription is not stated; Tape marks its columns unverified.
16. ETF NAV (generics 577, 623; ticks 96, 97). ETF symbol facts card: NAV and premium or discount. Frozen NAV for NASDAQ ETFs only.
17. Paper data sharing hint (`md:paper-sharing`). Settings › Market data on a paper login with nothing live: share the live user's data (one paper user; both Gateways on the same machine).
18. Real-time bar WAP and count (`RealTimeBarTick.WAP`, `count`). VWAP from bars when RT Volume is not on the line; trades in the forming bar. TRADES only; one line per stream.
19. Activity ticks (generics 293, 294, 295, 595; ticks 54-56, 63-65). Optional watchlist columns and a "moving now" sort. Low value; stocks only.

## What must be corrected

1. IB-FEATURES.md line 21 (M1), depth callback. Wrong: "`reqMktDepth` (SMART depth) → `updateMktDepthL2`" as the only callback. Right: handle both `updateMktDepth` and `updateMktDepthL2`; the official page says SMART depth arrives on `updateMktDepth` and in the same page calls it "Used for direct routed requests only", while the L2 callback's `marketMaker` "is the exchange holding the order if isSmartDepth is True". Evidence: tws-api/doc/md/market-depth.md (Receive Market Depth); Tape src/main/market/depth.ts:228-235 listens to both.
2. IB-FEATURES.md line 21 (M1), time and sales for options. Wrong: time and sales "for the focused symbol" with no exception. Right: "Real time tick-by-tick data is not available for options" and not for combos; the Book needs a "No time and sales for options at IB" state when the focused symbol is an option or a strategy. Evidence: tws-api/doc/md/live-ticks.md (Introduction).
3. IB-FEATURES.md line 21 (M1), not-subscribed text. Wrong: "A full book needs a Level 2 subscription at IB". Right: for NASDAQ stocks the API needs all three US Level 1 networks (or the Add-On Streaming Bundle), NASDAQ TotalView-OpenView and the TotalView-OpenView EDS add-on; with TotalView but without EDS, NASDAQ data is not available through the API at all. Evidence: market-data/nasdaq-market-depth.md; IB-CAPABILITIES.md fact 9 (line 22) already states it.
4. IB-FEATURES.md line 50 (phrase book). Wrong: "Delayed 15 min (no subscription)". Right: the delayed page says "15 – 20 minutes" (the streaming page says 10-15), delayed data only flows after `reqMarketDataType(3)` or `(4)`, and delayed US stock quotes are not assured (IB-CAPABILITIES fact 7, line 20). Use "Delayed (15-20 min)" and keep a separate "Not subscribed" state. Evidence: tws-api/doc/md/delayed-data.md (Market Data Types table), tws-api/doc/md/streaming-data.md (reqMktData); Tape uses "15–20 min delay" (ARCH 934).
5. IB-CAPABILITIES.md fact 8 (line 21), and lines 125, 358, 388. Wrong: Non-Professional status listed among the entry conditions for API market data. Right: the requirements page lists an opened account (demo accounts cannot subscribe), IBKR PRO, USD 500 besides subscription costs, subscribing in Client Portal and enabling the Market Data API Acknowledgement; the compliance questionnaires must be completed or API market data is denied. Professional or Non-Professional is a classification (Professional by default) that sets fees and the regulatory snapshot cap, not a condition for receiving data. Evidence: market-data/requirements.md (Market Data Requirements), market-data/compliance/understanding-certification.md, market-data/professional-vs-non-professional.md.

## Observed by Tape on a real Gateway

1. Line budget: Tape opens at most 95 lines, visible surfaces first, rest marked "line limit" (src/main/market/subscriptions.ts:11; ARCH 704-706).
2. Market data type 4 is set after every handshake and after 1101, and all lines are requested again (ARCH 706-708; src/main/market/quotes.ts:1234).
3. With type 4, IB may answer 354 and half a second later send type 3 and 10167 on the same line (SPX); a line's first answer must be watched for 1.5 s, 4 s after a 354 (ARCH 887-890).
4. The paper account received the SMART quote of AAPL delayed while NASDAQ's own quote was live with the same subscriptions (10168 with type 1 requested); NVDA, MSFT, SPY were live on SMART (ARCH 834-837).
5. IB serves market data directly on the primary exchange codes it reports: NASDAQ, NYSE, ARCA, AMEX, BATS (ARCH 863-864).
6. Tick 9 (prior close) arrives with the first ticks, sometimes before marketDataType, then only when it changes; after a 10197 episode some lines never got it, so Tape re-requests after 12 s (ARCH 819-830).
7. Error 321 lists the legal generic ticks: the same 30 ids for every sec type (paper, server 193, October 2026); 104, 576, 578 refused; 258 and 787 ended the line (ARCH 735-742; subscriptions.ts:66-73).
8. Generic 411 (real-time HV) stops outside regular hours (ARCH 731).
9. Dividends (tick 59) arrive only on live lines, never on delayed ones; ",,," means no dividend (ARCH 721-725).
10. On delayed lines IB still sends the mark, the 165 week ranges and average volume, IV, open interest and the volume rate (src/main/market/tickMap.ts:197-201).
11. On an option line, only the open-interest tick matching its right carries a value (the other is 0), and the option-volume ticks repeat its own day volume (tickMap.ts:338, 346).
12. Generics 221 and 232 return the same mark (ARCH 739-740).
13. Depth: SPY SMART depth started 6-13 s after the request; a cancel sent before the first update is ignored, the stream starts, a later cancel answers 310, and the book keeps one of the 3 slots until the session ends (ARCH 800-806).
14. Without Level 2 subscriptions the SMART book came from IEX only; the 2152 notice names exchanges with depth and those needing permissions, and can arrive 12 s after the request, after the cancel (src/shared/depthPermissions.ts:1-4; ARCH 894, 905).
15. Error 10197 (competing live session) stops data without ending lines; Tape keeps them open and shows the state in red (ARCH 708-709, 937-940).
16. A paper login with nothing live: the fix is sharing the live user's market data, which "takes up to a day" (ARCH 940-942).
17. 23-hour trading (checked 2026-12-08): AAPL tradingHours run 21:00-20:00; SMART with useRTH 0 returns bars through the night; there is no SMART bar at 20:00 (the Early hour) (ARCH 236-238, 621-623).
18. The OVERNIGHT exchange now answers 200 "No security definition" for history (ARCH 623).
19. Day volume (tick 8) is treated as shares, includes extended hours, and a new day starts at IB's 20:00 roll (ARCH 1051).
20. Tape marks its VWAP, auction, real-time HV and borrow-fee columns "unverified": their unit or source has not been confirmed live (src/renderer/src/features/portfolio/columns.ts:714, 726-730, 741).

## Conflicts and open questions

Official text against observed behaviour (the observation, made on a real Gateway, is the stronger evidence):
- Delayed frozen (type 4): the delayed page says it returns the previous day's data during the session; Tape receives streaming delayed data (type 3) with it.
- Generic 104 (historical volatility, tick 23) is in the official table; Tape's Gateway refused it with 321.
- Generic 221 is not in the current table; Tape's Gateway accepts it and returns the same mark as 232.
- Generic 614 (ETF NAV high / low) and 499 (borrow fee, tick 111) are not in the current table; Tape's Gateway accepts them. Tick 90 (delayed halted) arrives but is undocumented.
- Volume units: the mirror says US stock sizes have "a multiplier of 100" and average volume is "Multiplier of 100"; server version 220 is named MARKET_DATA_VOLUMES_IN_SHARES and Tape treats tick 8 as shares. Untested: compare tick 8 and tick 21 with TWS at server 228.

Official pages against each other:
- Which depth callback carries SMART depth (market-depth.md says both things).
- Delay length: "15 – 20 minutes" (delayed-data.md table), "10-15 minutes" (streaming-data.md), "15-minute" (delayed-data.md introduction).
- Regulatory snapshot scope: "US stocks and options" (streaming-data.md) against "not available for ETFs, Options, Futures" (regulatory-snapshots.md).
- RealTimeBarTick.time: epoch seconds (5-second-bars.md) against "HH:MM:ss" (protobuf page, field typed int64).
- DepthMarketDataDescription.serviceDataType: "a list of exchanges offering depth" (protobuf) against "whether the exchange gives only direct-routed Deep2 data or smart depth" (market-depth.md).
- MarketDepthData.position: "number of positions held" (protobuf) against "the order book's row being updated" (guide).
- The tick-by-tick guide maps MIDPOINT to "EWrapper.cancelTickByTickData()" and uses whatToShow words (BID_ASK, MIDPOINT) for a field that takes BidAsk / MidPoint: editing errors; follow the request parameter text.
- The 2026-10-16 changelog says ticks "97 and 98 (ETF Nav High/ETF Nav Low)" were removed and "tick 99" is for NASDAQ ETFs, while the table lists 96 NAV last and 97 frozen NAV for NASDAQ ETFs: the changelog's numbers look shifted by one.
- IB-CAPABILITIES lines 129 and 385 say regulatory snapshots are refused on paper and paced at 1 per minute, citing a current page; the current mirror pages (regulatory-snapshots.md, streaming-data.md) state neither.

Scope conflict in the Keel documents:
- FEATURE-SPEC.md line 18 switches the strip to ES / NQ / RTY futures after the index close. Futures are out of scope; index values are read-only context. A scope-compatible night strip would use SPY / QQQ / IWM on SMART, but whether SMART streams quotes at night is untested (Tape observed bars only).

Not tested by anyone:
- Whether reqMktData on SMART streams quotes 21:00-04:00, and what exchange EARLY returns for quotes and bars 20:00-21:00 (and whether it is free through the API).
- Whether a snapshot (snapshot=true) holds a market data line during its 11 s.
- Whether generic 787 (odd lots) still ends the line at server 228, and how ticks 112 / 113 (combo implied bid / ask) are requested.
- What lastPricePrecision and lastSizePrecision contain, and which TickPrice.attrMask bits arrive (preOpen, pastLimit).
- Whether numRows 10 is accepted for SMART depth, and whether reqMktDepthExchanges reflects the user's entitlements.
- Whether useRTH 0 on real-time bars covers the night session.
- Which subscription feeds the auction ticks (generic 225).
- Tick-by-tick allowance in practice (5 at 100 lines per the current page; a legacy page implied 3).
