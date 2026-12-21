# How a board of page r13 is written, built and looked at

Working tree: <design working tree>   (run everything from there; the shell's working directory resets after every command, so start each command with `cd` into it)

## Files and tools
- A study board is ONE file you write: `src/<Board>.src.html`. Build it with `node tools/kbuild.js <Board> --kit kit/v11` → `project/<Board>.dc.html`.
- The kit: `kit/GLASS-KIT.md` is the guide to the shared style sheet (sections 1 to 4 and 7 to 9 are what you need: layer model, root classes, the classes for buttons, tags, segmented controls, tables, text styles, icons, legible numbers, motion). `src/G-Hours.src.html` is a complete example of a study board on the kit (kit CSS, icons and kit JS through the `@@…@@` placeholders, its own classes with their own prefix).
- Mock data: `kit/v11/keel-data.js` defines `KD`; its guide is `kit/v11/DATA-KIT.md` (and `kit/DATA-KIT-V11.md` for what version 1.1 added). In a board, `/* @@KIT-JS@@ */` as the first line of the dc script makes `KD` (data), `KC` (the chart drawing kit, guide `kit/CHART-KIT-SPEC.md`), `KU` and `KG` available to `renderVals()`. To look something up from the shell:
  `node -e "const vm=require('vm'),fs=require('fs');const c={console};vm.createContext(c);vm.runInContext(fs.readFileSync('kit/v11/keel-data.js','utf8')+';this.KD=KD',c);const KD=c.KD;console.log(JSON.stringify(KD.ORDERS,null,1))"`
  (`KD.FILLS` and `KD.CANCELLED` are objects keyed by day offset: "0" is today, Fri Dec 4 2026, 1:52 PM ET.)
- Look at your board: `KEEL_PORT=8768 node tools/kshot.js <Board> --w <width> --h <height> --do '[["wait",3000],["shot","<name>.png"],["audit"]]'` → `shots/<name>.png`; read it with the Read tool. Enlarged part: `["shot","<name>-a.png",{"clip":[x,y,w,h],"scale":2}]`. Pointer and keys: `["hover","css=.cls"]`, `["click","css=.cls"]`, `["click","text=Book"]`, `["key","Space"]`, `["eval","<js expression>"]`. The run prints console errors and an audit (clipped text, overlapping text, small targets). A server is already running on port 8768 with the canvas's current runtime: do not start one.
- The existing design, to look at and to read class names from: `KEEL_PORT=8768 node tools/kshot.js G-Peek --do '[["wait",4500],["key","Space"],["wait",900],["shot","<yours>.png"]]'`.

## The board file
- Skeleton as in `src/G-Hours.src.html`: the `<script src="./support.js"></script>` line, `<x-dc>`, `<helmet><style>` starting with `/* @@KIT-CSS@@ */`, one root element `<div class="keel" …>` of the board's size with `<!-- @@KIT-ICONS@@ -->` inside it, and the `<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":W,"height":H}}'>` block with `class Component extends DCLogic`. Dark is the default appearance; draw dark.
- The picture is literal markup inside `<x-dc>`. Nothing is built by script (no innerHTML, appendChild, document.write). `{{name}}` is a dotted lookup into what `renderVals()` returns, never an expression; repeats `<sc-for list="{{rows}}" as="r" hint-placeholder-count="3">`; branches `<sc-if value="{{flag}}" hint-placeholder-val="{{ true }}">`; events `onClick="{{pick}}"`. A hole may sit inside a style or any attribute.
- Your own classes carry your board's prefix. Colours only through the kit's variables (`--bg --panel --sunk --line --text --muted --faint --up --down --warn --accent --tint …`). Fonts: the kit's (system) fonts; add no font link.
- No image files, no data: URIs, no emoji characters, no real logos. Charts are inline SVG (computed in `renderVals()` from `KD` data and repeated with `<sc-for>`, or drawn with `KC` as the guide describes).
- Real `<button>`s (or the kit's `.btn` elements as the kit uses them) with an aria-label when they show only an icon. Motion in CSS only, ended under `@media (prefers-reduced-motion: reduce)` and under the root class `motion-off`. No global key handlers, no timers.

## What "done" means
- The build prints no error; the kshot run prints no console error; the audit reports no clipped text. (An "overlappingText" between the words of a sentence and a hole inside the same sentence is a false alarm.)
- You LOOKED at the picture, whole and enlarged, at least three times, and repaired what you saw: misaligned numbers, labels that touch, a chip over a candle, cramped rows, anything that looks unfinished. Compare with the existing design's picture: your board must look like the same app, and better.
- Every figure agrees with `KD`. No text under 11 px. Contrast of text against its ground at least 4.5 : 1.
- You wrote your report file (the path your brief names) as JSON and gave the same as your final answer.
