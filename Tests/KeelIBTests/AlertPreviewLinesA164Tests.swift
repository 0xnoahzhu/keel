import Foundation
import Testing
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import KeelWire

@Suite("A164: Alert preview market data lines at the mock gateway", .timeLimit(.minutes(2)))
@MainActor
struct AlertPreviewLinesA164Tests {
    @Test("Alert preview uses no more live lines than symbol preview and returns them on close at the mock gateway")
    func alertPreviewLinesCountedAtMock() async throws {
        let scenario = WireScenarioBuilder.paperDay()
        let rig = await BrokerRig(scenario)
        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock, firstStart: .empty)
        defer {
            Task {
                await store.shutdown()
                await rig.gateway.shutDown()
                try? FileManager.default.removeItem(at: root)
            }
        }
        try await store.start()
        await store.market.settled()

        // Use a paused alert on a stock not held or active on Trade, so Peek alone owns opening & closing its gateway lines.
        let amd = try Contract.stock("AMD")
        let rule = try AlertRule(
            id: "a164-mock-amd",
            subject: .symbol(amd),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(160.0)]),
            summaryText: "AMD rises above 160.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: false,
            createdAt: rig.clock.now,
            chartLevelPrice: 160.0
        )
        try await store.addOrReplaceAlertRule(rule)
        await store.market.settled()

        let baselineGatewayLines = Set(await rig.gateway.openLines)

        // 1. Baseline: symbol preview of AMD
        store.setSelection(.symbol("AMD"))
        store.openPeek()
        await store.settlePeek()
        let symbolQuoteNeeds = store.market.needs(for: .peek).filter {
            if case .quote = $0 { return true }
            return false
        }.count
        let symbolLiveBarNeeds = store.market.needs(for: .peek).filter {
            if case .bars(let key, _) = $0 { return key.isLive }
            return false
        }.count
        let symbolGatewayAdded = Set(await rig.gateway.openLines).subtracting(baselineGatewayLines)

        store.closePeek()
        store.updatePeekMarketNeeds(isVisible: false)
        try await rig.until("symbol preview lines returned at mock gateway") {
            Set(await rig.gateway.openLines) == baselineGatewayLines
        }
        #expect(store.market.needs(for: .peek).isEmpty)

        // 2. Alert preview of AMD: no more lines than symbol preview at both MarketHub and MockGateway
        store.setSelection(.alert(id: rule.id))
        store.openPeek()
        await store.settlePeek()
        #expect(store.peekPanelViewModel().kind == .alert)
        #expect(store.peekPanelViewModel().titleBar.kindLabel == "Alert")
        let alertQuoteNeeds = store.market.needs(for: .peek).filter {
            if case .quote = $0 { return true }
            return false
        }.count
        let alertLiveBarNeeds = store.market.needs(for: .peek).filter {
            if case .bars(let key, _) = $0 { return key.isLive }
            return false
        }.count
        let alertGatewayAdded = Set(await rig.gateway.openLines).subtracting(baselineGatewayLines)

        #expect(alertQuoteNeeds <= symbolQuoteNeeds)
        #expect(alertLiveBarNeeds <= symbolLiveBarNeeds)
        #expect(alertGatewayAdded.count <= symbolGatewayAdded.count)

        // 3. Close returns every line at the mock gateway
        store.closePeek()
        store.updatePeekMarketNeeds(isVisible: false)
        try await rig.until("alert preview lines returned at mock gateway") {
            Set(await rig.gateway.openLines) == baselineGatewayLines
        }
        #expect(store.market.needs(for: .peek).isEmpty)

        // 4. Account alert asks for zero market data lines
        let accountRule = try AlertRule(
            id: "a164-mock-acct",
            subject: .account,
            condition: AlertCondition(kind: .marginCushionBelow, parameters: [.value: .number(25.0)]),
            summaryText: "Margin cushion falls below 25%",
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: false,
            createdAt: rig.clock.now
        )
        try await store.addOrReplaceAlertRule(accountRule)
        store.setSelection(.alert(id: accountRule.id))
        store.openPeek()
        await store.settlePeek()
        #expect(store.peekPanelViewModel().kind == .alert)
        #expect(store.market.needs(for: .peek).isEmpty)
        #expect(Set(await rig.gateway.openLines) == baselineGatewayLines)

        store.closePeek()
        store.updatePeekMarketNeeds(isVisible: false)
        await store.market.settled()
        #expect(await rig.gateway.wireFaults == [])
    }
}
