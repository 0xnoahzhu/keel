# Harbor
The plain macOS 27 trading window: quotes on the left, your work in the middle, details and the ticket on the right.

## Organizing idea
Three panes, one job each, identical on every page: the glass sidebar is the live watchlist (as in Stocks), the content is the page chosen in the toolbar tabs, the glass inspector shows the selection and becomes the ticket.

## Why it is new
Closest: V-Sidebar (pages, bell and lock in the sidebar, account totals in a bottom status bar, inspector on Trade only). Harbor: pages in toolbar tabs, nothing at the bottom, account as tiles, one inspector on every page owning the draft ticket. It is the reference: Navigator adds sidebar and inspector tabs, Sentence drops the inspector, Pencil the sidebar, Transport moves time into the toolbar.

## Shell (window 1440 x 876; y from the window top)
- Toolbar zone y 0-52, no bar. Over the sidebar: window controls x 20, sidebar toggle x 84-116. Bare title x 316: page name 15 semibold, under it 11 px "U...4821 PAPER . Regular hours, closes 4:00 PM ET" (PAPER outlined). Centre: tabs-role Portfolio | Trade | Charts x 606-834 (Cmd-1/2/3). Trailing: glass group [bell, badged | Inspector toggle] x 1004-1084; prominent "New Order" x 1096-1196; search x 1208-1424 (Cmd-K: symbols and typed orders with parse preview; Return only opens review).
- Sidebar x 0-300 (240-400), y 0-876, glass. "Add Symbol" search y 56-84. Column strip y 88-106, 11 px: Symbol | Last | Chg | Chg % (sort, drag, resize as approved; under 280 px Chg drops out). Collapsible sections: Market (SPX, NDX, RUT, VIX, US10Y; outside regular hours SPY, QQQ, IWM stand in), Held (auto), My grid, Macro, Semis, Index ETFs, then IB scanner sections (Top % Gainers, Most Active, Hot by Volume; collapsed, rank shown). All (auto) hidden until shown. Rows 28 px: held dot x 12, symbol x 22-86 semibold, Last x 90-162, Chg x 166-222, Chg % x 226-288, 13 px tabular, signed. Nothing at the sidebar bottom.
- Inspector x 1160-1440 (260-420), glass, content from y 60. Shown per page (Portfolio, Trade; hidden on Charts); always while a ticket is open.
- Content x 300-1160 (860; 1140 without inspector), opaque.
- Portfolio: tiles y 60-164 (radius 12, gap 8): hero Net Liquidation x 316-548 (28 px figure, "Day +1,809.90" under it), Day P&L 104, Unrealized 104, Realized Today 100, Excess Liquidity 148 (capacity bar for the cushion plus a word), Buying Power 100. Line y 170-186, 11 px: the secondary account figures, hover explanations. Tab view edge y 200: Positions | Orders | Filled | Cancelled; trailing Stocks | Options | All, Columns..., What If.... Table y 232-876; working orders as chips by the symbol; hover Add / Reduce / Close / Options.
- Trade: quote header y 52-108 (symbol, last, session tag, Buy, Sell, Alert..., tabs Chart | Options). Chart bar y 108-140 (intervals, overlays, Measure, Patterns). Chart y 140-508. Replay timeline y 508-572 (28 collapsed, Shift-Cmd-R). Detail tab view y 572-876: Book | News | Facts | Activity, divider draggable.
- Option chain = Trade with Options: expirations y 108-148; chain y 148-556 (approved chain; Bid, Ask, Delta, OI, Volume); payoff and nine figures y 556-876. Inspector = strategy ticket (legs, templates, net price, Review).
- Charts: pane bar y 52-92 (set = selected sidebar section, 9/16, Add Symbol, intervals, Sync, Arrange, Lens, Pop Out); grid y 92-876.
- Notifications (Shift-Cmd-N, See All): content = categories 200 | list 340 | detail; inspector hidden. Bell popover 380 x 520. Settings: Keel menu (Cmd-,).

## Menu bar additions
- View: Portfolio / Trade / Charts (Cmd-1/2/3); Notifications (Shift-Cmd-N); Show Sidebar (Ctrl-Cmd-S); Show Inspector (Opt-Cmd-I); Sidebar Columns >; Chart / Option Chain (Shift-Cmd-O); Show Replay Timeline (Shift-Cmd-R); Show Detail Tabs (Opt-Cmd-B); Appearance >.
- Trade: Buy... (B); Sell... (S); New Order... (Opt-Cmd-N); Resume Draft >; Discard Draft; Review Order... (Cmd-Return); Add Stop and Target...; Modify Order...; Cancel Order... (Cmd-Delete); Cancel All Orders...; Close Position...; Set Alert...; Previous Day (Opt-Left); Next Day (Opt-Right); Go to Date... (Opt-Cmd-G); Back to Live (Opt-Cmd-L).

## Glass map
- Glass: sidebar, inspector, toolbar groups (sidebar toggle; tabs; [bell | inspector]; tinted New Order; search), menus, popovers, alerts. On sidebar and inspector: fills, vibrant labels, bordered controls.
- Opaque: all content, the sheet, the lock backdrop.
- Beneath glass: only table and chain rows, while scrolling, under the uniform toolbar backing. No floating chart cluster.

## Signature interactions
1. One watchlist, every page. Problem: lists on one page force page hops. Click: Trade shows it, Portfolio selects its position, Charts lenses its tile; arrows walk; double-click opens Trade; right-click Open in Charts, Option Chain, Set Alert, Move to, Remove (inline Undo), all also in the menus.
2. Select to read, B to act. Problem: ticket and position compete for space. The inspector shows the selection (position, its orders, spark, facts); B, S, New Order or a hover button turns it into the ticket in place. Esc backs out.
3. The draft stays. Problem: half-filled tickets vanish. Selecting another symbol or page parks it: the inspector shows the new selection under a pinned row "Draft . Buy 100 NVDA limit 184.00 [Resume] [Discard]", the sidebar row shows D, Trade > Resume Draft lists drafts. Survives relaunch.
4. Lines are fields. Problem: typing prices while watching the chart. Entry, stop, target are dashed lines with draggable labels (grip, open hand); fields follow, the band shades. A working order's line moves to a pending price and asks Modify... before anything is sent.
5. Book under the chart. Problem: depth and prints live elsewhere. Book: 10-level ladder beside time and sales; with a ticket open a level click sets the limit. Facts: 52-week bar, volume, dividend, borrow, IV vs HV. News. Activity: orders, 7 days of fills, alerts.
6. The hero explains itself. Problem: margin words are opaque. Click a tile: the inspector shows Account: figure, plain sentence, margin outlook (now / next change / after expirations), cushion, SMA, day trades left. What If... turns the inspector into stress tests; tiles show "-> scenario".
7. Sections are sets. Problem: duplicated lists. On Charts the selected section is the grid; renaming or reordering changes both; a scanner section opens as a set ("12 live, 4 paused").

## Trading hours
- Ticket pop-up "Trading hours": Regular hours (RTH only), Extended hours (Outside RTH), Early + Day, Early; each row shows its next window from contract hours ("Sun 21:00 - Mon 20:00 ET"). Time in Force is a separate pop-up.
- Under it a 240 x 10 coverage bar, 20:00 to 20:00, segments Early | Pre-market | Regular | After market; covered ones filled in the accent, others outlined, the Extended pause hatched; a "now" tick. Status: "Starts 09:30 ET Mon".
- Inert rows stay dimmed with their sentence ("The Early session takes limit orders only."). A type change that invalidates the choice returns it to Regular hours with the reason under the control. Brackets follow IB-SESSIONS 3. Working order: read-only, "Cancel and re-enter it." Options: read-only "Regular hours only, 09:30 - 16:00 ET".
- Quote session: header tag "Pre-market . trade date Tue 15 Dec . opens in 11 h 20 min"; Early hour "Early . venue EARLY . limit only" or "No Early quotes, last 20:00"; sidebar rows add PM, AH or E (10 px) after Last; chart session bands, day line at 20:00.

## The three critical moments
(a) NVDA falls -2.4% in sidebar and table; the bell badges "Stop 1.1% away". Click the position: inspector shows "Sell stop 172.00 x600, Working". Tighten: drag the stop line to 176.50 or Modify... and type it; Review; Confirm arms after 0.6 s; Return. Close: hover Close, sheet says "cancels the stop 172.00", tick, Return.
(b) Cmd-K "amzn" Return. B: ticket, Limit at ask 217.63; unit Risk $ 500 -> "= 88 shares"; Stop 212, Target 228 (bracket, one cancels the other); Regular hours. Footer: impact, 1.8 R, IB preview. Cmd-Return: the review sheet; Return.
(c) Click 10:30 on the timeline (or type it in Cmd-K): "Replaying Mon 14 Dec, 10:30", Buy and Sell dim with the reason, inspector shows This Moment (fills, orders, headlines near the playhead) above the position as it was. Last Tuesday: Opt-Left, the calendar popover, or double-click a fill. Back to Live: Opt-Cmd-L.

## IB-backed data and where it lives
- Sidebar: `reqMktData` for visible rows; scanners `reqScannerSubscription`; halt tick 49; earnings (est.) and ex-dividend chips.
- Tiles, Account: `reqAccountSummary` (Cushion, LookAhead*, SMA, DayTradesRemaining), `reqPnL`.
- Book: `reqMktDepth` ("1 of 3 books", Level 2 missing state), `reqTickByTickData`. Facts: ticks 165, 456, 236, IV / HV history, `reqContractDetails`. News: `reqHistoricalNews`; bulletins in the bell.
- Chart: Volume at Price (IB) `reqHistogramData`, VWAP, fill markers `execDetails`.
- Ticket: More from IB (trail, bracket, TIF, Adaptive, condition); `whatIf` preview; quoted rejects.
- Filled: `reqExecutions` 7 days, older "IB statement"; Cancelled "recorded by Keel". Data budget in Settings.

## Lock screen
- Composition: one opaque full-window backdrop; sidebar, toolbar items and inspector go, the window controls stay. A harbour at dusk: a deep petrol sky deepening to ink, a hairline horizon on the window's centre line, below it darker water in three soft bands for depth.
- Clock: "09:41", 128 px semibold, tabular, mint-white, colon on the horizon (y 438), an 8% blurred reflection in the water. Nothing else.
- Unlock: 96 px below the horizon one glass capsule 280 x 44, Touch ID glyph and "Unlock with Touch ID"; under it text button "Use PIN", which morphs the capsule into six slots; a wrong PIN shakes once and clears.
- Transition: the horizon sinks, the backdrop fades down (240 ms), the restored window materialises. Reduce Motion: cross-fade. Keel > Lock Keel (Cmd-L).

## Friendliness
Quotes, details and ticket never cover each other; same three places on every page; drafts survive visibly; tiles explain themselves; each row action is in context menu, menu bar and inspector.

## Apple patterns used
Edge-to-edge sidebar with adding search (4); inspector (5); tabs role, tab views (6); three groups, one prominent action, bare status, badge (3); opaque tables, capacity bar (1, 7); sheet, popovers (8, 9); undo, commit for drags (15); empty bottom edge (2, 16).

## Wireframes
Main: Portfolio at launch.
```
+-------------------------+-----------------------------------------------------------------+
| ooo (|)                 | Portfolio     [Portfolio|Trade|Charts] (bell|[]) [New Order] (Q)|
| (Add Symbol          )  | U..4821 PAPER . Regular                        +----------------+
| Symbol  Last  Chg  Chg% | +-----------+ +-----+ +-----+ +----+ +--------+ +----+| Account       |
| v Market                | |Net Liq    | |Day  | |Unrl | |Rlzd| |Excess  | |BP  || Excess liq    |
|  SPX 6,842  +75  +1.12% | |248,840.30 | |+1.8k| |+33k | |+412| |122,059 | |488k|| 122,059       |
| v Held                  | +-----------+ +-----+ +-----+ +----+ |[===-]49| +----+| Cushion 49%   |
| . NVDA 184.35 +5.96 +3.3| cash -12,400 margin loan . stocks . options . lev 1.4  | outlook: now /|
| . AAPL 221.26 -4.70 -2.1|  [Positions 8|Orders 4|Filled|Cancelled]  All Columns  | next / expiry |
| v Semis                 | Symbol              Qty   Last   Chg%  Unreal.       | Day trades 3  |
|   AMD  141.12 +4.40 +3.2| NVDA [Sell stp 172] 600 184.35 +3.34% +4,890       | IB as of 1:50 |
| > Top % Gainers (IB)    | AAPL                300 221.26 -2.10% +2,028       | [What If...]  |
+-------------------------+----------------------------------------------------+---------------+
```
Other: Trade, ticket open, stop line dragged.
```
+-------------------------+-----------------------------------------------------------------+
| ooo (|)                 | Trade         [Portfolio|Trade|Charts] (bell|[]) [New Order] (Q)|
| (Add Symbol          )  | NVDA 184.35 +3.34% Regular [Buy][Sell] [Chart|Options]+---------+
| v Held                  | 1m 5m 15m 1h 1D v  MA  VWAP  Vol@Price          | Buy NVDA      |
| D NVDA 184.35 +5.96 +3.3|   candles (rising hollow)    ,-.   184.35       | Qty Risk$ 500 |
| . AAPL 221.26 -4.70 -2.1| - - Entry 184.00 [=] - - - - - - - - - -        |  = 54 shares  |
| v Semis                 | - - Stop 176.50 [=]  (band shaded)              | Limit 184.00  |
|   AMD  141.12 +4.40 +3.2| < Mon 14 Dec >  E|Pre-market|Regular|AH   Live   | Hours Regular v|
|                         | [Book | News | Facts | Activity]                | [..|##|..] now|
|                         | 184.36 x400 | 184.35 x300 11:02:14 ARCA         | [Review...]   |
+-------------------------+-------------------------------------------------+---------------+
```

## Risks
- 860 px of content between two panes: Portfolio fits about eight columns; the chain must trim columns or hide the inspector.
- Four quote columns on 300 px of glass: check at the clearest glass and in light mode; Chg may need to be off by default.
- Parking the ticket as a draft when selection changes must be unmistakable, or the ticket seems lost.
- Its value is polish across three panes, four pages and replay: a large board.
