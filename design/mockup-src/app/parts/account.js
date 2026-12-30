/* Keel app kit, part "account": the account figures. Fragments tiles, detail, whatif, overlay. Options {layout: 'row'|'column'|'line'}.
   What If: on / move live in core's st.whatIf (A.do.whatIf, Trade › What If); the focus is core's selection (a position row).
   Selector for other parts and shells: KA.parts.account.scenario(A) → null | {move, focus, rows, total, netLiqAfter, excessLiquidityAfter, buyingPowerAfter, curve}.
   Slice st.account {moveText}. Popover id account.margin. Commands account.whatif, account.whatifReset, account.margin. CSS prefix ac- */
(() => {
const F = KD.fmt, H = KD.ACCOUNT_HELP, M = '−';
const sg = (v, d = 2) => (v == null ? '–' : F.sg(v, d)), nn = (v, d = 2) => (v == null ? '–' : F.n(v, d)), pnlCls = v => (v == null ? 'num' : v >= 0 ? 'num up' : 'num down');
const mv = v => (v > 0 ? '+' : v < 0 ? M : '') + F.n(Math.abs(v), 1) + '%';
// the stress test of KD for every whole move from -20 to +20 (KD's figures; Keel only sums the rows of one underlying)
let CURVE = null;
const curves = () => CURVE || (CURVE = (() => {const o = []; for (let m = -20; m <= 20; m++) o.push(KD.stress(m)); return o;})());
const focusSym = A => {const s = A.st.sel; if (!s || s.kind !== 'position') return null; const p = KA.positions(A).find(x => x.id === s.id); return p ? p.sym : null;};
const scenario = A => {
  const st = A.st, wi = st.whatIf, ac = KA.account(A);
  if (!wi.on || !ac.whatIf || ac.replay) return null;
  const sym = focusSym(A);
  return A.memo('account.scen', [ac.whatIf, sym, KA.positions(A)], () => {
    const s = ac.whatIf, P = KA.positions(A), tot = s.total || 0;
    const rows = s.rows.map(r => {const p = P.find(x => x.id === r.id), q = p ? p.qty * (p.mult || 1) : 0, last = p ? p.last : null;
      return {id: r.id, sym: r.sym, label: r.label, pnl: r.pnl, price: q && last != null ? last + r.pnl / q : null, share: tot ? (r.pnl / tot) * 100 : 0};});
    const curve = curves().map(c => ({move: c.movePct, pnl: sym ? c.rows.filter(r => r.sym === sym).reduce((a, r) => a + r.pnl, 0) : c.total}));
    return {move: s.movePct, focus: sym, rows, total: tot, netLiqAfter: s.netLiqAfter, excessLiquidityAfter: s.excessLiquidityAfter, buyingPowerAfter: s.buyingPowerAfter, curve};
  });
};
const setMove = (A, m) => {m = Math.max(-20, Math.min(20, Math.round(m * 2) / 2)); A.put('account', {moveText: null}); return A.do.whatIf({on: true, move: m});};
const level = (ex, nl) => {const r = nl ? ex / nl : 0; return r >= 0.25 ? ['comfortable', 'lvl'] : r >= 0.1 ? ['watch', 'lvl warn'] : ['low', 'lvl crit'];};
// measure one text string in the tile's font so 1-row layout only runs when every caption, figure and sub-line fits whole
let TX = null; const TW = new Map();
const tw = (txt, sz, wt, mono, ls) => {
  const s = String(txt || ''); if (!s) return 0;
  const k = wt + (mono ? 'm' : 'u') + sz + '|' + s; let w = TW.get(k);
  if (w == null) {
    if (!TX && typeof document !== 'undefined') TX = document.createElement('canvas').getContext('2d');
    if (TX) {TX.font = wt + ' ' + sz + 'px ' + (mono ? 'Menlo,"PingFang SC",monospace' : '-apple-system,"SF Pro Text","PingFang SC",sans-serif'); w = TX.measureText(s).width;}
    else w = s.length * sz * (mono ? 0.602 : 0.56);
    if (TW.size > 400) TW.clear(); TW.set(k, w);
  }
  return w + (ls ? s.length * ls * sz : 0);
};
const rowMode = (items, w) => {
  if (!(w > 0)) return '';
  const need = (t, i, hsz) => {
    const cap = tw(t.cap, 11, 400, false, 0), val = tw(t.val, i ? 18 : hsz, i ? 500 : 600, true, i ? 0 : -0.02);
    const sub = Math.max(t.hasSub ? tw(t.sub, 12, 400, true, 0) : 0, t.hasScen ? tw(t.scen, 12, 400, true, 0) : 0, t.bar ? 30 + tw(t.word, 11, 400, false, 0) : 0);
    return Math.ceil(Math.max(cap, val, sub)) + (i ? 25 : 16) + 2;
  };
  const fits = (hsz, f0) => {const tot = f0 + 5; return items.every((t, i) => need(t, i, hsz) <= w * ((i ? 1 : f0) / tot));};
  return fits(32, 1.52) ? '' : fits(28, 1.34) ? ' ac-h28' : w >= 590 ? ' ac-g3' : ' ac-g2';
};

// tiles: the six figures
const tiles = (A, o, ac, sc) => {
  const st = A.st, up = st.conn.up || ac.replay, frz = !up, pop = e => A.do.pop('account.margin', e), nl = ac.netLiq;
  const dayPct = nl && ac.dayPnl != null ? (ac.dayPnl / (nl - ac.dayPnl)) * 100 : null, exL = level(ac.excessLiquidity || 0, nl), share = nl && ac.excessLiquidity != null ? Math.max(0, Math.min(100, (ac.excessLiquidity / nl) * 100)) : 0;
  const lay0 = o.layout === 'line' ? 'ac-l-' : 'ac-', it = (k, cap, val, cls, help, x) => ({k: lay0 + k, cap, val, cls: cls + (x && x.dim ? ' ac-dim' : ''), tip: help, sub: '', subCls: 'ac-sub muted', hasSub: false, bar: false, barCls: '', barStyle: '', word: '', scen: '', hasScen: false, click: null, tcls: 'ac-t' + (x && x.hero ? ' ac-hero' : '') + (x && x.click ? ' ac-click' : ''), ...x});
  const scen = (v, f) => (sc && v != null ? {scen: '→ ' + f(v), hasScen: true} : {});
  const items = [
    it('netliq', 'Net liquidation', nn(nl), 'num ac-fig', H.netLiq, {hero: true, ...scen(sc && sc.netLiqAfter, nn)}),
    it('day', 'Day P&L', sg(ac.dayPnl), pnlCls(ac.dayPnl) + ' ac-fig', H.dayPnl, {card: !ac.replay && !!KA.parts.cards, dim: frz, sub: dayPct == null ? '' : F.pct(dayPct), hasSub: dayPct != null, subCls: 'ac-sub ' + pnlCls(ac.dayPnl), ...scen(sc && ac.dayPnl != null ? ac.dayPnl + sc.total : null, sg)}),
    it('unr', 'Unrealized', sg(ac.unrealized), pnlCls(ac.unrealized) + ' ac-fig', H.unrealized, {dim: frz, ...scen(sc && ac.unrealized != null ? ac.unrealized + sc.total : null, sg)}),
    it('real', 'Realized today', sg(ac.realized), pnlCls(ac.realized) + ' ac-fig', H.realized),
    it('excess', 'Excess liquidity', nn(ac.excessLiquidity), 'num ac-fig', H.excessLiquidity + ' Click for the margin outlook.', {click: pop, bar: ac.excessLiquidity != null, barCls: exL[1] + ' ac-bar', barStyle: 'width: ' + share.toFixed(1) + '%', word: ac.excessLiquidity != null ? exL[0] : '', ...scen(sc && sc.excessLiquidityAfter, nn)}),
    it('bp', 'Buying power', nn(ac.buyingPower), 'num ac-fig', H.buyingPower + ' Click for the margin outlook.', {click: pop, ...scen(sc && sc.buyingPowerAfter, nn)}),
  ];
  const stamp = ac.replay ? (F.isNY() ? 'As of ' + ac.asOf + ' on ' + F.dayLabel(st.replay.day) : 'As of ' + F.dateTime(st.replay.minute < 0 ? st.replay.day - 1 : st.replay.day, st.replay.minute < 0 ? st.replay.minute + 1440 : st.replay.minute, {tz: true})) + '. IB keeps no other figures for past days.' : frz ? A.T.frozenSince(st.conn.lostAt) : 'as of ' + ac.asOf + (st.acct === 'demo' ? '' : ' · IB updates these about every 3 minutes');
  const lay = o.layout === 'column' || o.layout === 'line' ? o.layout : 'row', rm = lay === 'row' ? rowMode(items, o.w) : '';
  return {cls: 'ac-tiles ac-' + lay + rm + (frz ? ' ac-frozen' : ''), items: lay === 'line' ? [{...items[0], cap: 'Net liq'}, {...items[1], hasSub: false}, {...items[4], cap: 'Excess liq', bar: false, tip: items[4].tip + ' Now: ' + items[4].word + '.'}] : items, stamp, stampCls: 'ac-stamp t-sub ' + (frz ? 'ac-warn' : 'muted'), line: lay === 'line', grid: lay !== 'line'};
};
const detail = (A, ac) => {
  const d = (k, cap, v, help) => ({k: 'ac-d-' + k, cap, val: v, tip: help});
  const cash = ac.cash;
  return {items: [
    d('cash', cash != null && cash < 0 ? 'Cash (margin loan)' : 'Cash', nn(cash), H.cash),
    d('stock', 'Stock value', nn(ac.stockValue), H.stockValue), d('option', 'Option value', nn(ac.optionValue), H.optionValue),
    d('im', 'Initial margin', nn(ac.initMargin), H.initMargin), d('mm', 'Maintenance margin', nn(ac.maintMargin), H.maintMargin),
    d('lev', 'Leverage', ac.leverage == null ? '–' : F.n(ac.leverage, 2) + '×', H.leverage), d('div', 'Accrued dividends', nn(ac.accruedDividends), H.accruedDividends),
  ]};
};
// the What If pane
const whatif = (A, ac, sc) => {
  const st = A.st, wi = st.whatIf, on = !!sc, m = wi.move, txt = st.account.moveText;
  if (!on) return {on: false, off: true, why: ac.replay ? 'What If works on today’s positions: go back to today first.' : '', open: () => A.do.whatIf({on: true})};
  return A.memo('account.wi', [sc, txt], () => {
    const pts = sc.curve, lo = Math.min(...pts.map(p => p.pnl)), hi = Math.max(...pts.map(p => p.pnl)), pad = (hi - lo) * 0.08 || 1, y0 = lo - pad, y1 = hi + pad;
    const X = v => ((v + 20) / 40) * 400, Y = v => 150 - ((v - y0) / (y1 - y0)) * 150;
    const d = pts.map((p, i) => (i ? 'L' : 'M') + X(p.move).toFixed(1) + ' ' + Y(p.pnl).toFixed(1)).join(' ');
    const cur = pts.reduce((a, p) => (Math.abs(p.move - m) < Math.abs(a.move - m) ? p : a), pts[0]);
    const curPnl = sc.focus ? sc.rows.filter(r => r.sym === sc.focus).reduce((a, r) => a + r.pnl, 0) : sc.total;
    const top = sc.rows.slice().sort((a, b) => Math.abs(b.pnl) - Math.abs(a.pnl)).slice(0, 4).map(r => ({k: 'ac-c-' + r.id, label: r.label, pnl: sg(r.pnl), cls: pnlCls(r.pnl), share: F.n(r.share, 0) + '%', pick: () => A.do.select('position', r.id), rcls: 'ac-crow' + (sc.focus && r.sym === sc.focus ? ' ac-cur' : '')}));
    const pct = (m + 20) / 40 * 100, setAt = (e, r) => setMove(A, ((e.clientX - r.left) / r.width) * 40 - 20);
    return {on: true, off: false, move: mv(m), moveText: txt != null ? txt : (m > 0 ? '+' : m < 0 ? M : '') + F.n(Math.abs(m), 1),
      title: sc.focus ? sc.focus + ' shares and options: P&L by market move' : 'Account P&L by market move',
      d, zeroY: 'M0 ' + Y(0).toFixed(1) + 'H400', curX: 'M' + X(m).toFixed(1) + ' 0V150', curLabel: sg(curPnl, 0), curCls: 'ac-curl ' + pnlCls(curPnl), curStyle: 'left: ' + pct.toFixed(1) + '%',
      yHi: sg(hi, 0), yLo: sg(lo, 0), fill: 'width: ' + pct.toFixed(1) + '%', knob: 'left: ' + pct.toFixed(1) + '%',
      top, after: [{k: 'nl', cap: 'Net liquidation', val: nn(sc.netLiqAfter)}, {k: 'ex', cap: 'Excess liquidity', val: nn(sc.excessLiquidityAfter)}, {k: 'bp', cap: 'Buying power', val: nn(sc.buyingPowerAfter)}],
      total: sg(sc.total), totalCls: pnlCls(sc.total) + ' ac-big',
      steps: [-10, -5, 5, 10].map(v => ({k: 'ac-m' + (v < 0 ? 'm' : 'p') + Math.abs(v), label: (v < 0 ? M : '+') + Math.abs(v) + '%', cls: 'seg-i' + (v === m ? ' on' : ''), pick: () => setMove(A, v)})),
      press: e => {const r = e.currentTarget.getBoundingClientRect(); setAt(e, r); A.drag(e, {threshold: 0, move: p => setAt(p.e, r)});},
      type: e => A.put('account', {moveText: e.target.value}),
      commit: () => {const t = st.account.moveText; if (t == null) return; const v = parseFloat(String(t).replace(M, '-').replace('%', '')); if (isFinite(v)) setMove(A, v); else A.put('account', {moveText: null});},
      keyDown: e => {if (e.key === 'Enter') {e.preventDefault(); const v = parseFloat(String(e.target.value).replace(M, '-').replace('%', '')); if (isFinite(v)) setMove(A, v);} else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {e.preventDefault(); setMove(A, m + (e.key === 'ArrowUp' ? 1 : -1) * (e.shiftKey ? 5 : 0.5));}},
      reset: () => setMove(A, 0), close: () => A.do.whatIf({on: false}),
      focus: sc.focus || '', hasFocus: !!sc.focus, allAcct: () => A.do.unselect()};
  });
};
const marginPop = (A, ac) => {
  const p = A.st.ui.pop; if (!p || p.id !== 'account.margin') return {on: false};
  const la = ac.lookAhead || {}, pe = ac.postExpiration || {}, dt = ac.dayTradesLeft;
  return {on: true, ...KA.place(A, {w: 320, h: 330}, {side: 'bottom', align: 'start'}),
    la: {title: 'Next margin change (IB look-ahead)', when: la.at ? (/^[A-Z]/.test(la.at) ? la.at : 'at ' + la.at) + ' ' + F.tzName() : '', val: nn(la.excessLiquidity), help: H.lookAhead},
    pe: {title: 'After the options expiring ' + (pe.label || 'Dec 18'), val: nn(pe.excess), help: H.postExpiration},
    cushion: ac.cushion == null ? '–' : F.n(ac.cushion * 100, 1) + '%', cushionHelp: H.cushion,
    trades: dt == null ? '–' : String(dt), tradesHelp: H.dayTradesLeft,
    next: ['Mon', 'Tue', 'Wed', 'Thu'].map((d, i) => ({k: 'ac-dt' + i, day: d, n: dt == null ? '–' : String(dt)})),
    stamp: 'Updated by IB about every 3 minutes · as of ' + ac.asOf, close: () => A.do.close('pop')};
};
KA.part('account', {
  init: () => ({moveText: null}),
  scenario,
  vals: (A, o) => {
    o = o || {};
    const ac = KA.account(A), sc = scenario(A);
    return A.memo('account.v.' + (o.layout || 'row'), [ac, sc, A.st.conn, A.st.ui.pop, A.st.account, A.st.whatIf, A.st.replay, F.timeKey(), o.w], () => ({
      tiles: tiles(A, o, ac, sc), detail: detail(A, ac), whatif: whatif(A, ac, sc), pop: marginPop(A, ac),
    }));
  },
  cmd: (A, id) => {
    if (id === 'account.whatif') return A.do.whatIf(), true;
    if (id === 'account.whatifReset') return setMove(A, 0), true;
    if (id === 'account.margin') return A.do.pop('account.margin', {x: 600, y: 140, w: 10, h: 10}), true;
    return false;
  },
  esc: A => (A.st.whatIf.on ? (A.do.whatIf({on: false}), true) : false),
});
})();
