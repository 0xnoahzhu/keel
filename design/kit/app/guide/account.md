# Part account (prefix `ac-`)
The account figures: tiles, the secondary line, the What If stress test and the margin outlook popover. Content layer only (never glass), except the popover.

## Fragments and boxes
| Fragment | Include | Box |
|---|---|---|
| `tiles` | `<!-- @@PART:account.tiles -->` | layout `row`: 640 to 1200 wide, 76 high (Base Portfolio page: 900 x 76). Layout `column`: 200 to 320 wide, about 6 x 28 high. Layout `line`: 28 high, from 430 wide (Base strip row: 430 x 28); items drop from the right when narrow |
| `detail` | `<!-- @@PART:account.detail -->` | any width from 320; one line of 11 to 12 px, wraps to two below about 900 |
| `whatif` | `<!-- @@PART:account.whatif -->` | 300 to 1200 wide, 230 to 400 high (Base: 900 x 250). Draws nothing while What If is off: the shell shows the box only when `st.whatIf.on` |
| `overlay` | through `<!-- @@OVERLAYS@@ -->` | the margin outlook popover (`account.margin`), placed by `KA.place` at the clicked tile |

A second layout in the same window: `acLine: {part: 'account', layout: 'line'}` in `KA.vals` and `<!-- @@PART:account.tiles as=acLine -->`.

## Options (`KA.vals(A, {account: {...}})`)
`layout: 'row' | 'column' | 'line'` (default `row`).

## State
What If's `on` and `move` live in core's `st.whatIf` (`A.do.whatIf`, Trade › What If), so the menu command and this part agree. The focus is core's selection: a selected position row focuses the chart on its underlying (shares and options in one line). The part's own slice `st.account` holds only `moveText` (the market-move field while typing).

## Selector for other parts and shells
`KA.parts.account.scenario(A)` → `null` while What If is off (or while replaying), else `{move, focus, rows: [{id, sym, label, pnl, price, share}], total, netLiqAfter, excessLiquidityAfter, buyingPowerAfter, curve: [{move, pnl}]}` from `KD.stress`. `price` is the scenario price (last + P&L per unit), `share` the row's share of the total move in %. The portfolio part uses it for its What If columns.

## Commands
| Id | Does | Suggested menu and key |
|---|---|---|
| `account.whatif` | toggle What If | Trade › What If… (core's `whatIf` does the same) |
| `account.whatifReset` | market move back to 0% | What If pane: Reset |
| `account.margin` | open the margin outlook popover | View › Margin Outlook |
Esc closes What If (the part's rung of the Esc ladder) after the popovers and sheets.

## What it shows
- Tiles: Net liquidation (hero), Day P&L (amount and %), Unrealized, Realized today, Excess liquidity (bar of its share of net liquidation plus the word comfortable / watch / low: 25% and 10% are the edges, a Keel decision), Buying power. Each has the sentence of `KD.ACCOUNT_HELP` as help tag. Day P&L and Unrealized tick; the stamp "as of 1:50 PM · IB updates these about every 3 minutes" sits once at the end of the row. Excess liquidity and Buying power open the margin outlook. With What If on each tile adds "→ scenario value".
- Line layout: Net liq, Day P&L, Excess liq (short captions; the excess word is in its help tag).
- Margin outlook: next margin change (IB look-ahead, at 4:00 PM ET), after the options expiring Dec 18, cushion (Keel estimate: excess liquidity / net liquidation), day trades left today and for the next four days, the stamp.
- What If pane: market move field (arrows ±0.5, Shift ±5, Return applies), slider −20% to +20% (drag), −10% −5% +5% +10%, Reset, Close; the P&L curve (whole account, or the selected position's underlying, with Whole Account to go back), the four largest contributors (click selects the position), "Margin after (Keel estimate)".

## States
Live; connection lost (live tiles dim, the stamp reads "Frozen since …"); replaying (that day's net liquidation, day P&L, realized and unrealized; the others show "–" and the stamp says IB keeps no other figures for past days); What If; dark and light.

## What a shell provides
The boxes above; a control for What If (or the menu command); the whatif box shown only while `st.whatIf.on`.

## Mock-only figures
Day trades for the next four days (IB sends them; the mock data has only today's 3): shown as 3 each. Margin after (What If) is a Keel estimate from the stress test.

## IB rows (IB-INTERFACES table 2.6 rows this part draws)
| IB field | Words here |
|---|---|
| LookAheadExcessLiquidity, LookAheadNextChange | "Next margin change (IB look-ahead)", "Excess liquidity at 4:00 PM ET" |
| PostExpirationExcess | "After the options expiring Dec 18" |
| none: IB's own Cushion is rounded and not shown | "Cushion (Keel estimate)": excess liquidity / net liquidation (49.0% in the data) |
| DayTradesRemaining, T+1..T+4 | "Day trades left today" and the next four days |
| every account value | stamp "as of 1:50 PM · IB updates these about every 3 minutes" |
What If beta: IB Gateway has none; the pane says "computed by Keel from IB daily bars".

## Known limits
The curve beyond ±10% calls `KD.stress` per whole step (the data kit's curve stops at ±10).
