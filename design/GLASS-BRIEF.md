# Keel · Liquid Glass round: the brief for every board

> **SUPERSEDED (2026-12-13).** This brief belongs to the earlier plan (nine boards by nine designers). The current plan is one shared app kit and seven shells: read `docs/APP-KIT-SPEC.md`, `kit/app/APP-KIT.md`, `docs/HOURS-SPEC.md`, `docs/LOCK-SPEC.md` and `docs/IB-INTERFACES.md` instead. Its trading-hours and market-strip wording is out of date (no futures, no US10Y, four trading-hours choices).


Keel is a native SwiftUI macOS trading client for Interactive Brokers (it talks only to IB Gateway). It is designed as interactive HTML mockups ("boards") on a design canvas. You are building ONE complete alternative design of the app as ONE interactive board, 1440 × 900: the macOS menu bar (24 px) and one window below it (1440 × 876). Your concept card (in your task message and in `docs/concepts/`) says which design is yours.

All paths are relative to `<design working tree>`.

**This is mockup work only.** You produce one HTML design board. Never compile or run native code (no swiftc, xcodebuild or xcrun, no opening apps), never touch `ref/app/`, no network. The app itself is not being developed yet.

## What the owner asked for (translated from Chinese)
"Open a new page, use the officially recommended style, use the features I need as distilled from our earlier conversations, and design several more sets. More creativity, and the way you operate it should be friendlier too. This time only Liquid Glass versions." Later: "also look at what data IB Gateway can provide; make full use of IB Gateway's capabilities."

Five things therefore decide whether your board is good, in this order:
1. **The features are all there** — `docs/FEATURE-SPEC.md` (the approved feature set, Chinese) plus `docs/IB-FEATURES.md` (the IB-powered additions for this round). Same features as every other board; only layout and interaction logic differ. Do not invent a new product.
2. **It is the officially recommended style** — Apple's macOS Liquid Glass design as it ships in macOS 27: the rules in `docs/LIQUID-GLASS-RULES.md`, the real look in `docs/MACOS27-MEASURED.md` and `ref/macos27/`, drawn with the shared kit (`kit/GLASS-KIT.md`). If it would not pass for a real macOS 27 app, it fails.
3. **It is friendly to operate** — `docs/FRIENDLY.md` is a checklist a reviewer will tick with real mouse and keyboard events.
4. **It is creative in the way the concept card says** — build the concept's organizing idea faithfully and completely; do not drift back to the familiar three-column layout.
5. **It really works** — every flow below works with real events in the real canvas runtime, with a clean console.

## Read before you start
| file | what it gives you |
|---|---|
| your concept card `docs/concepts/<file>.md` | the design you are building |
| `docs/FEATURE-SPEC.md` | every feature, in the owner's approved wording, and the shared rules |
| `docs/IB-FEATURES.md` | IB-backed data and actions to add this round, with API names and honest labels |
| `docs/LIQUID-GLASS-RULES.md` sections 1 to 10 and 16 | Apple's rules: layer model, window, toolbar, sidebar, inspector, navigation, content, menus, sheets, controls, and the do-not list (colour, type, motion, accessibility and friendly behaviour, sections 11 to 15, are already built into the kit guide and `docs/FRIENDLY.md`; read them when in doubt) |
| `ref/macos27/main-dark-active.png`, `main-light.png`, `crop-menu-submenu.png` (view them; index in `ref/macos27/INDEX.md`) and `docs/MACOS27-MEASURED.md` | what real macOS 27 looks like on this Mac: your board must look like it belongs next to these |
| `kit/GLASS-KIT.md` | the style kit: board anatomy, theme classes, glass classes, controls, tables, menus, sheets, icons, and `KG` (menu-bar model, shortcut matching, settings model, shared phrases) |
| `kit/DATA-KIT.md` | the data kit `KD`: all mock data, price series, depth, option chain, order maths |
| `kit/CHART-KIT.md` | the chart kit `KC` (candle geometry, overlays, non-overlapping labels, the Charts grid and lens, payoff, depth ladder, replay axis) and the UI helpers `KU` (dragging a price line, placing menus inside the window, forgiving price and quantity input, the Esc stack, the idle ticker). Use them: they are tested, and they keep the nine boards consistent |
| `docs/FRIENDLY.md` | the friendly-operation checklist |
| `docs/BUILD-RULES.md` | file format, the build step, kshot (screenshots and real input), self-review |
| `project/G-Kit.dc.html` (source `src/G-Kit.src.html`) | the reference board for the look and the shell: copy its menu bar, window, toolbar, sidebar, inspector, table, sheet, alert, Settings window and lock markup |
| `project/GK-Chart.dc.html` (source `src/GK-Chart.src.html`) | the reference board for charts and mechanics: a working chart with every overlay, a draggable order line, the grid with the lens |
| `docs/EXISTING-DESIGNS.md` | what already exists (so you do not rebuild one of them) |

For behaviour details of a feature you may read the logic of an existing board (`project/V-Columns.dc.html` is the most complete: chart interactions, replay, ticket, tables), but never copy an existing layout, and use the kits instead of its data, colours and chrome (those boards predate macOS 27).

## What must work on your board
Priority order; Trade and Portfolio must be the richest. "Works" means operable with real clicks and keys.
1. **Shell and navigation**: Portfolio is the launch state and shows all positions and working orders at a glance; Trade and Charts are reachable the way your concept defines, plus ⌘1 / ⌘2 / ⌘3. PAPER tag and account always visible. The **menu bar works** (`KG.menus` plus your concept's own View and Trade items): every command of your board is in it, its shortcuts work (`KG.match`), items that cannot act now are dimmed. Appearance: View › Appearance (Auto / Light / Dark; ⇧⌘L switches; the mock's Auto is dark) and Settings › General › Theme, never a toolbar button. The mock-only **Simulate** menu stands for System Settings and for events: the Liquid Glass level (Clear / Default / Tinted), Reduce Transparency, Increase Contrast, the inactive-window look and the connection.
2. **Trade**: the watchlist with the owner's lists (All and Held automatic; Mine, Macro, Semis, Index ETFs; plus the IB scanner lists), rows with last / change, right-click AND a visible "more" button, list management (rename, reorder, new, delete with undo). The chart: interval switch, hover read-out (time, O H L C, change, volume), visible-range high and low marks, session shading from IB hours, volume, moving averages, average-cost line, working-order lines, alert lines, the volume-at-price overlay; rising candles hollow and falling candles filled by default (View › Hollow Rising Candles). Day replay: timeline that collapses, step by day, calendar with per-day P&L, the "moment" card only while replaying, trading disabled while replaying, Back to Today. Order entry: B / S keys and visible Buy / Sell; entry, stop and target as draggable lines on the chart with numeric twins; quantity by shares / dollars / risk; order type, time in force and session; bracket; the IB extras from `docs/IB-FEATURES.md`; live impact numbers; Return opens the review sheet; after confirming, the order shows as Working and can be modified or cancelled.
3. **Portfolio**: the account numbers with explanations, tabs or equivalent for Positions / Orders / Filled / Cancelled, the positions table including the option position, working orders shown on their positions, row actions (Add, Reduce, Close, Options, plus right-click), column sorting with frozen order under the pointer, the column chooser, What-if.
4. **Charts**: a set of symbols as a grid that always fills its area, set switching (sets are the watchlist lists), the lens or your concept's focus mechanism, interval for all, crosshair sync, a pop-out entry point (File › Open Chart in New Window).
5. **Around a symbol**: market depth and time and sales, news headlines, the symbol info card (52-week range, average volume, dividend, shortable shares and fee, implied vs historical volatility, industry, hours), and the option chain entry (a reasonable chain panel with expiries, calls and puts, greeks, your positions marked, click bid / ask to build legs, payoff sketch).
6. **Around the app**: the notifications button with its badge, popover and the Alerts tab, and the Notifications reading page (⇧⌘N); the lost-connection flow (Simulate › Lose Connection, ⇧⌘D: prices marked Frozen in place, a persistent `banner` in the content with Reconnect, the toolbar status text changes; no toast); ⌘K (symbol search and typed orders that open the review sheet); **Settings** as the Settings window from Keel › Settings… (⌘,) built from `KG.SETTINGS` (never a toolbar button); **Lock** from Keel › Lock Keel (⌘L): no status information, the centred clock, "Unlock with Touch ID", and straight back in (the kit's `lock`); the shortcut cheat sheet (`?`, Help › Keyboard Shortcuts) from `KG.SHORTCUTS`.
If time forces a choice, cut depth inside item 6 before anything in items 1 to 3.

## Where the official style changes the feature specification's wording
`docs/FEATURE-SPEC.md` was approved before this round and describes one particular layout. The features all stay; these presentations change because Apple's macOS 27 guidance says so (the sticky note for the owner will say it too):
- "Lock and Settings at the right of the top bar" → not toolbar buttons: Keel › Settings… (⌘,) opens the Settings window; Keel › Lock Keel (⌘L) locks.
- The Theme setting (Auto / Light / Dark: View › Appearance, ⇧⌘L, Settings › General, ⌘K "dark" / "light") STAYS as the owner decided, with no toolbar button. (Apple advises against app-specific appearance settings; the owner's decision wins.)
- After reconnecting, "the notice turns green and disappears after 5 seconds" → the banner turns into a calm confirmation (how long it was down, what was caught up) that stays until dismissed or until the next action; the record stays in Notifications.
- "A notice at the top right that does not go away by itself" for a lost connection → a persistent `banner` at the top of the content plus Frozen marks plus the toolbar status text (it still never goes away by itself; it is just not a floating toast).
- "Undo for a few seconds" → Edit › Undo (⌘Z) plus an inline `note` with Undo that stays until the next action there.
- "⇧⌘W collapses the watchlist" → the standard View › Hide Sidebar (⌃⌘S), since ⇧⌘W means Close Window on the Mac.
- "Totals row at the bottom" of a table stays (it is content), but nothing critical may live ONLY at the bottom edge of the window: account totals are also in the header area.
- Settings paths such as "Settings › General › Market strip" are panes and rows of the Settings window (`KG.SETTINGS`).

## Style: the macOS 27 rules that boards most often break (the kit guide and the rules have the detail)
- Two layers: opaque content (tables, lists, chart plot, chain, forms, cards, pane backgrounds) and Liquid Glass for controls and navigation (toolbar groups, the edge-to-edge sidebar, the edge-to-edge inspector, menus, popovers, alerts, at most ONE small floating cluster over a chart). Never glass rows, cards, tiles or panes; never glass on glass; no glass buttons inside a sidebar, popover, sheet or menu.
- The toolbar has no background, border or divider. About three glass groups at most; a text button gets a group of its own; status text sits bare on the bar; exactly one prominent tinted action, trailing; search trailing; no settings button, checkboxes or switches in the toolbar.
- The sidebar is edge to edge (never an inset floating card). At rest content starts clear of the toolbar; when a pane scrolls, rows pass beneath the toolbar and the uniform toolbar backing appears (`tb-edge on`), with a pinned table header joining it as one block.
- Nothing important along the bottom edge of the window: no control docks, no account totals there.
- Sheets are opaque cards over a dimmed window (the order review); alerts only for what must be decided now (cancelling a live order); popovers are anchored with an arrow, one at a time, never for warnings. No toasts, nothing that dismisses itself: use `banner`, `note`, marks in place, the badge, the toolbar status text.
- Controls: small and medium rounded rectangles in dense areas, capsules only for large standout actions. One prominent accent action per view (Buy and Sell together count as the two allowed). Tint only for meaning; green and red only for Buy / Sell and rising / falling, always with a sign, arrow or label.
- Menus: no icons on items (macOS 27), shortcuts only in menu-bar menus, context menus short and without shortcuts.
- Type: Apple's text styles through the kit's `t-*` classes; numbers on opaque content or on the large glass (sidebar, inspector), 13 px or more, tabular, right aligned. Section headers in title case, never all capitals.
- Use the kit's classes and variables; add your own classes only for what the kit lacks, in the same visual language.

## Honest IB labelling
Every number and action must come from an IB Gateway API call, or from Keel's own computation or storage on top of IB data. Where a user might wonder, say it in the UI in a few words, using the shared phrases in `KG.TEXT` ("IB preview", "Keel watches this while it is open", "sent to IB as a price-conditioned order: works when Keel is closed", "computed by Keel from 1 y of IB daily bars", "needs the IB depth subscription"). Data that needs a paid subscription has a graceful not-subscribed state.

## Hand back (your final message)
1. The files: `src/G-<Name>.src.html`, `project/G-<Name>.dc.html`, any step files and tests.
2. The sticky-note text for the canvas in Simplified Chinese, plain text, about 18 to 26 lines, with exactly these parts: the name line (`<English name> · <Chinese name>`); `In one sentence:` the organizing idea; `Same as workflow-first:` one line; `Layout:` 3 to 5 bullets; `Changes in the interaction:` 5 to 7 bullets, each saying what is different and why it helps; `Friendlier:` 3 to 5 bullets; `IB Gateway abilities used:` 4 to 6 bullets with the API call names; `Try it:` a short click path. Use plain Chinese a trader would say; keep English for UI labels and API names; no emoji.
3. What you verified with kshot (name the screenshot files), what you could not verify, and every known defect or unfinished part, honestly.
