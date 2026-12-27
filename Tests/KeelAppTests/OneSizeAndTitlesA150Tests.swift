import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

@Suite("KeelApp A150 — Part 1: Titles, Sidebar Pages, Toolbar, and Removed Text Size Choice", .serialized)
@MainActor
struct OneSizeAndTitlesA150Tests {
    @Test("Sidebar starts at 296 pt, its 4 page rows are 36 pt high, and nothing is cut in English or Chinese",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func sidebarPagesAndMetrics(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            #expect(user.controller.sidebarWidth == 296)
            #expect(KeelMetrics.sidebarRowHeight == 36)

            let sidebarView = user.controller.sidebarViewController.view
            let navButtons = sidebarView.subviews.filter { view in
                view.accessibilityRole() == .button && view.frame.height == 36
            }
            #expect(navButtons.count == 4, "Expected 4 sidebar destination rows of height 36, got \(navButtons.count)")

            let drawn = user.drawnTexts(in: sidebarView)
            let loc = user.store.localizer
            for key in ["page.portfolio", "page.trade", "page.charts", "page.history"] {
                let title = loc.string(key)
                let match = try #require(drawn.first { $0.text == title }, "Missing sidebar page title \(title)")
                #expect(!match.isCutOff, "Sidebar title \(title) was cut off")
                // 15 pt font has height ~19 pt (larger than old 13 pt ~16 pt)
                #expect(match.neededSize.height >= 18, "Sidebar title \(title) height \(match.neededSize.height) expected >= 18 for 15 pt")
            }
        }
    }

    @Test("Toolbar title is 18 pt semibold with 11 pt account subtitle cleanly underneath inside 52 pt")
    func toolbarTitleAndSubtitle() async throws {
        try await AppUser.opensKeel { user in
            let bar = user.controller.toolbarController.toolbarView
            #expect(bar.bounds.height == 52)
            let drawn = user.drawnTexts(in: bar)
            let title = try #require(drawn.first { $0.text == "Portfolio" })
            #expect(!title.isCutOff)
            #expect(title.neededSize.height >= 20, "Toolbar title height \(title.neededSize.height) expected >= 20 for 18 pt")
            // Account subtitle stays 11/14 below the title
            #expect(bar.accountTitle.frame.minY >= 27)
            #expect(bar.accountTitle.frame.maxY <= 52)
        }
    }

    @Test("Every window and sheet title uses the 18 pt title style and Settings has no Text size row")
    func windowAndSheetTitlesAndSettings() async throws {
        try await AppUser.opensKeel { user in
            let loc = user.store.localizer

            // 1. Settings pane title + absence of Text size row
            user.store.openSettings(pane: .general)
            await user.settle()
            let settingsCard = user.controller.settingsWindowController.embeddedCardView
            let settingsDrawn = user.drawnTexts(in: settingsCard)
            let generalTitle = try #require(settingsDrawn.first { $0.text == loc.string("settings.pane.general") && $0.neededSize.height >= 20 })
            #expect(generalTitle.neededSize.height >= 20)
            #expect(!settingsDrawn.contains { $0.text == "Text size" })

            // Change PIN sheet inside Settings > Privacy
            user.store.openSettings(pane: .privacyAndSecurity)
            await user.settle()
            user.controller.settingsWindowController.viewModel.beginPINChange()
            await user.settle()
            if let pinSheet = user.controller.settingsWindowController.changePinSheet {
                let pinDrawn = user.drawnTexts(in: pinSheet)
                let pinTitle = try #require(pinDrawn.first { $0.text == loc.string("settings.pin.ask") || $0.text == loc.string("settings.pin.askFirst") })
                #expect(pinTitle.neededSize.height >= 20)
                user.controller.settingsWindowController.viewModel.cancelPINChange()
            }
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()

            // 2. Keyboard Shortcuts
            user.store.openAuxiliaryWindow("settings.shortcuts")
            await user.settle()
            let shortcutsDrawn = user.drawnTexts(in: user.controller.shortcutsWindowController.embeddedCardView)
            let expectedShortcutsTitle = user.controller.shortcutsWindowController.viewModel.title
            let shortcutsTitle = try #require(shortcutsDrawn.first { $0.text == expectedShortcutsTitle && $0.neededSize.height >= 20 })
            #expect(shortcutsTitle.neededSize.height >= 20)
            user.store.closeAuxiliaryWindow("settings.shortcuts")
            await user.settle()

            // 3. About (Settings › About)
            user.store.openSettings(pane: .about)
            await user.settle()
            let aboutDrawn = user.drawnTexts(in: user.controller.settingsWindowController.embeddedCardView)
            let aboutTitle = try #require(aboutDrawn.first { $0.text == "Keel" })
            #expect(aboutTitle.neededSize.height >= 16)
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()

            // 4. Order Window & Review
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            let orderView = user.controller.orderWindowSheetController.view
            let orderTitle = try #require(user.drawnTexts(in: orderView).first { $0.text.hasPrefix("Buy NVDA") })
            #expect(orderTitle.neededSize.height >= 20)
            #expect(OrderWindowSheetController.preferredSheetSize == CGSize(width: 1060, height: 706))
            await user.press(.escape)
            await user.settle()

            // 5. New Alert
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let alertBody = user.controller.alertWindowSheetController.bodyView
            #expect(alertBody.titleLabel.font.pointSize == 18)
            await user.press(.escape)
            await user.settle()

            // 6. Manage Lists
            _ = await user.store.dispatchCommand(.manageLists)
            #expect(await user.nowSees(.kind(ManageListsSheet.self)))
            let manageSheet = try #require(user.sight.views(of: ManageListsSheet.self).first)
            let manageTitle = try #require(user.drawnTexts(in: manageSheet).first { $0.text == loc.string("watchlist.manageTitle") })
            #expect(manageTitle.neededSize.height >= 20)
            await user.press(.escape)
            await user.settle()

            // 7. Lock Screen app name
            _ = await user.store.lockWorkspace()
            await user.settle()
            let lockDrawn = user.drawnTexts(in: user.controller.lockScreenCoverView)
            let lockTitle = try #require(lockDrawn.first { $0.text == "Keel" })
            #expect(lockTitle.neededSize.height >= 20)
        }
    }
}
