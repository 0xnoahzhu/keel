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
    public let windowController: MainWindowController
    public let clock: TestClock
    public let temporaryDirectory: URL

    public init(
        store: KeelStore,
        windowController: MainWindowController,
        clock: TestClock,
        temporaryDirectory: URL
    ) {
        self.store = store
        self.windowController = windowController
        self.clock = clock
        self.temporaryDirectory = temporaryDirectory
    }
}

/// Declarative screen snapshot registered in `<Area>/<Area>Snapshots.swift`.
public struct SnapshotCase: Sendable {
    public let name: String
    public let size: CGSize
    public let prepare: @MainActor @Sendable (SnapshotContext) async throws -> Void

    public init(
        name: String,
        size: CGSize = KeelMetrics.windowDefaultSize,
        prepare: @escaping @MainActor @Sendable (SnapshotContext) async throws -> Void = { _ in }
    ) {
        self.name = name
        self.size = size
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
            + TradeSnapshots.cases
            + ChartsSnapshots.cases
            + PeekSnapshots.cases
            + TradingSnapshots.cases
            + OptionsSnapshots.cases
            + AlertsSnapshots.cases
            + WorkspaceSnapshots.cases
            + SupportSnapshots.cases
    }

    /// Renders every registered `SnapshotCase` (or those matching `filterNames`) in `.aqua` (`<name>-light.png`)
    /// and `.darkAqua` (`<name>-dark.png`) at 2x Retina into `outputDirectory` with zero windows, audio, Keychain,
    /// Notification Center, or `~/Library` side effects (`RULES.md` Rule 15).
    @discardableResult
    public static func runAll(
        outputDirectory: URL,
        filterNames: Set<String>? = nil,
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
            let record = try await renderSingleCase(item, outputDirectory: outputDirectory, scale: scale)
            records.append(record)
        }
        return records
    }

    public static func renderSingleCase(
        _ snapshotCase: SnapshotCase,
        outputDirectory: URL,
        scale: CGFloat = 2.0
    ) async throws -> SnapshotRunRecord {
        OffscreenRenderer.prepareHeadlessApplication()

        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            effects: .silent(),
            seedCanonicalData: true
        )
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        try await store.start()
        let windowController = MainWindowController(store: store, createLiveWindow: false)
        let context = SnapshotContext(
            store: store,
            windowController: windowController,
            clock: clock,
            temporaryDirectory: tempDir
        )

        do {
            try await snapshotCase.prepare(context)
            await store.flushBrokerEvents()
            windowController.syncFromStore()

            let rendered = try OffscreenRenderer.renderLightAndDark(
                view: windowController.workspaceRootView,
                size: snapshotCase.size,
                scale: scale,
                to: outputDirectory,
                name: snapshotCase.name
            )
            await windowController.shutdown()
            await store.shutdown()
            await Task.yield()
            return SnapshotRunRecord(
                name: snapshotCase.name,
                lightURL: rendered.lightURL,
                darkURL: rendered.darkURL,
                lightMetrics: rendered.lightMetrics,
                darkMetrics: rendered.darkMetrics
            )
        } catch {
            await windowController.shutdown()
            await store.shutdown()
            await Task.yield()
            throw error
        }
    }
}
