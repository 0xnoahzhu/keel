import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// The preview: where it lies, what it covers and what it is about (`PLAN.md` `A40`).
@Suite("Using the app: the preview")
@MainActor
struct UsingThePreviewTests {
    /// Space on a row, then the title bar of the panel dragged off its place.
    private func floatsPreview(of row: Spot, _ user: AppUser) async throws -> PeekContainerController {
        try await user.click(row)
        await user.press(.space)
        #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
        try await user.drag(.at(1130, 85), by: CGVector(dx: -380, dy: 160))
        #expect(user.store.overlays.isPeekFloating)
        return user.controller.peekContainerController
    }

    @Test("N29: the lock covers a preview that was dragged off its place, whatever happens while Keel is locked")
    func lockCoversTheFloatingPreview() async throws {
        try await AppUser.opensKeel { user in
            let peek = try await floatsPreview(of: .row("NVDA", in: PortfolioTableView.self), user)
            #expect(peek.isWindowOfItsOwn)

            // As in life: the card is in the panel when the lock comes. Behind another window the main one may not lay itself out.
            let host = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled], backing: .buffered, defer: true)
            let panel = peek.ensureFloatingPanel()
            panel.contentView?.addSubview(peek.cardView)
            host.addChildWindow(panel, ordered: .above)
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(!peek.isWindowOfItsOwn)
            #expect(panel.parent == nil && !panel.isVisible)
            #expect(peek.cardView.window === user.window)
            #expect(!user.sees(.kind(PeekCommandBarView.self)))

            // Nothing brings it back while the lock is there.
            await user.marketMovesOnce()
            user.store.openPeek()
            user.store.floatPeek(to: PeekPanelPoint(x: 300, y: 200))
            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
            await user.settle()
            #expect(!peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === user.window)
            #expect(!user.sees(.kind(PeekCommandBarView.self)))

            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
        }
    }

    @Test("A47: a click in the preview that was dragged off its place counts as using Keel")
    func floatingPreviewIsActivity() async throws {
        try await AppUser.opensKeel { user in
            let peek = try await floatsPreview(of: .row("NVDA", in: PortfolioTableView.self), user)
            let lock = user.controller.lockScreenCoverView
            let count = lock.recordedActivityCount
            let panel = peek.ensureFloatingPanel()
            let press = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: CGPoint(x: 2, y: 2), modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(press)
            #expect(lock.recordedActivityCount > count)
        }
    }

    @Test("A47: on an empty page of Notifications there is nothing to preview, and Quick Look is dimmed")
    func nothingToPreview() async throws {
        try await AppUser.opensKeel { user in
            await user.press("n", [.command, .shift])
            #expect(await user.waits { user.store.isPreviewPossible })
            // A day without any.
            #expect((1...20).contains { user.store.enterReplay(dayOffset: -$0, relativeMinuteET: 700) && user.store.listedNotificationEntries.isEmpty })
            await user.settle()
            #expect(!user.store.isPreviewPossible)
            await user.press(.space)
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
        }
    }

    @Test("N30: an order window lies over the preview that was dragged off its place, and keeps its side")
    func orderWindowOverTheFloatingPreview() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            let peek = try await floatsPreview(of: .at(420, 250), user)
            let place = peek.view.frame
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            await user.settle()
            #expect(user.draft?.side == .buy)
            #expect(!peek.isWindowOfItsOwn)
            #expect(peek.cardView.window === user.window)
            #expect(peek.view.frame == place)
            #expect(!user.sees(.named("Sell…", in: PeekCommandBarView.self)))
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })
            await user.settle()
            #expect(peek.isWindowOfItsOwn && peek.view.frame == place)

            // A question, a popover and a menu lie over it too.
            await user.press("k", .command)
            await user.settle()
            #expect(!peek.isWindowOfItsOwn)
            await user.press(.escape)
            await user.settle()
            #expect(peek.isWindowOfItsOwn)
        }
    }

    @Test("N31: Add to Strategy puts the contract into the strategy beside the chain, once")
    func addToStrategy() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            try await user.click(.row("TSLA"))
            await user.press("o", .command)
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            let chain = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { chain.viewModel.chain != nil })
            await user.press(.down)
            await user.press(.space)
            #expect(await user.nowSees(.named("Add to Strategy", in: PeekCommandBarView.self)))
            let contract = try #require(user.store.optionPreview)
            try await user.click(.named("Add to Strategy", in: PeekCommandBarView.self))
            #expect(await user.waits { !chain.viewModel.builder.legs.isEmpty })
            await user.marketMovesOnce()
            let legs = chain.viewModel.builder.legs
            #expect(legs.count == 1)
            #expect(legs.first?.strike == contract.option?.strike && legs.first?.right == contract.option?.right)
            #expect(legs.first?.quantity == 1)
            #expect(!user.store.overlays.isPeekOpen)
        }
    }

    @Test("N32: while the connection is lost the preview says Frozen beside its price")
    func frozenPreview() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.named("Regular", in: PeekHeaderAndTabsView.self)))
            await user.store.simulationControl?.setConnectionUp(false)
            #expect(await user.nowSees(.named("Frozen", in: PeekHeaderAndTabsView.self)))
            #expect(!user.sees(.named("Regular ·", in: PeekHeaderAndTabsView.self)))
            await user.store.simulationControl?.setConnectionUp(true)
            #expect(await user.nowMisses(.named("Frozen", in: PeekHeaderAndTabsView.self)))
        }
    }

    @Test("N33: a chart window and the preview off its place have the appearance that was chosen")
    func appearanceOfTheOtherWindows() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.chooses("File", "Open Chart in New Window")
            let charts = user.controller.chartsPageViewController
            #expect(await user.waits { !charts.popOutWindows.isEmpty })
            let window = try #require(charts.popOutWindows.values.first?.window)
            let peek = try await floatsPreview(of: .at(420, 250), user)
            for (name, appearance) in [("Light", NSAppearance.Name.aqua), ("Dark", .darkAqua)] {
                try await user.chooses("View", "Appearance", name)
                await user.settle()
                #expect(window.appearance?.name == appearance)
                #expect(peek.ensureFloatingPanel().appearance?.name == appearance)
            }
        }
    }

    @Test("N34: an index of the market strip does not stay in the preview on Notifications, and Down goes on")
    func indexThenNotifications() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.at(560, 66))
            await user.press("n", [.shift, .command])
            await user.press(.space)
            await user.settle()
            #expect(user.controller.peekContainerController.viewModel.kind == .notification)
            await user.press(.down)
            await user.settle()
            #expect(user.store.previewSelection != nil && user.controller.peekContainerController.viewModel.kind == .notification)
            #expect(user.store.selection == user.store.shownNotificationEntry.map { .notification(id: $0.id) })
        }
    }

    @Test("N35: a day tile of Filled does not stay in the preview on Notifications")
    func dayTileThenNotifications() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Filled 3")
            try await user.click("Show as a gallery of tiles")
            try await user.click(.at(340, 298))
            await user.press(.space)
            await user.press(.escape)
            await user.press("n", [.shift, .command])
            try await user.click(.at(300, 230))
            await user.press(.space)
            await user.settle()
            #expect(user.controller.peekContainerController.viewModel.kind == .notification)
        }
    }

    @Test("N36: after a change of tab Space previews a row of the tab in front, and the row is marked; an open preview keeps its symbol across a change of tab")
    func anotherTab() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.click("Filled 3")
            await user.press(.space)
            await user.settle()
            #expect(user.controller.peekContainerController.viewModel.kind == .fill)
            #expect(user.store.selection.map(user.store.currentPortfolioRowsForPeek().contains) == true)
            // With the preview open a change of tab keeps it open on the same symbol, and no row is chosen (A225).
            let shown = user.controller.peekContainerController.viewModel.target.primarySymbol
            try await user.click("Cancelled 2")
            await user.settle()
            #expect(user.store.overlays.isPeekOpen)
            #expect(user.store.selection?.isRowSelection != true, "\(String(describing: user.store.selection))")
            #expect(user.controller.peekContainerController.viewModel.target.primarySymbol == shown)
        }
    }

    @Test("N39: the first Down on Notifications goes from the notification that is shown to the next one")
    func firstDownOnNotifications() async throws {
        try await AppUser.opensKeel { user in
            await user.press("n", [.shift, .command])
            await user.press(.space)
            await user.settle()
            let list = user.store.listedNotificationEntries.map(\.id)
            #expect(user.store.shownNotificationEntry?.id == list.first)
            await user.press(.down)
            await user.settle()
            #expect(user.store.shownNotificationEntry?.id == list.dropFirst().first)
            #expect(user.store.previewSelection == list.dropFirst().first.map { .notification(id: $0) })
        }
    }

    @Test("N40: the bar of Orders shows Frozen since … whole, or Frozen, beside its controls", arguments: [1440.0, 960.0])
    func frozenTextInTheBar(width: Double) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900) { user in
            try await user.click("Orders 4")
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            user.store.setPortfolioOrderSymbolFilter("NVDA")
            await user.store.simulationControl?.setConnectionUp(false)
            await user.press(.space)
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView
            let mark = try #require(table.frozenMark)
            #expect(mark.text.hasPrefix("Frozen"))
            #expect(mark.frame.width >= KeelTypography.measureSingleLine(mark.text, font: KeelTypography.font(.callout)).width)
            #expect(table.bounds.contains(mark.frame))
            let controls = table.subviews.filter { !$0.isHidden && $0.frame.height > 0 && $0.frame.height < 36 && $0.frame.minY < 70 }
            #expect(controls.count > 2)
            for control in controls {
                #expect(!control.frame.intersects(mark.frame), "\(type(of: control)) \(control.frame) \(mark)")
            }
        }
    }
}
