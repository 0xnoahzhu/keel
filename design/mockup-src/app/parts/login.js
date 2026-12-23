/* Keel app kit, part "login" (new, 2026-12-23): which account it is. IB Gateway is signed in to live or to paper, never to both, so Keel shows what the login is and offers no way
   to change it; the other one is reached by signing in to IB Gateway with it (r13/ACCOUNT.md). Only a login that holds several accounts gets a menu, with exactly these accounts.
   No fragment: the toolbar draws KA.parts.login.title(A), part chrome the banner, part settings the line KA.parts.login.line(A). Commands login.<key> and login.refuse stand in Simulate. */
(() => {
const ONLY_PAPER = 'Keel works with paper accounts only for now, and has closed the connection. This IB Gateway is signed in to another account.';
const typed = A => {const st = A.st; return Object.keys(st.parked || {}).length + (st.draft && st.draft.touched ? 1 : 0);};
const group = A => KA.logins[A.st.signed];
const orders = (n, tail) => (n ? (n === 1 ? 'The order' : 'The ' + n + ' orders') + ' you were writing ' + (n === 1 ? 'is ' : 'are ') + tail : '');
// go(key): IB Gateway is signed in to something else while Keel runs; the banner says so. Keel's own market is another start of Keel, so nothing is said
const go = (A, key) => {
  const st = A.st, was = st.acct, from = st.signed, n = typed(A);
  if (!A.do.login(key)) return;
  const now = A.st.acct, more = group(A).length - 1, own = from === 'demo' || key === 'demo' || (from === key && now === was);
  A.put('login', {said: own ? null : {title: 'IB Gateway is signed in to ' + KA.acctName(now) + (more ? ' and ' + more + ' more' : '') + ' now.',
    text: now === was ? '' : orders(n, 'kept with ' + KA.badge(was).account + '.') || orders(typed(A), 'still here.')}});
};
// title(A): the account under the page's name
const title = A => {
  const st = A.st, b = KA.badge(), g = group(A), many = g.length > 1, up = st.conn.up, kind = b.mode.toLowerCase(), other = kind === 'live' ? 'the paper one' : 'the live one';
  const tip = !b.account ? 'Keel\u2019s own market with invented prices. Nothing is sent to IBKR.' : !up ? 'The account IB Gateway was signed in to last.'
    : 'IB Gateway is signed in to this ' + kind + ' account; for ' + other + ', sign in to IB Gateway with it.';
  const open = e => {const x = KU.box(e.currentTarget, A._r.root, 1440); if (e.preventDefault) e.preventDefault();
    A.do.ctx({x: x.x, y: x.y + x.h + 3}, g.map(id => ({label: KA.accts[id].id, chk: id === st.acct, run: () => A.do.account(id)})), {at: g.indexOf(st.acct)});};
  return {one: !many, many, num: b.account, hasNum: !!b.account, mode: b.mode, cls: b.cls, tip, manyTip: 'Your ' + g.length + ' ' + kind + ' accounts of this login', say: 'Account: ' + b.mode + (b.account ? ' ' + b.account : ''), open,
    key: e => {if (!A.st.ui.ctx && (e.key === 'ArrowDown' || e.key === ' ' || e.key === 'Enter')) {e.stopPropagation(); open(e);}}, keep: e => {if (e && e.preventDefault) e.preventDefault();}};
};
// line(A): what the login is, for Settings \u203A Connection
const line = A => {
  const c = A.st.conn, g = group(A), b = KA.badge();
  if (!c.up) return {on: false, off: true, again: () => A.do.reconnect(), text: 'Not connected since ' + c.lostAt + '.', help: c.refused ? ONLY_PAPER : 'Live or paper follows the login of IB Gateway.'};
  return {on: true, off: false, text: '', mode: b.mode, cls: b.cls, nums: g.map(id => KA.accts[id].id).join(', '), help: 'Live or paper follows the login of IB Gateway.'};
};
KA.part('login', {
  init: () => ({said: null, used: null}),
  title, line, go, ONLY_PAPER,
  banner: A => {const d = A.st.login.said; return d ? {back: false, info: true, title: d.title, text: d.text, sub: '', buttons: [{label: 'Dismiss', k: 'lg-dismiss', pick: () => A.put('login', {said: null})}]} : null;},
  // Simulate: what IB Gateway may be signed in to
  menu: A => [['paper', 'The Paper Account'], ['live', 'The Live Account'], ['family', 'A Live Login with Three Accounts']].map(([k, label]) => ({id: 'login.' + k, label, chk: A.st.signed === k && !A.st.conn.refused}))
    .concat([{id: 'login.refuse', label: 'A Live Account, Refused for Now', chk: !!A.st.conn.refused}, {sep: true}, {id: 'login.demo', label: 'Demo Instead of IB Gateway', chk: A.st.signed === 'demo'}]),
  vals: () => ({}),
  cmd: (A, id) => {
    if (id === 'login.refuse') {if (A.st.signed !== 'paper') go(A, 'paper'); A.put('login', {said: null}); A.do.refuse(); return true;}
    if (/^login\./.test(id) && KA.logins[id.slice(6)]) return go(A, id.slice(6)), true;
    return false;
  },
});
})();
