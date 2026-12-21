# Part review: the one review sheet

Core's review (`st.review`, opened only by `A.do.review(spec)`) drawn as the kit's opaque sheet, centred over the dimmed window, 520 wide, at most 720 high (the body scrolls). Prefix `rv-`. Files `kit/app/parts/review.{html,css,js}`. No slice: the state machine is core's.

## Fragment
`overlay` (included by `<!-- @@OVERLAYS@@ -->`). It draws while `st.ui.sheet.id === 'review'`.

## Options
`{mode: 'LIVE' | 'PAPER'}`: the account mode to show (default `KA.badge().mode`). LIVE turns Confirm into "Confirm on LIVE" in the warning style.

## What the shell provides
`review: true` (or `{mode}`) in `KA.vals` on every render, so the sheet appears when core opens it.

## What it shows
- First line: PAPER / LIVE tag and "Account U•••4821"; the title by kind: Review Order, Review Change, Close Position, Review Combo, Exercise Option.
- The sentence (`st.review.sentence`), large.
- Modify: Before / After table of `changes`; the hours widget says hours cannot change on a working order.
- Close: "This also cancels: …" and "Realizes about … (Keel estimate)".
- Combo: legs, net debit or credit, largest loss and gain. Exercise: Exercise or Do not exercise (lapse), "Sent to IB as an instruction", what happens to shares and cash.
- Stock and ETF orders: the read-only coverage bar `hours.bar` with its sentence.
- IB preview: "Asking IBKR…" with a spinner; then margin before / change / after (initial, maintenance), equity with loan, "Est. $a – $b" commission; outside-hours margin line when hours are not Regular. Refused: IB's text in the loss colour and its fix buttons (`A.do.reviewFix(i)`); no fixes: "This order cannot be sent."
- Suggested size: "IBKR suggests at most N shares" with Use This Size (for a draft).
- Warnings: one row each; a must-tick warning has a checkbox and stays highlighted until ticked (`A.do.reviewTick`).
- Buttons: Cancel (Esc) and Confirm (Return, only when `armed`). A thin line fills under Confirm for its first 0.6 s; `review.why` is written beside the buttons while it is off; "Sending…" while sending.

## Keys
Return and Esc are core's (`confirm()` only when armed, `cancelReview()`).

## Mock-only figures
- Outside-hours margin for Extended hours: initial margin before + 1.5 × the order's change (the mock what-if sends no outside-hours fields); Early choices say "IBKR sent no outside-hours margin for this order".
- Suggested size: shown when core's warnings include the large-order warning: 25 % of net liquidation at the order price.

## States
Live; connection lost or view only while open (Confirm off, core's `why` beside it); replay (core refuses to open the review and raises an alert); LIVE account; dark and light.

## Commands
None of its own: Cancel = Esc (`cancelReview`), Confirm = Return (`confirm`, only when armed). Fix buttons call `A.do.reviewFix(i)`, warning rows `A.do.reviewTick(id)`, Use This Size cancels the review, sets the draft's shares and opens the review again.

## IB rows (docs/IB-INTERFACES.md 2.1, 2.2)
| Row | Where | State |
|---|---|---|
| Margin outside regular hours | "Margin outside regular hours (IBKR estimate): …" or "IBKR sent no outside-hours margin for this order." | hours not Regular |
| Suggested size | "IBKR suggests at most N shares" + Use This Size | large order |
| Trading hours | `hours.bar` with its sentence | stock and ETF orders |
| Early + Day refusal 10378 | IB's text in the loss colour, Use Early, Use Extended hours | refused |
| Modify a working order | Before / After table; the hours widget's locked line | kind modify |
| Commission | "Est. $a – $b" | preview in |

## Known limits
Core's `KA.badge()` is always PAPER; LIVE is shown through the option `mode`. An option close shows no margin rows because the mock what-if has none for options ("IBKR sent no margin change for this order").
