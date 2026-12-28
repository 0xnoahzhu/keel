// The page of one result card (`PLAN.md` `A61`), out of the approved design (cards.js, fit.js and hold.js of the prototype). One page is one style: its
// drawing stands in the template #card, what belongs to it alone in #style (docs/dev/cards/build.py). Keel sends the texts and numbers;
// here the sizes are measured, the drawing is worked out from the numbers and the holes are filled. Nothing is loaded from anywhere.
(() => {
'use strict';
const M = '\u2212', group = s => s.replace(/\B(?=(\d{3})+$)/g, ','), F = {n: (v, d) => {const [a, b] = Number(v).toFixed(d).split('.'); return group(a) + (b ? '.' + b : '');}};
const KU = {cx: (...a) => a.filter(Boolean).join(' ')}, sign = v => (v > 0 ? '+' : v < 0 ? M : ''), n2 = v => F.n(Math.abs(v), 2);
// the price of a share: under a dollar with up to four digits, as Keel writes it
const np = v => (Math.abs(v) < 1 ? F.n(Math.abs(v), 4).replace(/(\.\d\d\d*?)0+$/, '$1') : n2(v));
// The sizes of a style, for values longer than the ones its board was drawn with. field: 'weight size family width [letter spacing, px or em]'.
// A text wider than its width gets a smaller size, all labels of a card the same one, all values too. width may be [gain, loss].
// words: {w: width of a line, s: size, min, n: most lines, lh: line height as a factor or px of one line, f: family, wt: weight}; vertical styles count the height as w.
const FONT = {R: '"Arial Rounded MT Bold",ui-rounded,"PingFang SC",system-ui', P: '-apple-system,"PingFang SC",system-ui', S: '"Songti SC","STSong",Georgia,serif', C: 'Superclarendon,Rockwell,Georgia,"Songti SC",serif', N: 'Menlo,ui-monospace,"PingFang SC",monospace', O: 'Optima,"Songti SC","PingFang SC",system-ui', B: '"Bodoni 72",Didot,"Songti SC",serif', K: 'Baskerville,"Songti SC",serif', H: '"Helvetica Neue","PingFang SC",sans-serif', T: '"Bradley Hand","Hannotate SC","Kaiti SC",cursive', M: '"Marker Felt","Hannotate SC",cursive', A: '"Hannotate SC","Marker Felt",cursive', W: '"Noteworthy","Hannotate SC",cursive', Y: '"Chalkboard SE","PingFang SC",system-ui', V: '"Avenir Next","PingFang SC",system-ui', G: 'Optima,"PingFang SC",system-ui'};
const FIT0 = {title: '700 30 R 230', sub: '500 14 P 230', pct: '800 104 R 400 -.03em', l: '500 12.5 P 125', v: '700 20 R 125', words: {w: 180, s: 20, min: 11, n: 2, lh: 1.35, f: 'R', wt: 700}};
// 5: the mast stands 124 to the right of the name.
const FIT = {
1: {row: 316, gap: 10, title: '700 22 R 205', sub: '400 14 P 316', pct: '700 84 R 322 -3px', l: '400 12 P 135', v: '600 19 R 135', words: {beside: ['span', '400 13 P', 416, 14], s: 24, min: 13, n: 2, lh: 1.25, f: 'R', wt: 700, ls: .5}},
2: {chip: 'below', title: '800 31 R 144', sub: ['600 14 P 126', '600 14 P 124'], pct: '800 94 R 380 -1px', l: '500 12.5 P 122', v: '700 21 R 120', words: {w: 122, s: 25, min: 12, n: 3, lh: 1.44, tall: 80, f: 'R', wt: 700}},
3: {chip: 'below', title: '800 32 R 158', sub: '500 14 P 150', pct: '800 78 R 256 -1.5px', l: '500 12.5 P 118', v: '700 29 R 106', d: '400 12.5 P 180', h3: '600 14 P 170', qk: '500 12.5 P 88', qty: '700 22 R 88', words: {w: 180, off: 112, s: 20, min: 11, n: 2, lh: 1.25, f: 'R', wt: 600}},
4: {row: 416, gap: 9, title: '700 28 R 260 .01em', sub: '400 15 P 400', pct: ['800 127 R 412 -.045em', '800 135 R 412 -.045em'], lh: [127, 135], l: '500 12.5 P 110', v: '700 20 R 110', h3: '500 13 P 148', words: {w: [128, 165], s: 34, min: 14, n: 3, lh: 1.28, f: 'R', wt: 700, ls: .7}},
5: {title: '800 32 R 256 .01em', sub: ['600 13 P 123', '600 13 P 230'], h3: '600 14 R 122', l: '400 12 P 122', v: '700 20 R 122', d: '500 12 R 122', words: {w: [120, 134], s: 17, min: 11, n: 2, lh: 1.25, f: 'P', wt: 600}},
6: {title: '900 30 S 330', sub: '700 14 S 330', pct: '900 106 S 338 -.03em', l: '700 12 S 138', v: '900 20 S 138', words: {w: [150, 190], s: 22, min: 12, n: 2, lh: [24, 1.15], f: 'S', wt: 900, ls: .9}},
7: {title: '800 30 R 210 .01em', sub: '600 14 R 124', pct: '800 106 R 404 -.035em', l: '500 12.5 R 130', v: '700 21 R 138', words: {w: [146, 184], s: 21, min: 12, n: 2, lh: [40, 1.25], f: 'P', wt: 700, ls: 1.7}},
8: {row: 416, gap: 8, title: '900 19 C 280', sub: '700 13.5 S 416', pct: '900 116 C 412 -.03em', l: '700 12 S 80', v: '900 17 C 80', qty: '900 17 C 118', wide: 126, words: {beside: ['amt', '900 16.5 C', 370, 14], s: 21, min: 12, n: 1, lh: [26, 1.2], f: 'S', wt: 900}},
9: {title: '800 29 R 236', sub: '400 14 P 236', pct: '800 116 R 416 -.045em', l: '400 12 P 130', v: '700 20 R 132', words: {w: [152, 178], s: [23, 25], min: 13, n: [3, 2], lh: 1.3, f: 'R', wt: 800}},
10: {title: '700 20 N 246', sub: '400 13 N 380', pct: '700 114 N 410 -.04em', l: '400 13.5 N 82', v: '400 16 N 112', words: {w: 372, s: 18, min: 13, n: 1, lh: [28, 1.3], f: 'N', wt: 600}},
11: {title: '700 31 R 186', sub: '500 14 P 190', pct: '800 94 R 360 -.02em', l: '500 12.5 P 122', v: '700 20 R 122', mid: '700 24 R 110', words: {w: 112, s: 20, min: 12, n: 3, lh: 1.3, f: 'R', wt: 700}},
12: {chip: 'own', title: '800 33 R 220 .2px', sub: ['700 15 R 246', '700 15 R 178'], pct: '900 74 R 400 -3px', l: '600 14 R 128', v: '800 18 R 128', words: {w: 340, s: 14, min: 11, n: 1, lh: 1.36, f: 'R', wt: 600},
  'is-mid': {title: '800 25 R 160 .2px', pct: '900 66 R 400 -2.6px'}, 'is-long': {title: '800 19 R 270', pct: '900 50 R 392 -2.2px'}},
13: {chip: 'own', title: '700 30 R 290', sub: '400 15 P 400', pct: '800 116 R 418 -.035em', l: '600 12 O 124', v: '700 19 O 124', words: {w: 374, s: 18, min: 12, n: 1, lh: 1.28, f: 'O', wt: 700, ls: .36}},
14: {chip: 'own', title: '800 31 R 290 .2px', sub: '600 14 R 400', pct: '900 94 R 384 4px', l: '600 12.5 R 132', v: '800 20 R 132', words: {w: 280, s: [18, 16.5], min: 11, n: 1, lh: 1.4, f: 'R', wt: 700}},
};
// the twelve quiet ones (calm.py)
Object.assign(FIT, {
15: {row: 356, gap: 9, title: '700 26 P 300', sub: '400 13.5 P 300', pct: '600 88 P 416 -.042em', l: '400 12 P 150', v: '600 21 P 150', h3: '600 13.5 P 130'},
16: {chip: 'own', title: '600 25 P 230 .02em', sub: '400 13.5 P 300', pct: '500 92 P 412 -.042em', l: '400 12 P 132', v: '600 20 P 132'},
17: {chip: 'own', title: '700 26 P 230', sub: '400 13.5 P 220', pct: '300 96 P 410 -.045em', l: '400 14 P 160', v: '600 19 P 200'},
18: {chip: 'own', title: '700 25 P 230', sub: '400 13.5 P 300', pct: '600 88 P 414 -.042em', l: '400 12 P 118', v: '600 19 P 118'},
19: {chip: 'own', title: '600 29 K 230 .02em', sub: '400 13.5 K 300', pct: '400 96 K 420 -.03em', l: '400 12.5 K 134', v: '600 22 K 134'},
20: {chip: 'own', title: '700 35 B 240 .05em', sub: '400 14.5 B 330', pct: '700 84 B 336 -.02em', l: '400 12.5 B 110', v: '700 19.5 B 110'},
21: {chip: 'own', title: '600 25 P 230', sub: '400 13.5 P 300', pct: '300 92 P 420 -.045em', l: '400 12 P 140', v: '600 20 P 140'},
22: {chip: 'own', title: '700 27 H 230', sub: '400 13.5 H 300', pct: '700 100 H 412 -.055em', l: '400 12 H 126', v: '700 21 H 126'},
23: {chip: 'own', title: '700 25 P 230', sub: '400 13.5 P 300', pct: '500 92 P 420 -.045em', l: '400 12 P 140', v: '600 20 P 140'},
24: {chip: 'own', title: '700 25 P 230', sub: '400 13.5 P 300', pct: '500 92 P 420 -.045em', l: '400 12 P 140', v: '600 20 P 140'},
29: {chip: 'own', title: '600 25 V 230', sub: '400 13.5 V 300', pct: '500 92 V 420 -.045em', l: '400 12 V 140', v: '600 20 V 138'},
30: {chip: 'own', title: '700 26 G 230 .02em', sub: '400 14 G 300', pct: '700 100 G 410 -.02em', l: '400 12.5 G 132', v: '700 20 G 132'},
25: {row: 372, gap: 9, title: '800 27 R 200 .3px', sub: '600 14 R 250', pct: '900 106 R 408 -3.5px', l: '600 14 R 106', v: '800 17 R 116', d: '500 12 R 126', words: {w: 404, s: 19, min: 13, n: 1, lh: 1.3, f: 'T', wt: 700}},
26: {chip: 'own', title: '400 34 M 244 .5px', sub: '700 15.5 T 180', pct: '700 88 A 310 -2px', l: '700 14.8 T 86', v: '700 18 W 84', d: '700 13.5 T 104', words: {w: 156, s: 19, min: 12, n: 2, lh: 1.28, f: 'T', wt: 700}},
27: {chip: 'own', title: '800 27 R 190', sub: '600 13.5 P 300', pct: '900 91 R 386 -.5px', l: '500 12.5 P 128', v: '800 18 R 126', mid: '800 20 R 126', d: '500 12 P 128', words: {w: 136, s: 17.5, min: 11, n: 2, lh: 1.22, f: 'Y', wt: 700}},
28: {chip: 'own', title: '700 27 R 300 .02em', sub: '500 14.5 R 416', pct: '700 119 R 404 -.035em', l: '500 12.5 R 134', v: '700 19 R 134', d: '500 12 R 134', words: {w: 416, s: 19.5, min: 13, n: 1, lh: 1.33, f: 'S', wt: 700, ls: .8}},
});
// the digits of style 5, twelve pixels wide, as its board draws them (the board has only the ones of +19.9% and −7.6%)
const PX = {
'+': ['..........', '..........', '..........', '...####...', '...####...', '...####...', '##########', '##########', '##########', '##########', '...####...', '...####...', '...####...'],
'−': [...Array(6).fill('..........'), '##########', '##########', '##########'],
0: ['..########..', '.##########.', '############', ...Array(9).fill('####....####'), '############', '.##########.', '..########..'],
1: ['...####', '..#####', '.######', '#######', '#######', '#######', ...Array(9).fill('...####')],
2: ['..########..', '.##########.', '############', '####....####', '........####', '........####', '......######', '....#######.', '..#######...', '.######.....', '#####.......', '####........', '############', '############', '############'],
3: ['..########..', '.##########.', '############', '####....####', '........####', '........####', '....#######.', '....######..', '....#######.', '........####', '........####', '####....####', '############', '.##########.', '..########..'],
4: ['.......####.', '......#####.', '.....######.', '....#######.', '...########.', '..####.####.', '.####..####.', '####...####.', '############', '############', '############', '.......####.', '.......####.', '.......####.', '.......####.'],
5: ['############', '############', '############', '####........', '####........', '##########..', '###########.', '############', '........####', '........####', '........####', '####....####', '############', '.##########.', '..########..'],
6: ['..########..', '.##########.', '############', '####....####', '####........', '##########..', '###########.', '############', '####....####', '####....####', '####....####', '####....####', '############', '.##########.', '..########..'],
7: ['############', '############', '############', '############', '........####', '........####', '.......####.', '.......####.', '......####..', '......####..', '.....####...', '.....####...', '....####....', '....####....', '....####....'],
8: ['..########..', '.##########.', '############', '####....####', '####....####', '############', '.##########.', '.##########.', '############', '####....####', '####....####', '####....####', '############', '.##########.', '..########..'],
9: ['..########..', '.##########.', '############', '####....####', '####....####', '####....####', '####....####', '############', '.###########', '..##########', '........####', '####....####', '############', '.##########.', '..########..'],
'.': [...Array(11).fill('....'), '####', '####', '####', '####'],
',': [...Array(11).fill('....'), '####', '####', '####', '####', '..##', '.##.'],
'%': ['.####.....###.', '######....###.', '##..##...###..', '##..##...###..', '######..###...', '.####...###...', '.......###....', '......###.....', '......###.....', '.....###......', '.....###.####.', '....###.######', '....###.##..##', '...###..######', '...###...####.'],
};
// hold: the card follows the pointer like a real one in the hand. A spring carries --hx, --hy, --hu and --hd; nothing is drawn anew by the component.
const HOLD = (() => {
  const S = new WeakMap(), K = ['x', 'y', 'u', 'd'];
  // Exact paper-thin extruded edge behind a square card so the corners of the front and edge meet with no gap or notch.
  const edgePoints = (ex, ey) => {
    const W = 480, H = 680, d = 2, e = 0.02;
    const rx = Math.abs(ex) >= e, ry = Math.abs(ey) >= e;
    if (!rx && !ry) return '';
    const p = (...a) => a.map(([x, y]) => x.toFixed(2) + ',' + y.toFixed(2)).join(' ');
    if (rx && !ry) return ex > 0
      ? p([W, 0], [W + ex, 0], [W + ex, H], [W, H], [W - d, H - d], [W - d, d])
      : p([0, 0], [ex, 0], [ex, H], [0, H], [d, H - d], [d, d]);
    if (!rx && ry) return ey > 0
      ? p([0, H], [0, H + ey], [W, H + ey], [W, H], [W - d, H - d], [d, H - d])
      : p([0, 0], [0, ey], [W, ey], [W, 0], [W - d, d], [d, d]);
    if (ex > 0 && ey > 0) return p([W, 0], [W + ex, ey], [W + ex, H + ey], [ex, H + ey], [0, H], [d, H - d], [W - d, H - d], [W - d, d]);
    if (ex < 0 && ey > 0) return p([0, 0], [ex, ey], [ex, H + ey], [W + ex, H + ey], [W, H], [W - d, H - d], [d, H - d], [d, d]);
    if (ex > 0 && ey < 0) return p([0, 0], [ex, ey], [W + ex, ey], [W + ex, H + ey], [W, H], [W - d, H - d], [W - d, d], [d, d]);
    return p([W, 0], [W + ex, ey], [ex, ey], [ex, H + ey], [0, H], [d, H - d], [d, d], [W - d, d]);
  };
  // A203: the four numbers go to the outer box and to the pieces that move with them, never to the card itself: every write to the card
  // drew the whole card anew, with every filter in it. The card declares them as 0, so nothing inherits them from the outer box.
  const MOVING = ['.hold-g', '.hold-s', '.hold-f', '.h-near', ...(JSON.parse(document.getElementById('style').textContent).tilt || [])].join(',');
  const pieces = new WeakMap();
  const movingOf = (el) => { let p = pieces.get(el); if (!p) pieces.set(el, p = [...el.querySelectorAll(MOVING)].filter((x) => x !== el)); return p; };
  const set = (el, s) => {
    const wrap = el.classList.contains('hold-sq') ? el.parentElement : null, moving = movingOf(el);
    K.forEach((k) => {
      const v = s[k].toFixed(4);
      if (wrap) wrap.style.setProperty('--h' + k, v);
      moving.forEach((m) => m.style.setProperty('--h' + k, v));
    });
    if (wrap) {
      const poly = wrap.querySelector('.hold-edge polygon');
      if (poly) poly.setAttribute('points', edgePoints(s.x * 1.2, s.y * 1.0));
    }
  };
  const of = (el) => { let s = S.get(el); if (!s) S.set(el, s = { x: 0, y: 0, u: 0, d: 0, v: { x: 0, y: 0, u: 0, d: 0 }, to: { x: 0, y: 0, u: 0, d: 0 }, on: false, at: 0, box: null }); return s; };
  function step(el, s, now) {
    if (!s.on || document.body.classList.contains('still') || document.body.classList.contains('asleep')) { s.on = false; s.at = 0; return; }
    const dt = Math.min(0.03, s.at ? (now - s.at) / 1000 : 0.016), back = !s.to.u; s.at = now;
    const k = back ? 95 : 190, c = back ? 10.5 : 25; let far = 0;                // on the way back it swings out a little, like something that has weight
    K.forEach((a) => { s.v[a] += (k * (s.to[a] - s[a]) - c * s.v[a]) * dt; s[a] += s.v[a] * dt; far += Math.abs(s.to[a] - s[a]) + Math.abs(s.v[a]) * 0.05; });
    if (far < 0.004) { K.forEach((a) => { s[a] = s.to[a]; s.v[a] = 0; }); s.on = false; s.at = 0; } else requestAnimationFrame((n) => step(el, s, n));
    set(el, s);
  }
  const go = (el, to) => { const s = of(el); Object.assign(s.to, to); if (!s.on) { s.on = true; s.at = 0; requestAnimationFrame((n) => step(el, s, n)); } };
  const lim = (v) => Math.max(-1, Math.min(1, v));
  const move = (e) => { const el = e.currentTarget, s = of(el); if (!s.box) s.box = el.getBoundingClientRect(); const b = s.box; go(el, { x: lim(((e.clientX - b.left) / b.width) * 2 - 1), y: lim(((e.clientY - b.top) / b.height) * 2 - 1), u: 1 }); };
  return {
    in: (e) => { of(e.currentTarget).box = null; move(e); }, move,
    out: (e) => { of(e.currentTarget).box = null; go(e.currentTarget, { x: 0, y: 0, u: 0, d: 0 }); },
    down: (e) => go(e.currentTarget, { d: 1 }), up: (e) => go(e.currentTarget, { d: 0 }),
    // the same card drawn anew stays as it is held
    take: (from, to) => {const s = S.get(from); if (!s) return; const t = {...s, v: {...s.v}, to: {...s.to}, on: false, at: 0, box: null}; S.set(to, t); set(to, t); if (s.on) go(to, {});},
    // parts of it were drawn anew: they are held as the rest
    renewed: (el) => { pieces.delete(el); const s = S.get(el); if (s) set(el, s); },
    // reset immediately to flat for a still export, halting any running spring
    flat: (el) => {
      const s = of(el), wrap = el.classList.contains('hold-sq') ? el.parentElement : null;
      K.forEach((a) => { s[a] = 0; s.v[a] = 0; s.to[a] = 0; });
      s.on = false; s.at = 0; s.box = null;
      K.forEach((k) => { if (wrap) wrap.style.removeProperty('--h' + k); movingOf(el).forEach((m) => m.style.removeProperty('--h' + k)); });
      const poly = wrap && wrap.querySelector('.hold-edge polygon');
      if (poly) poly.setAttribute('points', '');
    },
    tilt: (el, x, y, u = 1, d = 0) => {
      const s = of(el);
      Object.assign(s, { x: lim(x), y: lim(y), u: Math.max(0, Math.min(1, u)), d: Math.max(0, Math.min(1, d)), on: false, at: 0 });
      Object.assign(s.to, { x: s.x, y: s.y, u: s.u, d: s.d });
      K.forEach((a) => { s.v[a] = 0; });
      set(el, s);
    },
    // one place on its way round, for a moving picture: f from 0 to 1 closes the circle
    pose: (el, f, m = 1) => { const a = f * 2 * Math.PI, s = of(el); Object.assign(s, { x: 0.82 * Math.sin(a) * m, y: 0.55 * Math.sin(a + 1.15) * m, u: m, d: 0 }); set(el, s); },
  };
})();
// ---- the sizes: a text is measured with the font of its style (fit.js)
let CV = null; const WID = new Map();
const width = (txt, wt, fam, s = 100) => { // the width in units of the font size; s: the size it is drawn in, for macOS sets small letters wider apart than large ones
  const k = wt + fam + s + '|' + txt; let w = WID.get(k);
  if (w == null) {if (!CV) CV = typeof document !== 'undefined' && document.createElement('canvas').getContext('2d'); if (!CV) w = txt.length * .6; else {CV.font = wt + ' ' + s + 'px ' + FONT[fam]; w = CV.measureText(txt).width / s;} if (WID.size > 3000) WID.clear(); WID.set(k, w);}
  return w;
};
const spec = (s, i) => {const x = (Array.isArray(s) ? s[i] : s).split(' '), ls = x[4] || '0'; return {wt: x[0], s: +x[1], f: x[2], w: +x[3], ls: parseFloat(ls), em: /em$/.test(ls)};};
const wide = (p, txt, s) => width(txt, p.wt, p.f, s) * s + txt.length * (p.em ? p.ls * s : p.ls);
const sizeFor = (p, txt, max) => {const m = max || p.w; let s = p.s, w; while (s > 8 && (w = wide(p, txt, s)) > m) s = Math.max(8, Math.min(Math.round(s * 10 - 1), Math.floor(s * m / w * 10)) / 10); return s;};
// the words: as large as they fit, broken after a comma or a full stop when there is one, else between two words or two Chinese characters
const NOSTART = /[\uff0c\u3002\uff01\uff1f\u3001\uff1a\uff1b,.!?:;)\uff09\u300d\u201d\u2019…]/, HAN = /[\u2e80-\u9fff\uff00-\uffef]/;
const breaks = txt => {const o = []; for (let i = 1; i < txt.length; i++) {const a = txt[i - 1], b = txt[i]; if (NOSTART.test(b) || b === ' ') continue; if (a === ' ') o.push([i, /[\uff0c\u3002\uff01\uff1f\u3001,.!?;:]/.test(txt[i - 2] || '') ? 0 : 1]); else if (/[\uff0c\u3002\uff01\uff1f\u3001\uff1b\uff1a]/.test(a)) o.push([i, 0]); else if (HAN.test(a) && HAN.test(b)) o.push([i, 2]);} return o;};
const lines = (txt, n, fits, soft) => { // the best way to break txt into n lines that fit, or null
  const B = breaks(txt).filter(b => !soft || !b[1]), cut = (a, b) => txt.slice(a, b).trim(); let best = null;
  const go = (from, left, bad, out) => {
    if (left === 1) {const l = cut(from), all = out.concat(l), ws = all.map(fits); if (!l || ws.some(w => w < 0)) return; const cost = bad * .25 + (Math.max(...ws) - Math.min(...ws)); if (!best || cost < best.cost) best = {cost, all}; return;}
    B.forEach(([i, c]) => {if (i <= from) return; const l = cut(from, i); if (l && fits(l) >= 0) go(i, left - 1, bad + c, out.concat(l));});
  };
  go(0, n, 0, []); return best && best.all;
};
const words = (W, txt, i, off) => {
  const pick = v => (Array.isArray(v) ? v[i] : v), p = {wt: W.wt, f: W.f, ls: W.ls || 0, em: false}, w = pick(W.w) + (off || 0), s0 = pick(W.s), most = pick(W.n) || 1;
  // a break after a comma is worth a size a little smaller
  for (const soft of [1, 0]) for (let s = s0; !soft || s >= Math.max(W.min, s0 * .78); s -= s > 16 ? 1 : .5) {
    const fits = l => {const x = wide(p, l, s); return x <= w ? x / w : -1;};
    for (let n = 1; n <= most; n++) {const L = s < W.min || (n > 1 && W.tall && n * s * W.lh > W.tall) ? null : n === 1 ? (fits(txt) >= 0 ? [txt] : null) : lines(txt, n, fits, soft); if (L) return {s, L};}
    if (!soft && s < W.min) return {s: Math.max(8, Math.floor(s0 * w / wide(p, txt, s0) * 10) / 10), L: [txt]};
  }
};
// the number of style 5 in its own pixels: three outlines (the light upper edge, the digit, its shadow)
const pixels = txt => {
  const ch = [...txt].filter(c => PX[c]), W = ch.reduce((a, c) => a + PX[c][0].length + 2, -2), on = new Set(); let x = 0;
  ch.forEach(c => {PX[c].forEach((r, y) => [...r].forEach((v, i) => {if (v === '#') on.add(x + i + ',' + y);})); x += PX[c][0].length + 2;});
  const path = L => {const m = {}; L.forEach(([a, b]) => (m[b] = m[b] || []).push(a)); let d = ''; for (const y in m) {const r = m[y].sort((p, q) => p - q); for (let i = 0; i < r.length;) {let j = i; while (r[j + 1] === r[j] + 1) j++; d += 'M' + r[i] + ' ' + y + 'h' + (j - i + 1) + 'v1h-' + (j - i + 1) + 'z'; i = j + 1;}} return d || 'M0 0';};
  const all = [...on].map(q => q.split(',').map(Number)), k = W <= 92 ? 1 : W * .75 <= 92 ? .75 : .5, q4 = v => Math.round(v * 4) / 4;
  return {hi: path(all.filter(([a, b]) => !on.has(a + ',' + (b - 1)))), mid: path(all.filter(([a, b]) => on.has(a + ',' + (b - 1)))), low: path(all.filter(([a, b]) => !on.has(a + ',' + (b + 1))).map(([a, b]) => [a, b + 1])), at: 'translate(' + (k === 1 ? Math.floor(60 - W / 2) : q4(60 - Math.floor(W * k / 2 * 4) / 4)) + ' ' + q4(108 + 7.5 * (1 - k)) + ') scale(' + k + ')'};
};
// style 12 has one plate for the symbol, its sign and the number: in one row, smaller, or in two
const plate = (t, p, chip) => {const w = (x, k, s, ls) => width(x, k, 'R') * s + x.length * ls, fits = (a, b, ls) => Math.max(w(t, 800, a, .2), chip) + 14 + w(p, 900, b, ls) <= 400; return fits(33, 84, -3.5) ? '' : fits(26, 71, -3) ? 'is-mid' : 'is-long';};
// ---- the quiet styles (15 to 24, 29 and 30, calm.py): their pictures are worked out from the numbers of the card
const rnd = s => {let h = 2166136261; for (const c of String(s)) h = Math.imul(h ^ c.charCodeAt(0), 16777619); return () => {h = h + 0x6D2B79F5 | 0; let t = Math.imul(h ^ h >>> 15, 1 | h); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296;};};
// The candles come from Keel, [open, high, low, close] of each day or of a few days. A path without them is a sum that grows trade by trade.
const steps = (V, n) => {const at = f => {const x = f * (V.length - 1), i = Math.min(V.length - 2, Math.floor(x)); return V[i] + (V[i + 1] - V[i]) * (x - i);}; return Array.from({length: n + 1}, (_, i) => at(i / n));};
const ribs = V => V.slice(1).map((v, i) => [V[i], Math.max(V[i], v), Math.min(V[i], v), v]);
const few = v => {const a = Math.abs(v); return (v < 0 ? M : v > 0 ? '+' : '') + (a >= 1e6 ? +(a / 1e6).toFixed(2) + 'M' : a >= 1e4 ? +(a / 1e3).toFixed(1) + 'K' : F.n(a, a < 10 && a % 1 ? 1 : 0));};
// shy: the amount is switched off, so the picture must not tell it either (axis and tags of a chart that is drawn in dollars)
const geo = (n, c, shy, free = 0) => { // free: rows that style 17 leaves out, its chart takes their place
  if ([16, 20, 22, 23, 24].includes(n)) return {};
  const r1 = v => Math.round(v * 10) / 10, NO = 'M0 0', val = c.pct === null ? c.amt : c.pct, deep = Math.min(1, Math.log1p(Math.abs(c.pct === null ? 30 : val)) / Math.log1p(100));
  if (n === 21) {const y = val < 0 ? 340 + 8 + 60 * deep : 340 - 40 - 74 * deep; return {sun: 'top:' + r1(y - 44) + 'px', gl: 'top:' + r1(Math.min(y, 344) - 180) + 'px'};}
  const price = !!c.prices, B = c.path && c.path.bars && c.path.bars.length ? c.path.bars : null, base = c.path ? c.path.a : 0, V = B ? [base].concat(B.slice(0, -1).map(b => b[3]), c.path.b) : c.path ? [base, c.path.b] : c.cum && c.cum.length > 1 ? c.cum : [0, c.amt], end = V[V.length - 1];
  let K = B || ribs(V); if (n === 18 && K.length < 5) K = ribs(steps(V, 5));
  const all = n === 17 || (n === 15 && !price) ? V : K.map(b => b[1]).concat(K.map(b => b[2])), lo0 = Math.min(base, end, ...all), hi0 = Math.max(base, end, ...all), flat0 = hi0 - lo0 < 1e-6;
  const lo = flat0 ? lo0 - 1 : lo0, hi = flat0 ? hi0 + 1 : hi0, sp = hi - lo || 1, on = (t, b) => v => r1(b - (v - lo) / sp * (b - t)), line = (x0, x1, y) => 'M' + V.map((v, i) => r1(x0 + (x1 - x0) * i / (V.length - 1)) + ',' + y(v)).join('L');
  if (n === 29 || n === 30) { // the result day by day, so it climbs for a gain, also of a short sale
    const s = (end - base) * c.amt < 0 ? -1 : 1, U = V.map(v => (v - base) * s), L = U.length - 1, e = U[L], R = Math.max(Math.abs(e), .55 * Math.max(...U.map(Math.abs))) || 1, at = f => {const q = f * L, i = Math.min(L - 1, Math.floor(q)); return U[i] + (U[i + 1] - U[i]) * (q - i);};
    if (n === 30) {const A = 70 + 104 * deep, y = v => r1(Math.max(124, Math.min(354, 240 - A * (v - e / 2) / R))), ya = y(0), yb = y(e); return {ya, yb, ln: 'M0,' + ya + 'H33M44,' + ya + 'L' + U.map((v, i) => r1(44 + 397.5 * i / L) + ',' + y(v)).slice(1).join('L') + 'H480'};}
    // furrows of a rake: the same smooth line eleven points apart; the stones lie on the one in the middle
    const A = 30 + 84 * deep, k = 8, avg = f => {let a = 0, w = 0; for (let j = -5; j <= 5; j++) {const q = f + j * .026; if (q >= 0 && q <= 1) {a += at(q); w++;}} return a / w;}, y = v => Math.max(168, Math.min(342, 254 - A * (v - e / 2) / R)), P = [[-60, y(0)], [20, y(0)], [104, y(0)]];
    for (let i = 1; i < k; i++) P.push([104 + 250 * i / k, y(avg(i / k))]); P.push([354, y(e)], [440, y(e)], [540, y(e)]);
    for (let q = 0; q < 2; q++) {const Y = P.map(p => p[1]); P.forEach((p, i) => {if (i && i < P.length - 1) p[1] = (Y[i - 1] + 2 * Y[i] + Y[i + 1]) / 4;});} const s1 = P[2][1], s2 = P[k + 2][1];
    let ln = ''; for (let d = -36; d <= 48; d++) {const D = d * 11, Q = P.map(p => p[1] + D); if (Math.max(...Q) < -12 || Math.min(...Q) > 692) continue; ln += 'M' + P[0][0] + ',' + r1(Q[0]); for (let i = 0; i < P.length - 1; i++) {const a = Math.max(0, i - 1), z = Math.min(P.length - 1, i + 2); ln += 'C' + [P[i][0] + (P[i + 1][0] - P[a][0]) / 6, Q[i] + (Q[i + 1] - Q[a]) / 6, P[i + 1][0] - (P[z][0] - P[i][0]) / 6, Q[i + 1] - (Q[z] - Q[i]) / 6, P[i + 1][0], Q[i + 1]].map(r1).join(',');}}
    return {ln, t1: 'translate(104 ' + r1(s1) + ')', t2: 'translate(354 ' + r1(s2) + ')', u1: 'translate(262 ' + r1(s2 + 38) + ') rotate(-28)', u2: 'translate(414 ' + r1(s2 + 62) + ') rotate(64)'};
  }
  if (n === 19) { // the nearest ridge: the result day by day, so it climbs for a gain, also of a short sale; rough like rock
    const s = (end - base) * c.amt < 0 ? -1 : 1, U = V.map(v => (v - base) * s), W = U.map((v, i) => (U[Math.max(0, i - 1)] + 2 * v + U[Math.min(U.length - 1, i + 1)]) / 4), a = Math.min(...W), b = Math.max(...W), r = rnd('ridge' + c.title), y = v => (b === a ? 430 : 478 - (v - a) / (b - a) * 122); let P = W.map((v, i) => [-4 + 488 * i / (W.length - 1), y(v)]);
    while (P.length < 170) P = P.flatMap((p, i) => {const q = P[i + 1]; if (!q) return [p]; const w = q[0] - p[0]; return [p, [(p[0] + q[0]) / 2, (p[1] + q[1]) / 2 + (r() - .56) * w * .62]];});
    let rt = ''; for (let i = 0; i < 46; i++) {const p = P[Math.floor(r() * P.length)], n = 14 + 44 * r(), k = (r() - .5) * 16; rt += 'M' + r1(p[0]) + ',' + r1(p[1] + 5 + 8 * r()) + 'q' + r1(k * .2) + ',' + r1(n * .5) + ' ' + r1(k) + ',' + r1(n);}
    return {rd: 'M' + P.map(p => r1(p[0]) + ',' + r1(p[1])).join('L') + 'L484,560L-4,560Z', rt};
  }
  if (n === 17) {const y = on(226, 350 + 48 * free), ya = y(base), yb = y(end); return {ln: c.wait || c.path && c.path.wait ? NO : line(37, 442, y), ya, yb, w1: 'M0,' + ya + 'H480'};}
  if (n === 18) {
    const y = on(134, 390), o = {}; let last = K[0][0];
    for (let i = 0; i < 5; i++) {
      const s = K.slice(Math.round(i * K.length / 5), Math.round((i + 1) * K.length / 5)), cl = s[s.length - 1][3], a = Math.min(y(last), y(cl)), b = Math.max(y(last), y(cl)), h = Math.max(38, b - a), t = r1(Math.max(128, (a + b) / 2 - h / 2)), x = 62 + i * 89, top = y(Math.max(...s.map(q => q[1]))) - 10, low = y(Math.min(...s.map(q => q[2]))) + 10; last = cl;
      o['gy' + i] = t; o['gh' + i] = r1(h); o['sy' + i] = r1(t + 6); o['sh' + i] = r1(Math.max(10, h - 14)); o['gw' + i] = (top < t - 4 ? 'M' + x + ',' + r1(top) + 'V' + r1(t - 1) : '') + (low > t + h + 4 ? 'M' + x + ',' + r1(t + h + 1) + 'V' + r1(Math.min(low, 404)) : '') || NO; if (i === 4) o.cy = r1(t + h / 2);
    }
    return {...o, w1: 'M0,' + y(base) + 'H480'};
  }
  const y = on(223.1, 526.8), k = price && B ? K.length : 0, w = 336 / (k || 1), x = i => 32 + w * (i + .5), d = {uw: '', dw: '', ub: '', db: ''}, bw = Math.min(w * .66, 18), ww = bw.toFixed(2);
  if (k) K.forEach(([o, h, l, cl], i) => {const u = cl >= o ? 'u' : 'd'; d[u + 'w'] += 'M' + x(i).toFixed(2) + ',' + y(h) + 'V' + y(l); d[u + 'b'] += 'M' + (x(i) - bw / 2).toFixed(2) + ',' + Math.min(y(o), y(cl)) + 'h' + ww + 'v' + Math.max(1.2, r1(Math.abs(y(o) - y(cl)))) + 'h-' + ww + 'z';});
  const gone = shy ? ';display:none' : '', none = flat0 && !price, ya = y(base), yb = y(end), xb = k ? r1(x(k - 1)) : 368, tb = Math.abs(yb - ya) < 24.4 ? r1(ya + (end >= base ? -24.4 : 24.4)) : yb, p10 = Math.pow(10, Math.floor(Math.log10(sp / 3))), step = [1, 2, 2.5, 5, 10].map(q => q * p10).find(q => q >= sp / 3 - 1e-9), ax = []; let grid = '';
  if (!none) for (let v = Math.ceil(lo / step) * step; v <= hi + 1e-9; v += step) {const q = y(v); grid += 'M0,' + q + 'H480'; if (!shy && Math.abs(q - ya) > 21 && Math.abs(q - tb) > 21) ax.push({at: 'top:' + r1(q - 8) + 'px', x: price ? np(v) : few(v).replace('+', '')});}
  for (const q in d) d[q] = d[q] || NO;
  return {...d, grid: grid || NO, ln: k || c.wait || c.path && c.path.wait ? NO : line(32, 368, y), ya, yb, xb, hw: r1(Math.max(20, 592 - ya)), w1: 'M0,' + ya + 'H480', w2: 'M0,' + r1(ya + 6.7) + 'H480', w3: 'M0,' + r1(ya + 16.6) + 'H480', va: 'M32,' + r1(ya + 5.5) + 'V580', vb: 'M' + xb + ',' + r1(yb + 5.5) + 'V580', ax, ta: 'top:' + r1(ya - 10) + 'px' + gone, tb: 'top:' + r1(tb - 10) + 'px' + (none ? ';display:none' : gone), la: price ? np(base) : '0', lb: price ? np(end) : few(end)};
};
// a stretch of time within one year names the year once: 2025/01/01 → 12/31, Apr 8 → Dec 4, 2026
const brief = s => s.replace(/^(\d{4})\/(\S+) → \1\//, '$1/$2 → ').replace(/^(\w+ \d+), (\d{4}) → (.*, \2)$/, '$1 → $3');
// neutral styles [zh, en] when the large figure has no sign (words come from Localizable.strings via o.x)
const FLAT_X = {
  5: {k0: ['', 'font-size:15px;letter-spacing:.06em']},
  6: {k0: ['', 'font-size:11px;letter-spacing:.02em']},
  8: {k0: ['white-space:pre', 'white-space:pre'], k2: ['', 'width:auto;font-size:11px'], k6: ['', 'font-size:11.5px']},
  12: {k0: ['', '']},
};
// draw(style, c, o): the holes of one card. o = {amt, qty: shown or not, words, zh, paper}
const draw = (S, c, o) => {
  const chip = c.tag ? Math.ceil(width(c.tag, 700, 'R') * 12 + 19) : 0, pl = S.n === 12 ? plate(c.title, c.num.join(''), chip) : '', E = {...(FIT[S.n] || FIT0), ...(FIT[S.n] || {})[pl]}, beside = chip && !E.chip ? chip + 9 : 0;
  // the line under the title is the stretch of time already
  const said = c.sub === c.span;
  const big = c.pct === null, num = c.num, flat = !num[0], win = !flat && num[0] !== M, showWin = flat ? S.n !== 9 : win, i = showWin ? 0 : 1;
  const f = {title: c.title, sub: c.sub, pct: num.join(''), sg: num[0], num: num[1], amt: big ? '' : c.amtText, unit: c.unit, l1: c.l1, v1: c.v1, l2: c.l2, v2: c.v2, l3: c.l3, v3: c.v3, n3: c.n3, u3: c.u3, h3: c.h3, qty: c.qty, qk: c.qk, tag: c.tag, tagW: chip, paper: o.paper, span: said ? '' : c.span, date: c.date,
    // more than one trade: both days stand together on one line, once; only the chart of the sea has them at the ends of its course
    from: S.calm || S.n === 4 || c.prices ? c.from : said ? '' : brief(c.span), to: S.calm || S.n === 4 || c.prices ? c.to : '',
    p1: c.prices ? o.p1 : '', p2: c.prices ? o.p2 : '', p3: o.p3, res: c.res, qn: c.qty.split(' ')[0], d1: c.prices ? c.from : said || S.n === 17 || S.n === 20 ? '' : c.span, d2: c.prices ? c.to : '', foot3: '', foot: c.prices ? '' : [said ? '' : c.span, S.n === 17 && big ? 'USD' : ''].filter(Boolean).join(' · ')};
  if (S.calm && S.n !== 17 && S.n !== 20) f.foot = '';
  const h = {row: !big && o.amt, amt: big || o.amt, qty: !!c.qty && o.qty, tag: !!c.tag, paper: !!o.paper}, z = {tag: ''}, px = (k, s, p) => {if (s < p.s) z[k] = 'font-size:' + s + 'px';};
  ['title', 'sub', 'pct', 'h3', 'qk', 'qty', 'from', 'to', 'span', 'date', 'amt', 'unit', 'l1', 'l2', 'l3', 'v1', 'v2', 'v3', 'words'].forEach(k => {z[k] = '';});
  if (E.pct) {const p = spec(E.pct, i), s = sizeFor(p, f.pct); if (s < p.s) z.pct = 'font-size:' + s + 'px' + (E.lh ? ';line-height:' + E.lh[i] + 'px' : '');}
  const paperW = S.n === 15 && o.paper ? Math.ceil(wide({wt: 600, f: 'P', ls: .4, em: false}, o.paper, 10.5) + 25) : 0;
  const pt = spec(E.title, i), st = sizeFor(pt, f.title, pt.w - beside - paperW), ps = spec(E.sub, i), room = E.row ? E.row - paperW - E.gap - wide(pt, f.title, st) - beside : ps.w; px('title', st, pt);
  // the company may be cut, never the symbol, a strike or a date
  let ss = sizeFor(ps, f.sub, room); if (ss < 11 && c.sub === c.span) {f.sub = brief(c.span); ss = sizeFor(ps, f.sub, room);} if (ss < 11 && c.named) {ss = 11; const tail = / · /.test(c.sub) ? ' · ' + c.sub.split(' · ').pop() : ''; let a = c.sub.slice(0, c.sub.length - tail.length); while (a.length > 3 && wide(ps, a + '…' + tail, ss) > room) a = a.slice(0, -1).trim(); f.sub = a + '…' + tail;} px('sub', ss, ps);
  const group = (ks, p, pre) => {const w = !h.qty && E.wide ? E.wide : p.w, s = Math.min(...ks.map((k, j) => sizeFor(p, (pre ? pre[j] : '') + f[k], w))); ks.forEach(k => px(k, s, p));};
  group(['l1', 'l2'].concat(E.h3 ? [] : ['l3']), spec(E.l, i), S.n === 3 ? [f.p1, f.p2] : null); group(['v1', 'v2'].concat(E.h3 || E.mid ? [] : ['v3']), spec(E.v, i));
  if (E.d) {const p = spec(E.d, i); px('from', sizeFor(p, f.from), p); px('to', sizeFor(p, f.to), p);}
  // styles 10, 11, 13: fit non-price date/time inside the cell; split Today's date and time onto two lines when one line would be too small
  if (!c.prices && f.from && c.from && c.to) {
    if (S.n === 10 && !f.from.includes('\u2192') && wide({wt: 400, f: 'N', ls: 0, em: false}, f.from, 13.5) > 204) {f.from = c.from; f.to = c.to;}
    else if (S.n === 11 || S.n === 13) {
      const room = S.n === 11 ? 115 : 106, base = S.n === 11 ? 11.2 : 12, min = S.n === 11 ? 9.4 : 10.2, w = wide({wt: 400, f: S.n === 11 ? 'P' : 'O', ls: 0, em: false}, f.from, base), sz = Math.floor(base * 10 * room / w) / 10;
      if (sz >= min && sz < base) z.from = 'font-size:' + sz + 'px';
      else if (sz < min) {
        if (f.from.includes('\u2192')) z.from = 'font-size:' + Math.max(8, sz) + 'px';
        else {f.from = c.from + '\n' + c.to; z.from = 'white-space:pre;position:relative;' + (S.n === 11 ? 'font-size:10px;line-height:11px;top:-2px;height:15px' : 'font-size:10.2px;line-height:10.5px;top:-3px;height:15px');}
      }
    }
  }
  if (E.mid) {const p = spec(E.mid, i); px('v3', sizeFor(p, f.v3), p);}
  if (E.h3) {const p = spec(E.h3, i); px('h3', sizeFor(p, f.h3 + (S.n === 4 && h.qty ? '  .  ' + f.qty : '')), p);}
  if (E.qk) {const p = spec(E.qk, i), q = spec(E.qty, i); px('qk', sizeFor(p, f.p3 + f.qk), p); px('qty', sizeFor(q, f.qty), q);} else if (E.qty) {const q = spec(E.qty, i); px('qty', Math.min(sizeFor(q, f.qty), S.n === 8 ? +(z.v1.match(/[\d.]+/) || [q.s])[0] : q.s), q);}
  // the symbol pressed into the cloth: of a contract only its first word
  if (S.n === 30) {f.big = c.prices && /\d/.test(c.title) ? c.title.split(' ')[0] : c.title; z.big = 'font-size:' + Math.max(40, Math.min(196, Math.floor(410 / width(f.big, 700, 'G')))) + 'px';}
  // the words
  let W = E.words || FIT0.words; if (W.beside) {const [k, sp, all, gap] = W.beside, p = spec(sp + ' 999', i); W = {...W, w: k === 'amt' && !h.amt ? all + 40 : all - gap - (k === 'amt' && big ? 0 : wide(p, f[k], p.s))};}
  const w = words(W, o.words, i, S.n === 3 && !h.qty ? W.off : 0), lh = Array.isArray(W.lh) ? (w.L.length === 1 && w.s === (Array.isArray(W.s) ? W.s[i] : W.s) ? W.lh[0] + 'px' : w.L.length === 1 && W.lh[0] >= 20 ? W.lh[0] + 'px' : (w.s * W.lh[1]).toFixed(1) + 'px') : (w.s * W.lh).toFixed(1) + 'px';
  f.words = w.L.join('\n'); z.words = 'white-space:pre;font-size:' + w.s + 'px;line-height:' + lh;
  f.w1 = w.L[0]; f.w2 = w.L[1] || ''; f.wy1 = w.L[1] ? 601 : 609; f.wt1 = f.wy1 - 90; f.wt2 = 601 + Math.round(w.s * 1.3) - 90; f.logAt = h.qty ? 'translate(0 0)' : 'translate(-112 0)';
  const sx = flat && FLAT_X[S.n] ? {...S.x, ...FLAT_X[S.n]} : S.x, x = {}, y = {}; for (const k in sx) {x[k] = o.x[k] || ''; y[k] = sx[k][o.zh ? 0 : 1];}
  const m = {}; for (const k in S.m) m[k] = S.m[k][c.short ? 1 : 0];
  return {f, h, z, x, y, m, g: S.calm ? geo(S.n, c, !o.amt && !big && !c.prices, 2 - !!h.row - !!h.qty) : {}, q: 'qc' + S.n + (flat ? '-flat' : win ? '-win' : '-loss'), sh: KU.cx(c.short && 'is-short', flat && 'is-flat', pl), win: showWin, flat, px: S.n === 5 ? pixels(f.pct) : {hi: '', mid: '', low: '', at: ''}};
};

// ---- the holes of the template: {{name}} in a text or an attribute, <sc-if value="{{name}}">, <sc-for list="{{name}}" as="t">
const S = JSON.parse(document.getElementById('style').textContent), stage = document.getElementById('stage'), card = document.getElementById('card').content;
const look = (path, at) => path.trim().split('.').reduce((o, k) => (o == null ? o : o[k]), at), HOLE = /\{\{([^}]+)\}\}/g, only = s => look(s.replace(/[{}]/g, ''), {});
const str = v => (v == null || v === false ? '' : String(v));
const fill = (from, to, at) => {
  for (const n of from.childNodes) {
    if (n.nodeType === 3) {
      let last = 0; const text = n.data, html = to.namespaceURI !== 'http://www.w3.org/2000/svg';
      for (const m of text.matchAll(HOLE)) {
        if (m.index > last) to.append(text.slice(last, m.index)); last = m.index + m[0].length;
        const v = str(look(m[1], at)); if (html) {const s = document.createElement('span'); s.textContent = v; to.append(s);} else to.append(v);
      }
      if (last < text.length) to.append(text.slice(last));
    } else if (n.nodeType === 1) {
      const kind = n.localName, name = k => n.getAttribute(k).replace(/[{}]/g, '');
      if (kind === 'sc-if') {if (look(name('value'), at)) fill(n, to, at);} else if (kind === 'sc-for') (look(name('list'), at) || []).forEach(v => fill(n, to, {...at, [n.getAttribute('as')]: v}));
      else {
        const e = n.cloneNode(false);
        for (const a of [...e.attributes]) if (a.value.includes('{{')) {const v = a.value.replace(HOLE, (_, k) => str(look(k, at))); if (a.name === 'style') e.style.cssText = v; else e.setAttribute(a.name, v);}
        to.append(e); fill(n, e, at);
      }
    }
  }
};
// ---- what Keel calls
const stillSheet = document.createElement('style');
stillSheet.textContent = [
  '.keel.still{background:transparent!important}',
  '.keel.still .cd-box.cd-box{left:0;top:0;transform:none}',
  '.keel.still .cd-box .hold.hold{transform:none!important;box-shadow:var(--in,none)!important;filter:none!important}',
  '.keel.still .cd-box .cd-r.hold-wrap{transform:none!important;box-shadow:none!important;filter:none!important}',
  '.keel.still .hold .h-near{translate:none!important}',
  '.keel.still *{animation:none!important;transition:none!important;will-change:auto!important}',
  '.keel.still .hold-g,.keel.still .hold-s,.keel.still .hold-f{opacity:0!important}',
  '.keel.still .hold-edge{display:none!important}',
  // A203: nobody looks (the sheet is closed, hidden, minimized or covered): the small animations stand where they are
  '.keel.asleep *{animation-play-state:paused!important}',
  '.keel .cd-box .cd-r.hold-wrap{--hx:0;--hy:0;--hu:0;--hd:0;transform:perspective(1150px) translateY(calc(var(--hu)*-5px)) rotateX(calc(var(--hy)*10deg)) rotateY(calc(var(--hx)*-13deg)) scale(calc(1 + var(--hu)*.028 - var(--hd)*.02));box-shadow:calc(var(--hx)*-4px) calc(2px + var(--hu)*9px - var(--hy)*3px) calc(4px + var(--hu)*9px) rgba(10,14,28,calc(.14 + var(--hu)*.12)),calc(var(--hx)*-24px) calc(12px + var(--hu)*28px - var(--hy)*14px) calc(28px + var(--hu)*36px) rgba(10,14,28,calc(.15 + var(--hu)*.18))}',
  '.keel .cd-box .cd-r.hold-wrap>.hold-edge{position:absolute;left:0;top:0;width:480px;height:680px;overflow:visible;pointer-events:none;z-index:0}',
  '.keel .cd-box .hold.hold-sq{transform:none!important;box-shadow:var(--in,none)!important;z-index:1}',
  '.keel.calm .hold,.keel.calm .cd-r.hold-wrap{transform:none!important}.keel.calm .hold .h-near{translate:none!important}',
  '@media (prefers-reduced-motion:reduce){.keel .cd-box .cd-r.hold-wrap{transform:none}}',
].join('');
document.head.append(stillSheet);
const calm = matchMedia('(prefers-reduced-motion:reduce)');
let shown = null, held = true, ground = '';
const settled = () => new Promise(done => {let n = 0; const go = () => {if (n++) return; done();}; requestAnimationFrame(() => requestAnimationFrame(go)); setTimeout(go, document.hidden ? 40 : 400);});  // a page that nobody sees gets no frames
const hands = el => {[['mouseenter', 'in'], ['mousemove', 'move'], ['mouseleave', 'out'], ['mousedown', 'down'], ['mouseup', 'up']].forEach(([a, b]) => el.addEventListener(a, e => {if (held && !calm.matches && !document.body.classList.contains('still') && !document.body.classList.contains('asleep')) HOLD[b](e);}));};
const wireSquareHold = () => {
  const svgNS = 'http://www.w3.org/2000/svg';
  stage.querySelectorAll('.hold').forEach(el => {
    const cs = getComputedStyle(el), wrap = el.parentElement;
    if (!wrap || !wrap.classList.contains('cd-r')) return;
    el.classList.add('hold-sq');
    wrap.classList.add('hold-wrap');
    const edgeColor = cs.getPropertyValue('--edge').trim() || '#E9EDF5';
    const svg = document.createElementNS(svgNS, 'svg');
    svg.setAttribute('class', 'hold-edge');
    svg.setAttribute('width', '480');
    svg.setAttribute('height', '680');
    svg.setAttribute('viewBox', '0 0 480 680');
    svg.setAttribute('aria-hidden', 'true');
    const poly = document.createElementNS(svgNS, 'polygon');
    poly.setAttribute('fill', edgeColor);
    svg.append(poly);
    wrap.insertBefore(svg, el);
  });
};
// A219: a card that lives gets new figures every second. What did not change stays in the page as it is, so that the small animations go on
// and nothing is painted that looks the same. `last` is the card on show: `plain` as it was filled in, before `wireSquareHold`, and `at`
// says which node of the page belongs to each of its nodes.
let last = null;
const pairs = (plain, live, at) => {at.set(plain, live); plain.childNodes.forEach((n, i) => pairs(n, live.childNodes[i], at)); return at;};
const TILT = ['--hx', '--hy', '--hu', '--hd'];
const dress = (was, next, live, fresh) => {
  [...was.attributes].forEach(({name}) => {
    if (next.hasAttribute(name)) return;
    if (name === 'class' || name === 'style') next.setAttribute(name, ''); else {was.removeAttribute(name); live.removeAttribute(name);}
  });
  for (const {name, value} of next.attributes) {
    if (was.getAttribute(name) === value) continue;
    if (name === 'class') {const old = [...was.classList]; next.classList.forEach(k => live.classList.add(k)); old.forEach(k => {if (!next.classList.contains(k)) live.classList.remove(k);});}
    else if (name === 'style') {const held = TILT.map(k => live.style.getPropertyValue(k)); live.style.cssText = value; TILT.forEach((k, i) => {if (held[i]) live.style.setProperty(k, held[i]);});}
    else {live.setAttribute(name, value); if (/(^|:)(href|src)$/.test(name)) fresh.push(live);}
    was.setAttribute(name, value);
  }
};
// `false`: the card itself is another one
const renew = (was, next, at, fresh) => {
  const live = at.get(was);
  if (was.nodeType === 3) {if (was.data !== next.data) was.data = live.data = next.data; return true;}
  if (was.nodeType === 1) dress(was, next, live, fresh);
  const a = [...was.childNodes], b = [...next.childNodes];
  if (a.length === b.length && a.every((n, i) => n.nodeType === b[i].nodeType && n.localName === b[i].localName)) return a.every((n, i) => renew(n, b[i], at, fresh));
  if (live.childNodes.length !== a.length || [...a, ...b].some(n => n.nodeType === 1 && (n.matches('.hold') || n.querySelector('.hold')))) return false;
  was.replaceChildren(...b.map(n => n.cloneNode(true))); live.replaceChildren(...b); b.forEach((n, i) => pairs(was.childNodes[i], n, at));
  fresh.push(...b.filter(n => n.nodeType === 1));
  return true;
};
const moving = () => stage.getAnimations({subtree: true}).filter(a => a.animationName);
// c: the card, o: {amt, qty, zh, paper, p1, p2, p3, words, x}. Comes back when the card is drawn.
const show = async (c, o) => {
  c = {pct: null, ...c};  // Keel leaves out what there is not
  document.documentElement.lang = o.zh ? 'zh-Hans' : 'en';
  const d = draw(S, c, o), key = [d.q, d.sh, !!o.zh, !!o.calm].join('|');
  // filled in where nothing is loaded: most of its pictures are in the page already
  const filled = () => {const frame = card.ownerDocument.createElement('div'); fill(card, frame, {cards: {...d, c: {win: d.win, loss: !d.win}, zh: o.zh, en: !o.zh, zhW: o.zh && !d.flat, enW: !o.zh && !d.flat, zhF: o.zh && d.flat, enF: !o.zh && d.flat, lang: o.zh ? 'zh-Hans' : 'en', live: c.live}}); return frame;};
  held = !o.calm; ground = o.ground || ''; document.body.classList.toggle('calm', !!o.calm); document.body.style.background = document.body.classList.contains('still') ? '' : ground;
  const times = new Map(moving().map(a => [a.animationName, a.currentTime]));
  let fresh = [];
  if (!last || last.key !== key || !renew(last.plain, filled(), last.at, fresh)) {
    const before = stage.querySelector('.hold'), whole = filled(), plain = whole.cloneNode(true), at = new Map([[plain, stage]]);
    fresh = [...whole.children]; plain.childNodes.forEach((n, i) => pairs(n, whole.childNodes[i], at));
    stage.replaceChildren(...whole.childNodes); shown = S.n; last = {key, plain, at};
    wireSquareHold();
    const after = stage.querySelector('.hold'); if (before && after && !o.calm) HOLD.take(before, after);
    stage.querySelectorAll('.hold').forEach(hands);
  } else if (fresh.length) stage.querySelectorAll('.hold').forEach(HOLD.renewed);
  stage.setAttribute('aria-label', o.alt);
  // what had to be drawn anew goes on from where it was
  if (fresh.length) moving().forEach(a => {const at = times.get(a.animationName), e = a.effect.target; if (at != null && fresh.some(f => f.contains(e))) a.currentTime = at;});
  const all = q => fresh.flatMap(e => [...(e.matches(q) ? [e] : []), ...e.querySelectorAll(q)]);
  // A203: the finished pictures inside a drawing stand as data: in the page, but they too are read a moment later
  const pictures = all('image').map(i => {let done; const read = new Promise(ok => {done = ok;}); ['load', 'error'].forEach(n => i.addEventListener(n, done, {once: true})); setTimeout(done, 1500); if (getComputedStyle(i).display === 'none') done(); return read;});  // the one of the two that does not belong to this card is not read
  const masks = all('svg.a203-layer').map(e => {const m = /^url\("?(data:[^")]+)/.exec(e.style.webkitMaskImage || ''); if (!m) return null; const i = new Image(); i.src = m[1]; return i.decode().catch(() => {});});
  await document.fonts.ready; await Promise.all(all('img').map(i => i.decode().catch(() => {})).concat(pictures, masks)); await settled();
  return S.n;
};
// the picture is exactly the card, from the front, without a shadow, tilt, glare or ground
const still = async on => {
  document.body.classList.toggle('still', on);
  document.body.style.background = on ? '' : ground;
  if (on) {
    stage.querySelectorAll('.hold').forEach(HOLD.flat);
    // Rebuild the render tree under .still so WebKit drops any cached 0.92x/animated compositing layers deterministically.
    stage.style.display = 'none';
    void stage.offsetHeight;
    stage.style.display = '';
  }
  void stage.offsetHeight;
  await settled();
  return on;
};
const tilt = async (x, y, u = 1, d = 0) => {
  if (!held || calm.matches || document.body.classList.contains('still')) return false;
  stage.querySelectorAll('.hold').forEach(el => HOLD.tilt(el, x, y, u, d));
  await settled();
  return true;
};
// for the tests: what stands in the page, and every text that is wider than its room or leaves the card
const text = () => stage.textContent;
const cut = () => {
  const box = stage.getBoundingClientRect(), out = [], w = document.createTreeWalker(stage, NodeFilter.SHOW_TEXT);
  for (let n = w.nextNode(); n; n = w.nextNode()) {
    if (!n.data.trim() || getComputedStyle(n.parentElement).visibility === 'hidden') continue;
    const r = document.createRange(); r.selectNodeContents(n); const b = r.getBoundingClientRect(); if (!b.width) continue;
    if (b.left < box.left + 5 || b.right > box.right - 5 || b.top < box.top - .5 || b.bottom > box.bottom + 2) out.push(n.data + ' | card');
    for (let e = n.parentElement; e && e !== stage; e = e.parentElement) {const s = getComputedStyle(e); if (e.namespaceURI.endsWith('svg') || s.overflowX === 'visible') continue; const q = e.getBoundingClientRect(); if (b.left < q.left - 1 || b.right > q.right + 1) out.push(n.data + ' | ' + (e.getAttribute('class') || e.localName)); break;}
  }
  return out;
};
// one place on the way round of a moving picture, f from 0 to 1
const pose = (f, m = 1) => {
  if (!held || calm.matches || document.body.classList.contains('still')) return false;
  stage.querySelectorAll('.hold').forEach(el => HOLD.pose(el, f, m));
  return true;
};
// A203: while nobody looks no frame is drawn; Keel says when the card is seen again
const sleep = on => {
  document.body.classList.toggle('asleep', !!on);
  return !!on;
};
window.keel = {show, still, tilt, pose, sleep, text, cut, style: () => shown};
})();
