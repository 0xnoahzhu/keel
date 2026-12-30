/* ==== r13/kinds/fill.js : kind 5, a fill (PANEL.md 3.2 row 5). ONE implementation for the kind board Q-P-Fill (its fixed row, f1: Sold 50 AAPL @ 222.80)
   and the prototype Q-Peek (any row of Portfolio › Filled, of any trade date; a stock's fill or an option's). Included after r13/panel.js.
   QK5(id, st, set, ctx) → the panel's model. Question: what exactly happened in this fill, and where in the day?
   ctx (all optional; a board gives none): tick, fills (every fill the list shows, newest date first; by default the board's two dates), rows (positions),
     go { replay, again, order, closePanel, open, drag, home }: what the commands and the title bar do (nothing by default) */
const QK5days = [0];   // IBKR gives the fills of today only (the owner, 2026-12-22)
const QK5list = () => QK5days.reduce((a, d) => a.concat(KD.FILLS[String(d)] || []), []);
function QK5(id, st, set, ctx) {
  ctx = ctx || {};
  const T = QP.clock(ctx), fm = KD.fmt, n2 = (v) => fm.n(v, 2), F = QP.F, go = ctx.go || {}, tick = ctx.tick || 0;
  const list = ctx.fills || QK5list(), f = list.find((x) => x.id === id);
  // an option's fill: the contract's name is the title, the stage is its underlying's chart (the option's price is no level on it)
  const opt = !KD.SY[f.sym], sym = opt ? f.und : f.sym, name = f.sym, y = KD.SY[sym], q = T.q(sym);
  const rows = ctx.rows || KD.positionRows(0), pos = opt ? rows.find((r) => r.kind === 'OPT' && (r.label === f.sym || r.id === f.posId)) : rows.find((r) => r.sym === sym && r.kind === 'STK');
  const si = T.si, mult = opt ? f.mult || 100 : 1;
  // rec: a trade from an imported statement. It names no venue and no order, and the days between the statement and today can be missing, so nothing is worked out from today's position
  const rec = f.source === 'statement', ended = { Ep: 'Expired', A: 'Assigned', Ex: 'Exercised' }[f.end], qn = f.qty % 1 ? String(f.qty) : fm.n(f.qty, 0);
  const sold = f.side === 'SLD', verb = ended || (sold ? 'Sold' : 'Bought'), ses = KD.HOURS[f.session] || KD.HOURS.regular, src = KD.SOURCES[f.source] || { label: f.source || '', note: '' }, tab = st.tab || 'overview';
  const td = f.tradeDay != null ? f.tradeDay : f.day, past = td !== T.td;
  const when = fm.hmIn(f.day, f.minute, { refDay: td }), gross = f.px * f.qty * mult, net = sold ? gross - f.commission : gross + f.commission, range = st.range || '1D';
  // the position just after this fill and just before it: today's position less the later fills of the same contract (Keel computes it)
  const t = (x) => x.day * 1440 + x.minute, later = list.filter((x) => x.sym === f.sym && t(x) > t(f)).reduce((a, x) => a + (x.side === 'SLD' ? -x.qty : x.qty), 0);
  const heldNow = pos ? pos.qty : 0, heldAfter = heldNow - later, heldBefore = heldAfter + (sold ? f.qty : -f.qty);
  const unit = opt ? (Math.abs(heldAfter) === 1 ? ' contract' : ' contracts') : ' shares', unitB = opt ? (Math.abs(heldBefore) === 1 ? ' contract' : ' contracts') : ' shares';
  // the fill's own 5-minute bar (of the underlying, for an option), and where its price sits in the day's Regular range so far
  const b5 = past ? KD.bars(sym, '5m', { day: td }) : T.bars5(sym), bar5 = b5.filter((b) => b.day === f.day && b.minute <= f.minute).pop() || b5[b5.length - 1], reg = KD.HOURS.regular;
  const sesTip = ses.label + ' session, ' + fm.hmIn(ses.start > ses.end ? td - 1 : td, ses.start) + ' to ' + fm.hmIn(td, ses.end, { tz: true });
  const atPx = opt ? KD.px(sym, f.day, f.minute) : f.px;

  // the stage: the fill is one moment, a dot at its time and price. Its time drops to the axis; its price runs as a line from the dot to the rail,
  // so the line begins exactly when the fill happened. 1D of an older fill is its own trade date.
  const levels = opt ? [] : [
    { id: 'fill', price: f.px, priceText: n2(f.px), tone: sold ? 'down' : 'up', label: verb + ' × ' + qn, l2: QP.away(f.px, q.last) + (f.venue ? ' · ' + f.venue : ''),
      span: { from: { day: f.day, minute: f.minute } } },
  ];
  levels.push({ id: 'last', price: q.last, priceText: n2(q.last), tone: 'last', label: 'Last', l2: (opt ? sym + ' · ' : '') + (past && range === '1D' ? 'today ' : si.label + ' · ') + T.hm });
  if (pos && !opt) levels.push({ id: 'avg', price: pos.avg, priceText: n2(pos.avg), tone: 'avg', label: 'Average cost', l2: QP.away(pos.avg, q.last) + ' · held ' + fm.n(heldNow, 0) });
  const markers = [{ day: f.day, minute: f.minute, price: atPx, tone: sold ? 'down' : 'up', label: verb + ' ' + when, dayLabel: verb + ' ' + (f.day === 0 ? 'today' : fm.dayLabel(f.day).split(', ')[1]) }];
  const series = QP.series(sym, range);
  if (range === '1D' && past) Object.assign(series, { bars: b5, past: true });
  const stage = QP.stage(Object.assign(series, { levels, markers }));

  const facts = QP.place([
    f.realized != null ? F.signed('Realized', f.realized, 2, { tip: rec ? 'As IBKR states it, first in, first out, after commission' : (pos && !opt ? 'Against the average cost ' + n2(pos.avg) + ', after commission' : 'Against the average cost, after commission') }) : F.text('Realized', 'None: it opened', { tone: 'muted' }),
    F.text(sold ? 'Net proceeds' : 'Net cost', n2(net), { tip: n2(gross) + (sold ? ' less ' : ' plus ') + 'commission ' + n2(f.commission) }),
    rec ? F.text('Amount', n2(gross)) : F.text('Venue', f.venue),
    F.text('Commission', n2(f.commission)),
    F.text('Session', ses.label, { tip: sesTip }),
    // R12: the bar is the Regular session's range (the 1D chart starts at the trade date's 8:00 PM and goes higher), so the label says so
    opt ? F.text(sym + ' then', n2(atPx), { tip: 'The underlying’s price at ' + when }) :
    !past ? F.range(reg.label + ' range', q.low, q.high, f.px, { tip: 'The dot is the fill, ' + n2(f.px) + ', not the last' })
      : F.range('Its 5-minute bar', bar5.l, bar5.h, f.px, { tip: 'Low and high of the bar from ' + fm.hmIn(bar5.day, bar5.minute, { refDay: td }) + '; the dot is the fill' }),
  ]);
  const details = [
    QP.group('Fill', [F.text('Side', verb), F.text('Quantity', qn + (opt ? (f.qty === 1 ? ' contract' : ' contracts') : ' shares')), F.text('Price', n2(f.px)), F.text('Time', fm.dateTime(f.day, f.minute, { tz: true })),
      F.text(sold ? 'Proceeds' : 'Cost', n2(gross)), F.text(sold ? 'Net of commission' : 'With commission', n2(net)), ...(rec ? [] : [F.text('Venue', f.venue)]), F.text('Session', ses.label, { tip: sesTip }),
      F.range('Its 5-minute bar' + (opt ? ' of ' + sym : '') + ', from ' + fm.hmIn(bar5.day, bar5.minute, { refDay: td }), bar5.l, bar5.h, atPx, { wide: true, tip: 'Low and high of that bar; the dot is the ' + (opt ? 'underlying at the fill' : 'fill') })]),
    ...(rec ? [] : [QP.group('Position', [F.text('Held before', fm.n(heldBefore, 0) + unitB), F.text('Held after', fm.n(heldAfter, 0) + unit),
      F.text('Average cost', pos ? n2(pos.avg) : 'None held'), f.realized != null ? F.signed('Realized on this fill', f.realized, 2) : F.text('Realized on this fill', 'None')], 'at ' + T.hm)]),
    QP.group('Record', [F.chip('Source', src.label, { tone: 'plain', icon: 'info' }), F.text('Trade date', fm.dayLabel(td)), F.sentence(src.note, { tone: 'muted' })]),
  ];
  const TABS = [['overview', 'Overview'], ['details', 'Details']];
  const foot = rec ? 'From an imported IBKR activity statement.' : 'This ' + (sold ? 'sale' : 'buy') + ' left ' + fm.n(heldAfter, 0) + ' ' + (opt ? name : sym) + ' held' + (pos && heldAfter ? ', average cost ' + n2(pos.avg) + '.' : '.');
  return {
    bodyH: 336, aria: 'Preview: ' + name + ', fill', bodyCls: 'qp-body scroll-y' + (tab === 'details' ? ' sc' : ''),
    bar: QP.bar({ glyph: 'check', title: name, kind: 'Fill', open: 'Replay this moment on Trade', close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs(TABS, st, set), on: QP.on(st, TABS.map((x) => x[0])),
    head: QP.head({ tick, sym, name: opt ? name : y.name, ans: verb + ' ' + qn + (ended ? '' : ' @ ' + n2(f.px)), word: f.day === 0 ? when : fm.dayShort(fm.toZone(f.day, f.minute).day) + ' ' + fm.hmIn(f.day, f.minute),
      say: (f.realized != null ? 'Realized ' + fm.sg(f.realized, 2) + ' · ' : '') + (f.venue ? f.venue + ' · ' : '') + 'commission ' + n2(f.commission) }),
    stage, facts, details,
    cmds: QP.cmds([
      { label: 'Replay This Moment', tip: 'Replay ' + sym + ' on Trade from ' + when, pick: go.replay },
      { label: sold ? 'Sell Again…' : 'Buy Again…', key: sold ? 'S' : 'B', tip: opt ? 'Open the ' + sym + ' option chain to ' + (sold ? 'sell' : 'buy') + ' it again' : (sold ? 'Sell ' : 'Buy ') + name + ' in the order window', pick: go.again },
      ...(rec ? [] : [{ label: 'Show Order', tip: 'Show the order this fill belongs to', pick: go.order }]),
    ], st, set),
    foot: QP.foot(foot),
  };
}
