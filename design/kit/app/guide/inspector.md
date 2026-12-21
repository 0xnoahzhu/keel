# Part inspector (prefix `insp-`)
What core's selection points at, with that thing's commands as visible buttons. Status: stage 2. Tests: `node kit/app/t_nav.js`.

## Fragment
`<!-- @@PART:inspector.main -->`: 280 to 640 wide, the full height it is given (Base: 320 x 796 in `lg lg-insp`). Header and buttons stay; the body scrolls. From 520 px wide (pass `box`) the figure rows form two columns.

## Options
`{draftRow: true, moment: true, header: true, sel: null | {kind, id}, box: {w, h}}`: `header: false` when the host draws its own title; `sel` shows that thing instead of core's selection (a preview panel).

## What it shows
- symbol (also when nothing is selected: the current symbol): last with the day's line (KC.spark), change with arrow and sign, bid x ask, sizes, the day range bar, volume against usual; outside regular hours "Close 4:00 PM … · After-hours …"; Position (or "No position."); Working Orders with Modify… and Cancel…; Alerts; three Headlines with Replay This Moment. Buttons Buy…, Sell…, Options, Set Alert… (pop `watchlist.alert`). An index: read-only, no Buy or Sell, a link to its ETF.
- position: the same, with Add…, Reduce…, Close… (`A.do.review({kind: 'close'})`), Options and "Closing cancels …".
- order: the sentence, state and note (KA.orderView), Placed (a link that replays that moment), the IB order id, "Placed in another app. Keel can only cancel it with Cancel All.", rejection text, From IBKR (short locate, price cap), the read-only Trading hours bar (hours widget). Modify… opens an inline editor whose Review Change… calls `A.do.review({kind: 'modify', orderId, patch})`; Cancel… calls `A.do.askCancel`.
- fill: time (a link: replay), session, venue, price, quantity, commission ("Commission: waiting for IBKR" while unknown), realized P&L, quote at fill time, the source ("Today (from IBKR)", "Recorded by Keel", "IB statement"), From IBKR (Liquidated by IBKR, price final or "Price may be revised by IBKR"). Buttons Show on Chart, Replay This Moment.
- alert: price, last, distance, state, "Keel watches this while it is open."; Pause / Resume, Delete (note with Undo), Show Symbol.
- Parked drafts (pinned on top): "Draft · Buy 100 NVDA limit 184.00", Resume, Discard (note with Undo); three, then "n more…".
- This Moment (only while replaying): what happened in the hour before the playhead, newest first; rows select; times replay.

## What the shell provides
`inspector: {box: {w, h}}` in `KA.vals`; the ticket replaces it while a draft is open (shell's choice).

## Core calls
`KA.positions`, `KA.orders`, `KA.orderView`, `KA.alerts`, `KA.fills`, `KA.note`, `A.q`, `A.can.trade`, `A.moment`, `KHR.vals`, `A.do.ticket`, `review`, `askCancel`, `toggleAlert`, `deleteAlert`, `resume`, `discard`, `replay`, `symbol`, `select`, `unselect`, `pop`.

## IB rows
| Row | Where | State |
|---|---|---|
| 2.2 Quote at fill time ("Quote at fill time (to the second): bid / ask") | fill: Quote at fill time (help tag holds the wording) | a selected fill |
| 2.2 Price may be revised | fill › From IBKR › Price: "Final" or "Price may be revised by IBKR" | fill with `pendingRevision` |
| 2.2 Liquidated by IBKR | fill › From IBKR | fill with `liquidation` |
| 2.2 IB's rejection reason | order state note "Rejected by IBKR: …" (core), else "IBKR gave no reason" | rejected order |
| 2.2 Held for a short locate | order › From IBKR › Short locate | order with `whyHeld: 'locate'` |
| 2.2 Price capped | order › From IBKR › Price cap | order with `mktCapPrice` |
| 2.2 Placed outside Keel | order line "Placed in another app. Keel can only cancel it with Cancel All." | order with `source: 'other'` |
| 2.3 Delayed and frozen | quote block: Delayed tag; one "Frozen since … ET" line | delayed symbol; connection lost |
Mock-only figures: quote at fill time is the fill price ± 0.02 (KD has no historical ticks); the mock has no fill with `liquidation` or `pendingRevision` and no order with `whyHeld` or `mktCapPrice`, so those rows show their "No" / "Final" / "Not needed" / "None" values.

## Decisions
- Buttons sit under the header, not at the bottom (nothing important at the window's bottom edge).
- Headlines while replaying are those up to the playhead. The volume "of usual" is against `KD.SY[sym].avgVolume`.
- A selection that does not exist at the moment shown (today's fill while replaying yesterday) falls back to the symbol.
