/* part "grid": the Charts page, one set (a watchlist list) as 1 to 16 chart tiles. Fragments main, overlay. Slice st.grid. Popover grid.add. CSS prefix gr-. Guide: kit/app/guide/grid.md */
(() => {
const IVS = ['D', '1m', '5m', '15m', '1h'], DATA_IV = {D: '1D', W: '1W', M: '1M', Q: '1Q', Y: '1Y'}, MAX = 16, GAP = 8, BAR = 52, NOTE = 36, OUT = {w: 640, h: 460}, ROOM = {w: 300, h: 190}; // a set's own window: four cells in it are 309 x 197; ROOM: the smallest cell there that shows candles
const RANGES = () => (KA.parts.chart && KA.parts.chart.model && KA.parts.chart.model.RANGES) || [
  {id: '5D', label: '5D', iv: '30m', sub: 'Five days, 30-minute candles'}, {id: '1M', label: '1M', iv: 'D', sub: 'One month, daily candles', count: 22},
  {id: '3M', label: '3M', iv: 'D', sub: 'Three months, daily candles', count: 63}, {id: 'YTD', label: 'YTD', iv: 'D', sub: 'Year to date, daily candles', ytd: true},
  {id: '1Y', label: '1Y', iv: 'D', sub: 'One year, daily candles', count: 252}, {id: '5Y', label: '5Y', iv: 'W', sub: 'Five years, weekly candles'},
  {id: 'Max', label: 'Max', iv: 'M', sub: 'All history, monthly candles'}];
const ARR = [['list', 'My Order'], ['chg', 'By Change'], ['alert', 'Nearest to an Alert'], ['size', 'Position Size']];
const TYPE = {STK: 'Stock', ETF: 'ETF', IND: 'Index, read only'};
const box0 = b => ({w: Math.max(200, +(b && b.w) || 900), h: Math.max(160, +(b && b.h) || 600)});
const S = A => A.st.grid;
const sets = A => KA.lists(A).filter(l => !l.hidden);
const curSet = A => {const L = sets(A), id = S(A).set; return L.find(l => l.id === id) || L.find(l => l.id === A.st.lists.sel) || L[0] || null;};
const autoWhy = l => (l.id === 'held' ? 'Held is automatic: it follows your positions.' : l.id === 'alerts' ? 'With alerts is automatic: it follows your alerts.' : l.name + ' is automatic.');
// arrange(A, syms, how): the order the tiles are drawn in (the set itself keeps its order)
const arrange = (A, syms, how) => {
  if (how === 'chg') return syms.slice().sort((a, b) => (A.q(b) || {}).chgPct - (A.q(a) || {}).chgPct);
  if (how === 'alert') {
    const d = s => {const q = A.q(s), xs = A.st.alerts.filter(a => a.on && a.sym === s).map(a => Math.abs(a.px / q.last - 1)); return xs.length ? Math.min(...xs) : Infinity;};
    return syms.map((s, i) => [s, d(s), i]).sort((a, b) => a[1] - b[1] || a[2] - b[2]).map(x => x[0]);
  }
  if (how === 'size') {
    const m = {}; KA.positions(A).forEach(p => {const s = p.kind === 'STK' || !p.underlying ? p.sym : p.underlying; m[s] = (m[s] || 0) + Math.abs(p.marketValue || 0);});
    return syms.map((s, i) => [s, m[s] || 0, i]).sort((a, b) => b[1] - a[1] || a[2] - b[2]).map(x => x[0]);
  }
  return syms.slice();
};
// the neighbour of cell i in a direction (for the arrow keys)
const near = (cells, i, dir) => {
  const c = cells[i]; if (!c) return -1; const cx = c.x + c.w / 2, cy = c.y + c.h / 2; let best = -1, bd = Infinity;
  cells.forEach((o, j) => {
    if (j === i) return; const ox = o.x + o.w / 2, oy = o.y + o.h / 2, dx = ox - cx, dy = oy - cy;
    const ok = dir === 'ArrowLeft' ? dx < -1 && Math.abs(dy) < c.h / 2 + o.h / 2 : dir === 'ArrowRight' ? dx > 1 && Math.abs(dy) < c.h / 2 + o.h / 2 : dir === 'ArrowUp' ? dy < -1 && Math.abs(dx) < c.w / 2 + o.w / 2 : dy > 1 && Math.abs(dx) < c.w / 2 + o.w / 2;
    const d = dx * dx + dy * dy; if (ok && d < bd) {bd = d; best = j;}
  });
  return best;
};
// fit the set tabs into a width: the current one always shows, reserving room for +N when any tab overflows
const fitTabs = (L, curId, avail) => {
  const wOf = l => 26 + l.name.length * 8 + (l.out ? 18 : 0); let used = 0; const shown = [], rest = [];
  L.forEach(l => {const w = wOf(l) + 3; if (used + w <= avail) {shown.push(l); used += w;} else rest.push(l);});
  while (rest.length && used + 58 > avail && shown.length > 1) {const last = shown.pop(); used -= wOf(last) + 3; rest.unshift(last);}
  const ci = rest.findIndex(l => l.id === curId);
  if (ci >= 0 && shown.length) {const c = rest.splice(ci, 1)[0]; const last = shown.pop(); rest.unshift(last); shown.push(c);}
  return {shown, rest};
};
const tileMode = (n, i, focus) => (n <= 4 || i === focus ? 'tile' : 'mini');
const chartOn = () => !!(KA.parts.chart && KA.parts.chart.vals);

// one tile's values; host = 'm' (the main page) or the popped-out set's id
function tile(A, host, sym, i, cell, n, focus, st) {
  const q = A.q(sym) || {last: 0, chg: 0, chgPct: 0, prevClose: 0}, sy = KD.SY[sym] || {}, iv = st.syncIv ? st.iv : st.ivs[sym] || st.iv, rng = st.syncIv ? st.range : st.ranges[sym] || null, mo = A.moment;
  const sel = A.st.sel && A.st.sel.kind === 'tile' && A.st.sel.id === sym, mode = tileMode(n, i, focus);
  const set = curSetOf(A, host), auto = !set || set.auto, id = 'gr-' + host + '-' + sym;
  const remove = () => {if (set && !set.auto) A.do.listRemove(set.id, sym);};
  const pick = () => {A.do.select('tile', sym); if (host === 'm' && st.lens && n > 1) A.put('grid', g => ({pin: g.pin === i ? -1 : i, hover: i}));}, open = () => A.do.symbol(sym, {page: 'trade'});
  const v = {
    k: 'tile-' + sym, sym, cls: 'gr-tile' + (cell.w < 260 ? ' narrow' : '') + (sel ? ' sel' : '') + (i === focus ? ' lens' : '') + (q.frozen ? ' frozen' : ''),
    style: 'left: ' + cell.x + 'px; top: ' + cell.y + 'px; width: ' + cell.w + 'px; height: ' + cell.h + 'px',
    pick, open, enter: () => lensHover(A, host, i), menu: e => A.do.ctx(e, tileMenu(A, set, sym, i, host, iv, rng, st)),
    name: sy.name || sym, last: KD.fmt.n(q.last, 2), chg: (q.chg >= 0 ? '+' : '−') + KD.fmt.n(Math.abs(q.chgPct), 2) + '%',
    chgCls: 'num gr-chg ' + (q.chg >= 0 ? 'up' : 'down'), iv: rng ? rng + ' · ' + iv : iv, ivTip: st.syncIv ? 'Follows the tools row (Sync › Interval is on)' : 'Choose a range or interval',
    ivCls: 'gr-iv' + (st.syncIv ? ' fixed' : ''), stepIv: e => {e.stopPropagation(); if (!st.syncIv) A.do.ctx(e, tileIvItems(A, sym, iv, rng, false));},
    frozen: !!q.frozen, delayed: sy.dataType === 'delayed', index: sy.type === 'IND',
    xCls: 'gr-x' + (auto ? ' off' : ''), xTip: auto ? (set ? autoWhy(set) : '') : 'Remove ' + sym + ' from ' + set.name, remove: e => {e.stopPropagation(); remove();},
    openBtn: e => {e.stopPropagation(); open();},
    big: false, small: true,
  };
  const pw = Math.max(40, cell.w - 2), ph = Math.max(30, cell.h - 34);
  if (mode === 'tile' && chartOn() && (host === 'm' || (cell.w >= ROOM.w && cell.h >= ROOM.h))) { // up to four symbols: candles, in a window of its own too; more, or a small cell: a line
    const syncAct = st.syncIv ? {onRange: r => A.put('grid', {range: r.id, iv: r.iv, ivs: {}, ranges: {}}), onIv: x => A.put('grid', {iv: x, range: null, ivs: {}, ranges: {}})} : {};
    v.chart = KA.parts.chart.vals(A, {id, sym, mode, box: {w: cell.w, h: cell.h}, interval: st.syncIv ? st.iv : undefined, range: st.syncIv ? st.range : undefined, sync: {cross: st.syncCross}, onRemove: auto || host !== 'm' ? undefined : remove, ...syncAct});
    v.big = true; v.small = false;
  } else {
    const div = DATA_IV[iv] || iv;
    const bars = A.memo(id + '.b', [sym, div, rng, mo, A.tick], () => {
      const r = rng && RANGES().find(x => x.id === rng);
      if (rng === '5D' && KA.parts.chart && KA.parts.chart.model) return KA.parts.chart.model.daysN(mo.live ? 0 : mo.day, 5).flatMap(d => KD.bars(sym, '30m', {day: d, ...(mo.live || d !== mo.day ? {} : {until: mo.minute})}));
      let b = KD.bars(sym, div, mo.live ? undefined : {day: mo.day, until: mo.minute});
      if (r && r.ytd) b = b.filter(x => x.day >= -337); else if (r && r.count) b = b.slice(-r.count);
      return b;
    });
    const m = A.memo(id + '.m', [bars, pw, ph], () => KC.mini(bars, {w: pw, h: ph}, {prevClose: q.prevClose}));
    const h = A.st.chart && A.st.chart.hov, c = st.cross || (h && h.day != null ? h : null), ci = c && st.syncCross ? KC.indexAtTime(bars, c.day, c.minute) : -1;
    v.vb = '0 0 ' + pw + ' ' + ph; v.line = m.paths.line; v.area = m.paths.area; v.base = 'M0 ' + m.baseY + 'H' + pw;
    v.lineCls = 'gr-line ' + (q.chg >= 0 ? 'up' : 'down');
    v.cross = ci >= 0 && ci >= m.from && ci <= m.to; v.crossD = v.cross ? 'M' + m.x(ci) + ' 0V' + ph : '';
    v.move = e => {const r = e.currentTarget.getBoundingClientRect(), j = m.indexAt((e.clientX - r.left) * pw / (r.width || pw)); if (j < 0 || !bars[j]) return; const t = KC.timeAt(bars, j), o = S(A).cross; if (!o || o.day !== t.day || o.minute !== t.minute) A.put('grid', {cross: {day: t.day, minute: t.minute}});};
    v.leave = () => A.put('grid', {cross: null});
  }
  return v;
}
const curSetOf = (A, host) => (host === 'm' ? curSet(A) : sets(A).find(l => l.id === host) || KA.lists(A).find(l => l.id === host) || null);
function lensHover(A, host, i) {
  if (host !== 'm') return; const g = S(A); if (!g.lens || g.pin >= 0 || g.hover === i) return;
  A.after('grid.lens', 90, () => {if (S(A).hover !== i) A.put('grid', {hover: i});});
}
function tileIvItems(A, sym, iv, rng, synced) {
  const all = ['D', 'W', 'M', 'Q', 'Y', '1m', '5m', '15m', '30m', '1h', '4h'];
  return [{head: 'Range'}, ...RANGES().map(r => ({label: r.label, chk: r.id === rng, run: () => (synced ? A.put('grid', {range: r.id, iv: r.iv, ivs: {}, ranges: {}}) : A.put('grid', gg => ({ranges: {...gg.ranges, [sym]: r.id}, ivs: {...gg.ivs, [sym]: r.iv}})))})),
    {sep: true}, {head: 'Interval'}, ...all.map(x => ({label: x, chk: x === iv && !rng, run: () => (synced ? A.put('grid', {iv: x, range: null, ivs: {}, ranges: {}}) : A.put('grid', gg => ({ivs: {...gg.ivs, [sym]: x}, ranges: {...gg.ranges, [sym]: null}})))}))];
}
function tileMenu(A, set, sym, i, host, iv, rng, st) {
  const auto = !set || set.auto, g = S(A), m = [
    {label: 'Open ' + sym + ' on Trade', run: () => A.do.symbol(sym, {page: 'trade'})},
    {label: 'Quick Look', key: 'Space', run: () => {A.do.select('tile', sym); if (A.own.peek !== true) A.cmd('pkPeek');}}, // the preview of this symbol, as Space opens it (the board's command)
    {sep: true},
    {label: 'Range', sub: RANGES().map(r => ({label: r.label, chk: r.id === rng, run: () => (st.syncIv ? A.put('grid', {range: r.id, iv: r.iv, ivs: {}, ranges: {}}) : A.put('grid', gg => ({ranges: {...gg.ranges, [sym]: r.id}, ivs: {...gg.ivs, [sym]: r.iv}})))}))},
    {label: 'Interval', sub: ['D', 'W', 'M', 'Q', 'Y', '1m', '5m', '15m', '30m', '1h', '4h'].map(x => ({label: x, chk: x === iv && !rng, run: () => (st.syncIv ? A.put('grid', {iv: x, range: null, ivs: {}, ranges: {}}) : A.put('grid', gg => ({ivs: {...gg.ivs, [sym]: x}, ranges: {...gg.ranges, [sym]: null}})))}))},
  ];
  if (host === 'm' && g.lens) m.push(g.pin === i ? {label: 'Unpin Lens', run: () => A.put('grid', {pin: -1})} : {label: 'Pin Lens Here', run: () => A.put('grid', {pin: i, hover: i})});
  m.push({sep: true}, auto ? {label: 'Remove from Set', off: true, why: set ? autoWhy(set) : ''} : {label: 'Remove from ' + set.name, run: () => A.do.listRemove(set.id, sym)});
  return m;
}
// one set's own commands; New List and Manage Lists… are at the foot of the sidebar's popover of lists
function setMenu(A, l) {
  const g = S(A), out = g.outs.some(o => o.id === l.id);
  if (l.auto) return [{label: out ? 'Bring Window to Front' : 'Pop Out', run: () => popOut(A, l.id)}, {label: 'Hide Set', run: () => A.do.listHide(l.id, true)}];
  return [{label: 'Rename', run: () => A.put('grid', {ren: l.id, renText: l.name})}, {sep: true},
    {label: out ? 'Bring Window to Front' : 'Pop Out', run: () => popOut(A, l.id)}, {sep: true}, {label: 'Delete Set…', danger: true, run: () => askDelete(A, l)}];
}
function askDelete(A, l) {
  A.do.alert({title: 'Delete the set “' + l.name + '”?', text: 'It is also the watchlist list ' + l.name + ', so it goes there too.',
    buttons: [{label: 'Cancel', role: 'cancel'}, {label: 'Delete Set', role: 'danger', run: () => A.do.listDelete(l.id)}]});
}
function popOut(A, id) {
  const g = S(A), have = g.outs.find(o => o.id === id);
  if (have) {A.put('grid', {outs: g.outs.filter(o => o !== have).concat([have])}); return true;}
  const k = g.outs.length % 5, o = {id, x: 380 + k * 28, y: 140 + k * 28, top: false};
  A.put('grid', {outs: g.outs.concat([o])});
  return true;
}
const backToMain = (A, id) => {A.put('grid', g => ({outs: g.outs.filter(o => o.id !== id), set: id})); A.do.go('charts');};
function addSym(A, sym) {
  const set = curSet(A); if (!set || set.auto || set.syms.length >= MAX || set.syms.includes(sym)) return false;
  return A.do.listAdd(set.id, sym);
}
function results(A, set) {
  const q = S(A).q.trim(); if (!q) return [];
  return KD.search(q, 12).filter(r => TYPE[r.type]).slice(0, 7).map(r => ({...r, inSet: !!set && set.syms.includes(r.sym)}));
}

KA.part('grid', {
  init: () => ({set: 'mine', iv: '5m', range: null, ivs: {}, ranges: {}, syncIv: true, syncCross: true, lens: false, hover: -1, pin: -1, arrange: 'list', q: '', hi: 0, cross: null, outs: [], ren: null, renText: '', mv: null}),
  vals: (A, opts) => {
    const st = A.st, g = st.grid, o = opts || {}, B = box0(o.box), bar = o.bar !== false, set = curSet(A);
    const syms = set ? arrange(A, set.syms, g.arrange).slice(0, MAX) : [], n = syms.length;
    const note = {on: false}, wrap = bar && B.w < 940, barH = !bar ? GAP : wrap ? (B.w < 540 ? 120 : 84) : BAR;
    const area = {w: B.w - 2 * GAP, h: Math.max(120, B.h - barH - (note.on ? NOTE : 0) - GAP)};
    const focus = g.lens && n > 1 ? (g.pin >= 0 && g.pin < n ? g.pin : g.hover < n ? g.hover : -1) : -1;
    const cells = A.memo('grid.cells', [n, area.w, area.h, focus], () => (focus >= 0 ? KC.lens(n, area, GAP, focus, 2.2) : KC.grid(n, area, GAP)));
    const tiles = syms.map((s, i) => tile(A, 'm', s, i, cells[i], n, focus, g));
    // the tools row: five glass groups separated by equal 16 px gaps (sets | range | intervals | Sync, Lens, Arrange | Add Symbol, Pop-out)
    const L = sets(A).map(l => ({...l, out: g.outs.some(x => x.id === l.id)}));
    const tabAvail = wrap ? Math.max(80, B.w - 20) : Math.max(80, B.w - 832 - (A.moment.live ? 0 : 170));
    const fit = fitTabs(L, set && set.id, tabAvail);
    const tab = (l, i) => ({k: 'set-' + l.id, name: l.name, out: l.out, ren: g.ren === l.id, cls: 'tab gr-tab' + (set && l.id === set.id ? ' on' : '') + KA.pressCls(g.mv, i), sty: KA.pressSty(g.mv, i),
      down: e => {if (g.ren !== l.id) KA.press(A, e, {root: '.gr-tabs', axis: 'x', from: i, set: mv => A.put('grid', {mv}), drop: to => KA.moveList(A, fit.shown.map(x => x.id), i, to)});}, // the tabs are the lists: dragging one puts the list in that place
      tip: l.auto ? autoWhy(l) : 'Double-click to rename', pick: () => {A.put('grid', {set: l.id, pin: -1, hover: -1});},
      dbl: () => {if (!l.auto) A.put('grid', {ren: l.id, renText: l.name});}, menu: e => A.do.ctx(e, setMenu(A, l))});
    const full = !set || set.auto || n >= MAX, addWhy = !set ? 'Choose a set first.' : set.auto ? autoWhy(set) : n >= MAX ? 'A set holds up to 16 symbols. Remove one first.' : 'Add a stock, ETF or index to ' + set.name + ' (A)';
    const pop = st.ui.pop, addOpen = !!pop && pop.id === 'grid.add';
    return {
      k: 'grid', bar, barCls: 'gr-bar' + (wrap ? ' gr-wrap' : ''), note, replaying: !A.moment.live, replayText: A.moment.live ? '' : 'Replaying ' + KD.fmt.dateTime(A.moment.minute < 0 ? A.moment.day - 1 : A.moment.day, A.moment.minute < 0 ? A.moment.minute + 1440 : A.moment.minute, {style: 'short', tz: true}), noteOn: note.on, tiles, has: n > 0, empty: n === 0,
      emptyText: set ? (set.auto ? set.name + ' has no symbols right now. It fills itself from your account.' : set.name + ' has no symbols yet. Add one to see its chart.') : 'There is no set to show.',
      emptyAdd: !full, area: 'width: ' + area.w + 'px; height: ' + area.h + 'px', leave: () => {A.after('grid.lens', 0, null); if (g.hover !== -1 && g.pin < 0) A.put('grid', {hover: -1});},
      tabs: fit.shown.map(tab), tabsCls: 'tabs sm gr-tabs' + (g.mv ? ' cr-mv' : ''), more: fit.rest.length > 0, moreLabel: '+' + fit.rest.length,
      moreMenu: e => A.do.ctx(e, fit.rest.map(l => ({label: l.name + (l.out ? ' (in its own window)' : ''), run: () => A.put('grid', {set: l.id, pin: -1, hover: -1})}))),
      renText: g.renText, renType: e => A.put('grid', {renText: e.target.value}), renKey: e => {if (e.key === 'Enter') {e.preventDefault(); commitRen(A);}}, renBlur: () => commitRen(A),
      rangeLabel: g.range || 'Range', rangeCls: 'pull sm gr-pull gr-rpull' + (g.range ? ' on' : ''), rangeTip: g.range ? (RANGES().find(r => r.id === g.range) || {}).sub || 'Time range' : 'Choose a time range for every tile',
      rangeOpen: e => A.do.ctx(e, RANGES().map(r => ({label: r.label + ' · ' + r.sub, chk: r.id === g.range, run: () => A.put('grid', {range: r.id, iv: r.iv, ivs: {}, ranges: {}})}))),
      ivs: IVS.map(x => ({label: x, k: 'iv-' + x, cls: 'seg-i' + (x === g.iv ? ' on' : ''), tip: 'Show every tile in ' + x + ' bars', pick: () => A.put('grid', {iv: x, range: null, ivs: {}, ranges: {}})})),
      sync: e => A.do.ctx(e, [{head: 'Link the Tiles'}, {label: 'Interval', chk: g.syncIv, run: () => A.put('grid', gg => ({syncIv: !gg.syncIv, ivs: {}}))}, {label: 'Crosshair', chk: g.syncCross, run: () => A.put('grid', gg => ({syncCross: !gg.syncCross, cross: null}))}]),
      lensCls: 'sw' + (g.lens ? ' on' : '') + (n > 1 ? '' : ' off'), lensTip: n > 1 ? (g.lens ? 'Turn the lens off' : 'Turn the lens on: the tile under the pointer grows') : 'The lens needs two tiles or more.',
      lens: () => {if (n > 1) A.put('grid', gg => ({lens: !gg.lens, pin: -1, hover: -1}));}, lensPinned: g.lens && g.pin >= 0,
      unpin: () => A.put('grid', {pin: -1}),
      arrLabel: ARR.find(a => a[0] === g.arrange)[1],
      arrange: e => A.do.ctx(e, [{head: 'Arrange Tiles'}].concat(ARR.map(a => ({label: a[1], chk: g.arrange === a[0], run: () => A.put('grid', {arrange: a[0], pin: -1, hover: -1})})))),
      count: n + '/' + MAX, addCls: 'btn sm gr-add' + (full ? ' off' : ''), addWhy, add: e => A.do.pop('grid.add', e),
      popOut: () => set && popOut(A, set.id), popTip: set ? 'Open ' + set.name + ' in its own window' : '',
      // overlay: the Add Symbol popover
      addPop: addOpen ? addVals(A, set, n) : {on: false},
      outs: g.outs.map((w, j) => outVals(A, w, j)),
    };
  },
  cmd: (A, id) => {
    if (id === 'addSymbol' && A.st.nav.page === 'charts') {const set = curSet(A); if (set && !set.auto && set.syms.length < MAX) A.do.pop('grid.add', {x: 900, y: 80, w: 120, h: 28}); return true;}
    if (id === 'popOut' && A.st.nav.page === 'charts') {const set = curSet(A); return !!set && popOut(A, set.id);}
    return false;
  },
  key: (A, e) => {
    const g = S(A), p = A.st.ui.pop;
    if (p && p.id === 'grid.add') {
      const set = curSet(A), R = results(A, set);
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {A.put('grid', {hi: Math.max(0, Math.min(R.length - 1, g.hi + (e.key === 'ArrowDown' ? 1 : -1)))}); return true;}
      if (e.key === 'Enter') {const r = R[g.hi] || R[0]; if (r && !r.inSet && addSym(A, r.sym)) A.put('grid', {q: '', hi: 0}); return true;}
      return false;
    }
    if (p || A.st.nav.page !== 'charts' || KU.typing(e) || e.metaKey || e.ctrlKey || e.altKey) return false;
    const set = curSet(A); if (!set) return false;
    const syms = arrange(A, set.syms, g.arrange).slice(0, MAX), sel = A.st.sel, si = sel && sel.kind === 'tile' ? syms.indexOf(sel.id) : -1;
    if (/^Arrow/.test(e.key)) {
      const cells = A.memo('grid.cells.k', [syms.length], () => KC.grid(syms.length, {w: 1200, h: 800}, GAP));
      if (g.lens && g.pin >= 0) {const j = near(cells, g.pin, e.key); if (j >= 0) A.put('grid', {pin: j, hover: j}); A.do.select('tile', syms[j >= 0 ? j : g.pin]); return true;}
      const j = si < 0 ? 0 : near(cells, si, e.key); if (j >= 0 && syms[j]) A.do.select('tile', syms[j]); return true;
    }
    if (e.key === 'Enter' && si >= 0) {A.do.symbol(syms[si], {page: 'trade'}); return true;}
    if (e.key === 'Backspace' && si >= 0 && !set.auto) {A.do.listRemove(set.id, syms[si]); return true;}
    return false;
  },
  esc: A => {
    const g = S(A);
    if (g.ren) {A.put('grid', {ren: null}); return true;}
    if (g.lens && g.pin >= 0) {A.put('grid', {pin: -1}); return true;}
    return false;
  },
});
function commitRen(A) {const g = S(A); if (!g.ren) return; const id = g.ren; A.put('grid', {ren: null}); A.do.listRename(id, g.renText);}
function addVals(A, set, n) {
  const g = S(A), R = results(A, set), hi = Math.min(g.hi, Math.max(0, R.length - 1)), h = 92 + Math.max(1, R.length) * 30;
  return {on: true, ...KA.place(A, {w: 320, h}, {side: 'bottom', align: 'end'}), q: g.q, type: e => A.put('grid', {q: e.target.value, hi: 0}),
    rows: R.map((r, i) => ({k: 'add-' + r.sym, sym: r.sym, name: r.name, kind: TYPE[r.type], cls: 'row gr-res' + (i === hi ? ' on' : '') + (r.inSet ? ' gr-in' : ''),
      inSet: r.inSet, tip: r.inSet ? r.sym + ' is already in ' + set.name : 'Add ' + r.sym + ' to ' + (set ? set.name : 'the set'),
      pick: () => {if (!r.inSet && addSym(A, r.sym)) A.put('grid', {q: '', hi: 0});}, over: () => g.hi !== i && A.put('grid', {hi: i})})),
    none: !!g.q.trim() && !R.length, hint: !g.q.trim(),
    foot: (set ? set.name : '') + ': ' + n + ' of 16. Return adds; the field stays open.'};
}
function outVals(A, w, j) {
  const g = S(A), l = KA.lists(A).find(x => x.id === w.id), syms = l ? arrange(A, l.syms, g.arrange).slice(0, MAX) : [], n = syms.length;
  const area = {w: OUT.w - 16, h: OUT.h - 52 - 8}, cells = A.memo('grid.out.' + w.id, [n], () => KC.grid(n, area, 6));
  const top = j === g.outs.length - 1;
  return {k: 'out-' + w.id, title: (l ? l.name : 'Set') + ' · Charts', cls: 'win aux gr-out' + (w.top ? ' ontop' : '') + (top ? '' : ' inactive'),
    style: 'left: ' + w.x + 'px; top: ' + w.y + 'px; width: ' + OUT.w + 'px; height: ' + OUT.h + 'px; z-index: ' + (w.top ? 58 : 54) + (top ? '' : ''),
    area: 'width: ' + area.w + 'px; height: ' + area.h + 'px',
    tiles: syms.map((s, i) => tile(A, w.id, s, i, cells[i], n, -1, g)),
    topCls: 'btn sm' + (w.top ? ' on' : ''), topLabel: w.top ? 'Keep on Top: On' : 'Keep on Top',
    keepTop: () => A.put('grid', gg => ({outs: gg.outs.map(x => (x.id === w.id ? {...x, top: !x.top} : x))})),
    back: () => backToMain(A, w.id), front: () => {if (!top) popOut(A, w.id);},
    drag: e => {const x0 = w.x, y0 = w.y; A.drag(e, {move: p => A.put('grid', gg => ({outs: gg.outs.map(x => (x.id === w.id ? {...x, x: Math.max(0, Math.min(1440 - OUT.w, x0 + p.dx)), y: Math.max(24, Math.min(900 - 60, y0 + p.dy))} : x))}))});},
  };
}
KA.parts.grid.layout = (n, box, focus) => (focus >= 0 ? KC.lens(n, box, GAP, focus, 2.2) : KC.grid(n, box, GAP));
KA.parts.grid.arrange = arrange;
KA.parts.grid.fitTabs = fitTabs;
KA.parts.grid.setMenu = setMenu;
})();
