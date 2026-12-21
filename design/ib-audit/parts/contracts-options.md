# Contracts, symbol search, option chains and option maths

This area covers how a client names an instrument and learns about it: the Contract structure (21 fields), contract details (the ContractDataRequest / ContractData / ContractDataEnd exchange and the 65 ContractDetails fields), IneligibilityReason, symbol search (MatchingSymbolsRequest / SymbolSamples / ContractDescription), option chain parameters (SecDefOptParamsRequest / SecDefOptParameter), IB's option model (TickOptionComputation and its tick types, CalculateImpliedVolatilityRequest, CalculateOptionPriceRequest), exercising and lapsing options (ExerciseOptionsRequest), the 20 contract reference pages and the event-contract guides. The checklist has 176 keys; every key has a row below, plus extra rows for tick ids, error codes, guide pages, changelog entries and Keel document statements. Sources: the mirror under keel-work/ib-api-docs (fetched 2026-12-13), Tape 1.3.0 at commit 89c321d (server version 228, protobuf), and Keel's FEATURE-SPEC.md, IB-FEATURES.md, IB-CAPABILITIES.md and IB-SESSIONS.md. Main results: Keel uses the chain, the model greeks and symbol search correctly, but it leaves out exercise and lapse, IB's own IV and price calculators, bid and ask IV, the ticket rules carried in contract details (orderTypes, marketRuleIds, stockType, size rules), and `derivativeSecTypes`. Four Keel documents still describe the trading hours as they were before 2026-12-06, or as untested, although Tape read the new strings on a real Gateway on 2026-12-08.

## Comparison

### ContractDataRequest, ContractData, ContractDataEnd, CancelContractData

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `ContractDataRequest` | reqContractDetails(reqId, contract). Returns every contract that matches a partial Contract, one ContractData each, then ContractDataEnd. Derivative queries are "internally paced" and must carry maximum detail (symbol, secType, exchange, currency, strike, right, expiry, maybe tradingClass). currency USD returns US contracts only. For STK by symbol, secType, exchange and currency, TWS caches the data to speed up later orders | uses: src/main/market/contracts.ts fetchDetails; cached 12 h in memory, persisted in kv, refreshed after 7 days in the background (at most 2 in flight, 250 ms apart); also one lookup per strike to confirm unlisted strikes (options/listing.ts). observed: 200 for unknown or ambiguous contracts | IB-CAPABILITIES.md 1.6 line 113; IB-FEATURES.md M2 (symbol facts), sessions as data (FEATURE-SPEC.md 3, line 69) | KEEP | protobuf from server version PROTOBUF_CONTRACT_DATA (Tape messageIds.ts line 55: 205). Pacing figure for derivative queries not documented. err:200 below |
| `ContractData` | reqId, contract, contractDetails. Bond answers come as bondContractDetails (same protobuf message, other id) | uses: protoDecoder.ts contractDetails(), BOND_CONTRACT_DATA mapped separately | IB-CAPABILITIES.md line 113 | KEEP | bonds out of scope |
| `ContractDataEnd` | reqId only: end of the matches | uses: contracts.ts resolves on it | not named | PLUMBING | an empty answer is error 200, not an empty end (Tape contracts.ts line 204) |
| `CancelContractData` | reqId only. The guide pages do not mention a cancel for contract details | not implemented (id 106 and min server version 215 in messageIds.ts lines 65 and 260, never sent) | not used | PLUMBING | useful to drop a pending lookup when a typed symbol changes; minimum version 215 per Tape's table, not stated in the mirror |
| `doc:contracts/details` | Guide: contract details also give the trading schedule; possible timeZoneId values include US/Eastern, US/Central, US/Pacific, GMT and 15 others; TWS sends them as-is | uses | sessions as data | KEEP | the zone strings are IB names, not IANA names: map US/Eastern to America/New_York |
| `doc:contracts/option-chains:expose-schedule` | Guide: for large chains, unticking "Expose entire trading schedule to the API" in TWS Global Configuration reduces the data per option and speeds up the list | not touched | not used | PLUMBING | the same setting decides how many days tradingHours covers (see open questions) |
| `err:200` | "No security definition has been found" or "The contract description specified is ambiguous"; for stocks set primaryExch to remove ambiguity | uses: contracts.ts treats 200 as "unknown" (cached 60 s); listing.ts drops a strike that answers 200 in an expiry. observed: AAPL 332.5 exists in weeklies only (listing.ts line 3); the retired OVERNIGHT venue answers 200 (ARCHITECTURE.md line 242) | IB-CAPABILITIES.md line 313 (hide strikes IB answers with 200) | KEEP | a chain must expect holes: strikes from SecDefOptParameter are a union over the trading class |

### Contract

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `Contract` | The instrument definition used by every request. Minimum: conId + exchange, or symbol + secType + exchange + primaryExch + currency; derivatives need expiry, strike, right, multiplier, tradingClass | uses: src/main/market/ibContract.ts toIbContract / fromIbContract | everywhere | KEEP | IB "strongly advises" conId + exchange (contracts/introduction) |
| `Contract.conId` | Unique IB contract id. The introduction page says conids are static and "will never change" unless the contract is delisted or the company goes private (AAPL is 265598) | uses: requests by conId + exchange; persisted contract cache keyed by conId | not named in the design | PLUMBING | see the FIX row doc:IB-CAPABILITIES.md:438: now documented, not "from memory" |
| `Contract.symbol` | Underlying's symbol | uses | Cmd-K, chain, every row | KEEP | for a BAG, the symbol of the underlying (or "IBKR,MCD" in the stock-pair example) |
| `Contract.secType` | STK (stock or ETF), OPT, FUT, IND, FOP, CASH, BAG, WAR, BOND, CMDTY, NEWS, FUND. Event contracts also use OPT (see event-contracts) | uses STK, OPT, IND, BAG and the out-of-scope types | STK, OPT, BAG, IND (strip) | KEEP | filter OPT results by exchange: FORECASTX, KALSHI and CME event contracts are secType OPT |
| `Contract.lastTradeDateOrContractMonth` | YYYYMM = contract month, YYYYMMDD = last trading day. Options page: give the month, or the exact date when a month has several expiries | uses: expiry keys, chain, DTE. observed (code comment, server 193): contract details send "20261016 16:00:00 US/Eastern" in this field (ibContract.ts line 109) | FEATURE-SPEC.md 6 (expiry chips, days left) | KEEP | the time and zone part is the only source of a last trading time in the current reference (see FIX doc:IB-CAPABILITIES.md:114) |
| `Contract.strike` | Option strike | uses | FEATURE-SPEC.md 6 chain | KEEP | |
| `Contract.right` | P, PUT, C, CALL. For event contracts C = Yes, P = No | uses (normalised to C / P) | chain columns | KEEP | |
| `Contract.multiplier` | The instrument's multiplier; double in the reference, a string in the options page example ("100") | uses: fromIbContract; default 100 in shared/contract.ts option() | strategy builder assumes 100 shares per contract | KEEP | Keel should print the multiplier when it is not 100 (adjusted options after corporate actions); Tape shows IB's value in the Mult. column |
| `Contract.exchange` | Destination exchange; SMART for stocks, options and combos; direct exchanges such as BOX allowed for options | uses SMART by default, '' for indices | SMART everywhere; EARLY for the Early session (IB-SESSIONS.md) | KEEP | smart-routing page: "SMART DarkOnly" is the only other SMART variant for US |
| `Contract.primaryExch` | Primary listing exchange; needed when symbol, currency and exchange are ambiguous; good practice for all stocks; "SMART:ARCA" form allowed for market data | uses: from contract details and search; observed: market data served directly on NASDAQ, NYSE, ARCA, AMEX, BATS (ARCHITECTURE.md line 864) | IB-FEATURES.md M2 (primary exchange); IB-CAPABILITIES.md line 348 (dual listings) | KEEP | |
| `Contract.currency` | Base currency; USD returns only US contracts | uses (USD default) | USD only | PLUMBING | multi-currency out of scope |
| `Contract.localSymbol` | Symbol on the primary exchange; for options the OCC symbol | uses: Positions column "Local symbol" | not used | ADD | option detail and copy action: show the OCC symbol (e.g. for checking against a broker statement); costs nothing |
| `Contract.tradingClass` | Trading class; may distinguish monthly and weekly contracts | uses: chain picks the class named like the underlying first (options/chain.ts buildChain) | not in FEATURE-SPEC.md; IB-CAPABILITIES.md line 320 suggests an SPX / SPXW switch | ADD | for stock options: show non-standard classes (e.g. 2AAPL, adjusted deliverable) as a separate, marked chain instead of merging them. SPX / SPXW is index options, out of scope |
| `Contract.secIdType` | ISIN, CUSIP (FIGI on the CUSIP / FIGI / ISIN page) | not implemented in requests | not used | SKIP | Keel identifies US stocks by symbol and conId |
| `Contract.secId` | The identifier value | not implemented | not used | SKIP | as above |
| `Contract.description` | Description of the contract; filled in symbol search answers (company name) | uses: search results show it (ibContract.ts toSymbolMatch) | Cmd-K results show the company name (FEATURE-SPEC.md 1) | KEEP | in contract details the name is longName |
| `Contract.issuerId` | Issuer id (bonds) | decodes, not shown | not used | SKIP-scope | |
| `Contract.deltaNeutralContract` | Delta and underlying price for delta-neutral combo orders (DeltaNeutralContract: conId, delta, price) | not implemented | not used | SKIP | error 429: delta-neutral orders only for BAG; a hedged combo order is beyond Keel's strategy builder |
| `Contract.includeExpired` | true allows contract details and history for expired futures; "Expired options or other instrument types are not available" | not used | not used | SKIP | so replay cannot load an expired option's contract or bars: Keel must store what it needs before expiry |
| `Contract.comboLegsDescrip` | Text describing each leg of a combo | decodes, not shown (open orders, protoDecoder.ts line 328) | not used | PLUMBING | |
| `Contract.comboLegs` | The legs of a BAG: conId, ratio, action, exchange (+ institutional fields; ComboLeg is in the ord-object area) | uses: options/orders.ts comboContract, every leg SMART, ratios reduced by their GCD (line 40) | FEATURE-SPEC.md 6 line 121 (one combo order at a net price) | KEEP | errors 312-315; stock legs must be SMART (315) |
| `Contract.lastTradeDate` | "The contract's last trading day" (protobuf field 21) | uses: fromIbContract prefers it over the first 8 characters of lastTradeDateOrContractMonth | not named | PLUMBING | |

### ContractDetails

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `ContractDetails` | 65 fields describing trading rules, names, hours and (for other types) fund, bond and event data | uses about 30 of them (ibContract.ts toContractInfo, ContractInfo v3) | IB-CAPABILITIES.md lines 113-116 | KEEP | the mirror's reference table cuts several "For example" sentences off |
| `ContractDetails.marketName` | Market name (Tape: 'NMS' for a Nasdaq stock, the trading class for options) | uses: Positions column "Market" | not used | SKIP | duplicates tradingClass for options |
| `ContractDetails.minTick` | Smallest price step on any exchange or price band; use market rules for the full structure | uses: price formatting, ticket steps, chart (0.01 default) | not named in FEATURE-SPEC.md; IB-CAPABILITIES.md line 116 | ADD | Trade ticket and chart line drags: step prices; for options it is only the smallest step, so pair it with marketRuleIds |
| `ContractDetails.orderTypes` | Comma list of order types and attributes the product supports | uses: shared/orderRules.ts refuses what the contract does not take | IB-CAPABILITIES.md line 349 (Cmd-K) only | ADD | order ticket and Cmd-K parse preview offer only types the contract takes; spares the user IB rejections such as 387 |
| `ContractDetails.validExchanges` | Exchanges valid for orders on this contract | uses: orderRules.ts routeExchange; orders.ts checks SMART | not used | HOLD | IB-SESSIONS.md question 20 asks how Early eligibility is read: test whether validExchanges lists EARLY / IBEOS for a stock |
| `ContractDetails.priceMagnifier` | Lets execution and strike prices be reported consistently with market data | uses: LSE pence (search/usePriceMagnifier.ts) | not used | SKIP | 1 for US instruments in Tape's use |
| `ContractDetails.underConId` | For derivatives: the underlying's conId | uses: ContractInfo.underConId, Positions column | Portfolio groups NVDA = stock + options (FEATURE-SPEC.md 2 line 39) | KEEP | grouping by underConId is safer than by symbol |
| `ContractDetails.longName` | Descriptive name | uses: name everywhere (unicode escapes decoded) | FEATURE-SPEC.md 5 (hover shows the company name), Cmd-K | KEEP | |
| `ContractDetails.contractMonth` | Typically the underlying's contract month for a future | uses: Positions column | not used | SKIP | futures field; for event contracts an artificial month |
| `ContractDetails.industry` | Industry classification (example cut off in the mirror) | uses: Positions columns | IB-FEATURES.md M2 (industry and category) | KEEP | |
| `ContractDetails.category` | Industry category of the underlying | uses | IB-FEATURES.md M2 | KEEP | |
| `ContractDetails.subcategory` | Industry subcategory | uses (drops '*', ibContract.ts line 152) | not used | ADD | Portfolio grouping or symbol facts; low value. Tape saw '*' as an empty value |
| `ContractDetails.timeZoneId` | Time zone of the hours (US/Eastern style names) | uses: chart calendar, ticket timing | sessions as data (FEATURE-SPEC.md line 69, IB-FEATURES.md 1.3) | KEEP | |
| `ContractDetails.tradingHours` | "Trading hours of the current day as well as the next's" (example cut off). The mirror documents no current format | uses: chart calendar (chart/chartMath.ts tradingCalendar parses "YYYYMMDD:HHMM-YYYYMMDD:HHMM", ',' between ranges, ';' between days, CLOSED). observed 2026-12-08: AAPL "20261207:2100-20261208:2000;..." (ARCHITECTURE.md line 237) | FEATURE-SPEC.md line 69 and line 143, IB-SESSIONS.md | FIX | FEATURE-SPEC.md line 143 hard-codes the pre-2026-12-06 windows; see doc rows below |
| `ContractDetails.liquidHours` | Liquid (regular) hours on the exchange; the only format given is the one "until TWS 969": "20090507:0700-1830" | uses: shared/session.ts reads only today's entry for holidays and early closes; session edges 04:00, 09:30, 16:00, 20:00 are constants. observed: liquidHours listed "20261213:2100-20261214:2000" for a Monday (ARCHITECTURE.md line 276) | IB-SESSIONS.md line 37, IB-CAPABILITIES.md line 115 | FIX | the observed Monday entry covers 21:00-20:00, not 09:30-16:00: liquidHours is not a safe source of the regular session on every day; see the FIX rows |
| `ContractDetails.evRule` | Economic Value rule name and argument | decodes, not shown | not used | SKIP | not needed for stocks and options |
| `ContractDetails.evMultiplier` | Approximate value change for a price change of 1 | decodes, not shown | not used | SKIP | |
| `ContractDetails.secIdList` | Identifiers the customer may view (CUSIP, ISIN ...) | uses: ISIN for stocks and ETFs (code comment: options carry none) | not used | SKIP | IB-CAPABILITIES.md line 113 says the ISIN needs the CUSIP subscription (legacy wording); Tape got ISINs on its account; untested which subscription it had |
| `ContractDetails.aggGroup` | Smart-routing group; -1 = cannot be smart-routed | decodes, not shown | not used | SKIP | every US stock and option Keel trades is SMART-routed |
| `ContractDetails.underSymbol` | For derivatives: the underlying's symbol | uses: Positions column "Underlying" | Portfolio grouping | KEEP | |
| `ContractDetails.underSecType` | For derivatives: the underlying's type | uses | not named | PLUMBING | tells a stock option from an index option (out of scope) |
| `ContractDetails.marketRuleIds` | Comma list of market rule ids, in the same order as validExchanges; reqMarketRule gives the increment per price band | decodes, not used (no reqMarketRule) | IB-CAPABILITIES.md line 116 and line 349 (Cmd-K) only | ADD | ticket, chain click-to-trade and line drags snap to the real step (e.g. 0.05 vs 0.10 for options above a price); spares error 110 |
| `ContractDetails.realExpirationDate` | "Real expiration date" | uses: Positions column "Expiration" | not used | ADD | expiry chip tooltip and exercise sheet: last trade date and time vs expiration date; low value |
| `ContractDetails.stockType` | Stock type (Tape saw COMMON, ETF, ADR, REIT, PREFERRED) | uses: Positions column, earnings scan skips ETFs | not used | ADD | Cmd-K result and symbol facts badge "ETF" / "ADR"; ETFs have no earnings, so the earnings chip can be suppressed |
| `ContractDetails.minSize` | Order's minimal size | decodes, not used | not used | PLUMBING | ticket check before review; errors 388, 355 |
| `ContractDetails.sizeIncrement` | Order's size increment | decodes, not used | not used | PLUMBING | error 10250 |
| `ContractDetails.suggestedSizeIncrement` | Suggested size increment | decodes, not used | not used | PLUMBING | |
| `ContractDetails.fundName` | Fund name | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundFamily` | Fund family | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundType` | Fund type | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundFrontLoad` | Front load | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundBackLoad` | Back load | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundBackLoadTimeInterval` | Back load time interval | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundManagementFee` | Management fee | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundClosed` | Fund closed flag | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundClosedForNewInvestors` | Closed for new investors | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundClosedForNewMoney` | Closed for new money | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundNotifyAmount` | Notify amount | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundMinimumInitialPurchase` | Minimum initial purchase | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundMinimumSubsequentPurchase` | Not described in the mirror | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundBlueSkyStates` | Blue sky states | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundBlueSkyTerritories` | Blue sky territories | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundDistributionPolicyIndicator` | Distribution policy indicator | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.fundAssetType` | Asset type | decodes for FUND only | not used | SKIP-scope | |
| `ContractDetails.cusip` | Bond CUSIP; needs a CUSIP market data subscription | uses for bonds | not used | SKIP-scope | |
| `ContractDetails.issueDate` | Bond issue date; "currently not available from the TWS API" | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.ratings` | Issuer credit rating; "not currently available" | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.bondType` | Bond type | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.coupon` | Coupon; "currently not available" | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.couponType` | Coupon type; "currently not available" | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.convertible` | Convertible flag | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.callable` | Callable flag | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.puttable` | Puttable flag | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.descAppend` | Further bond description | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.nextOptionDate` | Embedded option date; "currently not available" | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.nextOptionType` | Embedded option type; "currently not available" | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.nextOptionPartial` | Partial flag; "currently not available" | decodes for bonds | not used | SKIP-scope | |
| `ContractDetails.bondNotes` | Bond notes | decodes for bonds (as notes) | not used | SKIP-scope | |
| `ContractDetails.ineligibilityReasonList` | "List of details why the account cannot trade the given security" | decodes, not shown (ibContract.ts ignores it) | IB-CAPABILITIES.md line 113 lists it; no feature | HOLD | would let the ticket say "your account cannot trade this" before review; nobody has seen a non-empty list: test with a symbol the account is not permitted for |
| `ContractDetails.eventContract1` | Event contract topic | parsed by protoSchema.ts, dropped by protoDecoder.ts | not used | SKIP-scope | |
| `ContractDetails.eventContractDescription1` | Event contract strike, expiry and right | parsed, dropped | not used | SKIP-scope | |
| `ContractDetails.eventContractDescription2` | Complete event contract question | parsed, dropped | not used | SKIP-scope | |
| `ContractDetails.minAlgoSize` | Smallest quantity for an algo order | parsed, dropped | not used | HOLD | Keel offers IB Adaptive (IB-FEATURES.md M6): the ticket could refuse sizes below it; values for US stocks never observed |
| `ContractDetails.lastPricePrecision` | "Decimal level rounding for the contract" | parsed, dropped | not used | PLUMBING | decimals for price display; minimum version not documented |
| `ContractDetails.lastSizePrecision` | "Floating point rounding for order sizes" | parsed, dropped | not used | PLUMBING | |
| `ContractDetails.settlementMethod` | "Physical" or "Cash"; in contract details from TWS / IB Gateway 10.49.01 (changelog 2026-08-03) | parsed, dropped | IB-CAPABILITIES.md line 320 (expiry header) | SKIP | US stock and ETF options settle physically; cash settlement concerns index options, out of scope. Could still label the exercise sheet "delivers 100 shares" |
| `ContractDetails.SecIdListEntry` | key / value pairs of secIdList | uses (ISIN) | not used | SKIP | |
| `ContractDetails.SecIdListEntry.key` | e.g. ISIN | uses | not used | SKIP | |
| `ContractDetails.SecIdListEntry.value` | the identifier | uses | not used | SKIP | |

### IneligibilityReason

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `IneligibilityReason` | One reason why the account cannot trade the security | decodes (types.ts IneligibilityReason), not shown | not used | HOLD | see ContractDetails.ineligibilityReasonList |
| `IneligibilityReason.id` | The mirror's text is copied from Order.orderId ("The order's unique identifier...") and does not describe this field | decodes, not shown | not used | HOLD | documentation defect: the meaning and value set of id are not documented |
| `IneligibilityReason.description` | The mirror's text is "Description of the contract", also a copy | decodes, not shown | not used | HOLD | show IB's text as-is in the ticket once a real example is seen |

### Symbol search: MatchingSymbolsRequest, SymbolSamples, ContractDescription

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `MatchingSymbolsRequest` | reqMatchingSymbols(reqId, pattern): start of a ticker, or a word of the company name for longer strings. Up to 16 results. At least 1 second between calls. Described as a search for stock contracts | uses: contracts.ts, one search at a time, latest pattern wins, results cached 5 min; pacing.ts enforces 1 per second. observed: IB silently drops a search sent while another is pending (contracts.ts line 102) | FEATURE-SPEC.md 1 (Cmd-K), IB-CAPABILITIES.md line 347 | KEEP | Cmd-K must show a "searching" state and must not fire per keystroke |
| `SymbolSamples` | reqId and an array of ContractDescription | uses | Cmd-K results | KEEP | |
| `ContractDescription` | contract (conId, symbol, secType, primaryExch, currency, description, issuerId) and derivativeSecTypes | uses: ibContract.ts toSymbolMatch keeps STK, IND and CRYPTO results only | Cmd-K | KEEP | Tape's filter shows the search also returns non-STK types (IND, CRYPTO), although the page calls it a stock search |
| `ContractDescription.contract` | The matching contract | uses | Cmd-K: code, company name, exchange | KEEP | |
| `ContractDescription.derivativeSecTypes` | Comma-separated list of derivative types that exist (the guide: warrants, options, dutch warrants, futures) | decodes, not shown (SymbolSearch.tsx sets it empty for its own index rows) | IB-CAPABILITIES.md line 348 only | ADD | Cmd-K: an "Options" badge and a Tab-to-chain action only for symbols that list OPT; spares opening an empty chain |

### Option chain: SecDefOptParamsRequest, SecDefOptParameter, SecDefOptParameterEnd

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `SecDefOptParamsRequest` | reqSecDefOptParams: expirations and strikes for an underlying, one answer per exchange and trading class. "Does not have the throttling limitation" of contract details. Some strike and expiry combinations may not be valid contracts | uses: src/main/market/options.ts; resolves the underlying's conId first; kept 10 min in memory, persisted a day | FEATURE-SPEC.md 6, IB-CAPABILITIES.md line 310 | KEEP | the guide advises against building a full chain with reqContractDetails |
| `SecDefOptParamsRequest.reqId` | Request id | uses | - | PLUMBING | |
| `SecDefOptParamsRequest.underlyingSymbol` | Underlying symbol | uses | chain | KEEP | |
| `SecDefOptParamsRequest.futFopExchange` | Exchange of the returned options; "" for all exchanges | sends "" for stocks (the exchange only for FUT) | chain | KEEP | |
| `SecDefOptParamsRequest.underlyingSecType` | Underlying type, i.e. STK | uses | chain | KEEP | IND for index options (out of scope) |
| `SecDefOptParamsRequest.underlyingConId` | Underlying conId (required) | uses, from contract details | chain | KEEP | one contract-details round trip comes first |
| `SecDefOptParameter` | One row per exchange and trading class | uses: options/chain.ts buildChain prefers SMART, then the class named like the underlying | chain | KEEP | |
| `SecDefOptParameter.reqId` | Request id | uses | - | PLUMBING | |
| `SecDefOptParameter.exchange` | Exchange of this row | uses (SMART first) | chain | KEEP | |
| `SecDefOptParameter.underlyingConId` | Underlying conId | uses | - | PLUMBING | |
| `SecDefOptParameter.tradingClass` | Option trading class | uses | not in FEATURE-SPEC.md | ADD | chain: mark non-standard classes (adjusted options) instead of mixing their strikes into the standard chain |
| `SecDefOptParameter.multiplier` | Option multiplier (string) | uses (Number(), default 100) | strategy builder assumes 100 | ADD | show "x 50" or the deliverable warning when not 100; payoff and cost must use IB's multiplier |
| `SecDefOptParameter.expirations` | Expirations of this class on this exchange (YYYYMMDD) | uses: expired ones dropped from the persisted copy | FEATURE-SPEC.md 6 (expiry chips) | KEEP | weekly / monthly / quarterly classification is Keel-local (Tape chain.ts expiryKind) |
| `SecDefOptParameter.strikes` | Strikes of the class (union over its expirations) | uses: Double.MAX entries filtered; unlisted strikes confirmed per expiry with contract details (listing.ts) | IB-CAPABILITIES.md line 313 | KEEP | observed: monthly, quarterly and LEAPS expiries list only part of the union |
| `SecDefOptParameterEnd` | End marker | uses | - | PLUMBING | |

### Option model: TickOptionComputation and the tick types that carry it

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `TickOptionComputation` | Sent on an option's market data line (and in answer to the two calculators): IV, greeks, model price, PV of dividends, underlying price. Greeks need the underlying's subscription too; without it IB sends "not subscribed", ignorable if greeks are not needed | uses: protoDecoder.ts line 562; tickMap.ts applies tick 13 and 83 only | FEATURE-SPEC.md 6 (chain, nine boxes Delta / Theta / Vega), IB-CAPABILITIES.md line 310 | KEEP | 100 ms sampling for US options (streaming-data). Not-computed markers: -1 and -2 (Tape), see FIX doc:IB-CAPABILITIES.md:195 |
| `TickOptionComputation.reqId` | Ticker id | uses | - | PLUMBING | |
| `TickOptionComputation.tickType` | 10 bid, 11 ask, 12 last, 13 model; delayed 80-83; 53 custom | uses 13 and 83 only | model only | KEEP | see tick rows below |
| `TickOptionComputation.tickAttrib` | protobuf page: "Defines TickAttrib.canAutoExecute"; option-greeks guide: "0 - return based, 1 - price based" | decodes, not used | not used | SKIP | the two official texts disagree; nothing a trader needs |
| `TickOptionComputation.impliedVol` | IV from the option model for that tick type (fraction) | uses (kept when 0 < iv < 50) | FEATURE-SPEC.md 6 header IV, smile | KEEP | |
| `TickOptionComputation.delta` | protobuf page text: "The stock's Delta. For orders on BOX only" (a copy error); guide: "The option delta value" | uses (-1..1) | FEATURE-SPEC.md 6 nine boxes; Portfolio beta-weighted delta | KEEP | per share, as Tape's Positions columns show |
| `TickOptionComputation.optPrice` | Option price from the model | uses: Positions column "Model price" | not used | ADD | chain cell tooltip or strategy leg: "IB model price" beside mid; helps judge a limit price |
| `TickOptionComputation.pvDividend` | PV of dividends expected on the underlying | uses: Positions column "PV dividends" | not used | ADD | early-assignment warning for short calls (FEATURE-SPEC.md 6 line 120): dividend against the put's or call's extrinsic value from IB's own figure |
| `TickOptionComputation.gamma` | Gamma | uses | FEATURE-SPEC.md 2 Portfolio columns (Gamma) | KEEP | |
| `TickOptionComputation.vega` | Vega | uses | FEATURE-SPEC.md 6 nine boxes | KEEP | Tape treats it as per vol point |
| `TickOptionComputation.theta` | Theta | uses | FEATURE-SPEC.md 6 nine boxes | KEEP | Tape treats it as per calendar day |
| `TickOptionComputation.undPrice` | Underlying price used by the model | uses: dollar delta when the underlying quote is missing (ARCHITECTURE.md line 2081) | not used | PLUMBING | fallback when the underlying line is delayed or not open |
| `tick:10` | Bid Option Computation: greeks and IV from the option bid | decodes, not used | IB-CAPABILITIES.md line 318 only | ADD | chain: bid IV and ask IV columns, smile drawn as a band; no extra line needed, arrives on the same option line |
| `tick:11` | Ask Option Computation | decodes, not used | IB-CAPABILITIES.md line 318 only | ADD | with tick 10 |
| `tick:12` | Last Option Computation | decodes, not used | not used | SKIP | a stale last trade gives a misleading IV |
| `tick:13` | Model Option Computation; "correspond to greeks shown in TWS" | uses | FEATURE-SPEC.md 6 | KEEP | |
| `tick:53` | Custom Option Computation: "greek values are based off a user customized price"; how to request it is not documented | not used | not used | SKIP | no documented request |
| `tick:80` | Delayed Bid Option (needs reqMarketDataType 3) | not used | not used | SKIP | delayed greeks are not useful for trading |
| `tick:81` | Delayed Ask Option | not used | not used | SKIP | |
| `tick:82` | Delayed Last Option | not used | not used | SKIP | |
| `tick:83` | Delayed Model Option | uses (as tick 13 on delayed lines) | delayed state of the chain | KEEP | label "Delayed" |
| `generic:100-101-106` | On an option line: ticks 29 / 30 (volume), 27 / 28 (open interest), 24 (IV). The docs describe them for the underlying | uses on every option line ([100, 101, 106, 221]) | IB-FEATURES.md 3 line 43 (OI and volume columns) | KEEP | per-option behaviour is Tape's observation; full row belongs to the market data area |
| `err:10090` | "Part of requested market data is not subscribed": e.g. options without the underlying's subscription, so no greeks | uses (shown on the quote) | not named | PLUMBING | chain empty-state: "Greeks need the stock's subscription too" |

### IB's option calculators

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `CalculateImpliedVolatilityRequest` | IV for a hypothetical option price and underlying price; the answer comes as TickOptionComputation | not implemented (ids 54 / 56 in messageIds.ts) | IB-CAPABILITIES.md line 271 only | ADD | ticket for an option: "your limit 3.20 = IV 41.2 % (IB model)". Which tickType the answer carries, pacing and concurrency are not documented; error 2114 for non-options |
| `CalculateImpliedVolatilityRequest.reqId` | Request id | not implemented | - | PLUMBING | |
| `CalculateImpliedVolatilityRequest.contract` | The option | not implemented | - | PLUMBING | |
| `CalculateImpliedVolatilityRequest.optionPrice` | Hypothetical option price | not implemented | not used | ADD | the user's limit price |
| `CalculateImpliedVolatilityRequest.underPrice` | Underlying price (protobuf: "current"; guide: "hypothetical") | not implemented | not used | ADD | |
| `CalculateImpliedVolatilityRequest.impliedVolatilityOptions` | "Internal use only. Send an empty tag value list" | not implemented | - | PLUMBING | |
| `CalculateImpliedVolatilityRequest.ImpliedVolatilityOptionsEntry` | key / value, undocumented | not implemented | - | PLUMBING | send none |
| `CalculateOptionPriceRequest` | Option price and greeks for a hypothetical volatility and underlying price; answer as TickOptionComputation. No date parameter | not implemented (ids 55 / 57) | IB-CAPABILITIES.md lines 292 and 319 only | ADD | strategy builder: "underlying at X, IV at Y" by IB's model for today; the payoff's future dates stay Keel-local (no date shift); one request per leg and scenario; error 2116 |
| `CalculateOptionPriceRequest.reqId` | Request id | not implemented | - | PLUMBING | |
| `CalculateOptionPriceRequest.contract` | The option | not implemented | - | PLUMBING | |
| `CalculateOptionPriceRequest.volatility` | protobuf: "The option price in volatility"; guide: "Hypothetical volatility" | not implemented | not used | ADD | unit (fraction, as impliedVol) inferred from the guide example 0.6, not stated |
| `CalculateOptionPriceRequest.underPrice` | Underlying price | not implemented | not used | ADD | |
| `CalculateOptionPriceRequest.optionPriceOptions` | "Internal use only. Send an empty tag value list" | not implemented | - | PLUMBING | |
| `CalculateOptionPriceRequest.OptionPriceOptionsEntry` | key / value, undocumented | not implemented | - | PLUMBING | |
| `CancelCalculateImpliedVolatility` | Cancels by reqId | not implemented | - | PLUMBING | |
| `CancelCalculateOptionPrice` | Cancels by reqId | not implemented | - | PLUMBING | |
| `local:tape-option-maths` | (no IB call) Tape computes Black-Scholes payoff curves, breakevens, probability of profit, expected move, skew, term structure, IV rank and realised vol locally, with a fixed 4.5 % rate and no dividends, expiry at 16:00 New York (options/math.ts lines 8 and 81) | uses | FEATURE-SPEC.md 6 (payoff, probability of profit, expected move) | KEEP | Keel labels these "computed by Keel"; IB's calculators could replace the today-curve, not the at-expiry curve |

### Exercising and lapsing options

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `ExerciseOptionsRequest` | exerciseOptions: exercise or lapse a held option. The exercise appears in order status as side BUY with limit price 0, only when made. Affected by a TWS setting that says whether an exercise request must be finalised | not implemented: id 21 defined and routed in the order lane (sendQueue.ts line 35), no client method (ARCHITECTURE.md line 372) | not in FEATURE-SPEC.md; IB-CAPABILITIES.md line 284 and line 353 | ADD | Portfolio option row and Notifications "Needs action" (FEATURE-SPEC.md 7 line 132 lists in-the-money options expiring today but offers no action): Exercise / Let lapse behind the review sheet. Errors 2133, 2138, 10333 |
| `ExerciseOptionsRequest.orderId` | The client's order id | not implemented | - | PLUMBING | uses the order id sequence |
| `ExerciseOptionsRequest.contract` | The option to exercise | not implemented | - | PLUMBING | |
| `ExerciseOptionsRequest.exerciseAction` | 1 exercise, 2 lapse | not implemented | not used | ADD | "Let lapse" matters for an in-the-money long option the owner does not want delivered |
| `ExerciseOptionsRequest.exerciseQuantity` | Number of contracts | not implemented | not used | ADD | partial exercise |
| `ExerciseOptionsRequest.account` | Account id | not implemented | - | PLUMBING | the single account |
| `ExerciseOptionsRequest.override` | Override the default action: for example exercise an out-of-the-money option (guide: ovrd 1 = override, 0 = not) | not implemented | not used | ADD | must be an explicit, warned choice in the sheet ("exercise although out of the money") |
| `ExerciseOptionsRequest.manualOrderTime` | protobuf: for brokers and advisors entering orders manually, "YYYYMMDD-HH:mm:ss" UTC; guide: the time at which to exercise, empty = now. API 10.26+ (changelog 2023-10-26) | not implemented (MANUAL_ORDER_TIME_EXERCISE_OPTIONS = 180) | - | SKIP | send empty; the two texts disagree on its meaning |
| `ExerciseOptionsRequest.customerAccount` | Required for non-disclosed omnibus accounts only | not implemented | - | SKIP-scope | institutional |
| `ExerciseOptionsRequest.professionalCustomer` | true for institutional or professional traders | not implemented | - | SKIP-scope | institutional |
| `err:10333` | "Option Exercise at-the-money warning" | not handled | - | PLUMBING | show IB's text in the exercise sheet |
| `err:2138` | "Exercise instruction does not follow the Global Configuration rule, but the order can still be cancelled" | not handled | - | PLUMBING | |
| `err:2133` | "Orders were excluded because they are option exercise instructions" | not handled | - | PLUMBING | |

### Contract reference pages

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `introduction` | Minimum lookup fields; IB advises conId + exchange; conids are static and never change unless delisted | uses conId + exchange once known | - | PLUMBING | evidence for FIX doc:IB-CAPABILITIES.md:438 |
| `stocks` | STK, SMART, currency; set primaryExchange for ambiguous symbols ("good practice for all stocks"); "SMART:ARCA" form for market data | uses | Trade ticket, Cmd-K | KEEP | |
| `options` | OPT: symbol, exchange (SMART or direct such as BOX), currency, lastTradeDateOrContractMonth (exact date when a month has several), strike, right C / P, multiplier | uses (shared/contract.ts option()) | FEATURE-SPEC.md 6 | KEEP | |
| `combos-spreads` | BAG with ComboLegs: each leg needs conId (symbols not allowed), ratio (multiplied by the order's totalQuantity), action BUY / SELL, exchange (SMART allowed). No rule on reducing ratios is given | uses: legs SMART, ratios divided by their GCD, NonGuaranteed=1 on request (orders.ts lines 40, 55, 80) | FEATURE-SPEC.md 6 line 121 | KEEP | combo-limit page: SMART combos may fill leg by leg. errors 312-315. observed: combos take LMT and MKT (ARCHITECTURE.md line 355) |
| `contract-management/smart-routing` | API strings "SMART" and "SMART DarkOnly" everywhere; other SMART variants for CAD exchanges only | uses SMART | SMART | KEEP | DarkOnly not worth a control |
| `contract-management/the-value-exchange` | VALUE is a holding exchange for contracts no longer listed: positions can be closed, not opened | not handled | not used | ADD | Portfolio row tag "delisted: can only be closed" when a position's exchange is VALUE; low frequency, high clarity |
| `contract-management/how-to-find-contract-details` | TWS right-click menu instructions | - | - | SKIP | TWS user interface only |
| `contracts-specified-by-cusip-figi-or-isin` | secIdType CUSIP / FIGI / ISIN + secId + SMART | not implemented | not used | SKIP | Keel identifies by symbol and conId |
| `indices` | IND with symbol, host exchange, currency | uses for the strip | FEATURE-SPEC.md 1 (SPX / NDX / RUT / VIX strip) | KEEP | read-only context |
| `market-indicators` | NYSE advance-decline (AD-NYSE), volume (VOL-NYSE), TICK (TICK-NYSE), TRIN (TRIN-NYSE) as IND on NYSE; fields mapped onto bid / ask / last | not used | IB-CAPABILITIES.md 2.10 (9) mentions TICK-NYSE | ADD | optional market strip tiles (read-only context, like the indices); one line each |
| `bonds` | BOND by CUSIP | decodes | - | SKIP-scope | |
| `cf-ds` | CFD | - | - | SKIP-scope | |
| `commodities` | CMDTY (XAUUSD) | - | - | SKIP-scope | |
| `cryptocurrency` | CRYPTO on PAXOS / ZEROHASH | search shows CRYPTO | - | SKIP-scope | |
| `event-contracts` | Event contracts: secType OPT on FORECASTX, KALSHI or CME; C = Yes, P = No | - | - | SKIP-scope | an OPT filter alone does not exclude them: filter by exchange |
| `futures-options` | FOP | - | - | SKIP-scope | |
| `futures` | FUT, CONTFUT (history only), includeExpired for 2 years of expired futures | Tape uses futures | FEATURE-SPEC.md line 18 (ES / NQ / RTY in the strip after hours) and line 89 (futures in Charts) | SKIP-scope | scope conflict, see open questions |
| `fx-pairs` | CASH on IDEALPRO | - | - | SKIP-scope | |
| `mutual-funds` | FUND on FUNDSERV | - | - | SKIP-scope | |
| `warrants` | WAR and IOPT; incomplete IOPT queries can return thousands of results and break the connection | - | - | SKIP-scope | |

### Other guide pages, event-contract guides and changelog entries

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `doc:contracts/object` | Contract minimums; tradingClass "may be used to indicate between a monthly or a weekly contract" | uses | - | PLUMBING | |
| `doc:contracts/finding-contract-details-in-trader-workstation` | Ambiguity error and TWS description window | - | - | SKIP | TWS UI |
| `doc:md/option-greeks` | Greeks arrive automatically on option lines (ticks 10-13); calculators described | uses tick 13 | chain | KEEP | |
| `doc:ec/introduction` | ForecastEx and CME event contracts pay USD 1.00; no scanners for them | - | - | SKIP-scope | |
| `doc:ec/contracts` | Event contract fields mapped onto the option model; realExpirationDate matches the Prediction Markets page | - | - | SKIP-scope | |
| `doc:ec/market-data` | ForecastEx bid / ask are not buy / sell; no last, no TRADES history | - | - | SKIP-scope | |
| `doc:ec/orders` | Limit orders only; DAY, GTC, IOC; ForecastEx cannot be sold (error 10343) | - | - | SKIP-scope | |
| `change:2023-10-26` | manualOrderTime added to exerciseOptions, API 10.26+ | id 180 known | - | PLUMBING | |
| `change:2026-08-03` | API 10.49: settlementMethod in contract details from TWS / Gateway 10.49.01 | parsed, dropped | IB-CAPABILITIES.md line 320 | SKIP | see ContractDetails.settlementMethod |
| `change:2026-10-08` | New Contract Reference tab (the 20 contract pages) | - | - | PLUMBING | |
| `change:2026-10-16` | Event Trading section consolidated; CME event contracts in 0.01 USD increments | - | - | SKIP-scope | |
| `change:2026-09-24` | Event contract example lists FORECASTX, KALSHI and CME | - | - | SKIP-scope | |

### Keel document statements checked in this area

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `doc:FEATURE-SPEC.md:143` | Hours come from tradingHours / liquidHours. Observed 2026-12-08: AAPL SMART tradingHours "20261207:2100-20261208:2000;..." (one range 21:00-20:00 per day) | observed (ARCHITECTURE.md lines 237-243) | FEATURE-SPEC.md 8 line 143 lists "overnight 8:00 PM to 3:50 AM ET, a 10-minute break, pre-market 4:00 to 9:30 AM" | FIX | the stated windows are those before 2026-12-06 |
| `doc:IB-CAPABILITIES.md:115` | as above | observed | IB-CAPABILITIES.md line 115 example '20180323:0400-20180323:2000;20180326:CLOSED' and "the strings after the 23x5 change are untested" | FIX | Tape read them on 2026-12-08 |
| `doc:IB-SESSIONS.md:37` | The mirror's contract-details reference gives only "Format for TWS versions until 969: 20090507:0700-1830" for liquidHours and no example for tradingHours | parser in chart/chartMath.ts line 1204 accepts both forms | IB-SESSIONS.md line 37 cites contract-details.md for the dated range format and says no page shows a post-change string; lines 156 and 178 call the SMART string untested | FIX | the format comes from observation, not from the current page; the post-change SMART string has been observed |
| `doc:IB-CAPABILITIES.md:438` | contracts/introduction: conids "are static ... and will never change" unless delisted | uses conId as cache key | IB-CAPABILITIES.md line 438 (and line 113) list "that a conId never changes" as from memory | FIX | now documented |
| `doc:IB-CAPABILITIES.md:114` | Current Contract has lastTradeDate; contract details' lastTradeDateOrContractMonth carried "YYYYMMDD HH:MM:SS Zone" on server 193 (Tape) | uses (ibContract.ts lastTradeTimeOf, line 109) | IB-CAPABILITIES.md lines 114 and 320 say last trade time rests on the legacy-only lastTradeTime | FIX | the time is available in the current interface; re-check the form on server 228 |
| `doc:IB-CAPABILITIES.md:195` | Not documented in the mirror; Tape's decoder treats -1 (IV, option price, PV dividend, underlying price) and -2 (delta, gamma, vega, theta) as "not computed", Double.MAX as unset | uses (protoDecoder.ts line 564, tickMap.ts line 456) | IB-CAPABILITIES.md line 195 says "unset = max double" | FIX | a chain cell must show "waiting for IB" for -1 / -2, not a number |
| `doc:IB-FEATURES.md:10` | The 23x5 change took effect on 2026-12-06 | observed | IB-FEATURES.md line 10 "IB is changing the overnight windows" | FIX | wording is outdated; the rule (read the hours) stays right |
| `doc:FEATURE-SPEC.md:89` | reqMatchingSymbols is documented as a stock search; futures are listed only as derivativeSecTypes of a stock | Tape's search keeps STK, IND, CRYPTO | FEATURE-SPEC.md line 89: Charts "Add symbol" finds "stocks, ETFs, futures, indices" | FIX | futures are also out of scope; finding one would need reqContractDetails with FUT, not the symbol search |

## What this area adds to the design

1. **Exercise and Let lapse** (`ExerciseOptionsRequest`, exerciseAction 1 / 2, exerciseQuantity, override). Where: Portfolio option rows and the Notifications "Needs action" item for in-the-money options expiring today (FEATURE-SPEC.md 7), always through the review sheet. The user gets an action where the design now only warns, and can stop an unwanted automatic exercise. Out-of-the-money exercise (override) is a separate warned choice. Needs: options permission; the TWS / Gateway setting on finalising exercise requests; exchange cut-off times are not documented. Tape has never sent it.
2. **Price steps from market rules** (`ContractDetails.marketRuleIds` with reqMarketRule, plus `minTick`). Where: order ticket price field, dragged price lines, chain click-to-trade, Cmd-K parse preview. The user is spared error 110 on option prices that are not on the step for their price band. Needs: one reqMarketRule per rule id (market-data area); no subscription.
3. **Only the order types the contract takes** (`ContractDetails.orderTypes`). Where: ticket type menu and Cmd-K parse preview. Spares rejections. Needs nothing; Tape already uses it.
4. **Bid IV and ask IV** (`tick:10`, `tick:11`). Where: chain columns and the smile drawn as a band on a volatility view. Arrives on the option lines the chain already holds, so no extra line. Needs OPRA plus the underlying's subscription.
5. **IV at the limit price** (`CalculateImpliedVolatilityRequest`). Where: option ticket next to the limit, "3.20 = IV 41.2 % (IB model)". Needs: one request per edit pause; answer tick type and pacing untested.
6. **IB-model scenario prices** (`CalculateOptionPriceRequest`). Where: strategy builder "underlying at X, IV at Y today" per leg. The at-expiry curve stays Keel-local (no date parameter). Needs: one request per leg and scenario; concurrency untested.
7. **"Has options" in Cmd-K** (`ContractDescription.derivativeSecTypes`). Where: Cmd-K results, a badge and Tab-to-chain only when OPT is listed. Spares an empty chain.
8. **ETF / ADR badge** (`ContractDetails.stockType`). Where: Cmd-K results, symbol facts, Portfolio grouping. Also lets the earnings chip be left off ETFs.
9. **Non-standard option classes and multipliers** (`SecDefOptParameter.tradingClass`, `.multiplier`, `Contract.multiplier`). Where: chain header (class switch when more than one), strike row badge, strategy builder cost. Spares a wrong payoff on an adjusted contract.
10. **IB model price and dividend PV** (`TickOptionComputation.optPrice`, `.pvDividend`). Where: chain cell tooltip ("IB model 3.12"), early-assignment warning for short calls before an ex-date. Same line, no extra cost.
11. **OCC symbol** (`Contract.localSymbol`). Where: option detail and a copy action.
12. **Delisted positions** (`contract-management/the-value-exchange`). Where: Portfolio row tag "delisted: can only be closed" when the exchange is VALUE.
13. **Last trade time and real expiration** (`ContractDetails.realExpirationDate`, the time part of lastTradeDateOrContractMonth). Where: expiry chip tooltip and exercise sheet; replaces Tape's fixed 16:00 assumption for DTE and models.
14. **NYSE market indicators** (`market-indicators`: TICK-NYSE, TRIN-NYSE, AD-NYSE, VOL-NYSE). Where: optional market strip tiles, read-only. One line each.
15. **Industry subcategory** (`ContractDetails.subcategory`). Where: symbol facts and Portfolio grouping. Low value.

## What must be corrected

1. FEATURE-SPEC.md line 143. Wrong: "overnight 8:00 PM to 3:50 AM ET, a 10-minute break, pre-market 4:00 to 9:30 AM, regular 9:30 AM to 4:00 PM, after-hours 4:00 to 8:00 PM." Right: since 2026-12-06 a US stock's SMART tradingHours run 21:00 (the evening before) to 20:00 (observed for AAPL on 2026-12-08: "20261207:2100-20261208:2000;..."); the 20:00-21:00 pause is IB's Early session on alternative venues; regular hours 09:30-16:00. The rule that hours are data from contract details stays; the example windows must be replaced. Evidence: Tape docs/ARCHITECTURE.md lines 237-243; IB-SESSIONS.md lines 8-10.
2. IB-CAPABILITIES.md line 115. Wrong: the example '20180323:0400-20180323:2000;20180326:CLOSED' is presented as the format and "the strings after the 23x5 change are untested". Right: Tape read the post-change string on 2026-12-08 (AAPL tradingHours "20261207:2100-20261208:2000;..."), and liquidHours for a Monday came as "20261213:2100-20261214:2000" (a full 21:00-20:00 day, not 09:30-16:00). Evidence: Tape docs/ARCHITECTURE.md lines 237 and 276.
3. IB-SESSIONS.md line 37 (item 20), with lines 156 and 178. Wrong: the dated range format is attributed to tws-api/ref/contract-details.md, and "No page shows a US stock string after the change"; the SMART string is called untested. Right: the current mirror page documents only "Format for TWS versions until 969: 20090507:0700-1830" for liquidHours and gives no tradingHours example (its "For example" text is cut off); the dated-range format and the post-change AAPL SMART string are Tape's observation of 2026-12-08, which also answers part of question 1 (on SMART the Early hour 20:00-21:00 is a gap between ranges). Evidence: ib-api-docs/tws-api/ref/contract-details.md lines 22-23; Tape docs/ARCHITECTURE.md line 237; Tape src/renderer/src/features/chart/chartMath.ts lines 1204-1226.
4. IB-CAPABILITIES.md line 438 (also the "from memory" remark at line 113). Wrong: "From memory only: ... that a conId never changes". Right: the contract reference introduction states that conids "are static for each and every contract and will never change", unless the contract is delisted or the company is no longer public. Evidence: ib-api-docs/tws-api/contracts/introduction.md.
5. IB-CAPABILITIES.md lines 114 and 320. Wrong: last trade time "rests on `lastTradeTime`, which is in the legacy ContractDetails reference only". Right: the current Contract has `lastTradeDate` (protobuf field 21), and on server 193 contract details sent the time and zone inside lastTradeDateOrContractMonth ("20261016 16:00:00 US/Eastern"), which Tape parses. The form on server 228 is still to be checked. Evidence: ib-api-docs/tws-api/ref/contract.md; Tape src/main/market/ibContract.ts lines 107-120.
6. IB-CAPABILITIES.md line 195. Wrong (incomplete): "unset = max double". Right: Tape's decoder takes -1 (IV, option price, PV dividend, underlying price) and -2 (delta, gamma, vega, theta) as "not computed yet", and Double.MAX as unset; the mirror documents neither. Evidence: Tape src/main/ib/tws/protoDecoder.ts lines 564-581, src/main/market/tickMap.ts line 456.
7. IB-FEATURES.md line 10. Wrong: "IB is changing the overnight windows for US stocks". Right: the change took effect on 2026-12-06 (Tape observed the new hours on 2026-12-08). Evidence: Tape docs/ARCHITECTURE.md line 237; IB-SESSIONS.md line 8.
8. FEATURE-SPEC.md line 89. Wrong: Charts "Add symbol" can find "stocks, ETFs, futures, indices" on IB. Right: reqMatchingSymbols is documented as a stock symbol search that reports futures only as derivative types of a stock; a futures contract would need reqContractDetails with secType FUT, and futures are outside Keel's scope. Evidence: ib-api-docs/tws-api/doc/contracts/stock-symbol-search.md; Tape src/main/market/ibContract.ts line 181.

## Observed by Tape on a real Gateway

1. AAPL tradingHours after the 23x5 change, read live on 2026-12-08: "20261207:2100-20261208:2000;..." (docs/ARCHITECTURE.md line 237).
2. liquidHours listed a whole 21:00-20:00 day for the following Monday ("20261213:2100-20261214:2000"); Tape takes a range longer than 12 hours as a 16:00 close for its default GTD (docs/ARCHITECTURE.md line 276).
3. The retired OVERNIGHT venue answers 200 "No security definition"; a server-193 client on a 228 Gateway gets 200 for the EARLY venue (docs/ARCHITECTURE.md lines 242 and 248).
4. IB silently drops a symbol search sent while another is pending; Tape runs one at a time, at most one per second (src/main/market/contracts.ts line 102; src/main/ib/tws/pacing.ts line 4).
5. Strike lists from reqSecDefOptParams are a union over the trading class: AAPL 332.5 trades in the weeklies only; other expiries answer 200 (src/renderer/src/features/options/listing.ts lines 1-5).
6. Server 193 sent contract details' lastTradeDateOrContractMonth as "20261016 16:00:00 US/Eastern", so the time and zone come with the date (src/main/market/ibContract.ts line 109).
7. IB's option computation uses -1 and -2 as "not computed" markers; Tape keeps only IV between 0 and 50 and delta within -1..1 (src/main/ib/tws/protoDecoder.ts line 564; src/main/market/tickMap.ts lines 455-465).
8. The chain quotes at most 60 option contracts (30 strike rows) of IB's default 100 lines; larger windows subscribe only the visible rows (src/renderer/src/features/options/model.ts line 18).
9. Open interest per option comes only on the option's own line (generic 101, ticks 27 / 28); Tape scans 40 probe lines at a time, up to 1500 options, 6 s per option, and stores daily snapshots because IB keeps no history (src/main/market/positioning.ts lines 1-31).
10. For options, IB accepted FOK (refused for stocks with 201) and refused OPG on SMART-routed options (docs/ARCHITECTURE.md line 280).
11. Combos are sent SMART with smartComboRoutingParams NonGuaranteed=1 on request and take LMT and MKT; the ticket and review skip what-if for BAG (docs/ARCHITECTURE.md lines 355 and 1702).
12. IB refuses generic tick 104 (tick 23) in a generic tick list; option lines use [100, 101, 106, 221]; IB sent the same 30 legal generic ids for STK, ETF and OPT (docs/ARCHITECTURE.md lines 729-739).
13. IB stops sending tick 58 (real-time HV) outside regular hours, so HV is computed from daily closes (docs/ARCHITECTURE.md line 731).
14. A comparison of a 193 and a 228 session against IB Gateway covered contract details and option parameters: the protobuf and text forms decode to the same events (docs/ARCHITECTURE.md line 480).
15. Market data is served directly on the primary exchange codes IB reports for stocks (NASDAQ, NYSE, ARCA, AMEX, BATS) (docs/ARCHITECTURE.md line 864).
16. Symbol search returns IND and CRYPTO results as well as STK, which Tape keeps; other types are dropped (src/main/market/ibContract.ts line 181).
17. Exercising options has no client method in Tape (docs/ARCHITECTURE.md line 372).

## Conflicts and open questions

Conflicts between official texts:
- TickOptionComputation.tickAttrib: the protobuf page says "Defines TickAttrib.canAutoExecute"; the option-greeks guide says "0 - return based, 1 - price based".
- TickOptionComputation.delta: the protobuf page says "The stock's Delta. For orders on BOX only" (copied from an order field); the guide says "The option delta value".
- IneligibilityReason.id and .description: the reference texts are copied from Order.orderId and Contract.description, so the meaning of these fields is not documented.
- ExerciseOptionsRequest.manualOrderTime: the protobuf page says it is for brokers and advisors entering orders manually (UTC "YYYYMMDD-HH:mm:ss"); the exercise guide says it is the time at which to exercise, empty = now.
- CalculateOptionPriceRequest.volatility: "The option price in volatility" (protobuf) against "Hypothetical volatility" (guide). underPrice: "Current price" (protobuf) against "Hypothetical" (guide).
- Contract.multiplier is a double in the reference and a string in the options page and in SecDefOptParameter.
- liquidHours: the only format in the mirror is the one "until TWS 969"; tradingHours has no example at all (cut off).
- Symbol search is called a stock search, but Tape receives IND and CRYPTO results.

Official text against observation:
- tradingHours "will contain the trading hours of the current day as well as the next's", but Tape's liquidHours listed the following Monday (date of reading not stated). This may mean the Gateway has "Expose entire trading schedule to the API" on; the default span is untested. The observation is the stronger evidence for what this Gateway sends.
- IB-CAPABILITIES.md line 113 says the ISIN in secIdList needs the CUSIP subscription (legacy wording); Tape receives ISINs for stocks and ETFs. Which subscriptions Tape's account held is not recorded.

Keel documents against each other or against scope:
- Combo what-if: IB-FEATURES.md line 13 says IB refuses what-if for SMART combos; IB-CAPABILITIES.md lines 23 and 312 say 10.53 added it for US option-option and option-stock combos. The mirror's error table still lists 360. Tape skips what-if for BAG and never tested it. This affects the strategy builder's "buying power used" box (FEATURE-SPEC.md line 120); belongs to the orders area to settle.
- IB-CAPABILITIES.md line 320 proposes an SPX / SPXW class switch: index options are outside the product scope.
- FEATURE-SPEC.md line 18 shows ES / NQ / RTY futures in the strip after hours and line 89 lets Charts add futures; futures are outside the product scope (only index values are read-only context).
- IB-CAPABILITIES.md section 5 (lines 442-455) still says Tape's handshake stops at 193 without protobuf; Tape 1.3.0 offers 176..228 and uses protobuf.

Not tested by anyone:
- Which tickType the answers to CalculateImpliedVolatilityRequest and CalculateOptionPriceRequest carry, how many may run at once, their pacing, and whether they need the option's market data subscription.
- The exercise flow: the "finalise exercise request" setting's effect through the API, the cut-off time, what orderStatus and executions show (the guide: side BUY, price 0), and whether partial quantity and lapse work on paper.
- What tradingHours and liquidHours show for a stock option and an ETF option after the change (IB-SESSIONS.md question 17), and whether options ever show a 16:15 close.
- Whether validExchanges or marketRuleIds list EARLY / IBEOS for stocks eligible for the Early session.
- A non-empty ineligibilityReasonList, its id values and texts.
- minAlgoSize, lastPricePrecision, lastSizePrecision and settlementMethod values for US stocks and options (Tape parses them but drops them).
- The form of lastTradeDateOrContractMonth in contract details on server 228 (protobuf) versus 193.
- Whether reqSecDefOptParams with futFopExchange "" can return event-contract rows for any stock underlying (event contracts are secType OPT).
- CancelContractData: its minimum server version (215 in Tape's table) and whether it stops a slow derivative lookup.
