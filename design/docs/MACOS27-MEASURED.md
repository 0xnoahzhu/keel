# macOS 27 measured sheet (source of every number in `kit/keel-glass.css`)

Measured with python3 + PIL from the fixed reference set in `ref/macos27/` (read-only; nothing was captured or run for this sheet).
Units are pt = CSS px. Lossless crops are 2 px per pt; whole-window JPEGs are 1.68 px per pt and are used for layout and colour only.
Colours are r,g,b. Files, short names: **TL** `crop-toolbar-left.png`, **TR** `crop-toolbar-right.png`, **SB** `crop-sidebar.png`, **IN** `crop-inspector.png`,
**MC** `crop-menu-context.png`, **MS** `crop-menu-submenu.png`, **MA** `menu-context-alone.png` / `menu-pulldown-alone.png` / `menu-popup-alone.png`,
**SI** `small-window-inactive.png`, **SC** `small-window-over-colour.png`, **DK** `main-dark-active.jpg`, **LT** `main-light.jpg`, **LIVE** the list "Numbers read from the live objects" in `ref/macos27/INDEX.md`.

Two capture families exist and differ in colour. TL, TR, SB, IN, SI, SC read warm and about 7 levels lighter (rows 37,35,35 / 47,45,45; band 45,43,42).
MC and MS read neutral and equal the LIVE values (rows 30,30,30 / 41,41,41; band 35 to 36). The kit's content colours are the Graphite palette, which equals the neutral family.
Geometry is identical in both families. Glass fills below are given with the family they were read in.

## 1. Window
| what | measured | file | kit |
|---|---|---|---|
| corner | circle-equivalent radius 16.75 (least squares on the alpha edge; the real corner is a continuous curve) | SI, TL | `--r-win` 16.5 |
| top edge | a 1 pt lighter line, 67,63,61 over 36 to 46 (white about 10 %) | TL | `--win-hi` |
| window controls | three 14 × 14 circles at x 19, 42, 65 and y 19; gap 9 | LIVE, TL | `.win-ctl` |
| control colours, dark | red 246,82,70 top to 239,104,97 bottom, rims 246,196,186 (top) and 255,152,145 (bottom); yellow 251,178,1 to 254,206,50; green 0,188,0 to 81,196,59 | TL | `--wc1..3`, `--wc-rim` |
| control colours, light | same hues with a darker edge ring instead of bright rims | LT | `--wc-rim` light |
| shadow | alpha at the window's edge: 0.11 above, 0.33 beside, 0.54 below (a red backdrop of 236 darkened to 109); it reaches 30 above and 55 beside | SC | `--win-shadow` 0 19 39, black 68 % |

## 2. Toolbar
| what | measured | file | kit |
|---|---|---|---|
| zone | 52 high, no bar background | LIVE | `--tb` |
| glass group | 36 high (y 8 to 44), ends fully round; groups 7.5 to 8 apart; the last ends 8 from the window edge | TL, TR | `--h-bar`, `.tb` gap 8 |
| button inside a group | 28 circle, inset 4: icon centres 18 from the group's ends; a two-button group is 73 wide, a single one 36 | TR | `.tb-btn`, group padding 4, gap 9 |
| sidebar toggle | a 36 circle at x 96 to 132, on the sidebar | TL | `.tb-lead` |
| title, subtitle | title bold 13, cap box y 13.5 to 24, x 165 (21 after the sidebar edge); subtitle 11, y 30 to 40 | TL | `.tb-title`, `.tb-sub` |
| tabs-role control | capsule 36 high from x 549.5; selected pill inset 4 (y 12 to 40), x 553.5 to 621 for "Portfolio" (advance 51.2 + 8.2 each side); equal-width tabs | TL | `.tabs`, `.tab` |
| text group | "Transfer…" 74 wide; prominent "New Order" 79 wide, fill 7,126,254, white bold label | TR | `.tb-btn.txt`, `.lg-tint` |
| badge | 12 × 12 red, flush with the group's top right corner; digit about 6 high | TR | `.tb-badge` |
| search | 316 wide here (it flexes); glyph 12.5 at +11, text at +32.5; placeholder 164,163,163 | TR | `.tb-search` |
| glyph sizes | plus 13.5; refresh 14.5 × 16; sidebar and inspector toggles 19.5 × 15 | TL, TR | icon sprite (see note 3) |
| glass, dark (warm) | fill 73 to 76,71,70 over the band 45,43,42; selected pill 93,91,89 (+20); top rim 122 then 102, then a soft glow; dark half-point hairlines outside the left and right ends | TL, TR | `--g-fill`, `--g-rim-hi`, `--g-rim-lo`, `--g-edge`, `--g-sel` |
| scroll pocket | 80 high = 52 + the pinned 28 header; hard edge | LIVE | `.tb-edge`, `.tb-edge.th` |

## 3. Sidebar
| what | measured | file | kit |
|---|---|---|---|
| width | 144 in the capture (system default for that window) | LIVE | `--w-side` 220, resizable |
| search field | x 10 to 134, y 61 to 89 (28 high capsule); glyph and text from x 19.5; placeholder 183,180,179 | SB | `.field.search`, `--ink2` |
| search field material | at the middle of the capsule: fill 94, rising to 103 under the top edge and 100 above the bottom edge; a bright rim on both edges, 142 then 123 over the first two half-points (top), 121 then 141 (bottom); the sidebar colour (46) runs right up to the rim, with no dark line above or below; a dark hairline (17) only at the ends (re-measured 14 Dec; the earlier "+11, +7, +3" was too weak) | TL | `--ctl-s`, `--rim-s` white 18 % |
| section header | zone 28 high (y 89 to 117); 11 semibold, x 15, cap box y 103 to 111.5; colour 95,90,89 | SB | `.side-h` (colour: note 2) |
| rows | 32 apart (117, 149, 181 …); label 13 at x 46.5; icon box 19.5 × 15 at x 19.5 to 39, accent 20,139,255 | SB | `.side-row`, `.side-ic` |
| selected row | highlight x 10 to 134, y 117 to 149, radius about 7.5, fill 72,68,67 over 44,39,38 (+28); label semibold | SB | `--g-sel`, `.side-row.cur` |
| trailing count | 120,117,117, ends 21 from the sidebar edge | SB | board uses `muted` (note 2) |
| edge | a half-point line 71,67,66 at x 143.5 toward the content | SB | `--g-div` |
| glass | 43 to 46 warm; about 39,39,39 neutral; almost no colour taken from behind the window (43,39,36 over a saturated backdrop) | SB, LIVE, SC | `--g-fill-pane` 86 % |

## 4. Table
| what | measured | file | kit |
|---|---|---|---|
| header | 28 high under the toolbar zone; a 1 pt line at y 79 to 80 across the pane and a half-point softer line below it | TL, SB | `--h-th`, `--th-line` |
| column separators | 1 pt wide, 16 high (y 58 to 74), 81,79,78 over the band (white 17 %), at x 153, 268, 385 … | TL | `.tbl .th` border, `--th-sep` |
| header text | 11; 8.5 after the first separator, 11 after later ones; right-aligned headers end 10.5 before the next separator; text box y 61.5 to 72 | TL, SB | `.tbl .th` padding |
| rows | 24 high; the first starts at y 85 (5 below the line); alternating rows are white at 4.7 % | LIVE | `--h-row`, `--alt` |
| row shape | rounded rows inset 10 from the pane edges (radius about 7) in the main capture | DK | `--inset-row`, `--r-row` |
| cell text | 13; 6.5 after the row edge in the first column, 8.5 after a separator later; numbers end 9 before the separator; text box y 92.5 to 102 in the first row | TL, SB | `.tr>*` padding |
| selected row | 0,89,209 with white text (dark); 0,98,226 (light) | MC, LT | palette accent instead (note 1) |
| colours, dark | rows 30 / 41, band 35 to 36, header line 60, soft line 43 (neutral); rows 37 / 47, band 45, line 71 (warm). The band (toolbar zone + header) is lighter than the rows; in light the band is white like the rows, the header line 227 | MC, TL, LT | `--bg`, `--alt`, `--edge-bg` (#242426, opaque; the window colour in light) |

## 5. Inspector and controls (origin of IN = window 1150, 50)
| what | measured | file | kit |
|---|---|---|---|
| width | 270 | LIVE | `--w-insp` |
| group header | 11 semibold, grey 123; cap top at window y 65; x 20.5 inside the pane | IN | `.gbox-t` |
| grouped box | inset 10; first box top at window y 82; fill 50,45,44 over 44 to 46 (+5); 30 between boxes with a header, 10 without | IN | `.gbox`, `--box` |
| rows | 36 (label and value), 37.5 (pop-up), 40 (segments), 40.5 (field with stepper); each followed by a 1 pt separator 70,65,64 inset 10; label 13 at +10 | IN | `.form-row` |
| segments | 94 × 24, 47 each, selected segment filled with the accent | IN | `.seg`, `--h-ctl`, `--r-ctl` |
| field with stepper | field 80 × 24, right-aligned text; chevrons 11.5 × 16.5 directly beside it | IN | `.field.num`, `.stepper` |
| pop-up in a form | borderless value, then a 20 circle with the double chevron | IN | `.popup.plain` |
| checkbox, switch, level | checkbox 16 with the label 5 after it; switch 36 × 16; level indicator 126.5 × 16 | IN | `.chk`, `.sw`, `.lvl` |
| push buttons | 24 high; "Preview" 72 wide, "Submit Order" 105 wide (padding 12.75) | IN | `.btn` padding 13 |

## 6. Menus
| what | measured | file | kit |
|---|---|---|---|
| body | pull-down 245 × 200 (7 items, 2 separators), context 200 × 152 (5 + 2), pop-up 109 × 106 (4): padding 5, item 24, separator 11 | MA | `.menu` padding 5, `--h-mi`, `.mi-sep` |
| corner | circle-equivalent 13 (squared error 134 at 11, 55 at 12, 20 at 13, 35 at 14) | MA | `--r-menu` |
| highlight | inset 5 from the menu's edges, radius 7, 0,122,255 with white text | MC | `.mi` margin 5, radius 7 (colour: note 1) |
| text | 13; label 17 from the edge, or 30.5 with a check column; check glyph 9 × 9 at x 13.5 to 22.5 | MC, MS | `.mi`, `.menu.ck`, `.mi.chk` |
| shortcut, chevron | shortcut ends 16 from the right edge, 119,120,122 (white about 28 %); submenu chevron 5.5 × 9 ending 18.5 from the edge | MS | `.mi-k` (colour: note 2), `.mi.sub` |
| separator | 1 pt, white 14 %, from 16 (30 with a check column) to 16 from the right edge | MC, MS | `.mi-sep`, `--mi-sep` |
| submenu | overlaps the parent by 5.5; its top is 5 above the parent item's top | MS | board: x − 5, y − 5 |
| material | fill 54 to 64 over table rows, 72 to 76 over the inspector; top rim +48, +22, then +4 fading over 2 pt (mirrored below); sides: dark hairline 12 to 17 outside, +6 inside | MC, MS | `--g-fill-menu`, rim lines |
| shadow | alpha 0.17 just below, 0.12 beside, 0.07 above the body; half of that 16 below; gone by 45 | MA | `--g-shadow-pop` 0 10 33, black 24 % |

## 7. Light appearance and the inactive window
| what | measured | file | kit |
|---|---|---|---|
| light surfaces | rows 255 / 244,246,245; header and toolbar band 255; sidebar 237; inspector 234 to 236; grouped box 228; selected sidebar row 208; section header text 144 | LT | palette `--bg` 245 (note 1), `--gp-rgb` |
| light glass | groups 236 to 246 over the sidebar, white rims (250 to 253) and a soft shadow; sidebar search = sidebar colour with a white line above and below and a grey hairline (170 to 183 beside, 223 above and below) | LT | `.keel.light` glass variables |
| inactive | window controls flat 79,76,74 (white 17 %); title 94 (about 30 %); toolbar glyphs about 33 %; toolbar group fill 58,57,56, flat and with no rim (active: 68 to 70 with the rim 117, 96, 78); sidebar labels 133 (about 37 to 42 %), section header about 25 %; toggle fill 63 against 75; selected row 57 against 72; content text is NOT dimmed (222) | SI | `.keel.inactive .win` (the kit keeps sidebar labels at 64 % and toolbar text at 50 %: note 2) |

## 8. Type
System font. 13 body, 11 for headers, subtitles and help, 10 for the badge. Text widths rendered by headless Chrome with `-apple-system` match the crops
within half a point with no CSS tracking ("Portfolio" 51.2 wide at 13), so the kit sets none. [TL against `kit/_work/gkm/font.json`]

## Notes: where the kit departs from these numbers on purpose
1. Palette against system colours. Everything the system draws in its accent (selection, the prominent button, the default button, value segments, checkbox,
   switch, the menu highlight) uses `--tint` = 61,109,179 with white text (5.2:1) in dark and in light: the palette's saturated blue, not system blue
   (0,122,255 in menus, 0,89,209 in the selected row). The lighter palette accent 134,171,226 stays for content marks, sidebar icons and the focus ring.
   Light content is the palette's 245, not white. The level indicator fills with the tint, not the system's green (green means "up" in Keel).
2. Legibility. Menu shortcuts are white 50 % (system 28 %), sidebar counts use the palette's muted grey (156, system 120), the toolbar search placeholder is 180
   (system 164), section headers use the muted grey (156; system 95 in the sidebar, 123 in the inspector). Dark glass dims its backdrop to 90 %.
   In an inactive window the kit dims sidebar labels to 64 % (system about 40 %) and toolbar text to 50 % (system about 30 %), because the sidebar carries prices.
   Header text sits 2 px right of cell text in every column: that is the real table (8.5 / 11 after a separator against 6.5 / 8.5), not an error.
3. The sprite's sidebar and inspector glyphs draw about 17 × 14 at 22 px; the real ones are 19.5 × 15 with inner detail lines.
4. Not captured, so built from `docs/LIQUID-GLASS-RULES.md` and kept consistent with the above: popover, sheet, alert, Settings window, tooltip, banner, note,
   hover / pressed / focus states, light menus, the clear and tinted ends of the glass slider, Reduce Transparency, Increase Contrast, Show Borders.
5. Menu bar height, unresolved. The measurements taken with the captures recorded a 30 pt menu bar on the owner's Mac. That file was lost with the working tree
   on 2026-12-11 and the figure survives only in a progress summary. The kit draws 24 px, the height `docs/LIQUID-GLASS-RULES.md` section 19 gives. A built-in
   display with a camera housing has a taller menu bar than an external display, which may explain the 30; this was not checked. The owner's eye decides.
