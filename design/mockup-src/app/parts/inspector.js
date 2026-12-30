/* Keel app kit, part "inspector": what core's selection points at, with its commands as visible buttons. Fragment main (280 to 640 wide).
Options {draftRow: true, moment: true, header: true, sel: null | {kind, id}, box: {w, h}}. Slice st.inspector {mod: {id, px, qty} | null, drafts: false}.
Kinds: symbol (also the fallback: the current symbol), position, order, fill, alert. Includes the hours widget (hours.bar as=inspector.hours). */
const INSP = (() => {
const F = KD.fmt, IX = 'An index cannot be traded. Trade its ETF or its options.', SRC = {ib: 'Today (from IBKR)', keel: 'Recorded by Keel', statement: 'IB statement'};
const hm = t => String(t || '').replace(/:\d\d(?= |$)/, '');
const dp = s => (F.dp ? F.dp(s) : 2);
const when = (d, m) => (F.isNY() && d === 0 ? 'Today ' + F.hmIn(d, m, {tz: true}) : F.dateTime(d, m, {style: 'short', tz: true}));
const fact = (label, text, cls, tip) => ({label, text: text == null ? '—' : String(text), cls: cls === undefined ? 'num' : cls, tip: tip || '', plain: true, link: false});
const linkFact = (label, text, run, tip, k) => ({label, text, run, tip: tip || 'Replay this moment', k: k || 'insp-at', link: true, plain: false, cls: ''});
const btn = (label, k, run, why, pri) => ({label, k, why: why || '', cls: 'btn sm' + (pri ? ' ' + pri : '') + (why ? ' off' : ''), run: why ? () => {} : run});
const sideWord = s => (s === 'BUY' || s === 'BOT' ? 'Buy' : 'Sell');
const draftText = d => {const t = (KD.ORDER_TYPES.find(x => x.id === d.type) || {word: 'limit'}).word; return sideWord(d.side) + ' ' + (d.qty || 0) + ' ' + d.sym + ' ' + t + (d.entry != null && d.type !== 'MKT' ? ' ' + F.n(d.entry, 2) : '');};
const findFill = (A, id) => {for (const g of KA.fills(A).concat(KA.parts.portfolio && KA.parts.portfolio.history ? KA.parts.portfolio.history(A).days : [])) {const r = g.rows.find(x => x.id === id); if (r) return {f: r, g};} return null;};
const quote = (A, sym) => {
const q = A.q(sym), y = KD.SY[sym], m = A.moment, st = A.st;
if (!q) return {on: false};
return A.memo('insp.q.' + sym, [q, m.day, m.minute, st.prefs.udSwap, F.timeKey()], () => {
const sp = KC.spark(KD.spark(sym, 40, m.day), 72, 22, {base: q.prevClose}), up = q.chg >= 0, rng = q.high > q.low ? (q.last - q.low) / (q.high - q.low) : 0.5;
const key = KD.sessionAt(m.minute, m.day), ext = y.tradable && /^(pre|after|overnight|early|weekend)$/.test(key) && !(key === 'after' && m.minute <= 960);
let extText = '';
if (ext) {const cd = key === 'after' ? m.day : KD.tradeDate(m.day, m.minute) - 1, ds = KD.dayStats(sym, cd) || KD.dayStats(sym, cd - 1), c = ds ? ds.close : q.prevClose;
extText = 'Close ' + F.hmIn(cd, 960, {refDay: cd}) + ' ' + F.n(c, dp(sym)) + ' · ' + (KD.HOURS[key] || {}).label + ' ' + F.n(q.last, dp(sym)) + ' ' + F.pct((q.last / c - 1) * 100);}
const usual = y.avgVolume;
return {on: true, last: F.n(q.last, dp(sym)), lastCls: 'num insp-big' + (q.frozen ? ' insp-dim' : ''), spark: sp.line, base: 'M0 ' + sp.baseY + 'H72', sparkCls: 'insp-spark ' + (up ? 'up' : 'down'),
chg: (up ? '▲ ' : '▼ ') + F.sg(q.chg) + ' (' + F.pct(q.chgPct) + ')', chgCls: 'num insp-chg ' + (up ? 'up' : 'down'),
delayed: q.dataType === 'delayed', frozen: !!q.frozen, frozenText: A.T.frozenSince(hm(st.conn.lostAt)) + ' ' + F.tzName(),
extOn: !!extText, ext: extText, ba: y.tradable && !q.replay, bidAsk: F.n(q.bid, dp(sym)) + ' × ' + F.n(q.ask, dp(sym)), sizes: F.n(q.bidSize, 0) + ' × ' + F.n(q.askSize, 0),
lo: F.n(q.low, dp(sym)), hi: F.n(q.high, dp(sym)), rangeStyle: 'left: ' + Math.round(Math.max(0, Math.min(1, rng)) * 1000) / 10 + '%',
vol: y.tradable ? F.vol(q.volume) + (usual ? ' · ' + Math.round(q.volume / usual * 100) + '% of usual' : '') : '—', volTip: usual ? 'Usual: the 30-day average, ' + F.vol(usual) + ' a day' : 'An index has no volume of its own'};
});
};
const orderItem = (A, o, sel) => {
const can = A.can.trade, mine = sel && sel.kind === 'order' && sel.id === o.id;
return {k: 'insp-o-' + o.id, cls: 'insp-item' + (mine ? ' cur' : ''), text: o.sentence, state: o.state, stateCls: 'tag' + (/Rejected/.test(o.state) ? ' err' : /Held/.test(o.state) ? ' info' : ''),
note: [o.stateNote, o.pendingText].filter(Boolean).join(' · '), hasNote: !!(o.stateNote || o.pendingText), hasBtns: true,
pick: () => A.do.select('order', o.id),
btns: [btn('Modify…', 'insp-om-' + o.id, () => {A.do.select('order', o.id); modOpen2(A, o);}, !can.ok ? can.why : o.can.modify ? '' : o.why), btn('Cancel…', 'insp-oc-' + o.id, () => A.do.askCancel(o.id), !can.ok ? can.why : o.can.cancel ? '' : o.why)]};
};
const symGroups = (A, sym, sel, pos) => {
const gs = [], st = A.st, p = pos || KA.positions(A).find(x => x.sym === sym && x.kind === 'STK');
gs.push({title: 'Position', k: 'insp-g-pos', facts: p ? [fact('Quantity', F.n(p.qty, 0)), fact('Average cost', F.n(p.avg, 2)), fact('Market value', F.n(p.marketValue, 2)), fact('Unrealized', F.sg(p.unrealized) + ' (' + F.pct(p.unrealizedPct) + ')', 'num ' + (p.unrealized >= 0 ? 'up' : 'down')), fact('Day P&L', F.sg(p.dayPnl), 'num ' + (p.dayPnl >= 0 ? 'up' : 'down')), fact('Share of net liq.', F.n(p.pctNetLiq, 1) + '%')] : [],
lines: p ? [] : [{text: 'No position.', cls: 'insp-line muted', k: 'insp-nopos'}], items: []});
const os = KA.orders(A, sym);
gs.push({title: 'Working Orders', k: 'insp-g-ord', facts: [], lines: os.length ? [] : [{text: 'No working orders.', cls: 'insp-line muted', k: 'insp-noord'}], items: os.map(o => orderItem(A, o, sel))});
const al = KA.alerts(A).filter(a => a.sym === sym);
gs.push({title: 'Alerts', k: 'insp-g-al', facts: [], lines: al.length ? [] : [{text: 'No alerts. Add Alert… adds one.', cls: 'insp-line muted', k: 'insp-noal'}],
items: al.map(a => ({k: 'insp-a-' + a.id, cls: 'insp-item', text: a.text.replace(/^\S+ /, ''), state: a.on ? 'On' : 'Paused', stateCls: 'tag', note: a.state + (a.note ? ' \u00b7 ' + a.note : ''), hasNote: true, hasBtns: false, btns: [], pick: () => A.do.select('alert', a.id)}))});
const mo = A.moment, ns = KD.news(sym, 12).filter(n => mo.live || n.day * 1440 + n.minute <= mo.day * 1440 + mo.minute).slice(0, 3);
gs.push({title: 'Headlines', k: 'insp-g-news', facts: [], lines: [], items: ns.map(n => ({k: 'insp-n-' + n.id, cls: 'insp-item insp-news', text: n.headline, state: '', stateCls: 'insp-none', note: n.providerName + ' · ' + (n.day === 0 ? F.hmIn(0, n.minute, {refDay: 0}) : F.dayShort(F.toZone(n.day, n.minute).day) + ' ' + F.hmIn(n.day, n.minute)), hasNote: true, hasBtns: true, pick: () => {},
btns: [btn('Replay This Moment', 'insp-nr-' + n.id, () => A.do.replay(n.day, n.minute), '', 'plain')]}))});
return gs;
};
const vals = (A, o) => {
const opts = o || {}, st = A.st, sel0 = opts.sel !== undefined && opts.sel !== null ? opts.sel : st.sel, can = A.can.trade, w = (opts.box && opts.box.w) || 320;
let kind = sel0 && sel0.kind, id = sel0 && sel0.id, sym = st.nav.sym, title = sym, sub = '', cap = 'Symbol', groups = [], btns = [], hoursOn = false, hours = null, qsym = null, pos = null, note = 'orders';
const trade = (s, side) => (!KD.SY[s].tradable ? IX : can.ok ? '' : can.why);
if (kind === 'position') pos = KA.positions(A).find(p => p.id === id);
if (kind === 'symbol' && KD.SY[id]) sym = id;
if (kind === 'position' && pos) {
cap = 'Position'; sym = pos.sym; title = pos.label; sub = (pos.qty > 0 ? 'Long ' : 'Short ') + F.n(Math.abs(pos.qty), 0); qsym = pos.kind === 'STK' ? pos.sym : null;
groups = symGroups(A, pos.sym, st.sel, pos).filter(g => g.k !== 'insp-g-news');
const os = pos.orders || [];
groups[0].lines = os.length ? [{text: 'Closing cancels ' + os.map(x => x.lineLabel).join(', ') + '.', cls: 'insp-line', k: 'insp-cancels'}] : [];
const s = pos.qty > 0 ? 'BUY' : 'SELL';
const oc = pos.kind === 'OPT' ? {expiryId: pos.expiryId, strike: pos.strike, right: pos.right} : null; // an option position: the option ticket for its contract
btns = [btn('Add…', 'insp-add', () => A.do.ticket({sym: pos.sym, side: s, ...(oc ? {opt: oc} : null)}), trade(pos.sym)), btn('Reduce…', 'insp-reduce', () => A.do.ticket({sym: pos.sym, side: s === 'BUY' ? 'SELL' : 'BUY', ...(oc ? {opt: oc} : {suggestQty: Math.max(1, Math.floor(Math.abs(pos.qty) / 2))})}), trade(pos.sym)),
btn('Close…', 'insp-closepos', () => A.do.review({kind: 'close', positionId: pos.id}), can.ok ? '' : can.why), btn('Options', 'insp-opt', () => A.do.symbol(pos.sym, {page: 'trade', view: 'options'}))];
} else if (kind === 'order' && (st.book.orders.find(x => x.id === id))) {
const ord = st.book.orders.find(x => x.id === id), v = KA.orderView(A, ord); cap = 'Order'; sym = ord.sym; title = v.title; sub = ord.sym; note = 'orders';
const other = ord.source === 'other';
groups = [{title: 'Order', k: 'insp-g-order', facts: [fact('State', v.state, ''), fact('Quantity', F.n(ord.qty, 0) + (ord.filled ? ' · ' + F.n(ord.filled, 0) + ' filled' : ''))]
.concat([ord.day === 0 || ord.day ? linkFact('Placed', when(ord.day, ord.minute), () => A.do.replay(ord.day, ord.minute), 'Replay the moment it was placed', 'insp-placed') : fact('Placed', ord.placed, '')])
.concat([fact('IB order id', String(ord.ibId || '—'), 'num muted', 'The id IBKR gave this order')]),
lines: [{text: v.sentence, cls: 'insp-sent', k: 'insp-sentence'}, {text: v.stateNote, cls: 'insp-line' + (/Rejected/.test(v.state) ? ' err' : ''), k: 'insp-note'}]
.concat(v.pendingText ? [{text: v.pendingText, cls: 'insp-line warn', k: 'insp-pending'}] : [])
.concat(other ? [{text: 'Placed in another app. Keel can only cancel it with Cancel All.', cls: 'insp-line', k: 'insp-other'}] : [])
.concat(/Rejected/.test(v.state) && !/Rejected by IBKR/.test(v.stateNote) ? [{text: 'IBKR gave no reason', cls: 'insp-line err', k: 'insp-rej'}] : []), items: []},
{title: 'From IBKR', k: 'insp-g-ib', facts: [fact('Short locate', ord.whyHeld === 'locate' ? 'Held: IBKR is locating shares to borrow' : 'Not needed', ord.whyHeld === 'locate' ? 'insp-w' : 'muted', 'IB reports when it holds a short sale to locate shares'),
fact('Price cap', ord.mktCapPrice ? 'IBKR capped this order’s price at ' + F.n(ord.mktCapPrice, 2) + '; it may not fill' : 'None', ord.mktCapPrice ? 'insp-w' : 'muted', 'IB reports a cap it put on the price')], lines: [], items: []}];
hoursOn = true; hours = KHR.vals({order: {...ord, working: true}, moment: A.moment});
btns = [btn('Modify…', 'insp-modify', () => modOpen2(A, ord), !can.ok ? can.why : v.can.modify ? '' : v.why), btn('Cancel…', 'insp-cancel', () => A.do.askCancel(ord.id), !can.ok ? can.why : v.can.cancel ? '' : v.why), btn('Show Symbol', 'insp-sym', () => {A.do.symbol(ord.sym); A.do.select('symbol', ord.sym);})];
} else if (kind === 'fill' && findFill(A, id)) {
const {f, g} = findFill(A, id); cap = 'Fill'; sym = f.sym; title = (f.side === 'BOT' ? 'Bought ' : 'Sold ') + F.n(f.qty, 0) + ' ' + f.sym; sub = '@ ' + F.n(f.px, 2);
const ses = (KD.HOURS[f.session] || {}).label || f.session, h = Math.round(f.px * 100);
groups = [{title: 'Fill', k: 'insp-g-fill', facts: [linkFact('Time', when(f.day, f.minute), () => A.do.replay(f.day, f.minute), 'Replay this moment', 'insp-ftime'), fact('Session', ses, ''), fact('Venue', f.venue, ''), fact('Price', F.n(f.px, 2)), fact('Quantity', F.n(f.qty, 0)),
fact('Commission', f.commission == null ? 'Commission: waiting for IBKR' : F.n(f.commission, 2)), fact('Realized P&L', f.realized == null ? '—' : F.sg(f.realized), 'num' + (f.realized == null ? ' muted' : f.realized >= 0 ? ' up' : ' down')),
fact('Quote at fill time', F.n((h - 2) / 100, 2) + ' / ' + F.n((h + 2) / 100, 2), 'num', 'Quote at fill time (to the second): bid / ask, from IB’s historical ticks')],
lines: [{text: 'Source: ' + (SRC[f.source] || f.source) + '.', cls: 'insp-line muted', k: 'insp-src'}], items: []},
{title: 'From IBKR', k: 'insp-g-fib', facts: [fact('Liquidated by IBKR', f.liquidation ? 'Yes' : 'No', f.liquidation ? 'insp-w' : 'muted'), fact('Price', f.pendingRevision ? 'Price may be revised by IBKR' : 'Final', f.pendingRevision ? 'insp-w' : 'muted')], lines: [], items: []}];
btns = [btn('Show on Chart', 'insp-chart', () => A.do.symbol(f.sym, {page: 'trade', view: 'chart'})), btn('Replay This Moment', 'insp-replay', () => A.do.replay(f.day, f.minute))];
} else if (kind === 'alert' && KA.alerts(A).find(a => a.id === id)) {
const a = KA.alerts(A).find(x => x.id === id); cap = 'Alert'; sym = a.sym; title = a.text; note = 'alerts';
groups = [{title: 'Alert', k: 'insp-g-alert', facts: (a.level ? [fact('Level', F.n(a.px, 2)), fact('Distance', a.distanceText, '')] : []).concat([fact('Last', F.n(a.last, dp(a.sym))), fact('Repeat', a.repeat, ''), fact('State', a.state, '')], a.note ? [fact('Note', a.note, '')] : []), lines: [{text: 'Keel watches this while it is open.', cls: 'insp-line muted', k: 'insp-watch'}], items: []}];
qsym = a.sym;
btns = [...(a.spec ? [btn('Edit…', 'insp-edit', () => A.cmd('alert', {edit: a.id}))] : []), btn(a.on ? 'Pause' : 'Resume', 'insp-pause', () => A.do.toggleAlert(a.id)), btn('Delete', 'insp-del', () => A.do.deleteAlert(a.id)), btn('Show Symbol', 'insp-sym', () => {A.do.symbol(a.sym); A.do.select('symbol', a.sym);})];
} else {
kind = 'symbol'; const y = KD.SY[sym]; cap = y.type === 'IND' ? 'Index' : y.type === 'ETF' ? 'ETF' : 'Stock'; title = sym; sub = y.name; qsym = sym;
groups = symGroups(A, sym, st.sel);
const ix = !y.tradable;
btns = [btn('Buy…', 'insp-buy', () => A.do.ticket({sym, side: 'BUY'}), trade(sym), 'up'), btn('Sell…', 'insp-sell', () => A.do.ticket({sym, side: 'SELL'}), trade(sym), 'down'),
btn('Options', 'insp-opt', () => A.do.symbol(sym, {page: 'trade', view: 'options'}), ix ? IX : ''), btn('Add Alert…', 'insp-alert', () => A.cmd('alert', {sym}))];
if (ix) groups.unshift({title: 'Read Only', k: 'insp-g-ix', facts: [], lines: [{text: IX + ' ' + y.proxy + ' follows it.', cls: 'insp-line', k: 'insp-ix'}], items: [{k: 'insp-proxy', cls: 'insp-item link', text: 'Open ' + y.proxy, state: '', stateCls: 'insp-none', note: '', hasNote: false, hasBtns: false, btns: [], pick: () => {A.do.symbol(y.proxy); A.do.select('symbol', y.proxy);}}]});
}
if (kind === 'position') qsym = pos && pos.kind === 'STK' ? pos.sym : null;
const parked = Object.keys(st.parked).map(s => st.parked[s]), showDrafts = opts.draftRow !== false && parked.length > 0, all = st.inspector.drafts;
const drafts = parked.slice(0, all ? 99 : 3).map(d => ({text: draftText(d), k: 'insp-d-' + d.sym, rk: 'insp-dr-' + d.sym, xk: 'insp-dx-' + d.sym, resume: () => A.do.resume(d.sym), discard: () => A.do.discard(d.sym)}));
const rp = st.replay, mo = opts.moment !== false && rp.on ? moment(A, st.sel) : {on: false};
const mod = modVals(A);
return {cls: 'insp' + (w >= 520 ? ' insp-wide' : ''), head: opts.header !== false, cap, title, sub, canClose: !!st.sel, close: () => A.do.unselect(), kind,
btns, btnsOn: btns.length > 0, groups, quote: qsym ? quote(A, qsym) : {on: false}, hoursOn, hours: hours || {},
draftsOn: showDrafts, drafts, draftMoreOn: showDrafts && parked.length > 3 && !all, draftMoreText: (parked.length - 3) + ' more…', draftMore: () => A.put('inspector', {drafts: true}),
dn: {note: KA.note(A, 'draft')}, note: KA.note(A, note), moment: mo, mod};
};
const moment = (A, sel) => {
const rp = A.st.replay, at = rp.day * 1440 + rp.minute, td = KD.tradeDate(rp.day, rp.minute);
const evs = KA.events(A, td).filter(e => e.day * 1440 + e.minute <= at && e.day * 1440 + e.minute > at - 60).reverse().slice(0, 6);
const kindOf = {fill: 'fill', order: 'order', alert: 'alert'};
return {on: true, when: F.dateTime(rp.minute < 0 ? rp.day - 1 : rp.day, rp.minute < 0 ? rp.minute + 1440 : rp.minute, {tz: true}), empty: !evs.length, rows: evs.map((e, i) => {
const k = kindOf[e.kind], on = sel && k && sel.kind === k && sel.id === e.ref;
return {k: 'insp-m-' + i, cls: 'insp-mrow' + (on ? ' cur' : ''), time: F.hmIn(e.day, e.minute, {refDay: td}), text: e.text, pick: () => {if (k && e.ref) A.do.select(k, e.ref);}, replay: ev => {if (ev && ev.stopPropagation) ev.stopPropagation(); A.do.replay(e.day, e.minute);}};
})};
};
// the field a working order of each menu type is changed by here (r13/ORDER-WINDOW-TYPES.md): key in the order record, label, value now; null key: quantity only
const MODF = o => {const t = o.type, tp = o.trail && o.trail.pct != null && !(o.trail.amt > 0);
return /^(MKT|MTL|MOC|SNAP MID|SNAP MKT)$/.test(t) ? {key: null, label: 'New price', cur: ''} : /^(MIT|LIT)$/.test(t) ? {key: 'stop', label: 'New trigger', cur: o.stop} : /^TRAIL/.test(t) ? {key: 'trail', label: tp ? 'New trail %' : 'New trail', cur: o.trail ? (tp ? o.trail.pct : o.trail.amt) : ''}
: /^(MIDPRICE|REL)$/.test(t) ? {key: 'px', label: 'New price cap', cur: o.px} : {key: 'px', label: /^STP$/.test(t) ? 'New stop' : 'New limit', cur: o.px != null ? o.px : o.stop};};
const modOpen2 = (A, ord) => {
const mf = MODF(ord);
A.put('inspector', {mod: {id: ord.id, px: mf.key == null || mf.cur == null ? '' : String(mf.cur), qty: String(ord.qty)}});
// the form sits at the end of the inspector's list: bring it into view with the price ready for typing (review of 2026-12-20: in a short inspector it opened below the visible part)
A.after('inspector.modfocus', 60, () => {const f = typeof document !== 'undefined' && document.querySelector('[data-k=insp-mod-px]'); if (f) {if (f.scrollIntoView) f.closest('[data-k=insp-mod]').scrollIntoView({block: 'nearest'}); f.focus(); f.select();}});
};
const modVals = A => {
const m = A.st.inspector.mod, ord = m && A.st.book.orders.find(x => x.id === m.id);
if (!ord || !A.st.sel || A.st.sel.kind !== 'order' || A.st.sel.id !== ord.id) return {on: false};
const mf = MODF(ord), px = +m.px, qty = +m.qty, okPx = mf.key == null || (px > 0 && !(mf.key === 'trail' && /%/.test(mf.label) && px >= 100)), okQ = qty >= 1 && qty % 1 === 0, can = A.can.trade, why = !can.ok ? can.why : !okPx ? 'Type a price above 0.' : !okQ ? 'The quantity must be a whole number from 1.' : '';
return {on: true, pxLabel: mf.label, px: m.px, qty: m.qty, why, okCls: 'btn sm pri' + (why ? ' off' : ''),
onPx: e => A.put('inspector', {mod: {...A.st.inspector.mod, px: e.target.value}}), onQty: e => A.put('inspector', {mod: {...A.st.inspector.mod, qty: e.target.value}}),
cancel: () => A.put('inspector', {mod: null}),
ok: () => {if (why) return; const patch = {qty}; if (mf.key === 'trail') patch.trail = /%/.test(mf.label) ? {pct: px} : {amt: px}; else if (mf.key) patch[mf.key] = px; if (A.do.review({kind: 'modify', orderId: ord.id, patch})) A.put('inspector', {mod: null});}};
};
return {vals, draftText, moment};
})();
KA.part('inspector', {
init: () => ({mod: null, drafts: false}),
vals: (A, o) => INSP.vals(A, o),
esc: A => {if (A.st.inspector.mod) {A.put('inspector', {mod: null}); return true;} return false;},
});
