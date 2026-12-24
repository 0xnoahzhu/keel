/* Keel app kit, part "strip": the market strip. Fragment main (28 px high, any width). No options, no state.
   Values: {on, cls, items: [{code, k, last, chg, cls, tag, hasTag, tip, pick, mini, miniD, miniBase, miniCls}], frozen, frozenTip}
   No button: what it shows is chosen in Settings, General (the owner, 12-24)
   The cells are those of prefs.stripSyms (at most 8): an index of KD.strip (outside regular hours its ETF stands in, VIX is Closed) or any other symbol */
KA.part('strip', {
vals: A => {
const st = A.st, p = st.prefs, rp = st.replay, c = st.conn, tk = c.up ? st.tick : c.lostTick, F = KD.fmt;
if (!p.stripShow) return {on: false};
return A.memo('strip', [rp.on ? rp : tk, c.up, p.stripSyms, p.stripMini, p.udSwap], () => {
const cells = KD.strip(tk, rp.on ? rp.minute : undefined, rp.on ? rp.day : 0), day = rp.on ? rp.day : 0, red = p.udSwap ? 'green' : 'red';
const items = String(p.stripSyms).split(/[\s,]+/).slice(0, 8).map(code => {
const q = !cells.some(x => x.base === code) && A.q(code), x = q ? {sym: code, name: KD.SY[code].name, last: q.last, chgPct: q.chgPct, dp: 2} : cells.find(x => x.base === code);
if (!x) return null;
const up = x.chgPct >= 0, good = x.inverse ? !up : up, tag = x.proxyFor ? 'ETF' : x.closed ? 'Closed' : '', ds = KD.dayStats(x.sym, day), sp = p.stripMini && !x.closed && KC.spark(KD.spark(x.sym, 24, day), 36, 14, {base: ds ? ds.prevClose : KD.SY[x.sym].prevClose});
return {code: x.sym, k: 'strip-' + x.sym, last: F.n(x.last, x.dp), chg: F.pct(x.chgPct), cls: 'num ' + (good ? 'up' : 'down'), tag, hasTag: !!tag,
tip: x.name + (x.proxyFor ? ': this ETF stands in for ' + x.proxyFor + ' outside regular hours' : x.closed ? ': calculated in regular hours only; this is its last value' : x.inverse ? (up ? ': rising, shown in ' + red + ' because a rising VIX means rising fear' : ': falling') : KD.SY[x.sym].tradable ? '' : ': an index, read-only'),
cc: 'st-c', pick: () => A.do.symbol(x.sym, {page: 'trade'}), open: () => A.do.symbol(x.sym, {page: 'trade'}), mini: !!sp, miniD: sp ? sp.line : '', miniBase: sp ? 'M0 ' + sp.baseY + 'H36' : '', miniCls: good ? 'up' : 'down'};
}).filter(Boolean);
const fz = !c.up && !rp.on;
return {on: true, cls: fz ? 'st st-fz' : 'st', items, frozen: fz, frozenTip: fz ? 'Prices are frozen since ' + c.lostAt + ': not connected to IB Gateway' : ''};
});
},
});
