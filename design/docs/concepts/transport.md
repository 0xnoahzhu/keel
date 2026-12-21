# Transport
One clock for the whole window: scrub it back and every page shows that moment; one click returns to Live.

## Organizing idea
Time is a toolbar control, like a media transport. It sets the moment for the whole window: every page shows that moment; away from Live all is marked, read-only and sourced. Its scale is the trade date (20:00 to 20:00 ET) with its sessions, so one strip teaches the 23-hour day and the order's Trading hours.

## Why it is new
Closest: the base's day replay under the Trade chart and Split's shared clock. There replay belongs to a page; here time is window state, every page has an "as of" form and every time stamp links to its moment. Harbor's centre is pages, Start Page keeps a history of pages, Peek and Navigator move through objects; Transport moves through time.

## Shell (1440 x 876; x, y from the window's top left)
- Sidebar x 0-220, edge-to-edge glass, window controls y 18, toggle x 172-204. Pages: Portfolio, Trade, Charts (Cmd-1 to 3), Notifications (Shift-Cmd-N, count; children Needs Action, All, Unread). Days: last 7 trade dates, each with signed P&L and source ("IB", "Keel"); Today reads "Live"; Earlier... opens the calendar. A day click keeps the time of day.
- Toolbar y 0-52, no bar. Bare title "Portfolio" + "U...4821 PAPER" at x 236. Centre: transport capsule x 598-1062 (464 x 36): Previous Day 28 | date pop-up 128 ("11:42:08 ET" ticking at Live, "Tue 8 Dec 10:30" away; opens the calendar popover: day P&L shading, holidays, half days, source per day) | scrubber 252 (linear 24 h track 8 px high, tinted by session, elapsed part filled, now tick, playhead knob 2 x 20, hover tag snapping to the minute) | Next Day 28. Live button x 1070-1142, own group. Trailing: [bell | inspector] x 1150-1226, search (Cmd-K) x 1234-1432.
- Market strip y 52-80, every page. Away from Live a time band y 80-110 (opaque, past tint, hatched leading edge): "Viewing Tue 8 Dec 10:30:00 ET, Regular. Read-only. Fills from IB." [Show What Came Next] [Return to Live]. Expanded timeline (120 px, opaque) drops under them on Shift-Cmd-R or a double-click on the scrubber, pushing content down: one trade date (Monday from Sunday 18:00, 26 h) with event lanes.
- Portfolio (launch): tiles y 92-184 (hero Net Liquidation 300, then Day P&L, Unrealized, Realized, Excess Liquidity with level bar, Buying Power at 150); small print y 188-206; tab view Positions | Orders | Filled | Cancelled y 216-244; header y 244-270; 28 px rows (~21). Working orders also as chips on positions; What If inspector 280.
- Trade: watchlist x 220-460 (list tabs +N, scanner lists last; Symbol, Last, Chg, Chg %); chart x 460-1160 (header 32: symbol, last, session, Buy, Sell, Options, intervals); inspector x 1160-1440 glass, tabs Position | Book | News | Info, plus This Moment away from Live; B / S turn it into the ticket.
- Charts: set row y 80-112, grid below. Chain: header y 80-148, chain x 220-880, builder x 880-1440. Notifications: list x 220-620, detail beyond; bell popover 360 x 480.

## Menu bar additions
- View: Show Timeline (Shift-Cmd-R); Timeline Lanes >; Timeline Scale > Linear, Regular Hours Wider; Show What Came Next (Opt-Cmd-N); Go to Live (Cmd-T); Previous / Next Day (Opt-Left / Right); Back / Forward 5 Minutes ([ ]); Previous / Next Event (Opt-Cmd-Left / Right); Go to Date and Time... (Shift-Cmd-G); Mark Span Start / End (I / O); Clear Span.
- Trade: Buy... (B), Sell... (S), Review Order (Cmd-Return), Modify / Cancel Order..., Trading Hours >, Show Order at Its Time. Away from Live sending items are dimmed, "(Live Only)".

## Glass map
- Glass: sidebar, toolbar groups, inspector, menus, popovers, alerts. Live turns into the tinted "Return to Live" away from Live: the one prominent action, shown only when it applies.
- Opaque: strip, band, timeline, tiles, tables, watchlist, charts, chain, builder, notifications, review sheet.
- Beneath glass: rows and tiles only while scrolling, under the uniform backing; strip, band and timeline are attached to the content's top edge. No floating cluster.

## Signature interactions
1. One clock. Problem: "my book when NVDA broke" spans four places. Drag or click the scrubber, type "10:30" (date or Cmd-K), Opt-arrows; all pages follow. Found in the toolbar centre and View; nothing sends from the past; Cmd-Z restores the previous moment.
2. Live is unmistakable. Live: ticking seconds, playhead on the now tick, "Live" with a solid dot. Away: band, subtitle "as of 10:30", tinted Return to Live (also Cmd-T, the band, Esc when nothing else is open), no price flashes, quotes stamped with the playhead time.
3. Event lanes. Problem: fills, orders, alerts, news sit in separate tabs. Timeline day P&L (40 px line), Fills (triangle up buy / down sell with quantity), Orders (placed, modified, cancelled, rejected), Alerts, News pins, Connection gaps hatched. Click jumps and selects its row; double-click opens it; Opt-Cmd-arrows step through events.
4. Every time stamp (fill, order, notification, headline) is a link: click, or Go to This Moment in its context menu.
5. Span. Problem: "between 10:30 and 11:15". Opt-drag the scrubber or I / O: a bracket on the track; Portfolio adds Span P&L, charts shade the span with its change, Filled lists only the span. Esc clears.
6. Since then. Problem: hindsight. Portfolio adds a Since Then column; the chart is cut at the playhead (hatched "after 10:30"); Show What Came Next draws later bars at 30%.
7. The draft waits. Scrub with a draft open: the ticket greys with "Trading is off while viewing Tue 10:30. Your draft is kept." [Return to Live] restores it exactly.

## Trading hours
- Ticket pop-up: Regular hours, Extended hours, Early, Early + Day, each with IBKR's caption and its next window from contract data. Under it a 248 x 10 coverage bar on the scrubber's own scale and segments (covered filled, pause hatched, now mark) and a status line ("Working now until 20:00 ET", "Starts 09:30 ET").
- While the pop-up is open or a row hovered, the toolbar scrubber draws that row's coverage as a bracket on its track: order hours and window clock are one axis.
- Inert rows stay, dimmed, with the reason as a second line ("The Early session takes limit orders only.", "Early orders need IB Gateway 10.53 or later. Connected: 10.50."). An invalidated choice falls back to Regular hours with the reason below. Working order: read-only, "Cancel and re-enter it." Options: "Regular hours only, 09:30 - 16:00 ET".
- Quote session: chart header and inspector print session, countdown and trade date when it differs ("Pre-market, trade date Mon 14 Dec, regular opens in 11 h 20 min"); Early quotes tagged "EARLY"; the now tick sits in the matching segment. Away from Live: the playhead's session.

## The three critical moments
(a) Against you. NVDA's Day P&L drops; the bell counts an alert. Select NVDA: Position tab "Sell stop 172.00 x600, 1.1% below". Optionally scrub back 20 min to see when it began, Cmd-T. Click the stop chip: ticket in Modify mode, stop line on the chart; 176.50, Return, sheet, Confirm arms after 0.6 s, Return; the mark lands on the now tick. Or Close on the row: the sheet ticks "the stop 172.00 x600 will be cancelled".
(b) Planned trade. Cmd-K "buy amzn risk 500 @ask stp 212 tgt 228", Return: Trade AMZN, ticket 88 shares at 217.63, linked stop and target (one cancels the other), 1.8 R, Regular hours with coverage bar, IB preview. Cmd-Return; sheet; Confirm. Three order marks join the timeline.
(c) Looking back. Click 10:30 on the scrubber. Portfolio: quantities then; Net Liquidation "reconstructed by Keel: positions minus 3 later fills, priced with IB 1-min bars"; Since Then; orders working then (Keel's order log); later fills under an "after the playhead" rule. Last Tuesday: Opt-Left, the Days row or the calendar; fills from IB (7 days). Older days: "Fills from IB statement", or without one "Fills before 4 Dec are not available. Set Up Flex Query..." and an empty Fills lane saying so.

## IB-backed data and where it lives
- Transport: `reqHistoricalData` 1-min bars, `reqExecutions` (7 days), statements older; Keel's `orderStatus` log (cancellations only since Keel started recording, said in place); `reqHistoricalNews`; segments from `tradingHours` / `liquidHours`.
- Past Portfolio: `reqPositions` minus later fills; Keel's `reqAccountSummary` snapshots ("recorded by Keel at 10:29:57") or statement NAV; otherwise "No account figure for this moment".
- Past chain: IB keeps no chain history and nothing for expired options. Keel snapshots chains you open and held underlyings at 15:58 ("Keel snapshot 10:12"); [Load prices at 10:30] fetches MIDPOINT bars for visible strikes ("24 IB requests, about 4 min with pacing"); expired expirations: "IB keeps no data for expired options."
- Inspector: Book (depth, tick-by-tick; live only), News, Info (ticks 165, 456, 236, IV vs HV). Chart: Volume at Price, VWAP, fills, earnings (est.), ex-dividend. Scanner lists, what-if, margin outlook; "waiting for IB (history pacing) 12 of 20" in the band.

## Lock screen
Deep petrol-to-ink gradient over the window, a soft central glow. A hairline rail crosses at the centre line (y 438), fading to the edges, brighter near the clock. "11:42" in 112 pt semibold tabular digits sits on it, the rail running exactly through the colon. At y 540 a 56 px round glass Touch ID button labelled "Unlock with Touch ID", then "Use PIN", which morphs into a 220 x 44 glass capsule of six dots (wrong PIN: one shake, "Incorrect PIN"). No name, account, connection or price. Unlock (200 ms): the rail contracts into the scrubber track, the digits shrink into the date pop-up, the backdrop fades; Reduce Motion: a fade.

## Friendliness
"What happened" is one control away on every page; nothing sends from the past, and it says why; every source is named; Undo walks back through moments.

## Apple patterns used (rule sections)
Edge-to-edge sidebar (4); toolbar zones, conditional prominent action, bare status (3); ticket inspector, review sheet (5, 9); popover from its control (8); pane-attached bars, scroll edge (3, 7); dimmed items with reasons (8, 15); undo, no toasts (9, 15, 16); Touch ID (15).

## Wireframes
Main: Portfolio at launch, Live.
```
+-----------------------------------------------------------------------------------------+
|ooo [|] Portfolio  (<|11:42:08 ET|..Pre..|##Reg#^|Aft|>) (*Live) (bell|[]) (Search)      |
| Keel   +--------------------------------------------------------------------------------+
| Portf. | SPX 6,842.10 +1.12%  NDX 21,604.55 +1.46%  RUT 2,391.08 -0.21%  VIX 14.20 +3.1% |
| Trade  | [ Net Liquidation 248,840.30 ] Day +1,809.90  Unreal +23,104  Excess 122,059 [==]|
| Charts | [Positions 8 | Orders 4 | Filled 6 | Cancelled 1]        Stocks|Options  Columns |
| Notif 3|  Symbol                Qty     Last    Chg %    Day P&L    Unreal.   Mkt Value |
| Days   |  NVDA [Sell stp 172]   600   184.35  +3.34%  +3,570.00  +4,890.00  110,610.00 |
| Live   |  AAPL                  300   221.26  -2.10%  -1,422.00  +2,028.00   66,378.00 |
| Thu 10-|  MSFT                  120   451.55  +0.82%    +441.60  +2,574.00   54,186.00 |
| Wed 9 +|  META [Buy 20 @596]     40   602.78  +1.05%    +250.40    +591.20   24,111.20 |
+--------+--------------------------------------------------------------------------------+
```
Other: Trade at Tue 8 Dec 10:30, timeline open, draft kept.
```
+-----------------------------------------------------------------------------------------+
|ooo [|] Trade (<|Tue 8 Dec 10:30|..Pre..|#^#Reg##|Aft|>) [Return to Live] (bell|[]) (Srch)|
| Keel   | SPX 6,790.44 -0.31%  NDX 21,388.10 -0.52%   as of 10:30 |[Pos|Book|Moment]     |
| Portf. | Viewing Tue 8 Dec 10:30 ET. Read-only. Fills from IB. [Live]| This Moment         |
| Trade  | 20:00 Mon |E| Pre-market    | Regular  ^      | After | 20 | 10:24 Bought 100 NVDA|
| Charts | P&L  ____/\___/\__     Fills ^100 NVDA  v50 AAPL       | 10:31 Stop modified  |
| Days   | Orders o x   News N N   Alerts !                        | 10:33 News: NVDA ... |
| Live   +-------------+-------------------------------------------+ -------------------- |
| Tue 8 +| My|Semis|+3 | NVDA 181.02 @10:30 Regular [Buy][Sell] off| Ticket (draft, grey) |
|        | NVDA 181.02 | candles ,-.  ,     |/////////////////////| Buy 88 AMZN 217.63   |
|        | AAPL 224.10 |   `-'`-' 181.02    |// after 10:30 //////| Trading is off while |
|        | MSFT 449.30 | - - Stop 172.00 x600|////////////////////| viewing Tue 10:30.   |
+--------+-------------+-------------------------------------------+----------------------+
```

## Risks
- Four glass groups and a 464 px custom control: below ~1280 px the scrubber must collapse to a date button; specify and draw it.
- Reconstructing past Portfolio (fills, splits, expiries, cash) is error-prone; every figure needs a source line.
- Past chains are mostly empty or costly in IB requests.
- Past watchlist prices cost one history request per symbol; big lists wait.
- All mock data must come from one shared "moment" model, or pages will contradict each other.
- Esc returning to Live may surprise; the band must say so.
