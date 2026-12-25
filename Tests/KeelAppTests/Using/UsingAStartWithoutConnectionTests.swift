import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// G04 in the real window: it stands before any connection does, and no number of an account is written out.
@Suite("Using the app: a start without a connection", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingAStartWithoutConnectionTests {
    /// What stands in the window and what VoiceOver reads in it.
    private func texts(_ user: AppUser) -> [String] {
        let views = user.sight.views(of: NSView.self)
        let read: [String] = (user.window.contentView?.spokenElements ?? []).flatMap {
            [$0.accessibilityLabel(), $0.accessibilityValue() as? String, $0.accessibilityHelp(), $0.accessibilityTitle()].compactMap(\.self)
        }
        return user.sight.things().map(\.description) + views.compactMap { ($0 as? NSTextField)?.stringValue }
            + views.compactMap(\.toolTip) + read + [user.window.title]
    }

    private func goes(_ user: AppUser, to command: CommandId) async {
        #expect(await user.store.dispatchCommand(command))
        await user.settle()
    }

    @Test("Nobody listens: every page stands, says so once, and shows no price and no sum that nobody sent; it fills when the Gateway comes")
    func refused() async throws {
        try await AppUser.opensKeel(gateway: .refuses(.notConnected)) { user in
            #expect(await user.waits { user.capsule?.notice?.title == "Not connected" })
            #expect(user.capsule?.notice?.text == "IB Gateway does not answer", "\(user.capsule?.notice?.text ?? "")")
            #expect(!texts(user).contains { $0.contains("PAPER") || $0.contains("LIVE") }, "Nobody has named an account.")
            for command in [CommandId.portfolio, .trade, .charts, .notifications] {
                await goes(user, to: command)
                #expect(texts(user).contains { $0.contains("Not connected") }, "\(command)")
                // The level of an alert is the person's own.
                let sums = Set(texts(user).filter { !$0.contains("Alert 190.00") }
                    .filter { $0.contains(#/\d\.\d\d/#) || $0.contains("since now") || $0.localizedCaseInsensitiveContains("no positions") })
                #expect(sums.isEmpty, "\(command): \(sums.sorted().prefix(12))")
            }
            await goes(user, to: .portfolio)
            await user.broker.meetConnections(with: nil)
            try await user.click(user.button("Connect"))
            #expect(await user.waits { user.store.connectionState.isConnected && user.store.livePositions.count == 8 })
            #expect(await user.nowSees(.row("NVDA", in: PortfolioTableView.self)))
            #expect(!user.sees("Not connected."))
        }
    }

    @Test("Without a connection the search says that Keel is not connected, and the pages open from the menu")
    func searchPanel() async throws {
        try await AppUser.opensKeel(gateway: .refuses(.notConnected)) { user in
            await user.press("k", .command)
            await user.type("zzqq")
            let sentence = user.store.localizer.string("market.notConnected")
            #expect(await user.waits { user.drawnTexts().contains { $0.text == sentence } })
            #expect(!user.drawnTexts().contains { $0.text.contains("No symbol or company matches") })
            await user.press(.return)
            #expect(user.sees(.kind(CommandPalettePopover.self)))
            await user.press(.escape)
            try await user.chooses("View", "Charts")
            #expect(await user.waits { user.store.navigation.page == .charts })
        }
    }

    @Test("Without a connection a statement is imported and a symbol leaves its list")
    func statementAndLists() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-g04-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("statement.csv")
        try StatementWriter(
            account: "DU0000000", period: "December 1, 2026 - December 3, 2026", generated: "2026-12-04, 06:00:00 EST",
            rows: [StatementWriter.Row(symbol: "NVDA", time: "2026-12-01, 10:15:00", quantity: "10", price: "180.5", commission: "-0.35")]
        ).data.write(to: file)
        try await AppUser.opensKeel(gateway: .silent) { user in
            try await user.click("History")
            try await user.click(.named("Import Statement\u{2026}", in: HistoryView.self))
            #expect(await user.nowSees(.kind(ImportStatementSheet.self)))
            let sheet = try #require(user.sight.views(of: ImportStatementSheet.self).first as? ImportStatementSheet)
            sheet.chooseFile = { _ in file }
            try await user.click("Choose File\u{2026}")
            #expect(await user.nowMisses(.kind(ImportStatementSheet.self)))
            #expect(await user.nowSees(.row("NVDA", in: HistoryTableView.self)))

            try await user.click(.row("MSFT", in: ListPaneView.self))
            await user.press(.delete)
            #expect(await user.nowMisses(.row("MSFT", in: ListPaneView.self)))
            #expect(user.store.isAwaitingFirstConnection)

            await user.broker.meetConnections(with: nil)
            await user.store.reconnectNow()
            #expect(await user.waits { user.store.livePositions.count == 8 })
            #expect(user.sees(.row("NVDA", in: HistoryTableView.self)) && !user.sees(.row("MSFT", in: ListPaneView.self)))
        }
    }

    @Test("IBKR's servers away: the line says it, with nothing to press but Settings, and a narrow window has the whole sentence as a tooltip (A99)")
    func serversAway() async throws {
        try await AppUser.opensKeel(gateway: .refuses(KeelStore.serversAway)) { user in
            #expect(await user.waits { user.capsule?.notice?.title == "Not connected" })
            guard case .lost(_, _, _, let body, let more, let button, _)? = user.store.connectionBanner else {
                Issue.record("another line")
                return
            }
            #expect(!body.isEmpty && more == "It comes back by itself." && button.isEmpty)
            let capsule = try #require(user.capsule)
            #expect(capsule.notice?.act == nil && user.sight.views(of: KeelButton.self, in: capsule).isEmpty)
            user.window.setContentSize(NSSize(width: 960, height: 640))
            await user.settle()
            #expect(!user.place(of: capsule).intersects(user.place(of: user.bar.searchField)))
            try await user.click(.view(capsule))
            #expect(await user.opensWindow("settings") != nil)
        }
    }

    @Test("While IB Gateway is silent the window is there, and Settings can be used")
    func silent() async throws {
        try await AppUser.opensKeel(gateway: .silent) { user in
            #expect(await user.waits { user.capsule?.notice?.spoken == "Connecting. to IB Gateway" }, "\(user.capsule?.notice?.spoken ?? "")")
            user.store.openSettings(pane: .connection)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            await user.settle()
            #expect(texts(user).contains { $0 == "Host" } && !texts(user).contains { $0 == "Demo" })
            #expect(!texts(user).contains { $0.contains("Read-Only API") || $0.contains("Broken") }, "Nobody has said anything about them.")
            await user.broker.meetConnections(with: nil)
            await user.store.reconnectNow()
            #expect(await user.waits { user.store.livePositions.count == 8 })
        }
    }

    @Test("A chart seen before stands there without a connection, and the first connection finds it")
    func keptCandles() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-g04-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var first: [Date] = []
        try await AppUser.opensKeel(folder: folder) { user in
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            await user.store.market.settled()
            first = user.controller.tradePageViewController.chartCanvasView.model.bars.map(\.timestamp)
            #expect(first.count > 100)
        }
        try await AppUser.opensKeel(folder: folder, gateway: .refuses(.notConnected)) { user in
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            await user.store.market.settled()
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.bars.count > 100 }, "\(chart.model.bars.count) candles")
            // The trade date before: only finished days are kept.
            #expect(try #require(chart.model.bars.last?.timestamp) < #require(first.first))
            await user.broker.meetConnections(with: nil)
            await user.store.reconnectNow()
            await user.store.market.settled()
            #expect(await user.waits { chart.model.bars.map(\.timestamp) == first })
        }
    }

    @Test("The whole number of the account stands nowhere: not in a page, the popover, the order window, the review, Settings or About")
    func wholeNumber() async throws {
        try await AppUser.opensKeel(likeGateway: true, login: [CanonicalMarket.accountId, CanonicalMarket.liveAccountId]) { user in
            let numbers = [CanonicalMarket.accountId.text, CanonicalMarket.liveAccountId.text]
            @MainActor func looks(_ place: String) {
                let found = texts(user).filter { text in numbers.contains { text.contains($0) } }
                #expect(found.isEmpty, "\(place): \(found.prefix(5))")
            }
            for command in [CommandId.portfolio, .trade, .charts, .notifications] {
                await goes(user, to: command)
                looks("\(command)")
            }
            await goes(user, to: .portfolio)
            #expect(texts(user).contains { $0.contains(CanonicalMarket.accountId.masked) })
            try await user.click(.kind(AccountTitleView.self))
            #expect(await user.nowSees(.named(CanonicalMarket.liveAccountId.masked, in: KeelMenuView.self)))
            looks("the menu of the accounts")
            user.store.closePopover()
            await user.settle()
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            looks("the order window")
            try await user.click(user.button("Review\u{2026}"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            looks("the review")
            user.store.closeOrderWindowParkingDraft()
            let first = user.window
            user.store.openSettings(pane: .connection)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            await user.settle()
            #expect(texts(user).contains { $0.contains(CanonicalMarket.accountId.masked) })
            looks("Settings")
            await user.turns(to: first)
            user.store.openAuxiliaryWindow("settings.about")
            await user.turns(to: try #require(await user.opensWindow("settings.about")))
            await user.settle()
            looks("About")
            let menus = user.store.menus().flatMap { CommandRouter.flatCommands(in: [$0]) }.map(\.item.title)
            #expect(!menus.contains { title in numbers.contains { title.contains($0) } })
        }
    }

    @Test("The app itself: with a silent Gateway the window stands with Not connected, and quitting works; a shut folder is told, with Quit")
    func theApp() async throws {
        let parent = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-g04-app")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
            try? FileManager.default.removeItem(at: parent)
        }
        var told: [NSAlert] = []
        @MainActor func app(_ folder: String) -> AppDelegate {
            AppDelegate(
                isHeadless: true, customRootDirectory: parent.appendingPathComponent(folder), customClock: TestClock(),
                customEffects: .silent(), isolateSampleDay: false, gateway: .silent, tellOfFolder: { told.append($0) }
            )
        }
        let silent = app("Keel")
        let starting = Task { await silent.bootstrapWorkspace() }
        for _ in 0..<2000 where silent.store?.isAwaitingFirstConnection != true || silent.mainWindowController == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        let store = try #require(silent.store)
        #expect(silent.mainWindowController != nil && store.isAwaitingFirstConnection && store.liveAccount == nil)
        await store.shutdown()
        await starting.value
        #expect(told.isEmpty)

        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        let shut = app("Shut")
        await shut.bootstrapWorkspace()
        #expect(shut.store == nil && shut.mainWindowController == nil)
        let alert = try #require(told.first)
        #expect(told.count == 1 && alert.buttons.map(\.title) == ["Quit"])
        #expect(!alert.messageText.isEmpty && alert.informativeText.contains("permission"), "\(alert.informativeText)")
    }
}
