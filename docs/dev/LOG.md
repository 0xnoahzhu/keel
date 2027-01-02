# The log

Keel writes down what happened, so that a fault can be explained afterwards. Rule 20 of `RULES.md`: nothing fails in silence, and a new command, field of an order or message of IB Gateway gets its line together with it. The interface is `Sources/KeelDomain/Log/`, the writer and the reader are `Sources/KeelStorage/Log/`.

## 1. The files

- `logs/keel-2026-12-23.jsonl` in Keel's root folder: one JSON object in each line, one file for each calendar day of New York. Only the person can open the folder. The sample day has no log of its own.
- `logs/run-<run>.running`: a copy of Keel runs, or ended without saying so.
- `data/log-accounts.json`: which invented number stands for which account. It is outside `logs/`, survives Reset Keel, **and must stay out of every export**.
- Kept: 30 days, and at most 500 MB for everything in `logs/`, what others put aside there too. The oldest day goes first. What a running copy holds open is never deleted, by age, size or Reset Keel.

A line:

```json
{"time":"2026-12-23T10:00:01.250-05:00","run":"9f3a01c7","n":2,"up":1.25,"broker":"paper","kind":"do","event":"close","fields":{"what":"sheet"}}
```

| Key | |
|---|---|
| `time` | The clock of the Mac, in New York time with its offset. |
| `run` | A random number for each start of Keel. |
| `n` | Counts the lines of a run. A gap is a missing line. The head of a file has 0. |
| `up` | Seconds since the start; nobody can set this clock. |
| `broker` | `none`, `simulated`, `paper`, `live`. |
| `kind`, `event`, `fields` | See section 3. `fields` is missing when there are none. |
| `keel` | Keel's own time, only when it differs from `time` by more than a second (the sample day). |

A file can end in half a line, after an end by force or on a full disk. Readers skip it; the next line begins on a new one.

## 2. Writing a line

```swift
let writer = LogWriter(rootDirectory: root)     // main.swift, before anything else
let log = writer.log                            // a KeelLog; hand it on. The default everywhere is .silent
let disk = try DiskStore(rootDirectory: root, logWriter: writer)   // so that Reset Keel goes through the writer
log.setBroker(.simulated)
log.setKeelClock(clock)                         // must not use the log itself
writer.whenItCannotBeWritten { trouble in … }   // once in a run, on the writer's thread: the one notice
writer.end(why: "quit")                         // the last thing Keel does
```

| Call | For |
|---|---|
| `write(kind, event, fields)` | A line. `press`, `do`, `order`, `fault` and `mark` are in the file when the call returns; the others a moment later. `atOnce: true` for the message of an order before its bytes leave. |
| `write(…, atMostPerMinute: 10, per: name)` | Something that could come without end. Without it 1,000 a minute for each kind and event; `order`, `in`, `out`, `mark` and `log` have no limit. |
| `count(kind, event, of: contract.id, fields)` | Prices, books, prints, profit and loss. One line for each subject and five minutes (`A103`; a line a minute was most of a day's log): `of`, `count`, `from`, `to`, `first`, `last`. Without `to` it came once; without `last` the last one was the same as the first. |
| `writeWhenChanged(kind, event, of: name, fields)` | Repeated values, or why an alert is not measured. Written when `fields` differ from the last ones; `unchanged` says how often they did not. |
| `attempt("save the lists") { try … }` | Instead of `try?`, with `await` too. A cancelled task has no line. |
| `failed("what", error)`, `missed("what", fields)` | A `catch`; a `guard … else { return }` or `default: break` that should not happen. |
| `nextNumber()` | The number of an order's thread (`order`) or of a question (`question`). |
| `learn(.account(x))`, `learn(.gateway(host))` | As soon as they are known, before anything is written about them. |
| `cleaned(text)` | For whoever keeps a file of its own. |

Fields are a literal: `["order": 17, "symbol": contract.symbol, "limit": order.limitPrice, "side": order.side]`. A `nil` is left out. `LogFields(contract:)` gives `symbol`, and `contract` for an option. An enum with texts needs `extension X: LogWritable {}`. Values of several types inside another value need `as LogFields`. Bytes that nobody can read are `LogValue.bytes`.

A call costs the caller about 1 microsecond when it counts and about 10 when it writes at once (optimized; three times as much in a debug build). When a caller had to wait longer than 5 milliseconds three times in a row, all callers only hand over for the rest of the run (`log` `hand-over`); the thread writes the lines within moments.

`writer.whenWritten([.fault]) { line in … }` tells of a line after it is written, on the writer's thread; do not wait for the log there. `writer.beforeReset { … }` is for whoever holds a file open in `logs/`. `writer.unfinishedRuns` names the runs that did not end in order. `writer.usage()` has size and days for Settings.

## 3. Kinds

Keys that mean the same everywhere, because the reader looks for them:

- `order` (number of Keel's own thread), `orderId`, `permId`, `parentId`, `group`: an order. `question`: a question to IBKR.
- `symbol`, `contract`, `symbols`, `of`: what it is about. `account`: an account number, as it is.
- `tradeDate`: in every line about an order, a fill, candles or an alert (`TradeDate` can stand in a field).
- `result` (`done`, `refused`, `opened`), `why`, `took` (a `Duration`), `error` (`LogFields(error:)`).

| Kind | One example call |
|---|---|
| `app` | `log.write(.app, "started", ["part": "window", "took": time])` |
| `press` | `log.write(.press, "click", ["window": "main", "in": "sheet", "control": name, "x": 10, "y": 20])` |
| `do` | `log.write(.do, "close-position", ["symbol": "NVDA", "result": "refused", "why": "locked"])` |
| `view` | `log.write(.view, "interval", ["from": BarInterval.minute5, "to": BarInterval.day1, "by": "person"])` |
| `broker` | `log.write(.broker, "historicalBars", ["symbol": "NVDA", "for": "chart", "took": time, "bars": 390])`; prices: `log.count(.broker, "quote", of: contract.id, ["last": 184.35])` |
| `order` | `log.write(.order, "sent", ["order": n, "orderId": id, "symbol": "NVDA", "tradeDate": day])` |
| `state` | `log.writeWhenChanged(.state, "position", of: contract.id, ["quantity": 100, "price": 184.35, "age": 2.5])` |
| `alert` | `log.writeWhenChanged(.alert, "not-measured", of: alert.id, ["symbol": "NVDA", "why": "outside its hours"])` |
| `data` | `log.write(.data, "read", ["file": "watchlists", "lists": 3])` |
| `fault` | `log.write(.fault, "positions-differ", ["symbol": "NVDA", "before": 100, "after": 90])` |
| `in` | `log.write(.in, "orderStatus", ["connection": 1, "orderId": 41, "status": "Filled"])` |
| `out` | `log.write(.out, "placeOrder", ["connection": 1, "orderId": 41], atOnce: true)` |
| `question` | `log.write(.question, "asked", ["question": n, "request": 9001, "for": "chart", "symbol": "NVDA"])` |
| `line` | `log.write(.line, "opened", ["symbol": "NVDA", "for": "list", "used": 41, "budget": 100])` |
| `gateway` | `log.write(.gateway, "connecting", ["attempt": 1, "port": port, "isThisMac": true])` |
| `error` | `log.write(.error, "2106", ["code": 2106, "text": text, "request": 9001, "madeOfIt": "note"])` |
| `mark` | `log.write(.mark, "problem", ["sentence": sentence])` |

`fault` lines that Keel writes by itself: `error` and `missed` (`what`, `at` = file and line, `error`; an error that says only that the connection was gone or that nobody answered is `gateway` `unanswered` with the same fields, `A99`), `too-much` (a day above 15 MB, with the bytes of each kind).

`log` is the log about itself: `head` (first line of each file: `form`, `why` = `start`, `day`, `reset`, `missing` or `again`, `version`, `commit`, `macOS`, `language`, `timeZone`, `began`, `unfinished`), `end` (the run ended in order: `why`, `ran`), `clock-set` (`by`, `before`), `time-zone` (`from`, `to`), `left-out` and `dropped` (lines that are missing, and how many), `hand-over` (`waited`, `times`), `again` (it can be written again: `lost`, `error`).

### What the app writes (A52)

The log travels with the disk store: `DiskStore.log`, `KeelStore.log`, `MarketHub.log`. Without a `LogWriter` it is silent, as in every test that asks for none.

- **`app`**: `opened` (`lastRunEnded`), `run-without-an-end` (`of`), `started` and `not-started` for each `part` of the start (`kept-files`, `store`, `windows`, and after them `broker`: the first connection), `ready` (the windows stand), `load` every five minutes (`memoryMB`, `percentOfACore`), `sleep`, `wake`, `screens`, `screens-off`, `screens-on`, `in-front`, `behind`, `store-closed`, `quit`; `lock` (`why`), `unlock`, `wrong-pin` (`inARow`, `waitSeconds`).
- **`press`**: `click`, `double-click`, `right-click`, `key`, `key-held`, `typing`. `KeelPressLog` sees an event in `sendEvent` and `performKeyEquivalent` of every window class; a new window class that keeps an event for itself calls `KeelPressLog.shared.saw(event, in: self)` first. `name` and `part` are there only when the text is one of Keel's own (`Localizable.strings`), `symbol` when a word of the row is a symbol Keel knows. On the lock, and in Settings while a new PIN is asked for, every key is only `typing`.
- **`do`**: a function that a person or Keel can call has a `LoggedAct` at its head:

```swift
let act = LoggedAct(log, "remove-symbol", ["symbol": symbol]); defer { act.end() }
guard isOpen else { return act.no("isOpen") }       // refused, and why
await act.attempt("remove a symbol") { try … }      // an error makes it a refused one
```

  A function that throws says `LoggedAct(…, canThrow: true)` and `act.done()` before it returns; without it the act counts as refused by an error. Not for functions that run by themselves with every quote. `command` is the command of the menu bar, the palette or a key. **A `press` with no `do`, `view` or `order` behind it did nothing.**
- **`view`**: `KeelStore.logView` compares what stands on the screen after every change, whoever made it. A new part of the screen needs one line in `viewInLog`. `zoom`, `chartPart` and `olderCandles` say `by`: a `person` or `Keel`. Never a name that was typed: lists by `id`.
- **`broker`**: `LoggedBroker` writes every call with `for` (who asked: `BrokerAsker.$name.withValue("chart") { … }`), `took`, and the result or the `error`; `BrokerEventHub` every event, prices counted by contract and five minutes. A broker that takes on another protocol than `KeelBroker` needs it in the wrapper too. From the simulated IBKR: `sim-matched`, `sim-line-taken-away`, `sim-candle`.
- **`order`**: `OrderThreads`: `opened`, `typed`, `understood`, `discarded`, `review-opened`, `preview`, `confirm` (both with everything that the sheet showed, the quote and its `age`), `review-closed`, `placing`, `changing`, `cancelling`, `exercising`, `sent`, `refused` (`by`), `status`, `fill`, `fill-corrected`, `cancelled`, `change-refused`, `cancel-refused`, `no-answer`, `answer-came`, `parked-change-in-force` (a change that waited in the drafts was thrown away, because IBKR now shows the order as the change wanted it), `written-down` (`id`: the name of the order is on the disk, in `config/unanswered-orders.json`, before its bytes leave; when the disk refuses, `data` `not-written` says so and the order leaves all the same), `no-word` (IBKR has not said anything about it in the time for an answer; `isWrittenDown`). A price that goes along with the market is not `understood` again. The first status of a new order often comes before the answer; it is known by its contract, side, quantity, type and limit. `order` 0 is something without an order that Keel knows.
- **`state`**: `KeelStore.logState(why:)`: `connection`, `account`, `position`, `order`, `price` (every symbol on the screen, `age` in seconds since its last message), `alert`. `diluted-cost` (`A58`): what became of the diluted cost of a stock, `number` or why there is none, with the sum of the trades and the shares held.
- **`do` `sound`**: the opened app was asked for a sound (`cue`). `result` is `begins`, `one-with-the-last` (it still sounded, or fills within a second) or `gives-way` (two more serious ones were heard), `took` the time until the audio device was called. Without a device, or with a file that cannot be read, there is one `fault` `missed` or `error` in a run and Keel goes on (A63).
- **`alert`**: `measured`, `not-measured` (when the reason changes), `sounded`, `crossed-in-silence`, `armed-again`, `ended`, `told` (which ways it took, and `leftOut` with the reason of each other). Made and changed is `keep-alert` (`do`, with the condition, its `level` and `values`), deleted `delete-alert`.
- **`data`**: `read`, `written`, `not-read`, `not-written`, `absent`, `damaged`, `left-alone`, `imported`, `not-imported`, `not-loaded`, `refused`, `candles-thrown-away`, `candles-corrected`, `candles-named-again` (a series whose trade dates an older Keel had kept without their sessions, once), `history-silent`, `kept-fills` (`new`, `changed`: fills written to the history as they came, only the counts, `A247`), `markets-apart` (once: the alerts of the simulated market went to their own place).
- **`fault`**: `positions-differ` (after an outage), `fills-differ` (an order that Keel sent in this run), `no-start`, `unknown-icon` (`icon`; once for a name: a notice or a preview named an icon that `KeelIcon` does not know).

**The first connection (G04).** Each try is one line `broker` `connect`, with `took` and the `error` of a refusal. What Keel made of it is `app` `started` or `not-started` with `part` `broker`. A connection that was lost is `broker` `connection` with `state` `reconnecting`.

**Another account (A49).** `change-account` (`do`, from `KeelStore.logAccountChange`) has `from`, `to`, `by` (`person` or `gateway`) and `result`: `waits` (an order has no answer yet), `done`, `refused` (`why`). `late-answer-dropped` (`broker`, from `logLateAnswer`) is a message or an answer that belongs to an account that is not on show. With the account go its drafts (`discarded`) and its review (`review-closed`). `no-answer` comes from `logOrderWithoutAnswer(id:isChange:)`.

`form` is 1. It changes when a reader of today could no longer read the file.

## 4. What does not stand in it

`LogCleaner` decides it for every key, event and text, whoever hands it over. Keys are read as words: `orderNote` and `order-note` are `order` and `note`. A yes or no may stand in every field (`hasPin`).

| A key with the word | Is written as |
|---|---|
| `pin`, `pincode`, `passcode`, `password`, `secret`, `salt`, `verifier`, `token`, `credential`, also `derivedKey`, `checkValue` | `(hidden)`, a number too |
| `note`, `headline`, `article`, `bulletin`, `typed`, `characters`, `pattern`, `query`, `search`, `comment`, `memo`, and `text` of a `press` | `(hidden)`; a whole number under `…Id`, `…Count`, `…Length` stays. `typed` of an `order` stays. |
| `host`, `hostname`, `address`, `ip`, `gatewayName`, and `name` of a `gateway` | `gateway` |
| `account` | an invented number for each word with four digits or more |
| `customer`, `submitter`, `model`, `modelCode`, `accountName`, `accountAlias` | the same, and `(hidden)` when there is no number in it |

In every text, wherever it stands: account numbers (the forms of IBKR, and all that were learned) become an invented one with the same letters in front, `DU0000000` for the first on paper; a masked number (`U•••1234`, which still has four digits of the real one) the invented one too; addresses of the internet, names in `.local` and learned names become `gateway`; the home folder becomes `~`. A number that already looks invented stays, so the account of the simulated market keeps its own. Orders, positions and amounts do stand in the log.

What it cannot see: a note or a headline handed over under a key that does not say so, for example `text`. **Name the key for what it holds.**

## 5. Asking it

```sh
cd ~/Library/Application\ Support/Keel/logs
jq -c 'select(.kind == "fault")' keel-2026-12-23.jsonl                                  # what went wrong
jq -c 'select(.fields.order == 17 or .fields.orderId == "41")' keel-2026-12-23.jsonl    # one order
jq -c 'select(.kind == "press" or .kind == "do" or .kind == "view")' keel-2026-12-23.jsonl   # what the person did
jq -c 'select(.fields.symbol == "NVDA" and .kind != "broker")' keel-2026-12-23.jsonl    # one symbol
jq -c 'select(.time > "2026-12-23T10:31" and .time < "2026-12-23T10:33")' keel-2026-12-23.jsonl
```

`jq` stops at half a line; `jq -cR 'fromjson? | select(…)'` goes on behind it.

In a test:

```swift
let reader = LogReader(rootDirectory: root)
reader.lines(run: writer.run, order: 17).map(\.event)
reader.lines(kind: .alert, event: "not-measured").last?["why"]?.text
reader.lines(symbol: "NVDA")
```

`writer.writeWhatWaits()` first, when a line is not written at once. A test on a busy computer gives the writer `LogLimits(longestWait: .seconds(60))`, or it may hand over.

## 6. IB Gateway (A53)

`IBClient` writes what goes over the wire after it was decoded; the frames below it are only counted. The line `gateway` `traffic`, every ten minutes and at the end of a connection, has both numbers: `framesIn` equals `messagesIn`, and `framesOut` equals `messagesOut`, when no message is missing. `skipped` are those that could not be read.

| Kind and events | What they say |
|---|---|
| `out` name of the message | In full, with `connection`, `question` and the fields that are set. The line of an order is in the file before its bytes leave. If it cannot be written, the order leaves all the same. What Keel repeats by itself (open orders every few seconds, the time) is counted. |
| `in` name of the message | In full: session, settings, orders, statuses, fills, commissions, errors. A repetition with the same content is not written again (`unchanged`). Everything else is counted for each request and five minutes, with the first and the last. |
| `in` `accountValue`, `accountSummary` | One line for each round and `account`: `values`, and `changed` with those that changed. |
| `in` `historicalData`, contracts, option parameters | One line for each answer: number, first, last. |
| `in` `unknown`, `unreadable` | A message Keel does not know, at most ten a minute; one that cannot be read, with its number, its length and its first 64 bytes. |
| `question` `asked` `waiting` `sent` `answered` `refused` `given-up` `too-late` `dropped` `open` `slower` | One number, `question`, from the asker (`for`) to the answer. `waiting` names the `limit`. What has been open for more than ten seconds is named every ten seconds; a market data line that has sent nothing yet, after a minute, every ten minutes. The list of the open orders is no answer to a cancellation. |
| `question` `one-time-quotes` | A118. One line for a round of one-time quotes, at most one in ten seconds: how many were `asked`, `answered`, `refused` and left `without-answer`, how long it `took`, the `first` and the `last` contract. Their messages have no lines of their own; a refusal stands under `error`, and all of them are in the last minutes. |
| `question` `slower` `asked-again` | After an error 100 (A82): `before` and `after` in messages a second, `timesInSession`, and `forTheSession` when the full rate does not come back before the session ends. A second later `asked-again` names the reading questions that leave once more; nothing that changes anything is among them. |
| `question` `counts-all-history` | IBKR refused a larger candle with 162 for its pace: from then on every question counts toward the 60 of ten minutes. In `gateway` `traffic`: `historyTowardLimit`, `largerHistory` and `largerHistoryAnswered` of the last ten minutes, and `countsAllHistory`. |
| `line` `opened` `waits` `got-one` `renewed` `taken-away` `closed` `stands-still` | The market data lines and who needs them, with `used` and `budget`. |
| `gateway` `account-wanted` `account-shown` `account-not-reached` | The change of the account (A49): from `account-shown` on every line is about that one. |
| `gateway` `market` `choice` | Which market this run was opened with (the simulated one only in a hidden copy), whether there is an address, whether it views only and whether it was forced to (`H02`, `A112`); and each change in Settings: whether there is an address, the switch, whether it was written, whether Keel is still connected to the former address. `left-for-another-address`: the person pressed `Connect` there. |
| `gateway` `opening` `connecting` `connected` `lost` `coming-back` `still-away` `recovered` `ibkr-lost` `ibkr-back` `farm` `heartbeat-missed` `asked-whether-there` `silence-judged` `lines-checked` | The connection. `isThisMac` and the port, never the address. `systemError` of `lost` is the kind and the number of the error the system ended the connection with (`posix 54`), when there was one (A121). `lastMessage` is the moment from which an outage counts; `asked-whether-there` (A99) is the heartbeat out of its turn, with `why`: `silence`, or a question that ran out of time. `silence-judged` (A246) says what became of it five seconds later: `result` `lost`, `asked-again` or `there` (only when it was asked more than once), `asked` (how often), `sinceStandstill` (seconds since Keel was last held up by this Mac, 0 while it is), `late` (how much too late the five seconds ended), and what the system counted on the socket since the question: `bytesArrived`, `packetsArrived`, `bytesResent`. Bytes without a message are Keel's own delay; none at all, with bytes sent again, is the network or the Gateway. `ibkr-back` says why the lines were asked for again after a 1102: `brokeOffAReplay`, or `priceFarmBroke` (A250: a price farm broke during the outage or up to ten seconds before it; the Gateway then says "data maintained" and sends no bid, ask or last any more). `lines-checked` (A250) comes a minute after lines were kept, `why` `1102`, or after a price farm came back without an outage, `why` `2104`: `result` `alive`, or `asked-again` when none of the `watched` lines (those with a price in the five minutes before) had one since. |
| `gateway` `view-only` `not-paper` `no-connection` | H01. Keel's own switch: `wanted`, `before`, `now`, `forced`. A list with an account that is no paper account ends the connection; the line has only how many names it had. Why an attempt to connect failed: `problem` (the name of a `GatewayProblem`), and `isFinal` when no attempt follows by itself. |
| `error` its number, `taken` | The number, the text, what it belonged to, what the classifier made of it. No trades in a stretch of the exchange `EARLY` (162) are an answer: the question ends as `answered` with `why`, and there is no `error` (A121); `taken` says which branch for orders took it. |
| `order` `status` `not-understood` `unknown` `held-back` `refused` `cancel-refused` `not-sent` `of-another-account` `fill-of-another-account` `no-answer` | What `IBOrderRegistry` made of a message: `from`, `to`, `by` (the message), and `result`: told to the app or not. |
| `gateway` `read-only-off` | A115. The Read-Only API was switched off in IB Gateway while Keel was connected. It is asked for every 30 seconds while it is on. |
| `order` `kept-back` | H01. A message that would have placed, changed, cancelled or exercised something, and did not leave because Keel may only read. |
| `data` `early-hours`, `line` `changes-exchange` `stays-on-smart` | The Early hour and weekends (A57). A question about the exchange `EARLY` names it as `exchange`. |
| `data` `number-of-another-contract` | H01. IBKR answered a contract number with another instrument; Keel asks once more without the number. |
| `data` `option-asked-again` `strikes-without-answer` | A113. IBKR did not name an exact option in time and is asked once more; so many strikes of an expiry stayed without an answer twice. |
| `data` `no-prices` `prices-again` | A115. In regular hours no price came for any symbol for a minute, `since` and with how many `lines`; and `after` how long the next one came. |
| `data` `candles` | A chart's answer: `came`, `used`, `first`, `last`, `holes`, `firstHole`. |

`LoggedOrders` in `Tests/KeelIBTests` gives the order messages of a log to `IBOrderRegistry` once more and shows each order after each message. **A whole session is not played back into `IBClient`**: the numbers of the requests, the turns they wait for and the streams that are only counted are not the same a second time.

## 7. The last minutes, a hang, a problem (A53)

`logs/last-<run>-0.bin` and `-1.bin` take turns at 32 MB: every message, cleaned and encoded again (`IBMessageCleaner`), and for the simulated broker its events. What came in two seconds is packed and written together (A103), so an end by force loses two seconds at most. `LastMinutes` copies them to `logs/aside/<time>-<reason>/` when the person notes a problem (`noted`), an order or a cancel is refused (`order-refused`, `cancel-refused`) or gets no answer (`order-without-answer`), a `fault` is written (`fault`), the connection is lost (`connection-lost`), Keel hangs (`hang`), and at a start after a run without an end (`unfinished`). The same reason counts once in ten minutes, but for `noted` and `hang`. At most five folders and 200 MB stay: the oldest goes first, what the person noted last.

A file begins with `KEELMIN2` (`KEELMIN1` before A103). Each message, all numbers little-endian: length of the rest (4 bytes), microseconds since 1970 (8), direction (1: 1 in, 2 out, 3 event), form (1: 0 the bytes of the frame without its length, 1 JSON, 2 several messages packed: the length of the whole in 4 bytes, then raw DEFLATE of messages in this same form), connection (2), server version (2), content.

`HangWatch` asks the main thread once a second. `app` `hangs` after 0.5 s, with the last `press` or `do` before it; after 3 s the last minutes and a `sample.txt`, at most three a day; `hung` with `took` when Keel answers again. `sample.txt` is Keel's own (`MainThreadStack`, A126): it stops the main thread for a moment up to a hundred times, 10 ms apart, as long as the hang lasts, and writes down the functions it was in, first the most frequent place from the inside to the outside, then all of them as a tree, at most 200 lines. `sampled` has the `folder` and the number of `looks`; `not-sampled` says `why` (or has the `error` of the file). No other program is started, so macOS has nothing to ask, wherever Keel stands. `mac-report` names a report in `~/Library/Logs/DiagnosticReports` that is new after a run without an end, without the name of the Mac that macOS puts into some of them.

Help › Note a Problem… writes `mark` `problem` with the `sentence`, and `state` `problem`, and puts the last minutes aside with pictures of the windows, in which dots stand for the numbers of all accounts, also where the window masks them. Save and Export… makes one zip in Downloads: seven days, `aside`, the reports, `About.txt`. Nothing is sent.

## 8. The script

```sh
python3 docs/dev/log.py ~/Library/Application\ Support/Keel runs
python3 docs/dev/log.py "Keel Log Dec 4.zip" order 41 --run 1a2b3c4d
python3 docs/dev/log.py "Keel Log Dec 4.zip" symbol NVDA --kind order,data
python3 docs/dev/log.py "Keel Log Dec 4.zip" minute 2026-12-04T13:40 2
python3 docs/dev/log.py "Keel Log Dec 4.zip" last noted AAPL      # the last minutes, decoded
```
