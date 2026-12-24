import Foundation
import KeelDomain
import KeelIB
import KeelMock
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelStorage

/// The whole app, opened as macOS opens it but without a window, over the real client and the mock gateway (`PLAN.md` H02).
///
/// The clock moves by itself as in `BrokerRig`: what Keel does "a little later" happens, and no test waits for a real second.
@MainActor
private final class AppOverMockGateway {
    nonisolated static let host = "gateway.example"
    nonisolated static let port = 4321

    let root: URL
    let clock: TestClock
    let gateway: MockGateway
    var environment: [String: String] = [:]
    var log: LogWriter?
    private let ticker: Task<Void, Never>

    init() throws {
        root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-h02-app")
        let scenario = WireScenarioBuilder.paperDay()
        let clock = TestClock(now: scenario.moment)
        self.clock = clock
        gateway = MockGateway(scenario, serverVersion: 228, clock: clock, timing: .immediate, limits: .none)
        ticker = Task {
            while (try? await Task.sleep(for: .milliseconds(2))) != nil { clock.advance(by: .milliseconds(100)) }
        }
    }

    func write(_ choice: GatewayChoice) async throws { try await DiskStore(rootDirectory: root).saveGatewayChoice(choice) }
    func written() async throws -> GatewayChoice { try await DiskStore(rootDirectory: root).loadGatewayChoice() }

    static func choice(port: Int = port, isReadOnly: Bool = true, clientId: Int = 41) -> GatewayChoice {
        GatewayChoice(market: .gateway, host: host, port: port, clientId: clientId, isReadOnly: isReadOnly)
    }

    /// Opens Keel, lets `work` look at it, and quits it the ordinary way.
    func opens(_ work: (AppDelegate, KeelStore) async throws -> Void) async throws {
        let gateway = gateway
        let app = AppDelegate(
            isHeadless: true, customRootDirectory: root, customClock: clock, logWriter: log,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                var session = IBClientConfiguration()
                session.isReadOnly = isReadOnly
                session.isForcedReadOnly = isForced
                // The clock runs far ahead of a busy Mac: no answer is late here.
                session.heartbeatIntervalSeconds = 1_000_000
                session.handshakeTimeoutSeconds = 1_000_000
                var configuration = IBBrokerConfiguration(host: place.host, port: place.port)
                configuration.autoReconnect = autoReconnect
                configuration.answerSeconds = 1_000_000
                configuration.loadSeconds = 1_000_000
                configuration.orderAnswerSeconds = 100_000
                configuration.cancelAnswerSeconds = 100_000
                let client = IBClient(
                    place: place,
                    transportTo: { place in
                        guard place.host == Self.host else { throw IBTransportError.unknownName }
                        guard place.port == Self.port else { throw IBTransportError.connectionRefused("at port \(place.port)") }
                        return try await gateway.openTransport()
                    },
                    configuration: session, clock: clock, log: log
                )
                return IBBroker(client: client, configuration: configuration)
            },
            environment: environment
        )
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        do { try await work(app, store) } catch {
            await app.performGracefulQuit()
            throw error
        }
        await app.performGracefulQuit()
    }

    func ends() async {
        ticker.cancel()
        await gateway.shutDown()
        try? FileManager.default.removeItem(at: root)
    }

    /// Every message that places, changes, cancels or exercises. A preview is a `placeOrder` too, and none is asked for here.
    func changes() async -> [String] {
        let kinds: Set = ["PlaceOrderRequest", "CancelOrderRequest", "GlobalCancelRequest", "ExerciseOptionsRequest"]
        return await gateway.requests.map(\.message.name).filter(kinds.contains)
    }
}

@MainActor
private func comes(_ what: String, _ isTrue: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    let end = ContinuousClock.now + .seconds(60)
    while await !isTrue() {
        guard ContinuousClock.now < end else {
            Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@Suite("H02: the person chooses the market", .serialized, .timeLimit(.minutes(3)))
@MainActor
struct ChoosingTheMarketTests {
    private func rig(_ work: (AppOverMockGateway) async throws -> Void) async throws {
        let rig = try AppOverMockGateway()
        do { try await work(rig) } catch {
            await rig.ends()
            throw error
        }
        await rig.ends()
    }

    private func settings(_ app: AppDelegate) throws -> SettingsViewModel {
        app.store?.openSettings(pane: .connection)
        return try #require(app.mainWindowController).settingsWindowController.viewModel
    }

    private func rows(_ model: SettingsViewModel) -> [String: SettingsRow] {
        Dictionary(model.sections.flatMap { section -> [SettingsRow] in
            if case .rows(let rows) = section.content { rows } else { [] }
        }.map { ($0.id, $0) }) { first, _ in first }
    }

    private func types(_ text: String, in field: SettingsField, _ model: SettingsViewModel) async {
        model.typeField(field, text)
        await model.commitField(field)
    }

    /// Forgot PIN? and the word RESET, as the lock screen does it.
    private func resets(_ store: KeelStore) async throws -> Bool {
        _ = try await store.lockManager.setInitialPIN("123456", lockImmediately: false)
        #expect(await store.lockWorkspace())
        let model = LockScreenViewModel(store: store)
        await model.openReset()
        await model.typeResetText("RESET")
        return await model.confirmReset()
    }

    private func buy(_ store: KeelStore) throws -> BrokerOrderRequest {
        BrokerOrderRequest(
            accountId: try #require(store.shownAccount), contract: try .stock("AAPL"), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 10
        )
    }

    @Test("Nothing chosen: the simulated market. The address typed, Keel opened again: the Gateway, and nothing invented")
    func typedAndOpenedAgain() async throws {
        try await rig { rig in
            try await rig.opens { app, store in
                #expect(store.simulationControl != nil && !store.isOnGateway && !store.isReadOnlyAPI && store.tradeGate.isAllowed)
                let model = try settings(app)
                #expect(rows(model)["gateway.host"] == nil && rows(model)["market.waits"] == nil)
                await model.perform(.market(.gateway))
                #expect(rows(model)["market.noAddress"]?.help?.contains("Type the host") == true)
                #expect(rows(model)["market.waits"] == nil, "Without an address the next start is the same one.")
                await types(AppOverMockGateway.host, in: .gatewayHost, model)
                await types("70000", in: .gatewayPort, model)
                #expect(store.gatewayChoice.port == nil)
                await types(String(AppOverMockGateway.port), in: .gatewayPort, model)
                #expect(rows(model)["market.waits"]?.label == "Takes effect when Keel opens again.")
                #expect(!store.isOnGateway && store.tradeGate.isAllowed, "This run goes on as it is.")
                var quits = 0
                store.quitKeel = { quits += 1 }
                await model.perform(.quit)
                #expect(quits == 1)
            }
            #expect(await rig.gateway.requests.isEmpty)
            try await rig.opens { app, store in
                #expect(store.isOnGateway && store.simulationControl == nil)
                await comes("connected") { store.connectionState.isConnected }
                #expect(store.gatewayInfo?.clientId == 41 && store.shownAccount?.mode == .paper)
                #expect(store.readOnlyReasons == [.keel])
                let model = try settings(app)
                #expect(rows(model)["market.waits"] == nil)
            }
        }
    }

    @Test("A wrong port is corrected without opening Keel again")
    func wrongPort() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice(port: 1))
            try await rig.opens { app, store in
                #expect(store.isAwaitingFirstConnection && store.firstConnection != .connecting)
                #expect(store.firstConnectionSentence == store.sentence(for: .refused))
                guard case .lost(_, _, let title, let body, let after, let button, _)? = store.connectionBanner else {
                    Issue.record("There is no banner")
                    return
                }
                #expect(title == "Not connected." && body.hasPrefix("IB Gateway refused the connection.") && after == "Keel keeps trying." && button == "Connect")
                let model = try settings(app)
                await types(String(AppOverMockGateway.port), in: .gatewayPort, model)
                #expect(rows(model)["market.waits"] == nil)
                await comes("connected by itself") { store.connectionState.isConnected }
                await types("4322", in: .gatewayPort, model)
                #expect(rows(model)["market.waits"] != nil && store.connectionState.isConnected, "It holds until Keel opens again.")
            }
            #expect(try await rig.written().port == 4322)
        }
    }

    @Test("A Gateway that is opened a minute after Keel")
    func laterThanKeel() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            await rig.gateway.failConnections(with: .connectionRefused("not open yet"))
            try await rig.opens { _, store in
                let start = rig.clock.now
                await comes("a minute later") { rig.clock.now.timeIntervalSince(start) > 60 }
                #expect(store.isAwaitingFirstConnection)
                await rig.gateway.failConnections(with: nil)
                await comes("connected by itself") { store.connectionState.isConnected && !store.livePositions.isEmpty }
                #expect(store.connectionBanner != nil, "It views only, and says so.")
            }
        }
    }

    @Test("Another account than a paper one: said, left, and not tried again until the person says so")
    func notPaper() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            await rig.gateway.setAccountsList("U1234567")
            try await rig.opens { _, store in
                #expect(store.firstConnectionSentence?.contains("paper accounts only") == true)
                guard case .lost(_, _, _, _, let after, _, _)? = store.connectionBanner else { Issue.record("There is no banner"); return }
                #expect(after.isEmpty, "Nobody tries again, and nobody says so.")
                let start = rig.clock.now
                let asked = await rig.gateway.requests.count
                // In steps of five seconds: the tenths of the ticker are 6000 turns of the app, too many for a busy Mac.
                await comes("ten minutes later") {
                    rig.clock.advance(by: .seconds(5))
                    return rig.clock.now.timeIntervalSince(start) > 600
                }
                #expect(await rig.gateway.requests.count == asked)
                await rig.gateway.setAccountsList(nil)
                await store.reconnectNow()
                #expect(store.connectionState.isConnected)
            }
        }
    }

    @Test("Each reason has a sentence of its own, in both languages, without an address")
    func sentences() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await store.changeSetting(.language(language))
            let all = GatewayProblem.allCases.map { store.sentence(for: $0) }
            #expect(Set(all).count == GatewayProblem.allCases.count && !all.contains { $0.contains("gateway.problem") || $0.contains("%") }, "\(all)")
            #expect(store.sentence(for: .clientNumberInUse).contains("41"))
            for error in GatewayProblem.allCases.map(BrokerError.gatewayProblem) + [.readOnlyAPI(code: 0, message: BrokerError.viewOnlyMessage)] {
                let isChanged = store.explained(error.description) != error.description
                #expect(isChanged == (language == .simplifiedChinese), "\(error)")
            }
        }
        await store.shutdown()
    }

    @Test("The switch works at once in both directions: nothing leaves while it is on, and an order arrives when it is off")
    func theSwitch() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            try await rig.opens { app, store in
                await comes("connected") { store.connectionState.isConnected }
                let gate = store.tradeGate
                #expect(!gate.isAllowed && gate.blockReason == .viewOnlyInKeel(isForced: false) && gate.reason.contains("Settings \u{203A} Connection"))
                await #expect(throws: KeelStoreOrderGateError.self) { try await store.placeOrder(try buy(store)) }
                // Past the gate stands the lock.
                await #expect(throws: BrokerError.readOnlyAPI(code: 0, message: BrokerError.viewOnlyMessage)) { try await store.broker.placeOrder(try buy(store)) }
                #expect(await rig.changes() == [])

                let model = try settings(app)
                await model.perform(.viewOnly(false))
                let written = try await rig.written()
                #expect(!written.isReadOnly)
                #expect(store.tradeGate.isAllowed && store.connectionBanner == nil && store.readOnlyReasons == [])
                _ = try await store.placeOrder(try buy(store))
                #expect(await rig.changes() == ["PlaceOrderRequest"])

                await model.perform(.viewOnly(true))
                let writtenAgain = try await rig.written()
                #expect(writtenAgain.isReadOnly)
                #expect(store.readOnlyReasons == [.keel] && !store.tradeGate.isAllowed)
                await #expect(throws: KeelStoreOrderGateError.self) { try await store.cancelAllOrders(in: try #require(store.shownAccount)) }
                #expect(await rig.changes() == ["PlaceOrderRequest"])
            }
        }
    }

    @Test("Opened for reading only: neither the file, nor Settings, nor Reset Keel lets anything out", arguments: ["KEEL_READ_ONLY", "KEEL_HAND"])
    func forced(_ word: String) async throws {
        try await rig { rig in
            rig.environment = [word: "1"]
            try await rig.write(AppOverMockGateway.choice(isReadOnly: false))
            try await rig.opens { app, store in
                await comes("connected") { store.connectionState.isConnected }
                @MainActor func holds(_ place: Comment) async throws {
                    let (reasons, gate) = (store.readOnlyReasons, store.tradeGate)
                    #expect(reasons.contains(.forced) && gate.blockReason == .viewOnlyInKeel(isForced: true), place)
                    let order = try buy(store)
                    await #expect(throws: BrokerError.self, place) { try await store.broker.placeOrder(order) }
                    #expect(await rig.changes() == [], place)
                }
                try await holds("at first")
                let model = try settings(app)
                guard case .toggle(let toggle)? = rows(model)["market.viewOnly"]?.control else { Issue.record("There is no switch"); return }
                #expect(toggle.isOn && toggle.change == nil && toggle.offReason == "This copy was opened for reading only.")
                #expect(await !store.changeGateway(.viewOnly(false)))
                try await holds("after Settings")
                let isReset = try await resets(store)
                #expect(isReset)
                await store.reconnectNow()
                await comes("connected again") { store.connectionState.isConnected }
                try await holds("after Reset Keel")
            }
            #expect(try await rig.written() == GatewayChoice(), "Reset Keel took the file along.")
        }
    }

    @Test("After Reset Keel this run views only, whatever it did before")
    func resetShutsIt() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice(isReadOnly: false))
            try await rig.opens { _, store in
                await comes("connected") { store.connectionState.isConnected }
                #expect(store.tradeGate.isAllowed)
                let isReset = try await resets(store)
                #expect(isReset)
                guard case .lost(let since, _, let title, _, _, let button, _)? = store.connectionBanner else { Issue.record("There is no banner"); return }
                #expect(title == "Not connected." && since.isEmpty && button == "Connect", "Nothing was lost.")
                await store.reconnectNow()
                await comes("connected again") { store.connectionState.isConnected }
                #expect(store.readOnlyReasons == [.keel])
                await #expect(throws: BrokerError.self) { try await store.broker.placeOrder(try buy(store)) }
                #expect(await rig.changes() == [])
            }
        }
    }

    @Test("A damaged file: the simulated market, and a notification names it")
    func damagedFile() async throws {
        try await rig { rig in
            let disk = try DiskStore(rootDirectory: rig.root)
            try FileManager.default.createDirectory(at: disk.configDirectory, withIntermediateDirectories: true)
            try Data("{ \"host\": \"gateway.example\"".utf8).write(to: disk.gatewayChoiceFileURL)
            try await rig.opens { _, store in
                #expect(!store.isOnGateway && store.gatewayChoice == GatewayChoice())
                #expect(store.notificationEntries.contains { "\($0)".contains("gateway.json") })
            }
        }
    }

    @Test("A run without a window reads the choice only when a test hands in a Gateway")
    func snapshots() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            let app = AppDelegate(isHeadless: true, customRootDirectory: rig.root, customClock: TestClock())
            await app.bootstrapWorkspace()
            #expect(app.store?.isOnGateway == false && app.store?.gatewayChoice == GatewayChoice())
            await app.performGracefulQuit()
        }
    }

    @Test("While the Gateway hides its orders, Orders and Filled say so")
    func hiddenOrders() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            await rig.gateway.setReadOnly(true)
            try await rig.opens { _, store in
                await comes("connected") { store.connectionState.isConnected && store.gatewayInfo?.showsOrders == false }
                #expect(store.readOnlyReasons == [.keel, .gateway])
                let sentence = "IB Gateway does not show orders while its Read-Only API is on."
                store.selectPortfolioTab(.orders)
                #expect(store.portfolioViewModelImmediate().ordersTab.emptyText == sentence)
                store.selectPortfolioTab(.filled)
                #expect(store.portfolioViewModelImmediate().filledTab.emptyText == sentence)
                store.selectPortfolioTab(.cancelled)
                #expect(store.portfolioViewModelImmediate().cancelledTab.emptyText == sentence)
            }
        }
    }

    @Test("The log names the market, the causes and the attempts, and never the address")
    func theLog() async throws {
        try await rig { rig in
            let folder = rig.root.appendingPathComponent("logs", isDirectory: true)
            let writer = LogWriter(rootDirectory: rig.root)
            rig.log = writer
            try await rig.write(AppOverMockGateway.choice(port: 1))
            try await rig.opens { app, store in
                let model = try settings(app)
                await types("elsewhere.example", in: .gatewayHost, model)
                await store.reconnectNow()
                await types(AppOverMockGateway.host, in: .gatewayHost, model)
                await types(String(AppOverMockGateway.port), in: .gatewayPort, model)
                await comes("connected") { store.connectionState.isConnected }
                await model.perform(.viewOnly(false))
            }
            var all = ""
            for file in try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false)) {
                all += (try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)) ?? ""
            }
            for word in ["refused", "unknownName", "viewOnly", "waitsForNextStart"] { #expect(all.contains(word), "\(word)") }
            // The port stands in it (`LOG.md`), the address does not.
            #expect(!all.contains("example"), "\(all.split(separator: "\n").filter { $0.contains("example") }.prefix(3))")
        }
    }
}
