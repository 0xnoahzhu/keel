import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// Whatever can be pressed lives as long as what it offers. Between the press and the release of a button a quote arrives and the
/// lock notes that somebody is there; a view that is made anew by either loses the click (`S1`, `S9` in `docs/dev/reviews/WALK-1.md`).
///
/// Goes through every kind of surface once. The order window, its review and the search panel are not among them yet: they build
/// their forms anew with every quote, which steps A24 and A26 change.
@Suite("Every control under a moving market")
@MainActor
struct ControlsUnderTheMarketTests {
    @Test("S1: no control of any surface is made anew while the market moves", arguments: [
        "shell-offline-banner", "portfolio-orders", "portfolio-cancel-order", "portfolio-position-menu", "portfolio-columns",
        "portfolio-modify-popover", "portfolio-with-option", "portfolio-gallery", "portfolio-whatif",
        "sidebar-list-sorted", "sidebar-list-popover", "sidebar-row-menu", "sidebar-add-symbol", "sidebar-drag-refused",
        "trade-manage-lists", "trade-interval-popover", "trade-replay-calendar", "trade-gallery-menu", "trade-book-and-tape",
        "options-chain", "options-contract-menu", "options-columns",
        "settings-general-strip", "settings-lockstocks-add", "settings-notifications",
        "bell-popover-undo", "bell-popover-move-level", "notifications-page-undo", "notifications-page-menu",
        "charts-grid-4up", "charts-tile-menu", "alert-window-price",
        "peek-stock-position", "peek-stock-more-menu", "peek-several-positions"
    ])
    func controlsLast(_ name: String) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let screen = try #require(SnapshotHarness.allCases.first { $0.name == name })
        let clock = TestClock()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock, seedCanonicalData: screen.hasDemoContent)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let window = MainWindowController(store: store, createLiveWindow: false)
        let context = SnapshotContext(store: store, windowController: window, clock: clock, temporaryDirectory: folder)
        window.workspaceRootView.frame = CGRect(origin: .zero, size: screen.size)
        try await screen.prepare(context)
        await store.flushBrokerEvents()
        await context.settle()

        // The first step may still bring what the screen asked for when it opened.
        await marketMoves(context)
        let before = pressable(in: window.workspaceRootView)
        #expect(!before.isEmpty)
        await marketMoves(context)
        window.noteWorkspaceUserActivity()
        await marketMoves(context)

        let gone = before.filter { !$0.view.isDescendant(of: window.workspaceRootView) }.map(\.name)
        #expect(gone.isEmpty, "made anew: \(Set(gone).sorted().joined(separator: ", "))")
        await window.shutdown()
        await store.shutdown()
    }

    private func marketMoves(_ context: SnapshotContext) async {
        await context.store.stepSimulatedTick(count: 1)
        await context.store.flushBrokerEvents()
        await context.settle()
    }

    /// The views that can be seen and do something of their own with a press, each with its place.
    private func pressable(in root: NSView) -> [(view: NSView, name: String)] {
        let selector = #selector(NSResponder.mouseDown(with:))
        var found: [(NSView, String)] = []
        func search(_ view: NSView, in place: String) {
            guard !view.isHidden else { return }
            let kind = String(describing: type(of: view))
            if class_getMethodImplementation(type(of: view), selector) != class_getMethodImplementation(NSView.self, selector) {
                found.append((view, "\(kind) \"\(view.accessibilityLabel() ?? "")\" in \(place)"))
            }
            view.subviews.forEach { search($0, in: kind) }
        }
        search(root, in: "")
        return found
    }
}
