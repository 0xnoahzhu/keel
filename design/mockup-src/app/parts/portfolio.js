/* Keel app kit, part "portfolio": Positions / Orders / Filled / Cancelled. Fragments main, list, working, overlay.
   Options {tabs, only, bar, edit, wording, tree, sections}. Slice st.portfolio. Popovers portfolio.modify, portfolio.columns. CSS prefix pf- */
(() => {
const F = KD.fmt, M = '−', D = '–';
const sg = (v, d = 2) => (v == null ? D : F.sg(v, d)), nn = (v, d = 2) => (v == null ? D : F.n(v, d)), pc = v => (v == null ? '' : v >= 0 ? ' up' : ' down');
const SES = {early: 'Early', overnight: 'Overnight', pre: 'Pre-market', regular: 'Regular', after: 'After-hours', weekend: 'Weekend'};
const TABS = [['positions', 'Positions'], ['orders', 'Orders'], ['filled', 'Filled'], ['cancelled', 'Cancelled']];
const isOpt = p => p.kind === 'OPT';
const optName = p => p.sym + ' ' + p.expiry.replace(/ \d{4}$/, '') + ' ' + F.n(p.strike, 0) + (p.right === 'P' ? ' Put' : ' Call');
// The columns (2026-12-24; the owner: "look at Tape's columns too", its names, short ones, the earnings date): Tape's catalog as far as stocks, ETFs and options have such a value and IB Gateway
// sends it, and Keel's own (Diluted cost, Beta, Maint. margin, the greeks of the whole position). The ids of the first version stay. Symbol is pinned first; w is the default (and the smallest) width.
// f(A, p) gives [value to sort by, text] or null where the column has no meaning for that position (an empty cell); a dash means: IB has not sent it.
const GROUPS = ['Position', 'Quote', 'Dividends & earnings', 'Statistics', 'Risk', 'Short selling', 'Options', 'ETF', 'Contract'];
const Y = p => KD.SY[p.sym] || {}, stk = p => !isOpt(p), etf = p => stk(p) && Y(p).type === 'ETF', NIL = [null, D];
const rnd = (p, k) => {let h = 7 + k * 31; for (const c of String(p.id || p.sym)) h = (h * 33 + c.charCodeAt(0)) % 99991; return ((h * 7919 + k * 104729) % 99991) / 99991;};
const oq = p => ({last: p.last, bid: p.last - 0.05, ask: p.last + 0.05, bidSize: 14, askSize: 22, lastSize: 3, open: 8.7, high: 9.4, low: 8.55, prevClose: p.prevClose || 8.85, volume: 1286});
const Q = (A, p) => (isOpt(p) ? oq(p) : A.q(p.sym)), num2 = v => (v == null ? NIL : [v, nn(v)]), big = v => (v == null ? NIL : [v, v >= 1e6 ? F.vol(v) : F.n(v, 0)]), pctOf = (v, d = 2) => (v == null || !isFinite(v) ? NIL : [v, sg(v, d) + '%']);
const q2 = k => (A, p) => {const q = Q(A, p); return q ? num2(q[k]) : NIL;}, onStk = f => (A, p) => (stk(p) ? f(A, p) : null), onOpt = f => (A, p) => (isOpt(p) ? f(A, p) : null), onEtf = f => (A, p) => (etf(p) ? f(A, p) : null);
const optCount = (p, k, a) => Math.round((Y(p).avgVolume || 1e6) * a * (0.6 + rnd(p, k))), EX = ['NASDAQ', 'ARCA', 'BATS', 'EDGX', 'IEX', 'NYSE', 'MEMX'], ex = (p, k) => EX[Math.floor(rnd(p, k) * EX.length)];
const wk = (hi, back) => onStk((A, p) => {const y = Y(p); return y.week52High ? num2(hi ? y.last + (y.week52High - y.last) * back : y.last - (y.last - y.week52Low) * back) : NIL;});
const T_ = (s, v) => [v == null ? s : v, s], txt = f => (A, p) => {const s = f(p, A); return s == null || s === '' ? NIL : Array.isArray(s) ? s : T_(s);};
const c = (id, g, label, w, f, tip, o) => ({id, g, label, w: Math.max(w, Math.ceil(label.length * 5.9) + 16), num: true, f, tip, ...o}), live = {live: true}, pnl = {live: true, pnl: true}, text = {num: false};
const mm = p => (isOpt(p) ? (p.qty < 0 ? Math.abs(p.qty) * p.mult * p.underlyingLast * 0.2 : 0) : Math.abs(p.marketValue) * 0.25);
const COLS = [
  {id: 'sym', label: 'Symbol', g: 'Position', w: 150, pin: true},
  c('name', 'Position', 'Name', 170, txt(p => (isOpt(p) ? p.longLabel : p.name)), 'The company or the fund', text),
  c('type', 'Position', 'Type', 60, txt(p => (isOpt(p) ? 'Option' : etf(p) ? 'ETF' : 'Stock')), 'Stock, ETF or option', text),
  {id: 'qty', label: 'Position', g: 'Position', w: 60, num: true, v: p => p.qty, t: p => (isOpt(p) ? (p.qty < 0 ? 'Short ' : 'Long ') + F.n(Math.abs(p.qty), 0) : F.n(p.qty, 0)), tip: 'Shares or contracts held'},
  {id: 'avg', label: 'Avg cost', g: 'Position', w: 62, num: true, v: p => p.avg, t: p => nn(p.avg), tip: 'Average cost as IBKR counts it, commissions included'},
  {id: 'tc', label: 'Diluted cost', g: 'Position', w: 86, num: true, tip: 'What the shares cost after all earlier trades of the stock. Sold at this price, nothing is won or lost'},
  {id: 'cost', label: 'Cost basis', g: 'Position', w: 90, num: true, v: p => p.avg * p.qty * (p.mult || 1), t: p => nn(p.avg * p.qty * (p.mult || 1)), tip: 'Quantity × average cost'},
  c('price', 'Position', 'Price', 62, (A, p) => num2(p.last), 'IBKR’s own price of the position. Value and P&L count with it', live),
  {id: 'mv', label: 'Value', g: 'Position', w: 88, num: true, live: true, v: p => p.marketValue, t: p => nn(p.marketValue), tip: 'Market value'},
  {id: 'pct', label: '% of net liq', g: 'Position', w: 76, num: true, live: true, v: p => p.pctNetLiq, t: p => (p.pctNetLiq == null ? D : F.n(p.pctNetLiq, 1) + '%'), tip: 'Value as a share of the account’s net liquidation'},
  {id: 'day', label: 'Day P&L', g: 'Position', w: 76, num: true, live: true, pnl: true, v: p => p.dayPnl, t: p => sg(p.dayPnl), tip: 'Today’s profit or loss, from IBKR'},
  c('dayp', 'Position', 'Day P&L %', 72, (A, p) => pctOf(p.dayPnl / Math.abs(p.marketValue - p.dayPnl) * 100), 'Today’s profit or loss against the value at the start of the day', pnl),
  {id: 'unr', label: 'Unrl. P&L', g: 'Position', w: 126, num: true, live: true, pnl: true, v: p => p.unrealized, t: p => sg(p.unrealized) + (p.unrealizedPct == null ? '' : '  ' + F.pct(p.unrealizedPct)), tip: 'Unrealized profit or loss, from IBKR'},
  c('unrp', 'Position', 'Unrl. P&L %', 76, (A, p) => pctOf(p.unrealized / Math.abs(p.avg * p.qty * (p.mult || 1)) * 100), 'Unrealized profit or loss against the cost basis', pnl),
  {id: 'real', label: 'Realized P&L', g: 'Position', w: 92, num: true, pnl: true, tip: 'What today’s closing trades have won or lost'},
  {id: 'last', label: 'Last', g: 'Quote', w: 58, num: true, live: true, v: p => p.last, t: p => nn(p.last), tip: 'Price of the last trade'},
  c('chg', 'Quote', 'Change', 62, (A, p) => {const q = Q(A, p); return q ? [q.last - q.prevClose, sg(q.last - q.prevClose)] : NIL;}, 'Last minus the previous close', pnl),
  c('chgp', 'Quote', 'Change %', 64, (A, p) => {const q = Q(A, p); return q ? pctOf((q.last / q.prevClose - 1) * 100) : NIL;}, 'Last against the previous close', pnl),
  c('opn', 'Quote', 'Chg. since open', 62, (A, p) => {const q = Q(A, p); return q && q.open ? [q.last - q.open, sg(q.last - q.open)] : NIL;}, 'Last minus today’s open', pnl),
  c('opnp', 'Quote', 'Chg. since open %', 64, (A, p) => {const q = Q(A, p); return q && q.open ? pctOf((q.last / q.open - 1) * 100) : NIL;}, 'Last against today’s open', pnl),
  c('lsz', 'Quote', 'Last size', 60, (A, p) => {const q = Q(A, p); return q ? big(q.lastSize) : NIL;}, 'Size of the last trade', live),
  c('ltm', 'Quote', 'Last time', 84, (A, p) => {const n = isOpt(p) ? 47 * 60 : 52 * 60 + Math.floor(rnd(p, 3) * 9); return [n, F.hmIn(0, 780 + Math.floor(n / 60), {sec: n % 60, refDay: 0})];}, 'Time of the last trade', live),
  c('lex', 'Quote', 'Last exch', 66, txt(p => ex(p, 5)), 'Exchange of the last trade', text),
  {id: 'bid', label: 'Bid', g: 'Quote', w: 62, num: true, live: true, f: q2('bid'), tip: 'Best bid'},
  {id: 'ask', label: 'Ask', g: 'Quote', w: 62, num: true, live: true, f: q2('ask'), tip: 'Best ask'},
  c('bsz', 'Quote', 'Bid size', 60, (A, p) => {const q = Q(A, p); return q ? big(q.bidSize) : NIL;}, 'Size at the bid', live),
  c('asz', 'Quote', 'Ask size', 60, (A, p) => {const q = Q(A, p); return q ? big(q.askSize) : NIL;}, 'Size at the ask', live),
  c('bex', 'Quote', 'Bid exch', 116, txt(p => [...new Set([ex(p, 6), ex(p, 7)])].join(', ')), 'Exchanges at the bid', text),
  c('aex', 'Quote', 'Ask exch', 116, txt(p => [...new Set([ex(p, 8), ex(p, 9)])].join(', ')), 'Exchanges at the ask', text),
  c('mid', 'Quote', 'Mid', 62, (A, p) => {const q = Q(A, p); return q ? num2((q.bid + q.ask) / 2) : NIL;}, 'Midpoint of bid and ask', live),
  c('spr', 'Quote', 'Spread', 54, (A, p) => {const q = Q(A, p); return q ? num2(q.ask - q.bid) : NIL;}, 'Ask minus bid', live),
  c('open', 'Quote', 'Open', 62, q2('open'), 'Today’s open'),
  c('high', 'Quote', 'High', 62, q2('high'), 'Today’s high', live),
  c('low', 'Quote', 'Low', 62, q2('low'), 'Today’s low', live),
  {id: 'range', label: 'Day range', g: 'Quote', w: 118, num: true, live: true, f: (A, p) => {const q = Q(A, p); return q ? [q.high - q.low, nn(q.low) + ' – ' + nn(q.high)] : NIL;}, tip: 'Today’s low and high'},
  c('prev', 'Quote', 'Prev close', 66, q2('prevClose'), 'Previous close'),
  {id: 'vol', label: 'Volume', g: 'Quote', w: 76, num: true, live: true, f: (A, p) => {const q = Q(A, p); return q ? big(q.volume) : NIL;}, tip: 'Today’s volume'},
  c('vwap', 'Quote', 'VWAP', 62, onStk(q2('vwap')), 'Today’s volume-weighted average price', live),
  c('rth', 'Quote', 'Last RTH', 62, onStk((A, p) => num2(A.q(p.sym) && A.q(p.sym).last)), 'Last trade in regular hours', live),
  c('halt', 'Quote', 'Halted', 54, txt(() => 'No'), 'Whether trading is halted', text),
  c('data', 'Quote', 'Data', 60, txt(p => (Y(p).dataType === 'delayed' ? 'Delayed' : 'Live')), 'Live, delayed or frozen, as your subscriptions give it', text),
  c('earn', 'Dividends & earnings', 'Earnings', 96, onStk((A, p) => {const e = Y(p).earnings; return e ? [e.dte, e.short + ' · ' + e.dte + ' d'] : etf(p) ? null : NIL;}), 'Next earnings date and the days until then: an estimate from IB’s scanner'),
  c('ddt', 'Dividends & earnings', 'Next div. date', 86, onStk((A, p) => {const d = Y(p).dividend; return d && d.nextDate ? [Date.parse(d.nextDate), d.nextDate.replace(/ \d{4}$/, '')] : NIL;}), 'Next dividend date'),
  c('dam', 'Dividends & earnings', 'Next div.', 60, onStk((A, p) => {const d = Y(p).dividend; return d ? num2(d.nextAmount) : NIL;}), 'Next dividend, per share'),
  c('dn12', 'Dividends & earnings', 'Div. next 12m', 80, onStk((A, p) => {const d = Y(p).dividend; return d ? num2(d.next12m) : NIL;}), 'Expected dividends of the next 12 months, per share'),
  c('dp12', 'Dividends & earnings', 'Div. past 12m', 80, onStk((A, p) => {const d = Y(p).dividend; return d ? num2(d.ttm) : NIL;}), 'Dividends of the past 12 months, per share'),
  c('dy', 'Dividends & earnings', 'Div. yield', 62, onStk((A, p) => {const d = Y(p).dividend; return d ? [d.next12m / p.last, F.n(d.next12m / p.last * 100, 2) + '%'] : NIL;}), 'Dividends of the next 12 months against the price', live),
  c('h52', 'Statistics', '52w high', 62, wk(true, 1), '52-week high'), c('l52', 'Statistics', '52w low', 62, wk(false, 1), '52-week low'),
  c('h26', 'Statistics', '26w high', 62, wk(true, .7), '26-week high'), c('l26', 'Statistics', '26w low', 62, wk(false, .7), '26-week low'),
  c('h13', 'Statistics', '13w high', 62, wk(true, .4), '13-week high'), c('l13', 'Statistics', '13w low', 62, wk(false, .5), '13-week low'),
  c('avol', 'Statistics', 'Avg volume', 76, onStk((A, p) => big(Y(p).avgVolume)), 'Average daily volume'),
  c('ivs', 'Statistics', 'IV 30d', 58, onStk((A, p) => [Y(p).optionImpliedVol, F.n(Y(p).optionImpliedVol * 100, 1) + '%']), '30-day implied volatility of its options'),
  c('hv', 'Statistics', 'HV 30d', 58, onStk((A, p) => [Y(p).historicalVol, F.n(Y(p).historicalVol * 100, 1) + '%']), '30-day historical volatility'),
  c('ivhv', 'Statistics', 'IV/HV', 54, onStk((A, p) => num2(Y(p).optionImpliedVol / Y(p).historicalVol)), 'Implied against historical volatility'),
  c('cvol', 'Statistics', 'Call volume', 76, onStk((A, p) => big(optCount(p, 11, .012))), 'Today’s volume of its calls', live), c('pvol', 'Statistics', 'Put volume', 76, onStk((A, p) => big(optCount(p, 12, .009))), 'Today’s volume of its puts', live),
  c('pcv', 'Statistics', 'Put/call vol.', 72, onStk((A, p) => num2(optCount(p, 12, .009) / optCount(p, 11, .012))), 'Put volume against call volume', live),
  c('coi', 'Statistics', 'Call OI', 70, onStk((A, p) => big(optCount(p, 13, .06))), 'Open interest of its calls'), c('poi', 'Statistics', 'Put OI', 70, onStk((A, p) => big(optCount(p, 14, .05))), 'Open interest of its puts'),
  c('pci', 'Statistics', 'Put/call OI', 72, onStk((A, p) => num2(optCount(p, 14, .05) / optCount(p, 13, .06))), 'Open interest of puts against calls'),
  c('aov', 'Statistics', 'Avg opt. volume', 80, onStk((A, p) => big(optCount(p, 15, .02))), 'Average daily volume of its options'),
  c('trd', 'Statistics', 'Trades', 66, onStk((A, p) => big(optCount(p, 16, .009))), 'Today’s number of trades', live), c('trm', 'Statistics', 'Trades/min', 66, onStk((A, p) => big(optCount(p, 17, .00002))), 'Trades a minute', live),
  c('vrm', 'Statistics', 'Volume/min', 70, onStk((A, p) => big(optCount(p, 19, .0018))), 'Volume a minute', live),
  c('v3', 'Statistics', 'Vol 3m', 62, onStk((A, p) => big(optCount(p, 19, .0051))), 'Volume of the last 3 minutes', live), c('v5', 'Statistics', 'Vol 5m', 62, onStk((A, p) => big(optCount(p, 19, .0087))), 'Volume of the last 5 minutes', live), c('v10', 'Statistics', 'Vol 10m', 62, onStk((A, p) => big(optCount(p, 19, .0169))), 'Volume of the last 10 minutes', live),
  c('apx', 'Statistics', 'Auction price', 76, onStk(() => NIL), 'Price the opening or closing auction would give', live), c('avl', 'Statistics', 'Auction volume', 82, onStk(() => NIL), 'Shares paired in the auction', live),
  c('imb', 'Statistics', 'Imbalance', 70, onStk(() => NIL), 'Shares without a match in the auction', live), c('rimb', 'Statistics', 'Reg. imbalance', 82, onStk(() => NIL), 'The exchange’s official imbalance', live),
  {id: 'beta', label: 'Beta', g: 'Risk', w: 56, num: true, v: p => p.beta, t: p => nn(p.beta), tip: 'Against SPY, counted by Keel from IB’s daily candles; IBKR has no beta'},
  {id: 'bwd', label: 'Beta-weighted delta', g: 'Risk', w: 130, num: true, live: true, v: p => p.betaWeightedDelta, t: p => (p.betaWeightedDelta == null ? D : F.n(p.betaWeightedDelta, 0) + ' SPY'), tip: 'The position’s delta in SPY shares, weighted by beta'},
  {id: 'delta', label: 'Position delta', g: 'Risk', w: 90, num: true, v: p => (isOpt(p) ? p.delta * p.qty * p.mult : p.qty), t: p => F.n(isOpt(p) ? p.delta * p.qty * p.mult : p.qty, 0), tip: 'Delta of the whole position: it moves like so many shares'},
  {id: 'gamma', label: 'Position gamma', g: 'Risk', w: 96, num: true, v: p => (isOpt(p) ? p.gamma * p.qty * p.mult : null), t: p => (isOpt(p) ? F.n(p.gamma * p.qty * p.mult, 2) : ''), tip: 'Gamma of the whole position'},
  {id: 'theta', label: 'Position theta', g: 'Risk', w: 90, num: true, v: p => (isOpt(p) ? p.theta * p.qty * p.mult : null), t: p => (isOpt(p) ? sg(p.theta * p.qty * p.mult) : ''), tip: 'What a day of time adds to or takes from the whole position'},
  {id: 'vega', label: 'Position vega', g: 'Risk', w: 90, num: true, v: p => (isOpt(p) ? p.vega * p.qty * p.mult : null), t: p => (isOpt(p) ? sg(p.vega * p.qty * p.mult) : ''), tip: 'What a point of volatility does to the whole position'},
  {id: 'mm', label: 'Maint. margin', g: 'Risk', w: 92, num: true, v: p => mm(p), t: p => nn(mm(p), 0), tip: 'Keel’s estimate, 25% of a stock and 20% of the underlying for a short option: IB sends no margin for a single position'},
  c('sht', 'Short selling', 'Shortable', 92, onStk((A, p) => T_(Y(p).shortable >= 3 ? 'Easy' : Y(p).shortable >= 2 ? 'To locate' : 'No')), 'Whether shares can be borrowed to sell short', text),
  c('shs', 'Short selling', 'Shortable shares', 92, onStk((A, p) => big(Y(p).shortableShares)), 'Shares available to sell short'),
  c('fee', 'Short selling', 'Borrow fee', 66, onStk((A, p) => [Y(p).feeRate, F.n(Y(p).feeRate, 2) + '%']), 'What borrowing the shares costs, a year'),
  c('und', 'Options', 'Underlying', 70, onOpt(txt(p => p.sym)), 'The stock behind the option', text), c('exp', 'Options', 'Expiry', 98, onOpt((A, p) => [p.dte, p.expiry.replace(/ (\d{4})$/, ', $1')]), 'Expiration day'),
  c('strike', 'Options', 'Strike', 62, onOpt((A, p) => num2(p.strike)), 'Strike price'), c('cp', 'Options', 'C/P', 44, onOpt(txt(p => (p.right === 'P' ? 'Put' : 'Call'))), 'Call or put', text),
  {id: 'dte', label: 'Days to last trade', g: 'Options', w: 114, num: true, f: onOpt((A, p) => [p.dte, String(p.dte)]), tip: 'Days until the last trading day'},
  {id: 'iv', label: 'IV', g: 'Options', w: 60, num: true, f: onOpt((A, p) => [Y(p).iv, F.n(Y(p).iv * (Y(p).iv < 2 ? 100 : 1), 1) + '%']), tip: 'Implied volatility of the option'},
  c('od', 'Options', 'Delta', 54, onOpt((A, p) => num2(p.delta)), 'Delta of one contract, per share', live), c('og', 'Options', 'Gamma', 58, onOpt((A, p) => [p.gamma, nn(p.gamma, 3)]), 'Gamma of one contract, per share', live),
  c('ot', 'Options', 'Theta', 54, onOpt((A, p) => num2(p.theta)), 'Theta of one contract, per share and day', live), c('ov', 'Options', 'Vega', 54, onOpt((A, p) => num2(p.vega)), 'Vega of one contract, per share and point of volatility', live),
  c('upx', 'Options', 'Und. price', 66, onOpt((A, p) => num2(p.underlyingLast)), 'Price of the underlying in IB’s option model', live), c('mod', 'Options', 'Model price', 74, onOpt((A, p) => num2(p.last + 0.02)), 'What IB’s option model says it is worth', live),
  c('pvd', 'Options', 'PV dividends', 80, onOpt(() => num2(0)), 'Present value of the dividends until expiration'), c('oi', 'Options', 'OI', 62, onOpt((A, p) => big(4218)), 'Open interest of the option'),
  c('mult', 'Options', 'Mult.', 48, onOpt((A, p) => [p.mult, String(p.mult)]), 'Shares behind one contract'), c('ltd', 'Options', 'Last trade', 118, onOpt((A, p) => [p.dte, F.dateTime(p.dte, 960, {style: 'short'})]), 'Last trading day and time'),
  c('nav', 'ETF', 'NAV', 62, onEtf((A, p) => num2(p.last * 0.9998)), 'Net asset value of the fund', live), c('navh', 'ETF', 'NAV high', 66, onEtf((A, p) => num2(A.q(p.sym).high * 0.9998)), 'Today’s highest net asset value', live), c('navl', 'ETF', 'NAV low', 66, onEtf((A, p) => num2(A.q(p.sym).low * 0.9998)), 'Today’s lowest net asset value', live),
  c('exch', 'Contract', 'Exchange', 70, txt(p => (isOpt(p) ? 'SMART' : Y(p).primaryExchange)), 'Where it is listed', text), c('cls', 'Contract', 'Class', 54, txt(p => (isOpt(p) ? p.sym : Y(p).primaryExchange === 'NASDAQ' ? 'NMS' : p.sym)), 'Trading class', text),
  c('loc', 'Contract', 'Local symbol', 150, txt(p => (isOpt(p) ? p.sym + '  261218P00340000' : p.sym)), 'The exchange’s own symbol', text), c('con', 'Contract', 'Con ID', 80, (A, p) => {const v = isOpt(p) ? 748120335 : Y(p).conId; return [v, String(v)];}, 'IBKR’s number of the contract'),
  c('ind', 'Contract', 'Industry', 110, onStk(txt(p => Y(p).industry)), 'Industry, as IBKR sorts it', text), c('cat', 'Contract', 'Category', 120, onStk(txt(p => Y(p).category)), 'Category within the industry', text), c('sub', 'Contract', 'Subcategory', 170, onStk(txt(p => Y(p).subcategory)), 'Subcategory within the industry', text),
  c('sty', 'Contract', 'Stock type', 76, onStk(txt(p => (etf(p) ? 'ETF' : 'Common'))), 'Common stock, ADR, ETF …', text), c('tick', 'Contract', 'Min tick', 58, (A, p) => num2(0.01), 'Smallest step of its price'),
  c('thr', 'Contract', 'Trading hours', 140, txt(p => (isOpt(p) ? F.span(0, 570, 0, 960, {sep: ' – ', collapse: false}) : F.span(-1, 1260, 0, 1200, {sep: ' – ', collapse: false}))), 'Today’s trading hours', text), c('rhr', 'Contract', 'Regular hours', 130, txt(() => F.span(0, 570, 0, 960, {sep: ' – ', collapse: false})), 'Today’s regular hours', text),
];
const CI = {}; COLS.forEach(x => {CI[x.id] = x;});
const DEF = ['sym', 'qty', 'avg', 'tc', 'last', 'day', 'unr', 'mv', 'pct', 'earn'];
const SCEN = [{id: 'sym'}, {id: 'qty'}, {id: 'last'}, {id: 'spx', label: 'Scenario price', w: 100, num: true}, {id: 'spnl', label: 'Scenario P&L', w: 100, num: true, pnl: true}, {id: 'share', label: 'Share of the move', w: 116, num: true}];
const colList = s => (s.cols || DEF).filter(id => CI[id]);
const colW = id => (id === 'ltm' && !F.isNY() ? 124 : Math.round(CI[id].w * (id === 'sym' ? 14 / 13 : 1.16))), widthOf = (s, id) => Math.max(colW(id), Math.min(640, (s.widths && s.widths[id]) || colW(id)));
// the column model's pure moves (tests use them)
const model = {
  move: (cols, id, to) => {const a = cols.filter(x => x !== id); to = Math.max(1, Math.min(a.length, to)); if (id === 'sym') return cols.slice(); a.splice(to, 0, id); return a;},
  hide: (cols, id) => (id === 'sym' ? cols.slice() : cols.filter(x => x !== id)),
  show: (cols, id) => (cols.includes(id) || !CI[id] ? cols.slice() : [...cols, id]),
  width: (id, w) => Math.max(colW(id), Math.min(640, Math.round(w))),
};
const qcell = (A, p, k) => {
  if (isOpt(p)) return D;
  const q = A.q(p.sym); if (!q) return D;
  return k === 'bid' ? nn(q.bid) : k === 'ask' ? nn(q.ask) : k === 'range' ? nn(q.low) + ' ' + D + ' ' + nn(q.high) : F.vol(q.volume);
};
const realBy = A => A.memo('pf.real', [KA.fills(A)], () => {const o = {}; const t = KA.fills(A).find(d => d.day === 0); (t ? t.rows : []).forEach(f => {if (f.realized != null) o[f.und || f.sym] = (o[f.und || f.sym] || 0) + f.realized;}); return o;});

const scen = A => (KA.parts.account && KA.parts.account.scenario ? KA.parts.account.scenario(A) : null);
const selIs = (A, kind, id) => {const s = A.st.sel; return !!s && s.kind === kind && s.id === id;};
const gate = A => A.can.trade;
const btn = (label, k, run, why, extra) => ({label, k, run: e => {if (e && e.stopPropagation) e.stopPropagation(); if (!why) run(e);}, cls: 'btn sm' + (why ? ' off' : '') + (extra || ''), why: why || ''});

// ---- Positions
const posActs = (A, p) => {
  const g = gate(A), why = g.ok ? '' : g.why, opt = isOpt(p), sym = p.sym, long = p.qty > 0;
  const chain = () => A.do.symbol(sym, {page: 'trade', view: 'options'}), oc = opt ? {expiryId: p.expiryId, strike: p.strike, right: p.right} : null; // an option row's Add and Reduce open the option ticket for its contract (r13/ORDER-WINDOW-TYPES.md 2.5)
  return [
    btn('Add', 'pf-add-' + p.id, opt ? () => A.do.ticket({sym, opt: oc, side: long ? 'BUY' : 'SELL'}) : () => A.do.ticket({sym, side: long ? 'BUY' : 'SELL'}), why),
    btn('Reduce', 'pf-red-' + p.id, opt ? () => A.do.ticket({sym, opt: oc, side: long ? 'SELL' : 'BUY'}) : () => A.do.ticket({sym, side: long ? 'SELL' : 'BUY', suggestQty: Math.min(100, Math.abs(p.qty))}), why),
    btn('Close…', 'pf-close-' + p.id, () => A.do.review({kind: 'close', positionId: p.id}), why),
    btn('Options', 'pf-opt-' + p.id, chain, ''),
  ];
};
const posMenu = (A, p) => e => {
  const g = gate(A), off = !g.ok, sym = p.sym, a = posActs(A, p), it = (x, label) => (off && x !== a[3] ? {label, off: true, why: g.why} : {label, run: () => x.run()});
  const os = p.orders || [];
  A.do.select('position', p.id);
  A.do.ctx(e, [it(a[0], 'Add to Position…'), it(a[1], 'Reduce Position…'), it(a[2], 'Close Position…')].concat(p.kind !== 'OPT' ? [] : [off ? {label: 'Exercise…', off: true, why: g.why} : p.qty > 0 ? {label: 'Exercise…', run: () => A.cmd('options.exercise', p.id)} : {label: 'Exercise…', off: true, why: 'Only a long option can be exercised: you are short this contract.'}],
    p.kind !== 'OPT' || p.qty <= 0 ? [] : [off ? {label: 'Do Not Exercise…', off: true, why: g.why} : {label: 'Do Not Exercise…', run: () => A.do.review({kind: 'exercise', positionId: p.id, action: 'lapse'})}], // the holder's choice, so a long option only
    [{sep: true},
    {label: 'Add Alert\u2026', run: () => A.cmd('alert', p.kind === 'OPT' ? {sym, subj: 'opt', pos: p.id} : {sym, subj: 'pos'})}, {sep: true},
    {label: 'Show ' + sym + ' on Chart', run: () => A.do.symbol(sym, {page: 'trade', view: 'chart'})}, {label: 'Open ' + sym + ' Option Chain', run: () => a[3].run()},
    os.length ? {label: 'Show Orders for ' + sym, run: () => A.put('portfolio', {tab: 'orders', symFilter: sym})} : {label: 'Show Orders for ' + sym, off: true, why: 'No working orders on ' + sym + '.'}, {sep: true}, {label: 'Make Card\u2026', run: () => A.cmd('makeCard')}]));
};
const NOPX = x => /^(MTL|MIDPRICE|REL|SNAP MID|SNAP MKT|MOC)$/.test(x.type) || (x.type === 'MKT'); // priced by the market: no distance
const trNow = (A, x) => {const q = A.q(x.sym), a = !x.trail || !q ? 0 : x.trail.amt > 0 ? +x.trail.amt : (q.last * (+x.trail.pct || 0)) / 100; return x.initStop > 0 ? +x.initStop : a ? Math.round((q.last + ((x.type === 'TRAIL MIT' ? x.side !== 'BUY' : x.side === 'BUY') ? a : -a)) * 100) / 100 : null;};
// the field a working order of each type is changed by in the Modify popover (review M2; the same map as the preview's inline Modify): key, label, value now; null: quantity only
const MODK = x => {const t = x.type, tp = x.trail && x.trail.pct != null && !(x.trail.amt > 0);
  return /^(MKT|MTL|MOC|SNAP MID|SNAP MKT)$/.test(t) ? {key: null, label: '', cur: null} : /^(MIT|LIT)$/.test(t) ? {key: 'stop', label: 'Trigger price', cur: x.stop} : /^TRAIL/.test(t) ? {key: 'trail', label: tp ? 'Trailing %' : 'Trailing amount', cur: x.trail ? (tp ? x.trail.pct : x.trail.amt) : null, pct: tp}
  : /^(MIDPRICE|REL)$/.test(t) ? {key: 'px', label: 'Price cap', cur: x.px} : {key: 'px', label: t === 'STP' ? 'Stop price' : 'Limit price', cur: x.px};};
const CHIP = x => ((KD.ORDER_MENU || []).find(e => e.id === (KD.entryOf ? KD.entryOf(x.type, x.tif) : x.type)) || {}).chip || x.type;
const lvlOf = (x, A) => (x.kind === 'opt' ? null : x.type === 'STP LMT' ? x.stop : /^(MIT|LIT)$/.test(x.type) ? x.stop : /^TRAIL/.test(x.type) ? (A ? trNow(A, x) : x.initStop) : NOPX(x) ? null : x.px);
const lvlDist = (x, A) => {const v = lvlOf(x, A), q = A && A.q(x.sym); if (v == null || !q || !q.last) return D; const d = (v / q.last - 1) * 100; return F.n(Math.abs(d), 1) + '% ' + (d < 0 ? 'below' : 'above') + ' last';};
// a short title that tells the types apart in a narrow column: the present words for limit, market and stop orders, the type's chip for the others ('Buy TRAIL LMT', 'Buy LIT · limit 182.50')
const titleOf = x => (/^(LMT|MKT|STP)$/.test(x.type) && x.tif !== 'OPG' ? x.title : (x.side === 'BUY' ? 'Buy ' : 'Sell ') + CHIP(x) + (/^(STP LMT|LIT|LMT)$/.test(x.type) && x.px != null ? ' · limit ' + nn(x.px) : x.type === 'LOC' ? ' ' + nn(x.px) : ''));
const pxCell = (x, A) => {const tn = /^TRAIL/.test(x.type) && A ? trNow(A, x) : null;
  if (x.type === 'STP LMT' || x.type === 'LIT') return nn(x.stop); // the stop or the trigger: the level that sets it off (the limit is in the title)
  return /^TRAIL/.test(x.type) ? (tn == null ? 'Trailing' : nn(tn)) : x.type === 'MIT' ? nn(x.stop) : /^SNAP/.test(x.type) ? 'Snap' : x.type === 'MIDPRICE' ? (x.px == null ? 'Mid' : 'Mid ≤ ' + nn(x.px)) : x.type === 'REL' ? (x.px == null ? 'Relative' : 'Rel ≤ ' + nn(x.px)) : x.type === 'MOC' ? 'At close' : x.px == null ? (x.tif === 'OPG' ? 'At open' : 'Market') : nn(x.px);};
// the order in one short sentence: "Sell 600 at 172.00 stop, GTC · 6.7% below"
const shortSentence = x => {
  const ty = x.type, w = ty === 'STP' ? ' stop' : ty === 'LMT' ? ' limit' : ty === 'STP LMT' ? ' stop limit' : ' ' + ty.toLowerCase();
  return (x.side === 'BUY' ? 'Buy ' : 'Sell ') + F.n(x.qty - (x.filled || 0), 0) + ' at ' + (x.px == null ? 'market' : nn(x.px) + w) + ', ' + x.tif + (x.distancePct == null ? '' : ' · ' + F.n(Math.abs(x.distancePct), 1) + '% ' + (x.distancePct < 0 ? 'below' : 'above'));
};
// the working orders of a position as Entry / Stop / Target (inline amend)
const legsOf = (p, os) => {
  const out = p.qty > 0 ? 'SELL' : 'BUY', L = {entry: [], stop: [], target: []};
  os.forEach(x => (x.side !== out ? L.entry : /^(STP|TRAIL)/.test(x.type) ? L.stop : L.target).push(x));
  for (const k in L) L[k].sort((a, b) => Math.abs((a.px || 0) - p.last) - Math.abs((b.px || 0) - p.last));
  return L;
};
const ECOL = {entry: {id: 'entry', label: 'Entry', w: 148, num: true}, stop: {id: 'stop', label: 'Stop', w: 148, num: true}, target: {id: 'target', label: 'Target', w: 148, num: true}};
// a typed price: a number, bid, ask, last, or +1% / -2% of the cell's price
const parsePx = (t, q, base) => {
  t = String(t).trim().toLowerCase().replace(M, '-').replace(/,/g, '');
  if (q && (t === 'bid' || t === 'ask' || t === 'last')) return q[t];
  const m = /^([+-]\d+(\.\d+)?)%$/.exec(t); if (m && base) return Math.round(base * (1 + +m[1] / 100) * 100) / 100;
  const v = parseFloat(t); return isFinite(v) && v > 0 ? Math.round(v * 100) / 100 : null;
};
const qtyWords = (p, t) => {const n = parseInt(String(t).replace(/,/g, ''), 10); if (!(n >= 0) || n === Math.abs(p.qty)) return {ok: false, text: 'Type the quantity you want to hold.'}; const d = n - Math.abs(p.qty), long = p.qty > 0, buy = long ? d > 0 : d < 0; return {ok: true, n: Math.abs(d), side: buy ? 'BUY' : 'SELL', text: (buy ? 'Buy ' : 'Sell ') + F.n(Math.abs(d), 0) + ' to reach ' + F.n(n, 0) + ' (Return parks a draft)'};};
const setCols = (A, patch, text) => {const s = A.st.portfolio, prev = {cols: s.cols, widths: s.widths, pins: s.pins}; A.put('portfolio', patch); A.do.note({where: 'columns', text, undo: {label: 'Undo Column Change', run: () => A.put('portfolio', prev)}});};
const sortVal = (A, id, p) => {const c = CI[id]; if (!c) return 0; if (c.f) {const x = c.f(A, p); return x ? x[0] : null;} if (c.q) {const q = isOpt(p) ? null : A.q(p.sym); return !q ? -Infinity : id === 'range' ? q.high : id === 'vol' ? q.volume : q[c.q];} if (id === 'tc') {const x = costs(A)[p.id]; return x && x.ok ? x.v : null;} return id === 'sym' ? p.sym : c.v ? c.v(p) : 0;};
const SUM = {day: 1, unr: 1, mv: 1, pct: 1, cost: 1, bwd: 1, delta: 1, gamma: 1, theta: 1, vega: 1, mm: 1};
// the rows of Positions; also used by the list fragment
const positions = (A, o, s) => {
  const P = KA.positions(A), sc = scen(A), st = A.st, frz = !st.conn.up && !st.replay.on, real = realBy(A), tc = costs(A), ed = !!o.edit && !sc, sent = o.wording === 'sentence' && !sc;
  const avail = o.w ? o.w - 8 : 0, fit = colList(s).slice(); if (!s.cols && avail) ['earn', 'pct', 'mv', 'tc'].forEach(x => {if (fit.reduce((a, id) => a + colW(id), 0) > avail) fit.splice(fit.indexOf(x), 1);});
  const base = sc ? SCEN : fit.map(id => CI[id]), cols = ed ? [base[0], base[1], ECOL.entry, ECOL.stop, ECOL.target].concat(base.slice(2)) : base;
  const OR = ed ? KA.orders(A) : null;
  return A.memo('pf.pos' + (ed ? 'e' : '') + (sent ? 's' : ''), [P, sc, st.sel, s.cols, s.widths, s.pins, s.resizing, s.filter, s.sort, s.hold, s.drag, s.cell, s.edit, frz, A.can.trade, real, tc, o.w, OR, ed && st.draft, ed && st.parked, F.timeKey()], () => {
    const baseWs = cols.map(c => (sc || ECOL[c.id] ? (c.w ? Math.round(c.w * 1.16) : colW(c.id)) : colW(c.id)));
    const ws = cols.map((c, i) => (sc || ECOL[c.id] ? baseWs[i] : widthOf(s, c.id)));
    const user = cols.map(c => !sc && !ECOL[c.id] && s.widths && s.widths[c.id] != null);
    const pins = !sc && s.pins && s.pins.w && (!avail || Math.abs((s.pins.avail || 0) - avail) <= 2) ? s.pins.w : null;
    const pinned = cols.map((c, i) => !user[i] && pins && pins[c.id] != null);
    const pinW = cols.map((c, i) => (pinned[i] ? Math.max(baseWs[i], pins[c.id]) : ws[i]));
    const hardW = ws.reduce((a, b) => a + b, 0), withPinsW = pinW.reduce((a, b) => a + b, 0);
    const hasFree = cols.some((c, i) => !user[i] && !pinned[i]);
    let tmpl, minW;
    if (avail > 0 && hardW >= avail && !pins) {tmpl = ws.map(w => w + 'px').join(' '); minW = hardW + 8;}
    else if (pins) {
      tmpl = hasFree ? cols.map((c, i) => (user[i] || pinned[i] ? pinW[i] + 'px' : 'minmax(' + baseWs[i] + 'px,' + baseWs[i] + 'fr)')).join(' ')
        : cols.map((c, i) => (i < cols.length - 1 ? pinW[i] + 'px' : 'minmax(' + pinW[i] + 'px,1fr)')).join(' ');
      minW = Math.max(hardW, withPinsW) + 8;
    } else if (hasFree) {tmpl = cols.map((c, i) => (user[i] ? ws[i] + 'px' : 'minmax(' + baseWs[i] + 'px,' + baseWs[i] + 'fr)')).join(' '); minW = hardW + 8;}
    else {tmpl = ws.map(w => 'minmax(' + w + 'px,' + w + 'fr)').join(' '); minW = hardW + 8;}
    const sort = !sc && s.sort && CI[s.sort.key] ? s.sort : null, dr = s.drag;
    const head = cols.map((c, i) => {const d = CI[c.id], id = c.id, movable = !sc && !ECOL[id] && id !== 'sym', srt = sort && sort.key === id;
      return {k: 'pf-th-' + id, col: id, label: c.label || d.label, cls: 'th pf-th' + (c.num || (d && d.num) ? ' num' : '') + (i ? '' : ' pf-pin') + (srt ? ' sort ' + sort.dir : '') + (dr && dr.id === id ? ' pf-src' : ''),
        tip: (d && d.tip) || (sc || ECOL[id] ? '' : 'Sort by ' + (c.label || d.label)), grip: movable || id === 'sym' && !sc, press: sc || ECOL[id] ? null : e => headPress(A, e, id), gripPress: e => gripPress(A, e, id), gripReset: e => {e.stopPropagation(); if (s.widths[id] != null || (s.pins && s.pins.w && s.pins.w[id] != null)) {const nw = {...s.widths}; delete nw[id]; setCols(A, {widths: nw, pins: null}, (c.label || d.label) + ' is back to its default width.');}}};});
    const sr = {}; if (sc) sc.rows.forEach(r => {sr[r.id] = r;});
    const cell = (c, p, i) => {
      const src = dr && dr.id === c.id ? ' pf-src' : '';
      if (sc) {const r = sr[p.id];
        if (c.id === 'spx') return {t: r && r.price != null ? nn(r.price) : D, cls: 'num'};
        if (c.id === 'spnl') return {t: r ? sg(r.pnl) : D, cls: 'num' + pc(r && r.pnl)};
        if (c.id === 'share') return {t: r ? F.n(r.share, 1) + '%' : D, cls: 'num'};}
      const d = CI[c.id];
      if (d.id === 'real') {const v = real[p.sym]; return {t: v == null || isOpt(p) ? D : sg(v), cls: 'num' + pc(v) + src};}
      if (d.id === 'tc') {const x = tc[p.id]; return {t: x ? x.text : D, tip: x ? x.why : '', cls: 'num' + (x && x.ok ? '' : ' muted') + src};}
      if (d.f) {const x = d.f(A, p); return {t: x ? x[1] : '', cls: (d.num ? 'num' : 'pf-tx') + (d.pnl && x ? pc(x[0]) : '') + (d.live && frz ? ' pf-fz' : '') + src};}
      const t = d.q ? qcell(A, p, d.q) : d.t(p), v = d.v ? d.v(p) : null;
      return {t, cls: 'num' + (d.pnl ? pc(v) : '') + (d.live && frz ? ' pf-fz' : '') + src};
    };
    const plain = x => ({plain: true, editing: false, pend: false, more: '', hasMore: false, pick: null, dbl: null, ...x});
    const ecell = (p, col, list, i) => {
      const x = list[0], on = s.cell && s.cell.pid === p.id && s.cell.col === col, editing = on && s.edit && s.edit.pid === p.id && s.edit.col === col;
      const pend = x && x.pending && (x.pending.px || x.pending.stop);
      return {k: 'c' + i, t: x ? nn(x.px) : '', cls: 'num pf-ec' + (on ? ' pf-csel' : ''), plain: !editing && !pend, editing, pend: !editing && !!pend, from: x ? nn(x.px) : '', to: pend ? nn(pend) : '',
        drop: e => {e.stopPropagation(); A.do.pending(x.id, null);}, review: e => {e.stopPropagation(); A.do.review({kind: 'modify', orderId: x.id});},
        more: list.length > 1 ? '+' + (list.length - 1) : '', hasMore: list.length > 1, tip: x ? x.lineLabel + (list.length > 1 ? ' and ' + (list.length - 1) + ' more' : '') : 'Double-click to add ' + (col === 'entry' ? 'an ' : 'a ') + col + ' order (parked as a draft)',
        text: editing ? s.edit.text : '', type: ev => A.put('portfolio', {edit: {...A.st.portfolio.edit, text: ev.target.value}}), keys: ev => editKey(A, ev, p, col),
        pick: ev => {ev.stopPropagation(); A.do.select('position', p.id); A.put('portfolio', {cell: {pid: p.id, col}});}, dbl: ev => {ev.stopPropagation(); startEdit(A, p, col, ev.currentTarget);}};
    };
    const rowOf = (p, sub) => {
      const os = p.orders || [], first = os[0], on = selIs(A, 'position', p.id), dl = KD.SY[p.sym] && KD.SY[p.sym].dataType === 'delayed';
      const L = ed ? legsOf(p, os) : null;
      const cells = cols.slice(1).map((c, i) => (ed && ECOL[c.id] ? ecell(p, c.id, L[c.id], i) : ed && c.id === 'qty' ? qcellEdit(A, s, p, i, cell(c, p, i)) : plain({k: 'c' + i, ...cell(c, p, i)})));
      return {k: 'pf-p-' + p.id, sub: false, total: false, line: true, l2: false, cls: 'tr pf-tr' + (on ? ' on' : '') + (sub ? ' pf-child' : ''),
        sym: isOpt(p) ? optName(p) : p.sym, name: isOpt(p) ? p.longLabel || p.name : p.name, delayed: dl, hasChip: !!first && !sent && !ed, tag: '', hasTag: false,
        chip: first ? first.title : '', chipMore: os.length > 1 ? '+' + (os.length - 1) : '', hasMore: os.length > 1, chipTip: first ? 'Show the working orders on ' + p.sym + ': ' + os.map(x => x.lineLabel).join(', ') : '',
        openChip: e => {e.stopPropagation(); A.put('portfolio', {tab: 'orders', symFilter: p.sym}); A.do.select('order', first.id);},
        cells, acts: sc ? [] : posActs(A, p), hasActs: !sc,
        pick: () => {A.do.select('position', p.id); if (s.cell && s.cell.pid !== p.id) A.put('portfolio', {cell: null, edit: null});}, dbl: () => A.do.symbol(p.sym, {page: 'trade'}), menu: posMenu(A, p)};
    };
    const want = p => s.filter === 'stocks' ? !isOpt(p) : s.filter === 'options' ? isOpt(p) : true;
    let groups = [];
    const by = {};
    P.filter(want).forEach(p => {if (!by[p.sym]) {by[p.sym] = []; groups.push(p.sym);} by[p.sym].push(p);});
    if (sort) {
      const gv = g => {const L = by[g]; return SUM[sort.key] ? L.reduce((a, p) => a + (+sortVal(A, sort.key, p) || 0), 0) : sortVal(A, sort.key, (sort.key === 'tc' && L.find(p => !isOpt(p))) || L[0]);};
      const V = {}; groups.forEach(g => {V[g] = gv(g);});
      groups = groups.slice().sort((a, b) => (V[a] === null || V[b] === null ? (V[a] === null) - (V[b] === null) : 0) || (V[a] < V[b] ? -1 : V[a] > V[b] ? 1 : 0) * (sort.dir === 'desc' ? -1 : 1));
      if (s.hold && CI[sort.key].live) {const ix = g => {const i = s.hold.indexOf(g); return i < 0 ? 1e6 : i;}; groups = groups.slice().sort((a, b) => ix(a) - ix(b));}
    }
    const rows = [];
    const totRow = (k, label, T, cls) => ({k, sub: true, total: cls === 'tot', line: false, l2: false, cls: 'tr pf-' + cls, sym: label, cells: cols.slice(1).map((c, i) => {const id = c.id, v = id === 'day' ? T.dayPnl : id === 'unr' ? T.unrealized : id === 'mv' ? T.marketValue : id === 'pct' ? T.pctNetLiq : id === 'bwd' ? T.betaWeightedDelta : id === 'spnl' ? T.spnl : null;
      return {k: 'c' + i, t: v == null ? '' : id === 'pct' ? F.n(v, 1) + '%' : id === 'bwd' ? F.n(v, 0) + ' SPY' : id === 'mv' ? nn(v) : sg(v), cls: 'num' + (id === 'day' || id === 'unr' || id === 'spnl' ? pc(v) : '') + (frz && v != null && id !== 'spnl' ? ' pf-fz' : '')};})});
    const spnl = L => (sc ? L.reduce((a, p) => a + ((sr[p.id] && sr[p.id].pnl) || 0), 0) : null);
    const groupRow = (k, label) => ({k, sub: false, total: false, line: false, l2: false, grp: true, sym: label});
    // edit mode: the pencilled new orders on top
    if (ed) {
      const drafts = [st.draft].concat(Object.keys(st.parked || {}).map(k => st.parked[k])).filter(Boolean);
      if (drafts.length) {rows.push(groupRow('pf-g-pend', 'Pending: drafts not yet sent'));
        drafts.forEach(d => {const isOpen = st.draft && st.draft.id === d.id, stp = /^STP/.test(d.type), px = d.entry;
          rows.push({k: 'pf-dr-' + d.sym, sub: false, total: false, line: true, l2: false, cls: 'tr pf-tr pf-pend' + (selIs(A, 'draft', d.sym) ? ' on' : ''), sym: d.sym, name: isOpen ? 'The open draft' : 'A parked draft', hasChip: false, delayed: false, tag: 'pending', hasTag: true,
            cells: cols.slice(1).map((c, i) => plain({k: 'c' + i, t: c.id === 'qty' ? (d.side === 'BUY' ? '+' : M) + F.n(d.qty || 0, 0) : c.id === 'entry' ? (!stp && px ? nn(px) : '') : c.id === 'stop' ? (stp && px ? nn(px) : d.stop ? nn(d.stop) : '') : c.id === 'target' ? (d.target ? nn(d.target) : '') : '', cls: 'num'})),
            acts: [btn('Resume', 'pf-res-' + d.sym, () => A.do.resume(d.sym), ''), btn('Discard', 'pf-dis-' + d.sym, () => A.do.discard(d.sym), '')], hasActs: true,
            pick: () => A.do.select('draft', d.sym), dbl: () => A.do.resume(d.sym), menu: e => {A.do.select('draft', d.sym); A.do.ctx(e, [{label: 'Resume Draft', run: () => A.do.resume(d.sym)}, {label: 'Discard Draft', run: () => A.do.discard(d.sym)}]);}});});}
    }
    groups.forEach(g => {const L = by[g]; L.forEach(p => {rows.push(rowOf(p, L.length > 1));
      if (sent) (p.orders || []).forEach(x => rows.push({k: 'pf-s-' + x.id, sub: false, total: false, line: false, l2: true, cls: 'pf-l2' + (selIs(A, 'order', x.id) ? ' on' : ''), text: shortSentence(x), tip: x.sentence, pick: () => A.do.select('order', x.id), menu: ordMenu(A, x), dbl: e => modify(A, x, e)}));});
      if (L.length > 1) rows.push(totRow('pf-sub-' + g, g + ' subtotal', {...KD.totals(L), spnl: spnl(L)}, 'subt'));});
    if (ed) {
      const held = {}; P.forEach(p => {held[p.sym] = 1;});
      const lone = OR.filter(x => !held[x.sym] && x.status !== 'Inactive');
      if (lone.length) {rows.push(groupRow('pf-g-lone', 'Working, no position'));
        lone.forEach(x => {const stp = /^STP/.test(x.type), buy = x.side === 'BUY';
          rows.push({k: 'pf-w-' + x.id, sub: false, total: false, line: true, l2: false, cls: 'tr pf-tr' + (selIs(A, 'order', x.id) ? ' on' : ''), sym: x.sym, name: x.sentence, hasChip: false, delayed: false, tag: x.title, hasTag: true,
            cells: cols.slice(1).map((c, i) => plain({k: 'c' + i, t: c.id === 'qty' ? (buy ? '+' : M) + F.n(x.qty, 0) : c.id === 'entry' ? (!stp ? nn(x.px) : '') : c.id === 'stop' ? (stp ? nn(x.px) : '') : '', cls: 'num'})),
            acts: [btn('Modify…', 'pf-wm-' + x.id, e => modify(A, x, e), x.can.modify ? '' : x.why), btn('Cancel…', 'pf-wc-' + x.id, () => A.do.askCancel(x.id), x.can.cancel ? '' : x.why)], hasActs: true,
            pick: () => A.do.select('order', x.id), dbl: e => modify(A, x, e), menu: ordMenu(A, x)});});}
    }
    const shown = groups.reduce((a, g) => a.concat(by[g]), []);
    const T = {...KD.totals(shown), spnl: spnl(shown)};
    return {tblCls: 'tbl hover pf-tbl' + (s.drag || s.resizing ? ' pf-busy' : ''), tblStyle: '--cols: ' + tmpl + '; min-width: ' + minW + 'px', head, rows, groups, total: totRow('pf-total', 'Total · ' + shown.length + (shown.length === 1 ? ' position' : ' positions'), T, 'tot'), ids: shown.map(p => p.id), empty: !shown.length,
      emptyText: P.length ? 'No ' + (s.filter === 'options' ? 'option' : 'stock') + ' positions. Choose All to see the others.' : 'No positions yet. Positions appear here when an order fills.',
      live: !!(sort && CI[sort.key].live), drag: dr ? {on: true, chip: 'left: ' + dr.x + 'px', line: 'left: ' + dr.lineX + 'px', label: (CI[dr.id] || {}).label || ''} : {on: false},
      enter: () => {if (sort && CI[sort.key].live && !A.st.portfolio.hold) A.put('portfolio', {hold: groups});}, leave: () => {if (A.st.portfolio.hold) A.put('portfolio', {hold: null});}};
  });
};
const qcellEdit = (A, s, p, i, base) => {
  const on = s.cell && s.cell.pid === p.id && s.cell.col === 'qty', editing = on && s.edit && s.edit.pid === p.id && s.edit.col === 'qty';
  return {k: 'c' + i, ...base, cls: base.cls + ' pf-ec' + (on ? ' pf-csel' : ''), plain: !editing, editing, pend: false, from: '', to: '', more: '', hasMore: false, tip: isOpt(p) ? '' : 'Double-click to change the quantity (parked as a draft)',
    text: editing ? s.edit.text : '', type: ev => A.put('portfolio', {edit: {...A.st.portfolio.edit, text: ev.target.value}}), keys: ev => editKey(A, ev, p, 'qty'),
    pick: ev => {ev.stopPropagation(); A.do.select('position', p.id); A.put('portfolio', {cell: {pid: p.id, col: 'qty'}});}, dbl: ev => {ev.stopPropagation(); startEdit(A, p, 'qty', ev.currentTarget);}};
};
// the field takes the keyboard when it appears (el: the cell, or the row's scroller for Return)
const focusIn = (A, el) => {if (el && el.querySelector) A.after('pf.focus', 0, () => {const i = el.querySelector('[data-k=pf-cell-in]'); if (i) {i.focus(); i.select();}});};
const startEdit = (A, p, col, el) => {
  if (isOpt(p) && col === 'qty') return false;
  const L = legsOf(p, p.orders || []), x = col === 'qty' ? null : L[col][0];
  A.do.select('position', p.id);
  A.put('portfolio', {cell: {pid: p.id, col}, edit: {pid: p.id, col, text: col === 'qty' ? String(Math.abs(p.qty)) : x ? (x.pending && x.pending.px ? x.pending.px : x.px).toFixed(2) : ''}});
  focusIn(A, el || (typeof document !== 'undefined' && document.activeElement && document.activeElement.closest ? document.activeElement.closest('.pf-scroll') : null));
  return true;
};
const commitEdit = (A, p, col) => {
  const s = A.st.portfolio, t = s.edit ? s.edit.text : '', long = p.qty > 0, q = A.q(p.sym);
  A.put('portfolio', {edit: null});
  if (col === 'qty') {const w = qtyWords(p, t); if (!w.ok) return false; A.do.ticket({sym: p.sym, side: w.side, qty: w.n}); A.do.closeTicket(); A.do.note({where: 'orders', text: 'Parked a draft: ' + (w.side === 'BUY' ? 'Buy ' : 'Sell ') + F.n(w.n, 0) + ' ' + p.sym + '. It shows under Pending; nothing was sent.'}); return true;}
  const L = legsOf(p, p.orders || []), x = L[col][0], v = parsePx(t, q, x ? x.px : p.last);
  if (!v) {A.do.note({where: 'orders', text: 'Type a price, or bid, ask, last or a percentage such as +1%.', kind: 'warn'}); return false;}
  if (x) {if (v === x.px) return false; A.do.pending(x.id, {px: v}); return true;}
  const side = col === 'entry' ? (long ? 'BUY' : 'SELL') : long ? 'SELL' : 'BUY';
  A.do.ticket({sym: p.sym, side, type: col === 'stop' ? 'STP' : 'LMT', qty: col === 'entry' ? 100 : Math.abs(p.qty), entry: v}); A.do.closeTicket();
  A.do.note({where: 'orders', text: 'Parked a draft: ' + (side === 'BUY' ? 'Buy ' : 'Sell ') + p.sym + ' ' + (col === 'stop' ? 'stop ' : 'limit ') + nn(v) + '. It shows under Pending; nothing was sent.'});
  return true;
};
const editKey = (A, e, p, col) => {
  const k = e.key;
  if (k === 'Escape') {e.preventDefault(); e.stopPropagation(); A.put('portfolio', {edit: null}); return;}
  if (k === 'Enter') {e.preventDefault(); e.stopPropagation(); commitEdit(A, p, col); return;}
  if (k !== 'ArrowUp' && k !== 'ArrowDown') return;
  e.preventDefault();
  const t = A.st.portfolio.edit.text, st = (k === 'ArrowUp' ? 1 : -1) * (e.shiftKey ? 10 : 1);
  if (col === 'qty') {A.put('portfolio', {edit: {...A.st.portfolio.edit, text: String(Math.max(0, (parseInt(t, 10) || 0) + st))}}); return;}
  const v = parsePx(t, A.q(p.sym), p.last) || p.last;
  A.put('portfolio', {edit: {...A.st.portfolio.edit, text: (Math.round((v + st * 0.01) * 100) / 100).toFixed(2)}});
};
// header: a press that does not move sorts; a drag past 4 px moves the column; the edge resizes
const sortClick = (A, id) => {const s = A.st.portfolio.sort, n = !s || s.key !== id ? {key: id, dir: 'asc'} : s.dir === 'asc' ? {key: id, dir: 'desc'} : null; A.put('portfolio', {sort: n, hold: null});};
const headPress = (A, e, id) => {
  const head = e.currentTarget.parentElement, sc = e.currentTarget.closest('.pf-scroll'), k0 = head.getBoundingClientRect().width / head.offsetWidth;
  const geo = () => {const hr = head.getBoundingClientRect(); return [...head.children].filter(x => x.getAttribute('data-col')).map(x => {const r = x.getBoundingClientRect(); return {id: x.getAttribute('data-col'), l: (r.left - hr.left) / k0, r: (r.right - hr.left) / k0};});};
  A.drag(e, {threshold: 4,
    move: p => {
      if (id === 'sym') return;
      if (sc) {const r = sc.getBoundingClientRect(); if (p.e.clientX > r.right - 32) sc.scrollLeft += 14; else if (p.e.clientX < r.left + 32) sc.scrollLeft -= 14;}
      const hr = head.getBoundingClientRect(), x = (p.e.clientX - hr.left) / k0, G = geo().filter(c => c.id !== id && CI[c.id]);
      let to = G.filter(c => (c.l + c.r) / 2 < x).length; to = Math.max(1, to);
      const lineX = to < G.length ? G[to].l : G[G.length - 1].r, chipX = Math.max(4, Math.min(Math.round(hr.width / k0 - 60), Math.round(x - 30)));
      A.put('portfolio', {drag: {id, x: chipX, to, lineX: Math.round(lineX)}});
    },
    end: r => {const d = A.st.portfolio.drag; A.put('portfolio', {drag: null}); if (!r.moved) {if (!r.cancelled) sortClick(A, id); return;} if (r.cancelled || !d) return;
      const s = A.st.portfolio, cols = colList(s), n = model.move(cols, id, d.to); if (n.join() !== cols.join()) setCols(A, {cols: n, pins: null}, 'Moved ' + CI[id].label + '.');}});
};
const gripPress = (A, e, id) => {
  e.stopPropagation();
  const s = A.st.portfolio, head = e.currentTarget.closest('.pf-head'), prev = s.widths, prevP = s.pins;
  const hr = head ? head.getBoundingClientRect() : null, k0 = hr && head.offsetWidth ? hr.width / head.offsetWidth : 1;
  const ths = head ? [...head.children].filter(x => x.getAttribute('data-col')) : [];
  const curW = {}; ths.forEach(x => {curW[x.getAttribute('data-col')] = Math.round((x.getBoundingClientRect().width / k0) * 10) / 10;});
  const idx = ths.findIndex(x => x.getAttribute('data-col') === id), w0 = curW[id] || widthOf(s, id), availNow = hr ? Math.round(hr.width / k0 - 8) : 0;
  const leftPins = {}; for (let j = 0; j < idx; j++) {const cid = ths[j].getAttribute('data-col'); if (s.widths[cid] == null && curW[cid]) leftPins[cid] = curW[cid];}
  const nextPins = {w: leftPins, avail: availNow};
  A.drag(e, {threshold: 1, cursor: 'col-resize',
    start: () => A.put('portfolio', {resizing: true}),
    move: p => A.put('portfolio', {widths: {...A.st.portfolio.widths, [id]: model.width(id, w0 + p.dx)}, pins: nextPins}),
    end: r => {
      if (r.cancelled) A.put('portfolio', {widths: prev, pins: prevP, resizing: false});
      else if (r.moved) {const now = A.st.portfolio.widths; A.put('portfolio', {widths: prev, pins: prevP, resizing: false}); setCols(A, {widths: now, pins: nextPins}, CI[id].label + ' is ' + widthOf({...A.st.portfolio, widths: now}, id) + ' px wide.');}
      else A.put('portfolio', {resizing: false});
    }});
};
// the column chooser (popover portfolio.columns)
const chooser = (A, s) => {
  const p = A.st.ui.pop; if (!p || p.id !== 'portfolio.columns') return {on: false};
  const cols = colList(s), cd = s.cdrag;
  const shown = cols.map((id, i) => ({k: 'pf-cc-' + id, label: CI[id].label, pin: id === 'sym', free: id !== 'sym', cls: 'pf-cc' + (cd && cd.id === id ? ' pf-cc-drag' : ''), style: cd && cd.id === id ? 'transform: translateY(' + cd.dy + 'px)' : '',
    hide: () => setCols(A, {cols: model.hide(colList(A.st.portfolio), id)}, CI[id].label + ' is hidden.'),
    grip: e => A.drag(e, {threshold: 3, move: q => A.put('portfolio', {cdrag: {id, dy: q.dy}}), end: r => {A.put('portfolio', {cdrag: null}); if (!r.moved || r.cancelled) return; const c = colList(A.st.portfolio), to = Math.max(1, Math.min(c.length - 1, i + Math.round(r.dy / 30))); if (to !== i) setCols(A, {cols: model.move(c, id, to)}, 'Moved ' + CI[id].label + '.');}}),
    up: () => i > 1 && setCols(A, {cols: model.move(colList(A.st.portfolio), id, i - 1)}, 'Moved ' + CI[id].label + '.'), down: () => i < cols.length - 1 && setCols(A, {cols: model.move(colList(A.st.portfolio), id, i + 1)}, 'Moved ' + CI[id].label + '.')}));
  const find = String(s.cq || '').trim().toLowerCase(), hit = x => !find || x.label.toLowerCase().includes(find) || String(x.tip || '').toLowerCase().includes(find), add = id => setCols(A, {cols: model.show(colList(A.st.portfolio), id)}, CI[id].label + ' is shown.');
  const groups = GROUPS.map(g => ({k: 'pf-cg-' + g.replace(/\W/g, ''), label: g, items: COLS.filter(x => x.g === g && !cols.includes(x.id) && hit(x)).map(x => ({k: 'pf-ca-' + x.id, label: x.label, tip: x.tip || '', add: () => add(x.id)}))})).filter(g => g.items.length);
  const there = find && !groups.length ? COLS.filter(x => cols.includes(x.id) && hit(x)) : [], first = groups.length ? groups[0].items[0] : null;
  return {on: true, ...KA.place(A, {w: 600, h: 560}, {side: 'bottom', align: 'end'}), shown, groups, none: !groups.length, noneText: there.length ? there[0].label + ' is shown already.' : find ? 'No column with this name.' : 'Every column is shown.',
    find: s.cq || '', typeFind: e => A.put('portfolio', {cq: e.target.value}), keyFind: e => {if (e.key === 'Enter' && find && first) {e.preventDefault(); e.stopPropagation(); first.add();}},
    reset: () => setCols(A, {cols: null, widths: {}, pins: null}, 'Columns are back to the default order and widths.'), isDefault: !s.cols && !Object.keys(s.widths).some(k => s.widths[k]), done: () => A.do.close('pop'), note: KA.note(A, 'columns')};
};
// ---- Orders
// IB marks the mock data never produces (shown with the demo's "IB marks" switch; listed in the guide as mock-only)
const OUTSIDE = 'Placed in another app. Keel can only cancel it with Cancel all.';
const MOCK = {o2: {note: x => 'IBKR capped this order\u2019s price at ' + nn(Math.round(x.px * 0.9985 * 100) / 100) + '; it may not fill'}, o3: {note: () => 'Held: IBKR is locating shares to borrow'}, o4: {other: true}};
const FILLMARK = {liq: 'Liquidated by IBKR', rev: 'Price may be revised by IBKR'};
const distWords = o => (o.distancePct == null ? D : F.n(Math.abs(o.distancePct), 1) + '% ' + (o.distancePct < 0 ? 'below' : 'above') + ' last');
const ordMenu = (A, o) => e => {
  const row = e && e.currentTarget; // the form opens beside the row the menu belongs to
  A.do.select('order', o.id);
  A.do.ctx(e, [o.can.modify ? {label: 'Modify…', run: () => modify(A, o, row)} : {label: 'Modify…', off: true, why: o.why},
    o.can.cancel ? {label: 'Cancel Order…', run: () => A.do.askCancel(o.id)} : {label: 'Cancel Order…', off: true, why: o.why},
    {sep: true}, {label: 'Add Alert\u2026', run: () => A.cmd('alert', {sym: o.sym, subj: KA.positions(A).some(p => p.kind !== 'OPT' && p.sym === o.sym) ? 'pos' : 'sym'})},
    {label: 'Show on Chart', run: () => A.do.symbol(o.sym, {page: 'trade', view: 'chart'})}, {label: 'Show Only ' + o.sym, run: () => A.put('portfolio', {symFilter: o.sym})}]);
};
const modify = (A, o, e) => {
  if (o.pending) return A.do.review({kind: 'modify', orderId: o.id});
  const mf = MODK(o); A.put('portfolio', {modPx: mf.key == null || mf.cur == null ? '' : F.n(mf.cur, 2).replace(/,/g, ''), modQty: String(o.qty)});
  // beside what was pressed (a button, a row; an element that has left the page falls back to the middle), with the price ready for typing (review of 2026-12-20)
  const el = e && (e.currentTarget || e), at = el && el.getBoundingClientRect && (el.isConnected !== false) ? el : null;
  const r = A.do.pop('portfolio.modify', at || {x: 700, y: 400, w: 10, h: 10}, o.id);
  if (r) A.after('portfolio.modfocus', 60, () => {const f = typeof document !== 'undefined' && document.querySelector('[data-k=pf-mod-px]'); if (f) {f.focus(); f.select();}});
  return r;
};
// Done today: today's fills and cancellations and the rejected orders, newest first (shared by Orders and the working fragment)
const doneToday = A => {
  const st = A.st, O = KA.orders(A), FL = KA.fills(A), C = KA.cancelled(A);
  return A.memo('pf.done', [O, FL, C, st.sel, F.timeKey()], () => {
    const today = FL.find(d => d.day === 0), ct = C.find(d => d.day === 0), done = [];
    (today ? today.rows : []).forEach(r => done.push({id: r.id, min: r.day * 1440 + r.minute, kind: 'fill', title: r.side === 'BOT' ? 'Bought' : 'Sold', qty: F.n(r.qty, 0), sym: r.opt && r.opt.label ? r.opt.label : r.und || r.sym, px: nn(r.px), state: 'Filled', note: 'Filled · ' + (r.venue || ''), day: r.day, minute: r.minute}));
    (ct ? ct.rows : []).forEach(r => done.push({id: r.id, min: r.day * 1440 + r.minute, kind: 'cancel', title: r.title || (r.side === 'BUY' ? 'Buy ' : 'Sell ') + (r.type === 'LMT' ? 'limit ' : r.type === 'STP' ? 'stop ' : '') + nn(r.px), qty: F.n(r.qty, 0), sym: r.sym, px: nn(r.px), state: 'Cancelled', note: r.reason || '', day: r.day, minute: r.minute}));
    O.filter(x => x.status === 'Inactive').forEach(x => done.push({id: x.id, min: 1e9, kind: 'order', title: x.title, qty: F.n(x.qty, 0), sym: x.sym, px: nn(x.px), state: 'Rejected', note: x.stateNote, rej: true, day: 0, minute: null}));
    done.sort((a, b) => b.min - a.min);
    return done.map(d => {const on = selIs(A, d.kind, d.id), replay = () => A.do.replay(d.day, d.minute);
      return {k: 'pf-d-' + d.id, id: d.id, kind: d.kind, cls: 'tr pf-tr pf-done' + (on ? ' on' : ''), wcls: 'pf-wr pf-done' + (on ? ' on' : ''), title: d.title, sym: d.sym, px: d.px, state: d.state, qty: d.qty, stateText: d.note || d.state, stateTip: d.state + (d.note ? ': ' + d.note : ''), stateCls: 'pf-state' + (d.rej ? ' pf-err' : ''),
        line: d.title + ' ' + d.qty + ' ' + d.sym + (d.px && d.px !== D ? ' at ' + d.px : ''),
        time: d.minute == null ? '' : F.hmIn(d.day, d.minute, {refDay: 0}), hasTime: d.minute != null, hasActs: d.minute != null || !!d.rej, replay: e => {if (e && e.stopPropagation) e.stopPropagation(); replay();},
        rej: !!d.rej, clear: e => {e.stopPropagation(); A.do.clearOrder(d.id);},
        pick: () => A.do.select(d.kind, d.id), dbl: () => A.do.symbol(d.sym, {page: 'trade'}),
        menu: e => {A.do.select(d.kind, d.id); A.do.ctx(e, [d.minute == null ? {label: 'Replay This Moment', off: true, why: 'IBKR rejected it before it worked.'} : {label: 'Replay This Moment', run: replay}, {label: 'Show on Chart', run: () => A.do.symbol(d.sym, {page: 'trade', view: 'chart'})}].concat(d.rej ? [{sep: true}, {label: 'Clear Rejected Order', run: () => A.do.clearOrder(d.id)}] : []));}};
    });
  });
};
const orders = (A, o, s) => {
  const st = A.st, O = KA.orders(A), FL = KA.fills(A), C = KA.cancelled(A), g = gate(A), f = s.symFilter;
  const sent = o.wording === 'sentence', mk = !!s.marks;
  return A.memo('pf.ord' + (sent ? 's' : ''), [O, FL, C, st.sel, f, g, s.armAll, mk, o.w, F.timeKey()], () => {
    const avail = o.w ? o.w - 8 : 0, on2 = F.isNY() ? 506 : 528, tblCls = 'tbl hover pf-tbl pf-otbl' + (!avail || avail >= 788 ? '' : avail >= on2 ? ' pf-on2' : avail >= 448 ? ' pf-on3' : ' pf-on4');
    const live = O.filter(x => x.status !== 'Inactive' && (!f || x.sym === f)), rej = O.filter(x => x.status === 'Inactive' && (!f || x.sym === f));
    const work = live.map(x => {
      const on = selIs(A, 'order', x.id), part = x.filled > 0, m = mk ? MOCK[x.id] : null, other = x.source === 'other' || !!(m && m.other), mw = other ? OUTSIDE : x.can.modify ? '' : x.why, cw = other && !x.can.cancel ? OUTSIDE : x.can.cancel ? '' : x.why;
      const note = m && m.note ? m.note(x) : x.stateNote || x.state;
      return {k: 'pf-o-' + x.id, cls: 'tr pf-tr' + (on ? ' on' : ''), title: sent ? shortSentence(x) : titleOf(x), titleTip: x.title, detail: sent ? x.sentence : x.detail, other, otherTip: OUTSIDE, sym: x.kind === 'opt' && x.opt && x.opt.label ? x.opt.label : x.sym, // an option order names its contract
        qty: part ? F.n(x.filled, 0) + ' / ' + F.n(x.qty, 0) : F.n(x.qty, 0), part, bar: part ? 'width: ' + ((x.filled / x.qty) * 100).toFixed(0) + '%' : '', qtyTip: part ? 'Partial: ' + F.n(x.filled, 0) + ' of ' + F.n(x.qty, 0) + ' filled' : '',
        px: x.kind === 'opt' && x.px != null && !NOPX(x) ? nn(x.px) : pxCell(x, A), dist: x.kind === 'opt' || NOPX(x) ? D : /^TRAIL/.test(x.type) ? (x.trail ? 'trails ' + (x.trail.pct != null && !(x.trail.amt > 0) ? +x.trail.pct + ' %' : nn(x.trail.amt)) : D) : lvlDist(x, A), distTip: x.distanceText || '', tif: x.tif, hours: x.hoursMark || '', hasHours: !!x.hoursMark, hoursTip: x.hoursText || '',
        state: x.state, stateText: note, stateTip: note, noPending: !x.pendingText, stateCls: 'pf-state' + (x.cancelling || (m && m.note) ? ' pf-warn' : ''),
        placed: (x.placed || '').replace(/^Today /, '').replace(new RegExp('^' + F.wd(0) + ' (?=\\d)'), ''), hasPending: !!x.pendingText, pending: x.pendingText, reviewPending: e => {e.stopPropagation(); A.do.review({kind: 'modify', orderId: x.id});}, dropPending: e => {e.stopPropagation(); A.do.pending(x.id, null);},
        acts: [btn('Modify…', 'pf-mod-' + x.id, e => modify(A, x, e), mw), btn('Cancel…', 'pf-can-' + x.id, () => A.do.askCancel(x.id), cw)],
        chart: e => {e.stopPropagation(); A.do.symbol(x.sym, {page: 'trade', view: 'chart'});},
        pick: () => A.do.select('order', x.id), dbl: e => (x.can.modify ? modify(A, x, e) : null), menu: ordMenu(A, x)};
    });
    const drows = doneToday(A).filter(d => !f || d.sym === f);
    const n = live.filter(x => x.can.cancel).length;
    return {tblCls, work, done: drows, hasDone: drows.length > 0, hasWork: work.length > 0, noWork: !work.length, ids: work.map(x => x.k).concat(drows.map(x => x.k)), sel: live.map(x => ['order', x.id]).concat(drows.map(d => [d.kind, d.id])),
      emptyText: f ? 'No working orders on ' + f + '.' : 'No working orders. Orders you place appear here until they fill or are cancelled.',
      filter: f || '', hasFilter: !!f, clearFilter: () => A.put('portfolio', {symFilter: null}),
      armed: !!s.armAll, notArmed: !s.armAll, cancelAllCls: 'btn sm' + (n && g.ok ? '' : ' off'), cancelAllWhy: !g.ok ? g.why : n ? '' : 'No order can be cancelled.',
      cancelAll: () => {if (n && g.ok) A.put('portfolio', {armAll: true});}, armLabel: 'Cancel ' + n + (n === 1 ? ' Order?' : ' Orders?'),
      keep: () => A.put('portfolio', {armAll: false}), confirmAll: () => {A.put('portfolio', {armAll: false}); A.do.askCancelAll();}};
  });
};

// ---- Filled
// IB gives the fills of the current day only, from midnight ET on; there is no other range (the owner, 2026-12-22)
const SRC = 'Today (from IBKR)', srcTip = () => (F.isNY() ? 'IBKR gives the fills of the current day only, from midnight ET on.' : 'IBKR gives the fills of the current day only, from ' + F.hmIn(0, 0, {tz: true}) + ' on.');
const filled = (A, o, s) => {
  const FL = KA.fills(A), st = A.st;
  return A.memo('pf.fill', [FL, st.sel, s.marks, o.w, F.timeKey()], () => {
    const avail = o.w ? o.w - 8 : 0, tf = F.isNY() ? 90 : F.tzName().length > 4 ? 126 : 110, tblCls = 'tbl hover pf-tbl pf-ftbl' + (!avail || avail >= 742 ? '' : avail >= 406 + tf ? ' pf-fn2' : ' pf-fn3');
    const days = FL, rows = [], stp = srcTip();
    days.forEach(d => {
      const com = d.rows.reduce((a, r) => a + (r.commission || 0), 0), rl = d.rows.reduce((a, r) => a + (r.realized || 0), 0);
      rows.push({k: 'pf-fd' + d.day, head: true, row: false, label: d.label, count: d.rows.length + (d.rows.length === 1 ? ' fill' : ' fills'), com: 'Commission ' + nn(com), real: 'Realized ' + sg(rl), realCls: 'num' + pc(rl), src: SRC, srcTip: stp});
      d.rows.forEach((r, ri) => {const on = selIs(A, 'fill', r.id), wait = r.commission == null || (s.marks && ri === 0);
        const fm = r.mark ? FILLMARK[r.mark] || '' : '';
        rows.push({k: 'pf-f-' + r.id, head: false, row: true, cls: 'tr pf-tr' + (on ? ' on' : ''), time: F.hmIn(r.day, r.minute, {refDay: d.day}), timeTip: 'Replay this moment',
          sym: r.sym, side: r.side === 'BOT' ? 'Bought' : 'Sold', sideCls: r.side === 'BOT' ? 'up' : 'down', qty: F.n(r.qty, 0), px: nn(r.px), venue: (SES[r.session] || r.session) + ' · ' + r.venue,
          com: wait ? 'waiting for IBKR' : nn(r.commission), comCls: wait ? 'muted t-callout' : 'num', mark: fm, hasMark: !!fm, markTip: fm === FILLMARK.liq ? 'IB closed this position itself (IB-initiated liquidation)' : fm ? 'IBKR flagged this price as pending a revision; a corrected fill may follow' : '', real: r.realized == null ? '' : sg(r.realized), realCls: 'num' + pc(r.realized),
          replay: e => {e.stopPropagation(); A.do.replay(r.day, r.minute);}, pick: () => A.do.select('fill', r.id), dbl: () => A.do.symbol(r.und || r.sym, {page: 'trade'}),
          menu: e => {A.do.select('fill', r.id); A.do.ctx(e, [{label: 'Replay This Moment', run: () => A.do.replay(r.day, r.minute)}, {label: 'Show on Chart', run: () => A.do.symbol(r.und || r.sym, {page: 'trade', view: 'chart'})}, {sep: true}, r.realized ? {label: 'Make Card\u2026', run: () => A.cmd('makeCard')} : {label: 'Make Card\u2026', off: true, why: 'This trade closed nothing, so it has no result yet.'}]);}});
      });
    });
    return {tblCls, rows, ids: rows.filter(r => r.row).map(r => r.k.slice(5)), empty: !days.length};
  });
};
// ---- History: the trades of the imported IBKR activity statements. Filled is today only; this is the record of the days before (the owner, 2026-12-22).
// A trade is the same one when the account, the time, the contract, the quantity and the price agree, so a statement that overlaps another adds only what is new.
// The rows are invented: [day, minute, contract, bought 1 or sold -1, quantity, price, commission, realized P&L (null: it opened), how an option ended]
const HIST = [[-242,696,"TSLA",1,50,378.22,0.35,null],[-240,613,"NVDA",1,200,210.98,0.7,null],[-238,800,"NVDA May 15 210 C",1,2,7.4,1.3,null],[-235,668,"AAPL",1,150,207.18,0.53,null],[-232,900,"TSLA",-1,50,384.68,0.88,321.77],[-228,701,"MSFT",1,60,426.45,0.35,null],[-226,1010,"AMZN",1,80,189.99,0.35,null],[-221,389,"AMD",1,200,108.55,0.7,null],[-219,1070,"PLTR",1,200,60.2,0.7,null],[-214,827,"GOOGL",1,100,171.9,0.35,null],[-211,630,"NVDA May 15 210 C",-1,2,11.85,1.3,887.4],[-210,951,"JPM",1,50,239.55,0.35,null],[-207,621,"PLTR",-1,100,58.18,0.51,-202.86],[-207,872,"PLTR",-1,100,58.38,0.51,-182.86],[-203,925,"COIN",1,40,258.31,0.35,null],[-200,743,"TSLA Jun 18 330 P",-1,1,9.1,1,null],[-200,1137,"COIN",-1,40,245.88,0.62,-498.17],[-199,939,"AMZN",-1,80,203.66,0.8,1092.45],[-196,933,"NVDA",1,200,222.2,0.7,null],[-190,909,"GOOGL",-1,100,160.05,0.79,-1186.14],[-189,655,"QQQ",1,100,428.2,0.35,null],[-179,301,"AVGO",1,40,188.19,0.35,null],[-172,775,"AAPL Jul 17 240 C",1,3,4.2,1.95,null],[-172,1150,"SMCI",1,150,33.25,0.53,null],[-171,933,"SMCI",-1,150,33.8,0.67,81.3],[-169,980,"TSLA Jun 18 330 P",1,1,0,0,909,"Ep"],[-165,539,"TSLA",1,60,415.11,0.35,null],[-164,927,"JPM",-1,50,252.31,0.7,636.95],[-161,923,"TSLA",-1,60,427.79,1.06,759.39],[-158,707,"MSFT",1,60,418.54,0.35,null],[-155,852,"AVGO",-1,40,184.26,0.55,-158.1],[-150,818,"NVDA",-1,400,274.05,4.45,22978.15],[-147,630,"MU",1,120,128.62,0.42,null],[-144,848,"COST",1,0.5,984.75,0.35,null],[-140,834,"AMD",1,150,85.52,0.53,null],[-140,980,"AAPL Jul 17 240 C",-1,3,0,0,-1261.95,"Ep"],[-137,661,"AMD Aug 21 150 C",-1,2,3.35,1.3,null],[-133,968,"PLTR",1,150,59.3,0.53,null],[-128,921,"MU",-1,120,112.83,0.8,-1896.02],[-123,711,"INTC",1,300,17.47,1.05,null],[-120,319,"AAPL",-1,150,197.06,1.35,-1519.88],[-116,955,"PLTR",-1,150,60.18,0.78,130.69],[-115,860,"AMD Aug 21 150 C",1,2,1.2,1.3,427.4],[-112,640,"PLTR",-1,100,64.1,0.54,null],[-109,748,"AMZN",1,100,199.76,0.35,null],[-108,875,"QQQ Sep 18 520 P",1,1,8.6,1,null],[-105,930,"PLTR",1,100,69.35,0.35,-525.89],[-102,892,"INTC",-1,300,19.06,1.21,474.74],[-101,690,"NVDA",1,200,215.55,0.7,null],[-100,740,"AAPL",1,150,212.03,0.53,null],[-95,954,"COIN",1,50,423.27,0.35,null],[-94,675,"QQQ",-1,100,535.9,1.84,10767.81],[-92,405,"TSLA",1,40,402.33,0.35,null],[-87,753,"MSFT",1,50,434.48,0.35,null],[-87,805,"TSLA",-1,40,416.42,0.81,562.44],[-86,878,"TSM",1,60,165.9,0.35,null],[-84,868,"AMZN",-1,100,195.07,0.89,-470.24],[-81,910,"QQQ Sep 18 520 P",-1,1,12.4,1,378],[-80,904,"COIN",-1,50,401.7,0.91,-1079.76],[-79,692,"SOFI",1,400,14.31,1.4,null],[-78,702,"COIN",-1,40,384.2,0.78,null],[-77,783,"MSFT Oct 16 430 P",-1,1,6.9,1,null],[-74,973,"AMD",-1,350,90.06,2.1,-3020.33],[-72,887,"COST",-1,0.5,1021.77,0.36,17.8],[-70,703,"GOOGL",1,120,174.76,0.42,null],[-66,701,"AAPL",1,100,205.29,0.35,null],[-64,570,"META",1,20,594.53,0.35,null],[-60,845,"COIN",1,40,311.6,0.35,2902.87],[-60,1138,"TSM",-1,60,180.27,0.65,861.2],[-58,815,"NVDA",-1,200,192.88,1.78,-4536.48],[-53,911,"MU",1,100,105.67,0.35,null],[-53,1101,"SOFI",-1,400,13.22,1.55,-438.95],[-51,848,"NFLX",1,10,992.57,0.35,null],[-49,980,"MSFT Oct 16 430 P",1,1,0,0,689,"Ep"],[-46,664,"MSFT",-1,50,461.05,0.99,1750.2],[-45,817,"ARM",1,80,173.77,0.35,null],[-44,679,"NVDA Nov 20 200 C",1,2,5.15,1.3,null],[-39,655,"NVDA",1,200,175.1,0.7,null],[-39,756,"UBER",1,100,75.5,0.35,null],[-39,1096,"GOOGL",-1,120,171.29,0.99,-417.81],[-37,852,"MU",-1,100,122.95,0.69,1726.96],[-37,910,"AMD",1,150,113.2,0.53,null],[-36,743,"META Nov 20 600 C",-1,1,10.2,1,null],[-30,1005,"NFLX",-1,10,1040.38,0.64,477.11],[-28,780,"AMD",1,100,122.44,0.35,null],[-25,739,"ARM",-1,80,150.38,0.68,-1872.23],[-24,659,"AAPL",1,100,227.41,0.35,null],[-21,813,"META Nov 20 600 C",1,1,6.3,1,388],[-18,863,"UBER",-1,50,72.89,0.45,-131.12],[-17,625,"NVDA",1,100,175.9,0.35,null],[-14,910,"UBER",-1,50,75.93,0.46,20.87],[-14,980,"NVDA Nov 20 200 C",-1,2,0,0,-1031.3,"Ep"],[-11,650,"TSLA",1,50,364.19,0.35,null],[-11,829,"TSLA",-1,50,354.85,0.84,-468.19],[-10,820,"NVDA",1,100,174.4,0.35,null],[-9,745,"MSFT",1,50,439.87,0.35,null],[-9,795,"NVDA",1,100,175.48,0.35,null],[-4,585,"SPY",1,100,571.3,1,null],[-4,958,"AMD",-1,100,131.2,1,1429],[-3,662,"QQQ",1,100,498,1,null],[-2,631,"META",1,20,581.4,1,null],[-2,845,"TSLA Dec 18 340 P",-1,2,9.8,1.3,null],[-1,80,"AMD",1,200,136.4,1,null],[-1,912,"MSFT",-1,50,448.2,1,904]];
// an earlier statement (2025 and the first quarter of 2026), only stocks that are not held now (r13/bar/older.js)
const OLDER = [[-700,692,"PLTR",1,200,37.84,0.7,null],[-696,882,"PLTR",-1,200,39.01,0.95,232.35],[-686,595,"COIN",1,50,139.94,0.35,null],[-675,684,"GOOGL",1,40,111.97,0.35,null],[-673,635,"GOOGL",-1,40,110.02,0.48,-78.83],[-662,690,"NFLX",1,20,657.15,0.35,null],[-662,810,"NFLX",-1,20,662.43,0.72,104.53],[-662,927,"COIN",-1,50,142.25,0.56,114.59],[-645,712,"INTC",1,200,16.3,0.7,null],[-641,740,"INTC",-1,200,16.2,0.82,-21.52],[-634,622,"MU",1,50,77.58,0.35,null],[-627,599,"MU",-1,50,80.1,0.47,125.18],[-626,597,"UBER",1,80,57.06,0.35,null],[-626,786,"UBER",-1,80,56.42,0.49,-52.04],[-612,654,"DIS",1,40,100.17,0.35,null],[-606,677,"DIS",-1,40,99.44,0.47,-30.02],[-602,598,"JPM",1,40,173.29,0.35,null],[-584,583,"COST",1,20,831.81,0.35,null],[-584,835,"JPM",-1,40,184.16,0.56,433.89],[-581,862,"COST",-1,20,854.3,0.83,448.62],[-574,675,"SOFI",1,800,12.05,2.8,null],[-571,773,"SOFI",-1,800,11.7,3.19,-285.99],[-563,702,"ARM",1,30,158.21,0.35,null],[-561,632,"ARM",-1,30,151.85,0.48,-191.63],[-550,609,"QCOM",1,80,181.14,0.35,null],[-550,665,"QCOM",-1,80,181.68,0.77,42.08],[-535,688,"CRM",1,30,215.03,0.35,null],[-522,579,"ORCL",1,50,128.38,0.35,null],[-515,858,"CRM",-1,30,219.07,0.54,120.31],[-513,585,"TSM",1,30,148.03,0.35,null],[-513,615,"ORCL",-1,50,136.18,0.55,389.1],[-501,600,"SMCI",1,150,31.66,0.53,null],[-501,725,"SMCI",-1,150,31.18,0.68,-73.21],[-501,785,"TSM",-1,30,149.22,0.48,34.87],[-486,638,"MRVL",1,40,78.64,0.35,null],[-476,676,"XOM",1,200,94.56,0.7,null],[-473,721,"MRVL",-1,40,79.55,0.45,35.6],[-473,891,"XOM",-1,200,93.32,1.25,-249.95],[-463,587,"BAC",1,200,28.98,0.7,null],[-449,626,"PLTR",1,100,48.99,0.35,null],[-444,597,"COIN",1,100,177.18,0.35,null],[-444,660,"BAC",-1,200,30.66,0.9,334.4],[-435,636,"PLTR",-1,100,50.98,0.51,198.14],[-430,789,"COIN",-1,100,187.72,0.89,1052.76],[-427,636,"GOOGL",1,40,142.87,0.35,null],[-424,819,"GOOGL",-1,40,147.22,0.52,173.13],[-417,610,"NFLX",1,20,836.35,0.35,null],[-406,617,"INTC",1,500,18.43,1.75,null],[-399,877,"INTC",-1,500,18.08,2.08,-178.83],[-396,928,"NFLX",-1,20,847.8,0.82,227.83],[-389,626,"MU",1,200,92.52,0.7,null],[-385,826,"MU",-1,200,91.88,1.24,-129.94],[-380,693,"UBER",1,50,61.84,0.35,null],[-378,871,"UBER",-1,50,63.57,0.45,85.7],[-364,626,"DIS",1,100,116.12,0.35,null],[-361,920,"DIS",-1,100,114.09,0.68,-204.03],[-358,717,"JPM",1,20,209.71,0.35,null],[-354,615,"JPM",-1,20,212.37,0.47,52.38],[-340,642,"COST",1,10,1040.57,0.35,null],[-336,671,"COST",-1,10,1031.95,0.64,-87.19],[-332,576,"SOFI",1,500,14.88,1.75,null],[-318,695,"ARM",1,50,229.79,0.35,null],[-311,758,"SOFI",-1,500,13.89,2.03,-498.78],[-305,601,"QCOM",1,80,210.25,0.35,null],[-304,800,"ARM",-1,50,224.38,0.67,-271.52],[-295,684,"CRM",1,30,209.2,0.35,null],[-284,606,"ORCL",1,40,152.4,0.35,null],[-284,739,"QCOM",-1,80,198.88,0.81,-910.76],[-284,902,"CRM",-1,30,220.69,0.54,343.81],[-270,686,"TSM",1,20,192.67,0.35,null],[-255,638,"ORCL",-1,40,140.13,0.51,-491.66],[-252,586,"TSM",-1,20,175.58,0.45,-342.6]];
// the trades of the live account, as its own statement holds them (2026 up to November)
const LIVEH = [[-318,612,"NVDA",1,60,227.85,0.35,null],[-295,655,"AMZN",1,50,168.34,0.35,null],[-288,930,"MSFT",1,20,431,0.35,null],[-262,844,"NVDA",-1,60,194.13,0.61,-2024.16],[-249,701,"GOOGL",1,40,171.19,0.35,null],[-231,790,"AMZN",-1,50,186.43,0.56,903.59],[-219,602,"MSFT",-1,20,425.48,0.55,-111.3],[-196,588,"NVDA",1,50,229.1,0.35,null],[-164,725,"NVDA",-1,50,282.27,0.66,2657.49],[-150,640,"AMD",1,80,97.17,0.35,null],[-150,729,"MSFT",1,25,431.76,0.35,null],[-137,633,"GOOGL",-1,40,177.62,0.52,256.33],[-101,599,"SPY",1,20,538.57,0.35,null],[-101,911,"AAPL",1,60,214.3,0.35,null],[-91,811,"AMD",-1,80,96.22,0.53,-76.88],[-59,672,"AMZN",1,45,174.51,0.35,null],[-52,915,"SPY",-1,20,553.67,0.6,301.05],[-24,760,"AMZN",-1,45,193.46,0.55,851.85],[-17,827,"QQQ",1,40,498.39,0.35,null]];
// dividends of the statements, after withholding tax: day, stock, amount (invented)
const DIVS = {paper: [[-205,"AAPL",34.43],[-178,"NVDA",85],[-176,"MSFT",92.82],[-165,"QQQ",67.15],[-87,"NVDA",42.5],[-85,"MSFT",131.5],[-22,"AAPL",80.33]], live: []};
const TRADES = OLDER.map((t, i) => [t, 'o' + i, 'paper']).concat(HIST.map((t, i) => [t, 'h' + i, 'paper']), LIVEH.map((t, i) => [t, 'l' + i, 'live']));
const yearOf = d => new Date(Date.UTC(2026, 11, 4) + d * 864e5).getUTCFullYear(), dayYear = d => F.dayShort(d) + ', ' + yearOf(d);
const STM = {old: {file: 'DU0000000_20250102_20260331.csv', from: -701, to: -248}, nov: {file: 'DU0000000_20260401_20261130.csv', from: -247, to: -4}, dec: {file: 'DU0000000_20260401_20261203.csv', from: -247, to: -1}, live: {file: 'U0000000_20260101_20261130.csv', acct: 'live', from: -337, to: -4}};
const ENDS = {Ep: 'Expired', A: 'Assigned', Ex: 'Exercised'};
const MONTH = {Jan: 'January', Feb: 'February', Mar: 'March', Apr: 'April', May: 'May', Jun: 'June', Jul: 'July', Aug: 'August', Sep: 'September', Oct: 'October', Nov: 'November', Dec: 'December'};
const sesAt = m => (m < 240 ? 'overnight' : m < 570 ? 'pre' : m < 960 ? 'regular' : m < 1200 ? 'after' : m < 1260 ? 'early' : 'overnight');
const inStm = (t, id) => t[0] >= STM[id].from && t[0] <= STM[id].to, ownerOf = id => STM[id].acct || 'paper';
// the statements belong to accounts, also to one that IB Gateway is not signed in to
const stmOf = (A, acct) => (acct === A.st.acct ? (A.st.portfolio || {}).stm : (A.st.accts[acct] || {}).stm) || [];
const setStm = (A, acct, stm) => (acct === A.st.acct ? A.put('portfolio', {stm}) : A.do.fileFor(acct, stm));
// histAccts: the accounts that have trades, the one of the login first (its trades of today count too); histAcct: the one the page History shows, everywhere else the one of the login
const histAccts = A => {const own = A.st.acct, L = Object.keys(KA.accts).filter(a => stmOf(A, a).length || (a === own && KA.fills(A).some(d => d.day === 0))); return L.includes(own) ? [own].concat(L.filter(a => a !== own)) : L;};
const histAcct = A => {if (A.st.nav.page !== 'history') return A.st.acct; const L = histAccts(A), c = (A.st.hs || {}).acct; return L.includes(c) ? c : L[0] || A.st.acct;};
const history = (A, acct) => {
  const who = acct || A.st.acct, ids = stmOf(A, who);
  return A.memo('pf.hist.' + who, [ids.join()], () => {
    const rows = [], byDay = {};
    TRADES.forEach(([t, id0, of]) => {if (of !== who || !ids.some(id => inStm(t, id))) return;
      const [day, minute, sym, sd, qty, px, commission, realized, end] = t, opt = !KD.SY[sym];
      rows.push({id: id0, day, minute, side: sd > 0 ? 'BOT' : 'SLD', qty, sym, und: opt ? sym.split(' ')[0] : sym, px, venue: '', session: sesAt(minute), tradeDay: KD.tradeDate(day, minute), commission, realized, source: 'statement', end: end || '', mult: opt ? 100 : 1});});
    rows.reverse();
    rows.forEach(r => (byDay[r.tradeDay] = byDay[r.tradeDay] || []).push(r));
    const days = Object.keys(byDay).map(Number).sort((a, b) => b - a).map(d => ({day: d, label: F.dayLabel(d), source: 'statement', sourceLabel: 'IB statement', sourceNote: 'From an imported IBKR activity statement.', rows: byDay[d]}));
    return {rows, days, byDay, divs: (DIVS[who] || []).filter(t => ids.some(id => inStm(t, id))), from: ids.length ? Math.min(...ids.map(id => STM[id].from)) : null, to: ids.length ? Math.max(...ids.map(id => STM[id].to)) : null};
  });
};
// ---- Diluted cost: what a stock really cost, over every trade Keel knows of it: the imported statements and today's fills (the owner, 2026-12-23; r13/DILUTED-COST.md).
// (all money paid for buying - all money received from selling, commissions in both) / shares held. Avg cost is IBKR's number for the shares held now and stays as it is.
// A round runs from no shares to no shares. Trades that do not add up to the position give no number but the reason.
const r4 = v => Math.round(v * 1e4) / 1e4;
const costRounds = list => {
  const out = []; let q = 0, r = null;
  const put = (sd, qty, px, com, day) => {const x = sd > 0 ? r.b : r.s; x.q += qty; x.v += qty * px; r.net -= sd * qty * px + com; r.to = day; q = r4(q + sd * qty);};
  list.forEach(t => {
    const sd = t.side === 'BOT' ? 1 : -1, over = q * sd < 0 ? Math.max(0, r4(t.qty - Math.abs(q))) : 0, open = () => out.push(r = {from: t.day, to: t.day, long: sd > 0, b: {q: 0, v: 0}, s: {q: 0, v: 0}, net: 0, closed: false});
    if (!q) open();
    put(sd, r4(t.qty - over), t.px, t.commission * (t.qty - over) / t.qty, t.day); if (!q) r.closed = true;
    if (over) {open(); put(sd, over, t.px, t.commission * over / t.qty, t.day);} // one trade that closes and turns the position belongs to two rounds
  });
  return {rounds: out, qty: q};
};
const missing = H => {const miss = []; if (H.to != null) for (let d = H.to + 1; d < 0; d++) if (KD.dayInfo(d).trading) miss.push(d);
  return miss.length ? spanOf(miss[0], miss[miss.length - 1]).replace(', 2026', '') + (miss.length === 1 ? ' is' : ' are') + ' not imported yet.' : '';};
// Options of the stock that are settled (closed, expired, assigned, exercised): the money they brought in, commissions included. What is still open does not count. The shares of an
// assigned option stand among the trades of the stock at the strike, so its premium is counted here and nowhere else (the owner, 2026-12-30: a line of its own, Diluted cost stays as it is).
const optSettled = (sym, H, today) => {
  const by = {}; H.rows.slice().reverse().concat(today.slice().sort((a, b) => a.minute - b.minute)).forEach(r => {if (r.sym !== sym && r.sym.split(' ')[0] === sym) (by[r.sym] = by[r.sym] || []).push({...r, px: r.px * 100});});
  let net = 0, n = 0, open = 0; Object.values(by).forEach(l => costRounds(l).rounds.forEach(r => {if (r.closed) {net += r.net; n++;} else open++;}));
  return {net, n, open};
};
const costOf = (p, H, today) => {
  const {rounds, qty} = costRounds(H.rows.filter(r => r.sym === p.sym).reverse().concat(today.filter(f => f.sym === p.sym).sort((a, b) => a.minute - b.minute)));
  const n = v => (v < 0 ? M : '') + F.n(Math.abs(v), v % 1 ? 4 : 0).replace(/(\.\d*?)0+$/, '$1'), gap = missing(H), held = Math.abs(p.qty), unit = held === 1 ? ' share' : ' shares';
  if (qty !== p.qty) return {ok: false, v: null, text: D, lines: [], why: H.rows.length ? 'The imported trades add up to ' + n(qty) + (qty === 1 ? ' share' : ' shares') + ', not ' + n(p.qty) + '. ' + (gap || 'Import earlier statements.') : 'The trades before today are not imported.'};
  const day = d => (d === 0 ? 'Today' : F.dayShort(d)), span = r => (r.from === r.to ? day(r.from) : day(r.from) + ' – ' + (r.to === 0 ? 'today' : F.dayShort(r.to))), leg = (w, x) => w + ' ' + n(x.q) + ' @ ' + nn(x.v / x.q);
  const words = r => (r.long ? leg('Bought', r.b) + (r.s.q ? ', sold ' + (r.closed ? '@ ' + nn(r.s.v / r.s.q) : n(r.s.q) + ' @ ' + nn(r.s.v / r.s.q)) : '') : leg('Sold', r.s) + (r.b.q ? ', bought back ' + (r.closed ? '@ ' + nn(r.b.v / r.b.q) : n(r.b.q) + ' @ ' + nn(r.b.v / r.b.q)) : ''));
  const done = rounds.filter(r => r.closed), cur = rounds.find(r => !r.closed), won = done.reduce((a, r) => a + r.net, 0), v = -(cur.net + won) / p.qty, long = p.qty > 0;
  const old = done.length > 5 ? done.slice(0, done.length - 4) : [], shown = done.slice(old.length), sum = rs => rs.reduce((a, r) => a + r.net, 0);
  const line = (k, when, text, val, tone, cls) => ({k: 'tc-' + k, when, text, val, valCls: 'qp-tc-v num' + (tone || ''), cls: 'qp-tc-l' + (cls || '')});
  const opt = optSettled(p.sym, H, today), dv = H.divs.filter(d => d[1] === p.sym).reduce((a, d) => a + d[2], 0), more = [opt.n ? 'options ' + sg(opt.net) : '', dv ? 'dividends ' + sg(dv) : ''].filter(Boolean).join(', ');
  const lines = (old.length ? [line('old', span({from: old[0].from, to: old[old.length - 1].to}), old.length + ' earlier rounds', sg(sum(old)), pc(sum(old)))] : [])
    .concat(shown.map((r, i) => line('r' + i, span(r), words(r), sg(r.net), pc(r.net))))
    .concat([line('cur', cur.from === 0 ? 'Today' : 'Since ' + F.dayShort(cur.from), words(cur), nn(Math.abs(cur.net)) + ((cur.net < 0) === long ? (long ? ' paid' : ' received') : (long ? ' received' : ' paid'))),
      line('sum', 'Diluted cost', (done.length ? '(' + (cur.net < 0 === long ? '' : M) + nn(Math.abs(cur.net)) + ' ' + ((won > 0) === long ? M : '+') + ' ' + nn(Math.abs(won)) + ')' : (cur.net < 0 === long ? '' : M) + nn(Math.abs(cur.net))) + ' ÷ ' + n(held) + unit, nn(v), '', ' sum')])
    .concat(more ? [line('opt', opt.n && dv ? 'With options and dividends' : opt.n ? 'With options' : 'With dividends', more[0].toUpperCase() + more.slice(1), nn(v - (opt.net + dv) / p.qty), '', ' sum more')] : []);
  return {ok: true, v, text: nn(v), why: '', lines, since: 'Since ' + (H.from != null ? dayYear(H.from) : 'today') + ', commissions included',
    say: (v < 0 ? 'Below zero: ' + p.sym + (long ? ' earned more than these shares cost. ' : ' lost more than these shares brought in. ') : '') + [opt.open ? 'Open options are not counted.' : '', gap || (H.from == null ? 'Earlier trades are not imported.' : '')].filter(Boolean).join(' ')};
};
const costs = A => {const P = KA.positions(A).filter(p => !isOpt(p)), H = history(A), T = KA.fills(A);
  return A.memo('pf.tc', [T, H, P.map(p => p.id + p.qty).join()], () => {const o = {}, t = T.find(d => d.day === 0); P.forEach(p => {o[p.id] = costOf(p, H, t ? t.rows : []);}); return o;});};
const histQ = s => String(s.histQ || '').trim().toUpperCase();
const spanOf = (a, b) => (a === b ? dayYear(a) : (yearOf(a) === yearOf(b) ? F.dayShort(a) : dayYear(a)) + ' – ' + dayYear(b));
const hist = (A, o, s) => {
  const H = history(A, histAcct(A)), st = A.st, q = histQ(s);
  return {...A.memo('pf.histv', [H, st.sel, q, F.timeKey()], () => {
    const rows = [], list = q ? H.rows.filter(r => r.und.startsWith(q)) : H.rows, mon = d => F.dayShort(d).split(' ')[0];
    const sum = rs => {const re = rs.reduce((a, r) => a + (r.realized || 0), 0); return {count: rs.length + (rs.length === 1 ? ' trade' : ' trades'), com: 'Commission ' + nn(rs.reduce((a, r) => a + (r.commission || 0), 0)), real: 'Realized ' + sg(re), realCls: 'num' + pc(re)};};
    let cur = null;
    list.forEach(r => {
      const m = mon(r.day), on = selIs(A, 'fill', r.id), go = () => A.do.replay(r.day, r.minute), end = ENDS[r.end];
      if (m !== cur) {cur = m; rows.push({k: 'pf-hm-' + m, head: true, row: false, label: MONTH[m] + ' 2026', ...sum(list.filter(x => mon(x.day) === m))});}
      rows.push({k: 'pf-h-' + r.id, head: false, row: true, cls: 'tr pf-tr' + (on ? ' on' : ''), time: F.dateTime(r.day, r.minute, {style: 'short'}), sym: r.sym, side: end || (r.side === 'BOT' ? 'Bought' : 'Sold'), sideCls: end ? 'muted' : r.side === 'BOT' ? 'up' : 'down',
        qty: r.qty % 1 ? String(r.qty) : F.n(r.qty, 0), px: end ? D : nn(r.px), amt: end ? D : nn(r.px * r.qty * r.mult), com: end ? D : nn(r.commission), real: r.realized == null ? '' : sg(r.realized), realCls: 'num' + pc(r.realized),
        replay: e => {e.stopPropagation(); go();}, pick: () => A.do.select('fill', r.id), dbl: () => A.do.symbol(r.und, {page: 'trade'}),
        menu: e => {A.do.select('fill', r.id); A.do.ctx(e, [{label: 'Replay This Moment', run: go}, {label: 'Show on Chart', run: () => A.do.symbol(r.und, {page: 'trade', view: 'chart'})}, {sep: true}, {label: 'Show Only ' + r.und, run: () => A.put('portfolio', {histQ: r.und})}]);}});
    });
    // the days between the last statement and today: Filled no longer has them and no statement does yet
    const gap = q ? '' : missing(H);
    const all = sum(list);
    return {rows, ids: rows.filter(r => r.row).map(r => r.k.slice(5)), some: !!H.rows.length, none: !H.rows.length, count: H.rows.length, sumN: all.count, sumRe: all.real, sumReCls: all.realCls, sumCom: all.com, noMatch: !!q && !list.length, noMatchText: 'No trades in ' + q + '.',
      cover: H.to == null ? '' : spanOf(H.from, H.to), gap, hasGap: !!gap};
  }), q: s.histQ || '', typeQ: e => A.put('portfolio', {histQ: e.target.value}), keyQ: e => {if (e.key === 'Escape' && s.histQ) {e.stopPropagation(); A.put('portfolio', {histQ: ''});}},
    note: s.impNote || '', noneText: s.impNote || 'Filled shows today only. Earlier trades come from an IBKR statement.', hasNote: !!s.impNote, noteOff: () => A.put('portfolio', {impNote: ''}), openImport: () => importOpen(A), openStm: e => A.do.pop('portfolio.statements', e)};
};
// ---- the import: one sheet says how to get the file from IBKR and takes it (the owner, 2026-12-22)
const importOpen = A => {A.put('portfolio', {impErr: '', impWeb: false}); A.do.sheet('portfolio.import');};
// a statement that covers an older one takes its place, so the list stays short when you export the year again every month
const covers = (a, b) => STM[a].from <= STM[b].from && STM[a].to >= STM[b].to;
const newIn = (had, id) => {const mine = TRADES.filter(x => x[2] === ownerOf(id) && inStm(x[0], id)).map(x => x[0]), old = mine.filter(t => (had || []).some(x => inStm(t, x))).length; return {add: mine.length - old, old};};
const importFile = (A, id) => {
  if (id === 'tx') return A.put('portfolio', {impErr: 'This is a Transactions export. It has no trade times and no profit and loss. Download the Activity Statement instead: see step 2.'});
  // the statement says whose it is: the page then shows that account
  const who = ownerOf(id), had = stmOf(A, who), {add, old} = newIn(had, id);
  setStm(A, who, had.filter(x => x !== id && !covers(id, x)).concat(had.some(x => covers(x, id)) ? [] : id));
  A.do.go('history'); A.put('hs', {acct: who, per: 'all', s: '', q: '', x: '', y: '', hov: null});
  A.put('portfolio', {impErr: '', histQ: '', impNote: add ? add + (add === 1 ? ' new trade.' : ' new trades.') + (old ? ' ' + old + ' were already here.' : '') : 'Nothing new. All ' + old + ' trades were already here.'});
  A.do.close('sheet');
};
const importVals = (A, s) => {
  const sh = A.st.ui.sheet; if (!sh || sh.id !== 'portfolio.import') return {on: false};
  // the Mac's own file dialog opens here; the prototype offers four files instead, one of them of the live account
  const files = [['dec', STM.dec.file], ['nov', STM.nov.file], ['live', STM.live.file], ['tx', 'DU0000000.TRANSACTIONS.1Y.csv']];
  return {on: true, err: s.impErr || '', hasErr: !!s.impErr, step2: 'pf-step' + (s.impErr ? ' pf-step-hl' : ''), web: () => A.put('portfolio', {impWeb: true}), webText: s.impWeb ? 'Opened in your browser' : 'Open Client Portal',
    choose: e => A.do.ctx(e, files.map(([id, label]) => ({label, run: () => importFile(A, id)}))), cancel: () => A.do.close('sheet')};
};
const stmVals = (A, s) => {
  const p = A.st.ui.pop, who = histAcct(A), ids = stmOf(A, who); if (!p || p.id !== 'portfolio.statements' || !ids.length) return {on: false};
  return {on: true, ...KA.place(A, {w: 340, h: 64 + ids.length * 44}, {side: 'bottom', align: 'end'}), rows: ids.map(id => ({k: 'pf-stm-' + id, label: spanOf(STM[id].from, STM[id].to), n: TRADES.filter(x => x[2] === who && inStm(x[0], id)).length + ' trades', file: STM[id].file,
    remove: () => {const left = ids.filter(x => x !== id); setStm(A, who, left); A.put('portfolio', {impNote: ''}); if (!left.length) A.do.close('pop');}}))};
};
// ---- Cancelled
const cancelled = (A, o, s) => {
  const C = KA.cancelled(A), st = A.st;
  return A.memo('pf.can', [C, st.sel, o.w, F.timeKey()], () => {
    const avail = o.w ? o.w - 8 : 0, tc = F.isNY() ? 102 : F.tzName().length > 4 ? 126 : 112, tblCls = 'tbl hover pf-tbl pf-ctbl' + (!avail || avail >= 661 ? '' : avail >= 380 + tc ? ' pf-cn2' : ' pf-cn3');
    const rows = [];
    C.forEach(d => {
      d.rows.forEach(r => {const on = selIs(A, 'cancel', r.id);
        rows.push({k: 'pf-c-' + r.id, row: true, cls: 'tr pf-tr' + (on ? ' on' : ''), time: F.hmIn(r.day, r.minute, {refDay: d.day}), sym: r.sym, order: r.title || (r.side === 'BUY' ? 'Buy ' : 'Sell ') + (r.type === 'LMT' ? 'limit ' : r.type === 'STP' ? 'stop ' : r.type + ' ') + nn(r.px), qty: F.n(r.qty, 0), tif: r.tif, reason: r.reason || '',
          replay: e => {e.stopPropagation(); A.do.replay(r.day, r.minute);}, pick: () => A.do.select('cancel', r.id), dbl: () => A.do.symbol(r.sym, {page: 'trade'}),
          menu: e => {A.do.select('cancel', r.id); A.do.ctx(e, [{label: 'Replay This Moment', run: () => A.do.replay(r.day, r.minute)}, {label: 'Show on Chart', run: () => A.do.symbol(r.sym, {page: 'trade', view: 'chart'})}]);}});
      });
    });
    return {tblCls, rows, none: !rows.length, line: 'Cancelled orders come from IBKR and cover today only.'};
  });
};
// the modify popover
const modPop = (A, s) => {
  const p = A.st.ui.pop; if (!p || p.id !== 'portfolio.modify') return {on: false};
  const o = KA.orders(A).find(x => x.id === p.arg); if (!o) return {on: false};
  const px = parseFloat(String(s.modPx).replace(/,/g, '')), qty = parseInt(s.modQty, 10), g = gate(A);
  const mf = MODK(o), patch = {}; if (mf.key && isFinite(px) && px > 0 && px !== mf.cur) patch[mf.key] = mf.key === 'trail' ? (mf.pct ? {pct: px} : {amt: px}) : px; if (qty > 0 && qty !== o.qty) patch.qty = qty;
  const why = !g.ok ? g.why : !o.can.modify ? o.why : !Object.keys(patch).length ? (mf.key ? 'Change the ' + mf.label.toLowerCase() + ' or the quantity first.' : 'Change the quantity first: the market sets this order\u2019s price.') : '';
  const go = () => {if (!why) {A.do.close('pop'); A.do.review({kind: 'modify', orderId: o.id, patch});}};
  const nudge = (k, d) => e => {if (e.key === 'Enter') {e.preventDefault(); go(); return;} if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown') return; e.preventDefault();
    const st = (e.key === 'ArrowUp' ? 1 : -1) * (e.shiftKey ? 10 : 1);
    if (k === 'px') A.put('portfolio', {modPx: Math.max(0.01, (isFinite(px) ? px : mf.cur || 0) + st * d).toFixed(2)}); else A.put('portfolio', {modQty: String(Math.max(1, (qty || o.qty) + st * d))});};
  return {on: true, ...KA.place(A, {w: 280, h: 176}, {side: 'bottom', align: 'end'}), title: 'Modify ' + o.title, detail: o.detail, pxLabel: mf.label, pxOn: !!mf.key, pxNone: !mf.key, pxNote: 'The market sets this order\u2019s price: only its quantity can change here.',
    px: s.modPx, qty: s.modQty, typePx: e => A.put('portfolio', {modPx: e.target.value}), typeQty: e => A.put('portfolio', {modQty: e.target.value}), keyPx: nudge('px', 0.01), keyQty: nudge('qty', 1),
    why, okCls: 'btn sm pri' + (why ? ' off' : ''), ok: go, cancel: () => A.do.close('pop'), line: 'Nothing changes at IBKR until you confirm in the review.'};
};

// ---- list: compact positions for a sidebar or navigator (220 to 360 wide); {tree: true} adds lines and orders under each underlying
const list = (A, o, s) => {
  const P = KA.positions(A), st = A.st, tree = !!o.tree, frz = !st.conn.up && !st.replay.on;
  return A.memo('pf.list' + (tree ? 't' : ''), [P, st.sel, s.closed, frz], () => {
    const rows = [], T = KD.totals(P), R0 = {pos: false, grp: false, ord: false, none: false, disc: '', mark: false, warn: false, child: false};
    const posRow = (p, child) => {const on = selIs(A, 'position', p.id), os = p.orders || [];
      return {...R0, pos: true, k: 'pf-l-' + p.id, cls: 'pf-lr' + (on ? ' on' : '') + (child ? ' pf-lc' : ''), sym: child ? (isOpt(p) ? optName(p).replace(p.sym + ' ', '') : F.n(Math.abs(p.qty), 0) + ' shares') : isOpt(p) ? optName(p) : p.sym,
        qty: isOpt(p) ? (p.qty < 0 ? M : '') + F.n(Math.abs(p.qty), 0) : child ? '' : F.n(p.qty, 0), day: sg(p.dayPnl), dayCls: 'num' + pc(p.dayPnl) + (frz ? ' pf-fz' : ''),
        mark: !child && !tree && os.length > 0, markTip: os.map(x => x.lineLabel).join(', '), pick: () => A.do.select('position', p.id), dbl: () => A.do.symbol(p.sym, {page: 'trade'}), menu: posMenu(A, p)};};
    if (!tree) P.forEach(p => rows.push(posRow(p, false)));
    else {
      const by = {}, order = []; P.forEach(p => {if (!by[p.sym]) {by[p.sym] = []; order.push(p.sym);} by[p.sym].push(p);});
      order.forEach(sym => {const L = by[sym], open = !(s.closed && s.closed[sym]), day = L.reduce((a, p) => a + p.dayPnl, 0), os = L.reduce((a, p) => a.concat(p.orders || []), []);
        rows.push({...R0, grp: true, k: 'pf-lg-' + sym, cls: 'pf-lr pf-lg', sym, disc: 'disc' + (open ? ' open' : ''), day: sg(day), dayCls: 'num' + pc(day) + (frz ? ' pf-fz' : ''), toggle: e => {e.stopPropagation(); A.put('portfolio', {closed: {...A.st.portfolio.closed, [sym]: open}});}, discTip: (open ? 'Collapse ' : 'Expand ') + sym,
          pick: () => A.do.select('position', L[0].id), dbl: () => A.do.symbol(sym, {page: 'trade'}), menu: posMenu(A, L[0])});
        if (!open) return;
        L.forEach(p => {rows.push(posRow(p, true));
          const lg = legsOf(p, p.orders || []);
          if (!isOpt(p) && !lg.stop.length) rows.push({...R0, none: true, k: 'pf-ln-' + p.id, text: 'No stop'});});
        os.forEach(x => {const near = x.px && Math.abs(x.px - (A.q(x.sym) || {}).last) / x.px < 0.02, on = selIs(A, 'order', x.id);
          rows.push({...R0, ord: true, k: 'pf-lo-' + x.id, cls: 'pf-lr pf-lc' + (on ? ' on' : ''), text: x.lineLabel, warn: !!near, warnTip: near ? 'The last price is within 2% of this order' : '', tip: x.sentence, pick: () => A.do.select('order', x.id), dbl: e => modify(A, x, e), menu: ordMenu(A, x)});});
      });
    }
    return {rows, cap: P.length + (P.length === 1 ? ' position' : ' positions'), total: sg(T.dayPnl), totalCls: 'num' + pc(T.dayPnl) + (frz ? ' pf-fz' : ''), empty: !P.length, emptyText: 'No positions yet. They appear here when an order fills.'};
  });
};
// ---- working: compact orders in sections (drafts, working, done today)
const working = (A, o, s) => {
  const st = A.st, O = KA.orders(A), secs = Array.isArray(o.sections) && o.sections.length ? o.sections : ['working'], sent = o.wording === 'sentence', g = gate(A);
  return A.memo('pf.work' + secs.join() + (sent ? 's' : ''), [O, st.sel, st.draft, st.parked, s.wclosed, doneToday(A), g], () => {
    const out = secs.map(id => {
      let rows = [], title = '';
      if (id === 'drafts') {title = 'Drafts';
        const ds = [st.draft].concat(Object.keys(st.parked || {}).map(k => st.parked[k])).filter(Boolean);
        rows = ds.map(d => {const open = st.draft && st.draft.id === d.id, on = selIs(A, 'draft', d.sym);
          return {k: 'pf-wd-' + d.sym, cls: 'pf-wr' + (on ? ' on' : ''), text: (d.side === 'BUY' ? 'Buy ' : 'Sell ') + F.n(d.qty || 0, 0) + ' ' + d.sym + (d.type === 'MKT' ? ' at market' : d.entry ? ' ' + (d.type === 'STP' ? 'stop ' : 'limit ') + nn(d.entry) : ''), sub: open ? 'Open in the ticket' : 'Parked', hasSub: true, tag: '', hasTag: false, partial: '', hasPartial: false,
            acts: [btn('Resume', 'pf-wres-' + d.sym, () => A.do.resume(d.sym), open ? 'This draft is already open.' : ''), btn('Discard', 'pf-wdis-' + d.sym, () => A.do.discard(d.sym), '')], hasActs: true,
            pick: () => A.do.select('draft', d.sym), dbl: () => A.do.resume(d.sym), menu: e => {A.do.select('draft', d.sym); A.do.ctx(e, [{label: 'Resume Draft', off: open, why: 'This draft is already open.', run: () => A.do.resume(d.sym)}, {label: 'Discard Draft', run: () => A.do.discard(d.sym)}]);}};});
      } else if (id === 'working') {title = 'Working';
        rows = O.filter(x => x.status !== 'Inactive').map(x => {const on = selIs(A, 'order', x.id);
          return {k: 'pf-ww-' + x.id, cls: 'pf-wr' + (on ? ' on' : ''), text: sent ? shortSentence(x) + ' ' + x.sym : x.title + ' · ' + x.sym, sub: x.state + ' · ' + distWords(x), hasSub: true, tag: x.hoursMark || '', hasTag: !!x.hoursMark, tagTip: x.hoursText || '',
            partial: x.filled > 0 ? 'Partial ' + F.n(x.filled, 0) + ' / ' + F.n(x.qty, 0) : '', hasPartial: x.filled > 0,
            acts: [btn('Modify…', 'pf-wwm-' + x.id, e => modify(A, x, e), x.can.modify ? '' : x.why), btn('Cancel…', 'pf-wwc-' + x.id, () => A.do.askCancel(x.id), x.can.cancel ? '' : x.why)], hasActs: true,
            pick: () => A.do.select('order', x.id), dbl: e => modify(A, x, e), menu: ordMenu(A, x)};});
      } else if (id === 'done') {title = 'Done today';
        rows = doneToday(A).map(d => ({k: 'pf-wx-' + d.id, cls: d.wcls, text: d.line, sub: d.stateText + (d.time ? ' · ' + d.time : ''), hasSub: true, tag: '', hasTag: false, partial: '', hasPartial: false,
          acts: d.hasTime ? [btn('Replay This Moment', 'pf-wxr-' + d.id, () => d.replay(), '')] : [], hasActs: d.hasTime, pick: d.pick, dbl: d.dbl, menu: d.menu}));
      }
      const open = !(s.wclosed && s.wclosed[id]);
      return {k: 'pf-ws-' + id, title, count: String(rows.length), rows: open ? rows : [], disc: 'disc' + (open ? ' open' : ''), toggle: () => A.put('portfolio', {wclosed: {...A.st.portfolio.wclosed, [id]: open}}), discTip: (open ? 'Collapse ' : 'Expand ') + title,
        empty: open && !rows.length, emptyText: id === 'drafts' ? 'No drafts. A ticket you close keeps its draft here.' : id === 'working' ? 'No working orders.' : 'Nothing filled, cancelled or rejected today.'};
    });
    return {sections: out};
  });
};
// measure bar text in UI font so tools wrap onto a second line only when they do not fit beside the tabs
let PTX = null; const PTW = new Map();
const ptw = (s, sz, wt) => {
  const t = String(s || ''); if (!t) return 0;
  const k = wt + '.' + sz + '|' + t; let w = PTW.get(k);
  if (w == null) {
    if (!PTX && typeof document !== 'undefined') PTX = document.createElement('canvas').getContext('2d');
    if (PTX) {PTX.font = wt + ' ' + sz + 'px -apple-system,"SF Pro Text","PingFang SC",sans-serif'; w = PTX.measureText(t).width;}
    else w = t.length * sz * 0.56;
    if (PTW.size > 200) PTW.clear(); PTW.set(k, w);
  }
  return Math.ceil(w);
};
const barClsOf = (out, o) => {
  if (!o.w || !out.bar) return 'pf-bar';
  const bw = o.w - 20, g = 8;
  const tsz = 13, tpad = 28;
  const tabWs = out.hasTabs ? out.tabs.map(t => ptw(t.label, tsz, 600) + (t.n ? 6 + ptw(t.n, 11, 400) : 0) + tpad) : [];
  const tabsW = !tabWs.length ? 0 : Math.max(...tabWs) * tabWs.length + 14;
  const fltW = out.isPos ? 186 + g : out.isOrd && out.ord && out.ord.hasFilter ? ptw(out.ord.filter + ' only', 12, 400) + 38 + g : 0;
  const hintW = out.hasHint ? Math.min(200, ptw(out.hint, 12, 400)) + g : 0;
  let rW = 0;
  if (out.replay) rW += ptw(out.replayText, 12, 500) + 26 + g;
  if (out.frozen) rW += ptw(out.frozenText, 12, 400) + 8 + g;
  if (out.isPos) rW += ptw('Columns…', 13, 400) + 28 + g;
  if (out.isOrd && out.ord) {
    if (out.ord.armed) rW += ptw('Keep', 13, 400) + 26 + g + ptw(out.ord.armLabel, 13, 400) + 26 + g;
    else if (out.ord.notArmed) rW += ptw('Cancel All…', 13, 400) + 28 + g;
  }
  rW += o.toolsW || 0;
  if (tabsW + fltW + hintW + rW + g * 3 <= bw) return 'pf-bar';
  if (tabsW + fltW + hintW + 4 <= bw) return 'pf-bar pf-bar2';
  return 'pf-bar pf-bar3';
};
const tabCounts = (A, s) => {
  const P = KA.positions(A), O = KA.orders(A).filter(x => x.status !== 'Inactive'), FL = KA.fills(A).find(d => d.day === 0), C = KA.cancelled(A).find(d => d.day === 0);
  return {history: history(A).rows.length, positions: P.length, orders: O.length, filled: FL ? FL.rows.length : 0, cancelled: C ? C.rows.length : 0};
};
const main = (A, o, s) => {
  const st = A.st, tab = o.only || s.tab, rp = st.replay.on, frz = !st.conn.up && !rp, known = KA.known(A), past = !known && tab !== 'history';
  const counts = A.memo('pf.counts', [KA.positions(A), KA.orders(A), KA.fills(A), KA.cancelled(A), history(A)], () => tabCounts(A, s));
  // a replayed earlier day: IB keeps no positions, orders or fills of it, so the four tabs say so; History is a record and stays
  const out = {tab, past, isPos: tab === 'positions' && !past, isOrd: tab === 'orders' && !past, isFill: tab === 'filled' && !past, isCan: tab === 'cancelled' && !past, isHist: tab === 'history', tz: F.tzName(),
    pastText: F.isNY() ? 'Positions, orders and fills are known for today only, from midnight ET on.' : 'Positions, orders and fills are known for today only, from ' + F.hmIn(0, 0, {tz: true}) + ' on.',
    tabs: o.tabs === false || o.only ? [] : TABS.map(([id, label]) => ({k: 'pf-tab-' + id, label, n: (known || id === 'history') && (id !== 'history' || counts[id]) ? String(counts[id]) : '', cls: 'tab' + (tab === id ? ' on' : ''), pick: () => {if (tab !== id) A.do.leave(); A.put('portfolio', {tab: id, armAll: false});}})),
    hasTabs: o.tabs !== false && !o.only, bar: o.bar !== false,
    frozen: frz, frozenText: frz ? A.T.frozenSince(st.conn.lostAt) : '', // the banner above says that orders cannot be sent
    replay: rp && known && tab !== 'history', replayText: rp ? 'Positions as of ' + F.dateTime(st.replay.minute < 0 ? st.replay.day - 1 : st.replay.day, st.replay.minute < 0 ? st.replay.minute + 1440 : st.replay.minute, {tz: true}) : '',
    filters: [['all', 'All'], ['stocks', 'Stocks'], ['options', 'Options']].map(([id, label]) => ({k: 'pf-flt-' + id, label, cls: 'seg-i' + (s.filter === id ? ' on' : ''), pick: () => A.put('portfolio', {filter: id})})),
    whatIf: !!scen(A), note: KA.note(A, 'orders'), cn: {note: KA.note(A, 'columns')}, stop: e => {if (e && e.stopPropagation) e.stopPropagation();},
    columns: e => {A.put('portfolio', {cq: ''}); A.do.pop('portfolio.columns', e);}, colsOff: !!scen(A), colsCls: 'btn sm' + (scen(A) ? ' off' : ''), colsWhy: scen(A) ? 'What If uses its own columns. End What If to choose columns.' : ''};
  out.pos = out.isPos ? positions(A, o, s) : KA.NONE;
  out.hint = out.isPos && s.hold && out.pos.live ? 'Order held while you point here. Numbers keep updating.' : '';
  if (out.isPos && s.edit) {const p = KA.positions(A).find(x => x.id === s.edit.pid); out.hint = s.edit.col === 'qty' && p ? qtyWords(p, s.edit.text).text : 'Return pencils the change; nothing is sent from a cell. Esc leaves it.';}
  out.hasHint = !!out.hint;
  out.ord = out.isOrd ? orders(A, o, s) : KA.NONE;
  out.fill = out.isFill ? filled(A, o, s) : KA.NONE;
  out.can = out.isCan ? cancelled(A, o, s) : KA.NONE;
  out.hist = out.isHist ? hist(A, o, s) : KA.NONE;
  out.barCls = barClsOf(out, o);
  return out;
};
// keys: Up / Down move the selection inside the table that has it; Return runs its default action
const listOf = (A, s) => {
  const tab = s.tab, v = KA.vals(A, {portfolio: {}}).portfolio;
  if (tab === 'positions') return v.pos.ids.map(id => ['position', id]);
  if (tab === 'orders') return v.ord.sel || [];
  if (tab === 'filled') return (v.fill.ids || []).map(id => ['fill', id]);
  if (tab === 'history') return (v.hist.ids || []).map(id => ['fill', id]);
  return v.can.rows.filter(r => r.row).map(r => ['cancel', r.k.slice(5)]);
};
// the buttons of a row stand inside it at its right end, only while the pointer is on it (owner, 12-29). Set here: the visible right edge (--pf-rx) and what of that row they cover
const bars = (() => {
  const D = typeof document !== 'undefined' ? document : null;
  let root = null, was = null;
  // the figures of the row that the buttons touch (4 px of air counts): each goes as a whole; the symbol stays, its cell ends where the buttons begin
  const cover = (sc, k) => {
    const row = sc.querySelector('.pf-tr:hover'), acts = row && row.querySelector(':scope>.pf-acts'), hit = new Set();
    let cut = null;
    if (acts && acts.firstElementChild) {
      const left = acts.getBoundingClientRect().left - 4 * k, cells = [...row.children].filter(c => c !== acts), g = D.createRange();
      if (cells[0].getBoundingClientRect().right > left) {cut = cells[0]; const v = Math.round((cut.getBoundingClientRect().right - left) / k) + 'px'; if (cut.style.getPropertyValue('--pf-cut') !== v) cut.style.setProperty('--pf-cut', v); if (!cut.hasAttribute('data-pf-cut')) cut.setAttribute('data-pf-cut', '');}
      for (const c of cells.slice(1)) {g.selectNodeContents(c); const b = g.getBoundingClientRect(); if (b.width && b.right > left) hit.add(c);}
    }
    for (const c of sc.querySelectorAll('[data-pf-cut]')) if (c !== cut) c.removeAttribute('data-pf-cut');
    for (const c of sc.querySelectorAll('[data-pf-cov]')) if (!hit.has(c)) c.removeAttribute('data-pf-cov');
    for (const c of hit) if (!c.hasAttribute('data-pf-cov')) c.setAttribute('data-pf-cov', '');
  };
  const place = sc => {
    if (!sc || !sc.isConnected) return;
    const rv = Math.max(0, sc.scrollWidth - sc.clientWidth - sc.scrollLeft) + 'px';
    if (sc.style.getPropertyValue('--pf-rx') !== rv) sc.style.setProperty('--pf-rx', rv);
    const w = sc.getBoundingClientRect().width; if (w) cover(sc, w / (sc.offsetWidth || 1) || 1);
  };
  const sync = rt => {if (rt) root = rt; if (!root || !root.isConnected) return; for (const sc of root.querySelectorAll('.pf-scroll')) place(sc);};
  const onScroll = e => {const sc = e.target; if (sc && sc.classList && sc.classList.contains('pf-scroll')) place(sc);};
  const onOver = e => {const row = e.target && e.target.closest ? e.target.closest('.pf-tr') : null; if (row === was) return; const a = was && was.closest('.pf-scroll'), b = row && row.closest('.pf-scroll'); was = row; if (a && a !== b) place(a); if (b) place(b);};
  const mount = rt => {if (!D || !rt) return; root = rt; root.addEventListener('scroll', onScroll, true); root.addEventListener('mouseover', onOver, true); sync(rt);};
  const unmount = () => {if (!D) return; if (root) {root.removeEventListener('scroll', onScroll, true); root.removeEventListener('mouseover', onOver, true);} root = was = null;};
  return {mount, sync, unmount};
})();
KA.part('portfolio', {
  init: () => ({tab: 'positions', filter: 'all', symFilter: null, stm: ['old', 'nov'], histQ: '', impNote: '', impErr: '', impWeb: false, cols: null, widths: {}, pins: null, resizing: false, sort: null, hold: null, drag: null, cdrag: null, cell: null, edit: null, closed: {}, wclosed: {}, armAll: false, marks: false, modPx: '', modQty: ''}),
  bars, model, TABS, COLS, DEF, parsePx, qtyWords, shortSentence, history, costs, newIn, stmOf, histAccts, histAcct, allTrades: A => Object.keys(KA.accts).reduce((n, a) => n + history(A, a).rows.length, 0),
  vals: (A, o) => {
    o = o || {};
    const s = A.st.portfolio;
    return {...main(A, o, s), imp: importVals(A, s), stm: stmVals(A, s), pop: modPop(A, s), cols: chooser(A, s), list: o.list === false ? KA.NONE : list(A, o, s), working: working(A, o, s)};
  },
  cmd: (A, id, arg) => {
    if (id === 'portfolio.tab' && TABS.some(t => t[0] === arg)) {if (A.st.portfolio.tab !== arg) A.do.leave(); return A.put('portfolio', {tab: arg, armAll: false}), true;}
    if (id === 'portfolio.filter') return A.put('portfolio', {symFilter: arg || null}), true;
    if (id === 'cancelAll') {A.put('portfolio', {tab: 'orders', armAll: true}); return true;}
    if (id === 'portfolio.import') return importOpen(A), true;
    if (id === 'portfolio.noHistory') {const all = Object.keys(KA.accts), had = all.some(a => stmOf(A, a).length); all.forEach(a => {if (stmOf(A, a).length) setStm(A, a, []);}); if (!had) setStm(A, 'paper', ['nov']); A.put('hs', {acct: ''}); return A.put('portfolio', {impNote: '', histQ: ''}), true;}
    if (id === 'portfolio.columns') return A.put('portfolio', {cq: ''}), A.do.pop('portfolio.columns', arg || {x: 900, y: 200, w: 10, h: 10}), true;
    if (id === 'portfolio.resetColumns') return setCols(A, {cols: null, widths: {}, pins: null}, 'Columns are back to the default order and widths.'), true;
    if (id === 'portfolio.marks') return A.put('portfolio', {marks: !A.st.portfolio.marks}), true;
    return false;
  },
  key: (A, e) => {
    const sel = A.st.sel, s = A.st.portfolio;
    if (!sel || KU.typing(e) || A.st.ui.pop || A.st.ui.sheet) return false;
    if (s.cell && sel.kind === 'position' && sel.id === s.cell.pid && (e.key === 'ArrowLeft' || e.key === 'ArrowRight' || e.key === 'Enter')) {
      const C = ['qty', 'entry', 'stop', 'target'], i = C.indexOf(s.cell.col), p = KA.positions(A).find(x => x.id === sel.id);
      if (e.key === 'Enter') return p ? (startEdit(A, p, s.cell.col), true) : false;
      A.put('portfolio', {cell: {pid: sel.id, col: C[Math.max(0, Math.min(3, i + (e.key === 'ArrowRight' ? 1 : -1)))]}});
      return true;
    }
    if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown' && e.key !== 'Enter') return false;
    const L = listOf(A, s), i = L.findIndex(x => x[0] === sel.kind && x[1] === sel.id);
    if (i < 0) return false;
    if (e.key === 'Enter') {
      const v = KA.vals(A, {portfolio: {}}).portfolio, k = s.tab === 'positions' ? 'pf-p-' : s.tab === 'filled' ? 'pf-f-' : s.tab === 'cancelled' ? 'pf-c-' : null;
      const rows = s.tab === 'positions' ? v.pos.rows : s.tab === 'filled' ? v.fill.rows : s.tab === 'cancelled' ? v.can.rows : v.ord.work.concat(v.ord.done);
      const r = rows.find(x => x.k === (k ? k + sel.id : x.k) && (k || x.k.endsWith('-' + sel.id)));
      if (r && r.dbl) r.dbl();
      return true;
    }
    const j = Math.max(0, Math.min(L.length - 1, i + (e.key === 'ArrowDown' ? 1 : -1)));
    A.do.select(L[j][0], L[j][1]);
    return true;
  },
  esc: A => {const s = A.st.portfolio; if (s.edit) return A.put('portfolio', {edit: null}), true; if (s.cell) return A.put('portfolio', {cell: null}), true; if (s.armAll) return A.put('portfolio', {armAll: false}), true; return false;},
});
})();
