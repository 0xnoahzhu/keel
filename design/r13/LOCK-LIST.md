# Lock screen: the list of stocks one can show (board Q-L6-List, 2026-12-21)

> Since 2026-12-24 only seven symbols are built in: AAPL, AMZN, GOOGL, META, MSFT, NVDA, TSLA (the owner). AVGO and TSM can be added like any other. Where this page says nine, it describes the board of 2026-12-21.

Board: `project/Q-L6-List.dc.html` (1440 x 900). Built from `tmp/l6list/gen.py` (record copy `r13/lock6-list-gen.py`), bars in `tmp/l6list/bars.json` (filled by `tmp/l6list/mkbars.py`). Reference: the lock board of today, frozen as `ZZ-L6-Stock-0750`.

## 1. The owner's sentence (2026-12-21, 07:46)

"The stocks that can be chosen on the lock screen should be a fixed list that cannot be deleted; users can add symbols of their own. That is more flexible, because which companies are above one trillion in market value keeps changing"

In English: on the lock screen the stocks one can choose should be a fixed list; this list cannot be deleted; the user can add symbols of their own to it; that is more flexible, because which companies are above one trillion dollars of market value keeps changing.

This replaces the rule of 04:32 ("All stocks above 1 trillion, the user can choose"; docs/DECISIONS.md, message #160). There is no market-value rule any more.

Everything below section 1 is the lead's design and this job's repairs of details. It is not the owner's words.

## 2. The design, state by state

The pop-up button at the top right stays as today: the symbol in bold, the company name, the up-down chevron ("NVDA NVIDIA Corp"). A long name ends in an ellipsis, as today (TSM, BRK B).

### 2.1 Menu closed
Exactly the lock of today. Checked pixel by pixel against `ZZ-L6-Stock-0750` at rest, dark and light: identical (section 8).

### 2.2 Menu open, field empty
- At the top, a search field with a magnifier and the placeholder **Find or add a symbol**. It has the keyboard focus. It stays in place when the rows scroll.
- Group **Built-In**: AAPL Apple Inc, AMZN Amazon.com Inc, AVGO Broadcom Inc, GOOGL Alphabet Inc Class A, META Meta Platforms Inc, MSFT Microsoft Corp, NVDA NVIDIA Corp, TSLA Tesla Inc, TSM Taiwan Semiconductor ADR. By symbol. No remove control.
- A separator line.
- Group **Added by You**: the user's own symbols, by symbol. Each row has a remove control at its right end. In the mockup at start: AMD Advanced Micro Devices, SPY SPDR S&P 500 ETF Trust.
- With no symbol of their own, the group shows one quiet line instead: **Type a symbol or a company name to add your own.**
- A check mark stands before the symbol on the chart. The highlight starts on that row.

### 2.3 Menu open, text typed
- Group **In the List**: the symbols of either group that match, by symbol. A symbol matches when it begins with the text, or when a word of its name does ("app" finds AAPL; "mi" finds AMD "Micro" and MSFT "Microsoft").
- Under them, while IB's answer is not there: **Searching…** (in the mockup about 400 ms after typing stops).
- Then group **Add**: matches from IB's symbol search that are not in the list yet. Each row: a plus glyph, the symbol, the name, the primary exchange in a muted colour (NASDAQ, NYSE, ARCA). Symbols that begin with the text come first, then by symbol. At most 16 (IB's answer holds at most 16).
- Nothing at all: **No US stock or ETF matches “xyz”.** (the text as typed, trimmed).
- A symbol already in the list is only shown (under In the List), never offered under Add. Typing "spy" shows SPY under In the List, nothing under Add.
- "BRK.B", "BRK-B" and "BRK/B" are read as IB writes the symbol, "BRK B" (Keel's own rule).
- The mock search also matches a word of the name from the first letter ("mi" offers MU, Micron). IB matches a word of the company name only "for longer strings" (CO line 132); the length is not documented. So for one or two letters the real Add group may be shorter than the board's. Untested.

### 2.4 The list is full (20 symbols of their own)
Under **Add**, one line: **Your list is full. Remove a symbol to add another.** The rows under it are dimmed. They cannot be highlighted or chosen.

### 2.5 Choosing, adding, removing
- A row of the list (Return or click): the chart shows that stock; the menu closes; the field is cleared.
- A row under Add (Return or click): the symbol joins Added by You, the chart shows it, the menu closes.
- The remove control: a minus in a circle, 16 px glyph in a 24 x 24 px target, 12 px apart from the row's text, muted (the menu's secondary ink), white on the highlighted row, a faint square under the pointer. Accessible name: **Remove AMD from your list** (the symbol of its row). A click removes the symbol and does not choose the row.
- Removing asks nothing and shows no toast. The row goes. The highlight moves to the next row (to the row before when it was the last). The menu stays open.
- When the removed symbol was on the chart, the chart returns to the built-in symbol shown before it, NVDA when there was none.
- While text is typed, a removed symbol drops from In the List and shows at once under Add, so it can be added back with one Return.
- Built-in symbols have no remove control, and no key removes them.

### 2.6 The chart of a symbol of one's own
Drawn as the nine: 15-minute candles from 9:00 PM last evening to now, the last-price tag, the dotted last-price line, the time only as the tag on the time axis. Where a symbol had no trades in an interval (thin trading at night), the interval stays empty and the axis keeps its range (board: PLD). Session names and times: `design/docs/HOURS-SPEC.md` only. The axis is the one of today (10 PM to 4 PM labels); nothing here assumes 9:30 to 4:00.

### 2.7 Every text the menu can show
Find or add a symbol · Built-In · Added by You · In the List · Add · Type a symbol or a company name to add your own. · Searching… · Your list is full. Remove a symbol to add another. · No US stock or ETF matches “xyz”. · Remove AMD from your list (accessible name) · Chart on the lock screen (the menu's accessible name) · Stocks for the lock screen (the list's accessible name) · Chart on the lock screen: NVDA, NVIDIA Corp. Choose a stock (the picker's accessible name, as today) · the symbols, names and exchanges of the rows.

## 3. Keys

Menu closed (as today): Tab and Shift-Tab move the focus ring through the PIN cells, the picker, Touch ID (not during the wait), Forgot PIN?. Return or Space opens the menu from the picker. Characters go to the PIN cells.

Menu open:

| Key | What it does |
|---|---|
| any character, letters and digits alike, Space | goes to the field. The PIN cells show no cursor. |
| Delete, Option-Delete, Left, Right, Command-A, C, V, X | edit the field's text as in any field (paste works) |
| Up, Down | move the one highlight through the rows (wrapping), the caret stays in the field; the row scrolls into view |
| Return | chooses the highlighted row, or adds it when it is under Add |
| Esc | clears the field when it holds text; closes the menu when it is empty |
| Command-Delete | removes the highlighted row when it is one of the user's own; nothing on a built-in row |
| Command-Z | puts back the symbol removed last (repair, see section 9) |
| Tab, Shift-Tab | close the menu and move the focus ring on from the picker (to Touch ID, or back to the PIN cells) |

The pointer and the arrow keys move the same single highlight. A click outside the menu, or on the picker, closes it.

**Replaced against the board of today:** a letter no longer jumps to the next symbol starting with it (it goes to the field); a digit no longer closes the menu and goes to the PIN cells (it goes to the field). Space no longer chooses a row (it types a space; "brk b"). When the menu closes, typing goes to the PIN cells again.

## 4. What stays

One lock screen (no choice in Settings). No centre clock; the time only as the tag on the time axis. The last-price tag. The PIN cells (123456 unlocks in the mockup, 000000 counts as wrong, five wrong ones start a 30-second wait), Touch ID, Forgot PIN?. No status information. The app mark at the top left. The dimmed menu bar. Command-L locks again. Unlocking goes straight into the app. The picker works during the wait after five wrong PINs (choosing or adding a stock does not weaken the lockout).

Settings gets no new block. The list is managed only in this menu.

## 5. What is replaced against the board of today

- The heading "Market cap above $1 trillion" is gone. So is every label, tooltip, comment and accessible text of the board that speaks of market value (the built board has no hit for "trillion" or "Market cap").
- The menu: from nine rows under one heading to a field and two groups (section 2).
- Keys: section 3.
- The menu is wider (392 px instead of 276 px) and has a maximum height (576 px, so its bottom stays above the time tag on the axis). The rows are 28 px high, as the app's search result rows (Cmd-K panel, Add symbol popover), instead of the menu's 24 px.
- The picker's accessible popup type is now a dialog (it holds a field), not a menu.

## 6. IB: what each part needs, and what is untested

Sources: `design/docs/IB-INTERFACES.md`, `design/ib-audit/parts/contracts-options.md` (cited as CO), `design/ib-audit/parts/md-live.md` (ML), `r13/LOCK6-IB.md`. Nothing here was tried on a Gateway for this board. "Observed" means the owner's earlier app (Tape) saw it, as the audit reports.

**Finding a symbol.** `reqMatchingSymbols(reqId, pattern)`. The pattern is the start of a ticker, or a word of the company name for longer strings. Up to 16 results. At least one second between calls (CO line 132). The answer `SymbolSamples` holds `ContractDescription` rows: the contract (conId, symbol, secType, primaryExch, currency, description, issuerId) and derivativeSecTypes (CO line 134). The company name is in the answer: `Contract.description` is filled in symbol search answers with the company name (CO line 38), and Tape shows it in its search results (observed in use). So no second request is needed for the name or the exchange. The conId from the answer is what the candles and the quote line are asked with.
- Pacing: IB silently drops a search sent while another is pending; Tape sends one at a time, at most one a second, the latest text wins, answers cached 5 minutes (IB-INTERFACES line 164; CO lines 132, 315). The design follows: local matches at once, IB asked after typing stops, "Searching…" until the answer.
- Scope: the page calls it a stock search, but Tape received IND and CRYPTO results too (CO lines 134, 327, 340). Keel keeps only secType STK in USD on a US primary exchange (ETFs are STK at IB). Which primaryExch values come back for every US listing is untested.
- Telling an ETF from a stock (if ever needed): `stockType` from `reqContractDetails` (LOCK6-IB Q3). The board does not need it.

**The candles.** `reqHistoricalData` with the conId on SMART, duration "1 D", bar size "15 mins", TRADES, useRTH 0, keepUpToDate true (LOCK6-IB Q5). Documented. Untested: 15-minute bars at night (1-hour bars of the night were observed, fetched afterwards), keepUpToDate as a whole, whether it holds a market-data line and how it counts in pacing. Observed: SMART returns the day from 9:00 PM, the Early hour (8:00 to 9:00 PM) has never come from SMART; empty buckets come as flat bars without volume (LOCK6-IB Q5, from `md-hist.md` line 338). Keel's own rule here: a bar without volume is drawn as nothing, so a thin night shows empty intervals (board: PLD). Ask for bars when a stock is chosen or added, never while the highlight moves (pacing, LOCK6-IB Q5). Fallback if keepUpToDate fails: fetch once, build the forming bar from the quote, reload every 60 s (Tape's way, observed in use).

**The quote line.** `reqMktData` takes one market-data line per stream; `cancelMktData` ends the stream and frees its line (ML lines 13, 21). Lines are shared with TWS, at least 100 (IB-INTERFACES line 136). The lock streams only the shown symbol. When another symbol is chosen, Keel cancels the old stream unless something else of the app still uses it (Tape keeps one line per contract, shared by its owners, ML line 13). The list itself costs no line: its other symbols are not streamed.

**No live data for a symbol.** Unknown which of these comes: bars ending 15 minutes ago, 2188, 162, 354, 10089, or nothing (LOCK6-IB Q6). Delayed data is documented for quotes, not for bars. The lock draws what arrives and writes nothing about it (no status on the lock). The labelling question of LOCK6-REVIEW ("Delayed data must be marked, but the lock shows no status") still stands; it is not new here.

**No scanner, no market value.** The fixed list needs no `reqScannerSubscription` and no market-value filter, so the untested filter, its unsettled unit and the 50-row limit (LOCK6-IB Q1) no longer matter for this screen. The app never needs a market-value figure (IB gives none: LOCK6-IB Q2), and the screen shows none, in line with IB-FEATURES item 4.

**What else is untested:** whether a symbol found by the search but delisted later answers 200 for its bars (then Keel keeps it in the list and draws the empty chart; reasoning, not a source).

## 7. What the app stores, and what the mockup fakes

The app stores on this Mac, across locking, unlocking and launches: the user's own symbols (symbol, conId, name, primary exchange) and the symbol on the chart. The built-in list is part of the app; it changes only with an app update. In the mockup the list and the choice live in the lock's state and survive locking and unlocking (checked: section 8); there are no launches to test.

The mockup fakes: the symbol search (a fixed catalogue of 24 symbols inside the page, no network call, the answer after 400 ms); the candles (the mock data kit's 15-minute bars for the symbols it quotes, seeded walks for BRK B, LLY, PLD, V, WMT, which it does not quote); thin trading (PLD lacks some night bars); the quote (symbols the kit quotes follow its ticking quote, the five others stand still); the PIN (123456 unlocks, 000000 is wrong).

Catalogue (one can add): AMD, ARM, BAC, BRK B, COST, CRM, DIA, DIS, INTC, IWM, JPM, LLY, MRVL, MU, NFLX, ORCL, PFE, PLD, PLTR, QCOM, QQQ, SPY, UBER, V, WMT, XOM, minus the two in the list at start (AMD, SPY). Names and primary exchanges for kit symbols come from the kit; for the five others: Berkshire Hathaway Inc Class B (NYSE), Eli Lilly & Co (NYSE), Prologis Inc (NYSE), Visa Inc Class A (NYSE), Walmart Inc (NASDAQ). No company logos.

## 8. What was checked, on which evidence

All on the built board in headless Chrome at 1440 x 900 (local render), with `tools/kshot.js`. Console clean in every run. The audit's only clipped texts are three off-window texts of the redacted app window behind the lock (AVGO row); the reference board reports the same three.

- At rest, dark and light: pixel-identical to `ZZ-L6-Stock-0750`.
- Mouse: open, hover, choose AMZN; remove AMD by its control (menu stays, highlight on SPY); choose SPY, remove it (chart back to AMZN); both removed, the hint line shows; click outside closes.
- Keys only: Tab to the picker, Return opens, focus in the field, Down twice, Return; "app" then Return (AAPL); "brk.b" then Return (BRK B added and shown); a digit goes to the field, no PIN cell filled; "spy" only shown; "xyz" gives the none line; Esc clears, Esc closes; Command-Delete on SPY removes it, on TSLA does nothing; Command-Z puts SPY back; Tab closes and rings Touch ID; Shift-Tab back to the cells.
- Search with both kinds of rows ("mi"); add by a word of the name ("costco"); fill to 20 by typing 18 additions (no injected state); the long menu scrolls (29 rows, field stays at the top, the highlight scrolls into view); "q" when full: the line and two dimmed rows that Return and a click do not take; remove JPM by Command-Delete while full, JPM shows under Add at once, then QCOM can be added.
- Thin trading: PLD's empty night intervals.
- Lock and unlock: 123456 unlocks, Command-L locks again, the list and PLD on the chart kept. 000000 is wrong; five wrong ones start the 30-second wait; during the wait the picker opens and AAPL can be chosen, typed PINs are ignored. Touch ID unlocks by click and by keys.
- Contrast: light names and headers rgb(102,102,107) on the menu's near-white fill, about 5.3 : 1 (computed from computed styles). Dark uses the same inks the review measured (F5).

Not checked: VoiceOver or any screen reader; a real IB Gateway (nothing connected); the menu at other window sizes; Reduce Motion; the board on the canvas page itself (only the local render); input methods for non-Latin text.

## 9. Departures from the lead's design (repairs of details)

1. **Catalogue of 24, not about 12.** Filling the list to 20 by real typing needs 18 symbols to add, and the full state needs some left over to show dimmed.
2. **The field is the Cmd-K panel's field** (plain, a hairline under it), not the sidebar's glass search field: a glass control inside a glass menu breaks the rule "no glass on glass" (LIQUID-GLASS-RULES section 8).
3. **Command-Z puts back the last removed symbol.** The rules say a common destructive action is made undoable instead of confirmed (LIQUID-GLASS-RULES, Undo versus confirm). Without it the only way back was to type the symbol again.
4. **Command-Delete takes precedence over the field's own "delete to the start of the line"** while the menu is open. Delete and Option-Delete still edit the text.
5. **After removing the last row**, the highlight goes to the row before (there is no next row).
6. **"Searching…" has no group header**; the Add header appears with the answer.
7. **Accessibility structure:** the menu is a dialog with a combobox field and a listbox. A button inside an option is not valid ARIA; the real app should expose "Remove AMD from your list" as an accessibility custom action of the row as well as the visible control.
8. The build command was run without the trailing "." of the brief (kbuild read it as a second board and printed "missing").
9. The board file is 1250 KB; the build warns above 900 KB. The reference board is 1170 KB and gets the same warning.
10. **A double click on a remove control removes one symbol, not two** (verifier's repair). Before it, the next row slid up under the pointer after the first click, and the second click removed it too; Command-Z put back only the last one. Now the second click of a double click is ignored. Checked: a double click on AMD's control removes AMD only.

## 10. Open points only the owner can settle (the lead's default in brackets)

1. Which symbols ship as the built-in list. The nine of today were picked under the old one-trillion rule. [Keep the nine.]
2. How many symbols of one's own. [20.]
3. Whether Reset Keel (Forgot PIN?) clears the user's own symbols. Its text says it keeps "lists". [Keep them, with the other lists.]
4. When an app update drops a built-in symbol that is on the user's chart. [It moves into Added by You.]
