# Lock screens, round 5: a screen of its own that is a page of this app

Written by the lead assistant on 2026-12-21, 03:20. It replaces r13/LOCK4.md for the design. LOCK4.md's last section, "How the locked window is built", still describes the files you copy.

## The owner's words, in order
- 12-21 02:15, on the six designs of round 2: "None of the lock screens will do, give me a few more sets"; "The empty chart lock screen is the best of these, but it still will not do". Empty chart is the board Q-Lock-Chart; picture shots/lead-lc-dark.png.
- 02:32: "It does not really go with the main interface".
- Round 4 then showed the main interface with every text turned into a placeholder bar and a glass group floating on it (Q-L4-Glass). 03:08: "Wrong direction". 03:11: "It still needs a real interface, not just a space laid over the top".

## What this means (the lead's reading)
1. The lock screen is a SCREEN OF ITS OWN: an opaque interface that fills the window. Nothing of the app shows through, and it is not a card floating over the app.
2. It must look like one more page of the same app. Put shots/lead-lc-dark.png beside shots/tbf-trade-open.png (the main interface) and you see why round 2 did not: a blue radial glow where the app's ground is flat graphite; a 120 px bold poster clock and a large header where the app's type is small and exact; a custom pill for the PIN where the app has fields; no toolbar, no panels. The same palette, a different language.
3. Empty chart is still the owner's favourite idea: the app's own chart, at rest.

## Rules of this round
- Flat grounds from the kit (--bg, --side, --panel, --sunk); hairlines --line; chart grid --grid. NO glow, gradient, vignette, coloured light, texture, illustration or ornament.
- The app's window chrome: the traffic lights where the app has them; the toolbar row (y 24 to 76) with the kit's title block (title 13 px semibold with a muted second line) and the kit's glass groups (classes tb, tb-title, tb-sub, tb-group, tb-btn, lg). Glass only where the app uses glass (toolbar groups, the sidebar).
- Type from the app's scale only (measure what Q-Peek uses). The clock is the one large element: semibold, tabular figures, the app's figure style, 64 to 96 px (less where the design says so), never heavier than 600. Two-digit hours, "01:52"; the period (PM) small beside it; the colon optically centred between the two pairs of digits and vertically centred on them.
- Controls from the kit: the six PIN places are made like the order ticket's fields (radius --r-ctl, fill --ctl-f, hairline --bord-c); a typed character is a dot. The Touch ID button is the kit's button, "Forgot PIN?" the kit's link. One blue (--accent, --tint) for focus and the primary action, as in the app.
- The app's mark: a small rounded square with K (no icon is chosen yet). The date: "Friday, December 4". The mock moment is 1:52 PM.
- No status information: nothing about connection, account, PAPER or LIVE, prices, P&L, positions, orders, alerts, news, market state or session names. A chart at rest has its grid, its axes and a crosshair, never a series, a price or a session band. Times of day on a time axis are fine.
- English text. No slogans, emoji, logos, images, fonts or anything from outside.
- Behaviour as built (module KLK): typing fills the six places, the sixth submits, 000000 is wrong ("Incorrect PIN" and a shake), five wrong tries give the wait, Caps Lock is announced; all messages share one fixed line. Unlocking goes straight into the app behind, in 450 ms at most, at once under Reduce Motion. Cmd-L or the toolbar's padlock locks again. Dark and light must both hold.
- Finish: this owner has turned down thirteen lock screens. Exact alignments, spacing on the app's rhythm, nothing that looks like a default.

## The three designs (boards Q-L5-<Key>, 1440 x 900, they start locked)
- **Chart** (Q-L5-Chart, key chart): the lock page is the app's chart at rest and nothing else. Toolbar row: the title block reads "Keel" with the date as its second line; no other items. Below it the page is one chart drawn exactly as the app draws its Trade chart (study parts/chart.js and the chart's CSS: plot ground, grid, the axis type, the gutter on the right, the time axis along the bottom with times of day), empty. The app's crosshair stands at now: its vertical line at x = 720 passes through the clock's colon; the clock stands in the plot on that line; where the line meets the time axis the chart's own axis tag reads "1:52 PM". Under the chart, where the Trade page has its lower panels, a strip with a hairline above it carries the six places centred on x = 720, the message line, the Touch ID button and the link.
- **Sidebar** (Q-L5-Side, key side): the app's own two columns. Left, the glass sidebar exactly as in the app (its width, its glass, the traffic lights in it): it holds the mark with "Keel", the clock (as large as the column allows, 44 to 56 px), the date, the six places, the message line, the Touch ID button and the link, set like the sidebar's own sections. Right, the content pane: an empty toolbar row and the app's chart at rest (grid, axes, crosshair at now with its time tag), calm. The sidebar asks; the pane rests.
- **Quiet** (Q-L5-Quiet, key quiet): the app's empty-state language. Toolbar row with the title block "Keel" and the date. On the flat page ground, centred on x = 720 and a little above the middle: the mark, the clock, the six places, the message line, the Touch ID button, the link. No card, no chart, nothing else: everything rides on spacing, type and the fields. The baseline of the round.

## How to build
cp -R kit/app-snap/peek-lock kit/app-snap/peek-l5-<key>; cp src/Q-L4-Glass.src.html src/Q-L5-<Key>.src.html (give it your title and set prefs.lockDesign to your key). Build with: zsh tools/l4shell.sh Q-L5-<Key> kit/app-snap/peek-l5-<key>. The lock is the part "lock" of your copy (parts/lock.html, lock.css, lock.js). Make the layer .lk opaque and build your screen in it from the kit's classes. The redaction under it may stay. The prototype behind the lock is an older state of the app (its right drawer and toolbar are being redesigned): leave it as it is.

## The match check (do it and report the numbers)
Shoot Q-Peek unlocked and your board locked, in dark and in light. (1) Sample pixels: the page ground, a toolbar glass group, a hairline: the same colours in both pictures. (2) With an eval over your lock layer list every font-size and font-weight in use: all from the app's set, plus the clock. (3) List the radii in use: the app's. (4) Put the two pictures side by side at one third of their size and look: one app or two? Write down the three things that least belong, fix them, and repeat at least four times.
