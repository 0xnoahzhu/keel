# Keel app kit: the guide for part builders

The app kit is the core (`kit/app/core.js` + `kit/app/parts/chrome.js`, global `KA`) and the parts in `kit/app/parts/`. Core owns the state, the actions, the selectors, command and key routing and a mock order engine; a part is markup + CSS + a view-model built on them. The contract is `docs/APP-KIT-SPEC.md`; what differs from it is in its last section and marked **(decided)** here. Proving ground and skeleton to copy: `src/ZZ-Core.src.html`. Tests: `node kit/app/t_core.js`.

## 1. A part
- Three files: `kit/app/parts/<name>.html` (fragments), `<name>.css`, `<name>.js`. Names are lower-case words. The budget of contract section 6 counts html + css + js in characters / 1024 (`node tools/kbuild.js --parts` prints them).
- `<name>.html` holds fragments: `<!-- @@FRAG:main --> … <!-- @@/FRAG -->`. A board includes one with `<!-- @@PART:name -->` (fragment `main`), `<!-- @@PART:name.frag -->`, or `<!-- @@PART:name.frag as=alias -->` (every `{{name.…}}` becomes `{{alias.…}}`). `<!-- @@OVERLAYS@@ -->` includes the fragment `overlay` of every part, in the order of `kit/app/parts/ORDER.txt`.
- Every hole starts with the part's name (`{{portfolio.rows}}`) or a loop variable. A part never reads another part's values or the board's.
- `<name>.js` registers the part: `KA.part('name', {init, vals, cmd, key, esc})`, all optional:
  - `init()` returns the part's own state slice, kept at `st.<name>` (a part named like a core slice gets `st.<name>Ui`; `lock` merges into core's `st.lock`). Change it only with `A.put('<name>', patch)`.
  - `vals(A, opts)` returns the view-model the fragments read. It runs on every render: keep it cheap, wrap anything heavier than a few lookups in `A.memo(key, deps, fn)`. `opts` is what the board passed for the part in `KA.vals`.
  - `cmd(A, id, arg)` answers a menu command (return true when handled), `key(A, e)` a key nothing above used (true when used), `esc(A)` its rung of the Esc ladder (true when it closed something). `key` and `esc` are asked only for parts the board computed in its last `KA.vals`. A `vals`, `cmd`, `key` or `esc` that throws is reported on the console (`KA: part <name> esc failed`) and passed over: its values are `KA.NONE`, and the other parts still get the command, the key or Esc. Names used by these hooks must be in their scope (a helper private to the part's closure is not visible in the `KA.part` object written outside it).
- A widget (`hours`: module `KHR`) registers nothing: its host calls `KHR.vals({...})` inside its own `vals` and includes `<!-- @@PART:hours.main as=ticket.hours -->`.
- CSS: every selector starts with `.keel` and a prefix the part owns (`.keel .pf-…`); kit classes first; colours through the kit's variables only; no `!important`, `:has`, nesting. Taken prefixes: `cr-` chrome, `st-` strip, `lk-` lock, `dm-` the demo board; see each part's section below.
- Core tolerates a missing part: its include builds to nothing, its values are `KA.NONE` (an empty frozen object), its commands still set `ui.pop` / `ui.sheet` / `ui.aux` (ids in section 9) so a demo board can stub them.

## 2. A board (copy `src/ZZ-Core.src.html`, keep these lines exactly)
```html
<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Keel · …</title><script src="./support.js"></script></head><body>
<x-dc><helmet><style>
/* @@KIT-CSS@@ */
/* @@APP-CSS@@ */
body { margin: 0; }
.keel .zz{display:flex;flex-direction:column}                 /* .win is a flex row of panes; this pane is a column */
.keel .zz-bar{display:flex;align-items:center;gap:10px;flex:none;height:46px;padding:0 12px 0 92px}   /* 92 px: the window controls */
.keel .zz-box{width:420px;height:400px;margin:8px 12px}       /* the box the part gets in a real layout */
</style></helmet>
<div class="keel {{app.rootCls}}" data-root="1" style="width:1440px;height:900px" onPointerMove="{{app.poke}}" onMouseOver="{{app.over}}" onMouseOut="{{app.out}}" onContextMenu="{{app.noCtx}}">
<!-- @@KIT-ICONS@@ -->
<!-- @@PART:chrome.mbar -->
<div class="win"><div class="win-ctl"><i></i><i></i><i></i></div>
  <div class="pane zz">
    <div class="zz-bar"><div class="t-head">Part near</div><div class="grow"></div><!-- buttons that set up states: lose the connection, replay, lock … --></div>
    <!-- @@PART:chrome.banner -->
    <div class="zz-box"><!-- @@PART:near --></div>
  </div>
</div>
<!-- @@OVERLAYS@@ -->
</div></x-dc>
<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":1440,"height":900},"light":{"editor":"boolean","default":false}}'>
/* @@KIT-JS@@ */
/* @@APP-JS@@ */
class Component extends DCLogic {
  state = KA.init({ nav: { page: 'trade' } });               // overrides merge one level deep
  componentDidMount() { KA.mount(this, {}); }                 // hooks: {menus, command, key, esc, keepDraft}
  componentWillUnmount() { KA.unmount(this); }
  renderVals() { const A = KA.app(this); return KA.vals(A, { near: true, strip: true }, {}); }
}
</script></body></html>
```
- `KA.vals(A, parts, extra)` returns `{app, chrome, <part>…, ...extra}`. `parts`: `{name: true}` or `{name: {…opts}}`; a second instance is `{alias: {part: 'name', …opts}}` with `as=alias` in the markup. `chrome` is always computed, `lock` while locked; every other part not asked for is `KA.NONE`. `app` is for the root line above (`app.rootCls`, `app.poke`, `app.over`, `app.out`, `app.noCtx`: keep it exactly) plus `app.locked` (true while locked).
- Build and drive: `node tools/kbuild.js ZZ-Near --kit kit/v11 ; node tools/kshot.js ZZ-Near --do '[["shot","near-01.png"],["click","css=[data-k=near-add]"],["type","150"],["key","Enter"],["audit"]]'` (or `--steps file.json`). The build must print no `PROBLEMS`; the run must end with `console: no errors or warnings` and an audit without clipped or overlapping text.
- Hooks of `KA.mount(this, hooks)`: `menus(A)` → `{View: [{id, label, key, after}]}` (items added after the item `after`, or replacing an item of the same id; they and their shortcuts work from the first key press); `command(A, id, arg)` (asked first; true = handled); `key(A, e)`; `esc(A)`; `keepDraft(A, page)` (true = the draft stays open when the page changes; it is always parked when the symbol changes).

## 3. The app object: `const A = KA.app(cmp)` (always the same object for a component)
| Member | What it is |
|---|---|
| `A.st` | the state, immutable: never edit it, never `this.setState` a slice of it **(decided: core's copy is authoritative; React applies `setState` later, so `this.state` may lag; a board may keep keys of its own with `this.setState`, core leaves them alone)** |
| `A.tick`, `A.own` | `st.tick`; `st.own` (the board's own values: `A.putOwn(patch)`) |
| `A.do.<action>(…)` | every change (section 5). An action checks its arguments, returns false when there was nothing to do, never throws on nonsense |
| `A.put(slice, patch)` | shallow-merge into a part's own slice, or into the few open fields of core's: `own`, `lock` (not `on`, `held`), `notifs.tab/filter/sel`, `replay.collapsed`. Everything else of core's is sealed, `ui` included: each `ui` field is written by its action (`menu`, `ctx`, `pop`, `sheet`, `alert`, `aux`, `tip`, `note`, `close`) **(decided; `ui` was open before the attack round)**. `patch` may be a function of the current slice |
| `A.can.trade` | `{ok, why}`: false while locked, replaying, disconnected or view-only. Every Buy / Sell / Review / Modify / Cancel control dims on it and shows `why` as its help tag |
| `A.q(sym)` | the quote of the moment (`KD.quote` shape); `.frozen` while disconnected, `.replay` while replaying; null for an unknown symbol |
| `A.moment` | `{day, minute, live}`: what the window shows (day 0 = today, −1 = the trading day before; minute of the day, ET) |
| `A.light` | true when the light appearance is drawn (`prefs.theme`, else the board's `light` prop) |
| `A.T` | `KG.TEXT`, the phrase book. Trading-hours words come only from `KD.TRADING_HOURS`, `KD.hoursCheck`, `KD.hoursStatus`, `KD.coverage`: never `A.T.hours` / `A.T.hoursWhy` |
| `A.cmd(id, arg)` | run a menu command (`KA.command`) |
| `A.after(key, ms, fn)` | the only timer: one shot per key (a new call replaces it, `fn` null cancels). No `setTimeout`, `setInterval`, `Date.now`, `Math.random` in a part |
| `A.memo(key, deps, fn)` | `fn()` cached until an element of `deps` changes (`===`). Use state slices and selector results as deps |
| `A.pt(e)`, `A.drag(e, handlers)` | pointer position in root coordinates (0..1440 × 0..900); `KU.drag` bound to the root |

## 4. State (`KA.init(overrides)`)
| Slice | Shape |
|---|---|
| `tick` | the price tick (the ticker advances it every 1.5 s while the pointer moves, stops 30 s after the last movement; never while `prefs.hold`) |
| `nav` | `{page: 'portfolio'|'trade'|'charts'|'notifications', sym, view: 'chart'|'options', back, fwd}` |
| `sel` | `null` or `{kind, id}` (kinds are the parts' own words: 'position', 'order', 'fill', 'alert' …) |
| `ui` | `{menu, ctx, pop: {id, anchor, arg}, sheet: {id, arg}, alert, aux: {id, arg}, tip, note: {<area>: {text, kind, undo}}}`; all null when closed |
| `book` | `{orders, fills, cancelled, seq}`: KD's rows of today plus this session's. New ids: orders `k<n>`, fills `x<n>`, cancelled `y<n>`, alerts `z<n>`, notifications `m<n>`, drafts `d<n>`, lists `l<n>` **(decided)** |
| `draft`, `parked` | the one draft or null; `{<sym>: draft}`. Draft: `{id, sym, side, type, qtyMode, qty, usd, risk, entry, stop, target, bracket, tif, gtd, hours, trail, algo, priority, conditions, cancelIf, adjust, trigger, goodAfter, iceberg, note, closes, from, touched}` |
| `review` | null or the review (section 6) |
| `conn` | `{up, lostAt, lostTick, restoredAt, tries, viewOnly, back: {downFor, bars, fills}|null, nid}` |
| `prefs` | `KG.settingsDefaults()` + `glass, reduced, contrast, borders, inactive, udSwap, hollow, motionOff, sidebar, inspector, toolbar, vap, ma, onTop, hold`; a part may add keys of its own with `A.do.pref` |
| `lists` | `{items: [{id, name, auto, syms, scanner}], sel, hidden}` (ids `all held mine macro semis etfs alerts`; `auto` lists cannot be edited) |
| `alerts`, `notifs` | KD's alerts; `{items, tab, filter, sel}` |
| `replay`, `whatIf` | `{on, day, minute, collapsed}`; `{on, move, iv, days}` |
| `lock` | `{on, held}` + the lock part's fields; `undo` `{last: {id, label}|null, redo: {label}|null}`; `own` the board's |

## 5. Actions (`A.do.*`). "undoable" = joins the one undo queue; "note" = it also leaves a note with Undo in the named area
| Action | Effect |
|---|---|
| `go(page)` · `symbol(sym, {page, view})` | navigate (history kept). A draft is parked when the symbol changes, and when the page changes unless `hooks.keepDraft` says no |
| `back()` · `forward()` | walk the history |
| `select(kind, id)` · `unselect()` | `st.sel`; Esc clears it last |
| `ticket({sym, side, type, qty, entry, …, page})` | make that symbol's draft THE draft: resumes its parked draft or starts a fresh one (100 shares, limit at the ask / bid, Day, regular hours; with the setting "Attach a stop and a target" also the stop and target of the settings), parks a draft of another symbol, navigates. Fields given count as edits (`side` and `from` alone do not). Sends nothing |
| `draft(patch)` | edit the draft (opens one when there is none); marks it `touched`. An untouched draft follows the quote: at every tick its entry is the ask / bid of the moment (stop and target move with it), also in `KA.ticketOf` and in the review. Number fields take a number or the text typed (`'180.5'`); `null`, `0` or `''` clears the field and `KD.ticket` says what is missing ("Quantity is zero."); other nonsense is dropped. `bracket: true` without a stop or a target takes both from the settings (`prefs.bracketStop`: '2%' of the price, or dollars; `prefs.bracketTarget`: '2R' = twice the stop distance, '4%', or dollars; when they give none the bracket stays off and a note in `draft` says so). An edit while this draft's review is open closes the review with a note in `draft`: nothing is sent, nothing is lost |
| `closeTicket()` · `resume(sym, {page})` | park the draft; bring a parked one back |
| `discard(sym)` | drop the draft (or the parked draft of `sym`); undoable when it was touched (note `draft`) |
| `review(spec)` | open the review sheet (section 6). `{}`: the draft. `{draft: {sym, …}}`: a one-off order. `{kind: 'modify', orderId, patch: {px, stop, qty, tif, gtd, hours}}` (no patch: the order's pending change). `{kind: 'close', positionId, qty}` (no `qty`: the whole position). `{kind: 'combo', sym, legs, name, net, tif}`. `{kind: 'exercise', positionId, qty, action}`. While trading is gated: false and an alert with the reason; a draft problem: false and a note in `draft`; a quantity that is not a whole number from 1: false and a note in `orders` |
| `reviewTick(id, on)` · `reviewFix(i)` | tick a must-tick warning; apply fix `i` of an IB refusal (the order and the draft change, IB is asked again) **(decided: added)** |
| `confirm()` · `cancelReview()` | send when armed (else nothing happens; a close or exercise whose position changed under the open sheet is not sent: note in `orders`); close the sheet and return to the draft, nothing lost |
| `askCancel(orderId)` · `askCancelAll()` | raise the cancel alert (Keep Order / Cancel Order, no default button). Nothing is cancelled before the user answers; when the order filled meanwhile the answer leaves the note "Not cancelled: the order has filled." |
| `pending(orderId, {px, stop, qty} | null)` | mark a working order with a change not yet sent (a dragged line, a nudge): `orderView.pendingText`; `review({kind: 'modify', orderId})` reviews it; null clears it; `stop` on a stop order means its price and is kept as `px` **(decided)** |
| `clearOrder(orderId)` | remove a rejected order's row **(decided: added)** |
| `alertAt(sym, px, id)` | add a price alert, or move alert `id`; undoable (note `alerts`) |
| `toggleAlert(id)` · `deleteAlert(id)` | undoable; the delete with a note (`alerts`) |
| `listAdd(listId, sym)` · `listRemove(listId, sym)` · `listRename(listId, name)` · `listMove(listId, ±1)` | undoable; add and remove with a note (`lists`) |
| `listNew(name, {syms, scanner})` · `listDelete(listId)` | undoable (note `lists`); a taken name gets a number; the new list is selected |
| `listSelect(listId)` · `listHide(listId, hide)` | not undoable **(listHide: added)** |
| `markRead(id | 'all', on)` · `handled(id, on)` | notifications; `handled` is undoable (note `notifs`) |
| `openNotif(id)` | marks it read, selects it, follows its link (chart, chain, a stop ticket, Filled / Orders through the command `portfolio.tab`) |
| `dismissNotif(id)` | undoable (note `notifs`) **(decided: added)** |
| `lose()` · `reconnect()` · `viewOnly(on)` | simulate the connection: quotes freeze, the engine waits, the banner and a notification appear; on reconnect what happened at IBKR arrives |
| `replay(day, minute)` · `live()` · `stepDay(±1)` | show a past moment (day ≤ 0; default: yesterday's close, today 9:30 AM) / back to today / the trading day before or after |
| `whatIf({on, move, iv, days})` | the What If figures of `KA.account(A).whatIf`; no argument toggles **(decided: added)** |
| `pop(id, anchor, arg)` | open a popover: `ui.pop = {id, anchor, arg}`; `anchor` is the click event, an element or `{x, y, w, h}`. The same id again from the same element (or with the same box) closes it: a popover's own button toggles it. `pop(null)` closes |
| `sheet(id, arg)` · `aux(id, arg)` | open a sheet / an auxiliary window (Settings, a popped-out chart); `null` closes. The review sheet opens only through `review` |
| `alert({title, text, buttons: [{label, role, run}], suppress})` | raise an alert; roles `cancel` (Esc), `default` (Return), `danger`; `suppress` is the label of a "Do not ask again" box, its state is `run`'s argument; no buttons = one OK |
| `answer(i)` | press button `i` of the alert **(decided: added; chrome calls it)** |
| `menu(id, x)` · `ctx(e, items, {src})` · `tip(text, anchor)` | open a menu-bar menu; a context menu at the event (section 7); a help tag (chrome does this from `data-tip`) |
| `note({where, text, kind, undo: {label, run, redo}})` | an inline note in area `where` (`kind` 'warn' | 'err'); with `undo` it joins the undo queue (`redo` makes it redoable); no text clears the area |
| `close(kind)` | no argument: menu, context menu, popover, help tag. Else 'menu', 'ctx', 'pop', 'sheet', 'alert', 'aux', 'tip', 'banner' |
| `pref(key, value)` | a preference; the type of a known key is kept; settings keys (and `hollow`, `udSwap`, which mirror `candles`, `upDown`) are undoable, also when a menu command changes them. `theme` 'auto' | 'light' | 'dark' |
| `settings(pane, focus)` | open Settings: `ui.aux = {id: 'settings', arg: {pane, focus}}` |
| `lock()` · `unlock()` | lock (menus, popovers and help tags close; a sheet, a draft and a waiting alert stay underneath); the lock part calls `unlock` |
| `undo(id)` · `redo()` · `reset()` | undo the newest (or entry `id`); redo the last undone; back to the initial state |

## 6. Orders
- One draft. Only the review's Confirm and the cancel alert's Cancel Order send anything; never `A.put` an order.
- `KA.ticketOf(A)` (null without a draft): `KD.ticket` of the draft corrected for this session's fills + `{positionAfter, buyingPowerAfter, hoursCheck, inert, blocks, estimate, canReview: {ok, why}, sentence}`. `inert` is `KD.hoursCheck(order).inert` (`{hours, type, tif, bracket}`: choice → reason): dim those choices with the reason as help tag; never switch one silently. A draft is about now: its hours line is `KD.hoursStatus(draft.hours, draft.tif)`, never computed for `A.moment` (while replaying, the window shows the past; the draft does not).
- `st.review`: `{kind: 'new'|'modify'|'close'|'combo'|'exercise', order, sentence, before, changes: [{key, label, from, to}], cancels: [orderId], problems, realized, stats, patch, draftId, orderId, positionId, held, preview, previewState: 'asking'|'ok'|'refused', refusal: {code, text, fixes: [{label, patch}]}|null, warnings: [{id, text, mustTick, ticked}], armed, why, state: 'open'|'sending', waited}`. Warning ids: KD's (`market`, `size`, `hours`, `cancel-<orderId>` …), `margin` (from IB's preview), `short`, `session`, `net`, `note-<i>`. Draw every warning; only those with `mustTick` get a box.
- IB's preview arrives about 0.4 s after the sheet opens. Confirm is armed (`review.armed`) 0.6 s after the sheet appears and only when the preview is in and did not refuse, nothing in `problems`, every must-tick warning is ticked and trading is open; `review.why` says what is missing. Return = `confirm()` (does nothing unless armed), Esc = `cancelReview()`. Draw Confirm with `armed`; do not disable its click in another way. For an option close and a combination `preview` is an estimate: `{estimate: true, commissionMin, commissionMax, warningText, refusal}` (0.65 to 1.10 per contract; a combination adds `buyingPower`, `maxLoss`, `maxProfit` from `KD.strategyStats`), with no margin figures: say "estimate".
- The engine (deterministic, one step per tick): a limit away from the market stays Working; a market or marketable limit fills at the next tick, in two parts when the quantity is 500 or more ("Partial 150 / 500"); an order the margin cannot carry is accepted, then "Rejected by IBKR: <reason>" one tick later; a cancel shows "Cancelling" and "Cancel requested. May still fill until IBKR confirms." until the next tick confirms. A fill updates the position, adds a fill row and a notification, and leaves a note in area `orders`. An order cancelled after a partial fill reads "Cancelled", with "210 of 700 filled" as `stateNote`.
- An order waits for its session: while its trading hours do not cover the session of now (`KD.NOW.session`) it stays Working, its `stateNote` is `KD.hoursStatus(order.hours, order.tif)` ("No Early session tonight (Friday). The next one is …"), and its review carries the same sentence as the warning `session` (no tick).
- Close: no `qty` is the whole position, more than the position too; a full close lists the position's other working orders in `cancels` (cancelled with it, each a must-tick warning `cancel-<orderId>`); a partial close cancels nothing. The warning `short` (must tick) appears when the order together with the other working orders on its side of the position (the stop, the target, earlier closes; a bracket's pair counts once) would trade more than is held, and names them: "With your working orders (Sell stop 172.00 × 600) this sells 100 more than you hold: that part would be a short sale."
- Modify: `stop` on a stop order is its price. The time in force changes only between DAY and GTC, or to IOC, as `KD.hoursCheck({...order, working: true})` allows; `hours` and the GTD date cannot change on a working order: such a patch opens the sheet with the HOURS-SPEC sentence in `problems` and never arms. A new quantity on a bracket's entry also resizes its waiting stop and target (the review says so).
- Combination: `legs` as `KD.templates` gives them (`{kind: 'opt', right, strike, expiryId, qty, price}`, `{kind: 'stk', qty, price, held}`; `qty` signed and whole, `price` per share required; else false). `net` is the limit in dollars for the whole combination, the unit of `KD.strategyStats(legs, sym).net` (default: the market's net). The order (`kind: 'combo'`, `qty` 1, `px` the net, `mid` the market's net, BUY for a debit, SELL for a credit) stays Working at the market's net and fills at the next tick, at the market's net, when its limit is through it; a net more than 10% away gets the warning `net` (must tick on the worse side). The fill adds one fill row per traded leg (the combination's `orderId`, the leg's price, 0.65 per contract; a `held` stock leg is not traded) and a position per option leg: `kind: 'OPT'`, id KD's id of that contract or its label with dashes (`NVDA-Dec-18-185-C`), marked from `KD.chain`, closed and exercised like any other. A combination can be cancelled, not modified.
- **(decided)** A close is a limit at the bid (the ask for a short) of the moment, so it can stay Working; a second close of a position whose closing order still works is refused with a note; a modify is not listed under Cancelled; `KA.step(A, n)` and `KA.advance(A, ms)` are the test clock.

## 7. Selectors (plain data, memoised: never edit what they return; the same object until something they read changes)
| Selector | Returns |
|---|---|
| `KA.orders(A, sym)` | working and rejected orders (of `sym` when given), each the order + `KA.orderView`: `{title, detail, distancePct, distanceText, state, stateNote, hoursMark, hoursText, sentence, chip, lineLabel, pendingText, can: {modify, cancel}, why}` |
| `KA.orderView(A, order)` | the same words for one order |
| `KA.positions(A)` | `[{id, sym, kind, qty, avg, last, marketValue, dayPnl, unrealized, unrealizedPct, mult, name, label, underlyingLast, chgPct, beta, betaWeightedDelta, orders, pctNetLiq, …option fields}]`; an option leg filled in this session is a row too; as of the moment while replaying |
| `KA.account(A)` | `KD.account` fields adjusted by this session's fills + `replay`, `whatIf` (while What If is on); figures unknown while replaying are null |
| `KA.fills(A)` · `KA.cancelled(A)` | `[{day, label, source, sourceLabel, sourceNote, rows}]`, newest day first |
| `KA.lists(A)` | `[{id, name, auto, sel, hidden, syms, rows: [{sym, name, q, held, alert, parked}]}]` |
| `KA.alerts(A)` | `[{...alert, name, last, distancePct, distanceText}]` |
| `KA.notifs(A)` | `{items, unread, needsAction, urgent}` |
| `KA.session(A)` · `KA.badge()` | `{key, label, text: 'Regular hours, closes 4:00 PM ET', replay}` · `{account: 'U•••4821', mode: 'PAPER', text, paper}` |
| `KA.note(A, area)` | `{on, text, cls, err, warn, canUndo, undoLabel, undo, dismiss}` for `chrome.note` |
| `KA.place(A, {w, h}, {side, align, gap, anchor})` | where a popover goes: `{x, y, side, style, arrowCls, arrowStyle, origin}`; the anchor is the open popover's unless given; it stays inside the window |
| `KA.menus(A)` · `KA.menuState(A)` · `KA.command(A, id, arg)` · `KA.key(A, e)` · `KA.esc(A)` | the routing half (section 9); parts rarely call them. `KA.menuState(A).undoLabel` / `redoLabel` are '' when there is nothing to undo or redo |
| `KA.parts` · `KA.order` · `KA.NONE` · `KA.VERSION` · `KA.engine(A)` | the registered parts by name (`KA.parts.lock` tells whether a part is in the build); their names in ORDER; the frozen empty values of a part not computed; 1; run the engine once at the current tick (tests) |

## 8. Overlays, Esc, help tags, notes
- Ids of popovers, sheets and aux windows start with the owning part's name (`watchlist.add`). A part draws its overlay in its `overlay` fragment when `st.ui.pop.id` (or `sheet`, `aux`) is its own; keys typed while a sheet is open go to that part's `key`.
- A popover is `<div class="pop a-pop" data-ov="pop" style="{{x.style}}">` with the style of `KA.place`. A press outside any `[data-ov="pop"]` element closes it; a press inside does not, nor does a press on the element that opened it (its click then closes it through `pop`). A sheet is `.scrim` + `.sheet a-sheet` (opaque); a press on the scrim does nothing. Opening a menu-bar menu, a sheet, an alert or an aux window closes the popover; a context menu raised from inside a popover leaves it open.
- Esc backs out exactly one level, in this order: help tag, menu or context menu, popover, alert (its Cancel button), sheet (the review: Cancel), aux window, the text field in focus (it only loses focus), each computed part's `esc` in ORDER, the board's `esc`, the selection. **(decided: the field rung)**
- Help tags: put `data-tip="{{x.tip}}"` on any element; chrome shows it after 0.6 s of rest and hides it on leave, press or key, and when its element leaves the page or changes its `data-tip` (a row that a tick removes takes its tag along). A dimmed control (`.off` takes no pointer events) is wrapped: `<span class="cr-why" data-tip="{{x.why}}"><div class="{{x.cls}}">…</div></span>`. An empty `data-tip` shows nothing.
- Context menu: `onContextMenu="{{r.menu}}"` with `menu: e => A.do.ctx(e, items)`. Items: `{label, run}`, `{label, id}` (runs the menu command `id`), `{label, chk: true|false}`, `{label, off: true, why}`, `{label, danger: true}`, `{label, sub: [items]}` (one level), `{sep: true}`, `{head: 'text'}`. One event raises one menu, the innermost element's: a row's menu wins over its pane's without `stopPropagation`. The menu flips to stay inside the window. Keys: arrows, Return, Esc.
- Notes (no toasts): `<!-- @@PART:chrome.note as=<part> -->` where the user was looking, and `note: KA.note(A, '<area>')` in the values (the alias replaces the name `chrome`, so the fragment reads `{{<part>.note.…}}`; for a second note use `as=<part>.<x>` and put `<x>: {note: KA.note(A, …)}`). Core writes to the areas `orders`, `lists`, `alerts`, `notifs`, `draft`; a part may name others. A note stays until the area gets a new one, its Undo or its close button is used, or the undo it offers is used elsewhere.
- Undo: one queue (Cmd-Z, Edit menu, a note's Undo); Shift-Cmd-Z redoes the last undone action only. Cmd-Z in a text field is left to the field.
- The connection banner (`chrome.banner`): lost (attempt n, Reconnect Now, Connection Settings…), back (until Dismiss; the duration it states is the difference of the two clock times it shows), view only. Place it once per window, under the toolbar. While disconnected show "Frozen" where prices are drawn (`A.q(sym).frozen`).

## 9. Commands and keys
- The menu bar is `KG.menus` + the board's `hooks.menus` + Simulate items (Lose Connection, Read-Only API, Hold Prices, Next Price Tick, Red Up Green Down, Reset Demo …). `KA.command(A, id, arg)` asks the board's `command` hook, then each part's `cmd` in ORDER, then core's default; it refuses a dimmed item. System commands (Hide, Quit, Close, Minimize, Zoom, Full Screen, Help) are drawn enabled and do nothing.
- Core's defaults when no part answers: `search` / `find` → `ui.pop` `palette`; `addSymbol` → pop `watchlist.add`; `alert` → pop `watchlist.alert`; `replayDay` → pop `timeline.calendar`; `newList` / `manageLists` → sheet `watchlist.lists`; `export` → sheet `portfolio.export`; `customize` → sheet `shell.customize`; `popOut` → aux `grid.popout`; `settings`, `shortcuts`, `about` → aux `settings`, `settings.shortcuts`, `settings.about`. The owning part draws them; it needs no `cmd` for that.
- A key: Cmd-L locks from anywhere; an open menu takes the keys; an open alert takes Return / Esc; while locked every key goes to the lock part and nowhere else; then menu shortcuts (plain letters B, S, A, ? only when not typing); Esc; Return on the review; the open sheet's part; the board's `key`; each computed part's `key`. Your `key` gets keys also while the user types: test `KU.typing(e)` before using a plain character.
- While a sheet or an alert is open most commands are dimmed; while trading is gated the order commands are dimmed with `why`; while locked the menu bar is Keel (Lock Keel, Quit Keel) and Simulate.

## 10. A worked example: part `near` (price alerts with their distance; a popover and a context menu)
`kit/app/parts/near.html`
```html
<!-- @@FRAG:main -->
<div class="nr" data-k="near">
  <div class="nr-head"><span class="t-head grow">Alerts</span><div class="btn sm" data-k="near-add" onClick="{{near.add}}">Add Alert…</div></div>
  <sc-for list="{{near.rows}}" as="r" hint-placeholder-count="3"><div class="{{r.cls}}" data-k="{{r.k}}" onClick="{{r.pick}}" onContextMenu="{{r.menu}}"><b>{{r.sym}}</b><span class="grow muted">{{r.text}}</span><span class="num">{{r.dist}}</span></div></sc-for>
  <!-- @@PART:chrome.note as=near -->
</div>
<!-- @@/FRAG -->
<!-- @@FRAG:overlay -->
<sc-if value="{{near.pop.on}}" hint-placeholder-val="{{ false }}"><div class="pop a-pop nr-pop" data-ov="pop" data-k="near-pop" style="{{near.pop.style}}">
  <div class="{{near.pop.arrowCls}}" style="{{near.pop.arrowStyle}}"></div>
  <span class="muted">Alert {{near.pop.sym}} at</span><input class="field num" aria-label="Alert price" data-k="near-px" value="{{near.pop.px}}" onChange="{{near.pop.type}}">
  <span class="cr-why" data-tip="{{near.pop.why}}"><div class="{{near.pop.okCls}}" data-k="near-ok" onClick="{{near.pop.ok}}">Add</div></span>
</div></sc-if>
<!-- @@/FRAG -->
```
`kit/app/parts/near.css`
```css
.keel .nr{display:flex;flex-direction:column;gap:4px;width:100%;height:100%}
.keel .nr-head,.keel .nr-row,.keel .nr-pop{display:flex;align-items:center;gap:8px}
.keel .nr-row{height:24px;padding:0 6px;border-radius:5px}
.keel .nr-row:hover{background:var(--hov)}
.keel .nr-row.sel{background:var(--sel)}
.keel .nr-pop{padding:8px}
.keel .nr-pop .field{width:80px}
```
`kit/app/parts/near.js`
```js
/* part "near": the price alerts with their distance. Fragments main, overlay. Slice st.near {px}. Popover id near.add. CSS prefix nr */
KA.part('near', {
  init: () => ({px: ''}),
  vals: A => {
    const st = A.st, pop = st.ui.pop, open = !!pop && pop.id === 'near.add', sym = st.nav.sym, px = +st.near.px;
    const rows = A.memo('near.rows', [KA.alerts(A), st.sel], () => KA.alerts(A).map(a => ({
      sym: a.sym, k: 'near-' + a.id, text: a.op + ' ' + KD.fmt.n(a.px, 2) + (a.on ? '' : ' (off)'), dist: a.distanceText,
      cls: 'nr-row' + (st.sel && st.sel.kind === 'alert' && st.sel.id === a.id ? ' sel' : ''),
      pick: () => A.do.select('alert', a.id),
      menu: e => A.do.ctx(e, [
        {label: 'Show ' + a.sym + ' on Trade', run: () => A.do.symbol(a.sym, {page: 'trade'})},
        {label: 'Move To', sub: [{label: 'Last Price', run: () => A.do.alertAt(a.sym, a.last, a.id)}, {label: '1% Higher', run: () => A.do.alertAt(a.sym, a.px * 1.01, a.id)}]},
        {label: 'Turned On', chk: a.on, run: () => A.do.toggleAlert(a.id)},
        {label: 'Notify by Mail', off: true, why: 'Keel shows alerts in the app only.'},
        {sep: true},
        {label: 'Delete Alert', danger: true, run: () => A.do.deleteAlert(a.id)},
      ]),
    })));
    const add = () => {if (px > 0 && A.do.alertAt(sym, px)) {A.put('near', {px: ''}); A.do.close('pop');}};
    return {rows, note: KA.note(A, 'alerts'), add: e => A.do.pop('near.add', e),
      pop: open ? {on: true, ...KA.place(A, {w: 240, h: 44}, {side: 'bottom', align: 'end'}), sym, px: st.near.px, type: e => A.put('near', {px: e.target.value}),
        okCls: 'btn sm pri' + (px > 0 ? '' : ' off'), why: px > 0 ? '' : 'Type a price first.', ok: add} : {on: false}};
  },
  // Return adds while the popover is open (a part's key gets what nothing above used)
  key: (A, e) => {const p = A.st.ui.pop; if (e.key !== 'Enter' || !p || p.id !== 'near.add') return false; KA.vals(A, {near: true}).near.pop.ok(); return true;},
});
```
What it shows: rows from a selector (memoised); the selection; a context menu with a submenu, a check mark, a dimmed item with its reason and a destructive item; a popover opened at its button and placed by `KA.place`; typed text kept in the part's slice; a dimmed button that says why; the undoable result shown as a note with Undo (core writes it to area `alerts`); Esc and the press outside handled by core.

## 11. Tests: `kit/app/t_<part>.js` (pure logic, in node; the JS of the example above passes this file)
```js
// node kit/app/t_near.js : prints "all passed (N checks)" or the failures; exit code 1 on a failure
const fs = require('fs'), path = require('path'), rd = f => fs.readFileSync(path.join(__dirname, '..', '..', f), 'utf8');
const FILES = ['kit/v11/keel-data.js', 'kit/v11/keel-ui.js', 'kit/keel-glass.js', 'kit/v11/keel-chart.js', 'kit/app/core.js', 'kit/app/parts/chrome.js', 'kit/app/parts/near.js'];
const {KD, KU, KG, KA} = new Function(FILES.map(rd).join('\n;\n') + '\n;return {KD, KU, KG, KA};')();
let checks = 0;
const fails = [], ok = (c, msg) => {checks++; if (!c) fails.push(msg);};
// frozen states: an in-place edit anywhere throws
const freeze = o => {if (o && typeof o === 'object' && !Object.isFrozen(o)) {Object.freeze(o); Object.keys(o).forEach(k => freeze(o[k]));} return o;};
const mk = (over, hooks) => {const cmp = {state: freeze(KA.init(over)), props: {}, setState(p) {this.state = freeze({...this.state, ...p});}}; const A = KA.app(cmp); KA.mount(cmp, hooks || {}); return A;};
const ev = (key, mods) => ({key, code: key, metaKey: false, ctrlKey: false, altKey: false, shiftKey: false, ...mods, target: {tagName: 'DIV'}, preventDefault() {}});
const V = A => KA.vals(A, {near: true}).near;
{
  const A = mk({nav: {sym: 'AMD'}});
  ok(V(A).rows.length === 3 && V(A).rows === V(A).rows, 'three rows, memoised while nothing changes');
  V(A).add({x: 100, y: 100, w: 60, h: 20});
  ok(V(A).pop.on && /^left: \d+px; top: \d+px/.test(V(A).pop.style) && / off/.test(V(A).pop.okCls) && V(A).pop.why, 'the popover opens at its anchor; Add is dimmed with its reason');
  V(A).pop.type({target: {value: '150'}});
  ok(KA.key(A, ev('Enter')) && V(A).rows.length === 4 && !A.st.ui.pop && V(A).note.canUndo, 'Return adds the alert, closes the popover; the note offers Undo');
  V(A).note.undo();
  ok(V(A).rows.length === 3 && !V(A).note.on, 'Undo takes it back');
  V(A).rows[0].menu({x: 300, y: 300});
  ok(A.st.ui.ctx.items.length === 6 && KA.key(A, ev('Escape')) && !A.st.ui.ctx, 'the context menu opens; Esc closes it');
  KA.step(A, 3); KA.advance(A, 1000);   // three price ticks, one second of A.after timers
  ok(V(A).rows.every(r => !/NaN|undefined/.test(r.dist)), 'still well formed after ticks and time');
}
console.log(fails.length ? fails.length + ' FAILED of ' + checks + ' checks:\n  ' + fails.join('\n  ') : 'all passed (' + checks + ' checks)');
process.exit(fails.length ? 1 : 0);
```
To send an order in a test: `A.do.ticket({sym: 'NVDA', qty: 100})`, `A.do.review()`, `KA.advance(A, 700)`, tick the warnings (`A.st.review.warnings.filter(w => w.mustTick).forEach(w => A.do.reviewTick(w.id, true))`), `A.do.confirm()`, `KA.advance(A, 400)`, `KA.step(A, 1)`.

## 12. Facts of the runtime (each one cost a failed run)
- Holes are dotted lookups only. Whole-value holes work in `class`, `style`, `data-k`, `data-tip`, `value`, `d`, event attributes. `<use href="{{…}}">` does NOT work (the browser requests the braces): one fixed `<use>` behind an `sc-if` per icon.
- `sc-if` has no else: give two flags. `sc-for` needs `hint-placeholder-count`, `sc-if` needs `hint-placeholder-val`.
- A fragment included with an alias that begins with its own part's name (`as=chrome.menu`) must not include further fragments of the same part (kbuild renames the alias twice): inline them.
- The window has rounded corners: nothing clickable in the outer 10 px of a corner. Buttons are `<div class="btn">`; text fields are real `<input>` with `aria-label`.
- kshot: a click on something covered by a scrim fails with "0 clickable" (correct); `Meta+A` does not select: use `["eval","document.querySelector('…').select()"]` before `type`; the ticker moves prices while the pointer moves: for exact figures switch on Simulate › Hold Prices first, then use Simulate › Next Price Tick.
- Performance: `KA.vals` for six parts must stay under 4 ms at a new tick and 1 ms after a `ui` change: memoise per row set, not per render; never deep-clone the state.

## 13. Checklist before a part is done (contract section 4)
- [ ] Stocks, ETFs and their options only; indices are read-only context (B on an index opens nothing).
- [ ] Nothing sends, changes or cancels an order in one step: always `A.do.review(…)` or `A.do.askCancel(…)`.
- [ ] Disabled is never hidden: the control stays, dimmed, with its reason as help tag (`cr-why`) and as a visible line where it matters.
- [ ] No toasts, nothing self-dismissing, nothing important at the bottom edge: results as an inline note where the user was looking, with Undo where possible.
- [ ] Never colour alone: sign, arrow or word with green and red (`prefs.udSwap` swaps them: use the kit's `up` / `down` classes); rising candles hollow.
- [ ] Trading hours from `docs/HOURS-SPEC.md` through `KD.TRADING_HOURS`, `KD.hoursCheck`, `KD.hoursStatus`, `KD.coverage` and the `hours` widget: five session names, four order choices in the owner's order, inert with reason, never switched silently, never 9:30 to 16:00 assumed.
- [ ] English copy: sentence case for sentences, title case for commands, no emoji, 12-hour times with "ET", the real minus sign, tabular figures (`num`).
- [ ] Watchlist rows have no hover buttons; position rows reveal Add / Reduce / Close / Options on hover; the tabs are "Filled" and "Orders".
- [ ] PAPER / LIVE and the account always visible (`KA.badge()`); no always-on connection indicator (banner, bell, "Frozen" marks).
- [ ] Budget met (`node tools/kbuild.js --parts`); `kit/app/t_<part>.js` passes; `src/ZZ-<part>.src.html` builds without `PROBLEMS` and its kshot run ends with `console: no errors or warnings` and a clean audit, in dark and light, with the connection lost, while replaying and while locked.
- [ ] Only `A.after` timers; no `Math.random`, `Date.now`, `new Date()`; the state never edited in place; every figure names its source where a trader could wonder (`A.T`).

## 14. The parts (each builder fills in its section: fragments and the box each fills, options, values, slice, commands and keys, overlay ids, CSS prefix)
## Part: chrome
Fragments `mbar` (the menu bar, first child of the root), `banner` (once per window), `note` (with `as=<part>`, values `note: KA.note(A, area)`), `overlay` (menus, context menu, alert, help tag; through `@@OVERLAYS@@`). No options. `chrome.js` also holds the routing half of `KA` and the overlay actions (`menu`, `ctx`, `pop`, `sheet`, `alert`, `aux`, `close`, `tip`, `note`). Prefix `cr-`. Layers: menu bar 109, menus 110, alert scrim 66, help tag 120; while locked the root has `cr-locked` and the window takes no pointer events.
## Part: strip
Fragment `main`: one row 28 px high, any width (cells that do not fit drop from the right). Cells from `prefs.stripSyms` (indices; their ETFs stand in outside regular hours, VIX shows Closed); `prefs.stripShow` hides it, `prefs.stripMini` adds small day charts. A click opens the symbol on Trade; Edit opens Settings (`general`, focus `strip`). Prefix `st-`.
## Part: watchlist
## Part: palette
## Part: inspector
## Part: account
## Part: portfolio
## Part: chart
## Part: timeline
## Part: grid
## Part: detail
## Part: ticket
## Part: hours
## Part: review
## Part: options
## Part: notifications
## Part: settings
## Part: lock
