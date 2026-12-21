// Tests for kit/keel-data.js. Run: node kit/t_data.js   (prints "all passed (N checks)" or the failures and exits 1)
const fs = require('fs'), path = require('path');
const FILE = path.join(__dirname, 'keel-data.js');
const src = fs.readFileSync(FILE, 'utf8');
const load = () => new Function(src + '; return KD;')();
const KD = load();
let n = 0; const fails = [];
const ok = (cond, msg) => { n++; if (!cond) fails.push(msg); };
const eq = (a, b, msg) => ok(a === b, `${msg}: got ${JSON.stringify(a)}, want ${JSON.stringify(b)}`);
const near = (a, b, tol, msg) => ok(typeof a === 'number' && Math.abs(a - b) <= tol, `${msg}: got ${a}, want ${b} ±${tol}`);
const same = (a, b, msg) => ok(JSON.stringify(a) === JSON.stringify(b), `${msg}: not deep-equal`);
const r2 = (v) => Math.round(v * 100) / 100;
const sum = (a, f) => a.reduce((s, x) => s + f(x), 0);
// first NaN / undefined / Infinity inside a value (null is allowed), or '' when clean
const dirty = (v, p = '', depth = 0) => {
  if (v === undefined) return p + ' is undefined';
  if (typeof v === 'number') return Number.isFinite(v) ? '' : `${p} is ${v}`;
  if (typeof v === 'function' || v === null || typeof v !== 'object' || depth > 8) return '';
  if (ArrayBuffer.isView(v)) return '';
  for (const k of Object.keys(v)) { const r = dirty(v[k], p + '.' + k, depth + 1); if (r) return r; }
  return '';
};
const clean = (v, msg) => { const r = dirty(v, msg); ok(!r, r || msg); };
const SYMS = ['NVDA', 'AAPL', 'MSFT', 'AMZN', 'META', 'TSLA', 'AMD', 'SPY', 'QQQ', 'AVGO', 'TSM', 'IWM', 'GOOGL', 'NFLX', 'INTC'];
const IVS = ['1m', '5m', '15m', '30m', '1h', '4h', '1D', '1W', '1M'];
const WL = SYMS.slice(0, 12);

// ---------------------------------------------------------------- the file itself
{
  const a = src.indexOf('/* KEEL-DATA-KIT:BEGIN v1 */'), b = src.indexOf('/* KEEL-DATA-KIT:END */');
  ok(a === 0 && b > a, 'marker comments wrap the kit');
  ok(src.slice(b).trim() === '/* KEEL-DATA-KIT:END */', 'nothing after the end marker');
  const body = src.slice(a + '/* KEEL-DATA-KIT:BEGIN v1 */'.length, b).trim();
  ok(body.startsWith('const KD = (() => {') && body.endsWith('})();'), 'one statement: const KD = (() => { ... })();');
  // exactly one top-level statement: what follows "const KD = " must parse as a single expression
  let single = false; try { single = typeof new Function('return (' + body.slice('const KD = '.length, -1) + ')')() === 'object'; } catch (e) { single = false; }
  ok(single, 'the kit is exactly one top-level statement');
  const code = src.replace(/\/\/.*$/gm, '');
  ok(!/Math\.random|Date\.now|new Date\(\s*\)|\brequire\s*\(|\bimport\b|\bwindow\b|\bdocument\b|\bglobalThis\b|\bprocess\b/.test(code), 'no randomness, clock, DOM, imports or require in the code');
  ok(Buffer.byteLength(src) <= 140 * 1024, `size budget: ${(Buffer.byteLength(src) / 1024).toFixed(1)} KB (140 KB allowed: 125 KB until the 18-entry order menu of 2026-12-21)`);
  ok(typeof KD === 'object' && KD.VERSION === 1.1, 'loads in Node and returns KD, version 1.1');
}

// ---------------------------------------------------------------- canonical numbers
{
  const N = KD.NOW; eq(N.day, 0, 'NOW.day'); eq(N.minute, 832, 'NOW.minute'); eq(N.label, 'Fri, Dec 4', 'NOW.label'); eq(N.year, 2026, 'NOW.year'); eq(N.month, 11, 'NOW.month'); eq(N.date, 4, 'NOW.date');
  const A = KD.ACCOUNT;
  const want = { id: 'U•••4821', mode: 'PAPER', netLiq: 248840.3, dayPnl: 5640.2, unrealized: 27074.2, realized: 412.6, excessLiquidity: 122059, buyingPower: 382250, initMargin: 153278, maintMargin: 126782,
    cash: -237295.7, stockValue: 487926.2, optionValue: -1790, leverage: 1.97, accruedDividends: 42.18, sma: 96410, cushion: 0.49, dayTradesLeft: 3 };
  Object.keys(want).forEach((k) => eq(A[k], want[k], 'ACCOUNT.' + k));
  eq(Math.round(A.cash), -237296, 'cash shows as −237,296');
  near(A.cash + A.stockValue + A.optionValue + A.accruedDividends + A.accruedInterest, A.netLiq, 0.005, 'net liquidation = cash + stock + options + accruals');
  near(A.cash + A.stockValue + A.optionValue, A.equityWithLoan, 0.005, 'equity with loan = cash + stock + options');
  eq(4 * (A.equityWithLoan - A.initMargin), A.buyingPower, 'buying power = 4 × available funds');
  eq(A.equityWithLoan - A.initMargin, A.availableFunds, 'available funds');
  eq(Math.round(A.equityWithLoan - A.maintMargin), A.excessLiquidity, 'excess liquidity = equity with loan − maintenance margin');
  eq(r2(A.excessLiquidity / A.netLiq), A.cushion, 'cushion'); eq(r2((A.stockValue - A.optionValue) / A.netLiq), A.leverage, 'leverage');
  // strip
  const S = Object.fromEntries(KD.STRIP.map((c) => [c.sym, c]));
  eq(KD.STRIP.map((c) => c.sym).join(' '), 'SPX NDX RUT VIX', 'STRIP order: four indices, no futures, no 10-year');
  [['SPX', 6151.4, 1.12], ['NDX', 21604.55, 1.46], ['RUT', 2410.33, 0.88], ['VIX', 15.82, 3.1]].forEach(([s, last, chg]) => { eq(S[s].last, last, s + ' last'); eq(S[s].chg, chg, s + ' chg'); eq(KD.quote(s).last, last, s + ' quote last'); eq(KD.quote(s).chgPct, chg, s + ' quote chgPct'); });
  eq(S.VIX.inverse, true, 'VIX is flagged inverse (up is bad)');
  [['SPX', 'SPY'], ['NDX', 'QQQ'], ['RUT', 'IWM'], ['VIX', null]].forEach(([i, p]) => { eq(S[i].proxy, p, i + ' proxy ETF'); eq(S[i].unit, '%', i + ' unit'); });
  const st = KD.strip(0, 832); eq(st.map((c) => c.sym).join(' '), 'SPX NDX RUT VIX', 'strip() in the regular session shows the indices'); ok(st.every((c) => c.session === 'regular' && !c.closed && c.proxyFor === null), 'strip() regular: live, no proxy');
  eq(KD.strip(0, 1000).map((c) => c.sym).join(' '), 'SPY QQQ IWM VIX', 'strip() after the close: the ETFs stand in'); eq(KD.strip(0, 300, -1)[0].proxyFor, 'SPX', 'strip() pre-market uses the ETF for SPX');
  // symbols
  const T = { NVDA: [184.35, 3.34], AAPL: [221.26, -2.14], MSFT: [451.55, 0.81], AMZN: [217.61, 2.07], META: [602.78, -0.84], TSLA: [346.77, -0.35], AMD: [141.12, 3.16], SPY: [613.3, 1.12], QQQ: [535.33, 1.46], AVGO: [171.4, 1.92],
    TSM: [196.8, 2.41], IWM: [236.2, 0.88], GOOGL: [192.44, 1.12], NFLX: [928.1, -0.42], INTC: [24.18, 1.6] };
  eq(Object.keys(KD.SY).slice(0, 15).join(' '), SYMS.join(' '), 'SY starts with the 15 core symbols in order'); eq(Object.keys(KD.SY).length, 44, 'SY holds the whole universe: 40 stocks and ETFs, 4 indices');
  SYMS.forEach((s) => {
    const y = KD.SY[s]; eq(y.last, T[s][0], s + ' last'); eq(y.chg, T[s][1], s + ' chg'); eq(y.prevClose, r2(y.last / (1 + y.chg / 100)), s + ' prevClose = last / (1 + chg/100)');
    ok(y.name && y.conId > 0 && y.primaryExchange && y.industry && y.category && y.subcategory && y.minTick === 0.01 && typeof y.tradingHours === 'string', s + ' contract details');
    ok(y.beta > 0 && y.iv > 0 && y.optionImpliedVol === y.iv && y.historicalVol > 0.03 && y.historicalVol < 1.5, s + ' beta / iv / hv');
    ok(y.avgVolume > 1e6 && y.shortableShares > 0 && y.shortable >= 1 && y.feeRate > 0, s + ' volume and short data');
    ok(y.dividend === null || (y.dividend.ttm > 0 && y.dividend.next12m > 0 && y.dividend.nextAmount > 0 && /^[A-Z][a-z]{2} \d{1,2} 20\d\d$/.test(y.dividend.nextDate)), s + ' dividend block');
    ok(y.week52High >= KD.quote(s).high && y.week52Low <= KD.quote(s).low && y.week52Low > 0, s + ' 52-week range contains today');
  });
  { const d = KD.bars('NVDA', '1D', { count: 252 }), h = KD.hiLo(d); eq(KD.SY.NVDA.week52High, h.hi, '52-week high equals the highest daily bar'); eq(KD.SY.NVDA.week52Low, h.lo, '52-week low equals the lowest daily bar'); }
  // positions
  const P = Object.fromEntries(KD.POSITIONS.map((p) => [p.id, p]));
  [['NVDA', 600, 176.2, 3295, 4890], ['AAPL', 300, 214.5, -1617, 2028], ['MSFT', 120, 430.1, 435.6, 2574], ['META', 40, 588, -204.4, 591.2], ['SPY', 200, 571.3, 1358, 8400], ['QQQ', 100, 498, 770, 3733], ['AMD', 400, 129.4, 1623, 4688]]
    .forEach(([s, qty, avg, day, un]) => { const p = P[s]; eq(p.qty, qty, s + ' qty'); eq(p.avg, avg, s + ' avg'); eq(p.dayPnl, day, s + ' day P&L'); eq(p.unrealized, un, s + ' unrealized'); eq(r2((KD.SY[s].last - avg) * qty), un, s + ' unrealized = (last − avg) × qty'); });
  const o = P['TSLA-P340'];
  same([o.sym, o.kind, o.qty, o.mark, o.avg, o.dayPnl, o.unrealized, o.delta, o.gamma, o.theta, o.vega, o.dte, o.strike, o.right, o.expiry], ['TSLA', 'OPT', -2, 8.95, 9.8, -20, 170, -0.38, 0.012, -0.29, 0.31, 14, 340, 'P', 'Dec 18 2026'], 'the TSLA put');
  eq(new Date(Date.UTC(2026, 11, 18)).getUTCDay(), 5, 'Dec 18 2026 is a Friday'); eq(KD.POSITIONS.length, 8, '8 positions');
  eq(r2(sum(KD.POSITIONS, (p) => p.dayPnl)), A.dayPnl, 'position day P&L adds up to the account'); eq(r2(sum(KD.POSITIONS, (p) => p.unrealized)), A.unrealized, 'position unrealized adds up to the account');
  eq(r2(sum(KD.POSITIONS, (p) => (p.kind === 'STK' ? p.qty * KD.SY[p.sym].last : 0))), A.stockValue, 'stock market value'); eq(r2(o.qty * o.mark * 100), A.optionValue, 'option market value'); eq(r2((o.mark - o.avg) * o.qty * 100), 170, 'option unrealized');
  // orders
  same(KD.ORDERS.map((x) => [x.sym, x.side, x.type, x.px, x.qty, x.tif, x.ibId, x.placed]), [['NVDA', 'SELL', 'STP', 172, 600, 'GTC', 4021, 'Nov 18'], ['AMD', 'BUY', 'LMT', 134, 200, 'GTC', 4188, 'Today 10:05 AM'], ['AAPL', 'SELL', 'LMT', 238, 100, 'GTC', 4102, 'Dec 1'], ['META', 'BUY', 'LMT', 596, 20, 'DAY', 4191, 'Today 10:22 AM']], 'working orders');
  KD.ORDERS.forEach((x) => ok(x.placed === (x.day === 0 ? 'Today ' + KD.fmt.hm(x.minute) : KD.fmt.dayShort(x.day)), x.id + ' placed label matches its day and minute'));
  // lists
  const L = Object.fromEntries(KD.LISTS.map((l) => [l.name, l]));
  eq(KD.LISTS.map((l) => l.name).join('|'), 'All|Held|Mine|Macro|Semis|Index ETFs|With alerts', 'list names');
  eq(L.Mine.syms.join(' '), 'NVDA AAPL MSFT AMZN META TSLA AMD SPY QQQ', 'Mine'); eq(L.Macro.syms.join(' '), 'SPY QQQ IWM AAPL AMZN META', 'Macro'); eq(L.Semis.syms.join(' '), 'NVDA AMD AVGO TSM', 'Semis'); eq(L['Index ETFs'].syms.join(' '), 'SPY QQQ IWM', 'Index ETFs');
  ok(L.All.auto && L.Held.auto && L['With alerts'].auto && !L.Mine.auto, 'automatic lists are flagged'); eq(L.All.syms.join(' '), WL.join(' '), 'All = every listed symbol');
  eq(L.Held.syms.slice().sort().join(' '), [...new Set(KD.POSITIONS.map((p) => p.sym))].sort().join(' '), 'Held comes from positions'); eq(L['With alerts'].syms.join(' '), 'NVDA AAPL TSLA', 'With alerts comes from alerts');
}

// ---------------------------------------------------------------- lifted records
{
  const F = KD.FILLS, all = Object.keys(F).flatMap((d) => F[d]);
  eq(Object.keys(F).map(Number).sort((a, b) => b - a).join(','), '0,-1,-2,-3,-4', 'fill days (trade dates)'); eq(all.length, 12, '12 fills (two of them outside regular hours)');
  all.forEach((f) => { ok(F[f.tradeDay].includes(f) && f.source === (f.tradeDay === 0 ? 'ib' : f.tradeDay === -1 ? 'keel' : 'statement'), f.id + ' source flag by trade date'); ok(['BOT', 'SLD'].includes(f.side) && f.qty > 0 && f.px > 0 && f.commission > 0 && f.venue, f.id + ' fields'); eq(f.session, KD.sessionAt(f.minute, f.day), f.id + ' session'); });
  eq(r2(sum(F[0], (f) => f.realized || 0)), KD.ACCOUNT.realized, 'realized today comes from today’s fills');
  same(F[0].map((f) => [f.side, f.qty, f.sym, f.px, f.minute]), [['SLD', 50, 'AAPL', 222.8, 768], ['BOT', 100, 'NVDA', 181.2, 581], ['BOT', 50, 'AMD', 138.9, 375]], 'today’s fills');
  const C = KD.CANCELLED, call = Object.keys(C).flatMap((d) => C[d]);
  eq(call.length, 4, '4 cancelled orders'); call.forEach((c) => ok(c.source === (c.day === 0 ? 'ib' : 'keel') && c.reason && c.px > 0, c.id + ' cancelled order'));
  same(KD.ALERTS.map((a) => [a.sym, a.op, a.px, a.mode, a.on]), [['NVDA', 'above', 190, 'keel', true], ['AAPL', 'below', 215, 'keel', true], ['TSLA', 'below', 340, 'keel', true]], 'alerts (all watched by Keel)');
  eq(KD.NOTIFS.length, 10, '10 notifications'); KD.NOTIFS.forEach((x) => ok(x.title && x.lead && KD.NOTIF_KINDS[x.kind] && Array.isArray(x.facts) && typeof x.unread === 'boolean' && typeof x.needsAction === 'boolean', x.id + ' notification'));
  eq(KD.NOTIFS.filter((x) => x.needsAction).map((x) => x.id).join(','), 'n1,n2', 'two notifications need action');
  eq(KD.NEWS.length, 16, '16 headlines'); KD.NEWS.forEach((h) => ok(['BRFG', 'BRFUPDN', 'DJNL'].includes(h.provider) && (h.day === 0 || h.day === -1) && h.headline.length > 20 && Array.isArray(h.syms) && h.minute >= 0 && (h.day < 0 || h.minute <= 832), h.id + ' headline'));
  ok(KD.NEWS.every((h) => h.syms.every((s) => KD.SY[s])), 'news symbols exist'); ok(!KD.NEWS.some((h) => /earnings|acquire|merger|guidance|\$\d|said|"|CEO/i.test(h.headline)), 'headlines stay bland');
  eq(KD.BULLETINS.length, 2, '2 bulletins'); ok(KD.BULLETINS.some((b) => /restart/i.test(b.title)), 'the nightly restart bulletin');
  const SC = KD.SCANNERS; eq(Object.keys(SC).join(' '), 'TOP_PERC_GAIN TOP_PERC_LOSE MOST_ACTIVE HOT_BY_VOLUME TOP_OPEN_PERC_GAIN HIGH_OPT_IMP_VOLAT', 'scanner codes');
  Object.keys(SC).forEach((k) => {
    eq(SC[k].length, 8, k + ' has 8 rows'); ok(KD.SCANNER_NAMES[k], k + ' has a name');
    SC[k].forEach((r) => { ok(r.sym && r.name && r.last > 0 && Number.isFinite(r.chg) && r.volume > 0 && typeof r.extra === 'string' && r.extra, `${k} ${r.sym} row`); if (KD.SY[r.sym]) ok(r.last === KD.SY[r.sym].last && r.chg === KD.SY[r.sym].chg && r.volume === KD.quote(r.sym).volume, `${k} ${r.sym} matches SY`); });
    ok(SC[k].some((r) => KD.SY[r.sym].core) && SC[k].some((r) => !KD.SY[r.sym].core), k + ' mixes watchlist symbols with others');
  });
  ok(SC.TOP_PERC_GAIN.every((r, i, a) => !i || a[i - 1].chg >= r.chg) && SC.TOP_PERC_LOSE.every((r, i, a) => !i || a[i - 1].chg <= r.chg) && SC.MOST_ACTIVE.every((r, i, a) => !i || a[i - 1].volume >= r.volume), 'scanners are sorted');
  const H = KD.HOURS; same([H.early.start, H.early.end, H.early.sundayStart, H.overnight.start, H.overnight.end, H.pre.start, H.pre.end, H.regular.start, H.regular.end, H.after.start, H.after.end], [1200, 1260, 1080, 1260, 240, 240, 570, 570, 960, 960, 1200], 'HOURS'); ok(!('break' in H), 'no break session');
  ok(['LMT', 'MKT', 'STP', 'STP LMT'].every((t) => KD.ORDER_TYPES.some((x) => x.id === t)), 'ORDER_TYPES'); ok(['DAY', 'GTC'].every((t) => KD.TIFS.some((x) => x.id === t)), 'TIFS');
  same(KD.ALGOS[0].priorities, ['Patient', 'Normal', 'Urgent'], 'IB Adaptive priorities'); eq(KD.ALGOS[0].id, 'Adaptive', 'ALGOS'); eq(KD.CONDITIONS.map((c) => c.id).join(' '), 'price percent time volume margin', 'CONDITIONS');
}

// ---------------------------------------------------------------- formatting
{
  const f = KD.fmt;
  eq(f.n(1234.5), '1,234.50', 'n'); eq(f.n(-1234.5), '−1,234.50', 'n uses U+2212'); eq(f.n(248840.3, 0), '248,840', 'n dp 0'); eq(f.n(-0.001), '0.00', 'n has no negative zero'); eq(f.n(1e6, 1), '1,000,000.0', 'n millions');
  eq(f.sg(1809.9), '+1,809.90', 'sg plus'); eq(f.sg(-304.72), '−304.72', 'sg minus'); eq(f.sg(0), '0.00', 'sg zero'); eq(f.pct(3.34), '+3.34%', 'pct'); eq(f.pct(-2.14, 1), '−2.1%', 'pct dp');
  eq(f.usd(1234.5), '$1,234.50', 'usd'); eq(f.usd(-237295.7, 0), '−$237,296', 'usd negative'); eq(f.k(1234), '1.2k', 'k thousands'); eq(f.k(3.4e6), '3.4M', 'k millions'); eq(f.k(950), '950', 'k small'); eq(f.k(-12500), '−12.5k', 'k negative');
  eq(f.vol(182400000), '182.40M', 'vol M'); eq(f.vol(53200), '53.2K', 'vol K'); eq(f.vol(800), '800', 'vol small');
  eq(f.hm(832), '1:52 PM', 'hm now'); eq(f.hm(0), '12:00 AM', 'hm midnight'); eq(f.hm(570), '9:30 AM', 'hm open'); eq(f.hm(720), '12:00 PM', 'hm noon'); eq(f.hm(1439), '11:59 PM', 'hm end');
  eq(f.dayLabel(0), 'Fri, Dec 4', 'dayLabel today'); eq(f.dayLabel(-1), 'Thu, Dec 3', 'dayLabel −1'); eq(f.dayLabel(-8), 'Thu, Nov 26', 'dayLabel Thanksgiving'); eq(f.dayShort(0), 'Dec 4', 'dayShort'); eq(f.dayShort(14), 'Dec 18', 'dayShort +14');
  eq(f.dp('NVDA'), 2, 'dp stock'); eq(f.dp('SPX'), 2, 'dp index'); eq(f.n(NaN), '—', 'n of NaN is a dash'); eq(f.n(null), '—', 'n of null is a dash');
}

// ---------------------------------------------------------------- prices: px
const ALLSYM = SYMS.concat(['SPX', 'NDX', 'RUT', 'VIX']);
const TICKS = {};
const onGrid = (v, t) => Math.abs(v / t - Math.round(v / t)) < 1e-6;
const mean = (a) => sum(a, (x) => x) / a.length;
{
  SYMS.forEach((s) => {
    const y = KD.SY[s];
    eq(KD.px(s, 0, 832), y.last, s + ' px(0, 832) is the last price'); eq(KD.px(s, -1, 960), y.prevClose, s + ' px(-1, 960) is the previous close'); eq(KD.px(s), y.last, s + ' px() defaults to now');
    eq(KD.px(s, 0, 900), y.last, s + ' nothing lies after now'); eq(KD.px(s, 3, 600), y.last, s + ' a future day shows the last price');
    eq(KD.px(s, -1, 1440 + 600), KD.px(s, 0, 600), s + ' minutes past midnight roll into the next day'); eq(KD.px(s, 0, -60), KD.px(s, -1, 1380), s + ' negative minutes roll into the day before');
    const a = KD.px(s, 0, 600), b = KD.px(s, 0, 601), h = KD.px(s, 0, 600.5); ok(h >= Math.min(a, b) - 0.006 && h <= Math.max(a, b) + 0.006, s + ' a fractional minute lies between its neighbours');
    // 400 trading days of history that chain backwards plausibly
    const d = KD.bars(s, '1D', { count: 400 }); eq(d.length, 400, s + ' 400 trading days of daily bars');
    let maxRet = 0, maxGap = 0, flat = 0;
    for (let i = 1; i < d.length; i++) { maxRet = Math.max(maxRet, Math.abs(d[i].c / d[i - 1].c - 1)); maxGap = Math.max(maxGap, Math.abs(d[i].o / d[i - 1].c - 1)); if (d[i].c === d[i - 1].c) flat++; ok(d[i].day > d[i - 1].day, s + ' daily bars run forwards in time'); }
    const cs = d.map((x) => x.c), ratio = Math.max(...cs) / Math.min(...cs);
    ok(maxRet > 0.01 && maxRet < 0.12, `${s} largest daily move is believable (${(maxRet * 100).toFixed(1)}%)`); ok(maxGap < 0.06, `${s} largest overnight gap is believable (${(maxGap * 100).toFixed(1)}%)`);
    ok(ratio > 1.15 && ratio < 4, `${s} the 400-day range is believable (high / low ${ratio.toFixed(2)})`); ok(flat <= 8, `${s} closes differ from day to day (${flat} unchanged closes in 400 days; cent rounding allows a few)`);
    eq(d[399].c, y.last, s + ' the newest daily close is the last price'); eq(d[398].c, y.prevClose, s + ' the daily bar before it closes at the previous close');
    [5, 40, 200, 398].forEach((i) => eq(KD.px(s, d[i].day, 960), d[i].c, `${s} px at the close of day ${d[i].day} equals that day's bar`));
    ok(Number.isFinite(KD.px(s, -3000, 600)) && KD.px(s, -3000, 600) > 0, s + ' px before the history starts is still a price');
    // intraday: continuous, lively, smaller moves outside the regular session
    const step = (day, m0, m1) => { const o = []; for (let m = m0 + 1; m <= m1; m++) o.push(Math.abs(KD.px(s, day, m) / KD.px(s, day, m - 1) - 1)); return o; };
    const reg = step(-1, 570, 960), pre = step(-1, 240, 570), aft = step(-1, 960, 1200), ovn = step(-1, 0, 240), today = step(0, 570, 832);
    ok(Math.max(...reg, ...today) < 0.012, `${s} no one-minute jump above 1.2% in the regular session (${(Math.max(...reg, ...today) * 100).toFixed(2)}%)`);
    ok(Math.max(...pre, ...aft, ...ovn) < 0.006, s + ' no jumps outside the regular session');
    ok(mean(pre) > 0 && mean(aft) > 0 && mean(ovn) > 0, s + ' the price moves in pre-market, after hours and overnight');
    ok(mean(pre) < 0.4 * mean(reg) && mean(aft) < 0.4 * mean(reg) && mean(ovn) < mean(pre), s + ' moves outside the regular session are smaller');
    const path = []; for (let m = 570; m <= 832; m++) path.push(KD.px(s, 0, m));
    const rng = Math.max(...path) / Math.min(...path) - 1; ok(rng > 0.004 && rng < 0.12, `${s} today's range is believable (${(rng * 100).toFixed(2)}%)`); ok(new Set(path).size > 40, s + ' the intraday path is not flat');
    let turns = 0; for (let i = 2; i < path.length; i++) if ((path[i] - path[i - 1]) * (path[i - 1] - path[i - 2]) < 0) turns++;
    ok(turns > 20, s + ' the intraday path swings (not a straight line)');
    ok(onGrid(KD.px(s, -2, 700), 0.01), s + ' prices are in cents');
    // closed days: the price holds still
    eq(KD.px(s, -6, 700), KD.px(s, -6, 100), s + ' Saturday is flat'); eq(KD.px(s, -8, 600), KD.px(s, -8, 900), s + ' Thanksgiving is flat'); eq(KD.px(s, -9, 1300), KD.px(s, -9, 1200), s + ' no overnight session before a holiday');
    ok(Math.abs(KD.px(s, -5, 1300) / KD.px(s, -7, 1020) - 1) < 0.01, s + ' Sunday evening continues from Friday');
  });
  // every pair of symbols has its own path
  { const norm = (s) => { const o = []; for (let m = 570; m <= 832; m += 2) o.push(KD.px(s, 0, m) / KD.px(s, 0, 570)); return o; };
    const P = SYMS.map(norm); let twins = 0; for (let i = 0; i < P.length; i++) for (let j = i + 1; j < P.length; j++) if (Math.max(...P[i].map((v, k) => Math.abs(v - P[j][k]))) < 0.002) twins++;
    eq(twins, 0, 'no two symbols share an intraday path'); }
  eq(KD.px('NOPE', 0, 600), null, 'px of an unknown symbol is null');
  // indices move in the regular session only; their ETFs trade around the clock
  [['SPX', 'SPY'], ['NDX', 'QQQ'], ['RUT', 'IWM']].forEach(([i, f]) => {
    const c = KD.STRIP.find((x) => x.sym === i);
    eq(KD.px(i, 0, 832), c.last, i + ' px now'); eq(KD.px(i, -1, 960), c.prevClose, i + ' px at the previous close'); eq(KD.px(i, -1, 1100), c.prevClose, i + ' holds its close after hours'); eq(KD.px(i, 0, 400), c.prevClose, i + ' holds its close before the open');
    ok(KD.px(i, 0, 600) !== KD.px(i, 0, 700), i + ' moves in the regular session');
    const night = new Set(); for (let m = 0; m < 240; m += 5) night.add(KD.px(f, 0, m)); ok(night.size > 5, f + ' trades overnight, so it stands in for ' + i);
  });
  eq(KD.px('VIX', 0, 832), 15.82, 'VIX px now');
  { const v = KD.bars('VIX', '1D', { count: 400 }).map((b) => b.c); ok(Math.min(...v) > 9 && Math.max(...v) < 45, `VIX stays in a believable band (${Math.min(...v)} to ${Math.max(...v)})`); }
}

// ---------------------------------------------------------------- prices: quote
{
  const FIELDS = ['sym', 'last', 'bid', 'ask', 'bidSize', 'askSize', 'open', 'high', 'low', 'prevClose', 'chg', 'chgPct', 'volume', 'vwap', 'lastSize', 'halted', 'dir'];
  SYMS.forEach((s) => {
    const y = KD.SY[s], q = KD.quote(s), st = KD.dayStats(s, 0);
    ok(FIELDS.every((f) => f in q), s + ' quote has every field'); clean(q, s + ' quote');
    eq(q.last, y.last, s + ' quote(0).last is canonical'); eq(q.chgPct, y.chg, s + ' quote(0).chgPct is canonical'); eq(q.prevClose, y.prevClose, s + ' quote prevClose'); eq(q.chg, r2(y.last - y.prevClose), s + ' quote chg');
    eq(q.halted, false, s + ' not halted'); eq(q.dir, 0, s + ' dir is 0 at tick 0'); same(KD.quote(s, 0), KD.quote(s), s + ' quote tick defaults to 0');
    eq(q.open, st.open, s + ' quote open = day open'); eq(q.high, st.high, s + ' quote high = day high'); eq(q.low, st.low, s + ' quote low = day low'); eq(q.vwap, st.vwap, s + ' quote vwap');
    ok(q.low <= Math.min(q.open, q.last) && q.high >= Math.max(q.open, q.last) && q.vwap > q.low && q.vwap < q.high, s + ' open, last and vwap lie inside the day range');
    ok(q.volume >= st.volume && q.volume < y.avgVolume * 3 && Number.isInteger(q.volume), s + ' volume so far (regular + pre-market)');
    for (let k = 0; k <= 400; k++) {
      const t = KD.quote(s, k), w = r2(t.ask - t.bid);
      if (!(t.bid <= t.last && t.last <= t.ask && w >= 0.01 && w <= 0.03)) { ok(false, `${s} tick ${k}: bid ${t.bid} ≤ last ${t.last} ≤ ask ${t.ask}, 1 to 3 cents wide`); break; }
      if (!(Math.abs(t.last / y.last - 1) <= 0.0025 + 0.006 / y.last)) { ok(false, `${s} tick ${k}: last ${t.last} leaves ±0.25%`); break; }
      if (!(t.bidSize > 0 && t.askSize > 0 && t.lastSize > 0 && t.bidSize % 100 === 0 && t.askSize % 100 === 0 && t.high >= t.last && t.low <= t.last)) { ok(false, `${s} tick ${k}: sizes and range`); break; }
      if (k && t.dir !== Math.sign(t.last - KD.quote(s, k - 1).last)) { ok(false, `${s} tick ${k}: dir`); break; }
      if (k && t.volume < KD.quote(s, k - 1).volume) { ok(false, `${s} tick ${k}: volume went down`); break; }
      if (Math.abs(t.chgPct - (t.last / t.prevClose - 1) * 100) > 0.011 || t.chg !== r2(t.last - t.prevClose)) { ok(false, `${s} tick ${k}: change does not match last`); break; }
      if (k === 400) ok(true, s + ' ticks');
    }
    const dev = []; for (let k = 1; k <= 1500; k++) dev.push(KD.quote(s, k).last / y.last - 1);
    ok(Math.abs(mean(dev)) < 0.0013, `${s} ticks revert to the canonical last (mean ${(mean(dev) * 100).toFixed(3)}%)`); ok(new Set(dev).size >= 3, s + ' the last price ticks');
    ok(dev.some((v) => v > 0) && dev.some((v) => v < 0), s + ' ticks go both ways'); ok(KD.quote(s, 1500).volume > q.volume, s + ' volume grows with the ticks');
    same(KD.quote(s, -4), q, s + ' a negative tick is tick 0'); same(KD.quote(s, 2.4), KD.quote(s, 2), s + ' a fractional tick is rounded');
    ok(Object.isFrozen(q), s + ' quotes are frozen');
  });
  eq(KD.quote('NOPE'), null, 'quote of an unknown symbol is null');
  ['SPX', 'NDX', 'RUT', 'VIX'].forEach((s) => { const q = KD.quote(s, 9); clean(q, s + ' index quote'); ok(q.bid === q.last && q.ask === q.last && q.volume === 0 && q.bidSize === 0, s + ' an index has no book and no volume'); ok(Math.abs(q.last / KD.quote(s).last - 1) < 0.0026, s + ' index ticks stay close'); });
}

// ---------------------------------------------------------------- bars
const SESS = ['early', 'overnight', 'pre', 'regular', 'after'], MINS = { '1m': 1, '5m': 5, '15m': 15, '30m': 30, '1h': 60, '4h': 240 };
const strip = (b) => b.map(({ t, ...x }) => x);
// the invariants every series must keep; returns the number of bars checked
const checkBars = (bs, sym, iv, tag) => {
  const k = MINS[iv], idx = KD.SY[sym].type === 'IND', tick = KD.SY[sym].minTick; let bad = '';
  for (let i = 0; i < bs.length && !bad; i++) {
    const b = bs[i], p = bs[i - 1];
    if (b.t !== i) bad = `t is ${b.t} at index ${i}`;
    else if (![b.o, b.h, b.l, b.c, b.v, b.day, b.minute].every(Number.isFinite)) bad = `bar ${i} has a non-number: ${JSON.stringify(b)}`;
    else if (!(b.h >= Math.max(b.o, b.c) && b.l <= Math.min(b.o, b.c) && b.l > 0)) bad = `bar ${i} high / low do not contain open / close: ${JSON.stringify(b)}`;
    else if (!(b.v >= 0 && Number.isInteger(b.v)) || (idx && b.v !== 0)) bad = `bar ${i} volume ${b.v}`;
    else if (!SESS.includes(b.session) || typeof b.label !== 'string' || !b.label) bad = `bar ${i} session / label: ${JSON.stringify(b)}`;
    else if (!onGrid(b.o, tick) || !onGrid(b.h, tick) || !onGrid(b.l, tick) || !onGrid(b.c, tick)) bad = `bar ${i} is off the price grid: ${JSON.stringify(b)}`;
    else if (k && b.label !== KD.fmt.hm(b.minute)) bad = `bar ${i} label ${b.label}`;
    else if (k && KD.sessionAt(b.minute, b.day) !== b.session) bad = `bar ${i} session ${b.session} at day ${b.day} minute ${b.minute}`;
    else if (!k && (b.session !== 'regular' || b.minute !== 570)) bad = `bar ${i} of a daily series is not a regular-session bar`;
    else if (p && !(b.day > p.day || (b.day === p.day && b.minute > p.minute))) bad = `bar ${i} is not after bar ${i - 1}`;
    else if (p && k && b.day === p.day && b.session === p.session && b.minute === p.minute + k && b.o !== p.c) bad = `bar ${i} opens at ${b.o}, the bar before closed at ${p.c}`;
  }
  ok(!bad, `${sym} ${iv} ${tag}: ${bad || 'bars keep their invariants'}`);
  return bs.length;
};
{
  let total = 0;
  ALLSYM.forEach((s) => IVS.forEach((iv) => {
    const b = KD.bars(s, iv); total += checkBars(b, s, iv, 'default');
    ok(b.length > 0, `${s} ${iv} has bars`); clean(b, `${s} ${iv} bars`);
    eq(b[b.length - 1].c, KD.px(s, 0, 832), `${s} ${iv} the last bar closes at px now`);
    ok(Object.isFrozen(b) && Object.isFrozen(b[0]), `${s} ${iv} bars are frozen`);
    const c = KD.bars(s, iv, { count: 120 }); total += checkBars(c, s, iv, 'count 120'); ok(c.length <= 120 && c.length > 0, `${s} ${iv} count caps the series`);
    const p = KD.bars(s, iv, { day: -1 }); total += checkBars(p, s, iv, 'day -1');
    eq(p[p.length - 1].c, MINS[iv] ? KD.px(s, -1, KD.SY[s].type !== 'IND' ? 1200 : 960) : KD.px(s, -1, 960), `${s} ${iv} a past day ends at 8:00 PM (or the close)`);
  }));
  ok(total > 70000, `bars checked one by one: ${total}`);
  SYMS.forEach((s) => {
    const y = KD.SY[s];
    // sessions and options
    const d5 = KD.bars(s, '5m'); eq(d5.length, 12 + 36 + 48 + 66 + 53, s + ' 5m today’s trade date: Thursday’s Early hour 12 and overnight 36, then overnight 48 (no break any more), pre-market 66, regular 53 so far'); same([...new Set(d5.map((b) => b.session))], ['early', 'overnight', 'pre', 'regular'], s + ' today has four sessions so far');
    same([d5[0].day, d5[0].minute, d5[0].tradeDay, d5[12].minute, d5[48].day, d5[48].minute], [-1, 1200, 0, 1260, 0, 0], s + ' today’s series starts at Thursday 8:00 PM and turns the calendar day at midnight'); ok(d5.every((b) => b.tradeDay === 0 && KD.tradeDate(b.day, b.minute) === 0), s + ' every bar of today carries trade date 0');
    const r5 = KD.bars(s, '5m', { ext: false }); eq(r5.length, 53, s + ' 5m regular only'); eq(r5[0].minute, 570, s + ' the regular session starts at 9:30'); eq(r5[52].minute, 830, s + ' the last bar starts at 1:50 PM'); eq(r5[0].o, KD.dayStats(s, 0).open, s + ' first regular bar opens at the day open');
    same(strip(r5), strip(d5.filter((b) => b.session === 'regular')), s + ' ext:false is the regular part of the full series');
    const y5 = KD.bars(s, '5m', { day: -1 }); eq(y5.length, 12 + 36 + 48 + 66 + 78 + 48, s + ' 5m yesterday: Wednesday 8:00 PM to Thursday 8:00 PM, all five sessions');
    same([...new Set(y5.map((b) => b.session))], ['early', 'overnight', 'pre', 'regular', 'after'], s + ' yesterday has five sessions'); same([y5[0].day, y5[0].minute, y5[y5.length - 1].day, y5[y5.length - 1].minute], [-2, 1200, -1, 1195], s + ' yesterday runs from Wed 8:00 PM to Thu 8:00 PM');
    { const e5 = KD.bars(s, '5m', { day: -1, until: 1440 }); same(e5, y5, s + ' a trade date ends at 8:00 PM: until 1440 adds nothing'); const n5 = KD.bars(s, '5m', { day: -1, until: -180 }); eq(n5.length, 12, s + ' a negative until ends in the evening before (Wed 9:00 PM)'); }
    const u = KD.bars(s, '5m', { until: 700 }); eq(u[u.length - 1].c, KD.px(s, 0, 700), s + ' until: the last bar closes at px(until)'); eq(u[u.length - 1].minute, 695, s + ' until: the last bar starts before it');
    const u2 = KD.bars(s, '15m', { until: 703, ext: false }); eq(u2[u2.length - 1].minute, 690, s + ' a partial last bar starts on the grid'); eq(u2[u2.length - 1].c, KD.px(s, 0, 703), s + ' a partial last bar closes at px(until)');
    eq(KD.bars(s, '5m', { day: -1, until: 960, ext: false }).slice(-1)[0].c, y.prevClose, s + ' yesterday closes at the previous close'); same(KD.bars(s, '5m', { until: 2000 }), d5, s + ' until is capped at now');
    same(KD.bars(s, '5m', { day: 2 }), d5, s + ' a future day is today');
    // count reaches back over earlier days
    const h1 = KD.bars(s, '1h', { count: 200 }), h4 = KD.bars(s, '4h', { count: 120 }), m1 = KD.bars(s, '1m', { count: 1500 });
    eq(h1.length, 200, s + ' 1h count 200'); ok(h1[0].day < -5 && new Set(h1.map((b) => b.day)).size > 6, s + ' 1h reaches back over earlier days'); eq(h4.length, 120, s + ' 4h count 120'); ok(h4[0].day < -15, s + ' 4h reaches back weeks');
    eq(m1.length, 1500, s + ' 1m count 1500'); ok(m1[0].day === -1, s + ' 1m reaches into yesterday');
    same(strip(KD.bars(s, '5m', { count: 30 })), strip(d5.slice(-30)), s + ' count keeps the newest bars'); { const h = KD.bars(s, '1h'); same(strip(KD.bars(s, '1h', { count: 200 }).slice(-h.length)), strip(h), s + ' the reach-back series ends with today'); }
    eq(KD.bars(s, '1h', { count: 200, ext: false }).filter((b) => b.session !== 'regular').length, 0, s + ' reach-back respects ext:false');
    // intervals nest: larger bars are built from the same minutes
    const one = KD.bars(s, '1m', { ext: false }), agg = (a) => ({ o: a[0].o, h: Math.max(...a.map((b) => b.h)), l: Math.min(...a.map((b) => b.l)), c: a[a.length - 1].c, v: sum(a, (b) => b.v) });
    eq(one.length, 262, s + ' 262 regular minutes so far');
    [['5m', 5], ['15m', 15], ['30m', 30], ['1h', 60], ['4h', 240]].forEach(([iv, k]) => { const big = KD.bars(s, iv, { ext: false }); let okAll = true; big.forEach((b) => { const a = agg(one.filter((m) => m.minute >= b.minute && m.minute < b.minute + k)); if (a.o !== b.o || a.h !== b.h || a.l !== b.l || a.c !== b.c || a.v !== b.v) okAll = false; }); ok(okAll, `${s} ${iv} bars are the 1m bars added up`); });
    const st = KD.dayStats(s, 0), a = agg(one), D = KD.bars(s, '1D', { count: 30 }), tb = D[29];
    same([tb.o, tb.h, tb.l, tb.c, tb.v], [a.o, a.h, a.l, a.c, a.v], s + ' today’s daily bar is the regular 1m bars added up'); same([st.open, st.high, st.low, st.close, st.volume], [a.o, a.h, a.l, a.c, a.v], s + ' dayStats(0) agrees with the bars');
    eq(tb.day, 0, s + ' the newest daily bar is today'); eq(tb.label, 'Dec 4', s + ' daily label'); eq(D[28].label, 'Dec 3', s + ' daily label yesterday'); eq(D[24].day, -7, s + ' the half day has a daily bar'); ok(!D.some((b) => b.day === -8 || b.day === -5 || b.day === -6), s + ' no daily bars on closed days');
    { const yb = KD.bars(s, '1m', { day: -1, until: 960, ext: false }), ya = agg(yb), yd = D[28]; eq(yb.length, 390, s + ' 390 regular minutes yesterday'); same([yd.o, yd.h, yd.l, yd.c, yd.v], [ya.o, ya.h, ya.l, ya.c, ya.v], s + ' yesterday’s daily bar is its 1m bars added up'); }
    // weeks and months are built from days
    const all = KD.bars(s, '1D', { count: 400 }), W = KD.bars(s, '1W', { count: 12 }), M = KD.bars(s, '1M', { count: 6 });
    eq(W.length, 12, s + ' 1W count'); eq(M.length, 6, s + ' 1M count'); eq(M[5].label, 'Dec 2026', s + ' month label'); eq(M[4].label, 'Nov 2026', s + ' previous month label'); eq(W[11].label, 'Nov 30', s + ' this week starts Mon Nov 30'); eq(W[10].day, -11, s + ' last week starts Mon Nov 23');
    const wk = (d) => Math.floor((d + 4) / 7), mo = (d) => KD.fmt.dayShort(d).slice(0, 3);
    W.forEach((w, i) => { const days = all.filter((b) => wk(b.day) === wk(w.day)), g = agg(days); ok(days[0].day === w.day && g.o === w.o && g.h === w.h && g.l === w.l && g.c === w.c && g.v === w.v, `${s} week ${i} is its days added up`); });
    M.slice(1).forEach((m, i) => { const days = all.filter((b) => mo(b.day) === mo(m.day) && Math.abs(b.day - m.day) < 32), g = agg(days); ok(days[0].day === m.day && g.o === m.o && g.h === m.h && g.l === m.l && g.c === m.c && g.v === m.v, `${s} month ${i + 1} is its days added up`); });
    eq(KD.bars(s, '1D', { until: 500, count: 3 }).slice(-1)[0].day, -1, s + ' before the open there is no daily bar for today'); eq(KD.bars(s, '1D', { until: 700, count: 3 }).slice(-1)[0].c, KD.px(s, 0, 700), s + ' a daily bar cut at until');
    eq(KD.bars(s, '1D', { day: -6, count: 2 }).slice(-1)[0].day, -7, s + ' a daily series ending on a Saturday ends on the Friday');
    // volume: U-shaped over the regular session, thin outside it
    const v30 = KD.bars(s, '30m', { day: -1, until: 960, ext: false }).map((b) => b.v), mid = mean(v30.slice(4, 9)), lowest = v30.indexOf(Math.min(...v30));
    eq(v30.length, 13, s + ' 13 half-hour bars'); ok(v30[0] > 1.8 * mid && v30[12] > 1.4 * mid && v30[0] > v30[1] && v30[12] > v30[11], `${s} volume is U-shaped (${v30[0]} … ${Math.round(mid)} … ${v30[12]})`); ok(lowest >= 2 && lowest <= 10, s + ' the quietest half hour is in the middle of the day');
    const regMin = Math.min(...y5.filter((b) => b.session === 'regular').map((b) => b.v)), extMax = Math.max(...y5.filter((b) => b.session !== 'regular').map((b) => b.v));
    ok(extMax < 0.2 * regMin && extMax > 0, `${s} bars outside the regular session are thin (${extMax} against ${regMin})`);
    const ovn = mean(y5.filter((b) => b.session === 'overnight').map((b) => b.v)), pre = mean(y5.filter((b) => b.session === 'pre').map((b) => b.v)); ok(ovn < pre, s + ' overnight is thinner than pre-market');
    const dv = all.slice(-60).map((b) => b.v); ok(mean(dv) > 0.5 * y.avgVolume && mean(dv) < 2 * y.avgVolume, `${s} daily volume is near the average volume (${Math.round(mean(dv) / 1e5) / 10}M against ${y.avgVolume / 1e6}M)`);
    // the half day and closed days
    const hd = KD.bars(s, '30m', { day: -7, ext: false }); same(hd.map((b) => b.minute), [570, 600, 630, 660, 690, 720, 750], s + ' the half day has 7 regular half hours'); eq(hd[6].c, KD.px(s, -7, 780), s + ' the half day closes at 1:00 PM');
    const hx = KD.bars(s, '30m', { day: -7 }).filter((b) => b.session === 'after'); eq(hx[0].minute, 780, s + ' after-hours start at 1:00 PM on the half day'); eq(hx[hx.length - 1].minute, 990, s + ' and end at 5:00 PM');
    eq(KD.bars(s, '30m', { day: -8, ext: false }).length, 0, s + ' no regular bars on Thanksgiving'); eq(KD.bars(s, '30m', { day: -8 }).length, 0, s + ' no bars at all for Thanksgiving'); same([...new Set(KD.bars(s, '30m', { day: -7 }).filter((b) => b.day === -8).map((b) => b.session))], ['early', 'overnight'], s + ' Thanksgiving evening (the Friday’s trade date) has the Early hour and the overnight session only');
    eq(KD.bars(s, '5m', { day: -6 }).length, 0, s + ' no bars on a Saturday'); ok(KD.bars(s, '5m', { day: -6, count: 20 }).every((b) => b.day === -7), s + ' with count, a Saturday series reaches back to the Friday');
  });
  same(KD.bars('NOPE', '5m'), [], 'bars of an unknown symbol are empty'); eq(KD.bars('NVDA').length, KD.bars('NVDA', '5m').length, 'bars default to 5m');
  ['SPX', 'NDX', 'RUT', 'VIX'].forEach((s) => { const b = KD.bars(s, '5m'); eq(b.length, 53, s + ' index bars cover the regular session only'); ok(b.every((x) => x.session === 'regular' && x.v === 0), s + ' index bars have no volume'); eq(KD.bars(s, '1h', { count: 100 }).length, 100, s + ' index bars reach back'); });
}

// ---------------------------------------------------------------- ma, hiLo, spark, dayStats, volumeProfile, volHistory
{
  SYMS.forEach((s) => {
    const y = KD.SY[s], b = KD.bars(s, '5m', { ext: false });
    [1, 5, 20].forEach((n) => { const m = KD.ma(b, n); let good = m.length === b.length; m.forEach((v, i) => { const want = i < n - 1 ? null : mean(b.slice(i - n + 1, i + 1).map((x) => x.c)); if (want === null ? v !== null : Math.abs(v - want) > 1e-6) good = false; }); ok(good, `${s} ma(${n}) is the mean of the last ${n} closes, null before that`); });
    eq(KD.ma(b, 200).filter((v) => v !== null).length, 0, s + ' ma longer than the series is all null'); same(KD.ma([], 5), [], s + ' ma of nothing');
    const h = KD.hiLo(b), hi = Math.max(...b.map((x) => x.h)), lo = Math.min(...b.map((x) => x.l));
    same(h, { hi, hiIdx: b.findIndex((x) => x.h === hi), lo, loIdx: b.findIndex((x) => x.l === lo) }, s + ' hiLo over the whole series');
    const part = KD.hiLo(b, 10, 20), sl = b.slice(10, 21); eq(part.hi, Math.max(...sl.map((x) => x.h)), s + ' hiLo range high'); eq(part.lo, Math.min(...sl.map((x) => x.l)), s + ' hiLo range low'); ok(part.hiIdx >= 10 && part.hiIdx <= 20 && part.loIdx >= 10 && part.loIdx <= 20, s + ' hiLo range indices');
    same(KD.hiLo([]), { hi: null, hiIdx: -1, lo: null, loIdx: -1 }, s + ' hiLo of nothing'); same(KD.hiLo(b, -5, 9999), h, s + ' hiLo clamps its range');
    const sp = KD.spark(s), st = KD.dayStats(s, 0);
    eq(sp.length, 40, s + ' spark has 40 points'); eq(sp[0], st.open, s + ' spark starts at the open'); eq(sp[39], y.last, s + ' spark ends at the last price'); ok(sp.every((v) => Number.isFinite(v) && v >= st.low && v <= st.high), s + ' spark stays inside the day range');
    eq(KD.spark(s, 12).length, 12, s + ' spark n'); eq(KD.spark(s, 20, -1)[19], y.prevClose, s + ' spark of yesterday ends at its close'); ok(new Set(sp).size > 15, s + ' spark is not flat');
    // dayStats
    ok(['open', 'high', 'low', 'close', 'volume', 'chgPct'].every((k) => Number.isFinite(st[k])), s + ' dayStats fields'); eq(st.close, y.last, s + ' dayStats(0).close'); eq(st.chgPct, y.chg, s + ' dayStats(0).chgPct'); eq(st.prevClose, y.prevClose, s + ' dayStats(0).prevClose');
    const d1 = KD.dayStats(s, -1), d2 = KD.dayStats(s, -2); eq(d1.close, y.prevClose, s + ' dayStats(-1).close'); eq(d1.prevClose, d2.close, s + ' dayStats(-1).prevClose'); eq(d1.chgPct, Math.round((d1.close / d2.close - 1) * 1e4) / 100, s + ' dayStats(-1).chgPct');
    ok(d1.high >= Math.max(d1.open, d1.close) && d1.low <= Math.min(d1.open, d1.close) && d1.volume > 0 && d1.vwap >= d1.low && d1.vwap <= d1.high, s + ' dayStats(-1) is coherent'); same(KD.dayStats(s), st, s + ' dayStats defaults to today');
    eq(KD.dayStats(s, -8), null, s + ' no dayStats on Thanksgiving'); eq(KD.dayStats(s, -6), null, s + ' no dayStats on a Saturday'); eq(KD.dayStats(s, 3), null, s + ' no dayStats for a future day'); clean(KD.dayStats(s, -7), s + ' dayStats on the half day');
    // volume at price
    [[0, 24], [-1, 24], [-1, 12], [-7, 30]].forEach(([d, bins]) => {
      const vp = bins === 24 ? KD.volumeProfile(s, d) : KD.volumeProfile(s, d, bins), ds = KD.dayStats(s, d);
      eq(vp.length, bins, `${s} volumeProfile(${d}) has ${bins} bins`); clean(vp, `${s} volumeProfile(${d})`);
      ok(vp.every((r, i) => r.size >= 0 && r.price >= ds.low - 0.01 && r.price <= ds.high + 0.01 && (!i || r.price > vp[i - 1].price)), `${s} volumeProfile(${d}) prices rise inside the day range`);
      eq(sum(vp, (r) => r.size), ds.volume, `${s} volumeProfile(${d}) adds up to the day's regular volume`);
    });
    same(KD.volumeProfile(s), KD.volumeProfile(s, 0, 24), s + ' volumeProfile defaults');
    { const vp = KD.volumeProfile(s, -1), top = vp.reduce((a, r) => (r.size > a.size ? r : a)); ok(top.size > 1.5 * mean(vp.map((r) => r.size)) * 0.8 && vp.filter((r) => r.size > 0).length >= 12, s + ' the volume profile has a busy level and covers the range'); }
    // volatility history
    const vh = KD.volHistory(s); eq(vh.length, 60, s + ' volHistory has 60 days'); clean(vh, s + ' volHistory');
    ok(vh.every((r, i) => r.iv > 0.3 * y.iv && r.iv < 3 * y.iv && r.hv > 0.02 && r.hv < 2 && (!i || r.day > vh[i - 1].day) && KD.dayInfo(r.day).trading), s + ' volHistory rows are trading days in order with believable values');
    eq(vh[59].day, 0, s + ' volHistory ends today'); eq(vh[59].iv, y.iv, s + ' the newest implied volatility is SY.iv'); eq(vh[59].hv, y.historicalVol, s + ' the newest historical volatility is SY.historicalVol');
    eq(KD.volHistory(s, 20).length, 20, s + ' volHistory n'); same(KD.volHistory(s, 20), vh.slice(-20), s + ' a shorter volHistory is the tail of a longer one'); ok(new Set(vh.map((r) => r.iv)).size > 30, s + ' implied volatility moves from day to day');
    { const c = KD.bars(s, '1D', { count: 31 }).map((x) => x.c); let q = 0; for (let i = 1; i < c.length; i++) q += Math.log(c[i] / c[i - 1]) ** 2; near(vh[59].hv, Math.sqrt((q / 30) * 252), 0.0006, s + ' historical volatility is the 30-day realized volatility of the daily closes'); }
  });
}

// ---------------------------------------------------------------- book and tape
{
  const STOCK_VENUES = ['ARCA', 'NSDQ', 'BATS', 'EDGX', 'IEX', 'MEMX', 'NYSE'];
  SYMS.forEach((s) => {
    const tick = 0.01, VENUES = STOCK_VENUES, full = KD.SY[s].primaryExchange !== 'NYSE'; // NYSE listings: top of book only (no NYSE OpenBook)
    [0, 1, 17, 240].forEach((k) => {
      const d = full ? (k ? KD.depth(s, k) : KD.depth(s)) : (() => { const a = KD.depth(s, k), b = { bids: a.bids.slice(), asks: a.asks.slice() }; ok(!a.subscribed && a.bids.length === 1 && a.asks.length === 1 && /NYSE OpenBook/.test(a.note), `${s} depth tick ${k}: top of book only`); return a; })(), q = KD.quote(s, k);
      if (!full) { eq(d.bids[0].px, q.bid, `${s} depth tick ${k}: top bid is the quote's bid`); eq(d.asks[0].px, q.ask, `${s} depth tick ${k}: top ask is the quote's ask`); return; }
      ok(d.subscribed === true && d.note === null, `${s} depth tick ${k}: a full book`);
      eq(d.bids.length, 10, `${s} depth tick ${k}: 10 bids`); eq(d.asks.length, 10, `${s} depth tick ${k}: 10 asks`); clean(d, `${s} depth tick ${k}`);
      eq(d.bids[0].px, q.bid, `${s} depth tick ${k}: best bid is the quote's bid`); eq(d.asks[0].px, q.ask, `${s} depth tick ${k}: best ask is the quote's ask`);
      ok(d.bids.every((r, i) => !i || r.px <= d.bids[i - 1].px) && d.asks.every((r, i) => !i || r.px >= d.asks[i - 1].px), `${s} depth tick ${k}: prices step away from the market`);
      ok(d.bids.concat(d.asks).every((r) => r.size > 0 && r.size % 100 === 0 && VENUES.includes(r.mm) && onGrid(r.px, tick)), `${s} depth tick ${k}: sizes in round lots, known venues, prices on the tick grid`);
      ok(d.bids[9].px < d.bids[0].px && d.asks[9].px > d.asks[0].px && d.bids[0].px - d.bids[9].px < 0.01 * q.last + 15 * tick, `${s} depth tick ${k}: ten levels span a few ticks`);
      eq(q.bidSize, sum(d.bids.slice(0, 3), (r) => (r.px === q.bid ? r.size : 0)), `${s} depth tick ${k}: the quote's bid size is the size at the best bid`); eq(q.askSize, sum(d.asks.slice(0, 3), (r) => (r.px === q.ask ? r.size : 0)), `${s} depth tick ${k}: the quote's ask size is the size at the best ask`);
    });
    if (full) { eq(KD.depth(s, 0, 5).bids.length, 5, s + ' depth levels'); same(KD.depth(s, 0, 5).asks, KD.depth(s).asks.slice(0, 5), s + ' fewer levels are the top of the full book'); ok(new Set(KD.depth(s).bids.map((r) => r.mm)).size >= 5, s + ' several venues quote'); }
    // tape
    [0, 3, 40].forEach((k) => {
      const p = k ? KD.prints(s, k) : KD.prints(s), q = KD.quote(s, k);
      eq(p.length, 30, `${s} prints tick ${k}: 30 rows`); clean(p, `${s} prints tick ${k}`);
      eq(p[0].px, q.last, `${s} prints tick ${k}: the newest print is the last price`); eq(p[0].size, q.lastSize, `${s} prints tick ${k}: the newest print has the last size`);
      ok(p.every((r, i) => !i || r.minute * 60 + r.sec <= p[i - 1].minute * 60 + p[i - 1].sec), `${s} prints tick ${k}: newest first`);
      ok(p.every((r) => ['buy', 'sell', 'mid'].includes(r.side) && r.size > 0 && Number.isInteger(r.size) && VENUES.includes(r.venue) && r.sec >= 0 && r.sec < 60 && onGrid(r.px, tick)), `${s} prints tick ${k}: sides, sizes, venues, seconds, tick grid`);
      ok(p.every((r) => Math.abs(r.px / q.last - 1) < 0.01), `${s} prints tick ${k}: prices stay near the quote`); eq(p[0].minute * 60 + p[0].sec, Math.floor(832 * 60 + k * 1.5), `${s} prints tick ${k}: the newest print is stamped now`);
      ok(p[29].minute * 60 + p[29].sec > 832 * 60 + k * 1.5 - 240, `${s} prints tick ${k}: 30 prints span a few minutes at most`);
    });
    same(KD.prints(s, 5).slice(1), KD.prints(s, 4, 29), s + ' the tape scrolls: tick 5 is tick 4 with one new print on top'); eq(KD.prints(s, 0, 8).length, 8, s + ' prints n');
    ok(new Set(KD.prints(s).map((r) => r.side)).size >= 2 && new Set(KD.prints(s).map((r) => r.size)).size >= 3, s + ' the tape mixes sides and sizes');
  });
  same(KD.depth('SPX'), { bids: [], asks: [], subscribed: false, note: 'An index has no order book.' }, 'an index has no book'); same(KD.prints('SPX'), [], 'an index has no tape'); same(KD.depth('NOPE'), { bids: [], asks: [], subscribed: false, note: null }, 'depth of an unknown symbol is empty'); same(KD.prints('NOPE'), [], 'prints of an unknown symbol are empty');
}

// ---------------------------------------------------------------- the story holds together: fills, orders and alerts against the price path
{
  // 1-minute bars from (d0, m0) up to (d1, m1), all sessions
  const span = (s, d0, m0, d1, m1) => { let o = []; for (let d = d0; d <= d1; d++) o = o.concat(KD.bars(s, '1m', { day: d, until: d === d1 ? m1 : 1440 }).filter((b) => b.day === d && (d > d0 || b.minute >= m0))); return o; };
  const lowOf = (b) => Math.min(...b.map((x) => x.l)), highOf = (b) => Math.max(...b.map((x) => x.h));
  const fills = Object.keys(KD.FILLS).flatMap((d) => KD.FILLS[d]);
  fills.forEach((f) => {
    if (f.posId) { const p = KD.positionsAt(f.day, f.minute).find((x) => x.id === f.posId); near(p.last, f.px, 0.15, `${f.id} the option traded near its model price at that moment`); return; }
    eq(KD.px(f.sym, f.day, f.minute), f.px, `${f.id} ${f.sym} traded at ${f.px} on the price path`);
    const b = KD.bars(f.sym, '1m', { day: f.tradeDay, until: f.day < f.tradeDay ? f.minute + 1 - 1440 : f.minute + 1, count: 1 })[0]; ok(b.day === f.day && b.tradeDay === f.tradeDay && b.minute === f.minute && b.l <= f.px && b.h >= f.px, `${f.id} the fill price lies inside that minute's bar`);
    eq(f.session, KD.sessionAt(f.minute, f.day), `${f.id} session`);
  });
  // realized P&L of the sells follows from the average cost just before each sale
  [['f1', 'AAPL'], ['f4', 'MSFT'], ['f9', 'AMD']].forEach(([id, s]) => { const f = fills.find((x) => x.id === id), p = KD.positionsAt(f.day, f.minute - 1).find((x) => x.id === s); eq(r2((f.px - p.avg) * f.qty - f.commission), f.realized, `${id} realized = (price − average cost) × quantity − commission`); });
  // working orders have not traded since they were placed
  const O = Object.fromEntries(KD.ORDERS.map((o) => [o.id, o]));
  ok(lowOf(span('NVDA', O.o1.day, O.o1.minute, 0, 832)) > 172, 'NVDA has not traded at the 172.00 stop since Nov 18'); ok(lowOf(span('AMD', 0, O.o2.minute, 0, 832)) > 134, 'AMD has not traded down to the 134.00 limit since 10:05');
  ok(highOf(span('AAPL', O.o3.day, O.o3.minute, 0, 832)) < 238, 'AAPL has not traded up to the 238.00 limit since Dec 1'); ok(lowOf(span('META', 0, O.o4.minute, 0, 832)) > 596, 'META has not traded down to the 596.00 limit since 10:22');
  KD.ORDERS.forEach((o) => { const q = KD.quote(o.sym); ok(o.type === 'STP' ? (o.side === 'SELL' ? o.px < q.last : o.px > q.last) : o.side === 'SELL' ? o.px > q.ask : o.px < q.bid, `${o.id} rests away from the market`); const held = KD.POSITIONS.find((p) => p.id === o.sym); ok(o.side === 'BUY' || (held && held.qty >= o.qty), `${o.id} sells no more than is held`); });
  // cancelled orders never traded
  const C = Object.fromEntries(Object.keys(KD.CANCELLED).flatMap((d) => KD.CANCELLED[d]).map((c) => [c.id, c]));
  ok(highOf(span('NVDA', 0, 0, 0, C.c1.minute)) < 195, 'the cancelled NVDA sell at 195.00 never traded'); ok(lowOf(span('META', 0, 0, 0, C.c2.minute)) > 590, 'the replaced META buy at 590.00 never traded');
  ok(lowOf(span('AMD', -1, 570, -1, 960)) > 132, 'the expired AMD day order at 132.00 never traded'); ok(lowOf(span('SPY', -4, 0, -3, C.c4.minute)) > 560, 'the cancelled SPY stop at 560.00 never traded');
  eq(C.c2.minute, O.o4.minute, 'the META order was replaced at the minute the new one was placed'); eq(C.c3.minute, 960, 'the day order expired at the close');
  // alerts that are still on have not triggered since they were set
  const A = Object.fromEntries(KD.ALERTS.map((a) => [a.id, a]));
  ok(highOf(span('NVDA', A.a1.day, 0, 0, 832)) < 190, 'NVDA has stayed below the 190.00 alert'); ok(lowOf(span('AAPL', A.a2.day, 0, 0, 832)) > 215, 'AAPL has stayed above the 215.00 alert'); ok(lowOf(span('TSLA', A.a3.day, 0, 0, 832)) > 340, 'TSLA has stayed above the 340.00 alert');
  KD.ALERTS.forEach((a) => { const q = KD.quote(a.sym); ok(a.on && (a.op === 'above' ? a.px > q.last : a.px < q.last), `${a.id} is on the side of the market it waits on`); });
  // alerts that did trigger: the price crossed in the minute the notification names
  const N = Object.fromEntries(KD.NOTIFS.map((x) => [x.id, x]));
  { const before = span('NVDA', 0, 0, 0, 692), at = KD.bars('NVDA', '1m', { until: 693, count: 1 })[0]; ok(highOf(before) < 183, `NVDA stayed below 183.00 until 11:32 (high ${highOf(before)})`); ok(at.minute === 692 && at.h >= 183.04 && at.l <= 183.04, 'NVDA crossed 183.00 in the 11:32 minute and printed 183.04'); eq(N.n3.minute, 692, 'the NVDA alert notification is stamped 11:32'); }
  { const before = span('TSLA', -4, 960, -3, 640), at = KD.bars('TSLA', '1m', { day: -3, until: 641, count: 1 })[0]; ok(lowOf(before) >= 350, `TSLA stayed at or above 350.00 until 10:40 on Dec 1 (low ${lowOf(before)})`); ok(at.minute === 640 && at.l <= 349.96 && at.h >= 349.96, 'TSLA fell through 350.00 in the 10:40 minute and printed 349.96'); eq(N.n10.minute, 640, 'the TSLA alert notification is stamped 10:40'); }
  eq(KD.px('AAPL', 0, 575), 218.4, 'AAPL was at 218.40 when the stop at 220.00 was rejected'); ok(/218\.40/.test(N.n1.lead) && N.n1.minute === 575, 'the rejection quotes that price');
  eq(r2(KD.SY.TSLA.last - 340), 6.77, 'TSLA is 6.77 above the short 340 put'); ok(/6\.77/.test(N.n2.lead) && /2\.0%/.test(N.n2.title) && Math.abs((KD.SY.TSLA.last / 340 - 1) * 100 - 2) < 0.05, 'the option notification quotes the distance');
  ok(/412\.60/.test(N.n5.body) && /2\.40/.test(N.n5.body) && N.n5.minute === 768, 'the AAPL fill notification matches the fill'); ok(/600/.test(N.n6.body) && N.n6.minute === 581, 'the NVDA fill notification matches the position'); ok(/904/.test(N.n8.body) && N.n8.day === -1 && N.n8.minute === 912, 'the MSFT fill notification matches the fill');
  ok(/4188/.test(JSON.stringify(N.n7.facts)) && N.n7.minute === O.o2.minute, 'the AMD order notification matches the order');
  KD.NOTIFS.forEach((x) => ok(x.day < 0 || x.minute <= 832, x.id + ' nothing is notified after now')); ok(KD.NOTIFS.every((x, i, a) => !i || x.day < a[i - 1].day || (x.day === a[i - 1].day && x.minute <= a[i - 1].minute) || a[i - 1].needsAction), 'notifications: those needing action first, then newest first');
  // the news agrees with the tape
  ok(KD.quote('SPX').chgPct > 0 && KD.quote('NDX').chgPct > KD.quote('SPX').chgPct, 'stocks are up with technology in front, as the headlines say'); ok(KD.SY.AAPL.chg < 0, 'Apple lags, as the headline says'); ok(KD.quote('VIX').chgPct > 0, 'the volatility index is up, as the headline says');
  ok(KD.px('TLT', 0, 630) < KD.SY.TLT.prevClose, 'the long-dated Treasury ETF dipped in early trade, as the headline says'); ok(KD.px('RUT', 0, 665) / KD.SY.RUT.prevClose > 1.01, 'the Russell 2000 was up more than 1% at 11:05 AM');
  ok(['NVDA', 'AMD', 'AVGO', 'TSM'].every((s) => KD.SY[s].chg > KD.quote('NDX').chgPct), 'semiconductors lead the Nasdaq'); ok(KD.dayStats('SPY', -1).chgPct < 0 && KD.dayStats('SPY', -1).chgPct > -1 && KD.dayStats('QQQ', -1).chgPct < 0, 'yesterday the indices ended slightly lower');
  ok(KD.dayStats('MSFT', -1).chgPct < 0 && KD.dayStats('NVDA', -1).chgPct < 0 && KD.dayStats('AMD', -1).chgPct < 0, 'yesterday software and chips eased'); ok(Math.abs(KD.dayStats('TSLA', -1).chgPct) < 1, 'yesterday Tesla was little changed');
  ok(KD.dayStats('SPY', 0).open > KD.SY.SPY.prevClose && KD.px('SPY', 0, 525) > KD.px('SPY', -1, 960), 'index ETFs pointed to a firmer open and stocks opened higher');
}

// ---------------------------------------------------------------- time: sessions, days, calendar
{
  [[0, 'overnight'], [229, 'overnight'], [230, 'overnight'], [239, 'overnight'], [240, 'pre'], [569, 'pre'], [570, 'regular'], [832, 'regular'], [959, 'regular'], [960, 'after'], [1199, 'after'], [1200, 'early'], [1259, 'early'], [1260, 'overnight'], [1439, 'overnight']]
    .forEach(([m, k]) => { eq(KD.sessionAt(m), k, `sessionAt(${m})`); eq(KD.sessionInfo(m).key, k, `sessionInfo(${m}).key`); });
  eq(KD.sessionAt(), 'regular', 'sessionAt() is now'); eq(KD.sessionAt(1440 + 600), 'regular', 'sessionAt wraps past midnight');
  for (let m = 0; m < 1440; m++) { const k = KD.sessionAt(m), h = KD.HOURS[k]; if (!(h.start < h.end ? m >= h.start && m < h.end : m >= h.start || m < h.end)) { ok(false, `sessionAt(${m}) = ${k} disagrees with HOURS`); break; } if (m === 1439) ok(true, 'sessionAt agrees with HOURS for every minute'); }
  eq(KD.sessionAt(700, -8), 'closed', 'Thanksgiving is closed'); eq(KD.sessionAt(600, -6), 'closed', 'Saturday is closed'); eq(KD.sessionAt(800, -7), 'after', 'after hours start at 1:00 PM on the half day'); eq(KD.sessionAt(1100, -7), 'closed', 'and end at 5:00 PM');
  eq(KD.sessionAt(1300, -5), 'overnight', 'Sunday evening is the overnight session'); eq(KD.sessionAt(1100, -5), 'early', 'Sunday from 6:00 PM is the Early session'); eq(KD.sessionAt(1300, 0), 'closed', 'no overnight session on a Friday evening'); eq(KD.sessionAt(1300, -9), 'closed', 'no overnight session before a holiday'); eq(KD.sessionAt(100, -8), 'closed', 'no session early on a holiday');
  const I = (m, d) => { const x = KD.sessionInfo(m, d); return [x.key, x.label, x.closesAt, x.next]; };
  same(I(832), ['regular', 'Regular', '4:00 PM', 'after'], 'sessionInfo now'); same(I(300), ['pre', 'Pre-market', '9:30 AM', 'regular'], 'sessionInfo pre-market'); same(I(1000), ['after', 'After-hours', '8:00 PM', 'early'], 'sessionInfo after hours');
  same(I(100), ['overnight', 'Overnight', '4:00 AM', 'pre'], 'sessionInfo overnight'); same(I(235), ['overnight', 'Overnight', '4:00 AM', 'pre'], 'sessionInfo: 3:55 AM is overnight (no break)'); same(I(1300), ['overnight', 'Overnight', '4:00 AM', 'pre'], 'sessionInfo evening');
  same(I(1230), ['early', 'Early', '9:00 PM', 'overnight'], 'sessionInfo Early hour');
  same(I(700, -7), ['regular', 'Regular', '1:00 PM', 'after'], 'sessionInfo on the half day'); same(I(800, -7), ['after', 'After-hours', '5:00 PM', 'closed'], 'sessionInfo after hours on the half day'); same(I(1100, 0), ['after', 'After-hours', '8:00 PM', 'closed'], 'sessionInfo Friday after hours');
  same(I(1300, 0), ['closed', 'Closed', 'Sun 6:00 PM', 'early'], 'sessionInfo Friday night: closed until Sunday 6:00 PM'); same(I(600, 1), ['closed', 'Closed', 'Sun 6:00 PM', 'early'], 'sessionInfo Saturday'); same(I(700, -8), ['closed', 'Closed', '8:00 PM', 'early'], 'sessionInfo Thanksgiving');
  same(KD.sessionInfo(), KD.sessionInfo(832), 'sessionInfo() is now'); eq(KD.sessionInfo(832).closesAtMinute, 960, 'sessionInfo closesAtMinute'); eq(KD.sessionInfo(832).nextLabel, 'After-hours', 'sessionInfo nextLabel'); clean(KD.sessionInfo(50, -3), 'sessionInfo');
  // days
  const D0 = KD.dayInfo(0);
  same([D0.offset, D0.label, D0.short, D0.trading, D0.half, D0.holiday, D0.pnl, D0.fills], [0, 'Fri, Dec 4', 'Dec 4', true, false, null, 5640.2, 3], 'dayInfo(0)'); same(KD.dayInfo(), D0, 'dayInfo() is today'); eq(D0.pnl, KD.ACCOUNT.dayPnl, 'today’s P&L is the account’s day P&L');
  const TH = KD.dayInfo(-8), HD = KD.dayInfo(-7);
  same([TH.label, TH.trading, TH.half, TH.holiday, TH.pnl, TH.fills, TH.events], ['Thu, Nov 26', false, false, 'Thanksgiving', null, 0, 0], 'Thanksgiving is closed'); same([HD.label, HD.trading, HD.half, HD.holiday, HD.closeMinute], ['Fri, Nov 27', true, true, null, 780], 'Nov 27 is a half day closing at 1:00 PM');
  ok(Number.isFinite(HD.pnl), 'the half day has a P&L'); eq(KD.dayInfo(-1).closeMinute, 960, 'a normal day closes at 4:00 PM'); eq(TH.closeMinute, null, 'a closed day has no close');
  [[-5, 'Sun, Nov 29'], [-6, 'Sat, Nov 28'], [1, 'Sat, Dec 5'], [2, 'Sun, Dec 6']].forEach(([d, l]) => { const x = KD.dayInfo(d); same([x.label, x.trading, x.pnl, x.holiday], [l, false, null, null], `dayInfo(${d}) is a weekend day`); });
  same([KD.dayInfo(3).trading, KD.dayInfo(3).pnl, KD.dayInfo(3).label], [true, null, 'Mon, Dec 7'], 'a future trading day has no P&L yet'); same([KD.dayInfo(21).holiday, KD.dayInfo(21).trading, KD.dayInfo(20).half], ['Christmas', false, true], 'Christmas is closed and Dec 24 is a half day');
  same([KD.dayInfo(28).holiday, KD.dayInfo(-337).holiday, KD.dayInfo(-154).holiday, KD.dayInfo(-153).holiday, KD.dayInfo(-88).holiday, KD.dayInfo(-245).holiday], ['New Year’s Day', 'New Year’s Day', 'Independence Day', null, 'Labor Day', 'Good Friday'], 'holidays are named (July 4 2026 is a Saturday, so the market closes on Friday July 3)');
  eq(new Date(Date.UTC(2026, 11, 4)).getUTCDay(), 5, 'Dec 4 2026 is a Friday'); eq(KD.dayInfo(-1).label, 'Thu, Dec 3', 'day −1 is Thu Dec 3');
  [0, -1, -2, -3, -4].forEach((d) => { const x = KD.dayInfo(d); eq(x.fills, KD.FILLS[d].length, `dayInfo(${d}).fills`); eq(x.events, KD.events(d).length, `dayInfo(${d}).events`); eq(x.source, d === 0 ? 'ib' : d === -1 ? 'keel' : 'statement', `dayInfo(${d}).source`); });
  // the P&L calendar
  const past = []; for (let d = -1; past.length < 250; d--) if (KD.dayInfo(d).trading) past.push(KD.dayInfo(d).pnl);
  ok(past.every((v) => Number.isFinite(v) && Math.abs(v) < 3000 && v === r2(v)), 'every past trading day has a P&L in cents'); const wins = past.filter((v) => v > 0).length; ok(wins > 90 && wins < 170, `winning and losing days mix (${wins} of 250 up)`); ok(new Set(past).size > 240, 'days differ');
  ok(Math.abs(sum(past, (v) => v)) < 60000, 'a year of days adds up to a believable total');
  const cal = KD.calendar(2026, 11), cells = cal.flat();
  ok(cal.length === 5 && cal.every((w) => w.length === 7), 'December 2026 has 5 weeks of 7 cells'); same(KD.calendar(), cal, 'calendar() is the current month');
  ok(cells.every((c, i) => c.offset === cells[0].offset + i), 'calendar cells are consecutive days'); eq(new Date(Date.UTC(2026, 11, 4 + cells[0].offset)).getUTCDay(), 0, 'calendar weeks start on Sunday');
  same(cells.filter((c) => c.inMonth).map((c) => c.date), Array.from({ length: 31 }, (_, i) => i + 1), 'the month has days 1 to 31'); same(cells.filter((c) => !c.inMonth).map((c) => c.date), [29, 30, 1, 2], 'padding cells come from the neighbouring months');
  cells.forEach((c) => { const x = KD.dayInfo(c.offset); ok(c.trading === x.trading && c.half === x.half && c.pnl === x.pnl && c.holiday === x.holiday && c.date === +x.short.split(' ')[1], `calendar cell ${x.short} agrees with dayInfo`); });
  const today = cells.find((c) => c.offset === 0); same([today.date, today.pnl, today.trading, today.inMonth], [4, 5640.2, true, true], 'the calendar cell for today'); ok(cells.filter((c) => c.offset > 0).every((c) => c.pnl === null), 'future cells have no P&L');
  const nov = KD.calendar(2026, 10).flat().filter((c) => c.inMonth); eq(nov.length, 30, 'November has 30 days'); same(nov.filter((c) => !c.trading && c.holiday).map((c) => c.date), [26], 'November: Thanksgiving'); same(nov.filter((c) => c.half).map((c) => c.date), [27], 'November: the half day');
  eq(nov.filter((c) => c.trading).length, 20, 'November 2026 has 20 trading days'); ok(nov.filter((c) => c.trading).every((c) => Number.isFinite(c.pnl)), 'every November trading day has a P&L'); eq(r2(sum(nov, (c) => c.pnl || 0)), r2(sum(nov.filter((c) => c.trading), (c) => KD.dayInfo(c.offset).pnl)), 'month totals can be summed from the cells');
  const jan = KD.calendar(2027, 0).flat().filter((c) => c.inMonth); same([jan.length, jan[0].holiday, jan[0].trading, jan[17].holiday], [31, 'New Year’s Day', false, 'Martin Luther King Jr. Day'], 'January 2027'); clean(KD.calendar(2025, 5), 'calendar of an early month');
}

// ---------------------------------------------------------------- replay: events, accountAt, positionsAt
{
  const KINDS = ['fill', 'order', 'cancel', 'alert', 'news', 'connection'];
  for (let d = 0; d >= -20; d--) { const E = KD.events(d); ok(E.every((e, i) => KINDS.includes(e.kind) && e.minute >= 0 && e.minute < 1440 && e.text && e.ref && (e.sym === null || typeof e.sym === 'string') && KD.tradeDate(e.day, e.minute) === d && (!i || e.day * 1440 + e.minute >= E[i - 1].day * 1440 + E[i - 1].minute)), `events(${d}) are well formed, belong to the trade date and are sorted`); }
  const E0 = KD.events(0), refs = (E, k) => E.filter((e) => e.kind === k).map((e) => e.ref).sort().join(' ');
  same(KD.events(), E0, 'events() is today'); ok(E0.every((e) => e.day < 0 || e.minute <= 832), 'nothing happens after now');
  eq(refs(E0, 'fill'), 'f1 f2 f3', 'today’s fills are on the timeline'); eq(refs(E0, 'order'), 'n1 o2 o4', 'today’s orders (placed and rejected)'); eq(refs(E0, 'cancel'), 'c1 c2', 'today’s cancels'); eq(refs(E0, 'alert'), 'n2 n3', 'today’s alerts'); eq(refs(E0, 'connection'), 'n4 n9', 'today’s connection events: the nightly restart at 11:45 PM Thursday belongs to Friday');
  eq(E0[0].ref, 'n9', 'the trade date starts the evening before');
  eq(E0.filter((e) => e.kind === 'news').length, KD.NEWS.filter((h) => h.day === 0).length, 'today’s headlines are on the timeline'); eq(E0.find((e) => e.ref === 'f2').text, 'Bought 100 NVDA @ 181.20', 'a fill in words'); eq(E0.find((e) => e.ref === 'o2').text, 'Placed · Buy limit 134.00 × 200 AMD · GTC', 'an order in words');
  eq(refs(KD.events(-1), 'fill'), 'f11 f12 f4 f5', 'yesterday’s fills, the Early one of Wednesday evening included'); eq(refs(KD.events(-1), 'cancel'), 'c3', 'yesterday’s cancel'); eq(refs(KD.events(-1), 'connection'), '', 'the nightly restart belongs to today');
  same(KD.events(-16).map((e) => [e.minute, e.kind, e.sym, e.ref]), [[612, 'order', 'NVDA', 'o1']], 'the stop was placed on Nov 18'); eq(KD.fmt.dayShort(-16), 'Nov 18', 'day −16 is Nov 18'); eq(refs(KD.events(-3), 'order'), 'o3', 'the AAPL limit was placed on Dec 1'); eq(refs(KD.events(-3), 'alert'), 'n10', 'the TSLA alert fired on Dec 1');
  same(KD.events(-8), [], 'nothing happened on Thanksgiving'); same(KD.events(5), [], 'nothing has happened in the future');
  Object.keys(KD.FILLS).forEach((d) => KD.FILLS[d].forEach((f) => { const e = KD.events(+d).find((x) => x.ref === f.id); ok(e && e.kind === 'fill' && e.day === f.day && e.minute === f.minute && e.sym === f.und, `${f.id} is on its trade date's timeline`); }));
  ok(Object.isFrozen(E0), 'events are frozen');
  // the account at a moment
  const A = KD.ACCOUNT, now = KD.accountAt(0, 832);
  same([now.netLiq, now.dayPnl, now.realized], [A.netLiq, A.dayPnl, A.realized], 'accountAt(0, 832) is the canonical account'); same(KD.accountAt(), now, 'accountAt() is now'); same(KD.accountAt(0, 1000), now, 'the account after now is the account now'); same(KD.accountAt(4, 100), now, 'a future day is now');
  same(KD.accountAt(0, -60), KD.accountAt(-1, 1380), 'accountAt rolls minutes over midnight');
  let prev = null, maxStep = 0, at = '', bad = '';
  for (let d = -30; d <= 0 && !bad; d++) for (let m = 0; m < 1440 && !(d === 0 && m > 832); m += 1) {
    const a = KD.accountAt(d, m);
    if (!Number.isFinite(a.netLiq) || !Number.isFinite(a.dayPnl) || !Number.isFinite(a.realized)) { bad = `accountAt(${d}, ${m}) is not finite`; break; }
    if (prev) { const s = Math.abs(a.netLiq - prev.netLiq); if (s > maxStep) { maxStep = s; at = `${d} ${m}`; } if (m !== 1200 && Math.abs(a.dayPnl - prev.dayPnl) > 0.02 + s) bad = `day P&L and net liquidation part ways at ${d} ${m}`; }
    prev = a;
  }
  ok(!bad, bad || 'the account is finite for 30 days of minutes, and day P&L moves with net liquidation'); ok(maxStep < 650, `net liquidation moves smoothly from minute to minute, across closes and midnights too (largest step ${maxStep.toFixed(2)} at ${at})`); ok(maxStep > 20, 'net liquidation does move');
  [-1, -2, -3, -9].forEach((d) => near(KD.accountAt(d, 1199).dayPnl - KD.accountAt(d, 1200).dayPnl, KD.dayInfo(d).pnl, 25, `at 8:00 PM the P&L of day ${d} drops out and the next day's count goes on`));
  const days = []; for (let d = -1; days.length < 40; d--) if (KD.dayInfo(d).trading) days.push(d);
  days.forEach((d, i) => {
    const x = KD.dayInfo(d), c = KD.accountAt(d, x.closeMinute); eq(c.dayPnl, x.pnl, `accountAt at the close of day ${d} shows the calendar's P&L`);
    const p = days[i + 1]; if (p !== undefined) near(c.netLiq - KD.accountAt(p, KD.dayInfo(p).closeMinute).netLiq, x.pnl, 0.011, `net liquidation changes by the day's P&L from close to close (day ${d})`);
  });
  near(KD.accountAt(-1, 960).netLiq, A.netLiq - A.dayPnl, 0.011, 'yesterday’s closing net liquidation = today’s − today’s P&L'); ok(Math.abs(KD.accountAt(-1, 1210).dayPnl) < 450, 'after 8:00 PM the day P&L counts the new day only');
  { const a = KD.accountAt(0, 570), b = KD.accountAt(0, 700); ok(a.dayPnl !== b.dayPnl && Math.abs(a.dayPnl) < 3000, 'today’s P&L develops during the day'); near(b.netLiq - b.dayPnl, a.netLiq - a.dayPnl, 0.011, 'net liquidation − day P&L is yesterday’s close all day'); }
  same([KD.accountAt(0, 767).realized, KD.accountAt(0, 768).realized, KD.accountAt(0, 300).realized], [0, 412.6, 0], 'realized P&L appears with the AAPL fill at 12:48'); same([KD.accountAt(-1, 911).realized, KD.accountAt(-1, 912).realized, KD.accountAt(-4, 959).realized], [0, 904, 1429], 'realized P&L on earlier days');
  eq(KD.accountAt(-6, 600).trading, false, 'accountAt flags a closed day'); eq(KD.accountAt(-6, 600).netLiq, KD.accountAt(-6, 900).netLiq, 'the account stands still on a Saturday'); clean(KD.accountAt(-3000, 100), 'accountAt before the history starts');
  // positions at a moment
  const P = (d, m) => Object.fromEntries(KD.positionsAt(d, m).map((p) => [p.id, p])), nowP = KD.positionsAt(0, 832);
  eq(nowP.length, 8, 'positionsAt now: 8 positions'); same(KD.positionsAt(), nowP, 'positionsAt() is now'); same(KD.positionsAt(0, 900), nowP, 'positions after now are the positions now');
  nowP.forEach((p) => { const c = KD.POSITIONS.find((x) => x.id === p.id); same([p.qty, p.avg, p.dayPnl, p.unrealized], [c.qty, c.avg, c.dayPnl, c.unrealized], `${p.id} now is canonical`); eq(p.last, c.kind === 'OPT' ? c.mark : KD.SY[c.sym].last, `${p.id} is valued at the last price`); eq(p.marketValue, r2(p.qty * p.last * p.mult), `${p.id} market value`); });
  eq(r2(sum(nowP, (p) => p.dayPnl)), A.dayPnl, 'positionsAt now adds up to the day P&L');
  same([P(0, 580).NVDA.qty, P(0, 581).NVDA.qty, P(0, 580).NVDA.avg], [500, 600, 175.2], 'NVDA before and after today’s buy of 100 at 181.20'); near(500 * 175.2 + 100 * 181.2, 600 * 176.2, 1e-6, 'NVDA average cost follows from the fill');
  same([P(0, 767).AAPL.qty, P(0, 768).AAPL.qty, P(0, 767).AAPL.avg], [350, 300, 214.5], 'AAPL before and after today’s sale of 50'); same([P(0, 374).AMD.qty, P(0, 375).AMD.qty], [350, 400], 'AMD before and after today’s buy of 50');
  same([P(-1, 79).AMD.qty, P(-1, 80).AMD.qty, P(-1, 911).MSFT.qty, P(-1, 912).MSFT.qty], [150, 350, 170, 120], 'yesterday’s fills'); same([P(-2, 630).META.qty, P(-2, 631).META.qty, !!P(-2, 844)['TSLA-P340'], P(-2, 845)['TSLA-P340'].qty], [20, 40, false, -2], 'the fills of Dec 2: META added, the put sold to open');
  same([!!P(-3, 661).QQQ, P(-3, 662).QQQ.qty, P(-3, 662).QQQ.avg], [false, 100, 498], 'QQQ was opened on Dec 1 at 498.00'); same([P(-4, 584).SPY.qty, P(-4, 585).SPY.qty, P(-4, 957).AMD.qty, P(-4, 958).AMD.qty], [100, 200, 250, 150], 'the fills of Nov 30');
  eq(KD.positionsAt(-20, 600).length, 6, 'before the week’s fills there were six positions');
  [[-1, 700], [-2, 900], [-3, 600], [0, 400], [-7, 700], [-6, 600], [-1, 1300]].forEach(([d, m]) => {
    const ps = KD.positionsAt(d, m); clean(ps, `positionsAt(${d}, ${m})`);
    ps.forEach((p) => { ok(p.kind === 'OPT' ? p.mark === p.last && p.last > 0 : p.last === KD.px(p.sym, d, m), `${p.id} at (${d}, ${m}) is valued at that moment's price`); eq(p.unrealized, r2((p.last - p.avg) * p.qty * p.mult), `${p.id} at (${d}, ${m}) unrealized = (price − average cost) × quantity`); });
    const acct = KD.accountAt(d, m), tot = sum(ps, (p) => p.dayPnl); ok(Math.abs(tot - acct.dayPnl) < 500, `positions and account roughly agree on the day P&L at (${d}, ${m}): ${tot.toFixed(0)} against ${acct.dayPnl}`);
  });
  ok(Math.abs(P(-1, 700)['TSLA-P340'].last - 8.95) > 0.02 && P(-1, 700)['TSLA-P340'].last > 3 && P(-1, 700)['TSLA-P340'].last < 25, 'the option had another price yesterday');
  ok(!Object.isFrozen(KD.POSITIONS) || KD.POSITIONS[0].qty === 600, 'positionsAt leaves POSITIONS alone');
}

// ---------------------------------------------------------------- search
{
  const S = (q, n) => KD.search(q, n).map((x) => x.sym);
  same(S('nv'), ['NVDA'], 'search by code prefix'); same(S('NVDA'), ['NVDA'], 'search is case-blind'); same(S('  nvda '), ['NVDA'], 'search trims'); eq(S('n')[0], 'NVDA', 'the watchlist comes first among equals');
  same(S('a').slice(0, 5), ['AAPL', 'AMZN', 'AMD', 'AVGO', 'ARM'], 'code prefixes rank before names'); ok(S('a').indexOf('GOOGL') > 4, 'then names starting with the text (Alphabet)'); same(S('apple'), ['AAPL'], 'search by company name'); same(S('micro').slice(0, 2), ['MSFT', 'MU'], 'names starting with the text');
  ok(S('micro').includes('AMD') && S('micro').includes('SMCI'), 'then words inside the name'); same(S('bank'), ['BAC'], 'a word inside the name'); same(S('russ'), ['RUT', 'IWM'], 'index and ETF for Russell'); same(S('e-mini'), [], 'no futures');
  eq(S('s')[0], 'SPY', 'S finds SPY first'); same(S('es'), [], 'no ES future'); same(S('spx'), ['SPX'], 'an index by code'); same(S('zzz'), [], 'no match'); same(S(''), [], 'empty query'); same(S(null), [], 'null query'); same(S('   '), [], 'blank query');
  eq(S('a', 3).length, 3, 'search limit'); ok(S('s', 50).length > 8 && KD.search('s').length === 8, 'the default limit is 8');
  same(KD.search('nvda')[0], { sym: 'NVDA', name: 'NVIDIA Corp', type: 'STK', exchange: 'NASDAQ' }, 'a search row'); eq(KD.search('spy')[0].type, 'ETF', 'ETF type'); eq(KD.search('vix')[0].type, 'IND', 'index type'); same(KD.search('nq'), [], 'no NQ future');
  // the universe: every symbol can be found by its own code, 40 stocks and ETFs plus the four indices
  const all = new Map(); 'abcdefghijklmnopqrstuvwxyz'.split('').forEach((c) => KD.search(c, 99).forEach((x) => all.set(x.sym, x)));
  const U = [...all.values()], cnt = (t) => U.filter((x) => x.type === t).length;
  eq(cnt('STK') + cnt('ETF'), 40, 'the universe has 40 stocks and ETFs'); same([cnt('IND'), U.length], [4, 44], 'plus 4 indices and nothing else'); ok(cnt('ETF') >= 6, 'several ETFs');
  ok(SYMS.every((s) => all.has(s)), 'every watchlist symbol is searchable'); U.forEach((x) => { eq(KD.search(x.sym, 1)[0].sym, x.sym, `${x.sym} is found by its code`); ok(x.name && x.exchange && ['STK', 'ETF', 'IND'].includes(x.type), `${x.sym} search row`); });
  // whatever search or a scanner can show has prices, a chart, a book and a ticket
  const shown = new Set(U.map((x) => x.sym)); Object.values(KD.SCANNERS).forEach((rows) => rows.forEach((r) => shown.add(r.sym)));
  [...shown].filter((s) => !KD.SY[s].core && KD.SY[s].type !== 'IND').forEach((s) => {
    const q = KD.quote(s), x = all.get(s); clean(q, s + ' quote'); ok(q.last > 0 && q.bid <= q.last && q.ask >= q.last && r2(q.ask - q.bid) <= 0.03 && q.volume > 0, s + ' has a quote'); eq(KD.px(s, 0, 832), q.last, s + ' px now'); eq(KD.px(s, -1, 960), q.prevClose, s + ' px at the previous close');
    eq(q.prevClose, r2(q.last / (1 + q.chgPct / 100)), s + ' previous close = last / (1 + chg/100)');
    ['5m', '1h', '1D', '1W'].forEach((iv) => { const b = KD.bars(s, iv, { count: 150 }); checkBars(b, s, iv, 'universe'); ok(b.length > 50 && b[b.length - 1].c === q.last, `${s} ${iv} bars end at the last price`); });
    eq(KD.depth(s).bids[0].px, q.bid, s + ' has a book'); eq(KD.prints(s)[0].px, q.last, s + ' has a tape'); ok(KD.ticket({ sym: s, side: 'BUY', type: 'LMT', qty: 10, entry: q.ask }).valid, s + ' can be put on a ticket'); eq(KD.parseOrder('buy 10 ' + s.toLowerCase()).sym, s, s + ' can be typed as an order');
    const c = KD.chain(s, '20261218'); ok(c && c.rows.length >= 15 && c.rows.length <= 21 && c.spot === q.last, s + ' has an option chain'); eq(KD.fmt.dp(s), 2, s + ' decimals'); ok(x.type === 'STK' || x.type === 'ETF', s + ' is a stock or an ETF');
    Object.values(KD.SCANNERS).forEach((rows) => rows.filter((r) => r.sym === s).forEach((r) => ok(r.last === q.last && r.chg === q.chgPct && r.volume === q.volume && r.name === x.name, s + ' scanner row agrees with its quote')));
  });
}

// ---------------------------------------------------------------- options: expiries and chains
const TY = (dte) => (dte + (960 - 832) / 1440) / 365; // years to an expiry, from now to its 4:00 PM close
{
  const X = KD.EXPIRIES;
  eq(X.length, 8, '8 expiries'); same(X.map((e) => e.dte), [0, 7, 14, 20, 27, 42, 77, 105], 'expiry days out'); same([X[0].id, X[0].label, X[2].id, X[2].label, X[5].id, X[5].label, X[5].long], ['20261204', 'Dec 4', '20261218', 'Dec 18', '20270115', 'Jan 15', 'Jan 15 2027'], 'today, Dec 18 and Jan 15 2027 are there');
  X.forEach((e) => { const d = new Date(Date.UTC(2026, 11, 4 + e.dte)); eq(e.id, `${d.getUTCFullYear()}${String(d.getUTCMonth() + 1).padStart(2, '0')}${String(d.getUTCDate()).padStart(2, '0')}`, `${e.label} id is its date`); eq(e.label, KD.fmt.dayShort(e.dte), `${e.label} label`); ok(KD.dayInfo(e.dte).trading, `${e.label} is a trading day`); ok(['weekly', 'monthly'].includes(e.kind), `${e.label} kind`); });
  same(X.filter((e) => e.kind === 'monthly').map((e) => e.label), ['Dec 18', 'Jan 15', 'Feb 19', 'Mar 19'], 'third Fridays are monthly expiries'); ok(X.filter((e) => e.kind === 'weekly').length === 4, 'the others are weeklies (Dec 24 and Dec 31 are Thursdays before holidays)');
  eq(KD.POSITIONS[7].expiryId, X[2].id, 'the held put expires Dec 18'); eq(KD.POSITIONS[7].dte, X[2].dte, 'in 14 days');
  SYMS.forEach((s) => {
    const y = KD.SY[s], E = KD.expiries(s);
    eq(E.length, 8, s + ' expiries'); clean(E, s + ' expiries'); same(E.map((e) => e.id), X.map((e) => e.id), s + ' expiry ids');
    E.forEach((e, i) => { near(e.expectedMove, y.last * y.iv * Math.sqrt(TY(e.dte)), 0.006, `${s} ${e.label} expected move = spot × iv × √T`); near(e.expectedMovePct, (e.expectedMove / y.last) * 100, 0.03, `${s} ${e.label} expected move %`); ok(!i || e.expectedMove > E[i - 1].expectedMove, `${s} ${e.label} expected move grows with time`); });
    ok(y.strikeStep > 0 && y.last / y.strikeStep > 20 && y.last / y.strikeStep < 130, `${s} strike step ${y.strikeStep} suits its price`);
    let prevAtm = 0;
    X.forEach((e) => {
      const c = KD.chain(s, e.id), T = TY(e.dte), tag = `${s} ${e.label}`, R = c.rows;
      clean(c, tag + ' chain'); same([c.sym, c.expiryId, c.dte, c.spot, c.iv, c.step], [s, e.id, e.dte, y.last, y.iv, y.strikeStep], tag + ' chain header');
      ok(R.length >= 15 && R.length <= 21 && R.length % 2 === 1, `${tag} has 15 to 21 strikes (${R.length})`); ok(R.every((r, i) => !i || Math.abs(r.strike - R[i - 1].strike - c.step) < 1e-9), tag + ' strikes step evenly');
      ok(Number.isInteger(c.ivRank) && c.ivRank >= 0 && c.ivRank <= 100, tag + ' iv rank'); eq(c.expectedMove, KD.expiries(s).find((x) => x.id === e.id).expectedMove, tag + ' expected move matches expiries()');
      const best = R.reduce((b, r, i) => (Math.abs(r.strike - c.spot) < Math.abs(R[b].strike - c.spot) ? i : b), 0); eq(c.atmIdx, best, tag + ' atmIdx is the strike nearest the spot'); ok(c.atmIdx >= 6 && c.atmIdx <= R.length - 7, tag + ' the spot sits in the middle of the chain');
      let bad = '';
      R.forEach((r, i) => {
        const C = r.call, P = r.put, held = C.held || P.held;
        for (const [n, o] of [['call', C], ['put', P]]) {
          if (!(o.bid >= 0 && o.ask > o.bid && o.last >= o.bid && o.last <= o.ask && o.mid >= o.bid - 0.006 && o.mid <= o.ask + 0.006)) bad = bad || `${r.strike} ${n}: bid ${o.bid} ≤ last ${o.last} ≤ ask ${o.ask}`;
          if (!(o.iv > 0.05 && o.iv < 3 && o.gamma >= 0 && o.vega >= 0 && o.theta <= 0 && Number.isInteger(o.oi) && o.oi >= 0 && Number.isInteger(o.volume) && o.volume >= 0)) bad = bad || `${r.strike} ${n}: greeks / open interest ${JSON.stringify(o)}`;
        }
        if (!(C.delta >= 0 && C.delta <= 1 && P.delta <= 0 && P.delta >= -1)) bad = bad || `${r.strike}: delta signs`;
        if (Math.abs(C.delta - P.delta - 1) > 0.012) bad = bad || `${r.strike}: call delta − put delta = ${(C.delta - P.delta).toFixed(3)}, want 1`;
        if (!held && (C.gamma !== P.gamma || C.vega !== P.vega || C.iv !== P.iv)) bad = bad || `${r.strike}: call and put share gamma, vega and iv`;
        if (r.itmCall !== r.strike < c.spot || r.itmPut !== r.strike > c.spot) bad = bad || `${r.strike}: in-the-money flags`;
        // put-call parity within the spread
        const gap = Math.abs(C.mid - P.mid - (c.spot - r.strike * Math.exp(-0.04 * T))), room = (C.ask - C.bid + P.ask - P.bid) / 2 + 0.011; if (gap > room) bad = bad || `${r.strike}: parity off by ${gap.toFixed(3)} with ${room.toFixed(3)} of spread`;
        if (C.mid < Math.max(0, c.spot - r.strike) - 0.011 || P.mid < Math.max(0, r.strike * Math.exp(-0.04 * T) - c.spot) - 0.011) bad = bad || `${r.strike}: below intrinsic value`;
        if (i) { const q = R[i - 1]; if (C.mid > q.call.mid + 0.006 || P.mid < q.put.mid - 0.006 || C.delta > q.call.delta + 0.02 || P.delta > q.put.delta + 0.02) bad = bad || `${r.strike}: calls must cheapen and puts must richen as strikes rise`; }
      });
      ok(!bad, `${tag} chain rows: ${bad || 'coherent'}`);
      const atm = R[c.atmIdx]; ok(atm.call.mid + atm.put.mid > prevAtm, `${tag} a later expiry costs more at the money (straddle ${r2(atm.call.mid + atm.put.mid)})`); prevAtm = atm.call.mid + atm.put.mid;
      if (e.dte) { near(atm.call.mid + atm.put.mid, 0.8 * c.expectedMove, 0.2 * c.expectedMove + 0.05, `${tag} the at-the-money straddle is worth about 0.8 × the expected move`); ok(atm.call.oi > 0 && atm.put.oi > 0, tag + ' open interest at the money'); }
      ok(Object.isFrozen(c) && Object.isFrozen(R[0].call), tag + ' chains are frozen');
    });
    same(KD.chain(s, '20261218', 0), KD.chain(s, '20261218'), s + ' chain tick defaults to 0'); eq(KD.chain(s, 'nonsense').expiryId, '20261218', s + ' an unknown expiry falls back to Dec 18'); eq(KD.chain(s).expiryId, '20261218', s + ' chain() defaults to Dec 18');
    [3, 60].forEach((k) => { const c = KD.chain(s, '20261218', k); eq(c.spot, KD.quote(s, k).last, `${s} chain tick ${k} follows the quote`); clean(c, `${s} chain tick ${k}`); ok(c.rows.length >= 15 && c.rows.length <= 21, `${s} chain tick ${k} strikes`); });
    { const a = KD.chain(s, '20261218'), b = KD.chain(s, '20270115'), ka = a.rows[a.atmIdx].strike, rb = b.rows.find((r) => r.strike === ka); ok(rb && rb.call.mid > a.rows[a.atmIdx].call.mid && rb.put.mid > a.rows[a.atmIdx].put.mid && rb.call.vega > a.rows[a.atmIdx].call.vega, s + ' Jan 15 options cost more and carry more vega than Dec 18 at the same strike'); }
  });
  eq(KD.chain('SPX', '20261218'), null, 'no chain for an index in this kit'); eq(KD.chain('ES', '20261218'), null, 'no ES anywhere'); eq(KD.chain('NOPE', '20261218'), null, 'no chain for an unknown symbol'); same(KD.expiries('NOPE'), [], 'no expiries for an unknown symbol');
  // the held put on the chain
  const c = KD.chain('TSLA', '20261218'), r = c.rows.find((x) => x.strike === 340), o = KD.POSITIONS[7];
  same([r.put.mid, r.put.delta, r.put.gamma, r.put.theta, r.put.vega, r.put.held], [8.95, -0.38, 0.012, -0.29, 0.31, -2], 'the chain shows the held TSLA put with its canonical mark and greeks'); ok(r.put.bid < 8.95 && r.put.ask > 8.95 && r.put.ask - r.put.bid < 0.4, 'its bid and ask surround the mark');
  eq(r.call.held, 0, 'the call at that strike is not held'); eq(c.rows.filter((x) => x.put.held || x.call.held).length, 1, 'one held contract in the chain'); ok(!KD.chain('TSLA', '20270115').rows.some((x) => x.put.held), 'the other expiries hold nothing'); ok(!KD.chain('NVDA', '20261218').rows.some((x) => x.put.held || x.call.held), 'NVDA holds no options');
  eq(r2(r.put.mid * o.qty * 100), KD.ACCOUNT.optionValue, 'the chain mark gives the account’s option value'); near(r.put.iv, 0.456, 0.01, 'the held put’s implied volatility is near TSLA’s 46%');
  { const k = 25, ck = KD.chain('TSLA', '20261218', k).rows.find((x) => x.strike === 340), pr = KD.positionRows(k).find((x) => x.id === 'TSLA-P340'); eq(ck.put.mid, pr.last, 'while prices tick, the chain and the position row agree on the put’s mark'); }
}

// ---------------------------------------------------------------- options: templates, payoff, strategy numbers
{
  const NAMES = ['Long call', 'Covered call', 'Protective put', 'Bull call spread', 'Iron condor', 'Straddle'];
  const netOf = (legs) => r2(sum(legs, (l) => (l.held ? 0 : l.qty * (l.kind === 'stk' ? 1 : 100) * l.price)));
  const expiryPl = (legs, x) => sum(legs, (l) => l.qty * (l.kind === 'stk' ? x - l.price : 100 * (Math.max(0, l.right === 'C' ? x - l.strike : l.strike - x) - l.price)));
  SYMS.forEach((s) => {
    const y = KD.SY[s], T = KD.templates(s), c = KD.chain(s, '20261218'), strikes = new Set(c.rows.map((r) => r.strike)), byId = Object.fromEntries(T.map((t) => [t.id, t]));
    same(T.map((t) => t.name), NAMES, s + ' templates'); same(T.map((t) => t.id), ['long-call', 'covered-call', 'protective-put', 'bull-call-spread', 'iron-condor', 'straddle'], s + ' template ids'); clean(T, s + ' templates');
    T.forEach((t) => t.legs.forEach((l) => {
      if (l.kind === 'stk') { ok(l.qty >= 100 && l.price === y.last && l.sym === s, `${s} ${t.name}: the stock leg is at the last price`); return; }
      ok(l.kind === 'opt' && strikes.has(l.strike) && l.expiryId === '20261218' && ['C', 'P'].includes(l.right) && Number.isInteger(l.qty) && l.qty !== 0, `${s} ${t.name}: leg ${l.right} ${l.strike} is on the chain`);
      const row = c.rows.find((r) => r.strike === l.strike), side = l.right === 'C' ? row.call : row.put; near(l.price, side.mid, 0.006, `${s} ${t.name}: leg ${l.right} ${l.strike} is priced at the chain's mid`);
    }));
    const held = KD.POSITIONS.find((p) => p.id === s), cc = byId['covered-call'].legs, pp = byId['protective-put'].legs;
    const lots = held ? Math.floor(held.qty / 100) : 0; // round lots of held shares; with fewer than 100 shares the template buys 100 new ones
    if (lots) { same([cc[0].qty, cc[0].held, cc[1].qty], [lots * 100, true, -lots], s + ' covered call uses the held shares in round lots'); same([pp[0].qty, pp[0].held, pp[1].qty], [lots * 100, true, lots], s + ' protective put covers the held shares in round lots'); }
    else same([cc[0].qty, cc[0].held, cc[1].qty, pp[0].qty, pp[0].held, pp[1].qty], [100, false, -1, 100, false, 1], s + ' covered call and protective put assume 100 new shares');
    eq(cc[0].qty, -100 * cc[1].qty, s + ' every short call is covered by 100 shares');
    ok(cc[1].right === 'C' && cc[1].strike > y.last && pp[1].right === 'P' && pp[1].strike < y.last, s + ' the covering call is above and the protecting put below the market');
    { const ic = byId['iron-condor'].legs; ok(ic.length === 4 && ic[0].strike < ic[1].strike && ic[1].strike < y.last && y.last < ic[2].strike && ic[2].strike < ic[3].strike && ic[0].qty === 1 && ic[1].qty === -1 && ic[2].qty === -1 && ic[3].qty === 1, s + ' iron condor: long wings outside short strikes around the market'); }
    T.forEach((t) => {
      const st = KD.strategyStats(t.legs, s), tag = `${s} ${t.name}`, net = netOf(t.legs);
      clean({ ...st, maxProfit: st.maxProfit || 0, maxLoss: st.maxLoss || 0 }, tag + ' stats'); eq(st.net, net, tag + ' net is what the new legs cost'); eq(st.netLabel, net > 0 ? 'debit' : net < 0 ? 'credit' : 'even', tag + ' debit or credit');
      ok((st.maxProfit === null) === st.unlimitedProfit && (st.maxLoss === null) === st.unlimitedLoss && !st.unlimitedLoss, tag + ' unlimited sides are null and flagged'); ok(st.maxLoss < 0 && (st.maxProfit === null || st.maxProfit > 0), tag + ' can win and can lose');
      ok(st.pop > 0.05 && st.pop < 0.95 && st.buyingPower >= 0 && Array.isArray(st.warnings) && st.warnings.every((w) => typeof w === 'string'), tag + ' probability, buying power, warnings');
      ok(st.breakevens.length >= 1 && st.breakevens.length <= 2 && st.breakevens.every((b, i, a) => b > 0 && (!i || b > a[i - 1])), tag + ' breakevens'); st.breakevens.forEach((b) => ok(Math.abs(expiryPl(t.legs, b)) < 0.012 * 100 * sum(t.legs, (l) => Math.abs(l.qty) * (l.kind === 'stk' ? 0.01 : 1)) + 0.02, `${tag} P&L is zero at the breakeven ${b}`));
      // payoff
      const P = KD.payoff(t.legs, y.last * 0.7, y.last * 1.3, 61, s); eq(P.length, 61, tag + ' payoff n'); clean(P, tag + ' payoff');
      ok(P.every((p, i) => !i || p.px > P[i - 1].px) && Math.abs(P[0].px - y.last * 0.7) < 0.006 && Math.abs(P[60].px - y.last * 1.3) < 0.006, tag + ' payoff prices run from lo to hi'); P.forEach((p) => near(p.atExpiry, expiryPl(t.legs, p.px), 0.011, `${tag} payoff at expiry at ${p.px}`));
      near(P[30].today, 0, 0.006 * 100 * sum(t.legs, (l) => Math.abs(l.qty)) + 0.01, tag + ' today’s line passes through zero at the spot'); if (st.maxProfit !== null) ok(Math.max(...P.map((p) => p.atExpiry)) <= st.maxProfit + 0.011, tag + ' payoff stays under the maximum profit'); ok(Math.min(...P.map((p) => p.atExpiry)) >= st.maxLoss - 0.011, tag + ' payoff stays above the maximum loss');
    });
    const lc = byId['long-call'].legs[0], sl = KD.strategyStats([lc], s); same([sl.maxLoss, sl.maxProfit, sl.buyingPower], [-r2(lc.price * 100), null, r2(lc.price * 100)], s + ' long call: the debit is the most it can lose'); near(sl.breakevens[0], lc.strike + lc.price, 0.011, s + ' long call breakeven = strike + premium'); ok(sl.delta > 20 && sl.delta < 80 && sl.theta < 0 && sl.vega > 0, s + ' long call greeks');
    const bs = byId['bull-call-spread'].legs, sb = KD.strategyStats(bs, s), w = bs[1].strike - bs[0].strike, deb = r2((bs[0].price - bs[1].price) * 100); same([sb.net, sb.maxLoss, sb.maxProfit], [deb, -deb, r2(w * 100 - deb)], s + ' bull call spread: width − debit against the debit'); near(sb.breakevens[0], bs[0].strike + deb / 100, 0.011, s + ' bull call spread breakeven');
    const ic = byId['iron-condor'].legs, si = KD.strategyStats(ic, s), cr = -netOf(ic), wing = Math.max(ic[1].strike - ic[0].strike, ic[3].strike - ic[2].strike); ok(cr > 0 && si.maxProfit === r2(cr) && Math.abs(si.maxLoss + (wing * 100 - cr)) < 0.011 && si.breakevens.length === 2 && si.buyingPower === -si.maxLoss, s + ' iron condor: the credit against wing − credit'); ok(si.pop > 0.5, s + ' iron condor wins more often than not');
    const sd = byId.straddle.legs, ss = KD.strategyStats(sd, s), cost = sd[0].price + sd[1].price; ok(ss.unlimitedProfit && ss.breakevens.length === 2 && Math.abs(ss.breakevens[0] - (sd[0].strike - cost)) < 0.011 && Math.abs(ss.breakevens[1] - (sd[0].strike + cost)) < 0.011 && Math.abs(ss.delta) < 25 && ss.theta < 0, s + ' straddle: breakevens at strike ± cost');
    const sc = KD.strategyStats(cc, s), sp = KD.strategyStats(pp, s); ok(!sc.unlimitedLoss && sc.maxProfit !== null && sc.theta > 0 && sc.delta > 0 && sc.delta < cc[0].qty, s + ' covered call: capped profit, positive theta, less delta than the shares'); ok(sp.unlimitedProfit && sp.maxLoss > -cc[0].qty * y.last * 0.35 && sp.delta > 0 && sp.theta < 0, s + ' protective put: the loss has a floor');
    ok(lots ? sc.buyingPower === 0 && sp.buyingPower === sp.net : sc.buyingPower === sc.net && sp.buyingPower === sp.net && sp.net > 100 * y.last, s + ' held shares need no new buying power; new shares need their full cost');
    eq(KD.payoff(byId.straddle.legs).length, 80, s + ' payoff defaults to 80 points'); near(KD.payoff(byId.straddle.legs)[0].px, y.last * 0.8, 0.006, s + ' payoff defaults to ±20% around the spot');
    eq(KD.templates(s, '20270115')[0].legs[0].expiryId, '20270115', s + ' templates for another expiry'); ok(KD.templates(s, '20270115')[0].legs[0].price > lc.price, s + ' a later long call costs more');
    KD.EXPIRIES.forEach((e) => { const ks = new Set(KD.chain(s, e.id).rows.map((r) => r.strike)); ok(KD.templates(s, e.id).every((t) => t.legs.every((l) => l.kind === 'stk' || ks.has(l.strike))), `${s} ${e.label}: every template strike is on the chain`); });
  });
  same(KD.templates('NOPE'), [], 'no templates for an unknown symbol'); ['SPX', 'NDX', 'RUT', 'VIX', 'US10Y', 'ES'].forEach((s) => same([KD.chain(s), KD.expiries(s), KD.templates(s)], [null, [], []], s + ' has no options in this kit: chain, expiries and templates agree'));
  ['SOXL', 'MU', 'F', 'COIN'].forEach((s) => { const T = KD.templates(s), ks = new Set(KD.chain(s).rows.map((r) => r.strike)); ok(KD.expiries(s).length === 8 && T.length === 6 && T.every((t) => t.legs.every((l) => l.kind === 'stk' || ks.has(l.strike))), s + ' (outside the watchlist) has expiries, a chain and templates on it'); });
  // warnings
  const W = (legs, s) => KD.strategyStats(legs, s).warnings.join(' | '), o = (right, strike, qty, expiryId = '20261218') => ({ kind: 'opt', right, strike, expiryId, qty });
  ok(/naked/i.test(W([o('C', 190, -1)], 'NVDA')), 'a naked short call is flagged'); { const n = KD.strategyStats([o('C', 190, -1)], 'NVDA'); ok(n.unlimitedLoss && n.maxLoss === null && n.maxProfit > 0 && n.buyingPower > 2000 && n.net < 0, 'a naked short call: unlimited loss, a margin requirement'); }
  ok(!/naked/i.test(W([{ kind: 'stk', qty: 100, price: 184.35 }, o('C', 190, -1)], 'NVDA')) && !/naked/i.test(W([o('C', 190, -1), o('C', 195, 1)], 'NVDA')), 'a covered or spread call is not naked');
  ok(/in the money/i.test(W([o('P', 195, -1)], 'NVDA')) && /in the money/i.test(W([o('C', 175, -1), o('C', 180, 1)], 'NVDA')) && !/in the money/i.test(W([o('P', 175, -1)], 'NVDA')), 'short in-the-money options warn about assignment');
  ok(/today/i.test(W([o('C', 185, 1, '20261204')], 'NVDA')) && /7 days/.test(W([o('C', 185, 1, '20261211')], 'NVDA')) && !/Expires/.test(W([o('C', 185, 1)], 'NVDA')), 'near expiries warn about time decay');
  // the held put as a strategy agrees with the position
  const h = KD.strategyStats([{ ...o('P', 340, -2), price: 8.95 }], 'TSLA'), p = KD.POSITIONS[7];
  same([h.net, h.netLabel, h.maxProfit, h.maxLoss, h.breakevens], [-1790, 'credit', 1790, r2(-(340 - 8.95) * 200), [331.05]], 'the held put as a strategy: credit 1,790, breakeven 331.05'); same([h.delta, h.theta, h.vega], [r2(p.delta * p.qty * 100), r2(p.theta * p.qty * 100), r2(p.vega * p.qty * 100)], 'its greeks are the position’s canonical greeks × −200');
  near(KD.strategyStats([o('P', 340, -2)], 'TSLA').net, -1790, 0.011, 'without a price the leg is priced by the model at the mark'); ok(h.pop > 0.5 && h.pop < 0.85, 'a short out-of-the-money put wins more often than not');
  same(KD.strategyStats([], 'NVDA').breakevens, [], 'no legs, no breakevens'); clean(KD.strategyStats([], 'NVDA'), 'stats of no legs'); eq(KD.payoff([], 100, 200, 5, 'NVDA').length, 5, 'payoff of no legs is a flat line'); ok(KD.payoff([], 100, 200, 5, 'NVDA').every((x) => x.atExpiry === 0 && x.today === 0), 'at zero');
  { const legs = KD.templates('NVDA')[0].legs, a = KD.payoff(legs, 150, 220, 8, 'NVDA'); ok(a.every((x) => x.today >= x.atExpiry - 0.011), 'a long option is worth at least its expiry value today'); eq(a[0].atExpiry, -r2(legs[0].price * 100), 'far below the strike a long call loses its premium'); eq(r2(a[7].atExpiry - a[6].atExpiry), 1000, 'above the strike it gains 100 per point'); }
}

// ---------------------------------------------------------------- orders: typed orders
const NLQ = KD.ACCOUNT.netLiq;
{
  const brief = (o) => o && [o.side, o.sym, o.qty, o.qtyMode, o.type, o.px, o.stop, o.close], levels = (o) => o.warnings.map((w) => w.level).join(' '), text = (o) => o.warnings.map((w) => w.text).join(' | ');
  const q = (s) => KD.quote(s), P = (t, o) => KD.parseOrder(t, o);
  // the forms the specification lists
  same(brief(P('buy nvda 100 @ 184')), ['BUY', 'NVDA', 100, 'shares', 'LMT', 184, null, false], 'buy nvda 100 @ 184'); eq(P('buy nvda 100 @ 184').summary, 'Buy 100 NVDA limit 184.00', 'its summary'); same([P('buy nvda 100 @ 184').notional, P('buy nvda 100 @ 184').pctNetLiq, P('buy nvda 100 @ 184').defaults, P('buy nvda 100 @ 184').warnings, P('buy nvda 100 @ 184').ok], [18400, 7.39, [], [], true], 'its numbers');
  same(brief(P('sell aapl 50 stp 220')), ['SELL', 'AAPL', 50, 'shares', 'STP', null, 220, false], 'sell aapl 50 stp 220'); eq(P('sell aapl 50 stp 220').summary, 'Sell 50 AAPL stop 220.00', 'its summary'); eq(P('sell aapl 50 stp 220').notional, 11000, 'a stop order is sized at its stop price');
  same(brief(P('buy nvda $5000')), ['BUY', 'NVDA', Math.floor(5000 / q('NVDA').ask), 'usd', 'LMT', q('NVDA').ask, null, false], 'buy nvda $5000: as many shares as 5,000 buys at the ask'); ok(P('buy nvda $5000').notional <= 5000 && P('buy nvda $5000').notional > 5000 - q('NVDA').ask, 'its notional stays under the amount');
  same(brief(P('close nvda')), ['SELL', 'NVDA', 600, 'shares', 'LMT', q('NVDA').bid, null, true], 'close nvda: sells the 600 held shares at the bid'); eq(P('close nvda').summary, `Sell 600 NVDA limit ${KD.fmt.n(q('NVDA').bid)}`, 'its summary');
  same(brief(P('buy 200 amd mkt')), ['BUY', 'AMD', 200, 'shares', 'MKT', null, null, false], 'buy 200 amd mkt'); eq(P('buy 200 amd mkt').summary, 'Buy 200 AMD market', 'its summary'); eq(levels(P('buy 200 amd mkt')), 'info', 'a market order in regular hours carries a note'); eq(P('buy 200 amd mkt').notional, r2(200 * q('AMD').ask), 'a market order is sized at the ask');
  same(brief(P('b 100 nvda')), ['BUY', 'NVDA', 100, 'shares', 'LMT', q('NVDA').ask, null, false], 'b 100 nvda: no price means a limit at the ask'); ok(/ask/.test(P('b 100 nvda').defaults.join()) && P('b 100 nvda').defaults.length === 1, 'and says so');
  same(brief(P('sell 50 aapl 222.5')), ['SELL', 'AAPL', 50, 'shares', 'LMT', 222.5, null, false], 'sell 50 aapl 222.5'); same(brief(P('sell 50 aapl')), ['SELL', 'AAPL', 50, 'shares', 'LMT', q('AAPL').bid, null, false], 'a sell without a price is a limit at the bid'); ok(/bid/.test(P('sell 50 aapl').defaults.join()), 'and says so');
  ['BUY NVDA 100 @ 184', '  buy   nvda   100   @184  ', 'Buy Nvda 100 @184', 'buy 100 nvda @ 184', 'buy nvda 100 at 184', 'buy nvda 100 lmt 184', 'buy 100 nvda limit 184.00', 'long nvda 100 184'].forEach((t) => same(P(t), P('buy nvda 100 @ 184'), `"${t}" reads like the plain form`));
  same(brief(P('s 50 aapl 222.5')), brief(P('sell 50 aapl 222.5')), 's is sell'); same(brief(P('SELL AAPL 50 STOP 220')), brief(P('sell aapl 50 stp 220')), 'stop is stp');
  // more forms
  same(brief(P('buy nvda')), ['BUY', 'NVDA', 100, 'shares', 'LMT', q('NVDA').ask, null, false], 'no quantity means 100 shares'); eq(P('buy nvda').defaults.length, 2, 'and both assumptions are listed');
  same(brief(P('close aapl 100')), ['SELL', 'AAPL', 100, 'shares', 'LMT', q('AAPL').bid, null, true], 'close aapl 100 closes part'); same([P('sell 100 nvda @ 186 gtc').tif, P('sell 100 nvda @ 186').tif], ['GTC', 'DAY'], 'time in force');
  same(brief(P('buy nvda 100 stp 186 lmt 187')), ['BUY', 'NVDA', 100, 'shares', 'STP LMT', 187, 186, false], 'a stop limit'); eq(P('buy nvda 100 stp 186 lmt 187').summary, 'Buy 100 NVDA stop 186.00 limit 187.00', 'its summary');
  same(brief(P('buy nvda risk 500 stp 180')), ['BUY', 'NVDA', Math.floor(500 / (q('NVDA').ask - 180)), 'risk', 'LMT', q('NVDA').ask, 180, false], 'risk sizing: 500 at risk to a stop at 180'); same([P('buy 1,000 intc').qty, P('buy nvda 1k').qty, P('buy nvda $2.5k').qtyMode], [1000, 1000, 'usd'], 'thousands');
  same(brief(P('short tsla 5 @ 350')), ['SELL', 'TSLA', 5, 'shares', 'LMT', 350, null, false], 'short is sell'); eq(P('buy mu 10').sym, 'MU', 'symbols outside the watchlist work');
  [null, undefined, '', '   ', 'hello', 'buy', 'nvda 100', 'what is nvda', '100'].forEach((t) => eq(P(t), null, `${JSON.stringify(t)} is not an order`));
  // warnings
  ok(/short/.test(text(P('sell nvda 700'))) && /100 shares/.test(text(P('sell nvda 700'))) && levels(P('sell nvda 700')).includes('warn') && P('sell nvda 700').ok, 'selling more than held warns that it opens a short'); ok(!/short/.test(text(P('sell nvda 600'))), 'selling what is held does not'); ok(/short/.test(text(P('sell tsla 10'))), 'selling a stock that is not held opens a short');
  ok(levels(P('sell nvda 100 stp 190')) === 'block' && /below/.test(text(P('sell nvda 100 stp 190'))) && !P('sell nvda 100 stp 190').ok, 'a sell stop above the market is blocked'); ok(levels(P('buy nvda 100 stp 180')) === 'block' && /above/.test(text(P('buy nvda 100 stp 180'))), 'a buy stop below the market is blocked'); eq(levels(P('sell nvda 100 stp 180')), '', 'a sell stop below the market is fine');
  ok(levels(P('buy 200 amd mkt', { minute: 1000 })) === 'block' && !P('buy 200 amd mkt', { minute: 1000 }).ok && levels(P('buy 200 amd mkt', { minute: 300 })) === 'block', 'a market order outside the regular session is blocked'); eq(levels(P('buy 200 amd @ 141', { minute: 1000 })), '', 'a limit order outside the regular session is fine');
  ok(/through the market/.test(text(P('buy nvda 100 @ 195'))) && /through the market/.test(text(P('sell nvda 100 @ 170'))) && P('buy nvda 100 @ 195').ok, 'a limit more than 3% through the market warns'); eq(levels(P('buy nvda 100 @ 189')), '', '2.5% through the market does not'); eq(levels(P('buy nvda 100 @ 150')), '', 'a limit far away from the market does not');
  ok(/Large order: 148\.2% of net liquidation/.test(text(P('buy nvda 2000'))), 'an order above 25% of net liquidation warns'); { const a = Math.floor((0.25 * NLQ) / q('NVDA').ask); eq(levels(P(`buy nvda ${a}`)), '', `${a} NVDA is just under 25%`); eq(levels(P(`buy nvda ${a + 2}`)), 'warn', `${a + 2} NVDA is just over`); }
  same([brief(P('buy xyz 100')), levels(P('buy xyz 100')), P('buy xyz 100').ok], [['BUY', 'XYZ', 100, 'shares', 'LMT', null, null, false], 'block', false], 'an unknown symbol is blocked (the typed quantity stays)'); ok(/Unknown symbol XYZ/.test(text(P('buy xyz 100'))), 'and named');
  ok(text(P('buy spx 1')) === 'An index cannot be traded. Trade its ETF or its options.' && !P('buy spx 1').ok && /Unknown symbol ES/.test(text(P('buy es 1'))), 'an index cannot be traded; ES is unknown'); ok(/hold no AMZN/.test(text(P('close amzn'))) && !P('close amzn').ok, 'closing what is not held is blocked'); ok(/option/.test(text(P('close tsla'))), 'closing TSLA points to the option');
  ok(!P('buy nvda 0').ok && /zero/i.test(text(P('buy nvda 0'))), 'a zero quantity is blocked'); ok(!P('buy nvda risk 500').ok && /stop/.test(text(P('buy nvda risk 500'))), 'risk sizing without a stop is blocked');
  ['buy nvda 100 @ 184', 'sell aapl 50 stp 220', 'buy nvda $5000', 'close nvda', 'buy 200 amd mkt', 'b 100 nvda', 'sell 50 aapl 222.5', 'sell nvda 700', 'buy xyz 100', 'buy nvda risk 500 stp 180', 'buy mu 10 @ 118'].forEach((t) => {
    const o = P(t); clean({ ...o, px: o.px || 0, stop: o.stop || 0 }, `parseOrder("${t}")`);
    ok(['BUY', 'SELL'].includes(o.side) && ['shares', 'usd', 'risk'].includes(o.qtyMode) && ['LMT', 'MKT', 'STP', 'STP LMT'].includes(o.type) && typeof o.close === 'boolean' && typeof o.summary === 'string' && o.summary && Array.isArray(o.defaults) && Array.isArray(o.warnings), `parseOrder("${t}") has the documented shape`);
    ok(o.warnings.every((w) => ['info', 'warn', 'block'].includes(w.level) && w.text) && o.ok === !o.warnings.some((w) => w.level === 'block'), `parseOrder("${t}") warnings and ok`); eq(o.pctNetLiq, Math.round((o.notional / NLQ) * 1e4) / 100, `parseOrder("${t}") share of net liquidation`);
  });
  eq(P('b 100 nvda', { tick: 9 }).px, KD.quote('NVDA', 9).ask, 'parseOrder follows the tick it is given');
  // words the parser does not know are named, never dropped silently
  { const o = P('sell 100 nvda tral 2'); same(brief(o), ['SELL', 'NVDA', 100, 'shares', 'LMT', 2, null, false], 'an unknown word leaves the rest of the order as typed'); ok(levels(o).includes('warn') && /tral/.test(text(o)), 'and the words that were not understood are named'); }
  ok(/25%/.test(text(P('buy nvda 25%'))) && /zap/.test(text(P('buy nvda 10 zap'))), 'unknown words and percentages are named too'); ['buy nvda 100 @ 184', 'close nvda', 'buy 200 amd mkt', 'sell aapl 50 stp 220', 'buy nvda $5000', 'buy nvda at market', 'sell 100 nvda @ 186 gtc'].forEach((t) => ok(!/Ignored/.test(text(P(t))), `"${t}" is understood in full`));
  same([P('buy 100 shares of nvda'), P('buy 100 sh nvda'), P('buy 100 share nvda'), P('buy nvda 100 shares')], [P('buy 100 nvda'), P('buy 100 nvda'), P('buy 100 nvda'), P('buy 100 nvda')], 'the word shares is understood');
  same([P('buy 1.5k nvda').qty, P('buy 1.5k nvda').px, P('buy nvda 2k @ 184').qty, P('sell 50 aapl 222.5').px], [1500, q('NVDA').ask, 2000, 222.5], 'a number with k is a quantity, a number with decimals a price');
  same([P('sell 10 aapl ioc @ 222').tif, P('buy nvda 100 opg').tif, P('buy nvda 100 day').tif], ['IOC', 'OPG', 'DAY'], 'more times in force'); ok(KD.TIFS.some((x) => x.id === 'IOC') && KD.TIFS.some((x) => x.id === 'OPG'), 'which the kit lists');
  { const o = P('buy nvda amd 100'); ok(o.sym === 'NVDA' && /amd/.test(text(o)), 'the first symbol is the order, a second one is named as not understood'); ok(/Unknown symbol ZZZZ/.test(text(P('buy 100 zzzz now'))) && /Unknown symbol ZZZZ/.test(text(P('buy 100 shares of zzzz'))), 'the unknown symbol is the first unknown word'); }
  ['buy constructor 5', 'buy __proto__ 5', 'buy tostring', 'sell hasownproperty 1', 'buy 100'].forEach((t) => eq(P(t), null, `"${t}" is not an order`));
}

// ---------------------------------------------------------------- orders: ticket, what-if, review, describe
{
  const A = KD.ACCOUNT, T = (d, k) => KD.ticket(d, k), base = { sym: 'NVDA', side: 'BUY', type: 'LMT', qtyMode: 'shares', qty: 100, entry: 184 };
  const KEYS = ['shares', 'notional', 'pctNetLiq', 'positionAfter', 'buyingPowerAfter', 'riskUsd', 'rewardUsd', 'rMultiple', 'distanceToStopPct', 'estCommission', 'valid', 'problems', 'warnings'];
  const t0 = T(base); ok(KEYS.every((k) => k in t0), 'ticket has every documented field');
  same([t0.shares, t0.price, t0.notional, t0.pctNetLiq, t0.positionAfter, t0.buyingPowerAfter, t0.estCommission, t0.valid, t0.problems, t0.warnings], [100, 184, 18400, 7.39, { qty: 700, avg: Math.round(((600 * 176.2 + 100 * 184) / 700) * 1e4) / 1e4 }, A.buyingPower - 18400, 0.35, true, [], []], 'a plain limit ticket');
  same([t0.riskUsd, t0.rewardUsd, t0.rMultiple, t0.distanceToStopPct, t0.stop], [null, null, null, null, null], 'without a stop there is no risk to show');
  // risk mode: shares = floor(risk / |entry − stop|)
  const tr = T({ ...base, qtyMode: 'risk', risk: 500, stop: 180, target: 196, bracket: true });
  same([tr.shares, tr.riskUsd, tr.rewardUsd, tr.rMultiple, tr.distanceToStopPct, tr.stop, tr.valid], [125, 500, 1500, 3, -2.17, 180, true], 'risk 500, entry 184, stop 180, target 196: 125 shares, 3R');
  for (let i = 0; i < 60; i++) {
    const s = SYMS[i % 15], last = KD.SY[s].last, buy = i % 2 === 0, entry = r2(last * (1 + ((i % 7) - 3) * 0.002)), gap = r2(last * (0.004 + (i % 5) * 0.006)), stop = r2(buy ? entry - gap : entry + gap), risk = 100 + i * 37;
    const t = T({ sym: s, side: buy ? 'BUY' : 'SELL', type: 'LMT', qtyMode: 'risk', risk, entry, stop });
    eq(t.shares, Math.floor(risk / Math.abs(entry - stop)), `risk mode ${s} ${buy ? 'buy' : 'sell'}: shares = floor(${risk} / |${entry} − ${stop}|)`); ok(t.riskUsd <= risk + 1e-9 && t.riskUsd > risk - Math.abs(entry - stop) - 1e-9 && t.notional === r2(t.shares * entry), `risk mode ${s}: the risk stays within the amount`);
    near(t.distanceToStopPct, (stop / entry - 1) * 100, 0.006, `risk mode ${s}: distance to the stop`); clean({ ...t, rewardUsd: 0, rMultiple: 0 }, `risk mode ${s} ticket`);
  }
  same([T({ ...base, qtyMode: 'usd', usd: 5000 }).shares, T({ ...base, qtyMode: 'usd', usd: 5000 }).notional], [27, 4968], 'dollar mode: floor(5,000 / 184)'); eq(T({ ...base, qtyMode: 'usd', usd: 100 }).valid, false, 'too few dollars for one share');
  // position after
  same(T({ ...base, side: 'SELL', qty: 200, entry: 186 }).positionAfter, { qty: 400, avg: 176.2 }, 'selling part keeps the average cost'); same(T({ ...base, side: 'SELL', qty: 600, entry: 186 }).positionAfter, { qty: 0, avg: 0 }, 'selling all leaves nothing');
  { const t = T({ ...base, side: 'SELL', qty: 700, entry: 186 }); same(t.positionAfter, { qty: -100, avg: 186 }, 'selling more than held leaves a short at the sale price'); ok(t.valid && /short/.test(t.warnings.map((w) => w.text).join()), 'and warns'); }
  same(T({ sym: 'AMZN', side: 'BUY', type: 'LMT', qty: 10, entry: 217 }).positionAfter, { qty: 10, avg: 217 }, 'a new position'); same(T({ sym: 'TSLA', side: 'SELL', type: 'LMT', qty: 10, entry: 350 }).positionAfter, { qty: -10, avg: 350 }, 'a new short (the TSLA option is not shares)');
  // order types
  { const m = T({ sym: 'AMD', side: 'BUY', type: 'MKT', qty: 200 }), q = KD.quote('AMD'); same([m.price, m.notional, m.valid], [q.ask, r2(200 * q.ask), true], 'a market ticket is priced at the ask'); eq(T({ sym: 'AMD', side: 'SELL', type: 'MKT', qty: 200 }).price, q.bid, 'or at the bid when selling'); eq(m.warnings[0].level, 'info', 'with a note');
    eq(T({ sym: 'AMD', side: 'BUY', type: 'MKT', qty: 200 }, 7).price, KD.quote('AMD', 7).ask, 'the ticket follows the tick'); }
  const bad = (d, re, msg) => { const t = T(d); ok(!t.valid && t.problems.some((p) => re.test(p)), `${msg}: ${JSON.stringify(t.problems)}`); };
  { const t = T({ sym: 'AMD', side: 'BUY', type: 'MKT', qty: 200, hours: 'extended' }); ok(t.valid && t.warnings.some((w) => w.level === 'warn' && w.text === 'A market order fills in regular hours only. Use a limit to trade outside them.'), 'a market order with extended hours: allowed, with the warning line'); }
  bad({ sym: 'AMD', side: 'BUY', type: 'STP', qty: 200, entry: 143, hours: 'early' }, /^The Early sessions take limit orders only\.$/, 'Early takes limit orders only');
  ok(T({ sym: 'AMD', side: 'BUY', type: 'LMT', qty: 200, entry: 141, hours: 'early' }).valid && T({ sym: 'AMD', side: 'BUY', type: 'STP', qty: 200, entry: 143 }).valid, 'an Early limit and a regular buy stop above the market are fine');
  bad({ sym: 'AMD', side: 'BUY', type: 'STP', qty: 200, entry: 139 }, /above the market/, 'a buy stop below the market'); bad({ sym: 'NVDA', side: 'SELL', type: 'STP', qty: 100, entry: 190 }, /below the market/, 'a sell stop above the market');
  bad({ ...base, qty: 3000 }, /buying power/, 'more than the buying power allows'); bad({ ...base, entry: 0 }, /limit price/, 'no limit price'); bad({ ...base, type: 'STP', entry: null }, /stop price/, 'no stop price'); bad({ ...base, qty: 0 }, /zero/i, 'no quantity');
  bad({ ...base, bracket: true, stop: 188 }, /stop is on the wrong side/, 'a protective stop above a buy'); bad({ ...base, bracket: true, stop: 180, target: 180 }, /target is on the wrong side/, 'a target below a buy'); bad({ ...base, side: 'SELL', entry: 186, bracket: true, stop: 182 }, /wrong side/, 'a protective stop below a sell');
  bad({ ...base, qtyMode: 'risk', risk: 500, stop: 184 }, /Risk sizing/, 'risk sizing with the stop at the entry'); bad({ ...base, type: 'STP', entry: 190, algo: 'Adaptive' }, /Adaptive/, 'IB Adaptive on a stop order'); bad({ ...base, algo: 'Adaptive', hours: 'extended' }, /Adaptive/, 'IB Adaptive outside regular hours');
  ok(T({ ...base, algo: 'Adaptive' }).valid, 'IB Adaptive on a regular-hours limit order is fine'); eq(T({ ...base, conditions: [{ kind: 'price', sym: 'SPY', op: 'above', px: 615 }] }).warnings[0].level, 'info', 'a condition adds a note');
  { const t = T({ sym: 'NVDA', side: 'SELL', type: 'TRAIL', qty: 600, trail: { pct: 2 } }); same([t.price, t.valid, t.positionAfter], [r2(184.35 * 0.98), true, { qty: 0, avg: 0 }], 'a 2% trailing stop starts 2% under the last price'); eq(T({ sym: 'NVDA', side: 'SELL', type: 'TRAIL', qty: 600, trail: { amt: 1.5 } }).price, 182.85, 'a 1.50 trailing stop');
    bad({ sym: 'NVDA', side: 'SELL', type: 'TRAIL', qty: 600 }, /trailing/, 'a trailing stop without an amount'); const b = T({ ...base, trail: { amt: 1.5 } }); same([b.stop, b.riskUsd, b.distanceToStopPct], [182.5, 150, -0.82], 'a trailing stop attached to a limit entry'); }
  ok(T({ ...base, type: 'STP LMT', entry: 187, trigger: 186 }).valid && !T({ ...base, type: 'STP LMT', entry: 183, trigger: 182 }).valid, 'a stop limit needs its trigger on the far side of the market');
  { const t = T({ sym: 'SPX', side: 'BUY', type: 'LMT', qty: 1, entry: 6800 }); ok(!t.valid && t.problems[0] === 'An index cannot be traded. Trade its ETF or its options.' && t.warnings[0].level === 'block', 'an index ticket answers a block-level warning'); }
  [{ sym: 'ZZZ', qty: 5 }, {}, null, undefined, { sym: 'ES', qty: 1, entry: 6800 }].forEach((d) => { const t = T(d); ok(!t.valid && /Unknown symbol/.test(t.problems[0]) && t.shares === 0 && t.notional === 0 && KEYS.every((k) => k in t), `ticket(${JSON.stringify(d)}) is an empty, invalid ticket`); });
  SYMS.forEach((s) => { const q = KD.quote(s), t = T({ sym: s, side: 'BUY', type: 'LMT', qty: 10, entry: q.ask }); ok(t.valid && t.shares === 10 && t.notional === r2(10 * q.ask) && t.estCommission === 0.35, s + ' a small limit ticket is valid'); eq(t.valid, t.problems.length === 0, s + ' valid means no problems'); });
  eq(T({ ...base, qty: 1000 }).estCommission, 3.5, 'commission: 0.0035 a share'); eq(T({ sym: 'INTC', side: 'BUY', type: 'LMT', qty: 1, entry: 24 }).estCommission, 0.24, 'commission: at most 1% of the trade value');
  // what-if
  const w = KD.whatIf({ sym: 'NVDA', side: 'BUY', qty: 100, type: 'LMT', px: 184 });
  same(w, { initMarginBefore: A.initMargin, initMarginChange: 4600, initMarginAfter: A.initMargin + 4600, maintMarginBefore: A.maintMargin, maintMarginChange: 3680, maintMarginAfter: A.maintMargin + 3680, equityWithLoanBefore: A.equityWithLoan, equityWithLoanAfter: r2(A.equityWithLoan - 0.65), commissionMin: 0.35, commissionMax: 0.65, warningText: '', hoursProblems: [], refusal: null }, 'whatIf for 100 NVDA at 184');
  SYMS.forEach((s) => { const y = KD.SY[s], x = KD.whatIf({ sym: s, side: 'BUY', qty: 100, px: y.last }), rate = x.initMarginChange / (100 * y.last);
    near(rate, s === 'TSLA' ? 0.4 : y.type === 'ETF' ? 0.15 : 0.25, 1e-6, `${s} initial margin is ${s === 'TSLA' ? 'more' : y.type === 'ETF' ? 'less' : 'about 25%'} of the notional`); near(x.maintMarginChange, 0.8 * x.initMarginChange, 0.011, s + ' maintenance margin is lower');
    ok(x.initMarginAfter === r2(x.initMarginBefore + x.initMarginChange) && x.maintMarginAfter === r2(x.maintMarginBefore + x.maintMarginChange) && x.commissionMax >= x.commissionMin && x.equityWithLoanAfter === r2(x.equityWithLoanBefore - x.commissionMax), s + ' whatIf adds up'); clean(x, s + ' whatIf'); });
  ok(KD.whatIf({ sym: 'NVDA', side: 'SELL', qty: 600, px: 184 }).initMarginChange === -27600 && KD.whatIf({ sym: 'NVDA', side: 'SELL', qty: 600, px: 184 }).initMarginAfter < A.initMargin, 'selling held shares releases margin'); ok(KD.whatIf({ sym: 'NVDA', side: 'SELL', qty: 700, px: 184 }).initMarginChange > -27600, 'going short past flat takes margin again');
  same([KD.whatIf({ sym: 'NVDA', side: 'BUY', qty: 1000, px: 184 }).commissionMin, KD.whatIf({ sym: 'INTC', side: 'BUY', qty: 10, px: 24 }).commissionMin, KD.whatIf({ sym: 'INTC', side: 'BUY', qty: 1, px: 24 }).commissionMin], [3.5, 0.35, 0.24], 'commission: 0.0035 a share, at least 0.35, at most 1% of the trade');
  ok(/reject/.test(KD.whatIf({ sym: 'NVDA', side: 'BUY', qty: 5000, px: 184 }).warningText) && KD.whatIf({ sym: 'NVDA', side: 'BUY', qty: 500, px: 184 }).warningText === '', 'IB’s warning text appears when margin would exceed equity');
  eq(KD.whatIf({ sym: 'TSLA', side: 'BUY', qty: 100, type: 'MKT' }).initMarginChange, r2(0.4 * 100 * KD.quote('TSLA').ask), 'a market order is priced at the ask'); [{}, undefined, { sym: 'NOPE', qty: 5 }].forEach((o) => { const x = KD.whatIf(o); ok(x.initMarginChange === 0 && x.commissionMin === 0 && x.initMarginAfter === A.initMargin, 'whatIf of nothing changes nothing'); });
  // review sheet
  const ids = (o) => KD.reviewWarnings(o).map((x) => x.id).join(' ');
  eq(ids({ sym: 'NVDA', side: 'SELL', type: 'MKT', qty: 600, close: true }), 'market cancel-o1 size', 'closing NVDA at market: market order, cancels the stop, size'); ok(/Sell stop 172\.00 × 600/.test(KD.reviewWarnings({ sym: 'NVDA', side: 'SELL', type: 'MKT', qty: 600, close: true })[1].text), 'the cancelled stop is named');
  eq(ids({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 100, px: 184, hours: 'extended' }), 'hours', 'outside regular hours'); eq(ids({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 1000, px: 184, mode: 'LIVE' }), 'size live', 'a large order on a LIVE account'); eq(ids({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 10, px: 184 }), '', 'a small paper order needs no warning');
  eq(ids({ sym: 'TSLA', side: 'SELL', type: 'LMT', qty: 10, px: 350 }), 'short', 'a short sale'); eq(ids({ sym: 'AAPL', side: 'SELL', type: 'LMT', qty: 300, px: 221, close: true }), 'cancel-o3 size', 'closing AAPL cancels its limit order'); eq(ids({ sym: 'AAPL', side: 'SELL', type: 'LMT', qty: 300, px: 221, close: true, orders: [] }), 'size', 'a board passes its own orders when one was cancelled');
  eq(ids({ sym: 'MSFT', side: 'SELL', type: 'LMT', qty: 120, px: 451, close: true }), '', 'closing MSFT has nothing attached'); same(KD.reviewWarnings(), [], 'reviewWarnings of nothing');
  KD.reviewWarnings({ sym: 'NVDA', side: 'SELL', type: 'MKT', qty: 600, close: true, hours: 'extended', mode: 'LIVE' }).forEach((x) => ok(x.id && x.text && typeof x.mustTick === 'boolean' && x.mustTick === (x.id !== 'hours'), `review row ${x.id}`));
  // orders in words
  { const x = KD.describeOrder(KD.ORDERS[0]); same([x.title, x.detail, x.distancePct, x.distanceText], ['Sell stop 172.00', '600 NVDA · GTC', -6.7, '6.7% below the market'], 'describeOrder of the NVDA stop'); }
  same(KD.ORDERS.map((o) => KD.describeOrder(o).title + ' | ' + KD.describeOrder(o).detail + ' | ' + KD.describeOrder(o).distanceText), ['Sell stop 172.00 | 600 NVDA · GTC | 6.7% below the market', 'Buy limit 134.00 | 200 AMD · GTC · extended hours | 5.0% below the market', 'Sell limit 238.00 | 100 AAPL · GTC | 7.6% above the market', 'Buy limit 596.00 | 20 META · DAY | 1.1% below the market'], 'the four working orders in words');
  KD.ORDERS.forEach((o) => { eq(KD.describeOrder(o).distancePct, Math.round((o.px / KD.SY[o.sym].last - 1) * 1e4) / 100, o.id + ' distance %'); const d9 = KD.describeOrder(o, 9); eq(d9.distancePct, Math.round((o.px / KD.quote(o.sym, 9).last - 1) * 1e4) / 100, o.id + ' distance follows the tick'); });
  { const x = KD.describeOrder({ sym: 'NVDA', side: 'BUY', type: 'MKT', qty: 100 }); same([x.title, x.detail, x.distancePct, x.distanceText], ['Buy market', '100 NVDA · DAY', 0, 'at the market'], 'a market order in words'); } eq(KD.describeOrder({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 1500, px: 184.35, tif: 'DAY' }).detail, '1,500 NVDA · DAY', 'thousands in the detail');
  eq(KD.describeOrder({ sym: 'NVDA', side: 'SELL', type: 'STP LMT', qty: 100, px: 179, stop: 180 }).title, 'Sell stop limit 179.00', 'a stop limit in words'); clean(KD.describeOrder({ sym: 'NOPE', side: 'BUY', type: 'LMT', qty: 1, px: 5 }), 'describeOrder of an unknown symbol');
}

// ---------------------------------------------------------------- portfolio maths
{
  const A = KD.ACCOUNT, R = KD.positionRows(), spy = KD.SY.SPY.last;
  eq(R.length, 8, 'positionRows: 8 rows'); same(KD.positionRows(0), R, 'positionRows tick defaults to 0'); clean(R, 'positionRows');
  R.forEach((r) => {
    const p = KD.POSITIONS.find((x) => x.id === r.id), opt = p.kind === 'OPT', y = KD.SY[p.sym];
    same([r.qty, r.avg, r.dayPnl, r.unrealized, r.kind, r.sym], [p.qty, p.avg, p.dayPnl, p.unrealized, p.kind, p.sym], `${r.id} row carries the canonical position`);
    eq(r.last, opt ? p.mark : y.last, `${r.id} last`); eq(r.marketValue, r2(p.qty * r.last * p.mult), `${r.id} market value`); eq(r.pctNetLiq, Math.round((r.marketValue / A.netLiq) * 1e4) / 100, `${r.id} share of net liquidation`);
    eq(r.unrealizedPct, Math.round((p.unrealized / Math.abs(p.avg * p.qty * p.mult)) * 1e4) / 100, `${r.id} unrealized %`); eq(r.name, opt ? 'TSLA Dec 18 2026 340 Put' : y.name, `${r.id} name`); eq(r.label, opt ? 'TSLA Dec 18 340 P' : p.sym, `${r.id} label`);
    eq(r.betaWeightedDelta, Math.round(((opt ? p.qty * 100 * p.delta : p.qty) * y.last * y.beta / spy) * 10) / 10, `${r.id} beta-weighted delta in SPY shares`); eq(r.beta, y.beta, `${r.id} beta`); eq(r.underlyingLast, y.last, `${r.id} underlying last`);
    if (!opt) eq(r.chgPct, y.chg, `${r.id} day change % is the symbol's`); else near(r.chgPct, ((p.mark / (p.mark + p.dayPnl / (-p.qty * 100)) - 1) * 100), 0.011, 'the option’s day change % is against its own previous mark');
    same(r.orders.map((o) => o.id), KD.ORDERS.filter((o) => !opt && o.sym === p.sym).map((o) => o.id), `${r.id} working orders are attached`); r.orders.forEach((o) => { const x = KD.describeOrder(o); same([o.title, o.detail, o.distanceText, o.state, o.stateNote, o.hours], [x.title, x.detail, x.distanceText, x.state, x.stateNote, x.hours], `${r.id} attached order ${o.id} is described`); });
  });
  same(R.filter((r) => r.orders.length).map((r) => r.id + ':' + r.orders.map((o) => o.id).join('+')), ['NVDA:o1', 'AAPL:o3', 'META:o4', 'AMD:o2'], 'which rows carry orders'); eq(R[4].betaWeightedDelta, 200, '200 SPY shares are 200 SPY deltas');
  const T = KD.totals(R);
  same([T.count, T.stockValue, T.optionValue, T.dayPnl, T.unrealized, T.marketValue], [8, A.stockValue, A.optionValue, A.dayPnl, A.unrealized, r2(A.stockValue + A.optionValue)], 'totals(rows) are the account’s numbers'); same(KD.totals(), T, 'totals() uses all rows');
  eq(T.betaWeightedDelta, Math.round(sum(R, (r) => r.betaWeightedDelta) * 10) / 10, 'total beta-weighted delta'); near(T.pctNetLiq, ((A.stockValue + A.optionValue) / A.netLiq) * 100, 0.05, 'total share of net liquidation'); near((A.stockValue - A.optionValue) / A.netLiq, A.leverage, 0.005, 'leverage follows from the rows');
  { const sub = R.filter((r) => ['NVDA', 'AMD'].includes(r.id)), t = KD.totals(sub); same([t.count, t.marketValue, t.dayPnl, t.unrealized], [2, r2(110610 + 56448), r2(3295 + 1623), 9578], 'totals of a subset (the Semis list)'); same(KD.totals([]), { count: 0, marketValue: 0, stockValue: 0, optionValue: 0, dayPnl: 0, unrealized: 0, pctNetLiq: 0, betaWeightedDelta: 0 }, 'totals of nothing'); }
  // while prices tick
  eq(KD.account(), A, 'account(0) is ACCOUNT itself'); eq(KD.account(0).netLiq, A.netLiq, 'account(0).netLiq');
  [1, 7, 33, 250].forEach((k) => {
    const rows = KD.positionRows(k), t = KD.totals(rows), a = KD.account(k), d = r2(t.dayPnl - A.dayPnl); clean(rows, `positionRows(${k})`); clean(a, `account(${k})`);
    rows.forEach((r) => { const p = KD.POSITIONS.find((x) => x.id === r.id), q = KD.quote(p.sym, k);
      if (p.kind === 'STK') { eq(r.last, q.last, `${r.id} tick ${k}: last follows the quote`); eq(r.chgPct, q.chgPct, `${r.id} tick ${k}: change follows the quote`); near(r.dayPnl, p.dayPnl + p.qty * (q.last - KD.SY[p.sym].last), 0.006, `${r.id} tick ${k}: day P&L moves with the price`); near(r.unrealized, (q.last - p.avg) * p.qty, 0.006, `${r.id} tick ${k}: unrealized moves with the price`); }
      else { ok(r.last > 0 && (r.last - p.mark) * (q.last - KD.SY.TSLA.last) <= 0, `tick ${k}: the put moves against TSLA`); near(r.dayPnl, p.dayPnl + p.qty * 100 * (r.last - p.mark), 0.006, `tick ${k}: the put's day P&L moves with its mark`); eq(r.underlyingLast, q.last, `tick ${k}: the put knows its underlying`); }
      eq(r.marketValue, r2(p.qty * r.last * p.mult), `${r.id} tick ${k}: market value`); r.orders.forEach((o) => eq(o.distancePct, KD.describeOrder(o, k).distancePct, `${r.id} tick ${k}: order distance follows the tick`)); });
    // v1.1 (DATA-KIT-V11 D): the P&L is live (reqPnL); the account values stay as of 1:50 PM until IB's next 3-minute refresh
    same([a.dayPnl, a.unrealized], [t.dayPnl, r2(A.unrealized + d)], `account(${k}): the P&L moves with the rows`);
    same(Object.keys(A).filter((x) => x !== 'dayPnl' && x !== 'unrealized').map((x) => a[x]), Object.keys(A).filter((x) => x !== 'dayPnl' && x !== 'unrealized').map((x) => A[x]), `account(${k}): the account values stay at their 1:50 PM figures`);
    near(a.cash + a.stockValue + a.optionValue + a.accruedDividends + a.accruedInterest, a.netLiq, 0.011, `account(${k}): net liquidation still adds up`); eq(a.lookAhead.excessLiquidity < a.excessLiquidity, true, `account(${k}): the look-ahead excess sits beside the excess of the same refresh`);
    eq(sum(rows, (r) => r.pctNetLiq) > 190, true, `positionRows(${k}): shares of net liquidation`);
  });
  ok(new Set([1, 2, 3, 4, 5, 6, 7, 8].map((k) => KD.account(k).dayPnl)).size > 4 && new Set([1, 2, 3, 4, 5, 6, 7, 8].map((k) => KD.account(k).netLiq)).size === 1, 'the day P&L ticks; net liquidation waits for the next refresh');
  // stress
  const S = KD.stress(-5);
  same([S.movePct, S.rows.length, S.curve.length], [-5, 8, 41], 'stress(-5) shape'); clean(S, 'stress(-5)'); same(S.rows.map((r) => r.id), R.map((r) => r.id), 'stress rows follow the positions');
  S.rows.forEach((r) => { const p = R.find((x) => x.id === r.id); if (r.kind === 'STK') { near(r.pnl, p.qty * p.last * p.beta * -0.05, 0.006, `${r.id} loses beta × 5% of its value`); near(r.pct, -5 * p.beta, 0.006, `${r.id} moves by its beta`); } });
  { const o = S.rows[7], p = R[7], dU = p.underlyingLast * p.beta * -0.05; near(o.pnl, p.qty * 100 * (p.delta * dU + 0.5 * p.gamma * dU * dU), 0.006, 'the short put by delta and gamma'); ok(o.pnl < 0, 'the short put loses when the market falls'); }
  eq(S.total, r2(sum(S.rows, (r) => r.pnl)), 'stress total is the sum of the rows'); eq(S.netLiqAfter, r2(A.netLiq + S.total), 'net liquidation after'); ok(S.excessLiquidityAfter < A.excessLiquidity && S.excessLiquidityAfter > 0 && S.buyingPowerAfter < A.buyingPower, 'a fall costs liquidity and buying power');
  same(S.curve.map((c) => c.move), Array.from({ length: 41 }, (_, i) => -10 + i * 0.5), 'the curve runs from −10% to +10% in half points'); ok(S.curve.every((c, i) => !i || c.pnl > S.curve[i - 1].pnl), 'the curve rises with the market'); eq(S.curve[20].pnl, 0, 'no move, no P&L'); eq(S.curve[10].pnl, S.total, 'the curve passes through the table’s total');
  { const z = KD.stress(0); same([z.total, z.netLiqAfter, z.excessLiquidityAfter, z.buyingPowerAfter], [0, A.netLiq, A.excessLiquidity, A.buyingPower], 'stress(0) is the account as it is'); same(KD.stress(), S, 'stress() defaults to −5%'); }
  { const up = KD.stress(10), o = up.rows[7]; ok(o.pnl > 0 && o.pnl <= 1790, `in a rally the short put gains at most its value (${o.pnl})`); ok(up.total > 0 && up.total < -KD.stress(-10).total, 'the short put makes losses larger than gains'); ok(KD.stress(3).rows[7].pnl <= o.pnl && KD.stress(1).rows[7].pnl < KD.stress(3).rows[7].pnl, 'the put’s gain grows, then levels off'); }
  { const a = KD.stress(-5).rows[7].pnl, b = KD.stress(-5, { iv: 5 }).rows[7].pnl, c = KD.stress(-5, { days: 3 }).rows[7].pnl; near(b - a, -2 * 100 * 0.31 * 5, 0.011, 'five volatility points cost the short put its vega × 5'); near(c - a, -2 * 100 * -0.29 * 3, 0.011, 'three days earn the short put its theta × 3'); }
}

// ---------------------------------------------------------------- nothing returns NaN, undefined or Infinity; unknown input does not throw
const CALLS = (K, s) => ({
  px: () => [K.px(s, 0, 600), K.px(s, -3, 100), K.px(s, -200, 800)], quote: () => [K.quote(s), K.quote(s, 11)], bars: () => IVS.map((iv) => K.bars(s, iv, { count: 40 })), bars1: () => K.bars(s, '15m', { day: -2 }),
  ma: () => K.ma(K.bars(s, '5m'), 9).filter((v) => v !== null), hiLo: () => K.hiLo(K.bars(s, '5m')), spark: () => K.spark(s), dayStats: () => [K.dayStats(s, 0), K.dayStats(s, -1)], volumeProfile: () => K.volumeProfile(s, -1), volHistory: () => K.volHistory(s),
  depth: () => K.depth(s, 4), prints: () => K.prints(s, 4), expiries: () => K.expiries(s), chain: () => K.chain(s, '20270115', 2), templates: () => K.templates(s), payoff: () => K.payoff(K.templates(s)[4].legs, null, null, 30, s),
  stats: () => { const x = K.strategyStats(K.templates(s)[4].legs, s); return { ...x, maxProfit: x.maxProfit || 0, maxLoss: x.maxLoss || 0 }; }, ticket: () => { const t = K.ticket({ sym: s, side: 'BUY', type: 'LMT', qtyMode: 'risk', risk: 300, entry: K.quote(s).ask, stop: r2(K.quote(s).ask * 0.97), target: r2(K.quote(s).ask * 1.06), bracket: true }, 3); return t; },
  whatIf: () => K.whatIf({ sym: s, side: 'BUY', qty: 50 }), parse: () => { const o = K.parseOrder(`buy ${s} 10 @ ${K.quote(s).ask}`); return { ...o, stop: 0 }; }, describe: () => K.describeOrder({ sym: s, side: 'SELL', type: 'LMT', px: K.quote(s).ask * 1.02, qty: 5 }), review: () => K.reviewWarnings({ sym: s, side: 'BUY', type: 'MKT', qty: 5 })
});
const GLOBALS = (K) => ({ strip: () => [K.strip(), K.strip(5, 1000)], sessionInfo: () => [0, 235, 400, 832, 1000, 1300].map((m) => K.sessionInfo(m)), dayInfo: () => [0, -1, -7, -8, 3].map((d) => { const x = K.dayInfo(d); return { ...x, pnl: x.pnl || 0, closeMinute: x.closeMinute || 0 }; }),
  calendar: () => K.calendar(2026, 10).flat().map((c) => ({ ...c, pnl: c.pnl || 0 })), events: () => [K.events(0), K.events(-1), K.events(-3)], accountAt: () => [K.accountAt(0, 700), K.accountAt(-1, 1300), K.accountAt(-9, 100)], positionsAt: () => [K.positionsAt(0, 700), K.positionsAt(-2, 900)],
  search: () => [K.search('a'), K.search('semi')], positionRows: () => [K.positionRows(), K.positionRows(12)], totals: () => K.totals(K.positionRows(12)), account: () => K.account(12), stress: () => [K.stress(-5), K.stress(4, { iv: 3, days: 2 })], scanners: () => K.SCANNERS,
  constants: () => [K.NOW, K.ACCOUNT, K.SY, K.STRIP, K.LISTS, K.POSITIONS, K.ORDERS, K.FILLS, K.CANCELLED, K.ALERTS, K.NEWS, K.BULLETINS, K.HOURS, K.ORDER_TYPES, K.TIFS, K.ALGOS, K.CONDITIONS, K.EXPIRIES, K.SCANNER_NAMES, K.NOTIF_KINDS] });
{
  SYMS.forEach((s) => { const C = CALLS(KD, s); Object.keys(C).forEach((k) => { let v, err = ''; try { v = C[k](); } catch (e) { err = e.message; } ok(!err, `${s} ${k} threw: ${err}`); if (!err) clean(v, `${s} ${k}`); }); });
  { const G = GLOBALS(KD); Object.keys(G).forEach((k) => { let v, err = ''; try { v = G[k](); } catch (e) { err = e.message; } ok(!err, `${k} threw: ${err}`); if (!err) clean(v, k); }); }
  // the fields that may be null are null on purpose, never undefined
  ok(KD.NOTIFS.every((x) => x.sym === null || typeof x.sym === 'string') && dirty(KD.NOTIFS.map((x) => ({ ...x }))) === '', 'notifications are clean');
  // unknown or missing input: an empty answer, never an exception
  const SAFE = { px: () => KD.px('NOPE'), quote: () => KD.quote(), bars: () => KD.bars('NOPE', '1D'), barsBadInterval: () => KD.bars('NVDA', '7m'), spark: () => KD.spark('NOPE'), dayStats: () => KD.dayStats('NOPE'), volumeProfile: () => KD.volumeProfile('NOPE'), volHistory: () => KD.volHistory('NOPE'), depth: () => KD.depth(), prints: () => KD.prints(),
    expiries: () => KD.expiries(), chain: () => KD.chain(), templates: () => KD.templates(), search: () => KD.search(), parseOrder: () => KD.parseOrder(), ticket: () => KD.ticket(), whatIf: () => KD.whatIf(), reviewWarnings: () => KD.reviewWarnings({ sym: 'NOPE', qty: 5 }), describeOrder: () => KD.describeOrder({ sym: 'NOPE', type: 'LMT', px: 5, qty: 1, side: 'BUY' }),
    events: () => KD.events(-5000), dayInfo: () => KD.dayInfo(-5000), accountAt: () => KD.accountAt(-5000, 5), positionsAt: () => KD.positionsAt(-5000, 5), calendar: () => KD.calendar(2031, 3), fmt: () => [KD.fmt.n(undefined), KD.fmt.sg(NaN), KD.fmt.pct(null), KD.fmt.usd(Infinity), KD.fmt.k(undefined), KD.fmt.vol(null), KD.fmt.dp('NOPE')], hiLo: () => KD.hiLo([]), ma: () => KD.ma([], 3), totals: () => KD.totals([]) };
  Object.keys(SAFE).forEach((k) => { let err = ''; try { SAFE[k](); } catch (e) { err = e.message; } ok(!err, `${k} with unknown input threw: ${err}`); });
  same([KD.fmt.n(undefined), KD.fmt.sg(NaN), KD.fmt.pct(null), KD.fmt.usd(Infinity), KD.fmt.k(undefined), KD.fmt.vol(null)], ['—', '—', '—', '—', '—', '—'], 'fmt shows a dash for missing numbers'); same(KD.bars('NVDA', '7m').length > 0, true, 'an unknown interval falls back to daily bars');
}

// ---------------------------------------------------------------- determinism and purity
{
  const K2 = load(); // a second, independent copy of the kit
  SYMS.forEach((s) => { const a = CALLS(KD, s), b = CALLS(KD, s), c = CALLS(K2, s); Object.keys(a).forEach((k) => { const x = JSON.stringify(a[k]()); ok(x === JSON.stringify(b[k]()), `${s} ${k}: two calls give the same result`); ok(x === JSON.stringify(c[k]()), `${s} ${k}: a second copy of the kit gives the same result`); }); });
  { const a = GLOBALS(KD), c = GLOBALS(K2); Object.keys(a).forEach((k) => { const x = JSON.stringify(a[k]()); ok(x === JSON.stringify(a[k]()), `${k}: two calls give the same result`); ok(x === JSON.stringify(c[k]()), `${k}: a second copy of the kit gives the same result`); }); }
  // order of calls does not matter: a fresh copy asked in another order agrees
  { const K3 = load(), late = JSON.stringify([K3.chain('AMD', '20261218', 4), K3.positionRows(9), K3.bars('TSLA', '1h', { count: 90 }), K3.quote('AAPL', 77), K3.SY.AAPL.week52High, K3.accountAt(-2, 700), K3.SCANNERS.HOT_BY_VOLUME]);
    eq(late, JSON.stringify([KD.chain('AMD', '20261218', 4), KD.positionRows(9), KD.bars('TSLA', '1h', { count: 90 }), KD.quote('AAPL', 77), KD.SY.AAPL.week52High, KD.accountAt(-2, 700), KD.SCANNERS.HOT_BY_VOLUME]), 'results do not depend on what was asked before'); }
  // the constants are deep-frozen; results handed out are copies or frozen
  const frozen = (v, d = 0) => v === null || typeof v !== 'object' || (Object.isFrozen(v) && (d > 6 || Object.keys(v).every((k) => { const x = Object.getOwnPropertyDescriptor(v, k); return !('value' in x) || frozen(x.value, d + 1); })));
  ['NOW', 'ACCOUNT', 'SY', 'STRIP', 'LISTS', 'POSITIONS', 'ORDERS', 'FILLS', 'CANCELLED', 'ALERTS', 'NOTIFS', 'NOTIF_KINDS', 'NEWS', 'BULLETINS', 'SCANNERS', 'SCANNER_NAMES', 'HOURS', 'ORDER_TYPES', 'TIFS', 'ALGOS', 'CONDITIONS', 'EXPIRIES'].forEach((k) => ok(KD[k] && frozen(KD[k]), `KD.${k} is deep-frozen`));
  const snap = JSON.stringify([KD.ACCOUNT, KD.POSITIONS, KD.ORDERS, KD.FILLS, KD.LISTS, KD.SY.NVDA, KD.ALERTS]);
  try { KD.POSITIONS[0].qty = 1; KD.ORDERS.push({}); KD.ACCOUNT.netLiq = 0; KD.SY.NVDA.last = 1; KD.LISTS[2].syms.push('X'); delete KD.FILLS[0]; } catch (e) { /* strict callers get a TypeError: fine */ }
  eq(JSON.stringify([KD.ACCOUNT, KD.POSITIONS, KD.ORDERS, KD.FILLS, KD.LISTS, KD.SY.NVDA, KD.ALERTS]), snap, 'attempts to change the constants change nothing');
  // derived results are the caller's to change: changing them does not leak back
  { const p = KD.positionsAt(0, 832); p[0].qty = 1; p.pop(); eq(KD.positionsAt(0, 832)[0].qty, 600, 'positionsAt hands out fresh rows'); const t = KD.templates('NVDA'); t[0].legs[0].strike = 1; eq(KD.templates('NVDA')[0].legs[0].strike > 100, true, 'templates hands out fresh legs');
    const o = KD.parseOrder('buy nvda 100 @ 184'); o.warnings.push(1); eq(KD.parseOrder('buy nvda 100 @ 184').warnings.length, 0, 'parseOrder hands out fresh results'); const s = KD.stress(-5); try { s.rows[0].pnl = 1; s.curve.length = 0; } catch (e) { /* fine */ } eq(KD.stress(-5).curve.length, 41, 'stress hands out fresh results');
    const st = KD.strategyStats(KD.templates('NVDA')[0].legs, 'NVDA'), keep = JSON.stringify(st); try { st.breakevens.push(1); st.net = 5; } catch (e) { /* fine */ } const again = KD.strategyStats(KD.templates('NVDA')[0].legs, 'NVDA'); ok(JSON.stringify(again) === keep || Object.isFrozen(st), 'strategyStats cannot be corrupted through its result');
    const pf = KD.payoff(KD.templates('NVDA')[0].legs, 150, 220, 8, 'NVDA'), k2 = JSON.stringify(pf); try { pf[0].today = 5; pf.push(1); } catch (e) { /* fine */ } ok(JSON.stringify(KD.payoff(KD.templates('NVDA')[0].legs, 150, 220, 8, 'NVDA')) === k2 || Object.isFrozen(pf), 'payoff cannot be corrupted through its result');
    const vh = KD.volHistory('NVDA'), k3 = JSON.stringify(vh); try { vh[0].iv = 9; vh.push(1); } catch (e) { /* fine */ } ok(JSON.stringify(KD.volHistory('NVDA')) === k3 || Object.isFrozen(vh), 'volHistory cannot be corrupted through its result');
    const cal = KD.calendar(), dI = KD.dayInfo(0); cal[0][0].pnl = 5; dI.pnl = 5; eq(KD.dayInfo(0).pnl, 5640.2, 'dayInfo hands out fresh results'); const ex = KD.expiries('NVDA'); ex[0].dte = 99; eq(KD.expiries('NVDA')[0].dte, 0, 'expiries hands out fresh rows'); eq(KD.EXPIRIES[0].dte, 0, 'and leaves EXPIRIES alone'); }
  // whatever a board does to a result, the next call answers as before (cached results are frozen, the others are fresh copies)
  { const scribble = (v, d = 0) => { if (v && typeof v === 'object' && d < 7) { Object.keys(v).forEach((k) => { scribble(v[k], d + 1); try { v[k] = 'x'; } catch (e) { /* frozen: fine */ } }); try { if (Array.isArray(v)) { v.push('x'); v.length = 0; } else v.zz = 1; } catch (e) { /* frozen: fine */ } } };
    ['NVDA', 'TSLA', 'SPY'].forEach((s) => { const C = CALLS(KD, s); Object.keys(C).forEach((k) => { const before = JSON.stringify(C[k]()); scribble(C[k]()); eq(JSON.stringify(C[k]()), before, `${s} ${k}: scribbling on a result does not change the next answer`); }); });
    const G = GLOBALS(KD); Object.keys(G).forEach((k) => { const before = JSON.stringify(G[k]()); scribble(G[k]()); eq(JSON.stringify(G[k]()), before, `${k}: scribbling on a result does not change the next answer`); }); }
  // KD itself and KD.fmt cannot be reassigned by a board
  { const keys = Object.keys(KD).join(), px = KD.px, n = KD.fmt.n; try { KD.px = 1; KD.extra = 1; delete KD.quote; KD.fmt.n = 1; KD.ACCOUNT = {}; } catch (e) { /* strict callers get a TypeError: fine */ }
    ok(Object.isFrozen(KD) && Object.isFrozen(KD.fmt) && KD.px === px && KD.fmt.n === n && Object.keys(KD).join() === keys && KD.ACCOUNT.netLiq === 248840.3, 'KD and KD.fmt are frozen'); }
  ok(Object.keys(KD).length >= 55 && typeof KD.fmt === 'object', 'the public surface is in place');
}

// ================================================================ v1.1 (kit/DATA-KIT-V11.md A to J, docs/HOURS-SPEC.md)
// ---------------------------------------------------------------- v1.0 fingerprint: regular-hours bars, totals, account, chains, positions, orders
{
  const FP = path.join(__dirname, '_work', 'v10-fingerprint.json');
  if (!fs.existsSync(FP)) ok(false, 'the v1.0 fingerprint _work/v10-fingerprint.json is missing');
  else {
    const want = JSON.parse(fs.readFileSync(FP, 'utf8')), h = (s) => { let x = 2166136261; for (let i = 0; i < s.length; i++) x = Math.imul(x ^ s.charCodeAt(i), 16777619); return (x >>> 0).toString(16); };
    let diff = []; SYMS.forEach((s) => IVS.forEach((iv) => [0, -1].forEach((d) => { const k = `${s}|${iv}|${d}`; if (h(JSON.stringify(KD.bars(s, iv, { ext: false, day: d }).map((b) => [b.day, b.minute, b.o, b.h, b.l, b.c, b.v]))) !== want.bars[k]) diff.push(k); })));
    eq(Object.keys(want.bars).length, 270, 'the fingerprint holds 15 symbols × 9 intervals × 2 days'); ok(!diff.length, 'regular-hours bars of the 15 core symbols are those of v1.0 to the cent: ' + diff.slice(0, 5).join(' '));
    const ACCT = Object.keys(want.account); same(KD.totals(), want.totals, 'totals() as in v1.0'); same(Object.fromEntries(ACCT.map((k) => [k, KD.account()[k]])), want.account, 'account() figures as in v1.0');
    SYMS.forEach((s) => { const e = KD.expiries(s)[0], c = KD.chain(s, e.id); eq(h(JSON.stringify([c.spot, c.iv, c.ivRank, c.expectedMove, c.atmIdx, c.rows.map((r) => [r.strike, r.call.bid, r.call.ask, r.call.iv, r.call.delta, r.call.oi, r.put.bid, r.put.ask, r.put.iv, r.put.delta, r.put.oi])])), want.chains[s], s + ' first chain as in v1.0'); });
    same(KD.POSITIONS.map((p) => [p.id, p.sym, p.kind, p.qty, p.avg, p.dayPnl, p.unrealized]), want.positions, 'positions as in v1.0'); same(KD.ORDERS.map((o) => [o.id, o.side, o.type, o.px, o.qty]), want.orders, 'working orders as in v1.0');
  }
}
// ---------------------------------------------------------------- A. every symbol is a full citizen
const UNI = KD.UNIVERSE, IDX = ['SPX', 'NDX', 'RUT', 'VIX'];
{
  same(UNI, Object.keys(KD.SY), 'UNIVERSE = the symbols of SY in order'); eq(UNI.length, 44, '44 symbols'); same(UNI.slice(0, 15), SYMS, 'the core first'); same(UNI.slice(-4), IDX, 'the indices last'); ok(Object.isFrozen(UNI), 'UNIVERSE is frozen');
  const F0 = Object.keys(KD.SY.NVDA);
  ['name', 'last', 'chg', 'prevClose', 'beta', 'iv', 'strikeStep', 'type', 'conId', 'exchange', 'primaryExchange', 'currency', 'industry', 'category', 'subcategory', 'minTick', 'tradingHours', 'avgVolume', 'dividend', 'shortableShares', 'shortable', 'feeRate', 'optionImpliedVol', 'historicalVol', 'week52High', 'week52Low', 'core', 'tradable', 'dataType', 'earnings'].forEach((k) => ok(F0.includes(k), 'SY has ' + k));
  UNI.forEach((s) => {
    const y = KD.SY[s], idx = IDX.includes(s); same(Object.keys(y), F0, s + ' has the fields of a core symbol'); eq(y.sym, s, s + ' sym'); eq(y.core, SYMS.includes(s), s + ' core flag');
    eq(y.type, idx ? 'IND' : y.type === 'ETF' ? 'ETF' : 'STK', s + ' type'); eq(y.tradable, !idx, s + ' tradable'); eq(y.dataType, s === 'F' || s === 'PFE' ? 'delayed' : 'live', s + ' data type');
    ok(y.last > 0 && y.prevClose > 0 && Number.isFinite(y.chg) && y.name && y.conId > 0 && y.minTick === 0.01 && y.week52High >= y.last && y.week52Low <= y.last && y.historicalVol > 0, s + ' prices and contract are believable');
    eq(KD.px(s, 0, 832), y.last, s + ' px now is SY.last'); eq(KD.px(s, -1, 960), y.prevClose, s + ' px at the previous close is SY.prevClose'); near(y.chg, (y.last / y.prevClose - 1) * 100, 0.05, s + ' chg agrees with last and prevClose');
    const q = KD.quote(s); eq(q.last, y.last, s + ' quote.last'); eq(q.dataType, y.dataType, s + ' quote.dataType');
    if (idx) { const c = KD.STRIP.find((x) => x.sym === s); same([y.last, y.chg, y.dividend, y.shortable, y.earnings], [c.last, c.chg, null, null, null], s + ' index agrees with STRIP and has no dividend, shortable or earnings'); same([KD.expiries(s), KD.chain(s)], [[], null], s + ' no options in the kit'); }
    else {
      ok(KD.expiries(s).length === 8 && KD.chain(s).rows.length >= 15, s + ' has expiries and a chain');
      const t = KD.ticket({ sym: s, side: 'BUY', type: 'LMT', qty: 10, entry: q.bid }); ok(t.valid, s + ' ticket'); clean(t, s + ' ticket'); clean(KD.whatIf({ sym: s, side: 'BUY', type: 'LMT', qty: 10, px: q.bid }), s + ' whatIf'); clean(KD.describeOrder({ sym: s, side: 'BUY', type: 'LMT', qty: 10, px: q.bid }), s + ' describeOrder');
      eq(KD.parseOrder(`buy 10 ${s.toLowerCase()} ${q.bid}`).sym, s, s + ' parseOrder'); ok(KD.ma(KD.bars(s, '5m'), 20).length > 0 && KD.hiLo(KD.bars(s, '5m')).hi >= y.last && KD.spark(s).length === 40, s + ' ma, hiLo and spark');
      eq(KD.volHistory(s).length, 60, s + ' volHistory'); clean(KD.volHistory(s), s + ' volHistory');
      const d = KD.depth(s), full = y.primaryExchange !== 'NYSE'; eq(d.subscribed, full, s + ' depth subscription follows the listing exchange (' + y.primaryExchange + ')');
      if (full) ok(d.bids.length >= 10 && d.note === null, s + ' full book'); else same([d.bids.length, d.asks.length, d.note], [1, 1, 'Top of book only. A full book needs NYSE OpenBook at IB.'], s + ' top of book only');
    }
  });
  ['F', 'PFE', 'XOM', 'TSM'].forEach((s) => eq(KD.SY[s].primaryExchange, 'NYSE', s + ' is NYSE-listed'));
  // scanner rows agree with SY, core symbols included
  let rows = 0; Object.keys(KD.SCANNERS).forEach((k) => KD.SCANNERS[k].forEach((r) => { rows++; ok(KD.SY[r.sym] && r.last === KD.SY[r.sym].last && r.chg === KD.SY[r.sym].chg && r.name === KD.SY[r.sym].name, `${k} row ${r.sym} agrees with SY`); }));
  ok(rows >= 30, 'scanner rows checked: ' + rows); ok(Object.values(KD.SCANNERS).flat().some((r) => r.sym === 'NVDA' && r.last === 184.35 && r.chg === 3.34), 'a scanner row for NVDA shows 184.35, +3.34 %');
  ok(KD.search('a', 99).concat(KD.search('s', 99)).every((x) => KD.SY[x.sym]), 'whatever search returns is in SY');
}
// ---------------------------------------------------------------- A. properties over every symbol and every interval
{
  const grid = (v, t) => Math.abs(v / t - Math.round(v / t)) < 1e-6;
  UNI.forEach((s) => {
    const t = KD.SY[s].minTick;
    IVS.forEach((iv) => {
      const b = KD.bars(s, iv); let bad = '';
      if (!b.length) bad = 'no bars';
      for (let i = 0; i < b.length && !bad; i++) {
        const x = b[i], p = b[i - 1];
        if (dirty(x)) bad = `bar ${i}: ${dirty(x)}`;
        else if (!(x.h >= Math.max(x.o, x.c) && x.l <= Math.min(x.o, x.c))) bad = `bar ${i}: high/low around open/close`;
        else if (!(Number.isInteger(x.v) && x.v >= 0)) bad = `bar ${i}: volume ${x.v}`;
        else if (![x.o, x.h, x.l, x.c].every((v) => grid(v, t))) bad = `bar ${i}: off the ${t} grid`;
        else if (p && !(x.day * 1440 + x.minute > p.day * 1440 + p.minute)) bad = `bar ${i}: time does not ascend`;
      }
      ok(!bad, `${s} ${iv}: ${bad || 'bars are clean, coherent, on the grid and ascending'}`);
    });
    const q = KD.quote(s); clean(q, s + ' quote'); ok([q.last, q.bid, q.ask].every((v) => grid(v, t)) && q.bid <= q.last && q.ask >= q.last, s + ' quote on the grid');
    const ds = KD.dayStats(s, 0); clean(ds, s + ' dayStats'); ok(ds.high >= Math.max(ds.open, ds.close) && ds.low <= Math.min(ds.open, ds.close) && Number.isInteger(ds.volume) && ds.volume >= 0, s + ' dayStats coherent');
    const vp = KD.volumeProfile(s, 0); clean(vp, s + ' volumeProfile'); ok(vp.every((r) => Number.isInteger(r.size) && r.size >= 0), s + ' volumeProfile sizes');
    const d = KD.depth(s); clean(d, s + ' depth'); ok(d.bids.concat(d.asks).every((r) => grid(r.px, t) && Number.isInteger(r.size) && r.size >= 0), s + ' depth on the grid');
    const P = KD.prints(s); clean(P, s + ' prints'); ok(P.every((r, i) => grid(r.px, t) && Number.isInteger(r.size) && r.size >= 0 && typeof r.session === 'string' && (!i || r.minute * 60 + r.sec <= P[i - 1].minute * 60 + P[i - 1].sec)), s + ' prints on the grid, newest first');
  });
}
// ---------------------------------------------------------------- B. where history comes from
{
  same(KD.SOURCES, { ib: { label: 'IB Gateway', note: 'From IB Gateway, which returns today only.' }, keel: { label: 'Recorded by Keel', note: 'Keel was running that day and kept its own record.' }, statement: { label: 'IB statement', note: 'From an imported IB statement (Flex Query).' } }, 'SOURCES');
  Object.values(KD.CANCELLED).flat().forEach((c) => eq(c.source, c.day === 0 ? 'ib' : 'keel', c.id + ' cancel source'));
  const all = Object.values(KD.FILLS).flat(), by = Object.fromEntries(all.map((f) => [f.id, f]));
  all.forEach((f) => { eq(f.tradeDay, KD.tradeDate(f.day, f.minute), f.id + ' tradeDay is the trade date of its moment'); eq(f.session, KD.sessionAt(f.minute, f.day), f.id + ' session is the session of its moment'); ok(KD.SOURCES[f.source], f.id + ' source is known'); });
  same([by.f11.day, by.f11.minute, by.f11.session, by.f11.tradeDay, by.f11.sym, by.f11.side], [-1, 1010, 'after', -1, 'NVDA', 'BOT'], 'f11: an After-hours fill yesterday');
  same([by.f12.day, by.f12.minute, by.f12.session, by.f12.tradeDay, by.f12.source], [-2, 1214, 'early', -1, 'keel'], 'f12: an Early fill on Wednesday evening belongs to trade date −1');
  ok(KD.FILLS[-1].includes(by.f12) && !KD.FILLS[-2].includes(by.f12), 'FILLS are grouped by trade date'); eq(KD.FILLS[0].length, 3, 'today has its three fills');
  same([KD.dayInfo(0).source, KD.dayInfo(-1).source, KD.dayInfo(-2).source, KD.dayInfo(-9).source], ['ib', 'keel', 'statement', 'statement'], 'dayInfo source');
}
// ---------------------------------------------------------------- C. alerts are Keel's; D. account freshness and outlook
{
  ok(KD.ALERTS.every((a) => a.mode === 'keel'), 'every alert is Keel\'s'); ok(!JSON.stringify(KD.ALERTS).includes('"ib"'), 'no IB alert mode');
  eq(KD.ALERT_NOTE, 'Keel watches this while it is open. To act while Keel is closed, make it an order at IB with a price condition.', 'ALERT_NOTE');
  const A = KD.ACCOUNT, a = KD.account();
  same([A.asOf, A.asOfMinute], ['1:50 PM', 830], 'account freshness'); same(A.lookAhead, { at: '4:00 PM', atMinute: 960, initMargin: 168410, maintMargin: 131940, excessLiquidity: 116900.3, availableFunds: 80430.5 }, 'lookAhead');
  same(A.postExpiration, { label: 'Dec 18', margin: 117180, excess: 131660.3 }, 'postExpiration'); same([a.asOf, a.asOfMinute, a.lookAhead, a.postExpiration], [A.asOf, A.asOfMinute, A.lookAhead, A.postExpiration], 'account() carries them');
  ok(['cushion', 'sma', 'dayTradesLeft'].every((k) => k in A), 'cushion, sma, dayTradesLeft kept');
  const HK = ['netLiq', 'dayPnl', 'unrealized', 'realized', 'excessLiquidity', 'buyingPower', 'initMargin', 'maintMargin', 'cash', 'stockValue', 'optionValue', 'leverage', 'accruedDividends', 'sma', 'cushion', 'dayTradesLeft', 'lookAhead', 'postExpiration'];
  same(Object.keys(KD.ACCOUNT_HELP), HK, 'ACCOUNT_HELP has one sentence per figure'); HK.forEach((k) => ok(/^[A-Z].{20,}\.$/.test(KD.ACCOUNT_HELP[k]), 'ACCOUNT_HELP.' + k + ' is a plain sentence'));
  ok(/\(IB: /.test(KD.ACCOUNT_HELP.netLiq) || /\[|\(/.test(KD.ACCOUNT_HELP.netLiq), 'help names IB\'s term in brackets');
}
// ---------------------------------------------------------------- E. estimated earnings dates
{
  const E = { AVGO: 'Dec 10 2026 after close', TSM: 'Jan 14 2027 before open', NFLX: 'Jan 19 2027 after close', TSLA: 'Jan 20 2027 after close', MSFT: 'Jan 26 2027 after close', META: 'Jan 27 2027 after close', AAPL: 'Jan 28 2027 after close', INTC: 'Jan 28 2027 after close', AMD: 'Feb 2 2027 after close', GOOGL: 'Feb 2 2027 after close', AMZN: 'Feb 4 2027 after close', NVDA: 'Feb 24 2027 after close' };
  Object.keys(E).forEach((s) => eq(KD.SY[s].earnings.date + ' ' + KD.SY[s].earnings.when, E[s], s + ' earnings'));
  same(KD.SY.AVGO.earnings, { date: 'Dec 10 2026', short: 'Dec 10', dte: 6, when: 'after close', est: true }, 'AVGO earnings in full');
  const dt = (s) => new Date(s + ' UTC').getTime(), base = Date.UTC(2026, 11, 4);
  UNI.forEach((s) => {
    const y = KD.SY[s], e = y.earnings;
    if (y.type !== 'STK') { eq(e, null, s + ' has no earnings'); return; }
    ok(e && e.est === true && /^(after close|before open)$/.test(e.when) && e.short === e.date.split(' ').slice(0, 2).join(' ') && e.dte === Math.round((dt(e.date) - base) / 864e5), s + ' earnings shape');
    if (!E[s]) ok(dt(e.date) >= Date.UTC(2027, 0, 12) && dt(e.date) <= Date.UTC(2027, 1, 26), s + ' earnings between Jan 12 and Feb 26 2027: ' + e.date);
    KD.expiries(s).forEach((x) => eq(!!x.spansEarnings, Date.UTC(+x.id.slice(0, 4), +x.id.slice(4, 6) - 1, +x.id.slice(6)) > dt(e.date), `${s} ${x.id} spansEarnings`));
  });
  ok(KD.expiries('SPY').every((x) => x.spansEarnings === false), 'an ETF\'s expiries never span earnings');
}
// ---------------------------------------------------------------- F. news reader
{
  const PN = { BRFG: 'Briefing.com', BRFUPDN: 'Briefing.com Analyst Actions', DJNL: 'Dow Jones' };
  KD.NEWS.forEach((h) => {
    const a = KD.article(h.id); clean(a, h.id + ' article');
    same([a.id, a.headline, a.provider, a.day, a.syms], [h.id, h.headline, h.provider, h.day, h.syms], h.id + ' article matches its headline');
    ok(Object.values(PN).includes(a.providerName) && (!PN[a.provider] || PN[a.provider] === a.providerName), h.id + ' provider name'); eq(a.time, KD.fmt.hm(h.minute), h.id + ' time');
    ok(a.paragraphs.length >= 2 && a.paragraphs.length <= 3 && a.paragraphs.every((p) => /^\S.+\.$/.test(p) && !/NaN|undefined/.test(p)), h.id + ' two or three plain paragraphs');
  });
  eq(KD.article('nope'), null, 'unknown article');
  const later = (x, y) => x.day * 1440 + x.minute >= y.day * 1440 + y.minute;
  ['NVDA', 'AAPL', 'TSLA', 'TLT'].forEach((s) => { const N = KD.news(s, 5), k = N.findIndex((h) => !h.syms.includes(s)), A = k < 0 ? N : N.slice(0, k), B = k < 0 ? [] : N.slice(k); ok(N.length === 5 && A.length >= 1 && A.every((h, i) => !i || later(A[i - 1], h)) && B.every((h, i) => !h.syms.length && (!i || later(B[i - 1], h))), s + ' news: its own headlines newest first, then market-wide ones'); ok(N.every((h) => h.mentions === h.syms.includes(s) && h.providerName && h.time), s + ' news rows'); });
  ok(KD.news('ZZZ', 2).length === 2 && KD.news('ZZZ', 2).every((h) => !h.syms.length && KD.NEWS.some((x) => x.id === h.id)), 'news falls back to market-wide headlines'); eq(KD.news('NVDA').length <= 5, true, 'news default limit 5');
}
// ---------------------------------------------------------------- G. budgets and order states
{
  same(KD.BUDGET, { lines: 100, depth: 3, ticks: 3, scanners: 10, scannerRows: 50, historyPer10Min: 60, accountRefreshMin: 3 }, 'BUDGET');
  same(Object.fromEntries(Object.entries(KD.ORDER_STATES).map(([k, v]) => [k, v.label])), { PendingSubmit: 'Sending', PreSubmitted: 'Held at IB', Submitted: 'Working', PendingCancel: 'Cancelling', Cancelled: 'Cancelled', Filled: 'Filled', Inactive: 'Rejected' }, 'ORDER_STATES labels');
  ok(/releases it when the trigger price trades/.test(KD.ORDER_STATES.PreSubmitted.note) && /may still fill/.test(KD.ORDER_STATES.PendingCancel.note), 'order state notes');
  eq(KD.ORDERS[0].status, 'PreSubmitted', 'the NVDA stop is held at IB'); const d = KD.describeOrder(KD.ORDERS[0]); same([d.state, d.stateNote], ['Held at IB', 'Working · held at IB until 172.00 trades'], 'describeOrder state of the stop');
  KD.ORDERS.slice(1).forEach((o) => same([o.status, KD.describeOrder(o).state], ['Submitted', 'Working'], o.id + ' is working'));
}
// ---------------------------------------------------------------- H. typed orders understand more of IB
{
  const P = (s) => KD.parseOrder(s), pick = (o, ks) => ks.map((k) => o[k]);
  { const o = P('sell 600 nvda trail 2% gtc'); same(pick(o, ['type', 'trail', 'tif', 'summary', 'ok']), ['TRAIL', { pct: 2 }, 'GTC', 'Sell 600 NVDA trailing stop 2 % · GTC', true], 'trail 2%'); eq(o.stop, r2(KD.SY.NVDA.last * 0.98), 'the trail starts 2% under the price'); }
  same(pick(P('sell 100 nvda trail 1.50'), ['type', 'trail', 'stop']), ['TRAIL', { amt: 1.5 }, r2(KD.SY.NVDA.last - 1.5)], 'trail 1.50');
  same(pick(P('buy 100 nvda moc'), ['type', 'px', 'ok']), ['MOC', null, true], 'moc'); same(pick(P('buy 100 nvda loc 185'), ['type', 'px', 'ok']), ['LOC', 185, true], 'loc 185');
  [['day', 'DAY'], ['gtc', 'GTC'], ['ioc', 'IOC'], ['opg', 'OPG']].forEach(([w, t]) => eq(P('buy 100 nvda 184 ' + w).tif, t, 'tif word ' + w));
  same(pick(P('buy 100 nvda 184 gtd fri'), ['tif', 'gtd', 'gtdDay']), ['GTD', 'Fri, Dec 11', 7], 'gtd fri'); same(pick(P('buy 100 nvda 184 gtd dec 18'), ['tif', 'gtd', 'gtdDay']), ['GTD', 'Fri, Dec 18', 14], 'gtd dec 18');
  ok(!P('buy 100 nvda 184 gtd').ok, 'gtd without a date blocks');
  same(pick(P('buy 100 nvda 184 adaptive'), ['algo', 'priority']), ['Adaptive', 'Normal'], 'adaptive');
  [['if spy < 600', 'SPY', 'below', 600], ['if nvda > 190', 'NVDA', 'above', 190], ['if spy below 600', 'SPY', 'below', 600], ['if spy above 610', 'SPY', 'above', 610]].forEach(([w, sym, op, px]) => same(P('buy 100 nvda 184 ' + w).conditions, [{ kind: 'price', sym, op, px }], 'condition ' + w));
  eq(P('buy 100 nvda 184 if spy < 600').summary, 'Buy 100 NVDA limit 184.00 · only if SPY is below 600.00 (held at IB)', 'conditional summary');
  [['ext', 'extended'], ['extended', 'extended'], ['eth', 'extended'], ['rth', 'regular'], ['early', 'early'], ['early+day', 'earlyDay']].forEach(([w, h]) => eq(P('buy 100 nvda 184 ' + w).hours, h, 'hours word ' + w));
  ok(P('buy 100 nvda 184 early gtc').warnings.some((w) => w.level === 'block' && w.text === 'The Early sessions take DAY orders only.'), 'typed hours run through hoursCheck');
  { const o = P('buy 100 nvda 184 zap'); ok(o.ok && o.warnings.some((w) => w.level === 'warn' && /zap/.test(w.text)), 'unknown trailing words warn, they do not fail'); }
  ok(P('buy 100 nvda 184 trail 2% gtc ext').hours === 'extended', 'several clauses combine');
}
// ---------------------------------------------------------------- J. scope: stocks, ETFs and their options; the strip
{
  ok(UNI.every((s) => ['STK', 'ETF', 'IND'].includes(KD.SY[s].type)), 'no FUT type'); ['ES', 'NQ', 'RTY', 'US10Y'].forEach((s) => { ok(!KD.SY[s] && !KD.search(s).some((x) => x.sym === s) && KD.px(s, 0, 832) === null, s + ' is gone'); });
  IDX.forEach((s) => { const o = KD.parseOrder(`buy 1 ${s.toLowerCase()} 100`); ok(!o.ok && o.warnings.some((w) => w.level === 'block' && w.text === 'An index cannot be traded. Trade its ETF or its options.'), s + ' cannot be typed as an order'); ok(!KD.ticket({ sym: s, side: 'BUY', type: 'LMT', qty: 1, entry: 100 }).valid, s + ' cannot be put on a ticket'); });
  same(KD.STRIP.map((c) => [c.sym, c.proxy]), [['SPX', 'SPY'], ['NDX', 'QQQ'], ['RUT', 'IWM'], ['VIX', null]], 'STRIP proxies');
  const keys = ['sym', 'name', 'last', 'chg', 'chgPct', 'dp', 'session', 'closed', 'proxyFor'];
  [[0, 832], [0, 1000], [-1, 1250], [-1, 1400], [0, 300], [0, 500], [1, 600], [-3, 1220]].forEach(([d, m]) => {
    const st = KD.strip(0, m, d), s = KD.sessionAt(m, d); clean(st, `strip at (${d}, ${m})`); ok(st.every((c) => keys.every((k) => k in c) && c.session === s), `strip cells at (${d}, ${m}) have their fields and the session`);
    if (s === 'regular') same(st.map((c) => [c.sym, c.proxyFor, c.closed]), [['SPX', null, false], ['NDX', null, false], ['RUT', null, false], ['VIX', null, false]], `strip in regular hours (${d}, ${m})`);
    else {
      same(st.map((c) => [c.sym, c.proxyFor]), [['SPY', 'SPX'], ['QQQ', 'NDX'], ['IWM', 'RUT'], ['VIX', null]], `strip outside regular hours (${d}, ${m}): the ETFs`);
      ['SPY', 'QQQ', 'IWM'].forEach((e, i) => eq(st[i].last, KD.px(e, d, m), `${e} in the strip at (${d}, ${m}) is its price at that minute`)); ok(st[3].closed === true && st[3].last === KD.px('VIX', d, m), `VIX at (${d}, ${m}) is its last regular value, marked closed`);
      ok(st.slice(0, 3).every((c) => c.closed === (s === 'closed')), `ETF cells are closed only when the market is (${d}, ${m})`);
    }
  });
  eq(KD.strip(7)[0].last, KD.quote('SPX', 7).last, 'strip(tick) in regular hours follows the index quote');
}
// ---------------------------------------------------------------- J. sessions: every minute of two weeks (Thanksgiving, the half day, Sunday and Friday evenings)
{
  const wd = (d) => new Date(Date.UTC(2026, 11, 4 + d)).getUTCDay(), td = (d) => wd(d) > 0 && wd(d) < 6 && d !== -8 && d !== 21, close = (d) => (d === -7 || d === 20 ? 780 : 960);
  const want = (d, m) => { const eve = wd(d) === 0 ? 1080 : 1200; if (m >= eve) return td(d + 1) ? (m < 1260 ? 'early' : 'overnight') : 'closed'; if (!td(d)) return 'closed'; return m < 240 ? 'overnight' : m < 570 ? 'pre' : m < close(d) ? 'regular' : m < close(d) + 240 ? 'after' : 'closed'; };
  const count = {};
  for (let d = -13; d <= 1; d++) { let bad = ''; for (let m = 0; m < 1440 && !bad; m++) { const s = KD.sessionAt(m, d); count[s] = (count[s] || 0) + 1; if (s !== want(d, m)) bad = `minute ${m}: ${s}, want ${want(d, m)}`; } ok(!bad, `sessionAt over every minute of day ${d} (${KD.fmt.dayShort(d)}): ${bad || 'as HOURS-SPEC section 4'}`); }
  ok(!count.break && count.early > 0 && count.closed > 0, 'no break; Early and Closed both occur');
  same([KD.sessionAt(1080, -12), KD.sessionAt(1079, -12), KD.sessionAt(1200, 0), KD.sessionAt(1300, 0), KD.sessionAt(1200, -9), KD.sessionAt(800, -7), KD.sessionAt(1000, -7), KD.sessionAt(1030, -7)], ['early', 'closed', 'closed', 'closed', 'closed', 'after', 'after', 'closed'], 'Sunday 6:00 PM, Friday evening, the eve of Thanksgiving, the half day');
  for (let d = -13; d <= 1; d++) { let bad = ''; for (let m = 0; m < 1440 && !bad; m += 10) { const T = KD.tradeDate(d, m), w = td(d) && m < 1200 ? d : (() => { let x = d + 1; while (!td(x)) x++; return x; })(); if (T !== w) bad = `${m}: ${T}, want ${w}`; } ok(!bad, `tradeDate on day ${d}: ${bad || 'rolls at 8:00 PM to the next trading day'}`); }
  same([KD.tradeDate(0, 832), KD.tradeDate(-1, 1214), KD.tradeDate(0, 1250), KD.tradeDate(-5, 1100), KD.tradeDate(-9, 1300)], [0, 0, 3, -4, -7], 'tradeDate examples');
  // the session field of bars and prints, and the Early hour's thin volume
  const b = KD.bars('NVDA', '5m', { day: -1, until: 1440 }); ok(b.every((x) => x.session === KD.sessionAt(x.minute, x.day)), 'bars carry the session of their minute');
  { const v = (s) => mean(b.filter((x) => x.session === s).map((x) => x.v)), e = v('early'), o = v('overnight'); ok(e > 0 && e < o / 4, `the Early hour trades thinly (${e.toFixed(0)} against ${o.toFixed(0)} a bar overnight)`); }
  { const n5 = KD.bars('NVDA', '5m'); ok(n5.some((x) => x.minute === 230) && n5.some((x) => x.minute === 235 && x.session === 'overnight'), '3:50 to 4:00 AM is overnight now'); }
  ok(KD.prints('NVDA').every((p) => p.session === KD.sessionAt(p.minute, 0)), 'prints carry their session');
  same(['early', 'overnight', 'pre', 'regular', 'after'].map((k) => KD.sessionInfo({ early: 1230, overnight: 1300, pre: 300, regular: 832, after: 1000 }[k], -3).text), ['Early, until 9:00 PM', 'Overnight, pre-market at 4:00 AM', 'Pre-market, opens 9:30 AM', 'Regular, closes 4:00 PM', 'After-hours, until 8:00 PM'], 'toolbar status text');
  eq(KD.sessionInfo(600, 1).text, 'Closed, Early opens Sunday 6:00 PM', 'toolbar status on Saturday');
  // dayInfo describes a trade date
  same([KD.dayInfo(0).startsLabel, KD.dayInfo(3).startsLabel, KD.dayInfo(-7).startsLabel], ['Thu 8:00 PM', 'Sun 6:00 PM', 'Thu 8:00 PM'], 'dayInfo startsLabel');
  same(KD.dayInfo(0).sessions.map((s) => [s.key, s.text, s.hoursLong]), [['early', '8:00 PM – 9:00 PM', 1], ['overnight', '9:00 PM – 4:00 AM', 7], ['pre', '4:00 AM – 9:30 AM', 5.5], ['regular', '9:30 AM – 4:00 PM', 6.5], ['after', '4:00 PM – 8:00 PM', 4]], 'dayInfo sessions');
  same(KD.dayInfo(-7).sessions.map((s) => [s.key, s.text]).slice(3), [['regular', '9:30 AM – 1:00 PM'], ['after', '1:00 PM – 5:00 PM']], 'the half day ends early'); same(KD.dayInfo(-8).sessions, [], 'a holiday has no sessions');
}
// ---------------------------------------------------------------- J. HOURS and TRADING_HOURS exactly as HOURS-SPEC section 4
{
  const H = KD.HOURS; same([H.tz, H.rollMinute, H.order], ['ET', 1200, ['early', 'overnight', 'pre', 'regular', 'after']], 'HOURS head');
  same(['early', 'overnight', 'pre', 'regular', 'after'].map((k) => [H[k].key, H[k].label, H[k].start, H[k].end]), [['early', 'Early', 1200, 1260], ['overnight', 'Overnight', 1260, 240], ['pre', 'Pre-market', 240, 570], ['regular', 'Regular', 570, 960], ['after', 'After-hours', 960, 1200]], 'HOURS sessions');
  same([H.early.sundayStart, H.closed.label], [1080, 'Closed'], 'Sunday start and Closed'); ok(typeof H.text === 'string' && H.text.length > 20, 'HOURS.text');
  const TH = KD.TRADING_HOURS;
  same(TH.map((h) => [h.key, h.label, h.covers.join(' '), h.hint]), [
    ['regular', 'Regular hours', 'regular', 'Regular hours only, 9:30 AM to 4:00 PM ET.'],
    ['extended', 'Extended hours', 'overnight pre regular after', 'Outside regular hours too: from 9:00 PM the evening before to 8:00 PM ET.'],
    ['early', 'Early', 'early', 'Only IBKR\'s Early session, 8:00 to 9:00 PM ET (Sunday from 6:00 PM), on venues such as IBEOS while the exchanges pause. A DAY limit order, cancelled at 9:00 PM if not filled.'],
    ['earlyDay', 'Early + Day', 'early overnight pre regular after', 'The Early session, then the whole next trading day outside regular hours too. A DAY limit order.']], 'TRADING_HOURS: keys, labels, covers, hints verbatim');
  same(TH.map((h) => [h.api, h.minGateway, h.canDefault]), [[{ exchange: 'SMART', outsideRth: false }, null, true], [{ exchange: 'SMART', outsideRth: true }, null, true], [{ exchange: 'EARLY' }, null, false], [{ exchange: 'SMART', includeEarly: true }, '10.53', false]], 'TRADING_HOURS: what is sent to IB; only the first two can be the default');
  eq(TH[3].note, 'IB refused Early + Day when it was last tried (Dec 8). The preview will check again.', 'Early + Day carries the refusal note');
  ok(!TH.some((h) => /overnight|break/i.test(h.key)) && !KD.TIFS.some((t) => /overnight/i.test(t.id)), 'overnight is no order choice');
}
// ---------------------------------------------------------------- J. hoursCheck: every combination against the HOURS-SPEC table
{
  const S = { opt: 'Options trade in regular hours only.', lmt: 'The Early sessions take limit orders only.', day: 'The Early sessions take DAY orders only.', brk: 'A stop and target cannot be attached in the Early sessions (the stop is a stop order).', ice: 'The Early sessions do not take iceberg orders.', cond: 'The Early sessions do not take conditional orders.', gat: 'The Early sessions do not take good-after-time orders.', rth: 'IOC, FOK and OPG orders work in regular trading hours only.', gw: 'Early + Day needs a newer IB Gateway (10.53, the Latest release).', work: 'IBKR keeps a working order in its trading hours: cancel it and place a new order to change them.' };
  const HK = ['regular', 'extended', 'early', 'earlyDay'], TY = KD.ORDER_TYPES.map((t) => t.id), TF = KD.TIFS.map((t) => t.id), RTH = (t) => /^(IOC|FOK|OPG)$/.test(t);
  same(TF, ['DAY', 'GTC', 'IOC', 'FOK', 'GTD', 'OPG'], 'the times in force'); eq(TY.length, 7, 'seven order types');
  const why = (o, k) => (o.opt ? (k === 'regular' ? null : S.opt) : o.working ? (k === o.hours ? null : S.work) : k === 'regular' ? null : k === 'extended' ? (RTH(o.tif) ? S.rth : null)
    : o.type !== 'LMT' ? S.lmt : o.tif !== 'DAY' ? S.day : o.bracket ? S.brk : o.iceberg ? S.ice : o.condition ? S.cond : o.goodAfter ? S.gat : null);
  let n0 = 0, bad = [];
  for (const hours of HK) for (const type of TY) for (const tif of TF) for (let bits = 0; bits < 64; bits++) {
    const f = { hours, type, tif, bracket: !!(bits & 1), iceberg: !!(bits & 2), condition: !!(bits & 4), goodAfter: !!(bits & 8), opt: !!(bits & 16), working: !!(bits & 32) };
    const o = { sym: f.opt ? 'NVDA 20261218 C 185' : 'NVDA', kind: f.opt ? 'OPT' : 'STK', hours, type, tif, bracket: f.bracket, iceberg: f.iceberg ? 100 : 0, displaySize: f.iceberg ? 100 : 0, condition: f.condition ? { kind: 'price', sym: 'SPY', op: 'below', px: 600 } : null, goodAfter: f.goodAfter ? '20261207 09:45' : null, working: f.working };
    const r = KD.hoursCheck(o), H = Object.fromEntries(HK.map((k) => [k, why(f, k)])), hp = r.problems.filter((p) => p.field === 'hours').map((p) => p.text);
    n0++;
    const good = JSON.stringify(r.inert.hours) === JSON.stringify(H) && JSON.stringify(hp) === JSON.stringify(H[hours] ? [H[hours]] : []) && r.ok === !r.problems.length && r.hours === hours
      && r.locked === (f.opt ? S.opt : f.working ? S.work : null) && JSON.stringify(r.warnings) === JSON.stringify(type === 'MKT' && hours === 'extended' && !f.opt ? ['A market order fills in regular hours only. Use a limit to trade outside them.'] : []);
    if (!good && bad.length < 5) bad.push(JSON.stringify(f) + ' -> ' + JSON.stringify([r.problems, r.inert.hours]));
    ok(good, `hoursCheck ${hours} ${type} ${tif} ${bits.toString(2).padStart(6, '0')}`);
  }
  eq(n0, 4 * 7 * 6 * 64, 'hoursCheck: every combination was tried'); ok(!bad.length, 'hoursCheck mismatches: ' + bad.join(' | '));
  // the rule works both ways: with an Early choice the other order types, times in force and the bracket are inert, with the mirrored sentence
  const e = KD.hoursCheck({ sym: 'NVDA', hours: 'early', type: 'LMT', tif: 'DAY' });
  eq(e.inert.type.STP, 'Early takes limit orders only. Choose Regular or Extended hours for a stop.', 'the mirrored sentence of HOURS-SPEC'); eq(e.inert.type.LMT, null, 'Limit stays free');
  ok(TY.filter((t) => t !== 'LMT').every((t) => /^Early takes limit orders only\. Choose Regular or Extended hours for an? .+\.$/.test(e.inert.type[t])), 'every other type is inert with Early'); ok(TF.filter((t) => t !== 'DAY').every((t) => /^Early takes DAY orders only\./.test(e.inert.tif[t])) && e.inert.tif.DAY === null, 'every other time in force is inert with Early');
  ok(/^Early \+ Day cannot attach a stop and target/.test(KD.hoursCheck({ hours: 'earlyDay' }).inert.bracket) && KD.hoursCheck({ hours: 'regular' }).inert.bracket === null, 'the bracket is inert with the Early choices');
  same(['IOC', 'FOK', 'OPG'].map((t) => KD.hoursCheck({ sym: 'NVDA', hours: 'extended', tif: 'DAY' }).inert.tif[t]), [S.rth, S.rth, S.rth], 'with Extended hours IOC, FOK and OPG are inert');
  // the gateway, the other time-in-force facts
  same([KD.hoursCheck({ hours: 'earlyDay', gateway: '10.40' }).problems, KD.hoursCheck({ hours: 'earlyDay', gateway: '10.53' }).problems, KD.hoursCheck({ hours: 'earlyDay', gateway: '10.53.1' }).problems, KD.hoursCheck({ hours: 'earlyDay' }).problems], [[{ field: 'hours', text: S.gw }], [], [], []], 'Early + Day needs IB Gateway 10.53');
  eq(KD.hoursCheck({ hours: 'early', gateway: '10.30' }).ok, true, 'Early alone needs no new gateway');
  same(KD.hoursCheck({ sym: 'NVDA', tif: 'FOK' }).problems, [{ field: 'tif', text: 'FOK is for options only.' }], 'FOK only for options'); eq(KD.hoursCheck({ kind: 'OPT', tif: 'FOK' }).problems.length, 0, 'FOK for an option');
  same([KD.hoursCheck({ type: 'STP', tif: 'OPG' }).problems[0].text, KD.hoursCheck({ kind: 'OPT', tif: 'OPG' }).problems[0].text, KD.hoursCheck({ type: 'MKT', tif: 'OPG' }).ok], ['OPG takes market or limit orders only.', 'OPG is not for options.', true], 'OPG facts');
  eq(KD.hoursCheck({ tif: 'IOC', bracket: true }).problems[0].text, 'A stop and target cannot use IOC, FOK or OPG.', 'a bracket cannot use IOC');
  eq(KD.hoursCheck({ working: true, tif: 'DAY' }).inert.tif.GTD, 'A working order can change its time in force only between DAY and GTC, or to IOC.', 'a working order changes its time in force between DAY and GTC, or to IOC'); ok(['GTC', 'IOC'].every((t) => KD.hoursCheck({ working: true, tif: 'DAY' }).inert.tif[t] === null), 'GTC and IOC stay open for a working order');
  // ticket, whatIf, describeOrder and the review sentence
  { const t = KD.ticket({ sym: 'NVDA', side: 'BUY', type: 'STP', qty: 10, entry: 190, hours: 'early' }); same([t.valid, t.hours, t.hoursProblems], [false, 'early', [{ field: 'hours', text: S.lmt }]], 'ticket takes hours and returns hoursProblems'); }
  { const w = KD.whatIf({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 100, px: 184, hours: 'earlyDay' }); same(w.refusal, { code: 10378, text: 'IB did not accept Early + Day for this order (10378). Choose Early or Extended hours.', choices: ['early', 'extended'] }, 'the preview: IB refuses Early + Day (10378)'); same(w.hoursProblems, [], 'with no hours problems of its own'); }
  same(KD.ORDERS.map((o) => o.hours), ['regular', 'extended', 'regular', 'regular'], 'the working orders\' hours'); ok(KD.ORDERS.every((o) => !('session' in o)), 'no old session field on orders');
  same(KD.ORDERS.map((o) => KD.describeOrder(o).hoursMark), ['', 'EXT', '', ''], 'the small marks'); eq(KD.describeOrder({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 100, px: 184, tif: 'DAY', hours: 'extended' }).sentence, 'Buy 100 NVDA, limit 184.00, day order, extended hours (until 8:00 PM ET)', 'the review sentence of HOURS-SPEC');
  same(['early', 'earlyDay'].map((h) => KD.describeOrder({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 100, px: 184, hours: h }).hoursMark), ['EARLY', 'EARLY+DAY'], 'EARLY and EARLY+DAY marks');
}
// ---------------------------------------------------------------- J. hoursStatus at the example clocks; coverage
{
  const st = (h, t, d, m) => KD.hoursStatus(h, t, d, m);
  same([st('regular', 'DAY', 0, 832), st('extended', 'DAY', 0, 832), st('extended', 'GTC', 0, 832), st('early', 'DAY', 0, 832), st('earlyDay', 'DAY', 0, 832)],
    ['Working now. Ends at 4:00 PM ET.', 'Working now. Ends at 8:00 PM ET.', 'Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET.', 'No Early session tonight (Friday). The next one is Sunday 6:00 PM to 9:00 PM ET.', 'Today\'s Early session has passed. Works now until 8:00 PM ET.'], 'the five status sentences of HOURS-SPEC at Friday 1:52 PM');
  same(KD.hoursStatus(), st('regular', 'DAY', 0, 832), 'hoursStatus() is Regular hours, DAY, now');
  same([st('early', 'DAY', -3, 1220), st('regular', 'DAY', -3, 1220)], ['Early session now, until 9:00 PM ET.', 'Starts at 9:30 AM ET tomorrow.'], 'Tuesday 8:20 PM');
  eq(st('extended', 'DAY', 1, 600), 'Starts Sunday 9:00 PM ET.', 'Saturday, Extended hours');
  same([st('extended', 'DAY', -3, 1410), st('regular', 'DAY', -3, 1410)], ['Working now. Ends at 8:00 PM ET tomorrow.', 'Starts at 9:30 AM ET tomorrow.'], 'Tuesday 11:30 PM (Overnight)');
  same([st('extended', 'DAY', -2, 430), st('regular', 'DAY', -2, 430), st('early', 'DAY', -2, 430)], ['Working now. Ends at 8:00 PM ET.', 'Starts at 9:30 AM ET.', 'Next Early session tonight, 8:00 PM to 9:00 PM ET.'], '7:10 AM (Pre-market)');
  same([st('extended', 'DAY', -3, 1050), st('regular', 'DAY', -3, 1050)], ['Working now. Ends at 8:00 PM ET.', 'Starts at 9:30 AM ET tomorrow.'], '5:30 PM (After-hours)');
  same([st('early', 'GTC', 0, 832), st('extended', 'IOC', 0, 832)], ['The Early sessions take DAY orders only.', 'IOC, FOK and OPG orders work in regular trading hours only.'], 'status of a combination that does not work');
  let bad = ''; for (let d = -13; d <= 1 && !bad; d++) for (let m = 0; m < 1440 && !bad; m += 30) for (const h of ['regular', 'extended', 'early', 'earlyDay']) for (const t of KD.TIFS.map((x) => x.id)) { const s = st(h, t, d, m); if (!/^[A-Z].*\.$/.test(s) || /undefined|NaN/.test(s)) bad = `${h} ${t} ${d} ${m}: ${s}`; }
  ok(!bad, 'hoursStatus is a sentence at every half hour of two weeks: ' + bad);
  // coverage: 24 hours a trade date (26 for a Monday), the covered sessions, now
  const TH = Object.fromEntries(KD.TRADING_HOURS.map((h) => [h.key, h.covers]));
  for (let T = -30; T <= 25; T++) for (const h of Object.keys(TH)) {
    const c = KD.coverage(h, T), tdy = KD.dayInfo(T).trading, mon = new Date(Date.UTC(2026, 11, 4 + T)).getUTCDay() === 1;
    if (!tdy) { ok(c.length === 0 && c.totalHours === 0, `coverage ${h} ${T}: no trade date, no bar`); continue; }
    const tot = sum(c, (g) => g.hoursLong); let tile = c[0].from === 0 && c[c.length - 1].to === 1; c.forEach((g, i) => { if (i && Math.abs(g.from - c[i - 1].to) > 1e-9) tile = false; });
    ok(Math.abs(tot - (mon ? 26 : 24)) < 1e-9 && c.totalHours === tot && tile, `coverage ${h} ${T}: segments sum to ${mon ? 26 : 24} h and tile 0..1 (${tot})`);
    ok(c.every((g) => g.covered === TH[h].includes(g.key) && Math.abs(g.to - g.from - g.hoursLong / tot) < 2e-6), `coverage ${h} ${T}: the right sessions are covered, in proportion`);
  }
  { const c = KD.coverage('extended'); same([c.day, c.hours, c.nowAt, c.map((g) => g.covered)], [0, 'extended', 0.744444, [false, true, true, true, true]], 'coverage of Extended hours today, now at 1:52 PM'); same(c.ticks.map((t) => t.label), ['8 PM', '9 PM', '4 AM', '9:30', '4 PM', '8 PM'], 'coverage ticks'); }
  same(KD.coverage('regular', 3).map((g) => [g.key, g.hoursLong]), [['early', 3], ['overnight', 7], ['pre', 5.5], ['regular', 6.5], ['after', 4]], 'Monday: the Early session starts Sunday 6:00 PM');
  same(KD.coverage('earlyDay', -7).map((g) => [g.key, g.covered]), [['early', true], ['overnight', true], ['pre', true], ['regular', true], ['after', true], ['closed', false]], 'the half day: a closed segment, never covered');
  same([KD.coverage('regular', -1).nowAt, KD.coverage('regular', 3).nowAt, KD.coverage('regular').day, KD.coverage('regular', undefined, 0, 1250).day], [null, null, 0, 3], 'now is off the bar of another trade date; the default trade date follows the clock'); ok(Object.isFrozen(KD.coverage('regular')), 'coverage is frozen');
}
// ---------------------------------------------------------------- J. no futures, no 10-year, no break, no overnight order choice in the data or the copy
{
  const lits = src.replace(/^\s*\/\/.*$/gm, '').match(/'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`/g) || [];
  ok(lits.length > 500, 'string literals found: ' + lits.length);
  const ban = lits.filter((s) => /\bFUT\b|\bES\b|\bNQ\b|\bRTY\b|US10Y|\bfutures\b|\bbreak\b|\bE-mini\b/i.test(s)); ok(!ban.length, 'no futures, 10-year or break strings in the kit: ' + ban.slice(0, 5).join(' '));
  const data = JSON.stringify([KD.SY, KD.STRIP, KD.LISTS, KD.POSITIONS, KD.ORDERS, KD.FILLS, KD.CANCELLED, KD.ALERTS, KD.NOTIFS, KD.NEWS, KD.BULLETINS, KD.SCANNERS, KD.HOURS, KD.TRADING_HOURS, KD.ORDER_TYPES, KD.TIFS, KD.ALGOS, KD.CONDITIONS, KD.NEWS.map((h) => KD.article(h.id))]);
  ok(!/\bFUT\b|"ES"|"NQ"|"RTY"|US10Y|futures|\bbreak\b/i.test(data), 'no futures, 10-year or break in the data');
  ok(!KD.TRADING_HOURS.some((h) => h.key === 'overnight') && KD.parseOrder('buy 100 nvda 184 overnight').hours === 'regular' && KD.parseOrder('buy 100 nvda 184 overnight').warnings.some((w) => w.level === 'warn'), '"overnight" is no order choice (typed, it is an unknown word)');
  ok(KD.HOURS.overnight.label === 'Overnight', 'the session name Overnight stays');
}

// ---------------------------------------------------------------- v1.1 review findings (N1–N10, F1–F17): each was reproduced, fixed and is pinned here
{
  const P = (s, o) => KD.parseOrder(s, o), W = (o) => o.warnings.map((w) => w.level + ': ' + w.text), blocked = (o) => o.warnings.some((w) => w.level === 'block');
  const corr = (a, b) => { const ma = sum(a, (x) => x) / a.length, mb = sum(b, (x) => x) / b.length; let c = 0, va = 0, vb = 0; a.forEach((x, i) => { c += (x - ma) * (b[i] - mb); va += (x - ma) ** 2; vb += (b[i] - mb) ** 2; }); return c / Math.sqrt(va * vb); };
  // N1: an extended-hours series is a trade date, from 8:00 PM the evening before; the day separator of a chart sits there
  { const t = KD.bars('NVDA', '5m', { ext: true }), y = KD.bars('NVDA', '5m', { day: -1, ext: true }), mon = KD.bars('NVDA', '1h', { day: -4 });
    same([t[0].day, t[0].minute, t[0].session, t[0].tradeDay], [-1, 1200, 'early', 0], 'N1 today’s extended series starts with Thursday’s Early hour');
    same([y[0].day, y[0].minute, y[y.length - 1].day, y[y.length - 1].minute], [-2, 1200, -1, 1195], 'N1 day −1 runs from Wed 8:00 PM to Thu 8:00 PM');
    same([mon[0].day, mon[0].minute, mon[0].session, mon[0].tradeDay], [-5, 1080, 'early', -4], 'N1 Monday’s trade date starts on Sunday at 6:00 PM');
    const all = KD.bars('NVDA', '15m', { count: 400 }); ok(all.every((b) => b.tradeDay === KD.tradeDate(b.day, b.minute)), 'N1 every intraday bar carries the trade date of its moment');
    ok(KD.bars('NVDA', '1D').every((b) => b.tradeDay === b.day), 'N1 daily bars carry their trade date too');
    const ev = KD.events(0).filter((e) => e.day === -1), fill = KD.FILLS[-1].find((f) => f.id === 'f12'); ok(ev.every((e) => t.some((b) => b.day === e.day && b.minute <= e.minute && e.minute < b.minute + 5)), 'N1 the evening events of today’s trade date fall inside today’s bars');
    ok(KD.bars('MSFT', '1m', { day: -1, until: 0 }).some((b) => b.day === fill.day && b.minute === fill.minute), 'N1 the Early fill f12 (Wed 8:14 PM) is in the bars of trade date −1, where FILLS puts it'); }
  // N2: a top-of-book-only book shows the quote's size
  ['XOM', 'F', 'NIO', 'TSM', 'PFE', 'JPM'].forEach((s) => { let bad = ''; for (let k = 0; k < 40 && !bad; k++) { const d = KD.depth(s, k), q = KD.quote(s, k); if (d.bids.length !== 1 || d.asks.length !== 1 || d.bids[0].px !== q.bid || d.asks[0].px !== q.ask || d.bids[0].size !== q.bidSize || d.asks[0].size !== q.askSize) bad = `tick ${k}: ${JSON.stringify(d.bids)} ${JSON.stringify(d.asks)} against ${q.bid} × ${q.bidSize}, ${q.ask} × ${q.askSize}`; } ok(!bad, `N2 ${s} top of book equals the quote (${bad})`); });
  ok(['NVDA', 'SPY'].every((s) => { const d = KD.depth(s, 3), q = KD.quote(s, 3); return d.bids[0].px === q.bid && sum(d.bids.filter((r) => r.px === q.bid), (r) => r.size) === q.bidSize; }), 'N2 a full book adds up to the quote’s size at the best price');
  // N3: account values stay as of their refresh; the P&L is live
  { const A = KD.ACCOUNT; [1, 9, 77].forEach((k) => { const a = KD.account(k); same([a.netLiq, a.excessLiquidity, a.buyingPower, a.equityWithLoan, a.availableFunds, a.asOf, a.lookAhead], [A.netLiq, A.excessLiquidity, A.buyingPower, A.equityWithLoan, A.availableFunds, A.asOf, A.lookAhead], `N3 account(${k}) values stay at 1:50 PM`); ok(a.dayPnl !== A.dayPnl && a.dayPnl === KD.totals(KD.positionRows(k)).dayPnl, `N3 account(${k}) day P&L is live`); }); }
  // N4: realized P&L belongs to the trade date, like the day P&L
  { same([1199, 1200, 1439].map((m) => KD.accountAt(-1, m).realized), [904, 0, 0], 'N4 at 8:00 PM realized P&L moves on to the new trade date'); eq(KD.accountAt(0, 0).realized, 0, 'N4 and stays 0 after midnight'); eq(KD.accountAt(0, 768).realized, 412.6, 'N4 until the AAPL fill'); eq(KD.accountAt(-4, 1300).realized, 0, 'N4 Monday evening belongs to Tuesday'); }
  // N5: Hot by volume ranks volume so far against a usual day's volume by now
  { const H = KD.SCANNERS.HOT_BY_VOLUME, pace = (s) => KD.quote(s).volume / KD.SY[s].avgVolume, sh = H[0].volume / KD.SY[H[0].sym].avgVolume / H[0].value;
    ok(sh > 0.6 && sh < 0.75, `N5 a usual day has done ${(sh * 100).toFixed(1)}% of its volume by 1:52 PM`); ok(H.every((r) => Math.abs(r.value - pace(r.sym) / sh) < 0.006 && r.extra === KD.fmt.n(r.value, 1) + '× usual volume'), 'N5 every row’s figure is its volume against the usual volume by now');
    const rest = KD.UNIVERSE.filter((s) => KD.SY[s].tradable && !H.some((r) => r.sym === s)); ok(H.every((r, i) => !i || H[i - 1].value >= r.value) && rest.every((s) => pace(s) / sh <= H[H.length - 1].value + 1e-9), 'N5 the list is the top eight by that figure'); eq(H.findIndex((r) => r.sym === 'UBER'), 3, 'N5 UBER ranks 4th'); }
  // N6 / F13: a headline agrees with the numbers of its own article
  { const at = (s, d, m) => (KD.px(s, d, m) / KD.px(s, d - (d === 0 ? 1 : 1), 960) - 1) * 100, hl = (id) => KD.NEWS.find((n) => n.id === id).headline;
    ok(['SPX', 'NDX', 'RUT'].every((s) => at(s, 0, 820) > 1), 'N6 h1: the indices hold gains at 1:40 PM'); ok(!/session highs/.test(hl('h1')), 'N6 h1 no longer claims session highs');
    ok(at('RUT', 0, 665) > 1 && /more than 1%/.test(hl('h5')), 'N6 h5: the Russell 2000 is up more than 1% at 11:05 AM'); ok(at('NDX', 0, 576) > at('SPX', 0, 576) && at('SPX', 0, 576) > 0, 'N6 h8: stocks open higher with technology out front');
    ok(KD.sessionAt(430, 0) === 'pre' && /^Early pre-market/.test(hl('h10')) && KD.px('SPY', 0, 430) > KD.SY.SPY.prevClose, 'N6 h10 is a pre-market headline, and SPY is higher');
    { const d = (s) => KD.dayStats(s, -1).chgPct; ok(d('SPX') < 0 && d('SPX') > -1 && d('NDX') < 0 && d('NDX') > -1 && d('RUT') > 0 && /large caps .* slightly lower as small caps edge up/.test(hl('h11')), 'N6 h11: large caps slightly lower, small caps up'); }
    ok(KD.px('NVDA', -1, 810) > KD.px('NVDA', -2, 960) && KD.px('AMD', -1, 810) < KD.px('AMD', -2, 960) && KD.px('NDX', -1, 810) < KD.px('NDX', -2, 960) && /mixed/.test(hl('h13')), 'N6 h13: chips mixed as the Nasdaq slips');
    { const a = KD.article('h11').paragraphs.join(' '), s = /S&P 500 stood at [\d,.]+ \(([^)]+)\)/.exec(a)[1], e = /\(SPY\) was at [\d,.]+ \(([^)]+)\)/.exec(a)[1]; ok(s[0] === e[0], `F13 h11: the S&P 500 (${s}) and SPY (${e}) move the same way`); } }
  // N7: SPX, NDX and RUT move with their ETFs, so the strip's handover at 4:00 PM keeps the direction
  [['SPX', 'SPY'], ['NDX', 'QQQ'], ['RUT', 'IWM']].forEach(([x, e]) => {
    const r = (s) => { const b = KD.bars(s, '5m', { ext: false }); return b.slice(1).map((q, i) => Math.log(q.c / b[i].c)); };
    ok(corr(r(x), r(e)) > 0.9, `N7 ${x} and ${e} 5-minute returns today correlate (${corr(r(x), r(e)).toFixed(2)})`);
    const D = KD.bars(x, '1D', { count: 61 }), E = KD.bars(e, '1D', { count: 61 }); let opp = 0; for (let i = 1; i < D.length - 1; i++) if (Math.sign(D[i].c - D[i - 1].c) !== Math.sign(E[i].c - E[i - 1].c)) opp++; eq(opp, 0, `N7 ${x} and ${e} never close in opposite directions on past days`);
    [-1, -2, -3, -4].forEach((d) => { const a = KD.strip(0, 959, d).find((c) => c.base === x), b = KD.strip(0, 1000, d).find((c) => c.base === x); ok(Math.sign(a.chgPct) === Math.sign(b.chgPct) || Math.abs(b.chgPct) < 0.1, `N7 day ${d}: ${x} ${a.chgPct} at 3:59 PM, ${b.sym} ${b.chgPct} at 4:40 PM`); });
    eq(KD.px(x, 0, 832), KD.SY[x].last, `N7 ${x} still ends at its canonical last`); eq(KD.px(x, -1, 960), KD.SY[x].prevClose, `N7 ${x} still closed yesterday at its previous close`); });
  // N8 / F14: the post-expiration sentence names the expiry of the data
  ok(KD.ACCOUNT_HELP.postExpiration.includes('expiring ' + KD.ACCOUNT.postExpiration.label) && !/this week/.test(KD.ACCOUNT_HELP.postExpiration), 'N8 the post-expiration help names Dec 18');
  // N9 / F4: an index ticket is neutral, and whatIf and reviewWarnings refuse it
  ['SPX', 'NDX', 'RUT', 'VIX'].forEach((s) => { const t = KD.ticket({ sym: s, side: 'BUY', qty: 1, entry: 100 }), w = KD.whatIf({ sym: s, side: 'BUY', type: 'LMT', qty: 1, px: 100 }), r = KD.reviewWarnings({ sym: s, side: 'BUY', type: 'LMT', qty: 1, px: 100 });
    same([t.valid, t.buyingPowerAfter, t.estCommission, t.problems[0]], [false, KD.ACCOUNT.buyingPower, 0, 'An index cannot be traded. Trade its ETF or its options.'], `N9 ${s} ticket is neutral`);
    same([w.initMarginChange, w.commissionMin, w.warningText, w.refusal && w.refusal.text], [0, 0, 'An index cannot be traded. Trade its ETF or its options.', 'An index cannot be traded. Trade its ETF or its options.'], `F4 ${s} whatIf refuses`); same(r[0], { id: 'index', text: 'An index cannot be traded. Trade its ETF or its options.', mustTick: false }, `F4 ${s} review sheet carries the block`); });
  { const w = KD.whatIf({ sym: 'NVDAA', side: 'BUY', qty: 1, px: 10 }); same([w.refusal.text, w.warningText], ['Unknown symbol NVDAA.', 'Unknown symbol NVDAA.'], 'F4 whatIf refuses an unknown symbol'); }
  // N10: the day's volume belongs to the trade date: Thursday 8:00 PM to now
  ['NVDA', 'AAPL', 'SMCI', 'F'].forEach((s) => eq(KD.quote(s).volume, sum(KD.bars(s, '1m'), (b) => b.v), `N10 ${s} quote volume is the sum of today’s trade-date bars`));
  // F1: a bracket cannot use OPG
  { const h = KD.hoursCheck({ sym: 'NVDA', type: 'LMT', tif: 'OPG', hours: 'regular', bracket: true }), m = KD.hoursCheck({ sym: 'NVDA', type: 'MKT', tif: 'OPG', bracket: true });
    same([h.ok, h.problems, h.inert.tif.OPG, m.ok], [false, [{ field: 'tif', text: 'A stop and target cannot use IOC, FOK or OPG.' }], 'A stop and target cannot use IOC, FOK or OPG.', false], 'F1 OPG with a bracket is blocked');
    eq(KD.ticket({ sym: 'NVDA', side: 'BUY', type: 'LMT', qtyMode: 'shares', qty: 100, entry: 184, stop: 179, target: 195, tif: 'OPG', hours: 'regular', bracket: true }).valid, false, 'F1 the ticket is invalid'); eq(KD.hoursCheck({ sym: 'NVDA', type: 'LMT', tif: 'OPG' }).ok, true, 'F1 OPG without a bracket stays allowed'); }
  // F2: a stop typed with a limit is an attached stop, which the Early sessions refuse
  ['early', 'early+day', 'early + day'].forEach((h) => { const o = P('buy 100 nvda 184 stop 179 ' + h); ok(!o.ok && W(o).includes('block: A stop and target cannot be attached in the Early sessions (the stop is a stop order).'), `F2 attached stop with ${h} is blocked`); }); ok(P('buy 100 nvda 184 stop 179 ext').ok, 'F2 and allowed with extended hours');
  // F3: the closed VIX cell stands still
  ok([0, 10, 50, 333].every((k) => { const v = KD.strip(k, 1000)[3]; return v.closed && v.last === 15.82 && v.chgPct === 3.1 && v.dir === 0; }), 'F3 VIX after the close is 15.82 +3.10% at every tick'); ok(new Set([0, 10, 50].map((k) => KD.strip(k, 1000)[0].last)).size > 1, 'F3 the SPY proxy keeps ticking');
  // F5: describeOrder keeps what parseOrder understood
  { const c = KD.describeOrder(P('buy 100 nvda 184 gtc if spy < 600')), t = KD.describeOrder(P('sell 600 nvda trail 2% gtc')), g = KD.describeOrder(P('buy 100 nvda 184 gtd fri adaptive'));
    same([c.sentence, c.state, c.stateNote], ['Buy 100 NVDA, limit 184.00, good till cancelled, regular hours (until 4:00 PM ET), only if SPY is below 600.00', 'Held at IB', 'Held at IB until SPY is below 600.00'], 'F5 a conditional order in words');
    same([t.title, t.sentence], ['Sell trailing stop 2 %', 'Sell 600 NVDA, trailing stop 2 %, good till cancelled, regular hours (until 4:00 PM ET)'], 'F5 a trailing stop in words');
    same([g.sentence, g.detail], ['Buy 100 NVDA, limit 184.00, good till Fri, Dec 11, regular hours (until 4:00 PM ET), IB Adaptive (Normal)', '100 NVDA · GTD Fri, Dec 11 · IB Adaptive (Normal)'], 'F5 GTD and Adaptive in words');
    eq(KD.describeOrder(KD.ORDERS[0]).sentence, 'Sell 600 NVDA, stop 172.00, good till cancelled, regular hours (until 4:00 PM ET)', 'F5 the working orders read as before'); }
  // F6: two times in force or two trading hours give a warning; a GTD date goes with GTD only
  { const a = P('buy 100 nvda 184 gtd fri gtc'), b = P('buy 100 nvda 184 gtc day'), c = P('buy 100 nvda 184 ext early'), d = P('buy 100 nvda 184 gtc gtc');
    same([a.tif, a.gtd, a.gtdDay, a.summary], ['GTC', null, null, 'Buy 100 NVDA limit 184.00 · GTC'], 'F6 gtd then gtc: GTC without a date'); ok(W(a).includes('warn: Two times in force typed (GTD, GTC): the last one, GTC, is used.') && W(b).includes('warn: Two times in force typed (GTC, DAY): the last one, DAY, is used.'), 'F6 two times in force warn');
    ok(c.hours === 'early' && W(c).includes('warn: Two trading hours typed (Extended hours, Early): the last one, Early, is used.'), 'F6 two trading hours warn'); eq(d.warnings.length, 0, 'F6 the same word twice is no conflict'); }
  // F7: one condition; a second one is named in a warning
  { const o = P('buy 100 nvda 184 if spy < 600 if qqq > 500'); same(o.conditions, [{ kind: 'price', sym: 'SPY', op: 'below', px: 600 }], 'F7 the first condition stays'); ok(W(o).includes('warn: One condition only: ignored “if qqq > 500”.'), 'F7 the second is named'); }
  // F8: a typed price that is not used gives a warning
  same(['buy 100 nvda 184 trail 2%', 'buy 100 nvda 184 mkt', 'sell 100 nvda moc 185', 'sell 100 nvda 184 moc', 'buy 100 nvda 184 190', 'sell 600 nvda trail 2% 1.5'].map((s) => W(P(s)).filter((w) => /^warn: Ignored/.test(w))),
    [['warn: Ignored the price 184.00: a trailing stop order takes no limit price.'], ['warn: Ignored the price 184.00: a market order takes no limit price.'], ['warn: Ignored the price 185.00: a market on close order takes no limit price.'], ['warn: Ignored the price 184.00: a market on close order takes no limit price.'], ['warn: Ignored “190”: one quantity and one price only.'], ['warn: Ignored the price 1.50: a trailing stop order takes no limit price.']], 'F8 every unused price is named');
  // F9: a typed option or a negative quantity is refused
  { const o = P('buy 100 tsla dec 18 340 p 9.5'), n = P('buy -5 nvda 184'); ok(!o.ok && W(o).includes('block: Options are not typed here: pick the contract in the option chain.'), 'F9 a typed option is refused'); ok(!n.ok && n.qty === 5 && n.px === 184 && W(n).includes('block: A quantity cannot be negative: buy or sell gives the direction.'), 'F9 a negative quantity is refused, the price stays 184');
    ok(P('buy 100 nvda 184 gtd dec 18').ok, 'F9 a GTD month is not an option'); }
  // F10: whole shares only
  { const a = P('buy 10.5 nvda 184'), b = P('buy 0.5 nvda 184'); same([a.qty, a.ok, W(a)], [10, true, ['warn: Whole shares only: 10, not 10.5.']], 'F10 10.5 shares become 10, with a warning'); same([b.qty, b.ok, W(b)], [0, false, ['block: Whole shares only: 0.5 is less than one share.']], 'F10 half a share is refused'); }
  // F11: an index or an unknown symbol keeps the typed quantity and price
  { const a = P('buy 1 spx'), b = P('buy 100 nvdaa 184'); same([a.qty, a.px, a.summary, b.qty, b.px, b.summary], [1, null, 'Buy 1 SPX', 100, 184, 'Buy 100 NVDAA limit 184.00'], 'F11 the summary describes what was typed'); ok(!a.ok && !b.ok, 'F11 both stay blocked'); }
  // F12: a GTD date that has passed is refused; a non-trading day is flagged; next year's dates carry the year
  { const a = P('buy 100 nvda 184 gtd dec 3'), b = P('buy 100 nvda 184 gtd dec 25'), c = P('buy 100 nvda 184 gtd jan 15'), d = P('buy 100 nvda 184 gtd dec 4');
    same([a.gtd, a.gtdDay, a.ok, W(a)], ['Thu, Dec 3', -1, false, ['block: GTD needs a date in the future: Thu, Dec 3 has passed.']], 'F12 a past date is refused');
    same([b.ok, W(b)], [true, ['warn: Fri, Dec 25 is not a trading day (Christmas): the order’s last trading day would be Thu, Dec 24.']], 'F12 a holiday is flagged'); same([c.gtd, c.gtdDay, c.ok], ['Fri, Jan 15 2027', 42, true], 'F12 a date next year shows the year'); same([d.gtd, d.ok], ['Fri, Dec 4', true], 'F12 today is still a GTD date');
    ok(!P('buy 100 nvda 184 gtd feb 30').ok, 'F12 a date that does not exist is refused'); }
  // F15: an unknown hours value (or the old key session) is a problem, not a silent Regular hours
  { const bad = (o) => o.some((p) => /Use regular, extended, early or earlyDay/.test(typeof p === 'string' ? p : p.text));
    ok(bad(KD.ticket({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 100, entry: 184, tif: 'DAY', session: 'ext' }).problems) && bad(KD.ticket({ sym: 'NVDA', side: 'BUY', type: 'LMT', qty: 100, entry: 184, tif: 'DAY', hours: 'ext' }).problems), 'F15 ticket names session and unknown hours');
    ok(bad(KD.hoursCheck({ hours: 'EARLY' }).problems) && !KD.hoursCheck({ hours: 'overnight' }).ok && bad(KD.whatIf({ sym: 'NVDA', side: 'BUY', qty: 1, px: 184, hours: 'ext' }).hoursProblems), 'F15 hoursCheck and whatIf too'); eq(KD.hoursCheck({}).ok, true, 'F15 no hours at all is Regular hours'); }
  // F17: "early + day" with spaces; MOC and LOC outside DAY regular hours warn
  { eq(P('buy 100 nvda 184 early + day').hours, 'earlyDay', 'F17 early + day'); ok(W(P('sell 100 nvda moc gtc')).includes('block: Market on Close is a DAY order only.') && !P('sell 100 nvda moc gtc').ok && W(P('sell 100 nvda loc 185 ext')).includes('block: Limit on Close works in regular hours only.') && P('sell 100 nvda moc').ok, 'F17 MOC and LOC outside DAY regular hours block with the menu sentence (r13/ORDER-WINDOW-TYPES.md 6, repair of 2026-12-21)'); }
}

// ---------------------------------------------------------------- speed: boards call these on every render
{
  const t0 = process.hrtime.bigint(); const K4 = load(); K4.quote('NVDA'); K4.bars('NVDA', '5m'); K4.positionRows(); const cold = Number(process.hrtime.bigint() - t0) / 1e6;
  ok(cold < 400, `loading the kit and the first calls take ${cold.toFixed(0)} ms`);
  const run = (K, base) => { for (let i = 0; i < 300; i++) for (const s of WL) { K.quote(s, base + i); K.bars(s, '5m'); } };
  run(KD, 0); // warm-up
  let best = 1e9; for (let r = 0; r < 5; r++) { const a = process.hrtime.bigint(); run(KD, 0); best = Math.min(best, Number(process.hrtime.bigint() - a) / 1e6); }
  ok(best < 150, `300 quote + bars('5m') calls for 12 symbols take ${best.toFixed(1)} ms after warm-up (limit 150)`);
  // a harder case: ticks never seen before (nothing cached for the quotes), and a full board refresh
  { const a = process.hrtime.bigint(); run(KD, 5000); const ms = Number(process.hrtime.bigint() - a) / 1e6; ok(ms < 150, `the same with 300 new ticks takes ${ms.toFixed(1)} ms (limit 150)`); }
  { const a = process.hrtime.bigint(); for (let i = 0; i < 60; i++) { const k = 9000 + i; WL.forEach((s) => { KD.quote(s, k); KD.spark(s); }); KD.positionRows(k); KD.account(k); KD.strip(k); KD.depth('NVDA', k); KD.prints('NVDA', k); KD.chain('NVDA', '20261218', k); KD.bars('NVDA', '1m'); KD.accountAt(0, 400 + i); KD.stress(-5); } const ms = (Number(process.hrtime.bigint() - a) / 1e6) / 60; ok(ms < 8, `one full board refresh (watchlist, positions, account, book, tape, chain, chart) takes ${ms.toFixed(2)} ms`); }
  { const a = process.hrtime.bigint(); const K5 = load(); SYMS.forEach((s) => IVS.forEach((iv) => K5.bars(s, iv, { count: 300 }))); const ms = Number(process.hrtime.bigint() - a) / 1e6; ok(ms < 6000, `building every chart of every symbol from cold takes ${ms.toFixed(0)} ms`); }
}

// ---------------------------------------------------------------- K. the order window's 18-entry type menu (r13/ORDER-WINDOW-TYPES.md): menu, inert sentences word for word, levels, words
{
  const M = KD.ORDER_MENU, ids = M.map((e) => e.id), lab = Object.fromEntries(M.map((e) => [e.id, e.label]));
  same(ids, ['LMT', 'MKT', 'MTL', 'MIDPRICE', 'STP', 'STP LMT', 'TRAIL', 'TRAIL LIMIT', 'TRAIL MIT', 'MIT', 'LIT', 'MKT+OPG', 'LMT+OPG', 'MOC', 'LOC', 'REL', 'SNAP MID', 'SNAP MKT'], 'K menu: 18 entries in order');
  same(KD.ORDER_GROUPS.map((g) => g.label), ['Basic', 'Stops', 'Trailing', 'If Touched', 'Open and Close', 'Pegged'], 'K groups');
  same(M.filter((e) => e.opt === true).map((e) => e.id), ['LMT', 'MKT', 'MTL', 'STP', 'STP LMT', 'TRAIL', 'TRAIL LIMIT', 'MIT', 'LIT', 'REL'], 'K option menu: the ten');
  eq(KD.ORDER_TYPES.length, 7, 'K ORDER_TYPES keeps seven');
  same([KD.entryOf('MKT', 'OPG'), KD.entryOf('LMT', 'OPG'), KD.entryOf('LMT', 'GTC'), KD.entryOf('TRAIL MIT', 'DAY'), KD.entryOf('XYZ', 'DAY')], ['MKT+OPG', 'LMT+OPG', 'LMT', 'TRAIL MIT', null], 'K entryOf');
  same(M.filter((e) => e.evidence === 'paper').map((e) => e.id), ['TRAIL MIT', 'SNAP MID', 'SNAP MKT'], 'K paper types');
  const C = (o) => KD.orderCheck({ sym: 'NVDA', ...o }).inert, T = (o) => C(o).type;
  // R1 working
  eq(T({ type: 'STP', working: true }).LMT, 'A working order keeps its order type: cancel it and place a new order to change it.', 'K R1'); eq(T({ type: 'STP', working: true }).STP, null, 'K R1 own entry');
  // R2 option ticket: the eight, word for word
  const OPTW = { MIDPRICE: 'MidPrice is for stocks and ETFs only.', 'TRAIL MIT': 'Not for options yet: IB has accepted it for stocks only. It waits for a test on an option.', 'MKT+OPG': 'Options cannot use Market on Open: IB refuses opening-auction orders for options routed SMART.',
    'LMT+OPG': 'Options cannot use Limit on Open: IB refuses opening-auction orders for options routed SMART.', MOC: 'Options cannot use Market on Close.', LOC: 'Options cannot use Limit on Close.',
    'SNAP MID': 'Not for options yet: IB has accepted it for stocks only. It waits for a test on an option.', 'SNAP MKT': 'Not for options yet: IB has accepted it for stocks only. It waits for a test on an option.' };
  const ot = T({ sym: 'NVDA 251211C185', kind: 'OPT', type: 'LMT' });
  ids.forEach((id) => eq(ot[id], OPTW[id] || null, 'K R2 option ' + id));
  // R3 contract details
  eq(T({ type: 'LMT', offered: ['LMT', 'MKT'] }).REL, 'Not offered by IBKR for this contract.', 'K R3');
  // R4 Early / Early + Day
  const ext = ['MKT', 'STP', 'STP LMT', 'TRAIL', 'TRAIL LIMIT', 'LIT', 'REL', 'SNAP MID'];
  ['early', 'earlyDay'].forEach((h) => {const L = h === 'early' ? 'Early' : 'Early + Day', t = T({ type: 'LMT', hours: h });
    M.forEach((e) => eq(t[e.id], e.id === 'LMT' ? null : e.id === 'LMT+OPG' ? `${L} takes DAY orders only. Choose Regular hours for a limit-on-open order.` : `${L} takes limit orders only. Choose Regular${ext.includes(e.id) ? ' or Extended' : ''} hours for ${e.phrase}.`, `K R4 ${h} ${e.id}`));});
  eq(M.find((e) => e.id === 'MKT').phrase + '|' + M.find((e) => e.id === 'TRAIL MIT').phrase, 'a market order|a trailing market-if-touched order', 'K phrases');
  // R5 Extended hours
  const R5 = ['MTL', 'MIDPRICE', 'TRAIL MIT', 'MIT', 'MKT+OPG', 'LMT+OPG', 'MOC', 'LOC', 'SNAP MKT'], t5 = T({ type: 'LMT', hours: 'extended' });
  ids.forEach((id) => eq(t5[id], R5.includes(id) ? `${lab[id]} works in regular hours only. Choose Regular hours first.` : null, 'K R5 ' + id));
  // R6 GTC, IOC, GTD
  ['GTC', 'IOC', 'GTD'].forEach((tf) => {const t = T({ type: 'LMT', tif: tf }); ids.forEach((id) => eq(t[id], /^(MOC|LOC)$/.test(id) ? `${lab[id]} is a DAY order only. Choose DAY first.` : null, `K R6 ${tf} ${id}`));});
  eq(T({ type: 'MKT', tif: 'OPG', tifBefore: 'GTC' }).MOC, null, 'K R6 not from Market on Open (the window gives DAY and says so)');
  // R7 option FOK
  const t7 = T({ sym: 'NVDA 251211C185', kind: 'OPT', type: 'LMT', tif: 'FOK' });
  ids.forEach((id) => eq(t7[id], OPTW[id] || (/^(LMT|MKT)$/.test(id) ? null : 'Fill or kill takes Limit and Market orders only. Choose another time in force first.'), 'K R7 ' + id));
  // R8 Stop and target
  const t8 = T({ type: 'LMT', bracket: true });
  ids.forEach((id) => eq(t8[id], /^TRAIL/.test(id) ? 'Turn off Stop and target first: a trailing order is already an exit.' : /OPG/.test(id) ? 'Turn off Stop and target first: it cannot be attached to an opening-auction order.' : null, 'K R8 ' + id));
  // the mirror (2.4)
  R5.forEach((id) => {const e = M.find((x) => x.id === id), h = C({ type: e.api.type, tif: e.api.tif || 'DAY' }).hours; ['extended', 'early', 'earlyDay'].forEach((k) => eq(h[k], `${e.label} works in regular hours only.`, `K mirror hours ${id} ${k}`));});
  eq(C({ type: 'STP' }).hours.early, 'The Early sessions take limit orders only.', 'K mirror early, a type that works in Extended hours');
  ['MOC', 'LOC'].forEach((id) => ['GTC', 'IOC', 'GTD'].forEach((tf) => eq(C({ type: id }).tif[tf], `${lab[id]} is a DAY order only.`, `K mirror tif ${id} ${tf}`)));
  eq(C({ sym: 'NVDA 251211C185', kind: 'OPT', type: 'STP' }).tif.FOK, 'Fill or kill takes Limit and Market orders only.', 'K mirror FOK');
  eq(C({ type: 'TRAIL LIMIT' }).bracket, 'A trailing order is already an exit: attach a stop and target to an entry order.', 'K mirror bracket trailing');
  eq(C({ type: 'LMT', tif: 'OPG' }).bracket, 'A stop and target cannot be attached to an opening-auction order.', 'K mirror bracket OPG');
  eq(C({ type: 'STP' }).algo, 'IB Adaptive works on limit and market orders in regular hours only.', 'K more algo');
  eq(C({ type: 'STP' }).cond, 'IB takes conditions on Limit, Market, MidPrice, Relative and Snap orders only.', 'K more cond'); eq(C({ type: 'SNAP MKT' }).cond, null, 'K more cond snap');
  eq(C({ sym: 'NVDA 251211C185', kind: 'OPT', type: 'STP' }).cond, 'IB takes conditions on Limit, Market and Relative orders only.', 'K more cond option');
  eq(C({ type: 'MIDPRICE' }).cancelIf, null, 'K more cancel-if midprice'); eq(C({ type: 'REL' }).cancelIf, 'Cancel if works on limit and midprice orders only.', 'K more cancel-if');
  eq(C({ type: 'LOC' }).iceberg, 'IB takes a display size on Limit orders only.', 'K more iceberg'); eq(C({ type: 'TRAIL LIMIT' }).adjust, null, 'K more adjust trail limit'); eq(C({ type: 'MIT' }).adjust, 'One-time stop adjustment: for stop orders only.', 'K more adjust');
  const pm = KD.orderCheck({ sym: 'NVDA', type: 'STP', conditions: [{ kind: 'price', sym: 'SPY', op: 'above', px: 600 }] }).problems;
  ok(pm.some((p) => p.field === 'cond' && p.text === 'IB takes conditions on Limit, Market, MidPrice, Relative and Snap orders only. Remove it or choose another type.'), 'K a setting that does not fit is a problem');
  eq(KD.orderCheck({ sym: 'NVDA', type: 'STP', hours: 'extended' }).warnings.find((w) => w.id === 'W10').text, 'No IB answer is on record for a stop outside regular hours. The IB preview checks it.', 'K N1');
  // levels and the ticket: every type gives a finite reference price; the field problems are the specification's words
  const D = { sym: 'NVDA', side: 'BUY', qty: 100, qtyMode: 'shares', hours: 'regular' }, q = KD.quote('NVDA');
  M.forEach((e) => {const t = KD.ticket({ ...D, type: e.api.type, tif: e.api.tif || 'DAY', entry: 185, trigger: 186, trail: { amt: 1.84 }, lmtOffset: 0.18, offset: 0.01 }); clean(t, 'K ticket ' + e.id); ok(t.price > 0 && t.entry === e.id, 'K ticket price ' + e.id);});
  const FP = (o) => KD.ticket({ ...D, ...o }).fieldProblems.map((x) => x.field + ': ' + x.text);
  same(FP({ type: 'MIT' }), ['trigger: Enter a trigger price.'], 'K F3 empty');
  same(FP({ type: 'STP LMT', entry: 186 }), ['trigger: Enter a stop price.'], 'K F2 empty under Stop Limit');
  same(FP({ type: 'STP', entry: 180 }), [`entry: A buy stop must sit above the market (${KD.fmt.n(q.last, 2)}), or IBKR rejects it.`], 'K F2 side');
  same(FP({ type: 'TRAIL LIMIT', trail: { pct: 120 } }), ['trail: Enter a percentage above 0 and under 100.', 'lmtOffset: Enter a limit offset of 0 or more.'], 'K F4 F6');
  same(FP({ type: 'TRAIL', trail: { amt: 1 }, initStop: 180 }), [`initStop: A buy trailing stop must start above the market (${KD.fmt.n(q.last, 2)}).`], 'K F5');
  same(FP({ type: 'SNAP MID', offset: 0 }), [], 'K F7 zero offset'); same(FP({ type: 'REL', offset: 120, offsetMode: 'pct' }), ['offset: Enter a percentage above 0 and under 100.'], 'K F7 pct');
  const L = KD.orderLevels({ ...D, side: 'SELL', type: 'TRAIL', trail: { amt: 2 } });
  eq(L.start, r2(q.last - 2), 'K start follows the quote (sell trailing stop)');
  eq(KD.ticket({ ...D, type: 'MOC', entry: 150 }).price, q.last, 'K Market on Close at the last price');
  // the words that change on every board: Market and Limit on Open / Close
  eq(KD.describeOrder({ sym: 'NVDA', side: 'BUY', qty: 100, type: 'MKT', tif: 'OPG' }).sentence, 'Buy 100 NVDA, market on open, in the opening auction at 9:30 AM ET on Mon, Dec 7', 'K MOO words');
  eq(KD.describeOrder({ sym: 'NVDA', side: 'SELL', qty: 100, type: 'LOC', px: 185, tif: 'DAY' }).sentence, "Sell 100 NVDA, limit on close 185.00, in today's closing auction at 4:00 PM ET", 'K LOC words');
  const RW = (o) => KD.reviewWarnings({ sym: 'NVDA', qty: 100, side: 'BUY', ...o }).map((w) => w.id);
  same(RW({ type: 'MKT', tif: 'OPG' }), ['W2'], 'K W2 open, no W1'); same(RW({ type: 'MOC' }), ['W2', 'W6'], 'K W2 W6');
  same(RW({ type: 'MIT', stop: r2(q.last + 1) }), ['W4'], 'K W4'); same(RW({ type: 'MIT', stop: r2(q.last - 1) }), [], 'K no W4');
  // the option ticket (repair of 2026-12-21): one contract's quote and its order levels
  { const ch = KD.chain('NVDA', '20261211', 0), k = ch.rows[ch.atmIdx].strike, C = { expiryId: '20261211', strike: k, right: 'C' }, oq = KD.optionQuote('NVDA', C, 0), row = ch.rows[ch.atmIdx].call;
    same([oq.bid, oq.ask, oq.last, oq.label], [row.bid, row.ask, row.last, 'NVDA Dec 11 ' + k + ' Call'], 'K optionQuote from the chain'); eq(oq.tick, oq.last < 3 ? 0.01 : 0.05, 'K option price increment');
    eq(KD.optionQuote('SPY', { expiryId: '20261211', strike: KD.chain('SPY', '20261211', 0).rows[5].strike, right: 'P' }, 0).tick, 0.01, 'K SPY options in pennies'); eq(KD.optionQuote('NVDA', { expiryId: 'x', strike: k, right: 'C' }), null, 'K no such contract');
    const OL = (t, x) => KD.orderLevels({ sym: 'NVDA', opt: C, side: 'BUY', type: t, tif: 'DAY', ...x }, 0);
    eq(OL('MKT').ref, oq.ask, 'K option market at the option ask'); eq(OL('LMT', { entry: 4 }).ref, 4, 'K option limit'); eq(OL('REL', { offset: 0.01 }).peg, r2(Math.round((oq.bid + 0.01) / oq.tick) * oq.tick), 'K option relative from the option bid, on its increment');
    eq(OL('STP', { entry: r2(oq.last - 0.5) }).fieldProblems[0].field, 'entry', 'K an option buy stop under the option price is refused');
    same(KD.reviewWarnings({ sym: 'NVDA', opt: C, kind: 'opt', qty: 1, side: 'BUY', type: 'MIT', stop: r2(oq.last + 0.5) }).map((w) => w.id), ['W4', 'W9'], 'K option W4 against the option price, and W9'); }
}
// ---------------------------------------------------------------- result
if (fails.length) { console.log(`${fails.length} FAILED of ${n} checks`); fails.slice(0, +(process.env.NF || 60)).forEach((f) => console.log('  - ' + f)); process.exit(1); }
console.log(`all passed (${n} checks)`);
