import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

@Suite("Using the app: glass of popovers, menus, main buttons, and alert stepper (A134)")
@MainActor
struct UsingGlassControlsA134Tests {
    private func findButtons(in root: NSView) -> [KeelButton] {
        var found: [KeelButton] = []
        func walk(_ v: NSView) {
            if let b = v as? KeelButton { found.append(b) }
            v.subviews.forEach(walk)
        }
        walk(root)
        return found
    }

    private func findSurfaces(in root: NSView) -> [KeelLayerSurfaceView] {
        var found: [KeelLayerSurfaceView] = []
        func walk(_ v: NSView) {
            if let s = v as? KeelLayerSurfaceView { found.append(s) }
            v.subviews.forEach(walk)
        }
        walk(root)
        return found
    }

    private func openAlertWindow(_ user: AppUser) async throws -> AlertWindowViewModel {
        try await user.chooses("View", "Trade")
        try await user.chooses("Trade", "Add Alert\u{2026}")
        #expect(await user.nowSees(.kind(AlertFormView.self)))
        return try #require(user.controller.alertWindowSheetController.viewModel)
    }

    @Test("Main buttons of windows use tinted glass and other buttons use regular glass (A142)")
    func elevenMainButtonsTintedGlass() async throws {
        try await AppUser.opensKeel { user in
            let mainWindow = user.window

            // 1 & 2: Order window — Review Order and Confirm (paper = tinted, disabled while arming); secondary buttons use regular glass
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            let orderButtons = findButtons(in: user.controller.orderWindowSheetController.view)
            let reviewBtn = try #require(orderButtons.first { !$0.isHidden && $0.role == .primary })
            #expect(reviewBtn.glass == .tinted)
            let nonMainOrderButtons = orderButtons.filter { $0 !== reviewBtn && $0.role != .primary }
            #expect(nonMainOrderButtons.allSatisfy { $0.glass == .regular })

            // Click Review Order right through its glass body
            try await user.click(.view(reviewBtn))
            #expect(await user.waits { user.controller.orderWindowSheetController.isShowingReview })
            let confirmBtn = try #require(findButtons(in: user.controller.orderWindowSheetController.view).first {
                !$0.isHidden && $0.role == .primary
            })
            #expect(confirmBtn.glass == .tinted)
            // While arming (disabled), Confirm has no glass
            if !confirmBtn.isEnabled {
                let body = confirmBtn.subviews.compactMap { $0 as? KeelGlassBody }.first
                #expect(body?.isPlain == true)
            }
            // Wait for 2-second arming to complete: Confirm becomes enabled and uses live glass
            await user.waits(.seconds(3))
            #expect(await user.waits { confirmBtn.isEnabled })
            let armedBody = confirmBtn.subviews.compactMap { $0 as? KeelGlassBody }.first
            #expect(armedBody?.isPlain == false)
            await user.press(.escape)
            await user.press(.escape)
            #expect(await user.nowMisses("Buy NVDA"))

            // 3: New Alert — Save button
            _ = try await openAlertWindow(user)
            let alertSave = try #require(findButtons(in: user.controller.alertWindowSheetController.view).first { $0.role == .primary })
            #expect(alertSave.glass == .tinted)
            await user.press(.escape)
            #expect(await user.nowMisses("New Alert"))

            // 4: Manage Lists — Done button
            user.store.openManageWatchlistsSheet()
            #expect(await user.nowSees(.kind(ManageListsSheet.self)))
            let manageSheet = try #require(user.sight.views(of: ManageListsSheet.self).first)
            let doneBtn = try #require(findButtons(in: manageSheet).first { $0.role == .primary })
            #expect(doneBtn.glass == .tinted)
            try await user.click(.view(doneBtn))
            #expect(await user.nowMisses(.kind(ManageListsSheet.self)))

            // 5: Options Strategy Builder — Review button (1-line part-2 change)
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            let strategyView = try #require(user.sight.views(of: StrategyBuilderView.self).first)
            let strategyReview = try #require(findButtons(in: strategyView).first { $0.role == .primary })
            #expect(strategyReview.glass == .tinted)

            // 6: History — Import Statement… on empty page (1-line part-2 change)
            try await user.click("History")
            #expect(await user.nowSees(.kind(HistoryView.self)))
            let historyView = try #require(user.sight.views(of: HistoryView.self).first)
            let emptyImport = try #require(findButtons(in: historyView).first { $0.role == .primary })
            #expect(emptyImport.glass == .tinted)

            // 7: Import Statement sheet — Choose File…
            try await user.click(.named("Import Statement\u{2026}", in: HistoryView.self))
            #expect(await user.nowSees(.kind(ImportStatementSheet.self)))
            let importSheet = try #require(user.sight.views(of: ImportStatementSheet.self).first)
            let chooseBtn = try #require(findButtons(in: importSheet).first { $0.role == .primary })
            #expect(chooseBtn.glass == .tinted)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ImportStatementSheet.self)))

            // 8: Make Card sheet — Save
            try await user.chooses("File", "Make Card\u{2026}")
            #expect(await user.nowSees(.kind(MakeCardSheet.self)))
            let cardSheet = try #require(user.sight.views(of: MakeCardSheet.self).first)
            let cardSave = try #require(findButtons(in: cardSheet).first { $0.role == .primary })
            #expect(cardSave.glass == .tinted)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(MakeCardSheet.self)))

            // 9: Note a Problem sheet — Save
            try await user.chooses("Help", "Note a Problem\u{2026}")
            #expect(await user.nowSees(.kind(ProblemSheet.self)))
            let problemSheet = try #require(user.sight.views(of: ProblemSheet.self).first)
            let problemSave = try #require(findButtons(in: problemSheet).first { $0.role == .primary })
            #expect(problemSave.glass == .tinted)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ProblemSheet.self)))

            // 10: Another Mac — main button
            try await user.chooses("File", "Export for Another Mac\u{2026}")
            #expect(await user.nowSees(.kind(AnotherMacSheetView.self)))
            let macView = try #require(user.sight.views(of: AnotherMacSheetView.self).first as? AnotherMacSheetView)
            #expect(macView.mainButton.glass == .tinted)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AnotherMacSheetView.self)))

            // 11: Settings — Change PIN (Save) + Connect (also .primary -> tinted glass in A142)
            user.store.openSettings(pane: .connection)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            let settingsRoot = try #require(user.window.contentView)
            let connectBtn = try #require(findButtons(in: settingsRoot).first { $0.role == .primary })
            #expect(connectBtn.glass == .tinted)

            try await user.click(.at(70, 163)) // Privacy and Security
            try await user.click("Change PIN\u{2026}")
            #expect(await user.nowSees(.kind(ChangePinSheet.self)))
            let pinSheet = try #require(user.sight.views(of: ChangePinSheet.self).first as? ChangePinSheet)
            #expect(pinSheet.submitButton.glass == .tinted)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ChangePinSheet.self)))

            await user.turns(to: mainWindow)
        }
    }

    @Test("Confirm on a live account keeps its amber face and no blue glass")
    func liveAccountConfirmKeepsAmberFace() async throws {
        try await AppUser.opensKeel(likeGateway: true, login: [CanonicalMarket.liveAccountId]) { user in
            #expect(await user.waits { user.store.shownAccount == CanonicalMarket.liveAccountId && !user.store.livePositions.isEmpty })
            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees("Buy AAPL"))
            let reviewBtn = try #require(findButtons(in: user.controller.orderWindowSheetController.view).first { !$0.isHidden && $0.role == .primary })
            try await user.click(.view(reviewBtn))
            #expect(await user.waits { user.controller.orderWindowSheetController.isShowingReview })
            let confirmBtn = try #require(findButtons(in: user.controller.orderWindowSheetController.view).first {
                !$0.isHidden && $0.title.contains("LIVE")
            })
            #expect(confirmBtn.role == .standard)
            #expect(confirmBtn.glass == .none)
            await user.press(.escape)
            await user.press(.escape)
        }
    }

    @Test("New Alert uses a glass up/down stepper beside numbers; clicking upper and lower halves steps up and down")
    func alertWindowStepperClicks() async throws {
        try await AppUser.opensKeel { user in
            let model = try await openAlertWindow(user)
            let field = try #require(user.sight.views(of: AlertNumberTokenView.self).first as? AlertNumberTokenView)
            #expect(!field.stepper.glassBody.isPlain)
            let start = try #require(Double(field.input.stringValue))

            // Click upper half of glass stepper -> steps up
            try await user.click(Spot.view(field.stepper).part(0.5, 0.25))
            await user.settle()
            let afterUp = try #require(Double(field.input.stringValue))
            #expect(afterUp > start, "expected upper stepper click to increase \(start), got \(afterUp)")

            // Click lower half of glass stepper -> steps back down
            try await user.click(Spot.view(field.stepper).part(0.5, 0.75))
            await user.settle()
            let afterDown = try #require(Double(field.input.stringValue))
            #expect(abs(afterDown - start) < 0.001, "expected lower stepper click to return to \(start), got \(afterDown)")

            #expect(model.sentenceText.contains(field.input.stringValue))
        }
    }

    @Test("SettingsPopoverWindow and Replay Calendar use real glass surfaces and keep controls inside them plain")
    func popoversUseRealGlassAndPlainChildren() async throws {
        try await AppUser.opensKeel { user in
            // 1. Replay Calendar (PagePopoverCard)
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Replay Day\u{2026}")
            #expect(await user.nowSees(.kind(PagePopoverCard.self)))
            let calCard = try #require(user.sight.views(of: PagePopoverCard.self).first)
            let calSurface = try #require(findSurfaces(in: calCard).first)
            #expect(!calSurface.isPlain)
            for child in calCard.subviews where child !== calSurface {
                if let themeable = child as? any KeelThemeable {
                    #expect(themeable.theme.isOnGlass)
                }
            }
            await user.press(.escape)

            // 2. Settings transparent popover window
            let settings = user.controller.settingsWindowController
            settings.opensPopoversInWindows(true)
            try await UsingTheKeyboardTests.Opening.toPrivacy(user)
            let host = user.window
            host.setFrameOrigin(CGPoint(x: 200, y: 260))
            let plus = Spot.kind(KeelIconButton.self, in: LockScreenStocksView.self)
            try await user.click(plus)
            #expect(await user.waits { settings.searchPopoverWindow != nil })
            let popWindow = try #require(settings.searchPopoverWindow)
            let popContent = try #require(popWindow.contentView)
            let popSurface = try #require(findSurfaces(in: popContent).first)
            #expect(!popSurface.isPlain)
            await user.turns(to: popWindow)
            await user.press(.escape)
            #expect(await user.waits { settings.searchPopoverWindow == nil })
        }
    }
}
