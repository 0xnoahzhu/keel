# Keel app kit (`KA`): one app, seven shells — specification

Keel is designed as interactive HTML mockups ("boards", 1440 x 900). This round shows SEVEN layouts of the same product (Harbor, Pencil, Sentence, Transport, Navigator, Start, Peek). They differ in the shell (where things live, how you move, where the order is written), never in what the product does. So everything that is the same is built ONCE, here, and each board is a thin shell around it:

- `kit/app/core.js` — global `KA`: the app state, the actions, the selectors, command and keyboard routing, the mock order engine. No markup.
- `kit/app/parts/<name>.{html,css,js}` — a PART: a piece of interface with its markup (one or more named fragments), its CSS and its view-model code. A board includes a fragment with one line.
- `kit/app/APP-KIT.md` — the guide for part and board builders (written by the core builder, kept current by every part builder: one section per part).

A fix in a part fixes all seven boards. A board never copies part markup.

Read with this: `docs/BUILD-RULES.md` (the board format and its hard limits: holes are dotted lookups only), `kit/GLASS-KIT-SPEC.md` (class names, the `KG` model), `kit/DATA-KIT.md` (the data kit `KD`, v1.1), `kit/CHART-KIT-SPEC.md` (`KC` geometry, `KU` helpers).

## 1. Build step (already implemented in `tools/kbuild.js`)
| Placeholder | Becomes |
|---|---|
| `/* @@KIT-CSS@@ */`, `<!-- @@KIT-ICONS@@ -->`, `/* @@KIT-JS@@ */` | the kits, as before |
| `/* @@APP-CSS@@ */` (after the kit CSS) | every `kit/app/parts/*.css` |
| `/* @@APP-JS@@ */` (after the kit JS, before `class Component`) | `kit/app/core.js` then every `kit/app/parts/*.js` |
| `<!-- @@PART:name -->` | fragment `main` of `kit/app/parts/name.html` |
| `<!-- @@PART:name.frag -->` | fragment `frag` of that part |
| `<!-- @@PART:name.frag as=alias -->` | the same with every `{{name.…}}` renamed to `{{alias.…}}` (a second instance). The alias may be dotted (`as=ticket.hours`): the fragment then reads a value kept inside another part's view-model |
| `/* @@PART-CSS:name@@ */`, `/* @@PART-JS:name@@ */` | one part's CSS or JS alone (for a board that does not use the app core, such as the lock and Trading hours study boards) |
| `<!-- @@OVERLAYS@@ -->` | the fragment `overlay` of every part that has one |

A part file holds fragments: `<!-- @@FRAG:main --> … <!-- @@/FRAG -->`. A fragment may itself contain `@@PART` includes, of its own part or of another one (nested up to six levels); an alias given to the outer include is carried into the inner ones. Part names are lower-case words without dashes (`portfolio`, `chart`). `node tools/kbuild.js --parts` lists parts, fragments and sizes. Order of parts: `kit/app/parts/ORDER.txt` (names separated by spaces or newlines), then alphabetical.

Rules for part markup:
- Every hole that reads the part's view-model starts with the part's name: `{{portfolio.rows}}`, `{{chart.paths.upBody}}`. Loop variables are free (`<sc-for list="{{portfolio.rows}}" as="r">` then `{{r.sym}}`). Nothing else may be read: a part never reads another part's values or the board's.
- A fragment is one element (or a run of sibling elements for `overlay`). It fills the box its parent gives it (`width:100%; height:100%` or flex child); it never positions itself in the window, except `overlay` fragments, which are children of the board root and use root coordinates (0..1440 x 0..900).
- CSS: every selector starts with `.keel` and uses a prefix of two to four letters owned by the part (`.keel .pf-…`), listed in the guide. Kit classes first (`tbl`, `tr`, `btn`, `field`, `seg`, `tag`, `pop`, `sheet` …); own classes only for what the kit lacks. Colours only through the kit's variables. No `!important`, no `:has`, no nesting.
- Size budget per part (source): html + css + js together at most the number given in section 6. Aim at about 70% of the budget. `kbuild` warns when a built board passes 900 KB.

## 2. A board
```html
<x-dc><helmet><style>
/* @@KIT-CSS@@ */
/* @@APP-CSS@@ */
/* the shell's own classes */
</style></helmet>
<div class="keel {{app.rootCls}}" data-root="1" style="width:1440px;height:900px" onPointerMove="{{app.poke}}" onMouseOver="{{app.over}}" onMouseOut="{{app.out}}" onContextMenu="{{app.noCtx}}">
<!-- @@KIT-ICONS@@ -->
<!-- @@PART:chrome.mbar -->
<div class="win"> … the shell: toolbar groups, sidebar, content, inspector; part fragments inside … </div>
<!-- @@OVERLAYS@@ -->
</div></x-dc>
<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":1440,"height":900},"light":{"editor":"boolean","default":false}}'>
/* @@KIT-JS@@ */
/* @@APP-JS@@ */
class Component extends DCLogic {
  state = KA.init({ nav: { page: 'portfolio' }, own: { /* the shell's private state */ } });
  componentDidMount() { KA.mount(this, { menus: () => ({ View: [...], Trade: [...] }), command: (A, id, arg) => false, key: (A, e) => false, esc: (A) => false }); }
  componentWillUnmount() { KA.unmount(this); }
  renderVals() {
    const A = KA.app(this); const st = A.st; const page = st.nav.page;
    return KA.vals(A, {
      portfolio: page === 'portfolio',                         // true = default options
      chart: page === 'trade' && { box: { w: 860, h: 368 } },  // an object = options for the part
      chartB: false,                                           // an alias of a part: { part: 'chart', id: 'B', box }
      ticket: !!st.draft,
    }, { /* the shell's own values, merged in at top level: */ shell: this.shellVals(A) });
  }
}
</script>
```
`KA.vals(A, parts, extra)` returns `{ app, chrome, <part or alias>: view-model … , ...extra }`. A part that is not asked for (`false`) is not computed and its name maps to `KA.NONE` (an empty frozen object), so guard its fragment with an `sc-if` of your own. `app` holds the root handlers and `rootCls`.

## 3. `KA` core
### 3.1 The app object: `const A = KA.app(cmp)` (cheap; call it once per `renderVals()` and in handlers)
| | |
|---|---|
| `A.st` | the state (read only) |
| `A.put(slice, patch)` | shallow-merge `patch` into `st[slice]`; `patch` may be a function of the current slice. A part writes ONLY its own slice this way |
| `A.do.<action>(…)` | every change that concerns more than one part (section 3.3) |
| `A.cmd(id, arg)` | run a command by id (menu ids of `KG.menus`, plus part commands) |
| `A.tick` | price tick counter |
| `A.moment` | `{ day, minute, live }`: what the window shows. `live` is false while replaying |
| `A.q(sym)` | the quote for the moment: `KD.quote(sym, tick)` live; frozen at the tick of the loss while disconnected (`q.frozen = true`); from `KD.px` while replaying |
| `A.can` | gates with their reason: `A.can.trade → { ok, why }` (false while replaying, disconnected, view-only or locked); every Buy / Sell / Review / Modify / Cancel control uses it and shows `why` as its help tag |
| `A.pt(e)` | pointer position in board pixels (`KU.pt` with the root) |
| `A.drag(e, handlers)` | `KU.drag` with the root set |
| `A.after(key, ms, fn)` | a one-shot timeout owned by core (same key replaces; all cleared on unmount). The ONLY way a part delays something |
| `A.memo(key, deps, fn)` | cache `fn()` per key until an element of `deps` changes (`===`): use it for bars, frames, chains, sorted tables |
| `A.T` | `KG.TEXT` (the shared phrases) |
| `A.own`, `A.putOwn(patch)` | the board's private slice |

### 3.2 State (`KA.init(overrides)`; overrides are merged one level deep)
```
tick      0
nav       { page: 'portfolio'|'trade'|'charts'|'notifications', sym: 'NVDA', view: 'chart'|'options', back: [], fwd: [] }
sel       null | { kind: 'position'|'order'|'fill'|'alert'|'tile'|'symbol', id }      what an inspector shows
ui        { menu, ctx, pop, sheet, alert, aux, tip, note }                             one of each at most (3.5)
book      { orders: [...], fills: [...today's], cancelled: [...today's], seq }          KD's data plus what happened in this session
draft     null | Draft                                                                the order being written (3.4)
parked    { [sym]: Draft }                                                            drafts left behind (Resume / Discard)
review    null | Review                                                               the review sheet's state (3.4)
conn      { up: true, lostAt, lostTick, restoredAt, tries, viewOnly: false }
prefs     KG.settingsDefaults() + appearance flags { theme: 'auto'|'light'|'dark', glass, reduced, contrast, borders, inactive, udSwap, hollow, motionOff }
lists     { items: [{ id, name, auto, syms, scanner }], sel: 'mine', hidden: [] }       watchlist lists = Charts sets (one object)
alerts    [...]            notifs  { items: [...], tab, filter, sel }
replay    { on: false, day: 0, minute: 832, collapsed: false }
lock      { on: false, … }                                                             (the lock part's slice)
undo      { last: null | { id, label } }
own       {}                                                                           the board's
<part>    whatever that part's init() returns
```
Parts read core slices freely but change them only through actions.

### 3.3 Actions (`A.do.*`). The complete cross-part vocabulary; a part that needs another one asks for it to be added here
Navigation and selection: `go(page)`, `symbol(sym, { page, view })` (selects the symbol everywhere; parks an open draft of another symbol), `back()`, `forward()`, `select(kind, id)`, `unselect()`.
Orders (nothing here sends anything without the review sheet):
- `ticket({ sym, side, qty, type, entry, stop, target, hours, from })` opens or retargets the draft; `draft(patch)` edits it; `closeTicket()` (asks nothing: the draft is parked when it has content, else dropped); `resume(sym)`, `discard(sym)`.
- `review(spec)` opens the review sheet. `spec`: `{ kind: 'new', draft }` (default: the current draft) | `{ kind: 'modify', orderId, patch }` | `{ kind: 'close', positionId, qty }` | `{ kind: 'combo', legs, net, … }` | `{ kind: 'exercise', positionId, action }`. `confirm()` and `cancelReview()` belong to the review part.
- `askCancel(orderId)` (the alert; then the cancel life-cycle), `askCancelAll()`.
- `pending(orderId, patch | null)` a dragged or typed change on a working order that is not sent yet (shown as "→ 176.50 · Modify…"); null drops it.
Alerts and lists: `alertAt(sym, px)`, `toggleAlert(id)`, `deleteAlert(id)`; `listAdd(listId, sym)`, `listRemove(listId, sym)`, `listRename(id, name)`, `listMove(id, dir)`, `listNew(name)`, `listDelete(id)`, `listSelect(id)`. Each list change pushes an Undo.
Notifications and connection: `markRead(id | 'all')`, `openNotif(id)` (goes where the notification points), `handled(id)`, `lose()`, `reconnect()`.
Time: `replay(day, minute)`, `live()`, `stepDay(dir)`.
Overlays: `menu(id, x)`, `ctx(e, items, opts)`, `pop(id, anchor, arg)`, `sheet(id, arg)`, `alert(spec)`, `aux(id, arg)`, `close(kind)`, `tip(text, anchor)`, `note({ where, text, undo: { label, run } })`.
App: `pref(key, value)`, `settings(pane)`, `lock()`, `unlock()`, `undo()`, `redo()`, `reset()`.

### 3.4 Orders: one model for every board
**Draft** (stock or ETF order; exactly the shape `KD.ticket(draft)` takes, plus bookkeeping):
`{ id, sym, side: 'BUY'|'SELL', type, qtyMode: 'shares'|'usd'|'risk', qty, usd, risk, entry, stop, target, bracket, tif, gtd, hours: 'regular'|'extended'|'early'|'earlyDay', trail, algo, priority, conditions, cancelIf, adjust, trigger, goodAfter, iceberg, note, closes, from, touched }`.
Whoever shows a draft (ticket form, chart lines, a sentence, a table cell) reads `st.draft` and writes with `A.do.draft(patch)`; derived numbers always come from `KA.ticketOf(A)` (= `KD.ticket(draft, tick)` memoised, plus `hoursCheck`), never from a part's own arithmetic. Option combos use `{ kind: 'combo', sym, legs, net, tif }` and `KD.strategyStats`.
**Working order** (`st.book.orders[i]`): KD's order plus `{ status, pending, cancelling, sentTick, source: 'keel'|'other' }`. `KA.orderView(A, order)` gives every part the same words: `{ title, detail, chip, hoursMark, state, stateNote, distanceText, sentence, lineLabel, can: { modify, cancel }, why }`.
**Review** (`st.review`): `{ kind, order, sentence, before, preview: null | {…KD.whatIf}, previewState: 'asking'|'ok'|'refused', refusal: null | { code, text, fixes: [{ label, patch }] }, warnings: [{ id, text, mustTick, ticked }], armed: false, state: 'open'|'sending' }`. Core runs it: the IB preview arrives about 0.4 s after opening; Confirm arms 0.6 s after the sheet appears and only when every `mustTick` is ticked and the preview is not refused; Return confirms, Esc cancels. An Early + Day order gets the refusal 10378 with two fixes (HOURS-SPEC 2.5).
**The mock engine** (`KA.engine`, run on every tick and after every action; deterministic): Sending → (1 tick) → Working, or → Filled when it is a market order or a limit through the market, or → Rejected for the one scripted case; Cancel requested → (1 tick) → Cancelled; a fill adds a fill row (today, `source: 'ib'`), changes the position, adds a notification and an inline note where the order was. Orders are never undoable; list, alert and settings changes are.

### 3.5 Overlays, Esc, tooltips, notes
- `ui.menu` (a menu-bar menu), `ui.ctx` (the one generic context menu: `items: [{ id, label, run, off, why, danger, sep, chk }]`, no icons, no shortcuts), `ui.alert` (the one generic alert: `{ title, text, buttons: [{ label, role: 'cancel'|'default'|'danger', run }], suppress }`), `ui.tip`: all four are drawn by the `chrome` part for everybody.
- `ui.pop = { id, anchor: {x,y,w,h}, arg }`: a popover owned by the part that knows `id`. That part's `overlay` fragment draws it when `st.ui.pop.id` is its own, placed with `KA.place(A, size, opts)` (wraps `KU.place`; returns `{ style, arrow, origin }`). `ui.sheet = { id, arg }` and `ui.aux = { id, arg }` (auxiliary windows: Settings, a popped-out chart set) work the same way.
- A click outside closes menus, context menus and popovers (core listens on the document). Sheets and alerts close only by their buttons or Esc.
- **Esc backs out exactly one level** (`KA.esc(A)`): tip → menu / ctx → pop → alert → sheet (review: Cancel) → aux → then each part's `esc(A)` in ORDER (ticket: close and park; chart: leave the tool, unpin the bar; grid: unpin the lens …) → the board's `esc` → clear the selection.
- Tooltips ("help tags"): any element with `data-tip="…"`; core shows the tip after 600 ms of hovering (root `onMouseOver` / `onMouseOut`) and hides it on any press.
- Inline notes instead of toasts: `A.do.note({ where: 'portfolio', text, undo })`; a part shows `KA.note(A, 'portfolio')` (`{ on, text, undoLabel, undo, dismiss }`) in its own area with the kit's `note` row. The note stays until the next action in that area or until dismissed. Edit › Undo runs the same undo.

### 3.6 Commands and keys
`KA.mount(cmp, hooks)` registers ONE document `keydown` listener and the ticker. Order for a key: locked → the lock part only; otherwise `KG.match(e, menus)` → `KA.command`; Esc → `KA.esc`; other keys → the board's `key` hook → each visible part's `key(A, e)` → nothing.
`KA.command(A, id, arg)`: the board's `command` hook first (return true = handled), then each part's `cmd(A, id, arg)`, then core's defaults for every id in `KG.menus` (pages, sidebar, inspector, appearance, Simulate items, lock, settings, undo, replay days, reconnect …). The menu-bar state object for `KG.menus(state, extra)` comes from `KA.menuState(A)`; a board adds or replaces menu items through `hooks.menus()`.
Parts name their commands `part.verb` (`chart.measure`, `portfolio.columns`) and list them in the guide.

### 3.7 Parts API
```js
KA.part('portfolio', {
  init() { return { tab: 'positions', sort: null, … }; },   // the part's slice (optional)
  vals(A, opts) { … return { … }; },                          // the view-model its fragments read
  cmd(A, id, arg) { … return true | false; },                 // optional
  key(A, e) { … return true | false; },                       // optional: only called while the part was computed in the last render
  esc(A) { … return true | false; },                          // optional
});
```
- Handlers are functions inside the view-model (`row.pick`, `head.sort`), created in `vals()`.
- `opts.id` distinguishes instances (`chart` with `id: 'B'` keeps its state under `st.chart.B`); a part that supports instances says so in the guide.
- A part must render correctly at any size from its minimum to its maximum (stated in section 6) and in both themes; it must stay idle when nothing moves (no timers of its own).
- Widgets: a part may also be a plain module that registers nothing with `KA.part` and is hosted by other parts. Its module exposes `vals(host)`; the host part calls it inside its own `vals()` and includes the widget's fragment with a dotted alias. Two exist: `hours` (module `KHR`, the Trading hours control: `hours: KHR.vals({ order, moment, set, wide, menuOpen, openMenu, closeMenu })` and `<!-- @@PART:hours.main as=ticket.hours -->`) and the lock screen's `KLK`, which also registers itself as the part `lock`.
- Honest labels: every figure names its source where a trader could wonder (`A.T`), and every capability follows `docs/IB-INTERFACES.md` section 2 ("User sees", "must not promise").

## 4. Rules every part follows (from the owner's decisions)
1. Stocks, ETFs and their options only. Indices are read-only context.
2. Nothing sends, changes or cancels an order in one step: always `A.do.review(…)` or `A.do.askCancel(…)`.
3. Disabled never means hidden: an unavailable control stays visible, dimmed, with its reason as help tag and, where it matters, as a visible line.
4. No toasts, no self-dismissing messages, nothing important at the bottom edge. Results appear where the user was looking (inline `note`), with Undo where undoing is possible.
5. Never colour alone: sign, arrow or word accompany green and red; rising candles hollow.
6. Trading hours follow `docs/HOURS-SPEC.md` (five session names, four order choices in the owner's order, the coverage bar, inert-with-reason, never switched silently).
7. English UI copy, sentence case for sentences, title case for commands, no emoji, 12-hour times with "ET", the real minus sign, tabular figures.
8. Watchlist rows have no hover buttons (context menu and keys); position rows reveal Add / Reduce / Close / Options on hover; the tab labels are "Filled" and "Orders".
9. PAPER / LIVE and the account are always visible in the shell; no always-on connection indicator (a lost connection is the banner, the bell and "Frozen" marks).

## 5. Tests and the demo board
- `kit/app/t_core.js` (node): loads the kits and core, then: initial state well formed; every action leaves the state well formed (a property-style run of 2,000 random action sequences with a seeded generator: no exception, no NaN, no order both working and cancelled, positions consistent with fills); the review rules (arming, ticks, refusal, Return / Esc); the engine's transitions; Esc order; command routing for every id of `KG.flat(menus)`; undo.
- Each part adds `kit/app/t_<part>.js` for its pure logic.
- `src/ZZ-Core.src.html`: a plain board proving core in the real runtime with real input (kshot): menu bar, context menu, alert, popover placement, tooltip, note with Undo, a draft opened / parked / resumed, a review confirmed with the keyboard, a cancel, the banner, replay on and off, lock, theme and Simulate items.

## 6. The parts (owner in brackets; budget = html + css + js source)
| Part | Fragments | What it is | Budget |
|---|---|---|---|
| `chrome` [core] | `mbar`, `banner`, `note`, `overlay` | menu bar and its menus; the connection banner; the inline note row; context menu, alert, tooltip | 26 KB |
| `strip` [core] | `main` | the market strip (SPX, NDX, RUT, VIX; ETF stand-ins outside regular hours) | 6 KB |
| `watchlist` [nav] | `main`, `overlay` | list sections with rows, Add Symbol, sorting, context menu, list management sheet | 30 KB |
| `palette` [nav] | `field`, `overlay` | the search field and the Cmd-K panel: symbols, commands, typed orders with the parse preview | 22 KB |
| `inspector` [nav] | `main` | what is selected: a position, an order, a fill, a symbol, an account tile; the parked-draft row; This Moment while replaying | 26 KB |
| `account` [portfolio] | `tiles`, `detail`, `overlay` | the account figures, their explanations, margin outlook, What If | 26 KB |
| `portfolio` [portfolio] | `main`, `overlay` | Positions / Orders / Filled / Cancelled with all table behaviour; the column chooser | 48 KB |
| `chart` [chart] | `head`, `main`, `overlay` | quote header; the chart with tools, lines, read-out, sessions | 52 KB |
| `timeline` [chart] | `main`, `overlay` | the day-replay timeline and its calendar | 20 KB |
| `grid` [grid] | `main`, `overlay` | the Charts page (1 to 16 tiles, Lens, Sync, Arrange, Pop Out) | 30 KB |
| `detail` [grid] | `main` | Book (depth, time and sales), News, Facts, Activity | 30 KB |
| `ticket` [ticket] | `main`, `overlay` | the order form (it hosts the `hours` widget), More from IB | 44 KB |
| `hours` [done] | `main`, `button`, `menu`, `bar` | widget: the Trading hours control (four choices, coverage bars, inert reasons, status sentence); list form, pop-up form, its menu, and the read-only bar for the review sheet | 16 KB |
| `review` [ticket] | `overlay` | the review sheet in all its kinds | 20 KB |
| `options` [options] | `main`, `builder`, `overlay` | the chain, the strategy builder, payoff and figures, exercise | 48 KB |
| `notifications` [notif] | `page`, `overlay` | the bell popover and the reading page | 34 KB |
| `settings` [notif] | `overlay` | the Settings window, Keyboard Shortcuts, About | 30 KB |
| `lock` [done] | `overlay`, `sil` | the lock screen (six designs behind one behaviour; `prefs.lockDesign`) | 40 KB |

## Changes made while building the core
Written by the builder of `kit/app/core.js`. Public names of the contract are unchanged; this lists what was added, decided where the contract is silent, or done differently. The guide (`kit/app/APP-KIT.md`) is the full reference.

**Done differently**
- Core is two files: `kit/app/core.js` (state, actions, selectors, engine; 64 KB limit) and `kit/app/parts/chrome.js`, which holds the routing half (`KA.menuState`, `KA.menus`, `KA.command`, `KA.key`, `KA.esc`, `KA.place`, `KA.note`) and the overlay actions `menu`, `ctx`, `pop`, `sheet`, `alert`, `aux`, `close`, `tip`, `note`. A test of a part loads both.
- The state core last wrote is authoritative (`A.st`); `cmp.state` is a mirror that React updates later (`setState` is asynchronous in the runtime). A board must not `setState` a slice of the app state; keys of its own are left alone.
- `A.put` is sealed for core's slices except `own`, `lock` (not `on`, `held`), `notifs.tab/filter/sel`, `replay.collapsed`. `ui` is written only by its actions (section 3.1: a part writes only its own slice with `A.put`).
- `KA.note` returns `{on, text, cls, err, warn, canUndo, undoLabel, undo, dismiss}`; `ui.note` is a map per area, so each part shows only its own (`<!-- @@PART:chrome.note as=<part> -->` reads `{{<part>.note.…}}`).
- `KA.place` returns `{x, y, side, arrow, origin, style, arrowCls, arrowStyle}`.
- Esc ladder: one rung added between the aux window and the parts: a text field in focus only loses focus.
- Key order: Cmd-L first; an open menu or alert takes the keys before menu shortcuts; Return on the review confirms; while a sheet is open the remaining keys go to the part that owns the sheet.
- Trading-hours words come only from `KD.TRADING_HOURS`, `KD.hoursCheck`, `KD.hoursStatus`, `KD.coverage`; `KG.TEXT.hours` and `KG.TEXT.hoursWhy` are not used.
- While locked the menu bar is Keel (Lock Keel, Quit Keel) as `docs/LOCK-SPEC.md` says, plus the mock-only Simulate menu; no alert, sheet, popover or menu command opens over the cover. System commands (Hide, Quit, Close, Minimize, Zoom, Full Screen, Help) are drawn enabled and do nothing.
- The connection banner says "Working orders stay live at IBKR." (the brief's words, not `KG.TEXT.ordersStay`).
- Context-menu items may have one level of `sub`, a `head`, and may name a menu command `id` instead of `run`. One event raises one menu: the innermost element's.
- No functions are kept in the state for what core creates (alert buttons carry `act`); a part may pass `run` functions in alert buttons, context-menu items and notes.

**Added**
- Actions: `reviewTick(id, on)`, `reviewFix(i)`, `answer(i)`, `viewOnly(on)`, `whatIf(p)`, `listHide(id, hide)`, `clearOrder(id)`, `dismissNotif(id)`, `unlock()`. Extra arguments: `alertAt(sym, px, id)` moves alert `id`; `handled(id, on)`; `markRead(id | 'all', on)`; `undo(id)`; `listNew(name, {syms, scanner})`; `close('banner')`; `settings(pane, focus)`; `pending(orderId, patch | null)`; `review({draft})` for a one-off order.
- Slices and fields: `whatIf {on, move, iv, days}`, `lock.held` (an alert waiting under the cover), `conn.back`, `conn.nid`, `undo.redo`, `book.seq`, `prefs.hold`; a part named like a core slice keeps its state at `st.<name>Ui`.
- `KA.ticketOf` adds `{positionAfter, buyingPowerAfter, hoursCheck, inert, blocks, estimate, canReview, sentence}`; `KA.orderView` adds `{distancePct, hoursText, pendingText}`; the review adds `{changes, cancels, problems, realized, stats, patch, draftId, orderId, positionId, held, why, waited}`.
- Hooks: `keepDraft(A, page)`. Test clock: `KA.step(A, n)`, `KA.advance(A, ms)`; `KA_SEED=<n> node kit/app/t_core.js` replays one random sequence.
- Simulate menu: Read-Only API (View Only), Hold Prices, Next Price Tick, Red Up Green Down (through `hooks.menus` of core itself).
- CSS class `cr-why`: the wrapper that carries the help tag of a dimmed control.

**Decided where the contract is silent**
- Sizes are counted as kbuild counts them (characters / 1024).
- New ids: orders `k<n>`, fills `x<n>`, cancelled `y<n>`, alerts `z<n>`, notifications `m<n>`, drafts `d<n>`, lists `l<n>` (KD's own ids use other letters).
- A close is a limit at the bid (ask for a short) of the moment and can stay Working; a second close of the same position is refused with a note while the first works; a modify is not listed under Cancelled; a partial fill happens when the quantity is 500 or more.
- Redo replays the last undone action only; a part's note is redoable only when it passes `undo.redo`. Orders are never undoable; a discarded draft is.
- While replaying: orders and fills as of that moment; account figures that cannot be known are null.
- Opening a menu-bar menu, a sheet, an alert or an aux window closes the popover; a context menu raised inside a popover leaves it open. A press on a scrim does nothing.
- Commands whose part is missing still set `ui.pop` / `ui.sheet` / `ui.aux` (ids in the guide, section 9), so every board can stub or draw them.
- The strip's cells come from `prefs.stripSyms`; a click opens any cell on Trade (an index opens read-only: no draft); `prefs.stripMini` adds day charts.
- The ticker does not run until the pointer first moves, stops 30 s after the last movement, and is paused by Simulate › Hold Prices.

**Changed after the attack round** (two testers attacked the core; each item has a test in the section "findings" of `kit/app/t_core.js`)
- `ui` is sealed from `A.put` (a malformed `ui.alert` written that way took the menu bar and the keys down): every `ui` field is written by its action. `chrome.js` now also holds `pop`, `sheet`, `aux`, `close` (core.js is at its 64 KB limit).
- Drafts: an untouched draft follows the quote at every tick (its entry, and the stop and target of the settings), in `KA.ticketOf` and the review too. A number field takes a number or the typed text; `null`, `0` or `''` clears it and `KD.ticket` says what is missing; other nonsense is dropped. With "Attach a stop and a target" on, a fresh draft gets its stop and target from `prefs.bracketStop` / `prefs.bracketTarget`; `bracket: true` without a stop or a target takes them the same way. An edit under the draft's open review closes the review with a note.
- Close and short sale: a close quantity is a whole number from 1 (no quantity: the whole position). The must-tick warning `short` counts the other working orders on the same side of the position (stop, target, earlier closes), so two partial closes, a second sell, or a partial close next to a full-size stop cannot oversell silently. Confirm does not send a close or exercise whose position changed under the open sheet.
- Modify: `stop` on a stop order is its price (`px`); the time-in-force and GTD rules of HOURS-SPEC 2.4 land in `problems` and the sheet never arms; a new quantity on a bracket's entry resizes its waiting stop and target.
- Engine: an order whose trading hours do not cover the session of now waits (Working, `stateNote` = `KD.hoursStatus`, review warning `session`). A combination fills when its limit is through the market's net and stays Working at it; the fill adds one fill row per traded leg and an option position per leg; a net more than 10% from the market's gets the warning `net`. An order cancelled after a partial fill reads "Cancelled" with "210 of 700 filled". A bracket child released while its cancel is pending keeps `PendingCancel`.
- Section 3.4 says `preview` is `KD.whatIf`. For an option close and a combination it is `{estimate: true, commissionMin, commissionMax, …}` per contract instead, without margin figures (`KD.whatIf` prices a stock order).
- A combination's legs need `price`; `net` is in dollars for the whole combination (the unit of `KD.strategyStats`); the order has `qty` 1, `mid` (the market's net) and `label`. Core's own extra warnings are `note-<i>` (they were `combo-<i>`).
- Undo: a setting changed by a menu command is undoable like `A.do.pref` (also `hollow`, `udSwap`); undoing Mark as Handled restores the notification exactly. Cancel Order on an order that filled meanwhile leaves a note.
- `KA.menuState(A).undoLabel` / `redoLabel` are `''` when there is nothing; `KA.vals().app` is `{rootCls, poke, over, out, noCtx, locked}` (no `down`).
- Runtime: what `hooks.menus` adds works from the first key press. A popover's own button closes it: a press on the element that opened it is not a press outside, and `pop` toggles on the same id from the same element. A help tag disappears with its element or when its `data-tip` changes. The banner's "down for" is the difference of the two clock times it shows. A draft's hours line is for now, never for the replayed moment.
- A part's `cmd`, `key` or `esc` hook that throws is reported on the console (`KA: part <name> esc failed`) and passed over, as a failing `vals` already was: one part's fault no longer stops Esc, the keys or a command for the parts after it.
- Left to the data kit: `KD.describeOrder` says "Early session (until 9:00 PM ET)" on a Friday, when HOURS-SPEC has no Early session. Core adds the warning `session` with the sentence of `KD.hoursStatus` and lets the order wait.

**Found in the runtime (for every board)**
- `<use href="{{…}}">` does not work: one fixed icon per `sc-if`. Every board needs `body { margin: 0; }`.
- A fragment included with an alias that begins with its own part's name must not include further fragments of that part (kbuild renames the alias twice).
