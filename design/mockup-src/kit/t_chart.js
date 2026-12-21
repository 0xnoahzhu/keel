// node kit/t_chart.js : checks kit/keel-chart.js (KC, the chart-geometry kit) with synthetic bars, and with the
// data kit's own bars, depth, payoff and volume profile when kit/keel-data.js exists. Prints "all passed (N checks)".
const fs = require('fs'), path = require('path');
const file = path.join(__dirname, 'keel-chart.js'), src = fs.readFileSync(file, 'utf8');
const KC = new Function(src + '; return KC;')();
let count = 0; const fails = [];
const ok = (cond, msg) => { count++; if (!cond && fails.length < 60) fails.push(msg); return !!cond; };
const near = (a, b, tol, msg) => ok(Math.abs(a - b) <= tol, `${msg}: got ${a}, want ${b} (tolerance ${tol})`);
const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);
// every number finite, no undefined anywhere, no "NaN" inside a string; one check per call
const bad = (v, where, out, seen) => {
  const t = typeof v;
  if (v === null || t === 'boolean' || t === 'function') return out;
  if (t === 'number') { if (!Number.isFinite(v)) out.push(where + ' = ' + v); return out; }
  if (t === 'undefined') { out.push(where + ' is undefined'); return out; }
  if (t === 'string') { if (/NaN|undefined|Infinity|null/.test(v)) out.push(where + ' = "' + v.slice(0, 50) + '"'); return out; }
  if (seen.has(v)) return out; seen.add(v);
  if (Array.isArray(v)) v.forEach((q, i) => bad(q, where + '[' + i + ']', out, seen)); else for (const k of Object.keys(v)) bad(v[k], where + '.' + k, out, seen);
  return out;
};
const finite = (v, where) => { const b = bad(v, where, [], new Set()); return ok(!b.length, 'not finite: ' + b.slice(0, 4).join('; ')); };
const rects = (d) => [...d.matchAll(/M(-?[\d.]+) (-?[\d.]+)h(-?[\d.]+)V(-?[\d.]+)h(-?[\d.]+)z/g)].map((m) => ({ x: +m[1], y: +m[2], w: +m[3], yb: +m[4], back: +m[5] }));
const vlines = (d) => [...d.matchAll(/M(-?[\d.]+) (-?[\d.]+)V(-?[\d.]+)/g)].map((m) => ({ x: +m[1], y0: +m[2], y1: +m[3] }));
const points = (d) => [...d.matchAll(/[ML](-?[\d.]+) (-?[\d.]+)/g)].map((m) => ({ x: +m[1], y: +m[2] }));

// ---------------------------------------------------------------- deterministic bars in the KD.bars shape
const hs = (a, b) => { let x = Math.imul(a | 0, 0x9E3779B1) ^ Math.imul((b | 0) + 0x632BE5AB, 0x85EBCA6B); x ^= x >>> 15; x = Math.imul(x, 0x2C1B3C6D); x ^= x >>> 12; x = Math.imul(x, 0x297A2D39); x ^= x >>> 15; return (x >>> 0) / 4294967296; };
const MON = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ');
const dateOf = (d) => new Date(Date.UTC(2026, 11, 4 + d));
const isTD = (d) => { const w = dateOf(d).getUTCDay(); return w > 0 && w < 6; };
const dayShort = (d) => { const x = dateOf(d); return MON[x.getUTCMonth()] + ' ' + x.getUTCDate(); };
const hm = (m) => { const h = Math.floor(m / 60); return (h % 12 || 12) + ':' + String(m % 60).padStart(2, '0') + (h < 12 ? ' AM' : ' PM'); };
const sessionOf = (m) => (m >= 1200 && m < 1260 ? 'early' : m >= 1260 || m < 240 ? 'overnight' : m < 570 ? 'pre' : m < 960 ? 'regular' : 'after');
const IVLEN = { '1m': 1, '5m': 5, '15m': 15, '30m': 30, '1h': 60, '4h': 240 };
const synth = (opt) => {
  const o = Object.assign({ n: 200, iv: '5m', base: 180, seed: 1, ext: true, wrap: false, vola: 1, endDay: 0, endMinute: 832 }, opt || {});
  const len = IVLEN[o.iv];
  let slots = [];
  if (len) {
    // Bars restart at every session boundary, as KD.bars makes them (a 1h bar runs 9:30 to 10:30, the last bar of a session can be short).
    // `day` is the calendar day, so the evening session belongs to the day it starts on (KD); with wrap: true the evening before
    // belongs to the trading day instead, and the minutes wrap inside a day.
    const segs = (d) => {
      const td = isTD(d), g = [];
      if (o.wrap) { if (td && o.ext) g.push([1200, 1260, 'early'], [1260, 1440, 'overnight'], [0, 240, 'overnight'], [240, 570, 'pre']); if (td) g.push([570, 960, 'regular']); if (td && o.ext) g.push([960, 1200, 'after']); }
      else { if (td && o.ext) g.push([0, 240, 'overnight'], [240, 570, 'pre']); if (td) g.push([570, 960, 'regular']); if (td && o.ext) g.push([960, 1200, 'after']); if (o.ext && isTD(d + 1)) g.push([1200, 1260, 'early'], [1260, 1440, 'overnight']); }
      return g;
    };
    const order = (m) => (o.wrap ? (m + 240) % 1440 : m);
    for (let d = o.endDay, guard = 0; slots.length < o.n && guard < 4000; d--, guard++) {
      const day = [];
      for (const [s0, s1, name] of segs(d)) for (let m = s0; m < s1; m += len) if (d < o.endDay || order(m) <= order(o.endMinute)) day.push({ day: d, minute: m, session: name, label: hm(m), k: Math.min(len, s1 - m) });
      slots = day.concat(slots);
    }
    slots = slots.slice(-o.n);
  } else {
    let d = o.endDay;
    while (slots.length < o.n) {
      const x = dateOf(d);
      const first = o.iv === '1D' || (o.iv === '1W' ? x.getUTCDay() === 1 : x.getUTCDate() <= 3 && (x.getUTCDate() === 1 || x.getUTCDay() === 1));
      if (isTD(d) && first) slots.push({ day: d, minute: 570, session: 'regular', label: o.iv === '1M' ? MON[x.getUTCMonth()] + ' ' + x.getUTCFullYear() : dayShort(d), k: o.iv === '1D' ? 390 : o.iv === '1W' ? 1950 : 8190 });
      d--;
    }
    slots.reverse();
  }
  const dp = o.base < 2 ? 4 : 2, rd = (v) => +v.toFixed(dp);
  let p = o.base;
  return slots.map((s, i) => {
    const quiet = s.session === 'regular' ? 1 : 0.4, sc = 0.0022 * o.vola * Math.sqrt(s.k / 5) * quiet;
    const op = i && slots[i - 1].day !== s.day ? p * (1 + (hs(o.seed + 3, i) - 0.5) * 0.006 * o.vola) : p;
    p = op * (1 + (hs(o.seed, i) - 0.5 + 0.06 * Math.sin(i / 23 + o.seed)) * sc * 2);
    const hi = Math.max(op, p) * (1 + hs(o.seed + 1, i) * sc * 0.8), lw = Math.min(op, p) * (1 - hs(o.seed + 2, i) * sc * 0.8);
    const m = s.minute, u = s.session === 'regular' ? 1 + 1.6 * Math.exp(-(m - 570) / 28) + 1.1 * Math.exp(-(960 - m) / 22) : 0.14;
    const bar = { t: i, day: s.day, minute: s.minute, o: rd(op), h: rd(hi), l: rd(lw), c: rd(p), v: Math.round(4200 * s.k * u * (0.6 + 0.8 * hs(o.seed + 4, i))), session: s.session, label: s.label };
    bar.h = Math.max(bar.h, bar.o, bar.c); bar.l = Math.min(bar.l, bar.o, bar.c); p = bar.c;
    return bar;
  });
};
const flat = (n, price) => synth({ n }).map((b) => ({ ...b, o: price, h: price, l: price, c: price }));
const spike = (n) => synth({ n }).map((b, i) => (i === Math.floor(n / 2) ? { ...b, h: b.h * 3.2 } : b));

// ---------------------------------------------------------------- the source file
{
  const body = src.trim();
  ok(Buffer.byteLength(src) <= 34 * 1024, 'keel-chart.js is ' + Buffer.byteLength(src) + ' bytes, over 34 KB');
  ok(body.startsWith('/* KEEL-CHART-KIT:BEGIN v1 */') && body.endsWith('/* KEEL-CHART-KIT:END */'), 'marker comments missing');
  const inner = body.replace('/* KEEL-CHART-KIT:BEGIN v1 */', '').replace('/* KEEL-CHART-KIT:END */', '').trim();
  ok(/^const KC = \(\(\) => \{/.test(inner) && /\}\)\(\);$/.test(inner), 'the file must be one statement: const KC = (() => { ... })();');
  const code = src.replace(/\/\/.*$/gm, '').replace(/\/\*[\s\S]*?\*\//g, '');
  // exactly one top-level statement: outside every bracket there is one semicolon, the last character
  let depth = 0, tops = 0; for (const ch of code.replace(/'(?:[^'\\\n]|\\.)*'/g, "''")) { if ('([{'.includes(ch)) depth++; else if (')]}'.includes(ch)) depth--; else if (ch === ';' && depth === 0) tops++; }
  ok(depth === 0 && tops === 1 && /;\s*$/.test(code), `the file must be exactly one top-level statement (found ${tops}, bracket depth ${depth})`);
  for (const word of ['Math.random', 'Date.now', 'new Date', 'require(', 'import ', 'document', 'window', 'KD.', 'KU.', 'console.']) ok(!code.includes(word), 'source uses ' + word);
  ok(!/[^\x00-\x7F]/.test(src), 'source should be plain ASCII (escapes for the minus sign and the dash)');
  const API = ['frame', 'mini', 'levels', 'zone', 'cross', 'readout', 'profile', 'countdown', 'timeAt', 'indexAtTime', 'spark', 'grid', 'lens', 'payoff', 'depth', 'range', 'dayAxis', 'spread', 'nice', 'snap', 'fmt'];
  ok(JSON.stringify(Object.keys(KC).sort()) === JSON.stringify(API.slice().sort()), 'public API is ' + Object.keys(KC).join(', '));
  for (const name of API) { ok(typeof KC[name] === 'function', 'KC.' + name + ' is not a function'); ok(new RegExp('^// ' + name + '\\(', 'm').test(src), 'no comment line for KC.' + name); }
}

// ---------------------------------------------------------------- nice, snap, fmt, range
{
  ok(KC.fmt(1234.5) === '1,234.50' && KC.fmt(-1234.5) === '\u22121,234.50' && KC.fmt(1234567.891, 0) === '1,234,568' && KC.fmt(0.5, 4) === '0.5000', 'fmt basics');
  ok(KC.fmt(-0.001) === '0.00' && KC.fmt(0) === '0.00' && KC.fmt(999.999) === '1,000.00' && KC.fmt(-1e6, 1) === '\u22121,000,000.0', 'fmt rounding and sign');
  ok(KC.fmt(NaN) === '\u2014' && KC.fmt(undefined) === '\u2014' && KC.fmt(Infinity) === '\u2014' && KC.fmt(null) === '\u2014', 'fmt of a missing number is a dash');
  ok(KC.fmt(6842.1) === '6,842.10' && KC.fmt(12, 0) === '12' && KC.fmt(123456789.125, 3) === '123,456,789.125', 'fmt separators');
  ok(KC.snap(184.3749, 0.01) === 184.37 && KC.snap(184.375, 0.01) === 184.38 && KC.snap(184.37, 0.25) === 184.25 && KC.snap(184.38, 0.05) === 184.4 && KC.snap(1.005, 0.01) === 1.01, 'snap to tick');
  ok(KC.snap(6842.13, 0.25) === 6842.25 && KC.snap(0.52349, 0.0001) === 0.5235 && KC.snap(101, 5) === 100 && KC.snap(-0.004, 0.01) === 0 && Object.is(KC.snap(-0.004, 0.01), 0), 'snap edge cases');
  ok(KC.snap(184.37) === 184.37 && KC.snap(184.37, 0) === 184.37 && Number.isNaN(KC.snap(NaN, 0.01)), 'snap with a missing tick');
  ok(KC.range(10, 20, 15) === 0.5 && KC.range(10, 20, 5) === 0 && KC.range(10, 20, 25) === 1 && KC.range(5, 5, 5) === 0.5 && KC.range(10, 20, 12.5) === 0.25, 'range position');
  finite([KC.range(0, 0, 1), KC.range(NaN, 1, 1), KC.range(1, 2, NaN)], 'range');
  const mant = (s) => { const m = s / 10 ** Math.floor(Math.log10(s) + 1e-9); return [1, 2, 2.5, 5].some((q) => Math.abs(m - q) < 1e-6); };
  for (const [a, b, k] of [[0, 10, 6], [183.2, 186.9, 6], [0.48, 0.53, 5], [6790, 6870, 6], [-250, 430, 4], [24.1, 24.3, 8], [0, 1, 1], [0, 1e9, 7], [1e-6, 3e-6, 4], [5, 5, 6], [10, 0, 6]]) {
    const r = KC.nice(a, b, k), lo = Math.min(a, b), hi = Math.max(a, b);
    ok(mant(r.step), `nice(${a}, ${b}).step ${r.step} is not 1, 2, 2.5 or 5 times a power of ten`);
    ok(r.ticks.every((t) => t >= lo - r.step * 1e-6 && t <= hi + r.step * 1e-6), `nice(${a}, ${b}) ticks leave the range`);
    ok(r.ticks.every((t, i) => !i || Math.abs(t - r.ticks[i - 1] - r.step) < r.step * 1e-6), `nice(${a}, ${b}) ticks are not evenly one step apart`);
    ok(r.ticks.every((t) => Math.abs(t / r.step - Math.round(t / r.step)) < 1e-6), `nice(${a}, ${b}) ticks are not multiples of the step`);
    if (hi > lo) ok(r.ticks.length >= Math.max(1, Math.floor(k * 0.6)) && r.ticks.length <= Math.ceil(k * 1.5) + 1, `nice(${a}, ${b}, ${k}) gave ${r.ticks.length} ticks, not about ${k}`);
    finite(r, 'nice');
  }
  ok(JSON.stringify(KC.nice(0, 10).ticks) === '[0,2,4,6,8,10]' && JSON.stringify(KC.nice(0, 1, 4).ticks) === '[0,0.25,0.5,0.75,1]' && JSON.stringify(KC.nice(0.1, 0.3, 4).ticks) === '[0.1,0.15,0.2,0.25,0.3]', 'nice ticks carry no floating point dust');
}

// ---------------------------------------------------------------- spread
{
  const gaps = (a) => a.slice().sort((x, y) => x - y).map((v, i, s) => (i ? v - s[i - 1] : Infinity));
  const r = KC.spread([{ pos: 10 }, { pos: 11 }, { pos: 12 }], 20);
  ok(r.length === 3 && Math.abs(r[0] + 9) < 1e-9 && Math.abs(r[1] - 11) < 1e-9 && Math.abs(r[2] - 31) < 1e-9, 'spread centres a cluster on its mean: ' + r);
  ok(JSON.stringify(KC.spread([{ pos: 100 }, { pos: 10 }, { pos: 50 }], 20)) === '[100,10,50]', 'spread leaves marks alone when they already have room');
  const u = KC.spread([{ pos: 50 }, { pos: 10 }, { pos: 12 }], 20);
  ok(u[1] < u[2] && u[2] < u[0] && Math.abs(u[2] - u[1] - 20) < 1e-9 && Math.abs(u[0] - 50) < 1e-9, 'spread answers in the order of the input: ' + u);
  ok(JSON.stringify(KC.spread([], 10)) === '[]' && JSON.stringify(KC.spread([{ pos: 7 }], 10)) === '[7]' && JSON.stringify(KC.spread([5, 5], 10, 0, 100)) === '[0,10]', 'spread of 0, 1 and plain-number marks');
  const b = KC.spread([{ pos: 2 }, { pos: 3 }, { pos: 96 }, { pos: 99 }], 10, 0, 100);
  ok(Math.min(...b) >= -1e-9 && Math.max(...b) <= 100 + 1e-9 && gaps(b).every((g) => g >= 10 - 1e-9), 'spread keeps the bounds and the gap: ' + b);
  const c = KC.spread([{ pos: 2 }, { pos: 3 }], 10, { lo: 0, hi: 100 });
  ok(Math.abs(c[0]) < 1e-9 && Math.abs(c[1] - 10) < 1e-9, 'spread accepts {lo, hi} as the third argument');
  const t = KC.spread([{ pos: 1 }, { pos: 2 }, { pos: 3 }, { pos: 4 }], 20, 0, 30);
  ok(Math.min(...t) >= -1e-9 && Math.max(...t) <= 30 + 1e-9 && gaps(t).slice(1).every((g) => Math.abs(g - 10) < 1e-9), 'with no room for everyone spread shares what there is: ' + t);
  // random cases: gap, bounds, order, and "as close as possible" against a slow reference (projected descent on the sorted problem)
  for (let k = 0; k < 60; k++) {
    const m = 2 + Math.floor(hs(k, 1) * 7), gap = 6 + Math.floor(hs(k, 2) * 20), lo = 0, hi = 60 + m * gap + hs(k, 3) * 200;
    const marks = Array.from({ length: m }, (_, i) => ({ pos: lo + hs(k, 10 + i) * hi * (k % 3 ? 1 : 0.3) }));
    const out = KC.spread(marks, gap, k % 2 ? lo : undefined, k % 2 ? hi : undefined);
    ok(gaps(out).every((g) => g >= gap - 1e-9), `spread case ${k}: gap below ${gap}`);
    if (k % 2) ok(Math.min(...out) >= lo - 1e-9 && Math.max(...out) <= hi + 1e-9, `spread case ${k}: out of bounds`);
    const ord = marks.map((_, i) => i).sort((a, c2) => marks[a].pos - marks[c2].pos);
    ok(ord.every((i, j) => !j || out[i] > out[ord[j - 1]]), `spread case ${k}: order changed`);
    const cost = (a) => a.reduce((s, v, i) => s + (v - marks[i].pos) ** 2, 0);
    // reference: Dykstra-like sweeps cannot beat the optimum; also perturbing any feasible direction must not lower the cost
    let better = false;
    for (let j = 0; j < m && !better; j++) for (const d of [-0.5, 0.5]) {
      const tr = out.slice(); tr[j] += d;
      const feas = gaps(tr).every((g) => g >= gap - 1e-9) && (!(k % 2) || (Math.min(...tr) >= lo && Math.max(...tr) <= hi)) && ord.every((i, q) => !q || tr[i] > tr[ord[q - 1]]);
      if (feas && cost(tr) < cost(out) - 1e-6) better = true;
    }
    // moving a whole touching block is the other way to improve; check blocks of consecutive marks too
    for (let a = 0; a < m && !better; a++) for (let z = a; z < m && !better; z++) for (const d of [-0.5, 0.5]) {
      const tr = out.slice(); for (let q = a; q <= z; q++) tr[ord[q]] += d;
      const feas = gaps(tr).every((g) => g >= gap - 1e-9) && (!(k % 2) || (Math.min(...tr) >= lo && Math.max(...tr) <= hi));
      if (feas && cost(tr) < cost(out) - 1e-6) better = true;
    }
    ok(!better, `spread case ${k}: a closer placement exists`);
  }
  finite(KC.spread([{ pos: NaN }, {}, { pos: 5 }], 10, 0, 100), 'spread with broken marks');
}

// ---------------------------------------------------------------- frame: the invariants, over many shapes of data
const checkFrame = (name, bars, box, opts) => {
  const o = opts || {}, f = KC.frame(bars, box, o), tag = 'frame ' + name;
  finite(f, tag);
  if (box.w < 1 || box.h < 1) return f; // a box with no room: finite numbers are all that can be asked
  const P = f.plot, pbot = P.y + P.h, right = P.x + P.w, lineMode = o.mode === 'line';
  const maxBarW = o.maxBarW || 14, gapR = o.gapRight == null ? 2 : o.gapRight, minStep = o.minStep == null ? 2 : o.minStep;
  const padT = o.padTop == null ? 16 : o.padTop, padB = o.padBottom == null ? 8 : o.padBottom;
  // layout: the plot and the volume strip tile the box
  ok(P.x === box.x && P.y === box.y && Math.abs(P.w - (box.w - (o.axisW || 0))) < 1e-9, tag + ': plot does not start at the box or has the wrong width');
  if (o.volume === false) ok(f.vol === null && Math.abs(P.h - box.h) < 1e-9, tag + ': volume off must give vol null and a full-height plot');
  else { ok(f.vol && Math.abs(f.vol.y - pbot) < 1e-9 && Math.abs(f.vol.y + f.vol.h - (box.y + box.h)) < 1e-9 && f.vol.x === P.x && f.vol.w === P.w, tag + ': the volume strip must sit under the plot and end at the box'); near(f.vol.h, Math.round(box.h * (o.volFrac == null ? 0.18 : o.volFrac)), 1e-9, tag + ': volume strip height'); }
  // visible range
  const N = bars.length, wantTo = N ? clamp(o.to == null ? N - 1 : o.to, 0, N - 1) : -1;
  ok(f.to === wantTo && f.n === f.to - f.from + 1 && f.from >= (N ? clamp(o.from || 0, 0, wantTo) : 0), tag + `: range n ${f.n} from ${f.from} to ${f.to}`);
  if (!N) { ok(f.n === 0 && f.from === 0 && f.to === -1, tag + ': empty frame range'); ok(Object.values(f.paths).every((v) => v === '' || (typeof v === 'object' && Object.values(v).every((q) => q === ''))), tag + ': paths must be empty for 0 bars'); ok(f.indexAt(P.x + 5) === -1 && f.hi.i === -1 && f.lo.i === -1 && f.last.i === -1 && !f.xTicks.length && !f.bands.length && !f.seps.length, tag + ': empty frame read-outs'); }
  near(f.step, P.w / Math.max(f.n + gapR, 1), 1e-9, tag + ': step');
  ok(f.barW === clamp(f.step * 0.68, 1, maxBarW), tag + `: barW ${f.barW} is not clamp(step * 0.68, 1, ${maxBarW})`);
  if (f.n > 1 && minStep > 0) ok(f.step >= minStep - 1e-9, tag + `: step ${f.step} under minStep`);
  if (f.from > (o.from || 0)) ok(minStep > 0 && P.w / (f.n + 1 + gapR) < minStep, tag + ': bars were dropped although one more would fit');
  // scales and their inverses
  for (const yy of [P.y, P.y + 0.37, P.y + P.h / 3, pbot, pbot + 40, P.y - 25]) near(f.y(f.priceAt(yy)), yy, 0.01, tag + ': y(priceAt(y))');
  for (const p of [f.min, f.max, (f.min + f.max) / 2]) near(f.priceAt(f.y(p)), p, Math.abs(f.max) * 1e-9 + 1e-9, tag + ': priceAt(y(p))');
  ok(f.max > f.min && f.y(f.max) < f.y(f.min), tag + ': price scale is not increasing upwards');
  if (P.h > padT + padB + 2) { near(f.y(f.max), P.y + padT, 1e-6, tag + ': max must sit padTop below the top'); near(f.y(f.min), pbot - padB, 1e-6, tag + ': min must sit padBottom above the bottom'); }
  if (f.n) {
    near(f.x(f.from), P.x + f.step / 2, 1e-9, tag + ': first bar centre'); near(f.x(f.to) + (gapR + 0.5) * f.step, right, 1e-6, tag + ': last bar must leave gapRight');
    let good = true; for (let i = f.from; i <= f.to; i++) if (f.indexAt(f.x(i)) !== i || f.indexAt(f.x(i) - f.step * 0.49) !== i || f.indexAt(f.x(i) + f.step * 0.49) !== i) good = false;
    ok(good, tag + ': indexAt(x(i)) must be i across the whole slot');
    ok(f.indexAt(P.x - 1e6) === f.from && f.indexAt(right + 1e6) === f.to, tag + ': indexAt must clamp to the visible bars');
    // price range: lows and highs plus include (and prevClose in line mode), padded by 4 %
    let lo = Infinity, hi = -Infinity, hiI = -1, loI = -1, vmax = 0, ups = 0;
    for (let i = f.from; i <= f.to; i++) { const q = bars[i]; if (q.h > hi) { hi = q.h; hiI = i; } if (q.l < lo) { lo = q.l; loI = i; } vmax = Math.max(vmax, q.v); if (q.c >= q.o) ups++; }
    let pmin = lo, pmax = hi; for (const p of (o.include || []).concat(lineMode && o.prevClose != null ? [o.prevClose] : [])) { pmin = Math.min(pmin, p); pmax = Math.max(pmax, p); }
    if (pmax > pmin) { near(f.max, pmax + (pmax - pmin) * 0.04, 1e-9 * pmax, tag + ': max is not the high plus 4 %'); near(f.min, pmin - (pmax - pmin) * 0.04, 1e-9 * pmax, tag + ': min is not the low minus 4 %'); }
    else ok(f.min < pmin && f.max > pmax, tag + ': flat prices need a window around them');
    for (const p of o.include || []) ok(f.y(p) >= P.y - 1e-6 && f.y(p) <= pbot + 1e-6, tag + ': an include price is outside the plot');
    ok(f.hi.i === hiI && f.hi.price === hi && f.lo.i === loI && f.lo.price === lo, tag + ': hi / lo are not the highest high and lowest low');
    near(f.hi.x, f.x(hiI), 0.06, tag + ': hi.x'); near(f.hi.y, f.y(hi), 0.06, tag + ': hi.y'); near(f.lo.y, f.y(lo), 0.06, tag + ': lo.y');
    ok(f.hi.label === KC.fmt(hi, o.dp == null ? 2 : o.dp) && /^[lr]$/.test(f.hi.side) && /^[lr]$/.test(f.lo.side), tag + ': hi label / side');
    if (P.w > 200) for (const m of [f.hi, f.lo]) ok(m.side === 'r' ? m.x + 14 + m.label.length * 6 <= right : m.x - 14 - m.label.length * 6 >= P.x, tag + ': the ' + m.label + ' mark label does not fit on side ' + m.side);
    const lb = bars[f.to];
    ok(f.last.i === f.to && f.last.price === lb.c && f.last.label === KC.fmt(lb.c, o.dp == null ? 2 : o.dp) && f.last.up === (lb.c >= (o.prevClose != null ? o.prevClose : lb.o)), tag + ': last (up is against opts.prevClose, else against the last open)');
    near(f.last.x, f.x(f.to), 0.06, tag + ': last.x'); near(f.last.y, f.y(lb.c), 0.06, tag + ': last.y');
    // candles
    const ub = rects(f.paths.upBody), db = rects(f.paths.downBody), uw = vlines(f.paths.upWick), dw = vlines(f.paths.downWick);
    if (lineMode) ok(!ub.length && !db.length && !uw.length && !dw.length && f.paths.upBody === '', tag + ': line mode must not build candles');
    else {
      ok(ub.length === ups && db.length === f.n - ups, tag + `: ${ub.length} up + ${db.length} down bodies for ${f.n} bars (${ups} up)`);
      ok(f.paths.upBody.replace(/M-?[\d.]+ -?[\d.]+h-?[\d.]+V-?[\d.]+h-?[\d.]+z/g, '') === '' && f.paths.downBody.replace(/M-?[\d.]+ -?[\d.]+h-?[\d.]+V-?[\d.]+h-?[\d.]+z/g, '') === '', tag + ': bodies must be closed rect subpaths only');
      ok(f.paths.upWick.replace(/M-?[\d.]+ -?[\d.]+V-?[\d.]+/g, '') === '' && f.paths.downWick.replace(/M-?[\d.]+ -?[\d.]+V-?[\d.]+/g, '') === '', tag + ': wicks must be line subpaths only');
      let iu = 0, id = 0, wu = 0, wd = 0, e = '';
      for (let i = f.from; i <= f.to && !e; i++) {
        const q = bars[i], up = q.c >= q.o, r = up ? ub[iu++] : db[id++], cx = f.x(i);
        if (Math.abs(r.w - f.barW) > 0.051 || Math.abs(r.w + r.back) > 1e-9) e = `bar ${i}: body width ${r.w} is not barW ${f.barW}`;
        else if (Math.abs(r.x + r.w / 2 - cx) > 0.11) e = `bar ${i}: body centre ${r.x + r.w / 2} is not x(i) ${cx}`;
        else if (r.yb - r.y < 1 - 1e-9) e = `bar ${i}: body only ${r.yb - r.y} px high`;
        else if (Math.abs(r.y - f.y(Math.max(q.o, q.c))) > 0.56 || Math.abs(r.yb - f.y(Math.min(q.o, q.c))) > 0.56) e = `bar ${i}: body ${r.y}..${r.yb} is not at open/close ${f.y(Math.max(q.o, q.c))}..${f.y(Math.min(q.o, q.c))}`;
        else if (r.y < P.y - 0.06 || r.yb > pbot + 0.06) e = `bar ${i}: body leaves the plot`;
        const ws = up ? uw : dw; let k = up ? wu : wd; const mine = [];
        while (k < ws.length && Math.abs(ws[k].x - cx) < 0.06 && mine.length < 2) mine.push(ws[k++]);
        if (up) wu = k; else wd = k;
        for (const w of mine) {
          if (w.y1 <= w.y0) e = e || `bar ${i}: empty wick`;
          if (w.y0 < f.y(q.h) - 0.06 || w.y1 > f.y(q.l) + 0.06) e = e || `bar ${i}: wick ${w.y0}..${w.y1} leaves high..low`;
          if (w.y0 < r.yb - 1e-9 && w.y1 > r.y + 1e-9) e = e || `bar ${i}: wick runs through the body`;
        }
        const needTop = r.y - f.y(q.h) > 0.11, needBot = f.y(q.l) - r.yb > 0.11;
        if (needTop && !mine.some((w) => Math.abs(w.y0 - f.y(q.h)) < 0.06 && Math.abs(w.y1 - r.y) < 1e-9)) e = e || `bar ${i}: upper wick missing or not joined to the body`;
        if (needBot && !mine.some((w) => Math.abs(w.y1 - f.y(q.l)) < 0.06 && Math.abs(w.y0 - r.yb) < 1e-9)) e = e || `bar ${i}: lower wick missing or not joined to the body`;
      }
      ok(!e, tag + ': ' + e); ok(wu === uw.length && wd === dw.length, tag + ': stray wick subpaths');
    }
    // volume: inside its strip, never over the prices, tallest bar fills the strip
    const vr = rects(f.paths.volUp).concat(rects(f.paths.volDown));
    if (f.vol && vmax > 0 && f.vol.h > 0) {
      ok(vr.length === bars.slice(f.from, f.to + 1).filter((q) => q.v > 0).length, tag + ': one volume bar per bar with volume');
      ok(vr.every((r) => r.y >= f.vol.y - 0.06 && Math.abs(r.yb - (f.vol.y + f.vol.h)) < 0.06 && r.yb - r.y >= 0.94 && Math.abs(r.w - f.barW) < 0.051), tag + ': a volume bar leaves the strip');
      near(Math.min(...vr.map((r) => r.y)), f.vol.y, f.vol.h < 1 ? 1 : 0.06, tag + ': the tallest volume bar must fill the strip');
      ok(vr.every((r) => r.y >= pbot - 0.06), tag + ': volume drawn over the price plot');
    } else ok(!vr.length, tag + ': volume bars without a strip');
    // line and area
    const lp = points(f.paths.line);
    if (f.n > 1) { ok(lp.length === f.n && Math.abs(lp[0].x - f.x(f.from)) < 0.06 && Math.abs(lp[f.n - 1].x - f.x(f.to)) < 0.06 && Math.abs(lp[f.n - 1].y - f.y(lb.c)) < 0.06, tag + ': close line'); ok(lp.every((p, i) => !i || p.x > lp[i - 1].x), tag + ': close line x must increase'); }
    ok(f.paths.area.startsWith(f.paths.line) && /[Zz]$/.test(f.paths.area), tag + ': area must be the line closed down to the plot bottom');
    if (f.n > 1) ok(points(f.paths.area).slice(-2).every((p) => Math.abs(p.y - pbot) < 0.06), tag + ': area must close on the plot bottom');
    // moving averages
    for (const per of o.ma || []) {
      const d = f.paths.ma[per], i0 = Math.max(f.from, per - 1), pts = points(d || '');
      ok(typeof d === 'string' && f.paths.ma[String(per)] === d, tag + ': ma path missing for ' + per);
      if (i0 >= f.to) { ok(d === '', tag + `: ma ${per} has no full window yet and must be empty`); continue; }
      const avg = (i) => { let s = 0; for (let j = i - per + 1; j <= i; j++) s += bars[j].c; return s / per; };
      const inside = (i) => f.y(avg(i)) >= P.y && f.y(avg(i)) <= pbot;
      if (inside(i0) && inside(i0 + 1)) ok(d.startsWith('M') && Math.abs(pts[0].x - f.x(i0)) < 0.06 && Math.abs(pts[0].y - f.y(avg(i0))) < 0.06, tag + `: ma ${per} must start where the average exists`);
      if (inside(f.to) && inside(f.to - 1)) ok(Math.abs(pts[pts.length - 1].x - f.x(f.to)) < 0.06 && Math.abs(pts[pts.length - 1].y - f.y(avg(f.to))) < 0.06, tag + `: ma ${per} must end on the last bar`);
      ok(pts.every((p) => p.y >= P.y - 0.06 && p.y <= pbot + 0.06 && p.x >= P.x && p.x <= right), tag + `: ma ${per} leaves the plot`);
    }
  }
  // price ticks: round prices, at least 28 px apart, not cut by the edges, labels distinct
  const yt = f.yTicks;
  ok(yt.every((t, i) => !i || yt[i - 1].y - t.y >= 28 - 1e-9), tag + ': price ticks closer than 28 px: ' + yt.map((t) => t.y).join(' '));
  ok(yt.every((t) => Math.abs(t.y - f.y(t.price)) < 0.06 && t.y >= P.y + 6.9 && t.y <= pbot - 6.9), tag + ': a price tick is off its price or too close to the edge');
  ok(new Set(yt.map((t) => t.label)).size === yt.length && yt.every((t) => +t.label.replace(/,/g, '').replace('\u2212', '-') === t.price), tag + ': price tick labels must be distinct and say the price: ' + yt.map((t) => t.label).join(' '));
  if (yt.length > 1) { const st = yt[1].price - yt[0].price, m = st / 10 ** Math.floor(Math.log10(st) + 1e-9); ok([1, 2, 2.5, 5].some((q) => Math.abs(m - q) < 1e-6) && yt.every((t, i) => !i || Math.abs(t.price - yt[i - 1].price - st) < st * 1e-6), tag + ': price ticks are not round steps: ' + yt.map((t) => t.price).join(' ')); }
  if (P.h >= 150 && f.n) ok(yt.length >= 3 && yt.length <= Math.min(P.h / 28, (o.ticksY || 6) * 1.6 + 1), tag + `: ${yt.length} price ticks on a ${P.h} px plot`);
  // time ticks: at least 64 px apart, away from the sides, a major tick starts a day
  const xt = f.xTicks;
  ok(xt.every((t, i) => !i || t.x - xt[i - 1].x >= 64 - 1e-9), tag + ': time ticks closer than 64 px: ' + xt.map((t) => t.x + ':' + t.label).join(' '));
  ok(xt.every((t) => { const e = Math.max(20, t.label.length * 3.3) - 0.06; return t.x >= P.x + e && t.x <= right - e && typeof t.label === 'string' && t.label.length > 0 && typeof t.major === 'boolean'; }), tag + ': a time tick is too close to the side (its label would leave the plot) or has no label');
  ok(xt.every((t) => { const i = f.indexAt(t.x); return Math.abs(f.x(i) - t.x) < 0.06; }), tag + ': a time tick is not on a bar centre');
  const intra = o.interval ? /[mh]$/.test(o.interval) : bars.some((q, i) => i && q.day === bars[i - 1].day);
  const dk = (q) => (q.tradeDay != null ? q.tradeDay : q.day); // a bar's day: its trade date when it carries one
  if (intra) ok(xt.every((t) => { const i = f.indexAt(t.x); return t.major === (i > 0 && dk(bars[i]) !== dk(bars[i - 1])); }), tag + ': major must mean the first bar of a day');
  if (f.n > 20 && P.w >= 300) ok(xt.length >= 1 && xt.length <= P.w / 64 + 1, tag + `: ${xt.length} time ticks on a ${P.w} px plot`);
  // session bands: exactly the bars outside the regular session; day separators: every change of day inside the window
  let e = '';
  for (let i = f.from; i <= f.to && !e; i++) {
    const cx = f.x(i), inBand = f.bands.filter((z) => cx > z.x && cx < z.x + z.w);
    if (bars[i].session !== 'regular' ? inBand.length !== 1 || inBand[0].session !== bars[i].session : inBand.length) e = `bar ${i} (${bars[i].session}) is in ${inBand.length} bands`;
  }
  ok(!e, tag + ': ' + e);
  ok(f.bands.every((z, i) => z.w > 0 && z.x >= P.x - 0.06 && z.x + z.w <= right + 0.06 && (!i || z.x >= f.bands[i - 1].x + f.bands[i - 1].w - 1e-9)), tag + ': bands overlap or leave the plot');
  const wantSeps = []; for (let i = f.from + 1; i <= f.to; i++) if (intra && dk(bars[i]) !== dk(bars[i - 1])) wantSeps.push(f.x(i) - f.step / 2);
  ok(f.seps.length === wantSeps.length && f.seps.every((s, i) => Math.abs(s.x - wantSeps[i]) < 0.06 && typeof s.label === 'string'), tag + `: ${f.seps.length} day separators, want ${wantSeps.length}`);
  const lab = f.seps.filter((s) => s.label); ok(lab.every((s, i) => !i || s.x - lab[i - 1].x >= 64 - 0.11), tag + ': day separator labels closer than 64 px');
  ok(xt.filter((t) => t.major).every((t) => !intra || f.indexAt(t.x) === f.from || f.seps.some((s) => s.label === t.label && Math.abs(s.x + f.step / 2 - t.x) < 0.11)), tag + ': a major tick and the separator of the same day must carry the same label');
  ok(lab.every((s) => xt.some((t) => t.major && t.label === s.label && Math.abs(s.x + f.step / 2 - t.x) < 0.11)), tag + ': a labelled day separator must have its major tick');
  return f;
};

const BOX = { x: 40, y: 60, w: 900, h: 460 };
{
  // sizes 0, 1, 2, 30, 400 in several boxes
  for (const n of [0, 1, 2, 3, 30, 400]) for (const box of [BOX, { x: 0, y: 0, w: 320, h: 180 }, { x: 12.5, y: 7.25, w: 1403, h: 811 }]) {
    checkFrame(`n=${n} ${box.w}x${box.h}`, synth({ n }), box, { ma: [20, 50], interval: '5m' });
    checkFrame(`n=${n} ${box.w}x${box.h} line`, synth({ n, seed: 4 }), box, { mode: 'line', prevClose: 181.2, interval: '5m' });
  }
  // price levels 0.5, 25, 180, 6800 (and their decimals), flat prices, one huge wick
  for (const [base, dp] of [[0.5, 4], [25, 2], [180, 2], [6800, 2], [0.0042, 4], [48250, 0]]) for (const n of [1, 2, 30, 400]) {
    const f = checkFrame(`base=${base} n=${n}`, synth({ n, base, seed: 3 }), BOX, { dp, ma: [20], interval: '5m' });
    if (n >= 30) ok(f.yTicks.length >= 3, `base=${base}: only ${f.yTicks.length} price ticks`);
  }
  for (const price of [0.5, 25, 180, 6800, 0]) for (const n of [1, 2, 30, 400]) {
    const f = checkFrame(`flat ${price} n=${n}`, flat(n, price), BOX, { ma: [20], interval: '5m' });
    ok(rects(f.paths.upBody).every((r) => Math.abs(r.yb - r.y - 1) < 1e-9), `flat ${price}: a doji body must be exactly 1 px high`);
    near(f.y(price), (f.y(f.max) + f.y(f.min)) / 2, 0.01, `flat ${price}: the price must sit in the middle`);
  }
  for (const n of [3, 30, 400]) {
    const f = checkFrame(`spike n=${n}`, spike(n), BOX, { ma: [20, 50], interval: '5m' }), all = rects(f.paths.upBody).concat(rects(f.paths.downBody));
    ok(all.every((r) => r.yb - r.y >= 1 - 1e-9) && f.hi.i === Math.floor(n / 2), `spike n=${n}: bodies squashed below 1 px or hi not on the spike`);
  }
  // every interval, with and without extended hours, with a day label function
  for (const iv of ['1m', '5m', '15m', '30m', '1h', '4h', '1D', '1W', '1M']) for (const ext of [true, false]) for (const wrap of [false, true]) for (const n of [60, 260]) {
    if ((!ext || wrap) && !IVLEN[iv]) continue;
    const bars = synth({ n, iv, ext, wrap, seed: 9 });
    const f = checkFrame(`${iv} ext=${ext} wrap=${wrap} n=${n}`, bars, BOX, { interval: iv, ma: [20, 50], dayLabel: dayShort });
    checkFrame(`${iv} ext=${ext} wrap=${wrap} n=${n} no interval`, bars, BOX, { ma: [10] });
    if (IVLEN[iv]) {
      ok(f.xTicks.filter((t) => t.major).every((t) => /^[A-Z][a-z]{2} \d+$/.test(t.label)), `${iv}: a major tick must carry the day label`);
      ok(f.xTicks.filter((t) => !t.major).every((t) => /^\d{1,2}(:\d\d| [AP]M)$/.test(t.label)), `${iv}: minor tick labels must be clock times: ` + f.xTicks.map((t) => t.label).join(' '));
      ok(f.seps.filter((s) => s.label).every((s) => /^[A-Z][a-z]{2} \d+$/.test(s.label)), `${iv}: separator labels`);
      ok(bars.slice(f.from).some((q) => q.session !== 'regular') ? f.bands.length > 0 && f.bands.every((z) => /^(early|overnight|pre|after)$/.test(z.session)) : f.bands.length === 0, `${iv} ext=${ext}: ${f.bands.length} session bands`);
    } else { ok(!f.bands.length && !f.seps.length, `${iv}: daily bars have no session bands or day separators`); ok(f.xTicks.every((t) => bars.some((q) => q.label === t.label)), `${iv}: tick labels must be the bars' own labels`); }
    if (iv === '1D' && n === 260) ok(f.xTicks.some((t) => t.major) && f.xTicks.filter((t) => t.major).every((t) => { const i = f.indexAt(t.x); return bars[i].label.split(' ')[0] !== bars[i - 1].label.split(' ')[0]; }), '1D: major ticks must mark a new month');
    if (iv === '1M' && n === 60) ok(f.xTicks.filter((t) => t.major).every((t) => /^Jan /.test(t.label)), '1M: major ticks must mark a new year');
  }
  // days too narrow for every label (four 1h bars, 48 px): the newest day that fits is labelled first, then every second day, on the axis and on the separators
  {
    const short = (n) => { const bars = []; for (let i = 0; i < n; i++) { const p = 100 + i * 0.1; bars.push({ t: i, day: Math.floor((i + 3) / 4) - Math.floor((n + 2) / 4), minute: 570 + ((i + 3) % 4) * 60, o: p, h: p + 0.2, l: p - 0.2, c: p + 0.1, v: 1000, session: 'regular', label: '' }); } return bars; };
    const dl = (d) => 'D' + d, majors = (f) => f.xTicks.filter((t) => t.major);
    const a = checkFrame('short days', short(44), { x: 0, y: 0, w: 552, h: 300 }, { interval: '1h', dayLabel: dl }), ma = majors(a);
    near(a.step, 12, 1e-9, 'short days: step');
    ok(ma.map((t) => t.x + t.label).join() === '114D-8,210D-6,306D-4,402D-2,498D0', 'the newest day must be labelled, then every second day: ' + JSON.stringify(ma));
    ok(a.seps.map((s) => s.label).join() === ',,D-8,,D-6,,D-4,,D-2,,D0', 'the separators carry the same labels: ' + a.seps.map((s) => s.label).join());
    // the newest day starts 6 px from the right side: its label would not fit, so the day before it leads
    const b = checkFrame('short days at the side', short(42), { x: 0, y: 0, w: 504, h: 300 }, { interval: '1h', dayLabel: dl, gapRight: 0 }), mb = majors(b);
    ok(mb.map((t) => t.x + t.label).join() === '66D-9,162D-7,258D-5,354D-3,450D-1' && b.seps[b.seps.length - 1].label === '', 'a day that starts at the side gets no label: ' + JSON.stringify(mb));
    // a long label needs more room at the sides: the day that starts 30 px from the right side keeps a short label but not a long one
    const side = { x: 0, y: 0, w: 528, h: 300 }, sideS = KC.frame(short(43), side, { interval: '1h', dayLabel: dl, gapRight: 1 }), sideL = KC.frame(short(43), side, { interval: '1h', dayLabel: (d) => 'Trading day ' + d, gapRight: 1 });
    ok(sideS.xTicks.some((t) => t.x === 498) && !sideL.xTicks.some((t) => t.x === 498) && sideL.xTicks.length > 0 && sideL.xTicks.every((t) => t.x >= t.label.length * 3.3 - 0.06 && t.x <= 528 - t.label.length * 3.3 + 0.06), 'a long day label must stay inside the plot: ' + JSON.stringify(sideL.xTicks));
  }
  // minor ticks. Bars on the clock grid get round times; 1h and 4h bars restart at the 9:30 open, so their ticks count from the open.
  // The newest ticks are placed first: the 4:00 AM and 4:00 PM session times win over 3 AM and 3:30.
  {
    const tl = (iv, n, w, o) => KC.frame(synth({ n, iv }), { x: 0, y: 0, w, h: 300 }, Object.assign({ interval: iv, dayLabel: dayShort }, o)).xTicks.map((t) => (t.major ? '*' : '') + t.label).join(',');
    ok(tl('1h', 12, 980) === '3 AM,4 AM,5 AM,6 AM,7 AM,8 AM,9 AM,9:30,10:30,11:30,12:30,1:30', '1h ticks with room for every bar: ' + tl('1h', 12, 980));
    ok(tl('1h', 30, 1280) === '9:30,11:30,1:30,4 PM,6 PM,8 PM,10 PM,*Dec 4,2 AM,4 AM,6 AM,8 AM,9:30,11:30,1:30', '1h ticks every two hours count from the open: ' + tl('1h', 30, 1280));
    ok(tl('1h', 30, 1280, { interval: undefined }) === tl('1h', 30, 1280), '1h ticks must not need opts.interval: ' + tl('1h', 30, 1280, { interval: undefined }));
    ok(tl('4h', 20, 1100) === '9:30,8 PM,*Dec 3,9:30,8 PM,*Dec 4,9:30', '4h ticks name the day, the open and the 8:00 PM start of the Early session: ' + tl('4h', 20, 1100));
    ok(tl('4h', 12, 980) === '4 AM,8 AM,9:30,1:30,4 PM,8 PM,9 PM,*Dec 4,4 AM,8 AM,9:30,1:30', '4h ticks with room for every bar (the Early hour adds 9 PM): ' + tl('4h', 12, 980));
    ok(tl('5m', 165, 900) === '1 AM,2 AM,3 AM,4 AM,5 AM,6 AM,7 AM,8 AM,9 AM,10 AM,11 AM,12 PM,1 PM', '5m ticks stay on round hours and keep the 4:00 AM open (no 3:50 break to crowd 3 AM): ' + tl('5m', 165, 900));
    ok(tl('1m', 300, 900) === '9 AM,9:30,10 AM,10:30,11 AM,11:30,12 PM,12:30,1 PM,1:30', '1m ticks every half hour: ' + tl('1m', 300, 900));
    // a list that starts inside a tick period: its first bar (4:00 AM, with ticks every 12 hours) is not a tick
    ok(tl('4h', 4, 246) === '9:30', 'the first bar of a list is a tick only when it starts one: ' + tl('4h', 4, 246));
  }
  // options: window, gap, widths, paddings, axis, volume, include
  const B = synth({ n: 400, seed: 5 });
  checkFrame('from/to', B, BOX, { from: 100, to: 219, ma: [20, 50], interval: '5m' });
  checkFrame('to only', B, BOX, { to: 150, interval: '5m' });
  checkFrame('from beyond', B, BOX, { from: 900, to: 950 });
  checkFrame('gapRight 0', B, BOX, { gapRight: 0, from: 300 });
  checkFrame('gapRight 40', B, BOX, { gapRight: 40, from: 300 });
  checkFrame('maxBarW 6', synth({ n: 12 }), BOX, { maxBarW: 6 });
  checkFrame('minStep 5', B, BOX, { minStep: 5 });
  checkFrame('minStep 0', B, { x: 0, y: 0, w: 300, h: 200 }, { minStep: 0 });
  checkFrame('no volume', B, BOX, { volume: false, from: 250 });
  checkFrame('volFrac 0.3', B, BOX, { volFrac: 0.3, from: 250 });
  checkFrame('axisW 64', B, BOX, { axisW: 64, from: 250, interval: '5m' });
  checkFrame('pads', B, BOX, { padTop: 40, padBottom: 30, from: 250 });
  checkFrame('tiny', B, { x: 5, y: 5, w: 40, h: 22 }, {});
  checkFrame('zero box', B, { x: 5, y: 5, w: 0, h: 0 }, {});
  const inc = checkFrame('include', B, BOX, { from: 300, include: [150.5, 215.25] });
  ok(inc.min < 150.5 && inc.max > 215.25, 'include must widen the range');
  ok(checkFrame('ticksY 3', B, BOX, { from: 300, ticksY: 3 }).yTicks.length <= checkFrame('ticksY 10', B, BOX, { from: 300, ticksY: 10 }).yTicks.length, 'ticksY must steer the number of price ticks');
  ok(checkFrame('dp 0', synth({ n: 60, base: 48250 }), BOX, { dp: 0 }).last.label.indexOf('.') < 0, 'dp 0 labels');
  const zeroV = checkFrame('no volume data', B.map((q) => ({ ...q, v: 0 })), BOX, { from: 300 }); ok(zeroV.paths.volUp === '' && zeroV.paths.volDown === '', 'zero volume gives no volume bars');
  // one bar: a visible dash for the line, a candle no wider than maxBarW
  const one = KC.frame(synth({ n: 1 }), BOX, {}); ok(/^M[\d.]+ [\d.]+h14$/.test(one.paths.line) && one.barW === 14, 'one bar: line dash and barW 14, got ' + one.paths.line);
  // the same call twice gives the same answer, and the input is not changed
  const snap0 = JSON.stringify(B), a = JSON.stringify(KC.frame(B, BOX, { ma: [20, 50], interval: '5m' })), b = JSON.stringify(KC.frame(B, BOX, { ma: [20, 50], interval: '5m' }));
  ok(a === b && JSON.stringify(B) === snap0, 'frame must be deterministic and must not change the bars');
  // moving average clipped where it leaves the plot (a strong trend with a long average)
  const trend = synth({ n: 300 }).map((q, i) => { const k = 1 + i * 0.004; return { ...q, o: +(q.o * k).toFixed(2), h: +(q.h * k).toFixed(2), l: +(q.l * k).toFixed(2), c: +(q.c * k).toFixed(2) }; });
  const tf = KC.frame(trend, BOX, { from: 250, ma: [200] }), tp = points(tf.paths.ma[200]);
  ok(tp.every((p) => p.y <= tf.plot.y + tf.plot.h + 0.06 && p.y >= tf.plot.y - 0.06), 'a moving average below the range must be cut at the plot edge, not drawn over the volume strip');
  // speed: one 400-bar frame with two averages
  const t0 = process.hrtime.bigint(); for (let i = 0; i < 200; i++) KC.frame(B, BOX, { ma: [20, 50], interval: '5m' });
  const ms = Number(process.hrtime.bigint() - t0) / 1e6 / 200; ok(ms < 2, `frame of 400 bars takes ${ms.toFixed(3)} ms`);
}

// ---------------------------------------------------------------- levels, zone, cross, readout, profile
{
  const bars = synth({ n: 120, seed: 2 }), f = KC.frame(bars, BOX, { interval: '5m' }), P = f.plot, pbot = P.y + P.h, L = f.last.price;
  const items = [{ id: 'avg', price: L * 0.999, tag: 'A' }, { id: 'o1', price: L * 1.0004, qty: 100 }, { id: 'o2', price: L * 1.0006 }, { id: 'alert', price: L * 1.0005 }, { id: 'far', price: L * 0.5 }, { id: 'sky', price: L * 2 }, { id: 'sky2', price: L * 3 }, { id: 'same', price: L * 1.0004 }];
  for (const gap of [20, 14, 26.5]) {
    const lv = KC.levels(f, items, { gap }); finite(lv, 'levels');
    ok(lv.length === items.length && lv.every((l, i) => l.id === items[i].id && l.price === items[i].price) && lv[0].tag === 'A' && lv[1].qty === 100, 'levels must keep the items, their order and their fields');
    const s = lv.slice().sort((p, q) => p.labelY - q.labelY);
    ok(s.every((l, i) => !i || l.labelY - s[i - 1].labelY >= gap - 0.11), `levels gap ${gap}: labels overlap: ` + s.map((l) => l.labelY).join(' '));
    ok(lv.every((l) => l.labelY >= P.y + gap / 2 - 0.06 && l.labelY <= pbot - gap / 2 + 0.06), 'level labels must stay inside the plot');
    ok(lv.every((a) => lv.every((b) => a.price <= b.price || a.labelY < b.labelY)), 'a higher price must keep the higher label');
    ok(lv.every((l) => l.y >= P.y && l.y <= pbot && Math.abs(l.y - clamp(f.y(l.price), P.y, pbot)) < 0.06), 'level y must be the true y clamped to the plot');
    const off = Object.fromEntries(lv.map((l) => [l.id, l.off]));
    ok(off.far === 'below' && off.sky === 'above' && off.sky2 === 'above' && off.avg === null && off.o1 === null, 'off flags: ' + JSON.stringify(off));
    ok(lv[4].y === Math.round(pbot * 10) / 10 && lv[5].y === P.y, 'a level outside the range must be pinned to the plot edge');
  }
  const alone = KC.levels(f, [{ id: 'x', price: L }])[0]; ok(alone.labelY === alone.y && alone.off === null, 'a lone label sits on its line');
  const def = KC.levels(f, [{ id: 'a', price: L }, { id: 'b', price: L }]); near(Math.abs(def[0].labelY - def[1].labelY), 20, 0.11, 'the default gap is 20');
  ok(JSON.stringify(KC.levels(f, [])) === '[]' && KC.levels(f, null).length === 0, 'levels with nothing');
  finite(KC.levels(f, [{ id: 'bad' }, { id: 'nan', price: NaN }]).map((l) => [l.y, l.labelY, l.off]), 'levels with a missing price');
  const many = KC.levels(f, Array.from({ length: 40 }, (_, i) => ({ id: i, price: L })), { gap: 20 }); ok(many.every((l) => l.labelY >= P.y - 0.06 && l.labelY <= pbot + 0.06), 'too many labels still stay inside the plot'); finite(many, 'levels 40');
  const custom = KC.levels(f, items, { gap: 18, lo: 200, hi: 300 }); ok(custom.every((l) => l.labelY >= 200 - 0.06 && l.labelY <= 300 + 0.06), 'levels with their own bounds');
  // zone
  const z = KC.zone(f, L * 0.998, L * 1.002); near(z.y, f.y(L * 1.002), 0.06, 'zone y'); near(z.h, f.y(L * 0.998) - f.y(L * 1.002), 0.11, 'zone h');
  ok(JSON.stringify(KC.zone(f, L * 1.002, L * 0.998)) === JSON.stringify(z), 'zone does not depend on the order of the prices');
  const zc = KC.zone(f, L * 0.2, L * 5); ok(zc.y === P.y && Math.abs(zc.h - P.h) < 0.06, 'zone must be cut to the plot'); ok(KC.zone(f, L * 3, L * 5).h === 0, 'a zone above the range has no height'); finite([KC.zone(f, NaN, L), KC.zone(f)], 'zone');
  // cross
  const i = f.from + 37, c = KC.cross(f, f.x(i) + f.step * 0.3, P.y + 100);
  ok(c.i === i && Math.abs(c.x - f.x(i)) < 0.06 && c.y === P.y + 100 && c.inside === true && c.inVol === false, 'cross must snap x to the bar centre and keep y');
  ok(c.priceLabel === KC.fmt(c.price, 2) && Math.abs(c.price - f.priceAt(P.y + 100)) <= 0.005 + 1e-9, 'cross price and label');
  const cv = KC.cross(f, f.x(i), f.vol.y + 5); ok(cv.inside === false && cv.inVol === true && cv.i === i && cv.y === Math.round(pbot * 10) / 10, 'cross over the volume strip');
  const co = KC.cross(f, P.x - 50, P.y - 50); ok(co.inside === false && co.i === f.from && co.y === P.y, 'cross outside clamps'); finite([c, cv, co, KC.cross(f, NaN, NaN), KC.cross(KC.frame([], BOX), 100, 100)], 'cross');
  ok(KC.cross(KC.frame([], BOX), 100, 100).i === -1, 'cross on an empty frame');
  ok(KC.cross(KC.frame(synth({ n: 50, base: 0.5 }), BOX, { dp: 4 }), 300, 200).priceLabel.split('.')[1].length === 4, 'cross uses the frame decimals');
  // readout
  const r = KC.readout(bars, 40, { dp: 2 }), q = bars[40], d = q.c - bars[39].c;
  ok(r.o === KC.fmt(q.o) && r.h === KC.fmt(q.h) && r.l === KC.fmt(q.l) && r.c === KC.fmt(q.c) && r.time === q.label, 'readout prices and time');
  ok(r.dir === (Math.abs(d) < 0.005 ? 0 : Math.sign(d)) && (d > 0.005 ? r.chg[0] === '+' && r.chgPct[0] === '+' : d < -0.005 ? r.chg[0] === '\u2212' && r.chgPct[0] === '\u2212' : true) && /%$/.test(r.chgPct), 'readout change: ' + JSON.stringify(r));
  const big = KC.readout([{ o: 6800, h: 6850.5, l: 6790, c: 6842.1, v: 182400000, label: 'Dec 4', minute: 570 }], 0, { prevClose: 6766.3 });
  ok(big.c === '6,842.10' && big.chg === '+75.80' && big.chgPct === '+1.12%' && big.vol === '182.40M' && big.dir === 1 && big.time === 'Dec 4', 'readout formats: ' + JSON.stringify(big));
  const dn = KC.readout([{ o: 10, h: 10, l: 9, c: 9.5, v: 53200, label: 'x' }, { o: 9.5, h: 9.6, l: 9.1, c: 9.2, v: 820, label: 'y' }], 1); ok(dn.chg === '\u22120.30' && dn.chgPct === '\u22123.16%' && dn.dir === -1 && dn.vol === '820', 'readout down: ' + JSON.stringify(dn));
  const fl = KC.readout([{ o: 10, h: 10, l: 10, c: 10, v: 53200 }], 0); ok(fl.dir === 0 && fl.chg === '0.00' && fl.chgPct === '0.00%' && fl.vol === '53.2K', 'readout flat: ' + JSON.stringify(fl));
  ok(KC.readout(bars, 0).chg === KC.readout(bars, 0, { prevClose: bars[0].o }).chg, 'the first bar falls back to its own open');
  const none = KC.readout(bars, 999); ok(none.dir === 0 && none.c === '\u2014' && none.time === '', 'readout past the end'); finite([r, big, dn, fl, none, KC.readout([], 0), KC.readout(null, 0)], 'readout');
  ok(Object.keys(r).join() === 'time,o,h,l,c,chg,chgPct,vol,dir' && Object.entries(r).every(([k, v]) => (k === 'dir' ? typeof v === 'number' : typeof v === 'string')), 'readout shape');
  // profile
  const lo = f.min, step = (f.max - f.min) / 23, bins = Array.from({ length: 24 }, (_, k) => ({ price: lo + k * step, size: 100 + Math.round(900 * Math.exp(-((k - 15) ** 2) / 18)) }));
  const pr = KC.profile(bins, f, 120), right = P.x + P.w; finite(pr, 'profile');
  ok(pr.rows.length >= 22 && pr.rows.filter((w) => w.poc).length === 1 && pr.rows.find((w) => w.poc).w === 120 && pr.rows.find((w) => w.poc).size === 1000, 'profile: the largest bin is maxW wide and marked');
  ok(pr.rows.every((w) => w.w >= 0 && w.w <= 120 && Math.abs(w.x + w.w - right) < 0.06 && w.y >= P.y - 0.06 && w.y + w.h <= pbot + 0.06 && w.h >= 1), 'profile rows grow leftwards from the right edge inside the plot');
  const sr = pr.rows.slice().sort((p, q2) => p.y - q2.y); ok(sr.every((w, k) => !k || w.y >= sr[k - 1].y + sr[k - 1].h - 0.06), 'profile rows overlap');
  ok(pr.rows.every((w) => Math.abs(w.w - (w.size / 1000) * 120) < 0.06 && Math.abs(w.y + w.h / 2 - clampMid(f, w.price, step)) < 1.1), 'profile widths follow size and rows sit on their price');
  function clampMid(fr, price, st) { const a = clamp(fr.y(price + st / 2), P.y, pbot), b = clamp(fr.y(price - st / 2), P.y, pbot); return (a + b) / 2; }
  ok(rects(pr.path.replace(/v(-?[\d.]+)/g, (m, h) => 'V' + h)).length === pr.rows.filter((w) => w.w > 0).length && /^(M[\d.]+ [\d.]+h[\d.]+v[\d.]+h-[\d.]+z)+$/.test(pr.path), 'profile path is one rect per row');
  ok(KC.profile([], f, 100).path === '' && KC.profile(null, f).rows.length === 0 && KC.profile([{ price: L, size: 5 }], f, 80).rows[0].w === 80, 'profile with 0 and 1 bins');
  ok(KC.profile(bins.map((b2) => ({ ...b2, price: b2.price * 3 })), f, 80).rows.length === 0, 'bins off screen give no rows');
  finite(KC.profile(bins.map((b2) => ({ ...b2, size: 0 })), f, 80), 'profile of empty bins');
}

// ---------------------------------------------------------------- time: countdown, timeAt, indexAtTime
{
  ok(KC.countdown('5m', 832.767) === '2:14' && KC.countdown('5m', 832) === '3:00' && KC.countdown('1m', 832.5) === '0:30' && KC.countdown('15m', 832) === '8:00' && KC.countdown('30m', 832) === '8:00', 'countdown inside a bar');
  // bars restart when a session opens: at 1:52 PM the 1h bar is 1:30 to 2:30 and the 4h bar is 1:30 to the 4:00 PM close
  ok(KC.countdown('1h', 832) === '38:00' && KC.countdown('4h', 832) === '2:08:00' && KC.countdown('5m', 830) === '5:00' && KC.countdown('1h', 780.5) === '29:30' && KC.countdown('1h', 600) === '30:00' && KC.countdown('4h', 1000) === '3:20:00', 'countdown for long bars and on a boundary: ' + [KC.countdown('1h', 832), KC.countdown('4h', 832), KC.countdown('1h', 780.5), KC.countdown('4h', 1000)].join(' '));
  ok(KC.countdown('15m', 227) === '13:00' && KC.countdown('1h', 1230) === '30:00' && KC.countdown('1h', 560) === '10:00' && KC.countdown('30m', 1430.5) === '9:30' && KC.countdown('1h', 240) === '1:00:00', 'a bar ends with its session (4:00 AM, 9:30 AM, 9:00 PM, midnight): ' + [KC.countdown('15m', 227), KC.countdown('1h', 1230), KC.countdown('1h', 560), KC.countdown('30m', 1430.5), KC.countdown('1h', 240)].join(' '));
  ok(KC.countdown('1D', 832) === '2h 08m' && KC.countdown('1W', 832) === '2h 08m' && KC.countdown('1D', 931.2) === '29m' && KC.countdown('1D', 570) === '6h 30m' && KC.countdown('1D', 960) === '' && KC.countdown('1D', 1100) === '', 'countdown to the close');
  finite([KC.countdown('5m', NaN), KC.countdown('', 832), KC.countdown(undefined, 832), KC.countdown('5m', -3), KC.countdown('7x', 10), KC.countdown('1h', 1e9), KC.countdown('5m', 231)], 'countdown with odd input');
  ok([KC.countdown('5m', NaN), KC.countdown('', 832), KC.countdown('5m', -3), KC.countdown('1h', 1439.99), KC.countdown('5m', 231)].every((t) => /^\d+:\d\d(:\d\d)?$/.test(t)), 'countdown always reads as a time');
  const bd = synth({ n: 120, iv: '1D' }), bw = synth({ n: 60, iv: '1W' }), bm = synth({ n: 30, iv: '1M' });
  // both ways of counting days: the evening session on the calendar day it starts (KD), or on the trading day that follows
  for (const wrap of [false, true]) {
    const tag = wrap ? 'evening on the next day: ' : '';
    const b5 = synth({ n: 600, iv: '5m', wrap }), b1 = synth({ n: 300, iv: '1m', wrap }), b15 = synth({ n: 300, iv: '15m', wrap }), bh = synth({ n: 200, iv: '1h', wrap }), b4 = synth({ n: 80, iv: '4h', wrap }), rth = synth({ n: 300, iv: '5m', ext: false, wrap }), rthH = synth({ n: 60, iv: '1h', ext: false, wrap });
    ok(bh.some((q) => q.minute === 570) && bh.some((q) => q.minute === 930) && b4.some((q) => q.minute === 810) && b15.some((q) => q.minute === 225), tag + 'the generator must make session-aligned bars');
    ok(b5.some((q, i) => i && q.minute < b5[i - 1].minute && q.day === b5[i - 1].day) === wrap, tag + 'the generator must wrap the minutes only when asked');
    ok(JSON.stringify(KC.timeAt(b5, 10)) === JSON.stringify({ day: b5[10].day, minute: b5[10].minute }) && KC.timeAt(b5, 9999).minute === b5[599].minute && KC.timeAt(b5, -4).minute === b5[0].minute, tag + 'timeAt reads and clamps');
    let e = '';
    for (const [name, list] of [['5m', b5], ['1m', b1], ['15m', b15], ['1h', bh], ['4h', b4], ['1D', bd], ['1W', bw], ['1M', bm], ['rth', rth], ['rth 1h', rthH]]) for (let i = 0; i < list.length && !e; i++) { const t = KC.timeAt(list, i); if (KC.indexAtTime(list, t.day, t.minute) !== i) e = `${name}: indexAtTime(timeAt(${i})) = ${KC.indexAtTime(list, t.day, t.minute)}`; }
    ok(!e, tag + 'a bar must find itself: ' + e);
    // a 5-minute moment lands in the hour, the 4 hours and the day that contain it
    const tr = (m) => (wrap ? (m + 240) % 1440 : m), holds = (big, q, len) => !!big && big.day === q.day && big.session === q.session && tr(q.minute) >= tr(big.minute) && tr(q.minute) < tr(big.minute) + len;
    const latest = (list, j, q) => j >= 0 && list[j].day <= q.day && (j === list.length - 1 || list[j + 1].day > q.day);
    e = '';
    for (let i = 0; i < b5.length && !e; i++) {
      const q = b5[i], jh = KC.indexAtTime(bh, q.day, q.minute), j4 = KC.indexAtTime(b4, q.day, q.minute), jd = KC.indexAtTime(bd, q.day, q.minute), jw = KC.indexAtTime(bw, q.day, q.minute), jm = KC.indexAtTime(bm, q.day, q.minute);
      if (!holds(bh[jh], q, 60)) e = `5m bar ${i} (${q.day} ${q.minute}) -> 1h bar ${jh}`;
      else if (!holds(b4[j4], q, 240)) e = `5m bar ${i} (${q.day} ${q.minute}) -> 4h bar ${j4}`;
      else if (!latest(bd, jd, q) || (isTD(q.day) && bd[jd].day !== q.day)) e = `5m bar ${i} (${q.day} ${q.minute}) -> 1D bar ${jd}`;
      else if (!latest(bw, jw, q)) e = `5m bar ${i} -> 1W bar ${jw}`;
      else if (!latest(bm, jm, q)) e = `5m bar ${i} -> 1M bar ${jm}`;
    }
    ok(!e, tag + 'crosshair sync across intervals: ' + e);
    // and back: a day finds a bar of that day in the 5-minute list; moments nobody has give -1
    const jb = KC.indexAtTime(b5, -1, 600); ok(jb >= 0 && b5[jb].day === -1 && b5[jb].minute === 600, tag + 'day -1 10:00 AM in the 5m list');
    ok(KC.indexAtTime(b5, 0, 832) === b5.length - 1 && KC.indexAtTime(b5, 0, 834.9) === b5.length - 1 && KC.indexAtTime(b5, 0, 835) === -1 && KC.indexAtTime(b5, 3, 600) === -1, tag + 'the last bar ends after one bar length');
    ok(KC.indexAtTime(b5, b5[0].day - 5, 600) === -1 && KC.indexAtTime(bd, bd[0].day - 1, 600) === -1 && KC.indexAtTime(bd, 1, 600) === -1 && KC.indexAtTime(bd, 0, 0) === bd.length - 1, tag + 'moments before the first and after the last bar');
    ok(KC.indexAtTime(rth, 0, 500) === -1 && KC.indexAtTime(rth, -1, 1000) === -1 && KC.indexAtTime(rth, -1, 955) >= 0, tag + 'a pre-market moment is in no regular-hours bar');
    ok(KC.indexAtTime(b5, 0, 232) >= 0 && b15[KC.indexAtTime(b15, 0, 239)].minute === 225 && b15[KC.indexAtTime(b15, 0, 240)].minute === 240, tag + 'no break any more: 3:50 AM is in a bar, and the 3:45 bar ends at 4:00 AM');
    { const j = KC.indexAtTime(bh, wrap ? 0 : -1, 1259); ok(j >= 0 && bh[j].minute === 1200 && bh[j].session === 'early' && bh[KC.indexAtTime(bh, wrap ? 0 : -1, 1260)].minute === 1260, tag + 'the Early hour is one bar, and the overnight session starts at 9:00 PM'); }
    // session-aligned hours: 9:29 is in the 9:00 bar, 9:30 and 10:29 in the 9:30 bar; the 3:30 PM bar ends at the close
    const at = (list, d, m) => { const j = KC.indexAtTime(list, d, m); return j < 0 ? -1 : list[j].minute; };
    ok(at(bh, 0, 569) === 540 && at(bh, 0, 570) === 570 && at(bh, 0, 629.5) === 570 && at(bh, 0, 630) === 630 && at(bh, -1, 959) === 930 && at(bh, -1, 960) === 960, tag + '1h bars follow the sessions: ' + [at(bh, 0, 569), at(bh, 0, 570), at(bh, 0, 629.5), at(bh, -1, 959), at(bh, -1, 960)].join(' '));
    ok(at(rthH, -1, 959) === 930 && at(rthH, -1, 960) === -1 && at(rthH, -1, 975) === -1 && at(rthH, 0, 569) === -1 && at(b4, 0, 832) === 810 && at(b4, 0, 600) === 570, tag + 'a short last bar ends with its session: ' + [at(rthH, -1, 959), at(rthH, -1, 960), at(rthH, 0, 569), at(b4, 0, 832)].join(' '));
    ok(KC.indexAtTime([b5[5]], b5[5].day, b5[5].minute + 2) === 0 && KC.indexAtTime([b5[5]], b5[5].day + 1, 900) === -1 && KC.indexAtTime(b5, NaN, 600) === -1, tag + 'indexAtTime with one bar');
    // a frame without opts.interval reads the bar length from the bars: an hour, although some neighbours are 30 minutes apart
    const fa = KC.frame(bh, { x: 0, y: 0, w: 900, h: 300 }, {}), fb = KC.frame(bh, { x: 0, y: 0, w: 900, h: 300 }, { interval: '1h' });
    ok(JSON.stringify(fa.xTicks.map((t) => t.x)) === JSON.stringify(fb.xTicks.map((t) => t.x)) && fa.xTicks.length > 3, tag + 'time ticks must not depend on opts.interval for regular lists');
  }
  ok(KC.indexAtTime(bd, -5, 600) === -1 || bd[KC.indexAtTime(bd, -5, 600)].day <= -5, 'a weekend day in the daily list never points forward');
  ok(KC.indexAtTime([], 0, 600) === -1 && KC.indexAtTime(null, 0, 600) === -1, 'indexAtTime with no bars');
  finite([KC.timeAt([], 3), KC.timeAt(null, 0), KC.timeAt(synth({ n: 5 }), NaN)], 'timeAt with nothing');
}

// ---------------------------------------------------------------- spark and mini
{
  const v = synth({ n: 40 }).map((q) => q.c), s = KC.spark(v, 96, 28, { base: v[0] }), pts = points(s.line); finite(s, 'spark');
  ok(pts.length === 40 && pts[0].x === 2 && pts[39].x === 94 && s.lastX === 94 && s.lastY === pts[39].y && pts.every((p) => p.y >= 2 - 1e-9 && p.y <= 26 + 1e-9 && p.x >= 2 && p.x <= 94), 'spark stays inside the padding');
  ok(Math.abs(Math.min(...pts.map((p) => p.y)) - 2) < 0.06 && Math.abs(Math.max(...pts.map((p) => p.y)) - 26) < 0.06, 'spark fills the height');
  ok(s.up === (v[39] >= v[0]) && Math.abs(s.baseY - pts[0].y) < 0.06 && s.area.startsWith(s.line) && s.area.endsWith('Z') && points(s.area).slice(-2).every((p) => p.y === 28), 'spark base, direction and area');
  const hiBase = KC.spark(v, 96, 28, { base: Math.max(...v) + 5 }); ok(hiBase.up === false && hiBase.baseY === 2, 'a base above every value sits on top and makes the spark a down one');
  ok(KC.spark(v, 96, 28).up === (v[39] >= v[0]) && KC.spark(v, 96, 28, { pad: 0 }).lastX === 96, 'spark without a base compares with the first value; pad 0');
  const f1 = KC.spark([5], 96, 28), f0 = KC.spark([], 96, 28), ff = KC.spark([7, 7, 7], 96, 28), f2 = KC.spark([1, 2], 96, 28);
  ok(f0.line === '' && f0.area === '' && f1.line === 'M2 14H94' && f1.lastY === 14 && points(ff.line).every((p) => p.y === 14) && points(f2.line).length === 2, 'spark with 0, 1, 2 and flat values');
  finite([f0, f1, ff, f2, KC.spark(null, 96, 28), KC.spark([NaN, 3, undefined, 4], 96, 28), KC.spark(v, 0, 0), KC.spark(v)], 'spark edge cases');
  // mini
  const cell = { x: 300, y: 200, w: 220, h: 120 };
  for (const n of [0, 1, 2, 30, 400]) for (const mode of ['line', 'candles']) {
    const bars = synth({ n, seed: 6 }), prev = n ? bars[0].o * 0.997 : 100, m = KC.mini(bars, cell, { mode, prevClose: prev }); finite(m, `mini ${mode} n=${n}`);
    ok(['line', 'area', 'upBody', 'downBody', 'upWick', 'downWick'].every((k) => typeof m.paths[k] === 'string') && ['last', 'hi', 'lo'].every((k) => m[k] && typeof m[k].y === 'number') && ['x', 'y', 'indexAt'].every((k) => typeof m[k] === 'function') && typeof m.baseY === 'number', 'mini shape');
    ok(m.vol === null && !m.yTicks.length && !m.xTicks.length && m.paths.volUp === '', 'mini has no volume and no ticks');
    if (!n) { ok(m.paths.line === '' && m.paths.upBody === '', 'mini with no bars is empty'); continue; }
    const all = points(m.paths.line).concat(rects(m.paths.upBody).map((r) => ({ x: r.x, y: r.y }))).concat(rects(m.paths.downBody).map((r) => ({ x: r.x + r.w, y: r.yb })));
    ok(all.every((p) => p.x >= cell.x - 0.06 && p.x <= cell.x + cell.w + 0.06 && p.y >= cell.y - 0.06 && p.y <= cell.y + cell.h + 0.06), `mini ${mode} n=${n} leaves its cell`);
    if (mode === 'line') { ok(m.paths.upBody === '' && m.n === n && (n < 2 || points(m.paths.line).length === n), 'mini line shows every bar'); near(m.baseY, m.y(prev), 0.06, 'mini baseY is the previous close'); ok(m.last.up === (bars[n - 1].c >= prev), 'mini line direction is against the previous close'); if (n > 1) near(points(m.paths.line)[n - 1].x, cell.x + cell.w - m.step / 2, 0.06, 'mini line ends at the right edge'); }
    else { ok(rects(m.paths.upBody).length + rects(m.paths.downBody).length === m.n && m.n <= n && m.step >= 2 - 1e-9, 'mini candles'); ok(m.last.up === (bars[n - 1].c >= prev) && KC.mini(bars, cell, { mode }).last.up === (bars[n - 1].c >= bars[n - 1].o), 'mini candle direction is against the previous close, or the last bar itself when there is none'); near(m.baseY, clamp(m.y(prev), cell.y, cell.y + cell.h), 0.06, 'mini candles baseY'); }
    ok(m.indexAt(m.x(m.to)) === m.to && m.last.i === n - 1, 'mini indexAt and last');
  }
  ok(KC.mini(synth({ n: 50 }), cell).paths.line !== '' && KC.mini(synth({ n: 50 }), cell).paths.upBody === '', 'mini defaults to a line');
  const mb = KC.mini(synth({ n: 50 }), cell); near(mb.baseY, mb.y(synth({ n: 50 })[0].o), 0.06, 'mini without a previous close uses the first open as the base');
  finite(KC.cross(KC.mini(synth({ n: 50 }), cell), 350, 250), 'cross works on a mini');
}

// ---------------------------------------------------------------- grid and lens
{
  const SHAPE = { 1: [1, 1], 2: [2, 1], 3: [3, 1], 4: [2, 2], 5: [3, 2], 6: [3, 2], 7: [3, 3], 8: [3, 3], 9: [3, 3], 10: [4, 3], 11: [4, 3], 12: [4, 3], 13: [4, 4], 14: [4, 4], 15: [4, 4], 16: [4, 4] };
  const overlap = (a, b) => Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x) > 1e-9 && Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y) > 1e-9;
  // tiles: no overlaps, every cell inside the box, rows of equal height spanning the full width with exactly `gap` between cells, rows stacked with exactly `gap`
  const tiled = (cells, box, gap, tag) => {
    let e = '';
    for (let i = 0; i < cells.length && !e; i++) for (let j = i + 1; j < cells.length && !e; j++) if (overlap(cells[i], cells[j])) e = `cells ${i} and ${j} overlap`;
    const rows = []; for (const c of cells) (rows[c.row] = rows[c.row] || []).push(c);
    rows.forEach((r, k) => {
      r.sort((a, b) => a.col - b.col);
      if (Math.abs(r[0].x - box.x) > 1e-9) e = e || `row ${k} does not start at the left edge`;
      if (Math.abs(r[r.length - 1].x + r[r.length - 1].w - (box.x + box.w)) > 1e-9) e = e || `row ${k} does not end at the right edge`;
      r.forEach((c, i) => { if (c.col !== i) e = e || `row ${k} col numbering`; if (c.y !== r[0].y || c.h !== r[0].h) e = e || `row ${k} cells differ in y / h`; if (i && Math.abs(c.x - (r[i - 1].x + r[i - 1].w) - gap) > 1e-9) e = e || `row ${k}: gap between cells ${i - 1} and ${i} is ${c.x - (r[i - 1].x + r[i - 1].w)}`; if (!(c.w > 0 && c.h > 0)) e = e || `row ${k}: empty cell`; });
      if (k && Math.abs(r[0].y - (rows[k - 1][0].y + rows[k - 1][0].h) - gap) > 1e-9) e = e || `gap between rows ${k - 1} and ${k} is ${r[0].y - (rows[k - 1][0].y + rows[k - 1][0].h)}`;
    });
    if (rows.length) { if (Math.abs(rows[0][0].y - box.y) > 1e-9) e = e || 'first row does not start at the top'; const lr = rows[rows.length - 1][0]; if (Math.abs(lr.y + lr.h - (box.y + box.h)) > 1e-9) e = e || 'last row does not end at the bottom'; }
    const area = cells.reduce((s, c) => s + c.w * c.h, 0), gaps = rows.reduce((s, r) => s + (r.length - 1) * gap * r[0].h, 0) + (rows.length - 1) * gap * box.w;
    if (Math.abs(area + gaps - box.w * box.h) > 1e-6) e = e || `cells + gaps cover ${area + gaps} of ${box.w * box.h}`;
    ok(!e, tag + ': ' + e);
    return rows;
  };
  for (const box of [{ x: 0, y: 0, w: 1440, h: 900 }, { x: 240, y: 60, w: 1180, h: 820 }, { x: 13, y: 7, w: 997, h: 601 }, { x: 10.5, y: 20.25, w: 800.5, h: 500.75 }]) for (const gap of [8, 0, 12, 5]) for (let n = 1; n <= 16; n++) {
    const cells = KC.grid(n, box, gap), tag = `grid(${n}) gap ${gap} box ${box.w}x${box.h}`; finite(cells, tag);
    ok(cells.length === n && cells.every((c) => ['x', 'y', 'w', 'h', 'row', 'col'].every((k) => typeof c[k] === 'number')), tag + ': shape');
    const rows = tiled(cells, box, gap, tag);
    ok(rows.length === SHAPE[n][1] && rows.slice(0, -1).every((r) => r.length === SHAPE[n][0]) && rows[rows.length - 1].length === n - (rows.length - 1) * SHAPE[n][0], tag + `: must be ${SHAPE[n][0]} columns in ${SHAPE[n][1]} rows`);
    ok(rows.every((r) => Math.max(...r.map((c) => c.w)) - Math.min(...r.map((c) => c.w)) <= 1 + 1e-9) && Math.max(...rows.map((r) => r[0].h)) - Math.min(...rows.map((r) => r[0].h)) <= 1 + 1e-9, tag + ': cells of a row (and all rows) must be equal within a pixel');
    if (Number.isInteger(box.x) && Number.isInteger(box.w)) ok(cells.every((c) => [c.x, c.y, c.w, c.h].every(Number.isInteger)), tag + ': cells must sit on whole pixels');
    const lastRow = rows[rows.length - 1]; if (lastRow.length < SHAPE[n][0]) ok(lastRow[0].w > rows[0][0].w + 1, tag + ': a short last row must widen its cells');
    ok(cells.every((c, i) => c.row === Math.floor(i / SHAPE[n][0]) && c.col === i % SHAPE[n][0]), tag + ': cells come in reading order');
    // lens: same tiling; the focused cell grows and still contains its plain rectangle, so the pointer stays inside it
    for (let fo = 0; fo < n; fo++) {
      const ln = KC.lens(n, box, gap, fo), lt = `lens(${n}, focus ${fo}) gap ${gap} box ${box.w}x${box.h}`, a = ln[fo], p = cells[fo];
      tiled(ln, box, gap, lt);
      ok(ln.length === n && ln.every((c, i) => c.row === cells[i].row && c.col === cells[i].col && c.focus === (i === fo)), lt + ': same cells, one focused');
      ok(a.x <= p.x + 1e-9 && a.y <= p.y + 1e-9 && a.x + a.w >= p.x + p.w - 1e-9 && a.y + a.h >= p.y + p.h - 1e-9, lt + ': the focused cell must contain its plain rectangle');
      const rowN = ln.filter((c) => c.row === a.row).length, rowsN = rows.length;
      if (rowN > 1) ok(a.w >= p.w * 1.45 && ln.every((c, i) => i === fo || c.row !== a.row || (c.w < cells[i].w && c.w >= cells[i].w * 0.5 - 1)), lt + `: focused width ${a.w} vs plain ${p.w}`); else near(a.w, p.w, 1e-9, lt + ': a lone cell keeps its width');
      if (rowsN > 1) ok(a.h >= p.h * 1.45 && ln.every((c, i) => c.row === a.row || (c.h < cells[i].h && c.h >= cells[i].h * 0.5 - 1)), lt + `: focused height ${a.h} vs plain ${p.h}`); else near(a.h, p.h, 1e-9, lt + ': a single row keeps its height');
      if (rowN >= 3) near(a.w / p.w, 1.9, 0.02, lt + ': factor 1.9 on the width'); if (rowsN >= 3) near(a.h / p.h, 1.9, 0.02, lt + ': factor 1.9 on the height');
      // the pointer never falls out: wherever it is inside the focused cell of one lens, pointing there keeps or grows that cell
      for (let other = 0; other < n; other++) { const b = KC.lens(n, box, gap, other)[fo]; if (!(a.x <= b.x + 1e-9 && a.y <= b.y + 1e-9 && a.x + a.w >= b.x + b.w - 1e-9 && a.y + a.h >= b.y + b.h - 1e-9)) { ok(false, lt + `: cell ${fo} under lens ${other} is not inside its own focused rectangle`); break; } }
    }
    ok(JSON.stringify(KC.lens(n, box, gap, -1)) === JSON.stringify(cells) && JSON.stringify(KC.lens(n, box, gap, n)) === JSON.stringify(cells) && JSON.stringify(KC.lens(n, box, gap, 0, 1)) === JSON.stringify(cells.map((c, i) => ({ ...c, focus: i === 0 }))), tag + ': focus -1, out of range, or factor 1 give the plain grid');
  }
  ok(KC.grid(0, BOX).length === 0 && KC.grid(-3, BOX).length === 0 && KC.grid(NaN, BOX).length === 0 && KC.grid(9, BOX)[1].x - (KC.grid(9, BOX)[0].x + KC.grid(9, BOX)[0].w) === 8, 'grid with nothing; default gap 8');
  const big = KC.lens(9, BOX, 8, 4, 1.4)[4], plain = KC.grid(9, BOX, 8)[4]; near(big.w / plain.w, 1.4, 0.02, 'lens factor argument');
  finite([KC.grid(20, BOX), KC.grid(25, BOX, 4), KC.lens(17, BOX, 8, 16), KC.grid(5, { x: 0, y: 0, w: 10, h: 10 }, 8), KC.grid(4, null)], 'grid edge cases'); ok(KC.grid(20, BOX).length === 20 && KC.grid(25, BOX).filter((c) => c.row === 0).length === 5, 'grid beyond 16 keeps going');
}

// ---------------------------------------------------------------- payoff
{
  const box = { x: 60, y: 500, w: 380, h: 190 }, mk = (fn, a, b, m, today) => Array.from({ length: m + 1 }, (_, k) => { const px = a + ((b - a) * k) / m; return { px, atExpiry: fn(px), today: today ? today(px) : fn(px) * 0.8 + 20 }; });
  const call = (px) => (Math.max(0, px - 185) - 4.2) * 100, condor = (px) => (2.1 - Math.max(0, 180 - px) + Math.max(0, 175 - px) - Math.max(0, px - 190) + Math.max(0, px - 195)) * 100;
  const pc = KC.payoff(mk(call, 165, 205, 80), box); finite(pc, 'payoff call');
  ok(['expiry', 'today', 'profit', 'loss'].every((k) => typeof pc[k] === 'string' && pc[k].length) && ['x', 'y', 'pxAt', 'at'].every((k) => typeof pc[k] === 'function'), 'payoff shape');
  ok(pc.breakevens.length === 1 && Math.abs(pc.breakevens[0].px - 189.2) < 1e-3 && Math.abs(pc.breakevens[0].x - pc.x(189.2)) < 0.06, 'long call breakeven is strike + premium: ' + JSON.stringify(pc.breakevens));
  near(pc.zeroY, pc.y(0), 0.06, 'zeroY'); near(pc.x(165), box.x, 1e-9, 'payoff x at the left edge'); near(pc.x(205), box.x + box.w, 1e-9, 'payoff x at the right edge'); near(pc.pxAt(pc.x(192.3)), 192.3, 1e-9, 'pxAt(x(px))');
  ok(pc.pxAt(box.x - 50) === 165 && pc.pxAt(box.x + box.w + 50) === 205, 'pxAt clamps to the price range');
  const ep = points(pc.expiry); ok(ep.length === 81 && ep.every((p) => p.y >= box.y - 0.06 && p.y <= box.y + box.h + 0.06 && p.x >= box.x - 0.06 && p.x <= box.x + box.w + 0.06) && points(pc.today).length === 81, 'payoff curves stay inside the box');
  ok(pc.y(1) < pc.y(0) && pc.profit.endsWith('Z') && pc.loss.endsWith('Z') && points(pc.profit).every((p) => p.y <= pc.zeroY + 1e-9) && points(pc.loss).every((p) => p.y >= pc.zeroY - 1e-9), 'profit is the area above zero, loss the area below');
  ok(points(pc.profit).some((p) => Math.abs(p.x - pc.breakevens[0].x) < 0.06 && p.y === pc.zeroY) && points(pc.loss).some((p) => Math.abs(p.x - pc.breakevens[0].x) < 0.06 && p.y === pc.zeroY), 'both areas turn at the breakeven');
  const area = (d) => { const p = points(d); let s = 0; for (let i = 0; i < p.length; i++) { const q = p[(i + 1) % p.length]; s += p[i].x * q.y - q.x * p[i].y; } return Math.abs(s) / 2; };
  const want = (fn, sign) => { let s = 0; const m = 4000; for (let k = 0; k < m; k++) { const v = fn(165 + (40 * (k + 0.5)) / m) * sign; if (v > 0) s += v * (40 / m); } return s * Math.abs(pc.x(1) - pc.x(0)) * Math.abs(pc.y(1) - pc.y(0)); };
  near(area(pc.profit), want(call, 1), want(call, 1) * 0.01 + 2, 'profit area size'); near(area(pc.loss), want(call, -1), want(call, -1) * 0.01 + 2, 'loss area size');
  const pk = KC.payoff(mk(condor, 168, 200, 80), box); finite(pk, 'payoff condor');
  ok(pk.breakevens.length === 2 && Math.abs(pk.breakevens[0].px - 177.9) < 1e-3 && Math.abs(pk.breakevens[1].px - 192.1) < 1e-3 && pk.breakevens[0].x < pk.breakevens[1].x, 'iron condor breakevens: ' + JSON.stringify(pk.breakevens));
  for (const p of [pc, pk]) {
    ok(p.yTicks.length >= 2 && p.yTicks.every((t, i) => (!i || Math.abs(t.y - p.yTicks[i - 1].y) >= 24 - 1e-9) && Math.abs(t.y - p.y(t.v)) < 0.06 && t.y >= box.y + 5.9 && t.y <= box.y + box.h - 5.9 && typeof t.label === 'string'), 'payoff y ticks: ' + JSON.stringify(p.yTicks));
    ok(p.xTicks.length >= 2 && p.xTicks.every((t, i) => (!i || t.x - p.xTicks[i - 1].x >= 56 - 1e-9) && Math.abs(t.x - p.x(t.px)) < 0.06 && t.x >= box.x + 11.9 && t.x <= box.x + box.w - 11.9), 'payoff x ticks: ' + JSON.stringify(p.xTicks));
    ok(p.yTicks.some((t) => t.v === 0 && t.label === '0') && p.yTicks.every((t) => (t.v > 0 ? t.label[0] === '+' : t.v < 0 ? t.label[0] === '\u2212' : true)), 'payoff y labels are signed');
  }
  const h = pc.at(pc.x(195)); ok(Math.abs(h.px - 195) < 1e-9 && Math.abs(h.atExpiry - call(195)) < 1e-6 && Math.abs(h.today - (call(195) * 0.8 + 20)) < 1e-6 && Math.abs(h.yExpiry - pc.y(call(195))) < 0.06 && Math.abs(h.x - pc.x(195)) < 0.06, 'payoff.at reads the curves under the pointer'); finite([h, pc.at(-1e6), pc.at(1e6), pc.at(NaN)], 'payoff.at');
  const mid = pc.at(pc.x(187.25)); near(mid.atExpiry, call(187.25), 1e-6, 'payoff.at interpolates between samples');
  // touching zero, all profit, all loss, missing today, 0 / 1 / 2 points, unsorted points
  const touch = KC.payoff([{ px: 1, atExpiry: -5, today: 0 }, { px: 2, atExpiry: 0, today: 0 }, { px: 3, atExpiry: 5, today: 0 }, { px: 4, atExpiry: 0, today: 0 }, { px: 5, atExpiry: 5, today: 0 }], box); ok(touch.breakevens.length === 1 && touch.breakevens[0].px === 2, 'a sample exactly on zero is one breakeven when the sign changes, none when it only touches: ' + JSON.stringify(touch.breakevens));
  const up = KC.payoff(mk((px) => px - 100, 150, 200, 20), box), dn = KC.payoff(mk((px) => 100 - px, 150, 200, 20), box); ok(up.loss === '' && up.profit !== '' && dn.profit === '' && dn.loss !== '' && !up.breakevens.length && !dn.breakevens.length, 'all profit / all loss'); finite([up, dn], 'payoff one-sided');
  const noT = KC.payoff([{ px: 1, atExpiry: -5 }, { px: 2, atExpiry: 5 }], box); ok(noT.today === '' && noT.expiry !== '' && noT.breakevens.length === 1 && Math.abs(noT.breakevens[0].px - 1.5) < 1e-9, 'payoff without a today curve'); finite(noT, 'payoff without today');
  const p0 = KC.payoff([], box), p1 = KC.payoff([{ px: 180, atExpiry: 50, today: 20 }], box), pn = KC.payoff(null, box); ok(p0.expiry === '' && p0.profit === '' && !p0.breakevens.length && !p0.xTicks.length && p1.expiry === '' && pn.loss === '', 'payoff with 0 and 1 points'); finite([p0, p1, pn, p0.at(100), p1.at(100), p0.x(5), p0.y(5), p0.pxAt(70), KC.payoff(mk(() => 0, 1, 2, 4), box), KC.payoff(mk(call, 165, 205, 8), { x: 0, y: 0, w: 0, h: 0 })], 'payoff edge cases');
  const sh = mk(call, 165, 205, 20), un = sh.slice().reverse(); ok(KC.payoff(un, box).expiry === KC.payoff(sh, box).expiry && un[0].px === 205, 'payoff sorts a copy of the points');
}

// ---------------------------------------------------------------- depth
{
  const book = { bids: [{ px: 184.34, size: 300, mm: 'ARCA' }, { px: 184.33, size: 500, mm: 'NSDQ' }, { px: 184.32, size: 200, mm: 'BATS' }], asks: [{ px: 184.36, size: 100, mm: 'EDGX' }, { px: 184.37, size: 900, mm: 'IEX' }, { px: 184.38, size: 400, mm: 'MEMX' }] };
  const d = KC.depth(book); finite(d, 'depth');
  ok(d.spread === 0.02 && d.mid === 184.35 && d.maxCum === 1400 && d.bids.map((r) => r.cum).join() === '300,800,1000' && d.asks.map((r) => r.cum).join() === '100,1000,1400', 'depth totals: ' + JSON.stringify([d.spread, d.mid, d.maxCum]));
  ok(d.asks[2].w === 1 && Math.abs(d.bids[2].w - 1000 / 1400) < 0.001 && Math.abs(d.bids[0].w - 300 / 1400) < 0.001 && d.bids.concat(d.asks).every((r) => r.w >= 0 && r.w <= 1) && d.bids[0].mm === 'ARCA', 'depth widths by cumulative size');
  const s = KC.depth(book, { by: 'size' }); ok(s.asks[1].w === 1 && Math.abs(s.bids[1].w - 500 / 900) < 0.001 && s.maxCum === 1400, 'depth widths by size');
  const mixed = KC.depth({ bids: book.bids.slice().reverse(), asks: book.asks.slice().reverse() }); ok(mixed.bids[0].px === 184.34 && mixed.asks[0].px === 184.36 && mixed.bids.every((r, i) => !i || r.px < mixed.bids[i - 1].px) && mixed.asks.every((r, i) => !i || r.px > mixed.asks[i - 1].px) && mixed.asks[2].cum === 1400, 'depth puts the best price first');
  ok(book.bids[0].w === undefined && book.bids[0].px === 184.34, 'depth must not change the book');
  const e0 = KC.depth({ bids: [], asks: [] }), e1 = KC.depth(null), e2 = KC.depth({ bids: book.bids }), e3 = KC.depth({ bids: [{ px: 1, size: 0 }], asks: [{ px: 2 }] });
  ok(e0.spread === 0 && e0.mid === 0 && e0.maxCum === 0 && e1.bids.length === 0 && e2.mid === 184.34 && e2.spread === 0 && e3.bids[0].w === 0 && e3.asks[0].mm === '', 'depth with empty sides'); finite([e0, e1, e2, e3], 'depth edge cases');
}

// ---------------------------------------------------------------- dayAxis
{
  const box = { x: 100, y: 800, w: 1200, h: 20 }, a = KC.dayAxis(box); finite(a, 'dayAxis');
  near(a.x(1200), 100, 1e-9, '8:00 PM the evening before is the left edge'); near(a.x(1199), 100 + (1439 / 1440) * 1200, 1e-9, '7:59 PM is the right end'); near(a.x(0), 100 + (240 / 1440) * 1200, 1e-9, 'midnight'); near(a.x(570), 100 + (810 / 1440) * 1200, 1e-9, 'the open at 9:30');
  ok(a.x(1200) < a.x(1439) && a.x(1439) < a.x(0) && a.x(0) < a.x(240) && a.x(240) < a.x(570) && a.x(570) < a.x(960) && a.x(960) < a.x(1199), 'time runs left to right from 8:00 PM to 8:00 PM');
  let e = ''; for (let m = 0; m < 1440 && !e; m++) if (a.minuteAt(a.x(m)) !== m) e = `minuteAt(x(${m})) = ${a.minuteAt(a.x(m))}`; ok(!e, 'dayAxis inverse: ' + e);
  ok(a.minuteAt(-999) === 1200 && a.minuteAt(99999) === 1199, 'minuteAt clamps to the day');
  ok(a.bands.map((z) => z.key).join() === 'early,overnight,pre,regular,after' && a.bands[0].x === 100 && Math.abs(a.bands[4].x + a.bands[4].w - 1300) < 0.06 && a.bands.every((z, i) => z.w > 0 && (!i || Math.abs(z.x - (a.bands[i - 1].x + a.bands[i - 1].w)) < 0.11)), 'default session bands tile the axis: ' + JSON.stringify(a.bands));
  near(a.bands[3].x, a.x(570), 0.06, 'regular band starts at 9:30'); near(a.bands[3].w, (390 / 1440) * 1200, 0.11, 'regular band is 6.5 hours wide');
  const two = KC.dayAxis(box, [{ key: 'early', from: 1200, to: 1260 }, { key: 'overnight', from: 1260, to: 1440 }, { key: 'overnight', from: 0, to: 240 }, { key: 'pre', from: 240, to: 570 }, { key: 'regular', from: 570, to: 960 }, { key: 'after', from: 960, to: 1200 }]);
  ok(JSON.stringify(two.bands) === JSON.stringify(a.bands), 'an overnight session given in two parts is one band');
  const half = KC.dayAxis(box, [{ key: 'pre', from: 240, to: 570 }, { key: 'regular', from: 570, to: 780 }, { key: 'after', from: 780, to: 1020 }]); ok(half.bands.length === 3 && Math.abs(half.bands[2].x + half.bands[2].w - half.x(1020)) < 0.11, 'a half day');
  for (const w of [1200, 640, 300, 120]) { const t = KC.dayAxis({ x: 0, y: 0, w, h: 10 }).ticks; ok(t.length >= 2 && t[0].x === 0 && t[t.length - 1].x === w && t[0].label === '8 PM' && t[t.length - 1].label === '8 PM' && t[0].align === 'start' && t[t.length - 1].align === 'end' && t.every((q, i) => (!i || q.x - t[i - 1].x >= 60 - 0.11 || t.length === 2) && /^\d{1,2} [AP]M$/.test(q.label)), `dayAxis ticks at width ${w}: ` + t.map((q) => q.label).join(' ')); }
  ok(a.ticks.map((t) => t.label).join() === '8 PM,10 PM,12 AM,2 AM,4 AM,6 AM,8 AM,10 AM,12 PM,2 PM,4 PM,6 PM,8 PM', 'dayAxis hour labels: ' + a.ticks.map((t) => t.label).join());
  // the shape of KD.HOURS: {order: [keys], key: {key, start, end}}
  const kdHours = { tz: 'ET', order: ['early', 'overnight', 'pre', 'regular', 'after'], early: { key: 'early', label: 'Early', start: 1200, end: 1260 }, overnight: { key: 'overnight', label: 'Overnight', start: 1260, end: 240 }, pre: { key: 'pre', start: 240, end: 570 }, regular: { key: 'regular', start: 570, end: 960 }, after: { key: 'after', start: 960, end: 1200 } };
  ok(JSON.stringify(KC.dayAxis(box, kdHours).bands) === JSON.stringify(a.bands), 'dayAxis must read the KD.HOURS shape: ' + JSON.stringify(KC.dayAxis(box, kdHours).bands));
  const halfDay = KC.dayAxis(box, { order: ['pre', 'regular', 'after'], pre: { key: 'pre', start: 240, end: 570 }, regular: { key: 'regular', start: 570, end: 780 }, after: { key: 'after', start: 780, end: 1020 } });
  ok(halfDay.bands.map((z) => z.key).join() === 'pre,regular,after' && Math.abs(halfDay.bands[1].x + halfDay.bands[1].w - halfDay.x(780)) < 0.11 && Math.abs(halfDay.bands[2].x + halfDay.bands[2].w - halfDay.x(1020)) < 0.11, 'a half day in the KD.HOURS shape: ' + JSON.stringify(halfDay.bands));
  finite([KC.dayAxis(box, { order: ['x', 'pre'], pre: { key: 'pre', start: 240 } }), KC.dayAxis(box, {}), KC.dayAxis(box, 'pre'), KC.dayAxis(box, [null, { key: 'a' }, { key: 'b', from: 0, to: 60 }])], 'dayAxis with broken hours');
  ok(KC.dayAxis(box, [null, { key: 'a' }, { key: 'b', from: 0, to: 60 }]).bands.length === 1 && KC.dayAxis(box, {}).bands.length === a.bands.length, 'broken entries are skipped; nothing usable gives the default day');
  finite([KC.dayAxis(null), KC.dayAxis({ x: 0, y: 0, w: 0, h: 0 }), KC.dayAxis(box, []), KC.dayAxis({ x: 0, y: 0, w: 0, h: 0 }).minuteAt(5), KC.dayAxis(box).x(NaN)], 'dayAxis edge cases');
}

// ---------------------------------------------------------------- the data kit's own data, when it is there
let withKD = false;
{
  const kd = path.join(__dirname, 'keel-data.js');
  if (fs.existsSync(kd)) {
    const KD = new Function(fs.readFileSync(kd, 'utf8') + '; return KD;')(); withKD = true;
    // every symbol that has bars (indices without volume and symbols with a thin book included), at most 60 to keep the run short
    const syms = Object.keys(KD.SY).filter((s) => typeof KD.SY[s].last === 'number' && KD.bars(s, '5m').length > 0).slice(0, 60);
    ok(syms.length >= 10, 'the data kit has only ' + syms.length + ' symbols with bars');
    for (const sym of syms) for (const iv of ['1m', '5m', '15m', '30m', '1h', '4h', '1D', '1W', '1M']) {
      const bars = KD.bars(sym, iv, { count: iv === '5m' ? 400 : 160 }), dp = KD.fmt.dp ? KD.fmt.dp(sym) : 2;
      const f = checkFrame(`KD ${sym} ${iv}`, bars, BOX, { interval: iv, ma: [20, 50], dp, dayLabel: KD.fmt.dayShort });
      ok(bars.length > 0 && f.xTicks.length > 0, `KD ${sym} ${iv}: ${bars.length} bars, ${f.xTicks.length} time ticks`);
      let e = ''; for (let i = 0; i < bars.length && !e; i++) { const t = KC.timeAt(bars, i); if (KC.indexAtTime(bars, t.day, t.minute) !== i) e = `bar ${i} (${t.day} ${t.minute}) finds ${KC.indexAtTime(bars, t.day, t.minute)}`; } ok(!e, `KD ${sym} ${iv}: ` + e);
      finite([KC.mini(bars, { x: 0, y: 0, w: 220, h: 120 }, { prevClose: KD.SY[sym].prevClose }), KC.readout(bars, bars.length - 1, { dp }), KC.spark(KD.spark ? KD.spark(sym) : [], 96, 28, { base: KD.SY[sym].prevClose })], `KD ${sym} ${iv} mini / readout / spark`);
    }
    const sym = syms[0], five = KD.bars(sym, '5m', { count: 300 });
    for (const iv of ['1m', '15m', '30m', '1h', '4h', '1D']) {
      const other = KD.bars(sym, iv, { count: 400 }), len = IVLEN[iv] || 1440; let hit = 0;
      for (const q of five.slice(-60)) { const j = KC.indexAtTime(other, q.day, q.minute); if (j >= 0 && other[j].day === q.day && (len === 1440 || (other[j].session === q.session && other[j].minute <= q.minute && q.minute < other[j].minute + len))) hit++; }
      ok(hit === 60, `KD crosshair sync 5m -> ${iv}: only ${hit} of 60 moments found in the bar that holds them`);
    }
    // the countdown must agree with the bar the data kit is building right now
    const now = KD.NOW.minute, sessEnd = KD.sessionInfo ? KD.sessionInfo(now).closesAtMinute : 960;
    for (const s of syms.slice(0, 4)) for (const iv of Object.keys(IVLEN)) {
      const list = KD.bars(s, iv), lastBar = list[list.length - 1], end = Math.min(lastBar.minute + IVLEN[iv], sessEnd), t = KC.countdown(iv, now).split(':').map(Number), mins = t.length === 3 ? t[0] * 60 + t[1] : t[0];
      ok(lastBar.day === 0 && KC.indexAtTime(list, 0, end - 0.01) === list.length - 1 && KC.indexAtTime(list, 0, end) === -1, `KD ${s} ${iv}: the last bar (from ${lastBar.minute}) must end at ${end}`);
      // KD.bars stops before `now`, so a bar that starts exactly now (1m) is not in the list yet; every other interval has a bar in the making
      if (end > now) ok(mins === end - now && t[t.length - 1] === 0 && KC.indexAtTime(list, 0, now) === list.length - 1, `KD ${s} ${iv}: countdown ${KC.countdown(iv, now)} but the bar that started at ${lastBar.minute} ends at ${end}`);
      else ok(mins === IVLEN[iv] && KC.indexAtTime(list, 0, now) === -1, `KD ${s} ${iv}: a new bar starts now: ${KC.countdown(iv, now)}`);
    }
    ok(KC.countdown('1D', now) === Math.floor((960 - now) / 60) + 'h ' + String((960 - now) % 60).padStart(2, '0') + 'm', 'KD countdown to the close: ' + KC.countdown('1D', now));
    // the same formats as the data kit, so numbers on a board read alike
    for (const [v, dp] of [[1234.5, 2], [-0.25, 2], [0, 2], [6842.1, 1], [0.0042, 4], [-1e6, 0]]) ok(KC.fmt(v, dp) === KD.fmt.n(v, dp), `KC.fmt(${v}, ${dp}) = ${KC.fmt(v, dp)} but KD.fmt.n gives ${KD.fmt.n(v, dp)}`);
    { const i = five.length - 7, r = KC.readout(five, i, { dp: 2 }); ok(r.time === five[i].label && r.vol === KD.fmt.vol(five[i].v) && r.c === KD.fmt.n(five[i].c, 2), 'KD readout uses the bar label and the data kit formats: ' + JSON.stringify(r)); }
    // labels: intraday bars carry clock times, daily and weekly bars a date, monthly bars month and year (the major ticks rely on it)
    ok(/^\d{1,2}:\d\d [AP]M$/.test(five[0].label) && /^[A-Z][a-z]{2} \d{1,2}$/.test(KD.bars(sym, '1D')[0].label) && /^[A-Z][a-z]{2} \d{1,2}$/.test(KD.bars(sym, '1W')[0].label) && /^[A-Z][a-z]{2} \d{4}$/.test(KD.bars(sym, '1M')[0].label), 'KD bar labels changed their format: ' + [five[0].label, KD.bars(sym, '1D')[0].label, KD.bars(sym, '1W')[0].label, KD.bars(sym, '1M')[0].label].join(' | '));
    { const d1 = KC.frame(KD.bars(sym, '1D'), BOX, { interval: '1D' }), m1 = KC.frame(KD.bars(sym, '1M', { count: 120 }), BOX, { interval: '1M' }), h1 = KC.frame(KD.bars(sym, '1h', { count: 200 }), BOX, { interval: '1h', dayLabel: KD.fmt.dayShort });
      ok(d1.xTicks.filter((t) => t.major).length >= 3 && d1.xTicks.filter((t) => t.major).every((t) => /^[A-Z][a-z]{2} [1-5]$/.test(t.label)), 'KD 1D: major ticks are the first trading days of the months: ' + d1.xTicks.map((t) => t.label).join(' '));
      ok(m1.xTicks.filter((t) => t.major).length >= 1 && m1.xTicks.length >= 5 && m1.xTicks.filter((t) => t.major).every((t) => /^Jan \d{4}$/.test(t.label)), 'KD 1M: major ticks are the Januaries: ' + m1.xTicks.map((t) => t.label).join(' '));
      const lastSep = h1.seps[h1.seps.length - 1]; ok(!!lastSep && lastSep.label === KD.fmt.dayShort(0) && h1.xTicks.some((t) => t.major && t.label === lastSep.label), 'KD 1h: today must carry its label: ' + JSON.stringify(h1.seps.slice(-3)));
      // KD counts the evening session to the calendar day it starts on: a day turns at midnight
      const turn = KD.bars(sym, '5m', { count: 400 }).find((q, i, l) => i && q.day !== l[i - 1].day); ok(!!turn && turn.minute === 0 && turn.session === 'overnight', 'KD calendar days turn at midnight: ' + JSON.stringify(turn));
      // a trade date starts at 8:00 PM the evening before: the chart's day separator sits there, labelled with the trade date
      const b15 = KD.bars(sym, '15m', { count: 200 }), tt = b15.find((q, i, l) => i && q.tradeDay !== l[i - 1].tradeDay), f15 = KC.frame(b15, { x: 0, y: 0, w: 2000, h: 400 }, { interval: '15m' });
      ok(!!tt && tt.minute === 1200 && tt.session === 'early' && tt.tradeDay === tt.day + 1, 'KD trade dates turn at 8:00 PM: ' + JSON.stringify(tt));
      ok(f15.seps.length > 0 && f15.seps.every((s) => { const q = b15[f15.indexAt(s.x + f15.step / 2)]; return q.minute === 1200 || (q.minute === 1080 && q.session === 'early'); }) && f15.seps[f15.seps.length - 1].label === 'Today', 'KD day separators at 8:00 PM (Sunday 6:00 PM), the last labelled Today: ' + JSON.stringify(f15.seps.map((s) => { const q = b15[f15.indexAt(s.x + f15.step / 2)]; return q.day + '/' + q.minute + ' ' + s.label; })));
    }
    const f = KC.frame(five, BOX, { interval: '5m' });
    if (KD.volumeProfile) { const pr = KC.profile(KD.volumeProfile(sym, 0), f, 120); finite(pr, 'KD profile'); ok(pr.rows.length > 0 && pr.rows.some((r) => r.poc), 'KD volume profile has rows on screen and a point of control'); }
    if (KD.depth) for (const s of syms) {
      const d = KC.depth(KD.depth(s)); finite(d, 'KD depth ' + s);
      // a full book, a top-of-book-only book (one row a side) or no book at all (an index)
      if (d.bids.length && d.asks.length) ok(d.spread > 0 && d.bids[0].px < d.asks[0].px && d.bids[d.bids.length - 1].w <= 1 && Math.max(d.bids[d.bids.length - 1].w, d.asks[d.asks.length - 1].w) === 1, 'KD depth ' + s);
      else ok(d.spread === 0 && d.bids.concat(d.asks).every((r) => r.w >= 0 && r.w <= 1), 'KD depth with an empty side ' + s);
    }
    if (KD.templates && KD.payoff) { const last = KD.SY[sym].last; for (const t of [].concat(KD.templates(sym))) { const legs = t.legs || t; if (!Array.isArray(legs)) continue; const p = KC.payoff(KD.payoff(legs, last * 0.85, last * 1.15), { x: 60, y: 500, w: 380, h: 190 }); finite(p, 'KD payoff ' + (t.name || '')); ok(p.expiry !== '' && p.xTicks.length >= 2, 'KD payoff ' + (t.name || '') + ' draws'); } }
    if (KD.HOURS) { const a = KC.dayAxis({ x: 0, y: 0, w: 1200, h: 20 }, KD.HOURS), d = KC.dayAxis({ x: 0, y: 0, w: 1200, h: 20 }); finite(a, 'KD dayAxis'); ok(JSON.stringify(a.bands) === JSON.stringify(d.bands) && a.bands.map((z) => z.key).join() === 'early,overnight,pre,regular,after', 'KD.HOURS must give the standard day: ' + JSON.stringify(a.bands)); }
  }
}

if (fails.length) { console.log(fails.length + ' FAILED of ' + count + ' checks'); for (const f of fails) console.log('  - ' + f); process.exit(1); }
console.log('all passed (' + count + ' checks)' + (withKD ? '' : '  [kit/keel-data.js not found: synthetic bars only]'));
