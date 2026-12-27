// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
import KeelStorage

/// TWS beside IB Gateway in the words of Keel (`A201`): the program is named only where a person has to know which one to open, and the two
/// faults of a connection stay two different texts.
@Suite("A201: the words of TWS and IB Gateway")
struct TWSBesideGatewayWordsA201Tests {
    private static let english = Localizer(language: .english)
    private static let chinese = Localizer(language: .simplifiedChinese)
    private static let keys = Localizer.allKeys(for: .english).sorted()

    /// Where a person has to know which program to open and what to type: Settings, Connection; the start page; a refused connection.
    private static func mayNameTheProgram(_ key: String) -> Bool {
        ["settings.gateway.host.help", "settings.gateway.port.help", "gateway.typeAddress", "start.noAnswer"].contains(key)
            || key.hasPrefix("gateway.problem.")
    }

    @Test("\"Shared with TWS\" stands in no text of either language")
    func notSharedWithTWS() {
        for key in Self.keys {
            let texts = [Self.english.string(key), Self.chinese.string(key)]
            #expect(!texts.contains { $0.localizedCaseInsensitiveContains("shared with TWS") || $0.contains("\u{4E0E} TWS \u{5171}\u{7528}") }, "\(key)")
            // "Counted together with TWS" says the same.
            #expect(!texts.contains { $0.contains("together with TWS") || $0.contains("\u{4E0E} TWS \u{5408}\u{5E76}") }, "\(key)")
        }
        #expect(Self.english.string("settings.budget.lines.help").hasPrefix("Other programs on the same IBKR login use them too. When they run out"))
        #expect(Self.english.string("settings.budget.lines") == "Market data lines: {n} of {max}")
    }

    @Test("IB Gateway is named only in Settings, Connection, on the start page and in the long texts of a refused connection, there once each")
    func nameOnlyWhereNeeded() {
        var named: [String] = []
        for key in Self.keys {
            for text in [Self.english.string(key), Self.chinese.string(key)] where text.contains("IB Gateway") {
                named.append(key)
                #expect(Self.mayNameTheProgram(key), "\(key): \(text)")
                #expect(text.components(separatedBy: "IB Gateway").count == 2, "\(key) names it more than once: \(text)")
                // Where one is named, both are.
                #expect(text.contains("TWS"), "\(key): \(text)")
            }
        }
        #expect(Set(named).isSuperset(of: ["settings.gateway.host.help", "settings.gateway.port.help"]))
        // The four ports stand only as text here: two for TWS, then two for IB Gateway, paper before live.
        let ports = Self.english.string("settings.gateway.port.help")
        #expect(ports.hasPrefix("TWS: ") && ports.contains(". IB Gateway: ") && ports.split { !$0.isNumber }.count == 4, "\(ports)")
        #expect(ports.components(separatedBy: " paper, ").count == 3 && ports.components(separatedBy: " live.").count == 3, "\(ports)")
        #expect(Self.english.string("settings.gateway.host.help") == "The computer that runs TWS or IB Gateway. 127.0.0.1 is this Mac.")
        #expect(Self.english.string("settings.gateway.follows") == "Live or paper follows the login.")
        // The words a person searches for keep both names.
        #expect(Self.english.string("palette.extra.pane.connection").contains("gateway") && Self.english.string("palette.extra.pane.connection").contains("tws"))
    }

    @Test("The sentences of the owner's examples")
    func examples() {
        let wanted = [
            "time.filledTip": "IBKR gives the fills of the current day only, from %@ on.",
            "notifications.fact.time": "Time reported by IBKR",
            "portfolio.ordersHidden": "No orders are shown while Read-Only API is on.",
            "notKnown.orders.close": "The orders have not arrived yet: a stop or another order may still work. Confirm waits for them.",
            "account.changed.title": "Signed in to %@ now.",
            "account.unreachable.title": "Nobody is signed in to %@.",
            "history.otherAccount": "Trades of %1$@. Signed in now: %2$@.",
            "notifications.text.restarted": "Daily restart completed",
            "notifications.text.lostFor": "Connection lost for {span}",
            "phrase.lostConnection": "Not connected since %@.",
            "phrase.gateDisconnected": "Not connected. Orders cannot be sent until the connection is back.",
            "strip.frozenTooltip": "Prices are frozen since %@: not connected",
            "gateway.problem.tooOld": "This version of the program is too old for Keel. Install the current Stable version from IBKR, then connect again."
        ]
        for (key, text) in wanted { #expect(Self.english.string(key) == text, "\(key)") }
        // Paper and live stay said where they were said.
        #expect(Self.english.string("review.fact.errorNoGatewayLive").contains("LIVE") && Self.english.string("review.fact.errorNoGatewayPaper").contains("PAPER"))
        #expect(Self.english.string("account.help.live").contains("live") && Self.english.string("account.help.paper").contains("paper"))
    }

    /// The same moment in the two faults: Keel has no connection to the program, or the program has none to IBKR's servers.
    private static let twoFaults: [(lost: String, serversAway: String)] = [
        ("phrase.lostConnection", "outage.serversAway"), ("phrase.gateDisconnected", "phrase.gateServersAway"),
        ("strip.frozenTooltip", "strip.serversAwayTooltip"), ("ticket.mark.frozenHelp", "ticket.mark.serversAwayHelp"),
        ("options.help.frozen", "options.help.serversAway"), ("trade.frozenTip", "trade.serversAwayTip"),
        ("tradeDetail.refused.offline", "tradeDetail.refused.serversAway"), ("standing.reason.connection", "standing.reason.servers"),
        ("market.notConnected", "market.serversAway"), ("start.alertsWait", "start.serversAway")
    ]

    @Test("The two faults stay two texts: no connection to the program, and no connection from it to IBKR's servers")
    func twoFaultsTwoTexts() {
        for (lost, away) in Self.twoFaults {
            for localizer in [Self.english, Self.chinese] {
                #expect(localizer.string(lost) != localizer.string(away), "\(lost) and \(away)")
            }
            let (lostText, awayText) = (Self.english.string(lost), Self.english.string(away))
            #expect(lostText.localizedCaseInsensitiveContains("not connected") || lostText.contains("connection was lost"), "\(lost): \(lostText)")
            #expect(!lostText.contains("IBKR"), "Never \"not connected to IBKR\": \(lost)")
            #expect(awayText.contains("IBKR\u{2019}s servers"), "\(away): \(awayText)")
            #expect(!awayText.localizedCaseInsensitiveContains("not connected"), "\(away): \(awayText)")
            #expect(Self.chinese.string(away).contains("IBKR \u{7684}\u{670D}\u{52A1}\u{5668}"), "\(away)")
        }
        // Never a sentence in which IBKR has no connection to IBKR.
        for key in Self.keys {
            let text = Self.english.string(key)
            #expect(!(text.hasPrefix("IBKR") && text.contains("connection to IBKR")), "\(key): \(text)")
        }
    }

    @Test("A sentence that began with the name begins with a capital letter, and the domain's English finds exactly its Chinese")
    func capitalsAndChinese() {
        let phrases = TradingPhrases(localizer: Self.chinese, today: TradeDate(year: 2026, month: 12, day: 4))
        let domain: [(String, String)] = [
            (BrokerError.gatewayProblem(.refused).description, "gateway.fact.refused"),
            (BrokerError.gatewayProblem(.noAnswer).description, "gateway.fact.noAnswer"),
            (BrokerError.gatewayProblem(.serversAway).description, "gateway.fact.serversAway"),
            (BrokerError.gatewayProblem(.notPaper).description, "gateway.fact.notPaper"),
            (BrokerError.gatewayProblem(.tooOld).description, "gateway.fact.tooOld"),
            (BrokerError.gatewayProblem(.endedAtOnce).description, "gateway.fact.endedAtOnce"),
            (BrokerError.gatewayProblem(.clientNumberInUse).description, "gateway.fact.clientNumberInUse"),
            (BrokerError.gatewayProblem(.namedNoAccount).description, "gateway.fact.namedNoAccount"),
            (BrokerError.gatewayProblem(.localNetwork).description, "gateway.fact.localNetwork"),
            (BrokerError.defaultNotConnectedMessage, "phrase.gateDisconnected"),
            (BrokerError.defaultReadOnlyMessage, "phrase.gateViewOnly")
        ]
        for (text, key) in domain {
            #expect(text == Self.english.string(key), "\(key): the domain writes \(text)")
            #expect(phrases.text(text) == Self.chinese.string(key), "\(key)")
            #expect(!text.contains("IB Gateway") && (text.first?.isUppercase ?? false), "\(text)")
        }
        // Texts that became equal stay separate keys, and say the same in Chinese: a lookup by the English finds one Chinese text.
        let looked = Self.keys.filter { $0.split(separator: ".").count >= 3 && $0.split(separator: ".")[1] == "fact" }
        let byEnglish = Dictionary(grouping: looked, by: { Self.english.string($0) })
        for group in [["gateway.fact.noAnswer", "review.fact.noAnswer"], ["phrase.gateDisconnected", "review.fact.notConnected"]] {
            let texts = Set(group.map { Self.chinese.string($0) })
            #expect(texts.count == 1, "\(group)")
        }
        for (text, members) in byEnglish where members.count > 1 && members.contains(where: { $0.hasPrefix("gateway.") || $0.hasPrefix("review.fact.") }) {
            #expect(Set(members.map { Self.chinese.string($0) }).count == 1, "\(text): \(members)")
        }
    }
    // MARK: - What an Earlier Keel Has Stored

    /// A notice as the file of an earlier version has it.
    private static func stored(_ title: String, _ body: String = "", kind: String = "conn", more: String = "") throws -> NotificationItem {
        let file = #"{"id":"old","timestamp":0,"kind":"\#(kind)","title":"\#(title)","body":"\#(body)"\#(more)}"#
        return try JSONDecoder().decode(NotificationItem.self, from: Data(file.utf8))
    }

    @Test("Notices that an earlier Keel stored with the name are read in the words of today, in both languages", arguments: [
        ("IB Gateway connection lost", "Connection lost", "notifications.text.lost"),
        ("IB Gateway connection lost for 0:42", "Connection lost for 0:42", "notifications.text.lostFor"),
        ("IB Gateway connection lost 3 times", "Connection lost 3 times", "notifications.text.lostTimes"),
        ("IB Gateway daily restart completed", "Daily restart completed", "notifications.text.restarted"),
        ("IB Gateway nightly restart completed", "Daily restart completed", "notifications.text.restarted")
    ])
    func storedTitles(_ former: String, _ today: String, _ key: String) throws {
        let item = try Self.stored(former, kind: former.contains("restart") ? "sys" : "conn")
        #expect(item.title == today)
        #expect(EngineText.titleKey(of: item) == key)
        let shown = EngineText(localizer: Self.chinese, now: item.timestamp).title(of: item)
        #expect(shown.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } && !shown.contains("IB Gateway"), "\(shown)")
    }

    @Test("A stored sentence that named IB Gateway is read as the sentence of today, and what IBKR wrote stays letter for letter")
    func storedSentences() throws {
        let former = "Not connected to IB Gateway. Orders cannot be sent until the connection is back."
        #expect(try Self.stored("Not sent", former, kind: "reject").body == BrokerError.defaultNotConnectedMessage)
        let left = "IB Gateway was signed in to another account before IBKR had processed it, so Keel would not hear of a refusal. Before the expiry, look at IBKR whether it stands."
        #expect(try Self.stored("x", left, kind: "order").body == Self.english.string("notifications.fact.exerciseLeft"))
        let bulletin = try Self.stored("IB Gateway connection lost", former, kind: "sys", more: #","brokerWrote":"all""#)
        #expect(bulletin.title == "IB Gateway connection lost" && bulletin.body == former)
        // A sentence of IBKR about its own program is none of Keel's.
        #expect(try Self.stored("x", "IB Gateway restarts every night at 11:45 PM ET", kind: "sys").body == "IB Gateway restarts every night at 11:45 PM ET")

        let draft = try OrderDraft(contract: Contract.stock("AAPL"), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200)
        let item = NotificationItem(
            id: "o", timestamp: Date(timeIntervalSince1970: 0), kind: .reject, title: "x", body: "y", order: OrderNotice(.notArrived, draft, detail: former)
        )
        let read = try JSONDecoder().decode(NotificationItem.self, from: JSONEncoder().encode(item))
        #expect(read.order?.detail == BrokerError.defaultNotConnectedMessage)
    }

    // MARK: - Settings, Connection

    @Test("Settings, Connection: the first group has no title, and a row stands only for what the program has said", arguments: SupportedLanguage.allCases)
    @MainActor
    func rowsOfTheConnection(_ language: SupportedLanguage) async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(gatewayRun: .likeGateway, isLikeGateway: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await store.setLanguage(language == .english ? .english : .simplifiedChinese)
        let model = SettingsViewModel(store: store), broker = try #require(store.broker as? SimulatedBroker)
        model.choosePane(.connection)
        @MainActor func rows() -> [SettingsRow] {
            model.sections.flatMap { section -> [SettingsRow] in if case .rows(let rows) = section.content { rows } else { [] } }
        }
        #expect(model.sections.first?.id == "address" && model.sections.first?.title == "")
        #expect(model.sections.dropFirst().allSatisfy { !$0.title.isEmpty && !$0.title.contains("Gateway") })
        #expect(rows().contains { $0.id == "gateway.restart" } && rows().contains { $0.id == "gateway.version" })

        // TWS gives no settings: no restart, and before the first connection no version either.
        await broker.say([.gatewayInfoUpdated(GatewayInfoSnapshot(
            accountId: CanonicalMarket.accountId, gatewayVersionLabel: "", nightlyRestartMinuteET: nil, nightlyRestartLabel: nil
        ))])
        await store.flushBrokerEvents()
        #expect(!rows().contains { $0.id == "gateway.restart" || $0.id == "gateway.version" }, "\(rows().map(\.id))")
        #expect(rows().contains { $0.id == "gateway.port" })
        await store.shutdown()
    }
}
