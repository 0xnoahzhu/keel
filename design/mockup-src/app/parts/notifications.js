/* Keel app kit, part "notifications": the bell, its popover (Notifications | Alerts), the reading page and a compact alerts list.
   Fragments bell, overlay (popover id notifications.pop), page, alerts. Slice st.notifications {tab, cat, open}. Prefix nt-.
   Selection kinds: 'notif' (a notification), 'alert' (a price alert), 'risk' (an alert derived from the positions). */
(() => {
const F = KD.fmt, KINDS = ['fill', 'order', 'reject', 'price', 'opt', 'conn', 'sys'], TRADE = {fill: 1, order: 1, reject: 1, price: 1, opt: 1};
const KW = {fill: 'Fills', order: 'Orders', reject: 'Rejected', price: 'Price Alerts', opt: 'Option Risk', conn: 'Connection', sys: 'Keel'};
const KW1 = {fill: 'Fill', order: 'Order', reject: 'Rejected', price: 'Price alert', opt: 'Option risk', conn: 'Connection', sys: 'Keel'};
const CATS = [['action', 'Needs Action'], ['all', 'All'], ['unread', 'Unread']].concat(KINDS.map(k => [k, KW[k]]));
const FILTERS = [['all', 'All'], ['unread', 'Unread'], ['trading', 'Trading'], ['connection', 'Connection']];
const GO = {ticketStop: 'Fix and Send Again…', chain: 'Open the Option Chain', filled: 'Show in Filled', orders: 'Show in Orders', chart: 'Show Chart', about: 'Show in Settings'};
const IBK = {fill: 1, order: 1, reject: 1, conn: 1, sys: 1};
const MIN = '−';
const dayGroup = d => (d === 0 ? 'Today' : d === -1 ? 'Yesterday' : d >= -4 ? 'This Week' : 'Earlier');
const when = n => {const z = F.toZone(n.day, n.minute), t = F.hmIn(n.day, n.minute); return n.day === 0 ? F.hmIn(0, n.minute, {refDay: 0}) : (n.day === -1 ? (z.day === -1 ? 'Yesterday ' : F.wd(z.day) + ' ') : F.dayShort(z.day) + ' ') + t;};
const isSel = (st, kind, id) => !!st.sel && st.sel.kind === kind && st.sel.id === id;
const act = n => !!n.needsAction && !n.handled;
const inCat = (n, c) => (c === 'action' ? act(n) : c === 'all' ? true : c === 'unread' ? !!n.unread : n.kind === c);
const inFilter = (n, f) => (f === 'unread' ? !!n.unread : f === 'trading' ? !!TRADE[n.kind] : f === 'connection' ? !TRADE[n.kind] : true);
const stop = e => {if (e && e.stopPropagation) e.stopPropagation();};
const conn = A => A.st.conn;
// delete with Undo; the selection moves to the next row of the list it was in
const drop = (A, id) => {
  const st = A.st, l = st.nav.page === 'notifications' ? KA.notifs(A).items.filter(n => inCat(n, st.notifications.cat)).slice().sort((a, b) => b.day - a.day || b.minute - a.minute) : [], i = l.findIndex(n => n.id === id), nx = i < 0 ? null : l[i + 1] || l[i - 1];
  const was = isSel(st, 'notif', id) || !st.sel;
  if (!A.do.dismissNotif(id)) return false;
  if (was && nx) A.do.select('notif', nx.id);
  return true;
};
// the primary action of a notification: {label, run, why}
const primary = (A, n) => {
  const c = conn(A);
  if (n.kind === 'conn' && n.id === c.nid && !c.up) return {label: 'Reconnect Now', run: () => A.do.reconnect()};
  const l = GO[n.go], go = () => {A.do.select('notif', n.id); A.do.openNotif(n.id);}, why = A.can.trade.ok ? '' : A.can.trade.why;
  const o = n.kind === 'reject' && act(n) && A.st.book.orders.find(x => x.status === 'Inactive' && x.sym === n.sym && n.body === 'IBKR: ' + x.reject + '.');
  if (o) return {label: 'Fix and Send Again…', why, run: () => {A.do.select('notif', n.id); A.do.markRead(n.id); A.do.ticket({sym: o.sym, side: o.side, type: o.type, qty: o.qty, entry: o.px, tif: o.tif, page: 'trade'});}, second: l, go};
  return l ? {label: n.go === 'chart' && n.sym ? 'Show ' + n.sym + ' Chart' : l, run: go, why: n.go === 'ticketStop' ? why : ''} : null;
};
const menu = (A, n) => e => {
  const p = primary(A, n);
  A.do.ctx(e, [].concat(p ? [{label: p.label, run: p.run, off: !!p.why, why: p.why}].concat(p.second ? [{label: p.second, run: p.go}] : []) : [],
    [{label: n.unread ? 'Mark as Read' : 'Mark as Unread', run: () => A.do.markRead(n.id, !!n.unread)}],
    act(n) ? [{label: 'I’ve Handled It', run: () => A.do.handled(n.id, true)}] : n.handled ? [{label: 'Mark as Not Handled', run: () => A.do.handled(n.id, false)}] : [],
    [{label: 'Replay This Moment', run: () => A.do.replay(n.day, n.minute)}, {label: 'Notification Settings…', run: () => A.do.settings('notifications')}, {sep: true},
      {label: 'Delete Notification', danger: true, run: () => drop(A, n.id)}]), {src: n.id});
};
// one row's words and handlers; pop = the popover's row (a click follows the link) or the page's (a click reads it)
const row = (A, n, pop) => {
  const st = A.st, sel = isSel(st, 'notif', n.id), a = act(n), z = F.toZone(n.day, n.minute);
  return {id: n.id, k: (pop ? 'ntp-' : 'nt-') + n.id, title: n.title, time: when(n), kind: KW1[n.kind], unread: !!n.unread, act: a,
    cls: 'nt-row' + (n.unread ? ' unread' : '') + (a ? ' act' : '') + (sel ? ' cur' : '') + (st.ui.ctx && st.ui.ctx.src === n.id ? ' ctx' : ''), glCls: 'nt-gl k-' + n.kind,
    tip: 'Replay ' + (F.isNY() && n.day === 0 ? 'today at ' : F.dayLabel(z.day) + ' at ') + F.hmIn(n.day, n.minute, {tz: true}),
    pick: pop ? () => {A.do.select('notif', n.id); A.do.openNotif(n.id); A.do.close('pop');} : () => {A.do.select('notif', n.id); A.do.markRead(n.id);},
    open: () => {const p = primary(A, n); if (p && !p.why) p.run();},
    replay: e => {stop(e); A.do.replay(n.day, n.minute);},
    dismiss: e => {stop(e); drop(A, n.id);},
    menu: menu(A, n)};
};
const groups = rows => {const out = []; rows.forEach(r => {const t = dayGroup(r.day); let g = out[out.length - 1]; if (!g || g.title !== t) out.push(g = {title: t, k: 'nt-g-' + t.replace(' ', ''), rows: []}); g.rows.push(r.vm);}); return out;};
// risk alerts derived from the book: short options near the money, an expiry within two weeks, a position above a quarter of net liquidation
const risks = A => A.memo('nt.risks', [KA.positions(A), KA.account(A), A.st.sel], () => {
  const out = [], acc = KA.account(A), nl = acc && acc.netLiq;
  KA.positions(A).forEach(p => {
    if (p.kind === 'OPT' && p.qty < 0) {
      const otm = p.right === 'P' ? (p.underlyingLast / p.strike - 1) * 100 : (p.strike / p.underlyingLast - 1) * 100;
      if (otm < 5) out.push({id: 'as-' + p.id, sym: p.sym, pos: p.id, chain: true, urgent: otm < 3, title: p.label + ' may be assigned',
        text: 'Short ' + Math.abs(p.qty) + ' · ' + F.n(Math.abs(otm), 1) + '% ' + (otm < 0 ? 'in' : 'out of') + ' the money · delta ' + F.n(p.delta, 2).replace('-', MIN)});
      if (p.dte != null && p.dte <= 14) out.push({id: 'ex-' + p.id, sym: p.sym, pos: p.id, chain: true, title: p.label + ' expires ' + (p.dte <= 5 ? 'this week' : 'in ' + p.dte + ' days'),
        text: 'Expiry ' + p.expiry + '. Close the position, roll it or let it expire.'});
    }
    if (nl && p.marketValue / nl > 0.25) out.push({id: 'cc-' + p.id, sym: p.sym, pos: p.id, title: p.label + ' is ' + F.n(p.marketValue / nl * 100, 0) + '% of net liquidation',
      text: 'Above a quarter of the account. A 10% move is ' + F.n(p.marketValue / 10, 0) + ' USD.'});
  });
  return out.map(r => ({...r, k: 'nt-' + r.id, cls: 'nt-arow' + (isSel(A.st, 'risk', r.id) ? ' cur' : ''),
    pick: () => A.do.select('risk', r.id),
    open: () => A.do.symbol(r.sym, {page: 'trade', view: r.chain ? 'options' : 'chart'}),
    menu: e => A.do.ctx(e, [{label: r.chain ? 'Open the Option Chain' : 'Show ' + r.sym + ' Chart', run: () => A.do.symbol(r.sym, {page: 'trade', view: r.chain ? 'options' : 'chart'})},
      {label: 'Show in Portfolio', run: () => {A.do.go('portfolio'); A.do.select('position', r.pos);}}])}));
});
// a row: the sentence, its note, its state and Repeat (r13/ALERTS2.md); st.notifications.alSym shows one symbol's alerts (the chart head's count opens it so)
const alertRows = A => A.memo('nt.alerts', [KA.alerts(A), A.st.sel, A.st.conn.up, A.st.ui.ctx, A.st.notifications.alSym, F.timeKey()], () => KA.alerts(A).filter(a => !A.st.notifications.alSym || a.sym === A.st.notifications.alSym).map(a => {
  const sel = isSel(A.st, 'alert', a.id);
  const q = A.q(a.sym);
  return {id: a.id, k: 'nt-al-' + a.id, sym: a.sym, delayed: !!q && q.dataType === 'delayed', what: a.text, note: a.note, hasNote: !!a.note,
    dist: (a.on || a.hit != null ? a.state : 'Paused') + ' \u00b7 ' + a.repeat + (a.on && a.hit == null && a.level ? ' \u00b7 ' + F.n(Math.abs(a.distancePct), 1) + '% away' : ''), on: a.on,
    edit: a.spec ? e => {stop(e); A.do.close('pop'); A.cmd('alert', {edit: a.id});} : null, hasEdit: !!a.spec,
    cls: 'nt-arow' + (sel ? ' cur' : '') + (a.on ? '' : ' paused') + (A.st.ui.ctx && A.st.ui.ctx.src === a.id ? ' ctx' : ''), swCls: 'sw' + (a.on ? ' on' : ''), swTip: a.on ? 'Pause this alert' : 'Turn this alert back on',
    pick: () => A.do.select('alert', a.id), open: () => A.do.symbol(a.sym, {page: 'trade', view: 'chart'}),
    toggle: e => {stop(e); A.do.toggleAlert(a.id);}, del: e => {stop(e); A.do.deleteAlert(a.id);},
    menu: e => A.do.ctx(e, [{label: 'Show ' + a.sym + ' Chart', run: () => A.do.symbol(a.sym, {page: 'trade', view: 'chart'})}, a.spec ? {label: 'Edit\u2026', run: () => {A.do.close('pop'); A.cmd('alert', {edit: a.id});}} : {label: 'Edit\u2026', off: true, why: 'Drag its tag on the chart to move it.'}, {label: 'Turned On', chk: a.on, run: () => A.do.toggleAlert(a.id)},
      {sep: true}, {label: 'Delete Alert', danger: true, run: () => A.do.deleteAlert(a.id)}], {src: a.id})};
}));
const alertsVals = A => {
  const al = alertRows(A), rk = risks(A), c = conn(A);
  return {rows: al, has: al.length > 0, none: !al.length, risks: rk, hasRisks: rk.length > 0, noRisks: !rk.length, note: KA.note(A, 'alerts'), foot: KD.ALERT_NOTE,
    frozen: !c.up, frozenText: !c.up ? 'Frozen since ' + c.lostAt + ': distances wait for the connection.' : '',
    countA: String(al.length), countR: String(rk.length), add: () => {const sy = A.st.notifications.alSym; A.do.close('pop'); A.cmd('alert', sy ? {sym: sy} : undefined);},
    symOn: !!A.st.notifications.alSym, symChip: (A.st.notifications.alSym || '') + ' only', allSyms: () => A.put('notifications', {alSym: null}),
    emptyText: A.st.notifications.alSym ? 'No alerts on ' + A.st.notifications.alSym + '.' : 'No alerts. Add one from a chart or with Add Alert.'};
};
// the reader of one notification
const timeline = (A, n) => {
  const c = conn(A), fx = (n.facts || []).reduce((o, f) => {o[f[0]] = f[1]; return o;}, {}), t = F.hmIn(n.day, n.minute, {refDay: n.day});
  if (n.kind === 'conn' && n.id === c.nid) return [{t: c.lostAt, text: 'IBKR link lost (1100): orders cannot be sent until it is back'}, {t: '', text: c.tries || c.up ? 'Keel tried to reconnect ' + c.tries + (c.tries === 1 ? ' time' : ' times') : 'Keel did not try: Reconnect automatically is off'}]
    .concat(c.up ? [{t: c.restoredAt, text: 'Connection restored (1102); data kept'}, {t: '', text: 'Caught up ' + (c.back ? c.back.bars + ' bars · ' + c.back.fills + ' fills arrived meanwhile' : 'nothing')}] : [{t: '', text: 'Still waiting for the connection'}]);
  if (n.kind === 'conn') return [{t: (fx.Lost || t).split(' · ')[0], text: 'IBKR link lost (1100): orders cannot be sent until it is back'}, {t: '', text: 'Keel tried again ' + (fx.Retries || 'several') + ' times'},
    {t: (fx.Restored || '').split(' · ')[0], text: 'Connection restored (1102); data kept'}, {t: '', text: 'Caught up ' + (fx.Backfilled || 'nothing') + ' arrived meanwhile'}];
  if (n.go === 'about') return [{t, text: n.title}];
  if (n.kind === 'sys') return [{t: fx.Restart || t, text: 'Daily restart'}, {t: fx.Reconnected || '', text: 'Keel reconnected by itself'}];
  if (n.kind === 'reject') return [{t, text: 'Sent to IBKR'}, {t, text: n.body}].concat(act(n) ? [{t: 'Now', text: 'Not sent again yet'}] : n.handled ? [{t: '', text: 'Marked as handled'}] : []);
  if (n.kind === 'fill') return [{t: '', text: 'Order working at IBKR'}, {t, text: n.title}];
  if (n.kind === 'price') return [{t: '', text: 'Alert set; Keel watches it while it is open'}, {t: (fx.Triggered || t).split(' at ')[0], text: n.title}];
  if (n.kind === 'opt') return [{t, text: 'Keel checked the position against TSLA ' + (fx.Underlying || '').replace('TSLA ', '')}];
  return [{t, text: n.title}];
};
const reader = (A, n, w) => {
  if (!n) return {on: false, off: true};
  const fCls = v => 'nt-fv' + (/^[+\-\u2212$€¥£]?\d[\d,.\s%×–\-]*$/.test(String(v || '').trim()) ? ' num' : '');
  const p = primary(A, n), a = act(n), facts = (n.facts || []).map((f, i) => ({k: 'nt-f' + i, label: f[0], value: f[1], cls: fCls(f[1])})), z = F.toZone(n.day, n.minute);
  if (IBK[n.kind] && n.go !== 'about') facts.push({k: 'nt-fib', label: 'Time reported by IBKR', value: F.hmIn(n.day, n.minute, {tz: true}) + ' · ' + (F.isNY() && n.day === 0 ? 'today' : F.dayLabel(z.day)), cls: 'nt-fv'});
  let chart = null;
  if (n.kind === 'price' && n.sym) {
    const m = /(\d+\.\d\d)/.exec(n.title), px = m ? +m[1] : null, cw = Math.max(200, Math.round(w)), sp = px && KC.spark(KD.spark(n.sym, 60, n.day), cw, 96, {base: px, pad: 6});
    if (sp) chart = {w: cw, view: '0 0 ' + cw + ' 96', line: sp.line, alert: 'M0 ' + sp.baseY + 'H' + cw, label: n.sym + ' that day · alert at ' + F.n(px, 2), ly: String(Math.max(12, sp.baseY - 4)), dot: sp};
  }
  return {on: true, id: n.id, title: n.title, what: n.lead || n.body, todo: n.todo, hasTodo: !!n.todo, kind: KW1[n.kind], glCls: 'nt-gl k-' + n.kind, act: a,
    when: F.isNY() && n.day === 0 ? 'Today, ' + F.hmIn(n.day, n.minute, {tz: true}) : F.dateTime(n.day, n.minute, {tz: true}), quote: n.body, hasQuote: !!n.body && n.body !== (n.lead || n.body),
    hasPrimary: !!p, primary: p ? p.label : '', run: p ? p.run : null, why: p ? p.why : '', primaryCls: 'btn pri' + (p && p.why ? ' off' : ''), hasSecond: !!(p && p.second), second: p && p.second, go: p && p.go,
    handled: () => A.do.handled(n.id, true), wasHandled: !!n.handled, unhandle: () => A.do.handled(n.id, false),
    readLabel: n.unread ? 'Mark as Read' : 'Mark as Unread', read: () => A.do.markRead(n.id, !!n.unread),
    del: () => drop(A, n.id), replay: () => A.do.replay(n.day, n.minute),
    facts, steps: timeline(A, n).map((s, i, all) => ({k: 'nt-s' + i, t: s.t || '', text: s.text, cls: 'nt-step' + (i === all.length - 1 ? ' last' : '')})),
    hasChart: !!chart, chart: chart || {}};
};
const pageVals = (A, o) => {
  const st = A.st, me = st.notifications, items = KA.notifs(A).items, box = o.box || {w: 900, h: 796}, narrow = box.w < 900, cat = me.cat;
  const v = A.memo('nt.page', [items, cat, st.sel, st.ui.ctx, conn(A), narrow, F.timeKey()], () => {
    const list = items.filter(n => inCat(n, cat)).slice().sort((a, b) => b.day - a.day || b.minute - a.minute);
    const cats = CATS.map(([id, label]) => {const c = items.filter(n => inCat(n, id)).length; return {id, label, k: 'nt-cat-' + id, count: c ? String(c) : '', cls: 'nt-cat' + (id === cat ? ' cur' : '') + (id === 'action' && c ? ' act' : ''), pick: () => A.put('notifications', {cat: id})};});
    const sel = st.sel && st.sel.kind === 'notif' ? list.find(n => n.id === st.sel.id) : null, cur = sel || list[0] || null;
    const vms = list.map(n => {const r = row(A, n, false); if (!sel && cur === n) r.cls += ' cur'; return {day: n.day, vm: r};});
    const catLabel = CATS.find(c => c[0] === cat)[1];
    return {list, cur, cats, groups: groups(vms), catLabel, count: list.length + (list.length === 1 ? ' notification' : ' notifications'),
      has: list.length > 0, none: !list.length, emptyText: cat === 'action' ? 'Nothing needs your attention. Rejected orders and options at risk of assignment appear here.' : cat === 'unread' ? 'Everything is read.' : 'No notifications of this kind in the last 90 days.',
      emptyBtn: cat === 'all' ? '' : 'Show All', hasEmptyBtn: cat !== 'all',
      catMenu: e => A.do.ctx(e, cats.map(c => ({label: c.label + (c.count ? ' (' + c.count + ')' : ''), chk: c.id === cat, run: c.pick})))};
  });
  const rw = narrow ? box.w - 300 : box.w - 540, rp = st.replay;
  return {...v, narrow, wide: !narrow, cls: 'nt-page' + (narrow ? ' narrow' : ''), rd: A.memo('nt.rd', [v.cur, conn(A), rw, F.timeKey()], () => reader(A, v.cur, rw - 34)), note: KA.note(A, 'notifs'),
    unread: KA.notifs(A).unread > 0, markAll: () => A.do.markRead('all'), markWhy: KA.notifs(A).unread ? (narrow ? 'Mark All Read' : '') : 'Everything is read.', markCls: 'btn sm' + (narrow ? ' icon' : '') + (KA.notifs(A).unread ? '' : ' off'),
    showAll: () => A.put('notifications', {cat: 'all'}), replaying: !!rp.on, replayText: rp.on ? 'Replaying ' + F.dateTime(rp.minute < 0 ? rp.day - 1 : rp.day, rp.minute < 0 ? rp.minute + 1440 : rp.minute, {tz: true}) + ': notifications up to that moment.' : ''};
};
const popNotifs = (A, f) => KA.notifs(A).items.filter(n => inFilter(n, f)).slice().sort((a, b) => b.day - a.day || b.minute - a.minute);
const popVals = A => {
  const st = A.st, me = st.notifications, items = KA.notifs(A).items, f = st.notifs.filter || 'all', isN = me.tab !== 'alerts';
  const v = A.memo('nt.pop', [items, f, st.sel, st.ui.ctx, F.timeKey()], () => {
    const list = popNotifs(A, f);
    return {groups: groups(list.map(n => ({day: n.day, vm: row(A, n, true)}))), has: list.length > 0, none: !list.length,
      emptyText: f === 'unread' ? 'Everything is read.' : 'Nothing here yet. Fills, rejected orders, price alerts and connection changes appear here.',
      chips: FILTERS.map(([id, label]) => ({label, k: 'nt-f-' + id, cls: 'seg-i' + (id === f ? ' on' : ''), pick: () => A.put('notifs', {filter: id})}))};
  });
  const n = KA.notifs(A);
  return {on: true, ...KA.place(A, {w: 441, h: 520}, {side: 'bottom', align: 'end', gap: 8}), ...v, isN, isA: !isN,
    tabN: 'tab' + (isN ? ' on' : ''), tabA: 'tab' + (isN ? '' : ' on'), toN: () => A.put('notifications', {tab: 'notifs'}), toA: () => A.put('notifications', {tab: 'alerts'}),
    markAll: () => A.do.markRead('all'), markCls: 'btn plain mini' + (n.unread ? '' : ' off'), markWhy: n.unread ? '' : 'Everything is read.',
    gear: () => A.do.settings('notifications'), all: () => {A.do.close('pop'); A.do.go('notifications');}, note: KA.note(A, 'notifs'), alerts: alertsVals(A)};
};
const bellVals = A => {
  const n = KA.notifs(A), urg = n.urgent || n.items.some(x => act(x) && x.unread);
  return {icon: A.st.notifications.quiet ? 'k-bell-slash' : 'k-bell', count: n.unread ? String(n.unread) : '', has: n.unread > 0 || urg, urgent: urg, badgeCls: 'tb-badge nt-bd' + (urg ? ' urg' : ''),
    cls: 'tb-btn' + (st0(A) ? ' on' : ''), tip: 'Show notifications' + (n.unread ? ' (' + n.unread + ' unread' + (urg ? ', one needs action' : '') + ')' : ''),
    label: 'Notifications' + (n.unread ? ', ' + n.unread + ' unread' : ''), open: e => {A.put('notifications', {alSym: null}); A.do.pop('notifications.pop', e);}};
};
const st0 = A => !!A.st.ui.pop && A.st.ui.pop.id === 'notifications.pop';
// the list the keys walk: the popover's while it is open, else the page's while it is shown
const walk = (A, d) => {
  const st = A.st, o = KA.vals(A, {notifications: true}).notifications, list = st0(A) ? [].concat(...o.pop.groups.map(g => g.rows)) : [].concat(...o.page.groups.map(g => g.rows));
  if (!list.length) return false;
  const i = list.findIndex(r => isSel(st, 'notif', r.id)), j = i < 0 ? (st0(A) || !o.page.cur ? 0 : list.findIndex(r => r.id === o.page.cur.id)) : i;
  const k = i < 0 && !st0(A) && d > 0 && j >= 0 ? j + 1 : Math.max(0, Math.min(list.length - 1, j + (i < 0 && st0(A) ? 0 : d)));
  A.do.select('notif', list[Math.min(k, list.length - 1)].id);
  return true;
};
// rows shown in the bell for {tab, filter, alSym} (defaults to current bell state)
const bellRows = (A, o) => {
  const st = A.st, me = st.notifications, tab = (o && o.tab) || me.tab, f = (o && o.filter) || st.notifs.filter || 'all';
  if (tab === 'alerts') {
    const sym = o && 'alSym' in o ? o.alSym : me.alSym;
    return KA.alerts(A).filter(a => !sym || a.sym === sym).map(a => ({kind: 'alert', id: a.id, k: 'nt-al-' + a.id}))
      .concat(risks(A).map(r => ({kind: 'risk', id: r.id, pos: r.pos, k: r.k})));
  }
  return popNotifs(A, f).map(n => ({kind: 'notif', id: n.id, k: 'ntp-' + n.id}));
};
KA.part('notifications', {
  init: () => ({tab: 'notifs', cat: 'action', alSym: null, quiet: false}), // quiet: Do Not Disturb, here only Simulate turns it on
  cmd: (A, id) => id === 'quiet' && (A.put('notifications', {quiet: !A.st.notifications.quiet}), true),
  vals: (A, opts) => {
    const o = opts && typeof opts === 'object' ? opts : {};
    return {bell: bellVals(A), pop: st0(A) ? popVals(A) : {on: false}, page: o.page === false ? {} : pageVals(A, o.page && typeof o.page === 'object' ? o.page : {}), alerts: alertsVals(A)};
  },
  key: (A, e) => {
    const st = A.st, onPage = st.nav.page === 'notifications', pop = st0(A);
    if (KU.typing(e) || e.metaKey || e.ctrlKey || e.altKey || st.ui.sheet || st.ui.aux || st.ui.ctx || st.ui.menu) return false;
    if (!pop && !onPage) return false;
    if (st.sel && st.sel.kind !== 'notif' && !pop) return false;
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') return walk(A, e.key === 'ArrowDown' ? 1 : -1);
    const o = KA.vals(A, {notifications: true}).notifications, id = st.sel && st.sel.kind === 'notif' ? st.sel.id : pop ? null : o.page.cur && o.page.cur.id, n = id && st.notifs.items.find(x => x.id === id);
    if (!n) return false;
    if (e.key === 'Enter') {const p = primary(A, n); if (pop) {A.do.openNotif(n.id); A.do.close('pop');} else if (p && !p.why) p.run(); return true;}
    if (e.key === 'u' || e.key === 'U') return A.do.markRead(n.id, !!n.unread) || true;
    if (e.key === 'Delete' || e.key === 'Backspace') return drop(A, n.id) || true;
    return false;
  },
});
KA.parts.notifications.bellRows = bellRows;
KA.parts.notifications.risks = risks;
})();
