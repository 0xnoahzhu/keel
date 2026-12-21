# Order entry: out of the right drawer

Written by the lead assistant on 2026-12-21, 03:20.

## The owner's words
- 02:49, on the Trade page with the drawer open: "The design here is odd: the Liquid Glass controls at the top cover the side drawer".
- 03:12: "About the drawer overlapping the controls above it: what I actually mean is that the design could be improved a bit".
- 03:16: "For placing orders I think a popup might be better; the space on the right is rather crowded, not very good". "A large popup window, or see whether there is a better way to design this interaction".

## What it means
The order ticket leaves the right drawer (the 300 px column of the prototype Q-Peek; picture shots/tbf-trade-open.png). The owner proposes a large popup window and asks whether there is something better. We show three ways, each working in a copy of the prototype, so that they can try them and point. For the record: docs/LIQUID-GLASS-RULES.md prefers a panel or an inspector to a sheet for repeated entry; the owner's decision wins (project rule 6).

## What stays
Read docs/FEATURE-SPEC.md, section 4 (the order ticket) and section 9.2 (the order's trading hours), and docs/HOURS-SPEC.md. Every field and rule of the approved ticket stays. So does the review step with its 0.6 s arming delay before an order can be sent. B and S start a draft for the selected symbol; so do the Buy and Sell buttons, the row commands (Add, Reduce, Close) and an order typed into the search field. Where a chart is visible the draft's price line can be dragged. Nothing is ever sent anywhere: it is a mockup.

## The three ways (boards Q-T-<Key>, 1440 x 900)
- **Window** (Q-T-Window, key window), the owner's idea: a large order window opens over the app (about 880 x 600, centred, the app dimmed behind it, made like the app's opaque sheets). It covers the page, so it brings its own context. Left: the symbol with its live quote, a chart with the order's draggable price lines, and the book. Right: the form. Along the bottom: what the order costs and what it does to the account, then Cancel and Review. Review happens in the same window (the form gives way to the summary with the arming delay): never a sheet on a sheet. Esc closes it and keeps the draft.
- **Panel** (Q-T-Panel, key panel): the design is called Peek, and its preview panel already shows a symbol's chart, figures and commands beside the list without covering it. Here the panel is also where you order: B, S or the panel's own Buy and Sell turn the same panel to its order side (the chart with the draggable line on top, the form under it, Review at the bottom). The panel stays where it is, docked or floating, and follows the selection as before. One surface to look and to act.
- **Bar** (Q-T-Bar, key bar): an order bar along the bottom of the content pane, one line read from left to right: side, quantity, order type, price, time in force and hours, stop and target, cost, Review. It appears when a draft starts and takes about 60 px of height; the chart and the table stay whole and wide; details open upward from the item they belong to. Review turns the bar into the summary with the arming delay.
In all three the right drawer is gone from every page; if you must keep it for the option chain's strategy builder, say why. Say where multi-leg orders are built in your way and show it in at least one state. With no drawer the toolbar's trailing end is: [Back to Today, while replaying] [bell, Lock] [search field]; remove the drawer's toggle and its row when nothing is left to toggle.

## How to build
cp -R kit/app-snap/peek kit/app-snap/peek-t-<key>; cp src/Q-Peek.src.html src/Q-T-<Key>.src.html. Build with: zsh tools/tshell.sh Q-T-<Key> kit/app-snap/peek-t-<key>. The ticket and the review are the parts "ticket" and "review" of your copy; the board's own layout code (PK.lay, the drawer's markup, the toolbar) decides where they sit. r13/FORMAT.md explains the tree, the board format and the tools.
A first working version in about forty minutes. A stock order must work from start to "sent" by keyboard and by mouse on Portfolio, Trade and Charts, in dark and in light, with a clean console; that beats covering everything. Then say honestly what is not done.
