# The second walk through the opened app: what is still wrong

On 2026-12-22 in the evening three sessions used the opened app once more (main at `76e8d63`, simulated market), after the first repairs. Of 76 findings of the first walk that they repeated, 75 were gone and one was left in part (it is among these). What they found besides is here: 40 findings, five of them blockers. The steps are commands of the hidden hand (`docs/dev/hand/README.md`); a fresh copy of 1440 x 900 is meant unless they say otherwise. `Cause` is what the session read in the code of that evening. The pages Portfolio and Orders and the alerts were not walked again yet.

Rules for repairing one are those of `WALK-1.md`: repeat it first, repair the cause and not the one place, write a test that uses the window like a person, and try it with the hand at the end.

## A38: The window in front, the keyboard, the sidebar and the frame of Portfolio

### N1 · blocker · Command-Z while typing in the search panel, the add-symbol field, the shortcuts search or the note of an alert freezes Keel for good
- Steps: `key cmd+k; wait .5; type a; wait .3; key cmd+z (also: key a; type aap; key cmd+z | key ?; type lock; key cmd+z | menu Trade > Add Alert…; click 1100 600; type hello; key cmd+z)`
- Expected: Undo takes back what was typed, as in every macOS text field; docs/dev/reports/A21.md point 2: Undo goes to the text that is edited
- Got: The app never answers again: one core at 100 %, memory grew to 1.4 GB in about a minute in one case. Repeated from freshly opened copies, four different fields. It must be ended from outside, so a typed order or a working screen is lost. Not in the name field of New List and not in Quantity of the order window.
- Cause: Sources/KeelApp/MenuController.swift:50 calls undo; samples show the main thread staying in -[_NSUndoStack popAndInvoke] > NSUndoTyping undoRedo > didChangeText > controlTextDidChange. That handler (Sources/KeelUI/Controls/KeelInputControls.swift:288 and :942, Sources/KeelApp/Trading/CommandPalettePopover.swift:474) redraws at once and sets the look, placeholder and selection of the field being edited (KeelInputControls.swift:39-49 keepsEditing, used at :230 and :860; CommandPalettePopover.swift:409) in the middle of the undo. That these settings refill the undo stack is my reading, not proved.
- Sure: seen and cause read

### N2 · blocker · A right click goes through every sheet and question and works on the page behind it
- Steps: `menu Trade > Cancel All Orders…; wait .6; right 700 350 (also: key b; clear; type 250; right 60 290; click 90 427 | menu File > Manage Lists…; right 60 290; click 100 511)`
- Expected: What lies behind a sheet or a question cannot be used until it is answered, as the dimmed page and the dimmed menu bar say; a left click there does nothing
- Got: Over the question 'Cancel all 4 working orders?' the row menu of the position behind it opens (Add to Position, Close Position…). Behind the order window a right click on the dimmed sidebar and Sell… replaced the Buy order with 250 typed by a Sell order of 100, without asking. Behind Manage Lists, Remove from List took AAPL out of Mine.
- Cause: The sheets and the question take only mouseDown (Sources/KeelUI/Layers/KeelSheetsAndAlerts.swift:176 and :409, Sources/KeelApp/Trade/ManageListsSheet.swift:478, Sources/KeelApp/Trading/OrderWindowSheetController.swift:1152); none overrides rightMouseDown, only the lock cover does (Sources/KeelApp/Workspace/LockScreenCoverView.swift:380). How AppKit then brings the press to the view behind was not found.
- Sure: seen

### N3 · fault · With the order window or New Alert open, a right click on it opens the menu of the row that lies underneath on the page.
- Steps: `menu View > Portfolio; wait 1; click 310 340; key b; wait 1.5; right 1000 500; wait 0.6; shot. Also over New Alert: menu Trade > Add Alert...; right 400 450. Also on the Options page: open an order window from the chain; right 597 510`
- Expected: The window in front keeps the pointer; nothing of the page behind can be reached until it closes (LIQUID-GLASS-RULES.md, sheets).
- Got: The window says Buy NVDA and shows a menu with Close Position..., Reduce Position... and Show AMD on Chart; over the chain a menu to buy or sell another contract; over New Alert the menu of SPY. The items were not clicked.
- Cause: The path of the event was not found. The sheets are views in the same window (MainWindowController.swift:387-388); OrderWindowSheetController.swift overrides only mouseDown (line 1152), not rightMouseDown, so the event is not stopped there.
- Sure: seen

### N4 · fault · With Settings, Keyboard Shortcuts or About in front, or the main window minimized, commands act unseen in the window behind
- Steps: `key cmd+,; key cmd+k; windows; focus (also: key cmd+m; menu Trade > Buy NVDA…; windows; menus)`
- Expected: What a command opens in the main window brings that window forward, the rule of report A30 that already holds for chart windows
- Got: The search panel opens behind Settings and what is typed goes to Settings. With the main window minimized nothing appears at all, and then nearly the whole menu bar is dimmed because an order window is open in the hidden window. Command-1, 2 and 3 also change the page unseen.
- Cause: Sources/KeelApp/Charts/ChartsWindow.swift:102 is the only caller of bringMainWindowForward, and only when a chart window is in front (set at Sources/KeelApp/MainWindowController.swift:640-649)
- Sure: seen and cause read

### N5 · fault · Delete with the keyboard on a column head removes a symbol from the list although no row is marked
- Steps: `key cmd+2; key tab; key tab; key tab; focus; key delete`
- Expected: Delete removes the symbol that is marked in the list when the list has the keyboard; on a column head it has nothing to do
- Got: NVDA is removed from Mine while the ring is on the head Chg % and no row is highlighted. It happens on Portfolio too once Trade was open (key cmd+3; key cmd+1; key delete). A note with Undo appears.
- Cause: Sources/KeelApp/Trade/ListPaneView.swift, keyDown of WatchlistColumnHeaderButtonView passes everything but Space and Return up to ListPaneView.keyDown (:1410), which gives it to KeelStore.handleWatchlistKeyEvent (Sources/KeelCore/ViewModels/WatchlistViewModel.swift:1209) without asking whether the rows have the keyboard
- Sure: seen and cause read

### N6 · fault · In a replay the tag 'Positions as of …' of Portfolio lies over the buttons of the same row
- Steps: `size 1100 700; key cmd+2; menu Trade > Previous Trading Day; wait .7; key cmd+1; wait .5; shot; size 960 600; shot; size 1100 700; click 500 325; key space; shot`
- Expected: Nothing overlaps at any window size from 960x600 (task of the walk; LIQUID-GLASS-RULES.md)
- Got: At 1100x700 it covers the end of Columns… and its own beginning is cut; at 960x600 it is drawn through Stocks, Options and Columns…; with the preview open it is drawn through the tabs Orders, Filled and Cancelled, neither can be read. The same in Chinese.
- Cause: Sources/KeelApp/Portfolio/PortfolioTableView.swift:899-905 places replayTagView from the right edge without comparing it with leftX of the controls
- Sure: seen and cause read

### N7 · fault · Reset Columns, and Undo or Redo of a column change, change nothing on screen
- Steps: `drag 235 234 120 234; wait .5; right 200 234; click 235 253; wait 2; shot (also: drag 235 234 120 234; key cmd+z)`
- Expected: docs/dev/ANSWERS.md: a right click on the heads offers Reset Columns; the columns go back at once
- Got: The columns stay as they were until something else lays the list out again, for example dragging the edge of the sidebar. The menu already says Redo.
- Cause: Sources/KeelApp/Trade/ListPaneView.swift:276-292: AsyncStructureKey lacks the column layout, so the view does not take it over; Sources/KeelCore/ViewModels/WatchlistViewModel.swift:1046 changes only the store
- Sure: seen and cause read

### N8 · fault · In a replay Trade > What-If… is not dimmed, jumps to Portfolio and opens nothing
- Steps: `key cmd+2; menu Trade > Previous Trading Day; wait .7; menu Trade > What-If…; wait .8; shot`
- Expected: Prototype design/mockup-src/app/parts/account.js:59: in a replay What If is off and says 'What If works on today's positions: go back to today first.'
- Got: The item looks usable, the page changes to Portfolio and nothing else happens. By the code its state is switched on, so the panel should appear on its own after Back to Today; that was not tried.
- Cause: Sources/KeelCore/CommandRouter.swift:1062 builds the item without a condition; Sources/KeelCore/KeelStore.swift:1253-1256 toggles isWhatIfOpen; AccountHeaderViewModel.swift:405 shows it only when not in a replay
- Sure: seen and cause read

### N9 · fault · In the gallery of Portfolio the arrow keys move the selection to tiles below the edge without scrolling
- Steps: `size 1200 760; key cmd+1; key ctrl+cmd+s; key alt+cmd+2; wait .5; click 420 300; key space; wait .6; key right; key right; key right; key down; shot`
- Expected: The selected tile is in view, as the sidebar list and the tables do it
- Got: The preview shows AMD, then the TSLA put, while the selected tile is outside the window and the page does not move
- Cause: Sources/KeelApp/Portfolio/PortfolioGalleryView.swift has no scrollToVisible for the selected tile
- Sure: seen and cause read

### N10 · fault · VoiceOver finds no symbol, price or list name in the sidebar
- Steps: `find NVDA; ax; click 60 206; ax; key esc; menu File > Manage Lists…; ax`
- Expected: docs/dev/PLAN.md:717: accessibility on every control
- Got: The rows of the list, the pull-down with the name of the list, the rows of the popover of lists and the names in Manage Lists are not in the accessibility tree. In Manage Lists all buttons say only 'Rename this list' and 'Delete this list'. Read from the tree; VoiceOver itself was not run.
- Cause: Sources/KeelApp/Trade/ListPaneView.swift ListRowsContentView (from about :1840) and the drawn title button have no accessibility; WatchlistPaneView.swift:611 WatchlistPickerRowsCanvasView; ManageListsSheet.swift:282 and :299
- Sure: seen and cause read

### N11 · polish · In a list longer than the sidebar the percent signs of Chg % are cut in half
- Steps: `click 60 206; wait .3; click 100 473; wait .5; click 290 474; wait 1.5; shot`
- Expected: No figure is cut off; the column stands under its head
- Got: In the scanner list Top % gainers (40 rows) every value of the last column loses the right half of its percent sign and the blue row ends in a straight cut, at sidebar widths 264 and 220. It depends on scroll bars that take room, as macOS shows them with a mouse.
- Cause: Sources/KeelApp/Trade/ListPaneView.swift:167-173 and :1320: rows seem to be laid out for the full width while the vertical scroller takes about 17 points of it; the line that sets the row width was not read
- Sure: seen

### N12 · polish · The selected symbol of the sidebar loses every mark as soon as the keyboard is elsewhere
- Steps: `key cmd+2; click 60 290; key tab; shot`
- Expected: GLASS-KIT-SPEC.md:101: selected but unfocused is a grey row
- Got: No row is marked, though the page, B and S still mean that symbol
- Cause: Sources/KeelApp/Trade/ListPaneView.swift:551-552 and :1995-2005 draw the row only when the list is focused or the preview is open
- Sure: seen and cause read

### N13 · polish · A chart window at its first size cuts the percent changes in about half of its tiles
- Steps: `menu File > Open Chart in New Window; wait 1; shot`
- Expected: Figures are whole at the size the app itself chooses (620x420)
- Got: 6 of 11 tiles show '+3.2…' or '−2.0…'
- Cause: not found
- Sure: seen

### N14 · fault · "Held" has eight symbols in the sidebar and seven on Charts.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; tap Held; find Add Symbol; then choose Held from the menu of the sidebar's list name; shot x`
- Expected: design/docs/FEATURE-SPEC.md section 5: the sets of Charts and the lists of the sidebar are the same objects.
- Got: The sidebar lists TSLA, which is held through an option; Charts leaves it out.
- Cause: Sources/KeelCore/ViewModels/ChartsGridViewModel.swift:1070-1072 leaves out option positions for Held; the sidebar does not.
- Sure: seen and cause read

## A39: Charts, the page Options and the simulated market

### N15 · blocker · Going quickly through a few expiries or symbols on the Options page freezes every stock and index price in the whole window for good.
- Steps: `menu View > Trade; wait 1; tap Options; wait 2; key right; key right; key left; key left; wait 6; find NVIDIA Corp; wait 6; find NVIDIA Corp; menu View > Portfolio; wait 6; menu View > Trade; wait 5; find NVIDIA Corp. Also with symbols: on the Options page click four symbols of the list 0.6 s apart, then wait`
- Expected: Prices go on. design/docs/IB-INTERFACES.md, market data lines: 'Chain rows stream only while visible', so rows no longer shown must not cost the stocks their lines. If a line is lost, the app must say so.
- Got: NVDA stood at 184.30 in the chain, and still did after a visit to Portfolio and back to Trade. In the first copy the list, the strip (SPX 6,152.29) and the head all stood still, while option quotes, book and trades went on. Nothing says that the prices are old; the buttons Buy and Sell stay on. Seen in four copies, three of them freshly opened; with one expiry every few seconds it takes longer or does not happen.
- Cause: Sources/KeelCore/Market/MarketHub.swift:1146 keeps the lines of the old expiry for 3 s, so several chains together pass 100 lines. Sources/KeelSimulate/SimulatedSubscriptionTracker.swift:581 (enforceSharedMarketDataLineLimit) then throws out the oldest foreground quotes silently, which are the stocks and indices. MarketHub.swift:1108-1125 still holds subscribedRole for them, so it never asks again.
- Sure: seen and cause read

### N16 · blocker · Indicators > Volume off leaves the candles drawn at wrong prices.
- Steps: `menu View > Trade; tap Indicators; click 590 325; wait 3; shot`
- Expected: FEATURE-SPEC.md section 3: volume can be turned off; candles stand at their prices on the axis.
- Got: Candles, averages, volume bars and grid stay as they were drawn for the old plot height, while axis, last candle, high and low marks and the lines use the new one. Candles stand up to about 1.5 to 2 dollars off, the last candle is detached, and the volume bars are still there. Seen in two copies.
- Cause: Sources/KeelUI/Chart/ChartCanvasView.swift:19-45: the key of the cached picture (StaticHistoricalCacheKey) contains neither showsVolume nor the plot height; the partial redraw near lines 600-650 does not compare them either.
- Sure: seen and cause read

### N17 · fault · The live chart never gets a new candle: all later prices are folded into the candle of the start.
- Steps: `menu View > Trade; tap 1 minute; wait 100; wait 100; find Vol; find Slider`
- Expected: FEATURE-SPEC.md section 3, live chart: when the countdown ends a new candle begins at the new minute.
- Got: At 2:10 PM the last 1m candle is still 1:51 PM and the 5m one still 1:50 PM; the countdown reaches zero and starts again on the same candle, its volume grows on. Seen in three copies, one left alone for ten minutes. The 1s chart does get bars, flat and with volume 0, after a gap from 1:52 to 1:54.
- Cause: Sources/KeelSimulate/SimulatedBroker.swift:3734 (latestLiveBar) asks BarGenerator for the latest bars, whose 'now' is fixed at 1:52 PM, and line 3758 puts the live price into that old bar. SeriesStore.swift:208 would append a newer bar if one came.
- Sure: seen and cause read

### N18 · fault · In the review of an option order and in Exercise Option, the bid, ask, mid, last and delta under the chart stand still while the head moves.
- Steps: `menu View > Trade; click 60 261; tap Options; wait 2; right 597 398; click 650 415; wait 1.5; tap Review; wait 9; shot (compare the head with the list below the chart); key return; wait 3; then right click the same strike again and choose Exercise...`
- Expected: Both places show the same live quote, as they do in the order window before the review; numbers on one page fit together (compare O16).
- Got: Exercise of the NVDA 187.5 put: head 6.50 with 6.44 x 6.57, list 6.67 and 6.80, unchanged over 8 s. Exercise of the 180 call: head 7.43 with 7.36 x 7.51, list 7.46 and 7.61, the same figures the review of buying it had shown some minutes before. Reviews of a new order: head 7.33, list 7.53.
- Cause: Sources/KeelApp/Trading/OrderWindowSheetController.swift:299-315: the list comes from review.ticket?.optionQuote or review.environment.quote, taken when the review was made, while the head reads the live quote. Which of the two is not renewed was not followed further.
- Sure: seen

### N19 · fault · The values of the first bar of a loaded chart give a nonsensical change.
- Steps: `menu View > Trade; tap More; click 578 413 (Month); wait 1.5; hover 283 300; find Vol`
- Expected: The change is against the bar before it, or is left out when there is none; ChartFrame.swift:902 itself describes it as against the previous bar's close.
- Got: Month, May 2 2025: close 147.59, -30.80 (-17.27%) for a rising candle that opened at 124.88. Week: -48.74 (-27.32%). 1 month of daily bars, Nov 5: +12.51 (+7.01%). Quarter, year, 3M and 4h too. In a replay the figure changes with the replayed day (-18.28%).
- Cause: Sources/KeelDomain/Charts/ChartFrame.swift:902-906 uses previousClose for bar 0; the callers pass today's previous close, quote?.previousClose: TradeChartViewModel.swift:1759, 2006, 2053, 3414 and ChartsGridViewModel.swift:1465, 1477, 1552, 1906.
- Sure: seen and cause read

### N20 · fault · A combination in the list of working orders is measured against the stock's price: '97.1% below last'.
- Steps: `menu View > Trade; click 60 289; wait 1; tap Options; wait 2; tap Straddle; wait 1; tap GTC; dbl 1250 665; key cmd+a; type 6.33; key tab; tap Review; wait 1.5; key return; wait 1.5; menu View > Portfolio; click 418 275; wait 1; shot`
- Expected: No distance (a dash), as for a single option, or the distance to the net price of the combination. The name is the one of the review and the note: AAPL Straddle (prototype app/core.js, kind combo: symbol and name).
- Got: Distance '97.1% below last' for a net debit of 6.33, about 6% under the market of 6.70. The order is called 'Buy AAPL combina...' instead of Straddle.
- Cause: Sources/KeelCore/ViewModels/PortfolioViewModel.swift, formatOrderDistanceCell (about line 3446): only contract.kind == .option gives a dash, a combination is compared with the last price of the stock. Name: OrderSentences.swift:650 falls back to 'combination' when no comboName reaches it.
- Sure: seen and cause read

### N21 · fault · A strategy sent as GTC is reviewed and confirmed as an order until 4:00 PM; GTC is written nowhere.
- Steps: `menu View > Trade; click 60 289; tap Options; wait 2; tap Straddle; wait 1; tap GTC; wait 0.5; tap Review; wait 1.5; shot; key return; wait 1.5; shot`
- Expected: The review names the time in force, as the sentence of a single order does ('day order, regular hours (until 4:00 PM ET)').
- Got: In the builder the line under GTC stays 'Regular hours, until 4:00 PM ET'; review and note say 'net debit 6.33, regular hours (until 4:00 PM ET)'. The order list shows GTC, so it is sent right. The prototype has the same sentence (app/core.js, kind combo), and A32 is at work on the sentences of orders, so this may belong there.
- Cause: Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:704 (hoursText) does not look at the time in force; the sentence of a combination leaves it out as the prototype does.
- Sure: seen

### N22 · polish · New Alert for an option says '0.8% away' under 'comes within 1.0% of the 217.5 strike', as if the condition were already true.
- Steps: `menu View > Trade; click 60 289; tap Options; wait 2; right 597 372; click 646 533; wait 1.2; shot`
- Expected: The distance the sentence speaks of: 221.38 is 1.8% from the strike.
- Got: 'now 221.38, 0.8% away': that is the distance to the trigger price 219.68, which stands only in the picture at the left.
- Cause: not found
- Sure: seen

### N23 · polish · In Chinese the first Buy leg in the review of a combination is grey, while the others are green and red.
- Steps: `open the copy with chinese; menu <View > Trade, in Chinese>; tap <Options, in Chinese>; wait 1.5; tap <Iron Condor, in Chinese>; wait 0.8; tap <Review, in Chinese>; wait 1.2; zoom 640 200 600 260`
- Expected: Every Buy green and every Sell red, as in English.
- Got: The first leg's Buy is grey, the fourth leg's Buy is green. Seen for SPY and META.
- Cause: Sources/KeelApp/Trading/OrderReviewView.swift:605 compares the translated sideText with the English OrderSide.label to recognise held shares.
- Sure: seen and cause read

### N24 · polish · In Chinese the band of the Early session on the chart has a name that means the morning session.
- Steps: `open the copy with chinese; menu <View > Trade, in Chinese>; click 361 568; key left; key return; wait 1; click 640 568; wait 1; shot (label at the left end of the chart, 8 PM)`
- Expected: The same name as in the head of the page and in all other places: the word of zh-Hans `trade.session.early` elsewhere.
- Got: The chart says a word for the morning, which a trader reads as the morning after 9:30, while the session runs from 8 to 9 PM.
- Cause: Sources/KeelCore/Resources/zh-Hans.lproj/Localizable.strings:2233, trade.session.early; the other strings (145, 153, 1481) say the word of zh-Hans `trade.session.early` elsewhere.
- Sure: seen and cause read

### N25 · polish · An index gets a volume: one huge bar at its last candle.
- Steps: `menu Simulate > Reduce Motion; click 330 66; wait 0.5; shot x (or key cmd+3 and a new set with NVDA and SPX)`
- Expected: An index has no volume; all earlier candles say Vol 0, and the page itself says "An index has no trades".
- Got: The last candle of SPX or NDX collects volume with every tick ("Vol 14.0K") and one bar fills the whole volume field, on Trade and in the big tile on Charts.
- Cause: Sources/KeelSimulate/SimulatedBroker.swift:3769 adds to the volume of the live bar for every contract; BarGenerator.swift:1012 rightly gives indices 0.
- Sure: seen and cause read

### N26 · polish · The chart of an index shows one volume bar at the running candle while the page says an index has no trades
- Steps: `key cmd+1; click 290 67; wait 1; shot`
- Expected: No volume for SPX, NDX, RUT and VIX, as for all other candles of them
- Got: The last candle has a bar and Vol 35.0K, every other one Vol 0
- Cause: Sources/KeelSimulate/SimulatedBroker.swift:3769 adjustLatestBar adds volume without asking whether the symbol is an index
- Sure: seen and cause read

### N27 · polish · With the preview docked, the badge "Replaying Thu, Dec 3" lies under the buttons of the chart.
- Steps: `menu Simulate > Reduce Motion; key cmd+1; click 470 241; click 335 342; wait 1; key space; wait 0.6; shot x`
- Expected: The badge can be read or is left out.
- Got: At 1440 wide only one or two of its letters stick out between Patterns and Extended Hours.
- Cause: not found
- Sure: seen

### N28 · polish · The Add Symbol popover at 16 of 16 still says that Return adds.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; add symbols with Add Symbol until 16/16, leave the popover open; type NFLX; key return; shot x`
- Expected: A line that says that the set is full. (The prototype, grid.js:203, has the same text.)
- Got: "Return adds; the field stays open." and Return does nothing.
- Cause: Sources/KeelCore/Resources/en.lproj/Localizable.strings:2765 (charts.addFooter) is used whether the set is full or not.
- Sure: seen and cause read

## A40: The preview panel

### N29 · blocker · A preview that was dragged off its place stays readable over the lock screen, with the position and its P&L.
- Steps: `menu Simulate > Reduce Motion; key cmd+,; tap Privacy and Security; tap Set PIN…; type 135790; key tab; type 135790; key return; wait 0.8; key cmd+w; key cmd+1; click 420 342; key space; wait 0.6; drag 1130 85 700 300; wait 0.6; key cmd+l; wait 1; windows; shot x`
- Expected: The lock covers the account. Chart windows and Settings do go away at the lock and come back after it (seen in the same copy); the comment in AuxiliaryWindowHost.swift near line 130 says so for Settings.
- Got: The window PeekFloatingPanel (520 x 582) is still there while the main window shows the lock screen. In the picture: NVDA, Held 600 @ 176.20, unrealized +4,824.00, 44.4% of net liquidation, Day P&L, Sell stop 172.00 x 600. Its tabs can be switched and Open answers while locked; Add, Reduce and Close are dimmed. Seen in two copies.
- Cause: Sources/KeelApp/Peek/PeekContainerController.swift:273 (syncLiveFloatingWindowIfApplicable) asks only isPeekOpen && isPeekFloating, never store.isLocked.
- Sure: seen and cause read

### N30 · fault · A preview that was dragged off its place lies on top of the open order window, and its Sell… turns the Buy window into a Sell window.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; click 420 250; key space; wait 0.6; drag 1130 85 750 260; wait 0.5; key b; wait 0.8; find Sheet; front 2; tap Sell…; wait 0.6; front 1; find Sheet`
- Expected: While an order window is open nothing else can be used, and it is not covered. With the docked preview it is so. DECISIONS (2026-12-21): the order window is a large window of its own.
- Got: "Buy NVDA" opens under the floating panel, which covers part of its fields. Its tabs and buttons still answer: after a press on Sell… the open window is "Sell NVDA", without a question.
- Cause: Sources/KeelApp/Peek/PeekFloatingPanel.swift:25 (level .floating) and PeekContainerController.swift:273-283: the panel is a child window above the main window, while the order window is a view drawn inside the main window. Nothing hides or blocks the panel while a sheet is open.
- Sure: seen and cause read

### N31 · fault · "Add to Strategy" in the preview of an option adds nothing to the strategy.
- Steps: `menu Simulate > Reduce Motion; key cmd+2; click 60 289; key cmd+o; wait 1; click 500 500; key space; wait 0.7; tap Add to Strategy; shot x`
- Expected: The contract becomes a leg of the strategy: design/r13/PANEL.md section 3.1 row 7 (Buy…, Sell…, Add to Strategy, Open Chain), and the button's own tooltip "Add … to the Strategy Builder".
- Got: The preview closes and the chain is shown; the strategy stays empty. It does the same as Open Chain.
- Cause: Sources/KeelCore/Peek/PeekPanelViewModel.swift:2173-2193: .addOptionToStrategy only sets the cursor of the chain and opens it; no leg is added.
- Sure: seen and cause read

### N32 · fault · While the connection is lost the preview shows its frozen prices as if they were live.
- Steps: `menu Simulate > Reduce Motion; key cmd+1; click 420 306; menu Simulate > Lose Connection; wait 0.8; key space; wait 0.6; shot x; find Frozen`
- Expected: design/docs/FEATURE-SPEC.md lines 142 and 186: "Frozen is marked beside the prices". Strip, sidebar, account figures and chart tiles do it.
- Got: The panel shows 184.37, +5.98, +3.35%, bid x ask and the blue mark "Regular" in full colour, without a Frozen mark. The same in the preview of a stock (seen in Chinese, light): "Regular" and 1:56 PM beside the price.
- Cause: Nothing in Sources/KeelCore/Peek or Sources/KeelApp/Peek asks for the connection when it builds the head; the only place that reads connectionState is PeekMarketNeeds.swift:220.
- Sure: seen and cause read

### N33 · fault · With the appearance Light on a Mac set to dark, chart windows and the floating preview stay dark.
- Steps: `menu Simulate > Reduce Motion; menu View > Appearance > Light; key cmd+3; menu File > Open Chart in New Window; wait 0.8; shot x; front 2; click 420 250; key space; wait 0.6; drag 1130 85 700 400; wait 0.6; shot y`
- Expected: Light applies to the whole app; the main window and Settings follow it.
- Got: The chart window is dark (background 30,30,32) and the floating preview too (37,37,40), beside a light main window. The preview is light while docked and turns dark when it is dragged off. Seen in English and in Chinese.
- Cause: The chosen appearance is given only to the main window (Sources/KeelApp/MainWindowController.swift:427-428) and to the auxiliary windows (Workspace/AuxiliaryWindowHost.swift:129). ChartsWindow and PeekFloatingPanel never get one, so they follow the system.
- Sure: seen and cause read

### N34 · fault · After an index was opened from the market strip, the preview on Notifications shows that index and the arrow keys do nothing.
- Steps: `menu Simulate > Reduce Motion; click 560 66; key shift+cmd+n; wait 0.6; key space; wait 0.5; find Preview:; key down; key down; find Preview:`
- Expected: The notification of the reading view (PANEL.md R6; prototype Q-Peek.src.html 626-627), and Down goes to the next one (R3).
- Got: "Preview: NDX, index, view only" beside the list of notifications. Down is swallowed however often it is pressed; only a click on a row helps. On Portfolio, after the same click on the strip, Down is swallowed too.
- Cause: Sources/KeelCore/Peek/PeekPanelViewModel.swift:2279-2281 lets an .index selection pass on the page Notifications, and walkPeekSelection (1834-1840) swallows Up and Down whenever the selection is an index, on any page.
- Sure: seen and cause read

### N35 · fault · A day tile chosen in the gallery of Filled is still what the preview shows on Notifications.
- Steps: `menu Simulate > Reduce Motion; key cmd+1; click 470 241; menu View > as Gallery; tap 7 days; click 340 298; key space; key esc; key shift+cmd+n; click 300 230; key space; find Preview:`
- Expected: The notification that list and reading view show (PANEL.md R6; C9).
- Got: "Mon, Nov 30, trading day" beside the selected AAPL fill; the first Down corrects it. Trade and Charts were right.
- Cause: Sources/KeelCore/Peek/PeekPanelViewModel.swift:2270-2274: the step for .tradeDay returns before the step for the page Notifications (2276).
- Sure: seen and cause read

### N36 · fault · After changing from Orders to Filled, Space previews the order that was selected on the other tab.
- Steps: `menu Simulate > Reduce Motion; key cmd+1; click 391 241; wait 0.3; click 420 306; click 470 241; wait 0.4; key space; wait 0.6; shot x`
- Expected: Something of the tab that is on screen, or nothing: PANEL.md R3 ("The selected row or tile is always visible") and R6.
- Got: "NVDA, Working order, Sell 600 @ 172.00" with Modify… and Cancel Order… stands beside the list of fills, in which no row is marked. The first Down then goes to the AAPL fill.
- Cause: Sources/KeelCore/Peek/PeekPanelViewModel.swift, resolvePeekTarget, case .order (after 2312): it does not ask for portfolioState.activeTab, and the change of tab leaves the old selection in place.
- Sure: seen and cause read

### N37 · fault · The Day P&L of a past day is not the same in the preview of that day and in its replay.
- Steps: `menu Simulate > Reduce Motion; key cmd+1; click 470 241; menu View > as Gallery; tap 7 days; click 640 298; key space; wait 0.6; find P&L; key return; wait 0.8; find P&L`
- Expected: One figure for one day.
- Got: Thu, Dec 3: the preview says −3,166.00 "at the 4:00 PM close", the replay bar at 4:00 PM of that day −2,934.00 and its calendar −2.9K. Nov 30, Dec 1 and Dec 2 agree.
- Cause: Two sources for an option's close of the day before: Sources/KeelCore/Peek/PeekMarketData.swift:106-108 takes it from 5-minute bars, the price lookup in Sources/KeelCore/KeelStore+Replay.swift from daily bars.
- Sure: seen and cause read

### N38 · polish · In Chinese some texts of the preview are English.
- Steps: `open the copy with: new chinese; key shift+cmd+n; key space; wait 0.5; tap <Details, in Chinese>; shot x; key esc; key cmd+1; click 470 241; menu <View > as Gallery, in Chinese>; click 420 300; key space; wait 0.5; shot y`
- Expected: Everything of the app in Chinese; texts IBKR itself sends may stay English.
- Got: Notification about option risk: the button "<Open, in Chinese> the Option Chain" and "Today, <ET, in Chinese> 1:00 PM" (the reading view beside it says <today, in Chinese>). Preview of a trading day: foot "From IB Gateway, which returns today only."
- Cause: Fixed English: "Today" in Sources/KeelCore/Peek/PeekMarketAndNoticeKinds.swift:915 (also PeekPositionKinds.swift:354 and PeekOrderAndFillKinds.swift:281, not seen on screen); the foot in Sources/KeelDomain/Models.swift:105-114, used at PeekOrderAndFillKinds.swift:1380 and 1505. For the button a right text exists (zh-Hans Localizable.strings:743), but the place that builds the wrong one was not found.
- Sure: seen

### N39 · polish · On Notifications the first press of Down with the preview open moves nothing.
- Steps: `menu Simulate > Reduce Motion; key shift+cmd+n; wait 0.5; key space; wait 0.4; find Preview:; key down; wait 0.3; find Preview:; key down; wait 0.3; find Preview:`
- Expected: PANEL.md R3: Down moves the selection and the panel follows. Without the preview the first Down goes to the second row.
- Got: The panel shows the first notification (TSLA), after the first Down still the same, after the second Down the next one. Seen in English and Chinese.
- Cause: Sources/KeelCore/Peek/PeekPanelViewModel.swift:2611-2622 (stepLinearSequenceForPeek): with no selection of its own it takes the first row, not the one after the row that is already shown.
- Sure: seen and cause read

### N40 · polish · On Orders with a symbol filter and the docked preview, "Frozen since 1:53:48 PM" loses its first words.
- Steps: `menu Simulate > Reduce Motion; key cmd+1; click 420 306; menu Simulate > Lose Connection; wait 0.8; click 420 342; key space; wait 0.6; shot x (needs "NVDA only" beside the tabs)`
- Expected: The whole text, or a shorter one.
- Got: Only "1:53:48 PM" is left, touching the button Cancel All….
- Cause: not found
- Sure: seen
