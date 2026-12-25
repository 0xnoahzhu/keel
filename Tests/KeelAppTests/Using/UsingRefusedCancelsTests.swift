import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// G01: what a person reads when IBKR does not cancel, and about an order of another program.
@Suite("Using the app: cancels that IBKR refuses, and orders of other programs")
@MainActor
struct UsingRefusedCancelsTests {
    private static let reason = "Cancel attempted when order is not in a cancellable state."

    private func asksToCancel(_ symbol: String, _ user: AppUser) async throws {
        try await user.rightClick(.row(symbol, in: PortfolioTableView.self))
        try await user.click(.named("Cancel Order…", in: KeelMenuView.self))
        #expect(await user.waits { user.store.overlays.confirmationAlert != nil })
        try await user.click(.named("Cancel Order", in: KeelConfirmationAlertView.self))
    }

    @Test("A cancel refused at once: the bell says so, also in the smallest window")
    func refusedAtOnce() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await user.click("Orders 4")
            await user.broker.meetCancel(ofOrder: "o4", with: .refused(code: 161, reason: Self.reason))
            try await asksToCancel("META", user)
            #expect(await user.waits { user.capsule?.notice?.tone == .warning })
            #expect(user.capsule?.notice?.spoken.contains("META") == true, "\(user.store.toldNotices.map(\.spoken))")
            // The whole sentence stands at the bell, whose number counts it.
            let entry = try #require(user.store.notificationEntries.first { ($0.item.title + $0.item.body).contains(Self.reason) })
            #expect(entry.item.isUnread && (entry.item.title + entry.item.body).contains("META"))
            #expect(user.sees(.row("META", in: PortfolioTableView.self)))
        }
    }

    @Test("Refused a second later, on another page: the bell says it there too, and the notification says whose cancel it was")
    func refusedLater() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            await user.broker.meetCancel(ofOrder: "o3", with: .refusedLater(code: 10_148, reason: Self.reason))
            try await asksToCancel("AAPL", user)
            await user.settle()
            #expect(!user.store.toldNotices.contains { $0.isGrave })
            await user.store.navigate(to: .charts)
            await user.marketMovesOnce()
            #expect(await user.waits { user.capsule?.notice?.isGrave == true })
            #expect(user.store.notificationEntries.contains { $0.item.order?.news == .cancelRefused })
        }
    }

    @Test("Cancel All with one that stays: one word names it")
    func cancelAll() async throws {
        try await AppUser.opensKeel { user in
            try await user.click("Orders 4")
            await user.broker.meetCancel(ofOrder: "o4", with: .refused(code: 161, reason: Self.reason))
            try await user.chooses("Trade", "Cancel All Orders…")
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            await user.settle()
            await user.marketMovesOnce()
            #expect(await user.waits { user.store.toldNotices.contains { $0.isGrave } }, "\(user.store.toldNotices.map(\.spoken))")
            let text = user.store.undoSnapshot.note(for: KeelStore.orderNotes)?.text ?? ""
            #expect(text.hasPrefix("Cancel All: 1 of 4 orders is still working: ") && text.contains("META"), "\(text)")
            #expect(user.store.liveOpenOrders.filter(\.status.isWorking).map(\.id) == ["o4"])
        }
    }

    @Test("An order of TWS: its menu offers neither Modify nor Cancel, and the preview says why")
    func orderOfTWS() async throws {
        try await AppUser.opensKeel { user in
            await user.broker.addOrder(ofOtherProgram: try Order(
                id: "tws-1", orderId: 0, permId: 900_001, clientId: 0, contract: try Contract.stock("QQQ"), side: .buy, orderType: "LMT",
                totalQuantity: 10, limitPrice: 400
            ))
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == "tws-1" } })
            try await user.click("Orders 5")
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            #expect(String(describing: user.store.peekPanelViewModel()).contains(user.store.phraseBook.outsideKeel))
            await user.press(.space)
            try await user.rightClick(.row("QQQ", in: PortfolioTableView.self))
            let items = user.store.overlays.contextMenu?.items ?? []
            #expect(items.contains { $0.title == "Cancel Order…" && !$0.isEnabled && $0.disabledReason == user.store.phraseBook.outsideKeel })
            #expect(!items.contains { $0.title.hasPrefix("Modify") && $0.isEnabled })
        }
    }
}
