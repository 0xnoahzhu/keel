/* Keel app kit, part "about" (new, 2026-12-26): the last page of Settings, and the one place for a new version. The owner: the bigger designs were too much, "add an About page instead".
   A new version is told once, by a plain message out of the bell; the message, its entry in the list, and in the menu Keel both About Keel and Check for Updates… open this page.
   Nothing is changed before Update is pressed. Slice {at, is, p, next, gone}: at = the version that runs; is = idle, checking, latest, new, off (no connection), run (progress p), bad (downloaded, but its signature is not right: thrown away, the version that runs stays);
   next = what a check finds here (Simulate): new, latest, off, bad (a new version that fails its check); gone = Keel is closing and opening again. The page itself is drawn in settings.html. Prefix ab-. */
(() => {
const F = KD.fmt, NEXT = '0.0.2', SIZE = '18.4 MB';
// what the new version brings; the words come from its release on GitHub. The versions before it are not told here (the owner): GitHub has them all
const NEWS = [['k-search', 'Search finds pages and settings too'], ['k-clock', 'Choose the time zone and the 12 or 24-hour clock'], ['k-star', '30 styles of result cards']];
const found = a => a.next === 'new' || a.next === 'bad';
const me = A => A.st.about, put = (A, p) => A.put('about', p);
const drafts = A => Object.keys(A.st.parked || {}).length + (A.st.draft && A.st.draft.touched ? 1 : 0);
const tell = A => {
  const st = A.st; if (me(A).at === NEXT || me(A).told || !found(me(A))) return;
  if (st.lock.on || st.ui.sheet || st.ui.alert) return void A.after('about.tell', 2000, () => tell(A)); // not into an order that is being written, nor onto the lock screen
  put(A, {told: true, is: 'new'});
  A.do.notify({kind: 'sys', title: 'Keel ' + NEXT + ' is available', go: 'about', goLabel: 'Show in Settings', say: {icon: 'k-arrow-down', open: () => open(A)}});
};
// the page, with the message gone and its entry read
const open = A => {const n = A.st.notifs.items.find(x => x.go === 'about'); if (!n || !A.do.openNotif(n.id)) A.do.settings('about');};
const check = A => {
  if (me(A).is === 'run') return;
  put(A, {is: 'checking'});
  A.after('about.check', 1200, () => {const a = me(A); put(A, {is: a.at === NEXT ? 'latest' : found(a) ? 'new' : a.next, told: a.told || found(a)});});
};
const update = A => {
  put(A, {is: 'run', p: 0});
  const go = () => {const p = me(A).p + 5; if (me(A).is !== 'run') return; put(A, {p: Math.min(100, p)}); A.after('about.run', p < 100 ? 110 : 500, p < 100 ? go : me(A).next === 'bad' ? () => put(A, {is: 'bad'}) : () => {
    put(A, {gone: true}); A.after('about.run', 1000, () => {A.do.reopened(); put(A, {gone: false, is: 'idle', at: NEXT});});});};
  A.after('about.run', 110, go);
};
const one = t => t.replace(/ /g, '\u00a0'); // a time is never broken
const SAY = {idle: a => (a.at === NEXT ? '' : 'Checked at ' + one(F.hmIn(0, KD.NOW.minute - 32, {refDay: 0}))), checking: () => 'Checking\u2026', latest: () => 'Up to date at ' + one(F.hmIn(0, KD.NOW.minute, {refDay: 0})), new: () => NEXT + ' is available, ' + SIZE, off: () => 'No connection to GitHub', bad: () => NEXT + ' could not be verified', run: a => (a.p < 100 || a.next === 'bad' ? 'Downloading ' + a.p + '%' : 'Opening again\u2026')};
const page = A => {
  const a = me(A), fresh = a.is === 'new', bad = a.is === 'bad', n = drafts(A), busy = a.is === 'checking' || a.is === 'run';
  return {version: 'Version ' + a.at, say: SAY[a.is](a), coming: fresh || bad || a.is === 'run', title: 'New in ' + NEXT, news: NEWS.map(([icon, text]) => ({icon, text})),
    web: () => A.do.hear({tone: 'info', icon: 'k-external', title: 'All versions open in your browser'}),
    lost: n > 0 && (fresh || bad), lostText: n === 1 ? 'The order you were writing will be lost' : 'The ' + n + ' orders you were writing will be lost',
    label: fresh || a.is === 'run' ? 'Update' : a.is === 'off' || bad ? 'Try Again' : 'Check for Updates', cls: 'btn' + (fresh ? ' pri' : '') + (busy ? ' off' : ''), press: () => {if (!busy) (fresh || bad ? update : check)(A);}};
};
let begun = false;
KA.part('about', {
  init: () => ({at: '0.0.1', is: 'idle', p: 0, next: 'new', told: false, gone: false}),
  page, open,
  // Simulate: what a check finds
  menu: A => [['new', 'A New Version'], ['latest', 'Nothing New'], ['off', 'No Connection to GitHub'], ['bad', 'A Version That Cannot Be Verified']].map(([k, label]) => ({id: 'about.' + k, label, chk: me(A).next === k})),
  vals: A => {if (!begun && A._r.live) {begun = true; A.after('about.tell', 7500, () => tell(A));} return {gone: me(A).gone};},
  cmd: (A, id) => {
    if (id === 'checkUpdate') {open(A); check(A); return true;}
    const k = /^about\.(new|latest|off|bad)$/.exec(id); if (!k) return false;
    A.do.unnotify('about'); put(A, {next: k[1], at: '0.0.1', is: 'idle', told: false, gone: false}); if (found(me(A))) A.after('about.tell', 300, () => tell(A));
    return true;
  },
});
})();
