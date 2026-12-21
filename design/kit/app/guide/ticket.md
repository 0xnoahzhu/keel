# Part ticket: the order form

The form for core's one draft (`st.draft`). Every number comes from `KA.ticketOf(A)`; every write goes through `A.do.draft(patch)`; nothing is sent from here: Review… opens core's review sheet (part `review`). Prefix `tk-`. Files `kit/app/parts/ticket.{html,css,js}`.

## Fragments (each reads `{{ticket.…}}`; include with `<!-- @@PART:ticket.<frag> -->`)
| Fragment | What | Box |
|---|---|---|
| `main` | all groups below in order, the body scrolls, the note and `actions` stay at the bottom | width 280 to 400, any height from about 300 (Base: 320 x 796 in the inspector) |
| `header` | symbol, name, last, change, bid × ask; Frozen / Delayed / Replay tag; modify title; "IB says your account cannot trade this: …" | width 280+ |
| `fside` | Buy / Sell (kit `seg sm`), the side as a coloured word, a line about the position | |
| `fqty` | Shares / $ / Risk $, the field with − + , the conversion line, 25% / 50% / All when selling a holding | |
| `ftype` | pop-up button; its menu is core's context menu (dimmed items carry the reason) | |
| `fprice` | the price fields the type needs, Bid / Mid / Ask, distance from last, "Price step 0.01 (from IBKR)" | |
| `fbracket` | switch "Stop and target", Stop and Target fields, loss / gain / R, the attached-orders line | |
| `ftif` | DAY GTC IOC GTD OPG (FOK for options), full-width segmented; the note line | |
| `fhours` | the finished `hours` widget (`hours.main`, or `hours.button` with `compact`) | |
| `fmore` | disclosure "More from IB" (closed by default) | |
| `footer` | the order sentence, warnings, "If it fills": amount, position after, buying power after, loss / gain, commission, margin | |
| `actions` | Clear, Close, Review… (default) and the first problem in words | width 280+, 60 high |
| `overlay` | popovers `ticket.gtd` (10 trading days), `ticket.cond` (the condition editor), `ticket.hours` (the compact hours menu); placed by `KA.place`, to the left of their button | 236 to 300 wide |

## Options (`KA.vals(A, {ticket: {...}})`)
- `compact: true`: hours as a pop-up button; its menu opens in the popover `ticket.hours`.
- `ineligible: '<reason>'`: the contract-details reason IB gives; the header line shows and Review… is off.
- `modify: '<orderId>'`: the form edits that working order instead of the draft: "Modify: Sell stop 172.00", side and type fixed, no bracket, hours locked, TIF only DAY, GTC, IOC; quantity and price edits become core's pending change (`A.do.pending`), the TIF choice stays in the slice; Review Change… opens `review({kind: 'modify', orderId, patch})`; Discard Change clears the pending change (note in area `orders`). The shell decides when to pass it (for example from an order row's Modify…).

## What the shell provides
- `ticket: {…}` in `KA.vals` whenever a draft can be open (also for the empty state), and `review: true` (the sheet).
- Nothing else: no values of the shell are read. The empty state (no draft) shows one sentence and "New Order for <symbol>".

## Keys and mouse
- In a price or quantity field: typing commits at once when it is a number or a whole word (`bid`, `ask`, `mid`, `last`, `+0.5%`, `-1`); a partial word resolves on Return or when the field is left; ↑ / ↓ one tick (Shift ten), the wheel while focused. Invalid text stays, is explained under the field and turns Review… off with that reason.
- Return: in a field with typed text, resolves it; otherwise opens the review when the form is valid (the ticket has the keyboard after a press inside it, until the selection changes).
- Esc: core's ladder first (a field loses focus); then the ticket closes and parks the draft ("Draft kept. Resume it from the Draft row." in note area `draft` when it was edited).
- Right-click anywhere in the ticket: Review…, Switch to Buy / Sell, Size In ›, Stop and Target, More from IB, Clear Ticket, Close Ticket. Every item is also a visible control.

## Commands for the menu bar (suggested)
| Command | Does | Menu, key |
|---|---|---|
| `ticket.review` (= `A.do.review()`) | open the review | Trade › Review Order…, Return |
| `ticket.close` | park the draft | Trade › Close Ticket, Esc |
| `ticket.clear` | reset the fields, with Undo (note area `draft`) | Trade › Clear Ticket |
Buy / Sell (B, S) are core's.

## Calls into core
`KA.ticketOf`, `KA.positions`, `KA.account`, `KA.orders`, `KA.orderView`, `KA.note(A,'draft')`, `A.q`, `A.do.draft / closeTicket / review / ctx / pop / note / ticket`, `A.can.trade`, `KHR.vals`, `KU.price / qty / step / convertQty / box`.

## States
Live; connection lost (header "Frozen since …", Review… off with `A.can.trade.why`); replay (Replay tag, Review… off); delayed symbol F (Delayed tag); index SPX (no draft can open: empty state with the button dimmed and its reason); empty; dark and light.

## Decisions
- The order-type menu is core's context menu anchored under the pop-up (dimmed items keep their reason as help tag).
- Steppers are − / + buttons 20 x 20 (the kit's stepper arrows are 12 px high: too small a target).
- Trailing amount or % sits in `fprice` (it is the price the Trailing stop needs), not in More from IB.
- The margin line in the ticket is "Keel estimate"; the outside-hours margin says "In the review" because only the IB preview carries it.

## More from IB (closed by default; the label counts what is set)
IB Adaptive with Patient / Normal / Urgent (dimmed outside Regular hours or for other types); one condition ("Send only when SPY is above 600.00" or "Cancel if SPY falls below 600.00", limit and midprice orders only); Good after (a time, ET, ±15 min); Show only (iceberg size, fewer than the order); the one-time stop adjustment for stop types ("At 231.00, IBKR moves this stop to 225.00 (once).", else "for stop orders only"); "Trigger on: Last (IBKR default for stocks)". In the Early choices the condition, Good after and iceberg are dimmed with the HOURS-SPEC sentence.

## IB rows (docs/IB-INTERFACES.md 2.1, 2.2)
| Row | Where | State |
|---|---|---|
| Margin outside regular hours | footer "Margin outside regular hours (IBKR estimate)": "In the review"; review line | hours not Regular |
| Price steps | fprice "Price step 0.01 (from IBKR)"; steppers and rounding | always |
| Order types the contract takes | ftype menu item dimmed "Not offered by IBKR for this contract." | when the contract's list lacks it (hook `c.offered`; the mock offers all) |
| Adjustable stop | fmore "At 231.00, IBKR moves this stop to 225.00 (once)." | stop types, More open |
| Stop trigger method | fmore "Trigger on: Last (IBKR default for stocks)" | More open |
| Valid-by-construction | inert TIF, type, bracket, hours items with their reasons | always |
| Suggested size | review "IBKR suggests at most N shares" | review, large order |
| Cancel-if condition | fmore and the condition editor | More open |
| Trading hours | fhours (the widget) | always |
| Whole shares | fqty "= 27 shares. Whole shares only." | $ mode |
| Account cannot trade this | header line, Review… off | option `ineligible` |
| Modify a working order (2.2) | modify mode: hours locked, TIF dimmed with "A working order can change its time in force only between DAY and GTC, or to IOC." | option `modify` |
| Commission (2.2) | footer "Est. $0.35 – $0.65"; review | always |

## Mock-only figures
The ticket's commission range and initial-margin change come from `KD.whatIf` (labelled Keel estimate). GTD dates are Dec 7 to Dec 18 2026.

## Known limits
Option orders cannot be drafted (core's draft is stock or ETF only), so the option contract header, FOK and "Double bid/ask" show only through code paths the demo cannot reach. A Stop limit without its stop price is caught here ("Enter a stop price."): KD.ticket falls back to the limit.
