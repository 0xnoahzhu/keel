# Pencil
Change a number where it stands. Nothing leaves until you review the change list.

## Organizing idea
Every price and quantity you may change is edited where you read it: a table cell or a chart line. The edit is only pencilled in (the place shows before -> after) and one Changes pane lists every pencilled edit with its effect and IB's preview. Sending is separate: Review, one change at a time, through the standard sheet.
Borrowed logic: a database client's edit-then-commit, source control's change list.: running a book is mostly amending numbers (move a stop, trim 200 shares).

## Why it is new
Closest: "Rows" (a row expands into chart and ticket) and the base's draggable ticket lines. Here nothing expands and no ticket opens: the cells are the ticket, edits from tables and charts collect in one list of diffs, the form is only the detail of a selected change. None of the nineteen stages edits.
Neighbours: Harbor's inspector is one ticket for one symbol; Pencil's holds many drafts. Sentence writes orders as words, Pencil as cells and lines. Transport puts time in the toolbar centre; here replay stays on Trade's timeline. Navigator, Start and Peek reorganise finding (tabbed sidebar, history, Space previews); Pencil reorganises changing, with no sidebar, history or preview.

## Shell (1440 x 876 window under the 24 px menu bar)
- No sidebar. Toolbar (y 0-52, no bar): window controls; bare title and status "U...4821 PAPER · Regular, closes 16:00 ET"; centred tabs-role control Portfolio | Trade | Charts (Cmd-1/2/3); trailing glass group [bell | Changes, badged with the pending count], search (Cmd-K) and, only while something is pending, the prominent text button "Review 2 Changes" (Cmd-Return).
- Content x 0-1140. Market strip y 52-80, every page: SPX, NDX, RUT, VIX; outside regular hours SPY, QQQ, IWM.
- Changes pane: inspector x 1140-1440, full height, edge-to-edge glass, every page, tabs Changes | What If. An entry per change: what, before -> after, effect, hours coverage bar, "IB preview", Review... / Discard; Discard All on top. The selected entry opens its form: quantity with unit pop-up (shares / dollars / risk), type, prices, time in force, Trading hours, "More from IB".
- Portfolio (launch): account tiles y 80-176 (hero Net liquidation; Day P&L, Unrealized, Excess liquidity with cushion bar, Buying power); tab view Positions | Orders | Filled | Cancelled, Stocks / Options, Columns...; table to the bottom. Plan columns Entry, Stop, Target show the working order in that role ("172.00 x600"), so all positions and working orders are on the launch screen. New pencilled orders: a "Pending" group on top. Row hover: Add, Reduce, Close, Options.
- Trade: watchlist pane x 0-280 (opaque, hideable; owner and IB scanner lists). Centre: plan row y 80-140 (quote with session tag, Buy, Sell, Options; cells Qty | Entry | Stop | Target | Risk), chart, replay timeline y 640-700 (collapsible), tab view y 700-876 Depth and Tape | News | Facts | History | Orders.
- Charts: the approved grid in x 0-1140. Options swaps chart and timeline for chain (x 280-820) and builder (x 820-1140); clicked legs form one pencilled combo. Bell popover; page Shift-Cmd-N (220 | 400 | rest). Settings (Cmd-,), Lock (Cmd-L): Keel menu.

## Menu bar additions
- View: Changes Pane (Opt-Cmd-I); Plan Columns >; Hide Watchlist (Ctrl-Cmd-S).
- Trade: Edit Cell (Return or E); Edit Stop...; Edit Target...; Set Quantity...; Add Stop and Target...; Set Stops for Selected Positions...; Trading Hours >; Review Changes... (Cmd-Return); Discard Change (Cmd-Delete); Discard All Changes...; Update Out-of-Date Changes.

## Glass map
- Glass (regular): toolbar groups (tabs, [bell | Changes], search, tinted Review), the Changes inspector, menus, popovers, alerts. Inside the inspector: fills and standard bordered controls.
- Opaque: everything else, the review sheet included.
- Beneath glass: rows pass under the toolbar only while scrolling (uniform backing joined with the pinned header). No floating cluster.

## Signature interactions
1. Edit in the cell. Problem: moving a stop is a trip through a form. Return, double-click or E on a Stop, Target, Entry or Qty cell makes it a field (176.5, arrows by tick, `avg`, `-2%`, `trail 2%`, `ext`); Return pencils it: "172.00 -> 176.50", change bar, "pending". Found by the header's pencil mark, hover outline, context and Trade menus. Esc restores, Cmd-Z undoes.
2. The plan row is the ticket. Problem: a ticket repeats what the row shows. B puts the caret in Qty; Tab goes Entry (ask) -> Stop -> Target; each cell draws its dashed line. The unit pop-up converts ("= 88 shares, 19,151.44"). A bad entry is explained under the cell.
3. Lines are cells. Problem: a dragged live line must never transmit. Drag a label: on release it is dashed at the new price, a ghost tick marks the old one, the cell shows before -> after.
4. One change list. Problem: drafts get lost. Changes persist across pages and relaunch. If the order changes at IB meanwhile the entry reads "Out of date: 300 of 600 filled" and Review waits for Update.
5. Quantity is a number you correct. Problem: Add, Reduce, Close are three dialogs. Qty 600 -> 400 pencils "Sell 200 NVDA limit 184.33 (bid), Day, Regular hours"; 0 pencils the close, "the stop 172.00 x600 will be cancelled". Emptying a Stop cell pencils its cancellation.
6. Review N changes. Cmd-Return opens the standard sheet for the first ("1 of 2"); Confirm arms after 0.6 s each time; Skip keeps one pending. The cell then reports Sending, "Working, held at IB until 176.50 trades", or IB's reject sentence under the row with Fix.
7. What If, same grammar (problem: stress tests ignore drafts): every figure gains "-> scenario"; "Include pending changes" stresses the book after the pencilled orders.

## Trading hours
- A field of the selected change's form: pop-up with Regular hours, Extended hours, Early + Day, Early, each with IB's caption and its next window from the contract's hours ("Sun 21:00 - Mon 20:00 ET"). Default Regular; typed as `ext`, `early+day`, `early`. No switch by clock.
- Coverage bar in every order entry and under the pop-up: 240 x 6 px, one trade date 20:00 -> 20:00, segments Early | Pre-market | Regular | After market, covered ones in the accent, a "now" tick; caption "Starts 09:30 ET Mon" or "Working now until 20:00 ET".
- Inert choices stay listed, dimmed, with their reason ("The Early session takes limit orders only."). If a cell edit invalidates the choice, the entry returns to Regular and says why. A plain Stop leg: "Outside 09:30 - 16:00 ET the position has no working stop", Use Stop Limit. Options: read-only "Regular hours only".
- Working orders: locked, "Trading hours cannot be changed on a working order", with Pencil a Replacement (a cancel and a new order as one linked pair).
- Quote session: a tag beside the last price in plan row and chart tiles (Pre-market, After market, Early with venue EARLY, Paused, Closed); the toolbar status adds countdown and trade date when it differs.

## The three critical moments
(a) Against you. NVDA's Stop cell reads "172.00, 1.1% below" with a warning mark. Tighten: click the row, E, 176.5, Return, Cmd-Return, Return once Confirm arms. Close: Qty 0, Cmd-Return, tick "cancels the stop", Return. No page change. At 22:00 the plain stop adds "works 09:30 - 16:00 only" and offers Pencil a Replacement (Stop Limit, Extended hours).
(b) Planned trade. Cmd-K "amzn", Return. B; unit risk, 500; Tab (217.63 ask); Tab 212; Tab 228. Changes: "Buy 88 AMZN limit 217.63, stop 212.00, target 228.00 (one cancels the other), risk 495.44, 1.8 R", Regular hours bar, IB preview. Cmd-Return, Return.
(c) 10:30. Click 10:30 on the timeline (one trade date 20:00 -> 20:00, zoomed on Regular) or type "10:30" in Cmd-K; last Tuesday: Opt-Left or the calendar. Cells go read-only ("Replaying Tue Dec 8: editing is off. Back to Today"); pending changes stay listed, inert. History lists fills; a time jumps there.

## IB-backed data and where it lives
- Cells: `reqPositions`, `reqPnLSingle`, `openOrder` / `orderStatus` (Cancelling: may still fill), `execDetails`, `error` quoted.
- Changes and sheet: `whatIf` -> `OrderState` (margin before / change / after, commission), after a pause. Hours: `outsideRth`, `includeEarly`, exchange `EARLY`; windows from `tradingHours` / `liquidHours`. More from IB: TRAIL, `parentId` + `ocaGroup` (linked Stop and Target), `tif`, Adaptive, `conditions`.
- Under the chart: Depth and Tape `reqMktDepth`, `reqTickByTickData` (a level fills the cell being edited); Facts ticks 165, 456, 236, volatility, `reqContractDetails`; News `reqHistoricalNews`; History and Filled `reqExecutions` ("from IB, last 7 days"), older "IB statement".
- Scanners (US stocks), "Volume at price (IB)", account mark (`LookAhead*`, `Cushion`, `SMA`), budget in Settings, Frozen / Delayed marks, earnings (est.) and ex-dividend chips, `moc`, `if spy < 600` in a cell.

## Lock screen
- System window controls only. Backdrop: opaque deep petrol teal with a faint ledger grid (hairlines every 28 px, about 5% contrast) under a soft radial glow behind the clock: depth without content.
- Clock: two-digit hours, 120 pt SF Pro Rounded Medium, tabular, colon on the window's centre line (y 438).
- 64 px below: one glass capsule "Unlock with Touch ID". Typing turns it into six PIN cells drawn like table cells with a pencil caret; a wrong PIN marks them with a change bar and "Try again"; Esc clears.
- On success the grid lines slide into the table's row lines and Portfolio fades in over them (200 ms).

## Friendliness
- Drafts are never out of sight or lost.
- An amendment is a few keystrokes on the launch page, not a page change plus a form.
- What is sent, and in which hours, is written out first; errors sit in the cell that caused them.

## Apple patterns (rule sections)
Tabs role and tab view (6); editable cells, pinned header (3, 7); inspector for repeated entry, review sheet (5, 9); one prominent action, hidden when unused (3); undo, no default on cancel alerts, drags with a menu twin, unlock method named (15); no toasts (9, 16).

## Wireframes
Main: Portfolio at launch, two pencilled changes (# = change bar, * = editable column).
```
+-----------------------------------------------------------------------------------------+
| ooo Portfolio  U..4821 PAPER   [Portfolio|Trade|Charts]  (bell|chg) (Search) [Review 2] |
+-------------------------------------------------------------------+---------------------+
| SPX 6,842.10 +1.12%  NDX 21,604.55 +1.46%  RUT 2,412.08  VIX 14.2 | [Changes | What If] |
| [Net liq 248,840.30] [Day +1,809.90] [Unreal.] [Excess liq ====.] | 2 pending   Discard |
| [Positions 8|Orders 4|Filled|Cancelled]   Stocks|Options  Columns | ------------------- |
|  Sym  Qty*       Last   Unreal. Entry*      Stop*          Tgt*   | NVDA . Stop         |
| #NVDA 600      184.35 +4,890.00 -           172.00->176.50 + add  | 172.00 -> 176.50    |
|  AAPL 300      221.26 +2,028.00 -           + add          238.00 | Risk 7,410 -> 4,710 |
|  MSFT 120      451.55 +2,574.00 -           + add          + add  | IB preview: margin  |
|  META 40       602.78   +591.20 Buy 20 @596 + add          + add  |  unchanged, 0.00    |
|  SPY  200      613.30 +8,400.00 -           + add          + add  | [Review..][Discard] |
| #AMD  400->500 141.12 +4,688.00 Buy 100 @141+ add          + add  | AMD . New order     |
|  QQQ  100      535.33 +3,733.00   TSLA Dec18 340P  -2  +170.00    | Buy 100 lmt 141.10  |
|  note: "IB rejected it: a sell stop must sit below 184.35" [Fix]  | Regular [..|##|..]  |
+-------------------------------------------------------------------+---------------------+
```
Other state: Trade, the working stop's line dragged; its hours are locked; nothing sent.
```
+-----------------------------------------------------------------------------------------+
| ooo Trade  U..4821 PAPER       [Portfolio|Trade|Charts]  (bell|chg) (Search) [Review 1] |
+------------------+-------------------------------------------+--------------------------+
| [Mine|Semis|+5]  | NVDA 184.35 +3.34% Regular [Buy][Sell] Opt| [ Changes | What If ]    |
| (Add symbol)     | Qty 600 |Entry - |Stop 172.00->176.50 |T+ | NVDA . Stop  (pending)   |
| NVDA 184.35 +3.3 |   candles (rising hollow)   ,-.   184.35  | 172.00 -> 176.50 x600    |
| AAPL 221.26 -2.1 | - - - - - - - Stop 176.50 pending  [=]    | Type Stop  TIF GTC       |
| MSFT 451.55 +0.8 | . . . . . . . was 172.00                  | Hours Regular (locked)   |
| AMZN 217.61 +2.1 | _____________ Avg 176.20 x600             | E  Pre    Reg   After    |
| AMD  141.12 +3.2 | < Fri, Dec 11 >  +1,809.90  6 fills  Live | [.|......|######|....]   |
| IB scanner lists | [Depth and Tape|News|Facts|History|Ord.]  | [Pencil a Replacement]   |
+------------------+-------------------------------------------+--------------------------+
```

## Risks
- Editing in a ticking table: the edited row must freeze; typing must never start an edit by accident.
- One Stop and one Target cell per position: a second stop needs a count chip; option rows and combos use the pane's form.
- Five reviews in a row may feel slow; 300 px is tight.
- A replacement (cancel + new) leaves a gap; show it.
- Cells, lines and list must stay in step.
