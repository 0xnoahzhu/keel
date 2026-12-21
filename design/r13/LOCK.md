# New lock screens that fit the theme

Shared sheet for everyone who draws a lock screen for canvas page r13. Written by the lead assistant on 2026-12-21.

**The request.** On 2026-12-21, an hour after choosing the Peek design, the owner wrote: "Design a few more lock screens for me to look at, true to the theme". Six lock designs exist already (canvas page r11; pictures `shots/lk0-Glass.png`, `lk0-Mirror.png`, `lk0-Lens.png`, `lk0-Poster.png`, `lk0-Frost.png`, `lk0-Plain.png`). Each is a large clock with PIN cells on a backdrop of its own: a teal, blue and purple light field, a horizon with a reflection, a round lens, poster type, a frosted blank window, a plain page. None of them says which app it belongs to, and their colours are not the app's. The owner did not pick one.

**The lead's reading of "fitting the theme"** (the owner's word for theme has meant the visual theme before: "theme colors", "theme style"):
1. **The look of the chosen design.** Peek is drawn with the glass kit: the Graphite palette (dark: window `#1E1E20`, panels `#252528`, hairlines `#38383D`, text `#E6E6EA`; light: `#F5F5F7`, white panels, text `#1D1D1F`), ONE blue (tint `#3D6DB3`, accent `#86ABE2`), Liquid Glass for controls (capsules, the sidebar), the system typeface with tabular figures, the kit's radii, hairlines and long soft shadows. Pictures of the app: `shots/pd-peek-open.png`, `shots/pd-gallery-peek.png`. A lock screen fits when someone who has just used the app sees the same hand: the same colours, the same glass, the same type, the same corners. Do not bring a palette of your own, and none of the six earlier backdrops.
2. **What the app is.** Keel is a trading tool for US stocks and options, named after a ship's keel, and in the chosen design checking is free: Space previews anything. A lock screen fits when its idea could belong to no other app.

Each designer gets one direction that ties the lock screen to the theme in its own way. The directions are in the briefs, not here.

## What must hold (the owner's decisions; binding)

Source: `docs/LOCK-SPEC.md` in the working tree. Read it. In short:

1. **No status information.** No connection state, account, PAPER / LIVE, prices, P&L, counts, order or alert text, no market state (open, closed, a session name), and no blurred version of the window from which any of it could be read. Nothing that could be mistaken for live market data either: no chart line, no candles with a shape that looks like a real day. What may appear: the time, the date, the app's name or mark, the unlock element and its messages, and ornament that is plainly ornament.
2. **The clock.** Hours and minutes with two-digit hours ("01:52"), figures of equal width, the colon exactly on the window's horizontal centre (x = 720 of 1440): hours right-aligned to it, minutes left-aligned from it. With a 12-hour clock the period (PM) hangs outside the block and does not move the colon. A date line ("Friday, December 4") may accompany it. The mock moment is Friday, December 4, 1:52 PM.
3. **The app's mark.** The owner decided that the lock screen shows the app icon. No icon is chosen yet. Where your design shows the mark, draw a plain stand-in: a rounded square in a neutral glass or panel tone with the letter K, small (40 to 64 px), and say in your report that it is a stand-in. Do not design an icon.
4. **Unlocking.** Six PIN cells (the PIN is six characters of any kind). Typing anywhere goes to the cells; the sixth character submits. A button "Unlock with Touch ID". A quiet text button "Forgot PIN?". Label "Enter 6-character PIN". Messages appear one at a time where the cells are: "Incorrect PIN" (the cells shake and clear), "Too many attempts. Try again in 0:30", "Caps Lock is on", "Spaces can't be used".
5. **A successful unlock goes straight into the app.** A transition of 0.4 to 0.5 s (none under Reduce Motion), then the app exactly where it was. No welcome step.
6. **Both appearances.** Dark and light, following the app's theme.
7. Calm, with real depth, readable at a glance from across a room, as considered as the system's own lock screen. No advice, no slogans, no emoji, no real logos, no image files.

## How a lock board is built

Read `r13/FORMAT.md` first: the working tree, the build and screenshot tools, the board file format, what "done" means. In addition:

- **Board size 1440 x 948.** The top 1440 x 900 is the screen: a 24 px menu bar (while locked only "Keel" is active; the other titles are dimmed; the clock at the right reads "Fri Dec 4  1:52 PM") and the window below it, 1440 x 876, filled by the lock cover. Under the screen, a strip 48 px high that is NOT part of the app: "Canvas controls" with two groups of small buttons: Appearance: Dark | Light, and Show: Locked | Typing | Wrong PIN | Wait | Unlocked. They let the owner see every state with one click.
- **Behaviour comes ready-made.** `kit/app/parts/lock.js` defines `KLK`: typing, the six cells, the messages, the wait after five wrong PINs, Touch ID, the unlock phases (`phase`: idle, checking, ok, out) and the reset alert. In the mockup every six characters unlock except `000000`, which is wrong. `src/_tpl/G-Lock.tpl.html` is a complete stand-alone board that uses it (the key listener, the `host()` object, `KLK.vals(host)`); `kit/app/parts/lock.html` and `lock.css` show how the six earlier designs are drawn on it. Put `/* @@PART-JS:lock@@ */` at the top of your script and use KLK for the behaviour, passing `design: 'plain'`. Do NOT include the part's CSS or its overlay fragment: every visible thing is your own markup and your own CSS, with your own class prefix. You may read KLK's state (`pin`, `phase`, `bad`, `wait`, `note`, `caps`) and compute your own class names from it. The strip's Show buttons set that state directly (Typing: three characters in `pin`; Wrong PIN: what KLK does after a wrong PIN; Wait: `wait` at 30 with its message; Unlocked: the cover is gone).
- **After unlocking** the window shows a blank silhouette of the Peek window: the glass sidebar (212 px) with a few blank bars, the toolbar's capsules as blank glass shapes, a row of blank tiles, table rows as blank bars. No text, no figures, nothing readable. Over it a small note: "Unlocked. Keel is exactly where you left it." and a button "Lock Keel  ⌘L" (Cmd-L locks again). Your unlock transition leads into this silhouette.
- **Colours.** Start your style sheet with `/* @@KIT-CSS@@ */` and use the kit's variables and its glass recipes (`kit/GLASS-KIT.md`, sections 3 and 4.1) so that Dark and Light follow the app: the root is `<div class="keel">` or `<div class="keel light">`. The backdrop is artwork and may need colours the kit has no variable for: define them as variables of your own at the top of your block, one set for dark and one for light, derived from the theme's graphite and blue. Glass needs something behind it to read: a deep gradient or a soft light field in the theme's colours, never data.
- **"Forgot PIN?"** is drawn and has hover and pressed states. It need not open the reset alert in this round.
- **Reduce Motion.** Every animation ends under `@media (prefers-reduced-motion: reduce)`. At rest at most one thing moves, slowly.

## What "done" means for a lock board

- All of FORMAT.md's "done".
- Measured, not guessed: the colon's centre is at x = 720 (within half a pixel) in every state; say the measured value in your report.
- Every text on the lock cover is one of: the time, the date, the app's name, the label, a message, "Unlock with Touch ID", "Forgot PIN?". List the texts in your report.
- You looked at the idle state in dark and in light, whole and enlarged, and at Typing, Wrong PIN, Wait and the unlock transition (photograph it mid-way), and repaired what you saw: at least four rounds.
- Seen at a quarter of its size (a thumbnail on the canvas), the board still reads: the time, and what makes this design itself.
