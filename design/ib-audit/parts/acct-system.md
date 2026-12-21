# Account, portfolio, connection, errors and Gateway settings

This part covers what IB Gateway gives about the account (account summary with its 29 tags, the streaming account values with the 116 keys listed on tws-api/doc/accounts/updates.md, portfolio rows, positions, account and position P&L), the multi-account and model variants, family codes and user info, the API session (start, managed accounts, server time, error messages), the Gateway configuration messages added at server versions 219 (CONFIG) and 221 (UPDATE_CONFIG), display groups, financial-advisor and verification messages, and the connectivity, settings, limitation and error guides. The checklist has 204 keys (63 messages, 2 structures, 139 fields); this file adds rows for account value keys, summary ledger tags, error and notice codes, configuration sub-fields and connection facts. Server version numbers are not in the official mirror: they come from Tape's src/main/ib/tws/messageIds.ts. "Keel design" refers to FEATURE-SPEC.md (FS) and IB-FEATURES.md (IBF); IB-CAPABILITIES.md (CAP) holds research notes and ideas, not the approved design.

## Comparison

### Starting the API session

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `StartApiRequest` | Sent after the version handshake with clientId and optionalCapabilities ("Additional behavior triggers when connecting the API"; values not documented). The handshake returns the accounts, the next valid order id and the connection time; calls before nextValidId may be dropped. | uses: tws/encoder.ts startApi, protoEncoder.ts line 336; sends optionalCapabilities empty. observed: handshake answer carries the time as "20261004 11:59:03 China Standard Time" (gateway-193.json) | not used by name (implied by every feature) | PLUMBING | Protobuf from server 213 (REST_MESSAGES_3, Tape). Doc: establishing-an-api-connection.md. Up to 32 clients per Gateway (architecture.md, connectivity-behavior.md). |
| `ManagedAccountsRequest` | Asks for the comma-separated list of accounts the login can use. The list is also sent unasked on connection. | uses: connection.ts asks again 2 s after nextValidId when the list has not come (ACCOUNTS_WAIT_MS). | FS §1 and §8: PAPER / LIVE and the account always visible | KEEP | Protobuf from server 207 (Tape). |
| `ManagedAccounts` | accountsList: comma-separated account ids. | uses: connection.ts (session, paper detection by prefix D in connectionModel.ts line 32); top bar badge; Settings › Connection lists the accounts. observed: IB Gateway's Live / Paper switch on one port shows up as a different list (ARCHITECTURE 110-117) | FS §8 PAPER / LIVE badge; CAP 2.12 | KEEP | Paper prefix D is not documented in the mirror. Notice 2149 when the number of accounts changes. With several accounts orders need Order.account (435). |
| `CurrentTimeRequest` | Asks for Gateway's clock. | uses: connection.ts heartbeat every 30 s, 10 s to answer, socket closed after two missed beats | not used (the lost-connection notice needs some health signal) | PLUMBING | Detects a hung Gateway whose socket stays open (ARCHITECTURE 85-90). |
| `CurrentTime` | currentTime: 10-digit epoch seconds. | uses: connection.ts onCurrentTime (latency). observed: 1791086344 on the paper Gateway (gateway-193.json) | not used | PLUMBING | Latency can be shown in Settings › Connection (Tape does). |
| `CurrentTimeInMillisRequest` | Asks for Gateway's clock in milliseconds. | not implemented (only the id REQ_CURRENT_TIME_IN_MILLIS 105 in messageIds.ts) | not used (CAP 2.12 NEW (7) idea) | ADD | Settings › Connection: "Mac clock is 2.4 s ahead of IB Gateway". Needs TWS API 10.34.01 (changelog 2025/2/7), server 197 (Tape). |
| `CurrentTimeInMillis` | currentTimeInMillis: 13-digit epoch milliseconds. | not implemented | not used | ADD | Same row as the request: a clock-offset line, and IB-time stamps on "Frozen since" notices. |
| `conn:handshake-ready` | nextValidId is "commonly used to indicate that the connection is completed"; earlier calls may be dropped. | uses: requests made before nextValidId are held and flushed after it (ARCHITECTURE 486-488) | not used | PLUMBING | Doc: connectivity/establishing-an-api-connection.md. |
| `conn:client-id` | Each socket names a client id; up to 32 clients per Gateway; a second socket with an id in use gets 326 and is closed. | uses: Settings › Connection, client id under Advanced; 326 shows the field at once (ConnectionSection.tsx line 24) | not used (CAP 3 "Keel uses one fixed id") | ADD | Settings › Connection: show the client id and say in plain words when another app holds it. Order rules for client 0 belong to the order area. |
| `conn:one-session-per-username` | Only one trading application may be logged in with a username at a time; extra usernames can be created. A Gateway whose username also logs in to Client Portal cannot reconnect by itself after the next disconnection (such as the server reset); a paper session sharing a live user's data gets none while that user is in Client Portal. Market data subscriptions are per live username. | not implemented as advice; 10197 handled (quotes.ts line 109) | not used | ADD | Lost-connection notice and Settings › Connection: "Logging in to Client Portal with this username stops IB Gateway from reconnecting on its own after tonight's reset." Doc: logging-into-multiple-applications.md. |
| `conn:daily-restart` | TWS and IB Gateway are designed to restart daily; auto restart (974+) lets them run Sunday to Sunday; credentials are needed again after the Saturday-night server reset (download-tws.md). Another page: the weekly cycle starts every Monday (daily-weekly-reauthentication.md). The restart time is a Gateway setting (LockAndExitConfig). | not implemented: a restart looks like any drop; 10 retries 5 s apart (ARCHITECTURE 74-76) | FS §1 line 26: the nightly restart is logged quietly; IBF §3 "nightly Gateway restart at 11:45 PM" | FIX | IBF line 41 hard-codes 11:45 PM; read autoLogoffTime / Period / Type instead. The two official pages disagree on when weekly re-login is due. |
| `conn:two-factor` | 2FA is required for all users; supported for API logins: IB Key, Handy Key, SMS, DSC+; not supported: security code card, temporary code card, online code card. Login happens only in the Gateway window; headless sessions are not supported. | not implemented (Tape never logs in) | not used | ADD | Settings › Connection help text when Gateway asks for the weekly login: "Approve the login in IB Key on your phone". Doc: notes-limitations/supported-two-factor-authentication-2-fa.md, download-tws.md. |
| `conn:subscriptions-after-reconnect` | 1101: market data requests are lost and must be re-submitted; 1102: kept. Nothing is documented about account, position or P&L subscriptions after a socket reconnect. | uses: every onReady listener re-issues its requests after each handshake and after 1101 (ARCHITECTURE 70-71, 707); account.ts line 267 "subscriptions ended with the previous socket" | FS §1 line 25: after reconnect the notice says what was recovered | KEEP | Keel's "what was recovered" line must come from re-requests, not from IB. |
| `conn:remote-gateway` | "Allow connections from localhost only" and "Trusted IPs" (single addresses, no subnets); an untrusted IP is refused without a prompt; otherwise a dialog in the Gateway asks to accept. 502 when the socket cannot open (Gateway not running, API off, wrong port, firewall, IP not trusted). | uses: 502 fails a manual connect (connection.ts line 573) | not used | ADD | Settings › Connection: plain-word causes for 502. Doc: remote-tws-api-connections-with-trader-workstation.md, verify-api-connection.md. |
| `conn:server-location` | Each live account has a fixed IB server (paper accounts the US server); changing it needs a support ticket; regions have different maintenance times. | not implemented | not used | SKIP | Not readable through the API; nothing to show. Doc: tws-settings/connected-ib-server-location-in-tws.md. |
| `conn:ibhk-lock` | TWS locks after inactivity for IBHK users (no "Never lock"); IB Gateway does not. | not implemented | not used | SKIP | Keel targets IB Gateway; no UI needed. |

### Error messages

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `ErrorMessage` | One callback for errors and notices: id, errorTime, errorCode, errorMsg, advancedOrderRejectJson. Text is Latin-1, non-Latin text UTF-8. "Used for true error messages as well as notifications that do not mean anything is wrong." | uses: decoder.ts line 664, protoDecoder.ts line 757; id -1 goes to `info`, others to `error` (decoder.ts line 691) | IBF M10 (IB's sentence quoted), FS §1 notifications | KEEP | doc/error/messages.md. The page gives the same wrong description ("The Unix timestamp of when the error took place") for errorCode, errorMsg and advancedOrderRejectJson. |
| `ErrorMessage.id` | Request id or order id the message belongs to; -1 for none. messages.md: "the most recent reqId that maintained the error stream". | uses: request ids start at 1,000,000,000 so they never collide with order ids (connection.ts FIRST_REQ_ID) | not used by name | PLUMBING | |
| `ErrorMessage.errorTime` | Unix time of the error. Added in TWS API 10.33 (changelog 2024/12/17), server 194 (Tape). | decodes, not shown: decoder.ts line 686 reads and drops it; proto handler ignores it | not used | ADD | Stamp notices with IB's time ("IBKR link lost at 21:58:04"), and measure outage length from IB's own times. Unit: changelog says epoch timestamp; Tape's comment says milliseconds; unverified. |
| `ErrorMessage.errorCode` | Numeric code (table of 528 codes, 0 to 10347). | uses: errorCodes.ts classifies notices, farms and errors | IBF M9, M10 | KEEP | |
| `ErrorMessage.errorMsg` | Text of the error. | uses: cleanIbMessage strips "Error validating request.-'..' : cause -" (errorCodes.ts) | IBF M10: quote IB, then translate | KEEP | |
| `ErrorMessage.advancedOrderRejectJson` | "Advanced order rejection message providing additional depth for error." Content not documented. | decodes, not shown: parsed as JSON and carried on the request error (connection.ts line 526); API log only | not used | HOLD | Could carry the structured reason of a reject for IBF M10. No example has been recorded; requires showAdvancedOrderRejectInUi off. Test with a rejected order on paper. |

### Error and notice codes a stock-and-option client must handle

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `err:502` | Could not connect: API not enabled, wrong port, firewall, or IP not in Trusted IPs. Generated by the client library, not logged by TWS. | uses: manual connect fails and is reported, not retried (connection.ts line 573) | not used | ADD | Settings › Connection first-run help with the three causes. |
| `err:504` | Not connected. | uses: ignored unless a connection is wanted (connection.ts line 581) | not used | PLUMBING | |
| `err:507` | Bad message length (Java only): EOF on the socket, also when the client id is in use or TWS is locked or closed. | not implemented (Tape's own codes 501-586 mirror @stoqey/ib) | not used | PLUMBING | broken-api-socket-connection.md: Java 507, C# -1; then connectionClosed. |
| `err:326` | Client id already in use; TWS closes the socket. | uses: fails the attempt and shows the client id field (connection.ts line 572) | not used | ADD | Settings › Connection: "Another program is connected as client 7. Pick another number." |
| `err:1100` | Connectivity between IB and TWS / Gateway lost: internet problem, nightly reset, or a competing session. | uses: sets ibLinkLost, red chip "IBKR link lost (1100)", orders and modifies refused, cancels sent with a warning (ARCHITECTURE 80-99) | IBF §3 optional "three layers"; FS §1 line 25 covers only the socket | ADD | Treat as a lost connection in the sticky notice: the socket is up but nothing reaches IBKR. Make it required, not optional. |
| `err:1101` | Restored, data lost: market data requests must be re-submitted. | uses: clears the link flag, notice, re-fires every onReady (connection.ts line 564) | FS §1 line 25 (notice turns green) | ADD | Reconnect notice: "Quotes re-requested." |
| `err:1102` | Restored, data maintained. | uses: clears the link flag, notice | FS §1 line 25 | ADD | Reconnect notice: "Nothing was lost." |
| `err:1300` | Socket port changed in the Gateway during the connection; connection dropped; reconnect on the new port given in the text. | uses: sets lastError (connection.ts line 566); port not parsed | not used | ADD | Notice with the new port and a one-click reconnect. |
| `err:2110` | Connectivity between TWS and server broken; restored automatically; usually the nightly reset. | uses: like 1100; observed: TWS says it to a socket that connects during an outage, which never hears that outage's 1100 (ARCHITECTURE 81-85) | IBF §3 optional | ADD | Same handling as 1100. Observation on a real Gateway outranks the table text. |
| `err:2103` | A market data farm is disconnected. | uses: farm status (errorCodes.ts FARM_CODES), Settings › Connection farm list | IBF §3 optional | ADD | Third layer of the connection page: "US quotes farm down". |
| `err:2104` | Market data farm connection OK; expected on connection. | uses: farm status | not used | PLUMBING | Never shown as a problem. observed: sent at every handshake (gateway-193.json). |
| `err:2105` | A historical data farm is disconnected. | uses: farm status | IBF §3 optional | ADD | Explains charts that wait. |
| `err:2106` | Historical data farm connected. | uses: farm status | not used | PLUMBING | |
| `err:2107` | Historical farm inactive but available on demand; normal on Gateway. | uses: status 'inactive' | not used | PLUMBING | Must never read as an outage. |
| `err:2108` | Market data farm inactive but available on demand; normal. | uses: status 'inactive' | not used | PLUMBING | |
| `err:2157` | Sec-def data farm connection broken. | uses: farm status | not used | ADD | Explains failing symbol search and option chains. |
| `err:2158` | Sec-def data farm OK. | uses: farm status | not used | PLUMBING | |
| `err:2119` | Market data farm is connecting. | decodes, not shown: in 2100-2199, dropped as info (errorCodes.ts line 41). observed: before 2104 on usfarm and usopt (gateway-193.json) | not used | PLUMBING | 2120 (HMDS), 2159 (sec-def inactive), 2160 (sec-def connecting) are the same kind. |
| `err:2100` | New account data requested: this client was unsubscribed from account data (only one reqAccountUpdates at a time). | decodes, not shown. observed: "API client has been unsubscribed from account data." after an account-updates round (gateway-193.json) | not used | PLUMBING | |
| `err:2101` | Cannot subscribe to the account: other clients are subscribed to a different account. | decodes, not shown | not used | PLUMBING | Single-account Keel should not meet it. |
| `err:2148` | Account margin warning; text generated by TWS at runtime. | decodes, not shown (2100-2199 dropped as info) | not used | ADD | Bell, "Needs action": IB's margin warning quoted. High value; text format unknown. |
| `err:2149` | Number of accounts has changed; lists the newly tracked accounts. | decodes, not shown | not used | ADD | A notice when the login gains an account; low value for one account. |
| `err:10197` | No market data during a competing session: paper and live logged in at once both asking for live data; the live session wins. | uses: competing-session notice, line kept open (quotes.ts line 109; ARCHITECTURE 708, 853) | CAP 2.12 NEW (6) idea | ADD | Notice: "Live data is going to your other session. Log out of it." observed: lines requested during it resumed without a close tick (ARCHITECTURE 825-826). |
| `err:0` | Internal server error, typically an action not available in the environment (paper versus live). | decodes, shown as an error | not used | PLUMBING | |
| `err:100` | Max rate of messages per second exceeded (limit = lines / 2, 50 by default); TWS will likely disconnect. | uses: send queue 45/s, halved 10 s after 100 (ARCHITECTURE 492-495) | IBF §4 budgets | PLUMBING | pacing-limitations.md: with the reject setting on, 3 violations end the session. |
| `err:162` | Historical market data service error message (pacing, permissions and others in the text). | uses: shown as error; scanner-cancel acknowledgement filtered (errorCodes.ts). observed: "Trading TWS session is connected from a different IP address" on history (gateway-193.json) | IBF §4 "waiting for IB (history pacing)" | KEEP | The reason is only in the text. |
| `err:165` | Historical market data service query message (e.g. N items retrieved, or no such data). | uses: notice (errorCodes.ts NOTICE_CODES) | not used | PLUMBING | |
| `err:366` | No historical data query found for the ticker id (cancelled or unknown). | decodes, shown as error | not used | PLUMBING | |
| `err:420` | Invalid real-time query: "information about pacing violations". | decodes, shown as error | not used | PLUMBING | |
| `err:101` | Max number of tickers reached (market data line limit). | not handled specially: Tape caps at 95 lines itself | IBF M9 | KEEP | |
| `err:200` | No security definition found, or ambiguous contract. | uses: line ends (quotes.ts DEAD_CODES) | not used | PLUMBING | |
| `err:354` | Requested market data is not subscribed. | uses: dead line and delayed signal (quotes.ts lines 103, 107). observed: SPX answered 354 and half a second later delayed data with 10167 on the same line (ARCHITECTURE 888-889) | IBF M9 | KEEP | A 354 is not always final. |
| `err:10089` | API data requires a subscription: the user's data does not extend to the API. | uses: Settings › Market data "Not subscribed" (ARCHITECTURE 935) | not used | ADD | Settings › Market data: "Your quotes are not licensed for API use." |
| `err:10090` | Part of the requested market data is not subscribed (e.g. option greeks without the underlying's data). | uses: as 10089; non-fatal (tws/errors.ts) | not used | ADD | Option chain: say which part is missing. |
| `err:10091` | Part of requested market data requires an additional API subscription. | uses: as 10089 | not used | ADD | Same place as 10089. |
| `err:10186` | Not subscribed and delayed data is not enabled. | uses: dead line (quotes.ts DEAD_CODES) | not used | ADD | Quote state "No data: not subscribed". |
| `err:10167` | not documented (absent from the 528-code table). | uses: notice "delayed market data is shown" (errorCodes.ts NOTICE_CODES). observed on options and SPX (ARCHITECTURE 888-889) | not used | HOLD | Real Gateway behaviour outranks the table's silence. Text not recorded verbatim. |
| `err:10168` | not documented. | uses: dead line and delayed signal (quotes.ts) | not used | HOLD | Meaning inferred by Tape only. |
| `err:2186` | Real-time data needs an extra API subscription; delayed data used instead. | decodes, not shown | not used | HOLD | Documented, never recorded by Tape; may be the documented form of what Tape sees as 10167. |
| `err:2187` | Generic tick data not available with delayed data fallback. | decodes, not shown | not used | HOLD | Explains missing greeks or dividends on delayed lines. |
| `err:321` | Server error when validating an API client request. The text carries the cause; with Read-Only API on: "The API interface is currently in Read-Only mode". | uses: sets readOnlyApi, red chip, warnings (connection.ts line 84). observed: refuses reqCompletedOrders at the handshake with reqId -1 (ARCHITECTURE 101-108) | not used (CAP 2.12 NEW (4) idea) | ADD | "View only" badge beside PAPER / LIVE. Better: read ApiSettingsConfig.readOnlyApi at connect. |
| `err:201` | Order rejected; reason in the text. | uses: reject notice (orders.ts line 714, 838) | IBF M10 | KEEP | Observed reasons: TIF invalid for Early, FOK on stocks, stop-loss with IOC / FOK (ARCHITECTURE 265, 280-282). |
| `err:202` | Order cancelled; reason in the text. | uses: counts as cancelled (orders.ts line 865); notice code | IBF M10 | PLUMBING | |
| `err:399` | Order message error; e.g. "Warning: Your order will not be placed at the exchange until 2026-10-05 09:30:00 US/Eastern." | uses: notice (errorCodes.ts). observed text in gateway-193.json | not used | ADD | Show IB's sentence on the Working order: "Held by IB until 9:30". |
| `err:404` | Shares not immediately available for short sale; order held while IB locates. | uses: notice | not used | ADD | Working order note "IB is locating shares to borrow". |
| `err:2109` | outsideRth ignored for this order type and destination; order processed. | decodes, not shown. observed: ignored for IOC, FOK, OPG (ARCHITECTURE 280-281) | FS §4 (market orders regular hours only) | KEEP | |
| `err:10147` | Order to be cancelled was not found. | decodes, shown as error | IBF M10 "Cancelling: may still fill" | ADD | Cancel flow: "IB no longer has this order (filled or cancelled)". |
| `err:10148` | Order cannot be cancelled in its state (e.g. already filled). | decodes, shown as error | IBF M10 | ADD | Same place as 10147. |
| `err:163` | Price violates the percentage constraint in the order precaution settings. | not handled specially | not used | ADD | Review sheet: name the Gateway precaution that blocked it. |
| `err:10329` | "This order will be directly routed to %s." | uses. observed: refused while bypassRedirectOrderWarning is off; toast says where to turn it on (ARCHITECTURE 282-284) | not used | ADD | Ties to ApiPrecautionsConfig.bypassRedirectOrderWarning. |
| `err:462` | not documented. | observed: refused a modify adding includeOvernight and TIF changes to or from GTD / OPG (ARCHITECTURE 290-291) | not used | HOLD | Real Gateway behaviour; meaning by observation only. |
| `err:10378` | not documented. | observed: "EARLY order is not supported." for every SMART + includeEarly what-if on the live account, 2026-12-08 (ARCHITECTURE 258-267) | IB-SESSIONS row 3 (Early + Day) | HOLD | Conflicts with the Early + Day design until a real order is accepted. |
| `err:10349` | not documented. | uses: notice "Order TIF was set to DAY based on the order preset" (errorCodes.ts) | not used | HOLD | Says Gateway presets change API orders. |
| `err:2137` | Cross side warning: the order flips the position long to short or back; a bypass exists from Gateway 956. | decodes, not shown | not used | HOLD | Untested on Gateway; may matter for Close / Reverse. |
| `err:103` | Duplicate order id. | not handled specially | not used | PLUMBING | |

### Account summary

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `AccountSummaryRequest` | reqId, group ("All" or an advisor group), tags (comma list). All values first, then every 3 minutes the values that changed; the 3 minutes cannot be changed. Only two active summary subscriptions. | uses: account.ts onReady, group "All", 10 tags | FS §2 line 36; IBF M8 | KEEP | Protobuf from server 207 (Tape). IBroker accounts over 50 subaccounts cannot use "All" (accounts/index.md). |
| `AccountSummary` | One tag per message with account, value and currency. | uses: account.ts summaryField | FS §2 line 36 | KEEP | |
| `AccountSummary.reqId` | Request id. | uses | not used | PLUMBING | |
| `AccountSummary.account` | Account id. | uses: filtered to the active account (isActive) | not used | PLUMBING | |
| `AccountSummary.tag` | Name of the value. | uses | not used | PLUMBING | |
| `AccountSummary.value` | Value as text. | uses: parsed as a number | FS §2 line 36 | KEEP | |
| `AccountSummary.currency` | Currency of the value. | uses: NetLiquidation's currency is the account currency | FS §2 | KEEP | |
| `AccountSummaryEnd` | All accounts' values sent. | decodes, not shown | not used | PLUMBING | |
| `CancelAccountSummary` | Ends a summary subscription. | implemented, never sent (encoder only) | not used | PLUMBING | Needed to free one of the two slots. |
| `AccountSummaryTags` | 29 tags; summary.md also lists $LEDGER, $LEDGER:CURRENCY, $LEDGER:ALL. | uses 9 of the 29 plus AccruedDividend | FS §2, IBF M8 | KEEP | Two official pages spell three tags differently: summary.md PreviousEquityWithLoanValue, RegTEquity, RegTMargin; ref page PreviousDayEquityWithLoanValue, ReqTEquity, ReqTMargin. |
| `AccountSummaryTags.AccountType` | "Identifies the IB account structure" / "Authenticated account type". Values not documented. | not requested | not used | HOLD | Could tell cash from margin account (changes what buying power means). Read once and record the values. |
| `AccountSummaryTags.NetLiquidation` | Total cash + stock + options + bonds + funds value. | uses: header, 36px figure | FS §2 line 36 | KEEP | 3-minute cadence. |
| `AccountSummaryTags.TotalCashValue` | Settled cash + sales at trade time + futures P&L. | uses: Cash, "Margin loan" when negative | FS §2 line 36 | KEEP | |
| `AccountSummaryTags.SettledCash` | Cash at settlement; US and Canada accounts only. | not requested | IBF §3 "unsettled cash as warnings in the review sheet" | KEEP | For a cash account; SettledCashByDate gives the dates. |
| `AccountSummaryTags.AccruedCash` | Interest accrued but not yet paid or charged. | not requested | not used | ADD | Tooltip on Cash / Margin loan: "Interest accrued this month: -12.40". Low value. |
| `AccountSummaryTags.BuyingPower` | Cash account: min(ELV, previous-day ELV) - initial margin; margin account: the same x 4. | uses: header; ticket over-buying-power check (orderRisk.ts) | FS §2 line 36 | KEEP | |
| `AccountSummaryTags.EquityWithLoanValue` | Cash account: settled cash; margin account: cash + stocks + bonds + funds + European and Asian options. | not requested | IBF M5 uses "equity with loan after" from what-if only | ADD | Margin explanation: the base of available funds and excess liquidity. Low value. |
| `AccountSummaryTags.PreviousDayEquityWithLoanValue` | Marginable ELV at 16:00 ET the previous day. | not requested | not used | SKIP | Only an input of BuyingPower and the PDT test; DayTradesRemaining states the outcome. Name differs between pages. |
| `AccountSummaryTags.GrossPositionValue` | Sum of absolute position values except cash, index futures and US treasuries. | not requested (was until 2026-10-14; commit 5f1468e) | not used | SKIP | Leverage-S already expresses it. |
| `AccountSummaryTags.ReqTEquity` | Reg T equity (ref page spelling; summary.md says RegTEquity). | not requested | not used | SKIP | Detail behind SMA; not acted on by a trader. Spelling conflict between official pages. |
| `AccountSummaryTags.ReqTMargin` | Initial margin under US Reg T rules. | not requested | not used | SKIP | Same as ReqTEquity. |
| `AccountSummaryTags.SMA` | Special Memorandum Account (Reg T line of credit). | not requested | IBF M8 | KEEP | |
| `AccountSummaryTags.InitMarginReq` | Initial margin of the whole portfolio. | uses: second header line | FS §2 line 36 | KEEP | |
| `AccountSummaryTags.MaintMarginReq` | Maintenance margin of the whole portfolio. | uses: second header line | FS §2 line 36 | KEEP | |
| `AccountSummaryTags.AvailableFunds` | ELV - initial margin: what is available for trading. | decodes, not shown (requested, never displayed) | not used | ADD | Review sheet and margin outlook: "Available for new positions". Medium value. |
| `AccountSummaryTags.ExcessLiquidity` | ELV - maintenance margin: cushion before liquidation. | uses: header with cushion bar | FS §2 line 36; IBF M8 | KEEP | |
| `AccountSummaryTags.Cushion` | Excess liquidity as a percentage of net liquidation. | uses: header bar, multiplied by 100 (calc.ts line 246) | FS §2 line 36 (bar); IBF M8 | KEEP | Scale is unverified: Tape assumes a fraction, but commit 5f1468e says it was not checked against IB. |
| `AccountSummaryTags.FullInitMarginReq` | Initial margin with no discounts or intraday credits (ref page: no description). | not requested | not used | HOLD | Worth showing only if it differs from InitMarginReq on the owner's account. Compare both once. |
| `AccountSummaryTags.FullMaintMarginReq` | Maintenance margin with no discounts or intraday credits. | not requested | not used | HOLD | As FullInitMarginReq. |
| `AccountSummaryTags.FullAvailableFunds` | Available funds with no discounts or intraday credits. | not requested | not used | HOLD | As FullInitMarginReq. |
| `AccountSummaryTags.FullExcessLiquidity` | Excess liquidity with no discounts or intraday credits. | not requested | not used | HOLD | As FullInitMarginReq; CAP 2.6 NEW (1) suggests it for the margin outlook. |
| `AccountSummaryTags.LookAheadNextChange` | When the next margin period begins. Format not documented. | not requested | IBF M8 | KEEP | Record the format (time or epoch) before the mockup prints it. |
| `AccountSummaryTags.LookAheadInitMarginReq` | Projected initial margin at the next change. | not requested | IBF M8 | KEEP | |
| `AccountSummaryTags.LookAheadMaintMarginReq` | Projected maintenance margin at the next change. | not requested | IBF M8 | KEEP | |
| `AccountSummaryTags.LookAheadAvailableFunds` | ELV - look-ahead initial margin. | not requested | IBF M8 | KEEP | |
| `AccountSummaryTags.LookAheadExcessLiquidity` | ELV - look-ahead maintenance margin. | not requested | IBF M8 | KEEP | |
| `AccountSummaryTags.HighestSeverity` | "A measure of how close the account is to liquidation." Scale not documented. Summary only. | not requested | not used (CAP 2.6 NEW (1)) | HOLD | Useful beside the cushion bar once the scale is known. |
| `AccountSummaryTags.DayTradesRemaining` | Open / close trades left before pattern day trading is detected; -1 = unlimited. | not requested | IBF M8 and §3 | KEEP | Hide when -1. |
| `AccountSummaryTags.Leverage` | GrossPositionValue / NetLiquidation. | requested; summary alias Leverage-S accepted. observed: a live account answered no Leverage tag (account.ts line 22, commit cea74bb, October 2026) | FS §2 line 36 | KEEP | Take Leverage-S from the account updates (observed 0.89 = GPV-S / NLV-S). |
| `tag:$LEDGER` | All cash balance tags in the base currency (the tags are not listed). | not requested now. observed: a paper Gateway answered $LEDGER-Currency, -CashBalance, -TotalCashBalance, -AccruedCash, -StockMarketValue, -OptionMarketValue, -FutureOptionValue, -FuturesPNL, -NetLiquidationByCurrency (gateway-193.json, 2026-10-04) | not used | SKIP | One-currency account: the plain tags and account updates already carry this. Uses a summary slot. |
| `tag:$LEDGER:CURRENCY` | Cash balance tags in one currency. | not requested | not used | SKIP-scope | Multi-currency ledger is out of scope. |
| `tag:$LEDGER:ALL` | Cash balance tags in all currencies. | not requested | not used (CAP 2.6 NEW (4)) | SKIP-scope | Multi-currency ledger is out of scope. |

### Account updates and portfolio rows

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `AccountDataRequest` | reqAccountUpdates(subscribe, acctCode): all values and positions first, then updates on a position change or every 3 minutes for values that changed; fixed cadence. One account at a time; a second request silently replaces the first. | uses: account.ts onReady with the active account | FS §2 line 36 (stock and option value, leverage, accrued dividend) | KEEP | Protobuf from server 207 (Tape). Same data as the TWS Account window. |
| `AccountValue` | key, value, currency, accountName. 116 keys on updates.md (66 names; 29 with -S, 22 with -C, 1 with -P). AccountReady=false means values may be wrong while IB resets. | uses: StockMarketValue, OptionMarketValue (BASE row only), Leverage-S, Leverage-C, GrossPositionValue-C, ExchangeRate (account.ts lines 37-56) | FS §2 line 36 | KEEP | Per-currency keys may carry the $LEDGER- prefix (Gateway setting; see setting row). observed: paper accounts send market values only as $LEDGER- keys, one row per currency plus BASE (ARCHITECTURE 1836). |
| `AccountUpdateTime` | timeStamp: proto page "Epoch timestamp of the request"; guide "the last update system time". | decodes, not shown. observed: "10:19" (hours and minutes, no date, no zone; gateway-193.json) | IBF M8 "IB figures as of 1:50 PM"; CAP 2.6 NEW (9) | KEEP | The observation (HH:MM) contradicts the proto page (epoch). Zone unknown: probably Gateway's operator zone (untested). |
| `AccountDataEnd` | accountDownloadEnd(account): the account's first download is complete. | decodes, not shown | not used | PLUMBING | |
| `PortfolioValue` | updatePortfolio: one row per position of the subscribed account; after the first round only changed positions; unrealized P&L updates on a trade in that instrument or every 3 minutes; realized resets daily. Different source and reset from reqPnL. | uses: positions with market fields (account.ts upsertPosition) | FS §2 lines 37-41 | KEEP | updates.md. |
| `PortfolioValue.contract` | Contract of the position (no exchange given for SMART-routed). | uses: Tape sets SMART for STK / OPT (account.ts SMART_ROUTED) | FS §2 | PLUMBING | |
| `PortfolioValue.position` | Position size (decimal). | uses | FS §2 | KEEP | |
| `PortfolioValue.marketPrice` | IB's price per unit. | uses: Price fallback after the mark tick (ARCHITECTURE 1884-1887) | FS §2 line 37 | KEEP | Label "IB portfolio update (every 3 min)" when it is the source. |
| `PortfolioValue.marketValue` | Total market value. | uses: Value fallback after reqPnLSingle | FS §2 | KEEP | |
| `PortfolioValue.averageCost` | Average cost of the position (per contract, multiplier and commissions included per Tape). | uses: Avg cost column | FS §2 line 38 (cost column) | KEEP | |
| `PortfolioValue.unrealizedPNL` | Unrealized P&L ("daily" in the guide, "for the current day's trading session" in proto). | uses: fallback after reqPnLSingle | FS §2 | KEEP | Official texts disagree on what period it covers. |
| `PortfolioValue.realizedPNL` | Daily realized P&L on the position. | uses: fallback after reqPnLSingle | FS §2 line 38 (today's realized column) | KEEP | |
| `PortfolioValue.accountName` | Account of the row. | uses: isActive filter | not used | PLUMBING | |
| `acct:AccountReady` | false while the IB server is resetting: other values in that update may be out of date or wrong. | not implemented | not used (CAP 2.6 NEW (9)) | ADD | Portfolio header: dim figures with "IB is resetting account values". Cheap and honest. |
| `acct:AccountCode` | Account id. | decodes, not shown | not used | PLUMBING | |
| `acct:AccountOrGroup` | "All" or an advisor group. observed as $LEDGER-AccountOrGroup = the account id (gateway-193.json). | decodes, not shown | not used | PLUMBING | |
| `acct:AccountType` | Account structure. | not read | not used | HOLD | Same as the summary tag. |
| `acct:AccruedCash` | Accrued cash value; -S: month-to-date debit and credit interest, updated daily. | not read | not used | ADD | Same as the summary tag row. |
| `acct:AccruedDividend` | Dividends accrued (declared, not paid). | uses: header "Accrued div" (requested as a summary tag; which message fills it is not recorded) | FS §2 line 36 | KEEP | Not one of the 29 summary tags: request it from account updates. |
| `acct:NetDividend` | Sum of dividends payable / receivable of both segments. | not read | not used | ADD | Tooltip on Accrued div: short positions owe dividends; low value. |
| `acct:AvailableFunds-S` | ELV - initial margin, securities segment. | not read | not used | SKIP | Whole-account AvailableFunds suffices without futures. |
| `acct:BuyingPower` | As the summary tag. | not read here | FS §2 | KEEP | Summary is the source. |
| `acct:CashBalance` | Cash recognised at time of trade + futures P&L. observed as $LEDGER-CashBalance (gateway-193.json). | not read | not used | SKIP | TotalCashValue covers a one-currency account. |
| `acct:TotalCashBalance` | Total cash balance including futures P&L. | not read | not used | SKIP | As CashBalance. |
| `acct:Currency` | Positions grouped by currency; one row per currency plus BASE. | not read | not used | PLUMBING | |
| `acct:ExchangeRate` | Rate of a currency to the base currency. | uses: FX rate column, position sort (account.ts exchangeRateOf) | not used | SKIP-scope | Needed only for non-USD positions, which are out of scope. |
| `acct:NetLiquidationByCurrency` | Net liquidation per currency. | not read | not used | SKIP-scope | Multi-currency. |
| `acct:DayTradesRemainingT+1` | Day trades left tomorrow; T+2, T+3, T+4 likewise. | not read | not used (CAP 2.6 NEW (7)) | ADD | Margin outlook: "Day trades left: 1 today, 2 tomorrow, 3 on Wed". Only when DayTradesRemaining is not -1. |
| `acct:Cushion` | As the summary tag. | not read here | FS §2 | KEEP | Summary is the source. |
| `acct:Leverage-S` | Gross position value / net liquidation, securities segment. | uses: header Leverage. observed 0.89 on a live account (commit cea74bb) | FS §2 line 36 | KEEP | The only leverage a live account sent. |
| `acct:GrossPositionValue-S` | Long + short stock value + long + short option value. | not read | not used | SKIP | Leverage-S says it. |
| `acct:StockMarketValue` | Real-time mark-to-market value of stock. | uses: header Stocks, BASE row only | FS §2 line 36 | KEEP | observed: paper sends only $LEDGER-StockMarketValue. |
| `acct:OptionMarketValue` | Real-time mark-to-market value of options. | uses: header Options, BASE row only | FS §2 line 36 | KEEP | As StockMarketValue. |
| `acct:PostExpirationMargin` | Projected margin after soon-to-expire contracts expire (-S, -C). | not read | IBF M8 uses PostExpirationExcess only | ADD | Margin outlook third column "after Friday's expirations": margin and excess together. |
| `acct:PostExpirationExcess` | Projected excess liquidity after expirations. | not read | IBF M8 | KEEP | Account updates only, not in the summary. |
| `acct:PreviousDayEquityWithLoanValue` | ELV at 16:00 ET previous day (-S). | not read | not used | SKIP | See the summary tag row. |
| `acct:RealizedPnL` | Realized P&L on closed positions (Account window; resets daily). | not read | not used | SKIP | reqPnL is real time and the header's source. |
| `acct:UnrealizedPnL` | Value - average cost of open positions (Account window). | not read | not used | SKIP | reqPnL is the source. |
| `acct:RegTEquity` | Reg T equity (-S). | not read | not used | SKIP | As the summary tag. |
| `acct:RegTMargin` | Reg T margin (-S). | not read | not used | SKIP | As the summary tag. |
| `acct:SMA` | Special Memorandum Account (-S). | not read | IBF M8 | KEEP | Summary is the source. |
| `acct:SegmentTitle` | Account segment name. | not read | not used | PLUMBING | |
| `acct:SettledCashByDate` | "YYYYMMDD:value;..." per currency plus BASE; future dates are cumulative (unlike TWS, which shows changes). -S, -C, -P variants. Documented 2026-10-29. | not read | IBF §3 "unsettled cash" warning | ADD | Cash tooltip ladder "Settles Tue: +5,331.88" (subtract consecutive values). Mainly for cash accounts. |
| `acct:TradingType-S` | Account type (securities segment). Values not documented. | not read | not used | HOLD | May say cash / margin / portfolio margin; record values. |
| `acct:WhatIfPMEnabled` | Whether projected margin under Portfolio Margin can be checked. | not read | not used | HOLD | Meaning of the value untested. |
| `acct:EquityWithLoanValue` | As the summary tag (-S, -C). | not read | not used | ADD | Same as summary row. |
| `acct:ExcessLiquidity` | As the summary tag; -S, -C segment values. | not read here | FS §2 | KEEP | Summary is the source. |
| `acct:InitMarginReq` | As the summary tag; -S, -C. | not read here | FS §2 | KEEP | Summary is the source. |
| `acct:MaintMarginReq` | As the summary tag; -S, -C. | not read here | FS §2 | KEEP | Summary is the source. |
| `acct:LookAhead*` | LookAheadNextChange, LookAhead AvailableFunds / ExcessLiquidity / InitMarginReq / MaintMarginReq (and -S, -C). | not read | IBF M8 | KEEP | Summary is the source. |
| `acct:Full*` | FullAvailableFunds, FullExcessLiquidity, FullInitMarginReq, FullMaintMarginReq (and -S, -C). | not read | not used | HOLD | As the summary rows. |
| `acct:*-C` | 22 commodity-segment keys (futures margin, futures P&L, commodity options). | reads Leverage-C and GrossPositionValue-C to flag futures | not used | SKIP-scope | Futures are out of scope. |
| `acct:FuturesPNL` | Futures value change since last settlement; also FutureOptionValue. | not read | not used | SKIP-scope | Futures. |
| `acct:CorporateBondValue` | Bond values; also TBondValue, TBillValue, Billable. | not read | not used | SKIP-scope | Bonds. |
| `acct:FundValue` | Money market and mutual fund values; also MoneyMarketFundValue, MutualFundValue. | not read | not used | SKIP-scope | Funds. |
| `acct:WarrantValue` | Warrant value; also IssuerOptionValue. | not read | not used | SKIP-scope | Warrants. |
| `acct:FxCashBalance` | Cash in a related IB-UKL account; also RealCurrency. | not read | not used | SKIP-scope | Non-US entity, multi-currency. |
| `acct:IndianStockHaircut` | Margin rule for IB-IN accounts; also PASharesValue. | not read | not used | SKIP-scope | Non-US markets. |
| `setting:$LEDGER-prefix` | Gateway setting 'Prepend "$LEDGER-" prefix to per-currency account values': on by default for new users, off for upgraded users; applies to every API client of the session. | uses: accepts both forms (account.ts line 72) | not used | PLUMBING | Not in ApiSettingsConfig's 36 fields, so it cannot be read through ConfigRequest. Doc: tws-settings/per-currency-account-value-prefix.md. |

### Positions

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `PositionsRequest` | reqPositions: positions of all accessible accounts, then positionEnd, then updates as positions change. Not available for advisor / IBroker masters over 50 subaccounts. | uses: account.ts onReady; positions missing at positionEnd are dropped | FS §2 line 35 (all positions at launch) | KEEP | Protobuf from server 207 (Tape). |
| `Position` | account, contract, position (decimal), avgCost ("total average cost of all trades for the currently held position"). Futures carry no exchange. | uses: upsertPosition; quantity 0 removes the row | FS §2 | KEEP | No prices: prices come from market data or updatePortfolio. |
| `PositionEnd` | End of the first round only. | uses: marks the list complete (`loaded`), order review checks positions only after it | not used | PLUMBING | |
| `CancelPositions` | Ends the subscription. | implemented, not sent | not used | PLUMBING | |

### P&L

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `PnLRequest` | reqPnL(reqId, account, modelCode): real-time daily, unrealized and realized P&L of the account, as in the TWS Portfolio window; reset schedule from TWS Global Configuration (instrument-specific by default). Needs the setting "Prepare portfolio PnL data when downloading positions". | uses: account.ts onReady (no model code) | FS §2 line 36 (day P&L, unrealized, realized today) | KEEP | Protobuf from server 210 (Tape). The needed setting is ApiSettingsConfig.prepareDailyPnL. |
| `PnL` | dailyPnL, unrealizedPnL, realizedPnL. | uses: header Day P&L, Unrealized, Realized Today as sent (ARCHITECTURE 1833) | FS §2 line 36 | KEEP | Max double = unset (documented for pnlSingle). |
| `CancelPnL` | Ends the account P&L subscription. | implemented, not sent | not used | PLUMBING | |
| `PnLSingleRequest` | reqPnLSingle(reqId, account, modelCode, conId): position P&L about once per second; no answer for an invalid conId or a contract not held. | uses: one per position, cancelled when it goes (account.ts syncPnlSingles) | FS §2 line 37 (live table) | KEEP | Each subscription is one request in the message rate. |
| `PnLSingle` | pos, dailyPnL, unrealizedPnL, realizedPnL, value. | uses: real-time source of Value, Unrl. P&L, Realized, Day P&L columns (ARCHITECTURE 1885-1890) | FS §2 lines 37-38 | KEEP | |
| `PnLSingle.reqId` | Request id. | uses | not used | PLUMBING | |
| `PnLSingle.position` | Current size of the position. | decodes, not shown (account.ts ignores `_pos`) | not used | PLUMBING | |
| `PnLSingle.dailyPnL` | Daily P&L of the position. | uses: Day P&L column (sent nowhere else) | FS §2 | KEEP | |
| `PnLSingle.unrealizedPnL` | Guide: since inception, real time; proto: "for the current day's trading session". | uses: Unrl. P&L column | FS §2 | KEEP | Official texts disagree on the period. |
| `PnLSingle.realizedPnL` | Guide: since inception; proto: daily realized. | uses: Realized P&L column | FS §2 line 38 (today's realized) | KEEP | If it is since inception, "today's realized" needs another source (executions). Test. |
| `PnLSingle.value` | Current market value of the position. | uses: Value column | FS §2 | KEEP | |
| `CancelPnLSingle` | Ends one position P&L subscription. | uses: when a position goes away | not used | PLUMBING | |

### Multi-account and model subscriptions

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `AccountUpdatesMultiRequest` | reqAccountUpdatesMulti(reqId, account, modelCode, ledgerAndNLV): several simultaneous account-value subscriptions; ledgerAndNLV=true returns a light-weight answer (currency positions only). | not implemented | not used | SKIP | One account: reqAccountUpdates gives values and portfolio rows. models.md also says "set ledgerAndNLV to false to cancel", while a separate cancel message exists. |
| `AccountUpdateMulti` | requestId, account, modelCode, key, value, currency. | not implemented | not used | SKIP | As the request. |
| `AccountUpdateMulti.reqId` | Request id. | not implemented | not used | PLUMBING | |
| `AccountUpdateMulti.account` | Account. | not implemented | not used | PLUMBING | |
| `AccountUpdateMulti.modelCode` | Model code. | not implemented | not used | SKIP-scope | Advisor models. |
| `AccountUpdateMulti.key` | Name of the value. | not implemented | not used | SKIP | |
| `AccountUpdateMulti.value` | Value. | not implemented | not used | SKIP | |
| `AccountUpdateMulti.currency` | Currency. | not implemented | not used | SKIP | |
| `AccountUpdateMultiEnd` | End of the first round. | not implemented | not used | PLUMBING | |
| `CancelAccountUpdatesMulti` | Ends it. | not implemented | not used | PLUMBING | |
| `PositionsMultiRequest` | reqPositionsMulti(reqId, account, modelCode): positions per account and / or model; works for any account structure. | not implemented | not used | SKIP | reqPositions covers one account. |
| `PositionMulti` | reqId, account, modelCode, contract, position, avgCost. | not implemented | not used | SKIP | |
| `PositionMulti.reqId` | Request id. | not implemented | not used | PLUMBING | |
| `PositionMulti.account` | Account. | not implemented | not used | PLUMBING | |
| `PositionMulti.contract` | Contract. | not implemented | not used | SKIP | |
| `PositionMulti.position` | Size. | not implemented | not used | SKIP | |
| `PositionMulti.avgCost` | Average cost. | not implemented | not used | SKIP | |
| `PositionMulti.modelCode` | Model. | not implemented | not used | SKIP-scope | Advisor models. |
| `PositionMultiEnd` | End of the first round. | not implemented | not used | PLUMBING | |
| `CancelPositionsMulti` | Ends it. | not implemented | not used | PLUMBING | |

### Family codes and user info

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `FamilyCodesRequest` | Asks whether the account belongs to an advisor, IBroker or associated family. | not implemented | not used | SKIP-scope | Advisor structures. |
| `FamilyCodes` | List of FamilyCode. | not implemented | not used | SKIP-scope | |
| `FamilyCode` | accountId and familyCode (e.g. "F445566A"). | not implemented | not used | SKIP-scope | |
| `FamilyCode.accountId` | Account id. | not implemented | not used | SKIP-scope | |
| `FamilyCode.familyCode` | Family code. | not implemented | not used | SKIP-scope | |
| `UserInfoRequest` | reqUserInfo(reqId). | not implemented | not used | SKIP | Returns only a white-branding id; nothing for a direct IBKR client. Protobuf from server 212 (Tape). |
| `UserInfo` | whiteBrandingId; nothing is returned if the username has no white-branding entity. | not implemented (name in messageSchema.ts only) | not used | SKIP | doc/accounts/white-branding.md. |

### Gateway configuration (read)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `ConfigRequest` | reqConfigProtoBuf(reqId): the current TWS / IB Gateway configuration. From TWS API 10.44; server 219 (Tape). | not implemented (ids REQ_CONFIG 108, CONFIG_RESPONSE 110 only) | not used (CAP 2.12 NEW (3) idea) | ADD | Settings › Connection "Gateway check", read-only, at each connect. Never tested on IB Gateway: confirm Gateway answers. |
| `ConfigResponse` | lockAndExit, messages, api, orders. setting-management.md: "OrdersConfig: order settings including precautionary limits", but the proto has only smartRouting there; precautions are under api. | not implemented | not used | ADD | One read explains several silent failures (Read-Only, no P&L, short schedule, restart time). |
| `ConfigResponse.reqId` | Request id. | not implemented | not used | PLUMBING | |
| `ConfigResponse.lockAndExit` | Lock and Exit page: restart / logoff time. | not implemented | IBF §3 (hard-coded time) | ADD | See LockAndExitConfig. |
| `ConfigResponse.messages` | MessageConfig list (Global Configuration › Messages). | not implemented | not used | HOLD | Ids and titles not documented; read once to see what Gateway lists. |
| `ConfigResponse.api` | ApiConfig: precautions and settings. | not implemented | not used | ADD | See the two groups below. |
| `ConfigResponse.orders` | OrdersConfig: smart routing. | not implemented | not used | ADD | See OrdersSmartRoutingConfig. |
| `LockAndExitConfig` | autoLogoffTime ("HH:MM", 12-hour), autoLogoffPeriod ("AM" / "PM"), autoLogoffType ("logoff" or "restart"). | not implemented | FS §1 line 26; IBF §3 line 41 | FIX | IBF line 41 hard-codes 11:45 PM. Show Gateway's own time and whether it restarts or logs off ("Gateway logs off at 11:45 PM: you will have to log in again"). |
| `LockAndExitConfig.autoLogoffType` | "logoff" or "restart". | not implemented | not used | ADD | A Gateway set to log off needs the user every day: Settings › Connection says so and recommends restart (daily-weekly-reauthentication.md recommends auto restart). |
| `MessageConfig` | One Global Configuration message: id, title, message, defaultAction, enabled. | not implemented | not used | HOLD | |
| `MessageConfig.id` | Documented with the order-id text by mistake; a message id. | not implemented | not used | HOLD | Copy-paste description in the proto page. |
| `MessageConfig.title` | Headline. | not implemented | not used | HOLD | |
| `MessageConfig.message` | Text (documented as "The news bulletin context"). | not implemented | not used | HOLD | |
| `MessageConfig.defaultAction` | "Yes", "No" or "Hidden". | not implemented | not used | HOLD | |
| `MessageConfig.enabled` | Whether the warning is enabled. | not implemented | not used | HOLD | |
| `ApiConfig` | precautions (ApiPrecautionsConfig) and settings (ApiSettingsConfig). | not implemented | not used | ADD | |
| `ApiSettingsConfig` | 36 settings of Global Configuration › API › Settings. | not implemented | not used | ADD | Fields worth showing: readOnlyApi, prepareDailyPnL, exposeTradingScheduleToApi, maintainAndResubmitOrdersOnReconnect, masterClientId, showAdvancedOrderRejectInUi, allowLocalhostOnly, bulkDataTimeout. |
| `ApiSettingsConfig.readOnlyApi` | true: no modifications through the API. | not implemented; infers it from 321 text (connection.ts line 84) | not used (CAP 2.12 NEW (4)) | ADD | Know it at connect instead of after the first refused request: "View only" badge, Buy / Sell disabled with the box to untick. High value. |
| `ApiSettingsConfig.totalQuantityForMutualFunds` | Mutual fund orders by money amount. | not implemented | not used | SKIP-scope | Funds. |
| `ApiSettingsConfig.downloadOpenOrdersOnConnection` | Send all open orders to the client on connection. | not implemented | not used | SKIP | Keel asks for open orders itself; nothing to show. |
| `ApiSettingsConfig.includeVirtualFxPositions` | Include virtual FX in positions. | not implemented | not used | SKIP-scope | Forex. |
| `ApiSettingsConfig.prepareDailyPnL` | Prepare P&L when downloading positions; reqPnL account data needs it (pnl.md). | not implemented | FS §2 line 36 depends on it | ADD | Gateway check: "Day P&L needs 'Prepare portfolio PnL data' in IB Gateway". Explains an empty Day P&L. High value. |
| `ApiSettingsConfig.sendStatusUpdatesForVolatilityOrders` | Status updates for every volatility (VOL) order change. | not implemented | not used | SKIP | Keel has no VOL orders. |
| `ApiSettingsConfig.encodeApiMessages` | "osCodePage" (C++) or "ascii7". | not implemented | not used | PLUMBING | |
| `ApiSettingsConfig.socketPort` | API socket port. | not implemented (Tape knows the port it dialled) | not used | SKIP | The client already knows it; 1300 reports a change. |
| `ApiSettingsConfig.useNegativeAutoRange` | Negative order ids for orders bound by reqOpenOrders / reqAutoOpenOrders or system-generated. | not implemented | not used | PLUMBING | Affects how bound orders are keyed. |
| `ApiSettingsConfig.createApiMessageLogFile` | Gateway writes an API log. | not implemented | not used | SKIP | Keel keeps its own message log. |
| `ApiSettingsConfig.includeMarketDataInLogFile` | Market data in Gateway's API log. | not implemented | not used | SKIP | As above. |
| `ApiSettingsConfig.exposeTradingScheduleToApi` | true: the whole known schedule (a week for most products); false: today and the next trading day only. | not implemented | FS §3 line 69 and §8 (sessions from contract hours) depend on it | ADD | Gateway check: holidays and early closes beyond tomorrow need it. Medium-high value. |
| `ApiSettingsConfig.splitInsuredDepositFromCashBalance` | true: Cash Balance excludes the Insured Bank Deposit Sweep balance. | not implemented | not used | SKIP | Note for the Cash tooltip only if the owner uses the sweep. |
| `ApiSettingsConfig.sendZeroPositionsForTodayOnly` | true: positions closed today are sent with 0. | not implemented; Tape removes 0 rows | not used | HOLD | Could give "Closed today" rows with realized P&L. Which messages carry the 0 rows is untested. |
| `ApiSettingsConfig.letApiAccountRequestsSwitchSubscription` | "Internal use. Market data management." | not implemented | not used | SKIP | Internal. |
| `ApiSettingsConfig.useAccountGroupsWithAllocationMethods` | Advisor groups and profiles unification. | not implemented | not used | SKIP-scope | Advisor. |
| `ApiSettingsConfig.loggingLevel` | "system", "warning", "error", "info", "detail". | not implemented | not used | SKIP | Gateway's own log. |
| `ApiSettingsConfig.masterClientId` | The client id that receives order updates of all API clients. | not implemented | not used | ADD | Settings › Connection: "Gateway's master client is 0; Keel is 0": explains fills from other apps appearing or not. |
| `ApiSettingsConfig.bulkDataTimeout` | Seconds Gateway waits before disconnecting a client that cannot take data fast enough. | not implemented | not used | ADD | Connection diagnostics after an unexplained drop. Low value. |
| `ApiSettingsConfig.componentExchSeparator` | Delimiter for smartComponentMap. | not implemented | not used | PLUMBING | |
| `ApiSettingsConfig.showForexDataIn1_10Pips` | FX data in 1/10 pips. | not implemented | not used | SKIP-scope | Forex. |
| `ApiSettingsConfig.allowForexTradingIn1_10Pips` | FX trading in 1/10 pips. | not implemented | not used | SKIP-scope | Forex. |
| `ApiSettingsConfig.roundAccountValuesToNearestWholeNumber` | Account values rounded to whole numbers. | not implemented | not used | PLUMBING | The header must not print cents IB did not send. |
| `ApiSettingsConfig.sendMarketDataInLotsForUsStocks` | US stock sizes in lots instead of shares. | not implemented | not used | PLUMBING | The size unit of every quote depends on it; server 220 MARKET_DATA_VOLUMES_IN_SHARES (Tape). |
| `ApiSettingsConfig.showAdvancedOrderRejectInUi` | true: advanced order reject messages appear in the Gateway window instead of on the socket. | not implemented | not used | ADD | Gateway check: "Order reject details go to the Gateway window; Keel cannot show them". Low value. |
| `ApiSettingsConfig.rejectMessagesAboveMaxRate` | false: messages above the rate are paced; true: rejected at once (error 100; 3 times ends the session). | not implemented | not used | PLUMBING | The send queue's caution depends on it. |
| `ApiSettingsConfig.maintainConnectionOnIncorrectFields` | Keep the connection when a request has incorrectly formatted fields. | not implemented | not used | PLUMBING | disconnect-on-invalid-format.md. |
| `ApiSettingsConfig.compatibilityModeNasdaqStocks` | "ISLAND" accepted for NASDAQ stocks. | not implemented | not used | PLUMBING | memory-allocation.md says IB Gateway has no such setting and NASDAQ may need ISLAND there; conflicts with the field existing. |
| `ApiSettingsConfig.sendInstrumentTimezone` | Time zone of returned historical times: "instrument", "operator" or "utc". | not implemented | not used | PLUMBING | Every bar and fill timestamp depends on it; historical-date-format.md. |
| `ApiSettingsConfig.sendForexDataInCompatibilityMode` | FX rates as integers. | not implemented | not used | SKIP-scope | Forex. |
| `ApiSettingsConfig.maintainAndResubmitOrdersOnReconnect` | Orders received while connectivity is lost are saved and resubmitted when it returns (on by default); deleted if TWS closes. | not implemented; Tape refuses new orders during 1100 instead | FS §1 line 25 (lost-connection notice) | ADD | The notice should say whether an order sent during an outage would be held and sent later by Gateway. intelligent-order-resubmission.md. |
| `ApiSettingsConfig.historicalDataMaxSize` | "Maximum data size for historical bars. Supports 1, 4, 16". Unit not documented. | not implemented | not used | PLUMBING | |
| `ApiSettingsConfig.autoReportNettingEventContractTrades` | Net event contract trades. | not implemented | not used | SKIP-scope | Event contracts. |
| `ApiSettingsConfig.optionExerciseRequestType` | "How options should behave when exercised." Values not documented. | not implemented | not used | HOLD | Relevant to exercise actions on option rows; read and record. |
| `ApiSettingsConfig.allowLocalhostOnly` | Only localhost may connect; trustedIPs ignored when true. | not implemented | not used | ADD | Explains 502 when Keel and Gateway are on different machines. Low value. |
| `ApiSettingsConfig.trustedIPs` | IP addresses allowed to connect. | not implemented | not used | SKIP | allowLocalhostOnly says enough; no need to show addresses. |
| `ApiPrecautionsConfig` | 10 bypass flags of Global Configuration › API › Precautions. | not implemented | not used | ADD | Review sheet and Gateway check: what Gateway will block or warn about. |
| `ApiPrecautionsConfig.bypassOrderPrecautions` | true: all order precautions bypassed, orders sent without warning. | not implemented | IBF M5 / FS §8 review sheet | ADD | If false, Gateway's size and price precautions may stop Keel orders (163). Show in the Gateway check. |
| `ApiPrecautionsConfig.bypassBondWarning` | Bond warnings. | not implemented | not used | SKIP-scope | Bonds. |
| `ApiPrecautionsConfig.bypassNegativeYieldConfirmation` | Negative yield to worst. | not implemented | not used | SKIP-scope | Bonds. |
| `ApiPrecautionsConfig.bypassCalledBondWarning` | Called bonds. | not implemented | not used | SKIP-scope | Bonds. |
| `ApiPrecautionsConfig.bypassSameActionPairTradeWarning` | Same-action combos submitted without warning. | not implemented | not used | HOLD | A long straddle combo has two BUY legs: test whether it trips this on Gateway. |
| `ApiPrecautionsConfig.bypassFlaggedAccountsWarning` | Warnings against flagged accounts. | not implemented | not used | SKIP | Not documented what a flagged account is. |
| `ApiPrecautionsConfig.bypassPriceBasedVolatilityWarning` | Order submitted despite volatility concerns. | not implemented | not used | HOLD | When it triggers is not documented. |
| `ApiPrecautionsConfig.bypassRedirectOrderWarning` | Direct-routed orders submitted without warning. | not implemented. observed: with it off, IB refused directly routed orders with 10329 (ARCHITECTURE 282-284) | not used | HOLD | Test whether the EARLY venue (IB-SESSIONS row 4) counts as a direct route. |
| `ApiPrecautionsConfig.bypassNoOverfillProtection` | Waive the no-overfill-protection warning. | not implemented | not used | HOLD | Destinations not documented. |
| `ApiPrecautionsConfig.bypassRouteMarketableToBBO` | Orders route to designated exchanges regardless of the BBO. | not implemented | not used | SKIP | Keel routes SMART. |
| `OrdersConfig` | smartRouting. | not implemented | not used | ADD | |
| `OrdersSmartRoutingConfig` | seekPriceImprovement, preOpenReroute, doNotRouteToDarkPools, defaultAlgorithm ("SMART", "SMART MaxRebate", "SMART PreferRebate", "SMART PreferFill", "SMART MaxFill", "SMART Primary", "SMART VRebate", "SMART VLowFee", "SMART DarkOnly"). | not implemented | not used | ADD | Settings › Trading, read-only: "IB Gateway routes SMART orders with: price improvement on, dark pools allowed". Medium value. |
| `OrdersSmartRoutingConfig.preOpenReroute` | Route pre-open orders before the open (major-exchange stocks via SMART). | not implemented | not used | ADD | Explains where a pre-open order rests. |
| `OrdersSmartRoutingConfig.doNotRouteToDarkPools` | Do not route through IB's dark pool. | not implemented | not used | ADD | Shown with the other routing defaults. |
| `setting:api-precautions-page` | tws-settings/order-precautions.md lists nine boxes, including "Bypass US Stocks market data in shares warning", which has no field in ApiPrecautionsConfig; the proto has bypassFlaggedAccountsWarning and bypassRouteMarketableToBBO, which the page does not list. | not implemented | not used | PLUMBING | Official pages disagree. |

### Gateway configuration (change)

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `UpdateConfigRequest` | updateConfigProtoBuf: changes settings. Refused while Read-Only API is on. setting-management.md: supported sections are Orders, Precautions and API settings. Server 221 (Tape). | not implemented (id UPDATE_CONFIG 109 only) | not used (CAP 2.12 NEW (3) "Fix buttons") | HOLD | Never change Gateway settings silently: only from an explicit button that names the setting, after a confirmation. Untested on Gateway. |
| `UpdateConfigRequest.reqId` | Request id. | not implemented | not used | PLUMBING | |
| `UpdateConfigRequest.lockAndExit` | Lock and Exit settings to change. | not implemented | not used | HOLD | setting-management.md does not list Lock and Exit among supported updates: may be refused. |
| `UpdateConfigRequest.messages` | Message settings to change. | not implemented | not used | HOLD | Not among the supported sections. |
| `UpdateConfigRequest.api` | API settings and precautions to change. | not implemented | not used | HOLD | Candidates: prepareDailyPnL, exposeTradingScheduleToApi. Never readOnlyApi (it must be turned off by hand). |
| `UpdateConfigRequest.orders` | Order settings to change. | not implemented | not used | HOLD | |
| `UpdateConfigRequest.acceptedWarnings` | Warnings the client accepts with the change. | not implemented | not used | HOLD | Accepting warnings must be the user's act. |
| `UpdateConfigRequest.resetAPIOrderSequence` | true: reset the order id sequence to 0. | not implemented | not used | SKIP | Risky (duplicate ids, 103); do it in Gateway if ever (2146 suggests when). |
| `UpdateConfigResponse` | status, message, changedFields, errors, warnings. | not implemented (id 111 only) | not used | HOLD | |
| `UpdateConfigResponse.reqId` | Request id. | not implemented | not used | PLUMBING | |
| `UpdateConfigResponse.status` | Status (documented as "Current status of the order", a copy). | not implemented | not used | HOLD | Values not documented. |
| `UpdateConfigResponse.message` | Human-readable summary of what changed. | not implemented | not used | HOLD | |
| `UpdateConfigResponse.changedFields` | Fields that were changed. | not implemented | not used | HOLD | |
| `UpdateConfigResponse.errors` | Proto paths that failed. | not implemented | not used | HOLD | |
| `UpdateConfigResponse.warnings` | UpdateConfigWarning list. | not implemented | not used | HOLD | |
| `UpdateConfigWarning` | messageId, title, message. | not implemented | not used | HOLD | |

### Display groups

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `QueryDisplayGroupsRequest` | Lists the TWS colour-grouping window groups (ids 1 to 7). | not implemented | not used | SKIP | The pages describe TWS windows only; IB Gateway has no windows. Gateway's answer is untested. |
| `DisplayGroupList` | One-time answer: visible group ids separated by a bar character, most used first. | not implemented | not used | SKIP | |
| `SubscribeToGroupEventsRequest` | Follow the contract selected in one TWS group. | not implemented | not used | SKIP | |
| `DisplayGroupUpdated` | contractInfo: none, "conId@exchange", or combo. | not implemented | not used | SKIP | |
| `UnsubscribeFromGroupEventsRequest` | Stop following. | not implemented | not used | SKIP | |
| `UpdateDisplayGroupRequest` | Set the contract shown by a TWS group; no answer unless an error. | not implemented | not used | SKIP | |

### Financial advisor

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `FARequest` | requestFA(faDataType): 1 groups, 3 account aliases (profiles 2 retired: 585). | not implemented | not used | SKIP-scope | Advisor. |
| `ReceiveFA` | faDataType and XML. | not implemented | not used | SKIP-scope | |
| `FAReplace` | replaceFA(reqId, faDataType 1, xml); affects TWS, Client Portal and Web API orders too. | not implemented | not used | SKIP-scope | 10230 when called before saving ends. |
| `ReplaceFAEnd` | reqId and text. | not implemented | not used | SKIP-scope | |

### Verification and server logging

| Key | What IB gives | Tape 1.3.0 | Keel design | Verdict | Notes |
|---|---|---|---|---|---|
| `VerifyRequest` | apiName and apiVersion: third-party API verification. | not implemented | not used | SKIP-scope | For vendors registered with IB. |
| `VerifyMessageRequest` | apiData. | not implemented | not used | SKIP-scope | |
| `VerifyMessageApi` | apiData from IB. | not implemented | not used | SKIP-scope | |
| `VerifyCompleted` | isSuccessful, errorText. | not implemented | not used | SKIP-scope | |
| `SetServerLogLevelRequest` | logLevel: "Internal use". | not implemented | not used | SKIP | Internal. |

## What this area adds to the design

1. Gateway check in Settings › Connection, read-only (`ConfigRequest` / `ConfigResponse`, `ApiSettingsConfig`, `ApiPrecautionsConfig`, `LockAndExitConfig`). One read at each connect gives plain-language lines: "Read-Only API is on: Keel can show but not trade"; "Day P&L needs 'Prepare portfolio PnL data'"; "Trading schedule: today and tomorrow only (holidays beyond tomorrow unknown)"; "Gateway restarts daily at 11:45 PM" or "logs off at 11:45 PM: log in again each day"; "Orders sent during an outage are held and resubmitted by Gateway"; "Gateway precautions apply to API orders". Spares the user from guessing why a figure is empty or an order is refused. Needs server version 219 (TWS API 10.44); untested on IB Gateway.
2. Read-Only API known at connect (`ApiSettingsConfig.readOnlyApi`, fallback `err:321`): a "View only" badge beside PAPER / LIVE, Buy / Sell disabled with the Gateway box to untick, before the first refusal. Needs server 219 for the read; 321 works on any version.
3. Gateway-to-IBKR link as a lost connection (`err:1100`, `err:2110`, then `err:1101` / `err:1102`): the sticky notice and "Frozen" marks also when the socket is up but IBKR is unreachable; the reconnect notice says whether quotes had to be re-requested (1101) or nothing was lost (1102). No subscription.
4. Daily restart time from Gateway (`LockAndExitConfig`): the nightly log entry and the connection page use the user's real time and type instead of a fixed 11:45 PM; a "logoff" setting is called out because it needs a manual login every day.
5. Margin warning in the bell (`err:2148`): IB's own margin warning text, under Needs action. Tape drops it as an info code. Text format unknown.
6. Competing session (`err:10197`) and username advice (`conn:one-session-per-username`): "Live data is going to your other session"; "Logging in to Client Portal with this username stops IB Gateway from reconnecting on its own after the nightly reset". No subscription.
7. Available funds (`AccountSummaryTags.AvailableFunds`) in the margin outlook and review sheet: what IB checks a new position against. Already requested by Tape, never shown.
8. Margin outlook completions: `acct:PostExpirationMargin` beside the designed PostExpirationExcess, and `acct:DayTradesRemainingT+1` to T+4 beside DayTradesRemaining ("1 today, 2 tomorrow"), hidden when -1.
9. Account freshness (`acct:AccountReady`): dim the header with "IB is resetting account values" while it is false.
10. Trading schedule exposure (`ApiSettingsConfig.exposeTradingScheduleToApi`): the session label, replay calendar and holiday marks depend on it; the Gateway check names it.
11. Plain-language connection failures (`err:502`, `err:326`, `err:1300`, `ApiSettingsConfig.allowLocalhostOnly`, `conn:two-factor`): first-run and reconnect help in Settings › Connection: Gateway not running or API off, client id taken, port changed (with the new port), approve the weekly login in IB Key.
12. Order notices quoted from IB (`err:399`, `err:404`, `err:10147`, `err:10148`, `err:163`, `err:10329`): "Held by IB until 9:30", "IB is locating shares to borrow", "IB no longer has this order", "blocked by a Gateway precaution". No subscription.
13. Market data permission states (`err:10089`, `err:10090`, `err:10091`, `err:10186`): Settings › Market data and the option chain say which part is not licensed for the API.
14. IB's own time on notices (`ErrorMessage.errorTime`, server 194; `CurrentTimeInMillis`, server 197): stamps such as "IBKR link lost at 21:58:04" and a clock-offset line in Settings › Connection.
15. SMART routing defaults (`OrdersSmartRoutingConfig`): a read-only line in Settings › Trading (price improvement, pre-open reroute, dark pools, default algorithm). Server 219.
16. Master client id (`ApiSettingsConfig.masterClientId`) and client id (`conn:client-id`) on the connection page, to explain whose order updates Keel receives.
17. Settled cash ladder (`acct:SettledCashByDate`): tooltip on Cash, mainly for a cash account. Documented 2026-10-29.
18. Small additions: `AccountSummaryTags.AccruedCash` / `acct:AccruedCash` (interest accrued this month), `acct:NetDividend`, `AccountSummaryTags.EquityWithLoanValue`, `err:2149`, `ApiSettingsConfig.bulkDataTimeout`, `ApiSettingsConfig.showAdvancedOrderRejectInUi`, farm codes `err:2103` / `err:2105` / `err:2157` as the third layer of the connection page.

## What must be corrected

1. IB-FEATURES.md line 41. Wrong: "the nightly Gateway restart at 11:45 PM" (a fixed time). Right: the restart or logoff time is each user's Gateway setting, readable through `ConfigResponse.lockAndExit` (autoLogoffTime "HH:MM", autoLogoffPeriod AM / PM, autoLogoffType "logoff" or "restart"); Gateway may be set to log off rather than restart. Evidence: tws-api/protobuf/lock-and-exit-config.md; tws-api/doc/tws-settings/daily-weekly-reauthentication.md.
2. FEATURE-SPEC.md line 38. Wrong: "maintenance margin" offered as a position column as if IB supplied it. Right: no position or P&L message carries margin (`PortfolioValue`, `Position`, `PnLSingle` fields); a per-position figure needs one what-if closing order per position and must be labelled as Keel's estimate, as IB-FEATURES.md line 53 and IB-CAPABILITIES.md line 282 already say. Evidence: tws-api/protobuf/portfolio-value.md, position.md, pn-l-single.md.
3. IB-CAPABILITIES.md line 51. Wrong: "Tape received a fraction" for Cushion. Right: Tape assumes a fraction (calc.ts line 246 multiplies by 100); its commit 5f1468e (2026-10-14) says the live test "was not run against IB". The scale is still unverified; the official text says "percentage". Evidence: Tape git show 5f1468e; tws-api/ref/account-summary-tags.md.
4. IB-CAPABILITIES.md line 52. Wrong: what the `$LEDGER` summary tags return is "(unverified for this request)". Right: a paper Gateway answered reqAccountSummary with tags `$LEDGER-Currency`, `$LEDGER-CashBalance`, `$LEDGER-TotalCashBalance`, `$LEDGER-AccruedCash`, `$LEDGER-StockMarketValue`, `$LEDGER-OptionMarketValue`, `$LEDGER-FutureOptionValue`, `$LEDGER-FuturesPNL`, `$LEDGER-NetLiquidationByCurrency` (recorded 2026-10-04, server 193). Evidence: Tape src/main/ib/tws/__fixtures__/gateway-193.json.
5. IB-CAPABILITIES.md line 44 and line 443. Wrong: "Tape offers v176..193" and "handshake v176..193; protobuf from 201 is not implemented". Right: Tape 1.3.0 offers server versions 176 to 228 and speaks protobuf from 201 (frames with 4-byte ids, requests moved per group 203 to 213). Evidence: Tape src/main/ib/tws/messageIds.ts lines 9-15; docs/ARCHITECTURE.md lines 468-485.
6. IB-CAPABILITIES.md line 359. Wrong: Fix buttons through `updateConfigProtoBuf` for, among others, "auto restart". Right: setting-management.md names only Orders, Precautions and API settings as supported for updates, so a Lock and Exit change may be refused although `UpdateConfigRequest` has a lockAndExit field; and any change must be an explicit user act after a confirmation. Evidence: tws-api/doc/setting-management.md; tws-api/protobuf/update-config-request.md.
7. IB-CAPABILITIES.md line 41 (and line 431). Incomplete: "Codes Tape has seen that are not in the table: 462, 10063, 10167, 10255". Right: add 10168, 10349, 10378 and 10379, which Tape also handles or recorded and which are absent from the 528-code table. Evidence: extracts/error-codes.tsv; Tape src/main/market/quotes.ts line 103, src/main/ib/errorCodes.ts line 23, docs/ARCHITECTURE.md lines 263-268.

## Observed by Tape on a real Gateway

1. A live account answered no `Leverage` tag to reqAccountSummary; it sends `Leverage-S` (0.89 = GrossPositionValue-S / NetLiquidation-S) with the account updates (October 2026). Tape src/main/ib/account.ts line 22; commit cea74bb.
2. Paper accounts send StockMarketValue, OptionMarketValue and ExchangeRate only as `$LEDGER-` keys, one row per currency plus BASE; only BASE is the account total. docs/ARCHITECTURE.md line 1836; account.ts lines 74-80.
3. `updateAccountTime` arrived as "10:19" (hours and minutes, no date or zone), not an epoch value. gateway-193.json (paper, 2026-10-04).
4. The handshake's connection time arrived as "20261004 11:59:03 China Standard Time", in the operator's zone. gateway-193.json.
5. 2100 "API client has been unsubscribed from account data." followed an account-updates round. gateway-193.json.
6. Read-Only API shows up as 321 with "Read-Only" in the text; at the handshake it refuses reqCompletedOrders with reqId -1. docs/ARCHITECTURE.md lines 101-108; connection.ts line 84.
7. 2110 is what a socket that connects during an outage hears; it never hears that outage's 1100. docs/ARCHITECTURE.md lines 81-85.
8. A Gateway that hangs keeps its local socket open (the kernel answers TCP keepalives), so only an unanswered reqCurrentTime shows it. docs/ARCHITECTURE.md lines 85-90.
9. managedAccounts can come after nextValidId; without it 2 s later Tape asks again. docs/ARCHITECTURE.md lines 70-74.
10. IB Gateway's Live / Paper switch on one port shows up as a different managedAccounts list on unchanged connection parameters. docs/ARCHITECTURE.md lines 115-117.
11. Farm notices arrive at every handshake (2104, 2106, 2107, 2158), and 2119 "farm is connecting" precedes 2104 on first use of usfarm and usopt. gateway-193.json.
12. 162 can carry "Trading TWS session is connected from a different IP address" for history and head-timestamp requests. gateway-193.json.
13. 354 is not always final: SPX answered 354 and half a second later delayed data with 10167 on the same line. docs/ARCHITECTURE.md lines 888-889.
14. During a competing session (10197) lines stay open; some lines requested during it later resumed without a close tick. docs/ARCHITECTURE.md lines 708, 825-826.
15. 399 carried "Warning: Your order will not be placed at the exchange until 2026-10-05 09:30:00 US/Eastern." for an order placed outside hours (paper). gateway-193.json.
16. With "Bypass Redirect Order warning for Stock API orders" off, IB refused directly routed orders with 10329. docs/ARCHITECTURE.md lines 282-284.
17. Every SMART + includeEarly what-if on the live account got 10378 "EARLY order is not supported." (2026-12-08). docs/ARCHITECTURE.md lines 258-268.
18. 462 refused a modify that added includeOvernight and TIF changes to or from GTD / OPG; 105 refused a venue change. docs/ARCHITECTURE.md lines 290-291.
19. IB ignores outside RTH for IOC, FOK and OPG with 2109 (paper). docs/ARCHITECTURE.md lines 280-281.
20. Tape keeps its own message rate at 45 per second (IB allows 50) and halves it for 10 s after error 100; this is Tape's design, no 100 is recorded in its notes. docs/ARCHITECTURE.md lines 492-495.
21. Every subscription ends with the socket; after each handshake and after 1101 all requests are issued again. src/main/ib/account.ts line 267; docs/ARCHITECTURE.md lines 70-71, 707.

## Conflicts and open questions

Official text against observed behaviour (the observation, made on a real Gateway on the stated date, is the stronger evidence):
- `AccountUpdateTime.timeStamp`: proto page says epoch timestamp; Tape recorded "10:19". Which zone the time is in is untested.
- `AccountSummaryTags.Leverage`: documented as a summary tag; a live account did not answer it.
- Codes 10167, 10168, 10349, 10378, 10379, 462, 10063, 10255 are used by real Gateways but absent from the official table; 2186 / 2187 are documented for delayed fallback but Tape never recorded them.

Official pages against each other:
- Summary tag spelling: summary.md PreviousEquityWithLoanValue, RegTEquity, RegTMargin; ref/account-summary-tags.md PreviousDayEquityWithLoanValue, ReqTEquity, ReqTMargin. The account updates page uses PreviousDayEquityWithLoanValue and RegTEquity / RegTMargin. Which spelling Gateway accepts in a request is untested.
- PnLSingle unrealized / realized: guide says "since inception", proto says current day. This decides whether "today's realized" per position can come from reqPnLSingle.
- PortfolioValue.unrealizedPNL: guide "daily", proto "current day's trading session".
- Weekly re-login: "starts on every Monday" (daily-weekly-reauthentication.md) against "after the nightly server reset on Saturday night" (download-tws.md).
- setting-management.md says OrdersConfig holds "precautionary limits"; the proto has only smartRouting there. It names Orders, Precautions and API settings as supported, but ConfigResponse and UpdateConfigRequest also carry lockAndExit and messages.
- order-precautions.md lists a "US Stocks market data in shares" bypass that has no ApiPrecautionsConfig field.
- memory-allocation.md says IB Gateway has no "Send ISLAND for NASDAQ" setting; ApiSettingsConfig has compatibilityModeNasdaqStocks.
- models.md: ledgerAndNLV both "light-weight request" and "false to cancel"; a separate CancelAccountUpdatesMulti exists.
- messages.md gives errorCode, errorMsg and advancedOrderRejectJson the description of errorTime; MessageConfig.id and UpdateConfigResponse.status carry descriptions copied from order fields.

Untested:
- Whether IB Gateway answers ConfigRequest at all, and what it returns for Lock and Exit (Gateway's settings window differs from TWS's).
- Whether UpdateConfigRequest can change Lock and Exit, and whether changes apply to every connected client.
- Cushion scale (fraction or percentage); HighestSeverity scale; AccountType, TradingType-S and LookAheadNextChange formats; whether Full* values ever differ from the plain ones on a US stock and option account.
- When IB's daily P&L (reqPnL, reqPnLSingle) resets under 23-hour trading, against IB-SESSIONS.md line 129 (trade date rolls at 20:00 ET). The P&L reset follows a TWS setting (instrument-specific by default, pnl.md).
- errorTime unit (seconds or milliseconds) and the content of advancedOrderRejectJson.
- Which messages carry closed-today rows when sendZeroPositionsForTodayOnly is on.
- Whether display-group requests get any answer from IB Gateway (the pages only describe TWS windows; IB-CAPABILITIES.md line 45 states "TWS only" as fact without a source).
- Whether a long straddle combo trips bypassSameActionPairTradeWarning, and whether the EARLY venue counts as a direct route for bypassRedirectOrderWarning (10329).
- What 2148 margin warnings look like, and whether AccountReady=false is ever sent during the nightly reset.
- Whether account, position and P&L subscriptions survive a 1101 (only market data is documented as lost); Tape re-issues all of them anyway.
