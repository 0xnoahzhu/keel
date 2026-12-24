# The Repairs of the Rehearsal, Proved by Hand

On 2026-12-24 testers opened the app that holds the repairs of `REHEARSAL-1.md` and `READ-3.md` on the mock gateway and repeated by hand what had been wrong. This page has what they found beside it. The names of the finds stand in `PLAN.md` where a step repairs them. All prices, sizes and accounts are those of the mock.

Weight: 3 = before the owner trades with it (a wrong order, money, a number or a state one would trust and that is wrong), 2 = a fault in normal use, 1 = small.

## Closing, Changing, Cancelling, Sending

Repeated: 59; gone 56, still there 1, changed 2, not repeated 0.

- `REH-O6` changed: With a long selling trailing stop limit in the list (Chinese) TIF and Hours stay; only Distance goes, and the row is not cut.
- `REH-F13` changed: The builder now shows IB's own preview ('Margin: IB preview'), no estimate of its own. 100 shares and a call: 'Buying power used $131', because the mock answers a combination with shares with margin change 0. Only a real preview can show whether the figure is right.
- `Close an option whose bid is gone` still: No bid, ask 0.02: the closing limit is the old last price 5.47. See orders-12.

### PRF-orders-9 (3) Keel ends while it closes a position (stop cancelled, sale not yet sent): the next start says nothing, the position stands without its stop

- **Steps:** MSFT 120 with Sell stop 443.02, Close..., tick; gateway.sh NAME sleep; Confirm; Keel ends (Quit Keel > Quit Anyway, or a crash) while the cancel still reaches the Gateway and the sale never leaves; open.sh NAME rehearse orders. zsh proof/orders/cutrun.sh 5 does it by itself: it ends the copy hard, 5 ms after the wake-up.
- **Seen:** The question at quitting says 'An order is on its way to IBKR: Sell limit 451.73 x 120 MSFT. IBKR has not confirmed it yet. If you quit now, Keel looks for it at the next start.' In truth the sale was not sent, only the cancel of the stop. At the next start: no band, no word at the bell, no stop, Orders 0; the newest line at the bell is 'Sell stop 443.02 x 120 MSFT placed'. unanswered-orders.json was empty.
- **Expected:** The start tells: 'MSFT was not closed: the closing order was not sent. The stop 443.02 is cancelled, the position has none.' The question at quitting says what is under way: the stop is being cancelled, the sale has not been sent, MSFT may stand without a stop.
- **Place:** Sources/KeelCore/Trading/OrdersOnTheirWay.swift:57 (writeDown runs only when the broker names the order, that is after the cancels of a close); :290 asksBeforeQuitting; Sources/KeelIB/IBBroker+Closing.swift
- **Repair:** Write the entry of a closing order (draft and the orders it replaces) to unanswered-orders.json before the first cancel leaves; strike it out when the sale was answered or the failed close was told. At the start compare: replaced order gone and no sale = tell it with needsAction. A text of its own for the question at quitting while a close waits for its cancels.

### PRF-orders-5 (3) Risk $ with the stop switched off: Review and Confirm stay open, the number of shares comes from a stop that nobody sees, and 'Loss at the stop' is shown though no stop is sent

- **Steps:** Settings > Trading > attach a stop and a target on. AMD, key b, Risk $, switch Stop and target off. Limit 138, Tab, Review, tick, Confirm
- **Seen:** Red: 'Risk $ needs a stop', yet Review... works. With the limit at 141 it says 73 shares; at 138.00 it says 'Buy 2,171 AMD', $299,598, 122.8% of net liquidation, 'Loss at the stop -$217.10, 0.07% away'. The mock got BUY 2171 LMT 138 GTD and no stop at all. The old stop price 137.90 is still in the draft.
- **Expected:** Without a stop no number of shares, no Review, no 'Loss at the stop'
- **Place:** Sources/KeelDomain/Orders/OrderDraft.swift:725 (the quantity takes bracketStopPrice without asking hasBracket); Sources/KeelDomain/Orders/TicketCalculator.swift:341 (hasBracket || sizeMode == .riskDollars)
- **Repair:** In both places ask for hasBracket: the quantity is then 0 and riskSizingNeedsStopMessage (TicketCalculator.swift:381) shuts Review.

### PRF-orders-3 (3) Selling a held spread is calculated as if the short leg were not held: 'Largest gain Unlimited', 'Largest loss -$1,265' for an order that ends both legs

- **Steps:** Held: 5 long SPY 620 C, 5 short SPY 630 C. Options, Jan 15, click Bid of 620 and Ask of 630, both x 5, Review
- **Seen:** Builder and review: 'Largest gain Unlimited', 'Largest loss -$1,265.00', breakeven 633.55, chance of profit 21 %, buying power used $4,998, a curve that rises without end. The leg list has 'Held 5 620 Call' and says nothing of the held short 630 calls.
- **Expected:** Both legs only close: nothing is left, no largest gain or loss, buying power freed
- **Place:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:304 (heldOptions takes only legs with quantity < 0)
- **Repair:** Count held short options that a bought leg buys back in the same way (held leg with negative quantity).

### PRF-orders-12 (2) Close with no bid at all (-1 with size 0, the form the real Gateway sends): the limit is the stale last price, 270 times the ask

- **Steps:** Hold 3 NVDA Jan 15 192.5 C (last trade 5.47); gateway.sh NAME price NVDA 100, so that the bid goes and the ask is 0.02; Close..., tick, Confirm
- **Seen:** 'Sell 3 ... limit 5.47', 'Realizes about +$160.08', amount $1,641, while the row of the position says last 0.01, value 3.00. The only word is 'IBKR sends no bid now: the limit does not follow the market'. Confirm cancels the Sell limit 9.18 and sends SELL 3 LMT 5.47, which cannot fill: the position is not closed.
- **Expected:** As with a bid of 0.00: the lower of the last price and the ask (0.02), and the same words that nobody buys now
- **Place:** Sources/KeelCore/Trading/ClosingAtTheMarket.swift:22 and :26 (only bid == 0 is .nobody; a missing bid beside an ask is .missing); Sources/KeelDomain/Orders/OrderDraft.swift:1233 (quote.bid ?? quote.last). docs/dev/GATEWAY-FACTS.md:44 names -1 with size 0 as 'no quote'
- **Repair:** A sale without a bid but with an ask: .nobody(min(last, ask)). In defaultLimitPrice never a last price above the ask (sale) or below the bid (purchase).

### PRF-orders-14 (2) IBKR lost and back within eight seconds while a close waits for its cancels: Keel says 'no connection' for a whole minute, and the sheet cannot be left

- **Steps:** AMD 400 with a stop and a buy limit, Close..., tick; gateway.sh NAME sleep; Confirm; server off; wake; eight seconds later server on
- **Seen:** 1102 came at 14:01:03. Until 14:01:54 the band said 'IB Gateway has had no connection to IBKR since 2:00:54 PM', everything 'Frozen' while the prices moved, and the sheet stood on 'Sending...' with Cancel and Confirm both dead. Then 'The connection was down for 1:00. Nothing was missed.' The red line names only the buy limit; the stop had not been confirmed either.
- **Expected:** Back within a second or two of the 1102; the sheet can be left while Keel waits; both orders named
- **Place:** Sources/KeelIB/IBBroker+Orders.swift:211 and :220 (readFinishedOrders, asked at 14:00:54.900, 8 ms after the 1100, without looking at isUpstreamHealthy); Sources/KeelIB/IBClient+Answers.swift:45 waits 60 s for an answer that never comes, and the reading after the 1102 seems to stand behind it
- **Repair:** Ask only while clientState.isUpstreamHealthy, and on 1102 end every question that was sent while IBKR was away; keep Cancel alive while the sheet waits for cancels.

### PRF-orders-8 (2) The cancel of the stop is confirmed late: sheet and page go on without a word that the position stands without its stop

- **Steps:** MSFT 120 with a stop, Close..., tick; gateway.sh NAME sleep; Confirm; wait 7 s; gateway.sh NAME wake
- **Seen:** The open sheet keeps 'Not sent: IBKR did not confirm in time that this order is cancelled' and a dead Confirm, although the line about the stop has gone from it. After Cancel the page has no note about it either; the old note 'Attach a stop and a target to new orders: on. Undo' from long before comes back in its place. Only the bell tells (with a sound), and its title is 'Sell stop 443.54 x 120 MSFT cancelled'.
- **Expected:** In the sheet 'The stop is cancelled now, the position has none' with Review Again; a warning on the page; 'MSFT has no stop' in the title at the bell
- **Place:** Sources/KeelCore/Trading/OrdersAtClosing.swift:154 (tellEndAfterFailedClose writes the bell only); Sources/KeelCore/Trading/OrderReviewViewModel.swift:651 (the message is made once)
- **Repair:** Post a trading note of kind warning in tellEndAfterFailedClose; make the message of the sheet anew when the order has ended; notes older than a minute do not come back.

### PRF-orders-1 (2) A halted stock is closed and ordered as if it traded: 'Working now', and Close takes the stop away

- **Steps:** gateway.sh NAME halt QQQ; Portfolio, QQQ with a stop, Close..., tick, Confirm
- **Seen:** The review says 'Working now. Ends at 4:00 PM ET.', no word of the halt (the flag is there: only the tag over the book on Trade shows it). The stop is cancelled, the sale waits, 100 QQQ stand without a stop.
- **Expected:** 'Trading in QQQ is halted: the order waits until it goes on' in order window and review, for a close with a stop as a line to tick
- **Place:** Sources/KeelCore/Trading/OrderReviewViewModel.swift (makeWarnings; quote.isHalted is read only in ViewModels/TradeDetailViewModel.swift:958)
- **Repair:** A warning from quote.isHalted, mustTick when a stop goes for the close.

### PRF-orders-2 (2) 'Change Price...' in the note about a closing order that waits puts the keyboard into Quantity: a typed price becomes a number of shares

- **Steps:** Close a position that does not fill, wait ten seconds, Change Price..., type 534.10
- **Seen:** The change window opens with Quantity selected; 534.10 becomes 'Sell 534 QQQ, limit 535.76'. Here the review asks for a tick because 434 are not held; by the code it would not with a larger position (not tried).
- **Expected:** The keyboard in Limit price, its text selected
- **Place:** Sources/KeelApp/BannerAndNoteBarView.swift:169 (openModifyOrderReview); first field in Sources/KeelApp/Trading/OrderWindowSheetController.swift
- **Repair:** Hand on which field takes the keyboard; for a change always the price.

### PRF-orders-4 (2) Closing or selling a long call that covers a sold call says nothing: the sold calls stand naked afterwards

- **Steps:** Held: 5 long SPY 620 C, 5 short SPY 630 C, 200 SPY. Close... on the 620 call, Confirm
- **Seen:** No line; afterwards 5 short 630 calls with 200 shares: three have nothing behind them. For the shares the line exists ('After this sale 2 SPY calls ... have no shares behind them').
- **Expected:** The same line for the sale of a long call
- **Place:** Sources/KeelCore/Trading/WhatBecameOfAnOrder.swift:237 (guard !draft.isOption)
- **Repair:** For the sale of a call compare sharesNeededToCover with and without the sold contracts.

### PRF-orders-13 (2) Without a subscription for prices Close... leads nowhere and does not say so

- **Steps:** open.sh NAME new rehearse at 2026-12-22T11:15 orders noprices; QQQ, Close...
- **Seen:** 'IBKR sends no bid now: the limit does not follow the market.' beside 'No limit yet: waiting for the first bid.' The page knows 'Not subscribed'; the bid never comes, there is no field for a price and no way on. In the order window (Reduce...) the same sale works with a price of one's own.
- **Expected:** 'IBKR sends no prices for QQQ (not subscribed). Enter a limit yourself' with a button that opens the order window with the whole position
- **Place:** Sources/KeelCore/Trading/ClosingAtTheMarket.swift (case .missing); Sources/KeelCore/Trading/OrdersAtClosing.swift:57 (limitProblem)
- **Repair:** Leave out the line about following while there is no limit; after the first second offer 'Enter a Price...' that opens the ticket with side, whole quantity and type Limit.

### PRF-orders-15 (2) Without prices a limit far through the market has no warning, although Keel shows the price in the same window

- **Steps:** noprices; QQQ, Reduce..., 100 shares, limit 300, Review
- **Seen:** 'Sell 100 QQQ, limit 300.00' with Confirm armed and no line at all; the chart beside it says 535.92, the row of the position 535.55. With prices the same order has 'Limit is 44.0% through the market' to tick.
- **Expected:** Measure against the last candle or the mark of the position, or at least the line 'Keel has no price to compare this limit with'
- **Place:** not found exactly: the check behind the text ticket.fact.throughMarket, shown by Sources/KeelCore/Trading/OrderReviewViewModel.swift (makeWarnings); it has no line when the quote has no price
- **Repair:** Take the last close of the small chart when the quote has none.

### PRF-orders-10 (2) The mock turns a selling TRAIL LIMIT round: its stop stands above the market (the mock)

- **Steps:** SPY, key s, trailing stop limit 6.13 / 0.61, Confirm, Orders
- **Seen:** Keel sent SELL TRAIL LIMIT aux 6.13, offset -0.61 without a trailStopPrice; the review said 'now 607.30'. The mock answers trailStopPrice 619.73 with the last price at 613.6; the row says 'held at IB until 619.73 trades'.
- **Expected:** About 607.47, below the market
- **Place:** Sources/KeelMock/WireOrderBookEngine.swift:804 (type.hasSuffix("MIT") is also true for 'TRAIL LIMIT')
- **Repair:** Compare the last word of the type: type == "MIT" || type.hasSuffix(" MIT"), and the same for LIT.

### PRF-orders-6 (1) Beside the docked preview the State column of Orders is cut off in the middle of a word, without an ellipsis

- **Steps:** Orders with an order that waits, Space
- **Seen:** 'Waits for the entry to fill, then for its trigger', 'Waits for SPY above 620.00 and 2:30 PM E', 'Cancelled by Trader · 40 of 100 had' end at the edge
- **Expected:** An ellipsis or a second line
- **Place:** Sources/KeelApp/Portfolio/PortfolioTableView.swift (width of the column State when Distance, TIF and Hours are gone)
- **Repair:** Truncate at the tail, whole text in the help tag.

### PRF-orders-7 (1) A candle that was pinned in the small chart of one order window stays pinned in the windows of every other symbol

- **Steps:** Order window AMD, click a candle, close; open the window of an NVDA option, then AMD Sell
- **Seen:** The head of the small chart says '5:15 AM ... Pinned' instead of the latest candle, in every order window that follows, review included
- **Expected:** A new window begins with 'Latest'
- **Place:** not found (small chart of the order window, Sources/KeelApp/Trading)
- **Repair:** Forget the pinned time when the sheet closes or its symbol changes.

### PRF-orders-16 (1) With two orders on a position the row shows the buy limit and hides the stop behind '+1'

- **Steps:** AMD 400 with Buy limit 134.06, add a stop, Positions
- **Seen:** 'Buy limit 134.06 +1'
- **Expected:** The stop first: whether a position has one is what the eye looks for
- **Place:** not found (order of the tags of a position row)
- **Repair:** Sort protective stops before the others.

### PRF-orders-17 (1) An order with a change that waits does not show that it is being cancelled

- **Steps:** AMD stop 138.27 with the unsent change 139.50 in its row; gateway.sh NAME refusecancel 202 TEXT; Cancel..., Cancel Order
- **Seen:** For the seconds until IBKR answers the row goes on saying '-> 139.50 · Modify...' with Modify and Cancel alive, and the note above is still the one of the refused cancel before. Nothing says 'Cancelling: may still fill'.
- **Expected:** 'Cancelling: may still fill', buttons dim, the old note gone, the draft of the change dropped
- **Place:** Sources/KeelApp/Portfolio/PortfolioTableView.swift (cell State; exact line not looked up)
- **Repair:** Draw the pending change only while the order is not being cancelled; dismiss the note about an order when a new cancel of it leaves.

### PRF-orders-18 (1) The question before a cancel does not say that the position then has no stop

- **Steps:** AMD 400 with Sell stop 138.27, Orders, Cancel...
- **Seen:** 'Cancel this order? Sell 400 AMD, stop 138.27 ... It may still fill until IBKR confirms the cancel.'
- **Expected:** One line more: 'It is the only stop of your 400 AMD.'
- **Place:** not found (text of the question about cancelling one order)
- **Repair:** Add the line when no other protective stop covers the position.

### PRF-orders-19 (1) In the review of a changed stop the distance to the last price stands still

- **Steps:** Modify the stop of AMD, Review, wait
- **Seen:** Head 141.22, line 'Stop 139.50, 1.3 % below the last price (141.38)'
- **Expected:** It follows the quote like the limit and the midpoint do
- **Place:** Sources/KeelCore/Trading/OrderReviewViewModel.swift (facts of a change; exact line not looked up)
- **Repair:** Make the facts anew with the quote, also for a change.

### PRF-orders-20 (1) Small chart: the labels of high and low lie on each other or on a line

- **Steps:** Close Position MSFT; order window TSLA with a bracket
- **Seen:** 453.31 under the tag of the order, 447.73 crossed by the average; in j03 the labels 349.95 and 346.08 cross each other
- **Expected:** Labels free of lines and tags
- **Place:** not found (small chart of the order window)
- **Repair:** Put the label on the other side of its mark when a tag or line is there, leave it out without room.

### PRF-orders-11 (1) The mock's preview of a combination with shares leaves the shares out: margin change 0 (the mock)

- **Steps:** NVDA > Options, Buy 100 sh, a call, look at the builder; covered call on 600 shares held, Review
- **Seen:** What-if BAG 100 NVDA + 1 call, limit 184.93: initMarginChange 0.0, equityWithLoanChange -131; so 'Buying power used $131' for $18,498. The mock also adds 23,107 for six covered calls on 600 shares held.
- **Expected:** The margin of the shares, about 4,600 to 5,500; nothing for covered calls
- **Place:** Sources/KeelMock/WireOrderBookEngine.swift (what-if of a BAG; exact line not looked up)
- **Repair:** Count the stock leg like a stock order, and the shares held for short calls.

### PRF-orders-21 (1) The mock fills an order on a halted stock after a change (the mock)

- **Steps:** gateway.sh NAME halt QQQ, order on QQQ at work, change its price
- **Seen:** It fills at once
- **Expected:** No fill while the stock is halted
- **Place:** Sources/KeelMock/WireOrderBookEngine.swift (fillIfPossible; exact line not looked up)
- **Repair:** Ask for the halt in fillIfPossible.

## What Became of an Order, Previews, History, Replay

Repeated: 40; gone 33, still there 0, changed 4, not repeated 3.

- `REH-O17` changed: Clean at 1440, and clean in Chinese at 960. In English at 960 the selected order still shows a remnant of the quantity between Modify and Cancel, and State is cut to "Sta/Wo". See fates-18.
- `JN3-S6` changed: The note after ten seconds now carries the minute of the quote. In a copy with delayed prices it says "The bid was 532.99 at 10:32 AM ET" without the word delayed, although the review of the same order had said it. See fates-10. A frozen quote was not tried.
- `JN3-W6` changed: In a copy without prices the wrong breakeven can no longer be set from the chain, because the New Alert window does not stay: Add Alert... opens and closes it at once without a word (see fates-9). With a price the breakeven is right (535 call at about 6.9: 541.94). A working order on an option that is not held was not tried.
- `JN3-W-X1` changed: The figure of -1 now reads Unlimited in both languages, but four of them do not fit the line and run out of the popover. See fates-1.

### PRF-fates-1 (2) Margin outlook: the day trades of the next four days run over their label and out of the popover

- **Steps:** open.sh mock-fates-1 new rehearse orders at 2026-12-22T10:30; click the excess liquidity figure in the header
- **Seen:** With IBKR's -1 the word Unlimited is drawn four times from the right without a limit. It covers "The next four days" and leaves the popover on the left, in English and in Chinese (ca1.png). The mock sends -1; IB does so for accounts above 25,000.
- **Expected:** One Unlimited, or values that stay inside the popover
- **Place:** Sources/KeelApp/Portfolio/MarginOutlookPopover.swift:299
- **Repair:** When every coming day is unlimited draw the word once; else stop drawing at the end of the label or use a second line.

### PRF-fates-2 (2) Replay of today: the net liquidation of a fixed past moment moves with the market of now

- **Steps:** Rehearsal copy; Trade menu, Replay a Trading Day, today; stop at 9:28 AM; watch the header for a minute
- **Seen:** Net liquidation at 9:28 went 247,923.50, 247,852.80, 247,628.30 while the replay stood still.
- **Expected:** One figure for one moment
- **Place:** Sources/KeelDomain/Portfolio/PastAccount.swift:282
- **Repair:** nonPositionBalanceNow takes IB's net liquidation of up to 3 minutes ago less a position value at live prices. Take the balance from IB's cash figures, or keep it fixed while the replayed moment stands.

### PRF-fates-3 (2) Replay of today shows the working orders of now at a moment before they were placed

- **Steps:** Place or change orders at 10:33; replay today and stop at 9:28 AM; look at the Orders tab and the chips of the positions
- **Seen:** Orders placed or changed at 10:33 to 10:34 stand in the tab, its count and the chips at 9:28. Orders that worked then and are gone now are missing.
- **Expected:** Only orders known to have worked then, or a sentence that these are the orders of now
- **Place:** Sources/KeelCore/KeelStore.swift:1214
- **Repair:** effectiveOpenOrders: leave out orders whose known placing time lies after the replayed moment, or show a line that says orders of now.

### PRF-fates-4 (2) Replay of a past day: the strategy panel mixes the share price of then with option prices of now

- **Steps:** Replay Dec 21; NVDA, Options; Covered call template
- **Seen:** Share price 178.55 of then with an option at 5.05 of now (market 190.88): net debit, breakeven 183.59 and 68 % chance are all wrong. Review is off with a reason. After Back to Today it is right.
- **Expected:** Both prices of one moment, or dashes in a replay
- **Place:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:377
- **Repair:** While replaying take the live share price as spot, as the chain does, or show dashes for debit, breakeven and chance.

### PRF-fates-5 (2) An order that did not reach IBKR gives no macOS notice and no sound

- **Steps:** Send an order and lose the server before the answer (gateway.sh drop / server off); put the app in the background; let it reconnect
- **Seen:** The bell has one unread entry. No notice of macOS and no sound; the log says left out, off in Settings. The kind order is off by default.
- **Expected:** Told as loudly as a refusal: the person believes that the order works
- **Place:** Sources/KeelCore/Trading/OrdersOnTheirWay.swift:176
- **Repair:** Use preferenceKind and soundCue .reject also for the fate .notArrived, not only when a stop is gone.

### PRF-fates-6 (2) An exercise whose answer was lost leaves nothing in the bell

- **Steps:** Exercise 3 NVDA calls, lose the connection before the answer, close the sheet, open the bell
- **Seen:** No entry. Only a new review of the same exercise knows that some were sent.
- **Expected:** An unread entry that the answer is missing and that TWS or the portal shows it
- **Place:** Sources/KeelCore/Trading/OrderAnswers.swift:447
- **Repair:** Write a notification in tellOfLeftExercises, as is done for an order whose answer was lost.

### PRF-fates-7 (2) Selling the bought leg of a spread does not say that sold calls stay without cover

- **Steps:** Rehearsal positions: SPY 200 shares, long 5 of 620 C, short 5 of 630 C. Close the 620 C.
- **Seen:** The review has no warning, although after it 3 of the 5 sold calls have neither shares nor a bought call. Closing the 200 shares does warn.
- **Expected:** The same warning with a tick
- **Place:** Sources/KeelCore/Trading/WhatBecameOfAnOrder.swift:238
- **Repair:** soldCallsWarning leaves out every option (guard !draft.isOption). Allow a sale of a held long call and count shares plus the bought calls that remain.

### PRF-fates-8 (2) Chinese preview: with two orders on a symbol the line is half English

- **Steps:** Chinese copy; NVDA with two working orders; Space; Details
- **Seen:** The line of the NVDA orders reads "Sell" in English followed by Chinese words and the price, joined for both orders.
- **Expected:** The whole line in Chinese, as with one order
- **Place:** Sources/KeelCore/Peek/PeekMarketAndNoticeKinds.swift:1408
- **Repair:** Build each part of the joined line (also at 1047) with the phrases of the language, as the single order does.

### PRF-fates-9 (2) Add Alert... on an option of the chain does nothing while the option has no price

- **Steps:** open.sh mock-fates-1 new rehearse orders noprices at 2026-12-22T10:30; Options of AMD; right click a cell of Dec 31 140; Add Alert...
- **Seen:** Nothing appears. The log shows the window alertwin opened and closed within the same second. Buy in the same menu does open its ticket. The same must be expected at night or right after opening the chain.
- **Expected:** The New Alert window, with the breakeven kind off and its reason, or the menu item off with a reason
- **Place:** Sources/KeelCore/Workspace/AlertWindowViewModel.swift:446
- **Repair:** The contract is probably not in contractsById until its first quote (read in the code, not proved): when the menu opens the window, register the chain's contract first (KeelStore.takeOver). Keep the silent close at AlertWindowSheetController.swift:122 for positions that are gone.

### PRF-fates-10 (1) The note after ten seconds does not say that its bid is a delayed one

- **Steps:** open.sh mock-fates-1 new rehearse orders delayed at 2026-12-22T10:30; Close QQQ; before Confirm gateway.sh price QQQ 533 and quiet; Confirm; wait 13 seconds
- **Seen:** The review said "IBKR sends delayed prices only. The bid ... is older than that". The note says "It has not filled yet. The bid was 532.99 at 10:32 AM ET." and offers Change Price....
- **Expected:** The word delayed in the note too
- **Place:** Sources/KeelCore/Trading/ClosingAtTheMarket.swift:197
- **Repair:** When the quote of the review environment is delayed, use a sentence of its own that says the bid is delayed.

### PRF-fates-11 (1) The price "then" in a notice is the open of the running 5-minute bar

- **Steps:** Let an order fill or an alert sound, open the entry in Notifications or its preview
- **Seen:** "NVDA then" 184.35 while it stood at 180.00. SPY shows 613.30 against 613.21 in the same notice.
- **Expected:** The price at that minute, or the price of the fill or alert itself
- **Place:** Sources/KeelCore/Peek/PeekMarketData.swift:430
- **Repair:** Use the close of the last finished one-minute bar before the moment (BarStatistics.swift:296 gives the open).

### PRF-fates-12 (1) The note that an exercise was sent stays after IBKR refused it

- **Steps:** Chinese copy; exercise 3 NVDA calls; let IBKR refuse it late
- **Seen:** The refusal is in the bell, but at the top the note "sent to IBKR: exercise 3 ..." stays for minutes.
- **Expected:** The note turns into the refusal or goes
- **Place:** Sources/KeelCore/Trading/OrderAnswers.swift:499
- **Repair:** When exerciseWasAnswered hears a refusal, replace the note of that exercise.

### PRF-fates-13 (1) Trade, Info during a replay of a past day shows volatility and volume of now without a word

- **Steps:** Replay Dec 21; Trade, Info
- **Seen:** IV 48 %, HV 44.2 % and the 90-day volume are those of now. The preview shows dashes for the same.
- **Expected:** Dashes, or "now" beside them
- **Place:** Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:1410
- **Repair:** Leave these rows as dashes while replaying, as the preview does.

### PRF-fates-14 (1) Trade, Activity in a replay of a past day says that there is no activity

- **Steps:** Replay Dec 21; Trade, Activity of NVDA, Chinese
- **Seen:** "NVDA has no activity", while the Portfolio page says that IB keeps no orders of past days.
- **Expected:** The same sentence as on the Portfolio page
- **Place:** Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:1894
- **Repair:** Use the text for a past day when replaying one.

### PRF-fates-15 (1) English words left in Chinese

- **Steps:** Chinese copy; Notifications, preview of a read entry; Trade, Info of NVDA; preview of an option position
- **Seen:** "Read" as the state of a notice, the next dividend as "Wed, Mar 10 2027", and the head of the preview as "SPY Jan 15 620 C" (ap2).
- **Expected:** Chinese
- **Place:** Sources/KeelCore/Peek/PeekMarketAndNoticeKinds.swift:947
- **Repair:** Localize Read here, the date of the next dividend at TradeDetailViewModel.swift:1470, and the title of an option in the preview.

### PRF-fates-16 (1) History cuts the names of options so that strike and right cannot be read

- **Steps:** Import a statement with option trades; History at 1440, then beside the preview
- **Seen:** "NVDA 2027..." with the strike and the right left out, although free room stands on the right.
- **Expected:** The whole name of the option, or its short form
- **Place:** Sources/KeelApp/History/HistoryRowsTableView.swift:436
- **Repair:** Let the symbol column grow into the free room, or use the short label of the contract.

### PRF-fates-17 (1) Orders beside the preview: the state text is cut hard, without an ellipsis

- **Steps:** 1440 wide, Orders, preview open with a partly filled order and a stop
- **Seen:** "until 173.29 trades" and the text of the filled part end in the middle of a word or number.
- **Expected:** An ellipsis, and the whole text on hover
- **Place:** not found
- **Repair:** Draw the state cell with truncation at its end. The place is in the drawing of the Orders table (Sources/KeelApp/Portfolio/PortfolioTableView.swift, line not looked up).

### PRF-fates-18 (1) At 960 wide in English the buttons of the selected order still lie on the quantity

- **Steps:** English copy, window 960 wide, Orders, select a row
- **Seen:** A piece of the quantity shows between Modify... and Cancel..., and the State column is cut to "Sta" and "Wo".
- **Expected:** Buttons on a plain ground, as in Chinese at 960
- **Place:** not found
- **Repair:** Fill the ground behind the whole group of buttons, not behind each button (PortfolioTableView.swift, line not looked up).

### PRF-fates-19 (1) The 52-week range differs between the preview and Trade, Info

- **Steps:** NVDA: Space, Overview; then Trade, Info
- **Seen:** 113.52 to 243.14 against 115.70 to 241.20.
- **Expected:** One range
- **Place:** Sources/KeelCore/Peek/PeekMarketData.swift:421
- **Repair:** Take IBKR's own 52-week figures first in both places, daily bars only when they are missing (TradeDetailViewModel.swift:1341).

### PRF-fates-20 (1) The banner Reconnected goes by itself and the page jumps under the pointer

- **Steps:** Drop and restore the connection; aim at Close of a row while the banner stands
- **Seen:** The banner went, all rows moved up 36 points, and my click meant for AMD opened the Close sheet of NVDA. The sheet names the symbol, so nothing was sent.
- **Expected:** No movement of the rows under the pointer
- **Place:** Sources/KeelCore/KeelStore+Banners.swift:24
- **Repair:** Let it stay until it is closed, or remove it only while the pointer is not over the table.

### PRF-fates-21 (1) The banner says nothing was missed, although the order sent in that outage did not reach IBKR

- **Steps:** Send an order, lose the connection before the answer, reconnect
- **Seen:** "Nothing was missed." at the top, and in the bell "Did not reach IBKR" for the same outage.
- **Expected:** The banner names the order, or leaves the sentence out
- **Place:** Sources/KeelCore/PhraseBook.swift:174
- **Repair:** In outageSentence, leave the sentence out when an order on its way ended as notArrived in that outage.

### PRF-fates-22 (1) "Time reported by IB Gateway" stands under a notice that IB never sent

- **Steps:** Open the entry of an order that did not reach IBKR
- **Seen:** The time was set by Keel's own clock, but the label says that IB Gateway reported it.
- **Expected:** Just Time, for what Keel found out itself
- **Place:** Sources/KeelCore/Workspace/NotificationsViewModel.swift:649
- **Repair:** Use the label only for kinds that carry a time of IB; another label for order notices of Keel, connection and system.

### PRF-fates-23 (1) Exercise review: contracts already sent exceed those held, and a working sell order for them is not named

- **Steps:** Chinese copy: exercise 3 and later 5 of the same option, review again; then exercise contracts that a sell order works on
- **Seen:** "8 contracts already sent today" while 5 are held (v1). No word that a sell order for the same contracts works (w3).
- **Expected:** A count that says what is still open, and a word about the sell order
- **Place:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:988
- **Repair:** Leave out exercises that IBKR refused or that are done, and add a warning when a working sell order covers the contracts.

### PRF-fates-24 (1) Cancel All asks a second time without saying why

- **Steps:** Open Cancel All; let another order arrive; press Cancel All
- **Seen:** The question comes again with one order more, and nothing tells that a new one came.
- **Expected:** One sentence that an order was added
- **Place:** not found
- **Repair:** Add a line to the question when its list changed since it was opened.

### PRF-fates-25 (1) Entries of one minute stand in the wrong order in the bell

- **Steps:** Send, fill in part and cancel an order within a minute; open the bell
- **Seen:** Within the same minute the entries do not follow the order of events.
- **Expected:** The last event on top
- **Place:** not found
- **Repair:** Sort by the whole time and then by the order of arrival.

### PRF-fates-26 (1) Chinese positions: options inside a group stand without their symbol

- **Steps:** Chinese copy, Positions with NVDA and SPY groups
- **Seen:** The row says only the date, strike and right in Chinese; in English it says "NVDA Jan 15 192.5 Call". TSLA outside a group has its symbol in both.
- **Expected:** The same in both languages
- **Place:** not found
- **Repair:** Use the label with the symbol in Chinese too. If this was decided, leave it.

### PRF-fates-27 (1) Preview of an auction order says that it can still fill for 5 hours

- **Steps:** Chinese copy; a limit on close order at 10:50; Space on its row
- **Seen:** "can still fill today for 5 hours 8 minutes" with a bar, although it fills only in the closing auction at 4 PM.
- **Expected:** Only that it waits for the auction at 4:00 PM
- **Place:** not found
- **Repair:** Leave the line and the bar out for auction orders.

### PRF-fates-28 (1) Small texts

- **Steps:** Seen while walking, Chinese copies
- **Seen:** An English comma in the cancel question (h1); a space in "1.0 %" (y2); the note about the appearance stays or comes back (i1, ai2); the heading IB preview over the errors of an exercise (r4); BOT and SLD in the details of a fill (e7), at NotificationsViewModel.swift:675.
- **Expected:** Plain wording, one style of comma and percent
- **Place:** Sources/KeelCore/Workspace/NotificationsViewModel.swift:675
- **Repair:** Correct each text; none of them changes an order.

### PRF-fates-29 (1) Mock: leverage does not move (the mock)

- **Steps:** Close QQQ (100 shares, 53,580) and read the header
- **Seen:** Leverage stays 2.12 while the stock value falls from 458,000 to 404,832.
- **Expected:** About 1.6 by the changed stock value
- **Place:** Sources/KeelMock/WireScenario+Rehearsal.swift:176
- **Repair:** Compute Leverage-S from the value of the positions and the net liquidation.

### PRF-fates-30 (1) Mock: a combination with shares needs no margin (the mock)

- **Steps:** Covered call on NVDA: buy 100 shares and sell a call as one order; review
- **Seen:** The initial margin does not change and the buying power falls by only $510.
- **Expected:** The margin of the 100 shares
- **Place:** Sources/KeelMock/WireOrderBookEngine.swift:510
- **Repair:** Add the stock leg's margin when a combination holds one.

## The Option Chain, Lines, Prices That Stand Still

Repeated: 32; gone 31, still there 0, changed 1, not repeated 0.

- `REH-V13` changed: No price row, opens near the last close, templates dim with the reason of IBKR in the help tag; but the head now says '33/49 contracts live' with not one price (chain-2).

### PRF-chain-1 (3) The preview shows delayed prices as if they were of now

- **Steps:** open.sh mock-chain-1 new rehearse orders chinese delayed at 2026-12-22T11:00; click 492 304; key space; the same on an order
- **Seen:** The preview (overview and details, positions and orders) shows the delayed price with 'Regular' and the time 11:01 AM and no word Delayed, while the table beside it has the tag.
- **Expected:** The tag Delayed beside the price and no time of now for a price 15 to 20 minutes old.
- **Place:** Sources/KeelCore/Peek/PeekPanelViewModel.swift:428
- **Repair:** Beside the frozen case take the delayed case of the quote: tag in the head, no time of day, dim.

### PRF-chain-2 (2) The chain says '33 of 50 contracts live' when none is live

- **Steps:** open.sh mock-chain-1 new rehearse orders noprices at 2026-12-22T10:30, chain of NVDA; the same with delayed, with gateway.sh compete on, at 2026-12-22T19:56 and at 2026-12-26T12:00
- **Seen:** '33/49 contracts live' without one price; beside 'Frozen since 10:36'; beside 'Delayed' (Chinese: real-time); on a Saturday '33 of 50 contracts live'. Without a subscription no visible word says why the table is empty.
- **Expected:** Only contracts with a running price count; without a subscription the head says so.
- **Place:** Sources/KeelCore/Market/MarketHub+A97.swift:216
- **Repair:** Count only contracts with a line whose quote is live and stands under no mark, hide the words otherwise (OptionChainViewModel.swift:617); show the notice 'not subscribed' in the head.

### PRF-chain-3 (2) Closed hours: the chain shows prices since the close at full strength without 'Closed'

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-26T12:00; click 300 304; key cmd+o
- **Seen:** Saturday: bid, ask and last bright, nothing in the head of the chain, the strategy or the head of the review says that options are closed; only the strip says Closed. The hours of the order are right (Monday 9:30).
- **Expected:** A tag Closed in the head of the chain and of the review, as the strip has.
- **Place:** Sources/KeelCore/Trading/OptionChainViewModel.swift:617
- **Repair:** When the regular hours of the options are over, put the tag Closed where the lines are counted, and in the head of the order window.

### PRF-chain-4 (2) Positions go on moving and flashing under 'Frozen since'

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-23T10:30; gateway.sh mock-chain-1 compete on; key cmd+1; look twice in ten seconds
- **Seen:** 'Frozen since 10:38 AM ET' over the table, yet Last of META goes 601.66, 601.36, 601.47 with the colour of a change, also P&L and value; the list beside it stands at 602.32 and Bid x Ask at 601.78 x 601.83. The price comes from the profit of the position (value divided by size).
- **Expected:** Either the last known price stands still, or the row says that value and P&L still come from IBKR.
- **Place:** Sources/KeelIB/IBAccountAggregator.swift:177
- **Repair:** While quotes stand still, do not take the price from reqPnLSingle into Last and draw no change colour; or word the mark 'Quotes frozen, P&L from IBKR'. Whether a real Gateway goes on sending it must be seen there.

### PRF-chain-5 (2) An adjusted option gets a break-even in the preview and is not marked there or in Portfolio

- **Steps:** open.sh mock-chain-1 new rehearse orders chinese adjusted at 2026-12-22T10:30; click 492 436; key space
- **Seen:** Row '12-24 222.5 call' without 'Adj'; preview: break-even 234.50 with 'a loss below this at expiry', details the same (236.58 in the preview from the chain). A contract of 150 shares delivers something else, the chain and the order window say so.
- **Expected:** No break-even, 'Adj' or 'stands for 150 shares' in the preview and the row.
- **Place:** Sources/KeelCore/Peek/PeekPositionKinds.swift:575
- **Repair:** With contract.isAdjustedOption leave out the break-even level and fact, and add the sentence of the order window; the same in PeekMarketAndNoticeKinds.swift:486; tag in the row.

### PRF-chain-6 (2) Chinese with delayed prices: the legs of a strategy do not say call or put

- **Steps:** open.sh mock-chain-1 new rehearse orders chinese delayed at 2026-12-22T11:00; chain of NVDA; template bull call spread
- **Seen:** The name is cut before the word: '12-31 185...'.
- **Expected:** The whole name, or a short form that keeps call or put.
- **Place:** Sources/KeelApp/Options/StrategyBuilderView.swift:1137
- **Repair:** Give the D tag its place in the price column or use the short contract name.

### PRF-chain-7 (2) MOCK: a chain opened while the data farm is broken gets prices (the mock)

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-23T10:30; gateway.sh mock-chain-1 data off; open the chain of SPY
- **Seen:** 24 of 52 contracts look live and never move, Review is open, the stock is Frozen.
- **Expected:** No ticks for new questions while the farm is broken. Keel should not let one first tick lift the mark while the farm is still broken.
- **Place:** Sources/KeelMock/MockGateway+Living.swift:274
- **Repair:** Hold back the first ticks of new lines and one-time quotes while data is off.

### PRF-chain-8 (2) MOCK: the margin of a combo is the distance from the lowest to the highest strike, stock legs are ignored (the mock)

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-23T10:30; chain of TSLA, template covered call; chain of SPY, template iron condor
- **Seen:** Covered call for $34,852: 'Buying power used $0, IB preview' (initMarginChange 0 in the log). Iron condor with 10 wide wings: $5,999 beside a largest loss of $795 (u2.png).
- **Expected:** A margin for the shares; the width of one wing for the condor.
- **Place:** Sources/KeelMock/WireOrderBookEngine.swift:511
- **Repair:** Add the need of the stock leg, and take the wider one of the put side and the call side. Until then these two figures are not proven in Keel.

### PRF-chain-9 (1) A click on an adjusted contract does nothing and says nothing

- **Steps:** open.sh mock-chain-1 new rehearse orders chinese adjusted at 2026-12-22T10:30; chain of AAPL Dec 24; click 544 573
- **Seen:** The cursor goes there, no leg, no words; the reason stands only in the help tag. In a narrow chain 'Adj' is left out and only the colour of the strike tells it (q7.png).
- **Expected:** The sentence of the help tag for a moment, or the order window.
- **Place:** Sources/KeelCore/Trading/OptionChainViewModel.swift:823
- **Repair:** Show options.adjusted.notInStrategy in the line of the strategy panel after such a click.

### PRF-chain-10 (1) Chinese review of a strategy has the English heading 'Bull call spread'

- **Steps:** open.sh mock-chain-1 new rehearse orders chinese delayed at 2026-12-22T11:00; bull call spread on NVDA; Review
- **Seen:** Heading over Bid, Mid, Ask in English.
- **Expected:** The Chinese name of the template.
- **Place:** Sources/KeelDomain/Options/StrategyPayoff.swift:200
- **Repair:** Use the localized name options.template.* where the heading is made.

### PRF-chain-11 (1) 'Buying power used' stands at the first preview when the price falls

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-22T10:30; bull call spread; gateway.sh price NVDA 180
- **Seen:** Net debit 158, buying power used still $219 with 'Margin: IB preview'.
- **Expected:** The cost of now, or a new preview.
- **Place:** Sources/KeelApp/Options/OptionChainViewController.swift:364
- **Repair:** Take the net price into the key of the preview (with a pause), or for a debit strategy show the net debit.

### PRF-chain-12 (1) Prices of the legs are rounded to the step, so they do not add up to the net price

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-26T12:00; chain of NVDA; bull call spread; Review
- **Seen:** Builder: 3.95 and 2.03, net 1.90; review: 3.93 and 2.03. Earlier 3.95 less 2.35 for 1.58.
- **Expected:** The mid of each leg as in the review.
- **Place:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:859
- **Repair:** Show the mid without OrderPriceGrid.snap.

### PRF-chain-13 (1) A replay mixes the replayed share price with option prices of now

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-23T10:30; Trade, TSLA; click 696 568 in the day strip; key cmd+o; template covered call
- **Seen:** Shares 348.11 (7:08 AM) with the call at 3.40 (today, stock at 352.11): net 344.70, break-even and profit wrong. Review is dim with the reason, and right again after Back to Today.
- **Expected:** One time for all legs.
- **Place:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:928
- **Repair:** In a replay take the share leg from today's quote as the price row of the chain does.

### PRF-chain-14 (1) Two jumps of the page at a reconnection

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-23T10:30; gateway.sh drop or server off, server on
- **Seen:** The orange banner goes, the page moves up 36 points; 1.5 to 3 s later the blue one comes and it moves down again.
- **Expected:** One change of the banner.
- **Place:** not found
- **Repair:** Keep the orange banner until 'Reconnected' is ready.

### PRF-chain-15 (1) The day strip says 'Live' in green without a subscription

- **Steps:** open.sh mock-chain-1 new rehearse orders noprices at 2026-12-22T10:30; Trade
- **Seen:** 'Live' beside a stock without any price.
- **Expected:** 'Not subscribed' or no green tag.
- **Place:** Sources/KeelApp/Trade/ReplayTimelineBarView.swift:305
- **Repair:** Take the tag of the price in the head into account.

### PRF-chain-16 (1) 'IB Gateway is not connected' while it is connected and only IBKR is away

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-23T10:30; gateway.sh server off; Trade, order window
- **Seen:** The order book and the review blame the Gateway; the banner has it right.
- **Expected:** 'IBKR is not reachable'.
- **Place:** not found
- **Repair:** Use the state of the banner for the two sentences.

### PRF-chain-17 (1) The lock screen tells a frozen price only by a paler tag

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-23T10:30; lock; gateway.sh compete on
- **Seen:** No visible word, only help tag and VoiceOver.
- **Expected:** A small 'Frozen' at the tag.
- **Place:** Sources/KeelCore/Workspace/LockScreenViewModel.swift:412
- **Repair:** Put the word in the tag as on Trade.

### PRF-chain-18 (1) The log grows about 127 KB a minute with an idle chain

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-22T10:30; chain of NVDA open for a minute; size of the log
- **Seen:** 2,542,288 to 2,668,923 bytes in 60 s, nearly all from the questions of the taking of turns.
- **Expected:** Well under the limit for a whole day.
- **Place:** not found
- **Repair:** Sum up the one-time quotes in one line per round, as is done for ticks.

### PRF-chain-19 (1) The first opening of a chain moves the row of expiries

- **Steps:** open.sh mock-chain-1 new rehearse orders at 2026-12-22T10:30; chain of a new symbol
- **Seen:** The row jumps 12 points down after 0.4 s when the line with IV comes, chips widen when E arrives; the label of the preview 'SPY, Frozen since 10:39...' is cut off (x21b.png).
- **Expected:** The place is kept from the beginning.
- **Place:** Sources/KeelApp/Options/OptionChainViewController.swift:865
- **Repair:** Keep the height of the IV line while it is empty.

## The Connection

Repeated: 38; gone 36, still there 0, changed 1, not repeated 1.

- `REH-F12` changed: (a) no code in the text of the delayed row; (b) no line through the waiting text while a tile has no candles; (c) Settings says 'the port above' and 'give Keel another number above'; (d) no Frozen beside the dashes of head and strip. Left: the timeline of Trade says Frozen beside a symbol that never had a price (sh4.png), and tiles say Waiting for IB history in an outage (outage-4).

### PRF-outage-1 (3) After an outage the candles of Trade, and all nine charts of Charts, stand still while the prices go on, when the page was left during the outage

- **Steps:** A: open.sh mock-outage-1 new rehearse orders at 2026-12-22T10:30; Trade NVDA 5m; gateway.sh mock-outage-1 server off; key cmd+1 during the outage; gateway.sh mock-outage-1 server on; key cmd+2 within five minutes. B: Charts (All, 1m); server off; key cmd+2; server on after 40 s; key cmd+3 a minute later.
- **Seen:** A: no candle line for NVDA 5m is open any more (0 reqHistoricalData on the wire). The candle of 10:30 keeps H 191.00 and Vol 2.76M while the range says 195.12, and at 10:35 no new candle begins; head, countdown, Latest and Live look alive. The order window shows the same dead chart. B: all nine charts end at 10:48 AM and say Waiting for IB history (Chinese) although nothing is asked; choosing 5m asks, going back to 1m stands still again. A drop healed it at once; by the code five minutes away from the page would too (not tried). Seen three times, in both copies; it did not happen when the page was opened during the outage and stayed in sight. Other pictures: c10h.png, c10e.png, n1c.png, zs4.png.
- **Expected:** When the connection is back, or when the page is opened again, the candles are asked for once and run on.
- **Place:** Sources/KeelCore/Market/MarketHub+A43.swift:336 (with MarketHub.swift:1961-1980 and MarketHub+A100.swift:140-148)
- **Repair:** By reading: while disconnected reconcileBars asks for the live series and sets isLiveSubscribed = true; the question fails with notConnected and the lease keeps the mark, so it counts as running, is kept 300 s after the page is left, and is not asked for on return (runsSinceTheOutage is only looked at for what is in sight at the reconnect). In barsDidNotCome, when not connected and key.isLive: barLeasesByKey[key]?.isLiveSubscribed = false. Test: leave the page while disconnected, connect, come back, expect one question.

### PRF-outage-2 (1) The timeline of Trade draws an outage of 31 seconds as 31 minutes, into the future

- **Steps:** Copy 1 on Trade: gateway.sh mock-outage-1 restart; look at the timeline after the return.
- **Seen:** The bar of the gap is 31 minutes wide and reaches past the present; an entry with 'lost N times' draws no gap at all.
- **Expected:** A gap as long as the outage, for each of the outages of an entry.
- **Place:** Sources/KeelApp/Trade/ReplayTimelineBarView.swift:839
- **Repair:** The text 'lost for 0:31' is read as hours:minutes. Take the duration from the event and not from its words, or at least read m:ss and h:mm:ss.

### PRF-outage-3 (1) With only the servers of IBKR away, other places still say that IB Gateway is not connected

- **Steps:** gateway.sh mock-outage-1 server off; point at Frozen in the strip; click Options on Trade; look at the macOS notice and at the bell.
- **Seen:** The banner says IB Gateway has had no connection to IBKR. The help of Frozen says 'not connected to IB Gateway', the option page 'Not connected to IB Gateway. This comes when the connection is back.', the notice 'IB Gateway connection lost 6 times'.
- **Expected:** One cause everywhere: IB Gateway has no connection to IBKR.
- **Place:** Sources/KeelCore/Resources/en.lproj/Localizable.strings:211, 1140, 3597
- **Repair:** A second text for areServersAway, or one that is right for both (No connection to IBKR).

### PRF-outage-4 (1) Charts says Waiting for IB history during an outage, although nothing is asked

- **Steps:** Charts with tiles whose candles have not come (choose 1h); gateway.sh mock-outage-1 sleep; wait for the banner. Also server off and open Charts.
- **Seen:** Each tile says 'Waiting for IB history...', also with 'Candles until 10:45 AM ET.' (h3.png, h4.png, tw1.png).
- **Expected:** IB Gateway is not connected.
- **Place:** Sources/KeelCore/Resources/en.lproj/Localizable.strings:194, 4596 (shown for what storeSilence keeps)
- **Repair:** While not connected show the text of the connection in place of the one of the waiting history.

### PRF-outage-5 (1) The banner of the outage is cut off at 1440 points, with the preview open down to a few words

- **Steps:** gateway.sh mock-outage-1 sleep; Reconnect Now; read the banner; then Portfolio with the docked preview.
- **Seen:** 'Attempt 3 did not reach it. Keel tries agai...' (h7.png); with the preview only 'Not connected to IB Gateway since 10:40:48 AM. Pri...', so that working orders stay live is gone.
- **Expected:** The two sentences that matter are always whole.
- **Place:** not found (the banner above the pages, Sources/KeelApp)
- **Repair:** Let the text take a second line when it does not fit, or leave the attempt out first.

### PRF-outage-6 (1) Trade > Reconnect to IB Gateway can be chosen while only the servers of IBKR are away, and shows nothing

- **Steps:** gateway.sh mock-outage-1 server off; menu Trade > Reconnect to IB Gateway.
- **Seen:** The command is enabled; the log says reconnect-now done; no attempt follows and nothing is shown. The banner rightly has no such button.
- **Expected:** Dimmed, as it is missing in the banner.
- **Place:** Sources/KeelCore/KeelStore.swift:4898
- **Repair:** Leave the menu command disabled while areServersAway.

### PRF-outage-7 (1) Small things that say Frozen or Latest in the wrong place

- **Steps:** server off with an empty list; Trade during an outage; start with the word shut and open Trade and Charts.
- **Seen:** 'Frozen since 10:52 AM ET' stands above 'This list is empty'; Latest stays beside the candle that is frozen (cl1.png); with the Gateway never reached the timeline says Frozen beside dashes (sh4.png), and Charts says 'All has no symbols right now. It fills itself from your account.' (sh2.png).
- **Expected:** No Frozen above nothing, no Latest while frozen, and Charts says that Keel is not connected.
- **Place:** not found
- **Repair:** Show the line of the list only when it has rows; hide Latest while the price stands; give the timeline 'Not connected' before the first price.

### PRF-outage-8 (1) The lock screen shows another high than the chart of Trade

- **Steps:** NVDA to 195 and back to 187 during an outage; lock the screen after the return.
- **Seen:** The 5 minute candle of Trade has 195.12, the lock screen 191.
- **Expected:** The same candle.
- **Place:** LockScreenViewModel (line not found)
- **Repair:** Build the candle from the 5 minute series, or ask for the missing minutes first.

### PRF-outage-9 (1) The total of Day P&L is cut off in Positions

- **Steps:** Portfolio at 1440 points with a five digit total of Day P&L.
- **Seen:** '+10,289...' in the row Total.
- **Expected:** The whole number.
- **Place:** not found (row of the totals of Portfolio)
- **Repair:** Let the total use the free room to its left, or measure the column with it.

### PRF-outage-10 (1) When IB Gateway sends no price for any symbol, nothing says so

- **Steps:** gateway.sh mock-outage-2 quiet on Trade during regular hours; wait two minutes.
- **Seen:** More than two minutes without a single price: the page still says Live and the countdown goes on. The heartbeats are answered, so it is no outage. The log has no line either.
- **Expected:** A word that no price has come for a minute (all lines silent in regular hours), and a line in the log.
- **Place:** not found
- **Repair:** Watch the time of the last tick over all lines in regular hours and tell it in the strip after a minute. It may be so on purpose: then only the line in the log.

## Candles and Hours

Repeated: 36; gone 35, still there 0, changed 1, not repeated 0.

- `REH-T11` changed: The line names the time now, but the card of a measurement still covers the sentence. This is known from the report of A101.

### PRF-candles-10 (3) At 9 PM every open chart stops for the night: an answer of no data is taken for a running line

- **Steps:** open.sh NAME rehearse at 2026-12-22T20:58; Trade, NVDA, 1m (or 5m, 1h); stay past 9:00 PM ET; look at 9:01, 9:04 and 9:06. The same at 2026-12-27T20:59.
- **Seen:** At 9:00:00 Keel closes the line of EARLY and asks SMART for 1 D with keepUpToDate. The new session has no trade yet, so the answer is error 162 (HMDS query returned no data), for the 1m lines of eight or more stocks and for 5m, 15m and 1h of NVDA. NVDA 1m is not asked for again. The price runs from 184.1 to 182.5 while the last candle stays at 8:59 PM. For more than a minute the read-out still says Latest, then: Waiting for IB history... Candles until 9:00 PM ET. Going to another stock or page and back does not help; it was still standing at 9:06:20 PM. AVGO, whose chart was not open at 9 PM, runs. gateway.sh NAME drop heals it at once, with all candles since 9:00. On Sunday Dec 27 the same begins at 9:00 PM.
- **Expected:** The line is asked for again after a few seconds until it runs, and Latest goes as soon as a newer trade is missing.
- **Place:** Sources/KeelIB/IBBroker+History.swift:306
- **Repair:** After finishBarHistory(key, error: nil) for .historicalNoData, call barsEnded(key) too: it asks again after its pauses and fills the gap. The same for a 162 to a line asked again (line 311, barsCameAgain([])). GATEWAY-FACTS.md does not say whether the real Gateway answers 1 D at 9:00:00 PM with 162 or with the day before. If it gives the day before, the fault does not show, and the repair does no harm. By the code, candle lines that feed alerts would stop the same way; that was not tried.

### PRF-candles-1 (2) The time in the line about IBKR's history not answering goes on with the clock although the candles have stopped

- **Steps:** open.sh NAME rehearse at 2026-12-22T10:30; Trade, NVDA; gateway.sh NAME history off; gateway.sh NAME drop; look for four minutes
- **Seen:** The last candle stood at C 184.08 from 10:42:28 on. The line said Candles until 10:42, then 10:43, 10:44 and 10:45. By the code it can be off by up to an hour on 1h.
- **Expected:** The time of the last answer or update of the series (10:42), standing still.
- **Place:** Sources/KeelCore/ViewModels/ChartSeries.swift:307
- **Repair:** In endOfCandles, take the moment of the last update of the series, or the beginning of the outage, in place of clock.now in min(clock.now, last.timestamp + duration).

### PRF-candles-2 (2) A running candle with a new date begins a second candle for the same month

- **Steps:** open.sh NAME rehearse at 2026-12-22T20:10; Trade, NVDA, More, Mo (also Max); point at the last two candles
- **Seen:** Two candles for December: Dec 22 with O 185.80 H 192.13 L 172.78 C 178.39, and behind it Dec 23 with O 184.25 L 183.95 C 184.00. By the code a week behaves the same way, and each further day adds another candle.
- **Expected:** The bar of the same week or month takes the place of the last one.
- **Place:** Sources/KeelCore/Market/SeriesStore.swift:290 (applyLiveBar)
- **Repair:** For intervals of a week and longer, compare periodNumber(of:interval:) of the two bars, as candle(of:after:interval:) does for quotes, and replace the last bar when the period is the same. The mock has a part in it: WireHistory.start(of:) and extend() begin a new month bar each trade date with only that day's trades. Which date a real Gateway writes on a running month bar is not in GATEWAY-FACTS.md.

### PRF-candles-3 (2) After 8 PM Done today in Orders loses the fills of the day but keeps its cancelled orders

- **Steps:** open.sh NAME new rehearse orders at 2026-12-22T19:52; Portfolio, Orders; look before and after 8:00 PM
- **Seen:** After 8 PM only the two cancelled orders stand under Done today: filled, cancelled or rejected (from IBKR), while the tab Filled still shows 4 fills of Tue, Dec 22 as Today (from IBKR).
- **Expected:** The same day in both tabs: both kinds of rows, or none.
- **Place:** Sources/KeelCore/ViewModels/PortfolioViewModel.swift:3418
- **Repair:** Take the group that the tab Filled calls Today (the first of todayFillGroups) in place of the one whose tradeDate is the current trade date.

### PRF-candles-11 (2) MA 200 is missing on 5m all morning, and MA 20 and MA 50 begin late, until the chart is moved

- **Steps:** open.sh NAME rehearse orders at 2026-12-22T10:30; Trade, NVDA, 5m, Indicators, MA 200; then swipe the chart a little to the right. Also at 8:58 PM with MA 20 and MA 50, and with Extended Hours off in the afternoon.
- **Seen:** At 10:31 AM MA 200 has no line and no number, MA 50 begins at 12 AM and MA 20 at 9:40 PM. After one swipe MA 200 is there (181.10) and all three go from edge to edge, so the older candles were there all the time. At 8:58 PM a 5m chart shows twelve candles without any average. With Extended Hours off MA 20 begins at about 11:05 AM and MA 50 at about 1:35 PM.
- **Expected:** The averages are worked out from all candles Keel has, whatever part is on the screen.
- **Place:** Sources/KeelCore/ViewModels/ChartSeries.swift:89 (shownBars)
- **Repair:** Work the averages out before shownBars cuts the older candles off, or give the frame the warm-up candles and start the view at the first candle of the day. More pictures: ma200-on.png, early-no-ma.png, ma-regular.png.

### PRF-candles-13 (2) After the close an index sometimes shows no price for as long as nothing trades

- **Steps:** open.sh NAME new rehearse orders at 2026-12-22T17:05; look at the strip; close and repeat (one of three starts; also seen at 8:05 PM and on Saturday noon)
- **Seen:** SPX says Closed with two dashes beside NDX 21,604.55, and stays so for as long as I looked (about 40 seconds). On Saturday NDX, RUT and VIX were the empty ones. The log says that the price of SPX is missing although it has a line, and that the renewed line was answered with 10167 like the others.
- **Expected:** 6,151.40, as in the other starts.
- **Place:** Sources/KeelIB/IBBroker+Market.swift:369 (lineChanged)
- **Repair:** Read from the code, not proven by a trace: askForDelayed renews the line, the first ticks come at once, and lineChanged(hasLine: true) then sets the snapshot back to empty. Empty the snapshot before the question goes out, or keep ticks that already belong to the new request. A real Gateway answers more slowly than the mock, so it should be rarer there.

### PRF-candles-4 (1) A price outside the scale of the visible candles has no tag and no line on the chart

- **Steps:** As candles-1, then gateway.sh NAME price NVDA 186.5; or in normal use: 5m, swipe back until the last candles are out of sight
- **Seen:** The scale ends at about 185.3 and the chart shows neither line nor tag for 186.50; only the head has it. Swiped back at 184.19 with the scale to about 183.6: no tag either, while Avg and Sell stop have theirs with an arrow.
- **Expected:** A tag at the edge with an arrow, like the one of Avg.
- **Place:** Sources/KeelUI/Chart/ChartOverlays.swift:829 (lastPriceTagRect); the cause was not followed to its end
- **Repair:** Put the tag at the upper or lower edge with an arrow when the price is outside the scale.

### PRF-candles-5 (1) The tiles of Charts cut the line about waiting candles just before its time

- **Steps:** As candles-1, then Charts, 5m
- **Seen:** IBKR's history is not answering. Candles until... in the tiles: the time is cut off.
- **Expected:** A shorter sentence for a tile, for example Until 10:42 AM ET.
- **Place:** Sources/KeelCore/ViewModels/ChartsGridViewModel.swift; the exact line was not found
- **Repair:** A short string of its own for tiles.

### PRF-candles-6 (1) Charts, Held says there are no symbols while a past day is replayed

- **Steps:** Trade, previous day button, play; Charts, Held
- **Seen:** No Charts. Held has no symbols right now. It fills itself from your account. The account holds nine symbols. With alerts uses the same sentence when empty, although alerts do not come from the account.
- **Expected:** The charts of what is held today, or a sentence of its own for a replay, as Portfolio has one.
- **Place:** Sources/KeelCore/ViewModels/ChartsGridViewModel.swift:1332 and 1136
- **Repair:** A string of its own for the replay and one for With alerts.

### PRF-candles-7 (1) The day marks in the chart stay English in Chinese, and right after 8 PM the new day reads D...

- **Steps:** open.sh NAME rehearse chinese at 2026-12-22T20:10; Trade, NVDA, 5m, then 1h
- **Seen:** At the dashed line of a new day stands Dec 22 and Dec 23, while the axis below has the Chinese form. On 5m the mark is cut to D... at the right edge and touches the mark of the high; on 15m at 8:58 PM it is cut in English too.
- **Expected:** The same words as on the axis, and the mark left of its line when there is no room to the right.
- **Place:** Sources/KeelUI/Chart/ChartDrawing.swift:1129
- **Repair:** Send sep.label through ChartDateWords as the axis does, and turn the rectangle to the left side of the line when it would pass the plot.

### PRF-candles-8 (1) Mock: running day, week and month candles of regular hours take trades of other hours (the mock)

- **Steps:** open.sh NAME rehearse at 2026-12-22T19:52; Trade, NVDA, 1D. Also at 2026-12-26T12:00 with 1D and 1W.
- **Seen:** 1D shows C 184.22 at 7:54 PM although the answer said 183.89. On Saturday 1D has a candle Mon, Dec 28 with O 184.31, and 1W one with O 183.96.
- **Expected:** No update outside regular hours for a line asked with useRTH. What Keel shows there with a real Gateway could not be tried because of this.
- **Place:** Sources/KeelMock/MockGateway+Market.swift:498 (extend)
- **Repair:** Skip a trade outside regular hours when the line was asked with useRTH.

### PRF-candles-9 (1) Mock: the last price of a quote after the close is not the last trade of its own history (the mock)

- **Steps:** open.sh NAME rehearse at 2026-12-22T19:52: strip against the replay of Dec 22. Also at 2026-12-25T19:58: NVDA, 1m.
- **Seen:** SPX 6,151.40 against 6,116.02 and NDX 21,604.55 against 21,535.57. On Friday Dec 25 NVDA says 184.35 while the tape ends at 178.39, and the candle of 4:59 PM reaches up to 184.35.
- **Expected:** One close.
- **Place:** Sources/KeelMock/MockGateway+Market.swift (quotes; the exact line was not found)
- **Repair:** After the close, send the close of the last bar as the last price.

### PRF-candles-12 (1) The hand: two together with orders is refused as a live account (the mock)

- **Steps:** open.sh NAME new rehearse orders two at 2026-12-22T10:20
- **Seen:** Not connected, with the sentence that this IB Gateway is signed in to a live account, although the names are DU0000000 and DU0000001. A rehearsal that may send lets in only the one name.
- **Expected:** Both invented accounts are let in, or open.sh says that the two words do not go together.
- **Place:** Sources/KeelGateway/GatewayMarket.swift:24
- **Repair:** Refuse the two words together in Tests/KeelRehearsalKit/RehearsalPlan.swift with a sentence, or let the list of invented accounts in.

## The Whole App in Chinese and in Light

Repeated: 4; gone 0, still there 0, changed 0, not repeated 4.

### PRF-chinese-1 (2) Modify… on an option order changes its price by itself (9.18 becomes 9.20) while IBKR's price step is not yet known

- **Steps:** open.sh mock-NAME rehearse orders new at 2026-12-22T10:30; Portfolio; tap Orders 6; right click on Sell limit 9.18 (NVDA Jan 15 192.5 C); tap Modify…; change nothing; tap Review…
- **Seen:** The field shows 9.18, the line below says 'rounded to 9.20', and Review… is enabled. The review says 'Limit price 9.18 -> 9.20' with Confirm ready. By the code, a change of only the quantity would move the price too (not tried). Later in the Chinese copy, after an order window of this contract had been open, the step was 0.01 (from IBKR) and 9.18 stayed and 9.27 was accepted. The change is written in the popover and in the review, so it is not hidden; that is why the weight is 2 and not 3.
- **Expected:** A price nobody touched stays as it works at IBKR. The price step is asked for when Modify opens.
- **Place:** Sources/KeelCore/KeelStore.swift:4329
- **Repair:** onPriceSteps runs with rule nil and falls back to 0.05 from 3.00 up. Ask for the contract facts when Modify opens, and do not round while the rule is nil or while the price is that of the working order. Sources/KeelCore/ViewModels/PortfolioViewModel.swift:878 also snaps without the rule.

### PRF-chinese-2 (2) A trading halt is not shown in the order window, the review or the head of Trade

- **Steps:** gateway.sh NAME halt TSM; key cmd+1; click the row TSM; key b; tap (Chinese)…; then Trade, tab (Chinese)
- **Seen:** Order window and review show 196.50, bid x ask and '(Chinese) 4:00 PM (Chinese)' without a word about the halt, and (Chinese) can be pressed. Trade shows '(Chinese)IB (Chinese)' only beside (Chinese), so not with the tabs (Chinese) or (Chinese). By the code no other view reads the flag, so Portfolio and lists have no mark either.
- **Expected:** (Chinese) beside the price in the order window and in the head of Trade, and one line in the review.
- **Place:** Sources/KeelApp/Trade/OrderBookAndTapeView.swift:682
- **Repair:** Show the same tag from quote.isHalted in the head of Trade and of the order window, and add a line (no stop) to the review.

### PRF-chinese-3 (2) The head of Trade shows bid and ask size divided by 100 and cut off; every other place shows shares

- **Steps:** key cmd+2 (NVDA); look beside (Chinese); compare with the order book and with key space, tap (Chinese)
- **Seen:** '183.80 × 183.81 5 × 5' in the head, while the book says 1,100 x 1,200 and the preview says 500 x 700. By the code a size of 40 shares becomes 0.
- **Expected:** Shares everywhere, as the Gateway sends them (docs/dev/GATEWAY-FACTS.md:45).
- **Place:** Sources/KeelCore/ViewModels/TradeChartViewModel.swift:2491
- **Repair:** Take the size as it comes, without / 100.

### PRF-chinese-4 (2) The preview of an option order does not name the contract in its head and compares its price with the stock

- **Steps:** Portfolio; tap (Chinese); click the row (Chinese) 9.18 (NVDA 1(Chinese) 192.5 C); key space; tap (Chinese)
- **Seen:** Head 'NVDA · (Chinese) 3 @ 9.18' beside a big 183.77. Under (Chinese) 183.78 × 183.79 for an order at 9.18. The contract stands only in one sentence of (Chinese).
- **Expected:** The contract in the head, as the preview of an option position has it, 'NVDA' before the stock price, and the quote of the contract under (Chinese).
- **Place:** Sources/KeelCore/Peek/PeekOrderAndFillKinds.swift:429-450 and :508 (the group 'Against the market' and title: sym)
- **Repair:** For an option contract take title and tag as PeekPositionKinds does, and take last, bid and ask from the quote of the contract.

### PRF-chinese-5 (2) In the Portfolio gallery the quantity and the date of an option run together in Chinese

- **Steps:** Portfolio; key alt+cmd+2
- **Seen:** '(Chinese)', '(Chinese)', '(Chinese)': at a glance 31 or 51. The TSLA card says '(Chinese) 335 P'.
- **Expected:** '(Chinese) · 1(Chinese)'
- **Place:** Sources/KeelCore/ViewModels/PortfolioViewModel.swift:2963 (makes the quantity words; the joining line of the gallery card was not looked up)
- **Repair:** In Chinese put (Chinese) and a middle dot between quantity and contract, with one key that has two places.

### PRF-chinese-6 (1) One option contract is written in two ways

- **Steps:** Compare Portfolio ((Chinese) and (Chinese)), the Cancel All dialog, the notices, the preview and the review of a change
- **Seen:** '1(Chinese)' in the positions, 'NVDA 1(Chinese) 192.5 C' in orders, notices, the exercise window and Cancel All. Strike '192.5' and '192.50'. '192.50 (Chinese)' in a new order but '192.50 (Chinese)' in the review of a change. '(Chinese) 3' in the table, '(Chinese) 3' in the preview.
- **Expected:** One form in Chinese: (Chinese) and (Chinese), one form of the strike, one word for a long position.
- **Place:** Sources/KeelCore/ViewModels/HistoryViewModel.swift:36 and the other uses of contract.displayLabel
- **Repair:** One function of the localizer for the name of a contract, used in place of displayLabel wherever text is shown.

### PRF-chinese-7 (1) The date of the next dividend is English in the Chinese app

- **Steps:** key cmd+2; tap (Chinese); scroll to (Chinese)
- **Seen:** '(Chinese)IB (Chinese) Wed, Mar 10 2027 · 0.01'
- **Expected:** '2027(Chinese) · 0.01'
- **Place:** Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:1470
- **Repair:** Use phrases.dayText, as Sources/KeelCore/Peek/PeekStageBuilder.swift:847 does.

### PRF-chinese-8 (1) The key 'Space' stands in English in the Chinese menus and in the shortcuts window

- **Steps:** Portfolio; right click on a row; then (Chinese) > (Chinese)
- **Seen:** '(Chinese) Space', '(Chinese) Space', '(Chinese) Space'
- **Expected:** (Chinese), as the hint above the table already says
- **Place:** Sources/KeelCore/CommandRouter.swift:234, 1421, 1432; Sources/KeelApp/Trade/ListPaneView.swift:1098; Sources/KeelApp/Trade/TradeGalleryView.swift:172
- **Repair:** A string key for the name of this key.

### PRF-chinese-9 (1) Joined Chinese texts have half-width brackets and commas, and stray spaces

- **Steps:** Trade, tab (Chinese) ((Chinese)); (Chinese) with the scanner list (Chinese); New Alert, (Chinese); Settings, (Chinese) with data off
- **Seen:** '1(Chinese) ((Chinese))', '(Chinese) (IB (Chinese))', '… Columns, Briefing.com Analyst Actions, Dow Jones Newsletters', '(Chinese)', '(Chinese) AMD (Chinese)'
- **Expected:** Full-width brackets without a space, (Chinese) between names, no space before the colon
- **Place:** Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:1498; Sources/KeelCore/ViewModels/WatchlistViewModel.swift:486; same pattern: NotificationsViewModel.swift:425, PeekCommandBarView.swift:219, AlertSentenceRowView.swift:555, PortfolioViewModel.swift:4136
- **Repair:** A key with a place for the bracket, and localizer.list for the names.

### PRF-chinese-10 (1) '10:38 AM ET (Chinese)' keeps the English ET when only the data farms are down

- **Steps:** key cmd+2; gateway.sh NAME data off; look at the tag beside the price
- **Seen:** '10:38 AM ET (Chinese)'; during a full outage the same tag says '10:48 AM (Chinese)' and the list says '(Chinese) 10:48 AM (Chinese)'
- **Expected:** '(Chinese) 10:38 AM (Chinese)' in all three places
- **Place:** Sources/KeelCore/QuoteStandingText.swift:10
- **Repair:** Write the time with the Chinese key for ET instead of the fixed ' ET'.

### PRF-chinese-11 (1) The title of the change popover has a space between two Chinese words

- **Steps:** Portfolio; tap (Chinese); select a row; click (Chinese)…
- **Seen:** '(Chinese) 9.18'
- **Expected:** '(Chinese) 9.18'
- **Place:** Sources/KeelCore/Resources/zh-Hans.lproj/Localizable.strings:316
- **Repair:** portfolio.modifyTitle without the space.

### PRF-chinese-12 (1) The review of attached orders runs a price into the next word

- **Steps:** AMD; key b; switch (Chinese) on; tap (Chinese)…
- **Seen:** '(Chinese) 147.27'
- **Expected:** '… (Chinese) 147.27'
- **Place:** not found (the joining of the attached orders in the review; its words are zh-Hans Localizable.strings:1431)
- **Repair:** Join with a comma and (Chinese), or put a space after a number.

### PRF-chinese-13 (1) A fill notice and the activity tab speak IB's codes

- **Steps:** Buy 100 AMD; open (Chinese) and the notice of the fill. Then Trade NVDA, tab (Chinese)
- **Seen:** 'BOT 100 AMD @ 141.54 · NASDAQ' under (Chinese); '(Chinese) 100 LMT 193.57' in (Chinese), while the rows beside it say (Chinese). English has the same: 'Sell 100 LMT 193.57' beside 'Sell limit 9.18'.
- **Expected:** '(Chinese) 100 AMD @ 141.54', '(Chinese) 193.57 × 100'
- **Place:** Sources/KeelCore/Workspace/NotificationsViewModel.swift:675; Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:1781
- **Repair:** Use the word of the side and the name of the order type that the orders table uses.

### PRF-chinese-14 (1) 'IB Gateway, API version 228' is English in Settings and in the About window

- **Steps:** (Chinese)…, (Chinese); Keel > (Chinese) Keel
- **Seen:** 'IB Gateway, API version 228'; in About: '(Chinese) Mac (Chinese) IB Gateway, API version 228 (Chinese)ETF (Chinese)'
- **Expected:** 'IB Gateway(Chinese)API (Chinese)'
- **Place:** Sources/KeelIB/IBBroker.swift:579
- **Repair:** Hand over the number and let a string key make the words.

### PRF-chinese-15 (1) At 960 x 600 the card preview is cut and the note is written over the card

- **Steps:** size 960 600; key shift+cmd+k; style (Chinese), or in English style Graphite
- **Seen:** Top and foot of the card are cut. '(Chinese)' lies over '(Chinese)'; 'The first day is not known, so the days cannot be drawn.' lies over 'Earlier' and 'Dec 22, 2026'.
- **Expected:** The whole card, smaller, with the note below it
- **Place:** Sources/KeelApp/Cards/MakeCardSheet.swift
- **Repair:** Fit the picture into the height that is left above the note.

### PRF-chinese-16 (1) In the stress test the moved net liquidation overlaps the label below it

- **Steps:** Settings, (Chinese); size 960 600; Portfolio; (Chinese) > (Chinese)…
- **Seen:** '→ 240,854.55' stands on top of '(Chinese)'
- **Expected:** The second row of figures moves down
- **Place:** Sources/KeelApp/Portfolio/AccountSummaryView.swift
- **Repair:** Count the line of the moved value in the height of the first row when the figures stand in two rows.

### PRF-chinese-17 (1) In English at 960 x 600 with large text the outage banner and the price tag are cut

- **Steps:** Settings, Text size Large; size 960 600; gateway.sh NAME server off; Portfolio, then Trade
- **Seen:** 'IB Gateway has had no connection to IBKR since 10:33:24 AM. Prices are…' and the tag 'Froz…'. What happens to the working orders cannot be read.
- **Expected:** A second line in the banner, and 'Frozen' as the short form of the tag
- **Place:** Sources/KeelApp/BannerAndNoteBarView.swift
- **Repair:** Let the banner take two lines when the text does not fit, and give the tag its short word.

### PRF-chinese-18 (1) The order book shows only a dash while it loads

- **Steps:** Trade, tab (Chinese), or key b, right after changing the symbol
- **Seen:** '(Chinese)' and '—' for several seconds (about six when measured), in both languages, in Trade, the order window and the review. The processor was busy with builds, so the time may be shorter on a quiet Mac.
- **Expected:** Words such as '(Chinese)…'
- **Place:** not found
- **Repair:** A sentence for the time between the question and the first row.

### PRF-chinese-19 (1) Leg prices below 1 have four digits in the review of a strategy

- **Steps:** Option chain, Iron condor, Review…
- **Seen:** 0.5300, 1.15, 1.29, 0.6800; in Chinese 0.7000 beside 1.72. The table on the left says 0.53 and 0.69.
- **Expected:** 0.53 and 0.68
- **Place:** not found (the leg rows of the review)
- **Repair:** The price format of options for all legs.

### PRF-chinese-20 (1) On cards about several trades the first and last day stand under trades and commission

- **Steps:** (Chinese); (Chinese)…; (Chinese); styles (Chinese) and (Chinese)
- **Seen:** '(Chinese) 4 / 2026/03/04' and '(Chinese) 8.05 / 2026/12/22'
- **Expected:** Both days together on one line, as the quiet styles have them
- **Place:** Sources/KeelCore/Cards/CardWords.swift:151-153
- **Repair:** Leave the days out of these tiles when the card is about more than one trade.

### PRF-chinese-21 (1) The news of a stock is not in the order of time and has no heading that explains it

- **Steps:** Trade NVDA; tap (Chinese) (English: News)
- **Seen:** Dec 21 1:30 PM, then today 9:36 AM, then Dec 21 4:20 PM. Perhaps own headlines first and general ones after; the page does not say so, and the code was not found.
- **Expected:** The newest first, or a heading over each part
- **Place:** not found
- **Repair:** Sort the joined list by time.

### PRF-chinese-22 (1) Clumsy or doubled Chinese words

- **Steps:** Bell, (Chinese); preview of an option position and of an order; notice of an order; card window; History
- **Seen:** 'Keel (Chinese) Keel (Chinese)…' (space after the full stop, (Chinese) is not in the vocabulary, shown with several or no alerts). '(Chinese)' beside '(Chinese)'. '(Chinese)'. '(Chinese) IBKR (Chinese)'. Card styles '(Chinese)'. '(Chinese)' on the card, '(Chinese)' in History.
- **Expected:** '… (Chinese) Keel (Chinese)…'; no doubled row; '(Chinese)'; '(Chinese) IBKR (Chinese)'; '(Chinese)'; '(Chinese)' in both places
- **Place:** Sources/KeelCore/PhraseBook.swift:127; Sources/KeelCore/Resources/zh-Hans.lproj/Localizable.strings:186, 187, 691, 3089, 4143, 4149
- **Repair:** Change the strings, and join the two sentences without a space in Chinese.

### PRF-chinese-23 (1) In the orders table the hours tag is 'EXT' and the column of the times has no title

- **Steps:** Portfolio; tap (Chinese)
- **Seen:** 'EXT' in the column (Chinese) of AMD 134.06; the times 10:36 AM, 9:42 AM and so on stand under an empty heading
- **Expected:** '(Chinese)' and the heading '(Chinese)'
- **Place:** Sources/KeelDomain/Hours/SessionSchedule.swift:172; Sources/KeelCore/Trading/TradingPhrases.swift:585
- **Repair:** A string key for the mark, and a title for the column.

### PRF-chinese-24 (1) Labels cover each other on the small chart of the order window

- **Steps:** key b on NVDA, AMD or TSM, also at 960 x 600
- **Seen:** The tag of the limit price covers the candles and touches the high mark; '(Chinese)' and the high mark overlap; at 960 x 600 'Option prices are not drawn on the stock chart.' lies over the low mark 180.49
- **Expected:** Marks give way to the tags, or are left out on a chart this small
- **Place:** not found
- **Repair:** Leave out the high and low marks when a tag or the note covers their place.

### PRF-chinese-25 (1) Two ways of writing dollars, and a time broken over two lines

- **Steps:** Order window beside the bell popover, (Chinese); review of a GTC order
- **Seen:** '$34,693.00' and '11,057 USD'; '(Chinese) 9:30 AM (Chinese) 4:00' with 'PM' on the next line, in English 'until 4:00' / 'PM ET'
- **Expected:** One form for amounts; time and AM or PM stay together
- **Place:** not found
- **Repair:** One money format, and a non-breaking space before AM, PM and ET.

### PRF-chinese-26 (1) The chart in History has no dates when all trades are of one day

- **Steps:** English copy without an import; key cmd+4
- **Seen:** A step line with an empty strip below it and no day or time
- **Expected:** The day, or the hours of the day
- **Place:** not found (Sources/KeelApp/History)
- **Repair:** Draw the first and the last day when no month begins inside the span.

### PRF-chinese-27 (1) After an import the focus ring stands on (Chinese) of the market strip

- **Steps:** (Chinese); (Chinese)…; choose a file; the sheet closes
- **Seen:** The ring is drawn around '(Chinese)' at the top right, so by its look Return would open the settings of the strip (not pressed)
- **Expected:** The focus goes back to the History page
- **Place:** not found
- **Repair:** Give the keyboard back to the page when the sheet closes.

### PRF-chinese-28 (1) Mock: best venue and buying power do not fit the rest (the mock)

- **Steps:** key b on QQQ or NVDA; option chain, iron condor
- **Seen:** '(Chinese)NASDAQ' while the first row of the SMART book is MEMX; 'At ask: BATS' while the book has NYSE at the ask. An iron condor with a largest loss of $763 uses $6,999 of buying power, and the preview of a 5-leg purchase leaves the initial margin at 0.00.
- **Expected:** The venues of the top row, and a margin near the largest loss
- **Place:** Sources/KeelMock/MockGateway+Market.swift
- **Repair:** Take the best venues from the first row of the mock's book, and the margin of a spread from its largest loss.

## What Nobody Had Tried

Repeated: 36; gone 29, still there 1, changed 5, not repeated 1.

- `line-2` changed: The mock cannot change its login while it runs. Tried between two runs of the same copy instead: with a live login Keel closes the connection, says it works with paper accounts only for now and shows no position, order or price. The list stays, and the bell keeps the two notices of the paper account.
- `line-6b` changed: Market order with Extended hours at 5:30 PM in Chinese, Large, light: it goes out and the mock fills it, but ticket and review contradict each other (loose-7).
- `line-13` changed: Pinning 2m puts it into the bar; 3 months works; marks of the time line take a click and tell their text to VoiceOver (a real tooltip is not seen by the hand).
- `line-16` still: Mock at 2:45 PM, option order window: the sentence lies across the volume bars (loose-16).
- `line-26` changed: Portfolio gallery: arrows, Space, Return right. Trade gallery opened with the keyboard: arrows change the list, see loose-2.
- `line-31` changed: Left alone for 38 minutes (demo, option chain open) and about 10 to 15 minutes (mock, lively, 14 charts), not a whole hour. Memory 169 MB, highest 237, last 149 (demo), 268 MB steady (mock); processor level at about 6.5 % and 30 % of a core; log 0.55 MB after 38 minutes on the demo, about 0.3 MB more in 15 minutes on the mock. The record of the last minutes grew about 1 MB a minute on the mock; I did not run it up to its limit. Prices still fresh at the end.

### PRF-loose-7 (3) A market order with Extended hours: the ticket says it fills in regular hours only, the review says it works now, ends at 8:00 PM and can fill outside regular hours

- **Steps:** open.sh mock-loose-1 new rehearse orders chinese at 2026-12-22T17:30; Portfolio, select QQQ, Space, key b, order type Market, hours Extended, Review, tick the warning, Confirm
- **Seen:** (Read in Chinese.) Ticket: 'Working now. Ends at 8:00 PM ET' and right below it, in amber, 'A market order fills in regular hours only. Use a limit to trade outside them.' Review: that sentence is gone; instead 'Can fill outside regular hours, when prices jump and spreads are wide' and again 'Working now. Ends at 8:00 PM ET'. The mock then filled it at once.
- **Expected:** One statement in both places. What IBKR really does (refuse, warn with 2109 and hold until 9:30, or fill) is an open question in design/docs/IB-SESSIONS.md:187 and I did not find it in GATEWAY-FACTS. If IBKR holds the order, the owner believes it ended at 8 PM and it fills at the next opening.
- **Place:** Sources/KeelDomain/Hours/HoursSentences.swift:275
- **Repair:** Until the paper Gateway has answered: for MKT + Extended leave out 'working now' and the 'can fill outside' line (Sources/KeelDomain/Orders/OrderSentences.swift:298) and carry marketInExtendedWarning into the review; or do not offer Extended for a market order, as 24/7 already does. The mock (Sources/KeelMock/WireOrderBookEngine.swift:281) lets MKT fill outside regular hours and should follow the real answer.

### PRF-loose-2 (2) Trade as Gallery opened with the keyboard: the arrows change the list instead of the tile, Space shows another stock than the ringed tile, Return does nothing

- **Steps:** Demo copy: Cmd-2, Opt-Cmd-1, Opt-Cmd-2, then Right, Space, Return
- **Seen:** Right changes the list (Semiconductors to Index ETFs); tile SPY has the ring; Space opens the preview of NVDA; Return does nothing. After a click on a tile everything is right.
- **Expected:** The gallery takes the keyboard when it opens; the ringed tile is the selected one
- **Place:** Sources/KeelApp/Trade/TradeGalleryView.swift:273
- **Repair:** Make tilesView the first responder when the display mode becomes gallery, and select the ringed tile when the list changes

### PRF-loose-5 (2) An index of the strip stays without a price for as long as its market is closed: the price came before Keel listened

- **Steps:** open.sh mock-loose-1 new rehearse orders at 2026-12-27T21:00, look at the strip; repeat (2 of about 5 starts on a Sunday)
- **Seen:** 'NDX Closed -- --' (another time SPX) on every page while the others have their prices; it stays so. The last minutes show that the Gateway sent last, close and time of NDX 1 ms after the question.
- **Expected:** A price that IB Gateway has sent is shown
- **Place:** Sources/KeelCore/KeelStore.swift:802
- **Repair:** The strip asks for its lines while broker.connect() still runs, but the store takes broker.eventFeed() only after it, in takeOverConnection; quotes are not replayed to a new listener (BrokerEventHub.swift:36). Replay the published quotes of open lines at eventFeed, or take the feed before connect.

### PRF-loose-6 (2) History at 1440 points: the last digit of Realized is cut at the edge of the page

- **Steps:** Mock copy; import a statement with a fraction of a share (st0.csv in proof/loose; bought 259.9629 AMD), History, All, window 1440 x 900, English, default text size
- **Seen:** Realized reads '+209,998.5' and half a 0, the head is cut too, '+48.0' and half a 0 in each row. At 960 points all is whole.
- **Expected:** Every number of the table is whole
- **Place:** Sources/KeelApp/History/HistoryRowsTableView.swift:433
- **Repair:** isRoomy counts the quantity column with 52 points, but the row then takes max(52, quantity): add max(0, quantity - 52) to the roomy sum so that the narrower widths are taken

### PRF-loose-1 (1) Large text, 960 points, preview docked: the numbers of Unrealized are cut and the selected row is half scrolled away

- **Steps:** Demo copy, Chinese, Settings > General > text size Large, window 960 x 640, Portfolio, click AAPL, Space
- **Seen:** The rows show '+2,097.0' and '+2,518.8' without the last digit and without the percent; the selected NVDA row shows only its lower half with the four buttons
- **Expected:** Columns that do not fit give way (as Day P&L does), and the selected row stays in view when it grows
- **Place:** not found (width of the columns in Sources/KeelApp/Portfolio/PortfolioTableView.swift)
- **Repair:** Count the width of the wider letters when choosing which columns fit; scroll the selected row to visible after its height changed

### PRF-loose-3 (1) Chinese: the note after moving a column names it in English ('Diluted cost')

- **Steps:** Demo copy in Chinese, Portfolio, drag the head of Diluted cost
- **Seen:** The note is Chinese but the name in it is 'Diluted cost'
- **Expected:** The Chinese title of the column
- **Place:** not found (text key watchlist.fact.note.moved)
- **Repair:** Use the localized title of the column in the note

### PRF-loose-4 (1) The popover Columns stays open over the gallery, where its button is gone

- **Steps:** Demo copy, Portfolio, click Columns, press Opt-Cmd-2
- **Seen:** The popover hangs over the tiles, also after more keys, until Esc
- **Expected:** It closes with the change of the view
- **Place:** not found
- **Repair:** Close popovers when list and gallery change

### PRF-loose-8 (1) Settings: the note with Undo comes in at the top of the page and pushes every control 34 points down

- **Steps:** Settings, General, Chinese; choose Light, then at once click where Large in text size stood
- **Seen:** The click met the row above: the colours turned to red up, green down (the note offers Undo)
- **Expected:** The controls stand still while the note comes and goes
- **Place:** Sources/KeelApp/Workspace/SettingsWindowController.swift:277
- **Repair:** Give the note a place of its own of fixed height, or lay it over the page

### PRF-loose-9 (1) A sent exercise or lapse leaves no trace once its banner is gone

- **Steps:** Mock at 10:30 with orders; Portfolio, SPY Jan 15 620 Call, exercise or let lapse, confirm; dismiss the banner; look at Orders, Cancelled and the bell
- **Seen:** Nowhere a word of the instruction; quitting while it is on its way asks 'An order is on its way to IBKR' and names nothing. The review of a lapse is titled 'Exercise Option'.
- **Expected:** A notification that stays, the question names the instruction, and the title says lapse
- **Place:** Sources/KeelCore/Workspace/NoticeSource.swift:34
- **Repair:** Post the sent instruction as a notice too, and give sent.quit.title (Sources/KeelCore/Resources/en.lproj/Localizable.strings:4901) and the review title a form for exercise and lapse

### PRF-loose-10 (1) Stop adjusted once: with an impossible value the red error stands together with the normal sentence

- **Steps:** Order window, Sell, Stop, More from IB, adjust once: trigger on the wrong side
- **Seen:** A red line says it cannot be, beside it the sentence describes how it will work
- **Expected:** Only the error
- **Place:** Sources/KeelCore/Trading/OrderTicketPresentation.swift:591
- **Repair:** Write the sentence only when the pair of prices is valid

### PRF-loose-11 (1) Preview of a working order: 'closest 0.24 above' although the market stood closer when it was placed

- **Steps:** Mock with orders, place a buy limit just below the market, Space on its row a few minutes later
- **Seen:** closest 0.24 above; at placing the distance was 0.01 to 0.20
- **Expected:** The least distance since placing, or nothing until a whole candle has passed
- **Place:** Sources/KeelCore/Peek/PeekClosestPrice.swift:29
- **Repair:** Keep the quote at the moment of placing as a candidate (the candle that was running then is left out)

### PRF-loose-12 (1) A working sell stop for more shares than are held has no hint

- **Steps:** Mock with orders: hold 600 NVDA with sell stop x 600, sell 150 with a limit order and let it fill
- **Seen:** Position 450, the stop still x 600, no word in the list that it would sell 150 more than are held
- **Expected:** A small hint in the row, for example '150 more than you hold'
- **Place:** not found
- **Repair:** Compare the working closing quantity with the position when the row is built

### PRF-loose-13 (1) The card about Today draws a straight line from 0 to the result

- **Steps:** History, Make Card, Today, a style with a curve
- **Seen:** A straight line from 0 to +5,760 that looks like the course of the day
- **Expected:** The day line that Keel keeps for the time line, or no line
- **Place:** Sources/KeelDomain/Cards/CardBook.swift:242
- **Repair:** The path is .results([0, result]): give the points of the day line when they are known, otherwise the case without a curve

### PRF-loose-14 (1) While Keel is in front and locked, a fill or an alert gives only a sound

- **Steps:** Lock Keel, let it stay in front, let an alert come true with gateway.sh price
- **Seen:** A sound, but neither a notice of macOS nor a word on the lock screen
- **Expected:** Something to see, at least that there is a new notification
- **Place:** Sources/KeelCore/KeelStore.swift:3878
- **Repair:** Treat a locked window as not in front for the notices of macOS (without symbol and price, as in the background)

### PRF-loose-15 (1) Chinese Portfolio: options inside a group stand without their symbol

- **Steps:** Chinese, Portfolio, Positions, All
- **Seen:** Below NVDA the option reads only date, strike and call (in Chinese); English shows 'NVDA Jan 15 192.5 Call', and TSLA outside a group keeps its symbol in Chinese too
- **Expected:** The same rule in both languages
- **Place:** Sources/KeelCore/ViewModels/PortfolioViewModel.swift:2574
- **Repair:** Use the title with the symbol in Chinese too, at least where the column has room

### PRF-loose-16 (1) Option order window: 'Option prices are not drawn on the stock chart.' lies over the volume bars

- **Steps:** open.sh mock-loose-1 new rehearse orders at 2026-12-22T14:45; Trade, NVDA, Options, right click an ask, Buy...
- **Seen:** The white sentence runs straight across the red and green bars
- **Expected:** The sentence on free ground
- **Place:** Sources/KeelUI/Chart/ChartOverlays.swift:1314
- **Repair:** Give the note a plate in the colour of the ground, or put it above the volume bars

### PRF-loose-17 (1) Small slips of words and drawing

- **Steps:** Each at its place: stop card in the order window, File > import sheet, card window, Portfolio at 960 with the side bar hidden, alert note, Alerts popover, order window of shares and of options
- **Seen:** Stop card '4.7 % below' with a space, elsewhere '42.3%'; import sheet 'Saved Thu, Dec 24, 7:02 AM' without ET; the ring of the chosen card style is cut in the right column (CardStylePicker.swift:139); side bar hidden at 960 points: the blue row ends square at the right; the note 'Alert added ... Undo' stays after the alert has sounded; choosing Do Not Disturb in the Alerts popover makes the content taller and scrolls its row half out of sight; 'Working now. Ends at 4:00 PM ET.' for shares, 'Works now until 4:00 PM ET.' for options
- **Expected:** One form each, nothing cut
- **Place:** Sources/KeelApp/Cards/CardStylePicker.swift:139 (the ring; the others not found)
- **Repair:** One small change each

### PRF-loose-18 (1) Mock: on a closed day it sends live prices far from its own candles (the mock)

- **Steps:** open.sh mock-loose-1 new rehearse orders at 2026-12-25T11:00, Trade, NVDA
- **Seen:** Last 184.35 beside candles that end at 178.39, one giant last candle, trades dated on the holiday
- **Expected:** The last price of the last session
- **Place:** Sources/KeelMock/MockGateway+Living.swift:139
- **Repair:** Send only the frozen quote while the calendar is closed
