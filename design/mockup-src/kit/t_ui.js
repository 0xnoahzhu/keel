// Node test for kit/keel-ui.js (global KU). Run: node kit/t_ui.js
// The DOM helpers (pt, drag, typing) run against a tiny fake document / element defined below; timers are faked too.
const fs = require('fs');
const path = require('path');
const FILE = path.join(__dirname, 'keel-ui.js');
const src = fs.readFileSync(FILE, 'utf8');

let checks = 0;
const fails = [];
const ok = (cond, msg) => { checks++; if (!cond) fails.push(msg); };
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const eq = (got, want, msg) => ok(Object.is(got, want) || same(got, want), `${msg}: got ${JSON.stringify(got)}, want ${JSON.stringify(want)}`);
const near = (got, want, tol, msg) => ok(Math.abs(got - want) <= tol, `${msg}: got ${got}, want ${want} ±${tol}`);
const throws = (fn) => { try { fn(); return false; } catch (e) { return true; } };
// every number anywhere in a returned value must be finite; nothing may be undefined
const clean = (v, where) => {
  if (typeof v === 'number') return ok(Number.isFinite(v), `${where}: number is ${v}`);
  if (v === undefined) return ok(false, `${where}: undefined`);
  if (v && typeof v === 'object' && !(v instanceof Function)) for (const k of Object.keys(v)) { if (k !== 'e') clean(v[k], where + '.' + k); }
};

// ------------------------------------------------------------------ fakes
// A document / window pair that keeps listeners and dispatches window(capture) → document(capture) → document(bubble) → window(bubble).
function makeDom() {
  const listeners = [];
  const target = (name) => ({
    name,
    addEventListener(type, fn, capture) { if (!listeners.some((l) => l.t === this && l.type === type && l.fn === fn && l.capture === !!capture)) listeners.push({ t: this, type, fn, capture: !!capture }); },
    removeEventListener(type, fn, capture) { const i = listeners.findIndex((l) => l.t === this && l.type === type && l.fn === fn && l.capture === !!capture); if (i >= 0) listeners.splice(i, 1); },
  });
  const win = target('window'), doc = target('document');
  doc.defaultView = win;
  doc.documentElement = { style: { userSelect: '', webkitUserSelect: '' } };
  doc.head = { kids: [], appendChild(n) { this.kids.push(n); n.remove = () => this.kids.splice(this.kids.indexOf(n), 1); return n; } };
  doc.createElement = (tag) => ({ tagName: tag.toUpperCase(), textContent: '' });
  const fire = (type, props) => {
    const ev = Object.assign({ type, defaultPrevented: false, stopped: false, preventDefault() { this.defaultPrevented = true; }, stopPropagation() { this.stopped = true; }, stopImmediatePropagation() { this.stopped = this.halted = true; } }, props);
    for (const [t, capture] of [[win, true], [doc, true], [doc, false], [win, false]]) {
      if (ev.stopped) break;
      for (const l of listeners.filter((x) => x.t === t && x.type === type && x.capture === capture)) { l.fn.call(t, ev); if (ev.halted) break; }
    }
    return ev;
  };
  return { win, doc, fire, count: (type) => listeners.filter((l) => type == null || l.type === type).length };
}
// A board root shown at scale k with its top-left corner at (left, top) of the window.
const rootAt = (left, top, k, w) => ({ getBoundingClientRect: () => ({ left, top, width: (w || 1440) * k, height: 900 * k }) });
// Timers under test control.
function makeTimers() {
  let now = 0, seq = 0;
  const list = [];
  const clear = (id) => { const i = list.findIndex((t) => t.id === id); if (i >= 0) list.splice(i, 1); };
  return {
    setTimeout: (fn, ms) => { list.push({ id: ++seq, at: now + (ms || 0), fn }); return seq; },
    setInterval: (fn, ms) => { list.push({ id: ++seq, at: now + ms, fn, every: ms }); return seq; },
    clearTimeout: clear, clearInterval: clear,
    advance(ms) { const end = now + ms; for (;;) { const due = list.filter((t) => t.at <= end).sort((a, b) => a.at - b.at || a.id - b.id)[0]; if (!due) break; now = due.at; if (due.every) due.at += due.every; else clear(due.id); due.fn(); } now = end; },
    pending: () => list.length, intervals: () => list.filter((t) => t.every).length,
  };
}
const real = { setTimeout, clearTimeout, setInterval, clearInterval };
const useTimers = (t) => Object.assign(globalThis, { setTimeout: t.setTimeout, clearTimeout: t.clearTimeout, setInterval: t.setInterval, clearInterval: t.clearInterval });
const useDom = (d) => { globalThis.document = d ? d.doc : undefined; globalThis.window = d ? d.win : undefined; if (!d) { delete globalThis.document; delete globalThis.window; } };

// ------------------------------------------------------------------ 1. the file itself
ok(/^\/\* KEEL-UI-KIT:BEGIN v1 \*\/\nconst KU = \(\(\) => \{\n/.test(src), 'file starts with the BEGIN marker and const KU = (() => {');
ok(/\n\}\)\(\);\n\/\* KEEL-UI-KIT:END \*\/\n?$/.test(src), 'file ends with })(); and the END marker');
{ // exactly one top-level statement: what follows "const KU =" up to the END marker must parse as ONE expression
  const expr = src.replace(/^\/\* KEEL-UI-KIT:BEGIN v1 \*\/\s*const KU = /, '').replace(/;\s*\/\* KEEL-UI-KIT:END \*\/\s*$/, '');
  ok(!throws(() => new Function('return (' + expr + '\n)')), 'the kit is one top-level statement (const KU = <one expression>;)');
}
const bytes = Buffer.byteLength(src);
ok(bytes <= 14000, `size ${bytes} bytes is at most 14 KB (checked as 14,000 bytes, the stricter reading)`);
ok(!/Math\.random|Date\.now|new Date\(\s*\)|\brequire\s*\(|\bimport\b|performance\.now/.test(src), 'no randomness, no clock, no imports');
ok(!/[^\x00-\x7F]/.test(src.replace(/\/\/.*$/gm, '')), 'code (outside comments) is plain ASCII');
ok(typeof document === 'undefined' && typeof window === 'undefined', 'test starts without document / window');
const KU = new Function(src + '; return KU;')();
const API = ['pt', 'box', 'drag', 'combo', 'typing', 'place', 'price', 'qty', 'step', 'convertQty', 'esc', 'keepOrder', 'ticker', 'undo', 'clamp', 'lerp', 'cx'];
eq(Object.keys(KU).sort(), API.slice().sort(), 'public API');
for (const k of API) ok(typeof KU[k] === 'function', `KU.${k} is a function`);
for (const k of API) ok(new RegExp('\\n// ' + k + '\\(').test(src), `KU.${k} has its one comment line`);
// loads and behaves without a DOM
ok(!throws(() => { const abort = KU.drag({ type: 'pointerdown', clientX: 5, clientY: 5, button: 0 }, { move() { throw new Error('no'); } }); abort(); }), 'drag is a safe no-op without a document');
eq(KU.pt({ clientX: 10, clientY: 20 }), { x: 10, y: 20, k: 1 }, 'pt without any root falls back to window pixels');
eq(KU.typing({ target: null }), false, 'typing with no target');

// ------------------------------------------------------------------ 2. clamp, lerp, cx
eq(KU.clamp(5, 0, 10), 5, 'clamp inside'); eq(KU.clamp(-1, 0, 10), 0, 'clamp low'); eq(KU.clamp(11, 0, 10), 10, 'clamp high'); eq(KU.clamp(0.5, 0.5, 0.5), 0.5, 'clamp point');
eq(KU.lerp(10, 20, 0), 10, 'lerp 0'); eq(KU.lerp(10, 20, 1), 20, 'lerp 1'); eq(KU.lerp(10, 20, 0.25), 12.5, 'lerp quarter'); eq(KU.lerp(-4, 4, 0.5), 0, 'lerp through zero');
eq(KU.cx('row', false, 'on', null, undefined, 0, '', 'cur'), 'row on cur', 'cx skips falsy values');
eq(KU.cx(), '', 'cx of nothing'); eq(KU.cx('a'), 'a', 'cx single'); eq(KU.cx(false && 'x', 'tr', true && 'up'), 'tr up', 'cx with conditions');

// ------------------------------------------------------------------ 3. pt: board pixels at any scale
for (const k of [1, 0.75, 0.5, 0.31, 1.5, 2]) {
  for (const [left, top] of [[0, 0], [100, 60], [-250, -90], [33.5, 12.25]]) {
    const root = rootAt(left, top, k);
    for (const [bx, by] of [[0, 0], [400, 300], [1440, 900], [719.5, 450.25], [12, 888]]) {
      const p = KU.pt({ clientX: left + bx * k, clientY: top + by * k }, root);
      near(p.x, bx, 0.011, `pt x at scale ${k} offset ${left},${top}`); near(p.y, by, 0.011, `pt y at scale ${k} offset ${left},${top}`); near(p.k, k, 1e-12, 'pt k');
      clean(p, 'pt');
    }
  }
}
{ // a custom width: coordinates inside any element (a 900 px wide chart shown at 0.75)
  const chart = rootAt(200, 100, 0.75, 900);
  eq(KU.pt({ clientX: 200 + 450 * 0.75, clientY: 100 + 230 * 0.75 }, chart, 900), { x: 450, y: 230, k: 0.75 }, 'pt with w = 900');
  // no root given: the element carrying data-root around the event target is used
  const root = rootAt(100, 60, 0.75); let asked = null;
  const e = { clientX: 400, clientY: 285, target: { closest: (sel) => { asked = sel; return root; } } };
  eq(KU.pt(e), { x: 400, y: 300, k: 0.75 }, 'pt finds the root from the event target'); eq(asked, '[data-root]', 'pt looks for [data-root]');
  eq(KU.pt({ clientX: 7, clientY: 9 }, { getBoundingClientRect: () => ({ left: 0, top: 0, width: 0, height: 0 }) }), { x: 7, y: 9, k: 1 }, 'pt on a hidden (zero width) root does not divide by zero');
  // React synthetic events expose the same fields
  eq(KU.pt({ clientX: 720, clientY: 450, nativeEvent: {}, currentTarget: {} }, rootAt(0, 0, 1)), { x: 720, y: 450, k: 1 }, 'pt at scale 1');
}

{ // box: an element's box in board pixels, ready to be the anchor of place
  for (const k of [1, 0.75, 0.5, 1.6]) {
    const root = rootAt(100, 60, k), el = { getBoundingClientRect: () => ({ left: 100 + 1400 * k, top: 60 + 12 * k, width: 28 * k, height: 28 * k }), closest: () => root };
    const b = KU.box(el, root); near(b.x, 1400, 0.011, `box x at scale ${k}`); near(b.y, 12, 0.011, `box y at scale ${k}`); near(b.w, 28, 0.011, `box w at scale ${k}`); near(b.h, 28, 0.011, `box h at scale ${k}`); clean(b, 'box');
    eq(KU.box(el), b, `box finds the root by itself at scale ${k}`);
    const p = KU.place(b, { w: 220, h: 180 }); ok(p.x >= 8 && p.x + 220 <= 1432 && p.y >= 8, `a menu placed from that box stays inside at scale ${k}`);
  }
  eq(KU.box({ getBoundingClientRect: () => ({ left: 245, top: 130, width: 90, height: 45 }) }, rootAt(200, 100, 0.75, 900), 900), { x: 60, y: 40, w: 120, h: 60 }, 'box inside a 900 px wide element');
}

// ------------------------------------------------------------------ 4. drag
const timers = makeTimers();
useTimers(timers);
function dragRun(opts) { // one fresh fake DOM per scenario
  const dom = makeDom(); useDom(dom);
  const log = [];
  const h = Object.assign({ start: (p) => log.push(['start', p.x, p.y]), move: (m) => log.push(['move', m.x, m.y, m.dx, m.dy]), end: (r) => log.push(['end', r.moved, r.cancelled, r.x, r.y, r.dx, r.dy]) }, opts && opts.h);
  const down = Object.assign({ type: 'pointerdown', clientX: 400, clientY: 285, button: 0 }, opts && opts.down);
  const abort = KU.drag(down, h);
  return { dom, log, abort, h, names: () => log.map((l) => l[0]).join(' ') };
}
{ // a press without movement is a click
  const r = dragRun();
  eq(r.dom.doc.documentElement.style.userSelect, 'none', 'text selection is off while the button is down');
  eq(r.dom.doc.documentElement.style.webkitUserSelect, 'none', 'text selection is off (webkit) while the button is down');
  ok(r.dom.count('pointermove') === 1 && r.dom.count('pointerup') === 1 && r.dom.count('keydown') === 1, 'drag listens on document for move, up and keys');
  eq(r.log, [], 'nothing is reported on press');
  const click = []; r.dom.doc.addEventListener('click', () => click.push(1));
  r.dom.fire('pointerup', { clientX: 400, clientY: 285, button: 0 });
  eq(r.log, [['end', false, false, 400, 285, 0, 0]], 'press + release ends with moved: false');
  r.dom.fire('click', {}); eq(click.length, 1, 'the click after a still press is NOT swallowed');
  eq(r.dom.doc.documentElement.style.userSelect, '', 'text selection is restored'); eq(r.dom.doc.documentElement.style.webkitUserSelect, '', 'text selection is restored (webkit)');
  eq(r.dom.count() - 1, 0, 'every listener is removed after the release'); // (-1: the test's own click listener)
}
{ // threshold: nothing below 3 px, then start once, then moves
  const r = dragRun();
  r.dom.fire('pointermove', { clientX: 401, clientY: 286 }); r.dom.fire('pointermove', { clientX: 402, clientY: 287 });
  eq(r.log, [], 'movement under the threshold reports nothing');
  r.dom.fire('pointermove', { clientX: 403, clientY: 285 });
  eq(r.log, [['start', 400, 285], ['move', 403, 285, 3, 0]], 'crossing 3 px calls start once (with the press point) and then move');
  r.dom.fire('pointermove', { clientX: 380, clientY: 300 }); r.dom.fire('pointermove', { clientX: 400, clientY: 285 });
  eq(r.names(), 'start move move move', 'start is called only once, also when the pointer returns to the press point');
  eq(r.log[3], ['move', 400, 285, 0, 0], 'a move back to the press point is still reported');
  const click = []; r.dom.doc.addEventListener('click', () => click.push(1));
  r.dom.fire('pointerup', { clientX: 410, clientY: 290, button: 0 });
  eq(r.log.slice(-2), [['move', 410, 290, 10, 5], ['end', true, false, 410, 290, 10, 5]], 'release reports the final point and ends with moved: true');
  const c = r.dom.fire('click', {}); eq(click.length, 0, 'the click that follows a moved drag is swallowed'); ok(c.defaultPrevented, 'and its default is prevented');
  timers.advance(1); r.dom.fire('click', {}); eq(click.length, 1, 'a later click goes through again');
  eq(r.dom.count() - 1, 0, 'every listener is removed after a moved drag');
}
for (const th of [0, 1, 8, 20]) { // custom thresholds
  const r = dragRun({ h: { threshold: th } });
  r.dom.fire('pointermove', { clientX: 400 + Math.max(0, th - 1), clientY: 285 });
  eq(r.names(), th === 0 ? 'start move' : '', `threshold ${th}: just under it`);
  r.dom.fire('pointermove', { clientX: 400 + th, clientY: 285 });
  ok(/^start move/.test(r.names()), `threshold ${th}: reached`);
  r.abort();
}
for (const k of [1, 0.75, 0.5, 1.25]) { // board pixels when a root is given, at several canvas scales
  const left = 100, top = 60, root = rootAt(left, top, k), at = (bx, by) => ({ clientX: left + bx * k, clientY: top + by * k });
  const r = dragRun({ h: { root }, down: at(400, 300) });
  r.dom.fire('pointermove', at(440, 300)); r.dom.fire('pointermove', at(440, 360)); r.dom.fire('pointerup', Object.assign({ button: 0 }, at(500, 420)));
  eq(r.log, [['start', 400, 300], ['move', 440, 300, 40, 0], ['move', 440, 360, 40, 60], ['move', 500, 420, 100, 120], ['end', true, false, 500, 420, 100, 120]], `drag in board pixels at scale ${k}`);
  for (const l of r.log) clean(l, 'drag log');
}
{ // the threshold is measured on screen: 3 window pixels at scale 0.5 are 6 board pixels
  const root = rootAt(0, 0, 0.5), r = dragRun({ h: { root }, down: { clientX: 200, clientY: 150 } });
  r.dom.fire('pointermove', { clientX: 202, clientY: 150 }); eq(r.log, [], '2 window px at scale 0.5: no drag yet');
  r.dom.fire('pointermove', { clientX: 203, clientY: 150 }); eq(r.log, [['start', 400, 300], ['move', 406, 300, 6, 0]], '3 window px at scale 0.5: drag starts, dx is 6 board px');
  r.abort();
}
{ // root: true finds the board root from the pressed element; w sets another pixel width
  const root = rootAt(100, 60, 0.75), r = dragRun({ h: { root: true }, down: { clientX: 400, clientY: 285, target: { closest: () => root } } });
  r.dom.fire('pointermove', { clientX: 430, clientY: 285 }); eq(r.log[1], ['move', 440, 300, 40, 0], 'root: true resolves the root from the event target');
  r.abort();
  const chart = rootAt(200, 100, 0.75, 900), r2 = dragRun({ h: { root: chart, w: 900 }, down: { clientX: 200, clientY: 100 } });
  r2.dom.fire('pointermove', { clientX: 200 + 450 * 0.75, clientY: 100 + 90 * 0.75 }); eq(r2.log[1], ['move', 450, 90, 450, 90], 'h.w gives coordinates inside a 900 px wide element');
  r2.abort();
}
{ // without a root: window pixels
  const r = dragRun({ down: { clientX: 10, clientY: 20 } });
  r.dom.fire('pointermove', { clientX: 30, clientY: 5 }); eq(r.log[1], ['move', 30, 5, 20, -15], 'no root: window pixels');
  r.abort();
}
{ // Esc cancels, and the key press goes no further (the board's own Esc stack must not also fire)
  const r = dragRun(); const boardKeys = [], click = [];
  r.dom.doc.addEventListener('keydown', (e) => boardKeys.push(e.key)); r.dom.doc.addEventListener('click', () => click.push(1));
  r.dom.fire('pointermove', { clientX: 450, clientY: 285 });
  const other = r.dom.fire('keydown', { key: 'a' }); eq(boardKeys, ['a'], 'other keys pass through during a drag'); ok(!other.defaultPrevented, 'other keys keep their default');
  const k = r.dom.fire('keydown', { key: 'Escape' });
  eq(r.log.slice(-1), [['end', true, true, 450, 285, 50, 0]], 'Esc ends the drag with cancelled: true');
  ok(k.defaultPrevented && k.stopped, 'the Esc key press is consumed'); eq(boardKeys, ['a'], 'the board never sees the Esc that cancelled a drag');
  eq(r.dom.doc.documentElement.style.userSelect, '', 'Esc restores text selection');
  r.dom.fire('pointermove', { clientX: 500, clientY: 300 }); eq(r.names(), 'start move end', 'nothing is reported after a cancel');
  r.dom.fire('pointerup', { clientX: 500, clientY: 300, button: 0 }); r.dom.fire('click', {}); eq(click.length, 0, 'the click of the late release after Esc is swallowed');
  timers.advance(1); r.dom.fire('click', {}); eq(click.length, 1, 'later clicks go through');
  r.dom.fire('keydown', { key: 'Escape' }); eq(boardKeys, ['a', 'Escape'], 'after the drag, Esc reaches the board again');
  eq(r.dom.count() - 2, 0, 'every listener is removed after Esc and the release');
}
{ // Esc before any movement still cancels
  const r = dragRun(); r.dom.fire('keydown', { key: 'Escape' });
  eq(r.log, [['end', false, true, 400, 285, 0, 0]], 'Esc on a still press: moved false, cancelled true');
}
{ // the returned function aborts; calling it again (or after the end) does nothing
  const r = dragRun(); r.dom.fire('pointermove', { clientX: 420, clientY: 285 }); r.abort(); r.abort();
  eq(r.log.slice(-1), [['end', true, true, 420, 285, 20, 0]], 'abort ends the drag as cancelled'); eq(r.names(), 'start move end', 'abort reports end exactly once');
  eq(r.dom.doc.documentElement.style.userSelect, '', 'abort restores text selection');
  r.dom.fire('pointerup', { clientX: 420, clientY: 285, button: 0 }); timers.advance(1); eq(r.dom.count(), 0, 'every listener is removed after an abort and the release');
  const r2 = dragRun(); r2.dom.fire('pointerup', { clientX: 400, clientY: 285, button: 0 }); r2.abort(); eq(r2.names(), 'end', 'abort after the end is a no-op');
}
{ // mouse events work the same way; pointer events of the other family are ignored
  const r = dragRun({ down: { type: 'mousedown' } });
  ok(r.dom.count('mousemove') === 1 && r.dom.count('mouseup') === 1 && r.dom.count('pointermove') === 0, 'a mousedown listens for mouse events');
  r.dom.fire('pointermove', { clientX: 500, clientY: 285 }); eq(r.log, [], 'a mouse drag ignores pointermove');
  r.dom.fire('mousemove', { clientX: 410, clientY: 285 }); r.dom.fire('mouseup', { clientX: 410, clientY: 285, button: 0 });
  eq(r.names(), 'start move move end', 'mouse drag: start, move, end'); timers.advance(1); eq(r.dom.count(), 0, 'mouse drag cleans up');
}
{ // other buttons: a right press does not start a drag, a right release does not end one
  const r = dragRun({ down: { button: 2 } }); eq(r.dom.count(), 0, 'a right-button press starts nothing'); eq(r.dom.doc.documentElement.style.userSelect, '', 'and leaves text selection alone');
  r.abort(); eq(r.log, [], 'and its abort is a no-op');
  const r2 = dragRun(); r2.dom.fire('pointermove', { clientX: 420, clientY: 285 }); r2.dom.fire('pointerup', { clientX: 420, clientY: 285, button: 2 });
  eq(r2.names(), 'start move', 'releasing another button does not end the drag'); r2.abort();
}
{ // lost pointers: pointercancel and window blur cancel; native drag-and-drop is kept from starting
  const r = dragRun(); r.dom.fire('pointermove', { clientX: 420, clientY: 285 }); r.dom.fire('pointercancel', {});
  eq(r.log.slice(-1), [['end', true, true, 420, 285, 20, 0]], 'pointercancel ends the drag as cancelled'); eq(r.dom.count(), 0, 'pointercancel cleans up');
  const r2 = dragRun(); r2.dom.fire('blur', {}); eq(r2.log, [['end', false, true, 400, 285, 0, 0]], 'window blur ends the drag as cancelled'); eq(r2.dom.count(), 0, 'blur cleans up');
  const r3 = dragRun(); const d = r3.dom.fire('dragstart', {}); ok(d.defaultPrevented, 'native dragstart is prevented during a drag'); r3.abort();
}
{ // a board that listens for keys in the capture phase, registered before the drag began, does not get the Esc either
  const dom = makeDom(); useDom(dom); const seen = [], log = [];
  dom.doc.addEventListener('keydown', (e) => seen.push('capture ' + e.key), true); dom.doc.addEventListener('keydown', (e) => seen.push('bubble ' + e.key));
  dom.win.addEventListener('keydown', (e) => seen.push('window ' + e.key));
  KU.drag({ type: 'pointerdown', clientX: 0, clientY: 0, button: 0 }, { end: (r) => log.push(r.cancelled) });
  dom.fire('keydown', { key: 'Escape' }); eq(log, [true], 'Esc cancels the drag'); eq(seen, [], 'no board key listener (capture, bubble or window) sees the Esc of a drag');
  dom.fire('keydown', { key: 'Escape' }); eq(seen, ['capture Escape', 'bubble Escape', 'window Escape'], 'the next Esc reaches all of them again');
  dom.fire('pointerup', { clientX: 0, clientY: 0, button: 0 }); timers.advance(1); eq(dom.count() - 3, 0, 'and the drag left no listener behind');
}
{ // a document without a window (defaultView) still works: everything is wired on the document
  const dom = makeDom(); delete dom.doc.defaultView; useDom(dom); const log = [];
  KU.drag({ type: 'pointerdown', clientX: 0, clientY: 0, button: 0 }, { end: (r) => log.push([r.moved, r.cancelled]) });
  dom.fire('pointermove', { clientX: 9, clientY: 0 }); const k = dom.fire('keydown', { key: 'Escape' });
  eq(log, [[true, true]], 'Esc cancels without a defaultView'); ok(k.defaultPrevented, 'and is consumed');
  dom.fire('pointerup', { clientX: 9, clientY: 0, button: 0 }); timers.advance(1); eq(dom.count(), 0, 'and cleans up');
}
{ // nested handlers: React hands one press to the handle and to the chart behind it; the innermost drag keeps it
  const dom = makeDom(); useDom(dom); const log = [];
  const ev = { type: 'pointerdown', clientX: 100, clientY: 100, button: 0 };
  KU.drag(ev, { start: () => log.push('inner start'), move: (m) => log.push('inner move ' + m.dx), end: (r) => log.push('inner end ' + r.moved + ' ' + r.cancelled) });
  const outer = KU.drag(ev, { start: () => log.push('outer start'), move: () => log.push('outer move'), end: () => log.push('outer end') });
  eq(log, [], 'a second drag for the same press neither cancels the first nor reports anything'); eq(dom.count('pointermove'), 1, 'only the inner drag listens');
  outer(); eq(log, [], 'the abort function of the ignored call is a no-op');
  dom.fire('pointermove', { clientX: 110, clientY: 100 }); dom.fire('pointerup', { clientX: 110, clientY: 100, button: 0 });
  eq(log, ['inner start', 'inner move 10', 'inner move 10', 'inner end true false'], 'the inner drag runs to its end; the outer one never reports');
  timers.advance(1); eq(dom.count(), 0, 'nothing is left behind');
  const again = KU.drag(ev, { end: (r) => log.push('again ' + r.cancelled) }); eq(dom.count('pointermove'), 1, 'once the drag has ended nothing is remembered about its press');
  again(); eq(log.slice(-1), ['again true'], 'and that drag can be aborted as usual');
}
{ // React: each handler may see its own synthetic event around the same native event
  const dom = makeDom(); useDom(dom); const log = [], native = { type: 'pointerdown' };
  const synthetic = () => ({ type: 'pointerdown', clientX: 5, clientY: 5, button: 0, nativeEvent: native });
  KU.drag(synthetic(), { end: (r) => log.push('inner ' + r.cancelled) }); KU.drag(synthetic(), { end: () => log.push('outer') });
  eq(log, [], 'two synthetic events of one native press: the second is ignored'); eq(dom.count('pointerup'), 1, 'one drag listens');
  dom.fire('pointerup', { clientX: 5, clientY: 5, button: 0 }); eq(log, ['inner false'], 'and the first ends normally');
  const r = KU.drag({ type: 'pointerdown', clientX: 5, clientY: 5, button: 2, nativeEvent: {} }, {}); KU.drag({ type: 'pointerdown', clientX: 5, clientY: 5, button: 0, nativeEvent: {} }, { end: () => log.push('next') });
  r(); dom.fire('pointerup', { clientX: 5, clientY: 5, button: 0 }); eq(log, ['inner false', 'next'], 'a right press that started nothing does not block the next press');
}
{ // a context menu (a right press, or Ctrl-click on a Mac) cancels the drag and is itself left alone
  const r = dragRun(); const click = []; r.dom.doc.addEventListener('click', () => click.push(1));
  r.dom.fire('pointermove', { clientX: 420, clientY: 285 });
  const c = r.dom.fire('contextmenu', {});
  eq(r.log.slice(-1), [['end', true, true, 420, 285, 20, 0]], 'contextmenu ends the drag as cancelled'); ok(!c.defaultPrevented && !c.stopped, 'the contextmenu event goes on to the board');
  eq(r.dom.count() - 1, 0, 'contextmenu cleans up and leaves no click-eater waiting');
  r.dom.fire('click', {}); eq(click.length, 1, 'the next click is not swallowed');
  const r2 = dragRun(); r2.dom.fire('contextmenu', {}); eq(r2.log, [['end', false, true, 400, 285, 0, 0]], 'Ctrl-click: a still press that opens a context menu ends cancelled, so it is no click');
}
{ // a new press ends a stale drag (its release was lost) before starting
  const dom = makeDom(); useDom(dom); const log = [];
  KU.drag({ type: 'pointerdown', clientX: 0, clientY: 0, button: 0 }, { end: (r) => log.push(['first', r.cancelled]) });
  KU.drag({ type: 'pointerdown', clientX: 50, clientY: 50, button: 0 }, { end: (r) => log.push(['second', r.moved, r.cancelled]) });
  eq(log, [['first', true]], 'starting a new drag cancels the stale one'); eq(dom.count('pointermove'), 1, 'only one drag listens');
  const click = []; dom.doc.addEventListener('click', () => click.push(1));
  dom.fire('pointerup', { clientX: 50, clientY: 50, button: 0 }); dom.fire('click', {});
  eq(log[1], ['second', false, false], 'the new press ends normally'); eq(click.length, 1, 'and its click is not swallowed by the stale drag');
}
{ // cursor: forced for the whole drag once it has started, removed at the end
  const r = dragRun({ h: { cursor: 'ns-resize' } }); eq(r.dom.doc.head.kids.length, 0, 'no cursor rule before the drag starts');
  r.dom.fire('pointermove', { clientX: 400, clientY: 320 }); eq(r.dom.doc.head.kids.length, 1, 'cursor rule added when the drag starts');
  ok(/cursor:\s*ns-resize\s*!important/.test(r.dom.doc.head.kids[0].textContent), 'cursor rule forces the cursor');
  r.dom.fire('pointerup', { clientX: 400, clientY: 320, button: 0 }); eq(r.dom.doc.head.kids.length, 0, 'cursor rule removed at the end');
}
{ // handlers are optional; an inline userSelect value is put back as it was
  const dom = makeDom(); useDom(dom); dom.doc.documentElement.style.userSelect = 'text';
  ok(!throws(() => { KU.drag({ type: 'pointerdown', clientX: 0, clientY: 0, button: 0 }); dom.fire('pointermove', { clientX: 9, clientY: 9 }); dom.fire('pointerup', { clientX: 9, clientY: 9, button: 0 }); }), 'drag without handlers does not throw');
  eq(dom.doc.documentElement.style.userSelect, 'text', 'a previous user-select value is restored exactly');
  timers.advance(1);
}
useDom(null);

// ------------------------------------------------------------------ 5. combo, typing
const key = (o) => Object.assign({ type: 'keydown', metaKey: false, ctrlKey: false, altKey: false, shiftKey: false }, o);
for (const [e, want] of [
  [{ key: 'l', code: 'KeyL', metaKey: true, shiftKey: true }, 'Meta+Shift+L'], [{ key: 'L', code: 'KeyL', metaKey: true, shiftKey: true }, 'Meta+Shift+L'],
  [{ key: 'ArrowLeft', code: 'ArrowLeft', altKey: true }, 'Alt+ArrowLeft'], [{ key: 'b', code: 'KeyB' }, 'B'], [{ key: 'B', code: 'KeyB', shiftKey: true }, 'Shift+B'],
  [{ key: 'Enter', code: 'Enter' }, 'Enter'], [{ key: 'Escape', code: 'Escape' }, 'Escape'], [{ key: ' ', code: 'Space' }, 'Space'], [{ key: ' ', code: 'Space', shiftKey: true }, 'Shift+Space'],
  [{ key: 'ArrowUp', code: 'ArrowUp' }, 'ArrowUp'], [{ key: 'ArrowDown', code: 'ArrowDown', shiftKey: true }, 'Shift+ArrowDown'], [{ key: 'ArrowRight', code: 'ArrowRight', metaKey: true }, 'Meta+ArrowRight'],
  [{ key: '?', code: 'Slash', shiftKey: true }, '?'], [{ key: '/', code: 'Slash' }, '/'], [{ key: '1', code: 'Digit1' }, '1'], [{ key: '0', code: 'Digit0' }, '0'], [{ key: '7', code: 'Numpad7' }, '7'],
  [{ key: 'k', code: 'KeyK', metaKey: true }, 'Meta+K'], [{ key: 'z', code: 'KeyZ', metaKey: true }, 'Meta+Z'], [{ key: 'z', code: 'KeyZ', metaKey: true, shiftKey: true }, 'Meta+Shift+Z'],
  [{ key: '\u00ac', code: 'KeyL', altKey: true }, 'Alt+L'], [{ key: 'Dead', code: 'KeyE', altKey: true }, 'Alt+E'], [{ key: '\u00a1', code: 'Digit1', altKey: true }, 'Alt+1'],
  [{ key: '!', code: 'Digit1', shiftKey: true }, '!'], [{ key: '1', code: 'Digit1', metaKey: true }, 'Meta+1'], [{ key: '!', code: 'Digit1', metaKey: true, shiftKey: true }, 'Meta+Shift+1'],
  [{ key: '?', code: 'Slash', metaKey: true, shiftKey: true }, 'Meta+Shift+/'], [{ key: ',', code: 'Comma', metaKey: true }, 'Meta+,'], [{ key: '{', code: 'BracketLeft', metaKey: true, shiftKey: true }, 'Meta+Shift+['],
  [{ key: 'a', code: 'KeyA', metaKey: true, ctrlKey: true, altKey: true, shiftKey: true }, 'Meta+Ctrl+Alt+Shift+A'], [{ key: 'c', code: 'KeyC', ctrlKey: true }, 'Ctrl+C'],
  [{ key: 'Tab', code: 'Tab', shiftKey: true }, 'Shift+Tab'], [{ key: 'F1', code: 'F1' }, 'F1'], [{ key: 'Backspace', code: 'Backspace', metaKey: true }, 'Meta+Backspace'], [{ key: '\u0434', code: 'KeyL' }, 'L'],
  [{ key: 'Shift', code: 'ShiftLeft', shiftKey: true }, ''], [{ key: 'Meta', code: 'MetaLeft', metaKey: true }, ''], [{ key: 'Control', code: 'ControlLeft', ctrlKey: true }, ''], [{ key: 'Alt', code: 'AltLeft', altKey: true }, ''], [{}, ''],
  [{ key: 'b' }, 'B'], [{ key: 'Enter' }, 'Enter'], // events without a code (older synthetic events)
]) eq(KU.combo(key(e)), want, `combo ${JSON.stringify(e)}`);
ok(/^(Meta\+)?(Ctrl\+)?(Alt\+)?(Shift\+)?[^+]+$/.test(KU.combo(key({ key: 'x', code: 'KeyX', metaKey: true, ctrlKey: true, altKey: true, shiftKey: true }))), 'modifier order is Meta+Ctrl+Alt+Shift+');
for (const [t, want] of [[{ tagName: 'INPUT' }, true], [{ tagName: 'TEXTAREA' }, true], [{ tagName: 'SELECT' }, true], [{ tagName: 'input' }, true], [{ tagName: 'DIV', isContentEditable: true }, true],
  [{ tagName: 'DIV' }, false], [{ tagName: 'BUTTON' }, false], [{ tagName: 'svg' }, false], [{ tagName: 'DIV', isContentEditable: false }, false], [{}, false]]) eq(KU.typing({ target: t }), want, `typing on ${JSON.stringify(t)}`);
eq(KU.typing(null), false, 'typing(null)'); eq(KU.typing({ tagName: 'INPUT' }), true, 'typing accepts an element as well');

// ------------------------------------------------------------------ 6. esc
{
  const st = { menu: true, pop: true, ticket: true, sel: 'NVDA' }; const closed = [];
  const levels = () => [[st.menu, () => { st.menu = false; closed.push('menu'); }], [st.pop, () => { st.pop = false; closed.push('pop'); }], [st.ticket, () => { st.ticket = false; closed.push('ticket'); }], [st.sel, () => { st.sel = null; closed.push('sel'); }]];
  for (const want of ['menu', 'pop', 'ticket', 'sel']) { const n = closed.length; eq(KU.esc(levels()), true, `esc closes ${want}`); eq(closed.length, n + 1, `esc closes exactly one level (${want})`); eq(closed[n], want, 'esc closes the innermost open level'); }
  eq(KU.esc(levels()), false, 'esc returns false when nothing is open'); eq(closed.length, 4, 'esc closed nothing more');
  st.pop = true; st.sel = 'AAPL'; eq(KU.esc(levels()), true, 'esc skips closed levels'); eq(closed[4], 'pop', 'esc closed the popover, not the selection'); eq(st.sel, 'AAPL', 'the selection survives');
  eq(KU.esc([]), false, 'esc of no levels'); eq(KU.esc(), false, 'esc without an argument');
  let hit = 0; eq(KU.esc([null, false, [() => false, () => hit++], [() => true, () => { hit += 10; }], [true, () => { hit += 100; }]]), true, 'esc accepts functions for isOpen and skips empty entries'); eq(hit, 10, 'esc ran only the first open level');
  eq(KU.esc([[0, () => hit++], ['', () => hit++], [null, () => hit++]]), false, 'falsy isOpen values are closed levels'); eq(hit, 10, 'esc ran nothing');
}

// ------------------------------------------------------------------ 7. place
{
  const B = { x: 8, y: 8, w: 1424, h: 884 };
  const inside = (p, s, b) => p.x >= b.x && p.y >= b.y && p.x + s.w <= b.x + b.w && p.y + s.h <= b.y + b.h;
  const anchors = [];
  for (const [x, y] of [[12, 12], [1400, 12], [12, 860], [1400, 860], [706, 436], [706, 12], [706, 860], [12, 436], [1400, 436]]) anchors.push({ x, y, w: 28, h: 28 }); // buttons in the four corners, edges, centre
  for (const [x, y] of [[0, 0], [1440, 0], [0, 900], [1440, 900], [720, 450], [8, 8], [1432, 892], [3, 450], [1437, 450]]) anchors.push({ x, y, w: 0, h: 0 }); // the pointer (context menus)
  anchors.push({ x: 300, y: 52, w: 900, h: 460 }, { x: 0, y: 0, w: 1440, h: 52 }, { x: 1180, y: 60, w: 252, h: 832 }); // large anchors: a chart, the toolbar, an inspector
  const sizes = [{ w: 220, h: 180 }, { w: 320, h: 400 }, { w: 160, h: 36 }, { w: 600, h: 500 }, { w: 28, h: 28 }, { w: 1424, h: 884 }, { w: 240.5, h: 301.5 }];
  const ORIGIN = /^(\d+(\.\d+)?px (0|100%)|(0|100%) \d+(\.\d+)?px)$/;
  for (const a of anchors) for (const s of sizes) for (const side of ['bottom', 'top', 'right', 'left', undefined]) for (const align of ['start', 'center', 'end', undefined]) for (const gap of [undefined, 0, 12]) {
    const p = KU.place(a, s, { side, align, gap }), tag = `place ${JSON.stringify(a)} ${JSON.stringify(s)} ${side}/${align}/${gap}`;
    ok(inside(p, s, B), `${tag}: inside the window, got ${JSON.stringify(p)}`);
    ok(['bottom', 'top', 'right', 'left'].includes(p.side), `${tag}: side`); ok(ORIGIN.test(p.origin), `${tag}: origin "${p.origin}"`);
    const edge = p.side === 'bottom' || p.side === 'top' ? s.w : s.h; ok(p.arrow >= 0 && p.arrow <= edge, `${tag}: arrow ${p.arrow} lies on the popover edge`);
    ok(Number.isInteger(p.x) && Number.isInteger(p.y), `${tag}: whole pixels`); clean(p, tag);
    // when the popover fits beside the anchor on the wanted axis it never covers the anchor, and it keeps its gap
    const g = gap == null ? 6 : gap, V = (side || 'bottom') === 'bottom' || side === 'top';
    const roomA = V ? B.y + B.h - (a.y + a.h + g) : B.x + B.w - (a.x + a.w + g), roomB = V ? a.y - g - B.y : a.x - g - B.x, need = V ? s.h : s.w;
    const anchorInside = a.x >= B.x && a.y >= B.y && a.x + a.w <= B.x + B.w && a.y + a.h <= B.y + B.h;
    if (anchorInside && (roomA >= need || roomB >= need)) {
      const d = p.side === 'bottom' ? p.y - (a.y + a.h) : p.side === 'top' ? a.y - (p.y + s.h) : p.side === 'right' ? p.x - (a.x + a.w) : a.x - (p.x + s.w);
      ok(Math.abs(d - g) <= 0.5, `${tag}: sits ${g} px from the anchor (got ${d})`);
      const wanted = side || 'bottom', wantFits = (wanted === 'bottom' || wanted === 'right' ? roomA : roomB) >= need;
      if (wantFits) eq(p.side, wanted, `${tag}: keeps the wanted side when it fits`);
    }
  }
  const a = { x: 700, y: 400, w: 40, h: 28 }, s = { w: 200, h: 150 };
  eq(KU.place(a, s), { x: 700, y: 434, side: 'bottom', origin: '20px 0', arrow: 20 }, 'place defaults: below, start aligned, 6 px gap');
  eq(KU.place(a, s, { align: 'center' }), { x: 620, y: 434, side: 'bottom', origin: '100px 0', arrow: 100 }, 'place centred');
  eq(KU.place(a, s, { align: 'end' }), { x: 540, y: 434, side: 'bottom', origin: '180px 0', arrow: 180 }, 'place end aligned');
  eq(KU.place(a, s, { side: 'top' }), { x: 700, y: 244, side: 'top', origin: '20px 100%', arrow: 20 }, 'place above');
  eq(KU.place(a, s, { side: 'right' }), { x: 746, y: 400, side: 'right', origin: '0 14px', arrow: 20 }, 'place to the right (arrow kept off the corner)');
  eq(KU.place(a, s, { side: 'left', align: 'center', gap: 10 }), { x: 490, y: 339, side: 'left', origin: '100% 75px', arrow: 75 }, 'place to the left, centred');
  eq(KU.place({ x: 1400, y: 860, w: 28, h: 28 }, { w: 220, h: 180 }).side, 'top', 'bottom-right corner: flips up');
  eq(KU.place({ x: 1400, y: 860, w: 28, h: 28 }, { w: 220, h: 180 }), { x: 1208, y: 674, side: 'top', origin: '206px 100%', arrow: 200 }, 'bottom-right corner: far edges line up');
  eq(KU.place({ x: 12, y: 12, w: 28, h: 28 }, { w: 220, h: 180 }, { side: 'top', align: 'end' }), { x: 12, y: 46, side: 'bottom', origin: '14px 0', arrow: 20 }, 'top-left corner: flips down and lines up the near edges');
  eq(KU.place({ x: 1400, y: 300, w: 28, h: 28 }, { w: 220, h: 180 }, { side: 'right' }).side, 'left', 'right edge: flips left');
  eq(KU.place({ x: 12, y: 300, w: 28, h: 28 }, { w: 220, h: 180 }, { side: 'left' }).side, 'right', 'left edge: flips right');
  eq(KU.place({ x: 900, y: 500, w: 0, h: 0 }, { w: 200, h: 240 }, { gap: 0 }), { x: 900, y: 500, side: 'bottom', origin: '0px 0', arrow: 20 }, 'context menu: top-left corner at the pointer');
  eq(KU.place({ x: 1400, y: 850, w: 0, h: 0 }, { w: 200, h: 240 }, { gap: 0 }), { x: 1200, y: 610, side: 'top', origin: '200px 100%', arrow: 180 }, 'context menu near the bottom-right corner: grows up and to the left of the pointer');
  eq(KU.place({ x: 900, y: 500 }, { w: 200, h: 240 }, { gap: 0 }).x, 900, 'an anchor may be a bare point');
  const b2 = { x: 300, y: 100, w: 500, h: 400 };
  for (const an of [{ x: 300, y: 100, w: 20, h: 20 }, { x: 780, y: 480, w: 20, h: 20 }, { x: 0, y: 0, w: 10, h: 10 }, { x: 1000, y: 800, w: 10, h: 10 }]) for (const side of ['bottom', 'top', 'right', 'left']) ok(inside(KU.place(an, { w: 180, h: 120 }, { side, bounds: b2 }), { w: 180, h: 120 }, b2), `custom bounds ${JSON.stringify(an)} ${side}`);
  const big = KU.place({ x: 700, y: 400, w: 40, h: 28 }, { w: 2000, h: 1200 }); eq([big.x, big.y], [8, 8], 'a popover larger than the window is pinned to its top-left corner'); clean(big, 'oversized place');
  ok(same(KU.place(a, s, { side: 'left', align: 'end' }), KU.place(a, s, { side: 'left', align: 'end' })), 'place is deterministic');
}

// ------------------------------------------------------------------ 8. price
{
  const HELP = 'Type a price, or bid / ask / mid / last, or +1% ...';
  const ctx = { bid: 184.33, ask: 184.37, last: 184.35, tick: 0.01 };
  const P = (t, c) => KU.price(t, c || ctx);
  // every example of the specification
  eq(P('184'), { ok: true, value: 184, note: '' }, "price '184'"); eq(P('184.5'), { ok: true, value: 184.5, note: '' }, "price '184.5'"); eq(P('1,204.50'), { ok: true, value: 1204.5, note: '' }, "price '1,204.50'");
  eq(P('bid'), { ok: true, value: 184.33, note: 'bid 184.33' }, "price 'bid'"); eq(P('ask'), { ok: true, value: 184.37, note: 'ask 184.37' }, "price 'ask' gives the note 'ask 184.37'");
  eq(P('mid'), { ok: true, value: 184.35, note: 'mid 184.35' }, "price 'mid'"); eq(P('last'), { ok: true, value: 184.35, note: 'last 184.35' }, "price 'last'");
  eq(P('+0.5%'), { ok: true, value: 185.27, note: '+0.5% from 184.35' }, "price '+0.5%' gives the note '+0.5% from 184.35'"); eq(P('-1%'), { ok: true, value: 182.51, note: '\u22121% from 184.35' }, "price '-1%'");
  eq(P('+1'), { ok: true, value: 185.35, note: '+1.00 from 184.35' }, "price '+1'"); eq(P('-0.25'), { ok: true, value: 184.1, note: '\u22120.25 from 184.35' }, "price '-0.25'");
  eq(P(''), { ok: false, error: HELP }, 'empty price explains what to type'); eq(P('abc').error, HELP, 'nonsense explains what to type'); eq(P(null).ok, false, 'null is not a price'); eq(P(undefined).ok, false, 'undefined is not a price');
  // ctx.ref replaces last as the reference of a relative move
  eq(P('+1%', Object.assign({ ref: 200 }, ctx)), { ok: true, value: 202, note: '+1% from 200.00' }, 'relative move against ctx.ref'); eq(P('-0.5', Object.assign({ ref: 176.2 }, ctx)).value, 175.7, 'relative amount against ctx.ref');
  // forgiving forms
  for (const [t, v] of [[' 184.5 ', 184.5], ['$184.50', 184.5], ['184.', 184], ['.5', 0.5], ['0.5', 0.5], ['1,204', 1204], ['12,345.6', 12345.6], ['1,234,567.89', 1234567.89], ['184,5', 184.5], ['184,50', 184.5], [184.35, 184.35],
    ['ASK', 184.37], [' Bid ', 184.33], ['a', 184.37], ['b', 184.33], ['m', 184.35], ['l', 184.35], ['la', 184.35], ['+ 0.5 %', 185.27], ['\u22121%', 182.51], ['\u20131%', 182.51], ['+1,5', 185.85],
    ['bid+0.05', 184.38], ['ask-0.02', 184.35], ['ask - 1%', 182.53], ['last+1', 185.35], ['MID + 0.1', 184.45], ['+0%', 184.35], ['+0', 184.35]]) { const r = P(t); ok(r.ok, `price ${JSON.stringify(t)} is accepted`); eq(r.value, v, `price ${JSON.stringify(t)} value`); ok(typeof r.note === 'string', `price ${JSON.stringify(t)} has a note string`); clean(r, 'price ' + t); }
  eq(P('bid+0.05').note, '+0.05 from bid 184.33', 'note of a move from a named price'); eq(P('ask-1%').note, '\u22121% from ask 184.37', 'note of a percent move from a named price');
  eq(P('1,204.50', { last: 1200, tick: 0.01 }).value, 1204.5, 'thousands separators');
  // things that are not prices, each with a plain explanation
  for (const t of ['1,2045', '18,4.5', '1.2.3', '1e3', '--1', '+', '%', 'ask+', 'bidd', 'market', '184 185', '0x10', 'NaN', 'Infinity', '184.5.', '+-1', '5%', '1 204.50', 'bid 184', '184 .5']) { const r = P(t); eq(r.ok, false, `price ${JSON.stringify(t)} is rejected`); ok(typeof r.error === 'string' && r.error.length > 8, `price ${JSON.stringify(t)} explains itself`); ok(!('value' in r) || r.value == null, `price ${JSON.stringify(t)} carries no value`); }
  eq(P('0').error, 'A price has to be above zero', 'zero is not a price'); eq(P('-500').error, 'A price has to be above zero', 'a move below zero is refused'); eq(P('-100%').ok, false, 'minus 100% is refused'); eq(P('0.004').ok, false, 'less than half a tick rounds to zero and is refused');
  eq(P('bid', { last: 184.35 }), { ok: false, error: 'No bid price right now' }, 'a missing bid is explained'); eq(P('mid', { ask: 184.37, last: 184.35 }).error, 'No mid price right now', 'a missing mid is explained');
  eq(P('+1%', {}).error, 'No last price to move from', 'a relative move without a reference is explained'); eq(P('184.5', {}).value, 184.5, 'a plain number needs no context'); eq(KU.price('184.5').value, 184.5, 'ctx is optional');
  // snapped to the tick, without float dust
  eq(P('184.337'), { ok: true, value: 184.34, note: 'rounded to 184.34' }, 'a price between ticks is rounded and says so'); eq(P('184.335').value, 184.34, 'a half tick rounds up');
  eq(P('mid', { bid: 184.36, ask: 184.37, last: 184.36 }).value, 184.37, 'a mid on a half tick rounds up');
  for (const [tick, t, v] of [[0.05, '6842.13', 6842.15], [0.05, '6842.12', 6842.1], [0.25, '6842.3', 6842.25], [0.25, '6842.40', 6842.5], [1, '6842.6', 6843], [0.0001, '0.52345', 0.5235], [0.0001, '0.5', 0.5], [0.005, '24.183', 24.185], [0.1, '24.18', 24.2], [5, '6842', 6840], [0.01, '24.18', 24.18]]) eq(KU.price(t, { tick }).value, v, `price ${t} at tick ${tick}`);
  eq(KU.price('ask', { ask: 0.5231, tick: 0.0001 }).note, 'ask 0.5231', 'notes use the decimals of the tick'); eq(KU.price('ask', { ask: 6842, tick: 1 }).note, 'ask 6,842.00', 'notes use thousands separators and at least two decimals');
  eq(KU.price('+1', { last: 0.5231, tick: 0.0001 }).note, '+1.0000 from 0.5231', 'relative note at a fine tick');
  eq(KU.price('184.5', { tick: 0 }).value, 184.5, 'a missing or zero tick means 0.01'); eq(KU.price('184.5', { tick: -1 }).value, 184.5, 'a negative tick means 0.01');
  // prices around 0.5, 25, 180 and 6800: every form stays on the tick grid and finite
  for (const [last, tick] of [[0.5231, 0.0001], [0.52, 0.01], [24.18, 0.01], [184.35, 0.01], [6842.1, 0.05], [6842.25, 0.25]]) {
    const c = { bid: last - tick, ask: last + tick, last, tick };
    for (const t of ['bid', 'ask', 'mid', 'last', '+0.5%', '-1%', '+1', '+0.25', String(last), '+3.33%', '-0.07%', 'bid+' + tick, 'ask-' + tick]) {
      const r = KU.price(t, c); if (!r.ok) { ok(/above zero/.test(r.error), `price ${t} at ${last}: only a move below zero may fail (${r.error})`); continue; }
      const n = r.value / tick; near(n, Math.round(n), 1e-6, `price ${t} at ${last} is on the tick grid`); ok(r.value > 0, `price ${t} at ${last} is positive`); clean(r, `price ${t} at ${last}`);
      eq(String(r.value).replace(/^\d+\.?/, '').length <= 4, true, `price ${t} at ${last} has no float dust (${r.value})`);
    }
  }
  ok(same(P('+0.5%'), P('+0.5%')), 'price is deterministic'); const frozen = Object.freeze({ bid: 1, ask: 2, last: 1.5, tick: 0.01 }); ok(!throws(() => KU.price('mid', frozen)), 'price does not write to ctx');
}

// ------------------------------------------------------------------ 9. qty and convertQty
{
  const ctx = { position: 600, buyingPower: 382250, entry: 184.35, stop: 172 }, flat = Object.assign({}, ctx, { position: 0 });
  const Q = (t, mode, c) => KU.qty(t, mode, c || ctx);
  // every example of the specification, in every mode
  const want = {
    shares: { '100': 100, '1.5k': 1500, '$5000': 27, '5,000': 5000, '25%': 150 },
    usd: { '100': 100, '1.5k': 1500, '$5000': 5000, '5,000': 5000, '25%': 27652.5 },
    risk: { '100': 100, '1.5k': 1500, '$5000': 5000, '5,000': 5000, '25%': 1852.5 },
  };
  for (const mode of Object.keys(want)) for (const t of Object.keys(want[mode])) { const r = Q(t, mode); ok(r.ok, `qty ${t} in ${mode} is accepted`); eq(r.value, want[mode][t], `qty ${t} in ${mode}`); ok(typeof r.note === 'string', `qty ${t} in ${mode} has a note string`); clean(r, `qty ${t} ${mode}`); }
  eq(Q('25%', 'shares').note, '25% of 600 shares', '25% is of the position when there is one'); eq(Q('25%', 'shares', flat), { ok: true, value: 518, note: '25% of buying power' }, '25% is of buying power when there is no position');
  eq(Q('25%', 'usd', flat), { ok: true, value: 95562.5, note: '25% of buying power' }, '25% of buying power in dollars'); eq(Q('25%', 'risk', flat).value, 6401.94, '25% of buying power as dollars at risk (518.4 shares x 12.35)');
  eq(Q('25%', 'shares', Object.assign({}, ctx, { position: -600 })).value, 150, 'a short position counts by its size'); eq(Q('100%', 'shares').value, 600, '100% of the position'); eq(Q('12.5%', 'shares').value, 75, 'a fractional percentage');
  eq(Q('33%', 'shares', Object.assign({}, ctx, { position: 100 })).value, 33, 'percent of a position gives whole shares'); eq(Q('1%', 'shares', Object.assign({}, ctx, { position: 150 })).value, 1, '1% of 150 shares is one whole share');
  eq(Q('$5000', 'shares').note, '$5,000 at 184.35', 'dollars typed into a share field are converted and explained'); eq(Q('1.5k', 'shares').note, '1,500 shares', 'k is spelled out'); eq(Q('1.5k', 'usd').note, '$1,500', 'k is spelled out in dollars');
  eq(Q('2m', 'usd').value, 2000000, 'm means million'); eq(Q('100', 'shares').note, '', 'a plain number needs no note'); eq(Q('100.7', 'shares'), { ok: true, value: 100, note: '100 shares' }, 'a fraction of a share is dropped and said');
  for (const [t, mode, v] of [[' 1,500 ', 'shares', 1500], ['1.5K', 'shares', 1500], ['+100', 'shares', 100], ['$ 5,000', 'usd', 5000], ['5000.555', 'usd', 5000.56], ['0.5k', 'risk', 500], ['$1k', 'risk', 1000], [250, 'shares', 250], ['1,5k', 'shares', 1500], ['1.5 k', 'shares', 1500], ['25 %', 'shares', 150], ['1,00', 'shares', 1], ['2,5', 'usd', 2.5], ['$2.5k', 'shares', 13]]) eq(Q(t, mode).value, v, `qty ${JSON.stringify(t)} in ${mode}`);
  // errors say what is wrong
  for (const mode of ['shares', 'usd', 'risk']) {
    for (const t of ['', 'abc', '-100', '1.2.3', '$', '%', 'k', '$25%', '1,0000', '10 20', '1 000', 'NaN', '1e3', null, undefined]) { const r = Q(t, mode); eq(r.ok, false, `qty ${JSON.stringify(t)} in ${mode} is rejected`); ok(typeof r.error === 'string' && r.error.length > 8, `qty ${JSON.stringify(t)} in ${mode} explains itself`); }
    eq(Q('0', mode).ok, false, `zero is no quantity (${mode})`); eq(Q('25%', mode, {}).error, 'No position or buying power for a percentage', `a percentage with nothing to take it of (${mode})`);
  }
  eq(Q('$50', 'shares').error, 'That is less than one share', 'too few dollars for one share'); eq(Q('0.4', 'shares').error, 'That is less than one share', 'less than one share');
  eq(Q('$5000', 'shares', {}).error, 'No price yet to size this with', 'dollars to shares without a price'); eq(Q('25%', 'risk', { position: 600, entry: 184.35 }).error, 'Set an entry and a stop first', 'risk needs a stop');
  eq(Q('$5000', 'shares', { last: 100 }).value, 50, 'ctx.last stands in for a missing entry'); eq(KU.qty('100', 'shares').value, 100, 'ctx is optional');
  ok(same(Q('25%', 'risk'), Q('25%', 'risk')), 'qty is deterministic');

  const C = (from, to, v, c) => KU.convertQty(from, to, v, c || ctx);
  eq(C('shares', 'usd', 100), 18435, 'shares → dollars'); eq(C('usd', 'shares', 5000), 27, 'dollars → whole shares (rounded down)'); eq(C('shares', 'risk', 100), 1235, 'shares → dollars at risk');
  eq(C('risk', 'shares', 500), 40, 'risk → shares = floor(risk / |entry − stop|)'); eq(C('usd', 'risk', 5000), 334.96, 'dollars → dollars at risk'); eq(C('risk', 'usd', 500), 7463.56, 'dollars at risk → dollars');
  for (const m of ['shares', 'usd', 'risk']) eq(C(m, m, 123.45), 123.45, `same unit (${m}) is returned as it is`);
  eq(C('risk', 'shares', 500, { entry: 172, stop: 184.35 }), 40, 'a stop above the entry (a short) works the same'); eq(C('usd', 'shares', 18435), 100, 'an exact multiple gives exact shares (no float loss)'); eq(C('risk', 'shares', 1235), 100, 'an exact risk multiple gives exact shares');
  for (const v of [1, 27, 100, 1500, 99999]) { eq(C('usd', 'shares', C('shares', 'usd', v)), v, `shares → dollars → shares keeps ${v}`); eq(C('risk', 'shares', C('shares', 'risk', v)), v, `shares → risk → shares keeps ${v}`); }
  for (const v of [500, 5000, 12345.67]) near(C('risk', 'usd', C('usd', 'risk', v)), v, 0.75, `dollars → risk → dollars keeps ${v} within rounding`);
  eq(C('shares', 'usd', 0), 0, 'zero converts to zero');
  for (const [from, to, c] of [['shares', 'usd', {}], ['usd', 'shares', { entry: 0 }], ['shares', 'risk', { entry: 184.35 }], ['risk', 'shares', { entry: 184.35, stop: 184.35 }], ['usd', 'risk', { stop: 172 }], ['shares', 'usd', undefined]]) eq(KU.convertQty(from, to, 100, c), null, `convert ${from} → ${to} with ${JSON.stringify(c)} is null, not NaN`);
  eq(C('shares', 'usd', NaN), null, 'NaN in gives null'); eq(C('shares', 'usd', -5), null, 'a negative size gives null'); eq(C('shares', 'usd', undefined), null, 'undefined in gives null');
  for (const entry of [0.52, 24.18, 184.35, 6842.1]) for (const d of [0.01, 0.37, 2.5]) for (const v of [1, 50, 12345]) for (const [f, t] of [['shares', 'usd'], ['usd', 'shares'], ['shares', 'risk'], ['risk', 'shares'], ['usd', 'risk'], ['risk', 'usd']]) {
    const r = KU.convertQty(f, t, v, { entry, stop: entry - d }); ok(Number.isFinite(r) && r >= 0, `convert ${f} → ${t} of ${v} at ${entry}/${d} is finite`); if (t === 'shares') ok(Number.isInteger(r), `convert to shares gives whole shares (${r})`);
  }
}

// ------------------------------------------------------------------ 10. step
{
  eq(KU.step(184.35, 1, 0.01), 184.36, 'step up one tick'); eq(KU.step(184.35, -1, 0.01), 184.34, 'step down one tick'); eq(KU.step(184.35, 1, 0.01, true), 184.45, 'step up ten ticks when big'); eq(KU.step(184.35, -1, 0.01, true), 184.25, 'step down ten ticks when big');
  eq(KU.step(184.337, 1, 0.01), 184.34, 'between ticks: up goes to the next tick'); eq(KU.step(184.337, -1, 0.01), 184.33, 'between ticks: down goes to the tick below'); eq(KU.step(184.337, 0, 0.01), 184.34, 'dir 0 only snaps');
  eq(KU.step(184.337, 1, 0.01, true), 184.43, 'between ticks, big: the next tick plus nine'); eq(KU.step(0.01, -1, 0.01), 0.01, 'never below one tick'); eq(KU.step(0.05, -1, 0.01, true), 0.01, 'a big step down stops at one tick'); eq(KU.step(0, -1, 0.25), 0.25, 'zero steps to one tick');
  eq(KU.step(-3, 1, 0.01), 0.01, 'a negative value comes back to one tick'); eq(KU.step('', 1, 0.01), 0.01, 'an empty field counts from zero'); eq(KU.step('184.35', 1, 0.01), 184.36, 'a numeric string is accepted'); eq(KU.step(undefined, -1, 0.05), 0.05, 'undefined counts from zero'); eq(KU.step(NaN, 1, 0.01), 0.01, 'NaN counts from zero');
  eq(KU.step(184.35, 5, 0.01), 184.36, 'dir is a direction, not a count'); eq(KU.step(184.35, -120, 0.01), 184.34, 'a wheel delta works as a direction'); eq(KU.step(184.35, 1), 184.36, 'the tick defaults to 0.01'); eq(KU.step(184.35, 1, 0), 184.36, 'a zero tick means 0.01');
  eq(KU.step(6842.1, 1, 0.05), 6842.15, 'tick 0.05'); eq(KU.step(6842.25, -1, 0.25), 6842, 'tick 0.25'); eq(KU.step(6842, 1, 1, true), 6852, 'tick 1, big'); eq(KU.step(0.5231, 1, 0.0001), 0.5232, 'tick 0.0001'); eq(KU.step(24.18, -1, 0.01, true), 24.08, 'around 25');
  for (const [start, tick] of [[0.5231, 0.0001], [0.52, 0.01], [24.18, 0.01], [184.35, 0.01], [6842.1, 0.05], [6842.25, 0.25], [6842, 1]]) {
    let v = start; const seen = [];
    for (let i = 0; i < 250; i++) { const nx = KU.step(v, 1, tick, i % 7 === 0); ok(nx > v, `step up from ${v} (tick ${tick}) increases`); near((nx - v) / tick, i % 7 === 0 ? 10 : 1, 1e-6, `step up from ${v} moves the right number of ticks`); v = nx; seen.push(v); }
    for (let i = 249; i >= 0; i--) v = KU.step(v, -1, tick, i % 7 === 0);
    eq(v, start, `250 steps up and back down return to ${start} exactly (tick ${tick})`);
    for (const x of seen) { const n = x / tick; near(n, Math.round(n), 1e-6, `stepped value ${x} is on the tick grid`); ok(String(x).length <= 10, `stepped value ${x} has no float dust`); }
  }
  for (let i = 0; i < 40; i++) ok(KU.step(0.03, -1, 0.01, i % 2 === 0) >= 0.01, 'stepping down never goes below one tick');
}

// ------------------------------------------------------------------ 11. keepOrder
{
  const rows = [{ id: 'AMD', v: 3 }, { id: 'NVDA', v: 2 }, { id: 'TSLA', v: 9 }, { id: 'AAPL', v: 1 }], before = JSON.stringify(rows);
  eq(KU.keepOrder(['NVDA', 'AAPL', 'AMD'], rows).map((r) => r.id), ['NVDA', 'AAPL', 'AMD', 'TSLA'], 'rows follow the previous order, new rows come last');
  eq(JSON.stringify(rows), before, 'keepOrder does not change its input'); ok(KU.keepOrder(['NVDA'], rows) !== rows, 'keepOrder returns a new array');
  ok(KU.keepOrder(['NVDA', 'AAPL', 'AMD'], rows)[0] === rows[1], 'keepOrder returns the same row objects (fresh numbers, frozen order)');
  eq(KU.keepOrder(['MSFT', 'NVDA', 'GONE', 'AMD'], rows).map((r) => r.id), ['NVDA', 'AMD', 'TSLA', 'AAPL'], 'ids that left are skipped; several new rows keep their own order');
  eq(KU.keepOrder([], rows).map((r) => r.id), ['AMD', 'NVDA', 'TSLA', 'AAPL'], 'no previous order: unchanged'); eq(KU.keepOrder(null, rows).map((r) => r.id), ['AMD', 'NVDA', 'TSLA', 'AAPL'], 'null previous order: unchanged'); eq(KU.keepOrder(['A'], []), [], 'no rows');
  eq(KU.keepOrder(['b', 'a'], [{ sym: 'a' }, { sym: 'b' }, { sym: 'c' }], (r) => r.sym).map((r) => r.sym), ['b', 'a', 'c'], 'idOf picks the id');
  eq(KU.keepOrder([3, 1, 2], [1, 2, 3, 4], (r) => r), [3, 1, 2, 4], 'ids may be numbers');
  const prev = rows.map((r) => r.id); const resorted = rows.slice().sort((a, b) => a.v - b.v); eq(KU.keepOrder(prev, resorted).map((r) => r.id), prev, 'a re-sorted table keeps its frozen order');
  const many = Array.from({ length: 500 }, (_, i) => ({ id: 'S' + i })); const rev = many.map((r) => r.id).reverse(); eq(KU.keepOrder(rev, many).map((r) => r.id), rev, '500 rows');
}

// ------------------------------------------------------------------ 12. ticker
{
  const T = makeTimers(); useTimers(T);
  let n = 0; const seen = []; const t = KU.ticker((count) => { n++; seen.push(count); });
  eq(T.pending(), 0, 'an untouched ticker owns no timer at all (the board is idle)'); eq(t.running(), false, 'not running before the first poke');
  T.advance(120000); eq(n, 0, 'nothing ticks without a poke');
  t.poke(); eq(t.running(), true, 'poke starts it'); eq(T.intervals(), 1, 'one interval'); T.advance(1499); eq(n, 0, 'no tick before 1500 ms'); T.advance(1); eq(n, 1, 'first tick at 1500 ms');
  T.advance(1500 * 9); eq(n, 10, 'ten ticks after 15 s'); t.poke(); t.poke(); t.poke(); eq(T.intervals(), 1, 'poking again never starts a second interval');
  T.advance(29999); eq(t.running(), true, 'still running 29.999 s after the last poke'); T.advance(2); eq(t.running(), false, 'stops by itself 30 s after the last poke'); eq(T.pending(), 0, 'no timer left after the idle stop');
  const at = n; ok(at === 29 || at === 30, `ticked through the idle window (${at})`); T.advance(600000); eq(n, at, 'no ticks while idle');
  t.poke(); T.advance(1500); eq(n, at + 1, 'a poke after the idle stop starts it again'); t.stop(); eq(t.running(), false, 'stop() stops it'); eq(T.pending(), 0, 'stop() clears every timer'); T.advance(60000); eq(n, at + 1, 'no ticks after stop()');
  ok(!throws(() => { t.stop(); t.stop(); }), 'stop() twice is fine'); eq(seen, seen.map((_, i) => i + 1), 'fn receives the running tick count 1, 2, 3 ...');
  let m = 0; const fast = KU.ticker(() => m++, { every: 200, idle: 1000 }); fast.poke(); T.advance(900); eq(m, 4, 'custom interval'); fast.poke(); T.advance(900); eq(fast.running(), true, 'a poke restarts the idle countdown'); T.advance(101); eq(fast.running(), false, 'custom idle time'); eq(T.pending(), 0, 'custom ticker leaves no timer');
  const a = KU.ticker(() => {}), b = KU.ticker(() => {}); a.poke(); eq(b.running(), false, 'tickers are independent'); a.stop(); eq(T.pending(), 0, 'independent tickers clean up');
}

// ------------------------------------------------------------------ 13. undo
{
  const u = KU.undo(); const done = []; eq(u.list(), [], 'empty queue'); eq(u.take(), false, 'take on an empty queue'); eq(u.take(1), false, 'take of an unknown id'); eq(u.drop(1), false, 'drop of an unknown id');
  const a = u.push({ label: 'Removed NVDA', undo: () => done.push('a') }), b = u.push({ label: 'Deleted alert', undo: () => done.push('b') }), c = u.push({ label: 'Hid column', undo: () => done.push('c'), extra: 7 });
  eq([a, b, c], [1, 2, 3], 'ids count up from 1'); eq(u.list().map((x) => [x.id, x.label]), [[1, 'Removed NVDA'], [2, 'Deleted alert'], [3, 'Hid column']], 'list in the order pushed'); eq(u.list()[2].extra, 7, 'extra fields are kept');
  ok(u.list() !== u.list(), 'list returns a copy'); u.list().pop(); eq(u.list().length, 3, 'changing the copy does not change the queue');
  eq(u.take(b), true, 'take returns true'); eq(done, ['b'], 'take runs the undo'); eq(u.list().map((x) => x.id), [1, 3], 'take removes the entry'); eq(u.take(b), false, 'an entry can be taken only once'); eq(done, ['b'], 'and its undo does not run twice');
  eq(u.drop(a), true, 'drop returns true'); eq(done, ['b'], 'drop does not run the undo'); eq(u.list().map((x) => x.id), [3], 'drop removes the entry'); eq(u.drop(), false, 'drop needs an id');
  const d = u.push({ label: 'Reordered', undo: () => done.push('d') }); eq(d, 4, 'ids are never reused'); eq(u.take(), true, 'take() without an id takes the newest'); eq(done, ['b', 'd'], 'the newest undo ran'); eq(u.take(), true, 'take() again'); eq(done, ['b', 'd', 'c'], 'then the one before'); eq(u.list(), [], 'queue is empty again');
  let inside = -1; const e2 = u.push({ label: 'x', undo: () => { inside = u.list().length; } }); u.take(e2); eq(inside, 0, 'the entry is already gone while its undo runs');
  const u2 = KU.undo(); eq(u2.push({ label: 'other' }), 1, 'queues are independent'); eq(u2.take(1), true, 'an entry without an undo function is still taken');
}

// ------------------------------------------------------------------ 14. with the real data kit, when it exists
const DATA = path.join(__dirname, 'keel-data.js');
let withData = false;
if (fs.existsSync(DATA)) {
  let KD = null; try { KD = new Function(fs.readFileSync(DATA, 'utf8') + '; return KD;')(); } catch (e) { console.log('note: kit/keel-data.js exists but does not load yet (' + e.message + '); data checks skipped'); }
  if (KD && KD.SY && KD.quote) {
    withData = true;
    for (const sym of Object.keys(KD.SY)) {
      const q = KD.quote(sym, 0), tick = (KD.SY[sym] && KD.SY[sym].minTick) || 0.01, ctx = { bid: q.bid, ask: q.ask, last: q.last, tick };
      for (const w of ['bid', 'ask', 'last']) { const r = KU.price(w, ctx); ok(r.ok, `${sym} ${w} parses`); near(r.value, q[w], tick / 2 + 1e-9, `${sym} ${w} equals the quote`); }
      const mid = KU.price('mid', ctx); ok(mid.ok && mid.value >= q.bid - 1e-9 && mid.value <= q.ask + 1e-9, `${sym} mid lies between bid and ask`);
      for (const t of ['+0.5%', '-1%', '+1', '-0.25', String(q.last), KD.fmt ? KD.fmt.n(q.last) : String(q.last)]) { const r = KU.price(t, ctx); ok(r.ok, `${sym} price ${t} parses`); clean(r, `${sym} price ${t}`); }
      eq(KU.step(q.last, 1, tick) > q.last, true, `${sym} steps up from the last price`); near(KU.step(KU.step(q.last, 1, tick), -1, tick), q.last, tick / 2, `${sym} steps back to the last price`);
      if (KD.depth) { const book = KD.depth(sym, 0); for (const lv of book.bids.concat(book.asks)) { const r = KU.price(String(lv.px), ctx); ok(r.ok && Math.abs(r.value - lv.px) < 1e-9, `${sym} depth level ${lv.px} is a valid price on the tick grid`); } }
    }
    const acct = KD.ACCOUNT || {}, bp = acct.buyingPower;
    for (const p of KD.POSITIONS || []) {
      if (!KD.SY[p.sym] || p.right || (p.kind && p.kind !== 'STK')) continue; // stock positions only
      const last = KD.SY[p.sym].last, ctx = { position: p.qty, buyingPower: bp, entry: last, stop: +(last * 0.97).toFixed(2) };
      eq(KU.qty('25%', 'shares', ctx).value, Math.floor(Math.abs(p.qty) * 0.25 + 1e-9), `${p.sym} 25% of the position`);
      eq(KU.qty('100%', 'usd', ctx).value, Math.round(Math.abs(p.qty) * last * 100) / 100, `${p.sym} 100% of the position in dollars`);
      for (const mode of ['shares', 'usd', 'risk']) for (const t of ['100', '1.5k', '$5000', '5,000', '25%']) { const r = KU.qty(t, mode, ctx); ok(r.ok, `${p.sym} qty ${t} in ${mode}`); clean(r, `${p.sym} qty ${t} ${mode}`); }
      if (KD.ticket) { const tk = KD.ticket({ sym: p.sym, side: 'BUY', type: 'LMT', qtyMode: 'risk', risk: 500, entry: ctx.entry, stop: ctx.stop, tif: 'DAY', hours: 'regular', bracket: true }, 0); if (tk && Number.isFinite(tk.shares)) eq(KU.convertQty('risk', 'shares', 500, ctx), tk.shares, `${p.sym} risk sizing agrees with KD.ticket`); }
    }
    for (const sym of Object.keys(KD.SY)) { // dollars → shares the way the data kit's ticket and its order parser size them
      const last = KD.SY[sym].last, ctx = { entry: last, stop: +(last * 0.97).toFixed(2) };
      if (KD.ticket) for (const usd of [1000, 5000, 25000]) { const tk = KD.ticket({ sym, side: 'BUY', type: 'LMT', qtyMode: 'usd', usd, entry: last, stop: ctx.stop, tif: 'DAY', hours: 'regular' }, 0); if (tk && Number.isFinite(tk.shares)) { eq(KU.convertQty('usd', 'shares', usd, ctx), tk.shares, `${sym} $${usd} sizing agrees with KD.ticket`); eq(KU.qty('$' + usd, 'shares', ctx).value || 0, tk.shares, `${sym} typed $${usd} agrees with KD.ticket`); } }
      if (KD.parseOrder) { const po = KD.parseOrder('buy ' + sym.toLowerCase() + ' $5000'); if (po && po.px > 0 && Number.isFinite(po.qty)) eq(KU.qty('$5000', 'shares', { entry: po.px }).value || 0, po.qty, `${sym} $5000 agrees with KD.parseOrder`); }
    }
    if (bp > 0) { const r = KU.qty('25%', 'usd', { buyingPower: bp, entry: 184.35 }); eq(r.value, Math.round(bp * 25) / 100, '25% of the canonical buying power'); }
  }
}

// ------------------------------------------------------------------ done
Object.assign(globalThis, real);
if (fails.length) { console.log(fails.slice(0, 40).map((f) => 'FAIL ' + f).join('\n')); console.log(`${fails.length} of ${checks} checks failed`); process.exit(1); }
console.log(`all passed (${checks} checks)` + (withData ? ' incl. the data kit' : ' (kit/keel-data.js not present: synthetic data only)'));
