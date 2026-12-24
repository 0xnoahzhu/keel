import Foundation
import KeelDomain
import KeelWire

/// What comes from the Gateway, read again (`A96`).
extension IBBroker {
    // MARK: - Positions after an outage

    /// `1102`: IBKR kept its lines and names the positions no second time. The list that was whole before the outage still is; one that
    /// was on its way is not, and says nothing until it has come.
    func keepPositions() {
        if outage?.hadPositions == true { arrive(.positions) }
    }

    /// The first list of positions broke off in the outage, and nobody sends the rest of it.
    func askForPositionsAgain() async {
        guard !hasReached(.positions) else { return }
        positionBook.beginList()
        await log.attempt("ask for the positions again") { try await client.subscribePositions() }
    }

    // MARK: - Which of several answers

    /// After a corporate action a stock has two options with the same words, one of an adjusted class. The standard one is meant, unless
    /// the question names the class or the size of the other.
    static func best(of answers: [IBContractDataEvent], for wanted: IBWireContract) -> IBContractDataEvent? {
        guard answers.count > 1, wanted.secType.uppercased() == "OPT" else { return answers.first }
        func isNamed(_ answer: IBContractDataEvent) -> Bool {
            let isClass = wanted.tradingClass.map { $0.isEmpty || $0 == answer.contract.tradingClass } ?? true
            let isSize = wanted.multiplier.map { $0 == answer.contract.multiplier } ?? true
            return isClass && isSize
        }
        func isStandard(_ answer: IBContractDataEvent) -> Bool {
            (try? IBContractMapper.contract(from: answer.contract, details: answer.contractDetails)).map { !isAdjusted($0) } ?? false
        }
        let named = answers.filter(isNamed)
        return named.first(where: isStandard) ?? named.first ?? answers.first(where: isStandard) ?? answers.first
    }

    // MARK: - The daily restart

    /// The settings of the Gateway name the minute without saying whose time it is. Until the first contact has told, a loss at that
    /// minute counts in New York time and in the time of this Mac, where the Gateway most likely runs.
    static func isRestart(at lostAt: Date, minute: Int, thisMac: TimeZone) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = thisMac
        let here = calendar.dateComponents([.hour, .minute], from: lostAt)
        return [EasternWallTime(date: lostAt).minuteOfDay, (here.hour ?? 0) * 60 + (here.minute ?? 0)].contains { moment in
            let distance = abs(moment - minute)
            return min(distance, 1_440 - distance) <= 5
        }
    }
}
