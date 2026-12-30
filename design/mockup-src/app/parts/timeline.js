/* Keel app kit, part "timeline": day replay. Fragments main (480-1200 wide; 96 high, or one 40 px row when opts.box.h < 80), bar (toolbar, 360-760 x 28), days (sidebar list, 200-320 wide), overlay (the calendar).
   Options {box: {w, h}}. Slice st.timeline {play, speed, month: {y, m} | null}. Popover id timeline.calendar. CSS prefix tl-.
   The axis is one trade date: 8:00 PM the evening before (Sunday 6:00 PM for a Monday) to 8:00 PM, in minutes of the trade date's own day (negative = the evening before), as core's replay minute. */
(() => {
const F = KD.fmt, MINUS = '−', END = 1200, SPEEDS = [1, 10, 60];
const SES = {early: 'Early', overnight: 'Overnight', pre: 'Pre-market', regular: 'Regular', after: 'After-hours', weekend: 'Weekend'};
const sg = (v, dp) => (v > 0 ? '+' : v < 0 ? MINUS : '') + F.n(Math.abs(v), dp == null ? 2 : dp);
const dm = (day, m) => (m < 0 ? [day - 1, m + 1440] : m >= 1440 ? [day + 1, m - 1440] : [day, m]);
const hm = (day, m, opts) => {const [d, mm] = dm(day, m); return F.hmIn(d, mm, opts);};
// the trade date's axis: start minute (−240, or −360 for a Monday), the session bands, a half day's closed rest
const axisOf = day => {
  const inf = KD.dayInfo(day), rel = (d, m) => (d - day) * 1440 + m;
  const ses = (inf.sessions || []).map(s => ({key: s.key, label: s.label, from: rel(s.startDay, s.start), to: rel(s.endDay, s.end), text: s.text}));
  const start = ses.length ? ses[0].from : -240, last = ses.length ? ses[ses.length - 1].to : END;
  return {inf, ses, start, end: END, closedFrom: last < END ? last : null};
};
// minute <-> x on a track w px wide
const xOf = (ax, w, m) => ((m - ax.start) / (ax.end - ax.start)) * w;
const mOf = (ax, w, x) => Math.round(ax.start + (Math.max(0, Math.min(w, x)) / (w || 1)) * (ax.end - ax.start));
const now = () => KD.NOW.minute;
const dayOf = A => (A.st.replay.on ? A.st.replay.day : 0);
const minuteOf = A => (A.st.replay.on ? A.st.replay.minute : now());
// the day's P&L: today only, from midnight ET on (IB gives no fills of earlier days, so Keel cannot know theirs)
const pnlOf = (A, day) => (day !== 0 || !KA.known(A) ? null : KA.account(A).dayPnl != null ? KA.account(A).dayPnl : KD.dayInfo(0).pnl);

// the day's P&L minute by minute from midnight ET to now, with its highest and lowest; the last minute is the figure at the end of the row
const dayRange = A => A.memo('tl.range', [now()], () => {
  const P = []; for (let m = 0; m <= now(); m++) P.push(KD.accountAt(0, m).dayPnl);
  return {P, hi: P.indexOf(Math.max(...P)), lo: P.indexOf(Math.min(...P))};
});
// what the track says at a minute: the time, the session and, where the curve is, the Day P&L of that moment with the day's highest and lowest; nothing is made up for the other parts
const momentText = (A, day, ax, m) => {
  const s = ax.ses.find(x => m >= x.from && m < x.to) || (m >= ax.end ? ax.ses[ax.ses.length - 1] : null), shut = ax.closedFrom != null && m >= ax.closedFrom;
  const t = hm(day, m, {tz: true, refDay: day}) + ' · ' + (shut ? 'Closed: ' + ax.inf.label + ' is a half day' : s ? SES[s.key] : 'Closed'), end = pnlOf(A, day);
  if (end == null || KA.accts[A.st.acct].mode === 'LIVE' || m < 0 || m > now()) return t + '. Drag to move through the day; Left and Right step 5 minutes';
  const D = dayRange(A), n = now(), last = A.st.replay.on ? D.P[n] : end, at = i => (i === n ? last : D.P[i]), hi = last > D.P[D.hi] ? n : D.hi, lo = last < D.P[D.lo] ? n : D.lo;
  return t + ' · Day P&L ' + sg(at(m)) + '. Highest of the day ' + sg(at(hi)) + ' at ' + hm(0, hi, {refDay: 0}) + ', lowest ' + sg(at(lo)) + ' at ' + hm(0, lo, {refDay: 0}) + '.';
};
// the replay moment for a minute of a day; today at or after now is live
const go = (A, day, m) => {
  const ax = axisOf(day), mm = Math.max(Math.max(ax.start, -240), Math.min(ax.end, Math.round(m)));
  if (day === 0 && mm >= now()) return A.st.replay.on ? A.do.live() : false;
  return A.do.replay(day, mm);
};
const stop = A => {A.after('timeline.play', 0, null); if (A.st.timeline.play) A.put('timeline', {play: false});};
const tickPlay = A => {
  const t = A.st.timeline; if (!t.play) return;
  const day = dayOf(A), ax = axisOf(day), m = minuteOf(A), sp = t.speed || 1, step = sp === 1 ? 1 : sp === 10 ? 5 : 30;
  const nx = m + step;
  if (nx >= ax.end || (day === 0 && nx >= now())) {go(A, day, day === 0 ? now() : ax.end); stop(A); return;}
  go(A, day, nx);
  A.after('timeline.play', sp === 1 ? 1000 : 500, () => tickPlay(A));
};
const play = A => {
  if (A.st.timeline.play) return stop(A);
  const day = dayOf(A); if (!A.st.replay.on) A.do.replay(0, axisOf(0).start);
  else if (minuteOf(A) >= axisOf(day).end) go(A, day, axisOf(day).start);
  A.put('timeline', {play: true}); A.after('timeline.play', 400, () => tickPlay(A));
};

// the track: bands, P&L curve, events, playhead (memoised per day and width)
const track = (A, day, w, h, mode) => A.memo('tl.track.' + mode + w + 'x' + h, [day, A.light, F.timeKey()], () => {
  const ax = axisOf(day), x = m => Math.round(xOf(ax, w, m) * 10) / 10, tz = F.tzName();
  const bands = ax.ses.map(s => ({x: x(s.from), w: Math.max(1, x(s.to) - x(s.from)), cls: 'tl-b tl-b-' + s.key, name: SES[s.key], tip: SES[s.key] + ' · ' + s.text + ' ' + tz, showName: mode === 'main' && x(s.to) - x(s.from) > 64, nx: x(s.from) + 4}));
  const closed = ax.closedFrom != null ? {on: true, x: x(ax.closedFrom), w: w - x(ax.closedFrom), tip: 'Closed: ' + ax.inf.label + ' is a half day'} : {on: false};
  // the day's P&L along the day (KD.accountAt): today from midnight ET up to now; an earlier day has none
  const until = day === 0 ? now() : ax.closedFrom != null ? ax.closedFrom : ax.end, pts = [];
  if (day === 0) for (let m = 0; m <= until; m += 15) {const a = KD.accountAt(0, m); if (a && a.dayPnl != null) pts.push([m, a.dayPnl]);}
  const big = Math.max(1, ...pts.map(p => Math.abs(p[1]))), mid = h / 2, k = (h / 2 - 3) / big;
  const curve = pts.map((p, i) => (i ? 'L' : 'M') + x(p[0]) + ' ' + Math.round((mid - p[1] * k) * 10) / 10).join('');
  // events: marks spread so that each keeps a 20 px target; a lost connection is a hatched gap
  const evs = KA.events(A, day).map(e => ({...e, m: (e.day - day) * 1440 + e.minute})).filter(e => e.m >= ax.start && e.m <= ax.end && (day !== 0 || e.m <= now()));
  const gaps = evs.filter(e => e.kind === 'connection' && /lost for (\d+):(\d+)/.test(e.text)).map(e => {const g = /lost for (\d+):(\d+)/.exec(e.text), len = +g[1] * 60 + +g[2]; return {x: x(e.m), w: Math.max(3, x(e.m + len) - x(e.m)), tip: e.text + ' at ' + hm(day, e.m, {tz: true, refDay: day})};});
  const pos = KC.spread(evs.map(e => ({pos: x(e.m)})), 9, 6, day === 0 ? Math.max(6, x(now()) - 4) : w - 6); // today no mark stands right of now, however many share the last minutes
  const marks = evs.map((e, i) => {const p = typeof pos[i] === 'number' ? pos[i] : pos[i] && pos[i].pos != null ? pos[i].pos : x(e.m); return {e, x: p, tx: x(e.m)};});
  const ticks = [], every = w >= 900 ? 120 : w >= 520 ? 240 : 360;
  if (F.isNY()) {
    for (let m = ax.start + ((((END - ax.start) % every) + every) % every); m <= ax.end; m += every) ticks.push({x: x(m), label: hm(day, m, {axis: true}), anchor: m === ax.end ? 'end' : m === ax.start ? 'start' : 'middle'});
    if (!ticks.length || ticks[0].x > 40) ticks.unshift({x: 0, label: hm(day, ax.start, {axis: true}), anchor: 'start'}); else ticks[0].anchor = 'start';
  } else {
    const sh = every / 60; let pd = null;
    for (let m = ax.start; m <= ax.end; m += 15) {
      const [d0, mm0] = dm(day, m), z = F.toZone(d0, mm0);
      if (z.minute % 60 || (z.minute / 60) % sh || (ticks.length && x(m) - ticks[ticks.length - 1].x < 46)) continue;
      const wd = pd != null && z.day > pd ? F.wd(z.day) + ' ' : ''; pd = z.day;
      ticks.push({x: x(m), label: wd + hm(day, m, {axis: true}), anchor: m >= ax.end - 15 ? 'end' : x(m) < 28 ? 'start' : 'middle'});
    }
  }
  const txt = [];
  if (mode === 'main') {
    bands.forEach(b => {if (b.showName) txt.push({t: b.name, cls: 'tl-tx tl-bn', style: 'left:' + (b.x + 4) + 'px;top:1px'});});
    ticks.forEach(k => {
      const tw = k.label.length <= 5 ? 40 : Math.ceil(k.label.length * 7.2 + 8);
      txt.push({t: k.label, cls: 'tl-tx tl-tk', style: (k.anchor === 'end' ? 'right:0' : k.anchor === 'start' ? 'left:' + k.x + 'px' : 'left:' + Math.max(0, Math.min(w - tw, k.x - tw / 2)) + 'px;width:' + tw + 'px;text-align:center') + ';top:' + (h + 1) + 'px'});
    });
  }
  const future = day === 0 ? {on: true, x: x(now()), w: w - x(now())} : {on: false};
  return {ax, bands, closed, curve, zero: pts.length ? 'M0 ' + mid + 'H' + w : '', gaps, marks, txt, future, x};
});

const markVals = (A, t, h, top) => {
  const sel = A.st.sel, day = dayOf(A);
  return t.marks.map(({e, x, tx}) => ({k: 'tl-ev-' + e.ref, cls: 'tl-ev tl-ev-' + e.kind + (sel && sel.kind === 'event' && sel.id === e.ref ? ' on' : ''), style: 'left:' + (x - 10) + 'px;top:' + top + 'px',
    tip: hm(day, e.m, {tz: true, refDay: day}) + ' · ' + e.text, tick: 'M' + tx + ' ' + (top + 10) + 'L' + x + ' ' + (top + 10),
    pick: ev => {if (ev && ev.stopPropagation) ev.stopPropagation(); A.do.select('event', e.ref); go(A, dayOf(A), e.m);},
    menu: ev => A.do.ctx(ev, [{label: 'Replay This Moment', run: () => go(A, dayOf(A), e.m)}, ...(e.sym ? [{label: 'Show ' + e.sym + ' Chart', run: () => A.do.symbol(e.sym, {page: 'trade', view: 'chart'})}] : [])])}));
};

// a press on the track jumps there; dragging moves the playhead (A.do.replay on each step)
const trackDown = (A, day, ax, w) => e => {
  if (e.button != null && e.button !== 0) return;
  const el = e.currentTarget, r = el.getBoundingClientRect(), k = r.width / w || 1, x0 = (e.clientX - r.left) / k;
  stop(A); go(A, day, mOf(ax, w, x0));
  A.drag(e, {threshold: 0, move: m => go(A, day, mOf(ax, w, x0 + m.dx)), end: () => {}});
};

// hovering the track: a help tag at the pointer, after the time every help tag takes; then it follows the pointer. A mark has a tag of its own
const trackHover = (A, day, ax, w) => e => {
  const el = e.currentTarget, r = el.getBoundingClientRect(), k = r.width / w || 1, x = Math.max(0, Math.min(w, (e.clientX - r.left) / k)), b = KU.box(el, A._r.root, 1440);
  if (e.buttons || (e.target.closest && e.target.closest('.tl-ev'))) return;
  const show = () => A.do.tip((A._r.tlTip = momentText(A, day, ax, mOf(ax, w, x))), {x: b.x + x, y: b.y, w: 0, h: b.h});
  if (A.st.ui.tip && A.st.ui.tip.text === A._r.tlTip) show(); else A.after('tip', 600, show);
};
const hoverOff = A => () => {A.after('tip', 0); if (A.st.ui.tip && A.st.ui.tip.text === A._r.tlTip) A.do.tip(null);};

const calVals = (A, open) => {
  if (!open) return {on: false};
  const st = A.st, day = dayOf(A), y0 = 2026, m0 = 11, mo = st.timeline.month || {y: y0, m: m0};
  // a dot marks a day you traded: from the imported statements, and today
  const H = KA.parts.portfolio && KA.parts.portfolio.history ? KA.parts.portfolio.history(A) : {byDay: {}}, FT = KA.fills(A), trades = d => (d === 0 ? FT.reduce((a, g) => a + g.rows.length, 0) : (H.byDay[d] || []).length);
  const weeks = A.memo('tl.cal', [mo.y, mo.m, day, H, FT, F.timeKey()], () => KD.calendar(mo.y, mo.m).map(w => w.slice(1, 6)).filter(w => w.some(c => c.inMonth)).map(w => ({cells: w.map(c => ({
    k: 'tl-cal-' + c.offset, date: c.date, half: !!c.half, dot: c.offset <= 0 && c.trading && trades(c.offset) > 0,
    cls: 'tl-cell' + (c.inMonth ? '' : ' tl-out') + (c.holiday || !c.trading ? ' tl-hol' : '') + (c.offset === 0 ? ' tl-today' : '') + (A.st.replay.on && c.offset === day ? ' tl-cur' : '') + (c.offset > 0 ? ' tl-fut' : ''),
    tip: c.holiday ? c.holiday + ': markets closed' : !c.trading ? '' : c.offset > 0 ? 'Not traded yet' : KD.dayInfo(c.offset).label + (trades(c.offset) ? ' · ' + trades(c.offset) + (trades(c.offset) === 1 ? ' trade' : ' trades') : '') + (c.half ? '. Half day, closes ' + F.hmIn(c.offset, 780, {tz: true, refDay: c.offset}) : ''),
    pick: () => {if (!c.trading || c.offset > 0) return; if (c.offset === 0) A.do.live(); else A.do.replay(c.offset, A.moment.minute); A.do.close('pop');}}))})));
  const names = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  const step = d => () => A.put('timeline', {month: (() => {let m = mo.m + d, y = mo.y; if (m < 0) {m = 11; y--;} if (m > 11) {m = 0; y++;} return {y, m};})()});
  const atEnd = mo.y === y0 && mo.m === m0;
  return {on: true, ...KA.place(A, {w: 272, h: 70 + weeks.length * 34 + 20}, {side: 'bottom', align: 'start', tip: false}), title: names[mo.m] + ' ' + mo.y, weeks, hasHalf: weeks.some(w => w.cells.some(c => c.half)), prev: step(-1), next: step(1), nextCls: 'btn sm icon plain' + (atEnd ? ' off' : ''), heads: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri']};
};

const vals = (A, opts) => {
  const o = opts || {}, st = A.st, rp = st.replay, t = st.timeline, day = dayOf(A), minute = minuteOf(A), live = !rp.on;
  const box = o.box || {w: 900, h: 96}, W = Math.max(300, box.w | 0), tall = !(box.h && box.h < 80);
  const inf = KD.dayInfo(day), pnl = pnlOf(A, day), evN = KA.events(A, day).filter(e => day !== 0 || (e.day - day) * 1440 + e.minute <= now()).length;
  // a zone other than New York writes a longer time (the weekday, a longer name): the row turns narrow earlier by as much
  const tExtra = F.isNY() ? 0 : Math.ceil(Math.max(0, F.tzName().length + 2) * 7.3), slim = W < 640 || (!tall && W < 720 + tExtra);
  const head = {date: inf.label, dateTip: 'Choose a day to replay (' + (inf.half ? 'half day, ' : '') + 'trade date from ' + inf.startsLabel + ')', hasPnl: pnl != null, pnl: pnl == null ? '' : sg(pnl), pnlCls: 'num ' + (pnl >= 0 ? 'up' : 'down'), pnlTip: 'Day P&L of ' + inf.label + ', from IBKR',
    events: evN + (evN === 1 ? ' event' : ' events'), time: hm(day, minute, {tz: true, refDay: day}), live, away: !live, liveText: 'Live',
    liveCls: live ? 'tag ok tl-live' : 'btn sm', liveRun: () => {if (!live) {stop(A); A.do.live();}}, liveTip: live ? 'Showing today as it happens' : 'Return to today, live (Back to Today)',
    prev: () => {stop(A); A.do.stepDay(-1);}, next: () => {stop(A); A.do.stepDay(1);}, nextCls: 'btn sm icon plain' + (live ? ' off' : ''),
    cal: e => A.do.pop('timeline.calendar', e), playing: !!t.play, paused: !t.play, play: () => play(A), playTip: t.play ? 'Pause the replay (Space)' : 'Play the day from the playhead (Space)',
    speeds: SPEEDS.map(s => ({label: s + '×', k: 'tl-sp-' + s, cls: 'seg-i' + ((t.speed || 1) === s ? ' on' : ''), pick: () => A.put('timeline', {speed: s}), tip: s === 1 ? 'One minute of the day per second' : s + ' minutes of the day per second'})),
    // one row under 720 px (the Space preview docked beside the chart): the speeds fold into one button so that the chevron at the end stays in the bar
    narrow: slim, wide: !slim, speed: (t.speed || 1) + '×', cycle: () => A.put('timeline', {speed: SPEEDS[(SPEEDS.indexOf(t.speed || 1) + 1) % 3]}),
    // the chevron at the bar's right end hides and shows the page's lower half (prefs.details; View › Hide Details, Shift-Command-Y)
    detLabel: (st.prefs.details === false ? 'Show' : 'Hide') + ' Book, News, Facts and Activity', detTip: (st.prefs.details === false ? 'Show' : 'Hide') + ' Book, News, Facts and Activity (Shift-Command-Y)',
    detCls: 'btn sm icon plain tl-det' + (st.prefs.details === false ? ' up' : ''), detPressed: st.prefs.details === false ? 'false' : 'true', details: () => A.cmd('details')};
  // track geometry: two-row main uses the full width; the one-row main and bar leave room for their controls
  // one narrow row: the track gives way first, down to 44; then the P&L leaves the row, then the time. The chevron at the end is always whole.
  const small = W <= 640, more = Math.max(0, head.pnl.length - 9) * 7.3;
  let rest = (small ? 472 : 510) + more + tExtra + (live ? 0 : 12), showP = true, showT = true;
  if (!tall && head.narrow) {
    if (W - rest < 44) {showP = false; rest -= 70 + more + (small ? 4 : 6);}
    if (W - rest < 44) {showT = false; rest -= 71 + tExtra + (small ? 8 : 16);}
  }
  const named = !tall && head.hasPnl && W >= 800 + tExtra, tw = Math.floor(Math.max(head.narrow ? 44 : 120, tall ? W - 24 : W - (head.narrow ? rest : 648 + tExtra) - (named ? 16 : 0))), th = tall ? 50 : 28;
  const tr = track(A, day, tw, th, tall ? 'main' : 'row'), ax = tr.ax, px = Math.round(xOf(ax, tw, Math.max(ax.start, Math.min(ax.end, minute))) * 10) / 10;
  const phLabel = hm(day, minute, {refDay: day}), phW = F.isNY() ? 64 : Math.max(64, Math.ceil(phLabel.length * 7.4 + 12));
  const main = {tall, row: !tall, named, rowTime: !tall && showT, rowPnl: head.hasPnl && showP, hov: trackHover(A, day, ax, tw), hovOff: hoverOff(A), tw, th, vb: '0 0 ' + tw + ' ' + (th + (tall ? 14 : 0)), svgH: th + (tall ? 14 : 0), bands: tr.bands, closed: tr.closed, curve: tr.curve, zero: tr.zero, gaps: tr.gaps, txt: tr.txt, future: tr.future,
    marks: markVals(A, tr, th, tall ? th - 21 : 7), ph: 'M' + px + ' 0V' + th, phStyle: 'left:' + (px - 6) + 'px', down: trackDown(A, day, ax, tw), style: 'width:' + tw + 'px;height:' + (th + (tall ? 14 : 0)) + 'px',
    phLabel, phLStyle: 'left:' + Math.max(0, Math.min(tw - phW, px - phW / 2)) + 'px'};
  const bw = Math.max(150, Math.min(760, W) - 215), btr = track(A, day, bw, 20, 'bar'), bpx = Math.round(xOf(btr.ax, bw, Math.max(btr.ax.start, Math.min(btr.ax.end, minute))) * 10) / 10;
  const bar = {w: bw, bands: btr.bands, closed: btr.closed, ph: 'M' + bpx + ' 0V20', down: trackDown(A, day, btr.ax, bw), style: 'width:' + bw + 'px', liveCls: live ? 'tl-bl on' : 'tl-bl tl-away', liveText: live ? 'Live' : 'Return to Live'};
  const days = daysVals(A, day, live);
  const open = !!st.ui.pop && st.ui.pop.id === 'timeline.calendar';
  return {head, main, bar, days, cal: calVals(A, open), cls: 'tl' + (tall ? ' tl-tall' : ' tl-row') + (live ? '' : ' tl-replay')};
};

const daysVals = (A, day, live) => A.memo('tl.days', [day, live], () => {
  const out = [];
  for (let d = 0; out.length < 7 && d > -30; d--) {
    const inf = KD.dayInfo(d), dd = d;
    if (!inf.trading) continue;
    const go0 = () => (dd === 0 ? A.do.live() : A.do.replay(dd, A.moment.minute));
    out.push({k: 'tl-day-' + d, label: d === 0 ? 'Live' : inf.label, cls: 'side-row tl-dr' + ((d === 0 && live) || (!live && d === day) ? ' cur' : ''), pick: go0,
      menu: e => A.do.ctx(e, [{label: dd === 0 ? 'Back to Today' : 'Replay ' + inf.label, run: go0}, {label: 'Replay from the Open', off: false, run: () => A.do.replay(dd, 570)}])});
  }
  return {rows: out, earlier: e => A.do.pop('timeline.calendar', e)};
});

const focused = e => {const t = e && e.target; return !!(t && t.closest && t.closest('[data-tl]'));};

KA.part('timeline', {
  init: () => ({play: false, speed: 1, month: null}),
  vals,
  model: {axisOf, xOf, mOf, go},
  key: (A, e) => {
    if (!focused(e) || KU.typing(e)) return false;
    if (e.target && e.target.tagName === 'BUTTON' && (e.key === ' ' || e.key === 'Enter')) return false; // a focused button of the bar takes its own Space and Return
    const day = dayOf(A), m = minuteOf(A);
    if (e.key === ' ') return play(A), true;
    if ((e.key === 'ArrowLeft' || e.key === 'ArrowRight') && !e.altKey && !e.metaKey) {stop(A); go(A, day, m + (e.key === 'ArrowLeft' ? -1 : 1) * (e.shiftKey ? 60 : 5)); return true;}
    return false;
  },
  esc: A => {if (A.st.timeline.play) return stop(A), true; return false;},
});
})();
