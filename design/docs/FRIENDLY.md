# Friendly operation: the checklist every design must pass

The owner asked for interaction that is "friendlier". Apple's own behaviour guidance (feedback, undo, data entry, drag and drop, keyboard, pointer, help) is summarised in `docs/LIQUID-GLASS-RULES.md` section 15; this page turns it into concrete requirements for Keel. A reviewer will operate your board with real mouse and keyboard events and tick these off.

## A. Nothing is hidden
1. Every action reachable by right-click is also reachable from something visible: the menu bar acting on the selected row (always), and where the concept has room a "more" (ellipsis) button on the selected row, a toolbar item or buttons in the selected item's detail. Hover may reveal row buttons on the positions table (Add / Reduce / Close / Options, as approved), but hover is never the only way; watchlist rows carry no hover-revealed buttons (the owner's decision: right-click, or select and use the menu bar).
2. Every command is also in the menu bar (the real macOS menu bar at the top of the board, model in `KG.menus`), with its shortcut shown there; one cheat sheet lists all shortcuts (the `?` key or Help › Keyboard Shortcuts). The shortcut shown is the shortcut that works (`KG.match`).
3. Icon-only buttons have a tooltip (help tag) that appears on hover after a short delay, starts with a verb and describes the action; a tooltip is never the only place a meaning is shown.
4. Things that can be dragged show it: a grip on hover, an open-hand cursor, and a visible drop target while dragging. Whatever dragging does can also be done without dragging (a field, a stepper, or keyboard shortcuts such as ⌥↑/⌥↓ and ⌘←/⌘→; menu commands that only duplicate dragging—Move Up/Down/Left/Right—were removed [2026-12-22]).
5. Finance words get a one-line plain-language explanation on hover or behind a small info mark (excess liquidity, cushion, R multiple, expected move, beta-weighted delta).
6. Nothing important lives only at the bottom edge of the window: no controls and no critical numbers there (people park windows with that edge off screen). A bottom strip may carry a little secondary information about the content or the selection.

## B. Nothing is lost by accident
7. Esc always backs out exactly one level (menu → popover → ticket → selection) and never throws away typed work without saying so.
8. A half-filled order ticket survives switching symbol, page or view: it is kept as a draft with a visible "Draft" marker and one click to return or discard. Closing a touched draft posts a two-line bell capsule naming the contract [A169]; opening the order window obeys the clicked side, symbol, and contract while closing unchanged creates no draft and leaves any kept draft intact [A212]; replacing or clearing a touched draft or dropping a pending working-order change is undoable with ⌘Z [A181, A185, A210, A217].
9. Reversible actions take effect immediately, without a confirmation, and can be undone: Edit › Undo <the operation> (⌘Z; waiting for in-flight disk saves and running sequentially across all undoable areas [A206, A207]). Updated [2026-12-24, A124; A191]: inline Undo bars and persistent top-of-page notes were removed; Keel's own messages come out of the bell as a small self-dismissing capsule (using up to 400 pt of free width and dropping whole trailing phrases with zero ellipses; Settings posts no change notices), and Undo lives only in the Edit menu. Irreversible actions (send, modify or cancel a real order) ask once, in plain words, saying what will happen at IB ("Do not ask again today" suppresses confirmation only for plain single-order cancels on proven paths, never when a warning applies [A171]).
10. Clicking outside a popover or menu closes it without side effects and keeps what was done in it; clicking outside a sheet does nothing (sheets need an explicit choice).
11. Rows do not move under the pointer: while the pointer is over a sorted table, the order is frozen and only numbers update. Row buttons in Portfolio, Preview commands, and Bell/Order Book/Option Chain rows act on mouse-up by entity identity with a 0.6 s guard after non-user movement under a resting pointer (live prices never trigger it; activating clicks press nothing) [A166, A172, A182].

## C. It tells you what happened and what will happen
12. Every click gives feedback within 100 ms: pressed state, selection, or a progress mark.
13. Before sending: the review sheet says in one sentence what the order is, then IB's own preview numbers (margin before / change / after, commission range), then warnings that must be ticked. After sending: the result shows up in place, where it will stay: the order appears in the Orders table and on the chart with its state (Submitted → Working → Filled, in IB's own state names where they add something), the notifications button gets a badge, and the toolbar's status text names the latest event. Success is reported quietly; a fill or a rejection is reported clearly.
14. Errors say what happened, why, and what to do next, in plain language, next to the thing that caused them (an IB reject reason is quoted and translated: "IB rejected it: the stop is above the market for a sell stop. Move it below 184.35.").
15. Disabled controls explain why on hover and, where it matters, in visible text ("Replaying Dec 2: trading is off. Back to Today").
16. Data that is not live says so in place and persistently: Frozen (connection lost, since when; plus a persistent banner with Reconnect), Delayed 15 min (no subscription), Closed (session), "IB statement" (older fills), "computed by Keel".
17. Empty states say what belongs there and offer the first step; a search without results names the query.

## D. Easy to hit, easy to read
18. Click targets are at least 20 × 20 px and normally 28 px high (table and list rows, controls); small visual marks get an enlarged invisible hit area.
19. Body text 13 pt; nothing in the app sits below 11 pt (except drawings inside exported result cards), using one fixed Tape-derived scale with system font for words and Menlo for figures (`TEXT-SIZES.md`) [2026-12-25, A150]; numbers that matter (last price, P&L, quantities, prices in the ticket) at least 13 pt and never in muted grey.
20. Numbers are right aligned in tabular figures with consistent decimals; green and red are never the only signal (a + or − sign, an arrow or a label is always there too; rising candles are hollow, falling ones filled).
21. Text on glass stays readable over whatever is beneath; prices on the chart and in tables sit on the opaque content layer.

## E. Forgiving input
22. Price and quantity fields accept typing, arrow keys (↑ ↓ one tick, with Shift ten ticks), the scroll wheel when focused, and words: `bid`, `ask`, `mid`, `last`, `+0.5%`, `-1`. Invalid input is explained under the field as soon as it is entered, not blocked and not silently reverted; the button that proceeds is unavailable until the entry is valid, with the reason visible.
23. The quantity can be given as shares, dollars or dollars at risk, and switching between them converts the value instead of clearing it (IB's API takes whole shares only: a dollar amount is rounded down and says so).
24. Updated [2026-12-23, A60; 2026-12-25, A163]: ⌘K no longer parses typed orders or changes state; it searches symbols, pages, tabs, shortcuts, and every Settings row (in English and Simplified Chinese, and offline for places/settings) and only navigates.
25. Search matches code and company name, tolerates case, and shows what kind of thing each result is.
26. Fields are pre-filled with sensible defaults (the last quantity for this symbol, a limit at the current bid or ask); nothing has to be configured before the first order.

## F. Predictable
27. The same object looks and behaves the same everywhere (a working order is the same chip in the table, on the chart and in the notification; its menu is the same).
28. Selection is shared: the selected symbol is the same across views, so switching view never loses your place.
29. Standard macOS shortcuts keep their meaning (⌘F find, ⌘, settings, ⌘W close, ⌘Z undo and ⇧⌘Z redo, Esc and ⌘. cancel, Return the default button, Space quick look or play / pause where that is the convention; ⌘K is ours for "Search symbols, pages, settings" [2026-12-25, A163]). Settings open from the Keel menu, never from a toolbar button; the theme (Auto / Light / Dark) is in View › Appearance and Settings, never a toolbar button.
30. Transitions show where something came from and where it went (a popover grows from its button, a sheet appears centred over its dimmed window, a pane slides from its side), last 120 to 240 ms, and never block input.
