import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A52: what happened is played on the simulated market, and then told from the log alone.
@Suite("KeelCore A52 — the log tells what happened")
@MainActor
struct LogTellsItTests {
    typealias Fixture = TradingStoreFixture

    /// Plays `work` in a store with a log and gives back every line of it.
    private func log(
        keeping root: URL? = nil, _ work: (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws -> [LogLine] {
        let folder = try root ?? DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-tells")
        defer { if root == nil { try? FileManager.default.removeItem(at: folder) } }
        let writer = LogWriter(rootDirectory: folder)
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, log: writer.log)
        writer.log.setBroker(.simulated)
        writer.log.setKeelClock(clock)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, rootDirectory: folder, logWriter: writer
        )
        try await store.start()
        do {
            try await work(store, broker, clock)
        } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
        writer.end(why: "test")
        return LogReader(rootDirectory: folder).lines()
    }

    private func reviewOfAnOrder(_ store: KeelStore, _ clock: TestClock, limit: String) async throws -> OrderReviewSession {
        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
        var ticket = try #require(store.orderTicket())
        ticket.type(limit, in: .limitPrice)
        store.logTyped(in: .limitPrice, of: ticket)
        #expect(ticket.commit(.limitPrice) == true)
        store.updateOrderDraft(ticket.draft)
        await Fixture.settle { store.shownQuote(of: ticket.draft.contract, at: clock.now)?.age != nil }
        #expect(store.openReview(of: ticket))
        let session = try #require(store.openedReview())
        await Fixture.arm(session, clock)
        return session
    }

    private func thread(_ lines: [LogLine], with event: String) throws -> [LogLine] {
        let number = try #require(lines.last { $0.kind == .order && $0.event == event }?["order"]?.integer)
        return lines.filter { $0.kind == .order && $0["order"]?.integer == number }
    }

    @Test("An order is refused: its thread has what was typed, what the review showed, who refused it and why")
    func refused() async throws {
        let lines = try await log { store, broker, clock in
            _ = try await reviewOfAnOrder(store, clock, limit: "170")
            await broker.meetNextOrder(with: .refused(code: 201, reason: "Margin is too small"))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await store.flushBrokerEvents()
        }
        let thread = try thread(lines, with: "refused")
        #expect(thread.first?.event == "opened")
        #expect(thread.first { $0.event == "typed" }?["typed"]?.text == "170")
        #expect(thread.contains { $0.event == "understood" && $0["limit"]?.number == 170 })
        let shown = try #require(thread.first { $0.event == "confirm" })
        #expect(shown["sentence"]?.text?.contains("NVDA") == true)
        #expect(shown["quote"]?.fields?["bid"] != nil && shown["age"]?.number != nil)
        #expect(thread.contains { $0.event == "preview" && $0["error"] == nil })
        let refusal = try #require(thread.last { $0.event == "refused" })
        #expect(String(describing: refusal.fields).contains("Margin is too small"))
        #expect(!thread.contains { $0.event == "sent" })
        #expect(lines.last { $0.kind == .do && $0.event == "confirm-review" }?["result"]?.text == "refused")
        #expect(lines.contains { $0.kind == .state && $0.event == "account" && $0.number > shown.number }
            || lines.contains { $0.kind == .state && $0["why"]?.text == "confirm" })
    }

    @Test("An order fills at a price nobody expected: the quote of the review, the match and the fill stand together")
    func surprisingFill() async throws {
        let lines = try await log { store, broker, clock in
            _ = try await reviewOfAnOrder(store, clock, limit: "250")
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await broker.stepTick()
            await store.flushBrokerEvents()
        }
        let thread = try thread(lines, with: "sent")
        let confirm = try #require(thread.first { $0.event == "confirm" })
        let fill = try #require(thread.first { $0.event == "fill" })
        let id = try #require(thread.first { $0.event == "sent" }?["id"]?.text)
        let match = try #require(lines.first { $0.event == "sim-matched" && $0["id"]?.text == id })
        #expect(match["price"]?.number == fill["price"]?.number)
        #expect(match["bid"]?.number != nil && match["ask"]?.number != nil)
        #expect(confirm["quote"]?.fields?["ask"]?.number != nil)
        // Everything on the sheet, the answer of IBKR and `If it fills` too.
        let sheet = String(describing: confirm.fields)
        for word in ["Initial margin", "Commission", "Buying power"] { #expect(sheet.contains(word)) }
        // Every line of the broker about this order is in its thread, also a status that came before the answer.
        let ofOrder = lines.filter { $0.kind == .order && $0["id"]?.text == id }
        #expect(ofOrder.count >= 3)
        #expect(ofOrder.allSatisfy { $0["order"] == confirm["order"] })
        #expect(thread.contains { $0.event == "status" && $0["status"]?.text == "Filled" })
        #expect(!lines.contains { $0.event == "fills-differ" })
    }

    @Test("A price that follows the market is not something that anybody changed; what is typed is")
    func followingTheMarket() async throws {
        let lines = try await log { store, broker, clock in
            let nvda = try #require(store.knownContract(forSymbol: "NVDA"))
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            let opened = try #require(store.activeOrderDraft?.limitPrice)
            for price: Double in [185, 186, 187] {
                await broker.setPriceOverride(price, for: nvda)
                clock.advance(by: .seconds(2))
                await broker.stepTick()
                await store.flushBrokerEvents()
            }
            // Without this the test would pass on a price that stood still.
            #expect(store.activeOrderDraft?.limitPrice != opened)
            var ticket = try #require(store.orderTicket())
            ticket.type("170", in: .limitPrice)
            #expect(ticket.commit(.limitPrice) == true)
            store.updateOrderDraft(ticket.draft)
        }
        let understood = lines.filter { $0.kind == .order && $0.event == "understood" }
        #expect(understood.map { $0["limit"]?.number } == [170])
    }

    @Test("A cancel comes too late: it was asked after the fill was on its way, and the log has the order of both")
    func lateCancel() async throws {
        var id = ""
        let lines = try await log { store, broker, clock in
            _ = try await reviewOfAnOrder(store, clock, limit: "250")
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await store.flushBrokerEvents()
            id = try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.limitPrice == 250 }?.id
                ?? store.liveCompletedOrders.first { $0.order.limitPrice == 250 }?.order.id)
            await broker.stepTick()
            await #expect(throws: (any Error).self) { try await store.cancelOrder(id: id) }
            await store.flushBrokerEvents()
        }
        let thread = try thread(lines, with: "sent")
        let asked = try #require(thread.first { $0.event == "cancelling" })
        #expect(asked["id"]?.text == id)
        let refusal = try #require(thread.last { $0.event == "refused" })
        #expect(refusal["what"]?.text == "cancel")
        let match = try #require(lines.first { $0.event == "sim-matched" && $0["id"]?.text == id })
        #expect(match.number < asked.number)
    }

    @Test("A price stands still: after the last quote the state says how old it is and whether it has a line")
    func priceStands() async throws {
        let lines = try await log { store, _, clock in
            await store.selectSymbol("NVDA", page: .trade)
            await store.flushBrokerEvents()
            await store.simulationControl?.setHoldPrices(true)
            clock.advance(by: .seconds(600))
            store.logState(why: "every five minutes")
        }
        let prices = lines.filter { $0.kind == .state && $0.event == "price" }
        let last = try #require(prices.last { $0["symbol"]?.text == "NVDA" })
        #expect((last["age"]?.number ?? 0) >= 599)
        #expect(last["hasLine"]?.flag == true)
        #expect(last["feed"]?.text == "live")
    }

    @Test("An alert did not sound because it was not measured, sounds once, and is then crossed in silence; every way left out has its reason")
    func alerts() async throws {
        var ids: [String] = []
        let lines = try await log { store, broker, clock in
            await store.simulationControl?.setHoldPrices(true)
            let nvda = try #require(store.knownContract(forSymbol: "NVDA"))
            let last: Double = try #require(store.liveQuote(for: nvda)?.last)
            let rule = try AlertRule(
                id: "a52", subject: .symbol(nvda), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(last + 5)]),
                repeatRule: .onceADay, hours: .allSessions, isEnabled: true, createdAt: clock.now
            )
            try await store.addOrReplaceAlertRule(rule)
            ids.append(rule.id)
            for change: Double in [1, 6, 1, 6] {
                await broker.setPriceOverride(last + change, for: nvda)
                clock.advance(by: .seconds(60))
                await broker.stepTick()
                await store.flushBrokerEvents()
            }
        }
        let about = lines.filter { $0.kind == .alert && $0["alert"]?.text == "a52" }
        let sounded = about.filter { $0.event == "sounded" }
        #expect(sounded.count == 1)
        let sound = try #require(sounded.first)
        let level: Double = try #require(sound["level"]?.number)
        let value: Double = try #require(sound["value"]?.number)
        #expect(value >= level)
        #expect(sound["quote"]?.fields?["last"] != nil)
        let silent = try #require(about.first { $0.event == "crossed-in-silence" })
        #expect(silent["why"]?.text?.isEmpty == false)
        let deliveries = lines.filter { $0.kind == .alert && $0.event == "told" }
        let told = try #require(deliveries.first { $0["of"]?.text == "a52" })
        #expect(told["macOS"]?.flag == false)
        #expect(told["leftOut"]?.fields?["macOS"]?.text?.isEmpty == false)
    }

    @Test("A list was not saved: the file and the error of macOS are there, and the act counts as refused")
    func listNotSaved() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-list")
        let data = root.appendingPathComponent("data")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: data.path)
            try? FileManager.default.removeItem(at: root)
        }
        let lines = try await log(keeping: root) { store, _, _ in
            let list = try #require(store.watchlists.first { $0.id == "mine" })
            let symbol: String = try #require(list.symbols.first)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: data.path)
            await store.removeSymbol(symbol, fromWatchlist: list.id)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: data.path)
        }
        let acts = lines.filter { $0.kind == .do && $0.event == "remove-symbol" }
        let act = try #require(acts.last)
        #expect(act["result"]?.text == "refused")
        let failures = lines.filter { $0.kind == .data && $0.event == "not-written" }
        let failed = try #require(failures.last)
        #expect(failed["file"]?.text?.contains("watchlists") == true)
        #expect(failed["error"] != nil)
    }

    @Test("A setting that the disk does not take is refused, and one that it takes is done")
    func settingNotSaved() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-setting")
        let folder = root.appendingPathComponent("config")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: root)
        }
        let lines = try await log(keeping: root) { store, _, _ in
            try await store.setTheme(.dark)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            await #expect(throws: StorageError.self) { try await store.setTheme(.light) }
            await #expect(throws: StorageError.self) { try await store.changeSetting(.launchPage(.trade)) }
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
        #expect(lines.filter { $0.event == "set-theme" }.map { $0["result"]?.text } == ["done", "refused"])
        let change = try #require(lines.last { $0.event == "change-setting" })
        #expect(change["result"]?.text == "refused")
        #expect(change["change"]?.text?.contains("launchPage") == true)
    }

    @Test("The lock: when it closed and why, and when it opened")
    func lockAndUnlock() async throws {
        let lines = try await log { store, _, _ in
            _ = await store.lockWorkspace()
            _ = await store.enterLockPINText("918273")
            _ = await store.enterLockPINText("123456")
        }
        let app = lines.filter { $0.kind == .app && ["lock", "wrong-pin", "unlock"].contains($0.event) }
        #expect(app.map(\.event) == ["lock", "wrong-pin", "unlock"])
        #expect(app[1]["inARow"]?.number == 1)
        #expect(!lines.contains { String(describing: $0.fields).contains("918273") })
        #expect(app.first?["why"]?.text == "manual")
        #expect(!lines.contains { String(describing: $0.fields).contains("123456") })
    }

    @Test("Settings, Data Budget: the log with its size and days, and Show in Finder opens its folder")
    func rowInSettings() async throws {
        var shown: [URL] = []
        let lines = try await log { store, _, _ in
            store.openSettings(pane: .dataBudget)
            let settings = SettingsViewModel(store: store)
            #expect(settings.pane == .dataBudget)
            settings.showFolder = { shown.append($0); return true }
            @MainActor func button() -> SettingsButton? {
                for section in settings.sections {
                    guard case .rows(let rows) = section.content else { continue }
                    for row in rows {
                        if case .button(let button) = row.control, button.command == .showLog { return button }
                    }
                }
                return nil
            }
            for _ in 0..<200 where button()?.offReason != nil { try await Task.sleep(for: .milliseconds(20)) }
            let found = try #require(button())
            #expect(found.offReason == nil)
            #expect(found.text == "0.1 MB, 1 day")
            #expect(found.title == "Show in Finder")
            await settings.perform(found.command)
        }
        #expect(shown.map(\.lastPathComponent) == ["logs"])
        let act = lines.first { $0.event == "show-log" }
        #expect(act?.kind == .do)
        #expect(act?["result"]?.text == "done")
    }

    @Test("Keel was ended by force: the next run names the one without an end, and its last lines are there")
    func endedByForce() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-force")
        defer { try? FileManager.default.removeItem(at: root) }
        var first: LogWriter? = LogWriter(rootDirectory: root)
        let run = try #require(first?.run)
        first?.log.write(.press, "click", ["name": "Buy"])
        // As a process that is gone leaves it: the mark of the run stays, and nobody holds it.
        let marks = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("logs"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "running" }
        let copies = try marks.map { ($0, try Data(contentsOf: $0)) }
        first?.end(why: "test")
        first = nil
        for (url, data) in copies { try data.write(to: url) }
        let next = LogWriter(rootDirectory: root)
        #expect(next.unfinishedRuns == [run])
        next.end(why: "test")
        #expect(LogReader(rootDirectory: root).lines(run: run).contains { $0.kind == .press })
    }

    // MARK: - What cannot be, and more than one account

    @Test("Late answers, a change of the account and an order without an answer have their lines, and no account number")
    func forTwoAccounts() async throws {
        let lines = try await log { store, _, _ in
            let (old, new) = (AccountNumber(written: "DU5550001"), AccountNumber(written: "DU5550002"))
            store.logAccountChange(from: old, to: new, by: "gateway", step: "done")
            store.logLateAnswer("positions", account: old, ["count": 3])
            store.logOrderWithoutAnswer(id: "77", isChange: false)
        }
        #expect(lines.contains { $0.event == "change-account" && $0["by"]?.text == "gateway" })
        #expect(lines.contains { $0.event == "late-answer-dropped" && $0["what"]?.text == "positions" })
        #expect(lines.contains { $0.kind == .order && $0.event == "no-answer" && $0["id"]?.text == "77" })
        #expect(!lines.contains { String(describing: $0.fields).contains("DU555000") })
    }

    @Test("Another account, picked by the person or named by IB Gateway: one line each, the draft ends with the account, and nothing is a fault")
    func accountChanges() async throws {
        let lines = try await log { store, broker, _ in
            await store.gatewaySignsIn(to: [CanonicalMarket.accountId, CanonicalMarket.liveAccountId])
            await store.changeAccount(to: CanonicalMarket.accountId)
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            await store.changeAccount(to: CanonicalMarket.liveAccountId)
            broker.publishForTests([.positionsUpdated(accountId: CanonicalMarket.accountId, positions: [])])
            await store.flushBrokerEvents()
            await store.gatewaySignsIn(to: [CanonicalMarket.accountId])
            #expect(store.shownAccount == CanonicalMarket.accountId)
        }
        let changes = lines.filter { $0.event == "change-account" }
        #expect(changes.map { "\($0["by"]?.text ?? "") \($0["result"]?.text ?? "")" }
            == ["person refused", "person done", "gateway done"], "\(changes.map(\.fields))")
        #expect(changes.last?["from"]?.fields?["account"] != changes.last?["to"]?.fields?["account"])
        #expect(lines.contains { $0.event == "late-answer-dropped" && $0["what"]?.text == "positionsUpdated" })
        #expect(lines.contains { $0.kind == .order && $0.event == "discarded" })
        #expect(!lines.contains { $0.kind == .fault })
    }

    @Test("A try to connect, its refusal and a connection that is lost are one line each, and the start says when it stands")
    func connections() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-connects")
        defer { try? FileManager.default.removeItem(at: folder) }
        let writer = LogWriter(rootDirectory: folder)
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, log: writer.log)
        await broker.meetConnections(with: .refuses(.notConnected))
        let (store, _) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock,
            rootDirectory: folder, logWriter: writer
        )
        await store.open()
        await store.connect()
        #expect(store.firstConnection == .refused(.notConnected))
        await broker.meetConnections(with: nil)
        await store.connect()
        #expect(store.connectionState.isConnected)
        await broker.setConnectionUp(false)
        await store.flushBrokerEvents()
        await store.shutdown()
        writer.end(why: "test")

        let lines = LogReader(rootDirectory: folder).lines()
        let tries = lines.filter { $0.kind == .broker && $0.event == "connect" }
        #expect(tries.map { $0["error"] != nil } == [true, false])
        let starts = lines.filter { $0.kind == .app && $0["part"]?.text == "broker" }
        #expect(starts.map(\.event) == ["not-started", "started"])
        #expect(lines.filter { $0.event == "connection" && $0.kind == .broker && $0["state"]?.text == "reconnecting" }.count == 1)
        #expect(lines.contains { $0.kind == .app && $0.event == "started" && $0["part"]?.text == "kept-files" })
    }

    @Test("Who asked stands in the line of a question")
    func whoAsked() async throws {
        let lines = try await log { store, _, _ in
            await store.selectSymbol("NVDA", page: .trade)
            await store.flushBrokerEvents()
        }
        #expect(lines.contains { $0.kind == .broker && $0["for"]?.text != nil })
        #expect(lines.contains { $0.kind == .app && $0.event == "started" && $0["part"]?.text == "broker" })
        #expect(lines.contains { $0.kind == .view && $0.event == "symbol" && $0["to"]?.text == "NVDA" }
            || lines.contains { $0.kind == .view && $0.event == "page" && $0["to"]?.text == "trade" })
    }
}

/// The threads of the orders by themselves.
@Suite("KeelCore A52 — one number for one order")
@MainActor
struct OrderThreadsTests {
    @Test("Two drafts have two numbers, a draft that is thrown away gives its number up, and an order keeps its own")
    func numbers() throws {
        let threads = OrderThreads(log: .silent, clock: TestClock())
        #expect(threads.number(of: .order(id: "1")) == threads.number(of: .order(id: "1")))
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-threads")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(rootDirectory: root)
        let real = OrderThreads(log: writer.log, clock: TestClock())
        let one = real.number(of: .draft(contractId: "NVDA"))
        #expect(real.number(of: .draft(contractId: "MU")) != one)
        #expect(real.number(of: .draft(contractId: "NVDA")) == one)
        real.draftDiscarded(contractId: "NVDA")
        #expect(real.number(of: .draft(contractId: "NVDA")) != one)
        writer.end(why: "test")
    }
}
