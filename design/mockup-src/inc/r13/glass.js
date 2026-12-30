/* r13/glass.js: what the style sheet r13/glass.css cannot do alone. The lens of a row of tabs, of the time frames and of a segmented control is placed under the chosen cell and
   glides to the next one like a drop; a segmented control can be dragged; glass is brighter where the pointer stands, and gives a little under it.
   LG.mount(find) once, LG.sync() after every render, LG.unmount(). Nothing here changes a value of the app: a drag ends in the click of the segment it ends on. */
const LG = (() => {
const BAR = '.tabs,.seg', LIT = ':is(.pk-win>.tb :is(.tb-group,.tb-search),.field,.gr-ren,.lk-cell,.btn,.pull,.popup,.chip,.x-ctl,.aw-one>.aw-kb,.ch-ivi,.ch-strip,.gr-tools,.gr-end,.tk-st,.aw-st,.gr-iv:not(.fixed),.pf-chip,.pf-x,.hs-chip,.nc-b,.tl-bl.tl-away,.lg-acct.lg-many,.lg-view,.dt-reader .dt-h>.link,.dt-arow .dt-rp,.tabs,.seg):not(.ch-strip *,.gr-tools *,.gr-end *,.gr-acts *,.tk-st *,.aw-st *,.sg-chip *,.hs-chip *,.ch-ivi *)';
const BOLD = '.tabs>.tab,.seg>.seg-i:not(.op-chip),.ch-more-t,.aw-one>.aw-kb,.chip:not(.nt-symchip,.sg-chip,.hs-chip)';
const D = typeof document !== 'undefined' ? document : null;
let R = null, find = null, turn = 0, lit = null, hold = null, swHold = null, swSkip = 0;
const st = new WeakMap(), last = new Map(); // of each bar: where its lens stands; the same by name, for a bar that is drawn anew in another view (list and gallery)
const lim = (v, a, b) => (v < a ? a : v > b ? b : v);
const zoom = (e, r) => { const k = r.width / (e.offsetWidth || 1); return k > 0 && Math.abs(k - 1) > 0.01 ? k : 1; }; // offsetWidth is a whole number: a hair of difference is no zoom
const solid = () => /\bg-(reduced|contrast)\b/.test(R.className); // opaque: the thumb never turns to glass, the lens only glides
const still = () => R.classList.contains('motion-off') || matchMedia('(prefers-reduced-motion:reduce)').matches;

// -- the way of a drop: its middle runs on a spring; the faster it is the longer and thinner it gets, and on arrival it is round again
const T = 0.46, W = 15.2, Z = 0.8, WD = W * Math.sqrt(1 - Z * Z), LIFT = 0.13;
const at = (g, t) => {
  if (t >= T) return { c: g.b.c, w: g.b.w, s: 1 };
  const e = Math.exp(-Z * W * t), p = 1 - e * (Math.cos(WD * t) + ((Z * W) / WD) * Math.sin(WD * t)), v = ((W * W) / WD) * e * Math.sin(WD * t), d = g.b.c - g.a.c;
  const w0 = g.a.w + (g.b.w - g.a.w) * lim(p, 0, 1), more = Math.min(Math.abs(d) * v * 0.045, w0 * 0.5);
  let l = g.a.c + d * p - (w0 + more) / 2, r = l + w0 + more;
  l = Math.max(l, Math.min(g.lo, g.a.c - g.a.w / 2)); r = Math.min(r, Math.max(g.hi, g.a.c + g.a.w / 2)); // it stays in its bar
  const u = Math.sin(Math.PI * Math.min(1, t / T));
  return { c: (l + r) / 2, w: Math.max(4, r - l), s: 1 + (g.a.s - 1) * e + LIFT * u * u - 0.2 * (more / w0) };
};
const N = 24;
const run = (b, m, g) => {
  stop(m);
  const f = [], op = m.seg ? 0.28 : 0.5, live = g.a.s > 1.02;
  for (let i = 0; i <= N; i++) { const o = i / N, q = at(g, o * T); f.push({ offset: o, transform: 'translateX(' + (q.c - g.b.c).toFixed(2) + 'px) scale(' + (q.w / g.b.w).toFixed(4) + ',' + q.s.toFixed(4) + ')' }); }
  const o = { duration: T * 1000, easing: 'linear' }, fade = (p, k) => b.animate(k, { ...o, pseudoElement: p });
  m.g = g;
  m.an = solid() ? [b.animate(f, { ...o, pseudoElement: '::before' })] : [b.animate(f, { ...o, pseudoElement: '::before' }), b.animate(f, { ...o, pseudoElement: '::after' }),
    fade('::before', [{ offset: 0, opacity: live ? op : 1 }, { offset: 0.14, opacity: op }, { offset: 0.5, opacity: op }, { offset: 0.9, opacity: 1 }, { offset: 1, opacity: 1 }]),
    fade('::after', [{ offset: 0, opacity: live ? 1 : 0 }, { offset: 0.08, opacity: 1 }, { offset: 0.55, opacity: 1 }, { offset: 0.9, opacity: 0 }, { offset: 1, opacity: 0 }])];
  b.setAttribute('data-lq', 'run'); const a0 = m.an[0]; a0.onfinish = () => { if (m.an && m.an[0] === a0) { stop(m); if (b.getAttribute('data-lq') === 'run') b.setAttribute('data-lq', '1'); } };
};
const stop = m => { if (m.an) m.an.forEach(a => a.cancel()); m.an = null; m.g = null; };
// where the lens is now, on its way or at rest
const now = m => { const a = m.an && m.an[0], t = a && a.playState !== 'finished' && a.currentTime != null ? a.currentTime / 1000 : null; return t == null || !m.g ? { c: m.c, w: m.w, s: m.s || 1 } : at(m.g, t); };

// -- the place under the chosen cell
const name = b => { const f = b.firstElementChild; return (f && f.getAttribute('data-k')) || b.getAttribute('data-k') || ''; };
const put = (b, m, c, w) => { m.c = c; m.w = w; const x = (c - w / 2).toFixed(2), y = w.toFixed(2); if (m.x !== x) b.style.setProperty('--lx', (m.x = x)); if (m.y !== y) b.style.setProperty('--lw', (m.y = y)); };
const cells = b => { const br = b.getBoundingClientRect(), k = zoom(b, br); return [...b.children].filter(e => e.offsetWidth).map(e => { const r = e.getBoundingClientRect(); return { e, k: e.getAttribute('data-k'), c: ((r.left + r.right) / 2 - br.left) / k, w: r.width / k, on: e.classList.contains('on') }; }); };
const place = (b, glide) => {
  if (!b.offsetWidth) return;
  const list = cells(b), on = list.find(x => x.on), key = name(b); let m = st.get(b);
  if (!m) { m = { seg: b.classList.contains('seg') }; st.set(b, m); const old = last.get(key); if (old && old.b !== b && !old.b.isConnected && old.turn === turn - 1) Object.assign(m, { c: old.m.c, w: old.m.w, k: old.m.k }); }
  last.set(key, { b, m, turn });
  if (!on) { if (m.k !== null) { stop(m); m.k = null; b.setAttribute('data-lq', 'none'); } return; }
  const from = m.k != null && (m.k !== on.k || glide) && !still() ? now(m) : null, was = m.k;
  m.k = on.k; m.s = 1; b.style.removeProperty('--sx'); b.style.removeProperty('--sy');
  put(b, m, on.c, on.w);
  const run0 = m.an && was === on.k && !from; // a render while the lens is on its way: let it go on
  if (!run0 && b.getAttribute('data-lq') !== '1') b.setAttribute('data-lq', '1');
  if (from && (Math.abs(from.c - on.c) > 0.6 || from.s > 1.02)) run(b, m, { a: from, b: { c: on.c, w: on.w }, lo: list[0].c - list[0].w / 2, hi: list[list.length - 1].c + list[list.length - 1].w / 2 });
  else if (was !== on.k) stop(m);
};
// reserve exact weight-600 width on choice labels so nothing shifts when the selection moves
const keepW = el => {
  const leaf = el.matches('.aw-rb') ? el.querySelector('.aw-rn>.sc-interp,.aw-rn') : el.children.length === 0 ? el : el.firstElementChild && el.firstElementChild.matches('span.sc-interp') ? el.firstElementChild : null;
  if (!leaf || leaf.children.length || leaf.querySelector('svg')) return;
  const t = leaf.textContent;
  if (t && t.trim() && leaf.getAttribute('data-lq-t') !== t) leaf.setAttribute('data-lq-t', t);
};
const sync = () => {
  if (!R || !R.isConnected) R = find ? find() : null;
  if (!R) return;
  turn++;
  for (const el of R.querySelectorAll(BOLD)) keepW(el);
  for (const b of R.querySelectorAll(BAR)) if (!hold || hold.b !== b) place(b);
  for (const [k, o] of last) if (o.turn < turn - 1) last.delete(k);
};

// -- a segmented control under the pointer: the thumb is a lens, follows, and stays on the segment where it is let go
const press = (e, c, b) => {
  if (c.classList.contains('off')) return;
  const list = cells(b), x = list.find(q => q.e === c), m = st.get(b); if (!x || !m || m.k == null) return;
  const br = b.getBoundingClientRect(), k = zoom(b, br), n = now(m), mine = c.classList.contains('on');
  hold = { b, m, list, c, k, x0: br.left, y0: br.top - 32, y1: br.bottom + 32, c0: m.c, px: e.clientX, off: mine ? n.c - (e.clientX - br.left) / k : 0, c1: mine ? n.c : x.c, now: { c: n.c, w: n.w, s: n.s }, moved: false, f: 0 };
  if (solid()) { hold.solid = true; return; }
  stop(m); b.setAttribute('data-lq', 'live'); if (still()) hold.still = true; step();
};
const step = () => {
  const h = hold; if (!h || h.solid) return;
  const L = h.list, a = L[0], z = L[L.length - 1], to = lim(h.c1, a.c, z.c); let i = L.findIndex(q => q.c > to); i = i < 0 ? L.length - 1 : Math.max(1, i);
  const p = L[i - 1] || a, q = L[i] || z, t = q.c > p.c ? lim((to - p.c) / (q.c - p.c), 0, 1) : 1, w = p.w + (q.w - p.w) * t, u = h.still ? 1 : 0.3, d = to - h.now.c;
  h.now.c += d * u; h.now.w += (w + Math.min(Math.abs(d) * 0.5, w * 0.5) - h.now.w) * u; h.now.s += ((h.still ? 1 : 1.2 - Math.min(0.14, Math.abs(d) * 0.006)) - h.now.s) * u;
  const lo = a.c - a.w / 2, hi = z.c + z.w / 2, l = Math.max(lo, h.now.c - h.now.w / 2), r = Math.min(hi, h.now.c + h.now.w / 2);
  h.now.c = (l + r) / 2; h.now.w = Math.max(4, r - l);
  put(h.b, h.m, h.now.c, h.now.w); h.m.s = h.now.s; h.b.style.setProperty('--sx', h.still ? 1 : 1 + 2 / h.now.w); h.b.style.setProperty('--sy', h.now.s.toFixed(3));
  h.f = Math.abs(d) > 0.1 || Math.abs(h.now.s - 1.2) > 0.01 ? requestAnimationFrame(step) : 0;
};
const move = e => {
  if (hold && !e.buttons) up({ type: 'lost' }); // the release never came (it happened outside the page): the thumb goes home
  if (swHold && !e.buttons) swUp({ type: 'lost' });
  const sh = swHold;
  if (sh) {
    const dx = (e.clientX - sh.x0) / sh.k;
    if (!sh.moved && Math.abs(dx) < 3) return;
    sh.moved = true; sh.sw.setAttribute('data-lq-sw', '');
    const p = lim((sh.on0 ? 12 : 0) + dx, 0, 12);
    sh.sw.style.setProperty('--swx', p.toFixed(1) + 'px'); sh.want = p >= 6; return;
  }
  const h = hold;
  if (h) { if (!h.moved && Math.abs(e.clientX - h.px) < 3) return; h.moved = true; h.far = e.clientY < h.y0 || e.clientY > h.y1; h.c1 = h.far ? h.c0 : (e.clientX - h.x0) / h.k + h.off; if (!h.f) step(); return; } // far above or below it goes home: letting go there changes nothing
  const g = e.target && e.target.closest ? e.target.closest(LIT) : null;
  if (g !== lit) lit = g;
  if (g) { const r = g.getBoundingClientRect(), k = zoom(g, r); g.style.setProperty('--mx', Math.round((e.clientX - r.left) / k) + 'px'); g.style.setProperty('--my', Math.round((e.clientY - r.top) / k) + 'px'); }
};
const swUp = e => {
  const sh = swHold; if (!sh) return;
  swHold = null;
  const clear = () => { if (sh.sw.isConnected) { sh.sw.removeAttribute('data-lq-sw'); sh.sw.style.removeProperty('--swx'); } };
  if (!sh.moved) { clear(); return; }
  swSkip = Date.now() + 250; // suppress browser click synthesized on release after a drag
  if (e.type === 'pointerup' && sh.want !== sh.on0 && sh.sw.isConnected) {
    const hit = sh.sw.closest('.gr-lens,.tk-swrow') || sh.sw;
    setTimeout(() => { swSkip = 0; if (hit.isConnected) hit.click(); requestAnimationFrame(clear); }, 0);
  } else clear();
};
const clickGuard = e => { if (swSkip && Date.now() < swSkip) { swSkip = 0; e.stopImmediatePropagation(); e.preventDefault(); } };
const down = e => {
  if (e.button) return;
  const t = e.target; if (!t || !t.closest) return;
  const g = t.closest(LIT); if (g && g.offsetWidth) { g.style.setProperty('--fx', (1 + 3 / g.offsetWidth).toFixed(4)); g.style.setProperty('--fy', (1 + 3 / g.offsetHeight).toFixed(4)); }
  const sw = t.closest('.sw');
  if (sw && !sw.classList.contains('off') && !sw.closest('.tk-dim')) {
    swHold = { sw, on0: sw.classList.contains('on'), x0: e.clientX, k: zoom(sw, sw.getBoundingClientRect()), moved: false, want: sw.classList.contains('on') };
    return;
  }
  const c = t.closest('.seg-i'), b = c && c.closest('.seg'); if (b && !hold && !b.classList.contains('off')) press(e, c, b);
};
const up = e => {
  if (swHold) swUp(e);
  const h = hold; if (!h) return;
  if (h.f) cancelAnimationFrame(h.f);
  const go = e.type === 'pointerup' && h.moved && !h.far, to = go ? h.list.reduce((a, x) => (Math.abs(x.c - h.c1) < Math.abs(a.c - h.c1) ? x : a)) : null;
  const n = { c: h.m.c, w: h.m.w, s: h.m.s }, hit = go && to.e.contains(e.target) && h.c === to.e; // the click of the browser comes by itself when press and release are on one segment
  setTimeout(() => { if (to && !hit && to.e.isConnected && !to.e.classList.contains('on')) to.e.click(); hold = null; Object.assign(h.m, n); if (h.b.isConnected) place(h.b, true); }, 0);
};

// -- slight refraction: what lies under the moving lens bends at its edge, by 3 px at most and never folding over. Only Chromium draws an SVG filter behind an element;
//    elsewhere the lens is light alone. Two sizes: the lens of a row of tabs, and the small one of a segmented control
const map = (w, h, x, y, b) => "<svg xmlns='http://www.w3.org/2000/svg' width='" + w + "' height='" + h + "'><linearGradient id='x'><stop stop-color='#f00'/><stop offset='1' stop-color='#000'/></linearGradient><linearGradient id='y' x2='0' y2='1'><stop stop-color='#00f'/><stop offset='1' stop-color='#000'/></linearGradient><filter id='b' x='-30%' y='-60%' width='160%' height='220%'><feGaussianBlur stdDeviation='" + b + "'/></filter><rect width='100%' height='100%'/><rect width='100%' height='100%' fill='url(#x)'/><rect width='100%' height='100%' fill='url(#y)' style='mix-blend-mode:screen'/><rect x='" + x + "' y='" + y + "' width='" + (w - 2 * x) + "' height='" + (h - 2 * y) + "' rx='" + (h / 2 - y) + "' fill='#800080' filter='url(#b)'/></svg>";
const bend = () => {
  if (!D || !D.body || !/Chrom(e|ium)\//.test(navigator.userAgent)) return;
  if (!D.getElementById('lq-bend')) {
    const one = (id, m, s) => '<filter id="' + id + '" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB"><feImage href="data:image/svg+xml,' + encodeURIComponent(m) + '" preserveAspectRatio="none" result="m"/><feDisplacementMap in="SourceGraphic" in2="m" scale="' + s + '" xChannelSelector="R" yChannelSelector="B" result="d"/><feGaussianBlur in="d" stdDeviation=".3"/></filter>';
    const box = D.createElement('div'); box.setAttribute('aria-hidden', 'true'); box.style.cssText = 'position:absolute;width:0;height:0;overflow:hidden';
    box.innerHTML = '<svg width="0" height="0">' + one('lq-bend', map(96, 22, 5, 2.6, '2.6 1.3'), 6.5) + one('lq-bend-s', map(36, 18, 4, 2.2, '2 1.1'), 5) + '</svg>';
    D.body.appendChild(box);
  }
  if (R) R.setAttribute('data-lq-bend', '');
};
const EV = [['pointermove', move], ['pointerdown', down], ['pointerup', up], ['pointercancel', up], ['click', clickGuard]];
const mount = f => { if (!D) return; find = f; sync(); bend(); EV.forEach(([n, g]) => D.addEventListener(n, g, true)); };
const unmount = () => { if (!D) return; EV.forEach(([n, g]) => D.removeEventListener(n, g, true)); if (hold && hold.f) cancelAnimationFrame(hold.f); hold = null; swHold = null; swSkip = 0; R = null; };
return { mount, sync, unmount, at, T };
})();
