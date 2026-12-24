# The Repairs of the Rehearsal, Proved by Hand

On 2026-12-24 testers opened the app that holds the repairs of `REHEARSAL-1.md` and `READ-3.md` on the mock gateway and repeated by hand what had been wrong. This page has what they found beside it. The names of the finds stand in `PLAN.md` where a step repairs them. All prices, sizes and accounts are those of the mock.

Weight: 3 = before the owner trades with it (a wrong order, money, a number or a state one would trust and that is wrong), 2 = a fault in normal use, 1 = small.

## Closing, Changing, Cancelling, Sending

Repeated: 34; gone 34, still there 0, changed 0, not repeated 0.

### PRF-orders-1 (2) A halted stock is closed and ordered as if it traded: 'Working now', and Close takes the stop away

- **Steps:** gateway.sh NAME halt QQQ; Portfolio, QQQ with a stop, Close..., tick, Confirm
- **Seen:** Review says 'Working now. Ends at 4:00 PM ET.', no word of the halt (the flag is there: only the tag over the book on Trade shows it). The stop is cancelled, the sale waits, 100 QQQ stand without a stop.
- **Expected:** 'Trading in QQQ is halted: the order waits until it goes on' in order window and review, for a close with a stop as a line to tick
- **Place:** Sources/KeelCore/Trading/OrderReviewViewModel.swift (makeWarnings; quote.isHalted is read only in ViewModels/TradeDetailViewModel.swift:958)
- **Repair:** a warning from quote.isHalted, mustTick when a stop goes for the close

### PRF-orders-2 (2) 'Change Price...' in the note about a closing order that waits puts the keyboard into Quantity: a typed price becomes a number of shares

- **Steps:** Close a position that does not fill, wait ten seconds, Change Price..., type 534.10
- **Seen:** The change window opens with Quantity selected; 534.10 becomes 'Sell 534 QQQ, limit 535.76' (Review asks for a tick because 434 are not held; with a buy to cover or a larger position nothing would)
- **Expected:** The keyboard in Limit price, its text selected
- **Place:** Sources/KeelApp/BannerAndNoteBarView.swift:169 (openModifyOrderReview), first field in Sources/KeelApp/Trading/OrderWindowSheetController.swift
- **Repair:** hand on which field takes the keyboard; for a change always the price

### PRF-orders-3 (3) Selling a held spread is calculated as if the short leg were not held: 'Largest gain Unlimited', 'Largest loss -$1,265' for an order that ends both legs

- **Steps:** Held: 5 long SPY 620 C, 5 short SPY 630 C. Options, Jan 15, click Bid of 620 and Ask of 630, both x 5, Review
- **Seen:** Builder and review: 'Largest gain Unlimited', 'Largest loss -$1,265.00', breakeven 633.55, chance of profit 21 %, buying power used $4,998, a curve that rises without end; the leg list has 'Held 5 620 Call' and says nothing of the held short 630 calls
- **Expected:** Both legs only close: nothing is left, no largest gain or loss, buying power freed
- **Place:** Sources/KeelCore/Trading/StrategyBuilderViewModel.swift:304 (heldOptions takes only legs with quantity < 0)
- **Repair:** count held short options that a bought leg buys back in the same way (held leg with negative quantity)

### PRF-orders-4 (2) Closing or selling a long call that covers a sold call says nothing: the sold calls stand naked afterwards

- **Steps:** Held: 5 long SPY 620 C, 5 short SPY 630 C, 200 SPY. Close... on the 620 call, Confirm
- **Seen:** No line; afterwards 5 short 630 calls with 200 shares: three have nothing behind them. For the shares the line exists ('After this sale 2 SPY calls ... have no shares behind them').
- **Expected:** The same line for the sale of a long call
- **Place:** Sources/KeelCore/Trading/WhatBecameOfAnOrder.swift:237 (guard !draft.isOption)
- **Repair:** for the sale of a call compare sharesNeededToCover with and without the sold contracts

### PRF-orders-5 (3) Risk $ with the stop switched off: Review and Confirm stay open, the number of shares comes from a stop that nobody sees, and 'Loss at the stop' is shown though no stop is sent

- **Steps:** Settings > Trading > attach a stop and a target on. AMD, key b, Risk $, switch Stop and target off. Limit 138, Tab, Review, tick, Confirm
- **Seen:** Red: 'Risk $ needs a stop', yet Review... works. With the limit at 141 it says 73 shares; at 138.00 it says 'Buy 2,171 AMD', $299,598, 122.8% of net liquidation, 'Loss at the stop -$217.10, 0.07% away'. The mock got BUY 2171 LMT 138 GTD and no stop at all. (The old stop price 137.90 is still in the draft.)
- **Expected:** Without a stop no number of shares, no Review, no 'Loss at the stop'
- **Place:** Sources/KeelDomain/Orders/OrderDraft.swift:725 (resolved quantity takes bracketStopPrice without asking hasBracket); Sources/KeelDomain/Orders/TicketCalculator.swift:341 (hasBracket || sizeMode == .riskDollars)
- **Repair:** in both places ask for hasBracket: the quantity is then 0 and riskSizingNeedsStopMessage (TicketCalculator.swift:381) shuts Review

### PRF-orders-6 (1) Beside the docked preview the State column of Orders is cut off in the middle of a word, without an ellipsis

- **Steps:** Orders with an order that waits, Space
- **Seen:** 'Waits for the entry to fill, then for its trigger', 'Waits for SPY above 620.00 and 2:30 PM E', 'Cancelled by Trader · 40 of 100 had' end at the edge
- **Expected:** An ellipsis or a second line
- **Place:** Sources/KeelApp/Portfolio/PortfolioTableView.swift (width of the column State when Distance, TIF and Hours are gone)
- **Repair:** truncate at the tail, whole text in the help tag

### PRF-orders-7 (1) A candle that was pinned in the small chart of one order window stays pinned in the windows of every other symbol

- **Steps:** Order window AMD, click a candle, close; open the window of an NVDA option, then AMD Sell
- **Seen:** Head of the small chart says '5:15 AM ... Pinned' instead of the latest candle, in every order window that follows, review included
- **Expected:** A new window begins with 'Latest'
- **Place:** not found (small chart of Sources/KeelApp/Trading, OrderLeftChartAndBookView)
- **Repair:** forget the pinned time when the sheet closes or its symbol changes

### PRF-orders-8 (2) The cancel of the stop is confirmed late: sheet and page go on without a word that the position stands without its stop

- **Steps:** MSFT 120 with a stop, Close..., tick; gateway sleep; Confirm; wait 7 s; gateway wake
- **Seen:** The open sheet keeps 'Not sent: IBKR did not confirm in time that this order is cancelled' and a dead Confirm, although the line about the stop has gone from it. After Cancel the page has no note about it either; the old note 'Attach a stop and a target to new orders: on. Undo' of ten minutes before comes back in its place. Only the bell tells, and its title is 'Sell stop 443.54 x 120 MSFT cancelled'.
- **Expected:** In the sheet 'The stop is cancelled now, the position has none' with Review Again; a warning on the page; 'MSFT has no stop' in the title at the bell
- **Place:** Sources/KeelCore/Trading/OrderReviewViewModel.swift:651 (message is made once); Sources/KeelCore/Trading/KeelStoreTrading.swift (tellEndAfterFailedClose writes the bell only)
- **Repair:** post a trading note of kind warning in tellEndAfterFailedClose; make the message of the sheet anew when the order has ended; notes older than a minute do not come back

## What Became of an Order, Previews, History, Replay

Repeated: 10; gone 10, still there 0, changed 0, not repeated 0.

## The Option Chain, Lines, Prices That Stand Still

Repeated: 8; gone 7, still there 0, changed 1, not repeated 0.

- `REH-V13` changed: 33/49 contracts live with no price; no visible reason

## The Connection

Repeated: 21; gone 21, still there 0, changed 0, not repeated 0.

## Candles and Hours

Repeated: 16; gone 16, still there 0, changed 0, not repeated 0.

## The Whole App in Chinese and in Light

Repeated: 0; gone 0, still there 0, changed 0, not repeated 0.

### PRF-chinese-1 (2) The Trade page shows bid and ask size in hundreds and cut off, every other place in shares

- **Steps:** open.sh mock-chinese-1 new rehearse orders chinese at 2026-12-22T10:30; key cmd+2 (NVDA), look beside bid x ask; then key space, tap 详情
- **Seen:** '183.80 × 183.81 5 × 5' in the head of Trade while the order book beside it says 1,100 × 1,200 and the preview says 买量 × 卖量 500 × 700; a size of 40 shares becomes 0
- **Expected:** one unit in every window: shares, as the Gateway sends them
- **Place:** Sources/KeelCore/ViewModels/TradeChartViewModel.swift:2491
- **Repair:** take the size as it comes (KeelFormat.integer), no / 100

### PRF-chinese-2 (1) The date of the next dividend is English in the Chinese app

- **Steps:** open.sh mock-chinese-1 new rehearse orders chinese at 2026-12-22T10:30; key cmd+2, tap 资料, scroll to 事件
- **Seen:** '下次股息（IB 预估） Wed, Mar 10 2027 · 0.01'
- **Expected:** '2027年3月10日 周三 · 0.01'
- **Place:** Sources/KeelCore/ViewModels/TradeDetailViewModel.swift:1470
- **Repair:** WorkspaceDayNames does not know a label with a year: use phrases.dayText(div.nextExDate), as PeekStageBuilder.swift:847 does

## What Nobody Had Tried

Repeated: 7; gone 7, still there 0, changed 0, not repeated 0.
