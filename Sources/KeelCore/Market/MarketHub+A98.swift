import Foundation
import KeelDomain

// One truth for every quote: live, or standing since its last price, with the reason (`PLAN.md` `A98`).

/// What the hub knows beside the quotes themselves.
struct QuoteStandstills {
    /// The contracts whose price nothing has renewed since it stopped. Only a new price takes one out of here: neither a connection
    /// that is back nor a page that is opened again does.
    var contractIds: Set<String> = []
    /// Contracts whose stored price arrived already frozen, so `asOf` is only receipt time rather than trade time (`A180`).
    var arrivedFrozenContractIds: Set<String> = []
    var brokenFarms: [BrokerDataFarmStatus] = []
    /// Another session on the login has the data (`10197`).
    var isDataTaken = false
    /// Without a connection: it is IBKR that is away, and not IB Gateway.
    var areServersAway = false
}

extension MarketHub {
    /// Since when and why the price of this contract stands still; `nil` when a line keeps it up to date, or when there is no price.
    public func standing(contractId: String) -> QuoteStanding? {
        guard case .ready(let quote, let asOf)? = quotesByContractId[contractId] else { return nil }
        guard !connectionState.isConnected || standstills.contractIds.contains(contractId) || quote.feedKind.isFrozen else { return nil }
        let since: Date? = if !quote.hasPrice {
            nil
        } else if standstills.arrivedFrozenContractIds.contains(contractId) {
            kindOfContract(contractId) == .option || Contract.isOptionId(contractId) ? nil : quote.lastTradeTimestamp
        } else {
            asOf
        }
        return QuoteStanding(since: since, reason: reasonOfStanding(contractId))
    }

    /// The quote with its mark.
    func marked(_ quote: Quote, contractId: String) -> Quote {
        standing(contractId: contractId).map(quote.standing) ?? quote
    }

    private func reasonOfStanding(_ contractId: String) -> QuoteStanding.Reason {
        let kind = kindOfContract(contractId)
        return if !connectionState.isConnected { standstills.areServersAway ? .servers : .connection }
        else if standstills.isDataTaken { .otherSession }
        else if standstills.brokenFarms.contains(where: { $0.sendsPrices(of: kind) }) { .farm }
        else if contractIdsWithoutLine[.quote]?.contains(contractId) == true { .noLine }
        else { .notYet }
    }

    private func kindOfContract(_ contractId: String) -> AssetKind {
        symbolDirectory.knownContract(id: contractId)?.kind ?? (contractId.hasPrefix("option") ? .option : .stock)
    }

    /// The cause has changed: every leg of a chain that stands still names the one of now. One that is gone would be untrue.
    func renewReasonsInChains() {
        let common: QuoteStanding.Reason = if !connectionState.isConnected { standstills.areServersAway ? .servers : .connection }
        else if standstills.isDataTaken { .otherSession }
        else if standstills.brokenFarms.contains(where: { $0.sendsPrices(of: .option) }) { .farm }
        else { .notYet }
        func renewed(_ leg: OptionChainQuote) -> OptionChainQuote {
            leg.standstill.map { leg.standing(since: $0.since, because: common) } ?? leg
        }
        for (key, reading) in chainReadings {
            guard case .ready(let snapshot, let asOf) = reading else { continue }
            chainReadings[key] = .ready(snapshot.mapLegs(renewed), asOf: asOf)
        }
        if common == .notYet { contractIdsWithoutLine[.quote]?.forEach(renewReasonOfLeg) }
    }

    /// The line of an option was taken away or came back, perhaps before its first price: the quote of its chain names the reason too.
    func renewReasonOfLeg(_ contractId: String) {
        guard let contract = symbolDirectory.knownContract(id: contractId), let option = contract.option else { return }
        let key = OptionChainKey(symbol: contract.symbol, expiry: option.expiry)
        guard case .ready(let snapshot, let asOf)? = chainReadings[key],
              let leg = snapshot.chain.quote(strike: option.strike, right: option.right),
              let standstill = leg.standstill, standstill.reason != reasonOfStanding(contractId) else { return }
        let reason = reasonOfStanding(contractId)
        chainReadings[key] = .ready(
            snapshot.mapLegs(strike: option.strike, right: option.right) { $0.standing(since: standstill.since, because: reason) }, asOf: asOf
        )
    }

    /// A quote has come. Whether it says a new price; otherwise the one of before stays and stands.
    func isNewPrice(_ quote: Quote, contractId: String) -> Bool {
        let before = quotesByContractId[contractId]?.value
        if quote.feedKind.isFrozen || quote.leavesPrice(of: before) {
            standstills.contractIds.insert(contractId)
            if quote.feedKind.isFrozen
                && (before == nil || before?.last != quote.last || before?.bid != quote.bid || before?.ask != quote.ask || before?.greeks?.underlyingPrice != quote.greeks?.underlyingPrice) {
                standstills.arrivedFrozenContractIds.insert(contractId)
            }
            return false
        }
        standstills.contractIds.remove(contractId)
        standstills.arrivedFrozenContractIds.remove(contractId)
        return true
    }

    func quotesStandStill(_ contractIds: some Sequence<String>) {
        for id in contractIds where quotesByContractId[id]?.value != nil {
            standstills.contractIds.insert(id)
            legStandsStill(contractId: id)
        }
    }

    /// Farms that broke or came back, and whether another session has the data.
    func priceSourcesChanged(_ info: GatewayInfoSnapshot) {
        let broken = info.farms.filter { $0.connectivity == .broken && $0.sendsPrices }
        let new = broken.filter { farm in !standstills.brokenFarms.contains { $0.name == farm.name } }
        let isTaken = info.usEquitiesPermission == .competingSessionPaused
        let isTakenNow = isTaken && !standstills.isDataTaken
        let isGivenBack = !isTaken && standstills.isDataTaken
        guard standstills.brokenFarms != broken || standstills.isDataTaken != isTaken else { return }
        standstills.brokenFarms = broken
        standstills.isDataTaken = isTaken
        guard connectionState.isConnected else { return }
        quotesStandStill(quotesByContractId.keys.filter { id in
            let kind = kindOfContract(id)
            return isTakenNow || new.contains { $0.sendsPrices(of: kind) }
        })
        renewReasonsInChains()
        if isGivenBack { pricesAreNoLongerTaken() }
        notifyChanged()
    }

    /// The books of before an outage are gone with it: each is empty until its first row.
    func forgetBooksOfBefore() {
        for (id, reading) in booksByContractId where reading.value != nil { booksByContractId[id] = .waiting }
    }
}
