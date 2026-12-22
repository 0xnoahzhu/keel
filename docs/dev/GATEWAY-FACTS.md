# What a real paper Gateway answered

Read on 2026-12-22 between 2:20 and 2:29 AM New York time (the Overnight session) from the owner's paper Gateway; the highest server version it offered was 228. The coordinator's own probe asked: hours, history and quotes over the text protocol at server version 200, previews and settings over Protobuf at 228. No order was placed; the number of open orders was 0 before and after. Where this page differs from a design document, this page wins. All times are New York times.

## Hours

- AAPL, SPY, TSLA and BRK B on SMART, zone `US/Eastern`, `tradingHours`:
  `20261221:2100-20261222:2000;20261222:2100-20261223:2000;20261223:2100-20261224:1700;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000` (Thu Dec 24 is a half day).
- The same contracts, `liquidHours`:
  `20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000`. The coming days carry the regular session; the last listed day repeats the whole trading span, which says nothing about its regular session.
- Exchange `EARLY` is a known venue (AAPL has the same conId there). `OVERNIGHT` now answers exactly the same, so it is another name of the Early hour:
  `20261221:2000-20261221:2100;20261222:2000-20261222:2100;20261223:2000-20261223:2100;20261225:CLOSED;20261226:CLOSED;20261225:2000-20261227:2100`. Trap: the last range runs from Friday 8:00 PM to Sunday 9:00 PM. Read it as the Early session of Monday's trade date, Sunday from 6:00 PM (HOURS-SPEC); its real start is not confirmed.
- SPX on CBOE has the zone `US/Central`: `20261222:0830-20261222:1500;20261223:0830-20261223:1500;20261224:0830-20261224:1200`. The zone belongs to the contract; convert it.
- **Options have hours of their own.** Options on AAPL, TSLA, SPY, QQQ, F and PFE, `tradingHours`:
  `20261222:0730-20261222:0925;20261222:0930-20261222:1615;20261223:0730-20261223:0925;20261223:0930-20261223:1615;20261224:0730-20261224:0925;20261224:0930-20261224:1315`; `liquidHours` 0930-1600 (SPY and QQQ 0930-1615), 1300 on the half day. Options on KO: 0930-1600 in both, 1300 on the half day. An AAPL option had 5-minute bars from 7:30 to 9:20 AM and from 9:30 AM to 4:10 PM on Dec 21.
- Past sessions (historical data, `SCHEDULE`, `1 day`, `35 D`). With useRTH 0: 4:00 AM to 8:00 PM up to the trade date Fri Dec 4 2026, and 9:00 PM to 8:00 PM from the trade date Mon Dec 7 on, which is when the 23-hour day began; the half day Nov 27 ends at 5:00 PM. With useRTH 1: 9:30 AM to 4:00 PM, 1:00 PM on the half day. A holiday (Nov 26) has no row. For options the request is refused (162, "No data of type EODChart"): use the calendar of the underlying with the option's own hours.

## Quotes, depth and history

- SMART streams live quotes at night (market data type 1), with the exchange of bid, ask and last. `EARLY` outside its hour gives the last price, and bid and ask `-1.00` with size 0: a price of -1 with size 0 means that there is no quote.
- Sizes and volumes are in shares and may have fractions: volume `93378.555271`; RT volume `344.33;1.0000000000000000;1797924298576;93380.00000000000000;…`. The average volume (tick 21) is in shares as well, not in hundreds.
- Bars on SMART with useRTH 0 begin at 9:00 PM. The hour from 8:00 to 9:00 PM comes only from exchange `EARLY`: twelve 5-minute bars, 8:00 to 8:55 PM. A whole trade date takes two requests. Intraday times look like `20261221 21:00:00 US/Eastern`, daily ones like `20261216`.
- Index quotes are not part of this account's subscriptions: 10168 ("Requested market data is not subscribed. Delayed market data is not enabled."). After `reqMarketDataType(3)` SPX and VIX (CBOE), NDX (NASDAQ) and RUT (RUSSELL) send the delayed ticks 66, 67, 68, 75, 76, 88 and 90. Daily history of SPX and VIX needs no subscription. The market strip therefore asks for delayed data by itself and marks it as delayed.
- Depth of SPY on SMART: every row comes as a level 2 message (13) with the exchange in the place of the market maker and smart depth 1. Notice 2152 names the exchanges whose depth is not subscribed; it is a note, not an error.
- Tick by tick (`AllLast`, `BidAsk`) and historical ticks (`BID_ASK`) work at night.
- The histogram of 5 days had 2,094 prices, one cent apart; the values are shares. Merge them into bins.
- `OPTION_IMPLIED_VOLATILITY` and `HISTORICAL_VOLATILITY` have daily bars. `FEE_RATE` is a fraction: `0.0025` is 0.25 % a year. The head time stamp is in UTC (`19801212-14:30:00`).
- Option parameters of TSLA: one class, 22 expirations, 209 strikes on SMART. The strikes are the union of all expirations; which of them exist for one expiration only the contract details tell.
- Price steps: AAPL has market rule 4563 on every exchange (0.01 from 0); its options have rule 32 on SMART (0.01 from 0) and 109 on most exchanges (0.01 below 3, 0.05 from 3).

## Account

- `Cushion` is rounded: it came as `1`, in the summary and in the account values, while ExcessLiquidity / NetLiquidation was 0.754. Compute the cushion from those two figures and never show IB's field.
- reqAccountSummary did not return Leverage, DayTradesRemaining, PreviousEquityWithLoanValue or PreviousDayEquityWithLoanValue. The account values have `Leverage-S`. Every one of them is optional.
- `$LEDGER` rows are called `$LEDGER-CashBalance` and so on, with the currency BASE. The account values also hold rows in other currencies: Keel reads USD and BASE only.
- PnLSingle: the day's and the unrealized figure were filled, realized was the "unset" number (1.7976931348623157E308), as decided for T05.
- Paper or live: this Gateway listens on port 4001, the usual port of a live one, and is a paper account. Never infer it from the port. The account number says it: paper numbers start with D.

## Search, news, scanners

- `BRK.B` and `BRK/B` do not find Berkshire (they find ETFs with BRKB in the name); `BRK B`, `BRK` and `berkshire` do. Turn `.`, `/` and `-` before a share class into a space before asking. The answers mix in other kinds and foreign listings: keep US stocks and ETFs in USD.
- Of three searches sent at the same moment the second was never answered: one search a second.
- Headlines begin with a block of metadata, `{A:800015:L:en}!China Renaissance upgraded Apple (AAPL) to Buy with target $425`: remove the braces with their content and an exclamation mark right after them.
- A scanner without a match answers with error 165 ("no items retrieved"): that is an empty list, not an error. TOP_PERC_GAIN, TOP_PERC_LOSE, MOST_ACTIVE, HOT_BY_VOLUME and HIGH_OPT_IMP_VOLAT gave rows at night on `STK.US.MAJOR`.

## Previews (what-if) at server version 228

- **One preview can have two answers.** For an order that cannot execute at once (regular hours at night, an option, a spread, EARLY outside its hour) the first openOrder has only `warningText` ("If your order is not immediately executable, …") and commission 0; a second one, within about a second, has the margins and the commission. Keep the warning and wait for the answer that has margins (up to 3 s) before showing the preview.
- An order that is too large: openOrder with margins and `suggestedSize`, then error 201 ("YOUR ORDER IS NOT ACCEPTED. IN ORDER TO OBTAIN THE DESIRED POSITION YOUR EQUITY WITH LOAN VALUE … MUST EXCEED THE INITIAL MARGIN …"). Both belong to the preview.
- A vertical spread on SMART gets its margin; no 360.
- The nine OutsideRTH margin fields stayed empty, at night too.
- Early only (exchange `EARLY`): a DAY limit order is accepted, a market order gets 387. Early + Day (`includeEarly`): a DAY limit order was accepted with and without outsideRth at 2:28 AM, outside the Early hour (on 2026-12-08 the live account answered 10378); GTC gets 10052, a stop gets 201.
- An option with outsideRth is accepted, also one without an extended session (KO): IB does not refuse it in a preview, so Keel has to know from the hours. MKT, STP and TRAIL with outsideRth at night are accepted as well.
- Accepted for AAPL: MKT, LMT, STP, STP LMT, TRAIL (amount and percent), TRAIL LIMIT, TRAIL MIT, TRAIL LIT, MIT, LIT, MTL, MOC, LOC, MKT and LMT with OPG, REL (amount, and percentOffset 0.01), MIDPRICE, SNAP MKT, SNAP MID, Adaptive on LMT and MKT. For an AAPL option: MKT, LMT, STP, STP LMT, TRAIL, TRAIL LIMIT, MIT, LIT, MTL, REL, SNAP MKT, SNAP MID, Adaptive on LMT; MIDPRICE gets 387.
- A preview accepts the form of an order. It does not show how an offset is applied: the three wire questions of T03 stay open.

## Settings and connection

- ConfigRequest (server version 219 and later) is answered by IB Gateway: `lockAndExit` (time, AM or PM, `restart`), `api.settings` (readOnlyApi, prepareDailyPnL, exposeTradingScheduleToApi, maintainAndResubmitOrdersOnReconnect and more; masterClientId only when it is set), precautions, smart routing. The Connection pane can show Read-Only API and the nightly restart from it.
- The first connection from this Mac to the Gateway on another computer failed with "No route to host" (65); half a minute later it worked. Probably macOS had just asked for the Local Network permission (not verified). The app needs `NSLocalNetworkUsageDescription`, and its message for this failure names that permission.

## Still open

The Early hour itself (8:00 to 9:00 PM: quotes, previews), and everything that needs a real order: executions by day, changing the hours of a working order, exercise, what a fill at night reports.
