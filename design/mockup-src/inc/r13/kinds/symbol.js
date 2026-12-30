/* ==== r13/kinds/symbol.js : kind 3, a stock or ETF (PANEL.md 3.2 row 3). ONE implementation for the kind board Q-P-Symbol (AMZN in Mine, not held)
   and the prototype Q-Peek (any row of the sidebar's lists and of the Trade page's list). Included after r13/panel.js; the board adds r13/kinds/booknews.html.
   QK3(sym, st, set, ctx) → the panel's model (as QK1). ctx: rows (positions, for "Held"), alerts, lists ([{ name, auto, syms }], KD.LISTS by default),
   go { buy, sell, alert, options, open, closePanel, drag, home }; at, q: the prototype's replay moment (QP.clock). */
// a calendar day offset → 'Jun 3' this year, 'Dec 4, 2025' in another year
const QK3day = (d) => { const y = new Date(Date.UTC(KD.NOW.year, KD.NOW.month, KD.NOW.date + d)).getUTCFullYear(); return KD.fmt.dayShort(d) + (y !== KD.NOW.year ? ', ' + y : ''); };
function QK3(SYM, st, set, ctx) {
  ctx = ctx || {};
  const fm = KD.fmt, n2 = (v) => fm.n(v, 2), F = QP.F, pc1 = (v) => (v * 100).toFixed(1) + '%', go = ctx.go || {}, dayText = QK3day;
  const T = QP.clock(ctx), q = T.q(SYM), y = KD.SY[SYM], si = T.si, reg = KD.HOURS.regular, eve = fm.hmIn(T.td - 1, KD.HOURS.early.start);
  const lists = (ctx.lists || KD.LISTS).filter((l) => !l.auto && l.syms.includes(SYM)).map((l) => l.name);
  // held: shares of it; an option on it is named too (kind 2 previews the option itself)
  const mine = (ctx.rows || KD.positionRows(0)).filter((r) => r.sym === SYM), held = mine.some((r) => r.kind !== 'OPT'), opts = mine.filter((r) => r.kind === 'OPT').length, alerts = (ctx.alerts || KD.ALERTS).filter((a) => a.sym === SYM && a.on), alert = alerts[0];
  // the year: the 52-week high and low with the days they were set (Keel finds the days in the daily bars)
  const yb = KD.bars(SYM, '1D', { count: 252 }), hiBar = yb.find((b) => b.h === y.week52High), loBar = yb.find((b) => b.l === y.week52Low);
  // today's high: the regular session's high (the quote's), at the 5-minute bar that made it
  const b5 = T.bars5(SYM), hiNow = b5.find((b) => b.session === 'regular' && b.h === q.high);
  const range = st.range || '1D', ser = QP.series(SYM, range);
  // the 52-week high is context, not an order of yours: drawn only where it does not squash the range's own prices (within one more height of the series above its high;
  // NVDA's 288.12 is 12 day-ranges above its 1D series), else it stays in the facts and on Details
  const sh = ser.bars.length ? Math.max(...ser.bars.map((b) => b.h)) : q.last, sl = ser.bars.length ? Math.min(...ser.bars.map((b) => b.l)) : q.last;
  const near52 = y.week52High - sh <= Math.max(sh - sl, 0.005 * q.last);
  const levels = (near52 ? [
    { id: 'hi52', price: y.week52High, priceText: n2(y.week52High), tone: 'plain', label: '52-week high', l2: QP.away(y.week52High, q.last) + (hiBar ? ' · set ' + dayText(hiBar.day) : '') }] : []).concat([
    { id: 'last', price: q.last, priceText: n2(q.last), tone: 'last', label: 'Last', l2: si.label + ' · ' + T.hm },
    { id: 'prev', price: q.prevClose, priceText: n2(q.prevClose), tone: 'plain', label: 'Previous close', l2: 'change counts from here' },
  ]).concat(alerts.map((a) => ({ id: 'alert-' + a.id, price: a.px, priceText: n2(a.px), tone: 'warn', icon: 'bell', label: 'Alert ' + a.op, l2: QP.away(a.px, q.last) })));
  // markers: on 1D the moment of today's high; on 1Y the day the 52-week high was set (a marker whose moment the range does not show is left out)
  const markers = [];
  if (hiNow && range === '1D') markers.push({ day: hiNow.day, minute: hiNow.minute, price: q.high, tone: 'plain', label: 'High at ' + fm.hmIn(hiNow.day, hiNow.minute, { refDay: T.td }) });
  if (hiBar && range === '1Y') markers.push({ day: hiBar.day, minute: hiBar.minute, price: y.week52High, tone: 'plain', label: '52-week high', dayLabel: '52-week high · ' + dayText(hiBar.day) });
  const stage = QP.stage(Object.assign(ser, { levels, markers }));
  const gap = (q.open / q.prevClose - 1) * 100;
  const facts = QP.place([
    F.text('Volume', fm.vol(q.volume), { note: QP.usualPct(SYM, ctx.tick || 0) + '% of a usual day', tip: 'Since ' + eve + ', against a usual whole day' }),
    F.range(reg.label + ' range', q.low, q.high, q.last, { tip: 'High and low of the ' + reg.label + ' session, ' + fm.hmIn(T.td, reg.start) + ' to ' + fm.hmIn(T.td, reg.end, { tz: true }) }),
    F.text('Open', n2(q.open), { note: fm.pct(gap) + ' gap' }),
    F.text('VWAP', n2(q.vwap), { note: QP.away(q.vwap, q.last) + ' last' }),
    F.text('Implied vol.', pc1(y.optionImpliedVol), { note: 'historical ' + pc1(y.historicalVol) }),
    F.range('52-week range', y.week52Low, y.week52High, q.last, { tip: 'Low ' + (loBar ? dayText(loBar.day) : '') + ', high ' + (hiBar ? dayText(hiBar.day) : '') + '; the dot is the last price' }),
  ]);
  // the last against a 52-week extreme, measured from the extreme (31.9% above the low, 1.5% below the high), as traders quote it
  const vs = (ref) => { const d = (q.last / ref - 1) * 100; return Math.abs(d).toFixed(1) + '% ' + (d >= 0 ? 'above' : 'below'); };
  const night = KD.hiLo(b5), ds = KD.dayStats(SYM, 0), ex = { NASDAQ: 'Nasdaq', NYSE: 'NYSE', ARCA: 'NYSE Arca' }[y.primaryExchange] || y.primaryExchange;
  const details = [
    QP.group('Quote', [F.text('Bid × ask', n2(q.bid) + ' × ' + n2(q.ask)), F.text('Sizes', fm.n(q.bidSize, 0) + ' × ' + fm.n(q.askSize, 0)),
      F.text('Previous close', n2(q.prevClose)), F.text('Open', n2(q.open)), F.text(reg.label + ' range', n2(q.low) + ' – ' + n2(q.high)), F.text('Since ' + eve, n2(night.lo) + ' – ' + n2(night.hi)),
      F.text('VWAP', n2(q.vwap)), F.text('Last size', fm.n(q.lastSize, 0))], si.label + ' · ' + T.hm),
    QP.group('Volume', [F.text('Since ' + eve, fm.vol(q.volume)), F.text(reg.label + ' session', fm.vol(ds.volume)), F.text('Usual whole day', fm.vol(y.avgVolume)), F.text('Share of a usual day', QP.usualPct(SYM, ctx.tick || 0) + '%')]),
    QP.group('The year', [F.range('52-week range', y.week52Low, y.week52High, q.last, { tick: q.prevClose, wide: true, tip: 'The dot is the last price, the tick the previous close' }),
      F.text('52-week high', n2(y.week52High), { note: hiBar ? dayText(hiBar.day) : '' }), F.text('52-week low', n2(y.week52Low), { note: loBar ? dayText(loBar.day) : '' }),
      F.text('Last against the high', vs(y.week52High)), F.text('Last against the low', vs(y.week52Low))]),
    QP.group('Options and shorting', [F.text('Implied volatility', pc1(y.optionImpliedVol)), F.text('Historical volatility', pc1(y.historicalVol)),
      F.text('Shortable shares', fm.vol(y.shortableShares)), F.text('Next dividend', y.dividend ? y.dividend.nextAmount.toFixed(2) + ' on ' + y.dividend.nextDate : 'No dividend')]),
    QP.group('Symbol', [F.text('Exchange', ex), F.text('Industry', y.category), F.text('Your lists', lists.length ? lists.join(', ') : 'None'), F.text('Alerts', alert ? 'Alert ' + alert.op + ' ' + n2(alert.px) + (alerts.length > 1 ? ' +' + (alerts.length - 1) : '') : 'None')]),
  ];
  const mentions = KD.news(SYM, 6).some((n) => n.mentions);
  const TABS = [['overview', 'Overview'], ['book', 'Book'], ['news', 'News'], ['details', 'Details']], tab = st.tab || 'overview';
  const kind = y.type === 'ETF' ? 'ETF' : 'Stock';
  return {
    bodyH: 336, aria: 'Preview: ' + SYM + ', ' + kind.toLowerCase(), bodyCls: 'qp-body scroll-y' + (tab === 'details' ? ' sc' : ''),
    bar: QP.bar({ glyph: 'candles', title: SYM, kind, open: 'Open ' + SYM + ' on Trade', close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs(TABS, st, set), on: QP.on(st, TABS.map((t) => t[0])),
    head: QP.head({ tick: ctx.tick || 0, sym: SYM, name: y.name, ans: n2(q.last), word: QP.arrow(q.chg) + ' ' + fm.sg(q.chg, 2), wordTone: QP.dir(q.chg), pill: fm.pct(q.chgPct), pillTone: QP.dir(q.chgPct),
      quote: 'side', say: (held ? 'Held' : opts ? 'No shares · ' + opts + (opts === 1 ? ' option position' : ' option positions') : 'Not held') + (lists.length ? ' · in ' + lists.join(', ') : ' · in no list of yours') }),
    stage, facts, details, book: QP.book(SYM), news: QP.news(SYM, 6),
    newsSrc: mentions ? 'Headlines from the news providers of the account.' : 'No headline names ' + SYM + ' today: market-wide headlines, from the account’s providers.',
    cmds: QP.cmds([
      { label: 'Buy…', key: 'B', tip: 'Buy ' + SYM + ' in the order window', pick: go.buy },
      { label: 'Sell…', key: 'S', tip: held ? 'Sell ' + SYM + ' in the order window' : 'Sell ' + SYM + ' short in the order window', pick: go.sell },
      { label: 'Alert…', tip: 'Make an alert on ' + SYM + ' (Keel watches it while it is open)', pick: go.alert },
      { label: 'Options', key: 'O', tip: 'Open the ' + SYM + ' option chain', pick: go.options },
    ], st, set),
    foot: QP.foot('The change counts from ' + KD.fmt.dayLabel(-1).split(',')[0] + '’s ' + fm.hmIn(-1, reg.end) + ' close; the 1D chart starts at ' + eve + '.'),
  };
}
