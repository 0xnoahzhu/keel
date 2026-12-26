import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Step A168: one short press of − or + is one step, however long Keel stands still in the middle of it; a press that is really held goes on.
@Suite("A168: a short press is one step, whatever Keel was busy with", .serialized)
@MainActor
struct UsingHeldStepsA168Tests {
    /// Longer than the wait before the first further step (380 ms) and some of the steps after it.
    private let longEnough = Duration.milliseconds(700)

    /// What a hang makes of a short press: the finger is up, but the release has not come.
    private func pressesShortlyInAHang(_ spot: Spot, _ user: AppUser, _ modifiers: NSEvent.ModifierFlags = []) async throws {
        try await user.holdMouse(on: spot, modifiers)
        user.liftsFingerUnseen()
        try await Task.sleep(for: longEnough)
        await user.letGo()
        await user.settle()
    }

    /// Two short presses in one hang: the second one is down again, and the release of the first waits in the queue.
    private func pressesAgainInAHang(_ spot: Spot, _ user: AppUser) async throws {
        try await user.holdMouse(on: spot)
        user.queuesRelease()
        try await Task.sleep(for: longEnough)
        user.dropsQueuedRelease()
        await user.letGo()
        await user.settle()
    }

    @Test("Order window: quantity and price take one step for a short press, a hundred shares with Shift, and go on while held")
    func orderWindow() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let form = user.controller.orderWindowSheetController.formView
            let steppers = user.sight.views(of: OrderStepCapsuleView.self, in: form).compactMap { $0 as? OrderStepCapsuleView }
            try #require(steppers.count >= 2)
            let more = Spot.view(steppers[0]).part(0.75, 0.5), dearer = Spot.view(steppers[1]).part(0.75, 0.5)

            var quantity = try #require(user.draft?.quantity)
            try await pressesShortlyInAHang(more, user)
            #expect(user.draft?.quantity == quantity + 1)
            try await pressesAgainInAHang(more, user)
            #expect(user.draft?.quantity == quantity + 2)
            try await pressesShortlyInAHang(more, user, .shift)
            #expect(user.draft?.quantity == quantity + 102)

            let price = try #require(user.draft?.limitPrice)
            try await pressesShortlyInAHang(dearer, user)
            let next = try #require(user.draft?.limitPrice)
            #expect(abs(next - price - 0.01) < 0.0001, "from \(price) to \(next)")

            quantity = try #require(user.draft?.quantity)
            try await user.holdMouse(on: more)
            try await Task.sleep(for: longEnough)
            await user.letGo()
            await user.settle()
            let held = try #require(user.draft?.quantity)
            #expect(held >= quantity + 2)
            await user.press(.escape)
        }
    }

    @Test("New Alert: the arrows of a number take one step for a short press")
    func newAlert() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Add Alert\u{2026}")
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let sheet = user.controller.alertWindowSheetController.view
            let token = try #require(user.sight.views(of: AlertNumberTokenView.self, in: sheet).first as? AlertNumberTokenView)
            let up = Spot.view(token.stepper).part(0.5, 0.25)
            @MainActor func number() throws -> Double {
                let text = token.input.stringValue
                return try #require(Double(text))
            }

            let start = try number()
            try await user.click(up)
            let step = try number() - start
            #expect(step > 0)
            try await pressesShortlyInAHang(up, user)
            #expect(abs(try number() - start - 2 * step) < 0.0001)
            try await pressesAgainInAHang(up, user)
            #expect(abs(try number() - start - 3 * step) < 0.0001)

            try await user.holdMouse(on: up)
            try await Task.sleep(for: longEnough)
            await user.letGo()
            await user.settle()
            #expect(try number() - start > 4.5 * step)
        }
    }
}
