/* Keel app kit, part "palette": toolbar search (Cmd-K) for symbols, pages, Portfolio tabs and settings (docs/SEARCH.md).
   Navigation only: never buys, sells, cancels, locks, connects or changes a setting. */
(() => {
const F = KD.fmt, KIND = {ETF: 'ETF', IND: 'Index'}, TEXT = ['Search symbols, pages, settings', '\u641c\u7d22\u80a1\u7968\u3001\u9875\u9762\u3001\u8bbe\u7f6e'], SHORT = ['Search', '\u641c\u7d22'];
const PAGES = 'portfolio|Portfolio|briefcase|\u6301\u4ed3 \u6295\u8d44\u7ec4\u5408,trade|Trade|candles|\u4ea4\u6613 \u4e0b\u5355,charts|Charts|grid|\u56fe\u8868 \u591a\u56fe,history|History|clock|\u5386\u53f2 \u6210\u4ea4\u5386\u53f2,notifications|Notifications|bell|\u901a\u77e5 \u6d88\u606f,shortcuts|Keyboard Shortcuts|keyboard|\u5feb\u6377\u952e,settings|Settings|gear|\u8bbe\u7f6e \u504f\u597d'
  .split(',').map(s => {const [cmd, name, ic, zh] = s.split('|'); return {id: 'go:' + cmd, kind: 'go', cmd, name, icon: 'k-' + ic, kr: 0, zh};});
const EMPTY_GO = [0, 1, 2, 3, 6].map(i => PAGES[i]);
const TAB_ZH = {positions: '\u6301\u4ed3', orders: '\u59d4\u6258 \u8ba2\u5355', filled: '\u5df2\u6210\u4ea4 \u6210\u4ea4', cancelled: '\u5df2\u64a4\u9500 \u64a4\u5355'};
// Short display names only for settings that would clip beside their pane at 420 px; full names still match.
const SN = {
  nSystem: 'Notifications in the background',
  nHide: 'Balances out of notifications',
  'm-margin': 'IB margin warnings',
  bHistory: 'History requests (10 min)',
};
// Extra English|Chinese search words by pane id or setting key (no sg-); labels are read lazily from settings.js.
const EX = {
  general: '|\u901a\u7528', trading: '|\u4ea4\u6613', notifications: 'sound audio|\u901a\u77e5 \u58f0\u97f3 \u63d0\u793a\u97f3',
  privacy: 'lock|\u9690\u79c1 \u5b89\u5168 \u9501\u5c4f', connection: 'tws ib gateway|\u8fde\u63a5 \u7f51\u5173', budget: 'market data|\u6570\u636e\u989d\u5ea6 \u884c\u60c5', about: 'version update upgrade|\u5173\u4e8e \u7248\u672c \u66f4\u65b0 \u5347\u7ea7',
  theme: 'dark light auto theme|\u5916\u89c2 \u6df1\u8272 \u6d45\u8272', launchPage: 'startup|\u542f\u52a8', language: 'chinese english|\u8bed\u8a00 \u4e2d\u6587',
  timeZone: 'timezone|\u65f6\u533a \u65f6\u95f4', timeFormat: 'clock|\u65f6\u95f4\u683c\u5f0f \u65f6\u95f4', candles: 'hollow filled|\u8721\u70db\u56fe K\u7ebf',
  upDown: 'red green color|\u6da8\u8dcc\u989c\u8272', stripShow: '|\u663e\u793a\u884c\u60c5\u6761', stripMini: 'sparkline|\u8ff7\u4f60\u56fe\u8868', strip: '|\u884c\u60c5\u6761',
  ExportforanotherMac: 'backup|\u5bfc\u51fa', ImportfromanotherMac: 'restore|\u5bfc\u5165', hours: 'regular extended rth|\u4ea4\u6613\u65f6\u6bb5 \u65f6\u95f4',
  qtyMode: 'shares dollars risk|\u6570\u91cf\u5355\u4f4d', riskAmount: '|\u5355\u7b14\u98ce\u9669', tif: 'day gtc good till cancelled|\u65f6\u6548 \u65f6\u95f4',
  orderWords: '|\u8ba2\u5355\u63aa\u8f9e', arming: 'delay|\u786e\u8ba4\u5ef6\u8fdf', bracket: 'bracket stop loss|\u6b62\u635f \u6b62\u76c8',
  bracketStop: '|\u6b62\u635f\u8ddd\u79bb', bracketTarget: 'take profit|\u6b62\u76c8\u76ee\u6807', bracketStopType: 'stop limit|\u6b62\u635f\u7c7b\u578b',
  matrix: 'sound audio|\u901a\u77e5\u5185\u5bb9 \u58f0\u97f3 \u63d0\u793a\u97f3', 'm-fill': '|\u6210\u4ea4', 'm-order': '|\u4e0b\u5355 \u59d4\u6258', 'm-reject': '|\u62d2\u5355',
  'm-price': '|\u4ef7\u683c\u63d0\u9192', 'm-opt': '|\u671f\u6743\u98ce\u9669', 'm-conn': '|\u8fde\u63a5\u72b6\u6001', 'm-sys': '|\u7f51\u5173\u901a\u77e5', 'm-margin': '|\u4fdd\u8bc1\u91d1',
  nSystem: '|\u7cfb\u7edf\u901a\u77e5', nHide: 'hide privacy|\u9690\u85cf\u4f59\u989d', nKeep: '|\u672c\u5730\u4fdd\u7559', unlockWith: 'touch id pin lock|\u89e3\u9501 \u89e6\u63a7ID \u5bc6\u7801',
  pin: 'passcode password lock|PIN \u5bc6\u7801', lockAfter: 'timeout|\u81ea\u52a8\u9501\u5b9a \u9501\u5c4f \u65f6\u95f4', lockSound: 'audio|\u9501\u5c4f\u58f0\u97f3 \u58f0\u97f3',
  'll-box': '|\u9501\u5c4f\u80a1\u7968', host: 'ip tws gateway|\u4e3b\u673a', port: '4001 4002 7496 7497 paper live|\u7aef\u53e3', autoReconnect: 'retry|\u81ea\u52a8\u91cd\u8fde',
  viewOnly: 'read only|\u53ea\u8bfb', clientId: '|\u5ba2\u6237\u7aef\u7f16\u53f7', Serverversion: '|\u670d\u52a1\u5668\u7248\u672c', ReadOnlyAPI: 'view only|\u53ea\u8bfbAPI',
  Dailyrestart: '|\u6bcf\u65e5\u91cd\u542f\u65f6\u95f4', Datafarms: 'connected|\u6570\u636e\u8282\u70b9', USstocksandETFs: '|\u7f8e\u80a1 ETF',
  USoptionsOPRA: '|\u7f8e\u80a1\u671f\u6743', Indexes: '|\u6307\u6570', Orderbook: 'depth|\u76d8\u53e3', bLines: '|\u884c\u60c5\u7ebf\u8def',
  bDepth: '|\u6df1\u5ea6\u7ebf\u8def', bTicks: 'tape|\u9010\u7b14 \u5206\u65f6\u65f6\u95f4', bScanners: '|\u626b\u63cf\u5668', bHistory: '|\u5386\u53f2\u8bf7\u6c42',
  Finishedcandles: 'cache|K\u7ebf\u7f13\u5b58', Log: 'finder|\u65e5\u5fd7',
};
const dq = s => typeof document !== 'undefined' && document.querySelector(s);
const keyId = k => k.replace(/^sg-/, '');
const exOf = k => {const [ex, zh = ''] = (EX[k] || EX[keyId(k)] || '|').split('|'); return {ex, zh};};
const isZh = s => /[\u4e00-\u9fff]/.test(s), lo = s => String(s || '').toLowerCase();
const sw = (s, q) => !!s && lo(s).split(/[^a-z0-9\u4e00-\u9fff]+/).some(w => w.startsWith(q));
const keyOf = (A, id) => (KG.find(KA.menus(A), id) || {}).key || '';
const known = A => {
  const s = new Set(A.st.palette.recent);
  KA.positions(A).forEach(p => s.add(p.sym));
  ((A.st.lists && A.st.lists.items) || []).forEach(l => !l.scanner && (l.syms || []).forEach(x => s.add(x)));
  if (typeof KLL !== 'undefined' && KLL.BUILT) KLL.BUILT.forEach(b => s.add(b[0]));
  return s;
};
// Read settings lazily from parts/settings.js (PANES + blocks); match by name and EX only.
const readSet = A => {
  const SG = KA.parts.settings; if (!SG || !SG.PANES) return {panes: [], rows: []};
  return A.memo('pal.set', [A.st.prefs, A.st.conn, A.st.settings, A.st.locklist, A.st.acct], () => {
    const panes = [], rows = [];
    SG.PANES.forEach(([pid, pn]) => {
      const sub = 'Settings \u203a ' + pn;
      panes.push({id: 'pane:' + pid, kind: 'pane', pane: pid, name: pn, full: pn, label: sub, ...exOf(pid)});
      const add = (k, full) => {const sn = SN[k] || SN[keyId(k)] || full; rows.push({id: 'set:' + pid + ':' + k, kind: 'setting', pane: pid, rowK: k, name: sn, full, sub, ...exOf(k)});};
      SG.blocks(A, pid).forEach(b => {
        if (!b) return;
        if (b.isTheme) add(b.k, b.title);
        else if (b.isStrip) add(b.k, 'Market strip symbols');
        else if (b.isMatrix) {add(b.k, b.title); b.rows.forEach(m => m.label && add(m.k, m.label));}
        else if (b.isLockList) add(b.k, b.title);
        else if (b.isGroup) b.rows.forEach(r => {
          if (!r.label || r.isText || r.isLogin) return;
          add(r.k, r.isMeter ? r.label.replace(/(?::| ·)?\s+\d+\s+of\s+\d+.*$/, '') : r.label);
        });
      });
    });
    return {panes, rows};
  });
};
const mZh = (zh, q, m) => {
  const ws = zh.split(/\s+/).filter(Boolean);
  return ws[0] && ws[0].startsWith(q) ? [2, 0] : ws.slice(1).some(w => w.startsWith(q)) ? [2, 1] : zh.includes(q) ? [m, m === 2 ? 2 : 0] : null;
};
const mPlace = (it, q, zh) => (!zh && q.length < 2 ? null : zh ? mZh(it.zh, q, 2) : lo(it.name).startsWith(q) ? [2, 0] : sw(it.name, q) ? [2, 1] : null);
const mSet = (it, q, zh) => {
  if (!zh && q.length < 2) return null;
  if (zh) return mZh(it.zh, q, 4);
  const nl = lo(it.name), fl = lo(it.full);
  if (nl.startsWith(q) || fl.startsWith(q)) return [2, 0];
  if (sw(nl, q) || sw(fl, q)) return [2, 1];
  if (sw(it.ex, q)) return [4, 0];
  if (q.length >= 3 && (nl.includes(q) || fl.includes(q))) return [4, 1];
  return q.length >= 3 && lo(it.ex).includes(q) ? [4, 2] : null;
};
const symR = s => ({id: 'sym:' + s, kind: 'sym', sym: s});
const pick = (a, n) => a.sort((x, y) => x.s - y.s || x.kr - y.kr || x.i - y.i).slice(0, n).map(x => x.it);
const query = (A, text, rem) => {
  const t = String(text || '').trim();
  if (!t) return A.st.palette.recent.filter(s => KD.SY[s]).slice(0, 4).map(s => ({...symR(s), grp: 'Recent'}))
    .concat(EMPTY_GO.map(p => ({...p, key: keyOf(A, p.cmd), grp: 'Go To'})));
  const ql = lo(t), qu = t.toUpperCase(), zh = isZh(ql), kn = rem ? null : known(A);
  const raw = zh ? [] : KD.search(t, rem ? 8 : 60), syms = (kn ? raw.filter(r => kn.has(r.sym)) : raw).slice(0, 8).map(r => r.sym);
  const exact = syms[0] === qu ? symR(syms[0]) : null, more = (exact ? syms.slice(1) : syms).map(symR);
  const tabs = ((KA.parts.portfolio && KA.parts.portfolio.TABS) || []).map(([id, name]) => ({id: 'tab:' + id, kind: 'tab', tab: id, name, sub: 'Portfolio', icon: 'k-briefcase', kr: 1, zh: TAB_ZH[id] || ''}));
  const places = pick(PAGES.map(p => ({...p, key: keyOf(A, p.cmd)})).concat(tabs).map((it, i) => {const m = mPlace(it, ql, zh); return m && {it, i, kr: it.kr, s: m[1]};}).filter(Boolean), 5);
  const sg = readSet(A), s2 = [], s4 = [];
  sg.panes.concat(sg.rows).forEach((it, i) => {const m = mSet(it, ql, zh); if (m) (m[0] === 2 ? s2 : s4).push({it, i, kr: it.kind === 'pane' ? 0 : 1, s: m[1]});});
  const set2 = pick(s2, 6), set4 = pick(s4, Math.max(0, 6 - set2.length)), out = [];
  const add = (a, g) => a.forEach(x => out.push({...x, grp: g}));
  if (exact) out.push({...exact, grp: 'Symbols'});
  add(places, 'Go To'); add(set2, 'Settings'); add(more, exact ? 'More Symbols' : 'Symbols');
  add(set4, set2.length && more.length ? 'More Settings' : 'Settings');
  return out;
};
// Late answers (SEARCH.md §3): chosen row stays in place; late items belonging above it go directly under it.
const mergeLate = (prev, full, sel) => {
  const ci = sel ? prev.findIndex(r => r.id === sel) : -1;
  if (ci < 0) return {rows: full, sel: full.length ? full[0].id : null};
  const head = prev.slice(0, ci + 1), has = new Set(head.map(r => r.id)), fi = full.findIndex(r => r.id === sel);
  let sn = head.filter(r => r.kind === 'sym').length;
  const cap = a => a.filter(r => !has.has(r.id) && (r.kind !== 'sym' || ++sn <= 8));
  return {rows: head.concat(cap(fi >= 0 ? full.slice(0, fi) : full), cap(fi >= 0 ? full.slice(fi + 1) : [])), sel};
};
const reset = A => {A.after('pal.sym', 0, null); A.put('palette', {q: '', sel: null, ready: true, frozen: null});};
const close = A => {reset(A); A.do.pop(null);};
const see = (A, k, i) => A.after('pal.see', 0, () => {
  const res = dq('[data-k=pal-res]'); if (!res) return;
  if (!i) return void (res.scrollTop = 0);
  const el = res.querySelector('[data-k="' + k + '"]'); if (!el) return;
  const r = el.getBoundingClientRect(), c = res.getBoundingClientRect(), sc = c.width / res.offsetWidth || 1;
  if (r.top < c.top + 4 * sc) res.scrollTop -= (c.top + 4 * sc - r.top) / sc;
  else if (r.bottom > c.bottom - 4 * sc) res.scrollTop += (r.bottom - (c.bottom - 4 * sc)) / sc;
});
const runRow = (A, r) => {
  if (!r) return;
  if (r.kind === 'sym') {A.put('palette', s => ({recent: [r.sym, ...s.recent.filter(x => x !== r.sym)].slice(0, 4)})); close(A); return A.do.symbol(r.sym, {page: 'trade'});}
  const {nav, ui: {aux}, portfolio: pf} = A.st, k = r.kind, sg = KA.parts.settings, ax = aux && aux.id;
  const ap = (ax === 'settings' && aux.arg && aux.arg.pane) || 'general', cp = {data: 'budget', advanced: 'connection'}[ap] || ap;
  const here = k === 'go' ? ({settings: ax === 'settings', shortcuts: ax === 'settings.shortcuts', trade: nav.page === 'trade' && nav.view !== 'options'}[r.cmd] ?? nav.page === r.cmd)
    : k === 'tab' ? nav.page === 'portfolio' && ((pf && pf.tab) || 'positions') === r.tab : k === 'pane' && ax === 'settings' && cp === r.pane;
  close(A); if (here) return;
  if (k === 'go') A.cmd(r.cmd);
  else if (k === 'tab') {A.cmd('portfolio.tab', r.tab); if (A.st.nav.page !== 'portfolio') A.do.go('portfolio');}
  else sg && sg.reveal ? sg.reveal(A, r.pane, r.rowK || '') : A.do.settings(r.pane, r.rowK || '');
};
const onQ = (A, v) => {
  const S = A.st.palette, seq = S.seq + 1, t = String(v || '').trim(), d = t && S.delay > 0 && !isZh(t) ? S.delay : 0;
  A.after('pal.sym', 0, null);
  if (!t) return A.put('palette', {q: v, sel: null, seq, ready: true, frozen: null});
  const r0 = query(A, t, !d);
  A.put('palette', {q: v, sel: r0[0] ? r0[0].id : null, seq, ready: !d, frozen: null});
  if (d) A.after('pal.sym', d, () => {
    const p = A.st.ui.pop, c = A.st.palette; if (!p || p.id !== 'palette' || c.seq !== seq) return;
    const m = mergeLate(query(A, t, false), query(A, t, true), c.sel);
    A.put('palette', {ready: true, sel: m.sel, frozen: m.rows.map(r => ({id: r.id, grp: r.grp}))});
  });
};
const open = (A, el) => {reset(A); if (A.do.pop('palette', (el === undefined ? dq('[data-k=pal-field]') : el) || undefined)) A.after('pal.focus', 30, () => {const i = dq('[data-k=pal-in]'); if (i) {i.focus(); i.select();}});};
const rowsFor = A => {
  const S = A.st.palette, t = String(S.q || '').trim();
  if (!t || !S.ready) return query(A, t, !t);
  const full = query(A, t, true); if (!S.frozen) return full;
  const by = {}; query(A, t, false).concat(full).forEach(r => {by[r.id] = r;});
  return S.frozen.map(f => by[f.id] && {...by[f.id], grp: f.grp}).filter(Boolean);
};
const mk = (t, o) => ({isCap: t === 0, isSym: t === 1, isGo: t === 2, ...o});
const vals = A => {
  const S = A.st.palette, p = A.st.ui.pop, on = !!(p && p.id === 'palette');
  const v = {fcls: 'tb-search pal-f' + (on ? ' pal-hide' : ''), ftext: TEXT[0], fshort: SHORT[0], ftip: TEXT[0] + ' (⌘K)', open: e => open(A, e && e.currentTarget ? e.currentTarget : e)};
  if (!on) return {...v, pan: {on: false}};
  const list = rowsFor(A), bw = (A._r.root && A._r.root.offsetWidth) || 1440;
  const a = p.anchor || {x: Math.round(bw / 2 - 220), y: 32, w: 440}, w = Math.min(Math.max(a.w, 420), bw - 16), left = Math.max(8, Math.min(a.x, bw - 8 - w));
  const held = new Set(KA.positions(A).map(x => x.sym)), sel = S.sel, items = [], qt = String(S.q || '').trim();
  let lg = '', gi = 0;
  list.forEach((r, i) => {
    if (r.grp !== lg) {lg = r.grp; items.push(mk(0, {k: 'pal-g' + gi++, cap: r.grp, cls: 'pal-cap' + (items.length ? '' : ' first')}));}
    const cls = 'pal-row' + (sel != null && r.id === sel ? ' on' : ''), k = 'pal-r' + i, hover = () => {if (A.st.palette.sel !== r.id) A.put('palette', {sel: r.id});}, run = () => runRow(A, r);
    if (r.kind === 'sym') {
      const y = KD.SY[r.sym], q = A.q(r.sym), kd = KIND[y.type] || '';
      items.push(mk(1, {k, cls, hover, run, sym: r.sym, name: y.name, kind: kd, hasKind: !!kd, held: held.has(r.sym),
        last: q ? F.n(q.last, F.dp(r.sym)) : '—', pct: q ? F.pct(q.chgPct) : '', pctCls: 'num pal-pct ' + (q && q.chgPct >= 0 ? 'up' : 'down')}));
    } else items.push(mk(2, {k, cls, hover, run, icon: r.icon || 'k-gear', label: r.label || r.name, sub: r.sub || '', hasSub: !!r.sub, key: r.key || '', hasKey: !!r.key}));
  });
  return {...v, pan: {on: true, style: `left:${left}px;top:${a.y}px;width:${w}px`, q: S.q, sel, items, none: !!qt && !list.length, some: list.length > 0 || !!qt,
    noneText: !S.ready ? 'Searching…' : `Nothing matches \u201c${qt}\u201d.`, keep: e => {if (e && e.target && e.target.tagName !== 'INPUT' && e.preventDefault) e.preventDefault();}, onQ: e => onQ(A, e.target.value)}};
};
const key = (A, e) => {
  const p = A.st.ui.pop; if (!p || p.id !== 'palette') return false;
  const rows = rowsFor(A), n = rows.length, sel = A.st.palette.sel;
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    if (n) {const i = sel == null ? -1 : rows.findIndex(r => r.id === sel), j = e.key === 'ArrowDown' ? (i + 1) % n : i <= 0 ? n - 1 : i - 1; A.put('palette', {sel: rows[j].id}); see(A, 'pal-r' + j, j);}
    return true;
  }
  if (e.key === 'Enter') {const r = sel != null && rows.find(x => x.id === sel); if (r) runRow(A, r); return true;}
  return false;
};
KA.part('palette', {
  init: () => ({q: '', sel: null, recent: ['NVDA', 'TSLA', 'AAPL', 'SPY'], delay: 0, seq: 0, ready: true, frozen: null}),
  vals, key, search: (A, q, r) => query(A, q, r !== false), type: onQ, rows: rowsFor, run: runRow, settings: readSet, TEXT, SHORT, SHORTS: SN,
  cmd: (A, id) => (id === 'search' || id === 'find') && (open(A), true),
});
})();
