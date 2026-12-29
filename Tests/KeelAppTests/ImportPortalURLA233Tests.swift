import AppKit
import Foundation
import Synchronization
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport
@testable import KeelUI

/// A233 (finding 9): `ImportStatementSheet` opens IBKR Client Portal through `store.effects.urlOpener`
/// like every other external link, so tests and hidden copies never launch a browser.
@Suite("A233: ImportStatementSheet opens Client Portal via store.effects.urlOpener", .serialized)
@MainActor
struct ImportPortalURLA233Tests {
    private final class RefusingURLOpener: URLOpener, Sendable {
        private let recorded = Mutex<[URL]>([])

        var attemptedURLs: [URL] {
            recorded.withLock { $0 }
        }

        @MainActor @discardableResult
        func open(_ url: URL) -> Bool {
            recorded.withLock { $0.append(url) }
            return false
        }
    }

    @Test("Clicking Open Client Portal routes through store.effects.urlOpener and updates the button title")
    func opensClientPortalThroughURLOpener() async throws {
        try await AppUser.opensKeel { user in
            let opener = try #require(user.store.effects.urlOpener as? SilentURLOpener)
            #expect(opener.openedURLs.isEmpty)

            try await user.click("History")
            try await user.click(.named("Import Statement…", in: HistoryView.self))
            #expect(await user.nowSees(.kind(ImportStatementSheet.self)))
            let sheet = try #require(user.sight.views(of: ImportStatementSheet.self).first as? ImportStatementSheet)
            #expect(sheet.body.hasOpenedPortal == false)
            #expect(sheet.body.portalButton.title == user.store.localizer.string("import.step1.open"))

            try await user.click(.named(user.store.localizer.string("import.step1.open"), in: ImportStatementSheet.self))
            #expect(opener.openedURLs == [try #require(ImportStatementSheet.clientPortal)])
            #expect(sheet.body.hasOpenedPortal == true)
            #expect(sheet.body.portalButton.title == user.store.localizer.string("import.step1.opened"))
        }
    }

    @Test("When store.effects.urlOpener returns false, the sheet records the attempt without marking the portal opened")
    func refusingURLOpenerLeavesPortalUnopened() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let opener = RefusingURLOpener()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: TestClock(),
            effects: SystemEffects(
                sound: SilentSoundOutput(),
                notifier: SilentUserNotifier(),
                urlOpener: opener
            )
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let sheet = ImportStatementSheet(store: store, theme: .default)
        sheet.body.portalButton.onAction?()
        #expect(opener.attemptedURLs == [try #require(ImportStatementSheet.clientPortal)])
        #expect(sheet.body.hasOpenedPortal == false)
        #expect(sheet.body.portalButton.title == store.localizer.string("import.step1.open"))
        await store.shutdown()
    }
}
