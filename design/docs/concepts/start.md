# Start Page
Go anywhere from one field, come back with Back. Your book is the start page.

## Organizing idea
Browser logic: one content area, Back / Forward, and a unified field in the toolbar centre that is both address and order line. Every drill-down (symbol, chain, list, order, past day) is a page you go back from; the start page (Portfolio) holds account, positions and orders; lists live in a favourites bar. Problem: look-ups branch from the book and must return to it; Back restores scroll, selection and tab.

## Why it is new
Closest: "Columns" (path kept on screen as panes) and "Tabs" (parallel documents). Start shows one page with linear history, no tabs, and a typeable address (`nvda/options/jan16`, `@10:30`, `semis`). Neighbours: Harbor has a sidebar watchlist, Start none; Sentence parses orders without address or history; Transport makes time a window control, Start makes a past day a page; Navigator keeps orders in a sidebar tab, Start on the start page.

## Shell (1440 x 876 window under the 24 px menu bar; y from window top)
- Toolbar 0-52, no background. Window controls x 19-79; glass [Back | Forward] x 96-168 (hold for history); bare status x 184-400 "U...4821 PAPER" over "Day +1,809.90"; unified field x 460-980 (520 x 36; Cmd-K or Cmd-L); trailing glass [bell (badge) | ticket toggle (badge while a draft exists)] x 1236-1324; prominent "New Order" x 1336-1424 (N).
- Favourites bar 52-84, opaque, joined to the scroll edge effect: lists as plain small buttons (Held, All, Mine, Macro, Semis, Index ETFs, folder IB Scanners >, ">>" overflow); trailing the market strip SPX NDX RUT VIX US10Y (SPY / QQQ / IWM outside regular hours), Edit.
- Inspector: edge-to-edge glass x 1160-1440, full height; the order ticket only; opens on B, S, N, an order line or Add / Reduce / Close; content is then 0-1160.
- Portfolio (address "Portfolio"): account tiles 96-184 (hero Net liquidation 300 wide; Day P&L, Unrealized, Realized today, Excess liquidity with capacity bar, Buying power); footnote line 190-206 (cash or "margin loan", values, margins, leverage, dividends; hover explains); tab view 214-242 Positions | Orders | Filled | Cancelled, Stocks / Options, Columns..., What If; table from 242 (24 px rows): positions grouped by underlying with a Working column of order chips ("Sell stop 172.00 x600"), group "Working, no position", total (ends near 580). Shelf 596-756: up to four small tiles (Fills, 7 days; Alerts near trigger; Next events; Lists), hideable. The shelf yields, the table never: a longer book pushes the shelf below the fold.
- Trade = symbol page ("NVDA"; Cmd-2 reopens the last). List pane x 0-240 (opaque, the list you came from; hides while the ticket is open). Header 84-132: quote + session tag, Buy, Sell, Options, Alert, more. Chart bar 132-164. Day timeline 164-212 above the chart, collapsible to 28. Chart 212-876. Symbol column x 1140-1440 (860-1160 with ticket): position card, tabs Book | Tape | News | Facts.
- Charts = a list page in Gallery (Cmd-3 opens the current list so). List bar 84-116: name, "IB scanner" tag, [List | Gallery], Columns..., Add Symbol; in Gallery intervals, Sync, Lens, Arrange, "9 of 16", Open in New Window. Grid 116-876.
- Options ("NVDA / Options / Jan 16"): header 84-140, expiry chips 140-176, chain x 0-1060, builder 1060-1440. Notifications (Shift-Cmd-N): filters 0-220, list 220-700, detail 700-1440; the bell popover's See all opens it. Order page: life cycle, fills, IB messages. Lock: Keel > Lock Keel (Ctrl-Shift-Cmd-L; Cmd-L is the field).

## Menu bar additions
- View: Back, Forward, Start Page (Shift-Cmd-H), Recently Visited >, Open Location... (Cmd-L), Show Favourites Bar (Shift-Cmd-B), as List / as Gallery, Show List Pane, Customize Start Page..., Show Ticket (Opt-Cmd-I), Open in New Window.
- Trade: New Order (N), Buy (B), Sell (S), Add / Reduce / Close Position..., Add Stop and Target..., Review Order... (Cmd-Return), Show Draft's Page, Discard Draft, Go to Time... (Cmd-T), Return to Today.

## Glass map
- Glass: [Back | Forward], the field, [bell | ticket], New Order, the ticket inspector, the suggestion list, the bell popover, menus. No sidebar, no chart cluster.
- Opaque: favourites bar, tiles, tables, list pane, chart, timeline, symbol column, chain, sheet, lock backdrop.
- Beneath glass: tables and list pages pass under the toolbar only while scrolling (uniform backing with the favourites bar and pinned header).

## Signature interactions
1. **The field knows where you are.** Problem: which symbol and moment am I seeing? Idle: page icon, title ("NVDA - NVIDIA Corp"), session capsule ("Regular, closes 4:00 PM", "Pre-market, trade date Tue", "Replaying Dec 8"). Typing searches live: Top hit, Symbols ("held 600"), Pages, Order, Commands. Esc restores the title.
2. **Order lines are recognised, never sent.** Input starting with a verb or symbol + quantity gets a leading "Order" token; the first suggestion becomes a parse card: sentence, % of net liq, risk to stop, IB preview after a pause, warnings. Return opens the symbol page with the ticket filled and lines drawn; Cmd-Return opens the review sheet.
3. **Back means back.** Each page keeps scroll, selection, tab, interval and expiry; Back restores them. Tab switches, sorting and intervals are not entries. Cmd-click opens a new window.
4. **Favourites bar = the lists.** Click opens the list page; double-click renames; drag reorders; drop a row on a list adds it (Opt copies); right-click Rename / Move / Manage / Delete. Removals undo (Cmd-Z, inline Undo).
5. **List or Gallery.** Watchlist and Charts set are one object, so one page: a full-width watchlist table (relative volume, earnings chips optional) or the approved grid with Lens, Sync, Arrange. Return opens the symbol page with the list pane; Opt-Up / Opt-Down steps through the list.
6. **The draft travels with the window.** The ticket is window state: navigating keeps "Draft: Buy 88 AMZN"; on another symbol's page its header reads "AMZN, not this page. Show AMZN". A second ticket parks the first in the header's Drafts pop-up (max 3). Discard is undoable.
7. **Time is part of the address.** `@10:30`, `@last tue`, `nvda @dec 8 10:30`, or a day in Filled / a date in the timeline opens a day page: capsule and title read "Replaying", Buy / Sell off with the reason; Back returns to live.

## Trading hours
- Ticket: "Trading hours" pop-up with four rows, Regular hours (RTH only), Extended hours (Outside RTH), Early + Day, Early, each printing its next window from contract hours ("Sun 21:00 - Mon 20:00 ET"). Under it a 248 x 8 coverage bar for the trade date 20:00-20:00, segments Early | Pre-market | Regular | After market: covered filled in accent, others outlined, a "now" caret; status line "Starts 09:30 ET Mon" or "Working now until 20:00 ET".
- Inert rows stay dimmed with the reason as a second line ("The Early session takes limit orders only."); an edit that invalidates the row returns it to Regular hours, reason shown. Working order: read-only, "Trading hours cannot be changed on a working order. Cancel and re-enter it." Options: one line "Regular hours only, 09:30 - 16:00 ET".
- Order-line tokens `rth`, `ext`, `early`, `early+day`.
- Quote session: the field capsule names the page symbol's session (and trade date when it differs). Price cells outside Regular carry a 10 pt tag "Pre", "After", "Early" or "Closed", larger in the symbol header; chart session bands, day separator at 20:00.

## The three critical moments
(a) Against you. At launch NVDA reads -2.4% with chip "Sell stop 172.00 x600, 1.1% below". Tighten: click the chip, the ticket opens in modify mode on the start page; type 176.5 (or drag the line on NVDA's page); Cmd-Return; Return once armed. Close: hover the row, Close; tick "cancels the stop", Return. No page change.
(b) Planned trade. Cmd-K `buy amzn risk 500 @217.6 stop 212 target 228 ext`. Card: "Buy 88 AMZN limit 217.60, stop 212.00, target 228.00 (one cancels the other), Extended hours, risk 495.44, 1.8 R" and "Stop works 09:30-16:00 only. Use Stop Limit". Return opens AMZN with ticket and three lines; switch to Stop Limit, read the IB preview, Cmd-Return, Return.
(c) 10:30 / last Tuesday. `@10:30`: the start page becomes "Portfolio @ Today 10:30", read-only, timeline on top; click NVDA for its chart at 10:30 with fills and news pins. `@last tue` or "Tue Dec 8" in Filled; labels "from IB" (7 days), "IB statement", "recorded by Keel". Back twice returns to live.

## IB-backed data and where it lives
- Start page: `reqAccountSummary` (Excess liquidity info: LookAhead, PostExpirationExcess, Cushion, SMA, day trades left); `reqPositions`, `reqPnLSingle`; order chips `openOrder` ("placed outside Keel"); Fills `reqExecutions` (7 days).
- Symbol column: Book `reqMktDepth` (a level click sets the limit), Tape `reqTickByTickData`, News `reqHistoricalNews` / `reqNewsArticle`, Facts (ticks 165, 456, 236, 106, IV vs HV). Chart: VWAP, `reqHistogramData`, fill markers, earnings (est.) / ex-div.
- IB Scanners folder: `reqScannerSubscription` (rank column; opens as Gallery). Ticket: `whatIf` preview; under "More from IB" TRAIL, bracket OCA, TIF / GTD, Adaptive, one condition. Bell: IB bulletins. Data budget in Settings.

## Lock screen
- The toolbar empties but for the window controls. Deep petrol-teal backdrop with depth: three large rounded page silhouettes (history cards) recede behind one another, mint-edged, softly blurred. Clock centred, SF Pro Rounded semibold 120 pt, tabular ("09:41"), colon on the window's centre line, y 438.
- Unlock: the unified field itself has come down from the toolbar to sit 64 px under the clock, a 360 x 44 glass capsule: Touch ID glyph leading, "Touch ID or PIN"; typing fills six dots; a wrong PIN shows "Wrong PIN" under it until the next key; Esc clears.
- Transition: on success the capsule rises back into the toolbar centre, the silhouettes fade, the page you left returns at its scroll position; Reduce Motion cross-fades. No status of any kind.

## Friendliness
- One place to type anything; idle, it says where you are and in which session.
- Back is always the way out; drafts never die. The book is home, one Shift-Cmd-H away.

## Apple patterns (rule sections)
Location field as principal item, back / forward leading (3); live search and suggestions (15); ticket inspector (5); tab view, List / Gallery in a pane bar (3, 6); review sheet (9); undo (15); new window by command (2); opaque tiles (1, 16).

## Wireframes
Main: start page at launch, ticket closed.
```
+----------------------------------------------------------------------------------------+
| ooo (<|>) U..4821 PAPER  ( [P] Portfolio . Regular, closes 4:00 PM ) (bell|tk) [New O] |
| Held  All  Mine  Macro  Semis  Index ETFs  IB Scanners> | SPX 6,842 +1.1%  VIX ..  Edit|
| | Net liquidation    | |Day P&L | |Unreal. | |Real.   | |Excess liq(i)| |Buy pwr |     |
| | 248,840.30         | |+1,809.9| |+27,904 | |+312.40 | |122,059 [==.]| |488,236 |     |
| +--------------------+ +--------+ +--------+ +--------+ +-------------+ +--------+     |
| Cash 41,220 . Stocks 198,410 . Options 9,210 . Maint. 61,400 . Leverage 0.9            |
| [Positions 8 | Orders 4 | Filled | Cancelled]  Stocks|Options  Columns..  What If      |
|  Symbol  Qty    Last          Chg%   Unreal.    Working                                |
|  NVDA    600    184.35        -2.4%  +4,890.00  [Sell stop 172.00 x600, 1.1% below]    |
|  AAPL    300    221.26        -2.1%  +2,028.00  [Sell lmt 238.00 x300]                 |
|  Working, no position: [Buy 20 META lmt 596.00]  [Buy 200 AMD lmt 134.00]              |
| +-Fills, 7 days----+ +-Alerts near------+ +-Next events--------+ +-Lists--------+      |
| | Today 3  +312.40 | | NVDA 180 (2.4%)  | | AMZN ex-div Dec 18 | | Semis +1.9%  |      |
+----------------------------------------------------------------------------------------+
```
Other state: an order line typed over the symbol page.
```
+----------------------------------------------------------------------------------------+
| ooo (<|>) U..4821 PAPER  ( [Order] buy amzn risk 500 @217.6 stp 212 tgt 228 ext| )     |
|                         +-----------------------------------------------+              |
| Held All Mine Semis     | ORDER                                         | SPX VIX Edit |
| +-Semis---+ NVDA 184.35 | Buy 88 AMZN limit 217.60, Extended hours      | Book|Tape|.. |
| | NVDA    | [1m 5m 15m  |  stop 212.00, target 228.00 (OCA) risk 495.44 | 184.40 1,200 |
| | AMD     | < Dec 14 >  |  4.1% of net liq . 1.8 R . IB preview: pending| 184.36   300 |
| | AVGO    |  candles    |  ! Stop works 09:30-16:00 only. Use Stop Limit| 184.35 ----- |
| |         |             | SYMBOLS  AMZN  Amazon.com  Stock  217.61      |              |
+----------------------------------------------------------------------------------------+
```

## Risks
- The field carries address, search, order parsing, time and session: its idle look must stay calm and a parse card must never look like a sent order.
- Too many history entries make Back tedious, too few make it surprising.
- With the ticket the symbol page is tight (chart 860); favourites and strip share one row.
- Hard as one board: per-page restored state, the parser, the lock morph.
