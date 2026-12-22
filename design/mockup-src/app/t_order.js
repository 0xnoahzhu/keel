// node kit/app-snap/peek/t_order.js : the order of the lists and of their symbols (dragging, Option-Up / Option-Down) and the sorting of a list by its column heads. Exit code 1 on a failure
const fs = require('fs'), path = require('path'), R = path.join(__dirname, '..', '..', '..'), rd = f => fs.readFileSync(path.join(R, f), 'utf8');
const APP = 'kit/app-snap/peek/', FILES = ['kit/v11/keel-data.js', 'kit/v11/keel-ui.js', 'kit/keel-glass.js', 'kit/v11/keel-chart.js', APP + 'core.js', APP + 'parts/chrome.js', APP + 'parts/watchlist.js', APP + 'parts/grid.js'];
const {KD, KA, WL} = new Function(FILES.map(rd).join('\n;\n') + '\n;return {KD, KU, KG, KA, WL};')();
let n = 0; const bad = [], ok = (c, m) => {n++; if (!c) bad.push(m);};
const freeze = o => {if (o && typeof o === 'object' && !Object.isFrozen(o)) {Object.freeze(o); Object.values(o).forEach(freeze);} return o;};
const mk = () => {const c = {state: freeze(KA.init({})), props: {}, setState(p) {this.state = freeze({...this.state, ...p});}}; const A = KA.app(c); KA.mount(c, {}); return A;};
const ids = A => KA.lists(A).map(l => l.id).join(' '), syms = (A, id) => KA.lists(A).find(l => l.id === id).syms.join(' ');
{
  const A = mk(), a = ids(A).split(' '), b = a.slice(1).concat(a[0]);
  ok(A.do.listArrange(b) && ids(A) === b.join(' '), 'the lists take the new order');
  A.do.undo(); ok(ids(A) === a.join(' '), 'Undo puts the lists back');
  ok(!A.do.listArrange(a) && !A.do.listArrange(b.slice(1)) && !A.do.listArrange(b.slice(1).concat('nope')) && !A.do.listArrange(null) && ids(A) === a.join(' '), 'the same order, a missing or an unknown list change nothing');
}
{
  const A = mk(), a = syms(A, 'mine').split(' '), b = [a[2], a[0], a[1], ...a.slice(3)];
  ok(A.do.symArrange('mine', b) && syms(A, 'mine') === b.join(' '), 'the symbols of an own list take the new order');
  ok(!A.do.symArrange('mine', b.slice(1)) && !A.do.symArrange('mine', b.slice(1).concat('NOPE')) && !A.do.symArrange('gone', b) && syms(A, 'mine') === b.join(' '), 'a missing or an unknown symbol, an unknown list change nothing');
  A.do.listRemove('mine', a[3]); A.do.undo(); A.do.undo(); ok(syms(A, 'mine') === a.join(' '), 'Undo puts the symbols back');
  const has = a.includes('F') ? 'NIO' : 'F'; A.do.symArrange('mine', b); A.do.listAdd('mine', has); ok(syms(A, 'mine') === b.concat(has).join(' '), 'a new symbol joins at the end');
}
{
  const A = mk(), a = syms(A, 'alerts').split(' '), b = a.slice().reverse(), more = 'MSFT';
  ok(a.length > 1 && A.do.symArrange('alerts', b) && syms(A, 'alerts') === b.join(' '), 'an automatic list keeps the order the user gave it');
  A.do.alertAdd({sym: more, kind: 'price', text: more + ' rises above 999', rule: 'off', px: 999, test: {f: 'last', op: 'above', v: 999}}); ok(syms(A, 'alerts') === b.concat(more).join(' '), 'a symbol Keel adds to it joins at the end');
  const z = KA.lists(A).find(l => l.scanner) || (A.do.listNew('Scan', {syms: ['SOXL', 'SMCI'], scanner: 'top'}), KA.lists(A).find(l => l.scanner)), o = syms(A, z.id); ok(!A.do.symArrange(z.id, o.split(' ').reverse()) && syms(A, z.id) === o, 'a scanner list keeps the ranks of IB');
}
{ // sorting: every list by Symbol, Last, Chg and Chg %, each list for itself; numbers start with the largest, Symbol with A; the third click gives the user's order back
  const A = mk(), view = () => WL.vals(A, {box: {w: 264}}), order = () => view().secs[0].rows.map(r => r.sym), val = {sym: s => s, last: s => A.q(s).last, chg: s => A.q(s).chg, pct: s => A.q(s).chgPct};
  const set = (id, s) => A.put('watchlist', x => ({sort: {...x.sort, [id]: s}}));
  for (const by of ['last', 'chg', 'pct', 'sym']) {
    const a = WL.nextSort(null, by), b = WL.nextSort(a, by), c = WL.nextSort(b, by);
    ok(a.by === by && a.dir === (by === 'sym' ? 1 : -1) && b.dir === -a.dir && c.by === 'my', by + ': first click, second click, third click');
    for (const id of ['mine', 'semis', 'held', 'macro']) for (const s of [a, b]) {
      A.do.listSelect(id); set(id, s); const v = order().map(val[by]), l = KA.lists(A).find(x => x.id === id).syms;
      ok(v.length === l.length && v.every((x, i) => !i || (s.dir > 0 ? v[i - 1] <= x : v[i - 1] >= x)), id + ' sorted by ' + by + (s.dir > 0 ? ' up' : ' down'));
    }
  }
  set('mine', {by: 'pct', dir: -1}); set('semis', {by: 'sym', dir: 1}); A.do.listSelect('semis'); const s1 = order().join(' '); A.do.listSelect('mine'); const m1 = order().join(' '); A.do.listSelect('semis');
  ok(s1 === order().join(' ') && s1 === s1.split(' ').sort().join(' ') && m1 !== syms(A, 'mine'), 'each list remembers its own sorting');
  set('mine', {by: 'my', dir: 1}); A.do.listSelect('mine'); ok(order().join(' ') === syms(A, 'mine'), 'My Order is the order of the user');
  ok(view().cols.map(c => c.label).join('|') === 'Symbol|Last|Chg|Chg %' && WL.vals(A, {box: {w: 212}}).cols.map(c => c.label).join('|') === 'Symbol|Last|Chg %', 'four columns at 264, three at 212');
  const at212 = () => WL.vals(A, {box: {w: 212}}).cols, heads = () => at212().map(c => c.label).join('|');
  for (const by of ['sym', 'last', 'chg', 'pct']) {set('mine', {by, dir: -1}); ok(heads() === (by === 'chg' ? 'Symbol|Last|Chg' : 'Symbol|Last|Chg %') && at212().filter(c => / wl-by/.test(c.cls)).length === 1, 'at 212, sorted by ' + by + ': the head that sorts shows');}
  set('mine', {by: 'my', dir: 1});
}
{ // what can be dragged has no Move command; the order of the lists in view leaves hidden lists where they are; All follows the lists
  const A = mk(), l = KA.lists(A), flat = m => m.flatMap(x => [x.label].concat((x.sub || []).map(y => y.label)));
  ok(l.every(x => !flat(WL.secMenu(A, x)).concat(flat(WL.rowMenu(A, x, x.syms[0]))).some(s => /^Move (Up|Down|Left|Right)$/.test(s || ''))), 'no Move Up, Down, Left or Right in the menus');
  ok(l.every(x => !flat(WL.secMenu(A, x)).some(s => /^(Sort|My Order|Symbol|Last|Change|IB’s Rank)/.test(s || ''))), 'no sorting in the menus: the column heads do it');
  ok(l.every(x => flat(WL.secMenu(A, x)).join('|') === (x.auto ? 'Hide List' : 'Rename|Delete List…')), 'a list\'s menu has only that list\'s commands');
  ok(l.every(x => !flat(KA.parts.grid.setMenu(A, x)).some(s => /New|Manage/.test(s || ''))) && flat(KA.parts.grid.setMenu(A, l.find(x => !x.auto))).filter(Boolean).join('|') === 'Rename|Pop Out|Delete Set…', 'a set\'s menu too');
  A.do.pop('watchlist.pick', {x: 100, y: 100, w: 10, h: 10}); const pk = WL.vals(A, {box: {w: 264}}).pk; ok(pk.on && [pk.newList, pk.scan, pk.manage].every(f => typeof f === 'function') && WL.scanMenu(A).length === Object.keys(KD.SCANNERS).length, 'the foot of the popover has New List, New Scanner List and Manage Lists'); A.do.pop(null);
  const del = id => {WL.secMenu(A, KA.lists(A).find(x => x.id === id)).find(x => x.danger).run(); const t = A.st.ui.alert ? A.st.ui.alert.text : ''; A.do.close('alert'); return t;};
  const other = (id, s) => KA.lists(A).some(x => !x.auto && !x.scanner && x.id !== id && x.syms.includes(s));
  for (const id of l.filter(x => !x.auto && !x.scanner && x.syms.length).map(x => x.id)) {const s = KA.lists(A).find(x => x.id === id).syms, k = s.filter(x => !other(id, x)).length, t = del(id); ok(k === 0 ? /stays? in your other lists/.test(t) : (k === s.length ? /^Its /.test(t) : t.startsWith(k + ' of its ' + s.length)) && /in no other list/.test(t), id + ': the question says what becomes of the symbols (' + t + ')');}
  ok(A.do.listNew('Scan', {syms: ['NVDA'], scanner: 'MOST_ACTIVE'}) && /scanner/.test(del(A.st.lists.sel)), 'a scanner list: it can be made again');
  A.do.sheet('watchlist.lists'); const mg = WL.vals(A, {box: {w: 264}}).mg; ok(mg.on && !mg.newList, 'Manage Lists has no second New List'); A.do.sheet(null);
  A.do.listHide('held', true); const seen = KA.lists(A).filter(x => !x.hidden).map(x => x.id), all0 = ids(A).split(' ');
  KA.moveList(A, seen, seen.length - 1, 0); const all1 = ids(A).split(' '); ok(all1[0] === seen[seen.length - 1] && all1.slice(1).join(' ') === all0.slice(0, -1).join(' '), 'the last list dragged to the top');
  KA.moveList(A, KA.lists(A).filter(x => !x.hidden).map(x => x.id), 0, 2); const v = KA.lists(A).filter(x => !x.hidden).map(x => x.id); ok(v[2] === seen[seen.length - 1] && v[0] === seen[0] && v[1] === seen[1] && ids(A).split(' ').length === all0.length, 'and to the third place');
  ok(!syms(A, 'all').split(' ').includes('GOOGL') && A.do.listAdd('mine', 'GOOGL') && syms(A, 'all').split(' ').includes('GOOGL'), 'All has every symbol of the lists');
}
console.log(bad.length ? bad.map(x => 'FAILED ' + x).join('\n') : 'all passed (' + n + ' checks)'); process.exit(bad.length ? 1 : 0);
