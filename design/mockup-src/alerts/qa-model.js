/* r13/alerts/qa-model.js : the model of board Q-A-Add (adding an alert, and what happens after it sounds).
   Spec: r13/ALERTS.md (sections 2, 3, 4.1, 6 and 9). Figures come from KD (kit/v11/keel-data.js); the price path after 1:52 PM is
   this board's own script. Global QA. Pure functions only: the board keeps the state. */
const QA = (() => {
const F = KD.fmt, cx = KU.cx;
const r2 = (v) => Math.round(v * 100) / 100;
const n2 = (v) => F.n(v, 2), n1 = (v) => F.n(v, 1);
const hm = (m) => F.hm(m);
const TICK = 0.01;
const snap = (v, t) => { t = t || TICK; return +(Math.round(v / t + 1e-9) * t).toFixed(2); };
const ceilTick = (v, t) => { t = t || TICK; return +(Math.ceil(v / t - 1e-9) * t).toFixed(2); };
const dol = (t) => String(t).replace(/^\s*([\u2212+\-]?)\s*\$?/, '$1$');
const money = (v) => (v < 0 ? '\u2212' : v > 0 ? '+' : '') + F.n(Math.abs(v), 2);

// ── the board's clock and price script (NVDA after 1:52 PM; the board's own, said so in the margin)
const NOW_M = 832;
const PATH = [
  { m: 833, px: 185.02 }, { m: 836, px: 184.86 }, { m: 841, px: 185.10 }, { m: 843, px: 184.88 }, { m: 844, px: 185.06 },
];
const minuteAt = (k) => (k > 0 ? PATH[k - 1].m : NOW_M);
const nvdaAt = (k) => (k > 0 ? PATH[k - 1].px : KD.quote('NVDA', 0).last);

// the quote of a symbol at step k (NVDA follows the script: bid = last, ask one tick higher)
const quote = (sym, k) => {
  const q = KD.quote(sym, 0);
  if (sym !== 'NVDA' || !k) return Object.assign({}, q);
  const p = nvdaAt(k), chg = r2(p - q.prevClose);
  return Object.assign({}, q, { last: p, bid: p, ask: r2(p + 0.01), chg, chgPct: r2((chg / q.prevClose) * 100) });
};

// ── trading hours (HOURS-SPEC through KD): today's segments and the next trade date
const NEXT = KD.dayInfo(3);                // Mon, Dec 7: starts Fri 8:00 PM
const SESS = [['early', 'Early'], ['overnight', 'Overnight'], ['pre', 'Pre-market'], ['regular', 'Regular'], ['after', 'After-hours'], ['weekend', 'Weekend']];
const HOURS = [
  { id: 'reg', label: 'Regular Hours', text: '9:30 AM to 4:00 PM ET', sess: ['regular'] },
  { id: 'ext', label: 'Pre-market to After-hours', text: '4:00 AM to 8:00 PM ET', sess: ['pre', 'regular', 'after'] },
  { id: 'all', label: 'All Sessions', text: 'day and night, weekends too', sess: ['early', 'overnight', 'pre', 'regular', 'after', 'weekend'] },
  { id: 'custom', label: 'Choose Sessions\u2026', text: '', sess: null },
];
const hoursOf = (id) => HOURS.find((h) => h.id === id) || HOURS[1];
const sessOf = (a) => (a.hours === 'custom' ? SESS.map((s) => s[0]).filter((k) => a.sess && a.sess[k]) : hoursOf(a.hours).sess);
const sessName = (k) => (SESS.find((s) => s[0] === k) || [k, k])[1];
const joinAnd = (xs) => (xs.length < 2 ? xs.join('') : xs.slice(0, -1).join(', ') + ' and ' + xs[xs.length - 1]);
// the first moment of the next trade date at which these sessions are open: "Mon 4:00 AM ET"
const nextOpen = (sess) => {
  const s = NEXT.sessions.find((x) => sess.indexOf(x.key) >= 0) || NEXT.sessions[2];
  return (['Fri ', 'Sat ', 'Sun '][s.startDay] || 'Mon ') + hm(s.start) + ' ET';
};
const coverage = (sess) => KD.coverage('regular', 0, 0, NOW_M).map((g) => ({ key: g.key, label: g.label, from: g.from, to: g.to,
  tip: g.label + ' ' + g.startLabel + ' to ' + g.endLabel, covered: sess.indexOf(g.key) >= 0 }));
const hoursText = (a) => {
  if (a.hours !== 'custom') return hoursOf(a.hours).text;
  const s = sessOf(a); return s.length ? joinAnd(s.map(sessName)) : 'no session chosen';
};
const hoursClause = (a, sub) => {
  if (sub.kind === 'acct') return '';
  if (sub.kind === 'pos-opt' || sub.kind === 'opt') return ', in regular hours';
  if (a.hours === 'reg') return ', from 9:30 AM to 4:00 PM ET';
  if (a.hours === 'ext') return ', from 4:00 AM to 8:00 PM ET';
  if (a.hours === 'all') return ', in all sessions';
  const s = sessOf(a); return s.length ? ', in the ' + joinAnd(s.map(sessName)) + (s.length > 1 ? ' sessions' : ' session') : '';
};

// ── subjects: what an alert is about
const POS_NVDA = KD.POSITIONS.find((p) => p.sym === 'NVDA'), POS_PUT = KD.POSITIONS.find((p) => p.kind === 'OPT');
const PUT = KD.chain('TSLA', POS_PUT.expiryId, 0).rows.find((r) => r.strike === POS_PUT.strike).put;
const SUBJECTS = [
  { id: 'NVDA', kind: 'stk', sym: 'NVDA', label: 'NVDA', head: 'Recent' },
  { id: 'AAPL', kind: 'stk', sym: 'AAPL', label: 'AAPL', head: 'Recent' },
  { id: 'TSLA', kind: 'stk', sym: 'TSLA', label: 'TSLA', head: 'Recent' },
  { id: 'posNVDA', kind: 'pos-stk', sym: 'NVDA', label: 'Your NVDA Position', head: 'Your Positions' },
  { id: 'posPut', kind: 'pos-opt', sym: 'TSLA', label: 'TSLA Dec 18 340 Put', head: 'Your Positions' },
  { id: 'acct', kind: 'acct', sym: null, label: 'The Account', head: 'Account' },
];
const subjOf = (id) => SUBJECTS.find((s) => s.id === id) || SUBJECTS[0];
const stopOf = (sym) => KD.ORDERS.find((o) => o.sym === sym && o.side === 'SELL' && /STP/.test(o.type));
const posOf = (sym) => KD.POSITIONS.find((p) => p.sym === sym && p.kind === 'STK');
const ACCT = KD.ACCOUNT;

// live figures of a subject at step k
const live = (sub, k) => {
  const dN = nvdaAt(k) - KD.quote('NVDA', 0).last;
  if (sub.kind === 'acct') return { dayPnl: r2(ACCT.dayPnl + dN * 600), netLiq: r2(ACCT.netLiq + dN * 600), cushion: ACCT.cushion };
  if (sub.kind === 'pos-opt') return { q: quote('TSLA', k), opt: PUT, unreal: POS_PUT.unrealized, day: POS_PUT.dayPnl };
  const q = quote(sub.sym, k);
  if (sub.kind === 'pos-stk') return { q, unreal: r2((q.last - POS_NVDA.avg) * POS_NVDA.qty), day: r2(POS_NVDA.dayPnl + dN * 600) };
  return { q };
};

// ── indicators on the trade date's bars (Keel computes these; reqHistoricalData TRADES)
const IVS = [['1m', '1-Minute'], ['5m', '5-Minute'], ['15m', '15-Minute'], ['1h', '1-Hour'], ['1D', 'Day']];
const ema = (xs, n) => { const k = 2 / (n + 1); let e = null; return xs.map((x) => (e = e == null ? x : x * k + e * (1 - k))); };
const sma = (xs, n) => xs.map((x, i) => (i < n - 1 ? null : xs.slice(i - n + 1, i + 1).reduce((a, b) => a + b, 0) / n));
const ind = (sym, iv) => {
  const b = KD.bars(sym, iv, iv === '1D' ? { count: 60 } : {}), c = b.map((x) => x.c), last = c.length - 1;
  const m20 = sma(c, 20)[last], e20 = ema(c, 20)[last];
  const mac = ema(c, 12).map((v, i) => v - ema(c, 26)[i]), sig = ema(mac, 9);
  let g = 0, l = 0; for (let i = Math.max(1, c.length - 14); i <= last; i++) { const d = c[i] - c[i - 1]; if (d > 0) g += d; else l -= d; }
  const rsi = l === 0 ? 100 : 100 - 100 / (1 + g / l);
  const w = c.slice(-20), mean = w.reduce((a, v) => a + v, 0) / w.length, sd = Math.sqrt(w.reduce((a, v) => a + (v - mean) * (v - mean), 0) / w.length);
  let K = 50, D = 50; b.forEach((x, i) => { const s = b.slice(Math.max(0, i - 8), i + 1), hi = Math.max(...s.map((y) => y.h)), lo = Math.min(...s.map((y) => y.l)); const rsv = hi === lo ? 50 : ((x.c - lo) / (hi - lo)) * 100; K = (2 * K + rsv) / 3; D = (2 * D + K) / 3; });
  return { close: c[last], m20, e20, macd: mac[last], sig: sig[last], rsi, up: mean + 2 * sd, lo: mean - 2 * sd, K, D, J: 3 * K - 2 * D };
};

// ── the conditions (r13/ALERTS.md 4.1): one flat menu with headings, filtered by the subject (2.4)
// tokens: pop-ups [{key, opts: [[id, label]]}] shown after the condition, before or after the value field
const DIR = [['up', 'Up'], ['down', 'Down'], ['either', 'Up or Down']];
const IND_TOK = [{ key: 'iv', lead: 'on', opts: IVS.slice(0, 4), def: '5m', line2: true }, { key: 'when', opts: [['close', 'When a Bar Closes'], ['live', 'Live']], line2: true }];
const CONDS = {
  price: { label: 'Price', group: 'Price', family: 'price', untested: false },
  prevClose: { label: 'Crosses the Previous Close', group: 'Price', family: 'price', noValue: true },
  dayMove: { label: 'Day Move', group: 'Move', family: 'move', unit: '%', def: '3.0', chips: ['1', '2', '3', '5', '10'], toks: [{ key: 'dir', opts: DIR }] },
  fastMove: { label: 'Fast Move', group: 'Move', family: 'move', unit: '%', def: '1.0', chips: ['1', '2', '3', '5', '10'], toks: [{ key: 'dir', opts: DIR.slice(0, 2) }, { key: 'win', opts: [['5', 'in 5 Minutes'], ['3', 'in 3 Minutes']] }] },
  volume: { label: 'Day Volume', group: 'Volume and Book', family: 'volume', def: '2.0', unitTok: { key: 'vunit', opts: [['x', '\u00d7 Usual'], ['sh', 'Shares']] }, chips: ['0.5', '1', '2'] },
  turnover: { label: 'Turnover', group: 'Volume and Book', family: 'volume', def: '40', pre: '$', unit: 'billion', chips: ['20', '40', '60'], untested: true },
  size: { label: 'Size at Bid or Ask', group: 'Volume and Book', family: 'size', def: '5,000', unit: 'shares', chips: ['1,000', '5,000', '10,000'], toks: [{ key: 'side', opts: [['bid', 'At the Bid'], ['ask', 'At the Ask']] }], untested: true },
  ma: { label: 'Moving Average', group: 'Indicators', family: 'ind', noValue: true, toks: [{ key: 'sig', opts: [['above', 'Price Crosses Above MA 20'], ['below', 'Price Crosses Below MA 20']] }].concat(IND_TOK) },
  ema: { label: 'EMA', group: 'Indicators', family: 'ind', noValue: true, toks: [{ key: 'sig', opts: [['above', 'Price Crosses Above EMA 20'], ['below', 'Price Crosses Below EMA 20']] }].concat(IND_TOK) },
  macd: { label: 'MACD', group: 'Indicators', family: 'ind', noValue: true, toks: [{ key: 'sig', opts: [['up', 'MACD (12, 26, 9) Crosses Up'], ['down', 'MACD (12, 26, 9) Crosses Down']] }].concat(IND_TOK) },
  rsi: { label: 'RSI', group: 'Indicators', family: 'ind', def: '70', toks: [{ key: 'sig', opts: [['above', 'RSI 14 Rises Above'], ['below', 'RSI 14 Falls Below']] }].concat(IND_TOK), chips: ['30', '70', '80'] },
  kdj: { label: 'KDJ', group: 'Indicators', family: 'ind', noValue: true, toks: [{ key: 'sig', opts: [['up', 'K Crosses Above D (9, 3, 3)'], ['down', 'K Crosses Below D (9, 3, 3)']] }].concat(IND_TOK) },
  boll: { label: 'Bollinger Bands', group: 'Indicators', family: 'ind', noValue: true, toks: [{ key: 'sig', opts: [['up', 'Price Closes Above the Upper Band'], ['down', 'Price Closes Below the Lower Band']] }].concat(IND_TOK) },
  halt: { label: 'Trading Halted or Resumed', group: 'Events', family: 'event', noValue: true, toks: [{ key: 'hr', opts: [['halt', 'Halted'], ['resume', 'Resumed']] }], untested: true },
  news: { label: 'New Headline', group: 'Events', family: 'event', noValue: true, dim: 'No news providers on this login' },
  near: { label: 'Stock Near the Strike or Breakeven', group: 'Option', family: 'near', unit: '%', def: '1.0', pre: 'within', chips: ['1', '2', '3', '5'], toks: [{ key: 'to', opts: [['strike', 'the Strike'], ['be', 'Breakeven']] }] },
  delta: { label: 'Delta', group: 'Option', family: 'delta', def: '0.50', pre: 'past', chips: ['0.30', '0.40', '0.50', '0.70'] },
  posPnl: { label: 'Position P&L', group: 'Position', family: 'pnl', def: '\u22122,000', toks: [{ key: 'pk', opts: [['unreal', 'Unrealized'], ['today', 'Today']] }, { key: 'side', opts: [['below', 'Falls Below'], ['above', 'Rises Above']] }] },
  acctPnl: { label: 'Account Day P&L', group: 'Account', family: 'pnl', def: '\u22122,500', toks: [{ key: 'side', opts: [['below', 'Falls Below'], ['above', 'Rises Above']] }], chips: ['\u22122,500', '\u22125,000', '+5,000', '+10,000'] },
  cushion: { label: 'Margin Cushion', group: 'Account', family: 'cushion', def: '15', pre: 'below', unit: '%', chips: ['10', '15', '20', '25'] },
};
const STK = [['Price', ['price', 'prevClose']], ['Move', ['dayMove', 'fastMove']], ['Volume and Book', ['volume', 'turnover', 'size']], ['Indicators', ['ma', 'ema', 'macd', 'rsi', 'kdj', 'boll']], ['Events', ['halt', 'news']]];
const OPT = [['Price', ['price']], ['Option', ['near', 'delta']], ['Move', ['dayMove', 'fastMove']], ['Volume and Book', ['volume', 'size']], ['Indicators (intraday bars only)', ['ma', 'ema', 'macd', 'rsi', 'kdj', 'boll']], ['Events', ['halt']]];
const condMenu = (sub) => sub.kind === 'acct' ? [['Account', ['acctPnl', 'cushion']]]
  : sub.kind === 'pos-opt' ? [['Position', ['posPnl']]].concat(OPT)
  : sub.kind === 'pos-stk' ? [['Position', ['posPnl']]].concat(STK) : STK;
const condsOf = (sub) => condMenu(sub).reduce((a, g) => a.concat(g[1]), []);
const condCount = (sub) => condsOf(sub).length;

// default value text of a condition for a subject
const roundStep = (v) => (v >= 50 ? 1 : v >= 10 ? 0.5 : 0.05);
const roundTo = (v, s) => +(Math.round(v / s) * s).toFixed(2);
const defText = (cond, sub, k) => {
  const c = CONDS[cond];
  if (cond === 'price') { const L = live(sub, k); const base = sub.kind === 'pos-opt' ? L.opt.mid : L.q.last; return n2(roundTo(base * 1.03, roundStep(base))); }
  if (cond === 'posPnl') return sub.kind === 'pos-opt' ? '\u2212500' : '\u22122,000';
  if (cond === 'size' && sub.kind === 'pos-opt') return '100';
  return c.def || '';
};
const parse = (t) => { const s = String(t == null ? '' : t).replace(/[\u2212\u2013]/g, '-').replace(/[$,\s+%x\u00d7]/g, ''); return s === '' || isNaN(+s) ? NaN : +s; };

// the price an alert watches, at step k
const watchVal = (sub, by, k) => {
  const L = live(sub, k);
  if (sub.kind === 'pos-opt') { const o = L.opt; return by === 'bid' ? o.bid : by === 'ask' ? o.ask : by === 'last' ? o.last : o.mid; }
  const q = L.q; return by === 'bid' ? q.bid : by === 'ask' ? q.ask : by === 'mid' ? r2((q.bid + q.ask) / 2) : q.last;
};
const BY_STK = [['last', 'Last'], ['bid', 'Bid'], ['ask', 'Ask'], ['mid', 'Mid']];
const BY_OPT = [['mid', 'Mid'], ['bid', 'Bid'], ['ask', 'Ask'], ['last', 'Last'], ['mark', 'IB Mark']];
const byWord = (by) => ({ last: 'last price', bid: 'bid', ask: 'ask', mid: 'mid', mark: 'IB mark' }[by] || 'last price');

// distance words, as the prototype computes them (core.js: r2 of the percent, then one decimal)
const dist = (px, last) => { const d = r2((px / last - 1) * 100); return n1(Math.abs(d)) + '% ' + (d < 0 ? 'below' : 'above') + ' the market'; };

// ── the band that "clearly went back" needs (3.3): prices 0.05 % and at least one tick
const band = (L) => Math.max(ceilTick(L * 0.0005), TICK);
const rearmAt = (a) => (a.op === 'above' ? r2(a.px - band(a.px)) : r2(a.px + band(a.px)));
const dipWords = (a) => (a.op === 'above' ? 'a dip to ' + n2(rearmAt(a)) : 'a rise to ' + n2(rearmAt(a)));
const newWords = (a) => (a.op === 'above' ? 'a new rise' : 'a new fall');

// ── the three rules (3.2)
const RULES = [['off', 'Turn Itself Off'], ['day', 'Once a Trading Day'], ['every', 'Every Time']];
const ruleLabel = (r) => (RULES.find((x) => x[0] === r) || RULES[0])[1];
const QUIET = (c, a) => (c === 'cushion' ? 15 : c === 'fastMove' ? +(((a && a.tok) || {}).win || 5) : c === 'halt' ? 0 : c === 'news' ? 1 : 5);
const quietWords = (a) => { const q = QUIET(a.cond, a); return q ? 'at most once every ' + (q === 1 ? 'minute' : q + ' minutes') : ''; };
const againWords = (a) => {
  const c = a.cond;
  if (c === 'price') return dipWords(a) + ' and ' + newWords(a);
  if (c === 'prevClose') return 'it clearly goes back past the close and crosses again';
  if (c === 'dayMove' || c === 'fastMove') { const v = Math.abs(parse(a.text)) || 3; return 'the move falls under ' + F.n(v - Math.max(0.2, v * 0.1), 2) + '% and grows again'; }
  if (c === 'size') return 'the size falls under 80% of it and grows again';
  if (CONDS[c].family === 'ind') return 'the lines cross back and cross again';
  if (c === 'near') return 'it moves away by a quarter of the distance and comes back';
  if (c === 'delta') return 'the delta comes back by 0.05 and moves past again';
  if (c === 'cushion') return 'the cushion comes back by 2 points and falls again';
  if (c === 'posPnl' || c === 'acctPnl') return 'it comes back by 10% of the amount and gets there again';
  if (c === 'halt') return 'trading resumes and halts again';
  return 'it goes back and happens again';
};
const ruleHint = (r, a) => {
  if (r === 'off') return 'Sounds once, then turns itself off. It stays in your list; Watch Again turns it back on.';
  if (r === 'day') return 'Sounds at most once a trading day. A trading day starts at 8:00 PM ET the evening before.';
  const qw = quietWords(a); return 'Sounds each time it comes back: after ' + againWords(a) + '.' + (qw ? ' ' + qw.charAt(0).toUpperCase() + qw.slice(1) + '.' : '');
};
const ruleEnd = (r, a) => (r === 'off' ? ', then turns itself off.' : r === 'day' ? ', at most once a trading day.' : ', each time it comes back' + (quietWords(a) ? ', ' + quietWords(a) : '') + '.');
const ruleNote = (r) => (r === 'off' ? 'Turns itself off after it sounds.' : r === 'day' ? 'Sounds at most once a trading day.' : 'Sounds each time it comes back.');
const everyDim = (cond) => (CONDS[cond] && CONDS[cond].family === 'volume' ? 'Volume only grows during a trading day.' : '');

// ── the picture of a rule (3.5): 240 × 60, level at y 26, a filled dot where it sounds and a ring where it does not
const PIC_W = 240, PIC_LV = 26;
const cross = (pts) => { const xs = []; for (let i = 1; i < pts.length; i++) { const [x0, y0] = pts[i - 1], [x1, y1] = pts[i]; if (y0 > PIC_LV && y1 <= PIC_LV) xs.push(r2(x0 + ((y0 - PIC_LV) / (y0 - y1)) * (x1 - x0))); } return xs; };
const PIC = {
  three: [[0, 40], [36, 12], [60, 40], [96, 13], [124, 40], [170, 12], [196, 34], [240, 30]],
  four: [[0, 40], [26, 12], [46, 40], [74, 13], [94, 40], [124, 12], [146, 40], [166, 38], [200, 12], [222, 36], [240, 30]],
};
const REASON = { off: 'Silent: it turned itself off at the first sound', day: 'Silent: it already sounded this trading day', every: 'Silent: within 5 minutes of the last sound' };
const picture = (r) => {
  const pts = r === 'day' ? PIC.four : PIC.three, xs = cross(pts), d = 'M' + pts.map((p) => p.join(' ')).join(' L');
  const kinds = r === 'off' ? [1, 0, 0] : r === 'day' ? [1, 0, 0, 1] : [1, 0, 1];
  const marks = xs.map((x, i) => ({ x, sounded: !!kinds[i], tip: kinds[i] ? (r === 'day' && i === 3 ? 'Sounds: a new trading day' : 'Sounds once') : REASON[r] }));
  const lv = r === 'off' ? [[0, xs[0], 'on'], [xs[0], PIC_W, 'gone']] : r === 'day' ? [[0, xs[0], 'on'], [xs[0], 156, 'gone'], [156, PIC_W, 'on']] : [[0, PIC_W, 'on']];
  return { d, marks, levels: lv.map((s) => ({ d: 'M' + s[0] + ' ' + PIC_LV + ' H' + s[1], cls: 'qa-pic-lv ' + s[2] })),
    divider: r === 'day' ? { on: true, x: 156, d: 'M156 2 V46' } : { on: false }, bracket: r === 'every' ? { on: true, d: 'M' + xs[0] + ' 46 V50 H' + (xs[0] + 92) + ' V46', x: xs[0] + 46 } : { on: false } };
};

// ── an alert record (r13/ALERTS.md 9, app plan): {id, subj, cond, by, op, px, text, tok, rule, hours, sess, note, on, offBy, armed, sounds, marks, quietDay, lastVal}
const fresh = (o) => Object.assign({ by: 'last', tok: {}, rule: 'off', hours: 'ext', sess: null, note: '', on: true, offBy: null, armed: true, sounds: [], marks: [], quietDay: false }, o);
const START_ALERTS = () => KD.ALERTS.map((a) => fresh({ id: a.id, subj: a.sym, cond: 'price', op: a.op, px: a.px, text: n2(a.px), lastVal: KD.quote(a.sym, 0).last, mock: true }));

// short sentence (6.2)
const short = (a) => {
  const sub = subjOf(a.subj), c = a.cond, t = a.tok || {}, v = a.text, nm = sub.kind === 'pos-opt' ? sub.label : sub.sym;
  if (c === 'price') return nm + (sub.kind === 'pos-opt' ? ' ' + byWord(a.by).replace('last price', 'last') : a.by !== 'last' ? ' ' + byWord(a.by) : '') + ' ' + a.op + ' ' + n2(a.px);
  if (c === 'prevClose') return nm + ' crosses the previous close';
  if (c === 'dayMove') return nm + ' ' + ({ up: 'up', down: 'down', either: 'up or down' }[t.dir || 'up']) + ' ' + v + '% today';
  if (c === 'fastMove') return nm + ' ' + (t.dir === 'down' ? 'down' : 'up') + ' ' + v + '% in ' + (t.win || '5') + ' minutes';
  if (c === 'volume') return nm + ' volume above ' + v + (t.vunit === 'sh' ? ' shares' : '\u00d7 usual');
  if (c === 'turnover') return nm + ' turnover above $' + v + 'B';
  if (c === 'size') return nm + ' ' + (t.side === 'ask' ? 'ask' : 'bid') + ' size above ' + v;
  if (CONDS[c].family === 'ind') return nm + ' ' + CONDS[c].label.replace('Moving Average', 'MA 20').replace(/^EMA$/, 'EMA 20').replace('Bollinger Bands', 'Bollinger') + (c === 'rsi' ? (t.sig === 'below' ? ' below ' : ' above ') + v : (t.sig === 'down' || t.sig === 'below') ? ' crosses down' : ' crosses up') + ' \u00b7 ' + (IVS.find((i) => i[0] === (t.iv || '5m')) || IVS[1])[1].toLowerCase() + ' bars';
  if (c === 'halt') return nm + ' trading ' + (t.hr === 'resume' ? 'resumed' : 'halted');
  if (c === 'near') return 'TSLA within ' + v + '% of the ' + (t.to === 'be' ? 'breakeven' : '340 strike');
  if (c === 'delta') return sub.label + ' delta past \u2212' + v;
  if (c === 'posPnl') return (sub.kind === 'pos-opt' ? 'Your TSLA put' : 'Your NVDA position') + ' P&L ' + (t.side === 'above' ? 'above ' : 'below ') + dol(v);
  if (c === 'acctPnl') return 'Account day P&L ' + (t.side === 'above' ? 'above ' : 'below ') + dol(v);
  if (c === 'cushion') return 'Margin cushion below ' + v + '%';
  return nm + ' ' + CONDS[c].label.toLowerCase();
};

// the Now line of the editor (2.3): live value and distance; never sounds at once when already true
const nowLine = (d, k) => {
  const sub = subjOf(d.subj), c = d.cond, t = d.tok || {}, L = live(sub, k), v = parse(d.text);
  if (c === 'price') {
    const cur = watchVal(sub, d.by, k), word = sub.kind === 'pos-opt' ? (d.by === 'mid' ? 'Mid' : byWord(d.by)) : d.by === 'last' ? 'Now' : byWord(d.by);
    const head = (word === 'Now' ? 'Now ' : word.charAt(0).toUpperCase() + word.slice(1) + ' now ') + n2(cur);
    const extra = sub.kind === 'pos-opt' ? ' (bid ' + n2(L.opt.bid) + ', ask ' + n2(L.opt.ask) + ')' : '';
    if (!(v > 0) || v === cur) return head + extra + '.';
    return head + extra + ' \u00b7 ' + n1(Math.abs(r2((v / cur - 1) * 100))) + '% to go.';
  }
  if (c === 'prevClose') return 'Now ' + n2(L.q.last) + ', ' + F.n(Math.abs(L.q.chgPct), 2) + '% ' + (L.q.chgPct >= 0 ? 'above' : 'below') + ' it.';
  if (c === 'dayMove') {
    const q = sub.kind === 'pos-opt' ? null : L.q;
    if (!q) return 'Now ' + money(r2(((PUT.mid - POS_PUT.prevClose) / POS_PUT.prevClose) * 100)).replace(/^\+/, 'up ') + '% today.';
    const p = q.chgPct, up = p >= 0, dir = t.dir || 'up', hit = v > 0 && ((dir !== 'down' && up && p >= v) || (dir !== 'up' && !up && -p >= v));
    const mv = (up ? 'up ' : 'down ') + F.n(Math.abs(p), 2) + '% today';
    return hit ? 'True now (' + mv + '). It sounds the next time it happens, after the move falls under ' + F.n(v - Math.max(0.2, v * 0.1), 2) + '%.' : 'Now ' + mv + '.';
  }
  if (c === 'fastMove') {
    if (sub.kind === 'pos-opt') return 'Keel measures the contract\u2019s mid (now ' + n2(PUT.mid) + ') over the last ' + (t.win || 5) + ' minutes.';
    const w = +(t.win || 5), ago = KD.px(sub.sym, 0, NOW_M - w), p = r2((L.q.last / ago - 1) * 100);
    return 'Now ' + (p >= 0 ? 'up ' : 'down ') + F.n(Math.abs(p), 2) + '% over the last ' + w + ' minutes.' + (sub.kind === 'pos-opt' ? '' : '');
  }
  if (c === 'volume') {
    if (sub.kind === 'pos-opt') return 'Now ' + F.n(PUT.volume, 0) + ' contracts traded today.';
    const usual = KD.SY[sub.sym].avgVolume;
    return 'Now ' + F.vol(L.q.volume) + ' so far \u00b7 ' + n1(L.q.volume / usual) + '\u00d7 its average day (' + F.vol(usual) + ').';
  }
  if (c === 'turnover') return 'About $' + F.k(L.q.volume * L.q.vwap) + ' so far (volume \u00d7 VWAP ' + n2(L.q.vwap) + ').';
  if (c === 'size' && sub.kind === 'pos-opt') return 'The contract\u2019s bid and ask sizes, in contracts (ticks 0 and 3).';
  if (c === 'size') return 'Bid size now ' + F.n(L.q.bidSize, 0) + ' \u00b7 ask size ' + F.n(L.q.askSize, 0) + '.';
  if (CONDS[c].family === 'ind') {
    if (sub.kind === 'pos-opt') return 'Keel builds these from the contract\u2019s intraday bars.';
    const iv = t.iv || '5m', I = ind(sub.sym, iv), lab = (IVS.find((x) => x[0] === iv) || IVS[1])[1].toLowerCase();
    if (c === 'ma') return 'MA 20 on ' + lab + ' bars is ' + n2(I.m20) + '; the last bar closed ' + (I.close >= I.m20 ? 'above' : 'below') + ' it.';
    if (c === 'ema') return 'EMA 20 on ' + lab + ' bars is ' + n2(I.e20) + '; the last bar closed ' + (I.close >= I.e20 ? 'above' : 'below') + ' it.';
    if (c === 'macd') return 'MACD ' + n2(I.macd) + ', signal ' + n2(I.sig) + ' on ' + lab + ' bars.';
    if (c === 'rsi') return 'RSI 14 on ' + lab + ' bars is ' + n1(I.rsi) + '.';
    if (c === 'kdj') return 'K ' + n1(I.K) + ', D ' + n1(I.D) + ', J ' + n1(I.J) + ' on ' + lab + ' bars.';
    return 'Bands ' + n2(I.lo) + ' to ' + n2(I.up) + ' on ' + lab + ' bars.';
  }
  if (c === 'halt') return 'Trading normally now.';
  if (c === 'near') {
    const s = L.q.last, lv = t.to === 'be' ? r2(POS_PUT.strike - POS_PUT.avg) : POS_PUT.strike, gap = r2(s - lv);
    return 'TSLA ' + n2(s) + ' is ' + n2(gap) + ' above the ' + (t.to === 'be' ? 'breakeven ' + n2(lv) : POS_PUT.strike + ' strike') + ' (' + n1((gap / lv) * 100) + '%).';
  }
  if (c === 'delta') return 'Delta now ' + F.n(PUT.delta, 2) + ' (IB\u2019s model).';
  if (c === 'posPnl') return 'Unrealized now ' + dol(money(L.unreal)) + ' \u00b7 today ' + dol(money(L.day)) + '.';
  if (c === 'acctPnl') return 'Day P&L now ' + dol(money(L.dayPnl)) + ' (' + F.n((L.dayPnl / L.netLiq) * 100, 2) + '% of net liquidation).';
  if (c === 'cushion') return 'Cushion now ' + Math.round(L.cushion * 100) + '% (IB updates it about every 3 minutes).';
  return '';
};

// chips of the editor (2.3) and of the quick popover (2.2): [{label, text, cond?}]
const priceChips = (sub, k, all) => {
  const L = live(sub, k);
  if (sub.kind === 'pos-opt') return [['Bid', L.opt.bid], ['Ask', L.opt.ask], ['Double the premium', r2(POS_PUT.avg * 2)]].map((c) => ({ label: c[0] + ' ' + n2(c[1]), text: n2(c[1]) }));
  const q = L.q, out = [['Day high', q.high], ['Day low', q.low], ['Prev close', q.prevClose]], pos = posOf(sub.sym), stop = stopOf(sub.sym);
  if (pos) out.push(['Avg cost', pos.avg]);
  if (all && stop) out.push(['Stop', stop.px]);
  const pc = all ? [-5, -2, 2, 5] : [-5, 5];
  return out.map((c) => ({ label: c[0] + ' ' + n2(c[1]), text: n2(c[1]) })).concat(pc.map((p) => ({ label: (p < 0 ? '\u2212' : '+') + Math.abs(p) + '%', text: n2(snap(q.last * (1 + p / 100))) })));
};
const chips = (d, k) => {
  const sub = subjOf(d.subj), c = CONDS[d.cond];
  if (d.cond === 'price') return priceChips(sub, k, false);
  if (d.cond === 'posPnl') return (sub.kind === 'pos-opt' ? ['\u2212200', '\u2212500', '\u22121,000', '+500'] : ['\u22121,000', '\u22122,000', '\u22125,000', '+5,000']).map((x) => ({ label: x, text: x }));
  if (d.cond === 'size' && sub.kind === 'pos-opt') return ['10', '50', '100'].map((x) => ({ label: x, text: x }));
  if (d.cond === 'volume' && (d.tok || {}).vunit === 'sh') return ['100,000,000', '200,000,000', '250,000,000'].map((x) => ({ label: F.vol(parse(x)), text: x }));
  return (c.chips || []).map((x) => ({ label: d.cond === 'volume' ? x + '\u00d7 usual' : (c.pre === '$' ? '$' + x + 'B' : x + (c.unit === '%' ? '%' : '')), text: x }));
};

// the read-back sentence (2.3)
const sentence = (d, k) => {
  const sub = subjOf(d.subj), c = d.cond, t = d.tok || {}, v = d.text, hrs = hoursClause(d, sub), end = ruleEnd(d.rule, d);
  const nm = sub.kind === 'pos-opt' ? 'the TSLA Dec 18 340 Put' : sub.sym, poss = sub.kind === 'pos-opt' ? 'the TSLA Dec 18 340 Put\u2019s' : sub.sym + '\u2019s';
  let s;
  if (c === 'price') { const cur = watchVal(sub, d.by, k), pv = parse(v); s = poss + ' ' + byWord(sub.kind === 'pos-opt' && d.by === 'last' ? 'last' : d.by) + ' ' + (pv >= cur ? 'rises' : 'falls') + ' to ' + (pv > 0 ? n2(pv) : '\u2026'); }
  else if (c === 'prevClose') s = sub.sym + '\u2019s last price crosses Thursday\u2019s close of ' + n2(live(sub, k).q.prevClose);
  else if (c === 'dayMove') s = nm + ' is ' + ({ up: 'up', down: 'down', either: 'up or down' }[t.dir || 'up']) + ' ' + v + '% or more on the day';
  else if (c === 'fastMove') s = nm + ' ' + (t.dir === 'down' ? 'falls' : 'rises') + ' ' + v + '% within ' + (t.win || '5') + ' minutes';
  else if (c === 'volume') s = poss + ' volume today passes ' + (t.vunit === 'sh' ? v + ' ' + (sub.kind === 'pos-opt' ? 'contracts' : 'shares') : v + '\u00d7 its average day volume');
  else if (c === 'turnover') s = poss + ' turnover today passes $' + v + ' billion';
  else if (c === 'size') s = 'the size at ' + poss + ' ' + (t.side === 'ask' ? 'ask' : 'bid') + ' reaches ' + v + ' ' + (sub.kind === 'pos-opt' ? 'contracts' : 'shares');
  else if (CONDS[c].family === 'ind') {
    const up = !(t.sig === 'down' || t.sig === 'below'), bars = ' on ' + poss + ' ' + (IVS.find((x) => x[0] === (t.iv || '5m')) || IVS[1])[1].toLowerCase() + ' bars' + ((t.when || 'close') === 'close' ? ', when a bar closes' : ', live');
    s = ({ ma: 'the price crosses ' + (up ? 'above' : 'below') + ' MA 20', ema: 'the price crosses ' + (up ? 'above' : 'below') + ' EMA 20', macd: 'MACD (12, 26, 9) crosses ' + (up ? 'above' : 'below') + ' its signal line',
      rsi: 'RSI 14 ' + (up ? 'rises above ' : 'falls below ') + v, kdj: 'K crosses ' + (up ? 'above' : 'below') + ' D (9, 3, 3)', boll: 'the price closes ' + (up ? 'above the upper' : 'below the lower') + ' Bollinger band (20, 2)' }[c]) + bars; }
  else if (c === 'halt') s = 'trading in ' + nm + ' is ' + (t.hr === 'resume' ? 'resumed' : 'halted');
  else if (c === 'near') { const lv = t.to === 'be' ? r2(POS_PUT.strike - POS_PUT.avg) : POS_PUT.strike, pv = parse(v); s = 'TSLA comes within ' + v + '% of ' + (t.to === 'be' ? 'the breakeven ' + n2(lv) : 'the 340 strike') + ' of your short put' + (pv > 0 ? ' (at ' + n2(r2(lv * (1 + pv / 100))) + ')' : ''); }
  else if (c === 'delta') s = 'the delta of the TSLA Dec 18 340 Put moves past \u2212' + v;
  else if (c === 'posPnl') s = 'the ' + (t.pk === 'today' ? 'day' : 'unrealized') + ' P&L of ' + (sub.kind === 'pos-opt' ? 'your TSLA Dec 18 340 Put' : 'your NVDA position') + ' ' + (t.side === 'above' ? 'rises above ' : 'falls below ') + dol(v);
  else if (c === 'acctPnl') s = 'the account\u2019s day P&L ' + (t.side === 'above' ? 'rises above ' : 'falls below ') + dol(v);
  else if (c === 'cushion') s = 'the account\u2019s margin cushion falls below ' + v + '%';
  else s = nm + ' ' + CONDS[c].label.toLowerCase();
  return 'Sounds when ' + s + hrs + end;
};
const dataLine = (d) => {
  const sub = subjOf(d.subj), c = CONDS[d.cond], tail = ' Keel watches this on this Mac while it is open, not at IBKR.';
  const line = sub.kind === 'acct' ? 'Uses the account updates Keel already receives; no market data line.'
    : d.cond === 'posPnl' ? 'Uses the position\u2019s P&L updates from IB; no market data line.'
    : sub.kind === 'pos-opt' ? 'Uses the contract\u2019s market data line (already open).'
    : 'Uses ' + sub.sym + '\u2019s market data line (already open).';
  return line + tail + (c.untested ? ' IB documents this; Keel has not seen it work yet.' : '');
};

// ── state words (6.2)
const isPriceLine = (a) => a.cond === 'price' && a.subj === 'NVDA';
const today = (a) => a.sounds.length;
const lastSound = (a) => a.sounds[a.sounds.length - 1];
const inHours = (a) => sessOf(a).indexOf('regular') >= 0;
const stateLine = (a, k) => {
  const sub = subjOf(a.subj), m = minuteAt(k);
  if (!a.on) return a.offBy === 'self' && lastSound(a) ? 'Sounded ' + hm(a.sounds[0].m) + ' at ' + n2(a.sounds[0].px) + ' \u00b7 off' : 'Off';
  if (a.quietDay) return 'Not again today \u00b7 from ' + nextOpen(sessOf(a));
  if (sub.kind !== 'acct' && a.subj !== 'posPut' && !inHours(a)) return 'Outside its hours \u00b7 from ' + (sessOf(a).indexOf('after') >= 0 ? '4:00 PM ET' : nextOpen(sessOf(a)));
  const n = today(a), ls = lastSound(a);
  if (n && a.rule === 'day') return 'Sounded ' + hm(ls.m) + ' \u00b7 can sound again from ' + nextOpen(sessOf(a));
  if (n && a.rule === 'every') {
    const head = n === 1 ? 'Sounded ' + hm(ls.m) : 'Sounded ' + n + ' times today \u00b7 last ' + hm(ls.m);
    if (!a.armed) return head + ' \u00b7 again after ' + dipWords(a);
    return head + ' \u00b7 watching' + (m - ls.m < QUIET(a.cond, a) ? ', quiet until ' + hm(ls.m + QUIET(a.cond, a)) : '');
  }
  if (a.cond !== 'price') return 'Watching';
  const cur = watchVal(sub, a.by, k), met = a.op === 'above' ? cur >= a.px : cur <= a.px;
  if (!a.armed && met) return 'On \u00b7 ' + sub.sym + ' is ' + a.op + ' ' + n2(a.px) + ' now. Sounds after ' + dipWords(a) + ' and ' + newWords(a) + '.';
  return dist(a.px, cur);
};
// the buttons at the moment it sounds (3.6), as they apply now
const decide = (a) => {
  if (!a.on) return [['watch', 'Watch Again'], ['move', 'Move Level\u2026']];
  if (a.quietDay) return [['turnOff', 'Turn Off'], ['move', 'Move Level\u2026']];
  if (a.rule === 'every') return [['quiet', 'Not Again Today'], ['turnOff', 'Turn Off']];
  return [['turnOff', 'Turn Off'], ['move', 'Move Level\u2026']];
};
const notifBody = (a, alt) => {
  const ls = lastSound(a) || alt; if (!ls) return '';
  const head = 'Last ' + n2(ls.px) + ' at ' + hm(ls.m) + ' ET. ';
  if (!a.on) return head + 'Now off.';
  if (a.rule === 'day' || a.quietDay) return head + 'Can sound again from ' + nextOpen(sessOf(a)) + '.';
  return head + 'Sounds again after ' + dipWords(a) + '.';
};
const notifTitle = (a) => subjOf(a.subj).sym + ' ' + (a.op === 'above' ? 'Rose Above ' : 'Fell Below ') + n2(a.px);
const entryTitle = (a) => subjOf(a.subj).sym + ' ' + (a.op === 'above' ? 'rose above ' : 'fell below ') + n2(a.px);

// ── the engine (3.1 to 3.3): one step of the price script for one alert. Returns {a, ev} (ev: null or {sounded, reason, kind})
const stepAlert = (a0, k) => {
  if (!isPriceLine(a0)) return { a: a0, ev: null };
  const a = Object.assign({}, a0, { sounds: a0.sounds.slice(), marks: a0.marks.slice() }), m = minuteAt(k);
  const v = watchVal(subjOf(a.subj), a.by, k), L = a.px, up = a.op === 'above';
  const met = up ? v >= L : v <= L, wasMet = up ? a.lastVal >= L : a.lastVal <= L, back = up ? v <= rearmAt(a) : v >= rearmAt(a);
  let ev = null;
  if (met && a.armed) {
    a.armed = false;
    const ls = lastSound(a);
    let reason = '';
    if (!a.on) reason = a.offBy === 'self' ? REASON.off : 'Silent: it is turned off';
    else if (a.quietDay) reason = 'Silent: you chose Not Again Today';
    else if (!inHours(a)) reason = 'Silent: outside its hours';
    else if (a.rule === 'day' && today(a)) reason = REASON.day;
    else if (a.rule === 'every' && ls && m - ls.m < QUIET(a.cond, a)) reason = REASON.every;
    if (reason) { a.marks.push({ m, px: v, sounded: false, reason }); ev = { sounded: false, reason, kind: 'cross' }; }
    else {
      a.sounds.push({ m, px: v }); a.marks.push({ m, px: v, sounded: true, reason: 'Sounded ' + hm(m) + ' at ' + n2(v) });
      if (a.rule === 'off') { a.on = false; a.offBy = 'self'; }
      ev = { sounded: true, kind: 'cross' };
    }
  } else if (met && !wasMet) {
    const reason = 'Silent: ' + subjOf(a.subj).sym + ' had not ' + (up ? 'dipped to ' : 'risen to ') + n2(rearmAt(a));
    a.marks.push({ m, px: v, sounded: false, reason }); ev = { sounded: false, reason, kind: 'cross' };
  } else if (!met && back && !a.armed) { a.armed = true; ev = { kind: 'rearm' }; }
  a.lastVal = v;
  return { a, ev };
};

return { F, r2, n2, n1, hm, snap, money, NOW_M, PATH, minuteAt, nvdaAt, quote, NEXT, SESS, HOURS, hoursOf, sessOf, sessName, nextOpen, coverage, hoursText,
  SUBJECTS, subjOf, live, POS_NVDA, POS_PUT, PUT, CONDS, condMenu, condsOf, condCount, defText, parse, watchVal, BY_STK, BY_OPT, byWord, dist, band, rearmAt, dipWords,
  RULES, ruleLabel, ruleHint, ruleEnd, ruleNote, everyDim, picture, PIC_W, fresh, START_ALERTS, short, nowLine, priceChips, chips, sentence, dataLine,
  isPriceLine, stateLine, decide, notifBody, notifTitle, entryTitle, stepAlert, lastSound, roundStep, roundTo, IVS, ind, cx };
})();
