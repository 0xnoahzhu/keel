# Part portfolio (prefix `pf-`)
Positions, Orders, Filled and Cancelled as four tables on the content layer, with the tabs control and a tools row.

## Fragments and boxes
| Fragment | Include | Box |
|---|---|---|
| `main` | `<!-- @@PART:portfolio.main -->` | 560 to 1200 wide, from 300 high (Base Trade page: 900 x 292; Portfolio page: 900 x 720). Below about 880 wide the tables scroll sideways |
| `list` | `<!-- @@PART:portfolio.list -->` | 220 to 360 wide, from 200 high: positions with Day P&L; option `tree` groups by underlying with share and option lines, "No stop" and the orders (warning mark within 2% of last) |
| `working` | `<!-- @@PART:portfolio.working -->` | 220 to 360 wide: sections (option `sections`, any of `drafts`, `working`, `done`), each folding; hover or selection shows Resume / Discard, Modify… / Cancel…, Replay This Moment |
| `overlay` | through `<!-- @@OVERLAYS@@ -->` | the Modify popover (`portfolio.modify`) and the column chooser (`portfolio.columns`) |
A second instance uses an alias: `{pfList: {part: 'portfolio', tree: true, sections: ['drafts', 'working', 'done']}}` and `<!-- @@PART:portfolio.list as=pfList -->`.

## Options (`KA.vals(A, {portfolio: {...}})`)
`tabs` (default true: draws Positions / Orders / Filled / Cancelled with counts; false when the shell draws them and sets the tab with the command `portfolio.tab`), `only: 'positions' | 'orders' | 'filled' | 'cancelled'` (one table, no tabs), `bar` (default true: the tools row), `edit` (Entry / Stop / Target columns after Qty; double-click or Return on a cell edits it; Return pencils the change, Esc leaves it; Qty makes a draft "Sell 200 to reach 400"; plus the groups "Pending: drafts not yet sent" and "Working, no position"), `wording: 'chip' | 'sentence'` (sentence: one 20 px line per working order under its position, "Sell 600 at 172.00 stop, GTC · 6.6% below"), `tree`, `sections`, `list: false` (skip the list view-model when no list is drawn).

## Slice `st.portfolio`
`{tab, filter, symFilter, range, cols, widths, sort, hold, drag, cdrag, cell, edit, closed, wclosed, armAll, marks, modPx, modQty}`. Pure column model for tests: `KA.parts.portfolio.model.{move, hide, show, width}`, `COLS`, `DEF`.

## Columns
Header click sorts ascending, descending, off. While the pointer is over a table sorted by a live column the row order holds ("Order held while you point here. Numbers keep updating."). Drag a header (4 px threshold): the source dims, a chip follows, a blue line marks the drop, the table scrolls near its sides, Esc cancels. Drag the right edge: from the default width to 640, double-click resets, Esc reverts; hidden columns keep their width. Symbol is pinned first and sticks when the table scrolls sideways. Columns… opens the chooser (shown columns with grips, hide, add by group, Reset to Default). Every change leaves a note with Undo. What If replaces the columns and dims Columns….

## Commands
| Id | Does | Suggested menu |
|---|---|---|
| `portfolio.tab` (arg tab id) | show that table (core's notifications use it) | View › Positions / Orders / Filled / Cancelled |
| `portfolio.filter` (arg symbol or null) | Orders of one symbol | row menu: Show Only NVDA |
| `portfolio.columns` (arg anchor) | open the column chooser | View › Columns… |
| `portfolio.resetColumns` | default order and widths (undoable) | chooser |
| `portfolio.marks` | demo only: show the IB marks the mock never produces | Simulate |
| `cancelAll` | Orders tab with "Cancel N Orders?" armed (then core's alert) | Trade › Cancel All Orders… |
Keys: Left / Right move between editable cells in edit mode, Return edits; Up / Down move the selection in the table that has it; Return runs the row's default action (position: open the symbol on Trade; order: Modify…; fill or cancellation: the symbol on Trade); Esc leaves an edit, then disarms Cancel All.

## Row actions (each also in the row's context menu)
- Position: Add, Reduce (open the ticket), Close… (`A.do.review({kind: 'close', positionId})`), Options (the chain). Revealed on hover, always on the selected row, on their own column (never over figures). On an option position Add and Reduce open the chain. The working-order chip ("Sell stop 172.00", "+1" when several) opens Orders filtered to the symbol.
- Order: Modify… (the pending change goes straight to the review; otherwise a popover with price and quantity, arrows one tick, Shift ten, then Review…), Cancel… (`A.do.askCancel`), Show on Chart. An order placed outside Keel says so and Modify is dimmed with core's reason.
- Done today, fills and cancellations: the time is a link and "Replay This Moment" (`A.do.replay(day, minute)`).

## What it calls in core
`KA.positions`, `KA.orders`, `KA.fills`, `KA.cancelled`, `KA.note(A, 'orders')`, `KD.totals`, `A.can.trade`, `A.do.select / ticket / review / askCancel / askCancelAll / pending / clearOrder / replay / symbol / ctx / pop`, and `KA.parts.account.scenario(A)` when the account part is in the build.

## States
Live (Last and P&L tick); connection lost (one "Frozen since … Orders cannot be sent until IB Gateway reconnects." line in the tools row, live cells dim, trade buttons dimmed with `A.can.trade.why`); replaying ("Positions as of Thu, Dec 3, 2:15 PM ET"); What If (Positions shows Symbol, Qty, Last, Scenario price, Scenario P&L, Share of the move); empty tables (one sentence); dark and light.

## Filled and Cancelled
Grouped by trade date (a fill at Wed 8:14 PM sits under Thu, Dec 3 with its weekday shown). Day header: date, number of fills, commission, realized P&L and the source: "Today (from IBKR)", "Recorded by Keel", "IB statement". Range Today / 2 days / 7 days; at 7 days the hint row about Flex Query and statement files. Commission unknown reads "waiting for IBKR".

## IB rows (IB-INTERFACES table 2.2 rows this part draws)
| IB field | Words here |
|---|---|
| order status Inactive + reason | "Rejected by IBKR: <reason>" with Clear |
| execution liquidation flag | "Liquidated by IBKR" tag on the fill |
| whyHeld = locate | "Held: IBKR is locating shares to borrow" |
| mktCapPrice | "IBKR capped this order's price at X; it may not fill" |
| PendingCancel | "Cancel requested. May still fill until IBKR confirms." |
| order from another client | "Placed in another app. Keel can only cancel it with Cancel all." |
| pendingPriceRevision | "Price may be revised by IBKR" tag on the fill |
| executions today / earlier | "Today (from IBKR)" / "Recorded by Keel" / "IB statement" |
| completed orders | "Done today: filled, cancelled or rejected (from IBKR)" |
| commission report not yet in | "waiting for IBKR" |
Beta and beta-weighted delta: IB Gateway has none (section 6); the columns say "computed by Keel from IB daily bars".

## Mock-only figures
Behind `portfolio.marks`: the capped price (o2), the locate hold (o3), the outside-Keel order (o4), today's first commission waiting; always: the liquidation mark (AMD sale 4 days back) and the price-revision mark (after-hours fill yesterday). The data kit carries none of these fields.

## Known limits
`list` and `working` checked at 290 wide only. The chooser's grip drag is not checked in a screenshot. Long order states with marks on end in an ellipsis (full text in the help tag).
