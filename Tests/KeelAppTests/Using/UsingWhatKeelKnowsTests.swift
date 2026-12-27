import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A107, in the real window and in both languages.
@Suite("Using the app: what Keel knows and what it does not claim")
@MainActor
struct UsingWhatKeelKnowsTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private static func words(_ language: AppLanguageChoice) -> Localizer { Localizer(language: language == .english ? .english : .simplifiedChinese) }

    @Test("Only IBKR's servers are away: the empty book and tape on Trade do not say that IB Gateway is not connected", arguments: languages)
    func serversAwayOnTrade(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language), gateway: .refuses(KeelStore.serversAway)) { user in
            let words = Self.words(language)
            await user.press("2", .command)
            #expect(await user.nowSees(.named(words.string("market.serversAway"))), "\(user.describesWindow("IBKR"))")
            #expect(!user.sees(.named(words.string("tradeDetail.refused.offline"))))
            // Only the notice at the top begins with these words, and it gives the reason at once (`A201`): "Not connected. IBKR is away".
            let elsewhere = user.sight.find(.named(words.string("market.notConnected"))).filter { thing in
                !sequence(first: thing.view, next: \.superview).contains { $0 is NoticeCapsuleView }
            }
            #expect(elsewhere.isEmpty, "\(elsewhere)")
        }
    }

    @Test("An alert without history shows how far the market is, and says in the help of that line what was not looked up", arguments: languages)
    func remarkInTheHelp(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let nvda = try Contract.stock("NVDA")
            let rule = try AlertRule(
                id: "far", subject: .symbol(nvda), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(900)]),
                repeatRule: .everyTime, hours: .allSessions, createdAt: user.store.clock.now
            )
            try await user.store.addOrReplaceAlertRule(rule)
            user.store.alertWatch.withoutHistory = ["NVDA"]
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            user.controller.alertsCoordinator.notifications.chooseTab(.alerts)
            @MainActor func row() -> AlertListRowView? {
                user.sight.views(of: AlertListRowView.self).compactMap { $0 as? AlertListRowView }.first { $0.row?.id == "far" }
            }
            let words = Self.words(language), remark = words.string("alerts.status.noHistory")
            let distance = words.string("alerts.status.aboveMarket").replacing("{p}", with: "").trimmingCharacters(in: .whitespaces)
            #expect(await user.waits { row()?.stateLabel.text.contains(distance) == true }, "\(row()?.stateLabel.text ?? "no row")")
            #expect(row()?.stateLabel.toolTip == remark && row()?.accessibilityHelp() == remark)
            #expect(row()?.stateLabel.text.contains(remark) == false)
        }
    }
}
