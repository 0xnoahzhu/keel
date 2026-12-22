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

## Added 2026-12-21, answers to the questions in the reports of T02 to T04

- T02, regular hours when `liquidHours` is a full-day span: keep the inference as the fallback. In the IB block (T11) also ask for the schedule (historical data with `whatToShow` SCHEDULE) when the edges of the regular session cannot be read, and prefer it. List it as untested against a real Gateway.
- T02, the Early sessions and the Gateway version: `design/docs/HOURS-SPEC.md` wins over the mockup's data, as built.
- T03, the three wire questions (the scale of the REL percent offset, the sign of the TRAIL LIMIT offset for a sell, the SNAP MID offset): they belong to T10. Settle each from the official source in `reference/` where it is unambiguous; where it is not, encode it in one place as the documents read and list it as untested against a real Gateway. The simulated broker follows `design/r13/ORDER-WINDOW-TYPES.md`.
- T04, Bollinger bands: the population standard deviation (divide by N), the default. Alerts (T06), the alert preview and the chart all use it.
- T04, RSI: the smoothed form of `design/r13/ALERT-CONDITIONS.md`, as built. Alerts, the preview and the chart use the one function in `Indicators`, so that what the preview counts is what will sound.
- T04, chart patterns: keep the corrected predicates; the mockup's were mistakes.
- In general: where the mockup's script and a specification disagree on a rule or a formula, the specification wins and the report says so. Where they disagree on wording or layout, the mockup wins.
- Rule 15 also means: tests and snapshot mode do not appear in the Dock, do not take the keyboard focus and do not show a menu bar (activation policy `prohibited`, never activate the app).

## Added 2026-12-21, answers to the questions in the report of T05

- Realized P&L per position: do not use `PnLSingle.realizedPNL`, IB's own texts disagree about its period. Today's realized P&L of a position is the sum of the realized P&L in the commission reports of today's executions (by Keel's trade date); the account's figure comes from the account-level P&L subscription. `T20` fills the model that way and lists the point as untested against a real Gateway; the simulated broker does the same.
- Pin risk: keep it, with the thresholds as built. It is an addition to the mockup, so the interface shows it in the same place and style as the assignment warning, never as a second warning for the same contract.

## Added 2026-12-21, after the acceptance of T13

- Section 1.2 of the plan shows the broker protocol as it was first planned. What `T21` changes in it wins, and the code is the reference after that.
- Identity: quotes, books, prints, bars and greeks are kept by `Contract.id` everywhere above the broker, never by symbol.
- Ready-made English text in the domain and broker models (`timeLabel`, `label`, `longLabel`, `extraLabel`, `asOfLabel` and the like) is for logs, tests and the simulated data. View models and views build what the user reads from the raw value, through the localizer, in the user's language (rule 16). Text that comes from IB itself (headlines, articles, bulletins, error messages, company names) is shown as it is.
- T13, the scanners: six presets, as built.

## Added 2026-12-21, what the owner's paper Gateway answered

- `docs/dev/GATEWAY-FACTS.md` holds what a real paper Gateway answered. Read it for every milestone that touches hours, orders, previews, quotes, search, news, scanners, the account, the connection or the IB adapter (`T10`, `T11`, `T12`, `T15` to `T20`, `T22`, `A06`, `A07`, `A09`, `A11`). Where it differs from a design document, it wins. Only the coordinator talks to that Gateway: rule 13 stands, no session and no test opens a connection.
- `T10` and `T11`: prices, sizes and volumes are read as decimals, fractions included; `-1` with size 0 is "no quote"; error 165 is an empty scanner list; 2152 is a note. A preview waits for the answer with margins and joins the warning, the suggested size and a following 201 to it.
- `T12`: the mock gateway answers in the recorded forms: the hour strings, the two-step preview, the refusals 387, 10052, 10168 and 201, the metadata in front of headlines.
- `T20`: index quotes fall back to delayed data when 10168 or 354 comes, and are marked as delayed.

## Added 2026-12-22, from real orders on the paper account

- `docs/dev/GATEWAY-FACTS.md` has a new section, "Real orders". `T12` plays these sequences. `T20` follows them: it asks for all open orders every two or three seconds, because changes of other programs' orders are not pushed; it reads the finished orders when one leaves the list; it waits a moment (0.3 s) with a position that changes right after a fill, because it comes twice, without and with the commission; it reads a price field only when the type of the order uses it.
- The owner decided that a feature whose data the interface does not give is not built. The first case is `T23`: no record of cancelled orders of Keel's own. `A02`: the Cancelled tab has no day groups and no day filter; its sentence is "Cancelled orders come from IBKR and cover today only." `A04`: a replayed past day shows no cancelled orders. Where the prototype or an older document still shows earlier days, this wins.
- Older fills: the evening of 2026-12-22 shows whether IB gives the fills of the last seven days. Until the coordinator writes the answer here, the import of statements stays as it is and is not extended.
