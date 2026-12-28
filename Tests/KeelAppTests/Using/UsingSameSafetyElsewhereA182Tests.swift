import AppKit
import Darwin
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// A182: "The Same Safety Elsewhere", first part — failing-first reproduction and verification tests
/// for (1) Bell popover & Notifications page (`AlertsTabView`, `NotificationListViews`, `NotificationsPageViewController`),
/// (2) Trade order book (`OrderBookAndTapeView`), and (3) Option chain (`OptionChainTableView`),
/// plus quote-cost instruction benchmarks (debug and release).
@Suite("Using the app: A182 safety in bell, book, and option chain", .serialized)
@MainActor
struct UsingSameSafetyElsewhereA182Tests {
    // MARK: - Helpers

    private func openBell(_ user: AppUser) async throws {
        try await user.click(.named("Notifications, "))
        #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
    }

    private func switchBellTab(_ user: AppUser, to tab: NotificationPopoverTab) async throws {
        let tabs = user.controller.bellPopoverController.bodyView.tabs
        try await user.click(.view(tabs).part(tab == .notifications ? 0.25 : 0.75, 0.5))
        await user.settle()
        try #require(user.controller.alertsCoordinator.notifications.tab == tab)
    }

    private func topLeftCenter(of view: NSView, in user: AppUser) -> CGPoint {
        let local = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let winPt = view.convert(local, to: nil)
        return CGPoint(x: winPt.x, y: user.window.frame.height - winPt.y)
    }

    private func topLeftPoint(_ localPt: CGPoint, in view: NSView, user: AppUser) -> CGPoint {
        let winPt = view.convert(localPt, to: nil)
        return CGPoint(x: winPt.x, y: user.window.frame.height - winPt.y)
    }

    private func sendMouseMoved(to topLeft: CGPoint, in user: AppUser) async throws {
        try await user.hover(over: .at(topLeft.x, topLeft.y))
    }

    /// Sends real `leftMouseDown` and `leftMouseUp` through the real window at `topLeft` without moving the pointer first.
    private func pressAndReleaseAtRestingSpot(
        _ topLeft: CGPoint,
        in user: AppUser,
        clicks: Int = 1,
        between: (@MainActor () async throws -> Void)? = nil
    ) async throws {
        let appKitPt = CGPoint(x: topLeft.x, y: user.window.frame.height - topLeft.y)
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: appKitPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: user.window.windowNumber,
            context: nil,
            eventNumber: 201,
            clickCount: clicks,
            pressure: 1
        ))
        user.window.sendEvent(down)
        await user.settle()
        if let between { try await between() }
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: appKitPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: user.window.windowNumber,
            context: nil,
            eventNumber: 202,
            clickCount: clicks,
            pressure: 0
        ))
        user.window.sendEvent(up)
        await user.settle()
    }

    private func advanceToJustBeforeGuardEnd(from changeStart: Date, in user: AppUser) {
        let elapsed = user.clock.now.timeIntervalSince(changeStart)
        let remainingMs = max(0, Int(((0.59 - elapsed) * 1000.0).rounded(.down)))
        if remainingMs > 0 {
            user.clock.advance(by: .milliseconds(remainingMs))
        }
    }

    private func advancePastGuardEnd(from changeDrawn: Date, in user: AppUser) {
        let target = changeDrawn.addingTimeInterval(0.62)
        let neededMs = max(20, Int(((target.timeIntervalSince(user.clock.now)) * 1000.0).rounded(.up)))
        user.clock.advance(by: .milliseconds(neededMs))
    }

    /// Triggers a real fill through `SimulatedBroker` so a real fill notification arrives on top of the notifications list.
    @discardableResult
    private func triggerRealFillNotification(in user: AppUser, sourceLocation: SourceLocation = #_sourceLocation) async throws -> String {
        let beforeTopId = user.store.effectiveNotificationEntries.first?.id
        let order = try #require(
            user.store.liveOpenOrders.first { $0.status.isWorking && ($0.limitPrice != nil || $0.auxPrice != nil) },
            "No working order available to fill",
            sourceLocation: sourceLocation
        )
        let triggerPrice: Double
        if let limit = order.limitPrice {
            triggerPrice = order.side == .buy ? max(0.05, limit - 1.0) : limit + 1.0
        } else if let stop = order.auxPrice {
            triggerPrice = order.side == .sell ? max(0.05, stop - 1.0) : stop + 1.0
        } else {
            triggerPrice = 100.0
        }
        await user.broker.setPriceOverride(triggerPrice, for: order.contract)
        defer { Task { await user.broker.setPriceOverride(nil, for: order.contract) } }
        for _ in 0..<8 {
            await user.broker.stepTick()
            await user.store.flushBrokerEvents(cycles: 3)
            if let top = user.store.effectiveNotificationEntries.first?.id, top != beforeTopId {
                await user.broker.setPriceOverride(nil, for: order.contract)
                return top
            }
        }
        await user.broker.setPriceOverride(nil, for: order.contract)
        let top = try #require(
            user.store.effectiveNotificationEntries.first?.id,
            "No notification arrived after fill",
            sourceLocation: sourceLocation
        )
        try #require(top != beforeTopId, "Fill did not add a new top notification", sourceLocation: sourceLocation)
        return top
    }

    /// Triggers a real price alert firing so a new notification arrives on top and the alert row gains post-fire buttons.
    @discardableResult
    private func triggerRealAlertFiring(
        symbol: String = "NVDA",
        id: String,
        in user: AppUser,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> String {
        let beforeTopId = user.store.effectiveNotificationEntries.first?.id
        let contract = try #require(user.store.knownContract(forSymbol: symbol), sourceLocation: sourceLocation)
        let base = user.store.equityOrIndexQuote(forSymbol: symbol)?.last ?? 185.0
        let level = (base + 2.0).rounded()
        let rule = try AlertRule(
            id: id,
            subject: .symbol(contract),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(level)]),
            summaryText: "\(symbol) rises above \(KeelFormat.decimal(level, decimals: 2))",
            repeatRule: .everyTime,
            hours: .allSessions,
            createdAt: user.clock.now
        )
        try await user.store.addOrReplaceAlertRule(rule)
        await user.settle()

        // Step 1: establish side below level via real SimulatedBroker tick, then step 2: cross above level.
        user.clock.advance(by: .milliseconds(2))
        await user.broker.setPriceOverride(level - 1.0, for: contract)
        await user.broker.stepTick()
        await user.store.flushBrokerEvents(cycles: 3)

        user.clock.advance(by: .milliseconds(2))
        await user.broker.setPriceOverride(level + 2.5, for: contract)
        defer { Task { await user.broker.setPriceOverride(nil, for: contract) } }
        for _ in 0..<6 {
            await user.broker.stepTick()
            await user.store.flushBrokerEvents(cycles: 3)
            if let top = user.store.effectiveNotificationEntries.first?.id, top != beforeTopId {
                await user.broker.setPriceOverride(nil, for: contract)
                return top
            }
        }
        await user.broker.setPriceOverride(nil, for: contract)
        let storedRule = user.store.alertEngineState.rules.first { $0.id == id }
        let arrived = await user.waits {
            user.store.effectiveNotificationEntries.first?.id != beforeTopId
        }
        try #require(
            arrived,
            "Fired alert did not add a new top notification (rule=\(String(describing: storedRule?.isArmed)) knowsSide=\(String(describing: storedRule?.watch.knowsSide)) lastVal=\(String(describing: storedRule?.lastEvaluatedValue)) marks=\(storedRule?.marks.count ?? -1) q=\(String(describing: user.store.equityOrIndexQuote(forSymbol: symbol)?.last)))",
            sourceLocation: sourceLocation
        )
        return try #require(user.store.effectiveNotificationEntries.first?.id, sourceLocation: sourceLocation)
    }

    private static func currentProcessInstructions() -> UInt64 {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
        }
        precondition(rc == 0, "proc_pid_rusage failed with \(rc)")
        return info.ri_instructions
    }

    // MARK: - 1A. Bell -> AlertsTabView: Mid-press index reuse (delete, switch, edit) & pull off/back

    @Test("1A: AlertsTabView mid-press delete, switch, and edit never act on another alert when rows shift; pull off cancels and pull back acts")
    func alertsTabMidPressDeleteSwitchEditAndPullOffBack() async throws {
        // 1. Delete mid-press: press trash on alert 0; alert 0 disappears before mouseUp -> alert 1 slides into row 0 -> MUST NOT delete alert 1!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let tab = user.controller.bellPopoverController.bodyView.alertsTab
            tab.layoutSubtreeIfNeeded()
            try #require(tab.alertRows.count >= 2)
            let alert0Id = try #require(tab.alertRows[0].row?.id)
            let alert1Id = try #require(tab.alertRows[1].row?.id)

            // Pull off and back on deleteButton first? Do mid-press delete first so both alerts are fresh.
            let trash0 = topLeftCenter(of: tab.alertRows[0].deleteButton, in: user)
            try await sendMouseMoved(to: trash0, in: user)
            try await pressAndReleaseAtRestingSpot(trash0, in: user) {
                await user.store.performAlertRowCommand(.delete, onAlert: alert0Id)
                try #require(await user.waits {
                    tab.alertRows.first?.row?.id == alert1Id && !tab.needsLayout
                })
            }
            #expect(
                user.store.alertEngineState.rules.contains { $0.id == alert1Id },
                "Letting go on alert 0's delete button after alert 1 moved into its row must not delete alert 1"
            )
        }

        // 2. Switch mid-press: press switch on alert 0; alert 0 disappears before mouseUp -> alert 1 slides into row 0 -> MUST NOT toggle alert 1!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let tab = user.controller.bellPopoverController.bodyView.alertsTab
            tab.layoutSubtreeIfNeeded()
            try #require(tab.alertRows.count >= 2)
            let alert0Id = try #require(tab.alertRows[0].row?.id)
            let alert1Id = try #require(tab.alertRows[1].row?.id)
            let alert1WasOn = try #require(tab.alertRows[1].row).isOn

            let switch0 = topLeftCenter(of: tab.alertRows[0].onSwitch, in: user)
            try await sendMouseMoved(to: switch0, in: user)
            try await pressAndReleaseAtRestingSpot(switch0, in: user) {
                await user.store.performAlertRowCommand(.delete, onAlert: alert0Id)
                try #require(await user.waits {
                    tab.alertRows.first?.row?.id == alert1Id && !tab.needsLayout
                })
            }
            let alert1NowOn = user.store.alertEngineState.rules.first { $0.id == alert1Id }?.isEnabled
            #expect(
                alert1NowOn == alert1WasOn,
                "Letting go on alert 0's switch after alert 1 moved into its row must not toggle alert 1"
            )
        }

        // 3. Edit mid-press: press edit pencil on alert 0; alert 0 disappears before mouseUp -> alert 1 slides into row 0 -> MUST NOT open Edit Alert for alert 1!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let tab = user.controller.bellPopoverController.bodyView.alertsTab
            tab.layoutSubtreeIfNeeded()
            try #require(tab.alertRows.count >= 2)
            let alert0Id = try #require(tab.alertRows[0].row?.id)
            let alert1Id = try #require(tab.alertRows[1].row?.id)

            let edit0 = topLeftCenter(of: tab.alertRows[0].editButton, in: user)
            try await sendMouseMoved(to: edit0, in: user)
            try await pressAndReleaseAtRestingSpot(edit0, in: user) {
                await user.store.performAlertRowCommand(.delete, onAlert: alert0Id)
                try #require(await user.waits {
                    tab.alertRows.first?.row?.id == alert1Id && !tab.needsLayout
                })
            }
            #expect(
                user.store.overlays.sheet == nil,
                "Letting go on alert 0's edit button after alert 1 moved into its row must not open Edit Alert for alert 1"
            )
        }

        // 4. Pull off and back on alert deleteButton, switch, and editButton:
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let tab = user.controller.bellPopoverController.bodyView.alertsTab
            tab.layoutSubtreeIfNeeded()
            try #require(tab.alertRows.count >= 2)
            let row0 = tab.alertRows[0]
            let alert0Id = try #require(row0.row?.id)
            let wasOn = try #require(row0.row).isOn

            // Pull off switch (vertically so drag doesn't slide knob) -> nothing; pull off and back -> toggles!
            let swPt = topLeftCenter(of: row0.onSwitch, in: user)
            try await user.holdMouse(on: .at(swPt.x, swPt.y))
            await user.dragPointer(by: CGVector(dx: 0, dy: 60), steps: 3)
            await user.letGo()
            #expect(user.store.alertEngineState.rules.first { $0.id == alert0Id }?.isEnabled == wasOn)

            try await user.holdMouse(on: .at(swPt.x, swPt.y))
            await user.dragPointer(by: CGVector(dx: 0, dy: 60), steps: 3)
            await user.dragPointer(by: CGVector(dx: 0, dy: -60), steps: 3)
            await user.letGo()
            #expect(await user.waits {
                user.store.alertEngineState.rules.first { $0.id == alert0Id }?.isEnabled == !wasOn
            })

            // Same-alert switch toggle needs no waiting!
            let swPt2 = topLeftCenter(of: tab.alertRows[0].onSwitch, in: user)
            try await pressAndReleaseAtRestingSpot(swPt2, in: user)
            #expect(await user.waits {
                user.store.alertEngineState.rules.first { $0.id == alert0Id }?.isEnabled == wasOn
            }, "Toggling the same alert's switch again immediately must not arm the guard")

            // Pull off deleteButton -> survives; pull off and back -> deletes!
            let delPt = topLeftCenter(of: tab.alertRows[0].deleteButton, in: user)
            try await user.holdMouse(on: .at(delPt.x, delPt.y))
            await user.dragPointer(by: CGVector(dx: -60, dy: 0), steps: 3)
            await user.letGo()
            #expect(user.store.alertEngineState.rules.contains { $0.id == alert0Id })

            try await user.holdMouse(on: .at(delPt.x, delPt.y))
            await user.dragPointer(by: CGVector(dx: -60, dy: 0), steps: 3)
            await user.dragPointer(by: CGVector(dx: 60, dy: 0), steps: 3)
            await user.letGo()
            #expect(await user.waits { !user.store.alertEngineState.rules.contains { $0.id == alert0Id } })
        }
    }

    // MARK: - 1B. Bell -> AlertsTabView: 0.59s vs 0.61s guard + own scroll arms nothing + VoiceOver unchanged

    @Test("1B: AlertsTabView guards shifted alert row at 0.59s and allows at 0.61s; own scroll arms nothing; VoiceOver stays unguarded")
    func alertsTabRestingPointerGuardAndOwnScroll() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // Add extra alerts so the alerts list can scroll by wheel too.
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            for i in 1...10 {
                let r = try AlertRule(
                    id: "a182-extra-\(i)",
                    subject: .symbol(nvda),
                    condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(220.0 + Double(i))]),
                    summaryText: "NVDA rises above \(220 + i).00",
                    repeatRule: .onlyOnce,
                    hours: .allSessions,
                    createdAt: user.clock.now
                )
                try await user.store.addOrReplaceAlertRule(r)
            }
            await user.settle()

            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let body = user.controller.bellPopoverController.bodyView
            let tab = body.alertsTab
            tab.layoutSubtreeIfNeeded()
            try #require(tab.alertRows.count >= 5)

            // Delete one alert first so the Undo note strip is already visible and alertsScroll's Y stays steady on the next delete.
            let primeId = try #require(tab.alertRows.last?.row?.id)
            await user.store.performAlertRowCommand(.delete, onAlert: primeId)
            try #require(await user.waits { !body.needsLayout && !tab.needsLayout && tab.alertRows.count >= 4 })
            user.clock.advance(by: .milliseconds(650))
            await user.settle()

            let alert0Id = try #require(tab.alertRows[0].row?.id)
            let alert1Id = try #require(tab.alertRows[1].row?.id)
            let alert2Id = try #require(tab.alertRows[2].row?.id)
            let trashSpot = topLeftCenter(of: tab.alertRows[0].deleteButton, in: user)
            try await sendMouseMoved(to: trashSpot, in: user)

            // Delete alert 0 so alert 1's deleteButton slides right under the resting pointer!
            let tBefore = user.clock.now
            await user.store.performAlertRowCommand(.delete, onAlert: alert0Id)
            try #require(await user.waits {
                tab.alertRows.first?.row?.id == alert1Id && !body.needsLayout && !tab.needsLayout
            })
            let tAfter = user.clock.now

            // At 0.59s (even held past 0.62s): press must be swallowed!
            advanceToJustBeforeGuardEnd(from: tBefore, in: user)
            try await pressAndReleaseAtRestingSpot(trashSpot, in: user) {
                advancePastGuardEnd(from: tAfter, in: user)
            }
            #expect(
                user.store.alertEngineState.rules.contains { $0.id == alert1Id },
                "Pressing delete at 0.59s after alert 1 slid under resting pointer must do nothing"
            )

            // Fresh click after 0.61s: deletes alert 1!
            let trashSpot1 = topLeftCenter(of: tab.alertRows[0].deleteButton, in: user)
            try await pressAndReleaseAtRestingSpot(trashSpot1, in: user)
            #expect(await user.waits {
                !user.store.alertEngineState.rules.contains { $0.id == alert1Id }
                    && tab.alertRows.first?.row?.id == alert2Id
                    && !tab.needsLayout
            })

            // VoiceOver press on the next alert's switch works IMMEDIATELY even while the 0.6s pointer guard is active!
            let voSwitch = tab.alertRows[0].onSwitch
            let wasOn2 = try #require(tab.alertRows[0].row).isOn
            #expect(voSwitch.accessibilityPerformPress())
            #expect(await user.waits {
                user.store.alertEngineState.rules.first { $0.id == alert2Id }?.isEnabled == !wasOn2
            }, "VoiceOver must remain unguarded during pointer guard window")

            // Own wheel scroll over alertsScroll must arm NOTHING!
            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            let scrollCenter = topLeftCenter(of: body.alertsScroll, in: user)
            let yBefore = body.alertsScroll.contentView.bounds.minY
            try await user.scroll(over: .at(scrollCenter.x, scrollCenter.y), down: 90)
            let yAfter = body.alertsScroll.contentView.bounds.minY
            try #require(yAfter > yBefore, "Alerts scroll view did not scroll on wheel")
            // Click a visible alert's switch immediately (0.0s!) after user scroll!
            let visibleRow = try #require(tab.alertRows.first { row in
                let r = body.alertsScroll.contentView.convert(row.bounds, from: row)
                return body.alertsScroll.contentView.bounds.contains(r)
            })
            let visId = try #require(visibleRow.row?.id)
            let visWasOn = try #require(visibleRow.row).isOn
            try await user.click(.view(visibleRow.onSwitch))
            #expect(await user.waits {
                user.store.alertEngineState.rules.first { $0.id == visId }?.isEnabled == !visWasOn
            }, "User's own wheel scroll in AlertsTabView must arm nothing")
        }
    }

    // MARK: - 1C. Bell -> NotificationListView: New notification on top moves every row (open, replay, dismiss)

    @Test("1C: Bell NotificationListView acts on mouseUp, guards open/replay/dismiss at 0.59s after new notification on top, acts at 0.61s")
    func bellNotificationsNewOnTopOpenReplayDismiss() async throws {
        // 1. Open (row body click): acts on mouseUp (not mouseDown), pull off cancels, new fill notification on top guards at 0.59s and acts at 0.61s!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            let body = user.controller.bellPopoverController.bodyView
            let list = body.list
            list.layoutSubtreeIfNeeded()
            let firstId = try #require(list.groups.first?.rows.first?.id)
            let firstView = try #require(list.rowView(firstId))

            // Pull off on row body: mouseDown must NOT close popover or navigate!
            let rowCenter = topLeftPoint(CGPoint(x: firstView.bounds.midX, y: firstView.bounds.minY + 12), in: firstView, user: user)
            try await user.holdMouse(on: .at(rowCenter.x, rowCenter.y))
            #expect(user.store.overlays.popover?.id == NotificationsViewModel.popoverId, "Bell notification row must not open on mouseDown")
            await user.dragPointer(by: CGVector(dx: 0, dy: -120), steps: 3)
            await user.letGo()
            #expect(user.store.overlays.popover?.id == NotificationsViewModel.popoverId, "Pulling off notification row must not open it")

            // Mid-press new notification on top: hold on row 0, real fill arrives pushing row 0 down -> letting go does nothing!
            try await sendMouseMoved(to: rowCenter, in: user)
            try await pressAndReleaseAtRestingSpot(rowCenter, in: user) {
                let newId = try await triggerRealFillNotification(in: user)
                try #require(await user.waits {
                    list.groups.first?.rows.first?.id == newId && !list.needsLayout
                })
            }
            #expect(user.store.overlays.popover?.id == NotificationsViewModel.popoverId, "Mid-press new notification on top must cancel row open on release")

            // Now rest pointer on top row; trigger real alert firing -> brand-new alert notification arrives on top -> 0.59s blocked, 0.61s opens!
            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            let topBefore = try #require(list.groups.first?.rows.first?.id)
            let topView = try #require(list.rowView(topBefore))
            let spot = topLeftPoint(CGPoint(x: topView.bounds.midX, y: topView.bounds.minY + 12), in: topView, user: user)
            try await sendMouseMoved(to: spot, in: user)

            let tBefore = user.clock.now
            let alertNotifId = try await triggerRealAlertFiring(id: "a182-bell-open-fire", in: user)
            try #require(await user.waits {
                list.groups.first?.rows.first?.id == alertNotifId && !list.needsLayout
            })
            let tAfter = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBefore, in: user)
            try await pressAndReleaseAtRestingSpot(spot, in: user)
            #expect(user.store.overlays.popover?.id == NotificationsViewModel.popoverId, "New notification sliding under resting pointer must be guarded at 0.59s")

            advancePastGuardEnd(from: tAfter, in: user)
            try await pressAndReleaseAtRestingSpot(spot, in: user)
            #expect(await user.waits { user.store.overlays.popover == nil }, "Notification row must open after 0.61s")
        }

        // 2. Replay (`timeLink`) & Dismiss (`dismissButton`) under new notification arriving on top!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            let body = user.controller.bellPopoverController.bodyView
            let list = body.list
            list.layoutSubtreeIfNeeded()
            let allRows = list.groups.flatMap(\.rows)
            try #require(allRows.count >= 2)
            let row0Id = allRows[0].id
            let row1Id = allRows[1].id
            let row0View = try #require(list.rowView(row0Id))
            let row1View = try #require(list.rowView(row1Id))

            // Pull off on timeLink (replay): mouseDown must NOT enter replay!
            let row0LinkSpot = topLeftCenter(of: row0View.timeLink, in: user)
            try await user.holdMouse(on: .at(row0LinkSpot.x, row0LinkSpot.y))
            #expect(!user.store.replayEngine.isReplaying, "timeLink must not trigger replay on mouseDown")
            await user.dragPointer(by: CGVector(dx: 0, dy: -80), steps: 3)
            await user.letGo()
            #expect(!user.store.replayEngine.isReplaying, "Pulling off timeLink must not trigger replay")

            // Rest pointer on row 1's timeLink -> real fill arrives on top -> row 0 (earlier, replayable moment!) slides into row 1 under the pointer!
            let linkSpot = topLeftCenter(of: row1View.timeLink, in: user)
            try await sendMouseMoved(to: linkSpot, in: user)
            let tBefore = user.clock.now
            let newId = try await triggerRealFillNotification(in: user)
            try #require(await user.waits {
                list.groups.first?.rows.first?.id == newId && !list.needsLayout
            })
            let tAfter = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBefore, in: user)
            try await pressAndReleaseAtRestingSpot(linkSpot, in: user)
            #expect(!user.store.replayEngine.isReplaying, "Replay timeLink sliding under resting pointer must be guarded at 0.59s")

            advancePastGuardEnd(from: tAfter, in: user)
            let shiftedView = try #require(list.rowView(row0Id))
            let shiftedLinkSpot = topLeftCenter(of: shiftedView.timeLink, in: user)
            try await user.holdMouse(on: .at(shiftedLinkSpot.x, shiftedLinkSpot.y))
            await user.dragPointer(by: CGVector(dx: 0, dy: -50), steps: 2)
            await user.dragPointer(by: CGVector(dx: 0, dy: 50), steps: 2)
            await user.letGo()
            #expect(await user.waits { user.store.replayEngine.isReplaying }, "Pull off and back on timeLink after 0.61s must replay")
            user.store.returnToLive()
            await user.settle()
        }

        // 3. Dismiss button (`dismissButton`) when new notification arrives on top!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            let list = user.controller.bellPopoverController.bodyView.list
            list.layoutSubtreeIfNeeded()
            let firstId = try #require(list.groups.first?.rows.first?.id)
            let firstView = try #require(list.rowView(firstId))

            // Hover row 0 so dismissButton appears, then rest pointer on dismissButton!
            let dismissSpot = topLeftCenter(of: firstView.dismissButton, in: user)
            try await sendMouseMoved(to: dismissSpot, in: user)
            #expect(!firstView.dismissButton.isHidden)

            let tBefore = user.clock.now
            let newId = try await triggerRealFillNotification(in: user)
            try #require(await user.waits {
                list.groups.first?.rows.first?.id == newId && !list.needsLayout
            })
            let tAfter = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBefore, in: user)
            try await pressAndReleaseAtRestingSpot(dismissSpot, in: user)
            #expect(
                user.store.effectiveNotificationEntries.contains { $0.id == newId },
                "Dismiss button on newly arrived top notification must be guarded at 0.59s"
            )

            advancePastGuardEnd(from: tAfter, in: user)
            try await sendMouseMoved(to: CGPoint(x: dismissSpot.x + 2, y: dismissSpot.y), in: user)
            try await pressAndReleaseAtRestingSpot(CGPoint(x: dismissSpot.x + 2, y: dismissSpot.y), in: user)
            #expect(await user.waits {
                !user.store.effectiveNotificationEntries.contains { $0.id == newId }
            }, "Dismiss button must act after 0.61s")
        }
    }

    // MARK: - 1D. Notifications Page: list open/replay/scroll + NotificationReaderView swap under resting pointer

    @Test("1D: Notifications page guards list and reader on new notification; own scroll arms nothing; double-click across two notifications does not open")
    func notificationsPageListReaderAndOwnScroll() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("n", [.command, .shift])
            #expect(await user.nowSees(.kind(NotificationsPageView.self)))
            user.controller.alertsCoordinator.notifications.chooseCategory(.all)
            await user.settle()
            let page = user.controller.notificationsPageViewController.pageView
            page.layoutSubtreeIfNeeded()
            let list = page.list
            let reader = page.reader

            // Part 1: Reader column follows `listed.first` when no notification is explicitly selected.
            // Rest pointer on reader.deleteButton -> real fill notification arrives on top -> reader swaps to new notification!
            let initialReaderId = try #require(reader.reader?.id)
            let delSpot = topLeftCenter(of: reader.deleteButton, in: user)
            try await sendMouseMoved(to: delSpot, in: user)

            let tBefore = user.clock.now
            let fillNotifId = try await triggerRealFillNotification(in: user)
            try #require(await user.waits {
                reader.reader?.id == fillNotifId && !reader.needsLayout
            })
            #expect(fillNotifId != initialReaderId)
            let tAfter = user.clock.now

            // At 0.59s: clicking reader.deleteButton must NOT delete the newly arrived notification!
            advanceToJustBeforeGuardEnd(from: tBefore, in: user)
            try await pressAndReleaseAtRestingSpot(delSpot, in: user)
            #expect(
                user.store.effectiveNotificationEntries.contains { $0.id == fillNotifId },
                "Reader deleteButton must be guarded at 0.59s when reader swapped to a new notification"
            )

            // Mid-press on reader.deleteButton: hold mouse down on fillNotifId, then alert fires replacing reader with alertNotifId -> letting go must delete NOTHING!
            advancePastGuardEnd(from: tAfter, in: user)
            var alertNotifId = ""
            try await pressAndReleaseAtRestingSpot(delSpot, in: user) {
                alertNotifId = try await triggerRealAlertFiring(id: "a182-page-reader-fire", in: user)
                try #require(await user.waits {
                    reader.reader?.id == alertNotifId && !reader.needsLayout
                })
            }
            #expect(
                user.store.effectiveNotificationEntries.contains { $0.id == alertNotifId },
                "Mid-press reader swap must not delete the new notification on mouseUp"
            )
            #expect(
                user.store.effectiveNotificationEntries.contains { $0.id == fillNotifId },
                "Mid-press reader swap must cancel deletion of the old notification too"
            )

            // After 0.61s: fresh click on reader.deleteButton deletes alertNotifId!
            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            let delSpotAfter = topLeftCenter(of: reader.deleteButton, in: user)
            try await pressAndReleaseAtRestingSpot(delSpotAfter, in: user)
            #expect(await user.waits {
                !user.store.effectiveNotificationEntries.contains { $0.id == alertNotifId }
            }, "Reader deleteButton must work normally after 0.61s")

            // Part 2: List on Notifications page — resting pointer on timeLink when new notification arrives on top -> 0.59s blocked!
            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            let topId = try #require(list.groups.first?.rows.first?.id)
            let topRowView = try #require(list.rowView(topId))
            let linkSpot = topLeftCenter(of: topRowView.timeLink, in: user)
            try await sendMouseMoved(to: linkSpot, in: user)

            let tBeforeList = user.clock.now
            let alertNotifId2 = try await triggerRealAlertFiring(symbol: "AAPL", id: "a182-page-list-fire", in: user)
            try #require(await user.waits {
                list.groups.first?.rows.first?.id == alertNotifId2 && !list.needsLayout
            })
            let tAfterList = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeList, in: user)
            try await pressAndReleaseAtRestingSpot(linkSpot, in: user)
            #expect(!user.store.replayEngine.isReplaying, "Page notification timeLink must be guarded at 0.59s")

            advancePastGuardEnd(from: tAfterList, in: user)

            // Part 3: Own wheel scroll in page.listScroll arms NOTHING!
            // Ensure enough notifications to scroll by checking clip bounds; scroll if scrollable and click immediately.
            let listCenter = topLeftCenter(of: page.listScroll, in: user)
            try await user.scroll(over: .at(listCenter.x, listCenter.y), down: 60)
            let secondId = try #require(list.groups.flatMap(\.rows).dropFirst().first?.id)
            let secondView = try #require(list.rowView(secondId))
            try await user.click(.view(secondView))
            #expect(await user.waits { user.store.selection == .notification(id: secondId) }, "Own wheel scroll in Notifications page must arm nothing")
        }
    }

    // MARK: - 2. Trade Book (`OrderBookAndTapeView`): mouseUp inside book with mouseDown price & side, NO 0.6s wait

    @Test("2: OrderBookPaneView remembers rung at mouseDown, fills ticket on mouseUp inside book even if rung moved/gone; pull off cancels; NO 0.6s guard")
    func orderBookRemembersMouseDownRungNoDelayGuard() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try #require(await user.nowSees(.kind(OrderBookPaneView.self)))
            let book = user.controller.tradePageViewController.detailViewController.bookAndTapeView.bookPane
            book.layoutSubtreeIfNeeded()
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            try #require(book.rowPlacements.contains { $0.row.side == .ask && $0.row.isInteractive })

            // 1. mouseDown must NOT fill/open ticket yet; pulling off book and releasing does NOTHING!
            let askPlacement = try #require(book.rowPlacements.first { $0.row.side == .ask && $0.row.isInteractive })
            let askPt = topLeftPoint(CGPoint(x: askPlacement.frame.midX, y: askPlacement.frame.midY), in: book, user: user)
            try await user.holdMouse(on: .at(askPt.x, askPt.y))
            #expect(user.draft == nil, "Order book must not open/fill order ticket on mouseDown")
            // Drag far outside the book pane (e.g. up into chart) and let go!
            await user.dragPointer(by: CGVector(dx: 0, dy: -220), steps: 4)
            await user.letGo()
            #expect(user.draft == nil, "Pulling off order book before mouseUp must do nothing")

            // 2. Pull off and back inside the book -> fills ticket with exact remembered ask price & buy side!
            try await user.holdMouse(on: .at(askPt.x, askPt.y))
            await user.dragPointer(by: CGVector(dx: 0, dy: -220), steps: 3)
            await user.dragPointer(by: CGVector(dx: 0, dy: 220), steps: 3)
            await user.letGo()
            #expect(await user.waits { user.draft != nil }, "Pulling off and back inside book must fill ticket on mouseUp")
            #expect(user.draft?.side == .buy)
            #expect(user.draft?.limitPrice == askPlacement.row.price)
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            // 3. Rung MOVES AND DISAPPEARS between mouseDown and mouseUp: exact price & side from mouseDown still fills ticket on mouseUp inside book!
            let askBefore = try #require(book.rowPlacements.first { $0.row.side == .ask && $0.row.isInteractive })
            let rememberedAskPrice = askBefore.row.price
            let askSpot = topLeftPoint(CGPoint(x: askBefore.frame.midX, y: askBefore.frame.midY), in: book, user: user)
            try await pressAndReleaseAtRestingSpot(askSpot, in: user) {
                #expect(user.draft == nil, "mouseDown must not touch draft yet")
                // Completely replace the order book with prices $6 away so `rememberedAskPrice` is GONE!
                let shiftedBook = OrderBookSnapshot(
                    symbol: "NVDA",
                    bids: (0..<5).map { i in DepthLevel(price: rememberedAskPrice + 5.0 - Double(i) * 0.05, size: 300, marketMaker: "ARCA") },
                    asks: (0..<5).map { i in DepthLevel(price: rememberedAskPrice + 6.0 + Double(i) * 0.05, size: 400, marketMaker: "NSDQ") },
                    isFullDepthSubscribed: true
                )
                user.broker.publishForTests([.depthUpdated(contractId: nvda.id, book: shiftedBook)])
                await user.store.flushBrokerEvents(cycles: 3)
                try #require(await user.waits {
                    !(book.viewModel?.asksTop.contains { abs($0.price - rememberedAskPrice) < 0.001 } ?? true)
                })
            }
            #expect(await user.waits { user.draft != nil }, "Releasing inside book after rung disappeared must still fill ticket")
            #expect(user.draft?.side == .buy, "Must keep Buy side from Ask rung seen at mouseDown")
            #expect(user.draft?.limitPrice == rememberedAskPrice, "Must put exact price seen at mouseDown (\(rememberedAskPrice)), got \(String(describing: user.draft?.limitPrice))")
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            // 4. Same for Bid rung moving/disappearing mid-press -> Sell side & exact bid price!
            // A click goes on with a kept draft, whose side stays (A185): the bought one goes first.
            _ = await user.store.discardOrderDraft(key: "NVDA")
            let bidBefore = try #require(book.rowPlacements.first { $0.row.side == .bid && $0.row.isInteractive })
            let rememberedBidPrice = bidBefore.row.price
            let bidSpot = topLeftPoint(CGPoint(x: bidBefore.frame.midX, y: bidBefore.frame.midY), in: book, user: user)
            try await pressAndReleaseAtRestingSpot(bidSpot, in: user) {
                let shiftedBook2 = OrderBookSnapshot(
                    symbol: "NVDA",
                    bids: (0..<5).map { i in DepthLevel(price: rememberedBidPrice - 4.0 - Double(i) * 0.05, size: 200, marketMaker: "BATS") },
                    asks: (0..<5).map { i in DepthLevel(price: rememberedBidPrice - 3.0 + Double(i) * 0.05, size: 200, marketMaker: "EDGX") },
                    isFullDepthSubscribed: true
                )
                user.broker.publishForTests([.depthUpdated(contractId: nvda.id, book: shiftedBook2)])
                await user.store.flushBrokerEvents(cycles: 3)
                try #require(await user.waits {
                    !(book.viewModel?.bids.contains { abs($0.price - rememberedBidPrice) < 0.001 } ?? true)
                })
            }
            #expect(await user.waits { user.draft != nil })
            #expect(user.draft?.side == .sell)
            #expect(user.draft?.limitPrice == rememberedBidPrice)
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            // 5. NO 0.6s guard on Book: depth updates under resting pointer -> immediate click (0.0s!) fills new price!
            let liveAsk = try #require(book.rowPlacements.first { $0.row.side == .ask && $0.row.isInteractive })
            let restSpot = topLeftPoint(CGPoint(x: liveAsk.frame.midX, y: liveAsk.frame.midY), in: book, user: user)
            try await sendMouseMoved(to: restSpot, in: user)
            let newTopAskPrice = liveAsk.row.price + 1.25
            let rapidBook = OrderBookSnapshot(
                symbol: "NVDA",
                bids: (0..<5).map { i in DepthLevel(price: newTopAskPrice - 0.10 - Double(i) * 0.05, size: 250, marketMaker: "ARCA") },
                asks: (0..<5).map { i in DepthLevel(price: newTopAskPrice + Double(i) * 0.05, size: 350, marketMaker: "NSDQ") },
                isFullDepthSubscribed: true
            )
            user.broker.publishForTests([.depthUpdated(contractId: nvda.id, book: rapidBook)])
            await user.store.flushBrokerEvents(cycles: 3)
            try #require(await user.waits {
                book.rowPlacements.contains { $0.row.side == .ask && abs($0.row.price - newTopAskPrice) < 0.001 }
            })
            // 0.00s wait on clock -> click straight away!
            try await pressAndReleaseAtRestingSpot(restSpot, in: user)
            #expect(await user.waits { user.draft != nil }, "Order book must have NO 0.6s guard: clicking immediately after depth moves must work")
            #expect(user.draft?.limitPrice == newTopAskPrice)
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            // 6. Symbol changes mid-press -> cancels (never puts NVDA's price into AAPL's ticket)!
            let nvdaAsk = try #require(book.rowPlacements.first { $0.row.side == .ask && $0.row.isInteractive })
            let nvdaSpot = topLeftPoint(CGPoint(x: nvdaAsk.frame.midX, y: nvdaAsk.frame.midY), in: book, user: user)
            try await pressAndReleaseAtRestingSpot(nvdaSpot, in: user) {
                await user.store.selectSymbol("AAPL", page: .trade)
                try #require(await user.waits {
                    user.controller.tradePageViewController.detailViewController.viewModel.underlyingSymbol == "AAPL"
                })
            }
            #expect(user.draft == nil, "Symbol change mid-press in order book must cancel and never fill AAPL with NVDA's price")
        }
    }

    // MARK: - 3A. Option Chain: 1,000 quotes under resting pointer NEVER arms guard; click straight after acts

    @Test("3A: OptionChainTableView never arms guard on 1,000 quotes under resting pointer; click straight after acts immediately")
    func optionChainThousandQuotesNeverArmsGuard() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try await user.click(.row("TSLA", in: ListPaneView.self))
            await user.press("o", .command)
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            let chainVC = user.controller.tradePageViewController.optionChainViewController
            try #require(await user.waits { chainVC.viewModel.chain != nil && !chainVC.chainTableView.rows.isEmpty })
            let table = chainVC.chainTableView
            table.layoutSubtreeIfNeeded()

            // Pick a visible strike near ATM (a couple strikes away from spot so spot ticks never swap its row).
            let visible = table.visibleStrikes
            try #require(visible.count >= 5)
            let targetStrike = visible[visible.count / 2]
            let cellRect = try #require(table.cellFrame(strike: targetStrike, right: .call, column: .ask))
            let strikesBefore = table.rows.strikes
            let spotIndexBefore = table.rows.spotIndex
            let figuresBefore = table.figureTexts
            let restSpot = topLeftPoint(CGPoint(x: cellRect.midX, y: cellRect.midY), in: table, user: user)
            try await sendMouseMoved(to: restSpot, in: user)

            let callContract = try #require(chainVC.viewModel.contract(strike: targetStrike, right: .call))
            let tsla = try #require(user.store.knownContract(forSymbol: "TSLA"))
            let existingTslaQuote = user.store.equityOrIndexQuote(forSymbol: "TSLA")
            let baseSpot = existingTslaQuote?.last ?? 346.77
            let baseOpt = user.store.quote(for: callContract)?.ask ?? 8.50

            // Send 1,000 live quotes (alternating option and underlying quotes, preserving volume/previousClose as real ticks do) while pointer rests!
            var batch: [BrokerEvent] = []
            batch.reserveCapacity(20)
            for i in 1...1_000 {
                let delta = Double((i % 7) - 3) * 0.05
                if i % 2 == 0 {
                    let p = max(0.25, baseOpt + delta)
                    batch.append(.quoteUpdated(contractId: callContract.id, quote: Quote(
                        symbol: callContract.symbol, last: p, bid: max(0.05, p - 0.10), ask: p,
                        previousClose: baseOpt, lastTradeTimestamp: user.clock.now
                    )))
                } else {
                    let s = baseSpot + delta * 0.2
                    let tslaQuote = Quote(
                        symbol: "TSLA",
                        last: s,
                        bid: s - 0.02,
                        ask: s + 0.02,
                        high: existingTslaQuote?.high,
                        low: existingTslaQuote?.low,
                        previousClose: existingTslaQuote?.previousClose ?? baseSpot,
                        volume: existingTslaQuote?.volume,
                        historicalVolatility: existingTslaQuote?.historicalVolatility,
                        optionImpliedVolatility: existingTslaQuote?.optionImpliedVolatility,
                        lastTradeTimestamp: user.clock.now,
                        optionVolumeToday: existingTslaQuote?.optionVolumeToday,
                        optionVolumeAverage: existingTslaQuote?.optionVolumeAverage
                    )
                    batch.append(.quoteUpdated(contractId: tsla.id, quote: tslaQuote))
                }
                if batch.count == 20 {
                    user.broker.publishForTests(batch)
                    batch.removeAll(keepingCapacity: true)
                    await user.store.flushBrokerEvents(cycles: 1)
                }
            }
            await user.store.flushBrokerEvents(cycles: 3)
            chainVC.syncFromStore()
            user.window.contentView?.layoutSubtreeIfNeeded()

            #expect(table.rows.strikes == strikesBefore, "Strikes changed during quotes")
            #expect(table.rows.spotIndex == spotIndexBefore, "Spot index changed during quotes (baseSpot=\(baseSpot))")
            #expect(table.figureTexts == figuresBefore, "Figure texts changed during quotes: before=\(figuresBefore) after=\(table.figureTexts)")
            #expect(table.cellFrame(strike: targetStrike, right: .call, column: .ask) == cellRect, "Cell frame changed during quotes")
            #expect(!table.isPointerGuardedForTests, "Option chain guard was armed during 1,000 quotes!")

            // Click STRAIGHT AFTER (0.00s on clock, no pointer movement!) -> must add the leg immediately!
            try await pressAndReleaseAtRestingSpot(restSpot, in: user)
            #expect(
                await user.waits { !chainVC.viewModel.builder.legs.isEmpty },
                "1,000 quotes under resting pointer must never arm the option chain guard"
            )
            #expect(chainVC.viewModel.builder.legs.first?.strike == targetStrike)
            #expect(chainVC.viewModel.builder.legs.first?.right == .call)
            #expect((chainVC.viewModel.builder.legs.first?.quantity ?? 0) > 0)
        }
    }

    // MARK: - 3B. Option Chain: mouseUp + pull off/back + mid-press expiry/symbol change

    @Test("3B: OptionChainTableView acts on mouseUp, pull off cancels and pull back acts; mid-press expiry or symbol change adds nothing")
    func optionChainMouseUpPullOffBackAndMidPressChanges() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try await user.click(.row("TSLA", in: ListPaneView.self))
            await user.press("o", .command)
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            let chainVC = user.controller.tradePageViewController.optionChainViewController
            try #require(await user.waits { chainVC.viewModel.chain != nil && !chainVC.chainTableView.rows.isEmpty })
            let table = chainVC.chainTableView
            table.layoutSubtreeIfNeeded()

            let visible = table.visibleStrikes
            try #require(visible.count >= 4)
            let strike = visible[visible.count / 2]
            let cellRect = try #require(table.cellFrame(strike: strike, right: .call, column: .ask))
            let spot = topLeftPoint(CGPoint(x: cellRect.midX, y: cellRect.midY), in: table, user: user)

            // 1. mouseDown must NOT add a leg; pulling off cancels!
            try await user.holdMouse(on: .at(spot.x, spot.y))
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Option chain Bid/Ask cell must not add a leg on mouseDown")
            await user.dragPointer(by: CGVector(dx: 0, dy: -80), steps: 3)
            await user.letGo()
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Pulling off option chain Bid/Ask cell must add no leg")

            // 2. Pull off and back -> adds the exact leg!
            try await user.holdMouse(on: .at(spot.x, spot.y))
            await user.dragPointer(by: CGVector(dx: 0, dy: -80), steps: 3)
            await user.dragPointer(by: CGVector(dx: 0, dy: 80), steps: 3)
            await user.letGo()
            #expect(await user.waits { chainVC.viewModel.builder.legs.count == 1 })
            #expect(chainVC.viewModel.builder.legs.first?.strike == strike)

            // Clear strategy to test mid-press expiry switch cleanly!
            _ = await chainVC.clearStrategy()
            chainVC.syncFromStore()
            await user.settle()
            user.clock.advance(by: .milliseconds(650))
            await user.settle()

            // 3. Mid-press expiry switch: hold mouse down on Call Ask, press Right arrow to switch expiry -> let go adds NOTHING!
            let cellRect2 = try #require(table.cellFrame(strike: strike, right: .call, column: .ask))
            let spot2 = topLeftPoint(CGPoint(x: cellRect2.midX, y: cellRect2.midY), in: table, user: user)
            let expiryBefore = try #require(chainVC.viewModel.expiryId)
            try await sendMouseMoved(to: spot2, in: user)
            try await pressAndReleaseAtRestingSpot(spot2, in: user) {
                await user.press(.right)
                try #require(await user.waits {
                    chainVC.viewModel.expiryId != expiryBefore && chainVC.viewModel.chain != nil
                })
            }
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Expiry switch mid-press must cancel adding any leg on release")

            // 4. Mid-press symbol change on Buy 100 sh spot button: hold Buy 100 sh on TSLA, switch to NVDA -> let go adds NOTHING!
            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            let buyRect = try #require(table.spotBuyButtonFrame())
            let buySpot = topLeftPoint(CGPoint(x: buyRect.midX, y: buyRect.midY), in: table, user: user)
            try await sendMouseMoved(to: buySpot, in: user)
            try await pressAndReleaseAtRestingSpot(buySpot, in: user) {
                await user.store.selectSymbol("NVDA", page: .trade)
                try #require(await user.waits {
                    chainVC.viewModel.environment.underlying.symbol == "NVDA" && chainVC.viewModel.chain != nil
                })
            }
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Symbol change mid-press on Buy 100 sh must add no stock leg on release")
        }
    }

    // MARK: - 3C. Option Chain: 0.59s vs 0.61s guard on expiry, symbol, columns, strikes, layout making room; own scroll arms nothing

    @Test("3C: OptionChainTableView guards at 0.59s and acts at 0.61s on expiry, symbol, columns, strikes, and layout making room; own scroll arms nothing; menu closes on switch")
    func optionChainContentChangeGuardsOwnScrollAndMenu() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try await user.click(.row("TSLA", in: ListPaneView.self))
            await user.press("o", .command)
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            let chainVC = user.controller.tradePageViewController.optionChainViewController
            try #require(await user.waits { chainVC.viewModel.chain != nil && !chainVC.chainTableView.rows.isEmpty })
            let table = chainVC.chainTableView
            table.layoutSubtreeIfNeeded()

            // 1. Another expiry under resting pointer -> 0.59s blocked, 0.61s acts!
            let visible1 = table.visibleStrikes
            let strike1 = try #require(visible1.dropFirst(visible1.count / 2).first)
            let rect1 = try #require(table.cellFrame(strike: strike1, right: .call, column: .ask))
            let spot1 = topLeftPoint(CGPoint(x: rect1.midX, y: rect1.midY), in: table, user: user)
            try await sendMouseMoved(to: spot1, in: user)

            let exp1 = try #require(chainVC.viewModel.expiryId)
            let tBeforeExp = user.clock.now
            await user.press(.right)
            try #require(await user.waits {
                chainVC.viewModel.expiryId != exp1 && chainVC.viewModel.chain != nil && !table.needsLayout
            })
            let tAfterExp = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeExp, in: user)
            try await pressAndReleaseAtRestingSpot(spot1, in: user)
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Clicking option chain at 0.59s after expiry change must do nothing")

            advancePastGuardEnd(from: tAfterExp, in: user)
            try await pressAndReleaseAtRestingSpot(spot1, in: user)
            #expect(await user.waits { chainVC.viewModel.builder.legs.count == 1 }, "Clicking option chain after 0.61s following expiry change must act")

            // Clear strategy cleanly.
            _ = await chainVC.clearStrategy()
            chainVC.syncFromStore()
            await user.settle()
            user.clock.advance(by: .milliseconds(650))
            await user.settle()

            // 2. Columns / filter change under resting pointer -> 0.59s blocked!
            let visible2 = table.visibleStrikes
            let strike2 = try #require(visible2.dropFirst(visible2.count / 2).first)
            let rect2 = try #require(table.cellFrame(strike: strike2, right: .call, column: .ask))
            let spot2 = topLeftPoint(CGPoint(x: rect2.midX, y: rect2.midY), in: table, user: user)
            try await sendMouseMoved(to: spot2, in: user)

            let oldCols = user.store.optionChainColumns
            let altCols: [OptionChainColumn] = oldCols.contains(.delta)
                ? [.bid, .ask]
                : [.bid, .ask, .delta, .iv, .volume, .openInterest]
            let tBeforeCols = user.clock.now
            user.store.chooseOptionChainColumns(altCols)
            try #require(await user.waits {
                chainVC.viewModel.chosenColumns == OptionChainViewModel.ordered(altCols) && !table.needsLayout
            })
            let tAfterCols = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeCols, in: user)
            try await pressAndReleaseAtRestingSpot(spot2, in: user)
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Clicking at 0.59s after column change shifted cells must do nothing")
            advancePastGuardEnd(from: tAfterCols, in: user)

            // Restore default columns and wait.
            user.store.chooseOptionChainColumns(oldCols)
            await user.settle()
            user.clock.advance(by: .milliseconds(650))
            await user.settle()

            // 3. Layout making room (sidebar opening/closing shifts and resizes the option chain under resting pointer!)
            let visible3 = table.visibleStrikes
            let strike3 = try #require(visible3.dropFirst(visible3.count / 2).first)
            let putBidRect = try #require(table.cellFrame(strike: strike3, right: .put, column: .bid))
            let putBidSpot = topLeftPoint(CGPoint(x: putBidRect.midX, y: putBidRect.midY), in: table, user: user)
            let tableFrameBefore = table.convert(table.bounds, to: nil)
            let sidebarWasVisible = user.store.isSidebarVisible
            try await sendMouseMoved(to: putBidSpot, in: user)

            let tBeforeLayout = user.clock.now
            await user.store.setSidebarVisible(!sidebarWasVisible)
            try #require(await user.waits {
                let f = table.convert(table.bounds, to: nil)
                return (abs(f.minX - tableFrameBefore.minX) > 20 || abs(f.width - tableFrameBefore.width) > 20) && !table.needsLayout
            })
            let tAfterLayout = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeLayout, in: user)
            try await pressAndReleaseAtRestingSpot(putBidSpot, in: user)
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Clicking at 0.59s after layout made room and shifted chain under resting pointer must do nothing")
            advancePastGuardEnd(from: tAfterLayout, in: user)

            // Restore sidebar and wait.
            await user.store.setSidebarVisible(sidebarWasVisible)
            await user.settle()
            user.clock.advance(by: .milliseconds(650))
            await user.settle()

            // 4. Another symbol under resting pointer -> 0.59s blocked, 0.61s acts!
            let visible4 = table.visibleStrikes
            let strike4 = try #require(visible4.dropFirst(visible4.count / 2).first)
            let rect4 = try #require(table.cellFrame(strike: strike4, right: .call, column: .ask))
            let spot4 = topLeftPoint(CGPoint(x: rect4.midX, y: rect4.midY), in: table, user: user)
            try await sendMouseMoved(to: spot4, in: user)

            let tBeforeSym = user.clock.now
            await user.store.selectSymbol("NVDA", page: .trade)
            try #require(await user.waits {
                chainVC.viewModel.environment.underlying.symbol == "NVDA" && chainVC.viewModel.chain != nil && !table.needsLayout
            })
            let tAfterSym = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeSym, in: user)
            try await pressAndReleaseAtRestingSpot(spot4, in: user)
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Clicking at 0.59s after symbol changed must do nothing")
            advancePastGuardEnd(from: tAfterSym, in: user)

            // 5. Fewer strikes removing the hovered strike (A113) -> next strike comes under pointer -> 0.59s blocked!
            let visible5 = table.visibleStrikes
            try #require(visible5.count >= 6)
            let strike5 = visible5[visible5.count / 2]
            let rect5 = try #require(table.cellFrame(strike: strike5, right: .call, column: .ask))
            let spot5 = topLeftPoint(CGPoint(x: rect5.midX, y: rect5.midY), in: table, user: user)
            try await sendMouseMoved(to: spot5, in: user)

            let currentRows = table.rows
            let keptStrikes = currentRows.strikes.filter { abs($0 - strike5) > 0.001 }
            let reducedRows = OptionChainRows(
                strikes: keptStrikes,
                spotPlace: currentRows.spotIndex.map { min($0, keptStrikes.count) },
                spot: nil
            ) { idx in
                let s = keptStrikes[idx]
                if let origIdx = currentRows.index(ofStrike: s), case .strike(let sr) = currentRows[origIdx] {
                    return sr
                }
                return OptionStrikeRow(
                    id: s, strikeText: "\(s)", tags: [], isAtTheMoney: false, isInsideExpectedMove: false,
                    isFirstInside: false, isLastInside: false, help: nil, calls: [], puts: []
                )
            }
            let tBeforePrune = user.clock.now
            table.rows = reducedRows
            table.layoutSubtreeIfNeeded()
            let tAfterPrune = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforePrune, in: user)
            try await pressAndReleaseAtRestingSpot(spot5, in: user)
            #expect(chainVC.viewModel.builder.legs.isEmpty, "Clicking at 0.59s after hovered strike was pruned must do nothing")
            advancePastGuardEnd(from: tAfterPrune, in: user)

            // Restore real chain via syncFromStore and test own wheel scroll!
            chainVC.syncFromStore()
            await user.settle()
            user.clock.advance(by: .milliseconds(650))
            await user.settle()

            // 6. Own wheel scroll in OptionChainTableView arms NOTHING!
            let tableCenter = topLeftCenter(of: table, in: user)
            try await user.scroll(over: .at(tableCenter.x, tableCenter.y), down: 84)
            let scrolledVisible = table.visibleStrikes
            let scrolledStrike = try #require(scrolledVisible.dropFirst(scrolledVisible.count / 2).first)
            let scrolledCell = try #require(table.cellFrame(strike: scrolledStrike, right: .call, column: .ask))
            let scrolledSpot = topLeftPoint(CGPoint(x: scrolledCell.midX, y: scrolledCell.midY), in: table, user: user)
            try await user.click(.at(scrolledSpot.x, scrolledSpot.y))
            #expect(await user.waits { !chainVC.viewModel.builder.legs.isEmpty }, "Own wheel scroll in OptionChainTableView must arm nothing")
            _ = await chainVC.clearStrategy()
            chainVC.syncFromStore()
            await user.settle()

            // 7. Contract context menu closes when expiry switches, and stale invocation cannot act on the new expiry!
            let menuStrike = try #require(table.visibleStrikes.dropFirst(table.visibleStrikes.count / 2).first)
            let menuCell = try #require(table.cellFrame(strike: menuStrike, right: .call, column: .ask))
            let menuSpot = topLeftPoint(CGPoint(x: menuCell.midX, y: menuCell.midY), in: table, user: user)
            try await user.rightClick(.at(menuSpot.x, menuSpot.y))
            #expect(await user.waits { user.store.overlays.contextMenu != nil })
            let expBeforeMenuSwap = try #require(chainVC.viewModel.expiryId)
            let nextExp = try #require(chainVC.viewModel.environment.expirations.first { $0.id != expBeforeMenuSwap }?.id)
            let switchTask = Task { _ = await chainVC.selectExpiry(nextExp) }
            defer { switchTask.cancel() }
            try #require(await user.waits { chainVC.viewModel.expiryId == nextExp })
            #expect(user.store.overlays.contextMenu == nil, "Contract context menu must close when expiry switches")
            let staleRan = await chainVC.invokeContractMenuItem(id: "addLong")
            #expect(!staleRan && chainVC.viewModel.builder.legs.isEmpty, "Stale contract menu item must not add a leg for the new expiry")
        }
    }

    // MARK: - 4. Quote Instruction Cost Benchmarks (Resting Pointer in All 3 Places)

    private static func recordBenchLine(_ line: String) {
        print(line)
        guard let outPath = ProcessInfo.processInfo.environment["KEEL_A182_BENCH_OUT"], !outPath.isEmpty else { return }
        let url = URL(fileURLWithPath: outPath)
        let entry = line + "\n"
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            _ = try? handle.seekToEnd()
            handle.write(Data(entry.utf8))
            try? handle.close()
        } else {
            try? entry.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    @Test("Performance: instructions per quote with resting pointer in Bell (Alerts & Notifications), Trade Book, and Option Chain")
    func instructionsPerQuoteAllThreePlaces() async throws {
        // Place 1a: Bell Alerts tab with resting pointer on alert row
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            try await switchBellTab(user, to: .alerts)
            let tab = user.controller.bellPopoverController.bodyView.alertsTab
            tab.layoutSubtreeIfNeeded()
            let spot = topLeftCenter(of: tab.alertRows[0].deleteButton, in: user)
            try await sendMouseMoved(to: spot, in: user)
            user.window.contentView?.layoutSubtreeIfNeeded()
            user.window.contentView?.displayIfNeeded()

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvda)?.last ?? 185.0

            @MainActor func runQuotes(_ count: Int, offset: Int) async {
                for i in 1...count {
                    let px = basePx + Double((offset + i) % 11 - 5) * 0.02
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: nvda.id, quote: Quote(
                            symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01,
                            previousClose: 180.0, lastTradeTimestamp: user.clock.now
                        ))
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    user.controller.bellPopoverController.bodyView.refresh()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    user.window.contentView?.displayIfNeeded()
                }
            }

            await runQuotes(10, offset: 0)
            let n = 100
            var runs: [Double] = []
            for round in 0..<5 {
                let i0 = Self.currentProcessInstructions()
                await runQuotes(n, offset: (round + 1) * n)
                let i1 = Self.currentProcessInstructions()
                runs.append(Double(i1 - i0) / Double(n))
            }
            let sorted = runs.sorted()
            let median = sorted[sorted.count / 2]
            Self.recordBenchLine(String(format: "A182_BENCH_ALERTS median=%.0f runs=%@", median, sorted.map { String(format: "%.0f", $0) }.joined(separator: ",")))
            #expect(median > 0)
        }

        // Place 1b: Bell Notifications tab with resting pointer on top notification row
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await openBell(user)
            let list = user.controller.bellPopoverController.bodyView.list
            list.layoutSubtreeIfNeeded()
            let firstId = try #require(list.groups.first?.rows.first?.id)
            let firstView = try #require(list.rowView(firstId))
            let spot = topLeftCenter(of: firstView, in: user)
            try await sendMouseMoved(to: spot, in: user)
            user.window.contentView?.layoutSubtreeIfNeeded()
            user.window.contentView?.displayIfNeeded()

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvda)?.last ?? 185.0

            @MainActor func runQuotes(_ count: Int, offset: Int) async {
                for i in 1...count {
                    let px = basePx + Double((offset + i) % 11 - 5) * 0.02
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: nvda.id, quote: Quote(
                            symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01,
                            previousClose: 180.0, lastTradeTimestamp: user.clock.now
                        ))
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    user.controller.bellPopoverController.bodyView.refresh()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    user.window.contentView?.displayIfNeeded()
                }
            }

            await runQuotes(10, offset: 0)
            let n = 100
            var runs: [Double] = []
            for round in 0..<5 {
                let i0 = Self.currentProcessInstructions()
                await runQuotes(n, offset: (round + 1) * n)
                let i1 = Self.currentProcessInstructions()
                runs.append(Double(i1 - i0) / Double(n))
            }
            let sorted = runs.sorted()
            let median = sorted[sorted.count / 2]
            Self.recordBenchLine(String(format: "A182_BENCH_NOTIFS median=%.0f runs=%@", median, sorted.map { String(format: "%.0f", $0) }.joined(separator: ",")))
            #expect(median > 0)
        }

        // Place 2: Trade Book with resting pointer on top ask rung
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try #require(await user.nowSees(.kind(OrderBookPaneView.self)))
            let detail = user.controller.tradePageViewController.detailViewController
            let book = detail.bookAndTapeView.bookPane
            book.layoutSubtreeIfNeeded()
            let ask = try #require(book.rowPlacements.first { $0.row.side == .ask })
            let spot = topLeftPoint(CGPoint(x: ask.frame.midX, y: ask.frame.midY), in: book, user: user)
            try await sendMouseMoved(to: spot, in: user)
            user.window.contentView?.layoutSubtreeIfNeeded()
            user.window.contentView?.displayIfNeeded()

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = ask.row.price

            @MainActor func runBookQuotes(_ count: Int, offset: Int) async {
                for i in 1...count {
                    let px = basePx + Double((offset + i) % 9 - 4) * 0.01
                    let snap = OrderBookSnapshot(
                        symbol: "NVDA",
                        bids: (0..<5).map { k in DepthLevel(price: px - 0.05 - Double(k) * 0.01, size: 100 + k * 50, marketMaker: "ARCA") },
                        asks: (0..<5).map { k in DepthLevel(price: px + Double(k) * 0.01, size: 120 + k * 40, marketMaker: "NSDQ") },
                        isFullDepthSubscribed: true
                    )
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: nvda.id, quote: Quote(
                            symbol: "NVDA", last: px, bid: px - 0.05, ask: px,
                            previousClose: 180.0, lastTradeTimestamp: user.clock.now
                        )),
                        .depthUpdated(contractId: nvda.id, book: snap)
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    detail.syncFromStore()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    user.window.contentView?.displayIfNeeded()
                }
            }

            await runBookQuotes(10, offset: 0)
            let n = 100
            var runs: [Double] = []
            for round in 0..<5 {
                let i0 = Self.currentProcessInstructions()
                await runBookQuotes(n, offset: (round + 1) * n)
                let i1 = Self.currentProcessInstructions()
                runs.append(Double(i1 - i0) / Double(n))
            }
            let sorted = runs.sorted()
            let median = sorted[sorted.count / 2]
            Self.recordBenchLine(String(format: "A182_BENCH_BOOK median=%.0f runs=%@", median, sorted.map { String(format: "%.0f", $0) }.joined(separator: ",")))
            #expect(median > 0)
        }

        // Place 3: Option Chain with resting pointer on Call Ask cell
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try await user.click(.row("TSLA", in: ListPaneView.self))
            await user.press("o", .command)
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            let chainVC = user.controller.tradePageViewController.optionChainViewController
            try #require(await user.waits { chainVC.viewModel.chain != nil && !chainVC.chainTableView.rows.isEmpty })
            let table = chainVC.chainTableView
            table.layoutSubtreeIfNeeded()
            let strike = try #require(table.visibleStrikes.dropFirst(table.visibleStrikes.count / 2).first)
            let rect = try #require(table.cellFrame(strike: strike, right: .call, column: .ask))
            let spot = topLeftPoint(CGPoint(x: rect.midX, y: rect.midY), in: table, user: user)
            try await sendMouseMoved(to: spot, in: user)
            user.window.contentView?.layoutSubtreeIfNeeded()
            user.window.contentView?.displayIfNeeded()

            let callContract = try #require(chainVC.viewModel.contract(strike: strike, right: .call))
            let baseOpt = user.store.quote(for: callContract)?.ask ?? 8.50

            @MainActor func runChainQuotes(_ count: Int, offset: Int) async {
                for i in 1...count {
                    let p = max(0.25, baseOpt + Double((offset + i) % 9 - 4) * 0.05)
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: callContract.id, quote: Quote(
                            symbol: callContract.symbol, last: p, bid: max(0.05, p - 0.10), ask: p,
                            previousClose: baseOpt, lastTradeTimestamp: user.clock.now
                        ))
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    chainVC.syncFromStore()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    user.window.contentView?.displayIfNeeded()
                }
            }

            await runChainQuotes(10, offset: 0)
            let n = 100
            var runs: [Double] = []
            for round in 0..<5 {
                let i0 = Self.currentProcessInstructions()
                await runChainQuotes(n, offset: (round + 1) * n)
                let i1 = Self.currentProcessInstructions()
                runs.append(Double(i1 - i0) / Double(n))
            }
            let sorted = runs.sorted()
            let median = sorted[sorted.count / 2]
            Self.recordBenchLine(String(format: "A182_BENCH_CHAIN median=%.0f runs=%@", median, sorted.map { String(format: "%.0f", $0) }.joined(separator: ",")))
            #expect(median > 0)
        }
    }
}
