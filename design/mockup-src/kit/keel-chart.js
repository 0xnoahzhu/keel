/* KEEL-CHART-KIT:BEGIN v1 */
const KC = (() => {
// Keel chart kit v1: pure chart geometry for every board. Numbers in, numbers and SVG path strings out: no DOM, no colours,
// no state, no clock, no KD. Coordinates are board pixels, a box is {x, y, w, h}, bars are KD.bars rows. Path strings and
// result numbers are rounded to one decimal; the functions x(i), y(price), priceAt(y) and indexAt(x) are exact.
const MINUS = '\u2212', DASH = '\u2014';
const XGAP = 64, YGAP = 28, EDGE = 20; // least gap between time labels, between price labels, from a time label to the plot's sides
const r1 = (v) => Math.round(v * 10) / 10;
const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
const isNum = (v) => typeof v === 'number' && isFinite(v);
const num = (v, d) => (isNum(v) ? v : d);
const boxOf = (b) => ({ x: num(b && b.x, 0), y: num(b && b.y, 0), w: Math.max(0, num(b && b.w, 0)), h: Math.max(0, num(b && b.h, 0)) });

// ---------------------------------------------------------------- numbers
// fmt(v, dp = 2) -> '1,234.50': thousands separators and a real minus sign (U+2212); a dash for a missing number
const fmt = (v, dp = 2) => {
  if (!isNum(v)) return DASH;
  const s = Math.abs(v).toFixed(clamp(Math.round(num(dp, 2)), 0, 8)), dot = s.indexOf('.'), int = dot < 0 ? s : s.slice(0, dot);
  return (v < 0 && +s !== 0 ? MINUS : '') + int.replace(/\B(?=(\d{3})+$)/g, ',') + (dot < 0 ? '' : s.slice(dot));
};
const signed = (v, dp) => (v > 0 && +v.toFixed(dp) !== 0 ? '+' : '') + fmt(v, dp);
const volText = (v) => (!isNum(v) ? DASH : v >= 1e9 ? (v / 1e9).toFixed(2) + 'B' : v >= 1e6 ? (v / 1e6).toFixed(2) + 'M' : v >= 1e3 ? (v / 1e3).toFixed(1) + 'K' : String(Math.round(v)));
// how many decimals a step needs: 0.25 -> 2, 2.5 -> 1, 50 -> 0
const decimals = (step) => { let d = 0; while (d < 8 && Math.abs(step * 10 ** d - Math.round(step * 10 ** d)) > 1e-9) d++; return d; };
// a round step (1, 2, 2.5 or 5 times a power of ten): the smallest at or above raw, or with `near` the closest
const niceStep = (raw, near) => {
  if (!(raw > 0) || !isFinite(raw)) return 1;
  const p = 10 ** Math.floor(Math.log10(raw)), m = raw / p;
  const up = m <= 1.0000001 ? 1 : m <= 2.0000001 ? 2 : m <= 2.5000001 ? 2.5 : m <= 5.0000001 ? 5 : 10, down = up === 10 ? 5 : up === 5 ? 2.5 : up === 2.5 ? 2 : 1;
  return (near && m / down < up / m ? down : up) * p;
};
// the multiples of step from min to max, free of floating point dust
const ticksOf = (min, max, step) => {
  const out = [], d = decimals(step), e = step * 1e-6;
  for (let k = Math.ceil((min - e) / step); k * step <= max + e && out.length < 400; k++) out.push(+(k * step).toFixed(d) + 0);
  return out;
};
// round ticks for a pixel scale: about n of them, at least minPx apart when one unit is k pixels
const pxTicks = (min, max, k, n, minPx) => {
  let step = niceStep((max - min) / Math.max(1, num(n, 6)), true), guard = 0;
  while (step * k < minPx + 0.2 && guard++ < 99) step = niceStep(step * 1.01);
  return { step, ticks: ticksOf(min, max, step) };
};
// nice(min, max, n = 6) -> {step, ticks}: about n round tick values (steps of 1, 2, 2.5 or 5 times a power of ten)
const nice = (min, max, n = 6) => {
  let a = num(min, 0), b = num(max, a);
  if (b < a) [a, b] = [b, a];
  const step = niceStep((b - a) / Math.max(1, num(n, 6)), true);
  return { step, ticks: ticksOf(a, b, step) };
};
// snap(price, tick = 0.01) -> the price rounded to the nearest tick
const snap = (price, tick = 0.01) => (isNum(price) && tick > 0 && isFinite(tick) ? +(Math.round(price / tick + 1e-7) * tick).toFixed(decimals(tick)) + 0 : price);
// range(lo, hi, v) -> where v sits between lo and hi as 0..1, clamped (0.5 for an empty range)
const range = (lo, hi, v) => { const t = (v - lo) / (hi - lo); return isNum(t) ? clamp(t, 0, 1) : 0.5; };
// spread(marks, minGap, lo, hi) -> new positions in the order of marks ([{pos}] or numbers, sorted or not): at least minGap apart, as close to the originals as possible, inside the optional bounds
const spread = (marks, minGap, lo, hi) => {
  if (lo && typeof lo === 'object') { hi = lo.hi; lo = lo.lo; }
  const n = marks ? marks.length : 0, out = new Array(n), at = (i) => num(typeof marks[i] === 'number' ? marks[i] : marks[i] && marks[i].pos, 0);
  const ord = out.fill(0).map((_, i) => i).sort((a, b) => at(a) - at(b) || a - b);
  let gap = Math.max(0, num(minGap, 0));
  if (isNum(lo) && isNum(hi) && n > 1 && gap * (n - 1) > hi - lo) gap = Math.max(0, hi - lo) / (n - 1); // no room for everyone: share what there is
  // least squares with a minimum gap: pool neighbours that would collide into one block centred on its mean
  const sum = [], cnt = [];
  for (let k = 0; k < n; k++) {
    sum.push(at(ord[k]) - k * gap); cnt.push(1);
    for (let b = sum.length - 1; b > 0 && sum[b - 1] / cnt[b - 1] > sum[b] / cnt[b]; b--) { sum[b - 1] += sum.pop(); cnt[b - 1] += cnt.pop(); }
  }
  for (let b = 0, k = 0; b < sum.length; b++) {
    let q = sum[b] / cnt[b];
    if (isNum(hi)) q = Math.min(q, hi - (n - 1) * gap);
    if (isNum(lo)) q = Math.max(q, lo);
    for (let j = 0; j < cnt[b]; j++, k++) out[ord[k]] = q + k * gap;
  }
  return out;
};

// ---------------------------------------------------------------- time
const IV = { m: 1, h: 60, d: 1440, D: 1440, w: 10080, W: 10080, M: 43200, Q: 129600, Y: 525600 };
const ivMin = (iv) => { const m = /^(\d+)\s*([mhdDwWMQY])$/.exec(iv || ''); return m ? m[1] * IV[m[2]] : 0; }; // '5m' -> 5, '1D' -> 1440
const mod = (m) => ((num(m, 0) % 1440) + 1440) % 1440; // any minute as a minute of the day
const tday = (m) => mod(num(m, 0) + 240); // minutes since 8:00 PM the evening before (where the 24-hour trading day begins)
const two = (v) => (v < 10 ? '0' : '') + v;
// intraday bars restart where a session begins or ends (4:00 and 9:30 AM, 4:00, 8:00 and 9:00 PM, midnight); except 1h with extended hours runs whole hour to whole hour
const CUTS = [240, 570, 960, 1200, 1260, 1440];
const toCut = (m) => { m = mod(m); return CUTS.find((c) => c > m) - m; }; // minutes until the next of them
const DGAP = 90; // a day (or week) narrower than this gets no line of its own
const isRth = (ext) => ext === false || (!!ext && ext.ext === false);
const wholeH = (bars, a, b, len) => { if (len !== 60 || a > b) return false; for (let i = a; i <= b; i++) if (bars[i].minute % 60) return false; return true; };
// the minute at which the candle that begins at minute m ends: its length, cut short where the session ends (1h with extended hours runs on whole hours)
const barEnd = (m, len, ext) => { m = mod(m); return mod(m + (len === 60 && !isRth(ext) ? 60 - (m % 60) : Math.min(len - ((m - openOf(m)) % len), toCut(m)))); };
const openOf = (m) => { let o = 0; for (const c of CUTS) if (c <= m) o = c; return o; }; // the last of them: when the session of minute m opened
// a short clock label for a minute of the day: '9:35', and on the hour '10 AM'
const clock = (m) => { m = mod(Math.round(num(m, 0))); const h = Math.floor(m / 60), h12 = h % 12 || 12; return m % 60 ? h12 + ':' + two(m % 60) : h12 + (h < 12 ? ' AM' : ' PM'); };
// what a list of bars is: intraday or not, the bar length in minutes (the gap between neighbours of one session), the smallest
// gap in days, whether the minutes wrap inside a day, and whether 1h runs on whole hours
const shape = (bars, a, b) => {
  let len = Infinity, any = Infinity, days = Infinity, wrap = false;
  for (let i = a + 1; i <= b; i++) {
    const p = bars[i - 1], q = bars[i], dd = q.day - p.day, g = mod(q.minute - p.minute);
    if (dd > 0) { if (dd < days) days = dd; continue; }
    if (dd < 0 || !g) continue;
    if (g < any) any = g;
    if (g < len && q.session === p.session && toCut(p.minute) > g) len = g; // a bar cut short by a session boundary (or midnight) does not set the length
    if (q.minute < p.minute) wrap = true;
  }
  const l = len < Infinity ? len : any;
  return { intra: any < Infinity, len: l, days: days < Infinity ? days : 1, wrap, wh: wholeH(bars, a, b, l) };
};
// the part of a date label that changes at a major tick: the month of 'Dec 4', the year of 'Dec 2026' or 'Q4 2026'
const group = (label) => { const p = String(label == null ? '' : label).split(' '), z = p[p.length - 1]; return p.length < 2 ? '' : /^\d{4}$/.test(z) ? z : p[0]; };
// barEnd(minute, len, ext) -> the minute at which the candle of len minutes that begins at `minute` ends; 1h with extended hours runs on whole hours
// countdown(interval, minute, ext) -> time left in the current bar: '2:14' (1h with extended hours runs on whole hours; pass ext=false for regular-hours 9:30..10:30); for '1D' and longer the time to the 4:00 PM close: '2h 08m'
const countdown = (interval, minute, ext) => {
  const len = ivMin(interval) || 1, m = num(minute, 0);
  if (len >= 1440) { const left = Math.ceil(960 - m - 1e-9); return left <= 0 ? '' : left < 60 ? left + 'm' : Math.floor(left / 60) + 'h ' + two(left % 60) + 'm'; }
  const t = mod(m), left = len === 60 && !isRth(ext) ? 60 - (t % 60) : Math.min(len - ((t - openOf(t)) % len), toCut(t));
  const s = Math.round(left * 60), h = Math.floor(s / 3600), mm = Math.floor((s % 3600) / 60);
  return (h ? h + ':' + two(mm) : mm) + ':' + two(s % 60);
};
// timeAt(bars, i) -> {day, minute} of bar i (clamped to the list)
const timeAt = (bars, i) => { const n = bars ? bars.length : 0, q = n ? bars[clamp(Math.round(num(i, 0)), 0, n - 1)] : null; return { day: q ? num(q.day, 0) : 0, minute: q ? num(q.minute, 0) : 0 }; };
// indexAtTime(bars, day, minute) -> the index of the bar that contains that moment, or -1 when none does (shares a crosshair between charts of different intervals)
const indexAtTime = (bars, day, minute) => {
  const n = bars ? bars.length : 0;
  if (!n || !isNum(day)) return -1;
  const s = shape(bars, 0, n - 1), tm = (m) => (s.wrap ? tday(m) : num(m, 0));
  const key = s.intra ? (q) => q.day * 1440 + tm(q.minute) : (q) => q.day, k = s.intra ? day * 1440 + tm(minute) : day;
  let lo = 0, hi = n - 1, at = -1;
  while (lo <= hi) { const mid = (lo + hi) >> 1; if (key(bars[mid]) <= k) { at = mid; lo = mid + 1; } else hi = mid - 1; }
  if (at < 0) return -1;
  // a daily or longer bar lasts until the next one starts; an intraday bar one bar length, or less when its session ends first (1h whole-hour bars run 60m across 9:30)
  return (!s.intra && at < n - 1) || k - key(bars[at]) < (s.intra ? (s.wh ? 60 : Math.min(s.len, toCut(bars[at].minute))) : s.days) ? at : -1;
};

// ---------------------------------------------------------------- price chart
// a polyline as a path, cut where it leaves the band top..bot (so a moving average never runs over the volume strip)
const polyClip = (xs, ys, top, bot) => {
  const d = [];
  let pen = false;
  for (let i = 1; i < xs.length; i++) {
    const ya = ys[i - 1], dy = ys[i] - ya, dx = xs[i] - xs[i - 1];
    let t0 = 0, t1 = 1;
    if (dy !== 0) { const a = (top - ya) / dy, b = (bot - ya) / dy; t0 = Math.max(0, Math.min(a, b)); t1 = Math.min(1, Math.max(a, b)); }
    if (t0 > t1 || (dy === 0 && (ya < top || ya > bot))) { pen = false; continue; }
    if (!pen || t0 > 0) d.push('M' + r1(xs[i - 1] + dx * t0) + ' ' + r1(ya + dy * t0));
    d.push('L' + r1(xs[i - 1] + dx * t1) + ' ' + r1(ya + dy * t1));
    pen = t1 === 1;
  }
  return d.join('');
};
const build = (bars, box, o, light) => {
  bars = bars || [];
  const b = boxOf(box), N = bars.length, dp = clamp(Math.round(num(o.dp, 2)), 0, 8);
  const lineMode = (o.mode || (light ? 'line' : 'candles')) === 'line', prev = num(o.prevClose, null);
  const W = Math.max(1, b.w - clamp(num(o.axisW, 0), 0, b.w));
  const volH = !light && o.volume !== false ? Math.round(b.h * clamp(num(o.volFrac, 0.18), 0, 0.6)) : -1;
  const plot = { x: b.x, y: b.y, w: W, h: Math.max(1, b.h - Math.max(0, volH)) };
  const vol = volH < 0 ? null : { x: b.x, y: plot.y + plot.h, w: W, h: volH };
  const gapR = Math.max(0, num(o.gapRight, light ? 0 : 2)), minStep = Math.max(0, num(o.minStep, light && lineMode ? 0 : 2));

  // visible bars: from..to, both inclusive; the oldest are dropped when they cannot fit at minStep
  const to = N ? clamp(Math.floor(num(o.to, N - 1)), 0, N - 1) : -1;
  let from = N ? clamp(Math.floor(num(o.from, 0)), 0, to) : 0;
  if (minStep > 0) from = Math.max(from, to + 1 - Math.max(1, Math.floor(W / minStep - gapR + 1e-9)));
  const n = to - from + 1, step = W / Math.max(n + gapR, 1), barW = clamp(step * 0.68, 1, Math.max(1, num(o.maxBarW, 14)));

  // price range: visible lows and highs, opts.include (and the previous close in line mode), padded by 4 %
  let lo = Infinity, hi = -Infinity, hiI = from, loI = from, vmax = 0;
  for (let i = from; i <= to; i++) { const q = bars[i]; if (q.h > hi) { hi = q.h; hiI = i; } if (q.l < lo) { lo = q.l; loI = i; } if (q.v > vmax) vmax = q.v; }
  let pmin = lo, pmax = hi;
  for (const p of (o.include || []).concat(lineMode && prev != null ? [prev] : [])) if (isNum(p)) { if (p < pmin) pmin = p; if (p > pmax) pmax = p; }
  if (!(pmax >= pmin) || !isFinite(pmax - pmin)) { pmin = 0; pmax = 1; }
  if (pmax === pmin) { const e = Math.max(Math.abs(pmax) * 0.005, 10 ** -dp); pmin -= e; pmax += e; } // flat prices: open a small window around them
  const min = pmin - (pmax - pmin) * 0.04, max = pmax + (pmax - pmin) * 0.04;

  // scales: max sits padTop below the top of the plot, min sits padBottom above its bottom
  const padT = Math.max(0, num(o.padTop, light ? 4 : 16)), padB = Math.max(0, num(o.padBottom, light ? 4 : 8)), squeeze = Math.min(1, (plot.h - 1) / (padT + padB || 1));
  const yTop = plot.y + padT * squeeze, ky = (plot.y + plot.h - padB * squeeze - yTop) / (max - min), pBot = plot.y + plot.h;
  const x = (i) => plot.x + (i - from + 0.5) * step, y = (p) => yTop + (max - p) * ky, priceAt = (py) => max - (py - yTop) / ky;
  const indexAt = (px) => (n > 0 ? clamp(from + Math.floor((num(px, plot.x) - plot.x) / step), from, to) : -1);

  const P = { upBody: '', downBody: '', upWick: '', downWick: '', volUp: '', volDown: '', ma: {}, line: '', area: '' };
  if (n > 0) {
    const bw = r1(barW), back = 'h' + -bw + 'z', ub = [], db = [], uw = [], dw = [], vu = [], vd = [], ln = [];
    const kv = vol && vmax > 0 ? vol.h / vmax : 0, vBot = vol ? vol.y + vol.h : 0;
    for (let i = from; i <= to; i++) {
      const q = bars[i], cx = x(i), up = q.c >= q.o, xl = 'M' + r1(cx - bw / 2) + ' ';
      ln.push(r1(cx) + ' ' + r1(y(q.c)));
      if (!lineMode) {
        // body: at least 1 px high (a doji stays visible), barW wide, centred on x(i); wicks stop at the body
        let yt = y(up ? q.c : q.o), yb = y(up ? q.o : q.c);
        if (yb - yt < 1) { yt = (yt + yb) / 2 - 0.5; yb = yt + 1; }
        yt = r1(yt); yb = Math.max(r1(yb), r1(yt + 1));
        (up ? ub : db).push(xl + yt + 'h' + bw + 'V' + yb + back);
        const xs = 'M' + r1(cx) + ' ', yh = r1(y(q.h)), yl = r1(y(q.l)), w = up ? uw : dw;
        if (yh < yt) w.push(xs + yh + 'V' + yt);
        if (yl > yb) w.push(xs + yb + 'V' + yl);
      }
      if (kv && q.v > 0) (up ? vu : vd).push(xl + r1(vBot - Math.max(1, q.v * kv)) + 'h' + bw + 'V' + r1(vBot) + back);
    }
    P.upBody = ub.join(''); P.downBody = db.join(''); P.upWick = uw.join(''); P.downWick = dw.join(''); P.volUp = vu.join(''); P.volDown = vd.join('');
    // the close line and the area under it; a single bar becomes a short dash
    P.line = n > 1 ? 'M' + ln.join('L') : 'M' + r1(x(from) - bw / 2) + ' ' + r1(y(bars[from].c)) + 'h' + bw;
    P.area = P.line + (n > 1 ? 'L' + r1(x(to)) + ' ' + r1(pBot) + 'L' + r1(x(from)) + ' ' + r1(pBot) + 'Z' : 'V' + r1(pBot) + back);
    // moving averages: computed over all bars, drawn from the first visible bar that has a full window
    for (const per of (o.ma || []).map(Math.floor)) {
      const xs = [], ys = [], i0 = Math.max(from, per - 1);
      if (!(per > 0)) continue;
      for (let i = i0, sum = 0; i <= to; i++) {
        if (i === i0) for (let j = i - per + 1; j <= i; j++) sum += bars[j].c; else sum += bars[i].c - bars[i - per].c;
        xs.push(x(i)); ys.push(y(sum / per));
      }
      P.ma[per] = polyClip(xs, ys, plot.y, pBot);
    }
  }

  const yTicks = [], xTicks = [], bands = [], seps = [];
  if (!light) {
    // price ticks: round prices, never closer than 28 px, not so near the top or bottom that a label would be cut
    const t = pxTicks(priceAt(pBot - 7), priceAt(plot.y + 7), ky, num(o.ticksY, 6), YGAP), d = Math.max(dp, decimals(t.step));
    for (const p of t.ticks) yTicks.push({ y: r1(y(p)), price: p, label: fmt(p, d) });
  }
  if (!light && n > 0) {
    const ivm = ivMin(o.interval), sh = ivm ? null : shape(bars, 0, N - 1), intra = ivm ? ivm < 1440 : sh.intra, len = ivm || (intra ? sh.len : 1440), wh = intra && wholeH(bars, 0, N - 1, len);
    // a day is the bar's trade date when it carries one (KD: from 8:00 PM the evening before), else its calendar day
    const dayOf = (q) => (q.tradeDay != null ? q.tradeDay : q.day), dayText = (q) => { const d = dayOf(q); return typeof o.dayLabel === 'function' ? String(o.dayLabel(d)) : d === 0 ? 'Today' : d === -1 ? 'Yesterday' : d < 0 ? -d + 'd ago' : '+' + d + 'd'; };
    // time ticks. Intraday: the first bar of a day is a major tick with the day's label; minor ticks sit on round clock times,
    // or count from the session's open when its bars are off the clock grid (regular-hours 1h from 9:30: 9:30, 11:30, 1:30).
    // Daily and longer: the bars' own labels, major where the month (or year) changes.
    let every = 0, anchor = 0, band = -1, ltd = null, sld = null;
    const stride = Math.max(1, Math.ceil(XGAP / step)), cand = [], T = o.time, tdLd = new Map(), loc = (q) => (T ? T.toZ(q.day, q.minute) : [q.day, q.minute]);
    const bandOf = (a, z) => { const xa = r1(x(a) - step / 2), split = wh && bars[z].session === 'pre' && bars[z].minute === 540; return { x: xa, w: r1(r1(x(z) + (split ? 0 : step / 2)) - xa), session: bars[a].session }; };
    if (intra) for (const s of [1, 2, 5, 10, 15, 30, 60, 120, 240, 360, 720]) if (s >= len && (s * step) / len >= XGAP) { every = s; break; }
    const slot = (q, l) => { const a = l[0] * 1440 + l[1], op = openOf(q.minute), b = !wh && op % len ? a - (q.minute - op) : 0; return b + Math.floor((a - b) / every) * every; };
    if (intra && T && !T.ny) { let j = from; while (j > 0 && dayOf(bars[j - 1]) === dayOf(bars[from])) j--; tdLd.set(dayOf(bars[from]), loc(bars[j])[0]); }
    for (let i = from; i <= to; i++) {
      const q = bars[i], p = i > 0 ? bars[i - 1] : null, xi = x(i), xr = r1(xi), turn = !!p && (intra ? dayOf(q) !== dayOf(p) : group(q.label) !== '' && group(q.label) !== group(p.label));
      const l = intra ? loc(q) : null, td = intra ? dayOf(q) : 0;
      if (intra && T && !T.ny && !tdLd.has(td)) tdLd.set(td, l[0]);
      let label = '';
      if (!intra) { if (turn) anchor = i; if ((i - anchor) % stride === 0) label = String(q.label == null ? '' : q.label); }
      else if (turn) label = dayText(q);
      else if (every && (p ? slot(q, l) !== slot(p, loc(p)) : slot(q, l) === l[0] * 1440 + l[1])) label = T ? T.tick(q.day, q.minute) : clock(q.minute);
      const xt = intra ? r1(xi - step / 2) : xr, edge = Math.max(EDGE, label.length * 3.63), sep = intra && turn && i > from ? { x: xt, label: '', day: td } : null;
      if (sep) seps.push(sep);
      if (label && xt >= plot.x + edge && xt <= plot.x + W - edge) cand.push({ x: xt, label, turn, sep, td, ld: l ? l[0] : 0 });
      const ext = q.session && q.session !== 'regular' ? q.session : '';
      if (band >= 0 && ext !== bars[band].session) { bands.push(bandOf(band, i - 1)); band = -1; }
      if (ext && band < 0) band = i;
    }
    if (band >= 0) bands.push(bandOf(band, to));
    for (let k = cand.length - 1, next = Infinity; k >= 0; k--) { const c = cand[k]; c.major = c.turn && next - c.x >= XGAP; if (c.major) { next = c.x; if (c.sep) c.sep.label = c.label; } }
    const majors = cand.filter((c) => c.major), kept = [];
    for (let k = cand.length - 1, next = Infinity, m = majors.length - 1; k >= 0; k--) { const c = cand[k]; if (c.major) m--; else if (next - c.x < XGAP || (m >= 0 && c.x - majors[m].x < XGAP)) continue; kept.unshift(c); next = c.x; }
    for (const c of kept) { let lb = c.label; if (intra && T && !T.ny) { if (c.major || c.td !== ltd) { ltd = c.td; sld = tdLd.get(c.td); } if (!c.major && c.ld !== sld) { lb = T.wd(c.ld) + ' ' + lb; sld = c.ld; const e = Math.max(EDGE, lb.length * 3.63); if (c.x < plot.x + e || c.x > plot.x + W - e) continue; } } xTicks.push({ x: c.x, label: lb, major: c.major }); }
    // days too narrow for a line each: only the first day of a week keeps its line, and none when the weeks are narrow too (the shading tells the days)
    const tight = (l) => l.length > 1 && (l[l.length - 1].x - l[0].x) / (l.length - 1) < DGAP;
    if (tight(seps)) {
      const wk = typeof o.weekOf === 'function' ? o.weekOf : null, firsts = wk ? seps.filter((s, i) => i > 0 && wk(s.day) !== wk(seps[i - 1].day)) : [];
      seps.splice(0, seps.length, ...(tight(firsts) ? [] : firsts));
    }
  }

  // visible high and low (side: where the label fits) and the last close (up: against opts.prevClose, else against its own open)
  const mark = (i, p) => { const label = fmt(p, dp), xi = x(i); return { i, x: r1(xi), y: r1(y(p)), price: p, label, side: xi + 16 + label.length * 7.7 > plot.x + W ? 'l' : 'r' }; };
  const none = { i: -1, x: r1(plot.x), y: r1(y((min + max) / 2)), price: 0, label: '', side: 'r' };
  const lastBar = n > 0 ? bars[to] : null, first = n > 0 ? bars[from] : null;
  const last = lastBar ? { i: to, x: r1(x(to)), y: r1(y(lastBar.c)), price: lastBar.c, label: fmt(lastBar.c, dp), up: lastBar.c >= (prev != null ? prev : lastBar.o) } : { ...none, up: true };
  const baseY = r1(clamp(y(prev != null ? prev : first ? first.o : (min + max) / 2), plot.y, pBot));
  return { box: b, plot, vol, n, from, to, step, barW, min, max, x, y, priceAt, indexAt, paths: P, yTicks, xTicks, bands, seps,
    hi: n > 0 ? mark(hiI, hi) : none, lo: n > 0 ? mark(loI, lo) : { ...none }, last, baseY, dp };
};
// frame(bars, box, opts) -> everything for one price chart: {box, plot, vol, n, from, to, step, barW, min, max, x(i), y(price), priceAt(y), indexAt(x), paths, yTicks, xTicks, bands, seps, hi, lo, last, baseY, dp}
const frame = (bars, box, opts) => build(bars, box, opts || {}, false);
// mini(bars, box, opts) -> a light frame for grid cells and thumbnails (no volume, no ticks): opts.mode 'line' (default) or 'candles', opts.prevClose
const mini = (bars, box, opts) => build(bars, box, opts || {}, true);

// ---------------------------------------------------------------- overlays and read-outs
// levels(frame, items, opts) -> the items ([{id, price, ...}]) with y (clamped to the plot), labelY (labels never overlap, opts.gap = 20) and off: 'above' | 'below' | null
const levels = (f, items, opts) => {
  const o = opts || {}, top = f.plot.y, bot = top + f.plot.h, gap = num(o.gap, 20);
  const ys = (items || []).map((it) => f.y(num(it && it.price, f.min)));
  const at = spread(ys, gap, num(o.lo, top + gap / 2), num(o.hi, bot - gap / 2));
  return ys.map((yy, i) => ({ ...items[i], y: r1(clamp(yy, top, bot)), labelY: r1(at[i]), off: yy < top - 0.05 ? 'above' : yy > bot + 0.05 ? 'below' : null }));
};
// zone(frame, a, b) -> {y, h}: the rectangle between two prices, cut to the plot
const zone = (f, a, b) => { const top = f.plot.y, bot = top + f.plot.h, ya = clamp(f.y(num(a, f.min)), top, bot), yb = clamp(f.y(num(b, f.min)), top, bot); return { y: r1(Math.min(ya, yb)), h: r1(Math.abs(yb - ya)) }; };
// cross(frame, px, py) -> {i, x, y, price, priceLabel, inside}: the crosshair for a pointer position (x snaps to the bar centre, y is free); inside = over the price plot, inVol = over the volume strip
const cross = (f, px, py) => {
  const p = f.plot, i = f.indexAt(px), yy = clamp(num(py, p.y), p.y, p.y + p.h), price = +f.priceAt(yy).toFixed(f.dp), inX = px >= p.x && px <= p.x + p.w;
  return { i, x: r1(i < 0 ? clamp(num(px, p.x), p.x, p.x + p.w) : f.x(i)), y: r1(yy), price, priceLabel: fmt(price, f.dp), inside: inX && py >= p.y && py <= p.y + p.h, inVol: !!f.vol && inX && py > p.y + p.h && py <= f.vol.y + f.vol.h };
};
// readout(bars, i, opts) -> {time, o, h, l, c, chg, chgPct, vol, dir} as display strings; the change is against the previous bar's close (opts.prevClose for the first bar); opts.dp
const readout = (bars, i, opts) => {
  const o = opts || {}, q = bars && bars[i], dp = num(o.dp, 2);
  if (!q) return { time: '', o: DASH, h: DASH, l: DASH, c: DASH, chg: DASH, chgPct: DASH, vol: DASH, dir: 0 };
  const ref = i > 0 ? bars[i - 1].c : num(o.prevClose, q.o), d = q.c - ref, flat = +d.toFixed(dp) === 0;
  return { time: q.label == null ? (o.time ? o.time.tick(num(q.day, 0), q.minute) : clock(q.minute)) : String(q.label), o: fmt(q.o, dp), h: fmt(q.h, dp), l: fmt(q.l, dp), c: fmt(q.c, dp),
    chg: signed(d, dp), chgPct: signed(ref ? (d / ref) * 100 : 0, 2) + '%', vol: volText(q.v), dir: flat ? 0 : d > 0 ? 1 : -1 };
};
// profile(bins, frame, maxW) -> {rows: [{x, y, w, h, price, size, poc}], path}: volume at price, bars growing leftwards from the right edge of the plot; the largest bin is maxW wide and marked poc
const profile = (bins, f, maxW) => {
  const p = f.plot, right = p.x + p.w, bot = p.y + p.h, rows = [], d = [];
  const list = (bins || []).filter((q) => q && isNum(q.price) && q.size >= 0).sort((a, b) => b.price - a.price);
  let big = 0, poc = -1, gap = Infinity;
  list.forEach((q, k) => { if (q.size > big) { big = q.size; poc = k; } if (k && list[k - 1].price - q.price > 0) gap = Math.min(gap, list[k - 1].price - q.price); });
  if (gap === Infinity) gap = (f.max - f.min) / 24;
  const full = num(maxW, p.w / 4);
  list.forEach((q, k) => {
    const yt = clamp(f.y(q.price + gap / 2), p.y, bot), yb = clamp(f.y(q.price - gap / 2), p.y, bot);
    if (yb - yt < 0.5) return; // this price is not on screen
    const w = big ? r1((q.size / big) * full) : 0, h = Math.max(1, r1(yb - yt - 1)), yy = r1((yt + yb - h) / 2), xx = r1(right - w);
    rows.push({ x: xx, y: yy, w, h, price: q.price, size: q.size, poc: k === poc });
    if (w > 0) d.push('M' + xx + ' ' + yy + 'h' + w + 'v' + h + 'h' + -w + 'z');
  });
  return { rows, path: d.join('') };
};

// ---------------------------------------------------------------- small charts
// spark(values, w, h, opts) -> {line, area, lastX, lastY, baseY, up}: a sparkline in a w x h box; opts.base (previous close: gives baseY and decides up), opts.pad = 2
const spark = (values, w, h, opts) => {
  const o = opts || {}, v = (values || []).filter(isNum), n = v.length, pad = Math.max(0, num(o.pad, 2)), base = num(o.base, n ? v[0] : 0);
  let lo = base, hi = base;
  for (const q of v) { if (q < lo) lo = q; if (q > hi) hi = q; }
  const iw = Math.max(0, num(w, 0) - 2 * pad), ih = Math.max(0, num(h, 0) - 2 * pad), bot = r1(num(h, 0));
  const X = (i) => pad + (n > 1 ? i / (n - 1) : 1) * iw, Y = (q) => (hi > lo ? pad + ((hi - q) / (hi - lo)) * ih : pad + ih / 2);
  const lastX = r1(pad + iw), lastY = r1(Y(n ? v[n - 1] : base));
  const line = !n ? '' : n === 1 ? 'M' + r1(pad) + ' ' + lastY + 'H' + lastX : 'M' + v.map((q, i) => r1(X(i)) + ' ' + r1(Y(q))).join('L'); // one value: a level line
  return { line, area: n ? line + 'L' + lastX + ' ' + bot + 'L' + r1(pad) + ' ' + bot + 'Z' : '', lastX, lastY, baseY: r1(Y(base)), up: n ? v[n - 1] >= base : true };
};

// ---------------------------------------------------------------- layouts
// split `total` into weighted tracks with a gap between them: [start, size] pairs that fill it exactly
const tracks = (weights, origin, total, gap) => {
  const k = weights.length, sum = weights.reduce((a, w) => a + w, 0) || 1, free = Math.max(0, total - gap * (k - 1));
  const px = [origin, total, gap].every(Number.isInteger) ? Math.round : (v) => v; // whole pixels when the box sits on whole pixels
  let end = -gap, used = 0;
  return weights.map((w, i) => { const a = end + gap; used += (w / sum) * free; end = i === k - 1 ? Math.max(a, total) : px(used + i * gap); return [origin + a, end - a]; });
};
// lens(n, box, gap = 8, focus, factor = 1.9) -> the grid cells with the focused cell's row and column enlarged and the others shrunk to fit; focus -1 gives the plain grid
const lens = (n, box, gap, focus, factor) => {
  n = Math.max(0, Math.floor(num(n, 0)));
  const b = boxOf(box), g = Math.max(0, num(gap, 8)), cells = [];
  if (!n) return cells;
  const cols = n <= 3 ? n : n === 4 ? 2 : n <= 9 ? 3 : n <= 16 ? 4 : Math.ceil(Math.sqrt(n)), rows = Math.ceil(n / cols);
  const count = (r) => (r === rows - 1 ? n - r * cols : cols); // a short last row has fewer, wider cells
  const fr = isNum(focus) && focus >= 0 && focus < n ? Math.floor(focus / cols) : -1, fc = fr < 0 ? -1 : Math.floor(focus) - fr * cols;
  // the focused track takes `factor` shares; the others share the rest but keep at least half their plain size
  const weights = (k, f) => { const big = f >= 0 && k > 1 ? clamp(num(factor, 1.9), 1, (k + 1) / 2) : 1; return new Array(k).fill((k - big) / (k - 1 || 1)).map((w, i) => (i === f || k === 1 ? big : w)); };
  const ys = tracks(weights(rows, fr), b.y, b.h, g);
  for (let r = 0; r < rows; r++) {
    const k = count(r), xs = tracks(weights(k, fr >= 0 && k === count(fr) ? fc : -1), b.x, b.w, g);
    for (let c = 0; c < k; c++) cells.push({ x: xs[c][0], y: ys[r][0], w: xs[c][1], h: ys[r][1], row: r, col: c, focus: r === fr && c === fc });
  }
  return cells;
};
// grid(n, box, gap = 8) -> cells [{x, y, w, h, row, col}]: 1 to 3 side by side, 4 = 2 x 2, 5-6 = 3 x 2, 7-9 = 3 x 3, 10-12 = 4 x 3, 13-16 = 4 x 4; a short last row widens to fill the row
const grid = (n, box, gap) => lens(n, box, gap, -1);

// ---------------------------------------------------------------- options, depth, the day
// payoff(points, box, opts) -> {expiry, today, profit, loss, zeroY, x(px), y(v), pxAt(x), at(x), breakevens: [{x, px}], yTicks: [{y, v, label}], xTicks: [{x, px, label}]} for points [{px, atExpiry, today}]; opts.pad = 10
const payoff = (points, box, opts) => {
  const o = opts || {}, b = boxOf(box), pts = (points || []).filter((p) => p && isNum(p.px) && isNum(p.atExpiry)).sort((p, q) => p.px - q.px), n = pts.length;
  const hasToday = n > 0 && pts.every((p) => isNum(p.today)), pad = clamp(num(o.pad, 10), 0, b.h / 2);
  let lo = 0, hi = 0;
  for (const p of pts) { lo = Math.min(lo, p.atExpiry, hasToday ? p.today : 0); hi = Math.max(hi, p.atExpiry, hasToday ? p.today : 0); }
  if (hi === lo) { lo -= 1; hi += 1; }
  const p0 = n ? pts[0].px : 0, p1 = n && pts[n - 1].px > p0 ? pts[n - 1].px : p0 + 1;
  const kx = b.w / (p1 - p0), ky = Math.max(1, b.h - 2 * pad) / (hi - lo);
  const x = (px) => b.x + (px - p0) * kx, y = (v) => b.y + pad + (hi - v) * ky, pxAt = (xx) => clamp(p0 + (num(xx, b.x) - b.x) / (kx || 1), p0, p1);
  const zeroY = r1(y(0)), pt = (px, yy) => r1(x(px)) + ' ' + yy;
  const curve = (k) => (n > 1 ? 'M' + pts.map((p) => pt(p.px, r1(y(p[k])))).join('L') : '');
  // where the expiry line crosses zero between two samples, or touches it and changes sign
  const breakevens = [], cuts = new Array(n).fill(null);
  for (let i = 1; i < n; i++) {
    const a = pts[i - 1].atExpiry, c = pts[i].atExpiry;
    if (a * c < 0) cuts[i] = pts[i - 1].px + ((pts[i].px - pts[i - 1].px) * a) / (a - c);
    else if (c === 0 && a !== 0) { let j = i + 1; while (j < n && pts[j].atExpiry === 0) j++; if (j >= n || pts[j].atExpiry * a < 0) breakevens.push({ x: r1(x(pts[i].px)), px: pts[i].px }); }
    if (cuts[i] != null) breakevens.push({ x: r1(x(cuts[i])), px: +cuts[i].toFixed(4) });
  }
  breakevens.sort((p, q) => p.px - q.px);
  // closed area between the expiry line and zero on one side: +1 profit (above), -1 loss (below)
  const side = (s) => {
    const d = []; let any = false;
    for (let i = 0; i < n; i++) { const v = pts[i].atExpiry * s; if (cuts[i] != null) d.push(pt(cuts[i], zeroY)); if (v > 0) any = true; d.push(pt(pts[i].px, v > 0 ? r1(y(pts[i].atExpiry)) : zeroY)); }
    return any && n > 1 ? 'M' + pt(p0, zeroY) + 'L' + d.join('L') + 'L' + pt(p1, zeroY) + 'Z' : '';
  };
  // the values under a pointer x, interpolated between the samples (for a hover read-out)
  const at = (xx) => {
    const px = pxAt(xx); let i = 1;
    if (!n) return { px, atExpiry: 0, today: 0, x: r1(x(px)), yExpiry: zeroY, yToday: zeroY };
    while (i < n - 1 && pts[i].px < px) i++;
    const a = pts[Math.min(i, n) - 1], c = pts[Math.min(i, n - 1)], t = c.px > a.px ? (px - a.px) / (c.px - a.px) : 0, e = a.atExpiry + (c.atExpiry - a.atExpiry) * t, td = hasToday ? a.today + (c.today - a.today) * t : e;
    return { px, atExpiry: e, today: td, x: r1(x(px)), yExpiry: r1(y(e)), yToday: r1(y(td)) };
  };
  const ty = pxTicks(hi - (b.h - 6 - pad) / ky, hi - (6 - pad) / ky, ky, num(o.ticksY, 4), 24), tx = pxTicks(p0 + 12 / (kx || 1), p1 - 12 / (kx || 1), kx, num(o.ticksX, 5), 56);
  return { expiry: curve('atExpiry'), today: hasToday ? curve('today') : '', profit: side(1), loss: side(-1), zeroY, x, y, pxAt, at, breakevens,
    yTicks: ty.ticks.map((v) => ({ y: r1(y(v)), v, label: signed(v, decimals(ty.step)) })), xTicks: n ? tx.ticks.map((px) => ({ x: r1(x(px)), px, label: fmt(px, decimals(tx.step)) })) : [] };
};
// depth(book, opts) -> {bids: [{px, size, cum, w, mm}], asks, spread, mid, maxCum} from {bids, asks}: best price first, cum the running size, w 0..1 by opts.by 'cum' (default) or 'size'
const depth = (book, opts) => {
  const bySize = !!opts && opts.by === 'size';
  let maxCum = 0, maxSize = 0;
  const side = (rows, dir) => { let cum = 0; return (rows || []).filter((r) => r && isNum(r.px)).sort((a, b) => dir * (a.px - b.px)).map((r) => { const size = Math.max(0, num(r.size, 0)); cum += size; maxCum = Math.max(maxCum, cum); maxSize = Math.max(maxSize, size); return { ...r, size, cum, w: 0, mm: r.mm == null ? '' : r.mm }; }); };
  const bids = side(book && book.bids, -1), asks = side(book && book.asks, 1), bb = bids.length ? bids[0].px : null, ba = asks.length ? asks[0].px : null;
  for (const r of bids.concat(asks)) r.w = Math.round((bySize ? (maxSize ? r.size / maxSize : 0) : maxCum ? r.cum / maxCum : 0) * 1000) / 1000;
  return { bids, asks, spread: bb != null && ba != null ? +(ba - bb).toFixed(6) + 0 : 0, mid: bb != null && ba != null ? +((ba + bb) / 2).toFixed(6) : num(bb, num(ba, 0)), maxCum };
};
// dayAxis(box, hours) -> {x(minute), minuteAt(x), bands: [{x, w, key}], ticks: [{x, label, align}]}: the 24-hour replay timeline, left to right from 8:00 PM the evening before to 8:00 PM; hours is [{key, from, to}] or KD.HOURS
const HOURS = [{ key: 'early', from: 1200, to: 1260 }, { key: 'overnight', from: 1260, to: 240 }, { key: 'pre', from: 240, to: 570 }, { key: 'regular', from: 570, to: 960 }, { key: 'after', from: 960, to: 1200 }];
const dayAxis = (box, hours, opts) => {
  const b = boxOf(box), k = b.w / 1440, bands = [], ticks = [], T = opts && opts.time, d0 = num(opts && opts.day, 0);
  const list = Array.isArray(hours) ? hours : hours && Array.isArray(hours.order) ? hours.order.map((key) => hours[key]) : [];
  for (const h of list.length ? list : HOURS) {
    const from = num(h && h.from, num(h && h.start, NaN)), to = num(h && h.to, num(h && h.end, NaN));
    if (!isNum(from + to)) continue;
    const t0 = tday(from), t1 = tday(to) > t0 ? tday(to) : 1440, last = bands[bands.length - 1], xa = r1(b.x + t0 * k), xb = r1(b.x + t1 * k);
    if (last && last.key === h.key && Math.abs(last.x + last.w - xa) < 0.11) last.w = r1(xb - last.x); else bands.push({ x: xa, w: r1(xb - xa), key: h.key == null ? '' : h.key });
  }
  const hrs = [1, 2, 4, 6, 12].find((h) => (h * b.w) / 24 >= 60) || 24; // hour labels at least 60 px apart
  const [l0, m0] = T ? T.toZ(d0 - 1, 1200) : [d0 - 1, 1200], off = T ? (60 - (m0 % 60)) % 60 : 0;
  let prev = l0;
  for (let t = off; t <= 1440; t += hrs * 60) {
    let lab = T ? T.tick(d0 - 1, 1200 + t) : clock(t + 1200);
    if (T && !T.ny) { const ld = T.toZ(d0 - 1, 1200 + t)[0]; if (ld !== prev) { lab = T.wd(ld) + ' ' + lab; prev = ld; } }
    ticks.push({ x: r1(b.x + t * k), label: lab, align: t === 0 ? 'start' : t === 1440 ? 'end' : 'middle' });
  }
  return { x: (minute) => b.x + tday(minute) * k, minuteAt: (px) => (Math.round(clamp((num(px, b.x) - b.x) / (k || 1), 0, 1439)) + 1200) % 1440, bands, ticks };
};

return { frame, mini, levels, zone, cross, readout, profile, countdown, barEnd, timeAt, indexAtTime, spark, grid, lens, payoff, depth, range, dayAxis, spread, nice, snap, fmt };
})();
/* KEEL-CHART-KIT:END */
