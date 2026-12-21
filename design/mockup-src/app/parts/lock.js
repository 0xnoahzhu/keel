/* KEEL-LOCK:BEGIN v4 — the lock's behaviour (docs/LOCK-SPEC.md) for round 4: the lock group over the redacted window (part redact). Works with KA and without it.
   Phases of st.lock.phase: idle → checking (the sixth character, 320 ms) → ok (110 ms) → out (the unlock wave: root class is-opening, OUT_MS) → unlocked (core: A.do.unlock).
   Touch ID: idle → bio (760 ms) → ok → out. A design needs none of this: it only reads the values of vals() in its group fragment. */
const KLK = (() => {
  const DESIGN = 'chart';                                          // this copy's design key (round 5, Chart: r13/LOCK5.md)
  // the mock clock (the same moment as KD.NOW: Fri Dec 4 2026, 1:52 PM ET); hours always two digits
  const CLOCK = { hh: '01', mm: '52', per: 'PM', date: 'Friday, December 4' };
  // round 6, Stock: the stocks the lock chart can show. In the app this list is IB's market scanner filtered by market value (above one trillion dollars); here it is fixed mock data.
  const BIG = [['AAPL', 'Apple Inc'], ['AMZN', 'Amazon.com Inc'], ['AVGO', 'Broadcom Inc'], ['GOOGL', 'Alphabet Inc Class A'], ['META', 'Meta Platforms Inc'], ['MSFT', 'Microsoft Corp'], ['NVDA', 'NVIDIA Corp'], ['TSLA', 'Tesla Inc'], ['TSM', 'Taiwan Semiconductor ADR']];
  // each stock's price scale (the visible bars' low and high), its last 15-minute bar and its price labels [price, y], from tmp/l6stock.py; the geometry of the drawn bars
  const SC = { AAPL: { lo: 218.28, hi: 224.71, o: 221.19, h: 221.37, l: 221.15, c: 221.26, lab: [[218,562.5],[219,484.5],[220,406.5],[221,328.5],[222,251.5],[223,173.5],[224,95.5],[225,17.5]] }, AMZN: { lo: 213.17, hi: 219.58, o: 218.38, h: 218.46, l: 217.57, c: 217.61, lab: [[213,553.5],[214,475.5],[215,397.5],[216,319.5],[217,241.5],[218,163.5],[219,85.5]] }, AVGO: { lo: 167.63, hi: 173.08, o: 171.86, h: 171.87, l: 171.39, c: 171.4, lab: [[168,506.5],[169,414.5],[170,323.5],[171,231.5],[172,139.5],[173,47.5]] }, GOOGL: { lo: 189.32, hi: 192.88, o: 192.22, h: 192.61, l: 192.15, c: 192.44, lab: [[189.5,515.5],[190.0,444.5],[190.5,374.5],[191.0,304.5],[191.5,234.5],[192.0,164.5],[192.5,93.5],[193.0,23.5]] }, META: { lo: 596.94, hi: 610.58, o: 602.73, h: 602.9, l: 602.17, c: 602.78, lab: [[598,501.5],[600,428.5],[602,355.5],[604,281.5],[606,208.5],[608,135.5],[610,61.5]] }, MSFT: { lo: 448.78, hi: 454.81, o: 450.07, h: 451.69, l: 450.07, c: 451.55, lab: [[449,522.5],[450,439.5],[451,356.5],[452,273.5],[453,190.5],[454,107.5],[455,24.5]] }, NVDA: { lo: 177.52, hi: 185.83, o: 185.04, h: 185.14, l: 184.3, c: 184.35, lab: [[178,511.5],[179,451.5],[180,391.5],[181,331.5],[182,270.5],[183,210.5],[184,150.5],[185,90.5],[186,30.5]] }, TSLA: { lo: 342.73, hi: 354.52, o: 346.45, h: 347.15, l: 346.23, c: 346.77, lab: [[344,486.5],[346,401.5],[348,317.5],[350,232.5],[352,147.5],[354,62.5]] }, TSM: { lo: 191.34, hi: 198.84, o: 196.72, h: 196.83, l: 196.6, c: 196.8, lab: [[191,563.5],[192,496.5],[193,429.5],[194,363.5],[195,296.5],[196,229.5],[197,163.5],[198,96.5],[199,29.5]] } };
  const YT = 40, YB = 540, XN = 1090, XR = 1348, BW = 8;
  const OUT_MS = 450;                                                // the unlock wave, at most (part redact times its bars inside it)
  const init = () => ({ on: false, pin: '', phase: 'idle', fails: 0, wait: 0, note: '', bad: false, caps: false, reset: false, resetVal: '', sym: 'NVDA', menu: false, hi: 0, foc: null });
  // lockout(fails): seconds to wait after that many wrong PINs in a row (5 → 30 s, doubling, at most 15 min)
  const lockout = (fails) => (fails >= 5 ? Math.min(900, 30 * Math.pow(2, fails - 5)) : 0);
  const mmss = (s) => Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
  const still = (h) => !!h.still || (typeof matchMedia === 'function' && matchMedia('(prefers-reduced-motion: reduce)').matches);
  let waitLeft = 0;
  const count = (h) => { waitLeft -= 1; h.put(waitLeft > 0 ? { wait: waitLeft } : { wait: 0, note: '', bad: false }); /* the wait ends: back to the prompt */ if (waitLeft > 0) h.after('wait', 1000, () => count(h)); };
  function wrong(h, fails) {
    const wait = lockout(fails);
    h.put({ phase: 'idle', pin: '', bad: true, fails, note: 'Incorrect PIN', wait });
    h.after('shake', 420, () => h.put({ bad: false }));
    if (wait) { waitLeft = wait; h.after('wait', 1000, () => count(h)); }
  }
  // open(h): the unlock. The six dots stay a beat, then the wave (is-opening) runs and core unlocks: the app is exactly where it was.
  function open(h) {
    const s = still(h);
    h.put({ phase: 'ok', note: '' });
    h.after('step', s ? 60 : 110, () => { h.put({ phase: 'out' }); h.after('step', s ? 0 : OUT_MS, () => { h.put({ phase: 'idle', pin: '', fails: 0, wait: 0, note: '', bad: false, caps: false, menu: false, foc: null }); h.done(); }); });
  }
  // round 6, Stock: the picker and the way in, shared by the pointer and the keys
  const symOf = (st) => (BIG.some((b) => b[0] === st.sym) ? st.sym : 'NVDA');
  const busy = (st) => st.phase !== 'idle';                         // the short Touch ID or PIN check, and the unlock: nothing changes then
  // pick(h): opens or closes the menu. Also during the wait after five wrong PINs: choosing a stock does not weaken the lockout.
  function pick(h) { const st = h.st; if (!busy(st)) h.put({ menu: !st.menu, hi: Math.max(0, BIG.findIndex((b) => b[0] === symOf(st))) }); }
  function choose(h, i) { if (BIG[i] && !busy(h.st)) h.put({ sym: BIG[i][0], menu: false }); }
  function touch(h) { const st = h.st; if (busy(st) || st.wait > 0 || h.touchId === false) return; h.put({ phase: 'bio', note: '', pin: '', menu: false, foc: null }); h.after('step', 760, () => open(h)); }
  function forgot(h) { if (!busy(h.st)) h.put({ reset: true, resetVal: '', menu: false }); }
  // the Tab order: the six places (no ring of their own: their cursor), the picker, Touch ID (not while it cannot be used), Forgot PIN?
  const ring = (h) => [null, 'pick'].concat(h.touchId !== false && !(h.st.wait > 0) ? ['touch'] : [], ['forgot']);
  // cell(h, k): a key for the six places. They take every character wherever the focus is; the sixth submits.
  function cell(h, k) {
    const st = h.st;
    if (busy(st) || st.wait > 0) return true;
    if (k === 'Backspace') { h.put({ pin: [...st.pin].slice(0, -1).join(''), note: '', bad: false, foc: null }); return true; }
    if (k === ' ') { h.put({ note: 'Spaces can’t be used', bad: false }); return true; }
    if ([...k].length !== 1) return true;
    const pin = st.pin + k, fails = st.fails;
    if ([...pin].length < 6) { h.put({ pin, note: '', bad: false, foc: null }); return true; }
    h.put({ pin, phase: 'checking', note: '', bad: false, foc: null });
    h.after('step', 320, () => (pin === '000000' ? wrong(h, fails + 1) : open(h)));   // in the mockup only 000000 is "wrong"
    return true;
  }
  // key(h, e): every key while locked. Caps Lock is read first; the open menu takes the arrows, Return, Space, Esc and letters (type-select);
  // a digit closes it and goes to the places; Tab and Shift-Tab move the focus ring; Space or Return press the focused control; shortcuts are swallowed.
  function key(h, e) {
    const st = h.st;
    if (!st.on) return false;
    if (st.reset) { if (e.key === 'Escape') { e.preventDefault(); h.put({ reset: false, resetVal: '' }); } return true; }   // the RESET field takes the typing
    e.preventDefault();
    const k = e.key, mod = e.metaKey || e.ctrlKey || e.altKey, caps = !!(e.getModifierState && e.getModifierState('CapsLock'));
    if (caps !== !!st.caps) h.put({ caps });
    if (st.menu) {
      const n = BIG.length, hi = typeof st.hi === 'number' ? st.hi : -1;
      if (k === 'Escape') h.put({ menu: false });
      else if (k === 'ArrowDown') h.put({ hi: (hi + 1) % n });
      else if (k === 'ArrowUp') h.put({ hi: hi <= 0 ? n - 1 : hi - 1 });
      else if (k === 'Enter' || k === ' ') { if (hi >= 0) choose(h, hi); }
      else if (!mod && /^[0-9]$/.test(k)) { h.put({ menu: false }); return cell(h, k); }
      else if (!mod && /^[a-z]$/i.test(k)) {
        const K = k.toUpperCase();
        for (let d = 1; d <= n; d++) { const j = (hi + d + n) % n; if (BIG[j][0][0] === K) { h.put({ hi: j }); break; } }
      }
      return true;
    }
    if (mod) return true;
    if (busy(st)) return true;
    if (k === 'Tab') { const r = ring(h), i = Math.max(0, r.indexOf(st.foc || null)); h.put({ foc: r[(i + (e.shiftKey ? r.length - 1 : 1)) % r.length] }); return true; }
    if (st.foc && (k === 'Enter' || k === ' ')) { if (st.foc === 'pick') pick(h); else if (st.foc === 'touch') touch(h); else forgot(h); return true; }
    if (k === 'Escape') { if (st.foc) h.put({ foc: null }); return true; }
    return cell(h, k);
  }
  // vals(h): the view-model of the overlay and group fragments. h = { st, put(patch), after(key, ms, fn), done(), touchId, still }
  function vals(h) {
    const st = h.st || init();
    if (!st.on) return { on: false, design: DESIGN, reset: { open: false } };
    const waiting = st.wait > 0, n = [...st.pin].length, idle = st.phase === 'idle', okay = st.phase === 'ok' || st.phase === 'out';
    const cells = Array.from({ length: 6 }, (_, i) => ({ cls: 'lk-cell' + (i < n ? ' on' : '') + (i === n && idle && !waiting && !st.menu && !st.foc ? ' cur' : '') }));
    // one message line, always there (nothing jumps): the wait, then the note (Incorrect PIN, Spaces…, Touch ID…), then Caps Lock, else the label
    const msg = waiting ? 'Too many attempts. Try again in ' + mmss(st.wait) : st.note || (st.caps ? 'Caps Lock is on' : 'Enter 6-character PIN');
    const bad = waiting || st.note === 'Incorrect PIN', warn = !bad && !st.note && st.caps;
    const sym = symOf(st), symName = (BIG.find((b) => b[0] === sym) || [])[1] || '', foc = st.menu ? null : st.foc;
    // the last candle, the tag, the dashed line: from the app's quote (A.q, what the watchlist shows); open, high and low from the bar, the close from the quote
    const s = SC[sym], qq = h.q ? h.q(sym) : null, c = qq && qq.last > 0 ? qq.last : s.c;
    const y = (p) => YB - ((p - s.lo) / (s.hi - s.lo)) * (YB - YT), r1 = (v) => Math.round(v * 10) / 10;
    let yt = y(Math.max(s.o, c)), yb = y(Math.min(s.o, c));
    if (yb - yt < 1) { yt = (yt + yb) / 2 - 0.5; yb = yt + 1; }
    yt = r1(yt); yb = Math.max(r1(yb), r1(yt + 1));
    const yh = r1(y(Math.max(s.h, c))), yw = r1(y(Math.min(s.l, c))), ud = c >= s.o ? ' u' : ' d', yl = Math.round(y(c)) + 0.5;
    const lc = {
      w: (yh < yt ? 'M' + XN + ' ' + yh + 'V' + yt : '') + (yw > yb ? 'M' + XN + ' ' + yb + 'V' + yw : ''), wCls: 'lk-w' + ud,
      k: 'M' + (XN - BW / 2) + ' ' + yt + 'h' + BW + 'V' + yb + 'h-' + BW + 'z', kCls: 'lk-k' + ud,
      line: 'M0 ' + yl + 'H' + XR, tag: c.toFixed(2), tagTop: Math.floor(yl - 10),
      labs: s.lab.filter((l) => Math.abs(l[1] - yl) >= 15).map((l) => ({ top: Math.floor(l[1] - 7), t: l[0].toFixed(2) })),
    };
    return {
      on: true, design: DESIGN, phase: st.phase, chCls: 'ch lk-ch s-' + sym + (h.filled ? ' lk-filled' : ''), lc,
      sym, symName, pickCls: 'btn lgc lk-pick' + (st.menu ? ' open' : '') + (foc === 'pick' ? ' foc' : ''), pickLabel: 'Chart on the lock screen: ' + sym + ', ' + symName + '. Choose a stock',
      pick: () => { if (st.foc && st.foc !== 'pick') h.put({ foc: null }); pick(h); }, menuExp: st.menu ? 'true' : 'false',
      menuOn: !!st.menu, menuClose: () => h.put({ menu: false }),
      menu: BIG.map((b, i) => ({ k: 'lock-pick-' + b[0], sym: b[0], name: b[1], checked: b[0] === sym ? 'true' : 'false', cls: 'mi' + (b[0] === sym ? ' chk' : '') + (i === st.hi ? ' on' : ''),
        enter: () => { if (st.hi !== i) h.put({ hi: i }); }, run: () => choose(h, i) })),
      forgotCls: 'link lk-forgot' + (foc === 'forgot' ? ' foc' : ''),
      cls: 'lk d-' + DESIGN + (st.phase === 'out' ? ' out' : '') + (waiting ? ' wait' : '') + (okay ? ' okay' : '') + (st.reset ? ' resetting' : ''),
      hh: CLOCK.hh, mm: CLOCK.mm, per: CLOCK.per, date: CLOCK.date, timeLabel: CLOCK.hh + ':' + CLOCK.mm + ' ' + CLOCK.per,
      cells, cellsCls: 'lk-cells' + (st.bad ? ' bad' : '') + (waiting ? ' off' : ''),
      msg, msgCls: 'lk-msg' + (bad ? ' bad' : warn ? ' warn' : st.note ? ' note' : ''),
      showTouch: h.touchId !== false, touchLabel: st.phase === 'bio' ? 'Touch ID…' : 'Unlock with Touch ID',
      touchCls: 'btn lgc lk-touch' + (st.phase === 'bio' ? ' busy' : '') + (waiting ? ' off' : '') + (foc === 'touch' ? ' foc' : ''),
      touch: () => touch(h),
      forgot: () => forgot(h),
      eat: (e) => { if (e && e.type === 'contextmenu') e.preventDefault(); if (e && e.stopPropagation) e.stopPropagation(); },
      reset: { open: !!st.reset, val: st.resetVal, onChange: (e) => h.put({ resetVal: e.target.value }), cancel: () => h.put({ reset: false, resetVal: '' }), go: () => { if (st.resetVal === 'RESET') h.put({ reset: false, resetVal: '', note: 'In the app, Keel would now restart as a fresh install.' }); }, goCls: 'btn lgc danger' + (st.resetVal === 'RESET' ? '' : ' off') },
    };
  }
  return { VERSION: 4, DESIGN, CLOCK, OUT_MS, init, lockout, key, vals };
})();
// With the app kit: the part "lock". Core owns st.lock.on, A.do.lock() and A.do.unlock(); the root classes is-locked / is-opening follow st.lock (core.js, out.app).
if (typeof KA !== 'undefined' && KA && typeof KA.part === 'function') {
  const lkHost = (A) => ({ st: A.st.lock || KLK.init(), put: (p) => A.put('lock', p), after: (k, ms, fn) => A.after('lock.' + k, ms, fn), done: () => A.do.unlock(), touchId: !(A.st.prefs && A.st.prefs.unlockWith === 'pin'), still: !!(A.st.prefs && A.st.prefs.motionOff), filled: !!(A.st.prefs && A.st.prefs.hollow === false), q: (s) => (typeof A.q === 'function' ? A.q(s) : null) });
  KA.part('lock', { init: KLK.init, vals: (A) => KLK.vals(lkHost(A)), key: (A, e) => KLK.key(lkHost(A), e) });
}
/* KEEL-LOCK:END */
