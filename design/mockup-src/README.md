# design/mockup-src: the source of the approved mockup (a snapshot)

Copied from the design working tree on 2026-12-21 and refreshed on 2026-12-23: with the diluted cost, the page History, the toolbar with its search field for symbols, the places of the unlock button and of the stock on the lock screen, and the entries of the window Make Card. On the evening of that day twelve places followed that the final audit (`docs/dev/reviews/AUDIT-1.md`) and the rehearsal had found wrong in the prototype itself. On 2026-12-24 came the messages that grow out of the bell, the names of the hours, Tape's black and white, the new icons and, in the evening, the glass of the controls (`inc/r13/glass.css` and `glass.js`: which controls are glass and which never are stands at the head of the first). The drawings of the 30 cards are not here: `docs/dev/cards` makes them for the app. This is the design of the whole app.

- `app/core.js`: state, actions, the mock clock and the engines (replay, alerts, orders).
- `app/parts/`: one feature per part, each as `<name>.html` (structure), `<name>.css` (measures and colours), `<name>.js` (values and behaviour) and `<name>.ready` (what the part does, in words). `ORDER.txt` is the load order.
- `kit/keel-data.js`: the mock universe (symbols, the day's prices, account, positions, orders, news). `kit/keel-chart.js` and `kit/keel-ui.js`: chart drawing and shared controls.
- `Q-Peek.src.html`: the page shell (the tokens for light and dark, the window frame, the start state). The files it includes that are not parts are under `inc/` with their original paths (the Space preview panel and its kinds are there).
- `alerts/`: the checked rule model of alerts (`qa-model.js`) and the list of conditions.

It is JavaScript for an HTML mockup: read it for behaviour, wording, numbers, sizes and colours. Do not port its structure.
