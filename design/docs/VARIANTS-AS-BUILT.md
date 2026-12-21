# The six variants as built (first cuts)

Written 2026-12-20. It describes what is on canvas page r11 after the six layout variants of the base design were put there, what the assistant operated on each, and what is not drawn yet. The base design has its own page, [BASE-DESIGN.md](BASE-DESIGN.md). What each variant is meant to become is in [SHELL-BRIEFS.md](SHELL-BRIEFS.md); this page is what exists.

All seven designs show the same approved features ([FEATURE-SPEC.md](FEATURE-SPEC.md)) and are built from the same shared mock app: one core, fourteen content parts, one data kit. A variant is a shell around them: one source file, `src/G-<Name>.src.html`.

## How they were made

- **First cuts by a background job.** `wf/shells2.js` started one builder per variant on 2026-12-14 at 01:50. Each was asked for the smallest showable result: the variant's own idea working, the standard flows working, the rest of its brief later. Pencil and Transport finished (their builders wrote `src/G-Pencil.ready` and `src/G-Transport.ready`). The builders of Sentence, Navigator, Start and Peek were stopped at 02:08 when the assistant's usage limit ran out; each left a source that built without errors.
- **Finished by the assistant on 2026-12-20,** one at a time: build, operate with real mouse and keyboard input, look at the screenshots, repair what was broken, write the Chinese notes, put it on the canvas.
- **Build.** `zsh tools/gshell.sh G-<Name>` builds a variant from the frozen copy of the core and the parts (`kit/app-snap/cur`, equal to `kit/app` since 2026-12-20). Each built board is about 1 MB.
- **Notes on the canvas.** For every variant `r11/v/<key>.note.txt` (the layout, above the board), `<key>.sticky.txt` (a blue note: numbered steps to try, every one operated by the assistant) and `<key>.side.txt` (a grey note: not drawn yet, what the assistant changed, known small defects, and that the hosted canvas was not seen). `python3 r11/add-variant.py <key>` puts them into `r11/page.json`; `python3 tools/kpage.py r11/page.json` writes `project/canvas.json`.

## What every variant was checked for

By the assistant, locally, with the canvas runtime and real input (`tools/kshot.js`), looking at the screenshots:

- it opens on Portfolio; Trade and Charts load; the console stays clean;
- the variant's own idea, as its blue note describes it;
- an order: ticket, Review…, the 0.6 s arming delay, Confirm, and the order or the fill showing afterwards;
- a typed order in the search field (⌘K): it fills the ticket and sends nothing;
- Simulate › Lose Connection: the banner, the dimmed order controls; Reconnect Now;
- the Lock button next to the bell, the lock screen of the variant, Unlock with Touch ID;
- the light appearance on at least one page;
- no private data and nothing outside stocks and options in the built file.

On 2026-12-20 at 20:52 the canvas was serving a newer runtime than the two local copies (232,161 bytes; see CANVAS.md in the repository's `docs/`). All seven designs and the boards `G-Kit`, `G-Hours`, `G-Lock-Glass` and `G-Lock-Plain` were run under it: launch, the variant's idea, an order through the review sheet, Charts. No console errors, the same results as under the older copies.

**Not checked for any of them:** the hosted canvas as the owner sees it; most rarely used states; the Charts and Notifications pages beyond loading.

## The variants

### 2 · Pencil (`G-Pencil`): change a number where you read it

- **Layout.** No sidebar. Toolbar centre: "No pencilled changes", which becomes the button "Review n Changes". A Changes pane on the right lists every pencilled change with its effect. The watchlist sits at the left of Trade. Lock screen: Plain.
- **Works.** Double-click a Stop cell in the positions table, type a price, Return: the cell shows "172.00 → 176.50", the toolbar says "Review 1 Change", the Changes pane has the entry with its risk and an hours bar, and the stop line on the Trade chart is at the new price. Review… shows Before and After. Discard leaves a note with Undo. A new order through the pane, a typed order, What If.
- **Not drawn yet.** A queue through several changes ("1 of 2"); the plan row above the Trade chart; clearing a Stop cell to cancel; option legs as one change.
- **Operated by its builder only:** dragging an order line on the chart; "@10:30" in the search field.
- **Names.** `[data-k=tb-review]`, `[data-k=changes]`, `[data-k=pn-list]`, `[data-k=pn-tabs]`, `[data-k=pn-discard-all]`.

### 3 · Sentence (`G-Sentence`): an order is one sentence

- **Layout.** Sidebar: the pages, working orders first, drafts, the lists. Buy and Sell at a fixed place in the toolbar. Writing an order opens a row under the toolbar (the composer) and the page moves down; there is no inspector, the chart takes the full width. Lock screen: Poster.
- **Works.** Buy opens "Buy 100 shares of NVDA at 184.36 limit, good for the day, in Regular hours." with an effect line (amount, initial margin as a Keel estimate, commission). Each word opens a popover in place: the quantity (Shares, $, Risk $), the trading hours (the four choices). "Stop and Target" adds "; stop 180.51, target 191.55 (one cancels the other)." Review… and Confirm place the three orders; they show under Orders and in the sidebar. Esc closes the composer and keeps a draft under Drafts. A typed order writes the sentence for another symbol.
- **Not drawn yet.** The sentence wording on the chart's order lines and in the review sheet's headline; rewriting a working order by double-click; option legs as one indented order; the Orders table repeats the sentence in its other columns.
- **Not operated:** Tab and arrow keys between the words; typing over a number.
- **Changed by the assistant.** The Trade page had a second watchlist beside the sidebar's lists. It now shows only while the sidebar is hidden.
- **Known small defects.** With more than six working orders the sidebar's Working section scrolls and cuts the last row; a typed order for another symbol leaves the old symbol highlighted in the sidebar.
- **Names.** `[data-k=tb-buy]`, `[data-k=tb-sell]`, `[data-k=composer]`, the words `[data-k=composer] [data-sn-tok=side|qty|price|type|tif|hours]`, `[data-k=sn-add-brk]`, `[data-k=sn-review]`, `[data-k=sn-sentence]`, `[data-k=side-work]`.

### 4 · Transport (`G-Transport`): one time bar for the whole window

- **Layout.** A day bar in the toolbar's centre: one trading day from 8:00 PM ET to 8:00 PM ET with the night, pre-market, regular and after-hours segments. Sidebar: the pages and the recent days; the lists are on Trade. Inspector on the right (Info, Book, News), which becomes the ticket. Lock screen: Lens.
- **Works.** A click on the bar moves every page to that moment: a band says "Viewing Fri, Dec 4, 4:41 AM ET · Pre-market. Trading is off while you view the past. Fills: IB Gateway.", the index strip shows the ETFs, the account figures show a dash, Buy and Sell are dimmed, the chart ends at that moment, the watchlist says "As of …". Return to Live. An earlier day from the sidebar (the band then says "Fills: IB statement"). ⇧⌘R opens the full timeline.
- **Not drawn yet.** A tag that follows the pointer along the bar; keyboard control of the bar; the lost-connection stretch marked on the bar; the ticket's wording while the past is shown; Time & Sales and Activity in the inspector.
- **Operated by its builder only:** dragging along the bar; the date popover's calendar.
- **Known small defects.** Return to Live appears three times when the timeline is open in the past; the sidebar's Live row stays highlighted at an earlier moment of today; the "Frozen since" line is cut while the connection is lost; one profit cell is cut by about 2 px in the past.
- **Names.** `[data-k=transport]`, `[data-k=tp-tl]`, `[data-k=tp-prev]`, `[data-k=tp-next]`, `[data-k=tp-band]`, `[data-k=tp-band-live]`, `[data-k=days]`, `[data-k=insp-info|insp-book|insp-news]`.

### 5 · Navigator (`G-Navigator`): an index, a path and a split

- **Layout.** The sidebar is an index with four tabs: Positions (a tree by symbol, with "No stop" marks), Lists, Orders (Drafts, Working, Done today), Alerts. A jump bar above the content says where you are: area › symbol › view; each level opens a menu of its siblings. The content can be split in two. A capsule in the toolbar shows the session and the latest event and opens the day's activity log. Inspector tabs: Info, Ticket, Book, News. Lock screen: Mirror.
- **Works.** The four index tabs; the area, symbol and view menus; a change of symbol keeps the view (AMD stays on the option chain); Back; Split Editor with the chart on the left and the option chain on the right, each half with its own jump bar; the activity log; the ticket in the inspector; a typed order; a click on a position line shows it in the inspector, a double-click opens it; the lost-connection banner spans both halves.
- **Not drawn yet.** Choosing what each half shows (the pair is fixed: chart and option chain); the filter field above the index; "Open in Other Editor" in the row menus and Option-click.
- **Not operated:** ⌃⌘↑ and ⌃⌘↓; Charts and Notifications beyond loading.
- **Changed by the assistant.** A double-click on a symbol's header row in the index did nothing; it now opens the symbol (a change in the portfolio part).
- **Known small defects.** In the split the left half is narrow and cuts the company name and the Latest tag.
- **Names.** `[data-k=nav-positions|nav-lists|nav-orders|nav-alerts]`, `[data-k=jb-back|jb-fwd|jb-area|jb-sym|jb-view|jb-tab|jb-day]`, `[data-k=jb2-sym|jb2-day|jb2-close]`, `[data-k=tb-split]`, `[data-k=tb-act]`, `[data-k=in-info|in-ticket|in-book|in-news]`, index rows `[data-k=pf-lg-<SYM>]` and `[data-k=pf-l-<id>]`.

### 6 · Start (`G-Start`): used like a browser

- **Layout.** Toolbar: Back, Forward and one address field that shows where you are and takes a symbol, a page or a typed order. Under it a favourites bar: the three pages, then the lists, with the index strip at its end. No sidebar. The ticket appears on the right only while an order is written. Portfolio has a right column: Drafts, Working, Done today. Lock screen: Frosted Window.
- **Works.** A list in the favourites bar opens Trade with that list; the field shows "NVDA · NVIDIA Corp · Regular hours, closes 4:00 PM ET"; typing "amd" lists the symbol with its actions and Return opens it; Back and Forward restore the page and the symbol; a typed order shows a card (limit, time in force, hours, amount and its share of net liquidation, "Nothing is sent from here.") and Return fills the ticket; the position rows' hover actions; the order shows in the right column.
- **Not drawn yet.** Restoring the selected row, the tab and the scroll position on Back (only the page and the symbol were confirmed); a right-click menu on the favourites; "@10:30"; a typed order does not also go to the symbol's page; What If as a page; a long press on Back.
- **Known small defects.** With the ticket open the content is narrow: the company name is cut, and on Portfolio the row actions are cut; a Sell ticket is long and its summary needs scrolling.
- **Names.** `[data-k=tb-back]`, `[data-k=tb-fwd]`, `[data-k=addr]`, `[data-k=fav-portfolio|fav-trade|fav-charts]`, `[data-k=fav-l-all|fav-l-held|fav-l-mine|fav-l-macro|fav-l-semis|fav-l-etfs|fav-l-alerts]`, `[data-k=tb-ticket]`, `[data-k=work-box]`.

### 7 · Peek (`G-Peek`): press Space to look

- **Layout.** Sidebar: the pages and the lists. Toolbar centre: the view control (List, Gallery) and an eye (Quick Look). The preview panel floats over the content, 520 × 540, with a title bar ("NVDA · Position", "1 of 8", Open), the chart with the average and order lines, the actions, and the figures. The inspector is hidden until a ticket opens. Lock screen: Glass Clock.
- **Works.** Space, or the eye, previews the selected position, watchlist symbol or order; the arrow keys walk the list and the panel follows; Return opens the symbol on Trade; Esc closes the panel. Gallery shows the positions as tiles (the day's line, profit, the average and the stop marked on a bar) and a list's symbols as tiles; Space and the arrow keys work there too. The ticket with the four trading hours choices, the review sheet, a typed order.
- **Not drawn yet.** The third view (Grid); the panel's tabs Overview, Book, News; Arrange in the gallery.
- **Not operated:** previews of a fill, an option contract or a notification; dragging the panel.
- **Changed by the assistant.** The panel was 640 wide and covered the last two columns of the positions table: now 520. The Trade page had a second watchlist beside the sidebar's lists: it now shows only while the sidebar is hidden. The Day range line in the panel wrapped. In the gallery the first arrow key after coming back from Trade went to the first tile: it now starts from the tile of the current symbol.
- **Known small defects.** With the ticket open the content is narrow and the panel covers the profit columns (it can be dragged away); on Trade a preview of a watchlist symbol also switches the big chart behind it.
- **Names.** `[data-k=mode-list]`, `[data-k=mode-gallery]`, `[data-k=tb-eye]`, `[data-k=peek]`, `[data-k=peek-bar]`, `[data-k=peek-open]`, `[data-k=peek-close]`, tiles `[data-k=pk-t-<id>]`.

## Repairs to the shared parts made along the way

They are in every design, because every design is built from the same parts.

| When | What | Where |
|---|---|---|
| 2026-12-14 | Esc reaching the watchlist threw an error ("SW is not defined"): the part's Esc handler used helpers it could not see. | `kit/app/parts/watchlist.js` |
| 2026-12-14 | A failing handler of a part (a command, a key, Esc) is now reported on the console and passed over instead of stopping the key. | `kit/app/parts/chrome.js` |
| 2026-12-20 | The order tag on a selected row could not be read in the light appearance (white on a light tag). | `kit/app/parts/portfolio.css` |
| 2026-12-20 | In the positions tree a double-click on a symbol's header row did nothing. | `kit/app/parts/portfolio.html`, `portfolio.js` |
| 2026-12-20, after the review | The review sheet names the attached stop and target, with the loss and gain at them. | `kit/app/parts/review.js`, `review.html` |
| 2026-12-20, after the review | Going to a symbol selects it, unless the selection is of that symbol or of none (search, index strip, Back, Forward). | `kit/app/core.js` (`move`) |
| 2026-12-20, after the review | An untouched draft does not follow the quote while a review sheet is open. | `kit/app/core.js` (`follow`) |
| 2026-12-20, after the review | Buy and Sell act on the selection's symbol and the menu names it; the Trade command always shows the chart; the commands Export… and Customize Toolbar… are dimmed. | `kit/app/parts/chrome.js`, `kit/keel-glass.js` |
| 2026-12-20, after the review | A price field that gets the keyboard takes the price it shows; Dollars at Risk without a stop keeps the Settings amount. | `kit/app/parts/ticket.js`, `ticket.html` |
| 2026-12-20, after the review | Position rows: the hover actions stay at the visible right edge. A pencilled number is selected by a click and edited by a double-click. The Modify… form opens beside what was pressed, price selected. Placed column wider, the frozen sentence shorter. | `kit/app/parts/portfolio.js`, `portfolio.html`, `portfolio.css` |
| 2026-12-20, after the review | The inspector's Modify form scrolls into view, price selected. | `kit/app/parts/inspector.js` |
| 2026-12-20, after the review | In the shells: Base and Pencil mount the tables part under its own name (its pop-ups opened nothing on the Portfolio page); Peek's preview shows the page's symbol away from Portfolio and follows to the tile when the gallery is switched on; the page tabs of Base, Pencil and Transport run the same command as ⌘1 to ⌘3 (Sentence, Start and Peek already did), so a tab, its key and its menu item never differ. | `src/G-Base.src.html`, `src/G-Pencil.src.html`, `src/G-Peek.src.html`, `src/G-Transport.src.html` |

The core's own fix pass (22 logic findings and 6 of 7 findings from operating it) finished on 2026-12-14; `node kit/app/t_core.js` passes 997 checks (1,003 before the two dimmed commands were checked once each), the eight part test scripts pass (747 checks together) and `node kit/t_glass.js` passes 3,022, as of 2026-12-20 22:00. Every change is in both copies of the app kit (`kit/app` and the frozen copy the designs are built from, `kit/app-snap/cur`).

## Independent review

Until 2026-12-20 nobody but the builders and the assistant had operated these boards: the review job for the base design (`wf/base-review.js`) was stopped by the usage limit on 2026-12-14 before it returned anything. On 2026-12-20 from 21:00 to 21:23 `wf/seven-review.js` ran: one reviewer per design followed the blue note step by step, checked the owner's decisions and the main flows, and returned findings with the exact steps. The reviewers operated the built boards with real mouse and keyboard events and changed no file. 83 findings; every reviewer reported a clean console. The full result is `tmp/rv2/result.json` in the design working tree (per finding: where, steps, expected, actual, a proposed repair, a screenshot under `shots/rv2-*`).

The assistant then repaired, alone and the same evening, the findings shared by several designs and those that touch a design's main gesture; each was reproduced with the reviewer's steps before and after. What changed in the shared code is listed in the repository's `docs/STATUS.md`, section "Review results". Below, every finding by design: **fixed**, **note** (only the note on the canvas was wrong and was reworded), or open. The open ones wait for the owner's choice of designs.

### 1 · Base (12 findings)

- **Note.** Step 1 is true only on the Trade page: on Portfolio the centre does not change, on Charts nothing but the sidebar changes. (Note reworded.)
- **Fixed.** A symbol opened through the search field or the index strip leaves the inspector and the sidebar on the previous symbol. (Selection follows the symbol.)
- **Fixed.** The review sheet does not list the attached stop and target that Confirm sends. (Review sheet names the stop and target.)
- **Fixed.** View > Customize Toolbar… and File > Export… show nothing, yet keys stop working until Esc. (The two commands are dimmed.)
- Open (wrong). With the inspector hidden, option contracts are picked in the chain but the strategy builder never appears.
- Open (wrong). Trade > What-If… on the Trade page turns the scenario on without its pane: scenario columns, no slider, no label, no Close.
- **Note.** Step 5 tells the reader to drag "the red stop line", but no red line is on the chart. (Note reworded.)
- Open (wrong). On Charts with the inspector shown, selecting a chart tile leaves the inspector on the old symbol.
- Open (wrong). On an index New Order stays lit and does nothing, with no reason given.
- Open (wrong). The quote header's "Alert…" adds an alert with one click instead of asking for the price.
- Open (wrong). In replay the Filled tab is empty while the same screen reports a fill and realized P&L for that day.
- **Fixed.** While the connection is lost the sentence beside the table tabs is cut at the pane's edge. (Sentence shortened.)

### 2 · Pencil (12 findings)

- **Fixed.** Correcting a pencilled number the same way (double-click, type, Return) sends the old number to IBKR. (Double-click edits again; review only from the pane or the toolbar.)
- Open (wrong). While replaying a past time the cells can still be edited, and the edit becomes a second stop order.
- **Fixed.** Position hover actions Add / Reduce / Close / Options are hidden under the Changes pane. (Hover actions stay at the visible right edge.)
- **Fixed.** Modify... on a working order and Columns... do nothing. (The tables part is mounted under its own name.)
- Open (note-false). A Qty edit or a first Stop does not show before -> after in its cell; it becomes a separate "Pending" row called a parked draft.
- Open (wrong). A sell stop typed above the market is accepted without any warning, in the cell, the Changes pane and the review sheet.
- Open (unfriendly). The X on a pencilled cell or chart line discards the change with one click, with no message and no Undo.
- Open (untidy). What If in the pane is cut off after 400 px although the pane is empty below.
- Open (wrong). A mistyped entry closes the editor, shifts every row, and its error line stays after the next correct edit.
- Open (unfriendly). The edit hint stays above the Orders tab, where double-clicking a Qty or Price cell does nothing.
- Open (unfriendly). Dragging an order line that is pinned off the scale does not put it where the pointer is released.
- **Fixed.** Orders tab: the Placed column cuts "Today 10:05 AM" to "Today 10:05 ..." beside 150 px of empty space. (Placed column widened.)

### 3 · Sentence (12 findings)

- **Fixed.** Typing a new price into the price word appends to the old price once the market has ticked. (A focused price field takes the price it shows.)
- **Note.** Blue step 7: after step 6 the draft cannot be seen under Drafts in the sidebar. (Note reworded (the draft was seen under Drafts when the step is followed).)
- **Fixed.** Risk $ takes the whole order value as the risk amount: 100 shares become 4,996 shares in two clicks. (Keeps the risk amount from Settings.)
- **Fixed.** The review sheet and the "Sent to IBKR" line leave out the attached stop and target. (Review sheet names the stop and target.)
- **Note.** Blue step 7: the one Esc only hides a tooltip; the composer stays open. (Note reworded: a button, not Esc.)
- Open (wrong). Orders table says a bracket's target is "held at IB until 176.80 trades".
- Open (wrong). With only a stop attached the sentence says "target no price (one cancels the other)".
- **Fixed.** Modify… opens its popover in the middle of the window, far from the order it belongs to. (Form opens beside the order, price selected.)
- Open (unfriendly). A stop limit order reads "at no price stop limit 184.36".
- Open (untidy). Sidebar order sentences lose their order type when the row has an EXT mark.
- **Fixed.** Orders table: the Placed column cuts "Today 10:05 AM" to "Today 10:05 …". (Placed column widened.)
- Open (unfriendly). "Tab walks the words" does not start at the sentence, and Esc from a word's popover drops the focus.

### 4 · Transport (12 findings)

- **Fixed.** The review sheet does not mention the attached stop and target, yet two more GTC orders are sent on Confirm. (Review sheet names the stop and target.)
- Open (wrong). A moment in the evening before is dated with the trade date: toolbar says "Fri, Dec 4 8:17 PM" while the chart says "Thu, Dec 3 · 8:15 PM ET".
- Open (wrong). In the past the inspector keeps the whole day's Day range and Volume: last price lies outside the "Day range".
- Open (wrong). The expanded timeline draws a 42-second connection loss as a 42-minute gap.
- Open (wrong). View > Hide Toolbar changes its label but hides nothing; Customize Toolbar… and Enter Full Screen do nothing.
- Open (wrong). Orders tab in the past: Distance is computed from the live price, not from the price shown.
- Open (untidy). The bell shows an empty red blob when the connection is lost while the past is shown.
- Open (wrong). In the past the Orders, Filled and Cancelled tabs are tagged "Positions as of …".
- **Fixed.** Orders table cuts the Placed time and the State although there is free room beside them. (Placed column widened; the State column was not looked at again.)
- **Fixed.** Behind the open review sheet the ticket keeps changing its limit price: sheet says 184.25, ticket and chart line say 184.30. (The price stands still under the review sheet.)
- Open (unfriendly). From Live, Previous Day lands on 4:00 PM but the same day's row in Days lands on 1:52 PM.
- Open (untidy). Expanded timeline: the P&L curve runs through the session label "After-hours".

### 5 · Navigator (12 findings)

- **Fixed.** After Back (or Cmd-2) the inspector and B act on a different symbol than the path shows. (Going to a symbol selects it (Back, Forward, Cmd-2).)
- Open (note-false). A cancellation made now is missing from the activity capsule and the activity log.
- Open (wrong). In a split, B for the right editor's symbol replaces the left editor's symbol.
- Open (wrong). The inspector says "Working now…" for an order that was just cancelled.
- Open (wrong). In replay the Positions index says "No stop" for NVDA while its Sell stop is shown beside it.
- Open (wrong). Two kinds of activity-log line do nothing when clicked.
- **Fixed.** Modify popover opens in the middle of the page, pointing at an unrelated row; the hint promises something else. (Form opens beside the order.)
- **Fixed.** Portfolio with the connection lost: the frozen sentence is cut and pushes Columns… out of the pane. (Sentence shortened.)
- Open (untidy). Option chain header with the connection lost: Sell Shares slides under "Strategy" (cut at the window edge in a split).
- Open (owner-rule). Position rows in the Positions index reveal no actions on hover.
- Open (untidy). "Done today" rows for cancelled orders read badly and lose their time.
- Open (wrong). Time & sales says "5 streams max" while Settings says "of 3 streams max".

### 6 · Start (12 findings)

- **Fixed.** The review sheet does not mention the attached stop and target, yet Confirm sends them. (Review sheet names the stop and target.)
- **Fixed.** On Portfolio, S (or B) with the AMD position selected opens a ticket for NVDA. (Buy and Sell act on the selected row.)
- Open (wrong). The "Chart" chip of a symbol in the address panel opens the Charts grid of another list, without that symbol.
- **Fixed.** The option chain page is a dead end: Trade, Cmd-2, the list rows and even typing the symbol all stay on "NVDA / Options". (The Trade command always shows the chart.)
- **Fixed.** While the review sheet is open, the ticket behind it shows a different limit price. (The price stands still under the review sheet.)
- Open (untidy). A parked draft cuts the position card on Trade: Day P&L, Share of net liq. and the "Closing cancels" line disappear.
- **Fixed.** Modify… opens its popover in the middle of the positions table, far from the order. (Form opens beside the order.)
- Open (unfriendly). Charts shows the list names twice, the two rows do different things and disagree about the current list.
- Open (unfriendly). While replaying, the address no longer says where you are and nothing outside the Trade page leads back to today.
- **Note.** Blue note step 7 follows step 6 with the ticket still open, so the promised buttons are cut. (Note reworded.)
- Open (untidy). The "+1" that marks a second working order on a position is cut off.
- Open (untidy). The lost-connection banner breaks onto a second line with a lone "1." when the ticket is open.

### 7 · Peek (11 findings)

- **Note.** Blue note step 5: the second Space closes the preview instead of showing the order, and "Orders" is not on the page the reader is on. (Note reworded.)
- **Fixed.** Modify… in the preview opens its form below the panel's visible area, so the button looks dead. (Form scrolls into view, price selected.)
- **Fixed.** On Trade, the option chain and Charts the preview shows a row picked earlier on Portfolio, not what the page shows. (The preview shows the page's symbol.)
- Open (wrong). A cancelled or replaced order row previews an unrelated stock.
- Open (untidy). On the Orders tab the preview covers the State and Placed columns of the orders it previews.
- **Fixed.** The option chain has no visible way back to the chart; Esc does nothing. (The Trade entry and Cmd-2 lead back to the chart.)
- Open (owner-rule). In Gallery view Portfolio drops the Orders / Filled / Cancelled tabs and shows at most one working order per stock.
- Open (untidy). Gallery: the preview covers the right edge of the selected tile in the third column.
- **Fixed.** A ticket opened from Cmd-K for another symbol sits beside a preview of a different stock. (The preview follows the ticket's symbol.)
- Open (unfriendly). With the preview open, the hover actions of position rows 2 to 8 are hidden under the panel.
- Open (unfriendly). The right-click menus of watchlist, position and order rows have no Quick Look; only gallery tiles do.

Totals: 28 fixed, 6 notes reworded, 49 open.

What the reviewers did not check (their own lists): PIN entry on the lock screen, the effect of most Settings panes, the chart's drawing tools, What-If beyond opening it, playing the timeline, the light appearance on most pages of the variants.
