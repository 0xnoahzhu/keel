/* KEEL-UI-KIT:BEGIN v1 */
const KU = (() => {
// Keel UI helper kit v1: the interaction mechanics every board shares, in board pixels. Loads in Node too.

// -- small things
// clamp(v, lo, hi) → v kept inside [lo, hi]
const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
// lerp(a, b, t) → the point t of the way from a to b
const lerp = (a, b, t) => a + (b - a) * t;
// cx('row', on && 'on') → 'row on': class names joined, falsy values skipped
const cx = (...names) => names.filter(Boolean).join(' ');
const r2 = (v) => Math.round(v * 100) / 100;
const bad = (error) => ({ ok: false, error });
const tickOf = (t) => (t > 0 ? t : 0.01);
// decimals a tick needs: 0.25 → 2, 1 → 0
const dpOf = (t) => { let d = 0; while (d < 8 && Math.abs(t * 10 ** d - Math.round(t * 10 ** d)) > 1e-9) d++; return d; };
// float dust allowed around a whole number of ticks
const slack = (n) => Math.max(1e-9, Math.abs(n) * 1e-12);
// nearest multiple of the tick (a half rounds up)
const snap = (v, tick) => { const t = tickOf(tick), n = v / t; return +(Math.round(n + slack(n)) * t).toFixed(dpOf(t)); };
// 1204.5 → '1,204.50'
const fmt = (v, dp) => { const p = v.toFixed(dp).split('.'); p[0] = p[0].replace(/\B(?=(\d{3})+$)/g, ','); return p.join('.'); };
const usd = (v) => '$' + fmt(v, v % 1 ? 2 : 0);
// typed text, tidied: lower case, any dash a minus, no spaces around signs
const clean = (text) => String(text ?? '').toLowerCase().replace(/[\u2212\u2013\u2014]/g, '-').replace(/\s*([-+%$]|^|$)\s*/g, '$1');
// '1,204.50' → 1204.5, '184,5' → 184.5 (a decimal comma), anything else → NaN
const num = (s) => {
  if (/^\d{1,3}(,\d{3})+(\.\d*)?$/.test(s)) s = s.replace(/,/g, '');
  else if (/^\d+,\d{1,2}$/.test(s)) s = s.replace(',', '.');
  return /^(\d+\.?\d*|\.\d+)$/.test(s) ? +s : NaN;
};

// -- pointer
const rootOf = (e) => e.target?.closest?.('[data-root]') || null;
// pt(e, rootEl, w) → {x, y, k}: the pointer in board pixels at any canvas scale (k = shown width / 1440)
const pt = (e, rootEl, w) => {
  const el = rootEl || rootOf(e), r = el ? el.getBoundingClientRect() : { left: 0, top: 0 }, k = r.width ? r.width / (w || 1440) : 1;
  return { x: r2((e.clientX - r.left) / k), y: r2((e.clientY - r.top) / k), k };
};
// box(el, rootEl, w) → {x, y, w, h}: an element's box in board pixels (the anchor for place)
const box = (el, rootEl, w) => {
  const r = el.getBoundingClientRect(), p = pt({ clientX: r.left, clientY: r.top, target: el }, rootEl, w);
  return { x: p.x, y: p.y, w: r2(r.width / p.k), h: r2(r.height / p.k) };
};
// swallows the click that ends a drag: now (after = 0), or once the event `after` has come
const eatClick = (D, after) => {
  const eat = (v) => { v.stopPropagation(); v.preventDefault(); };
  const off = () => { D.removeEventListener('click', eat, true); D.removeEventListener(after, soon, true); };
  const soon = () => setTimeout(off, 0);
  D.addEventListener('click', eat, true);
  if (after) D.addEventListener(after, soon, true); else soon();
};
let live = null; // the drag in progress: {e: its press, end()}
// drag(e, {root, w, threshold, cursor, start, move, end}) → abort(): press, move, release; Esc cancels
const drag = (e, h) => {
  h = h || {};
  const press = e.nativeEvent || e;
  if (live?.e === press) return () => {}; // nested handlers: the innermost has this press
  live?.end(); // a drag whose release was lost
  if (typeof document === 'undefined' || e.button > 0) return () => {};
  const D = document, W = D.defaultView || D, S = D.documentElement.style, kind = /^pointer/.test(e.type) ? 'pointer' : 'mouse', UP = kind + 'up';
  const root = h.root === true ? rootOf(e) : h.root, at = (v) => (root ? pt(v, root, h.w) : { x: v.clientX, y: v.clientY });
  const far = h.threshold ?? 3, p0 = at(e), keep = [S.userSelect, S.webkitUserSelect];
  let moved = false, done = false, css = null, last = { x: p0.x, y: p0.y, dx: 0, dy: 0, e };
  const onMove = (v) => {
    if (!moved) {
      if (Math.hypot(v.clientX - e.clientX, v.clientY - e.clientY) < far) return;
      moved = true;
      if (h.cursor) { css = D.createElement('style'); css.textContent = '*{cursor:' + h.cursor + ' !important}'; D.head.appendChild(css); }
      h.start?.(last);
    }
    const p = at(v);
    last = { x: p.x, y: p.y, dx: r2(p.x - p0.x), dy: r2(p.y - p0.y), e: v };
    h.move?.(last);
  };
  const stop = (cancelled, eat) => {
    if (done) return;
    done = true; live = null; wire('removeEventListener');
    S.userSelect = keep[0]; S.webkitUserSelect = keep[1];
    css?.remove();
    if (eat != null) eatClick(D, eat);
    h.end?.({ moved, cancelled, ...last });
  };
  const onUp = (v) => { if (!(v.button > 0)) { onMove(v); stop(false, moved ? 0 : null); } };
  const onKey = (v) => { if (v.key === 'Escape') { v.preventDefault(); v.stopPropagation(); stop(true, UP); } };
  const onLost = () => stop(true);
  const noDrag = (v) => v.preventDefault();
  const wire = (f) => {
    [[kind + 'move', onMove], [UP, onUp], ['pointercancel', onLost], ['contextmenu', onLost], ['dragstart', noDrag]].forEach((p) => D[f](p[0], p[1], true));
    W[f]('keydown', onKey, true); W[f]('blur', onLost); // the window hears Esc first
  };
  S.userSelect = S.webkitUserSelect = 'none';
  wire('addEventListener');
  live = { e: press, end: onLost };
  return () => stop(true, UP);
};

// -- keyboard
const KEYS = { Slash: '/', Period: '.', Comma: ',', Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']' };
// combo(e) → 'Meta+Shift+L', 'Alt+ArrowLeft', 'B', '?', 'Escape' for a keydown ('' for a modifier alone)
const combo = (e) => {
  let k = e.key || '', shift = !!e.shiftKey;
  const c = e.code || '', cmd = e.metaKey || e.ctrlKey || e.altKey;
  if (/^Key[A-Z]$/.test(c) && !/^[a-z]$/i.test(k)) k = c[3]; // Alt+L types another character on a Mac
  else if (cmd) k = /^Digit\d$/.test(c) ? c[5] : KEYS[c] || k; // with Cmd, Ctrl or Alt: the physical key
  if (/^(Meta|Control|Alt|Shift|CapsLock|Dead|)$/.test(k)) return '';
  k = k === ' ' ? 'Space' : k.length === 1 ? k.toUpperCase() : k;
  if (!cmd && k.length === 1 && !/[A-Z]/.test(k)) shift = false; // '?' already says that Shift was down
  return (e.metaKey ? 'Meta+' : '') + (e.ctrlKey ? 'Ctrl+' : '') + (e.altKey ? 'Alt+' : '') + (shift ? 'Shift+' : '') + k;
};
// typing(e) → true when the event comes from an input, textarea, select or contenteditable
const typing = (e) => { const t = e?.target || e; return !!t && (/^(input|textarea|select)$/i.test(t.tagName) || !!t.isContentEditable); };
// esc([[isOpen, close], ...]) → closes the first open level (innermost first) and returns true, else false
const esc = (levels) => {
  for (const l of levels || []) if (l && (typeof l[0] === 'function' ? l[0]() : l[0])) { l[1](); return true; }
  return false;
};

// -- popovers and menus
// place(anchor, size, {side, align, gap, bounds, tip}) → {x, y, side, origin, arrow}: a popover that stays inside the window
// tip: its arrow stands at the middle of the anchor and the popover gives way (25: the corner, 14, and half the arrow, 11)
const place = (a, s, o) => {
  o = o || {};
  const b = o.bounds || { x: 8, y: 8, w: 1424, h: 884 }, gap = o.gap ?? 6, want = o.side || 'bottom', al = o.align || 'start';
  const V = want === 'top' || want === 'bottom'; // above or below: the main axis is y
  const axis = (y) => (y ? [a.y, a.h || 0, s.h, b.y, b.h] : [a.x, a.w || 0, s.w, b.x, b.w]);
  const [m0, mS, pS, bm, bS] = axis(V), [c0, cS, qS, bc, bQ] = axis(!V);
  const after = bm + bS - (m0 + mS + gap), before = m0 - gap - bm;
  let fwd = want === 'bottom' || want === 'right';
  if ((fwd ? after : before) < pS && (fwd ? before : after) > (fwd ? after : before)) fwd = !fwd; // flip
  const fit = (v, lo, size, room) => clamp(Math.round(v), lo, Math.max(lo, Math.floor(lo + room - size)));
  const m = fit(fwd ? m0 + mS + gap : m0 - gap - pS, bm, pS, bS);
  let c = al === 'center' ? c0 + cS / 2 - qS / 2 : al === 'end' ? c0 + cS - qS : c0;
  if (al === 'start' && c + qS > bc + bQ && c0 + cS - qS >= bc) c = c0 + cS - qS; // no room: far edges
  else if (al === 'end' && c < bc && c0 + qS <= bc + bQ) c = c0;
  const mid = c0 + cS / 2, pad = Math.min(o.tip ? 25 : 20, qS / 2);
  if (o.tip) c = clamp(c, mid - qS + pad, mid - pad);
  c = fit(c, bc, qS, bQ);
  const off = mid - c, edge = fwd ? '0' : '100%', og = r2(clamp(off, 0, qS)) + 'px';
  return { x: V ? c : m, y: V ? m : c, side: V ? (fwd ? 'bottom' : 'top') : fwd ? 'right' : 'left', origin: V ? og + ' ' + edge : edge + ' ' + og, arrow: r2(clamp(off, pad, qS - pad)) };
};

// -- forgiving input
// price(text, {bid, ask, last, ref, tick}) → {ok, value, note} | {ok: false, error}: '184.5', 'ask', '+0.5%', '-0.25', 'bid+0.05'
const price = (text, ctx) => {
  ctx = ctx || {};
  const tick = tickOf(ctx.tick), dp = Math.max(2, dpOf(tick)), f = (v) => fmt(v, dp);
  const good = (v, note) => { const value = snap(v, tick); return value > 0 ? { ok: true, value, note: note(value) } : bad('A price has to be above zero'); };
  const s = clean(text).replace(/^\$/, ''), n = num(s), help = bad('Type a price, or bid / ask / mid / last, or +1% ...');
  if (n === n) return good(n, (v) => (Math.abs(v - n) > 1e-9 ? 'rounded to ' + f(v) : ''));
  const m = /^([a-z]*)(?:([+-])([\d.,]+)(%?))?$/.exec(s);
  if (!m || !s) return help;
  const { bid, ask, last } = ctx, quote = { bid, ask, mid: (bid + ask) / 2, last };
  const word = m[1] && Object.keys(quote).find((k) => k.startsWith(m[1])); // 'a' and 'as' already mean ask
  if (m[1] && !word) return help;
  const base = word ? quote[word] : ctx.ref > 0 ? ctx.ref : last;
  if (!(base > 0)) return bad(word ? 'No ' + word + ' price right now' : 'No last price to move from');
  if (!m[2]) return good(base, (v) => word + ' ' + f(v));
  const by = num(m[3]), sign = m[2] === '-' ? -1 : 1;
  if (by !== by) return help;
  const move = (sign < 0 ? '\u2212' : '+') + (m[4] ? by + '%' : f(by));
  return good(m[4] ? base * (1 + (sign * by) / 100) : base + sign * by, () => move + ' from ' + (word ? word + ' ' : '') + f(base));
};
// convertQty(from, to, v, {entry, stop}) → the same size in 'shares' | 'usd' | 'risk'; null when a price is missing
const convertQty = (from, to, v, ctx) => {
  if (from === to) return v;
  ctx = ctx || {};
  const worth = (mode) => (mode === 'usd' ? +ctx.entry : mode === 'risk' ? Math.abs(ctx.entry - ctx.stop) : 1);
  const a = worth(from), b = worth(to);
  if (!(v >= 0) || !(a > 0) || !(b > 0)) return null;
  return to === 'shares' ? Math.floor(v / a + 1e-9) : r2((v / a) * b);
};
// qty(text, mode, {position, buyingPower, entry, stop}) → {ok, value, note} | {ok: false, error}: '100', '1.5k', '$5000', '25%'
const qty = (text, mode, ctx) => {
  ctx = ctx || {};
  const m = /^\+?(\$?)([\d.,]+) ?([km]?)(%?)$/.exec(clean(text)), n = m ? num(m[2]) * ({ k: 1e3, m: 1e6 }[m[3]] || 1) : NaN;
  if (n !== n || (m[1] && m[4])) return bad('Type a quantity: 100, 1.5k, $5000 or 25%');
  const c = { entry: ctx.entry > 0 ? ctx.entry : ctx.last, stop: ctx.stop }, held = Math.abs(ctx.position) || 0, sh = mode === 'shares';
  let v = n, note = '';
  if (m[4]) { // of the position when there is one, else of buying power
    if (held) { v = convertQty('shares', mode, (held * n) / 100, c); note = n + '% of ' + fmt(held, 0) + ' shares'; }
    else if (ctx.buyingPower > 0) { v = convertQty('usd', mode, (ctx.buyingPower * n) / 100, c); note = n + '% of buying power'; }
    else return bad('No position or buying power for a percentage');
  } else if (m[1] && sh) { v = convertQty('usd', mode, n, c); note = usd(n) + ' at ' + fmt(c.entry || 0, 2); }
  if (v == null) return bad(mode === 'risk' ? 'Set an entry and a stop first' : 'No price yet to size this with');
  v = sh ? Math.floor(v + 1e-9) : r2(v);
  if (!(v > 0)) return bad(sh ? 'That is less than one share' : 'An amount has to be above zero');
  if (!note && (m[3] || v !== n)) note = sh ? fmt(v, 0) + ' shares' : usd(v);
  return { ok: true, value: v, note };
};
// step(value, dir, tick, big) → the next tick up (dir > 0) or down; ten ticks when big; snapped; never below one tick
const step = (value, dir, tick, big) => {
  const t = tickOf(tick), n = (+value || 0) / t, e = slack(n), more = big ? 9 : 0;
  const k = dir > 0 ? Math.floor(n + e) + 1 + more : dir < 0 ? Math.ceil(n - e) - 1 - more : Math.round(n);
  return +(Math.max(1, k) * t).toFixed(dpOf(t));
};

// -- lists, ticking, undo
// keepOrder(prevIds, rows, idOf) → rows in the order of prevIds, new rows last: freezes a sorted table
const keepOrder = (prevIds, rows, idOf) => {
  const id = idOf || ((r) => r.id), ids = prevIds || [], at = new Map(ids.map((k, i) => [k, i]));
  return rows.map((r, i) => [at.has(id(r)) ? at.get(id(r)) : ids.length + i, r]).sort((p, q) => p[0] - q[0]).map((p) => p[1]);
};
// ticker(fn, {every: 1500, idle: 30000}) → {poke(), stop(), running()}: ticks only while something keeps poking it
const ticker = (fn, opts) => {
  const o = opts || {}, every = o.every || 1500, idle = o.idle || 30000;
  let iv = null, to = null, n = 0;
  const stop = () => { clearInterval(iv); clearTimeout(to); iv = to = null; };
  const poke = () => { if (iv == null) iv = setInterval(() => fn(++n), every); clearTimeout(to); to = setTimeout(stop, idle); };
  return { poke, stop, running: () => iv != null };
};
// undo() → {push({label, undo}) → id, take(id) runs it (no id: the newest), drop(id), list()}
const undo = () => {
  const q = [];
  let seq = 0;
  const pull = (i) => (i < 0 ? null : q.splice(i, 1)[0]);
  return {
    push: (item) => { q.push({ ...item, id: ++seq }); return seq; },
    take: (id) => { const it = pull(id == null ? q.length - 1 : q.findIndex((x) => x.id === id)); it?.undo?.(); return !!it; },
    drop: (id) => !!pull(q.findIndex((x) => x.id === id)),
    list: () => q.slice(),
  };
};

return { pt, box, drag, combo, typing, place, price, qty, step, convertQty, esc, keepOrder, ticker, undo, clamp, lerp, cx };
})();
/* KEEL-UI-KIT:END */
