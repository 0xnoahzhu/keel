# Trading hours after the 23-hour change (the single source for every board)

The owner (2026-12-13): "US stocks now trade 23 hours; IB's choice of an order's time range has changed; look at it; you cannot follow the earlier design." This page replaces every older description of sessions (the feature specification's "Regular / + Pre-market and after-hours / + Overnight" row, its section 8 hours line, the data kit's `overnight / break / pre / regular / after`).

Authority, highest first: (1) the owner's current app, Tape 1.3.0, changed on 2026-12-08 after checks on real Gateways: the paper account for everyday behaviour, and for the 23-hour change the live account, where the Early sessions were tried as what-if previews at 02:40 New York time and no order was placed (Tape `docs/ARCHITECTURE.md`, lines 236 to 272 at commit `89c321d`). The rules are in Tape's `src/shared/orderTiming.ts` and `src/shared/session.ts` and in its ticket's labels and hints; these paths are inside the Tape repository, not this one. (2) IBKR's documentation (`docs/IB-SESSIONS.md`, with sources). Where they differ, (1) wins. Nothing here was tested by the designer on a Gateway.

## 1. The trading day of a US stock or ETF
All times New York (ET). The trade date starts at 8:00 PM of the evening before.

| key | name shown | hours | what it is |
|---|---|---|---|
| `early` | Early | 8:00 PM to 9:00 PM (Sunday from 6:00 PM; none on Friday evening) | IBKR's own session on alternative venues (IBEOS) while the exchanges pause. Limit orders only. |
| `overnight` | Overnight | 9:00 PM to 4:00 AM | The exchanges' overnight session. |
| `pre` | Pre-market | 4:00 AM to 9:30 AM | |
| `regular` | Regular | 9:30 AM to 4:00 PM (1:00 PM on a half day) | |
| `after` | After-hours | 4:00 PM to 8:00 PM (5:00 PM on a half day) | |
| `closed` | Closed | Friday 8:00 PM to Sunday 6:00 PM; holidays | |

- There is no 3:50 AM break any more. The only gap of the weeknight is the exchanges' 8:00 PM to 9:00 PM pause, which IBKR's Early session fills.
- "Overnight" survives as the name of a part of the night (the owner's hint text and session code use it). It is no longer an order choice: the old "+ overnight" option, the `OVERNIGHT` destination and `includeOvernight` are gone.
- Hours are data: they are read from IB contract details (`tradingHours`, `liquidHours`), which is how a holiday, a half day or a symbol without an Early session shows up. Never hard-code them in copy that pretends to be general; a board may print the hours of the mock day.
- Observed on 2026-12-08 (the owner's app, AAPL on SMART): `tradingHours` reads `20261207:2100-20261208:2000;...` (9:00 PM to 8:00 PM, the Early hour is a gap), and `liquidHours` came back as the same full day, so the regular session's edges can no longer be taken from `liquidHours` alone. Open point for development, not for the mockups. Observed again on 2026-12-22 (paper Gateway): `liquidHours` gives 9:30 AM to 4:00 PM for the coming days, and only the last listed day repeats the whole span. The schedule of past days shows that the 23-hour day began with the trade date Mon Dec 7 2026; before it the day ran from 4:00 AM to 8:00 PM.
- Options on stocks and ETFs have the hours of their own contract details, and these differ by underlying. Observed on the owner's paper Gateway on 2026-12-22: of the 43 symbols asked, options on 23 trade from 7:30 to 9:25 AM and from 9:30 AM to 4:15 PM (until 1:15 PM on a half day), among them NVDA, AAPL, TSLA, SPY and QQQ; the others from 9:30 AM to 4:00 PM only, or to 4:15 PM for some ETFs. The first kind has an extended session, the others have none. The regular session of options on some ETFs (SPY, QQQ, IWM, GLD, DIA, SOXL, SMH, TLT) ends at 4:15 PM. The whole list is in `docs/dev/GATEWAY-FACTS.md` of the repository; the app reads the hours from each contract and never from this list.
- A fill, a volume figure, a day's P&L and an alert's "once a day" all belong to the trade date: a fill on Thursday at 8:14 PM belongs to Friday.

Mock clock: now is Friday Dec 4 2026, 1:52 PM, Regular, closes 4:00 PM. Tonight has no Early session (Friday); the next one is Sunday 6:00 PM, for Monday Dec 7.

## 2. The order's "Trading hours" (stock and ETF orders)
Field label **Trading hours**. Four choices, always in this order, with these exact labels (the owner's):

| key | label | covers (of the trade date) | hint line | sent to IB as |
|---|---|---|---|---|
| `regular` | Regular hours | Regular | Regular hours only, 9:30 AM to 4:00 PM ET. | `SMART`, `outsideRth` off |
| `extended` | Extended hours | Overnight, Pre-market, Regular, After-hours (23 hours) | Outside regular hours too: from 9:00 PM the evening before to 8:00 PM ET. | `SMART`, `outsideRth` on |
| `early` | Early | Early | Only IBKR's Early session, 8:00 to 9:00 PM ET (Sunday from 6:00 PM), on venues such as IBEOS while the exchanges pause. A DAY limit order, cancelled at 9:00 PM if not filled. | exchange `EARLY` |
| `earlyDay` | Early + Day | Early, Overnight, Pre-market, Regular, After-hours (24 hours) | The Early session, then the whole next trading day outside regular hours too. A DAY limit order. | `SMART`, `includeEarly` on |

Both Early choices need IB Gateway 10.53 or later, which is server version 228: an older Gateway does not know the `EARLY` venue (it answers 200, no security definition) and has no `includeEarly` field. Tape refuses both below 228 (its `src/main/ib/orders.ts`, `EARLY_NEEDS_UPGRADE`). The API reports the server version, not the release number, so Keel compares the server version with 228 and names the release in the sentence it shows, because the release is what a user can act on.

Default: Regular hours. Settings > Trading > "Default trading hours" offers only Regular hours and Extended hours (the two Early choices are never a default).

### The coverage bar (the new visual; every design shows it in its own way)
A thin bar for one trade date, 8 PM on the left to 8 PM on the right, divided into the five sessions in proportion to their length (Early 1 h, Overnight 7 h, Pre-market 5.5 h, Regular 6.5 h, After-hours 4 h). The sessions a choice covers are filled; the others are an outline. Tick labels under it: 8 PM, 9 PM, 4 AM, 9:30, 4 PM, 8 PM. A "now" mark sits at the current time. Each of the four choices carries its own small bar, so the choices can be compared at a glance; the selected one is repeated larger with the status sentence. The bar is not interactive. Colour is not the only signal: the session names appear on the large bar or in its tooltip, and the hint line says the same in words.

### Status sentence (under the control; computed from the clock, the choice and the time in force)
Examples for the mock clock (Friday 1:52 PM):
- Regular hours, DAY: "Working now. Ends at 4:00 PM ET."
- Extended hours, DAY: "Working now. Ends at 8:00 PM ET."
- Extended hours, GTC: "Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET."
- Early: "No Early session tonight (Friday). The next one is Sunday 6:00 PM to 9:00 PM ET."
- Early + Day: "Today's Early session has passed. Works now until 8:00 PM ET."
Other clocks a board may demonstrate: Tuesday 8:20 PM (Early is on: "Early session now, until 9:00 PM ET"; Regular hours: "Starts at 9:30 AM ET tomorrow"), Tuesday 11:30 PM (Overnight), 7:10 AM (Pre-market), 5:30 PM (After-hours), Saturday (Closed: "Starts Sunday 9:00 PM ET" for Extended hours).

### What does not combine (the choice stays visible, is inert, and says why; these are the owner's rules)
| When | Inert | The sentence shown |
|---|---|---|
| the contract is an option without an extended session | the whole control: one read-only line | Options trade in regular hours only. |
| the contract is an option with an extended session | Early, Early + Day are not shown; Regular hours and Extended hours stay | Each choice shows its times from the contract beside its name: Regular hours 9:30 AM – 4:00 PM ET, Extended hours 7:30 AM – 4:15 PM ET. No bar of the stock's sessions; one sentence below: Works now until 4:15 PM ET. The hint of Extended hours names the pause from 9:25 to 9:30 AM. |
| order type is not Limit | Early, Early + Day | The Early sessions take limit orders only. |
| time in force is not DAY | Early, Early + Day | The Early sessions take DAY orders only. |
| a stop or target is attached | Early, Early + Day | A stop and target cannot be attached in the Early sessions (the stop is a stop order). |
| display size (iceberg) is set | Early, Early + Day | The Early sessions do not take iceberg orders. |
| a condition is set | Early, Early + Day | The Early sessions do not take conditional orders. |
| good-after time is set | Early, Early + Day | The Early sessions do not take good-after-time orders. |
| time in force is IOC, FOK or OPG | Extended hours | IOC, FOK and OPG orders work in regular trading hours only. |
| the connected IB Gateway is older than 10.53 (server version below 228) | Early, Early + Day | The Early sessions need IB Gateway 10.53 or later. Update it, or choose Extended hours. |
| the order is already working | the whole control, read-only | IBKR keeps a working order in its trading hours: cancel it and place a new order to change them. |

The rule works both ways: with Early selected, the order types other than Limit, the times in force other than DAY, and "Attach stop and target" are the inert ones, with the mirrored sentence ("Early takes limit orders only. Choose Regular or Extended hours for a stop."). Nothing is ever switched silently.
- Market order with Extended hours: allowed to select, with the warning line "A market order fills in regular hours only. Use a limit to trade outside them." (the approved feature text).
- **Early + Day is not confirmed at IB.** On 2026-12-08 IB refused every Early + Day what-if preview the owner's app sent, a DAY limit order included. These were previews on the live account at 02:40 New York time, outside the Early hour; no order was placed, and nothing records a preview inside the Early hour. The error was 10378 ("EARLY order is not supported"). The owner kept the choice in Tape, so Keel keeps it, and the design expects the refusal: the choice carries the note "IB refused Early + Day when it was last tried (Dec 8). The preview will check again.", and the refusal surfaces in the review sheet's IB preview, before anything is sent: "IB did not accept Early + Day for this order (10378). Choose Early or Extended hours.", with those two choices as buttons that change the order and re-run the preview. In the mock, IB answers 10378 for Early + Day.
- Other time-in-force facts for the same form: FOK only for options; OPG only as market or limit on open and not for options; a stop-and-target bracket cannot use IOC, FOK or OPG; GTD needs a date and time in the future; a working order can change its time in force only between DAY and GTC, or to IOC.

### In the review sheet and afterwards
The sentence of the review sheet names the hours in words: "Buy 100 NVDA, limit 184.00, day order, extended hours (until 8:00 PM ET)". A working order's row and chip show a small mark when its hours are not Regular: "EXT", "EARLY", "EARLY+DAY" with the full words in the tooltip and in the order's detail.

## 3. Session displays elsewhere
- Toolbar status text: "Regular, closes 4:00 PM" / "After-hours, until 8:00 PM" / "Early, until 9:00 PM" / "Overnight, pre-market at 4:00 AM" / "Closed, Early opens Sunday 6:00 PM".
- A quote outside regular hours carries its session name next to the price ("After-hours 184.90 +0.30%"); the regular close stays visible beside it.
- Charts: with extended hours shown, the night and the pre- and after-hours bars sit on a faint band; the day separator is at 8:00 PM and is labelled with the trade date it starts. IB's history on SMART was observed to run from 9:00 PM to 8:00 PM: the Early hour (8:00 to 9:00 PM) has not been seen in it, and nobody has asked the EARLY venue for bars yet. Draw the Early hour as a narrow band with whatever bars the data kit returns; a design may show its empty state, "Early: no bars from IB".
- Day replay: one day on the timeline is one trade date, 8:00 PM to 8:00 PM (Monday's starts Sunday 6:00 PM), with the five sessions marked on its scale.
- Filled: grouped by trade date; a fill outside regular hours shows its session ("Early", "Overnight", …) in the venue column.
- Market strip: the index values (SPX, NDX, RUT, VIX) are regular-hours figures. Outside regular hours SPX, NDX and RUT give way to the ETFs SPY, QQQ and IWM (they trade through the night; labelled as what they are), and VIX shows its last value marked Closed. No futures. (What the strip shows after the scope decision is the assistant's reading and has not been put to the owner: `docs/FEATURE-SPEC.md` 9.1.)

## 4. Mock data (`KD.HOURS`, data kit v1.1)
The kit counts minutes from midnight ET of a calendar day (`day`, `minute`), and an evening minute at or after 1200 (8:00 PM) belongs to the next trade date. Sessions for a calendar day `d` and minute `m`:
- `m >= 1200` (Sunday: `m >= 1080`): if `d + 1` is a trading day, `early` until 1260 and `overnight` after; otherwise `closed`.
- `m < 240`: `overnight` if `d` is a trading day, otherwise `closed`. There is no `break`.
- `240..570` `pre`, `570..close` `regular`, `close..close + 240` `after` on a trading day (`close` is 960, or 780 on a half day); then until 1200 `closed`.
`KD.HOURS` = `{tz: 'ET', rollMinute: 1200, order: ['early','overnight','pre','regular','after'], early: {key, label: 'Early', start: 1200, end: 1260, sundayStart: 1080}, overnight: {label: 'Overnight', start: 1260, end: 240}, pre: {label: 'Pre-market', start: 240, end: 570}, regular: {label: 'Regular', start: 570, end: 960}, after: {label: 'After-hours', start: 960, end: 1200}, closed: {label: 'Closed'}, text}`.
`KD.TRADING_HOURS` = the four choices in order, each `{key, label, hint, covers: [session keys], api, minGateway}` as in the table of section 2.
`KD.hoursCheck({sym, type, tif, hours, bracket, iceberg, condition, goodAfter, working, gateway})` returns `{ok, problems: [{field, text}], inert: {hours: {early: text | null, earlyDay: …, extended: …, regular: null}, type: {…}, tif: {…}, bracket: text | null}}` using exactly the sentences above.
`KD.hoursStatus(hoursKey, tif, day, minute)` returns the status sentence, and `KD.coverage(hoursKey, day)` returns the bar's segments `[{key, label, from, to, hoursLong, covered}]` plus `{nowAt: 0..1}`.
