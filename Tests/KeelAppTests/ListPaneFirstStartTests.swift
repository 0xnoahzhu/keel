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
}
