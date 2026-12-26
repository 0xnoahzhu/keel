import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A72: what a person reads and ticks before an order leaves, and the question that waits behind the lock.
@Suite("Using the app: an order is sent as it was said")
@MainActor
struct UsingSentAsSaidTests {
    @Test("OUT-10: Cancel All at a login with several accounts says which orders go on working")
    func cancelAllNamesWhatStays() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            await user.broker.addOrder(ofOtherProgram: try Order(
                id: "tws-1", orderId: 0, permId: 900_001, clientId: 0, contract: try Contract.stock("QQQ"), side: .buy, orderType: "LMT",
                totalQuantity: 10, limitPrice: 400
            ))
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == "tws-1" } })
            let account = try #require(user.store.shownAccount)
            user.store.accountDesk.login = [account, "DU7654321"]
            try await user.chooses("Trade", "Cancel All Orders…")
            #expect(await user.nowSees("Cancel the 4 working orders placed by Keel?"))
            #expect(user.seesText("One order placed in another app goes on working"))
        }
    }

    @Test("ORD-5: a call sold from the strategies is asked about like any order, and Confirm waits for the box")
    func soldCall() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Covered call", in: StrategyBuilderView.self))
            try await user.click(.named("Review…", in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(await user.waits { user.seesText("this opens a short option position, and IBKR may assign you.") && user.button("Confirm") != nil })
            #expect(user.button("Confirm")?.isEnabled == false)
            try await user.ticksAllWarnings()
        }
    }

    @Test("OUT-X2: after an exercise the next one says that one was sent today")
    func exercisedTwice() async throws {
        try await AppUser.opensKeel { user in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: nil)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.option?.strike == 170 } })
            let held = try #require(user.store.effectivePositions.first { $0.contract.option?.strike == 170 })
            try await user.store.exerciseOption(OptionExerciseRequest(accountId: held.accountId, contract: held.contract, quantity: 1))
            // The simulated market has worked on it at once: the position is smaller, and nothing is open.
            #expect(await user.waits { user.store.effectivePositions.first { $0.contract.option?.strike == 170 }?.quantity == 2 })
            #expect(user.store.orderTicketEnvironment(for: held.contract)?.exercisesSentToday == 0)
            // IBKR works on it at night: until then the position is as it was.
            await user.store.noteSentExercise(OptionExerciseRequest(accountId: held.accountId, contract: held.contract, quantity: 1), held: 2)
            #expect(await user.store.openExerciseReview(held.contract) == nil)
            #expect(await user.nowSees("Exercise Option"))
            #expect(await user.waits { user.seesText("An exercise or lapse of 1 of these contracts was already sent today.") && user.button("Confirm") != nil })
            #expect(user.button("Confirm")?.isEnabled == false)
        }
    }

    /// A question about orders is asked anew after the PIN: others can have come meanwhile (A106).
    @Test("Lock Keel over an open question: it stands there again after the PIN, unless it is about orders", arguments: [false, true])
    func questionBehindTheLock(_ isAboutOrders: Bool) async throws {
        try await AppUser.opensKeel { user in
            let title: Spot = isAboutOrders ? "Cancel all 4 working orders?" : "A question"
            if isAboutOrders {
                try await user.chooses("Trade", "Cancel All Orders…")
            } else {
                user.store.raiseAlert(.informational, title: "A question", message: "It has nothing to do with orders.")
            }
            #expect(await user.nowSees(title))
            _ = await user.store.lockWorkspace()
            #expect(await user.nowSees("Forgot PIN?"))
            #expect(!user.sees(title))
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            #expect(await isAboutOrders ? user.nowMisses(title) : user.nowSees(title))
        }
    }
}

extension AppUser {
    fileprivate func seesText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}
