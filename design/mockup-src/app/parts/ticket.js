/* Keel app kit, part "ticket": the order form for core's one draft. Prefix tk-. Guide: kit/app/guide/ticket.md
Fragments: main (= header fside fqty ftype fprice fbracket ftif fhours fmore footer, then actions), each of those alone, overlay.
Options: {compact: true (hours as a pop-up button), ineligible: '<IB reason>' (from contract details), modify: '<orderId>'}.
Slice st.ticket (interface state only): {id: draft id the texts belong to, tx: {field: text being typed}, said: 'group:item' (the reason line
of the last inert item pressed), more: true (More from IB open), kb: true + kbSel (Return belongs to the ticket), mtif: modify-mode TIF} */
(() => {
const F = KD.fmt, MINUS = '−';
const n2 = v => F.n(v, 2), n0 = v => F.n(v, 0);
const usd = v => (v < 0 ? MINUS : '') + '$' + F.n(Math.abs(v), 2);
const usd0 = v => '$' + F.n(Math.abs(v), Math.abs(v) >= 1000 ? 0 : 2);
const dot = s => (s && !/[.?!]$/.test(s) ? s + '.' : s || '');
const TIFS = ['DAY', 'GTC', 'IOC', 'GTD', 'OPG', 'FOK'];
const MODES = [['shares', 'Shares'], ['usd', '$'], ['risk', 'Risk $']];
const QF = {shares: 'qty', usd: 'usd', risk: 'risk'};
// typed text that is committed at once (a number, a step, a whole word); anything else (b, as, mi) resolves on Return or when the field is left
const SURE = /^([$+\-]?[\d.,]+\s*[km%]?|(bid|ask|mid|last)([+\-][\d.,]+%?)?)$/i;
const PXERR = 'Type a price, or bid, ask, mid, last, +0.5% or \u22121';
const pxParse = (v, ctx) => {const r = KU.price(v, ctx); return r.ok || !/^Type a price/.test(r.error) ? r : {ok: false, error: PXERR};};
// the problem text of KD.ticket → the field it belongs under
const fieldOf = (p, type) => /limit price/i.test(p) ? (type === 'STP LMT' ? 'entry' : 'entry') : /Enter a stop price/i.test(p) ? 'entry' : /trailing/i.test(p) ? 'trail' : /stop must sit|stop is on the wrong/i.test(p) ? (type === 'STP' ? 'entry' : type === 'STP LMT' ? 'trigger' : 'stop') : /target/i.test(p) ? 'target' : /share|size|quantity|risk|buying power|zero/i.test(p) ? 'qty' : '';
const hasTypedPx = d => {
const E = entryOfD(d);
if (!E) return false;
if (E.fields.some(f => f.id === 'lmt')) return d.entry > 0;
if (E.fields.some(f => f.id === 'stp')) return d[E.fields.find(f => f.id === 'stp').key] > 0;
if (E.fields.some(f => f.id === 'trg')) return d.trigger > 0;
if (E.fields.some(f => f.id === 'start')) return d.initStop > 0;
return false;
};

const V = {}; // view-model builders, one per fragment
const untx = (A, f) => A.put('ticket', u => {const tx = {...u.tx}; delete tx[f]; return {tx};});
const QB = q => ({bid: q.bid, ask: q.ask, last: q.last});
const tickOf = sym => (KD.SY[sym] && KD.SY[sym].minTick) || 0.01;

V.header = (A, c) => {
const {d, q, I, opts, noLive, isFrozen, isDelayed} = c, fz = isFrozen, del = isDelayed, rp = !noLive && !del && !!q.replay;
const up = q.chg >= 0, ND = '\u2013';
return {sym: d.sym, name: I.name, last: noLive ? ND : n2(q.last), chg: noLive ? ND : (up ? '+' : MINUS) + n2(Math.abs(q.chg)) + ' (' + F.pct(q.chgPct) + ')', chgCls: noLive ? 'num muted' : 'num ' + (up ? 'up' : 'down'),
bidAsk: noLive ? ND + ' \u00d7 ' + ND : n2(q.bid) + ' × ' + n2(q.ask), sizes: noLive ? ND + ' \u00d7 ' + ND : n0(q.bidSize) + ' × ' + n0(q.askSize), pxCls: 'tk-px' + (fz ? ' tk-fz' : ''),
mark: fz ? 'Frozen' : del ? 'Delayed' : rp ? 'Replay' : '', markOn: !fz && (del || rp), markCls: 'tag ' + (fz ? '' : del ? 'warn' : 'info'),
markTip: fz ? 'Frozen since ' + c.st.conn.lostAt + ': not connected.' : del ? 'Delayed about 15 minutes: no live data subscription for this symbol.' : rp ? 'The prices of the day being replayed.' : '',
frozenLine: fz ? 'Frozen since ' + c.st.conn.lostAt + '.' : '', frozenOn: fz,
inelig: opts.ineligible ? 'IB says your account cannot trade this: ' + dot(opts.ineligible) : '', ineligOn: !!opts.ineligible,
optOn: !!c.opt, optTitle: c.opt ? c.oq.label : '', optLast: c.opt ? (noLive ? ND : n2(c.oq.last)) : '', optBidAsk: c.opt ? (noLive ? ND + ' \u00d7 ' + ND : n2(c.oq.bid) + ' × ' + n2(c.oq.ask)) : '', optGreeks: c.opt ? (noLive ? 'IV \u2013 \u00b7 Delta \u2013' : 'IV ' + F.n(c.oq.iv * 100, 1) + '% · Delta ' + F.n(c.oq.delta, 2)) : '',
modOn: !!c.mod, modTitle: c.mod ? 'Modify: ' + c.mod.v.title : '', modLine: c.mod ? 'A working order keeps its trading hours; its time in force can change only between DAY and GTC, or to IOC.' : ''};
};

V.fside = (A, c) => {
const {d, held} = c, buy = d.side === 'BUY';
const items = [['BUY', 'Buy'], ['SELL', 'Sell']].map(([id, label]) => ({label, k: 'tk-side-' + id.toLowerCase(), cls: 'seg-i' + (d.side === id ? ' on' : ''),
tip: id === 'BUY' ? 'Choose Buy (B)' : 'Choose Sell (S)', pick: () => d.side !== id && !c.mod && A.do.draft({side: id})}));
const cn = v => n0(v) + (v === 1 ? ' contract' : ' contracts'), line = c.opt ? (buy ? (held > 0 ? 'Buying adds to the ' + cn(held) + ' you hold.' : held < 0 ? 'Buying covers your short of ' + cn(-held) + '.' : 'Buying opens a position in ' + c.oq.label + '.') : held > 0 ? 'Selling reduces the ' + cn(held) + ' you hold.' : 'You hold none of this contract: selling writes it (a short option).') : buy ? (held > 0 ? 'Buying adds to the ' + n0(held) + ' ' + d.sym + ' you hold.' : held < 0 ? 'Buying covers your short of ' + n0(-held) + '.' : 'Buying opens a position in ' + d.sym + '.')
: held > 0 ? 'Selling reduces the ' + n0(held) + ' ' + d.sym + ' you hold.' : 'You hold no ' + d.sym + ': selling opens a short position.';
return {items, word: buy ? 'Buy' : 'Sell', wordCls: 'tk-word ' + (buy ? 'up' : 'down'), line, segCls: 'seg sm tk-seg' + (c.mod ? ' off' : '')};
};

// one typed field: text while typing, else the draft's value; parse on every keystroke, commit what parses
const fieldVm = (A, c, f, label, shown, parse, commit, opt) => {
const s = c.ui, typing = s.id === c.d.id && s.tx && Object.prototype.hasOwnProperty.call(s.tx, f), text = typing ? s.tx[f] : shown;
const r = typing ? parse(text) : null, err = (r && !r.ok ? dot(r.error) : '') || c.probs[f] || '';
const setTx = v => A.put('ticket', u => ({id: c.d.id, tx: {...(u.id === c.d.id ? u.tx : null), [f]: v}}));
const done = () => A.put('ticket', u => {const tx = {...u.tx}; const p = parse(tx[f] == null ? '' : tx[f]); if (p.ok || tx[f] === undefined) delete tx[f]; return {tx};});
return {f, label, text, k: 'tk-f-' + f, cls: 'field num tk-in' + (opt && opt.narrow ? ' tk-tin' : '') + (err ? ' err' : ''), err, errOn: !!err, note: r && r.ok ? r.note : '', noteOn: !!(r && r.ok && r.note), tz: '',
type: e => {const v = e.target.value; setTx(v); const p = parse(v); if (p.ok && (opt && opt.commitNow ? true : SURE.test(String(v).trim()))) commit(p.value); else if (opt && opt.empty && !String(v).trim()) opt.empty();},
// a price field that gets the keyboard takes the price it shows: from then on the draft no longer follows the market, so a tick cannot rewrite the field under the caret (review of 2026-12-20)
focus: () => {if (c.d.touched === false && !typing && /^(entry|trigger|stop|target)$/.test(f)) {const p = parse(shown); if (p && p.ok) commit(p.value);}},
blur: () => {const p = typing && parse(text); if (p && p.ok) commit(p.value); done();}, done,
up: e => opt.step(1, !!(e && e.shiftKey)), dn: e => opt.step(-1, !!(e && e.shiftKey)),
wheel: e => {if (typeof document !== 'undefined' && document.activeElement === e.target && e.deltaY) opt.step(e.deltaY < 0 ? 1 : -1, !!e.shiftKey);},
upTip: opt.upTip || 'Raise by one price step (Shift: ten)', dnTip: opt.dnTip || 'Lower by one price step (Shift: ten)'};
};

V.fqty = (A, c) => {
if (c.opt) return qtyOpt(A, c);
const {d, t, held} = c, mode = d.qtyMode || 'shares', f = QF[mode];
const conv = (to) => {
if (to === mode) return;
// to Dollars at Risk without a stop there is no distance to convert with: the draft keeps its own risk amount (Settings' risk per trade) instead of taking the whole order value as the risk (review of 2026-12-20)
const cur = mode === 'shares' ? d.qty : d[f], stp = t.stop || d.stop, v = c.pxMissing || (to === 'risk' && !stp) ? null : KU.convertQty(mode, to, +cur || 0, {entry: t.price, stop: stp});
A.do.draft({qtyMode: to, ...(v != null && v > 0 ? {[QF[to]]: v} : null)});
A.put('ticket', {tx: {}});
};
const modes = MODES.map(([id, label]) => ({label, k: 'tk-mode-' + id, cls: 'seg-i' + (mode === id ? ' on' : ''), pick: () => conv(id),
tip: id === 'shares' ? 'Size the order in shares' : id === 'usd' ? 'Size the order by a dollar amount' : 'Size the order by the dollars you risk to the stop'}));
const cur = mode === 'shares' ? d.qty : d[f], shown = cur == null ? '' : mode === 'shares' ? String(cur) : F.n(cur, 0).replace(/,/g, '');
const ctx = {position: held, buyingPower: c.acct.buyingPower, ...(c.pxMissing ? null : {entry: t.price}), stop: t.stop || d.stop, ...(c.noLive ? null : {last: c.q.last})};
const fv = fieldVm(A, c, 'qty', mode === 'shares' ? 'Quantity' : mode === 'usd' ? 'Amount' : 'Risk', shown, v => (String(v).trim() ? KU.qty(v, mode, ctx) : {ok: false, error: mode === 'shares' ? 'Enter a quantity' : 'Enter an amount'}),
v => c.w({[f]: v}), {step: (dir, big) => {const s = mode === 'shares' ? (big ? 100 : 1) : big ? 1000 : 100, v = Math.max(s, (+cur || 0) + dir * s); c.w({[f]: v}); untx(A, 'qty');},
upTip: mode === 'shares' ? 'Add one share (Shift: 100)' : 'Add $100 (Shift: $1,000)', dnTip: mode === 'shares' ? 'Remove one share (Shift: 100)' : 'Remove $100 (Shift: $1,000)'});
const sh = t.shares, pbad = (t.fieldProblems || []).some(p => p.field !== 'qty'); // review S11: no amount built on a price field in error
const line = pbad ? '' : mode === 'shares' ? (sh ? (c.pxMissing ? '= \u2013' : '= ' + usd(t.notional) + ' at ' + n2(t.price)) : '') : mode === 'usd' ? (c.pxMissing ? '= \u2013' : sh ? '= ' + n0(sh) + ' shares. Whole shares only.' : 'Whole shares only.')
: (t.stop ? (c.pxMissing ? '= \u2013' : 'Risk ' + usd0(d.risk || 0) + ' ÷ ' + n2(Math.abs(t.price - t.stop)) + ' to the stop = ' + n0(sh) + ' shares') : 'Risk $ needs a stop: set one under Stop and target.');
const needStop = mode === 'risk' && !t.stop;
const quick = d.side === 'SELL' && held > 0 ? [[25, '25%'], [50, '50%'], [100, 'All']].map(([p, label]) => ({label, k: 'tk-q' + p, tip: 'Sell ' + (p === 100 ? 'all ' : p + '% of ') + 'the ' + n0(held) + ' shares you hold',
pick: () => {c.w({qtyMode: 'shares', qty: Math.max(1, Math.floor((held * p) / 100))}); A.put('ticket', {tx: {}});}})) : [];
return {modes, field: fv, line, lineOn: !!line, needStop, addStop: () => c.w({bracket: true, stop: c.defStop()}), quick, quickOn: quick.length > 0, segCls: 'seg sm tk-seg' + (c.mod ? ' off' : ''), modesOn: true};
};

// the option ticket's quantity: contracts only (r13/ORDER-WINDOW-TYPES.md 2.5)
const qtyOpt = (A, c) => {
const {d, t, held} = c, cur = d.qty;
const fv = fieldVm(A, c, 'qty', 'Contracts', cur == null ? '' : String(cur), v => {if (!String(v).trim()) return {ok: false, error: 'Enter a number of contracts'}; const n = +String(v).replace(/[,\s]/g, ''); return n >= 1 && n % 1 === 0 ? {ok: true, value: n, note: ''} : {ok: false, error: 'Whole contracts only, 1 or more'};},
v => c.w({qty: v}), {step: (dir, big) => {c.w({qty: Math.max(1, (+cur || 0) + dir * (big ? 10 : 1))}); untx(A, 'qty');}, upTip: 'Add one contract (Shift: ten)', dnTip: 'Remove one contract (Shift: ten)'});
const line = t.shares ? (c.pxMissing ? '= \u2013' : '= ' + usd(t.notional) + ' (' + n2(t.price) + ' × 100 × ' + n0(t.shares) + ')') : '';
const quick = d.side === 'SELL' && held > 0 ? [[25, '25%'], [50, '50%'], [100, 'All']].map(([p, label]) => ({label, k: 'tk-q' + p, tip: 'Sell ' + (p === 100 ? 'all ' : p + '% of ') + 'the ' + n0(held) + ' contracts you hold',
pick: () => {c.w({qty: Math.max(1, Math.floor((held * p) / 100))}); A.put('ticket', {tx: {}});}})) : [];
return {modes: [], field: fv, line, lineOn: !!line, needStop: false, addStop: () => {}, quick, quickOn: quick.length > 0, segCls: 'seg sm tk-seg off', modesOn: false};
};
// the 18-entry type menu of r13/ORDER-WINDOW-TYPES.md (KD.ORDER_MENU): the entry of a draft, the menu, the switch
const MENU = () => KD.ORDER_MENU || [];
const entryOfD = d => MENU().find(e => e.id === KD.entryOf(d.type, d.tif)) || MENU()[0];
const noteOf = (x, side) => (typeof x.note === 'string' ? x.note : x.note[side === 'SELL' ? 'SELL' : 'BUY']);
const OM_WORK = 'A working order keeps its order type: cancel it and place a new order to change it.';
const grid = (v, t) => Math.round(Math.round(v / t) * t * 100) / 100;
const rowY = (its, n) => its.slice(0, n).reduce((y, i) => y + (i.sep ? 11 : i.head ? 20 : 24), 5); // as chrome's menus draw them
// what a switch of type writes (section 2.3): a price moves only into a field of the same meaning; a new field starts from its default (D10, D11)
const typePatch = (c, X) => {
const {d, q, E} = c, tk = c.tick, buy = d.side !== 'SELL', last = q.last, p = {type: X.api.type}, m = {};
E.fields.forEach(f => {if (/^(lmt|stp|trg)$/.test(f.id) && d[f.key] > 0) m[f.id] = d[f.key];});
const K = {lmt: m.lmt || d.keepLmt, stp: m.stp || d.keepStp, trg: m.trg || d.keepTrg}, has = id => X.fields.find(f => f.id === id);
p.keepLmt = K.lmt || null; p.keepStp = K.stp || null; p.keepTrg = K.trg || null;
// defaults 1 % from the last price and at least three price steps past it: on an option 1 % is less than a step (4.60 × 1 % < 0.05), and one step is gone at the next tick
const up = v => Math.round(Math.ceil(v / tk - 1e-9) * tk * 100) / 100, dn = v => Math.round(Math.floor(v / tk + 1e-9) * tk * 100) / 100; // rounded away from the market, never onto it
if (has('stp')) p[has('stp').key] = K.stp || (c.noLive ? null : (buy ? up(Math.max(last * 1.01, last + 3 * tk)) : dn(Math.min(last * 0.99, last - 3 * tk))));
if (has('trg')) p.trigger = K.trg || (c.noLive ? null : (buy ? dn(Math.min(last * 0.99, last - 3 * tk)) : up(Math.max(last * 1.01, last + 3 * tk))));
if (has('lmt')) p.entry = K.lmt || (X.id === 'STP LMT' || X.id === 'LIT' ? p.trigger : c.noLive ? null : buy ? q.ask : q.bid);
let far = '';
if (/^(STP LMT|LIT)$/.test(X.id) && K.lmt && p.trigger > 0 && (buy ? K.lmt < p.trigger : K.lmt > p.trigger)) {far = 'Limit set to the ' + (X.id === 'LIT' ? 'trigger ' : 'stop ') + n2(p.trigger) + ': your limit ' + n2(K.lmt) + ' was ' + (buy ? 'under' : 'above') + ' it and would fill only if the price came back.'; p.entry = p.trigger;} // review S2: F1's default wins over the carry-over when the limit is on the far side
if (has('trail') && !(d.trail && (d.trail.amt > 0 || d.trail.pct > 0))) p.trail = c.noLive ? null : {amt: Math.max(tk, grid(last * 0.01, tk))};
if (has('start') && !(E.group === 'trailing' && (E.id === 'TRAIL MIT') === (X.id === 'TRAIL MIT'))) p.initStop = null;
if (has('lmtOffset') && d.lmtOffset == null) p.lmtOffset = c.noLive ? null : Math.max(tk, grid(last * 0.001, tk));
if (has('offset')) {const snap = /^SNAP/.test(X.id); if (d.offset == null || (snap && d.offsetMode === 'pct')) {p.offset = snap ? 0 : tk; p.offsetMode = 'amt';}}
let said = far;
const was = E.api.tif === 'OPG', is = X.api.tif === 'OPG';
if (is && !was) {p.tif = 'OPG'; p.tifBefore = d.tif; if (d.tif !== 'DAY') said = (said ? said + ' ' : '') + 'Time in force: at the open. Your ' + d.tif + ' comes back if you choose another type.';}
else if (was && !is) {const back = d.tifBefore || 'DAY'; p.tifBefore = null; if (/^(MOC|LOC)$/.test(X.id) && back !== 'DAY') {p.tif = 'DAY'; said = 'Time in force: DAY. ' + X.label + ' is a DAY order only.';} else {p.tif = back; if (back !== 'DAY') said = 'Time in force back to ' + back + '.';}}
return {p, said};
};

V.ftype = (A, c) => {
const {d, E} = c, inert = c.inert;
const why = x => (c.offered && !c.offered.includes(x.api.type) ? 'Not offered by IBKR for this contract.' : '') || (c.mod ? (x.id === E.id ? '' : OM_WORK) : (inert.type && inert.type[x.id]) || '');
const items = [];
(KD.ORDER_GROUPS || []).forEach((g, gi) => {
if (gi) items.push({sep: true});
items.push({head: g.label});
MENU().filter(x => x.group === g.id).forEach(x => {const w = why(x); items.push({id: 'ot-' + x.id.replace(/[ +]/g, '-'), label: x.label, chk: x.id === E.id, off: !!w, why: w || noteOf(x, d.side), run: () => c.pickType(x), inert: w ? () => A.put('ticket', {said: 'type:' + w, saidAt: d.type + '|' + d.tif + '|' + d.id, saidErr: true}) : null});}); // an inert entry pressed: its reason stays under the pop-up, in red, until the next change
});
const open = e => {
const el = e && e.currentTarget, root = el && el.closest && el.closest('[data-root]'), b = root ? KU.box(el, root, root.offsetWidth || 1440) : {x: 0, y: 0, w: 0, h: 0};
const at = Math.max(0, items.findIndex(i => i.chk)), h = rowY(items, items.length) + 5, y = Math.max(30, Math.min(b.y + b.h / 2 - 12 - rowY(items, at), 890 - h)); // the chosen entry over the button
A.do.ctx({x: b.x - 8, y}, items, {at});
};
const key = e => {if (c.mod || !e || !/^( |Enter|ArrowDown|ArrowUp)$/.test(e.key)) return; if (e.preventDefault) e.preventDefault(); if (e.stopPropagation) e.stopPropagation(); open(e);};
const curWhy = (inert.type && inert.type[E.id]) || '', sm = /^type:(.*)$/.exec(c.ui.said || ''), saidOn = !!(sm && c.ui.saidAt === d.type + '|' + d.tif + '|' + d.id);
const lines = [noteOf(E, d.side)].concat(c.opt && E.optNote ? [E.optNote] : []).join(' ');
return {label: E.label, note: curWhy || lines, noteCls: curWhy ? 'tk-line tk-err' : 'tk-line', open, key, tab: c.mod ? '-1' : '0', k: 'tk-type', popCls: 'popup sm tk-pop' + (c.mod ? ' off' : ''), tip: 'Choose the order type',
paper: E.paperNote || '', paperOn: !!E.paperNote, said: saidOn ? sm[1] : '', saidOn, saidCls: 'tk-line' + (saidOn && c.ui.saidErr ? ' tk-err' : '')};
};

// the line under a type's fields (section 2.2)
const typeLine = (c, E, L) => {
const {d, q} = c, buy = d.side !== 'SELL', near = buy ? q.ask : q.bid, sd = buy ? 'ask' : 'bid', au = KD.auctionAt ? KD.auctionAt(E.id) : null;
const off = d.offset == null ? '0.00' : E.id === 'REL' && d.offsetMode === 'pct' ? F.n(+d.offset, 2) + ' %' : n2(+d.offset);
if (c.noLive && !/^(MKT\+OPG|LMT\+OPG|MOC|LOC)$/.test(E.id)) return '';
switch (E.id) {
case 'MKT': return 'Fills at the market: about ' + n2(near) + ' now (the ' + sd + ').';
case 'MTL': return 'Fills at about ' + n2(near) + ' now (the ' + sd + '); what is left waits as a limit at its first price.';
case 'MIDPRICE': return 'Midpoint now ' + F.n(L.mid, 3) + '.';
case 'TRAIL': case 'TRAIL LIMIT': return L.start == null ? '' : 'Stop now ' + n2(L.start) + '; it ' + (buy ? 'falls with the price and never rises.' : 'rises with the price and never falls.') + (E.id === 'TRAIL LIMIT' && L.limit != null ? ' Then a limit at ' + n2(L.limit) + ' (' + n2(Math.abs(L.limit - L.start)) + (buy ? ' over' : ' under') + ' the stop).' : '');
case 'TRAIL MIT': return L.start == null ? '' : 'Trigger now ' + n2(L.start) + '; it ' + (buy ? 'rises with the price and never falls.' : 'falls with the price and never rises.');
case 'MKT+OPG': case 'LMT+OPG': return au ? 'Fills in the opening auction at ' + au.time + ' ' + F.tzName() + ' on ' + au.day + '.' : '';
case 'MOC': case 'LOC': return au ? 'Fills in the closing auction at ' + au.time + ' ' + F.tzName() + ' ' + (au.today ? 'today.' : 'on ' + au.day + '.') : '';
case 'REL': return L.peg == null ? '' : 'Price now ' + n2(L.peg) + ': the ' + (buy ? 'bid plus ' : 'ask less ') + off + '. It moves with the ' + (buy ? 'bid.' : 'ask.') + (L.cap != null && (buy ? L.cap < L.peg : L.cap > L.peg) ? ' Capped at ' + n2(L.cap) + '.' : '');
case 'SNAP MID': return L.peg == null ? '' : 'Set at about ' + n2(L.peg) + ' if IB received it now (midpoint ' + (buy ? 'less ' : 'plus ') + off + ').';
case 'SNAP MKT': return L.peg == null ? '' : 'Set at about ' + n2(L.peg) + ' if IB received it now (the ' + sd + (buy ? ' less ' : ' plus ') + off + ').';
default: return '';
}
};

V.fprice = (A, c) => {
const {d, t, q, E, noLive} = c, tk = c.tick, L = t.levels || {}, buy = d.side !== 'SELL';
const distOf = v => {if (noLive) return ''; const dd = v > 0 ? v - q.last : null, pc = dd != null ? (dd / q.last) * 100 : 0; return dd == null ? '' : Math.abs(dd) < tk / 2 ? 'At the last price' : n2(Math.abs(dd)) + ' ' + (dd > 0 ? 'above' : 'below') + ' the last price (' + F.n(Math.abs(pc), 2) + '%)';};
const pctx = ref => (noLive ? {tick: tk, ...(ref ? {ref} : null)} : {...QB(q), ref: ref || q.last, tick: tk});
const plain = {unit: false, units: [], unitLabel: '', quick: [], quickOn: false};
const fields = E.fields.map(fd => {
if (fd.id === 'trail') {
const tr = d.trail || {}, pct = tr.pct != null && !tr.amt, cur = pct ? tr.pct : tr.amt, shown = cur == null ? '' : n2(cur).replace(/,/g, '');
const fv = fieldVm(A, c, 'trail', pct ? 'Trailing %' : 'Trailing amount', shown, v => {const n = parseFloat(String(v).replace(/[$%,\s]/g, '')); return n > 0 ? {ok: true, value: n, note: ''} : {ok: false, error: 'Enter a trailing amount above zero'};},
v => c.w({trail: pct ? {pct: v} : {amt: v}}), {step: (dir, big) => c.w({trail: pct ? {pct: Math.max(0.1, +((+cur || 0) + dir * (big ? 1 : 0.1)).toFixed(2))} : {amt: Math.max(tk, KU.step(+cur || 0, dir, tk, big))}}), upTip: 'Widen the trail (Shift: ten steps)', dnTip: 'Narrow the trail (Shift: ten steps)'});
return {...fv, ...plain, unit: true, unitLabel: 'Trail by', units: [['amt', '$'], ['pct', '%']].map(([u, l]) => ({label: l, k: 'tk-tr-' + u, cls: 'seg-i' + ((u === 'pct') === pct ? ' on' : ''), pick: () => (u === 'pct') !== pct && c.w({trail: u === 'pct' ? {pct: !noLive && cur ? +(cur / q.last * 100).toFixed(2) : 1} : {amt: !noLive && cur ? grid(q.last * cur / 100, tk) : noLive ? 1 : grid(q.last * 0.01, tk)}})})),
dist: '', distOn: false};
}
if (fd.id === 'start') {
const sv = noLive ? d.initStop : L.start, fv = fieldVm(A, c, 'initStop', c.mod ? (E.id === 'TRAIL MIT' ? 'Trigger now' : 'Stop now') : 'Starts at', sv == null ? '' : n2(sv).replace(/,/g, ''), v => pxParse(v, pctx(sv)), v => c.w({initStop: v}),
{step: (dir, big) => {if (noLive && !sv) return; c.w({initStop: KU.step(+sv || q.last, dir, tk, big)}); untx(A, 'initStop');}, empty: () => c.w({initStop: null})});
const dist = noLive ? '' : c.mod ? (sv == null ? '' : 'Where the order stands now at IB; it moves only ' + ((E.id === 'TRAIL MIT') !== buy ? 'down' : 'up') + ' with the price.') : d.initStop > 0 ? distOf(sv) : sv == null ? '' : 'Follows the quote until you change it.';
return {...fv, ...plain, dist, distOn: !!dist};
}
if (fd.id === 'lmtOffset' || fd.id === 'offset') {
const k = fd.id, pm = k === 'offset' && E.id === 'REL' && d.offsetMode === 'pct', cur = d[k], shown = cur == null ? '' : pm ? String(+cur) : n2(cur).replace(/,/g, '');
const err0 = k === 'lmtOffset' ? 'Enter a limit offset of 0 or more' : 'Enter an offset of 0 or more';
const parse = v => {const s = String(v).trim().replace(/[$%,\s]/g, ''), n = parseFloat(s); return !s || !/^\d*\.?\d*$/.test(s) || !isFinite(n) ? {ok: false, error: err0} : pm && !(n > 0 && n < 100) ? {ok: false, error: 'Enter a percentage above 0 and under 100'} : {ok: true, value: n, note: ''};};
const st = pm ? 0.01 : tk, fv = fieldVm(A, c, k, pm ? 'Offset %' : fd.label, shown, parse, v => c.w({[k]: v}), {step: (dir, big) => {c.w({[k]: Math.max(0, +((+cur || 0) + dir * st * (big ? 10 : 1)).toFixed(2))}); untx(A, k);},
upTip: 'Raise by one step (Shift: ten)', dnTip: 'Lower by one step (Shift: ten)'});
const base = buy ? q.bid : q.ask, units = k === 'offset' && E.id === 'REL' ? [['amt', '$'], ['pct', '%']].map(([u, l]) => ({label: l, k: 'tk-off-' + u, cls: 'seg-i' + ((u === 'pct') === pm ? ' on' : ''),
pick: () => (u === 'pct') !== pm && c.w({offsetMode: u, offset: noLive ? (u === 'pct' ? 0.1 : tk) : u === 'pct' ? Math.max(0.01, +(((+cur || 0) / base) * 100).toFixed(2)) : grid((base * (+cur || 0)) / 100, tk)})})) : [];
const dist = ''; // the type line under the fields says where the limit is
return {...fv, ...plain, unit: units.length > 0, unitLabel: 'Offset in', units, dist, distOn: !!dist};
}
// a price: lmt, stp, trg or cap
const f = fd.key, cur = d[f], cap = fd.id === 'cap', shown = cur == null ? '' : n2(cur).replace(/,/g, '');
const fv = fieldVm(A, c, f, fd.label, shown, v => (cap && !String(v).trim() ? {ok: true, value: null, note: ''} : pxParse(v, pctx(cur))), v => c.w({[f]: v}),
{step: (dir, big) => {if (noLive && !cur) return; c.w({[f]: KU.step(+cur || (cap ? L.mid || q.last : q.last), dir, tk, big)}); untx(A, f);}, empty: () => c.w({[f]: null})});
const dist = cap ? 'Optional. ' + (buy ? 'Buy: the highest price you pay.' : 'Sell: the lowest price you take.') : distOf(cur);
const noTip = c.isFrozen ? 'Not connected: no live quote' : 'No live price available';
const quick = fd.id === 'lmt' ? [['bid', 'Bid', q.bid], ['mid', 'Mid', KU.step((q.bid + q.ask) / 2, 0, tk)], ['ask', 'Ask', q.ask]].map(([w, l, v]) => (noLive
? {label: l, k: 'tk-px-' + w, cls: 'btn sm off', tip: noTip, pick: () => {}}
: {label: l, k: 'tk-px-' + w, cls: 'btn sm', tip: 'Use the ' + w + ', ' + n2(v), pick: () => {c.w({[f]: v}); untx(A, f);}})) : [];
return {...fv, ...plain, dist, distOn: !!dist, quick, quickOn: quick.length > 0};
});
const mkt = typeLine(c, E, L);
return {fields, on: fields.length > 0, mkt, mktOn: !!mkt, step: 'Price step ' + F.n(tk, 2) + ' (from IBKR)'};
};

V.fbracket = (A, c) => {
const {d, t, q, inert, noLive, pxMissing} = c, tk = c.tick, why = inert.bracket || (c.mod ? 'Attach a stop and target only to a new order.' : ''), on = !!d.bracket && !why;
const fld = f => {
const cur = d[f], shown = cur == null ? '' : n2(cur).replace(/,/g, '');
return fieldVm(A, c, f, f === 'stop' ? 'Stop' : 'Target', shown, v => pxParse(v, noLive ? {tick: tk, ...(cur || !pxMissing ? {ref: cur || t.price} : null)} : {...QB(q), ref: cur || t.price, tick: tk}), v => A.do.draft({[f]: v}),
{step: (dir, big) => {if (noLive && !cur && pxMissing) return; A.do.draft({[f]: KU.step(+cur || t.price, dir, tk, big)}); untx(A, f);}, empty: () => A.do.draft({[f]: null})});
};
const flip = () => {if (why) return A.put('ticket', {said: 'bracket'}); if (d.bracket) return A.do.draft({bracket: false}); const s = d.stop || c.defStop(), tg = d.target || c.defTarget(s); A.do.draft({bracket: true, stop: s, target: tg});};
const risk = !pxMissing && t.riskUsd != null ? MINUS + usd0(t.riskUsd) + ' at the stop' : '', rew = !pxMissing && t.rewardUsd != null ? '+' + usd0(t.rewardUsd) + ' at the target' + (t.rMultiple ? ' (' + F.n(t.rMultiple, 1) + ' R)' : '') : '';
return {on, swCls: 'sw' + (on ? ' on' : '') + (why ? ' off' : ''), rowCls: 'tk-swrow' + (why ? ' tk-dim' : ''), flip, why, whyOn: !!why, tip: why || (on ? 'Remove the stop and target' : 'Attach a stop and a target'),
stop: on ? fld('stop') : null, target: on ? fld('target') : null, sum: [risk, rew].filter(Boolean).join(' · '), sumOn: on && !!(risk || rew),
oca: 'Sent to IBKR as attached orders: when one fills, the other is cancelled.'};
};

V.ftif = (A, c) => {
const {d, inert, opt} = c, cur = c.mod ? c.mtif : d.tif;
const okMod = id => id === cur || id === 'IOC' || (/^(DAY|GTC)$/.test(cur) && /^(DAY|GTC)$/.test(id));
const why = id => (c.mod && !okMod(id) ? KD.HOURS.sentences.wtif : '') || (inert.tif && inert.tif[id]) || '';
const ids = c.mod ? TIFS.filter(id => (id !== 'FOK' || opt) && (id !== 'OPG' || cur === 'OPG')) : ['DAY', 'GTC', 'IOC', 'GTD'].concat(opt ? ['FOK'] : []), opg = !c.mod && c.E.api.tif === 'OPG';
const items = ids.map(id => {const w = why(id), x = KD.TIFS.find(z => z.id === id); return {label: id, k: 'tk-tif-' + id, tip: w || (x ? x.label + ': ' + x.note : ''), cls: 'seg-i' + (cur === id ? ' on' : '') + (w ? ' tk-dim' : ''),
pick: () => {if (w) return A.put('ticket', {said: 'tif:' + id + '@' + d.id}); if (c.mod) return A.put('ticket', {mtif: id, mid: c.mod.o.id}); if (id !== d.tif) A.do.draft({tif: id, ...(id === 'GTD' && !d.gtd ? {gtd: 'Dec 11'} : null)});}};});
const sm = /^tif:(\w+)@(.*)$/.exec(c.ui.said || ''), said = sm && sm[2] === d.id ? why(sm[1]) : '', x = KD.TIFS.find(z => z.id === cur);
const curWhy = (inert.tif && inert.tif[cur]) || '';
return {items, segOn: !opg, opgOn: opg, opgLine: 'At the open (OPG), part of ' + c.E.label + '.', note: opg ? '' : curWhy || said || (x ? x.label + ': ' + x.note : ''), noteCls: curWhy || said ? 'tk-line tk-err' : 'tk-line', noteOn: !opg, gtdOn: cur === 'GTD' && !opg, gtd: d.gtd || 'Dec 11', gtdTip: 'Choose the date the order ends',
openGtd: e => A.do.pop('ticket.gtd', e)};
};

// Simulate › Day That Closes Early: the bar and the sentences of the next half day (Thu, Dec 24, 12:42 PM); the rest of the window stays on its own day
const HALF = (() => {for (let i = 0; i < 60; i++) if ((KD.dayInfo(i) || {}).half) return i; return 0;})();
KA.halfText = (A, s) => (A.st.ticket && A.st.ticket.half ? String(s || '').replace('until ' + F.hmIn(0, 960, {tz: true}), 'until ' + F.hmIn(HALF, 780, {tz: true})).replace('until ' + F.hmIn(0, 1200, {tz: true}), 'until ' + F.hmIn(HALF, 1020, {tz: true})) : s || '');
KA.hoursMoment = A => (A.st.ticket && A.st.ticket.half ? {day: HALF, minute: 762} : A.moment);
V.fhours = (A, c) => {
const {d, opts} = c, kind = c.opt ? 'OPT' : 'STK';
const order = {sym: d.sym, kind, type: d.type, tif: c.mod ? c.mtif : d.tif, hours: c.mod ? c.mod.o.hours : d.hours, bracket: !!d.bracket, iceberg: d.iceberg, condition: !!(d.conditions && d.conditions.length) || !!d.cancelIf, goodAfter: d.goodAfter, working: !!c.mod};
const pop = c.st.ui.pop, menuOpen = !!pop && pop.id === 'ticket.hours';
return KHR.vals({order, moment: KA.hoursMoment(A), set: c.mod ? undefined : k => A.do.draft({hours: k}), menuOpen, openMenu: e => A.do.pop('ticket.hours', e), closeMenu: () => A.do.pop(null)});
};

const condText = (x, c) => (x.kind === 'time' ? (c ? 'Cancel ' : 'Send only ') + (x.op || 'after') + ' ' + F.hmIn(x.day || 0, x.minute, {tz: true, refDay: 0}) : (c ? 'Cancel if ' + x.sym + ' ' + (x.op === 'above' ? 'rises above ' : 'falls below ') : 'Send only when ' + x.sym + ' is ' + x.op + ' ') + n2(x.px));
const gaOf = v => (v && v.minute != null ? {day: v.day || 0, minute: v.minute} : typeof v === 'string' && v.trim() ? (r => (r.ok ? {day: r.day, minute: r.minute} : null))(KD.parseTimeInput(v, 0, 'ny')) : null);
const parseTimeIn = (v, td) => {const r = KD.parseTimeInput(v, td); return r.ok ? {ok: true, value: {day: r.day, minute: r.minute}, r, note: ''} : {ok: false, error: 'Type a time such as ' + F.hmIn(td, 945)};};
const gaStep = (g, dir, td) => {const a = Math.max((td - 1) * 1440 + 1200, Math.min(td * 1440 + 1199, (g ? g.day * 1440 + g.minute + dir * 15 : td * 1440 + 600))), d = Math.floor(a / 1440); return {day: d, minute: a - d * 1440};};

V.fmore = (A, c) => {
const {d, t, q} = c, open = !!c.ui.more, HX = KD.HOURS.sentences, always = d.hours === 'always', tk = c.tick;
const count = [d.algo, (d.conditions && d.conditions.length) || d.cancelIf, d.goodAfter, d.iceberg, d.adjust].filter(Boolean).length, IN = c.inert, misfit = (c.chk.problems || []).filter(p => /^(algo|cond|cancelIf|iceberg|adjust)$/.test(p.field));
const out = {open, count, label: 'More from IB' + (count ? ' (' + count + ' set' + (misfit.length ? ', ' + misfit.length + ' does not fit' : '') + ')' : ''), misfit: misfit.map(p => p.text), misfitOn: misfit.length > 0, discCls: 'disc' + (open ? ' open' : ''), flip: () => A.put('ticket', {more: !open}),
trigger: 'Trigger on: ' + (c.opt ? 'Double bid/ask (IBKR default for options)' : 'Last (IBKR default for stocks)'), mod: !!c.mod};
if (!open || c.mod) return out;
// IB Adaptive and its priority
const aWhy = IN.algo || '', aSet = d.algo === 'Adaptive', aBad = aSet && !!aWhy, aOn = aSet && !aWhy;
out.algo = {swCls: 'sw' + (aSet ? ' on' : '') + (aBad ? ' tk-bad' : aWhy ? ' off' : ''), rowCls: 'tk-swrow' + (aWhy && !aBad ? ' tk-dim' : ''), on: aOn, why: aBad ? aWhy + ' Click the switch to remove it.' : aWhy, whyOn: !!aWhy, whyCls: aBad ? 'tk-line tk-err' : 'tk-line', tip: aBad ? 'Remove IB Adaptive' : aWhy || KD.ALGOS[0].note,
flip: () => {if (aSet) return A.do.draft({algo: null, priority: null}); if (aWhy) return; A.do.draft({algo: 'Adaptive', priority: d.priority || 'Normal'});},
prios: KD.ALGOS[0].priorities.map(p => ({label: p, k: 'tk-prio-' + p, cls: 'seg-i' + ((d.priority || 'Normal') === p ? ' on' : ''), pick: () => A.do.draft({priority: p})}))};
// one condition: send only when, or cancel if
const cx = (d.conditions && d.conditions[0]) || null, cc = d.cancelIf || null, cWhy = (cx ? IN.cond : cc ? IN.cancelIf : always ? HX.cond : IN.cond && IN.cancelIf ? IN.cond : '') || '';
out.cond = {has: !!(cx || cc), none: !(cx || cc), text: cx ? condText(cx) : cc ? condText(cc, true) : '', why: cWhy, whyOn: !!cWhy, k: 'tk-cond',
btnCls: 'btn sm' + (cWhy && !(cx || cc) ? ' off' : ''), edit: e => !(cWhy && !(cx || cc)) && A.do.pop('ticket.cond', e), remove: () => A.do.draft({conditions: [], cancelIf: null}), note: cc ? 'Limit and midprice orders only; set when the order is placed.' : 'IBKR holds the order until the condition is met.'};
// good after a time (docs/TIME.md section 5)
const gWhy = always ? HX.gat : '', td = KD.tradeDate(A.moment.day, A.moment.minute), ga = gaOf(d.goodAfter), gaLd = ga ? F.toZone(ga.day, ga.minute).day : null;
out.ga = fieldVm(A, c, 'goodAfter', 'Good after', ga ? F.hmIn(ga.day, ga.minute) : '', v => (String(v).trim() ? parseTimeIn(v, td) : {ok: true, value: null, note: ''}), v => A.do.draft({goodAfter: v}),
{step: dir => A.do.draft({goodAfter: gaStep(ga, dir, td)}), narrow: true, commitNow: true, empty: () => A.do.draft({goodAfter: null})});
Object.assign(out.ga, {tz: (ga && gaLd !== td ? F.wd(gaLd) + ' ' : '') + F.tzName(), why: gWhy, whyOn: !!gWhy, wrap: 'tk-sub' + (gWhy ? ' tk-dim' : ''), ny: ga && !F.isNY() ? F.hmIn(ga.day, ga.minute, {zone: 'ny', tz: true}) + ', ' + F.dayLabel(ga.day) : '', hint: F.isNY() ? 'ET, today. Blank sends it at once.' : F.tzName() + ', trade date ' + F.dayShort(td) + '. Blank sends it at once.'});
out.ga.nyOn = !!out.ga.ny;
// iceberg: the size shown
const iWhy = IN.iceberg || '';
out.ice = fieldVm(A, c, 'iceberg', 'Show only', d.iceberg ? String(d.iceberg) : '', v => {if (!String(v).trim()) return {ok: true, value: null, note: ''}; const r = KU.qty(v, 'shares', {}); return r.ok && r.value >= t.shares ? {ok: false, error: 'Show fewer than the ' + n0(t.shares) + ' shares of the order'} : r;},
v => A.do.draft({iceberg: v}), {step: (dir, big) => A.do.draft({iceberg: Math.max(1, (+d.iceberg || 0) + dir * (big ? 100 : 10))}), upTip: 'Show 10 more (Shift: 100)', dnTip: 'Show 10 fewer (Shift: 100)'});
out.ice.why = iWhy; out.ice.whyOn = !!iWhy; out.ice.wrap = 'tk-sub' + (iWhy ? ' tk-dim' : ''); out.ice.hint = d.iceberg ? 'The book shows ' + n0(d.iceberg) + ' shares at a time.' : 'Blank shows the whole order.';
// the one-time stop adjustment
const stopish = !IN.adjust, adj = d.adjust || {};
out.adjOn = stopish; out.adjOff = !stopish; out.adjNo = IN.adjust || '';
if (stopish) {
const mk = (f, label, cur) => fieldVm(A, c, 'adj' + f, label, cur ? n2(cur).replace(/,/g, '') : '', v => (String(v).trim() ? pxParse(v, {...QB(q), ref: cur || q.last, tick: tk}) : {ok: true, value: null, note: ''}),
v => A.do.draft({adjust: v == null ? null : {...adj, [f]: v}}), {step: (dir, big) => A.do.draft({adjust: {...adj, [f]: KU.step(+cur || q.last, dir, tk, big)}})});
out.adjAt = mk('at', 'When price reaches', adj.at); out.adjTo = mk('to', 'Move the stop to', adj.to);
out.adjLine = adj.at && adj.to ? 'At ' + n2(adj.at) + ', IBKR moves this stop to ' + n2(adj.to) + ' (once).' : 'IBKR moves the stop once, when the price reaches the first figure.';
}
return out;
};

// the overlay: GTD date, the condition editor, the compact hours menu
const DAYS = (() => {const out = [], W = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri']; for (let i = 0, day = 7; i < 10; i++, day += (i % 5 === 0 ? 3 : 1)) out.push({w: W[i % 5], n: day, label: 'Dec ' + day}); return out;})();
V.overlay = (A, c) => {
const pop = c.st.ui.pop, id = pop && pop.id, {d, q} = c, o = {gtd: {on: false}, cond: {on: false}, hmenu: {on: false}};
if (id === 'ticket.gtd') o.gtd = {on: true, ...KA.place(A, {w: 236, h: 132}, {side: 'left', align: 'start', gap: 8}), days: DAYS.map(x => ({w: x.w, n: String(x.n), k: 'tk-gtd-' + x.n, cls: 'btn sm tk-day' + (d.gtd === x.label ? ' on' : ''),
pick: () => {A.do.draft({tif: 'GTD', gtd: x.label}); A.do.pop(null);}})), title: 'Good till the end of'};
if (id === 'ticket.cond') {
const e = c.ui.ce || {}, cur = (d.conditions && d.conditions[0]) || d.cancelIf || {}, kind = e.kind || (d.cancelIf ? 'cancel' : 'send'), by = e.by || (cur.kind === 'time' ? 'time' : 'price'), td = KD.tradeDate(A.moment.day, A.moment.minute);
const sym = e.sym != null ? e.sym : cur.sym || 'SPY', op = e.op || (cur.kind === 'price' && cur.op) || 'above', top = e.top || (cur.kind === 'time' && cur.op) || 'after';
const px = e.px != null ? e.px : cur.px ? n2(cur.px).replace(/,/g, '') : '', tm = e.tm != null ? e.tm : cur.kind === 'time' ? F.hmIn(cur.day || 0, cur.minute) : F.hmIn(td, 945);
const U = String(sym).toUpperCase(), ok = !!KD.SY[U], pq = A.q(U), pr = KU.price(px, pq ? {bid: pq.bid, ask: pq.ask, last: pq.last, tick: 0.01} : {}), tr = parseTimeIn(tm, td), cWhy = (kind === 'cancel' ? c.inert.cancelIf : c.inert.cond) || '';
const set = p => A.put('ticket', u => ({ce: {kind, by, sym, op, top, px, tm, ...u.ce, ...p}}));
const seg = (arr, curV, pre, fn) => arr.map(([k, l]) => ({label: l, k: pre + k, cls: 'seg-i' + (curV === k ? ' on' : ''), pick: () => fn(k)}));
const err = by === 'time' ? (!tr.ok ? dot(tr.error) : cWhy) : !ok ? 'Unknown symbol.' : !pr.ok ? dot(pr.error) : cWhy;
const tNy = tr.ok && !F.isNY() ? tr.r.nyText : '', mkC = () => (by === 'time' ? {kind: 'time', op: top, day: tr.value.day, minute: tr.value.minute} : {kind: 'price', sym: U, op, px: pr.value});
o.cond = {on: true, ...KA.place(A, {w: 316, h: by === 'time' ? 216 : 228}, {side: 'left', align: 'start', gap: 8}), isPrice: by === 'price', isTime: by === 'time', sym, px, tm, tTz: (tr.ok && tr.r.weekday ? tr.r.weekday + ' ' : '') + F.tzName(), tNy, tNyOn: !!tNy, err, errOn: !!err && (by === 'time' ? tm !== '' : px !== ''), last: pq ? 'Last ' + n2(pq.last) : '',
kinds: seg([['send', 'Send Only When'], ['cancel', 'Cancel If']], kind, 'tk-ck-', k => set({kind: k})),
bys: seg([['price', 'Price'], ['time', 'Time']], by, 'tk-cb-', k => set({by: k})),
ops: seg([['above', 'Above'], ['below', 'Below']], op, 'tk-co-', k => set({op: k})),
tops: seg([['after', 'After'], ['before', 'Before']], top, 'tk-ct-', k => set({top: k})),
onSym: ev => set({sym: ev.target.value.toUpperCase()}), onPx: ev => set({px: ev.target.value}), onTm: ev => set({tm: ev.target.value}),
preview: (by === 'time' ? tr.ok : ok && pr.ok) ? condText(mkC(), kind === 'cancel') + '.' : '', okCls: 'btn sm pri' + (err ? ' off' : ''), why: err,
done: () => {if (err) return; const x = mkC(); A.do.draft(kind === 'cancel' ? {cancelIf: x, conditions: []} : {conditions: [x], cancelIf: null}); A.put('ticket', {ce: null}); A.do.pop(null);},
cancel: () => {A.put('ticket', {ce: null}); A.do.pop(null);}};
}
if (id === 'ticket.hours') o.hmenu = {on: true, ...KA.place(A, {w: 300, h: 230}, {side: 'left', align: 'start', gap: 8})};
return o;
};

V.footer = (A, c) => {
const {d, t, noLive, pxMissing} = c, rows = [];
if (c.mod) return {rows, sentence: t.sentence, sentenceOn: !!t.sentence, warns: [], warnsOn: false, title: '', titleOn: false, pend: c.mod.v.pendingText || 'No change yet: edit a field above.', pendOn: true};
const pa = t.positionAfter, bad = (t.fieldProblems || []).some(p => p.field !== 'qty'), DASH = '\u2014', ND = noLive ? '\u2013' : DASH, hidePx = bad || pxMissing; // review S11: no figures built on a price that does not hold
if (c.opt) { // the option ticket's footer (2.5): premium × 100 × contracts, contracts after, a Keel estimate of buying power, the per-contract commission
const cn = v => n0(Math.abs(v)) + (Math.abs(v) === 1 ? ' contract' : ' contracts');
rows.push({label: 'Amount', value: hidePx ? ND : usd(t.notional), sub: hidePx ? '' : n2(t.price) + ' × 100 × ' + n0(t.shares), k: 'tk-ft-amt'});
rows.push({label: 'Position after', value: (pa.qty < 0 ? MINUS : '') + cn(pa.qty), sub: pa.qty ? (hidePx ? '' : 'average ' + n2(pa.avg)) : 'flat', k: 'tk-ft-pos'});
rows.push(t.short ? {label: 'Margin', value: 'In the review', sub: 'IB preview', k: 'tk-ft-mgn', cls: 'muted'} : {label: 'Buying power after', value: hidePx ? ND : n2(t.buyingPowerAfter), sub: 'Keel estimate', k: 'tk-ft-bp'});
rows.push({label: 'Commission', value: 'Est. $' + n2(t.estCommission), sub: '$0.65 a contract', k: 'tk-ft-comm'});
rows.forEach(r => {r.cls = r.cls || 'num'; r.subOn = !!r.sub;});
const warns = (t.warnings || []).filter(x => x.text).map(x => ({text: x.text, cls: 'tk-warn tk-w'}));
return {rows, sentence: t.sentence || '', sentenceOn: !!t.sentence, warns, warnsOn: warns.length > 0, title: 'If it fills', titleOn: true, pend: '', pendOn: false};
}
const qtyNeedsPx = pxMissing && (d.qtyMode || 'shares') !== 'shares';
rows.push({label: 'Amount', value: hidePx ? ND : usd(t.notional), sub: hidePx ? '' : F.n(t.pctNetLiq, 1) + '% of net liquidation', k: 'tk-ft-amt'});
rows.push({label: 'Position after', value: qtyNeedsPx ? ND : (pa.qty > 0 ? '' : pa.qty < 0 ? MINUS : '') + n0(Math.abs(pa.qty)) + ' ' + d.sym, sub: qtyNeedsPx ? '' : pa.qty ? (hidePx ? '' : 'average ' + n2(pa.avg)) : 'flat', k: 'tk-ft-pos'});
rows.push({label: 'Buying power after', value: hidePx ? ND : n2(t.buyingPowerAfter), sub: '', k: 'tk-ft-bp'});
if (t.riskUsd != null) rows.push({label: 'Loss at the stop', value: hidePx ? ND : MINUS + usd(t.riskUsd).replace(MINUS, ''), sub: hidePx ? '' : t.distanceToStopPct != null ? F.n(Math.abs(t.distanceToStopPct), 2) + '% away' : '', k: 'tk-ft-loss', cls: 'num' + (hidePx ? '' : ' down')});
if (t.rewardUsd != null) rows.push({label: 'Gain at the target', value: hidePx ? ND : '+' + usd(t.rewardUsd), sub: hidePx ? '' : t.rMultiple ? F.n(t.rMultiple, 1) + ' R' : '', k: 'tk-ft-gain', cls: 'num' + (hidePx ? '' : ' up')});
const w = c.wi;
rows.push({label: 'Commission', value: hidePx ? ND : 'Est. $' + n2(w ? w.commissionMin : t.estCommission) + ' – $' + n2(w ? w.commissionMax : t.estCommission), sub: '', k: 'tk-ft-comm'});
if (w) rows.push({label: 'Initial margin', value: hidePx ? ND : (w.initMarginChange >= 0 ? '+' : MINUS) + n2(Math.abs(w.initMarginChange)), sub: 'Keel estimate', k: 'tk-ft-mgn'});
if (d.hours !== 'regular' && !c.opt) rows.push({label: 'Margin outside regular hours (IBKR estimate)', value: 'In the review', sub: 'IBKR sends it with the preview', k: 'tk-ft-ext', cls: 'muted'});
rows.forEach(r => {r.cls = r.cls || 'num'; r.subOn = !!r.sub;});
const warns = (t.warnings || []).filter(x => x.text).map(x => ({text: x.text, cls: 'tk-warn ' + (x.level === 'warn' ? 'tk-w' : 'tk-i')}));
return {rows, sentence: KA.halfText(A, t.sentence || c.tk.sentence), sentenceOn: !!(c.tk.sentence), warns, warnsOn: warns.length > 0, title: 'If it fills', titleOn: true, pend: '', pendOn: false};
};

// a draft has no row of its own on the pages: the way back is the order window of the same stock or contract
const kept = d => 'Draft kept: ' + (d.opt ? (KD.optionQuote(d.sym, d.opt) || {}).label || d.sym : d.sym) + '. Open its order window to continue.';
V.actions = (A, c) => {
const g = A.can.trade, ferr = c.fieldErr, why = !g.ok ? g.why : c.opts.ineligible ? 'IB says your account cannot trade this.' : ferr || c.own || (c.tk.canReview.ok ? '' : c.tk.canReview.why);
const ok = !why, mo = c.mod && c.mod.o, review = () => {if (!ok) return; c.commit(); if (!mo) return A.do.review(); const p = {...(mo.pending || {})}; if (c.mtif !== mo.tif) p.tif = c.mtif; A.do.review({kind: 'modify', orderId: mo.id, patch: p});};
if (mo) return {ok, why: dot(why), whyOn: !!why, reviewCls: 'btn pri tk-rv' + (ok ? '' : ' off'), review, label: 'Review Change\u2026', clearOn: false,
close: () => {const had = !!mo.pending || c.mtif !== mo.tif; A.do.pending(mo.id, null); A.put('ticket', {mtif: null, tx: {}}); if (had) A.do.note({where: 'orders', text: 'Change discarded: the order works as before.'});},
clear: () => {}, closeTip: 'Discard the change; the order keeps working as it is', clearTip: '', reviewTip: why || 'Review the change before anything is sent (Return)', closeLabel: 'Discard Change'};
return {ok, why: dot(why), whyOn: !!why, reviewCls: 'btn pri tk-rv' + (ok ? '' : ' off'), review, label: c.mod ? 'Review Change…' : 'Review…',
close: () => {const tch = c.d.touched, text = kept(c.d); A.do.closeTicket(); if (tch) A.do.note({where: 'draft', text});},
clear: () => {
const old = {...c.d}, fresh = {type: 'LMT', qtyMode: 'shares', qty: c.opt ? 1 : 100, usd: null, entry: c.noLive ? null : (c.d.side === 'BUY' ? c.q.ask : c.q.bid), stop: null, target: null, bracket: false, tif: 'DAY', gtd: null,
hours: c.st.prefs.hours === 'extended' && !c.opt ? 'extended' : 'regular', trail: null, algo: null, priority: null, conditions: [], cancelIf: null, adjust: null, goodAfter: null, iceberg: null,
trigger: null, initStop: null, lmtOffset: null, offset: null, offsetMode: 'amt', cap: null, tifBefore: null, keepLmt: null, keepStp: null, keepTrg: null};
A.do.draft(fresh); A.put('ticket', {tx: {}, said: ''});
A.do.note({where: 'draft', text: 'Cleared the ' + (c.opt ? c.oq.label : c.d.sym) + ' ticket.', undo: {label: 'Clear Ticket', run: () => A.do.draft(old)}});
},
closeLabel: '', clearOn: true, closeTip: '', clearTip: 'Reset every field of this ticket', reviewTip: why || 'Review the order before anything is sent (Return)'};
};

// the context every builder shares
// the working order a modify-mode ticket edits (opts.modify), else null
const modOf = (A, opts) => {const o = opts.modify && A.st.book.orders.find(x => x.id === opts.modify); return o && /^(PendingSubmit|PreSubmitted|Submitted)$/.test(o.status) && !o.cancelling && !o.legs && o.type !== 'EXERCISE' ? o : null;};
const ctxOf = (A, opts) => {
const st = A.st, ui = st.ticket || {}, mo = modOf(A, opts);
let d = st.draft, tk;
const mtif = mo ? ui.mtif && ui.mid === mo.id ? ui.mtif : mo.tif : null;
if (mo) { // modify mode: a draft-shaped view of the working order and its pending change; writes go to A.do.pending
const pd = mo.pending || {};
const pg = /^(MIDPRICE|REL)$/.test(mo.type), pv = k => (pd[k] != null ? pd[k] : mo[k]); // every type's fields from the working order and its pending change (the price of MidPrice and Relative is the cap)
d = A.memo('tk.mod', [mo, mtif], () => ({id: 'mod-' + mo.id, sym: mo.sym, side: mo.side, type: mo.type, qtyMode: 'shares', qty: pd.qty || mo.qty, usd: null, risk: null, entry: pg ? null : pd.px != null ? pd.px : mo.px, trigger: /^(STP LMT|MIT|LIT)$/.test(mo.type) ? pv('stop') : null,
stop: null, target: null, bracket: false, tif: mtif, gtd: mo.gtd, hours: mo.hours, trail: pv('trail') || null, algo: mo.algo || null, priority: mo.priority || null, conditions: [], cancelIf: null, touched: true,
initStop: pv('initStop') || null, lmtOffset: pv('lmtOffset'), offset: pv('offset'), offsetMode: mo.offsetMode || 'amt', cap: pg ? pv('px') || null : null}));
tk = A.memo('tk.modt', [d, st.tick, F.timeKey()], () => {const t = KD.ticket(d, st.tick), hc = KD.orderCheck ? KD.orderCheck({...d, working: true}) : KD.hoursCheck({...d, working: true}), blocks = t.problems.filter(p => !/buying power|short/i.test(p) && !hc.problems.some(h => h.text === p));
return {...t, hoursCheck: hc, inert: hc.inert, blocks, canReview: {ok: !blocks.length, why: blocks[0] || ''}, sentence: KA.orderView(A, {...mo, ...(pd || {}), px: pg ? d.cap : d.entry, qty: d.qty, tif: mtif, stop: d.trigger, pending: null}).sentence};});
} else tk = KA.ticketOf(A);
const opt = !!d.opt && !!tk.oq, sq = A.q(d.sym), oq = opt ? tk.oq : null, q = opt ? {...sq, bid: oq.bid, ask: oq.ask, last: oq.last, bidSize: 0, askSize: 0} : sq, I = KD.SY[d.sym]; // an option ticket's fields are in the option's prices
const ps = KA.twPrice(st, d.sym, opt ? d.opt : null), noLive = !ps.showQuote, pxMissing = noLive && !hasTypedPx(d);
const pos = opt ? null : KA.positions(A).find(p => p.sym === d.sym && p.kind !== 'OPT'), held = opt ? tk.held || 0 : pos ? pos.qty : 0;
const c = {st, d, ui, q, sq, oq, ps, noLive, pxMissing, isFrozen: ps.state === 'frozen', isDelayed: ps.state === 'delayed', tick: opt ? oq.tick : tickOf(d.sym), I, opts, t: tk, tk, held, acct: KA.account(A), inert: tk.inert || {}, opt, offered: null, mod: mo ? {o: mo, v: KA.orderView(A, mo)} : null, mtif: mtif || d.tif, E: entryOfD(d)};
c.chk = A.memo('tk.chk', [d, !!mo, mtif], () => KD.orderCheck({sym: d.sym, kind: c.opt ? 'OPT' : 'STK', type: d.type, tif: mo ? mtif : d.tif, hours: d.hours, bracket: !!d.bracket, iceberg: d.iceberg, conditions: d.conditions, cancelIf: d.cancelIf, goodAfter: d.goodAfter, algo: d.algo, adjust: d.adjust, working: !!mo}));
c.inert = c.chk.inert;
c.pickType = x => {if (x.id === c.E.id || c.mod) return; const r = typePatch(c, x); A.put('ticket', {tx: {}, saidErr: false, said: r.said ? 'type:' + r.said : '', saidAt: r.said ? x.api.type + '|' + (r.p.tif || d.tif) + '|' + d.id : ''}); A.do.draft(r.p);};
const MAP = {entry: 'px', trigger: 'stop', qty: 'qty', cap: 'px', trail: 'trail', initStop: 'initStop', lmtOffset: 'lmtOffset', offset: 'offset'}; // a working order's fields → its pending change
c.w = p => {if (!mo) return A.do.draft(p); const x = {...(mo.pending || {})}; for (const k in p) if (MAP[k] && p[k] != null) x[MAP[k]] = p[k]; return A.do.pending(mo.id, x);};
const probs = {};
(tk.fieldProblems || []).forEach(p => {if (!probs[p.field]) probs[p.field] = dot(p.text);}); // the field's own words (KD.ticket fieldProblems)
(tk.blocks || []).forEach(p => {const f = fieldOf(p, d.type); if (f && !probs[f] && !/^(entry|trigger|trail)$/.test(f)) probs[f] = dot(p);});
c.own = '';
c.probs = probs;
c.wi = mo || opt ? null : A.memo('tk.wi', [d, st.tick, ps.state], () => {try {return KD.whatIf({sym: d.sym, side: d.side, type: 'LMT', qty: tk.shares, px: tk.price, hours: 'regular'});} catch (e) {return null;}}); // at the price the form shows, as the review previews it
c.defStop = () => {if (c.pxMissing) return null; const r = KU.price((d.side === 'BUY' ? '-' : '+') + '2%', {ref: tk.price, ...(noLive ? null : QB(q)), tick: c.tick}); return r.ok ? r.value : null;};
c.defTarget = s => {if (c.pxMissing || !s) return null; const r = KU.price((d.side === 'BUY' ? '+' : '-') + (Math.abs(tk.price - s) * 2).toFixed(2), {ref: tk.price, ...(noLive ? null : QB(q)), tick: c.tick}); return r.ok ? r.value : null;};
return c;
};

const build = (A, opts) => {
const st = A.st, d = st.draft || (modOf(A, opts) ? {} : null);
if (!d) {
const s0 = st.nav.sym, I0 = KD.SY[s0], px = I0 && !I0.tradable && I0.proxy && KD.SY[I0.proxy] ? I0.proxy : null, sym = px || s0, ok = !!KD.SY[sym] && KD.SY[sym].tradable, g = A.can.trade;
return {on: false, none: true, emptyText: px ? s0 + ' is an index and cannot be traded. Its ETF ' + px + ' can.' : 'No order is being drafted. Press B or S, or choose Buy or Sell on a symbol.',
newLabel: ok ? 'New Order for ' + sym : 'New Order', newCls: 'btn' + (ok && g.ok ? '' : ' off'),
newWhy: !ok ? 'An index cannot be traded. Trade its ETF or its options.' : g.ok ? '' : g.why, make: () => ok && g.ok && A.do.ticket({sym}), note: KA.note(A, 'draft')};
}
const c = ctxOf(A, opts), dd = c.d;
const out = {on: true, none: false, compact: !!opts.compact, full: !opts.compact, note: KA.note(A, c.mod ? 'orders' : 'draft'), modify: !!c.mod, fresh: !c.mod && !c.opt, opt: c.opt};
out.header = V.header(A, c);
out.fside = V.fside(A, c);
out.fqty = V.fqty(A, c);
out.ftype = V.ftype(A, c);
out.fprice = V.fprice(A, c);
out.fbracket = V.fbracket(A, c);
out.ftif = V.ftif(A, c);
out.hours = V.fhours(A, c);
out.fmore = V.fmore(A, c);
out.footer = V.footer(A, c);
out.ov = V.overlay(A, c);
// a field that does not parse blocks Review with its own words
const typed = c.ui.id === dd.id ? c.ui.tx || {} : {}, fl = [out.fqty.field].concat(out.fprice.fields, out.fbracket.stop || [], out.fbracket.target || []);
const bad = fl.find(f => typed[f.f] != null && f.err && !c.probs[f.f]);
c.fieldErr = bad ? bad.label + ': ' + bad.err : '';
c.commit = () => A.put('ticket', {tx: {}});
out.actions = V.actions(A, c);
const ac = out.actions, sd = dd.side === 'BUY';
out.menu = e => A.do.ctx(e, [
{label: ac.label, off: !ac.ok, why: ac.why, run: ac.review},
{sep: true},
{label: sd ? 'Switch to Sell' : 'Switch to Buy', off: !!c.mod, why: 'A working order keeps its side.', run: () => !c.mod && A.do.draft({side: sd ? 'SELL' : 'BUY'})},
c.opt ? {label: 'Size In', off: true, why: 'An option ticket counts contracts.'} : {label: 'Size In', sub: MODES.map(([id, label]) => ({label: id === 'shares' ? 'Shares' : id === 'usd' ? 'Dollars' : 'Dollars at Risk', chk: (dd.qtyMode || 'shares') === id, run: () => out.fqty.modes.find(m => m.k === 'tk-mode-' + id).pick()}))},
c.opt ? {label: 'Stop and Target', off: true, why: 'Not in the option ticket yet: place the stop as its own order.'} : {label: 'Stop and Target', chk: !!dd.bracket, off: !!out.fbracket.why, why: out.fbracket.why, run: out.fbracket.flip},
{label: 'More from IB', chk: !!c.ui.more, run: out.fmore.flip},
{sep: true},
{label: 'Clear Ticket', run: ac.clear},
]);
out.grab = () => {if (!c.ui.kb || c.ui.kbSel !== st.sel) A.put('ticket', {kb: true, kbSel: st.sel});};
return out;
};

let LAST = null;
const fieldsOf = v => (v && v.fqty ? [v.fqty.field].concat(v.fprice.fields, v.fbracket.stop || [], v.fbracket.target || [], v.fmore.ga || [], v.fmore.ice || [], v.fmore.adjAt || [], v.fmore.adjTo || []) : []);
const hasKb = (A, e) => {const s = A.st.ticket || {}, t = e && e.target; return !!(t && t.closest && t.closest('[data-k=ticket]')) || (!!s.kb && s.kbSel === A.st.sel);};

KA.part('ticket', {
init: () => ({id: null, tx: {}, said: '', saidAt: '', more: false, kb: false, kbSel: null, mtif: null, ce: null}),
vals: (A, opts) => build(A, (LAST = opts || {})),
key: (A, e) => {
if ((!A.st.draft && !(LAST && LAST.modify)) || A.st.ui.sheet || A.st.ui.alert) return false;
const f = e.target && e.target.getAttribute && e.target.getAttribute('data-tkf');
if (f && (e.key === 'ArrowUp' || e.key === 'ArrowDown')) {
const fl = fieldsOf(KA.vals(A, {ticket: LAST || true}).ticket).find(x => x.f === f);
if (fl) {e.preventDefault(); (e.key === 'ArrowUp' ? fl.up : fl.dn)(e); untx(A, f); return true;}
}
const pp = A.st.ui.pop;
if (e.key === 'Enter' && pp && pp.id === 'ticket.cond') {e.preventDefault && e.preventDefault(); const v = KA.vals(A, {ticket: LAST || true}).ticket; if (v.ov) v.ov.cond.done(); return true;}
if (e.key === 'Enter' && hasKb(A, e)) {
const s = A.st.ticket, typed = s.tx && Object.keys(s.tx).length;
e.preventDefault && e.preventDefault();
if (f && typed && Object.prototype.hasOwnProperty.call(s.tx, f)) {const fl = fieldsOf(KA.vals(A, {ticket: LAST || true}).ticket).find(x => x.f === f); if (fl) fl.blur(); return true;}
const v = KA.vals(A, {ticket: LAST || true}).ticket;
if (v.actions && v.actions.ok) v.actions.review();
return true;
}
return false;
},
esc: A => {
if (!A.st.draft) return false;
const tch = A.st.draft.touched, text = kept(A.st.draft);
A.do.closeTicket(); A.put('ticket', {tx: {}, said: ''});
if (tch) A.do.note({where: 'draft', text});
return true;
},
});
})();
