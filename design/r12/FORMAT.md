# How a style board is written, built and looked at

Working tree: <design working tree>   (run everything from there)

## Files
- You write ONE file: src/F-<Key>.src.html (copy src/F-Template.src.html and fill it in).
- Build:   node tools/kbuild.js F-<Key>          → project/F-<Key>.dc.html
- Look:    KEEL_PORT=8767 node tools/kshot.js F-<Key> --do '[["wait",2500],["shot","f-<key>.png"],["audit"]]'
           → the picture is shots/f-<key>.png (1440 x 900). Read it with the Read tool. The run also prints console errors and an audit (clipped text, elements outside the window).
           Parts of it, larger:  ["shot","f-<key>-a.png",{"clip":[0,0,720,450],"scale":2}]
           Hover and press:      ["hover","css=.some-class"]  then a shot;   ["click","css=.some-class"]
- Do not start a server: one is already running on port 8767. Do not touch any other file of the tree.

## The board file
- Keep the skeleton of F-Template exactly: the <script src="./support.js"></script> line, <x-dc>, <helmet>, one root element 1440 x 900, and the <script type="text/x-dc" data-dc-script ...> block with class Component extends DCLogic.
- All of the picture is literal markup inside <x-dc>. Nothing is built by script (no innerHTML, appendChild, document.write). Close every element, quote every attribute.
- CSS goes into <helmet><style>. Prefix your class names with the board's own short prefix so nothing collides.
  A reset such as `.x-root button { background: none }` is stronger than a single class and will silently wipe your button styles: write resets as `:where(.x-root) button { ... }` (as the template does).
- A font that fails to load falls back silently: judge by the picture, not by the style sheet.
- {{name}} in the markup is a lookup into what renderVals() returns: a dotted path only, never an expression. Repeats: <sc-for list="{{rows}}" as="r" hint-placeholder-count="3"> ... {{r.sym}} ... </sc-for>. Branches: <sc-if value="{{flag}}" hint-placeholder-val="{{ true }}"> ... </sc-if>. Events: onClick="{{pick}}" with a function from renderVals(); per row: onClick="{{r.pick}}".
  Rows of a table may be written out by hand or repeated with <sc-for> from an array in renderVals(): both are fine.
- Fonts: only Google Fonts, through one <link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=..."> line inside <helmet> (with &display=swap). Always give a fallback stack. No other network use, no <iframe>.
- Pictures: no image files and no data: URIs. Draw with CSS and inline <svg> (icons, illustrations, charts). No emoji characters: draw the little pictures. No real company logos.
- Real controls: <button> for what can be pressed, with aria-label on icon-only buttons; decorative svg gets aria-hidden="true".
- Motion: CSS only (transition, @keyframes). End every animation under @media (prefers-reduced-motion: reduce). Nothing starts hidden waiting for an animation.
- No global key handlers, no timers that change the layout.

## What "done" means
- The build prints no error; the kshot run prints no console error; the audit reports no clipped text and nothing outside the 1440 x 900 window.
  (The audit's "overlappingText" between the literal words of a sentence and a {{hole}} value inside the same sentence is a false alarm: ignore those, look at the others.)
- The owner first sees the board as a still picture: hover and press work only after they start the board with its Play button. The still picture must already carry the style.
- You have looked at the whole picture and at four enlarged quarters of it, and fixed what looked wrong: overlaps, cramped or misaligned things, text that is too small (nothing under 11 px) or too faint, numbers that do not line up.
- Every item of r12/CONTENT.md "Must be on the board" is there, with the exact figures.

## Found in the first batch (2026-12-20): typefaces and stock symbols
- Test every display face on the symbols "NVDA AMZN AVGO MSFT META VIX QQQ" at the size you use, in the 1x picture. Found: Jersey 10, 15 and 20 draw V like U (NVDA reads NUDA); Tiny5 draws V like Y; Pixelify Sans draws Z like 2 and C like O; Micro 5 is hard to read. VT323 and Silkscreen were clear. A "double strike" (text-shadow 1px) fills in the M of VT323.
- "Google Sans Flex" loads from Google Fonts but is not in the canvas's own list of families; M PLUS Rounded 1c is not in that list either. Prefer families that are certainly served; always give fallbacks.
- System faces that exist on every Mac may be used without a link: Geneva, Monaco, Menlo, Tahoma, Verdana, Courier New, Helvetica Neue, and -apple-system.
- A rising VIX is drawn red (the approved design says so: rising fear), with its + sign and an upward arrow.
- Write PAPER in capitals in the markup, not only by a font's look.

## Drawing a K-line (second batch)
- src/F-Template-K.src.html is the template plus a tested K-line: the function kline(rows, {w, h, min, max, volH}) inside the script block turns the rows of r12/CHART.md into positions (per candle: colX, colW, x, w, cx, wickTop, wickH, bodyTop, bodyH, up, cls, volH; the average lines ma5 and ma20 as "x,y x,y ..." strings; y(price) for levels and axis ticks). Copy it and extend it.
- Two ways of drawing were tested in the canvas runtime and both work: (A) one positioned <div> per candle from <sc-for>, with `style="left:{{c.colX}}px;width:{{c.colW}}px"` (a hole may sit inside a style or any other attribute); (B) one <svg> with <rect>s from an <sc-for> inside it and `<polyline points="{{k.ma20}}">`. Way A gives each candle its own :hover.
- Everything is computed in renderVals() (or in functions it calls) and drawn through holes: no drawing by script, no <canvas>.
- Look at the chart enlarged (a clip with "scale": 2) before you call it done: wicks centred on bodies, no candle touching its neighbour, levels and their labels not on top of each other, the last-price tag on the axis.
