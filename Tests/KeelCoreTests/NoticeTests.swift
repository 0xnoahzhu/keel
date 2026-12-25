// Chinese is taken from the catalog: the repository holds it only in the *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A124: what comes out of the bell, in which order, for how long, and what does not.
@Suite("The queue of the bell's words")
struct NoticeQueueTests {
    private func notice(_ id: String, _ tone: Notice.Tone = .info, key: String? = nil, act: Notice.Act? = nil, stays: Bool = false) -> Notice {
        Notice(id: id, tone: tone, symbolName: "bell", title: id, text: "", act: act, actTitle: "", goal: .nothing, key: key, stays: stays)
    }

    @Test("Each kind stands as long as it takes to read, and goes by itself", arguments: [
        (Notice.Tone.info, false, 4.5), (.good, false, 5.5), (.info, true, 7), (.good, true, 7), (.warning, false, 9), (.error, false, 12)
    ])
    func seconds(tone: Notice.Tone, hasButton: Bool, seconds: Double) {
        var queue = NoticeQueue()
        queue.offer(notice("a", tone, act: hasButton ? .reconnect : nil), at: 100)
        #expect(queue.visible?.id == "a" && queue.nextMoment == 100 + seconds)
        queue.advance(to: 100 + seconds - 0.1)
        #expect(queue.visible?.id == "a")
        queue.advance(to: 100 + seconds)
        #expect(queue.visible == nil && queue.nextMoment == nil)
    }

    @Test("One at a time: the next one comes after 1.9 seconds, after a warning after 4, and three wait at the most")
    func oneAtATime() {
        var queue = NoticeQueue()
        for id in ["a", "b", "c", "d", "e"] { queue.offer(notice(id), at: 0) }
        #expect(queue.visible?.id == "a" && queue.waiting.count == 3 && queue.nextMoment == 1.9)
        #expect(queue.waiting.last?.id == "e", "the newest is among them")
        queue.advance(to: 1.9)
        #expect(queue.visible?.id != "a" && queue.waiting.count == 2)

        var grave = NoticeQueue()
        grave.offer(notice("w", .warning), at: 0)
        grave.offer(notice("b"), at: 1)
        #expect(grave.nextMoment == 4)
        grave.advance(to: 4)
        #expect(grave.visible?.id == "b")
    }

    @Test("A newer word about the same order takes the place of the older, shown or waiting")
    func replaces() {
        var queue = NoticeQueue()
        queue.offer(notice("sent", key: "order-1"), at: 0)
        queue.offer(notice("filled", .good, key: "order-1"), at: 1)
        #expect(queue.visible?.id == "filled" && queue.waiting.isEmpty)
        queue.offer(notice("other", key: "order-2"), at: 1)
        queue.offer(notice("other filled", .good, key: "order-2"), at: 1)
        #expect(queue.waiting.map(\.id) == ["other filled"])
    }

    @Test("The pointer holds it; 1.8 seconds after it has left it goes")
    func held() {
        var queue = NoticeQueue()
        queue.offer(notice("a"), at: 0)
        queue.hold()
        #expect(queue.nextMoment == nil)
        queue.advance(to: 60)
        #expect(queue.visible?.id == "a")
        queue.release(at: 60)
        #expect(queue.nextMoment == 61.8)
        queue.advance(to: 61.8)
        #expect(queue.visible == nil)

        // The pointer rests there: a hint waits for it, a rejected order does not.
        queue.offer(notice("b"), at: 70)
        queue.hold()
        queue.offer(notice("c"), at: 71)
        #expect(queue.visible?.id == "b")
        queue.offer(notice("rejected", .error), at: 72)
        #expect(queue.visible?.id == "rejected" && queue.nextMoment == nil)
    }

    @Test("A lost connection stays out between the others, and does not wait for a hint")
    func lasting() {
        var queue = NoticeQueue()
        queue.offer(notice("tip"), at: 0)
        queue.setLasting(notice("lost", .warning, stays: true), at: 1)
        #expect(queue.visible?.id == "lost", "a hint gives way")
        queue.offer(notice("rejected", .error), at: 2)
        #expect(queue.visible?.id == "rejected")
        queue.advance(to: 14)
        #expect(queue.visible?.id == "lost" && queue.nextMoment == nil)
        queue.setLasting(nil, at: 20)
        #expect(queue.visible == nil)

        queue.offer(notice("back", .good, key: "connection"), at: 21)
        queue.setLasting(notice("lost again", .warning, key: "connection", stays: true), at: 22)
        #expect(queue.visible?.id == "lost again", "what is not true any more does not stay out")
    }
}

@Suite("What the bell says and what it does not")
@MainActor
struct NoticeTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func withStore(
        _ language: AppLanguageChoice = .english, _ body: @MainActor (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        try await body(store, broker, clock)
        await store.shutdown()
    }

    private func waits(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<600 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private func said(_ store: KeelStore) -> String { store.toldNotices.map(\.spoken).joined(separator: " | ") }

    // MARK: Not Told

    @Test("Settings, columns, sorting, moving, renaming, removing, deleting and switching say nothing, and Undo knows them all")
    func notTold() async throws {
        try await withStore { store, _, _ in
            try await store.changeSetting(.lockSound(!store.settings.lockSoundEnabled))
            let list = try #require(store.watchlists.first { $0.symbols.contains("META") && !$0.isAutomatic })
            await store.removeSymbol("META", fromWatchlist: list.id)
            await store.setWatchlistHidden(id: list.id, isHidden: true)
            await store.setWatchlistHidden(id: list.id, isHidden: false)
            if await store.requestDeleteWatchlist(id: list.id) { _ = await store.confirmPendingWatchlistDeletion() }
            #expect(!store.watchlists.contains { $0.id == list.id })
            let alert = try #require(store.alertEngineState.rules.first)
            try await store.setAlertEnabled(id: alert.id, false)
            try await store.deleteAlert(id: alert.id)
            #expect(store.undoSnapshot.undoEntries.count >= 4)
            #expect(store.toldNotices.isEmpty, "\(said(store))")
            #expect(store.notice == nil)
        }
    }

    // MARK: Told

    @Test("An alert that was added is told once, with what it waits for", arguments: languages)
    func alertAdded(_ language: AppLanguageChoice) async throws {
        try await withStore(language) { store, _, _ in
            let subject = AlertSubject.symbol(try Contract.stock("NVDA"))
            _ = try await store.saveAlert(
                subject: subject, condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(222)]), repeatRule: .everyTime,
                hours: .preMarketToAfterHours, note: "", context: AlertSubjectContext(subject: subject)
            )
            #expect(await waits { store.toldNotices.count == 1 }, "\(said(store))")
            let told = try #require(store.toldNotices.first)
            #expect(told.tone == .info && told.title.count <= KeelStore.longestHead && told.spoken.contains("222.00") && told.spoken.contains("NVDA"))
        }
    }

    @Test("Sent, partly filled, filled: one key, and each fact once")
    func order() async throws {
        try await withStore { store, broker, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let order = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 170))
            await store.flushBrokerEvents()
            #expect(await waits { store.liveOpenOrders.contains { $0.id == order.id } })
            for (number, quantity) in [(1, Decimal(40)), (2, 60)] {
                await broker.say([.executionRecorded(try OrderExecution(
                    execId: "e124-\(number)", orderId: order.orderId, clientId: order.clientId, accountId: order.accountId, contract: nvda, side: .buy,
                    quantity: quantity, price: 169.98, venue: "ISLAND", timestamp: store.clock.now
                ))])
                await store.flushBrokerEvents()
                #expect(await waits { store.toldNotices.filter { $0.tone == .good }.count == number }, "\(said(store))")
            }
            let fills = store.toldNotices.filter { $0.tone == .good }
            #expect(fills.map(\.title) == ["Bought 40 of 100 NVDA", "Bought 100 NVDA"], "\(said(store))")
            #expect(Set(fills.map(\.key)).count == 1 && fills.allSatisfy { if case .entry = $0.goal { true } else { false } })
        }
    }

    @Test("Fills at different prices: the price that is told belongs to the last fill, and says so")
    func pricesOfFills() async throws {
        try await withStore { store, broker, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let order = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 170))
            await store.flushBrokerEvents()
            #expect(await waits { store.liveOpenOrders.contains { $0.id == order.id } })
            for (number, (quantity, price)) in [(Decimal(40), 169.9), (35, 169.95), (25, 170)].enumerated() {
                await broker.say([.executionRecorded(try OrderExecution(
                    execId: "p124-\(number)", orderId: order.orderId, clientId: order.clientId, accountId: order.accountId, contract: nvda, side: .buy,
                    quantity: quantity, price: price, venue: "ISLAND", timestamp: store.clock.now
                ))])
                await store.flushBrokerEvents()
                #expect(await waits { store.toldNotices.filter { $0.tone == .good }.count == number + 1 }, "\(said(store))")
            }
            #expect(
                store.toldNotices.filter { $0.tone == .good }.map(\.spoken) == [
                    "Bought 40 of 100 NVDA. at 169.90 \u{00B7} the rest works on", "Bought 75 of 100 NVDA. the last 35 at 169.95",
                    "Bought 100 NVDA. in full \u{00B7} the last 25 at 170.00"
                ], "\(said(store))"
            )
        }
    }

    @Test("A combination is told as one order, not leg by leg, and never with the shares or contracts of its legs added up")
    func combination() async throws {
        try await withStore { store, broker, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let low = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            let high = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 180, right: .call)
            let order = try await broker.placeOrder(BrokerOrderRequest(
                contract: nvda, comboLegs: [
                    try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: low), try ComboOrderLeg(conId: 0, ratio: 2, side: .sell, contract: high)
                ],
                side: .buy, orderType: "LMT", quantity: 2, limitPrice: 0.01
            ))
            await store.flushBrokerEvents()
            #expect(await waits { store.liveOpenOrders.contains { $0.id == order.id } })
            @MainActor func fills(_ id: String, _ contract: Contract, _ side: OrderSide, _ quantity: Decimal) async throws {
                await broker.say([.executionRecorded(try OrderExecution(
                    execId: id, orderId: order.orderId, clientId: order.clientId, accountId: order.accountId, contract: contract, side: side,
                    quantity: quantity, price: 3, venue: "CBOE", timestamp: store.clock.now
                ))])
                await store.flushBrokerEvents()
                #expect(await waits { store.liveExecutions.contains { $0.execId == id } })
            }
            @MainActor func good() -> [Notice] { store.toldNotices.filter { $0.tone == .good } }
            try await fills("c1", low, .buy, 1)
            #expect(good().isEmpty, "one leg alone is not the order: \(said(store))")
            try await fills("c2", high, .sell, 2)
            #expect(await waits { good().count == 1 }, "\(said(store))")
            #expect(good().first?.title.hasPrefix("1 of 2 filled: ") == true, "\(said(store))")
            try await fills("c3", low, .buy, 1)
            try await fills("c4", high, .sell, 2)
            #expect(await waits { good().count == 2 }, "\(said(store))")
            #expect(good().last?.title.hasPrefix("Filled: ") == true && !said(store).contains("Bought 4"), "\(said(store))")
        }
    }

    @Test("A cancel that is on its way is told, and the word that it is done takes its place", arguments: languages)
    func cancelAsked(_ language: AppLanguageChoice) async throws {
        try await withStore(language) { store, broker, _ in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let order = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 100))
            await store.flushBrokerEvents()
            #expect(await waits { store.liveOpenOrders.contains { $0.id == order.id } })
            await store.cancelAndTell(id: order.id)
            #expect(await waits { store.toldNotices.contains { $0.title == store.localizer.string("notice.order.cancelAsked") } }, "\(said(store))")
            for _ in 0..<5 { await broker.stepTick(); await store.flushBrokerEvents() }
            #expect(await waits { store.toldNotices.last?.title == store.localizer.string("notice.order.cancelled") }, "\(said(store))")
            #expect(store.toldNotices.last?.key == store.toldNotices.first { $0.title == store.localizer.string("notice.order.cancelAsked") }?.key)
        }
    }

    @Test("Cancel All says one word for all of its orders, not one for each")
    func cancelAll() async throws {
        try await withStore { store, broker, _ in
            #expect(store.liveOpenOrders.filter(\.status.isWorking).count > 2)
            await store.cancelAllAndTell()
            for _ in 0..<5 { await broker.stepTick(); await store.flushBrokerEvents() }
            #expect(await waits { store.toldNotices.last?.title == "Cancel All" }, "\(said(store))")
            for _ in 0..<5 { await broker.stepTick(); await store.flushBrokerEvents() }
            #expect(store.toldNotices.map(\.title) == ["Cancel requested", "Cancel All"], "\(said(store))")
        }
    }

    // MARK: Nothing Is Lost

    @Test("A warning or an error that a part of Keel posts is found again at the bell")
    func warningsAreKept() async throws {
        try await withStore { store, _, _ in
            let areas = [KeelStore.orderNotes, KeelStore.draftNotes, .lists, .alerts, .notifications]
            let kinds = [(InlineNoteKind.warning, "It could not be done: the reason."), (.error, "It failed: another reason.")]
            for area in areas { for (kind, text) in kinds {
                await store.undoStack.postNote(in: area, text: text, kind: kind)
                await store.refreshT16UndoAndWatchlists()
                let told = try #require(store.toldNotices.last, "\(area) \(kind)")
                #expect(told.isGrave)
                guard case .entry(let id) = told.goal else { Issue.record("\(told) leads to no entry"); return }
                #expect(store.notificationEntries.contains { $0.id == id })
            } }
        }
    }

    @Test("What must be done stands unread at the bell, and its number counts it")
    func unread() async throws {
        try await withStore { store, _, _ in
            let before = store.notificationEntries.filter { $0.item.isUnread }.count
            await store.undoStack.postNote(in: KeelStore.orderNotes, text: "META is still working.", kind: .warning, atBell: .unread)
            await store.refreshTradingNotes()
            #expect(store.notificationEntries.filter { $0.item.isUnread }.count == before + 1)
        }
    }

    @Test("While the screen is locked nothing comes out, and what was out does not come back")
    func locked() async throws {
        try await withStore { store, _, _ in
            store.tell(.info, "bell", "Before")
            #expect(store.notice?.title == "Before")
            #expect(await store.lockWorkspace())
            #expect(store.notice == nil)
            store.tell(.error, "bell", "Behind the lock")
            #expect(store.notice == nil && !store.toldNotices.contains { $0.title == "Behind the lock" })
        }
    }

    @Test("Once for each start, and only on Portfolio: how to preview a row")
    func tip() async throws {
        try await withStore { store, _, _ in
            await store.navigate(to: .charts)
            store.tellOfPreview()
            #expect(!store.toldNotices.contains { $0.title == store.localizer.string("notice.tip.title") })
            await store.navigate(to: .portfolio)
            store.tellOfPreview()
            store.tellOfPreview()
            #expect(store.toldNotices.filter { $0.title == store.localizer.string("notice.tip.title") }.count == 1, "\(said(store))")
        }
    }

    // MARK: Connection

    @Test("A lost connection stays out with Reconnect, and says when it is back", arguments: languages)
    func connection(_ language: AppLanguageChoice) async throws {
        try await withStore(language) { store, broker, clock in
            await broker.setConnectionUp(false)
            #expect(await waits { store.notice?.stays == true })
            let lost = try #require(store.notice)
            #expect(lost.title == store.localizer.string("notice.connection.off") && lost.act == .reconnect && lost.isGrave)
            #expect(lost.text.count <= 40 && !lost.text.isEmpty)
            clock.advance(by: .seconds(60))
            #expect(store.notice?.stays == true)
            await broker.setConnectionUp(true)
            #expect(await waits { store.connectionState.isConnected && store.notice?.stays != true })
        }
    }

    @Test("Two pieces of news that stand at the same time are each told once, also after the language changed, and the same thing done again is told again")
    func newsSideBySide() async throws {
        try await withStore { store, _, clock in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            store.trading.found = [FoundOrder(unsent: OrderDraft(contract: nvda, side: .sell, orderType: "MKT", quantity: 5), gone: [], fate: .notSent)]
            store.problemNote = ProblemNote(title: "Problem noted.", text: "It is in the log.", madeAt: clock.now)
            store.accountDesk.tellsOfSimulatedAlerts = true
            store.bumpVersion()
            store.bumpVersion()
            #expect(Set(store.toldNotices.compactMap(\.key)).isSuperset(of: ["found-orders", "problem", "alerts-of-gateway"]) && store.toldNotices.count == 3, "\(said(store))")
            try await store.changeSetting(.language(.simplifiedChinese))
            store.bumpVersion()
            #expect(store.toldNotices.count == 3, "\(said(store))")
            clock.advance(by: .seconds(60))
            store.problemNote = ProblemNote(title: "Problem noted.", text: "It is in the log.", madeAt: clock.now)
            #expect(store.toldNotices.filter { $0.key == "problem" }.count == 2, "\(said(store))")
        }
    }

    @Test("Every head has at most 34 characters and every second line is short, in both languages", arguments: SupportedLanguage.allCases)
    func lengths(_ language: SupportedLanguage) throws {
        let words = Localizer(language: language), isWide = language != .english
        let heads = [
            "connection.off", "connection.connecting", "quotes.title", "back.title", "alerts.title", "found.one", "found.many", "tip.title",
            "statement.done", "statement.failed", "mac.imported", "mac.exported", "mac.failed"
        ]
        for key in heads {
            let text = words.string("notice.\(key)")
            #expect(text != "notice.\(key)" && text.count <= (isWide ? 17 : 34), "\(key): \(text)")
        }
        let reasons = [
            "refused", "noAnswer", "unknownName", "localNetwork", "endedAtOnce", "namedNoAccount", "serversAway", "clientNumberInUse", "notPaper", "tooOld",
            "notInDollars"
        ].map { "connection.why.\($0)" }
        for key in reasons + ["connection.toGateway", "connection.noAddress", "connection.pressConnect", "connection.afterReset", "connection.files", "connection.trying", "quotes.text"] {
            let text = words.string("notice.\(key)")
            #expect(text != "notice.\(key)" && text.count <= (isWide ? 20 : 34), "\(key): \(text)")
        }
        let title = words.format("notice.account.title", "DU\u{2022}\u{2022}\u{2022}\u{2022}567")
        #expect(title.count <= 34, "\(title)")
    }

    // MARK: No Undo

    @Test("No visible text but the two commands of the menu Edit offers Undo", arguments: SupportedLanguage.allCases)
    func noUndo(_ language: SupportedLanguage) throws {
        // The last one answers Command-Z when it could not be done.
        let allowed: Set<String> = ["menu.item.undo", "menu.item.undoNamed", "mac.done.undoFailed"]
        let words = Localizer(language: language), undo = words.string("menu.item.undo")
        let table = Dictionary(uniqueKeysWithValues: Localizer.allKeys(for: language).map { ($0, words.string($0)) })
        #expect(table.count > 2_000 && table["menu.item.undo"] == undo)
        // In Chinese the same word means to cancel an order (its English says cancel, GTC, IOC, FOK or session end).
        let english = Localizer.english
        let orderCancel = ["cancel", "gtc", "ioc", "fok", "good till", "immediate or", "fill or kill", "session"]
        let found = table.filter { key, text in
            guard !allowed.contains(key) else { return false }
            if language == .english { return text.lowercased().contains("undo") }
            guard text.contains(undo) else { return false }
            let en = english.string(key).lowercased()
            return !orderCancel.contains { en.contains($0) }
        }
        #expect(found.isEmpty, "\(found)")
        for key in ["notifications.dismiss.tip", "notifications.handled.tip", "notifications.delete.tip", "charts.deleteSetMessage", "mac.import.foot", "ticket.tip.clear"] {
            #expect(table[key]?.contains(undo) == false, "\(key)")
        }
    }
}
