# Lock screen stocks: the list is edited in Settings

Board `Q-L6-List` (1440 x 900), built from `kit/app-snap/peek-lockset`. Written 2026-12-21. This replaces the first list design (the list edited inside the lock screen menu). That design stays on record in `r13/LOCK-LIST.md`, which is not changed.

## 1. The owner's words (2026-12-21)

- 06:55: "There is only one lock screen; it does not have to be chosen in the settings". There is one lock screen design. Settings offers no choice of design. This still holds.
- 07:46: "The stocks that can be chosen on the lock screen should be a fixed list that cannot be deleted; users can add symbols of their own. That is more flexible, because which companies are above one trillion in market value keeps changing". The stocks are a fixed list that cannot be removed, plus symbols the user adds.
- 09:07: "About the lock screen symbols: where do you think they fit better? The ones the user can add by hand". The owner asked where adding by hand should happen. The lead recommended choosing on the lock screen, and adding and removing in Settings while Keel is unlocked.
- About 09:12: "Put it in the settings". Put it in Settings. This board builds that.

## 2. The design as built

**One list, two places.** The new part `locklist` (`parts/locklist.js`, global `KLL`) holds the list:
- the seven built-in symbols (AAPL, AMZN, GOOGL, META, MSFT, NVDA, TSLA), which can never be removed. (The owner, 2026-12-24: "Built-in: just the seven big US stocks." Until then AVGO and TSM were built in as well; both can be added like any other symbol.);
- the user's own symbols, at most 20, in the order they were added. The mock starts with AMD and SPY.

The lock screen reads this list. Settings edits it.

**The lock screen only chooses.** The menu shows the seven, then a thin separator, then the user's own symbols. Each row has the symbol, the company name, and a tick on the one shown.
- The menu has no heading, search field, add rows, remove controls or hint text. The line "Market cap above $1 trillion" is gone.
- The keys and the mouse work as on the reference lock board (`ZZ-L6-Stock-0912`):
  - a click, or Space on the picker reached with Tab, opens the menu;
  - Up and Down move the highlight and wrap at the ends;
  - Return or a click chooses;
  - a letter jumps to the next symbol that starts with it, so typing only moves the highlight;
  - a digit closes the menu and goes to the PIN cells;
  - Esc closes the menu.
- Above 576 px the menu scrolls. When it opens, the shown row is scrolled into view. The highlighted row stays in view as it moves.
- If the shown symbol is removed in Settings, the lock screen shows NVDA.
- At rest (menu closed) the lock screen is pixel-identical to the reference.

**Settings > Privacy and Security > Lock Screen Stocks.** This is a new group below the lock controls (Unlock). It has:
- **Built-in**: the seven symbols as one muted line. A tooltip gives the company names. There is no control.
- **Added by You**: the list, in the style of macOS 27 System Settings' editable lists (Open at Login).
  - Each row shows the symbol (strong), the company name (muted) and the primary exchange (muted, right). Rows are 28 px high.
  - A click selects a row. Up and Down move the selection while the list has the keyboard.
  - The selection is grey. It turns to the accent colour while the list has the keyboard. On the grey selection the name and the exchange use the text ink (the muted ink measured 3.8:1 there).
- **Under the list**: a plus and a minus button (26 x 24, labelled "Add a symbol" and "Remove the selected symbol"), a hairline between them, and the count at the right end ("2 of 20").
- **Empty list**: "No symbols added yet" inside the list, and the minus is off.
- **Plus** opens a popover with its arrow on the button:
  - The search field has the keyboard. Its placeholder is "Symbol or company name".
  - Before typing, the popover says "Type a symbol or a company name." While the mock search runs (400 ms) it says "Searching…".
  - With no match it says: No US stock or ETF matches "xyz" (with curly quotes).
  - Each result shows the symbol, the name and the exchange. A result already in either list is dimmed, says "In the list", and cannot be chosen.
  - Up and Down move the highlight over the results that can be added. Return or a click adds. The popover then closes, and the new row is selected, has the keyboard and is scrolled into view, with the bar under it.
  - Esc closes only the popover and gives the keyboard back to the plus. A second Esc closes Settings.
- **At 20**: the plus is off, and one line under the list says "The list is full. Remove a symbol to add another." The plus's tooltip stays "Add a symbol": the line gives the reason, and a tooltip repeating it covered the line.
- **Removing**: the minus, Delete or Forward Delete removes the selected row at once, with no question. The selection moves to the row that takes its place, or to the row before it.
- **Undo**: Command-Z brings back the last removed symbol in its old place. Each add and each remove also leaves the Settings window's usual note, for example "AMD removed from Lock Screen Stocks." with Undo.
- **Muted line under the group**: "The lock screen can show any of these. Built-in stocks cannot be removed."
- **Connection lost** (Simulate > Lose Connection, ⇧⌘D): the plus is off, with the line "Connect to IB Gateway to add a symbol." Removing still works, because the list is stored on this Mac.

**What an added symbol does.** It appears at once in the lock screen menu after the separator. Choosing it there with Command-L shows its candles. It is still there after unlocking and locking again.

**The board** starts unlocked, with Settings open on Privacy and Security. Everything else is the prototype as of 09:29 (`tmp/locksettings/before/peek`). Before any change, the unchanged copy was built and was byte-identical to `ZZ-Peek-0912`.

## 3. States

| Where | State | What shows |
|---|---|---|
| Settings list | own symbols 1 to 19 | rows; plus on; minus on only with a row selected; "n of 20" |
| Settings list | none | "No symbols added yet"; minus off; "0 of 20" |
| Settings list | 20 | plus off; line "The list is full. Remove a symbol to add another." |
| Settings list | IB Gateway not connected | plus off; line "Connect to IB Gateway to add a symbol."; remove still works |
| Settings list | row selected, list has the keyboard | accent selection; Up, Down, Delete work |
| Settings list | row selected, keyboard elsewhere | grey selection; name and exchange in the text ink |
| Popover | empty field | "Type a symbol or a company name." |
| Popover | typing, no answer yet (400 ms) | "Searching…" |
| Popover | answer | up to 16 rows; rows already in the list are dimmed with "In the list" and cannot be chosen; one highlight on a row that can be added |
| Popover | no match | No US stock or ETF matches "xyz" |
| Popover | Esc | closes; the plus has the keyboard; Settings stays open |
| Lock menu | no own symbols | the seven only, no separator |
| Lock menu | own symbols | the seven, separator, own symbols; scrolls above 576 px |
| Lock screen | shown symbol removed in Settings | NVDA |

## 4. What comes from IB, and whether it was tested

Nothing was tried on a Gateway for this board. No Gateway was connected. The sources are `r13/LOCK-LIST.md` section 6 and `r13/LOCK6-IB.md`.

- **Finding a symbol**: `reqMatchingSymbols`. It is documented to return at most 16 results; the pattern is the start of a ticker, or a word of the company name for longer strings. That length is not documented: the mock matches a name word from two letters on, so for short text the real answer may be shorter. Untested. The answer carries the name and the primary exchange. IB drops a search sent while another is pending, so Keel asks once typing stops, at most once a second. Keel keeps only US stocks and ETFs (secType STK in USD on a US primary exchange). Which exchanges come back for every US listing is untested.
- **The candles of a chosen symbol**: `reqHistoricalData`, 15-minute bars, all hours. This is documented. 15-minute night bars and live updating are untested.
- **The quote line**: `reqMktData` for the shown symbol only.
- **No scanner and no market-value figure are needed.**
- **Stored by Keel**, not by IB: the user's own symbols (symbol, conId, name, exchange, order) and the chosen symbol. They are kept on this Mac, so removing works offline.
- **Faked by the mockup**:
  - the search: a catalogue of 35 symbols inside the page (the seven plus 28 that can be added, from `tmp/l6list/bars.json`), with no network call;
  - the 400 ms delay;
  - the candles of the 26: the mock data kit's bars, or seeded walks for BRK B, LLY, PLD, V and WMT;
  - the connection state (Simulate menu).

## 5. Choices added here (not in the lead's brief)

1. A new symbol is selected, has the keyboard, and is scrolled into view together with the bar and the footer. This keeps the plus in reach for the next add and shows the full line at 20.
2. After a remove, the selection moves to the next row, or the previous one at the end. This matches the first list design.
3. Adding also leaves a note with Undo, and Command-Z undoes an add too. Settings writes such a note for every change, so this follows that rule.
4. "Dimmed" means the muted ink (4.5:1 or better), not low opacity. The text stays readable; the symbol weight drops and "In the list" replaces the exchange.
5. Contrast (measured on 2x pictures):
   - In light, the muted text inside the group box measured 4.49:1, so this group uses the group-box ink (--muted-g, 5.1:1).
   - On the grey selection (keyboard elsewhere) the muted ink measured 3.8:1 dark and 4.2:1 light, so a selected row's name and exchange use the text ink there (8.3:1 and 11.6:1). Added by the verifier.
   - The popover is glass, and its secondary text uses --ink2 (5.1 to 5.4:1 dark, 5.1:1 light).
   - The disabled minus measures about 4:1 in light. That is allowed for a disabled control.
6. The popover field is the app's search field (`field search`), as in the Charts page's add popover. The first list design used the Command-K panel's plain field.
7. The list has a focus ring only while it has the keyboard and no row is selected (for example, when empty). With a row selected, the accent selection shows the focus, as in a macOS list.
8. The keys of the list, the field and the two buttons are handled on those elements, and stop there. The reason: the app's key router gave Up, Down and Return to the page behind the Settings window. In the frozen prototype, Up and Down also do not switch Settings panes; that is not caused by this change and was not repaired.
9. The popover is drawn by the part settings over its window (`ui.pop` id `locklist.add`). Like every popover, it closes on an outside click or Esc. If the form scrolls while it is open, it stays where it opened.
10. The lock menu keeps its old row height (24 px, the app's menu rows) and its largest height (576 px, clear of the time tag).
11. The built-in line is shown as text with names in a tooltip, and is not a list. This follows the brief: there is no control there.

## 6. Files (merged later three-way against `tmp/locksettings/before/`)

Every changed place carries the word `lockset`.

- **New files**:
  - `parts/locklist.js`, `locklist.html` (fragments `group` and `pop`), `locklist.css`, `locklist.ready`;
  - `tools/qshell-lockset.sh` (qshell.sh with the app folder `kit/app-snap/peek-lockset`; `qshell.sh` is unchanged);
  - `src/Q-L6-List.src.html` (a copy of the 09:29 `Q-Peek.src.html`; it changes the title and opens Settings at start).
- **Changed existing files**:
  - `parts/ORDER.txt` (`locklist` before `settings`). The comment on that line must not contain a part name: kbuild reads every word.
  - `parts/settings.html`: two include lines.
  - `parts/settings.js`: three places: the group in Privacy and Security, the memo's inputs, and the popover's values.
- **Generated lock parts** (`lock.html`, `lock.css`, `lock.js`): only from `tmp/locksettings/gen/l6gen.py` and then `tmp/locksettings/gen/l6stock.py`, which write into `kit/app-snap/peek-lockset/parts` only.
  - `l6stock.py` has a `lockset` section at its end. Its bars dump goes to `tmp/locksettings/gen/l6bars.json`.
  - Without that section, the two scripts reproduce the 09:29 lock parts byte for byte. With it, a second run gives the same files.
- **Build**:
  ```
  python3 tmp/locksettings/gen/l6gen.py && python3 tmp/locksettings/gen/l6stock.py && zsh tools/qshell-lockset.sh Q-L6-List
  ```
  The board is 1.58 MB. The candles of the 26 add about 0.12 MB; the unchanged prototype is already 1.46 MB.

## 7. Open points

- Whether the owner wants the built-in seven as one line of text, or as rows that cannot be removed (System Settings sometimes shows fixed rows dimmed).
- Whether the list should be reorderable by dragging. Rows are now in the order added, and the lock menu uses the same order.
- No macOS 27 System Settings picture was available to compare against. The list follows the rules in `LIQUID-GLASS-RULES.md` (add and remove buttons under the table, grouped form, title-case headers), not a screenshot.
- The search field has no visible label, only its placeholder and an accessible label. This is how search fields are drawn in Keel. The rules ask for a visible label on fields; search fields are the usual exception.
- Delayed data (no live subscription) for a chosen symbol on the lock screen is still unknown (LOCK6-IB Q6).
