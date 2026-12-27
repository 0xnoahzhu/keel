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
        GatewayChoice(host: host, port: port, clientId: clientId, isReadOnly: isReadOnly)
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

@Suite("H02: the person says where IB Gateway is", .serialized, .timeLimit(.minutes(3)))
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

    private func line(_ model: SettingsViewModel) -> SettingsConnection? {
        guard case .connection(let line)? = rows(model)["gateway.signedIn"]?.control else { return nil }
        return line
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

    private func banner(_ store: KeelStore) -> (title: String, body: String, after: String, button: String)? {
        guard case .lost(_, _, let title, let body, let after, let button, _)? = store.connectionBanner else { return nil }
        return (title, body, after, button)
    }

    private func connects(_ store: KeelStore) async {
        await comes("connected, and the account is here") { store.connectionState.isConnected && !store.isAwaitingFirstConnection && !store.livePositions.isEmpty }
    }

    @Test("A112: a new person: nothing is tried without an address, one half of it is not enough, and with the other Connect connects", arguments: [true, false])
    func typedByANewPerson(_ hostFirst: Bool) async throws {
        try await rig { rig in
            try await rig.opens { app, store in
                #expect(store.isOnGateway && store.simulationControl == nil && !store.isDemo)
                #expect(store.lacksGatewayAddress && store.firstConnection == .withoutAddress && store.readOnlyReasons == [.keel])
                let line = try #require(banner(store))
                #expect(line == ("Not connected.", "Type the host and the port of TWS or IB Gateway.", "", ""))
                let reconnect = try #require(CommandRouter.menus(for: store.commandMenuState(), localizer: store.localizer)
                    .flatMap(\.entries).compactMap { if case .item(let item) = $0 { item } else { nil } }.first { $0.id == .reconnect })
                #expect(!reconnect.isEnabled && reconnect.disabledReason == line.body)
                // Neither the command, nor the switch, nor time tries anything.
                await store.reconnectNow()
                try await store.changeSetting(.autoReconnect(false))
                try await store.changeSetting(.autoReconnect(true))
                let start = rig.clock.now
                await comes("a minute later") { rig.clock.now.timeIntervalSince(start) > 60 }
                #expect(store.firstConnection == .withoutAddress && store.firstConnectionDesk.number == 0)
                #expect(store.notificationEntries.isEmpty)

                let model = try settings(app)
                #expect(rows(model)["gateway.signedIn"]?.label == line.title && rows(model)["gateway.signedIn"]?.help == line.body)
                #expect(self.line(model)?.offReason == "Type the host and the port first." && self.line(model)?.connectTitle == "Connect")
                let host = { await types(AppOverMockGateway.host, in: .gatewayHost, model) }
                let port = {
                    await types("70000", in: .gatewayPort, model)
                    #expect(store.gatewayChoice.port == nil)
                    await types(String(AppOverMockGateway.port), in: .gatewayPort, model)
                }
                if hostFirst { await host() } else { await port() }
                #expect(store.firstConnection == .withoutAddress && banner(store)?.body == line.body)
                let written = try await rig.written()
                #expect(written.place == nil && written == store.gatewayChoice, "Typed by halves it is kept too.")
                if hostFirst { await port() } else { await host() }
                // Leaving a field never connects (A120).
                let typed = rig.clock.now
                await comes("a minute later") { rig.clock.now.timeIntervalSince(typed) > 60 }
                #expect(store.firstConnectionDesk.number == 0 && !store.connectionState.isConnected && !store.lacksGatewayAddress)
                #expect(banner(store)?.body == "The address is typed. Press Connect to use it." && banner(store)?.button == "Connect")
                #expect(self.line(model)?.offReason == nil && self.line(model)?.isHelpPrivate == true)
                #expect(rows(model)["gateway.signedIn"]?.help == "Connect uses \(AppOverMockGateway.host), port \(AppOverMockGateway.port).")
                #expect(await model.returnPressed(in: .gatewayPort) == nil)
                await connects(store)
                #expect(self.line(model)?.connectedText == "Connected" && self.line(model)?.login?.isLive == false)
                #expect(!store.livePositions.isEmpty && store.shownAccount?.mode == .paper && store.gatewayInfo?.clientId == 41)
                #expect(store.readOnlyReasons == [.keel])
            }
            try await rig.opens { _, store in await connects(store) }
        }
    }

    @Test("A112: with Reconnect automatically off the whole address is tried once")
    func withoutTheSwitch() async throws {
        try await rig { rig in
            await rig.gateway.failConnections(with: .connectionRefused("not open yet"))
            try await rig.opens { app, store in
                let model = try settings(app)
                await model.perform(.autoReconnect(false))
                await types(AppOverMockGateway.host, in: .gatewayHost, model)
                await types(String(AppOverMockGateway.port), in: .gatewayPort, model)
                await model.perform(.connect)
                await comes("refused") { store.firstConnection == .refused(.gatewayProblem(.refused)) }
                #expect(banner(store)?.after == "" && banner(store)?.button == "Connect" && store.firstConnectionDesk.retry == nil)
                await rig.gateway.failConnections(with: nil)
                await store.reconnectNow()
                #expect(store.connectionState.isConnected)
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
                let line = try #require(banner(store))
                #expect(line.title == "Not connected." && line.body.hasPrefix("TWS or IB Gateway refused the connection.") && line.after == "Keel keeps trying." && line.button == "Connect")
                let model = try settings(app)
                // Connect takes the field that still has the keyboard.
                model.typeField(.gatewayPort, String(AppOverMockGateway.port))
                #expect(self.line(model)?.offReason == nil)
                await model.perform(.connect)
                await connects(store)
                #expect(try await rig.written().port == AppOverMockGateway.port)
            }
        }
    }

    @Test("A112: an address changed while connected: Keel stays until Connect is pressed, says what is wrong with the other one, and goes on trying; changed back, it is as before")
    func changedWhileConnected() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            try await rig.opens { app, store in
                await connects(store)
                let model = try settings(app), account = store.shownAccount
                let former = "Keel is still connected to the former address."
                @MainActor func row() -> SettingsRow? { rows(model)["gateway.signedIn"] }
                for (field, other, before) in [(SettingsField.gatewayPort, "4322", "4321"), (.gatewayClientId, "50", "41"), (.gatewayHost, "elsewhere.example", AppOverMockGateway.host)] {
                    await types(other, in: field, model)
                    #expect(row()?.label == former && self.line(model)?.login == nil && self.line(model)?.connectedText == nil)
                    #expect(store.connectionState.isConnected && store.connectionState.accountId == account)
                    await types(before, in: field, model)
                    #expect(row()?.label == "Signed in to" && self.line(model)?.connectedText == "Connected")
                }
                #expect(store.lastDisconnectedAt == nil, "The connection never ended.")

                await types("4322", in: .gatewayPort, model)
                #expect(self.line(model)?.connectTitle == "Connect" && self.line(model)?.offReason == nil)
                await model.perform(.connect)
                #expect(!store.connectionState.isConnected && row()?.label != former)
                await comes("the reason") { banner(store)?.body.hasPrefix("TWS or IB Gateway refused the connection.") == true }
                #expect(banner(store)?.after == "Keel keeps trying.")
                let tries = store.gatewayDesk.attempt
                await comes("tried again by itself") { store.gatewayDesk.attempt > tries + 1 }

                await types("4321", in: .gatewayPort, model)
                await model.perform(.connect)
                await connects(store)
                #expect(store.shownAccount == account && !store.livePositions.isEmpty && store.gatewayDesk.retry == nil)
                await comes("the outage is over") { store.activeOutageNotificationId == nil }
            }
        }
    }

    @Test("A112: IB Gateway waits for IBKR, and another address is typed: with Connect Keel leaves it for the other one", arguments: [true, false])
    func whileIBKRIsAway(_ fromTheStart: Bool) async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            if fromTheStart { await rig.gateway.loseServer() }
            try await rig.opens { app, store in
                if fromTheStart {
                    await comes("IBKR is away") { store.isWithoutServersFromStart }
                } else {
                    await connects(store)
                    await rig.gateway.loseServer()
                    await comes("IBKR is away") { store.areServersAway }
                }
                let model = try settings(app)
                await types("4322", in: .gatewayPort, model)
                await model.perform(.connect)
                await comes("the other one was tried") { banner(store)?.body.hasPrefix("TWS or IB Gateway refused the connection.") == true }
                await rig.gateway.restoreServer(keepingData: true)
                await types("4321", in: .gatewayPort, model)
                await model.perform(.connect)
                await connects(store)
            }
        }
    }

    @Test("A112: Connect makes the other connection at once, with another client number, and the account is the one of the login there")
    func anotherLogin() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            try await rig.opens { app, store in
                await connects(store)
                let model = try settings(app), before = store.shownAccount
                await types("50", in: .gatewayClientId, model)
                await rig.gateway.setAccountsList("DU0000042")
                // Pressed twice: the second one does not end what the first one makes.
                async let first: Void = model.perform(.connect)
                async let second: Void = model.perform(.connect)
                _ = await (first, second)
                await comes("at the other one") { store.connectionState.isConnected && store.gatewayInfo?.clientId == 50 }
                #expect(store.shownAccount?.text == "DU0000042" && store.shownAccount != before && self.line(model)?.connectedText == "Connected")
                #expect(await rig.gateway.requests(named: "StartApiRequest").count == 2, "One connection before, one after.")
            }
        }
    }

    @Test("A112: no file and no word alone opens the simulated market; only a copy of the hidden hand can ask for it")
    func neverSimulated() async throws {
        try await rig { rig in
            let disk = try DiskStore(rootDirectory: rig.root)
            try FileManager.default.createDirectory(at: disk.configDirectory, withIntermediateDirectories: true)
            let text = #"{"schemaVersion":1,"market":"simulated","host":"gateway.example","port":4321,"clientId":41,"isReadOnly":true}"#
            try Data(text.utf8).write(to: disk.gatewayChoiceFileURL)
            rig.environment = ["KEEL_TEST_SIMULATED": "1"]
            try await rig.opens { _, store in
                #expect(store.isOnGateway && store.simulationControl == nil)
                await connects(store)
            }
        }
        #expect(!AppDelegate.opensSimulatedMarket(by: [:]) && !AppDelegate.opensSimulatedMarket(by: ["KEEL_HAND": "/hand"]))
        #expect(!AppDelegate.opensSimulatedMarket(by: ["KEEL_TEST_SIMULATED": "1", "KEEL_HAND": ""]))
        #expect(AppDelegate.opensSimulatedMarket(by: ["KEEL_TEST_SIMULATED": "1", "KEEL_HAND": "/hand"]))
        for word in ["KEEL_HAND_REAL", "KEEL_TEST_REHEARSAL"] {
            #expect(!AppDelegate.opensSimulatedMarket(by: ["KEEL_TEST_SIMULATED": "1", "KEEL_HAND": "/hand", word: "1"]))
        }
    }

    @Test("A112: until macOS is answered about the local network, the line says that it may be asking, and Keel goes on by itself")
    func localNetwork() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            await rig.gateway.failConnections(with: .noWay)
            try await rig.opens { app, store in
                await comes("the first refusal") { store.firstConnection == .refused(.gatewayProblem(.localNetwork)) }
                let line = try #require(banner(store)), model = try settings(app)
                #expect(line.body.hasPrefix("The system may be asking") && line.after == "Keel keeps trying.")
                let inSettings = try #require(rows(model)["gateway.signedIn"]?.help)
                #expect(inSettings.hasPrefix("The system may be asking") && inSettings.contains("Privacy & Security"))
                #expect(line.body.count < 100, "It is one line beside two buttons, and Keel keeps trying stands behind it.")
                for text in [line.body, inSettings] { #expect(!text.contains("host") && !text.contains("port")) }
                await rig.gateway.failConnections(with: nil)
                await connects(store)
            }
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
                await types(AppOverMockGateway.host, in: .gatewayHost, model)
                await types(String(AppOverMockGateway.port), in: .gatewayPort, model)
                await model.perform(.connect)
                await connects(store)
                try await holds("after Reset Keel")
            }
        }
    }

    @Test("After Reset Keel nobody has typed an address, nothing is tried, and Keel views only, whatever it did before")
    func resetShutsIt() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice(isReadOnly: false))
            try await rig.opens { app, store in
                await comes("connected") { store.connectionState.isConnected }
                #expect(store.tradeGate.isAllowed)
                let isReset = try await resets(store)
                #expect(isReset)
                guard case .lost(let since, _, let title, _, _, let button, _)? = store.connectionBanner else { Issue.record("There is no banner"); return }
                #expect(title == "Not connected." && since.isEmpty && button.isEmpty, "Nothing was lost.")
                #expect(store.lacksGatewayAddress && store.firstConnection == .withoutAddress && store.gatewayChoice == GatewayChoice())
                #expect(try await rig.written() == GatewayChoice(), "Reset Keel took the file along.")
                let asked = await rig.gateway.requests(named: "StartApiRequest").count, start = rig.clock.now
                #expect(asked == 1)
                await store.reconnectNow()
                await comes("a minute later") { rig.clock.now.timeIntervalSince(start) > 60 }
                #expect(await rig.gateway.requests(named: "StartApiRequest").count == asked)
                #expect(!store.connectionState.isConnected && store.livePositions.isEmpty)
                let model = try settings(app)
                await types(AppOverMockGateway.host, in: .gatewayHost, model)
                await types(String(AppOverMockGateway.port), in: .gatewayPort, model)
                await model.perform(.connect)
                await connects(store)
                #expect(store.readOnlyReasons == [.keel])
                await #expect(throws: BrokerError.self) { try await store.broker.placeOrder(try buy(store)) }
                #expect(await rig.changes() == [])
            }
        }
    }

    @Test("A112: Reset Keel while Keel is still trying: the former address is not tried any more")
    func resetWhileTrying() async throws {
        try await rig { rig in
            try await rig.write(AppOverMockGateway.choice())
            await rig.gateway.failConnections(with: .connectionRefused("not open yet"))
            try await rig.opens { _, store in
                await comes("refused, and tried again later") { store.firstConnectionDesk.retry != nil }
                let isReset = try await resets(store)
                #expect(isReset)
                await rig.gateway.failConnections(with: nil)
                let start = rig.clock.now
                await comes("two minutes later") { rig.clock.now.timeIntervalSince(start) > 120 }
                #expect(store.firstConnection == .withoutAddress && !store.connectionState.isConnected)
                #expect(await rig.gateway.requests(named: "StartApiRequest").isEmpty)
            }
        }
    }

    @Test("A damaged file: no address, and a notification names it")
    func damagedFile() async throws {
        try await rig { rig in
            let disk = try DiskStore(rootDirectory: rig.root)
            try FileManager.default.createDirectory(at: disk.configDirectory, withIntermediateDirectories: true)
            try Data("{ \"host\": \"gateway.example\"".utf8).write(to: disk.gatewayChoiceFileURL)
            try await rig.opens { _, store in
                #expect(store.lacksGatewayAddress && store.gatewayChoice == GatewayChoice())
                #expect(store.notificationEntries.contains { "\($0)".contains("gateway.json") })
            }
        }
    }

    @Test("A run without a window reads the address only when a test hands in a Gateway")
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
                let sentence = "No orders are shown while Read-Only API is on."
                store.selectPortfolioTab(.orders)
                #expect(store.portfolioViewModelImmediate().ordersTab.emptyText == sentence)
                store.selectPortfolioTab(.filled)
                #expect(store.portfolioViewModelImmediate().filledTab.emptyText == sentence)
                store.selectPortfolioTab(.cancelled)
                #expect(store.portfolioViewModelImmediate().cancelledTab.emptyText == sentence)
            }
        }
    }

    @Test("The log names the causes and the attempts, and never the address")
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
                await model.perform(.connect)
                await comes("connected") { store.connectionState.isConnected }
                await model.perform(.viewOnly(false))
            }
            var all = ""
            for file in try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false)) {
                all += (try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)) ?? ""
            }
            for word in ["refused", "unknownName", "viewOnly", "isConnectedToFormer"] { #expect(all.contains(word), "\(word)") }
            // The port stands in it (`LOG.md`), the address does not.
            #expect(!all.contains("example"), "\(all.split(separator: "\n").filter { $0.contains("example") }.prefix(3))")
        }
    }

    @Test("The client of a Gateway keeps the last minutes itself: the app does not write down its events beside them")
    func lastMinutesOnce() async throws {
        try await rig { rig in
            rig.log = LogWriter(rootDirectory: rig.root)
            try await rig.write(AppOverMockGateway.choice())
            try await rig.opens { app, store in
                await comes("prices") { store.connectionState.isConnected && !store.effectivePositions.isEmpty }
                let kept = try #require(app.mainWindowController?.problemDesk.records?.minutes)
                let folder = try #require(await kept.putAsideNow([:]))
                #expect(try LastMinutesRecord.readFolder(folder).filter { $0.direction == .event }.isEmpty)
            }
        }
    }
}
