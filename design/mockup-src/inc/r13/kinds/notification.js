/* ==== r13/kinds/notification.js : kind 8, a notification (PANEL.md 3.2 row 8). ONE implementation for the kind board Q-P-Notification (its fixed row, n1:
   "Order rejected · Sell 50 AAPL stop 220.00") and the prototype Q-Peek (any row of the Notifications page: a rejection, a fill, an order, a price alert,
   an option at risk, a connection or a Keel message). Included after r13/panel.js.
   QK8(id, st, set, ctx) → the panel's model.
   ctx (all optional; a board gives none): tick, notes (KD.NOTIFS by default), rows (positions), orders (KD.ORDERS), sym (the symbol to chart for a notification without one),
     go { primary, read, replay, handled, del, closePanel, open, drag, home }: what the commands and the title bar do (nothing by default) */
const QK8word = { fill: 'Fill', order: 'Order', reject: 'Rejected', price: 'Price alert', opt: 'Option risk', conn: 'Connection', sys: 'Keel' };   // the app's singular words for KD.NOTIF_KINDS
const QK8ans = { order: 'Order placed', conn: 'Connection lost', sys: 'Keel restart', opt: 'Option risk', price: 'Price alert' };   // the answer line's words when the title does not fit there
const QK8icon = { fill: 'check', order: 'list', reject: 'error', price: 'bell', opt: 'warning', conn: 'wifi-off', sys: 'refresh' };
const QK8notes = (list) => (list || KD.NOTIFS).slice().sort((a, b) => (b.day - a.day) || (b.minute - a.minute));   // the page lists the newest first
// "Fix and send again" → "Fix and Send Again" (a command's title case); a command that opens the order window ends in an ellipsis
const QK8small = ['a', 'an', 'and', 'as', 'at', 'in', 'of', 'on', 'or', 'the', 'to'];
const QK8title = (s) => s.split(' ').map((w, i) => (i > 0 && QK8small.includes(w) ? w : w.charAt(0).toUpperCase() + w.slice(1))).join(' ');
// the notification's primary command, as the app names it (the reading view's button): null when it has none
const QK8go = (n) => (!n.go || n.go === 'none' || !n.goLabel ? null : n.go === 'chart' && n.sym ? 'Show ' + n.sym + ' Chart' : QK8title(n.goLabel) + (/^ticket/.test(n.go) ? '…' : ''));
function QK8(id, st, set, ctx) {
  ctx = ctx || {};
  const T = QP.clock(ctx), fm = KD.fmt, n2 = (v) => fm.n(v, 2), F = QP.F, tab = st.tab || 'overview', go = ctx.go || {}, tick = ctx.tick || 0;
  const n = QK8notes(ctx.notes).find((x) => x.id === id), fact = (k) => { const f = (n.facts || []).find((x) => x[0] === k); return f ? f[1] : ''; };
  const own = !!(n.sym && KD.SY[n.sym]), sym = own ? n.sym : ctx.sym && KD.SY[ctx.sym] ? ctx.sym : 'SPY', y = KD.SY[sym], q = T.q(sym);
  const when = fm.hmIn(n.day, n.minute, { refDay: n.day }), whenPlain = fm.hmIn(n.day, n.minute), zDay = fm.toZone(n.day, n.minute).day, day = n.day === 0 && fm.isNY() ? 'Today' : fm.dayLabel(zDay), si = T.si, HM = T.hm, tz = fm.tzName();
  // the trade date the notification belongs to (after 8:00 PM: the next one); an earlier one than the date shown charts its own day on 1D (no now dot there)
  const ntd = KD.tradeDate(n.day, n.minute), past = ntd !== T.td, r1D = (st.range || '1D') === '1D';
  const pos = own ? (ctx.rows || KD.positionRows(0)).find((r) => r.sym === sym && r.kind === 'STK') : null, working = own ? (ctx.orders || KD.ORDERS).filter((o) => o.sym === sym && QKN.live(o)) : [];
  const num = (s) => { const m = /(\d[\d,]*\.\d+)/.exec(s || ''); return m ? +m[1].replace(/,/g, '') : null; };
  const head = n.title.split(' · '), act = !!n.needsAction && !n.handled, goLabel = QK8go(n), TABS = [['overview', 'Overview'], ['details', 'Details']];
  const lastLv = { id: 'last', price: q.last, priceText: n2(q.last), tone: 'last', label: 'Last', l2: (own ? '' : sym + ' · ') + (past && r1D ? 'today ' : si.label + ' · ') + HM };
  const base = (levels, markers, range) => { const s = QP.series(sym, range || st.range || '1D'); if ((range || st.range || '1D') === '1D' && past) Object.assign(s, { bars: KD.bars(sym, '5m', { day: ntd }), past: true }); return Object.assign(s, { levels, markers }); };
  const now = (extra) => QP.group('Now', [F.text('Last', n2(q.last)), F.text('Held', pos ? fm.n(pos.qty, 0) + ' @ ' + n2(pos.avg) : 'None')].concat(extra || []).concat([
    F.text('Working on ' + sym, working.length ? working.map((o) => QKN.title(o) + ' × ' + fm.n(o.qty, 0)).join(', ') : 'None', { wide: true })]), 'at ' + HM);
  const notice = QP.group('Notification', [F.text('Kind', QK8word[n.kind] || n.kind), F.text('State', (n.unread ? 'Unread' : 'Read') + (n.needsAction ? ' · needs action' : ''))]);
  const more = (labels) => (go.replay || go.handled || go.del ? labels.map((l) => ({ label: l, pick: l === 'Replay This Moment' ? go.replay : l === 'Delete Notification' ? go.del : go.handled })) : labels);
  const frame = { bodyH: 336, aria: 'Preview: notification, ' + n.title, bodyCls: 'qp-body scroll-y' + (tab === 'details' ? ' sc' : ''), tabs: QP.tabs(TABS, st, set), on: QP.on(st, TABS.map((t) => t[0])) };
  const barOf = (open) => QP.bar({ glyph: QK8icon[n.kind] || 'bell', tone: n.kind === 'reject' || n.kind === 'opt' || n.kind === 'conn' ? 'warn' : '', title: head[0], kind: 'Notification', open, close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home });

  // a rejected stop: the order, read from the notification's own title ("… · Sell 50 AAPL stop 220.00"): KD keeps no order record for it
  const rj = n.kind === 'reject' && /(Buy|Sell) (\d+) (\S+) stop ([\d.,]+)/i.exec(n.title);
  if (rj && own) {
    const side = rj[1], qty = +rj[2], stop = +rj[4].replace(/,/g, ''), stops = working.filter((o) => /STP/.test(o.type)), others = (pos ? pos.orders : []).filter((o) => !/STP/.test(o.type));
    const thenPx = num(fact('Last price then')) || KD.px(sym, n.day, n.minute), said = fact('IBKR said'), code = said.split(' · ')[0], why = said.split(' · ').slice(1).join(' · ');
    const gapAmt = stop - thenPx;
    // the stage: the day of the symbol; the stop drawn only as a ghost from the moment it was sent (it never went live); the rejection as a marker at the price then
    const levels = [lastLv,
      { id: 'stop', price: stop, priceText: n2(stop), tone: 'down', label: side + ' stop × ' + fm.n(qty, 0), l2: 'rejected · never live',
        l3: n2(gapAmt) + ' above the last then', l3Tone: 'warn', span: { from: { day: n.day, minute: n.minute }, to: { day: n.day, minute: n.minute } } }];
    const markers = [{ day: n.day, minute: n.minute, price: thenPx, tone: 'warn', label: 'Rejected ' + when, dayLabel: 'Rejected ' + (n.day === 0 ? 'today' : fm.dayShort(n.day)) }];
    const b = base(levels, markers), s0 = QP.stage(b), mk = s0.markers[0];
    // the detail: at the moment of the rejection, a bracket from the price then up to the stop that was sent: the reason, drawn
    //   (the rail's third line, in the same colour, says it in words); left out when the two are too close to draw it
    let paths = [];
    if (mk) { const yS = s0.frame.y(stop), yP = mk.y - 9, x = mk.x; if (yP - yS > 10) paths = [{ d: 'M' + x + ' ' + yP.toFixed(1) + 'V' + (yS + 1).toFixed(1) + 'M' + (x - 4) + ' ' + yS.toFixed(1) + 'H' + (x + 4), cls: 'qx-gap' }]; }
    const stage = paths.length ? QP.stage(Object.assign({}, b, { paths })) : s0;
    const orderChip = side + ' stop ' + n2(stop) + ' × ' + fm.n(qty, 0);
    // the reason is the first fact, across both columns (the time is already in the sentence and on the marker; the code in the sentence)
    const facts = QP.place([
      F.text('IBKR said', why.charAt(0).toUpperCase() + why.slice(1), { tone: 'warn', note: code, wide: true, tip: day + ' ' + whenPlain + ' ' + tz + ' · IBKR ' + code.toLowerCase() }),
      F.chip('Order', orderChip, { tone: 'plain', icon: side === 'Sell' ? 'arrow-down-right' : 'arrow-up-right', tip: fact('Order') + ' · never went live' }),
      F.text('Last price then', n2(thenPx)),
      F.text('Held now', pos ? fm.n(pos.qty, 0) + ' shares' : 'None', { note: pos ? '@ ' + n2(pos.avg) : '' }),
      F.text('Stop at IB', stops.length ? stops.map((o) => n2(o.px)).join(', ') : 'None', { tone: stops.length ? '' : 'warn',
        tip: working.length ? 'Working on ' + sym + ': ' + working.map((o) => (o.side === 'SELL' ? 'Sell' : 'Buy') + ' ' + (KD.ORDER_TYPES.find((t) => t.id === o.type) || { label: o.type }).label.toLowerCase() + ' ' + n2(o.px) + ' × ' + fm.n(o.qty, 0)).join(', ') : 'No working orders on ' + sym }),
    ]);
    const details = [
      QP.group('What happened', [F.sentence(n.lead)], day + ', ' + whenPlain + ' ' + tz),
      QP.group('What to do', [F.sentence(n.todo)]),
      QP.group('Facts', n.facts.map(([k, v]) => F.text(k, v, { wide: true }))),
      QP.group('Now', [F.text('Last', n2(q.last)), F.text('Held', pos ? fm.n(pos.qty, 0) + ' @ ' + n2(pos.avg) : 'None'),
        F.text('The stop price ' + n2(stop) + ' against the last', QP.away(stop, q.last), { wide: true }),
        F.text('Working on ' + sym, pos && pos.orders.length ? pos.orders.map((o) => o.title + ' × ' + fm.n(o.qty, 0)).join(', ') : 'None', { wide: true })], 'at ' + HM),
      notice,
    ];
    const g = goLabel || 'Fix and Send Again…';
    return Object.assign(frame, {
      bar: barOf(g.replace('…', '') + ' in the order window'),
      head: QP.head({ tick, sym, name: y.name, ans: head[0], pill: n.unread ? 'Unread' : '', pillTone: 'accent', quote: 'none',
        say: head.slice(1).join(' · ') + ' · ' + when + ' · IBKR ' + code.toLowerCase() }),
      stage, facts, details,
      cmds: QP.cmds([
        { label: g, tip: 'Open the order window with this stop, to change it and send it again', pick: go.primary },
        { label: n.unread ? 'Mark as Read' : 'Mark as Unread', tip: n.unread ? 'Previewing leaves it unread' : 'Mark it unread again', pick: go.read },
      ], st, set, { more: more(['Replay This Moment', 'I’ve Handled It', 'Delete Notification']) }),
      foot: QP.foot('Held ' + (pos ? fm.n(pos.qty, 0) : 0) + ' ' + sym + ' with no stop at IB' + (others.length ? '; ' + others[0].title + ' × ' + fm.n(others[0].qty, 0) + ' is working.' : '.'), 'warning'),
    });
  }

  // every other notification: the symbol's chart at that moment, with the price it names as a level (a fill's price, an order's, an alert's, an option's strike)
  const at = KD.px(sym, n.day, n.minute), pxN = n.kind === 'fill' ? num(head[0].split('@')[1]) : n.kind === 'order' ? num(fact('Order')) : n.kind === 'price' ? num(fact('Alert')) || num(n.title)
    : n.kind === 'opt' ? (/ (\d+(?:\.\d+)?) [PC]\b/.exec(fact('Position')) || [])[1] : null, lvPx = pxN != null && own ? +pxN : null;
  const sold = /^Sold\b/.test(n.title), tone = n.kind === 'fill' ? (sold ? 'down' : 'up') : n.kind === 'order' ? (/^Sell\b/.test(n.title) ? 'down' : 'up') : n.kind === 'opt' ? 'plain' : 'warn';
  const tag = { fill: sold ? 'Sold' : 'Bought', order: 'Placed', price: 'Triggered', opt: 'Noticed', conn: 'Lost', sys: 'Restart', reject: 'Rejected' }[n.kind] || 'At';
  const lvLabel = { fill: (sold ? 'Sold' : 'Bought') + ' at', order: 'Order at', price: 'Alert at', opt: 'Strike', reject: 'Rejected at' }[n.kind] || 'Price';
  const levels = [lastLv].concat(lvPx == null ? [] : [{ id: 'note', price: lvPx, priceText: n2(lvPx), tone: n.kind === 'price' ? 'warn' : tone, icon: n.kind === 'price' ? 'bell' : undefined, label: lvLabel,
    l2: QP.away(lvPx, q.last), span: n.kind === 'opt' ? undefined : { from: { day: n.day, minute: n.minute } } }]);
  const markers = [{ day: n.day, minute: n.minute, price: n.kind === 'fill' && lvPx != null ? lvPx : at, tone: tone === 'plain' ? 'plain' : tone, label: tag + ' ' + when, dayLabel: tag + ' ' + (n.day === 0 ? 'today' : fm.dayShort(n.day)) }];
  const stage = QP.stage(base(levels, markers));
  // the facts: the notification's own, then what Keel knows now; a long value takes both columns; three rows at most (R9: nothing scrolls on Overview)
  const cand = (n.facts || []).map(([k, v]) => [k, v]).concat(own ? [n.kind === 'opt' ? null : ['Held now', pos ? fm.n(pos.qty, 0) + ' @ ' + n2(pos.avg) : 'None'], [sym + ' then', n2(at)]] : [['Time', day + ', ' + whenPlain]]).filter(Boolean);
  const facts = []; let col = 0, rowsN = 0;
  cand.forEach(([k, v]) => { const wide = (k + v).length > 30; if (wide ? (col ? rowsN + 2 : rowsN + 1) > 3 : (col ? rowsN : rowsN + 1) > 3) return;
    if (wide) { rowsN += col ? 2 : 1; col = 0; } else { if (!col) rowsN += 1; col = col ? 0 : 1; }
    facts.push({ k, v, wide, tip: k === sym + ' then' ? 'At ' + whenPlain + ' ' + tz + ', ' + (day === 'Today' ? 'today' : day) : '' }); });
  // a narrow fact that ends up alone in its row (before a wide one, or the last) takes the whole row, so no half row stays empty
  let open = -1; facts.forEach((f, i) => { if (f.wide) { if (open >= 0) facts[open].wide = true; open = -1; } else open = open >= 0 ? -1 : i; }); if (open >= 0) facts[open].wide = true;
  const factRows = QP.place(facts.map((f) => F.text(f.k, f.v, { wide: f.wide, tip: f.tip })));
  const details = [QP.group('What happened', [F.sentence(n.lead || n.body || n.title)], day + ', ' + whenPlain + ' ' + tz)]
    .concat(n.todo ? [QP.group('What to do', [F.sentence(n.todo)])] : [])
    .concat([QP.group('Facts', (n.facts || []).map(([k, v]) => F.text(k, v, { wide: true })))])
    .concat(own ? [now(lvPx == null ? [] : [F.text('The price ' + n2(lvPx) + ' against the last', QP.away(lvPx, q.last), { wide: true })])] : [])
    .concat([notice]);
  // the answer line holds the title when it fits beside its pill (W.5: about 15 px a character, 488 px without a right column), else the kind's word
  const pill = n.unread ? 'Unread' : act ? 'Needs action' : '', fits = head[0].length <= (pill ? 32 - pill.length : 32);
  const say = (!fits ? head[0] + ' · ' : head.length > 1 ? head.slice(1).join(' · ') + ' · ' : '') + (n.day === 0 ? when : fm.dayShort(zDay) + ' ' + whenPlain) + ' · ' + (QK8word[n.kind] || n.kind);
  const cmds = (goLabel ? [{ label: goLabel, tip: n.go === 'chart' ? 'Open ' + sym + ' on Trade' : n.go === 'filled' ? 'Show it in Portfolio › Filled' : n.go === 'orders' ? 'Show it in Portfolio › Orders' : n.go === 'chain' ? 'Open the ' + sym + ' option chain' : goLabel, pick: go.primary }] : [])
    .concat([{ label: n.unread ? 'Mark as Read' : 'Mark as Unread', tip: n.unread ? 'Previewing leaves it unread' : 'Mark it unread again', pick: go.read }]);
  // a long title (an option's name) gives the answer line to the kind's word and moves to the sentence under it
  // a title too long for the answer line gives it a short phrase of its kind (and a connection's lost time as its word)
  const short = fits, ans = short ? head[0] : QK8ans[n.kind] || QK8word[n.kind] || 'Notification', lostFor = n.kind === 'conn' && /for ([\d:]+)$/.exec(head[0]);
  // no symbol (a connection, a restart): the eyebrow names who reported it, and that the chart is another symbol's, there only for the time
  const eye = own ? { sym, name: y.name } : { sym: n.kind === 'conn' || n.kind === 'sys' ? 'IBKR' : 'Keel', name: 'no symbol · ' + sym + '’s chart shows the time' };
  return Object.assign(frame, {
    bar: Object.assign(barOf(goLabel ? goLabel.replace('…', '') : 'Hide the preview'), short ? {} : { title: ans }),
    head: QP.head({ tick, sym: eye.sym, name: eye.name, ans, word: !short && lostFor ? 'for ' + lostFor[1] : '', pill, pillTone: act ? 'warn' : 'accent', quote: 'none', say }),
    stage, facts: factRows, details,
    cmds: QP.cmds(cmds, st, set, { more: more(['Replay This Moment'].concat(act ? ['I’ve Handled It'] : []).concat(['Delete Notification'])) }),
    foot: QP.foot(act ? 'This needs your action.' : n.kind === 'conn' || n.kind === 'sys' ? 'Keel noted this; nothing was sent.' : 'Previewing leaves it ' + (n.unread ? 'unread.' : 'as it is.'), act ? 'warning' : 'info'),
  });
}
// the order words kind 8 needs (kind 1's QKO when it is there; the kind board has only this file)
const QKN = typeof QKO !== 'undefined' ? QKO : {
  word: (o) => (o.side === 'SELL' ? 'Sell' : 'Buy') + ' ' + ({ STP: 'stop', LMT: 'limit', MKT: 'market', STP_LMT: 'stop limit', TRAIL: 'trailing stop', MOC: 'market on close', LOC: 'limit on close' }[o.type] || String(o.type || '').toLowerCase()),
  title: (o) => o.title || QKN.word(o) + (o.px != null ? ' ' + KD.fmt.n(o.px, 2) : ''),
  live: (o) => !o.status || /^(PendingSubmit|PreSubmitted|Submitted|ApiPending)$/.test(o.status),
};
