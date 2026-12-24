# The Rehearsal on a Mock Gateway, 2026-12-23

Testers used the packaged app by mouse and keyboard, in hidden copies, against Keel's own mock of IB Gateway behind a real socket on this Mac. The app is the one of `5b958c0`, for Trade, Options, Charts, Outages and the rest the one of `6db5fc1`, which holds `A82`; what the steps `A81` to `A96` repair at the same time was known to them and is not listed. Weights: 3, wrong money, a wrong side, or nothing can be done; 2, it stands in the way in normal use; 1, small. The steps that repair it are named in `docs/dev/PLAN.md`.

## The first day: connecting, the first pages, Settings, the lock screen

### REH-F1 (3) Questions for history that Keel has given up stay in the queue, are sent up to 8 minutes later and use up the next allowance: visible charts stay empty for more than 12 minutes

- **Steps:** zsh docs/dev/hand/open.sh mock-first-1 rehearse at 2026-12-22T10:30. Within the first six minutes go Portfolio (cmd+1), Trade (cmd+2), Charts (cmd+3), Trade, Options. Leave the copy open until its clock says 10:42, then cmd+3. Compare in the log every 'question given-up' of reqHistoricalData with a later 'out reqHistoricalData' of the same question number; count with zsh docs/dev/hand/gateway.sh mock-first-1 messages.
- **Seen:** Charts: 8 of 9 tiles still say 'Waiting for IB history...' at 10:42. Trade still shows the 10:30 candle as 'Latest'. Log: question 176 (NVDA option, 1 hour) asked at 73.0 s, given up at 100.5 s, sent at 600.4 s; the same for 177, 195 and others. 115 questions were sent. All but one of the 58 sent from minute 10 on are marked given up in the log, most of them long before they left. The 9 charts in sight were still waiting.
- **Expected:** A question that nobody waits for leaves the queue at once and is never sent; the new allowance goes to what is on the screen.
- **Where:** Sources/KeelIB/IBClient+Answers.swift:59
- **Repair:** answer(to:) sends in a loose Task { try await self.send(...) }. When the caller is cancelled, only the waiter ends (failAnswer, line 81); the Task keeps its place in PacingScheduler.historicalWaiters. Keep that Task in IBAnswerWaiter and cancel it in failAnswer: cancelHistoricalWaiter (PacingScheduler.swift:827) then removes it. Test: fill the allowance, cancel a waiting answer, move the clock 10 minutes, nothing is sent. A82 wants 'what has not left yet is taken back' but does not name this cause.

### REH-F2 (2) After a final refusal a corrected address or client ID does not connect, and the old refusal is then said of the new number

- **Steps:** Hold client number 41 at the mock with another program, then open.sh mock-first-2 new rehearse at 2026-12-22T10:30. Wait for 'Another program is connected ... under client ID 41'. cmd+, > Connection > Client ID 45, Return. Wait 6 s. The same with a wrong port after the final refusal 'notPaper': correct it and wait 20 s.
- **Seen:** No attempt is made. The sentence now reads 'Another program is connected to IB Gateway under client ID 45', which was never tried. With a corrected port the old sentence stayed for 20 s. Only Reconnect Now helps, and then it connects at once. The log says waitsForNextStart true although the change counts at the next attempt.
- **Expected:** A corrected place is tried at once, and a refusal names the number that was refused.
- **Where:** Sources/KeelCore/KeelStore+Gateway.swift:162
- **Repair:** useNewPlace connects only 'if wasAsking' (last line of the function), and after a final problem nothing is being asked. Forget the old problem there and call connect() whenever the first connection is still awaited. sentence(for:) reads placeInUse, which already holds the new number: keep the client number of the refused attempt with the problem.

### REH-F3 (2) Settings > Connection says 'Streaming' for stocks and options although every line is delayed or refused

- **Steps:** open.sh mock-first-2 new rehearse at 2026-12-22T10:30 noprices ; cmd+, > Connection, scroll down. The same with 'delayed'.
- **Seen:** noprices: 'US stocks and ETFs Streaming', 'US options (OPRA) Streaming', while the Gateway refused the lines (31 times 354) and the app shows dashes. delayed: the same two rows, directly above 'AAPL, AMD, META, MSFT, NVDA, QQQ, SPY ... Delayed 15-20 min'.
- **Expected:** What the Gateway really gives: live, delayed, no subscription, or not known yet.
- **Where:** Sources/KeelIB/IBBroker.swift:529
- **Repair:** The permission is worked out from the connection alone (.streaming when connected). Work it out from the answers of the stock lines and of the option lines apart: 354 refused, 10167/10168 delayed, live only after a live tick, else unknown. Heavier than an ordinary 2 if the owner uses this page to judge the data of his paper login.

### REH-F4 (2) Quotes paused by another session of the login (10197): no page says why the prices stand still

- **Steps:** open.sh mock-first-2 new rehearse at 2026-12-22T10:30 readonly ; zsh docs/dev/hand/gateway.sh mock-first-2 compete on ; look at Portfolio, Trade, Charts, Notifications; then Settings > Connection, last row.
- **Seen:** Trade: 'Frozen' beside the price, no reason. The index strip keeps its last values with no other mark than Delayed. No banner, no notification. The reason stands only as grey help text in the last row of Settings > Connection, whose value says 'Connected'. Positions go on moving (from the P&L of the Gateway), which makes it more confusing.
- **Expected:** One line above the pages while it lasts, for example 'Quotes paused: this IB login is active in another live session', gone when prices come again.
- **Where:** Sources/KeelCore/KeelStore.swift:3658
- **Repair:** The app hears of it (brokerNotice 10197 and dataBudget.isPausedByCompetingSession), but the store does nothing with the notice, and the only reader of the flag is SettingsViewModel.swift:1188. Add a connection banner for this flag with the existing text settings.data.farms.paused, and mark the strip as frozen.

### REH-F5 (2) Without a market data subscription Trade shows only dashes and does not say why

- **Steps:** open.sh mock-first-2 new rehearse at 2026-12-22T10:30 noprices ; cmd+2 ; look at the index strip, the header and the order book.
- **Seen:** Dashes in the strip, in the header (last, bid, ask, range, volume) and in the order book. Only Time & sales gives a reason: 'IBKR (10189): Failed to request tick-by-tick data...'.
- **Expected:** One short reason where the price would stand, for example 'No market data subscription (354)'.
- **Where:** Sources/KeelCore/Market/MarketHub.swift:410
- **Repair:** marketLineRefused arrives there with code and message, and the store ignores it (KeelStore.swift:3655). Show the message of a refused quote line in the header and the book the way Time & sales does. I did not trace how far the hub keeps it.

### REH-F6 (2) Settings goes behind the main window at the moment the first connection stands

- **Steps:** Start without a connection (client number taken until the final refusal). cmd+, > Connection, click Reconnect Now, wait 1.5 s, 'windows' with the hand.
- **Seen:** Seen twice in two tries. Before: 'Settings <- commands go here'. After: the main window is in front, Settings behind it. Log: connected 48.412, selection SPX to NVDA 48.508, 'view window from settings' 48.556. After a mere drop and reconnect Settings keeps the front.
- **Expected:** The window in which the person is working stays in front.
- **Where:** not found
- **Repair:** The store follows a didBecomeKey of the main window (AuxiliaryWindowHost.swift:205), so something makes it the key window while takeOverConnection runs (KeelStore.swift:777, just after chooseFirstSymbol at line 830). I did not find the caller, and an effect of the hidden hand is not ruled out: look once in the visible app or break on makeKeyWindow.

### REH-F7 (2) Lock screen at the start: sometimes the candles are cancelled while the account is read and never asked again

- **Steps:** A folder with a PIN and no caches/lock-bars.json, so the first start on a Gateway: open.sh mock-first-1 rehearse at 2026-12-22T10:30 and leave it locked. Not every time: 1 of 6 starts on the Gateway that I checked.
- **Seen:** Connected, the history allowance free, but the chart stayed empty for the 25 s and more that I watched. Log: bars for workspace.lock ended twice with CancellationError (0.356 s and 0.359 s) and no further question. In the other five starts a later question was sent. With the Gateway shut the lock screen is empty too and says nothing.
- **Expected:** The chart is asked again as soon as the connection stands.
- **Where:** Sources/KeelCore/Workspace/LockScreenViewModel.swift:481
- **Repair:** askAgainAfterRefusal asks again only for a reading with .error; a cancelled request leaves none. Ask again too when the connection has just come and no bars are there and none are on the way (guard isCurrent() in MarketHub.fetchBarSeries, MarketHub.swift:1899).

### REH-F8 (1) Kept candles of yesterday are marked 'Latest' while today's are still on the way

- **Steps:** Second start of a folder on the Gateway: open.sh mock-first-1 rehearse at 2026-12-22T11:04 ; unlock ; cmd+2 ; picture after 1.5 s. Longer with the Gateway shut.
- **Seen:** Header 184.27, chart 'Mon, Dec 21 7:55 PM ... C 178.39 Latest', no word that today is missing. Right a few seconds later here, but it lasts as long as the question for history waits.
- **Expected:** 'Latest' only for the candle of now; else a short note that today's candles are still coming.
- **Where:** Sources/KeelCore/ViewModels/TradeChartViewModel.swift:554
- **Repair:** Show 'Latest' only when the last bar belongs to the current interval, else the note for history that is still waiting. The line is where the readout is described, not a traced cause.

### REH-F9 (1) After a refused login to another account the title still shows the paper account of the last time

- **Steps:** Quit, then open the same folder with open.sh mock-first-2 rehearse at 2026-12-22T10:45 live.
- **Seen:** Title 'DU...0000 PAPER', below it 'Not connected. ... This IB Gateway is signed in to another account.'
- **Expected:** No account in the title, or marked as the last one, while the Gateway is known to be signed in to another.
- **Where:** not found
- **Repair:** While the problem is notPaper, leave the kept account out of the title.

### REH-F10 (1) A wrong entry in Host, Port or Client ID disappears with Return or Tab without a word

- **Steps:** cmd+, > Connection > IB Gateway; type 'my gateway' as host, '40x9' as port or 0 as client ID; Return or Tab.
- **Seen:** While typing there are a red border and the reason. With Return or Tab the old value stands there again and nothing tells it. The rows below also jump, because the help line changes its height.
- **Expected:** The entry stays with its reason, or a word says that the old value is kept.
- **Where:** Sources/KeelCore/Workspace/SettingsViewModel.swift:801
- **Repair:** Leave the refused text in the field with its error until it is changed or Esc is pressed, and reserve two lines for the help.

### REH-F11 (1) The banner 'View only' stands behind the one about the alerts of the demo market until that is dismissed

- **Steps:** Use DEMO, set an alert, quit, then open.sh mock-first-1 rehearse at 2026-12-22T10:30 and unlock.
- **Seen:** The first thing said on the first Gateway start is about alerts. That nothing can be sent appears only after Dismiss.
- **Expected:** View only first, or both.
- **Where:** not found
- **Repair:** Put the view-only banner before the note about the demo alerts.

### REH-F12 (1) Small wrong or awkward texts around the connection

- **Steps:** Settings > Connection with delayed indexes; Charts while history waits and with the Gateway shut; Settings and Trade with the Gateway shut.
- **Seen:** (a) The delayed row names 10089, 10090 while the Gateway sent 10168. (b) 'Waiting for IB history...' and 'Not connected to IB Gateway...' in the tiles of Charts are crossed by the dashed line, and the second is cut off. (c) Inside Settings the sentence says 'Check ... the port in Settings'. (d) 'Frozen' stands beside dashes that never had a value.
- **Expected:** The code that came, or none; text free of the line and short enough; no pointing to the page one is on; no 'Frozen' without a value.
- **Where:** Sources/KeelCore/Workspace/SettingsViewModel.swift:1174
- **Repair:** (a) text settings.data.delayed.help without numbers. (b) Do not draw the line of the previous close while a tile has no candles, and use a shorter sentence. (c), (d) small changes of text and condition.

### REH-F13 (1) Strategy with 100 shares says 'Buying power used $18,400' where the order window estimates 4,607 initial margin

- **Steps:** View only is enough: Portfolio > NVDA > Options, wait for the chain, click 'Buy 100 sh'. Compare with key b in a copy with 'orders'.
- **Seen:** Strategy: Buying power used $18,400, 'Margin: Keel estimate'. Order window for 100 NVDA at 184.28: initial margin +4,607.00, Keel estimate; the preview of the mock says +5,529.90.
- **Expected:** One estimate for the same 100 shares, or a label that says it is the full cost.
- **Where:** not found
- **Repair:** Use the estimate of the order window for the stock leg. Found in passing; belongs to the part on options.

### REH-F14 (1) Mock: the second account of a login gets the plain figures of the first one

- **Steps:** open.sh mock-first-2 new rehearse at 2026-12-22T10:30 two ; title > DU...0001.
- **Seen:** An account with 25,000 cash and no positions shows Leverage 2.12x; Cushion and DayTradesRemaining are those of the first account as well.
- **Expected:** Figures of its own.
- **Where:** Sources/KeelMock/MockGateway+Account.swift:116
- **Repair:** Keep account.plain for each account (also at lines 157 and 203); WireScenario+Rehearsal.swift:170 sets it once for the whole scenario.
- A fault of the mock, not of Keel.

## Portfolio, previews, History, cards

### REH-P17 (3) Preview of a short position: key B opens a SELL ticket and key S a BUY ticket

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; click the row TSM (short 150), key space, key b; key esc, key s; compare: preview closed, key b
- **Seen:** With the preview open B opens "Sell TSM" 100 and S opens "Buy TSM" 100 (log: addToPosition side sell on b, reducePosition side buy on s). The buttons say Add... B and Reduce... S. With the preview closed B on the same row opens "Buy TSM", and the menu Trade says Buy = B, Sell = S.
- **Expected:** One letter always means the same side: B buys, S sells, in every place
- **Where:** Sources/KeelCore/Peek/PeekPositionKinds.swift:475 and :483
- **Repair:** Swap the key caps for a short: Reduce... gets B, Add... gets S. The prototype has the same fault (design/mockup-src/inc/r13/kinds/position.js:75)

### REH-P1 (2) Show Order on a fill of another program opens the wrong order: another symbol's working order of TWS

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-portfolio-1 foreign SELL 100 QQQ 560; gateway.sh mock-portfolio-1 fill QQQ 536.10 (until full); select the QQQ fill, key space, tap Show Order
- **Seen:** The preview closes and the MSFT working order (Sell 40 MSFT 474.13, placed in TWS) is selected in Orders. Log: showOrderInPortfolio(orderId perm-100000, symbol QQQ).
- **Expected:** The order of this fill, or, when it has ended, its row under Done today; never an order of another symbol
- **Where:** Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift:859
- **Repair:** Match by permId when both have one, else by orderId AND clientId with orderId != 0; every order of TWS has orderId 0 and client 0, and order numbers of two API clients repeat too

### REH-P2 (2) The preview of a position promises that closing cancels an order of another program, which Keel cannot cancel

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; select MSFT in Positions, key space, look at the foot; then Close Position... for the review
- **Seen:** Foot of the preview: "Closing cancels Sell limit 474.13 x 40." The order is TWS's. The review of the close says the opposite and is right: "Closing leaves Sell limit 474.13 x 40 working. It was placed in another app".
- **Expected:** The preview says that the order of the other program stays and could sell again
- **Where:** Sources/KeelCore/Peek/PeekPositionKinds.swift:459
- **Repair:** Name in the sentence only orders Keel can cancel; for the others use the sentence of the review

### REH-P26 (2) Without a subscription for prices the head of the preview is written over: IB's refusal, Regular, bid x ask and Diluted cost lie on top of each other

- **Steps:** open.sh mock-portfolio-2 new rehearse noprices at 2026-12-22T10:30; first row NVDA, key space
- **Seen:** The line "Held 600 @ 176.20" is replaced by "IB Gateway does not send this (error 354: Requested market data is not subscribed)"; it runs under the chip Regular, the dashes of bid x ask and "Diluted cost", which reaches past the right edge. The head shows a dash for the price while the chart beside it says Last 183.86. A paper account without shared market data can look like this.
- **Expected:** Shares and average cost stay, the reason stands in a place of its own, short ("No live prices: not subscribed at IBKR")
- **Where:** not found (head line of the preview; text market.refusedWithCode, Sources/KeelCore/Resources/en.lproj/Localizable.strings:3440)
- **Repair:** Keep the line of the position; put the refusal into the foot or under the price, cut to the width

### REH-P20 (2) Preview of an option position: bid x ask, last, volume, open interest and the price to close stay a dash

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; SPY Jan 15 630 Call (or 620, or TSLA 335 Put), key space; Details; look again after two minutes
- **Seen:** "To buy back --", "Buy back at ask --", Contract: Bid x ask --, Last --, Volume --, Open interest --, for the 620 call still so after about two minutes, while row and head show the mark. The snapshots of the chain were answered (questions 1195 to 1203, 0.8 seconds). By the code and the log the chain then waits for the history question OPTION_IMPLIED_VOLATILITY 252 D (question 1204), which stood behind all others. NVDA's option, whose chain had come earlier, shows the values.
- **Expected:** Bid, ask, last and volume of the option's own quote at once: Keel has a line for it since the start
- **Where:** Sources/KeelCore/Peek/PeekPositionKinds.swift:584 and Sources/KeelIB/IBBroker+Reference.swift:366
- **Repair:** Take bid, ask, last and volume from the option's own line and the chain only for what that lacks; publish the chain before the history of the volatility has come

### REH-P18 (2) The live price is drawn into yesterday's last candle when today's candles are not there yet

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; look at Trade and a few previews until history waits; TSM row, Add...
- **Seen:** The chart of the order window shows "7:55 PM O 192.17 H 197.36 L 192.16 C 197.35 Latest": a single green candle of 5 dollars at 7:55 PM of the day before. The day's candles are missing and nothing says so.
- **Expected:** A gap or "Waiting for today's candles", and the live price only as the tag
- **Where:** not found (where the last price is folded into the last candle, probably Sources/KeelCore/Market/SeriesStore.swift)
- **Repair:** Fold a price only into the candle whose span holds the time of the price; otherwise start none

### REH-P19 (2) After Back to Today the chart of Trade ends on the evening before and calls it Latest

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; import a statement; History, a trade of a past day, key space, tap Replay This Moment; tap Back to Today; look again after 20 seconds
- **Seen:** The 5-minute chart ends Mon Dec 21 7:55 PM at 136.80 with the mark Latest, while the head says 141.14 at 10:44 AM. No word that candles are missing.
- **Expected:** The candles of today, or a line that says they are awaited; Latest only when it is
- **Where:** not found (live candles after a replay, Sources/KeelCore/Market)
- **Repair:** Ask the live candles of the symbol in front first (A82) and take away Latest while the last candle is older than its span

### REH-P21 (2) History shows the figures of one stock without saying of which, once the list of stocks is hidden

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; import a statement; History, click AMD in the list, then size 1000 640 (or key space on a trade at 1440)
- **Seen:** The list with the marked stock is gone; the tiles read Realized P&L +7,494.50, Trades 4, Diluted cost of 400, and the field Symbol is empty. It reads like the result of the whole account.
- **Expected:** The symbol in sight, with a way back to all
- **Where:** Sources/KeelApp/History/HistoryView.swift:405
- **Repair:** When showsStocks is false, put the chosen symbol into the field Symbol (with its x), or name it in front of the tiles

### REH-P3 (2) "Since 8:00 PM" in Details shows the regular range when the night candles are not there

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; NVDA, key space, Details; look again when the 5-minute candles are missing (preview opened while history waits)
- **Seen:** 177.49 - 185.03 at 10:31 (right, with the night) and 182.28 - 184.64 at 10:39 (the regular range) under the same label; the same for AMD later (140.64 - 141.70 twice)
- **Expected:** A dash or Waiting until the candles since 8 PM are there
- **Where:** Sources/KeelCore/Peek/PeekPositionKinds.swift:301 and Sources/KeelCore/Peek/PeekMarketAndNoticeKinds.swift:222
- **Repair:** No fallback to regLow/regHi: show the dash when b5 is empty

### REH-P4 (2) Bid, Ask, Day range, Volume and Realized today are a dash for every option row

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; Positions, Columns..., tick Bid, Ask, Day range, Volume, Realized today
- **Seen:** A dash for all options, though the preview of the NVDA option shows bid x ask 5.48 x 5.54 and volume 3,050. Sorting by these columns sorts the options by values that are not shown.
- **Expected:** The numbers of the option's own quote and of its P&L
- **Where:** Sources/KeelCore/ViewModels/PortfolioViewModel.swift:3001
- **Repair:** Drop the row.isOption dash and show row.bid and the others; check that the projection fills them from the option's own quote

### REH-P6 (2) Orders beside the docked preview at 1440 width: buttons and the price of the order are cut off

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; tap Orders, select an order, key space
- **Seen:** At the right "Modify..." and "Canc..." are cut; rows with the mark outside Keel read "Sell limit..." without their price; other texts end in "until 173.29 t". The same in Chinese and light (reading-orders.png).
- **Expected:** Price and both buttons readable at the usual window size, or another column gives way
- **Where:** not found (column widths beside the docked preview, Sources/KeelApp/Portfolio/PortfolioTableView.swift)
- **Repair:** Give the price priority over the mark, hide Distance or Placed first when the preview is docked

### REH-P5 (1) Maint. margin (Keel estimate) of the short call of a vertical is counted as if it stood alone

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; Positions, Columns..., tick Maint. margin (Keel estimate)
- **Seen:** SPY 630 C -5 shows 61,381 although 5 long 620 C and 200 shares cover it. The column adds up to about 191,000, IBKR says 115,985 for the account.
- **Expected:** 0 or the width of the spread at most, or a dash when Keel cannot tell
- **Where:** Sources/KeelDomain/Portfolio/PortfolioCalculator.swift:1075
- **Repair:** Net short options against long ones and held shares of the same underlying, or leave the cell empty for options

### REH-P7 (1) Details keeps its scroll position when the subject changes

- **Steps:** Preview on Details, scroll down, key down to the next row; and: click on "Diluted cost" in the head
- **Seen:** The new subject opens in the middle of its list; the click on Diluted cost opens Details at the old place, without the section in sight
- **Expected:** A new subject starts at the top; the click scrolls to its section
- **Where:** not found (PeekFactsAndDetailsView)
- **Repair:** Scroll to the top when the subject's id changes, and to the section on the click

### REH-P8 (1) Values in Details are cut

- **Steps:** NVDA, key space, Details; an option, Details
- **Seen:** "Next dividend 0.01 on Wed, Mar 10...", "Trading days left 17 today includ..."; in the head of an imported trade "Sep 15 9:31..."
- **Expected:** Full values, in two lines if need be
- **Where:** not found (PeekFactsAndDetailsView)
- **Repair:** Let a value wrap, or put the addition into its own row

### REH-P9 (1) Cancel All... is dimmed when the filtered symbol has no order left, though it cancels all orders of the account

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; click the chip of AAPL's order, cancel it, look at Cancel All...
- **Seen:** Dimmed, while five orders of other symbols work; with one AAPL order it is lit and cancels everything
- **Expected:** Lit as long as any order that Keel can cancel works
- **Where:** Sources/KeelCore/ViewModels/PortfolioViewModel.swift:3527
- **Repair:** Enable by the count of all working orders, not by the rows in view

### REH-P10 (1) Distance of a working option order is always a dash

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; Orders, NVDA Jan 15 192.5 C Sell limit 9.18
- **Seen:** A dash although the option is quoted
- **Expected:** Distance from the option's own price
- **Where:** Sources/KeelCore/ViewModels/PortfolioViewModel.swift:3628
- **Repair:** Use the quote of the option as for a stock; a dash only for combinations

### REH-P11 (1) The preview of an option position does not name its working order

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; NVDA Jan 15 192.5 Call, key space, Overview and Details
- **Seen:** The order Sell limit 9.18 x 3 is not mentioned, though the row shows its chip and the preview of a stock names it
- **Expected:** The same line as for a stock
- **Where:** Sources/KeelCore/Peek/PeekPositionKinds.swift (option position, line not found)
- **Repair:** Add the working orders of the contract as in the stock's preview

### REH-P12 (1) "Closest" of a working order counts prices at which it could not fill

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; Orders, an order for regular hours, key space
- **Seen:** "Closest 10.14 below, 9:05 PM" for an order that works in regular hours only; the NVDA stop shows 8:45 PM as the closest
- **Expected:** Only prices of the hours the order works in, since it was placed
- **Where:** Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift (line not found)
- **Repair:** Filter the candles by the hours of the order

### REH-P13 (1) A quantity with a fraction is cut in History

- **Steps:** file (a file of the test) key cmd+4; tap Import Statement...; tap Choose File...; look at KO
- **Seen:** "10.0..." for 10.0371 shares, twice, while the columns beside it have free room
- **Expected:** 10.0371
- **Where:** Sources/KeelApp/History/HistoryRowsTableView.swift:399
- **Repair:** Make the column Qty as wide as its longest value (52 is too narrow for a fraction)

### REH-P14 (1) Gallery and preview ask history for the same candles with different spans

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; tap Show as a gallery of tiles, wait for a tile, key space
- **Seen:** The preview says "Waiting for IB history..." for a symbol whose curve stands in the tile beside it; the two ask 6 D / 4 D against 4 D / 2 D of 5-minute bars. Tiles without history stay empty without a word.
- **Expected:** The preview starts with the candles that are there; a tile says that it waits
- **Where:** not found (candle requests of gallery and preview)
- **Repair:** One span for both, or serve the shorter one from the longer

### REH-P15 (1) Every cancel asks reqCompletedOrders twice within 0.3 seconds

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; cancel an order of Keel, look at the log
- **Seen:** Questions 406 and 407 with the same content
- **Expected:** One question
- **Where:** not found (completed orders after a status)
- **Repair:** Join questions for completed orders within a second

### REH-P22 (1) During a replay History leaves out today's fills but shows the trades after the replayed moment

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; with the statement imported, replay Sep 15, key cmd+4
- **Seen:** 17 trades, the last one of Dec 3; today's six are gone, those of October to December stay, and nothing says why the sums changed from 23 to 17 trades
- **Expected:** Either all or only those before the moment, and a word about it
- **Where:** not found (shown fills, Sources/KeelCore/History/HistoryPage.swift)
- **Repair:** Show today's fills also during the replay of a past day, or end at the replayed moment and say so

### REH-P23 (1) Replay of a past day: the order book says "As of Tue, Sep 15, 9:31 AM ET" above the book of today

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; replay a past day on Trade, tab Book
- **Seen:** The head reads As of Tue, Sep 15, the line under it "Keel does not record the book. This is today's."
- **Expected:** Only the second
- **Where:** not found (head of the order book on Trade)
- **Repair:** No As of over the book during the replay of a past day

### REH-P24 (1) The share of a net liquidation below zero reads 0.0%

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-portfolio-1 account NetLiquidation 90000, gateway.sh mock-portfolio-1 fill NVDA 9.30 (net liquidation goes below zero), then any order window
- **Seen:** "$19,735.00, 0.0% of net liquidation"
- **Expected:** A dash
- **Where:** Sources/KeelCore/Trading/OrderTicketPresentation.swift:704
- **Repair:** A dash when net liquidation is not above zero

### REH-P16 (1) What-if answers of the mock keep the margin of the start

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; foreign SELL 100 QQQ 560, fill it, then review an order
- **Seen:** Before: initial margin 155,233.86 while the account says 139,081.17
- **Expected:** The same figure as the account
- **Where:** not found (what-if answer of the mock gateway)
- **Repair:** Take the figures of now
- A fault of the mock, not of Keel.

### REH-P25 (1) Gaps in History are counted with the clock of the Mac, not with that of the copy

- **Steps:** open.sh mock-portfolio-1 new rehearse orders at 2026-12-22T10:30; import a statement until Dec 21
- **Seen:** "Dec 22 is not imported yet." while Dec 22 is today in the copy
- **Expected:** No gap for the running day
- **Where:** Sources/KeelApp/AppDelegate.swift:237
- **Repair:** Hand the clock of the rehearsal to DiskStore; no fault for the owner, only for copies with a time of their own
- A fault of the mock, not of Keel.

## Orders

### REH-O1 (3) Close Position sends a limit that stood still since the review opened, takes the stop away first, and says nothing when the close does not fill

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Portfolio, click NVDA (600 shares, sell stop 173.29 beside it), Close…; wait some seconds or `gateway.sh mock-orders-1 price NVDA 183.40`; tick the boxes, Confirm. Without touching anything: SPY, Close… shows limit 613.52 against a bid of 613.46 after one second
- **Seen:** Review 'Sell 621 NVDA, limit 184.67' keeps the bid of the moment it opened (184.67) although the header beside it shows 184.59 and then 183.40. Confirm cancels the stop 173.29 x 596 and all other orders, then sends the limit 184.67, 1.27 above the market. It stays working; 621 shares stand without any stop. The line on top only says 'Sent to IBKR: Sell 621 NVDA, limit 184.67'.
- **Expected:** A close is meant to end the position. The price follows the bid (ask when buying back) until Confirm, or the review says that the limit is no longer reachable ('above the bid 183.40: it will wait, and your stop is gone') with a tick; after the send a word that the position has no stop until the order fills.
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:269-276
- **Repair:** Set the limit again from the live bid/ask while the closing review is open (and at Confirm), and add a warning when a closing limit is not marketable; say in the note after sending that the protective order was cancelled

### REH-O2 (2) A change of an order is announced with the words of a new order

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Orders, a working limit order, Modify…, other price, Review Change, Confirm; or drag its line on the chart
- **Seen:** 'Sent to IBKR: Buy 50 AMD, limit 140.10, …', the same sentence as for a new order; it reads as if a second order had gone out
- **Expected:** A sentence of its own, for example 'Changed at IBKR: Buy 50 AMD, limit 140.50 → 140.10'
- **Where:** Sources/KeelCore/Trading/SentOrderNote.swift:5; Sources/KeelCore/Trading/OrderReviewViewModel.swift:690 (review.sent)
- **Repair:** A case for changes in SentOrderNote and a string of its own in both languages

### REH-O3 (2) Keel's own warning about the size of stop and target is titled 'message from IBKR' and is easily missed

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; AMD: buy 89 limit with stop and target, then Modify… the entry to 50 and confirm
- **Seen:** Stop and target stay for 89. Only a line in the bell says so, titled 'Buy limit 140.10 × 50 AMD: message from IBKR' although Keel wrote it; no banner, not among Needs Action. After the entry filled with 50 the sell orders for 89 stand there without another word (39 more than bought).
- **Expected:** Title says it is Keel's; a banner; Needs Action until the sizes agree; a word when the entry has filled
- **Where:** Sources/KeelCore/Trading/OrderAnswers.swift:374; Sources/KeelCore/Resources/en.lproj/Localizable.strings:3803, 4580
- **Repair:** Own title for Keel's facts, raise it as needing action, check once more on the fill

### REH-O4 (2) Preview of a waiting order: 'closest 2.97 above' is wrong in side and in time

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; send Buy 103 AMD limit 135.56 (24/7), Orders, Space on the row
- **Seen:** 'closest 2.97 above' while that price was 2.97 BELOW the limit, at 8:40 PM, before the order existed and outside its hours
- **Expected:** Signed distance, only prices since the order was placed and inside its hours; else leave the line out
- **Where:** Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift:117-126, 191, 415-421
- **Repair:** Do not take abs(); filter the samples by the order's time and hours

### REH-O5 (1) On-close, on-open and conditional orders are said to be 'Working now' in form and review

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; order window NVDA, type Market on Close or Limit on Close (then on Open), Review…; or More from IB, Condition SPY above 620
- **Seen:** 'Working now. Ends at 4:00 PM ET.' for MOC/LOC though it waits for the closing auction (the Orders tab says that rightly). For MOO/LOO the time bar marks today's regular hours although the order works only tomorrow at 9:30. With 'only if SPY is above 620' the form says 'Working now. Ends at 8:00 PM ET.' as long as no time is set.
- **Expected:** 'Waits for the closing auction (4:00 PM ET).' and the bar marked at the auction; 'Waits for SPY above 620.00'
- **Where:** Sources/KeelDomain/Hours/SessionSchedule.swift:1349, 1376; Sources/KeelDomain/Orders/OrderSentences.swift:1506
- **Repair:** Let the sentence of the hours know auctions and conditions; the Orders tab has the right text for the auctions

### REH-O6 (1) Orders list drops the columns Distance, TIF and Hours as soon as one long order name is in it

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; send Buy NVDA trailing stop limit (its name is long), look at Portfolio, Orders; cancel it and look again
- **Seen:** TIF and Hours (EXT, 24/7) are gone for ALL orders while the long text is there, and nothing says so; on the Trade chart Extended has '· EXT' but 24/7 has no mark, and the chart in the order window has none at all
- **Expected:** TIF and Hours stay; the long name is shortened with a help tag. The mark for 24/7 on the chart too
- **Where:** Sources/KeelApp/Portfolio/PortfolioTableView.swift (column layout, line not found); Sources/KeelCore/Trading/TradingPhrases.swift:525; Sources/KeelDomain/Hours/SessionSchedule.swift:172
- **Repair:** Limit the width of the Order column instead of dropping columns; extSuffix for 24/7

### REH-O7 (1) 'Good till date' in the preview panel without the date

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; send a GTD order until Dec 30, Orders, Space on the row
- **Seen:** Header and 'Time in force' say 'Good till date' and nothing more
- **Expected:** 'Good till Dec 30, 4:00 PM ET'
- **Where:** Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift:369, 502, 1124, 1155
- **Repair:** Add goodTillDate to both texts

### REH-O8 (1) An order that was really sent and refused stands in the review as a refused preview

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; `gateway.sh mock-orders-1 refuse 201 "Order rejected - reason:…"` after the preview has come, Confirm
- **Seen:** The refusal stands under the head 'IB preview' with 'This order cannot be sent.'; it was sent and IBKR refused it. For code 103 the text is only 'Duplicate order id', although Review again would work.
- **Expected:** 'IBKR refused the order' as the head, without 'cannot be sent'; for 103 'Review it again: Keel takes a new number'
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:1150
- **Repair:** Choose the head by whether the order had been sent; a text of Keel's for 103

### REH-O9 (2) A refusal that comes as status Inactive with a warning code is told as 'IBKR gave no reason' / 'IBKR says: Rejected.'

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; `gateway.sh mock-orders-1 refuse 399 "Order Message: BUY 7 QQQ … Warning: your order will not be placed at the exchange until …"` (or 2109) after the preview, Confirm
- **Seen:** Review after 3 s: 'Rejected by IBKR: IBKR gave no reason.'; banner '… IBKR says: Rejected.' IBKR's words had arrived; they stand only in a separate notification 'message from IBKR'. (That IBKR sets an order inactive with these codes is the mock's doing; a real one may use others.)
- **Expected:** The last words IBKR sent for this order stand in the review, the banner and the row
- **Where:** Sources/KeelCore/Trading/SentOrderNote.swift:70-71; Sources/KeelCore/ViewModels/PortfolioViewModel.swift:4291
- **Repair:** Keep the last notice for the order id and use it as the reason when the status ends in Inactive

### REH-O10 (2) Marks of the time line lie in the future

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; send some twenty orders, look at the strip under the chart in Trade
- **Seen:** Every placed order is a red square. The marks are pushed apart: after some forty orders they fill the whole strip from 8 PM to 8 PM, more than half of them right of 'now' (10:54 AM), as if they were still to come; none stands at its time any more.
- **Expected:** Each mark at its time; marks of the same minutes joined into one ('12 orders'); none right of now; a placed order is not red
- **Where:** not found (day strip under the Trade chart, perhaps Sources/KeelUI/Chart/ChartOverlays.swift)
- **Repair:** Join marks that would overlap; never move one past now

### REH-O11 (1) Order tags cover the candles

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; ten or more working orders in one stock, open the order window
- **Seen:** The tags of the working orders cover the right half of the small chart, one below the other; the draft's own tag stands among them
- **Expected:** Only the draft and the nearest one or two orders have a text, the others a line
- **Where:** not found (chart overlays, perhaps Sources/KeelUI/Chart/ChartOverlays.swift)
- **Repair:** Shorten to price only from the fourth tag on in the small chart

### REH-O12 (1) VoiceOver finds the menu 'Order type' without its entries

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; open the order window, order type menu, `ax`
- **Seen:** Menu 'Order type' has no children
- **Expected:** 18 entries with their names
- **Where:** not found
- **Repair:** Give the menu's items as accessibility children

### REH-O13 (1) The draft of a buy stands in red on the Trade chart

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; order window, Buy, Market if Touched below the market, look at the chart behind the window
- **Seen:** 'Buy if touched …' in red like a sell or stop
- **Expected:** Colour of the side
- **Where:** not found
- **Repair:** Colour by side, not by position of the trigger

### REH-O14 (1) In the review 'Now: midpoint 183.875' and the tags 'Market ≈' stand still

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; review a midpoint or market order, wait 20 s in a lively market
- **Seen:** The header follows the quote, the row 'Now: …' and the tag in the chart keep the value of the opening
- **Expected:** They follow, or say the time they were read
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift (line not found)
- **Repair:** Rebuild the row and tag with each quote

### REH-O15 (1) Risk $ without a stop says the same three times

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; order window, Size in Risk $, no stop
- **Seen:** Two red lines in the form and the same once more at the foot
- **Expected:** One line
- **Where:** not found
- **Repair:** Leave the text at the field

### REH-O16 (1) 'Margin outside regular hours (IBKR estimate)' promises a value that never comes

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; order window and review with Extended hours
- **Seen:** Form: 'In the review. IBKR sends it with the preview.' Review: '— IBKR sent none', and once more 'IBKR sent no outside-hours margin for this order.' IBKR has not sent these fields so far (GATEWAY-FACTS). With stop and target the label is cut off.
- **Expected:** The line only when IBKR sends a value
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:1171
- **Repair:** Leave the cell out while it is empty

### REH-O17 (1) Buttons in a selected row lie over its text

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Portfolio, Orders, click a filled row; with the preview docked click a working row
- **Seen:** 'Replay This Moment' covers the time of the fill (only a '1' is left); with the docked preview 'Modify…' is cut off
- **Expected:** The time stays readable
- **Where:** Sources/KeelApp/Portfolio/PortfolioTableView.swift:3069, 3203
- **Repair:** Use the chart symbol alone as in working rows

### REH-O18 (2) IBKR's routine note 'If your order is not immediately executable…' must be ticked for every option order

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; any order in an option (all ten types, market orders too), a spread, MOO, LOO, MOC, LOC; Review…
- **Seen:** Each of twelve option orders needed the tick, also a market order that filled at once. The real Gateway sends this note for every order that cannot execute at once: regular hours at night, an option, a spread (GATEWAY-FACTS line 73). Whoever ticks the same box each time will tick the one that matters too.
- **Expected:** Shown, without a tick, for a routine note
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:497-501
- **Repair:** mustTick false for this known text; show it as a quiet line

### REH-O19 (1) mock: buy TRAIL MIT has its trigger above the market

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; NVDA buy trailing market if touched 1.84
- **Seen:** The mock sends trailStopPrice 185.20 (above); a buy if touched waits below, so Keel shows 'trigger now 185.20'
- **Expected:** Below the market by the trail
- **Where:** Sources/KeelMock/WireOrderBookEngine.swift:246, 755
- **Repair:** Turn the sign for MIT
- A fault of the mock, not of Keel.

### REH-O20 (1) mock: the margins 'Before' of the preview never move

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; previews over 20 minutes against the account's Initial margin
- **Seen:** Before 155,233.86 for the whole run while the account said 157,009.89 to 163,028.04
- **Expected:** The account's present figure
- **Where:** not found (what-if answer in Sources/KeelMock)
- **Repair:** Take the live figure
- A fault of the mock, not of Keel.

### REH-O21 (3) Selling held shares with stop and target attaches standing BUY orders, silently when the setting is on

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Settings > Trading > 'Attach a stop and a target to new orders' on; Portfolio, SPY (200 held), Reduce…, Review…. Also without the setting: Sell window, switch 'Stop and target' on. Seen up to the review, not sent
- **Seen:** Sell 100 of 200 held SPY carries 'Buy stop 625.49, then limit 625.49 and Buy limit 588.70', good till cancelled. No warning, no tick, Confirm is ready. The window calls them 'Loss at the stop -$1,226' and 'Gain at the target +$2,453' although no short position arises: afterwards 100 shares are held and one of the two orders buys 100 back, days later perhaps.
- **Expected:** No bracket by default on an order that reduces or closes a position (Close Position does it right); switched on by hand it says that the attached orders buy the shares back
- **Where:** Sources/KeelCore/Trading/OrderTicketViewModel.swift:113-121 (only the order type is asked, not whether it reduces); reason text at :552
- **Repair:** In freshDraft attach only when the side opens or adds (compare with heldQuantity); give bracketReason a text for reducing orders; the same when the side is switched in the window

### REH-O22 (2) A conditional or timed order stands as plain 'Working' in Orders

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Buy 5 QQQ limit 515, extended, More from IB: Good after 14:30, Condition SPY above 620, Show only 2; Confirm; Portfolio, Orders
- **Seen:** Row: 'Buy limit 515.00 … Working'. Nothing says that it waits until 2:30 PM and for SPY above 620. The preview panel shows the whole sentence and right below it 'Working now. Ends at 8:00 PM ET.', badge 'Working'.
- **Expected:** 'Waits for SPY above 620.00 and 2:30 PM ET' in the row, the badge and the panel
- **Where:** Sources/KeelCore/ViewModels/PortfolioViewModel.swift (state text, line not found); Sources/KeelDomain/Hours/SessionSchedule.swift:1349
- **Repair:** Build the state from the order's goodAfterTime and conditions as the review does

### REH-O23 (2) After a restart an order that was confirmed but not answered is hardly told, or not at all

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Buy 21 AMD limit 130, Review, `gateway.sh mock-orders-1 sleep`, Confirm, end Keel at once (quit.sh); open again without new. The same with menu Keel > Quit Keel
- **Seen:** Ended hard: at the next start nothing at all, no line in the bell, nothing in the Orders tab. Quit normally while 'Sending…' stands there: Keel closes without asking; at the next start only the bell says 'An order did not reach IBKR', without saying which one; a click on it closes the bell and shows nothing (the text with the order stands only in the full notifications page). No order went out twice.
- **Expected:** The order is written down before it is sent; at the next start a banner names it: 'Buy 22 AMD, limit 129.00 did not reach IBKR' or 'is working'
- **Where:** Sources/KeelApp/AppDelegate.swift:341; Sources/KeelCore/KeelStore.swift:3526; Sources/KeelCore/Resources/en.lproj/Localizable.strings:3530
- **Repair:** Write the pending order to disk before placeOrder, take it off with the answer, resolve it after the first list of open orders; put the order's sentence into the title; ask before quitting while an order is being sent

### REH-O24 (2) Exercise… always takes all contracts

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Portfolio, right click on a held call, Exercise…
- **Seen:** 'Exercise 60 NVDA Jan 15 192.5 C: buys 6,000 NVDA', cash falls by $1,155,000 with a buying power of 343,785; the number cannot be changed and nothing says that the money is not there. 'IB preview · Commission Est. $0.00' although IBKR was never asked. There is no place for 'let it expire' (lapse).
- **Expected:** A field for the number of contracts, a warning when the cash falls below the buying power, 'Keel estimate' instead of 'IB preview'
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:322-347 (quantity is there, nobody passes it), 400-404
- **Repair:** Pass a quantity from a field in the review; compare the cost with buying power; label by origin

### REH-O25 (2) A price ten times off needs no tick

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Buy 5 QQQ, limit typed 5180 instead of 518, Review…
- **Seen:** 'Limit is 865.0% through the market: it would fill at once near 536.79.' stands there as a quiet line and Confirm is ready, while routine notes need a tick
- **Expected:** From some 10 % on a tick is needed
- **Where:** Sources/KeelDomain/Orders/TicketCalculator.swift:941-951
- **Repair:** mustTick when the share is above a limit

### REH-O26 (2) Opening an option chain breaks IB's limit of 50 messages a second

- **Steps:** open.sh mock-orders-1 rehearse at 2026-12-22T11:20 orders; Portfolio, SPY, Options; then `gateway.sh mock-orders-1 faults` and `messages`
- **Seen:** Twelve times code 100 'Max rate of messages per second has been exceeded'; the mock counted 62 in one second. Keel sent 41 at 11:21:17.8 and 17 more exactly one second later, so what arrives a little late falls into the same second. A real Gateway may end the connection for this. Seen once, with a load of the Mac of about 50.
- **Expected:** Never more than 50 in any second at the other end
- **Where:** Sources/KeelIB/PacingScheduler.swift:49, 300-313, 554-565
- **Repair:** Window of 1.2 s, or spread the 45 over the second (one every 22 ms)

### REH-O27 (2) 'Buying power used $0' for strategies that cost money

- **Steps:** open.sh mock-orders-1 rehearse at 2026-12-22T11:20 orders; SPY, Options, Long call (net debit $508) or Bull call spread ($327)
- **Seen:** 'Buying power used $0' beside 'Net debit $327'; Keel takes only the change of the initial margin from the preview, which the mock gives as 0 for a debit (what the real Gateway gives here was not compared)
- **Expected:** At least the debit: change of margin plus fall of equity with loan
- **Where:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:775
- **Repair:** initMarginChange minus equityWithLoanChange

### REH-O28 (1) The strategy panel names a Gateway version: 'IB margin preview (IB Gateway 10.53+)'

- **Steps:** open.sh mock-orders-1 rehearse at 2026-12-22T11:20 orders; SPY, Options, Bull call spread
- **Seen:** The line stands under a preview that has just worked; the owner's Gateway is 10.50, which gave a vertical spread its margin too (GATEWAY-FACTS line 75)
- **Expected:** 'Margin: IB preview'
- **Where:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:805; Sources/KeelCore/Resources/en.lproj/Localizable.strings:1906
- **Repair:** Drop the version from the text

### REH-O29 (1) 10.5 shares becomes 10 without a word

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; order window, quantity field, type 10.5, Tab
- **Seen:** The field shows 10, no note (a price is rounded with a note)
- **Expected:** 'Whole shares only: 10'
- **Where:** not found (quantity field of the order window)
- **Repair:** The same note as for prices

### REH-O30 (1) 'Placed: Not in the record' for an order Keel sent itself half a minute ago

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; send an order, Portfolio, Orders, Space, Details
- **Seen:** 'Placed Not in the record'
- **Expected:** The time Keel sent it, 'Placed 10:56 AM'
- **Where:** Sources/KeelCore/Resources/en.lproj/Localizable.strings:3103-3104
- **Repair:** Keep the time of sending by order id

### REH-O31 (1) Notes on top stay when they are no longer true

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; cancel an order that has just filled, then Cancel All
- **Seen:** 'Not cancelled: Buy limit 518.00 × 9 QQQ had filled already.' still stands there after Cancel All took off twelve orders; Cancel All itself says nothing
- **Expected:** '12 orders cancelled' takes its place
- **Where:** Sources/KeelCore/Trading/KeelStoreTrading.swift:432 (postTradingNote)
- **Repair:** Post a note when Cancel All is done

### REH-O32 (1) Cancel All asks twice

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Orders, Cancel All…
- **Seen:** First 'Keep / Cancel 15 Orders?' in the bar, then a dialog 'Cancel all 14 working orders?' with the same question
- **Expected:** One question; the dialog has the better words (it says orders of other apps are included)
- **Where:** not found (Cancel All control in Sources/KeelApp/Portfolio)
- **Repair:** Open the dialog at once

### REH-O33 (1) Closing with many orders in the same stock needs one tick for each

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; 17 working NVDA orders, Close…
- **Seen:** 18 boxes; the buy orders of the same stock are cancelled too; all orders are listed twice
- **Expected:** One box for all with the list above it, the protective stop named first
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift (warnings of the closing review, line not found)
- **Repair:** Join them

### REH-O34 (1) Stops and trails proposed for options are as narrow as the spread

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Add… on the NVDA call, Stop or Trailing Stop
- **Seen:** Proposed 1 % away: stop 5.63 at 5.57, trail 0.06 with a spread of 0.06; two of four filled within seconds
- **Expected:** A distance that fits options, for example 10 %, or an empty field
- **Where:** not found (default levels in TicketCalculator)
- **Repair:** Own default for options

### REH-O35 (1) Buttons move away when a line of text appears

- **Steps:** open.sh mock-orders-1 new rehearse at 2026-12-22T10:30 orders; Modify… popover: type a price; condition popover: type a price
- **Seen:** Review… and Done jump down by 16 to 18 points as soon as the sentence comes; a click at the old place hits nothing. The popover's second line is cut off ('not before…').
- **Expected:** Room for the line from the start
- **Where:** not found
- **Repair:** Reserve the height

## Trade

### REH-T1 (3) Past days have no overnight, pre-market or after hours: the chart does not shade them, and a replay calls the close of the day before 'Close 4:00 PM' and the after hours 'Closed'

- **Steps:** open.sh mock-trade-1 new rehearse at 2026-12-22T10:30; key cmd+2; click 416 176 (1h) and look at Mon Dec 21; click 379 176, scroll 700 380 6000 0; click 299 568 (replay of Mon Dec 21). Also at 2026-12-22T19:57:30: wait for 8:01 PM, 1h, then the replay of Dec 22
- **Seen:** 1h: the weekend and Dec 22 are shaded, 9 PM to 9:30 AM of Dec 21 is not. 15m scrolled back: no shade and no label. The replay of Dec 21 opens at 4:00 PM with 'Close 4:00 PM 183.96 · Closed 178.39 −3.03%'. 183.96 is the close of the day before, 178.39 is the close of that day, and the session is After-hours, not Closed. The replay of Dec 22 does the same (Close 178.39, Closed 183.97). From 8:00 PM on the day that has just ended loses its shades too. In the copies of Dec 26 and 28 the days Dec 23 and 24 were right; I did not trace why.
- **Expected:** Every trade date is shaded like today, and at 4 PM the close of that day stands there with After-hours
- **Where:** Sources/KeelDomain/Hours/SessionSchedule.swift:588 (from Sources/KeelIB/IBClient.swift:2140)
- **Repair:** The hours of the past 35 days are asked with useRTH=1, and their 9:30 to 16:00 is stored as the whole tradingIntervals of the day, so session(wallTime:) says .closed for everything else. Do not take tradingIntervals from an answer for regular hours: leave them to the defaults, or use an answer with useRTH=0.

### REH-T2 (2) Whoever pages back does not see which year (daily and longer) or which day (minutes) the chart shows

- **Steps:** mock-trade-1 at 2026-12-22T10:30; 1D, scroll 700 380 9000 0 five times, hover a candle; 15m, scroll 700 380 6000 0; More > Qtr, Yr
- **Seen:** Daily: axis Dec 1, Jan 3, Feb 1; at the pointer 'Thu, Feb 24', nowhere a year (it is 2022). 15m: only times on the axis as long as no change of day is in view, while the line above still says 'Tue, Dec 22' and Latest. A year candle is called 'Wed, Jan 31', a quarter 'Tue, Jan 31', a month 'Thu, Aug 31'. The only ways back to the newest candle that I found are scrolling and changing the interval.
- **Expected:** The year with January and in the date at the pointer; a date at the left end of the axis when the first candle is not of today; '2023' or 'Q1 2023' for long candles
- **Where:** Sources/KeelDomain/Charts/ChartFrame.swift:2087 (nonIntradayLabel) and :2167
- **Repair:** nonIntradayLabel with the year when it differs from this year or changes; the first tick of an intraday axis carries the date; the line above uses the same text

### REH-T3 (2) Moving averages begin only 20 or 50 candles after the left edge although the earlier candles are loaded; MA 200 is not drawn at all on 5m

- **Steps:** mock-trade-1 at 2026-12-22T10:30; 15m or 1h for the first time; Extended Hours off (click 845 176), 5m; tap Indicators, MA 200
- **Seen:** 1h: MA 20 begins in the middle, MA 50 at the last ten candles, although 715 candles had come. After one scroll to the left both are whole. 5m with regular hours only at 10:35 AM: no average at all. MA 200 ticked at 5m: no line, no number and no reason; it appears only after paging back.
- **Expected:** Averages over the whole chart from the start; the candles before are loaded for exactly that (warmUpCount)
- **Where:** Sources/KeelCore/ViewModels/ChartSeries.swift:87-105 (shownBars); Sources/KeelCore/ViewModels/TradeChartViewModel.swift:2345
- **Repair:** Reckon the averages over the loaded candles and cut to the shown ones afterwards

### REH-T4 (2) On daily and longer charts the tags of average cost and orders lie over the newest candles

- **Steps:** mock-trade-1 at 2026-12-22T10:30; NVDA (600 held, stop 173.29); click 449 176 (1D); also 1W, Mo
- **Seen:** 'Avg 176.20 · 600' and 'Sell stop 173.29 × 600' cover the candles from Dec 1 to today; the last candle cannot be seen. A tag that has moved aside stands at another price than its line and has no arrow (1h, Dec 22 11:30 PM: line at 176.20, tag beside about 177.60).
- **Expected:** The newest candles stay in sight, and a moved tag still points to its line
- **Where:** not found (probably Sources/KeelUI/Chart/ChartOverlays.swift)
- **Repair:** Keep room at the right of the last candle for the tags, or put them at the left edge when candles lie under them; a short leader line to the price

### REH-T5 (2) The countdown in the price tag is wrong on 1h and 4h candles during regular hours: 51 minutes where 21 are left

- **Steps:** mock-trade-1 at 2026-12-22T10:30; key cmd+2; click 416 176 (1h); click 500 176, click 642 390 (4h); then week, month, quarter, year
- **Seen:** 10:38 AM, candle of 10:00: '51:34' (21:34 is right). The 4h candle of 7:00 AM: '2:51:56', which would end at 1:30 PM. Week, month, quarter and year candles count to 4:00 PM of today ('5h 22m').
- **Expected:** The time until this candle ends; for week and longer none, or the days
- **Where:** Sources/KeelDomain/Charts/ChartFrame.swift:1496-1498 (and 1487)
- **Repair:** Count from the time of the last candle plus its length, cut at the end of the session, not from 9:30; no countdown for candles longer than a day

### REH-T6 (2) Every start of a replay and every Back to Today asks 20 to 40 history questions again that Keel mostly holds; until they are answered price, range, volume and the strip are dashes

- **Steps:** mock-trade-1 at 2026-12-28T10:40; drag 824 568 800 568; tap Back to Today; drag 824 568 805 568; look after 2, 8, 20 and 60 s; log: question asked and waiting
- **Seen:** A replay of today asks 1-minute candles of today for the held stocks, the list and the four indexes, though live lines with the same candles are open. Back to Today opens these lines again (2 D to 4 D). In the second and later replays the head 'AMD — —', the strip, range and volume are dashes; in the last one still after about a minute. The chart, its price tag and the P&L beside them are filled. 31 questions stand still behind Keel's own ceiling and are given up on return. The symbol in front ranks as out of sight.
- **Expected:** The replay of today takes the candles Keel holds and asks only what is missing; the symbol in front first; the head shows the close of the candle in the chart
- **Where:** Sources/KeelCore/KeelStore+MarketNeeds.swift:17 and 149-156 (surface store.past); Sources/KeelCore/KeelStore+Replay.swift (replayQuote)
- **Repair:** Serve store.past from the running live series; rank the shown symbol and the strip as in sight; keep the live lines while today is replayed

### REH-T7 (2) Adding symbols to a list quickly: Return before IBKR has answered does nothing, and the next symbol is glued to the first

- **Steps:** mock-trade-1; click 246 206; type IWM, key return; half a second later type KO, key return, type BRK.B, key return, type JPM, key return
- **Seen:** The field holds 'IWMKOBRK.BJPM', then 'Searching IB...', later 'No stock, ETF or index matches'. Log: commit-watchlist-add-symbol refused, 'nothing to take, or IBKR has not answered yet'. Nothing on the screen says that Return was not taken.
- **Expected:** Return takes what stands there, empties the field and adds the symbol when the answer comes, or says that there is none
- **Where:** Sources/KeelCore/ViewModels/WatchlistViewModel.swift:860
- **Repair:** Keep the text of the Return as a waiting entry, clear the field, and add it on the answer

### REH-T8 (2) Before and after regular hours Bid × Ask and Range take turns in the head: bid and ask vanish as soon as the sizes need more room; in a narrow window they are missing in regular hours too

- **Steps:** open.sh mock-trade-1 rehearse at 2026-12-22T19:57:30 (or 16:20); key cmd+2; a shot every ten seconds at 1440 x 900; size 1024 700
- **Seen:** 7:58:43 PM: 'Bid × Ask 184.16 × 184.17 6 × 3' and no range. 7:58:54 PM: no bid and ask, in the same place 'Range 180.55 – 185.19'. The same at 4:20 PM. SMCI in the pre-market showed no bid and ask in any of my pictures. Volume did not appear in these hours. At 1024 x 700 at 10:50 AM: 'INTC 24.24 +0.44 +1.85% Range 24.10 – 24.31'.
- **Expected:** Bid and ask always stand there; what has no room (sizes, range, volume) goes in a fixed order and does not come and go with each tick
- **Where:** Sources/KeelApp/Trade/ChartToolbarView.swift:700-735 (putFigure)
- **Repair:** Put a figure without its sizes when it does not fit; stop after the first one that is left out; measure with the widest sizes; shorten the company name before bid and ask

### REH-T9 (1) The gallery says 'Return opens it on Trade', but Return does nothing until a tile has been clicked

- **Steps:** mock-trade-1 with a list of eight; click 224 206; key space, key esc, key return
- **Seen:** KO is outlined, Space opens and closes its preview, Return does nothing. After a click on a tile Return opens it.
- **Expected:** The gallery takes the keyboard when it opens
- **Where:** not found (first responder of TradeGalleryTilesView in Sources/KeelApp/Trade after set-display-mode)
- **Repair:** Make TradeGalleryTilesView the first responder when the gallery is shown and after the preview closes

### REH-T10 (2) Tiles of the gallery draw an earlier day as if it were today while the new candles are awaited

- **Steps:** mock-trade-1 at 2026-12-28T10:40 after the steps of trade-16; click 224 206; compare with key cmd+3
- **Seen:** 10:45 AM: SPY +1.15% over a line that ends flat on the previous close, which is the line of Dec 24. The same tile on Charts says 'Waiting for IB history... Candles until Thu, Dec 24.'; the gallery of Trade says nothing. In an earlier copy QQQ (+1.75%) and IWM (+1.20%) had another line for more than ten seconds.
- **Expected:** No line, a dimmed one, or the note of the page Charts until candles of today are there
- **Where:** Sources/KeelCore/ViewModels/TradeChartViewModel.swift, buildTradeGallery, from line 3346 (sparkline from galleryBars)
- **Repair:** Use only candles of the shown trade date in a tile, or give the tile the note that the tiles of Charts have

### REH-T11 (1) 'IBKR's history is not answering. Candles until Tue, Dec 22.' names today; the card of a measurement covers the sentence

- **Steps:** SPY 5m at 2026-12-22T10:50 while history does not answer (here a very busy Mac; gateway.sh NAME history off should do the same); tap Measure, click 694 234, drag 800 300 900 420
- **Seen:** The candles stop at 10:50 AM and the head goes on (614.13 against C 614.18, later 613.44). The note names only the date of today. With a measurement the card stands over the first half of the sentence.
- **Expected:** 'Candles until 10:50 AM' when they are of today; the note beside or above the card
- **Where:** Sources/KeelCore/Resources/en.lproj/Localizable.strings:3754 and 4622 (chart.note.historySilent, historyWaiting)
- **Repair:** Give the time instead of the date when the last candle is of today; move the note when a card is shown

### REH-T12 (2) A halted stock is marked only in the title of Time & sales: nothing in the head, the chart or the order book says that it is halted

- **Steps:** mock-trade-1 at 2026-12-22T08:05; gateway.sh mock-trade-1 halt SMCI; key cmd+k, type SMCI, key return; tab Book
- **Seen:** A red tag 'Halted (IB flag)' beside 'Time & sales', far below the price. Head, chart and order book look like a running market. By the code this title is the only place on Trade that reads the flag, so with News, Facts or Activity open there is no sign; I did not open those tabs during the halt.
- **Expected:** The tag beside the price in the head, whichever tab is open
- **Where:** Sources/KeelApp/Trade/OrderBookAndTapeView.swift:696
- **Repair:** Give the chart head (ChartToolbarView, where the tags Delayed and Closed are drawn) the tag of the halt as well

### REH-T13 (2) The gallery of 'Held' has another order in each copy and leaves out what is held only as an option

- **Steps:** mock-trade-1; click 40 206, click 60 274 (Held); click 224 206; the same in another copy; then the list All
- **Seen:** Side bar 9 symbols (NVDA, AAPL, MSFT ... TSLA). Gallery 'Held 8 symbols' as AMD, META, NVDA, AAPL ..., in the other copy QQQ, TSM, NVDA, SPY ...; TSLA (two short puts) is missing. In All the side bar has 13, the gallery 12, and the last ones stand in another order.
- **Expected:** The same symbols in the same order as in the side bar
- **Where:** Sources/KeelCore/ViewModels/TradeChartViewModel.swift:3306-3319 (a Set turned into an array, options filtered out)
- **Repair:** Take the resolved list of the side bar, sorted the same way, in place of a second one built here

### REH-T14 (2) Without a price a tile of the gallery draws a falling stock in green

- **Steps:** open.sh mock-trade-2 new rehearse at 2026-12-22T10:30 noprices; key cmd+2; list Held; click 224 206
- **Seen:** The lines of AAPL and META end well below the previous close and are green; with quotes the same lines are red. The numbers are dashes.
- **Expected:** The colour from the line itself (last point against the previous close), or grey
- **Where:** Sources/KeelCore/ViewModels/TradeChartViewModel.swift, buildTradeGallery, from line 3346 (tone from the quote only); where no tone becomes green was not found
- **Repair:** Without a change of the quote use the last candle against the previous close, else the neutral colour

### REH-T15 (1) 'noprices' of the mock still sends the order book, so the state of an account without data cannot be seen whole

- **Steps:** open.sh mock-trade-2 new rehearse at 2026-12-22T10:30 noprices; key cmd+2; tab Book
- **Seen:** Six rows of bid and ask although the price lines are refused with 354
- **Expected:** The mock refuses the depth as well
- **Where:** Sources/KeelMock/MockGateway+Market.swift (not traced to the line)
- **Repair:** Refuse reqMktDepth under noprices
- A fault of the mock, not of Keel.

### REH-T16 (3) After about six minutes of looking around no chart opens any more: Keel's own ceiling of 240 history questions in ten minutes is used up, and the page only says 'Waiting for IB history...'

- **Steps:** open.sh mock-trade-1 rehearse at 2026-12-28T10:40 (list Mine with eight symbols, MA 200 and Volume Profile on); key cmd+2; click 299 568, tap Back to Today; 30 clicks through the list 0.2 s apart (click 60 260 ... click 60 456); three times drag 824 568 805 568 and tap Back to Today; click 224 206 twice; click 60 344; click 379 176; click 416 176; key cmd+k, type INTC, key return; click 449 176; gateway.sh mock-trade-1 messages; log: question waiting
- **Seen:** From 343 s after the start the history questions wait with 'Keel's own ceiling for larger candles in ten minutes', 31 to 37 ahead. Spent so far: 89 at the start, about 60 for the thirty changes, 20 to 27 for each replay or return, and one histogram per symbol. KO at 15m and 1h was empty for as long as I watched. INTC showed candles of Dec 21 at 5m, and nothing at 1D from about 435 s to about 602 s. A replay had no head and no strip. The mock is idle and answers in about 0.1 s, and prices go on. The page lays the wait on IB and does not say how long it lasts. It ended when the first burst was ten minutes old.
- **Expected:** The symbol in front gets its candles within a few seconds. What the app asks by itself does not use up the room for what is looked at. If there is a wait, it says 'Keel waits N s to keep to IB's limits'.
- **Where:** Sources/KeelIB/PacingScheduler.swift:38 (maxLargerHistoryPer10Min = 240); Sources/KeelIB/HistoryPacing.swift ready(), limit .largerBars
- **Repair:** Ask less first: replay of today from the candles Keel holds (trade-6); wait about 0.3 s after a change of symbol; ask no second question for candles that are kept or open; keep the histogram out of this count. Then keep a real reserve for the shown chart and let the note name the limit and the seconds left. Whether the ceiling for candles above 30 s can be higher has to be checked against IB's documentation.

### REH-T17 (1) Words on the chart stand on each other

- **Steps:** mock-trade-1 at 2026-12-28T10:40, Volume Profile on, 1h; click 845 176 (regular hours only); 15m; size 1024 700; pointer near the last price; the chart menu
- **Seen:** 'Pre-market' under 'Volume profile: last 5 days (IB)'; the day label 'Dec 15' over the highest price 189.85; the highest price under the words of the profile at 1024 wide; 'Dec 28' cut to 'De...'; the price tag of the pointer over that of the last price; 'Alert at 40.60' in the menu while the pointer says 40.58
- **Expected:** One of them gives way; the menu takes the price of the pointer
- **Where:** not found (labels of sessions, days and extremes, probably Sources/KeelDomain/Charts/ChartFrame.swift)
- **Repair:** Place the labels in one list with their widths: the words of the profile below the names of the hours, the extremes below the row of dates

### REH-T18 (1) In Chinese the date of the next dividend is English

- **Steps:** open.sh mock-trade-1 rehearse at 2026-12-22T10:30 chinese; key cmd+2; click 379 608 (Facts); the line under Events
- **Seen:** 'Wed, Mar 10 2027 · 0.01' between Chinese words; dates without a year are translated
- **Expected:** The date in the language of the app, with the year
- **Where:** Sources/KeelCore/ViewModels/TradeDetailViewModel.swift, event row evt:div, about line 1470 (dayNames.translated seems not to know the form with a year)
- **Repair:** Format the date itself in the language of the app instead of translating finished text

### REH-T19 (1) Paging back: the first swipe at the left edge only loads and does not move the chart, and each page closes and opens the live line with a longer span

- **Steps:** mock-trade-1 at 2026-12-22T10:30; 15m, 1h or 1D; scroll to the left edge, wait 3 s, swipe once more
- **Seen:** The picture is unchanged after the first swipe although the candles have come; the second one moves it. Log: the live line is closed and opened again (NVDA 1 day 7 D twice within 16 s), which also costs questions of trade-16.
- **Expected:** The chart goes on moving when the candles arrive; the live line stays
- **Where:** not found (paging in Sources/KeelCore/ViewModels/TradeChartViewModel.swift)
- **Repair:** Keep the wanted start of the view and use it when the answer is there; keep the live line when only older candles are asked for

### REH-T20 (1) Replay of today: a sentence and a figure that do not fit

- **Steps:** mock-trade-1 at 2026-12-22T10:30; drag 777 555 740 555 (today, 8:53 AM); tab Book
- **Seen:** 'Keel does not record the book. This is today's.' over the book and the prints of now, although today is what is being replayed. The head keeps 'Bid × Ask — × — — × —'.
- **Expected:** 'This is the book of now, 10:45 AM'; no bid and ask in a replay
- **Where:** Sources/KeelApp/Trade/ChartToolbarView.swift:719 for the head; the place of the sentence not found
- **Repair:** Another sentence when the replayed day is today; leave the figure out while a replay runs

### REH-T21 (1) The candle in which the mock starts has five to seven times the volume of its neighbours

- **Steps:** any copy at 2026-12-22T10:30, 1m to 1h
- **Seen:** 1m: 2.26M beside 0.33M and 0.42M; all other volume bars look flat beside it. I take it for a fault of the mock, but the line was not found.
- **Expected:** A volume that fits the part of the candle that is over
- **Where:** not found (probably Sources/KeelMock/MockGateway+Living.swift)
- **Repair:** Start the running candle with its share of the volume
- A fault of the mock, not of Keel.

## Options

### REH-V1 (3) The open chain takes the market data line of its own stock: the price in the head and in the row at the price stands still and looks live

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Wait 60 s; gateway.sh mock-options-1 price NVDA 191; shot; look for 'line taken-away' in the log.
- **Seen:** NVDA stood at 184.09 (+5.70) from 10:30:31 for 2.5 minutes, in head and price row, in full strength, while the market was at 191; call 180 bid 12.75 stood beside call 182.5 at 6.31. Log: line taken-away conId 4815747 at 10:30:31.506. The strip (SPX, NDX, RUT, VIX), the positions and the held option lose theirs in the same second. No notice. The same on the last minutes of a contract: META Dec 24, 12:58 to 1:01 PM, head and price row 603.42 while its options were priced at about 601.1 (603.42 became 601.09 only after leaving and returning); payoff, breakeven distance, chance of profit and 'IB model price' (0.95 beside a mid of 0.35) are counted with the old price.
- **Expected:** The stock of the open chain always has a line. A price without a line is marked as standing, in the head and in the price row, also for VoiceOver.
- **Where:** Sources/KeelIB/MarketDataBudget.swift (freeOneLine); Sources/KeelCore/Market/MarketHub+A19.swift:339-359; Sources/KeelCore/Trading/OptionChainViewModel.swift:~545-600 and ~722
- **Repair:** Rank the readers: underlying, positions, strip, strategy legs and held contracts above plain strikes; strikes get only the lines that are left, nearest to the money first. Mark head and price row with standingSince.

### REH-V2 (3) A strategy is priced from standing quotes without a word; legs of another expiry never move, and Review takes the old price as its limit

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Let the chain stand until strikes at the money are dim; Long call; Review. Stronger: Straddle on Jan 8, choose Jan 22, gateway.sh price NVDA 190, wait 12 s, Review.
- **Seen:** Long call 190 from 9.62 x 9.74 (standing): Net debit 9.68, Greeks, payoff, all in full strength. Review shows limit 9.68 beside Bid x Ask 9.96 x 10.08. Protective put 172.5 stays at 2.76 x 2.80. A leg already in view gets no line of its own; only the review pins it. Seen again at 10:42: condor legs 215 C and 220 C dim in the chain, their prices full in the builder. Straddle Jan 8 185 with Jan 22 on show: NVDA went from 184 to 189.88, legs stayed 7.10 and 8.10, net 15.24 for more than two minutes; Review shows the legs at 7.12 and 8.12 and limit 15.24 beside NVDA 189.88 (IB's own model price then 15.97).
- **Expected:** Legs always have a line; while one has none, the leg, the net price and all figures say so, and Review waits for a fresh price or renews the limit.
- **Where:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:193; Sources/KeelApp/Options/OptionChainViewController.swift:197-215
- **Repair:** Subscribe legs with a pinned role of their own; carry standingSince through priced(_:) into leg rows, net price and review.

### REH-V3 (3) After a lost connection the price of the stock and the index strip stand at their old values without the 'Frozen' mark

- **Steps:** open.sh mock-options-4 new rehearse orders at 2026-12-22T15:52; chain of NVDA; gateway.sh server off; wait 40 s; choose Jan 15; gateway.sh server on; wait 12 s.
- **Seen:** Frozen at 184.32 and SPX 6,149.69. After 'Reconnected at 3:53:06 PM. Nothing was missed.' the mark is gone, colours are full, and the numbers are still 184.32, 6,149.69, 21,624.73, 2,410.64, 15.85, unchanged 20 s later and later still. Log 15:53:11.500: all of them 'taken-away' by the strikes before their first price.
- **Expected:** The mark goes only when a new price has come; the open stock gets its line first.
- **Where:** Sources/KeelCore/Market/MarketHub.swift:3032-3048; Sources/KeelIB/MarketDataBudget.swift
- **Repair:** Lift 'frozen' for each quote with its first new tick, not with the connection; see the finding on the line of the open stock.

### REH-V4 (3) Prices from an earlier visit to an expiry are shown as live when IB gives none now

- **Steps:** Same copy: Dec 31 seen at 15:52 with NVDA at 184.3; price NVDA 190; gateway.sh compete on; choose Dec 31; wait 20 s. Then compete off.
- **Seen:** Call 190: 3.20 x 3.24, delta 0.36, in full strength beside NVDA 189.91, for as long as I looked. With the data back it was 5.52 x 5.58, delta 0.51. Error 10197 came for every contract. No mark, no word on the page (the missing word alone is REH-F4).
- **Expected:** A kept price is dim with its time until a new one has come.
- **Where:** Sources/KeelCore/Market/MarketHub.swift:3048
- **Repair:** Start each contract that is shown again as standing since its last tick; clear it with the first tick of the new line.

### REH-V5 (3) After the close and at the weekend a strategy says it works 'until 4:00 PM ET', an hour that is over; the order goes out and works the next trading day

- **Steps:** open.sh mock-options-3 new rehearse orders at 2026-12-22T16:17; NVDA, Options, Long call, Review, Confirm. Also at 2026-12-26T12:00 (Saturday), and after the early close on Dec 24.
- **Seen:** 4:17 PM: 'day order, regular hours (until 4:00 PM ET)' in builder, review and the note 'Sent to IBKR'. The order then stands in Orders as 'Waits for 9:30 AM ET tomorrow', with a limit from tonight's prices. Saturday: the same words, no day. Dec 24, 1:01 PM: 'until 1:00 PM ET'. The window for one contract says 'Starts at 9:30 AM ET tomorrow' and 'Monday', but its last sentence too says 'until 4:00 PM ET', and under DAY 'Cancelled at the end of today's session'.
- **Expected:** 'Works tomorrow, Dec 23, 9:30 AM to 4:00 PM ET' in the builder, in the review and in the note.
- **Where:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:811-818; ticket.sentence.until in Localizable.strings:1438
- **Repair:** When the close of the trade date is past or the day is not today, take the next regular session and name its day, in hoursText and in the common order sentence.

### REH-V6 (2) Which strikes stay live is accidental: strikes at the money and the held contract stay dim while far strikes are live

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Wait a minute, or size 1600 1400 and wait 30 s; shot.
- **Seen:** At 1440 x 900 the 25 rows want 50 lines, the whole budget; dim rows stand in the middle (190, 192.5 with the held call, 195 to 202.5) while 217.5 to 265 are live, for as long as the page is open. Dim is explained only in a help tag of a cell; the page says nothing. Some dim rows show no open interest at all.
- **Expected:** Nearest to the money and held contracts first; one line in the head such as '34 of 50 contracts live', with the reason.
- **Where:** Sources/KeelCore/Market/MarketHub+A19.swift:339-359 (an unordered Set); Sources/KeelIB/MarketDataBudget.swift
- **Repair:** Keep the needs in order (distance to the money, held, legs) and never take a line from a contract of higher rank for one of lower rank.

### REH-V7 (2) Nothing of a chain is shown until every one of its about 62 one-time quotes has ended; on a real Gateway that can be 11 to 33 seconds

- **Steps:** Open any chain; read IBBroker+Reference.swift. With the mock 1.6 s (Jan 15: 9.5 s once, 3.3 s later).
- **Seen:** 'Loading the option chain...' until all quotes of 15 strikes on each side ended. snapshot(of:) ends early only with bid, ask, Greeks and volume; a strike without a bid or a volume waits for the end of its snapshot, about 11 s on a real Gateway, 30 at a time. The rows in view are then asked again as lines.
- **Expected:** Strikes, expiries and the stock's price stand at once, prices fill in as they come.
- **Where:** Sources/KeelIB/IBBroker+Reference.swift:320-395 (quotedStrikesEachSide 15)
- **Repair:** Return the strikes as soon as the contracts are known; let the lines of the visible rows bring the prices and use one-time quotes only for what gets no line.

### REH-V8 (2) While another expiry loads, the row of expiries, the head and the table disappear and keys are lost

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Press the right arrow on the expiries six times quickly.
- **Seen:** From Dec 31 it moved only 2 steps, to Jan 15; the whole page shows 'Loading the option chain...' and no other expiry can be chosen until it ends (9.5 s for Jan 15).
- **Expected:** The expiries and the head stay; the newest choice wins and drops the older question.
- **Where:** Sources/KeelCore/Trading/OptionChainViewModel.swift:~340 (phase)
- **Repair:** Load only the table; cancel the question for the expiry that was left.

### REH-V9 (2) Every template asks IB for two identical margin previews 13 to 31 ms apart

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Click any template; look for whatIf in the log.
- **Seen:** Log 10:36:43.687 and .718, 10:37:34.374 and .387, and so on, the same order both times.
- **Expected:** One what-if for each change.
- **Where:** Sources/KeelApp/Options/OptionChainViewController.swift:412-425
- **Repair:** applyStrategyTemplate both schedules the preview and calls refreshComboPreviewIfNeeded; keep one.

### REH-V10 (2) The review of a strategy shows the market of the stock, not that of the combination

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Iron condor, Review.
- **Seen:** Bid x ask and the order book are NVDA's; no bid x ask of the four legs together; the net limit stands still while the legs move. Title 'Review Combo' also for one single leg; 'Mid 10.020' with three decimals.
- **Expected:** Net bid, mid and ask of the legs, moving, next to the limit.
- **Where:** not found (review of a combination)
- **Repair:** Take bid, mid, ask from the builder's market; hide the stock's order book.

### REH-V11 (2) The preview of a working strategy order does not say what it is

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Send an iron condor (mock), Orders, Space on its row.
- **Seen:** Head: 'NVDA Sell 1 @ 1.32 limit'. No 'Iron condor', no legs in Overview; Details has the sentence, not the legs. 'Against the market' compares the net credit with the stock at 191.78.
- **Expected:** Name of the strategy, its legs, compared with the net market.
- **Where:** not found
- **Repair:** Use the strategy's name and legs in head and Overview.

### REH-V12 (2) After a contract has expired its strategy still shows figures, and the chance of profit jumps from 0 % to 43 %

- **Steps:** open.sh mock-options-2 rehearse at 2026-12-24T12:56 new; META, Options, Dec 24, Long call; wait until 1:01 PM.
- **Seen:** 12:59: chance 0 %. 1:00:45 PM: 43 % (35 % after a return), 'Expires today: time decay and gamma are steep', theta -398, templates and Bid/Ask still offered for the expired chain.
- **Expected:** 'Expired at 1:00 PM ET', no figures, no templates, no new legs; the next expiry is chosen.
- **Where:** Sources/KeelDomain/Options/StrategyPayoff.swift:425 (time 0 becomes one whole day)
- **Repair:** Treat time 0 as expired: the chance is 0 or 100 % from the last price; mark the chain as expired.

### REH-V13 (2) Without market data the price row says 0.00, stands above the lowest strike, and nothing says why everything is empty

- **Steps:** open.sh mock-options-5 rehearse orders noprices at 2026-12-22T11:00 new; NVDA, Options.
- **Seen:** Blue row '0.00' with Buy 100 sh and Sell 100 sh above strike 135; Buy 100 sh adds '100 shares 0.00'. The chain begins at 135 and not at the money. All templates dim with the reason 'The strikes shown do not reach far enough for this strategy.' No word of a missing subscription.
- **Expected:** No price row, the chain opened at the last close, one line 'IBKR sends no option prices to this login', the same reason at the templates.
- **Where:** Sources/KeelCore/Trading/OptionChainViewModel.swift:722 (spotRow)
- **Repair:** No row for a spot of 0 or none; use the last daily close to place the chain; pass on the reason of error 354/10089/10090.

### REH-V14 (2) Exercise says nothing of a sell order that still works on the same contracts, nor of the option's own value that is given up

- **Steps:** open.sh mock-options-3 (at 2026-12-22T16:17, orders); Portfolio, right click on NVDA Jan 15 192.5 Call, Exercise..., tick, Confirm.
- **Seen:** Long 3 with 'Sell limit 9.12' for 3 at IBKR. The window names only 'exercising pays $2,502.00 more than buying the shares'; the option at 5.73 (about 1,719) that is thrown away is not counted. Confirm sends it and the sell order stays. Afterwards the row looks as before; only a note says that an exercise is on its way.
- **Expected:** '3 of these are on sale at 9.12: cancel that order first', the bid of the option as what is given up, and a tag 'Exercise sent' on the position.
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:~1030-1060; Sources/KeelCore/Trading/KeelStoreTrading.swift:1113
- **Repair:** Warn (with a tick) when working orders cover the contracts; compare with selling the option at the bid; show sentExercises on the row.

### REH-V15 (2) Delayed option prices carry no mark in the chain, in the strategy and in its review

- **Steps:** open.sh mock-options-6 rehearse orders delayed chinese at 2026-12-26T12:00 new; NVDA, Options, first template, Review.
- **Seen:** Only the stock in the head has the tag 'Delayed'. Rows, net price and the review of the strategy have none, while the window for one contract has it beside bid x ask.
- **Expected:** The same tag at the chain, at the net price and in the review.
- **Where:** not found
- **Repair:** Take the feed kind of the legs into builder and review.

### REH-V16 (1) The note 'Cleared 2 legs. Undo' stays while a new strategy is built; Undo then throws the new legs away

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Straddle, Clear, build another strategy by hand, Undo.
- **Seen:** The new legs (192.5 C, Jan 22 190 P) were replaced by the old straddle without a word.
- **Expected:** The note goes with the first new leg.
- **Where:** not found
- **Repair:** Dismiss the note when a leg is added.

### REH-V17 (1) Prices of legs are rounded to 0.05 from 3.00 upwards although IB's rule here is 0.01

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Long call; compare the leg with the net price.
- **Seen:** Leg 9.70 beside net 9.68; 3.15 beside 3.17; 10.00 less 7.70 beside net 2.29.
- **Expected:** The leg shows its real mid.
- **Where:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:724-726
- **Repair:** Pass the contract's price rule to OrderPriceGrid.snap, or do not snap a displayed price.

### REH-V18 (1) The payoff picture shows a deeper loss than 'Largest loss'

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Protective put.
- **Seen:** Label of the chart -$13,007, figure 'Largest loss -$12,840'.
- **Expected:** The same number.
- **Where:** Sources/KeelDomain/Options/StrategyPayoff.swift:310
- **Repair:** The Today curve (4 % rate, European model) falls below the value at expiry; label the lowest value at expiry.

### REH-V19 (1) Coming back to a chain seen a minute ago loads it all again

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Portfolio, then Command-O.
- **Seen:** 'Loading...' again; expiries and about 62 quotes are asked anew.
- **Expected:** The last state at once, marked with its time, then refreshed.
- **Where:** Sources/KeelIB/IBBroker+Reference.swift:257
- **Repair:** Keep the expiries for the day and the last chain for a few minutes.

### REH-V20 (1) Columns that are ticked but do not fit look like a dead box

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Columns, tick Vega at 1440 wide.
- **Seen:** Volume (on by default) and Vega are ticked and not shown; only a general sentence below.
- **Expected:** Each ticked column that does not fit says so.
- **Where:** Sources/KeelCore/Trading/OptionChainViewModel.swift:523
- **Repair:** Mark them 'no room' in the chooser.

### REH-V21 (1) After a strategy is sent its legs stay in the builder with a live Review

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Send a condor on the mock.
- **Seen:** The same four legs and an active Review..., so it can be sent twice.
- **Expected:** The builder is empty or says 'Sent'.
- **Where:** not found
- **Repair:** Clear the builder after sending, with Undo.

### REH-V22 (1) The total of the day's profit is cut in the footer of Portfolio

- **Steps:** gateway.sh price NVDA 191; Portfolio.
- **Seen:** '+10,497...' once it has five digits.
- **Expected:** The whole number.
- **Where:** not found
- **Repair:** Let the footer use the width of the column plus the space beside it.

### REH-V23 (1) The words for an index can be read as if its options could be opened

- **Steps:** Search SPX.
- **Seen:** 'An index cannot be traded. Trade its ETF or its options.' Keel has no chain for an index.
- **Expected:** Name only what Keel offers.
- **Where:** Sources/KeelCore/Resources/en.lproj/Localizable.strings:208,1825,2569
- **Repair:** Drop 'or its options'.

### REH-V24 (1) In the log a line of an option names only symbol and conId

- **Steps:** Log, kind line.
- **Seen:** Stock and contracts read the same: NVDA.
- **Expected:** Expiry, strike and right.
- **Where:** Sources/KeelIB/MarketDataBudget.swift
- **Repair:** Log the contract's short name.

### REH-V25 (1) The log writes a refused 'preview-chain-contract' for each redraw of the chain

- **Steps:** open.sh mock-options-1 new rehearse orders at 2026-12-22T10:30; Portfolio, row NVDA, Options (x 1392). Leave the chain open 10 minutes, count the lines.
- **Seen:** 1,382 lines, 411 KB, in 13 minutes: result refused, why 'contract?.id != peekState.previewedOptionContract?.id'. Nobody did anything.
- **Expected:** Only acts of the owner are logged as acts.
- **Where:** Sources/KeelCore/Trading/KeelStoreTrading.swift:1092
- **Repair:** Return before LoggedAct when the contract is the same.

### REH-V26 (1) The review shows option prices under 1.00 with four decimals

- **Steps:** Iron condor with a leg at 0.74, Review.
- **Seen:** '0.7400' beside 1.37, 1.78 and 1.11; the builder says 0.74.
- **Expected:** 0.74
- **Where:** not found (price format of leg rows in the review)
- **Repair:** Two decimals for options, or the price step.

### REH-V27 (1) A refusal of an order that was sent stands under 'IB preview'

- **Steps:** gateway.sh refuse 201 '...' while the review is open; Confirm.
- **Seen:** 'IB preview' over 'Rejected by IBKR: insufficient margin. This order cannot be sent.', and the figures of the preview are gone.
- **Expected:** 'IBKR refused this order' without the word preview.
- **Where:** not found
- **Repair:** A title of its own for the answer to a sent order.

### REH-V28 (1) The buttons of the builder move with every leg and note, so a second click hits something else

- **Steps:** Take a leg away with its x and click where the net price was.
- **Seen:** Net price field moves by 28 points for each leg, by 24 to 40 more for the warning and the line '2 combinations'; my clicks landed beside the field three times.
- **Expected:** Net price, Review and Clear stay in one place at the foot.
- **Where:** Sources/KeelApp/Options (StrategyDocumentView)
- **Repair:** Pin the order part to the foot of the column, let legs and figures scroll.

### REH-V29 (1) MOCK: margins of spreads and covered calls are those of naked options

- **Steps:** Iron condor; Covered call.
- **Seen:** Buying power +5,750 with a largest loss of 368; covered call +24,864.
- **Expected:** About 368 and near 0.
- **Where:** Sources/KeelMock
- **Repair:** Margin a combination by its largest loss.
- A fault of the mock, not of Keel.

### REH-V30 (1) MOCK: the end of a one-time quote comes at once

- **Steps:** Read MockGateway+Market.swift:101.
- **Seen:** TickSnapshotEnd right after the ticks; a real Gateway sends it after about 11 s, so the slow start of the chain cannot be seen in any test.
- **Expected:** A delay as on the real Gateway.
- **Where:** Sources/KeelMock/MockGateway+Market.swift:101
- **Repair:** Delay it, at least in rehearse.
- A fault of the mock, not of Keel.

### REH-V31 (1) MOCK: on the half day options are priced until 4:00 PM, and at the weekend option quotes go on moving

- **Steps:** at 2026-12-24T12:56: call 605 delta 0.32 at META 603 four minutes before the end; at 2026-12-26T12:00 quotes and volume of options change on Saturday.
- **Seen:** Time value of three hours left; volume 4,134 on a Saturday.
- **Expected:** Priced to 1:00 PM; still at the weekend.
- **Where:** Sources/KeelMock
- **Repair:** Use the expiry's own closing time and the hours of options.
- A fault of the mock, not of Keel.

## Charts

### REH-C1 (3) Going back and forth between Charts, Trade and Portfolio uses up Keel's own ceiling for history in under three minutes; every new chart is then empty for up to seven minutes

- **Steps:** zsh docs/dev/hand/open.sh mock-charts-1 new rehearse at 2026-12-22T10:30; cmd+3, tap All; then cmd+2, wait 6, cmd+3, wait 6, cmd+1, wait 5, and this round three times; cmd+k INTC Return; look at Trade, look at the log for 'question waiting'
- **Seen:** After 184 s INTC says 'Waiting for IB history...' and stays empty until 10:40:04 (asked at 185 s, sent at 602 s: 417 s). Each visit asks everything again: Charts with nine tiles 18 questions, Trade about 34, Portfolio 9. Leaving a page for four seconds is enough. The log names it: 'Keel's own ceiling for larger candles in ten minutes'. The screen does not say how long it lasts, nor that it is Keel that waits.
- **Expected:** Going back to a page asks for nothing that Keel had some seconds before, and a chart never opened before always has room.
- **Where:** Sources/KeelCore/Market/MarketNeed.swift:481
- **Repair:** releaseGraceSeconds 3.0 also ends the running candles (MarketHub.swift:1874): give running candle series a grace of their own of some minutes (they cost no line and no question while they run). Ask for the Early hour (IBBroker+AroundTheClock.swift:74), which is over for the running day after 9:00 PM, once a trade date. Keep a share of the ceiling of 240 for what is in front.

### REH-C2 (3) Candles of every past day lose their session: night, pre-market and after-hours are kept as 'closed', on the disk for good, and alerts count without them

- **Steps:** open.sh mock-charts-2 new rehearse orders at 2026-12-22T10:30; cmd+2; alt+cmd+a: the preview; Esc; scroll 800 350 2400 0 on the chart; then: select sessions from day in caches/candles.sqlite
- **Seen:** The preview of New Alert says '1-hour bars, Pre-market to After-hours', but Dec 16, 17, 18 and 21 have only the seven regular candles; only today has the pre-market. All counts ('Last 5 trading days: 0 times', Repeat 0 / 0 / 0) leave those hours out. On Trade Dec 21 from midnight to 9:30 AM has no shade and no name of the session. In candles.sqlite Dec 21 of NVDA 5m is 'weekend:588,closed:150,regular:78,closed:48'.
- **Expected:** Overnight, pre, regular and after on past days as today; the count of the preview is what would have sounded.
- **Where:** Sources/KeelDomain/Hours/SessionSchedule.swift:599
- **Repair:** IBKR's SCHEDULE is asked with useRTH (IBClient+Limits.swift sharedSchedule, useRTH true), so the day's tradingIntervals hold 9:30 to 4:00 only; applyingHistoricalSchedule takes them as all hours and session(wallTime:) (line 857) answers closed outside. Leave tradingIntervals empty when the answer covers the regular hours only. The candles already kept must be named again or thrown away (new version of the file). The same will happen on a real Gateway: its contract details begin with the running trade date (GATEWAY-FACTS, Hours).

### REH-C3 (2) macOS says 'Its P&L alert was reached' for an alert that is not about P&L (Near My Stop)

- **Steps:** open.sh mock-charts-2 new rehearse orders at 2026-12-22T10:30; cmd+2; alt+cmd+a; subject My NVDA Position; Near My Stop; Every Time; Return; background yes; gateway.sh mock-charts-2 price NVDA 174.9
- **Seen:** NOTIFICATION "Alert on Your NVDA Position": "Its P&L alert was reached. Open Keel to see it." In truth the price came within 1% of the stop, which is the more urgent news.
- **Expected:** The price is no secret of the account: 'NVDA is within 1% of your stop 173.29'. Only amounts of money stay out.
- **Where:** Sources/KeelDomain/Alerts/AlertEvaluator.swift:2869
- **Repair:** Use this neutral body only for the P&L kinds (posPnL up, down, loses today); Near My Stop and Back to My Cost get the sentence of the alert.

### REH-C4 (1) A range alert that the price only jumps across says 'NVDA enters 178.00 to 180.00. Last 174.90'

- **Steps:** as in 3, with an alert Enters a Range 178.00 to 180.00 and price NVDA from 185.5 to 174.9
- **Seen:** It sounds, turns itself off and says 'enters 178.00 to 180.00', triggered 'at 174.90', which lies outside. When the price came into the range five seconds later (179.00) it was already off. The small chart marks only 178.00, not the range.
- **Expected:** Either 'NVDA passed through 178.00 to 180.00, now 174.90', or wait until it is inside; the chart shows both edges.
- **Where:** Sources/KeelDomain/Alerts/AlertEvaluator.swift
- **Repair:** A sentence of its own when the value lies outside the range at the moment of the sound.

### REH-C5 (1) Sentences of alerts on news and halts read 'Last Halted at 10:37 AM ET', 'Last NVIDIA unveils a new chip ... at 10:36 AM ET'

- **Steps:** as in 3 with New Headline and Halted or Resumed, Every Time; gateway.sh news NVDA ..., halt NVDA, halt NVDA off
- **Seen:** 'New headline on NVDA': 'Last NVIDIA unveils a new chip for data centers at 10:36 AM ET. Sounds again after a new headline arrives.'; 'NVDA is halted or resumes': 'Last Halted at 10:37 AM ET.'
- **Expected:** The headline itself with its time; 'Trading in NVDA was halted at 10:37 AM ET', 'resumed at'.
- **Where:** Sources/KeelDomain/Alerts/AlertEvaluator.swift
- **Repair:** 'Last ... at' only in front of numbers.

### REH-C6 (2) At the end of a replayed day (8:00 PM) every price turns into a dash

- **Steps:** mock-charts-1 as in 1; cmd+2; tap Previous trading day (Dec 21); key right on the time line until 7:55 PM, then once more; or tap 60x and Play and let it run to the end
- **Seen:** 7:55 PM: INTC 23.80 -0.05. 8:00 PM: INTC, NVDA, TSLA, AMD, SPX, NDX, RUT, VIX all dashes, on Trade, in the list and in Charts; the tag says 'Early'. The candles are still there. Every replay that plays to its end finishes like this, and says nothing.
- **Expected:** The figures of the last minute of the day stay; the state is that of the end of after-hours.
- **Where:** Sources/KeelCore/Market/MarketHub+A18.swift:76
- **Repair:** pastQuote takes the trade date from the moment; 8:00:00 PM already belongs to the next one, for which there are no candles. Hand in the replayed trade date (ReplayMoment.tradeDate has it), for the session tag too, or let a past day end at 7:59:59 PM.

### REH-C7 (1) Taking back a question for candles sends questions and cancels for contract details that nobody needs, 44 of 51 of them for numbers never asked

- **Steps:** mock-charts-1 as in 1 (change pages every six seconds while the ceiling for history is used up); gateway.sh mock-charts-1 messages; compare cancelContractData with reqContractData in the log
- **Seen:** 27 reqContractData and 51 cancelContractData. At 108.5 s eight stocks are asked for on EARLY and cancelled 2 ms later. 44 cancels carry a number that never left. They count toward the 50 messages a second. The mock does not name them under 'rules of IB broken'.
- **Expected:** A question that is taken back asks nothing further; a cancel leaves only for a number that was sent.
- **Where:** Sources/KeelIB/IBBroker+AroundTheClock.swift:78
- **Repair:** try? makes a cancelled history look like 'IB has no history there', and aroundTheClockHours is asked. Return at once when Task.isCancelled. IBClient.swift:3409: send the cancel only when the question has left. The mock should count such a cancel.

### REH-C8 (1) The filter 'NVDA only' of the alerts leaves AAPL, SPY and TSLA in the list 'From Your Positions'

- **Steps:** mock-charts-2; an alert on NVDA; on Trade click the number beside Alert...
- **Seen:** Chip 'NVDA only', below it 'NVDA is 45% of net liquidation', 'AAPL is 27%', 'SPY is 49%', 'TSLA Jan 15 335 P may be assigned'.
- **Expected:** With the filter on only what concerns NVDA, or the chip stands only over the alerts.
- **Where:** Sources/KeelCore/KeelStore.swift
- **Repair:** Apply the symbol of the filter to the rows of positions too.

### REH-C9 (3) When IBKR's market data farm breaks (2103) prices, book and tape stand still for minutes and look live; Buy and Sell stay on

- **Steps:** mock-charts-2 as in 3; cmd+2; gateway.sh mock-charts-2 data off; wait 60 s
- **Seen:** IB said 'Market data farm connection is broken: usfarm.nj, usopt, usfarm' at 10:48:05. A minute later the head shows 187.00 +8.61 in the same white and green, bid x ask 186.99 x 187.01, the full book, the last trade at 10:48:05, the green 'Live' on the time line, Buy and Sell. Not one word on Trade, in the list, in the strip, nor in the alerts, which go on saying 'watching' and '2.7% above the market'. The log has gateway/farm broken and 'told by the state of the connection', which tells nothing.
- **Expected:** The figures dim and say since when they stand still ('No prices from IBKR since 10:48 AM'), as with a lost connection; alerts say 'Not watching'; the ticket warns that its price is old. Gone when 2104 comes.
- **Where:** Sources/KeelCore/Market/MarketHub.swift:125
- **Repair:** The hub keeps only the state of the history farm. Keep that of the market data farms too (stocks and options apart), mark the quotes frozen from that moment, and feed the banner or the place itself, together with step 3 of PLAN about prices that stand still.

### REH-C10 (2) An alert whose price came and went during an outage is never told, when it crossed in the minute in which the line broke; a short outage is lost entirely

- **Steps:** mock-charts-2; alert NVDA rises above 192 (price 187, Only Once); gateway.sh server off; after 5 s price NVDA 195; after 20 s price NVDA 187; after 8 s server on; wait 60 s; Notifications
- **Seen:** The line was lost at 10:45:44 and came back at 10:46:18. IB's candles that Keel read then hold the high of 195.15, the chart shows it. No entry 'While the connection was down: NVDA rose above 192.00 ...', only 'Connection lost for 0:34, caught up 0 bars'. The first test, where the price stayed above the level, sounded rightly.
- **Expected:** The silent entry of ALERTS.md section 5.
- **Where:** Sources/KeelDomain/Alerts/MissedAlertScanner.swift:231
- **Repair:** The price before the gap is taken from the last one-minute candle that BEGAN before the gap; its close (195) lies inside the gap, and the candle itself is left out of the search. Take the last value the alert saw (rule.lastEvaluatedValue) or the last candle that ENDED before the gap, and search every candle that ends after the start of the gap. The same function serves the time while Keel was closed.

### REH-C11 (1) After an outage the banner says 'Nothing was missed' while an alert came true in it, and 'Caught up: 0 one-minute bars and 1 fill'

- **Steps:** as in 10, first with the price staying above the level
- **Seen:** 'Reconnected at 10:45:05 AM. The connection was down for 0:29. Nothing was missed.' and in the same second 'NVDA rises above 186.00 ... while the connection was down'. After the next outage 'Caught up: 0 one-minute bars and 1 fill'. In the entry of the connection: 'Caught up 0 bars', though the candles of the chart were filled in.
- **Expected:** Name only what came: '1 fill came meanwhile', '1 alert came true'. No 0 and no 'Nothing was missed' where the alerts have not been looked up yet.
- **Where:** Sources/KeelCore/PhraseBook.swift:158
- **Repair:** Leave out a part that is 0; count what the search for alerts finds; 'No fills meanwhile' instead of 'Nothing was missed'.

### REH-C12 (1) A bulletin of IBKR stands under 'Keel' with the sign of Keel, and says the same sentence three times

- **Steps:** gateway.sh mock-charts-2 bulletin 'IBKR will reset its servers at 11:45 PM ET tonight.'; Notifications, All
- **Seen:** Kind 'Keel', title, text and timeline are the same sentence; nothing says that IBKR said it. No notice of macOS with Keel in the background.
- **Expected:** 'Bulletin from IBKR' as the kind or in the title, the text once.
- **Where:** Sources/KeelCore/KeelStore.swift:3626
- **Repair:** Title 'Bulletin from IBKR', the text in the body only.

### REH-C13 (2) New Alert says '2.4% away' for a level the price has already passed; that it will not sound now is said only afterwards in the bell

- **Steps:** mock-charts-2 at 2026-12-22T16:30; gateway.sh price NVDA 193; alt+cmd+a; Rises Above 188.5
- **Seen:** 'NVDA rises above 188.50, now 193.06, 2.4% away'. After Add Alert the row in the bell says 'NVDA is above 188.50 now. Sounds after a dip to 188.40 and a new rise.'
- **Expected:** The same sentence already in the window, in the line of the present value, before it is added.
- **Where:** Sources/KeelDomain/Alerts/AlertEvaluator.swift
- **Repair:** Use the words of the row for the present-value line of the window when the condition is true now. ALERTS.md 3.3 asks for it.

### REH-C14 (1) 'Alert added: Reminder 15 min before the close.' and the row in the bell do not say which stock

- **Steps:** New Alert on NVDA, At a Time, Return
- **Seen:** 'Reminder 15 min before the close', in the bell too. With two of them nobody knows which is which. The entry about the time while Keel was closed names it rightly ('the NVDA reminder of 3:45 PM').
- **Expected:** 'NVDA: reminder 15 min before the close'.
- **Where:** Sources/KeelDomain/Alerts/AlertEvaluator.swift
- **Repair:** Put the symbol first, except for My Account.

### REH-C15 (2) On the lock screen the price of the weekend and of the hour after 8 PM is drawn into the last candle of the trading day before: a huge false candle

- **Steps:** PIN set; open.sh mock-charts-2 rehearse at 2026-12-26T12:00 (Saturday); look at the lock screen for a minute; tag NVDA
- **Seen:** The candles end on Thursday, 4:45 PM at 178.4. The last one reaches from 178.4 to 184.40, the price of this Saturday noon, and moves with it. The 64 candles of the weekend, which Keel had asked for and got from EARLY, are missing. Trade shows the same day rightly.
- **Expected:** The candles of the weekend and of 8 to 9 PM, as on Trade; at the least the live price as a line and tag only, never as the close of an older candle.
- **Where:** Sources/KeelCore/Workspace/LockScreenViewModel.swift:434
- **Repair:** shown() throws out early, weekend and closed; its comment is of the time before Keel asked EARLY. Leave early and weekend in. In the picture (line 62 to 74) let lastPrice close the newest candle only when that candle still runs.

### REH-C16 (1) Alerts that sounded days ago say only 'Sounded 10:45 AM at 187.02'

- **Steps:** as in 15; bell, Alerts
- **Seen:** On Saturday the rows of Tuesday say 'Sounded 10:45 AM at 187.02 · off', 'Sounded 4:31 PM at 193.00 · off', as if it were today.
- **Expected:** 'Sounded Tue 10:45 AM at 187.02'.
- **Where:** Sources/KeelDomain/Alerts/AlertEvaluator.swift
- **Repair:** Add the day when the trade date is not today's.

### REH-C17 (1) While the lock screen waits for candles the old price stands at the axis like a live one, and 'Candles until Tue, Dec 22' does not say how old

- **Steps:** PIN set, AVGO on the lock screen; quit at 10:53 AM, open.sh mock-charts-1 rehearse at 2026-12-22T19:55, look after 6 s
- **Seen:** White tag 171.42 from 10:53 AM beside the clock 07:55 PM; 'Waiting for IB history... Candles until Tue, Dec 22', which is today. (The cause of the waiting is known: first-2.)
- **Expected:** 'Candles until 10:45 AM'; the tag dim until a price of now has come.
- **Where:** Sources/KeelCore/Workspace/LockScreenViewModel.swift:412
- **Repair:** Give the time when the last candle is of today; dim the tag without a live quote.

### REH-C18 (2) At weekends the running candle on Charts loses its beginning and stays wrong after it has ended

- **Steps:** open.sh mock-charts-2 rehearse at 2026-12-26T12:00; cmd+3, With alerts, 5m; SPY; compare the read-out of the 12:00 candle with in/historicalData of SPY 5 mins from EARLY in the log
- **Seen:** IB gave from EARLY for 12:00: O 613.30 H 613.39 L 612.61, volume 20,602. Keel shows O 612.77 L 612.77, volume 900, later 11.3K, with a hole to the candle before; after 12:05 it stays like this. NVDA the same (O 184.35 becomes 184.40).
- **Expected:** The candle of EARLY goes on with the prices that come; open, low and volume stay.
- **Where:** Sources/KeelIB/IBBroker+History.swift:80
- **Repair:** The finished part comes from EARLY by one question, the running part from a line on SMART, whose first message replaces the candle. SMART has no candles of the weekend and of 8 to 9 PM (GATEWAY-FACTS line 46), so on a real Gateway that line may even stay silent and the last candle stand still. In these hours open the line (keepUpToDate) on EARLY; until then join the two: keep the open, take the larger high, the smaller low. The mock guesses here (it sends a candle made from the moment of the question): check on the weekend of Dec 26.

### REH-C19 (1) The preview with All Sessions names the trade date instead of the day: 'Would have sounded Dec 21 10:00 PM' for Friday, Dec 18

- **Steps:** as in 18; alt+cmd+a, Rises Above 187, Hours: All Sessions
- **Seen:** The dot stands at the left edge, on the evening on which the weekend before Dec 21 began; the text says Dec 21, 10:00 PM, an evening on which the price was at 183.
- **Expected:** 'Fri, Dec 18 10:00 PM'.
- **Where:** Sources/KeelDomain/Alerts/AlertPreviewBacktester.swift:65
- **Repair:** Date and time from the moment of the candle, not from its trade date.

### REH-C20 (2) The playhead of the day cannot be pulled away from 'now' when a mark of an event lies under it

- **Steps:** mock-charts-2 at 2026-12-24T12:58; cmd+2; drag 836 568 700 568; the same on a past day with the playhead at 4:00 PM (drag 921 568 860 568)
- **Seen:** Pressing the knob jumps to the event under it (12:58 PM; on Dec 21 even forward, from 4:00 to 4:20 PM) and the pull itself does nothing. Near now the newest events always lie under the knob. From an empty place of the strip the pull works.
- **Expected:** Whoever takes the knob pulls it. A mark is chosen by a click without a movement.
- **Where:** Sources/KeelApp/Trade/ReplayTimelineBarView.swift:711
- **Repair:** press(): test the knob before mark(at:); or select the mark only in mouseUp when the pointer has not moved more than 3 points, and let drag(to:) begin otherwise.

### REH-C21 (1) The log gives a wrong reason for errors of market data and goes on judging alerts that are off

- **Steps:** any run of mock-charts-1 and -2; log
- **Seen:** 10167 and 10168 on a quote: 'not told here: it names no order that Keel knows' (it was shown as Delayed). alert/crossed-in-silence and armed-again for alerts with Only Once that are off. data/alerts.json, 14 KB, is read and written every ten seconds although nothing changed. alert/told says permission 'notDetermined' beside a notice that was given.
- **Expected:** The reason that fits the kind of error; no lines for alerts that are off; the file is written only after a change.
- **Where:** Sources/KeelIB/IBBroker+Orders.swift:693
- **Repair:** Give the errors of market data their own words; leave alerts that are off out of the evaluation and out of the comparison that decides about writing.

### REH-C22 (1) New Alert on an option shows the price of the stock without saying so, and speaks of ticks

- **Steps:** New Alert, subject SPY Jan 15 630 C
- **Seen:** Head: 'SPY Jan 15 630 C ... 613.45', the price of SPY. '(tick 13)' and 'IB's halted tick (49)' in the explanations. In the window 'midpoint rises above', afterwards 'mid above'.
- **Expected:** The price of the contract, or 'SPY 613.45'; plain words; the same word in both places.
- **Where:** Sources/KeelCore/Workspace/AlertWindowViewModel.swift
- **Repair:** Show the quote of the contract in the head; take the numbers of ticks out of the texts.

### REH-C23 (1) VoiceOver hears only 'INTC 5m' of a chart that is empty and waits

- **Steps:** as in 1, with INTC empty; ax
- **Seen:** The picture is called 'INTC 5m'; 'Waiting for IB history...' is only drawn.
- **Expected:** 'INTC 5m, waiting for IB history'.
- **Where:** Sources/KeelApp/Trade (chart canvas)
- **Repair:** Add the message of the empty chart to the accessibility value.

### REH-C24 (1) The first visit of Charts opens the empty set 'Mine' although nine stocks are held

- **Steps:** open.sh mock-charts-1 new rehearse at 2026-12-22T10:30; cmd+3
- **Seen:** An empty page; the charts stand under Held and All.
- **Expected:** Held when Mine is empty and positions are there.
- **Where:** not found
- **Repair:** Choose the first set at the first visit by what has something in it.

## Outages

### REH-X1 (3) When Keel's own 50 lines are used up, prices in the list and in the strip stand still for good and nothing says so

- **Steps:** open.sh mock-outage-2 new rehearse at 2026-12-22T10:30; add the 18 stocks of the mock to the list Mine; cmd+3, tab Mine, Pop Out; cmd+2, NVDA, cmd+o; wait ten minutes; then gateway.sh mock-outage-2 drop and wait again; then cmd+1
- **Seen:** First GOOGL, AVGO, IWM, INTC, NFLX, KO, SMCI, TLT and SPX and NDX never move again (AVGO 171.46 while the other copy shows 172.00 to 172.59). After a reconnect it is worse: NVDA, the stock of the open page itself, stands at 184.39 for 40 minutes, with AAPL, MSFT, META, SPY, QQQ, AMD, TSM and TSLA, all held. The head of the page, the list, the strip and the blue price in the chain look exactly like live ones. On Portfolio both stand on one screen: list NVDA 184.39, table 182.12. Only the tiles in the Charts window say Frozen, without a reason. The lines come back within 13 seconds when the chain is left.
- **Expected:** A price that no longer gets a line is dimmed and says so (no line free), wherever it stands.
- **Where:** Sources/KeelApp/Trade/ListPaneView.swift:684
- **Repair:** Use row.isFrozen (WatchlistViewModel.swift:1778 already knows it) for each row in ListPaneView.swift:684 and :2306, not only the state of the connection; the same in Sources/KeelCore/MarketStripViewModel.swift:147; one word for the reason.

### REH-X2 (3) In the option chain the rows at the money and even the two legs of the strategy stand still while far rows are live

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+2, TSLA, cmd+o, Bull call spread; gateway.sh mock-outage-1 price TSLA 352 (from 346.92); wait 5; look at 345 and 355
- **Seen:** The far strikes follow at once, but strikes 335 to 350 near the money stay as they were (345 call 11.00 x 11.14), dimmed without a word. The strategy reckons with one live leg and one standing leg: its net debit falls from 4.37 to 2.24 although the stock rose, breakeven 347.24, and Review builds an order with limit 2.24 from it. The price in the page's head stood at 346.92 too, because TSLA itself had lost its line. In copy 2 the strikes 155 to 190 of Dec 31 did not move for eight minutes. After 40 minutes the 185 call still stands at 5.06 x 5.12, while the live rows around it say that NVDA is near 181 (180 put 4.67 x 4.73, 192.5 call 1.81 x 1.83).
- **Expected:** The rows nearest the money, the legs of the strategy and the stock of the page keep their lines first; far rows go without. A strategy with a leg that is not live says so and does not offer Review.
- **Where:** Sources/KeelIB/MarketDataBudget.swift:478
- **Repair:** freeOneLine takes the quote on the screen that was asked for longest ago, that is the middle of the chain. Ask for no more rows than lines are free, nearest to the money first, and never take a line from the page's stock or a chosen leg. Tell the hub the ceiling that holds (50) and not 100 (MarketDataBudget.swift:1020, Sources/KeelCore/Market/MarketHub.swift:1349).

### REH-X3 (3) After every outage the order book from before it stands for four to six seconds as if it were live

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+2, NVDA; gateway.sh mock-outage-1 restart; gateway.sh mock-outage-1 price NVDA 186.5 while it is away; look at the page in the first five seconds after it is back
- **Seen:** The banner is blue, the Frozen marks are gone, Buy, Sell, Review and Confirm work, and the book shows 183.67 x 183.68 beside a quote of 186.46 x 186.47; again after server on: 192.15 x 192.16 beside 192.46 x 192.47.
- **Expected:** The old book is emptied or stays marked until its first new row has come.
- **Where:** Sources/KeelIB/IBBroker+Market.swift:788
- **Repair:** When the book is asked for again after an outage, publish an empty book first (the page then shows its dash), or keep the mark until the first row.

### REH-X4 (2) An alert whose level is crossed in the minute in which an outage begins is told nowhere, and the banner says nothing was missed

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; NVDA rises above 190, Only Once; gateway.sh mock-outage-1 restart; gateway.sh mock-outage-1 price NVDA 191; ten seconds later price NVDA 186.5; wait until it is back
- **Seen:** The candle shows the high 191.01, the alert never sounds and has no missed entry; the banner: The connection was down for 0:31. Nothing was missed. Every outage shorter than a minute is lost this way, the nightly restart too.
- **Expected:** The alert is told as missed, with its time.
- **Where:** Sources/KeelDomain/Alerts/MissedAlertScanner.swift:250
- **Repair:** gapBars takes only bars that begin after the start of the gap. Take the bar that holds the start as well when its high or low goes beyond what Keel itself had seen in that minute; and let the banner wait for the search of the alerts, or say only what it knows (no fills, candles).

### REH-X5 (3) When IB Gateway hangs (the socket stays, nothing comes) the page looks live for 60 to 90 seconds, and the time given afterwards is wrong by the same span

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+2, TSLA; gateway.sh mock-outage-1 sleep; watch for two minutes
- **Seen:** For 87 seconds (the second and third time 71 and 65) price, book, chart tag with its countdown, Buy and Sell look as if all were well, a search says Searching IB... without end; Confirm goes through and says Sent. Then: Not connected since 10:42:02 and Frozen since 10:42:02, although the last message had come at 10:40:35. The search for missed alerts and candles begins at this wrong time as well. The same with gateway.sh quiet: 45 seconds without one price of TSLA in the middle of the day, and nothing on the page says so.
- **Expected:** Some seconds without any message in a busy market mark the prices as old and send the heartbeat at once; the time told is the time of the last message.
- **Where:** Sources/KeelIB/IBClient.swift:1375
- **Repair:** outageLostAt = the time of the last message received (lastHeartbeatAckAt or better the last frame) and not timeoutInstant; when nothing at all has come for about ten seconds while lines are open, send the heartbeat at once with a wait of five seconds.

### REH-X6 (2) IBKR's servers away (1100) is told as if IB Gateway itself were gone, and the button offered makes it worse

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 server off; press Reconnect Now; server on
- **Seen:** Not connected to IB Gateway since ... Trying to reconnect: attempt 1. Nothing is being tried: the Gateway is there and only its line to IBKR is away. Reconnect Now ends the good connection, gets 2110, and at the 1102 Keel opens one more connection. Settings says the same.
- **Expected:** IB Gateway is open but has no connection to IBKR. It comes back by itself. No attempts, no Reconnect Now.
- **Where:** Sources/KeelIB/IBBroker.swift:703
- **Repair:** The sentence exists (start.serversAway, Localizable.strings:3996) and is used only at the start; use it for the banner and Settings (phrase.lostConnection, Localizable.strings:173) when the reason is 1100 or 2110, and leave the button out.

### REH-X7 (3) After a few short interruptions Keel's own ceiling for candles is reached: the look back for missed alerts then waits far too long, and the word for it blames IBKR

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+3, Held; ten times gateway.sh mock-outage-1 drop, one each 25 seconds; look at the bell > Alerts and at the 5 minute charts of Mine
- **Seen:** 36 to 39 history questions per reconnect at first, 5 and 6 at the seventh and eighth, none sent at the ninth and tenth (question waiting: Keel's own ceiling for larger candles in ten minutes). The alert says: Not looked back yet: the history of IBKR does not answer. That is untrue: IBKR answers, Keel does not ask. Five of the ten interruptions between 10:47 and 10:50 were looked up only at 11:35:18, 45 minutes later; history had answered at 11:08 and at 11:30:17, but the pause between two looks stays at five minutes (11:30:17 to 11:35:18). The banner says Nothing was missed all the time.
- **Expected:** One second of interruption asks for the candles of that gap only, what an alert needs goes first, and the word names the true reason.
- **Where:** Sources/KeelCore/KeelStore+AlertWatch.swift:487 and :334, Sources/KeelIB/IBBroker+History.swift:317
- **Repair:** The questions for alerts go out as outOfSight and share the 160 with candles nobody looks at: give them a place of their own in front. Ask only for the gap (1800 S is enough for most) and for lines out of sight only when they come into sight. Look again at once when the connection or the history is back (nextLook = now). A sentence of its own when Keel itself is waiting.

### REH-X8 (2) A broken price farm (2103) shows on Trade and on the chart tiles only; Portfolio, the account figures and the strip go on as if live

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 data off; cmd+1; cmd+3; cmd+n; Settings > Connection; wait a minute
- **Seen:** Portfolio, figures and strip have no mark at all after more than a minute; tiles and order window say Frozen without a reason; the old banner Reconnected ... Nothing was missed stands above all of it; Settings says Streaming beside Broken (2103, 2105).
- **Expected:** One sentence at the top of every page (IBKR's prices are away since ...) and the same mark on every price.
- **Where:** Sources/KeelCore/MarketStripViewModel.swift:147 and Sources/KeelApp/Trade/ListPaneView.swift:684
- **Repair:** The mark follows the freshness of the quote (feed state) and not only the connection; the banner has a third state for a broken farm. PLAN A94 point 3 is near to it but does not name this case.

### REH-X9 (1) Banner counts wrongly: Caught up: 0 one-minute bars and 1 fill

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+1; gateway.sh mock-outage-1 server off; fill the option order; server on
- **Seen:** The number of candles is 0 after every outage (candlesFilledIn 0 in the log every time), also after 20:01 minutes, when all the missing candles did come: The connection was down for 20:01. Caught up: 0 one-minute bars and 1 fill.
- **Expected:** Only what was missed is named: 1 fill while away.
- **Where:** Sources/KeelIB/IBBroker+History.swift:327
- **Repair:** The summary is told before the candles arrive (IBBroker.swift:674). Leave the candles out of the sentence, or tell it when they are there; never a part with 0.

### REH-X10 (1) The review has no mark of old prices during an outage

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+2, NVDA, Buy, Review; gateway.sh mock-outage-1 server off
- **Seen:** Confirm is held back with its reason, but the price and the bid x ask in the head of the sheet look live; the order window behind it has the mark.
- **Expected:** The same mark Frozen since in the head of the review.
- **Where:** Sources/KeelApp/Trade (head of the review sheet; exact line not found)
- **Repair:** Take the mark of the order window over into the head that both share.

### REH-X11 (1) The same candle lines are ended twice at IBKR

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+3; gateway.sh mock-outage-1 server off; server on; look at the messages
- **Seen:** cancelHistoricalData goes out twice for the same eight numbers, once at the 1100 and once at the 1102.
- **Expected:** Once. IB answers the second one with an error 366 (from IB's error list, not seen in the mock).
- **Where:** Sources/KeelIB/IBClient.swift:3424
- **Repair:** Forget the number of a line when its cancel has gone out.

### REH-X12 (1) With the option chain open the log fills with do preview-chain-contract refused

- **Steps:** open.sh mock-outage-2 new rehearse at 2026-12-22T10:30; add the 18 stocks of the mock to the list Mine; cmd+3, tab Mine, Pop Out; cmd+2, NVDA, cmd+o; look at the log
- **Seen:** 960 lines in nine minutes; after an hour 7494 lines, 2247 of 6209 KB, a third of the file. The rule of the lines left out leaves only about half of them out.
- **Expected:** Nothing that the person did not do stands in the log as a deed.
- **Where:** Sources/KeelCore/Trading/KeelStoreTrading.swift:1092
- **Repair:** Return before the logged act when the contract is the same as before or no preview is open.

### REH-X13 (1) The total of Day P&L in Portfolio is cut from 10,000 on

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+1; gateway.sh mock-outage-1 price NVDA 192
- **Seen:** +10,267... in the last row of the table.
- **Expected:** The whole number; a money figure is never cut.
- **Where:** Sources/KeelApp/Portfolio (last row of the table; exact line not found)
- **Repair:** Let the width of the column follow the total as well, or give the total the room of the empty cell beside it.

### REH-X14 (1) Candles until Tue, Dec 22. names today without a time

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 history off; cmd+2, TSLA
- **Seen:** IBKR's history is not answering. Candles until Tue, Dec 22.
- **Expected:** Candles until 10:35 AM.
- **Where:** Sources/KeelCore/Resources/en.lproj/Localizable.strings (the sentence of the chart; exact line not found)
- **Repair:** For a day that is today give the time.

### REH-X15 (1) The green Live on the day strip stays lit during every outage

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+2; gateway.sh mock-outage-1 server off
- **Seen:** Everything on the page says Frozen, the strip below the chart says Live in green, its clock goes on and stands beside a P&L that stands still (10:53 AM ET, +10,401.00).
- **Expected:** Grey, or the word Frozen.
- **Where:** Sources/KeelApp/Trade/ReplayTimelineBarView.swift:305
- **Repair:** Give the strip the state of the connection.

### REH-X16 (1) After a preview without an answer the review has no way to ask again

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 sleep; cmd+2, TSLA, Buy, Review; wait ten seconds
- **Seen:** IB Gateway did not answer in time. This order cannot be sent. Only Cancel is left.
- **Expected:** Ask Again beside the sentence, or Keel asks again by itself when the answers are back.
- **Where:** Sources/KeelCore/Trading/KeelStoreTrading.swift (exact line not found)
- **Repair:** A button that sends the preview once more.

### REH-X17 (2) An order that got no answer is told as sent

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+2, TSLA, Buy, Review; gateway.sh mock-outage-1 sleep; Confirm; look at the page, the bell and Portfolio > Orders
- **Seen:** After three seconds: Sent to IBKR: Buy 100 TSLA, limit 347.41, day order. The bell says Buy limit 347.41 x 100 TSLA placed. The chart shows the green tag of a working order. Only Portfolio > Orders says Sending to IBKR. No word for a minute that IBKR has not confirmed it, although the log has no-answer and doubted. After the reconnect the order is told as cancelled: Cancelled: Buy 100 TSLA, while its row says IBKR does not know this order. It may never have arrived.
- **Expected:** No answer from IBKR yet. Do not send it again; Keel looks as soon as the line is back. Afterwards: This order did not reach IBKR.
- **Where:** Sources/KeelCore/Trading/SentOrderNote.swift:64 and :67
- **Repair:** Tell it as sent only when the first word about this order has come (openOrder or orderStatus); the state doubted exists already in the log, show it. The sentence of the end must not say Cancelled when IBKR never knew the order.

### REH-X18 (1) The mock: prices go on with the farm off, orders fill with the servers away

- **Steps:** gateway.sh mock-outage-1 data off; price NVDA 190. And server off; price NVDA 188
- **Seen:** With data off the command price still sends a quote; with server off the mock goes on filling orders, and it answers a new connection (2110) with new prices, positions and P&L. With sleep the market of the mock itself stands still, so the candles of that time never exist.
- **Expected:** Nothing of this comes before data on or server on; the market goes on while the Gateway sleeps.
- **Where:** Sources/KeelMock/MockGateway+Living.swift:105
- **Repair:** Look at the state of farm and servers before sending or filling; let the market run on while the Gateway is hung.
- A fault of the mock, not of Keel.

### REH-X19 (2) Keel cuts a connection that is alive and busy when only the answer to its heartbeat is late

- **Steps:** open.sh mock-outage-2 new rehearse at 2026-12-22T10:30; add the 18 stocks of the mock to the list Mine; cmd+3, tab Mine, Pop Out; cmd+2, NVDA, cmd+o; leave it alone on a machine with a load of 150 for 22 minutes; look at the log at 21:59:33
- **Seen:** At 10:53:04 the sound of a lost connection and the brown banner, without anything done. The mock was slow to answer questions (the list of the orders took 33 s, the time 27 s), but its prices came all the while, about 200 messages a second up to the last moment. Keel counted two missing answers, ended the connection and began again: 234 instead of 148 questions for prices, and half of the prices stood still afterwards (outage-1).
- **Expected:** As long as anything comes from IB Gateway the connection is not lost. Late answers are a matter of their own.
- **Where:** Sources/KeelIB/IBClient.swift:1367
- **Repair:** Count a heartbeat as missed only when no frame at all has come since the last one (the connection already counts its frames: frameConnection.traffic).

### REH-X20 (1) Reconnect Now shows nothing and begins the count of attempts anew

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 sleep; wait three minutes; press Reconnect Now
- **Seen:** For ten seconds the banner stays as it is (attempt 7), then it says attempt 1, 2, 3. No word that this try has failed.
- **Expected:** Connecting... at once, then Not reached, the next try in 30 seconds.
- **Where:** Sources/KeelIB/IBClient.swift (reconnect; exact line not found)
- **Repair:** Show the try that runs, and go on counting.

### REH-X21 (1) The preview names the time of now beside a price that has stood still for minutes

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 sleep; after five minutes cmd+1, Orders, choose TSLA, Space
- **Seen:** Last 350.66, Regular, 10:56 AM; the price is of 10:51.
- **Expected:** The time of the price.
- **Where:** Sources/KeelApp/Peek (mark of the last price; exact line not found)
- **Repair:** Take the time of the quote and not the clock.

### REH-X22 (1) The lock screen is empty during an outage although Keel has the candles

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 sleep; wait two minutes; cmd+l
- **Seen:** NVDA: an empty chart with Not connected. The candles of NVDA of the same morning lie in Keel's own store and were on Trade a moment before.
- **Expected:** The candles until the outage, marked as standing.
- **Where:** Sources/KeelCore/Workspace/LockScreenViewModel.swift:160
- **Repair:** It shows only 15 minute candles that the lock screen itself fetched before (this was the first lock of this copy). Build them from the 1 or 5 minute candles in the store when there are none.

### REH-X23 (2) As long as the candles since an outage have not come, the price of now is drawn into the last old candle

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; ten times drop, one each 25 seconds; gateway.sh mock-outage-1 sleep (or server off); cmd+2, AVGO, 5m
- **Seen:** At 11:10 the last candle of AVGO is that of 10:45, named Tue, Dec 22, 10:45 AM, Latest, C 172.59: the price of 11:10. Its high was 172.95 a few minutes before and is 172.79 now. TSLA the same at 10:52. The chart says nothing of the missing candles.
- **Expected:** The old candle stays as it was; the price of now stands on its own at the right edge, and a line says that candles are missing.
- **Where:** Sources/KeelCore/ViewModels/ChartSeries.swift:223 (Bar.following and its callers; SeriesStore.swift:333 does it right)
- **Repair:** Take a price into the last candle only when its time lies within this candle; otherwise begin a new one or leave the candles alone.

### REH-X24 (1) A chain that was left during an outage is asked for again at the reconnect and takes the lines of the page, the positions and an alert for some seconds

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; gateway.sh mock-outage-1 sleep; cmd+2, TSLA, cmd+o; cmd+2 (back to the chart); wake
- **Seen:** 102 questions for prices instead of 17 at the reconnect. 26 lines are taken away within a tenth of a second, among them TSLA of the open page, NVDA, SPY, QQQ, MSFT and META; the head says Frozen for four seconds, the alert on QQQ is not measured (no market data line) for six. Then 46 lines of options are ended.
- **Expected:** Only what the page needs now is asked for again.
- **Where:** Sources/KeelIB/IBBroker.swift (openLinesAgain) and Sources/KeelCore/Market/MarketHub.swift
- **Repair:** Take what the pages no longer need out of the list of lines during the outage as well, before the lines are opened again.

### REH-X25 (2) A trading halt is told only by a small tag beside Time & sales

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; cmd+2, TSLA; gateway.sh mock-outage-1 halt TSLA; then Buy and Review
- **Seen:** Halted (IB flag) stands beside Time & sales in the lower half of Trade. The head, the chart (green tag, its countdown goes on), the list, the order window and the review say nothing; the order window and the review say Working now.
- **Expected:** Halted beside the price in the head, in the order window and in the review, in place of Working now.
- **Where:** Sources/KeelApp/Trade/OrderBookAndTapeView.swift:696 (the only place that shows it)
- **Repair:** Show the same tag beside the price wherever a head stands, and a line in the review: trading is halted, the order waits until it goes on.

### REH-X26 (1) Every interruption of one second leaves an unread entry and a sound

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; ten times gateway.sh mock-outage-1 drop within five minutes
- **Seen:** The bell goes from 14 to 24 unread: ten times IB Gateway connection lost for 0:01, with ten sounds. The missed alert and the fills stand between them.
- **Expected:** Interruptions close together are one entry (ten times between 10:47 and 10:50), read by itself when nothing was missed; the sound only when it lasts more than some seconds.
- **Where:** Sources/KeelCore/KeelStore.swift (outageRecovered; exact line not found)
- **Repair:** Join an outage to the entry of the last one when less than ten minutes lie between; wait about five seconds with the sound.

### REH-X27 (1) A lost connection is written as a fault, and each kind of loss puts up to 60 MB aside

- **Steps:** open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; ten times drop; sleep; Reconnect Now; look at logs/aside
- **Seen:** Seven lines fault (bars for an alert; connect: Not connected, did not answer in time) for things that are no fault of Keel. After one hour logs/aside of copy 1 holds 183 MB, of copy 2 60 MB.
- **Expected:** A question that failed because the line was gone is no fault. aside grows only by what is needed to find a fault.
- **Where:** Sources/KeelCore/KeelStore+AlertWatch.swift:493 and Sources/KeelCore/KeelStore.swift:4842
- **Repair:** Write a known BrokerError (not connected, no answer) as an ordinary line; put only the last five minutes aside for connection-lost. The limit of 200 MB is by design, so this is small.

### REH-X28 (1) A bulletin of IBKR stands in the bell as a message of Keel

- **Steps:** gateway.sh mock-outage-1 bulletin TEXT; open the bell
- **Seen:** The text comes once and at once, its source below it reads Keel.
- **Expected:** IBKR bulletin.
- **Where:** Sources/KeelCore/KeelStore.swift:3627
- **Repair:** A source of its own for the entries whose id begins with bul-.

## What the first testers had not reached

### REH-R1 (3) A Gateway that hangs without closing is noticed only after 80 to 87 seconds; until then everything looks live

- **Steps:** open.sh mock-rest-1 new rehearse at 2026-12-22T10:30; do.sh: key cmd+2; gateway.sh mock-rest-1 sleep; pictures at 10, 40, 60, 90 s. The same with the order window open (orders) and with What If open.
- **Seen:** At 10, 40 and 60 s: price 184.01, green Latest, replay bar Live, countdown standing at 4:00, book and tape as if live, not one word. Buy and Sell and the order window can be used. Even after Keel's own preview ended with 'IB Gateway did not answer in time' the quote beside it still says Latest. The banner and the dimming come after 80 to 87 s (by design 60 to 90 s).
- **Expected:** Within about 10 s in hours in which prices flow: 'No prices since 10:30:36', prices dimmed, a warning in the order window and the review.
- **Where:** Sources/KeelIB/IBClient.swift:53-54, 1340-1395
- **Repair:** When nothing at all has come for 5 to 10 s although lines are open and the market is open, or when a preview or another question ran out of time, send reqCurrentTime at once; without an answer in 5 s mark the prices as standing still. Keep the 30 s heartbeat for the quiet hours.

### REH-R2 (3) The times Keel says about a hang are too late by up to 90 s, and 'Nothing was missed' is not true

- **Steps:** As rest-1, then gateway.sh mock-rest-1 wake after about 2:25.
- **Seen:** Last message 10:30:36. Keel says 'Not connected to IB Gateway since 10:32:03', 'Frozen since 10:32:03', afterwards 'Reconnected at 10:33:00 AM. The connection was down for 0:58. Nothing was missed.' The look back of the alerts begins at the same late moment (log: recovered lostAt 10:32:03), so an alert whose price was reached and left again in the first 80 to 90 s is never told. The alert loss is shown by the code and the log, not by a missed alert (the mock sends 'price' even while asleep).
- **Expected:** The time of the last message that came: 'since 10:30:36', down for 2:24, and the look back from there.
- **Where:** Sources/KeelIB/IBClient.swift:1375 (outageLostAt = timeoutInstant); Sources/KeelCore/KeelStore+AlertWatch.swift:89-93
- **Repair:** Keep the moment of the last received message and use it as lostAt.

### REH-R3 (2) A preview that IB Gateway did not answer in time is a dead end

- **Steps:** open.sh mock-rest-2 new rehearse orders at 2026-12-22T10:30; open the order window, Review; before the preview is there gateway.sh mock-rest-2 sleep; wait; wake.
- **Seen:** Red: 'IB Gateway did not answer in time. This order cannot be sent.' It stays although the Gateway answers again; there is no Try Again and Confirm stays locked. Only Cancel and Review anew helps, then the preview comes.
- **Expected:** Try Again beside the sentence, and Keel asks again by itself as soon as the Gateway answers.
- **Where:** Sources/KeelCore/Trading/OrderReviewViewModel.swift (string review.fact.noAnswer)
- **Repair:** A state 'timed out' that can be asked again, with one button and one automatic new question after the first answer of any kind.

### REH-R4 (2) After 8 PM the day that just ended loses its hours: fills say 'Closed', shading and names of the sessions leave the chart

- **Steps:** open.sh mock-rest-3 new rehearse orders at 2026-12-22T19:57; look at Trade and at Filled before and after 8:00 PM.
- **Seen:** Before 8 PM: shaded After-hours, Pre-market, Overnight with names. After 8 PM: no shading and no names for the whole day; a fill at 7:45 PM stands as 'Closed · ARCA' in Filled, while the preview of the same fill says 'After-hours' in its fact and 'Closed | Regular | Closed' above its chart.
- **Expected:** 7:45 PM stays After-hours; the shading of the ended day stays.
- **Where:** Sources/KeelIB/IBClient.swift:2150-2216 (only the SCHEDULE with regular hours is read there, and its intervals become the trading intervals of every day the contract details no longer name); Sources/KeelDomain/Hours/SessionSchedule.swift:580-605
- **Repair:** Take the trading intervals of a past day from the schedule with useRTH 0 (tradingSchedule in IBBroker+History.swift:514 already asks both), or leave them empty so that the standard hours hold; the regular schedule gives only the regular session.

### REH-R5 (2) What If gives an option of 24 days a price of 0.00 at minus 5 %

- **Steps:** Portfolio, What If, -5 %, look at SPY Jan 15 620 Call and 630 Call.
- **Seen:** 620 Call from 6.44 to 0.00 (Black-Scholes with 15 %, the volatility IB gives and its price fits, says about 0.52 to 0.62); the short 630 Call wins its whole price. So both the loss and the win are too large.
- **Expected:** About 0.55; never 0.00 with 24 days left while the strike is 6 % away.
- **Where:** Sources/KeelDomain/Portfolio/WhatIfEngine.swift:205-270
- **Repair:** The shown price 6.44 fits 15 % with an interest rate of 0 (computed by hand); with a rate of 4.5 % the model says 7.18 before and 0.62 after, a change of -6.56, more than the price, so it is cut at 0. How large the fault is with real IB volatility is not known. The level is the price of the market, the change is of a model with an interest rate and a volatility that do not give that price (BS(new) - BS(old) can be larger than the price, then it is cut at 0). Solve the volatility from the shown price first and take the model price itself after the shock.

### REH-R6 (2) After the close the order sentence names the wrong end: 'regular hours (until 1:00 PM ET)' for an order that starts Monday

- **Steps:** open.sh mock-rest-7 new rehearse orders at 2026-12-24T12:58; wait until 1:01 PM; Portfolio, AAPL, key b, Review, tick, Confirm.
- **Seen:** Form, review and the line after sending say 'Buy 100 AAPL, limit 221.31, day order, regular hours (until 1:00 PM ET)' at 1:01 PM, and right below 'Starts Monday 9:30 AM ET.' The bar shows today's 9:30 to 1 PM in blue with Now at its end. The list Orders says it right: 'Waits for Monday 9:30 AM ET.'
- **Expected:** 'regular hours (Monday, until 4:00 PM ET)' and the bar of the day in which the order works.
- **Where:** Sources/KeelCore/Resources/en.lproj/Localizable.strings:3357 (ticket.fact.clause.regularUntil); its caller takes the close of the running trade date
- **Repair:** Take the end from the same session that gives 'Starts ...'. Probably the same between 4 PM and 8 PM on every day (not tried); after 8 PM it was right ('Starts at 9:30 AM ET tomorrow', until 4:00 PM).

### REH-R7 (2) 'Sent to IBKR' stands there for an order on which IBKR has not said a word

- **Steps:** open.sh mock-rest-2 new rehearse orders; key b, Review; gateway.sh mock-rest-2 sleep; tap Confirm; wait 8 s.
- **Seen:** After 3 s the review closes and the line says 'Sent to IBKR: Buy 100 NVDA, limit 184.99 ...'; chart and Portfolio count it as a working order, while the log says of the same order 'no-answer ... doubted'. After ending and opening Keel the notice still reads 'Buy limit 184.99 x 100 NVDA placed' and the order is gone (this second half is REH-O23).
- **Expected:** 'No answer from IB Gateway yet. Do not send it again.' in the warning colour; 'placed' only after IBKR's own number has come.
- **Where:** Sources/KeelCore/Resources/en.lproj/Localizable.strings:1753 (review.sent); the registry already knows the state 'doubted' (Sources/KeelIB/IBOrderRegistry.swift)
- **Repair:** Carry the doubt to the line, the tag on the chart, the row and the notice. Fits A95 item 1.

### REH-R8 (2) New Alert opened from Trade shows 'Waiting for IB history' for up to 15 s, although the chart behind it has the same candles

- **Steps:** open.sh mock-rest-2 rehearse orders; key cmd+2, wait 1 to 2 s, tap Alert...; pictures after 1, 4 and 10 s. Close and open it again at once.
- **Seen:** Still waiting after 4 s; log: bars NVDA 5m for alerts.window took 6.3 s and 13.7 s, while the same question for trade.chart took 0.06 s two seconds earlier. The second question (4 D of 5 mins) was held back until 15.5 s after the identical one of the chart (apparently the rule of IB for identical questions within 15 s; concluded from the times). Closed and opened again it begins anew. The Mac was busy (load 67 to 100), but the wait is Keel's own.
- **Expected:** The preview at once, from the candles that are already there.
- **Where:** Sources/KeelCore/Market/MarketHub.swift (series keys with isLive true and false are asked separately; exact line not found)
- **Repair:** Serve a question for candles from a series that another place has loaded with the same symbol, size, hours and span, live or not; a question of an open window never waits for the 15 s of its own twin.

### REH-R9 (1) Each visit to Trade asks about 25 history questions for the replay bar again and throws most of them away

- **Steps:** As above: change between Trade and another page a few times; look at the log lines broker/bars with for = trade.replayBar.
- **Seen:** About 25 to 30 questions within 0.1 s at each visit (1m, 1h and 1D of every held stock, SPY 1m three times), most still waiting in Keel's queue when the page is left, then dropped and asked anew at the next visit; 154 HistoricalDataRequest in 3.5 minutes, 4,297 log lines of the kind 'question'. Settings, Data Budget says at the same time 'History requests in the last 10 minutes: 0 of 60'.
- **Expected:** What was asked stays asked and is used at the next visit; the bar asks only when the pointer needs it; the counter says what it counts.
- **Where:** Sources/KeelCore (needs of trade.replayBar); Sources/KeelIB/IBClient.swift:1972-1975 (historyWeightUsedInWindow)
- **Repair:** Keep the finished answers per day and symbol, merge the three SPY questions, and say 'small candles' beside the counter if it counts only those.

### REH-R10 (1) The daily log grows faster than its own limit, and the last-minutes files write several GB a day

- **Steps:** open.sh mock-rest-5 new rehearse, leave Portfolio open 33 minutes with one alert; sizes every 15 s (rest/disk.txt).
- **Seen:** Gateway copy: keel-2026-12-24.jsonl 1.05 MB after 33 min without a hand on it, about 46 MB for a day (the log calls 15 MB of a day 'too-much' and writes a fault); the two last-minutes files reached 32 MB in the first 8 to 13 min and then turned over at about 2.6 MB a minute, some 3.5 GB written per day, and hold no more than about 20 minutes; folder between 41 and 68 MB, does not grow further. data/alerts.json (3.9 KB) is written about every 13 s (148 times), only because lastEvaluatedValue changed; alerts-watched.json 24 times. Demo market: folder 14.4 MB after 30 min, alerts.json 186 times.
- **Expected:** Nothing is written to data/ while nothing changed for the person; a quiet day stays under the limit of the log.
- **Where:** Sources/KeelStorage/Log/LastMinutes.swift:17-19; Sources/KeelStorage/Log/LogCore.swift:646-653; Sources/KeelCore/KeelStore.swift:3212 (saveAlerts)
- **Repair:** Keep the last evaluated value of an alert in memory and save it at the end and once every few minutes; group the repeated lines 'data', 'state' and 'in' further; pack the last minutes (they are text) or leave out repeated quotes.

### REH-R11 (1) 'Reconnected at ... Nothing was missed.' stays until Dismiss

- **Steps:** gateway.sh NAME drop, let it come back, wait.
- **Seen:** The blue banner was still there 13 minutes later on every page, and hides 'View only' in a reading copy (compare REH-F11 and A94 item 6).
- **Expected:** It goes away by itself after a while when nothing was missed.
- **Where:** Sources/KeelCore/PhraseBook.swift:161
- **Repair:** Take it away after about a minute, or put it only into Notifications.

### REH-R12 (1) History says that the running day 'is not imported yet'

- **Steps:** Import a statement up to Dec 21, look at History on Dec 22 with trades of today.
- **Seen:** 'Dec 22 is not imported yet.' while the trades of Dec 22 stand right below as Today; IBKR has no statement of a running day.
- **Expected:** Today is never named as missing.
- **Where:** Sources/KeelCore/History/HistoryViewModel.swift:123
- **Repair:** Leave the running trade date out of the missing days.

### REH-R13 (1) Zero is green

- **Steps:** open.sh mock-rest-4 new rehearse two; change to the second account.
- **Seen:** Day P&L 0.00, Unrealized 0.00, Realized today 0.00 and the totals of an empty account stand in green; History shows 0.00 in grey.
- **Expected:** Zero has no colour.
- **Where:** Sources/KeelCore/ViewModels/AccountHeaderViewModel.swift:16-31
- **Repair:** 0 (and what rounds to 0.00) gives the neutral tone.

### REH-R14 (1) After midnight Filled is empty, but Cancelled and Realized today keep the day before

- **Steps:** open.sh mock-rest-4 new rehearse at 2026-12-22T23:57; look after 12:00 AM.
- **Seen:** Filled 0; Cancelled 2 with 10:55 PM and 10:17 PM under the sentence 'cover today only'; Realized today +343.10.
- **Expected:** Both lists follow the same day (GATEWAY-FACTS: IB gives neither after midnight).
- **Where:** not found
- **Repair:** Take both lists by the same calendar day in New York; let Realized today follow IB's own figure and name its day.

### REH-R15 (1) New Alert on a Saturday watches only from Monday and does not say so

- **Steps:** open.sh mock-rest-4 new rehearse at 2026-12-26T12:00; Trade, Alert...
- **Seen:** Prices move (weekend session), Hours stands at 'Pre-market to After-hours, 4:00 AM-8:00 PM ET', Add Alert is offered without a word that nothing is watched before Monday 4:00 AM.
- **Expected:** 'Watched from Monday 4:00 AM ET' beside the hours, or 24/7 offered.
- **Where:** not found
- **Repair:** One line under Hours when the present moment is outside the chosen hours; the same at night.

### REH-R16 (1) Marks on the replay bar stand to the right of Now

- **Steps:** open.sh mock-rest-3 new rehearse at 2026-12-22T19:57; Trade; look at the bar at 8:01 PM; also at 960 points with many notices.
- **Seen:** Notices of the present minute are pushed apart to the right and stand behind the knob, in the future; at 960 points they fill the whole bar.
- **Expected:** No mark right of Now; crowded marks are put together.
- **Where:** Sources/KeelApp/Trade/ReplayTimelineBarView.swift
- **Repair:** Push apart to the left of Now, and join marks when they do not fit.

### REH-R17 (1) In light the quietest session is the brightest piece of the replay bar

- **Steps:** shift+cmd+l, Trade.
- **Seen:** Overnight is plain white between grey pieces and looks selected; in dark it is the darkest piece.
- **Expected:** The same order of brightness as on the chart in both looks.
- **Where:** Sources/KeelApp/Trade/ReplayTimelineBarView.swift:781-787 (overnight = theme.panel)
- **Repair:** A colour of its own for overnight in light.

### REH-R18 (1) At 960 points the chosen row hides its own numbers, and Trade shows no bid and ask at the top

- **Steps:** size 960 900; Portfolio, choose NVDA, Space; Trade.
- **Seen:** With the preview open the buttons Add, Reduce, Close, Options lie over Qty, Last and Unrealized of the chosen row. On Trade the header drops Bid x Ask, range and volume although there is room between price and Buy.
- **Expected:** The numbers of the chosen row stay readable (the preview has the same buttons); bid and ask are the last to go.
- **Where:** not found
- **Repair:** Leave out the row's buttons while the preview is open at this width; drop range and volume before bid and ask.

### REH-R19 (1) The list of alerts breaks a line between the sign and the amount

- **Steps:** Bell, Alerts, with an alert of the account.
- **Seen:** 'Account P&L today above +' and '$10,000' on the next line.
- **Expected:** Sign and amount stay together.
- **Where:** not found
- **Repair:** A joining character between sign and amount in the sentence.

### REH-R20 (1) Mock: price goes on while the Gateway sleeps

- **Steps:** gateway.sh NAME sleep, then price NVDA 170.
- **Seen:** The new price reaches Keel, so what an alert misses during a hang cannot be tried.
- **Expected:** Nothing leaves the mock between sleep and wake.
- **Where:** Tests/KeelRehearsalKit/RehearsalCommands.swift:66
- **Repair:** The word price waits for wake.
- A fault of the mock, not of Keel.
