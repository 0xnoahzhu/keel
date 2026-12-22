# The first walk through the opened app: what does not work

On 2026-12-22 six sessions used the opened app (main at `9f65bc1`, optimized build, simulated market) the way a person does, through the hidden hand (`docs/dev/hand/README.md`), and wrote down what does not work. The steps are commands of that hand; a fresh copy of 1440 x 900 is meant unless they say otherwise. `Cause` is what the session read in the code of that day; the lines have moved since. `Sure` says whether it was seen, and whether the cause was read. A step of the plan names the findings it repairs by their number.

Rules for repairing one: repeat it first (the newest main may have repaired it already, then say so); repair the cause, not the one place; write a test that uses the window like a person (`Tests/KeelAppTests/Support/`), and try it with the hand at the end.

## S — The window itself: menu bar, shortcuts, sidebar with its lists, index strip, toolbar, sizes

### S1 · blocker · The buttons of every confirmation alert tried do nothing on a click, so a list cannot be deleted and Cancel All Orders cannot be confirmed; only Esc closes the alert.
- Steps: `menu Trade > Cancel All Orders…; wait 1; tap Keep Orders; wait 0.5; tap Cancel All Orders; shot x. Same with menu File > Manage Lists…; click the bin of a list; tap Delete List`
- Expected: Keep Orders closes, Cancel All Orders cancels, Delete List deletes with Undo (docs/dev/ANSWERS.md sidebar list rules; FEATURE-SPEC.md)
- Got: The alert stays as it was for all four buttons (Keep Orders, Cancel All Orders, Cancel, Delete List), with a quick click and with a slow press and release. Seen in fresh copies.
- Cause: Sources/KeelApp/MainWindowController.swift:671-682 sets existing.overlay = alert on every store change; Sources/KeelUI/Layers/KeelSheetsAndAlerts.swift overlay didSet calls rebuildAlertControls(), so the button that got mouseDown is thrown away before mouseUp (KeelButton acts on mouseUp only if pressed). What changes the store on each press was not pinned down; a candidate is the user-activity note to the lock (LockScreenViewModel.noteActivity).
- Sure: seen

### S2 · blocker · Command-K and Command-F open the search panel without giving it the keyboard, so what the user types runs as app shortcuts.
- Steps: `key cmd+k; wait 0.6; focus; type aap; key return; shot x`
- Expected: The panel opens with the cursor in the field and takes the typing; its own footer says Up/Down to move, Return to open (FEATURE-SPEC.md, search and order line)
- Got: The keyboard stays in the page: the 'a' closed the panel and opened Add to Mine. A 'b' or 's' is the shortcut for Buy or Sell. Typing works only after a click into the toolbar field.
- Cause: Sources/KeelCore/KeelStore.swift:1162 and 1186 only call togglePopover("palette"); Sources/KeelApp/Trading/CommandPalettePopover.swift syncWithStore and ToolbarController.swift never call makeFirstResponder
- Sure: seen and cause read

### S3 · blocker · The plus button, key A, New List and Rename show a name field without the keyboard, so typing goes to the app and can open an order window.
- Steps: `key a; wait 0.4; focus; type s; shot x. Also: menu File > New List…; type Watch`
- Expected: The field has the cursor (docs/dev/ANSWERS.md lines 18-35; prototype watchlist.js)
- Got: Typing 's' opened Sell NVDA, 'b' Buy NVDA. After New List the 'a' of 'Watch' swapped the name field for 'Add to New List' and the list stayed 'New List'. Esc does not close the field either, because it does not have the keyboard.
- Cause: Sources/KeelApp/Trade/ListPaneView.swift:567-647 creates the KeelTextField and nobody makes it first responder
- Sure: seen and cause read

### S4 · blocker · Pressing Esc, or clicking elsewhere, while the Add to list field holds text adds the highlighted symbol instead of closing the field.
- Steps: `key a; click 110 203; type DIS; wait 0.4; key esc; shot x`
- Expected: ANSWERS.md line 21: 'Esc or leaving it closes it'
- Got: Note 'Added DIS to Mine'. With NF and a click elsewhere NFLX was added.
- Cause: Sources/KeelUI/Controls/KeelInputControls.swift:228-231 controlTextDidEndEditing always calls onCommit; ListPaneView.swift:600-630 commits the highlighted match, also when the field ends because it is being removed
- Sure: seen and cause read

### S5 · blocker · After one symbol has been added, each further letter typed in the field adds the first match at once, without Return.
- Steps: `key a; click 110 203; type PLTR; key return; wait 0.4; type S; wait 0.4; shot x`
- Expected: Only Return or a click on a result adds (ANSWERS.md, sidebar list rules)
- Got: 'Added SMCI' after the letter S; the letter O added ORCL, then ARM. Seen in three runs, also after the field was emptied once.
- Cause: Same end-of-editing commit as above (KeelInputControls.swift:228-231); what ends the editing after each letter was not pinned down
- Sure: seen

### S6 · fault · A symbol removed or moved through the right-click menu gives no note with Undo, and Undo is dimmed or names the action before it.
- Steps: `right 60 317; wait 0.4; tap Remove from List; wait 0.5; menus`
- Expected: Removing shows a note with Undo, as the Delete key does (ANSWERS.md, sidebar list rules)
- Got: No note; Edit > Undo dimmed in a fresh copy. After an earlier add it read 'Undo Add COIN to Mine' but undid the move.
- Cause: Sources/KeelApp/MainWindowController.swift about 1036-1053 calls store.watchlistStore directly without refreshT16UndoAndWatchlists, which the Delete key path does (Sources/KeelCore/ViewModels/WatchlistViewModel.swift about 1362)
- Sure: seen and cause read

### S7 · fault · In a sidebar list, from the second sort on, the head shows the new arrow while the rows keep the order of the sort before, as long as the pointer stays there.
- Steps: `drag 135 234 135 234 hold; wait 0.15; drop 135 234; wait 0.5; drag 235 234 235 234 hold; wait 0.15; drop 235 234; wait 1; shot x`
- Expected: Rows follow the head that was just clicked (ANSWERS.md, sort by each head)
- Got: Arrow at Chg %, rows still ordered by Last
- Cause: WatchlistViewModel.swift:937-946 endWatchlistColumnMoveOrSort goes straight to cycleWatchlistSort; only ListPaneView.swift:398 cycleSort clears heldSymbolOrderWhilePointing
- Sure: seen and cause read

### S8 · fault · The menu of the list name, the right-click menus and the add results open at the wrong height, far from what was clicked.
- Steps: `click 38 206; wait 0.4; shot x; key esc; right 60 317; shot y`
- Expected: The popover hangs under the name (y about 225), the menu opens at the pointer (prototype Q-Peek.src.html, watchlist.js)
- Got: The popover opens at y about 405, over the rows; the menu of the row at y 317 opens at about 583; Reset Columns opens about 270 pt too low. An unknown symbol therefore seems to give no answer near the field.
- Cause: ListPaneView.swift:444-453 enclosingWorkspaceRootView climbs to NSThemeFrame (y upward) instead of the flipped root view; used at 440, 912, 925, 995
- Sure: seen and cause read

### S9 · fault · Dragging a chip of the market strip in Settings only selects it; the order cannot be changed with the mouse although the text says 'Drag to reorder.'
- Steps: `click 1416 67; wait 0.5; drag 605 432 740 432 hold; wait 0.3; shot x; drop 740 432; wait 0.5; shot y`
- Expected: The chip follows the pointer and takes its new place (Settings text; docs/DECISIONS.md, order by dragging)
- Got: SPX is highlighted, does not move during the drag and stays first. Seen in two copies.
- Cause: Sources/KeelApp/Workspace/MarketStripReorderView.swift mouseDown calls viewModel.focusStripSymbol, whose onChange (SettingsViewModel.swift:587-591) seems to rebuild the pane: SettingsWindowController.swift:315 drops the view and :388 makes a new one, so the pressed view is gone before mouseDragged. Read from the code, not traced.
- Sure: seen and cause read

### S10 · fault · At the smallest window (960x600) the order window's order book is drawn over the 'If it fills' row and the Clear and Close buttons.
- Steps: `size 960 600; wait 0.3; key b; wait 0.5; shot x`
- Expected: Nothing overlaps at the smallest size the window allows (task; LIQUID-GLASS-RULES.md: support any window size)
- Got: The last book rows, the spread line and the venue lines lie on Amount, Position after, Clear and Close, which cannot be read. At 1100x700 it fits.
- Cause: Sources/KeelApp/Trading/OrderLeftChartAndBookView.swift:536-563 gives the chart a fixed chartBlockHeight and the book only the rest; the book draws all its rows beyond its frame
- Sure: seen and cause read

### S11 · fault · View > Hide Toolbar pushes the sidebar up under the window's three buttons, which then lie on the Portfolio row.
- Steps: `menu View > Hide Toolbar; wait 0.5; zoom x 0 0 330 130`
- Expected: The page rows stay clear of the close, minimize and zoom buttons (LIQUID-GLASS-RULES.md, sidebar)
- Got: The buttons cover the icon of Portfolio; a click there hits a window button (it put the window away in my copy)
- Cause: Sources/KeelApp/MainWindowController.swift:422 sets topClearanceHeight to 12 when the toolbar is hidden
- Sure: seen and cause read

### S12 · fault · The window's size is not kept: after quitting and opening again it is back at 1440x900.
- Steps: `size 1200 760; quit.sh shell; open.sh shell (without new); windows`
- Expected: Size as left (task: after reopening page, lists, sizes and settings are as left)
- Got: 1440 x 900. List, sort, sidebar width, hidden strip and gallery were kept.
- Cause: MainWindowController.swift:139-140 always starts with KeelMetrics.windowDefaultSize; no frame autosave or stored frame anywhere in Sources
- Sure: seen and cause read

### S13 · fault · Command-F opens the search with the word 'find' already typed and says that nothing matches 'find'.
- Steps: `key cmd+f; wait 0.6; shot x`
- Expected: An empty search field
- Got: Field holds 'find': Nothing matches "find"…
- Cause: Sources/KeelCore/KeelStore.swift:1185-1186 togglePopover("palette", argument: "find"); CommandPalettePopover.swift syncWithStore types the argument into the field
- Sure: seen and cause read

### S14 · fault · Trade > Replay Day… on a page without the timeline opens an empty box with the raw text 'timeline.calendar'.
- Steps: `key cmd+1; menu Trade > Replay Day…; wait 0.5; shot x`
- Expected: Goes to Trade and shows the calendar of trading days, or the item is dimmed
- Got: A small box reading timeline.calendar
- Cause: KeelStore.swift .replayDay only toggles the popover; MainWindowController.swift:647-669 syncGenericPopoverOverlay shows popover.id as its label
- Sure: seen and cause read

### S15 · fault · Trade > Attach Stop and Target… proposes a day order about 1 % below the price instead of 3 % below and good till cancelled.
- Steps: `menu Trade > Attach Stop and Target…; wait 0.5; shot x`
- Expected: Prototype design/mockup-src/app/parts/chrome.js:36: stop 3 % below, GTC
- Got: Stop 182.45 at a last price of 184.22, time in force DAY
- Cause: KeelStore.swift dispatchCommand case .stopTarget passes neither price nor time in force
- Sure: seen and cause read

### S16 · fault · File > Open Chart in New Window on Portfolio or Trade opens no window, but the app then behaves as if one were open.
- Steps: `key cmd+2; menu File > Open Chart in New Window; wait 0.6; windows; key space; menus`
- Expected: A chart window, or the item dimmed (FEATURE-SPEC.md, pop-out windows)
- Got: No window. Space no longer opens the preview, the first Esc closes the invisible window, Keep on Top and Back to Main Window are enabled.
- Cause: KeelStore.swift:1170 openAuxiliaryWindow("grid.popout"); only popOutChartsSet on the Charts page makes a window
- Sure: seen and cause read

### S17 · fault · With a Charts pop-out in front, Window > Keep on Top and Back to Main Window are dimmed, Window > Keel does not bring the main window forward, and B or Command-K open behind it.
- Steps: `key cmd+3; click the pop-out button at the right end of the tools; wait 0.8; menus; menu Window > Keel; key b; windows`
- Expected: FEATURE-SPEC.md line 103: the child window has Keep on top and Back to main window
- Got: Both items dimmed (the window's own two buttons work); the order window appears in the main window behind while the keyboard stays in the pop-out
- Cause: The menu reads isPopOutWindow, which popOutChartsSet (ChartsGridViewModel.swift:912) never sets; KeelStore.swift:1289-1295 .keelWin only clears overlays
- Sure: seen and cause read

### S18 · fault · Trade > Depth and Time & Sales leaves the lower half on News, Facts or Activity instead of showing the book.
- Steps: `key cmd+2; tap News; menu Trade > Depth and Time & Sales; wait 0.4; shot x`
- Expected: Prototype Q-Peek.src.html hooks.command 'book': shows details and the Book tab
- Got: The News tab stays
- Cause: KeelStore.swift case .book does not choose the tab
- Sure: seen and cause read

### S19 · fault · With the order window open, B and S do not change its side and Option-Command-I does not close it, because the whole menu is dimmed.
- Steps: `key b; wait 0.5; key s; wait 0.5; shot x; key alt+cmd+i; shot y`
- Expected: Prototype Q-Peek.src.html hooks.command: buy/sell with the window open change the side; 'inspector' hides the window and keeps the draft
- Got: S leaves it at Buy; both commands and Show Inspector are dimmed
- Cause: KeelStore.swift:1075 modalBusy is true for any sheet, and CommandRouter.swift:130-138 with :655 allows only lock, about, appearance and the text commands then
- Sure: seen and cause read

### S20 · fault · A clicked button keeps the keyboard, so the next Space presses it again instead of opening the preview.
- Steps: `click 1416 67; wait 0.4; key esc; click 480 67; wait 0.4; key space; wait 0.5; shot x`
- Expected: Space previews the selected index (prototype Q-Peek.src.html key(): takes the focus off a button, then opens the preview)
- Got: Settings opens again, because Edit still has the ring
- Cause: Sources/KeelUI/Controls/KeelButtons.swift:111 and 409 accept the keyboard on a click, and nothing gives it back to the page
- Sure: seen and cause read

### S21 · fault · After a click on the gallery half of the toolbar switch, Left and Right flip the page back to the list instead of walking the tiles.
- Steps: `key cmd+2; click 807 26; wait 0.4; key right; wait 0.4; shot x`
- Expected: Keyboard Shortcuts window: Left/Right walk gallery tiles
- Got: The page is a list again. Down and Space do reach the tiles.
- Cause: Sources/KeelUI/Controls/KeelChoiceControls.swift:217-238: the segmented control keeps the keyboard and takes Left and Right
- Sure: seen and cause read

### S22 · fault · In the Set PIN sheet Tab does not go to the second field, so the second typing replaces the first and the PINs never match.
- Steps: `key cmd+,; click 460 353; tap Set PIN…; wait 0.5; click 820 444; type 135790; key tab; type 13; shot x`
- Expected: Tab moves to New PIN again; the sheet opens with the cursor in New PIN
- Got: New PIN holds two dots, New PIN again is empty; Return says 'The two new PINs are not the same.' The sheet opens without the keyboard. With mouse clicks into both fields it works.
- Cause: not found (no next key view between the two fields is the likely reason)
- Sure: seen

### S23 · fault · In a list longer than the sidebar the last column loses part of its % sign under the scroll bar when scroll bars always show.
- Steps: `click 38 206; choose New Scanner List > Hot by volume; wait 0.6; shot x`
- Expected: No column is cut
- Got: Half of the % sign is covered
- Cause: ListPaneView.swift about 1343: rowsView takes bounds.width, not the width of the clip view
- Sure: seen and cause read

### S24 · fault · Charts keeps the tiles of the old window size when the window was made smaller on another page, so the third column is out of reach.
- Steps: `key cmd+3; wait 0.8; key cmd+1; size 1000 650; wait 0.5; key cmd+3; wait 5; shot x`
- Expected: Three columns that fit
- Got: Two columns, the second cut at the right edge, until the window or sidebar is resized on Charts. Tiles also stayed in their old places after choosing the set Macro.
- Cause: Sources/KeelApp/Charts/MultiChartGridView.swift:138-150 move() sets the target and leaves the frame to animator(); in the hidden copy that animation does not finish and the guard on targetFrame stops any later correction. The tool may be the reason; check once on a visible window.
- Sure: unsure

### S25 · polish · A very short press on a column head sorts one click late, by the head clicked before.
- Steps: `click 135 234; wait 0.6; click 235 234; wait 0.6; shot x`
- Expected: Each click sorts by the head clicked
- Got: The first click does nothing, the second sorts by the first head. A slow press works.
- Cause: ListPaneView.swift:841-862: begin and end run in two separate Tasks, so the end can find no press yet
- Sure: unsure

### S26 · polish · The View menu says 'Hide Inspector' after the order window opened by Option-Command-I was closed with Esc.
- Steps: `key alt+cmd+i; wait 0.4; key esc; key esc; menus`
- Expected: Show Inspector
- Got: Hide Inspector
- Cause: isInspectorVisible is written only at KeelStore.swift:1214 and read at 1090
- Sure: seen and cause read

### S27 · polish · Notes in the sidebar are cut off at the normal width.
- Steps: `click 38 206; choose New Scanner List > Hot by volume; wait 0.5; zoom x 0 180 300 200`
- Expected: The note can be read
- Got: 'List "Hot by volume" cre…', 'Removed META from Mi…'
- Cause: not found
- Sure: seen

### S28 · polish · In a 960 wide window with a widened sidebar the words in the search field run into its Command-K mark.
- Steps: `size 960 600; key cmd+1; drag 263 400 310 400; wait 0.5; shot x`
- Expected: The placeholder ends before the mark
- Got: 'Search or type an orde' touches the mark
- Cause: not found
- Sure: seen

### S29 · polish · The arrow keys do not move through the results of the add field; Return always takes the first.
- Steps: `key a; click 110 203; type A; wait 0.4; key down; key return; shot x`
- Expected: The task asks for choosing by keyboard; the prototype (watchlist.js:217) also takes only the first
- Got: The first match is added
- Cause: AddSymbolPopover.swift:214 moveHighlight has no caller
- Sure: seen and cause read

## P — The Portfolio page

### P1 · blocker · Place Again on a cancelled SELL order, chosen from the gallery's right-click menu, opens a BUY order of 100 at the market's price
- Steps: `size 1440 900; click 575 241; click 809 26; wait 0.8; right 400 330; wait 0.6; click 455 398; wait 1.2; find Sheet; shot a`
- Expected: The order window with the values of the cancelled order (Sell 100 NVDA, limit 195.00, GTC). Prototype Q-Peek.src.html lines 582-584 and 923: ticket({sym, side, type, qty, entry, tif}). The same command in the preview panel does this correctly.
- Got: The window 'Buy NVDA' opens. Seen twice, the second time on a fresh copy. For a cancelled 'Sell 600 NVDA, stop 172.00, GTC' it offered 'Buy 100 NVDA, limit 184.39, day order'.
- Cause: Sources/KeelApp/Portfolio/PortfolioPageViewController.swift ~735-738, buildGalleryTileContextMenu: the 'again-' item calls openOrderTicket(symbol: sym, side: .buy) and takes neither side, type, quantity, price nor TIF from the order.
- Sure: seen and cause read

### P2 · blocker · A working order cannot be changed: Modify, new price, Return opens an empty order window
- Steps: `size 1440 900; click 412 241; hover 500 362; click 1295 362; wait 0.8; click 1270 455; clear; type 230; key return; wait 1.2; shot a`
- Expected: The review of the change of the AAPL order (238.00 to 230.00) with Confirm. The popover itself says 'Nothing changes at IBKR until you confirm in the review.'
- Got: A large window without any text, with blank buttons and an empty chart. If an order window had been opened earlier in the run, that one appears instead (seen: 'Buy AMD', with prices standing still). After Esc the row shows '→ 230.00 · Modify…', which can only be dropped.
- Cause: KeelCore/ViewModels/PortfolioViewModel.swift 1587-1600 openModifyOrderReview calls KeelStore.swift 3382 openT16ReviewForOrderModification, which sets the sheet 'review' with the ORDER id. KeelStoreTrading.swift 272-293 openedReview() reads that argument as a contract id or symbol, finds no position and returns nil, so OrderWindowSheetController.swift 277 onwards has no review and keeps the empty or old form.
- Sure: seen and cause read

### P3 · blocker · In the Positions list the items of the right-click menu do nothing when clicked with the mouse
- Steps: `size 1440 900; right 400 306; wait 0.8; click 460 360; wait 1; find Sheet`
- Expected: 'Add to Position…' opens the order window, as it does by keyboard (right 400 306; key down; key down; key return gives 'Buy NVDA') and as the same menu does in the gallery.
- Got: The menu closes and nothing happens. Seen on three copies, for Add to Position…, Add Alert…, Show Orders, and for Columns… in the head menu. Items are not highlighted under the pointer either. The menus on Orders, Filled, Cancelled and in the gallery work by mouse. It depends on the order of two updates, so a real mouse may sometimes succeed.
- Cause: PortfolioTableView.swift ~1818-1822 mouseMoved reports a hover on every move; PortfolioViewModel.swift 1040-1055 setPortfolioPositionsHovered notifies even when nothing changed; MainWindowController.swift 722-815 syncMenuAndTooltipOverlays then builds a new menu view with its own handler (~987), which does not know the ids of the page. PortfolioPageViewController.swift ~898-918 connects its handler only at its next layout.
- Sure: seen and cause read

### P4 · blocker · The arrow keys jump over every second position
- Steps: `size 1440 900; click 700 306; key down; wait 0.5; shot a`
- Expected: Down goes from NVDA to AAPL. The hint line on the page says 'The arrow keys move to the next row'.
- Got: Down goes from NVDA to MSFT, then to SPY; with the preview open from AAPL to META. AAPL, META and QQQ cannot be reached in one direction. Confirmed on two fresh copies.
- Cause: MainWindowController.swift 162-170 passes the key on to the table, which moves its own selection, and handles the same key again in a Task (247-284), which walks one row more.
- Sure: seen and cause read

### P5 · fault · Return on a selected position does not open it, although the page says it does
- Steps: `size 1440 900; click 700 306; key down; key return; wait 0.05; zoom a 264 220 1176 300; wait 1; shot b`
- Expected: Trade opens with the symbol. Hint line: 'Return opens it'; prototype Q-Peek.src.html line 804.
- Got: The page stays on Portfolio. For a moment a text box with the symbol opens in the first cell, and the table loses the keyboard. The same with the preview open. A double click opens it correctly, and Return works in the gallery.
- Cause: NSTableView starts its cell editor on Return before the Task in MainWindowController.swift 247-296 runs; isEditingText (296) is then true and the key is ignored. The table class (PortfolioCanvasNSTableView in PortfolioTableView.swift) neither handles the key nor forbids editing its columns.
- Sure: seen and cause read

### P6 · fault · The Modify popover shows its price field as active, but typing goes to the table and to shortcuts
- Steps: `size 1440 900; click 412 241; hover 500 334; click 1295 334; wait 0.8; focus; type abc; wait 0.3; shot a`
- Expected: The price is selected and ready for typing: prototype app/parts/portfolio.js, modify ('with the price ready for typing (review of 2026-12-20)').
- Got: Focus stays in the table: digits do nothing, 'a' and 'b' trigger Add to list and the window 'Buy AMD'. After a click into the field typing works, but Tab does not go to Quantity: it counts as Return, parks the change ('→ 200.56') and opens the review.
- Cause: ModifyOrderPopover.swift 312-314 only draws the focus ring; nothing in PortfolioPageViewController.swift ~875-890 (syncPopoverAndMenuOverlays) calls makeFirstResponder, and the two fields are not linked for Tab.
- Sure: seen and cause read

### P7 · fault · After confirming Close Position the app warns that a closing order is already working instead of saying what it sent
- Steps: `size 1440 900; hover 500 446; click 1328 446; wait 1.3; click 1170 762; wait 0.6; shot a`
- Expected: The note 'Sent to IBKR: Sell 100 QQQ, limit 535.41 …', as after every other order.
- Got: An amber warning 'A closing order for QQQ is already working.' The order itself was sent once and filled. A trader must think that the click failed or that an older order was in the way. Seen with QQQ and with the TSLA put.
- Cause: KeelStoreTrading.swift 272-293: once the session has an outcome, openedReview() (asked again while the window still stands) starts a second close review; the first order is working now, so .failure posts the refusal and closes the window.
- Sure: seen and cause read

### P8 · fault · Replay This Moment and the blue times show another symbol than the row's
- Steps: `size 1440 900; click 330 241; dbl 700 306; wait 1.2; click 70 68; wait 0.8; click 575 241; click 294 334; wait 1.4; shot a`
- Expected: The chart of the row's symbol at that minute; the row is about META, so META at 10:22.
- Got: The minute is right, the symbol is the last one shown on Trade: the 10:22 time of the cancelled META order opened NVDA at 10:22, and the cancelled NVDA order opened AAPL at 11:05. The prototype's do.replay(day, minute) names no symbol either, so the design has to say so too. (In my run the row stood at y 358 instead of 334: aim at the META row.)
- Cause: PortfolioPageViewController.swift 494-500: onReplayMoment carries only the day and the minute; enterReplay is called without selecting the symbol.
- Sure: seen and cause read

### P9 · fault · Replay This Moment in the gallery menu goes to 9:30 AM instead of the moment of the order
- Steps: `size 1440 900; click 575 241; click 809 26; wait 0.8; right 400 330; wait 0.6; click 455 374; wait 1.5; shot a`
- Expected: 11:05 AM, the time on the tile. Prototype Q-Peek.src.html 922: do.replay(r.day, r.minute).
- Got: Trade shows the last symbol (QQQ in my run) at 9:30 AM. The day tile in Filled uses the same handler (read, not clicked).
- Cause: PortfolioPageViewController.swift ~729-734: 'replay-' calls enterReplay(dayOffset: 0, relativeMinuteET: nil) for every tile.
- Sure: seen and cause read

### P10 · fault · Several items of the gallery's right-click menus do nothing
- Steps: `size 1440 900; click 809 26; wait 0.8; right 400 300; wait 0.5; click 460 347; wait 1; find Sheet`
- Expected: 'Reduce Position…' opens the sell window, and Add Alert…, Open Option Chain, Show Orders and Show Only do what they say (Q-Peek.src.html 968-970 and 987 onwards).
- Got: Reduce Position… on a position tile and Add Alert… and Show Only NVDA on an order tile were clicked: nothing happens. Add Alert…, Open Option Chain and Show Orders on a position tile have no handler either (read). Modify… on an order tile opens its popover over the fourth tile, pointing at nothing.
- Cause: PortfolioPageViewController.swift ~697-745: buildGalleryTileContextMenu knows only ql, trade, add, close, mod, cancel, replay and again; every other id gets handler nil. Modify passes anchor: nil.
- Sure: seen and cause read

### P11 · fault · Add Alert… in the right-click menu of a working order has no function
- Steps: `size 1440 900; click 412 241; right 500 334; wait 0.6; tap Add Alert…; wait 1; shot a`
- Expected: The New Alert window for the order's symbol: prototype app/parts/portfolio.js, ordMenu: A.cmd('alert', {sym}).
- Got: The item stands in the menu undimmed but has no handler. I saw it in the menu and read the code; I clicked the same item only in the gallery, where nothing happened.
- Cause: PortfolioTableView.swift ~1188-1191: the item 'alert-<order id>' gets handler nil.
- Sure: unsure

### P12 · fault · The charts on the order tiles end in a price jump that never happened
- Steps: `size 1440 900; click 412 241; click 809 26; wait 1; zoom a 264 250 1100 180`
- Expected: The day's line up to the last price, with the order's price as a dashed line: Q-Peek.src.html 895-905 (ordLine; the order price is only included in the scale).
- Got: Every line ends with a vertical stroke to the order's price: NVDA falls from 184 to 172, AAPL rises from 221 to 238.
- Cause: PortfolioViewModel.swift 3861-3865 appends the order's price to the points of the line (sparkPts.append(lvlPx)).
- Sure: seen and cause read

### P13 · fault · In the gallery the arrow keys switch back to the list instead of moving between the tiles
- Steps: `size 1440 900; click 809 26; wait 0.8; click 620 330; key right; wait 0.4; shot a`
- Expected: The next tile is selected; the line above the tiles says 'Space previews the selected tile. Return opens it on Trade.'
- Got: The page flips to the list, because the keyboard stays in the List/Gallery switch that was clicked; a click on a tile does not take it. The next arrow flips it back.
- Cause: No call that gives the keyboard to the gallery was found: in Sources/KeelApp/Portfolio makeFirstResponder is used only in PortfolioTableView.swift 849.
- Sure: seen

### P14 · fault · Orders that are sent or cancelled never appear in Notifications, although Settings says they do
- Steps: `size 1440 900; click 412 241; click 679 241; wait 0.5; click 748 241; wait 0.8; click 800 496; wait 5; click 1137 26; wait 0.8; shot a`
- Expected: Entries for the cancelled orders: Settings > Notifications has 'Orders placed or changed' with In Keel switched on, and the example data shows 'Buy limit 134.00 × 200 AMD placed'.
- Got: Four orders cancelled and one sent: only the fill is listed.
- Cause: KeelStore.swift ~2594 (.orderUpdated) and ~2650 (.orderCancelled) never call deliverCategoryNotification; the kind .order is delivered nowhere.
- Sure: seen and cause read

### P15 · fault · Add on a short option proposes a limit price that does not fit the price step of 0.05
- Steps: `size 1440 900; hover 500 502; click 1206 502; wait 1.2; shot a`
- Expected: A price on the step the window itself names ('Price step 0.05'); Close and Reduce offer 9.15 and 9.00.
- Got: The Sell window opens with the raw bid (8.89, 9.01, 9.04), and the review accepts it.
- Cause: PortfolioViewModel.swift 4154-4197 openPortfolioContractOrderTicket: the default price is not rounded to the step.
- Sure: seen and cause read

### P16 · fault · The review of adding to a short option says that you hold none of it
- Steps: `size 1440 900; hover 500 502; click 1206 502; wait 1.2; click 1167 762; wait 1.5; shot a`
- Expected: A warning that names the short of 2 already held; the order window before it says 'Selling adds to your short of 2'.
- Got: 'You hold no TSLA Dec 18 340 Put: this opens a short option position, and IBKR may assign you.'
- Cause: The text review.fact.shortOptionAll (KeelCore en.lproj/Localizable.strings 1710) is used without looking at a short already held; the prototype's core.js 374 has the same wording.
- Sure: seen

### P17 · fault · Return does not answer the question 'Cancel this order?' and reaches the table behind it
- Steps: `size 1440 900; click 412 241; hover 500 334; click 1360 334; wait 0.8; key return; wait 0.1; shot a`
- Expected: Either the safe button answers, or nothing happens; no key should reach the page behind the question.
- Got: The question stays, and a text box 'AMD' opens in the dimmed table row behind it. Esc closes the question.
- Cause: KeelStore.swift ~1365 answers Return only for a button of the kind .default, which this question lacks, and the keyboard is not given to the question.
- Sure: seen and cause read

### P18 · fault · The buttons of a row cover its numbers when the columns fill the page
- Steps: `size 960 600; wait 0.8; hover 500 390; wait 0.4; shot a`
- Expected: The numbers stay readable: the prototype keeps a tail for the buttons (minmax(198px,1fr)).
- Got: Add, Reduce, Close and Options lie over the unrealized percentage. The same at 1440 x 900 when columns are added or widened, and even at the end of the sideways scroll.
- Cause: PortfolioTableView.swift 661-662 and 946 plan a tail of 204 points, but NSTableView sets its width back to the sum of its columns.
- Sure: seen and cause read

### P19 · fault · In the smallest window the open preview leaves only an unreadable strip of the Portfolio page
- Steps: `size 1440 900; click 700 334; key space; wait 0.8; size 960 600; wait 0.8; shot a`
- Expected: At the smallest allowed size the page or the preview is readable as a whole, for example by hiding the sidebar or letting the preview float.
- Got: Net liquidation reads '24…', Day P&L '+5,…', Excess liquidity '122…'; the table is a sliver with cut buttons; the buttons at the foot of the preview are cut by the window's edge.
- Cause: MainWindowController.swift ~839 always reserves the full width of the docked preview; no rule for a narrow window was found there.
- Sure: seen

### P20 · fault · Reset to Default in the menu of a column head is always dimmed
- Steps: `size 1440 900; drag 860 273 480 273; wait 0.8; right 500 273; wait 0.6; shot a`
- Expected: Available after columns were moved or widened, as in the Columns popover.
- Got: Dimmed although order and widths had been changed.
- Cause: PortfolioViewModel.swift ~1909 reports isDefault: true while the chooser is closed; the real value (3636) exists only while it is open.
- Sure: seen and cause read

### P21 · fault · Prices and the position wait until the sound of a fill has ended
- Steps: `size 1440 900; click 340 502; key b; wait 1; click 1167 762; wait 1.5; click 1170 762; wait 1; shot a`
- Expected: Prices, position and figures go on while a sound plays.
- Got: With the first version of the test tool, which never reported the end of a sound, the whole market stood still for good after a fill. That endless stop was the tool's fault and was gone once it was mended. What remains is read from the code: on a real Mac everything pauses for the length of each fill, reject, alert or connection sound. The pause itself was not measured.
- Cause: KeelStore.swift 711-718 handles the events one after the other and waits for each; deliverCategoryNotification (~2996) and the alert path (2941) await effects.sound.play, and LiveSystemEffects.swift 277-305 returns only when the sound has finished.
- Sure: unsure

### P22 · fault · VoiceOver reads other contents than the column heads of Orders and Filled announce
- Steps: `not found by use: read in the code`
- Expected: The value read for a cell belongs to its head.
- Got: Orders: the first column gives the symbol under the head 'Order', and Distance, TIF and Hours all give the state. Filled: venue and commission give the realized profit.
- Cause: PortfolioTableView.swift 1630-1702.
- Sure: unsure

### P23 · polish · The Modify popover accepts prices that cannot be right
- Steps: `size 1440 900; click 412 241; hover 500 334; click 1295 334; wait 0.8; click 1270 427; clear; type 9999999999; wait 0.3; shot a`
- Expected: A word beside the field for a price off the step or far from the market, before the review.
- Got: 9999999999 and 200.555 leave Review… available, and 200.555 is parked as 200.56 without a word. Empty, 0 and 'abc' dim the button, with no visible reason. Whether the review would object could not be seen, because it opens empty.
- Cause: PortfolioViewModel.swift 1555-1585 submitModifyPopoverToReview checks neither the price step nor the size.
- Sure: seen and cause read

### P24 · polish · Scrolled sideways, pieces of hidden columns stand left of the fixed Symbol column
- Steps: `size 960 600; wait 0.8; scroll 700 450 -300 0; wait 0.5; shot a`
- Expected: Nothing shows left of the fixed column.
- Got: Fragments such as 'Mar' in the head, digits in the rows and '486' in the total row. Seen at 1440 x 900 with added columns; the step given here is the shortest way to a table that scrolls and was not run in this form.
- Cause: not found
- Sure: seen

### P25 · polish · The plus signs in the Columns popover are cut off
- Steps: `size 1440 900; click 840 241; wait 0.8; shot a`
- Expected: A whole plus at the end of each column that can be added.
- Got: Only a dot of each plus is visible at the right edge of the list. This may depend on scroll bars that are always shown.
- Cause: ColumnChooserPopover.swift 301-306: the list uses the full width and leaves no room for the scroll bar.
- Sure: seen and cause read

### P26 · polish · The hint line comes back at every start after it was closed
- Steps: `click 1409 201; wait 1; then quit.sh and open.sh without new; size 1440 900; shot a`
- Expected: A hint closed with its x ('Hide this hint') stays closed; the columns changed in the same run were kept.
- Got: The line is there again after the next start.
- Cause: isQuickLookHintVisible is a property of PortfolioPageViewController; no code that stores it was found.
- Sure: seen

### P27 · polish · While a column head is dragged, the line that marks its landing place is hidden
- Steps: `size 1440 900; drag 860 273 480 273 hold; wait 0.3; zoom a 264 230 1176 120; drop`
- Expected: FEATURE-SPEC section 2: 'a blue vertical line marks where it will land'.
- Got: The floating head covers the line.
- Cause: PortfolioTableView.swift 1512-1530: the chip is centred on the pointer and drawn over the 2 point line.
- Sure: seen and cause read

### P28 · polish · The head of the sorted column loses its end
- Steps: `size 1440 900; click 860 273; wait 0.4; zoom a 264 230 1176 120`
- Expected: The name stays readable beside the arrow.
- Got: 'Avg…', 'Market v…', '% N…'.
- Cause: not found
- Sure: seen

## T — The Trade page: chart, tools, replay, tabs, options

### T1 · blocker · Modify after dragging an order line on the chart opens an empty order window: no text, a blank chart from 0.00 to 1.00, buttons without titles
- Steps: `menu View > Trade; click 440 140; wait 1; drag 1300 454 1300 474; wait 1; click 1290 440; shot`
- Expected: The review sheet of the changed order (FEATURE-SPEC 8; prototype app/parts/chart.js: modify calls A.do.review({kind:'modify'}))
- Got: A sheet without any content; only Esc leaves it. Seen in two copies, one of them fresh
- Cause: Sources/KeelCore/KeelStore.swift:3382-3387 openT16ReviewForOrderModification only opens the sheet "review" with the order id; Sources/KeelCore/Trading/KeelStoreTrading.swift:279-284 openedReview() looks that id up among positions only and returns nil. By reading, the same function serves Modify in Portfolio (PortfolioViewModel.swift:1588) and in the preview panel (PeekPanelViewModel.swift:2016)
- Sure: seen and cause read

### T2 · blocker · Exercise… in the right-click menu of a long option in Portfolio opens an empty card that says only "exercise"
- Steps: `menu View > Trade; tap Options; wait 1; click 640 158; wait 1; right 609 450; key down; key return; wait 1; click 1168 798; wait 1; click 1170 762; wait until the order has filled (Portfolio shows the option as Long 1); key cmd+1; wait 1; tap Dismiss; right 320 342; key down five times; key return; shot`
- Expected: The Exercise Option review, the same one that a right click on the held contract in the option chain opens (prototype options.js:207, A.do.review({kind:'exercise'}))
- Got: A 480 x 360 placeholder with the word "exercise" and a Dismiss button. An option can only be exercised from the chain
- Cause: Sources/KeelApp/Portfolio/PortfolioPageViewController.swift:685 calls store.openSheet("exercise"), an id that no view serves, so MainWindowController.swift:622-645 shows its placeholder; the working way is store.openExerciseReview, used by the chain
- Sure: seen and cause read

### T3 · blocker · The view of the chart jumps back within a second after every zoom or pan while prices move
- Steps: `menu View > Trade; click 340 140; scroll 1300 300 0 5; scroll 1300 300 0 5; scroll 1300 300 0 5; shot; wait 3; shot`
- Expected: The chart stays where the user put it (FEATURE-SPEC 3, chart: scroll, zoom and pan)
- Got: At the next price tick the default range is back. The same with the scroll wheel, pinch, the + and - keys and dragging the chart. Zoom In and Zoom Out from the right-click menu do stay
- Cause: Sources/KeelApp/Trade/TradePageViewController.swift:707-709 and 1238 always hand the model's range to the canvas; Sources/KeelUI/Chart/ChartInteraction.swift:149-150 (syncWithModel) overwrites liveVisibleRange with it; onViewportChange is not connected on the Trade page, so the store never learns of the new view
- Sure: seen and cause read

### T4 · blocker · In the right-click menu of a Portfolio row the mouse does nothing: no row lights up and a click only closes the menu
- Steps: `right 320 312; wait 0.6; click 360 390; wait 1; find Sheet`
- Expected: Reduce Position… opens the order window (FEATURE-SPEC 2; any Mac menu)
- Got: The menu closes and nothing opens. Tried with Reduce Position… (fresh copy), Close Position… and Exercise…, also with prices held. The arrow keys and Return work (Close… opened Sell NVDA). Found while looking for Exercise; it belongs to the Portfolio area
- Cause: Not traced to the end. Likely: MainWindowController.swift:722-797 makes a new menu view at every change of the store with its own handler, and handleContextMenuItemSelected (987 on) appears to know only the watchlist actions; PortfolioPageViewController.swift:901-920 puts the Portfolio's handler on the menu only in its own sync, so the pointer moving over the table can leave the wrong handler in place
- Sure: seen

### T5 · fault · The menus More, Indicators, Measure and Patterns and the chart's right-click menu open far from the button or the pointer
- Steps: `menu View > Trade; click 575 140; wait 0.5; shot; key esc; right 900 300; wait 0.5; shot`
- Expected: Under the button, and at the pointer (FEATURE-SPEC 3: the menu opens at the pointer)
- Got: The toolbar menus open hundreds of points below their button (bottom edge near y 755, button at y 140). A right click at 900,300 opens the menu at 900,602: the height is mirrored
- Cause: Sources/KeelApp/Trade/ChartToolbarView.swift:971-1000 (enclosingWorkspaceRootView) and TradePageViewController.swift:441-446 climb to the topmost superview, the window's frame view, which is not flipped; PageOverlaySupport.rootView(of:) uses window.contentView and is right. ListPaneView.swift:439-452 has the same pattern (the known sidebar fault)
- Sure: seen and cause read

### T6 · fault · Several intervals show the candles of another interval under their own name
- Steps: `menu View > Trade; tap More; choose 2m; hover two neighbouring bars and read the times; the same for 10s, 45s, 3m, 10m, 2h, 3h, Qtr, Yr`
- Expected: Each interval shows bars of its own length (FEATURE-SPEC 3, Intervals)
- Got: 10s, 45s, 2m and 3m draw 1-minute bars; 10m draws 5-minute bars; 2h draws 1-hour bars; 3h draws 4-hour bars; Quarter and Year draw monthly bars. 5Y equals 1W and Max equals Month in the picture; those two may only be the simulated data
- Cause: Sources/KeelCore/ViewModels/TradeChartViewModel.swift:108-139: barInterval was copied from the DATA map of the prototype, which is meant for the mock-up only; nothing builds the longer bars from shorter ones, and BarInterval (Sources/KeelDomain/Quotes.swift:241) has no such cases
- Sure: seen and cause read

### T7 · fault · During a replay the page shows what only happened later
- Steps: `menu View > Trade; click 300 568; drag the playhead to about 8:03 AM; shot; tap Activity; shot; tap News; shot`
- Expected: Everything on the page shows the state of that moment (FEATURE-SPEC 3, day replay, and 8). The prototype does not filter the notices and the day bar either; the document wins
- Got: At Dec 3, 8:03 AM the head shows Range 176.31 - 182.88 although the chart so far reaches only 178.25 - 179.85. At Dec 4, 9:41 AM it shows the range and the volume of the whole day, and the 1D bar closes at 184.35. Activity lists notices of Dec 4 and a fill of 4:50 PM, News lists headlines of Dec 4
- Cause: Not fully traced: the quote used in replay carries the whole day's high, low and volume (TradeChartViewModel.swift near 2125); prototype detail.js:95 shows the same lack of a time filter
- Sure: seen

### T8 · fault · In a window narrower than about 1245 points the strategy builder is missing, while a click on Bid or Ask still adds legs
- Steps: `menu View > Trade; tap Options; wait 1; size 1240 700; click 609 450; shot; size 960 600; shot`
- Expected: The strategy builder stands beside the chain, with the payoff and Review (FEATURE-SPEC 6)
- Got: The +1 mark appears in the cell, but there are no legs, no payoff, no Clear and no Review, and nothing says that the window is too narrow
- Cause: Sources/KeelApp/Options/OptionChainViewController.swift:733-740 and 826 hide the builder when the content is narrower than the threshold (980), as Q-Peek.src.html:830 does; there is no other place for it
- Sure: seen and cause read

### T9 · fault · The left and right arrows do not change the expiry after the chain is opened with the Options button; after a click on a cell they work once
- Steps: `menu View > Trade; tap Options; wait 1; focus; key right; shot; click 609 450; key right; focus; key right; shot`
- Expected: The arrows change the expiry date (FEATURE-SPEC 6)
- Got: The first arrow does nothing: the keyboard is still with the Options button of the hidden chart page. After a click on a cell one arrow moves to Dec 18, then the focus ring sits on Buy Shares and further arrows do nothing
- Cause: On opening, the focus stays on the PageLinkView of the covered page: the chain does not take it. Why it moves to Buy Shares after the first change: not found
- Sure: seen

### T10 · fault · Return does not confirm the review of a combination
- Steps: `menu View > Trade; tap Options; wait 1; click 1273 158; wait 1; tap Review…; wait 1.5; key return; wait 1; find Sheet`
- Expected: Return confirms, Esc cancels (FEATURE-SPEC 8; OrderReviewViewModel.handleKey says the same)
- Got: The sheet stays open and no order is sent. Clicking Confirm works. Seen in two copies
- Cause: The focus stays on the covered Review… button (focus says KeelButton), whose keyDown takes Return for itself (Sources/KeelUI/Controls/KeelButtons.swift:191-198); I found no line in OrderWindowSheetController.swift that gives the keyboard to the review sheet
- Sure: seen and cause read

### T11 · fault · An arrow key in the gallery of Trade moves two tiles, so some symbols cannot be reached with the keyboard
- Steps: `menu View > Trade; click 809 26; click 340 250; key right; shot; key right; shot`
- Expected: One tile per key press
- Got: NVDA to MSFT to META; AAPL and AMZN are skipped. Down moves two rows (META's neighbourhood to QQQ)
- Cause: The key is handled twice: KeyRoutingWindow.sendEvent (Sources/KeelApp/MainWindowController.swift:1101-1118) routes it to the store, where PeekPanelViewModel.swift:1912-1930 walks the gallery, returns false, and TradeGalleryView.swift:348-355 then walks once more
- Sure: seen and cause read

### T12 · fault · After choosing a day in the calendar the arrow keys do nothing, and Option-arrow jumps two trading days
- Steps: `menu View > Trade; click 361 568; click 336 202; click 674 441; key left; shot; key alt+left; shot`
- Expected: Left and Right step 5 minutes; Option-Left goes one trading day back (FEATURE-SPEC 3, day replay)
- Got: Left does nothing; Option-Left goes from Nov 27 to Nov 24. In every other state it goes one day
- Cause: The calendar popover does not hand the keyboard back, so the window itself is first responder; MainWindowController.swift:1113-1117 routes the key and returns false, and NSWindow then also performs the menu item with the same shortcut
- Sure: seen and cause read

### T13 · fault · While an alert line or an order line is dragged, its tag keeps the old price, so the new price is not visible before the drop
- Steps: `menu View > Trade; click 440 140; wait 1; drag 1330 410 1330 370 hold; shot; drop 1330 370`
- Expected: The tag shows the price under the pointer (prototype app/parts/chart.js: 'Alert '+px and '→ px · Modify…')
- Got: The line moves but the tag still reads "Alert 190.00" or "Sell stop 172.00", and the price tag of the pointer stands still
- Cause: Sources/KeelUI/Chart/ChartOverlays.swift:226-233 changes only the price of the dragged line; 336-340 draw the unchanged line.label
- Sure: seen and cause read

### T14 · fault · The chart says "Esc leaves the tool", but Esc never leaves a Measure or Patterns tool
- Steps: `menu View > Trade; click 660 140; choose the first tool; key esc; key esc; shot`
- Expected: Esc leaves the tool, as the line on the chart says (prototype chart.js toolText)
- Got: The tool stays active after any number of Esc; only Clear ends it
- Cause: Sources/KeelUI/Chart/ChartInteraction.swift handleEscape (about 503-560) calls onToolUpdate(nil) as long as a tool is active, and TradePageViewController.swift near 331 answers with clearTradeChartToolDrawing(leaveTool: false)
- Sure: seen and cause read

### T15 · fault · The number beside Alert… opens the notifications instead of the alerts of the symbol
- Steps: `menu View > Trade; click 1402 102; shot`
- Expected: The bell popover on the tab Alerts for this symbol (prototype app/parts/chart.js:335 sets tab 'alerts' and alSym)
- Got: The popover opens on the tab Notifications
- Cause: Sources/KeelApp/Trade/ChartToolbarView.swift:404-407 passes the symbol as argument, but the popover does not use it
- Sure: seen and cause read

### T16 · fault · On a half day the head names a close at 4:00 PM although the day closed at 1:00 PM
- Steps: `menu View > Trade; click 361 568; click 336 202; click 674 441; shot`
- Expected: The close time of that day (HOURS-SPEC; trading hours come from the data and are never assumed)
- Got: "Close 4:00 PM 176.03" on Nov 27
- Cause: Sources/KeelCore/Resources/en.lproj/Localizable.strings:2743 has 4:00 PM as fixed text; used in TradeChartViewModel.swift:2069-2084
- Sure: seen and cause read

### T17 · fault · Selling one call while holding 600 shares is called a naked call with unlimited loss, while Buying power used says $0
- Steps: `menu View > Trade; tap Options; wait 1; click 543 450; wait 1; shot`
- Expected: The two statements agree: either covered by the shares held, or naked with a margin requirement (FEATURE-SPEC 6: a note points out a naked short call)
- Got: "Naked short call: the loss has no limit" and Largest loss Unlimited beside Buying power used $0
- Cause: The warning comes from Sources/KeelDomain/Options/StrategyPayoff.swift:505; how the buying power is worked out was not read, presumably it counts the shares held
- Sure: unsure

### T18 · fault · At the smallest window the footer of the order window is printed over the order book
- Steps: `menu View > Trade; size 960 600; key b; wait 1; shot`
- Expected: Readable at 960 x 600, the smallest size of the window
- Got: If it fills, Amount, Position after, Clear and Close overlap the rows and notes of the book. I reached the window with Option-Command-I in the chain (Show Inspector opens Buy NVDA); the step with the key B is the same window but was not repeated at this size
- Cause: The left column of Sources/KeelApp/Trading/OrderWindowSheetController.swift keeps its height while the sheet shrinks; the line was not found
- Sure: seen

### T19 · fault · The 1-second and 5-second charts are a flat line without times
- Steps: `menu View > Trade; tap More; click 483 428; wait 1; hover 480 300; shot`
- Expected: Readable candles and a time axis (FEATURE-SPEC 3, chart)
- Got: The price scale is stretched to the alert at 190.00, so the candles are a line; no time stands under the chart; the time tag reads "Dec 4 · 1:48 PM" without seconds
- Cause: not found
- Sure: seen

### T20 · fault · VoiceOver finds nothing of the option chain and the strategy builder: no rows, expiry chips, templates or legs
- Steps: `menu View > Trade; tap Options; wait 1; click 1273 158; wait 1; ax`
- Expected: Every control has a name and can be pressed (what any Mac app does)
- Got: The chain is an empty Table, the builder an empty ScrollArea; the six templates, the expiry chips, Buy 100 sh, Sell 100 sh and the leg buttons are missing. Unnamed elsewhere on the page: Back in a news article, Show QQQ on an index, Back to Today in the timeline, Cancel and Confirm in the review sheet
- Cause: not found (custom-drawn views without accessibility children)
- Sure: seen

### T21 · polish · Left and Right on the chart move the values line, but the vertical line and the time tag stay at the old bar
- Steps: `menu View > Trade; click 900 300; key left; key left; shot`
- Expected: The values line, the vertical line and the time tag show the same bar
- Got: The values line reads 4:30 while the line and the tag stand at 4:40
- Cause: not found
- Sure: seen

### T22 · polish · Where a pane scrolls, the scroller covers its right edge: cut buttons in the strategy builder, "-0.0" in the Delta column, overlapping text in Activity
- Steps: `menu View > Trade; tap Options; wait 1; click 1359 158; click 1139 229; click 1139 257; shot; size 960 600; shot; menu View > Trade; size 1440 900; tap Activity; click 500 834; shot`
- Expected: Content keeps clear of the scroller
- Got: The builder loses the end of "2 legs", its cards and the Review… button; at 960 x 600 the deltas of the puts read "-0.0", "-0.1"; in Activity "Replay This Moment" is drawn over "Recorded by Keel"
- Cause: Not found; the widths seem to be worked out without the scroller. If the test copy shows permanent scrollers and the owner's Mac does not, he may not meet it
- Sure: seen

### T23 · polish · The payoff picture of a straddle gives a smallest result of -$957, while Largest loss below it says -$986
- Steps: `menu View > Trade; tap Options; wait 1; click 1359 158; wait 1; shot`
- Expected: The same number in both places (985.9 paid is the largest loss at the strike)
- Got: -$957 in the picture with a flattened tip, -$986 in the cells; the same for the profit of a short straddle
- Cause: Sources/KeelDomain/Options/StrategyPayoff.swift:551-585 samples 80 even points and does not add the strikes, as the calculation of the cells does at 380-388
- Sure: seen and cause read

### T24 · polish · The same Undo note stands at the top of the window and on the chart at once, and it stays on the chart of another symbol
- Steps: `menu View > Trade; right 900 300; choose Alert at; wait 1; shot; click 60 289; shot`
- Expected: One note in one place
- Got: "Alert set on NVDA at 172.95. Undo" twice, also over the chart of AAPL
- Cause: not found
- Sure: seen

### T25 · polish · After a strategy template the Edit menu says "Undo Undo Straddle"
- Steps: `menu View > Trade; tap Options; wait 1; click 1359 158; wait 1; menus`
- Expected: "Undo Straddle"
- Got: "Undo Undo Straddle"
- Cause: not found (the action name already contains the word Undo)
- Sure: seen

## O — The command palette and the order window

### O1 · blocker · Nothing can be typed into any field of the order window: a click in Quantity or Limit price loses the keyboard again at once.
- Steps: `click 320 306; key b; wait 0.6; click 850 271; type 250; find TextField; focus`
- Expected: A click puts the cursor in the field, typed digits replace the value, Up and Down step it (design/r13/TICKET.md and design/r13/ORDER-WINDOW-TYPES.md 2.1: "A stock order must work from start to sent by keyboard").
- Got: Quantity stays 100 and the typed digits are lost; the keyboard is back at WorkspaceRootContainerView. Sometimes the field stays empty and says "Enter a quantity". Only the steppers, the quick buttons and orders written in the palette can set values.
- Cause: Sources/KeelApp/Trading/OrderFormView.swift:262-281: configure() calls rebuildColumns, which removes and rebuilds every subview at each store update (every price tick) and also on focus itself (onFocusField commits a ticket mutation), against its own comment about not rebuilding while a text editor is active. It is called from reloadFromStore in OrderWindowSheetController.swift. In addition OrderFieldEmbeddedInput.keyDown (about :1483) never gets Up/Down while the field editor has focus, and its doCommandBy (about :1604) handles only insertNewline.
- Sure: seen and cause read

### O2 · blocker · Changing a working order is impossible: Modify leads to an empty order window, or to the review of a different order that was sent before.
- Steps: `click 420 241; click 500 335; click 1278 335; click 1265 425; clear; type 135; key return; wait 1.5; shot`
- Expected: The review of the change of this order (Buy 200 AMD, limit 134.00 to 135.00) with Confirm (design/docs/FEATURE-SPEC.md 8, Modify; design/mockup-src/app/parts/review.js, the modify review).
- Got: On a fresh copy an order window without title, without values and with blank buttons, chart from 0 to 1. If an order was sent earlier in the session, the window shows "Review Order" of that already sent order (Buy 10 NVDA snap to market) hanging at "Asking IBKR…". The same from the Trade chart: drag the line "Buy limit 596" of META and click "→ 592.87 · Modify…".
- Cause: Sources/KeelCore/KeelStore.swift:3382 openT16ReviewForOrderModification opens the sheet "review" with the order id as argument, but openedReview() in Sources/KeelCore/Trading/KeelStoreTrading.swift:272-293 knows only drafts and positions. openOrderChange(id:) (KeelStoreTrading.swift:163) would fit and is called only in TradingSnapshots. The other callers of the wrong path are PeekPanelViewModel.swift:2016, TradePageViewController.swift:300, TradeChartViewModel.swift:1076 and PortfolioViewModel.swift:1498 and 1584.
- Sure: seen and cause read

### O3 · blocker · The keyboard never reaches the order window; after b, s or Return in the palette it stays in the page behind.
- Steps: `click 320 306; key b; wait 0.6; focus; key tab; focus; key tab; focus`
- Expected: The keyboard goes to the first field, Tab goes from field to field (design/r13/TICKET.md: "A stock order must work from start to sent by keyboard").
- Got: The keyboard stays at the portfolio table; Tab walks between the window and its root view and never enters a field or a button of the order window.
- Cause: No code that hands the first responder to the form when the window opens was found in OrderWindowSheetController.swift; the constant rebuild (OrderFormView.swift:262-281) would throw it out again.
- Sure: seen

### O4 · blocker · With NVDA selected, Trade > Close Position… and Trade > Attach Stop and Target… open an order for META, the last symbol of the Trade page.
- Steps: `click 60 100; wait 0.5; click 60 384; wait 0.5; click 60 68; wait 0.5; click 320 306; menu Trade > Close Position…; wait 1; shot`
- Expected: The menu acts on the selected position, as the entry beside it already does (the same menu says "Buy NVDA…").
- Got: The review closes META while the NVDA row is selected. Attach Stop and Target… likewise builds a META order.
- Cause: Sources/KeelCore/KeelStore.swift:1250 and 1259 use navigation.activeSymbol, while the buy and sell commands use effectiveTradeSymbol. The prototype (design/mockup-src/app/parts/chrome.js:36-37) reads nav.sym too, but there the menu title and its target are the same symbol. The click positions in the steps are approximate; any symbol opened on Trade and another one selected in Portfolio shows it.
- Sure: seen and cause read

### O5 · fault · Return does not confirm in the review; only the mouse can send an order.
- Steps: `key cmd+k; click 1000 76; type buy 10 aapl; key return; wait 0.8; click 1168 762; wait 1.5; key return; wait 1; shot`
- Expected: "Return confirms, Esc cancels" after the 0.6 s (design/docs/FEATURE-SPEC.md 8, line 143).
- Got: Nothing happens, also after several tries well over a second later. Esc and a click on Confirm work.
- Cause: Sources/KeelApp MainWindowController.handleAppKitKeyEvent (:247) and CommandRouter have no case for Return while the review is open, and the Confirm button has no key equivalent.
- Sure: seen and cause read

### O6 · fault · After a click in the toolbar's search field the palette opens, but the arrow keys and Return do nothing in it.
- Steps: `click 1290 26; wait 0.5; type buy 10 aapl; wait 0.5; key return; wait 0.8; find Sheet; key down; shot`
- Expected: Return opens the ticket and the arrows move the highlight, as the foot of the palette says ("to move", "to open"; FEATURE-SPEC 1).
- Got: The text appears in the palette and the order is read correctly, but Return opens nothing and the arrows move nothing until one clicks into the palette's own field.
- Cause: Sources/KeelApp ToolbarController.swift:309-332: the keyboard stays in the toolbar field; onSubmit only opens the palette when it is closed, and arrows and Return are not passed on.
- Sure: seen and cause read

### O7 · fault · After Esc the toolbar's search field keeps the old text, and clicking it no longer opens the palette.
- Steps: `click 1290 26; type buy 10 aapl; key esc; wait 0.4; click 1290 26; wait 0.5; find Popover; shot`
- Expected: Every click in the field opens the palette, and an abandoned order text does not stay in the toolbar.
- Got: No palette opens on repeated clicks, and "buy 10 aapl" stays in the toolbar field.
- Cause: ToolbarController.swift:309-332: the palette opens only when the field begins to edit; the field stays first responder after Esc and its text is not cleared.
- Sure: seen and cause read

### O8 · fault · Esc in the open Order type menu or in the Good till popover closes the whole order window.
- Steps: `click 320 306; key b; wait 0.6; click 830 328; wait 0.4; key esc; wait 0.4; find Sheet`
- Expected: Esc closes only the menu and changes nothing (design/r13/ORDER-WINDOW-TYPES.md 1.2.2).
- Got: The order window is gone together with the menu. The same with GTD's date popover.
- Cause: The open state of the menu and the popover lives in OrderWindowSheetController.swift; store.handleEscape and CommandRouter.evaluateEscape do not know it and close the sheet.
- Sure: seen and cause read

### O9 · fault · A price of half a cent is accepted, reviewed and sent, although the window itself says that the price step is 0.01.
- Steps: `key cmd+k; click 1000 76; type buy 100 nvda @ 184.005; key return; wait 0.8; click 1168 762; wait 1.4; click 1168 762; wait 1; click 420 270; shot`
- Expected: A price off the step is refused or rounded with a note. IBKR's step for the contract is known (docs/dev/GATEWAY-FACTS.md:34, 0.01 from 0) and is shown under the field (ticket.js:212 "Price step 0.01 (from IBKR)").
- Got: "Limit 184.0050" in the palette, the window, the sentence and the review; Confirm sends it; Orders then lists "Buy limit 184.01". Three places, two prices.
- Cause: No check of a price against the increment exists: OrderTicketViewModel.swift:803-812 number() and read(_:in:) and the checks in Sources/KeelDomain/Orders (TicketCalculator.swift, OrderValidation.swift, OrderCommandParser.swift) never compare a price with contract.minTick or the market rule.
- Sure: seen and cause read

### O10 · fault · The review does not say that an order waits until a time or shows only a part of its size.
- Steps: `key cmd+k; click 1000 76; type buy 100 amd @ 140; key return; wait 0.8; click 1000 460; wait 0.4; press + beside Good after and + beside Show only; click 1168 762; wait 1.2; shot`
- Expected: The review repeats in plain words everything that is sent (FEATURE-SPEC 8, "a plain-language summary"), as it does for IB Adaptive and for a condition.
- Got: With Good after 10:00 AM and Show only 20 set, the sentence and the review read only "Buy 100 AMD, limit 140.00, day order, regular hours (until 4:00 PM ET)". 10:00 AM had already passed (the clock stood at 1:50 to 2:05 PM ET) and no note says so.
- Cause: Sources/KeelDomain/Orders/OrderSentences.swift: goodAfterTime and displaySize are only carried along (:609-610), no words are made of them. The prototype's sentence leaves them out as well.
- Sure: seen and cause read

### O11 · fault · At the smallest window size the order book is drawn over the figures and the Clear and Close buttons of the order window.
- Steps: `size 960 600; wait 0.5; click 60 105; wait 0.6; key b; wait 0.8; shot`
- Expected: The left column ends above the footer, as in the large window (design/r13/TICKET.md layout); 960 x 600 is the smallest size the app allows.
- Got: "Spread 0.01", the venue lines and "Depth lines" lie on top of "If it fills", "Amount", "Position after" and behind Clear and Close; none of it can be read. The same in the review.
- Cause: Sources/KeelApp/Trading/OrderLeftChartAndBookView.swift:19 and 537-562: the chart always takes 292 pt, and the book draws its full height although its frame is lower; nothing clips it.
- Sure: seen and cause read

### O12 · fault · Trade > Attach Stop and Target… proposes a stop 1 % away that ends the same day, instead of 3 % away and good till cancelled.
- Steps: `click 60 100; wait 0.6; menu Trade > Attach Stop and Target…; wait 0.8; shot`
- Expected: A stop 3 % from the price with GTC (design/mockup-src/app/parts/chrome.js:36).
- Got: A stop 1 % away with DAY: the protection ends at 4:00 PM. The Stop and target switch is off.
- Cause: Sources/KeelCore/KeelStore.swift:1249-1257 opens a plain stop ticket with the usual defaults.
- Sure: seen and cause read

### O13 · fault · After an iron condor fills, the account's margin rises by about 7,370 although the review announced 388.
- Steps: `click 60 100; key cmd+o; wait 1.2; click 1274 152 (Iron Condor); wait 0.8; click Review…; wait 1.3; click 1168 762; wait 2; click 60 68; wait 0.8; shot`
- Expected: Initial margin 155,213.17 + 388.00 = 155,601.17 as the review said, buying power lower by about 1,570.
- Got: Initial margin 162,581.17, maintenance margin 134,224.53, buying power 374,503.72 to 345,021.32 (−29,482). Cash, positions, average prices and the 0.65 commissions per leg are right.
- Cause: Sources/KeelSimulate/SimulatedBroker.swift:2395-2405 books each option leg alone as a naked short (20 % of the stock price) and ignores the long legs; the preview (:2930-2956) calculates the whole spread. Seen once with sounds off, cause read; a fault of the simulated market only.
- Sure: seen and cause read

### O14 · fault · Notes in the order window cannot be dismissed, their Undo leaves them standing, and they show up in windows of other symbols.
- Steps: `key cmd+k; click 1000 76; type sell aapl 50 @ 240; key return; wait 0.6; click 254 762; wait 0.6; tap Undo; wait 0.8; tap Dismiss; wait 0.5; shot`
- Expected: Undo brings the draft back and the note goes; × removes it; the note belongs to its own ticket.
- Got: "Cleared the AAPL ticket. Undo ×" stays after Undo and after ×. It stood later in the windows of an NVDA option and of NVDA, "Discarded the AMD draft" in the AAPL window; Undo there does nothing one can see.
- Cause: Sources/KeelApp/Trading/OrderWindowSheetController.swift:574-587 calls undoStack.undoNote and dismissNote without store.refreshTradingNotes() afterwards; the form keeps reading the old notes, and nothing filters them by contract.
- Sure: seen and cause read

### O15 · fault · While a fill sound plays, or while macOS asks for permission to notify, prices, positions and order states stand still.
- Steps: `key cmd+k; click 1000 76; type buy 10 nvda mkt; key return; wait 0.8; click 1168 762; wait 1.2; tick the warning; click Confirm; wait 5; shot`
- Expected: Sounds and notifications run beside the market data and never hold up the events of the broker.
- Got: In the test tool the whole market stopped for good after the first fill (position still 600 NVDA while Filled went from 3 to 4), because its stand-in sound never reports its end. In the real app the stop lasts as long as the sound, and until the permission question is answered. With the sounds off everything runs.
- Cause: Sources/KeelCore/KeelStore.swift:712-718 leads to deliverCategoryNotification :2996 (await effects.sound.play) and :3000 (notifier post) inside the event loop; LiveSystemEffects.swift about :285 waits for the end of the sound, and post() for requestAuthorization. The lasting stop belongs to the tool, the waiting to the app.
- Sure: seen and cause read

### O16 · fault · The price in the head of the review stands still while the chart beside it goes on.
- Steps: `key cmd+k; click 1000 76; type buy 10 nvda; key return; wait 0.8; click 1168 762; wait 8; zoom`
- Expected: Last, bid and ask in the head follow the market until Confirm.
- Got: The head stays at the price of the moment Review was pressed (184.23) while the chart head shows 184.41.
- Cause: not found exactly; the head reads the figures stored with the review instead of the live ticket
- Sure: seen

### O17 · fault · In the Order type menu a typed space chooses the highlighted entry, so "stop l" gives Stop and never Stop Limit.
- Steps: `click 320 306; key b; wait 0.6; click 830 328; wait 0.4; type stop l; wait 0.5; shot`
- Expected: Typing selects by name, spaces included (design/r13/ORDER-WINDOW-TYPES.md 1.2.2).
- Got: The space picks Stop and closes the menu.
- Cause: Sources/KeelApp/Trading/OrderTypeMenuView.swift:242 handleKeyDown / handleTypeSelect treats a space as Return even while a name is being typed.
- Sure: seen and cause read

### O18 · fault · After an order type is chosen with the keyboard, the next Return or Space changes the interval of the chart.
- Steps: `click 320 306; key b; wait 0.6; click 830 328; wait 0.4; key down; key return; wait 0.4; key return; wait 0.4; shot`
- Expected: The keyboard goes back to the Order type button or on to the first field of the type.
- Got: It lands on the "5m" button of the chart; each further Return switches 5m, 15m, 1h, 1D.
- Cause: OrderWindowSheetController.swift about :132 closeOrderTypeMenu only hides the menu, which was first responder; AppKit then picks the next key view.
- Sure: seen and cause read

### O19 · fault · The Modify popover shows a focus ring in Limit price, but typed digits go to the table behind it.
- Steps: `click 420 241; click 500 335; click 1278 335; wait 0.5; focus; type 135; shot`
- Expected: The field with the ring takes the typing, Tab goes on to Quantity.
- Got: The digits go to the orders table (the selection there can change) and Return does nothing. Only after a click in the field does typing work; Tab then leaves the popover.
- Cause: not found; the popover opens without making its field first responder
- Sure: seen

### O20 · polish · In an option order the footer and the review name different commissions for the same order.
- Steps: `click 60 100; key cmd+o; wait 1.2; right 610 535; wait 0.5; choose Buy NVDA Dec 11 190 Call…; wait 1; click 1168 762; wait 1.2; shot`
- Expected: One estimate.
- Got: In one picture: "Est. $1.00 – $1.10" in the footer, "Est. $0.65 – $1.10" in the preview table.
- Cause: Sources/KeelDomain/Orders/TicketCalculator.swift:420 and :922 use a minimum of 1.00 per order, Sources/KeelSimulate/SimulatedBroker.swift:2949 and :2960 do not. With real IBKR figures only the footer is an estimate of Keel.
- Sure: seen and cause read

### O21 · polish · A fresh option Stop order turns red by itself within a second or two, because its proposed price is overtaken by the market.
- Steps: `click 60 100; key cmd+o; wait 1.2; right 610 535; wait 0.5; choose Buy NVDA Dec 11 190 Call…; wait 1; click 830 300; choose Stop; wait 3; shot`
- Expected: The proposed stop stays valid until the user changes it (design/r13/ORDER-WINDOW-TYPES.md D11: at least three price steps from the last price, "one step is gone at the next tick").
- Got: The proposal 2.77, three cents over the last price, soon reads "A buy stop must sit above the market (2.77), or IBKR rejects it" and Review goes off. The same with Stop Limit.
- Cause: not found; the rule of D11 is followed, but the proposal does not move with the quote as the trailing "Starts at" does
- Sure: unsure

### O22 · polish · Cancel All… asks twice and names two different numbers of orders.
- Steps: `send an order with stop and target; click 60 68; click 420 270; tap Cancel All…; wait 0.4; click 768 270; wait 0.6; shot`
- Expected: The same number in both questions and in the list.
- Got: "Cancel 12 Orders?", then "Cancel all 14 working orders?"; the list and the tab say 14. All 14 are cancelled.
- Cause: Sources/KeelCore/ViewModels/PortfolioViewModel.swift:3329 counts only orders that can be cancelled one by one (without the two attached orders), askCancelAllOrders counts all working ones.
- Sure: seen and cause read

### O23 · polish · "close amzn" with nothing held shows a card that says Buy AMZN.
- Steps: `key cmd+k; click 1000 76; type close amzn; wait 0.5; shot`
- Expected: The title "Close AMZN" with the reason (design/mockup-src/kit/keel-data.js, fail with `Close ${sym}`).
- Got: A green Buy badge and "Buy AMZN" above the reason that nothing is held.
- Cause: Sources/KeelDomain/Orders/OrderCommandParser.swift, the failure of the close command falls back to the side Buy (line not looked up)
- Sure: seen

### O24 · polish · "buy 100 nvda mit" without a price shows "market if touched 0.00" as its title.
- Steps: `key cmd+k; click 1000 76; type buy 100 nvda mit; wait 0.5; shot`
- Expected: The title without a price, with the request to give a trigger price.
- Got: "Buy 100 NVDA, market if touched 0.00".
- Cause: not found
- Sure: seen

### O25 · polish · With extended hours two lines in the footer of the order window are cut off.
- Steps: `click 320 306; key b; wait 0.6; click 990 309; wait 0.5; shot`
- Expected: The label and its note can be read.
- Got: "Margin outside regular ho…" and "IBKR sends it with the pre…".
- Cause: Sources/KeelApp/Trading: the footer gives six equal columns and one line per text (line not looked up)
- Sure: seen

### O26 · polish · VoiceOver finds no names on Clear, Close, Review, Cancel and Confirm, and does not see the order card of the palette.
- Steps: `click 320 306; key b; wait 0.6; ax`
- Expected: Every button carries its title.
- Got: Buttons with an empty name; the same for the pair Keep and "Cancel 12 Orders?". The chart in the window and the palette's popover have no name either.
- Cause: not found
- Sure: seen

## C — The Charts page and the preview panel

### C1 · blocker · Pressing S (Sell / Reduce) on a selected position opens the sell window for another stock: AAPL is selected, the window says "Sell SPY".
- Steps: `menu Simulate > Reduce Motion; click 305 334; wait 0.5; key s; wait 1; find Sell`
- Expected: "Sell AAPL". The panel of AAPL itself shows the key cap S on Reduce…; design/r13/PANEL.md R10 and R6: the keys act on the row that is shown, never on another stock.
- Got: Sheet "Sell SPY". With the preview open the panel also jumps from AAPL to SPY. B on AAPL opened the right window (no row begins with B); other letters that begin a symbol (A, M, N, Q, T) were not tried.
- Cause: Sources/KeelApp/MainWindowController.swift:162-170: onRouteKeyEvent starts the store's handling in a Task and returns false, so the key also goes to the table (sendEvent 1106-1117). PortfolioCanvasNSTableView (Sources/KeelApp/Portfolio/PortfolioTableView.swift:1595, keyDown 1404-1420 calls super) never sets allowsTypeSelect = false: NSTableView's type select picks the first row beginning with S, then the store opens the order for the new selection.
- Sure: seen and cause read

### C2 · blocker · "Modify…" of a working order and "Modify Stop…" of a position in the preview open the wrong order window: an empty one, or the last ticket as a NEW order.
- Steps: `menu Simulate > Reduce Motion; click 412 241; click 330 334; key space; wait 0.8; click 960 595 (empty window). Second way, in a session where Place Again… had been used: click 575 241; click 420 334; key space; click 960 595; key esc; click 325 320; click 305 385; click 1372 595; click 1265 533`
- Expected: The order window with the values of that order (PANEL.md 3.1/R10 and the prototype's PK.qpGo). The row's own Modify… on Orders does it right with a small popover.
- Got: First way: a window without title and fields and with a wordless blue button. Second way: NVDA's More > Modify Stop… (stop 172.00 x 600) shows "Sell 100 NVDA, limit 195.00" with Review…, which is a new order from the earlier Place Again…, not the stop. The panel also changes to the order while the Positions list has no selected row any more.
- Cause: Sources/KeelCore/Peek/PeekPanelViewModel.swift:2005-2016 calls KeelStore.openT16ReviewForOrderModification (Sources/KeelCore/KeelStore.swift:3382-3387), which sets the sheet "review" with the order's id but makes no draft; the window shows whatever draft there is, or none.
- Sure: seen and cause read

### C3 · blocker · On Positions and Filled one press of the Down or Up key moves two rows, so every second row cannot be reached by keyboard.
- Steps: `menu Simulate > Reduce Motion; click 305 306; key down. Also: click 305 334; key shift+down`
- Expected: One row per press (PANEL.md R4; the page's own hint "The arrow keys move to the next row").
- Got: NVDA to MSFT, AAPL is skipped, with and without the preview. Filled: AAPL to AMD, NVDA skipped. AAPL with Shift-Down selects MSFT and META instead of AAPL and MSFT.
- Cause: The same double delivery of keys: Sources/KeelApp/MainWindowController.swift:162-170 returns false, so NSTableView moves the selection (PortfolioTableView.swift:1404-1420 calls super.keyDown) and the store moves it once more (PeekPanelViewModel.swift walkPeekSelection 1786-1829, called for Portfolio also without the panel).
- Sure: seen and cause read

### C4 · blocker · While the question "Delete the set?" is open, the Delete key removes a stock from the list behind it, and Return leaves the page.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; wait 0.6; click 850 200; righttap Semis; wait 0.5; click 538 204; wait 0.6; key delete; find 8/16 (or: key return)`
- Expected: A question takes all keys; the page behind it does not react (KeelStore.handleKeyEvent step 3: an open confirmation swallows all shortcuts).
- Got: Delete: AAPL is removed from Mine (9/16 becomes 8/16) behind the dimmed page. Down moves the tile selection. Return changes the page behind to Trade while the question stays. Undo brings AAPL back.
- Cause: Sources/KeelApp/Charts/MultiChartGridView.swift:241-255: the grid stays first responder under the question and its keyDown handles arrows, Return and Delete without looking at the open question; MainWindowController.swift:162-170 lets the key through.
- Sure: seen and cause read

### C5 · fault · Return does not open the previewed row on Positions, Orders and Cancelled, although the hint on the page says "Return opens it".
- Steps: `menu Simulate > Reduce Motion; click 305 334; key space; wait 0.6; key return; wait 0.8; find Preview:`
- Expected: PANEL.md R4 and 3.1, prototype Q-Peek.src.html 703-712: Return does the same as Open and closes the preview.
- Got: Nothing: the preview stays and no page opens (seen for a stock position, the option position, a working order, a cancelled order). A second press works for a position, because the table has lost the keyboard by then. The Open button works.
- Cause: Seen: after Return the first responder is the window and no longer the table. Most likely NSTableView takes Return as "edit the row", a field editor is first responder for a moment, and MainWindowController.convertKeyEvent (about 293, read later in the Task) then says isEditingText = true, so handlePeekKeyEvent (PeekPanelViewModel.swift, first guard, about 1838) gives up.
- Sure: seen

### C6 · fault · On Charts, and on Trade with the sidebar list, the arrow keys move two symbols per press while the preview is open.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; click 850 250; key space; key down. Trade: key cmd+2; click 60 289; key space; wait 0.6; key down; find Preview:`
- Expected: One tile or row per press; on Trade the page keeps its symbol while the panel walks (PANEL.md R4).
- Got: Charts: AAPL to TSLA instead of META. Trade: AAPL to AMZN instead of MSFT, and the chart behind follows to the previewed stock; with mouse clicks the page rightly keeps its symbol.
- Cause: Both the store and the view with the keyboard handle the key (MainWindowController.swift:162-170). Charts: PeekPanelViewModel.currentLinearSequenceForPeek (about 2573) walks the sidebar list and MultiChartGridView.swift:245-248 walks the grid. Trade: list view keyDown in ListPaneView.swift:1415 together with walkPeekSelection.
- Sure: seen

### C7 · fault · An option of the chain cannot be previewed: Space shows the stock instead.
- Steps: `menu Simulate > Reduce Motion; key cmd+2; click 60 289; key cmd+o; wait 1; click 500 500; wait 0.5; key space; wait 0.7; find Preview:`
- Expected: PANEL.md 3.1, kind 7 (one contract with Payoff and Price).
- Got: "Preview: AAPL, stock" while the cursor stands on the ask of the 222.5 call.
- Cause: KeelStore.previewOptionContract (Sources/KeelCore/Peek/PeekPanelViewModel.swift:1661) is called only by the picture tests (Sources/KeelApp/Peek/PeekSnapshots.swift:95); the option chain never calls it.
- Sure: seen and cause read

### C8 · fault · Open Chain of an option position opens the chain at the wrong expiry and does not show the held contract.
- Steps: `menu Simulate > Reduce Motion; click 305 502; key space; wait 0.6; key o; wait 0.8; shot chain`
- Expected: Prototype Q-Peek.src.html 550-556 and PANEL.md 3.1 row 2: Dec 18 chosen, the 340 put's ask under the cursor.
- Got: TSLA's chain at Dec 11, no cursor.
- Cause: PeekPanelViewModel.swift, executePeekCommand case .openOptionChain writes peekState.focusedChainCursor; no file outside PeekPanelViewModel.swift mentions it, so the chain never reads it.
- Sure: seen and cause read

### C9 · fault · On Notifications with a category chosen, the preview shows a notification that is not in the list.
- Steps: `menu Simulate > Reduce Motion; key shift+cmd+n; wait 0.8; click 300 230; wait 0.5; key space; wait 0.7; shot n`
- Expected: The panel shows the selected row, here "Sold 50 AAPL @ 222.80" (PANEL.md R4, R6; prototype Q-Peek.src.html 626-627: the notification in the reading view).
- Got: The panel shows "Option risk, TSLA" while the list and the reading view show the AAPL fill. Down then walks through all notifications (alert, connection, order) while the list keeps its first row.
- Cause: Not traced to a line. The order walked is that of all notifications, so the panel's target and sequence in PeekPanelViewModel.swift (about 2220 and 2573-2650) seem to ignore the chosen category.
- Sure: seen

### C10 · fault · In the gallery of Filled, Space on a chosen day previews another day.
- Steps: `menu Simulate > Reduce Motion; click 470 241; tap 7 days; click 807 26; wait 0.6; click 600 282; wait 0.4; key space; wait 0.6; find Preview:`
- Expected: The preview of Thu, Dec 3, the tile with the blue outline (or its newest fill, as the hint on the page says).
- Got: "Preview: Fri, Dec 4, trading day"; the outline disappears from the tiles.
- Cause: Sources/KeelCore/ViewModels/PortfolioViewModel.swift, about 3920, names the day "d-\(group.id)", PeekPanelViewModel.swift:2443 names it "d\(dayOff)". The two do not seem to match, so snapSelectionToGalleryTileIfNeeded (2475-2485) falls back to the first matching tile. The value of group.id was not read.
- Sure: seen

### C11 · fault · Cancelling an order from its preview turns the panel into another stock, with that stock's Buy and Sell keys.
- Steps: `menu Simulate > Reduce Motion; click 412 241; click 330 334; key space; wait 0.6; click 1066 595; wait 0.6; click 800 510; wait 1; shot c`
- Expected: The panel goes to the cancelled order or closes; PANEL.md R6: never another stock.
- Got: After AMD's order is cancelled the panel shows "NVDA, Stock" (the symbol of the Trade page) with Buy… B and Sell… S.
- Cause: Sources/KeelCore/Peek/PeekPanelViewModel.swift:2482: when the selected order is gone, the target falls back to effectiveTradeSymbol.
- Sure: seen and cause read

### C12 · fault · On the Orders tab the arrow keys jump about, because the panel walks in another order than the rows are drawn.
- Steps: `menu Simulate > Reduce Motion; click 412 241; click 330 306; key space; key down; key down; key down; key down`
- Expected: The next row of the list, from top to bottom (PANEL.md R4).
- Got: NVDA stop, AAPL limit, AAPL fill, META cancelled, AMD fill.
- Cause: PeekPanelViewModel.swift about 2597-2617 returns working + fills + cancelled; the table draws the finished orders by time. The double step of the table comes on top.
- Sure: seen and cause read

### C13 · fault · A chart window of its own has no keyboard: arrow keys, Space and Delete do nothing.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; click 1420 102; wait 0.8; click 300 120; key right; key space`
- Expected: The tiles work as in the main window (FEATURE-SPEC.md section 5).
- Got: Nothing happens; only the mouse works there.
- Cause: Sources/KeelApp/Charts/ChartsPageViewController.swift about 506-533: makePopOutPane does not wire onWalk, onRemove and onStepInterval; ChartPopoutWindowController.swift uses a plain NSWindow, so keys never reach the store.
- Sure: seen and cause read

### C14 · fault · Window > Keep on Top and Back to Main Window stay dimmed while a chart window is in front.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; click 1420 102; wait 0.8; menu Window > Keep on Top`
- Expected: The commands act on the chart window in front (FEATURE-SPEC.md section 5: the child window has Keep on top and Back to main window).
- Got: Both are dimmed; only the buttons in the window work.
- Cause: Sources/KeelCore/KeelStore.swift:1710-1712: isPopOutWindow is true only for "grid.popout", which nothing opens; used by CommandRouter.swift:1085-1102. The command would also switch another flag (keepAuxiliaryOnTop, KeelStore.swift:1096-1098, 1288-1295).
- Sure: seen and cause read

### C15 · fault · After quitting and opening again the chart windows are gone and the Charts page has forgotten its set, interval, Sync and arrangement.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; tap Semis; tap 1D; click 1420 102; wait 0.8; size 500 400; then quit.sh charts and open.sh charts (without new); key cmd+3; windows`
- Expected: FEATURE-SPEC.md section 5: "several sets can be popped out at the same time, and each remembers its own place and size".
- Got: No chart window; when opened again it is 620 x 420, not 500 x 400; interval 5m and the first settings again.
- Cause: The state lives only in memory: Sources/KeelCore/ViewModels/ChartsGridViewModel.swift:912-1003 and popOutFrames in ChartsPageViewController.swift.
- Sure: seen and cause read

### C16 · fault · New List… opens a name field that does not have the keyboard, so typing the name goes nowhere.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; menu File > New List…; type Tech; key return`
- Expected: The field takes the typing at once, as when a set is renamed in its tab (ChartsSetTabsView.swift:178-180).
- Got: The list stays "New List"; the empty field stays open in the sidebar and swallows one Esc.
- Cause: Sources/KeelApp/Trade/ListPaneView.swift:567-604 (syncTitleFields) adds the field and never makes it first responder.
- Sure: seen and cause read

### C17 · fault · In the smallest window (960 x 600) the preview's buttons are cut off at the bottom and the page disappears under the panel.
- Steps: `menu Simulate > Reduce Motion; size 960 600; key cmd+3; wait 0.8; click 500 400; key space; wait 0.8; shot k; key cmd+1; wait 0.8; shot p`
- Expected: PANEL.md R1: "nothing is ever under the panel"; the commands can be used at every allowed size.
- Got: The lower half of Buy… Sell… Alert… Options and the sentence below them are outside the window. About 160 points are left for the page: on Portfolio the figures and tabs run under the panel, on Charts the tools slide under the sidebar and the set tabs are gone.
- Cause: Not traced. PeekContainerController.swift:142 allows a smaller height (window minus toolbar and gutters), but the content is still laid out for the full 582 points.
- Sure: seen

### C18 · fault · The preview panel is empty for VoiceOver.
- Steps: `menu Simulate > Reduce Motion; click 305 334; key space; wait 0.6; ax`
- Expected: Its tabs, ranges, Open, close and the commands can be reached.
- Got: A group "Preview: AAPL, position" with one image inside, no buttons.
- Cause: The panel's views draw their buttons themselves and give no accessibility elements (PeekHeaderAndTabsView, PeekCommandBarView); exact line not found.
- Sure: seen

### C19 · fault · The preview of today's trading day gives two different numbers for the same thing: Day P&L +5,608.60 and beside it Now +5,640.20.
- Steps: `menu Simulate > Reduce Motion; click 470 241; click 807 26; wait 0.6; click 340 282; key space; wait 0.6; shot d`
- Expected: While the day is running both are the same number, or Now is left out.
- Got: Day P&L moves with the page's figure, Now stays at +5,640.20.
- Cause: Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift about 1395-1402 and 1460: Day P&L comes from the account, Now from the last point of the drawn curve.
- Sure: seen and cause read

### C20 · polish · With the preview open, the hint beside the tabs of the Portfolio gallery is half covered; only its tail can be read.
- Steps: `menu Simulate > Reduce Motion; click 807 26; wait 0.6; click 370 420; key space; wait 0.8; shot g`
- Expected: The hint is hidden or shortened when there is no room.
- Got: "review…" (Positions) or "k a fill, then…" (Filled) sticks out behind the filter buttons.
- Cause: not found (Sources/KeelApp/Portfolio/PortfolioGalleryView.swift, layout of the header)
- Sure: seen

### C21 · polish · A rising VIX is green in the chart tiles and the sidebar, but red in the market strip and in the preview.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; key a; type VIX; key return; key esc; shot v`
- Expected: PANEL.md section 5: a rising VIX is red.
- Got: Green in the tile and the sidebar row, red in the strip.
- Cause: not found
- Sure: seen

### C22 · polish · The sidebar cuts the price of the NDX index at its normal width ("21,604…").
- Steps: `menu Simulate > Reduce Motion; key cmd+3; key a; type NDX; key return; key esc; shot n`
- Expected: A price can always be read whole.
- Got: "21,604…".
- Cause: not found (fixed column width of Last in Sources/KeelApp/Trade/ListPaneView.swift)
- Sure: seen

### C23 · polish · VoiceOver names on Charts are wrong: set tabs are "disabled" buttons, the arrangement button keeps the name My Order, two buttons of the chart window have no name.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; find Semis; click 1420 102; wait 0.8; ax`
- Expected: Each control has its shown name and state.
- Got: Button "Semis" (disabled); after choosing another arrangement the button is still called My Order; Keep on Top and Back to Main Window have an empty name.
- Cause: ChartPopoutWindowController.swift makes the buttons with an empty title; KeelPullDownButton does not set the label when its title changes; for the tabs not found (ChartsSetTabsView.swift).
- Sure: seen

### C24 · polish · Small wording faults in the preview of an order: "held at ib" in small letters, and "After a fill 0 @ 176.20" when everything is sold.
- Steps: `menu Simulate > Reduce Motion; click 412 241; click 330 306; key space; wait 0.6; shot o`
- Expected: "held at IB" as in the position's preview; "flat" as in the review window.
- Got: "6.6% below · held at ib"; "0 @ 176.20".
- Cause: not found (Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift)
- Sure: seen

### C25 · polish · The right-click menu of a chart tile has no Quick Look.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; righttap NVDA; wait 0.5; shot m`
- Expected: PANEL.md R5: Quick Look in the right-click menu of every row and tile. The prototype's own tile menu does not have it either.
- Got: The menu has no such item.
- Cause: Sources/KeelApp/Charts/ChartsPageViewController.swift about 300-330 (tileMenuRows)
- Sure: unsure

### C26 · polish · The menu of lists opens about 200 points below the list's name, over the rows.
- Steps: `menu Simulate > Reduce Motion; key cmd+3; click 38 205; wait 0.6; shot l`
- Expected: It opens directly below the name it belongs to.
- Got: The name is at y 205, the menu begins at y 408; seen twice. The way the copy draws menus could be the reason.
- Cause: not found
- Sure: unsure

## A — Alerts, notifications, Settings, the lock screen, both languages and appearances

### A1 · fault · "Fix and Send Again…" on the rejected AAPL order opens an order for 300 shares instead of the 50 that were rejected
- Steps: `key shift+cmd+n; click 620 214 (Order rejected · Sell 50 AAPL stop 220.00); click 890 314 (Fix and Send Again…)`
- Expected: The rejected order again, to be corrected: Sell 50 AAPL, stop, GTC (design/mockup-src/app/parts/notifications.js:35 passes side, type, quantity, price and time in force of the rejected order; the notification itself says 50 three times)
- Got: The order window opens with quantity 300 (the whole position): "Sell 300 AAPL, stop 216.83, good till cancelled", and it has only the generic "Large order" note. The review sheet still stands between this and sending.
- Cause: Sources/KeelCore/Workspace/NotificationsViewModel.swift:911 rejectedOrder(for:) does not find an order for this notification of the sample day, so perform() falls through to openDestination and KeelStore.swift:3859-3870 openReplacementStopTicket, which takes abs(held). Why no order matches (none in the sample data, or a text that differs) was not established. The prototype has the same fallback (core.js:634) without a quantity. An order rejected during the session was not tried and may take the right path.
- Sure: seen and cause read

### A2 · fault · On the Trade page, right-click menus and the menus of the chart toolbar open far from the pointer, mirrored in height
- Steps: `key cmd+2; right 60 290 (AAPL row of the sidebar); wait 0.4; shot a; key esc; right 800 400 (chart); wait 0.4; shot b; key esc; click 640 174 (Measure); wait 0.4; shot c`
- Expected: The menu opens at the pointer or under its button, as the menus of Portfolio and Notifications do
- Got: The sidebar menu opens at y 612 for a click at 290, the chart menu at y 502 for a click at 400, the Measure menu at about y 715 for a button at 174, over the order book: y becomes window height minus y. Seen in two copies, English and Chinese. Measure was looked at; More, Indicators and Patterns use the same function and were not opened.
- Cause: Sources/KeelApp/Trade/ListPaneView.swift:444-452 and :994, Sources/KeelApp/Trade/TradePageViewController.swift:442-447, Sources/KeelApp/Trade/ChartToolbarView.swift:975: they climb to the topmost superview, which in a real window is the frame view (not flipped), and convert to that instead of the flipped content view
- Sure: seen and cause read

### A3 · fault · While the sound of an alert plays, prices on every page, the badge and the notification list stand still
- Steps: `(new copy, sounds on) click 1137 26; click 937 75; click 1036 183 (pencil of NVDA 190.00); key 2; key tab; clear; type 184.40; key return; wait 20; shot a`
- Expected: Prices go on and the entry and the badge appear at once; the sound is only an extra (ALERTS2.md: the notification is the record)
- Got: After the sound begins nothing moves any more: SPX, the sidebar and the bell stay as they are, and there is no entry "NVDA rises above 184.40". The macOS notification is posted only after the sound. In the test tool the sound never reports its end, so it stays like this for ever; on a Mac it should last as long as the sound, or for ever if the end is never reported. The length on a real Mac was not measured. With sounds switched off everything works.
- Cause: Sources/KeelApp/Support/LiveSystemEffects.swift playSingleSystemSound waits for didFinishPlaying; Sources/KeelCore/KeelStore.swift:2941 awaits it before the macOS notification and refreshNotificationsAndUndoState; the same at 2996 (other notifications), 2367, 2402 and 4024 (lock and unlock)
- Sure: seen and cause read

### A4 · fault · "Hide balances while sharing the screen" hides nothing on the screen
- Steps: `key cmd+,; click 430 353 (Privacy and Security); scroll 820 600 0 -900; shot a (switch on, with its promise); then read the code`
- Expected: "Balances, P&L and quantities show as dots while the screen is shared or recorded." (the setting's own text; settings.js:140)
- Got: The setting is on by default and promises dots, but the code has no detection of a shared screen and no view that draws dots. It only changes the wording of notifications. A real shared screen could not be tried.
- Cause: hideBalancesWhileSharing is read only in Sources/KeelCore/KeelStore.swift:2912 (text of notifications) and SettingsViewModel.swift:752 and 870; a search of Sources for sharing detection finds nothing
- Sure: unsure

### A5 · fault · Settings > Text size: Small and Large change nothing
- Steps: `key cmd+,; click 1025 602 (Large); wait 0.5; shot a; key esc; shot b`
- Expected: The text of the app gets larger or smaller (Settings > General > Text size)
- Got: Only the note "Text size: …" appears; every page and Settings itself keep the same size, also after reopening
- Cause: No view reads settings.textSize: only KeelStore.swift:3912 (saving) and SettingsViewModel.swift:464 use it
- Sure: seen and cause read

### A6 · fault · Settings > Trading > Order wording: Short changes nothing in the order window or the review
- Steps: `key cmd+,; click 430 290 (Trading); scroll 820 600 0 -900; click 1025 338 (Short); key esc; key cmd+2; key b; wait 0.6; shot a; click 1168 762 (Review…); wait 0.7; shot b`
- Expected: With Short the order reads "Buy 100 NVDA LMT 184.30 DAY" (help line of the setting; settings.js:121)
- Got: Order window and review go on with "Buy 100 NVDA, limit 184.45, day order, regular hours (until 4:00 PM ET)"
- Cause: orderWording is read only by SettingsViewModel.swift:668-669 and saved in KeelStore.swift:3919; no order text uses it. In the prototype, too, only the setting itself uses it.
- Sure: seen and cause read

### A7 · fault · Every pop-up menu in Settings opens away from its control
- Steps: `key cmd+,; click 1000 522 (Candles); wait 0.3; shot a; key esc; also Open at launch, Language, and Quiet time in Notifications`
- Expected: The menu opens at its control
- Got: The menus open 60 to 200 points too high, near the top of the pane over the Appearance pictures (at y 301 for a control at 455 or 522)
- Cause: Sources/KeelApp/Workspace/SettingsWindowController.swift:1099 passes pop.frame, which is in the coordinates of the group box; :373-376 converts it as if it were in the form document view
- Sure: seen and cause read

### A8 · fault · With a pop-up menu of Settings open, the arrow keys change the setting behind it, Return does not close it, and Esc closes all of Settings
- Steps: `key cmd+,; click 1000 522 (Candles); wait 0.3; key down; shot a; key return; shot b; key esc; shot c; key cmd+,; click 430 290`
- Expected: Up and Down move the highlight, Return chooses, Esc closes only the menu
- Got: Candles becomes "All filled" at once while the menu still ticks "Hollow rising"; Return does nothing; Esc closes the Settings window. After Settings is opened again an invisible menu backdrop swallows the first click.
- Cause: SettingsWindowController.swift:513-559 presentPopUpMenu never gives the menu the keyboard, so keys stay with the pop-up button; :641 handles Esc for the whole window
- Sure: seen and cause read

### A9 · fault · The sheet to set or change the PIN opens without a field ready for typing
- Steps: `key cmd+,; click 430 353; tap Set PIN…; wait 0.4; focus; type 135790; shot a`
- Expected: The first field has the keyboard
- Got: The focus is the window; what is typed goes nowhere until a field is clicked. Same for Change PIN.
- Cause: Sources/KeelApp/Workspace/ChangePinSheet.swift never makes a field first responder
- Sure: seen and cause read

### A10 · fault · In the PIN sheet Tab does not go to "New PIN again": the second entry overwrites the first
- Steps: `key cmd+,; click 430 353; tap Set PIN…; click the first field; type 135790; key tab; type 135790; shot a`
- Expected: Tab goes to the next field
- Got: Tab selects the same field again, so the second entry replaces the first and the second field stays empty. Clicks on the outer 4 points of a field's box also miss it and take the focus away.
- Cause: No nextKeyView and no autorecalculatesKeyViewLoop anywhere in Sources; ChangePinSheet.swift insets the text fields 7 x 4 in their boxes
- Sure: seen and cause read

### A11 · fault · Esc in the PIN sheet closes all of Settings, and the sheet is still there when Settings is opened again
- Steps: `key cmd+,; click 430 353; tap Set PIN…; wait 0.3; key esc; wait 0.3; key cmd+,; wait 0.4; shot a`
- Expected: Esc cancels the sheet and leaves Settings open
- Got: Settings closes; opened again it shows "Set a PIN?" over the General pane
- Cause: SettingsWindowController.swift:641 takes Esc for the whole window; the PIN form is not cleared when Settings closes
- Sure: seen and cause read

### A12 · fault · Forgot PIN? > "Reset Keel?": the field "Type RESET to confirm" does not take typing until it is clicked
- Steps: `(PIN 135790 set) key cmd+l; tap Forgot PIN?; wait 0.4; type RESET; shot a`
- Expected: The only field of the dialog has the keyboard
- Got: Nothing is typed until the field is clicked
- Cause: Sources/KeelApp/Workspace/ResetKeelDialog.swift never calls makeFirstResponder
- Sure: seen and cause read

### A13 · fault · The plus under Lock Screen Stocks opens a search field that does not take typing
- Steps: `key cmd+,; click 430 353; click 599 602 (plus); wait 0.4; type nflx; shot a`
- Expected: "The search field has the keyboard" (design/r13/LOCK-SYMBOLS.md section 2)
- Got: The typed letters go nowhere until the field is clicked
- Cause: SettingsWindowController.swift:491 gives the keyboard to the KeelSearchField wrapper; Sources/KeelUI/Controls/KeelInputControls.swift:611 does not pass it on to its inner text field
- Sure: seen and cause read

### A14 · fault · After adding a lock screen stock, Cmd-Z removes it but Settings goes on showing it
- Steps: `key cmd+,; click 430 353; click 599 602; click the search field; type nflx; key return; wait 0.4; key cmd+z; wait 0.4; shot a`
- Expected: The list goes back to AMD and SPY, 2 of 20
- Got: The note goes, but the list keeps NFLX and "3 of 20" although NFLX is no longer in the menu of the lock screen. The Undo button of the note works.
- Cause: Sources/KeelCore/KeelStore.swift:3077 reloadStoresAfterUndoRedo does not refresh the lock symbols
- Sure: seen and cause read

### A15 · fault · Data Budget says no order book and no trade stream is open while the Trade page shows both
- Steps: `key cmd+2; wait 1; shot a; key cmd+,; click 430 417 (Data Budget); wait 0.4; shot b`
- Expected: The numbers of what is really held, the same in both places
- Got: Settings: Depth 0 of 3, Time & sales 0 of 3, books held for None. Trade page: "Depth lines 1 of 3" and "5 streams max (shared with TWS)". The limits 3 and 5 also contradict each other (IB-INTERFACES.md:100 says 5).
- Cause: Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:911 and Sources/KeelApp/Trading/OrderLeftChartAndBookView.swift:433 show max(1, used), and TradeDetailViewModel.swift:796 falls back to a generated book, so the page hides that nothing is subscribed; SettingsViewModel.swift:1066-1067 shows the real count. It may change with the running repair of the order book.
- Sure: seen and cause read

### A16 · fault · VoiceOver finds no PIN places and no message on the lock screen
- Steps: `(PIN 135790 set) touchid no; key cmd+l; wait 0.5; tap Unlock with Touch ID; wait 0.5; shot a; ax`
- Expected: The prompt "Enter 6-character PIN", the places and messages such as "Touch ID did not unlock Keel. Enter your PIN." can be heard. LOCK-SPEC.md section 4 lists the messages but does not mention VoiceOver.
- Got: The lock screen offers only the stock pop-up, Unlock with Touch ID and Forgot PIN?. The message is visible in the picture but not in the list, so a wrong PIN or the waiting time is silent.
- Cause: Sources/KeelApp/Workspace/LockScreenCoverView.swift:184-205 sets only a title; places, label and message have no accessibility element
- Sure: seen and cause read

### A17 · fault · While Keel is locked, the workspace may still be readable for VoiceOver, notes included
- Steps: `(PIN 135790 set) key cmd+1; key cmd+l; wait 0.5; ax`
- Expected: Nothing of the workspace is reachable while locked (comment in MainWindowController.swift:324, LOCK-SPEC.md)
- Got: The list still holds the elements of the page behind: the last note with Undo and Dismiss, the account summary with its margin meter value 49.1, tabs, sidebar buttons, bell
- Cause: Sources/KeelApp/MainWindowController.swift:428 calls setAccessibilityHidden on a layer that is not itself an accessibility element. The test tool does not honour that flag, so the tool could be the reason. Check with VoiceOver itself.
- Sure: unsure

### A18 · fault · VoiceOver reads the main buttons of alerts and notifications as "Button" without a name
- Steps: `key shift+cmd+n; click 620 214; ax`
- Expected: Every button has its name
- Got: Fix and Send Again…, I've Handled It, Mark as Read, Mark All Read have an empty name. Cancel and Add Alert in the New Alert window and See All and Mark All Read in the bell popover are made the same way.
- Cause: These buttons are created with title "" and named later; Sources/KeelUI/Controls/KeelButtons.swift, didSet of title, does not renew the accessibility label (AlertWindowSheetController.swift:326-327, BellPopoverController.swift:174-175, NotificationReaderView.swift:54-58 and 138, NotificationsPageViewController.swift:122)
- Sure: seen and cause read

### A19 · polish · The page behind the Settings card reacts to the pointer
- Steps: `key cmd+1; key cmd+,; hover 800 446; shot a; key esc; key cmd+2; key cmd+,; hover 800 400; shot b`
- Expected: The page behind a card stays still
- Got: Rows behind the card show their hover buttons (Add…, Reduce…), and the crosshair and readout of the chart follow the pointer
- Cause: not found
- Sure: seen

### A20 · polish · New Alert, My Account: "now +$5,640" stands still while the header beside it moves
- Steps: `key alt+cmd+a; click 273 104; click My Account; wait 5; find today +; find now +; wait 5; find today +; find now +`
- Expected: Both show the same current P&L of the day
- Got: The header says +$5,842, +$5,778, +$5,553; the line under the sentence stays at +$5,640. The alert itself is judged on the live number.
- Cause: Sources/KeelCore/Workspace/AlertWindowViewModel.swift:504 passes store.liveAccount; the header (line 550) and the evaluation (KeelStore.swift:2822) use liveAccountPnL
- Sure: seen and cause read

### A21 · polish · The preview of New Alert can show only "kept quiet" rings although it says the alert would have sounded
- Steps: `key alt+cmd+a; key tab; clear; type 184.30; wait 0.3; click 827 508 (Only Once); shot a`
- Expected: One filled mark at Dec 1 1:10 PM, as the text says and the legend explains
- Got: "Would have sounded Dec 1 1:10 PM", but every mark is a hollow ring: a later quiet event of the same one-hour bar is drawn over the filled one
- Cause: AlertWindowViewModel.swift:1111-1125 draws the events in order of time at the same x and y
- Sure: seen and cause read

### A22 · polish · The preview chart of New Alert ignores the setting Candles: All filled
- Steps: `key cmd+,; click 1000 522; choose All filled; key esc; key alt+cmd+a; wait 0.5; zoom a 130 160 500 380`
- Expected: Filled rising candles, as on the chart, the lock screen and the order window
- Got: Rising candles stay hollow
- Cause: Sources/KeelApp/Alerts/AlertPreviewChartView.swift does not mention the candle style
- Sure: seen and cause read

### A23 · polish · After Add Alert on the Trade page the same note stands twice, and three times with the Alerts tab of the bell open
- Steps: `key cmd+2; key alt+cmd+a; key return; wait 0.4; shot a; click 1137 26; click 937 75; shot b`
- Expected: One note with one Undo
- Got: "Alert added: …" with Undo stands under the toolbar and again on the chart, and once more in the popover
- Cause: not found (the window's note bar, the chart and the popover each draw the current note)
- Sure: seen

### A24 · polish · "Open the Option Chain" for TSLA Dec 18 340 P opens the chain at Dec 11
- Steps: `key shift+cmd+n; click 620 170; key return; wait 0.6; shot a`
- Expected: The chain at the expiry of the contract in question, where it can be rolled or bought back
- Got: The chain of TSLA opens at Dec 11, so the 340 put of Dec 18 is not in view
- Cause: NotificationsViewModel.swift openDestination passes only the symbol; the prototype does the same (core.js:633)
- Sure: seen and cause read

### A25 · polish · A wrong PIN does not shake the places: they jump to the left and stay crooked
- Steps: `(PIN 135790 set) key cmd+l; type 111111; wait 0.5; shot a`
- Expected: "the cells shake and clear" (LOCK-SPEC.md section 4)
- Got: The places clear, but stand 6 points to the left until the next character
- Cause: LockScreenCoverView.swift:469 applies a fixed offset of -6 while isShaking, without an animation
- Sure: seen and cause read

### A26 · polish · Another pane of Settings opens scrolled to where the last one was
- Steps: `key cmd+,; scroll 820 600 0 -900; click 430 353 (Privacy and Security); shot a`
- Expected: A pane opens at its beginning
- Got: Privacy and Security opens at its end; Unlock and PIN are out of sight
- Cause: not found (nothing resets the scroll position when the pane changes)
- Sure: seen

### A27 · polish · After adding a lock screen stock the new row is selected, but Delete does nothing
- Steps: `key cmd+,; click 430 353; click 599 602; click the search field; type nflx; key return; wait 0.3; key delete; shot a`
- Expected: The selected row can be removed with Delete at once
- Got: Nothing happens until the row is clicked
- Cause: not found (the list does not get the keyboard after the popover closes)
- Sure: seen

### A28 · polish · The button of a percent alert shows another number than the sentence
- Steps: `key alt+cmd+a; click 923 233 (Down More Than 5%); key tab; clear; type 5.5; shot a`
- Expected: Both say 5.5%
- Got: Sentence "is down more than 5.5% today", button "Down More Than 6%"
- Cause: The button text is rounded to whole percent; the prototype does the same (alertwin.js:256-260)
- Sure: seen and cause read

### A29 · polish · "Down more than" accepts 99,999 percent
- Steps: `key alt+cmd+a; click 923 233; key tab; clear; type 99999; key return; shot a`
- Expected: A fall of more than 100% is refused like other impossible values (RSI 170 is refused)
- Got: The alert is saved and can never sound
- Cause: The percent field has a minimum and no maximum; the prototype has none either (alertwin.js:232)
- Sure: seen and cause read

### A30 · polish · "Caught up 1 bars" in the notification about a short outage
- Steps: `key shift+cmd+d; wait 15; key shift+cmd+n; click 360 406 (Connection); click 620 170; tap Reconnect Now; wait 1.5; shot a`
- Expected: "1 bar", as the banner says it correctly
- Got: "Caught up 1 bars · 0 fills arrived meanwhile"
- Cause: Sources/KeelCore/Resources/en.lproj/Localizable.strings:734 has only the plural
- Sure: seen and cause read
