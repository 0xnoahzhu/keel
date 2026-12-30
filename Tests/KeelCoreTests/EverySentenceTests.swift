import Foundation
import KeelDomain
import KeelSimulate
import Testing
@testable import KeelCore

/// A81: every sentence that Swift writes in English stands in the tables too, so that a Chinese reader sees it in Chinese (rule 16).
@Suite("Every sentence that Swift writes")
struct EverySentenceTests {
    private static let gap: UInt8 = 1

    /// One text in quotation marks, with a gap where a value goes in.
    private struct Written {
        let file: String
        let line: Int
        let text: String
        let code: String
    }

    // MARK: Reading Swift

    /// Of the simulated market only what its broker says: the rest are headlines and names of companies.
    private static func files(in targets: [String]) throws -> [(name: String, source: String)] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources").standardizedFileURL
        return try targets.flatMap { target -> [(name: String, source: String)] in
            let folder = root.appending(path: target)
            let all = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
            return try all.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
                .filter { target != "KeelSimulate" || ["SimulatedBroker.swift", "SimulatedOrderMatcher.swift"].contains($0.lastPathComponent) }
                .map { (String($0.path.dropFirst(folder.path.count + 1)), try String(contentsOf: $0, encoding: .utf8)) }
        }
    }

    /// The texts of a source file, those inside the gaps of another text included. Comments and patterns are passed over.
    private static func texts(in code: [UInt8]) -> [(at: Int, text: String)] {
        let quote = UInt8(ascii: "\""), back = UInt8(ascii: "\\"), slash = UInt8(ascii: "/"), hash = UInt8(ascii: "#")
        let open = UInt8(ascii: "("), close = UInt8(ascii: ")"), newline = UInt8(ascii: "\n")
        var found: [(at: Int, text: String)] = []
        func at(_ index: Int) -> UInt8 { index < code.count ? code[index] : newline }

        /// Reads the text that begins behind the quotation mark at `start`; gives the place behind its end.
        func text(from start: Int) -> Int {
            var index = start, bytes: [UInt8] = []
            while index < code.count, code[index] != quote {
                guard code[index] == back else { bytes.append(code[index]); index += 1; continue }
                switch at(index + 1) {
                case open:
                    bytes.append(gap)
                    index = gapEnd(from: index + 2)
                case UInt8(ascii: "u"):
                    let end = code[index...].firstIndex(of: UInt8(ascii: "}")) ?? index
                    let number = String(decoding: code[(index + 3)..<end], as: UTF8.self)
                    bytes += UInt32(number, radix: 16).flatMap(Unicode.Scalar.init).map { Array(String($0).utf8) } ?? []
                    index = end + 1
                case UInt8(ascii: "n"): bytes.append(newline); index += 2
                default: bytes.append(at(index + 1)); index += 2
                }
            }
            found.append((start, String(decoding: bytes, as: UTF8.self)))
            return index + 1
        }

        func gapEnd(from start: Int) -> Int {
            var index = start, depth = 1
            while index < code.count, depth > 0 {
                switch code[index] {
                case quote: index = text(from: index + 1); continue
                case open: depth += 1
                case close: depth -= 1
                default: break
                }
                index += 1
            }
            return index
        }

        var index = 0
        while index < code.count {
            if code[index] == slash, at(index + 1) == slash {
                index = code[index...].firstIndex(of: newline) ?? code.count
            } else if code[index] == hash, at(index + 1) == slash {
                index += 2
                while index < code.count, code[index] != newline, !(code[index] == slash && at(index + 1) == hash) { index += 1 }
            } else if code[index] == quote, at(index + 1) == quote, at(index + 2) == quote {
                index += 3
                while index < code.count, !(code[index] == quote && at(index + 1) == quote && at(index + 2) == quote) { index += 1 }
                index += 3
            } else if code[index] == quote {
                index = text(from: index + 1)
            } else {
                index += 1
            }
        }
        return found
    }

    /// What a person reads: it begins with a capital letter or a value and has three words or more. The words of the log, of a failed
    /// precondition and of a value that the model refuses are for the person who repairs Keel.
    private static func sentences(in targets: [String]) throws -> [Written] {
        let repairWords = ["log.", "act.no", "act.attempt", "fatalError", "precondition", "assertion", "throw .invalid", "DecodingError"]
        return try files(in: targets).flatMap { file, source -> [Written] in
            let code = Array(source.utf8)
            return texts(in: code).compactMap { found in
                guard let first = found.text.unicodeScalars.first, first.value == UInt32(gap) || ("A"..."Z").contains(first) else { return nil }
                let words = found.text.split { " \u{1}\n".contains($0) }.map { $0.trimmingCharacters(in: .punctuationCharacters) }
                guard words.count(where: { $0.count > 1 && $0.dropFirst().allSatisfy { ($0.isLowercase && $0.isASCII) || $0 == "\u{2019}" } }) > 2 else { return nil }
                let start = code[..<found.at].lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? 0
                let end = code[found.at...].firstIndex(of: UInt8(ascii: "\n")) ?? code.count
                let line = String(decoding: code[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                guard line.contains("invalidOrderRequest(") || !repairWords.contains(where: line.contains) else { return nil }
                return Written(file: file, line: code[..<start].count { $0 == UInt8(ascii: "\n") } + 1, text: found.text, code: line)
            }
        }
    }

    // MARK: Finding a Text in the Table

    private struct Shape {
        let pieces: [[UInt8]]
        let whole: [UInt8]

        init(_ text: String) {
            whole = Array(text.utf8)
            pieces = whole.split(separator: EverySentenceTests.gap, omittingEmptySubsequences: false).map(Array.init)
        }

        /// `other` is this text with something in each gap.
        func fits(_ other: [UInt8]) -> Bool {
            guard pieces.count > 1 else { return whole == other }
            guard let first = pieces.first, let last = pieces.last, other.count >= whole.count, other.starts(with: first),
                  other.suffix(last.count).elementsEqual(last) else { return false }
            var from = first.count
            let end = other.count - last.count
            for piece in pieces.dropFirst().dropLast() {
                from += 1
                while from + piece.count <= end, !other[from..<(from + piece.count)].elementsEqual(piece) { from += 1 }
                guard from + piece.count <= end else { return false }
                from += piece.count
            }
            return from < end
        }
    }

    private struct Table {
        let exact: Set<[UInt8]>
        let shapes: [Shape]

        init() {
            shapes = Localizer.allKeys(for: .english).map { key in
                Shape(Localizer.english.string(key).replacing(#/%(?:\d\$)?[@d]|\{\w+\}/#, with: "\u{1}").replacing("%%", with: "%"))
            }
            exact = Set(shapes.map(\.whole))
        }

        /// The table has this text, or both are the same sentence with words in it that change.
        func has(_ text: String) -> Bool {
            let mine = Shape(text)
            if exact.contains(mine.whole) { return true }
            return shapes.contains { shape in
                mine.fits(shape.whole) || (shape.whole.count > 8 && shape.whole.contains { (97...122).contains($0) } && shape.fits(mine.whole))
            }
        }

        /// The whole text, or each of its sentences and parts.
        func covers(_ text: String) -> Bool {
            let text = text.trimmingCharacters(in: .whitespaces)
            if has(text) || has(text + ".") { return true }
            let parts = TradingPhrases.sentences(of: text).flatMap { $0.components(separatedBy: "\n") }.flatMap { $0.components(separatedBy: " \u{00B7} ") }
            return parts.count > 1 && parts.allSatisfy { part in
                let part = part.trimmingCharacters(in: .whitespaces)
                return part.count(where: \.isLowercase) < 4 || has(part) || (part.hasSuffix(".") && has(String(part.dropLast())))
            }
        }
    }

    @Test("Each stands in the table, or in the list of those that nobody is shown in this form")
    func everySentence() throws {
        let table = Table()
        let known = Set(Self.notShownLikeThis.split(separator: "\n").map(String.init))
        var used: Set<String> = []
        for sentence in try Self.sentences(in: ["KeelDomain", "KeelCore", "KeelIB", "KeelSimulate"]) where !sentence.text.hasPrefix("Silent: ") && !table.covers(sentence.text) {
            let written = sentence.text.replacing("\u{1}", with: "\u{2026}").trimmingCharacters(in: .whitespaces)
            used.insert(written)
            #expect(known.contains(written), "\(sentence.file) \(sentence.line): \(written)")
        }
        #expect(known.subtracting(used).isEmpty, "The list names sentences that Swift no longer writes")
    }

    @Test("A sentence that is taken from the table in English and kept is found again in Chinese")
    func keptByKey() throws {
        let phrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Date(timeIntervalSince1970: 1_796_400_000))
        var keys: Set<String> = []
        for (_, source) in try Self.files(in: ["KeelCore"]) {
            for match in source.matches(of: #/(?:Localizer\.english\.(?:string|format)\(|detail: )"([a-z]+\.[^"\\]+)"/#) { keys.insert(String(match.1)) }
        }
        #expect(keys.isSuperset(of: ["start.question.unknown", "start.question.notKept", "cancel.fact.accountChanged"]))
        for key in keys.sorted() where !key.hasPrefix("notifications.text.") && key != "peek.news.marketTag" {
            let english = Localizer.english.string(key).replacing("%@", with: "NVDA")
            let chinese = phrases.line(english)
            #expect(chinese.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }, "\(key): \(chinese)")
            #expect(chinese == Localizer(language: .simplifiedChinese).string(key).replacing("%@", with: "NVDA"), "\(key)")
        }
    }

    // MARK: What the Reading Found (words that no line of the table alone could mend)

    private static let chinese = Localizer(language: .simplifiedChinese)
    private static let eastern = "\u{7F8E}\u{4E1C}"   // Eastern Time

    @Test("Moments, distances and counts are Chinese from the first to the last word", arguments: [
        ("Dec 18 9:31 AM", "12\u{6708}18\u{65E5} 9:31 AM"),
        ("Mon 4:00 AM ET", "\u{5468}\u{4E00}\u{7F8E}\u{4E1C} 4:00 AM"),
        ("Dec 18 9:31 AM ET", "12\u{6708}18\u{65E5}\u{7F8E}\u{4E1C} 9:31 AM"),
        ("1:40:00 PM ET", "\u{7F8E}\u{4E1C} 1:40:00 PM"),
        ("Last above the stop", "\u{6700}\u{65B0}\u{4EF7}\u{9AD8}\u{4E8E}\u{6B62}\u{635F}\u{4EF7}"),
        ("Last below the limit", "\u{6700}\u{65B0}\u{4EF7}\u{4F4E}\u{4E8E}\u{9650}\u{4EF7}"),
        ("0.35 above the limit, on Dec 3", "12\u{6708}3\u{65E5}\u{6BD4}\u{9650}\u{4EF7}\u{9AD8} 0.35"),
        ("No shares \u{00B7} 2 option positions", "\u{65E0}\u{80A1}\u{7968}\u{6301}\u{4ED3} \u{00B7} 2 \u{4E2A}\u{671F}\u{6743}\u{6301}\u{4ED3}")
    ])
    func moments(_ english: String, _ expected: String) {
        let phrases = TradingPhrases(localizer: Self.chinese, today: TradeDate(year: 2026, month: 12, day: 4))
        #expect(phrases.line(english) == expected)
    }

    @Test("No sentence is half translated", arguments: [
        "Previewing leaves it as it is.", "Cost at the cancel", "Proceeds at the cancel", "Cost at the refusal",
        "Proceeds at the refusal",
        "Also before the open, 4:00 to 9:25 AM (paused from 9:25 to 9:30 AM), and until 8:00 PM ET.",
        "SMART combination orders do not take All or None.",
        "Waits until 11:00 AM ET, then every trading day from 9:30 AM to 4:00 PM ET.",
        "Enter a stop price above zero.", "Enter a new stop above zero.", "Enter a trigger price above zero.", "Type a time such as 3:45 PM.",
        "Cancelled with its entry order", "Exercise quantity must be at least 1 contract.", "Cancelling", "Sending"
    ])
    func wholeSentences(_ english: String) {
        let shown = TradingPhrases(localizer: Self.chinese, today: TradeDate(year: 2026, month: 12, day: 4)).line(english)
        #expect(shown.firstMatch(of: #/[a-z]{2,}| ET/#) == nil, "\(shown)")
    }

    @Test("While the market is closed the toolbar writes Eastern Time as every other line does")
    func toolbarWhileClosed() throws {
        let closed = try #require((0..<1_440).lazy.map { Date(timeIntervalSince1970: 1_798_200_000 + Double($0) * 300) }
            .first { SessionSchedule.usEquities.sessionInfo(at: $0).kind == .closed })
        let shown = PhraseBook(localizer: Self.chinese).toolbarSessionStatus(at: closed)
        #expect(shown.contains(Self.eastern) && !shown.contains("ET"), "\(shown)")
        #expect(PhraseBook.english.toolbarSessionStatus(at: closed).hasSuffix(" ET"))
    }

    @Test("A state and a notice of an alert write when it can sound again in Chinese, and lists with Chinese marks")
    func alerts() {
        let engine = EngineText(localizer: Self.chinese, now: Date(timeIntervalSince1970: 1_796_400_000))
        let status = engine.alertStatus("Not again today \u{00B7} from Mon 4:00 AM ET")
        #expect(status.contains("\u{5468}\u{4E00}" + Self.eastern) && !status.contains("ET"), "\(status)")
        for body in ["185.02 at 1:53 PM ET. Can sound again from Mon 4:00 AM ET.", "Last 185.02 at 1:53 PM ET. Can sound again from Mon 4:00 AM ET."] {
            let item = NotificationItem(
                id: "a", timestamp: Date(timeIntervalSince1970: 1_796_400_000), kind: .priceAlert, symbol: "NVDA", title: "NVDA rises above 185.00", body: body
            )
            let shown = engine.body(of: item)
            #expect(shown.contains("\u{5468}\u{4E00}" + Self.eastern) && !shown.contains("ET") && !shown.contains("Last"), "\(shown)")
        }
        #expect(Self.chinese.list(["AAPL", "TSLA"]) == "AAPL\u{3001}TSLA" && Self.chinese.sentenceList(["a", "b"]) == "a\u{FF1B}b")
        #expect(Localizer.english.list(["AAPL", "TSLA"]) == "AAPL, TSLA" && Localizer.english.sentenceList(["a", "b"]) == "a; b")
    }

    @Test("A limit beside a trigger says which way the price has to go, a limit beside a stop that it has to come back", arguments: [OrderSide.buy, .sell])
    func limitBesideTrigger(_ side: OrderSide) throws {
        let phrases = TradingPhrases(localizer: Self.chinese, today: TradeDate(year: 2026, month: 12, day: 4))
        let far = side == .buy ? "under the trigger 184.00: after the trigger it fills only if the price falls further, to 183.00."
            : "above the trigger 184.00: after the trigger it fills only if the price rises further, to 185.00."
        let limit = side == .buy ? 183.0 : 185.0
        for (type, says) in [(OrderMenuEntryId.limitIfTouched, far), (.stopLimit, "only if the price comes back to")] {
            let isStop = type == .stopLimit
            let draft = OrderDraft(
                contract: try .stock("NVDA"), side: side, orderType: isStop ? "STP LMT" : "LIT", quantity: 100, limitPrice: limit,
                stopPrice: isStop ? 184 : nil, triggerPrice: isStop ? nil : 184
            )
            let texts = OrderDescriber.warnings(draft, quoteAtReview: nil).map(\.text)
            let warning = try #require(texts.first { $0.contains(says) }, "\(texts)")
            #expect(phrases.text(warning) != warning)
        }
    }

    @Test("What a working order waits for is Chinese from the first to the last word, at every hour and for every state")
    func waitingOrders() throws {
        let price = OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 600)
        func order(
            _ type: String = "STP", tif: TimeInForce = .gtc, option: Bool = false, after: String? = nil, conditions: [OrderConditionSpec] = [], unshown: Bool = false,
            cancels: Bool = false, status: IBOrderStatus = .preSubmitted, held: String? = nil, reason: String? = nil
        ) throws -> Order {
            try Order(
                orderId: 7, accountId: AccountNumber(written: "DU0000000"), contract: try TradingFixture.nvda(), side: .sell, orderType: type, totalQuantity: 100,
                limitPrice: type.hasPrefix("LMT") || type == "LOC" ? 190 : nil, auxPrice: type == "STP" ? 172 : nil, tif: tif, goodAfterTime: after,
                conditions: conditions, hasUnshownCondition: unshown, conditionsCancelOrder: cancels, status: status, whyHeld: held, rejectReason: reason
            )
        }
        let orders = try [
            order(held: "child"), order(held: "child,trigger"), order("MKT", held: "child,trigger"), order(held: "trigger"), order("MKT", held: "trigger"),
            order(held: "locate"), order(held: "locate,trigger"), order(held: "child,condition"), order(held: "condition"), order(unshown: true, held: "condition"),
            order(after: "11:00 AM", held: "goodaftertime"), order(held: "goodaftertime"), order(held: "somethingelse"), order(status: .pendingSubmit),
            order("LMT", conditions: [price]), order("LMT", conditions: [price, price], cancels: true), order(unshown: true), order(after: "11:00 AM"),
            order("MOC", tif: .day), order("LOC", tif: .day), order("MKT", tif: .opg), order("LMT", tif: .opg), order("MKT", tif: .day), order("LMT"), order(),
            order(status: .pendingCancel), order(status: .submitted), order("LMT", status: .inactive)
        ]
        // Wednesday 3 AM, 9:45 AM, 5 PM and 8:30 PM, and Saturday noon.
        let day = TradeDate(year: 2026, month: 12, day: 2)
        let moments = [180, 585, 1_020, 1_230].map { day.easternDate(minuteOfDay: $0) } + [day.addingCalendarDays(3).easternDate(minuteOfDay: 720)]
        var seen: Set<String> = []
        for now in moments {
            let phrases = TradingPhrases(localizer: Self.chinese, now: now)
            for order in orders {
                let state = OrderDescriber.describe(order, context: OrderDescriptionContext(quote: TradingFixture.quote(), now: now)).stateNote
                for english in [order.waitingReason(now: now)?.text, state, order.status.displayLabel].compactMap({ $0 }) where seen.insert(english).inserted {
                    let shown = phrases.line(english)
                    let left = shown.matches(of: #/[A-Za-z]{2,}/#).map { String($0.output) }.filter { !["IB", "IBKR", "Keel", "AM", "PM", "SPY"].contains($0) }
                    #expect(left.isEmpty, "\(english) => \(shown)")
                    #expect(shown.firstMatch(of: #/[\u{4E00}-\u{9FFF}] [\u{4E00}-\u{9FFF}]/#) == nil, "\(english) => \(shown)")
                }
            }
        }
        // An order that starts at a time: when it starts, and what follows.
        var starts: Set<String> = []
        for now in moments {
            let phrases = TradingPhrases(localizer: Self.chinese, now: now)
            for (tif, hours) in [TimeInForce.day, .gtc].flatMap({ tif in TradingHoursChoice.allCases.map { (tif, $0) } }) {
                let draft = OrderDraft(
                    contract: try TradingFixture.nvda(), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 180, tif: tif, tradingHours: hours,
                    goodAfterTime: "11:00 AM"
                )
                let english = OrderDescriber.timing(of: draft, schedule: .usEquities, now: now).sentence
                guard starts.insert(english).inserted else { continue }
                let shown = phrases.text(english)
                #expect(shown.firstMatch(of: #/[a-z]{2,}| ET|\u{7F8E}\u{4E1C} \u{7F8E}\u{4E1C}/#) == nil, "\(english) => \(shown)")
            }
        }
        #expect(starts.contains { $0.hasPrefix("Waits until 11:00 AM ET, then every trading day") }, "\(starts.sorted())")
        for start in ["Waits for the entry to fill;", "Waits for Monday", "Waits until 11:00 AM", "Waits for the closing auction", "Waits for the opening auction", "Held at IB until"] {
            #expect(seen.contains { $0.hasPrefix(start) }, "\(start): \(seen.sorted())")
        }
    }

    @Test("What an order or a page says when IBKR or Keel refuses is Chinese, with the code in front of it and without")
    func refusals() throws {
        let phrases = TradingPhrases(localizer: Self.chinese, today: TradeDate(year: 2026, month: 12, day: 4))
        let paper = AccountNumber(written: "DU0000000"), live = CanonicalMarket.liveAccountId
        let errors: [BrokerError] = [
            .orderNotFound(id: "12"), .articleNotFound(providerCode: "12", articleId: "34"), .scannerNotFound(code: "12"),
            .anotherAccount(paper), .accountNotReachable(paper), .anotherAccount(live), .accountNotReachable(live), .changeUnconfirmed(id: "12"), .foreignClientOrderCannotModifyOrSingleCancel(orderId: "12", clientId: 1),
            .gatewayError(code: 2_105, message: "The history of IBKR does not answer at the moment."),
            .gatewayError(code: 321, message: "An index has no trades stream."),
            .gatewayError(code: 0, message: "Historical trading schedule is not available."),
            .gatewayError(code: 0, message: "Historical volatility data is not available.")
        ] + GatewayProblem.allCases.map { BrokerError.gatewayProblem($0) }
        for error in errors {
            let shown = phrases.line(error.description)
            let left = shown.matches(of: #/[A-Za-z]{2,}/#).map { String($0.output) }.filter { !["IB", "IBKR", "Gateway", "Keel", "macOS", "DU", "ID", "App"].contains($0) }
            #expect(left.isEmpty, "\(error.description) => \(shown)")
        }
    }

    @Test("The time on the bar of the day and the hours of its parts are Chinese, in English as before")
    @MainActor
    func barOfTheDay() async throws {
        try await TradingStoreFixture.run { store, _ in
            let engine = store.replayEngine
            let english = engine.timelineViewModel(), chinese = engine.timelineViewModel(localizer: Self.chinese)
            #expect(english.timeLabelET.hasSuffix(" ET"))
            #expect(chinese.timeLabelET == "\(Self.eastern) \(english.timeLabelET.dropLast(3))")
            #expect(english.sessionBands.count > 2 && english.sessionBands.allSatisfy { $0.tooltip.hasSuffix("\($0.timeRangeText) ET") })
            #expect(chinese.sessionBands.allSatisfy { $0.tooltip.hasSuffix("\(Self.eastern) \($0.timeRangeText)") }, "\(chinese.sessionBands.map(\.tooltip))")
        }
    }

    /// Sentences that reach nobody as they stand, with why. A new sentence belongs into the tables, not here.
    private static let notShownLikeThis = [
        // Why an order of cash quantity is set aside: written to the log and never shown (IBOrderMapper.swift, A230).
        """
        Cash-quantity orders are not supported.
        """,
        // The date in the head of an answer of GitHub, read and never shown (ReleaseUpdate.swift, A192).
        """
        EEE, dd MMM yyyy HH:mm:ss zzz
        """,
        // Read in the notices that an earlier Keel stored, and written nowhere (A116, A201).
        """
        IB Gateway nightly restart
        IB Gateway daily restart
        IB Gateway connection lost
        View only: the Read-Only API is on in IB Gateway. Orders cannot be sent, changed or cancelled.
        IB Gateway did not answer in time.
        IB Gateway refused the connection.
        IB Gateway ended the connection at once.
        IB Gateway named no account.
        IB Gateway has no connection to IBKR’s servers.
        IB Gateway has not sent the positions yet. Nothing was sent.
        IB Gateway has not sent the orders yet. Nothing was sent.
        No IB Gateway is signed in to
        """,
        // The form of a date in an answer of the internet, for the formatter that reads it (A192).
        """
        EEE, dd MMM yyyy HH:mm:ss zzz
        """,
        // Half a sentence: the whole one, with what follows, has a key of its own.
        """
        Need additional market data permissions
        If your order is not immediately executable,
        If this happens, you will not receive a fill
        This is a control designed to ensure that we comply with our regulatory obligations
        The first time
        Buy back all
        Change the alert on
        Cost at the
        Last 5 trading days
        Make an alert on
        Nobody is signed in to
        Only a long option can be exercised. You are short … …:
        Open the option chain
        Proceeds at the
        Regular or Extended hours
        Review position sizing in Portfolio or hedge on the chart.
        Shares to borrow
        Waiting for the IB preview
        While Keel was closed
        While the connection was down
        While this account was not signed in
        Working now, and
        … Choose Regular hours for ….
        … Choose Regular or Extended hours for a bracket.
        … Choose … for … … order.
        """,
        // The kinds of alert: the window, the list and the bell name them by the key of the kind.
        """
        Bounces From Low
        Breaks Today’s High
        Breaks Today’s Low
        Can sound again from ….
        Crosses Previous Close
        Delta of … goes beyond
        Down More Than
        IB documents this; Keel has not seen it work yet.
        Implied volatility of … falls below
        Implied volatility of … rises above
        Index … cannot carry an alert.
        Loses More Than Today
        My account’s P&L today falls below
        My account’s P&L today rises above
        My margin cushion falls below
        My … P&L falls below
        My … P&L rises above
        My … position loses more than
        No count for this kind.
        No count: bars carry no sizes. Keel watches IB’s live ask size.
        No count: bars carry no sizes. Keel watches IB’s live bid size.
        No count: the preview has trade prices only. IB keeps ask history too, so the app could count it.
        No count: the preview has trade prices only. IB keeps bid history too, so the app could count it.
        Not watched while Keel was closed.
        Once a Trading Day
        Pulls Back From High
        Sounds again after ….
        Turn Itself Off
        Up More Than
        Volume only grows during a trading day.
        When a Bar Closes
        … ask falls below
        … ask size passes
        … bid rises above
        … bid size passes
        … is down more than
        … is up more than
        … midpoint falls below
        … midpoint rises above
        …’s turnover today passes
        …’s volume today passes
        """,
        // Help of the account figures: the page and the preview take it from keys of their own.
        """
        Day trades left
        IB is resetting account values
        """,
        // Found again by its parts, or by a longer sentence, in words that change.
        """
        ET · weekend Friday 8:00 PM–Sunday 9:00 PM · Mon–Fri: Early 8:00–9:00 PM the evening before · overnight 9:00 PM–4:00 AM · pre-market 4:00–9:30 AM · regular 9:30 AM–4:00 PM · after-hours 4:00–8:00 PM
        This fill at … … ET belongs to the trade date …
        Underlying … is …% from the … strike with …: after-hours moves can flip exercise or assignment.
        """,
        // Two that a screen says in words of its own.
        """
        No market data line is free.
        The new PIN entries do not match.
        … Cancelled before that: order ….
        """,
        // The rows of a review that no window shows, and a line of the log.
        """
        Keel is in front
        … % … the last price (…)
        """,
        // Words of IBKR: they stay as IBKR wrote them, in every language.
        """
        Cancel attempted when order is not in a cancellable state.
        Connectivity between IBKR and Trader Workstation has been lost.
        Connectivity between IBKR and Trader Workstation has been restored - data maintained.
        HMDS data farm connection is OK:ushmds
        HMDS data farm connection is broken:ushmds
        Historical Market Data Service error message:Trading TWS session is connected from a different IP address
        Market data farm connection is OK:usfarm
        Market data farm connection is OK:usopt
        Market data farm connection is broken:usfarm
        Market data farm connection is broken:usopt
        No data of type
        No historical market data
        Order Canceled - reason:
        Order Event Warning: Attribute 'Outside Regular Trading Hours' is ignored based on the order type and destination.
        Order rejected - reason:
        OrderId 4102 that needs to be cancelled cannot be cancelled.
        Requested market data requires additional subscription for API. Displaying delayed market data for … (10089).
        Sec-def data farm connection is OK:secdefil
        Sec-def data farm connection is broken:secdefil
        What-if margin preview is not supported for combination orders on this Gateway version (360).
        """,
        // Lines of the log of the connection, and an error that is told in the words of a problem of IB Gateway.
        """
        No price of … yet.
        The earnings scan of … did not end.
        IBKR refused larger candles for their pace
        Keel's own ceiling for larger candles at once
        IBKR's servers are away
        Keel may only read
        Unsupported server version …
        """,
        // A value that is refused before a person could have chosen it: a fault of the program or of the answer of IB.
        """
        IB schedule interval end '…' precedes start '…'.
        Invalid Gregorian calendar date …-…-….
        Invalid US ticker symbol: ….
        Invalid account identifier: …
        Invalid bar size: …
        Invalid option contract specification: …
        Malformed IB schedule timestamp '…'.
        Price increment must be finite and positive (got …).
        Symbol must not be empty.
        Unrecognized IB time zone identifier '…'.
        Unsupported asset class '…'. Keel supports US stocks, ETFs, and their listed options only.
        Unsupported currency '…'. Keel supports USD only.
        Unsupported non-US exchange '…'. Keel supports US markets only.
        """
    ].joined(separator: "\n")
}
