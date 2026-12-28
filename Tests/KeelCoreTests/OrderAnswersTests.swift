import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// G01: what IBKR says about a working order reaches the person.
@Suite("KeelCore G01 — what IBKR says about an order")
@MainActor
struct OrderAnswersTests {
    typealias Fixture = TradingStoreFixture

    private static let reason = "Cancel attempted when order is not in a cancellable state."

    private func broker(_ store: KeelStore) throws -> SimulatedBroker { try #require(store.broker as? SimulatedBroker) }
    private func noteText(_ store: KeelStore) -> String? { store.undoSnapshot.note(for: .orders)?.text }
    private func news(_ store: KeelStore) -> [String] { store.notificationEntries.map { store.engineText.title(of: $0.item) } }
    private func newest(_ store: KeelStore, _ news: OrderNotice.News) -> NotificationItem? {
        store.notificationEntries.first { $0.item.order?.news == news }?.item
    }

    private func tick(_ store: KeelStore) async throws {
        let broker = try broker(store)
        await broker.stepTick()
        await store.flushBrokerEvents()
    }

    // MARK: - A Cancel That Fails

    @Test("Refused at once: the note names the order, IBKR's reason and that it still works, and goes when the order does")
    func refusedAtOnce() async throws {
        try await Fixture.run { store, _ in
            try await broker(store).meetCancel(ofOrder: "o4", with: .refused(code: 161, reason: Self.reason))
            await store.cancelAndTell(id: "o4")
            let text = try #require(noteText(store))
            #expect(text.hasPrefix("Not cancelled: ") && text.contains("META"), "\(text)")
            #expect(text.hasSuffix("IBKR: \(Self.reason) It is still working."), "\(text)")
            #expect(store.undoSnapshot.note(for: .orders)?.kind == .warning)
            await store.cancelAndTell(id: "o4")
            try await tick(store)
            #expect(!store.liveOpenOrders.contains { $0.id == "o4" })
            #expect(noteText(store)?.contains("still working") != true)
        }
    }

    @Test("Refused a second later: a notification of the kind Orders, whatever page is open, and the note")
    func refusedLater() async throws {
        try await Fixture.run { store, _ in
            await store.navigate(to: .charts)
            try await broker(store).meetCancel(ofOrder: "o3", with: .refusedLater(code: 10_148, reason: "It cannot be cancelled"))
            await store.cancelAndTell(id: "o3")
            await store.flushBrokerEvents()
            #expect(noteText(store) == nil, "Nothing is known yet.")
            try await tick(store)
            let item = try #require(newest(store, .cancelRefused))
            #expect(item.kind == .order)
            #expect(store.engineText.title(of: item).hasSuffix("AAPL not cancelled"), "\(store.engineText.title(of: item))")
            #expect(store.engineText.body(of: item) == "IBKR: It cannot be cancelled. It is still working.")
            #expect(noteText(store)?.hasSuffix("IBKR: It cannot be cancelled. It is still working.") == true)
            #expect(store.liveOpenOrders.first { $0.id == "o3" }?.status == .submitted)
            #expect(store.notificationEntries.filter { $0.item.order?.news == .cancelRefused }.count == 1)
        }
    }

    @Test("An order that filled before the cancel came is said to have filled, not to be working")
    func filledMeanwhile() async throws {
        try await Fixture.run { store, _ in
            let broker = try broker(store)
            let order = try await broker.placeOrder(BrokerOrderRequest(
                contract: try Contract.stock("AAPL"), side: .buy, orderType: "LMT", quantity: 5, limitPrice: 400
            ))
            await store.flushBrokerEvents()
            await broker.meetCancel(ofOrder: order.id, with: .refusedLater(code: 10_148, reason: "Filled"))
            await store.cancelAndTell(id: order.id)
            try await tick(store)
            let item = try #require(newest(store, .cancelRefused))
            #expect(store.engineText.body(of: item) == "It had filled before the cancel reached IBKR.")
            #expect(noteText(store)?.hasPrefix("Filled, not cancelled: ") == true)
            #expect(store.undoSnapshot.note(for: .orders)?.kind == .info)

            await store.cancelAndTell(id: order.id)
            #expect(noteText(store)?.hasPrefix("Filled, not cancelled: ") == true, "Asked again, it was gone before the cancel left.")
        }
    }

    @Test("The connection breaks under a cancel: nobody knows, and the lists of the next connection settle it")
    func connectionLost() async throws {
        try await Fixture.run { store, _ in
            await store.cancelAndTell(id: "o3")
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            #expect(noteText(store)?.contains("may still be working") == true)
            #expect(newest(store, .cancelRefused) == nil)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            try await tick(store)
            try await tick(store)
            #expect(!store.liveOpenOrders.contains { $0.id == "o3" })
            #expect(noteText(store)?.contains("may still be working") != true)
            #expect(news(store).contains { $0.hasSuffix("AAPL cancelled") })
        }
    }

    @Test("The cancel got lost with the connection: once it is back, the order is said to work on")
    func cancelGotLost() async throws {
        try await Fixture.run { store, clock in
            try await broker(store).meetCancel(ofOrder: "o3", with: .refusedLater(code: 10_148, reason: "Unheard"))
            await store.cancelAndTell(id: "o3")
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            #expect(noteText(store)?.contains("may still be working") == true)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            for _ in 0..<2 { try await tick(store) }
            #expect(store.liveOpenOrders.first { $0.id == "o3" }?.status == .submitted)
            #expect(noteText(store) == nil, "IBKR has the cancel, as its list says: it may still answer.")
            for _ in 0..<50 { await Task.yield() }
            clock.advance(seconds: OrderAnswers.patience)
            await Fixture.settle { noteText(store) != nil }
            #expect(noteText(store)?.hasSuffix("AAPL. It is still working.") == true, "\(noteText(store) ?? "")")
            #expect(newest(store, .cancelRefused) != nil)
        }
    }

    @Test("A cancel without a connection does not leave: the question of the gate is told, no note claims anything")
    func notConnected() async throws {
        try await Fixture.run { store, _ in
            await store.setSimulatedConnection(up: false)
            await store.flushBrokerEvents()
            await store.cancelAndTell(id: "o3")
            #expect(store.overlays.confirmationAlert != nil)
            #expect(noteText(store) == nil)
        }
    }

    @Test("Cancel All with one that stays: one note names how many and which, and it goes with that order")
    func cancelAllLeavesOne() async throws {
        try await Fixture.run { store, _ in
            let broker = try broker(store)
            await broker.meetCancel(ofOrder: "o4", with: .refused(code: 161, reason: Self.reason))
            let count = store.liveOpenOrders.filter(\.status.isWorking).count
            await store.cancelAllAndTell()
            await store.flushBrokerEvents()
            try await tick(store)
            let text = try #require(noteText(store))
            #expect(text.hasPrefix("Cancel All: 1 of \(count) orders is still working: ") && text.contains("META"), "\(text)")
            #expect(text.hasSuffix("IBKR: \(Self.reason)"))
            #expect(store.liveOpenOrders.filter(\.status.isWorking).map(\.id) == ["o4"])
            #expect(newest(store, .cancelRefused)?.brokerSays == Self.reason)
            await store.cancelAndTell(id: "o4")
            try await tick(store)
            #expect(noteText(store) == nil)
        }
    }

    @Test("IBKR says nothing when it does not cancel the order of another program: the time tells it")
    func cancelAllIsIgnored() async throws {
        try await Fixture.run { store, clock in
            let broker = try broker(store)
            for id in ["o1", "o2"] { await broker.meetCancel(ofOrder: id, with: .ignored) }
            let count = store.liveOpenOrders.filter(\.status.isWorking).count
            await store.cancelAllAndTell()
            await store.flushBrokerEvents()
            try await tick(store)
            #expect(noteText(store) == nil)
            for _ in 0..<50 { await Task.yield() }
            clock.advance(seconds: OrderAnswers.patience)
            await Fixture.settle { noteText(store) != nil }
            #expect(noteText(store) == "Cancel All: 2 of \(count) orders are still working.")
        }
    }

    // MARK: - Whose Order It Is

    @Test("An order of TWS with the numbers 0 and 0, and Keel as client 7: only the orders of client 7 can be changed", arguments: [0, 7])
    func whoseOrder(_ client: Int) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, clientId: client)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await broker.addOrder(ofOtherProgram: try Order(
            id: "tws-1", orderId: 0, permId: 900_001, clientId: 0, contract: try Contract.stock("QQQ"), side: .buy, orderType: "LMT",
            totalQuantity: 10, limitPrice: 400
        ))
        await store.flushBrokerEvents()
        #expect(!store.askCancelOrder(id: "tws-1"))
        #expect(store.reasonNotToCancel(orderId: "tws-1") == store.phraseBook.outsideKeel)
        #expect(!store.canOrderBeModified(try #require(store.liveOpenOrders.first { $0.id == "tws-1" })).allowed)
        #expect((store.reasonNotToCancel(orderId: "o3") == nil) == (client == 0), "The sample orders are those of client 0.")
        store.selectPortfolioTab(.orders)
        let row = try #require(store.portfolioViewModelImmediate().ordersTab.workingRows.first { $0.orderId == "tws-1" })
        #expect(row.contextMenuItems.filter(\.isEnabled).allSatisfy { !$0.title.hasPrefix("Cancel") && !$0.title.hasPrefix("Modify") })
        store.setSelection(.order(id: "tws-1"))
        store.openPeek()
        let sentences = String(describing: store.peekPanelViewModel())
        #expect(sentences.contains("do-foreign"))
        await store.shutdown()
    }

    // MARK: - Notices and Warnings

    @Test("A notice about an accepted order: the preview keeps the latest while the order works, and each is told once")
    func noticeAboutAnOrder() async throws {
        try await Fixture.run { store, clock in
            let broker = try broker(store)
            func say(_ code: Int, _ message: String) async {
                await broker.say([.orderNotice(accountId: .sample, orderId: "o2", code: code, message: message, timestamp: clock.now)])
                await store.flushBrokerEvents()
            }
            await say(2_109, "Attribute 'Outside Regular Trading Hours'\nis ignored.")
            await say(2_109, "Attribute 'Outside Regular Trading Hours'\nis ignored.")
            await say(2_161, "The price is capped.")
            await say(2_109, "Attribute 'Outside Regular Trading Hours'\nis ignored.")
            #expect(store.notificationEntries.filter { $0.item.order?.news == .message }.count == 2)
            let item = try #require(store.notificationEntries.first { $0.item.order?.brokerWords == "The price is capped." }?.item)
            #expect(store.engineText.title(of: item).hasSuffix("AMD: message from IBKR"))
            #expect(store.engineText.body(of: item) == "IBKR: The price is capped.")
            store.selectPortfolioTab(.orders)
            store.setSelection(.order(id: "o2"))
            store.openPeek()
            #expect(String(describing: store.peekPanelViewModel()).replacingOccurrences(of: "\\", with: "")
                .contains("IBKR: Attribute 'Outside Regular Trading Hours' is ignored."))
            await store.cancelAndTell(id: "o2")
            try await tick(store)
            #expect(store.trading.answers.notices.isEmpty)
        }
    }

    @Test("A notice that repeats what the order waits for is not told again")
    func repeatedNotice() throws {
        let words = "Order Message:\nBUY 5 AAPL\nWarning: Your order will not be placed at the exchange until 2026-12-07 09:30:00 US/Eastern."
        let night = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 21, minute: 0)
        let day = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 11, minute: 0)
        func order(_ status: IBOrderStatus, held: String? = nil) throws -> Order {
            try Order(
                id: "a", orderId: 5, clientId: 0, contract: try Contract.stock("AAPL"), side: .buy, orderType: "LMT", totalQuantity: 5,
                limitPrice: 200, status: status, whyHeld: held
            )
        }
        let notice = OrderBrokerNotice(code: 399, message: words)
        #expect(!notice.message.contains("\n"))
        #expect(notice.repeatsWhat(try order(.preSubmitted), waitsForAt: night))
        #expect(notice.repeatsWhat(try order(.pendingSubmit), waitsForAt: night))
        #expect(!notice.repeatsWhat(try order(.submitted), waitsForAt: day))
        #expect(!OrderBrokerNotice(code: 399, message: "Repriced.").repeatsWhat(try order(.preSubmitted), waitsForAt: night))
        #expect(OrderBrokerNotice(code: 404, message: "Held.").repeatsWhat(try order(.preSubmitted, held: "locate"), waitsForAt: day))
        #expect(!OrderBrokerNotice(code: 404, message: "Held.").repeatsWhat(try order(.submitted), waitsForAt: day))
    }

    @Test("A margin warning has its own switches: list, sound and macOS each go by itself")
    func marginWarning() async throws {
        for off in [nil, "list", "sound", "macOS"] {
            let (sound, notifier) = (SilentSoundOutput(), SilentUserNotifier())
            var settings = KeelSettings()
            settings.enableMacOSNotifications = true
            settings.notificationChannels[.marginWarning] = NotificationChannelFlags(
                inKeel: off != "list", macOS: off != "macOS", sound: off != "sound"
            )
            let clock = TestClock()
            let (store, root) = try await KeelStore.makeInMemoryTestStore(
                clock: clock, initialSettings: settings, effects: .silent(sound: sound, notifier: notifier)
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await store.start()
            store.isAppInForeground = false
            let words = "Your account is close to its margin requirement."
            try await broker(store).say([.marginWarning(accountId: .sample, message: words, timestamp: clock.now)])
            await store.flushBrokerEvents()
            await Fixture.settle { store.notificationEntries.contains { $0.item.body == words } }
            await Fixture.settle { off == "sound" || sound.playedCues.contains(.marginWarning) }
            let entry = store.notificationEntries.first { $0.item.body == words }
            // What needs action stays in Keel, whatever the switches say (`A107`).
            #expect(entry?.item.needsAction == true, "\(off ?? "all on")")
            #expect(sound.playedCues.contains(.marginWarning) == (off != "sound"), "\(off ?? "all on")")
            await Fixture.settle { off == "macOS" || notifier.postedRequests.contains { $0.body == words } }
            #expect(notifier.postedRequests.contains { $0.body == words } == (off != "macOS"), "\(off ?? "all on")")
            if let entry { #expect(store.engineText.title(of: entry.item) == "IB margin warning") }
            await store.shutdown()
        }
    }

    @Test("The advice under a rejection fits its reason", arguments: [
        ("Margin exceeded", true), ("The equity with loan value is too low", true), ("Insufficient BUYING POWER", true),
        ("The stop price is on the wrong side of the market", false), ("", false)
    ])
    func advice(_ reason: String, _ isAboutMargin: Bool) {
        #expect(KeelStore.adviceAfterRejection(reason) == (
            isAboutMargin ? "Reduce the size or free up margin, then send it again." : "Change the order and send it again."
        ))
    }

    @Test("A rejection for a wrong stop does not speak of margin")
    func rejectionOfAStop() async throws {
        try await Fixture.run { store, clock in
            let order = try #require(store.liveOpenOrders.first)
            try await broker(store).say([.orderRejected(accountId: .sample, orderId: order.id, code: 201, reason: "Invalid stop price")])
            await store.flushBrokerEvents()
            let item = try #require(store.notificationEntries.first { $0.item.kind == .reject }?.item)
            #expect(item.actionGuidance == "Change the order and send it again.")
        }
    }

    @Test("In Chinese only IBKR's words are English")
    func chinese() async throws {
        var settings = KeelSettings()
        settings.language = .simplifiedChinese
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, initialSettings: settings)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let broker = try broker(store)
        var texts: [String] = []
        await broker.meetCancel(ofOrder: "o4", with: .refused(code: 161, reason: "zzz"))
        await store.cancelAndTell(id: "o4")
        texts.append(try #require(noteText(store)))
        await broker.meetCancel(ofOrder: "o3", with: .refusedLater(code: 10_148, reason: "zzz"))
        await store.cancelAndTell(id: "o3")
        try await tick(store)
        await broker.say([
            .orderNotice(accountId: .sample, orderId: "o2", code: 2_109, message: "zzz", timestamp: clock.now),
            .marginWarning(accountId: .sample, message: "zzz", timestamp: clock.now),
            .orderRejected(accountId: .sample, orderId: "o1", code: 201, reason: "zzz")
        ])
        await store.flushBrokerEvents()
        await broker.meetCancel(ofOrder: "o4", with: .refused(code: 161, reason: "zzz"))
        await store.cancelAllAndTell()
        await store.flushBrokerEvents()
        try await tick(store)
        texts.append(try #require(noteText(store)))
        let entries = store.notificationEntries.filter {
            $0.item.body.contains("zzz") || $0.item.order?.brokerWords == "zzz"
        }
        #expect(entries.count >= 5)
        for entry in entries {
            texts += [
                store.engineText.title(of: entry.item), store.engineText.body(of: entry.item), store.engineText.guidance(of: entry.item)
            ]
        }
        let warning = "Two sentences came. Both stay as they are."
        await broker.say([.marginWarning(accountId: .sample, message: warning, timestamp: clock.now)])
        await store.flushBrokerEvents()
        #expect(store.notificationEntries.contains { store.engineText.body(of: $0.item) == warning })
        #expect(texts[0].contains("zzz. \u{8BA2}\u{5355}"), "A space after IBKR's full stop, then: order.")
        let allowed = ["IBKR", "IB", "META", "AAPL", "AMD", "NVDA", "zzz", "ET", "PM", "AM", "Keel"]
        for text in texts {
            let words = text.split { !($0.isASCII && $0.isLetter) }.map(String.init)
            #expect(words.allSatisfy(allowed.contains), "\(text)")
        }
        await store.shutdown()
    }
}

extension NotificationItem {
    fileprivate var brokerSays: String? { order?.brokerWords }
}
