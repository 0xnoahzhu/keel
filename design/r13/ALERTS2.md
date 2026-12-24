# Alerts, step 2: the New Alert window (built into Q-Peek)

Board: `project/Q-Peek.dc.html` (copy `project/ZZ-Peek-alerts2.dc.html`). Part `alertwin` (kit/app-snap/peek/parts/alertwin.*). Pictures: `shots/al2-sheet.png`.

## As built

- One window, 1180 x 744, the order window's family: an opaque sheet over the dimmed page. Return adds, Esc closes.
- Head: New Alert, the subject pop-up (NVDA / My NVDA Position / option positions / My Account), name, live last price and change.
- Left: 1-hour bars of the last 5 trading days in the chosen hours. The level is a dashed line with a bell tag; a range is shaded; MA, EMA and BOLL draw their line; RSI, MACD and KDJ get a small pane. A dot marks each time the condition came true: filled = sounds with the chosen Repeat, ring = true but kept quiet. Under it: "Would have sounded ..." with the times.
- Right: "Alert me when", every kind at once in labelled groups, twins joined. Then the sentence with values editable in place (number field with a stepper, or a pop-up) and a muted "now ..." line. Repeat: Only Once / Once a Day / Every Time, each with its count. Hours pop-up. Note.
- Keys in the window: Left and Right walk the kinds, Up and Down the groups, Tab goes to the first value, Up and Down in a value step it (Shift: ten steps), 1 2 3 choose Repeat, Return adds, Esc closes.
- Groups shown: a symbol gets Price, Today, Fast Move, Volume, Indicators, Events. A stock position puts My Position first; an option puts Option first; My Account shows Account and At a Time.

## Sentences

Counts are for NVDA (TSLA for the option), Pre-market to After-hours, Nov 30 to Dec 4, as Only Once / Once a Day / Every Time.

| Group | Sentence (default) | Data | Count | Sounds in the mock |
|---|---|---|---|---|
| Price | NVDA rises above 190.00 | last (tick 4) | 0 / 0 / 0 | yes |
| Price | NVDA falls below 180.00 | last | 1 / 4 / 50 | yes |
| Price | NVDA bid rises above 190.00 | bid (tick 1) | none | yes |
| Price | NVDA ask falls below 180.00 | ask (tick 2) | none | yes |
| Price | NVDA enters 179.00 to 181.00 | last | 1 / 5 / 83 | yes |
| Today | NVDA is up (down) more than 5% today | last vs previous close (tick 9) | 0 / 0 / 0 | yes |
| Today | NVDA breaks today's high 185.83 (low 180.33) | high, low (ticks 6, 7) | 1 / 5 / 36 (low 1 / 4 / 12) | yes |
| Today | NVDA crosses the previous close 178.39 | last, close | 1 / 5 / 77 | yes |
| Fast Move | NVDA rises (falls) 1.5% within 5 minutes | 5-min bars; 3 min uses today's 1-min bars | 1 / 3 / 4 (falls 1 / 1 / 1) | no: Watching |
| Fast Move | NVDA pulls back 2% from the day's high (bounces from the low) | last, Keel's running high and low | 1 / 4 / 17 (1 / 5 / 9) | no |
| Volume | NVDA's volume today passes 180M shares | volume (tick 8) | 1 / 2 / 2 | yes |
| Volume | NVDA trades 2x its usual 5-minute volume | 5-min bars, same slot on 9 days | 0 / 0 / 0 | no |
| Volume | NVDA's turnover today passes $35B | volume x VWAP | 1 / 2 / 2 | yes |
| Volume | NVDA bid (ask) size passes 20,000 shares | sizes (ticks 0, 3) | none | yes |
| Indicators | NVDA crosses below its 20-day average (EMA) | daily bars | 1 / 5 / 33 (EMA 1 / 5 / 26) | no |
| Indicators | NVDA RSI 14 on 1-hour bars rises above 70 | bars | 1 / 2 / 2 | no |
| Indicators | NVDA MACD on 1-hour bars makes a golden cross | bars | 1 / 3 / 3 | no |
| Indicators | NVDA touches the upper Bollinger band (20, 2) | bars | 1 / 5 / 8 | no |
| Indicators | NVDA KDJ on 1-hour bars: K crosses above D | bars | 1 / 5 / 6 | no |
| My Position | NVDA falls back to my cost 176.20 | last, position | 1 / 1 / 5 | yes |
| My Position | My NVDA P&L rises above +$8,000 (falls below +$2,000) | last x 600 shares | 0 / 0 / 0 (1 / 4 / 56) | yes |
| My Position | NVDA comes within 1% of my stop 172.00 | last, working stop | 0 / 0 / 0 | yes |
| My Position | My NVDA position loses more than $3,000 today | last vs previous close x 600 | 0 / 0 / 0 | yes |
| Option | TSLA comes within 1% of the 340 strike | TSLA last | 1 / 4 / 13 | yes |
| Option | TSLA crosses the breakeven 330.20 | TSLA last | 0 / 0 / 0 | yes |
| Option | Delta of TSLA Dec 18 340 P goes beyond -0.50 | option greeks (tick 13) | none | no |
| Option | Implied volatility rises above 50% (falls below 40%) | option IV | none | no |
| Option | TSLA Dec 18 340 P is 7 days before it expires | contract expiry | none | no |
| Option | Midpoint rises above 19.60 (falls below 4.90) | option bid and ask | none | no |
| Account | My account's P&L today rises above $10,000 (falls below -$2,500) | account updates | none | no |
| Account | My margin cushion falls below 30% | account updates | none | no |
| Events | NVDA is halted or resumes trading | halted (tick 49) | none | no |
| Events | A new headline mentions NVDA | IB news subscriptions | none | no |
| Events | Remind me about NVDA 15 minutes before the close | the day's hours | none | no |

The Every Time counts use the qa model: the price must go back past the level by 0.05% (at least a cent) before it can sound again, and at most once every 5 minutes (a fast move: its window).

## Defaults (each rule)

- Rises Above / Falls Below: 3% away, rounded to the nearest $5 above $100 ($1 from $20, $0.10 below). 184.35 x 1.03 = 189.88 gives 190.00.
- Enters a Range: top = 98% of last, rounded to the dollar; width = 1% of last, rounded to the dollar, at least $1 (181 and 179).
- Bid / Ask: as Rises Above / Falls Below.
- Up / Down More Than: three times the average daily move of the last 20 days, rounded down (1.83% x 3 = 5).
- Fast move: the biggest 5-minute move of the 5 days, rounded down to 0.5% (1.79% gives 1.5%).
- Pull-back and bounce: 2%; it can sound again once the price is back within half of that.
- Volume Above: IB's average volume with its two leading figures (182.4M gives 180M, 3.2M stays 3.2M, 812,000 gives 810,000). Turnover: average volume x last, rounded up: from $10B on to the next $5B ($33.6B gives $35B), below that to two leading figures (800,000 shares at $12 give $9.6M). Up and Down change the second figure (180M by 10M, 3.2M by 0.1M, 810,000 by 10,000), Shift ten times that. The number shows every decimal it needs (1.5M, not 2M): what is shown is what is watched. Sizes: 5 x the larger size now, rounded up to 10,000.
- MA and EMA: 20 days, direction toward the price. The live 20-day average includes the price itself, so the price crosses the mean of the 19 closes before (180.64 today).
- RSI 14 rises above 70 (switching to falls below keeps the value; the tooltip suggests 30); MACD 12, 26, 9; BOLL 20, 2; KDJ 9, 3, 3; all on 1-hour bars.
- P&L Above / Below: now +/- 2% of the position's value, rounded away to $1,000. Near My Stop: within 1%. Loses Today: 2.5% of the value, rounded to $1,000.
- Near the Strike: half the distance now, rounded to 0.5%. Breakeven: strike minus (plus) the premium. Delta: 0.10 further, to the next 0.05. IV: 5 points, to the next 5. Expiry: 7 days. Option price: 2x and half the price paid.
- Account: P&L now + 2% of net liquidation, rounded to $5,000; -1% of net liquidation, rounded to $500; cushion 20 points lower, rounded to 5.

## Choices

- Not possible with IB data: turnover ratio (IB gives no shares outstanding or float). New announcement became New Headline.
- The day's high and low in history are the regular session's, from 10:00 AM (the first half hour sets the range).
- Position counts assume the position held all 5 days.
- The window is a sheet (ui.sheet alertwin): menus and pop-ups stay above it; Esc closes it from any field.
- The chart's right-click "Alert at <price under the pointer>" adds at once, with Undo, rounded to 0.05.

## Open points

- The Trade page's Activity list (part detail, not changed) shows a kind without a price as "Alert <sentence> -".
- Edit... reopens the window filled in; an above/below alert made by dragging or by "Alert at" has no Edit (drag its tag).
- Every Time re-arming in the live mock was not watched long enough to sound twice (the quiet time is 5 minutes of mock ticks).
- The old popover 'watchlist.alert' is no longer opened by any entry point; its code is still in watchlist.*.
