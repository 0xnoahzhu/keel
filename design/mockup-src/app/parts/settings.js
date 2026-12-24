/* Keel app kit, part "settings": the Settings window (six panes), Keyboard Shortcuts and About Keel, drawn as aux windows
   (ids settings, settings.shortcuts, settings.about). Fragment overlay. Slice st.settings {q, add, drag, cf} (drag: the strip chip being dragged; cf: the strip chip that has the Tab stop). Prefix sg- (st- belongs to the strip).
   Every control writes one preference through A.do.pref at once and leaves a note with Undo in the area 'settings'. */
(() => {
const F = KD.fmt, DEF = KG.settingsDefaults(), B = KD.BUDGET;
const PANES = [['general', 'General'], ['trading', 'Trading'], ['notifications', 'Notifications'], ['privacy', 'Privacy and Security'], ['connection', 'Connection'], ['budget', 'Data Budget']];
const PANE_OF = {data: 'budget', advanced: 'connection'};
// the preferences Keel adds to KG's model, with their defaults
const OWN = {orderWords: 'long', unlockWith: 'touch', lockAfter: '15', lockSound: true, nHide: true, nOrders: true, nOpt: true, nMargin: true, macMargin: true, sndMargin: true,
  market: 'gateway', macFill: true, macOrder: false, macReject: true, macPrice: true, macOpt: true, macConn: true, macSys: false, sndFill: true, sndOrder: false, sndReject: true, sndPrice: true, sndOpt: true, sndConn: true, sndSys: false};
const KINDS = [['fill', 'Fills', 'nFills', 'Fill'], ['order', 'Orders placed or changed', 'nOrders', 'Order'], ['reject', 'Rejected orders', 'nRejects', 'Reject'], ['price', 'Price alerts', 'nAlerts', 'Price'],
  ['opt', 'Option risk', 'nOpt', 'Opt'], ['conn', 'Connection', 'nConnection', 'Conn'], ['sys', 'Keel and IB Gateway notices', 'nBulletins', 'Sys'], ['margin', 'IB margin warnings (IB\u2019s text shown as received)', 'nMargin', 'Margin']];
const CONN = ['market', 'host', 'port', 'clientId'];
const val = (A, k) => (A.st.prefs[k] === undefined ? OWN[k] : A.st.prefs[k]);
const words = (k, v) => (typeof v === 'boolean' ? (v ? 'on' : 'off') : String(v));
// set(A, key, value, label): change one preference at once; the note offers Undo (core's undo entry for KG's keys, a note undo for Keel's own)
const set = (A, k, v, label, shown) => {
  const old = val(A, k);
  if (old === v || !A.do.pref(k, v)) return false;
  if (CONN.includes(k)) return true; // these count at the next start and the pane says so itself: no note that pushes the fields down while one types
  const text = (label || k) + ': ' + (shown || words(k, v)) + '.';
  if (Object.prototype.hasOwnProperty.call(DEF, k)) {const u = A.st.undo.last; if (u) A.do.note({where: 'settings', text, undo: {label: 'Setting Change', run: () => A.do.undo(u.id)}});}
  else A.do.note({where: 'settings', text, undo: {label: 'Setting Change', run: () => A.do.pref(k, old)}});
  return true;
};
const opt = (o, v) => (o.find(x => x[0] === v) || o[0])[1];
// a form row: kind seg | popup | switch | field | info | btn | text | meter
const R = (A, k, label, kind, x) => {
  x = x || {}; if (kind === 'field' && x.ro) kind = 'info';
  const v = k ? val(A, k) : null, o = x.options || [], fixed = !!(x.ro || x.locked);
  const r = {id: k || label, k: 'sg-' + (k || label.replace(/\W+/g, '')), label, help: x.help || '', hasHelp: !!x.help, isSeg: kind === 'seg', isPopup: kind === 'popup', isSwitch: kind === 'switch', isField: kind === 'field',
    isInfo: kind === 'info', isBtn: kind === 'btn', isText: kind === 'text', isMeter: kind === 'meter', isLogin: kind === 'login', isPlain: !/^(text|meter|login)$/.test(kind), ro: !!x.ro, tip: x.tip || '', fw: 'width: ' + (x.w || 150) + 'px'};
  if (kind === 'seg') r.opts = o.map(p => ({label: p[1], k: r.k + '-' + p[0], cls: 'seg-i' + (v === p[0] ? ' on' : ''), pick: () => set(A, k, p[0], label, p[1])}));
  if (kind === 'popup') {r.text = opt(o, v); r.open = e => A.do.ctx(e, o.map(p => ({label: p[1], chk: v === p[0], run: () => set(A, k, p[0], label, p[1])})));}
  if (kind === 'switch') {r.cls = 'sw' + (v ? ' on' : '') + (fixed ? ' off' : ''); r.toggle = () => {if (!fixed) set(A, k, !v, label);}; r.why = x.tip || (fixed ? 'Read from IB Gateway: change it there.' : '');}
  if (kind === 'field') {r.text = x.text != null ? x.text : String(v); r.cls = 'field sm' + (x.num ? ' num' : '') + (fixed ? ' off' : ''); r.type = e => {if (!fixed) set(A, k, e.target.value, label);};}
  if (kind === 'info') r.text = x.text != null ? x.text : String(v);
  if (kind === 'btn') {r.btn = x.btn; r.run = x.run; r.btnCls = 'btn sm' + (x.off ? ' off' : ''); r.why = x.why || ''; r.text = x.text || ''; r.hasText = !!x.text;}
  if (kind === 'login') Object.assign(r, x.line);
  if (kind === 'meter') {r.pct = Math.min(100, Math.round(v / x.max * 100)); r.barCls = 'lvl' + (r.pct >= 90 ? ' crit' : r.pct >= 70 ? ' warn' : ''); r.bar = 'width: ' + r.pct + '%';}
  return r;
};
const G = (title, rows, x) => ({isGroup: true, title, rows: rows.filter(Boolean), k: 'sg-g-' + title.replace(/\W+/g, ''), cls: 'gbox' + (x && x.focus ? ' sg-focus' : '')});
// the strip's symbol chips: drag to reorder (one put per drop), the context menu, and the keyboard (Left/Right focus, Command-Left/Right move, Delete removes).
// Geometry is measured at the press; the order is laid out again as flex-wrap does it (gap 6) and every box gets the offset from where it stands now.
const GAP = 6, LIFT = 1.06, OUT = 48; // OUT: board px outside the group beyond which a release puts the chip back
const moved = (a, from, to) => {const b = a.slice(); b.splice(to, 0, b.splice(from, 1)[0]); return b;};
const chipFocus = (A, root, s) => A.after('sg.chip', 30, () => {const el = root && root.querySelector('[data-k="sg-chip-' + s + '"]'); if (el && el.focus) el.focus({preventScroll: true});});
const chipPress = (A, e, from, put) => {
  if (e.button > 0 || (e.target && e.target.closest && e.target.closest('.sg-x'))) return;
  const chip = e.currentTarget, row = chip.parentNode, box = row.closest('.sg-chipbox'), root = chip.closest('[data-root]');
  const k = row.getBoundingClientRect().width / row.offsetWidth || 1, rr = row.getBoundingClientRect(), kids = [...row.children], n = kids.filter(x => x.classList.contains('sg-chip')).length;
  const it = kids.map(el => {const r = el.getBoundingClientRect(); return {w: r.width / k, h: r.height / k, y: (r.top - rr.top) / k};});
  const cs = getComputedStyle(row), padL = parseFloat(cs.paddingLeft) || 0, right = row.clientWidth - (parseFloat(cs.paddingRight) || 0), top = parseFloat(cs.paddingTop) || 0;
  const lineH = Math.max(...it.map(b => b.h));
  // lay(order) → {j: [x, y]} for every child index j, as flex-wrap with align-items center places them
  const lay = ord => {let x = padL, line = 0; const o = {}; ord.forEach(j => {const w = it[j].w; if (x > padL && x + w > right + 0.5) {x = padL; line++;} o[j] = [x, top + line * (lineH + GAP) + (lineH - it[j].h) / 2]; x += w + GAP;}); return o;};
  const ext = kids.map((x, j) => j).slice(n), ids = kids.map((x, j) => j).slice(0, n), base = lay(ids.concat(ext));
  const offs = to => {const ord = moved(ids, from, to).concat(ext), p = lay(ord); return {p, d: kids.map((x, j) => [Math.round(p[j][0] - base[j][0]), Math.round(p[j][1] - base[j][1])])};};
  A.drag(e, {threshold: 3, cursor: 'grabbing',
    move: m => {
      const b = box.getBoundingClientRect(), kx = b.width / box.offsetWidth || 1, cx = m.e.clientX, cy = m.e.clientY;
      const out = cx < b.left - OUT * kx || cx > b.right + OUT * kx || cy < b.top - OUT * kx || cy > b.bottom + OUT * kx;
      const at = [base[from][0] + m.dx, base[from][1] + m.dy];
      let to = from, best = Infinity;
      if (!out) for (let t = 0; t < n; t++) {const q = offs(t).p[from], dd = Math.hypot(at[0] - q[0], (at[1] - q[1]) * 1.5); if (dd < best) {best = dd; to = t;}}
      A.put('settings', {drag: {from, to, out, dx: Math.round(m.dx), dy: Math.round(m.dy), d: offs(to).d}});
    },
    end: r => {
      const d = A.st.settings.drag; A.put('settings', {drag: null});
      if (!r.moved || r.cancelled || !d || d.out || d.to === from) {if (r.moved) chipFocus(A, root, syms0(A)[from]); return;}
      const a = syms0(A), s = a[from]; put(moved(a, from, d.to)); chipFocus(A, root, s);
    }});
};
const syms0 = A => String(val(A, 'stripSyms')).split(/[\s,]+/).filter(Boolean);
const chipVals = (A, syms, me, put) => {
  const dg = me.drag, n = syms.length, cf = syms.includes(me.cf) ? me.cf : syms[0];
  const tr = j => (dg && dg.d && dg.d[j] && (dg.d[j][0] || dg.d[j][1]) ? 'transform: translate(' + dg.d[j][0] + 'px, ' + dg.d[j][1] + 'px)' : '');
  const go = (e, i, s) => {
    const k = e.key, row = e.currentTarget.parentNode, root = e.currentTarget.closest('[data-root]'), plain = !e.metaKey && !e.altKey && !e.ctrlKey && !e.shiftKey;
    const stop = () => {e.preventDefault(); e.stopPropagation();};
    if ((k === 'ArrowLeft' || k === 'ArrowRight') && (plain || (e.metaKey && !e.altKey && !e.ctrlKey && !e.shiftKey))) {
      stop(); const j = i + (k === 'ArrowLeft' ? -1 : 1); if (j < 0 || j >= n) return;
      if (plain) {const el = row.querySelector('[data-k="sg-chip-' + syms[j] + '"]'); if (el) el.focus();}
      else {put(moved(syms, i, j)); chipFocus(A, root, s);}
    } else if ((k === 'Backspace' || k === 'Delete') && plain) {
      stop(); const next = syms[i + 1] || syms[i - 1]; put(syms.filter(x => x !== s));
      if (next) chipFocus(A, root, next); else A.after('sg.chip', 30, () => {const f = root && root.querySelector('[data-k=sg-add]'); if (f) f.focus();});
    }
  };
  return {chipsCls: 'sg-chips' + (dg ? ' sg-drag' : ''), fieldStyle: 'width: 90px' + (dg ? '; ' + tr(n) : ''), addStyle: dg ? tr(n + 1) : '',
    chips: syms.map((s, i) => {
      const lift = dg && dg.from === i;
      return {label: s, k: 'sg-chip-' + s, tip: 'Remove ' + s + ' from the strip', xLabel: 'Remove ' + s,
        aria: s + ', ' + (i + 1) + ' of ' + n + '. Drag, or press Command-Left or Command-Right, to move it. Delete removes it.',
        tab: s === cf ? '0' : '-1', cls: 'chip sg-chip' + (lift ? ' sg-lift' + (dg.out ? ' sg-back' : '') : ''),
        style: lift ? 'transform: translate(' + dg.dx + 'px, ' + dg.dy + 'px) scale(' + LIFT + ')' : tr(i),
        press: e => chipPress(A, e, i, put), key: e => go(e, i, s), focus: () => {if (A.st.settings.cf !== s) A.put('settings', {cf: s});},
        rm: () => put(syms.filter(x => x !== s))};
    })};
};
const general = (A, focus) => {
  const th = val(A, 'theme'), syms = String(val(A, 'stripSyms')).split(/[\s,]+/).filter(Boolean), me = A.st.settings;
  const put = a => set(A, 'stripSyms', a.join(' '), 'Market strip symbols');
  return [{isTheme: true, k: 'sg-theme', title: 'Appearance', opts: [['auto', 'Auto'], ['light', 'Light'], ['dark', 'Dark']].map(p => ({label: p[1], k: 'sg-theme-' + p[0], cls: 'sg-prev sg-p-' + p[0] + (th === p[0] ? ' on' : ''), pick: () => set(A, 'theme', p[0], 'Appearance', p[1])})),
    help: th === 'auto' ? 'Auto follows macOS.' : 'Keel stays ' + th + ' whatever macOS does.'},
  G('Startup', [R(A, 'launchPage', 'Open at launch', 'popup', {options: [['portfolio', 'Portfolio'], ['trade', 'Trade'], ['last', 'The last page']]})]),
  G('Language and Display', [R(A, 'language', 'Language', 'popup', {options: [['system', 'Follow macOS'], ['en', 'English'], ['zh', '\u7b80\u4f53\u4e2d\u6587']], help: 'A new language takes effect after restarting Keel.'}),
    R(A, 'candles', 'Candles', 'popup', {options: [['hollow', 'Hollow rising'], ['filled', 'All filled']]}), R(A, 'upDown', 'Rise and fall', 'seg', {options: [['greenUp', 'Green up'], ['redUp', 'Red up']]}),
    R(A, 'textSize', 'Text size', 'seg', {options: [['small', 'Small'], ['default', 'Default'], ['large', 'Large']]})]),
  G('Market Strip', [R(A, 'stripShow', 'Show the market strip', 'switch'), R(A, 'stripMini', 'Mini chart', 'switch', {help: 'Each symbol costs one IB history request when Keel starts, from the same budget as the charts.'})], {focus: focus === 'strip'}),
  {isStrip: true, k: 'sg-strip', cls: 'gbox sg-chipbox' + (focus === 'strip' ? ' sg-focus' : ''), ...chipVals(A, syms, me, put),
    count: syms.length + ' of 8',
    add: me.add, typeAdd: e => A.put('settings', {add: e.target.value.toUpperCase()}),
    addOk: () => {const s = me.add.trim(); if (s && KD.SY[s] && !syms.includes(s) && syms.length < 8) {put(syms.concat([s])); A.put('settings', {add: ''});}},
    addCls: 'btn sm' + (me.add && KD.SY[me.add.trim()] && !syms.includes(me.add.trim()) && syms.length < 8 ? '' : ' off'),
    addWhy: syms.length >= 8 ? 'The strip holds up to 8 symbols.' : !me.add ? 'Type a symbol first.' : !KD.SY[me.add.trim()] ? 'Keel does not know ' + me.add + '.' : syms.includes(me.add.trim()) ? 'It is on the strip already.' : ''},
  G('Another Mac', [R(A, null, 'Export for another Mac', 'btn', {btn: 'Export…', run: () => A.cmd('move.export'), help: 'One file with your lists, alerts, settings and imported trades.'}),
    R(A, null, 'Import from another Mac', 'btn', {btn: 'Import…', run: () => A.cmd('move.import'), help: 'Adds what is new. Nothing on this Mac gets lost.'})])];
};
const trading = A => [G('New Orders', [
  R(A, 'hours', 'Default trading hours', 'seg', {options: KD.TRADING_HOURS.filter(t => t.canDefault).map(t => [t.key, t.label]), help: 'For stocks and ETFs. 24/7 is chosen on each order and is never a default.'}),
  R(A, 'qtyMode', 'Quantity in', 'seg', {options: [['shares', 'Shares'], ['usd', 'Dollars'], ['risk', 'Risk']]}),
  R(A, 'riskAmount', 'Risk per trade (USD)', 'field', {num: true, w: 100, help: 'Used when the quantity is set by risk.'}),
  R(A, 'tif', 'Time in force', 'popup', {options: [['DAY', 'Day'], ['GTC', 'Good till cancelled']]}),
  R(A, 'orderWords', 'Order wording', 'seg', {options: [['long', 'Long'], ['short', 'Short']], help: val(A, 'orderWords') === 'short' ? 'Buy 100 NVDA LMT 184.30 DAY' : 'Buy 100 NVDA at 184.30 or better, good for the day'})]),
  G('Review', [R(A, 'review', 'Every order goes through the review sheet.', 'text', {help: 'This is how Keel works, not a setting.'}), R(A, 'arming', 'Confirm arms after', 'info')]),
  G('Stop and Target', [R(A, 'bracket', 'Attach a stop and a target to new orders', 'switch'), R(A, 'bracketStop', 'Stop distance', 'field', {w: 90, num: true}), R(A, 'bracketTarget', 'Target', 'field', {w: 90, num: true}),
    R(A, 'bracketStopType', 'Stop type', 'popup', {options: [['STP', 'Stop'], ['STP LMT', 'Stop limit']], help: 'Stop limit keeps working in extended hours.'})])];
const notifs = A => {
  const sw = (k, fixed, tip, label) => {const v = k === 'nConnection' ? true : !!val(A, k); return {k: 'sg-' + k, cls: 'sw' + (v ? ' on' : '') + (fixed ? ' off' : ''), tip: tip || '', toggle: () => {if (!fixed) set(A, k, !v, label);}};};
  const sys = !!val(A, 'nSystem');
  return [{isMatrix: true, k: 'sg-matrix', title: 'Notify Me About', rows: KINDS.map(([id, label, inK, suf]) => ({label, k: 'sg-m-' + id,
    keel: sw(inK, id === 'conn', id === 'conn' ? 'A lost connection is always shown in Keel.' : '', label + ' in Keel'),
    mac: sw('mac' + suf, !sys, sys ? '' : 'Turn on macOS notifications below first.', label + ' as macOS notifications'),
    snd: sw('snd' + suf, false, '', label + ' sound')}))},
  G('macOS', [R(A, 'nSystem', 'Send macOS notifications while Keel is in the background', 'switch'), R(A, 'nHide', 'Leave balances and positions out of macOS notifications', 'switch', {help: 'Others can read them on a locked or shared screen.'}), R(A, 'nKeep', 'Kept on this Mac', 'info')])];
};
const privacy = A => {
  return [G('Unlock', [R(A, 'unlockWith', 'Unlock with', 'seg', {options: [['touch', 'Touch ID or PIN'], ['pin', 'PIN only']]}),
    R(A, 'pin', 'PIN', 'btn', {text: 'Set · six characters', btn: 'Change PIN…', run: () => A.do.alert({title: 'Change the PIN?', text: 'Keel asks for the current PIN, then the new one twice. Letters, digits and symbols are allowed; the PIN cannot be recovered.', buttons: [{label: 'Cancel', role: 'cancel'}, {label: 'Change PIN…', role: 'default', run: () => A.do.note({where: 'settings', text: 'The PIN is kept by this prototype as it was.'})}]})}),
    R(A, 'lockAfter', 'Lock automatically', 'popup', {options: [['5', 'After 5 minutes'], ['15', 'After 15 minutes'], ['60', 'After 60 minutes'], ['never', 'Never']]}),
    R(A, 'lockSound', 'Lock sound', 'switch')]),
  ...(typeof KLL !== 'undefined' ? [KLL.block(A)] : []), // lockset: the group Lock Screen Stocks (part locklist), below the lock controls
  G('About the Lock', [R(A, null, 'Locking Keel does not stop trading through the logged-in IB Gateway.', 'text', {help: 'Orders at IBKR keep working and alerts keep running while Keel is locked.'})])];
};
const connection = A => {
  const c = A.st.conn, runs = A.st.signed === 'demo' ? 'demo' : 'gateway', next = val(A, 'market'), gate = next === 'gateway';
  // the place this run uses: what was typed since then counts when Keel opens again
  const place = () => ['host', 'port', 'clientId'].map(k => String(val(A, k))), used = A.st.login.used || ['host', 'port', 'clientId'].map(k => String(DEF[k])), waits = next !== runs || (gate && used.join() !== place().join());
  const quit = () => {A.do.close('aux'); A.put('login', {used: place(), said: null}); if (next !== runs) A.cmd(gate ? 'login.paper' : 'login.demo');};
  return [G('Market', [R(A, 'market', 'Keel works with', 'seg', {options: [['gateway', 'IB Gateway'], ['demo', 'Demo']]}), // no help here: the choice stays where it is when it changes
    !gate && R(A, null, 'Keel\u2019s own market with invented prices. Nothing is sent to IBKR.', 'info', {text: ' '}),
    gate && R(A, 'host', 'Host', 'field'), gate && R(A, 'port', 'Port', 'field', {num: true, w: 90, help: 'IB Gateway uses 4001 for live and 4002 for paper. The account number decides, not the port.'}),
    gate && R(A, 'clientId', 'Client ID', 'field', {num: true, w: 90, help: 'Keel sees the orders of other programs, but changes and cancels only those placed under its own number.'}),
    gate && R(A, 'autoReconnect', 'Reconnect automatically', 'switch'), // Keel's own (IB Gateway has no such setting); it counts at once
    waits ? R(A, null, 'Takes effect when Keel opens again.', 'btn', {btn: 'Quit Keel', run: quit, help: gate ? 'Live or paper follows the login of IB Gateway.' : ''}) : gate && R(A, 'signedIn', '', 'login', {line: KA.parts.login.line(A), help: ''})]),
  ...(runs === 'demo' || !gate ? [] : [G('Read from IB Gateway', [
    R(A, null, 'Server version', 'info', {text: '228', help: '24/7 orders need 228 or later.'}),
    R(A, null, 'Read-Only API', 'info', {text: c.viewOnly ? 'On' : 'Off', help: c.viewOnly ? 'View only: IB Gateway\u2019s Read-Only API is on. Orders and cancels are refused.' : 'Keel can send orders and cancels after your review.'}),
    R(A, null, 'Nightly restart', 'info', {text: '11:45 PM ET', help: 'Auto restart at 11:45 PM (from IB Gateway\u2019s Lock and Exit settings).'})]),
  G('Data permissions and farm states (from IB Gateway)', [R(A, null, 'US stocks and ETFs', 'info', {text: 'Streaming'}), R(A, null, 'US options (OPRA)', 'info', {text: 'Streaming'}),
    R(A, null, 'F, PFE', 'info', {text: 'Delayed 15\u201320 min', help: 'No subscription for their exchange: Keel marks them Delayed.'}),
    R(A, null, 'Data farms', 'info', {text: c.up ? 'Connected' : 'Broken (2103, 2105)', help: 'If this login is used elsewhere, Keel shows: Quotes paused: this IB login is active in another live session (10197).'})])])];
};
const budget = A => {
  const M = (k, label, max, help) => R(A, k, label, 'meter', {max, help});
  return [G('IB Budget', [M('bLines', 'Market data lines: ' + val(A, 'bLines') + ' of ' + B.lines + ' (shared with TWS)', B.lines, 'When they run out, Keel stops streaming what you cannot see. Chain rows stream only while visible.'),
    M('bDepth', 'Depth lines ' + val(A, 'bDepth') + ' of ' + B.depth, B.depth, 'Opening one more book closes the one you looked at least recently.'),
    M('bTicks', 'Time & sales · ' + val(A, 'bTicks') + ' of ' + B.ticks + ' streams max (shared with TWS)', B.ticks, 'A new stream replaces the oldest one you are not looking at.'),
    M('bScanners', 'Scanners ' + val(A, 'bScanners') + ' of ' + B.scanners, B.scanners, 'Keel pauses the scanners that are not on screen.'),
    M('bHistory', 'History requests in the last 10 minutes: ' + val(A, 'bHistory') + ' of ' + B.historyPer10Min, B.historyPer10Min, 'Past the limit IB answers slowly: Keel queues chart loads and says so on the chart.')]),
  G('Subscriptions', [R(A, 'depthSyms', 'Depth books held for', 'info'), R(A, 'delayedMark', 'Data without a subscription', 'info')]),
  // what Keel keeps: finished candles (they never change, so IB is asked once) and the log (a file a day, 30 days)
  G('On This Mac', [R(A, null, 'Finished candles', 'btn', {text: A.st.settings.noBars ? 'None' : '96 MB of 200 MB', btn: 'Clear', off: A.st.settings.noBars, why: A.st.settings.noBars ? 'There is nothing to clear.' : 'Keel asks IB for them again when a chart needs them.', run: () => {if (!A.st.settings.noBars) A.put('settings', {noBars: true});}}),
    R(A, null, 'Log', 'btn', {text: '38 MB, last 30 days', btn: 'Show in Finder', help: 'What Keel did, day by day. It stays on this Mac.', run: () => A.do.note({where: 'settings', text: 'Finder shows the folder with one file for each day.'})})])];
};
// a focused group (the strip's Edit button) comes first, so it is in view without scrolling
const order = (bl, f) => (f === 'strip' ? bl.filter(b => /strip|Strip/.test(b.k)).concat(bl.filter(b => !/strip|Strip/.test(b.k))) : bl);
const BUILD = {general, trading, notifications: notifs, privacy, connection, budget};
const setVals = A => {
  const x = A.st.ui.aux, arg = x.arg || {}, pane = PANE_OF[arg.pane] || (BUILD[arg.pane] ? arg.pane : 'general');
  // lockset: the memo also follows the lock screen list (st.locklist) and the popover (st.ui.pop); a block is not the list unless it says so (isLockList)
  return A.memo('sg.win', [A.st.prefs, pane, arg.focus, A.st.settings, A.st.conn, A.st.ui.note, A.st.locklist, A.st.ui.pop], () => ({on: true, title: PANES.find(p => p[0] === pane)[1], blocks: order(BUILD[pane](A, arg.focus), arg.focus).map(b => ({isGroup: false, isTheme: false, isStrip: false, isMatrix: false, isLockList: false, ...b})),
    panes: PANES.map(p => ({k: 'sg-pane-' + p[0], cls: 'side-row' + (p[0] === pane ? ' cur' : ''), pick: () => A.do.settings(p[0])})).reduce((o, p, i) => {o[PANES[i][0]] = p; return o;}, {}),
    close: () => A.do.close('aux'), note: KA.note(A, 'settings')}));
};
const keysVals = A => {
  const q = A.st.settings.q.trim().toLowerCase(), all = KG.SHORTCUTS(KA.menus(A));
  const groups = all.map(g => ({title: g.title, k: 'sg-kg-' + g.title.replace(/\W+/g, ''), rows: g.rows.filter(r => !q || r.does.toLowerCase().includes(q) || g.title.toLowerCase().includes(q)).map((r, i) => ({keys: r.keys, does: r.does, k: 'sg-kr' + i}))})).filter(g => g.rows.length);
  return {on: true, q: A.st.settings.q, type: e => A.put('settings', {q: e.target.value}), groups, none: !groups.length, close: () => A.do.close('aux')};
};
KA.part('settings', {
  init: () => ({q: '', add: '', drag: null, cf: '', noBars: false}),
  vals: A => {
    const x = A.st.ui.aux, id = x && x.id;
    return {win: id === 'settings' ? setVals(A) : {on: false}, keys: id === 'settings.shortcuts' ? keysVals(A) : {on: false},
      about: id === 'settings.about' ? {on: true, close: () => A.do.close('aux'), badge: KA.badge().text, gw: 'IB Gateway 10.53'} : {on: false},
      ll: id === 'settings' && typeof KLL !== 'undefined' ? KLL.popVals(A) : {on: false}}; // lockset: the add popover of Lock Screen Stocks
  },
  key: (A, e) => {
    const x = A.st.ui.aux;
    if (!x || x.id !== 'settings' || KU.typing(e) || e.metaKey || e.altKey || e.ctrlKey || (e.key !== 'ArrowUp' && e.key !== 'ArrowDown')) return false;
    const arg = x.arg || {}, cur = PANE_OF[arg.pane] || arg.pane || 'general', i = PANES.findIndex(p => p[0] === cur), j = Math.max(0, Math.min(PANES.length - 1, i + (e.key === 'ArrowDown' ? 1 : -1)));
    return j !== i ? A.do.settings(PANES[j][0]) : true;
  },
});
})();
