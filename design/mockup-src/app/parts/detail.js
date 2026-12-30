/* part "detail" (prefix dt-): book, tape, news, facts, activity and main (tabs). Options {sym, tab, box, frag, id}: see kit/app/guide/detail.md.
Slice st.detail {inst: {<id>: {tab, art}}, read, flash, pause, focus}. KDT: pure helpers (tests). */
const KDT = (() => {
const F = KD.fmt, M = '−', r2 = v => Math.round(v * 100) / 100;
const VN = {NSDQ: 'NASDAQ', NASDAQ: 'NASDAQ', ARCA: 'ARCA', BATS: 'BATS', BYX: 'BYX', EDGX: 'EDGX', EDGA: 'EDGA', IEX: 'IEX', MEMX: 'MEMX', NYSE: 'NYSE', AMEX: 'AMEX', CBOE: 'Cboe'};
const vname = c => VN[c] || c;
const uniq = a => a.filter((x, i) => a.indexOf(x) === i);
const sg = (v, dp) => (v < 0 ? M : '+') + F.n(Math.abs(v), dp);
const opt = sym => KD.POSITIONS.find(p => p.id === sym && p.kind === 'OPT') || null;
const und = sym => {const o = opt(sym); return o ? o.sym : sym;};
const known = sym => !!(opt(sym) || (typeof sym === 'string' && KD.SY[sym]));
const ladder = (d, levels) => {
const cum = rows => {let c = 0; return rows.slice(0, levels).map(r => ({px: r.px, size: r.size, mm: r.mm, cum: (c += r.size)}));};
const bids = cum(d.bids || []), asks = cum(d.asks || []), last = a => (a.length ? a[a.length - 1].cum : 0);
const max = Math.max(1, last(bids), last(asks));
const spread = bids.length && asks.length ? r2(asks[0].px - bids[0].px) : null;
const mid = spread == null ? null : (asks[0].px + bids[0].px) / 2;
const at = (rows, px) => uniq((rows || []).filter(r => r.px === px).map(r => vname(r.mm)));
return {bids, asks, max, spread, spreadPct: spread == null ? null : (spread / mid) * 100,
atBid: bids.length ? at(d.bids, bids[0].px) : [], atAsk: asks.length ? at(d.asks, asks[0].px) : []};
};
const side = (p, bid, ask) => {
const s = p.side === 'buy' || p.side === 'sell' || p.side === 'mid' ? p.side : bid != null && p.px <= bid ? 'sell' : ask != null && p.px >= ask ? 'buy' : 'mid';
return s === 'buy' ? {key: 'ask', word: 'At ask', glyph: '▲', cls: 'up'} : s === 'sell' ? {key: 'bid', word: 'At bid', glyph: '▼', cls: 'down'} : {key: 'mid', word: 'Between bid and ask', glyph: '•', cls: 'muted'};
};
const sessions = (td, minute, day, ind) => {
const di = KD.dayInfo(td);
if (!di || !di.trading) return {rows: [], half: false, di};
const rows = di.sessions.filter(s => !ind || s.key === 'regular').map(s => {
const a = s.startDay * 1440 + s.start, b = s.endDay * 1440 + s.end, t = day * 1440 + minute, now = t >= a && t < b;
return {label: s.label, value: s.text + ' ' + F.tzName(), now, cls: 'dt-fr' + (now ? ' dt-now' : ''), tag: now ? 'Now' : ''};
});
return {rows, half: !!di.half, di};
};
const CANNOT = {SOXL: 'Leveraged ETFs need the complex products permission.'};
const facts = (sym, q, moment) => {
const o = opt(sym), base = und(sym), y = KD.SY[base], out = [], add = (head, rows) => {rows = rows.filter(Boolean); if (rows.length) out.push({head, rows});};
const row = (label, value, tip, more) => ({label, value, tip: tip || '', cls: 'dt-fr', range: false, ...more});
if (!y) return out;
const ind = y.type === 'IND', etf = y.type === 'ETF', dp = F.dp(base), last = q ? q.last : y.last;
if (CANNOT[base] && !o) add('Your account', [row('Trading', 'IB says your account cannot trade this: ' + CANNOT[base], 'From IB contract details (ineligibility reasons).', {cls: 'dt-fr dt-warn'})]);
if (o) {
const uq = q;
add('Contract', [row('Option', o.longLabel, 'From IB contract details.'), row('Underlying', base + ' ' + (uq ? F.n(uq.last, 2) : ''), '', {link: true}),
row('Multiplier', o.mult + ' shares per contract'), row('Days left', String(o.dte)), row('Mark', F.n(o.mark, 2), 'Mid of the option bid and ask, from IBKR.'),
row('Delta · theta', sg(o.delta, 2) + ' · ' + sg(o.theta, 2), 'Greeks from IBKR (option computation ticks).'), row('Price step', '0.01 (from IBKR)')]);
} else {
const lo = y.week52Low, hi = y.week52High, pos = hi > lo ? Math.max(0, Math.min(100, ((last - lo) / (hi - lo)) * 100)) : 50;
const pr = [{label: '52-wk range', value: F.n(lo, dp) + ' – ' + F.n(hi, dp), tip: '52-week low and high from IBKR; the mark is the last price.', cls: 'dt-fr dt-rng', range: true, lo: F.n(lo, dp), hi: F.n(hi, dp), mark: 'left: ' + r2(pos) + '%'}];
if (etf && q && !ind) {const nav = r2(last / 1.0004), pm = ((last / nav) - 1) * 100; pr.push(row('Indicative NAV', F.n(nav, 2) + ' · premium ' + sg(pm, 2) + '%', 'IB streams the indicative NAV of an ETF during regular hours.'));}
add('Price', pr);
if (!ind && q) {
const pct = y.avgVolume ? Math.round((q.volume / y.avgVolume) * 100) : null;
add('Volume', [row('Today', F.vol(q.volume) + (pct == null ? '' : ' · ' + pct + '% of usual'), 'This trade date so far, against the 90-day average.'),
row('Avg vol (90d)', F.vol(y.avgVolume), 'From IBKR.')]);
}
const vh = KD.volHistory(base, 1), v = vh && vh[vh.length - 1];
if (v) add('Volatility', [ind ? null : row('Implied (IV)', F.n(v.iv * 100, 1) + '%', 'Option implied volatility from IBKR.'), row('Historical (HV, 30 days)', F.n(v.hv * 100, 1) + '%', 'Historical volatility from IBKR.'),
ind ? null : row('IV against HV', sg((v.iv - v.hv) * 100, 1) + ' points', 'Options price ' + (v.iv > v.hv ? 'more' : 'less') + ' movement than the stock has shown.')]);
if (!ind) {
const d = y.dividend, e = y.earnings;
add('Events', [d ? row('Next dividend (IB estimate)', d.nextDate + ' · ' + F.n(d.nextAmount, 2), 'IB’s estimate of the next dividend.') : row('Dividend', 'None expected (IB estimate)'),
d && last ? row('Yield (next 12 months)', F.n((d.next12m / last) * 100, 2) + '%', 'IB’s estimate of the next 12 months, over the last price.') : null,
etf ? null : e ? row('Next earnings', e.short + ', ' + e.when + ' (est.)', 'IBKR gives no confirmed earnings date: this is estimated from its earnings scan.') : null]);
const sh = y.shortable, word = sh == null ? 'Unknown' : sh > 2.5 ? 'Shortable' : sh > 1.5 ? 'Hard to borrow: IB must locate shares' : 'Not shortable';
add('Short selling', [row('Shortable', word + (y.shortableShares ? ' · ' + F.vol(y.shortableShares) + ' shares' : ''), 'From IBKR (shortable shares tick).'),
y.feeRate != null ? row('Borrow fee', F.n(y.feeRate, 2) + '% a year (from IBKR)', 'Indicative fee rate from IBKR.') : null]);
}
}
const td = KD.tradeDate(moment.day, moment.minute), S = sessions(td, moment.minute, moment.day, ind || !!o);
if (!ind && !o) {
const reg = S.di && S.di.sessions ? S.di.sessions.find(s => s.key === 'regular') : null, t = moment.minute;
let a = null;
if (reg && moment.day === reg.startDay) {
const near = (m) => t >= m - 10 && t < m, vol = y.avgVolume ? y.avgVolume * 0.012 : 0;
if (near(reg.start) || near(reg.end)) a = row((near(reg.end) ? 'Closing' : 'Opening') + ' auction (indicative)', F.vol(vol) + ' at ' + F.n(last, dp) + ' · imbalance ' + F.vol(vol * 0.15), 'IB’s indicative auction figures.');
else a = row('Indicative figures', 'Appear from ' + F.hmIn(reg.startDay, reg.start - 10, {refDay: reg.startDay}) + ' and ' + F.hmIn(reg.endDay, reg.end - 10, {tz: true, refDay: reg.startDay}), 'IB sends them shortly before the open and the close.');
}
add('Auction', [a]);
}
add((moment.day || !S.di ? 'Trading hours, ' + (S.di ? S.di.label : '') : 'Today’s trading hours') + ' (from IBKR)', S.rows.map(r => ({...r, tip: 'From IB contract details.', range: false})).concat(S.half ? [row('Half day', 'Regular hours close early today', 'From IB contract details.', {cls: 'dt-fr dt-warn'})] : []));
const dt = q && q.dataType === 'delayed' ? 'Delayed 15–20 min' : q && q.replay ? 'History (replay)' : 'Live';
add('Listing', [ind ? row('Trading', 'Read-only: an index cannot be traded. Trade ' + y.proxy + ' or its options.', '', {link: true}) : null,
o ? null : row('Price step', F.n(y.minTick, 2) + ' (from IBKR)'), row('Listing exchange', y.primaryExchange + (ind ? '' : ' · routed SMART')), row('Data', dt, dt === 'Live' ? 'Streaming from IBKR.' : 'No live subscription for this exchange: IB sends delayed quotes.')]);
return out;
};
const activity = (sym, src) => {
const o = opt(sym), base = und(sym), mine = s => (o ? s === sym || s === o.label : s === base);
const rows = [];
const push = (kind, id, day, minute, word, text, source, tip) => rows.push({kind, id, day, minute, word, text, source, tip: tip || '', td: minute == null ? day : KD.tradeDate(day, minute)});
(src.orders || []).filter(x => mine(x.sym)).forEach(x => push('order', x.id, x.day, x.minute, x.status === 'Inactive' ? 'Rejected' : 'Order', x.title + ' · ' + x.detail + ' · ' + x.state, 'IBKR', 'Working order, from IBKR.'));
(src.fills || []).forEach(g => g.rows.filter(x => mine(x.sym) || (!o && x.und === base && x.sym === base)).forEach(x => push('fill', x.id, x.day, x.minute, 'Fill', (x.side === 'BOT' ? 'Bought ' : 'Sold ') + x.qty + ' @ ' + F.n(x.px, 2) + ' · ' + vname(x.venue), g.sourceLabel, g.sourceNote)));
(src.cancelled || []).forEach(g => g.rows.filter(x => mine(x.sym)).forEach(x => push('cancelled', x.id, x.day, x.minute, 'Cancelled', (x.side === 'BUY' ? 'Buy ' : 'Sell ') + x.qty + ' ' + x.type + (x.px != null ? ' ' + F.n(x.px, 2) : '') + ' · ' + x.reason, g.sourceLabel, g.sourceNote)));
(src.alerts || []).filter(x => mine(x.sym)).forEach(x => push('alert', x.id, x.day, null, 'Alert', 'Alert ' + x.op + ' ' + F.n(x.px, 2) + (x.on ? ' · ' + x.distanceText : ' · off'), 'Keel', 'Keel watches this alert while it is open.'));
(src.notifs || []).filter(x => x.sym === base && x.kind !== 'conn').forEach(x => push('notif', x.id, x.day, x.minute, 'Notice', x.title, 'Keel', 'A Keel notification.'));
rows.sort((a, b) => (b.day * 1440 + (b.minute == null ? 0 : b.minute)) - (a.day * 1440 + (a.minute == null ? 0 : a.minute)));
const groups = [];
rows.forEach(r => {let g = groups[groups.length - 1]; if (!g || g.td !== r.td) groups.push((g = {td: r.td, rows: []})); g.rows.push(r);});
return groups;
};
return {ladder, side, facts, activity, sessions, vname, opt, und, known};
})();
const dtSet = (A, k, p) => A.put('detail', x => ({inst: {...x.inst, [k]: {...(x.inst[k] || {}), ...p}}}));
const dtRead = (A, id, v) => A.put('detail', x => ({read: {...x.read, [id]: v}}));
const dtOpen = (A, k, id) => {A.do.select('news', id); dtSet(A, k, {art: id}); dtRead(A, id, true); return true;};
const dtRun = (A, r, base) => (r.kind === 'notif' ? A.do.openNotif(r.id) : r.kind === 'order' ? A.do.symbol(base, {page: 'trade'}) : r.minute != null ? A.do.replay(r.day, r.minute) : false);
const dtSrc = A => ({orders: KA.orders(A), fills: KA.fills(A), cancelled: KA.cancelled(A), alerts: KA.alerts(A), notifs: KA.notifs(A).items});
KA.part('detail', {
init: () => ({inst: {}, read: {}, flash: null, pause: null, focus: null}),
vals: (A, opts) => {
opts = opts || {};
const st = A.st, s = st.detail, d = A.do, id = opts.id || 'main', me = s.inst[id] || {}, F = KD.fmt;
const sym = KDT.known(opts.sym) ? opts.sym : st.nav.sym, o = KDT.opt(sym), base = KDT.und(sym), y = KD.SY[base];
const frag = opts.frag || 'main', box = opts.box || {w: 900, h: 460}, tab = me.tab || opts.tab || 'book';
const c = st.conn, rp = st.replay, can = A.can.trade, q = A.q(base), ps = opts.priceState || null, noLive = !!ps && !ps.showQuote, psDelayed = !!ps && ps.state === 'delayed';
const set = p => dtSet(A, id, p);
const frozen = ps ? ps.state === 'frozen' : (!c.up && !rp.on), frozenText = frozen ? KG.TEXT.frozenSince(c.lostAt) : '';
const delayed = ps ? psDelayed : (q && q.dataType === 'delayed');
const asOf = rp.on ? 'As of ' + F.dateTime(A.moment.minute < 0 ? A.moment.day - 1 : A.moment.day, A.moment.minute < 0 ? A.moment.minute + 1440 : A.moment.minute, {tz: true}) : '';
const notes = frozen ? [{t: frozenText, k: 'dt-frozen'}] : rp.on ? [{t: 'Keel does not record the book. This is today’s.', k: 'dt-notkept'}] : [];
const sel = st.sel, isSel = (k, i) => !!sel && sel.kind === k && sel.id === i;
const focus = list => () => {if (!s.focus || s.focus.id !== id || s.focus.list !== list || s.focus.sym !== sym) A.put('detail', {focus: {id, list, sym}});};
const replayAt = (day, minute) => () => d.replay(day, minute == null ? undefined : minute);
const tkLive = c.up ? st.tick : c.lostTick;
const W = box.w, H = box.h;
let bookBox = null, tapeBox = null, oneBox = null;
if (frag === 'main') {
const h = H - 42;
if (W >= 600) {const bw = Math.min(420, Math.round(W * 0.52)); bookBox = {w: bw, h}; tapeBox = {w: W - bw - 1, h};}
else {const bh = Math.round(h * 0.6); bookBox = {w: W, h: bh}; tapeBox = {w: W, h: h - bh - 1};}
oneBox = {w: W, h};
} else if (frag === 'book') bookBox = box; else if (frag === 'tape') tapeBox = box; else oneBox = box;
const show = k => (frag === 'main' ? (k === 'book' || k === 'tape' ? tab === 'book' : tab === k) : frag === k);
const book = !show('book') ? {on: false} : A.memo('dt.book.' + id, [sym, tkLive, rp.on, c.up, s.flash, bookBox.w, bookBox.h, can, st.draft && st.draft.sym, F.timeKey(), ps ? ps.state : ''], () => {
const wide = bookBox.w >= 380, head = {on: true, lad: false, cls: 'dt-book' + (wide ? ' dt-wide' : ''), k: 'dt-book', notes, delayed, asOf};
if (o) return {...head, none: true, noneText: 'IBKR sends no order book for options.', lines: []};
if (noLive) return {...head, none: true, noneText: '\u2013', delayed: false, lines: []};
const dep = KD.depth(base, tkLive, 10);
if (!dep.bids.length && !dep.asks.length) return {...head, none: true, noneText: dep.note || 'No order book.', lines: []};
const LN = 19, extra = notes.length * LN, avail = bookBox.h - 84 - (wide ? 3 : 5) * LN - extra;
const n = Math.max(1, Math.min(10, wide ? Math.floor(avail / 24) : Math.floor((avail - 4) / 48)));
const L = KDT.ladder(dep, n), dp = F.dp(base);
const lv = (r, sd) => {
const fk = sd + r.px, buy = sd === 'a', cls = 'dt-lv dt-' + sd + (s.flash === fk ? ' dt-flash' : '') + (can.ok ? '' : ' dt-inert');
return {px: F.n(r.px, dp), size: F.n(r.size, 0), venue: KDT.vname(r.mm), cls, k: 'dt-lv-' + sd + '-' + String(r.px).replace('.', '_') + '-' + r.mm,
bar: 'width: ' + Math.max(2, Math.round((r.cum / L.max) * 100)) + '%', tip: can.ok ? (buy ? 'Buy limit at ' : 'Sell limit at ') + F.n(r.px, dp) + ': puts this price into the order ticket. Nothing is sent.' : can.why,
pick: () => {
if (!can.ok) return;
const dr = A.st.draft;
if (dr && dr.sym === base) d.draft({type: 'LMT', entry: r.px}); else d.ticket({sym: base, side: buy ? 'BUY' : 'SELL', type: 'LMT', entry: r.px, page: A.st.nav.page});
A.put('detail', {flash: fk}); A.after('detail.flash', 650, () => A.put('detail', {flash: null}));
}};
};
const asks = L.asks.map(r => lv(r, 'a')), bids = L.bids.map(r => lv(r, 'b'));
const lastP = KD.prints(base, tkLive, 1)[0];
const venues = 'At bid: ' + (L.atBid.join(', ') || 'none') + ' · At ask: ' + (L.atAsk.join(', ') || 'none') + (lastP ? ' · Last: ' + KDT.vname(lastP.venue) : '');
const srcLine = dep.subscribed ? 'SMART book from ' + [...new Set(dep.bids.concat(dep.asks).map(r => KDT.vname(r.mm)))].join(', ') : dep.note;
return {...head, lad: true, ladCls: 'dt-lad' + (wide ? ' dt-two' : ''), askHead: wide ? 'Ask' : 'Price', none: false, noneText: '', asksTop: wide ? asks : asks.slice().reverse(), bids,
spread: L.spread == null ? '' : 'Spread ' + F.n(L.spread, dp) + ' · ' + F.n(L.spreadPct, 3) + '%',
lines: [{t: venues, k: 'dt-venues', tip: 'Venues at the best bid and ask (IB ticks 32 and 33) and of the last trade (84).'},
{t: srcLine, k: 'dt-subs', tip: dep.subscribed ? 'IB market depth (SMART).' : 'Depth needs an exchange subscription at IBKR.'},
{t: 'Depth lines 2 of ' + KD.BUDGET.depth, k: 'dt-budget', tip: 'IB allows ' + KD.BUDGET.depth + ' depth books at a time.'}]};
});
const tape = !show('tape') ? {on: false} : A.memo('dt.tape.' + id, [sym, tkLive, rp.on, c.up, s.pause, tapeBox.w, tapeBox.h, F.timeKey()], () => {
const paused = !!s.pause && s.pause.id === id, head = {on: true, k: 'dt-tape', cls: 'dt-tape' + (tapeBox.w >= 420 ? ' dt-wide2' : ''), notes, delayed, paused, tz: F.tzName(),
caption: paused ? 'Paused while you point here' : '5 streams max', capCls: paused ? 'tag info' : 'muted ell t-callout',
enter: () => A.put('detail', {pause: {id, tick: tkLive}}), leave: () => A.put('detail', {pause: null}), halted: !!(q && q.halted), list: false};
if (o) return {...head, none: true, noneText: 'IBKR sends no time and sales for options.', rows: []};
if (y.type === 'IND') return {...head, none: true, noneText: 'An index has no trades: IB sends its value only.', rows: []};
const tk = paused ? s.pause.tick : tkLive, avail = tapeBox.h - 56 - (notes.length + 1) * 19 - 2;
const n = Math.max(1, Math.min(30, Math.floor(avail / 24))), qq = KD.quote(base, tk), dp = F.dp(base);
const rows = KD.prints(base, tk, n).map((p, i) => {
const sd = KDT.side(p, qq.bid, qq.ask);
return {k: 'dt-pr-' + i, time: F.hmIn(0, p.minute, {sec: p.sec, refDay: 0}),
px: sd.glyph + ' ' + F.n(p.px, dp), pxCls: 'num dt-px ' + sd.cls, size: F.n(p.size, 0), venue: KDT.vname(p.venue), tip: sd.word + (p.session !== 'regular' ? ' · ' + p.session : '')};
});
const shut = KD.sessionAt(A.moment.minute, A.moment.day) === 'closed', p0 = KD.prints(base, tk, 1)[0];
return {...head, list: true, none: false, noneText: '', rows, notes: shut && p0 ? notes.concat({t: 'Last trade ' + F.hmIn(0, p0.minute, {tz: true, refDay: 0}), k: 'dt-last'}) : notes};
});
const news = !show('news') ? {on: false} : A.memo('dt.news.' + id, [base, s.read, sel, me.art, oneBox.h, rp.on, F.timeKey()], () => {
const list = KD.news(base, 12), art = me.art ? KD.article(me.art) : null;
const rows = list.map(n => {
const read = !!s.read[n.id], on = isSel('news', n.id), when = n.day === 0 ? F.hmIn(n.day, n.minute, {tz: true, refDay: 0}) : F.dateTime(n.day, n.minute, {style: 'short', tz: true});
return {k: 'dt-n-' + n.id, head: n.headline, meta: when + ' · ' + n.providerName, cls: 'row dt-nrow' + (on ? ' on' : '') + (read ? '' : ' dt-unread'),
pick: () => {focus('news')(); dtOpen(A, id, n.id);},
menu: e => d.ctx(e, [{label: 'Open Headline', run: () => dtOpen(A, id, n.id)},
{label: read ? 'Mark as Unread' : 'Mark as Read', run: () => dtRead(A, n.id, !read)},
{sep: true}, {label: 'Replay This Moment', run: replayAt(n.day, n.minute)}])};
});
const reader = art ? {on: true, head: art.headline, meta: art.providerName + ' · ' + (art.day === 0 ? F.hmIn(art.day, art.minute, {tz: true, refDay: 0}) : F.dateTime(art.day, art.minute, {style: 'short', tz: true})), syms: art.syms.join(' · '),
paras: art.paragraphs.map((t, i) => ({t, k: 'dt-p' + i})), back: () => set({art: null}), unread: () => {dtRead(A, art.id, false); set({art: null});}, replay: replayAt(art.day, art.minute)} : {on: false};
return {on: true, k: 'dt-news', list: !art, rows, reader, empty: !rows.length, emptyText: 'No headlines for ' + base + ' yet. They arrive from Briefing.com and Dow Jones while Keel is connected.',
caption: 'Headlines: Briefing.com, Dow Jones (free with IB)'};
});
const facts = !show('facts') ? {on: false} : A.memo('dt.facts.' + id, [sym, q, A.moment.day, A.moment.minute, frozen, F.timeKey()], () => {
const secs = KDT.facts(sym, q, A.moment).map((g, gi) => ({head: g.head, k: 'dt-fg' + gi, rows: g.rows.map((r, i) => ({...r, k: 'dt-f' + gi + '-' + i, plain: !r.range && !r.link,
go: r.link ? () => d.symbol(o ? base : y.proxy || base, {page: A.st.nav.page}) : null}))}));
return {on: true, k: 'dt-facts', secs, notes: frozen ? notes : []};
});
const activity = !show('activity') ? {on: false} : A.memo('dt.act.' + id, [oneBox.w, sym, KA.orders(A), KA.fills(A), KA.cancelled(A), KA.alerts(A), KA.notifs(A), sel, can, F.timeKey()], () => {
const groups = KDT.activity(sym, dtSrc(A));
const run = r => () => dtRun(A, r, base);
return {on: true, k: 'dt-act', cls: 'dt-act' + (oneBox.w < 420 ? ' dt-narrow' : ''), empty: !groups.length, emptyText: 'Nothing has happened in ' + base + ' yet. Its orders, fills and alerts show here.', emptyAct: y && y.tradable ? 'New Order…' : 'Show ' + (y ? y.proxy : base), emptyGo: () => (y && y.tradable ? d.ticket({sym: base}) : d.symbol(y.proxy)), emptyCls: 'btn sm' + (y && y.tradable && !can.ok ? ' off' : ''), emptyWhy: y && y.tradable ? can.why : '',
groups: groups.map(g => {const di = KD.dayInfo(g.td); return {k: 'dt-g' + g.td, head: di ? di.label + (g.td === 0 ? ' · today' : '') : 'Trade date ' + g.td,
rows: g.rows.map(r => {
const on = isSel(r.kind, r.id), past = r.minute != null && r.kind !== 'order' && r.kind !== 'alert';
const items = [{label: r.kind === 'notif' ? 'Open Notification' : r.kind === 'order' ? 'Show ' + base + ' on Trade' : 'Select', run: r.kind === 'fill' || r.kind === 'cancelled' ? () => d.select(r.kind, r.id) : run(r)}];
if (r.kind === 'order') items.push({label: 'Cancel Order…', off: !can.ok, why: can.why, run: () => d.askCancel(r.id)});
if (past) items.push({sep: true}, {label: 'Replay This Moment', run: replayAt(r.day, r.minute)});
return {k: 'dt-a-' + r.id, cls: 'row dt-arow' + (on ? ' on' : ''), time: r.minute == null ? F.dayShort(r.day) : F.hmIn(r.day, r.minute, {refDay: g.td}), timeTip: past ? 'Replay This Moment' : '', word: r.word, text: r.text, source: r.source, tip: r.tip,
past, sel: on && past, replay: replayAt(r.day, r.minute), timeGo: e => {if (past) {e.stopPropagation(); d.replay(r.day, r.minute);}},
pick: () => {focus('activity')(); d.select(r.kind, r.id);}, open: run(r), menu: e => {focus('activity')(); d.select(r.kind, r.id); d.ctx(e, items);}};
})};
})};
});
const TABS = [['book', 'Book'], ['news', 'News'], ['facts', 'Facts'], ['activity', 'Activity']];
const title = o ? o.label : base + (y ? ' · ' + y.name : '');
return {
title, tab, k: 'dt-main', isBook: tab === 'book', isNews: tab === 'news', isFacts: tab === 'facts', isAct: tab === 'activity',
bodyCls: 'dt-body' + (W >= 600 ? ' dt-side' : ' dt-stack'),
tabs: TABS.map(([k, label]) => ({label, k: 'dt-tab-' + k, cls: 'tab' + (tab === k ? ' on' : ''), pick: () => set({tab: k})})),
book, tape, news, facts, activity,
};
},
// Up / Down walk the list that has the selection; Return runs the row's default action
key: (A, e) => {
const s = A.st.detail, f = s.focus, sel = A.st.sel;
if (!f || !sel || A.st.ui.pop || KU.typing(e) || !/^(ArrowUp|ArrowDown|Enter)$/.test(e.key)) return false;
let ids = [];
if (f.list === 'news') ids = KD.news(KDT.und(f.sym), 12).map(n => ({kind: 'news', id: n.id}));
else ids = [].concat(...KDT.activity(f.sym, dtSrc(A)).map(g => g.rows)).map(r => ({kind: r.kind, id: r.id, r}));
const i = ids.findIndex(x => x.kind === sel.kind && x.id === sel.id);
if (i < 0) return false;
if (e.key === 'Enter') {
const x = ids[i];
if (f.list === 'news') return dtOpen(A, f.id, x.id);
return dtRun(A, x.r, KDT.und(f.sym)) !== false;
}
const j = Math.max(0, Math.min(ids.length - 1, i + (e.key === 'ArrowDown' ? 1 : -1)));
A.do.select(ids[j].kind, ids[j].id);
if (f.list === 'news') {const art = (s.inst[f.id] || {}).art; if (art) dtOpen(A, f.id, ids[j].id);}
return true;
},
// Esc closes an open article first
esc: A => {
const inst = A.st.detail.inst, open = Object.keys(inst).filter(k => inst[k].art);
if (!open.length) return false;
A.put('detail', y => {const n = {...y.inst}; open.forEach(k => {n[k] = {...n[k], art: null};}); return {inst: n};});
return true;
},
cmd: (A, id, arg) => {
if (id !== 'detail.tab' || !arg) return false;
dtSet(A, arg.id || 'main', {tab: arg.tab});
return true;
},
});
