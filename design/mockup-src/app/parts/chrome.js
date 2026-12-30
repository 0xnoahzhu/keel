/* Keel app kit, part "chrome": menu bar, menus, context menu, alert, help tags, connection banner, note row.
   It also holds the half of KA that did not fit core.js: KA.menuState, menus, command, key, esc, place, note, and the overlay actions (A.do.menu, ctx, pop, sheet, alert, aux, close, tip, note).
   Every build loads it right after core.js. Guide: kit/app/APP-KIT.md */
(() => {
const {S, tx, U, shut, ask, memo, own, isObj, sane, fin, txt, okKey, gate, rootOf, light, LIVE, ACT, setNote, pushUndo} = KA._;
const PARTS = KA.parts, ORDER = KA.order, N = KD.NOW, OFF = {on: false, sub: {on: false}};

// -- routing
// KA.menuState(A): the flags KG.menus reads
const menuState = A => {const st = A.st, p = st.prefs, n = st.nav, x = st.ui.aux; return {...p, page: n.page, sym: n.sym, replay: st.replay.on, connected: st.conn.up, strip: p.stripShow, light: light(A._r), undoLabel: (st.undo.last || {}).label || '', redoLabel: (st.undo.redo || {}).label || '', hasPosition: !!menuPos(A), hasOrders: st.book.orders.some(o => LIVE[o.status] && !o.cancelling), locked: st.lock.on, fullScreen: false, popout: !!x && /popout/.test(x.id)};};
const FREE = /^(lock|about|keelWin|appearance|themeAuto|themeLight|themeDark|switchTheme|cut|copy|paste|selectAll|login(\..+)?|cards(\..+)?|twPrice(\..+)?|connection)$/, GATED = /^(buy|sell|stopTarget|closePos|cancelAll)$/, NATIVE = /^(undo|redo|cut|copy|paste|selectAll)$/;
const TW_PRICES = [['live', 'Live'], ['none', 'None'], ['olderTime', 'Older, with Its Time'], ['olderNoTime', 'Older, Time Not Known'], ['delayed', 'Delayed'], ['flap', 'Comes and Goes']];
// Buy and Sell act on the selection's symbol (a symbol, a tile, a position, order or fill row), else on the page's; the menu names it
const tradeSym = A => {const st = A.st, s = st.sel, x = s && (/symbol|tile/.test(s.kind) ? {sym: s.id} : KA.positions(A).concat(st.book.orders, st.book.fills).find(z => z.id === s.id)), y = x && KD.SY[x.sym]; return y && y.tradable ? x.sym : st.nav.sym;};
// The position that the stop and Close Position… of the menu Trade act on: the one whose row is selected, else the shares held of the symbol that Buy and Sell name; null: both are dimmed
const menuPos = A => {const P = KA.positions(A), s = A.st.sel; return (s && s.kind === 'position' && P.find(r => r.id === s.id)) || P.find(r => r.id === tradeSym(A)) || null;};
// A new protective stop for all the shares of a position: good till cancelled, 2% below the bid (a short position: above the ask). One function for Trade › Add Stop… and the preview's More menu
const addStop = (A, p) => {if (!p || p.kind === 'OPT') return false; const long = p.qty > 0, q = A.q(p.sym); return A.do.ticket({sym: p.sym, side: long ? 'SELL' : 'BUY', type: 'STP', qty: Math.abs(p.qty), entry: Math.round((long ? q.bid * 0.98 : q.ask * 1.02) * 100) / 100, tif: 'GTC'});};
// KA.menus(A): KG.menus + hooks.menus(A) + four Simulate items, dimmed as the state says
const menus = A => {
const R = A._r, st = S(R);
const build = () => {
const ts = tradeSym(A), nm = st.nav.sym, lab = i => (ts !== nm && /^(buy|sell)$/.test(i.id) ? {...i, label: i.label.replace(nm, ts)} : i);
const g = gate(st), u = st.ui, busy = !!(u.sheet || u.alert), h = R.hooks.menus, ex = (h && h(A)) || {}, lk = st.lock.on;
const dim = i => (!i.id ? i : {...i, off: !!(i.off || (busy && !FREE.test(i.id)) || (!g.ok && GATED.test(i.id))), why: !g.ok && GATED.test(i.id) ? g.why : '', ...(i.sub ? {sub: i.sub.map(dim)} : null)});
return KG.menus(menuState(A), {...ex, Keel: [{id: 'checkUpdate', label: 'Check for Updates…', after: 'about'}].concat(ex.Keel || []), Simulate: [...(PARTS.about ? [{id: 'aboutNew', label: 'A Check for Updates Finds', sub: PARTS.about.menu(A), after: 'connection'}] : []), {id: 'quiet', label: 'Do Not Disturb', chk: A.st.notifications && A.st.notifications.quiet, after: 'connection'}, {id: 'viewOnly', label: 'Read-Only API (View Only)', chk: st.conn.viewOnly, after: 'connection'}, {id: 'hold', label: 'Hold Prices', chk: st.prefs.hold, after: 'viewOnly'}, {id: 'halfDay', label: 'Day That Closes Early', chk: !!(st.ticket && st.ticket.half), after: 'hold'}, {id: 'tick', label: 'Next Price Tick', after: 'halfDay'}, {id: 'noHistory', label: 'No Imported Trades', chk: !!PARTS.portfolio && !PARTS.portfolio.allTrades(A), after: 'tick'}, {id: 'twPrice', label: 'Price in the Order Window', sub: TW_PRICES.map(([k, label]) => ({id: 'twPrice.' + k, label, chk: (st.prefs.twPrice || 'live') === k})), after: 'noHistory'}, {id: 'holdOpt', label: 'Hold an Option to Exercise', chk: !!st.prefs.holdOpt, after: 'twPrice'}, ...(PARTS.login ? [{id: 'login', label: 'Signed In To', sub: PARTS.login.menu(A), after: 'connection'}] : []), ...(PARTS.cards ? [{id: 'cards', label: 'Card of Today', sub: PARTS.cards.menu(A), after: PARTS.login ? 'login' : 'connection'}] : []), {id: 'udSwap', label: 'Red Up, Green Down', chk: st.prefs.udSwap, after: 'inactive'}].concat(ex.Simulate || [])})
.map(m => (m.id === 'trade' ? {...m, items: m.items.map(i => (i.id === 'alert' ? {...i, label: 'Add Alert…', key: '⌥⌘A'} : i))} : m)) // the New Alert window (part alertwin) for any kind of alert, not only a price
.map(m => (m.id === 'file' ? {...m, items: m.items.flatMap(i => (i.id === 'export' ? [{...i, label: 'Export for Another Mac…', off: false}, {id: 'move.import', label: 'Import from Another Mac…'}] : [i]))} : m))
.map(m => (m.id === 'help' && KA.parts.problem ? {...m, items: m.items.concat([{id: 'noteProblem', label: 'Note a Problem…'}])} : m)) // one sentence into the log, with the last minutes complete
.map(m => (m.id === 'view' ? {...m, items: m.items.filter(i => i.id !== 'timeline')} : m)) // the kit's Collapse Replay Timeline: Peek has no collapsed timeline (the bar's chevron hides the lower half: Hide Details)
.map(m => (lk && m.id !== 'keel' ? {...m, items: [], off: true} : {...m, items: (lk ? m.items.filter(i => i.id === 'lock' || i.id === 'quit') : m.items).map(i => dim(lab(i)))})); // locked: Keel keeps Lock Keel and Quit, the other titles are dimmed
};
return R.w ? build() : memo(R, 'menus', [st, light(R), R.hooks], build);
};
const tg = k => A => A.do.pref(k, !A.st.prefs[k]), sp = (k, v) => A => A.do.pref(k, v), pg = p => A => A.do.go(p), ov = (kind, id, arg) => A => (kind === 'pop' ? A.do.pop(id, null, arg) : A.do[kind](id, arg));
// core's default for every command of KG.menus
const CMD = {
portfolio: pg('portfolio'), trade: A => A.do.symbol(A.st.nav.sym, {page: 'trade', view: 'chart'}), charts: pg('charts'), history: pg('history'), notifications: pg('notifications'),
sidebar: tg('sidebar'), toolbar: tg('toolbar'), vap: tg('vap'), ma: tg('ma'), hollow: tg('hollow'), onTop: tg('onTop'), reduced: tg('reduced'), contrast: tg('contrast'), borders: tg('borders'), inactive: tg('inactive'), udSwap: tg('udSwap'), strip: tg('stripShow'), motion: tg('motionOff'),
gClear: sp('glass', 'clear'), gDefault: sp('glass', 'default'), gTinted: sp('glass', 'tinted'), themeAuto: sp('theme', 'auto'), themeLight: sp('theme', 'light'), themeDark: sp('theme', 'dark'), switchTheme: A => sp('theme', A.light ? 'dark' : 'light')(A),
details: A => A.do.pref('details', A.st.prefs.details === false), // View › Hide/Show Details: the Trade page's lower half (Book, News, Facts, Activity); the board adds the menu item
buy: A => A.do.ticket({side: 'BUY', sym: tradeSym(A)}), sell: A => A.do.ticket({side: 'SELL', sym: tradeSym(A)}),
stopTarget: A => addStop(A, menuPos(A)), closePos: A => {const p = menuPos(A); return !!p && A.do.review({kind: 'close', positionId: p.id});}, cancelAll: A => A.do.askCancelAll(),
chain: A => A.do.symbol(A.st.nav.sym, {page: 'trade', view: 'options'}), book: A => A.do.symbol(A.st.nav.sym, {page: 'trade', view: 'chart'}),
whatIf: A => A.do.whatIf(), prevDay: A => A.do.stepDay(-1), nextDay: A => A.do.stepDay(1), today: A => A.do.live(),
reconnect: A => A.do.reconnect(), connection: A => (A.st.conn.up ? A.do.lose() : A.do.reconnect()), viewOnly: A => A.do.viewOnly(), reset: A => A.do.reset(), hold: tg('hold'), halfDay: A => A.put('ticket', {half: !(A.st.ticket && A.st.ticket.half)}), tick: A => KA.step(A, 1), noHistory: A => A.cmd('portfolio.noHistory'), holdOpt: A => A.do.holdOpt(), ...Object.fromEntries(TW_PRICES.map(([k]) => ['twPrice.' + k, A => A.do.twPrice(k)])),
undo: A => A.do.undo(), redo: A => A.do.redo(), lock: A => A.do.lock(), settings: (A, arg) => A.do.settings(arg), mainWin: A => A.do.close('aux'), keelWin: () => true,
about: A => PARTS.about.open(A),
search: ov('pop', 'palette'), find: ov('pop', 'palette', 'find'), addSymbol: ov('pop', 'watchlist.add'), alert: (A, arg) => (KA.parts.alertwin ? KA.parts.alertwin.open(A, arg) : A.do.pop('watchlist.alert', null, arg)), replayDay: ov('pop', 'timeline.calendar'),
newList: ov('sheet', 'watchlist.lists', 'new'), manageLists: ov('sheet', 'watchlist.lists'),  popOut: ov('aux', 'grid.popout'), shortcuts: ov('aux', 'settings.shortcuts'),
};
['cut', 'copy', 'paste', 'selectAll'].forEach(id => {CMD[id] = () => typeof document !== 'undefined' && document.execCommand(id);});
const hk = (n, k, ...a) => {try {return !!PARTS[n][k] && PARTS[n][k](...a) === true;} catch (e) {console.error('KA: part ' + n + ' ' + k + ' failed', e); return false;}}; // a part's failing hook does not stop the others
// KA.command(A, id, arg): the board's hook, each part's cmd, core's default; false when dimmed or unknown
const command = (A, id, arg) => {
const R = A._r, it = typeof id === 'string' ? KG.find(menus(A), id) : null, lk = S(R).lock.on, h = R.hooks.command;
if (typeof id !== 'string' || (it && it.off) || (lk && !it)) return false;
if (!lk) {
if (h && h(A, id, arg) === true) return true;
for (const n of ORDER) if (hk(n, 'cmd', A, id, arg)) return true;
}
return own(CMD, id) && (tx(R, () => CMD[id](A, arg)), true);
};
const seen = (R, n) => !R.seen || R.seen.includes(n);
// KA.esc(A, field): backs out exactly one level; false when nothing was open
const esc = (A, field) => {
const R = A._r, st = S(R), u = st.ui, d = A.do, al = u.alert, h = R.hooks.esc, i = al ? al.buttons.findIndex(b => b.role === 'cancel') : -1;
if (u.tip) return d.tip(null);
if (u.menu || u.ctx) return tx(R, w => U(w, {menu: null, ctx: null})), true;
if (u.pop) return d.close('pop');
if (al) return i >= 0 || al.buttons.length === 1 ? d.answer(Math.max(i, 0)) : true;
if (st.lock.on) return false;
if (u.sheet) return st.review ? d.cancelReview() || true : d.sheet(null);
if (u.aux) return d.close('aux');
if (field && field.blur) return field.blur(), true;
for (const n of ORDER) if (seen(R, n) && hk(n, 'esc', A)) return true;
return (!!h && h(A) === true) || d.unselect();
};
// KA.key(A, e): the keydown router; true when the key was used
const key = (A, e) => {
const R = A._r, st = S(R), u = st.ui, k = e.key, id = KG.match(e, menus(A)), al = u.alert, use = v => (v === true && e.preventDefault(), v === true), typing = KU.typing(e), t = e.target;
if (k !== 'Escape') R.down(e);
if (id === 'lock') return use(command(A, id));
if (u.menu || u.ctx) return use(k === 'Escape' ? esc(A) : menuKey(A, e)), true;
if (al) {const i = al.buttons.findIndex(b => b.role === 'default'); return use(k === 'Escape' ? esc(A) : k === 'Enter' || k === ' ' ? (i >= 0 && k === 'Enter' && A.do.answer(i), true) : false);}
if (st.lock.on) return !!(PARTS.lock && PARTS.lock.key) && PARTS.lock.key(A, e) === true;
if (id && !(u.pop && u.pop.id === 'palette' && !e.metaKey && !e.ctrlKey)) return typing && NATIVE.test(id) ? false : use(command(A, id) || true);
if (k === 'Escape') return use(esc(A, typing && t));
if (st.review && k === 'Enter') return A.do.confirm(), use(true);
if (u.sheet) {const p = PARTS[String(u.sheet.id).split('.')[0]], f = (p && p.key) || R.hooks.key; return !!f && use(f(A, e) === true);}
if (R.hooks.key && R.hooks.key(A, e) === true) return use(true);
for (const n of ORDER) if (n !== 'lock' && seen(R, n) && hk(n, 'key', A, e)) return use(true);
return false;
};
// KA.place(A, size, opts): where a popover of {w, h} goes (KU.place) + style, arrowCls, arrowStyle
const place = (A, size, opts) => {
const o = opts || {}, pop = A.st.ui.pop, rt = A._r && A._r.root, bw = (rt && rt.offsetWidth) || 1440, bh = (rt && rt.offsetHeight) || 900, a = o.anchor || (pop && pop.anchor) || {x: bw / 2 - size.w / 2, y: 180, w: size.w, h: 0}, p = KU.place(a, size, {tip: true, bounds: {x: 8, y: 8, w: bw - 16, h: bh - 16}, ...o}), v = p.side === 'top' || p.side === 'bottom';
if (o.tip !== false) {const mid = v ? a.x + (a.w || 0) / 2 : a.y + (a.h || 0) / 2, d = mid - ((v ? p.x : p.y) + p.arrow); if (d && Math.abs(d) < 1) {const s = Math.sign(d); if (v) p.x += s; else p.y += s; p.arrow = Math.round((mid - (v ? p.x : p.y)) * 100) / 100;}}
return {...p, style: 'left: ' + p.x + 'px; top: ' + p.y + 'px; width: ' + size.w + 'px; transform-origin: ' + p.origin, arrowCls: 'pop-arrow ' + {bottom: 'up', top: 'down', right: 'left', left: 'right'}[p.side], arrowStyle: (v ? 'left: ' + (p.arrow - 11) : 'top: ' + (p.arrow - 4.5)) + 'px'}; // the arrow is 22 x 9 and turns about its middle
};
// KA.note(A, where): the inline note of an area, for a part's values
const note = (A, where) => {
const n = KA.lineOf ? KA.lineOf(A, where) : null; // since 2026-12-24 the capsule beside the bell says it (part notice); only a sheet keeps a quiet line of its own
return !n ? OFF : memo(A._r, 'note:' + where, [n], () => ({on: true, text: n.text, cls: 'note' + (n.kind ? ' ' + n.kind : ''), err: n.kind === 'err', warn: n.kind === 'warn', canAct: !!n.act, actLabel: n.act ? n.act.label : '', act: () => {A.do.note({where}); if (n.act) n.act.run();}, dismiss: () => A.do.note({where})}));
};
// KA.press(A, e, o): press an element of a list and drag it to another place (the owner, 2026-12-22: lists and their symbols are put in order by dragging, not with menu commands).
// o = {root: selector of the container; its elements carry the class cr-it, from: the place of the pressed one, axis: 'y' or 'x', set(mv): keeps the drag {from, to, d, p} in the part's slice, null at the end, drop(to)}.
// The pressed element follows the pointer, the others make room, a long list scrolls at its ends, Esc puts everything back. Geometry is measured at the press, in board px
const press = (A, e, o) => {
if (e.button > 0 || (e.target.closest && e.target.closest('input, .btn, .sw'))) return;
const x = o.axis === 'x', root = e.currentTarget.closest(o.root), scr = (!x && root.closest('.scroll-y')) || root, rr = scr.getBoundingClientRect(), k = rr.width / scr.offsetWidth || 1, s0 = scr.scrollTop;
const b = [...root.querySelectorAll('.cr-it')].map(el => {const r = el.getBoundingClientRect(); return x ? {y: (r.left - rr.left) / k, h: r.width / k} : {y: (r.top - rr.top) / k, h: r.height / k};});
const from = o.from, a = b[from], z = b[b.length - 1];
if (!a || b.length < 2) return;
const p = Math.round(a.h + b[1].y - b[0].y - b[0].h), lo = b[0].y - a.y, hi = z.y + z.h - a.y - a.h;
let m = null, timer = 0, last = null;
const upd = () => {const d = Math.max(lo, Math.min(hi, (x ? m.dx : m.dy + scr.scrollTop - s0))); let to = from;
b.forEach((q, j) => {if (j > from && a.y + a.h + d > q.y + q.h / 2) to = j;}); if (to === from) for (let j = from - 1; j >= 0; j--) if (a.y + d < b[j].y + b[j].h / 2) to = j;
o.set(last = {from, to, d: Math.round(d), p, x});};
const edge = () => {const y = (m.e.clientY - rr.top) / k, v = y < 26 ? -1 : y > rr.height / k - 26 ? 1 : 0, t = scr.scrollTop; if (v) {scr.scrollTop = t + v * 7; if (scr.scrollTop !== t) upd();}};
A.drag(e, {threshold: 4, cursor: 'grabbing', move: q => {m = q; if (!timer && !x) timer = setInterval(edge, 16); upd();},
end: r => {clearInterval(timer); o.set(null); if (r.moved && !r.cancelled && last && last.to !== from) o.drop(last.to);}});
};
const moved = (a, from, to) => {const b = a.slice(); b.splice(to, 0, b.splice(from, 1)[0]); return b;};
const pressCls = (mv, i) => ' cr-it' + (mv && mv.from === i ? ' cr-lift' : '');
const pressSty = (mv, i) => {const y = !mv ? 0 : i === mv.from ? mv.d : i > mv.from && i <= mv.to ? -mv.p : i < mv.from && i >= mv.to ? mv.p : 0; return y ? 'transform: translate' + (mv.x ? 'X(' : 'Y(') + y + 'px)' : '';};
// KA.moveList(A, shown, from, to): of the lists in view (ids) the one at place `from` goes to place `to`; lists that are not in view keep their places. One undo step
const moveList = (A, shown, from, to) => {const q = moved(shown, from, to), all = KA.lists(A).map(l => l.id).filter(id => id !== q[to]); all.splice(to ? all.indexOf(q[to - 1]) + 1 : all.indexOf(q[1]), 0, q[to]); return A.do.listArrange(all);};
Object.assign(KA, {menuState, menuPos, addStop, menus, command, key, esc, place, note, press, pressCls, pressSty, moved, moveList});

// -- the overlay actions
const sameBox = (a, b) => a === b || (!!a && !!b && a.x === b.x && a.y === b.y && a.w === b.w && a.h === b.h);
const boxOf = (R, a) => {const t = a && (a.currentTarget || a), rt = rootOf(R); return t && t.getBoundingClientRect ? KU.box(t, rt, (rt && rt.offsetWidth) || 1440) : isObj(a) && fin(a.x) != null && fin(a.y) != null ? {x: a.x, y: a.y, w: fin(a.w, 0), h: fin(a.h, 0)} : null;};
Object.assign(ACT, {
pop: (R, w, id, anchor, arg) => {const p = w.ui.pop, a = boxOf(R, anchor), el = (anchor && (anchor.currentTarget || anchor)) || null; if (typeof id !== 'string' || (p && p.id === id && (sameBox(p.anchor, a) || (el && el === R.popEl)))) return !!p && (U(w, {pop: null}), true); if (w.lock.on) return false; R.popEl = el; U(w, {menu: null, ctx: null, tip: null, pop: {id, anchor: a, arg: sane(arg) ? arg : null}}); return true;},
sheet: (R, w, id, arg) => {
const rv = w.review;
if (typeof id !== 'string') return rv ? ACT.cancelReview(R, w) : !!w.ui.sheet && (U(w, {sheet: null}), true);
if (id === 'review' || w.lock.on || (rv && rv.state !== 'open')) return false;
if (rv) ACT.cancelReview(R, w);
shut(w, {sheet: {id, arg: sane(arg) ? arg : null}});
return true;
},
aux: (R, w, id, arg) => {if (typeof id !== 'string') return !!w.ui.aux && (U(w, {aux: null}), true); if (w.lock.on) return false; shut(w, {aux: {id, arg: sane(arg) ? arg : null}}); return true;},
close: (R, w, kind) => {
const u = w.ui;
if (kind === 'banner') return !!w.conn.back && ((w.conn = {...w.conn, back: null}), true);
if (kind === 'sheet' || kind === 'alert') return ACT[kind](R, w, null);
if (kind == null) return !!(u.menu || u.ctx || u.pop || u.tip) && (shut(w), true);
return ['menu', 'ctx', 'pop', 'aux', 'tip'].includes(kind) && !!u[kind] && (U(w, {[kind]: null}), true);
},
menu: (R, w, id, x) => {if (typeof id !== 'string') return !!w.ui.menu && (U(w, {menu: null}), true); if (!menus(R.A).some(m => m.id === id)) return false; shut(w, {menu: {id, x: fin(x, 0), at: -1, sub: null, subAt: -1}}); return true;},
ctx: (R, w, e, items, o) => {
const clean = (a, top) => (Array.isArray(a) ? a : []).filter(isObj).map((i, n) => (i.sep ? {sep: true} : txt(i.head) ? {head: i.head} : {id: txt(i.id) || (top ? 'c' : 's') + n, label: txt(i.label), key: txt(i.key), chk: i.chk == null ? null : !!i.chk, off: !!i.off, why: txt(i.why), danger: !!i.danger, run: typeof i.run === 'function' ? i.run : null, inert: typeof i.inert === 'function' ? i.inert : null, sub: top && i.sub ? clean(i.sub) : null}));
const its = clean(items, 1), root = e && e.clientX != null && rootOf(R, e), p = root ? KU.pt(e, root, root.offsetWidth || 1440) : isObj(e) ? e : {}, ne = e && (e.nativeEvent || (e.timeStamp != null && e));
if (e && e.preventDefault) e.preventDefault();
if (w.lock.on || !its.some(i => i.label) || (ne && ne === R.ctxE)) return false; // one event, one menu: the innermost element's
R.ctxE = ne || null;
const at0 = isObj(o) && Number.isInteger(o.at) && its[o.at] && its[o.at].label ? o.at : -1; // a pop-up opens with its chosen entry highlighted (ORDER-WINDOW-TYPES 1.1)
U(w, {menu: null, tip: null, ctx: {x: fin(p.x, 0), y: fin(p.y, 0), items: its, at: at0, sub: null, subAt: -1, kb: at0 >= 0, src: isObj(o) && sane(o.src) ? o.src : null}});
return true;
},
alert: (R, w, spec) => {
if (!isObj(spec)) return !!w.ui.alert && (U(w, {alert: null}), true);
const bs = (Array.isArray(spec.buttons) ? spec.buttons : []).filter(isObj).map(b => [txt(b.label) || 'OK', ['cancel', 'default', 'danger'].includes(b.role) ? b.role : null, null, typeof b.run === 'function' ? b.run : null]), s = txt(isObj(spec.suppress) ? spec.suppress.label : spec.suppress);
if (w.lock.on) return false;
shut(w, {alert: ask(txt(spec.title), txt(spec.text), bs.length ? bs : [['OK', 'default']], s ? {label: s, on: false} : null)});
return true;
},
tip: (R, w, text, anchor) => {const t = w.ui.tip, a = boxOf(R, anchor) || {x: 0, y: 0, w: 0, h: 0}; if (!txt(text) || w.lock.on) return !!t && (U(w, {tip: null}), true); if (t && t.text === text && sameBox(t, a)) return false; U(w, {tip: {text, ...a}}); return true;},
note: (R, w, n) => {
const u = isObj(n) && isObj(n.undo) && typeof n.undo.run === 'function' ? n.undo : null, where = isObj(n) && n.where, re = u && typeof u.redo === 'function';
if (!okKey(where)) return false;
if (!txt(n.text)) return own(w.ui.note, where) && (setNote(w, where, null), true);
const act = isObj(n.act) && typeof n.act.run === 'function' && txt(n.act.label) ? {label: txt(n.act.label), run: n.act.run} : null; // a note can offer one command
if (!u) return setNote(w, where, {text: n.text, kind: n.kind === 'warn' || n.kind === 'err' ? n.kind : null, undo: null, act}), true;
if (R.redoing && re) u.redo();
return pushUndo(R, w, txt(u.label) || 'Change', () => u.run(), where, n.text, re ? R.call : null);
},
});

// -- menus: explicit widths (measured in the browser, estimated in Node)
const TW = new Map();
const tw = s => {
let v = TW.get(s);
if (v == null) {
const d = typeof document !== 'undefined' && document, c = d && (tw.c || (tw.c = d.createElement('canvas').getContext('2d'))), cs = c && !tw.f && getComputedStyle(d.querySelector('[data-root]') || d.body);
if (cs) tw.f = cs.fontWeight + ' ' + cs.fontSize + ' ' + cs.fontFamily;
if (c) {c.font = tw.f; v = c.measureText(s).width;} else v = s.length * 7;
if (TW.size > 400) TW.clear();
TW.set(s, v);
}
return v;
};
const dimmed = i => !!i.off && !i.sys, hasCk = its => its.some(i => i.chk != null), rowY = (its, n) => its.slice(0, n).reduce((y, i) => y + (i.sep ? 11 : i.head ? 20 : 24), 5);
const menuW = its => Math.ceil(Math.max(96, ...its.map(i => (i.sep ? 0 : tw(i.label || i.head || '') + (i.key ? 28 + tw(KG.keys(i).join('')) : 0) + (i.sub ? 42 : 0) + 34))) + (hasCk(its) ? 14 : 0));
const setM = (A, kind, p) => tx(A._r, w => {if (w.ui[kind]) U(w, {[kind]: {...w.ui[kind], ...p}});}, true);
const runItem = (A, it) => {tx(A._r, w => U(w, {menu: null, ctx: null})); if (it.run) it.run(); else if (it.id) command(A, it.id);};
const rows = (A, its, at, enter) => its.map((it, i) => (it.sep ? {sep: true} : it.head ? {head: true, label: it.head} : {
item: true, label: it.label, key: it.key ? KG.keys(it).join('') : '', why: (it.off && it.why) || '', k: 'mi-' + (it.id || i),
cls: 'mi' + (it.chk ? ' chk' : '') + (dimmed(it) ? ' off' : i === at ? ' on' : '') + (it.sub ? ' sub' : '') + (it.danger ? ' danger' : ''),
enter: () => enter(i, it), pick: e => {if (!e.button && !dimmed(it) && !it.sub) runItem(A, it);},
press: e => {if (e.button || !dimmed(it)) return; if (it.why) A.do.tip(it.why, e.currentTarget); if (it.inert) it.inert();}})); // an inert entry pressed (its row takes no pointer events, its wrapper does): its reason at once, no hover delay (r13/ORDER-WINDOW-TYPES.md 1.5)
const box = (its, m, x, y, w) => ({on: true, cls: 'menu cr-menu' + (hasCk(its) ? ' ck' : '') + (m.kb ? ' cr-kb' : ''), x, y, w, style: 'left: ' + x + 'px; top: ' + y + 'px; width: ' + w + 'px'});
// a menu at x, y with its open submenu, both inside the window
const menuVm = (A, kind, its, m, x, y) => {
const w = menuW(its), si = its.findIndex(i => i.sub && i.id === m.sub), sub = si >= 0 ? its[si].sub : null, sw = sub ? menuW(sub) : 0;
return {...box(its, m, x, y, w), rows: rows(A, its, sub ? si : m.at, (i, it) => setM(A, kind, {at: i, sub: it.sub && !it.off ? it.id : null, subAt: -1, kb: false})),
sub: sub ? {...box(sub, m, x + w - 5 + sw > 1436 ? x - sw + 5 : x + w - 5, Math.max(28, Math.min(y + rowY(its, si) - 5, 889 - rowY(sub, sub.length))), sw), rows: rows(A, sub, m.subAt, i => setM(A, kind, {subAt: i, kb: false}))} : OFF.sub};
};
const ctxVm = (A, c) => {const its = c.items, w = menuW(its), p = KU.place({x: c.x, y: c.y, w: 0, h: 0}, {w, h: rowY(its, its.length) + 5}, {side: 'bottom', align: 'start', gap: 1, bounds: {x: 6, y: 28, w: 1428, h: 866}}); return menuVm(A, 'ctx', its, c, p.x, p.y);};
// keys while a menu is open
const menuKey = (A, e) => {
const R = A._r, u = A.st.ui, kind = u.menu ? 'menu' : 'ctx', m = u[kind], k = e.key, ms = menus(A), mi = ms.findIndex(x => x.id === m.id), top = u.menu ? (ms[mi] || {items: []}).items : m.items, si = top.findIndex(i => i.sub && i.id === m.sub), inSub = si >= 0, its = inSub ? top[si].sub : top, at = inSub ? m.subAt : m.at, it = its[at];
const ok = i => !!i && !i.sep && !i.head && !dimmed(i);
const go = d => {for (let n = 0, i = at < 0 && d < 0 ? 0 : at; n < its.length; n++) {i = (i + d + its.length) % its.length; if (ok(its[i])) return setM(A, kind, inSub ? {subAt: i, kb: true} : {at: i, sub: null, kb: true});}};
const open = () => setM(A, kind, {sub: it.id, subAt: it.sub.findIndex(ok), kb: true});
const hop = d => {const n = ms[(mi + d + ms.length) % ms.length], el = R.root && R.root.querySelector('[data-k="mb-' + n.id + '"]'); A.do.menu(n.id, el ? KU.box(el, R.root, R.root.offsetWidth || 1440).x : m.x);};
if (k === 'ArrowDown' || k === 'ArrowUp') go(k === 'ArrowDown' ? 1 : -1);
else if (k === 'Enter' || (k === ' ' && !(R.tsel && Date.now() - (R.tselAt || 0) <= 1000))) {if (ok(it)) it.sub ? open() : runItem(A, it);} // a space inside a typed search belongs to it
else if (k === 'ArrowRight') {if (!inSub && ok(it) && it.sub) open(); else if (u.menu) hop(1);}
else if (k === 'ArrowLeft') {if (inSub) setM(A, kind, {sub: null, kb: true}); else if (u.menu) hop(-1);}
else if (k && k.length === 1 && !e.metaKey && !e.ctrlKey && !e.altKey) { // type-select: letters move to the first enabled entry that starts with them; a pause of 1 s starts again (ORDER-WINDOW-TYPES 1.2)
const now = Date.now(), buf = (now - (R.tselAt || 0) > 1000 ? '' : R.tsel || '') + k.toLowerCase(), hit = its.findIndex(i => ok(i) && String(i.label || '').toLowerCase().startsWith(buf));
R.tsel = buf; R.tselAt = now;
if (hit >= 0) setM(A, kind, inSub ? {subAt: hit, kb: true} : {at: hit, sub: null, kb: true});
}
else return false;
return true;
};

// -- alert, help tag, banner
const alertVm = (A, a) => ({on: true, title: a.title, text: a.text, cls: 'scrim cr-scrim', sup: a.suppress ? {on: true, label: a.suppress.label, cls: 'chk' + (a.suppress.on ? ' on' : ''), flip: () => tx(A._r, w => {const s = (w.ui.alert || {}).suppress; if (s) U(w, {alert: {...w.ui.alert, suppress: {...s, on: !s.on}}});}, true)} : OFF,
buttons: a.buttons.map((b, i) => ({label: b.label, k: 'alert-' + i, cls: 'btn lgc' + (b.role === 'default' ? ' pri' : b.role === 'danger' ? ' danger' : ''), pick: () => A.do.answer(i)}))});
const tipVm = t => {const n = tw(t.text) * 0.85, w = Math.min(300, Math.ceil(n) + 16), p = KU.place(t, {w, h: 6 + 14 * Math.ceil(n / 284)}, {side: 'bottom', align: 'center', gap: 6, bounds: {x: 6, y: 28, w: 1428, h: 866}}); return {on: true, text: t.text, x: p.x, y: p.y};};
const bannerVm = A => {
const c = A.st.conn, b = c.back, d = A.do, set = {label: 'Connection Settings…', k: 'bn-settings', pick: () => d.settings('connection')};
const mv = c.up && !b ? (PARTS.login && PARTS.login.banner(A)) || (PARTS.move && PARTS.move.banner(A)) : null;
if (mv) return {on: true, state: 'move', back: true, cls: 'banner info', ...mv};
const tries = A.st.prefs.autoReconnect !== false, own = !!A.st.prefs.viewOnly; // Settings › Connection
return memo(A._r, 'banner', [c, tries, own, KD.fmt.timeKey()], () => (c.refused ? {on: true, state: 'refused', lost: true, cls: 'banner warn', title: 'Not connected.', text: PARTS.login.ONLY_PAPER, sub: c.triedAt ? 'Tried again at ' + c.triedAt + '.' : '', buttons: [{label: 'Reconnect Now', k: 'bn-reconnect', pick: () => d.reconnect()}, set]}
: !c.up ? {on: true, state: 'lost', lost: true, cls: 'banner warn', title: 'Not connected since ' + c.lostAt + '.', text: 'Prices are frozen. Working orders stay live at IBKR.', sub: tries ? 'Trying to reconnect: attempt ' + c.tries + '.' : 'Reconnect automatically is off.', buttons: [{label: 'Reconnect Now', k: 'bn-reconnect', pick: () => d.reconnect()}, set]}
: b ? {on: true, state: 'back', back: true, cls: 'banner info', title: 'Reconnected at ' + c.restoredAt + '.', text: 'The connection was down for ' + b.downFor + '. ' + (b.bars || b.fills ? 'Caught up: ' + b.bars + ' one-minute ' + (b.bars === 1 ? 'bar' : 'bars') + (b.fills ? ' and ' + b.fills + (b.fills === 1 ? ' fill.' : ' fills.') : ', no fills while away.') : 'Nothing was missed.'), sub: '', buttons: [{label: 'Dismiss', k: 'bn-dismiss', pick: () => d.close('banner')}]}
: c.viewOnly || own ? {on: true, state: 'viewOnly', view: true, cls: 'banner info', title: 'View only.', text: (c.viewOnly ? 'Read-Only API is on' : 'View only in Keel is on') + ': orders cannot be sent, changed or cancelled.', sub: '', buttons: [set]} : OFF));
};
KA.banner = bannerVm; // part notice says it beside the bell
// help tags: data-tip="…" shows after 600 ms of hovering; a press or a key hides it
const tipOff = A => {A.after('tip', 0); if (A.st.ui.tip) A.do.tip(null);};
const over = (A, e) => {
const R = A._r, t = e.target, el = t && t.closest ? t.closest('[data-tip]') : null, text = el && el.getAttribute('data-tip');
if (el === R.tipEl) return;
R.tipEl = el; tipOff(A);
if (text && !A.st.lock.on) A.after('tip', 600, () => {if (R.tipEl === el && el.isConnected) A.do.tip((R.tipT = text), el);});
};
const out = (A, e) => {const R = A._r, to = e.relatedTarget; if (R.tipEl && !(to && R.tipEl.contains(to))) {R.tipEl = null; tipOff(A);}};

KA.part('chrome', {
vals: (A, opts) => {
const u = A.st.ui, ms = menus(A), M = u.menu && ms.find(x => x.id === u.menu.id), R = A._r, bx = e => {const rt = rootOf(R, e); return KU.box(e.currentTarget, rt, (rt && rt.offsetWidth) || 1440).x;}, el = R.tipEl;
if (u.tip && el && u.tip.text === R.tipT) A.after('tipEl', 0, () => {const t = A.st.ui.tip; if (t && t.text === R.tipT && R.tipEl === el && !(el.isConnected && el.getAttribute('data-tip') === t.text)) A.do.tip(null);}); // gone with its element
return {
titles: ms.map(m => ({title: m.title, k: 'mb-' + m.id, cls: 'mbar-i' + (M === m ? ' on' : '') + (m.off ? ' off' : ''), press: e => {e.preventDefault(); if (!e.button) A.do.menu(M === m ? null : m.id, bx(e));}, enter: e => {const c = A.st.ui.menu; if (c && c.id !== m.id) A.do.menu(m.id, bx(e));}})),
clock: KD.fmt.dateTime(N.day, N.minute, {zone: 'system', fmt: '12', style: 'mbar'}), menu: M ? menuVm(A, 'menu', M.items, u.menu, Math.max(4, Math.min(u.menu.x, 1436 - menuW(M.items))), 24) : OFF, ctx: u.ctx ? ctxVm(A, u.ctx) : OFF, back: !!(M || u.ctx),
alert: u.alert ? alertVm(A, u.alert) : OFF, tip: u.tip ? tipVm(u.tip) : OFF, banner: bannerVm(A), note: opts && opts.note ? note(A, opts.note) : OFF,
};
},
over, out, down: tipOff,
});
})();
