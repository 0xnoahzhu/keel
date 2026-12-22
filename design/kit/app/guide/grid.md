# Part: grid (the Charts page)

> Since 2026-12-22 the set tabs of the prototype are dragged into their order and their menu has no Move Left / Move Right (`kit/app-snap/peek/parts/grid.*`). What follows describes the older part of `kit/app`.

One set drawn as 1 to 16 chart tiles that always fill the box, with a tools row above. A set IS a watchlist list (`st.lists`): renaming, reordering, adding or removing in either place shows in the other. Prefix `gr-`. Slice `st.grid`. Popover id `grid.add`. Tests: `node kit/app/t_grid.js`. Demo: `src/ZZ-Grid.src.html`.

## Fragments
| Fragment | Box | What |
|---|---|---|
| `main` | any `{w, h}` from 480 x 320 to 1440 x 876. Base: 1220 x 796 (inspector closed), 900 x 796 (open) | tools row (44 high, optional), the `lists` note while there is one (36), the tiles |
| `overlay` | root coordinates | the Add Symbol popover; each popped-out set as a small window (620 x 420) |

`<!-- @@PART:grid.main -->` in the content column; the overlay comes with `<!-- @@OVERLAYS@@ -->`.

## Options: `KA.vals(A, {grid: {box: {w, h}, bar: true}})`
- `box` (required): the pixel size given to `main`. Pass the real height: subtract a banner shown above it.
- `bar` (default true): false hides the tools row; the shell then draws its own controls from the commands below. Do not move the Lens switch into the toolbar as a switch (macOS 27: no switches in a toolbar): make it a toggled button there.

## Layout (decided by `KC.grid` / `KC.lens`)
1 to 3 in one row; 4 as 2 x 2; 5 or 6 as 3 x 2; 7 to 9 as 3 x 3; 10 to 12 as 4 x 3; 13 to 16 as 4 x 4; a last row that is not full widens its tiles. Gap 8, inset 8. Lens: the tile under the pointer (after 90 ms of rest, `A.after`) grows its row and column by 2.2; a click pins it (the tools row then shows Unpin), Esc unpins, the arrow keys move the pinned lens. Tiles move with a 180 ms transition (none under Reduce Motion).

## Tools row (left to right)
- Set tabs: the sets that fit; the rest, New Set… and Manage Sets… in the last pull-down ("+2", or a chevron when all fit). The current set always shows. Double-click renames in place (Return or leaving the field commits, Esc cancels). Right-click: Rename, Move Left, Move Right, Pop Out (or Bring Window to Front), Manage Sets…, Delete Set… (an alert; undoable). All, Held and With alerts are automatic: no rename, add, remove or delete (dimmed with the reason); they offer Hide Set. A set in its own window carries the pop-out mark.
- 1m 5m 15m 1h 1D: every tile at once (clears per-tile intervals).
- Sync (pull-down): Interval, Crosshair. With Interval off each tile's interval button steps 1m → 5m → 15m → 1h → 1D.
- Lens (switch), Unpin while pinned; Arrange (pull-down showing the current order): My Order, By Change, Nearest to an Alert, Position Size. Arrange orders the tiles only, never the set.
- Add Symbol with the count "9/16" (key A): a search of stocks, ETFs and indices (kind shown per result; already in the set: checked and dimmed). Up / Down choose, Return adds and clears the field, the popover stays until Esc or a click outside. Off at 16 ("A set holds up to 16 symbols. Remove one first.") and on automatic sets.
- Pop Out (icon): the current set in its own window.

## Tiles
Header: symbol (company as help tag), last, change with its sign, interval. Marks under the header: Delayed (F, PFE), Index (SPX: read only; no Buy or Sell anywhere in this part), Frozen (connection lost; price and line dim). On hover or when selected, top right of the plot: Open on Trade, Remove (note in area `lists` with Undo; dimmed with the reason on automatic sets). Click selects (`A.do.select('tile', sym)`); double-click or Return opens on Trade; Backspace removes; the arrow keys move the selection. Right-click: Open <sym> on Trade, Show in Inspector, Interval ›, Pin Lens Here / Unpin Lens, Remove from <set>.
Tiles in mode `tile` (four or fewer, and the lens focus) host `chart.main` (`KA.parts.chart.vals(A, {id: 'gr-m-<sym>', sym, mode: 'tile', box, interval, sync: {cross}, onRemove})`): candles, read-out, lines, the chart's own Frozen and Delayed marks and its remove button. With Sync › Interval on the grid passes the interval (1D is the chart's `D`); off, it passes none and the chart's own header button steps it. More tiles are this part's mini lines (`KC.mini`, previous close dashed) with the header above, because the chart's `mini` mode draws no crosshair link: a mini tile draws a dashed line at the time another tile points at (its own `st.grid.cross`, or the chart part's `st.chart.hov`, read only), aligned with `KC.indexAtTime` whatever its interval. Popped-out windows always use mini lines. Without the chart part in the build every tile is a mini line.

## Popped-out sets
`st.grid.outs = [{id, x, y, top}]`: several at once, each remembering its place. A window is drawn inside the board at 620 x 420, moved by its title bar (kept inside the board), with Keep on Top and Back to Main Window (closes it and shows that set on Charts). A press on a window behind brings it to the front. Core has one `ui.aux`; these windows do not use it, so Esc does not close them (they are windows, not overlays).

## Commands (for the menu bar)
| Command | Does | Suggested menu, key |
|---|---|---|
| `addSymbol` (core id) | Add Symbol on the Charts page | File › Add Symbol…, A |
| `popOut` (core id) | pops the current set out | File › Open Chart in New Window |
| `newList`, `manageLists` | core's sheet (the watchlist part draws it) | File › New Set…, Manage Sets… |
| keys | arrows, Return, Backspace on the selected tile; Esc: rename, then the pinned lens | |
Lens, Sync and Arrange have no core ids yet; a shell that hides the bar sets `A.put('grid', {lens, syncIv, syncCross, arrange: 'list'|'chg'|'alert'|'size', iv})`.

## Calls into core
`KA.lists`, `A.q`, `KA.positions`, `st.alerts`, `A.moment`, `KA.note(A, 'lists')`, `A.do.listAdd / listRemove / listRename / listMove / listDelete / listHide / select / symbol / ctx / pop / alert / after / drag`, `KA.place`.

## States
Live; lost connection (core's banner; every tile Frozen, dimmed); replaying (bars until the moment, a "Replaying Dec 3, 12:00 PM ET" tag in the tools row); view only (nothing here sends: unchanged); delayed and index marks; empty set ("Mine has no symbols yet…" with Add Symbol…; an automatic set says it fills itself); dark and light.

## Shell provides
`st.nav.page === 'charts'` while shown (the keys and the A command act only then); `box`; an inspector that follows `st.sel` kind `tile` (id = the symbol).

## Decisions beyond the brief
The Charts page keeps its own current set (`st.grid.set`, default Mine), separate from the sidebar's selected list. Remove uses core's `lists` note, so a watchlist in view shows the same note. Return clears the search after adding. The "+2" overflow menu is the owner's design, against Apple's "do not build your own overflow menu".

## IB rows
| Row (IB-INTERFACES 2.3) | Where | State |
|---|---|---|
| Delayed / frozen states | tile mark "Delayed"; "Frozen" while disconnected | F, PFE; Lose Connection |
| Chart bars (incl. night) | every tile's line (the chart part's candles) | live, replay |

## Known limits
Popped-out windows have no resize. With Sync › Interval on, the chart's own interval button in a tile does nothing visible (the host fixes the interval). Overlapping labels inside a chart tile are the chart part's. Size 31 KB of 32.
