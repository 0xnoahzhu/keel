/* Keel app kit, part "review": the one review sheet (contract section 8: nothing sends without it). Prefix rv-. Guide: kit/app/guide/review.md
   Fragment overlay (the sheet, centred over the dimmed window, about 520 wide, at most 720 high). Options: {mode: 'LIVE' | 'PAPER'} (default KA.badge().mode).
   No slice: the review's state machine is core's st.review (open → asking → ok | refused → armed → sending). */
(() => {
const F = KD.fmt, MINUS = '−';
const n2 = v => F.n(v, 2), n0 = v => F.n(v, 0);
const sg = v => (v > 0 ? '+' : v < 0 ? MINUS : '') + n2(Math.abs(v));
const usd = v => (v < 0 ? MINUS : '') + '$' + n2(Math.abs(v));
const MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const expOf = id => {const s = String(id || ''); return s.length === 8 ? MON[+s.slice(4, 6) - 1] + ' ' + +s.slice(6) : s;};
const TITLE = {new: 'Review Order', modify: 'Review Change', close: 'Close Position', combo: 'Review Combo', exercise: 'Exercise Option'};

const preview = (A, rv, o) => {
  const p = rv.preview, st = rv.previewState, out = {asking: st === 'asking', ok: st === 'ok' && !!p, refused: st === 'refused', rows: [], ext: '', extOn: false, caption: 'IB preview'};
  if (!out.ok) return out;
  const ok = v => typeof v === 'number' && isFinite(v);
  out.lines = [];
  const row = (label, a, b, c, k) => out.rows.push({label, a, b, c, k});
  const line = (label, value, k) => out.lines.push({label, value, k});
  if (o.kind === 'combo') {
    out.caption = 'IB preview (Keel estimate of the combination)';
    line('Buying power used', n2(p.buyingPower), 'rv-p-bp');
    line('Commission', 'Est. $' + n2(p.commissionMin) + ' \u2013 $' + n2(p.commissionMax), 'rv-p-comm');
    return out;
  }
  if (o.kind === 'exercise') {line('Commission', o.action === 'lapse' ? 'None' : 'Est. $' + n2(p.commissionMin), 'rv-p-comm'); return out;}
  if (ok(p.initMarginChange)) row('Initial margin', n2(p.initMarginBefore), sg(p.initMarginChange), n2(p.initMarginAfter), 'rv-p-im');
  if (ok(p.maintMarginChange)) row('Maintenance margin', n2(p.maintMarginBefore), sg(p.maintMarginChange), n2(p.maintMarginAfter), 'rv-p-mm');
  if (ok(p.equityWithLoanAfter)) row('Equity with loan', n2(p.equityWithLoanBefore), sg(p.equityWithLoanAfter - p.equityWithLoanBefore), n2(p.equityWithLoanAfter), 'rv-p-ewl');
  line('Commission', 'Est. $' + n2(p.commissionMin) + ' \u2013 $' + n2(p.commissionMax), 'rv-p-comm');
  out.head = out.rows.length > 0;
  if (!out.head) line('Margin', 'IBKR sent no margin change for this order', 'rv-p-nomgn');
  if (o.hours && o.hours !== 'regular' && !o.kind) {
    out.extOn = true;
    // mock-only figure: the mock what-if sends no outside-hours fields; Extended hours shows one derived from the order's margin change (guide: mock-only figures)
    out.ext = o.hours === 'extended' ? 'Margin outside regular hours (IBKR estimate): ' + n2(p.initMarginBefore + p.initMarginChange * 1.5) + ' initial' : 'IBKR sent no outside-hours margin for this order.';
  }
  return out;
};

// the rows a type adds under the sentence (r13/ORDER-WINDOW-TYPES.md 4.2 and 3): from the order record, priced now by KD.orderLevels
const CHECKED = 'The IB preview. This type is not in IB\'s API documentation.';
const typeRows = (A, o) => {
const rv = A.st.review, tk = rv && rv.tick != null ? rv.tick : A.st.tick, oc = o.kind === 'opt' && o.opt ? o.opt : null; // the rows are priced at the tick the sentence was written at (review S4)
const ps = KA.twPrice(A.st, o.sym, oc), noLive = !ps.showQuote;
const E = KD.entryOf && (KD.ORDER_MENU || []).find(e => e.id === KD.entryOf(o.type, o.tif)), q = E && (oc ? KD.optionQuote(o.sym, oc, tk) : A.st.conn.up && !A.st.replay.on ? KD.quote(o.sym, tk) : A.q(o.sym));
if (!E || !q || /^(LMT|MKT)$/.test(E.id)) return [];
const buy = o.side !== 'SELL', pg = /^(MIDPRICE|REL)$/.test(o.type), L = KD.orderLevels({sym: o.sym, opt: oc, side: o.side, type: o.type, tif: o.tif, entry: pg ? null : o.px, trigger: o.stop, trail: o.trail, initStop: o.initStop, lmtOffset: o.lmtOffset, offset: o.offset, offsetMode: o.offsetMode, cap: o.cap || (pg ? o.px : null)}, tk);
const rows = [], r = (label, value) => rows.push({label, value, k: 'rv-ty-' + rows.length}), near = buy ? q.ask : q.bid, sd = buy ? 'the ask' : 'the bid';
const away = v => {const dd = v - q.last, pc = Math.abs(dd / q.last) * 100; return F.n(pc, 1) + ' % ' + (dd >= 0 ? 'above' : 'below') + ' the last price (' + n2(q.last) + ')';};
const TRIG = oc ? 'Double bid/ask (IBKR default for options)' : 'Last (IBKR default for stocks)', cap = L.cap != null ? n2(L.cap) : 'None', au = KD.auctionAt ? KD.auctionAt(E.id) : null;
const trw = o.trail ? (o.trail.pct != null && !(o.trail.amt > 0) ? +o.trail.pct + ' %' : n2(o.trail.amt)) : '';
switch (E.id) {
case 'MTL': if (!noLive) r('Now', 'about ' + n2(near) + ' (' + sd + ')'); r('Then', 'what does not fill at once waits as a limit at its first price'); break;
case 'MIDPRICE': if (!noLive) r('Now', 'midpoint ' + F.n(L.mid, 3)); r('Price cap', cap); break;
case 'STP': r('Stop', n2(L.stop) + (noLive ? '' : ', ' + away(L.stop))); r('Then', 'a market order'); r('Triggers on', TRIG); break;
case 'STP LMT': r('Stop', n2(L.stop) + (noLive ? '' : ', ' + away(L.stop))); r('Then', 'a limit order at ' + n2(L.limit)); r('Triggers on', TRIG); break;
case 'TRAIL': case 'TRAIL LIMIT': if (!noLive || o.initStop > 0) r('Stop now', n2(noLive ? o.initStop : L.start) + ', ' + trw + ' behind'); else r('Trail', trw + ' behind'); r('Moves', buy ? 'down with the price, never up' : 'up with the price, never down');
  r('Then', E.id === 'TRAIL' ? 'a market order' : 'a limit order ' + n2(+o.lmtOffset || 0) + ' past the stop' + (!noLive || o.initStop > 0 ? ' (' + n2(noLive ? o.initStop + (buy ? +o.lmtOffset || 0 : -(+o.lmtOffset || 0)) : L.limit) + ' now)' : '')); break;
case 'TRAIL MIT': if (!noLive) r('Trigger now', n2(L.start) + ', ' + trw + (L.start > q.last ? ' above' : ' below')); else if (o.initStop > 0) r('Trigger now', n2(o.initStop)); else r('Trail', trw); r('Moves', buy ? 'up with the price, never down' : 'down with the price, never up'); r('Then', 'a market order'); break;
case 'MIT': r('Trigger', n2(L.trigger) + (noLive ? '' : ', ' + away(L.trigger))); r('Then', 'a market order'); break;
case 'LIT': r('Trigger', n2(L.trigger)); r('Then', 'a limit order at ' + n2(L.limit)); break;
case 'MKT+OPG': case 'LMT+OPG': if (au) r('Auction', 'opening, ' + au.time + ' ' + F.tzName() + ', ' + au.day.replace(',', '')); if (E.id === 'LMT+OPG') r('Limit', n2(o.px)); break;
case 'MOC': case 'LOC': if (au) r('Auction', 'closing, ' + au.time + ' ' + F.tzName() + ' ' + (au.today ? 'today' : au.day.replace(',', ''))); if (E.id === 'LOC') r('Limit', n2(o.px)); break;
case 'REL': if (!noLive) {const ofw = o.offsetMode === 'pct' ? F.n(+o.offset || 0, 2) + ' %' : n2(+o.offset || 0), dq = Math.abs(Math.abs(L.peg - L.base) - (o.offsetMode === 'pct' ? 0 : +o.offset || 0)) > 1e-9;
  r('Now', n2(L.peg) + ' (' + (buy ? 'bid ' : 'ask ') + n2(L.base) + (buy ? ' + ' : ' − ') + ofw + (dq && o.offsetMode !== 'pct' ? ', on the ' + n2(q.tick || 0.01) + ' price step' : '') + ')');} r('Moves', 'with the ' + (buy ? 'bid' : 'ask')); r('Price cap', cap); break;
case 'SNAP MID': case 'SNAP MKT': if (!noLive) r('Set at', 'about ' + n2(L.peg) + ' when IB receives it, then it does not move'); break;
default: break;
}
if (oc && /^(TRAIL|TRAIL LIMIT|MIT|LIT)$/.test(E.id)) r('Triggers on', TRIG); // an option's trailing and touched orders trigger on the bid and ask too (4.2)
if (E.evidence === 'paper') r('Checked by', CHECKED);
return rows;
};

const build = (A, opts) => {
  const st = A.st, rv = st.review, sh = st.ui.sheet;
  if (!rv || !sh || sh.id !== 'review') return {on: false};
  const o = rv.order, b = KA.badge(), mode = /^(LIVE|PAPER)$/.test(opts.mode) ? opts.mode : b.mode, live = mode === 'LIVE', kind = rv.kind;
  const stock = !o.kind && kind !== 'combo' && kind !== 'exercise';
  const v = {on: true, title: TITLE[kind] || 'Review Order', under: b.under, mode, modeCls: live ? 'tag err' : b.cls, sentence: KA.halfText(A, rv.sentence), k: 'rv-' + kind};
  // what the kind adds
  v.isModify = kind === 'modify';
  v.changes = (rv.changes || []).map(c => ({label: c.label, from: c.from, to: c.to}));
  v.modLine = KD.HOURS.sentences.work;
  const cx = (rv.cancels || []).map(id => st.book.orders.find(x => x.id === id)).filter(Boolean).map(x => x && KA.orderView(A, x).title + ' (' + n0(x.qty - (x.filled || 0)) + ' shares)');
  v.cancels = cx.length ? 'This also cancels: ' + cx.join(', ') : '';
  v.cancelsOn = !!v.cancels;
  v.realized = kind === 'close' && rv.realized != null ? 'Realizes about ' + (rv.realized < 0 ? MINUS : '+') + '$' + n2(Math.abs(rv.realized)) + ' at this price (Keel estimate).' : '';
  v.realizedOn = !!v.realized;
  // the attached stop and target: they are sent with the order, so the sheet names them (review of 2026-12-20)
  const bk = kind === 'new' && stock && o.bracket ? o.bracket : null, exitSide = o.side === 'BUY' ? 'Sell' : 'Buy';
  const bparts = bk ? [bk.stop ? exitSide + ' ' + (st.prefs && st.prefs.bracketStopType === 'STP' ? 'stop ' : 'stop limit ') + n2(bk.stop) : '', bk.target ? exitSide + ' limit ' + n2(bk.target) : ''].filter(Boolean) : [];
  v.brkOn = bparts.length > 0;
  v.brk = v.brkOn ? 'Sent with it as attached orders, good till cancelled: ' + bparts.join(' and ') + '.' + (bparts.length === 2 ? ' When one fills, the other is cancelled.' : '') : '';
  const bq = o.qty || 0, be = o.px || 0, bs = o.side === 'BUY' ? 1 : -1;
  v.brkNums = v.brkOn && be ? [bk.stop ? 'At the stop: ' + (bs * (bk.stop - be) < 0 ? MINUS : '+') + '$' + n2(Math.abs((bk.stop - be) * bq)) : '', bk.target ? 'At the target: ' + (bs * (bk.target - be) < 0 ? MINUS : '+') + '$' + n2(Math.abs((bk.target - be) * bq)) : ''].filter(Boolean).join(' · ') + ' (Keel estimate from the limit price)' : '';
  v.brkNumsOn = !!v.brkNums;
  v.ty = (stock || (o.kind === 'opt' && !!o.opt)) && (kind === 'new' || kind === 'modify') ? typeRows(A, o) : [];
  const ga = o.goodAfter && o.goodAfter.minute != null ? o.goodAfter : null, nyOf = (d, m) => F.hmIn(d, m, {zone: 'ny', tz: true}) + ', ' + F.dayLabel(d);
  if (ga) {v.ty = v.ty.concat([{label: 'Good after', value: F.hmIn(ga.day, ga.minute, {tz: true, refDay: KD.tradeDate(A.moment.day, A.moment.minute)}), k: 'rv-ty-ga'}]); if (!F.isNY()) v.ty.push({label: 'New York time', value: nyOf(ga.day, ga.minute), k: 'rv-ty-gany'});}
  const tc = (o.conditions || []).find(c => c && c.kind === 'time' && c.minute != null);
  if (tc && !F.isNY()) v.ty = v.ty.concat([{label: 'Condition (NY time)', value: (tc.op || 'after') + ' ' + nyOf(tc.day || 0, tc.minute), k: 'rv-ty-tcny'}]);
  v.tyOn = v.ty.length > 0;
  v.isCombo = kind === 'combo';
  if (v.isCombo) {
    const s = rv.stats || {};
    v.legs = (o.legs || []).map((l, i) => ({k: 'rv-leg-' + i, side: l.qty > 0 ? 'Buy' : 'Sell', sideCls: l.qty > 0 ? 'up' : 'down', qty: n0(Math.abs(l.qty)), what: l.kind === 'opt' || l.right ? l.sym + ' ' + expOf(l.expiryId) + ' ' + F.n(l.strike, l.strike % 1 ? 1 : 0) + ' ' + (l.right === 'C' ? 'Call' : 'Put') : l.sym + ' shares', px: l.price != null ? n2(l.price) : ''}));
    v.net = 'Net ' + (s.netLabel || 'debit') + ' ' + usd(Math.abs(s.net || 0));
    v.maxLoss = s.unlimitedLoss ? 'Unlimited' : s.maxLoss != null ? usd(-Math.abs(s.maxLoss)) : '—';
    v.maxGain = s.unlimitedProfit ? 'Unlimited' : s.maxProfit != null ? '+' + usd(Math.abs(s.maxProfit)) : '—';
  }
  v.isExercise = kind === 'exercise';
  if (v.isExercise) {
    const pos = KA.positions(A).find(p => p.id === rv.positionId) || o, lapse = o.action === 'lapse', call = (pos.right || o.right) !== 'P', sh100 = o.qty * (pos.mult || o.mult || 100), strike = pos.strike != null ? pos.strike : o.strike || 0;
    v.exAction = lapse ? 'Do not exercise (lapse)' : 'Exercise';
    v.exLine = 'Sent to IB as an instruction.';
    v.exWhat = lapse ? 'The option expires worthless: nothing changes in shares or cash.' : (call ? 'You buy ' : 'You sell ') + n0(sh100) + ' ' + o.sym + ' at ' + n2(strike) + ': cash ' + (call ? 'falls' : 'rises') + ' by $' + n2(sh100 * strike) + '.';
  }
  // the coverage bar: stock and ETF orders; a single option shows the sentence for the hours of its own contract
  const isOpt = o.kind === 'opt' && !!o.opt && (kind === 'new' || kind === 'modify');
  v.hoursOn = (stock || isOpt) && !!o.sym;
  v.hours = v.hoursOn ? KHR.vals({order: {sym: o.sym, kind: isOpt ? 'OPT' : 'STK', type: o.type, tif: o.tif, hours: o.hours, bracket: !!o.bracket, working: kind === 'modify'}, moment: KA.hoursMoment(A)}) : {};
  // IB's preview
  v.pv = preview(A, rv, o);
  v.pvAsk = 'Asking IBKR…';
  const ref = rv.refusal;
  v.refusal = ref ? ref.text : '';
  v.fixes = ref ? ref.fixes.map((f, i) => ({label: f.label, k: 'rv-fix-' + i, run: () => A.do.reviewFix(i)})) : [];
  v.fixesOn = v.fixes.length > 0;
  v.noSend = !!ref && !v.fixes.length;
  // IBKR's suggested size (mock: sent when the order is large; units are shares)
  const big = (rv.warnings || []).some(w => w.id === 'size') && v.pv.ok && kind === 'new', ps = KA.twPrice(st, o.sym, o.opt);
  const q = big && A.q(o.sym), refPx = o.px || (ps.showQuote && q ? q.last : 0), sug = big && refPx > 0 ? Math.max(1, Math.floor((KA.account(A).netLiq * 0.25) / refPx)) : 0;
  v.sugOn = sug > 0 && sug < o.qty;
  v.sug = v.sugOn ? 'IBKR suggests at most ' + n0(sug) + ' shares' : '';
  v.useSug = () => {if (!v.sugOn) return; A.do.cancelReview(); A.do.draft({qtyMode: 'shares', qty: sug}); A.do.review();};
  v.sugOk = v.sugOn && !!rv.draftId;
  // warnings
  v.warns = (rv.warnings || []).map(w => ({text: w.text, k: 'rv-w-' + w.id, must: !!w.mustTick, plain: !w.mustTick, cls: 'rv-warn' + (w.mustTick && !w.ticked ? ' rv-hot' : ''), chk: 'chk' + (w.ticked ? ' on' : ''), tick: () => A.do.reviewTick(w.id)}));
  v.warnsOn = v.warns.length > 0;
  // the buttons
  const sending = rv.state === 'sending';
  v.armed = !!rv.armed;
  v.arming = !rv.waited && !sending && !(rv.ex && rv.ex.unsteady);
  v.why = rv.armed ? '' : rv.why || '';
  v.whyOn = !!v.why && !sending && !rv.refusal;
  v.confirm = () => A.do.confirm();
  v.cancel = () => A.do.cancelReview();
  v.confirmLabel = sending ? 'Sending…' : live ? 'Confirm on LIVE' : 'Confirm';
  v.confirmCls = 'btn lgc rv-ok ' + (live ? 'rv-live' : 'pri') + (rv.armed ? '' : ' off');
  v.cancelCls = 'btn lgc' + (sending ? ' off' : '');
  v.confirmTip = rv.armed ? 'Send to IBKR (Return)' : v.why;
  return v;
};

KA.part('review', {vals: (A, opts) => build(A, opts || {})});
})();
