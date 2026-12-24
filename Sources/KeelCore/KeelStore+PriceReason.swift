import Foundation
import KeelDomain

/// Why an instrument has no price of this moment (`PLAN.md` A94). The place of the price says it in a few words, and its help in a sentence.
enum PriceReason: Sendable, Hashable {
    /// 10197: another session of the login has the data.
    case takenByAnotherSession
    /// IBKR refuses the line.
    case refused(BrokerError)
    /// The price stands still, and nobody has said why.
    case standsStill

    static let subscriptionCodes: Set<Int> = [354, 10_089, 10_090, 10_091, 10_168, 10_186]
}

extension Localizer {
    /// For a tag beside the price.
    func words(_ reason: PriceReason) -> String {
        switch reason {
        case .takenByAnotherSession: string("price.why.otherSession")
        case .refused(.gatewayError(let code, _)) where PriceReason.subscriptionCodes.contains(code): string("price.why.notSubscribed")
        case .refused(.gatewayError(MarketHub.quoteLimitErrorCode, _)): string("price.why.noLine")
        case .refused(.gatewayError(-1, _)): string("price.why.askedAgain")
        case .refused(.gatewayError(let code, _)) where code > 0: format("price.why.refused", "\(code)")
        case .refused: string("price.why.none")
        case .standsStill: string("common.frozen")
        }
    }

    /// The whole sentence, for the help of the tag and for places with room.
    func sentence(_ reason: PriceReason, now: Date) -> String {
        switch reason {
        case .takenByAnotherSession: string("settings.data.farms.paused")
        case .refused(.gatewayError(let code, _)) where PriceReason.subscriptionCodes.contains(code):
            format("price.why.notSubscribed.help", "\(code)")
        case .refused(let error): refusalSentence(error, now: now)
        case .standsStill: string("common.frozenHelp")
        }
    }
}

extension Quote {
    /// Something of it can be read as a price. IB also sends a quote that has none.
    var hasPrice: Bool { last != nil || bid != nil || ask != nil }
}

extension KeelStore {
    /// `nil` while prices come, while the first ones are awaited, in a replay, and without a connection, which is said above the pages.
    func priceReason(for contract: Contract?) -> PriceReason? {
        guard let contract, connectionState.isConnected, !replayEngine.isReplaying else { return nil }
        if dataBudget.isPausedByCompetingSession { return .takenByAnotherSession }
        let quote = quote(for: contract)
        let isStanding = quote?.feedKind.isFrozen == true
        guard isStanding || quote?.hasPrice != true else { return nil }
        if let error = market.quoteRefusal(contractId: contract.id) { return .refused(error) }
        if case .refused(let error) = market.quote(contract) { return .refused(error) }
        return isStanding && quote?.hasPrice == true ? .standsStill : nil
    }

    /// For the head of the preview: the same reasons as on Trade, by the symbols it asked prices of.
    func peekPriceReasons(of data: PeekMarketData) -> [String: PriceReason] {
        Dictionary(uniqueKeysWithValues: data.quotedSymbols.compactMap { symbol in
            priceReason(for: knownContract(forSymbol: symbol)).map { (symbol, $0) }
        })
    }
}
