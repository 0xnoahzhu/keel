# Lock screens, round 4: the main interface, locked

Shared sheet for everyone who works on the lock screen from here on. Written by the lead assistant on 2026-12-21, 02:35. It replaces `r13/LOCK3.md` (round 3 was stopped after eight minutes; its unfinished sources `src/Q-L3-*.src.html` are not used) and, for the design, `r13/LOCK.md` (round 2).

## What happened

- Round 1 (page r11, six designs) and round 2 (page r13, six designs `Q-Lock-…`): the owner picked none. On 2026-12-21 at 02:15: "None of the lock screens will do, give me a few more sets" and "The empty chart lock screen is the best of these, but it still will not do".
- The lead asked what is wrong with them. The owner, at 02:32, while looking at the prototype of the main interface: **"It does not really go with the main interface"**.

## The lead's reading (not the owner's words)

Every lock screen so far was a separate picture laid over the window: a cover with a huge poster clock, a backdrop of its own and an ornament. The main interface is something else: a window with an edge-to-edge glass sidebar, a toolbar of glass capsules, flat graphite grounds, panels with hairlines, dense tables, small system type with tabular figures, one blue for selection. Sharing a palette was not enough. Empty chart was probably the best of round 2 because it was the only one that looked like a piece of the app.

**So in this round the lock screen is the main interface itself, locked.** When Keel locks, the window stays what it is: the same sidebar, the same toolbar, the same page. Every text and every figure turns into a neutral placeholder bar (what SwiftUI calls redacted), charts empty out, colour goes, nothing can be clicked; and one of the app's own components carries the time, the mark and the way in. On unlock the bars turn back into the content: the owner's rule "straight into the app" becomes visible.

## What is binding (the owner's decisions)

1. **No status information** while locked: nothing readable is left of connection, account, PAPER / LIVE, prices, P&L, counts and badges, orders, alerts, news, market state or session names. After redaction no text of the app can be read, no gain or loss colour remains, no chart series remains, banners and badges are gone.
2. **The clock**: two-digit hours ("01:52"), figures of equal width, the colon on the centre line of the lock group; that line is the window's centre, x = 720, wherever the design allows it (say so where it does not). With a 12-hour clock the period (PM) hangs outside and does not move the colon. The mock moment is Friday, December 4, 1:52 PM.
3. **The app's mark** is shown: no icon is chosen yet, so a plain stand-in (a small rounded square with the letter K in a tone of the app). Do not design an icon.
4. **A way in**: six places for a six-character PIN, and Touch ID. `000000` is wrong in the mockup; any other six characters unlock.
5. **Unlocking goes straight into the app**, exactly where it was. No welcome step, no button to press afterwards.
6. While locked the menu bar keeps only Keel > Lock Keel and Quit; the other titles are dimmed.
7. English text. No advice, slogans, emoji, real logos, image files, fonts or anything else from outside.

## What "goes with the main interface" means here (rules of this round)

- **Only the app's own means**: its grounds (`--bg`, `--side`, `--panel`, `--sunk`), hairlines, the kit's Liquid Glass recipe exactly as the toolbar and sidebar use it, its radii, its shadows, its buttons, fields, segmented controls and tags, its type scale. No backdrop artwork, no glow, no gradient field, no ornament, no second blue.
- **The time is set like the app's own largest figure** (the Net liquidation figure of the Portfolio page: semibold, tabular), scaled up, 48 to 80 px at most. Not a poster clock.
- **The lock sits where the app would put such a thing**: a floating glass group, the preview panel, a sheet, a popover, the toolbar. Layer rule of the look: content is opaque, controls float as glass, never glass on glass, sheets are opaque.
- **Both appearances** come from the kit's variables; nothing may break in Light.
- **The charm is in the behaviour**, not in decoration: how the content closes into bars when Keel locks and opens again when it unlocks, the Peek eye in the toolbar shut while locked, the wrong-PIN shake, the timing. Everything stops under Reduce Motion.
- Honest note for the real app: the bars are a fixed template there, not the account's real rows (their number would be a count). In the mockup they come from the page that is behind.

## The designs of this round

Boards `Q-L4-<Key>`, each the WHOLE prototype (1440 x 900) that starts locked: unlock it and you are in the working prototype; ⌘L or the toolbar's Lock button locks it again.

- **A `Q-L4-Glass`** (built first, with the foundation): the redacted Portfolio page, lightly dimmed, and over it, centred on the window, one floating Liquid Glass group: the mark, the time, the date, the six places, Touch ID.
- **B `Q-L4-Panel`**: the lock is a preview panel, the component the whole design is named after: the shell of the prototype's own panel (title bar, head, body, command row), floating, centred. Its title says Keel is locked; its head carries the time; its body the six places; its command row "Unlock with Touch ID".
- **C `Q-L4-Chart`**: the owner's favourite idea of round 2, in place: the Trade page, redacted, and the page's own chart, emptied, shows the time where the crosshair's readout would be. The six places sit where that page would put an input (under the chart or in the ticket's place).
- (D, the system's sheet, was left out on 2026-12-21 at 03:00: it would look like A.)
- **E `Q-L4-Toolbar`**: the lock lives in the toolbar: its centre holds one glass field for the PIN with the Touch ID glyph (where a browser has its address field); the redacted page fills the window; the time stands in the page in the app's type.
- **F `Q-L4-Gallery`**: the Portfolio page in gallery view, every tile blank; one tile in the middle of the wall is the lock: the time and the six places on a tile.
- **G `Q-L4-Popover`**: the page redacts and a popover hangs from the very toolbar button that locks (the padlock next to the bell): the time, the six places, Touch ID.

## How the locked window is built

(Written 2026-12-21 by the assistant who built the foundation and design A. Read all of it before you copy anything.)

### The files

| What | Where | Who changes it |
|---|---|---|
| The app kit for round 4 | `kit/app-snap/peek-lock/` (a copy of `kit/app-snap/peek`, 2026-12-21) | you copy it; see below |
| The redaction (the locked window) | `kit/app-snap/peek-lock/parts/redact.css` (+ `redact.html`, a note only) | **nobody**: every design shares it |
| Root classes `is-locked`, `is-opening` | `kit/app-snap/peek-lock/core.js`, the line `out.app = memo(R, 'app', …)` | nobody |
| Menu bar while locked (Keel active, other titles dimmed) | `kit/app-snap/peek-lock/parts/chrome.js` (`menus`, `titles`) | nobody |
| The lock's behaviour (PIN, Touch ID, messages, lockout, Reset alert, unlock timing) | `kit/app-snap/peek-lock/parts/lock.js` (`KLK`) | only the design key `DESIGN` |
| The lock group's markup | `kit/app-snap/peek-lock/parts/lock.html`, fragment `group` | **you** |
| The lock group's CSS | `kit/app-snap/peek-lock/parts/lock.css`, section "design A" | **you** |
| The board | `src/Q-L4-Glass.src.html` (a copy of `src/Q-Peek.src.html`) | you copy it |
| Build | `zsh tools/l4shell.sh <Board> <AppFolder>` → `project/<Board>.dc.html` | use as is |

### How the redaction works
- Core puts `is-locked` (and the old `cr-locked`) on the board root while `A.st.lock.on`; it adds `is-opening` while `A.st.lock.phase === 'out'` (the unlock wave). Everything in `redact.css` is scoped to `.keel.is-locked .win`, the window. The lock group is drawn outside `.win` (the overlay of the part lock), so it is never redacted.
- **Texts become bars** by CSS only: every element in the window gets a transparent text colour and a thick underline pulled up over its glyphs (`text-decoration-thickness: .6em`, `text-underline-offset: -.66em`) in `--rd-bar`, a tone between `--sunk` and `--line`. The bar is exactly as wide as the text, follows ellipsis and wrapping, and grows with the font (the Net liquidation figure gives a big bar). Fields get a painted bar instead (their value cannot be underlined); placeholders go transparent.
- **Colour goes** by overriding the kit's colour variables inside `.win` (`--up --down --warn --accent --c-g --c-r --red --tint --sel-row …` and their `-rgb`, `-ink`, `-soft` forms) with one neutral grey. So no gain, loss, warning or selection colour is left, whatever class drew it.
- **Pictures empty**: inside every SVG of the window that is not a glyph, everything except `.ch-grid` is hidden (series, candles, volume, levels, sparklines, the timeline, session bands). Chart level tags (`.ch-lab`), book depth bars, range markers, the hours bars' session segments and the "now" mark are hidden or made one tone.
- **Glyphs**: navigation and toolbar glyphs (`svg.ic` in `.tb`, `svg.side-ic`) stay, dimmed to `--muted` at 55%; all other icons (status glyphs, bells in rows) are hidden. The board draws a shut eye (`.rd-eye-shut`) beside the open one in the Peek button; the redaction swaps them. The padlock button shows the toolbar's "on" fill.
- **Badges, chips, tags, banners, hints**: badges, dots, the hint row, the banner and the row buttons are hidden; tags and chips lose their fill and keep a bar. Row and tile selection is off.
- **Nothing works**: `pointer-events: none` on the whole window (no click, hover, scroll, tooltip); the part lock swallows every key (`KLK.key`); the menu bar keeps Keel > Lock Keel and Quit and dims the other titles.
- **Transitions** (CSS transitions, no JS): locking, each text fuses into a bar in its own colour and settles to the bar tone in 250 ms. Unlocking (`is-opening`, 450 ms, `KLK.OUT_MS`): bars fade and texts and fills come back in a wave set by `--rd-d` on regions: the page 60 ms, its top rows 110 ms, the toolbar 150 ms, the sidebar and inspector 210 ms (each 220 ms long). Then core unlocks and the app is exactly where it was. Under `prefers-reduced-motion` or Settings' motion-off both are instant (`KLK` also skips its wait).
- Checked on 2026-12-21 (pictures `shots/l4-r3-*`, `l4-r5-*`): Portfolio list and gallery, the four tabs, Trade, Charts, Notifications, the preview panel open, the ticket open, dark and light. A text check (`tmp/l4/readable.js`, every visible text node in `.win` with a non-transparent colour) finds 0 readable texts locked (318 unlocked); `tmp/l4/colors.py` finds no pixel in the kit's gain or loss colours and no saturated pixel in the window outside the lock group (the main traffic lights excepted).

### The lock group (what a design owns)
- Markup: `lock.html`, fragment `group`. It is included by the fragment `overlay`, which also holds `.lk` (the layer over the window: it catches every pointer event), `.lk-scrim` and the Reset alert. Keep `overlay` as it is unless your design needs the scrim gone or different.
- Values you can use in the group (from `KLK.vals`, all under `lock.`): `hh mm per date timeLabel` (01, 52, PM, Friday, December 4), `cells` (six `{cls}`: `lk-cell`, `on` when typed, `cur` for the next), `cellsCls` (`lk-cells`, `bad` while it shakes, `off` while waiting), `msg` and `msgCls` (one line: the label "Enter 6-character PIN" or one message; `bad`, `warn`, `note`), `showTouch touch touchLabel touchCls` (`btn lgc lk-touch`, `busy`, `off`), `forgot`, `phase`, `cls` on the layer (`lk d-<design>`, `out` during the wave, `wait`, `okay`).
- Behaviour you get for free: typing anywhere fills the places; the sixth character submits; `000000` is wrong (shake, "Incorrect PIN"); five wrong → "Too many attempts. Try again in 0:30" counting down; Caps Lock and Space messages; Touch ID button → 760 ms → unlock; Forgot PIN? → the Reset alert.
- CSS: `lock.css`. Keep the "shared" parts (the layer, the scrim, the behaviour classes at the end); replace the section "design A" with yours. Hide or fade your group under `.lk.out` within about 150 ms, so the wave is seen.
- The colon: design A measures its colon ink at x = 715 to 724 (centre 720) in `shots/l4-r3-portfolio.png`. Measure yours the same way.

### How to start locked on another page or view
In your board source, the `state = KA.init({ … })` line of `class Component`: `lock: { on: true }` starts locked; `nav: { page: 'trade' }` (or `charts`, `notifications`) chooses the page; in the board's existing `own: { … }` object, `mode: { portfolio: 'gallery', … }` chooses gallery view and `peek: true` should open the preview panel (`own_on` in the board no longer closes the panel while locked; starting with the panel open was not tested, opening it and then locking was). Keep `prefs.lockDesign` equal to your design key.

### How a variant is made (copy, change, leave alone)
1. Copy: `cp -R kit/app-snap/peek-lock kit/app-snap/peek-lock-<key>` and `cp src/Q-L4-Glass.src.html src/Q-L4-<Key>.src.html`. Never edit `peek-lock` itself or another designer's copy.
2. Change only: in your kit copy, `parts/lock.html` (fragment `group`, and `overlay` only if your design needs it), `parts/lock.css` (the design section), and `DESIGN` in `parts/lock.js`; in your board copy, the `<title>`, `prefs.lockDesign`, and the start page or view if your design needs one. A design that lives in the window's own furniture (the toolbar, a tile, the chart, a popover) may add markup to the board for it, but must not touch the redaction.
3. Leave alone: `parts/redact.css`, `core.js`, `parts/chrome.js`, the rest of `parts/`, the rest of the board. If your design truly needs a different redaction, say so in your report instead of changing it.
4. Build: `zsh tools/l4shell.sh Q-L4-<Key> kit/app-snap/peek-lock-<key>`. Look: `KEEL_PORT=8768 node tools/kshot.js Q-L4-<Key> --w 1440 --h 900 --do '[["wait",4500],["shot","l4-<key>.png"]]'`. The step files in `tmp/l4/` (`pages.js` every page locked with the text check, `motion.js` the group's states and the relocks, `freeze.js` a transition frozen mid-way) take the board name on the command line and work for any variant.
