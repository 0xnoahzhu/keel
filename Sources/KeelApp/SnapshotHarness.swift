import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelUI

/// Execution context passed to each `SnapshotCase` during headless `--snapshot` rendering (`PLAN.md` §1.4 & "Working at the same time").
@MainActor
public struct SnapshotContext {
    public let store: KeelStore
    /// The simulated broker behind the store: a case may sign it in to other accounts.
    let broker: SimulatedBroker?
    public let windowController: MainWindowController
    public let clock: TestClock
    public let temporaryDirectory: URL

    public init(
        store: KeelStore,
        windowController: MainWindowController,
        clock: TestClock,
        temporaryDirectory: URL,
        broker: SimulatedBroker? = nil
    ) {
        self.store = store
        self.broker = broker
        self.windowController = windowController
        self.clock = clock
        self.temporaryDirectory = temporaryDirectory
    }

    /// Lets the market data that is on screen now arrive, for a case that goes on from what is drawn or loses the connection.
    public func settle() async {
        await SnapshotHarness.settle(windowController, store: store)
    }
}

/// A run that is like one with IB Gateway has its switches too; nothing stands behind them.
private struct GatewayOfPictures: BrokerGatewayControl {
    func setReadOnly(_ isOn: Bool) async {}
    func use(_ place: GatewayPlace) async throws {}
    func leaveConnection() async {}
    func setAutoReconnect(_ isOn: Bool) async {}
}

/// Declarative screen snapshot registered in `<Area>/<Area>Snapshots.swift`.
public struct SnapshotCase: Sendable {
    public let name: String
    public let size: CGSize
    /// Whether the store begins with the lists, alerts and notifications of the sample day, or as a first start does.
    public let hasDemoContent: Bool
    /// The test market with a long expiration, instead of the sample day alone.
    public let longExpiry: LongExpiry?
    /// How IB Gateway takes the start: the window is drawn as it stands before the first connection.
    public let gateway: SimulatedBroker.GatewayMishap?
    /// The store has no knobs of a simulated market, as with IB Gateway: what it shows belongs to the folder of Keel.
    public let isLikeGateway: Bool
    /// Somebody has typed where IB Gateway is; without it nothing connects (`A112`).
    public let hasAddress: Bool
    /// The simulated market keeps its alerts apart, as in the app.
    public let keepsMarketsApart: Bool
    public let prepare: @MainActor @Sendable (SnapshotContext) async throws -> Void

    public init(
        name: String,
        size: CGSize = KeelMetrics.windowDefaultSize,
        hasDemoContent: Bool = true,
        longExpiry: LongExpiry? = nil,
        gateway: SimulatedBroker.GatewayMishap? = nil,
        isLikeGateway: Bool = false,
        hasAddress: Bool = true,
        keepsMarketsApart: Bool = false,
        prepare: @escaping @MainActor @Sendable (SnapshotContext) async throws -> Void = { _ in }
    ) {
        self.name = name
        self.size = size
        self.hasDemoContent = hasDemoContent
        self.longExpiry = longExpiry
        self.gateway = gateway
        self.isLikeGateway = isLikeGateway
        self.hasAddress = hasAddress
        self.keepsMarketsApart = keepsMarketsApart
        self.prepare = prepare
    }
}

/// Rendered Light & Dark output record produced for a `SnapshotCase`.
public struct SnapshotRunRecord: Sendable, Hashable {
    public let name: String
    public let lightURL: URL
    public let darkURL: URL
    public let lightMetrics: RenderedImageMetrics
    public let darkMetrics: RenderedImageMetrics
    /// Every text the picture shows, for checks of the languages (`RULES.md` Rule 16).
    public let drawnTexts: Set<DrawnText>
    /// Labels, titles, help texts and placeholders of the views in the picture.
    public let spokenTexts: Set<String>
    public let accessibility: WorkspaceAccessibilityAuditReport

    public var brightnessDelta: Double {
        lightMetrics.meanBrightness - darkMetrics.meanBrightness
    }
}

/// Headless off-screen `1440 × 900` Light & Dark snapshot runner (`PLAN.md` §1.4, A01, "Working at the same time" item 4, `RULES.md` Rule 15).
///
/// Joins `static let cases` across all 10 `<Area>Snapshots` registries so parallel UI milestones (`A02`–`A10`) only edit their own file.
@MainActor
public enum SnapshotHarness {
    /// Combined snapshot registry across every UI area (`A01`–`A10`).
    public static var allCases: [SnapshotCase] {
        ShellSnapshots.cases
            + PortfolioSnapshots.cases
            + HistorySnapshots.cases
            + TradeSnapshots.cases
            + ChartsSnapshots.cases
            + PeekSnapshots.cases
            + TradingSnapshots.cases
            + OptionsSnapshots.cases
            + AlertsSnapshots.cases
            + WorkspaceSnapshots.cases
            + AnotherMacSnapshots.cases
            + SupportSnapshots.cases
            + ProblemSnapshots.cases
            + HoursSnapshots.cases
            + CardSnapshots.cases
    }

    /// The names asked for that no picture has.
    static func unknownNames(in names: Set<String>?) -> [String] {
        (names ?? []).subtracting(allCases.map(\.name)).sorted()
    }

    /// Renders every registered `SnapshotCase` (or those matching `filterNames`) in `.aqua` (`<name>-light.png`)
    /// and `.darkAqua` (`<name>-dark.png`) at 2x Retina into `outputDirectory` with zero windows, audio,
    /// Notification Center, or `~/Library` side effects (`RULES.md` Rule 15).
    @discardableResult
    public static func runAll(
        outputDirectory: URL,
        filterNames: Set<String>? = nil,
        language: AppLanguageChoice = .english,
        scale: CGFloat = 2.0
    ) async throws -> [SnapshotRunRecord] {
        OffscreenRenderer.prepareHeadlessApplication()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let selectedCases: [SnapshotCase]
        if let filterNames, !filterNames.isEmpty {
            selectedCases = allCases.filter { filterNames.contains($0.name) }
        } else {
            selectedCases = allCases
        }

        var records: [SnapshotRunRecord] = []
        records.reserveCapacity(selectedCases.count)

        for item in selectedCases {
            let record = try await renderSingleCase(
                item,
                outputDirectory: outputDirectory,
                language: language,
                scale: scale
            )
            records.append(record)
        }
        try writeTextList(of: records, to: outputDirectory.appendingPathComponent("texts.tsv"))
        return records
    }

    /// Writes what every picture says (`picture, where, whole or cut, text`), so that wording can be searched.
    private static func writeTextList(of records: [SnapshotRunRecord], to url: URL) throws {
        var lines: [String] = []
        for record in records {
            func add(_ place: String, _ state: String, _ text: String) {
                let oneLine = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
                lines.append([record.name, place, state, oneLine].joined(separator: "\t"))
            }
            for drawn in record.drawnTexts.sorted(by: { $0.text < $1.text }) {
                add("drawn", drawn.isCutOff ? "cut" : "whole", drawn.text)
            }
            for spoken in record.spokenTexts.sorted() {
                add("spoken", "whole", spoken)
            }
            for issue in record.accessibility.issues {
                add("issue", issue.kind.rawValue, "\(issue.viewClassName) \(issue.frameDescription) \(issue.detail)")
            }
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    }

    /// Draws, waits for the market data that what is drawn asked for, and draws again. One answer can raise the next
    /// question (a list names symbols, their quotes follow), so three rounds.
    public static func settle(_ windowController: MainWindowController, store: KeelStore) async {
        windowController.syncFromStore()
        for _ in 0..<3 {
            windowController.workspaceRootView.layoutSubtreeIfNeeded()
            await store.market.settled()
            windowController.syncFromStore()
        }
    }

    public static func renderSingleCase(
        _ snapshotCase: SnapshotCase,
        outputDirectory: URL,
        language: AppLanguageChoice = .english,
        textSize: TextSizeChoice = .default,
        scale: CGFloat = 2.0
    ) async throws -> SnapshotRunRecord {
        // A picture keeps its text size to itself: others may be drawn in between.
        try await KeelTypography.$textSizeScope.withValue(KeelTextSizeScope()) {
            try await render(snapshotCase, outputDirectory: outputDirectory, language: language, textSize: textSize, scale: scale)
        }
    }

    private static func render(
        _ snapshotCase: SnapshotCase,
        outputDirectory: URL,
        language: AppLanguageChoice,
        textSize: TextSizeChoice,
        scale: CGFloat
    ) async throws -> SnapshotRunRecord {
        OffscreenRenderer.prepareHeadlessApplication()

        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock, longExpiry: snapshotCase.longExpiry)
        let (store, tempDir) = try await KeelStore.makeIsolated(
            broker: broker,
            simulationControl: snapshotCase.isLikeGateway ? nil : broker,
            clock: clock,
            initialSettings: KeelSettings(language: language, textSize: textSize),
            firstStart: snapshotCase.hasDemoContent ? DemoContent.sampleDay : .empty,
            waitsForFirstAnswers: true,
            keepsMarketsApart: snapshotCase.keepsMarketsApart,
            gateway: snapshotCase.isLikeGateway
                ? GatewayRun(
                    choice: snapshotCase.hasAddress ? GatewayChoice(host: broker.host, port: 4_002, isReadOnly: false) : GatewayChoice(),
                    control: GatewayOfPictures()
                ) : GatewayRun()
        )
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        if let gateway = snapshotCase.gateway {
            await broker.meetConnections(with: gateway)
            await store.open()
            await store.connect()
        } else if !snapshotCase.hasAddress {
            await store.open()
        } else {
            try await store.start()
        }
        let windowController = MainWindowController(store: store, createLiveWindow: false)
        let context = SnapshotContext(
            store: store,
            windowController: windowController,
            clock: clock,
            temporaryDirectory: tempDir,
            broker: broker
        )

        do {
            try await snapshotCase.prepare(context)
            // A page asks for what it shows once it is laid out, and what has arrived may name the next thing to ask for.
            var needs: [MarketSurface: Set<MarketNeed>] = [:]
            for _ in 0..<6 {
                await store.flushBrokerEvents()
                windowController.syncFromStore()
                await store.market.settled()
                let asked = Dictionary(uniqueKeysWithValues: store.market.activeSurfaces.map { ($0, store.market.needs(for: $0)) })
                if asked == needs { break }
                needs = asked
            }
            await store.flushBrokerEvents()
            await settle(windowController, store: store)
            try await windowController.makeCardSheet?.standsForItsPicture()

            DrawnTextRecorder.start()
            defer { _ = DrawnTextRecorder.stop() }
            let rendered = try OffscreenRenderer.renderLightAndDark(
                view: windowController.workspaceRootView,
                size: snapshotCase.size,
                scale: scale,
                to: outputDirectory,
                name: snapshotCase.name
            )
            let drawnTexts = DrawnTextRecorder.stop()
            let rootView = windowController.workspaceRootView
            let spokenTexts = AppearanceAndAccessibilityApplier.spokenTexts(in: rootView)
            let accessibility = AppearanceAndAccessibilityApplier.auditWorkspaceAccessibilityAndGeometry(
                in: rootView,
                isLocked: store.isLocked
            )
            await windowController.shutdown()
            await store.shutdown()
            await Task.yield()
            return SnapshotRunRecord(
                name: snapshotCase.name,
                lightURL: rendered.lightURL,
                darkURL: rendered.darkURL,
                lightMetrics: rendered.lightMetrics,
                darkMetrics: rendered.darkMetrics,
                drawnTexts: drawnTexts,
                spokenTexts: spokenTexts,
                accessibility: accessibility
            )
        } catch {
            await windowController.shutdown()
            await store.shutdown()
            await Task.yield()
            throw error
        }
    }
}
