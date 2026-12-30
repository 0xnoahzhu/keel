/* ==== r13/kinds/order.js : kind 4, a working order (PANEL.md 3.2 row 4). ONE implementation for the kind board Q-P-Order (its fixed row, o2: Buy 200 AMD limit 134.00)
   and the prototype Q-Peek (any row of Portfolio › Orders, and the Orders gallery's tiles). Included after r13/panel.js.
   QK4(id, st, set, ctx) → the panel's model. Question: where is my order against the market, and when can it fill?
   ctx (all optional; a board gives none): tick (0 by default), orders (KD.ORDERS by default; the prototype gives the core's book), rows (KD.positionRows(0)),
     go { modify, cancel, trade, closePanel, open, drag, home }: what the commands and the title bar do (nothing by default) */
// minutes → "6 h 8 min"
const QK4dur = (m) => { const h = Math.floor(m / 60), r = Math.round(m % 60); return (h ? h + ' h ' : '') + (r || !h ? r + ' min' : '').trim(); };
function QK4(id, st, set, ctx) {
  ctx = ctx || {};
  const T = QP.clock(ctx), fm = KD.fmt, n2 = (v) => fm.n(v, 2), F = QP.F, go = ctx.go || {}, tick = ctx.tick || 0;
  const orders = ctx.orders || KD.ORDERS, o = orders.find((x) => x.id === id), d = KD.describeOrder(o, tick), sym = o.sym, y = KD.SY[sym], q = T.q(sym);
  const pos = (ctx.rows || KD.positionRows(0)).find((r) => r.sym === sym && r.kind === 'STK'), si = T.si, NM = T.minute;
  const th = KD.TRADING_HOURS.find((h) => h.key === o.hours) || KD.TRADING_HOURS[0], tif = KD.TIFS.find((t) => t.id === o.tif) || { label: o.tif || 'Day', note: '' };
  const stt = KD.ORDER_STATES[o.status] || { note: d.stateNote || '' }, ot = KD.ORDER_TYPES.find((t) => t.id === o.type) || { word: String(o.type || '').toLowerCase(), label: String(o.type || '') };
  const buy = o.side === 'BUY', side = buy ? 'Buy' : 'Sell', tone = buy ? 'up' : 'down', left = o.qty - (o.filled || 0), tab = st.tab || 'overview';
  // an option or a combination order: its price is the option's (or the net), not a level on the stock's chart
  const opt = !!(o.legs || o.kind === 'opt' || o.opt), mult = opt ? o.mult || 100 : 1;
  // an option order has the hours of its own contract, not the stock's sessions (KD.optionHours, docs/HOURS-SPEC.md)
  const ox = opt ? KD.optionHours(sym) : null, oxt = !!ox && ox.ext && o.hours === 'extended', win = ox ? (oxt ? [[450, 565], [570, 975]] : [[570, ox.close]]) : null;
  // the price that decides it: a stop (and a stop limit) is decided by its stop price, a limit by its limit; a market order has none
  const stop = /^(STP|TRAIL)/.test(String(o.type || '')), px = opt ? null : o.px != null ? o.px : null, pw = stop ? 'stop' : 'limit';
  // which way the market must move for it to work: a buy limit or a sell stop waits for a lower price, a sell limit or a buy stop for a higher one
  const dn = buy !== stop;

  // since it was placed: the 5-minute bars from the placing moment on (an order placed before this trade date: the daily bars of the days between, then today's 5-minute bars).
  // The closest the price has come to its price (waiting for lower: the lowest low)
  const t0 = (o.day || 0) * 1440 + (o.minute != null ? o.minute : NM), b5 = T.bars5(sym), tdStart = b5[0].day * 1440 + b5[0].minute;
  const daysBefore = t0 < tdStart ? KD.bars(sym, '1D', { count: Math.min(252, 2 - (o.day || 0)) }).filter((b) => b.day >= (o.day || 0) && b.day * 1440 + b.minute < tdStart).map((b) => Object.assign({ daily: true }, b)) : [];
  const since0 = daysBefore.concat(b5.filter((b) => b.day * 1440 + b.minute + 5 > t0)), since = since0.length ? since0 : b5.slice(-1);
  const near = since.reduce((a, b) => (dn ? (b.l < a.l ? b : a) : (b.h > a.h ? b : a)), since[0]), nearPx = dn ? near.l : near.h, gap = px == null ? 0 : Math.abs(nearPx - px);
  const nearAt = near.daily ? 'on ' + fm.dayLabel(near.day).split(', ')[1] : 'at ' + fm.hmIn(near.day, near.minute, { refDay: T.td });

  // when can it fill: the order's covered sessions on this trade date (KD.coverage) and the time left in them today
  const cov = KD.coverage(o.hours || 'regular', undefined, undefined, undefined, o.tif), nowIn = cov.find((g) => cov.nowAt != null && cov.nowAt >= g.from && cov.nowAt < g.to);
  const until = win ? win[win.length - 1][1] : th.until;
  const workMin = win ? win.reduce((a, w) => a + w[1] - w[0], 0) : cov.filter((g) => g.covered).reduce((a, g) => a + g.hoursLong * 60, 0), endMin = until - NM;
  const leftMin = (win ? win.some((w) => NM >= w[0] && NM < w[1]) : nowIn && nowIn.covered) ? Math.max(0, endMin) : 0;

  // if it fills: the position afterwards (Keel computes it); a market order at the last price
  const fpx = o.px != null ? o.px : q.last;
  const after = opt ? null : pos ? pos.qty + (buy ? left : -left) : (buy ? left : -left);
  const avgAfter = pos && buy ? (pos.avg * pos.qty + fpx * left) / (pos.qty + left) : pos ? pos.avg : fpx;

  // the stage: the order's line starts where the order was placed (before that there was no order); the dot at the closest point drops its stem through it
  const levels = [{ id: 'last', price: q.last, priceText: n2(q.last), tone: 'last', label: 'Last', l2: si.label + ' · ' + T.hm }];
  if (px != null) levels.push({ id: 'limit', price: px, priceText: n2(px), tone, label: side + ' ' + ot.word + ' × ' + fm.n(o.qty, 0), l2: QP.away(px, q.last) + ' · ' + d.state.toLowerCase(),
    l3: 'closest ' + n2(gap) + ' ' + (dn ? 'above' : 'below'), span: { from: { day: o.day || 0, minute: o.minute != null ? o.minute : NM } } });
  if (pos) levels.push({ id: 'avg', price: pos.avg, priceText: n2(pos.avg), tone: 'avg', label: 'Average cost', l2: QP.away(pos.avg, q.last) + ' · held ' + fm.n(pos.qty, 0) });
  // markers: where it was placed and, on 1D, the closest point (its dotted stem crosses the line: the gap still to go). On the longer ranges these moments
  // crowd the last bars, so only the placing is marked there
  const range = st.range || '1D', od = o.day || 0, om = o.minute != null ? o.minute : NM, series = QP.series(sym, range), s0 = series.bars[0];
  // a moment is marked only where the range shows it (an order placed on Nov 18 has no Placed mark on 1D)
  const shows = (d, m) => !s0 || d * 1440 + m >= s0.day * 1440 + (series.interval === '1D' || range === '1M' || range === '1Y' ? 0 : s0.minute);
  const markers = shows(od, om) ? [
    { day: od, minute: om, price: KD.px(sym, od, om), tone: 'plain', label: 'Placed ' + fm.hmIn(od, om, { refDay: T.td }), dayLabel: 'Placed ' + (od === 0 ? 'today' : fm.dayLabel(od).split(', ')[1]) },
  ] : [];
  // the tag sits on the time axis, so it names the moment; the price and the gap are on the rail (l3) and on Details
  if (range === '1D' && px != null && !near.daily) markers.push({ day: near.day, minute: near.minute, price: nearPx, tone: 'accent', label: 'Closest ' + fm.hmIn(near.day, near.minute, { refDay: T.td }) });
  const stage = QP.stage(Object.assign(series, { levels, markers }));

  // a buy limit fills against the ask, a sell limit against the bid: that side's distance to the limit (the pill already says Working). A stop is triggered by the last price.
  const mkt = stop ? q.last : buy ? q.ask : q.bid, mktWord = stop ? 'Last' : buy ? 'Ask' : 'Bid';
  const cost = fpx * left * mult;
  const facts = QP.place([
    px != null ? F.text(mktWord + (dn ? ' above' : ' below') + ' the ' + pw, n2(Math.abs(mkt - px)),
      { tip: mktWord + ' ' + n2(mkt) + ' at ' + T.hm + '; it can ' + (stop ? 'trigger' : 'fill') + ' once the ' + mktWord.toLowerCase() + ' reaches ' + n2(px) })
      : F.text(opt ? 'Price' : 'Price now', opt ? (o.px != null ? n2(o.px) : 'Market') : n2(mkt), { tip: opt ? 'The order’s price for the option' : 'A market order fills at the price there is' }),
    F.text('Placed', o.placed || 'Today', { tip: o.ibId ? 'IB order id ' + o.ibId : 'Sent from Keel in this session' }),
    F.text('Trading hours', d.hoursText, { mark: d.hoursMark, tip: ox ? (oxt ? 'Regular hours, also ' + fm.span(0, 450, 0, 565, { sep: ' to ' }) + ' and until ' + fm.hmIn(0, 975, { tz: true }) : ox.regular) : th.hint }),
    F.meter('Can still fill today', leftMin ? QK4dur(leftMin) : 'Not now', workMin ? leftMin / workMin * 100 : 0,
      { tip: leftMin ? 'Its hours end at ' + fm.hmIn(T.td, until, { tz: true, refDay: T.td }) + ' on this trade date' : 'Outside its trading hours now' }),
    F.text(buy ? (o.px != null ? 'Cost at the ' + pw : 'Cost at the last') : (o.px != null ? 'Proceeds at the ' + pw : 'Proceeds at the last'), n2(cost)),
    opt ? F.text('Filled', fm.n(o.filled || 0, 0) + ' of ' + fm.n(o.qty, 0))
      : F.text('After a fill', fm.n(after, 0) + ' @ ' + n2(avgAfter), { tip: 'The position and its average cost if all ' + fm.n(left, 0) + ' fill at ' + n2(fpx) }),
  ]);

  let wi = null; try { wi = opt ? null : KD.whatIf(o); } catch (e) { wi = null; }
  const reg = KD.HOURS.regular;
  const details = [
    QP.group('Order', [F.sentence(d.sentence), F.text('IB order id', o.ibId ? String(o.ibId) : 'Not yet'), F.text('Placed', o.placed || 'Today'),
      F.text('Time in force', tif.label, { tip: tif.note }), F.text('State', d.state, { tip: stt.note })]),
    QP.group('Trading hours', [F.sentence(ox ? KD.optionStatus(sym, o.hours || 'regular', 0, NM) : KD.hoursStatus(o.hours || 'regular', o.tif)), F.sentence(KD.HOURS.sentences.work, { tone: 'muted' })], th.label, ox ? {} : { cov: QP.coverage(o.hours || 'regular') }),
    QP.group('Against the market', [F.text('Last', n2(q.last)), F.text('Bid × ask', n2(q.bid) + ' × ' + n2(q.ask))].concat(px == null ? [] : [
      F.text('From the last price', n2(Math.abs(px - q.last)), { note: QP.away(px, q.last), wide: true }),
      F.text('Closest since placed', n2(nearPx), { note: n2(gap) + ' ' + (dn ? 'above' : 'below') + ' the ' + pw + ', ' + nearAt, wide: true })]).concat([
      F.range(reg.label + ' range', q.low, q.high, q.last, { wide: true, tip: 'High and low of the ' + reg.label + ' session; the dot is the last price' })]), 'at ' + T.hm),
    QP.group('If it fills', (opt ? [] : [F.text('Position', fm.n(after, 0) + ' shares'), F.text('Average cost', n2(avgAfter))]).concat([
      F.text(buy ? 'Cost' : 'Proceeds', n2(cost))]).concat(wi ? [F.text('Commission, IB est.', n2(wi.commissionMin) + ' – ' + n2(wi.commissionMax), { tip: 'IB\u2019s estimate from the order preview (what-if)' })] : [])),
  ];

  const TABS = [['overview', 'Overview'], ['details', 'Details']];
  const pend = KD.ORDER_STATES.PendingCancel ? KD.ORDER_STATES.PendingCancel.note.replace(/^It/, 'it') : 'it may still fill until IBKR confirms.';
  return {
    bodyH: 336, aria: 'Preview: ' + sym + ', working order', bodyCls: 'qp-body scroll-y' + (tab === 'details' ? ' sc' : ''),
    bar: QP.bar({ glyph: 'clock', title: sym, kind: 'Working order', open: 'Show this order on Orders', close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs(TABS, st, set), on: QP.on(st, TABS.map((t) => t[0])),
    head: QP.head({ tick, sym, name: y.name, ans: side + ' ' + fm.n(o.qty, 0) + (o.px != null ? ' @ ' + n2(o.px) : ''), word: ot.word, pill: d.state, pillTone: 'accent',
      say: tif.label + ' · ' + d.hoursText + ' · ' + fm.n(o.filled || 0, 0) + ' of ' + fm.n(o.qty, 0) + ' filled' }),
    stage, facts, details,
    cmds: QP.cmds([
      { label: 'Modify…', tip: 'Change the price or the quantity in the order window', pick: go.modify },
      { label: 'Cancel Order…', tip: 'Ask IB to cancel it; you confirm first', pick: go.cancel },
      { label: 'Open on Trade', tip: 'Open ' + sym + ' on Trade', pick: go.trade },
    ], st, set),
    foot: QP.foot('After Cancel Order…, ' + pend),
  };
}
