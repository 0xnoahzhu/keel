# The Order object and its companions

This part covers the TWS API `Order` object (147 fields, protobuf field numbers 1-147, mirror `tws-api/ref/order.md`), its three map entries, `OrderState` (30 fields), `OrderCancel` (3), the protobuf `OrderCondition` message (13 fields) and the six condition reference pages, `ComboLeg` (protobuf message, 9 fields, plus the reference page's leg `Price`), `DeltaNeutralContract` (3), `SoftDollarTier` (3), `TagValue` (2), and the order guides on the reading list (objects, trigger methods, MiFIR, minimum price increment, pre-borrow, TWS settings for precautions, resubmission and SMART routing). The checklist has 249 lines (248 distinct keys: ComboLeg appears as both MSG and STRUCT); every key has a row below, plus 13 extra rows (error codes, contract venues, guides, a protobuf companion message). Tape 1.3.0 was checked in `src/main/ib/orderBuilder.ts` (what it really sets), `src/main/ib/tws/protoEncoder.ts → orderProto` (what it can carry: it passes any field present on the Order object), `protoDecoder.ts`, `orderMapping.ts`, `shared/orderRules.ts`, `shared/orderTiming.ts` and `docs/ARCHITECTURE.md` lines 131-400 and 1531-1704. "Passes through, never set" means protoEncoder maps the field but no Tape code puts a value in it. Keel references: FS = `FEATURE-SPEC.md` (section number), IBF = `IB-FEATURES.md` (M-number or section), IBC = `IB-CAPABILITIES.md` (research notes, not the approved set), IBS = `IB-SESSIONS.md`. The mirror gives no server-version numbers at all; the version names used in focus point 4 come from Tape's `src/main/ib/tws/messageIds.ts`.

## Comparison

### Order: identity, linkage, transmission

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order` | The order object used to place and manage orders. Required for any order: action, orderType, totalQuantity, lmtPrice / auxPrice as the type needs, tif (default DAY) (doc/orders/objects.md). | uses: orderBuilder.ts → buildOrders builds every order; protoEncoder.ts → orderProto | FS §4 ticket, FS §8 review rule, IBF M5, M6, M10 | KEEP | The proto `Order` lacks the preset bracket ids; they travel in `PlaceOrderRequest.attachedOrders` (see `msg:AttachedOrders`). |
| `Order.clientId` | The API client id which placed the order. | decodes (openOrder); used for ownership and cancel rights (shared/orderOwnership.ts) | IBF §3 "placed outside Keel" tag (orders from Mobile / TWS) | PLUMBING | observed: orders placed in Mobile / TWS and not bound arrive as order id 0, client 0 (ARCHITECTURE.md 135-136). Keel's tag rests on this. |
| `Order.orderId` | The API client's order id. | uses: sent in PlaceOrderRequest.orderId, not inside Order (protoEncoder.ts placeOrder) | not named; implied by Modify / Cancel (FS §2) | PLUMBING | Ids are per API client; Tape keys orders by client id + order id (ARCHITECTURE.md 133). |
| `Order.permId` | The host (IB) order identifier, int64. | decodes; used to match lists, completed orders and Cancel all (orders.ts) | not named | PLUMBING | Stable across clients; the key for linking a fill, a completed order and a working order. |
| `Order.parentId` | Order id of the parent, for bracket and auto trailing stop orders. | uses: bracket children (orderBuilder.ts buildOrders) | FS §4 bracket via chart lines; IBF M6 "bracket children shown as a linked pair" | KEEP | observed: children take the parent's TIF; trailing children only under LMT / STP LMT parents (328) (ARCHITECTURE.md 351). |
| `Order.parentPermId` | "Parent order Id." int64. | decodes in completed orders only; not in protoEncoder | not used | PLUMBING | Links a completed child to its parent when the client-side parent id is gone. |
| `Order.account` | The IBKR account identifier for the request. | uses: set from the connected or modified order's account (orderBuilder.ts) | FS §8: account always shown in the review sheet | KEEP | Single-account scope: still send it explicitly so a login with several accounts never picks one silently. |
| `Order.orderRef` | The order reference; "Intended for institutional customers only" (text cut off in the mirror). | uses: the ticket's "note" (orderBuilder.ts attributeFields; plain text up to 128, orderRules.ts) | IBC 2.5 (14) only, not in FS or IBF | ADD | A note that travels with the order and comes back on its fills (Execution.orderRef): show it in the ticket's More section and on order / fill rows. Tape refuses control characters. |
| `Order.submitter` | Field with no description on the ref page; changelog 2025-02-07: "returns the username that submitted a given order" (also on Execution). | decodes (openOrder, completedOrder); shown only in the API log (messageSchema.ts) | not used | ADD | Low value: on an order "placed outside Keel" show which IB username sent it. SUBMITTER = server version 198 (Tape messageIds.ts). |
| `Order.transmit` | Whether TWS transmits the order; false keeps it in TWS only, erased on logout. Protobuf users must set it true explicitly. | uses: true; false on bracket parent and first child, last child transmits (orderBuilder.ts) | IBC 1.4 staged orders; FS §4 bracket | PLUMBING | observed: a what-if without transmit is refused (321 per Tape; the mirror's 413 says the same). Never leave it unset in protobuf. |
| `Order.whatIf` | Returns commission and margin information instead of placing the order. | uses: buildPreviewOrder; ticket footer and review sheet (WhatIf.tsx, Dialogs.tsx OrderEstimate) | FS §8 review "IB what-if margin and commission"; IBF M5 | KEEP | observed: the answer comes in parts (placeholder commission 0 plus price-band notice, then margin); Tape merges, 400 ms settle, 8 s timeout (ARCHITECTURE.md 357, 390-398). |
| `Order.whatIfType` | int32 with no description. | not implemented (not in orderProto) | not used | HOLD | Undocumented. Needs a test: values and effect on the OrderState returned. Field 143, added after server version 198. |
| `Order.deactivate` | true = order saved at IB but not submitted; can be reviewed and transmitted later from API, TWS or Client Portal; persists at IB unlike transmit=false. | not implemented (not in orderProto); ARCHITECTURE.md 370-371 "not sent yet" | IBC 1.4 and 2.5 (15) "draft at IB", low value | HOLD | A "Save at IB, send later" action in the review sheet. Untested: which server version accepts it, how it shows in openOrder, and whether Mobile can transmit it. |
| `Order.isOmsContainer` | true creates tickets from API orders when TWS is an OMS. | passes through, never set | not used | SKIP-scope | TWS OMS feature; Gateway-only individual use. |
| `Order.filledQuantity` | "Specifies the initial order quantity to be filled." | decodes in completed orders; used as the filled count (orderMapping.ts mapCompletedOrder) | FS §2 Cancelled tab, partial fills "150 / 400" | PLUMBING | Gives the filled part of a cancelled order from reqCompletedOrders. |

### Order: side, size, type, prices

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.action` | BUY or SELL; SSHORT and SLONG for some institutional accounts. | uses (orderBuilder.ts) | FS §4 B / S, FS §1 typed orders | KEEP | SSHORT / SLONG are institutional: never offer. |
| `Order.totalQuantity` | Number bought / sold (string decimal in protobuf). | uses: whole units for STK / OPT / BAG (orderBuilder.ts WHOLE_UNITS) | FS §4 shares / amount / risk; IBF §1.2 whole shares only | KEEP | observed: fractional 10243 through the API (ARCHITECTURE.md 360). |
| `Order.cashQty` | "The native cash quantity." | uses for forex only; stocks refused (orderRules.ts cashQtyInstrument) | IBF §1.2: Keel converts dollars to shares itself | SKIP | observed: stocks refuse cash quantity with 10244 (ARCHITECTURE.md 356). Keel's conversion is correct; never send cashQty. |
| `Order.orderType` | The order's type string (MKT, LMT, STP, ... per the order-types pages). | uses: 18 types (orderRules.ts ORDER_TYPES) | FS §4 LMT / STP / STP LMT / MKT; IBF M6 TRAIL | KEEP | Type rules live in the order-types area. |
| `Order.lmtPrice` | The limit price, for LMT, STP LMT and TRAIL variants. | uses (orderBuilder.ts priceFields); combos may be 0 or negative | FS §4 draggable entry line | KEEP | observed: TRAIL LIMIT takes exactly one of lmtPrice and lmtPriceOffset (321). |
| `Order.auxPrice` | Generic: stop price for STP / STP LMT, trailing amount, offsets. | uses: stop, trigger, trail amount, REL / SNAP / PEG offsets | FS §4 stop line; IBF M6 trailing amount | KEEP | |
| `Order.trailingPercent` | Trailing amount as a percent; exclusive with the trailing amount (auxPrice). | uses (orderBuilder.ts trailFields) | IBF M6 "trailing stop (amount or %)" | KEEP | |
| `Order.trailStopPrice` | Trail stop price for TRAIL LIMIT orders (the initial stop). | uses: optional for TRAIL, required for TRAIL LIMIT / MIT / LIT | IBF M6 trailing stop (initial stop not named) | KEEP | observed: TRAIL LIMIT without the initial stop is refused (321) (ARCHITECTURE.md 335). Keel's trailing control should show the initial stop. |
| `Order.lmtPriceOffset` | Documented under Adjusted Stop orders: price offset for the stop to move in increments. | uses as the TRAIL LIMIT / TRAIL LIT limit offset (orderBuilder.ts) | not used (IBF M6 has TRAIL only; IBC 1.4 lists TRAIL LIMIT) | ADD | Trailing stop limit: the trailing exit that can also work outside regular hours (IBS 24, one FAQ). In the ticket's trailing choice. observed: IB reports lmtPrice as stop + offset, read the offset back. |
| `Order.percentOffset` | Percent offset for relative (REL) orders. | uses for REL (0-100, 159) | not used | SKIP | REL is a low-value type for one individual; IBC says not on paper, Tape's paper account accepted it. |
| `Order.discretionaryAmt` | Amount off the limit price allowed for discretionary orders. | uses: stock / option LMT; options at most 10% of limit (201) | not used | SKIP | Niche; dropped without a word on the former OVERNIGHT venue (ARCHITECTURE.md 272). |
| `Order.discretionaryUpToLimitPrice` | true converts a Primary Peg order to D-Peg. | passes through, never set | not used | SKIP | Pegged type not offered. |
| `Order.triggerMethod` | How simulated stops, stop-limits, trailing stops and conditions trigger: 0 default, 1 double bid/ask, 2 last, 3 double last, 4 bid/ask, 7 last or bid/ask, 8 midpoint. Default: STK last, US OPT double bid/ask, combos bid/ask. Ignored for natively held stops. | uses: Advanced › Trigger method, filtered per instrument (orderRules.ts TRIGGER_METHODS) | not used | ADD | Option stops trigger on two consecutive bid/ask by default, not on trades. Show "Triggers on: ..." beside any stop and in the review, with a choice under More. observed: cannot change on a working order (kept without a word). |
| `Order.startingPrice` | The auction's starting price, BOX orders only. | passes through, never set | not used | SKIP | BOX-only. |
| `Order.stockRefPrice` | Stock reference price used by VOL orders to compute the limit. | passes through, never set | not used | SKIP | VOL orders not offered (Tape: "options-desk pricing models"). |
| `Order.delta` | The stock's delta, BOX orders only. | passes through, never set | not used | SKIP | BOX-only. |
| `Order.stockRangeLower` | Lower bound of acceptable underlying price, BOX price improvement and VOL. | passes through, never set | not used | SKIP | VOL / BOX only. |
| `Order.stockRangeUpper` | Upper bound of acceptable underlying price, BOX price improvement and VOL. | passes through, never set | not used | SKIP | VOL / BOX only. |

### Order: when the order may work (focus point 2)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.tif` | Time in force. The ref page lists DAY and GTC (GTC cancelled on a split; text cut off). objects.md: default DAY. place-order.md: OVT and OND deprecated after 2026-12-06. | uses: DAY, GTC, IOC, FOK, OPG, GTD (orderTiming.ts TIME_IN_FORCES) | FS §4 (not detailed); IBF M6 Day / GTC / until a date / at the open / at the close | KEEP | observed paper: FOK options only (201 stocks); OPG only MKT / LMT, not SMART options; IOC / FOK / OPG ignore outside RTH (2109); a working order changes TIF only DAY↔GTC or to IOC, 462 to or from GTD / OPG (orderTiming.ts 147-155). |
| `Order.outsideRth` | true allows the order to trigger or fill outside regular hours. From 2026-12-06: Outside RTH = 21:00-20:00 (T+1) ET; must not be set with exchange EARLY (place-order.md 325-340). | uses: on for Extended and also for Early + Day (orderTiming.ts sessionOutsideRth); off for Early | FS §4 line 80 "Regular / + Pre-market and after-hours / + Overnight"; FS §8 line 143 hours; IBS §3 row 2 | FIX | FS line 80 offers "+ Overnight" and line 143 states overnight 20:00-03:50, pre-market 04:00-09:30: both gone. Right: Regular 09:30-16:00; Extended = outsideRth 21:00 (T-1)-20:00; Early and Early + Day are separate rows (IBS §3). observed: 2109 when ignored (MOC, LOC, MIT, MTL, PEG MID); MIDPRICE refuses it (321); algos refuse it (201). |
| `Order.includeEarly` | Official Early-session flag: "Specify if the order should be filled during the Extended Trading Hours and Early Pre-session Trading", default false (ref/order.md, field 146). With exchange SMART it gives EARLY + DAY, 20:00-20:00 (T+1) ET; for TWS API 10.53.01 and above (place-order.md 325-383; changelog 2026-11-24, 12-01, 12-07). | uses for Early + Day, with outsideRth also on (orderBuilder.ts timingFields); refused below server version 228 (orders.ts prepare, encoder.ts checkOrder). observed: every Early + Day what-if on a live account, 2026-12-08, answered 10378 "EARLY order is not supported." (ARCHITECTURE.md 258-271) | IBS §3 row 3 "Early + Day"; IBC 2.5 "Around the clock" | FIX (HOLD until tested) | IBC line 260 and IBS line 87 present Early + Day as a working choice. Tape's real-Gateway observation (10378 on LMT DAY and every other check) is stronger evidence than the example: mark the row unconfirmed. Untested: the same order WITHOUT outsideRth (Tape always sent it on; IBS follows IBKR's example and leaves it unset). EARLY_SESSION = server version 228 (Tape messageIds.ts); the mirror names only the API version. |
| `Order.includeOvernight` | Deprecated, use includeEarly. Orders routed to OVERNIGHT with includeOvernight on API 10.53.01+ are rejected (place-order.md 288-292). | decodes and maps it back to Early + Day for old orders (orderMapping.ts ibOrderSession); never set | IBS §5 neverSend | SKIP | Deprecated and rejected on 10.53.01+; IBS is right never to send it. observed: 462 when a modify tried to change it (ARCHITECTURE.md 290). INCLUDE_OVERNIGHT = server version 189. |
| `Order.goodAfterTime` | Date and time after which the order is active. Format "yyyymmdd hh:mm:ss {optional Timezone}". | uses: "HH:MM" New York → next weekday occurrence with " US/Eastern" (orderBuilder.ts goodAfterTime); refused with algos (201) and in Early sessions | IBC 2.5 (9) "start later" only | ADD | "Start at" in the ticket's More section and in the review ("Starts 09:35 ET Mon"). observed: a modify must resend IB's own value or an active order is held until the next weekday (sameGoodAfter); refused on the former OVERNIGHT venue (201). |
| `Order.goodTillDate` | Date and time to cancel if not filled; only with tif GTD; exclusive with duration. | uses: "yyyyMMdd HH:mm:ss US/Eastern", default the next session close from liquidHours | IBF M6 "until a date"; IBC 1.4 | KEEP | Format for goodTillDate itself is not stated on the ref page; Tape's format was accepted on paper. |
| `Order.duration` | Seconds the order stays active, GTD only; exclusive with goodTillDate. | passes through, never set ("GTD by duration" not offered, ARCHITECTURE.md 366) | not used | SKIP | GTD by date covers it; "cancel in 30 min" is a possible later convenience. |
| `Order.activeStartTime` | "Defines the start time of GTC orders." No format given. | not implemented (in orderProto pass-through; not decoded) | IBC line 80 "Timed activation" | FIX (HOLD) | IBC line 80 gives 'yyyymmdd hh:mm:ss' with zone for goodAfterTime, activeStartTime, activeStopTime and autoCancelDate; the mirror documents that format for goodAfterTime only. Right: format of the other three is not documented. Untested (IBS test 18). |
| `Order.activeStopTime` | "Defines the stop time of GTC orders." No format given. | not implemented | IBC line 80 | HOLD | Could give a daily window to a GTC order; behaviour untested. Tape chose not to offer the GTC active window (ARCHITECTURE.md 367). |
| `Order.autoCancelDate` | "Specifies the date to auto cancel the order." | decodes in completed orders; not sent | IBC line 80 | SKIP | Overlaps GTD; undocumented format. |
| `Order.allowPreOpen` | bool, no description. | not implemented (not in orderProto) | IBS 16 and §3: "Regular + Pre-market" row reserved until tested | HOLD | IBS's reading (TWS "Allow order to be routed and executed during pre-open session") is a guess from TWS labels. Test: RTH-only DAY LMT with allowPreOpen=true, what window. |
| `Order.ignoreOpenAuction` | bool, no description. | not implemented | IBS 16, test 2 | HOLD | Untested; mirrors the TWS "Ignore opening auction" box (IBS 29). |
| `Order.imbalanceOnly` | "imbalance only open orders" or "imbalance only closing orders". Error 10342 when not allowed. | passes through, never set; decodes | IBC line 75 names it | SKIP | Auction-imbalance orders are niche for one individual. IMBALANCE_ONLY = server version 199. |
| `Order.conditionsIgnoreRth` | Whether conditions are also valid outside regular trading hours. | uses: the conditions' "incl. extended hours" box (orderBuilder.ts conditionList) | IBS §3 line 106: row 1 false, rows 2-3 true | KEEP | observed: a modify can change it (values, not kinds) (ARCHITECTURE.md 350). |
| `Order.conditionsCancelOrder` | Conditions either activate the order or cancel it. | uses: submit or cancel when met (orderRules.ts CONDITION_CANCEL_TYPES) | IBF M6 has "Send only when…" only | ADD | "Cancel if…" (for example cancel my buy if SPY falls 2%). LMT and MIDPRICE only (148). observed: cannot switch submit / cancel on a working order (ignored silently). |
| `Order.conditionsIncludeEarly` | Conditions are evaluated during the Early session only when true (ref/order.md 156; place-order.md 385-387). | passes through, never set: conditions refused in both Early sessions (orderTiming.ts earlyCondition). observed: price condition with conditionsIncludeEarly on the EARLY venue, live what-if 2026-12-08 → 10379 "not supported for this instrument or is not enabled for this account" | IBS line 106 maps rows 3 and 4 to conditionsIncludeEarly=true | FIX | IBS line 106 should say: conditions in the Early rows are refused on a real Gateway (10379 for Early, 10378 for Early + Day); disable conditions in rows 3-4 until a test passes. |
| `Order.conditionsIncludeOvernight` | Deprecated, use conditionsIncludeEarly; rejected with OVERNIGHT on 10.53.01+. | not implemented (not in orderProto) | IBS §5 neverSend | SKIP | COND_ORDER_WITH_OVERNIGHT_PARAM = server version 226 (Tape messageIds.ts; not in the mirror). |
| `contract:exchange=EARLY` | Contract.exchange "EARLY" routes to the Early venue 20:00-21:00 ET; do not set outsideRth (place-order.md 329-363). | uses for the Early session, primary exchange set (orderBuilder.ts orderContract). observed live what-if: LMT DAY accepted (also with outsideRth); MKT / STP 387; GTC / IOC 201; iceberg 10255, AON 10257, sweep 10267; discretion and good-after accepted in what-if | IBS §3 row 4 "Early" | KEEP | observed: below server version 228 the venue is unknown (200 "No security definition" for a 193 client on a 228 Gateway) (ARCHITECTURE.md 247-249). A what-if acceptance is weaker than a real order. |
| `contract:exchange=OVERNIGHT` | Unavailable after 2026-12-06 02:00 ET; resting orders cancelled; API 10.52.01 and below redirected to EARLY. | not sent (orderRules.ts routeName refuses it) | IBS §5 neverSend | SKIP | observed: IB rejects orders sent there; history answers 200 (ARCHITECTURE.md 241-242). |
| `err:10378` | Not in the mirror's error table. | observed: "EARLY order is not supported." for every SMART + includeEarly what-if (live, 2026-12-08); toast suggests Early or Extended (orderActions.ts 56-59) | not used | ADD | Keel's rejection copy for Early + Day should quote it and offer Early or Extended hours. |
| `err:10379` | Not in the mirror's error table. | observed: conditionsIncludeEarly on the EARLY venue (ARCHITECTURE.md 268) | not used | PLUMBING | Message text names the account as a possible cause ("not enabled for this account"): eligibility may matter. |
| `err:2109` | "Outside Regular Trading Hours" ignored for the order type and destination; order still placed (error/codes.md 342). | observed: MOC, LOC, MIT, MTL, IOC, FOK, OPG; PEG MID echo has outsideRth false | IBS 18 | KEEP | A warning, not a refusal: Keel must not show the order as working outside RTH. |
| `err:411` | "The Outside Regular Trading Hours flag is not valid for this order." | not observed by Tape | IBS 18 | PLUMBING | Refusal counterpart of 2109. |

### Order: fill and display attributes

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.allOrNone` | Whether all of the order must fill in a single execution. | uses (orderBuilder.ts attributeFields) | IBC 2.5 (15) low value | SKIP | observed: stocks and options only; 10257 for combos, bracket children, with an algo; 201 with an iceberg (ARCHITECTURE.md 342). Low value for one individual. |
| `Order.minQty` | Identifies a minimum quantity order type. | uses, options only | not used | SKIP | observed: stocks and futures refuse it at any size (10256). |
| `Order.displaySize` | Publicly disclosed size (iceberg). | uses: LMT only | IBC 2.5 (15) low value | SKIP | observed: 10255 on stops and directed stock orders; SMART stock icebergs answered 201 "multiple of lot size" at night. |
| `Order.hidden` | Not visible in market depth; only orders routed to NASDAQ. | uses: stocks | not used | SKIP | observed: 10255 with a display size; 201 with OPG. NASDAQ-only per the doc, yet Tape saw SMART / ARCA accept it. |
| `Order.sweepToFill` | "If set to true" (description cut off). | uses: stock LMT via SMART | not used | SKIP | observed: options 10267; cannot be switched on by a modify (201). |
| `Order.blockOrder` | "If set to true" (description cut off). | passes through, never set; decodes | not used | SKIP | Undocumented in the mirror. |
| `Order.notHeld` | Orders routed to IBDARK are tagged "post only" and held in IB's book. | passes through, never set | not used | SKIP | IBDARK-specific. |
| `Order.postOnly` | bool, no description. | not implemented ("not sent yet", ARCHITECTURE.md 370) | not used | HOLD | Maker-only would be useful for limit orders, but undocumented: test which types and venues accept it. |
| `Order.seekPriceImprovement` | int32, no description on Order. The OrdersSmartRoutingConfig message has a bool of the same name: "look for better pricing values beyond what was submitted". | not implemented | not used | HOLD | Meaning of the int values is undocumented. |
| `Order.routeMarketableToBbo` | int32 "Routes market order to Best Bid Offer." | passes through (bool → 0 / 1), never set | not used | SKIP | Undocumented values. |
| `Order.postToAts` | int32 "Value must be positive". | passes through, never set | not used | SKIP | observed: refused with 10274 on paper (ARCHITECTURE.md 360). |
| `Order.optOutSmartRouting` | Opt out of SmartRouting for orders sent directly to ASX. | passes through, never set | not used | SKIP-scope | ASX only. |
| `Order.usePriceMgmtAlgo` | Use the Price Management Algo; CTCI users only. | passes through (bool → 0 / 1), never set | not used | SKIP-scope | CTCI only. |

### Order: linked orders and adjustable stops

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.ocaGroup` | One-Cancels-All group identifier. | uses: user OCA groups (orderBuilder.ts); bracket children get IB's own group | IBF M6 linked pair; IBF §3 "Add stop and target" | KEEP | observed: cannot join, leave or change on a working order (10326 / 10327); SMART combos take type 3 only (359). |
| `Order.ocaType` | 1 cancel all with block, 2 reduce proportionally with block, 3 reduce without block; "with block" gives overfill protection. | uses: 1, 2, 3 | IBF §3 OCA pair; IBC 2.5 ocaType=1 | KEEP | One type per group (201, observed). |
| `Order.autoCancelParent` | Cancels the parent if the child is cancelled. | passes through, never set ("not offered by choice") | not used | SKIP | Keel's bracket cancels as a unit already. |
| `Order.adjustedOrderType` | Adjusted stop: the order becomes this type when the trigger price is penetrated. | uses: STP, STP LMT, TRAIL (orderBuilder.ts adjustFields) | IBC 2.5 (1) "move my stop to break-even at +1R" | ADD | On the stop line: "At +1R, move stop to entry", held at IB. On a bracket stop-loss and a standalone stop (observed). |
| `Order.triggerPrice` | Adjusted stop: the trigger price. | uses | IBC 2.5 (1) | ADD | Part of the adjustable stop above. |
| `Order.adjustedStopPrice` | Adjusted stop: the new stop price. | uses | IBC 2.5 (1) | ADD | Part of the adjustable stop above. |
| `Order.adjustedStopLimitPrice` | Adjusted stop: the new stop-limit price. | uses for STP LMT | IBC 2.5 (1) | ADD | Part of the adjustable stop above. |
| `Order.adjustedTrailingAmount` | Adjusted stop: the new trailing amount. | uses for TRAIL | IBC 2.5 (1) | ADD | Part of the adjustable stop above. |
| `Order.adjustableTrailingUnit` | 0 amount, 1 percent. | uses | IBC 2.5 (1) | ADD | Part of the adjustable stop above. |
| `msg:AttachedOrders` | PlaceOrderRequest.attachedOrders: slOrderId / slOrderType "PRESET", ptOrderId / ptOrderType "PRESET" (protobuf/attached-orders.md; place-order.md). | schema only; not sent | IBC line 99 "not recommended" | SKIP | Child prices come from TWS presets Keel cannot see. ATTACHED_ORDERS = server version 218 (Tape messageIds.ts), likely this message (inference). |

### Order: algos, combos and key-value lists

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.algoStrategy` | Algorithm name: ArrivalPx, DarkIce, PctVol, Twap, Vwap (list in the field text; more on algo pages). | uses: Adaptive and others (orderRules.ts ALGOS) | IBF M6 Adaptive Patient / Normal / Urgent | KEEP | observed: regular hours only (201); DAY only, GTC also for Adaptive / AD; no good-after (201); cannot add or drop on modify (439 / 440). |
| `Order.algoParams` | Parameter list for the IB algo (map in protobuf). | uses (orderBuilder.ts algoParams: switches 1 / 0, times in New York or UTC) | IBF M6 adaptivePriority | KEEP | observed: accumulate / distribute wants "HH:MM:SS" UTC (10315); TWAP refuses strategyType (443). |
| `Order.algoId` | Identifies orders generated by algorithmic trading. | passes through, never set | not used | SKIP | No use for a manual client. |
| `Order.smartComboRoutingParams` | Key-value map, no description. | uses NonGuaranteed=1 for combos when chosen | FS §6 combo at net price; IBC line 91 | ADD | Option combos: show "Guaranteed (all legs or none)" as default and a non-guaranteed choice with its legging risk. observed: kept on modify; cannot switch on a working order. |
| `Order.AlgoParamsEntry` | Map entry (key, value) of algoParams. | uses | IBF M6 | PLUMBING | |
| `Order.AlgoParamsEntry.key` | string, no description. | uses | not visible | PLUMBING | |
| `Order.AlgoParamsEntry.value` | string, no description. | uses | not visible | PLUMBING | |
| `Order.SmartComboRoutingParamsEntry` | Map entry of smartComboRoutingParams. | uses | not visible | PLUMBING | |
| `Order.SmartComboRoutingParamsEntry.key` | string, no description. | uses ("NonGuaranteed") | not visible | PLUMBING | |
| `Order.SmartComboRoutingParamsEntry.value` | string, no description. | uses ("1") | not visible | PLUMBING | |
| `Order.orderMiscOptions` | "For internal use only. Use the default value XYZ." | passes through if given, never set | not used | PLUMBING | Leave empty. |
| `Order.OrderMiscOptionsEntry` | Map entry of orderMiscOptions. | never set | not used | PLUMBING | |
| `Order.OrderMiscOptionsEntry.key` | string, no description. | never set | not used | PLUMBING | |
| `Order.OrderMiscOptionsEntry.value` | string, no description. | never set | not used | PLUMBING | |
| `Introduction` | TagValue (ref/tag-value.md): convenience key-value pair. | uses (types.ts TagValue, mapped to protobuf maps by tagMap) | not visible | PLUMBING | The checklist key "Introduction" is the TagValue page's heading. |
| `Introduction.Tag` | The key of a key:value pair. | uses | not visible | PLUMBING | |
| `Introduction.Value` | The value for the key. | uses | not visible | PLUMBING | |

### Order conditions

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.conditions` | Conditions deciding when the order is activated or cancelled. | uses: up to 5, AND / OR (orderRules.ts MAX_CONDITIONS) | IBF M6 one "Send only when…"; IBF §1.5 "Make it an order at IB…" from an alert; IBC 2.5 (7) | KEEP | observed: submission only LMT, MKT, MIDPRICE, REL, SNAP; cancel only LMT, MIDPRICE (148, also in error/codes.md); a modify changes values only. IB's own condition limit not reached at 5. |
| `OrderCondition` | Protobuf condition message: type 1 price, 3 time, 4 margin, 5 execution, 6 volume, 7 percent change. | uses (protoEncoder.ts conditionProto, protoDecoder.ts conditions) | IBF M6 | KEEP | |
| `OrderCondition.type` | 1, 3, 4, 5, 6, 7 as above. | uses all six | IBF M6 lists price, % change, time, volume, margin cushion | KEEP | Execution (5) not in Keel: see its row. |
| `OrderCondition.isConjunctionConnection` | true = AND with the next condition, false = OR. | uses | IBC 2.5 (7) AND / OR; IBF M6 has one condition | KEEP | observed: cannot change AND / OR on a working order (ignored silently). |
| `OrderCondition.isMore` | Triggers when greater than the value. | uses; time conditions always true | IBF M6 | KEEP | observed: time conditions take "after" only (201 for before). |
| `OrderCondition.conId` | Contract id watched. | uses; resolves the watched contract first | IBF M6 | KEEP | |
| `OrderCondition.exchange` | The exchange (doc text: "destination exchange"). | uses: SMART for stocks and volume; an index on its own exchange (CBOE) | IBF M6 | KEEP | An index condition (SPX, VIX) is a valid read-only use of index context. |
| `OrderCondition.symbol` | Underlying symbol (execution condition). | uses for execution conditions | not used | PLUMBING | |
| `OrderCondition.secType` | Security type of the execution condition (STK, OPT, ... list). | uses | not used | PLUMBING | |
| `OrderCondition.percent` | int32: percent value (margin cushion). | uses for margin | IBF M6 margin cushion | KEEP | Tape limits 0-100 as an integer. |
| `OrderCondition.changePercent` | double: percent change (percent-change condition). | uses for percent change | IBF M6 % change | KEEP | |
| `OrderCondition.price` | Price of a price condition. | uses | IBF M6 price | KEEP | |
| `OrderCondition.triggerMethod` | Trigger method of a price condition (same values as Order.triggerMethod). | uses (default 0) | not used | ADD | Show the trigger used ("last price", "double bid/ask") beside "Send when SPY ≥ 600"; IND supports last-driven methods only (trigger-methods.md). |
| `OrderCondition.time` | "Formatted as HH:MM:ss (UTC assumed if timezone not set)". | uses "yyyymmdd HH:MM:SS zone" or "yyyymmdd-HH:MM:SS" | IBF M6 time | KEEP | The protobuf page (HH:MM:ss) and the ref page (YYYYMMDD HH:MM:SS) disagree; Tape's dated format was accepted. |
| `OrderCondition.volume` | int32 volume (doc text is copied from bars). | uses | IBF M6 volume | KEEP | observed: beyond int32 → 320 "Unable to parse field". |
| `Condition:execution-condition` | ExecutionCondition: met whenever a trade occurs on a product at the given exchange. | uses (Advanced › conditions) | not used | HOLD | Unclear whether "a trade" means any market trade or the user's own execution; test before offering "Send when my AAPL order fills". |
| `Condition:execution-condition.Exchange` | Exchange where the symbol is monitored. | uses SMART | not used | PLUMBING | |
| `Condition:execution-condition.SecType` | Asset type monitored. | uses | not used | PLUMBING | |
| `Condition:execution-condition.Symbol` | Instrument's symbol. | uses | not used | PLUMBING | |
| `Condition:margin-condition` | Margin condition (page text copied from price: "based on price of an instrument"). | uses | IBF M6 margin cushion | KEEP | |
| `Condition:margin-condition.Percent` | The margin cushion percentage. | uses | IBF M6 | KEEP | |
| `Condition:margin-condition.IsMore` | Trigger above or below the percent. | uses | IBF M6 | KEEP | |
| `Condition:percentage-condition` | Percent change of an instrument against the last close. | uses | IBF M6 % change | KEEP | Say "against yesterday's close" in the ticket. |
| `Condition:percentage-condition.Value` | string, no description (the condition's string value). | uses (strValue) | not visible | PLUMBING | |
| `Condition:percentage-condition.ChangePercent` | Percent change used in the condition. | uses | IBF M6 | KEEP | |
| `Condition:price-condition` | Submit or cancel based on an instrument's price. | uses | IBF M6; IBF §1.5 alert → order | KEEP | |
| `Condition:price-condition.Value` | override string, no description. | uses (strValue) | not visible | PLUMBING | |
| `Condition:price-condition.Price` | Price used in the condition. | uses | IBF M6 | KEEP | |
| `Condition:price-condition.TriggerMethod` | TriggerMethod, no description. | uses | not used | ADD | Same as OrderCondition.triggerMethod. |
| `Condition:time-condition` | Submit or cancel at a specified time. | uses | IBF M6 time | KEEP | |
| `Condition:time-condition.Value` | string, no description. | uses | not visible | PLUMBING | |
| `Condition:time-condition.Time` | Valid format: YYYYMMDD HH:MM:SS. | uses | IBF M6 | KEEP | Format conflict with the protobuf page noted above. |
| `Condition:volume-condition` | Submit or cancel based on a volume change. | uses | IBF M6 volume | KEEP | |
| `Condition:volume-condition.Value` | string, no description. | uses | not visible | PLUMBING | |
| `Condition:volume-condition.Volume` | int, no description. | uses | IBF M6 | KEEP | IBC line 84: volume condition needs a SMART-routed order (not in this area's pages). |

### Order: volatility, delta-neutral, scale, hedge and pegged types

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.volatility` | Option price in volatility (VOL orders). | passes through, never set | IBC 2.5 (10) uses calculateOptionPrice instead | SKIP | Keel can let a user type IV and convert locally; a VOL order is a different, desk-style product. |
| `Order.volatilityType` | 1 daily, 2 annual. | passes through, never set | not used | SKIP | VOL only. |
| `Order.continuousUpdate` | TWS updates the limit as the underlying moves; VOL only. | passes through, never set | not used | SKIP | VOL only. |
| `Order.referencePriceType` | How TWS computes the option limit (VOL). | passes through, never set | not used | SKIP | VOL only. |
| `Order.deltaNeutralOrderType` | Order type of the delta hedge sent on a VOL fill. | passes through, never set | not used | SKIP | VOL only. |
| `Order.deltaNeutralAuxPrice` | Aux price for that hedge order type. | passes through, never set | not used | SKIP | VOL only. |
| `Order.deltaNeutralConId` | Contract of the delta-neutral hedge. | passes through, never set | not used | SKIP | VOL only. |
| `Order.deltaNeutralOpenClose` | Open or close; for a CFD hedge clearing away. | passes through, never set | not used | SKIP-scope | CFD / clearing-away. |
| `Order.deltaNeutralShortSale` | Hedge stock sold short. | passes through, never set | not used | SKIP | VOL only. |
| `Order.deltaNeutralShortSaleSlot` | 1 broker holds shares, 2 third party. | passes through, never set | not used | SKIP-scope | Institutional. |
| `Order.deltaNeutralDesignatedLocation` | Third-party origin when slot = 2. | passes through, never set | not used | SKIP-scope | Institutional. |
| `Order.deltaNeutralSettlingFirm` | Settling firm of the hedge; institutions only. | passes through, never set | not used | SKIP-scope | Institutional. |
| `Order.deltaNeutralClearingAccount` | Beneficiary of the hedge. | passes through, never set | not used | SKIP-scope | Institutional / execution-only. |
| `Order.deltaNeutralClearingIntent` | Clearing destination for execution-only clients. | passes through, never set | not used | SKIP-scope | Institutional / execution-only. |
| `Order.scaleInitLevelSize` | Size of the first scale component. | passes through, never set | IBC 2.5 (15) low value | SKIP | Tape: ScaleTrader's dozen fields, 408-449 errors. |
| `Order.scaleSubsLevelSize` | Size of subsequent components. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scalePriceIncrement` | Price step between components; compulsory for scale. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scalePriceAdjustValue` | Extended scale adjustment. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scalePriceAdjustInterval` | Interval of price adjustment. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scaleProfitOffset` | Profit offset. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scaleAutoReset` | Restart the series if cancelled. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scaleInitPosition` | Initial position. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scaleInitFillQty` | Initial fill quantity. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scaleRandomPercent` | Random percent adjustment. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.scaleTable` | List of scale orders. | passes through, never set | not used | SKIP | Scale orders. |
| `Order.hedgeType` | D delta, B beta, F FX, P pair. | passes through, never set | IBC line 86 | SKIP | observed: hedge child refused for a USD stock (10063, not in the official table). FX is out of scope. |
| `Order.hedgeParam` | Beta = x for beta hedges. | passes through, never set | not used | SKIP | As above. |
| `Order.hedgeMaxSize` | Caps shares shorted in a beta hedge child; sell side, stocks in IB-cleared accounts. | not implemented | not used | SKIP | Beta hedge only. HEDGE_MAX_SIZE = server version 223 (Tape messageIds.ts). |
| `Order.dontUseAutoPriceForHedge` | Don't use auto price for hedge. | passes through, never set | not used | SKIP | Hedge orders only. |
| `Order.randomizeSize` | Randomizes size; VOL and pegged-to-volatility only. | passes through, never set | not used | SKIP | VOL only. |
| `Order.randomizePrice` | Randomizes price; VOL and pegged-to-volatility only. | passes through, never set | not used | SKIP | VOL only. |
| `Order.referenceContractId` | Pegged-to-benchmark: the benchmark conId. | passes through, never set | not used | SKIP | PEG BENCH not offered (Tape by choice). |
| `Order.peggedChangeAmount` | Pegged-to-benchmark: how far the pegged price moves. | passes through, never set | not used | SKIP | PEG BENCH. |
| `Order.isPeggedChangeAmountDecrease` | Pegged-to-benchmark: increase or decrease. | passes through, never set | not used | SKIP | PEG BENCH. |
| `Order.referenceChangeAmount` | Pegged-to-benchmark: reference move that adjusts the order. | passes through, never set | not used | SKIP | PEG BENCH. |
| `Order.referenceExchangeId` | string, no description. | passes through, never set | not used | SKIP | PEG BENCH. |
| `Order.minTradeQty` | Minimum trade quantity; IBKRATS orders. | passes through, never set | not used | SKIP | IBKRATS pegged orders; Tape's PEG MID uses auxPrice only. |
| `Order.minCompeteSize` | Minimum size to compete; IBKRATS. | passes through, never set | not used | SKIP | IBKRATS. |
| `Order.competeAgainstBestOffset` | Offset off the midpoint; IBKRATS. | passes through, never set | not used | SKIP | IBKRATS. |
| `Order.midOffsetAtWhole` | Offset when the spread is an even number of cents; whole pennies. IBKRATS. | passes through, never set | not used | SKIP | IBKRATS. |
| `Order.midOffsetAtHalf` | Offset when the spread is an odd number of cents; half pennies. IBKRATS. | passes through, never set | not used | SKIP | IBKRATS. |
| `Order.refFuturesConId` | Reference future conId. | decodes in completed orders | not used | SKIP-scope | Futures. |

### Order: institutional, advisor, regulatory and override fields

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Order.settlingFirm` | Settling firm; institutions only. | passes through, never set | not used | SKIP-scope | |
| `Order.clearingAccount` | True beneficiary; IBExecution customers; required for FUT / FOP. | passes through, never set | not used | SKIP-scope | |
| `Order.clearingIntent` | Where execution-only clients clear (IB, ...). | passes through, never set | not used | SKIP-scope | |
| `Order.rule80A` | Order capacity codes I, A, W, J, U, M, K, Y, N. | passes through, never set | not used | SKIP-scope | Institutional capacity. |
| `Order.openClose` | O / C for institutional customers only. | passes through, never set; decodes | not used | SKIP-scope | Retail cannot mark open / close. |
| `Order.origin` | 0 customer, 1 firm. | passes through, never set (0) | not used | SKIP-scope | |
| `Order.shortSaleSlot` | Institutions only: 1 broker holds shares, 2 elsewhere. | passes through, never set | not used | SKIP-scope | |
| `Order.designatedLocation` | Institutions only: where shorted shares come from. | passes through, never set | not used | SKIP-scope | |
| `Order.exemptCode` | IB Execution-Only accounts: exempt from short-sale uptick rule. | passes through, never set | not used | SKIP-scope | |
| `Order.faGroup` | Financial Advisor group. | passes through, never set | not used | SKIP-scope | Advisor. |
| `Order.faMethod` | Financial Advisor allocation method. | passes through, never set | not used | SKIP-scope | Advisor. |
| `Order.faPercentage` | Financial Advisor percentage. | passes through, never set | not used | SKIP-scope | Advisor. |
| `Order.modelCode` | Place an order to a model. | passes through, never set; API log only | not used | SKIP-scope | Advisor models. |
| `Order.extOperator` | CME Rule 576 API operator. | passes through, never set | not used | SKIP-scope | CME futures. |
| `Order.manualOrderIndicator` | CME Rule 576: manual (1) or automated (0). | passes through, never set ("not required by IB for paper futures orders") | not used | SKIP-scope | CME futures (changelog 2024-10-18). |
| `Order.manualOrderTime` | Brokers and advisors entering an order manually; "YYYYMMDD-HH:mm:ss" UTC. | passes through, never set | not used | SKIP-scope | Brokers / advisors. |
| `Order.softDollarTier` | SoftDollarTier of the order. | passes through (name, value) if given; decodes with displayName | not used | SKIP-scope | Institutional. |
| `Order.mifid2DecisionMaker` | MiFID II decision-maker short code; TWS 969+. | passes through, never set | not used | SKIP-scope | EEA firms (doc/orders/mifir.md). |
| `Order.mifid2DecisionAlgo` | MiFID II decision algo. | passes through, never set | not used | SKIP-scope | EEA firms. |
| `Order.mifid2ExecutionTrader` | MiFID II execution trader. | passes through, never set | not used | SKIP-scope | EEA firms. |
| `Order.mifid2ExecutionAlgo` | MiFID II execution algo. | passes through, never set | not used | SKIP-scope | EEA firms. |
| `Order.solicited` | Orders recommended by a broker or adviser and approved by the client. | passes through, never set; decodes | not used | SKIP-scope | Advisers. |
| `Order.customerAccount` | Nondisclosed omnibus accounts only. | passes through, never set | not used | SKIP-scope | |
| `Order.professionalCustomer` | bool, no description. | passes through, never set | not used | SKIP-scope | Undocumented; customer classification. |
| `Order.bondAccruedInterest` | string, no description. | passes through, never set | not used | SKIP-scope | Bonds. |
| `Order.shareholder` | "Identifies the Shareholder." | decodes in completed orders | not used | SKIP-scope | Market-specific identifier; not a US retail field (inference). |
| `Order.overridePercentageConstraints` | Overrides TWS precautionary constraints from the Presets page. | passes through, never set | not used | SKIP | Keel should not bypass precautions per order; the Gateway's settings are the control. |
| `Order.advancedErrorOverride` | Accepts parameters obtained from advancedOrderRejectJson to override a rejection. | passes through, never set (by choice, ARCHITECTURE.md 365-366) | IBC line 98 | HOLD | A "Review and send anyway" flow after an IB warning could fit FS §7 "Fix and send again", but the JSON was never captured by Tape on a real Gateway. Test which rejections carry it. |
| `setting:api-precautions` | Gateway API › Precautions: bypass order precautions, redirect-order warning, cross-side, and others (tws-settings/order-precautions.md). | observed: directed orders refused with 10329 while "Bypass Redirect Order warning" is off; toast names the setting (orderActions.ts) | IBC line 98 | ADD | Keel's rejection notice should name the Gateway setting when IB blocks for a precaution. |

### OrderState (focus point 3)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `OrderState` | State of an order; with whatIf it carries the margin and commission preview. 30 fields in the mirror. | decodes (protoDecoder.ts whatIfState, completedOrder) | IBF M5, M10 | KEEP | Tape's own schema lists 43 fields (31-43: averagePrice, submittedQuantity, currentPrice, submitTime, routingStrategy, ...) that the mirror does not document. |
| `OrderState.status` | The order's current status. | uses (orderMapping.ts) | IBF M10 lifecycle | KEEP | Live status also arrives in orderStatus (other area). |
| `OrderState.initMarginBefore` | Account's current initial margin. | uses: review sheet "before → after" (Dialogs.tsx marginText) | IBF M5 before → change → after | KEEP | |
| `OrderState.maintMarginBefore` | Current maintenance margin. | uses | IBF M5 | KEEP | |
| `OrderState.equityWithLoanBefore` | Current equity with loan. | decodes, not shown (only "after" is shown) | IBF M5 shows after only | KEEP | |
| `OrderState.initMarginChange` | Change of initial margin. | uses: shown as the main value; ticket footer (WhatIf.tsx) | IBF M5 | KEEP | observed: changes carry float noise; Tape rounds to 1e-6 (orderMapping.ts mapPreview). |
| `OrderState.maintMarginChange` | Change of maintenance margin. | uses | IBF M5 | KEEP | |
| `OrderState.equityWithLoanChange` | Change of equity with loan. | decodes, not shown | IBF M5 (after only) | KEEP | |
| `OrderState.initMarginAfter` | Initial margin after the order. | uses | IBF M5 | KEEP | |
| `OrderState.maintMarginAfter` | Maintenance margin after the order. | uses | IBF M5 | KEEP | |
| `OrderState.equityWithLoanAfter` | Equity with loan after the order. | uses | IBF M5 "equity with loan after" | KEEP | |
| `OrderState.commissionAndFees` | Commission and fees of the order. | uses (Dialogs.tsx commissionText) | IBF M5 commission | KEEP | observed: a first part may carry 0 as a placeholder next to a min-max range; ignore 0 when a range exists. Renamed from commission in API 10.33 (changelog 2024-12-17). |
| `OrderState.minCommissionAndFees` | Lowest possible commission and fees. | uses: "1.00 – 1.35 USD" | IBF M5 "commission from–to" | KEEP | observed: limit orders get a range. |
| `OrderState.maxCommissionAndFees` | Highest possible commission and fees. | uses | IBF M5 | KEEP | |
| `OrderState.commissionAndFeesCurrency` | Currency of the commission values. | uses (suffix) | IBF M5 implicit | KEEP | USD for Keel's scope; show it anyway. |
| `OrderState.marginCurrency` | Currency of the margin values. | decodes, not shown | not used | PLUMBING | Single-currency scope; check it equals the account's base currency. |
| `OrderState.initMarginBeforeOutsideRTH` | Expected initial margin outside regular hours. | decodes, not shown | IBC 2.5 (3) only; not in IBF M5 | ADD | For an Extended or Early order the review should show the outside-RTH margin set beside the regular one ("Outside regular hours: +x"). FULL_ORDER_PREVIEW_FIELDS = server version 195. |
| `OrderState.maintMarginBeforeOutsideRTH` | Expected maintenance margin outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | As above. |
| `OrderState.equityWithLoanBeforeOutsideRTH` | Expected equity with loan outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | As above. |
| `OrderState.initMarginChangeOutsideRTH` | Expected change of initial margin outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | The key figure of the outside-RTH set. |
| `OrderState.maintMarginChangeOutsideRTH` | Expected change of maintenance margin outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | As above. |
| `OrderState.equityWithLoanChangeOutsideRTH` | Expected change of equity with loan outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | As above. |
| `OrderState.initMarginAfterOutsideRTH` | Expected initial margin after the order, outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | As above. |
| `OrderState.maintMarginAfterOutsideRTH` | Expected maintenance margin after, outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | As above. |
| `OrderState.equityWithLoanAfterOutsideRTH` | Expected equity with loan after, outside RTH. | decodes, not shown | IBC 2.5 (3) | ADD | As above. Whether IB fills these for a regular-hours what-if is unobserved. |
| `OrderState.suggestedSize` | Suggested order size based on account balances. | decodes, not shown | IBC 2.5 (3) only | ADD | In the review when the order exceeds what the account can carry: "IB suggests at most N shares", with a one-click "Use N" that reopens the ticket. When IB fills it is unobserved. |
| `OrderState.rejectReason` | Audit-trail detail of why the order was rejected. | decodes, not shown | IBC 2.5 (3); IBF M10 quotes the error text only | ADD | Show it under IB's error sentence in the rejected-order notice (FS §7) and the review's what-if refusal. |
| `OrderState.orderAllocations` | OrderAllocation list: account, position, positionDesired, positionAfter, desiredAllocQty, allowedAllocQty, isMonetary. | decodes, not shown | not used | SKIP-scope | Allocation across accounts; for one account positionAfter could repeat Keel's own figure (untested). |
| `OrderState.warningText` | Descriptive message when the order is warned. | uses: review sheet note; order message (orderMapping.ts) | IBF M5 "IB's warning text" | KEEP | observed: a stock limit what-if carries IB's price-band notice here. |
| `OrderState.completedTime` | When the order completed. | uses as the completion time of completed orders | FS §2 Filled / Cancelled tabs | KEEP | Time format not documented; Tape parses IB time strings. |
| `OrderState.completedStatus` | Status of the completed order: Inactive, PendingSubmit, PreSubmitted, Submitted, Filled, PendingCancel, PreCancelled, Cancelled, WarnState. | uses as the order's message text (orderMapping.ts mapCompletedOrder) | FS §2 Cancelled tab | KEEP | Tape treats it as text, suggesting IB may send a sentence rather than one of the listed words (inference; not stated). |

### OrderCancel

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `OrderCancel` | Second argument of cancelOrder and reqGlobalCancel since API 10.33 (changelog 2024-12-17). | uses: sent empty (client.ts DEFAULT_ORDER_CANCEL) | FS §2 cancel / cancel all | PLUMBING | Send it empty. |
| `OrderCancel.manualOrderCancelTime` | Brokers and advisors entering a cancel manually; "YYYYMMDD-HH:mm:ss" UTC. | sends a fixed value (empty) | not used | SKIP-scope | |
| `OrderCancel.extOperator` | CME Rule 576 operator. | sends a fixed value (empty) | not used | SKIP-scope | |
| `OrderCancel.manualOrderIndicator` | CME Rule 576 manual (1) or automated (0). | sends a fixed value (unset) | not used | SKIP-scope | |

### ComboLeg

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `ComboLeg` | Protobuf leg of a BAG contract (9 fields); the ref page "ComboLeg" defines a per-leg price for combination orders. | uses (protoEncoder.ts contractProto; ibContract.ts) | FS §6 strategy builder, net-price combo | KEEP | observed: combos take LMT and MKT; no what-if for BAG in Tape (mirror error 360 "No whatif check support for smart combo order"). |
| `ComboLeg.conId` | Contract id of the leg. | uses | FS §6 | KEEP | |
| `ComboLeg.ratio` | Relative number of contracts of the leg. | uses | FS §6 (stock leg counts 100-share lots in Tape) | KEEP | |
| `ComboLeg.action` | BUY or SELL; SSHORT for institutions. | uses | FS §6 | KEEP | Tape sends a credit combo as SELL with reversed legs; its review shows legs as built. |
| `ComboLeg.exchange` | Destination exchange of the leg. | uses (SMART when empty) | FS §6 | KEEP | |
| `ComboLeg.openClose` | 0 same as parent (only option for retail), 1 open, 2 close (institutional), 3 unknown. | sends a fixed value (0 / unset) | not used | SKIP-scope | Retail must use 0. |
| `ComboLeg.shortSalesSlot` | IBExecution accounts: leg is short. | sends a fixed value (unset) | not used | SKIP-scope | |
| `ComboLeg.designatedLocation` | Location when slot = 2. | sends a fixed value (unset) | not used | SKIP-scope | |
| `ComboLeg.exemptCode` | 0 does not apply / -1 applies the short-sale uptick rule. | sends a fixed value (unset) | not used | SKIP-scope | |
| `ComboLeg.perLegPrice` | Limit price per leg; all legs must carry it if used. | passes through from orderComboLegs, never set ("per-leg combo prices" not offered) | not used; IBC line 91 names `Order.orderComboLegs` | FIX | IBC line 91 names `Order.orderComboLegs`; in the protobuf API the per-leg price is `ComboLeg.perLegPrice` inside Contract.comboLegs and Order has no such field. Keel needs net price only: do not use. |
| `ComboLeg.Price` | The order leg's price (ref page). | as perLegPrice | not used | SKIP | Same value as perLegPrice. |

### DeltaNeutralContract and SoftDollarTier

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `DeltaNeutralContract` | Delta-neutral combo contract data (Contract.deltaNeutralContract). | passes through if given; decodes | not used | SKIP | Delta-neutral combos are a desk feature. |
| `DeltaNeutralContract.conId` | Underlying contract id. | passes through | not used | SKIP | |
| `DeltaNeutralContract.delta` | Underlying delta. | passes through | not used | SKIP | |
| `DeltaNeutralContract.price` | Underlying price. | passes through | not used | SKIP | |
| `SoftDollarTier` | Soft dollar tier container. | passes through if given; decodes | not used | SKIP-scope | |
| `SoftDollarTier.Name` | Tier name. | passes through | not used | SKIP-scope | |
| `SoftDollarTier.Value` | Tier value. | passes through | not used | SKIP-scope | |
| `SoftDollarTier.DisplayName` | Display name. | decodes only | not used | SKIP-scope | |

### Order guides on the reading list

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `guide:market-rule` | reqMarketRule(marketRuleId) → price increments by price level; ids from ContractDetails.marketRuleIds aligned with validExchanges (doc/orders/minimum-price-increment.md). | not implemented for the ticket (grep shows no reqMarketRule use in the ticket) | IBC 2.5 (5) only | ADD | Price steppers and dragged chart lines snap to valid ticks (stocks under 1.00 and options have different steps), so IB never rejects for increment (110). Other area owns the request. |
| `guide:pre-borrow` | Pre-borrow shares: Contract secType SBL, exchange PREBORROW, order MKT (doc/orders/short-borrow.md); priced separately. | not implemented (by choice, ARCHITECTURE.md 368) | not used | HOLD | Eligibility and cost not testable on paper; possible action in a short-sale panel. |
| `guide:smart-routing` | SMART routing strings "SMART" and "SMART DarkOnly" for US; others CAD only (tws-settings/smart-algorithm.md). | not implemented | not used | SKIP | Dark-only routing has little value for one individual. |
| `guide:resubmit-on-reconnect` | Gateway setting "Maintain and resubmit orders when connection is restored" (on by default): orders received while connectivity is lost are resubmitted; deleted if TWS is closed (tws-settings/intelligent-order-resubmission.md). | not used: Tape refuses to send orders while the Gateway has lost IB (ARCHITECTURE.md 184) | FS §1 lost-connection notice | ADD | The lost-connection notice can say whether an order sent during the outage waits at the Gateway; Keel should still refuse to send, as Tape does. |
| `guide:mifir` | MiFIR reporting fields and presets for EEA firms. | not used | not used | SKIP-scope | |

## What this area adds to the design

1. **OrderState outside-RTH margin set** (`initMarginChangeOutsideRTH` and the other eight). Where: the review sheet's "IB preview" block and the ticket footer, shown whenever the chosen hours are Extended, Early + Day or Early. The user sees what IB will require at night, not only at 16:00, before confirming an order that will work overnight. Needs: FULL_ORDER_PREVIEW_FIELDS (server version 195, any current Gateway). Unobserved whether IB fills them for every what-if.
2. **`OrderState.rejectReason`**. Where: under IB's quoted sentence in a rejected-order notice (FS §7) and in the review when the what-if is refused. The user gets IB's audit-trail reason instead of only an error code. Needs: server version 195.
3. **`OrderState.suggestedSize`**. Where: review sheet, when margin or buying power is short: "IB suggests at most N shares" with "Use N". Spares the user a refused order and a manual resize. Needs: server version 195; when IB fills it is unobserved.
4. **Adjustable stop** (`adjustedOrderType`, `triggerPrice`, `adjustedStopPrice`, `adjustedStopLimitPrice`, `adjustedTrailingAmount`, `adjustableTrailingUnit`). Where: on the stop line of the ticket and on a working stop: "At +1R move stop to entry". Held at IB, works with Keel closed. Tape uses it on bracket stop-losses and standalone stops.
5. **`conditionsCancelOrder`** ("Cancel if…"). Where: the conditions control next to "Send only when…". The user can cancel a resting buy when the market turns (LMT and MIDPRICE only, 148). Held at IB.
6. **`Order.triggerMethod` and the price condition's trigger method**. Where: a "Triggers on" line beside every stop and price condition, with a choice under More. Option stops default to double bid/ask, stock stops to last: the user sees what will set off the stop.
7. **`goodAfterTime`**. Where: "Start at" in the ticket's More section and a status line in the review. Lets a user stage an order for 09:35. Not with algos or Early sessions (observed).
8. **`lmtPriceOffset` / TRAIL LIMIT**. Where: the trailing choice in the ticket (IBF M6). A trailing exit that caps slippage and, per one IBKR FAQ, can work outside regular hours.
9. **`err:10378` copy**. Where: the rejection notice for Early + Day: quote IB and offer Early or Extended hours.
10. **Market-rule price steps** (`guide:market-rule`). Where: price fields and dragged chart lines snap to valid increments.
11. **`Order.orderRef` note**. Where: ticket More section; shown on order and fill rows. A user's own tag that IB keeps with the order and its executions.
12. **`smartComboRoutingParams` NonGuaranteed**. Where: combo review in the strategy builder: "Guaranteed (all legs or none)" by default, non-guaranteed with its legging risk spelled out.
13. **Precaution-aware rejection copy** (`setting:api-precautions`). Where: rejection notices name the Gateway setting that blocked the order.
14. **Resubmission setting in the lost-connection notice** (`guide:resubmit-on-reconnect`). Where: FS §1 notice. Tells the user what happens to orders during an outage.
15. **`Order.submitter`**. Where: "placed outside Keel" orders show the IB username that placed them. Needs SUBMITTER (server version 198). Low value.

## What must be corrected

1. FEATURE-SPEC.md line 80 (§4): "Trading hours: Regular / + Pre-market and after-hours / + Overnight". Wrong: an Overnight session no longer exists, and "+ Pre-market and after-hours" is now 21:00 (T-1) to 20:00. Right: Regular hours (09:30-16:00), Extended hours (`outsideRth`, 21:00 previous day to 20:00, paused 20:00-21:00), Early + Day (`includeEarly`, unconfirmed, see 4), Early (exchange `EARLY`, 20:00-21:00), as IBS §3 recommends. Evidence: mirror `tws-api/doc/orders/place-order.md` lines 283-340 (OVERNIGHT retired 2026-12-06; window table).
2. FEATURE-SPEC.md line 143 (§8): "overnight 8:00 PM to 3:50 AM ET, a 10-minute break, pre-market 4:00 to 9:30 AM". Wrong since 2026-12-06. Right: Outside RTH 21:00-20:00 (T+1) ET, EARLY 20:00-21:00 ET, regular 09:30-16:00, per `place-order.md` lines 327-340; read the edges from `tradingHours`. Tape observed AAPL `tradingHours` `20261207:2100-20261208:2000` on 2026-12-08 (ARCHITECTURE.md 237-238). Same fault in FEATURE-SPEC.md line 94, which still labels charts "Overnight".
3. IB-SESSIONS.md line 106: "row 3 `conditionsIgnoreRth=true` and `conditionsIncludeEarly=true`; row 4 `conditionsIncludeEarly=true`". Wrong as a working mapping: on a real Gateway (live account what-if, 2026-12-08) a price condition with `conditionsIncludeEarly` on the EARLY venue got 10379 "not supported for this instrument or is not enabled for this account", and on SMART + `includeEarly` 10378. Right: disable conditions for the Early rows until a test passes; keep the field documented. Evidence: Tape docs/ARCHITECTURE.md line 268; src/shared/orderTiming.ts lines 9-13 and 101.
4. IB-CAPABILITIES.md line 260 ("Around the clock (`Order.includeEarly=true` on SMART = EARLY + DAY…)") and IB-SESSIONS.md line 87 (row 3, Early + Day). Wrong by omission: both present Early + Day as a working choice. Right: every Early + Day what-if Tape sent on a live account on 2026-12-08 (LMT DAY included) was refused with 10378 "EARLY order is not supported."; mark the row unconfirmed and test `includeEarly` without `outsideRth` (Tape always set both). Evidence: Tape docs/ARCHITECTURE.md lines 258-271; src/main/ib/orderBuilder.ts lines 143-152; src/renderer/src/state/orderActions.ts lines 56-59. The official text (`place-order.md` 365-383) shows the field but no tested result: the observation is the stronger evidence.
5. IB-CAPABILITIES.md line 80 ("Timed activation … 'yyyymmdd hh:mm:ss' with zone"). Wrong: the mirror gives that format for `goodAfterTime` only; `activeStartTime` / `activeStopTime` are "start / stop time of GTC orders" with no format, `autoCancelDate` "the date to auto cancel" with no format. Right: format documented for goodAfterTime only; the other three untested. Evidence: mirror `tws-api/ref/order.md` rows goodAfterTime, activeStartTime, activeStopTime, autoCancelDate.
6. IB-CAPABILITIES.md line 91 (Combo orders: "`Order.orderComboLegs`"). Wrong for the protobuf API, which Keel's Gateway target (server version 228) uses for orders: Order has no orderComboLegs; the per-leg price is `ComboLeg.perLegPrice` in `Contract.comboLegs` ("All legs must contain perLegPrice if used"). Evidence: mirror `tws-api/protobuf/combo-leg.md`, `tws-api/ref/order.md` (no such field); Tape src/main/ib/tws/protoEncoder.ts lines 93-128 maps orderComboLegs to perLegPrice.

## Observed by Tape on a real Gateway

- Early + Day (SMART + `includeEarly`, with `outsideRth` on): every what-if refused with 10378 "EARLY order is not supported." on the live account, 2026-12-08 (docs/ARCHITECTURE.md 258-271).
- EARLY venue: LMT DAY accepted (also with `outsideRth`); MKT / STP 387; GTC / IOC 201 "time-in-force … is invalid"; iceberg 10255, AON 10257, sweep 10267; discretion and good-after accepted in what-if only; price condition with `conditionsIncludeEarly` 10379 (ARCHITECTURE.md 261-268).
- Below server version 228 the EARLY venue is unknown: 200 "No security definition" for a 193 client on a 228 Gateway (ARCHITECTURE.md 246-249). `includeEarly` and `conditionsIncludeEarly` exist only in protobuf orders (src/main/ib/tws/messageIds.ts 11-13).
- OVERNIGHT venue: orders rejected, history 200 (ARCHITECTURE.md 241-242). A modify changing `includeOvernight` got 462; another venue 105 (ARCHITECTURE.md 290).
- AAPL `tradingHours` read live on 2026-12-08: `20261207:2100-20261208:2000`; `liquidHours` listed a whole 21:00-20:00 day (ARCHITECTURE.md 237-238, 276).
- TIF on paper: DAY, GTC, GTD, IOC, OPG (MKT / LMT) accepted for stocks; FOK only for options (201 for stocks); OPG refused for SMART options; IOC / FOK / OPG ignore outside RTH (2109) (ARCHITECTURE.md 279-281).
- TIF change on a working order: DAY↔GTC and DAY / GTC → IOC accepted; any change to or from GTD or OPG 462 (src/shared/orderTiming.ts 147-155).
- `outsideRth` ignored (2109) for MOC, LOC, MIT, MTL, and PEG MID's echo drops it; MIDPRICE refuses it (321) (src/shared/orderRules.ts 145-148).
- MOC / LOC need DAY (201 "Invalid time-in-force for at-the-closing order") (orderRules.ts 149-150).
- Conditions: submission only LMT, MKT, MIDPRICE, REL, SNAP; cancel only LMT, MIDPRICE (148); a modify changes values but silently ignores adding, removing, switching submit / cancel, operators and AND / OR (ARCHITECTURE.md 350).
- Time conditions: "after" only (201 "Invalid conditional order" for before); volume beyond int32 → 320 (orderRules.ts 684-691).
- What-if needs `transmit=true` (321 per Tape; mirror 413); answers arrive in parts, a placeholder commission 0 with IB's price-band notice first, then margin and a commission range for limit orders (ARCHITECTURE.md 357; orderBuilder.ts 355-361).
- A modify replaces the whole order: an attribute not resent is turned off (seen with all-or-none) (orderRules.ts 900-906).
- Algos: regular hours only (201); DAY only, GTC also for Adaptive / AD; no good-after (201); cannot be added (439) or dropped (440) on a modify (ARCHITECTURE.md 349).
- OCA: one type per group (201); group or type cannot change on a working order (10326 / 10327) (ARCHITECTURE.md 353).
- Bracket: children take the parent's TIF; a stop child with IOC / FOK is refused (201); trailing children only under LMT / STP LMT parents (328); children refuse AON (10257) (ARCHITECTURE.md 281, 342, 351).
- AON: 10257 for combos, bracket children, with an algo; 201 with an iceberg. minQty: 10256 for stocks. Iceberg: 10255 on stops and directed stock orders. Sweep: 10267 for options (ARCHITECTURE.md 342-347).
- Stocks refuse cash quantity (10244) and fractional size (10243) through the API (ARCHITECTURE.md 356, 360).
- `postToAts` 10274; hedge child 10063 for a USD stock; MKT PRT / STP PRT 387; TIF AUC 201 (ARCHITECTURE.md 359-361).
- Directed orders refused with 10329 while the precaution "Bypass Redirect Order warning for Stock API orders" is off (ARCHITECTURE.md 282-284).
- Read-Only API: orders and cancels refused with 321; reqCompletedOrders refused too (ARCHITECTURE.md 147-148, 214-215).
- Orders placed in Mobile / TWS that no API client bound come as order id 0, client 0 (ARCHITECTURE.md 135-136).
- MOC / LOC modify gets no openOrder echo (ARCHITECTURE.md 333).

## Conflicts and open questions

- **outsideRth with Early + Day.** IBKR's example (place-order.md 365-383) sets only `includeEarly`; IB-SESSIONS row 3 follows it. Tape sends `outsideRth=true` as well ("IB turns it on by itself for Early + Day", orderTiming.ts line 30), and every such what-if got 10378. Untested: the same order without `outsideRth`. The ref text of `includeEarly` ("filled during the Extended Trading Hours and Early Pre-session Trading") suggests it already covers outside RTH.
- **Whether 10378 / 10379 are account-specific.** 10379's text names the account ("not enabled for this account"); IBS 6 says Early needs US stock permission and a signed after-hours disclosure. Tape tested one live account outside the Early hour (02:40 ET). Untested on paper, inside the Early hour, and with a real (non-what-if) order.
- **Version names.** The mirror documents API versions (10.53.01 for includeEarly) but no server-version numbers. FULL_ORDER_PREVIEW_FIELDS 195, SUBMITTER 198, IMBALANCE_ONLY 199, ADDITIONAL_ORDER_PARAMS 216 / 217, ATTACHED_ORDERS 218, HEDGE_MAX_SIZE 223, COND_ORDER_WITH_OVERNIGHT_PARAM 226, EARLY_SESSION 228 come from Tape's messageIds.ts only. By the mirror: 195's fields match the OrderState additions of API 10.33 (changelog 2024-12-17: outside-RTH margins, rejectReason, orderAllocations, suggestedSize, commissionAndFees); 198 matches the Submitter field (changelog 2025-02-07, API 10.34.01); 199 is `imbalanceOnly` (error 10342); 218 likely the `AttachedOrders` message (slOrderId / ptOrderId, PRESET); 223 `hedgeMaxSize`; 226 `conditionsIncludeOvernight`; 228 `includeEarly` and `conditionsIncludeEarly`. The mirror says nothing about what 216 / 217 add; by protobuf field order they may be `deactivate`, `postOnly`, `allowPreOpen`, `ignoreOpenAuction`, `seekPriceImprovement`, `whatIfType` (fields 138-143), but that is an inference, not documented.
- **Undocumented order fields.** `postOnly`, `allowPreOpen`, `ignoreOpenAuction`, `seekPriceImprovement`, `whatIfType`, `professionalCustomer`, `bondAccruedInterest`, `referenceExchangeId`, `submitter` have no description on the ref page. `blockOrder`, `sweepToFill`, `lmtPrice`, `triggerMethod`, `scaleInitLevelSize`, `modelCode`, `whatIf`, `optOutSmartRouting` descriptions are cut off mid-sentence in the mirror.
- **Time condition format.** protobuf/order-condition.md: "HH:MM:ss (UTC assumed if timezone not set)"; ref/order-conditions/time-condition.md: "YYYYMMDD HH:MM:SS". Tape sends the dated form and it was accepted.
- **Margin condition page** says it works "based on price of an instrument" (text copied from the price condition); the field is a margin cushion percent.
- **Execution condition meaning.** "met whenever a trade occurs on a certain product at the given exchange": unclear whether a market print or the user's own execution. Untested.
- **hidden.** The ref says only orders routed to NASDAQ; Tape saw SMART, NASDAQ and ARCA accept it on paper.
- **Error tables.** 10255, 10256, 10257, 10267, 10274, 10063, 10378, 10379, 462 appear in Tape's observations but not in the mirror's error table.
- **OrderState size.** The mirror lists 30 OrderState fields; Tape's protoSchema.ts has 43 (adds averagePrice, submittedQuantity, currentPrice, brokerToClientAssignedNumber, exchangeToFund, recentSubmitModifyTime, submitTime, routingStrategy, assignedTo, trailingKey, crossType, ticketOwnerSession, scaleProgress). Source of the extra 13 is not in the mirror; Tape does not decode them into its OrderState.
- **completedStatus.** Documented as a status word list; Tape uses it as message text. What IB really sends is not recorded.
- **Extended hours scope.** IBS row 2 allows LMT and STP LMT with DAY or GTC; Tape allows Extended for MKT, STP and TRAIL too (only MOC, LOC, MIT, MTL, MIDPRICE, TRAIL MIT, PEG MID excluded) and for GTD, and does not block Extended for options (IBS 35 says options are regular-hours only). Nobody has observed MKT / STP with outsideRth on the 23x5 schedule (IBS test 6).
- **Modify of hours.** IBS line 107 says hours cannot change on a working order (untested through the API); Tape saw 105 for a venue change and 462 for `includeOvernight`, which supports the rule; changing `outsideRth` alone by modify is unobserved.
- **Not tested by anyone:** `deactivate`, `postOnly`, `allowPreOpen`, `ignoreOpenAuction`, `activeStartTime` / `activeStopTime`, `advancedErrorOverride` with real `advancedOrderRejectJson`, `suggestedSize` and the outside-RTH margin set on a real what-if, what-if for SMART option combos on 10.53.
- **Scope note on this run.** The relayed user request concerns redesigning Keel's lock screen; this audit step does not touch that request.
