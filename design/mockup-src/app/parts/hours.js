/* KEEL-HOURS:BEGIN v1 — the order's "Trading hours" control (docs/HOURS-SPEC.md section 2). A widget: KHR.vals(host) is its view-model.
   host = { order, moment, set, wide, menuOpen, openMenu, closeMenu }
     order   what KD.hoursCheck takes: { sym, kind, type, tif, hours, bracket, iceberg, condition, goodAfter, working, server }
     moment  { day, minute } the clock (default: KD.NOW)
     set     (key) => … called when the user picks an allowed choice; leave it out for a read-only control
     wide    true when the large bar is at least about 800 px wide (session names inside the bar, every tick labelled)
   Nothing is ever switched here: a choice that does not combine is inert and says why. */
const KHR = (() => {
  const pct = (x) => Math.round(x * 100000) / 1000 + '%';
  // the name stands in its piece of the large bar when there is room for it: a piece without a name was taken for a fault (the owner, 2026-12-24, on a day that closes early)
  const SHORT = { pre: 'Pre', after: 'After' }, named = (g) => { const w = g.to - g.from, fits = (s) => w >= s.length * .01925 + .015; return fits(g.label) ? g.label : SHORT[g.key] && fits(SHORT[g.key]) ? SHORT[g.key] : ''; };
  const segs = (cov) => cov.map((g) => ({ key: g.key, name: named(g), l: pct(g.from), w: pct(g.to - g.from),
    cls: 'hr-sg' + (g.covered ? ' on' : '') + (g.key === 'closed' ? ' shut' : '') + (g.key === 'weekend' ? ' wk' : ''),
    tip: g.label + ', ' + g.startLabel + ' to ' + g.endLabel + ' ' + KD.fmt.tzName() + (g.key === 'closed' ? '' : g.covered ? '' : ' (not in this choice)') }));
  function vals(h) {
    h = h || {};
    const o = h.order || {}, m = h.moment || KD.NOW, nd = m.day, nm = m.minute;
    // the window's copy: KD.orderCheck, so the rows carry the menu types' mirror sentences (r13/ORDER-WINDOW-TYPES.md 2.4)
    const chk = (KD.orderCheck || KD.hoursCheck)(o), key = chk.hours, tif = o.tif || 'DAY', td = KD.tradeDate(nd, nm);
    const isOption = !!chk.locked && !o.working, isWorking = !!o.working, locked = !!chk.locked, readOnly = locked || !h.set;
    const prob = (chk.problems.find((p) => p.field === 'hours') || {}).text || '';
    // options have the hours of their own contract: two choices when it has an extended session, else one read-only line (docs/HOURS-SPEC.md)
    const oh = o.kind === 'OPT' || o.option === true || /\s/.test(String(o.sym || '').trim()) ? KD.optionHours(o.sym) : null, two = !!oh && oh.ext && !isWorking;
    const statusOf = (k) => (oh && !/^(IOC|FOK|OPG)$/.test(tif) ? KD.optionStatus(o.sym, k, nd, nm) : KD.hoursStatus(k, tif, nd, nm));
    const F = KD.fmt, half = !!(KD.dayInfo(td) || {}).half;
    const hintOf = (t) => (!half ? t.hint : t.key === 'regular' ? 'Regular hours only, ' + F.repeatSpan(td, 570, td, 780, { tz: true, bare: true }) + '.' : t.key === 'extended' ? 'Outside regular hours too, ' + F.repeatSpan(td - 1, 1260, td, 1020, { tz: true, bare: true }) + '.' : t.hint);
    const all = two ? KD.TRADING_HOURS.filter((t) => t.key === 'regular' || t.key === 'extended') : KD.TRADING_HOURS;
    const rows = all.map((t, i) => {
      const on = t.key === key, why = locked ? '' : chk.inert.hours[t.key] || '', next = all[i + 1];
      const merged = !!why && !!next && chk.inert.hours[next.key] === why;       // two rows with one reason: say it once, under the second
      const cov = KD.coverage(t.key, td, nd, nm, tif), status = statusOf(t.key);
      const pick = () => { if (!readOnly && !why && !on) h.set(t.key); };
      return { key: t.key, label: t.label, note: two ? oh[t.key] : '', hint: t.hint, on, inert: !!why, why, showWhy: !!why && !merged, status, sub: why || status,
        cls: 'hr-row' + (on ? ' on' : '') + (why ? ' off' : '') + (readOnly ? ' ro' : '') + (on && prob ? ' bad' : ''),
        mcls: 'hr-mrow' + (on ? ' on' : '') + (why ? ' off' : ''),
        radio: 'radio' + (on ? ' on' : '') + (why || readOnly ? ' off' : ''),
        segs: segs(cov), nowOn: cov.nowAt != null, nowL: pct(cov.nowAt || 0), tip: why || (two ? 'The trading hours of this option contract, from IBKR' + (t.key === 'extended' ? '. They pause from ' + F.span(td, 565, td, 570, { sep: ' to ', collapse: true }) + '.' : '') : hintOf(t)), dk: 'hours-' + t.key,
        pick, pickClose: () => { pick(); if (!why && h.closeMenu) h.closeMenu(); } };
    });
    const sel = rows.find((r) => r.on) || rows[0];
    const cov = KD.coverage(key, td, nd, nm, tif), at = cov.nowAt;
    const wt = (s) => s.length * .02365, lim = (a, i) => 1 - wt(a[i + 1].label) - wt(a[i].label) / 2 - .012;
    const big = { segs: segs(cov).map((g) => ({ ...g, nm: 'hr-sgname' })), nowOn: at != null, nowL: pct(at || 0), nowCls: 'hr-nowlab' + (at != null && at < 0.06 ? ' l' : at != null && at > 0.94 ? ' r' : ''),
      ticks: cov.ticks.map((t, i, a) => ({ label: t.label, l: pct(i === a.length - 2 ? Math.min(t.at, lim(a, i)) : t.at), cls: 'hr-tk' + (i === 0 ? ' first' : i === a.length - 1 ? ' last' : i === a.length - 2 && lim(a, i) - wt(t.label) / 2 < a[i - 1].at + wt(a[i - 1].label) / 2 + .015 ? ' tight' : i === 1 && t.at < 0.1 ? ' tight' : '') })) };
    const lines = [];
    if (prob && !locked) lines.push({ cls: 'hr-line err', text: prob });
    chk.warnings.forEach((w) => lines.push({ cls: 'hr-line' + (w.id === 'W10' ? '' : ' warn'), text: w.text || w }));
    if (isWorking) lines.push({ cls: 'hr-line', text: chk.locked });
    return { label: 'Trading hours', key, ok: chk.ok, cls: 'hr' + (h.wide ? ' wide' : '') + (readOnly ? ' ro' : ''), isOption, isWorking, locked, choose: !isOption && !two, two, bigOn: !oh,
      optionText: isOption ? chk.locked : '', dateText: 'Trade date ' + cov.label, early: half, rows, shown: isWorking ? [sel] : rows, sel, big,
      status: statusOf(key), statusCls: 'hr-status', lines, inert: chk.inert, problems: chk.problems, mark: (all.find((t) => t.key === key) || {}).mark || '',
      popCls: 'popup hr-popup' + (readOnly ? ' off' : '') + (h.menuOpen ? ' act' : ''), menuOpen: !!h.menuOpen && !readOnly,
      openMenu: (e) => { if (!readOnly && h.openMenu) h.openMenu(e); }, closeMenu: () => { if (h.closeMenu) h.closeMenu(); } };
  }
  return { VERSION: 1, vals };
})();
/* KEEL-HOURS:END */
