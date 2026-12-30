/* Keel app kit, part "watchlist": the lists of symbols, one at a time. Fragments main, overlay. CSS prefix wl-.
The name of the list on screen opens the others (popover watchlist.pick); the column heads sort it, each list for itself; rows and lists are put in order by pressing and dragging.
Options {box: {w, h}}: a glass sidebar or a pane, 212 to 340 wide; below 248 the Chg column is left out (Chg % while Chg sorts the list: the head that sorts always shows). Slice st.watchlist:
{q, addOn, sort: {listId: {by, dir}}, hold: {listId: [syms]} | null, ren: listId | null, renText, next, cols, widths, hi, mgFocus, mgRen, mgText, drag, mv}
Popovers watchlist.pick, watchlist.add; sheet watchlist.lists. Lists are core's (KA.lists, A.do.list*); selection is core's (select('symbol', sym)). */
const WL = (() => {
const W = (A, x) => A.put('watchlist', x), SW = A => A.st.watchlist, F = KD.fmt, KIND = {STK: 'Stock', ETF: 'ETF', IND: 'Index'}, DEF = ['sym', 'last', 'chg', 'pct'];
const COLS = {sym: {label: 'Symbol', min: 72, max: 160}, last: {label: 'Last', min: 48, max: 132, w: 70}, chg: {label: 'Chg', min: 44, max: 120, w: 58}, pct: {label: 'Chg %', min: 48, max: 120, w: 63}};
const SORTS = [['my', 'My Order'], ['sym', 'Symbol'], ['last', 'Last'], ['chg', 'Change'], ['pct', 'Change %']], LIVE = /^(last|chg|pct|fig)$/;
// a scanner list shows the scanner's own figure in the place of Chg: [head, its name in tips, text]
const FIG = {MOST_ACTIVE: ['Vol', 'Volume', x => F.k(x.value)], HOT_BY_VOLUME: ['× Vol', 'Times Usual Volume', x => F.n(x.value, 1) + '×'],
TOP_OPEN_PERC_GAIN: ['Open %', 'Change at the Open', x => F.pct(x.value)], HIGH_OPT_IMP_VOLAT: ['IV', 'Implied Volatility', x => Math.round(x.value * 100) + '%']};
const seen = new Map(), flash = new Map(); // last price per symbol, and the flash of its last change {dir, n}
let order = {}; // the order each list was drawn in, for "Order held while you point"
const hm = t => String(t || '').replace(/:\d\d(?= |$)/, '');
const scanOf = l => l.scanner && KD.SCANNERS[l.scanner] ? KD.SCANNERS[l.scanner] : null;
const scanName = id => {const n = KD.SCANNER_NAMES; const x = Array.isArray(n) ? n.find(s => s.id === id || s.code === id) : n && n[id]; return x ? (x.name || x.label || x) : id;};
const figOf = l => (scanOf(l) && FIG[l.scanner]) || null;
const fillWhy = l => l.scanner ? 'IB’s scanner fills ' + l.name + '.' : l.id === 'all' ? 'All holds every symbol of your lists. Choose a list to add to.' : l.id === 'held' ? 'Held is filled from your positions.' : l.id === 'alerts' ? 'With alerts is filled from your alerts.' : l.name + ' is automatic: Keel fills it.';
const visible = A => KA.lists(A).filter(l => !l.hidden), current = (A, ls) => {const a = ls || visible(A); return a.find(l => l.id === A.st.lists.sel) || a[0] || null;};
// show(A, id): the list on screen. On the Charts page its charts come with it
const show = (A, id) => {A.do.listSelect(id); A.do.note({where: 'lists'}); if (A.st.nav.page === 'charts' && A.st.grid) A.put('grid', {set: id, pin: -1, hover: -1}); W(A, {addOn: false, q: '', hold: null, mv: null});};
const walk = (A, d) => {const a = visible(A), i = a.indexOf(current(A, a)), n = a.length; if (n > 1) show(A, a[(i + d + n) % n].id); return true;};

// see(A, k): scrolls the row with this data-k into view
const see = (A, k) => A.after('wl.see', 40, () => {const el = typeof document !== 'undefined' && document.querySelector('[data-k="' + k + '"]'), sc = el && el.closest('.scroll-y'); if (!sc) return; const r = el.getBoundingClientRect(), c = sc.getBoundingClientRect(); if (r.bottom > c.bottom - 8) sc.scrollTop += r.bottom - c.bottom + 8; else if (r.top < c.top) sc.scrollTop -= c.top - r.top;});

// ---- sorting: a click on a head sorts (numbers: largest first; Symbol: A to Z), a second click turns it round, a third returns to the user's own order
const sortRows = (rows, by, dir, figs) => {
if (!by || by === 'my') return rows;
const key = r => (by === 'sym' ? r.sym : by === 'fig' ? (figs ? figs(r.sym) : 0) : !r.q ? -Infinity : by === 'last' ? r.q.last : by === 'chg' ? r.q.chg : r.q.chgPct), d = dir || 1;
return rows.slice().sort((a, b) => {const x = key(a), y = key(b); return (x < y ? -1 : x > y ? 1 : 0) * d;});
};
const firstDir = by => (by === 'sym' ? 1 : -1);
const nextSort = (cur, by) => (!cur || cur.by !== by ? {by, dir: firstDir(by)} : cur.dir === firstDir(by) ? {by, dir: -firstDir(by)} : {by: 'my', dir: 1});
const setSort = (A, id, s) => W(A, x => ({sort: {...x.sort, [id]: s}, hold: null}));
const sortsOf = l => SORTS.map(x => (x[0] === 'my' && l.scanner ? ['my', 'IB’s Rank'] : x)).concat(figOf(l) ? [['fig', figOf(l)[1]]] : []);
const sortOf = (S, id) => {const s = S.sort[id]; return s && s.by !== 'my' ? s : null;};
const rowsOf = (A, l, S) => {
const s = S.sort[l.id], held = S.hold && S.hold[l.id], sc = scanOf(l);
if (held) {const m = new Map(l.rows.map(r => [r.sym, r])); const a = held.map(x => m.get(x)).filter(Boolean); return a.concat(l.rows.filter(r => !held.includes(r.sym)));}
return sortRows(l.rows, s && s.by, s && s.dir, sc && (sym => (sc.find(z => z.sym === sym) || {value: 0}).value));
};

// ---- press and drag (KA.press): a symbol by its row, a list by its row in the popover of lists and in Manage Lists. S.mv = {kind: 'sym' | 'pk' | 'mg', id, from, to, d, p}
const press = (A, e, kind, id, from, root, drop) => KA.press(A, e, {root, from, set: mv => W(A, {mv: mv && {...mv, kind, id}}), drop});
const mvOf = (S, kind) => (S.mv && S.mv.kind === kind ? S.mv : null);
// why a row cannot be dragged now: IB ranks a scanner list; a sorted list first goes back to the user's order (that order is the user's work: a drop in a sorted view must not replace it)
const refuse = (A, e, l, s) => A.drag(e, {threshold: 6, start: () => (l.scanner ? A.do.note({where: 'lists', text: 'IB’s scanner ranks ' + l.name + ': its order cannot be changed.', kind: 'warn'})
: A.do.note({where: 'lists', text: 'Sorted by ' + (SORTS.find(x => x[0] === s.by) || ['', s.by])[1] + '.', act: {label: 'My Order', run: () => setSort(A, l.id, {by: 'my', dir: 1})}}))});

// ---- menus. What a drag or a click on a column head does has no command here
const rowMenu = (A, l, sym) => {
const d = A.do, y = KD.SY[sym], idx = !y.tradable, can = A.can.trade, lists = KA.lists(A).filter(x => !x.auto && !x.scanner && x.id !== l.id);
const ixWhy = 'An index cannot be traded. Trade its ETF or its options.', trade = side => {const label = side === 'BUY' ? 'Buy…' : 'Sell…'; return idx || !can.ok ? {label, off: true, why: idx ? ixWhy : can.why} : {label, run: () => d.ticket({sym, side})};};
const fixed = l.auto || !!l.scanner;
return [
{label: 'Open in Charts', run: () => d.symbol(sym, {page: 'charts'})},
idx ? {label: 'Option Chain', off: true, why: ixWhy + ' ' + y.proxy + ' has a chain.'} : {label: 'Option Chain', run: () => d.symbol(sym, {page: 'trade', view: 'options'})},
{sep: true}, trade('BUY'), trade('SELL'),
{label: 'Add Alert\u2026', run: () => A.cmd('alert', {sym})}, // the New Alert window (part alertwin)
{sep: true},
lists.length ? {label: fixed ? 'Add to List' : 'Move to List', sub: lists.map(t => ({label: t.name, off: t.syms.includes(sym), why: 'Already in ' + t.name + '.', run: () => {d.listAdd(t.id, sym); if (!fixed) d.listRemove(l.id, sym);}}))} : {label: 'Move to List', off: true, why: 'Make a list of your own first.'},
fixed ? {label: 'Remove from List', off: true, why: fillWhy(l)} : {label: 'Remove from List', run: () => d.listRemove(l.id, sym)},
];
};
const askDelete = (A, l) => {
if (!l.syms.length) return A.do.listDelete(l.id);
const n = l.syms.length, own = new Set(KA.lists(A).filter(x => !x.auto && !x.scanner && x.id !== l.id).flatMap(x => x.syms)), k = l.syms.filter(s => !own.has(s)).length; // k: the symbols that are in no other list of the user
const its = l.scanner ? 'IB’s scanner fills it, so you can make it again at any time.' : k === 0 ? (n === 1 ? 'Its symbol stays' : 'Its ' + n + ' symbols stay') + ' in your other lists.'
: (k === n ? (n === 1 ? 'Its symbol is' : 'Its ' + n + ' symbols are') : k + ' of its ' + n + ' symbols ' + (k === 1 ? 'is' : 'are')) + ' in no other list.';
return A.do.alert({title: 'Delete the list ' + l.name + '?', text: its + ' The Charts set of the same name goes too.',
buttons: [{label: 'Cancel', role: 'cancel'}, {label: 'Delete List', role: 'danger', run: () => A.do.listDelete(l.id)}]});
};
const focusIn = (A, k) => A.after('wl.focus', 30, () => {const el = typeof document !== 'undefined' && document.querySelector('[data-k=' + k + ']'); if (el) {el.focus(); if (el.select) el.select();}});
const inView = A => {if (A.st.prefs.sidebar === false && typeof document !== 'undefined' && !document.querySelector('[data-k=wl]')) A.cmd('sidebar');}; // the title and its fields need the list on screen
const rename = (A, l) => {A.do.pop(null); show(A, l.id); inView(A); W(A, {ren: l.id, renText: l.name, next: false}); focusIn(A, 'wl-ren');};
const newList = A => {A.do.pop(null); if (A.do.listNew('New List')) {const id = A.st.lists.sel; show(A, id); inView(A); W(A, {ren: id, renText: 'New List', next: true}); focusIn(A, 'wl-ren');}}; // its name first, then its symbols
// the commands of ONE list: a right click on its name or on its row in the popover. What concerns all lists (New List, New Scanner List, Manage Lists…) is at the foot of the popover and nowhere else in the window
const secMenu = (A, l) => {
const d = A.do;
return l.auto ? [{label: 'Hide List', run: () => {const a = visible(A), i = a.findIndex(x => x.id === l.id), n = a[i + 1] || a[i - 1]; d.pop(null); if (n && current(A, a).id === l.id) show(A, n.id); d.listHide(l.id, true);}}]
: [{label: 'Rename', run: () => rename(A, l)}, {label: 'Delete List…', danger: true, run: () => {d.pop(null); askDelete(A, l);}}];
};
const scanMenu = A => Object.entries(KD.SCANNERS).map(([id, rows]) => ({label: scanName(id), run: () => {A.do.pop(null); if (A.do.listNew(scanName(id), {syms: rows.map(r => r.sym).filter(x => KD.SY[x]), scanner: id})) show(A, A.st.lists.sel);}}));
const renH = (A, id, cur, rk, tk) => ({
renType: e => W(A, {[tk]: e.target.value}),
renKey: e => {if (e.key === 'Enter') {e.preventDefault(); const next = rk === 'ren' && SW(A).next; A.do.listRename(id, SW(A)[tk]); W(A, {[rk]: null, next: false}); if (next) openAdd(A);} else if (e.key === 'Escape') {e.preventDefault(); e.stopPropagation(); W(A, {[rk]: null, [tk]: cur, next: false});}},
renBlur: () => {if (SW(A)[rk] === id) {A.do.listRename(id, SW(A)[tk]); W(A, {[rk]: null, next: false});}},
});

// ---- columns: Symbol takes the room that is left; the others have their width (the user's, or COLS'), changed by dragging a head's left edge
const wOf = (S, id) => S.widths[id] || COLS[id].w, clampW = (col, w) => Math.max(COLS[col].min, Math.min(COLS[col].max, Math.round(w)));
const layoutCols = (S, w, by) => {
const out = w >= 248 ? '' : by === 'chg' || by === 'fig' ? 'pct' : 'chg', ids = S.cols.filter(id => id !== out), rest = ids.slice(1), sym = Math.max(COLS.sym.min, w - 24 - rest.reduce((a, id) => a + wOf(S, id), 0));
return {ids, sym, room: sym - COLS.sym.min, tpl: 'minmax(0, 1fr) ' + rest.map(id => wOf(S, id) + 'px').join(' ')};
};
const cellOf = (id, r, q, fl, fig) => {
if (id === 'chg' && fig) return {id, text: fig, cls: 'num wl-c wl-fig'};
if (id === 'last') return {id, text: q ? F.n(q.last, F.dp(r.sym)) : '—', cls: 'num wl-c wl-last' + fl};
return {id, text: !q ? '' : id === 'chg' ? F.sg(q.chg) : F.pct(q.chgPct), cls: 'num wl-c wl-chg ' + (q && q.chgPct >= 0 ? 'up' : 'down')};
};
const headVals = (A, S, l, lc) => {
const s = S.sort[l.id], fig = figOf(l), dg = S.drag;
const cols = lc.ids.map((id, i) => {
const by = id === 'chg' && fig ? 'fig' : id, label = by === 'fig' ? fig[0] : COLS[id].label, on = !!s && s.by === by, sizing = !!dg && dg.kind === 'size' && dg.id === id, moving = !!dg && dg.kind === 'move' && dg.id === id;
return {label, k: 'wl-th-' + id, gk: 'wl-gr-' + id, cls: 'wl-th' + (i ? ' num' : '') + (on ? ' wl-by' : '') + (moving ? ' wl-src' : '') + (dg && dg.kind === 'move' && dg.at === i && !moving ? ' wl-drop' + (dg.at < lc.ids.indexOf(dg.id) ? 'l' : 'r') : ''),
arrow: 'wl-arr' + (on ? (s.dir > 0 ? ' asc' : ' desc') : ''), tip: dg ? '' : on ? (s.dir === firstDir(by) ? 'Turn the order round' : 'Back to ' + sortsOf(l)[0][1]) : 'Sort by ' + sortsOf(l).find(x => x[0] === by)[1], grip: i > 0, showW: sizing, wText: sizing ? dg.text : '',
down: e => headDown(A, e, l, id, by, i, lc),
size: e => {if (e.stopPropagation) e.stopPropagation(); sizeDown(A, e, id, lc);},
reset: e => {if (e.stopPropagation) e.stopPropagation(); W(A, x => {const ws = {...x.widths}; delete ws[id]; return {widths: ws};});}};
});
const own = S.cols.join() !== DEF.join() || Object.keys(S.widths).length > 0;
return {cols, colStyle: 'grid-template-columns: ' + lc.tpl, headMenu: e => A.do.ctx(e, [{label: 'Reset Columns', off: !own, why: 'The columns are as Keel sets them.', run: () => W(A, {cols: DEF, widths: {}})}]),
chip: dg && dg.kind === 'move' && dg.moved ? {on: true, label: COLS[dg.id].label, style: 'left: ' + Math.round(dg.x) + 'px'} : {on: false}};
};
const headDown = (A, e, l, id, by, i, lc) => {
if (e.button > 0) return;
const head = e.currentTarget && e.currentTarget.parentNode, hb = head && head.getBoundingClientRect ? head.getBoundingClientRect() : null, x0 = hb ? hb.left : 0, k = hb && hb.width ? hb.width / head.offsetWidth || 1 : 1;
let mids = null;
A.drag(e, {threshold: 4,
start: () => {if (id === 'sym') return; mids = [...head.children].map(h => {const r = h.getBoundingClientRect(); return (r.left + r.width / 2 - x0) / k;}); W(A, {drag: {kind: 'move', id, at: i, x: 0, moved: true}});},
move: m => {if (id === 'sym' || !mids) return; const x = (m.e.clientX - x0) / k; let at = 1; mids.forEach((mx, j) => {if (j >= 1 && x > mx) at = j;}); W(A, {drag: {kind: 'move', id, at: Math.max(1, Math.min(lc.ids.length - 1, at)), x, moved: true}});},
end: r => {
const d = SW(A).drag;
if (!r.moved) {setSort(A, l.id, nextSort(SW(A).sort[l.id], by)); return;}
W(A, x => {if (r.cancelled || !d || id === 'sym') return {drag: null}; const c = x.cols.slice(), to = c.indexOf(lc.ids[d.at]); c.splice(c.indexOf(id), 1); c.splice(Math.max(1, to), 0, id); return {cols: c, drag: null};});
}});
};
const sizeDown = (A, e, id, lc) => {
const w0 = wOf(SW(A), id), top = Math.min(COLS[id].max, w0 + lc.room), keep = SW(A).widths;
A.drag(e, {threshold: 1, cursor: 'col-resize',
move: m => {const w = w0 - m.dx, v = Math.round(Math.max(COLS[id].min, Math.min(top, w))); W(A, x => ({widths: {...x.widths, [id]: v}, drag: {kind: 'size', id, text: w < COLS[id].min ? 'min' : w > top ? (top < COLS[id].max ? 'no room' : 'max') : v + ' px'}}));},
end: r => W(A, r.cancelled ? {widths: keep, drag: null} : {drag: null})});
};

// ---- the values
const vals = (A, o) => {
const st = A.st, S = st.watchlist, opts = o || {}, ls = visible(A), l = current(A, ls), sel = st.sel, can = A.can.trade, c = st.conn, rp = st.replay, bw = (opts.box && opts.box.w) || 264;
if (!l) return {cls: 'wl', secs: [], tOn: true, tName: 'No Lists', tCls: 'btn plain wl-ttl', tIb: false, tPick: e => A.do.pop('watchlist.pick', e), tMenu: e => A.do.pop('watchlist.pick', e),
plusCls: 'btn plain sm icon off', plusWhy: 'Make a list first.', renaming: false, adding: false, cols: [], chip: {on: false}, empty: false, frozen: false, replay: false, holding: false, note: KA.note(A, 'lists'), add: {on: false}, pk: pkVals(A, ls, null), mg: mgVals(A)};
const lc = layoutCols(S, bw, (S.sort[l.id] || {}).by), selSym = sel && sel.kind === 'symbol' ? sel.id : null;
const secs = A.memo('wl.secs', [ls, l.id, selSym, S, can.ok, can.why, c.up, rp.on, st.tick, bw], () => {
const scan = scanOf(l), fig = figOf(l), rows = rowsOf(A, l, S), by = sortOf(S, l.id), mv = mvOf(S, 'sym');
order = {[l.id]: rows.map(r => r.sym)};
return [{id: l.id, open: true, rows: rows.map((r, i) => {
const q = r.q, cur = r.sym === selSym, last = q ? q.last : null, p = seen.get(r.sym);
if (q && p != null && p !== last && !rp.on && c.up) flash.set(r.sym, {dir: last > p ? 'u' : 'd', n: st.tick});
if (q) seen.set(r.sym, last);
const f = flash.get(r.sym), fl = f && f.n === st.tick ? ' wl-fl-' + f.dir + (st.tick % 2) : '', x = scan && scan.find(z => z.sym === r.sym);
return {sym: r.sym, k: 'wl-r-' + l.id + '-' + r.sym, i, more: cur,
cls: 'side-row wl-row' + (cur ? ' cur' : '') + (q && q.frozen ? ' wl-fz' : '') + KA.pressCls(mv, i), style: 'grid-template-columns: ' + lc.tpl + '; ' + KA.pressSty(mv, i),
dot: 'wl-dot' + (r.held ? ' on' : ''), dotTip: r.held ? 'You hold ' + r.sym : '', alert: r.alert, alertTip: 'An alert is set on ' + r.sym, parked: !!r.parked, delayed: !!(q && q.dataType === 'delayed'),
cells: lc.ids.slice(1).map(id => cellOf(id, r, q, fl, fig && x ? fig[2](x) : '')),
down: e => (l.scanner || by ? refuse(A, e, l, by) : press(A, e, 'sym', l.id, i, '.wl-rows', to => A.do.symArrange(l.id, KA.moved(order[l.id], i, to)))),
pick: () => {A.do.select('symbol', r.sym); A.do.symbol(r.sym);},
open: () => A.do.symbol(r.sym, {page: 'trade'}),
menu: e => {A.do.select('symbol', r.sym); A.do.ctx(e, rowMenu(A, l, r.sym));}};
})}];
});
const fz = !c.up && !rp.on, renaming = S.ren === l.id, adding = !renaming && !!S.addOn && !l.auto && !l.scanner, fixed = l.auto || !!l.scanner, open = !!st.ui.pop && st.ui.pop.id === 'watchlist.pick', live = sortOf(S, l.id);
return {cls: 'wl' + (mvOf(S, 'sym') ? ' cr-mv' : ''), secs, ...headVals(A, S, l, lc),
tOn: !renaming && !adding, tName: l.name, tCls: 'btn plain wl-ttl' + (open ? ' act' : ''), tTip: open ? '' : 'Show another list (Left, Right)', tIb: !!l.scanner, tIbTip: 'IB scanner · ' + scanName(l.scanner) + ' · top 50 results (IB’s limit)',
tPick: e => {W(A, {hi: ls.indexOf(l)}); A.do.pop('watchlist.pick', e); see(A, 'wl-pk-' + l.id);}, tMenu: e => A.do.ctx(e, secMenu(A, l)),
plusCls: 'btn plain sm icon' + (fixed ? ' off' : ''), plusTip: fixed ? '' : 'Add a symbol to ' + l.name + ' (A)', plusWhy: fixed ? fillWhy(l) : '', plusDown: e => {if (adding) e.preventDefault();}, plus: () => {if (adding) closeAdd(A); else if (!fixed) openAdd(A);},
renaming, renText: S.renText, ...renH(A, l.id, l.name, 'ren', 'renText'), adding, addHint: 'Add to ' + l.name, q: S.q,
empty: !secs[0].rows.length, emptyText: fixed ? 'Nothing here yet.' : 'This list is empty. Add a symbol with +.',
frozen: fz, frozenText: fz ? A.T.frozenSince(hm(c.lostAt)) + ' ' + F.tzName() : '', frozenTip: 'Not connected: prices show their last values', replay: rp.on, replayText: rp.on ? 'As of ' + F.dateTime(rp.minute < 0 ? rp.day - 1 : rp.day, rp.minute < 0 ? rp.minute + 1440 : rp.minute, {style: 'short', tz: true}) : '',
holding: !!live && LIVE.test(live.by) && !!S.hold && !!S.hold[l.id], note: {on: false}, add: addVals(A), pk: pkVals(A, ls, l), mg: mgVals(A),
onQ: e => {const v = e.target.value, el = e.target.closest ? e.target.closest('label') : null; W(A, {q: v}); const p = st.ui.pop, up = p && p.id === 'watchlist.add'; if (v && !up) A.do.pop('watchlist.add', el || e); if (!v && up) A.do.pop(null);},
onQBlur: () => closeAdd(A),
enter: () => {if (live && LIVE.test(live.by)) W(A, {hold: {[l.id]: order[l.id]}});}, leave: () => {if (SW(A).hold) W(A, {hold: null});}};
};
// the popover of lists: a click shows a list, a drag puts the lists in order, a right click has that list's commands; the foot has what concerns all lists
const pkVals = (A, ls, cur) => {
const st = A.st, p = st.ui.pop, S = st.watchlist;
if (!p || p.id !== 'watchlist.pick') return {on: false};
const mv = mvOf(S, 'pk'), ids = ls.map(l => l.id), h = (ls.length > 14 ? 13.5 : ls.length) * 30; // half a row shows that there are more
return {on: true, ...KA.place(A, {w: 236, h: h + 101}, {side: 'bottom', align: 'start', tip: false}), listStyle: 'height: ' + h + 'px', cls: 'wl-pl scroll-y' + (mv ? ' cr-mv' : ''),
rows: ls.map((l, i) => ({k: 'wl-pk-' + l.id, name: l.name, count: String(l.syms.length), ib: !!l.scanner, cls: 'row wl-pkr' + (l === cur ? ' wl-now' : '') + (S.hi === i && !mv ? ' hov' : '') + KA.pressCls(mv, i), sty: KA.pressSty(mv, i),
pick: () => {show(A, l.id); A.do.pop(null);}, menu: e => A.do.ctx(e, secMenu(A, l)), down: e => press(A, e, 'pk', l.id, i, '.wl-pl', to => {W(A, {hi: to}); KA.moveList(A, ids, i, to);})})),
newList: () => newList(A), scan: e => {const t = e.currentTarget, root = t.closest('[data-root]'), b = root ? KU.box(t, root, 1440) : {x: 200, y: 400, w: 0}; A.do.ctx({x: b.x + b.w - 4, y: b.y - 5}, scanMenu(A));} /* beside the row, as a submenu */, manage: () => A.do.sheet('watchlist.lists')};
};
const closeAdd = A => {if (!SW(A).addOn) return; W(A, {addOn: false, q: ''}); const p = A.st.ui.pop; if (p && p.id === 'watchlist.add') A.do.pop(null);};
const target = A => {const ls = A.st.lists.items, l = ls.find(x => x.id === A.st.lists.sel); return l && !l.auto && !l.scanner ? l : ls.find(x => !x.auto && !x.scanner && !A.st.lists.hidden.includes(x.id)) || null;};
// openAdd(A): the field for a new symbol takes the place of the list's name. An automatic list on screen gives way to the first list of the user
const openAdd = A => {const t = target(A); if (!t) return newList(A), true; if (t.id !== A.st.lists.sel) show(A, t.id); inView(A); W(A, {addOn: true, q: '', ren: null}); focusIn(A, 'wl-add-in'); return true;};
const addVals = A => {
const st = A.st, p = st.ui.pop;
if (!p || p.id !== 'watchlist.add') return {on: false};
const q = st.watchlist.q.trim(), t = target(A), rs = q ? KD.search(q, 8) : [];
const rows = rs.map((r, i) => {const has = !!t && t.syms.includes(r.sym); return {sym: r.sym, name: has ? 'Already in ' + t.name : r.name, kind: KIND[r.type] || r.type, k: 'wl-a-' + r.sym,
cls: 'row wl-prow' + (has ? ' wl-off' : i === firstFree(rs, t) ? ' cur' : ''), tip: has ? '' : 'Add ' + r.sym + ' to ' + (t ? t.name : ''), pick: e => {if (e && e.preventDefault) e.preventDefault(); if (!has) addSym(A, r.sym);}};});
return {on: true, ...KA.place(A, {w: 300, h: 12 + Math.max(1, rows.length) * 30}, {side: 'bottom', align: 'start', tip: false}), rows, none: !rows.length, noneText: q ? 'No stock, ETF or index matches “' + q + '”.' : 'Type a symbol or a company name.'};
};
const firstFree = (rs, t) => rs.findIndex(r => !t || !t.syms.includes(r.sym));
const addSym = (A, sym) => {const t = target(A); if (t && A.do.listAdd(t.id, sym)) {W(A, {q: ''}); A.do.pop(null); see(A, 'wl-r-' + t.id + '-' + sym); return true;} return false;}; // the field stays: the next symbol can be typed
const mgVals = A => {
const st = A.st, sh = st.ui.sheet;
if (!sh || sh.id !== 'watchlist.lists') return {on: false};
const S = st.watchlist, all = KA.lists(A), ids = all.map(l => l.id), mv = mvOf(S, 'mg');
return {on: true, cls: 'wl-mg' + (mv ? ' cr-mv' : ''), note: KA.note(A, 'lists'), rows: all.map((l, i) => {
const renaming = S.mgRen === l.id;
return {k: 'wl-mg-' + l.id, gk: 'wl-mg-g-' + l.id, rk: 'wl-mg-r-' + l.id, dk: 'wl-mg-x-' + l.id, sk: 'wl-mg-s-' + l.id,
cls: 'wl-mgrow' + (S.mgFocus === l.id ? ' wl-mgfoc' : '') + KA.pressCls(mv, i), sty: KA.pressSty(mv, i), name: l.name + (l.scanner ? ' (IB scanner)' : ''), count: String(l.syms.length), auto: !!l.auto, mine: !l.auto,
showName: !renaming, renaming, renText: S.mgText, showText: l.hidden ? 'Hidden' : 'Shown', swCls: 'sw' + (l.hidden ? '' : ' on'), swTip: (l.hidden ? 'Show ' : 'Hide ') + l.name,
toggle: () => A.do.listHide(l.id), focus: () => W(A, {mgFocus: l.id}),
ren: () => {if (!l.auto) {W(A, {mgRen: l.id, mgText: l.name}); focusIn(A, 'wl-mg-ren');}},
...renH(A, l.id, l.name, 'mgRen', 'mgText'),
del: () => askDelete(A, l),
drag: e => {if (renaming) return; W(A, {mgFocus: l.id}); press(A, e, 'mg', l.id, i, '.wl-mg', to => KA.moveList(A, ids, i, to));}};
}), done: () => {W(A, {mgRen: null}); A.do.sheet(null);}};
};
const inMe = t => !!t && (t.closest ? !!t.closest('[data-wl]') : !!t.wl);
const key = (A, e) => {
const st = A.st, S = st.watchlist, p = st.ui.pop, sh = st.ui.sheet, up = e.key === 'ArrowUp', dn = e.key === 'ArrowDown';
if (p && p.id === 'watchlist.add' && e.key === 'Enter') {const t = target(A), r = KD.search(S.q.trim(), 8).find(x => !t || !t.syms.includes(x.sym)); if (r) addSym(A, r.sym); return true;}
if (p && p.id === 'watchlist.pick' && !e.metaKey && !e.ctrlKey) {
const ls = visible(A), n = ls.length, i = Math.max(0, Math.min(n - 1, S.hi)), d = up ? -1 : 1;
if ((up || dn) && e.altKey) {if (i + d >= 0 && i + d < n && KA.moveList(A, ls.map(l => l.id), i, i + d)) W(A, {hi: i + d}); return true;}
if (up || dn) {const j = (i + d + n) % n; W(A, {hi: j}); see(A, 'wl-pk-' + ls[j].id); return true;}
if (e.key === 'Enter') {show(A, ls[i].id); A.do.pop(null); return true;}
if (/^[\w%]$/.test(e.key)) {const j = ls.findIndex(l => l.name.toLowerCase().startsWith(e.key.toLowerCase())); if (j >= 0) {W(A, {hi: j}); see(A, 'wl-pk-' + ls[j].id);} return true;}
return false;
}
if (sh && sh.id === 'watchlist.lists') {if (e.altKey && (up || dn) && S.mgFocus) {A.do.listMove(S.mgFocus, up ? -1 : 1); return true;} return false;}
if (p || sh || st.ui.alert || !inMe(e.target) || KU.typing(e) || e.metaKey || e.ctrlKey) return false;
const l = current(A), sec = vals(A, {}).secs[0]; if (!l || !sec) return false;
const sym = st.sel && st.sel.kind === 'symbol' ? st.sel.id : null, rows = sec.rows, i = rows.findIndex(r => r.sym === sym);
if (e.altKey && (up || dn)) {const j = i + (up ? -1 : 1); if (i >= 0 && !l.scanner && !sortOf(S, l.id) && j >= 0 && j < rows.length) A.do.symArrange(l.id, KA.moved(rows.map(r => r.sym), i, j)); return true;}
if (up || dn) {const r = rows[Math.max(0, Math.min(rows.length - 1, i < 0 ? 0 : i + (dn ? 1 : -1)))]; if (r) r.pick(); return true;}
if (!e.altKey && !e.shiftKey && /^Arrow(Left|Right)$/.test(e.key)) return walk(A, e.key === 'ArrowLeft' ? -1 : 1);
if (e.key === 'Enter' && sym) {A.do.symbol(sym, {page: 'trade'}); return true;}
if ((e.key === 'Backspace' || e.key === 'Delete') && i >= 0) {if (!l.auto && !l.scanner) A.do.listRemove(l.id, sym); else A.do.note({where: 'lists', text: fillWhy(l) + ' Its symbols cannot be removed.', kind: 'warn'}); return true;}
return false;
};
return {vals, key, sortRows, nextSort, clampW, COLS, rowMenu, secMenu, scanMenu, newList, openAdd, target, layoutCols, show};
})();
KA.part('watchlist', {
init: () => ({q: '', addOn: false, sort: {}, hold: null, ren: null, renText: '', next: false, cols: ['sym', 'last', 'chg', 'pct'], widths: {}, hi: 0, mgFocus: null, mgRen: null, mgText: '', drag: null, mv: null}),
vals: (A, o) => WL.vals(A, o),
key: (A, e) => WL.key(A, e),
cmd: (A, id) => {if (id === 'newList') {WL.newList(A); return true;} if (id === 'addSymbol' && A.st.nav.page !== 'charts') return WL.openAdd(A); return false;},
esc: A => {const S = A.st.watchlist; if (S.ren || S.mgRen || S.addOn) {A.put('watchlist', {ren: null, mgRen: null, addOn: false, q: ''}); return true;} return false;},
});
