import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

@Suite("KeelCore A170 — Space in the Bell")
@MainActor
struct BellSpaceA170CoreTests {
    private typealias Support = WorkspaceTestSupport

    @Test("One preview function covers all NotificationKinds; bell leaves out only non-trading kinds (connection & Keel)")
    func singlePreviewMappingFunctionMatchesTradingFilter() async throws {
        try await Support.withStore { store in
            let now = store.clock.now
            for kind in NotificationKind.allCases {
                let item = NotificationItem(
                    id: "k-\(kind.rawValue)",
                    timestamp: now,
                    kind: kind,
                    symbol: (kind == .connection || kind == .system) ? nil : "AAPL",
                    title: "Notice \(kind.rawValue)",
                    body: "Body",
                    isUnread: true
                )
                // Notifications page: every kind has a preview
                #expect(KeelStore.previewSelection(for: item, inBell: false) == .notification(id: item.id))
                // Bell: exact same function, leaving out only non-trading kinds
                let expectedBell: WorkspaceSelection? = NotificationPopoverFilter.trading.matches(item)
                    ? .notification(id: item.id)
                    : nil
                #expect(KeelStore.previewSelection(for: item, inBell: true) == expectedBell)
            }
        }
    }

    @Test("Atomic transition: closing the bell and opening preview happens in one version bump with zero neither-open frame")
    func atomicTransitionAndGuards() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            model.togglePopover()
            model.chooseTab(.alerts)
            let rule = try #require(store.alertEngineState.rules.first)
            model.selectAlert(rule.id)

            var states: [(bell: Bool, peek: Bool)] = []
            let token = store.addObserver {
                states.append((bell: store.overlays.popover?.id == NotificationsViewModel.popoverId, peek: store.overlays.isPeekOpen))
            }
            defer { store.removeObserver(token) }

            let versionBefore = store.stateVersion
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(store.stateVersion == versionBefore + 1)
            #expect(!states.isEmpty)
            #expect(states.allSatisfy { !$0.bell && $0.peek })
            #expect(!states.contains { !$0.bell && !$0.peek })
            #expect(store.overlays.popover == nil)
            #expect(store.overlays.isPeekOpen)
            #expect(store.isBellPreviewActive)
        }
    }

    @Test("Alerts tab Space opens all alert kinds (including account) and risk rows as positions; arrows walk alerts then risks")
    func alertsTabAccountAlertRiskRowsAndArrows() async throws {
        try await Support.withStore { store in
            let acctRule = try AlertRule(
                id: "a170-acct",
                subject: .account,
                condition: AlertCondition(kind: .marginCushionBelow, parameters: [.value: .number(25.0)]),
                summaryText: "Margin cushion falls below 25%",
                repeatRule: .onlyOnce,
                hours: .allSessions,
                createdAt: store.clock.now
            )
            try await store.addOrReplaceAlertRule(acctRule)

            let model = NotificationsViewModel(store: store)
            model.togglePopover()
            model.chooseTab(.alerts)

            // Account alert previews on Trade page too (even though Trade is on NVDA)
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            model.selectAlert(acctRule.id)
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(store.overlays.popover == nil)
            #expect(store.overlays.isPeekOpen)
            #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "NVDA")
            let acctVM = store.peekPanelViewModel()
            #expect(acctVM.kind == .alert)
            #expect(acctVM.target == .alert(id: acctRule.id, symbol: nil))

            // Close and reopen bell; walk with arrows to a risk row and open position preview
            store.closePeek()
            model.togglePopover()
            model.chooseTab(.alerts)
            let risks = model.riskRows
            #expect(!risks.isEmpty)
            let firstRisk = try #require(risks.first)
            model.selectRisk(firstRisk.id)
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(store.overlays.popover == nil)
            #expect(store.overlays.isPeekOpen)
            let riskVM = store.peekPanelViewModel()
            #expect(riskVM.kind == .stockPosition || riskVM.kind == .optionPosition)
            #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "NVDA")

            // Arrow up from first risk goes back to the last alert (account alert)
            #expect(store.walkPeekSelection(key: .up))
            #expect(store.peekPanelViewModel().kind == .alert)
            #expect(store.peekPanelViewModel().target == .alert(id: acctRule.id, symbol: nil))

            // Arrow down goes back to the first risk row
            #expect(store.walkPeekSelection(key: .down))
            #expect(store.selection == .position(id: firstRisk.positionId))
        }
    }

    @Test("Notifications tab skips connection and Keel rows in preview arrows, preserves unread/handled, and does nothing on connection/Keel Space")
    func notificationsTabWalkSkipsConnectionAndKeel() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)
            model.togglePopover()
            model.chooseTab(.notifications)
            model.chooseFilter(.all)

            // Connection notification: Space does nothing, bell stays open
            store.setSelection(.notification(id: "n4"))
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(model.isPopoverOpen)
            #expect(!store.overlays.isPeekOpen)

            // Keel system notification: Space does nothing, bell stays open
            store.setSelection(.notification(id: "n9"))
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(model.isPopoverOpen)
            #expect(!store.overlays.isPeekOpen)

            // Unread rejected order n1: Space opens preview without marking read or handled
            let unreadBefore = store.notificationBadge.unreadCount
            store.setSelection(.notification(id: "n1"))
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(!model.isPopoverOpen)
            #expect(store.overlays.isPeekOpen)
            #expect(store.peekPanelViewModel().kind == .notification)
            let entryN1 = try #require(store.notificationEntries.first { $0.id == "n1" })
            #expect(entryN1.item.isUnread)
            #expect(!entryN1.isHandled)
            #expect(store.notificationBadge.unreadCount == unreadBefore)

            // Walk whole All list from top to bottom: must contain zero connection or system notifications
            store.closePeek()
            model.togglePopover()
            model.chooseFilter(.all)
            let visible = store.bellVisibleNotificationEntries(filter: .all)
            let expectedPreviewIds = visible
                .filter { NotificationPopoverFilter.trading.matches($0.item) }
                .map(\.id)
            #expect(expectedPreviewIds.count < visible.count)
            store.setSelection(.notification(id: try #require(expectedPreviewIds.first)))
            #expect(await model.handleKey(KeyInputEvent(key: .space)))

            var walked: [String] = []
            for _ in 0..<expectedPreviewIds.count {
                if case .notification(let id) = store.selection {
                    walked.append(id)
                }
                _ = store.walkPeekSelection(key: .down)
            }
            #expect(walked == expectedPreviewIds)
            #expect(!walked.contains("n4"))
            #expect(!walked.contains("n9"))
            #expect(store.notificationBadge.unreadCount == unreadBefore)
        }
    }

    @Test("Nothing happens when chosen row is hidden by tab, filter, or symbol; held Space does not toggle; blocked by lock/question/sheet/review")
    func nothingHappensWhenHiddenRepeatOrBlocked() async throws {
        try await Support.withStore { store in
            let model = NotificationsViewModel(store: store)

            // 1. No row chosen
            model.togglePopover()
            model.chooseTab(.notifications)
            store.setSelection(nil)
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(model.isPopoverOpen && !store.overlays.isPeekOpen)

            // 2. Read row hidden by Unread filter
            model.chooseFilter(.all)
            store.setSelection(.notification(id: "n3")) // read price alert
            model.chooseFilter(.unread)
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(model.isPopoverOpen && !store.overlays.isPeekOpen)

            // 3. Chosen notification hidden when switched to Alerts tab
            model.chooseFilter(.all)
            store.setSelection(.notification(id: "n5"))
            model.chooseTab(.alerts)
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(model.isPopoverOpen && !store.overlays.isPeekOpen)

            // 4. Chosen AAPL alert hidden when filtered to NVDA only
            let aaplRule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "AAPL" })
            model.selectAlert(aaplRule.id)
            model.showAlerts(on: "NVDA")
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(model.isPopoverOpen && !store.overlays.isPeekOpen)

            // 5. Held Space (isRepeat: true) does not open or toggle
            model.showEveryAlert()
            model.selectAlert(aaplRule.id)
            #expect(await model.handleKey(KeyInputEvent(key: .space, isRepeat: true)))
            #expect(model.isPopoverOpen && !store.overlays.isPeekOpen)

            #expect(await model.handleKey(KeyInputEvent(key: .space, isRepeat: false)))
            #expect(!model.isPopoverOpen && store.overlays.isPeekOpen)
            #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .space, isRepeat: true)))
            #expect(store.overlays.isPeekOpen)

            // 6. Blocked by confirmation alert (question), sheet, lock
            store.closePeek()
            model.togglePopover()
            model.chooseTab(.alerts)
            model.selectAlert(aaplRule.id)
            #expect(store.askCancelAllOrders())
            #expect(store.overlays.confirmationAlert != nil)
            #expect(!(await model.handleKey(KeyInputEvent(key: .space))))
            #expect(!store.overlays.isPeekOpen)
            let cancelIdx = try #require(store.overlays.confirmationAlert?.buttons.firstIndex { $0.role == .cancel })
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: cancelIdx)
            #expect(store.overlays.confirmationAlert == nil)

            store.openSheet("alertwin")
            #expect(!(await model.handleKey(KeyInputEvent(key: .space))))
            #expect(!store.overlays.isPeekOpen)
            store.closeSheet("alertwin")

            // 7. Empty History page still allows bell preview and Space reopen
            await store.navigate(to: .history)
            store.tradeHistory.setQuery("ZZZZ")
            #expect(store.tradeHistory.rowSelections(localizer: store.localizer).isEmpty)
            #expect(!store.isPreviewPossible)
            model.togglePopover()
            model.chooseTab(.alerts)
            model.selectAlert(aaplRule.id)
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(store.overlays.isPeekOpen)
            #expect(store.isPreviewPossible)
            store.closePeek()
            #expect(store.isPreviewPossible)
            store.openPeek()
            #expect(store.overlays.isPeekOpen)
            #expect(store.peekPanelViewModel().kind == .alert)
        }
    }

    @Test("Deleting an alert during a bell preview advances along the bell's Alerts list on any page")
    func deletingAlertInBellPreviewOnTradeAdvancesInBellList() async throws {
        try await Support.withStore { store in
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            let model = NotificationsViewModel(store: store)
            model.togglePopover()
            model.chooseTab(.alerts)
            let rules = store.alertEngineState.rules
            #expect(rules.count >= 2)
            model.selectAlert(rules[0].id)
            #expect(await model.handleKey(KeyInputEvent(key: .space)))
            #expect(store.overlays.isPeekOpen)
            #expect(store.peekPanelViewModel().target == .alert(id: rules[0].id, symbol: rules[0].subject.underlyingSymbol))

            try await store.deleteAlert(id: rules[0].id)
            #expect(store.overlays.isPeekOpen)
            #expect(store.selection == .alert(id: rules[1].id))
            #expect(store.peekPanelViewModel().kind == .alert)
            #expect(store.isBellPreviewActive)
        }
    }
}
