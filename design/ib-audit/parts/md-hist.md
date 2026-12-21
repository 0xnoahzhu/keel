# Historical data, scanners, news and events

This area covers everything IB Gateway answers about the past and about the market at large: historical bars (reqHistoricalData with every whatToShow value, bar size and duration, keepUpToDate updates and the SCHEDULE answer), the earliest data point (head timestamp), volume-at-price histograms, historical ticks (time and sales, bid/ask, midpoint), market scanners (parameters XML and subscriptions), news (providers, live headlines through generic tick 292, historical headlines, article bodies), IB bulletins, Wall Street Horizon corporate events, and the pacing and history limits that govern all of it. The checklist has 179 lines (48 messages and message maps, 7 structures, 124 fields; WshEventData is both a message and a structure, so 178 distinct keys, one row each), plus extra rows for the 15 whatToShow values, bar sizes, durations, the history limits, pacing rules, news providers, generic tick 292, the undocumented earnings scan and the error codes of this area. Sources: the mirror under `ib-api-docs/tws-api` (doc/md/historical-bars, earliest-data-point, histogram-data, historical-ticks, market-data-limitations, pacing-limitations, doc/market-scanner/*, doc/news/*, doc/bulletins, doc/wall-street-horizon/*, the protobuf and ref pages, changelog 2026-10-13, 2026-11-18, 2026-11-30) and `ib-audit/extracts/error-codes.tsv`; Tape 1.3.0 at commit 89c321d; Keel's FEATURE-SPEC.md, IB-FEATURES.md, IB-CAPABILITIES.md, IB-SESSIONS.md.

## Comparison

### Historical bars: the request (HistoricalDataRequest, reqHistoricalData)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `HistoricalDataRequest` | OHLC bars for a contract over a duration ending at endDateTime, in one of 21 bar sizes and one whatToShow type; answered by HistoricalData then HistoricalDataEnd; with keepUpToDate, HistoricalDataUpdate follows. Protobuf from server version 208 | uses: market/history.ts requestBars (line 389) for every chart, the indicator alerts and the options Volatility tab; client.ts:600; protobuf when sv >= 208 (messageIds.ts:293) | FEATURE-SPEC §3 chart and day replay, §5 Charts grid, §1 strip mini chart; IB-FEATURES M2 (IV, HV, fee sparklines) | KEEP | Pacing: see the pace rows. History is filtered (lower volume than live) and adjusted after the fact, so stored bars can go stale (Tape reloads on a 1 percent close mismatch, historyParams.ts:581) |
| `HistoricalDataRequest.reqId` | Request id echoed on every answer | uses (ibRequest allocates, never reused) | not used | PLUMBING | Error 386 on a duplicate id, 366 when a cancel finds no query |
| `HistoricalDataRequest.contract` | The instrument. Documented gaps: expired options, EOD data for options, combos (sum of legs only), securities no longer trading, data before a move to another exchange | uses: STK, OPT, IND on SMART (market/ibContract.ts) | FEATURE-SPEC §3, §5 (stocks, ETFs, indices; options charts not specified) | KEEP | Tape observed: an option's 1 day / 1 week / 1 month request answers 162 "No data of type EODChart"; Tape builds option days from 8 hours bars (historyParams.ts:156-163) |
| `HistoricalDataRequest.endDateTime` | "YYYYMMDD HH:mm:ss TMZ", or UTC "YYYYMMDD-hh:mm:ss", or empty for now; must be empty with keepUpToDate | uses: empty for the newest bars, UTC "yyyymmdd-hh:mm:ss" for pages (historyPages.ts:116) | FEATURE-SPEC §3 scrolling back, ranges, day replay | KEEP | Tape observed: a time without a zone is refused with 2174; an end inside a bar returns that bar cut at the end (historyPages.ts:23-25). The protobuf field list is the same as the doc page |
| `HistoricalDataRequest.barSizeSetting` | 1, 5, 10, 15, 30 secs; 1, 2, 3, 5, 10, 15, 20, 30 mins; 1, 2, 3, 4, 8 hours; 1 day; 1 week; 1 month. Smallest bar 1 second; no yearly bar | uses every size except 2 mins and 20 mins (historyParams.ts TIMEFRAMES) | FEATURE-SPEC §3 line 59 intervals 1s-45s, 1m-30m, 1h-4h, D/W/M/Q/Y | KEEP | 45 s, quarter and year are not IB sizes: Keel derives them (15 s and 1 month merged) and must label them derived |
| `HistoricalDataRequest.duration` | How far back from endDateTime, as "N S", "N D", "N W", "N M", "N Y"; maximum per bar size in the table (1 secs: 2000 S only; all others 86400 S, 365 D, 52 W, 12 M, 68 Y) | uses S, D, W, M, Y per interval and per page (historyParams.ts, historyPages.ts) | FEATURE-SPEC §3 ranges 1M, 3M, YTD, 1Y, 5Y, Max | KEEP | The protobuf page describes this field with the text of the GTD order duration ("number of seconds the order should remain active"): a copy error; the doc page is right. Tape observed 'N D' = the last N trading sessions, 'N S' = session time |
| `HistoricalDataRequest.useRTH` | 1 = regular trading hours only; 0 = all hours the venue reports | uses: 0 for intraday charts with outside-RTH on, 1 for daily and longer and for volatility series (historyParams.ts:181-200) | FEATURE-SPEC §3 chart, §8 session rule | KEEP | Since 2026-12-06 useRTH 0 on SMART includes the night (see `night:useRTH0`) |
| `HistoricalDataRequest.whatToShow` | The data type; 15 values on the page (one row each below) | uses TRADES, OPTION_IMPLIED_VOLATILITY (MIDPOINT for forex only) | FEATURE-SPEC §3 (TRADES), IB-FEATURES M2 (IV, HV, FEE_RATE) | KEEP | Supported products differ per value; keepUpToDate only for TRADES, MIDPOINT, BID, ASK |
| `HistoricalDataRequest.formatDate` | Bar time format. Doc page: a bool, daily bars always yyyyMMdd. Protobuf: 1 = UTC "YYYYMMDD-hh:mm:ss", 2 = epoch. Time zone of string forms follows the Gateway's Historical Date Format setting | sends a fixed value: 2 (epoch for intraday, yyyyMMdd for daily; history.ts:389) | not used | PLUMBING | Keel should send 2 and never depend on the Gateway's time-zone setting |
| `HistoricalDataRequest.keepUpToDate` | true: after the history, the unfinished bar is re-sent about every 4-6 s (several updates with the same stamp) until it closes; endDateTime must be empty; TRADES, MIDPOINT, BID, ASK only | sends a fixed value: false; the forming bar is built from quotes and the chart reloads every 60 s | not used (IB-CAPABILITIES §2.3 NEW 2, not adopted) | HOLD | Whether a keepUpToDate stream holds a market data line, and how it counts against the history pacing, is not documented. Test on a live login before a chart relies on it |
| `HistoricalDataRequest.chartOptions` | "For internal use" | sends nothing | not used | SKIP | Reserved by IB |
| `HistoricalDataRequest.ChartOptionsEntry` | Key / value map type of chartOptions; no description | not implemented | not used | SKIP | Reserved by IB |

### whatToShow values for bars

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `what:TRADES` | First, high, low, last traded price and total traded volume; adjusted for splits, not dividends. Bonds, ETFs, FOPs, futures, indices, metals, options, SSFs, stocks, structured products, warrants | uses: default of every chart and alert series (historyParams.ts:181) | FEATURE-SPEC §3, §5 candles and volume | KEEP | Volume is filtered (block, combo-leg and derivative trades left out), so a chart's day volume is lower than the live day volume (market-data-limitations.md) |
| `what:MIDPOINT` | OHLC of the midpoint, no volume; all products listed | uses only for forex (CASH), not for US instruments | not used | ADD | For option charts: Tape observed that an option window without trades answers 162 "HMDS query returned no data"; midpoint bars give a continuous price line on the option chain's contract chart. Counts once in pacing |
| `what:BID` | OHLC of the bid, no volume | not implemented | not used | SKIP | MIDPOINT or BID_ASK answers the same questions in one request |
| `what:ASK` | OHLC of the ask, no volume | not implemented | not used | SKIP | As for BID |
| `what:BID_ASK` | Open = time-average bid, high = max ask, low = min bid, close = time-average ask; no volume | not implemented (pacing.ts weights it 2) | not used (IB-CAPABILITIES §2.3 NEW 11) | ADD | Low value: a spread history for an option leg in the strategy builder. Counts twice in the small-bar pacing |
| `what:ADJUSTED_LAST` | Trades adjusted for splits and dividends, OHLCV; ETFs, options, stocks | not implemented | not used (IB-CAPABILITIES §2.3 NEW 10) | ADD | "Adjust for dividends" toggle on D, W, M, Q, Y and the 5Y / Max ranges: long-term percent changes match total return. keepUpToDate not supported for it. The mirror does not say endDateTime must be empty (IB-CAPABILITIES line 160 marks that unverified) |
| `what:HISTORICAL_VOLATILITY` | OHLC of historical volatility, no volume; ETFs, indices, stocks | decodes, not shown: historyParams.ts:183 supports it as a daily series, but no screen asks for it; the Volatility tab computes HV from TRADES closes | IB-FEATURES M2 (IV against HV sparkline) | KEEP | Not for option contracts. Tape's choice (own HV from closes) is also valid; either way label the source |
| `what:OPTION_IMPLIED_VOLATILITY` | OHLC of the 30-day implied volatility of a stock, ETF or index | uses: options Volatility tab, 52-week IV history and IV rank (renderer features/options/data.ts:58) | FEATURE-SPEC §6 line 113 IV rank; IB-FEATURES M2 | KEEP | Daily bars only in Tape (1 Y / 2 Y); not for option contracts |
| `what:FEE_RATE` | OHLC of the stock borrow fee rate; stocks, ETFs | not implemented | IB-FEATURES M2 (borrow fee) and IB-CAPABILITIES §2.5 NEW 6 (fee history) | KEEP | Never requested by Tape; what a bar holds outside shortable names is untested |
| `what:SCHEDULE` | The trading schedule only, no OHLCV; 1 day bars only; answered by HistoricalSchedule. Not listed for options or FOPs | not implemented (message 106 known, no decoder) | FEATURE-SPEC §3 line 64 calendar (holidays greyed, half days); IB-CAPABILITIES §2.4 | HOLD | Nobody has seen an answer. Test: AAPL SCHEDULE over a holiday week and after 2026-12-06: does a session start at 21:00 the evening before, is the 20:00-21:00 Early hour absent, what is refDate. 10295 if the bar size is not 1 day |
| `what:AGGTRADES` | Aggregated trades OHLCV; cryptocurrency only | not implemented | not used | SKIP-scope | Crypto |
| `what:YIELD_ASK` | OHLC of the ask yield; page lists "Indices" but the note says corporate bonds only | not implemented | not used | SKIP-scope | Bonds. The page contradicts itself on the product |
| `what:YIELD_BID` | OHLC of the bid yield; corporate bonds | not implemented | not used | SKIP-scope | Bonds |
| `what:YIELD_BID_ASK` | Time-average bid and ask yield, max ask, min bid; corporate bonds | not implemented | not used | SKIP-scope | Bonds |
| `what:YIELD_LAST` | OHLC of the last yield; corporate bonds | not implemented | not used | SKIP-scope | Bonds |

### Bar sizes, durations, history limits and the night session

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `bars:sizes` | The 21 bar sizes listed under barSizeSetting; none above 1 month | uses 19 of them; quarters and years merged from monthly bars, 45 s from 15 s | FEATURE-SPEC §3 line 59 | KEEP | Tape observed: 2, 3, 4 and 8 hours bars lie on the UTC grid with a partial first bar at the session open; seconds, minutes and 1 hour on the New York grid (historyPages.ts:21-22) |
| `duration:units` | S, D, W, M, Y; per-size maximum table; for 1 secs only seconds up to 2000 S | uses; windows sized to a few thousand bars | FEATURE-SPEC §3 ranges | KEEP | The table allows 68 Y of 5 secs bars while the limits page says bars of 30 s or less older than six months are unavailable: the two official pages disagree. Tape observed 1 secs over 2000 S refused ("invalid step"), 5 secs x 1 D = 11,520 bars in 15 s |
| `limit:small-bars-6m` | Bars of 30 seconds or less older than six months are not available (market-data-limitations.md) | uses: pages of such bars stop six months back and the chart says so (HistoryPage.limited) | FEATURE-SPEC §3 line 64, 68 and §8 line 144: "any past trading day" replays with IB bars | FIX | Seconds-level replay works for the last six months only; older days replay from 1 min bars. Tape observed its paper account still served older small bars (ARCHITECTURE.md 615-617): the official limit is the safer design rule |
| `limit:expired-options` | No history for expired options; no EOD (daily) data for options at all | uses: option daily series built from 8 hours bars; nothing after expiry | FEATURE-SPEC §8 line 144: replay shows "everything that day's state" | FIX | A replayed day that held an option which has since expired has no bars for that option from IB (error 166 "HMDS Expired Contract Violation"). Keel must record held options' bars itself or show "no IB history after expiry" |
| `limit:options-EOD` | EOD data for options is unavailable | uses: 162 "No data of type EODChart" answered for 1 day, 1 week, 1 month on options (any whatToShow); 8 hours bars cover the contract's life | not used | PLUMBING | A chart of an option at D / W / M must be built from 8 hours bars and labelled derived |
| `limit:combos` | IB stores no history for combos; combo history is the sum of the legs | not implemented | not used | SKIP | Keel draws no combo chart; a strategy's history would be Keel's sum of legs and must say so |
| `limit:filtering` | Historical data is filtered (combo legs, blocks, derivative trades) and adjusted later; volume and VWAP differ from the live feed | uses: reloads a series when a stored final bar's close moves more than 1 percent (historyParams.ts:581) | not used | ADD | Chart volume readout and header day volume will disagree; a one-line tooltip "IB historical volume excludes some trade types" spares a support question |
| `limit:studies` | Studies and indicators (moving averages, Bollinger bands) are not available from the API | computes MA, EMA, MACD, KDJ, RSI, BOLL locally (shared/indicators.ts) | FEATURE-SPEC §3 line 60 MA, computed by Keel | KEEP | Label "computed by Keel" where it matters |
| `night:useRTH0` | The mirror does not say which hours useRTH 0 returns after the 23x5 change | uses: one SMART request; observed 2026-12-07/08: useRTH 0 returns a US stock's day from 21:00 the evening before to 20:00 ET (AAPL 1 hour bars 21:00-00:00 on 12/07, none at 20:00); exchange OVERNIGHT answers 200 | FEATURE-SPEC §8 line 143 still lists overnight 8:00 PM-3:50 AM with a 10-minute break and pre-market from 4:00 AM | FIX | Observed on a real Gateway, stronger than any page. The 20:00-21:00 Early hour is not in SMART bars (IB-SESSIONS line 37: a separate EARLY chart in TWS). Options and indexes keep 04:00-20:00 in Tape's model |

### Historical bars: the answers

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `HistoricalData` | reqId and a list of bars | uses (decoder.ts:284, protoDecoder.ts) | FEATURE-SPEC §3, §5 | KEEP | Before server version 196 the start and end came inside this message |
| `HistoricalDataBar` | One bar: date, open, high, low, close, volume, WAP, barCount | uses time, OHLC and volume (history.ts:393-401) | FEATURE-SPEC §3 line 61 bar readout | KEEP | |
| `HistoricalDataBar.date` | Start of the bar; format per formatDate | uses: epoch for intraday, yyyyMMdd for daily (historyParams.ts parseBarTime) | FEATURE-SPEC §3 readout, §5 crosshair sync | KEEP | Tape observed weekly and monthly bars stamped with the period's last trading day so far, partial at window edges (historyPages.ts:12-13) |
| `HistoricalDataBar.open` | Bar open (meaning depends on whatToShow) | uses | FEATURE-SPEC §3 | KEEP | |
| `HistoricalDataBar.high` | Bar high | uses | FEATURE-SPEC §3 | KEEP | |
| `HistoricalDataBar.low` | Bar low | uses | FEATURE-SPEC §3 | KEEP | |
| `HistoricalDataBar.close` | Bar close | uses | FEATURE-SPEC §3 | KEEP | Tape observed: IB fills every bucket of a session; a bucket without trades is a flat bar at the previous close with no volume (historyPages.ts:19-20) |
| `HistoricalDataBar.volume` | Traded volume, TRADES only (Decimal as string) | uses | FEATURE-SPEC §3 line 60 volume bars | KEEP | Filtered, see limit:filtering |
| `HistoricalDataBar.WAP` | Volume-weighted average price of the bar, TRADES only | decodes, not shown | not used (IB-CAPABILITIES §2.3 NEW 3 mentions WAP x volume) | ADD | Bar VWAP in the hover readout, and a session VWAP line built from bars where tick 48 is not streaming (replayed days) |
| `HistoricalDataBar.barCount` | Number of trades in the bar | decodes, not shown | not used | ADD | Trades per bar and average trade size in the readout; shows thin pre-market and night bars for what they are |
| `HistoricalDataUpdate` | With keepUpToDate: reqId and the current unfinished bar, repeated every 4-6 s | decodes, not shown (no request sets keepUpToDate) | not used | HOLD | See HistoricalDataRequest.keepUpToDate |
| `HistoricalDataEnd` | reqId, startDateStr, endDateStr: end marker of the bars; start is the computed request start and end the requested end, which may not match the first and last bar (changelog 2026-11-18) | uses as the end marker (decoder.ts:279-302 turns it into Tape's "finished" row) | not used | PLUMBING | Tape observed the marker dates are nominal: "1 M" of 1 hour bars said 08-25 but started 08-27 (historyPages.ts:9-10). Never show these dates as coverage |
| `CancelHistoricalData` | Cancels a bar request or a keepUpToDate stream | uses when a newer request supersedes (history.ts:390) | not used | PLUMBING | 366 if the id is unknown |

### Trading schedule (SCHEDULE answer)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `HistoricalSchedule` | Answer to whatToShow SCHEDULE: reqId, start, end, time zone and a list of sessions | not implemented (IN_MSG 106 listed in messageIds.ts:166, no decoder) | FEATURE-SPEC §3 line 64 calendar greys holidays, marks half days; IB-CAPABILITIES §2.4 | HOLD | Only description of past sessions the API offers (tradingHours covers today and the next day unless the Gateway exposes the whole schedule). Untested |
| `HistoricalSchedule.reqId` | Request id | not implemented | not used | PLUMBING | |
| `HistoricalSchedule.startDateTime` | Described with the text of a request field ("when the request should be submitted") | not implemented | FEATURE-SPEC §3 calendar | HOLD | Description is a copy of another field's; real meaning (start of the covered range) is not documented |
| `HistoricalSchedule.endDateTime` | Described as "the request's end date and time" | not implemented | FEATURE-SPEC §3 calendar | HOLD | As above |
| `HistoricalSchedule.timeZone` | Time zone of the schedule | not implemented | FEATURE-SPEC §3 line 69 sessions as data | HOLD | Expected US/Eastern for US stocks; untested |
| `HistoricalSchedule.historicalSessions` | Array of HistoricalSession (start, end, ref date) | not implemented | FEATURE-SPEC §3 line 64-65 calendar, timeline | HOLD | Must be tested after 2026-12-06: whether a US stock's session is 21:00 (T-1) to 20:00 and how holidays and half days appear |
| `HistoricalSession` | One session of the schedule | not implemented | FEATURE-SPEC §3 day replay timeline segments | HOLD | |
| `HistoricalSession.startDateTime` | Session start; described with request text ("when the request should be submitted"; "YYYYMMDD-HH:mm:ss" UTC or with zone) | not implemented | FEATURE-SPEC §3 timeline | HOLD | Copy-pasted description |
| `HistoricalSession.endDateTime` | Session end; described as "the request's end date and time" | not implemented | FEATURE-SPEC §3 timeline | HOLD | Copy-pasted description |
| `HistoricalSession.refDate` | "Reference date for the bar" | not implemented | FEATURE-SPEC §3 replay by trade date | HOLD | Probably the trade date a session belongs to; if a 21:00 Monday start carries Tuesday, it gives Keel the 20:00 roll from data (IB-SESSIONS line 129). Test |

### Earliest data point (head timestamp)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `HeadTimestampRequest` | Earliest available data point for a contract and whatToShow. Counts as an ongoing historical request: always cancel it; paced like 30-second bars regardless of bar size | uses: history.ts:465, cached a month per contract, whatToShow and useRTH; always cancelled | FEATURE-SPEC §3 range Max; IB-CAPABILITIES §2.3 | KEEP | Tape observed: no data answers 162 "No head time stamp" / "no historical market data" (history.ts:166-169), treated as none for a day |
| `HeadTimestampRequest.reqId` | Request id | uses | not used | PLUMBING | |
| `HeadTimestampRequest.contract` | Instrument | uses | FEATURE-SPEC §3 Max | KEEP | For a new option, gives "listed since" |
| `HeadTimestampRequest.useRTH` | 1 RTH only, 0 all hours | uses, matched to the series | FEATURE-SPEC §3 | KEEP | |
| `HeadTimestampRequest.whatToShow` | Data type to find the start of | uses, matched to the series | FEATURE-SPEC §3 | KEEP | |
| `HeadTimestampRequest.formatDate` | 1 = UTC "YYYYMMDD-hh:mm:ss", 2 = epoch | sends a fixed value: 2 | not used | PLUMBING | |
| `HeadTimestamp` | reqId and the earliest data date | uses (parsed to unix seconds) | FEATURE-SPEC §3 Max range end, "start of data" | KEEP | |
| `CancelHeadTimestamp` | Cancels the head timestamp request | uses (every request is cancelled however it ends) | not used | PLUMBING | The doc requires it: the request otherwise stays open and counts |

### Volume at price (histogram)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `HistogramDataRequest` | Price-level histogram for a contract: fields reqId, contract, useRTH, timePeriod. There is no end date field | not implemented | IB-FEATURES M7 line 27: "Volume at price (IB)", `KD.volumeProfile(sym, day)` | FIX | IB cannot give a past day's profile: the request has no end date, so the period ends now. Past days must be built by Keel from bars and labelled "computed by Keel" |
| `histogram:period` | timePeriod string "tied to the same bar size strings"; examples use "3 days", "1 week", "1 weeks" | not implemented | IB-FEATURES M7 | HOLD | Accepted spellings are not listed; the examples disagree with each other |
| `HistogramDataEntry` | price and size per level | not implemented | IB-FEATURES M7 | HOLD | Doc page: "number of trades at specified price level"; protobuf: size "represents volume". Which one is untested |
| `HistogramData` | The answer: reqId and the entries | not implemented | IB-FEATURES M7 | HOLD | |
| `HistogramData.reqId` | Request id | not implemented | not used | PLUMBING | |
| `HistogramData.histogramDataEntries` | List of HistogramDataEntry | not implemented | IB-FEATURES M7 largest level marked | HOLD | Size meaning, see HistogramDataEntry |
| `CancelHistogramData` | Cancels an unanswered histogram request | not implemented | not used | PLUMBING | |

### Historical ticks (time and sales, bid/ask, midpoint)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `HistoricalTicksRequest` | Up to 1000 ticks from a start or before an end: TRADES (with exchange and conditions), BID_ASK or MIDPOINT. Last 3 years only; one session per request; not for combos; more ticks may come to complete a second; needs Level 1 | not implemented (only listed in sendQueue.ts lanes) | not used (IB-CAPABILITIES §2.4 NEW 1, 2; §2.7 NEW 8) | ADD | Filled tab and replay: NBBO at each own fill (fill quality), and a tick zoom around a chosen minute. 10187 without market data permission |
| `HistoricalTicksRequest.reqId` | Request id | not implemented | not used | PLUMBING | |
| `HistoricalTicksRequest.contract` | Instrument | not implemented | not used | ADD | Part of reqHistoricalTicks. Options are not excluded by the current page |
| `HistoricalTicksRequest.startDateTime` | Start, in the login time zone or with a zone; exactly one of start or end | not implemented | not used | ADD | Part of reqHistoricalTicks |
| `HistoricalTicksRequest.endDateTime` | End; with an end, the ticks before it are returned | not implemented | not used | ADD | "End" requests read backwards from the end; the page does not state the order of the returned list |
| `HistoricalTicksRequest.numberOfTicks` | Number of distinct points, at most 1000 | not implemented | not used | ADD | Several requests needed for a busy minute |
| `HistoricalTicksRequest.whatToShow` | "Bid_Ask", "Midpoint" or "Trades" | not implemented | not used | ADD | Callback per type: historicalTicksBidAsk, historicalTicks, historicalTicksLast |
| `HistoricalTicksRequest.useRTH` | 1 RTH only, 0 all hours | not implemented | not used | ADD | Night fills need 0 |
| `HistoricalTicksRequest.ignoreSize` | Omit bid/ask updates that change only size; options and FOPs show size 1 except a removed quote (price and size 0) | not implemented | not used | ADD | Use true for fill-quality lookups |
| `HistoricalTicksRequest.miscOptions` | Reserved, null | not implemented | not used | PLUMBING | |
| `HistoricalTicksRequest.MiscOptionsEntry` | Map type of miscOptions | not implemented | not used | PLUMBING | |
| `HistoricalTicks` | MIDPOINT answer: list of HistoricalTick and isDone | not implemented | not used | SKIP | BID_ASK gives both sides and sizes for the same request cost |
| `HistoricalTicksBidAsk` | BID_ASK answer: list of HistoricalTickBidAsk and isDone | not implemented | not used | ADD | Fill quality |
| `HistoricalTicksLast` | TRADES answer: list of HistoricalTickLast and isDone | not implemented | not used | ADD | Replay tick zoom, prints around a fill |
| `CancelHistoricalTicks` | Cancel by reqId (protobuf page; the doc page shows no cancel) | not implemented (OUT_MSG 107 listed) | not used | PLUMBING | |
| `HistoricalTickBidAsk` | One bid/ask tick | not implemented | not used | ADD | |
| `HistoricalTickBidAsk.time` | UNIX time | not implemented | not used | ADD | |
| `HistoricalTickBidAsk.tickAttribBidAsk` | Attributes of the tick (contents not listed on this page) | not implemented | not used | HOLD | Fields of TickAttribBidAsk belong to another area; meaning here undocumented |
| `HistoricalTickBidAsk.priceBid` | Bid | not implemented | not used | ADD | |
| `HistoricalTickBidAsk.priceAsk` | Ask | not implemented | not used | ADD | |
| `HistoricalTickBidAsk.sizeBid` | Bid size (string decimal) | not implemented | not used | ADD | |
| `HistoricalTickBidAsk.sizeAsk` | Ask size (string decimal) | not implemented | not used | ADD | |
| `HistoricalTickLast` | One trade | not implemented | not used | ADD | |
| `HistoricalTickLast.time` | UNIX time | not implemented | not used | ADD | |
| `HistoricalTickLast.tickAttribLast` | Attributes (pastLimit, unreported). Zero price and size with pastLimit = halted; the next zero tick = unhalted | not implemented | not used | ADD | Halt and resume markers on a replayed day |
| `HistoricalTickLast.price` | Trade price | not implemented | not used | ADD | |
| `HistoricalTickLast.size` | Trade size (string decimal) | not implemented | not used | ADD | |
| `HistoricalTickLast.exchange` | Venue of the trade | not implemented | not used | ADD | Shows which venue printed night trades |
| `HistoricalTickLast.specialConditions` | Trade condition codes; decoding is on an external IB page | not implemented | not used | HOLD | The code table is not in the mirror |
| `HistoricalTick` | One midpoint tick | not implemented | not used | SKIP | See HistoricalTicks |
| `HistoricalTick.time` | Time | not implemented | not used | SKIP | |
| `HistoricalTick.price` | Midpoint | not implemented | not used | SKIP | |
| `HistoricalTick.size` | Size (described as "size of the trade") | not implemented | not used | SKIP | |
| `limit:ticks-3y` | Historical tick data only for the last 3 years; Time and Sales beyond 3 years unavailable | not implemented | not used | PLUMBING | Replay tick zoom disabled for older days |

### Pacing and history budget

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `pace:identical-15s` | Pacing violation: identical historical requests within 15 seconds (bars of 30 s or less) | uses for all bar sizes (pacing.ts:28-48) | IB-FEATURES §4 "waiting for IB (history pacing)" | KEEP | Tape observed a violation answers 162 with "pacing violation"; Tape backs off from 10 s, doubling (history.ts:54-56) |
| `pace:6-per-2s` | Six or more requests for the same contract, exchange and tick type within two seconds | uses (at most 5) | IB-FEATURES §4 | KEEP | BID_ASK counts twice |
| `pace:60-per-10min` | More than 60 requests in any ten minutes; "cannot be modified" | uses for every bar size; pages take at most 40, alerts 12 | IB-FEATURES §4; FEATURE-SPEC §1 line 17 | FIX | FEATURE-SPEC line 17 puts every mini-chart request under this rule; officially it covers bars of 30 s or less (and reqHeadTimestamp whatever its bar size). Keeping all requests under it, as Tape does, is a safe choice, not IB's rule |
| `pace:msgrate` | All requests: market data lines / 2 per second (50 by default); error 100; three violations disconnect when the reject setting is on, otherwise the Gateway queues | uses: 45 per second, burst 10, halved 10 s after an error 100 (sendQueue.ts) | IB-FEATURES §4 | KEEP | pacing-limitations.md |

### Market scanners

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `ScannerParametersRequest` | Asks for the XML of every instrument, location, scan code and filter TWS knows (not all usable from the API) | not implemented | not used (IB-CAPABILITIES §1.10 calls it the only authoritative list) | ADD | Lets Keel offer only scans that exist, build a scanner picker, and check for the earnings scan code at start-up instead of hard-coding names |
| `ScannerParameters` | One string: the XML. Paths: InstrumentList/Instrument/type, LocationTree/.../locationCode, ScanTypeList/ScanType/scanCode, FilterList/RangeFilter/AbstractField/code | not implemented | not used | ADD | Large document; cache per Gateway version |
| `ScannerSubscriptionRequest` | Starts a scan: reqId and a ScannerSubscription; results repeat until cancelled | uses: market/earningsScanner.ts only (earnings estimate) | IB-FEATURES M3 scanner lists; §3 scanner list as a Charts set | KEEP | 10 active API scans at once; scans themselves need no market data subscription, most filters do |
| `ScannerSubscription` | The scan definition: 23 fields | uses (all fields sent, unset ones empty) | IB-FEATURES M3 | KEEP | |
| `ScannerSubscription.numberOfRows` | Rows wanted; maximum and default 50 | sends a fixed value: 50 | IB-FEATURES M3 "top 50" | KEEP | |
| `ScannerSubscription.instrument` | Instrument type from the XML (for example STK) | sends a fixed value: STK | IB-FEATURES M3 US stocks | KEEP | ETF-only scans need the XML's instrument list |
| `ScannerSubscription.locationCode` | Region or exchange set from the XML | sends a fixed value: STK.US.MAJOR | IB-FEATURES M3 | KEEP | |
| `ScannerSubscription.scanCode` | The sort / scan type from the XML | uses SCAN_nextEarningsDateTime_ASC | IB-FEATURES M3 top gainers, most active, hot by volume | KEEP | The mirror lists no scan codes at all; read them from ScannerParameters |
| `ScannerSubscription.abovePrice` | Described as "the maximum MARK price" | uses as the lower price bound of a band (earningsScanner.ts:99) and it works | not used | ADD | Price floor for scanner lists (hide sub-dollar names). The protobuf text swaps above and below; Tape's working use (above = minimum) is the stronger evidence |
| `ScannerSubscription.belowPrice` | Described as "the minimum MARK price" | uses as the upper bound (earningsScanner.ts:100) | not used | ADD | Price ceiling; see abovePrice |
| `ScannerSubscription.aboveVolume` | Minimum trade volume of the day | sends empty | not used | ADD | Liquidity floor for gainers lists, a setting on the scanner list |
| `ScannerSubscription.marketCapAbove` | Minimum market cap | sends empty | not used | ADD | Filter only, never displayed (IB-FEATURES line 11 forbids showing market cap, not filtering by it). Unit not documented (Tape's types.ts says millions, from IB's client) |
| `ScannerSubscription.marketCapBelow` | Maximum market cap | sends empty | not used | ADD | As above |
| `ScannerSubscription.moodyRatingAbove` | Minimum Moody's rating | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.moodyRatingBelow` | Maximum Moody's rating | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.spRatingAbove` | Lowest acceptable S&P rating | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.spRatingBelow` | Highest acceptable S&P rating | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.maturityDateAbove` | Minimum maturity YYYYMMDD | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.maturityDateBelow` | Maximum maturity YYYYMMDD | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.couponRateAbove` | Minimum coupon | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.couponRateBelow` | Maximum coupon | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.excludeConvertible` | Whether convertible bonds are excluded | sends empty | not used | SKIP-scope | Bonds |
| `ScannerSubscription.averageOptionVolumeAbove` | Minimum average option volume of the underlying | sends empty | not used | ADD | Options trader's filter: only underlyings with liquid options in a scanner list or the options radar |
| `ScannerSubscription.scannerSettingPairs` | Only TagValue("annualVolatility", true) or empty | sends empty | not used | SKIP | Single undocumented switch; nothing for the design |
| `ScannerSubscription.stockTypeFilter` | Common, CORP, ADR, ETF, ETN, REIT, CEF, ETMF, EFN | sends a fixed value: ALL (not in the documented list, accepted) | not used | ADD | "Stocks only" or "ETFs only" switch on a scanner list |
| `ScannerSubscription.scannerSubscriptionFilterOptions` | Generic filters as TagValues (for example usdMarketCapAbove); codes from the XML FilterList; over-filtering returns nothing | uses: nextEarningsDateTimeAbove / Below (epoch seconds) | IB-FEATURES §3 earnings "(est.)" | KEEP | Tape observed some tags are refused server-side with 162 (IB-CAPABILITIES line 178) |
| `ScannerSubscription.scannerSubscriptionOptions` | Internal use; send an empty list | sends empty | not used | PLUMBING | |
| `ScannerSubscription.ScannerSubscriptionFilterOptionsEntry` | key / value of a filter | uses | IB-FEATURES §3 | KEEP | |
| `ScannerSubscription.ScannerSubscriptionOptionsEntry` | key / value, internal | sends empty | not used | PLUMBING | |
| `ScannerData` | reqId and the result rows; repeated while the scan is open | uses (protoDecoder.ts:838-859), rows then a synthetic end | IB-FEATURES M3 | KEEP | Rows carry no prices: each visible row needs a quote line |
| `ScannerDataElement` | One row: rank, contract, market name, distance, benchmark, projection, combo key | uses rank and contract | IB-FEATURES M3 rows show the rank | KEEP | |
| `ScannerDataElement.rank` | Position in the sort | uses | IB-FEATURES M3 | KEEP | |
| `ScannerDataElement.contract` | The instrument | uses (conId, symbol) | IB-FEATURES M3 | KEEP | |
| `ScannerDataElement.marketName` | "Instrument's local name" | decodes, not shown | not used | PLUMBING | |
| `ScannerDataElement.distance` | Internal use | decodes, not shown | not used | SKIP | Internal |
| `ScannerDataElement.benchmark` | Always empty | decodes, not shown | not used | SKIP | Empty |
| `ScannerDataElement.projection` | Internal use | decodes, not shown | not used | SKIP | Internal |
| `ScannerDataElement.comboKey` | Combo legs when the scan returns EFPs | decodes, not shown | not used | SKIP-scope | EFP / combos scans |
| `CancelScannerSubscription` | Ends a scan | uses after every scan (earningsScanner.ts) | not used | PLUMBING | Tape observed the cancel is acknowledged with a 162 "API scanner subscription cancelled" (ARCHITECTURE.md 514-515) |
| `limit:scanner-50x10` | 50 results per scan code; 10 API scans active at a time | uses at most 3 scans at once | IB-FEATURES M3, §4 "10 scanners of 50 rows" | KEEP | |
| `scan:SCAN_nextEarningsDateTime_ASC` | Not in the mirror | uses: bisection over date windows, 9 to 24 scans per stock | IB-FEATURES §3 line 34 "Earnings ... (est.)" | HOLD | Undocumented; worked on the paper account in October 2026. Check for the code in the ScannerParameters XML and hide the chip when it is missing |

### News

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `NewsProvidersRequest` | Asks for the API news providers of the login (no fields) | uses once per session (market/news.ts) | IB-FEATURES M4 (empty / help state) | KEEP | Tape observed the answer carries no request id, so one request at a time (ARCHITECTURE.md 1123) |
| `NewsProviders` | List of NewsProvider | uses | IB-FEATURES M4 | KEEP | Providers must also be enabled in Gateway: Global Configuration, API, News Configuration (providers.md, changelog 2026-11-30) |
| `NewsProvider` | One provider | uses | IB-FEATURES M4 source label | KEEP | |
| `NewsProvider.providerCode` | Code, for example BRFG | uses | IB-FEATURES M4 | KEEP | |
| `NewsProvider.providerName` | Display name | uses ("Source: Briefing.com Analyst Actions") | IB-FEATURES M4 | KEEP | |
| `news:BRFG` | Briefing.com General Market Columns; enabled by default for the API | uses as a default code (FREE_NEWS_PROVIDERS) | IB-FEATURES M4 | KEEP | Tape observed the paper login lists no API news |
| `news:BRFUPDN` | Briefing.com Analyst Actions; enabled by default | uses as a default code | IB-FEATURES M4; IB-CAPABILITIES §2.10 NEW 6 | KEEP | |
| `news:DJNL` | Dow Jones Newsletters; enabled by default; more Dow Jones services may need subscriptions | uses as a default code | IB-FEATURES M4 | KEEP | |
| `news:BZ` | Benzinga Pro; API-specific paid subscription in Account Management | uses if the login lists it | not used | HOLD | Depends on the owner's subscriptions |
| `news:FLY` | The Fly; API-specific paid subscription | uses if the login lists it | not used | HOLD | The intro says "four additional" services and lists two |
| `generic:292` | reqMktData with generic tick "292:<provider>" (and "mdoff" to stop quotes) streams headlines as TickNews; "invalid tick type" without the API news subscription | not implemented; observed 292 among the legal ids in a 321 text (ARCHITECTURE.md 741) | IB-FEATURES M4 | HOLD | Never run anywhere. Whether an "mdoff,292" line holds a market data line is not documented |
| `news:broadtape` | All headlines of a provider: contract symbol "BRF:BRF_ALL", secType NEWS, exchange BRF, with "mdoff,292" | not implemented | not used | HOLD | The only example is Briefing Trader, offered case by case by Briefing.com. Could feed a market-wide headline list; test with BRFG or DJNL |
| `TickNews` | A live headline: reqId, timestamp, provider, article id, headline, extra data | not implemented (IN_MSG 84 listed only) | IB-FEATURES M4; IB-CAPABILITIES §2.10 NEW 6 | KEEP | Tape polls reqHistoricalNews every 5 minutes instead |
| `TickNews.reqId` | Request id of the market data line | not implemented | not used | PLUMBING | |
| `TickNews.timestamp` | Epoch time of publication (doc page); protobuf "epoch timestamp of the request" | not implemented | IB-FEATURES M4 time column | KEEP | Unit (seconds or ms) not stated |
| `TickNews.providerCode` | Provider | not implemented | IB-FEATURES M4 | KEEP | |
| `TickNews.articleId` | Id for reqNewsArticle | not implemented | IB-FEATURES M4 reader | KEEP | |
| `TickNews.headline` | Headline text | not implemented | IB-FEATURES M4 | KEEP | Tape observed headlines may start with a "{A:800015:L:en:K:n/a:C:0.97}" metadata prefix (news.ts:54) |
| `TickNews.extraData` | "Any additional data available about the article" | not implemented | not used | HOLD | Content undocumented |
| `HistoricalNewsRequest` | Up to 300 headlines for one conId from the given providers; no cancel message | uses: news alerts poll (conId, codes, '', '', 10) every 5 minutes (market/news.ts) | IB-FEATURES M4 headlines, replay pins; IB-CAPABILITIES §2.4 NEW 3 | KEEP | Needs the provider subscription; paper had none |
| `HistoricalNewsRequest.reqId` | Request id | uses | not used | PLUMBING | |
| `HistoricalNewsRequest.conId` | Contract id of the instrument | uses | IB-FEATURES M4 focused symbol | KEEP | |
| `HistoricalNewsRequest.providerCodes` | Provider codes joined with "+" | uses | IB-FEATURES M4 | KEEP | |
| `HistoricalNewsRequest.startDateTime` | "yyyy-MM-dd HH:mm:ss", exclusive start "in reverse chronological order"; set start or end; if both, end is ignored | sends empty | IB-CAPABILITIES §2.4 NEW 3 | KEEP | Changelog 2026-11-18 reworded it; the time zone is not stated. Protobuf gives other formats ("YYYYMMDD-HH:mm:ss"): pages disagree |
| `HistoricalNewsRequest.endDateTime` | Inclusive end "in chronological order"; ignored when a start is set | sends empty | IB-FEATURES M4 replay pins (headlines of that day) | KEEP | Paging back by moving the end is inferred, untested |
| `HistoricalNewsRequest.totalResults` | Maximum headlines, 1 to 300 | sends a fixed value: 10 | IB-FEATURES M4 | KEEP | Protobuf text ("total number matching") contradicts the doc page; the page's meaning is the one IB's client uses |
| `HistoricalNewsRequest.historicalNewsOptions` | Reserved, null | sends empty | not used | PLUMBING | |
| `HistoricalNewsRequest.HistoricalNewsOptionsEntry` | Map type of the options | sends empty | not used | PLUMBING | |
| `HistoricalNews` | One headline per message, newest first | uses | IB-FEATURES M4 | KEEP | |
| `HistoricalNews.reqId` | Request id | uses | not used | PLUMBING | |
| `HistoricalNews.time` | Doc page: epoch int of publication. Protobuf: string "HH:MM:ss" | uses as a string such as "2026-10-14 13:30:00.0" (news.ts:64), compared only with other headline times | IB-FEATURES M4 time column; replay pins at their time | HOLD | Three formats across the pages and Tape's client; no frame was recorded from a Gateway. The time zone is undocumented, so a pin's position on the replay timeline needs a live test |
| `HistoricalNews.providerCode` | Provider | uses | IB-FEATURES M4 | KEEP | |
| `HistoricalNews.articleId` | Id for reqNewsArticle; Tape uses it to tell new headlines | uses | IB-FEATURES M4 reader | KEEP | |
| `HistoricalNews.headline` | Headline text | uses (prefix stripped) | IB-FEATURES M4 | KEEP | |
| `HistoricalNewsEnd` | reqId and hasMore | uses | IB-FEATURES M4 | PLUMBING | hasMore can drive a "Load older" control |
| `NewsArticleRequest` | Body of one article by provider and article id | not implemented | IB-FEATURES M4 reader | KEEP | |
| `NewsArticleRequest.NewsArticleOptionsEntry` | Reserved map, null | not implemented | not used | PLUMBING | |
| `NewsArticle` | articleType 0 = plain text or HTML, 1 = binary (PDF) Base64; articleText | not implemented | IB-FEATURES M4 reader | KEEP | The reader needs an HTML view and a PDF state |

### IB bulletins

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `NewsBulletinsRequest` | Subscribes to IB bulletins; allMessages = true replays today's bulletins first | not implemented (message ids only) | IB-FEATURES M4 "IBKR" filter in the bell; IB-CAPABILITIES §2.10 NEW 4 | KEEP | No subscription needed per the page |
| `NewsBulletin` | newsMsgId, newsMsgType (1 bulletin, 2 exchange no longer available, 3 exchange available again), text, originating exchange | not implemented (messageSchema.ts names it for the API log) | IB-FEATURES M4; IB-CAPABILITIES §2.5 NEW 4 (exchange unavailable warning) | KEEP | Type 2 should stay pinned until a type 3 for the same exchange |
| `CancelNewsBulletins` | Ends the bulletin subscription | not implemented | not used | PLUMBING | |

### Wall Street Horizon corporate events

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `WshMetaDataRequest` | Event types and filter values; must be sent once per session before any event request | uses once per connection (market/corporateEvents.ts:169) | IB-FEATURES §3 earnings chip | PLUMBING | Needs the "Wall Street Horizon Corporate Event Data" research subscription. One request at a time (10278 duplicate) |
| `WshMetaData` | JSON; meta_data.event_types lists name and tag (example "Board of Directors Meeting", wshe_bod) | uses only as a go-ahead; contents not read | not used | PLUMBING | Read the earnings tag from here rather than guessing wshe_ed |
| `CancelWshMetaData` | Cancels a pending metadata request | uses | not used | PLUMBING | |
| `WshEventDataRequest` | Corporate events: earnings, dividends, option expirations, splits, spinoffs, conferences | uses: one per conId, today to +90 days, one at a time (corporateEvents.ts:197) | IB-FEATURES §3 line 34 earnings chips (confirmed when WSH present) | KEEP | Never answered with real data: paper refuses with 10276. Concurrent requests refused ("Duplicate WSH event request", 10281) |
| `WshEventDataRequest.reqId` | Request id | uses | not used | PLUMBING | |
| `WshEventDataRequest.conId` | One instrument | uses | IB-FEATURES §3 | KEEP | Tape refuses to combine conId and filter (protoEncoder.ts:429); the mirror does not say |
| `WshEventDataRequest.filter` | JSON filter; the ref says at least country and watchlist tags, event tags set to "true" | sends empty | not used | HOLD | Would give event types beyond earnings (splits, conferences, shareholder meetings) on the replay timeline; JSON documented only by example, subscription needed |
| `WshEventDataRequest.fillWatchlist` | "Automatically fill in watchlist values" | sends empty | not used | HOLD | Which watchlist (TWS's?) is not documented |
| `WshEventDataRequest.fillPortfolio` | "Automatically fill in portfolio values" | sends empty | not used | HOLD | Would replace one request per holding with one; untested |
| `WshEventDataRequest.fillCompetitors` | Adds competitors of existing positions | sends empty | not used | SKIP | Events of other companies add noise to a single-account trading view |
| `WshEventDataRequest.startDate` | Protobuf: "YYYYMMDD-HH:mm:ss" or with zone; ref: "YYYYMMDD" | uses: today as yyyyMMdd | IB-FEATURES §3 | KEEP | Pages disagree on the format; Tape's yyyyMMdd follows IB's client |
| `WshEventDataRequest.endDate` | "YYYYMMDD" | uses: today + 90 days | IB-FEATURES §3 | KEEP | |
| `WshEventDataRequest.totalLimit` | Maximum events returned; the ref's sentence breaks off at "A maximum of" | sends empty | not used | PLUMBING | Maximum undocumented |
| `WshEventData` | Message: reqId and the events as a JSON string. Structure (ref page, same name): the request parameters, rows WshEventData.* below | uses: parseWshEarnings reads the JSON defensively; the structure is Tape's WshEventData type (types.ts:451) | IB-FEATURES §3 | KEEP | Event JSON documented only by example |
| `CancelWshEventData` | Cancels a pending event request | uses | not used | PLUMBING | |
| `WshEventData.ConId` | Ref structure, same as conId above | uses | IB-FEATURES §3 | KEEP | |
| `WshEventData.Filter` | Ref structure: JSON filter | sends empty | not used | HOLD | As filter above |
| `WshEventData.FillWatchlist` | Ref structure; description is the single word "Defines" | sends empty | not used | HOLD | Undocumented |
| `WshEventData.FillPortfolio` | Ref structure; no description | sends empty | not used | HOLD | Undocumented |
| `WshEventData.FillCompetitors` | Ref structure; no description | sends empty | not used | SKIP | As fillCompetitors |
| `WshEventData.StartDate` | "YYYYMMDD" | uses | IB-FEATURES §3 | KEEP | |
| `WshEventData.EndDate` | "YYYYMMDD" | uses | IB-FEATURES §3 | KEEP | |
| `WshEventData.TotalLimit` | "A maximum of" (truncated) | sends empty | not used | PLUMBING | |

### Error and notice codes of this area

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `err:162` | Historical market data service error; the text names the cause | uses: "returned no data" = empty answer, "pacing violation" = back off, EODChart, scanner cancel acknowledgement, "no head time stamp" | IB-FEATURES §4 "waiting for IB (history pacing)" | PLUMBING | Tape also saw 162 "Trading TWS session is connected from a different IP address" (tws/__fixtures__/gateway-193.json:116) |
| `err:165` | Historical market data service query message (notice) | uses: "50 out of 435 items retrieved" before a scan's rows tells a cut answer | not used | PLUMBING | Not an error |
| `err:166` | HMDS expired contract violation | not handled specially | FEATURE-SPEC §8 line 144 replay | PLUMBING | Show "IB keeps no history for expired options" |
| `err:366` | No historical data query found for the ticker id | not handled specially | not used | PLUMBING | |
| `err:386` | Duplicate ticker id for a historical query | prevented: ids never reused | not used | PLUMBING | |
| `err:2174` | Date-time without time zone; use UTC or the instrument zone | observed when a zone was missing; Tape always sends UTC | not used | PLUMBING | |
| `err:2188` | Historical data within 15 minutes of now needs a valid market data subscription | not handled | not used | HOLD | Suggests older bars may come without a live subscription, against the legacy wording IB-CAPABILITIES line 404 repeats. Test on a symbol without a subscription |
| `err:2105` | A historical data farm is disconnected (2106 connected, 2107 inactive but available on demand, 2120 connecting) | shown in the API log and the market data check | IB-CAPABILITIES §1.1 data farm states | PLUMBING | 2107 is normal on Gateway |
| `err:10187` | Failed to request historical ticks: no market data permissions | not implemented | not used | PLUMBING | |
| `err:10276` | News feed is not allowed (WSH) | uses: WSH refused, remembered for the connection and day, earnings go to the scanner | IB-FEATURES §3 "(est.)" fallback | KEEP | Observed on the paper account (ARCHITECTURE.md 973) |
| `err:10277` | News feed permissions required (WSH) | uses like 10276 | IB-FEATURES §3 | KEEP | |
| `err:10278` | Duplicate WSH metadata request | prevented (one at a time) | not used | PLUMBING | |
| `err:10281` | Duplicate WSH event data request | prevented (one at a time) | not used | PLUMBING | |
| `err:10282` | WSH metadata not requested first | prevented | not used | PLUMBING | |
| `err:10295` | Only daily resolution supported for Schedule requests | not implemented | not used | PLUMBING | The same number is also listed for a capital-loss order rule in the table |
| `err:10309` | Invalid WSH event data request | not handled | not used | PLUMBING | |

## What this area adds to the design

1. `HistoricalTicksRequest` with BID_ASK and TRADES (answers `HistoricalTicksBidAsk`, `HistoricalTicksLast`). Where: Portfolio › Filled (a "fill quality" column: the NBBO at the fill's time and the price improvement or slippage) and the day-replay timeline (a tick zoom around a chosen minute, with venue, size and halt / resume markers from `tickAttribLast`). The user sees whether a fill was good without leaving Keel and what actually printed in a fast minute. Needs: Level 1 for the symbol (10187 otherwise); 1000 ticks and one session per request; last 3 years only. Cost: one request per fill, counted in history pacing.
2. `ScannerParametersRequest` / `ScannerParameters`. Where: the scanner list picker beside the watchlist tabs (IB-FEATURES M3) and Settings. The user picks from the scans and filters IB really offers; Keel stops hard-coding scan names, and can hide the "(est.)" earnings chip when SCAN_nextEarningsDateTime_ASC is missing. Needs: nothing; the XML is large, cache it.
3. `what:ADJUSTED_LAST`. Where: a "Adjust for dividends" toggle on daily and longer charts and on the 5Y / Max ranges. The user sees total-return percent changes on dividend payers instead of price-only ones. Needs: Level 1 like any bars; not with keepUpToDate.
4. Scanner filters `ScannerSubscription.abovePrice`, `belowPrice`, `aboveVolume`, `averageOptionVolumeAbove`, `stockTypeFilter`, `marketCapAbove`, `marketCapBelow`. Where: a filter row on each scanner list (price floor, minimum volume, "has liquid options", stocks / ETFs, cap band used as a filter only). The user is spared sub-dollar and illiquid names in Top gainers. Needs: filters generally need market data subscriptions; over-filtering returns nothing (show an empty state that says so).
5. `what:MIDPOINT` for options. Where: the chart opened from an option chain row or an option position. The user gets a continuous price line for a thinly traded contract instead of gaps and "no data" (Tape observed 162 "HMDS query returned no data" for windows without trades). Needs: OPRA; counts once in pacing.
6. `HistoricalDataBar.WAP` and `HistoricalDataBar.barCount`. Where: the chart's hover readout (FEATURE-SPEC §3 line 61) and a VWAP line on replayed days. The user sees each bar's VWAP and number of trades, which shows thin night and pre-market bars for what they are. Needs: whatToShow TRADES only; no extra request.
7. `limit:filtering` label. Where: the volume readout tooltip. The user is told that IB's historical volume excludes some trade types, so a chart's day volume is below the header's live volume. Needs nothing.
8. `what:BID_ASK`. Where: the strategy builder, as a spread history of a leg. Low value; counts twice in pacing.

## What must be corrected

1. IB-FEATURES.md line 27 (M7). Wrong: "Volume at price on the chart ... `reqHistogramData` ... `KD.volumeProfile(sym, day)` ... Overlay name 'Volume at price (IB)'", implying IB gives a profile for a chosen day. Right: `HistogramDataRequest` has only reqId, contract, useRTH and timePeriod: no end date, so IB's histogram always covers a period ending now ("3 days", "1 week"). A past or replayed day's profile must be computed by Keel from that day's bars and labelled "computed by Keel from IB bars"; even the current-period overlay should not promise share volume, because the doc page calls the value a number of trades and the protobuf page calls it volume. Evidence: `tws-api/protobuf/histogram-data-request.md`, `tws-api/doc/md/histogram-data.md`, `tws-api/protobuf/histogram-data-entry.md`.
2. FEATURE-SPEC.md line 143 (§8 shared rule). Wrong: "overnight 8:00 PM to 3:50 AM ET, a 10-minute break, pre-market 4:00 to 9:30 AM". Right: since 2026-12-06 a US stock on SMART trades and reports bars from 21:00 the evening before to 20:00 ET (pre-market now starts at 21:00, no separate overnight session, no 03:50-04:00 break); 20:00-21:00 is IBKR's Early hour on exchange EARLY and is not in SMART bars. Evidence: Tape docs/ARCHITECTURE.md lines 621-627 (observed on a real Gateway: AAPL 1 hour bars 21:00-00:00 on 12/07, none at 20:00; exchange OVERNIGHT answers 200), commit 4cc2b26 of 2026-12-08 (removed the separate OVERNIGHT fetch), IB-SESSIONS.md lines 8-10.
3. IB-CAPABILITIES.md line 169. Wrong: "Coverage after the 23x5 change is untested (unverified)". Right: tested by Tape on 2026-12-07/08: `useRTH=0` on SMART returns 21:00 (T-1) to 20:00 ET for a US stock in one request; the OVERNIGHT venue is refused with 200. Still untested: the Early hour on exchange EARLY, options, and whether the night data is free. Evidence: Tape docs/ARCHITECTURE.md 621-627; src/main/market/historyParams.ts lines 474-497 (NIGHT_OPEN = 21:00, lastSettledMs).
4. IB-CAPABILITIES.md line 467. Wrong: "`useRTH=0` never included the night session on SMART (Tape)". Right: that was true before 2026-12-06; since then SMART with useRTH 0 includes the night from 21:00. Evidence: as item 3.
5. IB-CAPABILITIES.md line 428 and IB-SESSIONS.md line 64 and line 190 (open question 13). Wrong by omission: they list "whether bars ... flow through SMART reqHistoricalData(useRTH=0)" for 21:00-04:00 as unknown. Right: answered for bars by Tape's observation (21:00-20:00 yes; the 20:00 hour absent); what remains open is the Early hour on exchange EARLY, reqMktData, and the data fee. Evidence: Tape docs/ARCHITECTURE.md 621-627.
6. FEATURE-SPEC.md line 64, line 68 and line 144 (day replay "any past trading day", "the candles come from IB's historical data"). Wrong: replay of any past day from IB bars at any interval, showing that day's full state. Right: bars of 30 seconds or less are not available beyond six months, so seconds replay is limited to the last six months (older days at 1 minute or coarser, said in the UI); expired options have no history at all (error 166), and options have no daily bars, so a replayed day that held an option since expired cannot show that option's price from IB unless Keel recorded it. Evidence: `tws-api/doc/md/market-data-limitations.md` (Unavailable Historical Data); Tape src/main/market/historyParams.ts 156-163 (EODChart), docs/ARCHITECTURE.md 615-617 (Tape stops paging small bars at six months; its paper account did serve older ones).
7. FEATURE-SPEC.md line 17 (market strip mini chart). Wrong: each mini chart "competes with the charts for IB's allowance of 60 requests per 10 minutes" as if every history request were under the 60-per-10-minutes rule. Right: the official three pacing rules are stated for bars of 30 seconds or less (and for reqHeadTimestamp); a 5-minute day series is not under that documented rule. The decision to keep mini charts off by default can stay, with the reason "one history request per tile at start-up; Keel paces all history requests conservatively". Evidence: `tws-api/doc/md/market-data-limitations.md` ("Pacing Violations for Small Bars (30 secs or less)"), `tws-api/doc/md/earliest-data-point.md`; Tape src/main/ib/tws/pacing.ts lines 28-48 applies the rule to all sizes by choice.

## Observed by Tape on a real Gateway

1. 1 secs bars: a duration over 2000 S is refused with "invalid step"; 5 secs over 1 D returned 11,520 bars in 15 s (Tape src/main/market/historyParams.ts:87, docs/ARCHITECTURE.md 603-604).
2. Options have no daily, weekly or monthly bars: 162 "No data of type EODChart is available" for any duration and whatToShow; 8 hours bars work over the contract's life (historyParams.ts:156-163).
3. An option window without trades answers 162 "HMDS query returned no data" although older bars exist; only the head timestamp says where a series begins (historyPages.ts:14-16).
4. 'N D' returns the last N trading sessions, the running session counting as one, whatever the end marker's dates say; 'W' and 'M' windows of intraday bars are cut to whole sessions (historyPages.ts:5-10).
5. 'N S' counts session time: 1800 S of 1 secs bars ending Friday 20:30 returned 19:30-20:00 (historyPages.ts:17-18).
6. IB fills every bucket of a session with a flat no-volume bar when nothing traded, and nothing outside the session (historyPages.ts:19-20).
7. 2, 3, 4 and 8 hours bars lie on the UTC grid with a partial first bar at the session open (historyPages.ts:21-22).
8. endDateTime without a time zone is refused (2174); an end inside a bar returns that bar cut at the end (historyPages.ts:23-25).
9. Weekly and monthly bars are stamped with the period's last trading day so far and are partial at a window's edges (historyPages.ts:12-13).
10. The paper account served bars of 30 s or less older than six months, against the documented limit (docs/ARCHITECTURE.md 615-617).
11. Since 2026-12-06, SMART with useRTH 0 returns a US stock's day from 21:00 the evening before to 20:00; no 20:00 bar; exchange OVERNIGHT answers 200 "No security definition" (docs/ARCHITECTURE.md 621-627).
12. A pacing violation arrives as 162 with "pacing violation" in the text (history.ts:164); Tape pauses every history request with a backoff from 10 s.
13. The historical news and WSH paths were never answered with real data: the paper login has no API news, and WSH answers 10276 "News feed is not allowed" (docs/ARCHITECTURE.md 506-507, 973-974).
14. The news providers answer has no request id, so only one providers request can be outstanding (docs/ARCHITECTURE.md 1123).
15. Headlines may begin with a metadata prefix such as "{A:800015:L:en:K:n/a:C:0.97}" (Tape src/main/market/news.ts:54).
16. Generic tick 292 is among the ids the paper Gateway named as legal in a 321 text; Tape never requests it (docs/ARCHITECTURE.md 736-742).
17. A scan answers at most 50 rows; a 165 notice "50 out of 435 items retrieved" before the rows says the answer was cut (docs/ARCHITECTURE.md 986-988; earningsScanner.ts:111).
18. Cancelling a scan is acknowledged with 162 "API scanner subscription cancelled", which is not an error (docs/ARCHITECTURE.md 514-515).
19. SCAN_nextEarningsDateTime_ASC with nextEarningsDateTimeAbove / Below (epoch seconds, inclusive, both always sent) works without WSH; without both bounds, stocks that report no earnings are listed too (docs/ARCHITECTURE.md 979-983; earningsScanner.ts:89-90).
20. A 162 other than pacing or a limit, or a 321, means the scanner itself is refused for the connection (docs/ARCHITECTURE.md 1018-1019).
21. A scan costs about 0.55 s; 40 holdings took about 400 scans and 75 s at three at a time (docs/ARCHITECTURE.md 1011-1013).
22. abovePrice works as the lower price bound and belowPrice as the upper (earningsScanner.ts:99-100), and stockTypeFilter "ALL" is accepted although it is not in the documented list (earningsScanner.ts:101).
23. A historical-data 162 can also carry "Trading TWS session is connected from a different IP address" (tws/__fixtures__/gateway-193.json:116).

## Conflicts and open questions

Official text against observed behaviour (the observation, made on a real Gateway on the stated date, is the stronger evidence):
- Small bars older than six months: unavailable per market-data-limitations.md; served by Tape's paper account (ARCHITECTURE.md 615-617). Design to the official limit.
- ScannerSubscription.abovePrice / belowPrice: the protobuf page calls abovePrice the maximum and belowPrice the minimum MARK price; Tape uses abovePrice as the minimum and it works.
- stockTypeFilter: the protobuf page lists Common, CORP, ADR, ETF, ETN, REIT, CEF, ETMF, EFN; Tape sends "ALL" and it is accepted.

Official pages against each other:
- HistoricalDataRequest.duration: the protobuf page describes it with the GTD order text; the historical-bars page describes the real meaning.
- Max duration table allows 68 Y of 5-second bars; the limitations page says bars of 30 s or less are not available beyond six months.
- HistoricalSchedule and HistoricalSession startDateTime / endDateTime carry request-field descriptions; their real meaning is undocumented.
- HistoricalNews.time: epoch int on the doc page, a string "HH:MM:ss" in protobuf, and a "yyyy-MM-dd HH:mm:ss.0" string in IB's own client as Tape implements it.
- HistoricalNewsRequest.totalResults: "maximum headlines to fetch (1-300)" on the doc page, "total number of news articles matching" in protobuf. Start and end formats differ between the two pages.
- HistogramDataEntry.size: "number of trades" (doc page) against "volume" (protobuf).
- WshEventDataRequest.startDate: "YYYYMMDD-HH:mm:ss" or zoned (protobuf) against "YYYYMMDD" (ref). The ref's descriptions of FillWatchlist and TotalLimit are cut off mid-sentence.
- News introduction says "four additional" API news services and names two (BZ, FLY); live-headlines.md says API-specific subscriptions are needed while the introduction says three services are enabled by default.
- YIELD_* whatToShow values list "Indices" as the supported product while their notes say corporate bonds only.
- Error 10295 is listed twice in the error table with two different meanings.
- formatDate is a bool on the historical-bars page and 1 / 2 on the protobuf and head-timestamp pages.
- Error 2188 implies only data within the last 15 minutes needs a subscription, while the legacy wording IB-CAPABILITIES repeats (lines 158, 404, 467) says no bars without a live Level 1 subscription.

Untested by anyone:
- What whatToShow SCHEDULE returns for a US stock after 2026-12-06 (21:00 starts, the Early hour, holidays, half days, refDate as trade date).
- Whether keepUpToDate holds a market data line and how it counts in pacing.
- Whether a histogram's size is shares or trades, and which period spellings are accepted.
- Historical ticks at all (fill-quality lookups, options, the order of an end-time answer).
- Live headlines through "mdoff,292:<code>" and the broad-tape NEWS contract for BRFG or DJNL; whether such a line counts against the 100 lines.
- Any news or WSH answer with real data on the owner's live login, the time zone of headline times, and the WSH event JSON.
- WSH fillPortfolio / fillWatchlist, totalLimit's maximum, and whether conId and filter may be combined (Tape forbids it; the mirror is silent).
- FEE_RATE and ADJUSTED_LAST bars in practice.
- Whether SCAN_nextEarningsDateTime_ASC appears in the ScannerParameters XML, and which scan codes exist (the mirror lists none).
- Cross-area note: IB-FEATURES.md line 47 and IB-CAPABILITIES.md lines 250 and 383 say executions are available for today only; that belongs to the order-flow area, which should check it against ExecutionFilter.lastNDays.
