# AUDIT-0: the early comparison of the app with its specification (2026-12-23)

An early round of `docs/dev/tasks/AUDIT.md`, made while seven steps were still being built. The complete audit comes after the last step.

## How It Was Done
- Four sessions read `main` at `3c73813` beside the specification, `design/r13/`, the prototype in `design/mockup-src/` and the owner's decisions: chart, preview and options; orders and portfolio; alerts, lists, palette, lock and the rest; what the steps left over. They reported 44 findings.
- A fifth session tried to refute each of them: it opened the code that was named, looked for callers and states that would make the finding wrong, and searched `docs/DECISIONS.md`, `docs/dev/ANSWERS.md` and the plan of `A43` and `A47` to `A57`. 41 hold and stand below, those with one cause in one row; 3 are dropped.
- Everything was read, nothing was run: no build, no test, no opened app, no Gateway. "Holds" means proven in the code; what is only likely says so.

## Not Checked
- How dragging, scrolling, focus, sounds, Touch ID and notices of macOS feel or look in the running app, and everything a real Gateway decides: how many strikes an expiry has, whether IBKR takes a price cap away from a working order, whether message 2148 ever comes, what a refused cancel or a second request for the same tape brings.
- Pictures: about half were compared with the prototype, nearly all of them dark and English.
- Read only in part: the import of statements, exercise, Undo after a cancel, the sums behind day P&L and margin, `ORDER-TYPES.md`, the Chinese wording, the reports `T01` to `T19`, `WALK-1.md` and `WALK-2.md` (headings only).
- From `AUDIT.md` still open: every menu item and key followed to its effect, the look of highlighted rows, the `IB` tag of the popover of lists, the walk of the first day with the hidden hand.
- Left-overs that nobody followed to the end: tests for a damaged `lock-bars.json` and `market-rules.json`; options that trade until 4:15 PM in preview and replay; buying power taken as four times the freed margin; a silent Gateway; sleep of the Mac.

## What Holds
Short names: PVM `Sources/KeelCore/ViewModels/PortfolioViewModel.swift`, TCVM `…/TradeChartViewModel.swift`, CGVM `…/ChartsGridViewModel.swift`, Store `Sources/KeelCore/KeelStore.swift`, Hub `Sources/KeelCore/Market/MarketHub.swift`, Orders+ `Sources/KeelIB/IBBroker+Orders.swift`, Ref+ `Sources/KeelIB/IBBroker+Reference.swift`, OTVM and ORVM `Sources/KeelCore/Trading/Order{Ticket,Review}ViewModel.swift`, OS `Sources/KeelDomain/Orders/OrderSentences.swift`, Spec `design/docs/FEATURE-SPEC.md`, IBI `design/docs/IB-INTERFACES.md`, OWT `design/r13/ORDER-WINDOW-TYPES.md`, parts `design/mockup-src/app/parts/`.

| What | Asked | Now | Needed | Weight | Step |
|---|---|---|---|---|---|
| A cancel that does not go through is told to nobody; the order works on | IBI:126; `AUDIT.md` (every button has an effect) | Store:2304, 2365, 2367 (`try?`); later refusals Orders+:369-377 end at Store:3052 | A sentence at the order, a notice when it comes later | high | G01 |
| An order of TWS or IBKR Mobile (client 0, order 0) counts as Keel's own: Modify, Cancel and dragging are offered and fail (likely: the two zeros are from the documents) | IBI:73 | Client number alone: PVM:1809, 1832, 3146; TCVM:2724; `PeekPanelViewModel.swift`:829; Store:2298; `CancelOrderAlert.swift`:156. A fixed 0: `PeekOrderAndFillKinds.swift`:396. Right only in ORVM:295 | One rule in one place | high | G01, chart G07 |
| Warnings of IBKR about an accepted order (399, 404, 2109, 2161) are never shown | IBI:126 | Orders+:365-367; dropped at Store:3052 and Hub:411 (reads 2152 only) | The notice names its order and is shown with it | middle | G01 |
| "IB margin warnings" in Settings switches nothing | parts `settings.js`; IBI:129 | 2148 becomes a general notice (Orders+:452) and ends at Store:3052 | A notification of this kind | middle | G01 |
| Every rejection gets the advice about margin | Spec 7; picture `notifications-page-reject-dark` | Store:2865, a fixed sentence | Margin advice only for a margin reason | low | G01 |
| The chain of a real expiry ends 15 strikes from the price; the expected move, held and working contracts can lie outside, and nothing leads there | Spec 6 (line 118) | Ref+:281, 302 | All strikes of the expiry as rows; quotes for those in sight | high | G02 |
| The head of the chain lacks the option volume of the day and its average, and explains none of its figures | parts `options.js`:121-123; IBI:87 | Never filled: `KeelStoreTrading.swift`:921; ticks 100 and 105 not asked: `IBBroker+Market.swift`:70; no tool tip in `OptionChainViewController.swift` | Both numbers and five short explanations | middle | G02 |
| Option risk never becomes a notification, a red badge or a sound; its three switches do nothing | Spec 1 and 7; parts `notifications.js`, `settings.js` | `OptionRiskEvaluator.swift`:113 has no caller; only rows of the bell (Store:3742) | Each new risk is told once | high | G03 |
| Notices of macOS have no buttons for an alert that sounded | `design/r13/ALERTS.md` 3.6, line 194 | No category is registered; `LiveSystemEffects.swift`:439 drops every other answer | The buttons of each repeat rule, with their effect | middle | G03 |
| In a replay the bell and the sidebar count today's notices | `design/mockup-src/app/core.js`:831 | Store:3353; `ToolbarController.swift`:236, `SidebarViewController.swift`:87 | Count what had arrived by then | low | G03 |
| The Chinese sentence of an alert on an option names the contract in English (likely) | `ANSWERS.md` (texts through the localizer) | `AlertKindCatalog.swift`:882, 1017; the English slot is passed on in `AlertWindowViewModel.swift`:306 | The name in the chosen language | low | G03 |
| Without a broker at the start, or with a file that cannot be loaded, no window opens and nothing is said | Reports `A22`, `A36`; `CODE-1.md` keeping-3 | `AppDelegate.swift`:104 connects before the store exists; its `catch` writes to standard error | The window first, then the connection | middle | G04 |
| An order whose answer was lost is forgotten when Keel quits before it reconnects | Report `A33` | `trading.unanswered` lives in memory only (`KeelStoreTrading.swift`:668), `lostAnswers` (`IBBroker.swift`:151) too | Kept on the disk until it is resolved | middle | G04 |
| The account number is written out everywhere but in History | Prototype, every page; Spec 9.8; `PLAN.md` `A42`.6 | `ToolbarController.swift`:428, 518; `OrderTicketPresentation.swift`:42; ORVM:784; `ShortcutsAndAboutViewModel.swift`:113; `SettingsViewModel.swift`:926 | One masked form | middle | G04 |
| Prices below a dollar or with half a cent are cut to cents in Portfolio, in the review's rows and in notices | The app's own rule, `TradingPhrases.swift`:36 | PVM:2854-2876, 3407-3483, 3538, 3862; OS:997-1015, 1082-1196; Store:2889; `TradingPhrases.swift`:44; `SentOrderNote.swift`:60; `TradeDetailViewModel.swift`:1724, 1740 | One price format | middle | G05 |
| A stop with "Cancel if" is said to be held until that condition | OWT 4.1 | OS:877 does not look at `conditionsCancelOrder`; shown by `PeekPositionKinds.swift`:368 | Say what the condition does | low | G05 |
| An implied volatility of 200% or more reads a hundred times too small | `OptionChainViewModel.swift`:541 multiplies always | PVM:2901 | Multiply always | low | G05 |
| Gallery tiles lack the percent beside the profit | `design/mockup-src/Q-Peek.src.html`:982 | PVM:3868 | Add it for a single stock position | low | G05 |
| "Rel" is English in the Chinese app | Rule 16 | PVM:3455 | The word of the language file | low | G05 |
| After a reset, before connecting, Portfolio says "No positions yet" | Report `A36` | PVM:2654 | Say that Keel is not connected | low | G05 |
| The price cap of a working MidPrice or Relative order cannot be taken away, and the review shows it as gone (likely) | OWT line 121 and section 12 | OTVM:1143-1165; `IBOrderMapper.swift`, `applying` | The change can say "no cap", or the field refuses | middle | G06 |
| The review calls the attached stop "stop limit 180.67" and hides that the limit is the same price | `WALK-2.md` N52 | ORVM:841; `BrokerModels.swift`:1786 | Name both prices | middle | G06 |
| Relative from $ to %: 0.00%, which the window refuses at once | parts `ticket.js`:199 | OTVM:496 | At least 0.01%, back on the price step | low | G06 |
| A sell order of another program that appears during the review of a close is not mentioned | Report `A35` | ORVM:424, `staleReason` compares the size only | Compare the orders again | low | G06 |
| The small chart of the order window crowds a whole trade date into its width | Pictures `ticket-option-dark`, `ticket-stock-limit-bracket-dark` | `MarketHub+A19.swift`:389, 432 | As many candles as fit | low | G06 |
| A measurement or pattern jumps to other candles when the interval, the symbol or the hours change, or older candles come | Spec 3 | `TradePageViewController.swift`:354, 664; TCVM:852, 1866 keep bare indexes | Keep both ends by time and price | high | G07 |
| A slow sideways swipe does not move the chart | Spec 3 | `ChartInteraction.swift`:498 throws the rest away | Add the rest up | middle | G07 |
| Tags on the chart and the figures in the head of Trade explain nothing, although the texts are written | parts `chart.js`:202, 274, `chart.html` | No reader of `tooltip` in `Sources/KeelUI/Chart/`; `ChartToolbarView.swift` sets one only at :483 | Show the prepared texts | middle | G07 |
| In Chinese the head of Trade says in English that an index cannot be traded | Rule 16 | TCVM:2383 | `phraseBook.indexNotTradable` | middle | G07 |
| Zoom In and Zoom Out do nothing on 1M to Max | Spec 3 (the prototype has the same fault) | TCVM:906, 1736 | Zoom from the range shown | low | G07 |
| Interval of the Trade chart and columns of the chain are not restored (likely) | `PLAN.md` `A30`.4 | Store:4385 has no field for them | Save both | low | G07 |
| On Charts Esc is lost once after a pinned lens went with its set (likely) | Spec 5 | CGVM:500 | Update the marker | low | G07 |
| "mic" and Return add Taiwan Semiconductor, not Micron | `design/mockup-src/kit/keel-data.js`:263; picture `sidebar-add-symbol-dark` | `WatchlistViewModel.swift`:1433 | One ranking for all fields | middle | G08 |
| A scanner list keeps the ranking of the moment it was opened | Spec line 56; report `A18` | Hub:2189-2221 | Ask again while it is in sight | middle | G08 |
| In a long list the bell is missing and GOOGL is cut to "GOO..." | Picture `sidebar-list-scanner-dark` | `ListPaneView.swift`:2145 | Room for the symbol and its bell | low | G08 |
| Back on a stock within 15 seconds its trades may stay empty (likely) | `design/docs/IB-CAPABILITIES.md`:376 | `MarketNeed.swift`:475 gives the tape back after 3 s | Keep it 15 s while there is room | low | G08 |
| Clicks in the floating preview do not count against the automatic lock | `MainWindowController.swift`:239 | `PeekFloatingPanel.swift`:13; not connected in `PeekContainerController.swift`:225 | Connect it | low | G08 |
| Keyboard Shortcuts lacks pointer actions, Space in a replay and Option-Up / Down | Picture `shortcuts-sheet-dark` | `CommandRouter.swift`:1374 | The missing rows | low | G08 |
| Hide Toolbar has no shortcut | Picture `shortcuts-sheet-dark` | `CommandRouter.swift`:1010 | Option-Command-T | low | G08 |
| "Let alerts through Focus" probably does nothing (likely; from general knowledge of macOS) | `ALERTS.md` section 7 | `make-app.sh`:111 signs without the permission | Dim it with its reason | low | G08 |

## For the Owner
1. The stop that Keel attaches to a new order is a stop limit whose limit equals the stop price: in a fast fall it can stay unfilled. Should the limit lie a little beyond the stop, should a plain stop be the default, or does it stay as it is? Until then `G06` only makes the review say it.
2. The card "This moment" was to show only during a replay (#93). The prototype of the chosen design does not have it; the marks on the replay bar tell the same. Is that enough?
3. Alerts that pass through a Focus need an app that is signed with an Apple developer account. Is there one for Keel? Until then the switch is dimmed.

## Dropped
- *The preview never knows when an order was placed:* decided. IBKR gives no time of placing, `T23` took the field out ("nothing asks for them"), and a record of Keel's own that covers one session only is what the owner turned down on 2026-12-22.
- *Small tiles on Charts without lines:* the approved prototype draws none (`grid.js`:70), and for the look the prototype wins (`ANSWERS.md`).
- *No card "This moment" in the preview:* switched off in the approved prototype (`Q-Peek.src.html`:844); question 2 above.
- Half of the finding on the View menu: *Collapse Replay Timeline* stays, because the owner asked for a strip that can be folded away (#88) and it works.
