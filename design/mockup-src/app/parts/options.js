/* Keel app kit, part "options": the option chain and the strategy builder. Fragments main (header, expiry chips, chain; 520 to 1100 wide, from 360 high),
   builder (320 to 440 wide), overlay (the column chooser popover options.cols). Options {sym, box: {w, h}, split, gateway}. Slice st.options. Prefix op-.
   Commands: options.exercise (positionId), options.prevExpiry, options.nextExpiry, options.clear, options.review, options.template (id), options.columns */
(() => {
const INNER = [['bid', 'Bid', 60], ['ask', 'Ask', 60], ['last', 'Last', 50], ['mark', 'Mark', 50], ['iv', 'IV', 46], ['delta', 'Delta', 56], ['gamma', 'Gamma', 60], ['theta', 'Theta', 56], ['vega', 'Vega', 52], ['oi', 'Open int.', 64], ['volume', 'Volume', 56]];
const DEF = ['bid', 'ask', 'last', 'iv', 'delta', 'oi', 'volume'], SW = 96, ROWH = 26, CHIPW = 132;
const TIPS = {bid: 'Click to sell one of this contract', ask: 'Click to buy one of this contract', last: 'Last trade price', mark: 'IB mark price (theoretical)', iv: 'Implied volatility (IB model)', delta: 'Delta (IB model)', gamma: 'Gamma (IB model)', theta: 'Theta per day (IB model)', vega: 'Vega per volatility point (IB model)', oi: 'Open interest (yesterday, from IB)', volume: 'Volume today'};
const WORDS = {bid: 'bid', mid: 'mid', ask: 'ask'}, F = () => KD.fmt, r2 = v => Math.round(v * 100) / 100, abs = Math.abs;
const sdp = step => (step % 1 ? (abs(step * 10 - Math.round(step * 10)) > 1e-9 ? 2 : 1) : 0);
const legKey = l => (l.kind === 'stk' ? 'stk' : l.expiryId + l.right + l.strike);
const expOf = id => KD.EXPIRIES.find(e => e.id === id) || {label: id, long: id};
const words = (sym, l) => (l.kind === 'stk' ? F().n(abs(l.qty), 0) + ' ' + sym + ' shares' : expOf(l.expiryId).label + ' ' + l.strike + ' ' + (l.right === 'C' ? 'Call' : 'Put'));
const tickOf = st => (st.conn.up ? st.tick : st.conn.lostTick);
// columns per side for a width: from the inside out (Bid, Ask first) while both sides fit
const fitCols = (chosen, w) => {
  const want = INNER.filter(c => chosen.includes(c[0])), out = [];
  let used = SW + 20;
  for (const c of want) {if (used + 2 * c[2] > w && out.length >= 2) break; out.push(c); used += 2 * c[2];}
  return out;
};
// strikes inside the expected move (±1 sigma)
const inMove = (c, s) => abs(s - c.spot) <= c.expectedMove;
// one sorted map of held option contracts of sym: key -> qty
const heldOf = (A, sym) => {
  const m = {};
  KA.positions(A).forEach(p => {if (p.sym === sym && p.kind === 'OPT' && p.right) m[p.expiryId + p.right + p.strike] = p.qty;});
  return m;
};
const workOf = (A, sym) => {
  const m = {};
  KA.orders(A, sym).forEach(o => {(o.legs || (o.opt ? [o.opt] : [])).forEach(l => {if (l.right) m[l.expiryId + l.right + l.strike] = 1;});});
  return m;
};
const slice = (A, sym) => (A.st.options.bySym[sym] || {legs: [], net: '', tif: 'DAY', name: ''});
const setSym = (A, sym, patch) => A.put('options', o => ({bySym: {...o.bySym, [sym]: {...(o.bySym[sym] || {legs: [], net: '', tif: 'DAY', name: ''}), ...patch}}}));
const expiryOf = (A, sym) => {const ex = KD.expiries(sym), id = A.st.options.exp[sym]; return ex.find(e => e.id === id) || ex.find(e => e.dte >= 5) || ex[0];};
const chainOf = (A, sym, id) => {const tk = tickOf(A.st); return A.memo('op.chain.' + sym + id, [tk], () => KD.chain(sym, id, tk));};
// add n of a contract (negative = sell); the same cell stacks, the opposite cell offsets, zero removes the leg
const addLeg = (legs, leg, n) => {
  const k = legKey(leg), i = legs.findIndex(l => legKey(l) === k);
  if (i < 0) return n ? legs.concat([{...leg, qty: n}]) : legs;
  const q = legs[i].qty + n;
  return q ? legs.map((l, j) => (j === i ? {...l, qty: q, held: l.kind === 'stk' && q > 0 ? l.held : false} : l)) : legs.filter((l, j) => j !== i);
};
// the legs with today's prices (mid, bid, ask) and the combination's prices per unit
const priced = (A, sym, legs) => {
  const q = A.q(sym);
  return legs.map(l => {
    if (l.kind === 'stk') return {...l, sym, price: q ? q.last : 0, bid: q ? q.bid : 0, ask: q ? q.ask : 0, iv: null};
    const c = chainOf(A, sym, l.expiryId), r = c && c.rows.find(x => x.strike === l.strike), o = r ? (l.right === 'C' ? r.call : r.put) : null;
    return {...l, sym, price: o ? o.mid : 0, bid: o ? o.bid : 0, ask: o ? o.ask : 0, iv: o ? o.iv : null};
  });
};
const unit = l => (l.kind === 'stk' ? l.qty / 100 : l.qty);
const comboPx = pl0 => {
  const pl = pl0.filter(l => !(l.kind === 'stk' && l.held)); // shares you hold are not bought again
  const mid = pl.reduce((s, l) => s + unit(l) * l.price, 0);
  const ask = pl.reduce((s, l) => s + unit(l) * (l.qty > 0 ? l.ask : l.bid), 0), bid = pl.reduce((s, l) => s + unit(l) * (l.qty > 0 ? l.bid : l.ask), 0);
  return {mid: r2(mid), bid: r2(mid >= 0 ? bid : ask), ask: r2(mid >= 0 ? ask : bid)};
};
const optVol = sym => {const a = Math.round((KD.SY[sym].avgVolume * 0.000767) / 1000) * 1000, q = KD.SY[sym]; return {avg: a, today: Math.round((a * (1 + abs(q.chg) * 0.09)) / 1000) * 1000};}; // mock-only figure
const ADJ = {NVDA: 167.5}; // mock: one adjusted (non-standard) contract per demo symbol

const tplsOf = (sym, exp) => {try {return KD.templates(sym, exp.id);} catch (e) {return [];}};
const applyTpl = (A, sym, t) => {
  const prev = slice(A, sym);
  setSym(A, sym, {legs: t.legs.map(l => ({kind: l.kind, right: l.right, strike: l.strike, expiryId: l.expiryId, qty: l.qty, held: !!l.held})), name: t.name, net: ''});
  A.do.note({where: 'options.' + sym, text: t.name + ': ' + t.legs.length + (t.legs.length === 1 ? ' leg.' : ' legs.'), undo: {label: 'Undo ' + t.name, run: () => setSym(A, sym, prev)}});
};
const clearLegs = (A, sym) => {
  const prev = slice(A, sym);
  if (!prev.legs.length) return false;
  setSym(A, sym, {legs: [], name: '', net: ''});
  A.do.note({where: 'options.' + sym, text: 'Cleared ' + prev.legs.length + (prev.legs.length === 1 ? ' leg.' : ' legs.'), undo: {label: 'Undo Clear', run: () => setSym(A, sym, prev)}});
  return true;
};
const review = (A, sym) => {
  const s = slice(A, sym), pl = priced(A, sym, s.legs), px = comboPx(pl), typed = parseFloat(s.net);
  if (!pl.length) return false;
  return A.do.review({kind: 'combo', sym, legs: pl.map(l => ({kind: l.kind, sym, right: l.right, strike: l.strike, expiryId: l.expiryId, qty: l.qty, price: l.price, held: !!l.held})), name: s.name || 'combination', net: r2((typed > 0 ? typed : abs(px.mid)) * 100), tif: s.tif}); // core takes the net in dollars per combination (KD.strategyStats' unit); the field shows IB's per-share price
};
const stepExp = (A, sym, d) => {
  const ex = KD.expiries(sym), cur = expiryOf(A, sym), i = ex.findIndex(e => e.id === cur.id), j = Math.max(0, Math.min(ex.length - 1, i + d));
  if (!ex.length || i === j) return false;
  A.put('options', o => {const off = o.chipOff[sym] || 0, fit = o.chipFit || 6; return {exp: {...o.exp, [sym]: ex[j].id}, chipOff: {...o.chipOff, [sym]: j < off ? j : j >= off + fit ? j - fit + 1 : off}};});
  return true;
};
let scrolled = '';
const scrollAtm = (A, key, idx) => {
  if (scrolled === key) return;
  scrolled = key;
  A.after('options.scroll', 20, () => {
    const d = typeof document !== 'undefined' && document, el = d && d.querySelector('[data-k=op-chain]');
    if (el) el.scrollTop = Math.max(0, (idx + 2) * ROWH - el.clientHeight / 2);
  });
};

KA.part('options', {
  init: () => ({bySym: {}, exp: {}, cols: DEF, cur: null, focus: false, at: null, chipOff: {}, chipFit: 6}),
  vals: (A, opts) => {
    const st = A.st, o = st.options, sym = (opts && opts.sym) || st.nav.sym, I = KD.SY[sym], box = (opts && opts.box) || {w: 900, h: 460}, Fm = F();
    const split = opts && opts.split !== undefined ? !!opts.split : box.w >= 980, gw = (opts && opts.gateway) || 10.5;
    const can = A.can.trade, q = A.q(sym), mom = A.moment, conn = st.conn, frozen = !conn.up;
    const note = KA.note(A, 'options.' + sym);
    if (!I) return {on: false};
    const index = I.type === 'IND';
    const up = q && q.chg >= 0;
    const head = {sym, name: I.name, last: q ? Fm.n(q.last, Fm.dp(sym)) : '—', chg: q ? Fm.sg(q.chg) + ' (' + Fm.pct(q.chgPct) + ')' : '', chgCls: 'num op-chg ' + (up ? 'up' : 'down'),
      arrowUp: !!up, arrowDn: !up, frozen, frozenText: frozen ? 'Frozen since ' + conn.lostAt + ' ET' : '', frozenTip: 'Not connected to IB Gateway: quotes and the chain stopped at ' + conn.lostAt + ' ET.',
      delayed: !!q && q.dataType === 'delayed', replay: !mom.live, replayText: 'IB keeps no history of option chains. This is today\'s chain.',
      tradeCls: 'btn sm' + (can.ok && !index ? '' : ' off'), why: index ? sym + ' is an index: it cannot be traded. Trade its ETF or its options.' : can.ok ? '' : can.why,
      tradable: !index, buy: () => A.do.ticket({sym, side: 'BUY'}), sell: () => A.do.ticket({sym, side: 'SELL'}), buyTip: 'Open the order ticket to buy ' + sym + ' shares', sellTip: 'Open the order ticket to sell ' + sym + ' shares'};
    if (index) return {on: true, index: true, live: false, head, split: false, note, cls: 'op',
      idx: {text: sym + ' is an index: Keel has no option chain for it. Trade its ETF or its options.', proxy: I.proxy || 'SPY', label: 'Open ' + (I.proxy || 'SPY') + ' Options', go: () => A.do.symbol(I.proxy || 'SPY', {page: 'trade', view: 'options'})},
      b: {on: true, has: false, empty: true, tpls: [], name: '', count: '', emptyText: 'Strategies are built on stocks and ETFs. Open ' + (I.proxy || 'SPY') + ' Options to build one.'}, cols: {on: false}};
    const ex = KD.expiries(sym), exp = expiryOf(A, sym), c = chainOf(A, sym, exp.id), dp = sdp(c.step), legs = slice(A, sym).legs;
    const lm = {}; legs.forEach(l => {lm[legKey(l)] = l.qty;});
    const held = A.memo('op.held.' + sym, [KA.positions(A)], () => heldOf(A, sym)), work = A.memo('op.work.' + sym, [KA.orders(A, sym)], () => workOf(A, sym));
    const ivr = c.ivRank, ivWord = ivr < 30 ? 'low' : ivr < 60 ? 'mid' : 'high', ov = optVol(sym);
    Object.assign(head, {iv: Fm.n(c.iv * 100, 1) + '%', ivRank: String(ivr), ivWord, ivBar: 'width: ' + ivr + '%', em: '±$' + Fm.n(exp.expectedMove, 2), emExp: exp.label,
      vol: 'Options volume today ' + Fm.k(ov.today).toUpperCase() + ' · avg ' + Fm.k(ov.avg).toUpperCase(), ivTip: 'Implied volatility of the at-the-money options (IB model)',
      ivrTip: 'IV rank: where today\'s IV sits in its 52-week range (0 to 100), computed by Keel from IB\'s daily IV history', emTip: 'Expected move by ' + exp.long + ': ±1 standard deviation from the IV (IB model)',
      volTip: 'Option volume of ' + sym + ' today and its average, from IB (generic ticks 100 and 105)', greeksTip: 'Greeks and implied volatility come from IB\'s option model (tickOptionComputation)'});
    // expiry chips: a window of the chips that fit, with arrows
    const chainW = split ? box.w - 341 : box.w, fit = Math.max(2, Math.floor((chainW - 24 - 56) / CHIPW));
    if (o.chipFit !== fit) A.after('options.fit', 0, () => A.put('options', {chipFit: fit}));
    const off = Math.min(o.chipOff[sym] || 0, Math.max(0, ex.length - fit)), more = ex.length > fit;
    const chips = {items: ex.slice(more ? off : 0, more ? off + fit : ex.length).map(e => ({k: 'op-exp-' + e.id, label: e.label, dte: e.dte ? e.dte + 'd' : 'Today', em: '±' + Fm.n(e.expectedMove, 2), earn: !!e.spansEarnings,
      cls: 'op-chip' + (e.id === exp.id ? ' on' : ''), tip: e.long + ': ' + (e.dte ? e.dte + ' days left' : 'expires today') + ', expected move ±$' + Fm.n(e.expectedMove, 2) + ' (±' + Fm.n(e.expectedMovePct, 1) + '%). Last trade 4:00 PM ET.',
      pick: () => A.put('options', x => ({exp: {...x.exp, [sym]: e.id}}))})),
      more, lCls: 'btn sm icon plain' + (more && off > 0 ? '' : ' off'), rCls: 'btn sm icon plain' + (more && off + fit < ex.length ? '' : ' off'),
      left: () => A.put('options', x => ({chipOff: {...x.chipOff, [sym]: Math.max(0, off - 1)}})), right: () => A.put('options', x => ({chipOff: {...x.chipOff, [sym]: Math.min(ex.length - fit, off + 1)}}))};
    const grp = {exp: exp.long + ' · ' + (exp.dte ? exp.dte + (exp.dte === 1 ? ' day' : ' days') : 'expires today') + ' · Last trade 4:00 PM ET', expTip: 'IB\'s last trading time for this expiry (from contract details)'};
    // columns that fit, the grid template, the header
    const cols = fitCols(o.cols, chainW), n = cols.length, gc = cols.map(x => 'minmax(' + x[2] + 'px,1fr)');
    const tmpl = '--cols: ' + gc.slice().reverse().concat(['minmax(' + SW + 'px,1.2fr)'], gc).join(' ');
    const callCols = cols.slice(2).reverse().concat(cols.slice(0, 2)), putCols = cols;
    const ths = callCols.map(x => ({t: x[1], cls: 'th num', tip: TIPS[x[0]]})).concat([{t: 'Strike', cls: 'th op-sth', tip: 'Strike price'}], putCols.map(x => ({t: x[1], cls: 'th num', tip: TIPS[x[0]]})));
    const colMenu = e => A.do.ctx(e, INNER.map(x => (x[0] === 'bid' || x[0] === 'ask' ? {label: x[1], off: true, why: 'Bid and Ask are always shown.'} : {label: x[1], chk: o.cols.includes(x[0]), run: () => A.put('options', y => ({cols: y.cols.includes(x[0]) ? y.cols.filter(z => z !== x[0]) : INNER.map(z => z[0]).filter(z => y.cols.includes(z) || z === x[0])}))})));
    // rows
    const cur = o.cur || {i: c.atmIdx, c: 1}, curOn = o.focus;
    const rows = A.memo('op.rows', [c, o.cols, chainW, legs, held, work, cur, curOn, can.ok], () => {
      const out = [], fmtc = (k, x, cut) => {
        if (x[k] == null || cut) return '—';
        if (k === 'iv') return Fm.n(x.iv * 100, 1);
        if (k === 'delta' || k === 'gamma' || k === 'theta' || k === 'vega') return Fm.n(x[k], k === 'gamma' ? 4 : k === 'delta' ? 2 : 3);
        if (k === 'oi' || k === 'volume') return x[k] >= 1e4 ? Fm.k(x[k]).toUpperCase() : Fm.n(x[k], 0);
        if (k === 'mark') return Fm.n(x.mid, 2);
        return Fm.n(x[k], 2);
      };
      const emIn = c.rows.map(r => inMove(c, r.strike)), first = emIn.indexOf(true), last = emIn.lastIndexOf(true);
      let spotDone = false;
      const spotRow = () => ({spot: true, k: false, cls: 'tr op-spot', px: Fm.n(c.spot, Fm.dp(sym)), lStyle: 'grid-column: 1 / span ' + n, rStyle: 'grid-column: ' + (n + 2) + ' / span ' + n,
        buy: () => setSym(A, sym, {legs: addLeg(slice(A, sym).legs, {kind: 'stk'}, 100), name: ''}), sell: () => setSym(A, sym, {legs: addLeg(slice(A, sym).legs, {kind: 'stk'}, -100), name: ''}),
        buyTip: 'Add a leg that buys 100 ' + sym + ' shares', sellTip: 'Add a leg that sells 100 ' + sym + ' shares', stk: lm.stk ? (lm.stk > 0 ? '+' : '−') + Fm.n(abs(lm.stk), 0) + ' sh' : ''});
      c.rows.forEach((r, i) => {
        if (!spotDone && r.strike > c.spot) {out.push(spotRow()); spotDone = true;}
        const cut = i === c.rows.length - 1, adj = ADJ[sym] === r.strike && exp.dte >= 5;
        const side = (right, x, itm, keys) => keys.map(col => {
          const k = col[0], key = exp.id + right + r.strike, q0 = lm[key] || 0, ci = (right === 'C' ? 0 : 2) + (k === 'ask' ? 1 : 0), act = k === 'bid' || k === 'ask';
          const leg = {kind: 'opt', right, strike: r.strike, expiryId: exp.id}, nm = sym + ' ' + exp.label + ' ' + r.strike + ' ' + (right === 'C' ? 'Call' : 'Put');
          const tags = act && q0 && (k === 'ask' ? q0 > 0 : q0 < 0) ? [{t: (q0 > 0 ? '+' : '−') + abs(q0), cls: 'op-n', tip: 'In the strategy: ' + (q0 > 0 ? 'buy ' : 'sell ') + abs(q0)}] : [];
          const gr = (k === 'iv' || k === 'delta' || k === 'gamma' || k === 'theta' || k === 'vega') && (cut || adj);
          return {k: 'op-' + right + k + '-' + r.strike, t: fmtc(k, x, gr), tags, cls: 'num op-c op-c-' + k + (itm ? ' op-itm' : '') + (act ? ' op-act' : '') + (curOn && cur.i === i && cur.c === ci && act ? ' op-cur' : ''),
            tip: gr ? (adj ? 'Not offered by IBKR for this contract' : 'IB has not computed this yet') : act ? (k === 'ask' ? 'Buy one ' : 'Sell one ') + nm + ' at ' + Fm.n(x[k], 2) : k === 'mark' ? 'IB mark price (theoretical)' : '',
            click: act ? () => {setSym(A, sym, {legs: addLeg(slice(A, sym).legs, leg, k === 'ask' ? 1 : -1), name: ''}); A.put('options', {cur: {i, c: ci}});} : null,
            menu: e => {
              const h = held[key], pos = h && KA.positions(A).find(p => p.sym === sym && p.kind === 'OPT' && p.strike === r.strike && p.right === right && p.expiryId === exp.id);
              const oc = {expiryId: exp.id, strike: r.strike, right}; // the option ticket for this contract (r13/ORDER-WINDOW-TYPES.md 2.5); the strategy builder keeps spreads
              A.do.ctx(e, [{label: 'Buy ' + nm + '…', run: () => A.do.ticket({sym, side: 'BUY', opt: oc})}, {label: 'Sell ' + nm + '…', run: () => A.do.ticket({sym, side: 'SELL', opt: oc})}, {sep: true}, {label: 'Buy 1 ' + nm, run: () => setSym(A, sym, {legs: addLeg(slice(A, sym).legs, leg, 1), name: ''})}, {label: 'Sell 1 ' + nm, run: () => setSym(A, sym, {legs: addLeg(slice(A, sym).legs, leg, -1), name: ''})},
                q0 ? {label: 'Remove From Strategy', run: () => setSym(A, sym, {legs: addLeg(slice(A, sym).legs, leg, -q0), name: ''})} : {label: 'Remove From Strategy', off: true, why: 'This contract is not in the strategy.'},
                {sep: true}, {label: 'Add Alert\u2026', run: () => A.cmd('alert', pos ? {sym, subj: 'opt', pos: pos.id} : {sym, subj: 'opt', opt: {sym, ...oc, label: sym + ' ' + exp.label + ' ' + r.strike + ' ' + right}})},
                h > 0 && pos ? {label: 'Exercise…', run: () => A.cmd('options.exercise', pos.id)} : {label: 'Exercise…', off: true, why: h < 0 ? 'Only a long option can be exercised: you are short this contract.' : 'You hold none of this contract.'},
                {label: 'Columns…', run: () => A.do.pop('options.cols', e)}]);
            }};
        });
        const hk = held[exp.id + 'C' + r.strike], hp = held[exp.id + 'P' + r.strike], wk = work[exp.id + 'C' + r.strike] || work[exp.id + 'P' + r.strike];
        const stags = [];
        if (hk) stags.push({t: (hk > 0 ? '+' : '−') + abs(hk) + 'C', cls: 'tag info', tip: 'You hold ' + (hk > 0 ? '' : 'short ') + abs(hk) + ' ' + sym + ' ' + exp.label + ' ' + r.strike + ' Call'});
        if (hp) stags.push({t: (hp > 0 ? '+' : '−') + abs(hp) + 'P', cls: 'tag info', tip: 'You hold ' + (hp > 0 ? '' : 'short ') + abs(hp) + ' ' + sym + ' ' + exp.label + ' ' + r.strike + ' Put'});
        if (wk) stags.push({t: 'W', cls: 'tag', tip: 'A working order includes this strike'});
        if (adj) stags.push({t: 'Adj', cls: 'tag warn', tip: 'Non-standard option class: check with IB'});
        const inside = emIn[i];
        const strike = {k: 'op-k-' + r.strike, t: Fm.n(r.strike, dp), tags: stags, cls: 'op-c op-strike' + (inside ? ' op-in' : '') + (Math.abs(r.strike - c.rows[c.atmIdx].strike) < 1e-9 ? ' op-atm' : ''), tip: inside ? 'Inside the expected move (±1σ) by ' + exp.label : '', click: null, menu: null};
        out.push({spot: false, k: true, cls: 'tr op-row' + (i === first ? ' op-emt' : '') + (i === last ? ' op-emb' : ''),
          cells: side('C', r.call, r.itmCall, callCols).concat([strike], side('P', r.put, r.itmPut, putCols))});
      });
      if (!spotDone) out.push(spotRow());
      return out;
    });
    scrollAtm(A, sym + exp.id, c.atmIdx);
    const chain = {focus: () => {if (!A.st.options.focus) A.put('options', {focus: true});}, blur: () => {if (A.st.options.focus) A.put('options', {focus: false});}, tmpl, ths, colMenu,
      colsBtn: e => A.do.pop('options.cols', e), em: 'Dashed lines: the expected move by ' + exp.label + ' (±$' + Fm.n(exp.expectedMove, 2) + ')'};
    // the column chooser popover
    const pop = st.ui.pop, cp = pop && pop.id === 'options.cols' ? {on: true, ...KA.place(A, {w: 220, h: 24 * INNER.length + 80}, {side: 'bottom', align: 'end'}),
      items: INNER.map(x => {const fixed = x[0] === 'bid' || x[0] === 'ask', on = fixed || o.cols.includes(x[0]); return {k: 'op-col-' + x[0], t: x[1], box: 'chk' + (on ? ' on' : '') + (fixed ? ' off' : ''), cls: 'op-ci' + (fixed ? ' op-fixed' : ''), tip: fixed ? 'Bid and Ask are always shown' : '',
        pick: fixed ? null : () => A.put('options', y => ({cols: y.cols.includes(x[0]) ? y.cols.filter(z => z !== x[0]) : INNER.map(z => z[0]).filter(z => y.cols.includes(z) || z === x[0])}))};}),
      hasDropped: fitCols(o.cols, chainW).length < o.cols.length, dropped: 'Columns that do not fit this width are left out from the outside in.'} : {on: false};
    return {on: true, index: false, live: true, cls: 'op' + (frozen ? ' op-fz' : ''), head, chips, grp, chain, rows, split, note, cols: cp, b: builder(A, sym, exp, c, gw)};
  },
  cmd: (A, id, arg) => {
    const sym = A.st.nav.sym;
    // B and S with the chain's keyboard cursor on a call or put: the option ticket for that contract (D16); elsewhere they keep opening the stock
    if ((id === 'buy' || id === 'sell') && A.st.options.focus && A.st.nav.page === 'trade' && A.st.nav.view === 'options') {
      const exp = expiryOf(A, sym), c = exp && chainOf(A, sym, exp.id), cur = c && (A.st.options.cur || {i: c.atmIdx, c: 1}), r = c && c.rows[cur.i];
      if (r) return A.do.ticket({sym, side: id === 'buy' ? 'BUY' : 'SELL', opt: {expiryId: exp.id, strike: r.strike, right: cur.c < 2 ? 'C' : 'P'}}), true;
    }
    if (id === 'options.exercise') {const p = KA.positions(A).find(x => x.id === arg); return p ? (A.do.review({kind: 'exercise', positionId: p.id, action: 'exercise'}), true) : false;}
    if (id === 'options.prevExpiry' || id === 'options.nextExpiry') return stepExp(A, sym, id === 'options.nextExpiry' ? 1 : -1), true;
    if (id === 'options.clear') return clearLegs(A, sym), true;
    if (id === 'options.review') return review(A, sym), true;
    if (id === 'options.columns') return A.do.pop('options.cols', arg || {x: 1100, y: 140, w: 60, h: 20}), true;
    if (id === 'options.template') {const t = tplsOf(sym, expiryOf(A, sym)).find(x => x.id === arg); return t ? (applyTpl(A, sym, t), true) : false;}
    return false;
  },
  key: (A, e) => {
    const t = e.target, inChain = t && t.closest && t.closest('[data-k=op-chain]');
    if (!inChain || e.metaKey || e.ctrlKey) return false;
    const sym = A.st.nav.sym, exp = expiryOf(A, sym), c = exp && chainOf(A, sym, exp.id);
    if (!c) return false;
    const cur = A.st.options.cur || {i: c.atmIdx, c: 1};
    if (e.altKey && (e.key === 'ArrowLeft' || e.key === 'ArrowRight')) {A.put('options', {cur: {i: cur.i, c: Math.max(0, Math.min(3, cur.c + (e.key === 'ArrowRight' ? 1 : -1)))}}); return true;}
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') return stepExp(A, sym, e.key === 'ArrowRight' ? 1 : -1), true;
    if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {A.put('options', {cur: {i: Math.max(0, Math.min(c.rows.length - 1, cur.i + (e.key === 'ArrowDown' ? 1 : -1))), c: cur.c}}); return true;}
    if (e.key === 'Enter') {
      const r = c.rows[cur.i], right = cur.c < 2 ? 'C' : 'P', buy = cur.c % 2 === 1;
      setSym(A, sym, {legs: addLeg(slice(A, sym).legs, {kind: 'opt', right, strike: r.strike, expiryId: exp.id}, buy ? 1 : -1), name: ''});
      return true;
    }
    return false;
  },
});

// the strategy builder's values
function builder(A, sym, exp, c, gw) {
  const st = A.st, Fm = F(), s = slice(A, sym), can = A.can.trade, tk = tickOf(st), tpls = tplsOf(sym, exp);
  const pl = A.memo('op.priced.' + sym, [s.legs, tk], () => priced(A, sym, s.legs)), has = pl.length > 0;
  const kl = A.memo('op.kl.' + sym, [pl], () => pl.map(l => ({kind: l.kind, sym, right: l.right, strike: l.strike, expiryId: l.expiryId, qty: l.qty, price: l.price, held: !!l.held}))); // the legs as KD takes them
  const stats = A.memo('op.stats.' + sym, [kl], () => {try {return has ? KD.strategyStats(kl, sym) : null;} catch (e) {return null;}});
  const heldTpl = s.legs.some(l => l.kind === 'stk' && l.held), hs = s.legs.find(l => l.kind === 'stk');
  const tplItems = tpls.map(t => ({k: 'op-tpl-' + t.id, t: t.name, cls: 'chip' + (s.name === t.name ? ' on' : ''), pick: () => applyTpl(A, sym, t),
    tip: 'Replace the legs with a ' + t.name.toLowerCase() + (t.legs.some(l => l.held) ? ' that uses the shares you hold' : '')}));
  const legs = pl.map(l => {
    const key = legKey(l), stk = l.kind === 'stk', d = stk ? 100 : 1, buy = l.qty > 0;
    const set = n => setSym(A, sym, {legs: addLeg(slice(A, sym).legs, l, n), name: ''});
    return {k: 'op-leg-' + key, side: buy ? 'Buy' : 'Sell', sideCls: 'btn sm op-bs ' + (buy ? 'op-buy' : 'op-sell'), sideTip: buy ? 'Switch this leg to Sell' : 'Switch this leg to Buy',
      flip: () => set(-2 * l.qty), minus: () => set(abs(l.qty) <= d ? 0 : buy ? -d : d), plus: () => set(buy ? d : -d),
      qty: Fm.n(stk ? abs(l.qty) : abs(l.qty), 0), words: stk ? 'shares' + (l.held ? ' (held)' : '') : words(sym, l), px: Fm.n(l.price, 2), held: !!l.held,
      remove: () => set(-l.qty), menu: e => A.do.ctx(e, [{label: buy ? 'Switch to Sell' : 'Switch to Buy', run: () => set(-2 * l.qty)}, {label: 'Add One More', run: () => set(buy ? d : -d)}, {label: 'Take One Off', run: () => set(abs(l.qty) <= d ? 0 : buy ? -d : d)}, {sep: true}, {label: 'Remove Leg', run: () => set(-l.qty)}])};
  });
  const px = has ? comboPx(pl) : {mid: 0, bid: 0, ask: 0}, debit = px.mid >= 0, typed = parseFloat(s.net), bad = s.net !== '' && !(/^\s*\d*\.?\d+\s*$/.test(s.net) && typed > 0), net = s.net !== '' ? s.net : has ? Fm.n(abs(px.mid), 2) : '';
  const ivs = pl.filter(l => l.iv != null), ivAvg = ivs.length ? ivs.reduce((a, l) => a + l.iv * abs(l.qty), 0) / ivs.reduce((a, l) => a + abs(l.qty), 0) : null;
  const vega = stats ? abs(stats.vega) : 0, implied = typed > 0 && ivAvg != null && vega > 0.01 ? Math.max(1, Math.min(300, ivAvg * 100 + ((typed - abs(px.mid)) * 100) / vega)) : null;
  const chart = has && stats ? payoffVals(A, sym, kl, c, exp, stats) : {on: false};
  const usd = v => (v < 0 ? '−$' : '$') + Fm.n(abs(v), 0);
  const fig = stats ? [
    {l: 'Net ' + (stats.netLabel || 'debit'), v: usd(abs(stats.net)), tip: stats.netLabel === 'credit' ? 'What you receive for the whole strategy at the mid prices' : 'What you pay for the whole strategy at the mid prices'},
    {l: 'Largest profit', v: stats.unlimitedProfit ? 'Unlimited' : usd(stats.maxProfit), tip: 'The most the strategy can make at expiry (IB model)', cls: 'up'},
    {l: 'Largest loss', v: stats.unlimitedLoss ? 'Unlimited' : usd(stats.maxLoss), tip: 'The most the strategy can lose at expiry (IB model)', cls: 'down'},
    {l: 'Breakevens', v: stats.breakevens.length ? stats.breakevens.map(b => Fm.n(b, 2)).join(' · ') : 'None', tip: 'Prices at expiry where the strategy neither makes nor loses money'},
    {l: 'Chance of profit (IB model)', v: Fm.n(stats.pop * 100, 0) + '%', tip: 'Probability of profit at expiry from IB\'s implied volatility'},
    {l: 'Buying power used', v: usd(stats.buyingPower), tip: gw >= 10.53 ? 'IB margin preview (IB Gateway 10.53+)' : 'Keel estimate: IB preview for combinations needs IB Gateway 10.53'},
    {l: 'Delta', v: Fm.sg(stats.delta, 1), tip: 'Share-equivalent exposure to the stock (IB model)'},
    {l: 'Theta', v: Fm.sg(stats.theta, 2), tip: 'Dollars gained or lost per day from time decay (IB model)'},
    {l: 'Vega', v: Fm.sg(stats.vega, 2), tip: 'Dollars gained or lost per volatility point (IB model)'}].map(x => ({...x, cls: 'op-fv num' + (x.cls && x.v !== 'Unlimited' ? '' : '')})) : [];
  const warns = stats ? stats.warnings.map(t => ({t})) : [];
  const rv = can.ok && has && !bad, nameNow = s.name || (has ? 'Custom' : '');
  return {on: true, sym, has, empty: !has, title: 'Strategy', name: nameNow, count: has ? pl.length + (pl.length === 1 ? ' leg' : ' legs') : '', tpls: tplItems, legs, chart, fig, warns, hasWarns: warns.length > 0,
    heldLine: heldTpl && hs ? 'Uses the ' + Fm.n(hs.qty, 0) + ' ' + sym + ' shares you hold.' : '', hasHeld: heldTpl,
    emptyText: 'Click an Ask to buy a contract or a Bid to sell one, or start from a template.',
    net: {value: net, kind: debit ? 'Net debit' : 'Net credit', fieldCls: 'field num op-nf' + (bad ? ' err' : ''), bad, badText: 'Type a price above 0.00, or bid, mid or ask.',
      change: e => {const t = e.target.value, w = WORDS[t.trim().toLowerCase()]; setSym(A, sym, {net: w ? Fm.n(abs(px[w]), 2) : t});},
      key: e => {
        if (e.key === 'Enter') {e.preventDefault(); review(A, sym); return;}
        if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown') return;
        e.preventDefault();
        const v = parseFloat(slice(A, sym).net !== '' ? slice(A, sym).net : abs(px.mid)) || 0, d = (e.shiftKey ? 0.1 : 0.01) * (e.key === 'ArrowUp' ? 1 : -1);
        setSym(A, sym, {net: Fm.n(Math.max(0.01, r2(v + d)), 2)});
      },
      picks: [['Bid', px.bid], ['Mid', px.mid], ['Ask', px.ask]].map(([t, v]) => ({t, k: 'op-px-' + t, cls: 'seg-i' + (net === Fm.n(abs(v), 2) ? ' on' : ''), pick: () => setSym(A, sym, {net: Fm.n(abs(v), 2)}), tip: t + ' of the combination: ' + Fm.n(abs(v), 2)})),
      tifs: ['DAY', 'GTC'].map(t => ({t, k: 'op-tif-' + t, cls: 'seg-i' + (s.tif === t ? ' on' : ''), pick: () => setSym(A, sym, {tif: t}), tip: t === 'DAY' ? 'Works until today\'s close' : 'Works until filled or cancelled'})),
      model: ivAvg != null ? 'IB model price at ' + Fm.n(ivAvg * 100, 0) + '% IV: ' + Fm.n(abs(px.mid), 2) : 'IB model price: Not offered by IBKR for this contract', hasImplied: implied != null,
      implied: implied != null ? Fm.n(typed, 2) + ' = IV ' + Fm.n(implied, 1) + '% (IB model)' : ''},
    margin: gw >= 10.53 ? 'Margin: IB margin preview (IB Gateway 10.53+)' : 'Margin: Keel estimate. IB preview for combinations needs IB Gateway 10.53. Older versions show Keel\'s estimate.', marginTip: 'IB preview for combinations needs IB Gateway 10.53. Older versions show Keel\'s estimate.',
    gwLine: gw >= 10.53 ? '' : 'IB preview for combinations needs IB Gateway 10.53. Older versions show Keel\'s estimate.',
    hours: KD.HOURS.sentences.opt, reviewCls: 'btn pri' + (rv ? '' : ' off'), why: !has ? 'Add a leg first.' : !can.ok ? can.why : bad ? 'Type a valid net price first.' : '', whyText: has && !can.ok ? can.why : '',
    review: () => review(A, sym), clear: () => clearLegs(A, sym), clearCls: 'btn' + (has ? '' : ' off'), clearWhy: has ? '' : 'There is nothing to clear.'};
}

// the payoff chart: viewBox 300 x 150, stretched to its box (non-scaling strokes); dots and the pointer line in percentages
function payoffVals(A, sym, pl, c, exp, stats) {
  const Fm = F(), em = exp.expectedMove, strikes = pl.filter(l => l.strike).map(l => l.strike), span = Math.max(em * 2.4, c.spot * 0.08);
  let lo = Math.min(c.spot - span, ...strikes.map(s => s - em * 0.6)), hi = Math.max(c.spot + span, ...strikes.map(s => s + em * 0.6));
  lo = Math.max(0.01, lo);
  const W = 300, H = 110, P = A.memo('op.payoff.' + sym, [pl], () => KD.payoff(pl, lo, hi, 80));
  let mn = 0, mx = 0; P.forEach(p => {mn = Math.min(mn, p.atExpiry, p.today); mx = Math.max(mx, p.atExpiry, p.today);});
  const pad = (mx - mn) * 0.12 || 1; mn -= pad; mx += pad;
  const X = v => ((v - lo) / (hi - lo)) * W, Y = v => H - ((v - mn) / (mx - mn)) * H, path = k => P.map((p, i) => (i ? 'L' : 'M') + X(p.px).toFixed(1) + ' ' + Y(p[k]).toFixed(1)).join(' ');
  const at = A.st.options.at, i = at == null ? -1 : Math.max(0, Math.min(P.length - 1, Math.round(at * (P.length - 1)))), p = i >= 0 ? P[i] : null;
  const sg = v => (v < 0 ? '−$' : '+$') + Fm.n(abs(v), 0);
  const b0 = Math.max(lo, c.spot - em), b1 = Math.min(hi, c.spot + em);
  return {on: true, exp: path('atExpiry'), today: path('today'), zero: 'M0 ' + Y(0).toFixed(1) + ' H' + W, bandX: X(b0).toFixed(1), bandW: (X(b1) - X(b0)).toFixed(1), spot: 'M' + X(c.spot).toFixed(1) + ' 0 V' + H,
    dots: stats.breakevens.filter(b => b > lo && b < hi).map(b => ({style: 'left: ' + ((X(b) / W) * 100).toFixed(2) + '%; top: ' + ((Y(0) / H) * 100).toFixed(2) + '%', tip: 'Breakeven ' + Fm.n(b, 2)})),
    cursor: p ? 'left: ' + ((X(p.px) / W) * 100).toFixed(2) + '%' : '', hasCursor: !!p,
    read: p ? sym + ' at ' + Fm.n(p.px, 2) + ': ' + sg(p.atExpiry) + ' at expiry, ' + sg(p.today) + ' today' : 'Point at the chart to read a price (' + Fm.n(lo, 0) + ' to ' + Fm.n(hi, 0) + ').',
    readCls: 'op-read' + (p ? '' : ' muted'), mid: Fm.n(c.spot, 2), mx: sg(mx - pad), mn: sg(mn + pad),
    move: e => {const r = e.currentTarget.getBoundingClientRect(); A.put('options', {at: Math.max(0, Math.min(1, (e.clientX - r.left) / r.width))});}, leave: () => A.put('options', {at: null})};
}
})();
