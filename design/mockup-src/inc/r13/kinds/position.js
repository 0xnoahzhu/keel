/* ==== r13/kinds/position.js : kind 1, a stock position (PANEL.md 3.2 row 1). ONE implementation for the kind board Q-P-Position (its fixed row, NVDA)
   and the prototype Q-Peek (any stock row of Portfolio › Positions, and the gallery's position tiles). Included after r13/panel.js.
   QK1(id, st, set, ctx) → the panel's model: aria, bodyH, bodyCls, bar, tabs, on, head, stage, facts, details, book, news, newsSrc, cmds, foot.
   st: { tab, range, menu }; set(patch) changes it.  ctx (all optional; a board gives none): tick (the quotes' tick, 0 by default),
     rows    the position rows (KD.positionRows(0) by default; the prototype gives the core's, with this session's orders)
     alerts  the alerts (KD.ALERTS by default)
     go      { add, reduce, close, options, stop, modifyStop(order), alert, open, closePanel, drag, home }: what the commands and the title bar do (nothing by default)
     cost    the diluted cost of the row (KA.parts.portfolio.costs(A)[id]); without it the head gives the share of net liquidation
     at, q   the prototype's replay moment and its quotes (QP.clock); a board gives neither: the live moment */
const QKO = {
  // 'Sell stop' from an order, and its title 'Sell stop 172.00'
  word: (o) => (o.side === 'SELL' ? 'Sell' : 'Buy') + ' ' + ({ STP: 'stop', LMT: 'limit', MKT: 'market', STP_LMT: 'stop limit', TRAIL: 'trailing stop', MOC: 'market on close', LOC: 'limit on close' }[o.type] || String(o.type || '').toLowerCase()),
  title: (o) => o.title || QKO.word(o) + (o.px != null ? ' ' + KD.fmt.n(o.px, 2) : ''),
  live: (o) => !o.status || /^(PendingSubmit|PreSubmitted|Submitted|ApiPending)$/.test(o.status),
  // the protective stop that works for a position (a stop, stop limit or trailing order on the side that closes it), or null; and what the command for it is called:
  // one function for the More menu below and for the menu Trade of the prototype
  stopOf: (pos) => (pos.orders || []).find((o) => QKO.live(o) && o.side === (pos.qty >= 0 ? 'SELL' : 'BUY') && /^(STP|TRAIL)/.test(o.type)) || null,
  stopLabel: (pos) => (pos && QKO.stopOf(pos) ? 'Modify Stop…' : 'Add Stop…'),
  lc: (s) => (s ? s.charAt(0).toLowerCase() + s.slice(1) : 'working'),
};
function QK1(id, st, set, ctx) {
  ctx = ctx || {};
  const fm = KD.fmt, n2 = (v) => fm.n(v, 2), F = QP.F, go = ctx.go || {};
  const T = QP.clock(ctx), rows = ctx.rows || KD.positionRows(0), pos = rows.find((r) => r.id === id), SYM = pos.sym, q = T.q(SYM), y = KD.SY[SYM];
  const ords = (pos.orders || []).filter(QKO.live), ord = ords[0], long = pos.qty >= 0, held = long ? 'Held' : 'Short';
  const alerts = (ctx.alerts || KD.ALERTS).filter((a) => a.sym === SYM && a.on);
  const si = T.si, reg = KD.HOURS.regular, tab = st.tab || 'overview';
  // what a sell order on this position does to it against cost if it fills (a buy adds to it: no consequence line)
  const ifFill = (o) => (o.side === 'SELL' && long ? (o.px - pos.avg) * Math.min(o.qty, pos.qty) : null);
  const levels = alerts.map((a) => ({ id: 'alert-' + a.id, price: a.px, priceText: n2(a.px), tone: 'warn', icon: 'bell', label: 'Alert ' + a.op, l2: QP.away(a.px, q.last) }))
    .concat([{ id: 'last', price: q.last, priceText: n2(q.last), tone: 'last', label: 'Last', l2: si.label + ' · ' + T.hm },
      { id: 'avg', price: pos.avg, priceText: n2(pos.avg), tone: 'avg', label: 'Average cost', l2: QP.away(pos.avg, q.last) }])
    .concat(ords.filter((o) => o.px != null).map((o) => { const v = ifFill(o);
      return Object.assign({ id: 'ord-' + o.id, price: o.px, priceText: n2(o.px), tone: o.side === 'SELL' ? 'down' : 'up', label: QKO.word(o) + ' × ' + fm.n(o.qty, 0), l2: QP.away(o.px, q.last) + ' · ' + QKO.lc(o.state) },
        v == null ? {} : { l3: n2(v) + ' against cost', l3Tone: QP.dir(v) }); }));
  const stage = QP.stage(Object.assign(QP.series(SYM, st.range || '1D'), { levels }));
  const facts = QP.place([
    F.text('Market value', n2(pos.marketValue)),
    F.signed('Day P&L', pos.dayPnl, 2),
    F.meter('Share of net liq.', fm.n(pos.pctNetLiq, 1) + '%', pos.pctNetLiq),
    F.text('Volume', fm.vol(q.volume), { note: QP.usualPct(SYM, ctx.tick || 0) + '% of a usual day', tip: 'Since ' + fm.hmIn(T.td - 1, KD.HOURS.early.start) + ', against a usual whole day' }),
    ord ? F.chip(ords.length > 1 ? 'Orders' : 'Order', QKO.title(ord) + ' × ' + fm.n(ord.qty, 0) + (ords.length > 1 ? ' +' + (ords.length - 1) : ''), { icon: ord.side === 'SELL' ? 'arrow-down-right' : 'arrow-up-right' })
      : F.text('Order', 'None working', { tone: 'muted' }),
    F.range(reg.label + ' range', q.low, q.high, q.last, { tip: 'High and low of the ' + reg.label + ' session, ' + fm.hmIn(T.td, reg.start) + ' to ' + fm.hmIn(T.td, reg.end, { tz: true }) }),
  ]);
  const night = KD.hiLo(T.bars5(SYM)), ex = { NASDAQ: 'Nasdaq', NYSE: 'NYSE', ARCA: 'NYSE Arca' }[y.primaryExchange] || y.primaryExchange;
  const v0 = ord ? ifFill(ord) : null;
  const details = [
    QP.group('Position', [F.text('Quantity', (long ? '' : 'Short ') + fm.n(Math.abs(pos.qty), 0) + ' shares'), F.text('Average cost', n2(pos.avg)), F.text('Cost basis', n2(pos.avg * pos.qty)), F.signed('Unrealized', pos.unrealized, 2, { pct: pos.unrealizedPct })]
      .concat(v0 == null ? [] : [F.signed('Against cost, if the ' + QKO.word(ord).split(' ').slice(1).join(' ') + ' fills at ' + n2(ord.px), v0, 2, { wide: true })])),
    QP.group('Quote', [F.text('Bid × ask', n2(q.bid) + ' × ' + n2(q.ask)), F.text('Sizes', fm.n(q.bidSize, 0) + ' × ' + fm.n(q.askSize, 0)), F.text('Open', n2(q.open)), F.text('Previous close', n2(q.prevClose)),
      F.text(reg.label + ' range', n2(q.low) + ' – ' + n2(q.high)), F.text('Since ' + fm.hmIn(T.td - 1, KD.HOURS.early.start), n2(night.lo) + ' – ' + n2(night.hi)), F.text('VWAP', n2(q.vwap)), F.text('Last size', fm.n(q.lastSize, 0))]),
  ].concat(ords.map((o, i) => QP.group(ords.length > 1 ? 'Order ' + (i + 1) + ' of ' + ords.length : 'Order on this position', [F.text('Order', QP.nb(o.sentence || QKO.title(o) + ' × ' + fm.n(o.qty, 0)), { wide: true, tall: true }),
    F.text('State', o.state || 'Working'), F.text('Placed', (o.placed || 'today') + (o.ibId ? ' · IB id ' + o.ibId : '')),
    F.text('Note', (KD.ORDER_STATES[o.status] || {}).note || o.stateNote || '', { wide: true, tall: true })])))
  .concat([QP.group('Symbol', [F.range('52-week range', y.week52Low, y.week52High, q.last, { tick: pos.avg, wide: true, tip: 'The dot is the last price, the tick the average cost' }),
      F.text('Implied volatility', (y.optionImpliedVol * 100).toFixed(1) + '%'), F.text('Historical volatility', (y.historicalVol * 100).toFixed(1) + '%'),
      F.text('Next dividend', y.dividend ? y.dividend.nextAmount.toFixed(2) + ' on ' + y.dividend.nextDate : 'No dividend'), F.text('Earnings', y.earnings ? y.earnings.short + ', ' + y.earnings.when + ' (est.)' : 'None given'),
      F.text('Shortable shares', fm.vol(y.shortableShares)), F.text('Exchange', ex)])]);
  // the diluted cost (r13/DILUTED-COST.md): beside the average cost in the head, and how it came about under Position in Details; a board without ctx.cost has neither
  const tc = ctx.cost;
  if (tc) details.splice(1, 0, QP.group(tc.ok ? 'How the diluted cost came about' : 'Diluted cost', [], tc.ok ? tc.since : '', { lines: tc.lines, say: tc.ok ? tc.say : tc.why }));
  const TABS = [['overview', 'Overview'], ['book', 'Book'], ['news', 'News'], ['details', 'Details']], n = fm.n(Math.abs(pos.qty), 0);
  const sells = ords.filter((o) => o.side === 'SELL');
  // More: the position's protective stop. With one working, Modify Stop… opens it; without, Add Stop… opens a new stop order. (A stop AND a target on a held
  // position would be an OCA pair of two orders, which the order window cannot build yet: PANEL.md 3.1 row 1.)
  const stopOrd = QKO.stopOf(pos), stopLabel = QKO.stopLabel(pos);
  const stopPick = stopOrd ? go.modifyStop && (() => go.modifyStop(stopOrd)) : go.stop;
  const foot = sells.length === 1 ? 'Closing cancels ' + QKO.title(sells[0]) + ' × ' + fm.n(sells[0].qty, 0) + '.' : sells.length > 1 ? 'Closing cancels the ' + sells.length + ' sell orders on ' + SYM + '.'
    : ord ? 'Working on ' + SYM + ': ' + QKO.title(ord) + ' × ' + fm.n(ord.qty, 0) + '.' : 'No working order on ' + SYM + '.';
  return {
    bodyH: 336, aria: 'Preview: ' + SYM + ', position', bodyCls: 'qp-body scroll-y' + (tab === 'details' ? ' sc' : ''),
    bar: QP.bar({ glyph: 'briefcase', title: SYM, kind: 'Position', open: 'Open ' + SYM + ' on Trade', close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs(TABS, st, set), on: QP.on(st, TABS.map((t) => t[0])),
    head: QP.head({ tick: ctx.tick || 0, sym: pos.sym, name: pos.name, ans: fm.sg(pos.unrealized, 2), tone: QP.dir(pos.unrealized), word: 'unrealized', pill: fm.pct(pos.unrealizedPct), pillTone: QP.dir(pos.unrealizedPct),
      say: held + ' ' + n + ' @ ' + n2(pos.avg) + ' · ' + (tc ? '' : fm.n(pos.pctNetLiq, 1) + '% of net liquidation'), cost: tc ? { text: 'Diluted cost ' + tc.text, pick: () => set({ tab: 'details' }) } : null }),
    stage, facts, details, book: QP.book(SYM), news: QP.news(SYM, 6), newsSrc: 'Headlines from the news providers of the account.',
    cmds: QP.cmds([   // one letter, one side: B always buys and S always sells, so a short position adds with S and reduces with B
      { label: 'Add…', key: long ? 'B' : 'S', tip: (long ? 'Buy more ' : 'Sell more ') + SYM + ' in the order window', pick: go.add },
      { label: 'Reduce…', key: long ? 'S' : 'B', tip: (long ? 'Sell part of the ' : 'Buy back part of the ') + n + ' shares in the order window', pick: go.reduce },
      { label: 'Close Position…', key: 'C', tip: (long ? 'Sell all ' : 'Buy back all ') + n + ' shares: the review opens', pick: go.close },
      { label: 'Options', key: 'O', tip: 'Open the ' + SYM + ' option chain', pick: go.options },
    ], st, set, { more: go.stop || go.alert ? [{ label: stopLabel, pick: stopPick }, { label: 'Alert…', pick: go.alert }] : [stopLabel, 'Alert…'] }),
    foot: QP.foot(foot),
  };
}
