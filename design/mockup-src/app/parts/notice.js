/* Keel app kit, part "notice" (new, 2026-12-24): what Keel has to say comes out of the bell at the top right as a small capsule and goes back into it by itself after some seconds.
   The owner, that day: the line at the top had to be closed by hand every time; it may pop up and go by itself, but design it well; the long bar looks strange; Settings needs none of it.
   One place for all of it: orders, alerts, an import; and a state that lasts (no connection), which stays out until it is over. Nothing covers a price and nothing
   pushes the page. What can be seen where it was done is not told at all (settings, columns, sorting, moving, removing, deleting), and there is no Undo in it (the owner, the same day: no Undo anywhere); Command-Z in the menu Edit works as ever.
   The core calls KA.told(w, where, note) for every note and speak(w, spec) for a new entry at the bell. Fragment main stands behind the bell in the toolbar. Prefix nc-. */
(() => {
const STAY = {info: 4500, good: 5500, act: 7000, warn: 9000, err: 12000}, MAX = 268, own = (o, k) => Object.prototype.hasOwnProperty.call(o || {}, k);
const cut = s => String(s || '').trim().replace(/[.\s]+$/, ''), cap = s => (s ? s[0].toUpperCase() + s.slice(1) : s);
// ---- which notes are told, and in which words: a head and a second, quieter line
const order = s => {const i = s.indexOf(', '); return i < 0 ? [s, ''] : [s.slice(0, i), cap(s.slice(i + 2).replace(/ \((until|from)[^)]*\)/, '').split(', ').join(' · '))];};
// what the person did and can see is not told; an alert that was set is, and a symbol that went into a list they do not look at
const OWN = {alerts: /^(Add|Change) Alert/, lists: /^Add /};
const told = (w, where, n) => {
  const s = String(n.text || ''), tone = n.kind === 'err' ? 'err' : n.kind === 'warn' ? 'warn' : 'info', own = n.undo || null, act = n.act || null, base = {tone, act, where};
  if (own && where !== 'orders' && !(OWN[where] && OWN[where].test(own.label))) return null;
  if (!s || where === 'settings' || where === 'columns' || (IN[where] && IN[where](w) && !/^Draft kept/.test(s))) return null;
  let m;
  if (where === 'orders') {
    if ((m = /^Sent to IBKR: (.*)$/.exec(s))) {const [a, b] = order(cut(m[1])); return {...base, icon: 'k-check', title: 'Sent: ' + a, text: b, go: 'orders'};}
    if ((m = /^Filled: (.*?) @ (.*)$/.exec(s))) {const k = /^(Sold|Bought) ([\d,.]+) of ([\d,.]+) (.*)$/.exec(m[1]); return {...base, tone: 'good', icon: 'k-check', key: 'f' + (k ? k[4] : m[1].replace(/^\w+ [\d,.]+ /, '')), title: k ? k[1] + ' ' + k[3] + ' ' + k[4] : m[1], text: k ? 'filled in full · the last ' + k[2] + ' at ' + cut(m[2]) : 'at ' + cut(m[2]) + ' · filled in full', go: 'filled'};}
    if ((m = /^Partial (.*?) \/ (.*?): (.*?) @ (.*)$/.exec(s))) return {...base, tone: 'good', icon: 'k-check', key: 'f' + m[3].replace(/^\w+ [\d,.]+ of [\d,.]+ /, ''), title: m[3], text: 'at ' + cut(m[4]) + ' · the rest works on', go: 'orders'};
    if ((m = /^Cancelled: (.*)$/.exec(s))) return {...base, icon: 'k-xmark', title: 'Cancelled', text: cut(m[1]), go: 'cancelled'};
    if ((m = /^Rejected by IBKR: (.*)$/.exec(s))) return {...base, icon: 'k-error', title: 'Order rejected', text: cap(cut(m[1])), go: 'orders'};
    if (/^Cancel requested/.test(s)) return {...base, icon: 'k-clock', title: 'Cancel requested', text: 'It may still fill until IBKR confirms', go: 'orders'};
  }
  if (where === 'draft' && (m = /^(Draft kept: .+)\. (Open its .+)$/.exec(s))) return {...base, icon: 'k-check', title: m[1], text: cut(m[2])};
  if (where === 'lists' && !own && tone === 'info') return null;
  if (where === 'lists' && (m = /^(.*?) (holds every symbol of your lists|is filled from [^.]*|is automatic)[.:].*cannot be removed\.$/.exec(s))) return {...base, title: m[1] + ' cannot be edited', text: /holds/.test(m[2]) ? 'It holds the symbols of all your lists' : 'It ' + m[2].replace('is automatic', 'fills itself'), icon: 'k-info'};
  if (where === 'lists' && (m = /^IB’s scanner fills (.*?)\..*cannot be removed\.$/.exec(s))) return {...base, title: m[1] + ' cannot be edited', text: 'IB’s scanner fills it', icon: 'k-info'};
  if (where === 'lists' && (m = /^Added (.*?) to (.*)$/.exec(s))) {const l = w.lists.items.find(x => x.id === w.lists.sel); if (l && l.name === cut(m[2])) return null; return {...base, icon: 'k-check', title: 'Added ' + m[1], text: 'to ' + cut(m[2])};}
  if (where === 'lists' && (m = /^Removed (.*?) from (.*)$/.exec(s))) return {...base, icon: 'k-trash', title: 'Removed ' + m[1], text: 'from ' + cut(m[2])};
  if (/^options\./.test(where) && !/^Cleared/.test(s) && tone === 'info') return null;
  const icon = tone === 'err' ? 'k-error' : tone === 'warn' ? 'k-warning' : where === 'alerts' ? 'k-bell' : /deleted|Cleared|Discarded|dismissed/.test(s) ? 'k-trash' : 'k-check';
  if ((m = /^([^.:]{3,34}): (.+)$/.exec(s)) || (m = /^([^.:]{3,34})\. (.+)$/.exec(s))) return {...base, icon, title: m[1], text: cap(cut(m[2]))};
  return {...base, icon, title: cut(s), text: ''};
};
// ---- a state that lasts, or what an import, a login and a restored connection have to say (they were banners of the page before)
const lasting = A => {
  const b = KA.banner(A), c = A.st.conn; if (!b || !b.on) return null;
  const off = (b.buttons || []).find(x => x.label === 'Dismiss'), re = (b.buttons || []).find(x => /^Reconnect/.test(x.label)), set = () => A.do.settings('connection');
  if (b.state === 'refused') return {id: 'refused', stay: true, tone: 'warn', icon: 'k-wifi-off', title: 'Not connected', text: 'Paper accounts only', btn: re && {label: 'Reconnect', run: re.pick}, open: set};
  if (b.state === 'lost') return {id: 'lost', stay: true, tone: 'warn', icon: 'k-wifi-off', title: 'Not connected', text: 'since ' + String(c.lostAt).replace(/:\d\d(?= |$)/, '') + (c.tries ? ' · attempt ' + c.tries : ''), btn: re && {label: 'Reconnect', run: re.pick}, open: set};
  if (b.state === 'viewOnly') return null; // a tag beside PAPER says it
  if (b.state === 'back') return {id: 'back', tone: 'good', icon: 'k-check', title: 'Connected again', text: (/fill/.test(b.text) && !/no fills/.test(b.text) ? (/and (\d+ fills?)/.exec(b.text) || ['', ''])[1] + ' caught up' : 'Nothing was missed'), end: off && off.pick};
  return {id: 'b:' + b.title, tone: 'info', icon: 'k-info', title: cut(b.title), text: cut(b.text), end: off && off.pick, long: true};
};
// ---- widths: measured in the page itself (its figures all have one width), estimated in Node
const TW = new Map();
const tw = (s, c) => {
  const d = typeof document !== 'undefined' && document, el = d && d.querySelector('[data-root]'), k = c + s; if (!s) return 0; if (!el) return s.length * 6.3;
  let v = TW.get(k);
  if (v == null) {
    const h = tw.h || (tw.h = d.body.appendChild(d.createElement('div'))), m = d.createElement('span');
    h.className = el.className; h.style.cssText = 'position:fixed;left:-9999px;top:0;width:auto;height:auto;min-width:0;min-height:0;visibility:hidden;transform:none';
    m.className = c; m.style.cssText = 'display:inline-block;white-space:nowrap;width:auto'; m.textContent = s; h.replaceChildren(m); v = m.offsetWidth + 1; h.replaceChildren(); if (v > 1) TW.set(k, v);
  }
  return v;
};
// ---- one at a time: a newer one waits until the one before it could be read, a warning a little longer
const now = () => (typeof performance !== 'undefined' ? performance.now() : 0);
let shown = null, timed = null, born = 0, nextOf = null, turn = 0, tipped = false;
// once, soon after the start: what the strip above the tables said until 2026-12-24 (it stood there until it was closed by hand)
const tip = A => {if (tipped || !A._r.live) return; tipped = true; A.after('notice.tip', 1500, () => {if (!A.st.lock.on && !A.st.notice.on && A.st.nav.page === 'portfolio') A.put('notice', {on: true, q: [], n: {id: 'tip', tone: 'info', icon: 'k-eye', title: 'Space shows a preview', text: 'of the selected row, with its chart', where: 'tip'}});});};
const next = A => {const q = A.st.notice.q || []; if (q.length) A.put('notice', {on: true, n: q[0], q: q.slice(1)});};
const close = A => {const n = timed; timed = null; if (n && n.end) n.end(); if (!A.st.notice.on) return; if ((A.st.notice.q || []).length) next(A); else A.put('notice', {on: false});};
const vals = A => {
  tip(A);
  const s = A.st.notice, bell = !!A.st.ui.pop && A.st.ui.pop.id === 'notifications.pop', b = lasting(A), over = !!b && b.stay && s.on && !!s.n && s.n.tone === 'info' && !s.n.act, cur = A.st.lock.on ? null : s.on && s.n && !bell && !over ? s.n : b;
  if (over && !A.st.lock.on) A.after('notice.over', 0, () => {timed = null; const q = A.st.notice.q || []; if (q.length) next(A); else A.put('notice', {on: false});}); // a lost connection does not wait for a hint
  if (cur && (!shown || shown.id !== cur.id || shown.title !== cur.title || shown.text !== cur.text)) {if (!shown || shown.id !== cur.id) turn ^= 1; shown = cur;}
  if (cur && !cur.stay && (!timed || timed.id !== cur.id)) {timed = cur; born = now(); A.after('notice', STAY[(cur.btn || cur.act) && cur.tone === 'info' ? 'act' : cur.tone] || 4500, () => close(A));}
  if (cur && cur === s.n && (s.q || []).length && nextOf !== cur.id) {nextOf = cur.id; A.after('notice.next', Math.max(0, (cur.tone === 'warn' || cur.tone === 'err' ? 4000 : 1900) - (now() - born)), () => {nextOf = null; next(A);});}
  const n = shown || {tone: 'info', icon: 'k-info', title: '', text: ''}, on = !!cur, btn = n.act ? {label: n.act.label, run: () => {n.act.run(); close(A);}} : n.btn || null;
  const bw = btn ? tw(btn.label, 'nc-b') + 4 : 6, room = MAX - 44 - bw, t1 = tw(n.title, 'nc-h'), t2 = tw(n.text, 'nc-d'), two = !!n.text, wrap = !two && t1 > room;
  const text = Math.min(room, two ? Math.max(t1, t2) : wrap ? Math.ceil(t1 / 2) + 30 : t1), W = 44 + text + bw + 36;
  return {on, cls: 'nc-pill nc-' + n.tone + (on ? ' on' : ''), style: 'width: ' + (on ? W : 36) + 'px', inCls: 'nc-in nc-f' + turn, icon: n.icon, title: n.title, text: n.text, two, one: !two, textStyle: 'width: ' + text + 'px', oneCls: 'nc-o' + (wrap ? ' nc-w' : ''),
    say: n.title + (n.text ? '. ' + n.text : ''), canBtn: !!btn, btnLabel: btn ? btn.label : '', btn: () => btn && btn.run(), btnTip: '', bellCls: 'nc-bell' + (on && !n.stay ? ' nc-r' + turn : ''),
    hold: () => {A.after('notice', 0); A.after('notice.next', 0);}, free: () => {nextOf = null; if (timed) A.after('notice', 1800, () => close(A));},
    go: () => {if (n.open) return n.open(); if (n.go) {A.do.go('portfolio'); A.put('portfolio', {tab: n.go});} if (!n.stay) close(A);}};
};
// a word about what is done inside a sheet stands at the sheet's own foot, as one quiet line, and goes by itself as well
const IN = {draft: st => !!st.draft, lists: st => !!st.ui.sheet};
KA.lineOf = (A, where) => {const n = A.st.ui.note[where]; if (!n || n.undo || !IN[where] || !IN[where](A.st) || /^Draft kept/.test(n.text)) return null; if (KA.lineOf.last !== n) {KA.lineOf.last = n; A.after('notice.line', n.kind ? 9000 : 6000, () => A.do.note({where}));} return n;};
KA.told = told;
KA.part('notice', {init: () => ({on: false, n: null}), vals});
})();
