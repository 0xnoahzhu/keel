# Part palette (prefix `pal-`)
"Search or type an order" (Cmd-K): one panel that finds symbols, commands, pages and moments, and reads an order line through `KD.parseOrder`. Nothing is sent from it. Status: stage 2. Tests: `node kit/app/t_nav.js`.

## Fragments
| Include | Box | Surface |
|---|---|---|
| `<!-- @@PART:palette.field -->` | mode search: 160 to 420 wide, 36 high (Base: 240 x 28 in the toolbar) | glass (`tb-search`) inside `.tb`; give its wrapper `pointer-events: auto` |
| fragment `overlay` (via `@@OVERLAYS@@`) | popover id `palette`: 640 wide, at most 460 high; under the field when it is on screen, else at the top third | glass popover |

## Options
`mode`: `'search'` (placeholder and ⌘K hint) or `'address'` (shows "NVDA · Trade · Regular, closes 4:00 PM"; "Replaying Thu, Dec 3 · 10:30 AM ET" in the warning style).

## Groups in the panel
- Order (when `KD.parseOrder` gives a result): side, the summary, order and price (assumed price named: "limit at the ask 184.36"), time in force, trading hours (KD.TRADING_HOURS labels), the amount and its share of net liquidation, the loss at the stop, then each warning and block on its own line. Open Ticket (Return; `A.do.ticket`) and Review… (`A.do.review({draft})`, dimmed with `A.can.trade.why`). A blocked order shows no action.
- Symbols (`KD.search`): code, name, kind, Held; the selected row shows Chart, Options, Buy, Sell (index: dimmed with the reason). Return opens it on Trade.
- Commands: every enabled menu command whose title has all typed words (`KG.flat(KA.menus(A))`) with its shortcut; also dark, light, auto, lock, settings.
- Time: "@10:30", "10:30", "@thu", "@dec 1 10:30", "last tue", "yesterday": "Replay Tue, Dec 1 at 10:30 AM ET" with its session; a non-trading day names itself and offers the trading day before; "live" or "today" offers Back to Today.
- Pages: Portfolio, Trade, Charts, Notifications, a list by name (opens it on Trade), "nvda/options", "nvda/chart".
- Empty input: Recent (last five symbols and commands) and three example order lines. No result: "Nothing matches “xyz”. Try a symbol, a company name, or an order like buy nvda 100 @ 184."

## Keys and commands
Cmd-K (core's `search` / `find`: the part answers them and anchors the panel to the field); Up / Down move; Return runs the selected row; Esc closes (core). Click on the field opens it.

## What the shell provides
`palette: {mode}` in `KA.vals`; the field inside the toolbar's trailing end.

## IB rows
| Row | Where | State |
|---|---|---|
| 2.7 typed orders (KD.parseOrder: warnings and blocks, e.g. "An index cannot be traded. Trade its ETF or its options.") | Order card lines | any typed order |
| 2.3 Delayed | symbol rows carry the kind; delay shows where the symbol opens | |
Mock-only figures: none.

## Decisions
- Return on an order opens the ticket (the brief), not the review sheet (docs/FRIENDLY.md item 24 says review): Review… is one click on the card.
- The time grammar is the part's own (dates in November and December 2026 only); order text is never parsed here.
- The panel keeps no selection of its own beyond its row cursor; the typed text clears when a row runs.
