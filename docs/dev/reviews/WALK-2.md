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

# The second half: Portfolio, Orders and Alerts

Later the same evening three more sessions used the app at `1255d22`, before `A35`, `A38`, `A39` and `A40` came in. Of the 83 old findings that they repeated 81 were gone; one could not be repeated (`O11`), one is a question to the owner (`N99`). What they found besides: 59 findings, `N41` to `N99`, one of them a blocker (`N57`). The words in pointed brackets stand for the Chinese words on the screen.

## A44: The lists of Portfolio and the notifications of orders

### N41 · fault · An order that IBKR rejected appears nowhere under Orders, although the heading there says 'Done today: filled, cancelled or rejected'.
- Steps: `size 1440 900; click 700 418; key b; wait 1; type 3000; click 1167 762; wait 1.5; click 678 479; click 678 515; wait 0.7; key return; wait 3; click 412 275; wait 0.5; shot a`
- Expected: The rejected order stands in the list with its reason and can be cleared: prototype design/mockup-src/app/parts/portfolio.js 311-330 (doneToday with rejected, 'Clear Rejected Order'); the notification names it: kit/keel-data.js 180 'Order rejected · Sell 50 AAPL stop 220.00'.
- Got: Only the note 'Rejected by IBKR: Buy 3,000 SPY ...' says it. The list under Orders lacks the order. The notification is titled only 'Order rejected' (<Order rejected>), without side, quantity or symbol, and its button leads to Orders, where the order is missing. Seen on two fresh copies, also in Chinese.
- Cause: Sources/KeelCore/KeelStore.swift 3321-3331 removes the rejected order from the open orders, while Sources/KeelCore/ViewModels/PortfolioViewModel.swift 1953-1961 looks for rejected ones only among the open orders and takes only cancelled and expired from the completed ones. SimulatedBroker.swift 2348-2358 does deliver it as completed with outcome rejected. Title: KeelStore.swift about 2791.
- Sure: seen and cause read

### N42 · fault · An order that IBKR rejects is not in the list that is headed 'filled, cancelled or rejected'.
- Steps: `key cmd+k; wait 0.4; type buy 1000000 aapl @ 221; wait 0.4; tap Review…; wait 1.4; click 670 501; click 670 536; wait 0.3; key return; wait 3; tap Orders ; wait 0.5; shot`
- Expected: The heading of the table itself: 'Done today: filled, cancelled or rejected (from IBKR)'; the button 'Show in Orders' of the notification should lead to the order.
- Got: The note above names the rejection, but the order is in neither Orders nor Cancelled, and 'Show in Orders' leads to a list without it. The notification is titled only 'Order rejected' and does not say which order; the built-in example says 'Order rejected · Sell 50 AAPL stop 220.00'.
- Cause: Sources/KeelCore/ViewModels/PortfolioViewModel.swift:1953-1959: rejected rows are taken only from the open orders with status inactive, and completed orders with the outcome rejected are not used, although the simulated broker files it there (SimulatedBroker.swift:2348-2360). The bare title appears when no order is found for the id (KeelStore.swift, case .orderRejected, title 'Order rejected' + matchedSym); why none is found was not traced.
- Sure: seen and cause read

### N43 · fault · The x of a parked change in Orders opens the review of the change instead of dropping it.
- Steps: `size 1440 900; click 412 241; hover 500 306; click 1295 306; key tab; type 700; key return; wait 1.5; key esc; wait 0.4; shot a; click 957 306; wait 1; shot b`
- Expected: The x drops the parked change, 'Modify...' opens it: that is what the row shows ('→ × 700 · Modify... ×').
- Got: A click exactly on the x opens the review with its Confirm button. Only the empty place right of it (for example x 1150) drops the change. Seen three times.
- Cause: Sources/KeelApp/Portfolio/PortfolioTableView.swift 2093-2104 splits the cell at a fixed 140 points, while 2636-2639 draws the x directly behind the text.
- Sure: seen and cause read

### N44 · fault · A double click on the quantity of a position says 'Type the quantity you want to hold.', but there is nowhere to type.
- Steps: `size 1440 900; dbl 480 362; wait 0.5; focus; shot a; type 150; key return; wait 1; shot b`
- Expected: A field opens in the cell and the number is parked as a draft: prototype design/mockup-src/app/parts/portfolio.js 214-217 and 221 (startEdit).
- Got: The sentence appears beside Columns..., the cell stays as it was, the keyboard stays with the table, the digits go nowhere, and Return leaves for the Trade page. The sentence then stays for good, also after Esc, another tab or an order. Seen three times, on two copies.
- Cause: Sources/KeelCore/ViewModels/PortfolioViewModel.swift 2809-2812: the cell edits only when isEditMode is on (isInlineEditColumnsVisible, 2156), but beginPortfolioCellEdit (1285) starts without asking for it and returns true, so PortfolioTableView.swift 857 finds no cell to put the field on.
- Sure: seen and cause read

### N45 · fault · A click on an empty spot right of 'Accrued dividends' makes the whole second row of account figures vanish.
- Steps: `size 1440 900; click 1409 170; wait 0.5; shot a; click 1000 170; wait 0.5; shot b; click 1409 170; wait 0.5; shot c`
- Expected: The seven figures always stand there, as in the prototype (design/mockup-src/app/parts/account.js, detail, which has no switch); a control that hides something must be visible.
- Got: Cash, stock value, margins, leverage and dividends are gone and a gap stays. Nothing is drawn at the spot, before or after, so nothing tells how to get them back. With a note open under the toolbar the spot lies where the x of the hint line normally is: it was hit there by accident twice.
- Cause: Sources/KeelApp/Portfolio/AccountSummaryView.swift 288 (detailDisclosureRect) and 359-363 (mouseDown). No glyph is drawn anywhere in the file.
- Sure: seen and cause read

### N46 · fault · In the list of orders every option is cut to 'NVDA...' or 'TSLA...', so expiry, strike and side cannot be read.
- Steps: `size 1440 900; hover 500 502; click 1329 502; wait 1.2; click 1170 762; wait 5; click 412 275; wait 0.5; shot a`
- Expected: The symbol cell names the contract: prototype portfolio.js 338.
- Got: Working orders and Done today show 'TSLA...' or 'NVDA...' while half of the row is empty. The columns of Orders cannot be widened either. Two options of one stock look the same. Filled shows the whole name.
- Cause: Sources/KeelApp/Portfolio/PortfolioTableView.swift 719 and 728: the track 'sym' has 56 or 62 points; Filled (747, 756) adds contractNameRoom. The Cancelled track (773, 781) is as narrow; it was read, not seen with an option.
- Sure: seen and cause read

### N47 · polish · The Orders table cuts what identifies the order.
- Steps: `buy one AAPL Dec 11 225 Call from the chain; key cmd+k; type buy 2 amzn midprice 218; send it; key cmd+1; tap Orders ; shot`
- Expected: The contract, the type and the price cap can be read.
- Got: Every option is 'AAPL…' in the Symbol column, a combination is 'Buy AAPL combina…', 'Sell STP LMT · limi…', and the Price cells are 'Mid ≤ 2…' and 'Rel ≤ 2…'. The columns to the right are empty at 1440 points.
- Cause: not found
- Sure: seen

### N48 · fault · An option position with a working order shows neither its contract nor its price: 'NVDA D... Sell limit...'.
- Steps: `size 1440 900; buy 2 NVDA Dec 11 170 Calls from the option chain and let them fill; place Sell limit 20.00 on one of them; key cmd+1; click 330 241; shot a; drag the right edge of the Symbol head 140 points to the right; shot b`
- Expected: The row says which contract it is; the label in the row says which order (prototype portfolio.js, posRow with chip).
- Got: Name and label are both cut. Even with Symbol widened to 274 points the name ends as 'NVDA Dec 11 170...'.
- Cause: Sources/KeelApp/Portfolio/PortfolioTableView.swift 2362-2394 and 2465-2478: with a label the name gets at most 45 % of the column.
- Sure: seen and cause read

### N49 · fault · In Chinese the notifications of placed and changed orders are garbled: '<Sell limit> 236.12 × <Changed: >100 AAPL'.
- Steps: `open portfolio-2 new chinese; size 1440 900; click 390 241; hover 500 362; click 1314 362; wait 0.6; key cmd+a; type 236.12; key return; wait 1; click 1170 762; wait 2; click 60 164; wait 0.5; click 340 170; wait 0.5; shot a`
- Expected: One readable sentence in Chinese; English: 'Sell limit 236.12 × 100 AAPL changed'.
- Got: '<Sell limit> 236.12 × <Changed: >100 AAPL', '<Sell limit> 602.98 × <Placed: >10 META', '<Buy limit> 613.11 × 3,000 <Placed: >SPY'. The text below is half English: '<Buy> 3,000 SPY, <limit> 613.11, day order, regular hours (until 4:00 PM ET).'
- Cause: Sources/KeelCore/Workspace/EngineText.swift 274-295: for orders knownTitle and knownBody have no template of their own, so TradingPhrases.line replaces pieces of the English sentence ('%@ placed' becomes '<Placed: >%@' for its last words only).
- Sure: seen and cause read

### N50 · fault · In Chinese the notifications of sent orders are half English and garbled.
- Steps: `new copy with 'chinese'; key cmd+k; wait 0.4; type sell 50 aapl trail 2%; wait 0.4; tap <Review>…; wait 2; key return; wait 1.6; key cmd+k; wait 0.4; type buy 10 msft mit 440; wait 0.4; tap <Review>…; wait 2; key return; wait 1.6; key shift+cmd+n; wait 0.4; tap <Orders>; shot`
- Expected: The whole text in Chinese, as the note above the page has it; the interface is English and Chinese only and each is meant to be complete.
- Got: '<Sell>trailing <stop> 2 % × <Placed: >50 AAPL', '<Buy stop> <limit> 188.00 × <Placed: >100 NVDA' and, untranslated, 'Buy market if touched 440.00 × 10 MSFT placed' with the body '<Buy> 10 MSFT, market if touched 440.00, day order, regular hours (until 4:00 PM ET)'. The same words stand in the Activity tab and on the replay timeline of Trade. Plain limit orders read '<Buy limit> 340.00 × 182 <Placed: >TSLA'.
- Cause: Sources/KeelCore/Workspace/EngineText.swift:276 and 292-293: a notification of kind order has no template, so its stored English title goes through the word-by-word TradingPhrases.line
- Sure: seen and cause read

### N51 · polish · Esc does not take back the question 'Cancel 4 Orders?'.
- Steps: `size 1440 900; click 412 241; click 680 241; wait 0.3; key esc; wait 0.3; shot a`
- Expected: Esc brings Cancel All... back: prototype portfolio.js 539 (esc clears armAll).
- Got: Keep and the red 'Cancel 4 Orders?' stay. Only Keep or another tab takes it back.
- Cause: Sources/KeelCore/KeelStore.swift 1566-1586: handleEscape does not know the armed Cancel All.
- Sure: seen and cause read

### N52 · polish · The limit price of an attached stop limit can be read nowhere: the row shows 'Sell STP LMT · limi...'.
- Steps: `size 1440 900; click 700 362; key b; wait 1; set a limit below the market, turn on Stop and target with a stop limit; click 1167 762; tick the warnings; click 1170 762; wait 2; click 412 241; shot a`
- Expected: Row or review name both prices of a stop limit.
- Got: The label is cut before the number, and the review says 'Sell stop limit 431.20' without the limit.
- Cause: Width of the track 'ord' in Sources/KeelApp/Portfolio/PortfolioTableView.swift 719-728; the sentence in the review: not found.
- Sure: seen

### N53 · polish · The buttons Add and Reduce have three dots on stock rows and none on option rows.
- Steps: `size 1440 900; hover 500 306; shot a; hover 500 502; shot b`
- Expected: The same words for the same command. The prototype has them without dots on both (portfolio.js 68), the row menu has 'Add to Position...' on both.
- Got: NVDA: 'Add... Reduce... Close... Options'; TSLA put: 'Add Reduce Close... Options'. The same in Chinese.
- Cause: not found
- Sure: seen

### N54 · polish · In Chinese the Modify popover names only the symbol, not the quantity and the time in force.
- Steps: `open portfolio-2 new chinese; size 1440 900; click 390 241; hover 500 362; click 1314 362; wait 0.6; shot a`
- Expected: English shows '100 AAPL · GTC' under the title.
- Got: Only 'AAPL'.
- Cause: Sources/KeelCore/ViewModels/PortfolioViewModel.swift 3728-3730: outside English detailText is the contract name alone.
- Sure: seen and cause read

### N55 · polish · In Chinese the tiles of the gallery say '600 <held>', the words the wrong way round.
- Steps: `open portfolio-2 new chinese; size 1440 900; click 806 26; wait 0.8; shot a`
- Expected: '<held> 600', as the preview says it.
- Got: '600 <held>', '300 <held>' on every stock tile.
- Cause: Sources/KeelCore/ViewModels/PortfolioViewModel.swift 3832 puts number and word together in English order.
- Sure: seen and cause read

### N56 · polish · The price field of the Modify popover has no name for VoiceOver.
- Steps: `key cmd+1; tap Orders ; click 700 424; wait 0.3; tap Modify…; wait 0.6; find TextField`
- Expected: 'Limit price', as the label beside it.
- Got: TextField "" = "596.00"; Quantity has its name.
- Cause: not found (Sources/KeelApp/Portfolio/ModifyOrderPopover.swift)
- Sure: seen

## A45: The order window

### N57 · blocker · An order good till a date can never be sent: the review always refuses the date the window itself chose.
- Steps: `click 320 306; key b; wait 0.8; tap GTD; wait 0.5; tap Limit price; type 180; key tab; tap Review…; wait 1.5; shot (the same with the palette line: buy 13 amzn @ 215 gtd dec 18, and in Chinese)`
- Expected: ORDER-WINDOW-TYPES 2.2 offers GTD for Limit and most types; the review should let it through and the order should work until that day.
- Got: The form says 'good till Fri, Dec 11'. The review says in red 'GTD needs a date in the future, for example gtd fri or gtd dec 18. This order cannot be sent.' Confirm stays off. Seen in three copies, English and Chinese.
- Cause: Sources/KeelCore/Trading/OrderTicketViewModel.swift:553 writes the label 'Fri, Dec 11'; Sources/KeelSimulate/SimulatedOrderMatcher.swift:1723-1732 (parseDateOnlyGoodTillDate) wants the month as the first word and returns nil, so SimulatedBroker.swift:4138 refuses. The real mapper, KeelIB/IBTimeText.swift:58-70, does accept the weekday, so by the code only the simulated broker refuses.
- Sure: seen and cause read

### N58 · fault · The one-time stop adjustment is sent without being shown anywhere, and impossible values are taken.
- Steps: `key cmd+k; wait 0.4; type sell 100 qqq stop 520; key return; wait 1; tap More from IB; scroll 1090 600 0 -400; wait 0.3; tap When price reaches; type 500; key tab; tap Move the stop to; type 530; key tab; tap Review…; wait 1.4; shot`
- Expected: FEATURE-SPEC section 8: the review carries a plain-language summary of the order; the other More from IB fields (good after, show only, condition) are in the sentence. A trigger on the wrong side, or a new stop beyond its trigger, should be refused as the other prices are.
- Got: The sentence, review, note and the Orders table only say 'Sell 100 QQQ, stop 520.00'. 500 / 530 (trigger already passed, below the stop) and 560 / 570 (new stop above the trigger) are accepted without a word. If only one of the two fields is filled it is silently left out. The label 'When price reaches' is cut to 'When price reac…'.
- Cause: Sources/KeelCore/Trading/TradingPhrases.swift:225-285 (sentence) adds good after, show only and algorithm but not adjustableStop; the only text is the note in OrderTicketPresentation.swift:539-543. No check of the two prices against stop and last was found in the ticket (OrderTicketViewModel.swift:1015-1021 only stores them). An incomplete pair is dropped in KeelDomain/Broker/BrokerModels.swift:1830.
- Sure: seen and cause read

### N59 · fault · Return in a field of the order window never opens the review.
- Steps: `click 320 306; key b; wait 0.8; type 100; key return; key return; wait 1.2; find Sheet`
- Expected: FEATURE-SPEC section 4: 'Return opens the review'; prototype ticket.js:455-462: the first Return commits, the next one reviews.
- Got: The window stays 'Buy NVDA' however often Return is pressed. It is the same in the Modify window. Review is reached only with Tab to the Review button.
- Cause: Sources/KeelApp/Trading/OrderFormView.swift:1642 (insertNewline calls onCommit), OrderWindowSheetController.swift:515-519 (onCommitField only commits)
- Sure: seen and cause read

### N60 · fault · An attached stop on the wrong side of the market is accepted without a word and then never triggers.
- Steps: `key cmd+k; wait 0.4; type buy 250 nvda @ 190.01; key return; wait 1; tap Stop and target; wait 0.4; tap Review…; wait 1.4; shot; key return; wait 3; key cmd+1; tap Orders ; shot`
- Expected: The app's own rule, ORDER-WINDOW-TYPES 2.1 F2: 'A sell stop must sit below the market, or IBKR rejects it.' Section 4.3 also keeps the warning of a limit through the market in the review's list.
- Got: NVDA stood at 184.4. The buy filled at 184.42 and the attached stop at 186.21 stayed 'Waits for its trigger price (186.21)' although the price was already under it. The form warned only 'Limit is 3.0% through the market'; the review repeated neither that nor anything about the stop.
- Cause: not found (the stop is checked against the entry price only, not against the market)
- Sure: seen

### N61 · fault · Changing a trailing order announces a stop price that the order then does not have.
- Steps: `key cmd+k; wait 0.4; type sell 4 aapl trail 2%; wait 0.4; tap Review…; wait 1.4; key return; wait 1.5; key cmd+1; tap Orders ; then select the AAPL row, tap Modify…, type 3, key return; wait 1.5; shot; key return; wait 1.5; shot`
- Expected: ORDER-WINDOW-TYPES 4.2: 'Stop now' is the stop with the new distance.
- Got: Review and note say 'trailing stop 3 % behind (now 217.15)' and 'Stop now 217.15, 3 % behind' (that is the old 2 % stop), and the chart in the review draws it there; afterwards the order stands at 214.91. The same with Trailing Market if Touched 1.50 to 2.00 (216.36 announced, 215.85 afterwards) and in Chinese.
- Cause: Sources/KeelCore/Trading/OrderTicketViewModel.swift about 1050-1070: the draft of a change keeps initialStop = order.relevantTrailStopPrice when the distance changes
- Sure: seen and cause read

### N62 · fault · After a change, a Limit on Open order is shown as 'Working' instead of waiting for the opening auction.
- Steps: `key cmd+k; wait 0.4; type buy 8 amzn loo 215; wait 0.4; tap Review…; wait 1.4; key return; wait 1.5; key cmd+1; tap Orders ; select the AMZN row, tap Modify…, type 214, key return; wait 1.5; key return; wait 1.5; shot`
- Expected: The state it had before: 'Waits for the opening auction (Monday 9:30 AM ET).'
- Got: State 'Working' at 2 PM. Seen in the simulated market.
- Cause: Sources/KeelSimulate/SimulatedBroker.swift about 1440-1530 (modify): nextStatus is preSubmitted only for types held for a trigger, everything else becomes submitted; by the code a good-after order would lose its state too (not tried)
- Sure: seen and cause read

### N63 · fault · An out-of-the-money option can be exercised without any warning.
- Steps: `key cmd+k; type aapl; key return; wait 0.6; key cmd+o; wait 1.2; right-click the Ask of the Dec 11 225 Call, Buy…, Review…, confirm at market; key cmd+1; tap Options; right-click the AAPL Dec 11 225 Call, Exercise…; wait 1; shot`
- Expected: No document asks for this by name; FEATURE-SPEC section 8 says risks are warnings that must be ticked in the review. The exercise pays more than the market asks.
- Got: With AAPL at 221.36 the sheet says only 'You buy 100 AAPL at 225.00: cash falls by $22,500.00', no warning, Confirm on. It was carried out and the account lost the difference and the option's value.
- Cause: not found (Localizable.strings 1794-1805, the texts of the exercise review, hold no such warning)
- Sure: seen

### N64 · fault · The review of closing a short option says buying power falls, although closing it frees margin.
- Steps: `size 1440 900; hover 500 502; click 1329 502; wait 1.2; shot a`
- Expected: Buying power after rises by the margin that is freed, as it does when a stock is closed in the same window (NVDA: 382,250 to 492,890).
- Got: 'Buying power after $380,410.00' (382,250 less 1,840), while the IB preview above it takes 13,853.20 off the initial margin.
- Cause: Sources/KeelDomain/Orders/TicketCalculator.swift 411-412: for an option bought it is always buying power less the amount.
- Sure: seen and cause read

### N65 · polish · With Good after set, the window and the review still say 'Working now'.
- Steps: `click 320 306; key b; wait 0.8; tap More from IB; wait 0.4; tap Good after; type 2:30 PM; key tab; wait 0.4; tap Review…; wait 1.4; shot`
- Expected: The sentence just above it ('not before 2:30 PM ET') and the Orders table ('Waits until 2:30 PM.').
- Got: 'Working now. Ends at 4:00 PM ET.' in the form and in the review.
- Cause: not found
- Sure: seen

### N66 · polish · On the closed Order type button Down changes the type at once, and typing 'stop l' ends at Limit.
- Steps: `click 320 306; key b; wait 0.8; key tab until Order type has the ring; key down; find Order type`
- Expected: ORDER-WINDOW-TYPES 1.2.3: Space or Down opens the menu; prototype ticket.js:148.
- Got: Down goes from Limit to Market without opening the menu. 'stop l' + Return: the letters choose Stop, the space opens the menu, 'l' marks Limit.
- Cause: Sources/KeelApp/Trading/OrderFormView.swift:1732-1766
- Sure: seen and cause read

### N67 · polish · The chart in the order window names working orders with raw type codes.
- Steps: `with a working stop limit, trailing-if-touched, limit-if-touched and limit-on-close order in AMZN: click 60 345; key b; wait 0.8; shot`
- Expected: The words of ORDER-WINDOW-TYPES section 5, as the Trade chart has them ('Buy stop limit, limit 221.00', 'Buy trailing trigger 215.88').
- Got: 'Sell stp lmt 186.21 × 250', 'Buy trail mit 216.36 × 6', 'Buy lit 215.50 × 7', 'Buy loc'; a Limit on Open order is only 'Buy limit 215.00 × 8'.
- Cause: not found (the label of the order window's own chart is not taken from the table of type words in TradeChartViewModel.swift:2690)
- Sure: seen

### N68 · polish · The margins in the review are cut for a large order.
- Steps: `key cmd+k; wait 0.4; type buy 900000 tsla @ 340; wait 0.4; tap Review…; wait 1.4; shot`
- Expected: Whole numbers, there is free space to the left of the columns.
- Got: '+122,400,0…', '+97,920,00…', '122,553,27…'; at 1,000,000 AAPL '+55,250,00…'.
- Cause: not found
- Sure: seen

### N69 · polish · In the review of an Early or extended order the footer says the outside-hours margin is 'In the review' while the review says IBKR sent none.
- Steps: `key cmd+k; wait 0.4; type buy 5 qqq @ 530 early; wait 0.4; tap Review…; wait 1.4; shot`
- Expected: The footer of the review shows the figure or says the same as the line above.
- Got: Footer: 'Margin outside regular hours: In the review. IBKR sends it with the preview'. Text above: 'IBKR sent no outside-hours margin for this order.' For an extended order the figure (153,299.28) is above and the footer still points to the review.
- Cause: not found
- Sure: seen

### N70 · polish · 'Discarded the MSFT draft' comes up again in the next window after the new order was sent.
- Steps: `key cmd+k; type sell 5 msft @ 470; key return; wait 1; key esc; key cmd+k; type buy 10 msft @ 440; wait 0.4; tap Review…; wait 1.4; key return; wait 1.5; key cmd+k; type sell 5 msft @ 470; key return; wait 1; find Discarded`
- Expected: The note belongs to the window in which the draft was replaced; after sending there is no draft.
- Got: The third window shows 'Discarded the MSFT draft. Undo', although nothing was discarded for it. Without the earlier draft (AMZN) it does not appear.
- Cause: not found
- Sure: seen

### N71 · polish · Empty or wrong prices get a sentence that does not fit.
- Steps: `click 320 306; key b; wait 0.8; tap Limit price; clear; key tab; find Sheet; then tap More from IB; tap Edit…; wait 0.5; tap Price; clear; type abc; key tab; shot`
- Expected: ORDER-WINDOW-TYPES 2.1 F1: empty says 'Enter a limit price.' Letters should be named as not a price.
- Got: The empty limit says 'Type a price, or bid, ask, mid, last, +0.5% or −1.' In the condition editor 'abc' and an empty price both say 'A price has to be above zero.'
- Cause: not found
- Sure: seen

### N72 · polish · The palette's answer to an unknown line is cut before its example ends.
- Steps: `key cmd+k; wait 0.4; type buy 100 nvda, limit 184; wait 0.4; shot`
- Expected: The whole sentence with the example.
- Got: 'Nothing matches “buy 100 nvda, limit 184”. Try a symbol, a company name, or an order like buy' and nothing more.
- Cause: Sources/KeelApp/Trading/CommandPalettePopover.swift:423 (PaletteEmptyResultView keeps one line)
- Sure: seen and cause read

### N73 · polish · The first click on + of Good after moves the row away under the pointer and starts at a time that is over.
- Steps: `click 320 306; key b; wait 0.8; tap More from IB; wait 0.4; click the + of Good after twice at the same place; shot`
- Expected: The second click hits + again; the time starts after now (it is 1:53 PM).
- Got: A two-line sentence about the Early sessions is inserted above, the row moves about 31 points and the second click misses. The value starts at 10:00 AM and is then warned about as over.
- Cause: not found
- Sure: seen

### N74 · polish · 'Trailing Market if Touched' is cut on the Order type button when the column has a scroll bar.
- Steps: `click 320 306; key b; wait 0.8; click 830 328; type trailing m; key return; tap Stop and target; shot`
- Expected: ORDER-WINDOW-TYPES 1.1: the name is never truncated.
- Got: 'Trailing Market if Tou…'. The scroll bar is always visible in the hidden copy, which may be why.
- Cause: not found
- Sure: unsure

## A46: New Alert and the notifications of alerts

### N75 · fault · In New Alert the pop-up of the previous sentence stays inside the next one, so the sentence reads wrong and has a dead extra control
- Steps: `key alt+cmd+a; wait 0.6; click 1000 395 (At a Time); wait 0.4; shot a; click 842 368 (RSI); wait 0.4; shot b`
- Expected: One sentence with only its own controls (design/r13/ALERTS2.md, Sentences)
- Got: "Remind me about N[190.] 15 minutes before the close"; then "NVDA RSI 14 on 1-hour | 15 minu | rises above | close". The leftover is live: a click opens its menu. Also after other kinds chosen next, for example Rises 1.5%. Seen in two copies.
- Cause: Sources/KeelApp/Alerts/AlertSentenceRowView.swift:42-79: show() keeps one set shownKeys for number fields and pickers; the key of the value is a number in one kind and a picker in another, so the old view is not removed
- Sure: seen and cause read

### N76 · fault · Esc does not close a menu of New Alert or the right-click menu of Notifications, and New Alert can then not be left with the keyboard
- Steps: `key alt+cmd+a; wait 0.6; click 842 368 (RSI); wait 0.4; click 820 439 (1-hour); wait 0.3; key esc; key esc; find Menu; find New Alert. Also: key shift+cmd+n; right 600 185; wait 0.3; key esc; find Menu`
- Expected: Esc closes the menu, the next Esc the window, as in Settings, on the chart and in every Mac app
- Got: The menu stays however often Esc is pressed; only a click outside closes it
- Cause: Sources/KeelApp/Alerts/AlertsSupport.swift:432-433 sets menuView.onDismiss = nil ("the store closes the menu on Escape"), but Sources/KeelApp/Workspace/KeyRouting.swift:121-124 gives every key only to the open menu, whose Esc calls just onDismiss (Sources/KeelUI/Layers/KeelMenus.swift:682-687)
- Sure: seen and cause read

### N77 · fault · In New Alert Tab goes to the symbol button, not to the value, although the window itself says "Tab to edit"
- Steps: `key alt+cmd+a; wait 0.6; key tab; wait 0.2; focus`
- Expected: "Tab goes to the first value" (design/r13/ALERTS2.md) and the hint in the window: "Tab to edit"
- Got: The keyboard is on the pull-down NVDA. Digits typed then choose Only Once, Once a Day or Every Time instead of the price, and Return opens the symbol menu
- Cause: The Tab of KeelWindow (reading order, since step A26) moves first to the next control; AlertWindowViewModel.swift:1007 (.tab -> .focus of the first field) and AlertWindowSheetController.swift:267-289 are never asked
- Sure: seen and cause read

### N78 · fault · A wrong value in New Alert gets a red border but no reason, and Add Alert stays blue and does nothing
- Steps: `key alt+cmd+a; wait 0.6; click Down More Than 5%; wait 0.3; click its value field; clear; type 0 (also abc, 99999); shot a; click 1165 760 (Add Alert); wait 0.4; shot b`
- Expected: design/r13/ALERTS.md:78: "Invalid values are said beside the field (Must be above 0); Add Alert stays dimmed with the reason."
- Got: Only a red border. Return and a click on Add Alert do nothing without a word; the button of the kind goes on saying the last good number (5.5%). The sentence with the limits exists only as a help tag of the field
- Cause: Sources/KeelCore/Workspace/AlertWindowViewModel.swift:849-866 puts the reason only into the tooltip; canSave (:1023) is asked in save() and not used to dim the button
- Sure: seen and cause read

### N79 · fault · The notification of an option price alert draws the stock against the option price: a flat line, "TSLA that day · alert at 8.95"
- Steps: `key cmd+1; right 350 501 (TSLA Dec 18 340 Put); wait 0.3; click 400 661 (Add Alert…); wait 0.7; click 944 206 (Option Price Above); click 1000 493; clear; type 8.95; key return; wait 30; key shift+cmd+n; click 330 162; click 600 185; wait 0.6; shot a`
- Expected: No chart, or the chart of the option; the level belongs to the option, not to TSLA at 346
- Got: TSLA's price as an almost straight line on top, the dashed line at 8.95 far below and the caption "TSLA that day · alert at 8.95"
- Cause: Sources/KeelCore/Workspace/NotificationsViewModel.swift:860-866: when the rule has no chartLevelPrice, alertLevel falls back to the first number with cents in the title
- Sure: seen and cause read

### N80 · fault · New Alert for an index offers bid, ask, size, volume and turnover conditions that an index can never meet
- Steps: `key cmd+,; click 60 132; scroll 450 400 0 -900; click 652 237 (Allow alerts on indexes); key cmd+w; key cmd+k; type spx; wait 0.5; key return; wait 0.6; key alt+cmd+a; wait 0.7; shot a`
- Expected: "Only the conditions that fit the subject appear" (design/r13/ALERTS.md:82). The Trade page itself says "An index has no order book" and "An index has no trades"
- Got: SPX shows Bid Rises Above, Ask Falls Below, Volume Above, 2x Usual Volume, Turnover Above, Bid Size Above, Ask Size Above, Halted or Resumed
- Cause: Sources/KeelDomain/Alerts/AlertKindCatalog.swift:443-454: groups(for:) knows account, stock position, option and symbol, no index
- Sure: seen and cause read

### N81 · polish · When an alert is changed later, the chart of its old notification shows the new level
- Steps: `add NVDA rises above a price just over the market; wait until it sounds; key shift+cmd+n; open it; tap Move Level…; type 184.00; key return; shot a`
- Expected: The notification keeps what happened: the level at which it sounded
- Got: Title and details say 184.52, line and caption "NVDA that day · alert at 184.00"
- Cause: Sources/KeelCore/Workspace/NotificationsViewModel.swift:861 takes chartLevelPrice of the live rule before the number in the title
- Sure: seen and cause read

### N82 · polish · A range typed the wrong way round is saved as "NVDA enters 185.00 to 181.00"
- Steps: `key alt+cmd+a; wait 0.5; click Enters a Range; wait 0.3; click the first value; clear; type 185; key return; wait 0.4; shot a`
- Expected: The two values are put in order, or refused with a reason
- Got: The alert is added and stands so in the note and in the list. It watches the right range, only the words are wrong
- Cause: Sources/KeelDomain/Alerts/AlertKindCatalog.swift:999 writes low and high as typed, while :1123-1125 and :1326 sort them
- Sure: seen and cause read

### N83 · polish · Choosing the same subject again in New Alert makes the value field disappear for half a second or more
- Steps: `key alt+cmd+a; wait 0.6; click 260 104; wait 0.3; key down; key return (NVDA again); wait 0.5; find TextField; wait 1; find TextField`
- Expected: The field stays
- Got: "NVDA rises above" with nothing behind it; the field 190.00 comes back about a second later. Seen three times, in Chinese
- Cause: not found; it seems to wait for the next price to be laid out
- Sure: seen

### N84 · polish · Without a connection New Alert explains its empty preview with a sentence about orders
- Steps: `key shift+cmd+d; wait 3; key alt+cmd+a; wait 0.7; shot a`
- Expected: A sentence about the preview: no bars until the connection is back
- Got: "Not connected to IB Gateway. Orders cannot be sent until the connection is back."
- Cause: The preview uses the text of the order gate, phrase.gateDisconnected (Sources/KeelCore/PhraseBook.swift:279-280)
- Sure: seen

## A47: Menus, keyboard, VoiceOver, Settings, the lock and the simulated account

### N85 · fault · A click elsewhere does not close a right-click menu of the chart, the sidebar or Portfolio; the click acts on what lies there and the menu stays
- Steps: `key cmd+2; right 700 400; wait 0.4; click 560 480; wait 0.3; find Menu; shot a (also: right 60 317, then click 700 800; key cmd+1; right 400 390, then click 700 750)`
- Expected: The first click outside only closes the menu, as in any Mac app and as the menus of New Alert and Notifications do
- Got: The bar under the click is pinned and the menu remains open over the page; only Esc or choosing an item closes it. Seen on all three places.
- Cause: Sources/KeelApp/MainWindowController.swift:985-1007 builds the KeelMenuView with onDismiss, but nothing watches clicks outside it; only Sources/KeelApp/Alerts/AlertsSupport.swift:434 lays a view under its menus that catches them. KeyRoutingWindow.sendEvent only reports activity
- Sure: seen and cause read

### N86 · fault · With an open menu VoiceOver finds no items: the menu is one empty element without a name
- Steps: `key alt+cmd+a; wait 0.6; click 260 104; wait 0.3; ax (also: key cmd+2; right 60 317; ax)`
- Expected: Menu items with title, tick and state, as every menu on the Mac
- Got: Only: Menu "". Neither names nor ticks can be read. Seen in New Alert and in the menu of the sidebar
- Cause: Sources/KeelUI/Layers/KeelMenus.swift:340-341 sets only the role .menu; no accessibility children for the rows
- Sure: seen and cause read

### N87 · fault · With Tab nobody reaches the Portfolio page: it goes round between the sidebar and the toolbar only.
- Steps: `size 1440 900; click 600 306; focus; then key tab; focus, fourteen times`
- Expected: Tab goes through the controls of the window in reading order and after the last one comes the first (comment in Sources/KeelUI/Layers/KeelKeyboard.swift above move(from:forward:)); a page must be usable with the keyboard.
- Got: From the table Tab goes to the list, +, the four list heads, the toolbar, then to nobody, and again to the list. Tabs, filter, Columns..., heads and rows never come. Shift-Tab goes round only inside the page (table, heads, Columns..., filter, tabs, hint, Edit) and never reaches the toolbar. Seen on two copies.
- Cause: Sources/KeelUI/Layers/KeelKeyboard.swift 160-164: give(to:) hands the search field of the toolbar its inner text field, which cannot be edited there (KeelInputControls.swift, apply(isEnabled: isEnabled && onOpenPanel == nil)). The window then has the keyboard itself, and the next Tab starts at the first stop.
- Sure: seen and cause read

### N88 · fault · The candles of the lock screen stop: at 2:33 PM the last 15-minute candle is still the one of 1:45
- Steps: `set a PIN; key cmd+2; wait until the simulated time is past 2:00 PM; key cmd+l; wait 1; shot a`
- Expected: A new candle every 15 minutes up to the time tag
- Got: The last candle grows on with every price, a gap opens before the time tag (seen at 2:08, 2:15, 2:25 and 2:33 PM). The same as N17 on the Trade page, here on the lock screen
- Cause: Sources/KeelCore/Workspace/LockScreenViewModel.swift:407-415 only draws store.market.bars(key); no new bar is added there. Probably the same place as N17
- Sure: seen

### N89 · fault · Settings > Trading: a plain 3 in Stop distance or Target silently means 3 dollars, not 3% or 3R
- Steps: `key cmd+,; click 60 100; scroll 450 400 0 -900; switch on Attach a stop and a target; click the field Stop distance (2%); clear; type 3; key return; the same for Target (2R); key cmd+w; key cmd+2; key b; wait 0.7; shot a`
- Expected: The unit is kept or shown, or the row says what 3, 3% and 3R mean; it is a default for every stock
- Got: The fields show "3", without any help text. The order window sets stop 181.31 and target 187.31 for a limit of 184.31, so 1.0 R instead of 3 R; on a stock of 5 dollars the stop would stand at 2
- Cause: Sources/KeelCore/Workspace/SettingsViewModel.swift:722-732: isDistance takes a bare number and saves it as typed, the row has no help
- Sure: seen and cause read

### N90 · fault · With everything sold the account still shows 34,969 of margin in use, and Margin outlook still counts the options expiring Dec 18.
- Steps: `size 1440 900; menu Trade > Cancel All Orders...; confirm twice; close every position with its Close... button, the warnings ticked, Confirm; wait until Positions says 0; shot a; click 1034 126; wait 0.6; shot b`
- Expected: Without positions and orders initial and maintenance margin are 0 and excess liquidity is about the net liquidation; the outlook follows the positions (design/docs/FEATURE-SPEC.md, account figures).
- Got: 0 positions, net liquidation 249,090.43, but initial margin 34,969.10, maintenance margin 32,134.88, excess liquidity 216,955.75. The outlook says 116,900.30 at 4:00 PM and 131,660.30 'After the options expiring Dec 18', exactly as at the start, and 3 day trades left although NVDA and AMD had been bought and sold on the same day.
- Cause: Sources/KeelSimulate/SimulatedBroker.swift 2974-2980 only adds changes to a fixed starting margin; 3005-3012 hands on dayTradesRemaining, lookAhead and postExpiration unchanged. A fault of the simulated market, not of the page.
- Sure: seen and cause read

### N91 · fault · The account figures always say 'as of 1:50 PM · IB updates these about every 3 minutes', whatever time it is.
- Steps: `size 1440 900; send a small order and let it fill; wait until after 2:00 PM; shot a; click 1034 126; wait 0.6; shot b`
- Expected: The stamp names the moment of the last update: prototype account.js 'as of ' + ac.asOf + ' · IB updates these about every 3 minutes'.
- Got: After 2:00 PM and after fills that changed net liquidation, cash and margins it still says 1:50 PM, also at the foot of Margin outlook. Without a fill the figures stand still for more than ten minutes.
- Cause: Sources/KeelSimulate/SimulatedBroker.swift 2951 and 3008 hand on asOfMinuteET of the starting state (CanonicalMarket.swift 154).
- Sure: seen and cause read

### N92 · polish · VoiceOver does not get the rows of Added by You, the messages of the PIN sheet, the text of Reset Keel? and the values in Connection
- Steps: `key cmd+,; click 60 164; ax; tap Set PIN…; type two different PINs; key return; find not the same; click 60 196 (Connection); ax`
- Expected: What is written can be read out, errors too (the sheet refuses a PIN and says why only in the picture)
- Got: The list "Added by You" has no AMD and SPY in it; "The two new PINs are not the same." and "Incorrect PIN" are not found; Host, Port and Account have no text; the body of the Reset question is missing
- Cause: Sources/KeelApp/Workspace/LockScreenStocksView.swift:262-264 (role and label, no rows); Sources/KeelApp/Workspace/ChangePinSheet.swift:56-58, 106 (message is no element); SettingsWindowController.swift (texts of value rows)
- Sure: seen and cause read

### N93 · polish · After switching to Chinese, VoiceOver names of the order window and of the market strip field stay English
- Steps: `key cmd+,; choose <Simplified Chinese> under Language; key cmd+w; key cmd+2; key b; wait 0.7; ax`
- Expected: Names in the chosen language, as the visible text
- Got: RadioGroup "Side", "Size in", "Time in force", CheckBox "Stop and target"; in Settings the group "Symbols" and the field "Symbol". Everything visible is Chinese
- Cause: Sources/KeelApp/Trading/OrderFormView.swift:367 and :418 set accessibilityLabel when the control is built; a change of language seems not to write it again
- Sure: seen

### N94 · polish · In the replay of an overnight moment three places name two different days for the same moment
- Steps: `key shift+cmd+n; wait 0.3; click 330 162 (All); wait 0.3; tap Yesterday 11:45 PM; wait 0.8; shot a`
- Expected: One date; 11:45 PM belongs to Thu, Dec 3
- Got: The list says "Replaying Thu, Dec 3, 11:45 PM ET", the head "Replaying Fri, Dec 4", the sidebar "As of Dec 4, 11:45 PM ET", a moment that has not come yet today
- Cause: Sources/KeelCore/ViewModels/WatchlistViewModel.swift:1512-1518 and Sources/KeelApp/Trade/ListPaneView.swift:1552: label of the trade date together with the clock time of the calendar day
- Sure: seen and cause read

### N95 · polish · With text size Large the last lines under the order book of Trade are cut in half at the window's edge
- Steps: `key cmd+,; Text size Large; key cmd+w; key cmd+2; wait 0.4; shot a; scroll 480 850 0 -200; shot b (window 1440 x 900)`
- Expected: The text is whole or can be scrolled to
- Got: "Depth lines 1 of 3 (shared with TWS)" is cut through the middle, with and without a note bar; scrolling moves nothing. Seen in Chinese and Light
- Cause: not found
- Sure: seen

### N96 · polish · An unknown symbol for the market strip only leaves Add dimmed, without a word
- Steps: `key cmd+,; scroll 450 400 0 -900; click the field Symbol under Market Strip; type zzzz; wait 2; key return; shot a`
- Expected: A short reason, as the other symbol fields give
- Got: The field keeps ZZZZ, Add stays grey, Return does nothing, no text appears
- Cause: not found
- Sure: seen

### N97 · polish · Chinese uses different words for the same thing in the order window and on Trade
- Steps: `in Chinese: key cmd+2; shot a; key b; wait 0.7; shot b`
- Expected: One word for one thing, one spelling
- Got: Under the book Trade says <best bid> / <best ask> / <last trade>, SMART <smart book>, <depth subscription>; the order window says <bid 1> / <ask 1> / <latest>, SMART <depth from>, <depth quota>. The stop is <Sell stop> on the Trade chart and <Sell> <stop> (with a space) in the order window, the closing review and Portfolio
- Cause: different keys in Sources/KeelCore/Resources/zh-Hans.lproj/Localizable.strings
- Sure: seen

### N98 · polish · In Chinese Margin outlook says '<Excess liquidity> <price> <ET> 4:00 PM': the word for price stands where a time is meant.
- Steps: `open portfolio-2 new chinese; size 1440 900; click 1034 126; wait 0.6; shot a`
- Expected: English: 'Excess liquidity at 4:00 PM ET'.
- Got: 'at 4:00 PM ET' is translated like 'at 185.00'.
- Cause: Sources/KeelCore/ViewModels/AccountHeaderViewModel.swift 595 sends the text through EngineText.explained, where most likely 'peek.fact.p.atN' = '<price> %@' (zh-Hans Localizable.strings 3417) catches it.
- Sure: seen and cause read

## A question to the owner, no step

### N99 · fault · Settings still promises to hide balances while the screen is shared, and nothing does it (A4)
- Steps: `key cmd+,; click 60 164; scroll 450 400 0 -900; shot a`
- Expected: The switch does what its text says, or the text says what it does
- Got: Text and switch as in the first walk; A31 left it open as a question to the owner
- Cause: docs/dev/reports/A31.md, Questions, 1: macOS does not tell an app that its screen is shared
- Sure: seen
