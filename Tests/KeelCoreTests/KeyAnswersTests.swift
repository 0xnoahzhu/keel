import Testing
@testable import KeelCore

/// Presses of keys are answered in the order in which they came, also when an answer takes a moment (`PLAN.md` A25).
@Suite("Answers to keys")
@MainActor
struct KeyAnswersTests {
    @Test("A press waits for the answer of the one before it, and what comes later waits behind it")
    func pressesWaitForEachOther() async {
        let answers = KeyAnswers()
        var log: [String] = []
        let (gate, open) = AsyncStream<Void>.makeStream()

        answers.press { log.append("first") }
        #expect(log == ["first"])

        answers.press {
            answers.answer {
                log.append("second begins")
                for await _ in gate { break }
                log.append("second ends")
            }
        }
        answers.press { answers.answer { log.append("third") } }
        answers.press { log.append("fourth") }
        for _ in 0..<20 { await Task.yield() }
        #expect(log == ["first", "second begins"])
        #expect(answers.isAnswering)

        open.yield()
        for _ in 0..<2000 where answers.isAnswering { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(log == ["first", "second begins", "second ends", "third", "fourth"])
        #expect(!answers.isAnswering)
    }
}
