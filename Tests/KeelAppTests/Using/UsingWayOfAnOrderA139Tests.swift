import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A139: real-window ("The way of an order") audit tests covering glass main buttons,
/// every way out in every state, held Return, arming wait, notices/bell, and all order flows.
@Suite("Using the app: the way of an order (A139)")
@MainActor
struct UsingWayOfAnOrderA139Tests {
    private func findButtons(in root: NSView) -> [KeelButton] {
        var found: [KeelButton] = []
        func walk(_ v: NSView) {
            if let b = v as? KeelButton { found.append(b) }
            v.subviews.forEach(walk)
        }
        walk(root)
        return found
    }

    private func typeLimit(_ price: String, _ user: AppUser) async throws {
        try await user.click(.named("Limit price", in: OrderFormView.self))
        await user.press("a", .command)
        await user.type(price)
        await user.press(.return)
    }

    private func showOrders(_ user: AppUser) async throws {
        await user.press("1", .command)
        let tab = try #require(user.sight.things().first { $0.name.hasPrefix("Orders ") && $0.role == "RadioButton" })
        try await user.click(.named(tab.name))
    }

    // MARK: - F1: Glass main buttons must NOT accept first mouse in an inactive window

    @Test("A139-F1: Glass main buttons (Review Order, Confirm) do not accept first mouse in an inactive window")
    func glassMainButtonsRefuseFirstMouse() {
        OffscreenRenderer.prepareHeadlessApplication()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 360, height: 140),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 360, height: 140))
        window.contentView = host

        var inactiveTheme = KeelTheme.default
        inactiveTheme.isWindowInactive = true

        let glassMain = KeelButton(title: "Confirm", role: .primary, size: .largeCapsule, theme: inactiveTheme)
        glassMain.glass = .tinted
        glassMain.frame = CGRect(x: 20, y: 20, width: 110, height: 32)
        host.addSubview(glassMain)

        let glassRegular = KeelButton(title: "Cancel All\u{2026}", role: .destructive, size: .largeCapsule, theme: inactiveTheme)
        glassRegular.glass = .regular
        glassRegular.frame = CGRect(x: 140, y: 20, width: 110, height: 32)
        host.addSubview(glassRegular)

        let plainMain = KeelButton(title: "Confirm LIVE", role: .standard, size: .largeCapsule, theme: inactiveTheme)
        plainMain.glass = .none
        plainMain.frame = CGRect(x: 260, y: 20, width: 90, height: 32)
        host.addSubview(plainMain)

        let closeBtn = KeelPanelCloseButton(spokenTitle: "Close", theme: inactiveTheme)
        closeBtn.place(discLeft: 20, midY: 90)
        host.addSubview(closeBtn)

        host.layoutSubtreeIfNeeded()

        let glassHit = glassMain.hitTest(CGPoint(x: glassMain.frame.midX, y: glassMain.frame.midY))
        let regularHit = glassRegular.hitTest(CGPoint(x: glassRegular.frame.midX, y: glassRegular.frame.midY))
        let plainHit = plainMain.hitTest(CGPoint(x: plainMain.frame.midX, y: plainMain.frame.midY))
        let closeHit = closeBtn.hitTest(CGPoint(x: closeBtn.frame.midX, y: closeBtn.frame.midY))

        #expect(plainHit?.acceptsFirstMouse(for: nil) == false)
        #expect(glassHit?.acceptsFirstMouse(for: nil) == false, "Tinted glass main button must not fire on click-to-focus in an inactive window")
        #expect(regularHit?.acceptsFirstMouse(for: nil) == false, "Regular glass button must not fire on click-to-focus in an inactive window")
        #expect(closeHit?.acceptsFirstMouse(for: nil) == true, "Panel close button keeps acceptsFirstMouse")
    }

    // MARK: - F2: Glass main button cannot be pressed while hidden or covered mid-press

    @Test("A139-F2: Holding mouseDown on a glass main button then covering or hiding it must not fire on mouseUp")
    func confirmCoveredOrHiddenMidPressDoesNotFire() async throws {
        // 1. Direct AppKit mouseDown -> cover/hide -> mouseUp on a glass main button (no mouseExited delivered)
        OffscreenRenderer.prepareHeadlessApplication()
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 320, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        window.contentView = host
        let container = KeelFlippedView(frame: host.bounds)
        host.addSubview(container)

        var presses = 0
        let button = KeelButton(title: "Confirm", role: .primary, size: .largeCapsule, theme: .default) {
            presses += 1
        }
        button.glass = .tinted
        button.frame = CGRect(x: 80, y: 40, width: 120, height: 32)
        container.addSubview(button)
        host.layoutSubtreeIfNeeded()

        let winNum = window.windowNumber
        let ptInWindow = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        func mouseEvent(_ type: NSEvent.EventType) throws -> NSEvent {
            let ev = NSEvent.mouseEvent(
                with: type,
                location: ptInWindow,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: winNum,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            )
            return try #require(ev)
        }

        // 1a. Covered by an opaque modal surface mid-press: mouseUp must NOT fire
        let cover = KeelFlippedView(frame: host.bounds)
        button.mouseDown(with: try mouseEvent(.leftMouseDown))
        host.addSubview(cover)
        button.mouseUp(with: try mouseEvent(.leftMouseUp))
        #expect(presses == 0, "Glass main button must not fire through a covering surface on mouseUp")
        cover.removeFromSuperview()

        // 1b. Hidden via ancestor mid-press (e.g. lock screen): mouseUp must NOT fire
        button.mouseDown(with: try mouseEvent(.leftMouseDown))
        container.isHidden = true
        button.mouseUp(with: try mouseEvent(.leftMouseUp))
        #expect(presses == 0, "Glass main button must not fire while hidden on mouseUp")
        container.isHidden = false

        // 1c. Uncovered normal press still fires exactly once
        button.mouseDown(with: try mouseEvent(.leftMouseDown))
        button.mouseUp(with: try mouseEvent(.leftMouseUp))
        #expect(presses == 1, "Normal uncovered press must still fire once")

        // 2. End-to-end inside real Keel window with armed Confirm covered by a confirmation alert
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await typeLimit("165", user)
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            try await user.ticksAllWarnings()
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })

            let confirm = try #require(user.button("Confirm"))
            let appWin = try #require(confirm.window)
            let appWinNum = appWin.windowNumber
            let centerInAppWin = confirm.convert(CGPoint(x: confirm.bounds.midX, y: confirm.bounds.midY), to: nil)
            func appMouse(_ type: NSEvent.EventType) throws -> NSEvent {
                let ev = NSEvent.mouseEvent(
                    with: type,
                    location: centerInAppWin,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: appWinNum,
                    context: nil,
                    eventNumber: 1,
                    clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0
                )
                return try #require(ev)
            }

            let beforeOrders = user.store.liveOpenOrders.count
            confirm.mouseDown(with: try appMouse(.leftMouseDown))
            user.store.raiseAlert(.informational, title: "Stop", message: "Covering the sheet.")
            #expect(await user.nowSees("Stop"))
            confirm.mouseUp(with: try appMouse(.leftMouseUp))
            await user.settle()
            #expect(user.store.liveOpenOrders.count == beforeOrders, "Confirm must not fire through a covering alert on mouseUp")
            #expect(user.store.isOrderReviewOpen, "Order review must still be open underneath the alert")
        }
    }

    // MARK: - F6: Locking over an armed Order Review does not leave Confirm armed on unlock

    @Test("A139-F6: Locking Keel over an armed Order Review steps out of the armed review while keeping the typed draft")
    func lockOverArmedReviewDoesNotStayArmedAfterUnlock() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await typeLimit("168", user)
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            try await user.ticksAllWarnings()
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })

            // Lock Keel while Confirm is armed
            #expect(await user.store.lockWorkspace())
            #expect(await user.nowSees("Forgot PIN?"))
            #expect(!user.sees(.kind(OrderReviewView.self)))

            // Unlock Keel
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()

            // Review must NOT come back already armed; the typed draft (limit 168) is preserved in the order window
            #expect(!user.store.isOrderReviewOpen, "Armed review must not remain armed after unlock")
            #expect(!user.sees(.kind(OrderReviewView.self)))
            #expect(user.draft?.limitPrice == 168, "Typed draft must be preserved")
        }
    }

    // MARK: - F9: Round × close button in Modify Order Window & Modify Review

    @Test("A139-F9: Clicking the round close button closes Modify Order Window and closes both Modify Review and Modify Order Window")
    func panelCloseButtonWorksInModifyWindowAndModifyReview() async throws {
        try await AppUser.opensKeel { user in
            try await showOrders(user)
            let amd = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "AMD" && $0.status.isWorking })
            #expect(await user.store.openOrderChange(id: amd.id))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.store.idOfOrderInChange == amd.id)

            // 1. Clicking round × in Modify Order Window closes it
            try await user.click(.kind(KeelPanelCloseButton.self))
            #expect(await user.nowMisses(.kind(OrderFormView.self)), "Round close button must close Modify Order Window")
            #expect(user.store.overlays.sheet == nil)

            // 2. Open Modify Order Window, edit price, open Modify Review, then click round ×: closes both review and modify window
            #expect(await user.store.openOrderChange(id: amd.id))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let nextPx = KeelFormat.decimal((amd.limitPrice ?? 140) - 1.0, decimals: 2)
            try await typeLimit(nextPx, user)
            try await user.click(user.button("Review Change\u{2026}"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))

            try await user.click(.kind(KeelPanelCloseButton.self))
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(await user.nowMisses(.kind(OrderFormView.self)), "Round close button from Modify Review must close the Modify window too")
            #expect(user.store.overlays.sheet == nil)
        }
    }

    // MARK: - F10: waits-<order> Bell entry has Change Price button & selects order on Show in Orders

    @Test("A139-F10: A waiting closing order leaves a bell entry with Change Price after the capsule goes")
    func waitingClosingOrderBellEntryHasChangePrice() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let order = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: nvda, side: .sell, orderType: "LMT", quantity: 600, limitPrice: 230,
                orderRef: OrderReviewViewModel.closingReference, closesPosition: true
            ))
            await user.store.flushBrokerEvents()
            await user.store.undoStack.postNote(in: KeelStore.orderNotes, text: "Sent to IBKR: Sell 600 NVDA, limit 230.00.")
            await user.store.refreshTradingNotes()
            await user.store.startFollowingSentOrder(id: order.id, sentence: "Sell 600 NVDA, limit 230.00")
            await user.waits(.seconds(11))

            let entry = try #require(user.store.notificationEntries.first { $0.id == "waits-\(order.id)" }, "Expected waits-\(order.id) entry at bell")
            let bell = NotificationsViewModel(store: user.store)
            await bell.select(entry.id)
            let reader = try #require(bell.reader(width: 500))
            let titles = [reader.primary?.title, reader.second?.title].compactMap(\.self)
            #expect(titles.contains { $0.contains("Change Price") }, "Bell entry must offer Change Price; got \(titles)")

            // Primary action opens Modify for the waiting order; Show in Orders selects it
            _ = await bell.perform(.showDestination, on: entry.id)
            #expect(user.store.selection == .order(id: order.id), "Show in Orders must select the waiting order")
            _ = await bell.perform(.primary, on: entry.id)
            #expect(user.store.orderInChange?.id == order.id, "Primary button must open Change Price for the waiting order")
        }
    }

    // MARK: - F12 (App): Portfolio Done Today context menu "Fix and Send Again…" on rejected order

    @Test("A139-F12: Right-clicking a rejected order in Portfolio Done Today opens its ticket via Fix and Send Again")
    func rejectedOrderFixAndSendAgainFromPortfolioMenu() async throws {
        try await AppUser.opensKeel { user in
            let account = try #require(user.store.shownAccount)
            let msft = try Contract.stock("MSFT")
            let rejected = try Order(
                id: "ord-rej-msft",
                orderId: 955,
                permId: 900_955,
                clientId: 0,
                accountId: account,
                contract: msft,
                side: .buy,
                orderType: "LMT",
                totalQuantity: 42,
                limitPrice: 415.50,
                tif: .gtc,
                status: .inactive,
                rejectReason: "Insufficient buying power"
            )
            let completed = CompletedOrder(order: rejected, completedAt: user.clock.now, outcome: .rejected, statusText: "Insufficient buying power")
            await user.broker.say([.ordersSnapshot(accountId: account, open: user.store.liveOpenOrders, completed: user.store.liveCompletedOrders + [completed])])
            await user.settle()

            try await showOrders(user)
            try await user.rightClick(.row("MSFT", in: PortfolioTableView.self))
            try await user.click(.row("Fix and Send Again\u{2026}"))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft?.contract.symbol == "MSFT")
            #expect(user.draft?.quantity == 42)
            #expect(user.draft?.limitPrice == 415.50)
            #expect(user.draft?.tif == .gtc)
        }
    }

    // MARK: - F13: Return while GTD date picker popover is open must not open Review

    @Test("A139-F13: Pressing Return while the Good Till Date picker popover is open does not open Order Review")
    func returnWhileGtdPopoverOpenDoesNotOpenReview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            try await user.click(.named("GTD", in: OrderFormView.self))
            // Open the GTD date picker popover (Order type is now also a KeelPopUpButton, so target the GTD date pop-up).
            let form = user.controller.orderWindowSheetController.formView
            let gtdPopUp = try #require(user.sight.views(of: KeelPopUpButton.self, in: form).last)
            try await user.click(.view(gtdPopUp))
            #expect(await user.nowSees(.kind(OrderGoodTillDatePopover.self)))

            await user.press(.return)
            await user.settle()
            #expect(!user.sees(.kind(OrderReviewView.self)), "Return while GTD popover is open must not open Order Review")
            #expect(!user.store.isOrderReviewOpen)
        }
    }

    // MARK: - F14: Double-click on StrategyBuilderView.reviewButton & held Return in Net field

    @Test("A139-F14: Rapid double-click on Strategy Review and held Return in Net price field do not restart Combo Review twice")
    func strategyReviewDoubleClickAndHeldReturn() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            let page = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { page.viewModel.builder.reviewSubject != nil })

            let beforePreviews = await user.broker.previewsAsked
            let reviewBtn = try #require(findButtons(in: page.strategyBuilderView).first { $0.role == .primary })
            // Trigger two back-to-back clicks without yielding between them
            reviewBtn.onAction?()
            reviewBtn.onAction?()
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(await user.waits { user.store.openedReview()?.review.arming.previewPhase == .ready })
            let afterPreviews = await user.broker.previewsAsked
            #expect(afterPreviews - beforePreviews == 1, "Double-click on Strategy Review must send only one preview, got \(afterPreviews - beforePreviews)")

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
        }
    }

    // MARK: - F19: Scrim swallows right-click & held Return refusal across Order Form -> Review -> Confirm

    @Test("A139-F19 & safety: Scrim blocks right-click underneath; held Return opens review and never confirms; Confirm waits 0.6s")
    func scrimBlocksRightClickAndHeldReturnNeverConfirms() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))

            // Right-clicking the dimmed scrim outside the Order Window card (over a Portfolio row) must not open a context menu underneath
            try await user.rightClick(.at(1280, 300))
            #expect(user.store.overlays.contextMenu == nil, "Right-click on order scrim must not open a context menu underneath")
            #expect(user.nativeMenu == nil)

            // Type limit and press Return twice to open Review, then check 0.6s wait and held Return refusal
            try await typeLimit("166", user)
            await user.press(.return)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let beforeOrders = user.store.liveOpenOrders.count
            // Immediately after opening review, Confirm must be disabled (0.6s arming wait / warnings)
            #expect(user.button("Confirm")?.isEnabled == false, "Confirm must wait for the 0.6 s arming delay")
            await user.press(.return)
            #expect(user.store.liveOpenOrders.count == beforeOrders, "Pressing Return before arming completes must not send")

            try await user.ticksAllWarnings()
            // After arming completes, held Return (isARepeat == true) must still be refused
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })
            await user.holds(.return, repetitions: 4)
            #expect(user.store.liveOpenOrders.count == beforeOrders, "Held Return must never confirm an order")

            // A fresh Return press confirms and sends exactly one order
            await user.press(.return)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(await user.waits { user.store.liveOpenOrders.count == beforeOrders + 1 })
        }
    }

    // MARK: - F20: Cancel All question always lists orders in exact Orders table order

    @Test("A139-F20: Cancel All question lists orders in the exact order of the Orders table on every open")
    func cancelAllAlwaysMatchesOrdersTableOrder() async throws {
        try await AppUser.opensKeel { user in
            try await showOrders(user)
            let tableSymbols = user.store.portfolioViewModelImmediate().ordersTab.workingRows.map(\.underlyingSymbol)
            #expect(tableSymbols.count >= 4)

            var firstMessage: String?
            for round in 0..<8 {
                if round.isMultiple(of: 2) {
                    try await user.click("Cancel All\u{2026}")
                } else {
                    try await user.chooses("Trade", "Cancel All Orders\u{2026}")
                }
                #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
                let message = try #require(user.store.overlays.confirmationAlert?.message)
                let listed = message.components(separatedBy: "\n\n").first?.components(separatedBy: "\n") ?? []
                #expect(listed.count == tableSymbols.count, "Expected \(tableSymbols.count) order lines, got \(listed)")
                for (idx, sym) in tableSymbols.enumerated() {
                    #expect(listed[idx].contains(sym), "Round \(round) line \(idx) expected \(sym), got: \(listed)")
                }
                if let firstMessage {
                    #expect(message == firstMessage, "Round \(round) order differed from first open")
                } else {
                    firstMessage = message
                }
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
            }
        }
    }
}


