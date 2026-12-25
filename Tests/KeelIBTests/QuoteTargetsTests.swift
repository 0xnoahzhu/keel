import Testing
import KeelDomain
@testable import KeelIB
import KeelMock
import KeelTestSupport

/// Every message of a quote asks which lines it belongs to: they are found by the subscription, without a look at all the others.
@Suite("Which lines a quote belongs to", .timeLimit(.minutes(2)))
struct QuoteTargetsTests {
    @Test("Both names of a fund get its prices; a line that was given back gets none, and one that is opened again gets them again")
    func findsLines() async throws {
        let rig = try await BrokerRig.connected()
        let fund = try Contract.etf("SPY"), plain = try Contract.stock("SPY")
        /// What the plain look at all lines finds is what the index finds.
        func isRight(sourceLocation: SourceLocation = #_sourceLocation) async {
            let (byIndex, byLook) = await rig.broker.targetsBothWays()
            #expect(byIndex == byLook, sourceLocation: sourceLocation)
        }
        func ids(_ contract: Contract) async -> Set<String> { await rig.broker.linesBeside(contract.id) }

        await rig.broker.subscribeQuotes([fund, plain, BrokerRig.apple])
        try await rig.until("both names have one line") { await ids(fund) == [fund.id, plain.id] }
        #expect(await ids(BrokerRig.apple) == [BrokerRig.apple.id])
        await isRight()

        await rig.broker.unsubscribeQuotes([plain])
        try await rig.until("one name is gone") { await ids(fund) == [fund.id] }
        await isRight()

        await rig.broker.subscribeQuotes([plain])
        try await rig.until("it is back") { await ids(fund) == [fund.id, plain.id] }
        await isRight()

        await rig.broker.unsubscribeQuotes([fund, plain, BrokerRig.apple])
        try await rig.until("nothing is left") { await rig.broker.quoteLines.isEmpty }
        #expect(await rig.broker.quoteIdsByTarget.isEmpty)
        await isRight()
        await rig.end()
    }
}

private extension IBBroker {
    /// The lines with the same subscription as this one.
    func linesBeside(_ id: String) -> Set<String> { Set(quoteLines[id]?.target.map(quoteIds(of:)) ?? []) }

    func targetsBothWays() -> ([String: Set<String>], [String: Set<String>]) {
        var byIndex: [String: Set<String>] = [:], byLook: [String: Set<String>] = [:]
        for (id, line) in quoteLines {
            guard let target = line.target else { continue }
            byIndex[target.key] = Set(quoteIds(of: target))
            byLook[target.key, default: []].insert(id)
        }
        return (byIndex, byLook)
    }
}
