/* Keel app kit, part "move" (new, 2026-12-22, evening): the account at the title with the switch between PAPER and LIVE, and the one file that carries what
   the person made in Keel to another Mac. Fragment overlay: the popover move.accounts, the sheets move.export and move.import. Prefix mv-.
   The owner: "with two accounts, paper and live, the data must not mix"; "I use one computer for some time and then the other"; "no iCloud, import and export are fine". */
(() => {
const F = KD.fmt, FILE = 'Keel, Dec 4, 2026.keel', ACCTS = [['paper', 'PAPER', 'U•••4821', 'IB Gateway on this Mac, port 4002'], ['live', 'LIVE', 'U•••7306', 'IB Gateway on this Mac, port 4001']];
const plural = (n, one, many) => n + ' ' + (n === 1 ? one : many || one + 's');
// ---- the accounts
// the tag at the title says which account it is; only a change that nobody made in Keel gets a line of words (byGateway)
const unsent = A => !!A.st.draft || Object.keys(A.st.parked || {}).length > 0;
const go = (A, id, byGateway) => {
  const open = unsent(A), a = ACCTS.find(x => x[0] === id);
  if (A.do.account(id)) A.put('move', {done: byGateway ? {title: 'IB Gateway is signed in to ' + a[1] + ' ' + a[2] + ' now.', text: 'Keel shows this account.' + (open ? ' The order you were writing is closed, not sent.' : ''), undo: null} : null});
};
const pick = (A, id) => {
  A.do.close('pop');
  if (id === A.st.acct) return;
  const open = unsent(A), tail = open ? ' The order you are writing is closed, not sent.' : '';
  if (id === 'paper' && !open) return go(A, id);
  A.do.alert({title: id === 'live' ? 'Switch to the Live Account?' : 'Switch to the Paper Account?', text: (id === 'live' ? 'Orders you confirm there are real and use real money.' : 'Orders you confirm there are for practice.') + tail,
    buttons: [{label: 'Cancel', role: 'cancel'}, {label: 'Switch to ' + (id === 'live' ? 'LIVE' : 'PAPER'), run: () => go(A, id)}]});
};
const accVals = A => {
  const p = A.st.ui.pop; if (!p || p.id !== 'move.accounts') return {on: false};
  return {on: true, ...KA.place(A, {w: 330, h: 206}, {side: 'bottom', align: 'start'}), rows: ACCTS.map(([id, mode, num, gw]) => ({k: 'mv-acc-' + id, cls: 'mv-acc' + (id === A.st.acct ? ' on' : ''), cur: id === A.st.acct, mode, tag: 'tag ' + (id === 'live' ? 'err' : 'warn'), num, gw, pick: () => pick(A, id)}))};
};
// ---- the file for another Mac
const own = A => {const st = A.st, H = KA.parts.portfolio.history(A); return {lists: st.lists.items.filter(l => !l.auto).length, alerts: st.alerts.length, trades: H.rows.length};};
const expVals = A => {
  const sh = A.st.ui.sheet; if (!sh || sh.id !== 'move.export') return {on: false};
  const n = own(A), say = text => {A.do.close('sheet'); A.put('move', {done: {title: 'Exported.', text, undo: null}});};
  return {on: true, file: FILE, what: [plural(n.lists, 'list'), plural(n.alerts, 'alert'), plural(n.trades, 'imported trade'), 'settings and layouts'].join(' · '), cancel: () => A.do.close('sheet'),
    share: () => say('macOS opens its Share menu here. AirDrop is the quickest way to your other Mac.'), save: () => say(FILE + ' is in Downloads. Open it on your other Mac.')};
};
// what the invented file of the other Mac holds: one symbol more in a list, one alert, a newer statement; an alert that was changed on both Macs is newer on this one
const INC = {mac: 'MacBook Air', at: 'Thu, Dec 3, 9:42 PM', list: 'mine', sym: 'AVGO', alert: {sym: 'AMD', px: 150, text: 'AMD rises above 150.00.'}, stm: 'dec'};
const diff = A => {
  const st = A.st, l = st.lists.items.find(x => x.id === INC.list), news = KA.parts.portfolio.newIn(st.acct === 'paper' ? st.portfolio.stm : (st.accts.paper || {}).stm, INC.stm);
  return {sym: !!l && !l.syms.includes(INC.sym), alert: !st.alerts.some(a => a.sym === INC.alert.sym && a.px === INC.alert.px), trades: news.add, had: news.old, list: l ? l.name : ''};
};
const impVals = A => {
  const sh = A.st.ui.sheet; if (!sh || sh.id !== 'move.import') return {on: false};
  const d = diff(A), any = d.sym || d.alert || d.trades > 0, R = (k, title, right, text) => ({k: 'mv-r-' + k, title, right, text, has: !!text, cls: 'mv-r' + (right === 'Same as here' ? ' dim' : '')});
  return {on: true, title: 'Import from ' + INC.mac, sub: 'Saved ' + INC.at, any, none: !any,
    rows: [R('lists', 'Lists', d.sym ? '1 change' : 'Same as here', d.sym ? INC.sym + ' was added to ' + d.list + '.' : ''),
      R('alerts', 'Alerts', d.alert ? '1 new' : 'Same as here', d.alert ? INC.alert.text + ' TSLA below 340.00 was changed on both Macs: the one here is newer and stays.' : ''),
      R('trades', 'Trade history', d.trades ? d.trades + ' new' : 'Same as here', d.trades ? 'For PAPER U•••4821. ' + d.had + ' trades are here already and are not added twice.' : ''),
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
  // the banner after a switch, an export or an import (part chrome shows it)
  banner: A => {const d = A.st.move && A.st.move.done; if (!d) return null; const off = () => A.put('move', {done: null});
    return {title: d.title, text: d.text, sub: '', buttons: (d.undo ? [{label: 'Undo', k: 'mv-undo', pick: () => {A.do.unmerge(d.undo); off();}}] : []).concat([{label: 'Dismiss', k: 'mv-dismiss', pick: off}])};},
  accounts: ACCTS,
  vals: A => ({acc: accVals(A), exp: expVals(A), imp: impVals(A)}),
  cmd: (A, id, arg) => {
    if (id === 'move.accounts') return A.do.pop('move.accounts', arg || {x: 240, y: 60, w: 10, h: 10}), true;
    if (/^move\.to\./.test(id)) return pick(A, id.slice(8)), true;
    if (id === 'move.gateway') return go(A, A.st.acct === 'live' ? 'paper' : 'live', true), true;
    if (id === 'move.export' || id === 'export') return A.do.close('aux'), A.do.sheet('move.export'), true;
    if (id === 'move.import') return A.do.close('aux'), A.do.sheet('move.import'), true;
    return false;
  },
});
})();
