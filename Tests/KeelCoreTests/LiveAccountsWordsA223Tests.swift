// Chinese text is written with Swift \u{...} escapes: the repository keeps Chinese only in *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain

/// A223: the wording for `notPaper` holds only for a copy opened for reading only or a rehearsal, and no string says "paper accounts only for now".
@Suite("A223: live accounts wording")
struct LiveAccountsWordsA223Tests {
    private static let english = Localizer(language: .english)
    private static let chinese = Localizer(language: .simplifiedChinese)

    @Test("No string in either language says Keel works with paper accounts only for now")
    func noPaperOnlyForNow() {
        for key in Localizer.allKeys(for: .english) {
            let en = Self.english.string(key)
            let zh = Self.chinese.string(key)
            #expect(!(en.localizedCaseInsensitiveContains("paper") && en.localizedCaseInsensitiveContains("for now")), "\(key): \(en)")
            // Chinese "currently only" + "paper"
            let currentlyOnly = "\u{76EE}\u{524D}\u{53EA}"
            let paper = "\u{6A21}\u{62DF}\u{76D8}"
            #expect(!(zh.contains(currentlyOnly) && zh.contains(paper)), "\(key): \(zh)")
        }
    }

    @Test("notPaper strings speak of this copy, stay short, and match the domain error description in both languages")
    func notPaperStrings() {
        let enProblem = Self.english.string("gateway.problem.notPaper")
        let zhProblem = Self.chinese.string("gateway.problem.notPaper")
        #expect(enProblem.contains("This copy of Keel") && enProblem.contains("paper accounts only") && enProblem.contains("live account") && enProblem.contains("closed"))
        #expect(!enProblem.localizedCaseInsensitiveContains("for now"))
        // Chinese: "this Keel" + "paper" + "live"
        let thisKeel = "\u{8FD9}\u{4E2A} Keel"
        let paper = "\u{6A21}\u{62DF}\u{76D8}"
        let live = "\u{5B9E}\u{76D8}"
        #expect(zhProblem.contains(thisKeel) && zhProblem.contains(paper) && zhProblem.contains(live), "\(zhProblem)")

        let enFact = Self.english.string("gateway.fact.notPaper")
        let zhFact = Self.chinese.string("gateway.fact.notPaper")
        #expect(enFact == BrokerError.gatewayProblem(.notPaper).description)
        #expect(enFact.contains("This copy of Keel") && enFact.contains("live account") && enFact.contains("closed"))
        #expect(zhFact.contains(thisKeel) && zhFact.contains(live), "\(zhFact)")
        let phrases = TradingPhrases(localizer: Self.chinese, today: TradeDate(year: 2026, month: 12, day: 4))
        #expect(phrases.text(BrokerError.gatewayProblem(.notPaper).description) == zhFact)

        let enWhy = Self.english.string("notice.connection.why.notPaper")
        let zhWhy = Self.chinese.string("notice.connection.why.notPaper")
        #expect(enWhy != "Paper accounts only" && enWhy.localizedCaseInsensitiveContains("paper") && enWhy.localizedCaseInsensitiveContains("copy") && enWhy.count <= 34, "\(enWhy)")
        // Chinese: must name this copy and paper, not global "paper only"
        let oldZhWhy = "\u{4EC5}\u{652F}\u{6301}\u{6A21}\u{62DF}\u{76D8}"
        #expect(zhWhy != oldZhWhy && zhWhy.contains(thisKeel) && zhWhy.contains(paper) && zhWhy.count <= 20, "\(zhWhy)")
    }
}
