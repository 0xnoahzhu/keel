/* Part alertwin: the New Alert window. A large opaque sheet over the dimmed app (the order window's family), opened as ui.sheet {id: 'alertwin', arg}.
   Left: the subject's chart (1-hour bars of the last 5 trading days) with the preview: the level, the range, the average, and a mark where the condition came true.
   Right: the subject, "Alert me when" (every kind at once, in labelled groups), the chosen kind as one sentence with its values editable in place,
   Repeat (Only Once / Once a Day / Every Time, each with its count from the preview), Hours, Note. Return adds, Esc closes.
   Arg: {sym, subj: 'sym'|'pos'|'opt'|'acct', pos (option position id), opt {sym, right, strike, expiryId, label}, kind, edit (alert id)}.
   Slice st.alertwin {arg, subj, kind, v: {kind: {field: value}}, tx: {field: text}, rule, hours, note, open}. Prefix aw-.
   Counting follows r13/alerts/qa-model.js: an event needs the condition to be false first; after it sounds the price must go back past the level by
   the re-arm band (0.05 %, at least one tick) before it can sound again; Every Time adds the quiet time (5 minutes, a fast move its window).
   Selector for core and other parts: KA.parts.alertwin.open(A, arg), .spec(A, sym) → the default New Alert for a symbol. */
(() => {
'use strict';
const F = KD.fmt, N = KD.NOW, MINUS = '\u2212';
const {abs, round, floor, ceil, max, min} = Math;
const r2 = v => round(v * 100) / 100;
const TICK = 0.01, ceilTick = v => +(ceil(v / TICK - 1e-9) * TICK).toFixed(2), band = L => max(ceilTick(abs(L) * 0.0005), TICK);
const usd = (v, sign) => (v < 0 ? MINUS : sign && v > 0 ? '+' : '') + '$' + F.n(abs(v), 0);
// big: a watched number with every decimal it needs, so that what is shown is what is watched (1.5M, not 2M); nearly: a measured one, rounded
const big = v => {const [u, t] = v >= 1e9 ? [1e9, 'B'] : v >= 1e6 ? [1e6, 'M'] : [1, ''], x = +(v / u).toFixed(u > 1 ? 9 : 0); return F.n(x, (String(x).split('.')[1] || '').length) + t;};
const nearly = v => {const s = v >= 1e9 ? 1e8 : v >= 1e7 ? 1e6 : v >= 1e6 ? 1e5 : 1; return big(round(v / s) * s);};
// two leading figures: the step of the second one (182.4M: 10M, 3.2M: 0.1M, 812,000: 10,000), and a number rounded to it
const unit2 = v => 10 ** max(0, String(floor(max(1, v))).length - 2), two = (v, f) => f(v / unit2(v)) * unit2(v);
const roundNear = p => {const s = p >= 100 ? 5 : p >= 20 ? 1 : 0.1; return +(round(p / s) * s).toFixed(2);};
const upTo = (v, s) => ceil(v / s - 1e-9) * s, downTo = (v, s) => floor(v / s + 1e-9) * s;
const stop = e => {if (e && e.stopPropagation) e.stopPropagation();};
const HALF_D = (() => {for (let i = 0; i < 60; i++) if ((KD.dayInfo(i) || {}).half) return i; return 0;})();
const HOURS0 = [
  {id: 'ext', label: 'Pre-market to After-hours', get sub() {return F.span(0, 240, 0, 1200, {collapse: false, tz: true});}, ses: {pre: 1, regular: 1, after: 1}},
  {id: 'reg', label: 'Regular Hours Only', get sub() {return F.span(0, 570, 0, 960, {collapse: false, tz: true}) + ', earlier on a half day';}, ses: {regular: 1}},
  {id: 'all', label: 'All Sessions', sub: 'Day and night, weekends too', ses: {early: 1, overnight: 1, pre: 1, regular: 1, after: 1, weekend: 1}}];
const HO = id => HOURS0.find(h => h.id === id) || HOURS0[0];
const rulesList = () => [['off', 'Only Once', 'Sounds once, then turns itself off.'],
  ['day', 'Once a Day', 'At most once a trading day. The trading day starts at ' + F.hmIn(-1, 1200, {tz: true}) + (F.toZone(-1, 1200).day < 0 ? ' the evening before.' : '.')],
  ['every', 'Every Time', 'Each time it becomes true again. It must clearly go back first, and sounds at most once every 5 minutes.']];
const IVS = [['5m', '5-minute'], ['1h', '1-hour']];

// ── the data a preview reads: 10 trading days of 5-minute bars (5 to show, 5 to warm the indicators up), 1-hour bars made from them, 60 daily bars
const TDAYS = (() => {const out = []; for (let d = 0; d >= -40 && out.length < 10; d--) if (KD.dayInfo(d).trading) out.push(d); return out.reverse();})();
const SHOW = TDAYS.slice(-5);
const pts = b => (b.c >= b.o ? [b.o, b.l, b.h, b.c] : [b.o, b.h, b.l, b.c]); // the path inside a bar: to the near extreme first
const DATA = new Map();
const dataOf = (sym, hours) => {
  const key = sym + '|' + hours + '|' + F.timeKey();
  if (DATA.has(key)) return DATA.get(key);
  const H = HO(hours), B = [], hr = [], hourOf = [];
  for (const td of TDAYS) for (const b of KD.bars(sym, '5m', {day: td})) if (H.ses[b.session]) B.push({...b, td, at: b.day * 1440 + b.minute});
  const from = B.findIndex(b => b.td === SHOW[0]), reg = hours === 'reg';
  let cur = null;
  B.forEach((b, i) => {
    const hk = b.td + ':' + (reg ? floor((b.at + 30) / 60) : floor(b.at / 60)); // whole hours with extended hours; half-hours when regular only
    if (!cur || cur.hk !== hk) {cur = {hk, t: hr.length, day: b.day, minute: b.minute, o: b.o, h: b.h, l: b.l, c: b.c, v: b.v, session: b.session, label: F.hmIn(b.day, b.minute), td: b.td, i0: i, i1: i}; hr.push(cur);}
    else {cur.h = max(cur.h, b.h); cur.l = min(cur.l, b.l); cur.c = b.c; cur.v += b.v; cur.i1 = i;}
    hourOf[i] = cur.t;
  });
  const daily = KD.bars(sym, '1D', {count: 60}), dayIx = {};
  daily.forEach((d, i) => {dayIx[d.day] = i;});
  const prev = {};
  for (const td of TDAYS) {const s = KD.dayStats(sym, td); prev[td] = s ? s.prevClose : null;}
  const usual = {}; // the usual volume of a 5-minute slot: the mean of the same slot on the other days
  B.forEach(b => {const u = usual[b.minute] || (usual[b.minute] = {n: 0, v: 0}); u.n++; u.v += b.v;});
  const one = KD.bars(sym, '1m', {}).filter(b => H.ses[b.session]);
  const out = {sym, B, from, hr, hourOf, hFrom: hourOf[from], daily, dayIx, prev, usual, one};
  if (DATA.size > 40) DATA.delete(DATA.keys().next().value);
  DATA.set(key, out);
  return out;
};

// ── events: each is {i (5-minute bar), px (where the mark sits; null = over the bar)}; the rules decide which of them sound
const levelEv = (D, Lf, up, daily) => {
  const B = D.B, ev = [];
  let armed = null, td = null;
  for (let i = D.from; i < B.length; i++) {
    const b = B[i], L = Lf(b);
    if (daily && b.td !== td) armed = null;
    td = b.td;
    if (L == null) continue;
    const bd = band(L);
    for (const p of pts(b)) {
      const met = up ? p >= L : p <= L;
      if (armed === null) {armed = !met; continue;}
      if (armed && met) {ev.push({i, px: L}); armed = false;}
      else if (!armed && (up ? p <= L - bd : p >= L + bd)) armed = true;
    }
  }
  return ev;
};
const crossEv = (D, L) => {
  const B = D.B, ev = [], bd = band(L);
  let side = 0, ready = true;
  for (let i = D.from; i < B.length; i++) for (const p of pts(B[i])) {
    const s = p >= L ? 1 : -1;
    if (!side) {side = s; continue;}
    if (s !== side) {if (ready) {ev.push({i, px: L}); ready = false;} side = s;}
    if (!ready && abs(p - L) >= bd) ready = true;
  }
  return ev;
};
const rangeEv = (D, lo, hi) => {
  const B = D.B, ev = [];
  let armed = null, pv = null;
  for (let i = D.from; i < B.length; i++) for (const p of pts(B[i])) {
    const inside = p >= lo && p <= hi, met = inside || (pv != null && ((pv < lo && p > hi) || (pv > hi && p < lo)));
    if (armed === null) armed = !met;
    else if (armed && met) {ev.push({i, px: inside ? p : (lo + hi) / 2}); armed = false;}
    else if (!armed && (p < lo - band(lo) || p > hi + band(hi))) armed = true;
    pv = p;
  }
  return ev;
};
// a new high (low) of the day: the regular session's, from 10:00 AM (the first half hour sets the range)
const extremeEv = (D, up) => {
  const B = D.B, ev = [];
  let td = null, x = null, armed = true;
  for (let i = D.from; i < B.length; i++) {
    const b = B[i];
    if (b.td !== td) {td = b.td; x = null; armed = true;}
    if (b.session !== 'regular') continue;
    for (const p of pts(b)) {
      if (x === null) {x = p; continue;}
      const beyond = up ? p > x : p < x;
      if (beyond && armed && b.minute >= 600) {ev.push({i, px: p}); armed = false;}
      if (beyond) x = p;
      else if (!armed && (up ? p <= x - band(x) : p >= x + band(x))) armed = true;
    }
  }
  return ev;
};
// a fast move: within one 5-minute bar (from the previous close or the bar's own low), or over 3 one-minute bars (today only)
const fastEv = (D, up, pct, win) => {
  const ev = [], x = pct / 100;
  if (win === 3) {
    const O = D.one, idx = new Map();
    D.B.forEach((b, i) => {if (b.td === 0) idx.set(b.minute - (b.minute % 5), i);});
    let was = false;
    for (let i = 2; i < O.length; i++) {
      const w = O.slice(i - 2, i + 1), m = up ? O[i].h / min(...w.map(b => b.l)) - 1 : 1 - O[i].l / max(...w.map(b => b.h)), on = m >= x;
      if (on && !was) {const j = idx.get(O[i].minute - (O[i].minute % 5)); if (j != null) ev.push({i: j, px: up ? O[i].h : O[i].l});}
      was = on;
    }
    return ev;
  }
  const B = D.B;
  let was = false;
  for (let i = D.from; i < B.length; i++) {
    const b = B[i], p = i > 0 && B[i - 1].td === b.td ? B[i - 1].c : b.o;
    const m = up ? b.h / (b.c >= b.o ? min(p, b.l) : p) - 1 : 1 - b.l / (b.c < b.o ? max(p, b.h) : p), on = m >= x;
    if (on && !was) ev.push({i, px: up ? b.h : b.l});
    was = on;
  }
  return ev;
};
// pulls back x % from the day's high (bounces from its low); it can sound again once the price is back within half of that
const pullEv = (D, fromHigh, pct) => {
  const B = D.B, ev = [], x = pct / 100;
  let td = null, ref = null, armed = true;
  for (let i = D.from; i < B.length; i++) {
    const b = B[i];
    if (b.td !== td) {td = b.td; ref = null; armed = true;}
    for (const p of pts(b)) {
      if (ref === null || (fromHigh ? p > ref : p < ref)) ref = p;
      const L = fromHigh ? ref * (1 - x) : ref * (1 + x);
      if (armed && (fromHigh ? p <= L : p >= L)) {ev.push({i, px: r2(L)}); armed = false;}
      else if (!armed && (fromHigh ? p >= ref * (1 - x / 2) : p <= ref * (1 + x / 2))) armed = true;
    }
  }
  return ev;
};
// today's volume (turnover) passes a total: at most once a day
const sumEv = (D, total, money) => {
  const B = D.B, ev = [];
  let td = null, s = 0, done = false;
  for (let i = 0; i < B.length; i++) {
    const b = B[i];
    if (b.td !== td) {td = b.td; s = 0; done = false;}
    s += money ? b.v * (b.o + b.h + b.l + b.c) / 4 : b.v;
    if (!done && s >= total) {done = true; if (i >= D.from) ev.push({i, px: null});}
  }
  return ev;
};
const usualEv = (D, k) => {
  const B = D.B, ev = [];
  let was = false;
  for (let i = D.from; i < B.length; i++) {
    const b = B[i], u = D.usual[b.minute], m = u && u.n > 1 ? (u.v - b.v) / (u.n - 1) : 0, on = m > 0 && b.v >= k * m;
    if (on && !was) ev.push({i, px: null});
    was = on;
  }
  return ev;
};
// indicators, as the qa model computes them: SMA, EMA, RSI 14 (simple average gains and losses), MACD 12/26/9, Bollinger 20/2, KDJ 9/3/3
const ema = (xs, n) => {const k = 2 / (n + 1), o = []; let e = null; xs.forEach((x, i) => {e = e == null ? x : x * k + e * (1 - k); o[i] = e;}); return o;};
const series = (D, iv) => (iv === '5m' ? D.B.map((b, i) => ({...b, i5: i})) : D.hr.map(h => ({...h, i5: h.i1})));
const IND = {
  rsi: (S, n) => S.map((b, i) => {if (i < n) return null; let g = 0, l = 0; for (let j = i - n + 1; j <= i; j++) {const d = S[j].c - S[j - 1].c; if (d > 0) g += d; else l -= d;} return l === 0 ? 100 : 100 - 100 / (1 + g / l);}),
  macd: S => {const c = S.map(b => b.c), a = ema(c, 12), b = ema(c, 26), dif = c.map((x, i) => a[i] - b[i]), dea = ema(dif, 9); return {dif, dea};},
  boll: (S, n, k) => S.map((b, i) => {if (i < n - 1) return null; let s = 0, q = 0; for (let j = i - n + 1; j <= i; j++) {s += S[j].c; q += S[j].c * S[j].c;} const m = s / n, sd = Math.sqrt(max(0, q / n - m * m)); return {mid: m, up: m + k * sd, dn: m - k * sd};}),
  kdj: S => {let K = 50, Dv = 50; const ks = [], ds = []; S.forEach((b, i) => {const w = S.slice(max(0, i - 8), i + 1), hh = max(...w.map(x => x.h)), ll = min(...w.map(x => x.l)), rsv = hh > ll ? (b.c - ll) / (hh - ll) * 100 : 50; K = (2 * K + rsv) / 3; Dv = (2 * Dv + K) / 3; ks[i] = K; ds[i] = Dv;}); return {k: ks, d: ds};},
};
const crossSeries = (S, from5, a, b, up) => { // a crosses b (b a number or a series) at a bar's close
  const ev = [];
  for (let i = 1; i < S.length; i++) {
    const x0 = a[i - 1], x1 = a[i], y0 = typeof b === 'number' ? b : b[i - 1], y1 = typeof b === 'number' ? b : b[i];
    if (x0 == null || x1 == null || y0 == null || y1 == null || S[i].i5 < from5) continue;
    if (up ? x0 <= y0 && x1 > y1 : x0 >= y0 && x1 < y1) ev.push({i: S[i].i5, px: S[i].c});
  }
  return ev;
};
// the N-day average a live price is compared with: N-1 closes before the day plus the price itself, so the price crosses the mean of those N-1 closes
const dayLevel = (D, n, kind) => {
  const c = D.daily.map(d => d.c), e = kind === 'ema' ? ema(c, n) : null, out = {};
  for (const td of TDAYS) {
    const i = D.dayIx[td];
    if (i == null || i < n) {out[td] = null; continue;}
    if (e) out[td] = e[i - 1];
    else {let s = 0; for (let j = i - n + 1; j < i; j++) s += c[j]; out[td] = s / (n - 1);}
  }
  return out;
};

// ── subjects
const optPos = A => KA.positions(A).filter(p => p.kind === 'OPT');
const stkPos = (A, sym) => KA.positions(A).find(p => p.kind !== 'OPT' && p.sym === sym) || null;
const stopOf = (A, sym, long) => KA.orders(A, sym).find(o => /^STP|^TRAIL/.test(o.type) && o.side === (long ? 'SELL' : 'BUY') && o.px) || null;
const optRow = (sym, o, tk) => {const ch = KD.chain(sym, o.expiryId, tk), r = ch && ch.rows.find(x => x.strike === o.strike); return r ? (o.right === 'P' ? r.put : r.call) : null;};
const subjOf = (A, st) => {
  const a = st.arg || {}, sym = KD.SY[a.sym] ? a.sym : A.st.nav.sym, t = a.subj || 'sym';
  if (t === 'acct') return {t, sym: null, title: 'My Account', short: 'My account'};
  if (t === 'opt') {
    const p = optPos(A).find(x => x.id === a.pos), o = p ? {sym: p.sym, right: p.right, strike: p.strike, expiryId: p.expiryId, label: p.label, qty: p.qty, avg: p.avg, mult: p.mult || 100} : a.opt;
    if (o) return {t, sym: o.sym, o, pos: p || null, title: o.label + (p ? '' : ''), short: o.label};
  }
  const pos = stkPos(A, sym);
  if (t === 'pos' && pos) return {t, sym, pos, title: 'My ' + sym + ' Position', short: 'My ' + sym + ' position'};
  return {t: 'sym', sym, title: sym, short: sym};
};

// ── the kinds. f: the editable values (num: number field; pick: pop-up). ev(D, v, c) → events or null (no count; why says so). test: what the
// engine watches in the mock (a field of the quote), else the alert only shows Watching. px: the level drawn on the chart and tagged after adding.
const P2 = (dp) => ({num: true, step: 0.05, dp: dp == null ? 2 : dp, min: 0.01});
const PCT = (step, dp) => ({num: true, step: step || 0.5, dp: dp == null ? 1 : dp, min: 0.1, suf: '%'});
const USD = (step) => ({num: true, step: step || 500, dp: 0, usd: true});
const DIR = (a, b) => ({pick: [['up', a], ['down', b]]});
const IVF = {pick: IVS.map(([k, l]) => [k, l])};
const near = (c, L) => {const d = (L / c.q.last - 1) * 100; return 'now ' + F.n(c.q.last, c.dp) + ', ' + F.n(abs(d), 1) + '% away';};
const KINDS = [
  // Price
  {id: 'up', g: 'price', b: c => 'Rises Above ' + F.n(c.d.up.v, c.dp), twin: 'down',
    def: c => ({v: roundNear(c.q.last * 1.03)}), f: {v: P2()}, say: c => [c.sym, ' rises above ', 'v'], now: (c, v) => near(c, v.v),
    ev: (D, v) => levelEv(D, () => v.v, true), px: (c, v) => v.v, test: (c, v) => ({f: 'last', op: 'above', v: v.v}), text: (c, v) => c.sym + ' rises above ' + F.n(v.v, c.dp)},
  {id: 'down', g: 'price', b: c => 'Falls Below ' + F.n(c.d.down.v, c.dp),
    def: c => ({v: roundNear(c.q.last * 0.97)}), f: {v: P2()}, say: c => [c.sym, ' falls below ', 'v'], now: (c, v) => near(c, v.v),
    ev: (D, v) => levelEv(D, () => v.v, false), px: (c, v) => v.v, test: (c, v) => ({f: 'last', op: 'below', v: v.v}), text: (c, v) => c.sym + ' falls below ' + F.n(v.v, c.dp)},
  {id: 'bid', g: 'price', b: () => 'Bid Rises Above', twin: 'ask',
    def: c => ({v: roundNear(c.q.last * 1.03)}), f: {v: P2()}, say: c => [c.sym + ' bid', ' rises above ', 'v'], now: c => 'bid now ' + F.n(c.q.bid, c.dp),
    ev: null, why: 'No count: the preview has trade prices only. IB keeps bid history too, so the app could count it.', test: (c, v) => ({f: 'bid', op: 'above', v: v.v}), text: (c, v) => c.sym + ' bid rises above ' + F.n(v.v, c.dp)},
  {id: 'ask', g: 'price', b: () => 'Ask Falls Below',
    def: c => ({v: roundNear(c.q.last * 0.97)}), f: {v: P2()}, say: c => [c.sym + ' ask', ' falls below ', 'v'], now: c => 'ask now ' + F.n(c.q.ask, c.dp),
    ev: null, why: 'No count: the preview has trade prices only. IB keeps ask history too, so the app could count it.', test: (c, v) => ({f: 'ask', op: 'below', v: v.v}), text: (c, v) => c.sym + ' ask falls below ' + F.n(v.v, c.dp)},
  {id: 'range', g: 'price', b: () => 'Enters a Range',
    def: c => {const hi = round(c.q.last * 0.98), w = max(1, round(c.q.last * 0.01)); return {lo: hi - w, hi};}, f: {lo: P2(), hi: P2()}, say: c => [c.sym, ' enters ', 'lo', ' to ', 'hi'],
    now: (c, v) => (c.q.last > v.hi ? near(c, v.hi) : c.q.last < v.lo ? near(c, v.lo) : 'now ' + F.n(c.q.last, c.dp) + ', inside'),
    ev: (D, v) => rangeEv(D, min(v.lo, v.hi), max(v.lo, v.hi)), zone: v => [v.lo, v.hi], test: (c, v) => ({f: 'last', op: 'in', v: min(v.lo, v.hi), v2: max(v.lo, v.hi)}), text: (c, v) => c.sym + ' enters ' + F.n(v.lo, c.dp) + ' to ' + F.n(v.hi, c.dp)},
  // Today
  {id: 'upPct', g: 'today', b: c => 'Up More Than ' + F.n(c.d.upPct.v, 0) + '%', twin: 'dnPct',
    def: c => ({v: c.usualMove}), f: {v: PCT(0.5, 1)}, say: c => [c.sym, ' is up more than ', 'v', ' today'], now: c => 'now ' + (c.q.chgPct >= 0 ? '+' : MINUS) + F.n(abs(c.q.chgPct), 2) + '%',
    ev: (D, v) => levelEv(D, b => (D.prev[b.td] ? D.prev[b.td] * (1 + v.v / 100) : null), true, true), px: (c, v) => r2(c.q.prevClose * (1 + v.v / 100)),
    test: (c, v) => ({f: 'last', op: 'above', v: r2(c.q.prevClose * (1 + v.v / 100))}), text: (c, v) => c.sym + ' is up more than ' + F.n(v.v, 1) + '% today'},
  {id: 'dnPct', g: 'today', b: c => 'Down More Than ' + F.n(c.d.dnPct.v, 0) + '%',
    def: c => ({v: c.usualMove}), f: {v: PCT(0.5, 1)}, say: c => [c.sym, ' is down more than ', 'v', ' today'], now: c => 'now ' + (c.q.chgPct >= 0 ? '+' : MINUS) + F.n(abs(c.q.chgPct), 2) + '%',
    ev: (D, v) => levelEv(D, b => (D.prev[b.td] ? D.prev[b.td] * (1 - v.v / 100) : null), false, true), px: (c, v) => r2(c.q.prevClose * (1 - v.v / 100)),
    test: (c, v) => ({f: 'last', op: 'below', v: r2(c.q.prevClose * (1 - v.v / 100))}), text: (c, v) => c.sym + ' is down more than ' + F.n(v.v, 1) + '% today'},
  {id: 'hi', g: 'today', b: c => 'Breaks Today High ' + F.n(c.q.high, c.dp), twin: 'lo',
    def: () => ({}), f: {}, say: c => [c.sym, ' breaks today\u2019s high ' + F.n(c.q.high, c.dp)], now: c => near(c, c.q.high),
    ev: D => extremeEv(D, true), px: c => c.q.high, test: c => ({f: 'last', op: 'above', v: r2(c.q.high + TICK)}), text: c => c.sym + ' breaks today\u2019s high ' + F.n(c.q.high, c.dp)},
  {id: 'lo', g: 'today', b: c => 'Breaks Today Low ' + F.n(c.q.low, c.dp),
    def: () => ({}), f: {}, say: c => [c.sym, ' breaks today\u2019s low ' + F.n(c.q.low, c.dp)], now: c => near(c, c.q.low),
    ev: D => extremeEv(D, false), px: c => c.q.low, test: c => ({f: 'last', op: 'below', v: r2(c.q.low - TICK)}), text: c => c.sym + ' breaks today\u2019s low ' + F.n(c.q.low, c.dp)},
  {id: 'prev', g: 'today', b: c => 'Crosses Previous Close ' + F.n(c.q.prevClose, c.dp),
    def: () => ({}), f: {}, say: c => [c.sym, ' crosses the previous close ' + F.n(c.q.prevClose, c.dp)], now: c => near(c, c.q.prevClose),
    ev: (D, v, c) => crossEv(D, c.q.prevClose), px: c => c.q.prevClose, test: c => ({f: 'last', op: 'cross', v: c.q.prevClose}), text: c => c.sym + ' crosses the previous close ' + F.n(c.q.prevClose, c.dp)},
  // Fast Move
  {id: 'fastUp', g: 'fast', b: c => 'Rises ' + F.n(c.d.fastUp.v, 1) + '% in ' + c.d.fastUp.w + ' min', twin: 'fastDn', quiet: v => v.w,
    def: c => ({v: c.fastMove, w: 5}), f: {v: PCT(0.5, 1), w: {pick: [[5, '5 minutes'], [3, '3 minutes']]}}, say: c => [c.sym, ' rises ', 'v', ' within ', 'w'], now: () => '',
    ev: (D, v) => fastEv(D, true, v.v, v.w), text: (c, v) => c.sym + ' rises ' + F.n(v.v, 1) + '% within ' + v.w + ' minutes'},
  {id: 'fastDn', g: 'fast', b: c => 'Falls ' + F.n(c.d.fastDn.v, 1) + '% in ' + c.d.fastDn.w + ' min', quiet: v => v.w,
    def: c => ({v: c.fastMove, w: 5}), f: {v: PCT(0.5, 1), w: {pick: [[5, '5 minutes'], [3, '3 minutes']]}}, say: c => [c.sym, ' falls ', 'v', ' within ', 'w'], now: () => '',
    ev: (D, v) => fastEv(D, false, v.v, v.w), text: (c, v) => c.sym + ' falls ' + F.n(v.v, 1) + '% within ' + v.w + ' minutes'},
  {id: 'pull', g: 'fast', b: c => 'Pulls Back ' + F.n(c.d.pull.v, 0) + '% From Its High', twin: 'bounce',
    def: () => ({v: 2}), f: {v: PCT(0.5, 1)}, say: c => [c.sym, ' pulls back ', 'v', ' from the day\u2019s high'], now: c => 'now ' + F.n((1 - c.q.last / c.q.high) * 100, 1) + '% below the high',
    ev: (D, v) => pullEv(D, true, v.v), text: (c, v) => c.sym + ' pulls back ' + F.n(v.v, 1) + '% from the day\u2019s high'},
  {id: 'bounce', g: 'fast', b: c => 'Bounces ' + F.n(c.d.bounce.v, 0) + '% From Its Low',
    def: () => ({v: 2}), f: {v: PCT(0.5, 1)}, say: c => [c.sym, ' bounces ', 'v', ' from the day\u2019s low'], now: c => 'now ' + F.n((c.q.last / c.q.low - 1) * 100, 1) + '% above the low',
    ev: (D, v) => pullEv(D, false, v.v), text: (c, v) => c.sym + ' bounces ' + F.n(v.v, 1) + '% from the day\u2019s low'},
  // Volume
  {id: 'vol', g: 'volume', b: () => 'Volume Above',
    def: c => ({v: c.usualVol}), f: {v: {num: true, step2: true, dp: 0, big: true, min: 1}}, say: c => [c.sym + '\u2019s volume today passes ', 'v', ' shares'], now: c => 'now ' + nearly(c.q.volume) + ', usual ' + nearly(c.y.avgVolume || 0),
    ev: (D, v) => sumEv(D, v.v, false), test: (c, v) => ({f: 'volume', op: 'above', v: v.v}), text: (c, v) => c.sym + '\u2019s volume today passes ' + big(v.v) + ' shares'},
  {id: 'vol2x', g: 'volume', b: () => '2\u00d7 Usual Volume',
    def: () => ({v: 2}), f: {v: {num: true, step: 0.5, dp: 1, min: 1.5, suf: '\u00d7'}}, say: c => [c.sym + ' trades ', 'v', ' its usual 5-minute volume for that time of day'], now: () => 'usual: the same 5 minutes on the 9 days before',
    ev: (D, v) => usualEv(D, v.v), text: (c, v) => c.sym + ' trades ' + F.n(v.v, 1) + '\u00d7 its usual 5-minute volume'},
  {id: 'turn', g: 'volume', b: () => 'Turnover Above',
    def: c => ({v: c.usualTurn}), f: {v: {num: true, step2: true, dp: 0, big: true, usd: true, min: 1}}, say: c => [c.sym + '\u2019s turnover today passes ', 'v'], now: c => 'now $' + nearly(c.q.volume * c.q.vwap),
    ev: (D, v) => sumEv(D, v.v, true), test: (c, v) => ({f: 'turnover', op: 'above', v: v.v}), text: (c, v) => c.sym + '\u2019s turnover today passes $' + big(v.v)},
  {id: 'bidSz', g: 'volume', b: () => 'Bid Size Above', twin: 'askSz',
    def: c => ({v: c.bigSize}), f: {v: {num: true, step: 1000, dp: 0, min: 100}}, say: c => [c.sym + ' bid size passes ', 'v', ' shares'], now: c => 'now ' + F.n(c.q.bidSize, 0),
    ev: null, why: 'No count: bars carry no sizes. Keel watches IB\u2019s live bid size.', test: (c, v) => ({f: 'bidSize', op: 'above', v: v.v}), text: (c, v) => c.sym + ' bid size passes ' + F.n(v.v, 0) + ' shares'},
  {id: 'askSz', g: 'volume', b: () => 'Ask Size Above',
    def: c => ({v: c.bigSize}), f: {v: {num: true, step: 1000, dp: 0, min: 100}}, say: c => [c.sym + ' ask size passes ', 'v', ' shares'], now: c => 'now ' + F.n(c.q.askSize, 0),
    ev: null, why: 'No count: bars carry no sizes. Keel watches IB\u2019s live ask size.', test: (c, v) => ({f: 'askSize', op: 'above', v: v.v}), text: (c, v) => c.sym + ' ask size passes ' + F.n(v.v, 0) + ' shares'},
  // Indicators (Keel computes them from IB's bars)
  {id: 'ma', g: 'ind', b: () => 'MA', tip: 'The price crosses a moving average',
    def: c => ({d: c.q.last > c.ma20 ? 'down' : 'up', n: 20}), f: {d: DIR('crosses above', 'crosses below'), n: {num: true, step: 1, dp: 0, min: 2, max: 50}}, say: c => [c.sym, ' ', 'd', ' its ', 'n', '-day average'],
    now: (c, v) => {const L = dayLevel(c.D, v.n, 'ma')[0]; return L ? 'average now ' + F.n(L, c.dp) + ', price ' + F.n(c.q.last, c.dp) : '';},
    ev: (D, v) => {const L = dayLevel(D, v.n, 'ma'); return levelEv(D, b => L[b.td], v.d === 'up');}, line: (D, v) => {const L = dayLevel(D, v.n, 'ma'); return D.hr.map(h => L[h.td]);},
    text: (c, v) => c.sym + ' ' + (v.d === 'up' ? 'crosses above' : 'crosses below') + ' its ' + v.n + '-day average'},
  {id: 'ema', g: 'ind', b: () => 'EMA', tip: 'The price crosses an exponential moving average',
    def: c => ({d: c.q.last > c.ema20 ? 'down' : 'up', n: 20}), f: {d: DIR('crosses above', 'crosses below'), n: {num: true, step: 1, dp: 0, min: 2, max: 50}}, say: c => [c.sym, ' ', 'd', ' its ', 'n', '-day EMA'],
    now: (c, v) => {const L = dayLevel(c.D, v.n, 'ema')[0]; return L ? 'EMA now ' + F.n(L, c.dp) + ', price ' + F.n(c.q.last, c.dp) : '';},
    ev: (D, v) => {const L = dayLevel(D, v.n, 'ema'); return levelEv(D, b => L[b.td], v.d === 'up');}, line: (D, v) => {const L = dayLevel(D, v.n, 'ema'); return D.hr.map(h => L[h.td]);},
    text: (c, v) => c.sym + ' ' + (v.d === 'up' ? 'crosses above' : 'crosses below') + ' its ' + v.n + '-day EMA'},
  {id: 'rsi', g: 'ind', b: () => 'RSI', tip: 'RSI 14 rises above 70 or falls below 30',
    def: () => ({d: 'up', v: 70, iv: '1h'}), f: {d: DIR('rises above', 'falls below'), v: {num: true, step: 5, dp: 0, min: 5, max: 95}, iv: IVF}, say: c => [c.sym + ' RSI 14 on ', 'iv', ' bars ', 'd', ' ', 'v'],
    now: (c, v) => {const S = series(c.D, v.iv), r = IND.rsi(S, 14); return 'RSI now ' + F.n(r[r.length - 1], 0);},
    ev: (D, v) => {const S = series(D, v.iv); return crossSeries(S, D.from, IND.rsi(S, 14), v.v, v.d === 'up');},
    pane: (D, v) => {const S = series(D, 'iv' in v ? v.iv : '1h'), r = IND.rsi(S, 14); return {S, lines: [{y: r, cls: 'aw-pl1'}], ref: [v.v], lo: 0, hi: 100, name: 'RSI 14'};},
    text: (c, v) => c.sym + ' RSI 14 (' + (v.iv === '5m' ? '5 min' : '1 hour') + ') ' + (v.d === 'up' ? 'rises above ' : 'falls below ') + v.v},
  {id: 'macd', g: 'ind', b: () => 'MACD', tip: 'MACD 12, 26, 9 golden or death cross',
    def: () => ({d: 'up', iv: '1h'}), f: {d: DIR('golden cross', 'death cross'), iv: IVF}, say: c => [c.sym + ' MACD on ', 'iv', ' bars makes a ', 'd'], now: () => 'MACD 12, 26, 9',
    ev: (D, v) => {const S = series(D, v.iv), m = IND.macd(S); return crossSeries(S, D.from, m.dif, m.dea, v.d === 'up');},
    pane: (D, v) => {const S = series(D, v.iv), m = IND.macd(S); return {S, lines: [{y: m.dif, cls: 'aw-pl1'}, {y: m.dea, cls: 'aw-pl2'}], ref: [0], name: 'MACD 12, 26, 9'};},
    text: (c, v) => c.sym + ' MACD (' + (v.iv === '5m' ? '5 min' : '1 hour') + ') ' + (v.d === 'up' ? 'golden cross' : 'death cross')},
  {id: 'boll', g: 'ind', b: () => 'BOLL', tip: 'The price touches the upper or lower Bollinger band (20, 2)',
    def: () => ({d: 'up', iv: '1h'}), f: {d: DIR('upper', 'lower'), iv: IVF}, say: c => [c.sym + ' touches the ', 'd', ' Bollinger band (20, 2) on ', 'iv', ' bars'],
    now: (c, v) => {const S = series(c.D, v.iv), b = IND.boll(S, 20, 2), x = b[b.length - 1]; return x ? 'band now ' + F.n(x.dn, c.dp) + ' \u2013 ' + F.n(x.up, c.dp) : '';},
    ev: (D, v) => {const S = series(D, v.iv), bb = IND.boll(S, 20, 2), up = v.d === 'up', ev = []; let was = false; S.forEach((b, i) => {const x = bb[i]; if (!x) return; const on = up ? b.h >= x.up : b.l <= x.dn; if (on && !was && b.i5 >= D.from) ev.push({i: b.i5, px: r2(up ? x.up : x.dn)}); was = on;}); return ev;},
    line: (D, v) => {const bb = IND.boll(series(D, '1h'), 20, 2); return bb.map(x => (x ? (v.d === 'up' ? x.up : x.dn) : null));},
    text: (c, v) => c.sym + ' touches the ' + (v.d === 'up' ? 'upper' : 'lower') + ' Bollinger band (' + (v.iv === '5m' ? '5 min' : '1 hour') + ')'},
  {id: 'kdj', g: 'ind', b: () => 'KDJ', tip: 'K crosses D (9, 3, 3)',
    def: () => ({d: 'up', iv: '1h'}), f: {d: DIR('crosses above', 'crosses below'), iv: IVF}, say: c => [c.sym + ' KDJ on ', 'iv', ' bars: K ', 'd', ' D'], now: () => 'KDJ 9, 3, 3',
    ev: (D, v) => {const S = series(D, v.iv), k = IND.kdj(S); return crossSeries(S, D.from, k.k, k.d, v.d === 'up');},
    pane: (D, v) => {const S = series(D, v.iv), k = IND.kdj(S); return {S, lines: [{y: k.k, cls: 'aw-pl1'}, {y: k.d, cls: 'aw-pl2'}], ref: [20, 80], lo: 0, hi: 100, name: 'KDJ 9, 3, 3'};},
    text: (c, v) => c.sym + ' KDJ (' + (v.iv === '5m' ? '5 min' : '1 hour') + '): K crosses ' + (v.d === 'up' ? 'above' : 'below') + ' D'},
  // My Position (a stock position; the first group when the window opens from it)
  {id: 'cost', g: 'pos', b: c => 'Back to My Cost ' + F.n(c.pos.avg, c.dp),
    def: () => ({}), f: {}, say: c => [c.sym + (c.q.last >= c.pos.avg ? ' falls back to my cost ' : ' rises back to my cost ') + F.n(c.pos.avg, c.dp)], now: c => near(c, c.pos.avg),
    ev: (D, v, c) => levelEv(D, () => c.pos.avg, c.q.last < c.pos.avg), px: c => c.pos.avg, test: c => ({f: 'last', op: c.q.last >= c.pos.avg ? 'below' : 'above', v: c.pos.avg}),
    text: c => c.sym + ' back to my cost ' + F.n(c.pos.avg, c.dp)},
  {id: 'pnlUp', g: 'pos', b: () => 'P&L Above', twin: 'pnlDn', per: true,
    def: c => ({v: upTo(c.pnl + c.posVal * 0.02, 1000)}), f: {v: USD(500)}, say: c => ['My ' + c.sym + ' P&L rises above ', 'v'], now: (c, v) => 'now ' + usd(c.pnl, true) + ', at ' + F.n(c.pos.avg + v.v / c.pos.qty, c.dp),
    ev: (D, v, c) => levelEv(D, () => c.pos.avg + v.v / c.pos.qty, c.pos.qty > 0), px: (c, v) => r2(c.pos.avg + v.v / c.pos.qty), test: (c, v) => ({f: 'last', op: c.pos.qty > 0 ? 'above' : 'below', v: r2(c.pos.avg + v.v / c.pos.qty)}),
    text: (c, v) => 'My ' + c.sym + ' P&L rises above ' + usd(v.v, true)},
  {id: 'pnlDn', g: 'pos', b: () => 'P&L Below', per: true,
    def: c => ({v: downTo(c.pnl - c.posVal * 0.02, 1000)}), f: {v: USD(500)}, say: c => ['My ' + c.sym + ' P&L falls below ', 'v'], now: (c, v) => 'now ' + usd(c.pnl, true) + ', at ' + F.n(c.pos.avg + v.v / c.pos.qty, c.dp),
    ev: (D, v, c) => levelEv(D, () => c.pos.avg + v.v / c.pos.qty, c.pos.qty < 0), px: (c, v) => r2(c.pos.avg + v.v / c.pos.qty), test: (c, v) => ({f: 'last', op: c.pos.qty > 0 ? 'below' : 'above', v: r2(c.pos.avg + v.v / c.pos.qty)}),
    text: (c, v) => 'My ' + c.sym + ' P&L falls below ' + usd(v.v, true)},
  {id: 'stop', g: 'pos', b: c => 'Near My Stop ' + (c.stop ? F.n(c.stop.px, c.dp) : ''), off: c => (c.stop ? '' : 'No working stop order on ' + c.sym + '.'),
    def: () => ({v: 1}), f: {v: PCT(0.5, 1)}, say: c => [c.sym + ' comes within ', 'v', ' of my stop ' + (c.stop ? F.n(c.stop.px, c.dp) : '')], now: (c, v) => (c.stop ? near(c, c.stop.px * (1 + v.v / 100)) : ''),
    ev: (D, v, c) => levelEv(D, () => c.stop.px * (1 + v.v / 100), false), px: (c, v) => r2(c.stop.px * (1 + v.v / 100)), test: (c, v) => ({f: 'last', op: 'below', v: r2(c.stop.px * (1 + v.v / 100))}),
    text: (c, v) => c.sym + ' within ' + F.n(v.v, 1) + '% of my stop ' + F.n(c.stop.px, c.dp)},
  {id: 'lose', g: 'pos', b: c => 'Loses More Than ' + usd(c.d.lose.v) + ' Today', per: true,
    def: c => ({v: max(1000, round(c.posVal * 0.025 / 1000) * 1000)}), f: {v: USD(500)}, say: c => ['My ' + c.sym + ' position loses more than ', 'v', ' today'], now: (c, v) => 'today now ' + usd((c.q.last - c.q.prevClose) * c.pos.qty, true) + ', at ' + F.n(c.q.prevClose - v.v / c.pos.qty, c.dp),
    ev: (D, v, c) => levelEv(D, b => (D.prev[b.td] ? D.prev[b.td] - v.v / c.pos.qty : null), c.pos.qty < 0, true), px: (c, v) => r2(c.q.prevClose - v.v / c.pos.qty),
    test: (c, v) => ({f: 'last', op: c.pos.qty > 0 ? 'below' : 'above', v: r2(c.q.prevClose - v.v / c.pos.qty)}), text: (c, v) => 'My ' + c.sym + ' position loses more than ' + usd(v.v) + ' today'},
  // Option (an option subject; the first group then)
  {id: 'strike', g: 'opt', b: () => 'Stock Near the Strike',
    def: c => ({v: max(0.5, round(abs(c.q.last / c.o.strike - 1) * 100) / 2 || 0.5)}), f: {v: PCT(0.5, 1)}, say: c => [c.sym + ' comes within ', 'v', ' of the ' + F.n(c.o.strike, 0) + ' strike'],
    now: (c, v) => near(c, c.o.strike * (1 + (c.q.last >= c.o.strike ? 1 : -1) * v.v / 100)),
    ev: (D, v, c) => {const up = c.q.last < c.o.strike; return levelEv(D, () => c.o.strike * (1 + (up ? -1 : 1) * v.v / 100), up);}, px: (c, v) => r2(c.o.strike * (1 + (c.q.last >= c.o.strike ? 1 : -1) * v.v / 100)),
    test: (c, v) => ({f: 'last', op: c.q.last >= c.o.strike ? 'below' : 'above', v: r2(c.o.strike * (1 + (c.q.last >= c.o.strike ? 1 : -1) * v.v / 100))}), text: (c, v) => c.sym + ' within ' + F.n(v.v, 1) + '% of the ' + F.n(c.o.strike, 0) + ' strike'},
  {id: 'be', g: 'opt', b: () => 'Stock Crosses Breakeven',
    def: () => ({}), f: {}, say: c => [c.sym + ' crosses the breakeven ' + F.n(c.be, c.dp)], now: c => near(c, c.be),
    ev: (D, v, c) => crossEv(D, c.be), px: c => c.be, test: c => ({f: 'last', op: 'cross', v: c.be}), text: c => c.sym + ' crosses the breakeven ' + F.n(c.be, c.dp)},
  {id: 'delta', g: 'opt', b: () => 'Delta Beyond',
    def: c => ({v: c.or ? (c.or.delta < 0 ? -1 : 1) * min(0.95, round((abs(c.or.delta) + 0.1) * 20) / 20) : 0.5}), f: {v: {num: true, step: 0.05, dp: 2, signed: true}}, say: c => ['Delta of ' + c.o.label + ' goes beyond ', 'v'], now: c => (c.or ? 'now ' + F.n(c.or.delta, 2) : ''),
    ev: null, why: 'No count: IB has no history of greeks. Keel watches the live delta (tick 13).', text: (c, v) => c.o.label + ' delta beyond ' + F.n(v.v, 2)},
  {id: 'ivUp', g: 'opt', b: () => 'IV Above', twin: 'ivDn',
    def: c => ({v: c.or ? upTo(c.or.iv * 100 + 2.5, 5) : 50}), f: {v: PCT(1, 0)}, say: c => ['Implied volatility of ' + c.o.label + ' rises above ', 'v'], now: c => (c.or ? 'now ' + F.n(c.or.iv * 100, 1) + '%' : ''),
    ev: null, why: 'No count: the preview has no option history.', text: (c, v) => c.o.label + ' IV above ' + F.n(v.v, 0) + '%'},
  {id: 'ivDn', g: 'opt', b: () => 'IV Below',
    def: c => ({v: c.or ? downTo(c.or.iv * 100 - 2.5, 5) : 30}), f: {v: PCT(1, 0)}, say: c => ['Implied volatility of ' + c.o.label + ' falls below ', 'v'], now: c => (c.or ? 'now ' + F.n(c.or.iv * 100, 1) + '%' : ''),
    ev: null, why: 'No count: the preview has no option history.', text: (c, v) => c.o.label + ' IV below ' + F.n(v.v, 0) + '%'},
  {id: 'expiry', g: 'opt', b: () => 'Days Before It Expires',
    def: c => ({v: min(7, max(1, c.dte - 1))}), f: {v: {num: true, step: 1, dp: 0, min: 1, max: 60, suf: ' days'}}, say: c => [c.o.label + ' is ', 'v', ' before it expires'], now: c => 'expires ' + c.expLabel + ', in ' + c.dte + ' days',
    ev: null, why: 'No count: it sounds once, on that day.', text: (c, v) => c.o.label + ': ' + v.v + ' days before it expires'},
  {id: 'oUp', g: 'opt', b: () => 'Option Price Above', twin: 'oDn',
    def: c => ({v: r2((c.o.avg || (c.or ? c.or.mid : 1)) * 2)}), f: {v: P2()}, say: c => [c.o.label + ' midpoint rises above ', 'v'], now: c => (c.or ? 'mid now ' + F.n(c.or.mid, 2) : ''),
    ev: null, why: 'No count: the preview has no option history.', text: (c, v) => c.o.label + ' mid above ' + F.n(v.v, 2)},
  {id: 'oDn', g: 'opt', b: () => 'Option Price Below',
    def: c => ({v: r2((c.o.avg || (c.or ? c.or.mid : 1)) / 2)}), f: {v: P2()}, say: c => [c.o.label + ' midpoint falls below ', 'v'], now: c => (c.or ? 'mid now ' + F.n(c.or.mid, 2) : ''),
    ev: null, why: 'No count: the preview has no option history.', text: (c, v) => c.o.label + ' mid below ' + F.n(v.v, 2)},
  // Account
  {id: 'aUp', g: 'acct', b: () => 'Today P&L Above', twin: 'aDn',
    def: c => ({v: max(1000, round((c.ac.dayPnl + c.ac.netLiq * 0.02) / 5000) * 5000)}), f: {v: USD(500)}, say: () => ['My account\u2019s P&L today rises above ', 'v'], now: c => 'now ' + usd(c.ac.dayPnl, true),
    ev: null, why: 'No count: the account has no intraday history.', text: (c, v) => 'Account P&L today above ' + usd(v.v, true)},
  {id: 'aDn', g: 'acct', b: () => 'Today P&L Below',
    def: c => ({v: -round(c.ac.netLiq * 0.01 / 500) * 500}), f: {v: USD(500)}, say: () => ['My account\u2019s P&L today falls below ', 'v'], now: c => 'now ' + usd(c.ac.dayPnl, true),
    ev: null, why: 'No count: the account has no intraday history.', text: (c, v) => 'Account P&L today below ' + usd(v.v, true)},
  {id: 'cushion', g: 'acct', b: () => 'Margin Cushion Below', quiet: () => 15,
    def: c => ({v: max(5, round((c.ac.cushion * 100 - 20) / 5) * 5)}), f: {v: PCT(5, 0)}, say: () => ['My margin cushion falls below ', 'v'], now: c => 'now ' + F.n(c.ac.cushion * 100, 0) + '%',
    ev: null, why: 'No count: the account has no intraday history.', text: (c, v) => 'Margin cushion below ' + F.n(v.v, 0) + '%'},
  // Events
  {id: 'halt', g: 'events', b: () => 'Halted or Resumed', quiet: () => 0,
    def: () => ({}), f: {}, say: c => [c.sym + ' is halted or resumes trading'], now: c => (c.q.halted ? 'halted now' : 'trading now'),
    ev: null, why: 'No count: bars do not show halts. Keel watches IB\u2019s halted tick (49).', text: c => c.sym + ' is halted or resumes'},
  {id: 'news', g: 'events', b: () => 'New Headline', quiet: () => 1, off: c => (c.news ? '' : 'No news subscription in IB for headlines.'),
    def: () => ({}), f: {}, say: c => ['A new headline mentions ' + c.sym], now: c => 'from ' + c.news,
    ev: null, why: 'No count: Keel does not count headlines in the preview.', text: c => 'New headline on ' + c.sym},
  {id: 'time', g: 'events', b: () => 'At a Time', acct: true,
    def: () => ({v: 'at', at: {day: 0, minute: 930}}), f: {v: {pick: [['at', 'at'], ['close15', '15 minutes before the close'], ['close30', '30 minutes before the close'], ['open5', '5 minutes before the open']]}, at: {time: true}},
    say: (c, v) => [(c.sym ? 'Remind me about ' + c.sym + ' ' : 'Remind me '), 'v'].concat(v && v.v === 'at' ? [' ', 'at'] : []),
    now: (c, v) => (v && v.v === 'at' ? (F.isNY() ? 'trade date ' + F.dayLabel(0) : F.hmIn(v.at.day, v.at.minute, {zone: 'ny', tz: true}) + ', ' + F.dayLabel(v.at.day)) : 'the close follows the day\u2019s hours (' + F.hmIn(HALF_D, 780) + ' on a half day)'),
    ev: null, why: 'No count: a time comes once a day.',
    text: (c, v) => 'Reminder ' + (v.v === 'at' ? 'at ' + F.hmIn(v.at.day, v.at.minute, {tz: true, refDay: 0}) : {close15: '15 min before the close', close30: '30 min before the close', open5: '5 min before the open'}[v.v])},
];
const KI = Object.fromEntries(KINDS.map(k => [k.id, k]));
const GROUPS = [['pos', 'My Position'], ['opt', 'Option'], ['acct', 'Account'], ['price', 'Price'], ['today', 'Today'], ['fast', 'Fast Move'], ['volume', 'Volume'], ['ind', 'Indicators'], ['events', 'Events']];
const groupsFor = s => (s.t === 'acct' ? ['acct', 'events'] : (s.t === 'pos' ? ['pos'] : s.t === 'opt' ? ['opt'] : []).concat(['price', 'today', 'fast', 'volume', 'ind', 'events']));
const kindsFor = s => {const gs = groupsFor(s); return gs.flatMap(g => KINDS.filter(k => k.g === g && (s.t !== 'acct' || g !== 'events' || k.acct)));};

// ── the context of one subject: the quote and the numbers the defaults and sentences use (each rule is in r13/ALERTS2.md)
const ctxOf = (A, s, hours) => {
  const tk = A.st.conn.up ? A.st.tick : A.st.conn.lostTick, ac = KA.account(A), base = {s, ac, sym: s.sym, d: {}};
  if (!s.sym) return base;
  const sym = s.sym, q = A.q(sym), y = KD.SY[sym], dp = F.dp(sym), D = dataOf(sym, hours);
  const dl = D.daily, mv = dl.slice(-21).reduce((a, b, i, xs) => (i ? a + abs(b.c / xs[i - 1].c - 1) : 0), 0) / 20 * 100;
  let fm = 0;
  D.B.forEach((b, i) => {if (i >= D.from && i > 0 && D.B[i - 1].td === b.td) fm = max(fm, abs(b.c / D.B[i - 1].c - 1) * 100);});
  const ma = dayLevel(D, 20, 'ma')[0], em = dayLevel(D, 20, 'ema')[0];
  const pos = s.t === 'pos' ? s.pos : stkPos(A, sym), stp = pos ? stopOf(A, sym, pos.qty > 0) : null;
  const o = s.t === 'opt' ? s.o : null, or = o ? optRow(sym, o, tk) : null, ex = o ? KD.EXPIRIES.find(e => e.id === o.expiryId) : null;
  const avgV = y.avgVolume || 1e6; // an index has no volume
  const ns = KD.news(sym, 20), prov = [...new Set(ns.map(n => n.provider).filter(Boolean))].slice(0, 3).join(', ');
  return {...base, q, y, dp, D, usualMove: max(1, floor(mv * 3)), fastMove: max(0.5, floor(fm * 2) / 2),
    usualVol: two(avgV, round), usualTurn: avgV * q.last >= 1e10 ? upTo(avgV * q.last, 5e9) : two(avgV * q.last, x => ceil(x - 1e-9)), bigSize: upTo(max(q.bidSize, q.askSize) * 5, 10000),
    ma20: ma, ema20: em, pos, posVal: pos ? abs(pos.qty) * q.last : 0, pnl: pos ? (q.last - pos.avg) * pos.qty : 0, stop: stp,
    o, or, be: o ? r2(o.right === 'P' ? o.strike - (o.avg || (or ? or.mid : 0)) : o.strike + (o.avg || (or ? or.mid : 0))) : null,
    dte: ex ? ex.dte : 0, expLabel: ex ? ex.label : '', news: prov || 'your IB news subscriptions'};
};
const valsOf = (st, c, k) => {const d = k.def(c), mine = (st.v || {})[k.id] || {}; return {...d, ...mine};};

// ── counting: the raw events, then each Repeat rule over them
const QUIET = (k, v) => (k.quiet ? k.quiet(v) : 5);
const countOf = (D, ev, rule, q) => {
  const out = [];
  let last = -1e9;
  const days = {};
  for (const e of ev) {
    const b = D.B[e.i], t = b.at;
    const on = rule === 'off' ? out.length === 0 : rule === 'day' ? !days[b.td] : t - last >= q;
    if (on) {out.push(e); last = t; days[b.td] = 1;}
  }
  return out;
};
const preview = (A, c, k, v, rule) => {
  if (!c.D || !k.ev || (k.off && k.off(c))) return {has: false, why: k.off && k.off(c) ? k.off(c) : k.why || 'No count for this kind.'};
  const ev = k.ev(c.D, v, c), q = QUIET(k, v), one = k.id.startsWith('fast') && v.w === 3;
  const per = {off: countOf(c.D, ev, 'off', q), day: countOf(c.D, ev, 'day', q), every: countOf(c.D, ev, 'every', q)};
  const on = new Set(per[rule]);
  return {has: true, ev: ev.map(e => ({...e, on: on.has(e)})), n: {off: per.off.length, day: per.day.length, every: per.every.length}, quiet: q, today: one,
    span: one ? 'Today' : 'Last 5 trading days', range: one ? KD.dayInfo(0).label : KD.dayInfo(SHOW[0]).label + ' \u2013 ' + KD.dayInfo(0).label};
};

// ── the chart of the preview: 1-hour bars of the 5 days, the level, the range, the line, the marks; an indicator pane under it
const CW = 476, CH = 280, VH = 46, PH = 66, AX = 78;
const chartOf = (A, c, k, v, pv) => {
  if (!c.D) return {on: false};
  const D = c.D, hr = D.hr, ch = k.pane ? CH - 88 : CH, px = k.px ? k.px(c, v) : null, zn = k.zone ? k.zone(v) : null, inc = [px].concat(zn || []).filter(x => x != null && isFinite(x));
  const W = CW - AX, f = KC.frame(hr, {x: 0, y: 0, w: W, h: ch + VH}, {from: D.hFrom, to: hr.length - 1, interval: '1h', volume: true, volFrac: VH / (ch + VH), gapRight: 1, dp: c.dp, ticksY: k.pane ? 4 : 6, include: inc, dayLabel: d => F.dayShort(d), time: KD.chartTime()});
  const yIn = p => {const y = f.y(p); return y >= f.plot.y && y <= f.plot.y + f.plot.h;};
  const lvl = px != null ? {on: true, d: 'M0 ' + f.y(px) + 'H' + W, tag: F.n(px, c.dp), tagStyle: 'top:' + (round(f.y(px)) - 9) + 'px', vis: yIn(px)} : {on: false, d: '', tag: '', tagStyle: '', vis: false};
  const zone = zn ? (() => {const z = KC.zone(f, zn[0], zn[1]); return {on: true, y: z.y, h: max(1, z.h), w: W};})() : {on: false, y: 0, h: 0, w: 0};
  let line = {on: false, d: ''};
  if (k.line) {const ys = k.line(D, v), seg = []; let pen = false; for (let i = D.hFrom; i < hr.length; i++) {const y = ys[i]; if (y == null || !yIn(y)) {pen = false; continue;} seg.push((pen ? 'L' : 'M') + round(f.x(i) * 10) / 10 + ' ' + round(f.y(y) * 10) / 10); pen = true;} line = {on: seg.length > 0, d: seg.join('')};}
  const marks = pv.has ? pv.ev.map((e, j) => {const hi = D.hourOf[e.i], h = hr[hi], y = e.px != null && yIn(e.px) ? f.y(e.px) : f.y(h.h) - 8, b = D.B[e.i];
    return {k: 'aw-m-' + j, cx: round(f.x(hi) * 10) / 10, cy: round(max(6, y) * 10) / 10, cls: 'aw-mk' + (e.on ? ' on' : ''), tip: F.dateTime(b.day, b.minute, {style: 'short'}) + (e.on ? ': would have sounded' : ': true, but the Repeat rule keeps it quiet')};}) : [];
  const xt = f.xTicks.map((t, j) => {const tw = t.label.length <= 6 ? 60 : Math.ceil(t.label.length * 7.2 + 8); return {k: 'aw-xt-' + j, label: t.label, cls: 'ch-tx ch-xt' + (t.major ? ' ch-sept' : ''), style: (tw > 60 ? 'width:' + tw + 'px;' : '') + 'left:' + (t.x - tw / 2) + 'px;top:' + (ch + VH + 3) + 'px'};});
  const yt = f.yTicks.filter(t => !(lvl.vis && abs(t.y - f.y(px)) < 16) && !(yIn(c.q.last) && abs(t.y - f.y(c.q.last)) < 16)).map((t, j) => ({k: 'aw-yt-' + j, label: t.label, style: 'left:' + (W + 6) + 'px;top:' + (t.y - 7) + 'px', gd: 'M0 ' + t.y + 'H' + W}));
  const seps = f.seps.map((s, j) => ({k: 'aw-sp-' + j, d: 'M' + s.x + ' 0V' + (ch + VH)}));
  const bands = f.bands.map((b, j) => ({k: 'aw-bd-' + j, x: b.x, w: b.w, h: ch + VH}));
  const lastY = f.y(c.q.last), last = {on: yIn(c.q.last), style: 'top:' + (round(lastY) - 9) + 'px', label: F.n(c.q.last, c.dp), cls: 'ch-lt ' + (c.q.chg >= 0 ? 'ch-lt-up' : 'ch-lt-dn')};
  let pane = {on: false};
  if (k.pane) {
    const p = k.pane(D, v), S = p.S, j0 = S.findIndex(b => b.i5 >= D.from), xs = S.map(b => f.x(D.hourOf[b.i5])), all = [].concat(...p.lines.map(l => l.y.slice(j0))).filter(x => x != null).concat(p.ref);
    const lo = p.lo != null ? p.lo : min(...all), hi = p.hi != null ? p.hi : max(...all), Y = x => round((4 + (hi - x) / ((hi - lo) || 1) * (PH - 8)) * 10) / 10;
    pane = {on: true, name: p.name, lines: p.lines.map((l, n) => ({k: 'aw-pl-' + n, cls: 'aw-pl ' + l.cls, d: S.map((b, i) => (i >= j0 && l.y[i] != null ? (i === j0 ? 'M' : 'L') + round(xs[i] * 10) / 10 + ' ' + Y(l.y[i]) : '')).join('').replace(/^L/, 'M')})),
      refs: p.ref.map((r, n) => ({k: 'aw-pr-' + n, d: 'M0 ' + Y(r) + 'H' + W, label: F.n(r, abs(r) < 10 && r % 1 ? 2 : 0), style: 'left:' + (W + 6) + 'px;top:' + (Y(r) - 7) + 'px'})),
      marks: marks.map(m => ({...m, k: m.k + 'p', cy: PH / 2})), svgStyle: 'width:' + W + 'px;height:' + PH + 'px'};
  }
  return {on: true, f: {up: f.paths.upBody, down: f.paths.downBody, upW: f.paths.upWick, downW: f.paths.downWick, vu: f.paths.volUp, vd: f.paths.volDown}, lvl, zone, line, marks, xt, yt, seps, bands, last, pane,
    svgStyle: 'width:' + W + 'px;height:' + (ch + VH) + 'px', boxStyle: 'width:' + CW + 'px;height:' + (ch + VH + 20) + 'px', W};
};

// ── the window's values
const sel = (A, st, s) => {const ks = kindsFor(s); return KI[st.kind] && ks.includes(KI[st.kind]) ? KI[st.kind] : ks.find(k => k.id === 'up') && s.t === 'sym' ? KI.up : ks[0];};
const fmtV = (fd, x) => (fd.time ? F.hmIn(x.day, x.minute) : fd.usd && fd.big ? '$' + big(x) : fd.big ? big(x) : fd.usd ? (x < 0 ? MINUS : '') + '$' + F.n(abs(x), 0) : fd.signed ? (x < 0 ? MINUS : '') + F.n(abs(x), fd.dp) : F.n(x, fd.dp));
const parseV = (fd, t) => {
  if (fd.time) {const r = KD.parseTimeInput(t, 0); return r.ok ? {day: r.day, minute: r.minute} : null;}
  let s = String(t || '').trim().replace(/[\u2212\u2013]/g, '-').replace(/[$,%\s\u00d7]|days?$/gi, ''), m = 1;
  const u = s.match(/([kmb])$/i); if (u) {m = {k: 1e3, m: 1e6, b: 1e9}[u[1].toLowerCase()]; s = s.slice(0, -1);}
  if (!/^-?\d*\.?\d+$/.test(s)) return null;
  const x = +s * m; if (!isFinite(x)) return null;
  if (fd.min != null && x < fd.min) return null; if (fd.max != null && x > fd.max) return null;
  return x;
};
const put = (A, patch) => A.put('alertwin', patch);
const setV = (A, kid, f, x) => A.put('alertwin', s => ({v: {...s.v, [kid]: {...(s.v[kid] || {}), [f]: x}}}));
const stepV = (A, c, k, f, d, big10) => {
  const st = A.st.alertwin, fd = k.f[f], v = valsOf(st, c, k);
  if (fd && fd.time) {
    const c0 = v[f] || {day: 0, minute: 930}, a = max(-240, min(1199, c0.day * 1440 + c0.minute + d * (big10 ? 60 : 15))), dd = floor(a / 1440);
    setV(A, k.id, f, {day: dd, minute: a - dd * 1440}); put(A, {tx: {}}); return true;
  }
  if (!fd || !fd.num) return false;
  const s = fd.step2 ? unit2(v[f] + (d < 0 ? -1 : 0)) : fd.step * (big10 ? 10 : 1), n = fd.step2 && big10 ? 10 : 1; // step2: one in the second figure of the number as it stands
  let x = +(round((v[f] + d * n * s) / s) * s).toFixed(fd.dp + 2);
  if (fd.min != null) x = max(fd.min, x); if (fd.max != null) x = min(fd.max, x);
  setV(A, k.id, f, x); put(A, {tx: {}});
  return true;
};
const tokens = (A, st, c, k, v) => k.say(c, v).map((t, j) => {
  const fd = k.f[t];
  if (!fd) return {k: 'aw-t-' + j, isText: true, isNum: false, isPick: false, text: t};
  if (fd.pick) {const cur = fd.pick.find(p => p[0] === v[t]) || fd.pick[0];
    return {k: 'aw-t-' + j, isText: false, isNum: false, isPick: true, label: cur[1], kf: 'aw-f-' + t, open: e => A.do.ctx(e, fd.pick.map(p => ({label: p[1], chk: p[0] === v[t], run: () => {setV(A, k.id, t, p[0]); if (k.id === 'rsi' && t === 'd' && (v.v === 70 || v.v === 30)) setV(A, 'rsi', 'v', p[0] === 'up' ? 70 : 30);}})))};}
  const tx = st.tx && st.tx[t] != null && st.txKind === k.id ? st.tx[t] : fmtV(fd, v[t]), bad = st.tx && st.tx[t] != null && parseV(fd, st.tx[t]) == null;
  const suf = fd.time ? ((z => (z.day !== 0 ? F.wd(z.day) + ' ' : ''))(F.toZone(v[t].day, v[t].minute)) + F.tzName()) : (fd.suf || '');
  const w = max(54, round(String(tx).length * 8.8 + 26));
  return {k: 'aw-t-' + j, isText: false, isNum: true, isPick: false, f: t, kf: 'aw-f-' + t, text: tx, suf, hasSuf: !!suf && !fd.usd, cls: 'field aw-num' + (bad ? ' aw-bad' : ''),
    style: 'width:' + (fd.time ? max(96, w) : w) + 'px', tip: bad ? (fd.time ? 'Type a time such as ' + F.hmIn(0, 930) : 'Type a number' + (fd.min != null ? ' from ' + fmtV(fd, fd.min) : '') + (fd.max != null ? ' to ' + fmtV(fd, fd.max) : '')) : (fd.time ? '\u2191 \u2193 step by 15 minutes, Shift for an hour' : '\u2191 \u2193 step it, Shift for ten steps'),
    type: e => {const raw = e.target.value, x = parseV(fd, raw); put(A, {tx: {...(A.st.alertwin.tx || {}), [t]: raw}, txKind: k.id}); if (x != null) setV(A, k.id, t, x);},
    focus: e => {const el = e && e.target; if (el && el.select) el.select();}, blur: () => put(A, {tx: {}}), up: () => stepV(A, c, k, t, 1), dn: () => stepV(A, c, k, t, -1)};
});
const subjMenu = (A, s) => {
  const sym = s.sym || A.st.nav.sym, p = stkPos(A, sym), op = optPos(A), go = arg => () => put(A, {arg: {...A.st.alertwin.arg, ...arg}, kind: null, tx: {}});
  return [{label: sym, chk: s.t === 'sym', run: go({sym, subj: 'sym'})}].concat(p ? [{label: 'My ' + sym + ' Position', chk: s.t === 'pos', run: go({sym, subj: 'pos'})}] : [])
    .concat(op.length ? [{sep: true}, {head: 'Option Positions'}].concat(op.map(o => ({label: o.label, chk: s.t === 'opt' && s.pos && s.pos.id === o.id, run: go({sym: o.sym, subj: 'opt', pos: o.id})}))) : [])
    .concat([{sep: true}, {label: 'My Account', chk: s.t === 'acct', run: go({subj: 'acct'})}]);
};
const build = A => {
  const st = A.st.alertwin, s = subjOf(A, st), c = ctxOf(A, s, st.hours), ks = kindsFor(s), k = sel(A, st, s);
  ks.forEach(x => {c.d[x.id] = valsOf(st, c, x);});
  const v = valsOf(st, c, k), rule = st.rule, pv = preview(A, c, k, v, rule), ed = st.arg && st.arg.edit;
  const grid = groupsFor(s).map(g => {
    const its = KINDS.filter(x => x.g === g && ks.includes(x)), cells = [], seen = new Set();
    for (let idx = 0; idx < its.length; idx++) {
      const x = its[idx];
      if (seen.has(x.id)) continue;
      let run;
      if (x.twin && KI[x.twin] && ks.includes(KI[x.twin])) run = [x, KI[x.twin]];
      else {
        run = [x];
        while (idx + 1 < its.length) {
          const nx = its[idx + 1];
          if (seen.has(nx.id) || (nx.twin && KI[nx.twin] && ks.includes(KI[nx.twin]))) break;
          run.push(nx); idx++;
        }
      }
      run.forEach(i => seen.add(i.id));
      const multi = run.length > 1;
      cells.push({k: 'aw-c-' + x.id, cls: multi ? 'seg sm aw-seg' : 'aw-one', items: run.map(i => {const off = i.off ? i.off(c) : ''; return {id: i.id, k: 'aw-k-' + i.id, label: i.b(c), on: i === k,
        cls: (multi ? 'seg-i ' : '') + 'aw-kb' + (i === k ? ' on' : '') + (off ? ' off' : ''), tip: off || i.tip || '', pick: () => {if (!off) put(A, {kind: i.id, tx: {}});}};})});
    }
    return {k: 'aw-g-' + g, title: GROUPS.find(x => x[0] === g)[1], cells};
  });
  const RULES = rulesList();
  const ruleBtns = RULES.map(([id, label, tip]) => ({k: 'aw-r-' + id, label, cls: 'seg-i aw-rb' + (rule === id ? ' on' : ''), tip: id === 'every' ? 'Each time it becomes true again. It must clearly go back first, and sounds at most once every ' + (pv.quiet || QUIET(k, v)) + (QUIET(k, v) === 1 ? ' minute.' : ' minutes.') : tip,
    count: pv.has ? String(pv.n[id]) + (pv.n[id] === 1 ? ' time' : ' times') : '', hasCount: pv.has, pick: () => put(A, {rule: id})}));
  const nowText = k.now ? k.now(c, v) : '', q = c.q;
  const mk = pv.has ? pv.ev.filter(e => e.on).slice(0, 6).map(e => {const b = c.D.B[e.i]; return F.dateTime(b.day, b.minute, {style: 'short'});}) : [];
  const text = k.text(c, v), lvl = k.px ? k.px(c, v) : null;
  return {on: true, k, c, v, s, text, lvl,
    title: ed ? 'Edit Alert' : 'New Alert', subj: s.title, subjTip: 'What the alert is about: the stock, your position in it, an option position or your account', subjOpen: e => A.do.ctx(e, subjMenu(A, s)),
    hasQ: !!q, name: c.y ? c.y.name : 'Net liquidation ' + usd(c.ac.netLiq) + ' \u00b7 today ' + usd(c.ac.dayPnl, true),
    last: q ? F.n(q.last, c.dp) : '', chg: q ? (q.chg >= 0 ? '+' : MINUS) + F.n(abs(q.chg), c.dp) + ' (' + (q.chg >= 0 ? '+' : MINUS) + F.n(abs(q.chgPct), 2) + '%)' : '', chgCls: q ? 'num ' + (q.chg >= 0 ? 'up' : 'down') : 'num',
    grid, tokens: tokens(A, st, c, k, v), now: nowText, hasNow: !!nowText,
    rules: ruleBtns, ruleTip: (RULES.find(r => r[0] === rule) || RULES[0])[2],
    hours: HO(st.hours).label, hoursSub: HO(st.hours).sub, hoursOpen: e => A.do.ctx(e, HOURS0.map(h => ({label: h.label + ' \u00b7 ' + h.sub.split(',')[0], chk: h.id === st.hours, run: () => put(A, {hours: h.id})}))),
    hoursOn: !!c.sym, note: st.note || '', noteType: e => put(A, {note: String(e.target.value).slice(0, 80)}),
    chart: s.sym ? chartOf(A, c, k, v, pv) : {on: false}, acctOn: !s.sym,
    acctText: 'Account kinds have no chart: Keel reads net liquidation, P&L and cushion from IB\u2019s account updates.',
    pv: {has: pv.has, why: pv.why || '', head: pv.has ? pv.span + ': ' + pv.n[rule] + (pv.n[rule] === 1 ? ' time' : ' times') : 'No count', range: pv.has ? pv.range : '',
      when: mk.length ? 'Would have sounded ' + mk.join(', ') + (pv.n[rule] > mk.length ? ' and ' + (pv.n[rule] - mk.length) + ' more' : '') : pv.has ? 'It would not have sounded.' : '',
      bars: '1-hour bars \u00b7 ' + HO(st.hours).label, hasLegend: pv.has && pv.ev.length > 0},
    addLabel: ed ? 'Save Alert' : 'Add Alert', add: () => addNow(A), cancel: () => A.do.sheet(null),
    foot: 'Keel watches alerts while it is open, on IBKR\u2019s prices.' + (k.test ? '' : ' This kind shows Watching in this mock-up.')};
};
// the record core keeps (core.js alertAdd): what the engine tests, the level the chart tags, the sentence, and the spec Edit… reopens
const recOf = (A, b) => {
  const st = A.st.alertwin, k = b.k, c = b.c, t = k.test && !(k.off && k.off(c)) ? k.test(c, b.v) : null, RULES = rulesList();
  return {sym: c.sym || 'NVDA', acct: !c.sym, kind: k.id, group: k.g, text: b.text, note: String(st.note || '').trim(), rule: st.rule, hours: st.hours,
    ...(k.id === 'time' && b.v && b.v.v === 'at' && b.v.at ? {atDay: b.v.at.day, atMin: b.v.at.minute} : null),
    repeat: (RULES.find(r => r[0] === st.rule) || RULES[0])[1], px: b.lvl != null ? r2(b.lvl) : null, test: t, quiet: QUIET(k, b.v),
    spec: {arg: {...st.arg, edit: undefined}, kind: k.id, v: {[k.id]: b.v}, rule: st.rule, hours: st.hours, note: st.note || ''}};
};
const addNow = A => {
  const b = build(A), st = A.st.alertwin;
  if (st.tx && Object.keys(st.tx).some(f => b.k.f[f] && parseV(b.k.f[f], st.tx[f]) == null)) return false;
  A.do.alertAdd(recOf(A, b), st.arg && st.arg.edit);
  A.do.sheet(null);
  return true;
};
const open = (A, arg) => {
  const a = arg && typeof arg === 'object' ? arg : {}, ed = a.edit && A.st.alerts.find(x => x.id === a.edit && x.spec);
  if (ed) put(A, {arg: {...ed.spec.arg, edit: ed.id}, kind: ed.spec.kind, v: ed.spec.v, rule: ed.spec.rule, hours: ed.spec.hours, note: ed.spec.note, tx: {}});
  else put(A, {arg: {sym: a.sym || A.st.nav.sym, subj: a.subj || 'sym', pos: a.pos || null, opt: a.opt || null}, kind: a.kind || null, v: {}, rule: 'off', hours: 'ext', note: '', tx: {}});
  return A.do.sheet('alertwin');
};
const isOpen = A => !!A.st.ui.sheet && A.st.ui.sheet.id === 'alertwin';
KA.part('alertwin', {
  init: () => ({arg: null, kind: null, v: {}, tx: {}, txKind: null, rule: 'off', hours: 'ext', note: ''}),
  vals: A => (isOpen(A) && A.st.alertwin.arg ? A.memo('aw.vals', [A.st.alertwin, A.st.tick, A.st.conn, KA.positions(A), KA.orders(A), A.st.ui.ctx, F.timeKey()], () => build(A)) : {on: false}),
  cmd: (A, id, arg) => {
    if (id === 'alert' || id === 'alertwin.open') return open(A, arg), true;
    return false;
  },
  key: (A, e) => {
    if (!isOpen(A)) return false;
    const t = e.target, k = e.key, f = t && t.getAttribute && t.getAttribute('data-awf');
    if (k === 'Enter') return addNow(A), true;
    if (f && (k === 'ArrowUp' || k === 'ArrowDown')) {const b = build(A); return stepV(A, b.c, b.k, f, k === 'ArrowUp' ? 1 : -1, e.shiftKey), true;}
    if (KU.typing(e) || e.metaKey || e.ctrlKey || e.altKey) return false;
    if (k === 'Tab' && typeof document !== 'undefined') {const el = document.querySelector('[data-k="aw"] [data-awf], [data-k="aw-note"]'); if (el && el.focus) {el.focus(); return true;}}
    if (/^[123]$/.test(k)) return put(A, {rule: rulesList()[+k - 1][0]}), true;
    if (/^Arrow/.test(k)) { // walk the grid: Left and Right through the kinds, Up and Down to the next group
      const b = build(A), gs = b.grid.map(g => [].concat(...g.cells.map(cl => cl.items))), gi = gs.findIndex(g => g.some(i => i.on)), ii = gi < 0 ? 0 : gs[gi].findIndex(i => i.on);
      let G = max(0, gi), I = max(0, ii);
      if (k === 'ArrowRight' || k === 'ArrowLeft') {const flat = [].concat(...gs), j = flat.findIndex(i => i.on), n = flat[max(0, min(flat.length - 1, j + (k === 'ArrowRight' ? 1 : -1)))]; if (n) put(A, {kind: n.id, tx: {}}); return true;}
      G = max(0, min(gs.length - 1, G + (k === 'ArrowDown' ? 1 : -1))); I = min(I, gs[G].length - 1);
      put(A, {kind: gs[G][I].id, tx: {}});
      return true;
    }
    return k === ' ';
  },
});
Object.assign(KA.parts.alertwin, {open, kinds: KINDS, preview, dataOf, ctxOf, subjOf, valsOf, countOf, IND, dayLevel, HOURS: HOURS0, get RULES() {return rulesList();}});
})();
