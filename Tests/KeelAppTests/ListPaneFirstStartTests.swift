import AppKit
import KeelDomain
import KeelStorage
import KeelUI
import Testing

@testable import KeelApp
@testable import KeelCore

@Suite("A18: the list in the sidebar shows only what has arrived")
@MainActor
struct ListPaneFirstStartTests {
    /// The texts the list draws.
    private func drawnTexts(of pane: ListPaneView) throws -> [String] {
        DrawnTextRecorder.start()
        defer { _ = DrawnTextRecorder.stop() }
        pane.frame = CGRect(x: 0, y: 0, width: 280, height: 600)
        pane.reloadFromStore()
        pane.layoutSubtreeIfNeeded()
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a18-pane")
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try OffscreenRenderer.renderLightAndDark(view: pane, size: pane.frame.size, scale: 1, to: folder, name: "pane")
        return DrawnTextRecorder.stop().map(\.text)
    }

    @Test("a first start says how to fill the empty list, and an added symbol brings its price")
    func firstStart() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(seedCanonicalData: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let pane = ListPaneView(store: store, isEmbeddedInSidebar: true)
        #expect(try drawnTexts(of: pane).contains { store.localizer.string("watchlist.emptyUser").hasPrefix($0) && $0.count > 3 })

        _ = await store.openWatchlistAddSymbolField()
        store.updateWatchlistAddQuery("COST")
        await store.market.settled()
        #expect(await store.commitWatchlistAddSymbol())
        await store.market.settled()
        store.closeWatchlistAddSymbolField()
        let last = try #require(store.equityOrIndexQuote(forSymbol: "COST")?.last)
        await pane.refreshAsyncState()
        let texts = try drawnTexts(of: pane)
        #expect(texts.contains("COST"))
        #expect(texts.contains(KeelFormat.decimal(last, decimals: 2)))
        await store.shutdown()
    }

    @Test("a symbol without a quote has dashes in all three columns")
    func withoutQuotes() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(seedCanonicalData: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        _ = try await store.watchlistStore.addSymbol("ZZTA", toListId: "mine")
        await store.refreshT16UndoAndWatchlists()
        await store.market.settled()
        let pane = ListPaneView(store: store, isEmbeddedInSidebar: true)
        await pane.refreshAsyncState()
        let texts = try drawnTexts(of: pane)
        #expect(texts.contains("ZZTA"))
        #expect(texts.contains("\u{2014}"))
        #expect(!texts.contains("0.00") && !texts.contains("+0.00%"))
        #expect(store.refusal(ofSymbol: "ZZTA") == "IB does not know the symbol ZZTA.")
        await store.shutdown()
    }

    private func lights(in view: NSView) -> [CALayer] {
        (view.layer?.sublayers ?? []).filter { $0.animation(forKey: "fade") != nil } + view.subviews.flatMap(lights)
    }

    /// The light lies over the drawn price. It hid the price for a moment, and in a light window on a dark Mac it had the colours of dark.
    @Test("a price that moved can be read through its light, which has the colours of the window's look", arguments: [false, true])
    func lightOfAPrice(dark: Bool) async throws {
        let app = NSApplication.shared, before = app.appearance
        defer { app.appearance = before }
        let window = GlassHiddenWindow(size: CGSize(width: 280, height: 600), dark: dark)
        defer { window.finish() }
        app.appearance = NSAppearance(named: dark ? .aqua : .darkAqua)
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        let pane = ListPaneView(store: store, isEmbeddedInSidebar: true)
        pane.frame = CGRect(x: 0, y: 0, width: 280, height: 600)
        window.contentView = pane
        await pane.refreshAsyncState()
        pane.layoutSubtreeIfNeeded()
        for _ in 0 ..< 20 where lights(in: pane).isEmpty {
            clock.advance(by: .seconds(1))
            await store.market.settled()
            await pane.refreshAsyncState()
        }
        let shown = lights(in: pane).compactMap(\.backgroundColor).compactMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
        #expect(!shown.isEmpty)
        var fills: [NSColor] = []
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            fills = [pane.theme.riseFill, pane.theme.fallFill].compactMap { $0.usingColorSpace(.sRGB) }
        }
        for color in shown {
            #expect(color.alphaComponent < 0.25)
            #expect(fills.contains { abs($0.redComponent - color.redComponent) < 0.01 && abs($0.greenComponent - color.greenComponent) < 0.01 })
        }
        await store.shutdown()
    }
}
