/* Keel app kit, part "watchlist": the lists of symbols. Fragments main, overlay. CSS prefix wl-.
Options {layout: 'sections' | 'tabs', add: true | false}. Slice st.watchlist:
{q, coll: {listId: true}, sort: {listId: {by, dir}}, hold: {listId: [syms]} | null, ren: listId | null, renText, cols, widths, mgFocus, mgRen, mgText}
Popover watchlist.add, sheet watchlist.lists. Lists are core's (KA.lists, A.do.list*); selection is core's (select('symbol', sym)). */
const WL = (() => {
const W = (A, x) => A.put('watchlist', x), SW = A => A.st.watchlist, F = KD.fmt, KIND = {STK: 'Stock', ETF: 'ETF', IND: 'Index'}, SORTS = [['my', 'My Order'], ['sym', 'Symbol'], ['last', 'Last'], ['pct', 'Change %']];
const COLS = {sym: {label: 'Symbol', min: 72, max: 160, w: 84}, last: {label: 'Last', min: 48, max: 132, w: 64}, chg: {label: 'Chg', min: 44, max: 120, w: 56}, pct: {label: 'Chg %', min: 52, max: 120, w: 64}};
const seen = new Map(), flash = new Map(); // last price per symbol, and the flash of its last change {dir, n}
let order = {}; // the order each list was drawn in, for "order held while you point here"
const hm = t => String(t || '').replace(/:\d\d (?=[AP]M)/, ' ');
const scanOf = l => l.scanner && KD.SCANNERS[l.scanner] ? KD.SCANNERS[l.scanner] : null;
const scanName = id => {const n = KD.SCANNER_NAMES; const x = Array.isArray(n) ? n.find(s => s.id === id || s.code === id) : n && n[id]; return x ? (x.name || x.label || x) : id;};
const sortRows = (rows, by, dir) => {
if (!by || by === 'my') return rows;
const key = r => (by === 'sym' ? r.sym : !r.q ? -Infinity : by === 'last' ? r.q.last : by === 'chg' ? r.q.chg : r.q.chgPct), d = dir || 1;
return rows.slice().sort((a, b) => {const x = key(a), y = key(b); return (x < y ? -1 : x > y ? 1 : 0) * d;});
};
const nextSort = (cur, by) => (!cur || cur.by !== by ? {by, dir: 1} : cur.dir === 1 ? {by, dir: -1} : {by: 'my', dir: 1});
const clampW = (col, w) => Math.max(COLS[col].min, Math.min(COLS[col].max, Math.round(w)));
const rowMenu = (A, l, sym) => {
const d = A.do, y = KD.SY[sym], idx = !y.tradable, can = A.can.trade, lists = KA.lists(A).filter(x => !x.auto && !x.scanner && x.id !== l.id), q = A.q(sym);
const ixWhy = 'An index cannot be traded. Trade its ETF or its options.', trade = side => idx ? {label: side === 'BUY' ? 'Buy…' : 'Sell…', off: true, why: ixWhy} : !can.ok ? {label: side === 'BUY' ? 'Buy…' : 'Sell…', off: true, why: can.why} : {label: side === 'BUY' ? 'Buy…' : 'Sell…', run: () => d.ticket({sym, side})};
const fixed = l.auto || !!l.scanner;
return [
{label: 'Open in Charts', run: () => d.symbol(sym, {page: 'charts'})},
idx ? {label: 'Option Chain', off: true, why: ixWhy + ' ' + y.proxy + ' has a chain.'} : {label: 'Option Chain', run: () => d.symbol(sym, {page: 'trade', view: 'options'})},
{sep: true}, trade('BUY'), trade('SELL'),
q ? {label: 'Set Alert at +3%', run: () => d.alertAt(sym, Math.round(q.last * 103) / 100)} : {label: 'Set Alert at +3%', off: true, why: 'No price yet.'},
{sep: true},
lists.length ? {label: 'Move to List', sub: lists.map(t => ({label: t.name, off: t.syms.includes(sym), why: 'Already in ' + t.name + '.', run: () => {d.listAdd(t.id, sym); if (!fixed) d.listRemove(l.id, sym);}}))} : {label: 'Move to List', off: true, why: 'Make a list of your own first.'},
fixed ? {label: 'Remove from List', off: true, why: l.scanner ? 'IB’s scanner decides what this list holds.' : l.name + ' is automatic: Keel fills it.'} : {label: 'Remove from List', run: () => d.listRemove(l.id, sym)},
];
};
const askDelete = (A, l) => {
if (!l.syms.length) return A.do.listDelete(l.id);
const n = l.syms.length;
return A.do.alert({title: 'Delete the list ' + l.name + '?', text: 'Its ' + n + ' symbol' + (n === 1 ? '' : 's') + ' stay in your other lists. The Charts set of the same name goes too.',
buttons: [{label: 'Cancel', role: 'cancel'}, {label: 'Delete List', role: 'danger', run: () => A.do.listDelete(l.id)}]});
};
const focusIn = (A, k) => A.after('wl.focus', 30, () => {const el = typeof document !== 'undefined' && document.querySelector('[data-k=' + k + ']'); if (el) {el.focus(); if (el.select) el.select();}});
const newList = A => {if (A.do.listNew('New List')) {const id = A.st.lists.sel; W(A, s => ({ren: id, renText: 'New List', coll: {...s.coll, [id]: false}})); focusIn(A, 'wl-ren');}};
const secMenu = (A, l, all) => {
const S = SW(A), d = A.do, s = S.sort[l.id] || {by: 'my'}, i = all.findIndex(x => x.id === l.id), fixed = l.auto;
const sc = KD.SCANNERS, names = Object.keys(sc);
return [
{label: 'Sort By', sub: SORTS.map(([by, label]) => ({label, chk: (s.by || 'my') === by, run: () => W(A, x => ({sort: {...x.sort, [l.id]: {by, dir: by === 'pct' || by === 'last' ? -1 : 1}}, hold: null}))}))},
fixed ? {label: 'Hide', run: () => d.listHide(l.id, true)} : {label: 'Rename', run: () => {W(A, {ren: l.id, renText: l.name}); focusIn(A, 'wl-ren');}},
i > 0 ? {label: 'Move Up', run: () => d.listMove(l.id, -1)} : {label: 'Move Up', off: true, why: 'This list is already first.'},
i < all.length - 1 ? {label: 'Move Down', run: () => d.listMove(l.id, 1)} : {label: 'Move Down', off: true, why: 'This list is already last.'},
{sep: true},
{label: 'New List…', run: () => newList(A)},
{label: 'New Scanner List', sub: names.map(id => ({label: scanName(id), run: () => d.listNew(scanName(id), {syms: sc[id].map(r => r.sym).filter(x => KD.SY[x]), scanner: id})}))},
{label: 'Manage Lists…', run: () => d.sheet('watchlist.lists')},
{sep: true},
fixed ? {label: 'Delete List…', off: true, why: l.name + ' is automatic: hide it instead.'} : {label: 'Delete List…', danger: true, run: () => askDelete(A, l)},
];
};
const rowsOf = (A, l, S) => {
const s = S.sort[l.id], held = S.hold && S.hold[l.id];
if (held) {const m = new Map(l.rows.map(r => [r.sym, r])); const a = held.map(x => m.get(x)).filter(Boolean); return a.concat(l.rows.filter(r => !held.includes(r.sym)));}
return sortRows(l.rows, s && s.by, s && s.dir);
};
const renH = (A, id, cur, rk, tk) => ({
renType: e => W(A, {[tk]: e.target.value}),
renKey: e => {if (e.key === 'Enter') {e.preventDefault(); A.do.listRename(id, SW(A)[tk]); W(A, {[rk]: null});} else if (e.key === 'Escape') {e.preventDefault(); e.stopPropagation(); W(A, {[rk]: null, [tk]: cur});}},
renBlur: () => {if (SW(A)[rk] === id) {A.do.listRename(id, SW(A)[tk]); W(A, {[rk]: null});}},
});
const ren = (A, id, cur) => renH(A, id, cur, 'ren', 'renText');
const tabW = name => Math.round(name.length * 7 + 22);
const fitTabs = (names, w, selIdx) => {
const more = 44, shown = [];
let used = 0;
for (let i = 0; i < names.length; i++) {const t = tabW(names[i]), room = w - (i < names.length - 1 ? more : 0); if (used + t > room) break; shown.push(i); used += t;}
if (shown.length === names.length) return {shown, rest: []};
while (shown.length && used + more > w) used -= tabW(names[shown.pop()]);
if (selIdx >= 0 && !shown.includes(selIdx)) {while (shown.length && used - tabW(names[shown[shown.length - 1]]) + tabW(names[selIdx]) + more > w) used -= tabW(names[shown.pop()]); if (shown.length) used -= tabW(names[shown.pop()]); shown.push(selIdx);}
return {shown, rest: names.map((n, i) => i).filter(i => !shown.includes(i))};
};
const layoutCols = (S, w) => {
const ids = S.cols, ws = ids.map((id, i) => (i === ids.length - 1 ? null : (S.widths[id] || COLS[id].w)));
const fixed = ws.reduce((a, x) => a + (x || 0), 0), last = Math.max(COLS[ids[ids.length - 1]].min, w - 24 - fixed);
return {ids, ws, last, room: w - 24 - fixed - COLS[ids[ids.length - 1]].min, tpl: ws.map(x => (x == null ? 'minmax(0, 1fr)' : x + 'px')).join(' ')};
};
const cellOf = (id, r, q, fl) => {
const up = q && q.chgPct >= 0, cl = 'num wl-c ' + (up ? 'up' : 'down');
if (id === 'last') return {id, text: q ? F.n(q.last, F.dp(r.sym)) : '—', cls: 'num wl-c wl-last' + fl};
if (id === 'chg') return {id, text: q ? F.sg(q.chg) : '', cls: cl};
return {id, text: q ? F.pct(q.chgPct) : '', cls: cl + ' wl-chg'};
};
const headMenu = (A, S) => {
const d = (id, dir) => W(A, x => {const c = x.cols.slice(), i = c.indexOf(id), j = i + dir; if (j < 1 || j >= c.length) return {}; c.splice(j, 0, c.splice(i, 1)[0]); return {cols: c};});
const wd = (id, dw) => W(A, x => ({widths: {...x.widths, [id]: clampW(id, (x.widths[id] || COLS[id].w) + dw)}}));
return [{head: 'Columns'}].concat(S.cols.slice(1).map((id, k) => ({label: COLS[id].label, sub: [
k > 0 ? {label: 'Move Left', run: () => d(id, -1)} : {label: 'Move Left', off: true, why: 'Symbol stays first.'},
k < S.cols.length - 2 ? {label: 'Move Right', run: () => d(id, 1)} : {label: 'Move Right', off: true, why: 'Already last.'},
{sep: true}, {label: 'Wider', run: () => wd(id, 8)}, {label: 'Narrower', run: () => wd(id, -8)}]})), [{sep: true}, {label: 'Reset Columns', run: () => W(A, {cols: ['sym', 'last', 'chg', 'pct'], widths: {}})}]);
};
const vals = (A, o) => {
const st = A.st, S = st.watchlist, opts = o || {}, tabs = opts.layout === 'tabs', all = KA.lists(A), sel = st.sel, can = A.can.trade, c = st.conn, rp = st.replay;
const bw = (opts.box && opts.box.w) || (tabs ? 300 : 220), selSym = sel && sel.kind === 'symbol' ? sel.id : null, wide = bw >= 260;
const shownL = all.filter(l => !l.hidden), curL = shownL.find(l => l.id === st.lists.sel) || shownL[0];
const lc = tabs ? layoutCols(S, bw) : null;
const secs = A.memo('wl.secs' + (tabs ? 't' : '') + (wide ? 'w' : ''), [all, selSym, S, can.ok, can.why, st.lists.sel, c.up, rp.on, st.tick, bw], () => {
const shown = tabs ? (curL ? [curL] : []) : shownL, selList = selSym ? (shown.find(l => l.id === st.lists.sel && l.syms.includes(selSym)) || shown.find(l => l.syms.includes(selSym))) : null;
order = {};
return shown.map(l => {
const open = tabs || !S.coll[l.id], scan = scanOf(l), rows = rowsOf(A, l, S), mine = selList && selList.id === l.id;
order[l.id] = rows.map(r => r.sym);
const vis = rows.map((r, i) => {
const q = r.q, on = mine && r.sym === selSym, last = q ? q.last : null, p = seen.get(r.sym);
if (q && p != null && p !== last && !rp.on && c.up) flash.set(r.sym, {dir: last > p ? 'u' : 'd', n: st.tick});
if (q) seen.set(r.sym, last);
const f = flash.get(r.sym), fl = f && f.n === st.tick ? ' wl-fl-' + f.dir + (st.tick % 2) : '';
const x = scan && scan.find(z => z.sym === r.sym);
return {sym: r.sym, k: 'wl-r-' + l.id + '-' + r.sym, i,
cls: 'side-row wl-row' + (tabs ? ' wl-grid' : '') + (on ? ' cur' : '') + (q && q.frozen ? ' wl-fz' : ''), style: tabs ? 'grid-template-columns: ' + lc.tpl : '',
dot: 'wl-dot' + (r.held ? ' on' : ''), dotTip: r.held ? 'You hold ' + r.sym : '',
alert: r.alert, alertTip: 'An alert is set on ' + r.sym, parkedTag: !!r.parked && wide, parkedIc: !!r.parked && !wide, delayed: !!(q && q.dataType === 'delayed'), marks: !(on && (!wide || tabs)),
scan: !!x, extra: x ? x.extra : '', extraTip: 'The scanner’s own figure (' + scanName(l.scanner) + ')',
cells: tabs ? S.cols.slice(1).map(id => cellOf(id, r, q, fl)) : [cellOf('last', r, q, fl), cellOf('pct', r, q, fl)],
more: on, moreTip: 'Show the commands for ' + r.sym,
pick: () => {A.do.listSelect(l.id); A.do.select('symbol', r.sym); A.do.symbol(r.sym);},
open: () => A.do.symbol(r.sym, {page: 'trade'}),
menu: e => {A.do.listSelect(l.id); A.do.select('symbol', r.sym); A.do.ctx(e, rowMenu(A, l, r.sym));}};
});
const renaming = S.ren === l.id, toggle = () => W(A, x => ({coll: {...x.coll, [l.id]: !x.coll[l.id]}}));
return {id: l.id, head: !tabs, name: l.name, k: 'wl-h-' + l.id, dk: 'wl-d-' + l.id, nk: 'wl-n-' + l.id, mk: 'wl-m-' + l.id, ck: 'wl-c-' + l.id,
hcls: 'wl-h' + (mine ? ' wl-hsel' : ''), dcls: 'disc' + (open ? ' open' : ''), dtip: open ? 'Collapse ' + l.name : 'Expand ' + l.name,
showName: !renaming, renaming, renText: S.renText, ...ren(A, l.id, l.name), ren: l.auto || l.scanner ? () => {} : () => {W(A, {ren: l.id, renText: l.name}); focusIn(A, 'wl-ren');},
count: String(l.syms.length), moreCls: 'btn mini plain icon wl-more' + (mine ? ' wl-show' : ''),
menu: e => A.do.ctx(e, secMenu(A, l, all)), toggle, scan: !!l.scanner, scanName: scanName(l.scanner),
open, rows: vis, empty: open && !vis.length, emptyText: l.auto ? 'Nothing here yet.' : 'Empty. Type a symbol in Add symbol above to fill this list.'};
});
});
const fz = !c.up && !rp.on, add = addVals(A), tv = tabs ? tabsVals(A, S, shownL, curL, bw, lc, all) : {};
return {cls: 'wl ' + (tabs ? 'wl-tabsl' : 'wl-secs'), q: S.q, secs, tabsOn: tabs, ...tv, frozen: fz, frozenText: fz ? A.T.frozenSince(hm(c.lostAt)) + ' ET' : '', frozenTip: 'Not connected: prices show their last values',
replay: rp.on, replayText: rp.on ? 'As of ' + KD.fmt.dayShort(rp.day) + ', ' + F.hm(rp.minute) + ' ET' : '',
holding: !!S.hold && Object.keys(S.hold).some(id => S.sort[id] && S.sort[id].by !== 'my'),
note: KA.note(A, 'lists'), add, mg: mgVals(A), al: alVals(A),
onQ: e => {const v = e.target.value, el = e.target.closest ? e.target.closest('label') : null; W(A, {q: v}); const p = st.ui.pop; if (v && (!p || p.id !== 'watchlist.add')) A.do.pop('watchlist.add', el || e); if (!v && p && p.id === 'watchlist.add') A.do.pop(null);},
onQFocus: () => {},
newList: () => newList(A),
enter: () => W(A, {hold: {...order}}), leave: () => {if (SW(A).hold) W(A, {hold: null});},
};
};
const tabsVals = (A, S, shownL, curL, bw, lc, all) => {
const names = shownL.map(l => l.name), si = shownL.indexOf(curL), fit = fitTabs(names, bw - 16, si), dg = S.drag;
const tabs = fit.shown.map(i => {const l = shownL[i]; return {name: l.name, k: 'wl-t-' + l.id, cls: 'wl-tab' + (l === curL ? ' on' : ''), pick: () => A.do.listSelect(l.id), menu: e => {A.do.listSelect(l.id); A.do.ctx(e, secMenu(A, l, all));}, ren: () => {}};});
const moreMenu = e => A.do.ctx(e, fit.rest.map(i => ({label: shownL[i].name, chk: shownL[i] === curL, run: () => A.do.listSelect(shownL[i].id)})).concat([{sep: true}, {label: 'New List…', run: () => newList(A)}, {label: 'Manage Lists…', run: () => A.do.sheet('watchlist.lists')}]));
const sort = curL && S.sort[curL.id];
const cols = lc.ids.map((id, i) => {
const last = i === lc.ids.length - 1, by = id, s = sort && sort.by === by ? sort.dir : 0, w = last ? lc.last : lc.ws[i];
const sizing = dg && dg.kind === 'size' && dg.id === id, moving = dg && dg.kind === 'move' && dg.id === id;
return {label: COLS[id].label, k: 'wl-th-' + id, gk: 'wl-gr-' + id, cls: 'wl-th' + (id === 'sym' ? '' : ' num') + (moving ? ' wl-src' : '') + (dg && dg.kind === 'move' && dg.at === i && !moving ? ' wl-drop' + (dg.at < lc.ids.indexOf(dg.id) ? 'l' : 'r') : ''),
arrow: s ? 'wl-arr ' + (s > 0 ? 'asc' : 'desc') : 'wl-arr', tip: 'Sort by ' + COLS[id].label + (id === 'sym' ? '' : '; drag sideways to move'), grip: !last,
showW: sizing, wText: sizing ? dg.text : '',
down: e => headDown(A, e, id, i, lc),
size: e => {if (e.stopPropagation) e.stopPropagation(); sizeDown(A, e, id, w, lc);},
reset: e => {if (e.stopPropagation) e.stopPropagation(); W(A, x => {const ws = {...x.widths}; delete ws[id]; return {widths: ws};});}};
});
return {tabs, moreOn: fit.rest.length > 0, moreLabel: '+' + fit.rest.length, moreCls: 'btn sm plain wl-tabmore', moreMenu, cols, colStyle: 'grid-template-columns: ' + lc.tpl,
headMenu: e => A.do.ctx(e, headMenu(A, S)), chip: dg && dg.kind === 'move' && dg.moved ? {on: true, label: COLS[dg.id].label, style: 'left: ' + Math.round(dg.x) + 'px'} : {on: false}};
};
const headDown = (A, e, id, i, lc) => {
if (e.button > 0) return;
const head = e.currentTarget && e.currentTarget.parentNode, hb = head && head.getBoundingClientRect ? head.getBoundingClientRect() : null, el = e.currentTarget;
const x0 = hb ? hb.left : 0, k = hb && hb.width ? hb.width / head.offsetWidth || 1 : 1;
const edges = () => {const hs = head ? Array.from(head.children) : []; return hs.map(h => {const r = h.getBoundingClientRect(); return (r.left + r.width / 2 - x0) / k;});};
let mids = null;
A.drag(e, {threshold: 4,
start: () => {if (id === 'sym') return; mids = edges(); W(A, {drag: {kind: 'move', id, at: i, x: 0, moved: true}});},
move: m => {if (id === 'sym' || !mids) return; const x = (m.e.clientX - x0) / k; let at = 1; mids.forEach((mx, j) => {if (j >= 1 && x > mx) at = j;}); W(A, {drag: {kind: 'move', id, at: Math.max(1, at), x, moved: true}});},
end: r => {
const d = SW(A).drag;
if (!r.moved) {W(A, x => {const l = A.st.lists.sel; return {sort: {...x.sort, [l]: nextSort(x.sort[l], id)}, hold: null};}); return;}
if (r.cancelled || !d || id === 'sym') {W(A, {drag: null}); return;}
W(A, x => {const c = x.cols.slice(), from = c.indexOf(id); c.splice(from, 1); c.splice(Math.max(1, d.at), 0, id); return {cols: c, drag: null};});
}});
};
const sizeDown = (A, e, id, w0, lc) => {
const lim = (w) => {const room = lc.room + w0; const mx = Math.min(COLS[id].max, room); const v = Math.max(COLS[id].min, Math.min(mx, Math.round(w))); return {v, text: w < COLS[id].min ? 'min' : w > room && room < COLS[id].max ? 'no room' : w > COLS[id].max ? 'max' : v + ' px'};};
const keep = SW(A).widths;
A.drag(e, {threshold: 1,
move: m => {const r = lim(w0 + m.dx); W(A, x => ({widths: {...x.widths, [id]: r.v}, drag: {kind: 'size', id, text: r.text}}));},
end: r => W(A, r.cancelled ? {widths: keep, drag: null} : {drag: null})});
};
const alVals = A => {
const st = A.st, p = st.ui.pop;
if (!p || p.id !== 'watchlist.alert') return {on: false};
const sym = (p.arg && p.arg.sym) || st.nav.sym, q = A.q(sym), raw = st.watchlist.alertPx, px = raw === '' ? (q ? Math.round(q.last * 103) / 100 : 0) : +raw;
const why = !(px > 0) ? 'Type a price above 0.' : '', side = q && px < q.last ? 'below' : 'above';
const ok = () => {if (!why && A.do.alertAt(sym, px)) {W(A, {alertPx: ''}); A.do.pop(null);}};
return {on: true, ...KA.place(A, {w: 260, h: 104}, {side: 'bottom', align: 'start'}), sym, last: q ? F.n(q.last, 2) : '—', px: raw === '' ? F.n(px, 2).replace(/,/g, '') : raw,
hint: why || 'Alerts when it goes ' + side + ' ' + F.n(px, 2) + '. Keel watches this while it is open.', why, okCls: 'btn sm pri' + (why ? ' off' : ''), ok, type: e => W(A, {alertPx: e.target.value})};
};
const target = A => {const ls = A.st.lists.items, l = ls.find(x => x.id === A.st.lists.sel); return l && !l.auto && !l.scanner ? l : ls.find(x => !x.auto && !x.scanner);};
const addVals = A => {
const st = A.st, p = st.ui.pop;
if (!p || p.id !== 'watchlist.add') return {on: false};
const q = st.watchlist.q.trim(), t = target(A), rs = q ? KD.search(q, 8) : [];
const rows = rs.map((r, i) => {const has = !!t && t.syms.includes(r.sym); return {sym: r.sym, name: has ? 'Already in ' + t.name : r.name, kind: KIND[r.type] || r.type, k: 'wl-a-' + r.sym,
cls: 'row wl-prow' + (has ? ' wl-off' : i === firstFree(A, rs, t) ? ' cur' : ''), tip: has ? '' : 'Add ' + r.sym + ' to ' + (t ? t.name : ''), pick: e => {if (e && e.preventDefault) e.preventDefault(); if (!has) addSym(A, r.sym);}};});
return {on: true, ...KA.place(A, {w: 300, h: 34 + Math.max(1, rows.length) * 28}, {side: 'bottom', align: 'start'}), head: t ? 'Add to ' + t.name : 'Add symbol', rows, none: !rows.length, noneText: q ? 'No stock, ETF or index matches “' + q + '”.' : 'Type a symbol or a company name.'};
};
const firstFree = (A, rs, t) => rs.findIndex(r => !t || !t.syms.includes(r.sym));
const addSym = (A, sym) => {const t = target(A); if (t && A.do.listAdd(t.id, sym)) {W(A, {q: ''}); A.do.pop(null); return true;} return false;};
const mgVals = A => {
const st = A.st, sh = st.ui.sheet;
if (!sh || sh.id !== 'watchlist.lists') return {on: false};
const S = st.watchlist, all = KA.lists(A);
return {on: true, note: KA.note(A, 'lists'), rows: all.map((l, i) => {
const renaming = S.mgRen === l.id, cur = l.name;
return {k: 'wl-mg-' + l.id, gk: 'wl-mg-g-' + l.id, rk: 'wl-mg-r-' + l.id, dk: 'wl-mg-x-' + l.id, sk: 'wl-mg-s-' + l.id,
cls: 'wl-mgrow' + (S.mgFocus === l.id ? ' wl-mgfoc' : ''), name: l.name + (l.scanner ? ' (IB scanner)' : ''), count: String(l.syms.length), auto: !!l.auto, mine: !l.auto,
showName: !renaming, renaming, renText: S.mgText, showText: l.hidden ? 'Hidden' : 'Shown', swCls: 'sw' + (l.hidden ? '' : ' on'), swTip: (l.hidden ? 'Show ' : 'Hide ') + l.name,
toggle: () => A.do.listHide(l.id), focus: () => W(A, {mgFocus: l.id}),
ren: () => {if (!l.auto) {W(A, {mgRen: l.id, mgText: l.name}); focusIn(A, 'wl-mg-ren');}},
...renH(A, l.id, cur, 'mgRen', 'mgText'),
del: () => askDelete(A, l),
drag: e => {W(A, {mgFocus: l.id}); let at = i; A.drag(e, {threshold: 4, move: m => {const to = Math.max(0, Math.min(all.length - 1, i + Math.round(m.dy / 32))); while (at !== to) {const s = Math.sign(to - at); if (!A.do.listMove(l.id, s)) break; at += s;}}});}};
}), newList: () => {if (A.do.listNew('New List')) {W(A, {mgRen: A.st.lists.sel, mgText: 'New List'}); focusIn(A, 'wl-mg-ren');}}, done: () => {W(A, {mgRen: null}); A.do.sheet(null);}};
};
const inMe = t => !!t && (t.closest ? !!t.closest('[data-wl]') : !!t.wl);
const key = (A, e) => {
const st = A.st, p = st.ui.pop, sh = st.ui.sheet;
if (p && p.id === 'watchlist.alert' && e.key === 'Enter') {alVals(A).ok(); return true;}
if (p && p.id === 'watchlist.add' && e.key === 'Enter') {const t = target(A), r = KD.search(st.watchlist.q.trim(), 8).find(x => !t || !t.syms.includes(x.sym)); if (r) addSym(A, r.sym); return true;}
if (sh && sh.id === 'watchlist.lists') {
if (e.altKey && /^Arrow(Up|Down)$/.test(e.key) && st.watchlist.mgFocus) {A.do.listMove(st.watchlist.mgFocus, e.key === 'ArrowUp' ? -1 : 1); return true;}
return false;
}
if (p || sh || st.ui.alert || !inMe(e.target) || KU.typing(e) || e.metaKey || e.ctrlKey) return false;
const sel = st.sel, sym = sel && sel.kind === 'symbol' ? sel.id : null, v = vals(A, {}), sec = v.secs.find(s => s.rows.some(r => r.more)) || v.secs.find(s => s.id === st.lists.sel && s.open);
if (!sec) return false;
const rows = sec.open ? sec.rows : [], i = rows.findIndex(r => r.sym === sym);
if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {const r = rows[Math.max(0, Math.min(rows.length - 1, i < 0 ? 0 : i + (e.key === 'ArrowDown' ? 1 : -1)))]; if (r) r.pick(); return true;}
if (e.key === 'Enter' && sym) {A.do.symbol(sym, {page: 'trade'}); return true;}
if ((e.key === 'Backspace' || e.key === 'Delete') && sym) {const l = st.lists.items.find(x => x.id === sec.id); if (l && !l.auto && !l.scanner) A.do.listRemove(l.id, sym); else A.do.note({where: 'lists', text: (l ? l.name : 'This list') + ' is filled by ' + (l && l.scanner ? 'IB’s scanner' : 'Keel') + ': its symbols cannot be removed.', kind: 'warn'}); return true;}
return false;
};
return {vals, key, sortRows, nextSort, clampW, COLS, rowMenu, secMenu, newList, target, fitTabs, layoutCols, tabW};
})();
KA.part('watchlist', {
init: () => ({q: '', coll: {all: true, held: true}, sort: {}, hold: null, ren: null, renText: '', cols: ['sym', 'last', 'chg', 'pct'], widths: {}, mgFocus: null, mgRen: null, mgText: '', alertPx: '', drag: null}),
vals: (A, o) => WL.vals(A, o),
key: (A, e) => WL.key(A, e),
cmd: (A, id) => {if (id === 'newList') {WL.newList(A); return true;} return false;},
esc: A => {const S = A.st.watchlist; if (S.ren || S.mgRen) {A.put('watchlist', {ren: null, mgRen: null}); return true;} return false;},
});
