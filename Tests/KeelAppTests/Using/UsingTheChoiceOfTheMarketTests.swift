import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// What only a real Gateway has, for a window over the simulated market: it keeps what it was told.
private actor StandInGateway: BrokerGatewayControl {
    private(set) var switches: [Bool] = []
    private(set) var places: [GatewayPlace] = []
    private(set) var reconnects: [Bool] = []

    func setReadOnly(_ isOn: Bool) { switches.append(isOn) }
    func use(_ place: GatewayPlace) { places.append(place) }
    func setAutoReconnect(_ isOn: Bool) { reconnects.append(isOn) }
}

/// H02 in the real window: the person types the address of an IB Gateway, and everything that sends is dimmed until they let it.
@Suite("Using the app: the choice of the market", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingTheChoiceOfTheMarketTests {
    private static let onGateway = GatewayChoice(market: .gateway, host: "gateway.example", port: 4321)

    private func opensConnection(_ user: AppUser) async throws {
        user.store.openSettings(pane: .connection)
        await user.turns(to: try #require(await user.opensWindow("settings")))
        await user.settle()
    }

    private func field(_ label: String, _ user: AppUser) throws -> KeelTextField {
        let fields = user.sight.views(of: KeelTextField.self).compactMap { $0 as? KeelTextField }
        return try #require(fields.first { field in
            field.subviews.contains { $0.accessibilityLabel() == label } || field.accessibilityLabel() == label
        }, "\(label)")
    }

    /// `View only in Keel`, the last switch of the page; `Reconnect automatically` stands above it.
    private func viewOnly(_ user: AppUser) throws -> KeelSwitch {
        try #require(user.sight.views(of: KeelSwitch.self).compactMap { $0 as? KeelSwitch }.max { $0.convert($0.bounds, to: nil).minY > $1.convert($1.bounds, to: nil).minY })
    }

    /// What VoiceOver reads in the window; the lines of the rows are drawn with several lines, where `nowSees` finds nothing.
    private func reads(_ text: String, _ user: AppUser) -> Bool {
        (user.window.contentView?.spokenElements ?? []).contains { $0.accessibilityLabel() == text || $0.accessibilityHelp()?.contains(text) == true }
    }

    private func types(_ text: String, into label: String, _ user: AppUser) async throws {
        try await user.click(.view(try field(label, user)))
        await user.press("a", .command)
        await user.type(text)
        await user.press(.return)
        await user.settle()
    }

    @Test("IB Gateway is chosen and its address typed: it is kept, the note says when it counts, and Quit Keel stands beside it")
    func typing() async throws {
        try await AppUser.opensKeel { user in
            try await opensConnection(user)
            #expect(user.sight.views(of: KeelTextField.self).isEmpty, "The demo market has no address.")
            try await user.click("IB Gateway")
            #expect(await user.waits { user.store.gatewayChoice.market == .gateway })
            #expect(await user.nowMisses("Quit Keel"), "Without an address nothing changes at the next start.")
            try await types("gateway.example", into: "Host", user)
            try await types("4321", into: "Port", user)
            #expect(await user.waits { user.store.gatewayChoice.place == GatewayPlace(host: "gateway.example", port: 4321, clientId: 41) })
            // A port behind the name is not taken, and the line below says what is.
            try await user.click(.view(try field("Host", user)))
            await user.type(":4321")
            #expect(await user.waits { reads("A name or an IP address, without the port.", user) })
            // It stays there with its reason until it is changed, or Esc puts the old one back (A94).
            await user.press(.return)
            #expect(await user.waits { (try? field("Host", user))?.text.contains(":4321") == true && reads("A name or an IP address, without the port.", user) })
            await user.press(.escape)
            #expect(await user.waits { (try? field("Host", user))?.text == "gateway.example" && !reads("A name or an IP address, without the port.", user) })
            #expect(user.store.overlays.auxiliaryWindow != nil, "Esc gave the old address back and closed nothing.")
            #expect(user.store.gatewayChoice.host == "gateway.example")
            // What cannot be a number of a client is not taken.
            try await types("0", into: "Client ID", user)
            #expect(user.store.gatewayChoice.clientId == 41)
            #expect(try field("Client ID", user).text == "0")
            await user.press(.escape)
            #expect(await user.waits { (try? field("Client ID", user))?.text == "41" })
            #expect(await user.waits { reads("Takes effect when Keel opens again.", user) })
            var quits = 0
            user.store.quitKeel = { quits += 1 }
            try await user.click(user.button("Quit Keel"))
            #expect(await user.waits { quits == 1 })
            #expect(await user.store.diskStore.loadGatewayChoice() == user.store.gatewayChoice)
            #expect(user.store.tradeGate.isAllowed, "The market of this run stays as it is.")

            try await user.click("Demo")
            #expect(await user.waits { !reads("Takes effect when Keel opens again.", user) })
            #expect(user.sight.views(of: KeelTextField.self).isEmpty)
        }
    }

    @Test("What is typed never moves the page: the note stands where the login stood, as high as that line, and typing it back takes the note away")
    func nothingMoves() async throws {
        try await AppUser.opensKeel(run: GatewayRun(choice: Self.onGateway, control: StandInGateway()), likeGateway: true) { user in
            try await opensConnection(user)
            #expect(reads("Signed in to PAPER \(CanonicalMarket.accountId.masked)", user))
            #expect(reads(user.store.localizer.string("settings.gateway.port.help"), user))
            // The switch below the line, and the field above it.
            @MainActor func places() throws -> [CGRect] {
                let toggle = try viewOnly(user)
                let host = try field("Host", user)
                return [toggle.convert(toggle.bounds, to: nil), host.convert(host.bounds, to: nil)]
            }
            let before = try places()
            try await types("5432", into: "Port", user)
            #expect(await user.waits { reads("Takes effect when Keel opens again.", user) })
            #expect(!reads("Signed in to PAPER \(CanonicalMarket.accountId.masked)", user))
            #expect(try places() == before)
            #expect(await user.nowMisses("Undo"), "It counts at the next start, and typing it back is enough.")
            try await types("4321", into: "Port", user)
            #expect(await user.waits { reads("Signed in to PAPER \(CanonicalMarket.accountId.masked)", user) })
            #expect(try places() == before)

            // The login changes: Settings stays open, and the line says the new one.
            await user.store.gatewaySignsIn(to: [CanonicalMarket.liveAccountId, "U0000042"])
            await user.settle()
            #expect(reads("Signed in to LIVE \(CanonicalMarket.liveAccountId.masked), \(AccountNumber("U0000042").masked)", user))
        }
    }

    @Test("The note is as high as the line it stands for in both languages and with small and large text, also before there is an address", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ], TextSizeChoice.allCases)
    func nothingMovesAnywhere(_ language: AppLanguageChoice, _ size: TextSizeChoice) async throws {
        var settings = KeelSettings()
        (settings.language, settings.textSize) = (language, size)
        for hasAddress in [true, false] {
            let run = hasAddress ? GatewayRun(choice: Self.onGateway, control: StandInGateway()) : nil
            try await AppUser.opensKeel(settings: settings, run: run, likeGateway: hasAddress) { user in
                try await opensConnection(user)
                let words = user.store.localizer
                if !hasAddress { await user.store.changeGateway(.market(.gateway)) }
                await user.settle()
                @MainActor func place() throws -> CGRect {
                    let toggle = try viewOnly(user)
                    return toggle.convert(toggle.bounds, to: nil)
                }
                let before = try place()
                if !hasAddress {
                    #expect(reads(words.string("settings.market.noAddress"), user))
                    try await types("gateway.example", into: words.string("settings.gateway.host"), user)
                }
                try await types("5432", into: words.string("settings.gateway.port"), user)
                #expect(await user.waits { reads(words.string("settings.market.waits"), user) })
                #expect(try place() == before, "\(hasAddress)")
            }
        }
    }

    @Test("Quit Keel is pressed inside a task: what macOS runs then can wait for other tasks")
    func quitting() async {
        // As `terminate` does it: a loop of its own that goes on until the last writes are done.
        @MainActor final class Quit { var isDone = false; var hasReturned = false }
        let quit = Quit()
        AppDelegate.outsideOfTasks {
            Task { @MainActor in quit.isDone = true }
            let end = Date(timeIntervalSinceNow: 20)
            while !quit.isDone, Date.now < end { _ = RunLoop.main.run(mode: .modalPanel, before: Date(timeIntervalSinceNow: 0.05)) }
            #expect(quit.isDone, "The other task never began.")
            quit.hasReturned = true
        }
        while !quit.hasReturned { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test("View only in Keel: the switch works at once in both directions, and is dimmed in a copy that was opened for reading only")
    func theSwitch() async throws {
        let gateway = StandInGateway()
        try await AppUser.opensKeel(run: GatewayRun(choice: Self.onGateway, control: gateway), likeGateway: true) { user in
            #expect(user.store.tradeGate.blockReason == .viewOnlyInKeel(isForced: false))
            try await opensConnection(user)
            let toggle = try viewOnly(user)
            #expect(toggle.isOn)
            try await user.click(.view(toggle))
            #expect(await user.waits { user.store.tradeGate.isAllowed })
            #expect(await gateway.switches == [false])
            try await user.click(.view(toggle))
            #expect(await user.waits { !user.store.tradeGate.isAllowed && toggle.isOn })
            #expect(await gateway.switches == [false, true])
            // The next start is to be in the simulated market: in this run the switch still holds, and still stands there.
            try await user.click("Demo")
            #expect(await user.waits { user.store.gatewayChoice.market == .simulated && user.sight.views(of: KeelTextField.self).isEmpty })
            #expect(!user.store.tradeGate.isAllowed)
            let still = try viewOnly(user)
            try await user.click(.view(still))
            #expect(await user.waits { user.store.tradeGate.isAllowed })
            try await user.click(.view(still))
            #expect(await user.waits { !user.store.tradeGate.isAllowed })
            #expect(await gateway.switches == [false, true, false, true])
            try await user.click("IB Gateway")
            #expect(await user.waits { user.store.gatewayChoice.market == .gateway })
            // A change from elsewhere is seen in the open window.
            await user.store.changeGateway(.clientId(50))
            #expect(await user.waits { (try? field("Client ID", user))?.text == "50" })
        }
        try await AppUser.opensKeel(run: GatewayRun(choice: Self.onGateway, control: gateway, isForced: true), likeGateway: true) { user in
            #expect(user.store.tradeGate.blockReason == .viewOnlyInKeel(isForced: true))
            try await opensConnection(user)
            #expect(try !viewOnly(user).isEnabled)
            #expect(await user.waits { reads("This copy was opened for reading only.", user) })
            #expect(await gateway.switches == [false, true, false, true])
        }
    }

    @Test("While Keel views only, no key, no command and no button gets an order out, and each says why")
    func nothingSends() async throws {
        let run = GatewayRun(choice: Self.onGateway, control: StandInGateway())
        try await AppUser.opensKeel(run: run, likeGateway: true) { user in
            let store = user.store
            let reason = store.tradeGate.reason
            #expect(reason.contains("View only in Keel in Settings"))
            let account = try #require(store.shownAccount)
            let before = await user.broker.openOrders(of: account)
            @MainActor func nothingOpened(_ way: String) async {
                await user.settle()
                #expect(!store.isOrderReviewOpen && store.activeOrderDraft == nil, "\(way)")
                #expect(await user.broker.openOrders(of: account) == before, "\(way)")
                if store.overlays.confirmationAlert != nil { await user.press(.escape) }
                if store.overlays.popover != nil || store.overlays.contextMenu != nil { await user.press(.escape) }
            }
            for command in CommandId.allCases where command.isOrderGatedCommand {
                _ = await store.dispatchCommand(command)
                await nothingOpened("\(command)")
            }
            for (tab, symbol) in [("Positions 8", "NVDA"), ("Orders 4", "AAPL")] {
                try await user.click(.named(tab, in: KeelTabBar.self))
                try await user.click(.row(symbol, in: PortfolioTableView.self))
                for key: Key in ["b", "s", .delete] {
                    await user.press(key)
                    await nothingOpened("\(key) on \(symbol)")
                }
            }
            try await user.chooses("View", "Trade")
            let dimmed = user.sight.views(of: KeelButton.self).compactMap { $0 as? KeelButton }.filter { $0.disabledReason == reason }
            #expect(dimmed.count >= 2 && dimmed.allSatisfy { !$0.isEnabled }, "\(dimmed.map(\.title))")
            for button in dimmed {
                try? await user.click(.view(button))
                await nothingOpened(button.title)
            }
        }
    }

    @Test("A picture of Settings that goes along with a problem does not show the address, and everything else")
    func picture() async throws {
        @MainActor func picture(host: String, port: Int) async throws -> (pixels: Data, field: CGRect, whole: CGRect) {
            var result: (Data, CGRect, CGRect)?
            try await AppUser.opensKeel(run: GatewayRun(choice: GatewayChoice(market: .gateway, host: host, port: port)), likeGateway: true) { user in
                try await opensConnection(user)
                let content = try #require(user.window.contentView)
                let shown = try field("Host", user)
                let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let open = try #require(bitmap.tiffRepresentation)
                KeelTextField.coverPrivate(in: content, on: bitmap)
                let covered = try #require(bitmap.tiffRepresentation)
                #expect(open != covered)
                result = (covered, shown.convert(shown.bounds, to: content), content.bounds)
            }
            return try #require(result)
        }
        let one = try await picture(host: "gateway.example", port: 4321)
        let other = try await picture(host: "a.much.longer.name.example", port: 65_000)
        #expect(one.pixels == other.pixels, "Two addresses give the same picture.")
    }
}
