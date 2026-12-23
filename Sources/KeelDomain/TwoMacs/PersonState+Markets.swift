/// What a state of the time before the two markets loses (`PLAN.md` `H03`): everything in it was made in the simulated market.
extension PersonState {
    /// Without any alert, and without a mark that one was deleted: nobody deleted them, they are kept elsewhere.
    public func withoutAlerts() -> PersonState {
        var next = self
        next.alerts = StampedTable()
        return next
    }

    /// The stocks of the lock screen stay, with their stamps. The numbers that the simulated market made up for them go.
    public func withoutContractNumbers() -> PersonState {
        var next = self
        next.lockStocks = StampedTable(entries: lockStocks.entries.mapValues { entry in
            Stamped(entry.value?.withoutContractNumber, entry.stamp)
        })
        return next
    }
}

extension LockStock {
    public var withoutContractNumber: LockStock {
        LockStock(symbol: symbol, name: name, primaryExchange: primaryExchange, isETF: isETF)
    }
}
