# The Rest of the Repairs, Proved by Hand

On the morning of 2026-12-24 three testers opened the first version for the paper Gateway on the mock gateway and repeated by hand what the parts Trade, Strategies and Alerts of `PROOF-1.md` had left. This page has what they found beside it. The names of the finds stand in `PLAN.md` where a step repairs them. All prices, sizes and accounts are those of the mock.

Weight: 3 = before the owner trades with it (a wrong order, money, a number or a state one would trust and that is wrong), 2 = a fault in normal use, 1 = small.

## Trade, Gallery, Day Strip, Charts

Repeated: 25; gone 17, still there 0, changed 8, not repeated 0.

- `REH-T2` changed: 1D paged back: "Mon, Jul 6, 2020" at the pointer and in the line, "Jan 2021" on the axis; minutes and hours name the day; Mo, Qtr, Yr carry years; Chinese the same. Only 1W and 5Y name one year for the whole axis (trade-3).
- `REH-T8` changed: Bid x Ask and Range stand still at 1440, before 9:30, in regular hours and at 19:57; at 1024 and 960 the two prices stay. Left: Vol comes and goes with the sizes (trade-6), and a delayed stock at 960 has no Bid x Ask.
- `REH-T12` changed: Halted stands in the head, price tag, Time & sales, preview, order window and review ("the order waits until trading resumes"). Missing beside the docked preview (trade-4) and in chain, gallery, Charts, side list (trade-7).
- `REH-T14` changed: Gallery of Trade without prices: AAPL, META, TSLA red. The tiles of Charts draw the same three green (trade-5).
- `REH-T15` changed: Without subscription the book says 354 at first, but fills with rows after reopening Trade. The mock program in use is older than its source, which refuses depth now (trade-17).
- `REH-T17` changed: Captions, extremes and day names give way to each other. Left: the tag of the pointer covers the tag of the last price (trade-11).
- `REH-T21` changed: The candle that just began has about twice the volume of its neighbours instead of five to seven times (older mock program, trade-17).
- `REH-X25` changed: Same as REH-T12: the halt is said where one orders, not beside the docked preview and not in lists.

### PRF-trade-1 (3) Gallery outlines one stock, B opens the order window for another

- **Steps:** open.sh NAME new rehearse at 2026-12-22T10:30 orders; key cmd+2; click 40 206; click 53 273 (Held); key cmd+k; type KO; key return; click 224 206 twice so that the gallery is open; key b (key space for comparison)
- **Seen:** NVDA has the blue ring and Space previews NVDA, but B opens "Buy KO". The current symbol is not in the list, so the first tile gets the ring while the selection stays KO. The window names KO, nothing was sent.
- **Expected:** The outlined tile is what every key acts on: B orders NVDA, or no tile is outlined.
- **Place:** Sources/KeelCore/ViewModels/TradeChartViewModel.swift:3468 (ring on idx 0); Sources/KeelCore/KeelStore.swift:1375 (effectiveTradeSymbol)
- **Repair:** Do not mark the first tile when the selection is not in the list; let the gallery really select a tile (setSelection) as soon as it draws a ring.

### PRF-trade-2 (2) With the gallery open, search, Return and a double click open nothing

- **Steps:** Trade, click 224 206 (gallery); key cmd+k; type IWM; key return, or click the result; likewise Return on a position in Portfolio and dbl on a tile of Charts
- **Seen:** The search closes and the same gallery stays; only after closing the gallery the chart of IWM is there. Return in Portfolio and a double click in Charts end at the gallery too. "Show on Chart" of the menu works.
- **Expected:** Opening a symbol shows its chart.
- **Place:** Sources/KeelCore/KeelStore.swift:1885 (selectSymbol); callers Trading/KeelStoreTrading.swift:1190, KeelApp/Charts/ChartsPageViewController.swift:239, KeelApp/Portfolio/PortfolioPageViewController.swift:589
- **Repair:** Call setDisplayMode(.list, for: .trade) in these three callers, as KeelStore.swift:1483 does.

### PRF-trade-3 (2) 1W and 5Y name one year for several years of candles

- **Steps:** Trade, NVDA; click 499 176 (More), 1W; page back; range 5Y
- **Seen:** Axis: "Jun 2, 2023", then "Sep 1 ... Dec 4" over three and a half years; 5Y only "Apr 1, 2022".
- **Expected:** Each first tick of another year carries its year, as on 1D.
- **Place:** Sources/KeelDomain/Charts/ChartFrame.swift:2089
- **Repair:** Compare the year of a tick with the tick before it, not with the candle before it.

### PRF-trade-4 (2) Beside the docked preview the head loses "Halted" and "Delayed"

- **Steps:** rehearse ... delayed (or gateway.sh NAME halt SMCI); add SMCI to Mine; click its row; key space; 1440 and 1100 wide
- **Seen:** The head shows SMCI, its long name and the price, no badge. The badge is back when the preview closes.
- **Expected:** Halted and Delayed always stand; the name is cut first.
- **Place:** Sources/KeelApp/Trade/ChartToolbarView.swift:638
- **Repair:** Subtract the measured room of price, change and all badges instead of the fixed 146, also when docked; never skip these two badges.

### PRF-trade-5 (2) Charts without live prices draws falling stocks green

- **Steps:** open.sh NAME new rehearse at 2026-12-22T10:30 noprices; key cmd+3
- **Seen:** All nine lines are green, AAPL and META too, which end far below the dashed previous close.
- **Expected:** Red below the previous close, as the gallery of Trade does.
- **Place:** Sources/KeelCore/ViewModels/ChartsGridViewModel.swift:1653; Sources/KeelApp/Charts/MultiChartGridView.swift:905
- **Repair:** Without a change take the tone from the last candle against the previous close (GalleryDay.tone).

### PRF-trade-6 (1) Vol comes and goes in the head with the sizes

- **Steps:** Dec 22 19:57:30, SMCI at 1440, or IWM after 8:00 PM; look several times
- **Seen:** With 300 x 500 Vol 33.31M stands, with 1,000 x 600 it is gone.
- **Expected:** What stands in the head does not change with a tick.
- **Place:** Sources/KeelApp/Trade/ChartToolbarView.swift:740
- **Repair:** Reserve the sizes at a fixed width (such as 88,888 x 88,888) in putFigure.

### PRF-trade-7 (2) Option chain, gallery, Charts and side list do not say that a stock is halted

- **Steps:** rehearse ... orders; gateway.sh NAME halt NVDA; Trade, tap Options; gallery; key cmd+3
- **Seen:** The head of the chain shows 184.29, "33/48 contracts live" and Buy and Sell, nothing about the halt; tiles and list rows look like any other. The tiles of gallery and list are known from the report of A102, the chain is not.
- **Expected:** A Halted badge beside the price in the chain, a small mark in tiles and rows.
- **Place:** Sources/KeelApp/Options/OptionChainViewController.swift:900
- **Repair:** Give the head of the chain haltedText and its tag as in ChartToolbarView.swift:691.

### PRF-trade-8 (1) "Delayed" lies on "3 streams max (shared with TWS)"

- **Steps:** rehearse ... delayed; SMCI; size 960 700, or preview docked at 1440
- **Seen:** The two texts of the title of Time & sales stand on each other.
- **Expected:** The caption gives way to the tag.
- **Place:** Sources/KeelApp/Trade/OrderBookAndTapeView.swift:733
- **Repair:** Count the width of the tags into titleEnd and leave the caption out when it does not fit.

### PRF-trade-9 (1) The message under the add field covers the note "Added ... Undo"

- **Steps:** click 246 206; type TSLA, return, QQQQQ, return, BRK.B, return
- **Seen:** "No stock ... matches QQQQQ" covers the upper half of the note in the list.
- **Expected:** Both can be read.
- **Place:** Sources/KeelApp/Trade/ListPaneView.swift:856
- **Repair:** Put the note below the message while the field is open.

### PRF-trade-10 (1) Beside the docked preview the buttons of the chart end behind it

- **Steps:** Preview open; size 1100 750 or 960 700
- **Seen:** "Extended Hours" is cut at 1100; at 960 Measure, Patterns and Extended Hours cannot be reached.
- **Expected:** Buttons without room go into a menu.
- **Place:** Sources/KeelApp/Trade/ChartToolbarView.swift (toolbar row, exact line not found)
- **Repair:** Move what does not fit into the More menu.

### PRF-trade-11 (1) Menu "Alert at 182.90" while the pointer says 182.91; the pointer covers the last price

- **Steps:** Trade, NVDA; right click in the chart near the last price
- **Seen:** One cent apart; the tag of the pointer hides price and countdown.
- **Expected:** The same price in both; the tags stand beside each other.
- **Place:** Sources/KeelApp/Trade/TradePageViewController.swift:429
- **Repair:** Use one rounded price for both; move the pointer tag beside the price tag when they meet.

### PRF-trade-12 (1) An index shows "Vol 0" and an empty volume pane

- **Steps:** Trade, VIX or SPX
- **Seen:** "Vol 0" above the chart, an empty strip below.
- **Expected:** No volume where IBKR sends none.
- **Place:** not found
- **Repair:** Leave Vol and the pane out for an index.

### PRF-trade-13 (1) A minute chart whose newest candles are of an earlier day names no date

- **Steps:** Trade, VIX 5m, replay to 4:56 AM
- **Seen:** Hours only; nothing says that these are candles of the day before.
- **Expected:** The date at the left end.
- **Place:** Sources/KeelDomain/Charts/ChartFrame.swift:2296
- **Repair:** Compare with the trade date of now, not with the day of the last candle.

### PRF-trade-14 (1) Avg and Sell stop cover candles on a minute chart that was paged back

- **Steps:** NVDA 5m, page back
- **Seen:** The tags stay at the right edge over the newest candles in sight.
- **Expected:** Left edge as soon as the newest candle is out of sight.
- **Place:** not found
- **Repair:** Use the left place of the long intervals when the chart was paged back.

### PRF-trade-15 (1) In a replay Time & sales speaks of the book

- **Steps:** Replay today; tab Book
- **Seen:** The same sentence "Not replayed: this is the book at ..." stands over the book and over the trades.
- **Expected:** Over the trades: these are the trades of now.
- **Place:** Sources/KeelCore/ReplayOfToday.swift:6
- **Repair:** A sentence of its own for Time & sales.

### PRF-trade-16 (1) After 8:00 PM the tiles of the gallery are empty without a word

- **Steps:** Dec 22 19:57:30, wait until 8:00:30 PM, click 224 206
- **Seen:** Only the dashed line of the previous close.
- **Expected:** A point, or that the new trade date just began.
- **Place:** Sources/KeelCore/GalleryDay.swift (exact line not found)
- **Repair:** With one candle give a message or draw a point.

### PRF-trade-17 (2) The hand runs an older mock than its source (the mock)

- **Steps:** ls -laT of _app; strings KeelRehearsal
- **Seen:** KeelRehearsal is of 02:55, the app of 07:54; the text "Depth: IEX; Top: BYX" of commit 6ce7cd9 (06:44) is not in it. So depth without subscription is still answered.
- **Expected:** App and mock of the same source.
- **Place:** docs/dev/hand/prepare.sh:17
- **Repair:** Build KeelRehearsal together with the app, and let prepare.sh stop when it is older than Sources/KeelMock.

### PRF-trade-18 (1) The mock sends every candle of an index twice (the mock)

- **Steps:** Trade, SPX or VIX 1h, MA 20 and 50
- **Seen:** Twice as many 1h candles as a stock (278 for 21 days), so the averages begin in the middle until one pages back.
- **Expected:** Each candle once.
- **Place:** Sources/KeelMock/WirePath.swift:151
- **Repair:** Take the EARLY spans only for hours == .stock; Keel could also drop equal times.

### PRF-trade-19 (1) Before 9:30 the preview shows "Regular range" and an opening gap (the mock)

- **Steps:** 08:05 delayed, SMCI, key space
- **Seen:** Regular range 43.55 to 47.29 and Open 43.61 +1.61% gap at 8:05 AM, from the ticks 6, 7 and 14 of the mock. What the real Gateway sends then is an open question of GATEWAY-FACTS.md.
- **Expected:** No regular range before the regular session.
- **Place:** Sources/KeelMock/MockGateway+Market.swift:194
- **Repair:** Ask the paper Gateway before 9:30, then make the mock send the same.

## Options and Strategies

Repeated: 19; gone 15, still there 0, changed 2, not repeated 2.

- `REH-V28` changed: Net price, Review and Clear stay at the foot in every size tried (1440x900, 960x600, large text, Chinese). The + and - of the legs still jump when the note goes: strategies-2.
- `What If with deep options` changed: Losses and gains right at the usual prices; a short deep put (TSLA 335 at 262) stays steady; deep calls with a move down jump: strategies-3.

### PRF-strategies-1 (3) Place Again... on a cancelled strategy opens the order window of the STOCK: side, All, Bid and position belong to the shares, the order that leaves is the combination

- **Steps:** open.sh mock-strategies-1 new rehearse orders at 2026-12-22T10:30; NVDA, Options, tap Iron condor, Review, Confirm; cmd+1, Orders, cancel it; right click on its row under Done today, Place Again... (or the button in its preview). Then: a) Buy, Review, Confirm; b) All, Bid, Review
- **Seen:** Window "Sell NVDA", price 183.93, order book of NVDA, "Selling reduces the 600 NVDA you hold", Position after 599 NVDA, limit "182.70 below the last price". No legs anywhere, Review says "Position after 599 NVDA" too. "All" makes 600 condors and "Bid" a net credit of 184.02 (IBKR refuses it only for margin and offers "at most 24 shares"). "Buy" sent BUY 1 BAG at +1.23 with the legs of the same condor (buy 165 P, sell 170 P, sell 197.5 C, buy 202.5 C): it pays 1.23 for what brings in 1.23, and nothing warns. The same from the preview of a straddle IBKR refused (Chinese): stock window with Buy Limit 11.19 on the NVDA chart, "93.90 % below the last price", position after 601 NVDA. For a cancelled single option the button is right (t6).
- **Expected:** The strategy builder with these legs and this price (as Undo after sending does), or no Place Again for a combination, as Modify... is already dimmed for it
- **Place:** Sources/KeelCore/KeelStore.swift:4916 (openOrderTicket(correcting:)); called from Sources/KeelApp/Portfolio/PortfolioPageViewController.swift:734 and Sources/KeelCore/Peek/PeekPanelViewModel.swift:2332
- **Repair:** In openOrderTicket(correcting:): when the order has combination legs, load them into the strategy builder of the symbol and go to its option chain; or as the smallest step refuse it and dim the two commands with portfolio.comboNotModifiable

### PRF-strategies-2 (2) The first press on + or - of a fresh template moves all legs up by one row and a half: the second press changes the leg below

- **Steps:** NVDA, Options, Iron condor; press + of the first leg twice at the same place
- **Seen:** First press: 165 Put becomes 2 and the note "Iron condor: 4 legs. Undo" goes, the legs jump up 34 points. The second press hits + of the 170 Put: 2, 2, 1, 1 instead of 3, 1, 1, 1. The same with a double click.
- **Expected:** The + under the pointer stays the + of the same leg
- **Place:** Sources/KeelApp/Options/StrategyBuilderView.swift:393 (the note stands above templates and legs and pushes them)
- **Repair:** Put the note at the foot above the order part, or keep its 34 points free until the pointer leaves the legs

### PRF-strategies-3 (2) What If: the scenario of a deep in-the-money call jumps from tick to tick

- **Steps:** gateway.sh NAME price SPY 720; Trade, What If..., -10 %; watch the two SPY calls for ten seconds
- **Seen:** SPY stands at about 719.5, yet the scenario price of the 620 Call goes 27.53, 33.23, 27.53, that of the 630 Call 17.53, 24.83, and the scenario P&L of the account between -33,184 and -35,974 within seconds.
- **Expected:** A scenario that moves only as much as the prices do
- **Place:** Sources/KeelDomain/Portfolio/WhatIfEngine.swift:264 (ShockedPosition.init solves the volatility from the last price; read in the code, not measured)
- **Repair:** When the price is within a few cents of its intrinsic value, or vega at the solved volatility is tiny, use the implied volatility of the contract that IBKR sends (own) and only then the solved one

### PRF-strategies-4 (1) Index on Trade in a window 960 wide: the tag Delayed lies over the head of Time & sales

- **Steps:** size 960 600; SPX on Trade, Order book tab
- **Seen:** "Delayed" covers part of "3 streams max (shared with TWS)", and the sentence "An index cannot be tr..." is cut. An index has no tape, so the 3 streams mean nothing here.
- **Expected:** No overlap; the sentence whole; no word on streams for an index
- **Place:** Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:958 (caption); drawn in Sources/KeelApp/Trade/OrderBookAndTapeView.swift
- **Repair:** Leave the caption out for an index, and shorten or drop it when the tag has no room beside it

### PRF-strategies-5 (1) Preview of a cancelled strategy: symbol twice and no legs

- **Steps:** Cancel an iron condor, select its row, Space
- **Seen:** Head "NVDA NVDA Iron condor", sentence "Sell 1 NVDA Iron condor, limit 1.23, day.", and nowhere which strikes it had. The working order shows them. In Chinese the refused straddle is the same.
- **Expected:** Name without the second symbol, and the legs as in the preview of the working order
- **Place:** Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift:1235
- **Repair:** Use combination.name for the muted name as line 471 does, and add the leg rows of the working order

### PRF-strategies-6 (1) Chinese preview of an option fill has the English contract name in its head

- **Steps:** Chinese; fill an option; Space on the fill
- **Seen:** Title bar in Chinese, below it "NVDA NVDA Dec 31 187.5 C"
- **Expected:** The Chinese contract name, without the symbol twice
- **Place:** Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift:892
- **Repair:** For an option pass the localized contract name (fillName) instead of companyName

### PRF-strategies-7 (1) Filled: the contract name is cut before strike and right though there is room

- **Steps:** Fill a spread; Filled tab, window 960 wide or preview open
- **Seen:** "NVDA ... 187...." for both legs, with free room at the right edge of the table
- **Expected:** Strike and right readable, or the room of the empty edge given to this column
- **Place:** Sources/KeelApp/Portfolio/PortfolioTableView.swift:829
- **Repair:** Give the free width of the table to the symbol column first

### PRF-strategies-8 (1) GTC chosen for one strategy stays for the next one

- **Steps:** Long call, GTC, send (or Clear); then another template
- **Seen:** The new template stands on GTC without having been asked; the review does say it
- **Expected:** A new strategy starts with the default of Settings
- **Place:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:468 (apply) and :522 (clear) change only the legs, not draft.tif
- **Repair:** Set draft.tif to the default of Settings when the legs are cleared or a template is laid on an empty builder

### PRF-strategies-9 (1) After IBKR refused the order the note of its preview stays below

- **Steps:** gateway.sh NAME refuse 201; send a strategy
- **Seen:** Under "IBKR refused the order" still stands "IB preview: If your order is not immediately executable, it may be rejected later ..."
- **Expected:** Only the refusal
- **Place:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:606, :625, :651, :702 keep the line of previewWarningId (which one runs here was not checked)
- **Repair:** Drop the preview line once the sent order was refused

### PRF-strategies-10 (1) Review of a strategy in a window of 960x600: an empty band at the foot while the margin lines are cut

- **Steps:** size 960 600; seven-leg combination or exercise, Review
- **Seen:** About 70 points above the buttons are empty, the margin table above must be scrolled
- **Expected:** The room goes to the table
- **Place:** Sources/KeelApp/Trading/OrderReviewView.swift (exact line not looked up)
- **Repair:** Take the band away when there are no After-the-fill figures to show in it

### PRF-strategies-11 (2) The rehearsal mock of this folder is older than the repairs of the mock (the mock)

- **Steps:** ls -l of _app/KeelRehearsal in the folder the hand uses; compare with the commits 3e18344, 35fb0e7, 6ce7cd9
- **Seen:** KeelRehearsal is of 02:55, the app of 07:54. The text "Exchanges - Depth: IEX; Top: BYX" of the newer mock is not in it. Everybody who tested in this folder tested against the old mock: new margins of combinations, option delays and exchange notes were not seen.
- **Expected:** App and mock of the same state
- **Place:** docs/dev/hand/prepare.sh (copies KeelRehearsal only when it lies in the folder of the build)
- **Repair:** Build KeelRehearsal too before prepare.sh and let it stop when the mock is older than the app; then repeat REH-V29 and REH-V31

## Alerts, Accounts, Outages

Repeated: 36; gone 29, still there 0, changed 1, not repeated 6.

- `JN3-A6` changed: EARLY alone cannot be made to fail with the words of the mock. With history off in an outage: row 'Missed alerts not checked yet: IBKR's history does not answer', banner 'What the alerts missed is not looked up yet'; after history on NVDA below 180.00 was told once, silently.

### PRF-PRF-alerts-1 (2) After an outage of IBKR (1102, lines kept) an alert can be told twice: as 'Nothing sounded then' and with its sound

- **Steps:** open.sh mock-alerts-1 new rehearse orders at 2026-12-22T10:30; price NVDA 185; alert NVDA rises above 187; gateway.sh server off; 5 s; price NVDA 188; 12 s; server on; bell
- **Seen:** The sound and the notice 'NVDA rises above 187.00, 188.03 at 10:36 AM' and beside it the silent entry 'While the connection was down: NVDA rose above 187.00 at about 10:36 AM ... Nothing sounded then.' In the log at 10:36:15.694 the alert is measured with 185.06, the price from before the outage, and at 15.863 with 188.03. Seen in 2 of 3 tries (again with 188.00: told-twice-188.png, the frozen 184.17 counted at 14:00:38.070): it depends on which comes first, the first new price or the candles.
- **Expected:** One of the two, as A107 point 1 says
- **Place:** Sources/KeelCore/KeelStore+AlertWatch.swift:146 (called from KeelStore.swift:3367)
- **Repair:** alertLinesAreOpen(kept: true) lets every price of before the outage count as a live one again, and that old value is taken for the first price after the outage: outageStart is used up and settleAwaitedCrossings writes the entry. Let a contract count as live only with its next quoteUpdated; for those that stay quiet after AwaitedCrossing.patience.

### PRF-PRF-alerts-2 (2) An alert on the account's P&L that came true while Keel was closed is told nowhere, and its row says only 'Watching' although it cannot sound

- **Steps:** As before: New Alert, My Account, Today's P&L Above $10,000 (now +6,474); quit.sh mock-alerts-1 stay; price NVDA 191.5; open.sh mock-alerts-1 rehearse orders; bell, Alerts
- **Seen:** Day P&L +11,019 after the start. The row: 'Account P&L today above +$10,000, Watching · Only Once'. No entry. The log: armed false. It sounds only after the P&L has gone back below, which nobody says. The same words for every kind without a price level (margin cushion, delta, volatility, volume).
- **Expected:** 'On · True already. Sounds after a drop below ...', as New Alert says it before adding
- **Place:** Sources/KeelDomain/Alerts/AlertEvaluator.swift:1472 (end of statusLine)
- **Repair:** Before the last return: if !rule.isArmed and probe.isMet then 'On · True already. Sounds after (probe.dipPhrase).'

### PRF-PRF-alerts-3 (1) New Alert says nothing for an indicator that is already past its value

- **Steps:** alt+cmd+a, SPY option or SPY, RSI (1 hour, rises above 70) while the line says 'RSI now 72'
- **Seen:** Only 'RSI now 72'; after Add Alert the row says 'Watching'. The preview line of RSI is above 70 too.
- **Expected:** 'True already. Sounds after ...' as for the other kinds
- **Place:** Sources/KeelDomain/Alerts/AlertEvaluator.swift:1480 (alreadyTrueText asks the probe, which for indicators looks at a crossing of two bars)
- **Repair:** For indicators compare the present value with the level in alreadyTrueText

### PRF-PRF-alerts-4 (1) A missed alert on the P&L of a position is told as a price that nobody has set

- **Steps:** Alert My NVDA P&L rises above +$9,000; Keel closed; price NVDA 191.5; open again; bell
- **Seen:** 'While Keel was closed: NVDA rose above 191.20 at about 10:39 AM'. 191.20 stands nowhere else as the person's own; the alert says +$9,000. In the page Notifications the first line of its timeline has no time.
- **Expected:** 'your NVDA P&L rose above +$9,000 (at 191.20)'
- **Place:** Sources/KeelDomain/Alerts/MissedAlertScanner.swift (descriptionClause)
- **Repair:** For the kinds P&L, cost and stop use the sentence of the alert, the price behind it

### PRF-PRF-alerts-5 (2) Without a connection the list of alerts says 'Nothing in your positions needs a look', while the bell beside it has 'may be assigned' with Action

- **Steps:** open.sh mock-alerts-2 rehearse live (or any start without a connection) with the data of a day with positions; bell, Alerts
- **Seen:** 'From Your Positions 0. Nothing in your positions needs a look.' Keel knows no position at that moment.
- **Expected:** 'IB Gateway has not sent the positions yet', or the group left out
- **Place:** Sources/KeelCore/Workspace/NotificationsViewModel.swift:1432
- **Repair:** While store.arePositionsKnown is false use the sentence that Portfolio has, and no count

### PRF-PRF-alerts-6 (1) 'Crossed while Keel was closed' stays in the row for the whole trade date and hides what the alert does now

- **Steps:** After PRF-alerts-4: price back to 185, or Keel opened again
- **Seen:** 'My NVDA P&L rises above +$9,000, Crossed while Keel was closed' ten minutes later with the price 3.8% below the level: neither the distance nor whether it watches is said. The sentence of an earlier start also stands after the next one.
- **Expected:** The distance again as soon as the alert is armed
- **Place:** Sources/KeelDomain/Alerts/AlertEvaluator.swift:1450
- **Repair:** Only while !rule.isArmed; behind it the sentence with the dip

### PRF-PRF-alerts-7 (2) An alert that came true while Keel was closed for days is told with a clock and no day

- **Steps:** Alerts Falls Below 180 and Near My Stop on NVDA; quit on Tuesday 11:41 AM; open.sh NAME rehearse at 2026-12-26T12:00 (Saturday); Notifications
- **Seen:** 'While Keel was closed (Tue 11:41 AM to Sat 12:00 PM): NVDA fell below 175.02 at about 2:30 PM.' Closed for four weeks (Jan 20) it is worse: 'While Keel was closed (Tue 2:04 PM to Wed 2:00 PM): NVDA fell below 180.00 at about 4:03 AM' reads as this morning (four-weeks-no-day.png). In the first case it was Tuesday for one and Wednesday (4:03 AM) for the other. The notice, the entry, the facts: no day anywhere.
- **Expected:** 'at about Tue 2:30 PM', as 'Sounded Tue 10:30 AM' has it
- **Place:** Sources/KeelDomain/Alerts/MissedAlertScanner.swift:508
- **Repair:** timeStr with the short weekday when the trade date of the crossing is not the one of the end of the gap

### PRF-PRF-alerts-8 (2) The little curve in such an entry is of the day it was told, under the words 'NVDA that day'

- **Steps:** The same entry on the page Notifications
- **Seen:** 'NVDA that day · alert at 175.02' shows a curve that stays far above the dashed line all day, beside 'NVDA fell below 175.02'
- **Expected:** The curve of the day of the crossing, or none
- **Place:** Sources/KeelCore/Workspace/NotificationsViewModel.swift:892
- **Repair:** Trade date of the crossing in the entry (alertedLevel) and used here instead of item.timestamp

### PRF-PRF-alerts-9 (1) Option risks are told again at the stroke of midnight, with a sound

- **Steps:** open.sh NAME new rehearse at 2026-12-22T23:57; wait until 12:00 AM; bell
- **Seen:** SPY Jan 15 630 C and TSLA Jan 15 335 P 'may be assigned' at 11:57 PM and again at 12:00 AM, with a sound, nothing changed, 24 days before expiry. A Keel that stays open does this every night, at weekends too (seen on Saturday noon as well).
- **Expected:** Once a day, but at the start of a trading day (9:30 AM, or 4:00 AM), and not on a day without trading
- **Place:** Sources/KeelCore/KeelStore+OptionRisk.swift:101
- **Repair:** Count by the trade date whose regular session has begun: until then the notice of the day before stands

### PRF-PRF-alerts-10 (1) 'Now off.' stays in the entry of an alert that is on again

- **Steps:** Entry of an Only Once alert that has sounded; Watch Again
- **Seen:** '192.00 at 10:32 AM ET. Now off.' above the button 'Turn Off'; the row in the bell says 'On'. The switch is on. With Do Not Disturb the entry also says 'Sound 2, 10:33 AM' for a time nothing sounded.
- **Expected:** No word about off when it is on
- **Place:** Sources/KeelDomain/Alerts/AlertEvaluator.swift:2823
- **Repair:** Take the sentence about off from the rule as it is now (as the button does), not from the kept text

### PRF-PRF-alerts-11 (2) A headline or a halt that fell into an outage is told nowhere, and Keel says 'Nothing was missed'

- **Steps:** Alerts New Headline and Halted or Resumed on NVDA, Every Time; server off; halt NVDA; news NVDA Third headline while the line is down; server on
- **Seen:** Banner 'Reconnected at 10:40:05 AM. The connection was down for 0:08. Nothing was missed.' Both rows: 'Watching'. The headline is not in the bell, the halt neither. The candles cannot answer for these kinds (nor for bid, ask, volume, delta, IV); nobody asked anything else.
- **Expected:** The row says 'Not checked 10:39 to 10:40 AM', as an alert on the price of an option does, and the banner does not claim that nothing was missed; headlines asked with reqHistoricalNews for the stretch
- **Place:** Sources/KeelCore/KeelStore+AlertsToldOnce.swift:116
- **Repair:** Take all alerts of unwatchedAlertNotesById of the scan into the same sentence, and leave out 'Nothing was missed' when there is one

### PRF-PRF-alerts-12 (1) Mock: a halt that began in the outage is never sent, so its end is no change for Keel (the mock)

- **Steps:** as before, then halt NVDA off after server on
- **Seen:** After 1102 tick 49 stays 0 while the stock is halted; 'halt off' sends 0 again; no alert.
- **Expected:** After 1101 and 1102 the present state of each line is sent once
- **Place:** Sources/KeelMock/MockGateway.swift:654
- **Repair:** restoreServer(keepingData:) sends quote and tick 49 of every open line

### PRF-PRF-alerts-13 (2) Mock: the rehearsal program in _app is of 02:55 and does not know the words written since (the mock)

- **Steps:** gateway.sh NAME help; gateway.sh NAME server on nohistory
- **Seen:** 'server on nohistory' answers ok and does 'server on'; help does not name it. prepare.sh takes KeelRehearsal only when it lies beside the app, and in the release folder there is none, so the old one stays without a word. Everything seen in this walk was seen on that older mock.
- **Expected:** The mock of the same state as the app, or a message
- **Place:** docs/dev/hand/prepare.sh
- **Repair:** Build the product KeelRehearsal with the app; without one, or with one older than the app, say so and stop

### PRF-PRF-alerts-14 (1) The Undo of a deleted alert is out of sight in a long list

- **Steps:** 34 alerts; bell, Alerts, scroll to the end; click the bin of the last one
- **Seen:** The alert is gone at one click. 'Alert deleted: NVDA rises above 189.00. Undo' stands at the top of the scrolled list, 2,300 points above what is shown. Nobody sees it. Do Not Disturb stands at the end of the same list, below all alerts.
- **Expected:** The note where the row was, or fixed above the list
- **Place:** Sources/KeelApp/Alerts/AlertsTabView.swift
- **Repair:** The note outside the part that scrolls

### PRF-PRF-alerts-15 (1) Nothing says on Portfolio that an alert was added; the note stands later on another page

- **Steps:** alt+cmd+a on Portfolio, Return; after two minutes shift+cmd+n
- **Seen:** The window closes, Portfolio is as before. Minutes later 'Alert added: NVDA rises above 187.00. Undo' stands on Notifications and stays.
- **Expected:** The note on the page where the alert was made, for a while
- **Place:** Sources/KeelCore/Workspace/EngineText.swift:749
- **Repair:** Portfolio shows the notes of the area of alerts as well; a note ends after a minute or when the page changes
