# The coordinator's answers to the plan's questions (2026-12-21)

**Q1.** The official TWS API source, version 1054.01, is in `reference/ib-api-1054.01/` (read `reference/README.md` and rule 3 of `RULES.md`). It ships no `.proto` files: take field numbers and types from the generated Java classes (`source/javaclient/com/ib/client/protobuf/`) or the Python `_pb2` modules. Minimum Gateway: the current Stable line, 10.50, with the server version the reference gives for it. This is the coordinator's default; the owner has been told.

**Q2.** The way an alert is ADDED changed on 2026-12-21 (the board Q-A-Add was turned down). Alerts are added in one New Alert window that shows every kind at once as a grid in groups, with three repeat choices (Only Once, Once a Day, Every Time) and a short note. The engine keeps the rules of `design/r13/ALERTS.md` for what happens after an alert sounds; its kinds are those of `ALERT-CONDITIONS.md` that IB data can supply. Until the owner decides otherwise: Only Once is the default; hours are Pre-market to After-hours; Every Time is limited by a quiet time of 5 minutes; a notification on a locked screen shows no symbol and no price; an index cannot carry an alert. Each of these is a setting, not a constant, and the table of kinds is data. The new specification (`design/r13/ALERTS2.md`) arrives later.

**Q3.** Decided by the owner: there is one lock screen (the candle chart with a stock picker, board `Q-L6-Stock`); the lock screen only chooses; the user's own symbols are added and removed in Settings (Privacy and Security) while unlocked. Nine built-in symbols cannot be removed (AAPL, AMZN, AVGO, GOOGL, META, MSFT, NVDA, TSLA, TSM). Up to 20 own symbols, kept in the order the user gives them. NVDA is shown first and is the fallback when the shown symbol is removed. No status information on the lock screen.

**Q4.** The order window has the 18 stock and 10 option order types of `ORDER-TYPES.md` and `ORDER-WINDOW-TYPES.md`, nothing more for now. Do not add a stop-and-target pair: no feature that the documents do not have. For offsets (Snap, Pegged, Trailing) take the sign convention from IB's documentation and the reference, and say in your report what you confirmed and where.

**Q5.** The market strip is read-only context with up to 8 symbols that the user chooses and orders (SPX, NDX, RUT, VIX at first); an index never has an order, an alert or a position. Settings opens from the Keel menu and with Command-comma only. Everything else as the documents have it.

## Added 2026-12-21, after the owner's instruction to build everything

- Adding an alert: `design/r13/ALERTS2.md` and the mockup part `alertwin` are the specification (the grid of every kind, the sentence with its values, Repeat with Only Once, Once a Day and Every Time, Hours, Note, the preview with its counts). Where ALERTS.md and ALERTS2.md differ, ALERTS2.md wins.
- Lock screen stocks: `design/r13/LOCK-SYMBOLS.md` and the mockup part `locklist`. The older `LOCK-LIST.md` (adding on the lock screen) was turned down.
- Trade page: the chevron at the right end of the replay bar hides and shows Book, News, Facts and Activity (View menu, Shift-Command-Y).
- Lists that the user orders are reordered by dragging (the market strip symbols; watchlist rows and sets where the mockup allows it). The menu and the keyboard stay as the alternative.
- The app starts on the simulated broker. A real connection does not exist in this run: the Connection pane of Settings is built as the mockup shows it, and its controls change settings only.
