# design/mockup-src: the source of the approved mockup (a snapshot)

Copied from the design working tree on 2026-12-21, after the last design changes (the New Alert window, Lock Screen Stocks in Settings, Hide Details on the Trade page, drag to reorder the market strip). This is the design of the whole app.

- `app/core.js`: state, actions, the mock clock and the engines (replay, alerts, orders).
- `app/parts/`: one feature per part, each as `<name>.html` (structure), `<name>.css` (measures and colours), `<name>.js` (values and behaviour) and `<name>.ready` (what the part does, in words). `ORDER.txt` is the load order.
- `kit/keel-data.js`: the mock universe (symbols, the day's prices, account, positions, orders, news). `kit/keel-chart.js` and `kit/keel-ui.js`: chart drawing and shared controls.
- `Q-Peek.src.html`: the page shell (the tokens for light and dark, the window frame, the start state). The files it includes that are not parts are under `inc/` with their original paths (the Space preview panel and its kinds are there).
- `alerts/`: the checked rule model of alerts (`qa-model.js`) and the list of conditions.

It is JavaScript for an HTML mockup: read it for behaviour, wording, numbers, sizes and colours. Do not port its structure.
