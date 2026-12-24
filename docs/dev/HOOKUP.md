# The First Look at a Real IB Gateway

The steps `H01` to `H03` in `PLAN.md` connect Keel to the owner's paper Gateway (decided on 2026-12-23). This page says how that is tried for the first time, and what was left for later. Reading only; no order is sent by the assistant.

## The First Trial
For the coordinator, with a hidden copy `real-1`, after all three steps are accepted. Stop at the first point marked **stop** that is not as written, end the copy, and look for the reason in the log.

**Beforehand**
1. `accept.sh` and all tests pass on main. The report of `H01` lists each way a message can leave, with its test.
2. The owner types the address in Settings › Connection of their own Keel. It is asked for nowhere else and not repeated in an answer.
3. The owner turns Read-Only API **on** in IB Gateway for the first contact, closes Tape and other programs on this login, and stays near the Mac: macOS may ask whether the hidden copy may use the local network.
4. One `prepare.sh` for the whole trial. `open.sh real-1 gateway`.
5. Time: Dec 24, 9:45 AM to 1:00 PM ET, when the steps are in by then (regular hours end at 1:00 PM, options at 1:15 PM); else Dec 28. The first contact and the points 1 and 2 can be done on any evening. Not between 1:00 and 2:30 AM ET, and not across the restart of the Gateway.

**For every point** one line is written down: time ET, symbol, what was asked, form of the answer, how long it took, expected, seen. Log and pictures stay outside the repository.

1. **First contact, the Gateway's own switch on.** Before anything else the log is read. **Stop** unless it names the broker `paper`, reading only by `forced` and `gateway`, and client number 42. **Stop** unless every message that went out is one of the kinds `reads`. Server version 228 is expected. The menu Simulate is not there. Messages that Keel could not read: 0, or each is written down.
2. **Portfolio.** Positions, their number and average price; the main figures; the profit of the day. Beside the Gateway's own window at the same minute. Cushion is computed by Keel. Orders and Filled say that they cannot be shown, not that there are none. Error 322 or 2100 is written down.
3. **The owner turns Read-Only API off** and the copy is connected again. **Stop** unless reading only by `forced` is still there, Confirm and every Cancel are dimmed, and the log has no message of the kind `changes`. Write down the open orders: number of each, state. Orders of Tape or TWS appear as placed elsewhere.
4. **A list and Trade.** SPY, AAPL, BRK B, one OTC stock, SPX. Last, bid, ask, volume, high and low beside another source at the same minute; live or delayed is named rightly; depth with its exchanges; prints; a fourth book and a sixth tape. Are there 321 about a kind of tick, 10089, 10168? Lines used before and after.
5. **One option chain.** KO, then TSLA. Strikes of the one expiry, time until it is full, rows without bid or ask, 101. Then the two limits of `H01` (50 lines, 30 quotes) are judged.
6. **Charts.** Ten five-minute and ten daily candles of AAPL beside another source; does a one-hour candle of regular hours begin at 9:30? A page of nine once in a fresh ten minutes: how long, and what Data Budget says; opened again it asks only for the end.
7. **Search, news, scanners.** "BRK.B" finds BRK B; a stock Keel has never seen, typed with Return at once; headlines without codes in braces; an empty scanner says so.
8. **An alert** just beside the price sounds once. **The lock** (a PIN of the test) shows the candles of the chart. **Replay** of today shows only fills Keel has.
9. **Previews, last,** with the owner at the owner's own Keel, because a copy that may only read opens no order window. 1 AAPL limit for the day; one that is far too large; one TSLA option; a vertical; 24/7 good until cancelled; 24/7 for an OTC stock. Expected: `GATEWAY-FACTS.md`, Previews. Confirm is never pressed.
10. **An outage and sleep.** The coordinator ends and opens the copy; a copy left open over the night shows the restart of the Gateway, midnight ET, 8:00 to 9:00 PM and, from Dec 25, 8:00 PM ET, the weekend.
11. **At the end.** **Stop and tell the owner at once** if the log has a `placeOrder` without `whatIf`, a cancel, a global cancel or an exercise, or if the open orders are not those of point 3 but for what others did. Answers go into `GATEWAY-FACTS.md` with invented numbers and amounts; faults become steps. The repository is searched for the real address, account and order numbers from a local file. `quit.sh real-1 forget`.
12. **History under IB's limits (A82).** Read from the log: in the lines `gateway` `traffic` the most `largerHistoryAnswered` within ten minutes, and whether `question` `counts-all-history` or an error 162 with "pacing violation" ever came. IB's documentation names the 60 only for candles of 30 seconds or less; more than 60 answered larger ones without a 162 show that it is so. Also whether an error 100 came, and with which number it names a request (`about`).
13. **The value of a fund (A92).** The facts of SPY and of QQQ open for a minute during regular hours: is there a row "Indicative NAV"? In the log: `tickPrice` 96 or 97 after the request with 577 and 623, or `without-figures` with a 321. Without a value the row never comes and nothing is lost.
14. **Auctions (A92).** The facts of a stock listed at NYSE and of one listed at NASDAQ open from 9:20 to 9:31 AM and from 3:45 to 4:01 PM ET: do 34, 35, 36 and 61 come with more than a zero, from which minute, and do they come from the exchange the stock is listed at? The paper Gateway of Dec 22 sent zeros for 34 and 36 at 2:00 AM.
15. **The exchanges at bid and ask (A92).** The line under the book of AAPL beside TWS; `smartComponents` answers only while the exchange is open: is the map there in the first minute, and also when Keel was opened at night?
16. **The date of the earnings (A92).** No official page names the scan `SCAN_nextEarningsDateTime_ASC`. AAPL, KO and a small stock beside the dates of TWS: in the log `earnings-found` with the number of scans, or 162 "Scanner type … is disabled", which is a dash for the day. Do the scans of the lists go on meanwhile?
17. **What comes late (A92).** Which stocks have tick 59, and how long after the line was opened; a stock that pays none sends `0,0,,` or nothing? A `mktCapPrice` in an order status, seen only on an order of the owner.
18. **The daily restart (A96).** Compare the time of `autoLogoffTime` at the first contact (Settings, IB Gateway shows it without a time zone) with the time that the window of the Gateway names under Lock and Exit, and with the time zone of the computer it runs on. Also whether the loss at that minute was taken for the restart: `nightly-restart` in the log. Until it is known, a loss at that minute counts in New York time and in the time of this Mac.

**What only the Gateway can say about numbers and time (`A75`)**, written down with the time ET whenever it is seen: when the results of the day begin again, and whether day, unrealized and realized P&L then come unset; the date of the running weekly and monthly bar; whether hourly bars of regular hours begin at 9:30 (point 6); when the previous close changes in the evening and at the weekend; whether `LookAheadNextChange` comes, and as what; whether the hourly bars of the weekend stand on the hour.

**Then the owner's own Keel** is opened with the market IB Gateway, still viewing only. The owner looks at the same pages. Only the owner turns "View only in Keel" off, and only the owner places orders.

**What only an order of the owner shows** (paper, one share or one contract each, the coordinator reads the log afterwards): a limit order placed, changed and cancelled; a cancel that comes too late; entry with target and stop; a change IBKR refuses (does the old order go on?); TRAIL LIMIT and SNAP with an offset, one buy and one sell each, because the direction of the offset is Keel's reading and a preview does not show it; closing while a stop is being cancelled; a change from regular to extended hours; Cancel All with an order of another program (it takes that one too, as the question says); an exercise (IB confirms nothing, the position shows it); a fill at the weekend; a change of the size of an entry whose stop and target wait (does IBKR change their size too? Keel sends the entry only, and tells when they differ); a change of the size of a trailing stop (does IBKR take the `trailStopPrice` that goes back with it as a new starting stop?). And from the readings and the rehearsal of 2026-12-23: does the entry of a bracket come back with `transmit` false after its last part has released it, and what does the Gateway show when only half of it arrived; does IBKR keep an entry whose last, transmitting part was refused; which codes come as mere warnings on a change, before the changed order; does the preview of a closing order count the working stop beside it; does a preview use up an order number (103); can an order that stands as `Inactive` work again; the commission of an option with a premium under 0.10. And from step A105: an entry with stop and target of which only a part has filled, then the entry cancelled: do its stop and target end with it, stay with their whole size, or shrink to the part that filled (the lists after a minute show it)? Keel does not rely on any of the three: before a closing order leaves, it looks at both and cancels what is still there.

**What one evening with the copy left open shows:** whether IB sends an earlier candle late in a running series (Keel would put it behind the newer ones); how the Gateway answers the cancel of an order book that never had a row; whether a list of accounts ever comes in the middle of a session (`managedAccounts`).

## Later
- A window for an order that opens while Keel may only read: it shows IBKR's preview, and only Confirm is dimmed (a second gate beside `TradeActionGate`).
- A question to the Gateway right after the Mac wakes up, instead of waiting for the heartbeat to notice that the line is dead.
- An account that is not a paper account. Before that: every line of the owner's list above is answered, first the offsets of TRAIL LIMIT and SNAP.
- Changing the market without opening Keel again.
- After 10197 only a live price ends "quotes paused", not a delayed one of an index (`IBClient.swift:2217`).
- The chart says that IB's history server is away (2105) instead of waiting for a minute.
- Strikes that are listed later: forget the contracts of an expiry on a new trade date (`IBBroker+Reference.swift:397`).
- Keel's account summary goes when the trial shows 322 or 2100 with Tape beside it.
- Rows of scanners have a price and a figure only when a line of the symbol is open; fills without the quote at their moment. Blank is honest until then.
- Raising the limits of lines and one-time quotes after the measurement; opening nine charts within the 60 questions in ten minutes.
- `gatewayHost`, `gatewayPort` and `gatewayClientId` leave `settings.json`.
- A second Mac on the same Gateway needs its own client number; the file for another Mac does not carry one.
