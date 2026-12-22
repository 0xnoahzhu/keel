# Keel data kit v1.1 (`kit/keel-data.js`, global `KD`)

Every Keel board shows the same account, prices, positions, orders, history and hours. That shared state is mock data plus pure logic, and it lives in one file. Paste the file at the top of a board's `<script type="text/x-dc" data-dc-script>`, before the class, and use `KD`.
- **One statement.** The file is `const KD = (() => {...})();`, between `/* KEEL-DATA-KIT:BEGIN v1 */` and `/* KEEL-DATA-KIT:END */`. The marker stays `v1`; `KD.VERSION` is `1.1`.
- **Runs anywhere.** It loads in a browser and in Node, with no DOM and no imports.
- **Deterministic.** No `Math.random`, no `Date.now`, no argument-less `new Date`.
- **Pure.** No function changes the constants. Every constant is deep-frozen.
- **Memoized.** Results are cached, so it is safe to call from `renderVals()` on every tick.
- **Data only.** No colours, layout or HTML: the boards own the look.
- **Tests.** `node kit/t_data.js` prints `all passed (N checks)`. It also checks that the regular-hours prices of the 15 core symbols match v1.0 to the cent (`_work/v10-fingerprint.json`).

**Time.**
- A day is a calendar-day offset from Fri Dec 4 2026, where 0 is today and −1 is Thu Dec 3.
- A minute is the minute of the day in ET, from 0 to 1439.
- Now is day 0, minute 832: 1:52 PM, Regular hours.
- A trade date starts at 8:00 PM the evening before (Sunday 6:00 PM for a Monday). `tradeDate()` maps any instant to its trade date.
- Everything that counts per day counts per trade date: intraday bars (`tradeDay`), the day's volume in `quote`, day P&L and realized P&L, `FILLS`, `events`, `dayInfo`. A `day` field is always the calendar day of the moment; `tradeDay` is the trade date it belongs to.

**IB sources.** Each figure stands for an IB API call, so boards can add honest source hints:
- `quote`: reqMktData (ticks 165, 456, 236, 104 and 106 for the `SY` extras)
- `bars`: reqHistoricalData
- `depth`: reqMktDepth
- `prints`: reqTickByTickData
- `SCANNERS`: reqScannerSubscription
- `NEWS`, `article`: reqHistoricalNews / reqNewsArticle
- `SY`: reqContractDetails (includes `tradingHours`)
- `ACCOUNT`: reqAccountSummary
- P&L: reqPnL / reqPnLSingle
- `POSITIONS`: reqPositions
- `ORDERS`: reqOpenOrders
- `FILLS`: reqExecutions (`CANCELLED`: reqCompletedOrders)
- `whatIf`: placeOrder with whatIf
- `expiries`: reqSecDefOptParams
- `chain` greeks: tickOptionComputation
- `volumeProfile`: reqHistogramData
- `search`: reqMatchingSymbols

## Canonical numbers (tests pin them)
- **Account `U•••4821`, PAPER.**
  - Net liquidation 248,840.30 · day P&L +5,640.20 · unrealized +27,074.20 · realized +412.60
  - Excess liquidity 122,059 · buying power 382,250 · initial margin 153,278 · maintenance margin 126,782
  - Cash −237,295.70 · stocks 487,926.20 · options −1,790.00 · leverage 1.97× · accrued dividends 42.18
  - SMA 96,410 · cushion 0.49 · 3 day trades left
- **Account freshness and outlook.**
  - Account values as of 1:50 PM (`asOfMinute` 830; IB refreshes them every 3 minutes, P&L is live).
  - `lookAhead` at 4:00 PM: initial margin 168,410, maintenance 131,940, excess 116,900.30, available 80,430.50.
  - `postExpiration` Dec 18: margin 117,180, excess 131,660.30.
- **Strip.** SPX 6,151.40 +1.12% · NDX 21,604.55 +1.46% · RUT 2,410.33 +0.88% · VIX 15.82 +3.10% (VIX up is bad). There are no futures and no 10-year yield.
- **Core symbols (last, change %).** NVDA 184.35 +3.34 · AAPL 221.26 −2.14 · MSFT 451.55 +0.81 · AMZN 217.61 +2.07 · META 602.78 −0.84 · TSLA 346.77 −0.35 · AMD 141.12 +3.16 · SPY 613.30 +1.12 · QQQ 535.33 +1.46 · AVGO 171.40 +1.92 · TSM 196.80 +2.41 · IWM 236.20 +0.88 · GOOGL 192.44 +1.12 · NFLX 928.10 −0.42 · INTC 24.18 +1.60.
- **Positions.** NVDA 600 @176.20 · AAPL 300 @214.50 · MSFT 120 @430.10 · META 40 @588.00 · SPY 200 @571.30 · QQQ 100 @498.00 · AMD 400 @129.40 · TSLA Dec 18 340 Put short 2 (mark 8.95, average 9.80).
- **Working orders.**

  | Order | Hours | Status |
  |---|---|---|
  | NVDA SELL STP 172.00 ×600 GTC | Regular | PreSubmitted ("Held at IB") |
  | AMD BUY LMT 134.00 ×200 GTC | Extended | Submitted |
  | AAPL SELL LMT 238.00 ×100 GTC | Regular | Submitted |
  | META BUY LMT 596.00 ×20 DAY | Regular | Submitted |

## Exports
**Constants** (all frozen)
- `VERSION`: `1.1`.
- `NOW`: `{day, minute, label, year, month, date, time, session}`.
- `ACCOUNT`: the canonical figures, plus `asOf`, `asOfMinute`, `lookAhead {at, atMinute, initMargin, maintMargin, excessLiquidity, availableFunds}` and `postExpiration {label, margin, excess}`.
- `ACCOUNT_HELP`: `{figure: sentence}` for the 18 account figures. IB's own term is in brackets, for hover text.
- `SY[sym]`: one entry per instrument; the list of instruments is `UNIVERSE`.
  - Fields: `sym, name, last, chg, prevClose, beta, iv, strikeStep, type ('STK'|'ETF'|'IND'), conId, exchange, primaryExchange, currency, industry, category, subcategory, minTick, tradingHours, avgVolume, dividend|null, shortableShares, shortable, feeRate, optionImpliedVol, historicalVol, week52High, week52Low, core, tradable, dataType ('live'|'delayed'), earnings|null, proxy`.
  - `earnings` is `{date, short, dte, when: 'after close'|'before open', est: true}`, for stocks only.
- `UNIVERSE`: all 44 symbols of `SY`: the 15 core symbols, 25 more stocks and ETFs, then SPX, NDX, RUT and VIX.
- `STRIP`: `[{sym, name, last, chg, prevClose, dp, unit, inverse, proxy, proxyName}]` for SPX, NDX, RUT, VIX. The proxies are SPY, QQQ, IWM and null.
- `LISTS`: `[{id, name, auto, syms}]`: All, Held, Mine, Macro, Semis, Index ETFs, With alerts.
- `POSITIONS`: `[{id, sym, kind, qty, avg, dayPnl, unrealized, mult}]`.
- `ORDERS`: `[{id, ibId, sym, side, type, px, qty, filled, tif, hours, status, day, minute, placed}]`.
- `ORDER_STATES`: `{IBstatus: {label, note}}`. The labels are Sending, Held at IB, Working, Cancelling, Cancelled, Filled and Rejected.
- `FILLS`: `{tradeDay: [{id, day, minute, side, qty, sym, und, px, venue, session, tradeDay, commission, realized, source}]}`. Fills are grouped by trade date.
- `CANCELLED`: `{day: [{id, day, minute, sym, side, type, px, qty, tif, reason, source}]}`. Today only, with IBKR's own words as the reason: the API gives no earlier days (2026-12-22).
- `SOURCES`: `{ib, keel, statement}`, each `{label, note}`.
- `ALERTS`: `[{id, sym, op, px, mode: 'keel', on, day}]`.
- `ALERT_NOTE`: the sentence explaining that alerts are Keel's.
- `NOTIFS`, `NOTIF_KINDS`: notifications and their kinds.
- `NEWS`: `[{id, day, minute, provider, syms, headline}]`, 16 items.
- `BULLETINS`: 2 IB system bulletins.
- `SCANNERS`: a getter returning `{code: [{rank, sym, name, last, chg, volume, extra, value}]}`. Rows agree with `SY` and `quote`.
  - `HOT_BY_VOLUME` ranks the volume so far against a usual day's volume by now: `value` = `volume ÷ (avgVolume × 0.6777)`, where 0.6777 is the share of a usual day's volume done by 1:52 PM (night and pre-market included). `extra` is that figure, "1.9× usual volume".
- `SCANNER_NAMES`: the scanner codes and their names.
- `BUDGET`: `{lines: 100, depth: 3, ticks: 3, scanners: 10, scannerRows: 50, historyPer10Min: 60, accountRefreshMin: 3}`. These are IB's pacing limits.
- `HOURS`, `TRADING_HOURS`: see the next section.
- `ORDER_TYPES`: `[{id, label, word, needsPx, needsStop, note}]`, one each for LMT, MKT, STP, STP LMT, TRAIL, MOC and LOC.
- `TIFS`: `[{id, label, note}]`, one each for DAY, GTC, IOC, FOK, GTD and OPG.
- `ALGOS`: IB Adaptive, with its priorities.
- `CONDITIONS`: the IB order condition kinds.
- `EXPIRIES`: `[{id, label, long, dte, kind}]`.

**Functions.** A `tick` argument is a frame counter: 0 is the canonical moment, and a higher tick moves the live figures deterministically.
- `fmt`
  - `.n(v, dp)` uses a real minus sign. Also `.sg` (signed), `.pct`, `.usd`, `.k` (compact), `.vol`.
  - `.hm(minute)` → '1:52 PM'; `.dayLabel(d)` → 'Fri, Dec 4'; `.dayShort(d)` → 'Dec 4'; `.dp(sym)` → decimals.
- `px(sym, day, minute)` → the mid price at that moment, or null. `px(s, 0, 832)` is `SY[s].last` and `px(s, -1, 960)` is `prevClose`, for every symbol.
- `quote(sym, tick)` → `{sym, last, bid, ask, bidSize, askSize, open, high, low, prevClose, chg, chgPct, volume, vwap, lastSize, halted, dir, dataType}`.
  - `volume` is the trade date's volume so far: Thursday's Early hour and overnight session from 8:00 PM, the pre-market and the regular session. It equals the sum of `bars(sym, '1m')`. `dayStats().volume` and the daily bars count the regular session only.
- `bars(sym, iv, {day, until, count, ext})` → `[{t, day, minute, o, h, l, c, v, session, tradeDay, label}]`. Intervals: 1m 5m 15m 30m 1h 4h 1D 1W 1M. `session` is early, overnight, pre, regular or after.
  - `day` names a **trade date**. With `ext` (the default) its series runs from 8:00 PM the evening before (Sunday 6:00 PM for a Monday) to 8:00 PM: `bars('NVDA', '5m')` starts Thu 8:00 PM (`{day: -1, minute: 1200, session: 'early', tradeDay: 0}`), `{day: -1}` runs Wed 8:00 PM to Thu 8:00 PM. With `ext: false` it is the regular session of that day, as in v1.0. A holiday or a weekend day has no bars.
  - Each bar's `day` and `minute` are its calendar moment (the night is split at midnight); `tradeDay` is its trade date. Daily bars carry `tradeDay` = `day`.
  - `until` is a minute of the trade date's own calendar day (default: now today, 8:00 PM before). A negative `until` ends in the evening before (`until: -180` is 9:00 PM); values past 1200 add nothing.
  - Day separators go where `tradeDay` changes: `keel-chart.js` `frame()` does this when the bars carry `tradeDay` (the separator at 8:00 PM is labelled with the trade date it starts).
- `ma(bars, n)` → numbers, with null for the first n − 1 bars.
- `hiLo(bars, from, to)` → `{hi, hiIdx, lo, loIdx}`.
- `spark(sym, n = 40, day)` → n prices.
- `dayStats(sym, day)` → `{open, high, low, close, volume, vwap, prevClose, chgPct}`, or null on a non-trading day.
- `volumeProfile(sym, day, bins = 24)` → `[{price, size}]`.
- `volHistory(sym, n = 60)` → `[{day, iv, hv}]`.
- `depth(sym, tick, levels = 10)` → `{bids: [{px, size, mm}], asks, subscribed, note}`. The best rows equal the quote: a full book's rows at the best price add up to `bidSize` / `askSize`; a top-of-book-only book has one row per side with exactly the quote's size.
- `prints(sym, tick, n = 30)` → `[{minute, sec, px, size, venue, side, session}]`, newest first.
- `strip(tick, minute, day)` → `[{sym, base, name, last, chg, chgPct, dp, unit, inverse, session, closed, proxyFor, dir}]`.
  - A `closed` cell (VIX outside regular hours) does not tick: it holds its last regular value (Friday after the close: 15.82, +3.10%) and `dir` 0.
  - SPX, NDX and RUT move with SPY, QQQ and IWM (the ETF price times the ratio of their previous closes; today the ratio drifts to the canonical lasts), so the handover at 4:00 PM never reverses the direction. At the canonical moment each index and its ETF show the same percent (SPX and SPY +1.12%, NDX and QQQ +1.46%, RUT and IWM +0.88%; corrected 2026-12-21, SPY showed +2.52% before).
- `sessionAt(minute, day)` → the session key. Without a day, an ordinary weekday is assumed.
- `sessionInfo(minute, day)` → `{key, label, closesAt, closesAtMinute, next, nextLabel, text}`. `text` is the toolbar status, for example 'Regular, closes 4:00 PM'.
- `tradeDate(day, minute)` → the day offset of the trade date.
- `hoursCheck(order)`, `hoursStatus(hours, tif, day, minute)`, `coverage(hours, day, nowDay, nowMinute)`: see the next section.
- `optionHours(sym)` returns the hours of an option contract, `{ext, close, until, regular, extended}`, and `optionStatus(sym, hours, day, minute)` the status sentence of an option order. `hoursCheck` uses them for `kind: 'OPT'`: with an extended session Regular hours and Extended hours can be chosen, else the control is one read-only line (HOURS-SPEC section 2).
- `dayInfo(d)` describes one trade date: `{offset, label, short, trading, half, holiday, closeMinute, pnl, fills, events, source, startsLabel, sessions: [{key, label, startDay, start, endDay, end, text, hoursLong}]}`.
- `calendar(year, month)` → weeks of `{date, offset, trading, half, holiday, pnl, inMonth}`.
- `events(d)` → `[{day, minute, kind, sym, text, ref}]` for trade date d, in order. The evening before the trade date is included.
- `accountAt(day, minute)` → `{day, minute, netLiq, dayPnl, realized, trading}`. Day P&L and realized P&L belong to the trade date: at Thursday 8:00 PM both move on to Friday (realized goes from 904 to 0).
- `positionsAt(day, minute)` → the positions as they stood then, each with `last, marketValue, unrealizedPct`.
- `search(q, limit = 8)` → `[{sym, name, type, exchange}]`. Results are stocks, ETFs and indices only.
- `news(sym, limit = 5)` → the symbol's headlines newest first, then market-wide ones. Each row adds `{providerName, time, mentions}`.
- `article(id)` → `{id, headline, provider, providerName, time, day, minute, syms, paragraphs}`, or null. Each headline agrees with the numbers of its own article (h1, h5, h10, h11 and h13 were reworded in this round).
- `expiries(sym)` → `[{id, label, long, dte, kind, expectedMove, expectedMovePct, spansEarnings}]`.
- `chain(sym, expiryId, tick)` → `{sym, expiryId, expiry, dte, spot, iv, ivRank, expectedMove, step, rows: [{strike, call, put, itmCall, itmPut}], atmIdx}`, or null for an index.
- `payoff(legs, lo, hi, n = 80)` → `[{px, atExpiry, today}]`.
- `strategyStats(legs, sym)` → `{net, netLabel, maxProfit, maxLoss, unlimitedProfit, unlimitedLoss, breakevens, pop, buyingPower, delta, theta, vega, warnings}`.
- `templates(sym, expiryId)` → `[{id, name, legs}]`: six ready strategies.
- `parseOrder(text)` → null, or the order as typed:
  - `{side, sym, qty, qtyMode, type, px, stop, close, tif, gtd, gtdDay, trail, algo, priority, conditions, hours, notional, pctNetLiq, defaults, warnings: [{level, text}], summary, ok}`.
  - Nothing typed disappears silently. A warning (`warn`) names: an unused price ("Ignored the price 184.00: a market order takes no limit price."), a third number, a second condition ("One condition only: …"), two different times in force or trading hours (the last one is used), a fractional quantity ("Whole shares only: 10, not 10.5."), a GTD date that is not a trading day, MOC or LOC with GTC or outside regular hours, unknown words.
  - A block refuses: a negative quantity, a typed option ("Options are not typed here: pick the contract in the option chain."), less than one share, a GTD date that has passed ("gtd dec 3"), an attached stop (`buy 100 nvda 184 stop 179`) with Early or Early + Day.
  - `gtd dec 3` stays in the past (blocked); a month before December rolls to 2027 and its label carries the year ("Fri, Jan 15 2027"). `early + day` with spaces is Early + Day.
  - For an index or an unknown symbol the typed quantity and price stay: "Buy 1 SPX", "Buy 100 NVDAA limit 184.00", with the block.
- `ticket(draft, tick)` → the derived numbers for an order ticket:
  - `{shares, price, notional, pctNetLiq, positionAfter, buyingPowerAfter, stop, riskUsd, rewardUsd, rMultiple, distanceToStopPct, estCommission, valid, problems, warnings, hours, hoursProblems}`.
  - The draft takes `hours` (not `session`). An unknown `hours` value, or a `session` key without `hours`, is a problem ("Unknown trading hours “ext”. Use regular, extended, early or earlyDay; …"), so the ticket is invalid instead of silently Regular hours.
  - For an index the numbers are neutral: `buyingPowerAfter` is the account's buying power and `estCommission` 0, beside the block.
- `whatIf(order)` → IB's preview:
  - `{initMargin…, maintMargin…, equityWithLoan…, commissionMin, commissionMax, warningText, hoursProblems, refusal}`.
  - `refusal` is `{code: 10378, text, choices: ['early', 'extended']}` for Early + Day, otherwise null.
  - An index or an unknown symbol is refused: `refusal` is `{code: null, text: 'An index cannot be traded. Trade its ETF or its options.' (or 'Unknown symbol X.'), choices: []}`, and `warningText` carries the same sentence.
- `reviewWarnings(order)` → `[{id, text, mustTick}]`. An item with id `index` or `unknown` (mustTick false) is a block: the review sheet shows it and Confirm stays off.
- `describeOrder(o)` → `{title, detail, distancePct, distanceText, state, stateNote, hours, hoursMark, hoursText, sentence}`.
  - It keeps everything `parseOrder` understood: "Sell 600 NVDA, trailing stop 2 %, good till cancelled, …", "good till Fri, Dec 11", ", IB Adaptive (Normal)", ", only if SPY is below 600.00". `detail` carries the GTD date, Adaptive and the condition too.
  - An order without `status` that has a condition is `PreSubmitted`: state "Held at IB", stateNote "Held at IB until SPY is below 600.00".
- `positionRows(tick)` → the positions, plus `name, label, last, chgPct, marketValue, unrealizedPct, beta, betaWeightedDelta, orders, pctNetLiq`.
- `totals(rows)` → `{count, marketValue, stockValue, optionValue, dayPnl, unrealized, pctNetLiq, betaWeightedDelta}`.
- `account(tick)` → the `ACCOUNT` figures with live P&L. Only `dayPnl` and `unrealized` move with the tick (reqPnL); every account value (net liquidation, excess liquidity, buying power, equity with loan, available funds, stock and option value, leverage, cushion) stays at its 1:50 PM figure (`asOf`), as IB sends account values every 3 minutes. Show `asOf` beside them.
- `stress(movePct)` → `{movePct, rows, total, netLiqAfter, excessLiquidityAfter, buyingPowerAfter, curve}`.

## Sessions and the order's trading hours
This section follows `docs/HOURS-SPEC.md`, which is binding.

**Session keys**

| Key | Label | Hours (ET) |
|---|---|---|
| `early` | Early | 8:00 to 9:00 PM. Sunday from 6:00 PM; none on Friday evening. |
| `overnight` | Overnight | 9:00 PM to 4:00 AM. There is no 3:50 AM break any more. |
| `pre` | Pre-market | 4:00 to 9:30 AM |
| `regular` | Regular | 9:30 AM to 4:00 PM (1:00 PM on a half day) |
| `after` | After-hours | 4:00 PM to 8:00 PM (5:00 PM on a half day) |
| `closed` | Closed | Weekends and holidays |

- **Trade date.**
  - From 8:00 PM, an instant belongs to the next trading day: `tradeDate(-1, 1214)` is 0, because Thursday 8:14 PM belongs to Friday.
  - Fills, `events`, `dayInfo` and day P&L are grouped by trade date.
- **`HOURS`** is `{tz, rollMinute: 1200, order: [5 keys], early {key, label, start, end, sundayStart: 1080}, overnight, pre, regular, after, closed {key, label}, text, sentences}`.
- **`TRADING_HOURS`** lists the four choices of the field "Trading hours", in this order:
  - **Regular hours**, **Extended hours**, **Early** and **Early + Day**.
  - Each is `{key, label, hint, covers, api, minGateway, note, canDefault, mark, words, until}`.
  - Only the first two can be a default.
  - Early + Day needs IB Gateway 10.53. Its `note` says IB refused it on Dec 8, and `whatIf` answers the refusal with error 10378.
- **`hoursCheck(order)`** returns `{ok, hours, problems: [{field, text}], warnings, locked, inert: {hours: {regular, extended, early, earlyDay}, type: {LMT…}, tif: {DAY…}, bracket}}`.
  - `order` is `{sym, kind, type, tif, hours, bracket, iceberg, condition, goodAfter, working, gateway}`.
  - A stop-and-target bracket cannot use IOC, FOK or OPG: with `bracket: true` and OPG, `ok` is false and `inert.tif.OPG` carries "A stop and target cannot use IOC, FOK or OPG."
  - An unknown `hours` (for example 'ext' or 'EARLY') or a `session` key without `hours` is a `problems` entry; the order is evaluated as Regular hours.
  - Every inert value is null, or the sentence that explains why, taken verbatim from the spec. Show the choice dimmed, with that sentence.
  - `locked` holds the read-only line for an option ("Options trade in regular hours only.") or for a working order.
- **`hoursStatus(hours, tif, day, minute)`** returns the status sentence under the control. At Friday 1:52 PM:
  - Regular hours, DAY: "Working now. Ends at 4:00 PM ET."
  - Early: "No Early session tonight (Friday). The next one is Sunday 6:00 PM to 9:00 PM ET."
- **`coverage(hours, day, nowDay, nowMinute)`** returns the frozen segments of one trade date: `[{key, label, from, to, start, end, startLabel, endLabel, hoursLong, covered}]`.
  - It also carries `.day`, `.hours`, `.label`, `.totalHours` (24, or 26 for a Monday), `.nowAt` (0..1, or null) and `.ticks: [{at, label}]`.
  - On a half day the last segment is `closed`, and it is never covered.

**Worked example: the coverage bar and the inert choices**
```js
const order = { sym: 'NVDA', side: 'BUY', type: 'STP', qty: 100, entry: 190, tif: 'GTC', hours: 'extended' };
const chk = KD.hoursCheck(order);
const choices = KD.TRADING_HOURS.map((h) => ({ key: h.key, label: h.label, hint: h.hint,
  inert: chk.inert.hours[h.key],           // 'The Early sessions take limit orders only.' for both Early choices
  bar: KD.coverage(h.key).map((g) => ({ left: g.from * 100 + '%', width: (g.to - g.from) * 100 + '%', filled: g.covered, title: g.label + ' ' + g.startLabel + '–' + g.endLabel })) }));
const big = KD.coverage(order.hours);       // the selected choice, drawn larger
const now = big.nowAt;                     // 0.744444: the now mark sits at 74.4 % of the bar
const ticks = big.ticks.map((t) => t.label);       // ['8 PM', '9 PM', '4 AM', '9:30', '4 PM', '8 PM']
const status = KD.hoursStatus(order.hours, order.tif); // 'Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET.'
```

## What is live, what is today-only, what Keel keeps
- **Fills.** Each fill carries `source`:
  - `'ib'` for today, because IB Gateway returns today only.
  - `'keel'` for yesterday, which Keel recorded while it was running.
  - `'statement'` for older fills, from an imported IB statement (Flex Query).
  - `dayInfo(d).source` follows the same rule. `CANCELLED` is `'ib'` today and `'keel'` before. Show `SOURCES[src].label` as a quiet hint.
- **Fills outside regular hours.** f11 is After-hours on Thursday. f12 is Early on Wednesday 8:14 PM, so it belongs to Thursday's trade date. Show the session in the venue column.
- **Alerts are Keel's.** IB price alerts cannot be created or read through the API, so every alert has `mode: 'keel'`. Show `ALERT_NOTE` where alerts are made.
- **Account freshness.** Account values come every 3 minutes (`asOf` '1:50 PM') and `account(tick)` keeps them there; only day P&L and unrealized P&L are live. `lookAhead` and `postExpiration` are IB's outlook values. Use `ACCOUNT_HELP` for the hover sentences.
- **Delayed data.** `SY.F` and `SY.PFE` have `dataType: 'delayed'`, because the account has no NYSE subscription. Show "Delayed 15 min". The prices are the same mock path.
- **Depth.** `depth().subscribed` is true for NASDAQ- and ARCA-listed symbols, which get a full book.
  - NYSE-listed symbols (TSM, F, PFE, XOM, …) get the best bid and ask only, plus `note`.
  - Indices have an empty book and the note "An index has no order book."
- **Indices.** SPX, NDX, RUT and VIX are read-only everywhere: `parseOrder` and `ticket` block them, `whatIf` refuses them and `reviewWarnings` carries the block. The kit has no index options (`expiries('SPX')` is `[]`, `chain('SPX', …)` null). The block sentence "Trade its ETF or its options." is the spec's verbatim text: link to the ETF (`SY.SPX.proxy`) and to the ETF's chain, never to an index chain.
- **Earnings.** `SY[sym].earnings` dates are estimates (`est: true`). Label them "(est.)": confirmed dates need a Wall Street Horizon subscription. `expiries()` marks `spansEarnings`.
- **Budgets.** `BUDGET` holds IB's pacing limits: market data lines, depth, tick-by-tick, scanners and historical requests.

## Examples
**1. A watchlist row for any symbol**
```js
const row = (sym, tick) => { const q = KD.quote(sym, tick), y = KD.SY[sym];
  return { sym, name: y.name, last: KD.fmt.n(q.last, KD.fmt.dp(sym)), chg: KD.fmt.pct(q.chgPct), up: q.chgPct >= 0,
    spark: KD.spark(sym, 40), delayed: q.dataType === 'delayed' ? 'Delayed 15 min' : '', earnings: y.earnings ? y.earnings.short + ' (est.)' : '' }; };
const rows = ['NVDA', 'SMCI', 'F', 'SPX'].map((s) => row(s, 0));
```
**2. A chart with bars and session bands for a scanner symbol**
```js
const sym = KD.SCANNERS.TOP_PERC_GAIN[0].sym;            // 'SOXL'
const bars = KD.bars(sym, '5m', { day: -1 });              // Thursday's trade date: Wed 8:00 PM (Early) to Thu 8:00 PM
// the day separator goes where b.tradeDay changes (8:00 PM), labelled with the trade date it starts
const bands = []; bars.forEach((b, i) => { if (b.session === 'regular') return; const last = bands[bands.length - 1];
  if (last && last.session === b.session && last.to === i - 1) last.to = i; else bands.push({ session: b.session, label: KD.HOURS[b.session].label, from: i, to: i }); });
const ma20 = KD.ma(bars, 20), range = KD.hiLo(bars);
```
**3. The ticket with whatIf and hours**
```js
const draft = { sym: 'NVDA', side: 'BUY', type: 'LMT', qtyMode: 'risk', risk: 500, entry: 184, stop: 179, tif: 'DAY', hours: 'earlyDay', bracket: false };
const t = KD.ticket(draft), w = KD.whatIf({ ...draft, qty: t.shares, px: draft.entry });
const hours = KD.TRADING_HOURS.map((h) => ({ ...h, inert: KD.hoursCheck(draft).inert.hours[h.key] }));
const status = KD.hoursStatus(draft.hours, draft.tif);  // "Today's Early session has passed. Works now until 8:00 PM ET."
const refused = w.refusal && w.refusal.text;            // 'IB did not accept Early + Day for this order (10378). Choose Early or Extended hours.'
const canSend = t.valid && !refused;
```
**4. The option chain with spansEarnings**
```js
const ex = KD.expiries('AVGO');                          // earnings Dec 10 after close (est.)
const tabs = ex.map((e) => ({ id: e.id, label: e.label, dte: e.dte, flag: e.spansEarnings ? 'Earnings ' + KD.SY.AVGO.earnings.short + ' (est.)' : '' }));
const c = KD.chain('AVGO', ex[1].id);                    // the first expiry after earnings
const atm = c.rows[c.atmIdx];
const line = `${c.expiry} · IV ${(c.iv * 100).toFixed(1)}% · expected move ±${c.expectedMove} · ATM ${atm.strike}`;
```
**5. A typed order with a condition**
```js
const o = KD.parseOrder('buy 100 nvda 184 gtc if spy < 600');
// o.summary: 'Buy 100 NVDA limit 184.00 · GTC · only if SPY is below 600.00 (held at IB)'
// o.conditions: [{kind: 'price', sym: 'SPY', op: 'below', px: 600}]
const blocks = o.warnings.filter((w) => w.level === 'block');   // the review button stays off while there are any
const review = o.ok ? KD.describeOrder({ ...o, px: o.px }).sentence : null;
```
**6. The market strip outside regular hours**
```js
const cells = KD.strip(0, 1000);                        // Friday 4:40 PM: After-hours
const view = cells.map((c) => ({ sym: c.sym, note: c.proxyFor ? 'for ' + c.proxyFor : c.closed ? 'Closed' : '',
  value: KD.fmt.n(c.last, c.dp), chg: KD.fmt.pct(c.chgPct), bad: c.inverse ? c.chgPct > 0 : c.chgPct < 0 }));
// SPY (for SPX), QQQ (for NDX), IWM (for RUT), VIX 15.82 +3.10% Closed (it does not tick)
const label = KD.sessionInfo(1000).text;                 // 'After-hours, until 8:00 PM'
```

### The order window's type menu (added 2026-12-21, r13/ORDER-WINDOW-TYPES.md)

Additions only. `KD.ORDER_TYPES` (seven entries) and `KD.hoursCheck` are unchanged; the other boards keep reading them.

- `KD.ORDER_GROUPS`: `[{id, label}]`, six groups in menu order: Basic, Stops, Trailing, If Touched, Open and Close, Pegged.
- `KD.ORDER_MENU`: 18 frozen entries in menu order. Each `{id, group, label, word, phrase, chip, api: {type, tif}, note (a string, or {BUY, SELL}), optNote, paperNote, fields: [{id, key, label, api}], stk, opt: true | 'no' | 'later', optWhy, rthOnly, extNote, tifs: {stk, opt}, bracket: true | sentence, cond: {send, sendOpt, cancel, cancelOpt}, algo, iceberg, adjust, auction: 'open' | 'close' | null, noPrice, evidence: 'documented' | 'paper', ref}`. `id` is the API type, or `MKT+OPG` / `LMT+OPG` for Market and Limit on Open; `api.type` is what an order stores. A field's `key` is the draft key: `lmt` → `entry`; `stp` → `entry` (Stop) or `trigger` (Stop Limit); `trg` → `trigger`; `trail` → `trail`; `start` → `initStop`; `lmtOffset`, `offset` (with `offsetMode` 'amt' | 'pct'), `cap`.
- `KD.ORDER_FIELDS`: the eight fields' labels and IB names.
- `KD.entryOf(type, tif)` → the menu id (MKT or LMT with tif OPG → `MKT+OPG` / `LMT+OPG`), or null.
- `KD.orderCheck(order)` → `{ok, problems: [{field, text}], warnings: [{id, text, mustTick}], inert: {type: {<menu id>: text | null}, hours, tif, bracket, algo, cond, cancelIf, iceberg, adjust}, entry, hours, locked}`. It starts from `hoursCheck` and adds rules R1 to R8 and the mirror of sections 1.5 and 2.4, word for word. Extra order keys it reads: `algo, cancelIf, adjust, offered` (IB's orderTypes for the contract), `kind: 'OPT'`.
- `KD.orderLevels(draft, tick)` → `{entry, ref, limit, stop, trigger, start, trail, mid, peg, base, cap, fieldProblems: [{field, text}]}`: the prices of any menu type. `start` follows the quote while `draft.initStop` is null.
- `KD.auctionAt(menuId, day, minute)` → `{auction, time, today, day, words}` for the four auction entries.
- `KD.ticket` also returns `entry, levels, fieldProblems`. For a new type its `price` is the reference price of section 2.2 and its field problems are in `problems` too. Market on Close now takes the last price (before: the stale limit) and needs no limit price.
- `KD.describeOrder` has words for the eleven new types (section 4.1). The sentences of Market on Close, Limit on Close and the OPG pair now end with the auction ("in today's closing auction at 4:00 PM ET", "in the opening auction at 9:30 AM ET on Mon, Dec 7") on every board. The seven present types otherwise keep their words (Trailing Stop and Stop Limit included).
- `KD.reviewWarnings` adds W2 to W10 (ids `W2` … `W10`). Market on Open gives W2 instead of the present `market` warning.
- Tests: section K of `t_data.js`. The file's size budget went from 125 KB to 140 KB for this menu.

Added by the repair of 2026-12-21 (r13/done/ot-review.json):

- `KD.optionQuote(sym, {expiryId, strike, right}, tick)` → one contract's quote from `chain`, plus `{spot, tick, label: 'NVDA Dec 11 185 Call', longLabel, expiry, dte}`, or null for a contract the chain does not have. `tick` is IB's option increment: 0.01 under 3.00, 0.05 from 3.00, and 0.01 for SPY, QQQ and IWM (`PENNY`).
- `orderLevels`, `describeOrder` and `reviewWarnings` read `opt: {expiryId, strike, right}` on a draft or order: the prices come from `optionQuote` and sit on its increment, so W4 compares a trigger with the option's last price.
- `parseOrder`: `moc` with GTC, IOC or GTD and `loc` with Extended hours now block with the `orderCheck` sentences ("Market on Close is a DAY order only.", "Limit on Close works in regular hours only."). `moo` or `loo` with another time in force keeps OPG and warns "Ignored GTC: market on open is sent at the open (OPG)." The summary says "market on open" / "limit on open 183.00" for every way of typing the pair.
- Tests: the end of section K (option quote, increment, levels, refusals, W4 and W9) and the changed F17 expectation for the two blocks.
- `reviewWarnings` (and so W4, W5, W8) reads an optional `qTick` on the order: the quote moment its prices are compared with (default 0). The window passes the moment the review opens, so a warning names the same last price as the review's rows.
