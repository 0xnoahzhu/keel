import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage

/// `A50`: one file for another Mac. The history and the other Mac are invented.
public enum AnotherMacSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "settings-another-mac") { ctx in
            ctx.store.openSettings(pane: .general)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            ctx.windowController.settingsWindowController.scrollToBottom()
        },
        SnapshotCase(name: "mac-export") { ctx in
            await importInventedHistory(in: ctx)
            ctx.store.anotherMac.openExport()
            await ctx.store.anotherMac.settled()
        },
        SnapshotCase(name: "mac-export-done") { ctx in
            ctx.store.anotherMac.openExport()
            let folder = ctx.temporaryDirectory.appendingPathComponent("Documents", isDirectory: true)
            await ctx.store.anotherMac.save(to: folder.appendingPathComponent(ctx.store.anotherMac.fileName))
        },
        SnapshotCase(name: "mac-import") { ctx in
            try await openInventedFile(in: ctx)
        },
        // H03: the alerts of the file are for IB Gateway.
        SnapshotCase(name: "import-alerts-simulated", keepsMarketsApart: true) { ctx in
            try await openInventedFile(in: ctx)
        },
        SnapshotCase(name: "mac-import-done") { ctx in
            try await openInventedFile(in: ctx)
            await ctx.store.anotherMac.confirmImport()
        },
        SnapshotCase(name: "mac-import-nothing-new") { ctx in
            await importInventedHistory(in: ctx)
            let own = ctx.temporaryDirectory.appendingPathComponent("own.keel")
            ctx.store.anotherMac.openExport()
            await ctx.store.anotherMac.save(to: own)
            ctx.store.anotherMac.dismissDone()
            ctx.store.anotherMac.open(own)
            await ctx.store.anotherMac.settled()
        }
    ]

    @MainActor
    private static func importInventedHistory(in ctx: SnapshotContext) async {
        let invented = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 11, day: 30))
        await ctx.store.tradeHistory.importStatement(ActivityStatement(
            account: invented.account, period: invented.period, generatedAt: invented.generatedAt, trades: invented.trades
        ))
        ctx.store.tradeHistory.closeNote()
    }

    /// What another Mac would have written the evening before: a symbol, an alert and the trades of three days are new. The alert on TSLA
    /// was changed there too, and here later.
    @MainActor
    private static func openInventedFile(in ctx: SnapshotContext) async throws {
        await importInventedHistory(in: ctx)
        let store = ctx.store, evening = ctx.clock.now.addingTimeInterval(-16 * 3_600 - 600)
        let mac = MacNumber(0x0A50), own = try await store.diskStore.personState().state
        var data = own.data
        if let mine = data.lists.firstIndex(where: { !$0.isAutomatic }) { data.lists[mine].symbols.append("AVGO") }
        data.alerts.append(PersonAlert(
            try AlertRule(id: "a50-invented", subject: .symbol(Contract(symbol: "AMD", kind: .stock)), condition: .priceAbove(150)), account: nil
        ))
        if let here = store.alertEngineState.rules.first(where: { $0.subject.contract?.symbol == "TSLA" }),
           let place = data.alerts.firstIndex(where: { $0.id == here.id }) {
            let theirs = try AlertRule(id: here.id, subject: here.subject, condition: .priceBelow(330))
            data.alerts[place] = PersonAlert(theirs, account: nil)
            try await store.addOrReplaceAlertRule(theirs)
            try await store.addOrReplaceAlertRule(here)
        }
        let sample = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 12, day: 3))
        let statement = RecordedStatement(account: sample.account, period: sample.period, generatedAt: sample.generatedAt, trades: sample.trades)
        let file = MacFile(
            keelVersion: "1.0", macName: "MacBook Air", mac: mac, savedAt: evening, state: own.changed(to: data, at: evening, on: mac),
            history: StampedTable(entries: [statement.key: Stamped(statement, .next(after: nil, at: evening, on: mac))])
        )
        let place = ctx.temporaryDirectory.appendingPathComponent("invented.keel")
        try file.encoded().write(to: place)
        store.anotherMac.open(place)
        await store.anotherMac.settled()
    }
}
