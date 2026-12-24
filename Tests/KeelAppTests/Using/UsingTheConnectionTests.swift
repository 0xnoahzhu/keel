import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A94 in the real window, in both languages: what is said of the connection, of missing prices and of the account.
@Suite("Using the app: the connection, said right", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingTheConnectionTests {
    private actor Place: BrokerGatewayControl {
        private(set) var ports: [Int] = []
        private(set) var reconnects: [Bool] = []
        func setReadOnly(_ isOn: Bool) {}
        func use(_ place: GatewayPlace) { ports.append(place.port) }
        func leaveConnection() {}
        func setAutoReconnect(_ isOn: Bool) { reconnects.append(isOn) }
    }

    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func run(_ control: Place = Place(), isReadOnly: Bool = false) -> GatewayRun {
        GatewayRun(choice: GatewayChoice(host: "gateway.example", port: 4_321, isReadOnly: isReadOnly), control: control)
    }

    private func settings(_ language: AppLanguageChoice) -> KeelSettings {
        var settings = KeelSettings()
        settings.language = language
        return settings
    }

    private func reads(_ text: String, _ user: AppUser) -> Bool {
        (user.window.contentView?.spokenElements ?? []).contains {
            $0.accessibilityLabel()?.contains(text) == true || $0.accessibilityHelp()?.contains(text) == true
                || ($0.accessibilityValue() as? String)?.contains(text) == true
        }
    }

    private func field(_ key: String, _ user: AppUser) throws -> KeelTextField {
        let label = user.store.localizer.string(key)
        return try #require(user.sight.views(of: KeelTextField.self).compactMap { $0 as? KeelTextField }.first { field in
            field.subviews.contains { $0.accessibilityLabel() == label } || field.accessibilityLabel() == label
        }, "\(key)")
    }

    @Test("A corrected port is used at once: the old refusal is gone, the connection stands, and Settings is still in front", arguments: languages)
    func correctedPort(_ language: AppLanguageChoice) async throws {
        let place = Place()
        try await AppUser.opensKeel(
            settings: settings(language), gateway: .refuses(.gatewayProblem(.clientNumberInUse)), run: run(place), likeGateway: true
        ) { user in
            let store = user.store, main = user.window
            #expect(await user.waits { store.firstConnection == .refused(.gatewayProblem(.clientNumberInUse)) })
            // Keel stands at another symbol than the one it takes up with the connection; that is not the person going anywhere (REH-F6).
            await store.selectSymbol("SPX", page: .portfolio)
            store.firstConnectionDesk.place = (store.navigation.activeSymbol, store.selection)
            store.openSettings(pane: .connection)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let settingsWindow = user.window
            let old = store.sentence(for: .clientNumberInUse, isInSettings: true)
            #expect(await user.waits { reads(old, user) })
            var broughtForward = 0
            store.bringMainWindowForward = { broughtForward += 1 }
            await user.broker.meetConnections(with: nil)
            try await user.click(.view(try field("settings.gateway.port", user)))
            await user.press("a", .command)
            await user.type("4322")
            await user.press(.return)
            #expect(await user.waits { store.connectionState.isConnected && !reads(old, user) })
            #expect(await place.ports == [4_322])
            await user.settle()
            #expect(store.navigation.activeSymbol != "SPX" && broughtForward == 0)
            // What the person does elsewhere still brings the main window.
            await store.selectSymbol("AAPL", page: .trade)
            #expect(await user.waits { broughtForward == 1 })
            #expect(store.overlays.auxiliaryWindow?.id == "settings" && user.window === settingsWindow && settingsWindow !== main)
        }
    }

    @Test("Reconnect automatically stands below the address, is on, and does what it says", arguments: languages)
    func reconnects(_ language: AppLanguageChoice) async throws {
        let place = Place()
        try await AppUser.opensKeel(settings: settings(language), run: run(place), likeGateway: true) { user in
            user.store.openSettings(pane: .connection)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let label = user.store.localizer.string("settings.gateway.reconnect")
            let toggle = try #require(user.sight.views(of: KeelSwitch.self).compactMap { $0 as? KeelSwitch }.first { $0.accessibilityLabel() == label })
            #expect(toggle.isOn && toggle.isEnabled)
            try await user.click(.view(toggle))
            #expect(await user.waits { !user.store.settings.autoReconnect && !toggle.isOn })
            for _ in 0..<200 where await place.reconnects.isEmpty { await user.settle() }
            #expect(await place.reconnects == [false])
        }
    }

    @Test("While another session has the prices, Trade says it at the price, the strip at its end, and one line above the pages", arguments: languages)
    func paused(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language), run: run(isReadOnly: true), likeGateway: true) { user in
            let store = user.store
            await store.selectSymbol("NVDA", page: .trade)
            await user.settle()
            let reason = store.localizer.words(.takenByAnotherSession)
            #expect(!user.drawnTexts().contains { $0.text == reason })
            await user.broker.setReadOnly(true)
            await user.broker.setCompetingSessionPaused(true)
            #expect(await user.waits { store.connectionBanners.count == 2 && user.drawnTexts().contains { $0.text == reason } })
            await user.settle()
            let bar = user.controller.bannerAndNoteBarView
            #expect(bar.bannerViews.count == 2)
            guard case .viewOnly? = bar.bannerViews.first?.state else { Issue.record("Orders come first."); return }
            #expect(bar.bannerViews.last?.state.title == store.localizer.string("price.paused.title"))
            #expect(Set(bar.bannerViews.map(\.frame.minY)).count == 2, "One under the other.")
            #expect(user.controller.marketStripView.frame.minY >= bar.frame.maxY)
        }
    }

    @Test("With the toolbar hidden the window still says the page and whose account it is, beside the sidebar and without it", arguments: languages)
    func hiddenToolbar(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language), run: run(), likeGateway: true) { user in
            let store = user.store, title = user.controller.hiddenToolbarTitle
            #expect(title.isHidden)
            for isSidebarShown in [true, false] {
                if store.isSidebarVisible != isSidebarShown { #expect(await store.dispatchCommand(.sidebar)) }
                if store.isToolbarVisible { #expect(await store.dispatchCommand(.toolbar)) }
                await user.settle()
                #expect(!title.isHidden && title.titleText == store.toolbarStatus.pageTitle)
                #expect(title.accountTitle.numberText == CanonicalMarket.accountId.masked)
                #expect(title.accountTitle.tagView.model.text == store.toolbarStatus.accountModeBadgeText)
                #expect(user.sees(.kind(AccountTitleView.self)))
                // Nothing of the page lies under it.
                let page = user.place(of: user.controller.marketStripView)
                #expect(user.place(of: title).maxY <= page.minY + 0.5)
                #expect(title.accountTitle.frame.maxX <= title.bounds.width)
            }
        }
    }
}
