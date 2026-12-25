import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport
@testable import KeelUI

/// What the order window does since it follows the prototype in every part.
@Suite("Using the app: the form of the order window")
@MainActor
struct UsingTheOrderFormTests {
    @Test("A66: Discard Change gives the change up without a word, and the order works as before")
    func discardsAChange() async throws {
        try await AppUser.opensKeel { user in
            try await opensChange(of: "AMD", user)
            let sheet = user.controller.orderWindowSheetController
            #expect(user.button("Clear").title != "Clear")
            try await user.click(.named("Limit price", in: OrderFormView.self))
            await user.type("133")
            #expect(user.store.orderTicket()?.patch.limitPrice == 133)
            try await user.click(.named("Discard Change"))
            #expect(await user.waits { !sheet.isTypeMenuOpen && user.store.orderTicket()?.isModifying != true })
            #expect(user.store.toldNotices.isEmpty, "\(user.store.toldNotices.map(\.spoken))")
            #expect(user.store.liveOpenOrders.first { $0.contract.symbol == "AMD" }?.limitPrice == 134)
        }
    }

    @Test("A66: opened by a click the menu of order types marks nothing, opened by a key it marks the chosen type")
    func marksTheTypeOnlyForTheKeyboard() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            let sheet = user.controller.orderWindowSheetController
            try await user.click(.named("Order type", in: OrderFormView.self))
            #expect(sheet.isTypeMenuOpen)
            #expect(sheet.typeMenuView.highlightedEntry == nil)
            // From the chosen type, which is Limit, one down.
            await user.press(.down)
            #expect(sheet.typeMenuView.highlightedEntry?.id == .market)
            await user.press(.escape)
            #expect(!sheet.isTypeMenuOpen)
        }
    }

    @Test("A66: + and - beside a field step it, and Shift steps it by more")
    func stepsAField() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            let field = try await user.frame(of: .named("Quantity", in: OrderFormView.self))
            let before = try #require(user.draft?.quantity)
            // One capsule after the field: its first half takes away, its second one adds.
            let capsules = user.sight.views(of: OrderStepCapsuleView.self).map { user.place(of: $0) }
            let capsule = try #require(capsules.first { abs($0.midY - field.midY) < 2 && $0.minX > field.midX })
            let plus = Spot.at(capsule.minX + capsule.width * 0.75, capsule.midY), minus = Spot.at(capsule.minX + capsule.width * 0.25, capsule.midY)
            try await user.click(plus)
            let after = try #require(user.draft?.quantity)
            #expect(after > before)
            try await user.click(minus)
            #expect(user.draft?.quantity == before)
            try await user.click(plus, .shift)
            #expect(user.draft?.quantity ?? 0 > after)
        }
    }

    @Test("A66: the wheel over the field that has the keyboard steps it, over another field it changes nothing")
    func wheelStepsTheField() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            let field = Spot.named("Quantity", in: OrderFormView.self)
            try await user.click(field)
            // A made event of the wheel has no window: AppKit takes its place on the screen for the place in the window.
            user.window.setFrameOrigin(.zero)
            let before = try #require(user.draft?.quantity), price = user.draft?.limitPrice
            try await user.scroll(over: field, down: -20)
            let after = try #require(user.draft?.quantity)
            #expect(after > before)
            try await user.scroll(over: field, down: 20)
            #expect(user.draft?.quantity == before)
            try await user.scroll(over: .named("Limit price", in: OrderFormView.self), down: -20)
            #expect(user.draft?.quantity == before && user.draft?.limitPrice == price)
        }
    }

    private func opensChange(of symbol: String, _ user: AppUser) async throws {
        let order = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == symbol && $0.status.isWorking })
        #expect(await user.store.openOrderChange(id: order.id))
        await user.settle()
    }
}

extension AppUser {
    fileprivate func seesText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}
