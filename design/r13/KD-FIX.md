# KD-FIX: the data kit's day figures, corrected

Corrected copy: `kit/v11/keel-data.fixed.js`. `kit/v11/keel-data.js` itself was not touched.
Tools: `node tools/kd-check.js <data file>` (the invariants I1 to I7), `node tools/kd-diff.js <old file> <new file>` (every changed value over a wide sweep of the API).

## 1. What was wrong
- Each position's day P&L was a stored constant, about 0.21 × the real figure (NVDA 750.49, where the price move alone gives 3,576.00). `ACCOUNT.dayPnl` 1,809.90 was their sum. The replay (`accountAt`, `positionsAt`) scaled the price path by the same constants and spread the rest over the day.
- SPY, QQQ and IWM moved about twice as much as their indexes (SPY +2.52% beside SPX +1.12%). SPX 6,842.10 was 11.16 × SPY; the market ratio is about 10.03.

## 2. The definition used, and where it is written
A position's day P&L is IB's daily P&L for that position: the change in its value since the previous close, today's trades included, commissions not included.

    day P&L = multiplier × [ (quantity carried into the trade date − quantity sold today) × (last − previous close)
                             + Σ today's buys  q × (last − fill price)
                             + Σ today's sales q × (fill price − previous close) ]

The code computes the same sum as `quantity now × last − quantity carried × previous close − net cost of today's fills` (one line, `dayPnlOf` in the kit), which also covers a short position: the TSLA put is −2 × 100 × (mark − previous close).

- Sources in this tree: `docs/IB-CAPABILITIES.md` rows "Account P&L" and "Position P&L" (`reqPnL` → `pnl(dailyPnL, unrealizedPnL, realizedPnL)`, `reqPnLSingle` → `pnlSingle(pos, dailyPnL, …, value)`, "current day only"); `docs/IB-INTERFACES.md` 2.6 (reqPnL needs the Gateway setting "Prepare portfolio PnL data", citing IB's `tws-api/doc/accounts/pnl.md`), section 5 ("When reqPnL resets is untested") and the conflict note on PnLSingle realized P&L. The kit's own `ACCOUNT_HELP.dayPnl` says the same in words: "counted from yesterday's close (IB: Daily P&L)".
- Not checked: none of these documents writes the formula out. The formula above is the one in the brief. I did not read IB's own page (its mirror lives in the Tape repository, which I may not open).
- "Quantity carried into the trade date" is the position at 8:00 PM Thursday, when today's trade date starts (`docs/HOURS-SPEC.md` 1). NVDA's 50 shares bought Thursday at 4:50 PM (fill f11) belong to Thursday's trade date, so they are part of the 500 carried in.
- Rounding: each position is rounded to the cent (`r2`); `ACCOUNT.dayPnl`, `account()` and `totals()` are the sum of the rounded rows, so rows add up to the total to the cent. At every tick the prices have two decimals, so each row is exact anyway.
- Account day percent: dayPnl / (net liquidation − dayPnl) = 5,640.20 / 243,200.10 = 2.32%. `accountAt(-1, 960).netLiq`, the net liquidation at the previous close, is exactly 243,200.10.

Today (Fri Dec 4, 1:52 PM ET):

| Position | Formula | Day P&L |
|---|---|---|
| NVDA | 500 × (184.35 − 178.39) + 100 × (184.35 − 181.20) | +3,295.00 |
| AAPL | (350 − 50) × (221.26 − 226.10) + 50 × (222.80 − 226.10) | −1,617.00 |
| MSFT | 120 × (451.55 − 447.92) | +435.60 |
| META | 40 × (602.78 − 607.89) | −204.40 |
| SPY | 200 × (613.30 − 606.51) | +1,358.00 |
| QQQ | 100 × (535.33 − 527.63) | +770.00 |
| AMD | 350 × (141.12 − 136.80) + 50 × (141.12 − 138.90) | +1,623.00 |
| TSLA Dec 18 340 P | −2 × 100 × (8.95 − 8.85) | −20.00 |
| Account | sum | +5,640.20 |

## 3. The option's previous close
KD had none. I added `prevClose: 8.85` to the option position. It is the kit's own model price at Thursday's close: `optMarkAt(-1, 960)` is Black-Scholes at TSLA 347.99 with the volatility the kit solves from today's mark. So the replay is continuous: the option's day P&L starts at 0.00 at Thursday 4:00 PM. Plausibility: TSLA is −1.22 on the day; delta −0.38 alone says the put gains about 0.46; one day of theta (−0.29 a day, 0.91 of a day since the close) takes about 0.26 back; the model gives +0.10 (8.85 → 8.95). The short position loses 20.00. `positionRows()` now shows the put +1.13% on the day (it showed −1.04%, from the old constant).

## 4. What changed in the code (kit/v11/keel-data.fixed.js; diff against keel-data.js)
1. `ROWS`: the day change of SPY 2.52 → 1.12, QQQ 2.75 → 1.46, IWM 1.38 → 0.88. Each previous close is derived from last and change, so this moves only the previous closes: SPY 598.22 → 606.51, QQQ 521.00 → 527.63, IWM 232.98 → 234.14. The lasts stay.
2. `INDS`: SPX last 6,842.10 → 6,151.40 (10.03 × 613.30), change still +1.12%, so its previous close is 6,083.27 and the point change +68.13.
3. `ANCH` (the price path's story points) for SPY and QQQ: every point that is not a fill is multiplied by the factor of the previous close (SPY × 606.51 / 598.22, QQQ × 527.63 / 521.00). SPY: Monday's open 572.40 → 580.33, the closes of Mon, Tue and Wed 574.35 → 582.31, 592.30 → 600.51, 601.10 → 609.43. QQQ: the closes 494.60 → 500.89, 509.20 → 515.68, 523.60 → 530.26. The two fill points stay (SPY 571.30 on Mon Nov 30 9:45 AM, QQQ 498.00 on Tue Dec 1 11:02 AM). IWM has no story points: its whole history follows its previous close by itself.
   Today's opens (added by the verification, 2026-12-21): `ANCH` gains `[0, 570, …]` for SPY 612.81, QQQ 535.42 and IWM 235.74. Each ETF now opens as far above its new previous close as its index did before the fix (+1.04%, +1.48%, +0.68%). Because the path between the previous close, the open and now is joined in log space on the session clock and each index is its ETF scaled with a drift on the same clock, this keeps the whole of today's path of SPX (in percent), NDX and RUT (in level) as it was, to rounding (at most 0.005%). Without it, NDX opened 21,556.42 instead of 21,608.22 and the 10:00 AM strip read SPX +0.69%, NDX +1.32% instead of +0.92%, +1.53%.
   Why: SPY's and QQQ's older story points pin their history. Moving only the previous close would have turned Thursday from "slightly lower" into a gain of +0.9%, which contradicts two of the news headlines and the kit's own test, and would have shifted all of NDX's history by −1.26%. With the scaling, every past day of SPY, QQQ, IWM, SPX, NDX and RUT moves by the same percentage as before, and NDX and RUT keep their history (to rounding, at most 0.016% on a daily close).
4. `POSITIONS`: no stored day P&L any more; `dayPnl` is computed right after `FILLS` by `dayPnlOf` and the array is frozen after that. The option gains `prevClose: 8.85`.
5. `ACCOUNT.dayPnl` is computed as the sum of the rounded rows, then `ACCOUNT` is frozen.
6. The replay: `plan(0)` (today's trade date) no longer scales by stored constants and spreads nothing; `pnlAt` uses `dayPnlOf` at the moment's price (`valAt`) with the fills up to that minute. Between Thursday's close and 8:00 PM (still Thursday's trade date) it counts the fills after Thursday's close (`AFTER`). Everything else of the replay is kept: past days use their stored values and the old spreading (a past day's curve still ends on its stored value), the count moves on after the close and restarts at 8:00 PM, realized P&L is untouched.
7. `positionRows`, `account`, `totals` needed no change: they already take the stored row value plus quantity × (tick price − last), which is the same formula at the tick price.

## 5. Every figure a board can print that changed
Canonical moment (now, tick 0) unless stated.

| What | Before | After |
|---|---|---|
| Account day P&L (`ACCOUNT`, `account()`, `totals()`, `dayInfo(0).pnl`, today's calendar cell, `accountAt(0, 832)`) | +1,809.90 | +5,640.20 |
| Account day percent (dayPnl / (net liq − dayPnl)) | 0.73% | 2.32% |
| NVDA day P&L | +750.49 | +3,295.00 |
| AAPL day P&L | −304.72 | −1,617.00 |
| MSFT day P&L | +91.40 | +435.60 |
| META day P&L | −42.88 | −204.40 |
| SPY day P&L | +632.95 | +1,358.00 |
| QQQ day P&L | +300.78 | +770.00 |
| AMD day P&L | +362.99 | +1,623.00 |
| TSLA put day P&L | +18.89 | −20.00 |
| TSLA put day change (`positionRows` chgPct) | −1.04% | +1.13% |
| TSLA put previous close (new field `prevClose`) | none | 8.85 |
| Semis subset total (NVDA + AMD) | +1,113.48 | +4,918.00 |
| Day P&L at ticks 1 / 5 / 17 (`account(t)`) | 1,712.10 / 1,913.30 / 1,751.90 | 5,542.40 / 5,743.60 / 5,582.20 |
| Net liquidation at Thursday's close (`accountAt(-1, 960)`) | 247,030.40 | 243,200.10 |
| Net liquidation at any past moment | | 3,830.30 lower (today's net liquidation is fixed and today's day P&L is 3,830.30 higher) |
| SPY previous close / change / change % | 598.22 / +15.08 / +2.52% | 606.51 / +6.79 / +1.12% |
| SPY open / high / low / VWAP | 606.60 / 614.19 / 605.53 / 609.41 | 612.81 / 616.72 / 610.25 / 613.13 |
| SPY volume (quote; dayStats) | 51.40M; 50.44M | 46.25M; 45.37M |
| SPY 52-week high / low; 30-day HV | 621.67 / 510.57; 15.19% | 630.18 / 517.61; 13.75% |
| SPY Thursday open / high / low / close / VWAP | 601.41 / 602.94 / 596.04 / 598.22 / 600.00 | 609.75 / 611.30 / 604.30 / 606.51 / 608.32 |
| QQQ previous close / change / change % | 521.00 / +14.33 / +2.75% | 527.63 / +7.70 / +1.46% |
| QQQ open / high / low / VWAP | 530.44 / 536.91 / 527.02 / 532.06 | 535.42 / 538.39 / 530.05 / 535.08 |
| QQQ volume (quote; dayStats) | 34.75M; 34.08M | 31.79M; 31.17M |
| QQQ 52-week high / low; 30-day HV | 540.52 / 410.36; 19.80% | 547.38 / 415.58; 18.65% |
| QQQ Thursday open / high / low / close | 520.62 / 525.38 / 515.92 / 521.00 | 527.24 / 532.07 / 522.49 / 527.63 |
| IWM previous close / change / change % | 232.98 / +3.22 / +1.38% | 234.14 / +2.06 / +0.88% |
| IWM open / high / low / VWAP | 234.88 / 237.45 / 233.75 / 235.50 | 235.74 / 237.86 / 234.46 / 236.02 |
| IWM volume (quote; dayStats) | 27.03M; 26.53M | 26.15M; 25.66M |
| IWM 52-week high / low; 30-day HV | 252.33 / 211.15; 16.89% | 253.59 / 212.19; 16.60% |
| SPX last / previous close / change | 6,842.10 / 6,766.32 / +75.78 | 6,151.40 / 6,083.27 / +68.13 |
| SPX open / high / low | 6,836.56 / 6,881.44 / 6,807.74 | 6,146.47 / 6,186.73 / 6,120.55 (the same percentages from the previous close as before) |
| SPX 52-week high / low | 7,031.06 / 5,774.55 | 6,320.25 / 5,191.25 |
| SPX Thursday close (article h11 "At the close the S&P 500 stood at …") | 6,766.32 | 6,083.27 |
| NDX open / high / low today (rounding) | 21,608.22 / 21,724.24 / 21,396.92 | 21,608.08 / 21,724.23 / 21,396.60 |
| RUT open / high / low today (rounding) | 2,405.67 / 2,427.28 / 2,392.98 | 2,405.63 / 2,427.25 / 2,392.95 |
| NDX 52-week high / low (rounding) | 22,090.04 / 16,769.28 | 22,089.37 / 16,769.19 |
| RUT 52-week high / low (rounding) | 2,588.05 / 2,165.38 | 2,588.09 / 2,165.36 |
| Strip at 4:40 PM (`strip(0, 1000)`) | SPY +2.52%, QQQ +2.75%, IWM +1.38% | SPY +1.12%, QQQ +1.46%, IWM +0.88% |
| Strip at 10:00 AM (`strip(0, 600)`) | SPX 6,828.48 +0.92%, NDX 21,620.51 +1.53%, RUT 2,401.28 +0.50% | SPX 6,139.15 +0.92%, NDX 21,620.60 +1.54%, RUT 2,401.24 +0.50% |
| Scanner "Most active" | SPY 5th | SPY 7th (its volume is lower), NIO and F move up |
| Scanner "Hot by volume" | IWM 5th | IWM drops out; NVDA, INTC, RIVN, F move up one place |
| Scanner "Gap up at the open" | QQQ 7th (opened +1.81%) | QQQ 8th (opened +1.48%), PLTR 7th |
| Articles h1 to h16 | SPX levels near 6,800; SPY/QQQ/IWM percents twice their indexes' | SPX levels near 6,100; the indexes' percents as before; each ETF's percent equal to its index's (for example h5: IWM +1.32% beside RUT +1.32%, was +1.58% beside +1.32%) |
| Replay of today (`accountAt`, `positionsAt` from Thu 8:00 PM) | 0.21 × the price move | the formula at each minute, for example day P&L at 9:30 AM 646.42 → 1,739.60, at 11:40 AM 1,257.55 → 4,155.50 |
| Replay of Thursday after the close (4:00 to 8:00 PM) | Thursday's −972.28 plus 0.21 × the move | Thursday's −972.28 plus the full move, for example 6:20 PM −828.94 → −500.58, 7:59 PM −837.94 → −549.38 |
| SPY, QQQ, IWM, SPX, NDX, RUT bars, sparks, moving averages, volume profiles, volatility history | | 198,188 bar values and 5,000-odd other values: see `tools/kd-diff.js` |

What kd-diff counts over its sweep (9,035 calls, 4.87 million values): 248,869 values changed, 4,622,763 unchanged, 0 changes outside the invariants (the tool's test is lenient: any change in a call that names SPY, QQQ, IWM, SPX, NDX or RUT, any scanner row and any article counts as allowed; the verification compared every other symbol's quote, bars, prints, depth, SY and the other functions directly: no change). By group: bars 198,188; positionsAt 40,093; accountAt 4,867; ma 3,282; spark 773; volumeProfile 428; volHistory 419; dayStats 221; quote 156; prints 104; strip 65; px 58; SCANNERS 57; positionRows 48; hiLo 39; SY 23; article 23; POSITIONS 9; totals 6; account 4; STRIP 2; calendar 2; ACCOUNT 1; dayInfo 1. Unchanged in full: every order, fill, cancelled order, alert, notification, bulletin and headline, `events`, `chain`, `payoff`, `strategyStats`, `templates`, `expiries`, `ticket`, `whatIf`, `parseOrder`, `describeOrder`, `reviewWarnings`, `stress`, `depth`, `news`, `search`, the hours functions, and every stock's quote and bars.

## 6. Consequences to know about
- Past days keep their tiles: every trading day's `dayInfo().pnl` and calendar value is as before (Thu Dec 3 −972.28, Wed Dec 2 +682.67, Tue Dec 1 +2,443.61; the last 60 days checked). Their curves inside the day move a little where SPY or QQQ moved: up to 2.57 on Thursday before the close, 2.63 on Wednesday, 51.21 on Tuesday and 320.99 on Monday (the SPY and QQQ lines start from their fills on those days), under 0.60 on older days (cent rounding). Each curve still ends on its stored value.
- The replay now moves about five times as much from minute to minute, because it is the real move of about 480,000 of stock. The kit's test "net liquidation moves smoothly" (largest one-minute step under 260) fails: the largest step is now 607.60 at 12:10 PM.
- SPY and QQQ now dip to their fill prices on the mornings they were bought: SPY opens 580.33 on Monday and trades down to 571.30 at 9:45 AM (−1.6%); QQQ trades down to 498.00 at 11:02 AM on Tuesday from an open of 506.12 (−1.6%). SPX and NDX show the same dips. The old data had smaller dips at those minutes (−0.2% and −0.4%).
- The ETFs' volume today is lower, because the kit ties a day's volume to the size of its move.
- Before the open the index ETFs are still higher than the previous close (7:10 AM: SPY +0.59%, QQQ +1.34%), so the pre-market headlines h9 and h10 still hold. RUT is up more than 1% at 11:05 AM (+1.32%, as before), as h5 says. Thursday is still "slightly lower" (SPY −0.48%, QQQ −0.50%, IWM +0.17%).

## 7. Checks run
- `node tools/kd-check.js kit/v11/keel-data.js`: 18 FAILED of 80 checks (all eight day P&L rows, the option's missing previous close, "computed, not stored", ticks, replay, the three ETF percents, SPX's ratio).
- `node tools/kd-check.js kit/v11/keel-data.fixed.js`: all passed (85 checks; the three added by the verification check that today's path of SPX, NDX and RUT is as before).
- `node tools/kd-diff.js kit/v11/keel-data.js kit/v11/keel-data.fixed.js`: as in section 5; every changed line carries the invariant that allows it, none is UNEXPECTED. It takes about 30 seconds. `--summary`, `--max N` and `--only TAG` shorten it.
- The kit's own tests, run against the copy from a scratch folder (the test files were not edited): `t_ui.js` and `t_chart.js` pass with both files. `t_data.js` passes with the present file and fails 24 of 39,410 checks with the copy, all of them pins of the old figures (list in section 8, step 4).
- Not checked: no board was built and nothing was looked at on screen (boards may not be built into `project/` in this task).

## 8. Steps for the lead to switch
1. Back up: `cp kit/v11/keel-data.js kit/v11/keel-data.before-kdfix.js`.
2. Switch: `cp kit/v11/keel-data.fixed.js kit/v11/keel-data.js`, then delete `kit/v11/keel-data.fixed.js` (or keep it until the boards are checked).
3. Check: `node tools/kd-check.js kit/v11/keel-data.js` must print "all passed".
4. Update the kit's test `kit/v11/t_data.js` (it pins the old figures): ACCOUNT.dayPnl 1809.9 → 5640.2; the seven position day P&L values and the put's array (18.89 → −20); SPX last 6842.1 → 6151.4; SY chg SPY 2.52 → 1.12, QQQ 2.75 → 1.46, IWM 1.38 → 0.88; dayInfo(0) and the calendar cell 1809.9 → 5640.2; "dayInfo hands out fresh results" 1809.9 → 5640.2; the Semis subset day P&L 750.49 + 362.99 → 3295 + 1623; the smooth-net-liquidation limit 260 (now 607.60 is the largest step); "after 8:00 PM the day P&L counts the new day only" (it asks for less than 400 at Thu 8:10 PM; it is now 421.50, the real after-hours move of the carried positions); and regenerate `kit/v11/_work/v10-fingerprint.json` (SPY, QQQ and IWM bars, totals, account, positions).
5. Update the texts that quote the old figures: `kit/v11/DATA-KIT.md` (line 40 "day P&L +1,809.90", line 48 "SPX 6,842.10", line 49 "SPY 613.30 +2.52 · QQQ 535.33 +2.75 … IWM 236.20 +1.38", line 116 "SPX +1.12% against SPY +2.52%"), `r13/PANEL.md` (line 232 "ends the trade date at −837.94 (7:59 PM)", now −549.38; line 301 the put's "day P&L +18.89", now −20.00; line 327 the SPX row "6,842.10 · ▲ +75.78 … Previous close 6,766.32"; line 335 the note on NVDA's day P&L, now +3,295.00; line 251 uses "+750.49" only as a format example), and `src/G-Kit.src.html` line 604 ("today +1,809.90") and line 341 (sample numbers +750.49 / −304.72). `kit/keel-data.js` (the v1.0 kit) keeps the old constants; it was not part of this task.
6. Rebuild every board built on kit/v11 that embeds the data (`/* @@KIT-JS@@ */`): at least Q-Peek, Q-P-Position, Q-P-Position-a, Q-P-Position-b, Q-P-Position-c, Q-P-Proof and Q-P-Proof2 with `node tools/kbuild.js <Board> --kit kit/v11`; the G-, ZZ- boards too if they are built from kit/v11. Then look at each, run the copy of `docs/CANVAS.md` section 7, and update to the canvas.
7. Boards that print the account's day P&L, the day percent, a position's day P&L, SPX, SPY, QQQ or IWM will show the new figures; layouts sized for "+1,809.90" now hold "+5,640.20" (same width).

## 9. Verification (2026-12-21, a second assistant)
Checked from the outside with its own scripts (`tmp/kdv/v1.js` to `v7.js`), then with the two tools, then on screen (scratch kit `tmp/kit-v11-fixed`, boards ZZ-KD-Peek and ZZ-KD-Panel). One repair: today's opens of SPY, QQQ and IWM (section 4, item 3), because the first version changed today's path of NDX and RUT (open, high, low, the 10:00 AM strip, the articles' index figures) although I7 leaves them as they are. Points that stay and that the lead should know:
- Net liquidation steps by 9.00 at Thursday 8:00 PM in the replay (the only step that is not a price move). It is the 50 NVDA bought at 4:50 PM for 178.21, below the 178.39 close: Thursday's after-hours counts them from their fill, today counts all 500 carried shares from the close, and Thursday's tile stays −972.28. Removing it would lower every earlier net liquidation by a further 9.00; IB's reset time is untested (`docs/IB-INTERFACES.md` section 5). Left as it is.
- Past days' replays (`positionsAt`, `accountAt` on Thursday and earlier) still use the old model: each position 0.21 × its price move, the rest spread so that the day ends on its stored tile. Example: Thu 4:00 PM NVDA −276.60, where 450 × (178.39 − 180.60) = −994.50. The brief's I4 (past tiles keep their values) does not allow the formula there without new stored past closes for every position.
- Monday's SPY and Tuesday's QQQ dip 1.6% to their fill prices (section 6); the intraday curves of those days move with them (up to 320.99 on Monday).

