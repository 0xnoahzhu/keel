/* ==== r13/kinds/several.js : kind 11, several positions selected together (PANEL.md 3.2 row 11). ONE implementation for the kind board Q-P-Several
   (NVDA, AAPL, MSFT) and the prototype Q-Peek (any two or more rows of Portfolio › Positions: Cmd-click, Shift-click, Shift with the arrow keys).
   Included after r13/panel.js; the board adds r13/kinds/several-table.html and several.css.
   QK11(ids, st, set, ctx) → the panel's model (as QK1, plus table). ids: the selected position ids. ctx: rows, go { charts, open, closePanel, drag, home }.
   The lines: the first three stocks of the selection in the slice's order: solid accent, dashed text colour, dotted muted (qp-ln1, 2, 3), told apart without colour.
   An option's line would be its underlying's, so an option is in the table only; a fourth stock and later ones too (three line styles). */
const QK11LN = ['qp-ln1', 'qp-ln2', 'qp-ln3'];
function QK11(ids, st, set, ctx) {
  ctx = ctx || {};
  const T = QP.clock(ctx), fm = KD.fmt, n2 = (v) => fm.n(v, 2), range = st.range || '1D', rows = ctx.rows || KD.positionRows(0), go = ctx.go || {};
  // the selection in the slice's order; the lines go to the first three stocks (the board's order: NVDA, MSFT, AAPL by the line styles it was drawn with)
  const three = rows.filter((r) => ids.includes(r.id)), stocks = three.filter((r) => r.kind !== 'OPT');
  const order = ctx.lineOrder ? ctx.lineOrder.map((id) => stocks.find((r) => r.id === id)).filter(Boolean) : stocks;
  const SEL = order.slice(0, 3).map((r, i) => [r.id, QK11LN[i]]);
  // each series rebased to percent: on 1D from its previous close (the day's change, as the quote gives it), on the longer ranges from the range's first bar
  const pct = (sym) => { const s = QP.series(sym, range), base = range === '1D' ? T.q(sym).prevClose : s.bars[0].o, k = (v) => (v / base - 1) * 100;
    return Object.assign({}, s, { bars: s.bars.map((b) => Object.assign({}, b, { o: k(b.o), h: k(b.h), l: k(b.l), c: k(b.c) })) }); };
  const ser = SEL.map(([id, cls]) => { const r = rows.find((p) => p.id === id); return { sym: r.sym, cls, s: pct(r.sym), r }; }), main = ser[0] ? ser[0].s : QP.series(three[0].sym, range);
  const first = main.bars[0], startLabel = range === '1D' ? 'Prev. close' : 'Range start';
  const d0 = first.tradeDay != null ? first.tradeDay : first.day, y0 = new Date(KD.NOW.year, KD.NOW.month, KD.NOW.date + d0).getFullYear();   // NOW.month is 0-based (11 = December)
  const startL2 = range === '1D' ? 'each line\u2019s 0%' : fm.dayLabel(d0) + (y0 !== KD.NOW.year ? ' ' + y0 : '');
  const levels = ser.map(({ sym, cls, s, r }) => { const v = s.bars[s.bars.length - 1].c;
    return { price: v, priceText: fm.pct(v), tone: 'plain', label: sym, swatch: cls, from: 'end', l2: 'last ' + n2(r.last) }; })
    .concat([{ price: 0, priceText: fm.pct(0), tone: 'plain', label: startLabel, l2: startL2 }]);
  const stage = QP.stage({ bars: main.bars, range, mode: 'none', interval: main.interval, lines: ser.map((x) => ({ bars: x.s.bars, cls: x.cls })), levels });
  const tot = KD.totals(three);
  const swOf = (id) => { const x = SEL.find(([s]) => s === id); return x ? x[1] : ''; };
  // the day's change stays in the table on every range (the rail's percent follows the range); an option shows no day change of its own here
  const table = three.map((r) => { const opt = r.kind === 'OPT', cp = opt ? null : T.q(r.sym).chgPct;
    return { dk: 'm-' + r.id, sym: opt ? r.label : r.sym, swCls: 'qp-ln ' + swOf(r.id), chg: opt ? '—' : fm.pct(cp), cCls: 'r' + (opt ? ' muted' : ' ' + QP.dir(cp)),
      day: fm.sg(r.dayPnl, 2), dCls: 'r ' + QP.dir(r.dayPnl), unr: fm.sg(r.unrealized, 2), uCls: 'r ' + QP.dir(r.unrealized), mv: n2(r.marketValue), pct: fm.n(r.pctNetLiq, 1) + '%' }; });
  const names = three.map((r) => r.sym).filter((s, i, a) => a.indexOf(s) === i), eye = names.length > 3 ? names.slice(0, 3).join(' · ') + ' +' + (names.length - 3) : names.join(' · ');
  return {
    // more than three rows: the table's rows scroll inside it (under its header, with a fade at the bottom), the header counts what is below
    bodyH: 336, aria: 'Preview: ' + three.length + ' positions', bodyCls: 'qp-body scroll-y', tableMore: three.length > 3, tableRowsCls: 'qx-mrows' + (three.length > 3 ? ' more' : ''),
    tableHead: three.length > 3 ? 'Symbol · ' + (three.length - 3) + ' more ↓' : 'Symbol',
    bar: QP.bar({ glyph: 'layers', title: three.length + ' positions', kind: 'Selection', open: 'Open the ' + three.length + ' as Charts', close: go.closePanel, openIt: go.open, drag: go.drag, home: go.home }),
    tabs: QP.tabs([], st, set), on: { overview: true },
    head: QP.head({ tick: ctx.tick || 0, sym: eye, name: 'selected in Positions', ans: fm.sg(tot.dayPnl, 2), tone: QP.dir(tot.dayPnl), word: 'day P&L', pill: fm.n(tot.pctNetLiq, 1) + '% of net liq.', quote: 'none',
      say: three.length + ' positions · unrealized ' + fm.sg(tot.unrealized, 2) + ' · value ' + n2(tot.marketValue) }),
    stage, table,
    cmds: QP.cmds([{ label: 'Open as Charts', tip: 'Open ' + names.join(', ') + ' side by side on Charts', pick: go.charts }], st, set),
    // the lines have three styles: with more stocks, or an option (its line would be its underlying's), the foot says which are drawn
    foot: QP.foot(stocks.length > 3 || stocks.length < three.length ? 'Lines: ' + SEL.map(([id]) => rows.find((p) => p.id === id).sym).join(', ') + '. All ' + three.length + ' are in the table.'
      : range === '1D' ? 'Each line is its change from its previous close, in percent.' : 'Each line is its change from the first bar of the range, in percent.'),
  };
}
