# Designs that already exist (do not repeat their organizing idea)

Nineteen earlier designs are on the canvas. A new concept must not be a restyle of one of them. Reusing a single small mechanism is fine; reusing the organizing idea is not.

## Base: "workflow-first" (page r6, files project/N-*.dc.html)
Top bar with Portfolio / Trade / Charts and a central Cmd-K field; a market strip under it. Portfolio: account numbers on top, tabs Positions / Orders / Filled / Cancelled, full-width table, What-if panel on the right. Trade: watchlist column on the left, chart in the middle with a collapsible day-replay timeline under it, positions (or the order ticket) in a right column. Charts: a grid of charts that always fills the page, with a lens. Options chain is a separate page reached from a symbol. Notifications in a bell panel and a full reading page.

## Ten layout variants of the same features (page r8, files project/V-*.dc.html)
### Sidebar · macOS source list + inspector  (V-Sidebar.dc.html)
Sidebar
Layout
• No page bar at the top. On the left is a sidebar like the one in Mail / Finder: the ⌘K search field, Portfolio · Trade · Charts · Notifications (this row is the bell, and its unread count always shows); below them the market indices and the lists, each group with its symbols and quotes listed right under it; at the bottom Settings and the lock
• In the middle is the selected content: the chart with its toolbar, and below it the replay timeline
• On the right is the Inspector (⌘⌥I), with two pages, Position / Order; the order ticket is here
• A status bar is always at the bottom of the window: PAPER, net liquidation, day P&L, excess liquidity, and one chip per position
Changes in interaction
• Driven by the selection: ↑↓ changes the symbol in the sidebar and the content follows; there is no need to switch pages to find the watchlist
• The lists are the groups of the sidebar: drag a title to reorder, double-click to rename, right-click to manage; the Charts grid is the group selected now
• Placing an order takes no room from the chart: the ticket is in the Inspector, and B / S opens it directly on Order
• The positions are always at the bottom, in view while you look at a chart or the option chain
• Notifications is a destination in the sidebar: a click opens the full reading page

### Canvas · full-bleed chart, floating panels  (V-Canvas.dc.html)
Canvas
Layout
• Trade is one chart that fills the window, with only a thin title bar at the top; prices are not placed on translucent surfaces
• Top left is the symbol card (price, interval, tools, readout), top right the account HUD (net liquidation, day P&L, the first few positions)
• Along the bottom edge are the timeline (replay) and the Watchlist strip: one small card per symbol (price, change, the day's chart, a blue dot if held)
• Portfolio and Charts are full-bleed too; the three pages stand side by side in a row, and ⌘1 / ⌘2 / ⌘3 slides across to them
Changes in interaction
• Changing the symbol: ← → moves along the bottom strip, [ ] changes the list; drag a card to reorder, right-click for the menu
• Placing an order on the chart: press B / S and a dashed price line follows the pointer; one click sets the price, then drag the stop and the target; a small order ticket floats beside the price axis, and ⏎ reviews
• Replay is on the chart's timeline itself: drag the playhead; events are small pins on the timeline, and the "This moment" card moves with the playhead
• Dragging a working-order line modifies the order; the HUD collapses by itself while an order is being placed, to make room for the ticket
• Why this way: the chart has the largest area, and all numbers are on small cards with a solid background, which makes them steady to read

### Morph · one screen that changes shape  (V-Morph.dc.html)
Morph
Layout
• There is only one screen, in three layers:
· Top: a row of quote cards, with the list tabs at its left end; those that do not fit go into a +N pull-down
· Middle: the chart
· Bottom: a Dock that can be dragged (Positions / Orders / Filled / Replay / Alerts) and stops at three heights
Changes in interaction
• The pages do not switch, the screen changes shape:
· ⌘2 Trade is the balanced state
· ⌘1 Portfolio: the Dock rises to full height, and the chart shrinks to a strip at the top that still shows the selected position
· ⌘3 Charts: the middle splits into a grid of the current list
· Dragging the Dock to the top gives Portfolio
• The selected symbol is kept across the three states, so there is no need to find it again
• The order ticket pops out of Buy / Sell, and three lines appear on the chart; drag a line to change its price; a click on a working-order line on the chart modifies that order directly
• Replay is in the Dock's Replay tab, and the playhead appears on the chart at the same time

### Tabs · one tab per symbol  (V-Tabs.dc.html)
Tabs
Layout
• Title bar: Lists (⌘J), ⌘K, account summary (net liquidation / day P&L / buying power), session, PAPER, bell, lock
• Below the title bar is a row of document tabs:
· Fixed at the front are Portfolio (the tab shows the day P&L) and Charts (▾ chooses the set)
· After them comes one tab per stock with its price and change; the ones you hold have a blue dot
• In a stock's tab, that stock fills the whole page: quote and Buy / Sell at the top, a large chart in the middle, and at the bottom a strip with three cells: the position and working orders, the order ticket that is always there, and this stock's replay of the day
• The market strip moves to the very bottom of the window, like a status bar
Changes in interaction
• Changing the stock means changing the tab: ⌘K, the Lists popover and a double-click on any row all open one; if it is already open, you go straight to it. ⌘1–⌘9 jumps to a tab, and tabs can be dragged to reorder
• Right-click a tab: Close others, Pin (narrower and fixed at the front), Move to new window (pops out into its own window)
• The order ticket is always under the chart: press B / S and the three lines appear on the chart at once, with no panel to open first
• The watchlist goes into the Lists popover (⌘J): rename, reorder and manage are all in there, in sync with the sets of Charts
• The replay belongs to this stock: the curve is its P&L of that day, and it can be collapsed to one row to make the chart taller

### Rows · table-first, expand in place  (V-Rows.dc.html)
Rows
Layout
• The top bar plus the market strip, and below them a single table that fills the window
• The first section is always Held (positions, with the working orders written right beside the name), then come the sections Mine / Macro / Semis / ETFs; every section can be collapsed
Changes in interaction
• Expand in place: click a row or press Space, and a panel of about 420px opens below that row. On the left is the chart, with this stock's replay strip below it; on the right are the position and the order ticket, and during a replay also the "This moment" card. Collapse it when you are done, and you are back where you were
• Several rows can be expanded at the same time, and that is the comparison; ⌘3 lays out the expanded rows (or one of the lists) as a grid
• Keyboard first: j / k moves up and down, Space expands, B / S starts an order on the current row, ⏎ reviews, Esc steps out one level at a time
• ⌘1 is the "account mode" of the same table (account figures, Positions / Orders / Filled / Cancelled, What if), ⌘2 is the "quote mode". Each mode remembers its own columns
• The lists are the sections of the table: right-click a section header to rename, move, manage or delete it
• A symbol opened from ⌘K that is in none of the lists goes into a temporary Opened section

### Split · two linked panes  (V-Split.dc.html)
Split
Layout
• At the top are the title bar (⌘K, session, PAPER, bell, lock, settings) and the market strip
• Below are two panes of equal width, left and right, with a divider between them that can be dragged; on the divider are the chain (link) and ⇄ (swap) buttons
• Each pane has its own view switch at the top: Portfolio / Trade / Charts / Options / Inbox. By default Portfolio is on the left and Trade NVDA on the right
• The order bar rises from the bottom and spans both panes
Changes in interaction
• Link: while the chain is lit, the symbol selected on one side drives the other side. Click a position on the left and the chart on the right changes with it; click a chart in the Charts grid and Portfolio on the other side selects the same row. Turn the chain off and each side shows its own
• No turning of pages: look at the positions on the left (the quantity after the fill is previewed in the row, such as → 700) and drag the entry / stop / target lines on the right, with the order bar below at the same time
• Drag across to open: drag a position row or a watchlist row to the other pane; dropped on the Options tab, it opens the option chain directly
• Focus: Tab or ⌘[ ⌘] changes the focused pane, ⌘1–3 changes only the focused pane; ⌘\ swaps left and right; double-click the divider to maximize, double-click again to restore
• One clock: replaying a day takes both sides back to that day together, and Portfolio shows As of …
• The buttons in Inbox (Fix and send again, Open the option chain) open in the pane beside it, and the notification stays where it was

### Stack · one long page per symbol  (V-Stack.dc.html)
Stack
Layout
• In the title bar are the Portfolio / Trade / Charts segments (⌘1–3), and below it the market strip
• Trade: on the left a narrow watchlist column (list tabs that do not fit go into +N); in the middle one long document page for this stock, from top to bottom: quote header (sticks to the top) → Chart → Replay → your position and working orders → Options (a small chain near the money + the expected move) → Activity (this stock's fills, alerts and notifications)
• On the right are a slim table of contents for this page and a thumbnail of the page (Page map)
• Portfolio is one long page too: Account → Positions → Orders → Filled (by day) → Cancelled, with no tabs
Changes in interaction
• Everything about one stock is on one page, read by scrolling; the table of contents highlights the current section as you scroll
• J / K jumps to the next / previous section; a click on the thumbnail jumps to any place
• Changing the stock keeps the same section: in the Options section, ↓ goes to the next stock, and that one opens directly at Options too
• After B / S the order bar docks at the bottom of the page and stays there while you scroll; scroll back to the chart and the three lines can still be dragged; when the chart is out of view, click ↑ Chart
• Every section can be collapsed, and a right-click in the table of contents offers "Keep only this section"
• In Portfolio, a click on the working-order tag beside a position scrolls directly to the Orders section and shows only that symbol

### Modal · keyboard modes + command line  (V-Modal.dc.html)
Modal
Layout
• No page bar, only a thin title bar: symbol and price, PAPER, bell, lock
• The upper part, about 62%, is the chart; below it are three columns side by side: Watchlist | Positions | Orders / Fills; the column that has the focus has a blue border
• Two rows at the bottom: market indices + status line (on the left the mode badge NAV / ORDER / REPLAY / DRAW, on the right the session, net liquidation, day P&L and buying power); at the very bottom are the command line and hints for the keys available now
• ⌘1 / ⌘2 / ⌘3 changes the whole layout: Portfolio (the positions and orders columns get larger, the chart shrinks to a strip), Trade, Charts (the chart area becomes a grid)
Changes in interaction
• Modes: b / s enters ORDER, r enters REPLAY, d enters DRAW, Esc returns to NAV; the mouse still works
• The command line replaces ⌘K: press : and type buy nvda 100 @ 184, replay nov 20, list semis, light; the parsed result shows above it first, and ⏎ only opens the review; it never places an order in one step
• Space is the leader key: it opens the which-key menu, which lists what can be pressed next (i order, m mode, l list, g go to, n notifications…); this is how the features are found
• ORDER mode: j / k moves the current line by one minimum price increment, Tab changes the line, q switches between Shares / $ / Risk $; the order ticket is attached to the right side of the chart
• REPLAY mode: ← → goes candle by candle, [ ] changes the day, c opens the calendar; the timeline is attached to the bottom of the chart
• Ctrl-h / j / k / l moves the focus between the columns

### Compact · narrow companion window  (V-Compact.dc.html)
Compact
Layout
• The board shows the whole screen: Keel is a 400px narrow window attached to the right edge; the left is for the other apps you are using (gray placeholder)
• The narrow window from top to bottom: title row (⌘K, PAPER, bell, lock, settings) → one row for the account (net liquidation, day P&L, excess liquidity bar) → Portfolio / Trade / Charts segments → two rows of market indices → sections that can be collapsed
• In Portfolio each position takes two rows (symbol + quantity / market value + P&L); Charts is two columns of small charts
Changes in interaction
• Click any symbol, and a 760px chart drawer slides out on the left of the narrow window: interval, readout, high and low points, session shading and replay timeline are all in it; another click or Esc closes it
• The pin keeps the drawer fixed, and the two parts become one wide window
• On Buy / Sell the narrow window itself becomes the order ticket (Shares / $ / Risk $, effect), and the three lines that can be dragged appear on the chart in the drawer
• The review sheet drops from the title bar of the narrow window; the lost-connection notice also appears at the top of the narrow window
• In Charts, click Expand and the full grid goes into the drawer (Lens, changing the set, Pop out); the option chain opens in the drawer too

### Columns · Finder-style drill-down  (V-Columns.dc.html)
Columns
Layout
• At the top is a thin toolbar with a clickable path at its far left (Trade › Semis › NVDA › Buy), and below it the market strip
• The main area is a row of columns from left to right, like the column view of Finder:
· Column 1: the source. Portfolio (Positions / Orders / Filled / Cancelled), Trade lists, Charts sets, Notifications
· Column 2: the items in this source (symbols with quotes, positions, orders, fills by day)
· Column 3 (wide): the details of the selected item. Symbol = chart + replay; position = position card + its working orders + small chart; Charts set = grid
· Column 4: appears only when you want to act (order ticket, option chain, What if, notification details)
Changes in interaction
• Everything is reached by clicking to the right: source → item → details → action; when the path changes, the columns on the right close by themselves
• While column 4 is open, the columns before it are squeezed into 30px name strips, and a click expands one; the column that has the focus is not squeezed
• Keyboard: ← → changes the column, ↑↓ moves within the column, ⏎ goes right, Esc goes back, ⌘1 / ⌘2 / ⌘3 jumps to the matching source
• The order ticket is in column 4; the three lines are drawn on the chart in column 3 and can be dragged
• Column widths can be dragged, and a double-click on the divider restores them; renaming, reordering, creating and deleting lists are all in the right-click menu of column 2
• Every part of the path can be clicked and goes straight back to that level

## Eight "journey" concepts (page r7, files project/J-*.dc.html). The owner said these went too far: they changed the product, not just the layout. Do not go there.
- Day Arc · Trading-day river (J-DayArc.dc.html)
- Decision Queue · one card at a time (J-Decide.dc.html)
- Thesis Board · stage lanes (J-Thesis.dc.html)
- Risk Budget · dollars at risk first (J-Risk.dc.html)
- Ladders · price-level columns (J-Ladder.dc.html)
- Atlas · zoomable money map (J-Atlas.dc.html)
- Ledger · one running log + command line (J-Ledger.dc.html)
- Brief · read first, act inline (J-Brief.dc.html)

## Older explorations (pages r4, r5)
- P1 · Classic split view (P1-Classic.dc.html)
- P2 · Command-first (P2-Command.dc.html)
- P3 · Chart trading (P3-ChartTrading.dc.html)
- P4 · Linked workspace (P4-Workspace.dc.html)
- P5 · Portfolio + inspector (P5-Portfolio.dc.html)
- Component · Order review sheet (ReviewSheet.dc.html)
- Bridge · home (K-Bridge.dc.html)
- Fleet · portfolio (K-Fleet.dc.html)
- Charts · Wall (K-Wall.dc.html)
- Charts · Filmstrip (K-Film.dc.html)
- Charts · Compare (K-Compare.dc.html)
- Component · Dock + Helm (K-Dock.dc.html)
