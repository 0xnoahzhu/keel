# Chart kit review: findings and open items

KC (kit/keel-chart.js) computes chart geometry and KU (kit/keel-ui.js) provides interaction helpers for the mockup boards. Version 1.0 is in kit/ and the published boards were built with it. A version 1.1 is in kit/v11/ and has not been promoted. The findings come from the saved results of the chart and UI kit job (journal-extracts/chart-ui-kits.journal.json: entry 3 is the KU build report, entry 4 the KC build report, entry 7 the adversarial review of KC). The assistant checked their state on 2026-12-14.

## How the state was checked

- `diff kit/keel-chart.js kit/v11/_work/keel-chart-v10.js`: no difference. kit/ still holds 1.0 (33,892 bytes).
- `diff kit/keel-chart.js kit/v11/keel-chart.js`: 1.1 changes four places only. (1) The session cut list follows docs/HOURS-SPEC.md: no 3:50 AM break, an Early session from 8:00 to 9:00 PM. (2) A bar cut short by a session boundary no longer sets the bar length in `shape` (used by `indexAtTime`). (3) `frame` takes a bar's day from `tradeDay` when the bar has one (separators, major ticks, day labels). (4) The built-in hours table for `dayAxis` has the new sessions. All other functions are byte-identical.
- kit/keel-ui.js and kit/v11/keel-ui.js are byte-identical (`cmp`). Only kit/v11/t_ui.js changed: it passes `hours` instead of `session` to KD.ticket.
- Every repro line of the review was run in node 26 against two pairs: 1.0 KC with 1.0 KD (kit/), and 1.1 KC with 1.1 KD (kit/v11/). The kits were loaded the way kit/t_chart.js loads them (`new Function(src + '; return KC;')`). One extra run used 1.1 KC with 1.0 KD.
- The four test files pass: kit/t_chart.js 42,071 checks, kit/v11/t_chart.js 61,629, kit/t_ui.js 88,532, kit/v11/t_ui.js 89,642. They test none of the defects below.
- The review's screenshots (shots/ZZ-KCA-*.png) are not in the tree any more. They were not looked at. Nothing was rendered for this record.
- The 1.1 job has no saved result. What 1.1 intended to fix is inferred from the diff only.

## KC defects (review entry 7)

Severity is the review's. "Both" means present in 1.0 and 1.1. Evidence is the node output of the review's repro.

| id | sev. | function | what goes wrong | 1.0 | 1.1 |
|---|---|---|---|---|---|
| KC-01 | high | indexAtTime | Weekly list: the current week ends after 3 days, so Thursday and Friday map to no bar | present: `indexAtTime(KD.bars('NVDA','1W'),0,600)` is -1 | present: same, -1 (first weekly bar still a partial week, gap 3) |
| KC-02 | medium | indexAtTime | Half day: the 1:00 PM after-hours 4h bar ends at a fixed 4:00 PM cut, so 4:00 to 5:00 PM is in no bar | present: -1 at day -7 minute 960 | present: -1 at 960 and at 1000 |
| KC-03 | medium | frame (seps, xTicks) | Day boundaries at midnight inside the night; two separators around weekends and holidays | present: 10 seps, two unlabelled extra ones at day -8 and -5 8:00 PM | fixed with the 1.1 data kit: 7 seps, one per trade date at the 8:00 PM (Sunday 6:00 PM) start. With the 1.0 data kit 1.1 still draws the double seps |
| KC-04 | medium | frame | Fixed pads of 16 and 8 px leave a short box no price height | present: 30 px box gives 1 px of price range | present: 1 px |
| KC-05 | medium | profile | Row height is the smallest bin gap; rows of low-priced symbols leave holes | present: INTC rows at y 61.6, 73.7, 85.8, 101.9 with h 11.1 | present: identical numbers |
| KC-06 | medium | mini | Candles mode leaves prevClose out of the range; baseY pinned to the cell edge without a flag | present: baseY 0, y(prevClose) -9.9 | present: identical |
| KC-07 | medium | frame (paths) | No pixel snapping; at step 2 bodies are 1.36 px and merge at 1x | present: step 2, barW 1.36 (numbers only; the picture not checked) | present: identical |
| KC-08 | low | mini | Candles mode drops the oldest bars, line mode does not | present: from 52 vs 0 | present: from 102 vs 0 (the 1.1 data kit has more bars) |
| KC-09 | low | frame (xTicks) | Month labels chosen greedily; cadence uneven | present: Jan 2, Mar 2, May 1, Jul 1, Aug 3, Oct 1, Nov 2 | present: identical |
| KC-10 | low | frame | 0 bars: paths.ma is {} instead of {'20': ''} | present | present |
| KC-11 | low | readout | 999,950 prints 1000.0K, 999,999,999 prints 1000.00M, -5 with ASCII hyphen | present: all three | present |
| KC-12 | low | readout | opts.dp not clamped; -1 throws | present: RangeError | present: RangeError |
| KC-13 | low | readout | A change that rounds to zero keeps its sign in chgPct only | present: '0.00', 0, '−0.08%' | present |
| KC-14 | low | frame / mini | Loose input: ma: 20 and include: 172 throw; volume: 0 keeps the strip; string from/to ignored; close-only bars give hi.y Infinity | present: all five parts reproduced (line y down to -54.1 in a 40 px cell) | present: all five |
| KC-15 | low | lens | Two tracks grow 1.5x, not the factor; with factor 1.3 the widened last cell is larger than the focus | present: [675, 225]; focus 511x336, last 1196x220 | present: identical |
| KC-16 | low | grid | A box smaller than its gaps puts cells outside it | present: rows at y 24 in a 20 px box | present: identical |
| KC-17 | low | depth | One-sided book: spread 0 and mid = best price | present: [0, 184.35] | present |
| KC-18 | low | payoff | Breakeven rule differs at the two edges; empty list gives a 0..1 price scale | present: [1, 0]; x(100) is 30000 in a 300 px box (the review's 40000 is a 400 px box) | present |
| KC-19 | low | levels | Price given as a string is drawn at frame.min with off: null | present: y 484, off null | present: y 484, off null |
| KC-20 | low | cross | Frame with no bars: inside true with i -1 | present | present |
| KC-21 | low | countdown | No half-day close; 1W and 1M count to today's close | present: '10:00', '4h 20m', '6h 00m' | present: identical |
| KC-22 | low | frame | Flat series at or under one cent shows negative prices | present: −0.005 is the first tick | present |

Count: 22 defects. 22 present in 1.0. 21 present in 1.1; only KC-03 is fixed, and only when 1.1 KC is used with the 1.1 data kit. None is fixed in both. Every repro of the review was reproduced; no item is "not reproduced". KC-07 conforms to CHART-KIT-SPEC (0.1 px rounding), so fixing it needs a spec change.

## KC API gaps (review entry 7, apiGaps)

- G1, a bar's day (spec: trade-day offset; KD 1.0: calendar day): fixed in 1.1 with the 1.1 data kit (`tradeDay` on every bar, read by frame). CHART-KIT-SPEC line 17 still describes `day` as the trading-day offset and does not name `tradeDay`; the spec is not updated.
- G2, `opts.dayLabel` exists but is not in the spec; without it labels read 'Today', '3d ago': present in 1.0 and 1.1 (major labels "3d ago ... Today" on a 1h chart in 1.1).
- G3, minStep silently drops the oldest bars; `to` inclusive; no pan or zoom helper: present in 1.0 and 1.1 (1m bars in 900 px: from 374 of 822 in 1.0, 624 of 1072 in 1.1).
- G4, last.up changes meaning with and without prevClose: present in 1.0 and 1.1 (NVDA 5m: false without, true with prevClose).
- G5, line mode hi and lo use highs and lows, not closes: present in 1.0 and 1.1 (TSLA 1h mini: hi 356.5 at y 5.9, highest close 351.31 at y 22.3).
- G6, no half-day or holiday input for countdown, indexAtTime and default dayAxis: present in 1.0 and 1.1 (see KC-02, KC-21). dayAxis accepts KD.HOURS of either version (bands checked in node).
- G7, readout.time has no date and no session: present in 1.0 and 1.1 ('12:00 AM' on a 1h list).
- G8, no volume scale function; volFrac silently capped at 0.6: present in 1.0 and 1.1 (volFrac 0.9 gives 0.6).
- G9, axis tags collide with tick labels; no help in the kit: not checked (needs a render). Code for yTicks is unchanged in 1.1.
- G10, time axis: no year on daily and weekly labels, current month drops near the right edge: present in 1.0 and 1.1 (default 1D chart ends with 'Oct 1', 'Nov 2'; no 'Dec').
- G11, KC.spread bounds form and return shape not in the spec: present in 1.0 and 1.1 (code unchanged; returns plain numbers).
- G12, undocumented extra fields (baseY, dp, inVol, payoff.at, profile row fields, focus, align, mini from/to/n): present in 1.0 and 1.1 (code unchanged; spec unchanged).
- G13, profile: no side, no row gap, maxW not limited to the plot: present in 1.0 and 1.1 (maxW 5000 gives a 5000 px row).
- G14, no pixel snapping option: present in 1.0 and 1.1 (see KC-07).
- G15, numbers as strings ignored silently: present in 1.0 and 1.1 (KC.fmt('184') is '—', KC.snap('184.123') returns the string, levels see KC-19).
- G16, the builders' guide kit/CHART-KIT.md does not exist: present in 1.0 and 1.1 (no CHART-KIT.md anywhere in the tree).

## Not in the review: the 1.0 hours model

1.0 KC builds in the old sessions: overnight from 8:00 PM, a 3:50 to 4:00 AM break, no Early session. docs/HOURS-SPEC.md (owner, 2026-12-13) replaced that model. 1.1 KC follows HOURS-SPEC. So every 1.0 board that shows session bands, a countdown near 3:50 AM or bars between 8:00 and 9:00 PM shows the old model. This comes from the diff and the spec text, not from a render.

## KU weaknesses (build report, entry 3)

KU was never adversarially reviewed in a saved result (see below), so these are the builder's own notes. kit/keel-ui.js is byte-identical in 1.0 and 1.1, so every item has the same state in both.

- U1, no wheel-step helper; a React onWheel with preventDefault does not stop scrolling: present in both (no 'wheel' in the file, by grep). The working recipe is said to be in src/ZZ-KU.src.html; not read.
- U2, ticker has no stop callback, so a 'live' label stays stale: present in both (ticker returns only poke, stop, running; checked in node).
- U3, drag does not detect a lost release through buttons === 0: present in both (no 'buttons' in the file).
- U4, drag uses no pointer capture: present in both (no setPointerCapture in the file).
- U5, mixed event families: outer drag gets end() with no start(): not checked (needs a browser).
- U6, a window capture listener registered before the drag still sees its Esc: not checked (needs a browser).
- U7, Mac keys only simulated; symbol names assume a US layout: not checked (needs a physical keyboard).
- U8, pt assumes an unrotated, uniformly scaled root without a border: not checked (needs a browser).
- U9, place never tries the perpendicular sides and has no maximum size: present in both (a 2000 x 1200 popover is pinned at 8, 8).
- U10, parsing judgement calls ('1,00' is 1, 'mid' of a one-tick spread rounds up, typing() true for a checkbox): present in both ('1,00' gives 1, mid of 184.35/184.36 gives 184.36, checkbox gives true).
- U11, 15 bytes of size headroom under 14,000: present in both (13,985 bytes).
- U12 to U14 (check counts mostly from matrix loops; the real-runtime proof is kshot step files outside the project; ZZ-KU is a throwaway board with 4 overlapping-text items): notes about the test setup, not defects. Not checked.

Selected KU build deviations a board builder must know (entry 3): a click inside KU.drag is `!moved && !cancelled`, not `!moved`; drag consumes the Esc that cancels it; KU.box (not in the spec) must be used for menu anchors because getBoundingClientRect is wrong when the canvas is scaled; the kit uses ES2020 syntax, unlike KC and KD.

## KC build report weak points not covered by the review (entry 4)

- Few bars spread over the whole width (no maximum step): not checked; the code that sets the step is the same in 1.0 and 1.1.
- Label widths estimated at 6.6 px per character; long dayLabel strings nearly touch: not checked (needs a render).
- KC has 108 bytes of headroom under 34,000 in 1.0. 1.1 is 34,185 bytes, over 34,000 and under 34,816 (34 x 1024). Which limit applies is not settled in the saved results.
- The throwaway boards src/ZZ-KC.src.html, src/ZZ-KCA.src.html, src/ZZ-KU.src.html and src/ZZ-KUA.src.html are still in the tree.

## Not reviewed

- KU: the job started an attack on KU (entry 6, "attack:KU") but saved no result. kit/_work/attack_ku.js and src/ZZ-KUA.src.html exist; they were not run or read for this record.
- The "finish" step of the chart and UI job (entry 8: kits, demo, guide) saved no result. The guide kit/CHART-KIT.md does not exist.
- KD, the data kit: journal-extracts/data-kit.journal.json holds only "launched" and five "started" entries (two builds, test:invariants, test:usage-demo, fix-kit). No step saved a result and no adversarial review was started. The KC review used KD 1.0 as input and re-ran its repros against it, which is not a review of KD.
- KC 1.1, KD 1.1 and the 1.1 changes to KC: no saved review. Their only checks are the 1.1 test files.
- Any other kit in kit/ (for example kit/keel-glass.js): not covered by these two journals.

## What a board builder should do meanwhile

These lines assume 1.0, which the boards use. Each line is for a defect that is live in 1.0; all but KC-03 are also live in 1.1.

- KC-01: do not share a crosshair onto a weekly chart through KC.indexAtTime; for 1W lists find the bar with the largest bar.day not after the target day.
- KC-02, KC-21, G6: do not show the Nov 27 half day with 4h bars or a countdown; on half days print the close from KD.dayInfo(day).closeMinute.
- KC-03: on extended-hours multi-day charts in 1.0, hide seps with an empty label, or show regular hours only (ext: false).
- KC-04: for a frame under about 80 px high pass padTop and padBottom of 2 to 4, or use KC.mini.
- KC-05: do not draw a volume profile for low-priced symbols (INTC and similar); NVDA-priced symbols are even.
- KC-06: in candle minis pass mode 'line' when the previous-close line matters, or do not draw the line when baseY equals the box edge.
- KC-07, G14: keep minStep at 3 or more for dense candle charts and check the 1x shot.
- KC-08, G3: read frame.from or mini.from before labelling a time range; do not assume all bars are drawn.
- KC-09: accept uneven month labels, or label months from the board.
- KC-10: guard `paths.ma[p] || ''` when the list can be empty.
- KC-11: format volumes near 1,000,000 and 1,000,000,000 on the board, or avoid those values in mock data.
- KC-12: pass dp only between 0 and 100 to KC.readout.
- KC-13: colour by chg and print chgPct only when chg is not '0.00'.
- KC-14, G15: pass ma and include as arrays, volume: false to turn the strip off, numeric from/to, and bars with o, h, l and c.
- KC-15: do not rely on the lens factor with two tracks or below 1.9.
- KC-16: do not call KC.grid with a box smaller than its gaps.
- KC-17: print no spread or mid when one side of the book is empty.
- KC-18: do not show breakevens of a payoff that is flat at zero at an edge.
- KC-19: pass level prices as numbers.
- KC-20: check `c.i >= 0` as well as `c.inside` before reading bars[c.i].
- KC-22: no action; no mock symbol is priced at one cent.
- G2: pass dayLabel: KD.fmt.dayShort on every multi-day intraday chart.
- G4: always pass prevClose when last.up colours the last-price tag.
- G5: in line mode do not draw hi and lo markers on the line.
- Hours: until 1.1 is promoted, do not show session bands or overnight bars from 1.0 as the current hours; HOURS-SPEC governs.
- KU: use KU.box for anchors, read a click as `!moved && !cancelled`, wire wheel stepping with a native listener ({passive: false}), and keep popovers smaller than the board.
