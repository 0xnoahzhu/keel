# Trading hours: 23 hours on weekdays, and 24/7 (the single source for every board and for the app)

The owner (2026-12-13): "US stocks now trade 23 hours; IB's choice of an order's time range has changed; look at it; you cannot follow the earlier design." Since 2026-12-17 IBKR also trades at weekends, and its own order window offers three choices instead of four. The owner (2026-12-22), after upgrading IB Gateway: "look at what was updated and whether changes of the API affect us". This page follows IBKR as it is since then. It replaces its own earlier version (four choices, with "Early" and "Early + Day", taken from Tape 1.3.0) and every older description of sessions.

Authority, highest first: (1) what the owner's paper Gateway answered on 2026-12-22 (Stable 10.50.1l, server version 228; `docs/dev/GATEWAY-FACTS.md`), previews only, no order was placed; (2) IBKR's own pages: [release notes](https://www.ibkrguides.com/releasenotes/prod-2026.htm) (part on 24/7 trading, updated on 2026-12-17) and [questions and answers on 24/7 trading](https://www.interactivebrokers.com/support/faq/content/24-7-us-stock-trading-1797953473); (3) for what did not change, Tape and `docs/IB-SESSIONS.md`.

## 1. The trading day of a US stock or ETF
All times New York (ET) for trade dates, sessions, candles, and IBKR wire messages; displayed and typed times follow `Settings › General` Time zone and 12/24-hour format [2026-12-25, A161, A162]. The trade date starts at 8:00 PM of the evening before; Monday's starts on Friday at 8:00 PM.

| key | name shown | hours | what it is |
|---|---|---|---|
| `weekend` | Weekend | Friday 8:00 PM to Sunday 9:00 PM | IBKR's own session on one venue, Bruce ATS. Limit orders only. The first one began on Friday 2026-12-18. |
| `early` | Early | 8:00 PM to 9:00 PM, Monday to Thursday (before there were weekends also Sunday from 6:00 PM) | IBKR's own session on alternative venues (IBEOS) while the exchanges pause. Limit orders only. |
| `overnight` | Overnight | 9:00 PM to 4:00 AM | The exchanges' overnight session. |
| `pre` | Pre-market | 4:00 AM to 9:30 AM | |
| `regular` | Regular | 9:30 AM to 4:00 PM (1:00 PM on a half day) | |
| `after` | After-hours | 4:00 PM to 8:00 PM (5:00 PM on a half day) | |
| `closed` | Closed | what is left: holidays, the evening of a half day, stocks that IBKR does not trade around the clock | |

- A fill, a volume figure, a day's P&L and an alert's "once a day" all belong to the trade date: a fill on Thursday at 8:14 PM belongs to Friday, a fill on Saturday belongs to Monday (IBKR settles it like one of Monday).
- **Hours are data.** They come from IB's contract details: `tradingHours` and `liquidHours` on `SMART` for the exchanges' sessions, and the same request with the exchange `EARLY` for the hours that IBKR fills itself. On 2026-12-22 the latter read `20261222:2000-20261222:2100;20261223:2000-20261223:2100;20261225:2000-20261227:2100;…`: a range inside one evening is Early, a range over a weekend is Weekend. The weekend begins also when that Friday is a holiday (Dec 25 2026). Never hard-code hours in copy that pretends to be general; a board may print the hours of the mock day.
- **A stock that IBKR does not trade around the clock** (OTC shares, for example) has no contract on `EARLY`: the request ends with 200. For it there is no Early and no Weekend, and 24/7 is dimmed. IBKR speaks of about 13,000 stocks and ETFs that have them.
- "Overnight" is the name of a part of the night, never an order choice: `OVERNIGHT` is refused with 10375, `includeOvernight` with 10376.
- `tradingHours` on `SMART` reads `20261221:2100-20261222:2000;…`, and `liquidHours` gives 9:30 AM to 4:00 PM for the coming days; only the last listed day repeats the whole span. The 23-hour day began with the trade date Mon Dec 7 2026; before it the day ran from 4:00 AM to 8:00 PM.
- Options on stocks and ETFs have the hours of their own contract details, and these differ by underlying. Observed on the owner's paper Gateway on 2026-12-22: of the 43 symbols asked, options on 23 trade from 7:30 to 9:25 AM and from 9:30 AM to 4:15 PM (until 1:15 PM on a half day), among them NVDA, AAPL, TSLA, SPY and QQQ; the others from 9:30 AM to 4:00 PM only, or to 4:15 PM for some ETFs. The first kind has an extended session, the others have none. The regular session of options on some ETFs (SPY, QQQ, IWM, GLD, DIA, SOXL, SMH, TLT) ends at 4:15 PM. The whole list is in `docs/dev/GATEWAY-FACTS.md` of the repository; the app reads the hours from each contract and never from this list.

Mock clock: now is Friday Dec 4 2026, 1:52 PM, Regular, closes 4:00 PM. The mock lets the weekends begin with this evening, so that they can be seen; its past weeks have none.

## 2. The order's "Trading hours" (stock and ETF orders)
Field label **Trading hours**. Three choices, always in this order. They are IBKR's own three ("Regular Hours", "Extended (23/5)", "24/7 Trading"), in the words of this app:

| key | label | covers (of the trade date) | hint line | sent to IB as |
|---|---|---|---|---|
| `regular` | Regular hours | Regular | Regular hours only, 9:30 AM to 4:00 PM ET. | `SMART`, `outsideRth` off |
| `extended` | Extended hours | Overnight, Pre-market, Regular, After-hours (23 hours, five days) | Outside regular hours too: Sunday 9:00 PM to Friday 8:00 PM ET, with a pause from 8:00 to 9:00 PM. | `SMART`, `outsideRth` on |
| `always` | 24/7 | all of them, Early and Weekend too | Day and night, weekends too. Limit orders only. At the weekend IBKR sends them to one venue, where few trade. | `SMART`, `includeEarly` on |

- "Early" and "Early + Day" are no order choices any more: IBKR took the first out of its own order window and calls the second 24/7. Keel does not offer them, and typed they stop the order with a sentence (section 5).
- 24/7 needs server version 228 (`includeEarly`). Both IB Gateway and TWS work [2026-12-27, A201]; the Stable line has it since 10.50.1j at the latest, so a sentence never names a release or single program: "24/7 needs a newer version of IBKR's program." [2026-12-27, A201].
- Time in force: Regular DAY, GTC, IOC, GTD, OPG (options also FOK); Extended DAY, GTC, IOC, GTD; 24/7 DAY and GTC.
- Default: Regular hours. Settings > Trading > "Default trading hours" offers only Regular hours and Extended hours: 24/7 is chosen on each order and is never a default.

### The coverage bar (every design shows it in its own way)
A thin bar for one trade date, divided into its sessions in proportion to their length (Early 1 h, Overnight 7 h, Pre-market 5.5 h, Regular 6.5 h, After-hours 4 h). The sessions a choice covers are filled; the others are an outline. Tick labels under it: 8 PM, 9 PM, 4 AM, 9:30, 4 PM, 8 PM. A "now" mark sits at the current time. Each choice carries its own small bar, so the choices can be compared at a glance; the selected one is repeated larger with the status sentence. The bar is not interactive. Colour is not the only signal: the session names appear on the large bar or in its tooltip, and the hint line says the same in words.
- **The weekend** lasts 49 hours and is drawn as wide as seven; the large bar shows the cut with two slanted lines. Monday's bar begins with it (ticks Fri 8 PM, 9 PM, …). Friday's bar goes on with the weekend that follows (last tick Sun 9 PM), and it is filled only when the order reaches it: 24/7 with GTC. "Now" moves through the weekend block evenly.

- **Names in the large bar** (since 2026-12-24: a piece without a name was taken for a fault; refined [2026-12-25, A152]). The large bar is 22 pt high below 800 pt width (26 pt from 800 pt up), with equal vertical ink air above and below the bar, and carries the name of each session in its piece where there is room for it: Overnight, Pre-market (or Pre), Regular, After, Weekend, Closed (a 1 pt midline broken around "Closed"); the first hour of the night has none. The mark of now (`2 × 7 pt` pin) never runs through a centered session name. The small bars beside the choices stay thin and without names.
- **A day that closes early** says "Closes early" in the colour of a warning beside its trade date. Its ticks are 8 PM, 4 AM, 9:30, 1 PM, 5 PM, 8 PM; its regular hours end at 1:00 PM, its after-hours at 5:00 PM, and the last piece is called Closed. Every sentence that names the end names the right one: "(until 1:00 PM ET)" in the order's sentence, in the review and in the help of the choices.

### Status sentence (under the control; computed from the clock, the choice and the time in force)
For the mock clock (Friday 1:52 PM):
- Regular hours, DAY: "Working now. Ends at 4:00 PM ET."
- Extended hours, DAY: "Working now. Ends at 8:00 PM ET."
- Extended hours, GTC: "Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET."
- 24/7, DAY: "Working now. Ends at 8:00 PM ET. GTC goes on through the weekend." (the second sentence only when a weekend follows)
- 24/7, GTC: "Working now, day and night, weekends too, until it fills or you cancel it."
Other clocks: Tuesday 8:20 PM: 24/7 DAY "Working now. Ends at 8:00 PM ET tomorrow.", Extended "Starts at 9:00 PM ET.", Regular "Starts at 9:30 AM ET tomorrow."; Saturday: 24/7 DAY "Working now, through the weekend. Ends Monday 8:00 PM ET.", Extended "Starts Sunday 9:00 PM ET."

On a day that closes early (Thursday, December 24, 12:42 PM): Regular DAY "Working now. Ends at 1:00 PM ET: the market closes early."; Extended DAY "Working now. Ends at 5:00 PM ET: the market closes early."

Every sentence at seven moments of the mock calendar (Friday is its today, Dec 4 2026), as the prototype says it; the app must say the same:

| Now | Hours | DAY | GTC |
|---|---|---|---|
| Fri 1:52 PM | Regular | Working now. Ends at 4:00 PM ET. | Working now, and every trading day from 9:30 AM to 4:00 PM ET. |
| Fri 1:52 PM | Extended | Working now. Ends at 8:00 PM ET. | Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET. |
| Fri 1:52 PM | 24/7 | Working now. Ends at 8:00 PM ET. GTC goes on through the weekend. | Working now, day and night, weekends too, until it fills or you cancel it. |
| Fri 8:30 PM | Regular | Starts Monday 9:30 AM ET. | Starts Monday 9:30 AM ET, then every trading day from 9:30 AM to 4:00 PM ET. |
| Fri 8:30 PM | Extended | Starts Sunday 9:00 PM ET. | Starts Sunday 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET. |
| Fri 8:30 PM | 24/7 | Working now, through the weekend. Ends Monday 8:00 PM ET. | Working now, day and night, weekends too, until it fills or you cancel it. |
| Sat noon | Regular | Starts Monday 9:30 AM ET. | Starts Monday 9:30 AM ET, then every trading day from 9:30 AM to 4:00 PM ET. |
| Sat noon | Extended | Starts Sunday 9:00 PM ET. | Starts Sunday 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET. |
| Sat noon | 24/7 | Working now, through the weekend. Ends Monday 8:00 PM ET. | Working now, day and night, weekends too, until it fills or you cancel it. |
| Sun 8:59 PM | Regular | Starts at 9:30 AM ET tomorrow. | Starts at 9:30 AM ET tomorrow, then every trading day from 9:30 AM to 4:00 PM ET. |
| Sun 8:59 PM | Extended | Starts at 9:00 PM ET. | Starts at 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET. |
| Sun 8:59 PM | 24/7 | Working now, through the weekend. Ends at 8:00 PM ET tomorrow. | Working now, day and night, weekends too, until it fills or you cancel it. |
| Sun 9:00 PM | Regular | Starts at 9:30 AM ET tomorrow. | Starts at 9:30 AM ET tomorrow, then every trading day from 9:30 AM to 4:00 PM ET. |
| Sun 9:00 PM | Extended | Working now. Ends at 8:00 PM ET tomorrow. | Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET. |
| Sun 9:00 PM | 24/7 | Working now. Ends at 8:00 PM ET tomorrow. | Working now, day and night, weekends too, until it fills or you cancel it. |
| Mon 10:00 AM | Regular | Working now. Ends at 4:00 PM ET. | Working now, and every trading day from 9:30 AM to 4:00 PM ET. |
| Mon 10:00 AM | Extended | Working now. Ends at 8:00 PM ET. | Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET. |
| Mon 10:00 AM | 24/7 | Working now. Ends at 8:00 PM ET. | Working now, day and night, weekends too, until it fills or you cancel it. |
| Tue 8:20 PM | Regular | Starts at 9:30 AM ET tomorrow. | Starts at 9:30 AM ET tomorrow, then every trading day from 9:30 AM to 4:00 PM ET. |
| Tue 8:20 PM | Extended | Starts at 9:00 PM ET. | Starts at 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET. |
| Tue 8:20 PM | 24/7 | Working now. Ends at 8:00 PM ET tomorrow. | Working now, day and night, weekends too, until it fills or you cancel it. |

### What does not combine (the choice stays visible, is inert, and says why)
| When | Inert | The sentence shown |
|---|---|---|
| the contract is an option without an extended session | the whole control: one read-only line | Options trade in regular hours only. |
| the contract is an option with an extended session | 24/7 is not shown; Regular hours and Extended hours stay | Each choice shows its times from the contract beside its name: Regular hours 9:30 AM – 4:00 PM ET, Extended hours 7:30 AM – 4:15 PM ET. No bar of the stock's sessions; one sentence below: Works now until 4:15 PM ET. The hint of Extended hours names the pause from 9:25 to 9:30 AM. |
| IBKR does not trade the stock around the clock | 24/7 | IBKR does not trade this stock 24/7. |
| order type is not Limit | 24/7 | 24/7 takes limit orders only. |
| time in force is not DAY or GTC | 24/7 | 24/7 takes DAY and GTC orders only. |
| a stop or target is attached | 24/7 | A stop and target cannot be attached to a 24/7 order (the stop is a stop order). |
| display size (iceberg) is set | 24/7 | 24/7 does not take iceberg orders. |
| a condition is set | 24/7 | 24/7 does not take conditional orders. |
| good-after time is set | 24/7 | 24/7 does not take good-after-time orders. |
| time in force is FOK or OPG | Extended hours | FOK and OPG orders work in regular trading hours only. |
| the connected IB Gateway or TWS has a server version below 228 | 24/7 | 24/7 needs a newer version of IBKR's program. [2026-12-27, A201] |
| the order is already working | the whole control, read-only | IBKR keeps a working order in its trading hours: cancel it and place a new order to change them. |

The rule works both ways: with 24/7 selected, the order types other than Limit, the times in force other than DAY and GTC, and "Attach stop and target" are the inert ones, with the mirrored sentence ("24/7 takes limit orders only. Choose Regular or Extended hours for a stop."). Nothing is ever switched silently.
- Hidden orders are accepted with 24/7, all-or-none orders are not (Keel does not offer them). IOC is accepted with Extended hours (it was thought to be refused).
- Market order with Extended hours: allowed to select, with the warning line "A market order fills in regular hours only. Use a limit to trade outside them." (the approved feature text).
- When the preview comes back with 10378 ("EARLY order is not supported."), IBKR does not trade this contract around the clock although its hours did not say so: "IBKR does not trade this stock 24/7 (10378). Choose Extended hours.", with that choice as a button that changes the order and asks for the preview again.
- Other time-in-force facts for the same form: FOK only for options; OPG only as market or limit on open and not for options; a stop-and-target bracket cannot use IOC, FOK or OPG; GTD needs a date and time in the future; a working order can change its time in force only between DAY and GTC, or to IOC.

### In the review sheet and afterwards
The sentence of the review sheet names the hours in words: "Buy 100 NVDA, limit 184.00, day order, extended hours (until 8:00 PM ET)"; "Buy 100 NVDA, limit 184.00, good till cancelled, 24/7". An order that stays longer than its day (GTC, GTD) has its hours every trading day, so it says from when to when instead of until when: "Sell 600 NVDA, stop 172.00, good till cancelled, regular hours (9:30 AM to 4:00 PM ET)", "… extended hours (9:00 PM to 8:00 PM ET)", for an option "… extended hours (7:30 AM to 4:15 PM ET)". (Until 2026-12-22 it said "until 4:00 PM ET" for these too, which reads as if the order ended today.) The review warns: "Can fill outside regular hours, when prices jump and spreads are wide.", and for 24/7 with GTC, or while it is the weekend: "Can fill at any hour, weekends too, when few trade and spreads are wide." A working order's row and chip show a small mark when its hours are not Regular: "EXT", "24/7", with the full words in the tooltip and in the order's detail.

An order that another program sent to the exchange `EARLY` alone (Tape can) works only in the Early hour and at the weekend. Keel shows it as what it is, mark "EARLY", words "Early hour and weekend only", and can cancel it; it is not a choice of the order window. IB repeats an `includeEarly` DAY order with the time in force `EARLY + DAY`: that is DAY.

## 3. Session displays elsewhere
- Toolbar status text: "Regular, closes 4:00 PM" / "After-hours, until 8:00 PM" / "Weekend, until Sunday 9:00 PM" (on Sunday "Weekend, until 9:00 PM") / "Early, until 9:00 PM" / "Overnight, pre-market at 4:00 AM" / "Closed, …" with what opens next.
- A quote outside regular hours carries its session name next to the price ("After-hours 184.90 +0.30%", "Weekend 184.10 −0.14%"); the regular close stays visible beside it.
- Charts [2026-12-30, A243]: every intraday candle chart always shows all hours (there is no Extended Hours switch), with the weekend, the night, and the pre- and after-hours bars sitting on a very faint veil band; the day separator is at 8:00 PM and is labelled with the trade date it starts, except during a weekend session (Friday 8:00 PM to Sunday 9:00 PM ET), where chart separators and axis labels carry the weekend's own calendar dates (e.g. `Dec 26–27`) and Monday starts at the first candle after the weekend while the trade date behind it stays Monday's [A196]. IB's history on `SMART` runs from 9:00 PM to 8:00 PM; the Early hour comes from the exchange `EARLY`, and the weekend is expected from there as well (to be seen on the weekend of Dec 25 2026). No traded stretch is omitted in any candle interval: indices request extended and overnight hours from IBKR too, and omit non-regular bands only after complete intraday data proves regular hours only [2026-12-27, A202; 2026-12-30, A243]. Time without trades is not drawn: a weekend is as wide as the bars it has.
- **Candles of 1, 2, 3, 4 and 8 hours begin anew with every session** [2026-12-28, A214, A215]. Each session counts from its own beginning; a candle lasts as long as its name says or until its session ends, whichever comes first, so the last one can be short. No candle of 1–8 hours lies in two of night, pre-market, regular, after-hours and weekend, and the bands of the chart end where a candle ends; any remaining shorter candle that crosses a session boundary (20-minute candles) splits its session background shading proportionally at the boundary [2026-12-28, A214].

  | | Night, 8 PM to 4 AM | Pre-market, 4 to 9:30 AM | Regular, 9:30 AM to 4 PM | After-hours, 4 to 8 PM |
  |---|---|---|---|---|
  | 1h | every full hour | 4, 5, 6, 7, 8, 9:00–9:30 | 9:30, 10:30, …, 3:30–4:00 | every full hour |
  | 2h | 8, 10, 12, 2 | 4, 6, 8:00–9:30 | 9:30, 11:30, 1:30, 3:30–4:00 | 4, 6 |
  | 3h | 8, 11, 2:00–4:00 | 4, 7:00–9:30 | 9:30, 12:30, 3:30–4:00 | 4, 7:00–8:00 |
  | 4h | 8, 12 | 4, 8:00–9:30 | 9:30, 1:30–4:00 | 4 |
  | 8h | 8:00 PM–4:00 AM | 4:00–9:30 | 9:30 AM–4:00 PM | 4:00–8:00 |

  The sessions are those of the contract and of the day: on a half day the regular session is 9:30 AM to 1:00 PM and after-hours 1:00 to 5:00 PM; an option that trades to 4:15 PM has its own last candle. Early and Overnight are one night, counted from 8:00 PM; behind a weekend the night begins on Sunday at 9:00 PM and still counts from 8:00 (9 PM to 12 AM, 12 to 4 AM). The weekend counts from Friday 8:00 PM. The clock in New York decides, so in the night in which the clocks change one candle is an hour longer or shorter. IB's own candles of hours stand on a fixed grid and run across the opening bell: Keel puts these five together from candles of 30 minutes. The same candles are used by every chart, by the replay and by the alerts. 30 minutes and less, a day and longer: as IB sends them.
- Day replay: one day on the timeline is one trade date, 8:00 PM to 8:00 PM, always using the full stock/ETF calendar even when viewing an index [2026-12-27, A202]. The weekend in front of a Monday is one short block of its scale. During a weekend session no place calls today Monday: the replay date button shows the calendar day (`Sat, Dec 26`), Filled and Activity head as `Weekend, Dec 26–27` with weekdays on weekend timestamps, Alert preview ranges end with `Dec 26–27`, and Facts Trading hours names the Monday trade date and both weekdays on multi-day spans (`Fri 8:00 PM to Sun 9:00 PM ET`), while the trade date behind them stays Monday's [A198].
- Filled: a fill outside regular hours shows its session ("Early", "Overnight", "Weekend", …) in the venue column.
- Alerts: "All Sessions" means day and night, weekends too. "Pre-market to After-hours" and "Regular Hours Only" stay as they are.
- Market strip: the index values (SPX, NDX, RUT, VIX) are regular-hours figures. Outside regular hours SPX, NDX and RUT give way to the ETFs SPY, QQQ and IWM (they trade through the night and at weekends; labelled as what they are), and VIX shows its last value marked Closed. No futures. (What the strip shows after the scope decision is the assistant's reading and has not been put to the owner: `docs/FEATURE-SPEC.md` 9.1.)

## 4. Mock data (`KD.HOURS`, data kit v1.1)
The kit counts minutes from midnight ET of a calendar day (`day`, `minute`), and an evening minute at or after 1200 (8:00 PM) belongs to the next trade date. Sessions for a calendar day `d` and minute `m`:
- From day 0 on: Friday from 1200, all of Saturday, and Sunday until 1260 are `weekend` when the Monday after it is a trading day.
- else `m >= 1200` (Sunday: `m >= 1080`): if `d + 1` is a trading day, `early` until 1260 and `overnight` after; otherwise `closed`.
- `m < 240`: `overnight` if `d` is a trading day, otherwise `closed`. There is no `break`.
- `240..570` `pre`, `570..close` `regular`, `close..close + 240` `after` on a trading day (`close` is 960, or 780 on a half day); then until 1200 `closed`.
`KD.HOURS` = `{tz: 'ET', rollMinute: 1200, order: ['early','overnight','pre','regular','after'], early: {key, label: 'Early', start: 1200, end: 1260, sundayStart: 1080}, overnight: {label: 'Overnight', start: 1260, end: 240}, pre: {label: 'Pre-market', start: 240, end: 570}, regular: {label: 'Regular', start: 570, end: 960}, after: {label: 'After-hours', start: 960, end: 1200}, weekend: {label: 'Weekend', start: 1200, end: 1260}, closed: {label: 'Closed'}, sentences, text}`.
`KD.TRADING_HOURS` = the three choices in order, each `{key, label, hint, covers: [session keys], api, minServer, canDefault, mark}` as in the table of section 2.
`KD.hoursCheck({sym, type, tif, hours, bracket, iceberg, condition, goodAfter, working, server})` returns `{ok, problems: [{field, text}], inert: {hours: {regular: null, extended: text | null, always: …}, type: {…}, tif: {…}, bracket: text | null}}` using exactly the sentences above.
`KD.hoursStatus(hoursKey, tif, day, minute)` returns the status sentence, and `KD.coverage(hoursKey, day, nowDay, nowMinute, tif)` returns the bar's segments `[{key, label, from, to, hoursLong, covered}]` plus `{nowAt: 0..1}`.

## 5. Typed orders
Updated [2026-12-23, A60; 2026-12-25, A163]: typed orders were removed from the ⌘K search field (which only searches and navigates to symbols, pages, and settings). The older token rules are kept below for reference:
`rth` is Regular hours, `ext` (also `extended`, `eth`) is Extended hours, `24/7` is 24/7. The words of the old choices, `early`, `overnight`, `early+day` and `early + day`, stop the order: "“early” is no order choice at IBKR any more. Type 24/7 for day and night, weekends too, or ext for extended hours."
