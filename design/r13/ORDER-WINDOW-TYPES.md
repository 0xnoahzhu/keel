# The order window: every order type of the verified list

Written 2026-12-21 for the two builders of board `Q-T-Window` (app `kit/app-snap/peek-t-window/`, data `kit/v11/keel-data.js`). It turns `r13/ORDER-TYPES.md` (the authority on what IB offers) into what the window shows and does. Design record only: nothing here was tried on a Gateway, and nothing is ever sent.

Scope of this run: the order **types** of the two menus (stock 18, option 10), complete and correct in the order window. Not this run: more IB algos (the window keeps IB Adaptive), new items under More from IB, the types ORDER-TYPES.md marks offer-later or not offered (section 8 lists them).

Section numbers 1 to 8 answer the brief; 9 is the list of decisions, 10 the departures from ORDER-TYPES.md, 11 the notes for the builders.

## 0. What the window does today (seen on the built board)

Evidence: the built `project/Q-T-Window.dc.html` (its sources are not newer than it), driven with `tools/kshot.js` on port 8768; pictures `shots/ots-*.png`. Also read: ticket.js and .html, review.js, hours.js, palette.js, chart.js (line items), chrome.js (menus), the order parts of core.js, KD's order functions and section J of `kit/v11/t_data.js`.

- The Order type pop-up is a flat menu of 7 entries (`shots/ots-2-typemenu.png`). An entry's note is shown only under the pop-up after it is chosen. A dimmed entry's reason is a help tag only.
- There is no option form. A single option is bought as a one-leg combination at a net price (limit only, DAY or GTC) from the strategy builder, reviewed as "Review Combo" (`ots-opt-review.png`). B on the option chain opens the stock ticket for the underlying (`ots-opt-b.png`). Option rows' Add and Reduce open the chain.
- The chart lines ignore the type: Market, Market on close and Trailing stop still draw the old "Buy 184.36 · 100" limit line; Stop limit draws its limit but not its stop; a trailing stop draws no stop (`ots-stk-*.png`).
- Typing `sell aapl 50 stp 215` and opening it gives a Stop order with an empty Stop price and a bracket "Stop 215.00" line on the chart (`ots-pal-stp-window.png`): the palette's draft puts the stop in the bracket's field.
- Switching Limit → Stop carries the limit price into the stop; Stop limit opens with an empty stop ("Enter a stop price.").
- Market on close: GTC, IOC, GTD, Extended hours and Stop and target are all selectable; its line says "at 4:00 PM ET" whatever the day's close; its amount uses the old limit price.
- Market's note says "Regular hours only", but HOURS-SPEC lets Market be picked with Extended hours, with a warning.
- `KD.ORDER_TYPES` is read by about a dozen app copies; `t_data.js` asserts seven types and checks `KD.hoursCheck` over every one of them.

## 1. The type menu

### 1.1 Form

- One pop-up button, label "Order type", as today. Pop-up rule (`design/docs/LIQUID-GLASS-RULES.md` §8): a flat list, no submenus. So: **one flat menu with six section headers**, in a fixed order. No "More types" part.
- Both tickets use **the same 18-entry layout in the same positions**. In the option ticket the 8 entries options cannot use stay in place, dimmed, with their reason. A trader's hand learns one menu.
- The menu opens with the chosen entry over the button (as macOS pop-ups do), clamped to the screen. Height: 6 headers + 18 entries + 5 separators ≈ 620 px; it fits the 900 px screen.
- The button is as wide as the longest label ("Trailing Market if Touched"), so it never truncates.
- Menu labels are title case (HIG menus). The pop-up shows the same words.

### 1.2 Quick with 18 entries

1. Fixed order, never re-sorted (no "recent" section: a moving list defeats habit). The six groups run from the most used down; Limit and Market are the first two rows.
2. Type-select, as every Mac menu: with the menu open, typed letters move the highlight to the first enabled entry whose label starts with them ("st" → Stop, "stop l" → Stop Limit, "tr" → Trailing Stop, "ma" → Market, "mar…if" needs typing "market i"); Return chooses; Esc closes with nothing changed. A pause of 1 s starts a new search.
3. Keyboard path into it: Tab reaches the pop-up; Space or Down opens it; arrows skip headers, separators and dimmed entries.
4. A typed order in the search field sets the type by a short word (section 6): `buy 100 nvda mit 180` opens the window already set to Market if Touched.
5. Each group header is a plain section header (not selectable), title case.

### 1.3 The stock menu (18)

Id = what is sent as `orderType` (with the time in force where the document says so). Notes are one line, shown as the entry's help tag in the menu and under the pop-up once chosen. Where the note depends on the side, both are given. "Mark" P = accepted on IB's paper account, not in IB's API pages (section 3).

| Group | Label | Id | Note (shown) | Row of ORDER-TYPES.md 5.1 |
|---|---|---|---|---|
| Basic | Limit | `LMT` | Fills at your price or better. | LMT |
| Basic | Market | `MKT` | Fills at once at whatever price is there. | MKT |
| Basic | Market to Limit | `MTL` | Fills at the best price there is; what is left waits as a limit at that price. | MTL |
| Basic | MidPrice | `MIDPRICE` | IB works it at the midpoint of the bid and ask, or better. Price cap optional. | MIDPRICE |
| Stops | Stop | `STP` | Becomes a market order when the stop price trades. | STP |
| Stops | Stop Limit | `STP LMT` | Becomes a limit order when the stop price trades. | STP LMT |
| Trailing | Trailing Stop | `TRAIL` | A stop that follows the price by an amount or a percentage. | TRAIL |
| Trailing | Trailing Stop Limit | `TRAIL LIMIT` | A trailing stop that becomes a limit order, a set amount past the stop. | TRAIL LIMIT |
| Trailing | Trailing Market if Touched (P) | `TRAIL MIT` | Buy: "Buys on a dip: the trigger follows the price up and sends a market order when the price falls back by your amount." Sell: "Sells on a bounce: the trigger follows the price down and sends a market order when the price rises back by your amount." | TRAIL MIT |
| If Touched | Market if Touched | `MIT` | Buy: "Becomes a market order when the price falls to your trigger." Sell: "… rises to your trigger." | MIT |
| If Touched | Limit if Touched | `LIT` | Buy: "Becomes a limit order when the price falls to your trigger." Sell: "… rises to your trigger." | LIT |
| Open and Close | Market on Open | `MKT` + tif `OPG` | Fills in the opening auction at the opening price. | MKT + tif OPG |
| Open and Close | Limit on Open | `LMT` + tif `OPG` | Fills in the opening auction at your price or better. | LMT + tif OPG |
| Open and Close | Market on Close | `MOC` | Fills in the closing auction at the closing price. | MOC |
| Open and Close | Limit on Close | `LOC` | Fills in the closing auction at your price or better. | LOC |
| Pegged | Relative | `REL` | Buy: "A limit that follows the bid, plus your offset. Price cap optional." Sell: "… follows the ask, less your offset …" | REL |
| Pegged | Snap to Midpoint (P) | `SNAP MID` | Buy: "A limit set once at the midpoint, less your offset, when IB receives it." Sell: "… plus your offset …" | SNAP MID |
| Pegged | Snap to Market (P) | `SNAP MKT` | Buy: "A limit set once at the ask, less your offset, when IB receives it." Sell: "… at the bid, plus your offset …" | SNAP MKT |

Separators fall between the groups. The Trailing MIT, Snap to Midpoint and Snap to Market descriptions are Keel's reading of IB's catalogue (CAT trailMarketTouchModal, snapMidpointModal, snapMarketModal); the direction of each offset is in the open questions (section 8.3).

### 1.4 The option menu (10 of the same 18)

Enabled: Limit, Market, Market to Limit; Stop, Stop Limit; Trailing Stop, Trailing Stop Limit; Market if Touched, Limit if Touched; Relative (ORDER-TYPES §4). Notes as in 1.3, with one addition on Stop, Stop Limit, Trailing Stop, Trailing Stop Limit and the touched types: a second line "Triggers on the bid and ask (IBKR's default for options)." (5.1 STP row; trigger-methods.md:25).

Dimmed in the option ticket, in place, with these exact reasons:

| Entry | Reason shown | From |
|---|---|---|
| MidPrice | MidPrice is for stocks and ETFs only. | 5.1 MIDPRICE (387 on paper; catalogue) |
| Trailing Market if Touched | Not for options yet: IB has accepted it for stocks only. It waits for a test on an option. | 5.1 TRAIL MIT; §4 option ticket; §7 q2 |
| Market on Open | Options cannot use Market on Open: IB refuses opening-auction orders for options routed SMART. | 5.1 MKT + tif OPG; §6 first bullet |
| Limit on Open | Options cannot use Limit on Open: IB refuses opening-auction orders for options routed SMART. | 5.1 LMT + tif OPG |
| Market on Close | Options cannot use Market on Close. | 5.1 MOC (387); §4 (the document's own example sentence) |
| Limit on Close | Options cannot use Limit on Close. | 5.1 LOC (387) |
| Snap to Midpoint | Not for options yet: IB has accepted it for stocks only. It waits for a test on an option. | 5.1 SNAP MID; §6 |
| Snap to Market | Not for options yet: IB has accepted it for stocks only. It waits for a test on an option. | 5.1 SNAP MKT; §6 |

### 1.5 When an entry is inert, and the exact words

An entry is inert when the product, the working order, the contract, the trading hours, the time in force or the Stop and target switch excludes it. One reason is shown: the first that applies, in this order.

| # | When | Entries inert | Sentence shown | From |
|---|---|---|---|---|
| R1 | the order is a working order (modify) | every other entry | A working order keeps its order type: cancel it and place a new order to change it. | present ticket.js; ORDER-TYPES 5.1 REL (no change of kind on modify) |
| R2 | the ticket is an option ticket | the 8 of 1.4 | as in 1.4 | 1.4 |
| R3 | IB's contract details do not list the type for this contract (`orderTypes`) | that entry | Not offered by IBKR for this contract. | present ticket.js |
| R4 | Trading hours = 24/7 | every entry but Limit | Types that also work in Extended hours (Market, Stop, Stop Limit, Trailing Stop, Trailing Stop Limit, Limit if Touched, Relative, Snap to Midpoint): "24/7 takes limit orders only. Choose Regular or Extended hours for {a market order}." Types that work in regular hours only: "24/7 takes limit orders only. Choose Regular hours for {a market-on-close order}." Limit on Open: "24/7 takes DAY and GTC orders only. Choose Regular hours for a limit-on-open order." | HOURS-SPEC section 2 (three choices since 2026-12-22) |
| R5 | Trading hours = Extended hours | Market to Limit, MidPrice, Trailing Market if Touched, Market if Touched, Market on Open, Limit on Open, Market on Close, Limit on Close, Snap to Market | {Label} works in regular hours only. Choose Regular hours first. | 5.1 rows MTL (2109), MIDPRICE (321), TRAIL MIT, MIT (2109), MKT + OPG and LMT + OPG (2109), MOC, LOC, SNAP MKT; HOURS-SPEC line 64 (OPG) |
| R6 | time in force is GTC, IOC or GTD | Market on Close, Limit on Close | {Label} is a DAY order only. Choose DAY first. | 5.1 MOC (113 in the doc, 201 for GTC on paper), LOC |
| R7 | option ticket, time in force FOK | every entry but Limit and Market | Fill or kill takes Limit and Market orders only. Choose another time in force first. | 5.1 LMT and MKT rows (options also FOK); no other row lists FOK |
| R8 | Stop and target is on | Trailing Stop, Trailing Stop Limit, Trailing Market if Touched | Turn off Stop and target first: a trailing order is already an exit. | decision D9 |
| R8 | Stop and target is on | Market on Open, Limit on Open | Turn off Stop and target first: it cannot be attached to an opening-auction order. | HOURS-SPEC line 71 (a bracket cannot use OPG); 5.1 MKT + OPG ("No bracket with it") |

{Label} is the entry's label; {a market order} is the type's phrase: a market order, a market-to-limit order, a MidPrice order, a stop, a stop limit, a trailing stop, a trailing stop limit, a trailing market-if-touched order, a market-if-touched order, a limit-if-touched order, a market-on-open order, a limit-on-open order, a market-on-close order, a limit-on-close order, a relative order, a snap-to-midpoint order, a snap-to-market order. The present sentences for the seven present types stay word for word where they are right; R4's "Choose Regular hours for" replaces "Choose Regular or Extended hours for" only for the types that work in regular hours only (today the window gives that wrong advice for Market on close).

Market with Extended hours stays choosable, with the present warning line "A market order fills in regular hours only. Use a limit to trade outside them." (HOURS-SPEC line 69).

**Pressing an inert entry** keeps the menu open and shows its reason as a help tag at once (no hover delay). After the menu closes, the line under the pop-up shows the reason of the last inert entry pressed, in red, until the next change (the present `said` line of the time in force).

## 2. Each type in the form

### 2.1 The fields (one catalogue, used by every type)

Prices are US dollars per share; in the option ticket they are the option's price per share, and the line under the field gives the contract value (× 100). Steps come from IB's price increment for the contract (contract details `minTick` and its market rule); the mock uses 0.01 for stocks, and for options 0.01 under 3.00 and 0.05 from 3.00 (SPY, QQQ and IWM 0.01 throughout). − and + step by one increment, Shift by ten; Up and Down in the field do the same; the wheel steps while the field has focus (all as today). Every price field takes the present typed forms (a number, bid, ask, mid, last, +0.5%, −1); the present error for anything else stays: "Type a price, or bid, ask, mid, last, +0.5% or −1."

| Field | Label | Unit | Default when the field first appears (untouched drafts follow the quote, as today) | Step | Limits and errors (exact) | Sent to IB as |
|---|---|---|---|---|---|---|
| F1 limit | Limit price | $ | Buy: the ask. Sell: the bid. (Stop Limit: the stop price. Limit if Touched: the trigger.) Quick picks Bid, Mid, Ask under it. | 1 increment | Empty: "Enter a limit price." Above 0. The present warning stays: "Limit is 3.2% through the market: it would fill at once near 184.36." (Limit only) | `lmtPrice` |
| F2 stop | Stop price | $ | Buy: last + 1 %. Sell: last − 1 %. On the increment grid. | 1 increment | Empty: "Enter a stop price." Wrong side blocks (present text): "A buy stop must sit above the market (184.18), or IBKR rejects it." / "A sell stop must sit below the market (184.18), or IBKR rejects it." | `auxPrice` |
| F3 trigger | Trigger price | $ | Buy: last − 1 %. Sell: last + 1 %. | 1 increment | Empty: "Enter a trigger price." A trigger already touched is allowed, with the warning W4 (section 4.3). | `auxPrice` |
| F4 trail | Trail by ($ / %), then Trailing amount or Trailing % | $ or % | 1 % of the last price as an amount (NVDA 1.84), or 1.00 %. | $: 1 increment. %: 0.1 (Shift 1). | Empty or 0: "Enter a trailing amount above zero." Amount at or above the last price: "The trail must be smaller than the last price (184.18)." Percent: "Enter a percentage above 0 and under 100." | `auxPrice` or `trailingPercent` |
| F5 start | Starts at | $ | Trailing Stop and Trailing Stop Limit: sell last − trail, buy last + trail. Trailing Market if Touched: sell last + trail, buy last − trail. It follows the quote and the trail until typed into or dragged. | 1 increment | Trailing Stop and Trailing Stop Limit, wrong side: "A sell trailing stop must start below the market (184.18)." / "A buy trailing stop must start above the market (184.18)." Trailing Market if Touched: "A sell trigger must start above the market (184.18)." / "A buy trigger must start below the market (184.18)." | `trailStopPrice` |
| F6 offset past the stop | Limit offset | $ | 0.1 % of the last price on the grid, at least one increment (NVDA 0.18). | 1 increment | Empty or below 0: "Enter a limit offset of 0 or more." | `lmtPriceOffset` (always sent; never with `lmtPrice`: 5.1 TRAIL LIMIT) |
| F7 offset | Offset; Relative also has a $ / % choice | $ or % | Relative: one increment (0.01). Snap to Midpoint and Snap to Market: 0.00. | 1 increment; %: 0.01 | Empty or below 0: "Enter an offset of 0 or more." Percent: "Enter a percentage above 0 and under 100." | `auxPrice`, or `percentOffset` (Relative only) |
| F8 cap | Price cap | $ | Blank (optional). The line under it: "Optional. Buy: the highest price you pay." / "Sell: the lowest price you take." | 1 increment | Unreadable text: the present price error. A cap on the far side of the price gives warning W8, not a block. | `lmtPrice` |

Each price field keeps the present distance line ("0.18 above the last price (0.10%)"). Pegged and auction types add one line that says the price it would take now (2.2).

### 2.2 Per type: fields, what is hidden, times in force, sessions

"Hidden" names what the present form shows that this type takes away. Stop and target, More from IB and Trading hours keep their places; what does not fit is inert there, with its sentence (2.4). The "If it fills" amount is quantity × the reference price given.

| Type | Fields shown, in order | Line under the fields | Hidden | Reference price for the amount | Stock TIFs | Option TIFs | Stock sessions |
|---|---|---|---|---|---|---|---|
| Limit | F1 | distance line | — | limit | DAY GTC IOC GTD | DAY GTC IOC GTD FOK | all four |
| Market | — | "Fills at the market: about 184.36 now (the ask)." (present) | price group | ask (buy) / bid (sell) | DAY GTC IOC GTD | + FOK | Regular, Extended with warning |
| Market to Limit | — | "Fills at about 184.36 now (the ask); what is left waits as a limit at its first price." | price group | ask / bid | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular |
| MidPrice | F8 | "Midpoint now 184.355." | Bid Mid Ask picks | midpoint (or the cap, if it is nearer) | DAY GTC IOC GTD | — | Regular |
| Stop | F2 | distance line | Bid Mid Ask picks | stop | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular, Extended (note N1) |
| Stop Limit | F2, F1 | distance line under each | Bid Mid Ask under the stop | limit | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular, Extended |
| Trailing Stop | F4, F5 | "Stop now 182.34; it rises with the price and never falls." (sell) / "… falls with the price and never rises." (buy) | — | the stop now (F5) | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular, Extended (N1) |
| Trailing Stop Limit | F4, F5, F6 | as Trailing Stop, plus "Then a limit at 182.16 (0.18 under the stop)." | — | the stop now | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular, Extended (N1) |
| Trailing Market if Touched | F4, F5 | "Trigger now 186.02; it falls with the price and never rises." (sell) / mirror for buy | — | the trigger now | DAY GTC IOC GTD (decision D8) | — | Regular |
| Market if Touched | F3 | distance line | — | trigger | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular |
| Limit if Touched | F3, F1 | distance line under each | Bid Mid Ask under the trigger | limit | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular, Extended (N1) |
| Market on Open | — | "Fills in the opening auction at 9:30 AM ET on Mon, Dec 7." (date and time from `KD.hoursStatus` / the calendar) | price group; the time in force control (section 7) | ask / bid now | OPG (fixed) | — | Regular |
| Limit on Open | F1 | as Market on Open | the time in force control | limit | OPG (fixed) | — | Regular |
| Market on Close | — | "Fills in the closing auction at 4:00 PM ET today." (the day's close from the calendar: 1:00 PM on a half day; "on Mon, Dec 7" after today's close) | price group | last | DAY | — | Regular |
| Limit on Close | F1 | as Market on Close | — | limit | DAY | — | Regular |
| Relative | F7 ($ / %), F8 | "Price now 184.36: the bid plus 0.01. It moves with the bid." (sell: ask less) | Bid Mid Ask picks | the price now, capped | DAY GTC IOC GTD | DAY GTC IOC GTD | Regular, Extended (N1) |
| Snap to Midpoint | F7 ($) | "Set at about 184.35 if IB received it now (midpoint less 0.00)." plus the line of section 3 | Bid Mid Ask picks | that price | DAY GTC IOC GTD | — | Regular, Extended (N1) |
| Snap to Market | F7 ($) | "Set at about 184.36 if IB received it now (the ask less 0.00)." plus section 3 | Bid Mid Ask picks | that price | DAY GTC IOC GTD | — | Regular |

Sources: the "Sessions" and "Times in force" columns of ORDER-TYPES 5.1, one row each; the three choices of hours and their rules from HOURS-SPEC section 2 (changed on 2026-12-22). The time-in-force control of the stock ticket becomes DAY, GTC, IOC, GTD (OPG leaves it, section 7); the option ticket's is DAY, GTC, IOC, GTD, FOK (FOK: options only, HOURS-SPEC line 71). 24/7 takes Limit with DAY or GTC only. Options: Regular hours only, the control a read-only line "Options trade in regular hours only." (HOURS-SPEC line 57). IOC with Extended hours is allowed since 2026-12-22 (IB accepts it), FOK and OPG are not.

N1, under the Trading hours control when Extended hours is chosen with Stop, Trailing Stop, Trailing Stop Limit, Limit if Touched, Relative or Snap to Midpoint (grey, not a warning): "No IB answer is on record for {a stop} outside regular hours. The IB preview checks it." (ORDER-TYPES §7 question 5; HOURS-SPEC authority (1) is the owner's app, which allows them.)

### 2.3 Switching type: what moves and what does not

- Side, quantity, size mode, trading hours, time in force, Stop and target and every More from IB setting never change on a type switch. Exception, chosen by the person and said on screen: Market on Open and Limit on Open (section 7).
- A price carries over only into a field of the same meaning: limit to limit (Limit, Stop Limit's limit, Limit if Touched's limit, Limit on Open, Limit on Close), stop to stop, trigger to trigger, trail to trail, offset to offset, cap to cap. A limit price never becomes a stop or a trigger: the new field starts from its default (2.1) and its distance line says where it sits. (Today a limit becomes the stop.)
- A limit carried into Stop Limit or Limit if Touched that sits on the far side of the stop or trigger (a buy limit under it, a sell limit over it) starts at the stop or trigger instead, and the line under the pop-up says so once: "Limit set to the stop 186.19: your limit 184.36 was under it and would fill only if the price came back." (review S2, 2026-12-21). A limit typed there afterwards is kept as typed, with W5.
- The draft keeps every field it has had, so Limit → Market → Limit brings back the limit typed before.
- Nothing is removed when a type does not use it; it is only not shown.

### 2.4 When the chosen type and another choice do not fit

Nothing is ever switched for the person. The window never lets a primary choice reach a state that does not fit, and says why on the control that cannot be used:

- **Type menu** (primary choices: trading hours, time in force, Stop and target): the entries they exclude are inert (1.5, R4 to R8). So the person cannot pick Market on Close while GTC is set: the entry says "Market on Close is a DAY order only. Choose DAY first."
- **The mirror** (HOURS-SPEC line 68: the rule works both ways). With a type chosen, the choices it excludes are inert, with these sentences:
  - Extended hours row, for the types of R5: "{Label} works in regular hours only."
  - 24/7 row: for the types of R5, "{Label} works in regular hours only."; for the other types that are not Limit, "24/7 takes limit orders only."
  - GTC, IOC and GTD with Market on Close or Limit on Close: "{Label} is a DAY order only."
  - FOK in the option ticket with any type but Limit and Market: "Fill or kill takes Limit and Market orders only."
  - Stop and target with the trailing types: "A trailing order is already an exit: attach a stop and target to an entry order." With Market on Open and Limit on Open: "A stop and target cannot be attached to an opening-auction order."
- **More from IB settings** (behind a disclosure, so they do not make menu entries inert): if one is set and the chosen type does not take it, it keeps its value, its row shows the sentence in red, the disclosure header says "More from IB (2 set, 1 does not fit)", and Review is off with the same sentence plus "Remove it or choose another type." If it is not set, its row is inert with the sentence:
  - IB Adaptive: present text "IB Adaptive works on limit and market orders in regular hours only." (5.2 Adaptive)
  - Condition (send when met), stock: "IB takes conditions on Limit, Market, MidPrice, Relative and Snap orders only." Option: "IB takes conditions on Limit, Market and Relative orders only." (5.3 conditions row, error 148)
  - Cancel when met: "Cancel if works on limit and midprice orders only." (present text; MidPrice now allowed, 5.3) Option: "Cancel if works on limit orders only."
  - Show only (iceberg): "IB takes a display size on Limit orders only." (5.3 displaySize, 10255)
  - One-time stop adjustment: Stop, Stop Limit, Trailing Stop and, new, Trailing Stop Limit (5.3 adjustable stop: "add TRAIL LIMIT"); others keep the present "One-time stop adjustment: for stop orders only."
- Field errors block Review with their own words (present rule: "Field label: error").

### 2.5 The option ticket (what the window needs so that the option menu exists)

Minimum, for this run:

- **Opened by**: B or S when the option chain's keyboard cursor is on a call or put price cell (elsewhere B and S open the stock, as today); a chain price cell's context menu "Buy {NVDA Dec 11 185 Call}…" and "Sell …" at its top; Add to Position… and Reduce Position… on an option position row, in the portfolio, the inspector and the position tiles (all three opened the stock or the chain before the repair of 2026-12-21). An option ticket opens with 1 contract at the option's ask (buy) or bid (sell). The strategy builder stays the place for spreads and keeps its own Review.
- **Head**: "Buy NVDA Dec 11 185 Call", the option's last, bid × ask and IV and delta from the chain row; PAPER and the account, as now.
- **Left side**: the underlying's chart with no order lines (its corner says "Option prices are not drawn on the stock chart."); in place of the book, the option's quote (bid, ask, mid, last, volume, open interest, IV, delta) with the line "Quotes and greeks from IB (option model). Prices are per share; one contract is 100 shares."
- **Price step**: IB's option increment, 0.01 under 3.00 and 0.05 from 3.00, 0.01 for SPY, QQQ and IWM (`KD.optionQuote(...).tick`). Every option price field, the pegs and the review rows use it.
- **Form**: Side; Quantity in contracts only, line "= $459.00 (4.59 × 100 × 1)"; Order type (1.4); the type's fields (2.2) in option prices; Time in force DAY GTC IOC GTD FOK; Trading hours as the read-only line; More from IB as today with the rules of 2.4; the present trigger line "Trigger on: Double bid/ask (IBKR default for options)".
- **Footer**: Amount (premium × 100 × contracts), Position after (contracts), Buying power after (Keel estimate), Commission (the kit's per-contract estimate). Short options: "Margin: in the review (IB preview)".
- Not in this run: Stop and target, $ and Risk $ sizing, depth of the option book (section 8).

## 3. Types IB accepted on a paper account but does not document

Trailing Market if Touched, Snap to Midpoint, Snap to Market (ORDER-TYPES 5.1, "observed on a Gateway (paper, stocks), not documented in the API").

- In the menu: nothing extra. The entry looks like the others.
- Under the pop-up, once chosen, a second grey line under the note: "Not in IB's API documentation. IB accepted it on a paper account; the IB preview checks it before anything is sent."
- In the review: one row, label "Checked by", value "The IB preview. This type is not in IB's API documentation." Grey, nothing to tick.
- If IB's preview refuses it, the refusal shows as any refusal does today (the mock never refuses them).
- No warning colour, no icon, no extra tick: the preview is the check.

## 4. The order sentence, the review rows, the warnings

### 4.1 The sentence (form footer, review, inspector, notifications)

Pattern, as today: "{Buy/Sell} {qty} {symbol or contract}, {what}, {time in force words}, {hours words}{, IB Adaptive (Normal)}{, only if …}". The "what" per type (examples for NVDA at 184.18):

| Type | {what} | Full example |
|---|---|---|
| Limit | limit 184.36 | Buy 100 NVDA, limit 184.36, day order, regular hours (until 4:00 PM ET) |
| Market | market | Buy 100 NVDA, market, day order, regular hours (until 4:00 PM ET) |
| Market to Limit | market to limit | Buy 100 NVDA, market to limit, day order, regular hours (until 4:00 PM ET) |
| MidPrice | at the midpoint / at the midpoint, at most 185.00 (sell: at least) | Buy 100 NVDA, at the midpoint, at most 185.00, day order, regular hours (until 4:00 PM ET) |
| Stop | stop 186.00 | Buy 100 NVDA, stop 186.00, good till cancelled, regular hours (9:30 AM to 4:00 PM ET) |
| Stop Limit | stop 186.00, then limit 186.50 | Buy 100 NVDA, stop 186.00, then limit 186.50, day order, extended hours (until 8:00 PM ET) |
| Trailing Stop | trailing stop 1.84 behind (now 182.34) / trailing stop 1 % behind (now 182.34) | Sell 100 NVDA, trailing stop 1.84 behind (now 182.34), good till cancelled, regular hours (9:30 AM to 4:00 PM ET) |
| Trailing Stop Limit | trailing stop 1.84 behind (now 182.34), then limit 0.18 past the stop | Sell 100 NVDA, trailing stop 1.84 behind (now 182.34), then limit 0.18 past the stop, day order, regular hours (until 4:00 PM ET) |
| Trailing Market if Touched | trailing market if touched 1.84 (trigger now 186.02) | Sell 100 NVDA, trailing market if touched 1.84 (trigger now 186.02), day order, regular hours (until 4:00 PM ET) |
| Market if Touched | market if touched 182.00 | Buy 100 NVDA, market if touched 182.00, day order, regular hours (until 4:00 PM ET) |
| Limit if Touched | limit if touched 182.00, then limit 182.50 | Buy 100 NVDA, limit if touched 182.00, then limit 182.50, day order, regular hours (until 4:00 PM ET) |
| Market on Open | market on open; the time in force and hours words become "in the opening auction at 9:30 AM ET on Mon, Dec 7" | Buy 100 NVDA, market on open, in the opening auction at 9:30 AM ET on Mon, Dec 7 |
| Limit on Open | limit on open 183.00, same auction words | Buy 100 NVDA, limit on open 183.00, in the opening auction at 9:30 AM ET on Mon, Dec 7 |
| Market on Close | market on close; "in today's closing auction at 4:00 PM ET" | Buy 100 NVDA, market on close, in today's closing auction at 4:00 PM ET |
| Limit on Close | limit on close 185.00, same | Sell 100 NVDA, limit on close 185.00, in today's closing auction at 4:00 PM ET |
| Relative | relative, the bid + 0.01 (sell: the ask − 0.01){, at most 185.00} | Buy 100 NVDA, relative, the bid + 0.01, at most 185.00, day order, regular hours (until 4:00 PM ET) |
| Snap to Midpoint | snap to midpoint − 0.00 (sell: + 0.00) | Buy 100 NVDA, snap to midpoint − 0.02, day order, regular hours (until 4:00 PM ET) |
| Snap to Market | snap to market, the ask − 0.00 (sell: the bid + 0.00) | Buy 100 NVDA, snap to market, the ask − 0.00, day order, regular hours (until 4:00 PM ET) |

Option ticket: the contract stands for the symbol and the quantity counts contracts: "Buy 2 NVDA Dec 11 185 Calls, stop 6.00, day order, regular hours (until 4:00 PM ET)". Relative percentages read "the bid + 0.5 %". GTD reads "good till Fri, Dec 11" as today.

### 4.2 Review rows a type adds

Under the sentence, before IB's preview, a short block of label–value rows (none for Limit and Market, whose sentence says it all):

| Type | Rows |
|---|---|
| Market to Limit | Now: about 184.36 (the ask) · Then: what does not fill at once waits as a limit at its first price |
| MidPrice | Now: midpoint 184.355 · Price cap: 185.00 (or "None") |
| Stop | Stop: 186.00, 1.0 % above the last price (184.18) · Then: a market order · Triggers on: Last (IBKR default for stocks) |
| Stop Limit | Stop: 186.00, 1.0 % above … · Then: a limit order at 186.50 · Triggers on: Last |
| Trailing Stop | Stop now: 182.34, 1.84 behind · Moves: up with the price, never down (sell) · Then: a market order |
| Trailing Stop Limit | as Trailing Stop · Then: a limit order 0.18 past the stop (182.16 now) |
| Trailing Market if Touched | Trigger now: 186.02, 1.84 above · Moves: down with the price, never up (sell) · Then: a market order · Checked by (section 3) |
| Market if Touched | Trigger: 182.00, 1.2 % below the last price · Then: a market order |
| Limit if Touched | Trigger: 182.00 · Then: a limit order at 182.50 |
| Market on Open / Limit on Open | Auction: opening, 9:30 AM ET, Mon Dec 7 · Limit: 183.00 (Limit on Open) |
| Market on Close / Limit on Close | Auction: closing, 4:00 PM ET today · Limit (Limit on Close) |
| Relative | Now: 184.36 (bid 184.35 + 0.01) · Moves: with the bid · Price cap: 185.00 or None |
| Snap to Midpoint / Snap to Market | Set at: about 184.35 when IB receives it, then it does not move · Checked by (section 3) |

Option ticket: the stop and touched types' "Triggers on" row reads "Double bid/ask (IBKR default for options)". The coverage bar stays a stock-only row, as today.

### 4.3 Warnings a type adds

In the review's warning list (ticked where marked) and, the unticked ones, in the form's footer:

| # | Types | When | Text | Tick |
|---|---|---|---|---|
| W1 | Market (present) | always | Market order: it fills at whatever price is there. | yes |
| W2 | Market on Open, Market on Close | always | Market on Close: it fills at the closing price, whatever it is. / Market on Open: it fills at the opening price, whatever it is. | yes |
| W3 | Market to Limit | always | Market to limit: the part that does not fill at once waits as a limit at its first price. | no |
| W4 | Market if Touched | buy trigger at or above the last price; sell at or below | The trigger 186.00 is already reached (last 184.18): this becomes a market order at once. | yes |
| W4 | Limit if Touched | same | The trigger 186.00 is already reached (last 184.18): this becomes a limit order at once. | no |
| W5 | Stop Limit, Limit if Touched | buy limit under the stop or trigger; sell above | The limit 185.00 is under the stop 186.00: after the trigger it fills only if the price comes back to 185.00. | no |
| W6 | Market on Close, Limit on Close | always | IBKR must pass it on before the exchange's closing-auction cut-off: Nasdaq 3:55 PM ET; NYSE 3:50 PM ET, which IBKR passes on at 3:45 PM ET. On a half day the cut-off is earlier; the IB preview checks it. | no |
| W7 | Trailing MIT, Snap to Midpoint, Snap to Market | always | (the review row "Checked by" of section 3; no warning line) | — |
| W8 | MidPrice, Relative | a cap on the far side | The price cap 183.00 is under the midpoint (184.36): it waits until the midpoint falls to it. (Relative: "under the bid") | no |
| W9 | option Stop, Stop Limit, trailing and touched types | always | Option stops trigger on the bid and ask (double bid/ask), IBKR's default for options. | no |
| W10 | N1 types with Extended hours | Extended hours chosen | No IB answer is on record for {a stop} outside regular hours. The IB preview checks it. | no |

The present warnings stay (short sale, size, outside regular hours, LIVE, the session line, a limit through the market). W6's cut-off times rest on search excerpts of IB's pages (ORDER-TYPES 5.1 MOC); they are a warning, never a block.

## 5. The chart in the window

Every line is drawn at its price, snapped to the increment, labelled with the type word and the quantity. A dragged line changes its field exactly as typing would (the field shows any error; the drag itself is never blocked), and marks the draft as touched. The order's lines replace the one "Buy 184.36 · 100" line drawn today for every type.

| Type | Lines | Dragging |
|---|---|---|
| Limit, Limit on Open, Limit on Close | Limit: "Buy limit 184.36 · 100" (on Open: "Buy limit on open 183.00 · 100") | yes: the limit |
| Market, Market to Limit | a short mark on the price axis, no line: "Market ≈ 184.36" | no |
| Market on Open, Market on Close | none; the chart's lower left corner says "No price line: it takes the auction price." (at the foot of the plot, clear of the session names along its top: review S7) | — |
| MidPrice | dotted midpoint mark "Mid ≈ 184.355" (moves with the quote); Cap line if set | cap only |
| Stop | Stop: "Buy stop 186.00 · 100" | yes |
| Stop Limit | Stop and Limit, joined by a thin bracket on the axis | both |
| Trailing Stop | Stop now: "Trailing stop 182.34 · 1.84 behind", and a faint band from the last price to it (the trail) | yes: the distance to the last price becomes the trail (in $ or %, whichever is chosen) |
| Trailing Stop Limit | as Trailing Stop, plus the Limit line under it (sell) | stop: the trail; limit: the limit offset |
| Trailing Market if Touched | Trigger now, on the other side of the price: "Trailing trigger 186.02 · 1.84 above", with the band | yes: the trail |
| Market if Touched | Trigger: "Buy if touched 182.00 · 100" | yes |
| Limit if Touched | Trigger and Limit | both |
| Relative | dotted peg mark "Bid + 0.01 ≈ 184.36" (moves); Cap line if set | cap only |
| Snap to Midpoint, Snap to Market | dotted mark "Snaps to ≈ 184.35" | no |

Peg and snap marks (Market, Mid, Bid + offset, Snaps to) have an opaque label with a thin border, so they read over the candles (review S6); their dotted line says they move.

With Stop and target on: the present Stop and Target lines and the red and green zones, measured from the reference price of 2.2. Working orders of the new types draw their main line (limit, stop, trigger, the trailing stop now) with the present working-order style; that line can be dragged to make a Modify, as today; peg and snap marks of working orders cannot. The option ticket draws no lines (2.5).

## 6. Typed orders (search field and palette)

One type word per line. Numbers after a word belong to it. `@` or a bare second number is still the limit.

| Type | Words | Example |
|---|---|---|
| Limit | `@`, `at`, `lmt`, `limit`, or a bare price (present) | buy 100 nvda @ 184 |
| Market | `mkt`, `market` (present) | buy 100 nvda mkt |
| Market to Limit | `mtl` | buy 100 nvda mtl |
| MidPrice | `midprice` [cap] | buy 100 nvda midprice 185 |
| Stop | `stp`, `stop` + price (present) | sell 50 aapl stp 215 |
| Stop Limit | `stp` + stop, `lmt`/`@` + limit (present rule) | buy 100 nvda stp 186 lmt 186.5 |
| Trailing Stop | `trail` + amount or % (present) | sell 100 nvda trail 2% |
| Trailing Stop Limit | `trail` + amount or %, `offset` + amount | sell 100 nvda trail 2 offset 0.10 |
| Trailing Market if Touched | `trail mit` + amount or % | buy 100 nvda trail mit 1.5 |
| Market if Touched | `mit` + trigger | buy 100 nvda mit 180 |
| Limit if Touched | `lit` + trigger, [`@` limit; without it the limit is the trigger] | buy 100 nvda lit 180 @ 180.5 |
| Market on Open | `moo`, or `mkt opg` | buy 100 nvda moo |
| Limit on Open | `loo` + limit, or a limit with `opg` (present) | buy 100 nvda loo 183 |
| Market on Close | `moc` (present) | buy 100 nvda moc |
| Limit on Close | `loc` + limit (present) | sell 100 nvda loc 186 |
| Relative | `rel` + offset or %, [`cap` + price] | buy 100 nvda rel 0.02 cap 185 |
| Snap to Midpoint | `snap mid` [offset] | buy 100 nvda snap mid 0.01 |
| Snap to Market | `snap mkt` [offset] | buy 100 nvda snap mkt |

Messages (same style as today's). **Changed on 2026-12-22 (step `A35`): a typed order is that order or none.** Every word and every number of the line is in the order, or the line is refused with a sentence that quotes it and says how it is written; nothing is left out with a warning any more:
- A type word without its number blocks: "mit needs a trigger price, for example buy 100 nvda mit 180." (likewise "lit", "loc", "loo", "trail", "rel"; "offset" without a number too).
- Two type words, two times in force, two choices of hours, two sizes or two prices are refused, and so are 10.5 shares.
- A price the type does not take is refused.
- Every rule of 1.5 and 2.4 is a block with its sentence (as hours rules are today). So `moc gtc` blocks with "Market on Close is a DAY order only." and `loc 186 ext` with "Limit on Close works in regular hours only." (review, 2026-12-21).
- `moo` or `loo` with another time in force is refused: such an order is sent at the open (OPG).
- The palette row's "Order" fact reads "{Label} {main price}": "Market if Touched 180.00", "Trailing Stop 2 %".
- Opening the window from a typed order puts each number in its own field (the stop of `stp 215` goes into the Stop price, not into Stop and target: today's bug).
- `24/7` is typed as it is written, `ext` and `rth` as before. `early`, `overnight`, `early+day` and `early + day` are refused with the sentence of HOURS-SPEC section 5.
- Options are still not typed: the present block "Options are not typed here: pick the contract in the option chain." stays.

## 7. Market on Open and Limit on Open

- **One stored form.** An order keeps what IB receives: type `MKT` or `LMT` with time in force `OPG` (ORDER-TYPES 5.1, Code column). There is no stored type "MOO" or "LOO". The menu's entries "Market on Open" (id `MKT+OPG`) and "Limit on Open" (id `LMT+OPG`) are names of a pair, not new types.
- **Derived, never copied.** The entry shown as chosen is computed from the pair every time: time in force OPG with Market → Market on Open; with Limit → Limit on Open; otherwise the type's own entry. So a draft from a typed `opg`, a working order, an order from another app or a test fixture all show the right entry, and the two ways cannot drift apart because there is only one value.
- **OPG leaves the time-in-force control.** The stock ticket's control shows DAY, GTC, IOC, GTD. While Market on Open or Limit on Open is chosen, the control gives way to one read-only line: "At the open (OPG), part of Market on Open." The `KD.TIFS` list keeps OPG for compatibility.
- **Choosing it.** Market on Open sets the pair `MKT` + `OPG`; the time in force the person had is remembered with the draft. The line under the pop-up says "Time in force: at the open. Your GTC comes back if you choose another type." (only when it was not DAY).
- **Leaving it.** Choosing any other entry sets that type and puts the remembered time in force back, and the time-in-force note says once "Time in force back to GTC." Market on Open ↔ Limit on Open keeps OPG and the limit.
- **Everywhere else.** The order's chip says MOO or LOO; the sentence uses the auction words (4.1); the coverage bar and status sentence come from `KD.hoursStatus` with OPG, as today ("Waits for the opening auction at 9:30 AM ET …"). A working Market on Open shows the read-only line; its time in force cannot change (HOURS-SPEC line 71).
- **Typed.** `opg` with a limit or `mkt`, and the new `moo` / `loo`, all give the same pair. `opg` with another type keeps the present block "OPG takes market or limit orders only."

## 8. What stays; what is left

### 8.1 Stays as it is
The window and its layout (r13/TICKET.md, the owner's choice "A, the large window"); the review inside the window with the 0.6 s arming delay; Return opens the review and Confirm sends, never one key; Esc and Close keep the draft; Side, sizing in shares / $ / Risk $ for stocks; the three trading-hours choices with their bars, sentences and the refusal of a stock that is not traded 24/7; Stop and target with its OCA line and zones; More from IB with IB Adaptive and its three priorities, the condition editor, good after, iceberg, one-time stop adjustment, trigger method shown read-only; the strategy builder for spreads and Review Combo; modify mode (a working order keeps its type and hours); the present sentences of HOURS-SPEC word for word; `KD.ORDER_TYPES` (seven entries) and `KD.hoursCheck` exactly as they are.

### 8.2 Left for a later run
- From ORDER-TYPES "offer later": Trailing Limit if Touched; Trailing MIT, Snap to Midpoint and Snap to Market for options (an option test); Snap to Primary; Pegged to Midpoint and Pegged to Best (IBKR ATS venue); Pegged to Benchmark; Pegged to Stock and Volatility (option fields); combo with per-leg prices, relative combos; Accumulate / Distribute; DTC; Day + Pre-Market; standalone OCA; direct routing; delta hedge; scale orders; the undocumented flags; minimum quantity on options.
- Combo Market (offered by the document; spreads are not this run's menus).
- The algos beyond IB Adaptive (VWAP, TWAP, Arrival Price, Close Price, Dark Ice, the four Percentage of Volume, Minimise Impact, Balance Impact and Risk).
- New More from IB items: trigger method as a choice, all or none, hidden, discretionary amount, sweep to fill.
- In the option ticket: Stop and target, $ and Risk $ sizing, the option's own book, typed option orders, a one-leg strategy builder order going to the option ticket instead of a one-leg combination.
- MOC / LOC cut-off as an inert rule (now a warning only), until IB's times are read from a source better than search excerpts.

### 8.3 Open questions (a real Gateway, or IB's pages, would settle them)
1. Snap to Midpoint and Snap to Market: is the offset subtracted for a buy (as written here, Keel's reading of IB's catalogue) or added?
2. Trailing Market if Touched: which times in force does IB take (D8 assumes those of Market if Touched)?
3. A stop and target under MidPrice, Relative, Snap, Market to Limit and the touched types: accepted? (The window allows it as it does under Limit.)
4. ORDER-TYPES §7 questions 2, 5, 7, 8 and 10 apply unchanged.

## 9. Decisions this specification takes

- **D1. One flat menu, six headers, no "More types".** A pop-up holds no submenus (LIQUID-GLASS-RULES §8); 18 rows fit the screen; a hidden part slows exactly the search the owner asked about.
- **D2. The same 18-entry layout in both tickets, the 8 others dimmed in the option ticket.** HOURS-SPEC section 2 keeps unusable choices visible with a reason; the same positions in both tickets keep the hand's memory; an absent entry gives no reason.
- **D3. Title-case labels, spelled out ("Trailing Market if Touched", not "Trailing MIT").** HIG menu style; the neighbours ("Market if Touched") are spelled out; no abbreviation the window would have to explain.
- **D4. Fixed order plus type-select, no "recent" section.** Mac habit; a reordering menu breaks muscle memory.
- **D5. Primary choices (hours, time in force, Stop and target) make type entries inert, both ways; More from IB settings are kept and flagged instead.** The owner's both-ways rule (HOURS-SPEC line 68) for the visible controls; making the menu inert for a setting hidden in a disclosure would give a reason the person cannot see.
- **D6. Market on Close and Limit on Close are inert under GTC, IOC or GTD rather than switching to DAY.** Never change a choice silently; the reason names the one click needed. Market on Open and Limit on Open differ because OPG is part of what they are (section 7).
- **D7. Extended hours allowed for Stop, Trailing Stop, Trailing Stop Limit, Limit if Touched, Relative and Snap to Midpoint, with the grey note N1.** HOURS-SPEC ranks the owner's app (which allows them) above IBKR's FAQ (which does not); no IB answer is recorded either way, and the preview checks.
- **D8. Trailing Market if Touched takes DAY, GTC, GTD, IOC.** The document says "unconfirmed"; the owner's app treats it like Market if Touched, whose times these are.
- **D9. Stop and target cannot be attached to a trailing type.** A trailing order is itself the exit, and its moving price leaves the risk and reward rows without a fixed reference. Not a refusal by IB on record.
- **D10. A limit never carries into a stop or trigger field.** Today a limit silently becomes the stop on a switch; a different meaning should start from a stated default.
- **D11. Quote-based defaults**: stops and trailing distances 1 % from the last price (stops and triggers at least three price steps from it, rounded away from the market: on an option 1 % is less than one 0.05 step; repair of 2026-12-21), triggers 1 % on the near side, limit offset 0.1 %, Relative offset one increment, Snap offsets 0. Round, visible numbers the person adjusts; none is IB's.
- **D12. Trailing types show "Starts at" filled in, following the quote until edited.** IB's API examples send `trailStopPrice`, and the person sees where the stop begins.
- **D13. Undocumented types get one grey line and one review row, no warning to tick.** Briefly and without alarm; the IB preview is the real check.
- **D14. MOC / LOC cut-off is a warning, not an inert rule.** Its times rest on search excerpts (ORDER-TYPES 5.1 MOC).
- **D15. The option ticket is a mode of the same window, minimal in this run (2.5).** The option menu needs a form; the window has none for options today; Stop and target and sizing modes wait.
- **D16. B and S open an option only when the chain's cursor is on an option cell.** Elsewhere they keep opening the stock, as today.
- **D17. No price lines on the stock chart for option orders.** Premiums are not stock prices.
- **D18. Peg and snap marks are drawn but not draggable.** They move with every quote; the offset and cap are what the person sets.
- **D19. `KD.ORDER_TYPES` and `KD.hoursCheck` stay exactly as they are; the window reads new, added names (section 11).** About a dozen app copies and the kit's tests read the present ones; growing them would break those boards and `t_data.js` ("seven order types", the hoursCheck grid).
- **D20. Market's note changes to "Fills at once at whatever price is there."** The present "Regular hours only" contradicts HOURS-SPEC line 69 (choosable with Extended hours, with a warning). Only in the window's menu table; `KD.ORDER_TYPES` keeps its text.
- **D21. Group names**: Basic, Stops, Trailing, If Touched, Open and Close, Pegged (short forms of the document's groups).

## 10. Where this departs from ORDER-TYPES.md

- **The option menu shows 18 entries with 8 dimmed, not a list of 10.** The 10 offered are exactly the document's; only the presentation differs (D2).
- **No "More types" part.** The document suggests "the rest sit behind a 'More types' part of the same menu"; this specification shows all 18 under six headers (D1).
- **"Trailing Market if Touched", not "Trailing MIT", as the label** (D3).
- **Stop and target not attachable to trailing types**: the document is silent (D9).
- Nothing is offered that the document marks offer-later or not offered, and every type the document offers for these two menus is in them.

## 11. For the builders

### 11.1 Who changes what (so the three-way merge against `tmp/a-base/` stays simple)
- **Builder 1 (data and typed orders)**: `kit/v11/keel-data.js` (edit a copy under `tmp/ot/`, test the copy, move it into place in one step, then `node tools/kd-check.js` at once; on failure put the previous file back first; keep the first previous file as `kit/v11/keel-data.before-ordertypes.js`); `kit/v11/t_data.js` (a new section only; no present assertion changes); `kit/v11/DATA-KIT.md` (a new subsection); `kit/app-snap/peek-t-window/parts/palette.js`.
- **Builder 2 (the window)**: in `kit/app-snap/peek-t-window/`: `core.js` (dpatch, orderOf, mpatch, the ticket action, orderView chip), `parts/ticket.js`, `parts/ticket.html`, `parts/ticket.css`, `parts/review.js`, `parts/review.html`, `parts/hours.js`, `parts/chart.js`, `parts/inspector.js`, `parts/options.js` and `parts/portfolio.js` (the option entry points only), `parts/chrome.js` (menu type-select and the inert-press help tag only); `src/Q-T-Window.src.html` only if the board's note must name the new types.
- Never: `kit/app-snap/peek/`, `src/Q-Peek.src.html`, `r13/panel*`, `r13/kinds/`, the Q-P-* and Q-L6-* boards, `tools/`, `project/canvas.json`, `r13/mkpage.py`, `r13/notes/`, Tape, `ref/app/`.

### 11.2 What the data kit adds (names and shapes; additions only)
- `KD.ORDER_GROUPS`: `[{id, label}]` in menu order: basic Basic, stops Stops, trailing Trailing, touched If Touched, auction Open and Close, pegged Pegged.
- `KD.ORDER_MENU`: 18 frozen entries in menu order, each `{id, group, label, word, phrase, chip, api: {type, tif}, note | {BUY, SELL}, fields: [...], stk: true, opt: true | 'no' | 'later', optWhy, rthOnly, extNote, tifs: {stk, opt}, bracket: true | why, cond: {send, cancel}, iceberg, adjust, evidence: 'documented' | 'paper', ref}` (ref = the ORDER-TYPES row). `id` is the API string, or `MKT+OPG` / `LMT+OPG`; `api.type` is what an order record stores.
- `KD.entryOf(type, tif)` → the menu id (section 7); `KD.ORDER_MENU` gives the pair the other way.
- `KD.optionQuote(sym, {expiryId, strike, right}, tick)` → the chain row's quote plus `{spot, tick, label, longLabel, expiry, dte}`, or null for a contract the chain does not have (added in the repair of 2026-12-21). `KD.orderLevels`, `KD.describeOrder` and `KD.reviewWarnings` price a draft or order that carries `opt` from it.
- `KD.orderCheck(order)` → `{ok, problems: [{field, text}], warnings: [{id, text, mustTick}], inert: {type: {<menu id>: text | null}, hours: {...}, tif: {...}, bracket, algo, cond, cancelIf, iceberg, adjust}, entry, hours, locked}`. It starts from `KD.hoursCheck` and applies 1.5, 2.2 and 2.4 over it, so the seven present types give the same answers except where this specification corrects them (R4's advice for regular-hours-only types, R5 to R8).
- `KD.ticket(draft)`: accepts the new draft fields and the new types; returns the same shape; `price` is the reference price of 2.2. Answers for the seven present types stay the same, except that Market on close takes the last price (today the stale limit) and Stop's price comes from the stop field.
- `KD.parseOrder`: the words of section 6; the output keeps its shape and adds `trigger, initStop, lmtOffset, offset, offsetPct, cap` where used; `type` and `tif` stay the stored pair.
- `KD.describeOrder`, `KD.reviewWarnings`, `KD.whatIf`: the words of 4.1, the warnings of 4.3 (each with an `id` W1 to W10), and the price each new type is previewed at. The sentences of the four types whose words change (Market on Close, Limit on Close and the OPG pair) change for every board; no test asserts them; say so in the report.
- New draft fields (core's `dpatch` must accept them, numbers like `entry`): `trigger` (also MIT and LIT), `initStop`, `lmtOffset`, `offset`, `offsetMode` (`'amt' | 'pct'`), `cap`, `tifBefore`. STP keeps its stop in `entry` and STP LMT in `trigger`, as stored today; the form decides which label to show.

### 11.3 Order of work and checks
1. Builder 1 lands `ORDER_MENU`, `ORDER_GROUPS`, `entryOf` and `orderCheck` first (additions only), then the rest. Builder 2 starts on the menu and the fields against those names.
2. Data: `node tools/kd-check.js` after every save; the kit's tests as `kit/v11/DATA-KIT.md` says, all passing, with a new section that checks every entry of 1.5 and the mirror of 2.4 against the sentences above, word for word.
3. Board: `zsh tools/tshell.sh Q-T-Window kit/app-snap/peek-t-window` (the size warning is expected); then `KEEL_PORT=8768 node tools/kshot.js Q-T-Window --w 1440 --h 900` with a clean console. Pictures at least: the stock menu open; the option menu open; each of the 18 types chosen (stock) and the 10 (option); Extended hours with the menu open (R5); GTC with the menu open (R6); Market on Open chosen (the read-only time-in-force line); a trailing stop dragged on the chart; the review of Market if Touched with W4; the review of Snap to Midpoint (section 3); a typed `buy 100 nvda mit 180` opened; dark and light.
4. Both builders list every file they changed.

### 11.4 Things to watch in the present code
- `core.js` `dpatch` drops any type not in `KD.ORDER_TYPES`: it must accept the menu's types.
- `ticket.js` `PX`, `PXLAB` and `fieldOf` know seven types; `fieldOf` maps problem texts by regular expression: take `{field, text}` from `KD.orderCheck` instead for the new texts.
- `ticket.js` sets `opt: false` always: the option mode starts there.
- `chart.js` `lineItems` draws `d.entry` for every type (section 5 replaces it).
- `palette.js` `draftOf` puts a typed stop into the bracket's `stop` (section 6).
- `chrome.js` `menuKey` has no type-select; its `rows()` already supports `head` rows for the section headers.
- `hours.js` (`KHR`) calls `KD.hoursCheck`: in the window's copy it must use `KD.orderCheck` so the Trading hours rows carry the mirror sentences.
- The `fresh()` draft follows the quote while untouched: new defaults (stop, trigger, start) must follow it the same way and stop following once typed into or dragged.

## 12. Changes made by the repair of 2026-12-21 (r13/done/ot-review.json)

- **Option ticket (M1).** Built as 2.5 says, with the price step above. The review adds the option's "Triggers on: Double bid/ask (IBKR default for options)" row for Stop, Stop Limit, the two trailing types and the two touched types; W9 shows in the form's footer. The option order's row in Orders names its contract ("NVDA Dec 11 185 C").
- **Modify (M2).** A working order is changed by the field that sets it off: Limit price (Limit, Stop Limit's limit, Limit if Touched's limit, Limit on Close), Stop price (Stop), Trigger price (Market if Touched, Limit if Touched), Trailing amount or % (the trailing types), Price cap (MidPrice, Relative). Market, Market to Limit, Market on Close, Market on Open and the Snap types change their quantity only; the popover says "The market sets this order’s price: only its quantity can change here."
- **Tiles and rows (M3).** A working order's tile and row name its type and show the level that sets it off, and its distance from that level. Tile words, short enough for a tile's foot: "Stop 185.95" (Stop, Stop Limit, the trailing stop now), "Trigger 182.36" (Market if Touched, Limit if Touched, Trailing MIT now), "Relative · bid + 0.01", "At the close", "At the open", "Midpoint", "Limit on close 186.00". The Orders row's title is the type's chip when its words would be cut ("Buy TRAIL LMT", "Buy LIT · limit 184.11"), with the whole sentence as its tip. An option order names no distance (its level is a premium).
- **Review warnings at the review's moment.** `KD.reviewWarnings` takes `qTick`; the window passes the moment the review opens, so W4 names the same last price as the rows.
- **Short options.** Selling an option with no position warns "You hold no NVDA Dec 11 185 Call: this opens a short option position, and IBKR may assign you." (ticked), not "a short sale". A buy is checked against a short only when one is held.
- **Snap sentences.** A zero offset is not said: "snap to midpoint", "snap to market, the ask" (before: "− 0.00").
- **Trailing orders (S5).** A trailing order stores where its stop or trigger started (`initStop`). Once working it moves only the way it may (a sell stop only up, a buy stop only down); in modify mode the field reads "Stop now" or "Trigger now".
- **The mock's fills (S13).** Market if Touched and Limit if Touched fill when the trigger trades; option Market and Limit orders fill at the option's ask or bid; the other option types stay working in the mock.
- **Review price (S3, S4).** The IB preview of a peg or Market order is asked at the price the review shows, and the sentence and the rows come from the same moment.
- **Small fixes.** The type pop-up opens from the keyboard (Space, Return, the arrows: S1); cancelled rows keep their words (S8); an IB Adaptive set on a type that does not take it is shown on in red and one click removes it (S9); a typed order the palette cannot review opens in the window with its reason (S10); amounts show "—" while a field has an error (S11); the window's head sentence wraps to two lines (S12).
