# What a real paper Gateway answered

Read on 2026-12-22 between 2:20 and 2:29 AM New York time (the Overnight session) from the owner's paper Gateway; the highest server version it offered was 228. The coordinator's own probe asked: hours, history and quotes over the text protocol at server version 200, previews and settings over Protobuf at 228. No order was placed; the number of open orders was 0 before and after. Where this page differs from a design document, this page wins. All times are New York times.

## The App Itself on the Paper Gateway, 2026-12-24, 7:04 to 7:30 AM ET, Before the Open

Keel was connected for the first time, forced to read only; the coordinator's own probe asked beside it. Nothing but requests that read went out, and every message that came could be read. The coordinator still holds these against the code when the market is open.

- **The connection.** Server version 228; the daily restart is told as `09:00 AM` without a time zone; `rejectMessagesAboveMaxRate` false, `maintainConnectionOnIncorrectFields` true, `bulkDataTimeout` 30. The first attempts fail until the person has answered macOS's question about the local network; the first connection after the answer was cut after 1.6 seconds, the next one held.
- **Option contracts of a whole expiration are a question that can hang.** `reqContractData` with symbol, `OPT`, a date and no strike:
  - both sides at once: AAPL (104 contracts) once came after **71 seconds**, all in one go, and the same question a moment later after half a second; KO: 60 contracts at once, then nothing for 58 seconds; NVDA: all 148 contracts within 10 seconds, but **no `contractDataEnd` within 80 seconds**.
  - one side: TSLA of one week, calls and puts apart, 60 contracts within half a second to 4 seconds, then nothing for 80 seconds; TSLA of the next week 108 contracts each, whole, in 4 to 5 seconds.
  - While such a question about a stock hangs, a question for one exact strike of the same stock got no answer in 80 seconds. Stocks, and options of other stocks, were answered in 1 to 2 seconds. A client that has gone leaves its question behind: it goes on hanging.
- **One strike is a quick question.** The same with a strike and without a side gives both contracts. 20 of them at once were answered within 2.4 seconds, 40 within 2.3, twice 30 of SPY (120 contracts) within 4.5 and 3.7 seconds. Nothing was held back. **A strike that this expiration does not have gets error 200** ("No security definition has been found for the request"): of 60 strikes that the option parameters name for ORCL, 40 did not exist in January. The parameters give the strikes of all expirations together (1.8 seconds for AAPL, 23 parts, one for each exchange and class).
- **Quotes of an option need no contract number.** `reqMktData` with symbol, date, strike, side, multiplier and `SMART` was answered after 2.1 seconds while the contract questions hung; a strike that does not exist got the 200 after 1.4 seconds.
- **Market depth, note 2152**, word for word: `Exchanges - Depth: IEX; Top: BYX; PEARL; AMEX; T24X; MEMX; EARLY; EDGEA; TXSE; CHX; IBEOS; NYSENAT; PSX; LTSE; ISE; DRCTEDGE; Need additional market data permissions - Depth: BATS; NASDAQ; ARCA; BEX; NYSE; `. So the first part names what **is there**: the whole depth of the exchanges behind `Depth:`, and of those behind `Top:` only their best bid and ask. **What is missing stands behind `Need additional market data permissions`.** The order of the names changes.
- **Last prices and prints have up to four decimals** (SPY 736.6203): trades between the cents. Bid and ask are whole cents. Sizes of bid and ask and of the book are shares (40, 80, 320), not hundreds.
- **Delayed indexes** before the open, after `reqMarketDataType` 3: bid and ask -1 with size 0; SPX, RUT and VIX have a last price (68, size 1) with its time (88) and the close (75); **NDX has last 0 without a time, only the close**. SPX was refused with 354 first and came when it was asked for again. All of a symbol's delayed ticks come within a millisecond or two of the question.
- **The same headline comes several times**, from several feeds of one publisher (`DJ-N`, `DJ-RTA`, `DJ-RTE`, `DJ-RTG`, `DJ-RTPRO`), with the same words and a second or less between them.
- **Candles:** 300 daily ones in under 6 seconds, 951 of five minutes in 2.4, 4,753 of one minute in 2.2; those of `EARLY` 2.4 to 3.5 seconds; the calendar (`SCHEDULE`) 0.6; 44 headlines 2.3. No holes.
- **The scan for earnings** (`SCAN_nextEarningsDateTime_ASC`) is accepted; up to eight of them were needed for a symbol. Each finished scan ends with a 162 when it is cancelled.
- **A real outage.** 1100 at 7:19:33 AM; 4.6 seconds later 2105 `HMDS data farm connection is broken:ushmds` and, for each running question for history, 165 `Historical Market Data Service query message:HMDS server disconnect occurred.  Attempting reconnection...`; 2106 for another history farm (`apachmds`); **1102 after 34 seconds, and it names the farms**: `Connectivity between IBKR and Trader Workstation has been restored - data maintained. The following farms are connected: usfarm.nj; hfarm; usopt; usfarm; apachmds; secdefhk. The following farms are not connected: ushmds.` Prices went on at once. `ushmds` stayed away for more than ten minutes: every question for candles went without an answer until Keel cancelled it, which gives 162 `API historical data query cancelled: <number>`. A new client is told the 2105 right after its handshake.
- **While the history farm is away everything that comes from it is silent, without an error:** candles, the calendar (`SCHEDULE`), the borrow fee (`FEE_RATE`), the two volatilities, **every scanner** (`reqScannerSubscription`: no row, no error, in 60 seconds), the prints one by one (`reqTickByTickData`) and the list of headlines (`reqHistoricalNews`). Search, contracts, option parameters, quotes, depth and the account go on. A client that connects then is told so right after its handshake (`2105 HMDS data farm connection is broken:ushmds`). On this morning it lasted more than half an hour; IBKR's public page of its systems named no fault.
- **A stock without a trade today** (OTC, `PINK`, before 8:00 AM): no last price (tick 4) at all, bid and ask -1 with size 0, the close (9), a mark price (37), and at once the 52 weeks and the dividends. Its `tradingHours` and `liquidHours` are the same, 8:00 AM to 4:00 PM, on the half day until 2:00 PM. On `EARLY` it does not exist (200). Its 2152 names `ARCAEDGE` and `SMART` among what is missing: `SMART` is no exchange a person knows.
- **The value of a position in `reqPnLSingle`** is made with IBKR's own valuation price (it follows bid and ask), not with the last trade: divided by the quantity it can differ from the last price by some cents.
- **The three figures after the next expiration** (`PostExpirationExcess`, `PostExpirationMargin`, `LookAheadNextChange`) are 0 in an account without options: that is no figure.
- The delayed VIX moves before the open (its own hours are longer than those of stocks); SPX and RUT stand still.
- A company search takes 0.4 seconds.
- **Books and prints: three of each at a time** for this login. A fourth book is refused with 309 (`Max number (3) of market depth requests has been reached`), a fourth stream of prints with 10190 (`Max number of tick-by-tick requests has been reached.`); the two do not share one limit. Keel had reckoned with five streams of prints.
- **Prints need the history farm too.** While it is away `reqTickByTickData` is taken but sends nothing, not in four minutes of AAPL before the open. And the streams of a program that has gone still count then: a minute after a probe had ended its three, Keel's own only one was refused with 10190.
- An option farm that nobody needs goes to 2108 (`inactive but should be available upon demand`) after some minutes and comes back with 2119 and 2104 at the next question.

## The Daily Restart and the Half Hour Before the Open, 2026-12-24, 9:00 to 9:30 AM ET

- **The restart.** The Gateway ended the connection at 9:00:00 AM, the minute it had told. It then took every new connection and **ended it at once**: the attempts after 1, 3.5, 7.5 and 15.5 seconds. The fifth, after 31 seconds, held. Keel was back after 33 seconds by itself; nobody had to sign in.
- **The history farm came back with the restart.** `ushmds` had been away since 7:19 AM, through every attempt of the Gateway to reach it again; right after the restart it was reported with 2106, and everything that comes from it was answered. So a broken history farm can be a state of the Gateway's own session. Whether a restart always heals it is not known.
- **Times with the history farm there:** the calendar of 35 days 0.4 to 2.7 seconds, 533 candles of 15 minutes from `SMART` and `EARLY` together 2.8, five-minute candles of a tile 0.6 to 1.5 (6 to 8 while 50 other questions stood before them), 252 days of volatility 0.9 to 4.4, 76 headlines 5.7.
- **One-hour candles of regular hours begin at 9:30**, the next ones on the hour; the last of a full day begins at 3:00 PM. With extended hours all begin on the hour. A daily candle carries 9:30 AM as its time.
- **Candles of an index** come with note 2188, `Up-to-the-second historical data requires additional subscription for the API.`, when the account has no subscription for it. The candles come all the same.
- **Contract details come in small groups.** 51 questions for one stock each, sent within a second: IBKR answered about four at a time, a group every six seconds or so, the last one after 83 seconds. Everything else that needs a contract waited behind them. So they are asked for one by one, when somebody looks; the rows of a scan do without.
- **A scan names everything a row needs:** 50 rows with contract number, exchange and currency; their prices came as ordinary lines within seconds.
- **The opening auction** (generic tick 225), measured with one stock of NASDAQ and one of NYSE: for NASDAQ the zeros end at exactly 9:25:00; then every ten seconds the matched shares (34) and the imbalance (36, negative when sellers are left over), **without a price**. From 9:28:00 about every second, now with the price (35). At 9:30:00 all three are 0 again and the opening price comes (14). For the stock of NYSE and for SPY this account gets 10090 instead, `Part of requested market data is not subscribed. Subscription-independent ticks are still active.`, with the exchange and the number of the tick at its end; everything else of the same line goes on.
- **The value of a fund** (577): SPY sends 96 at once, before the open too, and in regular hours a new one every fifteen seconds. 623 is accepted beside it.
- **At the open** the running candle of regular hours is there within some seconds, with the first prints. Delayed indexes still stand still then: they are fifteen minutes behind.
- **One line alone can be refused with 10197** (`No market data during competing live session`): it came for a single row of a list, while 49 other lines went on.

## After the upgrade in the evening of 2026-12-22 (Stable 10.50.1j to 10.50.1l)

The owner brought the paper Gateway from build j (of Dec 4) to build l (of Dec 16). Everything below was asked again between 2:10 and 2:25 AM New York time; reading and previews only, no open order before or after. **Nothing that Keel uses changed its form:** server version 228 as before, the same settings, contracts, hours, price steps, quotes, depth, prints, account values, option parameters, news, scanners and candles. IBKR publishes no notes for the letters. What is new is IBKR's own weekend trading (since 2026-12-17), and this version knows it.

- **The weekend is a session.** `tradingHours` of the exchange `EARLY`: `20261222:2000-20261222:2100;20261223:2000-20261223:2100;20261225:2000-20261227:2100;20261228:2000-20261228:2100`, without rows for closed days. The long range is the weekend session, Friday 8:00 PM to Sunday 9:00 PM; it begins on that Friday although it is a holiday.
- **Orders around the clock** (`SMART`, `includeEarly`, with or without `outsideRth`) as previews of 1 AAPL:
  - Accepted: LMT with DAY (it comes back with the time in force `EARLY + DAY`) and, new, LMT with GTC (it comes back as `GTC` with `includeEarly`; build j had refused it with 10052). Also hidden, with the Adaptive algorithm, and a sale without a position.
  - Refused with 10052 ("Invalid time in force:GTD"): GTD, IOC, FOK, OPG.
  - Refused with 201: MKT, STP, STP LMT, TRAIL, TRAIL LIMIT, MIT, LIT, MTL, REL, MIDPRICE, SNAP MID, LOC; a display size, all or none, good after a time, conditions (also with `conditionsIncludeEarly`). The text names what does not fit: "Conditional orders not supported for this combination of exchange and security type."
  - An option: 10378 ("EARLY order is not supported."). 10.5 shares: 10243.
- **Not every stock has it.** AAPL, SPY, BRK B, BRK A, SOXL, ANT, LVWR, NVR and UVIX were accepted. Two OTC stocks were refused with 10378; their hours on SMART are 8:00 AM to 4:00 PM, and a request for them on the exchange `EARLY` ends with 200 ("No security definition has been found for the request"). So Keel can know it before an order is written.
- The exchange `EARLY` alone (the hour before 9:00 PM and the weekend) takes LMT with DAY and GTC, not GTD. `OVERNIGHT` is refused with 10375 and `includeOvernight` with 10376 ("… is not supported for API version 228 and higher. Use … instead.").
- Extended hours (`outsideRth`) take IOC as well as DAY and GTC; FOK is refused with 201.
- An order that comes back from a preview has `lmtPrice` and `trailStopPrice` only when its type uses them. Build j had filled them in for MKT, TRAIL, MIT, MTL, MOC and SNAP too.
- The Gateway now listens on port 4002. On 4001, where it was before, a connection is taken and ended at once.
- **Finished candles stay as they are, nearly.** Of 64 finished five-minute candles of AAPL read twice, 24 hours apart, 61 were the same, two differed by one cent and one only in its average price; their trade date was still running at the first reading. Of four daily candles all prices were the same, one volume differed by 2 shares.
- How long candles take: three days of five minutes (616) 0.98 s, a year of days 0.64 s, twenty days of five minutes (4,684) 1.90 s.
- Not seen yet: quotes, candles and orders during a weekend.

## Hours

- AAPL, SPY, TSLA and BRK B on SMART, zone `US/Eastern`, `tradingHours`:
  `20261221:2100-20261222:2000;20261222:2100-20261223:2000;20261223:2100-20261224:1700;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000` (Thu Dec 24 is a half day).
- The same contracts, `liquidHours`:
  `20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000`. The coming days carry the regular session; the last listed day repeats the whole trading span, which says nothing about its regular session.
- Exchange `EARLY` is a known venue (AAPL has the same conId there). `OVERNIGHT` now answers exactly the same, so it is another name of the Early hour:
  `20261221:2000-20261221:2100;20261222:2000-20261222:2100;20261223:2000-20261223:2100;20261225:CLOSED;20261226:CLOSED;20261225:2000-20261227:2100`. The last range, Friday 8:00 PM to Sunday 9:00 PM, is the weekend session that IBKR trades since 2026-12-17 (until the upgrade this page took it for a peculiarity of the interface).
- SPX on CBOE has the zone `US/Central`: `20261222:0830-20261222:1500;20261223:0830-20261223:1500;20261224:0830-20261224:1200`. The zone belongs to the contract; convert it.
- **Options have hours of their own.** Options on AAPL, TSLA, SPY, QQQ, F and PFE, `tradingHours`:
  `20261222:0730-20261222:0925;20261222:0930-20261222:1615;20261223:0730-20261223:0925;20261223:0930-20261223:1615;20261224:0730-20261224:0925;20261224:0930-20261224:1315`; `liquidHours` 0930-1600 (SPY and QQQ 0930-1615), 1300 on the half day. Options on KO: 0930-1600 in both, 1300 on the half day. An AAPL option had 5-minute bars from 7:30 to 9:20 AM and from 9:30 AM to 4:10 PM on Dec 21.
- **Which options trade when** (one call of Jan 15 2027 for each symbol, asked on Dec 22):
  - 7:30 to 9:25 AM and 9:30 AM to 4:15 PM, regular session until 4:00 PM: NVDA AAPL MSFT AMZN META TSLA AMD AVGO TSM GOOGL NFLX INTC MU MRVL PLTR ORCL BAC F PFE.
  - The same hours, regular session until 4:15 PM: SPY QQQ IWM GLD.
  - 9:30 AM to 4:15 PM only, all of it regular: DIA SOXL SMH TLT.
  - 9:30 AM to 4:00 PM only: QCOM ARM SMCI COIN COST RIVN SOFI CRM UBER DIS JPM XOM NIO ANT KO VST.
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
- Paper or live: this Gateway listened on port 4001, the usual port of a live one, and is a paper account (since the upgrade on 4002). Never infer it from the port. The account number says it: paper numbers start with D.

## Search, news, scanners

- `BRK.B` and `BRK/B` do not find Berkshire (they find ETFs with BRKB in the name); `BRK B`, `BRK` and `berkshire` do. Turn `.`, `/` and `-` before a share class into a space before asking. The answers mix in other kinds and foreign listings: keep US stocks and ETFs in USD.
- Of three searches sent at the same moment the second was never answered: one search a second.
- Headlines begin with a block of metadata, `{A:800015:L:en}!China Renaissance upgraded Apple (AAPL) to Buy with target $425`: remove the braces with their content and an exclamation mark right after them.
- An index has no headlines: SPX, NDX, RUT and VIX each ended with none from the free providers (BRFG, BRFUPDN, DJNL; asked on 2026-12-23), SPY had two, from BRFG. So there is no alert New Headline for an index, and its News says that there is none.
- A scanner without a match answers with error 165 ("no items retrieved"): that is an empty list, not an error. TOP_PERC_GAIN, TOP_PERC_LOSE, MOST_ACTIVE, HOT_BY_VOLUME and HIGH_OPT_IMP_VOLAT gave rows at night on `STK.US.MAJOR`.

## Previews (what-if) at server version 228

- **One preview can have two answers.** For an order that cannot execute at once (regular hours at night, an option, a spread, EARLY outside its hour) the first openOrder has only `warningText` ("If your order is not immediately executable, …") and commission 0; a second one, within about a second, has the margins and the commission. Keep the warning and wait for the answer that has margins (up to 3 s) before showing the preview.
- An order that is too large: openOrder with margins and `suggestedSize`, then error 201 ("YOUR ORDER IS NOT ACCEPTED. IN ORDER TO OBTAIN THE DESIRED POSITION YOUR EQUITY WITH LOAN VALUE … MUST EXCEED THE INITIAL MARGIN …"). Both belong to the preview.
- A vertical spread on SMART gets its margin; no 360.
- The nine OutsideRTH margin fields stayed empty, at night too.
- With build j (for build l see the section on the upgrade). Early only (exchange `EARLY`): a DAY limit order is accepted, a market order gets 387. Early + Day (`includeEarly`): a DAY limit order was accepted with and without outsideRth at 2:28 AM, outside the Early hour (on 2026-12-08 the live account answered 10378); GTC gets 10052, a stop gets 201.
- An option with outsideRth is accepted, also one without an extended session (KO): IB does not refuse it in a preview, so Keel has to know from the hours. MKT, STP and TRAIL with outsideRth at night are accepted as well.
- Accepted for AAPL: MKT, LMT, STP, STP LMT, TRAIL (amount and percent), TRAIL LIMIT, TRAIL MIT, TRAIL LIT, MIT, LIT, MTL, MOC, LOC, MKT and LMT with OPG, REL (amount, and percentOffset 0.01), MIDPRICE, SNAP MKT, SNAP MID, Adaptive on LMT and MKT. For an AAPL option: MKT, LMT, STP, STP LMT, TRAIL, TRAIL LIMIT, MIT, LIT, MTL, REL, SNAP MKT, SNAP MID, Adaptive on LMT; MIDPRICE gets 387.
- A preview accepts the form of an order. It does not show how an offset is applied: the three wire questions of T03 stay open.

## Real orders

Placed by the owner in Tape (client 7) on the paper account on 2026-12-22 between about 3:00 and 3:25 AM New York time. The probe only watched, from clients of its own.

- **Orders of other programs.** `reqAllOpenOrders` lists them for every client, with orderId, permId, clientId, parent and status. Their changes are not pushed: they show only when one asks again (asked once a second for 25 minutes, no unrequested order message came). `reqExecutions` without a filter gives the fills of all clients with their commission reports, and positions are pushed. A master client id is not needed for this.
- **A market order without outsideRth, placed at night** (sell 100 TSLA): `PreSubmitted`, no message, no `whyHeld`. The app has to say by itself that the order waits for 9:30 AM.
- **The same order at the open**: `PreSubmitted` all night, filled 11 seconds after the opening bell: 100 TSLA at 384.01 on IBKRATS, `time` `20261222 09:30:11 US/Eastern`, side `SLD`, commission 1.791361 USD, and `realizedPNL` 1345.338339 in the commission report of the closing fill. The position was pushed with size 0. For a client other than the one that placed it, the position came first, then the finished order, then the order was missing from the open orders.
- **A limit order with outsideRth works at night on SMART**: `Submitted`. A buy of 1 ANT at 146.00, above the ask, filled within about a second: 145.58 on ARCA, time `20261222 03:19:48 US/Eastern`, side `BOT`, `lastLiquidity` 2, commission 1.000003 USD, no `realizedPNL` on an opening fill. A sell at exactly the bid (VST, 146.00) did not fill in two minutes.
- **A changed price** keeps orderId and permId: `PendingSubmit`, a second later `Submitted`.
- **The average cost includes the commission.** After the fill the position came twice within 40 ms: `avgCost` 145.58, then 146.580003.
- **Finished orders** (`reqCompletedOrders`; apiOnly 0 and 1 gave the same) can be read by a client that was not connected when they finished: contract, side, type, prices, tif, outsideRth, clientId, orderId, permId, status, `completedTime` (`20261222 03:20:41 US/Eastern`) and `completedStatus` (`Cancelled by Trader`, `Filled Size: 1`). A filled order has `filledQuantity` but no `totalQuantity`; a cancelled one has `totalQuantity` and, when nothing was filled, no `filledQuantity`. There is no time of placing and no trace of a changed price (146.00 to 145.50: only 145.50 is left).
- **After the Gateway's restart** (it closed every connection at 9:00:00 AM New York time and answered again 20 seconds later) the finished orders and the fills of the night were still given, open orders too. But the finished orders from before the restart had lost `clientId` and `orderId`; only `permId` was left to tell them apart. A finished order from after the restart had both, and `commissionAndFees` as well. Asked for the last seven days, the executions still gave only today's.
- **A cancel seen from another client**: `PendingCancel`, a second later the order is gone from the open orders. No `Cancelled` status comes; the finished orders tell what happened.
- **Finished brackets** (read at 12:20 PM ET on 2026-12-22, by a fresh connection): entry, target and stop keep `parentId`, `parentPermId` and `ocaGroup` when they are finished, and the stop keeps its `auxPrice`; so Keel can show them together after a restart too. The stop filled at 12:03:31 and IB itself cancelled the target at 12:03:32, yet its `completedStatus` is `Cancelled by Trader`: these words do not say who cancelled. When the sibling in the same `ocaGroup` filled at that moment, Keel says that instead. This cancelled target came without `totalQuantity`. The orders of the night were still in the list three hours after the Gateway's restart, without `clientId` and `orderId`; those placed after the restart have both.
- **An entry with target and stop**: the two children have `parentId`, `parentPermId` and `ocaGroup` (the permId of the entry, as text), ocaType 3. While the entry works they are `PreSubmitted` with `whyHeld` `child` (target) and `child,trigger` (stop). Tape's stop was an STP without outsideRth: if its entry fills at night, nothing protects the position until 9:30 AM.
- **Fields of other order types are filled in as well**: `trailStopPrice` on market, limit and stop orders, `lmtPrice` on a stop. Read a field only when the type of the order uses it.
- Symbol search also returns prediction-market contracts (type IND on KALSHI and FORECASTX), bonds without a symbol, funds, and delisted stocks (primary exchange VALUE).
- **A day order that expired** (Dec 22) stands among the finished orders as `Cancelled` with `completedStatus` `Expired (5)`. Orders for regular hours ended between 16:30:07 and 16:31:42 New York time, half an hour after the close; orders with outsideRth between 20:30:19 and 20:30:45, half an hour after the after-hours session. Until then they are still in the open orders.
- **At 10:01 PM New York time**, two hours after the trade date had changed (8 PM), the Gateway still gave all 28 finished orders and all fills of Dec 22.
- **After midnight in New York everything of the day before is gone** (read at 12:45 AM on Dec 23 with a fresh connection, server version 228): no finished order, and no execution, neither without a filter nor with `lastNDays` 7 nor with `specificDates` for the day itself. The filters are accepted and reach back no further than today. So the interface gives orders and fills of the current New York calendar day only; what is older exists only in IB's statements.

## Settings and connection

- ConfigRequest (server version 219 and later) is answered by IB Gateway: `lockAndExit` (time, AM or PM, `restart`), `api.settings` (readOnlyApi, prepareDailyPnL, exposeTradingScheduleToApi, maintainAndResubmitOrdersOnReconnect and more; masterClientId only when it is set), precautions, smart routing. The Connection pane can show Read-Only API and the nightly restart from it.
- The first connection from this Mac to the Gateway on another computer failed with "No route to host" (65); half a minute later it worked. Probably macOS had just asked for the Local Network permission (not verified). The app needs `NSLocalNetworkUsageDescription`, and its message for this failure names that permission.

## Still open

The Early hour itself (8:00 to 9:00 PM: quotes, previews), a weekend (quotes, candles, fills, and what happens before a Monday without trading), exercise, changing the hours of a working order.

Questions of the code review (2026-12-22, `docs/dev/reviews/CODE-1.md`), to be answered when Keel is connected to a real Gateway for the first time:
- **Orders.** After a change is refused, does the original order go on working in every case, and does the unchanged order always come before the error? Are there codes after which a new order works all the same (10349, a time in force set by a preset)? The sign of the limit offset of `TRAIL LIMIT` and of the offsets of snap orders, for a buy and for a sell. Does IB take a closing order while the stop is still being cancelled?
- **Connection.** Does a position that ended while Keel was away come as a row with size 0 after the new connection? Does error 100 carry the number of the request, and is that request lost?
- **Lines.** Do one-time quotes, books, tapes and bars that keep updating count as market data lines? How many tick-by-tick streams does the account get? How often do one-time quotes of option strikes come back without a bid or an ask during regular hours when 60 are asked for together?
- **Messages.** When does the profit of the day start again (8:00 PM, midnight, later), and are its fields unset then? What do the high and low ticks hold between 8:00 PM and 9:30 AM? Does a put deep in the money come with a delta of exactly -1? What does the dividend tick look like when the next date is not known? How late can a commission follow its fill?
- **The history server sleeps at night.** In the night of 2026-12-23 no historical question was answered from about 1:05 AM ET on (`2105 HMDS data farm connection is broken:ushmds`), while the connection, the account and live prices went on. It answered again at about 2:15 AM ET.
