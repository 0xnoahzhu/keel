import Foundation
import KeelDomain

/// What a chart knows about its symbol without the sample: contract, name and hours out of the hub (`PLAN.md` A17).
extension MarketHub {
    /// The hours of `contract`: those of its contract details, with the real sessions of the past days IB named.
    func schedule(for contract: Contract) -> SessionSchedule {
        var base = facts(contract).value?.schedule ?? contract.sessionSchedule()
        if contract.kind == .index, base.profile == .regularHoursOnly {
            let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
            if case .hasExtended(let day, let preOpen, let extClose) = indexExtendedHoursByContractId[contract.id], day == today {
                let regOpen = base.defaultRegularOpenMinute
                let regClose = base.defaultRegularCloseMinute
                base = SessionSchedule(
                    profile: .extendedOptions,
                    hasEarlySession: false,
                    defaultPreMarketOpenMinute: preOpen.map { min($0, regOpen) } ?? regOpen,
                    defaultPreMarketCloseMinute: regOpen,
                    defaultRegularOpenMinute: regOpen,
                    defaultRegularCloseMinute: regClose,
                    defaultExtendedCloseMinute: extClose.map { max($0, regClose) } ?? regClose
                )
            }
        }
        return base.applyingPastSessions(pastSessions(contract).value)
    }
}

extension KeelStore {
    /// The stock, ETF or index behind `symbol`; one that nobody has named yet is asked for as a US stock.
    public func chartContract(forSymbol symbol: String) -> Contract? {
        market.knownContract(symbol)
            ?? equityOrIndexContract(forSymbol: symbol)
            ?? (try? market.symbolDirectory.makeMetadataProbeContract(forSymbol: symbol).get())
    }

    func chartSchedule(for contract: Contract) -> SessionSchedule {
        market.schedule(for: contract)
    }

    public func chartSchedule(forSymbol symbol: String) -> SessionSchedule {
        chartContract(forSymbol: symbol).map(chartSchedule(for:)) ?? .usEquities
    }

    /// The name of the company, fund or index; empty until IB has given it.
    func chartName(forSymbol symbol: String) -> String {
        let contract = chartContract(forSymbol: symbol)
        return contract?.name ?? contract.flatMap { market.facts($0).value?.contract.name } ?? ""
    }
}
