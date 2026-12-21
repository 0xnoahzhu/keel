# Sentence
An order is one plain sentence whose words are its controls.

## Organizing idea
An order is written, not filled in: "Buy 100 shares of NVDA at 184.00 limit, good for the day, in Regular hours; stop 176.50, target 199.00." Each value is a token, a control in the text. Cmd-K, the composer, order rows, chart lines and the review sheet all use this one sentence. Borrowed: Mail's tokens, spelling underlines.

## Why it is new
Closest: "Ledger", "Command-first", "Modal": a command line whose text turns into a ticket. Here the sentence IS the ticket, stays structured after typing, and is an order's one wording everywhere. Harbor keeps a form in an inspector, Pencil edits cells and lists diffs, Start puts a field in the toolbar centre. Sentence has no inspector; its toolbar centre is just the verbs.

## Shell (1440 x 876; y from the window top)
- Sidebar x 0-240, full height, glass; window controls and toggle on it. Rows: Portfolio, Trade, Charts (Cmd-1/2/3), Notifications (Shift-Cmd-N). Sections: Working (a short sentence per order), Drafts, Lists (All, Held, My grid, Macro, Semis, Index ETFs), IB Scanners (Top % gainers, Most active, Hot by volume). Lists: double-click renames, right-click Rename / Move / Delete. Nothing at its bottom.
- Toolbar y 0-52, no bar. Leading bare text: page title, "U...4821 PAPER . Pre-market, trade date Tue 15 Dec". Centre x 760-920: two plain glass text buttons Buy and Sell, fixed space between. Trailing: [bell], search "Search or write an order" (Cmd-K) x 1160-1424.
- Market strip y 52-80 on every page: SPX NDX RUT VIX US10Y (SPY QQQ IWM outside regular hours).
- Composer: opaque row inserted at y 80, pushing the page down (200 ms). 124 px: sentence 44 (17 px type), effect line 24, clause line 24 with Discard, Save Draft, Review... (accent, Cmd-Return); up to 196 with legs.
- Portfolio (launch): tiles y 92-176 (hero Net liquidation 300 px, five more), small figures y 180-200; tab view y 212 Positions | Orders | Filled | Cancelled, Stocks/Options, Columns...; table from y 244, rows 28. A position's working orders read as a 20 px sentence line under it; Orders has one Order column of sentences.
- Trade: watchlist x 240-500 (opaque, the sidebar's selected list, Shift-Cmd-W hides). Chart column x 500-1440: quote header 44, chart to y 600, timeline 600-656 (28 collapsed, Shift-Cmd-R), tab view 656-876 Position | Depth and Tape | News | Facts | History. The composer shrinks the tab view first; the chart keeps 320 px.
- Charts: interval / Sync row y 80-112, grid below; set = sidebar list.
- Option chain (Options, row action, Cmd-K): temporary sidebar row "NVDA Options"; header 56, expiry chips 36, chain x 240-1000, payoff pane x 1000-1440; clicked legs go into the composer.
- Notifications page: scope bar Needs Action | All | Unread; list x 240-700, reader x 700-1440. Bell popover: Notifications | Alerts. Settings, Lock (Cmd-L) in the Keel menu.

## Menu bar additions
- View: Show Composer (Cmd-J); Hide Watchlist; Collapse Timeline; Order Wording > Short / Full; Show Order Lines.
- Trade: Buy... (B), Sell... (S), Protect Position... (P), Close Position...; Add Clause > Stop, Target, Trailing Stop, Condition, IB Algo; Remove Clause (Cmd-Delete); Review Order... (Cmd-Return); Save as Draft (Cmd-S); Modify Order...; Cancel Order...; Copy as Sentence.

## Glass map
- Glass: sidebar, toolbar groups, token popovers and menus, Cmd-K suggestions, bell popover, alerts.
- Opaque: strip, composer, tiles, tables, watchlist, chart, timeline, tab views, chain, payoff, review sheet.
- Beneath glass only while scrolling (uniform hard backing); the open composer pins below the toolbar so the sentence stays in view. No floating cluster.

## Signature interactions
1. Tokens are controls. Problem: a form spreads one decision over a dozen fields. Grammar: [Buy|Sell] [qty] of [symbol] at [price] [type], [time in force], in [hours]; clauses. Number tokens open a popover: field, stepper (Shift x10), words bid / ask / mid / last / +0.5%; quantity has a unit pop-up shares / dollars / risk that converts ("$5,000 = 27 shares"). Type and time in force are pop-ups; symbol opens search. Keys: Tab or Left / Right walk tokens, typing replaces, Up / Down step, Opt-Down opens choices, Return commits, Esc backs out one level.
2. Clauses join and leave. Problem: brackets and conditions hide under "advanced". The clause line offers ghost words: add stop . target . trailing . condition . IB algo (or type "; stop 176.5"). They read "stop 176.50, target 199.00 (one cancels the other)", "trailing 2% below the high" (replaces the stop, says so), "only if SPY is below 600.00 (held at IB)", "worked by IB Adaptive, Normal". Xmark or Cmd-Delete removes; Cmd-Z restores.
3. Errors underline the word. Problem: a reject arrives far from its cause. Red dotted underline blocks, grey warns, like spelling; a note points at the token: "A sell stop must sit below the last price 184.35." + Fix; Review... is unavailable with the reason. IB rejects return to the same token, quoted, with Fix and Send Again.
4. Lines are the sentence's prices. Problem: chart and ticket drift apart. Each price token draws a line labelled with its words ("stop 176.50"); hovering one lights the other. Dragging a line's grip rewrites the token; nothing is sent. Dragging a working line opens modify mode.
5. One wording everywhere. Problem: one order reads five ways. Cmd-K shows the parse as the sentence; Return opens the composer at the first unresolved token. Rows, Working, notifications, the review headline and History (past tense) use it. Copy as Sentence gives plain text; pasting text parses it back.
6. Modify by rewriting. Double-click an order's sentence anywhere (or Return). "Modify: Sell 600 NVDA at [172.00] stop, [good till cancelled], in Regular hours": fixed parts are plain text ("Trading hours cannot be changed on a working order. Cancel and re-enter it."); changes read "176.50 (was 172.00)". Cancel Order... asks Cancel Order / Keep Order, no default.
7. Options as sentences with legs. "Buy 2 NVDA [Jan 16 '27] [200] [calls] at [6.40] limit, good for the day, in Regular hours only." Chain clicks write legs: "Sell 1 NVDA Jan 16 iron condor for a net credit of [2.15] limit:" then indented "buy 170 put", "sell 175 put"..., each editable, xmark to drop.

## Trading hours
- Token: "in Regular hours" / "in Extended hours" / "in Early + Day" / "in Early only". Its popover: four rows, each with IBKR caption, next window from contract hours ("Sun 21:00 - Mon 20:00 ET") and a 20:00-to-20:00 coverage bar (240 x 8, Early / Pre-market / Regular / After market to scale, covered filled, now mark).
- The effect line ends with the chosen bar (160 px) and "Working now until 20:00 ET" or "Starts 09:30 ET Mon".
- Inert rows stay visible, dimmed, with their reason ("The Early session takes limit orders only."). A type change that invalidates it resets the token to Regular hours with a note. Market, stop, trailing, on-open/close, algo: plain "in Regular hours", reason on hover. Options: plain "in Regular hours only (09:30 - 16:00 ET)". Extended hours with a stop clause: grey underline "Outside 09:30 - 16:00 the position has no working stop", Fix: Use Stop Limit. Early rows with a bracket: inert.
- Quote session: quote header and toolbar subtitle "Pre-market, trade date Tue 15 Dec, regular opens in 11 h 20 min"; watchlist tags Pre / After / Early ("No Early quotes, last 20:00"); chart bands; day line at 20:00.

## The three critical moments
(a) Launch: under NVDA "Sell 600 at 172.00 stop, GTC, Regular hours . 6.7% below". Double-click it: modify mode on 172.00; type 176.5, Return; effect "Risk to stop 4,710.00 (was 7,410.00)"; Cmd-Return; the sheet repeats the sentence; Return once Confirm arms. Close: row hover Close; "Sell 600 NVDA at 184.33 limit (bid), good for the day" with a grey underline "cancels the stop 172.00 x600", ticked in review.
(b) Planned trade. Cmd-K "buy amzn risk 500 @ 217.63 stp 212 tgt 228"; Return: Trade AMZN, composer "Buy [88 shares] (risking $500) of AMZN at [217.63] limit, good for the day, in Regular hours; stop [212.00], target [228.00] (one cancels the other)"; effect line 7.7% of net liq, 1.8 R, IB preview. Choose Extended hours; stop underlines; Fix gives "stop 212.00 limit 211.50". Cmd-Return, tick, Return; the composer folds up, lines turn solid, Working shows Sending, then Working.
(c) 10:30 or last Tuesday. Click 10:30 on the timeline or Cmd-K "10:30" / "last tue"; Opt-Left or the calendar for days. Buy / Sell dim ("Replaying Tue 8 Dec: writing orders is off. Back to Today"). History: past-tense sentences of that trade date, times clickable. Fills: 7 days "from IB", then "IB statement"; cancels "recorded by Keel".

## IB-backed data and where it lives
- Trade tab view: Depth and Tape (`reqMktDepth`, `reqTickByTickData`; a level writes the focused price token), Facts (ticks 165 / 456 / 236, IV vs HV, shortable, fee, hours), News (`reqHistoricalNews`, pins on the timeline).
- Composer: `whatIf` preview after a pause; clauses map to TRAIL, `parentId` + `ocaGroup`, `tif` / `goodTillDate`, Adaptive, `Order.conditions` (+ `conditionsIgnoreRth` / `conditionsIncludeEarly`); hours to `outsideRth`, `includeEarly`, EARLY. Order states from `orderStatus`, error 201 quoted.
- Sidebar scanners; Volume at price (IB), VWAP, earnings (est.) / ex-dividend chips; margin outlook on Excess liquidity; data budget in Settings; Frozen / Delayed marks; bulletins in the bell.

## Lock screen
- Body: deep petrol teal, soft mint light behind the clock, faint grain, one full-width hairline rule at the clock's baseline: a line waiting for words.
- Clock: two-digit hours, SF Pro Display Semibold 168 px, tabular; colon centred at x 720, y 438, sitting on the rule.
- At y 560 a 240 px rule holds one glass capsule "Unlock with Touch ID" and a plain "Use PIN"; PIN turns the rule into six token underlines filled by dots; a wrong PIN underlines them red dotted with "That PIN is not right." until the next key.
- No status of any kind. Unlock: the rules rise to the top edge and the app slides down into place, like a composer folding away (240 ms; a fade under Reduce Motion), on the previous page.

## Friendliness
What will be sent is readable before review; errors sit on their word with a one-click fix; every token works by click, keys or typing; drafts survive in the sidebar; any order is changed where it is read.

## Apple patterns (rule sections)
Edge-to-edge sidebar (4); bare status, text buttons in own glass, search trailing (3); token popovers, one at a time (8); content row for the repeated task, sheet for review (5, 9); errors beside the cause, undo, Cancel Order / Keep Order (9, 15); drag with a twin (15); no toasts (9).

## Wireframes
Main: Portfolio at launch.
```
+-----------+-------------------------------------------------------------------------+
| ooo [=]   | Portfolio U..4821 PAPER . Regular  ( Buy ) ( Sell )  (bell) (Search...) |
| Portfolio | SPX 6,842.10 +1.12%  NDX 21,604.55 +1.46%  RUT  VIX  US10Y        Edit |
| Trade     | [Net liquidation 248,840.30] [Day +1,809] [Unreal] [Excess ==.] [BP]    |
| Charts    | [Positions 8 | Orders 4 | Filled | Cancelled]   Stocks | Options Columns |
| Notif.  3 |  NVDA   600   184.35   +3,560.40   +4,890.00   110,610.00             |
| WORKING   |    Sell 600 at 172.00 stop, GTC, Regular hours . 6.7% below             |
| NVDA stop |  META    40   602.78      +88.40     +591.20    24,111.20             |
| DRAFTS    |    Buy 20 at 596.00 limit, Day, Extended hours . 1.1% away              |
| LISTS     |  AAPL   300   221.26   -1,410.00   +2,028.00    66,378.00             |
+-----------+-------------------------------------------------------------------------+
```
Other: Trade with the composer open.
```
+-----------+-------------------------------------------------------------------------+
| ooo [=]   | Trade U..4821 PAPER . Pre-market   ( Buy ) ( Sell )  (bell) (Search...) |
| Portfolio | SPY 612.40 +0.2%  QQQ 534.90 +0.4%  IWM  VIX  US10Y               Edit |
| Trade   > | Buy [88 shares] (risking $500) of [AMZN] at [217.63] [limit], [good for |
| Charts    | the day], in [Extended hours]; stop [212.00 limit 211.50], target [228] |
| WORKING   | 7.7% of net liq . 1.8 R . IB preview +4,412 . 1.00-1.35  [#.##=.]  now  |
| NVDA stop | add: condition . IB algo                 [Discard] [Save] [Review...]   |
| LISTS     | My grid    | AMZN 217.61 +2.1% Pre-market   1m 5m 1h 1D   Options      |
| My grid   | NVDA 184.35|  - - target 228.00 - - - - - - - - - - - - - - - -       |
| Semis     | AMZN 217.61|  - - limit 217.63 [=] - - - - - - - - - - - - - -       |
| SCANNERS  | AMD  141.12|  - - stop 212.00 limit 211.50 - - - - - - - - - -       |
+-----------+-------------------------------------------------------------------------+
```

## Risks
- Long sentences (bracket + condition + algo, four legs) wrap and push the chart to its minimum.
- Tokens in running text are smaller targets than fields; keyboard walking must be flawless.
- Row sentences are wide and scan slower than columns.
- The token editor (popovers, parsing, two-way lines, modify mode) is the board's heaviest part.
- Cmd-K must show its reading ("sell nvda 200" with 600 held), never guess silently.
