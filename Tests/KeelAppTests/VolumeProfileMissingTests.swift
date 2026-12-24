import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// `PLAN.md` `A96`, point 9: a volume profile that is switched on and does not come says why on the chart as it is drawn.
@Suite("A96: the chart says why there is no volume profile")
@MainActor
struct VolumeProfileMissingTests {
    @Test("The reason stands on the chart, in both languages, and goes when the profile comes", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func reason(_ language: AppLanguageChoice) async throws {
        let workspace = try await WholeWorkspace()
        let store = workspace.store
        try await store.changeSetting(.language(language))
        await workspace.broker.setRefusal(.gatewayError(code: 2_105, message: "HMDS data farm connection is broken:ushmds"), for: .volumeProfile)
        let words = store.localizer
        let reason = words.format("chart.note.noVolumeProfile", words.string("market.historySilent"))
        let chart = workspace.window.tradePageViewController
        await workspace.settle()
        #expect(try !workspace.texts(in: chart.view).contains(reason))

        await store.setVolumeProfileVisible(true)
        await workspace.settle()
        #expect(try workspace.texts(in: chart.view).contains(reason))
        #expect(chart.chartCanvasView.model.volumeProfile == nil)

        await workspace.broker.setRefusal(nil, for: .volumeProfile)
        workspace.clock.advance(by: .seconds(16))
        for _ in 0..<50 where store.market.volumeByPrice(OtherMarketBroker.contract(for: "ZZTA"), regularHoursOnly: true).error != nil { await workspace.settle() }
        await workspace.settle()
        #expect(try !workspace.texts(in: chart.view).contains(reason))
        #expect(chart.chartCanvasView.model.volumeProfile?.caption == words.string("trade.vapLastFiveDaysIB"))
        await workspace.close()
    }
}
