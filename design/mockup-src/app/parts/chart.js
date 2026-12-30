/* Keel app kit, part "chart": the price chart. Fragments head, main, overlay. CSS prefix ch-.
   Options {id ('main'), sym (st.nav.sym), mode 'full'|'tile'|'mini', box {w, h} (required for main), interval, items (Peek: lines that replace the symbol's own, kind 'mark', never dragged), day (Peek: a past trade date drawn whole, no last-price line), pin ({day, minute}: Peek's marked bar), pinTag (its readout tag), sync {cross}, onRemove}.
   Slice st.chart {pins, ext, mas, vol, inst: {<id>: {iv, tool, pin, zoom, draw}}, hov: {id, i, x, y, day, minute} | null, drag}.
   Popover ids: chart.iv (the interval pull-down). Geometry comes from KC; nothing here sends an order: a dragged order line only marks a pending change. */
(() => {
const F = KD.fmt, AX = 64, TAX = 18, BAR = 34, RO = 24, MINUS = '−';
// 3k: Range (left capsule) and Interval (right capsule with More) are strictly separate; no name appears in both.
const RANGES = [
  {id: '5D', label: '5D', iv: '30m', sub: 'Five days, 30-minute candles'},
  {id: '1M', label: '1M', iv: 'D', sub: 'One month, daily candles', count: 22},
  {id: '3M', label: '3M', iv: 'D', sub: 'Three months, daily candles', count: 63},
  {id: 'YTD', label: 'YTD', iv: 'D', sub: 'Year to date, daily candles', ytd: true},
  {id: '1Y', label: '1Y', iv: 'D', sub: 'One year, daily candles', count: 252},
  {id: '5Y', label: '5Y', iv: 'W', sub: 'Five years, weekly candles'},
  {id: 'Max', label: 'Max', iv: 'M', sub: 'All history, monthly candles'},
];
const RBY = Object.fromEntries(RANGES.map(r => [r.id, r]));
const CAL = ['D', 'W', 'M', 'Q', 'Y']; // always in the bar unless squeezed out for space; no star in More
const IVG = [
  {g: 'Seconds', note: '1–30 s bars: last 6 months only', items: [['1s', '1s', '1 second'], ['5s', '5s', '5 seconds'], ['10s', '10s', '10 seconds'], ['15s', '15s', '15 seconds'], ['30s', '30s', '30 seconds'], ['45s', '45s', '45 seconds']]},
  {g: 'Minutes', items: [['1m', '1m', '1 minute'], ['2m', '2m', '2 minutes'], ['3m', '3m', '3 minutes'], ['5m', '5m', '5 minutes'], ['10m', '10m', '10 minutes'], ['15m', '15m', '15 minutes'], ['30m', '30m', '30 minutes']]},
  {g: 'Hours', items: [['1h', '1h', '1 hour'], ['2h', '2h', '2 hours'], ['3h', '3h', '3 hours'], ['4h', '4h', '4 hours']]},
  {g: 'Days and Longer', fixed: true, items: [['D', 'D', 'Day'], ['W', 'W', 'Week'], ['M', 'M', 'Month'], ['Q', 'Q', 'Quarter'], ['Y', 'Y', 'Year']]},
];
const dragPx = (f, p0, dy) => KC.snap(f.priceAt(f.y(p0) + dy), 0.01);
const IV = {}; IVG.forEach(g => g.items.forEach(([id, short, long]) => {IV[id] = {id, short, long, g: g.g, fixed: !!g.fixed};}));
const ivLabel = id => (IV[id] ? IV[id].short : id);
const ivTip = id => (IV[id] ? IV[id].long : id);
// the mock data kit has bars for 1m 5m 15m 30m 1h 4h 1D 1W 1M 1Q 1Y: every other interval draws the nearest of these
const DATA = {'1s': '1m', '5s': '1m', '10s': '1m', '15s': '1m', '30s': '1m', '45s': '1m', '1m': '1m', '2m': '1m', '3m': '1m', '5m': '5m', '10m': '5m', '15m': '15m', '30m': '30m', '1h': '1h', '2h': '1h', '3h': '4h', '4h': '4h',
  D: '1D', W: '1W', M: '1M', Q: '1Q', Y: '1Y'};
const COUNT = {'30m': 260, '1h': 80, '4h': 48, '1D': 360}; // enough warmup for moving averages and range views
const MAS = [5, 10, 20, 50, 200], MA_CLS = {5: 'ch-ma5', 10: 'ch-ma10', 20: 'ch-ma20', 50: 'ch-ma50', 200: 'ch-ma200'};
const INTRA = iv => /m$|h$/.test(iv);
const TILE_IVS = ['D', 'W', 'M', 'Q', 'Y', '1m', '5m', '15m', '30m', '1h', '4h'];
const daysN = (td, n) => {const out = []; for (let d = td; out.length < n && d > td - n * 3; d--) if (KD.dayInfo(d).trading) out.unshift(d); return out;};
const sg = (v, dp) => (v > 0 ? '+' : v < 0 ? MINUS : '') + F.n(Math.abs(v), dp);
const inst = (st, id) => (st.chart.inst && st.chart.inst[id]) || {};
const putInst = (A, id, patch) => A.put('chart', s => ({inst: {...s.inst, [id]: {...(s.inst || {})[id], ...patch}}}));
const boxOfEl = el => {const r = el.getBoundingClientRect(), w = +el.getAttribute('data-w') || r.width; return {r, k: r.width / w || 1};};
const local = e => {const {r, k} = boxOfEl(e.currentTarget); return {x: (e.clientX - r.left) / k, y: (e.clientY - r.top) / k};};
const btnBox = e => {const t = e.currentTarget, root = t.closest('[data-root]'); return root ? KU.box(t, root, root.offsetWidth || 1440) : {x: 0, y: 0, w: 0, h: 0};};

// the bars of an instance: full enough for moving averages and panning; a range sets the visible slice (from..to)
const barsOf = (A, sym, iv, ext, range) => {
  const rp = A.st.replay, d = DATA[iv] || '5m';
  return A.memo('ch.bars.' + sym + iv + (ext ? 'x' : '') + (range === '5D' ? '5d' : ''), [rp.on && rp, F.timeKey()], () => {
    if (range === '5D' && d === '30m') {
      const td = rp.on ? rp.day : 0, ds = daysN(td, 7); // 5 trading days plus 2 for MA warmup
      let t = 0; const out = [];
      for (const day of ds) for (const b of KD.bars(sym, '30m', {day, ext, ...(rp.on && day === td ? {until: rp.minute} : {})})) out.push({...b, t: t++});
      return out;
    }
    if (INTRA(d)) return KD.bars(sym, d, {ext, ...(rp.on ? {day: rp.day, until: rp.minute} : {}), ...(COUNT[d] ? {count: COUNT[d]} : {})});
    let b = KD.bars(sym, d, COUNT[d] ? {count: COUNT[d]} : undefined);
    if (rp.on) b = b.filter(x => x.day <= rp.day);
    return b;
  });
};
const rangeFrom = (bars, range, rp) => {
  if (!range || !bars.length) return -1;
  const r = RBY[range]; if (!r) return -1;
  if (range === '5D') {const first = daysN(rp.on ? rp.day : 0, 5)[0]; const i = bars.findIndex(b => (b.tradeDay != null ? b.tradeDay : b.day) >= first); return i < 0 ? 0 : i;}
  if (r.ytd) {const i = bars.findIndex(b => b.day >= -337); return i < 0 ? 0 : i;}
  if (r.count) return Math.max(0, bars.length - r.count);
  return 0; // 5Y, Max: all available bars
};
// Peek: the whole of a past trade date (its own memo per symbol, interval and date)
const pastBars = (A, sym, iv, ext, day) => A.memo('ch.pbars.' + sym + iv + day + (ext ? 'x' : ''), [F.timeKey()], () => {
  const d = DATA[iv] || '5m';
  return KD.bars(sym, d, {day, ext, ...(COUNT[d] ? {count: COUNT[d]} : {})});
});
const withLast = (A, bars, q) => A.memo('ch.wl', [bars, q && q.last], () => {
  const n = bars.length; if (!n || !q || q.replay) return bars;
  const l = bars[n - 1], c = q.last; if (l.c === c) return bars;
  const r = bars.slice(); r[n - 1] = {...l, c, h: Math.max(l.h, c), l: Math.min(l.l, c)}; return r;
});

// the lines of a symbol: average cost, working orders, alerts, the draft's entry / stop / target
// the draft's own lines, one set per order type (r13/ORDER-WINDOW-TYPES.md 5): prices from KD.ticket's levels; marks that move with the quote are drawn but not dragged (D18); option drafts draw none (D17)
const draftLines = (A, d, t, dv, drag, dp, noLive) => {
  const E = (KD.ORDER_MENU || []).find(e => e.id === (KD.entryOf ? KD.entryOf(d.type, d.tif) : d.type)), L = t.levels || {}, q = A.q(d.sym), out = [], buy = d.side !== 'SELL', S = buy ? 'Buy ' : 'Sell ', n = ' · ' + F.n(t.shares || d.qty || 0, 0), P = v => F.n(v, dp);
  if (!E || !q || d.kind === 'opt' || d.opt) return out;
  const at = (k, v) => (drag && drag.key === 'd:' + k ? drag.px : v);
  const line = (k, field, v, label, cls, x) => {if (v == null || !(v > 0)) return; const pv = at(k, v); out.push({id: 'd:' + k, kind: 'draft', field, price: pv, label: label(pv), cls, drag: true, ...x});};
  const mark = (k, v, label) => {if (noLive || v == null || !(v > 0)) return; out.push({id: 'd:' + k, kind: 'draft', field: k, price: v, label, cls: 'ch-l-peg', drag: false, fixed: true, tip: 'It moves with the quote: set the offset or the cap in the ticket'});};
  const near = buy ? q.ask : q.bid, tk = (KD.SY[d.sym] && KD.SY[d.sym].minTick) || 0.01, grid = v => Math.round(Math.round(v / tk) * tk * 100) / 100;
  const trailW = px => {const a = Math.abs(px - q.last), pct = d.trail && d.trail.pct != null && !(d.trail.amt > 0); return a < tk ? {} : {trail: pct ? {pct: Math.max(0.01, +((a / q.last) * 100).toFixed(2))} : {amt: grid(a)}, initStop: null};}; // a dragged trailing line sets the trail: its distance to the last price
  const capL = () => line('cap', 'cap', d.cap, v => 'Cap ' + P(v), 'ch-l-entry');
  switch (E.id) {
    case 'LMT': case 'LMT+OPG': case 'LOC': line('entry', 'entry', dv('entry'), v => S + (E.id === 'LMT' ? 'limit ' : E.id === 'LOC' ? 'limit on close ' : 'limit on open ') + P(v) + n, 'ch-l-entry'); break;
    case 'MKT': case 'MTL': mark('mkt', near, 'Market ≈ ' + P(near)); break;
    case 'MIDPRICE': mark('mid', L.mid, 'Mid ≈ ' + F.n(L.mid, 3)); capL(); break;
    case 'STP': line('entry', 'entry', dv('entry'), v => S + 'stop ' + P(v) + n, 'ch-l-entry ch-l-stp'); break;
    case 'STP LMT': line('trigger', 'trigger', dv('trigger'), v => S + 'stop ' + P(v) + n, 'ch-l-entry ch-l-stp'); line('entry', 'entry', dv('entry'), v => 'Limit ' + P(v), 'ch-l-entry'); break;
    case 'TRAIL': case 'TRAIL LIMIT': case 'TRAIL MIT': {
      const mit = E.id === 'TRAIL MIT', s0 = noLive ? d.initStop : L.start;
      if (s0 > 0) line('trail', 'trail', s0, v => (mit ? 'Trailing trigger ' : 'Trailing stop ') + P(v) + (noLive ? '' : ' · ' + F.n(Math.abs(v - q.last), 2) + (mit ? (v > q.last ? ' above' : ' below') : ' behind')), 'ch-l-entry ch-l-stp', noLive ? {field: 'initStop'} : {write: trailW, band: true});
      if (E.id === 'TRAIL LIMIT' && (!noLive ? L.limit != null : s0 > 0 && d.lmtOffset != null)) {const l0 = noLive ? s0 + (buy ? +d.lmtOffset : -d.lmtOffset) : L.limit, lv = at('lmtOffset', l0); line('lmtOffset', 'lmtOffset', lv, v => 'Limit ' + P(v), 'ch-l-entry', {write: px => ({lmtOffset: Math.max(0, grid(Math.abs(px - (s0 || px))))})});}
      break;
    }
    case 'MIT': line('trigger', 'trigger', dv('trigger'), v => S + 'if touched ' + P(v) + n, 'ch-l-entry ch-l-stp'); break;
    case 'LIT': line('trigger', 'trigger', dv('trigger'), v => S + 'if touched ' + P(v) + n, 'ch-l-entry ch-l-stp'); line('entry', 'entry', dv('entry'), v => 'Limit ' + P(v), 'ch-l-entry'); break;
    case 'REL': mark('peg', L.peg, (buy ? 'Bid + ' : 'Ask − ') + (d.offsetMode === 'pct' ? F.n(+d.offset || 0, 2) + ' %' : F.n(+d.offset || 0, 2)) + ' ≈ ' + P(L.peg)); capL(); break;
    case 'SNAP MID': case 'SNAP MKT': mark('peg', L.peg, 'Snaps to ≈ ' + P(L.peg)); break;
    default: break; // Market on Open, Market on Close: no price line (the chart's corner says so)
  }
  return out;
};
const lineItems = (A, sym, drag, noLive) => {
  const st = A.st, rp = st.replay;
  return A.memo('ch.items.' + sym + (noLive ? ':nl' : ''), [KA.positions(A), KA.orders(A, sym), KA.alerts(A), st.draft, drag, rp.on, F.timeKey(), !!noLive], () => {
    const it = [], dp = F.dp(sym);
    const p = KA.positions(A).find(x => x.sym === sym && x.kind === 'STK');
    if (p) it.push({id: 'avg', kind: 'avg', price: p.avg, label: 'Avg ' + F.n(p.avg, dp) + ' · ' + F.n(p.qty, 0), cls: 'ch-l-avg'});
    KA.orders(A, sym).forEach(o => {
      // a working order draws its main line: the limit, the stop, the trigger, or the trailing stop now (r13/ORDER-WINDOW-TYPES.md 5); pegged and snapped prices move with the quote and draw none; option orders draw none (D17)
      const tr = /^TRAIL/.test(o.type), byStop = o.type === 'MIT', q0 = tr && !noLive ? A.q(sym) : null, ta = tr && o.trail && q0 ? (o.trail.amt > 0 ? +o.trail.amt : (q0.last * (+o.trail.pct || 0)) / 100) : 0;
      const main = o.kind === 'opt' || /^(MIDPRICE|REL|SNAP)/.test(o.type) ? null : byStop ? o.stop : tr ? (o.initStop > 0 ? o.initStop : ta ? KC.snap(q0.last + ((o.type === 'TRAIL MIT' ? o.side !== 'BUY' : o.side === 'BUY') ? ta : -ta), 0.01) : null) : o.px;
      if (o.status === 'Rejected' || main == null || (rp.on && (o.day > rp.day || (o.day === rp.day && o.minute > rp.minute)))) return;
      const key = byStop ? 'stop' : 'px', dragged = drag && drag.key === 'o:' + o.id, pend = o.pending && o.pending[key], px = dragged ? drag.px : pend || main;
      // the label names the line's own level in a few words (a long sentence ran off the window's narrow chart): 'Buy trailing stop 185.94 × 100', 'Buy if touched 182.36 × 100'
      const LW = {'TRAIL': 'trailing stop', 'TRAIL LIMIT': 'trailing stop', 'TRAIL MIT': 'trailing trigger', MIT: 'if touched', LIT: 'limit if touched, limit', 'STP LMT': 'stop limit, limit', LOC: 'limit on close'}[o.type];
      const lab = LW && !o.words ? (o.side === 'BUY' ? 'Buy ' : 'Sell ') + LW + ' ' + F.n(main, dp) + ' × ' + F.n(o.qty - (o.filled || 0), 0) : o.lineLabel;
      it.push({id: 'o:' + o.id, kind: 'order', oid: o.id, price: px, base: main, pkey: key, can: o.can, label: lab + (o.hoursMark ? ' · ' + o.hoursMark : ''),
        pend: dragged ? '→ ' + F.n(px, dp) + ' · Modify…' : o.pendingText, cls: 'ch-l-ord ' + (o.side === 'BUY' ? 'ch-buy' : 'ch-sell'), drag: o.can.modify && !tr, fixed: tr});
    });
    KA.alerts(A).filter(a => a.sym === sym && a.on && a.level).forEach(a => { // a kind with a price level has a tag; a plain above/below alert drags
      const dragged = drag && drag.key === 'a:' + a.id, px = dragged ? drag.px : a.px, mv = !a.kind || a.kind === 'up' || a.kind === 'down';
      it.push({id: 'a:' + a.id, kind: 'alert', aid: a.id, price: px, label: 'Alert ' + F.n(px, dp), cls: 'ch-l-alert', drag: mv, fixed: !mv, bell: true, tip: a.text + (a.note ? ' \u00b7 ' + a.note : '')});
    });
    const d = st.draft;
    if (d && d.sym === sym && !rp.on) {
      const t = KA.ticketOf(A) || {}, dv = k => (drag && drag.key === 'd:' + k ? drag.px : d[k]), hasE = !noLive || d.entry > 0;
      draftLines(A, d, t, dv, drag, dp, noLive).forEach(x => it.push(x));
      if (d.stop != null) it.push({id: 'd:stop', kind: 'draft', field: 'stop', price: dv('stop'), label: 'Stop ' + F.n(dv('stop'), dp) + (hasE && t.riskUsd != null ? ' · ' + MINUS + '$' + F.n(t.riskUsd, 0) : ''), cls: 'ch-l-stop', drag: true});
      if (d.target != null) it.push({id: 'd:target', kind: 'draft', field: 'target', price: dv('target'), label: 'Target ' + F.n(dv('target'), dp) + (hasE && t.rMultiple != null ? ' · +' + F.n(t.rMultiple, 1) + ' R' : ''), cls: 'ch-l-target', drag: true});
    }
    return it;
  });
};

// the static drawing of one frame (memoised per instance)
const drawing = (f, bars, o) => {
  const pw = f.box.w, ph = f.box.h;
  const grid = f.yTicks.map(t => 'M0 ' + t.y + 'H' + pw).join('');
  const bands = f.bands.map(b => ({x: b.x, w: b.w, h: ph}));
  const tx = [];  // every label is HTML over the SVG (the runtime cannot put text inside SVG)
  if (o.ext) f.bands.forEach(b => {const n = ({early: 'Early', overnight: 'Overnight', pre: 'Pre-market', after: 'After-hours', weekend: 'Weekend'})[b.session]; if (n && b.w > 64) tx.push({t: n, cls: 'ch-tx ch-bandt', style: 'left:' + (b.x + 4) + 'px;top:2px'});});
  const seps = f.seps.map(s => ({d: 'M' + s.x + ' 0V' + ph}));
  f.yTicks.forEach(t => tx.push({ty: t.y, t: t.label, cls: 'ch-tx ch-yt', style: 'left:' + (pw + 6) + 'px;top:' + (t.y - 8) + 'px'}));
  f.xTicks.forEach(t => {const tw = t.label.length <= 6 ? 60 : Math.ceil(t.label.length * 7.2 + 8); tx.push({t: t.label, cls: 'ch-tx ch-xt' + (t.major ? ' ch-maj' : ''), style: (tw > 60 ? 'width:' + tw + 'px;' : '') + 'left:' + Math.max(0, Math.min(pw - tw, t.x - tw / 2)) + 'px;top:' + (ph + 2) + 'px'});});
  const ma = o.mas.map(m => ({d: f.paths.ma[m] || '', cls: 'ch-ma ' + MA_CLS[m]}));
  const hl = [f.hi, f.lo].filter(Boolean).filter(h => h.i >= 0).map((h, k) => {
    const dx = h.side === 'l' ? -22 : 22, x = h.x + dx, y = h.y + (k ? 3 : -13);
    const hw = String(h.label).length * 7.7 + 4; // the day's high and low: where the text lies, so a line's label can hide it (Peek, fix 1)
    tx.push({t: h.label, cls: 'ch-tx ch-hlt', style: (dx < 0 ? 'right:' + (o.W - x + 3) : 'left:' + (x + 3)) + 'px;top:' + y + 'px', hy: y, hx1: dx < 0 ? x - 3 : x + 3 + hw});
    return {d: 'M' + h.x + ' ' + h.y + 'H' + x};
  });
  const grid2 = grid;
  return {grid: grid2, bands, seps, ma, hl, tx};
};

const pickRange = (A, id, rid) => {const r = RBY[rid]; if (!r) return; putInst(A, id, {range: r.id, iv: r.iv, zoom: 0, pan: 0, baseWant: 0});};
const pickIv = (A, id, iv) => {if (!IV[iv]) return; putInst(A, id, {iv, range: null, zoom: 0, pan: 0, baseWant: 0});};
const ivMenu = (A, id, cur, shownCal) => {
  const pins = (A.st.chart.pins || []).filter(p => IV[p] && !IV[p].fixed);
  const out = [];
  for (const g of IVG) {
    const raw = g.fixed && Array.isArray(shownCal) ? g.items.filter(([iv]) => !shownCal.includes(iv)) : g.items;
    if (!raw.length) continue;
    out.push({g: g.g, note: g.note || '', hasNote: !!g.note, rowCls: 'ch-ivrow',
      items: raw.map(([iv, short, long]) => ({
        k: 'ch-iv-' + iv, label: short, sub: g.fixed ? long : '', hasSub: !!g.fixed, canPin: !g.fixed,
        labCls: g.fixed ? '' : 'num', tip: long,
        cls: 'ch-ivi' + (g.fixed ? ' ch-ivn' : '') + (iv === cur ? ' on' : ''),
        starCls: 'ch-star' + (pins.includes(iv) ? ' on' : ''), pinned: pins.includes(iv), unpinned: !pins.includes(iv),
        starTip: (pins.includes(iv) ? 'Unpin ' : 'Pin ') + long + (pins.includes(iv) ? ' from' : ' to') + ' the chart bar',
        pick: () => {pickIv(A, id, iv); A.do.close('pop');},
        star: e => {if (e && e.stopPropagation) e.stopPropagation(); A.put('chart', s => {const curP = (s.pins || []).filter(p => IV[p] && !IV[p].fixed); return {pins: curP.includes(iv) ? curP.filter(x => x !== iv) : curP.concat(iv)};});},
      }))});
  }
  return out;
};
const ivPopH = groups => 16 + groups.reduce((h, g) => {
  const rows = Math.max(1, Math.ceil(g.items.length / (g.g === 'Days and Longer' ? 4 : 5)));
  return h + 27 + rows * 26 + (rows - 1) * 4;
}, 0);
const rangeMenu = (A, id, curRange) => RANGES.map(r => ({
  k: 'ch-rp-' + r.id, label: r.label, sub: r.sub, cls: 'ch-rpi' + (r.id === curRange ? ' on' : ''),
  pick: () => {pickRange(A, id, r.id); A.do.close('pop');},
}));

const vals = (A, opts) => {
  const o = opts || {}, st = A.st, S = st.chart, id = o.id || 'main', mode = o.mode === 'tile' || o.mode === 'mini' ? o.mode : 'full';
  const sym = o.sym && KD.SY[o.sym] ? o.sym : st.nav.sym, me = inst(st, id);
  const rawIv = o.interval || me.iv || '5m', iv = IV[rawIv] ? rawIv : '5m', range = o.range !== undefined ? o.range : (me.range && RBY[me.range] ? me.range : null);
  const ext = S.ext !== false;
  const q = A.q(sym) || KD.quote(sym, 0), y = KD.SY[sym], dp = F.dp(sym), rp = st.replay, up = st.conn.up, gate = A.can.trade;
  const ps = o.priceState || null, noLive = !!ps && !ps.showQuote, psDelayed = !!ps && ps.state === 'delayed';
  const isIdx = y.type === 'IND', barExt = ext && !isIdx, delayed = ps ? psDelayed : y.dataType === 'delayed', frozen = ps ? ps.state === 'frozen' : !!q.frozen, ses = KA.session(A);
  const pop = st.ui.pop, ivOpen = !!pop && pop.id === 'chart.iv' && (!pop.arg || pop.arg.id === id), rangeOpen = !!pop && pop.id === 'chart.range' && (!pop.arg || pop.arg.id === id);
  const box = o.box || {w: 860, h: 420}, W = Math.max(200, box.w | 0), H = Math.max(60, box.h | 0);
  const tile = mode === 'tile', mini = mode === 'mini', small = tile && H < 260;
  const plotH = Math.max(40, H - (mode === 'full' ? BAR + RO : tile ? (small ? 28 : 28 + RO) : 0));
  const axW = mini ? 0 : (tile ? 51 : AX), fw = W - axW, fh = plotH - (mini ? 0 : TAX);
  const day = o.day != null && o.day < 0 && INTRA(DATA[iv]) ? o.day : null;   // Peek: the trade date of an older fill or cancelled order
  const raw = day != null ? pastBars(A, sym, iv, barExt, day) : barsOf(A, sym, iv, barExt, range), bars = day != null || noLive ? raw : withLast(A, raw, q);
  const mas = mini || st.prefs.ma === false ? [] : (S.mas || []);
  const hov = S.hov, drag = S.drag, items = mini ? [] : Array.isArray(o.items) ? o.items : lineItems(A, sym, drag, noLive);
  const refLast = noLive ? (bars.length ? bars[bars.length - 1].c : 0) : q.last;
  const near = items.filter(i => i.kind === 'draft' || i.kind === 'mark' || (i.kind === 'order' && i.price !== i.base) || (refLast > 0 && Math.abs(i.price - refLast) / refLast < 0.035)).map(i => i.price), inc = near.join(',');
  const zoom = me.zoom || 0, want0 = me.baseWant || Math.max(12, Math.round(INTRA(DATA[iv]) ? fw / (DATA[iv] === '1m' ? 3.5 : 4.2) : fw / 5.5));
  const want = Math.max(12, Math.min(bars.length || 12, Math.round(want0 * Math.pow(1.5, -zoom))));
  // Peek: a marked bar (o.pin) earlier than the latest window is brought into view, a little right of the middle
  const pi0 = o.pin ? KC.indexAtTime(bars, o.pin.day, o.pin.minute) : -1;
  const rFrom = range ? rangeFrom(bars, range, rp) : -1;
  let from, to;
  if (rFrom >= 0) {from = rFrom; to = bars.length - 1;}
  else if (pi0 >= 0 && pi0 < bars.length - want && !(me.pan > 0)) {from = Math.max(0, pi0 - Math.round(want * 0.6)); to = Math.min(bars.length - 1, from + want - 1);}
  else {const pan = Math.max(0, Math.min(Math.max(0, bars.length - want), me.pan || 0)); to = Math.max(0, bars.length - 1 - pan); from = Math.max(0, to - want + 1);}
  const f = A.memo('ch.f.' + id, [bars, fw, fh, inc, from, to, mas.join(), S.vol !== false, mini, F.timeKey()], () => mini
    ? KC.mini(bars, {x: 0, y: 2, w: fw, h: fh - 4}, {prevClose: q.prevClose})
    : KC.frame(bars, {x: 0, y: 0, w: fw, h: fh}, {ma: mas, include: near, from, to, interval: DATA[iv], volume: S.vol !== false, gapRight: 3, dp, ticksY: Math.max(3, Math.round(fh / 60)), weekOf: d => Math.floor((d + 4) / 7), dayLabel: d => F.dayShort(d), time: KD.chartTime()}));
  const base = {id, sym, full: mode === 'full', tile, mini, svgW: fw, svgH: plotH, vb: '0 0 ' + W + ' ' + plotH, W, H, plotStyle: 'height:' + plotH + 'px', cls: 'ch ch-' + mode + (frozen ? ' ch-fz' : '') + (st.prefs.hollow === false ? ' ch-filled' : '')};
  const head = headVals(A, sym, q, y, ses, isIdx, delayed, frozen, gate, id, iv, range, mode, o);
  if (mini) {
    const ref = f.y ? f.y(q.prevClose) : 0;
    return {...base, head, mpath: f.paths.line, mbase: 'M0 ' + ref + 'H' + fw, mcls: q.chg >= 0 ? 'ch-mline up' : 'ch-mline down', pop: {on: false}, rpop: {on: false}};
  }
  {const m = FR.get(A) || {}; m[id] = {f, bars}; FR.set(A, m);}
  const dr = A.memo('ch.d.' + id, [f, ext, mas.join()], () => drawing(f, bars, {ext, mas, W}));
  // crosshair: our own hover, or another instance's time when sync.cross
  let cross = {on: false}, link = {on: false}, hi = -1;
  if (hov && hov.id === id) {
    const c = KC.cross(f, hov.x, hov.y); hi = c.i;
    const b = bars[c.i];
    cross = {on: true, d: 'M' + c.x + ' 0V' + fh + (c.inside ? 'M0 ' + c.y + 'H' + fw : ''), py: c.inside, pTop: c.y - 9, pLabel: c.priceLabel, tx: Math.max(30, Math.min(fw - 30, c.x)), tLabel: b ? timeLabel(b, DATA[iv], barExt) : '', tStyle: 'left:' + Math.max(0, Math.min(fw - 200, c.x - 100)) + 'px', pStyle: 'top:' + (c.y - 9) + 'px'};
  } else if (hov && o.sync && o.sync.cross !== false && hov.day != null) {
    const i = KC.indexAtTime(bars, hov.day, hov.minute);
    if (i >= f.from && i <= f.to) link = {on: true, d: 'M' + f.x(i) + ' 0V' + fh};
  }
  const pin = o.pin || me.pin, pinI = pin ? KC.indexAtTime(bars, pin.day, pin.minute) : -1;
  const ri = hi >= 0 ? hi : pinI >= 0 ? pinI : bars.length - 1, rb = bars[ri], r = KC.readout(bars, ri, {dp, time: KD.chartTime()});
  const pinCol = pinI >= f.from && pinI <= f.to && f.vol ? {on: true, x: f.x(pinI) - Math.max(2, f.step / 2), w: Math.max(4, f.step), y: f.vol.y, h: f.vol.h, lStyle: 'left:' + Math.min(fw - 90, f.x(pinI) + 6) + 'px;top:' + (f.vol.y - 16) + 'px', label: o.pin ? '' : 'Vol ' + r.vol} : {on: false};
  const ro = {time: rb ? (tile ? (INTRA(DATA[iv]) || /^(1M|1Q|1Y)$/.test(DATA[iv]) ? rb.label : F.dayShort(rb.day)) : timeLabel(rb, DATA[iv], barExt)) : '', o: r.o, h: r.h, l: r.l, c: r.c, chg: r.chg + ' (' + r.chgPct + ')', chgCls: 'num ' + (r.dir > 0 ? 'up' : r.dir < 0 ? 'down' : ''), vol: r.vol,
    tag: hi >= 0 ? '' : pinI >= 0 ? (o.pin && o.pinTag) || 'Pinned' : (noLive || psDelayed ? '' : 'Latest'), hasTag: hi < 0 && (pinI >= 0 || (!noLive && !psDelayed)), tagCls: pinI >= 0 && hi < 0 ? 'tag info' : 'tag',
    mas: tile ? [] : mas.map(m => {const v = KD.ma(bars, m)[ri]; return {k: m, label: 'MA ' + m, v: v == null ? '—' : F.n(v, dp), cls: 'ch-mak ' + MA_CLS[m]};})};
  // the last price: dotted line, axis tag, countdown or Frozen
  const ly = f.y(q.last), lin = ly >= 0 && ly <= f.plot.h, lastOn = lin && day == null && !noLive;
  const cd = rp.on ? '' : frozen ? 'Frozen' : KC.countdown(DATA[iv], KD.NOW.minute, barExt);
  const last = {on: lastOn, d: 'M0 ' + ly + 'H' + fw, style: 'top:' + (ly - 9) + 'px', label: F.n(q.last, dp), cd, hasCd: !!cd && !tile, cls: 'ch-lt ' + (frozen ? 'ch-lt-fz' : q.chg >= 0 ? 'ch-lt-up' : 'ch-lt-dn'), tip: frozen ? 'Frozen since ' + st.conn.lostAt + ': the last price IB sent' : psDelayed ? 'Delayed price' : 'Last price; ' + (INTRA(DATA[iv]) ? 'time left in this bar' : 'time left until the session closes')};
  const vp = st.prefs.vap && !tile ? profileVals(A, sym, f, fw, rp) : {on: false};
  // lines and their labels
  const lv = KC.levels(f, items, {gap: 26});
  const lines = lv.filter(l => !l.off).map(l => ({d: 'M0 ' + l.y + 'H' + fw, cls: 'ch-line ' + l.cls}));
  const labels = tile && small ? [] : lv.map(l => labelVals(A, l, f, sym, id, dp, gate, tile));
  // a high or low label under a line's label gives way to it (the line's label is right-aligned at the plot's edge)
  const clash = t => t.hy != null && labels.length > 0 && lv.some(l => Math.abs(l.labelY - (t.hy + 8)) < 20 && t.hx1 > fw - 4 - (String(l.label || '').length * 7.26 + 26));
  // risk and reward zones of the draft
  const ent = lv.find(l => l.id === 'd:entry'), stp = lv.find(l => l.id === 'd:stop'), tgt = lv.find(l => l.id === 'd:target'), t = ent && KA.ticketOf(A);
  const zone = (a, b, cls, text) => {const z = KC.zone(f, a.price, b.price); return {y: z.y, h: z.h, w: fw, cls, tCls: 'ch-tx ch-zt num', text, tStyle: 'left:8px;top:' + (z.y + z.h / 2 - 8) + 'px', hasText: !!text && z.h > 14};};
  const zones = [];
  if (ent && stp) zones.push(zone(ent, stp, 'ch-z-loss', t && t.riskUsd != null ? MINUS + '$' + F.n(t.riskUsd, 0) : ''));
  if (ent && tgt) zones.push(zone(ent, tgt, 'ch-z-gain', t && t.rMultiple != null ? '+' + F.n(t.rMultiple, 1) + ' R' : ''));
  const tb = lv.find(l => l.band), dq = tb && !noLive && A.q(sym);
  if (tb && dq) zones.push(zone(tb, {price: dq.last}, 'ch-z-trail', '')); // the trail: a faint band from the last price to the stop
  const dd = A.st.draft;
  // the corner note sits at the plot's foot, clear of the session band names along its top (review S7); an option ticket says why its prices are not drawn (D17)
  const note1 = dd && dd.sym === sym && !rp.on ? (dd.opt ? 'Option prices are not drawn on the stock chart.' : dd.type === 'MOC' || (dd.type === 'MKT' && dd.tif === 'OPG') ? 'No price line: it takes the auction price.' : '') : '';
  if (note1) zones.push({y: 0, h: 0, w: 0, cls: 'ch-z-none', tCls: 'ch-tx ch-zt', text: note1, tStyle: 'left:8px;top:' + Math.max(6, f.box.h - 24) + 'px', hasText: true});
  const empty = bars.length ? {on: false} : !ext && INTRA(DATA[iv]) ? {on: true, text: 'No regular-hours bars yet for ' + sym + (rp.on ? ' at ' + F.hmIn(rp.minute < 0 ? rp.day - 1 : rp.day, rp.minute < 0 ? rp.minute + 1440 : rp.minute, {tz: true}) : '') + '.', act: 'Show Extended Hours', run: () => A.put('chart', {ext: true})}
    : {on: true, text: 'No ' + (IV[iv] ? IV[iv].long.toLowerCase() : iv) + ' bars for ' + sym + ' here.', act: 'Show Daily Bars', run: () => pickIv(A, id, 'D')};
  const td = me.draw && me.draw.b ? toolDraw(bars, f, me.draw, dp, IVMIN[DATA[iv]] || 5) : null;
  const tool = td ? {on: true, paths: td.paths.map(d => ({d})), dashed: td.dashed.map(d => ({d})), marks: td.marks, hasBox: !!td.box, box: td.box || {x: 0, y: 0, w: 0, h: 0}, title: td.title, rules: td.rules.map(t => ({t, cls: / no$/.test(t) ? 'ch-rule ch-rule-no' : 'ch-rule'})), clear: () => putInst(A, id, {draw: null})} : {on: false};
  const bar = mode === 'full' ? barVals(A, id, iv, range, ext, rp, ivOpen, rangeOpen, W) : {};
  const zoomBy = (dz) => {const m0 = inst(A.st, id), baseW = m0.range ? f.n : (m0.baseWant || 0); putInst(A, id, {range: null, baseWant: baseW, zoom: Math.max(-4, Math.min(6, (m0.zoom || 0) + dz))});};
  const svgEv = {
    move: e => {const p = local(e), c = KC.cross(f, p.x, p.y), b = bars[c.i]; const h = S.hov; if (h && h.id === id && Math.abs(h.x - p.x) < 0.5 && Math.abs(h.y - p.y) < 0.5) return; A.put('chart', {hov: {id, x: p.x, y: p.y, i: c.i, day: b ? b.day : null, minute: b ? b.minute : null, at: A.st.tick}});},
    leave: () => {if (A.st.chart.hov && A.st.chart.hov.id === id) A.put('chart', {hov: null});},
    down: e => {
      if (e.button != null && e.button !== 0) return;
      const p = local(e), tool0 = inst(A.st, id).tool;
      if (tool0) {
        const c = KC.cross(f, p.x, p.y), a = {i: c.i, p: c.price};
        putInst(A, id, {draw: {tool: tool0, a, b: null}});
        A.drag(e, {threshold: 2, move: m => {const c2 = KC.cross(f, p.x + m.dx, p.y + m.dy); putInst(A, id, {draw: {tool: tool0, a, b: {i: c2.i, p: c2.price}}});}, end: m => {if (!m.moved || m.cancelled) putInst(A, id, {draw: null});}});
        return;
      }
      if (p.x > fw) return;
      const onAxis = p.y >= fh, m0 = inst(A.st, id), baseW = m0.range ? f.n : (m0.baseWant || 0), pan0 = m0.pan || 0, z0 = m0.zoom || 0, step0 = Math.max(2, f.step);
      A.drag(e, {threshold: 4, cursor: onAxis ? 'ew-resize' : 'grabbing',
        move: m => {
          if (onAxis) putInst(A, id, {range: null, baseWant: baseW, zoom: Math.max(-4, Math.min(6, z0 + m.dx / 90))});
          else putInst(A, id, {range: null, baseWant: baseW, pan: Math.max(0, Math.min(Math.max(0, bars.length - 12), Math.round(pan0 + m.dx / step0)))});
        },
        end: m => {if (m.moved) {DRAG_AT.set(id, Date.now());}}});
    },
    click: e => {if (inst(A.st, id).tool || Date.now() - (DRAG_AT.get(id) || 0) < 250) return; const p = local(e), c = KC.cross(f, p.x, p.y), b = bars[c.i]; if (!b || p.x > fw || p.y >= fh) return; const cur = inst(A.st, id).pin; putInst(A, id, {pin: cur && cur.day === b.day && cur.minute === b.minute ? null : {day: b.day, minute: b.minute}});},
    wheel: e => {
      if (e.cancelable && e.preventDefault) e.preventDefault();
      const dx = e.deltaX || 0, dy = e.deltaY || 0;
      if (Math.abs(dx) > Math.abs(dy) && Math.abs(dx) > 1) {
        const m0 = inst(A.st, id), baseW = m0.range ? f.n : (m0.baseWant || 0), dp2 = Math.round(dx / Math.max(4, f.step));
        putInst(A, id, {range: null, baseWant: baseW, pan: Math.max(0, Math.min(Math.max(0, bars.length - 12), (m0.pan || 0) - dp2))});
      } else if (Math.abs(dy) > 1) zoomBy(dy < 0 ? 0.5 : -0.5);
    },
    menu: e => A.do.ctx(e, chartMenu(A, id, sym, iv, isIdx, gate, q, f, e)),
  };
  const ivGroups = ivOpen ? ivMenu(A, id, iv, mode === 'full' ? bar.cal : null) : null;
  return {...base, head, bar, ro, f: {up: f.paths.upBody, down: f.paths.downBody, upW: f.paths.upWick, downW: f.paths.downWick, vu: f.paths.volUp, vd: f.paths.volDown},
    dr: lastOn || labels.length ? {...dr, tx: dr.tx.filter(t => (!lastOn || t.ty == null || t.ty < ly - 18 || t.ty > ly + 30) && !clash(t))} : dr, cross, link, last, lines, labels, zones, tool, empty, pinCol, vp, ev: svgEv, axStyle: 'width:' + axW + 'px', llStyle: 'width:' + fw + 'px', note: mode === 'full' ? KA.note(A, 'alerts') : {on: false},
    readout: mode === 'full' || (tile && !small), small, tileHead: tile,
    pop: ivOpen ? {on: true, ...KA.place(A, {w: 332, h: ivPopH(ivGroups)}, {side: 'bottom', align: 'start', tip: false}), groups: ivGroups} : {on: false},
    rpop: rangeOpen ? {on: true, ...KA.place(A, {w: 224, h: 288}, {side: 'bottom', align: 'start', tip: false}), items: rangeMenu(A, id, range)} : {on: false},
    hasLabels: labels.length > 0, ivCls: 'ch-ivb'};
};

// a candle of the day is named by its whole span, so that nobody has to ask whether a time is its beginning or its end (the owner, 2026-12-24)
const spanOf = (d, m, len, ext) => {const e = KC.barEnd(m, len, ext); return F.span(d, m, e < m ? d + 1 : d, e);};
const minutesOf = d => {const m = /^(\d+)([mh])$/.exec(d || ''); return m ? +m[1] * (m[2] === 'h' ? 60 : 1) : 0;};
const timeLabel = (b, d, ext) => (INTRA(d) ? F.dayLabel(F.toZone(b.day, b.minute).day) + ' · ' + (minutesOf(d) > 1 ? spanOf(b.day, b.minute, minutesOf(d), ext) : b.label) + ' ' + F.tzName() : /^(1M|1Q|1Y)$/.test(d) ? b.label : F.dayLabel(b.day));

const profileVals = (A, sym, f, fw, rp) => {
  const day = rp.on ? rp.day : 0, bins = A.memo('ch.vp.' + sym, [day], () => KD.volumeProfile(sym, day));
  const p = KC.profile(bins, f, Math.round(fw * 0.18));
  return {on: true, d: p.path, rows: p.rows.filter(r => r.poc).map(r => ({x: r.x, y: r.y, w: r.w, h: r.h})), cap: rp.on && rp.day ? 'Volume profile: computed by Keel' : 'Volume profile: last 5 days (IB)', capStyle: 'right:' + (AX + 6) + 'px;top:2px'};
};

const labelVals = (A, l, f, sym, id, dp, gate, tile) => {
  const can = l.fixed ? false : l.kind === 'order' ? l.can.modify && gate.ok : l.kind === 'draft' ? true : l.kind === 'alert';
  const dragging = A.st.chart.drag && A.st.chart.drag.key === l.id, pend = l.kind === 'order' && !!l.pend;
  const start = e => {
    if (!can || (e.button != null && e.button !== 0)) return;
    if (e.stopPropagation) e.stopPropagation();
    const p0 = l.price, y0 = f.y(p0);
    A.drag(e, {
      move: m => {const px = dragPx(f, p0, m.dy); if (A.st.chart.drag && A.st.chart.drag.px === px) return; A.put('chart', {drag: {key: l.id, px}});},
      end: m => {
        const d = A.st.chart.drag; A.put('chart', {drag: null});
        if (!m.moved || m.cancelled || !d) {if (!m.moved && l.kind === 'order') {A.do.select('order', l.oid); if (pend && gate.ok) A.do.review({kind: 'modify', orderId: l.oid});} return;}
        if (l.kind === 'order') A.do.pending(l.oid, d.px === l.base ? null : {[l.pkey || 'px']: d.px});
        else if (l.kind === 'alert') A.do.alertAt(sym, d.px, l.aid);
        else A.do.draft(l.write ? l.write(d.px) : {[l.field]: d.px});
      },
    });
  };
  const sel = A.st.sel, isSel = l.kind === 'order' && sel && sel.kind === 'order' && sel.id === l.oid;
  return {k: 'ch-lab-' + l.id.replace(':', '-'), text: (l.off === 'above' ? '↑ ' : l.off === 'below' ? '↓ ' : '') + (pend ? l.pend : l.label), cls: 'ch-lab ' + l.cls + (can ? ' ch-drag' : '') + (dragging ? ' ch-dragging' : '') + (isSel ? ' ch-lab-sel' : '') + (l.off ? ' ch-off' : ''),
    style: 'top:' + (l.labelY - 11) + 'px', bell: !!l.bell, grip: can && !tile, pend, down: start,
    tip: pend ? (gate.ok ? 'Click to review the change; drag to adjust it. Nothing is sent before Confirm.' : gate.why) : l.kind === 'order' ? (can ? 'Drag to change the price; nothing is sent until you review it' : gate.why || l.can && 'This order cannot be changed') : l.kind === 'alert' ? (l.tip ? l.tip + '. ' : '') + (can ? 'Drag to move the alert.' : 'Its level follows the alert.') + ' Keel watches it while it is open.' : l.kind === 'draft' && !l.fixed ? (l.write && l.field === 'trail' ? 'Drag to change the trail: its distance to the last price' : 'Drag to change the ' + ({entry: 'limit', trigger: 'trigger', lmtOffset: 'limit offset', cap: 'price cap'}[l.field] || l.field) + ' price of the ticket') : l.tip || 'Your average cost',
    modify: () => A.do.review({kind: 'modify', orderId: l.oid}), drop: e => {if (e && e.stopPropagation) e.stopPropagation(); A.do.pending(l.oid, null);},
    modCls: 'btn mini pri' + (gate.ok ? '' : ' off'), why: gate.ok ? 'Review the change before it is sent' : gate.why,
    pick: () => {}};
};

// 3k: four glass groups (Range | Interval + More | Tools | Extended Hours), separated by equal 16 px gaps; measured collapse by room W
const segW = s => Math.max(36, Math.ceil(s.length * 7.8 + 18));
const moreW = s => Math.max(54, Math.ceil(s.length * 7.8 + 31));
const pullW = s => Math.max(66, Math.ceil(s.length * 7.8 + 34));
const RANGE_SEG_W = RANGES.reduce((a, r) => a + segW(r.label), 0);
const TOOLS_FULL_W = 256, TOOLS_PULL_W = 68, EXT_W = 118, BAR_FIXED = 3 * 16 + 20 + 4; // 3 gaps (48) + bar padding (20) + 4 px margin

const barVals = (A, id, iv, range, ext, rp, ivOpen, rangeOpen, W) => {
  const S = A.st.chart, me = inst(A.st, id), pins = (S.pins || []).filter(p => IV[p] && !IV[p].fixed);
  const tool = me.tool || '';
  const at = (e, items) => {const b = btnBox(e); A.do.ctx({x: b.x, y: b.y + b.h + 4}, items);};
  const indItems = () => [
    {head: 'Moving Averages'}, ...MAS.map(m => ({label: 'MA ' + m, chk: (S.mas || []).includes(m), run: () => A.put('chart', s => ({mas: s.mas.includes(m) ? s.mas.filter(x => x !== m) : s.mas.concat(m).sort((a, b) => a - b)}))})),
    {sep: true}, {label: 'Volume', chk: S.vol !== false, run: () => A.put('chart', s => ({vol: s.vol === false}))},
    {label: 'Volume Profile', chk: !!A.st.prefs.vap, run: () => A.do.pref('vap', !A.st.prefs.vap)}];
  const measItems = () => [['ruler', 'Ruler'], ['prange', 'Price Range'], ['trange', 'Time Range']].map(([k, l]) => ({label: l, chk: tool === k, run: () => putInst(A, id, {tool: tool === k ? null : k})}));
  const patItems = () => [['tri', 'Triangle'], ['wedge', 'Wedge'], ['chan', 'Channel'], {sep: true}, ['ew3', 'Elliott Wave 3'], ['ew5', 'Elliott Wave 5'], ['ew8', 'Elliott Wave 8'], {sep: true}, ['hs', 'Head and Shoulders'], ['dt', 'Double Top'], ['db', 'Double Bottom']].map(x => (x.sep ? x : {label: x[1], chk: tool === x[0], run: () => putInst(A, id, {tool: tool === x[0] ? null : x[0]})}));

  const extraW = (rp.on ? 156 : 0) + (tool ? 190 : 0);
  const rPullLabel = range || 'Range', rPullW = pullW(rPullLabel);
  let rangeMode = 'seg', rW = RANGE_SEG_W, cal = CAL.slice(), pinShow = pins.slice(), toolsMode = 'full', tW = TOOLS_FULL_W;
  const ivW = () => {
    const shown = cal.concat(pinShow), inBar = shown.includes(iv), mLab = inBar ? 'More' : ivLabel(iv);
    return shown.reduce((a, p) => a + segW(ivLabel(p)), 0) + moreW(mLab);
  };
  const need = () => rW + ivW() + tW + EXT_W + BAR_FIXED + extraW;
  // order of giving way (3k): (1) range -> pull-down; (2) unpinned calendar intervals Q,Y then W,M then D -> More; (3) Indicators/Measure/Patterns -> Tools; (4) pinned intervals from the right
  if (need() > W) {rangeMode = 'pull'; rW = rPullW;}
  if (need() > W) cal = ['D', 'W', 'M'];
  if (need() > W) cal = ['D'];
  if (need() > W) cal = [];
  if (need() > W) {toolsMode = 'pull'; tW = TOOLS_PULL_W;}
  while (need() > W && pinShow.length > 0) pinShow.pop();

  const shown = cal.concat(pinShow), inBar = shown.includes(iv);
  const moreLabel = inBar ? 'More' : ivLabel(iv);
  return {
    cal, rangeSeg: rangeMode === 'seg', rangePull: rangeMode === 'pull',
    ranges: RANGES.map(r => ({k: 'ch-r-' + r.id, label: r.label, tip: r.sub, cls: 'seg-i' + (r.id === range ? ' on' : ''), pick: () => pickRange(A, id, r.id)})),
    rPullLabel, rPullCls: 'pull ch-pull ch-rpull' + (rangeOpen ? ' act' : '') + (range ? ' on' : ''),
    rPullTip: range ? RBY[range].sub : 'Choose a time range', rOpen: e => A.do.pop('chart.range', e, {id}),
    ivs: shown.map(p => ({k: 'ch-pin-' + p, label: ivLabel(p), tip: ivTip(p) + (DATA[p] !== p.replace(/^([DWMQY])$/, '1$1') && DATA[p] !== p ? ' (drawn with ' + DATA[p] + ' bars in this mock-up)' : ''), cls: 'seg-i' + (p === iv ? ' on' : ''), pick: () => pickIv(A, id, p)})),
    more: e => A.do.pop('chart.iv', e, {id}), moreCls: 'seg-i ch-more' + (ivOpen ? ' act' : '') + (inBar ? '' : ' on'), moreLabel,
    toolsFull: toolsMode === 'full', toolsPull: toolsMode === 'pull',
    ind: e => at(e, indItems()), meas: e => at(e, measItems()), pat: e => at(e, patItems()),
    toolsOpen: e => at(e, [{label: 'Indicators', sub: indItems()}, {label: 'Measure', sub: measItems()}, {label: 'Patterns', sub: patItems()}]),
    toolsCls: 'pull ch-pull ch-tpull' + (tool ? ' on' : ''),
    measCls: 'pull ch-pull' + (/ruler|range/.test(tool) ? ' on' : ''), patCls: 'pull ch-pull' + (tool && !/ruler|range/.test(tool) ? ' on' : ''),
    extCls: 'btn sm ch-ext-btn' + (ext ? ' on' : ''), extTip: (ext ? 'Hide' : 'Show') + ' the bars outside regular hours: Early, Overnight, Pre-market, After-hours and Weekend', ext: () => A.put('chart', s => ({ext: s.ext === false})),
    hasTail: !!tool || rp.on,
    hasTool: !!tool, toolText: tool ? (/ruler|range/.test(tool) ? 'Drag on the chart to measure.' : 'Drag across the bars of the pattern.') + ' Esc leaves the tool.' : '', clear: () => putInst(A, id, {tool: null, draw: null}),
    replaying: rp.on, replayText: rp.on ? 'Replaying ' + KD.dayInfo(rp.day).label : '',
  };
};

const chartMenu = (A, id, sym, iv, isIdx, gate, q, f, e) => {
  const tr = isIdx ? [] : [{label: 'Buy ' + sym + '…', off: !gate.ok, why: gate.why, run: () => A.do.ticket({sym, side: 'BUY'})}, {label: 'Sell ' + sym + '…', off: !gate.ok, why: gate.why, run: () => A.do.ticket({sym, side: 'SELL'})}, {sep: true}];
  return [...tr,
    ...(isIdx ? [] : (() => {const p = e && e.currentTarget ? KC.snap(KC.cross(f, local(e).x, local(e).y).price, 0.05) : null; return p > 0 ? [{label: 'Alert at ' + F.n(p, F.dp(sym)), run: () => A.do.alertAt(sym, p)}] : [];})()), // the price under the pointer, at once, with Undo
    {label: 'Add Alert\u2026', off: isIdx, why: isIdx ? 'An index has no alerts in Keel. Use its ETF.' : '', run: () => A.cmd('alert', {sym})},
    {label: 'Show Option Chain', off: isIdx, why: isIdx ? 'An index has no options in Keel. Trade its ETF or its options.' : '', run: () => A.do.symbol(sym, {page: 'trade', view: 'options'})},
    {sep: true},
    {label: 'Zoom In', run: () => {const m0 = inst(A.st, id); putInst(A, id, {range: null, baseWant: m0.range ? f.n : (m0.baseWant || 0), zoom: (m0.zoom || 0) + 1});}},
    {label: 'Zoom Out', run: () => {const m0 = inst(A.st, id); putInst(A, id, {range: null, baseWant: m0.range ? f.n : (m0.baseWant || 0), zoom: (m0.zoom || 0) - 1});}},
    {label: 'Extended Hours', chk: A.st.chart.ext !== false, run: () => A.put('chart', s => ({ext: s.ext === false}))},
    {label: 'Unpin Bar', off: !inst(A.st, id).pin, run: () => putInst(A, id, {pin: null})},
  ];
};

const tileIvMenu = (A, id, iv, range, o) => [
  {head: 'Range'}, ...RANGES.map(r => ({label: r.label, chk: r.id === range, run: () => (o && o.onRange ? o.onRange(r) : pickRange(A, id, r.id))})),
  {sep: true}, {head: 'Interval'}, ...TILE_IVS.map(x => ({label: ivLabel(x), chk: x === iv && !range, run: () => (o && o.onIv ? o.onIv(x) : pickIv(A, id, x))})),
];

const headVals = (A, sym, q, y, ses, isIdx, delayed, frozen, gate, id, iv, range, mode, o) => {
  const dp = F.dp(sym), st = A.st, rp = st.replay, key = ses.key, day = rp.on ? rp.day : 0, ps = o.priceState || null, noLive = !!ps && !ps.showQuote, psDelayed = !!ps && ps.state === 'delayed';
  const ext = key !== 'regular', tags = {early: 'Early', overnight: 'Overnight', pre: 'Pre-market', after: 'After-hours', weekend: 'Weekend', closed: 'Closed'};
  let extLine = '';
  if (ext && !isIdx && !noLive) {
    const closeDay = key === 'after' ? day : day - 1;
    const ds = KD.dayStats(sym, closeDay) || KD.dayStats(sym, day), close = key === 'after' && ds ? ds.close : q.prevClose;
    if (close) extLine = 'Close ' + F.hmIn(closeDay, 960, {refDay: closeDay}) + ' ' + F.n(close, dp) + ' · ' + tags[key] + ' ' + F.n(q.last, dp) + ' ' + sg((q.last - close) / close * 100, 2) + '%';
  }
  const t = isIdx ? KD.ticket({sym, side: 'BUY', qty: 1}) : null, idxText = t && t.refusal ? t.refusal.text : isIdx ? 'An index cannot be traded. Trade its ETF or its options.' : '';
  const btn = (side) => ({cls: 'btn sm ' + (side === 'BUY' ? 'up' : 'down') + (gate.ok ? '' : ' off'), why: gate.ok ? (side === 'BUY' ? 'Buy ' : 'Sell ') + sym + ': opens the ticket, nothing is sent' : gate.why, run: () => A.do.ticket({sym, side})});
  const closed = key === 'closed';
  const rpDay = rp.minute < 0 ? rp.day - 1 : rp.day, rpMin = rp.minute < 0 ? rp.minute + 1440 : rp.minute;
  return {sym, name: y.name, last: noLive ? '\u2013' : F.n(q.last, dp), lastCls: 'num ch-last' + (frozen ? ' ch-dim' : ''), chg: noLive ? '\u2013' : sg(q.chg, dp), pct: noLive ? '' : sg(q.chgPct, 2) + '%', hasPct: !noLive, chgCls: noLive ? 'num ch-chg' : 'num ch-chg ' + (q.chg >= 0 ? 'up' : 'down'),
    arrow: q.chg >= 0 ? '▲' : '▼', hasSes: ext && !extLine, ses: tags[key] || '', sesTip: ses.text, extLine, hasExt: !!extLine,
    lastTip: noLive ? (frozen ? 'Frozen since ' + st.conn.lostAt + ': not connected' : 'No live price') : psDelayed ? 'Delayed price' : 'Last trade ' + (rp.on ? 'as replayed: ' + F.dateTime(rpDay, rpMin, {tz: true}) : 'at ' + F.hmIn(0, KD.NOW.minute, {tz: true, refDay: 0})),
    lastTime: rp.on || !(o.box && o.box.w >= 1320) ? '' : (closed ? 'Market closed · last quote from ' + F.hmIn(day, 960, {refDay: day}) : 'Last trade ' + F.hmIn(0, KD.NOW.minute, {tz: true, refDay: 0})), // a narrower head has no room for it: it wrapped out of sight (the last price's tip says it)
    bid: isIdx ? '' : F.n(q.bid, dp) + ' × ' + F.n(q.ask, dp), sizes: isIdx ? '' : F.n(q.bidSize / 100, 0) + ' × ' + F.n(q.askSize / 100, 0), hasBook: !isIdx,
    range: F.n(q.low, dp) + '–' + F.n(q.high, dp), vol: isIdx ? '' : F.vol ? F.vol(q.volume) : F.k(q.volume), hasVol: !isIdx,
    delayed, frozen, frozenTip: frozen ? 'Prices stopped when the connection was lost' : '', frozenText: frozen ? 'Frozen since ' + String(st.conn.lostAt || '').replace(/:(\d\d)(?= |$)/, '') : '',
    trade: !isIdx, idx: isIdx, idxText, proxy: y.proxy || '', hasProxy: !!y.proxy, showProxy: () => A.do.symbol(y.proxy, {page: 'trade'}),
    buy: btn('BUY'), sell: btn('SELL'), options: () => A.do.symbol(sym, {page: 'trade', view: 'options'}),
    alert: () => A.cmd('alert', {sym}), alertTip: 'New Alert for ' + sym + ': a price, a move, volume, an indicator or an event (\u2325\u2318A)',
    ...(() => {const n = KA.alerts(A).filter(a => a.sym === sym && a.on).length; return {alertN: String(n), hasAlertN: n > 0, alertNTip: n + (n === 1 ? ' alert' : ' alerts') + ' on ' + sym + ': show them', alertList: e => {A.put('notifications', {tab: 'alerts', alSym: sym}); A.do.pop('notifications.pop', e);}};})(),
    tileIv: range ? range + ' · ' + ivLabel(iv) : ivLabel(iv), tileIvTip: 'Choose a range or interval', stepIv: e => {if (e && e.stopPropagation) e.stopPropagation(); const b = btnBox(e); A.do.ctx({x: b.x, y: b.y + b.h + 4}, tileIvMenu(A, id, iv, range, o));},
    remove: e => {if (e && e.stopPropagation) e.stopPropagation(); if (typeof o.onRemove === 'function') o.onRemove(sym);}, hasRemove: typeof o.onRemove === 'function',
    open: () => A.do.symbol(sym, {page: 'trade'})};
};


// measure and pattern tools: a drag from a to b (bar index and price); patterns read the pivots of the bars between them (Keel computes them)
const TOOL_NAMES = {ruler: 'Ruler', prange: 'Price Range', trange: 'Time Range', tri: 'Triangle', wedge: 'Wedge', chan: 'Channel', ew3: 'Elliott Wave 3', ew5: 'Elliott Wave 5', ew8: 'Elliott Wave 8', hs: 'Head and Shoulders', dt: 'Double Top', db: 'Double Bottom'};
const yn = (t, c) => t + ': ' + (c ? 'yes' : 'no');
const dur = m => (m >= 1440 ? Math.round(m / 1440) + 'd' : m >= 60 ? Math.floor(m / 60) + 'h ' + String(m % 60).padStart(2, '0') + 'm' : m + 'm');
const pivots = (bars, i0, i1, n, up) => {   // n + 1 alternating extremes, the first a low when up
  const pts = [], len = Math.max(1, i1 - i0);
  for (let k = 0; k <= n; k++) {
    const at = i0 + Math.round((len * k) / n), lo = Math.max(i0, at - Math.floor(len / n / 2)), hi = Math.min(i1, at + Math.floor(len / n / 2)), wantHi = (k % 2 === 1) === up;
    let best = at;
    for (let j = lo; j <= hi; j++) if (wantHi ? bars[j].h > bars[best].h : bars[j].l < bars[best].l) best = j;
    pts.push({i: best, p: wantHi ? bars[best].h : bars[best].l});
  }
  return pts;
};
const toolDraw = (bars, f, d, dp, ivMin) => {
  if (!d || !d.b || !bars.length) return null;
  const i0 = Math.max(0, Math.min(d.a.i, d.b.i)), i1 = Math.min(bars.length - 1, Math.max(d.a.i, d.b.i)), X = i => f.x(i), Y = p => f.y(p), up = d.b.p >= d.a.p;
  const out = {paths: [], dashed: [], marks: [], rules: [], title: TOOL_NAMES[d.tool]}, line = pts => pts.map((q, k) => (k ? 'L' : 'M') + X(q.i) + ' ' + Y(q.p)).join('');
  const mk = (q, t, below) => out.marks.push({t, style: 'left:' + (X(q.i) - 20) + 'px;top:' + (Y(q.p) + (below ? 4 : -18)) + 'px'});
  if (d.tool === 'ruler' || d.tool === 'prange' || d.tool === 'trange') {
    const dp2 = d.b.p - d.a.p, n = i1 - i0;
    if (d.tool !== 'trange') out.rules.push((dp2 >= 0 ? '+' : MINUS) + F.n(Math.abs(dp2), dp) + ' (' + (dp2 >= 0 ? '+' : MINUS) + F.n(Math.abs(dp2 / d.a.p * 100), 2) + '%)');
    if (d.tool !== 'prange') out.rules.push(n + ' bars · ' + dur(n * ivMin));
    if (d.tool === 'ruler') out.paths.push('M' + X(d.a.i) + ' ' + Y(d.a.p) + 'L' + X(d.b.i) + ' ' + Y(d.b.p));
    if (d.tool === 'prange') out.box = {y: Math.min(Y(d.a.p), Y(d.b.p)), h: Math.abs(Y(d.a.p) - Y(d.b.p)), x: 0, w: f.box.w};
    if (d.tool === 'trange') out.box = {x: X(i0), w: X(i1) - X(i0), y: 0, h: f.plot.h};
    return out;
  }
  if (i1 - i0 < 6) {out.rules.push('Drag across more bars to find a pattern.'); return out;}
  if (/^ew/.test(d.tool)) {
    const n = d.tool === 'ew3' ? 3 : d.tool === 'ew5' ? 5 : 8, P = pivots(bars, i0, i1, n, up), s = up ? 1 : -1, w = k => Math.abs(P[k].p - P[k - 1].p);
    out.paths.push(line(P));
    const names = n === 3 ? ['', 'A', 'B', 'C'] : ['', '1', '2', '3', '4', '5', 'A', 'B', 'C'];
    P.forEach((q, k) => k && mk(q, names[k], (k % 2 === 0) === up));
    if (n === 3) {out.rules = [yn('Wave B does not pass the start of wave A', s * (P[2].p - P[0].p) > 0), yn('Wave C goes past the end of wave A', s * (P[1].p - P[3].p) > 0)];}
    else {
      out.rules.push(yn('Wave 2 stays above the start of wave 1', s * (P[2].p - P[0].p) > 0), yn('Wave 3 is not the shortest', !(w(3) < w(1) && w(3) < w(5))), yn('Wave 4 stays out of wave 1', s * (P[4].p - P[1].p) > 0));
      if (n === 8) out.rules.push(yn('Waves A to C retrace part of waves 1 to 5', s * (P[5].p - P[8].p) > 0 && s * (P[8].p - P[0].p) > 0));
    }
    return out;
  }
  if (d.tool === 'hs' || d.tool === 'dt' || d.tool === 'db') {
    const top = d.tool !== 'db', P = pivots(bars, i0, i1, d.tool === 'hs' ? 6 : 4, !top), s = top ? 1 : -1;
    out.paths.push(line(P));
    const necks = d.tool === 'hs' ? [P[2], P[4]] : [P[2]], nk = necks.reduce((a, q) => a + q.p, 0) / necks.length;
    const peak = d.tool === 'hs' ? P[3].p : (P[1].p + P[3].p) / 2, target = nk - (peak - nk);
    out.dashed.push('M' + X(P[1].i) + ' ' + Y(nk) + 'H' + X(P[P.length - 1].i), 'M' + X(P[P.length - 1].i) + ' ' + Y(target) + 'H' + Math.min(f.box.w, X(P[P.length - 1].i) + 80));
    out.marks.push({t: 'Neckline ' + F.n(nk, dp), style: 'left:' + X(P[1].i) + 'px;top:' + (Y(nk) + 3) + 'px'}, {t: 'Target ' + F.n(target, dp), style: 'left:' + Math.min(f.box.w - 90, X(P[P.length - 1].i)) + 'px;top:' + (Y(target) + 3) + 'px'});
    if (d.tool === 'hs') {out.rules.push(yn('The head is beyond both shoulders', s * (P[3].p - P[1].p) > 0 && s * (P[3].p - P[5].p) > 0), yn('The shoulders are within 5% of each other', Math.abs(P[1].p - P[5].p) / P[1].p < 0.05)); ['S', 'H', 'S'].forEach((t, k) => mk(P[k * 2 + 1], t, !top));}
    else {out.rules.push(yn('The two ' + (top ? 'peaks' : 'troughs') + ' are within 3% of each other', Math.abs(P[1].p - P[3].p) / P[1].p < 0.03)); mk(P[1], '1', !top); mk(P[3], '2', !top);}
    return out;
  }
  // triangle, wedge, channel: a line through the highs and one through the lows of each half
  const mid = Math.round((i0 + i1) / 2), ext = (a, b, hi) => {let k = a; for (let j = a; j <= b; j++) if (hi ? bars[j].h > bars[k].h : bars[j].l < bars[k].l) k = j; return {i: k, p: hi ? bars[k].h : bars[k].l};};
  const h1 = ext(i0, mid, true), h2 = ext(mid + 1, i1, true), l1 = ext(i0, mid, false), l2 = ext(mid + 1, i1, false);
  const sl = (a, b) => (b.p - a.p) / Math.max(1, b.i - a.i), su = sl(h1, h2), sd = sl(l1, l2), at = (a, sl2, i) => ({i, p: a.p + sl2 * (i - a.i)});
  out.paths.push(line([at(h1, su, i0), at(h1, su, i1)]), line([at(l1, sd, i0), at(l1, sd, i1)]));
  if (d.tool === 'tri') out.rules.push(yn('The lines converge', su < sd || (su <= 0 && sd >= 0)));
  if (d.tool === 'wedge') out.rules.push(yn('Both lines slope the same way', su * sd > 0), yn('The lines converge', Math.abs(su - sd) > 0 && Math.sign(su) === Math.sign(sd)));
  if (d.tool === 'chan') out.rules.push(yn('The lines are parallel within 25%', Math.abs(su - sd) <= 0.25 * Math.max(Math.abs(su), Math.abs(sd), 1e-9)));
  return out;
};
const IVMIN = {'1m': 1, '5m': 5, '15m': 15, '30m': 30, '1h': 60, '4h': 240, '1D': 1440, '1W': 10080, '1M': 43200, '1Q': 129600, '1Y': 525600};
const FR = new WeakMap(), DRAG_AT = new Map();
const focusedId = e => {const t = e && e.target, el = t && t.closest ? t.closest('[data-chid]') : null; return el ? el.getAttribute('data-chid') : null;};

KA.part('chart', {
  init: () => ({pins: ['1m', '5m', '15m', '1h'], ext: true, mas: [20, 50], vol: true, inst: {}, hov: null, drag: null}),
  vals,
  model: {RANGES, RBY, CAL, IVG, IV, DATA, ivLabel, ivTip, pickRange, pickIv, tileIvMenu, daysN, dragPx, frames: A => FR.get(A) || {}},
  key: (A, e) => {
    const id = focusedId(e); if (!id || KU.typing(e)) return false;
    const me = inst(A.st, id), h = A.st.chart.hov, fr = (FR.get(A) || {})[id];
    if (e.key === '+' || e.key === '=') return putInst(A, id, {range: null, baseWant: me.range && fr ? fr.f.n : (me.baseWant || 0), zoom: (me.zoom || 0) + 1}), true;
    if (e.key === '-') return putInst(A, id, {range: null, baseWant: me.range && fr ? fr.f.n : (me.baseWant || 0), zoom: (me.zoom || 0) - 1}), true;
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      if (!fr || !fr.bars.length) return false;
      const n = fr.bars.length, pin = me.pin ? KC.indexAtTime(fr.bars, me.pin.day, me.pin.minute) : -1;
      const cur = h && h.id === id && h.i >= 0 ? h.i : pin >= 0 ? pin : n - 1, i = Math.max(fr.f.from, Math.min(n - 1, cur + (e.key === 'ArrowLeft' ? -1 : 1))), b = fr.bars[i];
      A.put('chart', {hov: {id, x: fr.f.x(i), y: fr.f.y(b.c), i, day: b.day, minute: b.minute, key: true}});
      return true;
    }
    return false;
  },
  esc: A => {
    const ins = A.st.chart.inst || {}, ids = Object.keys(ins);
    if (A.st.chart.drag) return A.put('chart', {drag: null}), true;
    const t = ids.find(i => ins[i].tool || ins[i].draw); if (t) return putInst(A, t, {tool: null, draw: null}), true;
    const p = ids.find(i => ins[i].pin); if (p) return putInst(A, p, {pin: null}), true;
    return false;
  },
});
})();
