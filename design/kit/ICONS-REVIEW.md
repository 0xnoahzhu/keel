# Review of the icon sprite (kit/keel-icons.html)

The sprite kit/keel-icons.html holds the small line icons used by the mockups: SVG symbols named `k-...`, each with viewBox 0 0 20 20, drawn in `currentColor`.
The findings come from the saved workflow journal journal-extracts/icons.journal.json: entry 3 is the drawing report and entry 5 is the critic's review; entry 6 shows that a fix step started, but no result of it was saved.
On 2026-12-14 the assistant re-checked every finding against the current sprite by reading its markup only: a python3 script listed the symbol ids, read stroke widths, and computed the ink bounding box of every symbol from its path data (stroke half-width included, arcs and curves sampled).

## Which file was reviewed

The current sprite is not the file the critic reviewed. Evidence:

- The drawing report gives a size of 25,441 bytes; the current file is 25,372 bytes.
- The drawing report and the critique describe plus, minus, the straight arrows, list, filter, sliders, candles and crosshair as sitting on 10.5. In the current file all of them sit on 10.
- The critique describes k-options as a stem forking into two arrowheads. The current k-options is a payoff line.
- Many current coordinates are the ones the critic proposed as fixes (crosshair ticks, plus, the book spine, slider knobs of radius 1.75, target radii 6.75 and 3.5, dot-live radii 3.25 and 6.75, keyboard keys at x 6.25, 10 and 13.75).

So the critic's fixes appear to have been applied before the tree was lost, and the rebuilt file carries them. No saved record says who applied them, or whether the fixed sprite was built, rendered or looked at afterwards.

## The critic's verdict, in its own numbers

- "Not ready to ship yet, but close": 63 of 87 symbols pass as drawn, 4 need a redraw, 2 need a real fix, 10 need a half-unit centring pass, 8 need small polish.
- All 87 required ids present exactly once; nothing empty; nothing clipped (ink between 1.95 and 17.81 of the 20-unit box); light and dark render the same.
- Rendered stroke is a uniform 1.5 on every line icon except k-scale.
- Accepted, not issues: the 2.0 inner glyph of info, warning, error and help; solid transport glyphs and star-fill; softness at 20 px on a 1x display; density of live, layers and news at 16 px 1x.
- The critic checked rendered pixels (16, 20 and 32 px, dark and light). Those screenshots were in a scratch folder and are not part of the rebuilt tree.

The numbers 4 + 2 + 10 + 8 = 24 match the 24 icons named in the issue list. The split does not: by the severity labels in the issue list there are 12 "off-centre" icons and 6 "minor" ones, not 10 and 8. The verdict text also names sliders and candles among the off-centre icons, while the issue list labels them "minor". This could not be reconciled from the saved text.

## Symbol count now

The current sprite has 87 symbols, 87 distinct ids, all with viewBox 0 0 20 20. Every icon named in the critique is present. No symbol has ink outside the box: the widest is k-warning (x 1.72 to 18.28), which the critic's fix asked for. Two symbols (k-pin, k-ruler) use a rotate transform; their boxes were not computed after rotation.

## Issues and their state now

Kind follows the critique: redraw and real fix as in the verdict; centring for issues labelled "off-centre"; polish for issues labelled "minor".

| Icon | Kind | What was wrong (critique) | State now | Evidence from the markup |
|---|---|---|---|---|
| k-book | redraw | Eight detached dashes in a pyramid; does not read as an order book | no longer present (shape); legibility cannot be told | One spine M10 3.25v13.5 with three asks to the right in the top half and three bids to the left in the bottom half |
| k-options | redraw | Branch/fork glyph; right-heavy, 0.5 low | no longer present (shape); legibility cannot be told | Hockey stick M3.25 14.25H9.5l7.25-8.5 over a zero line at 40% opacity; ink box centre (10.00, 10.00). The zero line sits at y 10.5 and is solid, not dotted |
| k-pop-out | redraw | Large square with small badge square; reads as app badge or copy | no longer present (shape); legibility cannot be told | Front pane 9.75 x 8.5 with a title-bar rule, back pane about 9.75 x 8.35 cut clear of it; no arrow |
| k-wifi-off | redraw | Arcs chopped into unequal crumbs; one fragment right of the slash; slash off-centre at about (10.9, 9.3) | no longer present as described; legibility cannot be told | Both arcs concentric on the dot at (10, 16.25); slash M3.25 3.25L16.75 16.75 has its midpoint at (10, 10); two fragments on each side. The cut is on one side only: the upper-right pieces start on the slash centre line, the lower-left pieces stop 2.2 units from it. Fragment lengths 3.58 and 10.04 (outer), 3.06 and 2.53 (inner) |
| k-scale | real fix | Strokes at 2.0 and solid pans; darkest glyph; meaning unclear | weight: no longer present; meaning: cannot be told | One stroke width 1.5 for the whole symbol; pans are outlines (fill none). Ink area was not computed. Nothing in the tree says whether "scale" means a balance or the chart price scale |
| k-warning | real fix | "!" collapses into a colon; triangle smaller than info and error | no longer present (geometry); legibility cannot be told | Triangle ink y 2.49 to 17.50 (15 units, same as info and error). Stem ink 5.75 to 11.25 (5.5) over a dot of diameter 2.5: ratio 2.2:1, the same as k-info. The critic proposed 2.6:1 |
| k-crosshair | centring | Drawn around (10.5, 10.5) | no longer present | Ring r4.75 at (10, 10); ink box 2.50 to 17.50 on both axes |
| k-plus, k-minus | centring | Cross at (10.5, 10.5); minus at y 10.5 | no longer present | Plus M10 4.25v11.5M4.25 10h11.5; minus at y 10; both centred on (10, 10) |
| k-arrow-up, -down, -left, -right | centring | Shafts on x 10.5 or y 10.5 | no longer present | Shafts on x 10 (up, down) and y 10 (left, right); all four ink boxes centred on (10, 10) |
| k-drag-h, k-drag-v | centring | Shafts on 10.5 | no longer present | Shafts on y 10 and x 10; ink boxes centred on (10, 10) |
| k-list, k-filter | centring | Rows on y 5.5, 10.5, 15.5 | no longer present | Rows on y 5, 10, 15; ink boxes centred on (10, 10) |
| k-keyboard | centring | Key row centred on 10.27; four dots fuse at 16 px | no longer present (centring); fusion at 16 px cannot be told | Three keys of r1 at x 6.25, 10, 13.75; second row has keys at 6.25 and 13.75 and a spacebar from 9 to 11; frame centred on (10, 10) |
| k-candles | polish | Bodies are pills; group 0.5 right of centre | no longer present | Bodies are rectangles (2 wide, stroke 1, round join, so about 3 wide with 0.5 corners); wicks on x 5, 10, 15; ink box centre (10.00, 10.00). The body outline stroke of 1 is the only width of 1 in the sprite |
| k-sliders | polish | Knob hole 1.45 units fills in at 16 px; rows 0.5 low | no longer present (geometry); fill-in at 16 px cannot be told | Knobs of centre-line r1.75 (outer 5, hole 2) with the rule interrupted at each knob; rows on y 5, 10, 15 |
| k-target | polish | Inner gap 1.0 against outer gap 2.0; centre clots | no longer present (geometry) | Rings r6.75 and r3.5, dot r1; both gaps 1.75 |
| k-dot-live | polish | Record/radio glyph, near-twin of target; extent 13 | geometry: no longer present; meaning cannot be told | Solid dot r3.25 with a halo ring r6.75 at 40% opacity; extent 15 |
| k-pattern | polish | Zigzag reads as mountains without the label | no longer present (shape); legibility cannot be told | Neckline at y 13 (40% opacity) through the two inner troughs at y 13; outer legs end below it at y 16.25 |
| k-paper | polish | Page with two text rules; reads as document, close to k-news | no longer present (shape); difference from k-news at 16 px cannot be told | Blank dog-eared sheet; no text rules |

No issue was found still present in the markup. Every issue whose defect was about recognition at 16 px is marked "cannot be told" for that part.

## Icons the critique lists as missing

The critique's "missing" list is empty. The current sprite has all 87 ids listed in the icon sheet source src/GK-Icons.src.html, so nothing listed there is missing now.

## Observations outside the critique

- The drawing report's own weak list also names k-replay, k-live, k-layers, k-ruler, k-command, k-clock, k-dollar, k-sun, k-gear and k-news. The critic accepted live, layers and news and did not raise the others. They were not re-checked here.
- Ink boxes not centred on (10, 10) in the current file include k-play (11.38, 10.00, a solid triangle), k-calendar, k-flame and k-building (y 9.75), k-undo (y 9.62) and k-refresh and k-replay (y 9.87). The critique raised none of them; they may be intended optical centring.

## What was not checked

- Nothing was rendered or looked at as pixels. No browser, no screenshot, no build.
- Light and dark were not compared.
- Legibility at 16, 20 and 32 px, and on 1x against 2x displays, was not judged for any icon, including all redraws.
- Ink area (the critic's darkness measure) was not computed for any icon.
- Boxes of k-pin and k-ruler were not computed after their rotate transforms.
- Whether the fixed sprite is used correctly by the boards in project/ was not checked.
