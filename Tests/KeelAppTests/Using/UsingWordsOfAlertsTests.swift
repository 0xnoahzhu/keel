import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A103, in the real window and in both languages.
@Suite("Using the app: the words of alerts")
@MainActor
struct UsingWordsOfAlertsTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func labels(_ user: AppUser) -> [AlertsTextView] {
        user.sight.views(of: AlertsTextView.self).compactMap { $0 as? AlertsTextView }.filter { !$0.isHiddenOrHasHiddenAncestor && !$0.text.isEmpty }
    }

    @Test("C13: a level that the price has passed already is said before Add Alert, whole and in its place", arguments: languages)
    func trueAlready(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let model = try #require(user.controller.alertWindowSheetController.viewModel)
            model.typeText("180", in: .value)
            await user.settle()
            let line = try #require(labels(user).first { $0.text == model.nowText })
            #expect(line.text.contains(language == .english ? "is above 180.00 now" : "\u{73B0}\u{5728}\u{9AD8}\u{4E8E} 180.00"), "\(line.text)") // now above
            #expect(line.height(forWidth: line.bounds.width) <= line.bounds.height + 0.5, "the line is cut off")
        }
    }

    @Test("C22: for an option the head of the window has the price of the contract")
    func priceOfTheContract() async throws {
        try await AppUser.opensKeel { user in
            let contract = try #require(user.store.livePositions.first { $0.contract.displayLabel == "TSLA Dec 18 340 P" }?.contract)
            user.store.openAlertWindow(.option(contractId: contract.id))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let model = try #require(user.controller.alertWindowSheetController.viewModel)
            #expect(await user.waits { user.store.liveQuote(for: contract)?.midpoint != nil })
            await user.settle()
            let price = try #require(model.lastPriceText), stock = try #require(user.store.equityOrIndexQuote(forSymbol: "TSLA")?.last)
            #expect(labels(user).contains { $0.text == price } && price != KeelFormat.decimal(stock, decimals: 2), "\(price)")
        }
    }

    @Test("C8: Alerts of one symbol shows only the rows of its positions, also when there are none", arguments: languages)
    func filterOfThePage(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            await user.store.navigate(to: .notifications)
            await user.settle()
            let page = user.controller.notificationsPageViewController.coordinator.notifications
            @MainActor func rows() -> [PositionRiskRowView] {
                user.sight.views(of: PositionRiskRowView.self).compactMap { $0 as? PositionRiskRowView }.filter { !$0.isHiddenOrHasHiddenAncestor }
            }
            page.showAlerts(on: nil)
            #expect(await user.waits { rows().count == user.store.positionRisks().count })
            let ofNVDA = user.store.positionRisks().filter { $0.underlyingSymbol == "NVDA" }.count
            #expect(ofNVDA > 0 && ofNVDA < user.store.positionRisks().count)
            page.showAlerts(on: "NVDA")
            #expect(await user.waits { rows().count == ofNVDA })
            let risky = Set(user.store.positionRisks().map(\.underlyingSymbol))
            let quiet = try #require(user.store.livePositions.map(\.contract.symbol).first { !risky.contains($0) })
            page.showAlerts(on: quiet)
            #expect(await user.waits { rows().isEmpty && self.labels(user).contains { $0.text == page.risksEmptyText } })
            #expect(page.risksEmptyText.contains(quiet))
        }
    }

    @Test("R14: the caption of the realized profit and the lists of the day stand in the window", arguments: languages)
    func realizedToday(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            await user.store.navigate(to: .portfolio)
            await user.settle()
            // What the header in the window draws now, not what the page would make of it.
            let header = try #require(user.sight.views(of: AccountSummaryView.self).first as? AccountSummaryView)
            @MainActor func says(_ caption: String) -> Bool {
                header.viewModel.tiles.contains { $0.id == .realizedPnL && $0.caption.contains(caption) }
            }
            #expect(says(user.store.localizer.string("account.realizedToday")))
            // Five past midnight: IBKR's figure is still that of Friday.
            let midnight = user.store.newYorkDay.addingCalendarDays(1).easternDate(hour: 0, minute: 5)
            user.clock.advance(by: .seconds(midnight.timeIntervalSince(user.clock.now)))
            let friday = language == .english ? "Realized Dec 4" : "12\u{6708}4\u{65E5}" // Dec 4
            #expect(await user.waits { says(friday) })
            // Neither Filled nor Cancelled has anything of the day before, of the evening neither.
            let ends = user.store.effectiveCompletedOrders.compactMap(\.completedAt) + user.store.shownFills.map(\.timestamp)
            #expect(ends.allSatisfy { $0 >= midnight.addingTimeInterval(-300) }, "\(ends)")
        }
    }
}
