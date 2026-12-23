/* Keel app kit, part "palette": the search field of the toolbar (Cmd-K). Fragments field, overlay. CSS prefix pal-.
It searches symbols and nothing else (the owner, 2026-12-23: "this search box is only for searching symbols, no need to add buy and sell instructions"): no typed orders, no commands, no pages.
Slice st.palette {q, i, recent: [symbol]}. Popover id 'palette' (core's default for search / find). */
const PAL = (() => {
const F = KD.fmt, KIND = {ETF: 'ETF', IND: 'Index'}, MAX = 8, TEXT = 'Search symbol or company';
const at = q => String(q || '').trim() ? 0 : -1; // nothing is chosen while the field is empty
const close = A => {A.put('palette', {q: '', i: -1}); A.do.pop(null);};
const focus = A => A.after('pal.focus', 30, () => {const el = typeof document !== 'undefined' && document.querySelector('[data-k=pal-in]'); if (el) {el.focus(); el.select();}});
const openSym = (A, sym) => {A.put('palette', s => ({recent: [sym].concat(s.recent.filter(x => x !== sym)).slice(0, 5)})); close(A); A.do.symbol(sym, {page: 'trade'});};
const found = (A, text) => {
  const t = String(text || '').trim();
  if (t) return {cap: '', syms: KD.search(t, MAX).map(r => r.sym)};
  return {cap: 'Recent', syms: A.st.palette.recent.filter(s => KD.SY[s])};
};
const vals = (A) => {
  const S = A.st.palette, p = A.st.ui.pop, on = !!(p && p.id === 'palette');
  const v = {fcls: 'tb-search pal-f' + (on ? ' pal-hide' : ''), ftext: TEXT, ftip: 'Search symbols (⌘K)', open: e => {const el = e && e.currentTarget ? e.currentTarget : e; A.put('palette', {q: '', i: -1}); if (A.do.pop('palette', el)) focus(A);}};
  if (!on) return {...v, pan: {on: false}};
  const f = found(A, S.q), a = p.anchor || {x: 440, y: 32, w: 560}, w = Math.max(a.w, 420), held = KA.positions(A).map(x => x.sym);
  const rows = f.syms.map((s, i) => {const y = KD.SY[s], q = A.q(s), here = i === S.i; return {k: 'pal-r' + i, sym: s, name: y.name, kind: KIND[y.type] || '', hasKind: !!KIND[y.type], held: held.includes(s), cls: 'pal-row' + (here ? ' on' : ''),
    last: q ? F.n(q.last, F.dp(s)) : '—', pct: q ? F.pct(q.chgPct) : '', pctCls: 'num pal-pct ' + (q && q.chgPct >= 0 ? 'up' : 'down'), hover: () => {if (A.st.palette.i !== i) A.put('palette', {i});}, run: () => openSym(A, s)};});
  return {...v, pan: {on: true, style: 'left: ' + Math.max(8, Math.min(a.x, 1432 - w)) + 'px; top: ' + a.y + 'px; width: ' + w + 'px', q: S.q, cap: f.cap, hasCap: !!f.cap && rows.length > 0, rows, none: !!S.q.trim() && !rows.length, some: rows.length > 0 || !!S.q.trim(),
    noneText: 'No symbol or company matches “' + S.q.trim() + '”.', onQ: e => A.put('palette', {q: e.target.value, i: at(e.target.value)}), syms: f.syms}};
};
const key = (A, e) => {
  const p = A.st.ui.pop; if (!p || p.id !== 'palette') return false;
  const {syms} = vals(A).pan, n = syms.length, i = A.st.palette.i;
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {if (n) A.put('palette', {i: e.key === 'ArrowDown' ? (i + 1) % n : i <= 0 ? n - 1 : i - 1}); return true;}
  if (e.key === 'Enter') {const s = i < 0 ? null : syms[Math.min(i, n - 1)]; if (s) openSym(A, s); return true;}
  return false;
};
return {vals, key, focus};
})();
KA.part('palette', {
init: () => ({q: '', i: -1, recent: ['NVDA', 'TSLA', 'AAPL', 'SPY']}),
vals: A => PAL.vals(A),
key: (A, e) => PAL.key(A, e),
cmd: (A, id) => {
if (id !== 'search' && id !== 'find') return false;
const el = typeof document !== 'undefined' ? document.querySelector('[data-k=pal-field]') : null;
A.put('palette', {q: '', i: -1}); // the field always opens empty
if (A.do.pop('palette', el || undefined)) PAL.focus(A);
return true;
},
});
