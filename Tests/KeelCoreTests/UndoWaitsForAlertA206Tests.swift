import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// A206: Undo that is pressed while the change of an alert is still on its way to the disk. It found nothing, or took back an older change.
@Suite("A206: Undo right after a change of an alert", .timeLimit(.minutes(1)))
@MainActor
struct UndoWaitsForAlertA206Tests {
    enum Change: String, CaseIterable, Sendable {
        case delete, turnOff, quiet, move, moveOnChart, addOnChart, edit
    }

    /// Holds every write until it is told to go on.
    private actor Disk {
        private var isHeld = false, isFree = false
        private var held: [CheckedContinuation<Void, Never>] = []
        private var arrival: CheckedContinuation<Void, Never>?

        func write() async {
            guard !isFree else { return }
            isHeld = true
            arrival?.resume()
            arrival = nil
            await withCheckedContinuation { held.append($0) }
        }

        func isWriting() async {
            guard !isHeld else { return }
            await withCheckedContinuation { arrival = $0 }
        }

        func goOn() {
            isFree = true
            for each in held { each.resume() }
            held = []
        }
    }

    private func opened() async throws -> (store: KeelStore, folder: URL) {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a206")
        let clock = TestClock()
        let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: SimulatedBroker(clock: clock), rootDirectory: folder)
        try await store.start()
        await store.market.settled()
        return (store, folder)
    }

    private func make(_ change: Change, of rule: AlertRule, in store: KeelStore) async {
        let level = rule.chartLevelPrice ?? 100
        switch change {
        case .delete: try? await store.deleteAlert(id: rule.id)
        case .turnOff: try? await store.setAlertEnabled(id: rule.id, false)
        case .quiet: try? await store.quietAlertForToday(id: rule.id)
        case .move: try? await store.moveAlertLevel(id: rule.id, to: level + 5)
        case .moveOnChart: _ = await store.moveAlertLevel(alertId: rule.id, toPrice: level + 5)
        case .addOnChart: _ = await store.createInstantPriceAlert(symbol: "NVDA", atRawPrice: level + 7)
        case .edit:
            _ = try? await store.saveAlert(
                editing: rule.id, subject: rule.subject, condition: rule.condition, repeatRule: rule.repeatRule, hours: rule.hours,
                note: "another note", context: AlertSubjectContext(subject: rule.subject, quote: rule.subject.contract.flatMap { store.quote(for: $0) })
            )
        }
    }

    /// What a person sees of the alerts.
    private func seen(_ store: KeelStore) -> [String] {
        store.alertEngineState.rules.map {
            "\($0.id) \($0.isEnabled) \($0.chartLevelPrice ?? 0) \($0.note) \($0.notAgainTodayTradeDate.map(String.init(describing:)) ?? "-")"
        }
    }

    @Test("⌘Z while it is being written takes back this change, not nothing and not the one before", arguments: Change.allCases, [false, true])
    func takesBackThisOne(change: Change, hasOlder: Bool) async throws {
        let (store, folder) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        let rule = try #require(store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" && $0.isEnabled && $0.chartLevelPrice != nil })
        if hasOlder {
            let other = try #require(store.alertEngineState.rules.first { $0.id != rule.id && $0.isEnabled })
            try await store.setAlertEnabled(id: other.id, false)
        }
        let before = seen(store)
        let disk = Disk()
        store.beforeWritingAlerts = { _, _ in
            await disk.write()
            return nil
        }
        let changing = Task { await make(change, of: rule, in: store) }
        await disk.isWriting()
        let undoing = Task { await store.dispatchCommand(.undo) }
        for _ in 0..<20 { await Task.yield() }
        await disk.goOn()
        await changing.value
        #expect(await undoing.value)
        #expect(seen(store) == before)
        #expect(store.undoSnapshot.undoEntries.count == (hasOlder ? 1 : 0))
        #expect(store.undoSnapshot.canRedo)
        #expect(await store.dispatchCommand(.redo))
        #expect(seen(store) != before)
        await store.shutdown()
    }

    @Test("⌘Z for a change that the disk refuses leaves the older one alone")
    func refused() async throws {
        let (store, folder) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        let rules = store.alertEngineState.rules.filter(\.isEnabled)
        try await store.setAlertEnabled(id: try #require(rules.last).id, false)
        let before = seen(store)
        let disk = Disk()
        store.beforeWritingAlerts = { _, _ in
            await disk.write()
            return .ioFailure(path: "data/alerts.json", detail: "No space left on device")
        }
        let changing = Task { await make(.delete, of: rules[0], in: store) }
        await disk.isWriting()
        let undoing = Task { await store.dispatchCommand(.undo) }
        for _ in 0..<20 { await Task.yield() }
        await disk.goOn()
        await changing.value
        #expect(await !undoing.value)
        #expect(seen(store) == before)
        #expect(store.undoSnapshot.undoEntries.count == 1)
        await store.shutdown()
    }

    @Test("Chinese has no space between \"until\" and a city, and one before UTC", arguments: [
        (TimeZoneChoice.shanghai, "\u{FF08}\u{81F3}\u{4E0A}\u{6D77} 05:00\u{FF09}"), // (until Shanghai 05:00)
        (.utc, "\u{FF08}\u{81F3} UTC 21:00\u{FF09}") // (until UTC 21:00)
    ])
    func untilInChinese(zone: TimeZoneChoice, end: String) {
        let phrases = TradingPhrases(
            localizer: Localizer(language: .simplifiedChinese, clock: ShownClock(zone: zone, format: .hour24)),
            today: TradeDate(year: 2026, month: 12, day: 3)
        )
        let clause = phrases.convertedHoursClause(
            .regular, tif: .day, schedule: .usEquities, now: TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 13, minute: 20), waits: false
        )
        #expect(clause.hasSuffix(end), "\(clause)")
    }
}
