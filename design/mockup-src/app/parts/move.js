/* Keel app kit, part "move" (new, 2026-12-22, evening): the one file that carries what the person made in Keel to another Mac.
   Fragment overlay: the sheets move.export and move.import. Prefix mv-. Its banner also says what part "problem" wrote. The account at the title is part "login".
   The owner: "I use one computer for some time and then the other"; "no iCloud, import and export are fine". */
(() => {
const F = KD.fmt, FILE = 'Keel, Dec 4, 2026.keel';
const plural = (n, one, many) => n + ' ' + (n === 1 ? one : many || one + 's');
// ---- the file for another Mac
const own = A => {const st = A.st; return {lists: st.lists.items.filter(l => !l.auto).length, alerts: st.alerts.length, trades: KA.parts.portfolio.allTrades(A)};};
const expVals = A => {
  const sh = A.st.ui.sheet; if (!sh || sh.id !== 'move.export') return {on: false};
  const n = own(A), say = text => {A.do.close('sheet'); A.put('move', {done: {title: 'Exported.', text, undo: null}});};
  return {on: true, file: FILE, what: [plural(n.lists, 'list'), plural(n.alerts, 'alert'), plural(n.trades, 'imported trade'), 'settings and layouts'].join(' · '), cancel: () => A.do.close('sheet'),
    share: () => say('The system opens its Share menu here. AirDrop is the quickest way to your other Mac.'), save: () => say(FILE + ' is in Downloads. Open it on your other Mac.')};
};
// what the invented file of the other Mac holds: one symbol more in a list, one alert, a newer statement; an alert that was changed on both Macs is newer on this one
const INC = {mac: 'MacBook Air', at: 'Thu, Dec 3, 9:42 PM', list: 'mine', sym: 'AVGO', alert: {sym: 'AMD', px: 150, text: 'AMD rises above 150.00.'}, stm: 'dec'};
const diff = A => {
  const st = A.st, l = st.lists.items.find(x => x.id === INC.list), news = KA.parts.portfolio.newIn(KA.parts.portfolio.stmOf(A, 'paper'), INC.stm);
  return {sym: !!l && !l.syms.includes(INC.sym), alert: !st.alerts.some(a => a.sym === INC.alert.sym && a.px === INC.alert.px), trades: news.add, had: news.old, list: l ? l.name : ''};
};
const impVals = A => {
  const sh = A.st.ui.sheet; if (!sh || sh.id !== 'move.import') return {on: false};
  const d = diff(A), any = d.sym || d.alert || d.trades > 0, R = (k, title, right, text) => ({k: 'mv-r-' + k, title, right, text, has: !!text, cls: 'mv-r' + (right === 'Same as here' ? ' dim' : '')});
  return {on: true, title: 'Import from ' + INC.mac, sub: 'Saved ' + INC.at, any, none: !any,
    rows: [R('lists', 'Lists', d.sym ? '1 change' : 'Same as here', d.sym ? INC.sym + ' was added to ' + d.list + '.' : ''),
      R('alerts', 'Alerts', d.alert ? '1 new' : 'Same as here', d.alert ? INC.alert.text + ' TSLA below 340.00 was changed on both Macs: the one here is newer and stays.' : ''),
      R('trades', 'Trade history', d.trades ? d.trades + ' new' : 'Same as here', d.trades ? 'For ' + KA.acctName('paper') + '. ' + d.had + ' trades are here already and are not added twice.' : ''),
      R('settings', 'Settings and layouts', 'Same as here', '')],
    cancel: () => A.do.close('sheet'), cancelText: any ? 'Cancel' : 'Close',
    ok: () => {
      const st = A.st, before = {lists: st.lists, alerts: st.alerts, stm: st.portfolio.stm, accts: st.accts}, bits = [d.sym && '1 symbol', d.alert && '1 alert', d.trades && plural(d.trades, 'trade')].filter(Boolean);
      A.do.merge({list: d.sym ? [INC.list, INC.sym] : null, alert: d.alert ? INC.alert : null, stm: d.trades ? INC.stm : null});
      A.do.close('sheet'); A.put('move', {done: {title: 'Imported from ' + INC.mac + '.', text: bits.join(', ') + ' new.', undo: before}});
    }};
};
KA.part('move', {
  init: () => ({done: null}),
  // the banner after an export or an import (part chrome shows it)
  banner: A => {const d = A.st.move && A.st.move.done; if (!d) return null; const off = () => A.put('move', {done: null});
    return {title: d.title, text: d.text, sub: '', buttons: (d.undo ? [{label: 'Undo', k: 'mv-undo', pick: () => {A.do.unmerge(d.undo); off();}}] : []).concat([{label: 'Dismiss', k: 'mv-dismiss', pick: off}])};},
  vals: A => ({exp: expVals(A), imp: impVals(A)}),
  cmd: (A, id) => {
    if (id === 'move.export' || id === 'export') return A.do.close('aux'), A.do.sheet('move.export'), true;
    if (id === 'move.import') return A.do.close('aux'), A.do.sheet('move.import'), true;
    return false;
  },
});
})();
