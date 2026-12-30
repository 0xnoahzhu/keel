/* ==== r13/kinds/cancelled.js : kind 6, a cancelled order (PANEL.md 3.2 row 6). ONE implementation for the kind board Q-P-Cancelled (its fixed row, c1: Sell 100 NVDA limit 195.00)
   and the prototype Q-Peek (any row of Portfolio › Cancelled, of any trade date, and the Cancelled gallery's tiles). Included after r13/panel.js; its marks: cancelled-marks.html, cancelled.css.
   QK6(id, st, set, ctx) → the panel's model (with start and end, the marks). Question: what was this order, and why did it end? A quiet panel: the order is over.
   ctx (all optional; a board gives none): tick, cancelled (the rows, by default the board's four dates), rows (positions),
     go { again, closePanel, open, drag, home }: what the commands and the title bar do (nothing by default) */
const QK6days = [0];   // IBKR gives the cancelled orders of today only (the owner, 2026-12-22: what the interface does not give is left out)
const QK6list = () => QK6days.reduce((a, d) => a.concat(KD.CANCELLED[String(d)] || []), []);
function QK6(id, st, set, ctx) {
  ctx = ctx || {};
  const T = QP.clock(ctx), fm = KD.fmt, n2 = (v) => fm.n(v, 2), F = QP.F, go = ctx.go || {}, tick = ctx.tick || 0;
  const list = ctx.cancelled || QK6list(), c = list.find((x) => x.id === id), sym = c.sym, y = KD.SY[sym], q = T.q(sym);
  const pos = (ctx.rows || KD.positionRows(0)).find((r) => r.sym === sym && r.kind === 'STK'), si = T.si, past = c.day !== T.td;
  const src = KD.SOURCES[c.source || c.src] || { label: c.srcLabel || '', note: c.srcNote || '' };
  const sell = c.side === 'SELL', side = sell ? 'Sell' : 'Buy', tif = KD.TIFS.find((t) => t.id === c.tif) || { label: c.tif || 'Day', note: '' };
  const type = KD.ORDER_TYPES.find((t) => t.id === c.type) || { word: String(c.type || '').toLowerCase(), label: String(c.type || '') };
  const stop = /^(STP|TRAIL)/.test(String(c.type || '')), pw = stop ? 'stop' : 'limit', hasPx = c.px != null, px = hasPx ? c.px : null;
  const when = fm.hmIn(c.day, c.minute, { refDay: c.day }), range = st.range || '1D', daily = range === '1M' || range === '1Y', tab = st.tab || 'overview';
  // which way the market had to move: a buy limit or a sell stop waited for a lower price (its Low), a sell limit or a buy stop for a higher one (its High)
  const dn = !sell !== stop;
  // the order in words, from what the record holds (KD.CANCELLED has no trading hours, so none are named)
  const sentence = side + ' ' + fm.n(c.qty, 0) + ' ' + sym + ', ' + type.label.toLowerCase() + (hasPx ? ' ' + n2(px) : '') + ', ' + tif.label.toLowerCase() + '.';
  // the trade date's bars up to the cancel and after it (Keel computes the highs: how near the price came to a sell limit)
  const tdStart = KD.dayInfo(c.day).sessions[0], tc = c.day * 1440 + c.minute, b5 = (past ? KD.bars(sym, '5m', { day: c.day }) : T.bars5(sym)).filter((b) => b.tradeDay === c.day);
  const before0 = b5.filter((b) => b.day * 1440 + b.minute <= tc), before = before0.length ? before0 : b5.slice(0, 1), after = b5.filter((b) => b.day * 1440 + b.minute > tc);
  const ext = (bs) => bs.reduce((a, b) => (dn ? (b.l < a.l ? b : a) : (b.h > a.h ? b : a)), bs[0]), pk = (b) => (b ? (dn ? b.l : b.h) : null);
  const nearB = ext(before), nearA = after.length ? ext(after) : null, pxAtCancel = KD.px(sym, c.day, c.minute);
  const hw = dn ? 'Low' : 'High', hwl = dn ? 'Lowest' : 'Highest';
  const gapWord = (v) => (hasPx ? n2(Math.abs(px - v)) + (dn ? ' above' : ' below') + ' the ' + pw : 'at ' + n2(v));

  // the stage: the order's line runs while the order worked and stops at the cancel; after that it is only a faint dotted run to the rail.
  // KD has no time of placing: on 1D and 5D the line starts with the trade date, on 1M and 1Y with its bar. Never an invented time. 1D of an older cancel is its own trade date.
  const from = daily ? { day: c.day, minute: 0 } : { day: tdStart.startDay, minute: tdStart.start };
  const levels = [{ id: 'last', price: q.last, priceText: n2(q.last), tone: 'last', label: 'Last', l2: (past && range === '1D' ? 'today ' : si.label + ' · ') + T.hm }];
  if (hasPx) levels.push({ id: 'limit', price: px, priceText: n2(px), tone: sell ? 'down' : 'up', label: side + ' ' + type.word + ' × ' + fm.n(c.qty, 0), l2: QP.away(px, q.last) + ' · cancelled',
    span: { from, to: { day: c.day, minute: c.minute } } });
  const markers = [{ day: c.day, minute: c.minute, price: pxAtCancel, tone: 'plain', label: 'Cancelled ' + when, dayLabel: 'Cancelled ' + (c.day === 0 ? 'today' : fm.dayLabel(c.day).split(', ')[1]) }];
  const series = QP.series(sym, range);
  // an older cancel's 1D is its own trade date: that series' end is not now (no now dot; the last price is a level across it)
  if (range === '1D' && past) Object.assign(series, { bars: b5, past: true });
  const stage = QP.stage(Object.assign(series, { levels, markers }));
  // where the drawn line begins (stage px), for the fade and its tooltip
  const lim = hasPx && stage.levels.find((l) => l.lineCls === 'qp-lv ' + (sell ? 'down' : 'up')), m = lim && /^M([\d.]+) ([\d.]+)H/.exec(lim.line);
  // the line starts with this trade date on 1D and 5D (with its bar on 1M and 1Y, where it has no length: no start mark there);
  // the fade covers at most a third of the drawn line, so a short run (5D) stays readable
  const xe = lim && /H([\d.]+)$/.exec(lim.line), mk = stage.markers[0], ly = m ? +m[2] : 0, runW = m && xe ? +xe[1] - +m[1] : 0;
  const tdStartTxt = fm.hmIn(tdStart.startDay, tdStart.start) + (fm.toZone(tdStart.startDay, tdStart.start).day < c.day ? ' the evening before' : '');
  const start = { show: !!m && runW >= 12, x: m ? 16 + +m[1] : 0, cls: 'qx-start qp-tt ' + (m && +m[1] > 160 ? 'qp-tr' : 'qp-tl'), y: ly, fadeW: Math.round(Math.min(32, runW / 3)),
    tip: 'The record has no time of placing: the line starts with this trade date, ' + tdStartTxt };
  const end = { show: !!(xe && mk), drop: xe && mk ? 'M' + xe[1] + ' ' + (ly + 5) + 'V' + (mk.y - 8) : '', cap: xe ? 'M' + xe[1] + ' ' + (ly - 4) + 'V' + (ly + 4) : '', capCls: 'qx-cap ' + (sell ? 'down' : 'up') };

  const facts = QP.place([
    F.text('Price at the cancel', n2(pxAtCancel), { tip: 'At ' + when + ': ' + gapWord(pxAtCancel) }),
    F.text('Time in force', tif.label, { tip: tif.note }),
    // R12: these cover this trade date only (from its 8:00 PM start), not the order's whole life, whose start the record does not hold
    F.text(hw + ' to ' + when, n2(pk(nearB)), { tip: hwl + ' price on this trade date, from ' + tdStartTxt + ' to the cancel, at ' + fm.hmIn(nearB.day, nearB.minute, { refDay: c.day }) + ': ' + gapWord(pk(nearB)) }),
    nearA ? F.text(hw + ' since ' + when, n2(pk(nearA)), { tip: hwl + ' after the cancel, at ' + fm.hmIn(nearA.day, nearA.minute, { refDay: c.day }) + (c.day === 0 ? '' : ', to the end of that trade date') }) : F.text(hw + ' since ' + when, 'None yet', { tone: 'muted' }),
    F.text((sell ? 'Proceeds at the ' : 'Cost at the ') + (hasPx ? pw : 'cancel'), n2((hasPx ? px : pxAtCancel) * c.qty)),
    F.text('Held now', pos ? fm.n(pos.qty, 0) + ' shares' : 'None', { tip: pos ? 'The ' + sym + ' position at ' + T.hm : 'No ' + sym + ' position now' }),
  ]);
  const details = [
    QP.group('Order', [F.sentence(sentence), F.text('Type', type.label), F.text('Quantity', fm.n(c.qty, 0) + ' shares')].concat(hasPx ? [F.text(stop ? 'Stop' : 'Limit', n2(px))] : []).concat([F.text('Time in force', tif.label, { tip: tif.note }),
      F.text('Placed', 'Not in the record', { tone: 'muted', wide: true, tip: 'The record holds the cancel, not the time the order was placed' })])),
    QP.group('How it ended', [F.text('Cancelled', fm.dateTime(c.day, c.minute, { tz: true }), { wide: true }), F.text('Reason', c.reason || 'IBKR gave no reason', { wide: true }),
      F.text('Price at the cancel', n2(pxAtCancel), { note: gapWord(pxAtCancel), wide: true }),
      F.text(hw + ' this trade date to ' + when, n2(pk(nearB)), { note: gapWord(pk(nearB)) + ', at ' + fm.hmIn(nearB.day, nearB.minute, { refDay: c.day }), wide: true,
        tip: 'From ' + tdStartTxt + '; the order may have worked on earlier days too' }),
      nearA ? F.text(hw + ' since the cancel', n2(pk(nearA)), { note: gapWord(pk(nearA)) + ', at ' + fm.hmIn(nearA.day, nearA.minute, { refDay: c.day }), wide: true }) : F.text(hw + ' since the cancel', 'None yet', { tone: 'muted', wide: true })],
      'at ' + T.hm),
    QP.group('Record', [F.chip('Source', src.label, { tone: 'plain', icon: 'info' }), F.text('Trade date', fm.dayLabel(c.day)), F.sentence(src.note, { tone: 'muted' })]),
  ];
  const TABS = [['overview', 'Overview'], ['details', 'Details']];
  return {
    bodyH: 336, aria: 'Preview: ' + sym + ', cancelled order', bodyCls: 'qp-body scroll-y' + (tab === 'details' ? ' sc' : ''),
    bar: QP.bar({ glyph: 'xmark', title: sym, kind: 'Cancelled order', open: 'Show this order on Cancelled', close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs(TABS, st, set), on: QP.on(st, TABS.map((x) => x[0])),
    head: QP.head({ tick, sym, name: y.name, ans: side + ' ' + fm.n(c.qty, 0) + (hasPx ? ' @ ' + n2(px) : ''), word: type.word, pill: KD.ORDER_STATES.Cancelled.label,
      // a long reason leaves the source to Details (the line has one row)
      say: (c.reason || 'Cancelled') + ' · ' + when + ((c.reason || '').length + src.label.length > 36 ? '' : ' · ' + src.label) }),
    stage, start, end, facts, details,
    cmds: QP.cmds([
      { label: 'Place Again…', tip: 'The order window opens with: ' + sentence.slice(0, -1), pick: go.again },
    ], st, set),
    foot: QP.foot('Place Again… opens the order window with these values; nothing is sent.'),
  };
}
