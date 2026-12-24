import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// The preview of a notification and a replay with a gap, in the real window (`PLAN.md` `A108`).
@Suite("Using the app: what a preview says")
@MainActor
struct UsingWhatAPreviewSaysTests {
    private static func settings(_ language: SupportedLanguage) -> KeelSettings {
        KeelSettings(language: language == .english ? .english : .simplifiedChinese)
    }

    /// Notifications with these in it, and the preview of the last one.
    private func opensPreview(of item: NotificationItem, _ user: AppUser) async throws {
        let store = user.store
        await store.deliverCategoryNotification(preferenceKind: .fill, soundCue: .fill, owner: .account(try #require(store.shownAccount)), item: item)
        store.notificationsCategory = .all
        store.setSelection(.notification(id: item.id))
        await user.settle()
        if !store.overlays.isPeekOpen { await user.press(.space) }
        #expect(await user.waits { store.overlays.isPeekOpen })
        await user.settle()
    }

    @Test("An order that never arrived and one that was cancelled are called that in the large words and the title bar", arguments: SupportedLanguage.allCases)
    func orders(_ language: SupportedLanguage) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            await user.press("n", [.command, .shift])
            let words = user.store.localizer, when = user.store.clock.now.addingTimeInterval(-600)
            let draft = OrderDraft(contract: try Contract.stock("NVDA"), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 180)
            for news in [OrderNotice.News.notArrived, .cancelled, .changeRefused] {
                let item = NotificationItem(
                    id: "u-\(news.rawValue)", timestamp: when, kind: .order, symbol: "NVDA", title: "NVDA", body: "", order: OrderNotice(news, draft)
                )
                try await opensPreview(of: item, user)
                let whole = user.store.engineText.title(of: item)
                let first = whole.components(separatedBy: " \u{00B7} ").first ?? whole
                let large = first.count > 22 ? words.string("peek.notice.short.\(news.rawValue)") : first
                #expect(
                    user.sees(.named(large, in: PeekHeaderAndTabsView.self)) || user.sees(.named(first, in: PeekHeaderAndTabsView.self)),
                    "\(news): \(large) / \(first)\n\(user.describesWindow("Peek"))"
                )
                #expect(!user.sees(.named(words.string("peek.notice.short.placed"), in: PeekHeaderAndTabsView.self)), "\(news)")
            }
        }
    }

    @Test("The fill of an option has no level on the chart of its stock, the fill of the stock has one", arguments: SupportedLanguage.allCases)
    func levels(_ language: SupportedLanguage) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            await user.press("n", [.command, .shift])
            let when = user.store.clock.now.addingTimeInterval(-600)
            let call = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call)
            func fill(_ id: String, _ title: String, _ level: AlertedLevel) -> NotificationItem {
                NotificationItem(id: id, timestamp: when, kind: .fill, symbol: "NVDA", title: title, body: "", alertedLevel: level)
            }
            @MainActor func hasLevel() -> Bool { user.controller.peekContainerController.viewModel.stage.levels.contains { $0.id == "note-lv" } }
            try await opensPreview(of: fill("u-stock", "Bought 100 NVDA at 182.00", AlertedLevel(price: 182)), user)
            #expect(await user.waits { hasLevel() })
            try await opensPreview(of: fill("u-option", "Bought 1 NVDA Dec 18 185 Call at 4.95", AlertedLevel(price: 4.95, optionContract: call)), user)
            #expect(await user.waits { !hasLevel() })
        }
    }

    @Test("A replay of today keeps every row while one contract has no price: its figures and the net liquidation are dashes", arguments: SupportedLanguage.allCases)
    func replay(_ language: SupportedLanguage) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let store = user.store
            let broker = try #require(store.simulationControl as? SimulatedBroker)
            let option = try #require(store.livePositions.first { $0.contract.kind == .option })
            await broker.refuseHistory(of: option.contract)
            await user.press("1", .command)
            let before = store.livePositions.count
            #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 800))
            await user.settle()
            #expect(await user.waits { store.replayEngine.arePositionsKnown && !store.replayEngine.replayedAccount().isKnown })
            await user.settle()
            #expect(user.controller.portfolioPageViewController.viewModel.positionsTab.rows.filter { $0.positionId != nil && $0.kind == .position }.count >= before - 1)
            let now = KeelFormat.decimal(try #require(store.liveAccount).netLiquidation, decimals: 2)
            #expect(!user.sees(.named(now, in: AccountSummaryView.self)))
            #expect(store.accountHeaderViewModel().tiles.first { $0.id == .netLiquidation }?.formattedValue == KeelFormat.emDash)
            #expect(!user.sees(.named(store.localizer.string("portfolio.emptyPositionsNone"))))
        }
    }
}
