/* KEEL-LOCK:BEGIN v4 — the lock's behaviour (docs/LOCK-SPEC.md) for round 4: the lock group over the redacted window (part redact). Works with KA and without it.
   Phases of st.lock.phase: idle → checking (the sixth character, 320 ms) → ok (110 ms) → out (the unlock wave: root class is-opening, OUT_MS) → unlocked (core: A.do.unlock).
   Touch ID: idle → bio (760 ms) → ok → out. A design needs none of this: it only reads the values of vals() in its group fragment. */
const KLK = (() => {
  const DESIGN = 'chart';                                          // this copy's design key (round 5, Chart: r13/LOCK5.md)
  const kdf = () => (typeof KD !== 'undefined' && KD.fmt && KD.fmt.toZone ? KD.fmt : null);
  const clockNow = () => {
    const F = kdf(); if (!F) return { hh: '01', mm: '52', per: 'PM', hasPer: true, date: 'Friday, December 4', timeLabel: '01:52 PM' };
    const N = KD.NOW, z = F.toZone(N.day, N.minute), f24 = KD.getTime().format === '24', h = Math.floor(z.minute / 60);
    const hh = String(f24 ? h : h % 12 || 12).padStart(2, '0'), mm = String(z.minute % 60).padStart(2, '0'), per = f24 ? '' : h >= 12 ? 'PM' : 'AM';
    return { hh, mm, per, hasPer: !!per, date: F.dateTime(N.day, N.minute, { style: 'longDate' }), timeLabel: hh + ':' + mm + (per ? ' ' + per : '') };
  };
  const axisNow = () => {
    const F = kdf(), ny = !F || F.isNY(), xs = [], xt = []; let prev = null, wd = false;
    for (let m = -180; m <= 1065; m += 15) {
      const d = m < 0 ? -1 : 0, mm = m < 0 ? m + 1440 : m, loc = F ? F.toZone(d, mm) : { day: d, minute: mm };
      if (loc.minute % 120) continue;
      const x = Math.round((202.5 + m * 64 / 60) * 2) / 2; if (x < 20 || x > XR - 20) continue;
      xs.push(x); if (!ny && prev != null && loc.day > prev) wd = true; prev = loc.day;
      if (x < 36 || x > XR - 32 || Math.abs(x - XN) < 56) continue;
      const t = (wd ? F.wd(loc.day) + ' ' : '') + (F ? F.hmIn(d, mm, { axis: true }) : ((loc.minute / 60) % 12 || 12) + (loc.minute < 720 ? ' AM' : ' PM'));
      wd = false; const w = t.length <= 5 ? 60 : Math.ceil(t.length * 7.2 + 12);
      xt.push({ t, style: (w > 60 ? 'width:' + w + 'px;' : '') + 'left:' + (x - w / 2) + 'px;top:591px' });
    }
    return { gridD: xs.map(x => 'M' + x + ' 0V580').join('') + 'M0 579.5H1348M1348.5 0V580', xt };
  };
  // lockset: BIG is the built-in list (owner, 2026-12-21 07:46; the seven big US stocks since 2026-12-24): fixed, shipped with the app, by symbol, never removable. The user's own symbols follow it in the menu
  // (h.mine, the part locklist's st.locklist.mine); they are added and removed in Settings > Privacy and Security only (owner, 09:12). No market-value rule.
  const BIG = [['AAPL', 'Apple Inc'], ['AMZN', 'Amazon.com Inc'], ['GOOGL', 'Alphabet Inc Class A'], ['META', 'Meta Platforms Inc'], ['MSFT', 'Microsoft Corp'], ['NVDA', 'NVIDIA Corp'], ['TSLA', 'Tesla Inc']];
  // each stock's price scale (the visible bars' low and high), its last 15-minute bar and its price labels [price, y], from tmp/l6stock.py; the geometry of the drawn bars
  const SC = { AAPL: { lo: 218.28, hi: 224.71, o: 221.19, h: 221.37, l: 221.15, c: 221.26, lab: [[218,562.5],[219,484.5],[220,406.5],[221,328.5],[222,251.5],[223,173.5],[224,95.5],[225,17.5]] }, AMZN: { lo: 213.17, hi: 219.58, o: 218.38, h: 218.46, l: 217.57, c: 217.61, lab: [[213,553.5],[214,475.5],[215,397.5],[216,319.5],[217,241.5],[218,163.5],[219,85.5]] }, AVGO: { lo: 167.63, hi: 173.08, o: 171.86, h: 171.87, l: 171.39, c: 171.4, lab: [[168,506.5],[169,414.5],[170,323.5],[171,231.5],[172,139.5],[173,47.5]] }, GOOGL: { lo: 189.32, hi: 192.88, o: 192.22, h: 192.61, l: 192.15, c: 192.44, lab: [[189.5,515.5],[190.0,444.5],[190.5,374.5],[191.0,304.5],[191.5,234.5],[192.0,164.5],[192.5,93.5],[193.0,23.5]] }, META: { lo: 596.94, hi: 610.58, o: 602.73, h: 602.9, l: 602.17, c: 602.78, lab: [[598,501.5],[600,428.5],[602,355.5],[604,281.5],[606,208.5],[608,135.5],[610,61.5]] }, MSFT: { lo: 448.78, hi: 454.81, o: 450.07, h: 451.69, l: 450.07, c: 451.55, lab: [[449,522.5],[450,439.5],[451,356.5],[452,273.5],[453,190.5],[454,107.5],[455,24.5]] }, NVDA: { lo: 177.52, hi: 185.83, o: 185.04, h: 185.14, l: 184.3, c: 184.35, lab: [[178,511.5],[179,451.5],[180,391.5],[181,331.5],[182,270.5],[183,210.5],[184,150.5],[185,90.5],[186,30.5]] }, TSLA: { lo: 342.73, hi: 354.52, o: 346.45, h: 347.15, l: 346.23, c: 346.77, lab: [[344,486.5],[346,401.5],[348,317.5],[350,232.5],[352,147.5],[354,62.5]] }, TSM: { lo: 191.34, hi: 198.84, o: 196.72, h: 196.83, l: 196.6, c: 196.8, lab: [[191,563.5],[192,496.5],[193,429.5],[194,363.5],[195,296.5],[196,229.5],[197,163.5],[198,96.5],[199,29.5]] }, AMD: { lo: 137.58, hi: 142.36, o: 141.61, h: 141.65, l: 141.11, c: 141.12, lab: [[138,496.5],[139,391.5],[140,287.5],[141,182.5],[142,78.5]] }, ARM: { lo: 142.32, hi: 150.28, o: 148.4, h: 148.9, l: 148.21, c: 148.9, lab: [[142,560.5],[143,497.5],[144,434.5],[145,372.5],[146,309.5],[147,246.5],[148,183.5],[149,120.5],[150,58.5]] }, BAC: { lo: 46.45, hi: 47.32, o: 46.87, h: 46.94, l: 46.85, c: 46.92, lab: [[46.5,511.5],[46.6,454.5],[46.7,396.5],[46.8,339.5],[46.9,281.5],[47.0,224.5],[47.1,166.5],[47.2,109.5],[47.3,51.5]] }, 'BRK B': { lo: 477.05, hi: 484.98, o: 482.7, h: 483.15, l: 480.33, c: 481.3, lab: [[477,543.5],[478,480.5],[479,417.5],[480,354.5],[481,291.5],[482,228.5],[483,165.5],[484,102.5],[485,39.5]] }, COST: { lo: 980.65, hi: 998.12, o: 987.53, h: 988.61, l: 987.33, c: 988.4, lab: [[980,559.5],[982,501.5],[984,444.5],[986,387.5],[988,330.5],[990,272.5],[992,215.5],[994,158.5],[996,101.5],[998,43.5]] }, CRM: { lo: 339.72, hi: 347.7, o: 341, h: 341.39, l: 340.86, c: 341.1, lab: [[340,522.5],[341,460.5],[342,397.5],[343,334.5],[344,272.5],[345,209.5],[346,147.5],[347,84.5],[348,21.5]] }, DIA: { lo: 445.46, hi: 449.37, o: 447.8, h: 448.31, l: 447.79, c: 448.3, lab: [[445.5,535.5],[446.0,471.5],[446.5,407.5],[447.0,343.5],[447.5,279.5],[448.0,215.5],[448.5,151.5],[449.0,87.5],[449.5,23.5]] }, DIS: { lo: 112.33, hi: 114.66, o: 112.44, h: 112.84, l: 112.42, c: 112.84, lab: [[112.5,504.5],[113.0,396.5],[113.5,289.5],[114.0,182.5],[114.5,74.5]] }, INTC: { lo: 23.63, hi: 24.44, o: 24.25, h: 24.28, l: 24.17, c: 24.18, lab: [[23.6,559.5],[23.7,497.5],[23.8,435.5],[23.9,373.5],[24.0,312.5],[24.1,250.5],[24.2,188.5],[24.3,126.5],[24.4,65.5]] }, IWM: { lo: 233.71, hi: 237.86, o: 236.48, h: 236.61, l: 236.19, c: 236.2, lab: [[234.0,505.5],[234.5,445.5],[235.0,385.5],[235.5,324.5],[236.0,264.5],[236.5,204.5],[237.0,144.5],[237.5,83.5],[238.0,23.5]] }, JPM: { lo: 245.94, hi: 249.88, o: 248.92, h: 249, l: 248.61, c: 248.61, lab: [[246.0,532.5],[246.5,469.5],[247.0,405.5],[247.5,342.5],[248.0,279.5],[248.5,215.5],[249.0,152.5],[249.5,88.5],[250.0,25.5]] }, LLY: { lo: 910.89, hi: 929.0, o: 913.62, h: 915.01, l: 911.36, c: 912.4, lab: [[912.5,496.5],[915.0,427.5],[917.5,358.5],[920.0,288.5],[922.5,219.5],[925.0,150.5],[927.5,81.5]] }, MRVL: { lo: 91.47, hi: 97.35, o: 96.1, h: 96.15, l: 95.97, c: 96.14, lab: [[92,495.5],[93,410.5],[94,325.5],[95,240.5],[96,155.5],[97,70.5]] }, MU: { lo: 113.15, hi: 119.29, o: 118.51, h: 118.54, l: 118.31, c: 118.42, lab: [[113,552.5],[114,471.5],[115,389.5],[116,308.5],[117,226.5],[118,145.5],[119,64.5]] }, NFLX: { lo: 920.71, hi: 941, o: 929.77, h: 929.84, l: 927.46, c: 928.1, lab: [[920.0,557.5],[922.5,496.5],[925.0,434.5],[927.5,373.5],[930.0,311.5],[932.5,249.5],[935.0,188.5],[937.5,126.5],[940.0,65.5]] }, ORCL: { lo: 185.94, hi: 190.75, o: 188.52, h: 188.83, l: 188.44, c: 188.72, lab: [[186,534.5],[187,430.5],[188,326.5],[189,222.5],[190,118.5],[191,14.5]] }, PFE: { lo: 25.62, hi: 26.46, o: 25.68, h: 25.71, l: 25.67, c: 25.71, lab: [[25.6,552.5],[25.7,492.5],[25.8,433.5],[25.9,373.5],[26.0,314.5],[26.1,254.5],[26.2,195.5],[26.3,135.5],[26.4,76.5],[26.5,16.5]] }, PLD: { lo: 116.69, hi: 119.14, o: 117.43, h: 118.62, l: 117.41, c: 118.62, lab: [[117.0,477.5],[117.5,375.5],[118.0,273.5],[118.5,171.5],[119.0,69.5]] }, PLTR: { lo: 76.08, hi: 78.8, o: 78.52, h: 78.63, l: 78.52, c: 78.55, lab: [[76.0,555.5],[76.5,463.5],[77.0,371.5],[77.5,279.5],[78.0,187.5],[78.5,95.5]] }, QCOM: { lo: 167.76, hi: 172.39, o: 172.27, h: 172.39, l: 172.02, c: 172.35, lab: [[168,514.5],[169,406.5],[170,298.5],[171,190.5],[172,82.5]] }, QQQ: { lo: 529.38, hi: 538.39, o: 535.83, h: 536.14, l: 535.24, c: 535.33, lab: [[530,506.5],[532,395.5],[534,284.5],[536,173.5],[538,62.5]] }, SPY: { lo: 607.13, hi: 616.72, o: 613.83, h: 614.16, l: 613.28, c: 613.3, lab: [[608,495.5],[610,390.5],[612,286.5],[614,182.5],[616,78.5]] }, UBER: { lo: 71.07, hi: 73.1, o: 71.79, h: 71.81, l: 71.35, c: 71.36, lab: [[71.0,557.5],[71.25,496.5],[71.5,434.5],[71.75,373.5],[72.0,311.5],[72.25,249.5],[72.5,188.5],[72.75,126.5],[73.0,65.5]] }, V: { lo: 338.83, hi: 344.25, o: 341.77, h: 342.72, l: 341.06, c: 342.18, lab: [[339,524.5],[340,432.5],[341,340.5],[342,248.5],[343,155.5],[344,63.5]] }, WMT: { lo: 103.55, hi: 105.36, o: 104.59, h: 104.61, l: 104.26, c: 104.27, lab: [[103.5,554.5],[103.75,485.5],[104.0,416.5],[104.25,347.5],[104.5,278.5],[104.75,209.5],[105.0,139.5],[105.25,70.5]] }, XOM: { lo: 107.38, hi: 109.59, o: 108.17, h: 108.29, l: 108.11, c: 108.25, lab: [[107.5,513.5],[107.75,456.5],[108.0,400.5],[108.25,343.5],[108.5,287.5],[108.75,230.5],[109.0,173.5],[109.25,117.5],[109.5,60.5]] } };   // lockset: also every symbol the mock search can add (tmp/l6list/bars.json)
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
  // lockset: the menu's rows: the built-in ones, then the user's own symbols that have candles here (rows(h): [symbol, name]); a symbol that left the list shows NVDA
  const cid = (s) => String(s).replace(/ /g, '_');
  const nameOf = (s) => (typeof KLL !== 'undefined' && KLL.name ? KLL.name(s) : '') || s;
  const rows = (h) => BIG.concat((Array.isArray(h.mine) ? h.mine : []).filter((s) => SC[s] && !BIG.some((b) => b[0] === s)).map((s) => [s, nameOf(s)]));
  const symOf = (st, h) => (rows(h).some((b) => b[0] === st.sym) ? st.sym : 'NVDA');
  // lockset: keep a row in view in the menu (it scrolls when it is taller than its largest height)
  const seen = (h, s) => { if (h.after) h.after('menu-scroll', 0, () => { const el = typeof document !== 'undefined' && document.querySelector('[data-k="lock-pick-' + cid(s) + '"]'); if (el && el.scrollIntoView) el.scrollIntoView({ block: 'nearest' }); }); };
  const busy = (st) => st.phase !== 'idle';                         // the short Touch ID or PIN check, and the unlock: nothing changes then
  // pick(h): opens or closes the menu. Also during the wait after five wrong PINs: choosing a stock does not weaken the lockout.
  function pick(h) { const st = h.st; if (busy(st)) return; const s = symOf(st, h); h.put({ menu: !st.menu, hi: Math.max(0, rows(h).findIndex((b) => b[0] === s)) }); if (!st.menu) seen(h, s); }   // lockset: rows(h), the shown row in view
  function choose(h, i) { const L = rows(h); if (L[i] && !busy(h.st)) h.put({ sym: L[i][0], menu: false }); }   // lockset: rows(h)
  function touch(h) { const st = h.st; if (h.fresh && h.fresh()) return;   // the second half of a double click on Lock: the pointer stands on this button already
    if (busy(st) || st.wait > 0 || h.touchId === false) return; h.put({ phase: 'bio', note: '', pin: '', menu: false, foc: null }); h.after('step', 760, () => open(h)); }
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
      const L = rows(h), n = L.length, hi = typeof st.hi === 'number' ? st.hi : -1, go = (j) => { h.put({ hi: j }); seen(h, L[j][0]); };   // lockset: rows(h), in view
      if (k === 'Escape') h.put({ menu: false });
      else if (k === 'ArrowDown') go((hi + 1) % n);   // lockset: go()
      else if (k === 'ArrowUp') go(hi <= 0 ? n - 1 : hi - 1);
      else if (k === 'Enter' || k === ' ') { if (hi >= 0) choose(h, hi); }
      else if (!mod && /^[0-9]$/.test(k)) { h.put({ menu: false }); return cell(h, k); }
      else if (!mod && /^[a-z]$/i.test(k)) {
        const K = k.toUpperCase();
        for (let d = 1; d <= n; d++) { const j = (hi + d + n) % n; if (L[j][0][0] === K) { go(j); break; } }   // lockset: every row; only jumps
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
    const L = rows(h), sym = symOf(st, h), symName = (L.find((b) => b[0] === sym) || [])[1] || '', foc = st.menu ? null : st.foc;   // lockset: rows(h)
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
    const clk = clockNow(), ax = axisNow();
    return {
      on: true, design: DESIGN, phase: st.phase, chCls: 'ch lk-ch s-' + cid(sym) + (h.filled ? ' lk-filled' : ''), lc, gridD: ax.gridD, xt: ax.xt,   /* lockset: cid */
      sym, symName, pickCls: 'btn lgc lk-pick' + (st.menu ? ' open' : '') + (foc === 'pick' ? ' foc' : ''), pickLabel: 'Chart on the lock screen: ' + sym + ', ' + symName + '. Choose a stock',
      pick: () => { if (st.foc && st.foc !== 'pick') h.put({ foc: null }); pick(h); }, menuExp: st.menu ? 'true' : 'false',
      menuOn: !!st.menu, menuClose: () => h.put({ menu: false }),
      menu: L.map((b, i) => ({ k: 'lock-pick-' + cid(b[0]), sep: i === BIG.length, sym: b[0], name: b[1],   /* lockset: the built-in ones, a separator, the user's own */ checked: b[0] === sym ? 'true' : 'false', cls: 'mi' + (b[0] === sym ? ' chk' : '') + (i === st.hi ? ' on' : ''),
        enter: () => { if (st.hi !== i) h.put({ hi: i }); }, run: () => choose(h, i) })),
      forgotCls: 'link lk-forgot' + (foc === 'forgot' ? ' foc' : ''),
      cls: 'lk d-' + DESIGN + (st.phase === 'out' ? ' out' : '') + (waiting ? ' wait' : '') + (okay ? ' okay' : '') + (st.reset ? ' resetting' : ''),
      hh: clk.hh, mm: clk.mm, per: clk.per, hasPer: clk.hasPer, date: clk.date, timeLabel: clk.timeLabel,
      cells, cellsCls: 'lk-cells' + (st.bad ? ' bad' : '') + (waiting ? ' off' : ''),
      msg, msgCls: 'lk-msg' + (bad ? ' bad' : warn ? ' warn' : st.note ? ' note' : ''),
      showTouch: h.touchId !== false, touchLabel: st.phase === 'bio' ? 'Touch ID…' : 'Unlock with Touch ID',
      noTouch: h.touchId === false, touchCls: 'btn lgc lk-unl' + (st.phase === 'bio' ? ' busy' : '') + (waiting ? ' off' : '') + (foc === 'touch' ? ' foc' : ''),
      touch: () => touch(h),
      forgot: () => forgot(h),
      eat: (e) => { if (e && e.type === 'contextmenu') e.preventDefault(); if (e && e.stopPropagation) e.stopPropagation(); },
      reset: { open: !!st.reset, val: st.resetVal, onChange: (e) => h.put({ resetVal: e.target.value }), cancel: () => h.put({ reset: false, resetVal: '' }), go: () => { if (st.resetVal === 'RESET') h.put({ reset: false, resetVal: '', note: 'In the app, Keel would now restart as a fresh install.' }); }, goCls: 'btn lgc danger' + (st.resetVal === 'RESET' ? '' : ' off') },
    };
  }
  return { VERSION: 4, DESIGN, get CLOCK() { return clockNow(); }, OUT_MS, init, lockout, key, vals };
})();
// With the app kit: the part "lock". Core owns st.lock.on, A.do.lock() and A.do.unlock(); the root classes is-locked / is-opening follow st.lock (core.js, out.app).
if (typeof KA !== 'undefined' && KA && typeof KA.part === 'function') {
  const lkHost = (A) => ({ fresh: () => Date.now() - ((A.st.lock || {}).at || 0) < 600, st: A.st.lock || KLK.init(), put: (p) => A.put('lock', p), after: (k, ms, fn) => A.after('lock.' + k, ms, fn), done: () => A.do.unlock(), touchId: !(A.st.prefs && A.st.prefs.unlockWith === 'pin'), still: !!(A.st.prefs && A.st.prefs.motionOff), filled: !!(A.st.prefs && A.st.prefs.hollow === false), mine: A.st.locklist ? A.st.locklist.mine : null, /* lockset: the user's own symbols (part locklist) */ q: (s) => (typeof A.q === 'function' ? A.q(s) : null) });
  KA.part('lock', { init: KLK.init, vals: (A) => KLK.vals(lkHost(A)), key: (A, e) => KLK.key(lkHost(A), e) });
}
/* KEEL-LOCK:END */
