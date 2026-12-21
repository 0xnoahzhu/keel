# Real macOS 27 reference captures (read-only)

Captured on this Mac: macOS 27.2.1 (26B131), 2x display, system appearance Dark, Liquid Glass slider at its default (middle), accent multicolour (blue), standard SwiftUI / AppKit components with default styling and dummy rows. Every full-window image is 2880 × 1800 px = 1440 × 900 pt (divide pixel measurements by 2 to get pt = CSS px). The transparent corners are the window's real rounded corners.

> **Read the section "What is in this folder now" first.** The table below describes the original capture set of 2026-12-06. Most of those files were lost while work was paused after 2026-12-06 (the loss was found on 2026-12-13), and only a part could be restored: a file name in the table that is not listed under "What is in this folder now" no longer exists.

**These images are a fixed reference set. Do not rebuild, run or modify the capture program (`ref/app/`), and do not compile or run any native code: the owner asked for mockups only. Measure from the pixels (python3 + PIL) and from the JSON below.**

| file | what it shows |
|---|---|
| `main-dark-active.png` | THE reference: the main window, key and active, dark, over a neutral grey backdrop. Edge-to-edge glass sidebar (window controls on it, round sidebar toggle, pinned Filter field, section headers, rows with accent icons, selected row = grey rounded highlight with semibold label, trailing counts); toolbar with no bar background (bare title and subtitle; the tabs-role control Portfolio / Trade / Charts; a merged glass group of two symbol buttons; a text button in its own group; a bell with a red badge; the inspector toggle; the one prominent tinted action; the trailing search field); an opaque table (header with column separators and a sort chevron, alternating rows, the focused selected row in accent blue with rounded ends, right-aligned numbers); the edge-to-edge inspector with a grouped form (label–value rows, pop-up button, value segments Buy / Sell, stepper beside a field, checkbox, switch, slider, capacity level indicator, placeholder text field, a bordered and a prominent push button) |
| `main-dark.png`, `main-light.png` | the same window, active look, dark and LIGHT, over a neutral backdrop |
| `main-dark-over-colour.png`, `main-light-over-colour.png` | the same over a colourful backdrop: shows how much the sidebar, inspector and toolbar glass take from what is behind the window |
| `main-dark-over-white.png`, `-over-black.png`, `-over-stripes.png` | the same dark window over white, black and striped backdrops (glass response to the backdrop) |
| `main-dark-with-shadow.png` | the window alone with its real shadow in the alpha channel (3104 × 2024 px) |
| `menu-pulldown-dark.png`, `menu-submenu-dark.png` | a pull-down menu open from a toolbar button: glass menu, shortcuts right-aligned, a checked item, a dimmed item, separators, a highlighted item with a submenu (no menu icons: the macOS 27 default) |
| `menu-context-dark.png` | a context menu on a table row (no shortcuts, no icons; the clicked row gets a blue outline) |
| `menu-popup-dark.png` | a pop-up button's menu (current value checked) |
| `menu-*-alone.png` | each menu's own window on transparency: exact shape, corner radius and shadow |
| `crop-toolbar-left.png`, `crop-toolbar-right.png`, `crop-sidebar.png`, `crop-inspector.png`, `crop-menu-submenu.png`, `crop-menu-context.png` | crops of the above for close reading |
| `small-window-over-colour.png` | a small window (720 × 460 pt) over a colourful backdrop: the sidebar's translucency is clearly visible; the sidebar toggle, a bare title, one glass group |
| `small-window-inactive.png` | the same window when it is not key: window controls grey, title and sidebar text dimmed, glass receded |
| `metrics/main.json` | values read from the live window: `window.titlebarPlusToolbarHeight`, `window.trafficLights`, `window.views[]` and `window.layers[]` (frames of the split view, table rows, cells, the scroll pocket), toolbar items, system settings |
| `metrics/menu-*.json` | menu font, items, states |

## Numbers read from the live objects (pt)
- Title bar + toolbar zone: 52 high. Window controls: three 14 × 14 circles at x = 19, 42, 65 and y = 19.
- Scroll pocket (the uniform-toolbar backing behind toolbar + pinned table header): 80 high = 52 toolbar + 28 table header.
- Table: rows 24 high; the first row starts at y = 85; cells start 16 in from the pane edge; alternating rows are white at 4.7 % over the window colour; the window colour is rgb(30, 30, 30) in dark.
- Split view in this capture: sidebar 144 wide (the system default for this window: Keel may choose its own width), inspector 270 wide.
- Menus use the 13 pt system font.
- Sampled colours (dark, neutral backdrop): sidebar about rgb(39, 39, 39), content rows about rgb(41, 41, 41) / rgb(30, 30, 30), inspector about rgb(40, 40, 40); light: sidebar rgb(237, 237, 237), content rgb(244, 245, 245), inspector rgb(235, 235, 235).
Everything else (glass group height and radius, the tabs control, control heights and radii, sidebar row height and selection inset, menu radius and item height, shadows, the window corner radius) must be measured from the pixels.

## Not captured (no reference image exists: follow `docs/LIQUID-GLASS-RULES.md` and stay consistent with what IS captured)
Popover, sheet, alert, the Settings window, tooltips, the toolbar while content is scrolled beneath it, control sizes other than those in the inspector, hover and pressed states, focus rings, light-appearance menus, the Liquid Glass slider at its clear and tinted ends, Reduce Transparency and Increase Contrast.

## What is in this folder now (restored 2026-12-13)
The original capture files were lost when the temporary folder was emptied. The files below were restored from the copies kept in the session records. Nothing was re-captured, and nothing may be: mockups only, no native code.
- Lossless crops, original pixels (2x): `crop-toolbar-left.png`, `crop-toolbar-right.png`, `crop-sidebar.png`, `crop-inspector.png`, `crop-menu-submenu.png`, `crop-menu-context.png`, `menu-context-alone.png`, `menu-popup-alone.png`, `menu-pulldown-alone.png`, `small-window-inactive.png`, `small-window-over-colour.png`. Measure from these.
- Whole-window views, JPEG at 2419 x 1512 (0.84 of the original 2880 x 1800, so 1 pt = 1.68 px here): `main-dark-active.jpg`, `main-light.jpg`, `main-dark-over-colour.jpg`. Good for layout, proportions and colour; do not take sub-point measurements from them.
- `earlier/`: earlier takes of the same window and menus (`main-dark.jpg`, `main-notint-light.jpg`, `main-realactive-dark.jpg`, `menus-pulldown-dark.jpg`, `menus-popup-dark.jpg`, crops). Use only when the files above do not show something.
- `earlier/` also holds eight first attempts of the capture program at the small window (720 × 460 pt, 2 px per pt), recovered from the session records on 2026-12-14: `p1-dark-noframe.png` and `p2-fakekey-noframe.png` (the window alone on transparency, dark, not key: grey window controls, dimmed title and sidebar text; the two look the same); `p3-fakekey-noframe.png` and `p5-graphite-noframe.png` (the same window with title and sidebar text at full strength while the window controls stay grey; whether this is a real key-window look is not known, so take the active look from `main-dark-active.jpg`); `p4-crop.png` (enlarged crop of the window controls and the sidebar toggle in its round glass button); `p5-crop-bottom.png` (enlarged crop of the bottom-left corner over a red backdrop: the sidebar glass takes on the red, the content pane does not, and the corner radius can be read); `p9-flag-both.png` and `p10-event-both.png` (the window with its shadow over a backdrop of colour stripes, not key; the two look the same). `earlier/p5-blue-both.png` is the same file as `small-window-over-colour.png`.
- Not restored: `main-dark.png`, `main-light-over-colour.png`, the over-white / over-black / over-stripes set, `main-dark-with-shadow.png`, `menu-pulldown-dark.png`, `menu-submenu-dark.png`, `menu-context-dark.png`, `menu-popup-dark.png`, and `metrics/*.json`. The numbers that were read from the metrics files are the ones listed under "Numbers read from the live objects" above; treat that list as the record.
- Where a brief or spec names a `.png` that now exists only as `.jpg`, use the `.jpg`.
- The sidebar rows in the captures ("FX Majors", "Futures", "Rates") are filler text of the capture window. Keel covers stocks and options only: never copy those rows.
