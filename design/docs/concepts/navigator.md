# Navigator
Index on the left, one place in the middle, its details on the right. Every place has a path.

## Organizing idea
An IDE's logic, kept calm: the glass sidebar holds four indexes (Positions, Lists, Orders, Alerts), so book and working orders are one click away on every page; the editor shows one place named by a jump bar path (Account > Trade > NVDA > Jan 16 200 C) whose levels are sibling menus; the inspector shows the selection in tabs (Ticket, Info, Depth, News). The editor can split; a past day is a path level, so replay is a place, not a mode.

## Why it is new
Closest: "Sidebar" (its sidebar was destinations; here four indexes that never change the editor by themselves), "Split" (two fixed panes with page switchers; here one editor until asked, each with a path), "Columns" (drilled right; here the path is one 28 px row).
Neighbours: Harbor's sidebar is always the watchlist; Start Page has one address and history (here a path per editor, an activity viewer in the centre); Transport sets one moment for the window (here each editor has its day); Peek floats Quick Look (here a fixed inspector).

## Shell (1440 x 876 window under the 24 px menu bar)
- Sidebar x 0-260, full height, glass. y 56-84 tabs-role control: four 58 px icon segments with counts (8, 6, 4, 2; red when something needs action). y 92-120 Filter field. y 128-852 the index, 28 px rows, two levels. y 852-876 a bare caption ("8 positions, 4 working").
- Toolbar (no bar): Back / Forward group x 276-352 (focused editor). Title bare x 368-540: place over "U...4821 PAPER" (LIVE in accent). Centre x 540-900: the activity viewer, a 360 x 36 glass capsule button: session ("Regular, closes 16:00 ET"), latest event ("Filled: Sell 200 AMD at 141.10, 1:52 PM") and a 2 px trade-date bar (20:00 to 20:00, sessions, now tick). Trailing: group [Split Editor | Inspector | Notifications + badge] x 1066-1180; search x 1192-1424 (Cmd-K). No prominent button.
- Market strip x 260-1160, y 52-80, opaque, across both editors (indexes; SPY QQQ IWM outside regular hours).
- Jump bar y 80-108 atop each editor, opaque pane bar; trailing: day chip ("Live" / "Fri Dec 4"), and when split a link toggle and Close. Focused editor: 2 px accent underline.
- Editor x 260-1160, y 108-876 (900 x 768). Split 450 / 450, minimum 360 (chain 520).
- Inspector x 1160-1440, y 52-876, glass; y 60-88 tabs-role Ticket | Info | Depth | News. Opt-Cmd-I hides it.
- Portfolio (Cmd-1, launch): tiles y 120-212 (hero Net liquidation 300 x 92; Day P&L, Unrealized, Excess liquidity with bar, Buying power 138 x 92); tab view Positions | Orders | Filled | Cancelled y 244-272; table to 876. What If opens as the second editor.
- Symbol editor (Trade, Cmd-2): chart bar y 108-144 (quote, session tag, Buy, Sell, Options, intervals); replay timeline y 144-188 (Shift-Cmd-R folds it); chart to 876.
- Charts (Cmd-3): set bar y 108-140 (intervals, Sync, Lens, Add Symbol 9/16, Pop Out); the set is a path level; grid to 876.
- Option chain: header y 108-156 (IV, IV rank, expected move), expiry chips y 156-188, chain; with legs the builder (legs, payoff, nine figures) takes y 528-876. The combo order is the Ticket.
- Notifications (Shift-Cmd-N): the Alerts navigator is the first column; list x 260-600, reader x 600-1160. Depth and Tape: ladder beside prints.

## Menu bar additions
- View: Navigators > Positions / Lists / Orders / Alerts (Ctrl-Cmd-1 to 4); Hide Navigator (Ctrl-Cmd-S); Inspector > Ticket / Info / Depth / News (Opt-Cmd-1 to 4); Hide Inspector (Opt-Cmd-I); Split Editor Right (Ctrl-Cmd-T); Split With >; Close Editor (Shift-Cmd-W); Focus Other Editor (Opt-Cmd-`); Link Editors. Back / Forward (Cmd-[ / ]); Cmd-1/2/3 act on the focused editor; Jump to Path Level... (Ctrl-Cmd-J); Next / Previous in Level (Ctrl-Cmd-Down / Up); Previous / Next Day (Opt-Left / Right); Back to Live (Opt-Cmd-L).
- Trade: Buy (B), Sell (S), Open in Other Editor (Opt-Return), Reveal in Navigator (Shift-Cmd-J), Review Order (Cmd-Return), Add Stop and Target..., Modify Order..., Cancel Order..., Discard Draft.

## Glass map
- Glass: sidebar with tabs control and filter; toolbar groups (Back / Forward, activity viewer, trailing group, search); inspector with tabs control; jump bar menus, context menus, popovers (bell, activity log), alerts.
- Opaque: strip, jump bars, pane bars, tiles, tables, charts, chain, timeline, review sheet.
- Beneath glass: rows pass under the toolbar only while scrolling (uniform backing joined to the pinned header); navigator rows under its pinned tabs and filter. No floating cluster.

## Signature interactions
1. Four indexes. Problem: on a chart you lose the book. Positions: underlyings with qty and P&L; children the stock, options (Jan 16 200 C +5), working orders (Sell stop 172.00 x600 W, warning mark within 2%, "No stop" in grey). Lists: each list and "IB Scanners" with rank. Orders: Drafts, Working (Partial 150/400, "resumes 21:00", "placed outside Keel"), Filled by trade date for 7 days, Cancelled. Alerts: Needs action, price alerts with distance, risk, notifications. Click selects (inspector follows); double-click opens; right-click: Open in Other Editor, Buy, Sell, Option Chain, Set Alert, Move to List (all in the menu bar too).
2. The jump bar. Problem: NVDA's chain to AMD's chain is three steps. Each level is a sibling menu with live figures: Account, area (Portfolio, Trade, Charts, Notifications), symbol (current list or positions, type to filter), view (Chart, Option Chain > expiry > contract, Depth and Tape), day (Live, 7 trade dates with P&L, Calendar...). A new sibling keeps the levels below: AMD stays on "Option Chain > Jan 16". Ctrl-Cmd-Down walks to the next symbol, same view.
3. Split with. Problem: chart and chain, or chart and tape, belong side by side. Split Editor or Opt-click any row opens the second editor; Split With offers the sensible pairs. Same-symbol pairs are linked (link icon in both jump bars); two charts start unlinked. A closed editor goes onto Back.
4. Inspector follows selection. Problem: a ticket that forgets or covers the chart. B / S opens Ticket for the selection (else the focused editor's symbol) at ask / bid, last quantity; the chart draws entry, stop, target lines to drag; a Depth level click sets the limit. Changing selection keeps it as a Draft in the Orders navigator.
5. A day is a place. Problem: replay should not take the live view. Opt-Left walks the focused editor back a trade date; its chip reads "Fri Dec 4 (replay)", a band "Replaying Dec 4: trading is off. Back to Live", Buy and Sell greyed. Split: live beside last Tuesday. A Filled day opens its replay.
6. The activity viewer. Problem: what just happened, without toasts. Click: the trade date's event log, each line opening its row. A reject turns line 2 red with a sign until opened; the bell keeps the count.

## Trading hours
- Stock ticket: "Trading hours" pop-up: Regular hours, Extended hours, Early + Day, Early, each with IB's caption and its next window from contract hours ("Sun 21:00 - Mon 20:00 ET"). Under it a 248 x 10 coverage bar of the trade date (four sessions, covered ones in accent, now tick) and "Working now until 20:00 ET" or "Starts 09:30 ET Mon". Inert rows stay dimmed with their sentence on a second line; an invalidated choice returns to Regular hours with the reason under the bar. Working order: read-only. Options: "Regular hours only, 09:30 - 16:00 ET".
- The same bar, 2 px, is in the activity viewer: the ticket's bar reads as "this order against today".
- Quote session: a tag after the price in rows and the chart bar ("Pre", "After", "Early" with venue EARLY, "Paused, reopens 21:00", "Closed"); chart bands; day separator at 20:00 with the trade date.

## The three critical moments
(a) Against you. Positions tab shows a red 1; NVDA's "Sell stop 172.00 x600, 1.1% away" has a warning mark. Double-click it: Ticket in Modify; 176.5 (or drag the line), Cmd-Return, Return once Confirm arms. Or right-click NVDA > Close...; the sheet ticks "cancels the stop". The editor never changes.
(b) Planned trade. Cmd-K "amzn", Return; B. Unit risk, 500; entry 217.63 (ask); stop 212; target 228 (linked, one cancels the other); Regular hours. "88 shares, risk 495.44, 1.8 R", IB preview after a pause. Cmd-Return, Return.
(c) 10:30 or last Tuesday. Click 10:30 on the timeline. Last Tuesday: day menu "Tue Dec 8" (fills from IB) or Opt-Left; Ctrl-Cmd-T first keeps live beside it.

## IB-backed data and where it lives
- Navigators: `reqPositions`, `reqPnLSingle`, `openOrder` / `orderStatus` (client 0), `reqExecutions` (7 days; older "IB statement"), scanners, Keel alerts ("Keel watches this while it is open").
- Inspector: Ticket `whatIf` preview, More from IB (TRAIL, bracket + OCA, `tif`, Adaptive, conditions "held at IB"); Info ticks 165, 456, 236, IV vs HV, hours, earnings (est.), ex-dividend, margin outlook; Depth `reqMktDepth` + tick-by-tick ("1 of 3 books"); News.
- Editors: VWAP, fill markers, "Volume at price (IB)", chain OI and volume, scanner as a Charts set. Bell: bulletins under "IBKR". Data budget in Settings.

## Lock screen
Deep petrol-teal backdrop with a fine graticule (thin mint meridians and parallels curved as on a globe, fading into a dark vignette). The equator is a hairline on the window's horizontal centre, the central meridian on its vertical centre. Clock "14:32", 96 px regular tabular, colon on their crossing. On the meridian 120 px below: a 64 px round glass Touch ID button; under it "Use PIN" swaps the glyph for six 12 px dots. Nothing else. Unlock: the graticule parts along the meridian like an editor splitting open, 240 ms, onto the restored window; Reduce Motion: fade.

## Friendliness
Book and orders in view on every page; sideways moves are one menu or key; replay and comparison never cost the live view; Back undoes jumps, Drafts keep tickets.

## Apple patterns used (rule sections)
Edge-to-edge sidebar, tabs-role switchers (4, 6); inspector ticket, review sheet (5, 9); toolbar zones, centred status, badge (3); split panes (2); pane bars (3); two-level rows, click selects, double-click opens (4, 7); menus mirrored (8, 15); no toasts (9).

## Wireframes
Main: launch; Portfolio editor, Positions navigator, Info inspector.
```
+----------------+-------------------------------------------------------------------+
|ooo         [|] | (<|>) Portfolio  (Regular, closes 16:00 ET    )  (sp|in|bell3) (Q)|
|[Pos8|Ls6|O4|A2]| U..4821 PAPER    (Filled: Sell 200 AMD 141.10 )                   |
|(Filter)        +-----------------------------------------------------+-------------+
|Net liq 248,840 |SPX 6,842.10 +1.12%  NDX  RUT  VIX  US10Y        Edit|[Tkt|Info|..]|
|v NVDA 600 +4890|Account > Portfolio                            [Live]|NVDA 184.35  |
|   Sell stp 172 |+--------------+ Day P&L  Unreal.   Excess     BP    |Pos 600      |
|   W 1.1% away !|| Net liq      | +1,809   +26,904   122,059   ...    |Stop 172 W ! |
|   Jan16 200C +5|| 248,840.30   |                    [====..]         |52w ===|==   |
|  AAPL 300 +2028|+--------------+ [Positions 8|Orders 4|Filled|Canc]  |IV 41 HV 36  |
|  MSFT 120 +2574| Sym   Qty   Last    Day P&L   Unreal.    Orders     |Ex-div Dec 18|
|  SPY  200 +8400| NVDA  600  184.35   +3,560   +4,890.00  Stp 172 W   |[Buy] [Sell] |
+----------------+-----------------------------------------------------+-------------+
```
Other: NVDA chart beside its linked chain, Ticket open, after hours.
```
+----------------+-------------------------------------------------------------------+
|ooo         [|] | (<|>) NVDA       (After market, ends 20:00 ET )  (sp|in|bell)  (Q)|
|[Pos|Ls|O5|Al]  | U..4821 PAPER    (Working: Buy 88 AMZN 217.63)                    |
|(Filter)        +-----------------------------------------------------+-------------+
|Mine            |SPY 613.30  QQQ 535.33  IWM 241.06               Edit|[Tkt|Info|..]|
| NVDA 184.35 Aft|..>NVDA>Chart  [Live] |..>NVDA>Chain>Jan 16 (lnk)[x] |Buy NVDA     |
| AAPL 221.26 -2%|184.35 +3.34% After   |IV 41 rank 62 EM +-11.80      |Qty 100 sh   |
|Semis           | candles   ,-.        |[Dec18 5d][Jan16 34d][Feb20]  |Lmt 184.10   |
| AMD 141.12 +3% | - - Entry 184.10     | Calls   Strike   Puts        |Stp 176.50   |
|IB Scanners     | - - Stop 176.50      |  6.95    185 -now-  7.10     |Hours        |
| 1 SMCI +12.4%  | ___ Avg 176.20 x600  | +5 W     200     15.90       |[Extended v] |
|Held  All       |                      |                              |[|=====|==]^ |
+----------------+----------------------+------------------------------+-------------+
```

## Risks
- Width: split with the inspector gives 450 px editors; the chain wants 520, so chart-plus-chain often needs the inspector hidden. Grids above 9 tiles get small.
- Four navigators, four inspector tabs and a path can read as an IDE; calm only if the default is one editor, Positions and Info, and the jump bar stays one quiet row.
- Per-editor day and history must agree with one inspector; when split the Ticket names its editor.
- As one board: any two editors, live sibling menus and marks in step with tables and lines are a lot of state.
