import Foundation
import KeelDomain
import KeelStorage

/// Where the market of this run reads and writes what belongs to it alone (`PLAN.md` `H03`). Nobody asks `KeelStore.diskStore` for one of
/// these: that is the folder of Keel, with what both markets share.
struct MarketDisk: Sendable {
    /// The alerts and until when they were watched: kept from one start to the next.
    let alerts: DiskStore
    /// The accounts, the orders without an answer, the candles of the lock and the other caches. In the simulated market they go with every
    /// start.
    let passing: DiskStore
}

extension KeelStore {
    /// The simulated market keeps its alerts in a place of its own; those in the folder of Keel are real, and nothing here measures them.
    var hasAlertsOfItsOwn: Bool { marketDisk.alerts !== diskStore }

    /// Before anything is read: what an earlier Keel left in one folder goes to the market it came from. A test that opens the simulated
    /// market without a folder of its own keeps one folder.
    func keepMarketsApart() async {
        guard hasAlertsOfItsOwn || simulationControl == nil else { return }
        do {
            try await diskStore.keepMarketsApart()
            marketsProblem = nil
        } catch {
            marketsProblem = error
        }
    }

    /// With IB Gateway nothing is connected while alerts of the simulated market still lie where its own belong. Another attempt tries the
    /// disk again. `nil` when the way is free.
    func whatKeepsFromGateway() async -> StorageError? {
        guard simulationControl == nil, marketsProblem != nil else { return nil }
        await keepMarketsApart()
        return marketsProblem
    }

    /// The first connection of Keel to IB Gateway: one line says where the alerts are.
    func tellOfSimulatedAlerts() async {
        guard simulationControl == nil, await diskStore.shouldTellOfSimulatedAlerts() else { return }
        accountDesk.tellsOfSimulatedAlerts = true
    }

    var simulatedAlertsBanner: ConnectionBannerState? {
        guard connectionState.isConnected, accountDesk.tellsOfSimulatedAlerts else { return nil }
        return .accountChanged(
            title: localizer.string("markets.alerts.title"), body: localizer.string("markets.alerts.text"), dismissButtonTitle: phraseBook.dismiss
        )
    }

    /// Why IB Gateway is not even asked.
    var marketsBanner: ConnectionBannerState? {
        guard simulationControl == nil, let marketsProblem, isAwaitingFirstConnection else { return nil }
        var reason = ""
        if case .ioFailure(_, let detail) = marketsProblem { reason = detail }
        return .lost(
            sinceTimeText: "", attempt: 1, title: localizer.string("start.notConnected"),
            body: localizer.format("markets.disk.text", reason), attemptSubtitle: "",
            reconnectButtonTitle: localizer.string("start.connect"), settingsButtonTitle: phraseBook.connectionSettings
        )
    }

    // MARK: - The Alerts of This Market

    func keptAlerts(of account: AccountNumber?) async throws(StorageError) -> [AlertRule] {
        try await savedAlerts(of: account) ?? firstStart.alerts.filter { !$0.belongsToAccount || account != nil }
    }

    private func savedAlerts(of account: AccountNumber?) async throws(StorageError) -> [AlertRule]? {
        if let saved = try await marketDisk.alerts.loadAlerts(for: account) { return saved }
        // The disk did not let them be moved: the simulated market reads them where they are.
        guard marketsProblem != nil, hasAlertsOfItsOwn else { return nil }
        return try await DiskStore(rootDirectory: diskStore.rootDirectory, clock: diskStore.clock).loadAlerts(for: account)
    }

    // MARK: - The History of an Account That the Gateway Does Not Name

    /// IB Gateway is not signed in to it: going there would end the connection, the prices and the watch over alerts, and find nothing.
    func canOnlyLook(at number: AccountNumber) -> Bool {
        guard simulationControl == nil, number != shownAccount, !accountDesk.offered.contains(where: { $0.number == number }) else { return false }
        return connectionState.isConnected || !accountDesk.seen.contains { $0.number == number }
    }

    /// The tab History with the statements of `number`; everything else stays with the account on show. `nil` goes back.
    public func lookAtHistory(of number: AccountNumber?) async {
        let act = LoggedAct(log, "look-at-history", ["account": number]); defer { act.end() }
        await tradeHistory.look(at: number)
        guard number != nil else { return }
        await navigate(to: .portfolio)
        selectPortfolioTab(.history)
    }
}
