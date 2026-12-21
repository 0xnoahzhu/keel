# How to build, run and check a board

All paths are relative to `<design working tree>` (cd there first). Use Bash for file work (cat, sed -n, grep, heredocs, python3) and node v26.

## 1. Files and the build step
- You write ONE source file: `src/G-<Name>.src.html`. Never edit `project/` by hand, never edit the kit, never edit another board, never touch `project/canvas.json`, never publish anything.
- Build: `node tools/kbuild.js G-<Name>` → writes `project/G-<Name>.dc.html` with the shared kit pasted in, and checks tag balance and `{{holes}}`. Fix every PROBLEM it prints.
- Three placeholders pull the kit in (each exactly once):
  - `/* @@KIT-CSS@@ */` as the first line inside `<helmet><style>` (theme variables and component classes, see `kit/GLASS-KIT.md`)
  - `<!-- @@KIT-ICONS@@ -->` as the first child of your root element (the icon sprite)
  - `/* @@KIT-JS@@ */` as the first line of the script, before `class Component` (four globals: the data kit `KD`, see `kit/DATA-KIT.md` (until mock data v1.1 is promoted, the only guide is `kit/v11/DATA-KIT.md`, which describes v1.1); the chart-geometry kit `KC` and the interaction helpers `KU`, see `kit/CHART-KIT-SPEC.md` and the known defects in `kit/CHART-KIT-REVIEW.md` (the guide `kit/CHART-KIT.md` was never written); the app-shell kit `KG` with the menu-bar model, shortcut matching, the settings model and the shared phrases, see `kit/GLASS-KIT.md`)
- The kits add about 270 KB to the built file. Keep your own source under about 240 KB (the built file under about 520 KB).

## 2. The .dc.html format (verified against the real canvas runtime, which is React 18)
Skeleton:
```html
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Keel · Name</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<style>
/* @@KIT-CSS@@ */
/* your own classes below: only what the kit lacks */
</style>
</helmet>
<div class="keel {{themeClass}}" data-root="1" style="width: 1440px; height: 900px">
<!-- @@KIT-ICONS@@ -->
  <div class="mbar"> ... the macOS menu bar, 24 px: copy the markup from src/G-Kit.src.html; the model is KG.menus(...) ... </div>
  <div class="win"> ... the window, 1440 x 876, at top: 24px ... </div>
  ... menus, popovers, sheets with their scrim, alerts, tooltips and auxiliary windows (Settings) come AFTER the window, as children of the root, positioned in root coordinates ...
</div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":1440,"height":900}}'>
/* @@KIT-JS@@ */
class Component extends DCLogic {
  state = { page: 'portfolio' };
  componentDidMount() { /* timers, document listeners */ }
  componentWillUnmount() { /* clear them */ }
  renderVals() { const st = this.state; return { /* everything the template reads */ }; }
}
</script>
</body>
</html>
```
Rules that bite:
- A hole is ONLY a dotted lookup: `{{row.last}}`, `{{$index}}`, `{{ true }}`. No expressions, no calls, no ternaries, no `a.0`. Compute everything in `renderVals()` and return it by name. An unknown path renders as nothing, silently.
- Attributes: `x="{{path}}"` passes the raw value (function, number, boolean); `x="a {{p}} b"` interpolates a string. `class` works (it maps to className).
- Events are whole-value attributes in React camelCase: `onClick`, `onDoubleClick`, `onContextMenu`, `onMouseDown`, `onMouseMove`, `onMouseUp`, `onMouseEnter`, `onMouseLeave`, `onPointerDown`, `onPointerMove`, `onPointerUp`, `onWheel`, `onKeyDown`, `onChange` (fires on every keystroke of an input), `onFocus`, `onBlur`. Bind them to functions returned from `renderVals()`; for loop items attach the handler to each item (`rows.map(r => ({...r, pick: () => this.setState({sel: r.id})}))`) and bind `onClick="{{r.pick}}"`.
- Loops: `<sc-for list="{{rows}}" as="r" hint-placeholder-count="3"> ... </sc-for>`. Conditionals: `<sc-if value="{{flag}}" hint-placeholder-val="{{ false }}"> ... </sc-if>` (there is no else: return a second flag).
- Inputs: `<input value="{{q}}" onChange="{{onQ}}">` is a controlled React input; give every input an `aria-label`. `autofocus` works when the element appears.
- Rendering is React reconciliation: DOM nodes survive `setState`, focus and scroll positions are kept, a first click is never swallowed. `setState` is asynchronous; read `this.state` inside `renderVals()` only.
- Code before the class (the kit) runs once; `renderVals()` runs on every state change, several times a second while prices tick, so keep it cheap and memoize heavy geometry.
- Keyboard: register ONE `document.addEventListener('keydown', ...)` in `componentDidMount` (remove it in `componentWillUnmount`) so shortcuts work without first clicking a particular element. Route it through the menu model: `const id = KG.match(e, menus); if (id) { e.preventDefault(); this.command(id); }`, so the shortcut a menu shows is the shortcut that works; handle Esc (`KU.esc`), arrows and Return yourself. Plain-letter shortcuts are ignored while typing in an input (`KG.match` does this).
- Coordinates are board coordinates (0..1440 × 0..900: the menu bar is y 0..24, the window y 24..900). The canvas may show the board scaled. Convert pointer positions with the root's bounding box (`KU.pt(e, rootEl)` does it: `const r = root.getBoundingClientRect(); const k = r.width / 1440; x = (e.clientX - r.left) / k`). For drags use `KU.drag` (it listens on the document, so a drag survives leaving the element, and Esc cancels it).
- Timers: prices may tick (about every 1.5 s) but start the interval only after the first pointer movement over the board and stop it after 30 s without one (`KU.ticker` does exactly this); a board that nobody touches must be completely idle. Never animate with `setState` at 60 fps; use CSS transitions.
- CSS: kit classes plus inline styles. Colours come from the kit's variables (`color: var(--muted)`), not from hard-coded hex values and not from `{{holes}}`; theme switching is only the class on the root element. Use style holes only for values that change with state (positions, widths, a selected colour).
- SVG: build path strings in `renderVals()` (`d="{{chart.up}}"`); set colours with `style="stroke: var(--up)"`. Icons: `<svg class="ic"><use href="#k-search"/></svg>`; `href="#{{row.icon}}"` also works.
- No emoji anywhere. No external images, fonts or scripts. Every tag closed (kbuild checks).
- Links to other boards are not needed; the board is self-contained.

## 3. Running it: kshot (headless Chrome + the real canvas runtime + real mouse and keyboard events)
`node tools/kshot.js G-<Name> --do '<JSON array of steps>'` or `--steps file.json`. Each run starts from a fresh load. Screenshots go to `shots/`; look at them with the Read tool. Steps:
```
["shot","name.png"]                               whole 1440x900 window
["shot","z.png",{"clip":[x,y,w,h],"scale":2}]     zoomed crop (use this a lot: details hide at 1x)
["click",target]  ["dblclick",target]  ["rclick",target]  ["hover",target]
["drag",from,to,{"steps":14,"shotBeforeRelease":"mid.png"}]
["wheel",target,dy]   ["key","Meta+K"]  ["key","Escape"]  ["key","ArrowDown",{"repeat":3}]  ["type","buy nvda 100 @ 184"]
["wait",300]   ["find",target]   ["text","css=.sel",800]   ["eval","document.activeElement.tagName"]
["audit"]                                         clipped or overlapping text, tiny click targets, page overflow
```
`target` is `[x,y]` (window pixels), `"text=Exact label"`, `"text*=part of a label"` or `"css=selector"`; add `{"nth":2}` for the second match. Tip: give important elements `data-k="buy"` and target `"css=[data-k=buy]"`. The run ends with the console errors: there must be none.
A failed step prints the candidates it found; fix the target and run again. `["audit"]` findings are leads, not verdicts: an ellipsis on a long company name is fine; a clipped number, two labels on top of each other, or a 12 px click target is a defect.

## 4. Logic tests (optional but useful)
`mockdesk.js` (in the root of the working tree) evaluates a built board's script in Node with a stub `DCLogic`: `node -e "process.argv[2]='project/G-Name.dc.html'; const {c,r}=require('./mockdesk.js'); const v=r(); ..."`. Call returned handlers, call `r()` again, assert on the values. Timers are stubbed out there.

## 5. Self-review before you hand back (mandatory, with screenshots you actually looked at)
1. Tour: every page and every overlay, in dark and in light, as 1x shots plus 2x crops of the dense areas (toolbar, table header, chart axis and labels, ticket, any popover).
2. Operate: perform every flow from "What must work" with real events through kshot, including right-click menus, keyboard shortcuts, typing an order, dragging a price line, and Esc backing out one level at a time.
3. Audit: run `["audit"]` on each page and fix what is real.
4. Friendliness: walk the checklist in the brief with the board in front of you.
5. Official style: compare your screenshots with the real macOS 27 captures (`ref/macos27/main-dark-active.jpg`, `main-light.jpg`, the menu crops; `ref/macos27/INDEX.md` says which files exist) and with `project/G-Kit.dc.html`, and go through `docs/LIQUID-GLASS-RULES.md` section 16 ("Do not do this") line by line.
Report honestly what you verified, what you could not, and what is still wrong.
