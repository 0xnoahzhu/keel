/* Keel app kit, part "palette": "Search or type an order" (Cmd-K). Fragments field, overlay. CSS prefix pal-.
Options {mode: 'search' | 'address'}. Slice st.palette {q, i, recent: [{kind, id, label}]}. Popover id 'palette' (core's default for search / find).
Orders come only from KD.parseOrder; nothing is sent from the panel: Open Ticket (A.do.ticket) or Review… (A.do.review). */
const PAL = (() => {
const F = KD.fmt, KIND = {STK: 'Stock', ETF: 'ETF', IND: 'Index'}, PAGES = {portfolio: 'Portfolio', trade: 'Trade', charts: 'Charts', notifications: 'Notifications'};
const DOW = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'], MON = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const EXAMPLES = ['buy nvda 100 @ 184', 'sell aapl 50 stp 220', 'close nvda'];
const WORDS = {dark: ['themeDark', 'Dark Appearance'], light: ['themeLight', 'Light Appearance'], auto: ['themeAuto', 'Automatic Appearance'], lock: ['lock', 'Lock Keel'], settings: ['settings', 'Settings…']};
const dow0 = () => DOW.indexOf(KD.fmt.dayLabel(0).slice(0, 3).toLowerCase()); // the weekday of today (Fri)
const parseTime = raw => {
let t = String(raw || '').trim().toLowerCase(), m;
const at = t[0] === '@';
if (at) t = t.slice(1).trim();
if (/^(live|today|now)$/.test(t)) return {live: true};
let day = null, minute = null;
const tm = /(?:^|\s)(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/.exec(t);
if (tm && (tm[2] || tm[3])) {
const h0 = +tm[1], mm = +tm[2] || 0; if (h0 > 23 || mm > 59 || (tm[3] && (h0 < 1 || h0 > 12))) return null;
const h = tm[3] ? h0 % 12 + (tm[3] === 'pm' ? 12 : 0) : h0 >= 1 && h0 < 8 ? h0 + 12 : h0;
minute = h * 60 + mm; t = t.slice(0, tm.index).trim();
}
if (!t) {if (minute == null) return null; day = 0;}
else if ((m = /^(last\s+)?(sun|mon|tue|wed|thu|fri|sat)[a-z]*$/.exec(t))) {if (!at && !m[1] && minute == null) return null; const w = DOW.indexOf(m[2]); let d = -((dow0() - w + 7) % 7); if (m[1] && d === 0) d = -7; day = d;}
else if (t === 'yesterday') day = -1;
else if ((m = /^(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+(\d{1,2})$/.exec(t))) {const mo = MON.indexOf(m[1]), dd = +m[2]; if (mo < 10 || dd < 1 || dd > 31) return null; day = mo === 11 ? dd - 4 : dd - 34;}
else return null;
return {day, minute};
};
const timeRow = (A, p) => {
if (p.live) return {label: 'Back to Today', sub: 'Live prices', hasSub: true, run: () => {close(A); A.do.live();}, ok: true};
let d = p.day, note = '';
if (d > 0) return {label: 'That day has not come yet', sub: 'Replay goes back in time only', hasSub: true, ok: false};
const info = KD.dayInfo(d);
if (!info || !info.trading) {
let n = d - 1; while (n > d - 10 && !(KD.dayInfo(n) || {}).trading) n--;
note = KD.fmt.dayLabel(d) + ' is not a trading day' + (info && info.holiday ? ' (' + info.holiday + ')' : '') + '. ';
d = n;
}
let mi = p.minute == null ? (d === 0 ? 570 : (KD.dayInfo(d).closeMinute || 960)) : p.minute;
if (d === 0 && mi > KD.NOW.minute) {note += 'Later than now: '; mi = KD.NOW.minute;}
const key = KD.sessionAt(mi, d), ses = (KD.HOURS[key] || {}).label || key;
return {label: 'Replay ' + KD.fmt.dayLabel(d) + ' at ' + F.hm(mi) + ' ET', sub: note + ses + ' session', hasSub: true, run: () => {close(A); A.do.replay(d, mi);}, ok: true};
};
// a typed order as a draft: each number in its own field (r13/ORDER-WINDOW-TYPES.md 6): a typed stop is the Stop's price, never the bracket's stop; only after a limit or market is it an attached stop
const draftOf = o => {
const ty = o.type, brk = (ty === 'LMT' || ty === 'MKT') && o.tif !== 'OPG' && o.stop != null, pegged = /^(MIDPRICE|REL)$/.test(ty);
const d = {sym: o.sym, side: o.side, type: ty, qty: o.qty, entry: ty === 'STP' ? o.stop : pegged ? null : o.px != null ? o.px : null, stop: brk ? o.stop : null, bracket: brk, tif: o.tif, gtd: o.gtd, hours: o.hours, trail: /^TRAIL/.test(ty) ? o.trail : null, algo: o.algo, priority: o.priority, conditions: o.conditions};
if (ty === 'STP LMT' || ty === 'MIT' || ty === 'LIT') d.trigger = o.trigger != null ? o.trigger : o.stop;
if (ty === 'TRAIL LIMIT') d.lmtOffset = o.lmtOffset;
if (pegged) d.cap = o.cap;
if (/^(REL|SNAP)/.test(ty)) {d.offset = o.offset; d.offsetMode = o.offsetMode || 'amt';}
if (/^TRAIL/.test(ty)) d.initStop = null;
if (o.tif === 'OPG') d.tifBefore = 'DAY';
return d;
};
const orderRow = (A, o) => {
const ty = KD.ORDER_TYPES.find(t => t.id === o.type) || {label: o.type, word: o.type}, tif = KD.TIFS.find(t => t.id === o.tif) || {label: o.tif}, hr = KD.TRADING_HOURS.find(h => h.key === o.hours) || {label: o.hours};
const blocks = o.warnings.filter(w => w.level === 'block'), warns = o.warnings.filter(w => w.level !== 'block'), q = A.q(o.sym), can = A.can.trade;
const ME = KD.entryOf && (KD.ORDER_MENU || []).find(e => e.id === KD.entryOf(o.type, o.tif)), trT = o.trail ? (o.trail.pct != null && !(o.trail.amt > 0) ? +o.trail.pct + ' %' : F.n(o.trail.amt, 2)) : '';
// the Order fact: {Label} {main price} (section 6): Market if Touched 180.00, Trailing Stop 2 %
const main = !ME ? null : /^TRAIL/.test(ME.id) ? trT : /^(MIT|LIT|STP LMT|STP)$/.test(ME.id) ? (o.stop != null ? F.n(o.stop, 2) : '') : /^(REL|SNAP)/.test(ME.id) ? (o.offset != null ? (o.offsetMode === 'pct' ? (o.side === 'BUY' ? '+' : '−') + o.offset + ' %' : (ME.id === 'REL' ? (o.side === 'BUY' ? '+' : '−') : o.side === 'BUY' ? '−' : '+') + F.n(o.offset, 2)) : '') + (o.cap != null ? ' · cap ' + F.n(o.cap, 2) : '') : ME.id === 'MIDPRICE' ? (o.cap != null ? 'cap ' + F.n(o.cap, 2) : '') : o.px != null ? F.n(o.px, 2) : '';
const priceText = ME && (ME.id !== 'LMT' || o.px == null) ? (ME.label + (main ? ' ' + main : '') + (ME.id === 'STP LMT' || ME.id === 'LIT' ? ', limit ' + F.n(o.px, 2) : '')) : o.type === 'MKT' ? 'Market' : o.px != null ? ty.label + ' ' + F.n(o.px, 2) : o.stop != null ? ty.label + ' ' + F.n(o.stop, 2) : ty.label;
const assumed = o.defaults.map(s => s.replace(/^No price given: /, '').replace(/^No quantity given: /, ''));
const loss = o.stop != null && o.px != null && o.type === 'LMT' && o.tif !== 'OPG' ? Math.abs(o.px - o.stop) * o.qty : o.type === 'STP' && q ? null : null;
const facts = [
{label: 'Order', text: priceText + (o.defaults.some(s => /^No price/.test(s)) ? ' (' + assumed[0] + ')' : '') + (o.stop != null && o.type === 'LMT' ? ' · stop ' + F.n(o.stop, 2) : ''), cls: ''},
{label: 'Time in force', text: tif.label, cls: ''}, {label: 'Trading hours', text: hr.label, cls: ''},
{label: 'Amount', text: o.notional ? F.usd(o.notional) + ' · ' + F.n(o.pctNetLiq, 1) + '% of net liquidation' : '—', cls: 'num'},
].concat(loss ? [{label: 'Loss at the stop', text: '−' + F.usd(loss), cls: 'num down'}] : []);
const lines = blocks.map(w => ({text: w.text, cls: 'pal-l err'})).concat(warns.map(w => ({text: w.text, cls: 'pal-l warn'})), o.defaults.filter(s => !/^No price/.test(s)).map(s => ({text: s, cls: 'pal-l'})));
const ok = o.ok && !blocks.length, ticket = () => {close(A); A.do.ticket(draftOf(o));};
return {isOrder: true, isRow: false, side: o.side === 'BUY' ? 'Buy' : 'Sell', sideCls: 'tag ' + (o.side === 'BUY' ? 'up' : 'down'), title: o.summary, facts, lines, acts: ok,
ticket: e => {if (e && e.stopPropagation) e.stopPropagation(); ticket();},
revCls: 'btn sm' + (can.ok ? '' : ' off'), revWhy: can.ok ? '' : can.why,
review: e => {if (e && e.stopPropagation) e.stopPropagation(); if (!can.ok) return; close(A); if (!ok || !A.do.review({draft: draftOf(o)})) A.do.ticket(draftOf(o));}, // a typed order that cannot be reviewed opens in the window with its reason, never closes silently (review S10)
run: ok ? ticket : null, ok};
};
const close = A => {A.put('palette', {q: '', i: 0}); A.do.pop(null);};
const focus = A => A.after('pal.focus', 30, () => {const el = typeof document !== 'undefined' && document.querySelector('[data-k=pal-in]'); if (el) {el.focus(); el.select();}});
const remember = (A, kind, id, label) => A.put('palette', s => ({recent: [{kind, id, label}].concat(s.recent.filter(r => !(r.kind === kind && r.id === id))).slice(0, 5)}));
const symRow = (A, r, held) => {
const y = KD.SY[r.sym], can = A.can.trade, ix = !y.tradable, ixWhy = 'An index cannot be traded. Trade its ETF or its options.';
const b = (label, k, run, why) => ({label, k: 'pal-b-' + k, why: why || '', cls: 'btn mini' + (why ? ' off' : ''), run: e => {if (e && e.stopPropagation) e.stopPropagation(); if (why) return; remember(A, 'sym', r.sym, r.sym); close(A); run();}});
return {hasSym: true, sym: r.sym, label: r.name, kind: KIND[r.type] || r.type, hasKind: true, held: held.includes(r.sym),
run: () => {remember(A, 'sym', r.sym, r.sym); close(A); A.do.symbol(r.sym, {page: 'trade'});},
bs: [b('Chart', 'chart', () => A.do.symbol(r.sym, {page: 'charts'})), b('Options', 'opt', () => A.do.symbol(r.sym, {page: 'trade', view: 'options'}), ix ? ixWhy : ''),
b('Buy', 'buy', () => A.do.ticket({sym: r.sym, side: 'BUY'}), ix ? ixWhy : can.ok ? '' : can.why), b('Sell', 'sell', () => A.do.ticket({sym: r.sym, side: 'SELL'}), ix ? ixWhy : can.ok ? '' : can.why)]};
};
const cmdRow = (A, c) => ({label: c.label.replace(/…$/, '…'), sub: c.menu, hasSub: !!c.menu, keys: c.key ? KG.keys(c).map(t => ({t})) : [], hasKeys: !!c.key, off: c.off, why: c.why,
run: c.off ? null : () => {remember(A, 'cmd', c.id, c.label); close(A); A.cmd(c.id);}});
const groups = (A, text) => {
const t = String(text || '').trim(), lo = t.toLowerCase(), out = [], held = KA.positions(A).map(p => p.sym);
const cmds = KG.flat(KA.menus(A)).filter(c => !c.sys && c.label && c.id);
if (!t) {
const rec = A.st.palette.recent.map(r => (r.kind === 'sym' && KD.SY[r.id] ? symRow(A, {sym: r.id, name: KD.SY[r.id].name, type: KD.SY[r.id].type}, held) : r.kind === 'cmd' ? cmdRow(A, cmds.find(c => c.id === r.id) || {id: r.id, label: r.label}) : null)).filter(Boolean);
if (rec.length) out.push({cap: 'Recent', rows: rec});
out.push({cap: 'Try an order', rows: EXAMPLES.map(x => ({label: x, mono: true, sub: 'Type it, or press Return here', hasSub: true, run: () => A.put('palette', {q: x, i: 0})}))});
return out;
}
// "alert nvda" (or "nvda alert", or "alert" alone for the current symbol): the New Alert window for that symbol (r13/ALERTS2.md)
const am = /^(?:alerts?\s*([a-z.]*)|([a-z.]+)\s+alerts?)$/i.exec(t), as = am && ((am[1] || am[2] || '').toUpperCase() || A.st.nav.sym);
if (am && KD.SY[as]) out.push({cap: 'Alert', rows: [{label: 'New Alert for ' + as + '\u2026', sub: 'A price, a move, volume, an indicator or an event', hasSub: true, keys: KG.keys({key: '\u2325\u2318A'}).map(x => ({t: x})), hasKeys: true, off: false, why: '',
  run: () => {remember(A, 'cmd', 'alert', 'Add Alert\u2026'); close(A); A.cmd('alert', {sym: as});}}]});
const tp = parseTime(t);
const o = !tp && KD.parseOrder(t);
if (o) out.push({cap: 'Order', rows: [orderRow(A, o)]});
if (!o && !tp) {const s = KD.search(t.replace(/\/.*$/, ''), 6); if (s.length) out.push({cap: 'Symbols', rows: s.map(r => symRow(A, r, held))});}
if (tp) out.push({cap: 'Time', rows: [timeRow(A, tp)]});
if (!tp) {
const ws = lo.split(/\s+/), m = cmds.filter(c => ws.every(w => c.label.toLowerCase().includes(w))).slice(0, 6);
const extra = Object.keys(WORDS).filter(w => w.startsWith(lo) && !m.some(c => c.id === WORDS[w][0])).map(w => ({id: WORDS[w][0], label: WORDS[w][1], key: ''}));
const rows = m.concat(extra).map(c => cmdRow(A, c));
if (rows.length) out.push({cap: 'Commands', rows});
const pages = [], sl = /^([a-z.]+)\/(options|chart|charts)$/.exec(lo);
Object.keys(PAGES).filter(p => p.startsWith(lo) || PAGES[p].toLowerCase().startsWith(lo)).forEach(p => pages.push({label: PAGES[p], sub: 'Page', hasSub: true, run: () => {close(A); A.do.go(p);}}));
KA.lists(A).filter(l => l.name.toLowerCase().startsWith(lo)).forEach(l => pages.push({label: l.name, sub: 'List · ' + l.syms.length + ' symbols', hasSub: true, run: () => {close(A); A.do.listSelect(l.id); A.do.go('trade');}}));
if (sl && KD.SY[sl[1].toUpperCase()]) {const s = sl[1].toUpperCase(), opt = sl[2] === 'options', ok = !opt || KD.SY[s].tradable; pages.push({label: s + ' · ' + (opt ? 'Option Chain' : 'Charts'), sub: ok ? 'Page' : 'An index has no chain here: ' + KD.SY[s].proxy + ' has one', hasSub: true, off: !ok, run: ok ? () => {close(A); A.do.symbol(s, opt ? {page: 'trade', view: 'options'} : {page: 'charts'});} : null});}
if (pages.length) out.push({cap: 'Pages', rows: pages});
}
return out;
};
const vals = (A, o) => {
const st = A.st, S = st.palette, p = st.ui.pop, addr = (o || {}).mode === 'address', rp = st.replay, page = PAGES[st.nav.page] || '';
const info = KD.sessionInfo(A.moment.minute, A.moment.day);
const ftext = addr ? (rp.on ? 'Replaying ' + KD.fmt.dayLabel(rp.day) + ' · ' + F.hm(rp.minute) + ' ET' : st.nav.sym + ' · ' + page + ' · ' + info.text) : 'Search or type an order';
const v = {fcls: 'tb-search pal-f' + (addr ? ' pal-addr' : '') + (addr && rp.on ? ' pal-rp' : ''), ftext, ftextCls: 'grow ell' + (addr ? ' pal-at' : ' pal-ph'), ftip: addr ? 'Type a symbol, a page or an order (⌘K)' : 'Search symbols and commands, or type an order (⌘K)',
open: e => {const el = e && e.currentTarget ? e.currentTarget : e; if (A.do.pop('palette', el)) focus(A);}};
if (!p || p.id !== 'palette') return {...v, pan: {on: false}};
const gs = A.memo('pal.groups', [S.q, S.recent, A.can.trade.ok, st.tick, st.lists, st.conn.up, rp], () => groups(A, S.q));
let n = 0; const flat = [];
const groupsV = gs.map((g, gi) => ({cap: g.cap, rows: g.rows.map(r => {const i = n++; flat.push(r); const on = i === Math.min(S.i, 1e9);
return {...r, isRow: !r.isOrder, isOrder: !!r.isOrder, k: 'pal-r' + i, hasSym: !!r.hasSym, hasSub: !!r.hasSub, hasKind: !!r.hasKind, hasKeys: !!r.hasKeys, held: !!r.held, btns: !!r.bs && on, bs: r.bs || [], keys: r.keys || [], ret: on && !!r.run && !r.isOrder,
cls: 'pal-row' + (r.isOrder ? ' pal-orow' : '') + (on ? ' on' : '') + (r.off || (!r.run && !r.isOrder) ? ' pal-off' : '') + (r.mono ? ' pal-mono' : ''),
hover: () => {if (A.st.palette.i !== i) A.put('palette', {i});}, run: e => {if (r.run) r.run(e);}};})}));
const a = p.anchor, H = 460, place = a ? KA.place(A, {w: 640, h: H}, {side: 'bottom', align: a.x + a.w / 2 > 1000 ? 'end' : a.x + a.w / 2 < 440 ? 'start' : 'center', gap: 6}) : {style: 'left: 400px; top: 120px'};
return {...v, pan: {on: true, style: place.style, q: S.q, groups: groupsV, none: !!S.q.trim() && !flat.length,
noneText: 'Nothing matches “' + S.q.trim() + '”. Try a symbol, a company name, or an order like buy nvda 100 @ 184.',
onQ: e => A.put('palette', {q: e.target.value, i: 0}), count: flat.length, flat}};
};
const key = (A, e) => {
const p = A.st.ui.pop; if (!p || p.id !== 'palette') return false;
const v = vals(A, {}).pan, n = v.count, i = A.st.palette.i;
if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {if (n) A.put('palette', {i: (i + (e.key === 'ArrowDown' ? 1 : n - 1)) % n}); return true;}
if (e.key === 'Enter') {const r = v.flat[Math.min(i, n - 1)]; if (r && r.run) r.run(); return true;}
return false;
};
return {vals, key, groups, parseTime, timeRow, EXAMPLES, focus};
})();
KA.part('palette', {
init: () => ({q: '', i: 0, recent: []}),
vals: (A, o) => PAL.vals(A, o),
key: (A, e) => PAL.key(A, e),
cmd: (A, id) => {
if (id !== 'search' && id !== 'find') return false;
const el = typeof document !== 'undefined' ? document.querySelector('[data-k=pal-field]') : null;
A.put('palette', {i: 0});
if (A.do.pop('palette', el || undefined)) PAL.focus(A);
return true;
},
});
