# Keel feature specification (the owner's approved feature set)

This is the feature set distilled from the conversations with the owner ("workflow-first"). The text below is the owner-facing description, translated from the Chinese text the owner approved. Every item must still exist in every new design; WHERE it lives and HOW you reach it may change. Section 8 (in English) lists the shared rules. Sections 1 to 8 are the text approved for the r6 design on 2026-12-05; section 9 holds what changed afterwards and wins where they differ. What IB Gateway offers beyond this text is in `docs/IB-INTERFACES.md` (the current reference; `docs/IB-FEATURES.md` was the first list and is superseded).

## 1. Top bar, command bar, market strip, notifications (bell)
Shared top bar: Portfolio / Trade / Charts (⌘1–⌘3); the option chain is opened from the Options entry on each page or from ⌘K; in the middle is the ⌘K command bar; on the right are the current trading session, PAPER / LIVE, the notification bell, the lock (⌘L) and settings. The IB Gateway connection status is no longer shown all the time; a notification tells you when it disconnects.

There is no light/dark switch button: by default the appearance follows macOS; when needed, use ⌘⇧L, the menu View › Appearance, ⌘K and type dark / light, or Settings › General › Theme. In the prototype, click the screen once and then press ⌘⇧L to switch it as well.

⌘K command bar (click the search field to try it):
• Type a symbol or a company name: jump to the chart or the option chain, or directly to Buy / Sell
• Type an order directly in one line: buy nvda 100 @ 184 · sell aapl 50 stp 220 · buy nvda $5000 · close nvda · buy 200 amd mkt
• The pull-down first shows the parsed result: side, quantity, price (with no price typed, it defaults to the ask / bid), the amount as a share of net liquidation, the risk at the stop; a note points out each of these: selling more than the position, a stop on the wrong side, a market order, a price too far from the current price
• ⏎ opens the order page for review; an order is never placed directly in one step

The second row is the market strip (on every page): SPX / NDX / RUT / VIX / US 10-year Treasury, showing only the symbol, the last value and the change, updated live (the sentence of explanation on the right has been removed); a rise in VIX shows in red (fear is rising)
• The day's mini chart is off by default: at launch each line costs one historical data request, which competes with the charts for IB's allowance of 60 requests per 10 minutes; when you want it, turn it on in Settings › General › Market strip › Mini chart (once on, the day's chart appears beside it; the dashed line is the previous close)
• After the cash indices close (overnight, pre-market and after-hours) they change automatically to the matching futures ES / NQ / RTY, so the overnight market can be seen with 23-hour trading too
• A click on any of them opens it in Trade; Settings › General › Market strip is the place where you change which ones show (at most 8), hide the whole strip, or turn on the mini chart (the Edit button at the right end of the strip, which led there, was removed at the owner's word on 2026-12-24)

Notifications (the bell; reference: Tape's notification panel):
• The number on the bell is the unread count; it turns red when something is urgent (lost connection, rejected order, an option at risk of assignment)
• The panel has two tabs: Notifications and Alerts. Notifications is grouped by Today / Yesterday and can be filtered by All / Unread / Trading / Connection; a click on an entry jumps to the matching place (fill → Filled, order → Orders, price alert → chart, option risk → option chain), ✕ on hover clears it, Mark all read marks everything as read, and the top right corner goes to Settings › Notifications
• Alerts: all price alerts (a switch to pause, delete, how far each is from its trigger), and below them the risk alerts computed automatically from the positions
• IB Gateway disconnected: a notice that does not go away by itself opens at the top right; it states since what time, to the minute, the prices and P&L on screen are frozen, that working orders stay live at IBKR, and in how many seconds Keel reconnects automatically; you can reconnect now or open the connection settings; when Keel is in the background, it also sends a macOS system notification. After the reconnect the notice turns green, says how long the connection was lost and what was caught up, and goes away by itself after 5 seconds
• The automatic restart of IB Gateway every night is recorded as an entry too, without interrupting you

Try it: click the bell → Simulate a lost connection at the very bottom → Reconnect now

## 2. Portfolio (Cmd-1, the default launch page)
Portfolio · positions and orders (⌘1, the default launch page)

As after signing in at IBKR, you first see all positions and working orders; Settings › General › Open at launch can change it to Trade or the last page

• Four tabs at the top: Positions / Orders / Filled / Cancelled; each fills the whole page, so orders no longer take room from the positions
• Account figures: net liquidation, day P&L, unrealized, realized today, excess liquidity (with a thin cushion bar below it, green / yellow / red), buying power; in small type on the row below: cash (a negative figure is marked "margin loan"), stock value, option value, initial / maintenance margin, leverage, accrued dividends, with explanations on hover; while What if is open, all of these show → the scenario value
• The positions table updates live all the time, and the "Last" cell flashes green / red when the price changes; while it is sorted by a column that changes, the row order is locked as long as the pointer is over the table (a line at the top says so): only the numbers update, and the rows are sorted again after the pointer leaves, so you do not click the wrong row
• You choose the columns yourself: Columns in the toolbar opens the column chooser. The table offers the columns of Tape under Tape's names, and Diluted cost besides, in the groups Position / Quote / Dividends & earnings / Statistics / Risk / Short selling / Options / ETF / Contract. On the left are the columns shown now (hold and drag to change the order, ✕ hides one), on the right a field that finds a column by its name and the columns that can be added; Reset to Default restores the defaults: Symbol, Position, Avg cost, Diluted cost, Last, Day P&L, Unrl. P&L, Value, % of net liq, Earnings. A name is short; what has to be said about a column stands in the help of its head. A cell is empty where a column has no meaning for the position, and shows – where IB has not sent the value. The table header follows the same rules as Tape: hold a column name and drag it sideways more than 4px and it starts to move; the original column fades, a floating column name follows the pointer, a blue vertical line marks where it will land
• Click a column head to sort; group by underlying with subtotals (NVDA = stock + options); show only stocks or only options; a totals row at the bottom
• A position that has a working order shows it right beside the name (such as NVDA "Sell stop 172.00"); a click on it jumps to Orders and shows only that symbol
• Hover over a position row and Add / Reduce / Close / Options appear on the right: Close opens the review directly, with a reminder that the stop attached to this position will be canceled
• Orders (working orders that have not filled yet): distance from the current price, partial fill 150 / 400, modify / cancel (cancel asks for confirmation once more), cancel all takes two clicks; Filled: fill price, exchange / overnight, commission, realized P&L
• What if… opens the stress test on the right; a click on a row selects only that row, and What-if draws one line for this underlying's stock + options combined

Try it: click the working-order tag beside NVDA → cancel the order → go back to Positions → hover over MSFT and click Close

• Filled shows the fills of the current New York day (number of fills, commission, realized P&L above them); IB Gateway gives no others. It starts anew at midnight ET
• History shows the trades of imported activity statements of IBKR (CSV): grouped by month with number, realized P&L and commission; columns Date (ET), Symbol, Side (Bought, Sold, Expired, Assigned, Exercised), Qty (with fractions), Price, Amount, Commission, Realized P&L; a search field for one symbol; the period that is covered, with the list of the imported statements; a line that names days that are not imported yet; Replay This Moment on a row. In the gallery one tile for a trade date
• Import Statement… opens a window with three steps (sign in to Client Portal; Performance & Reports, Statements, Activity Statement; Custom Date Range, Download CSV) and a place for the file. Trades that are there already are not added twice. A wrong file is named, with the step that helps
• Cancelled shows only the current day's canceled orders that IB Gateway gives, with the time and the reason in IB's own words; Keel does not save older ones itself, and the page says so (since 2026-12-22: what the interface does not give is left out)

## 3. Trade: watchlist, chart, day replay (Cmd-2)
Trade · watch the market, rewind, place orders (⌘2)

• Watchlist on the left (changed 2026-12-22): only one list shows at a time, and the list's name is the title. Click the title and change the list in the popover of lists that opens (All / Held / Mine / Macro / Semis / Index ETFs / With alerts, each followed by its count; those of an IB scanner carry an IB mark), so however many lists there are, none has to be expanded one by one; ← → goes to the previous or next one. Mine, Macro and so on are the same objects as the sets in Charts: change one side and the other changes too; Held is made automatically from the positions, and All is the stocks in all your lists plus the positions
• Every list can be sorted: click the column head Symbol / Last / Chg / Chg %; numbers go from the largest first (Symbol from A to Z), another click reverses it, and the third goes back to your own order; sorting is no longer in a menu (the column heads are enough). Each list remembers its own sorting. A scanner list replaces Chg with its own figure (volume, multiple of the usual volume, gain at the open, IV); unsorted, it is in IB's ranking
• The order is changed by holding and dragging with the mouse: a stock by its row, a list in the popover of lists; the menus have no Move Up / Move Down (⌥↑ ⌥↓ on the keyboard stay). In a sorted list nothing can be dragged: a note says Sorted by …, with the button My Order beside it; a scanner list follows IB's ranking, and its order cannot be changed
• You manage the lists yourself: New List, New Scanner List and Manage Lists… are at the foot of the popover of lists, the only place for them in the window (File in the menu bar at the top also has New List… and Manage Lists…). A right-click on a list's name or on a row of the popover of lists has only what concerns that list: Rename / Delete List… (for an automatic list it is Hide List); there is no … button beside the title. In Manage Lists, a whole row is dragged to reorder, the pencil renames, and a list can be deleted and shown / hidden. Before deleting it asks for confirmation and states how many stocks are in no other list; the Charts set of the same name is deleted too, and this can be undone. All, Held and With alerts are automatic: they cannot be renamed or deleted, only shown / hidden
• Columns: symbol, last price, change amount (Chg), change % (Chg %). Dot = held, bell = has an alert
• Columns can be dragged and resized: hold a column name and drag it sideways more than 4px to move it (Symbol stays fixed as the first column), and a blue line marks where it will land; drag a column's left edge to resize it, within limits for each column (Last 48–132, Chg 44–120, Chg % 48–120px); Symbol takes the remaining width, at least 72px; the width shows while you drag, and at the limit it says min / max / no room; a double-click on the edge restores the default, Esc undoes it, and a right-click on a column head has Reset Columns. The sidebar is 264px wide and can be dragged to 212–340px; when it is narrower than 248px, Chg is hidden first (when the list is sorted by Chg, Chg % is hidden instead, so the sorted column can always be seen)
• Right-click a row (no hovering to find buttons): the menu opens at the pointer, and upward near the bottom; Open in Charts, Option Chain, Buy…, Sell…, Add Alert…, Move to List, Remove from List. With + on the right of the title (or A), you type a symbol or a company name in the title's place, ⏎ adds it, and you can go on to add the next one; ⌃⌘S collapses the sidebar
• Intervals (reference: Tape): seconds (1s–45s), minutes (1m–30m), hours (1h–4h), day / week / month / quarter / year, and the ranges 1M, 3M, YTD, 1Y, 5Y, Max. The toolbar holds only the common ones; click ★ in ▾ to pin one to the toolbar
• Moving averages MA 5 / 10 / 20 / 50 / 200; volume can be turned off. Volume bars are green / red for up / down (as in Tape)
• Reading one candle: the row above the chart shows the time, open, high, low, close, change and Vol of the candle under the pointer; one click pins it (Pinned), it stays when the pointer moves away, and its volume bar lights up with the number on it; another click or Esc unpins it. The volume area can be clicked directly too
• The highest and the lowest price in the visible range are each marked with a leader line and the price (as in Tape), and they follow when you pan or change the interval. When there are not enough 1h or 4h candles, the days before are added in front automatically, with date separators between them
• Measure: ruler, price range, time range; Patterns: triangle / wedge / channel, Elliott wave (3 · 5 · 8 waves, with rule checks), head and shoulders / double top and double bottom (neckline and target price). Drag over a stretch of the chart to get the result; Esc exits
• The timeline can replay any past trading day: ‹ › or ⌥← ⌥→ goes one day at a time, and a click on the date opens the calendar: each cell is that day's P&L, a deeper color is a larger amount, holidays are grayed out, ½ is a half day
• The timeline can be collapsed: ⌄ at the top left or ⌘⇧R; collapsed, only one row is left (date, that day's P&L, number of events, Live / Back to today) and the chart gets taller; another click expands it
• The "This moment" card at the bottom of the right column appears only during a replay (a past day, or today dragged back away from Live) and shows what happened near the playhead; it does not show while live, and the right column is all for the positions
• While a past day is replayed: the title shows Replaying, and Buy / Sell are grayed out; the candles, the news and the events are that day's; Back to Today, in the toolbar, returns to today. Positions, orders and fills are known for today only: for an earlier day the Portfolio tabs say so, and only History stays
• Past days: the candles come from IB's historical data, the trades from imported statements; there are no positions, orders, fills or P&L of an earlier day. The calendar is a plain month in which a dot marks the days with trades
• Trading hours are data, not hard-coded: they are read from the contract trading hours that IB returns, so a later change to 23-hour trading needs no change in the code

Try it: Play → change the interval a few times, drag a wave, click the calendar to go back to a day last month

## 4. Trade: the order ticket
Trade · with the order ticket open

• Press B / S on the Trade page, or click Buy / Sell anywhere: the right column becomes the order ticket, and three lines appear on the chart at the same time: entry, stop, target
• Drag the labels of these three lines up and down to change the prices directly, and the numbers in the ticket follow; the area between the stop and the target is filled red / green
• Three ways to set the quantity: Shares / $ / Risk $ ("lose at most $500 on this trade": the number of shares is computed automatically from the distance between the entry and the stop)
• The bottom of the ticket shows the effect live: the share of net liquidation, the position and the average price after the fill, the buying power left, the loss if the stop is hit, and the gain in R at the target
• Trading hours: Regular / + Pre-market and after-hours / + Overnight; a market order fills in regular hours only, and a note says to use a limit instead
• ⏎ opens the review (the same review sheet; Confirm can be clicked only after 0.6 seconds, and risks must be ticked); after you confirm, it becomes a solid Working line, and in Working you can modify the order (back on the chart, by dragging) or cancel it

Try it: Play → drag the stop line, switch to Risk $, Review → Confirm

## 5. Charts: the multi-chart grid (Cmd-3)
Charts · the multi-chart grid you put together yourself

• The charts always fill the whole page: 1 / 2 / 3 in one row, 4 as 2×2, 5–6 as 3×2, 7–9 as 3×3, 10–12 as 4×3, 13–16 as 4×4; when the last row is not full, its charts are widened automatically, with no gap left
• Symbols are added with "+ Add symbol" in the toolbar (or A), which takes no place in the grid; search by symbol or company name, ⏎ adds one after another, at most 16, and the button shows 9/16 beside it; any stock, ETF, future or index that can be found at IB is allowed
• With up to 4, every chart shows full candles; with more, they are sparklines, and the Lens enlarges them to show candles
• Hover over a chart and ✕ at its top right removes it; you can create several sets (+), such as My grid and Macro, which are the same objects as the Watchlist lists on the Trade page; Held / With alerts are automatic sets that follow the account
• Lens: point at a chart, and its row and column are enlarged to full candles; a click pins it, the arrow keys move it; Arrange can reorder by change, by nearest to an alert, or by position size
• What each chart shows (reference: TradingView's multi-chart layout):
  – Title: symbol, last price, the day's change, interval (a small button; a click changes to the next one); outside regular hours it is marked Pre-market / After-hours / Overnight (the time in the prototype is during regular hours, so this cannot be seen now); hover over the symbol for the company name
  – Large charts have one more row, the readout: the time, open, high, low, close, change and Vol of the candle under the pointer; when the pointer is on none, it is the latest candle, marked Latest. Small charts show the time and the close on the right of the title
  – Crosshair sync: point at a candle in one chart, and the other charts draw a dashed line at the same moment; different intervals are aligned by time too (a 15-minute chart lands on the candle that contains that moment, a daily chart on that day)
  – Lines: the average price of the position (solid blue, labeled Avg and the number of shares), working orders (dashed, buy green / sell red, labeled with type, price and quantity), alerts (dashed yellow); large charts have labels, small charts only the lines
  – Price axis: the last-price label + the time left until this candle closes (for a daily candle, the time until the market close), with a dotted line across the chart; the highest and the lowest price in the visible range are marked with leader lines; at the bottom is translucent volume
• 1m / 5m / 15m / 1h / 1D in the toolbar changes all charts at once; Sync ▾ can turn off "Interval" sync and "Crosshair" sync separately; with interval sync off, each chart can have its own interval
• IB Gateway disconnected: every chart is marked Frozen, the last-price label turns gray, the countdown stops at Frozen, and a notice at the top states since what time it is frozen and that working orders stay live at IBKR; you can reconnect now (in the prototype, ⌘⇧D simulates a lost connection)
• Pop out: the current set pops out into its own window (the one on the right), which can be dragged to another screen; the main window goes on showing Trade / Portfolio as usual, and the tab of this set carries ⧉
• The child window has Keep on top and Back to main window; several sets can be popped out at the same time, and each remembers its own place and size
• The sets and the watchlist lists of Trade are the same objects (Mine / Macro / Semis / Index ETFs): double-click a set's name to rename it, right-click → Rename / Pop Out / Delete Set… (for an automatic set it is Pop Out / Hide Set); hold a set tab and drag it left or right to change the order (since 2026-12-22 the menu has no Move left / Move right). Rename, reorder or delete on either side, and the other side follows. Held and With alerts are automatic and can only be shown / hidden
• The set tabs take only one part of the toolbar: those that do not fit go into a pull-down at the end (+2), and when all of them fit there is no such pull-down; creating and managing are in the sidebar's popover of lists

Try it: Play → move the pointer over NVDA and watch the crosshair in the other charts → turn off Interval in Sync, click the interval of AAPL to change it to 15m, and point again → ⌘⇧D simulates a lost connection

## 6. Options: chain and strategy builder
Options · option chain + strategy builder

It is not in the top navigation: open it from Options in the chart header of Trade, from Options on hover over a position row in Portfolio, or by typing a symbol in ⌘K; what opens is the option chain of that stock

• At the top: the current price of the underlying, IV, IV rank, and the expected move ±$ computed for the selected expiry date
• The expiry dates are a row of chips, each with the days left and the expected move for that date; ← → changes the expiry date
• Option chain: Call on the left, Put on the right, strikes in the middle. The in-the-money area has a light background; the current price is a blue line inserted in the middle of the chain; the ±1σ expected move is marked with two dashed yellow lines, and the strikes inside the range have yellow bars on both sides
• Contracts you already hold are marked right on the strike (Jan 16 200C shows +5); those with a working order are marked W
• Click Ask = buy this leg, click Bid = sell this leg; another click on the same cell adds to the quantity, and a click on the opposite side offsets it
• On the right is the strategy builder: the side and the quantity of each leg can be changed, and each leg can be deleted; a template can also be applied with one click. Covered call and protective put directly use the 600 shares of NVDA you hold
• Payoff chart: the solid line is at expiry, the dashed line is today; the yellow band is the expected move; the yellow dots are the breakevens. Moving the pointer over the chart shows "how much you gain/lose when NVDA is at X"
• Nine cells below: net debit/credit, largest profit/loss, breakeven, chance of profit, buying power used, Delta / Theta / Vega; a note points out a naked short Call, a possible assignment, and an expiry within 8 days
• It is submitted as one combination order at the net price and confirmed in the same review sheet
• Stock: Buy shares / Sell shares at the top go to the order page; the current-price row in the middle of the chain has Buy 100 sh / Sell 100 sh, which add a stock leg to the strategy, so you can build a Buy-write (buy the stock and sell a Call at the same time) or a Collar

Try it: click Iron condor → move the pointer over the chart → Review

## 7. Notifications: the full reading page (Cmd-Shift-N)
Notifications · the full reading page (⌘⇧N)

The bell panel is for a quick look; to read in detail, click See all at the top right of the panel, or press ⌘⇧N, to come to this full page.

• Left column: Needs action / All / Unread, and below them by type: Fills, Orders, Rejected, Price alerts, Option risk, Connection, Keel
• Needs action is open by default: it holds only what can still lose you money (a rejected stop order, an option that expires today and is in the money). When you are done, click I've handled it, or go straight to the action, and it leaves this list
• Middle column: grouped by Today / Yesterday / This week; unread ones are bold with a blue dot, and those that need action have a red bar on the left
• Right column: everything about one notification. One sentence that says what happened → what to do → buttons that go straight there (Fix and send again, Open the option chain…) → table of details → timeline
• A price alert comes with the chart at that time and the alert line; a lost connection comes with a timeline that shows how long it was lost, how many retries there were, and whether any fill was missed meanwhile
• Keyboard: ↑↓ switches the notification, ⏎ runs the main button, U read/unread, ⌫ deletes
• Deleting a notification does not delete the trading record: the fills and orders are still in Portfolio; notifications are kept on this Mac for 90 days

## 8. Shared rules (never change these)
- Portfolio is the default launch page; the owner must see ALL positions and working orders at a glance right after launch, as in IBKR's own apps.
- PAPER / LIVE and the account are always visible. No always-on connection indicator: a lost connection is announced by a notification that does not go away by itself, and by "Frozen" marks on prices.
- Sending an order always goes through the same review sheet: PAPER / LIVE and the account at the top; a plain-language summary; IB what-if margin and commission; warnings that must be ticked; the Confirm button arms 0.6 s after the sheet appears; Return confirms, Esc cancels. Nothing ever sends an order in one click or one keystroke.
- Trading hours are data from IB contract details, not hard-coded: overnight 8:00 PM to 3:50 AM ET, a 10-minute break, pre-market 4:00 to 9:30 AM, regular 9:30 AM to 4:00 PM, after-hours 4:00 to 8:00 PM.
- Day replay: any past trading day can be replayed (bars from IB historical data, trades from imported statements). While replaying, Buy / Sell are disabled; "Back to Today" in the toolbar returns to live.
- Watchlist lists and Charts sets are the same objects (rename or reorder in one place and the other follows). "All" and "Held" are automatic.
- Since 2026-12-22 (owner) the sidebar shows one list at a time, every list sorts by symbol, price, change and change %, and no menu has a command that only does what dragging does (sections 3, 5 and 9.7).
- Every feature must be buildable on the IB Gateway API plus Keel's own local computation and storage. Say so in the UI where a user might wonder ("Keel watches this while it is open", "sent to IB as a price-conditioned order", "computed by Keel from IB daily bars").
- English UI copy, no emoji, tabular figures, calm visuals. Do not imitate the look or mechanics of other trading apps.

## 9. Addendum of 2026-12-13 (four later instructions of the owner and one clarification; where sections 1 to 8 differ, this section wins)
The owner-facing wording was written for the notes on the canvas and is translated here; it is new and not yet confirmed by the owner.

### 9.1 Scope: stocks and options only
Only US stocks (ETFs included) and their options. Futures, forex, bonds, crypto, funds and multi-currency are all left out: they no longer appear in lists, search, sample data, settings or UI copy.
- Market strip (section 1): SPX / NDX / RUT / VIX by default, read-only, as background information; "US 10-year Treasury" is removed. Outside regular hours, SPX / NDX / RUT change to the matching ETFs: SPY / QQQ / IWM (they trade at night too), and the strip says that they are ETFs; VIX shows its last value and is marked Closed. They no longer change to the futures ES / NQ / RTY.
- Not yet put to the owner: the market-strip line above is the assistant's reading of "stocks and options only" (the four indices stay as read-only context; the 10-year yield and the futures go). The owner has neither been told nor asked.
- "+ Add symbol" in Charts (section 5) and adding to the watchlist: any stock, ETF or index that can be found at IB (an index is read-only; no orders can be placed on it).
- Section 8 "Trading hours are data …": the hours quoted there are superseded by `docs/HOURS-SPEC.md`.

### 9.2 The order's trading hours (replaces the "Trading hours" line of section 4; since 2026-12-22 with IBKR's three choices)
Trading hours: one of three choices, the ones IBKR's own order window has since 2026-12-17: Regular hours / Extended hours / 24/7 (day and night, weekends too). "Early" and "Early + Day", which stood here before, are gone at IBKR as well.
• Beside each choice is a "trading-day coverage bar": from 8 PM the evening before to 8 PM that day, divided into the five segments Early, Overnight, Pre-market, Regular and After-hours; the segments this choice covers are solid, and "now" is marked; one sentence below states when this order starts and when it ends. A weekend is one short segment, at the end of Friday's bar and at the beginning of Monday's
• Choices that do not combine are not hidden: they are grayed out, with the reason stated (24/7 takes only limit orders, DAY or GTC, and cannot carry a stop and target / iceberg / condition / good-after time; FOK / OPG work in regular hours only; 24/7 needs an IB Gateway with server version 228, and a stock that IBKR trades around the clock). No choice is ever changed silently
• Options trade in regular hours only: this field becomes one read-only line of explanation
• An order that is already working cannot change its trading hours (IBKR's rule): the only way is to cancel it and place it again, and the interface says so
• When Extended hours is chosen for a market order, a note says: a market order fills in regular hours only; use a limit to trade outside them
• The trading day starts at 8 PM the evening before: day P&L, the groups in Filled, the day separators on the charts and the replay timeline all go by the trading day; a fill on Thursday at 8:14 PM belongs to Friday
• Session names for quotes: Weekend / Early / Overnight / Pre-market / Regular / After-hours / Closed; "Early" and "Overnight" are only names of parts of the night, not order choices
• A fill at the weekend belongs to Monday
Full rules, sentences and the mock model: `docs/HOURS-SPEC.md`.

### 9.3 Where older fills come from (settled on 2026-12-22: from imported activity statements only, tab History; what follows is the state before)
IB's request for fills has a new parameter, "last N days (at most 7)" (only from server version 200 of the protocol; Tape does not use it at present), but IB's own documentation still says: IB Gateway returns only the current day's fills. The two statements contradict each other. (Tried on the paper Gateway in the night of 2026-12-23: only the current day comes back, `docs/dev/GATEWAY-FACTS.md`.) The design was made to hold in both cases: Keel asks IB for the last 7 days; Filled marks for every day where that day's data actually comes from (IB Gateway / Keel's own records / IB statement), and none is passed off as another. In Cancelled, still only the current day's orders come from IB Gateway.

### 9.4 The lock screen is redesigned
The earlier lock screen is redone as a whole (the original layout and style are not kept). The behavior does not change: no status information of any kind is shown; the clock has two-digit hours, and its colon is on the window's horizontal center line; Touch ID or a 6-digit PIN, and unlocking goes straight back to the interface as it was. Several designs are offered to choose from. Details: `docs/LOCK-SPEC.md`.

### 9.5 The top bar in the Liquid Glass round (canvas page r11)
- The Lock button stays in the window toolbar (on 2026-12-05 you asked explicitly: "the lock button has to be added"): one click locks at once; the Keel menu has Lock Keel (⌘L) as well.
- Settings no longer has a toolbar button: the rule of macOS 27 is that settings open only from the app menu (Keel › Settings…, ⌘,). This differs from r6 (which has a gear at the top right); it is a point where Apple's rules and the original design disagree, and it needs your confirmation; if the gear button is to stay, it can be added back.
- Unchanged: the current trading session, PAPER / LIVE and the account are always visible in the window; the notification bell is in the toolbar; the IB Gateway connection status is not shown all the time; there is no light/dark switch button.

### 9.6 Other changes from sections 1 to 8 in the Liquid Glass round (canvas page r11)
They follow Apple's macOS 27 rules (`docs/LIQUID-GLASS-RULES.md`). The owner was told of the first four in a progress message on 2026-12-06 and has not answered; each can be reverted.
- Settings: Keel › Settings… (⌘,) opens a separate settings window, with one page per category; in r6 it is a page inside the window.
- Lost connection and reconnect (replaces the kind of notice in the "IB Gateway disconnected" item of section 1; since 2026-12-24 in place of the banner): a capsule comes out of the bell and stays there as long as the connection is away: "Not connected / since 1:52 PM · attempt 2", with Reconnect; a click on it opens the connection settings; Frozen is marked beside the prices, and the bell records an entry. After the reconnect it says "Connected again", how many fills were caught up or that nothing was missed, and goes by itself.
- What Keel has to say (since 2026-12-24, in place of the lines at the top of a page and of every Undo beside an action): a small capsule grows to the left out of the bell and goes back by itself after a few seconds (`design/mockup-src/app/parts/notice.js`). Nothing has to be closed by hand. What the person did and can see is not told; nothing is told about Settings. Undo stands only in the menu Edit (⌘Z).
- Shortcut to collapse the watchlist: ⌃⌘S (the system's standard sidebar shortcut); in r6 it is ⌘⇧W (which closes the window on a Mac).
- Important information and controls are not placed at the very bottom edge of the window (the bottom edge of a window is often dragged off the screen).

### 9.7 The lists in the sidebar (owner, 2026-12-22)
The owner asked for lists that each sort by symbol, price, change % and change amount, for a design that still works with many lists (no opening one by one), to keep the existing sorting, and to take out menu commands that dragging replaces; at 1:42 also the sorting in the menu, because the column heads sort; at 1:46 to look for commands with several entries, such as Manage Lists, and to take duplicates out (the words are in `docs/DECISIONS.md` of the repository). The lines on lists in sections 3 and 5 were rewritten that night after the prototype; their wording is the assistant's and not yet confirmed by the owner. The rules in detail: `docs/dev/ANSWERS.md` of the repository.

### 9.8 Two accounts (owner, 2026-12-22)
The account and PAPER / LIVE under the title are a button. It opens a popover with the accounts Keel knows: PAPER or LIVE, the masked number, where the IB Gateway of the account is; the current one has a check mark. The same choice stands in the menu bar (Keel › Account).
- Kept apart, by the account number that IB Gateway names (never by port or address): positions, orders, fills, cancelled orders, account figures, margin and what-if; the history of trades; notices about fills, orders, rejections, option risk and margin; alerts on a position, an order or an account figure; the risk per trade.
- Common: candles, trading hours and contract data; lists, lock screen stocks; price alerts and every other alert on a symbol; notices of price alerts, the connection and Keel; settings, layouts; the PIN.
- Before LIVE Keel asks ("Orders you confirm there are real and use real money."); back to PAPER it asks only when an order is being written. The numbers of the old account go first, then the new ones appear. An order that was not sent is closed.
- When IB Gateway is signed in to another account, Keel shows that account at once, and one line says so.
- A statement is filed under the account whose number it carries. When another account is shown, the History page says where the trades went.

### 9.9 Another Mac (owner, 2026-12-22)
Export for Another Mac… makes one file, `Keel, <date>.keel`; Import from Another Mac…, or a double click on the file, takes it in on the other one. Both stand in the File menu and in Settings › General, group Another Mac. It works back and forth for as long as somebody likes. No iCloud.
- In the file: lists, alerts, lock screen stocks, settings and layouts, imported trades. Not in it: the PIN and the settings of the lock, the address of IB Gateway, notices, orders, positions, candles.
- An import adds what is new. Lists are joined symbol by symbol; of two versions of one alert or setting the newer one stays; trades are not added twice; what was deleted later stays deleted.
- The import window says from which Mac the file is and when it was saved, and what is new for lists, alerts, trade history, settings and layouts; when nothing is new it says so. Afterwards one line says what came.

### 9.10 The log (owner, 2026-12-23)
Keel writes down what happened, so that a fault can be explained afterwards: a file for each day in its folder on this Mac, kept for 30 days and at most 500 MB. What the person did, every order from the window to the fill, what IB Gateway was asked and answered, alerts that sounded or stayed silent and why, and every error. Prices are counted, not written; the last minutes are kept completely.
- Not in it: the PIN, account numbers (an invented one stands for each), typed text other than orders, the address of IB Gateway. Orders, positions and amounts are in it. Keel sends nothing.
- Settings › Data Budget › On This Mac shows its size and opens the folder in the Finder.
- Help › Note a Problem… takes one sentence ("What was wrong? If it was earlier, say when.") and, if wanted, a picture of Keel's windows, and puts the last minutes aside. Save and Export… makes one file of it for somebody else.

### 9.11 About and new versions (owner, 2026-12-26)
- Settings › About shows the version, Check for Updates and what is new. The notice at the bell and Keel › About Keel lead there. No window comes up by itself.
- Update downloads the new version, proves that the same maker signed it, closes Keel and opens the new one at the same page and symbol. If it does not stand within a minute, the old one is back.
- What does not hold is refused: "0.0.2 could not be verified", with Try Again.
- A copy without a certificate opens the release on GitHub.
