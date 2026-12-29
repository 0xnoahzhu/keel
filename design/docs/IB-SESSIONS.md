# IB order time ranges and sessions after 23-hour trading

> **Superseded for design work (2026-12-13).** Boards and kits follow `docs/HOURS-SPEC.md` (the control, its words, the session names kept from Tape) and `docs/IB-INTERFACES.md` section 5. This file stays as the research record; its corrected lines are listed in `docs/IB-INTERFACES.md` section 4.1 (marked IBS).

> **Changed again on 2026-12-17 (written here on 2026-12-22).** IBKR trades US stocks at weekends too, and its order window has three choices: Regular Hours, Extended (23/5), 24/7 Trading. The lines below on Early, Early + Day, `EARLY` and `includeEarly` describe the state before. `docs/HOURS-SPEC.md` has the rules, `docs/dev/GATEWAY-FACTS.md` of the repository what a Gateway answered.

> **Further updates (2026-12-25 to 2026-12-29).** Both IB Gateway and TWS work (`[2026-12-27, A201]`), and ordinary runs admit live accounts as well as paper (`[2026-12-29, A223]`). Candles of 1, 2, 3, 4, and 8 hours begin anew with every trading session—assembled from 30-minute bars rather than IBKR's UTC-grid hour bars (`[2026-12-28, A215]`)—and remaining boundary-crossing candles (20m) split session shading proportionally (`[2026-12-28, A214]`). No traded stretch is left out in any interval: indices request extended and overnight hours from IBKR too (`[2026-12-27, A202]`), and weekend chart candles (`Fri 8 PM – Sun 9 PM ET`) carry the weekend's own calendar dates (`[A196]`). Displayed and typed times follow `Settings › General` Time zone and 12/24-hour format while trade dates, sessions, and wire times remain in New York (ET) (`[2026-12-25, A161, A162]`). See `docs/HOURS-SPEC.md` for current rules.

Scope: US stocks, ETFs and their listed options, through IB Gateway and the TWS API. Compiled 2026-12-13 from official pages fetched and re-checked that day (saved under `pages/`, the re-check under `pages/verify/`). Nothing was tested on a Gateway. All times are US/Eastern (ET). "T-1" is the evening before, "T+1" the next day. No statement below rests on a third-party source; statements that rest on one official page are marked (one page).

## 1. What is true today

### Schedule and trade date
1. US stock exchanges trade from Sunday 21:00 to Friday 20:00 and pause 20:00-21:00 Monday to Thursday. Pre-market, which used to start at 04:00, now starts at 21:00 the evening before. [https://www.ibkrguides.com/releasenotes/version-10.53.htm]
2. IBKR's session names: Pre-market 21:00-09:30, Regular 09:30-16:00, After Market 16:00-20:00, then a "daily technical pause" 20:00-21:00 on weekdays. IBKR has no separate "overnight" session any more. [https://www.interactivebrokers.com/support/faq/content/trade-during-pre-market-hours-730706285]
3. IBKR fills the pause with its own Early session: Monday to Thursday 20:00-21:00, Sunday 18:00-21:00, none on Friday. Only overnight venues such as IBEOS and Blue Ocean trade in that hour. [https://www.interactivebrokers.com/support/faq/content/trading-hours-us-early-trading-377201034] [https://www.ibkrguides.com/releasenotes/version-10.53.htm]
4. The TWS order-types guide says the last Early session ends "Friday at 9:00 pm"; three FAQs say there is none on Friday. Treat the guide as wrong: the last Early hour of the week is Thursday 20:00-21:00. [https://www.ibkrguides.com/traderworkstation/order-types.htm]
5. Holidays: no Early session when the NYSE is closed the next day; Early hours are not shortened on NYSE early-close days. The exchanges, by contrast, start an overnight session at 21:00 on the evening of a Monday-to-Thursday holiday. [https://www.interactivebrokers.com/support/faq/content/will-us-early-trading-available-377201257] [https://www.cboe.com/document/tech-spec/content/technical-specifications/cboe-u.s.-equities-overnight-trading-faq/cboe-edgx-equities-overnight-trading-faq]
6. Early is for stocks and ETFs only and not for every symbol; it needs US stock permission and the signed after-hours disclosure; a stock is not tradable in Early the day before or after a corporate action; it is chosen per order, there is no account-wide switch. [https://www.interactivebrokers.com/support/faq/content/trade-us-stocks-us-early-377200997]
7. Trade date: each trade date closes at 20:00, Monday to Friday. A fill after 20:00 (the Early hour included) carries the next trade date, and day-trade counting follows that date. [https://www.interactivebrokers.com/support/faq/content/cut-off-time-after-hours-630983630]
8. Exchange rules inside the span: Nasdaq cancels overnight orders still open at 03:55 [https://www.nasdaq.com/docs/nasdaq-global-trading-hours-faqs]. The exchange overnight session is 21:00-04:00 and takes no market or pegged orders; consolidated quotes run Sunday 21:00 to Friday 20:00 (NYSE FAQ for members v5.0, November 2026, a PDF saved as `pages/schedule-rules/nyse-extended-hours-faq.txt`).
9. Next phase: IBKR says weekend trading comes next, without a date. [https://www.interactivebrokers.com/en/general/about/mediaRelations/12-7-26.php]

### How an order selects its time range through the TWS API
10. Four windows are documented. [https://www.interactivebrokers.com/docs/tws-api/doc/orders/place-order.md]

| IBKR name | Window (ET) | `Contract.exchange` | Order fields | Minimum version |
|---|---|---|---|---|
| RTH only | 09:30-16:00 | `SMART` | `outsideRth=false` (default) | any |
| Outside RTH | 21:00 (T-1) to 20:00 | `SMART` | `outsideRth=true` | any |
| EARLY | 20:00-21:00, Sunday from 18:00 | `EARLY` | no `outsideRth`; IBKR's example is `LMT`, `tif='DAY'` | not stated |
| EARLY + DAY | 20:00 (T-1) to 20:00 | `SMART` | `includeEarly=true`; IBKR's example is `LMT`, `tif='DAY'`, `outsideRth` not set | TWS API 10.53.01 |

11. An Outside RTH order is not active 20:00-21:00: "These orders will not be active during the Early session". [https://www.interactivebrokers.com/support/faq/content/key-considerations-trading-outside-regular-691836583]
12. `includeEarly` is for TWS API 10.53.01 and above. Today Stable is API 10.50.02 (Gateway 10.50.1k) and Latest is API 10.53.01 (Gateway 10.53.1e). No page names the first Gateway build that accepts the field. [https://interactivebrokers.com/docs/tws-api/changelog/2026/12/1.md] [https://download2.interactivebrokers.com/installers/ibgateway/latest-standalone/version.json]
13. Order reference: `includeEarly` and `conditionsIncludeEarly` exist; `includeOvernight` and `conditionsIncludeOvernight` are deprecated; `outsideRth` "allows orders to also trigger or fill outside of regular trading hours"; `conditionsIgnoreRth` makes conditions valid outside regular hours. [https://www.interactivebrokers.com/docs/tws-api/ref/order.md]
14. Conditions are evaluated in the Early session only with `conditionsIncludeEarly=true`. [https://www.interactivebrokers.com/docs/tws-api/doc/orders/place-order.md]
15. Gone: exchange `OVERNIGHT` became unavailable on 2026-12-06 02:00 and resting orders were cancelled; on API 10.53.01 and above `OVERNIGHT`, `includeOvernight` and `conditionsIncludeOvernight` are rejected. For older API clients the API page says "redirect to EARLY" and the release notes say "rejected"; unresolved. Rule: never send any of them. [https://www.interactivebrokers.com/docs/tws-api/doc/orders/place-order.md]
16. A fifth window exists in TWS and IBKR Desktop only: Pre-Market + RTH, 21:00 (T-1) to 16:00. The API has `Order.allowPreOpen` and `ignoreOpenAuction` (no description, added in API 10.41). Whether `allowPreOpen` gives this window is not documented. [https://www.ibkrguides.com/releasenotes/prod-2025.htm] [https://www.ibkrguides.com/releasenotes/ntws-v4.2.htm]
17. No after-hours-only, pre-market-only (04:00-09:30) or overnight-only window exists in any IBKR page.
18. Error codes: 411 outside-RTH flag not valid for this order or security; 2109 flag ignored (order still placed); 2165 no fractional trading outside RTH. No code is documented for Early rejections. [https://www.interactivebrokers.com/docs/tws-api/doc/error/codes.md]
19. In TWS the RTH restriction cannot be changed after transmit; the order must be cancelled and re-entered (one page). [https://www.interactivebrokers.com/support/faq/content/trade-stocks-during-pre-market-1163236986]
20. Hours as data: `ContractDetails.tradingHours` and `liquidHours` are `yyyymmdd:hhmm-yyyymmdd:hhmm` ranges (`,` between ranges, `;` between days, `CLOSED`), today and the next day by default, with `timeZoneId`. No page shows a US stock string after the change. [https://interactivebrokers.com/docs/tws-api/ref/contract-details.md]

### Order types and time in force per session
21. Early session: limit orders only, with Early or Early + Day. [https://www.interactivebrokers.com/support/faq/content/order-types-times-force-allowed-377201135]
22. An Early order ends at 21:00 the same evening. An Early + Day order runs to 20:00 the next day (the FAQ line "expire at 21:00" fits Early only). [https://www.ibkrguides.com/traderworkstation/order-types.htm]
23. Outside RTH: the order must be Limit or Stop Limit. Market and plain Stop orders work 09:30-16:00 only. Fractional orders are not eligible outside RTH. [https://www.interactivebrokers.com/support/faq/content/trade-stocks-during-pre-market-1163236986]
24. Edges where official pages disagree: the TIF matrix (not yet updated for the change) says `outsideRth` works on LMT and STP LMT with DAY, GTC or IOC; one FAQ adds Trailing Stop Limit; the Classic ticket guide says the box is not available for IOC, OPG, FOK, MOC or LOC. Safe core: LMT and STP LMT with DAY or GTC. [https://www.interactivebrokers.com/support/faq/content/tif-matrices-1687427595] [https://www.interactivebrokers.com/support/faq/content/will-stop-limit-order-work-38460526]
25. IB algos (Adaptive and the others) work in regular hours only and are rejected with `outsideRth=true`; nothing is said about `includeEarly`. [https://interactivebrokers.com/docs/tws-api/order-types/algorithmic-orders/understanding-algorithmic-orders.md]
26. For MKT or plain STP sent with `outsideRth=true` on a US stock, no page says whether IB rejects, warns or silently holds the order to regular hours.

### IBKR's own tickets (exact labels)
27. Release-note table, same on TWS 10.53, IBKR Desktop 4.2, Mobile, Client Portal and API notes. Session, hours, Time in Force: "Regular Trading Hours (RTH) Only", 9:30 AM-4:00 PM, "Day"; "Pre-Market + RTH", 9:00 PM-4:00 PM (T+1), "Day + Pre-Market" (TWS and IBKR Desktop only); "Full Extended Hours (Outside RTH)", 9:00 PM-8:00 PM (T+1), "Day + Outside RTH"; "EARLY", 8:00-9:00 PM, "Early (replaces Overnight)"; "EARLY + Full Extended Hours (Outside RTH)", 8:00 PM-8:00 PM (T+1), "Early + Day (replaces Overnight + Day)". [https://www.ibkrguides.com/releasenotes/version-10.53.htm]
28. Only "Early" and "Early + Day" are documented as real Time-in-Force entries. TWS Classic list: DAY, GTC, OPG, IOC, GTD, DTC, EARLY, EARLY + DAY. [https://www.ibkrguides.com/traderworkstation/classic-order-ticket.htm]
29. Outside RTH is a separate control beside the TIF: Mosaic and Classic "Fill Outside RTH" checkbox in the TIF drop-down; Classic ticket "Trading Hour Attributes" checkboxes ("Allow this order to be filled outside of regular trading hours", "Allow order to be routed and executed during pre-open session", "Ignore opening auction"); Mobile and Client Portal "Outside RTH" toggle. "Day + Outside RTH" as a literal menu entry is unseen. [https://www.interactivebrokers.com/support/faq/content/key-considerations-trading-outside-regular-691836583]
30. Choosing TIF Early sets the destination: the Early order is "Stock (Directed)" to EARLY; Early + Day is SMART. [https://www.interactivebrokers.com/en/trading/orders/overnight-trading-orders.php]
31. Default is TIF Day, RTH only. Outside RTH can be a preset per asset type, shared across IBKR platforms; in TWS the preset applies only when the preset order type is LMT. [https://www.interactivebrokers.com/en/trading/orders/overnight-trading-orders.php]
32. TWS marks an RTH-only order with a clock icon in the TIF field. [https://www.interactivebrokers.com/support/faq/content/trade-stocks-during-pre-market-1163236986]
33. IBKR's Web API (not the Gateway API) names the two Early choices as TIF values `ERL` and `EPD`: evidence that IBKR treats them as time in force. [https://www.interactivebrokers.com/docs/web-api/trading/orders/new-order-example.md]
34. Old behaviour, do not copy: the "Overnight" and "Overnight + Day" TIFs, the Mobile "Overnight trading" toggle, the Mosaic crescent-moon icon, and the TWS 10.50 automatic default to "OVERNIGHT + DAY". No page says any of it carried over to Early. [https://www.ibkrguides.com/releasenotes/version-10.50.htm]

### Options
35. US stock and ETF options do not trade outside the regular session in IBKR's tickets; "Allow outside RTH" is greyed out for them. Early and Early + Day are for stocks and ETFs only. [https://www.interactivebrokers.com/support/faq/content/outside-regular-trading-hours-option-34474091]
36. Out of Keel's scope, for context: index options (SPX, VIX, XSP, RUT) trade 20:15-09:25 and 16:15-17:00 at Cboe; IBKR documents no ticket control or API field for it. [https://www.cboe.com/about/hours/us-options]

### Market data
37. In TWS charts, 21:00-20:00 data appears with "Show data outside of regular trading hours"; the 20:00-21:00 hour needs a separate chart on the Early exchange (the page still calls it "Overnight") (one page). [https://www.interactivebrokers.com/support/faq/content/see-data-outside-regular-hours-27271501]
38. Clients with US stock permission have "free overnight market data" (TWS order-types guide, updated 2026-12-07; an older FAQ says the same). Whether that reaches the API is untested. [https://www.ibkrguides.com/traderworkstation/order-types.htm] [https://www.interactivebrokers.com/support/faq/content/market-data-available-us-overnight-377201154]
39. `whatToShow='SCHEDULE'` returns the trading schedule on 1-day bars only. No page says whether `reqMktData` or `reqHistoricalData(useRTH=0)` on SMART now cover 21:00-04:00 or the Early hour. [https://www.interactivebrokers.com/docs/tws-api/doc/md/historical-bars.md]

## 2. What changed against the earlier design

The earlier ticket offered Regular (09:30-16:00), Extended (04:00-20:00) and Overnight (20:00-03:50, sent to exchange `OVERNIGHT`).
- Regular hours: still exists, unchanged, still the default.
- Extended hours: the flag (`outsideRth=true`) still exists, but the window changed from 04:00-20:00 to 21:00 (T-1) to 20:00. It now contains the night. It does not contain 20:00-21:00.
- Overnight as a session, the `OVERNIGHT` destination, `includeOvernight`, and the words "Overnight" and "Overnight + Day": gone. Never draw or send them.
- The 04:00 start of pre-market and the 03:50 end of the night: gone. Pre-market and the night are one span.
- New: Early, the 20:00-21:00 hour (Sunday from 18:00), an order directed to exchange `EARLY`, limit only.
- New: Early + Day, 20:00 (T-1) to 20:00, SMART with `includeEarly=true`, limit only, needs API 10.53.01. It replaces Overnight + Day, which ended at 16:00.
- New for displays: the day runs 20:00 to 20:00 (trade date), the week runs Sunday 18:00 to Friday 20:00, and a weekday pause exists for everything except Early.
- Corrected since the notes of 2026-12-06: a Pre-Market + RTH choice is not proven impossible through the API (`allowPreOpen` is untested); Early + Day does not expire at 21:00; plain Stop orders are regular-hours only.

## 3. Recommended time-range control for the stock order ticket

### Recommended: one "Trading hours" menu with four rows, separate from "Time in force"
Each row shows the label, IBKR's own word as a caption, and the next real window computed from the contract's hours (for example "Sun 21:00 - Mon 20:00 ET"), never a fixed text. A thin, non-interactive coverage bar under the menu shows the trade date from 20:00 to 20:00 with the covered sessions filled. A status line states when the order starts and ends ("Starts 09:30 ET Mon", "Working now until 20:00 ET").

| Row | Label (caption) | Window printed (from data) | API mapping | Order types allowed | Time in force |
|---|---|---|---|---|---|
| 1 | Regular hours (RTH only) | 09:30 - 16:00 | `SMART`, `outsideRth=false`, `includeEarly=false` | all | all that the type allows |
| 2 | Extended hours (Outside RTH) | 21:00 prev. day - 20:00, "pauses 20:00 - 21:00" | `SMART`, `outsideRth=true` | LMT, STP LMT | DAY, GTC |
| 3 | Early + Day | 20:00 prev. day - 20:00 (Sunday from 18:00) | `SMART`, `includeEarly=true`, `outsideRth` left unset as in IBKR's example | LMT | locked to Day; "ends 20:00 ET" |
| 4 | Early | 20:00 - 21:00 (Sunday 18:00 - 21:00) | `exchange='EARLY'`, `outsideRth` left unset | LMT | locked to Day; "ends 21:00 ET tonight" |

Rules:
- Default: Regular hours, as at IBKR. Optional setting "Default hours for stock limit orders" (Regular, Extended, Early + Day); it never applies to other order types. Keel always sends the fields itself and does not rely on IBKR presets.
- A disabled row stays visible with its reason. If a change of order type, quantity or time in force makes the current row invalid, the menu returns to Regular hours and shows the reason inline under the control (no toast).
- Sentences for disabled rows (hours in them come from data):
  - Market: "Market orders work in regular hours only. Use a limit order to trade outside 09:30 - 16:00 ET."
  - Stop: "Stop orders trigger in regular hours only. Use Stop Limit to keep the stop active in extended hours."
  - Trailing stop, trailing stop limit, on-open and on-close orders: "This order type works in regular hours only."
  - IB algo: "IB algos run in regular hours only."
  - Fractional quantity: "Fractional shares trade in regular hours only."
  - Rows 3 and 4 with any type but Limit: "The Early session takes limit orders only."
  - Row 2 with a time in force other than Day or GTC: "Extended hours are offered with Day or GTC."
  - Rows 3 and 4 on an older Gateway: "Early orders need IB Gateway 10.53 or later. Connected: 10.50."
  - Rows 3 and 4 for a symbol without Early hours, or the evening before a closed day: "No Early session for this symbol tonight."
- No automatic switch by time of day. At 22:00 the menu still opens on Regular hours and the status line says "Starts 09:30 ET"; the user sees the consequence and picks another row. (The old TWS auto-default is not confirmed for Early.)
- Stop order: plain Stop is locked to row 1 with the Stop sentence. Stop Limit allows rows 1 and 2.
- Bracket: one menu for the bracket. Row 2 sets `outsideRth=true` on the limit parent and the limit take-profit (each leg is its own order with its own fields). A Stop stop-loss stays regular-hours only; show under it: "Stop loss works 09:30 - 16:00 ET only. Outside those hours the position has no working stop." with the action "Use Stop Limit". Rows 3 and 4 are disabled for brackets: "Brackets are not offered with Early hours." (untested, see section 6).
- Conditional order: conditions follow the order's hours and the ticket prints "Conditions are checked 21:00 - 20:00 ET". Mapping: row 1 `conditionsIgnoreRth=false`; row 2 `conditionsIgnoreRth=true`; row 3 `conditionsIgnoreRth=true` and `conditionsIncludeEarly=true`; row 4 `conditionsIncludeEarly=true` (API 10.53; which order types accept it is untested).
- Modifying a working order: the menu is read-only with "Trading hours cannot be changed on a working order. Cancel and re-enter it." (IBKR says so for TWS; untested through the API).
- A fifth row "Regular + Pre-market" (IBKR: "Pre-Market + RTH", "Day + Pre-Market") is reserved and not drawn until `allowPreOpen` is tested.

### Option ticket
- US stock and ETF options: no menu. A read-only line "Trading hours: Regular hours only, 09:30 - 16:00 ET", with the window from the option contract's own hours (some ETF options may show a later close; read it, do not assume it). Tooltip: "US stock and ETF options trade in regular hours only."
- API: `SMART`, `outsideRth=false`, never `includeEarly`, never exchange `EARLY`. The same holds for option stops, brackets, combos and buy-writes with a stock leg.
- Option orders with a condition on the underlying: default `conditionsIgnoreRth=false`; checking conditions outside regular hours is an open question, not a drawn control.

### Alternatives
- A. IBKR-shaped pair: a "Time in force" menu that contains Day, GTC, ... , Early, Early + Day, plus an "Outside RTH" checkbox. For: an IBKR user knows it at once and it mirrors IBKR's model one to one. Against: it mixes "how long" with "which hours"; "Day" plus a checkbox hides that the order works 23 hours; Early plus the checkbox is a combination nobody has documented; the window is not visible.
- B. Three rows (Regular hours, Extended hours, Early + Day) with Early alone behind "More". For: fewer choices; the three rows are nested, each wider than the last. Against: hides a real IBKR choice, the only one for an order that must end at 21:00, and the one whose minimum version is not tied to `includeEarly`.

## 4. Session displays

- Names, using IBKR's words: Early, Pre-market, Regular, After market, Closed. Order inside one trade date: Early (20:00-21:00 T-1, Sunday 18:00-21:00), Pre-market (21:00 T-1 to 09:30), Regular (09:30-16:00), After market (16:00-20:00). Do not use "Overnight" as a session name. All edges come from the contract's hours.
- Session indicator: session name, countdown to the next edge, and the trade date whenever it differs from the calendar date, for example "Pre-market, trade date Tue 15 Dec, regular opens in 11 h 20 min".
- The 20:00-21:00 hour, Monday to Thursday: for a symbol with Early hours show "Early" with the note "Exchanges paused until 21:00. Early venue only, limit orders only." For a symbol without Early hours show "Paused, reopens 21:00".
- Friday 20:00 to Sunday 18:00, and the evening before a closed day: "Closed, opens Sun 18:00 (Early)" or "opens Sun 21:00" for a symbol without Early hours. Sunday 18:00-21:00 is Early.
- Working orders during the pause: an Extended hours order is not active 20:00-21:00; show it as "resumes 21:00" (the status IB reports is untested).
- Quotes in the Early hour: consolidated quotes stop at 20:00. Mock the quote line with a venue tag "EARLY" and allow an empty state "No Early quotes, last 20:00".
- Chart session bands: one tint each for Early, Pre-market and After market; Regular untinted; Closed as a collapsed gap. The day separator and date label sit at 20:00 and carry the trade date, not at midnight. A hairline at 04:00 (end of the exchange overnight session) only if the hours data contains that edge. The Early band may come from a separate data request and needs a "no data" state.
- Day-replay timeline: one trade date per timeline, from 20:00 the evening before (Sunday 18:00 for Monday) to 20:00, so Monday is 26 hours and other days 24. Segments in the order above; open zoomed on Regular with the other segments one step away. Fills sit at their clock time on this axis.
- P&L and fills: group by trade date, which rolls at 20:00 ET, not at midnight. "Today" means the current trade date. Print the clock time as it is and add the trade date when they differ: "Mon 20:31 ET, trade date Tue 15 Dec". A buy at 20:30 Monday and a sale at 10:00 Tuesday are the same trade date, so they count as a day trade. Take the roll time from data; whether IB's own "today" lists roll at 20:00 is untested.

## 5. Mock data model

Minutes are counted from 00:00 ET of the trade date; `day` is the calendar-day offset from the trade date. Mock dates: Monday 2026-12-14, Tuesday 2026-12-15, Friday 2026-12-18. The split of sessions follows section 1; the raw IB string is assumed until tested.

```
hours = {
  tz: "US/Eastern", tradeDateRollMin: 1200,            // 20:00; a time >= 20:00 belongs to the next trading day
  normalDay: { tradeDate: "2026-12-15", sessions: [
    { key: "early",   label: "Early",        start: {day:-1, min:1200}, end: {day:-1, min:1260},
      venue: "IBKR Early venue only (IBEOS, Blue Ocean); exchanges paused; limit orders only" },
    { key: "pre",     label: "Pre-market",   start: {day:-1, min:1260}, end: {day:0, min:570},
      venue: "Exchanges through SMART; exchange overnight session until 04:00 (min 240)" },
    { key: "regular", label: "Regular",      start: {day:0, min:570},   end: {day:0, min:960},
      venue: "All exchanges through SMART" },
    { key: "after",   label: "After market", start: {day:0, min:960},   end: {day:0, min:1200},
      venue: "Exchanges through SMART" } ] },
  sundayOpen: { tradeDate: "2026-12-14",                // as normalDay except Early starts Sunday 18:00
    closedBefore: { start: "Fri 2026-12-11 20:00", end: "Sun 2026-12-13 18:00" },
    earlyStart: {day:-1, min:1080}, earlyEnd: {day:-1, min:1260} },
  fridayClose: { tradeDate: "2026-12-18",               // as normalDay (Early was Thu 20:00-21:00)
    afterEnd: {day:0, min:1200}, earlyTonight: false,
    closedAfter: { start: {day:0, min:1200}, end: {day:2, min:1080}, label: "Closed, opens Sun 18:00 (Early)" } },
  noEarlySymbol: { replace: "early",                    // symbol without Early hours, or evening before a closed day
    with: { key: "pause", label: "Paused", start: {day:-1, min:1200}, end: {day:-1, min:1260}, venue: "No trading" } },
  optionDay: { sessions: [ { key: "regular", label: "Regular", start: {day:0, min:570}, end: {day:0, min:960} } ] },
  assumedRawString: "20261214:2100-20261215:2000;20261215:2100-20261216:2000"   // tradingHours on SMART, untested
}

choices = [
  { key: "rth",      label: "Regular hours",  ibkr: "Regular Trading Hours (RTH) Only / Day", covers: ["regular"], default: true,
    api: { exchange: "SMART", outsideRth: false, includeEarly: false }, orderTypes: "all", tif: "all valid for the type" },
  { key: "ext",      label: "Extended hours", ibkr: "Full Extended Hours (Outside RTH) / Day + Outside RTH",
    covers: ["pre", "regular", "after"], api: { exchange: "SMART", outsideRth: true },
    orderTypes: ["LMT", "STP LMT"], tif: ["DAY", "GTC"], dayOrderEnds: 1200 },
  { key: "earlyDay", label: "Early + Day",    ibkr: "EARLY + Full Extended Hours (Outside RTH) / Early + Day",
    covers: ["early", "pre", "regular", "after"], api: { exchange: "SMART", includeEarly: true },
    orderTypes: ["LMT"], tif: ["DAY"], dayOrderEnds: 1200, minApi: "10.53.01", needsEarlySession: true },
  { key: "early",    label: "Early",          ibkr: "EARLY / Early", covers: ["early"],
    api: { exchange: "EARLY" }, orderTypes: ["LMT"], tif: ["DAY"], ends: "end of the Early session (21:00)",
    minApi: "not stated; mock 10.53", needsEarlySession: true }
]
alwaysRegularOnly = ["MKT", "STP", "TRAIL", "TRAIL LIMIT", "MOC", "LOC", "MOO", "LOO", "IB algos", "fractional quantity", "all options"]
neverSend = ["exchange OVERNIGHT", "includeOvernight", "conditionsIncludeOvernight"]
```

## 6. Still to test on a live Gateway

1. What `tradingHours` and `liquidHours` return for a US stock on SMART, on its primary exchange and on exchange `EARLY`: is 20:00-21:00 included or a gap, how do Sunday 18:00 and 21:00 and Friday 20:00 appear, does `SCHEDULE` mark the Early hour, and how does a symbol without Early hours show it?
2. Does `allowPreOpen=true` on an RTH-only DAY limit order give 21:00-16:00, on Latest and on Stable? What does `ignoreOpenAuction` do?
3. With SMART and `includeEarly=true`, is `outsideRth` needed or ignored? Does `includeEarly=true` with `outsideRth=false` give 20:00-20:00, or Early plus regular hours only?
4. Which `tif` values are accepted with exchange `EARLY` and with `includeEarly` (DAY only, or GTC, GTD, IOC)? If GTC is accepted, does the order rejoin Early every evening?
5. Which order types are accepted with exchange `EARLY` and with `includeEarly`: STP LMT, TRAIL LIMIT, a bracket, an OCA group? Which error code and text come back?
6. With `outsideRth=true` on a US stock: is MKT, plain STP or TRAIL rejected (411), warned (2109) or held to 09:30-16:00? Are TRAIL LIMIT, IOC and GTD accepted?
7. What happens to exchange `OVERNIGHT` or `includeOvernight=true` from API 10.52.01 or older and from 10.53.01: redirect to Early or rejection, with which code?
8. Does Stable (API 10.50.02, Gateway 10.50.1k) accept `exchange='EARLY'`? Is `includeEarly` dropped silently or refused when the client or the Gateway is older than 10.53.01?
9. What does `outsideRth=true` do on an order sent to exchange `EARLY`?
10. For fills at 20:30 and 22:00: what do `Execution.time`, the commission report and the `reqExecutions` day filter show, and when do "today's" executions, completed orders and daily P&L roll (20:00 or midnight)?
11. A DAY order with `outsideRth` entered at 19:55, 20:30 and 21:05: when does each start and end? Does an RTH-only DAY order entered after 16:05 queue for the next day?
12. Can `outsideRth`, `allowPreOpen` or `includeEarly` be changed by modifying a working order?
13. Do `reqMktData` and `reqHistoricalData(useRTH=0)` on SMART deliver 21:00-04:00 and the Early hour, or is exchange `EARLY` needed for that hour? Is the data free?
14. Does a resting SMART `outsideRth` limit order stay Submitted across 03:55-04:00 and across the 20:00-21:00 pause, and which status does it show in the pause?
15. Is an Adaptive or other IB algo order with `includeEarly=true` or exchange `EARLY` rejected?
16. With `conditionsIncludeEarly=true`: which order types accept conditions in the Early hour, and is `conditionsIgnoreRth` also needed?
17. For a stock option and an ETF option (SPY, QQQ): what do `tradingHours` show (16:00 or 16:15 close, any early or late session), and does `outsideRth=true` return 2109, 411 or an accepted order?
18. Can an `outsideRth` order carry `goodAfterTime` and GTD (or `activeStartTime` / `activeStopTime`) to make a narrower window such as 16:00-20:00 only?
19. On the evening of a Monday-to-Thursday NYSE holiday the exchanges open at 21:00 but IBKR runs no Early session before a closed day: what do the hours for SMART and `EARLY` show that evening and on the half day before?
20. How is Early eligibility of a symbol read from the contract (valid exchanges, or hours on exchange `EARLY`), including the days around a corporate action?
21. Not a Gateway test, needs a look at IBKR's apps: are "Day + Pre-Market" and "Day + Outside RTH" literal entries in the IBKR Desktop, Mobile and Client Portal menus or Day plus a toggle; which TIF does a ticket default to on the Early line; is there an icon or warning for Early orders?
