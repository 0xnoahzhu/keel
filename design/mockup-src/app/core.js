/* KEEL-APP-CORE:BEGIN v1 */
const KA = (() => {
'use strict';
const NONE = Object.freeze({}), EMPTY = Object.freeze([]), PARTS = Object.create(null), ORDER = [], RT = new WeakMap(), INITS = new WeakMap(), LED = new WeakMap(), N = KD.NOW, F = KD.fmt;
let ACTIVE = null, MODE = 'paper'; // MODE: the account that is shown (a key of ACCTS)
const DOC = typeof document !== 'undefined' && document;
const PAGES = ['portfolio', 'trade', 'charts', 'history', 'notifications'], CORE = 'tick nav sel ui book draft parked review conn prefs lists alerts notifs replay whatIf lock undo own'.split(' '), LIVE = {PendingSubmit: 1, PreSubmitted: 1, Submitted: 1, PendingCancel: 1}, wk = o => !!LIVE[o.status] && !o.cancelling;
const BP = 'Not enough buying power for this size.', OTHER = 'Placed in another app. Keel can only cancel it with Cancel all.', MAYFILL = 'Cancel requested. May still fill until IBKR confirms.', MARGIN = 'Initial margin would exceed equity with loan: IBKR would reject this order.';
const {abs, round, floor, min, max} = Math, r2 = v => round(v * 100) / 100, r4 = v => round(v * 1e4) / 1e4;
const own = (o, k) => Object.prototype.hasOwnProperty.call(o, k), isObj = v => !!v && typeof v === 'object' && !Array.isArray(v), okKey = k => typeof k === 'string' && !!k && k !== '__proto__';
const num = v => ((typeof v === 'number' || (typeof v === 'string' && v.trim() !== '')) && isFinite(+v) && +v > 0 ? +v : null);
const sane = v => (typeof v === 'number' ? isFinite(v) : v !== undefined && !/^(symbol|function)$/.test(typeof v) && (!v || typeof v !== 'object' || Object.values(v).every(sane)));
const fin = (v, d) => (typeof v === 'number' && isFinite(v) ? v : d), txt = v => (typeof v === 'string' ? v : '');
const isSym = s => typeof s === 'string' && own(KD.SY, s), fx = (v, dp) => F.n(v, dp == null ? 2 : dp), f0 = v => F.n(v, 0);
const mmss = s => floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
const syncTime = p => KD.setTime((p && p.timeZone) || 'ny', (p && p.timeFormat) || '12');
const clock = tk => {const s = N.minute * 60 + round(tk * 1.5); return F.hmIn(N.day, floor(s / 60), {sec: s % 60});}; // '1:52:18 PM' / '13:52:18'
const qtick = st => (st.conn.up ? st.tick : st.conn.lostTick);
const cal = rp => (rp.minute < 0 ? [rp.day - 1, rp.minute + 1440] : [rp.day, rp.minute]);
// known(rp): IB gives the fills and the finished orders of the current New York day only, so positions, orders, fills and the account are known from midnight ET on;
// a replayed earlier day has the prices, the news and what Keel itself noted (the owner, 2026-12-22)
const known = rp => !rp.on || cal(rp)[0] === 0;
const asOf = rp => {const c = cal(rp); return x => !rp.on || x.day < c[0] || (x.day === c[0] && x.minute <= c[1]);};
const insert = (a, i, x) => [...a.slice(0, i), x, ...a.slice(i)];
const light = R => !!(R.cmp.props && R.cmp.props.light);
const TH = k => KD.TRADING_HOURS.find(h => h.key === k), openNow = o => (TH(o.hours) || KD.TRADING_HOURS[0]).covers.includes(N.session), nm = o => o.label || o.sym;

// -- the accounts. Which one it is follows from the login of IB Gateway: a number that begins with D is a paper account, anything else is live. Keel never offers to change it (r13/ACCOUNT.md).
const ACCTS = {paper: {id: KD.ACCOUNT.id, mode: 'PAPER'},
live: {id: 'U•••7306', mode: 'LIVE', cash: 61240.18, pos: [['QQQ', 40, 498.4], ['MSFT', 25, 431.77], ['AAPL', 60, 214.31]]},
live2: {id: 'U•••2210', mode: 'LIVE', cash: 18450.75, pos: [['SPY', 30, 571.2], ['NVDA', 40, 180.45]]},
live3: {id: 'U•••5094', mode: 'LIVE', cash: 7912.4, pos: [['GOOGL', 50, 176.9]]}};
const LOGINS = {paper: ['paper'], live: ['live'], family: ['live', 'live2', 'live3']}; // family: one login that holds several accounts
const isLive = id => ACCTS[id].mode === 'LIVE', acctName = id => (ACCTS[id].id ? ACCTS[id].mode + ' ' + ACCTS[id].id : ACCTS[id].mode);
const sampleBook = () => ({orders: KD.ORDERS.map(o => ({...o, pending: null, cancelling: false, sentTick: null, source: 'keel'})), fills: (KD.FILLS['0'] || []).slice(), cancelled: (KD.CANCELLED['0'] || []).slice(), seq: 0});

// -- state and runtime
// init(overrides): the initial state
const init = over => {
const st = {
signed: 'paper', acct: 'paper', accts: {}, // what IB Gateway is signed in to (a key of LOGINS), the account that is shown, and what the others left behind (book, imported statements, orders being written)
tick: 0, nav: {page: 'portfolio', sym: 'NVDA', view: 'chart', back: [], fwd: []}, sel: null,
ui: {menu: null, ctx: null, pop: null, sheet: null, alert: null, aux: null, tip: null, note: {}},
book: sampleBook(),
draft: null, parked: {}, review: null, twFlap: false,
conn: {up: true, lostAt: null, lostTick: null, restoredAt: null, tries: 0, viewOnly: false, back: null, nid: null},
prefs: {...KG.settingsDefaults(), timeZone: 'ny', timeFormat: '12', glass: 'default', reduced: false, contrast: false, borders: false, inactive: false, udSwap: false, hollow: true, motionOff: false, sidebar: true, inspector: true, toolbar: true, vap: false, ma: true, onTop: false, hold: false, details: true, twPrice: 'live', holdOpt: false},
lists: {items: KD.LISTS.slice(), sel: 'mine', hidden: []}, alerts: KD.ALERTS.slice(), notifs: {items: KD.NOTIFS.slice(), tab: 'all', filter: 'all', sel: null},
replay: {on: false, day: 0, minute: N.minute}, whatIf: {on: false, move: -5, iv: 0, days: 0}, lock: {on: false, held: null}, undo: {last: null, redo: null}, own: {},
};
ORDER.forEach(n => {const f = PARTS[n].init, s = f ? f() : undefined, k = n === 'lock' || !own(st, n) ? n : n + 'Ui'; if (s !== undefined) st[k] = isObj(s) && isObj(st[k]) ? {...s, ...st[k]} : s;}); // a part named like a core slice gets <name>Ui
if (isObj(over)) for (const k in over) {const v = over[k]; if (v !== undefined) st[k] = isObj(v) && isObj(st[k]) ? {...st[k], ...v} : v;}
syncTime(st.prefs);
INITS.set(st, isObj(over) ? over : null);
return st;
};
const S = R => R.w || R.st; // cmp.state may lag
const rootOf = (R, e) => {const r = R.root, t = e && e.target; return r && r.isConnected ? r : (R.root = (t && t.closest && t.closest('[data-root]')) || (DOC && DOC.querySelector('[data-root]')) || null);};
const rt = cmp => {
let R = RT.get(cmp);
if (!R) {
R = {cmp, hooks: {}, undo: KU.undo(), timers: new Map(), clock: 0, tok: 0, memo: new Map(), qc: new Map(), st: cmp.state, live: false, poked: -1e9, base: INITS.get(cmp.state) || null};
const A = (R.A = {
_r: R, T: KG.TEXT, do: {},
get st() {return S(R);}, get tick() {return S(R).tick;}, get own() {return S(R).own;}, get can() {return gates(R);},
get light() {const t = S(R).prefs.theme; return t === 'light' || (t !== 'dark' && light(R));},
get moment() {const rp = S(R).replay; return memo(R, 'moment', [rp.on && rp], () => (rp.on ? {day: rp.day, minute: rp.minute, live: false} : {day: N.day, minute: N.minute, live: true}));},
put: (slice, patch) => put(R, slice, patch), putOwn: patch => put(R, 'own', patch), cmd: (id, arg) => K.command(A, id, arg), q: sym => quote(R, sym),
pt: e => {const rt = rootOf(R, e); return KU.pt(e, rt, (rt && rt.offsetWidth) || 1440);}, drag: (e, h) => {const rt = rootOf(R, e); return KU.drag(e, {root: rt, w: (rt && rt.offsetWidth) || 1440, ...h});},
after: (key, ms, fn) => after(R, 'p:' + key, ms, fn), memo: (key, deps, fn) => memo(R, 'p:' + key, deps, fn),
});
for (const k in ACT) A.do[k] = (a, b, c) => tx(R, w => {const p = R.call; R.call = [k, a, b, c]; try {return ACT[k](R, w, a, b, c);} finally {R.call = p;}}, k === 'tip');
const hover = n => e => {const c = PARTS.chrome; if (c && c[n]) c[n](A, e);};
R.poke = e => {const t = (e && e.timeStamp) || 0; if (e && e.currentTarget) R.root = e.currentTarget; ACTIVE = R; if (R.ticker && abs(t - R.poked) > 400) {R.poked = t; R.ticker.poke();}};
R.over = hover('over'); R.out = hover('out'); R.down = hover('down');
R.noCtx = e => {if (e && e.preventDefault) e.preventDefault();};
RT.set(cmp, R);
}
return R;
};
// app(cmp): the component's app object A
const app = cmp => rt(cmp).A;
// a transaction: one setState; the engine runs after fn; nested calls join
const tx = (R, fn, quiet) => {
if (R.w) return fn(R.w);
const st = S(R), w = (R.w = {...st});
let out, patch = null;
try {out = fn(w); if (!quiet) {engine(w); syncEx(R, w); arm(w);}} finally {R.w = null;}
for (const k in w) if (w[k] !== st[k]) (patch || (patch = {}))[k] = w[k];
if (patch) {R.st = w; R.cmp.setState(patch);}
return out;
};
const PUT = {own: /./, lock: /^(?!(on|held)$)/, notifs: /^(tab|filter|sel)$/}; // what A.put may write in core's slices
const put = (R, slice, patch) => {
const f = own(PUT, slice) ? PUT[slice] : null;
if (okKey(slice) && (f || !CORE.includes(slice))) tx(R, w => {
const c = w[slice], p = typeof patch === 'function' ? patch(c) : patch;
if (p === undefined || p === c || (f && !isObj(p))) return;
if (!isObj(p) || !isObj(c)) return void (w[slice] = p);
const n = {...c};
for (const k in p) if (p[k] !== undefined && (!f || f.test(k))) n[k] = p[k];
w[slice] = n;
}, true);
};
// timeouts on a virtual clock
const after = (R, key, ms, fn) => {
const old = R.timers.get(key), t = {due: R.clock + (num(ms) || 0), fn, h: null, n: ++R.tok};
if (old && old.h != null) clearTimeout(old.h);
if (typeof fn !== 'function') return void R.timers.delete(key);
R.timers.set(key, t);
if (R.live) t.h = setTimeout(() => {if (R.timers.get(key) === t) {R.timers.delete(key); R.clock = t.due; fn();}}, num(ms) || 0);
};
// refocus(R): after unlocking, the keyboard focus goes back to the element that had it when the app locked (the list whose selection was active),
// so the arrow keys work at once. Waits until the locked window has been drawn away (root class is-locked gone), at most about half a second.
const refocus = (R, n = 0) => {const f = R.lockFocus; if (!f || !R.live || !DOC) return; after(R, 'core.refocus', n ? 16 : 0, () => {
if (DOC.querySelector('.keel.is-locked') && n < 30) return refocus(R, n + 1);
R.lockFocus = null; const a = DOC.activeElement; if (a && a !== DOC.body && !a.closest('.lk')) return; // something took the focus meanwhile: leave it
const e = f.el && f.el.isConnected ? f.el : f.k ? DOC.querySelector('[data-k="' + String(f.k).replace(/["\\]/g, '\\$&') + '"]') : null;
if (e && e.focus) e.focus({preventScroll: true});});};
// advance(A, ms): let ms pass (tests)
const advance = (A, ms) => {
const R = A._r, end = R.clock + (num(ms) || 0);
for (;;) {
let key = null, t = null;
R.timers.forEach((x, k) => {if (x.due <= end && (!t || x.due < t.due || (x.due === t.due && x.n < t.n))) {t = x; key = k;}});
if (!t) break;
R.timers.delete(key); if (t.h != null) clearTimeout(t.h);
R.clock = t.due; t.fn();
}
R.clock = end;
};
const memo = (R, key, deps, fn) => {
const m = R.memo, e = m.get(key);
if (e && e.d.length === deps.length && e.d.every((x, i) => x === deps[i])) return e.v;
if (!e && m.size >= 600) m.delete(m.keys().next().value);
const v = fn();
m.set(key, {d: deps, v});
return v;
};
const B = (w, p) => {w.book = {...w.book, ...p};}, NF = (w, p) => {w.notifs = {...w.notifs, ...p};};
const nextId = (w, p) => {B(w, {seq: w.book.seq + 1}); return p + w.book.seq;};
const U = (w, p) => {w.ui = {...w.ui, ...p};};
const shut = (w, more) => U(w, {menu: null, ctx: null, pop: null, tip: null, ...more});
// what is told comes out of the bell (part notice, the owner on 2026-12-24); the area keeps its note for Undo, no page draws it any more
const speak = (w, s) => {if (!s || !w.notice) return; const x = {...s, id: nextId(w, 'n')}, c = w.notice, same = y => !!(x.key && y && y.key === x.key); w.notice = c.on && c.n && c.n.id !== 'tip' && !same(c.n) ? {...c, q: (c.q || []).filter(y => !same(y)).concat(x).slice(-3)} : {on: true, n: x, q: c.on && same(c.n) ? c.q || [] : []};};
const setNote = (w, where, n) => {const m = {...w.ui.note}; if (n) m[where] = n; else delete m[where]; U(w, {note: m}); if (n) speak(w, KA.told ? KA.told(w, where, n) : null); else if (w.notice && w.notice.on && w.notice.n && w.notice.n.where === where && !(w.notice.q || []).length) w.notice = {...w.notice, on: false};};
const tell = (w, where, text, kind) => setNote(w, where, {text, kind: kind || null, undo: null}), say = (w, t, k) => tell(w, 'orders', t, k);
const setO = (w, id, p) => {B(w, {orders: w.book.orders.map(o => (o.id === id ? {...o, ...p} : o))});};
const ROW = () => ({day: 0, minute: N.minute, source: 'ib', fresh: true});
const GO = {filled: 'Show in Filled', orders: 'Show in Orders', chart: 'Show Chart'};
const notify = (w, n) => {const id = nextId(w, 'm'); NF(w, {items: [{id, acct: w.acct, day: 0, minute: N.minute, fresh: true, sym: null, body: '', lead: '', todo: '', go: 'none', goLabel: GO[n.go] || '', facts: [], needsAction: false, unread: true, ...n}].concat(w.notifs.items)}); if (!['fill', 'reject', 'order', 'conn'].includes(n.kind)) speak(w, {tone: n.needsAction ? 'warn' : 'info', icon: 'k-bell', title: String(n.title || '').replace(/\.$/, ''), text: '', where: 'notifs', ...n.say}); return id;};
const ask = (title, text, buttons, suppress) => ({title, text, buttons: buttons.map(b => ({label: b[0], role: b[1] || null, act: b[2] || null, run: b[3] || null})), suppress: suppress || null}); // buttons [label, role, act, run]
const gate = st => {
const c = st.conn, rp = st.replay;
const rpAt = () => {const q = cal(rp), z = F.toZone(q[0], q[1]); return (z.day === 0 && F.toZone(0, N.minute).day === 0 ? 'today at ' : F.wd(z.day) + ' ') + F.hmIn(q[0], q[1], {tz: true});};
const why = st.lock.on ? 'Keel is locked.' : rp.on ? 'Replaying ' + (rp.day ? KD.dayInfo(rp.day).label : rpAt()) + '. Back to Today to trade.'
: !c.up ? 'Not connected. Orders cannot be sent until the connection is back.' : c.viewOnly ? 'View only: Read-Only API is on. Orders cannot be sent, changed or cancelled.'
: st.prefs.viewOnly ? 'Keel is set to view only. To send, change or cancel orders, turn off View only in Keel in Settings › Connection.' : '';
return {ok: !why, why};
};
const gates = R => {const st = S(R); return memo(R, 'can', [st.lock.on, st.replay, st.conn.up, st.conn.viewOnly, st.prefs.viewOnly, F.timeKey()], () => ({trade: gate(st)}));};
const deny = (w, why) => {if (!w.lock.on) shut(w, {alert: ask('Orders cannot be sent right now', why, [['OK', 'default']])}); return false;};

// -- quotes
const pastQ = (sym, day, minute) => {
const c = cal({day, minute}), last = KD.px(sym, c[0], c[1]), ds = KD.dayStats(sym, day), pc = ds ? ds.prevClose : last, chg = r2(last - pc);
return last == null ? null : {sym, last, bid: last, ask: last, bidSize: 0, askSize: 0, open: ds ? ds.open : last, high: ds ? ds.high : last, low: ds ? ds.low : last, prevClose: pc, chg, chgPct: pc ? r2((chg / pc) * 100) : 0, volume: ds ? ds.volume : 0, vwap: ds ? ds.vwap : last, lastSize: 0, halted: false, dir: 0, dataType: 'history', replay: true};
};
const qdep = st => (st.replay.on ? st.replay : st.conn.up ? st.tick : 'f' + st.conn.lostTick);
// A.q(sym): frozen while disconnected, KD.px while replaying
const quote = (R, sym) => {
if (!isSym(sym)) return null;
const st = S(R), rp = st.replay, up = st.conn.up, t = qtick(st), key = rp.on ? 'r' + rp.day + ':' + rp.minute : (up ? 't' : 'f') + t;
let e = R.qc.get(sym);
if (!e || e.k !== key) {
let q = rp.on ? pastQ(sym, rp.day, rp.minute) : KD.quote(sym, t);
if (!q) return null;
if (!rp.on && !up) q = {...q, frozen: true};
R.qc.set(sym, (e = {k: key, q}));
}
return e.q;
};
// One price-state classifier for the order window, its chart, its book, its ticket and Exercise Option
const twPrice = (st, sym, opt) => {
const rp = st.replay, up = st.conn.up, tk = qtick(st), mode = (st.prefs && st.prefs.twPrice) || 'live';
const sq = isSym(sym) ? (rp && rp.on ? pastQ(sym, rp.day, rp.minute) : KD.quote(sym, tk)) : null;
const oc = opt && okOpt(opt), oq = oc && optQ(sym, oc, tk);
const prior = () => {const pd = tday(-1, -1), ds = isSym(sym) ? KD.dayStats(sym, pd) : null, di = KD.dayInfo(pd); return {price: ds ? ds.close : sq ? sq.prevClose : null, day: pd, minute: (di && di.closeMinute) || 960};};
if (!up && !(rp && rp.on)) {
const p0 = mode === 'none' || (mode === 'flap' && st.twFlap) ? {price: null, day: null, minute: null}
: mode === 'olderTime' ? prior() : mode === 'olderNoTime' ? {price: prior().price, day: null, minute: null}
: {price: sq ? sq.last : null, day: 0, minute: N.minute + floor((st.conn.lostTick || 0) * 1.5 / 60)};
return {state: 'frozen', showQuote: false, live: false, delayed: false, frozen: true, ...p0, q: null, oq: null};
}
if (mode === 'none' || (mode === 'flap' && st.twFlap)) return {state: 'none', showQuote: false, live: false, delayed: false, frozen: false, price: null, day: null, minute: null, q: null, oq: null};
if (mode === 'olderTime') {const p0 = prior(); return {state: 'olderTime', showQuote: false, live: false, delayed: false, frozen: false, ...p0, q: null, oq: null};}
if (mode === 'olderNoTime') {const p0 = prior(); return {state: 'olderNoTime', showQuote: false, live: false, delayed: false, frozen: false, price: p0.price, day: null, minute: null, q: null, oq: null};}
if (!sq || (oc && !oq)) return {state: 'none', showQuote: false, live: false, delayed: false, frozen: false, price: sq ? sq.last : null, day: null, minute: null, q: null, oq: null};
if (mode === 'delayed' || sq.dataType === 'delayed') return {state: 'delayed', showQuote: true, live: false, delayed: true, frozen: false, price: sq.last, day: 0, minute: N.minute, q: {...sq, dataType: 'delayed'}, oq};
return {state: 'live', showQuote: true, live: true, delayed: false, frozen: false, price: sq.last, day: 0, minute: N.minute, q: sq, oq};
};

// -- orders: words, drafts, ledger
const words = (title, detail, stateNote, sentence) => ({title, detail, distancePct: 0, distanceText: '', state: 'Working', stateNote, hours: 'regular', hoursMark: '', hoursText: 'Regular hours', sentence});
// the window's words for a stop limit and a trailing stop (r13/ORDER-WINDOW-TYPES.md 4.1); KD.describeOrder keeps its own for the other boards
const trW = t => (t.pct != null && !(t.amt > 0) ? +t.pct + ' %' : fx(t.amt));
const winWords = (o, d, tk, noLive) => {
let a = null, b = null, sent = d.sentence;
if (o.type === 'STP LMT' && o.stop != null && o.px != null) {a = 'stop limit ' + fx(o.px); b = 'stop ' + fx(o.stop) + ', then limit ' + fx(o.px);}
if (o.type === 'TRAIL' && o.trail) {const q = noLive ? null : KD.quote(o.sym, tk), amt = o.trail.amt > 0 ? +o.trail.amt : q ? (q.last * (+o.trail.pct || 0)) / 100 : 0, now = o.initStop > 0 ? +o.initStop : q && amt ? r2(q.last + (o.side === 'BUY' ? amt : -amt)) : null; a = 'trailing stop ' + trW(o.trail); b = a + ' behind' + (now ? ' (now ' + fx(now) + ')' : '');}
if (noLive && !(o.initStop > 0) && /^TRAIL/.test(o.type)) sent = sent.replace(/ \((?:trigger )?now [^)]+\)/, '');
const sn = o.type === 'STP LMT' && o.stop != null && o.px != null && d.stateNote ? d.stateNote.replace('until ' + fx(o.px) + ' trades', 'until ' + fx(o.stop) + ' trades') : d.stateNote; // a stop limit waits for its stop, not its limit
return a && sent.includes(', ' + a + ',') ? {...d, stateNote: sn, sentence: sent.replace(', ' + a + ',', ', ' + b + ',')} : sn !== d.stateNote || sent !== d.sentence ? {...d, stateNote: sn, sentence: sent} : d;
};
const desc = (o, tk, noLive) => {
const d = o.words ? o.words : winWords(o, KD.describeOrder(o, tk), tk, noLive);
const lb = o.label + (o.qty > 1 && / (Call|Put)$/.test(o.label || '') ? 's' : ''); // 'Buy 2 NVDA Dec 11 185 Calls' (r13/ORDER-WINDOW-TYPES.md 4.1)
return o.kind === 'opt' ? {...d, detail: d.detail.replace(' ' + o.sym, ' ' + o.label), sentence: d.sentence.replace(' ' + o.sym + ',', ' ' + lb + ','), distancePct: 0, distanceText: ''} : d;
};
const D_NUM = ['qty', 'usd', 'risk', 'entry', 'stop', 'target', 'trigger', 'iceberg', 'initStop', 'cap', 'keepLmt', 'keepStp', 'keepTrg'], D_NUM0 = ['lmtOffset', 'offset'], D_SET = {side: ['BUY', 'SELL'], qtyMode: ['shares', 'usd', 'risk'], offsetMode: ['amt', 'pct']};
// the order types the window takes: the seven of KD.ORDER_TYPES and the API types of the 18-entry menu (r13/ORDER-WINDOW-TYPES.md)
const TYPE_OK = v => KD.ORDER_TYPES.some(t => t.id === v) || (KD.ORDER_MENU || []).some(e => e.api.type === v);
const dpatch = p => {
const o = {};
for (const k in p) {
let v = p[k];
if (!sane(v) || /^(id|sym|page|touched|suggestQty)$/.test(k) || (k === 'hours' && typeof v !== 'string')) continue;
if (D_NUM.includes(k)) {const z = v === null || v === 0 || v === ''; v = z ? null : num(v); if (!z && !v) continue; if (k === 'qty') v = floor(v || 0);} // null, 0, '' clear
else if (D_NUM0.includes(k)) {if (v === null || v === '') v = null; else {if (!/^(number|string)$/.test(typeof v)) continue; v = +v; if (!isFinite(v) || v < 0) continue;}} // an offset can be 0
else if (k === 'tifBefore') {if (v !== null && !KD.TIFS.some(t => t.id === v)) continue;}
else if (k === 'opt') {if (v !== null) {v = okOpt(v); if (!v) continue;}} // the contract of an option ticket {expiryId, strike, right}
else if (own(D_SET, k) ? !D_SET[k].includes(v) : k === 'conditions' ? !Array.isArray(v) : (k === 'type' ? !TYPE_OK(v) : k === 'tif' && !KD.TIFS.some(t => t.id === v))) continue;
o[k] = v;
}
return o;
};
// the option ticket (r13/ORDER-WINDOW-TYPES.md 2.5): a draft with opt = {expiryId, strike, right}; its quote is the chain's (KD.optionQuote)
const okOpt = v => (isObj(v) && KD.EXPIRIES.some(e => e.id === v.expiryId) && num(v.strike) && /^[CP]$/.test(v.right) ? {expiryId: v.expiryId, strike: +v.strike, right: v.right} : null);
const optKey = (sym, c) => sym + ' ' + c.expiryId + ' ' + c.strike + ' ' + c.right, pkey = d => (d.opt ? optKey(d.sym, d.opt) : d.sym); // where a draft is parked
const optQ = (sym, c, tk) => (c && KD.optionQuote ? KD.optionQuote(sym, c, tk) : null);
const SIM_OPT_ID = 'NVDA-C185';
let SIM_OPT = null;
const simOpt = () => {
if (SIM_OPT) return SIM_OPT;
const exp = KD.EXPIRIES.find(e => e.dte >= 5 && e.dte <= 10) || KD.EXPIRIES[1], last0 = KD.quote('NVDA', 0).last;
const rows = KD.chain('NVDA', exp.id, 0).rows, row = rows.find(r => r.strike > last0) || rows[rows.length - 1];
const oq0 = optQ('NVDA', {expiryId: exp.id, strike: row.strike, right: 'C'}, 0);
return (SIM_OPT = {id: SIM_OPT_ID, sym: 'NVDA', expiryId: exp.id, expiry: exp.long, dte: exp.dte, strike: row.strike, right: 'C',
label: 'NVDA ' + exp.label + ' ' + row.strike + ' C', longLabel: 'NVDA ' + exp.long + ' ' + row.strike + ' Call', avg: oq0 ? oq0.mid : 4.65});
};
const heldQtyOf = (st, pid) => {const h = ledger(st.book.fills).pos[pid]; return (h ? h.qty : 0) + (st.prefs && st.prefs.holdOpt && pid === SIM_OPT_ID ? 2 : 0);};
const optRec = (sym, c) => {const e = KD.EXPIRIES.find(x => x.id === c.expiryId), short = sym + ' ' + e.label + ' ' + c.strike + ' ' + c.right, q = optQ(sym, c, 0), s0 = simOpt(), isSim = sym === s0.sym && c.expiryId === s0.expiryId && +c.strike === s0.strike && c.right === s0.right; // as legOf names a leg, so fills land on the same position
return {label: q ? q.label : short, posId: isSim ? s0.id : (KD.POSITIONS.find(p => p.label === short) || {id: short.replace(/ /g, '-')}).id, opt: {right: c.right, strike: c.strike, expiryId: c.expiryId, label: short, expiry: e.long, dte: e.dte, longLabel: q ? q.longLabel : short}};};
const dist = (s, e, r) => {const v = parseFloat(s); return !(v > 0) ? 0 : /%/.test(s) ? (e * v) / 100 : /r/i.test(s) ? r * v : v;}; // '2%', '2R' or dollars
const brk = (p, e, buy) => {const s = buy ? 1 : -1, sd = e ? dist(p.bracketStop, e, 0) : 0, br = sd > 0 && sd < e, tp = br ? r2(e + s * dist(p.bracketTarget, e, sd)) : 0; return {stop: br ? r2(e - s * sd) : null, target: tp > 0 && tp !== e ? tp : null, bracket: br};};
const nb = (w, o, d) => { // a bracket turned on bare takes the settings' stop and target
if (!d.bracket || o.bracket || d.stop != null || d.target != null) return d;
d = {...d, ...brk(w.prefs, d.entry, d.side !== 'SELL')};
if (!d.bracket) tell(w, 'draft', 'The stop distance in Settings is not usable: no stop or target was attached.', 'warn');
return d;
};
const fresh = (st, sym, side, id, opt) => {
const oc = opt && okOpt(opt), oq = oc && optQ(sym, oc, qtick(st)), ps = twPrice(st, sym, oc);
if (oc && oq) {const f = fresh(st, sym, side, id), buy = side !== 'SELL'; return {...f, opt: oc, qtyMode: 'shares', qty: 1, usd: null, entry: ps.showQuote ? (buy ? oq.ask : oq.bid) : null, stop: null, target: null, bracket: false, hours: 'regular', tif: f.tif};} // an option ticket: contracts, regular hours, no stop and target (2.5)
const q = ps.showQuote ? ps.q : null, p = st.prefs, buy = side !== 'SELL', e = q ? (buy ? q.ask : q.bid) : null;
return {id, sym, side: buy ? 'BUY' : 'SELL', type: 'LMT', qtyMode: D_SET.qtyMode.includes(p.qtyMode) ? p.qtyMode : 'shares', qty: 100, usd: null, risk: num(p.riskAmount) || 500, entry: e, ...brk(p, p.bracket && e, buy), tif: p.tif === 'GTC' ? 'GTC' : 'DAY', gtd: null,
hours: p.hours === 'extended' ? 'extended' : 'regular', trail: null, algo: null, priority: null, conditions: [], cancelIf: null, adjust: null, trigger: null, goodAfter: null, iceberg: null, note: '', closes: null, from: null, touched: false,
initStop: null, lmtOffset: null, offset: null, offsetMode: 'amt', cap: null, tifBefore: null, keepLmt: null, keepStp: null, keepTrg: null, opt: null};
};
const park = w => {const d = w.draft; if (d && d.touched) w.parked = {...w.parked, [pkey(d)]: d}; w.draft = null;};
const unpark = (w, sym) => {const p = {...w.parked}; delete p[sym]; w.parked = p;};
const follow = w => {const d = w.draft, f = d && !d.touched && !w.review && fresh(w, d.sym, d.side, d.id, d.opt); if (f && (f.entry !== d.entry || f.stop !== d.stop)) w.draft = {...f, qty: d.qty, from: d.from};}; // an untouched draft follows the quote, not under review
const orderOf = (d, t) => {
const ty = d.type, tg = num(d.target);
const L = t.levels || {}, nu = !KD.ORDER_TYPES.some(x => x.id === ty), tr = /^TRAIL/.test(ty);
if (d.opt) {const R0 = optRec(d.sym, d.opt), o = orderOf({...d, opt: null, bracket: false}, t); return {...o, kind: 'opt', mult: 100, ...R0, initStop: tr ? num(d.initStop) || L.start || null : null, bracket: null};}
return {...O0, sym: d.sym, side: d.side, type: ty, qty: t.shares, px: nu ? (/^(LIT)$/.test(ty) ? L.limit : /^(MIDPRICE|REL)$/.test(ty) ? L.cap : null) : /^(MKT|MOC|TRAIL)$/.test(ty) ? null : t.price, stop: ty === 'STP LMT' ? num(d.trigger) || t.price : /^(MIT|LIT)$/.test(ty) ? L.trigger : null,
initStop: tr ? num(d.initStop) || L.start || null : null, lmtOffset: ty === 'TRAIL LIMIT' ? d.lmtOffset : null, offset: /^(REL|SNAP)/.test(ty) ? d.offset : null, offsetMode: ty === 'REL' ? d.offsetMode || 'amt' : null, cap: /^(MIDPRICE|REL)$/.test(ty) ? num(d.cap) || null : null, tif: d.tif, gtd: d.gtd, hours: d.hours, trail: d.trail, algo: d.algo, priority: d.priority, conditions: d.conditions, goodAfter: d.goodAfter, close: !!d.closes, bracket: d.bracket && (t.stop || tg) ? {stop: t.stop || null, target: tg} : null};
};
const mpatch = (p, b) => {
const o = {};
if (num(p.px) && /^(LMT|STP|STP LMT|LIT|LOC|MIDPRICE|REL)$/.test(b.type)) o.px = r2(num(p.px)); // market, market-to-limit, on-close, trailing and snap orders have no limit to change
if (num(p.stop) && /^(STP|MIT|LIT)/.test(b.type)) o[b.type === 'STP' ? 'px' : 'stop'] = r2(num(p.stop)); // the stop of a stop limit, the trigger of the touched types
if (o.px && /^(MIDPRICE|REL)$/.test(b.type)) o.cap = o.px; // their price is the cap
if (/^TRAIL/.test(b.type) && isObj(p.trail) && (num(p.trail.amt) > 0 || (num(p.trail.pct) > 0 && num(p.trail.pct) < 100))) o.trail = num(p.trail.amt) > 0 ? {amt: r2(num(p.trail.amt))} : {pct: num(p.trail.pct)};
if (num(p.initStop) && /^TRAIL/.test(b.type)) o.initStop = r2(num(p.initStop));
['lmtOffset', 'offset'].forEach(k => {if ((typeof p[k] === 'number' || (typeof p[k] === 'string' && p[k] !== '')) && isFinite(+p[k]) && +p[k] >= 0 && (k === 'lmtOffset' ? b.type === 'TRAIL LIMIT' : /^(REL|SNAP)/.test(b.type))) o[k] = r2(+p[k]);});
if (num(p.qty) >= 1) o.qty = floor(num(p.qty));
if (KD.TIFS.some(t => t.id === p.tif)) o.tif = p.tif;
['hours', 'gtd'].forEach(k => {if (typeof p[k] === 'string') o[k] = p[k];});
return o;
};
const O0 = {filled: 0, stop: null, tif: 'DAY', gtd: null, hours: 'regular', posId: null, kind: null, bracket: null};
const CX = tk => ({cancelling: true, status: 'PendingCancel', cancelTick: tk, pending: null});
// ledger: KD's positions plus this session's fills
const addFill = (L0, f, mine) => {
const L = mine ? L0 : {...L0, pos: Object.assign(Object.create(null), L0.pos)}, m = f.mult || 1, s = f.side === 'BOT' ? f.qty : -f.qty, h0 = L.pos[f.posId], k = m === 1 ? 'stk' : 'opt';
const h = (L.pos[f.posId] = h0 ? {...h0} : {qty: 0, avg: 0, mult: m, sym: f.und, ds: 0, dc: 0, opt: f.opt || null}), q = h.qty + s;
if (!h.qty || h.qty > 0 === s > 0) h.avg = r4((h.avg * abs(h.qty) + f.px * abs(s)) / abs(q)); else if (abs(s) > abs(h.qty)) h.avg = f.px; else if (!q) h.avg = 0;
h.qty = q; h.ds += s; h.dc = r2(h.dc + s * f.px); h.t = 1;
L.cash = r2(L.cash - s * f.px * m - f.commission); L.comm = r2(L.comm + f.commission); L.realized = r2(L.realized + (f.realized || 0)); L.im = r2(L.im + f.im); L.mm = r2(L.mm + f.mm); L[k] = r2(L[k] + s * f.px * m);
L.n += 1;
return L;
};
// a live account of the mockup: its own holdings and cash, nothing of PAPER
const liveBook = id => {
const fills = [], L = {pos: Object.create(null), cash: 0, comm: 0, realized: 0, im: 0, mm: 0, stk: 0, opt: 0, n: 0};
ACCTS[id].pos.forEach(([sym, qty, avg]) => {L.pos[sym] = {qty, avg, mult: 1, sym, ds: qty, dc: qty * KD.quote(sym, 0).prevClose, t: 1};});
LED.set(fills, L);
return {orders: [], fills, cancelled: [], seq: 5000};
};
const ledger = fills => {
let L = LED.get(fills);
if (L) return L;
L = {pos: Object.create(null), cash: 0, comm: 0, realized: 0, im: 0, mm: 0, stk: 0, opt: 0, n: 0};
KD.POSITIONS.forEach(p => {L.pos[p.id] = {qty: p.qty, avg: p.avg, mult: p.mult, sym: p.sym, ds: 0, dc: 0};});
fills.forEach(f => {if (f.fresh) addFill(L, f, true);});
LED.set(fills, L);
return L;
};

// -- the mock engine
// the price an order fills at now, or 0
const hit = (o, q) => {
if (!openNow(o)) return 0;
if (o.kind === 'opt') {if (o.type === 'MKT') {const oq = o.opt && optQ(o.sym, o.opt, 0); return oq ? (o.side === 'BUY' ? oq.ask : oq.bid) : 0;} return o.type === 'LMT' ? o.px || 0 : 0;} // an option's other types wait at IB in the mock
if (o.legs) return (o.side === 'BUY' ? o.px > o.mid : o.px < o.mid) ? o.mid : 0;
if (q && !o.kind && /^(MIT|LIT)$/.test(o.type) && o.tif !== 'OPG' && o.stop > 0) {const b = o.side === 'BUY'; if (!(b ? q.last <= o.stop : q.last >= o.stop)) return 0; return o.type === 'MIT' ? (b ? q.ask : q.bid) : o.px > 0 && (b ? o.px >= q.ask : o.px <= q.bid) ? (b ? q.ask : q.bid) : 0;} // touched: MIT becomes a market order, LIT a limit
if (!q || o.kind || /^(TRAIL|MOC|LOC)$/.test(o.type) || o.tif === 'OPG' || !KD.ORDER_TYPES.some(x => x.id === o.type)) return 0; // the menu's other new types stay working in the mock
const buy = o.side === 'BUY', t = o.type, mk = buy ? q.ask : q.bid, lim = o.px == null ? 0 : buy ? (o.px >= q.ask ? q.ask : 0) : o.px <= q.bid ? q.bid : 0, trg = t === 'STP LMT' && o.stop != null ? o.stop : o.px;
if (t === 'MKT' || t === 'LMT') return t === 'MKT' ? mk : lim;
return trg == null || !(buy ? q.last >= trg : q.last <= trg) ? 0 : t === 'STP' ? mk : lim;
};
const fill1 = (w, o, n, px) => {
const buy = o.side === 'BUY', m = o.mult || 1, opt = o.kind === 'opt', pid = o.posId || o.sym, L = ledger(w.book.fills), h = L.pos[pid], s = buy ? n : -n, wi = opt ? null : KD.whatIf({sym: o.sym, side: o.side, qty: n, px, type: 'LMT'}), comm = opt ? r2(0.65 * n) : wi.commissionMin, cl = h && h.qty && h.qty > 0 !== s > 0 ? min(n, abs(h.qty)) : 0;
const f = {id: nextId(w, 'x'), ...ROW(), side: buy ? 'BOT' : 'SLD', qty: n, sym: nm(o), und: o.sym, px, venue: opt ? 'CBOE' : KD.SY[o.sym].primaryExchange || 'SMART', session: N.session, tradeDay: 0, commission: comm,
realized: cl ? r2((px - h.avg) * cl * m * (h.qty > 0 ? 1 : -1) - comm) : null, orderId: o.id, posId: pid, mult: m, im: wi ? wi.initMarginChange : 0, mm: wi ? wi.maintMarginChange : 0, tick: w.tick, ...(o.opt ? {opt: o.opt} : null)};
const fills = w.book.fills.concat([f]);
LED.set(fills, addFill(L, f));
B(w, {fills});
return comm;
};
// a combination's leg as the order that fills it
const EX = id => KD.EXPIRIES.find(e => e.id === id);
const leg = sym => l => { // a leg as plain data in KD's shape, or null
const b = isObj(l) && Number.isInteger(l.qty) && l.qty && num(l.price) && {sym, qty: l.qty, price: +l.price, held: !!l.held};
return !b ? null : l.kind === 'stk' ? {kind: 'stk', ...b} : /^[CP]$/.test(l.right) && num(l.strike) && EX(l.expiryId) ? {kind: 'opt', right: l.right, strike: +l.strike, expiryId: l.expiryId, ...b} : null;
};
const legOf = (o, l) => {
const e = EX(l.expiryId), b = {id: o.id, sym: o.sym, side: l.qty > 0 ? 'BUY' : 'SELL'}, label = e && o.sym + ' ' + e.label + ' ' + l.strike + ' ' + l.right;
return l.kind === 'stk' ? b : {...b, kind: 'opt', mult: 100, label, posId: (KD.POSITIONS.find(p => p.label === label) || {id: label.replace(/ /g, '-')}).id, opt: {right: l.right, strike: l.strike, expiryId: l.expiryId, label, expiry: e.long, dte: e.dte, longLabel: o.sym + ' ' + e.long + ' ' + l.strike + (l.right === 'C' ? ' Call' : ' Put')}};
};
const fillO = (w, o, px) => {
const tk = w.tick, rest = o.qty - o.filled, n = !o.legs && o.qty >= 500 && !o.filled ? floor(o.qty * 0.3) : rest, done = n >= rest, name = nm(o), t = desc(o, tk);
const comm = o.legs ? r2(o.legs.reduce((s, l) => s + (l.held ? 0 : fill1(w, legOf(o, l), abs(l.qty), l.price)), 0)) : fill1(w, o, n, px);
const got = o.filled + n, part = f0(got) + ' / ' + f0(o.qty), what = (o.side === 'SELL' ? 'Sold ' : 'Bought ') + (o.legs ? '' : f0(n) + (done && !o.filled ? '' : ' of ' + f0(o.qty)) + ' ') + name + ' @ ' + fx(px);
setO(w, o.id, {filled: got, status: done ? 'Filled' : o.status === 'PendingSubmit' ? 'Submitted' : o.status, fillTick: tk, pending: done ? null : o.pending, cancelling: done ? false : o.cancelling});
if (w.prefs.nFills !== false) notify(w, {kind: 'fill', sym: o.sym, title: what, body: t.title + (o.legs ? '' : ' × ' + f0(o.qty)) + (done ? ': filled in full.' : ': partial ' + part + '.'), go: 'filled', facts: [['Order', t.sentence], ['Commission', fx(comm) + ' USD']]});
say(w, (done ? 'Filled: ' : 'Partial ' + part + ': ') + what + '.');
return 1;
};
const endO = (w, o, reason) => {
const rest = o.qty - o.filled, name = nm(o), id = nextId(w, 'y');
setO(w, o.id, {status: 'Cancelled', cancelling: false, pending: null, held: false});
B(w, {cancelled: w.book.cancelled.concat([{id, ...ROW(), sym: name, side: o.side, type: o.type, px: o.px, title: o.words ? null : desc(o, w.tick).title, qty: rest, tif: o.tif, reason: reason + (o.filled ? ' (' + f0(o.filled) + ' of ' + f0(o.qty) + ' had filled)' : ''), orderId: o.id}])});
say(w, 'Cancelled: ' + desc(o, w.tick).title + (o.words ? '' : ' × ' + f0(rest) + ' ' + name) + '.');
};
const rejO = (w, o) => {
const t = desc(o, w.tick);
setO(w, o.id, {status: 'Inactive', pending: null});
if (w.prefs.nRejects !== false) notify(w, {kind: 'reject', sym: o.sym, title: 'Order rejected · ' + t.title + ' × ' + f0(o.qty) + ' ' + o.sym, body: 'IBKR: ' + o.reject + '.', todo: 'Reduce the size or free up margin, then send it again.', go: 'orders', facts: [['Order', t.sentence]], needsAction: true});
say(w, 'Rejected by IBKR: ' + o.reject + '.', 'err');
};
const ratchet = (o, q) => {const tr = o.trail || {}, amt = tr.amt > 0 ? +tr.amt : q.last * (+tr.pct || 0) / 100, up = o.type === 'TRAIL MIT' ? o.side !== 'BUY' : o.side === 'BUY', lv = r2(q.last + (up ? amt : -amt)); return !(amt > 0) || !(o.initStop > 0) ? o.initStop : up ? min(o.initStop, lv) : max(o.initStop, lv);};
const stepO = (w, o, tk) => {
const by = id => w.book.orders.find(x => x.id === id), oq = o.kind === 'opt' && o.opt ? optQ(o.sym, o.opt, tk) : null, q = o.kind ? oq : KD.quote(o.sym, tk), p = o.held && by(o.parent);
if (q && /^TRAIL/.test(o.type) && !o.held && o.status !== 'PendingSubmit' && LIVE[o.status]) {const nx = ratchet(o, q); if (nx !== o.initStop) {setO(w, o.id, {initStop: nx}); o = {...o, initStop: nx};}} // a buy trailing stop falls with the price and never rises; a sell one the other way
if (o.held) {if (!p || (!LIVE[p.status] && p.status !== 'Filled')) endO(w, o, 'Cancelled with its entry order'); else if (p.status === 'Filled') setO(w, o.id, {held: false, status: o.cancelling ? o.status : o.type === 'LMT' ? 'Submitted' : 'PreSubmitted', sentTick: tk}); return 0;}
if (o.oca && w.book.orders.some(x => x.oca === o.oca && x.id !== o.id && x.status === 'Filled')) return endO(w, o, 'Cancelled by IBKR: the other side of the bracket filled'), 0;
if (o.status === 'PendingSubmit') {
if (tk <= o.sentTick) return 0;
if (o.reject) return rejO(w, o), 0;
const px = hit(o, q);
return px ? fillO(w, o, px) : (setO(w, o.id, {status: /^(STP|TRAIL|MIT|LIT)/.test(o.type) ? 'PreSubmitted' : 'Submitted'}), 0); // IB holds stops, trailing and touched orders until their trigger
}
if (o.cancelling) { // it may fill first
if (tk <= o.cancelTick) return 0;
const px = hit(o, q), n = px ? fillO(w, o, px) : 0, c = by(o.id);
if (c.status !== 'Filled') endO(w, c, 'Cancelled by Trader');
return n;
}
const px = tk > (o.fillTick != null ? o.fillTick : o.sentTick != null ? o.sentTick : -1) ? hit(o, q) : 0;
return px ? fillO(w, o, px) : 0;
};
// alerts: what the engine tests (an alert of before this step: the last price against px), the quote's fields, the re-arm band (0.05 %, at least a cent), the sessions of each Hours choice
const alertTest = a => (a.test !== undefined ? a.test : a.px ? {f: 'last', op: a.op, v: a.px} : null);
const AF = {last: q => q.last, bid: q => q.bid, ask: q => q.ask, bidSize: q => q.bidSize, askSize: q => q.askSize, volume: q => q.volume, turnover: q => q.volume * (q.vwap || q.last)};
const aBand = L => max(Math.ceil(abs(L) * 0.0005 * 100 - 1e-9) / 100, 0.01);
const AH = {ext: ['pre', 'regular', 'after'], reg: ['regular'], all: ['early', 'overnight', 'pre', 'regular', 'after', 'weekend']};
// engine: one step per live order per tick; returns fills
const engine = w => {
const tk = w.tick, len = w.book.orders.length;
let n = 0, al = null;
follow(w);
if (!w.conn.up) return 0;
followRv(w);
syncClose(w);
for (let i = 0; i < len; i++) {const o = w.book.orders[i]; if (LIVE[o.status]) n += stepO(w, o, tk);}
w.alerts.forEach((a, i) => { // alerts (r13/ALERTS2.md): a field of the quote against a level; Only Once turns itself off, Once a Day waits for the next trading day, Every Time re-arms past the band and keeps the quiet time
const t = alertTest(a), q = a.on && !a.done && t && KD.quote(a.sym, tk);
if (!q || (a.hours && !AH[a.hours].includes(N.session))) return;
const v = AF[t.f](q), bd = /^(last|bid|ask)$/.test(t.f) ? aBand(t.v) : 0, side = v >= t.v ? 1 : -1;
const met = t.op === 'above' ? v >= t.v : t.op === 'below' ? v <= t.v : t.op === 'in' ? v >= t.v && v <= t.v2 : side !== (a.side || side);
const set = p => {(al || (al = w.alerts.slice()))[i] = {...a, ...p};};
if (!met) {if (a.armed === false && (t.op === 'above' ? v <= t.v - bd : t.op === 'below' ? v >= t.v + bd : t.op === 'in' ? v < t.v - aBand(t.v) || v > t.v2 + aBand(t.v2) : true)) set({armed: true}); return;}
if (a.armed === false || (a.rule === 'every' && a.hit != null && tk - a.hit < (a.quiet == null ? 5 : a.quiet) * 40)) return;
const rule = a.rule || 'off', hm0 = N.minute + floor(tk * 1.5 / 60), at = F.hmIn(0, hm0, {refDay: 0});
set({on: rule !== 'off', done: rule === 'day', armed: false, hit: tk, hitMin: hm0, hitAt: at, hits: (a.hits || 0) + 1, side: t.op === 'cross' ? side : a.side});
if (w.prefs.nAlerts !== false) notify(w, {kind: 'price', sym: a.sym, title: a.text ? a.text + (a.note ? ' \u00b7 ' + a.note : '') : a.sym + (a.op === 'above' ? ' crossed above ' : ' fell below ') + fx(a.px),
  body: (a.note ? a.note + ' \u00b7 ' : '') + 'Last ' + (t.f === 'last' ? 'price ' : t.f + ' ') + (/^(last|bid|ask)$/.test(t.f) ? fx(v) : f0(v)) + '. ' + (rule === 'off' ? 'The alert is now off.' : rule === 'day' ? 'It can sound again next trading day.' : 'It watches on.'), go: 'chart', lead: a.note || ''});
});
if (al) w.alerts = al;
return n;
};

// -- the review sheet
const nowMs = R => (R.live ? Date.now() : R.clock);
// Exercise Option / Do Not Exercise warning line (Part B)
const exWarn = (w, o) => {
if (!o || o.kind !== 'exercise' || o.short) return {warn: null, sig: 'short', state: 'short'};
const ps = twPrice(w, o.sym), lapse = o.action === 'lapse', call = o.right !== 'P';
if (ps.price == null) {
const text = lapse ? 'Keel has no price of ' + o.sym + ' now, so it cannot say whether letting the option lapse gives money away.'
: 'Keel has no price of ' + o.sym + ' now, so it cannot say whether exercising costs more than trading the shares in the market.';
return {warn: {id: 'exercise', text, mustTick: true}, sig: 'none:' + o.action, state: ps.state};
}
const px = ps.price, k = o.strike || 0, sh = (o.qty || 0) * (o.mult || 100);
const diff = lapse ? (call ? px - k : k - px) : (call ? k - px : px - k), loss = r2(sh * diff);
if (!(loss > 0)) return {warn: null, sig: 'ok', state: ps.state};
const pre = ps.state === 'live' ? o.sym + ' is at ' + fx(px)
: ps.state === 'delayed' ? o.sym + ' is at ' + fx(px) + ' (delayed)'
: (ps.state === 'olderTime' || ps.state === 'frozen') && ps.day != null && ps.minute != null
? o.sym + ' was at ' + fx(px) + ' on ' + F.wdl(F.toZone(ps.day, ps.minute).day) + ' at ' + F.hmIn(ps.day, ps.minute, {tz: true})
: o.sym + ' was at ' + fx(px) + ' (an older price whose time Keel does not know)';
const tail = lapse ? 'letting the option lapse gives away $' + fx(loss) + '.'
: call ? 'exercising pays $' + fx(loss) + ' more than buying the shares in the market.'
: 'exercising brings $' + fx(loss) + ' less than selling the shares in the market.';
return {warn: {id: 'exercise', text: pre + ': ' + tail, mustTick: true}, sig: ps.state + ':loss:' + (lapse ? 'lapse' : call ? 'call' : 'put'), state: ps.state};
};
const syncEx = (R, w) => {
const rv = w.review, o = rv && rv.order;
if (!rv || rv.kind !== 'exercise' || rv.state !== 'open' || o.short) return;
const prev = rv.ex || {sig: '', state: '', at: [], unsteady: false}, next = exWarn(w, o);
const changed = next.sig !== prev.sig || next.state !== prev.state;
const cur = rv.warnings.find(x => x.id === 'exercise');
if (!changed && ((cur && next.warn && cur.text === next.warn.text) || (!cur && !next.warn))) return;
const rest = rv.warnings.filter(x => x.id !== 'exercise');
const ws = next.warn ? rest.concat([{...next.warn, ticked: changed ? false : !!(cur && cur.ticked)}]) : rest;
let ex = {...prev, sig: next.sig, state: next.state}, waited = rv.waited;
if (changed) {
const now = nowMs(R), at = prev.at.filter(t => now - t <= 10000).concat(now), unsteady = prev.unsteady || at.length >= 3;
ex = {sig: next.sig, state: next.state, at, unsteady};
waited = false;
after(R, 'ka.arm', 600, () => tx(R, w2 => {if (w2.review && !w2.review.waited) w2.review = {...w2.review, waited: true};}));
if (unsteady) after(R, 'ka.settle', 3000, () => tx(R, w2 => {if (w2.review && w2.review.ex && w2.review.ex.unsteady) w2.review = {...w2.review, ex: {...w2.review.ex, unsteady: false, at: []}};}));
}
w.review = {...rv, warnings: ws, ex, waited};
};
const warnOf = (w, o, cancels, prev, extra) => {
const pid = o.posId || o.sym, hq = heldQtyOf(w, pid), sell = o.side === 'SELL', av = max(0, sell ? hq : -hq), oc = {}, use = !o.legs && (sell || (!!o.posId && hq < 0)); // a buy is checked only against a short it covers: an option with no position has a posId too
// other working orders on its side (a bracket's pair counts once)
const ot = use ? w.book.orders.filter(x => wk(x) && !x.held && !x.legs && x.id !== o.id && !cancels.includes(x.id) && (x.posId || x.sym) === pid && x.side === o.side && !(x.oca && oc[x.oca]) && (oc[x.oca] = 1)) : [], own1 = use ? o.qty - o.filled - av : 0, ex = own1 + ot.reduce((s, x) => s + x.qty - x.filled, 0);
const noLive = !twPrice(w, o.sym, o.opt).showQuote;
const ws = (o.legs || o.kind === 'exercise' ? [] : KD.reviewWarnings({...o, qTick: w.tick, orders: w.book.orders.filter(x => cancels.includes(x.id))}).filter(x => x.id !== 'short' && (!noLive || (x.id !== 'W4' && x.id !== 'W8' && (x.id !== 'size' || o.px > 0))))).concat((extra || []).map((t, i) => ({id: 'note-' + i, mustTick: false, ...(isObj(t) ? t : {text: String(t)})})));
if (o.kind === 'exercise') {const ew = exWarn(w, o).warn; if (ew) ws.push(ew);}
if (!openNow(o)) ws.push({id: 'session', text: KD.hoursStatus(o.hours, o.tif), mustTick: false});
if (ex > 0 && (sell || ot.length)) ws.push({id: 'short', mustTick: true, text: sell && own1 > 0 && o.kind === 'opt' ? (av ? 'Sells ' + f0(own1) + ' more than you hold: that part opens a short option position, and IBKR may assign you.' : 'You hold no ' + nm(o) + ': this opens a short option position, and IBKR may assign you.') : sell && own1 > 0 ? (av ? 'Sells ' + f0(own1) + ' more than you hold: that part is a short sale.' : 'You hold no ' + nm(o) + ': this is a short sale.') : 'With your working orders (' + ot.map(x => desc(x, w.tick).title + ' × ' + f0(x.qty - x.filled)).join(', ') + ') this ' + (sell ? 'sells ' : 'buys ') + f0(ex) + ' more than you ' + (sell ? 'hold: that part would be a short sale.' : 'are short: that part would open a long position.')});
return ws.map(x => ({...x, ticked: !!(prev && prev.some(p => p.id === x.id && p.ticked))}));
};
// a closing order's limit: the bid of a moment, or the ask when buying back (an option's from its own quote, c its contract); 0: there is no quote
const closeAt = (sym, c, sell, tk) => {const q = c ? optQ(sym, c, tk) : KD.quote(sym, tk); return (q && r2(sell ? q.bid : q.ask)) || 0;};
// until Confirm the review of a closing order follows the market: at every tick its limit is that price again, so what is sent is the number that stands there.
// Without a connection it stands still, like the quotes
// A closing order is a limit order always, as in the app (ClosingAtTheMarket.swift): an older price stands still and the review says from when it is; without any price there is no limit and Confirm waits for one
const closeSays = (o, ps) => {
const s = o.side === 'SELL' ? 'bid' : 'ask', old = !ps.showQuote && ps.price > 0;
if (o.px == null) return {problems: ['IBKR sends no ' + s + ' now: the order waits for a price.'], notes: []};
return {problems: [], notes: ps.showQuote ? [] : [{id: 'closepx', mustTick: false, text: old ? 'The ' + s + ' of ' + fx(o.px) + ' is from ' + (ps.day != null ? F.wdl(F.toZone(ps.day, ps.minute).day) + ' at ' + F.hmIn(ps.day, ps.minute, {tz: true}) : 'earlier') + ' and does not move: the limit does not follow the market.' : 'IBKR sends no ' + s + ' now: the limit does not follow the market.'}]};
};
const syncClose = w => {
const rv = w.review; if (!rv || rv.kind !== 'close' || rv.state !== 'open' || !rv.follow) return;
const n = closeSays(rv.order, twPrice(w, rv.order.sym, rv.follow.c)), cur = rv.warnings.filter(x => x.id === 'closepx').map(x => x.text).join(), nx = n.notes.map(x => x.text).join();
if (cur !== nx || rv.problems.join() !== n.problems.join()) w.review = {...rv, problems: n.problems, warnings: rv.warnings.filter(x => x.id !== 'closepx').concat(n.notes.map(x => ({...x, ticked: false})))};
};
const followRv = w => {
const rv = w.review, o = rv && rv.order, f = rv && rv.follow;
if (!f || rv.state !== 'open' || rv.tick === w.tick || !twPrice(w, o.sym, f.c).showQuote) return;
const sell = o.side === 'SELL', order = {...o, px: closeAt(o.sym, f.c, sell, w.tick) || o.px};
w.review = {...rv, order, tick: w.tick, sentence: desc(order, w.tick).sentence, realized: r2((order.px - f.avg) * o.qty * o.mult * (sell ? 1 : -1)), ...(o.px == null ? {warnings: warnOf(w, order, rv.cancels, rv.warnings)} : null)}; // the first price of an order that waited for one: the size can be judged only now
};
const openRv = (R, w, spec) => {
spec = isObj(spec) ? spec : {};
const g = gate(w), kind = spec.kind || 'new', tk = w.tick, live = w.book.orders.filter(o => LIVE[o.status]), pos = positions(R.A).find(x => x.id === spec.positionId), sd = spec.draft, all = pos ? abs(pos.qty) : 0, n = spec.qty == null ? all : min(all, num(spec.qty));
if (!g.ok) return deny(w, g.why);
let o, x, ex;
if (kind === 'new') {
const d = sd === undefined ? w.draft : isObj(sd) && isSym(sd.sym) ? {...fresh(w, sd.sym, sd.side, null), ...dpatch(sd)} : null, noLive = !!d && !twPrice(w, d.sym, d.opt).showQuote, t = d && tkOf(d, tk, noLive), bad = t && ((t.fieldProblems || [])[0] || {}).text || t && t.problems.filter(p => p !== BP)[0];
if (!d) return false;
if (bad) return tell(w, 'draft', bad, 'warn'), false;
o = orderOf(d, t); x = {draftId: d.id, refPx: t.price};
} else if (kind === 'modify') {
const b = live.find(z => z.id === spec.orderId), ch = [], probs = [];
if (!b || b.cancelling || b.held || b.words) return false;
if (b.source === 'other') return deny(w, OTHER);
const p = mpatch(isObj(spec.patch) ? spec.patch : b.pending || {}, b), HS = KD.HOURS.sentences, it = KD.hoursCheck({...b, working: true}).inert.tif[p.tif];
const same = (x, y) => x === y || (isObj(x) && isObj(y) && JSON.stringify(x) === JSON.stringify(y)), vf = (v, dp) => (v == null ? '—' : isObj(v) ? trW(v) : dp == null ? String(v) : fx(v, dp));
[['px', b.type === 'STP' ? 'Stop price' : /^(MIDPRICE|REL)$/.test(b.type) ? 'Price cap' : 'Limit price', 2], ['stop', /^(MIT|LIT)$/.test(b.type) ? 'Trigger price' : 'Stop price', 2], ['trail', 'Trailing amount'], ['initStop', 'Starts at', 2], ['lmtOffset', 'Limit offset', 2], ['offset', 'Offset', 2], ['cap', null], ['qty', 'Quantity', 0], ['tif', 'Time in force'], ['gtd', 'Good till'], ['hours', 'Trading hours']].forEach(([k, label, dp]) => {
if (own(p, k) && !same(p[k], b[k]) && label) ch.push({key: k, label, from: vf(b[k], dp), to: vf(p[k], dp)}); else if (!(k === 'cap' && own(p, 'px'))) delete p[k];
});
if (!ch.length) return say(w, 'No change: the order already has these values.'), false;
if (own(p, 'hours')) probs.push(HS.work);
if (own(p, 'tif') && it) probs.push(it); else if (own(p, 'gtd')) probs.push(HS.wtif); // HOURS-SPEC 2.4: only DAY ⇄ GTC, or to IOC
if (p.qty <= b.filled) probs.push('The quantity must be more than the ' + f0(b.filled) + ' already filled.');
if (p.qty && w.book.orders.some(z => z.parent === b.id && z.held)) ex = ['Its attached stop and target change to × ' + f0(p.qty) + ' too.'];
o = {...b, ...p}; x = {orderId: b.id, patch: p, before: {px: b.px, qty: b.qty, ...desc(b, tk)}, changes: ch, problems: probs};
} else if (pos && /^(close|exercise)$/.test(kind) && !(n >= 1 && n % 1 === 0)) return say(w, 'The quantity must be a whole number from 1 to ' + f0(all) + '.', 'warn'), false;
else if (kind === 'close' && pos) {
if (live.some(z => z.close && z.posId === pos.id)) return say(w, 'A closing order for ' + pos.label + ' is already working.', 'warn'), false;
const sell = pos.qty > 0, opt = pos.kind === 'OPT', c = opt ? okOpt(pos) : null, ps = twPrice(w, pos.sym, c), px = ps.showQuote ? ((opt && !c ? 0 : closeAt(pos.sym, c, sell, tk)) || r2(pos.last)) : ps.price > 0 ? r2(opt ? pos.last : ps.price) : null, full = n >= all;
o = {...O0, sym: pos.sym, side: sell ? 'SELL' : 'BUY', type: 'LMT', qty: n, px, close: full, posId: pos.id, kind: opt ? 'opt' : null, label: opt ? pos.label : null, mult: pos.mult};
x = {positionId: pos.id, held: pos.qty, follow: opt && !c ? null : {c, avg: pos.avg}, cancels: full ? live.filter(z => (z.posId || z.sym) === pos.id && !z.cancelling && !z.legs).map(z => z.id) : [], realized: px != null ? r2((px - pos.avg) * n * pos.mult * (sell ? 1 : -1)) : null, ...closeSays(o, ps)};
ex = x.notes; delete x.notes;
} else if (kind === 'combo') {
const legs = Array.isArray(spec.legs) && isSym(spec.sym) ? spec.legs.map(leg(spec.sym)) : [], s = legs[0] && legs.every(Boolean) && legs.some(l => !l.held) ? KD.strategyStats(legs, spec.sym) : null, mid = s ? abs(s.net) : 0;
if (!s) return false;
const side = s.netLabel === 'credit' ? 'SELL' : 'BUY', px = r2(num(spec.net) || mid), label = spec.sym + ' ' + (txt(spec.name) || 'combination'), title = (side === 'BUY' ? 'Buy ' : 'Sell ') + label, detail = legs.length + (legs[1] ? ' legs' : ' leg') + ' · net ' + s.netLabel + ' ' + fx(px), far = mid ? abs(px / mid - 1) : 0;
ex = s.warnings.concat(far > 0.1 ? [{id: 'net', text: 'The net ' + s.netLabel + ' ' + fx(px) + ' is ' + f0(far * 100) + '% ' + (px > mid ? 'above' : 'below') + ' the market (' + fx(mid) + ').', mustTick: (side === 'BUY') === px > mid}] : []);
o = {...O0, kind, sym: spec.sym, label, legs, side, qty: 1, type: 'LMT', px, mid, tif: spec.tif === 'GTC' ? 'GTC' : 'DAY', words: words(title, detail, 'Working', title + ', ' + detail.replace(' · ', ', ') + (spec.tif === 'GTC' ? `, good till cancelled, regular hours (${F.repeatSpan(0, 570, 0, 960, {tz: true, bare: true, noBefore: true})})` : `, regular hours (until ${F.hmIn(0, 960, {tz: true})})`))};
x = {stats: s};
} else if (kind === 'exercise' && pos && pos.kind === 'OPT') {
const lapse = spec.action === 'lapse', title = (lapse ? 'Let lapse ' : 'Exercise ') + f0(n) + ' ' + pos.label;
o = {...O0, kind, sym: pos.sym, label: pos.label, posId: pos.id, action: lapse ? 'lapse' : 'exercise', side: null, qty: n, type: 'EXERCISE', px: null, short: pos.qty < 0, right: pos.right, strike: pos.strike, mult: pos.mult || 100,
words: words(title, pos.sym, 'Requested: IBKR processes it after the close', title + (lapse ? '' : ': ' + (pos.right === 'P' ? 'sells ' : 'buys ') + f0(n * 100) + ' ' + pos.sym + ' at ' + fx(pos.strike)))};
const ex0 = exWarn(w, o);
x = {positionId: pos.id, held: pos.qty, ex: {sig: ex0.sig, state: ex0.state, at: [], unsteady: false}};
} else return false;
const noLiveRv = !twPrice(w, o.sym, o.opt).showQuote;
w.review = {kind, order: o, sentence: desc(o, tk, noLiveRv).sentence, tick: tk, refPx: null, before: null, changes: [], cancels: [], problems: [], realized: null, stats: null, patch: null, draftId: null, orderId: null, positionId: null, held: null, ...x, preview: null, previewState: 'asking', refusal: null, armed: false, state: 'open', waited: false, why: ''};
w.review.warnings = warnOf(w, o, w.review.cancels, null, ex);
shut(w, {alert: null, sheet: {id: 'review', arg: null}});
after(R, 'ka.pv', 400, () => tx(R, pvIn));
after(R, 'ka.arm', 600, () => tx(R, w => {if (w.review && !w.review.waited) w.review = {...w.review, waited: true};}));
return true;
};
const pvIn = w => {
const rv = w.review, o = rv && rv.order, L = ledger(w.book.fills);
if (!rv || rv.previewState !== 'asking') return;
let pv, ref = null, ws = rv.warnings.filter(x => x.id !== 'margin');
if (o.legs || o.kind === 'opt') {const s = rv.stats, n = o.legs ? o.legs.reduce((a, l) => a + (l.held || l.kind === 'stk' ? 0 : abs(l.qty)), 0) : o.qty; pv = {estimate: true, ...(s ? {buyingPower: s.buyingPower, maxLoss: s.maxLoss, maxProfit: s.maxProfit} : null), commissionMin: r2(0.65 * n), commissionMax: r2(1.1 * n), warningText: '', refusal: null};}
else if (o.kind === 'exercise') {pv = {commissionMin: 0, commissionMax: 0, warningText: '', refusal: null}; if (o.short) ref = {code: null, text: 'Only a long option can be exercised. You are short ' + f0(o.qty) + ' ' + o.label + ': the holder decides, and IBKR assigns you if it is exercised.', fixes: []};}
else {
pv = {...KD.whatIf(rv.refPx > 0 ? {...o, type: 'LMT', px: rv.refPx} : o)}; // previewed at the price the form showed when Review was pressed (review S3)
if (isLive(w.acct)) { // the preview of a live account starts from its own figures
const sv = Object.keys(L.pos).reduce((s, id) => s + (L.pos[id].opt ? 0 : L.pos[id].qty * KD.quote(L.pos[id].sym, w.tick).last), 0);
[['initMargin', sv * 0.5], ['maintMargin', sv * 0.25], ['equityWithLoan', ACCTS[w.acct].cash + L.cash + sv]].forEach(([k, v]) => {const d = pv[k + 'After'] - pv[k + 'Before']; pv[k + 'Before'] = r2(v); pv[k + 'After'] = r2(v + d);});
} else ['initMargin', 'maintMargin', 'equityWithLoan'].forEach((k, i) => ['Before', 'After'].forEach(s => {pv[k + s] = r2(pv[k + s] + [L.im, L.mm, -L.comm][i]);}));
if (pv.refusal) ref = {code: pv.refusal.code, text: pv.refusal.text, fixes: (pv.refusal.choices || []).map(h => ({label: 'Use ' + ((TH(h) || {}).label || h), patch: {hours: h}}))};
else if ((pv.warningText = !o.kind && pv.initMarginAfter > pv.equityWithLoanBefore ? MARGIN : '')) ws = ws.concat([{id: 'margin', text: 'IB preview: ' + MARGIN, mustTick: true, ticked: false}]);
}
w.review = {...rv, preview: pv, previewState: ref ? 'refused' : 'ok', refusal: ref, warnings: ws};
};
// when Confirm is armed, and why not
const arm = w => {
const rv = w.review, g = gate(w), tick = rv && rv.warnings.every(x => !x.mustTick || x.ticked), unsteady = !!(rv && rv.ex && rv.ex.unsteady);
if (!rv) return;
const why = rv.state === 'sending' ? 'Sending…' : !g.ok ? g.why : rv.refusal ? rv.refusal.text : rv.problems.length ? rv.problems[0] : rv.previewState === 'asking' ? 'Waiting for the IB preview…' : unsteady ? 'The price of ' + rv.order.sym + ' is not steady: Confirm waits until it settles.' : !rv.waited ? 'Confirm arms in a moment…' : !tick ? 'Tick each warning to confirm.' : 'Nothing is sent until you confirm.';
const armed = g.ok && rv.state === 'open' && rv.previewState === 'ok' && !rv.problems.length && !unsteady && rv.waited && tick;
if (armed !== rv.armed || why !== rv.why) w.review = {...rv, armed, why};
};
const endRv = (R, w) => {w.review = null; U(w, {sheet: null}); after(R, 'ka.pv'); after(R, 'ka.arm'); after(R, 'ka.settle');};
const confirm = (R, w) => {
const rv = w.review, tk = w.tick;
if (!rv || !rv.armed || rv.state !== 'open') return false;
const o = rv.order, t = desc(o, tk), pv = rv.preview, base = {...ROW(), source: 'keel', placed: F.placed(0, N.minute), pending: null, cancelling: false, sentTick: tk}, old = w.book.orders.find(z => z.id === rv.orderId);
if (rv.positionId && heldQtyOf(w, rv.positionId) !== rv.held) return endRv(R, w), say(w, 'Not sent: your ' + nm(o) + ' position changed while the sheet was open. Review it again.', 'warn'), false;
if (rv.kind === 'modify') {
if (!old || !wk(old)) return endRv(R, w), say(w, 'Not changed: the order is no longer working.', 'warn'), false;
B(w, {orders: w.book.orders.map(z => (z === old ? {...z, ...rv.patch, pending: null, status: 'PendingSubmit', sentTick: tk, fillTick: null} : rv.patch.qty && z.parent === old.id && z.held ? {...z, qty: rv.patch.qty} : z))});
} else {
const id = nextId(w, 'k'), kids = [{...o, ...base, id, ibId: 4200 + w.book.seq, status: 'PendingSubmit', reject: pv.warningText ? 'your equity with loan (' + fx(pv.equityWithLoanAfter) + ' USD) must exceed the initial margin (' + fx(pv.initMarginAfter) + ' USD)' : null}];
if (o.bracket) [['stop', w.prefs.bracketStopType === 'STP' ? 'STP' : 'STP LMT'], ['target', 'LMT']].forEach(([k, type]) => {
const px = o.bracket[k], cid = px && nextId(w, 'k');
if (px) kids.push({...O0, ...base, id: cid, ibId: 4200 + w.book.seq, sym: o.sym, side: o.side === 'BUY' ? 'SELL' : 'BUY', type, px, stop: type === 'STP LMT' ? px : null, qty: o.qty, tif: 'GTC', hours: o.hours, status: 'PreSubmitted', parent: id, oca: id, held: true});
});
B(w, {orders: w.book.orders.map(z => (rv.cancels.includes(z.id) && wk(z) ? {...z, ...CX(tk)} : z)).concat(kids)});
}
if (rv.draftId) {if (w.draft && w.draft.id === rv.draftId) w.draft = null; else for (const s in w.parked) if (w.parked[s].id === rv.draftId) unpark(w, s);}
w.review = {...rv, state: 'sending', armed: false};
notify(w, {kind: 'order', sym: o.sym, title: t.title + (o.words ? '' : ' × ' + f0(o.qty) + ' ' + nm(o)) + (rv.kind === 'modify' ? ' changed' : ' placed'), body: rv.sentence + '.', go: 'orders', unread: false});
say(w, 'Sent to IBKR: ' + rv.sentence + '.');
after(R, 'ka.sent', 300, () => tx(R, w => {if (w.review && w.review.state === 'sending') endRv(R, w);}));
return true;
};

// -- undo
const syncU = (R, w) => {const l = R.undo.list(), t = l[l.length - 1]; w.undo = {last: t ? {id: t.id, label: t.label} : null, redo: R.redo ? {label: R.redo.label} : null}; return true;};
const pushUndo = (R, w, label, undo, where, text, call) => {
const id = R.undo.push({label, undo, call: call === undefined ? R.call : call}), l = R.undo.list();
if (l.length > 50) R.undo.drop(l[0].id);
R.redo = null;
if (where) setNote(w, where, text ? {text, kind: null, undo: {id, label}} : null);
return syncU(R, w);
};

// -- actions (A.do.*)
const hist = ({nav: n}) => ({page: n.page, sym: n.sym, view: n.view});
// a list is left (another page, another tab): its selected row is cleared and stays cleared on the way back; an open preview keeps its symbol
const leave = (R, w) => {
const s = w.sel, own = w.own; if (!s || !/^(position|order|fill|fday|cancel|tile|risk|alert)$/.test(s.kind)) return false;
const x = positions(R.A).concat(w.book.orders, w.book.fills).find(x => x.id === s.id), sym = x ? x.sym : s.kind === 'tile' ? s.id : '';
w.sel = own && own.peek === true && isSym(sym) ? {kind: 'symbol', id: sym} : null;
if (own && own.multi) w.own = {...own, multi: null, anchor: null};
return true;
};
// go to {page, sym, view}; parks the draft
const move = (R, w, to, push) => {
const n = w.nav, page = PAGES.includes(to.page) ? to.page : n.page, sym = isSym(to.sym) ? to.sym : n.sym, view = to.view === 'options' || to.view === 'chart' ? to.view : n.view, d = w.draft, k = R.hooks.keepDraft, s = w.sel, x = s && positions(R.A).concat(w.book.orders, w.book.fills).find(x => x.id === s.id);
const pick = isSym(to.sym) && (!s || (/symbol|tile/.test(s.kind) ? s.id : x ? x.sym : sym) !== sym);
if (pick) w.sel = {kind: 'symbol', id: sym}; // going to a symbol selects it
if (page === n.page && sym === n.sym && view === n.view) return pick;
if (page !== n.page) leave(R, w);
if (d && (d.sym !== sym || (page !== n.page && !(k && k(R.A, page) === true)))) park(w);
w.nav = {...n, page, sym, view, ...(push === false ? null : {back: n.back.concat([hist(w)]).slice(-50), fwd: []})};
return true;
};
const travel = (R, w, a, b) => {const n = w.nav, t = n[a][n[a].length - 1], here = hist(w); if (!t) return false; move(R, w, t, false); w.nav = {...w.nav, [a]: n[a].slice(0, -1), [b]: n[b].concat([here]).slice(-50)}; return true;};
const tday = (d, s) => {for (let i = 0; i < 12 && d <= 0 && d >= -400; i++, d += s) if (KD.dayInfo(d).trading) return d; return null;};
const inOrder = (syms, order) => (order ? order.filter(s => syms.includes(s)).concat(syms.filter(s => !order.includes(s))) : syms);
const LI = (w, id) => w.lists.items.find(l => l.id === id), setL = (w, p) => {w.lists = {...w.lists, ...p};}, setList = (w, id, p) => setL(w, {items: w.lists.items.map(l => (l.id === id ? {...l, ...p} : l))});
const LINK = {candles: v => ({hollow: v !== 'filled'}), hollow: v => ({candles: v ? 'hollow' : 'filled'}), upDown: v => ({udSwap: v === 'redUp'}), udSwap: v => ({upDown: v ? 'redUp' : 'greenUp'})};
const setPref = (w, k, v) => {
w.prefs = {...w.prefs, [k]: v, ...(own(LINK, k) ? LINK[k](v) : null)};
if (k === 'timeZone' || k === 'timeFormat') {
syncTime(w.prefs); const c = w.conn, p = {};
[['lostAt', 'lostTick'], ['restoredAt', 'restoredTick'], ['triedAt', 'triedTick']].forEach(([a, t]) => {if (c[a] && c[t] != null) p[a] = clock(c[t]);});
if (Object.keys(p).length) w.conn = {...c, ...p};
}
};
const unrev = (R, w, d) => {const rv = w.review; if (rv && rv.state === 'open' && rv.draftId === d.id) {endRv(R, w); tell(w, 'draft', 'The draft changed: review it again.');}}; // an edit closes the open review
const live1 = (w, id) => {const o = w.book.orders.find(x => x.id === id); return o && wk(o) ? o : null;};
const DO = { // core's alert buttons
cancel: (w, id) => {if (live1(w, id)) {setO(w, id, CX(w.tick)); say(w, MAYFILL);} else say(w, 'Not cancelled: the order ' + ((w.book.orders.find(o => o.id === id) || {}).status === 'Filled' ? 'has filled.' : 'is no longer working.'), 'warn');},
cancelAll: w => {B(w, {orders: w.book.orders.map(o => (wk(o) ? {...o, ...CX(w.tick)} : o))}); say(w, 'Cancel requested for every working order. Each may still fill until IBKR confirms.');},
};
const ACT = {
go: (R, w, page) => PAGES.includes(page) && move(R, w, {page}),
symbol: (R, w, sym, o) => isSym(sym) && move(R, w, {sym, ...(isObj(o) ? {page: o.page, view: o.view} : null)}),
back: (R, w) => travel(R, w, 'back', 'fwd'),
forward: (R, w) => travel(R, w, 'fwd', 'back'),
select: (R, w, kind, id) => {const s = w.sel; if (!okKey(kind) || !/^(string|number)$/.test(typeof id) || !sane(id)) return false; if (!s || s.kind !== kind || s.id !== id) w.sel = {kind, id}; return true;},
leave,
unselect: (R, w) => !!w.sel && ((w.sel = null), true),
// orders
ticket: (R, w, spec) => {
const s = isObj(spec) ? spec : {}, sym = s.sym == null ? w.nav.sym : s.sym, p = dpatch(s), oc = okOpt(s.opt), sq = !oc && num(s.suggestQty) ? floor(num(s.suggestQty)) : null;
if (!isSym(sym) || !KD.SY[sym].tradable || (s.opt != null && !(oc && optQ(sym, oc, qtick(w))))) return false;
delete p.opt;
move(R, w, {sym, page: s.page});
const key = oc ? optKey(sym, oc) : sym; // a stock ticket and each option contract's ticket keep their own draft
if (w.draft && pkey(w.draft) !== key) park(w);
let d = w.draft;
if (!d && own(w.parked, key)) {d = w.parked[key]; unpark(w, key);}
const isNew = !d;
d = d || fresh(w, sym, p.side, nextId(w, 'd'), oc);
if (oc) ['qtyMode', 'bracket', 'stop', 'target', 'hours', 'usd', 'risk'].forEach(k => delete p[k]); // the option ticket: contracts only, regular hours, no stop and target (2.5)
if (isNew && sq && p.qty == null) d = {...d, qty: sq}; // suggested quantity (Reduce…) applies only to a new draft and leaves it untouched
if (Object.keys(p).some(k => p[k] !== d[k])) unrev(R, w, d);
d = nb(w, d, {...d, ...p});
if (Object.keys(p).some(k => k !== 'side' && k !== 'from')) d.touched = true;
w.draft = d;
return true;
},
draft: (R, w, patch) => {const p = isObj(patch) ? patch : {}, d = w.draft, c = dpatch(p); if (!d || (p.sym != null && p.sym !== d.sym)) return ACT.ticket(R, w, p) && ((w.draft = {...w.draft, touched: true}), true); delete c.opt; if (d.opt) ['qtyMode', 'bracket'].concat(KD.optionHours(d.sym).ext ? [] : ['hours']).forEach(k => delete c[k]); if (!Object.keys(c).length) return false; unrev(R, w, d); w.draft = nb(w, d, {...d, ...c, touched: true}); return true;},
closeTicket: (R, w) => !!w.draft && (park(w), true),
resume: (R, w, sym, o) => isSym(sym) && own(w.parked, sym) && ACT.ticket(R, w, {sym, page: isObj(o) ? o.page : undefined}),
discard: (R, w, sym) => {
const c = w.draft, s = sym == null && c ? c.sym : sym, d = c && c.sym === s ? c : isSym(s) && own(w.parked, s) ? w.parked[s] : null;
if (!d) return false;
if (d === c) w.draft = null; else unpark(w, s);
return !d.touched || pushUndo(R, w, 'Discard Draft', w => {if (!own(w.parked, s) && !(w.draft && w.draft.sym === s)) w.parked = {...w.parked, [s]: d};}, 'draft', 'Discarded the ' + s + ' draft.', ['discard', s]);
},
review: (R, w, spec) => openRv(R, w, spec),
reviewTick: (R, w, id, on) => {const rv = w.review, x = rv && rv.state === 'open' && rv.warnings.find(z => z.id === id && z.mustTick); if (!x) return false; w.review = {...rv, warnings: rv.warnings.map(z => (z === x ? {...z, ticked: on == null ? !z.ticked : !!on} : z))}; return true;},
reviewFix: (R, w, i) => {
const rv = w.review, f = rv && rv.state === 'open' && rv.refusal && Number.isInteger(i) && rv.refusal.fixes[i];
if (!f) return false;
const order = {...rv.order, ...f.patch};
if (w.draft && w.draft.id === rv.draftId) w.draft = {...w.draft, ...f.patch, touched: true};
w.review = {...rv, order, sentence: desc(order, w.tick).sentence, warnings: warnOf(w, order, rv.cancels, rv.warnings), preview: null, previewState: 'asking', refusal: null};
after(R, 'ka.pv', 400, () => tx(R, pvIn));
return true;
},
confirm: (R, w) => confirm(R, w),
cancelReview: (R, w) => !!w.review && w.review.state === 'open' && (endRv(R, w), true),
askCancel: (R, w, id) => {
const o = live1(w, id), g = gate(w);
if (!o || o.held) return false;
if (!g.ok || o.source === 'other') return deny(w, g.ok ? OTHER : g.why);
shut(w, {alert: ask('Cancel this order?', desc(o, w.tick).sentence + '. It may still fill until IBKR confirms the cancel.', [['Keep Order', 'cancel'], ['Cancel Order', 'danger', ['cancel', o.id]]])});
return true;
},
askCancelAll: (R, w) => {
const n = w.book.orders.filter(wk).length, g = gate(w);
if (!n) return false;
if (!g.ok) return deny(w, g.why);
shut(w, {alert: ask(n === 1 ? 'Cancel the working order?' : 'Cancel all ' + n + ' working orders?', 'IBKR is asked to cancel every working order in this account, including orders placed in other apps. Each may still fill until IBKR confirms.', [[n === 1 ? 'Keep Order' : 'Keep Orders', 'cancel'], ['Cancel All Orders', 'danger', ['cancelAll']]])});
return true;
},
pending: (R, w, id, patch) => {const o = live1(w, id), p = o && isObj(patch) ? mpatch(patch, o) : {}, v = Object.keys(p).length ? p : null; if (!o || o.held || o.words || (!v && !o.pending)) return false; setO(w, id, {pending: v}); return true;},
clearOrder: (R, w, id) => {const n = w.book.orders.filter(o => o.id !== id || o.status !== 'Inactive'); return n.length < w.book.orders.length && (B(w, {orders: n}), true);},
// alerts, lists
alertAt: (R, w, sym, px, id) => {
const old = w.alerts.find(x => x.id === id), s = old ? old.sym : sym, q = isSym(s) && KD.quote(s, qtick(w)), p = r2(num(px) || 0), op = p >= q.last ? 'above' : 'below';
const a = q && p && {id: old ? id : nextId(w, 'z'), mode: 'keel', day: 0, ...old, sym: s, op, px: p, on: true, hit: null, done: false, armed: true, ...(old && old.kind ? {kind: op === 'above' ? 'up' : 'down', test: {f: 'last', op, v: p}, text: s + (op === 'above' ? ' rises above ' : ' falls below ') + fx(p), spec: null} : null)};
if (!a || (old && old.px === p)) return false;
w.alerts = old ? w.alerts.map(x => (x === old ? a : x)) : w.alerts.concat([a]);
return pushUndo(R, w, old ? 'Move Alert' : 'Add Alert', w => {w.alerts = old ? w.alerts.map(x => (x.id === id ? old : x)) : w.alerts.filter(x => x.id !== a.id);}, 'alerts', 'Alert ' + (old ? 'moved' : 'added') + ': ' + s + (a.op === 'above' ? ' rises above ' : ' falls below ') + fx(p) + '.');
},
// alertAdd(rec, id): a New Alert from the alert window (part alertwin builds rec: kind, text, note, rule, hours, px, test, quiet, spec); with id it replaces that alert
alertAdd: (R, w, rec, id) => {
if (!isObj(rec) || !isSym(rec.sym)) return false;
const old = id ? w.alerts.find(x => x.id === id) : null, q = KD.quote(rec.sym, qtick(w)), t = rec.test, side = t && t.op === 'cross' ? (q.last >= t.v ? 1 : -1) : null;
const mm0 = N.minute + floor(w.tick * 1.5 / 60), a = {mode: 'keel', day: 0, ...rec, id: old ? old.id : nextId(w, 'z'), op: t && t.f === 'last' && /^(above|below)$/.test(t.op) ? t.op : rec.px != null && rec.px >= q.last ? 'above' : 'below', on: true, hit: null, done: false, armed: true, side, hits: 0, madeMin: mm0, made: F.hmIn(0, mm0, {refDay: 0})};
w.alerts = old ? w.alerts.map(x => (x === old ? a : x)) : w.alerts.concat([a]);
return pushUndo(R, w, old ? 'Change Alert' : 'Add Alert', w => {w.alerts = old ? w.alerts.map(x => (x.id === a.id ? old : x)) : w.alerts.filter(x => x.id !== a.id);}, 'alerts', 'Alert ' + (old ? 'changed' : 'added') + ': ' + a.text + (a.note ? ' (' + a.note + ')' : '') + '.');
},
toggleAlert: (R, w, id) => {const a = w.alerts.find(x => x.id === id), flip = w => {w.alerts = w.alerts.map(x => (x.id === id ? {...x, on: !x.on, done: false, armed: true} : x));}; return !!a && (flip(w), pushUndo(R, w, a.on ? 'Turn Alert Off' : 'Turn Alert On', flip, 'alerts'));},
deleteAlert: (R, w, id) => {const i = w.alerts.findIndex(x => x.id === id), a = w.alerts[i]; if (!a) return false; w.alerts = w.alerts.filter(x => x !== a); return pushUndo(R, w, 'Delete Alert', w => {if (!w.alerts.some(x => x.id === id)) w.alerts = insert(w.alerts, i, a);}, 'alerts', 'Alert deleted: ' + (a.text || a.sym + ' ' + a.op + ' ' + fx(a.px)) + '.');},
listAdd: (R, w, id, sym) => {const l = LI(w, id); if (!l || l.auto || !isSym(sym) || l.syms.includes(sym)) return false; setList(w, id, {syms: l.syms.concat([sym])}); return pushUndo(R, w, 'Add ' + sym + ' to ' + l.name, w => {const l = LI(w, id); if (l) setList(w, id, {syms: l.syms.filter(s => s !== sym)});}, 'lists', 'Added ' + sym + ' to ' + l.name + '.');},
listRemove: (R, w, id, sym) => {const l = LI(w, id), i = l && !l.auto ? l.syms.indexOf(sym) : -1; if (i < 0) return false; setList(w, id, {syms: l.syms.filter(s => s !== sym)}); return pushUndo(R, w, 'Remove ' + sym + ' from ' + l.name, w => {const l = LI(w, id); if (l && !l.syms.includes(sym)) setList(w, id, {syms: insert(l.syms, i, sym)});}, 'lists', 'Removed ' + sym + ' from ' + l.name + '.');},
listRename: (R, w, id, name) => {const l = LI(w, id), n = txt(name).trim().slice(0, 40); if (!l || l.auto || !n || n === l.name) return false; setList(w, id, {name: n}); return pushUndo(R, w, 'Rename List', w => setList(w, id, {name: l.name}), 'lists');},
listMove: (R, w, id, dir) => {
const d = Math.sign(fin(dir, 0)), mv = d => w => {const a = w.lists.items.slice(), i = a.findIndex(l => l.id === id), j = i + d; if (i < 0 || j < 0 || j >= a.length) return false; a.splice(j, 0, a.splice(i, 1)[0]); setL(w, {items: a}); return true;};
return !!d && mv(d)(w) && pushUndo(R, w, 'Move List', mv(-d), 'lists');
},
// listArrange(ids): the order of all lists after a drag. symArrange(id, syms): the user's own order of the symbols of a list; an automatic list keeps it beside its members (new ones join at the end), a scanner list keeps IB's ranks
listArrange: (R, w, ids) => {
const old = w.lists.items.map(l => l.id), set = o => w => setL(w, {items: o.map(id => LI(w, id)).filter(Boolean).concat(w.lists.items.filter(l => !o.includes(l.id)))});
if (!Array.isArray(ids) || ids.length !== old.length || !old.every(x => ids.includes(x)) || old.every((x, i) => x === ids[i])) return false;
set(ids)(w); return pushUndo(R, w, 'Move List', set(old), 'lists');
},
symArrange: (R, w, id, syms) => {
const l = LI(w, id); if (!l || l.scanner || !Array.isArray(syms) || !syms.every(isSym)) return false;
const k = l.auto ? 'order' : 'syms', old = l[k];
if (!l.auto && (syms.length !== old.length || !old.every(s => syms.includes(s)))) return false;
setList(w, id, {[k]: syms.slice()});
return pushUndo(R, w, 'Move Symbol', w => {const l = LI(w, id); if (l) setList(w, id, {[k]: l.auto ? old : inOrder(l.syms, old)});}, 'lists');
},
listNew: (R, w, name, more) => {
const names = w.lists.items.map(l => l.name), sel = w.lists.sel, o = isObj(more) ? more : {};
let n = txt(name).trim().slice(0, 40) || 'New List', k = 2;
if (names.includes(n)) {while (names.includes(n + ' ' + k)) k++; n += ' ' + k;}
const l = {id: nextId(w, 'l'), name: n, auto: false, syms: (Array.isArray(o.syms) ? o.syms : []).filter(isSym), scanner: txt(o.scanner) || null};
setL(w, {items: w.lists.items.concat([l]), sel: l.id});
return pushUndo(R, w, 'New List', w => setL(w, {items: w.lists.items.filter(x => x.id !== l.id), sel: w.lists.sel === l.id ? sel : w.lists.sel}), 'lists', 'List “' + n + '” created.');
},
listDelete: (R, w, id) => {
const i = w.lists.items.findIndex(l => l.id === id), l = w.lists.items[i], sel = w.lists.sel, it = w.lists.items.filter(x => x.id !== id);
if (!l || l.auto) return false;
setL(w, {items: it, sel: sel !== id ? sel : it.some(x => x.id === 'mine') ? 'mine' : it[0].id});
return pushUndo(R, w, 'Delete List', w => {if (!LI(w, id)) setL(w, {items: insert(w.lists.items, i, l), sel});}, 'lists', 'List “' + l.name + '” deleted.');
},
listSelect: (R, w, id) => !!LI(w, id) && w.lists.sel !== id && (setL(w, {sel: id}), true),
listHide: (R, w, id, hide) => {const h = w.lists.hidden, on = hide == null ? !h.includes(id) : !!hide; return !!LI(w, id) && on !== h.includes(id) && (setL(w, {hidden: h.filter(x => x !== id).concat(on ? [id] : [])}), true);},
// notifications, connection
markRead: (R, w, id, on) => {const un = on === false, it = w.notifs.items.map(n => ((id === 'all' || n.id === id) && !!n.unread !== un ? {...n, unread: un} : n)); return it.some((n, i) => n !== w.notifs.items[i]) && ((NF(w, {items: it})), true);},
openNotif: (R, w, id) => {
const n = w.notifs.items.find(x => x.id === id), s = n && isSym(n.sym) ? n.sym : null, g = n && n.go, q = s && KD.quote(s, qtick(w));
if (!n) return false;
ACT.markRead(R, w, id);
NF(w, {sel: id});
if (g === 'about') {w.notice = {...w.notice, on: false}; return ACT.settings(R, w, 'about');}
if ((g === 'chart' || g === 'chain') && s) move(R, w, {sym: s, page: 'trade', view: g === 'chain' ? 'options' : 'chart'});
else if (g === 'ticketStop' && s) ACT.ticket(R, w, {sym: s, page: 'trade', side: 'SELL', type: 'STP', entry: r2(q.bid * 0.98), tif: 'GTC', from: 'notif'});
else if (g === 'filled' || g === 'orders') {move(R, w, {page: 'portfolio'}); K.command(R.A, 'portfolio.tab', g);}
return true;
},
handled: (R, w, id, on) => {const n = w.notifs.items.find(x => x.id === id), v = on !== false, set = f => w => {NF(w, {items: w.notifs.items.map(x => (x.id === id ? f(x) : x))});}; return !!n && !!n.handled !== v && (set(x => ({...x, handled: v, needsAction: !v && !!x.needsAction, unread: !v && !!x.unread}))(w), pushUndo(R, w, v ? 'Mark as Handled' : 'Mark as Not Handled', set(() => n), 'notifs', v ? 'Marked as handled.' : ''));},
dismissNotif: (R, w, id) => {const a = w.notifs.items, i = a.findIndex(x => x.id === id), n = a[i]; if (!n) return false; NF(w, {items: a.filter(x => x !== n), sel: w.notifs.sel === id ? null : w.notifs.sel}); return pushUndo(R, w, 'Dismiss Notification', w => {if (!w.notifs.items.some(x => x.id === id)) NF(w, {items: insert(w.notifs.items, i, n)});}, 'notifs', 'Notification dismissed.');},
lose: (R, w) => {const c = w.conn, t = w.tick; if (!c.up) return false; w.conn = {...c, up: false, lostAt: clock(t), lostTick: t, restoredAt: null, restoredTick: null, tries: w.prefs.autoReconnect === false ? 0 : 1, back: null, nid: w.prefs.nConnection === false ? null : notify(w, {kind: 'conn', cLost: t, title: 'Connection lost', body: 'Prices are frozen since ' + clock(t) + '. Working orders stay live at IBKR.', todo: w.prefs.autoReconnect === false ? 'Reconnect automatically is off: choose Reconnect Now.' : 'Keel keeps trying to reconnect.'})}; return true;},
reconnect: (R, w) => {
const c = w.conn, t = w.tick, secs = round(t * 1.5) - round(c.lostTick * 1.5);
if (c.up) return false;
if (c.refused) {w.conn = {...c, tries: c.tries + 1, triedAt: clock(t), triedTick: t}; return true;}
w.conn = {...c, up: true, restoredAt: clock(t), restoredTick: t, tries: 0};
w.conn = {...w.conn, back: {downFor: mmss(secs), bars: Math.ceil(secs / 60), fills: engine(w)}};
NF(w, {items: w.notifs.items.map(x => (x.id === c.nid ? {...x, cRestored: t, cSecs: secs, title: 'Connection lost for ' + mmss(secs), body: 'Back since ' + clock(t) + '.', todo: ''} : x))});
return true;
},
viewOnly: (R, w, on) => {const c = w.conn, v = on == null ? !c.viewOnly : !!on; return v !== c.viewOnly && ((w.conn = {...c, viewOnly: v, back: null}), true);},
// time
replay: (R, w, day, minute) => {
const d = tday(fin(day) == null ? -1 : min(0, round(day)), -1), rp = w.replay;
if (d == null) return false;
const m = max(-240, min(1200, fin(minute) != null ? round(minute) : d ? KD.dayInfo(d).closeMinute || 960 : 570));
if (!d && m >= N.minute) return ACT.live(R, w);
if (rp.on && rp.day === d && rp.minute === m) return false;
w.replay = {...rp, on: true, day: d, minute: m};
if (w.review && w.review.state === 'open') endRv(R, w);
return true;
},
account: (R, w, id) => {
if (!own(ACCTS, id) || id === w.acct) return false;
const t = w.accts[id] || {}, pf = w.portfolio;
park(w); // an order that was being written stays with its account
w.accts = {...w.accts, [w.acct]: {book: w.book, stm: pf ? pf.stm : [], drafts: w.parked}};
w.acct = MODE = id; w.book = t.book || (isLive(id) ? liveBook(id) : sampleBook()); w.parked = t.drafts || {}; w.review = null; w.hs = {}; w.sel = null; w.whatIf = {...w.whatIf, on: false};
if (pf) w.portfolio = {...pf, stm: t.stm || [], tab: 'positions', impNote: '', impErr: '', histQ: '', filter: 'all', symFilter: null, cell: null, edit: null, hold: null, sort: null};
R.undo = KU.undo(); R.redo = null; syncU(R, w); shut(w, {sheet: null, alert: null, note: {}});
if (w.replay.on) w.replay = {...w.replay, on: false, day: 0, minute: N.minute};
return true;
},
// login(key): IB Gateway is signed in to another account; refuse: it is signed in to a live one while Keel works with paper accounts only
login: (R, w, key) => {
if (!own(LOGINS, key) || (key === w.signed && w.conn.up)) return false;
w.signed = key; w.conn = {...w.conn, up: true, refused: false, restoredAt: null, tries: 0, back: null};
if (LOGINS[key][0] !== w.acct) ACT.account(R, w, LOGINS[key][0]);
return true;
},
refuse: (R, w) => {if (w.conn.refused) return false; w.conn = {...w.conn, up: false, refused: true, lostAt: clock(w.tick), lostTick: w.conn.up ? w.tick : w.conn.lostTick, tries: 1, back: null, nid: null}; if (w.review) endRv(R, w); return true;},
// fileFor(account, statements): a statement that belongs to the account that is not shown
fileFor: (R, w, id, stm) => {w.accts = {...w.accts, [id]: {...(w.accts[id] || {}), stm}}; return true;},
// merge, unmerge: what the file of another Mac adds, in one step, and back
merge: (R, w, p) => {
if (p.list && LI(w, p.list[0])) setList(w, p.list[0], {syms: LI(w, p.list[0]).syms.concat([p.list[1]])});
if (p.alert) w.alerts = w.alerts.concat([{id: nextId(w, 'z'), mode: 'keel', day: -1, sym: p.alert.sym, op: 'above', px: p.alert.px, on: true, hit: null, done: false, armed: true}]);
if (p.stm && w.portfolio) {if (w.acct === 'paper') w.portfolio = {...w.portfolio, stm: [p.stm], impNote: ''}; else w.accts = {...w.accts, paper: {...w.accts.paper, stm: [p.stm]}};}
return true;
},
unmerge: (R, w, b) => {w.lists = b.lists; w.alerts = b.alerts; w.accts = b.accts; if (w.portfolio) w.portfolio = {...w.portfolio, stm: b.stm}; return true;},
live: (R, w) => w.replay.on && ((w.replay = {...w.replay, on: false, day: 0, minute: N.minute}), true),
stepDay: (R, w, dir) => {const rp = w.replay, s = Math.sign(fin(dir, 0)), d = s ? tday((rp.on ? rp.day : 0) + s, s) : null; return d == null ? false : d ? ACT.replay(R, w, d, rp.on ? rp.minute : undefined) : ACT.live(R, w);},
whatIf: (R, w, p) => {if (isLive(w.acct)) return tell(w, 'orders', 'The prototype draws What If for the paper account only.', 'warn'), false; const o = isObj(p) ? p : {on: !w.whatIf.on}, n = {...w.whatIf}; if (o.on != null) n.on = !!o.on; ['move', 'iv', 'days'].forEach(k => {if (fin(o[k]) != null) n[k] = o[k];}); w.whatIf = n; return true;},
answer: (R, w, i) => {const a = w.ui.alert, b = a && Number.isInteger(i) && a.buttons[i], g = gate(w); if (!b) return false; U(w, {alert: null}); if (b.act) {if (!g.ok) return deny(w, g.why); DO[b.act[0]](w, b.act[1]);} else if (b.run) b.run(!!(a.suppress && a.suppress.on)); return true;},
// app
pref: (R, w, key, value) => {
const old = okKey(key) && own(w.prefs, key) ? w.prefs[key] : null;
if (!okKey(key) || !sane(value) || old === value || (old != null && typeof old !== typeof value) || (key === 'theme' && !['auto', 'light', 'dark'].includes(value)) || (key === 'glass' && !['default', 'clear', 'tinted'].includes(value))) return false;
setPref(w, key, value);
return !(own(KG.settingsDefaults(), key) || own(LINK, key) || key === 'timeZone' || key === 'timeFormat') || pushUndo(R, w, 'Setting Change', w => setPref(w, key, old));
},
notify: (R, w, n) => !!notify(w, n), hear: (R, w, s) => {speak(w, s); return true;}, unnotify: (R, w, go) => {NF(w, {items: w.notifs.items.filter(n => n.go !== go)}); return true;}, // part about
reopened: (R, w) => {w.draft = null; w.parked = {}; w.review = null; shut(w, {sheet: null, alert: null, aux: null}); NF(w, {items: w.notifs.items.filter(n => n.go !== 'about')}); return true;},
settings: (R, w, pane, focus) => {const p = txt(pane) || (w.settings && w.settings.pane) || 'general'; if (w.settings) w.settings = {...w.settings, pane: p}; return ACT.aux(R, w, 'settings', {pane: p, focus: txt(focus)});},
lock: (R, w) => {const d0 = R.live && DOC.activeElement, pf = R.downFocus; R.downFocus = null; if (w.lock.on) return false;
// locked from the toolbar button or the Keel menu: the press moved the focus (to the button, or away), so the focus from before the press is the one to give back
const d = d0 && (d0 === DOC.body || (d0.closest && d0.closest('[data-k="tb-lock"]'))) ? (pf && pf !== DOC.body && pf.isConnected ? pf : null) : d0;
w.lock = {...w.lock, on: true, held: w.ui.alert, at: Date.now()}; shut(w, {alert: null}); R.lockFocus = d && d !== DOC.body ? {el: d, k: d.getAttribute ? d.getAttribute('data-k') : null} : null; if (d0 && d0.blur) d0.blur(); return true;},
unlock: (R, w) => w.lock.on && (U(w, {menu: null, alert: w.lock.held}), (w.lock = {...w.lock, on: false, held: null}), refocus(R), true),
undo: (R, w, id) => {
const l = R.undo.list(), it = id == null ? l[l.length - 1] : l.find(x => x.id === id), m = w.ui.note;
if (!it) return false;
R.undo.drop(it.id); it.undo(w); R.redo = it.call ? it : null;
for (const k in m) if (m[k].undo && m[k].undo.id === it.id) setNote(w, k, null);
return syncU(R, w);
},
redo: (R, w) => {
const c = R.redo && R.redo.call;
if (!c) return false;
R.redo = null; R.call = c; R.redoing = true;
try {return ACT[c[0]](R, w, c[1], c[2], c[3]) !== false;} finally {R.redoing = false; syncU(R, w);}
},
twPrice: (R, w, mode) => {
if (!['live', 'none', 'olderTime', 'olderNoTime', 'delayed', 'flap'].includes(mode)) return false;
const prev = w.prefs.twPrice || 'live';
if (mode === 'flap') {
w.prefs = {...w.prefs, twPrice: 'flap'};
w.twFlap = prev !== 'none';
const step = () => tx(R, w2 => {if (w2.prefs.twPrice !== 'flap') return; w2.twFlap = !w2.twFlap; after(R, 'ka.flap', 800, step);});
after(R, 'ka.flap', 800, step);
return true;
}
after(R, 'ka.flap');
if (prev === mode && !w.twFlap) return false;
w.prefs = {...w.prefs, twPrice: mode};
w.twFlap = false;
return true;
},
holdOpt: (R, w, on) => {
const next = on == null ? !w.prefs.holdOpt : !!on;
if (next === !!w.prefs.holdOpt) return false;
w.prefs = {...w.prefs, holdOpt: next};
if (!next) {
const s0 = simOpt();
if (w.review && w.review.positionId === s0.id) endRv(R, w);
if (w.draft && w.draft.opt && optKey(w.draft.sym, w.draft.opt) === optKey(s0.sym, s0)) w.draft = null;
if (w.sel && w.sel.kind === 'position' && w.sel.id === s0.id) w.sel = {kind: 'position', id: s0.sym};
}
return true;
},
reset: (R, w) => {MODE = 'paper'; R.timers.forEach(t => {if (t.h != null) clearTimeout(t.h);}); R.timers.clear(); R.undo = KU.undo(); R.redo = null; R.clock = R.tok = 0; R.memo.clear(); R.qc.clear(); Object.assign(w, init(R.base), w.lock.on ? {lock: w.lock} : null); syncTime(w.prefs); return true;},
};

// -- selectors (memoised)
// badge(id): {account, mode, text, cls (its tag: amber or red), under (what stands beside the tag in an order)}
const badge = id => {const a = ACCTS[id || MODE]; return {account: a.id, mode: a.mode, text: (a.id + ' ' + a.mode).trim(), cls: 'tag' + ({PAPER: ' warn', LIVE: ' err'}[a.mode] || ''), under: 'Account ' + a.id};};
// session(A): {key, label, text, replay}
const session = A => {const R = A._r, rp = S(R).replay; return memo(R, 'ses', [rp.on && rp, F.timeKey()], () => {const c = rp.on ? cal(rp) : [0, N.minute], s = KD.sessionInfo(c[1], c[0]); return {key: s.key, label: s.label, text: s.text.replace(/^Regular,/, 'Regular hours,') + ' ' + F.tzName(), replay: rp.on ? 'Replaying ' + KD.dayInfo(rp.day).label : ''};});};
// orderView(A, order): the words for an order
const orderView = (A, o) => {
const R = A._r, st = S(R), g = gates(R).trade;
return memo(R, 'ov:' + o.id, [o, qdep(st), g, F.timeKey()], () => {
const d = desc(o, qtick(st)), rest = o.qty - o.filled, rej = o.status === 'Inactive', dead = !LIVE[o.status], p = o.pending, got = o.filled && rest > 0 ? f0(o.filled) + (dead ? ' of ' : ' / ') + f0(o.qty) : '';
const state = rej ? 'Rejected' : o.cancelling ? 'Cancelling' : o.held ? 'Held at IB' : dead ? (KD.ORDER_STATES[o.status] || {}).label || o.status : got ? 'Partial ' + got : o.status === 'PendingSubmit' ? 'Sending' : d.state;
const no = !g.ok ? g.why : dead ? 'This order is no longer working.' : o.cancelling ? MAYFILL : o.source === 'other' ? OTHER : o.held ? 'Held at IBKR until its entry order fills. Cancel the entry order to cancel it.' : '';
return {...d, placed: F.placed(o.day, o.minute), state, stateNote: rej ? 'Rejected by IBKR: ' + (o.reject || 'IBKR gave no reason') + '.' : o.cancelling ? MAYFILL : dead && got ? got + ' filled' : state !== d.state ? state : dead || openNow(o) ? d.stateNote : KD.hoursStatus(o.hours, o.tif),
chip: (((KD.ORDER_MENU || []).find(e => e.id === (KD.entryOf ? KD.entryOf(o.type, o.tif) : o.type)) || {}).chip || o.type) + ((cp => (cp == null ? '' : ' ' + fx(cp)))(/^(MIDPRICE|REL|SNAP)/.test(o.type) ? null : o.type === 'MIT' ? o.stop : o.px)), /* the chip's price: the limit, the stop or the trigger */ lineLabel: d.title + (o.words ? '' : ' × ' + f0(rest)), pendingText: p ? '→ ' + (p.px || p.stop ? fx(p.px || p.stop) : p.qty ? '× ' + f0(p.qty) : 'changed') + ' · Modify…' : '',
can: {modify: !no && !o.words, cancel: !no}, why: no || (o.words ? 'Cancel it and place a new one to change it.' : '')};
});
};
// orders(A, sym): working and rejected orders
const orders = (A, sym) => {
const R = A._r, st = S(R), rp = st.replay;
if (!known(rp)) return EMPTY;
const all = memo(R, 'ord', [st.book.orders, qdep(st), gates(R).trade, F.timeKey()], () => st.book.orders.filter(o => LIVE[o.status] || o.status === 'Inactive').filter(asOf(rp)).map(o => ({...o, ...orderView(A, o)})));
return sym == null ? all : memo(R, 'ord:' + sym, [all], () => all.filter(o => o.sym === sym));
};
const NOPOS = {adj: 0, rows: EMPTY};
const posSt = A => {
const R = A._r, st = S(R), rp = st.replay, tk = qtick(st), b = st.book, os = rp.on ? EMPTY : orders(A);
if (!known(rp)) return NOPOS;
if (rp.on) return memo(R, 'pos', [rp], () => {
const c = cal(rp), nl = KD.accountAt(c[0], c[1]).netLiq;
return {adj: 0, rows: KD.positionsAt(c[0], c[1]).map(p => {const q = pastQ(p.sym, rp.day, rp.minute), I = KD.SY[p.sym]; return {name: p.longLabel || I.name, label: p.label || p.sym, underlyingLast: q.last, chgPct: p.kind === 'OPT' ? null : q.chgPct, beta: I.beta, betaWeightedDelta: null, ...p, orders: EMPTY, pctNetLiq: r2((p.marketValue / nl) * 100)};})};
});
return memo(R, 'pos', [tk, b.fills, os, !!st.prefs.holdOpt], () => {
const live = isLive(st.acct), L = ledger(b.fills), a = KD.account(tk), nl = live ? ACCTS[st.acct].cash + L.cash + Object.keys(L.pos).reduce((s, id) => s + (L.pos[id].opt ? 0 : L.pos[id].qty * KD.quote(L.pos[id].sym, tk).last), 0) : a.netLiq + a.dayPnl - KD.ACCOUNT.dayPnl, spy = KD.quote('SPY', tk).last, rows = [], seen = {};
let adj = 0;
const add = (id, r) => {
const h = L.pos[id], mine = os.filter(o => (o.posId || o.sym) === id);
if (!h.t) return void rows.push({...r, orders: mine});
const I = KD.SY[h.sym], q = KD.quote(h.sym, tk), p = !r && h.opt, c = p && ((KD.chain(h.sym, p.expiryId, tk).rows.find(x => x.strike === p.strike) || {})[p.right === 'C' ? 'call' : 'put'] || {mid: h.avg, delta: 0, gamma: 0, theta: 0, vega: 0}); // marked from the chain
const last = r ? r.last : c ? c.mid : q.last, d = (h.ds * last - h.dc) * h.mult, un = (last - h.avg) * h.qty * h.mult, mv = r2(h.qty * last * h.mult);
adj += d;
if (h.qty) rows.push({...(r || (c ? {id, sym: h.sym, kind: 'OPT', mult: 100, ...p, name: p.longLabel, mark: last, delta: c.delta, gamma: c.gamma, theta: c.theta, vega: c.vega, underlyingLast: q.last, chgPct: null, beta: I.beta} : {id, sym: h.sym, kind: 'STK', mult: 1, name: I.name, label: h.sym, underlyingLast: last, chgPct: q.chgPct, beta: I.beta})), qty: h.qty, avg: h.avg, last, marketValue: mv, dayPnl: r2((r ? r.dayPnl : 0) + d), unrealized: r2(un), unrealizedPct: r2((un / abs(h.avg * h.qty * h.mult)) * 100),
betaWeightedDelta: round((r && r.qty ? (r.betaWeightedDelta * h.qty) / r.qty : (h.qty * (c ? c.delta * 100 : 1) * q.last * I.beta) / spy) * 10) / 10, orders: mine, pctNetLiq: r2((mv / nl) * 100)});
};
if (!live) KD.positionRows(tk).forEach(r => {seen[r.id] = 1; add(r.id, r);});
if (st.prefs.holdOpt) {
const s = simOpt(), oq = optQ(s.sym, s, tk), q = KD.quote(s.sym, tk), I = KD.SY[s.sym], last = oq ? oq.mid : s.avg, fh = L.pos[s.id], qty = 2 + (fh ? fh.qty : 0);
seen[s.id] = 1;
if (qty) {
const avg = fh && fh.t && qty > 0 && fh.qty > 0 ? r4((s.avg * 2 + fh.avg * fh.qty) / qty) : s.avg, mv = r2(qty * last * 100), un = r2((last - avg) * qty * 100), day = r2((last - s.avg) * 2 * 100 + (fh ? (fh.ds * last - fh.dc) * 100 : 0));
rows.push({id: s.id, sym: s.sym, kind: 'OPT', qty, avg, mult: 100, mark: last, prevClose: s.avg, last, underlyingLast: q.last, chgPct: null, right: s.right, strike: s.strike, expiryId: s.expiryId, expiry: s.expiry, dte: s.dte,
delta: oq ? oq.delta : 0.5, gamma: oq ? oq.gamma : 0.04, theta: oq ? oq.theta : -0.3, vega: oq ? oq.vega : 0.12, label: s.label, longLabel: s.longLabel, name: s.longLabel,
marketValue: mv, dayPnl: day, unrealized: un, unrealizedPct: r2((un / abs(avg * qty * 100)) * 100), beta: I.beta, betaWeightedDelta: round((qty * (oq ? oq.delta : 0.5) * 100 * q.last * I.beta) / spy * 10) / 10,
orders: os.filter(o => (o.posId || o.sym) === s.id), pctNetLiq: nl ? r2((mv / nl) * 100) : 0});
}
}
for (const id in L.pos) if (!seen[id]) add(id, null);
return {rows, adj: r2(adj)};
});
};
// positions(A): with this session's fills
const positions = A => posSt(A).rows;
// account(A): with this session's fills
const account = A => {
const R = A._r, st = S(R), rp = st.replay, P = posSt(A), wi = st.whatIf, k = KD.ACCOUNT;
return memo(R, 'acct', [P, wi, F.timeKey()], () => {
const L = ledger(st.book.fills), T = KD.totals(P.rows), c = cal(rp), h = rp.on && known(rp) && KD.accountAt(c[0], c[1]), a = KD.account(qtick(st)), o = {};
if (!known(rp)) {for (const key in k) o[key] = null; return {...o, id: k.id, mode: k.mode, currency: k.currency, asOf: F.hmIn(c[0], c[1]), replay: true, known: false, whatIf: null};}
if (h) {for (const key in k) o[key] = null; return {...o, id: k.id, mode: k.mode, currency: k.currency, netLiq: h.netLiq, dayPnl: h.dayPnl, realized: h.realized, unrealized: T.unrealized, stockValue: T.stockValue, optionValue: T.optionValue, asOf: F.hmIn(c[0], c[1]), replay: true, whatIf: null};}
if (isLive(st.acct)) {
const LIVE_A = ACCTS[st.acct];
const sv = r2(T.stockValue), ov = r2(T.optionValue || 0), cash = r2(LIVE_A.cash + L.cash), nl = r2(cash + sv + ov), im = r2(sv * 0.5 + abs(ov)), mm = r2(sv * 0.25 + abs(ov)), xl = r2(nl - mm);
return {...a, id: LIVE_A.id, mode: LIVE_A.mode, netLiq: nl, dayPnl: r2(P.rows.reduce((s, r) => s + (r.dayPnl || 0), 0)), unrealized: r2(T.unrealized), realized: r2(L.realized), cash, stockValue: sv, optionValue: ov, initMargin: im, maintMargin: mm, excessLiquidity: xl, availableFunds: r2(nl - im), buyingPower: r2(4 * (nl - im)), equityWithLoan: nl, leverage: r2((sv + abs(ov)) / nl), cushion: r2(xl / nl), sma: r2(nl - im), accruedDividends: 6.4, accruedInterest: 0,
lookAhead: {...a.lookAhead, initMargin: im, maintMargin: mm, excessLiquidity: xl, availableFunds: r2(nl - im)}, postExpiration: {...a.postExpiration, margin: mm, excess: xl}, replay: false, whatIf: null};
}
const netLiq = r2(a.netLiq - L.comm), stockValue = r2(a.stockValue + L.stk), optionValue = r2(a.optionValue + L.opt), xl = r2(a.excessLiquidity - L.mm - L.comm);
return {...a, ...(L.n ? {netLiq, dayPnl: r2(a.dayPnl + P.adj), unrealized: T.unrealized, realized: r2(a.realized + L.realized), cash: r2(a.cash + L.cash), stockValue, optionValue, initMargin: r2(a.initMargin + L.im), maintMargin: r2(a.maintMargin + L.mm), excessLiquidity: xl, availableFunds: r2(a.availableFunds - L.im - L.comm), buyingPower: r2(a.buyingPower - 4 * L.im), equityWithLoan: r2(a.equityWithLoan - L.comm), leverage: r2((stockValue + abs(optionValue)) / netLiq), cushion: r2(xl / netLiq), asOf: F.hmIn(0, N.minute, {refDay: 0}), asOfMinute: N.minute} : null),
replay: false, whatIf: wi.on ? KD.stress(wi.move, {iv: wi.iv, days: wi.days}) : null};
});
};
const byDay = (A, key, today) => {
const R = A._r, rp = S(R).replay;
return memo(R, key, [today, rp.on && rp], () => [0].map(d => {
const s = KD.SOURCES.ib;
return {day: d, label: F.dayLabel(d), source: 'ib', sourceLabel: s.label, sourceNote: s.note, rows: today.filter(f => f.fresh).reverse().concat(today.filter(f => !f.fresh)).filter(f => f.day === 0).filter(asOf(rp))};
}).filter(g => g.rows.length));
};
// fills(A): today's, newest first, as one group (or none): from midnight ET on, as IB gives them
const fills = A => byDay(A, 'fills', S(A._r).book.fills);
// cancelled(A): the same for cancelled orders
const cancelled = A => byDay(A, 'canc', S(A._r).book.cancelled);
// events(A, day): the timeline of a trade date. Of an earlier day only the news and Keel's own notes are left: IB does not give its orders and fills any more
// except the trades of an imported statement, which stand in History
const events = (A, day) => {
const H = PARTS.portfolio && PARTS.portfolio.history ? PARTS.portfolio.history(A) : null, own = (H && H.byDay[day]) || EMPTY;
return memo(A._r, 'ev:' + day, [day, own, S(A._r).acct], () => (KD.events(day) || []).filter(e => !isLive(S(A._r).acct) || !/^(fill|cancel|order|reject|opt)$/.test(e.kind)).filter(e => e.day === 0 || !(/^(fill|cancel)$/.test(e.kind) || (e.kind === 'order' && /^Placed/.test(e.text))))
.concat(day === 0 ? [] : own.filter(r => !r.end).map(r => ({day: r.day, minute: r.minute, kind: 'fill', sym: r.und, text: (r.side === 'BOT' ? 'Bought ' : 'Sold ') + r.qty + ' ' + r.sym + ' @ ' + F.n(r.px, 2), ref: r.id})))
.sort((a, b) => a.day * 1440 + a.minute - b.day * 1440 - b.minute));
};
// lists(A): the lists with their rows
const lists = A => {
const R = A._r, st = S(R), P = posSt(A);
return memo(R, 'lists', [st.lists, st.alerts, st.parked, P, qdep(st)], () => {
const held = P.rows.map(r => r.sym), al = st.alerts.filter(a => a.on).map(a => a.sym), auto = {held, alerts: al, all: st.lists.items.filter(l => !l.auto && !l.scanner).flatMap(l => l.syms).concat(held)}; // All: every symbol of the user's lists, and what is held
return st.lists.items.map(l => {const mem = own(auto, l.id) && l.auto ? auto[l.id].filter((s, i, a) => a.indexOf(s) === i) : l.syms, syms = l.auto ? inOrder(mem, l.order || l.syms) : mem; return {...l, syms, sel: l.id === st.lists.sel, hidden: st.lists.hidden.includes(l.id), rows: syms.map(sym => ({sym, name: KD.SY[sym].name, q: quote(R, sym), held: held.includes(sym), alert: al.includes(sym), parked: own(st.parked, sym)}))};});
});
};
// alerts(A): the alerts with their distance
// each also gets its sentence (text), Repeat (repeat), state ('Watching', 'Sounded 1:53 PM, off'), and whether the mock sounds it (sounds); px is null for a kind without a price level
const REP = {off: 'Only Once', day: 'Once a Day', every: 'Every Time'};
const alerts = A => {const R = A._r, st = S(R); return memo(R, 'alerts', [st.alerts, qdep(st), F.timeKey()], () => st.alerts.map(a => {
const q = quote(R, a.sym), lv = a.px != null && a.px > 0, d = lv ? r2((a.px / q.last - 1) * 100) : null, rule = a.rule || 'off';
const text = a.kind === 'time' && a.atMin != null ? `${a.sym} at ${F.hmIn(a.atDay || 0, a.atMin, {tz: true})}` : (a.text || a.sym + (a.op === 'above' ? ' rises above ' : ' falls below ') + fx(a.px));
const hitAt = a.hitMin != null ? F.hmIn(0, a.hitMin, {refDay: 0}) : (a.hitAt || 'today');
const made = a.madeMin != null ? F.hmIn(0, a.madeMin, {refDay: 0}) : a.made;
const state = a.hit != null ? 'Sounded ' + hitAt + (rule === 'off' ? ', off' : rule === 'day' ? ', again next trading day' : a.on ? ', watching' : ', off') : a.on ? 'Watching' : 'Off';
return {...a, op: lv ? a.op : text.replace(/^\S+ /, ''), name: KD.SY[a.sym].name, last: q.last, distancePct: d, text, rule, repeat: REP[rule], note: a.note || '', state, hitAt, made, sounds: !!alertTest(a), level: lv,
distanceText: !a.on ? (a.hit != null ? 'Triggered' : 'Off') : lv ? fx(abs(d), 1) + '% ' + (d < 0 ? 'below' : 'above') + ' the market' : 'Watching'};}));};
// notifs(A): {items, unread, needsAction, urgent}
const notifs = A => {const R = A._r, st = S(R), rp = st.replay; return memo(R, 'notifs', [st.notifs.items, rp.on && rp, st.conn.up, st.acct, F.timeKey()], () => {const items = st.notifs.items.filter(asOf(rp)).filter(n => !/^(fill|order|reject|opt|margin)$/.test(n.kind) || (n.acct ? n.acct === st.acct : !isLive(st.acct))).map(n => {
const x = st.acct === 'demo' && !n.acct && (n.facts || []).some(f => f[0] === 'Account') ? {...n, facts: n.facts.map(f => (f[0] === 'Account' ? ['Account', 'Demo'] : f))} : n;
return x.cRestored != null ? {...x, body: 'Back since ' + clock(x.cRestored) + '.'} : x.cLost != null ? {...x, body: 'Prices are frozen since ' + clock(x.cLost) + '. Working orders stay live at IBKR.'} : x;
}); return {items, unread: items.filter(n => n.unread).length, needsAction: items.filter(n => n.needsAction).length, urgent: !st.conn.up};});};
// tkOf(draft, tick, noLive): KD.ticket of a stock draft; an option draft's figures from its contract (KD.optionQuote, KD.orderLevels, KD.orderCheck with kind OPT)
const OPT_FP = 'Enter a quantity of at least one contract.', LIVE_PROB = /\b(above|below) the market \(|smaller than the last price \(/;
const tkOf = (d, tk, noLive) => {
if (!d.opt) {
const t = KD.ticket({...d, trail: /^TRAIL/.test(d.type) ? d.trail : null, close: !!d.closes}, tk);
if (!noLive) return t;
const fp = (t.fieldProblems || []).filter(x => !LIVE_PROB.test(x.text)), probs = (t.problems || []).filter(p => !LIVE_PROB.test(p));
return {...t, fieldProblems: fp, problems: probs, valid: !probs.length};
}
const oq = optQ(d.sym, d.opt, tk), LV = KD.orderLevels({...d, trail: /^TRAIL/.test(d.type) ? d.trail : null}, tk), n = floor(num(d.qty) || 0), px = LV.ref || 0, notional = r2(n * px * 100);
const fp = (LV.fieldProblems || []).filter(x => x.field !== 'sym' && (!noLive || !LIVE_PROB.test(x.text))).concat(n >= 1 ? [] : [{field: 'qty', text: OPT_FP}]), chk = KD.orderCheck({...d, kind: 'OPT', bracket: false});
const problems = fp.map(x => x.text).concat(chk.problems.map(x => x.text)), a = KD.ACCOUNT;
return {price: r2(px), shares: n, notional, pctNetLiq: r2((notional / a.netLiq) * 100), levels: LV, fieldProblems: fp, problems, warnings: [], stop: null, target: null, riskUsd: null, rewardUsd: null, rMultiple: null, estCommission: r2(max(1, 0.65 * n)), buyingPowerAfter: r2(a.buyingPower - (d.side === 'BUY' ? notional : 0)), oq, valid: !problems.length};
};
const optTk = (R, st, d, tk, g, noLive) => {
const t = tkOf(d, tk, noLive), L = ledger(st.book.fills), R0 = optRec(d.sym, d.opt), h = L.pos[R0.posId], q0 = heldQtyOf(st, R0.posId), avg0 = h ? h.avg : (st.prefs.holdOpt && R0.posId === SIM_OPT_ID ? simOpt().avg : 0), s = d.side === 'BUY' ? t.shares : -t.shares, q1 = q0 + s, hc = KD.orderCheck({...d, kind: 'OPT', bracket: false});
const o = orderOf(d, t), mw = (KD.reviewWarnings({...o, qTick: tk}) || []).filter(x => !x.mustTick && /^W\d/.test(x.id) && (!noLive || (x.id !== 'W4' && x.id !== 'W8'))).map(x => ({text: x.text, level: 'warn'}));
const blocks = t.fieldProblems.map(x => x.text).concat(t.problems.filter(p => !t.fieldProblems.some(x => x.text === p)));
return {...t, warnings: mw, held: q0, positionAfter: {qty: q1, avg: !q1 ? 0 : !q0 || q0 > 0 === s > 0 ? r4((avg0 * abs(q0) + t.price * abs(s)) / (abs(q0) + abs(s))) : abs(s) > abs(q0) ? t.price : avg0}, short: q1 < 0 && d.side === 'SELL',
hoursCheck: hc, inert: hc.inert, blocks, estimate: '', canReview: {ok: g.ok && !blocks.length, why: g.ok ? blocks[0] || '' : g.why}, sentence: blocks.length ? '' : desc(o, tk, noLive).sentence};
};
// ticketOf(A): KD.ticket of the draft, or null
const sampleTicket = A => {
const R = A._r, st = S(R), d = st.draft, g = gates(R).trade, tk = qtick(st), ps = d ? twPrice(st, d.sym, d.opt) : null, noLive = !!ps && !ps.showQuote;
return !d ? null : memo(R, 'tkt', [d, tk, st.book.fills, g, F.timeKey(), ps.state, !!st.prefs.holdOpt], () => {
if (d.opt) return optTk(R, st, d, tk, g, noLive);
const t = tkOf(d, tk, noLive), hc = KD.orderCheck ? KD.orderCheck(d) : KD.hoursCheck(d), L = ledger(st.book.fills), h = L.pos[d.sym], q0 = h ? h.qty : 0, s = d.side === 'BUY' ? t.shares : -t.shares, q1 = q0 + s;
const fp = (t.fieldProblems || []).map(x => x.text), blocks = fp.concat(t.problems.filter(p => p !== BP && !fp.includes(p) && !(fp.length && /^(Enter a |A (buy|sell) stop must sit)/.test(p)))); // a field's own words first (r13/ORDER-WINDOW-TYPES.md 2.1)
return {...t, positionAfter: {qty: q1, avg: !q1 ? 0 : !q0 ? t.price : q0 > 0 === s > 0 ? r4((h.avg * abs(q0) + t.price * abs(s)) / abs(q1)) : abs(s) > abs(q0) ? t.price : h.avg}, buyingPowerAfter: r2(t.buyingPowerAfter - 4 * L.im),
hoursCheck: hc, inert: hc.inert, blocks, estimate: blocks.length < t.problems.length ? BP : '', canReview: {ok: g.ok && !blocks.length, why: g.ok ? blocks[0] || '' : g.why}, sentence: blocks.length ? '' : desc(orderOf(d, t), tk, noLive).sentence,
warnings: (t.warnings || []).concat((KD.reviewWarnings({...orderOf(d, t), qTick: tk}) || []).filter(x => !x.mustTick && /^W\d/.test(x.id) && x.id !== 'W10' && (!noLive || (x.id !== 'W4' && x.id !== 'W8'))).map(x => ({text: x.text, level: 'warn'})))}; // the menu warnings that need no tick also stand in the form's footer (4.3); W10 stands under Trading hours
});
};
// the figures of KD belong to the paper sample; on a live account the shares of the net liquidation and the buying power are its own
const ticketOf = A => {
const t = sampleTicket(A), st = S(A._r);
if (!t || !isLive(st.acct)) return t;
const a = account(A);
return memo(A._r, 'tktLive', [t, a], () => ({...t, pctNetLiq: r2((t.notional / a.netLiq) * 100), buyingPowerAfter: r2(t.buyingPowerAfter - KD.ACCOUNT.buyingPower + 4 * (st.draft.opt ? 0 : ledger(st.book.fills).im) + a.buyingPower)}));
};

// -- parts, values, mounting
// part(name, def): register a part
const part = (name, def) => {if (okKey(name) && isObj(def)) {if (!PARTS[name]) ORDER.push(name); PARTS[name] = def;}};
// vals(A, parts, extra): the values for renderVals()
const vals = (A, parts, extra) => {
const R = A._r, st = S(R), out = {}, seen = [], want = {chrome: true, lock: st.lock.on, ...(isObj(parts) ? parts : null)};
syncTime(st.prefs);
const run = (name, opts) => {const p = PARTS[name]; if (!p || !p.vals) return NONE; seen.push(name); try {return p.vals(A, opts) || NONE;} catch (e) {console.error('KA: part ' + name + ' failed', e); return NONE;}};
ORDER.forEach(n => {out[n] = NONE;});
for (const k in want) {const o = want[k]; out[k] = o ? run(isObj(o) && o.part ? o.part : k, isObj(o) ? o : {}) : NONE;}
// lock round 6 (from kit/app-snap/peek-l6-stock): is-locked = the redacted window (part redact), is-opening = the unlock wave (lock.phase 'out')
out.app = memo(R, 'app', [st.prefs, light(R), st.lock.on, st.lock.phase, F.timeKey()], () => ({rootCls: KG.rootClass({...st.prefs, light: light(R)}) + (F.isNY() ? '' : ' tz-w' + (F.tzName().length > 4 ? ' tz-l' : '')) + (st.lock.on ? ' cr-locked is-locked' + (st.lock.phase === 'out' ? ' is-opening' : '') : ''), poke: R.poke, over: R.over, out: R.out, noCtx: R.noCtx, locked: st.lock.on}));
R.seen = seen;
return extra ? {...out, ...extra} : out;
};
// step(A, n): n price ticks
const step = (A, n) => {for (let i = 0; i < (n || 1); i++) tx(A._r, w => {const c = w.conn, t = c.up ? 0 : w.prefs.autoReconnect === false ? c.tries : 1 + floor((w.tick + 1 - c.lostTick) / 2); w.tick += 1; if (t !== c.tries) w.conn = {...c, tries: t};});};
// mount(cmp, hooks): listeners and the ticker
const mount = (cmp, hooks) => {
const R = rt(cmp), A = R.A;
R.hooks = isObj(hooks) ? hooks : {}; ACTIVE = R;
R.onKey = e => {if (ACTIVE === R) {R.downFocus = null; K.key(A, e);}};
// .clr, the cross in a search field: the cursor stays in the field, and the field hears of it as of typing
R.onClr = e => {
const x = e.target && e.target.closest && e.target.closest('.clr'), f = x && x.parentNode.querySelector('input'), root = rootOf(R);
if (!f || !root || !root.contains(x)) return;
e.preventDefault();
if (e.type !== 'click') return;
Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(f, '');
f.dispatchEvent(new Event('input', {bubbles: true})); f.focus();
};
R.onDown = e => { // not a press on the popover's own anchor
const u = S(R).ui, t = e.target, ov = t && t.closest && t.closest('[data-ov]'), kind = ov ? ov.getAttribute('data-ov') : '', root = rootOf(R), el = R.popEl;
if (root && root.contains(t)) ACTIVE = R;
if (ACTIVE !== R) return;
R.downFocus = t && t.closest && (kind === 'menu' || t.closest('[data-k="tb-lock"]')) ? DOC.activeElement : null; // the focus before a press on a menu entry or the toolbar's Lock button (the lock gives it back)
R.down(e);
if (u.menu || u.ctx) {if (kind !== 'menu') tx(R, w => U(w, {menu: null, ctx: null}));} else if (u.pop && kind !== 'pop' && !(el && el.contains && el.contains(t))) A.do.close('pop');
};
if (!DOC || R.live) return A;
R.live = true;
DOC.addEventListener('keydown', R.onKey);
DOC.addEventListener('pointerdown', R.onDown, true);
DOC.addEventListener('mousedown', R.onClr);
DOC.addEventListener('click', R.onClr);
R.ticker = KU.ticker(() => {if (!S(R).prefs.hold) step(A, 1);}, {every: 1500, idle: 30000});
return A;
};
// unmount(cmp): removes them
const unmount = cmp => {
const R = RT.get(cmp);
if (!R) return;
if (R.live) {DOC.removeEventListener('keydown', R.onKey); DOC.removeEventListener('pointerdown', R.onDown, true); DOC.removeEventListener('mousedown', R.onClr); DOC.removeEventListener('click', R.onClr); R.ticker.stop();}
R.timers.forEach(t => {if (t.h != null) clearTimeout(t.h);}); R.timers.clear();
R.live = false; R.ticker = null;
if (ACTIVE === R) ACTIVE = null;
};
// engine(A): run the engine once
const K = {accts: ACCTS, logins: LOGINS, acctName, clock, twPrice, VERSION: 1, NONE, init, app, vals, part, parts: PARTS, order: ORDER, mount, unmount, step, advance, engine: A => tx(A._r, () => 0), positions, account, orders, fills, cancelled, events, known: A => known(S(A._r).replay), lists, alerts, notifs, session, badge, orderView, ticketOf,
_: {S, tx, U, shut, ask, memo, own, isObj, sane, fin, txt, okKey, gate, light, rootOf, LIVE, ACT, setNote, tell, pushUndo}};
return K;
})();
/* KEEL-APP-CORE:END */
