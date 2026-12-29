import AppKit
import KeelSimulate
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `G03`: the risk of a held option, the buttons in a notice of macOS, and the badges of a replay, seen and used in the window.
@Suite("Using the app: option risk and notices")
@MainActor
struct UsingOptionRiskTests {
    /// The user holds a short call of NVDA beside everything else, and then the stock stands at `price`.
    private func holdsShortCall(_ user: AppUser, thenAt price: Double) async throws {
        let contract = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 195, right: .call)
        let call = try Position(
            id: "NVDA-C195", accountId: "DU0000000", contract: contract, quantity: -2, averagePrice: 3, marketPrice: 2,
            previousClose: 2, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0
        )
        await user.broker.say([.positionsUpdated(accountId: "DU0000000", positions: user.store.livePositions + [call])])
        await user.waits(.seconds(2))
        try await nvda(user, at: price)
    }

    private func nvda(_ user: AppUser, at price: Double) async throws {
        await user.broker.setPriceOverride(price, for: try #require(user.store.equityOrIndexContract(forSymbol: "NVDA")))
        await user.marketMovesOnce()
        await user.waits(.seconds(2))
    }

    @Test("A short call near the money: the bell counts it, Needs Action lists it, and its button opens the option chain at it")
    func shortCallNearTheMoney() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.sees("Notifications, 3 unread, needs attention"))
            try await holdsShortCall(user, thenAt: 189.5)
            #expect(await user.nowSees("Notifications, 4 unread, needs attention"))
            try await user.click("Notifications, 4 unread, needs attention")
            #expect(await user.nowSees(.named("NVDA Jan 15 195 C may be assigned", in: BellPopoverBodyView.self)))
            await user.press(.escape)

            try await user.chooses("View", "Notifications")
            try await user.click(.named("NVDA Jan 15 195 C may be assigned", in: NotificationListView.self))
            try await user.click(user.button("Open the Option Chain"))
            #expect(await user.waits { user.store.navigation.tradeSubView == .optionChain })
            #expect(user.store.navigation.activeSymbol == "NVDA")

            // Away from the strike nothing is left to do, and the notice can still be read.
            try await nvda(user, at: 178)
            try await user.chooses("View", "Notifications")
            #expect(await user.nowMisses(.named("NVDA Jan 15 195 C may be assigned", in: NotificationListView.self)))
            try await user.click(.named("All, ", in: NotificationCategoriesView.self))
            #expect(await user.nowSees(.named("NVDA Jan 15 195 C may be assigned", in: NotificationListView.self)))
        }
    }

    @Test("Move Level in a notice brings Keel forward with the field in the bell; locked it only shows the lock screen")
    func buttonsOfTheNotice() async throws {
        try await AppUser.opensKeel { user in
            let store = user.store
            let notifier = try #require(store.effects.notifier as? SilentUserNotifier)
            let nvda = try #require(store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" }).subject
            try await store.addOrReplaceAlertRule(AlertRule(
                id: "mine", subject: nvda, condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(188)]),
                repeatRule: .onlyOnce, createdAt: store.clock.now
            ))
            store.isAppInForeground = false
            try await self.nvda(user, at: 188.5)
            let notice = try #require(notifier.postedRequests.last { $0.id.hasPrefix("mine:") })
            #expect(notice.actions == [.watchAgain, .moveLevel])
            @MainActor func rule() -> AlertRule? { store.alertEngineState.rules.first { $0.id == "mine" } }
            var cameForward = 0
            @MainActor func press(_ action: AlertPostFireAction) async throws {
                let answer = try #require(NoticeAnswer(
                    actionIdentifier: action.rawValue, isClick: false, notificationIdentifier: notice.id, userInfo: [:]
                ))
                await user.controller.alertsCoordinator.take(answer) { cameForward += 1 }
                await user.settle()
            }

            #expect(await store.lockWorkspace())
            try await press(.watchAgain)
            #expect(rule()?.isEnabled == false)
            #expect(cameForward == 1)
            try await press(.moveLevel)
            #expect(cameForward == 2)
            #expect(store.overlays.popover == nil)
            _ = await store.enterLockPINText("123456")
            await user.settle()
            // Keys do nothing in the first second after a PIN (`A176`); on a quick Mac the level below is typed within it.
            store.postPinKeyGuard.disarm()

            try await press(.watchAgain)
            #expect(rule()?.isEnabled == true)
            try await press(.turnOff)
            #expect(rule()?.isEnabled == false)
            #expect(cameForward == 2, "these two need no window")

            try await press(.moveLevel)
            #expect(cameForward == 3)
            #expect(store.navigation.page == .trade)
            #expect(await user.nowSees(.kind(NSTextField.self, in: BellPopoverBodyView.self)))
            await user.press("a", .command)
            await user.type("199.50")
            await user.press(.return)
            #expect(await user.waits { rule()?.chartLevelPrice == 199.5 })
            #expect(rule()?.isEnabled == true)

            try await store.deleteAlert(id: "mine")
            try await press(.moveLevel)
            #expect(cameForward == 3, "an alert that is gone does nothing")
        }
    }

    @Test("A notice of an account that is not on show: no button and no click does anything, and Keel says whose it is")
    func noticeOfTheOtherAccount() async throws {
        try await AppUser.opensKeel { user in
            let store = user.store
            let notifier = try #require(store.effects.notifier as? SilentUserNotifier)
            // Notices that Keel does not keep: what macOS shows of them stays when the account changes.
            store.isAppInForeground = false
            try await holdsShortCall(user, thenAt: 189.5)
            let risk = try #require(notifier.postedRequests.last { $0.kind == .optionRisk })
            #expect(risk.account == "DU0000000")
            let held = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
            let subject = AlertSubject.stockPosition(held)
            let own = try await store.saveAlert(
                subject: subject, condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(90_000)]),
                repeatRule: .onlyOnce, hours: .preMarketToAfterHours, note: "", context: AlertSubjectContext(subject: subject)
            )
            let rules = store.alertEngineState.rules

            await store.gatewaySignsIn(to: [CanonicalMarket.accountId, CanonicalMarket.liveAccountId])
            await store.changeAccount(to: CanonicalMarket.liveAccountId)
            await user.settle()
            let page = store.navigation.page
            var cameForward = 0
            for (id, action) in [(risk.id, "any"), ("\(own.id):20261204", AlertPostFireAction.turnOff.rawValue)] {
                let payload = MacOSNotificationPayload.make(from: SystemNotificationRequest(
                    id: id, title: "T", body: "B", kind: .priceAlert, account: risk.account, timestamp: .distantPast
                ))
                let answer = try #require(NoticeAnswer(
                    actionIdentifier: action, isClick: action == "any", notificationIdentifier: id, userInfo: payload.userInfo
                ))
                await user.controller.alertsCoordinator.take(answer) { cameForward += 1 }
                #expect(await user.nowSees("This notice belongs to PAPER DU\u{2022}\u{2022}\u{2022}0000."))
                await user.press(.return)
                #expect(await user.waits { store.overlays.confirmationAlert == nil })
            }
            #expect(cameForward == 2 && store.navigation.page == page)

            await store.changeAccount(to: "DU0000000")
            await user.settle()
            #expect(store.alertEngineState.rules.first { $0.id == own.id }?.isEnabled == true)
            #expect(store.alertEngineState.rules.map(\.id) == rules.map(\.id))
        }
    }

    @Test("A replay of the morning: the bell counts what had arrived by then")
    func badgesOfTheMorning() async throws {
        try await AppUser.opensKeel { user in
            #expect(user.sees("Notifications, 3 unread, needs attention"))
            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: 600))
            await user.settle()
            #expect(user.store.shownNotificationBadge.unreadCount == 1)
            #expect(await user.nowSees("Notifications, 1 unread, needs attention"))
            #expect(user.store.returnToLive())
            #expect(await user.nowSees("Notifications, 3 unread, needs attention"))
        }
    }

    @Test("macOS gets one category for each set of buttons, and only Move Level brings Keel forward by itself")
    func categoriesOfMacOS() throws {
        let sets = NoticeButtonSet.all(in: .english)
        let categories = LiveUserNotifier.categories(of: sets)
        #expect(Set(categories.map(\.identifier)) == Set(sets.map(\.id)))
        for action in categories.flatMap(\.actions) {
            #expect(action.options.contains(.foreground) == (action.identifier == AlertPostFireAction.moveLevel.rawValue))
        }
        let request = SystemNotificationRequest(
            id: "mine:20261204", title: "T", body: "B", kind: .priceAlert, actions: [.watchAgain, .moveLevel], timestamp: .distantPast
        )
        #expect(categories.contains { $0.identifier == MacOSNotificationPayload.make(from: request).categoryIdentifier })
    }
}
