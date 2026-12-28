import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A click leaves no blue ring; the keyboard draws one where it goes (`PLAN.md` A208). The frame in the option chain is no ring: it says
/// which contract B and S take, and stays.
@Suite("Using the app: the ring of the keyboard after a click", .serialized)
@MainActor
struct UsingFocusRingsA208Tests {
    /// What a place looks like while the pointer is elsewhere.
    private func look(_ user: AppUser, at view: NSView, away: Spot) async throws -> Data {
        try await user.hover(over: away)
        await user.settle()
        return try user.picture(of: user.place(of: view).insetBy(dx: -6, dy: -6).intersection(CGRect(origin: .zero, size: user.window.frame.size)))
    }

    private func tabs(_ user: AppUser, to view: NSView) async -> Bool {
        for _ in 0..<80 where user.window.firstResponder !== view { await user.press(.tab) }
        return user.window.firstResponder === view
    }

    @Test("All Versions on GitHub: no ring after a click, a ring with Tab, and Return presses it")
    func linkOfAbout() async throws {
        try await AppUser.opensKeel { user in
            let opener = try #require(user.store.effects.urlOpener as? SilentURLOpener)
            try await user.chooses("Keel", "About Keel")
            await user.turns(to: try #require(await user.opensWindow("settings")))
            await user.settle()
            let link = try #require(user.controller.settingsWindowController.aboutView).allVersionsLinkView
            let away = Spot.at(300, 12)
            let before = try await look(user, at: link, away: away)
            try await user.click(.view(link))
            #expect(opener.openedURLs.count == 1)
            #expect(user.window.firstResponder !== link)
            #expect(try await look(user, at: link, away: away) == before, "the click left a ring")

            // The browser came to the front, and Keel comes back.
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: user.window)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: user.window)
            await user.settle()
            #expect(try await look(user, at: link, away: away) == before, "a ring came with the window")

            #expect(await tabs(user, to: link))
            #expect(try await look(user, at: link, away: away) != before, "Tab draws the ring")
            await user.press(.return)
            #expect(await user.waits { opener.openedURLs.count == 2 })
            await user.press(.space)
            #expect(await user.waits { opener.openedURLs.count == 3 })
        }
    }

    @Test("Auto of the chart: a click takes no keyboard, Tab draws the ring, and Return presses it")
    func autoOfTheChart() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.settle()
            let canvas = user.controller.tradePageViewController.chartCanvasView
            @MainActor func stretch() async throws -> ChartFitButton {
                let axis = canvas.currentLayout.priceAxisRect
                try await user.drag(.kind(ChartCanvasView.self).part(axis.midX / canvas.bounds.width, 0.3), by: CGVector(dx: 0, dy: 80))
                await user.settle()
                let button = try #require(user.sight.views(of: ChartFitButton.self, in: canvas).first as? ChartFitButton)
                #expect(!button.isHidden)
                return button
            }
            var button = try await stretch()
            let owner = user.window.firstResponder
            let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            let press = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: center, modifierFlags: [], timestamp: 0, windowNumber: user.window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
            var takesIt = true
            KeelPointer.deliverClick(press, in: user.window) { takesIt = button.acceptsFirstResponder }
            #expect(!takesIt, "a click would take the keyboard")
            try await user.click(.view(button))
            #expect(canvas.shownPart.prices == nil)
            #expect(user.window.firstResponder === owner)

            button = try await stretch()
            let away = Spot.kind(ChartCanvasView.self).part(0.4, 0.4)
            let before = try await look(user, at: button, away: away)
            #expect(await tabs(user, to: button))
            #expect(try await look(user, at: button, away: away) != before, "Tab draws the ring")
            await user.press(.return)
            #expect(await user.waits { canvas.shownPart.prices == nil })
        }
    }

    @Test("The track of the replay: a click leaves no ring, and an arrow key draws it")
    func trackOfTheReplay() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            try await user.click(.named("Analyst actions", in: ReplayTrackView.self))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            await user.settle()
            let track = try #require(user.sight.views(of: ReplayTrackView.self).first as? ReplayTrackView)
            let away = Spot.kind(ChartCanvasView.self).part(0.4, 0.4)
            #expect(user.window.firstResponder === track)
            let clicked = try await look(user, at: track, away: away)
            user.window.makeFirstResponder(user.window.contentView)
            await user.settle()
            #expect(try await look(user, at: track, away: away) == clicked, "the click left a ring")

            user.window.makeFirstResponder(track)
            let minute = user.store.replayEngine.moment.relativeMinuteET
            await user.press(.right)
            #expect(await user.waits { user.store.replayEngine.moment.relativeMinuteET != minute })
            await user.press(.left)
            #expect(await user.waits { user.store.replayEngine.moment.relativeMinuteET == minute })
            #expect(try await look(user, at: track, away: away) != clicked, "the keys draw the ring")
        }
    }

    @Test("The option chain: after a click the contract that B and S would take has its frame")
    func cursorOfTheChain() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            await user.settle()
            let table = try #require(user.sight.views(of: OptionChainTableView.self).first as? OptionChainTableView)
            let away = Spot.at(4, 4)
            // The strike in the middle does nothing by itself.
            try await user.click(.view(table).part(0.5, 0.5))
            await user.settle()
            #expect(user.window.firstResponder === table.keyboardView)
            let clicked = try await look(user, at: table, away: away)
            table.onFocusChanged?(false)
            #expect(try await look(user, at: table, away: away) != clicked, "nothing says which contract B and S take")
        }
    }

    @Test("The list of the lock screen: empty, it has no ring after a click")
    func emptyListOfTheLock() async throws {
        try await AppUser.opensKeel { user in
            user.store.openSettings(pane: .privacyAndSecurity)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            for symbol in user.store.lockSymbols?.userSymbols.map(\.symbol) ?? [] { try await user.store.removeLockSymbol(symbol) }
            await user.settle()
            let list = try #require(user.sight.views(of: LockStocksListBoxView.self).first as? LockStocksListBoxView)
            #expect(await user.waits { list.rows.isEmpty })
            list.scrollToVisible(list.bounds)
            let away = Spot.at(300, 12)
            let before = try await look(user, at: list, away: away)
            try await user.click(.view(list))
            #expect(user.window.firstResponder === list)
            #expect(try await look(user, at: list, away: away) == before, "the click left a ring")
        }
    }

    @Test("The curve of History, the days of Good till and the rows of the order form leave no ring after a click")
    func placesThatWereRight() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("History")
            #expect(await user.nowSees(.kind(HistoryView.self)))
            let curve = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView).curve
            try await user.click(.view(curve).part(0.5, 0.5))
            #expect(user.window.firstResponder === curve)
            let clicked = try await look(user, at: curve, away: .at(4, 4))
            user.window.makeFirstResponder(nil)
            #expect(try await look(user, at: curve, away: .at(4, 4)) == clicked, "the click left a ring around the curve")
        }
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let owner = user.window.firstResponder
            try await user.click(.named("Extended hours", in: OrderFormView.self))
            #expect(user.window.firstResponder === owner, "the row took the keyboard")

            try await user.click(.named("GTD", in: OrderFormView.self))
            #expect(await user.waits { user.draft?.tif == .gtd })
            let form = user.controller.orderWindowSheetController.formView, date = form.goodTillDateAnchor(in: form)
            try await user.click(.view(form).part(date.midX / form.bounds.width, date.midY / form.bounds.height))
            #expect(await user.nowSees(.kind(OrderGoodTillDatePopover.self)))
            let days = try #require(user.sight.views(of: OrderGoodTillDatePopover.self).first)
            let opened = try await look(user, at: days, away: .at(4, 4))
            await user.press(.right)
            await user.press(.left)
            #expect(try await look(user, at: days, away: .at(4, 4)) != opened, "the click drew the ring that belongs to the keys")
        }
    }
}
