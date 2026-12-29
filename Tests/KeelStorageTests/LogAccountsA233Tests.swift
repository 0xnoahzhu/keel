import Foundation
import Testing
@testable import KeelStorage

/// A233 (finding 9): `LogAccounts.looksInvented` hides every account-number-shaped IBKR value
/// (`U`, `DU`, `F`, `DF` with 5+ digits, whatever its numeric value), keeping only listed invented
/// test numbers as they are while preserving idempotent cleaning of already-issued aliases.
@Suite("A233: log account redaction for low numeric values")
struct LogAccountsA233Tests {
    private func makeCleaner(_ bench: LogBench) -> LogCleaner {
        LogCleaner(accountsFile: bench.root.appending(path: "data/log-accounts.json"), homeDirectory: bench.home)
    }

    @Test("looksInvented keeps only listed invented test numbers and rejects all other IBKR-shaped values including < 1000")
    func looksInventedOnlyListedTestNumbers() {
        #expect(LogAccounts.looksInvented("DU0000000"))

        let realShapedValues = [
            // 7-digit values < 1000 (previously leaked!)
            "U0000000", "U0000001", "U0000042", "U0000" + "999",
            "DU0000001", "DU0000042", "DU0000" + "999",
            "F0000000", "F0000001", "F0000042", "F0000" + "999",
            "DF0000000", "DF0000001", "DF0000042", "DF0000" + "999",
            // 5, 6, 8, and 11 digits across prefixes
            "U00001", "DU00001", "F00001", "DF00001",
            "U000099", "DU000099", "F000099", "DF000099",
            "U00000042", "DU00000042", "F00000042", "DF00000042",
            "U00000000042", "DU00000000042"
        ]
        for value in realShapedValues {
            #expect(!LogAccounts.looksInvented(value), "Must not treat \(value) as invented")
        }
    }

    @Test("LogCleaner redacts low-value and 5+-digit U, DU, F, DF account numbers and stays idempotent")
    func cleanerRedactsLowAndVariedLengthAccounts() throws {
        let lowAccounts = [
            "U0000000", "U0000001", "U0000042", "U0000" + "999",
            "DU0000001", "DU0000042", "DU0000" + "999",
            "F0000000", "F0000042", "F0000" + "999",
            "DF0000000", "DF0000042", "DF0000" + "999",
            "U00001", "DU00001", "F00001", "DF00001",
            "U00000042", "DU00000042", "F00000042", "DF00000042",
            "U00000000042"
        ]

        for account in lowAccounts {
            let bench = try LogBench()
            let cleaner = makeCleaner(bench)
            let cleaned = cleaner.cleaned("Account \(account) logged")
            #expect(!cleaned.contains(account), "\(account) leaked into log: \(cleaned)")
            // Cleaning an already-cleaned string a second time must be idempotent, even across a reload.
            #expect(cleaner.cleaned(cleaned) == cleaned)
            #expect(makeCleaner(bench).cleaned(cleaned) == cleaned)
        }

        // Even after DU0000000 has been seen, DU0000001 is still redacted rather than left as DU0000001.
        let bench = try LogBench()
        let cleaner = makeCleaner(bench)
        #expect(cleaner.cleaned("DU0000000") == "DU0000000")
        let afterSample = cleaner.cleaned("Account DU0000001")
        #expect(!afterSample.contains("DU0000001"), "DU0000001 leaked after DU0000000: \(afterSample)")
        #expect(cleaner.cleaned(afterSample) == afterSample)
    }
}
