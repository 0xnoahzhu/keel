# Part watchlist (prefix `wl-`)

> Since 2026-12-22 the prototype has another list part: one list at a time, sorted by its column heads, put in order by dragging. Its source is `kit/app-snap/peek/parts/watchlist.*` (in the repository `design/mockup-src/app/parts/watchlist.*`), its rules are in the repository's `docs/dev/ANSWERS.md`. What follows describes the older part of `kit/app`, kept for the older boards.

The user's lists of symbols (lists and Charts sets are the same objects: core's `st.lists`). Status: stage 2 (both layouts, the Add Symbol and alert popovers, the Manage Lists sheet). Tests: `node kit/app/t_nav.js`. Demo: `src/ZZ-Nav.src.html`.

## Fragments
| Include | Box | Surface |
|---|---|---|
| `<!-- @@PART:watchlist.main -->` | layout `sections`: 200 to 340 wide, any height from 320 (Base: 220 x 812 inside `lg lg-side`) | glass sidebar |
| same, layout `tabs` (a second instance: `as=<alias>` and `{<alias>: {part: 'watchlist', layout: 'tabs'}}`) | 240 to 360 wide, any height from 320 | content pane |
| `<!-- @@OVERLAYS@@ -->` (fragment `overlay`) | popovers `watchlist.add` (300 wide) and `watchlist.alert` (260 wide; core's command `alert`, arg `{sym}`), sheet `watchlist.lists` (480 wide) | glass popover; opaque sheet |

## Options (`KA.vals(A, {watchlist: {...}})`)
- `layout`: `'sections'` or `'tabs'`.
- `box: {w, h}`: the box the host gives. Below 260 wide the parked-draft mark is a pencil glyph instead of the word "Draft", and the selected row trades its marks for its "more" button (the inspector shows them).

## What it shows
- Top: the Add symbol field (KD.search; results with Stock / ETF / Index; Return adds the first; a symbol already in the target list is dimmed "Already in Mine"), "+ New List" (makes "New List" and renames it in place).
- One collapsible section per visible list, in the lists' order (All and Held start collapsed). Header: chevron, name (double-click renames: Return commits, Esc reverts), count (help tag "Rows off screen are paused"), a "more" button (on hover; always on the section holding the selection).
- Rows 28 px: held dot, symbol, bell (alert), Draft (parked draft), D (delayed data), the scanner's figure (scanner lists), last, change % with its sign. No hover buttons.
- A scanner list (`{scanner: 'TOP_PERC_GAIN', ...}` in `st.lists.items`) has the caption "IB scanner · Top % gainers · Top 50 results (IB's limit)"; its membership is read-only.
- While the pointer is over the lists, sorted lists keep their order ("Order held while you point here.").
- Lost connection: one line "Frozen since 1:52 PM ET" at the top; prices dim. Replay: one line "As of Dec 3, 10:30 AM ET".

- Layout tabs: list tabs that fit (the rest, New List… and Manage Lists… in the trailing "+3" pull-down; a selected list from it takes the last tab); a header Symbol, Last, Chg, Chg %: click sorts ascending, descending, back to my order; drag sideways (over 4 px) reorders (Symbol stays first; the source dims, a chip follows, a blue line marks the place; Esc cancels); drag a right edge to resize within Symbol 72 to 160, Last 48 to 132, Chg 44 to 120, Chg % 52 to 120 ("min", "max", "no room" while dragging); the last column takes the rest; double-click an edge resets. Right-click the header: Columns › each column › Move Left / Move Right / Wider / Narrower, Reset Columns (the non-drag way).

## Commands (all also in a visible place)
| Command | Where | Does | Suggested menu |
|---|---|---|---|
| Open in Charts | row menu | `A.do.symbol(sym, {page: 'charts'})` | View |
| Option Chain | row menu | `symbol(sym, {page: 'trade', view: 'options'})`; dimmed on an index | Trade › Option Chain |
| Buy… / Sell… | row menu | `A.do.ticket({sym, side})` (sends nothing); dimmed with `A.can.trade.why` or the index reason | Trade (B / S) |
| Set Alert at +3% | row menu | `A.do.alertAt(sym, last x 1.03)` (note with Undo) | Trade › Set Alert |
| Move to List › | row menu | `listAdd` to the target, `listRemove` here | |
| Remove from List | row menu, Delete key | `A.do.listRemove` (note with Undo); dimmed on automatic and scanner lists | Edit › Delete |
| Sort By › My Order / Symbol / Last / Change % | section menu | the list's order (kept in the slice) | |
| Rename / Hide | section menu, double-click | `listRename` / `listHide` | |
| Move Up / Move Down | section menu | `listMove` | |
| New List… / New Scanner List › / Manage Lists… | section menu, + New List | `listNew`, sheet `watchlist.lists` | File (core: `newList`, `manageLists`) |
| Delete List… | section menu, sheet | alert "Delete the list Semis?" when it holds symbols, then `listDelete` (Undo) | |

Keys (when the list has the keyboard): Up / Down walk the rows of the list holding the selection, Return opens the symbol on Trade, Delete removes it. Esc ends a rename. In the sheet: Option-Up / Option-Down move the focused row. The part answers the command `newList` itself (rename in place).

## What the shell provides
`watchlist: {layout: 'sections', box: {w, h}}` in `KA.vals`; `<!-- @@OVERLAYS@@ -->` once. Nothing else.

## Core calls
`KA.lists`, `KA.note(A, 'lists')`, `A.q`, `A.can.trade`, `A.do.select('symbol', sym)`, `symbol`, `listSelect`, `listAdd`, `listRemove`, `listRename`, `listMove`, `listNew`, `listDelete`, `listHide`, `ticket`, `alertAt`, `ctx`, `pop`, `sheet`, `alert`, `note`, `after`.

## IB rows (docs/IB-INTERFACES.md)
| Row | Where | State |
|---|---|---|
| 2.3 Scanner lists ("Top 50 results (IB's limit)") | caption of a scanner list; section menu › New Scanner List | any list with `scanner` |
| 2.3 Delayed and frozen in rows | "D" tag on the row (F, PFE); one "Frozen since 1:52 PM ET" line, dimmed prices | delayed symbol; connection lost |
| 2.8 Market data lines ("Rows off screen are paused") | help tag of each section's count | always |
Mock-only figures: none (the scanner figure is KD's `extra`).

## Decisions
- One selection: the row is selected when `st.sel` is `{kind: 'symbol', id}`; it shows in the list `st.lists.sel` (else the first list holding it). Clicking also selects that list.
- Return in Add symbol adds to the selected list, or to Mine when the selected one is automatic or a scanner list.
- The order a user gives with sort or columns is kept per list in the slice (not in core).
- The flash of a changed price is a CSS animation chosen by the tick's parity; none under `.motion-off`.
