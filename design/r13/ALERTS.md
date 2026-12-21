# Alerts in Keel: the one design (judge's decision, 2026-12-21)

The owner asked, looking at the prototype `Q-Peek` (2026-12-21): 06:54 "Could the way an alert is added be improved? And the setting for how many times an alert sounds: see how to design that, design it well"; about 07:02 "What I meant by sounding several times: it sounds once when the condition is met, and then whether it goes on sounding when it triggers again later. Not that it sounds several times right away", "See how this can be designed to suit people better", "And which alert conditions there could be, have a look".

This file chooses one design from three proposals (`r13/alerts/proposal-quick.md` "One gesture", `proposal-clear.md` "Clear", `proposal-options.md` "Options and risk"). Base: "One gesture". Grafts from the other two are named in section 10. Evidence: the three proposals; the reader's report of today's prototype (`r13/alerts/now.json`, shots `al-now-*`); the catalogue `r13/ALERT-CONDITIONS.md`; `docs/DECISIONS.md`, `docs/HISTORY.md`, `design/docs/FEATURE-SPEC.md`, `HOURS-SPEC.md`, `LIQUID-GLASS-RULES.md`, `IB-INTERFACES.md`; the mock data `kit/v11/keel-data.js` (figures below were looked up there); the menu definitions in `kit/keel-glass.js` and the stable prototype copy `tmp/peek-before-lock1/peek` (read, not run). Nothing was drawn, run or heard for this file. Tape was not read: what Tape does is the catalogue's claim.

## 1. Principles
1. One sound each time an alert sounds, never a burst. What the person chooses is what happens after it has sounded.
2. An alert sounds when its condition becomes true, not while it stays true. "Again" always means: it clearly went back, then happened again.
3. The common alert, a price level, is made where the price is, in one gesture. Everything else is one sheet that reads as one sentence.
4. Nobody has to predict at creation: the rule comes from Settings, and the moment it sounds offers the next decision as two buttons.
5. Every alert says in one line what it is doing now and what must happen before it can sound again. Limits (Keel closed, no data, no line, outside its hours) are said in that line.

## 2. Adding

### 2.1 Entry points
| Where | Gesture | Result |
|---|---|---|
| Any chart plot: Trade chart, preview-panel chart, Charts cell | Right-click: first item **Alert at 185.00** (the price under the pointer, snapped to the tick) | Added at once; the side comes from the last price. The line and its tag "Alert 185.00" appear. The chart's note row: "Alert added: NVDA above 185.00. Turns itself off after it sounds. Undo · Edit…". No popover. Replaces "Add Alert 3% Above". |
| Same | ⌥-click on the plot | The same, without the menu (an accelerator; `chart.js` of the prototype uses no Option-click today). |
| An alert line's tag | Click / double-click / drag / right-click | Click: the alert card (2.5). Double-click: the editor sheet. Drag: moves it with Undo, as today. Right-click: the alert menu (6.3). Today click and right-click do nothing. |
| Watchlist row | Right-click > **Add Alert…** | The quick popover (2.2), anchored to the row. Replaces "Set Alert at +3%". No hover button (#90). |
| Position row (Portfolio) | Right-click > **Add Alert…** | The quick popover for the holding: a stock gives its symbol with the Avg cost chip; an option position gives the contract's version. |
| Option chain row (new right-click menu: Quick Look, Add Alert…) | Right-click > **Add Alert…** | The quick popover, option version. |
| Preview panel | **Alert…** (symbol: among the commands; position: under More, as today) | The quick popover, anchored to the button. No single-key cap: A is Add Symbol on Charts (FEATURE-SPEC 5). |
| Search field ⌘K | `alert nvda 185`, `nvda > 185`, `nvda < 180`, `alert nvda +5%` | First result "Alert: NVDA above 185.00"; Return adds it with the default rule; the note row with Undo appears under the field. `nvda` alone also offers "Add Alert…". |
| Trade menu | **Add Alert…** ⌥⌘A (replaces "Add Price Alert…"; ⌥⌘A is free in the kit's menus, checked by search) | The quick popover on the current chart's last-price tag; with no chart in view, the editor sheet with the subject focused. |
| Bell > Alerts tab | "+" at the foot of the list | The bell closes; the editor sheet opens on the window (never a popover from a popover). |
| A sounded alert | **Move Level…** (notification entry, alert row) | The quick popover with the next level filled in (3.6). |

### 2.2 The quick popover (the only form most alerts need)
```
 ┌──────────────────────────────────────────────────────────┐
 │ NVDA   184.35   +3.34%                          Regular  │
 │ Alert at [ 191.00 ]   3.6% above the market              │
 │ [Day high 185.83] [Day low 180.33] [Prev close 178.39]   │
 │ [Avg cost 176.20] [Stop 172.00] [−5%] [−2%] [+2%] [+5%]  │
 │ After it sounds: [Turn Itself Off ▾]                      │
 │ More…                                       [Add Alert]  │
 └──────────────────────────────────────────────────────────┘
```
- Title: symbol, last, day change, session name (from `KD.sessionInfo`).
- The field opens with its text selected, so typing replaces it (fixes the caret bug of `al-now-15`). Prefill: 3 % from the last price (the approved default, FEATURE-SPEC 3) rounded to a round step (1.00 above $50, 0.50 from $10 to $50, 0.05 below $10). If that level already has an alert on the same side, one step further: NVDA 184.35 × 1.03 = 189.88, rounded 190.00, which has an alert, so 191.00.
- No above/below control. The side is read back live: "3.6% above the market" / "2.2% below the market" (today's distance words).
- Chips are real levels: day high, day low, previous close, the average cost when held, a working stop when there is one, −5 −2 +2 +5 % (Tape's presets). A click fills the field; Return adds.
- The rule line shows the Settings default; it is a small pop-up with the three choices of 3.2. It is the only trace of repeats here.
- Only when the alert adds a line: "Uses 1 more market data line (64 of 100)."
- Same symbol, same side, within 0.5 % of an existing alert: "NVDA already has an alert above 190.00." with **Replace It**; Add Alert then adds a second one.
- Option version (contract row, option position): title "TSLA Dec 18 340 Put   mid 8.95"; "Alert at [8.95] by [Mid ▾]" (Mid, Bid, Ask, Last, IB Mark; Mid by default because an option's last can be hours old); chips "Bid 8.86", "Ask 9.04", "TSLA at strike 340.00" and, when held, "TSLA at breakeven 330.20" and "Double the premium 19.60" (sold at 9.80). The two TSLA chips make a "Stock Near the Strike or Breakeven" alert. Line under it: "Options trade in regular hours only." (HOURS-SPEC 2).
- Keys: Return adds, Esc closes, ↑ ↓ one tick, ⇧↑ ⇧↓ 1 %. **More…** closes the popover and opens the sheet with the same values.
- The first alert ever: macOS asks for notification permission at that moment (LIQUID-GLASS 15).

### 2.3 The editor: a sheet on the main window
```
 New Alert
 When   [NVDA          ▾] [Price               ▾] [ 191.00 ]  by [Last ▾]
        Now 184.35 · 3.6% to go.
        [Day high 185.83] [Day low 180.33] [Prev close 178.39] [Avg cost 176.20] [−5%] [+5%]
 ─────────────────────────────────────────────────────────────────────────────
 After it sounds  [Turn Itself Off ▾]     ●────○────○  (the picture, 3.5)
                  Sounds once, then turns itself off. It stays in your list; Watch Again turns it back on.
 Hours            [Pre-market to After-hours ▾]  4:00 AM to 8:00 PM ET
                  [Early|  Overnight  | Pre-market |  Regular  |After]   (coverage bar, HOURS-SPEC)
 Note             [                                        ]
 ─────────────────────────────────────────────────────────────────────────────
 Sounds when NVDA's last price rises to 191.00, from 4:00 AM to 8:00 PM ET, then turns itself off.
 Uses NVDA's market data line (already open). Keel watches this on this Mac while it is open, not at IBKR.
                                                                [Cancel]  [Add Alert]
```
- Container: a sheet (LIQUID-GLASS 9: opaque card, short scoped task, Cancel before the confirming button). Standard bordered controls, no glass.
- **Subject** pop-up: type a symbol or a contract in search notation ("TSLA 340P Dec18"); the menu lists Recent, Your Positions ("Your NVDA Position", "TSLA Dec 18 340 Put"), and "The Account". The subject decides which conditions exist (2.4).
- **Condition** pop-up (2.4). The tokens after it change with the condition: Price: value and "by Last/Bid/Ask/Mid"; Day Move: [Up ▾ / Down / Either] [3.0] %; Fast Move: [Up ▾] [in 5 Minutes ▾ / 3 Minutes] [1.0] %; Day Volume: [2.0] [× Usual ▾ / Shares]; indicators add a second line "on [5-Minute ▾] bars, [When a Bar Closes ▾ / Live]" and their parameters (as Tape: MA 20; MACD 12 26 9 …).
- **Now line**: the live value and the distance. When the condition is already true: "True now (up 3.34% today). It sounds the next time it happens, after the move falls under 2.70%." It never sounds at once.
- **Chips** change with the condition: price as 2.2; percent 1 2 3 5 10; volume 0.5× 1× 2× usual; size 1,000 5,000 10,000; delta 0.30 0.40 0.50 0.70; cushion 10 15 20 25 %; money from the position size.
- **Hours** (stocks and ETFs, and stock positions): Regular Hours (9:30 AM to 4:00 PM ET) / **Pre-market to After-hours** (default, Tape's default, 4:00 AM to 8:00 PM ET) / All Sessions (from 8:00 PM the evening before, Early and Overnight too) / Choose Sessions… (five checkboxes appear in place: Early, Overnight, Pre-market, Regular, After-hours; at least one stays on). Times are read from contract details; the bar shows today's. Option subjects: one read-only line "Options trade in regular hours only." Account and headline alerts: no Hours row.
- **Note**: one line, 40 characters, shown in the notification.
- **Read-back**: one sentence, updated live; the list, the tag and the notification use its short form (6.2).
- Invalid values are said beside the field ("Must be above 0"); Add Alert stays dimmed with the reason.
- Keys: ⌥⌘A opens; Tab walks the tokens; ↑ ↓ in the value step one tick (⇧ 1 %); Return = Add Alert (Save); Esc and ⌘. = Cancel (asks first only if something was typed).

### 2.4 Picking a condition
One flat menu with section headings, no submenus (LIQUID-GLASS 8: a pop-up button holds no submenus). Only the conditions that fit the subject appear; one that fits but cannot run now is dimmed with its reason as the item's subtitle ("No news providers on this login"). Typing jumps to an item (menu type-select). For a stock or ETF (15 items):
```
 PRICE            Price · Crosses the Previous Close
 MOVE             Day Move · Fast Move
 VOLUME AND BOOK  Day Volume · Turnover · Size at Bid or Ask
 INDICATORS       Moving Average · EMA · MACD · RSI · KDJ · Bollinger Bands
 EVENTS           Trading Halted or Resumed · New Headline
```
An option contract: Price (by Mid); OPTION: Stock Near the Strike or Breakeven, Delta; Move; Day Volume, Size at Bid or Ask; indicators on intraday bars only; Trading Halted or Resumed. A position: POSITION: Position P&L, then its symbol's or contract's list. The account: Account Day P&L, Margin Cushion.

### 2.5 An existing alert
- **The alert card**: click a line's tag, or the alert's row in the inspector. A popover on the tag: the sentence, the state line (6.2), "After it sounds" pop-up with the picture, the Hours line; buttons **Delete Alert** and **Edit…**. It closes on an outside click; changes apply at once.
- **Edit Alert** sheet: the same sheet, title "Edit Alert", button **Save**. Opened by double-click on a line or a list row, Return on a selected row, Edit… anywhere. A changed subject, condition, value or hours starts it fresh: "Starts fresh: the next time it happens, it sounds." A changed rule or note keeps its record.
- A selected line: ↑ ↓ one tick, ⇧↑ ⇧↓ 1 %, Return edits, Delete removes (Undo).

## 3. After it sounds (the owner's question)

### 3.1 The rule
- One sound each time it sounds. There is no "sound N times" and no "ring until I look" (the owner, 07:02).
- It sounds when the condition becomes true. A price that stays above 185.00 is not a new event; a price that dips clearly below and rises again is.
- So "again" means the same thing in all three choices. The choice only limits how often.

### 3.2 The three choices (pop-up "After it sounds")
| Menu item | Hint line (with the alert's real figures) | Its row after it sounded |
|---|---|---|
| **Turn Itself Off** (proposed default) | "Sounds once, then turns itself off. It stays in your list; Watch Again turns it back on." | "Sounded 1:53 PM at 185.02 · off" with **Watch Again** |
| **Once a Trading Day** | "Sounds at most once a trading day. A trading day starts at 8:00 PM ET the evening before." | "Sounded 1:53 PM · can sound again from Mon 4:00 AM ET" |
| **Every Time** | "Sounds each time it comes back: after a dip to 184.90 and a new rise. At most once every 5 minutes." | "Sounded 2 times today · last 2:01 PM · again after a dip to 184.90" |

Read-back endings: "…, then turns itself off." / "…, at most once a trading day." / "…, each time it comes back, at most once every 5 minutes."

**Default**: Turn Itself Off, set in Settings (question 1). Reasons: it is Tape's default for a new alert and today's prototype behaviour, so nothing new to learn; it never pesters; nothing is lost, because the alert stays in the list and comes back with one click.

### 3.3 What "again" needs, by family
The band is never a setting and never shown as a percent; the state line names the real value to wait for. The quiet time is fixed, never a field.
| Family | Clearly went back when | Quiet time | Choices |
|---|---|---|---|
| Price levels (Price by Last, Bid, Ask, Mid; option price; previous close) | back past the level by 0.05 % and at least one tick (Tape's band): 185.00 → "a dip to 184.90" | 5 min (Tape: 60 s; question 5) | all three |
| Day Move | back by 0.2 points or a tenth of the threshold, whichever is larger (Tape's): 3 % → "under 2.70%"; a new trading day starts fresh | 5 min | all three |
| Fast Move (3 or 5 minutes) | the same band | the window (3 or 5 min) | all three |
| Day Volume, Turnover | never within a trading day: they only grow | none | Turn Itself Off, Once a Trading Day; Every Time dimmed: "Volume only grows during a trading day." |
| Size at Bid or Ask | below 80 % of the threshold (Tape's) | 5 min | all three |
| Indicators | the lines cross back, or the level is left by RSI 2 / KDJ 5 points (Tape's); never twice on one bar | 5 min and once a bar | all three |
| Stock Near the Strike or Breakeven | moves away by a quarter of the distance, at least 0.5 points (Keel's choice) | 5 min | all three |
| Delta | back by 0.05 (Keel's choice) | 5 min | all three |
| Position P&L, Account Day P&L | back by 10 % of the threshold (Keel's choice, to be checked) | 5 min | all three |
| Margin Cushion | back by 2 points (Keel's choice) | 15 min: IB sends it about every 3 min | all three |
| Trading Halted / Resumed | trading resumed (for Halted) or halted again (for Resumed) | none | all three |
| New Headline | every headline is new; headlines within one minute make one sound ("NVDA · 3 headlines"); headlines from before the alert are never announced | 1 min | all three |

### 3.4 The trade date
"Once a Trading Day", "Not Again Today", "today" in counts and the "Sounded Today" section all follow the trade date of HOURS-SPEC 1: it starts at 8:00 PM ET the evening before; Monday's starts Sunday 6:00 PM; holidays and half days come from contract details. An alert that sounded Thursday at 7:30 PM can sound again from 8:00 PM. The row names the first moment the alert can really sound, its Hours included: sounded Friday Dec 4 at 1:53 PM, Monday's trade date starts Sunday 6:00 PM, its hours start at Pre-market, so "can sound again from Mon 4:00 AM ET".

### 3.5 The picture
A strip about 220 × 44 under the "After it sounds" pop-up (sheet, alert card, Settings): a price line crossing the dashed level three times with dips between. A filled dot where it sounds, a hollow ring where it does not.
- Turn Itself Off: dot, ring, ring; the level greys after the dot ("off").
- Once a Trading Day: dot, ring, ring, a dashed "8 PM" divider, then a dot on the next day.
- Every Time: dot, ring inside a bracket "5 min", dot.
Hovering a ring gives the reason: "Silent: it turned itself off at the first sound" / "Silent: it already sounded this trading day" / "Silent: within 5 minutes of the last sound" / "Silent: NVDA had not dipped to 184.90". On the alert's own chart line (Trade chart and its preview), today's sounds are dots and today's silent crossings are rings with the same reasons, so "why did it not sound?" has an answer in place.

### 3.6 The moment it sounds: the next decision as buttons
| Rule | Entry (bell, Notifications page) and macOS notification | Buttons |
|---|---|---|
| Turn Itself Off | Title "NVDA Rose Above 185.00"; body "Last 185.02 at 1:53 PM ET. Now off." | **Watch Again**, **Move Level…** |
| Once a Trading Day | body "Last 185.02 at 1:53 PM ET. Can sound again from Mon 4:00 AM ET." | **Turn Off**, **Move Level…** |
| Every Time | body "Last 185.02 at 1:53 PM ET. Sounds again after a dip to 184.90." | **Not Again Today**, **Turn Off** |
- Doing nothing follows the alert's own rule. Clicking the entry opens NVDA's chart with the line selected (FEATURE-SPEC 1).
- **Not Again Today**: quiet until the next trade date, then the rule resumes. Row: "Not again today · from Mon 4:00 AM ET".
- **Move Level…**: the quick popover opens on the line's tag (from a macOS notification Keel comes forward on the chart first), the value selected and prefilled as for a new alert from the current price (185.02 × 1.03 rounded: 191.00). Return moves the alert there and keeps its rule, hours and record. This is how a person follows a move in one step.
- The same buttons sit on the alert's row in the Alerts tab (6.1).

### 3.7 Repeats are one entry
One entry per alert and trade date: "NVDA rose above 185.00 · 2 times · last 2:01 PM". Each repeat still sounds once, moves the entry to the top and marks it unread. The macOS notification of that alert is replaced, not stacked (LIQUID-GLASS 9: never several notifications for one event). On the Notifications page the entry lists the day's sounds with time and price on the alert's chart (that page already draws the price line with the alert line).

### 3.8 Switching on again, and alerts already true
- An alert that turned itself off reads "Sounded 1:53 PM at 185.02 · off", never "Paused". An alert the person turned off reads "Off". Two states, two words.
- **Watch Again** or the switch never sounds at once. If the condition still holds: "On · NVDA is above 185.00 now. Sounds after a dip to 184.90 and a new rise." (today's prototype would fire on the next tick: read in `core.js` by the reader).
- A new alert whose condition is already true says so in its Now line and waits for the next time (3.3). A price alert is never true when made: its side comes from the last price.

## 4. Conditions

### 4.1 First version: 20 menu items, 30 of the catalogue's 62 conditions
All 22 working kinds of Tape (the brief #1 asks for Tape's functions), folded by direction into 14 items, plus 6 new items and Mid as the default price of a contract. Status from the catalogue: **seen** on a real Gateway; **computed** by Keel from available data; **untested** = documented by IB, never seen. An untested item carries no mark in the menu; its card says "IB documents this; Keel has not seen it work yet."
| Group | Menu item | Applies to | Value and presets | IB source | Status | Tape |
|---|---|---|---|---|---|---|
| Price | Price, by Last / Bid / Ask / Mid | stock, ETF, option contract | price; day high, day low, previous close, avg cost, working stop, −5 −2 +2 +5 %; contracts default Mid | ticks 4, 1, 2; mark 37 | seen | 4 kinds |
| Price | Crosses the Previous Close | stock, ETF | none; the token reads "Thu, Dec 3 close 178.39" (after 8:00 PM it is the day's own close) | tick 9 | seen | new |
| Move | Day Move: up, down or either | stock, ETF, option contract | %; 1 2 3 5 10 | ticks 4, 9; generic 318 tick 57 | seen | 2 kinds |
| Move | Fast Move: up or down, in 3 or 5 minutes | stock, ETF, option contract | %; 1 2 3 5 10; "Starts in 2 min" while the window fills | tick 4 sampled each second by Keel | computed | 4 kinds |
| Volume and Book | Day Volume | stock, ETF, option contract | shares or contracts; 0.5× 1× 2× usual | tick 8; tick 21 (generic 165; its units are disputed) | seen | 1 |
| Volume and Book | Turnover | stock, ETF | $ | tick 8 × VWAP (tick 48, generic 233) | untested | 1 |
| Volume and Book | Size at Bid or Ask | stock, ETF, option contract | shares; 1,000 5,000 10,000 | ticks 0, 3 | untested | 2 kinds |
| Indicators | Moving Average, EMA, MACD, RSI, KDJ, Bollinger Bands | stock, ETF; option contract on intraday bars only | signal, parameters, interval 1m to W, when a bar closes or live (Tape's) | reqHistoricalData TRADES plus live quotes | seen | 6 kinds |
| Option | Stock Near the Strike or Breakeven | option contract, option position | within %, or a price; 1 2 3 5 % | underlying tick 4; strike; average cost | computed | new |
| Option | Delta | option contract, option position | beyond; 0.30 0.40 0.50 0.70 | tick 13 model delta (shows "-" until IB computes it) | seen | new |
| Position | Position P&L, Unrealized or Today | position | $ or %; presets from the position's size | reqPnLSingle | seen | new |
| Account | Account Day P&L | the account | $ or % of net liquidation | reqPnL dailyPnL | seen | new |
| Account | Margin Cushion | the account | below %; 10 15 20 25 | reqAccountSummary Cushion, about every 3 min (fraction or percent is disputed) | seen | new |
| Events | Trading Halted or Resumed | stock, ETF, option contract | Halted / Resumed | tick 49 | untested | 1 |
| Events | New Headline | stock, ETF | the login's news providers | reqNewsProviders, reqHistoricalNews about every 5 min | untested; a paper login has none | 1 |
Option price is the Price item on a contract, with Mid as its default. The risk alerts "From Your Positions" stay as approved: computed, fixed thresholds (FEATURE-SPEC 1).

### 4.2 Later (buildable, not first)
New high or low of the day; new 52-week high or low; gap at the open; crosses the open; crosses VWAP; volume by time of day; volume in the last 5 minutes; spread wider than; auction imbalance; ETF premium to NAV; implied volatility of a contract; 30-day IV and IV rank; days before expiry; option volume against open interest; options volume on the stock; price from average cost (the Avg cost chip covers the common case); assignment risk and ex-dividend before a short call as user-set alerts; excess liquidity; buying power; day trades left; no longer shortable; a reminder at a time; before a session opens or closes; crossing a drawn line (the prototype's chart has no line tool); editable thresholds for the risk alerts and one rule over several positions; index levels (question 6).

### 4.3 Not possible (never in the menu; search answers with the reason)
Alerts held at IBKR that run while Keel is closed (IB has no alert request); turnover ratio and anything from fundamentals (no shares outstanding since API 10.47); beta; analyst ratings as data; confirmed earnings dates (need Wall Street Horizon); company filings; option sweeps, option time and sales, option depth; daily or weekly indicators on an option straight from IB (no daily option bars); open-interest change from IB (no history); borrow fee (tick undocumented); ETF NAV high and low (removed); odd-lot quotes; breadth beyond the four NYSE indicators. Futures, forex, bonds, crypto and funds are out by project rule 2, not by IB.

## 5. When it sounds, and when it cannot
| Situation | What happens | The row says |
|---|---|---|
| Keel in front | Keel plays the alert sound once. In place: the line turns solid with a dot and the tag "Sounded 1:53 PM"; the watchlist row's bell gets a dot (also on the selected row, unlike today) until the alert is seen; the bell's count and the sidebar's Notifications count go up; the alert moves to "Sounded Today". No banner, no toast, no modal alert (LIQUID-GLASS 9, 15). | 3.2 |
| Keel in the background | A macOS notification with one sound and the buttons of 3.6. The Dock badge shows only the unread count. | 3.2 |
| Position and account alerts | With "Notification text: No balances or positions" (on today) the macOS text has no figures: "Alert on Your NVDA Position" / "Its P&L alert was reached. Open Keel to see it." | as usual |
| Keel locked | Alerts keep running and the sound plays. The lock screen shows nothing (#63). In front and locked: no banner. Locked in the background: "An alert sounded" / "Unlock Keel to see it." (question 4). | as usual after unlock |
| Focus | macOS decides for its notifications; the bell and the row keep the record. Settings "Let alerts through Focus" (off) sends them as Time Sensitive. Whether Keel's own sound in front can follow the Focus depends on a macOS permission: not checked. | unchanged |
| Do Not Disturb (Tape's, catalogue) | Bell header and Settings: For 1 Hour / Until 9:00 AM ET; ends by itself. Alerts are recorded, silent; a lost connection, a rejected order and option risk still sound. The bell glyph shows a slash. | "Quiet until 3:10 PM" in the Alerts tab head |
| Delayed data | Price by Last, Previous Close and Day Move sound, marked; the others wait. | "Delayed 15 min" / "Waiting for live data" |
| Frozen data, lost connection | Nothing sounds. On reconnect the first live value decides: if it is past the level and the last value before the gap was not, it sounds, with "…while the connection was down (1:40 to 1:52 PM)". Crossings that came and went inside the gap go into one silent entry (below). | "Not watching: no connection since 1:40 PM" |
| Outside its hours | Nothing sounds; Keel keeps checking whether the condition went back, so 4:00 AM brings no stale sound. | "Outside its hours · from Mon 4:00 AM ET" |
| Options outside their hours | Nothing sounds (quotes are stale). Hours from contract details (a few ETF options to 4:15 PM). | "Options trade in regular hours only · from Mon 9:30 AM ET" |
| No market data line left | Alert lines are the first to go. One entry per run in the bell names the alerts not watched. The popover and the sheet show the cost before adding. | red glyph and "Not watched: no market data line" with **Free a Line…** (opens Settings > Data Budget) |
| News without providers | The item is dimmed in the menu; an existing alert says so. | "Not watching: no news providers on this login" |
| Contract expired, position closed | The alert ends; it stays under Off until deleted. | "Ended · contract expired Dec 18" / "Ended · position closed" |
| Keel was closed, the Mac slept | Nothing watched. At the next start Keel reads 1-minute bars of the gap for price and day-move alerts and adds one silent entry: "While Keel was closed (Thu 8:12 PM to Fri 7:40 AM): NVDA rose above 190.00 at about 9:47 AM. Nothing sounded then." Alerts keep their state. Other kinds: "Not watched while Keel was closed." Uses history requests shared with the charts. | "Crossed while Keel was closed" |
| Day replay | Alerts keep watching live data; a replayed day never sounds. | unchanged |

## 6. The list of alerts (bell > Alerts tab)

### 6.1 Sketch
```
 Notifications | Alerts                                         Do Not Disturb ▾
 SOUNDED TODAY 2
  NVDA above 185.00              Sounded 2 times today · last 2:01 PM        [Not Again Today] (●)
                                 again after a dip to 184.90
  AAPL below 215.00              Sounded 11:02 AM at 214.96 · off            [Watch Again]     (○)
 WATCHING 3
  NVDA above 190.00              3.1% above the market                                        (●)
  TSLA below 340.00              1.9% below the market                                        (●)
  TSLA Dec 18 340 Put delta past −0.40   Options trade in regular hours only · from Mon 9:30 AM ET (●)
 OFF 1
  META day move 5% either way    Off                                                          (○)
 FROM YOUR POSITIONS 4           (computed risk alerts, as today)
                                                                                   [+]
 Keel watches these on this Mac while it is open, not at IBKR. To act while Keel is closed,
 make it an order at IB with a price condition. Alerts use 4 market data lines.
```
(The AAPL, META and option rows are illustrative states; the mock has NVDA above 190, AAPL below 215 and TSLA below 340, all watching.)

### 6.2 Rows and states
- Each row: the short sentence, the state line, the inline button when one is due, the switch (the approved pause switch, meaning "watching"). Distance to the trigger stays (approved). Sections by state, each sorted by nearness; a symbol with three or more alerts folds into "NVDA · 3 alerts".
- States, exact: "3.1% above the market"; "… · Delayed 15 min"; "Waiting for live data"; "Starts in 2 min"; "Sounded 1:53 PM at 185.02 · off"; "Sounded 1:53 PM · can sound again from Mon 4:00 AM ET"; "Sounded 2 times today · last 2:01 PM · again after a dip to 184.90"; "Not again today · from Mon 4:00 AM ET"; "On · NVDA is above 185.00 now. Sounds after a dip to 184.90 and a new rise."; "Outside its hours · from Mon 4:00 AM ET"; "Options trade in regular hours only · from Mon 9:30 AM ET"; "Not watching: no connection since 1:40 PM"; "Not watched: no market data line" (red glyph and words, never colour alone); "Not watching: no news providers on this login"; "Ended · contract expired Dec 18"; "Off".
- Short sentences: "NVDA above 185.00", "NVDA bid above 185.00", "TSLA Dec 18 340 Put mid above 12.00", "NVDA up 5% today", "NVDA up 1% in 5 minutes", "NVDA volume above 1× usual", "NVDA MACD crosses up · 5-minute bars", "TSLA within 2% of the 340 strike", "Your NVDA position P&L below −$2,000", "Margin cushion below 15%", "NVDA trading halted", "New NVDA headline".

### 6.3 Actions and keys
- Click selects; **Space** previews in the Peek panel: the alert's chart with its line, today's dots and rings (3.5), the sentence and the state line (today Space does nothing). Return or double-click: Edit Alert…. Delete: removes, with Undo (⌘Z). The trash button goes; delete stays in the menu and on the key.
- Right-click (also on a chart line): **Edit Alert…**, **After It Sounds ▸** (the three, a check on the current), **Turn Off** / **Turn On**, **Not Again Today** (when it sounded today), **Move Level…**, **Show NVDA Chart**, **Make an Order at IB…** (the large order window with an IB price condition, #156), **Delete Alert**. Every item is also in the Trade menu (LIQUID-GLASS 8).
- "From Your Positions": as today, plus one menu item **Not Again Today** per risk alert.
- See All opens the Notifications page (⇧⌘N) with the category "Alerts" (was "Price alerts").

## 7. Settings, pane Notifications
- Table "Notify Me About" (In Keel, macOS, Sound): the row "Price alerts" becomes **Alerts**; "Option risk" and the other rows stay.
- New group **Alerts** under the table:
  - **After an alert sounds** [Turn Itself Off ▾] with the picture of 3.5 and the hint line; "Applies to new alerts."
  - **Hours for new alerts** [Pre-market to After-hours ▾] with the coverage bar; "4:00 AM to 8:00 PM ET".
  - **Alert sound** [Purr ▾] [▶] (macOS sounds or None; Purr is Tape's sound for alerts, catalogue's claim).
  - **Let alerts through Focus** (switch, off): "Sends alerts as Time Sensitive, so a Focus that allows it lets them sound."
  - **Do Not Disturb** [Off ▾] (For 1 Hour / Until 9:00 AM ET).
  - **Tell me what alerts missed while Keel was closed** (switch, on).
  - **Send Test Alert** (button): one sound and one notification now.
  - Help: "Alerts run on this Mac while Keel is open and connected to IB Gateway, not at IBKR. Each one sounds once when it is reached; what happens after is set per alert. Each symbol with an alert uses one market data line, shared with charts and lists."
- Pane Data Budget: a new line "Alerts: 4 lines".

## 8. Questions for the owner
1. After an alert sounds, the default: turn itself off, or at most once a trading day? (off / daily)
2. "Once a trading day": when the price just stays past the level, sound again the next trading day as Tape does? (yes / no)
3. Hours of a new alert: Pre-market to After-hours as in Tape, or all sessions with the night? (three sessions / all)
4. While Keel is locked, may a notification name the stock and price? (can / cannot)
5. "Every time": at least 1 minute between two sounds as in Tape, or 5 minutes? (1 / 5)
6. Alerts on indexes (SPX, VIX): yes or no? (yes / no)

## 9. The board plan: Q-A-Add (1440 × 900, dark, light through the board's Appearance control)
A focused slice in the app's look, not the whole app. Left 1080 px: a window slice with the toolbar row (bell with its badge, Lock), a narrow watchlist (NVDA selected, then the kit's list) and NVDA's Trade chart (1D, 5-minute bars, price axis, last-price tag). Right 360 px: the board's margin, outside the app, titled "Try it", with board controls and a log.

Mock figures (all from `KD`): Fri Dec 4 2026, 1:52 PM ET, Regular, closes 4:00 PM; NVDA last 184.35, bid 184.35, ask 184.36, high 185.83, low 180.33, previous close 178.39, VWAP 182.75, +3.34 %; long 600 NVDA at 176.20; existing alerts NVDA above 190.00, AAPL below 215.00, TSLA below 340.00; short 2 TSLA Dec 18 340 Put at 9.80, bid 8.86, ask 9.04, mid 8.95, delta −0.38, TSLA 346.77; next trade date Mon Dec 7, starting Sun 6:00 PM, Pre-market from 4:00 AM (`KD.dayInfo(3)`); market data lines from the kit's budget; the bell badge as the prototype counts it (the reader saw 3). The price path after 1:52 PM is the board's own script, said so in the margin: 1:53 PM 185.02; 1:56 PM 184.86; 2:01 PM 185.10; 2:03 PM 184.88; 2:04 PM 185.06.

| # | State | The viewer clicks | It shows |
|---|---|---|---|
| A1 | Start | (load) | The slice at 1:52 PM; the 190.00 alert as a marker at the chart's top edge ("Alert 190.00 ↑"); bell glyphs on NVDA, AAPL, TSLA rows |
| A2 | Chart menu | right-click the plot, or margin "Right-click at 185.00" | Menu: "Alert at 185.00", separator, today's chart items |
| A3 | Added | "Alert at 185.00" | Line and tag "Alert 185.00"; note row "Alert added: NVDA above 185.00. Turns itself off after it sounds. Undo · Edit…" |
| A4 | Alert card | the tag | Popover: "NVDA above 185.00", "0.3% above the market" (distances as the prototype computes them, `KD.fmt.n`), After it sounds pop-up with picture, Hours line, Delete Alert, Edit… |
| A5 | Quick popover | right-click the NVDA row > Add Alert… | Popover on the row, "191.00" selected, chips, rule line; typing 190 shows the duplicate line with Replace It; chip "Day high 185.83" gives "0.8% above the market"; Return adds |
| A6 | Editor | More… in A5, or margin "Trade › Add Alert… ⌥⌘A" | Sheet "New Alert" over the dimmed slice, read-back and cost lines |
| A7 | Conditions | the condition pop-up; the subject pop-up | The 15-item menu for NVDA; for "TSLA Dec 18 340 Put", "Your NVDA Position" and "The Account" the menu changes (2.4) |
| A8 | After it sounds | the rule pop-up (sheet or card) | Three items; each choice changes the hint, the picture and the read-back |
| A9 | Why silent | hover a ring of the picture | The reason tooltip |
| A10 | It sounds | margin "Move the price ▸" (1:53 PM, 185.02) | Line solid with a dot, tag "Sounded 1:53 PM"; NVDA row bell with a dot; bell badge +1; the margin's "Sound plays once" lamp lights (no audio) |
| A11 | Background | margin "Keel in front / Keel in background" | A drawn macOS notification at the top right (labelled "drawn by macOS"), title, body and the buttons of the alert's rule |
| A12 | Bell | the bell | Notifications tab: the entry with its buttons; Alerts tab: "Sounded Today" with the row's state |
| A13 | Dip | "Move the price ▸" (1:56 PM, 184.86) | Every Time: "Sounded 1:53 PM · watching"; the others unchanged |
| A14 | Second crossing | "Move the price ▸" (2:01 PM, 185.10) | Every Time: sounds again, entry "· 2 times · last 2:01 PM", the notification replaced. Turn Itself Off: silent, a ring "Silent: it turned itself off at the first sound", row "Sounded 1:53 PM at 185.02 · off" with Watch Again. Once a Trading Day: silent, row "Sounded 1:53 PM · can sound again from Mon 4:00 AM ET". The log names each step: "sounded" or "silent: <reason>" |
| A15 | Too soon | two more steps (2:03 PM 184.88, 2:04 PM 185.06) | Every Time: silent, ring "Silent: within 5 minutes of the last sound" |
| A16 | Decide | Not Again Today, Watch Again, Move Level… on the entry or row | "Not again today · from Mon 4:00 AM ET" / "On · NVDA is above 185.00 now…" / the quick popover at 191.00 |
| A17 | Reset | margin "Reset" | A1 |
Not on this board: audio; Focus and the lock; the Settings pane (a later board `Q-A-Settings`); search grammar; position and chain rows; "what it missed"; the whole app around the slice.

**App plan (later, in `Q-Peek` once its rebuild is finished):** `core.js` (the alert record {id, subject, cond, value, by, rule, hours, note, on, state, sounds[], waitFor}; the engine with event semantics, bands, quiet times, trade date, no instant fire on turn-on); `parts/chart.js` and `chart.html` (Alert at <price>, ⌥-click, tag card, sounded and silent marks); `parts/watchlist.js` and `.html` (Add Alert…, the quick popover replaces `watchlist.alert`, row bell with a dot); `parts/portfolio.js` (position row menu) and the chain part (a new row menu); `r13/kinds/symbol.js`, `position.js`, `optionpos.js` (Alert… opens the popover) and a new preview kind for an alert row; `parts/notifications.js` and `.html` (sections, states, inline buttons, one entry with a count, "+", Space); `parts/inspector.js` (the alert card); a new sheet part for the editor; `parts/settings.js` (the Alerts group, Do Not Disturb, Data Budget line); `parts/chrome.js` and `kit/keel-glass.js` (Trade > Add Alert… ⌥⌘A, the alert menu items, search grammar); `kit/v11/keel-data.js` (the alert shape, `NOTIF_KINDS.price` → "Alerts", a conditions table from the catalogue). `FEATURE-SPEC.md` sections 1, 3 and 7 get the new words after the owner's answers.

## 10. Where each idea came from, what was turned down, and conflicts
**Taken.** From "One gesture" (the base): event semantics for all three choices; three choices only; price under the pointer with no popover; quick popover with real-level chips and the side read back; Move Level… (its "Next Level…"); search grammar; Hours as named choices; the cost and duplicate lines; the reconnect and closed-Keel reports; the lock text without symbol; no sound count. From "Clear": the flat condition menu with headings and dimmed reasons; the picture with rings and their reasons, also on the alert's own line; "off · sounded" against "Off"; turning on never sounds at once; the coverage bar under Hours; Space on an alert row; Send Test Alert; the 5-minute quiet time. From "Options": the subject decides the conditions; chips from the holding (strike, breakeven, double the premium); alerts that end with their contract or position; no figures in position and account notifications; "Turn Itself Off" as the item's name; Volume's dimmed Every Time; the first live value decides after a gap.

**Turned down.** Stop after N times (the owner said a sound count is not what they meant; Turn Off and Not Again Today cover it). At each further step, and Again only if it gets worse (more rules to learn; Move Level… follows a move in one step). Once a trading day while it lasts (question 2 decides that fork; the risk list shows lasting states). Rest-time and stop-after fields (fixed quiet times). The rehearsal over last day's bars (a history request per edit, approximate; the picture and the state line explain). A confirmation card after every one-gesture add (the note row with Undo and Edit… is enough). Condition submenus (rule 8). Important per alert, two sounds, a staying in-window banner (one switch in Settings; LIQUID-GLASS 9 shows events in place). Keel's own Quiet Alerts (Tape's Do Not Disturb is kept instead). Tell me now / Sound now too (the person already sees it is true). Suggested watches as a submenu, group rules over positions and editable risk thresholds (later; the approved risk alerts stay as they are). A "+" on the price axis and the single key A (hover-only control; A is Add Symbol). Expiry date, per-alert sound, priority (not asked for, more fields). Crossing a drawn line (no line tool in the prototype). New day high or low, IV, days to expiry (later).

**Conflicts, and how they were settled.**
- FEATURE-SPEC 3 approves "Set an alert (default +3%)" on the watchlist menu. The owner now asks to improve adding (06:54). The item stays as "Add Alert…" and +3 % stays as the rounded prefill; the instant +3 % add goes. Said here; revertible.
- FEATURE-SPEC 1 lists delete in the Alerts tab. Delete stays (menu, Delete key, Undo); the visible trash button goes.
- LIQUID-GLASS 8 against two proposals' submenus: one flat menu with headings.
- Owner #63 (no status on the lock screen): nothing appears on it; a locked notification names no symbol unless the owner says otherwise (question 4).
- Owner #90 (no hover buttons on watchlist rows): adding from a row is the right-click menu; the bell with a dot is a mark, not a button.
- Owner's no-toast reading (DECISIONS 2.5) and LIQUID-GLASS 9: no in-window banner for an alert; the bell, the row and the line carry it.
- Owner #156: Make an Order at IB… opens the large order window.
- Tape against this design: Tape's "Once a day" sounds again next day while still true (question 2); Tape sounds at once when already true (Keel waits); Tape's quiet time is 60 s (question 5). Tape's behaviour is the catalogue's claim, not read.
- The sheet's first row reads as a sentence, like the r11 design "Sentence" that was not chosen; here it is one row of standard pop-up buttons in one sheet, not a layout direction.
- Rule 2: index alerts wait for the owner (question 6); the strip is read-only context (a reading).

**Not checked.** Nothing rendered, run or heard. Not checked: whether ⌥-click is free in the real chart (the prototype's code has none), Focus status access, Time Sensitive delivery, sound while locked, halt tick 49, bid and ask sizes, news providers on the owner's login, Overnight quotes on SMART, the units of tick 21 and of Cushion, the 10 % and 0.05 bands of the new families.
