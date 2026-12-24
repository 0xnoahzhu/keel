import Foundation
import KeelDomain
@testable import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// `PLAN.md` `A96`, points 9 and 11: what is missing says why, and the time of the restart is the Gateway's own.
@Suite("A96: what is missing says why")
@MainActor
struct WhyItIsMissingTests {
    private typealias Market = OtherMarketChartsAndReplayTests
    private static let silent = BrokerError.gatewayError(code: 2_105, message: "HMDS data farm connection is broken:ushmds")
    private static let silence = "IBKR\u{2019}s history is not answering. Keel asks again."

    @Test("A volume profile that is switched on and does not come says so on the chart, and the word goes when it comes")
    func volumeProfile() async throws {
        try await Market.withStore { fixture in
            let store = fixture.store
            await fixture.broker.setRefusal(Self.silent, for: .volumeProfile)
            store.setTradeChartVisible(Market.box)
            _ = await store.tradeChartViewModel(box: Market.box)
            await store.market.settled()
            #expect(await store.tradeChartViewModel(box: Market.box).volumeProfileNote == nil, "Nobody asked for one.")

            await store.setVolumeProfileVisible(true)
            // The page says so with every update.
            store.setTradeChartVisible(Market.box)
            await store.market.settled()
            let missing = await store.tradeChartViewModel(box: Market.box)
            #expect(missing.volumeProfile == nil && !missing.bars.isEmpty)
            #expect(missing.volumeProfileNote == "No volume profile: \(Self.silence)")

            await fixture.broker.setRefusal(nil, for: .volumeProfile)
            fixture.clock.advance(by: .seconds(16))
            let contract = try #require(store.equityOrIndexContract(forSymbol: "ZZTA"))
            for _ in 0..<200 where !store.market.volumeByPrice(contract, regularHoursOnly: true).isReady {
                await store.market.settled()
                try await Task.sleep(for: .milliseconds(5))
            }
            let there = await store.tradeChartViewModel(box: Market.box)
            #expect(there.volumeProfileNote == nil)
            #expect(there.volumeProfile != nil)
        }
    }

    @Test("Without a history of its volatility the chain has no IV rank and says why")
    func rank() async throws {
        try await Market.withStore { fixture in
            let store = fixture.store
            let contract = try #require(store.equityOrIndexContract(forSymbol: "ZZTA"))
            await fixture.broker.setRefusal(Self.silent, for: .volatilitySeries)
            store.market.setNeeds([.volatility(contract, kind: .implied, lastDays: 252)], for: .optionChain)
            await store.market.settled()
            let environment = store.chainEnvironment(for: contract)
            #expect(!environment.isVolatilityRanked)
            #expect(environment.volatilityRefusal == Self.silence)
        }
    }

    @Test("The restart stands there as the Gateway gives it, without a time zone, in both languages", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func restart(_ language: AppLanguageChoice) async throws {
        try await TradingStoreFixture.run(likeGateway: true) { store, _ in
            try await store.changeSetting(.language(language))
            let model = SettingsViewModel(store: store)
            model.choosePane(.connection)
            @MainActor func row() -> SettingsRow? {
                model.sections.flatMap { section -> [SettingsRow] in
                    if case .rows(let rows) = section.content { rows } else { [] }
                }.first { $0.id == "gateway.restart" }
            }
            let broker = try #require(store.broker as? SimulatedBroker)
            await broker.say([.gatewayInfoUpdated(GatewayInfoSnapshot(nightlyRestartMinuteET: 360, nightlyRestartLabel: "6:00 AM"))])
            await store.flushBrokerEvents()
            #expect(row()?.control == .info("6:00 AM"))
            #expect(row()?.help?.contains("6:00 AM") == true)
            #expect(row()?.help?.contains("ET") == false)
        }
    }
}
