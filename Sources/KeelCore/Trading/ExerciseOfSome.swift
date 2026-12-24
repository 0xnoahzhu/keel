import Foundation
import KeelDomain

// How many contracts are exercised, or not exercised (A87, REH-O24): the review proposes all of them and has a field for fewer.

extension OrderReviewViewModel {
    /// What stands in the field; `nil` for everything but an exercise.
    public var contractsText: String? {
        exercise.map { typedContracts ?? KeelFormat.integer($0.quantity) }
    }

    /// `of 60 held`, behind the field.
    public var contractsOfText: String { environment.localizer.format("review.exercise.ofHeld", KeelFormat.integer(heldAtReview.wholeShares)) }
    public var contractsLabel: String { environment.localizer.string("review.exercise.contracts") }

    /// Why the number in the field cannot be sent. Then the review keeps the last good one and holds `Confirm` back.
    public var contractsProblem: String? {
        guard let typedContracts, contracts(in: typedContracts) == nil else { return nil }
        return environment.localizer.format("review.quantityRange", KeelFormat.integer(heldAtReview.wholeShares))
    }

    private func contracts(in text: String) -> Int? {
        let digits = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber), let number = Int(digits),
              number >= 1, number <= heldAtReview.wholeShares else { return nil }
        return number
    }

    /// Another number of contracts. The whole review follows it, and `Confirm` arms anew. `false` while nothing can be typed.
    mutating func typeContracts(_ text: String) -> Bool {
        guard exercise != nil, !arming.isSending, !isAnswerUnknown, text != contractsText else { return false }
        typedContracts = text
        reviewExercise(of: contracts(in: text))
        return true
    }

    /// The arrow keys in the field: one more or less, ten with Shift, within what is held.
    mutating func stepContracts(_ direction: Int, isLarge: Bool) -> Bool {
        guard let now = exercise?.quantity else { return false }
        let next = min(max(now + direction * (isLarge ? 10 : 1), 1), heldAtReview.wholeShares)
        return typeContracts(KeelFormat.integer(next))
    }

    /// Shares that a call buys are paid at once. IBKR gives no preview of an exercise, so Keel compares with the buying power it knows.
    var moneyForSharesWarning: [ReviewWarning] {
        guard let exercise, exercise.action == .exercise, let option = exercise.contract.option, option.right == .call else { return [] }
        let cost = Double(exercise.quantity * option.multiplier) * option.strike
        // What IBKR has not said is not named, and nothing is compared with it (`A108`).
        guard !environment.account.missing.contains(.buyingPower) else { return [] }
        let there = environment.account.buyingPower
        guard there.isFinite, cost > there else { return [] }
        return [ReviewWarning(
            id: "exerciseMoney",
            text: environment.localizer.format("review.exercise.noMoney", KeelFormat.usd(cost), KeelFormat.usd(there)),
            mustTick: true
        )]
    }
}

extension OrderReviewSession {
    public func typeContracts(_ text: String) { changeContracts { $0.typeContracts(text) } }

    public func stepContracts(_ direction: Int, isLarge: Bool) {
        changeContracts { $0.stepContracts(direction, isLarge: isLarge) }
    }
}

extension KeelStore {
    /// `Exercise…` and `Do Not Exercise…` of a row: what stands against it is said in the note of the page.
    @discardableResult
    public func askToExercise(_ contract: Contract, action: OptionExerciseAction) async -> Bool {
        guard let refusal = await openExerciseReview(contract, action: action) else { return true }
        await undoStack.postNote(in: Self.orderNotes, text: refusal.text, kind: .warning)
        await refreshTradingNotes()
        return false
    }
}
