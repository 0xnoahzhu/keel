# The Rehearsal on a Mock Gateway, 2026-12-23

Testers used the packaged app by mouse and keyboard, in hidden copies, against Keel's own mock of IB Gateway behind a real socket on this Mac. The app is the one of `5b958c0`; what the steps `A81` to `A86` repair at the same time was known to them and is not listed. Weights: 3, wrong money, a wrong side, or nothing can be done; 2, it stands in the way in normal use; 1, small. The steps that repair it are named in `docs/dev/PLAN.md`.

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
