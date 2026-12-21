# Peek
Space shows anything. Return opens it. Esc puts it back.

## Organizing idea
Every row (position, symbol, order, fill, option contract, notification, past day) can be previewed in place: Space opens a Quick Look panel with its chart, facts and actions, arrows walk the list under it, Return opens it fully. Lists change view (List, Gallery, Grid) like a Finder folder. A trader mostly checks and sometimes acts; checking becomes free.

## Why it is new
Closest: "Rows" (Space expands a row) and "Columns" (Finder drill-down). Rows pushes the table apart, Columns replaces where you are; Peek never moves the page: a floating panel follows the selection, and a list and a Charts set become one object in three views. Neighbours: harbor's inspector shows the selection always (here it is only the ticket); start drills into pages; navigator's sidebar holds object tabs (here places).

## Shell (1440 x 876 window under the 24 px menu bar)
- Sidebar: edge-to-edge glass, x 0-212, window controls on top. Rows: Portfolio (badge: working orders), Trade, Charts (Cmd-1/2/3), Notifications (unread). Section Lists: All, Held, Mine, Macro, Semis, Index ETFs (double-click renames, drag reorders, right-click Rename / Move Up / Move Down / Manage Lists... / Delete List...). Section IB Scanners: Top % Gainers, Most Active, Hot by Volume. Lists are Charts sets.
- Toolbar (52 px, no bar): title at x 232 with bare subtitle "U...4821 PAPER . Regular, closes 16:00 ET". Centre: view-mode control, icon segments List | Gallery | Grid (112 px), then [Quick Look (eye) | Arrange pull-down]. Trailing: [Notifications (badge) | Inspector], search field (Cmd-K, 208 px). No primary button.
- Market strip: 28 px, y 52-80, every page. Path bar: 24 px, y 852-876, read-only ("Portfolio > Positions > NVDA" left, "41 of 100 data lines" right).
- Inspector: trailing glass x 1160-1440, hidden until a ticket or What If opens; tabs Ticket | What If.
- Portfolio (launch): account tiles y 80-176 (hero Net liq 300 px; Day P&L, Unrealized, Realized today, Excess liquidity with level bar, Buying power; small figures under them); tab view Positions | Orders | Filled | Cancelled, Stocks / Options, Columns... at y 186; table from y 222. Working orders as chips beside symbols.
- Trade: list column x 212-436 (header pop-up names the list; Symbol, Last, Chg %; 184 px with the inspector open); chart header 44 px (last, change, session chip, "Held 600 @ 176.20", Buy, Sell, Options, intervals), chart y 124-600, replay timeline y 600-680 (collapses to 28), tab view Book | Time and Sales | News | Facts | Activity y 680-852.
- Charts: a list in Grid (Cmd-3 opens the last set). Pane bar y 80-112: name, 9/16, intervals for all, Sync, Add Symbol (A), Pop Out; the approved grid with Lens below.
- Option chain: content page, chain x 212-1050, builder beside it. Notifications: list x 212-640, reading pane right, as approved.

## Menu bar additions
- View: as List / Gallery / Grid (Opt-Cmd-1/2/3); Quick Look "NVDA" (Space, Cmd-Y); Show Peek Buttons; Follow Selection; Arrange By >; Show Inspector (Opt-Cmd-I); Hide Path Bar; Hide List Column.
- Trade: Buy (B); Sell (S); Close Position... (C); Add Stop and Target...; Modify Order (M); Cancel Order... (Cmd-Delete); Option Chain (O); Open (Return); Replay This Moment (R); Review Order... (Cmd-Return).

## Glass map
Glass: sidebar, toolbar groups, inspector, menus, popovers, alerts. The Quick Look panel is a standard panel window (system title bar, opaque body). Opaque: strip, tiles, tables, Gallery, list column, charts, timeline, chain, path bar, sheet. Rows and tiles pass under the toolbar only while scrolling (uniform backing with the pinned header); no floating chart cluster.

## Signature interactions
1. Space peeks the selected row. Problem: checking a chart, stop or news means leaving Portfolio. Panel 640 x 540, default x 752-1392, y 100 (draggable, remembered), grows from the row in 180 ms. Title bar: close, "NVDA . Position", "3 of 8", Open in Trade. Body: header (last, change, session chip), action row (bordered buttons), chart 248 px (1D 5m, session bands, avg and order lines; 1D / 5D / 1M), facts; tabs Overview | Book | News (Tab cycles). Discoverable: toolbar eye, an eye button on the selected row, View menu, right-click > Quick Look. Nothing in it sends.
2. Walk with the panel open. Problem: reviewing eight positions is eight trips. Up / Down (Left / Right in Gallery) move the selection; the panel cross-fades in 120 ms and never covers the Symbol column.
3. One panel, every kind. Position: qty, avg, unrealized, day P&L, % of net liq, attached orders as chips (stop and target linked), "If stopped: -4,890.00"; Add, Reduce, Close..., Add Stop and Target..., Options. Symbol: 52-week bar, volume vs average, IV vs HV, ex-dividend, earnings (est.), shortable; Buy, Sell, Alert..., Options. Working order: "Sell 600 NVDA stop 172.00, GTC, Regular hours", "Working . held at IB until 172.00 trades", distance, history; Modify, Cancel Order... Fill: time, price, venue, commission, realized P&L, trade date, "from IB, last 7 days" or "IB statement", the day's chart; Replay This Moment, Buy Again. Option contract: bid / ask, IV, Greeks, OI, days left, breakeven, payoff; Buy, Sell, Add to Strategy, Open Chain. Notification: the reading view, its fix button, Mark Read (U). Past day: P&L, fills, commission, P&L curve, headlines; Replay This Day.
4. Peek hands over to the ticket. Problem: deciding and ordering should not be two places. B, S, C or M (or the button) opens the inspector ticket prefilled (Close: full qty, limit at bid, "the stop 172.00 x600 will be cancelled"). The panel stays, titled "NVDA . Ticket", pinned to the draft: its chart carries entry, stop and target lines to drag. Arrows still move the selection; Follow Selection resumes. On Trade the main chart takes the lines and the panel closes.
5. One list, three views. Problem: tables hide shapes, grids hide numbers. Gallery: 228 x 150 tiles (symbol, last, signed change, day line, held dot, bell); Positions add qty, unrealized, avg and stop lines, grouped by underlying; Orders show "1.1% away"; Filled shows one tile per trade date. Grid is the approved Charts page of the same list (Held for Positions; dimmed, with its reason, for orders and fills). Arrange works in all three.
6. Peek several. Cmd-click rows, Space: "3 items", an index at left, day lines rebased to %, combined P&L (NVDA stock plus options).
7. Time is peekable. Space on a fill, day tile or calendar cell previews that moment while live; R or Return replays it on Trade (Buy / Sell grey, "Replaying Tue Dec 8", Back to Today).

Keys: Space toggles the panel except with focus on chart or timeline (play / pause; the eye still peeks). Return opens fully (symbol: Trade; order: Orders, row selected; notification: its target; day: replay). Esc closes the panel, then the ticket (kept as "Draft", with Discard).

## Trading hours
- Ticket: pop-up "Trading hours", four rows with IBKR's caption and the next window from contract hours: Regular hours (09:30 - 16:00), Extended hours (21:00 prev. day - 20:00, pauses 20:00 - 21:00), Early + Day (20:00 prev. day - 20:00), Early (20:00 - 21:00). Under it a 248 x 12 coverage bar of the 20:00-to-20:00 trade date (Early | Pre-market | Regular | After market; covered segments in the accent; a "now" tick) and a status line ("Working now until 20:00 ET"). Inert rows stay dimmed with their sentence ("The Early session takes limit orders only."); an invalidated choice returns to Regular hours with the reason under it. Options: read-only "Regular hours only, 09:30 - 16:00 ET".
- A working order's peek shows the bar read-only: "Trading hours cannot be changed on a working order. Cancel and re-enter it."
- Quote session: a chip in the panel header, Trade header and Gallery tiles ("Pre-market", "Early" with venue EARLY, "Closed, opens Sun 18:00"); the subtitle adds a countdown and the trade date when it differs.

## The three critical moments
(a) Against you. At launch NVDA's chip reads "Stop 172.00 . 1.1% away", the bell is red. Down to NVDA, Space: price nearing the stop line, "If stopped: -4,890.00". Tighten: click the stop chip, M; drag the panel's stop line to 176.50 or type it; Return, review sheet, Confirm once armed. Or C, tick "cancels the stop", Return, Confirm. Portfolio never left.
(b) Planned trade. Cmd-K "amzn", Space peeks the result, B. Risk $ 500, Entry 217.63, Stop 212.00, Target 228.00 (bracket, one cancels the other), Regular hours: "= 88 shares, risk 495.44, 1.8 R", IB preview; lines on the panel chart. Cmd-Return, Confirm; the panel reads "Working . held at IB".
(c) 10:30 or last Tuesday. Filled, select the 10:31 fill, Space: the day's chart with the fill and account P&L then; R replays at 10:31. Last Tuesday: Filled as Gallery, Left to Tue Dec 8, Space, Return replays.

## IB-backed data and where it lives
- Panel: `reqMktData` 165 / 456 / 236 / 106, IV / HV history, `reqContractDetails`; Book `reqMktDepth` + `reqTickByTickData` (a level click fills the ticket price); News `reqHistoricalNews`.
- `orderStatus` (Cancelling: may still fill), `reqExecutions` 7 days, older "IB statement", cancels "recorded by Keel", "placed outside Keel".
- Ticket: `whatIf` preview; TRAIL, bracket + OCA, TIF, Adaptive, condition under "More from IB". Sidebar scanners `reqScannerSubscription`; Gallery counts lines ("12 live, 4 paused"); volume at price, VWAP on Trade; margin outlook behind Excess liquidity.

## Lock screen
"Closed peek." Deep petrol-teal backdrop (radial light from the top falling to near black, fine grain) with a faint perspective field of empty tile outlines at 4%: an empty Gallery. Centred, one opaque card 520 x 300, lighter teal-graphite, hairline, long soft shadow: a Quick Look panel holding only the clock "09:41", SF Pro Display semibold 104 pt tabular, colon on the window's centre line (y 438). 32 px below, the only glass: a 44 px capsule "Unlock with Touch ID" (fingerprint); under it "Use PIN", which morphs the capsule into six PIN cells (wrong PIN: they shake; a fade under Reduce Motion). Unlock: the card expands to the window in 240 ms, as Return opens a peek. No date, account, connection or figures.

## Friendliness
Looking costs one key and no navigation; every kind of row answers Space, arrows, Return, Esc the same way, with the same actions in panel, context menu and Trade menu; acting starts with the chart still in view.

## Apple patterns used
Sidebar of places (4); view segments in the toolbar (3, 6); Quick Look panel following the selection (5); modeless selection, context menus (7, 8); ticket inspector, review sheet, Cancel Order / Keep Order alert (5, 9); secondary-only bottom bar (2); no toasts, undo (9, 15); Touch ID named (15).

## Wireframes
Main: Portfolio, NVDA peeked ([o] = peek button).
```
+-----------+----------------------------------------------------------------------------+
| ooo [|]   | Positions  [=|#|##] (eye|Arrange)                (bell 3|[]) (Search)    |
| Portfolio | SPX 6,842.10 +1.12%  NDX 21,604.55 +1.46%  RUT  VIX  US10Y          Edit |
| Trade     | [Net liq 248,840.30] Day +1,809.90  Unreal +27,410  Excess [===.]        |
| Charts    | [Positions 8|Orders 4|Filled|Cancelled] +---------------------------------+|
| Lists     |  AAPL          300 221.26            | x NVDA . Position  3/8  Open...||
|  Held     |  MSFT          120 451.55            | 184.35 +3.34% Regular 600@176.20||
|  Semis    | >NVDA [Stop 172.00] 600 [o]          | [Add][Reduce][Close..][Options] ||
| Scanners  |  META           40 602.78            | ._,-'`-.,  - - - Stop 172.00    ||
|  Top Gain |  SPY           200 613.30            | If stopped -4,890  14% net liq  ||
|           | Portfolio > Positions > NVDA         +---------------------------------+|
+-----------+----------------------------------------------------------------------------+
```
Other: Positions as Gallery after B in the peek.
```
+-----------+-----------------------------------------------------+------------------+
| ooo [|]   | Positions [=|#|##] (eye|Arr)    (bell|[]) (Search)  | [Ticket|What If] |
| Portfolio | +--------+ +--------+ +--------------------+        | Buy NVDA  Draft  |
| Trade     | |NVDA 600| |AAPL 300| | x NVDA . Ticket    |        | Qty 100 [sh v]   |
| Charts    | |+4,890  | |+2,028  | | entry - - 184.40   |        | Stop 176.50      |
| Lists     | | ~/\_/~ | | ~~\_/~ | | stop  - - 176.50   |        | Trading hours    |
|  Held     | +--------+ +--------+ | [Follow Selection] |        | [Regular hours v]|
|           |                       +--------------------+        | [=|##|=]  now ^  |
|           | Portfolio > Positions > NVDA > Buy draft            | [Review...]      |
+-----------+-----------------------------------------------------+------------------+
```

## Risks
- Space collides with replay play / pause and type-to-select; focus rules must be exact and visible.
- The panel covers the P&L columns while walking; it must keep clear of the selected row.
- Seven panel layouts, multi-peek and the ticket hand-over are a lot of board state.
- A 50-row scanner in Gallery strains the 100-line budget; off-screen tiles pause and say so.
- Trade with list column and inspector leaves about 700 px of chart.
