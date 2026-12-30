/* ==== r13/kinds/index.js : kind 10, an index of the market strip, view only (PANEL.md 3.2 row 10). ONE implementation for the kind board Q-P-Index (SPX)
   and the prototype Q-Peek (SPX, NDX, RUT and VIX of the strip above the content; Left and Right walk the strip). Included after r13/panel.js.
   QK10(sym, st, set, ctx) → the panel's model (as QK1). ctx: go { proxy (open the ETF that follows it), open, closePanel, drag, home }. */
// a strip cell's change: an index rising is green, except one whose rise is bad news (KD.STRIP inverse: VIX), drawn red (the owner's decision)
const QK10tone = (c) => ((c.chg >= 0) !== !!c.inverse ? 'up' : 'down');
function QK10(SYM, st, set, ctx) {
  ctx = ctx || {};
  const T = QP.clock(ctx), fm = KD.fmt, F = QP.F, go = ctx.go || {}, y = KD.SY[SYM], q = T.q(SYM), dp = fm.dp(SYM), nn = (v) => fm.n(v, dp), tone = QK10tone;
  // the strip's cells at the clock's moment (a replay: each cell's quote then)
  const cells = KD.strip(ctx.tick || 0).map((c) => { if (T.live) return c; const x = T.q(c.sym); return x ? Object.assign({}, c, { last: x.last, chg: x.chg, chgPct: x.chgPct }) : c; });
  const proxy = y.proxy, pq = proxy ? T.q(proxy) : null;
  const vix = cells.find((c) => c.inverse), si = T.si, reg = KD.HOURS.regular, NM = T.minute;
  const levels = [
    { id: 'last', price: q.last, priceText: nn(q.last), tone: 'last', label: 'Last', l2: si.label + ' · ' + T.hm },
    { id: 'prev', price: q.prevClose, priceText: nn(q.prevClose), tone: 'plain', label: 'Prev. close', l2: QP.away(q.prevClose, q.last) },
  ];
  const stage = QP.stage(Object.assign(QP.series(SYM, st.range || '1D'), { levels }));
  // an index is calculated in the Regular session only: how much of it is left today
  const inReg = NM >= reg.start && NM < reg.end, left = reg.end - NM, done = (NM - reg.start) / (reg.end - reg.start) * 100;
  const hm = (m) => Math.floor(m / 60) + 'h ' + String(m % 60).padStart(2, '0') + 'm';
  const gap = q.open - q.prevClose;
  // the last two facts: the ETF that follows this index, and VIX (for VIX itself: its previous close, and SPX, the index it is computed from)
  const spx = cells.find((c) => c.sym === 'SPX');
  const cellFact = (c) => F.text(c.sym, fm.n(c.last, c.dp) + '  ' + QP.arrow(c.chg) + ' ' + fm.pct(c.chgPct), { tone: tone(c), tip: c.name + ' · previous close ' + fm.n(T.q(c.sym).prevClose, c.dp) });
  const facts = QP.place([
    F.text('Open', nn(q.open)),
    // no gap is neither a gain nor a loss: plain, without a sign (VIX opened at its previous close)
    Math.abs(gap) < Math.pow(10, -dp) / 2 ? F.text('Gap at the open', nn(0), { tip: 'Open against the previous close ' + nn(q.prevClose) })
      : F.signed('Gap at the open', gap, dp, { tip: 'Open against the previous close ' + nn(q.prevClose) }),
    F.meter(reg.label + ' session', inReg ? hm(left) + ' left' : 'Closed', inReg ? done : 0, { tip: 'An index is calculated ' + fm.hmIn(T.td, reg.start) + ' to ' + fm.hmIn(T.td, reg.end, { tz: true }) + ' only' }),
    F.range('52 weeks', y.week52Low, y.week52High, q.last, { tip: '52-week low and high; the dot is the last' }),
    proxy ? F.text(proxy, fm.n(pq.last, fm.dp(proxy)) + '  ' + QP.arrow(pq.chg) + ' ' + fm.pct(pq.chgPct), { tone: QP.dir(pq.chg), tip: KD.SY[proxy].name + ', the ETF Keel trades for this index' })
      : F.text('Previous close', nn(q.prevClose)),
    vix && vix.sym !== SYM ? cellFact(vix) : cellFact(spx),
  ]);
  const block = KD.parseOrder('Buy 1 ' + SYM).warnings.find((w) => w.level === 'block');
  const target = proxy || SYM;
  return {
    bodyH: 336, aria: 'Preview: ' + SYM + ', index, view only', bodyCls: 'qp-body scroll-y',
    bar: QP.bar({ glyph: 'chart-line', title: SYM, kind: 'Index', open: 'Open ' + target + ' on Trade', close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs([], st, set), on: { overview: true },
    head: QP.head({ tick: ctx.tick || 0, sym: SYM, name: y.name, ans: nn(q.last), word: QP.arrow(q.chg) + ' ' + fm.sg(q.chg, dp), wordTone: QK10tone({ chg: q.chg, inverse: SYM === (vix && vix.sym) }), pill: fm.pct(q.chgPct), pillTone: QK10tone({ chg: q.chgPct, inverse: SYM === (vix && vix.sym) }),
      quote: 'side', say: proxy ? 'View only · ' + proxy + ' follows this index' : 'View only · no ETF in Keel follows it' }),
    stage, facts,
    cmds: QP.cmds([{ label: 'Open ' + target, tip: proxy ? 'Open ' + proxy + ' on Trade' : 'Open the ' + SYM + ' chart on Trade, view only', pick: go.proxy }], st, set),
    foot: QP.foot(block ? (proxy ? block.text.replace('its ETF', proxy) : block.text.split('. ')[0] + '.') : ''),
  };
}
