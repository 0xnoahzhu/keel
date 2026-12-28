import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A185 through the real window: a click in the order book, a figure written into a row of Portfolio, and a kept draft that opens while
/// another one is being written.
@Suite("Using the app: no draft goes without a word (A185)", .serialized)
@MainActor
struct UsingNoDraftWithoutAWordA185Tests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private func say(_ key: String, _ user: AppUser) -> String { user.store.localizer.string(key) }

    private func discarded(_ symbol: String, _ user: AppUser) -> String {
        user.store.localizer.language == .english ? "Discarded the \(symbol) draft." : "\u{5DF2}\u{4E22}\u{5F03} \(symbol) \u{8349}\u{7A3F}\u{3002}"
    }

    private func undoTitle(_ user: AppUser) -> String? { CommandRouter.find(.undo, in: user.store.menus())?.title }

    private func field(_ label: String, _ user: AppUser) throws -> NSTextField {
        try #require(
            user.sight.views(of: NSTextField.self, in: user.controller.orderWindowSheetController.view).compactMap { $0 as? NSTextField }
                .first { $0.accessibilityLabel() == label || $0.cell?.accessibilityLabel() == label }
        )
    }

    private func set(_ key: String, to value: String, _ user: AppUser) async throws {
        try await user.click(.view(try field(say(key, user), user)))
        await user.press("a", .command)
        await user.type(value)
        await user.press(.tab)
        await user.settle()
    }

    /// Writes a buy order into the open order window: 250 shares, a limit, a stop and a target, GTC.
    private func writeOrder(limit: String, stop: String, target: String, _ user: AppUser) async throws -> OrderDraft {
        #expect(await user.nowSees(.kind(OrderFormView.self)))
        try await user.click(.named(say("ticket.size.mode.shares", user), in: OrderFormView.self))
        await user.settle()
        try await set("ticket.size.quantity", to: "250", user)
        try await set("ticket.change.limitPrice", to: limit, user)
        if user.draft?.hasBracket != true {
            try await user.click(.named(say("ticket.bracket.title", user), in: OrderFormView.self))
            await user.settle()
        }
        try await set("ticket.field.bracketStop", to: stop, user)
        try await set("ticket.field.bracketTarget", to: target, user)
        try await user.click(.named("GTC", in: OrderFormView.self))
        await user.settle()
        let draft = try #require(user.draft)
        #expect(draft.side == .buy && draft.quantity == 250 && draft.limitPrice == Double(limit) && draft.tif == .gtc)
        #expect(draft.bracketStopPrice == Double(stop) && draft.bracketTargetPrice == Double(target))
        return draft
    }

    private func closeWindow(_ user: AppUser) async throws {
        await user.press(.escape)
        if user.sees(.kind(OrderFormView.self)) { await user.press(.escape) }
        #expect(await user.nowMisses(.kind(OrderFormView.self)))
    }

    @Test("A click on a rung goes on with the kept draft at its price, an ask as Buy and a bid as Sell; closed as it was opened, the draft stays as it was", arguments: languages)
    func clickInTheBook(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let orders = await user.broker.openOrders()
            await user.press("2", .command)
            try #require(await user.nowSees(.kind(OrderBookPaneView.self)))
            await user.press("b")
            let draft = try await writeOrder(limit: "170.25", stop: "160.00", target: "210.00", user)
            try await closeWindow(user)
            #expect(user.store.parkedOrderDraftsByKey[draft.contract.id] == draft)
            let title = undoTitle(user)

            let book = user.controller.tradePageViewController.detailViewController.bookAndTapeView.bookPane
            book.layoutSubtreeIfNeeded()
            for (rungSide, side) in [(TradeOrderBookRowViewModel.Side.ask, OrderSide.buy), (.bid, .sell), (.ask, .buy)] {
                let rung = try #require(book.rowPlacements.first { $0.row.side == rungSide && $0.row.isInteractive })
                let place = book.convert(CGPoint(x: rung.frame.midX, y: rung.frame.midY), to: nil)
                try await user.click(.at(place.x, user.window.frame.height - place.y))
                #expect(await user.nowSees(.kind(OrderFormView.self)))
                #expect(user.draft?.side == side && user.draft?.limitPrice == rung.row.price, "\(rungSide)")
                #expect(user.draft?.quantity == 250 && user.draft?.tif == .gtc && user.draft?.tradingHours == draft.tradingHours)
                #expect(user.draft?.hasBracket == true && user.draft?.bracketStopPrice == 160 && user.draft?.bracketTargetPrice == 210)
                #expect(try field(say("ticket.size.quantity", user), user).stringValue == "250")
                // Stop and target of a buy are marked in a sell, and Review waits for them.
                let drawn = user.drawnTexts(in: user.controller.orderWindowSheetController.view).map(\.text)
                #expect(user.controller.orderWindowSheetController.isReviewButtonEnabled == (side == .buy), "\(rungSide)")
                #expect(drawn.contains(say("ticket.fact.stopWrongSide", user)) == (side == .sell), "\(rungSide)")
                #expect(drawn.contains(say("ticket.fact.targetWrongSide", user)) == (side == .sell), "\(rungSide)")
                #expect(user.store.draftNote(forContractId: draft.contract.id) == nil)
                try await closeWindow(user)
                #expect(user.store.parkedOrderDraftsByKey[draft.contract.id] == draft, "\(rungSide)")
            }

            let filled = draft
            #expect(undoTitle(user) == title)
            await user.press("z", .command)
            #expect(user.store.parkedOrderDraftsByKey[draft.contract.id] == filled)
            #expect(await user.broker.openOrders() == orders)
        }
    }

    @Test("A figure typed into a row takes the place of the kept draft; ⌘Z brings it back whole, ⇧⌘Z the new one", arguments: languages)
    func figureInARow(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let orders = await user.broker.openOrders()
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press("b")
            let draft = try await writeOrder(limit: "380.00", stop: "350.00", target: "450.00", user)
            try await closeWindow(user)

            let position = try #require(user.store.livePositions.first { $0.contract.id == draft.contract.id })
            #expect(user.store.beginPortfolioCellEdit(positionId: position.id, column: .quantity))
            await user.settle()
            await user.press("a", .command)
            await user.type("1000")
            await user.press(.return)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey[draft.contract.id] != draft })
            let new = try #require(user.store.parkedOrderDraftsByKey[draft.contract.id])
            #expect(new.quantity == 1000 - NSDecimalNumber(decimal: position.quantity).intValue && !new.hasBracket)
            #expect(user.store.toldNotices.count { $0.key == UndoArea.orders.rawValue } == 1 && user.notes(String(discarded("MSFT", user).dropLast())).isEmpty)

            await user.press("z", .command)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey[draft.contract.id] == draft })
            #expect(user.draft == nil && !user.sees(.kind(OrderFormView.self)))
            await user.press("z", [.command, .shift])
            #expect(await user.waits { user.store.parkedOrderDraftsByKey[draft.contract.id] == new })
            await user.press("z", .command)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey[draft.contract.id] == draft })

            // Back in the window every field stands as it was written.
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.draft == draft)
            #expect(try field(say("ticket.size.quantity", user), user).stringValue == "250")
            try await closeWindow(user)
            #expect(await user.broker.openOrders() == orders)
        }
    }

    @Test("A figure opens its order while the list for Undo answers late and another order is being written meanwhile: that one is kept", arguments: languages)
    func openedWhileAnotherIsWritten(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let orders = await user.broker.openOrders()
            let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
            let position = try #require(user.store.livePositions.first { $0.contract.id == msft.id })
            #expect(user.store.beginPortfolioCellEdit(positionId: position.id, column: .quantity))
            await user.settle()
            await user.press("a", .command)
            await user.type("1000")
            let holds = DispatchSemaphore(value: 0), goes = DispatchSemaphore(value: 0)
            let list = user.store.undoStack
            Task.detached { await list.stands(holds, until: goes) }
            while !isHeld(holds) { try await Task.sleep(for: .milliseconds(1)) }
            // Command-Return: the order window opens as soon as the figure is kept.
            let handing = Task { await user.controller.portfolioPageViewController.commitCellEditAndHandoff(openOrderWindowAfterCommit: true) }
            for _ in 0..<50 { await Task.yield() }

            let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
            #expect(user.store.openOrderTicket(symbol: "AAPL", side: .buy))
            var ticket = try #require(user.store.orderTicket())
            ticket.type("77", in: .size)
            _ = ticket.commit(.size)
            user.store.updateOrderDraft(ticket.draft)
            let written = try #require(user.draft)
            #expect(written.contract.id == aapl.id && written.quantity == 77 && written.isTouched)
            goes.signal()
            #expect(await handing.value)
            await user.settle()
            #expect(user.draft?.contract.id == msft.id)
            #expect(user.store.parkedOrderDraftsByKey[aapl.id] == written)
            try await closeWindow(user)
            await user.press("z", .command)
            #expect(user.store.parkedOrderDraftsByKey[aapl.id] == written)
            #expect(await user.broker.openOrders() == orders)
        }
    }

    private func isHeld(_ holds: DispatchSemaphore) -> Bool { holds.wait(timeout: .now()) == .success }
}

extension UndoStack {
    fileprivate func stands(_ holds: DispatchSemaphore, until goes: DispatchSemaphore) {
        holds.signal()
        goes.wait()
    }
}
