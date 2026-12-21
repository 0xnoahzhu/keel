# Lock screen, round 6: can "a stock above one trillion, with its real candles" be built on IB Gateway?

Written 2026-12-21 by the IB researcher for round 6. Nothing here was tried on a Gateway. Nobody connected to one for this report.

Evidence tags:
- [M path:line] the local copy of IB's manual, under `keel-work/ib-api-docs/`.
- [A path:line] the project's audit and documents, under `~/GitHub/keel/` (and `keel-canvas/` for the canvas notes).
- [W url] a public IB page read on 2026-12-21.
- [U] untested or unknown.

The audit quotes what the owner's older app (Tape) saw on a real Gateway. I mark those "observed". I did not read Tape itself.

Checked by an independent verifier on 2026-12-21. Each cited source was opened at the cited lines, and the one [W] page was fetched again. Corrections are made in place. The main ones: the "C++ sample" value for the market-value unit looks like a copy slip, so IB's pages do not clearly contradict each other on the unit (Q1). The 165 notice does not always mean "cut" (Q1, Q4). Two citations were wrong (Q1, Q8). Permission points were missing (Q6, Q8). The IB campus lesson cited through IB-CAPABILITIES was not fetched again.

## Short answer

- The list can be asked for: IB's market scanner has a market-value filter. This is documented. Nobody has tried it. The unit of the value is not settled: IB's one statement of it (a manual example in dollars) is doubtful, and other hints point to millions.
- IB gives no market-value figure. The app cannot show one and cannot compute one. Ordering by market value is not known to be possible.
- The candles can be asked for: 15-minute bars of the trade date, all hours, from 9:00 PM. Bars covering the night hours were observed (AAPL, 1-hour bars, fetched afterwards; nobody watched them arrive live at night). Live updating of the bars is documented and untested.
- What appears for a stock without a live data subscription is unknown. A real Gateway must settle it.

## Q1. The list

**The request.** `reqScannerSubscription(reqId, subscription, scannerSubscriptionOptions, scannerSubscriptionFilterOptions)` [M tws-api/doc/market-scanner/subscription.md:36]. The answer is `scannerData` rows, then `scannerDataEnd` [M tws-api/doc/market-scanner/subscription.md:10]. The valid values of every field come from `reqScannerParameters`, an XML document [M tws-api/doc/market-scanner/parameters.md:10; M tws-api/doc/market-scanner/subscription.md:20-30].

**Fields and values.**

| Field | Value | Evidence |
|---|---|---|
| instrument | `STK` | Field documented [M tws-api/protobuf/scanner-subscription.md:11]. Tape sends STK (observed) [A design/ib-audit/parts/md-hist.md:173] |
| locationCode | `STK.US.MAJOR` | Field documented [M tws-api/protobuf/scanner-subscription.md:12]. Tape sends it (observed) [A design/ib-audit/parts/md-hist.md:174]. Whether it covers every NYSE and NASDAQ listing, ADRs included, and leaves OTC out: [U] |
| scanCode | must be read from the XML | "the code to sort results by" [M tws-api/protobuf/scanner-subscription.md:13]. The local manual names no scan code [A design/ib-audit/parts/md-hist.md:175]. Older IB samples name HOT_BY_VOLUME, TOP_PERC_GAIN, MOST_ACTIVE [W https://interactivebrokers.github.io/tws-api/market_scanners.html]. **No page I read names a scan code that sorts by market value, or one that is sure to return every stock** [U] |
| numberOfRows | 50 (the default and the maximum) | [M tws-api/protobuf/scanner-subscription.md:10] |
| market-value filter, way 1 | field `marketCapAbove` | "Set the minimum market cap restriction"; no unit given [M tws-api/protobuf/scanner-subscription.md:17] |
| market-value filter, way 2 | filter tag `usdMarketCapAbove` in `scannerSubscriptionFilterOptions` | [M tws-api/doc/market-scanner/understanding-market-scanners.md:16]. The tag code must also appear in the XML's FilterList [M tws-api/doc/market-scanner/subscription.md:30] |
| stocks apart from ETFs | `stockTypeFilter` (one of Common, CORP, ADR, ETF, ETN, REIT, CEF, ETMF, EFN) | [M tws-api/protobuf/scanner-subscription.md:30]. Tape sends "ALL", which is not in that list, and it is accepted (observed) [A design/ib-audit/parts/md-hist.md:354]. An IB lesson shows a tag `stkTypes` = `exc:ETF` [A design/docs/IB-CAPABILITIES.md:180]; untested [U] |
| scannerSubscriptionOptions | empty list | "Internal use only" [M tws-api/doc/market-scanner/subscription.md:52-54] |

Two limits the table must carry (added by the verifier):
- The XML lists what TWS's scanners offer, "not all available in API" [M tws-api/doc/market-scanner/parameters.md:56]. A filter found in the XML may still fail through the API [U].
- A scan code can depend on the session: TOP_OPEN_PERC_GAIN is invalid before regular hours and answers 165 [A design/docs/IB-CAPABILITIES.md:179]. Whether the code chosen here works at night and on weekends is unknown [U]. This matters because the list is refreshed whenever Keel connects.

**The unit of the market-value value: not settled.** (Corrected by the verifier: the earlier text said IB's pages contradict each other. The evidence is weaker than that.)
- The manual: `TagValue("usdMarketCapAbove", "10000")` "indicates a market cap above 10000 USD" [M tws-api/doc/market-scanner/understanding-market-scanners.md:16; M tws-api/doc/market-scanner/subscription.md:16]. Taken literally, the unit is one dollar. A filter of 10,000 dollars would be almost meaningless, so that reading is doubtful. This is reasoning, not a source.
- IB's older sample page uses `usdMarketCapAbove` = 10000 in all five languages (C#, Java, VB, C++, Python). The C++ sample also has a second line `usdMarketCapAbove` = 100000000. In the other four languages that line is `avgVolumeAbove` = 100000000. So the C++ line looks like a copy slip, not a second statement of the unit [W https://interactivebrokers.github.io/tws-api/market_scanners.html, fetched again 2026-12-21].
- An IB lesson uses a different tag, `marketCapBelow1e6`, whose name points to millions for that tag [A design/docs/IB-CAPABILITIES.md:180; the lesson itself was not fetched again]. It says nothing direct about `usdMarketCapAbove`.
- Tape's code says millions for the field `marketCapAbove` (not the tag), taken from IB's client. Tape never sends it [A design/ib-audit/parts/md-hist.md:179].
- So one trillion dollars is either `1000000` (if the unit is a million dollars) or `1000000000000` (if it is a dollar). [U] The field and the tag may even use different units [U]. The XML may say more; nobody has read it.
- The audit's row says "Unit not documented" [A design/ib-audit/parts/md-hist.md:179]. More exactly: the manual names one unit in one example; that example is implausible, and hints for other filters point to millions. Nothing settles it.

**Sorting.** The rows carry a rank [M tws-api/protobuf/scanner-data-element.md:10]. The rank follows the scan code. With a code like MOST_ACTIVE, the order is by activity, not by market value. [U] whether any code ranks by market value.

**Row limit.** 50 rows per scan code, 10 active scans [M tws-api/doc/market-scanner/understanding-market-scanners.md:14]. Tape saw a cut answer announced by the notice 165 "50 out of 435 items retrieved" (observed) [A design/ib-audit/parts/md-hist.md:349]. Fewer than 50 companies are worth a trillion (general knowledge, not from an IB source), so the limit should not bite, if the filter works [U]. The code 165 is not only the "cut" notice: IB's table calls it a "Historical market Data Service query message" [M tws-api/doc/error/codes.md:81], and an invalid scan code before regular hours also answered 165 [A design/docs/IB-CAPABILITIES.md:179]. Keel must read its text.

**Updates.** While the subscription is open "you will keep receiving periodic updates until the request is cancelled" [M tws-api/doc/market-scanner/understanding-market-scanners.md:12]. The interval is not documented [U]. Tape only ran scans once and cancelled them; the cancel answers 162 "API scanner subscription cancelled", which is not an error (observed) [A design/ib-audit/parts/md-hist.md:350].

**What a row contains.** Rank, contract, market name, two internal fields (distance, projection), a benchmark that is always empty, and a combo-legs field [M tws-api/protobuf/scanner-data-element.md:10-16]. "There are no market data fields" [M tws-api/doc/market-scanner/understanding-market-scanners.md:10]. There is no market value in a row. Tape uses only rank, conId and symbol (observed) [A design/ib-audit/parts/md-hist.md:198-200]. A company name needs `reqContractDetails` (`longName`) [M tws-api/ref/contract-details.md:16; A design/ib-audit/parts/contracts-options.md:57].

**Permissions.** A scan needs no market-data subscription. "However to use filters, market data subscriptions are generally required" [M tws-api/doc/market-scanner/understanding-market-scanners.md:10]. Whether the market-value filter is one of them is not said [U].

**What Tape observed about scanners** (all from the audit; none of it with a market-value filter):
- At most 50 rows; notice 165 when cut [A design/ib-audit/parts/md-hist.md:349].
- Cancel acknowledged with 162 [A design/ib-audit/parts/md-hist.md:350].
- About 0.55 s per scan [A design/ib-audit/parts/md-hist.md:353].
- `abovePrice` works as the minimum, although the page calls it the maximum [A design/ib-audit/parts/md-hist.md:354, 361].
- Some filter tags are refused by IB's server with 162 [A design/ib-audit/parts/md-hist.md:193].
- A 162 other than pacing or a limit, or a 321, means the scanner is refused for the connection [A design/ib-audit/parts/md-hist.md:352].
- Paper account, October 2026: an undocumented earnings scan worked [A design/ib-audit/parts/md-hist.md:208, 351].

Status: the request and its fields are documented. The market-value filter, its unit, the right scan code and the ETF exclusion are untested.

## Q2. A market-value figure, or ordering by market value

- **No figure.** Fundamentals (`reqFundamentalData`, tick 47) were removed in API 10.47 [A design/docs/IB-INTERFACES.md:254]. IB's FAQ: "Fundamental data is not available via the API" (quoted by the project; the FAQ was not fetched again). The project's list of what is gone includes market cap and shares outstanding [A design/docs/IB-CAPABILITIES.md:19, 398]. So Keel cannot compute price times shares either, unless some other IB field carries a share count; none was found [U].
- **The project forbids showing one anyway.** IB-FEATURES item 4: "No fundamentals. IB removed them from the API: no P/E, EPS, market cap, float, analyst ratings or price targets anywhere." [A design/docs/IB-FEATURES.md:13]. (The audit cites this as "line 11"; it is line 13 [A design/ib-audit/parts/md-hist.md:179].) The audit reads it as forbidding display, not filtering [same].
- **Ordering.** Not possible with a figure. Two untested ways might give an order without a figure:
  1. A scan code that ranks by market value, if the XML has one [U].
  2. Several scans with rising thresholds (above 1, 2, 3, 4 trillion), which sort stocks into bands. This is the method Tape used for earnings dates (observed for earnings, not for market value) [A design/ib-audit/parts/md-hist.md:208, 351]. It costs about 0.55 s per scan [A design/ib-audit/parts/md-hist.md:353]. Whether a band order counts as "showing market cap" is the owner's call (see Q8).
- Ordering by symbol, as the board does, needs nothing from IB.

## Q3. Share classes and depositary receipts

- Each listing is its own contract with its own conId (GOOGL and GOOG; BRK A and BRK B). A scan returns contracts [M tws-api/protobuf/scanner-data-element.md:11].
- Whether IB's market-value filter uses the whole company's value or one class's value is not documented [U]. If it uses the company's: both Alphabet classes appear (and both Berkshire classes, if Berkshire is above the line on the day). If it uses one class's: a company could drop out although it is worth more than a trillion.
- A foreign company's US-listed receipt (for example TSM on NYSE; that TSM is an ADR is general knowledge, not from an IB source) is type ADR, which the manual lists as a stock type [M tws-api/protobuf/scanner-subscription.md:30]; Tape saw `stockType` ADR in contract details (observed) [A design/ib-audit/parts/contracts-options.md:73]. `stockTypeFilter = Common` would probably drop it [U]. Whether the receipt's market value is the whole company's is not documented [U].
- What the app can use: `longName` (for example a name with "CL A" / "CL C"), `stockType` (COMMON, ADR, ETF, REIT, PREFERRED seen by Tape), the primary exchange (`Contract.primaryExch`) [M tws-api/ref/contract-details.md:16, 32; M tws-api/ref/contract.md:18; A design/ib-audit/parts/contracts-options.md:57, 73]. I found no field that links the classes of one company [U, from the fields read].
- Presentation suggestion (Keel's own work): one entry per listing, the symbol first, the name from `longName`; classes of one company next to each other with the class in the name ("Alphabet · Class A", "Alphabet · Class C"); an "ADR" mark from `stockType`. Grouping by name is Keel's heuristic and must be checked against real `longName` strings [U].

## Q4. When the list cannot be fetched

Cases: not connected yet (the lock appears at launch whenever a PIN exists [A design/docs/LOCK-SPEC.md:14]); the scanner refused (162 or 321 [A design/ib-audit/parts/md-hist.md:352]); a filter tag refused (162 [A design/ib-audit/parts/md-hist.md:193]); an empty answer from over-filtering [M tws-api/doc/market-scanner/subscription.md:60].

Proposal:
1. Keel stores the last good list on disk with the day it was fetched. The picker always offers the stored list. It refreshes on connect and once a trade date, then cancels the scan (one of the 10 scan slots is not held while locked).
2. A new answer replaces the stored list only if it looks sane: between 1 and 49 rows, and no 165 notice of any kind (165 can mean a cut answer or an invalid scan, see Q1). An answer of 0 or 50 rows most likely means a wrong unit or a refused filter; this is reasoning, untested. Keep the stored list then. A refresh at night or on a weekend may fail only because the scan code is not valid in that session [U, see Q1].
   Keeping IB data on disk for one's own trading use is allowed by IB's FAQ [M market-data/faq.md:28-30].
3. The chosen stock stays chosen even if it drops out of a new list, until the user picks another.
4. First run, never connected: no list exists. The picker shows only the current choice, or is not shown, and the chart is empty (grid and time axis). A list shipped inside the app would not come from IB and would go stale (see Q8).
5. No words about why (the lock shows no status). Settings can say it.

## Q5. The candles while locked

**Request** (documented; parameters [M tws-api/doc/md/historical-bars.md:14-66]):
`reqHistoricalData(reqId, contract = STK SMART USD by conId, endDateTime = "", durationStr = "1 D", barSizeSetting = "15 mins", whatToShow = "TRADES", useRTH = 0, formatDate = epoch, keepUpToDate = true)`. (formatDate is a bool on the manual's page; 2 = epoch comes from the protobuf page [A design/ib-audit/parts/md-hist.md:19].)
- 15 mins is a valid size [M tws-api/doc/md/historical-bars.md:383].
- With keepUpToDate, endDateTime must be empty and whatToShow must be TRADES, MIDPOINT, BID or ASK [M tws-api/doc/md/historical-bars.md:66, 253].
- "1 D" returns the last session, the running one counting as one (observed) [A design/ib-audit/parts/md-hist.md:336].
- Empty buckets come as flat bars with no volume; nothing outside the session (observed) [A design/ib-audit/parts/md-hist.md:338].

**Night sessions.** Since 2026-12-06, SMART with useRTH 0 returns a US stock's day from 9:00 PM the evening before to 8:00 PM; there is no 8:00 PM bar; the OVERNIGHT exchange answers 200 (observed with AAPL 1-hour bars) [A design/ib-audit/parts/md-hist.md:56, 343]. 15-minute bars at night were not tried [U]. The Early hour, 8:00 to 9:00 PM, has never been seen in SMART bars; nobody has asked exchange EARLY [A design/docs/HOURS-SPEC.md:79]. The trade date itself starts at 8:00 PM [A design/docs/HOURS-SPEC.md:8, 12]. So the chart's first hour (Early) will be empty, and HOURS-SPEC already allows that empty band [A design/docs/HOURS-SPEC.md:79].

**Live updating.** keepUpToDate re-sends the unfinished bar about every 4-6 s until it closes [M tws-api/doc/md/historical-bars.md:182, 249]. Untested by anyone. Unknown: whether it holds a market-data line and how it counts in pacing [A design/ib-audit/parts/md-hist.md:20, 380]. Unknown: whether it keeps updating through the night. Tape's working way (observed in use): fetch bars once, build the forming bar from the quote line, reload every 60 s [A design/ib-audit/parts/md-hist.md:20]. That is the fallback.

**Pacing.** The three documented rules (identical within 15 s; six for one contract within 2 s; 60 in 10 minutes) are stated for bars of 30 s or less [M tws-api/doc/md/market-data-limitations.md:38-48]. 15-minute bars are not under them officially; Tape applies them to all sizes by choice [A design/ib-audit/parts/md-hist.md:159-161]. History is paced apart from other requests, and over-limit requests are rejected, not delayed [M market-data/faq.md:38]. A violation arrives as 162 "pacing violation" (observed) [A design/ib-audit/parts/md-hist.md:344]. For the picker: request bars when a stock is chosen (click or Return), not while the arrow keys move through the menu.

**Filtering.** IB's history is filtered and adjusted later [M tws-api/doc/md/market-data-limitations.md:56-58]. The candles may differ slightly from the live quote. Not a problem for this picture.

**A note on the board's text.** The note `r13/notes/L6-Stock.txt` (line 3) says the candles run "from last night until now". It names no hour, so it does not conflict with IB's 9:00 PM start. (Corrected by the verifier: the earlier text implied the note said 8:00 PM.) The board draws the last 68 fifteen-minute mock bars [A docs/DECISIONS.md:163]; whether its drawing starts at 8:00 or 9:00 PM was not checked.

## Q6. Market-data permissions

What the documents say:
- Level 1 subscriptions "provide ... historical bar data" [M market-data/requirements.md:12].
- Error 2188: "Historical data requests within 15 minutes of the current time require a valid market data subscription" [M tws-api/doc/error/codes.md:414]. This suggests older bars may come without one. Older project text says no bars at all without Level 1 [A design/ib-audit/parts/md-hist.md:299, 376].
- Delayed data (type 3, "15 – 20 minutes") is documented for streaming quotes, not for bars [M tws-api/doc/md/delayed-data.md:10, 18, 24].
- Error 354 "Requested market data is not subscribed" [M tws-api/doc/error/codes.md:146]; error 162 carries history problems [A design/ib-audit/parts/md-hist.md:293].
- Added by the verifier: error 10089 "API data requires subscription": the user's subscription does not cover API use [M tws-api/doc/error/codes.md:443]. Live prices in TWS can be free "on-platform" data that the API does not get [M market-data/tws-data-vs-api-data.md:8-14]. So a user who sees live prices in TWS may still get no live bars in Keel.

What Tape observed (quotes only, never bars without permission): SPX answered 354, then delayed type 3 and 10167; AAPL on SMART came delayed (10168) while NASDAQ's own line was live [A design/docs/IB-INTERFACES.md:154]. A competing session (10197) stops data without ending the lines [same].

So for bars without a subscription, any of these is possible: bars ending 15 minutes before now; error 2188 with no bars; error 162, 354 or 10089; nothing [U].

What follows for the lock screen (proposal):
- Draw whatever bars arrive. If they end 15 minutes early, the gap before the "now" mark shows it without words.
- If nothing arrives, show the empty chart.
- Never write "Delayed" or "No permission" on the lock. This conflicts with the project's labelling rule (Q8).
- The picker could mark or leave out stocks that gave no bars. That mark is itself a kind of status; the owner decides.

## Q7. Closed market and lost connection

What data exists:
- **Weekend.** Closed from Friday 8:00 PM to Sunday 6:00 PM [A design/docs/HOURS-SPEC.md:17]. "1 D" should return the last session, that is Friday's trade date (from observation 4 [A design/ib-audit/parts/md-hist.md:336]); no updates come [U for the weekend case].
- **Holiday.** As the weekend; the holiday shows in `tradingHours` [A design/docs/HOURS-SPEC.md:21].
- **Sunday 6:00 to 9:00 PM.** Monday's Early session is open, but SMART has shown no Early bars [A design/docs/HOURS-SPEC.md:79]. Whether "1 D" then returns Friday or an empty Monday: [U].
- **Lost connection.** Nothing new arrives. After 1101 every data request must be sent again; after 1102 they are kept [A design/ib-audit/parts/acct-system.md:23, 48-49]. A socket that connects during an outage hears 2110, not 1100 [A design/ib-audit/parts/acct-system.md:51]. A hung Gateway keeps its socket open [A design/docs/IB-INTERFACES.md:146]. So the app cannot always know the data stopped.

Proposals within the owner's decisions (no status text, time only on the axis):
- **Weekend or holiday.** Show the last trade date's candles over its 8 PM to 8 PM axis. The time tag on the axis still shows the clock, pinned at the right end, because now lies after the chart. The day separator may carry the trade date it starts, as HOURS-SPEC does for charts [A design/docs/HOURS-SPEC.md:79]; whether that counts as status is the owner's call.
- **Lost connection during a session.** Keep the candles received; the "now" mark keeps moving with the clock; the growing gap is the only sign. Fill the gap after reconnecting.
- **Launch while not yet connected.** Draw the day's bars kept on disk, if any; otherwise the empty chart, which is round 2's Empty chart that the owner liked best [A docs/DECISIONS.md:134].

## Q8. Conflicts (stated, not resolved)

1. **Prices on the lock.** LOCK-SPEC: "No status information. No connection state, account, PAPER / LIVE, prices, P&L ..." [A design/docs/LOCK-SPEC.md:6]. Real candles are prices, and the board's note says the tag on the right axis is the latest price (`r13/notes/L6-Stock.txt`, line 5). The owner's own words of #63 named three status items [A docs/DECISIONS.md:121]; "prices" is the specification's wording. The owner now asks for real candles (message 3), which is newer.
2. **Market state.** The assistant's reading 15: a dial of the trading sessions counts as status information [A docs/DECISIONS.md:131, 295]. (Corrected by the verifier: line 269 was cited; the reading is at line 295.) A live chart shows whether the market moves, is closed, or the link stopped.
3. **Labelling the data.** IB-FEATURES: every number comes from IB or Keel "and the UI says which wherever a user might wonder" [A design/docs/IB-FEATURES.md:7]; delayed data is labelled "Delayed 15–20 min" [A design/docs/IB-INTERFACES.md:84]. On the lock nothing may be said.
4. **Market cap.** "no ... market cap ... anywhere" [A design/docs/IB-FEATURES.md:13]. The board's menu heading reads "Market cap above $1 trillion" (a threshold, not a figure). An order by band (Q2) would reveal market-value information without a figure. Separately, PARTS-BRIEFS lists "market cap" among a symbol's facts [A design/docs/PARTS-BRIEFS.md:196], which already conflicts with that line.
5. **IB only.** Every feature must be buildable on IB Gateway plus Keel's own work (CLAUDE.md rule 3). The list rests on an untested filter with an unclear unit. A list shipped with the app (for the first run) would not come from IB.
6. **Trading hours.** The trade date starts at 8:00 PM [A design/docs/HOURS-SPEC.md:8]; IB's SMART bars start at 9:00 PM [A design/ib-audit/parts/md-hist.md:56]. The first hour of the lock chart will be empty.
7. **Locked at launch.** The lock appears at launch whenever a PIN exists [A design/docs/LOCK-SPEC.md:14], usually before the Gateway answers. Real candles then depend on Keel's disk cache. Reset clears cached market data [A design/docs/LOCK-SPEC.md:13], so after a reset the first lock is empty.
8. **Stocks only.** The owner wrote "stocks"; rule 2 allows ETFs too. Leaving ETFs out of this list follows the owner's word. ADRs are stocks of foreign companies traded in dollars; that seems within rule 2, but nobody has asked.
9. **Showing IB data to others** (added by the verifier; an open question, not an established conflict). IB's FAQ says that "displaying it electronically to them", meaning to other people, is prohibited, credited or not [M market-data/faq.md:34]. The board's note expects others to see the lock screen ("others see the lock screen", `r13/notes/L6-Stock.txt`, line 13). The lock is on the subscriber's own Mac, so this is probably ordinary own use. Nobody has asked IB [U].

No conflict found with: two-digit hours, the centred colon, Touch ID or 6-character PIN, straight into the app, the app's mark. IB stays connected while locked [A design/docs/LOCK-SPEC.md:14], which supports live candles.

## The note the owner sees (`r13/notes/L6-Stock.side.txt`): statements about IB checked

1. "IB's scanner can filter by market value, so 'all above 1 trillion' can be had automatically, and whoever crosses the line comes in too." Partly supported. The filter is documented. Not supported: that "all" come out. That needs a scan code that returns every stock (none known), possibly market-data subscriptions for the filter, and the right stock-type setting so that ADRs stay and ETFs go. "newly crosses the line comes in too" needs the scan to be re-run or kept open (updates are documented, the interval is not).
2. "The documentation does not say the unit of the figure either." Not exact. The manual's example says 10000 means "10000 USD" [M tws-api/doc/market-scanner/understanding-market-scanners.md:16]. That example is implausible, an IB lesson's different tag `marketCapBelow1e6` points to millions, and Tape's code says millions for the field `marketCapAbove`. (The C++ sample's 100000000 looks like a copy slip, see Q1.) Correct wording: one example says dollars, other hints say millions; the unit is not settled.
3. "IB's interface gives no market value figure" Supported [A design/docs/IB-INTERFACES.md:254]. "nor can they be sorted by market value" Not established: a scan code that ranks by market value may exist [U], and bands from several scans are possible [U]. Correct wording: no figure to sort by; whether an order is possible is unknown.
4. "the candles go on updating" Stated as a fact; it is documented and untested. Unknown whether the live-updating request holds a data line or works at night. The latest 15 minutes need a live subscription (2188). Tape's way (reload every 60 s, observed in use) is the fallback.
5. "What can be shown without market data permission for this stock has to be tried on a real Gateway." Supported. Could add: the documents hint that bars older than 15 minutes may still come.
6. "the software is still running and still connected to the Gateway while it is locked" Supported by the owner's lock behaviour [A design/docs/LOCK-SPEC.md:14]; not an IB claim.

## What only a real Gateway can settle

1. `reqScannerParameters`: does the XML list `usdMarketCapAbove` (and `marketCapAbove1e6`, `stkTypes`)? Does it state a unit? Which scan codes exist, and does one rank by market value or return every stock?
2. One scan: STK, STK.US.MAJOR, a chosen scan code, `usdMarketCapAbove` = 1000000, then = 1000000000000. Which gives about ten rows? Is a market-data subscription needed for the filter? Any 162?
3. Do GOOG and GOOGL both appear? BRK A and B? TSM? Any ETF? With `stockTypeFilter` Common, ALL, and with `stkTypes exc:ETF`.
4. With the scan left open: how often do updates come?
5. `reqHistoricalData` 15 mins, 1 D, TRADES, useRTH 0, keepUpToDate true on SMART: do bars start at 9:00 PM; do updates come every 4-6 s in each session, at night too; does it use a market-data line; how does it count in pacing?
6. The same for a stock without a live subscription: bars ending 15 minutes ago, 2188, 162, 354, or nothing?
7. On Saturday, on a holiday, and on Sunday 6:00 to 9:00 PM: what does "1 D" return? Does the chosen scan code answer at night and on weekends, or 165?
8. After 1101, 1102, 2110 and 10197: what happens to a keepUpToDate request; must it be sent again?
