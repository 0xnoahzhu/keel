/* ==== r13/kinds/optionpos.js : kind 2, an option position (PANEL.md 3.2 row 2). ONE implementation for the kind board Q-P-OptionPos (TSLA Dec 18 340 Put, short 2)
   and the prototype Q-Peek (any option row of Portfolio › Positions). Included after r13/panel.js; the board adds r13/kinds/optionpos-time.html and optionpos.css.
   QK2(id, st, set, ctx) → the panel's model (as QK1, plus time: the time-left row). ctx as in position.js: rows, alerts, go { close, chain, alert, open, closePanel, drag, home }. */
function QK2(id, st, set, ctx) {
  ctx = ctx || {};
  const fm = KD.fmt, n2 = (v) => fm.n(v, 2), F = QP.F, go = ctx.go || {};
  const T = QP.clock(ctx), rows = ctx.rows || KD.positionRows(0), pos = rows.find((r) => r.id === id), und = pos.sym, q = T.q(und), y = KD.SY[und];
  const ch = KD.chain(und, pos.expiryId, 0), cr = ch.rows.find((r) => r.strike === pos.strike), opt = (cr && (pos.right === 'P' ? cr.put : cr.call)) || { bid: pos.last, ask: pos.last, last: pos.last, iv: 0, volume: 0, oi: 0 };
  const isPut = pos.right === 'P', rightWord = isPut ? 'Put' : 'Call', n = Math.abs(pos.qty), shares = n * pos.mult, side = pos.qty < 0 ? 'Short' : 'Long', short = pos.qty < 0;
  const alert = (ctx.alerts || KD.ALERTS).find((a) => a.sym === und && a.on), si = T.si, tab = st.tab || 'overview';
  const exp = KD.EXPIRIES.find((e) => e.id === pos.expiryId), expDay = exp.dte, expInfo = KD.dayInfo(expDay), expLabel = fm.dayLabel(expDay);
  const be = isPut ? pos.strike - pos.avg : pos.strike + pos.avg;                       // breakeven at expiry: the strike less (put) or plus (call) the premium
  const otm = isPut ? q.last - pos.strike : pos.strike - q.last;                         // how far the underlying stands from the strike, on the safe side
  const posDelta = pos.delta * pos.qty * pos.mult, posTheta = pos.theta * pos.qty * pos.mult, posVega = pos.vega * pos.qty * pos.mult;
  const name = und + ' ' + fm.dayShort(expDay) + ' ' + pos.strike + ' ' + rightWord;    // 'TSLA Dec 18 340 Put'
  const contracts = n + (n === 1 ? ' contract' : ' contracts');
  // the stage: the UNDERLYING's chart with the strike, the alert (at the strike's price: two entries, one line), the breakeven
  const levels = [
    { id: 'last', price: q.last, priceText: n2(q.last), tone: 'last', label: 'Last', l2: und + ' · ' + si.label + ' · ' + T.hm },
    { id: 'strike', price: pos.strike, priceText: n2(pos.strike), tone: 'plain', label: 'Strike', l2: QP.away(pos.strike, q.last) },
  ].concat(alert ? [{ id: 'alert', price: alert.px, priceText: n2(alert.px), tone: 'warn', icon: 'bell', label: 'Alert ' + alert.op, l2: alert.px === pos.strike ? 'same price as the strike' : QP.away(alert.px, q.last) }] : [])
   .concat([{ id: 'be', price: be, priceText: n2(be), tone: 'avg', label: 'Breakeven', l2: QP.away(be, q.last), l3: (short === isPut ? 'loss below' : 'loss above') + ' it at expiry', l3Tone: 'down' }]);
  const stage = QP.stage(Object.assign(QP.series(und, st.range || '1D'), { levels }));
  // the time left: one cell per calendar day from today to the expiry day
  const days = [], tdays = [];
  for (let d = 0; d <= expDay; d++) { const di = KD.dayInfo(d); if (di.trading) tdays.push(d);
    days.push({ cls: 'qx-d' + (di.trading ? '' : ' off') + (d === 0 ? ' now' : '') + (d === expDay ? ' end' : '') }); }
  const time = { label: 'Time left', days, value: expDay + ' days', note: 'to ' + expLabel,
    aria: tdays.length + ' trading days from today to ' + expLabel,
    tip: tdays.length + ' trading days, today included · the last ends ' + fm.hmIn(expDay, expInfo.closeMinute, { tz: true, refDay: expDay }) + ' on ' + expLabel };
  const facts = QP.place([
    F.signed('Time decay', posTheta, 2, { note: 'a day', tip: 'Theta ' + fm.n(pos.theta, 2) + ' a contract, × ' + fm.n(pos.qty, 0) + ' × ' + pos.mult + ', from IB' }),
    F.signed('Day P&L', pos.dayPnl, 2),
    F.text('Delta', fm.sg(posDelta, 0) + ' shares', { note: 'of ' + und, tip: 'Behaves like ' + fm.n(posDelta, 0) + ' ' + und + ' shares now: delta ' + fm.n(pos.delta, 2) + ' a contract, from IB' }),
    short ? F.text('To buy back', n2(opt.ask * shares), { note: 'at ' + n2(opt.ask), tip: 'What closing ' + (n === 1 ? 'the contract' : n === 2 ? 'both contracts' : 'all ' + n + ' contracts') + ' at the ask would cost: ' + n2(opt.ask) + ' × ' + shares })
      : F.text('To sell', n2(opt.bid * shares), { note: 'at ' + n2(opt.bid), tip: 'What closing at the bid would bring: ' + n2(opt.bid) + ' × ' + shares }),
  ]);
  const details = [
    QP.group('Position', [F.text('Quantity', side + ' ' + contracts), F.text('Average price', n2(pos.avg)), F.text('Mark', n2(pos.last)), F.text('Market value', n2(pos.marketValue)),
      F.signed('Unrealized', pos.unrealized, 2, { pct: pos.unrealizedPct }), F.signed('Day P&L', pos.dayPnl, 2),
      F.text(short ? 'Premium received' : 'Premium paid', n2(pos.avg * shares)), short ? F.text('Buy back at ask', n2(opt.ask * shares)) : F.text('Sell at bid', n2(opt.bid * shares))]),
    QP.group('Greeks', [F.text('Delta', fm.n(pos.delta, 2)), F.text('Gamma', fm.n(pos.gamma, 3)), F.text('Theta', fm.n(pos.theta, 2)), F.text('Vega', fm.n(pos.vega, 2)),
      F.text('Implied volatility', (opt.iv * 100).toFixed(1) + '%'), F.text(und + ' implied vol.', (ch.iv * 100).toFixed(1) + '%')], 'a contract, from IB'),
    QP.group('For the position', [F.text('Delta', fm.sg(posDelta, 0) + ' shares'), F.signed('Time decay', posTheta, 2, { note: 'a day' }),
      F.text('Vega', fm.sg(posVega, 2), { note: 'a point of IV' }), F.text('Gamma', fm.sg(pos.gamma * pos.qty * pos.mult, 1), { note: 'shares a 1.00 move' })]),
    QP.group('Expiry and assignment', [F.text('Expires', expLabel, { note: expDay + ' days' }), F.text('Trading days left', String(tdays.length), { note: 'today included' }),
      F.text('Strike', n2(pos.strike)), F.text('Breakeven at expiry', n2(be)),
      F.text(isPut ? 'Above the strike' : 'Below the strike', n2(otm), { note: (otm / q.last * 100).toFixed(1) + '%' }), F.text('Last day ends', fm.hmIn(expDay, expInfo.closeMinute, { tz: true, refDay: expDay })),
      F.sentence(short ? 'If ' + und + ' closes ' + (isPut ? 'below ' : 'above ') + n2(pos.strike) + ' on ' + expLabel + ', you would be assigned and ' + (isPut ? 'buy ' : 'sell ') + fm.n(shares, 0) + ' ' + und + ' for ' + n2(pos.strike * shares) + '.'
        : 'If ' + und + ' closes ' + (isPut ? 'below ' : 'above ') + n2(pos.strike) + ' on ' + expLabel + ', the contracts would be exercised: you would ' + (isPut ? 'sell ' : 'buy ') + fm.n(shares, 0) + ' ' + und + ' for ' + n2(pos.strike * shares) + '.'),
      F.text('Margin after ' + KD.ACCOUNT.postExpiration.label, n2(KD.ACCOUNT.postExpiration.margin), { wide: true, note: 'IB\u2019s outlook for the account', tip: 'IB\u2019s PostExpiration margin for the whole account' })]),
  ].concat(alert ? [QP.group('Alert', [F.text('Alert', und + ' ' + alert.op + ' ' + n2(alert.px), { tone: 'warn' }), F.text('Kept by', 'Keel'), F.sentence(KD.ALERT_NOTE, { tone: 'muted' })])] : [])
   .concat([QP.group('Contract', [F.text('Bid × ask', n2(opt.bid) + ' × ' + n2(opt.ask)), F.text('Last', n2(opt.last)), F.text('Volume', fm.n(opt.volume, 0)), F.text('Open interest', fm.n(opt.oi, 0)),
      F.text('Multiplier', String(pos.mult)), F.text('Expiry', exp.kind === 'monthly' ? 'Monthly' : 'Weekly')])]);
  const TABS = [['overview', 'Overview'], ['details', 'Details']];
  const cw = short ? 'Buy to Close…' : 'Sell to Close…';
  return {
    bodyH: 336, aria: 'Preview: ' + name + ', option position', bodyCls: 'qp-body scroll-y' + (tab === 'details' ? ' sc' : ''),
    bar: QP.bar({ glyph: 'options', title: name, kind: 'Option position', open: 'Open the ' + und + ' chain at ' + fm.dayShort(expDay) + ' ' + pos.strike + ' ' + rightWord, close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs(TABS, st, set), on: QP.on(st, TABS.map((t) => t[0])),
    head: QP.head({ tick: ctx.tick || 0, sym: name, name: y.name, ans: fm.sg(pos.unrealized, 2), tone: QP.dir(pos.unrealized), word: 'unrealized', pill: fm.pct(pos.unrealizedPct), pillTone: QP.dir(pos.unrealizedPct),
      say: side + ' ' + n + ' @ ' + n2(pos.avg) + ' · mark ' + n2(pos.last) + ' · ' + expDay + ' days left', quoteSym: und }),
    stage, time, facts, details,
    cmds: QP.cmds([
      { label: cw, key: 'C', tip: (short ? 'Buy ' : 'Sell ') + n + ' to close in the order window', pick: go.close },
      { label: 'Open Chain', key: 'O', tip: 'Open the ' + und + ' option chain at ' + fm.dayShort(expDay), pick: go.chain },
      { label: 'Alert…', tip: (alert ? 'Change the alert on ' : 'Make an alert on ') + und, pick: go.alert },
    ], st, set),
    foot: QP.foot(short ? (isPut ? 'Below ' : 'Above ') + n2(pos.strike) + ' at the ' + fm.dayShort(expDay) + ' close: assigned ' + fm.n(shares, 0) + ' ' + und + ' for ' + n2(pos.strike * shares) + '.'
      : (isPut ? 'Below ' : 'Above ') + n2(pos.strike) + ' at the ' + fm.dayShort(expDay) + ' close: exercised, ' + fm.n(shares, 0) + ' ' + und + ' for ' + n2(pos.strike * shares) + '.'),
  };
}
