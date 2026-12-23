import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain

@Suite("The number of an account (A49)")
struct AccountNumberTests {
    @Test("Paper numbers begin with D; everything else is live")
    func mode() {
        #expect(AccountNumber(written: "DU0000001").mode == .paper)
        #expect(AccountNumber(written: "DF0000001").mode == .paper)
        #expect(AccountNumber(written: "U0000001").mode == .live)
    }

    @Test("What stands on screen and in a message never gives the number away")
    func masked() {
        let number: AccountNumber = "DU1234567"
        #expect(number.masked == "DU\u{2022}\u{2022}\u{2022}4567")
        #expect("\(number)" == number.masked)
        // Too short to keep anything back.
        #expect(("U0042" as AccountNumber).masked == "U\u{2022}\u{2022}\u{2022}")
    }

    @Test("In the words of IBKR every number of an account is masked, and nothing else (G04)")
    func maskedInWords() {
        let dots = "\u{2022}\u{2022}\u{2022}"
        #expect(AccountNumber.masked(in: "No trading permission for account DU1234567.") == "No trading permission for account DU\(dots)4567.")
        #expect(AccountNumber.masked(in: "U7654321 and DF1234567 (201)") == "U\(dots)4321 and DF\(dots)4567 (201)")
        let other = "SPX261218C05000 at 6012.50, order 1234567, F 100, USD 2500000"
        #expect(AccountNumber.masked(in: other) == other)
    }

    @Test("A number has to look like one", arguments: ["", "   ", "DU 0000", "../DU0000000", "-", String(repeating: "1", count: 33)])
    func refused(_ raw: String) {
        #expect(throws: DomainScopeError.self) { try AccountNumber(raw) }
    }

    @Test("On the disk it is plain text, also as the key of a dictionary; a damaged one is refused")
    func coding() throws {
        let amounts: [AccountNumber: Double] = ["DU0000000": 750, "U0000001": 1200]
        let data = try JSONEncoder().encode(amounts)
        let plain = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Double])
        #expect(plain == ["DU0000000": 750, "U0000001": 1200])
        #expect(try JSONDecoder().decode([AccountNumber: Double].self, from: data) == amounts)
        #expect(throws: (any Error).self) { try JSONDecoder().decode([AccountNumber].self, from: Data(#"["not a number"]"#.utf8)) }
    }

    @Test("What belongs to everyone is always in sight, what belongs to an account only beside it, and never while none is known")
    func owners() {
        let (one, other): (AccountNumber, AccountNumber) = ("DU0000000", "U0000001")
        #expect(DataOwner.everyone.isVisible(in: nil) && DataOwner.everyone.isVisible(in: one))
        #expect(DataOwner.account(one).isVisible(in: one))
        #expect(!DataOwner.account(one).isVisible(in: other) && !DataOwner.account(one).isVisible(in: nil))
    }
}
