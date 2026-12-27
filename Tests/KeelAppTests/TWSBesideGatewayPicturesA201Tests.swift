// Texts in Simplified Chinese are taken from the catalog: the repository holds them only in the *.lproj files.
import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
import KeelStorage
@testable import KeelUI

/// The pictures `a201-*` (`A201`): Settings with Connection and Data Budget, a refused connection, and Trade with its book and time and
/// sales, in both languages, in the usual and in the narrowest window, light and dark. No changed text is cut.
@Suite("A201: the changed words in their places", .serialized)
@MainActor
struct TWSBesideGatewayPicturesA201Tests {
    /// Every text that `A201` changed.
    private static let changedKeys = [
        "account.changed.title", "account.changed.titleMore", "account.help.live", "account.help.notConnected", "account.help.paper",
        "account.unreachable.title", "alertwin.footer", "cards.candles.offline", "common.frozenHelp", "gateway.fact.clientNumberInUse",
        "gateway.fact.endedAtOnce", "gateway.fact.localNetwork", "gateway.fact.namedNoAccount", "gateway.fact.noAnswer",
        "gateway.fact.notPaper", "gateway.fact.refused", "gateway.fact.serversAway", "gateway.fact.tooOld",
        "gateway.problem.clientNumberInUse", "gateway.problem.clientNumberInUse.here", "gateway.problem.endedAtOnce",
        "gateway.problem.namedNoAccount", "gateway.problem.noAnswer", "gateway.problem.notPaper", "gateway.problem.refused",
        "gateway.problem.refused.here", "gateway.problem.serversAway", "gateway.problem.tooOld", "gateway.typeAddress",
        "history.otherAccount", "history.otherAccount.notConnected", "history.tile.held.otherAccount", "lock.reset.text",
        "mac.export.what", "market.askedAgain", "market.fact.addressInUse", "market.fact.addressNeeds", "market.fact.askedAgain",
        "market.fact.notLoggedOn", "market.notConnected", "market.refused", "market.refusedWithCode", "market.serversAway",
        "markets.disk.text", "markets.import.alerts", "menu.item.reconnect", "notKnown.fact.orders", "notKnown.fact.positions",
        "notKnown.orders.close", "notKnown.orders.exercise", "notKnown.orders.silentClose", "notKnown.orders.silentExercise",
        "notKnown.orders.stop", "notKnown.positions", "notice.account.text", "notice.connection.noAddress",
        "notice.connection.why.endedAtOnce", "notice.connection.why.namedNoAccount", "notice.connection.why.noAnswer",
        "notice.connection.why.refused", "notice.connection.why.tooOld", "notifications.alerts.frozen", "notifications.fact.exerciseLeft",
        "notifications.fact.live.restartDone", "notifications.fact.sample.lostLead", "notifications.fact.sample.lostTitle",
        "notifications.fact.sample.restart", "notifications.fact.sample.restartLead", "notifications.fact.time",
        "notifications.otherAccount.text", "notifications.step.restarted", "notifications.step.sent", "notifications.step.waiting",
        "notifications.text.lost", "notifications.text.lostFor", "notifications.text.lostTimes", "notifications.text.restarted",
        "options.figure.help.powerEstimate", "options.figure.help.powerPreview", "options.help.frozen", "options.help.serversAway",
        "options.margin.help", "options.margin.needsGateway", "outage.notReached", "outage.serversAway", "outage.step.back", "outage.step.lost",
        "peek.fact.s.headlines", "peek.fact.x.fromGateway", "peek.notice.short.restarted", "phrase.gateDisconnected",
        "phrase.gateServersAway", "phrase.gateViewOnly", "phrase.ibGateway", "phrase.lostConnection", "phrase.viewOnlyBody",
        "portfolio.column.beta.help", "portfolio.filledTip", "portfolio.gallery.tipSource", "portfolio.ordersAwaited",
        "portfolio.ordersHidden", "portfolio.positionsAwaited", "review.fact.errorNoGatewayLive", "review.fact.errorNoGatewayPaper",
        "review.fact.noAnswer", "review.fact.notConnected", "review.fact.readOnly", "settings.aboutLock.text", "settings.budget.lines",
        "settings.budget.lines.help", "settings.budget.ticks", "settings.gateway.follows", "settings.gateway.host.help",
        "settings.gateway.port.help", "settings.gateway.readOnly.on.help", "settings.gateway.restart.help",
        "settings.gateway.restart.help.asGiven", "settings.gateway.unread.help", "settings.group.gateway",
        "settings.lock.offline", "settings.notify.sys", "standing.reason.connection", "standing.reason.servers", "start.alertsWait",
        "start.connecting", "start.noAnswer", "start.portfolio.text", "start.serversAway", "strip.frozenTooltip", "strip.noPrices.help",
        "strip.serversAwayTooltip", "ticket.fact.alwaysNeedsGateway", "ticket.mark.frozenHelp", "ticket.mark.serversAwayHelp",
        "ticket.ui.depthLines", "time.filledTip", "trade.frozenTip", "trade.serversAwayTip", "tradeDetail.depthLinesShared",
        "tradeDetail.fiveStreamsShared", "tradeDetail.refused.offline", "tradeDetail.refused.serversAway", "tradeDetail.tapeStreams",
        "tradeDetail.tip.depthLimit", "tradeDetail.tip.earnings", "tradeDetail.tip.workingOrder"
    ]

    /// A changed text as a pattern: what fills its gaps is any text.
    private static func patterns(_ localizer: Localizer) -> [Regex<AnyRegexOutput>] {
        changedKeys.compactMap { key in
            let text = localizer.string(key)
            let parts = text.split(separator: #/%(?:\d\$)?[@d]|\{[a-z]+\}/#, omittingEmptySubsequences: false).map { NSRegularExpression.escapedPattern(for: String($0)) }
            return try? Regex(parts.joined(separator: ".*"))
        }
    }

    private static let narrowest = CGSize(width: 960, height: 600)

    @Test("Connection, a refused connection, Data Budget and the book with time and sales: nothing changed is cut, in both languages and both sizes")
    func pictures() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let outDir = repoRoot.appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let known = Dictionary(SnapshotHarness.allCases.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let refused = SnapshotCase(name: "refused", gateway: .refuses(.gatewayProblem(.refused)), isLikeGateway: true) { ctx in
            ctx.store.openSettings(pane: .connection)
        }
        let cases: [(String, SnapshotCase)] = [
            ("settings-connection", try #require(known["settings-connection"])), ("settings-connection-refused", refused),
            ("settings-connection-budget", try #require(known["settings-connection-budget"])),
            ("trade-book-and-tape", try #require(known["trade-book-and-tape"]))
        ]
        for (code, language, localizer) in [("en", AppLanguageChoice.english, Localizer(language: .english)),
                                            ("zh", AppLanguageChoice.simplifiedChinese, Localizer(language: .simplifiedChinese))] {
            let changed = Self.patterns(localizer)
            for (name, base) in cases {
                for (sizeName, size) in [("", KeelMetrics.windowDefaultSize), ("-narrow", Self.narrowest)] {
                    let picture = "a201-\(name)\(sizeName)-\(code)"
                    let record = try await SnapshotHarness.renderSingleCase(
                        SnapshotCase(
                            name: picture, size: size, hasDemoContent: base.hasDemoContent, longExpiry: base.longExpiry, gateway: base.gateway,
                            isLikeGateway: base.isLikeGateway, hasAddress: base.hasAddress, keepsMarketsApart: base.keepsMarketsApart, prepare: base.prepare
                        ),
                        outputDirectory: outDir, language: language
                    )
                    let cut = record.drawnTexts.filter(\.isCutOff).map(\.text)
                    let cutChanged = cut.filter { text in changed.contains { text.wholeMatch(of: $0) != nil } }
                    #expect(cutChanged.isEmpty, "\(picture): \(cutChanged)")
                    #expect(record.brightnessDelta >= 20, "\(picture)")
                    let said = record.drawnTexts.map(\.text) + record.spokenTexts
                    #expect(!said.contains { $0.contains("shared with TWS") || $0.contains("IB Gateway") && !$0.contains("TWS") }, "\(picture)")
                    if name == "settings-connection" {
                        #expect(said.contains(localizer.string("settings.gateway.port.help")), "\(picture)")
                        #expect(said.contains(localizer.string("settings.gateway.host.help")), "\(picture)")
                    }
                    if name == "settings-connection-refused" {
                        #expect(said.contains { $0.contains(localizer.string("gateway.problem.refused.here")) || $0.contains(localizer.string("gateway.problem.refused")) }, "\(picture): \(said.filter { $0.contains("TWS") })")
                    }
                }
            }
        }
    }
    @Test("The notice of a connection that did not come says its reason whole, for each reason with a new text", arguments: [
        GatewayProblem.refused, .noAnswer, .endedAtOnce, .namedNoAccount, .tooOld
    ])
    func reasonsInTheNotice(_ problem: GatewayProblem) async throws {
        let outDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        for (code, language, localizer) in [("en", AppLanguageChoice.english, Localizer(language: .english)),
                                            ("zh", AppLanguageChoice.simplifiedChinese, Localizer(language: .simplifiedChinese))] {
            let picture = "a201-notice-\(problem)-\(code)"
            let record = try await SnapshotHarness.renderSingleCase(
                SnapshotCase(name: picture, size: Self.narrowest, gateway: .refuses(.gatewayProblem(problem)), isLikeGateway: true),
                outputDirectory: outDir, language: language
            )
            let reason = localizer.string("notice.connection.why.\(problem)")
            let drawn = record.drawnTexts.filter { $0.text == reason }
            #expect(!drawn.isEmpty && drawn.allSatisfy { !$0.isCutOff }, "\(picture): \(reason)")
        }
    }
}
