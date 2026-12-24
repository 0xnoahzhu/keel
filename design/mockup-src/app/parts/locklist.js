/* lockset (new part, 2026-12-21): part "locklist", the lock screen's stock list, one module for the two places that use it (r13/LOCK-SYMBOLS.md).
   The owner (12-21 07:46): a fixed list that cannot be deleted, plus symbols the user adds; (09:12) adding and removing go in Settings.
   - The lock screen menu (part lock, lock.js) only CHOOSES: it reads KLL.name() and the user's symbols (st.locklist.mine) through its host.
   - Settings > Privacy and Security (part settings) draws the group Lock Screen Stocks from KLL.block(A) and the add popover from KLL.popVals(A);
     its key hook asks KLL.key(A, e) first. The markup is this part's fragments "group" and "pop" (locklist.html), included by settings.html.
   Slice st.locklist: mine (the user's own symbols, in the order added, at most MAX), sel (the selected row in Settings), focus (the list has the keyboard),
   q (the popover's field), sq (the text the mock IB search has answered), hi (the highlighted result), shown (the group was scrolled into view once).
   Keel stores the list on this Mac; IB is asked only to find a symbol (reqMatchingSymbols) and, on the lock screen, for its bars (reqHistoricalData). Prefix ll-. */
const KLL = (() => {
  // the built-in list: the seven big US stocks (owner, 2026-12-24), ships with the app, by symbol, never removable. [symbol, name, primary exchange]
  const BUILT = [['AAPL', 'Apple Inc', 'NASDAQ'], ['AMZN', 'Amazon.com Inc', 'NASDAQ'], ['GOOGL', 'Alphabet Inc Class A', 'NASDAQ'], ['META', 'Meta Platforms Inc', 'NASDAQ'],
    ['MSFT', 'Microsoft Corp', 'NASDAQ'], ['NVDA', 'NVIDIA Corp', 'NASDAQ'], ['TSLA', 'Tesla Inc', 'NASDAQ']];
  // the mock symbol search: what IB's reqMatchingSymbols could answer, US stocks and ETFs only: [symbol, name, primary exchange, kind]. No network call.
  // The same catalogue and the same candles as the first list board (tmp/l6list/bars.json); the lock parts draw the candles of every one of them.
  const CAT = [['AMD', 'Advanced Micro Devices', 'NASDAQ', 'STK'], ['ARM', 'Arm Holdings ADR', 'NASDAQ', 'STK'], ['AVGO', 'Broadcom Inc', 'NASDAQ', 'STK'], ['BAC', 'Bank of America Corp', 'NYSE', 'STK'], ['BRK B', 'Berkshire Hathaway Inc Class B', 'NYSE', 'STK'],
    ['COST', 'Costco Wholesale Corp', 'NASDAQ', 'STK'], ['CRM', 'Salesforce Inc', 'NYSE', 'STK'], ['DIA', 'SPDR Dow Jones Industrial ETF', 'ARCA', 'ETF'], ['DIS', 'Walt Disney Co', 'NYSE', 'STK'],
    ['INTC', 'Intel Corp', 'NASDAQ', 'STK'], ['IWM', 'iShares Russell 2000 ETF', 'ARCA', 'ETF'], ['JPM', 'JPMorgan Chase & Co', 'NYSE', 'STK'], ['LLY', 'Eli Lilly & Co', 'NYSE', 'STK'],
    ['MRVL', 'Marvell Technology', 'NASDAQ', 'STK'], ['MU', 'Micron Technology', 'NASDAQ', 'STK'], ['NFLX', 'Netflix Inc', 'NASDAQ', 'STK'], ['ORCL', 'Oracle Corp', 'NYSE', 'STK'],
    ['PFE', 'Pfizer Inc', 'NYSE', 'STK'], ['PLD', 'Prologis Inc', 'NYSE', 'STK'], ['PLTR', 'Palantir Technologies', 'NASDAQ', 'STK'], ['QCOM', 'Qualcomm Inc', 'NASDAQ', 'STK'],
    ['QQQ', 'Invesco QQQ Trust', 'NASDAQ', 'ETF'], ['SPY', 'SPDR S&P 500 ETF Trust', 'ARCA', 'ETF'], ['TSM', 'Taiwan Semiconductor ADR', 'NYSE', 'STK'], ['UBER', 'Uber Technologies', 'NYSE', 'STK'], ['V', 'Visa Inc Class A', 'NYSE', 'STK'],
    ['WMT', 'Walmart Inc', 'NASDAQ', 'STK'], ['XOM', 'Exxon Mobil Corp', 'NYSE', 'STK']];
  const MAX = 20, MINE0 = ['AMD', 'SPY'], ROWS = 16, SEARCH_MS = 400, POP_W = 360, RH = 28, VIS = 10;
  const ALL = BUILT.concat(CAT), NAME = {}, EXCH = {};
  ALL.forEach((r) => { NAME[r[0]] = r[1]; EXCH[r[0]] = r[2]; });
  const name = (s) => NAME[s] || '', exch = (s) => EXCH[s] || '';
  const isBuilt = (s) => BUILT.some((b) => b[0] === s);
  const cid = (s) => String(s).replace(/ /g, '_');                       // a class- and key-safe id: BRK B -> BRK_B
  const init = () => ({ mine: MINE0.slice(), sel: null, focus: false, q: '', sq: '', hi: null, shown: false, to: 'lock' });
  const S = (A) => ({ ...init(), ...(A.st.locklist || {}) });
  const mineOf = (A) => (Array.isArray(S(A).mine) ? S(A).mine : MINE0);
  const inList = (A, s) => isBuilt(s) || mineOf(A).includes(s);
  // the text as a symbol search takes it: upper case, one space; BRK.B, BRK-B and BRK/B are written BRK B, as IB writes the symbol
  const norm = (q) => String(q || '').trim().toUpperCase().replace(/[./-]/g, ' ').replace(/\s+/g, ' ');
  // search(q): the start of a ticker; from two letters on also the start of a word of the company name. Exact ticker first, then tickers, then names; at most ROWS.
  function search(q, more) {
    if (!q) return [];
    const byT = [], byN = [];
    for (const r of (more || []).concat(ALL)) {
      const s = r[0];
      if (s.startsWith(q)) byT.push(s);
      else if (q.length >= 2 && (' ' + r[1].toUpperCase().replace(/[.,&]/g, ' ')).includes(' ' + q)) byN.push(s);
    }
    const ab = (a, b) => (a === q ? -1 : b === q ? 1 : a < b ? -1 : a > b ? 1 : 0);
    return byT.sort(ab).concat(byN.sort(ab)).slice(0, ROWS);
  }
  const online = (A) => !!(A.st.conn && A.st.conn.up);
  // The same popover adds to the market strip (the owner, 2026-12-24: the field there offered nothing to choose from). st.locklist.to says whose it is.
  const IND = [['SPX', 'S&P 500 Index', 'Index', 'IND'], ['NDX', 'Nasdaq 100 Index', 'Index', 'IND'], ['RUT', 'Russell 2000 Index', 'Index', 'IND'], ['VIX', 'Cboe Volatility Index', 'Index', 'IND']];
  IND.forEach((r) => { NAME[r[0]] = r[1]; });
  const KIND = {}; ALL.concat(IND).forEach((r) => { KIND[r[0]] = r[3] === 'IND' ? 'Index' : r[3] === 'ETF' ? 'ETF' : ''; });
  const STRIP = 8, onStrip = (A) => String(A.st.prefs.stripSyms).split(/[\s,]+/).filter(Boolean), forStrip = (A) => S(A).to === 'strip';
  const holds = (A, s) => (forStrip(A) ? onStrip(A).includes(s) : inList(A, s));
  const isFull = (A) => (forStrip(A) ? onStrip(A).length >= STRIP : mineOf(A).length >= MAX);
  // before anything is typed: what people put there, first the usual ones, then what they hold
  const suggest = (A) => {
    const held = (A.st.positions || []).map((p) => p.sym).filter((s) => NAME[s]);
    const first = forStrip(A) ? ['SPX', 'NDX', 'RUT', 'VIX', 'SPY', 'QQQ', 'IWM', 'DIA'] : [];
    return first.concat(held, forStrip(A) ? [] : ['SPY', 'QQQ', 'AMD', 'AVGO', 'TSM', 'NFLX']).filter((s, i, a) => a.indexOf(s) === i && !holds(A, s) && (!forStrip(A) || (typeof KD !== 'undefined' && KD.SY[s]))).slice(0, 8);
  };
  const popOpen = (A) => { const p = A.st.ui.pop; return !!p && p.id === 'locklist.add'; };
  // reveal(A, k, focusList, below): after the next render, scroll the element with data-k k into view (nearest); with below set, also what is under
  // the list down to the group's footer (after an add: the plus and minus bar for the next one, and the line when the list is full); then the list gets the keyboard
  const reveal = (A, k, focusList, below) => A.after('locklist.reveal', 0, () => {
    if (typeof document === 'undefined') return;
    const el = document.querySelector('[data-k="' + k + '"]'), b = below && document.querySelector('[data-k="ll-foot"]');
    if (el && el.scrollIntoView) el.scrollIntoView({ block: 'nearest' });
    if (b && b.scrollIntoView) b.scrollIntoView({ block: 'nearest' });
    if (focusList) { const l = document.querySelector('[data-k="ll-list"]'); if (l && l.focus) l.focus({ preventScroll: true }); }
  });
  // the lock screen shows NVDA when the symbol it shows leaves the list (owner's rule as the lead wrote it)
  const unshow = (A, s) => { if (A.st.lock && A.st.lock.sym === s) A.put('lock', { sym: 'NVDA' }); };
  // drop(A, s): take an own symbol out without a note (the undo of an add)
  function drop(A, s) { const m = mineOf(A); if (!m.includes(s)) return; const st = S(A); A.put('locklist', { mine: m.filter((x) => x !== s), sel: st.sel === s ? null : st.sel }); unshow(A, s); }
  // put back(A, s, i): the undo of a remove, at its old place, selected and in view
  function putBack(A, s, i) {
    const m = mineOf(A); if (m.includes(s) || isBuilt(s) || m.length >= MAX) return;
    const n = m.slice(); n.splice(Math.max(0, Math.min(i, n.length)), 0, s);
    A.put('locklist', { mine: n, sel: s }); reveal(A, 'll-row-' + cid(s), true);
  }
  // add(A, s): from the popover. Then the popover closes and the new row is selected and in view. The note in the Settings window offers Undo (Command-Z).
  function add(A, s) {
    const m = mineOf(A);
    if (!s || holds(A, s) || isFull(A) || !online(A)) return false;
    if (forStrip(A)) { // the popover stays for the next one, until the strip is full
      A.do.pref('stripSyms', onStrip(A).concat([s]).join(' '));
      A.put('locklist', { q: '', sq: '', hi: null });
      if (isFull(A)) A.do.close('pop');
      return true;
    }
    A.put('locklist', { mine: m.concat([s]), sel: s, q: '', sq: '', hi: null });
    A.do.close('pop');
    A.do.note({ where: 'settings', text: s + ' added to Lock Screen Stocks.', undo: { label: 'Add Symbol', run: () => drop(A, s) } });
    reveal(A, 'll-row-' + cid(s), true, true);
    return true;
  }
  // remove(A): the selected row, at once and without a question; the selection moves to the row that takes its place (else the one before)
  function remove(A) {
    const st = S(A), m = mineOf(A), s = st.sel, i = m.indexOf(s);
    if (i < 0) return false;
    const n = m.filter((x) => x !== s), next = n[i] || n[i - 1] || null;
    A.put('locklist', { mine: n, sel: next });
    unshow(A, s);
    A.do.note({ where: 'settings', text: s + ' removed from Lock Screen Stocks.', undo: { label: 'Remove Symbol', run: () => putBack(A, s, i) } });
    if (next) reveal(A, 'll-row-' + cid(next), true);
    return true;
  }
  const select = (A, s) => { if (S(A).sel !== s) A.put('locklist', { sel: s }); };
  // the popover's results: [{s, inList}], the answered search only (while typing it says Searching…)
  function results(A) {
    const st = S(A), q = norm(st.q);
    if (!q) return suggest(A).map((s) => ({ s, inList: false }));
    if (q !== st.sq) return [];
    return search(q, forStrip(A) ? IND : []).filter((s) => !forStrip(A) || typeof KD === 'undefined' || KD.SY[s]).map((s) => ({ s, inList: holds(A, s) }));
  }
  const hiOf = (A, R) => { const st = S(A), ok = R.filter((r) => !r.inList); return ok.some((r) => r.s === st.hi) ? st.hi : ok.length && norm(st.q) ? ok[0].s : null; }; // of the suggestions none is chosen before an arrow key or the pointer
  // typed(A, v): the field's text; the mock IB search answers after SEARCH_MS (IB's own answer takes a moment too)
  function typed(A, v) {
    const q = norm(v);
    A.put('locklist', { q: v, hi: null });
    if (!q) { A.after('locklist.search', 0, null); A.put('locklist', { sq: '' }); return; }
    if (q === S(A).sq) { A.after('locklist.search', 0, null); return; }
    A.after('locklist.search', SEARCH_MS, () => A.put('locklist', { sq: q }));
  }
  function openPop(A, e, to) {
    if (!online(A) || (to === 'strip' ? onStrip(A).length >= STRIP : mineOf(A).length >= MAX)) return;
    const was = popOpen(A);
    if (!was) { A.after('locklist.search', 0, null); A.put('locklist', { q: '', sq: '', hi: null, to: to || 'lock' }); }
    A.do.pop('locklist.add', e);
    // the field has the keyboard as soon as the popover is drawn (as the Command-K panel's field)
    if (!was) A.after('locklist.focus', 30, () => { const el = typeof document !== 'undefined' && document.querySelector('[data-k="ll-q"]'); if (el && el.focus) el.focus(); });
  }
  // block(A): the group of Settings > Privacy and Security (rendered by fragment "group" as the block b)
  function block(A) {
    const st = S(A), m = mineOf(A), up = online(A), full = m.length >= MAX, sel = m.includes(st.sel) ? st.sel : null;
    const x = A.st.ui.aux, arg = (x && x.arg) || {};
    // the board opens on this group: scrolled into view once, after the first render (no state is written while rendering)
    if (arg.focus === 'locklist' && !st.shown) A.after('locklist.shown', 0, () => {
      if (S(A).shown) return; A.put('locklist', { shown: true });
      const el = typeof document !== 'undefined' && document.querySelector('[data-k="ll-foot"]'); if (el && el.scrollIntoView) el.scrollIntoView({ block: 'nearest' });
    });
    const addOff = !up || full;
    return {
      isLockList: true, k: 'll-box', title: 'Lock Screen Stocks',
      built: BUILT.map((b) => b[0]).join(', '), builtTip: BUILT.map((b) => b[0] + ' ' + b[1]).join(' · '),
      rows: m.map((s) => ({ k: 'll-row-' + cid(s), sym: s, name: name(s), ex: exch(s), sel: s === sel ? 'true' : 'false',
        cls: 'll-row' + (s === sel ? (st.focus ? ' on' : ' cur') : ''), pick: () => select(A, s) })),
      empty: !m.length, listCls: 'll-list' + (st.focus ? ' foc' : ''), actId: sel ? 'll-row-' + cid(sel) : '',
      onFocus: () => { if (!st.focus) A.put('locklist', { focus: true }); }, onBlur: () => A.put('locklist', { focus: false }), onKey: (e) => eat(e, listKey(A, e)),
      count: m.length + ' of ' + MAX, countLabel: m.length + ' of ' + MAX + ' symbols added',
      addCls: 'btn sm icon ll-b' + (addOff ? ' off' : '') + (popOpen(A) ? ' act' : ''), addDis: addOff ? 'true' : 'false',
      addWhy: 'Add a symbol', // the reason the plus is off is the line under the list; a tooltip that repeats it covered that line (verifier, 12-21)
      add: (e) => openPop(A, e), addKey: (e) => eat(e, press(e, () => openPop(A, e))),
      rmCls: 'btn sm icon ll-b' + (sel ? '' : ' off'), rmDis: sel ? 'false' : 'true', rmWhy: sel ? 'Remove ' + sel : 'Select a symbol to remove it.', rm: () => remove(A), rmKey: (e) => eat(e, press(e, () => remove(A))),
      full, offline: !up, line: !up ? 'Connect to IB Gateway to add a symbol.' : 'The list is full. Remove a symbol to add another.', hasLine: !up || full,
      foot: 'The lock screen can show any of these. Built-in stocks cannot be removed.',
    };
  }
  // popVals(A): the add popover, anchored at the plus button (fragment "pop", drawn by settings.html's overlay over the Settings window)
  function popVals(A) {
    const x = A.st.ui.aux;
    if (!popOpen(A) || !x || x.id !== 'settings') return { on: false };
    const st = S(A), q = norm(st.q), R = results(A), hi = hiOf(A, R), searching = !!q && q !== st.sq;
    const strip = forStrip(A), hasHead = !q && R.length > 0, n = Math.max(1, Math.min(VIS, R.length)), h = 10 + 28 + 8 + (hasHead ? 22 : 0) + n * RH + 10;
    return {
      on: true, ...KA.place(A, { w: POP_W, h }, { side: 'bottom', align: 'start' }), q: st.q, type: (e) => typed(A, e.target.value), onKey: (e) => eat(e, popKey(A, e)),
      rows: R.map((r) => ({ k: 'll-r-' + cid(r.s), id: 'll-r-' + cid(r.s), sym: r.s, name: name(r.s), ex: r.inList ? (strip ? 'On the strip' : 'In the list') : KIND[r.s] || exch(r.s), dis: r.inList ? 'true' : 'false',
        cls: 'row ll-r' + (r.s === hi ? ' on' : '') + (r.inList ? ' ll-in' : ''), tip: r.inList ? r.s + (strip ? ' is on the strip already.' : ' is in the list already.') : '',
        pick: () => { if (!r.inList) add(A, r.s); }, over: () => { if (!r.inList && st.hi !== r.s) A.put('locklist', { hi: r.s }); } })),
      actId: hi ? 'll-r-' + cid(hi) : '', keep: (e) => { if (e && e.preventDefault) e.preventDefault(); }, /* a press on the results leaves the keyboard in the field (verifier, 12-21) */ listStyle: 'max-height: ' + VIS * RH + 'px',
      title: strip ? 'Add a symbol to the market strip' : 'Add a symbol to Lock Screen Stocks', hasHead, hint: !q && !R.length, searching, none: !!q && !searching && !R.length, noneText: (strip ? 'No US stock, ETF or index matches \u201c' : 'No US stock or ETF matches \u201c') + String(st.q).trim() + '\u201d',
    };
  }
  // The keys go to the element that has the keyboard first (onKeyDown on the field, the list and the two buttons) and stop there when used:
  // the app's own key router would otherwise give Up, Down and Return to the page behind the Settings window.
  const eat = (e, used) => { if (used) { if (e.preventDefault) e.preventDefault(); if (e.stopPropagation) e.stopPropagation(); } return used; };
  // popKey(A, e): the popover's field: Up and Down move the highlight over the results one can add, Return adds the highlighted one
  function popKey(A, e) {
    const k = e.key;
    if (!popOpen(A) || e.metaKey || e.ctrlKey || e.altKey) return false;
    // Esc closes the popover only (Settings stays) and gives the keyboard back to the plus that opened it, as a macOS popover does (verifier, 12-21)
    if (k === 'Escape') { A.do.close('pop'); A.after('locklist.focus', 30, () => { const b = typeof document !== 'undefined' && document.querySelector(forStrip(A) ? '[data-k="sg-add"]' : '[data-k="ll-add"]'); if (b && b.focus) b.focus({ preventScroll: true }); }); return true; }
    // the field is the popover's only control: Tab and Shift-Tab keep the keyboard in it (verifier, 12-21)
    if (k === 'Tab') return true;
    const all = results(A), R = all.filter((r) => !r.inList), i = R.findIndex((r) => r.s === hiOf(A, all));
    if (k === 'ArrowDown' || k === 'ArrowUp') {
      if (R.length) { const j = i < 0 ? 0 : Math.max(0, Math.min(R.length - 1, i + (k === 'ArrowDown' ? 1 : -1))); A.put('locklist', { hi: R[j].s }); reveal(A, 'll-r-' + cid(R[j].s), false); }
      return true;
    }
    if (k === 'Enter') { if (i >= 0) add(A, R[i].s); return true; }
    return false;
  }
  // listKey(A, e): the list: Up and Down move the selection (and keep it in view), Delete or Forward Delete removes the selected row
  function listKey(A, e) {
    const k = e.key;
    if (e.metaKey || e.ctrlKey || e.altKey) return false;
    const m = mineOf(A), i = m.indexOf(S(A).sel);
    if (k === 'ArrowDown' || k === 'ArrowUp') {
      if (m.length) { const j = i < 0 ? (k === 'ArrowDown' ? 0 : m.length - 1) : Math.max(0, Math.min(m.length - 1, i + (k === 'ArrowDown' ? 1 : -1))); select(A, m[j]); reveal(A, 'll-row-' + cid(m[j]), false); }
      return true;
    }
    if (k === 'Backspace' || k === 'Delete') { remove(A); return true; }
    return false;
  }
  // a button with the keyboard: Return or Space press it
  const press = (e, run) => (e.key === 'Enter' || e.key === ' ') && !e.metaKey && !e.ctrlKey && !e.altKey ? (run(), true) : false;
  return { BUILT, CAT, MAX, MINE0, name, exch, isBuilt, cid, norm, search, init, block, popVals, STRIP, onStrip, open: openPop, isOpen: popOpen, press, eat };
})();
if (typeof KA !== 'undefined' && KA && typeof KA.part === 'function') KA.part('locklist', { init: KLL.init });
