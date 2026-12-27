// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Hand-written tests for step A162 §2 (Replay row) and §3 (Lock screen).
/// Designed to FAIL FIRST against pre-A162 replay/lock code, then pass once Parts 2 & 3 are implemented.
@Suite("A162: Replay row and Lock screen follow Time zone and Time format")
@MainActor
struct ReplayAndLockClockA162Tests {
    // MARK: - Part 2: Replay Row

    @Test("Replay timeline time, longestTimeLabels, session tooltips, and track pointer follow HK 12h, NY 24h, and ZH Shanghai 24h")
    func replayTimelineFollowsClockAndFormat() {
        let dec4 = TradeDate(year: 2026, month: 12, day: 4)
        // 1:52 PM ET on Fri Dec 4, 2026 = Sat 2:52 AM HKT = 13:52 ET
        let engine = ReplayEngine(now: dec4.easternDate(hour: 13, minute: 52))

        // 1. New York 12h (baseline unchanged)
        let vmNY12 = engine.timelineViewModel(localizer: .english)
        #expect(vmNY12.dateLabel == "Fri, Dec 4")
        #expect(vmNY12.timeLabelET == "1:52 PM ET")
        #expect(vmNY12.longestTimeLabels.contains("12:00 AM ET"))

        // 2. Hong Kong 12h: date stays market trade date, time shows Sat 2:52 AM HKT, longestTimeLabels has widest HK weekday + HKT
        let hk12Loc = Localizer(language: .english, clock: ShownClock(zone: .hongKong, format: .hour12))
        let vmHK12 = engine.timelineViewModel(localizer: hk12Loc)
        #expect(vmHK12.dateLabel == "Fri, Dec 4", "date must stay market trade date")
        #expect(vmHK12.timeLabelET == "Sat 2:52 AM HKT", "got '\(vmHK12.timeLabelET)'")
        #expect(vmHK12.longestTimeLabels.allSatisfy { $0.contains("HKT") && !$0.contains("ET") }, "longest: \(vmHK12.longestTimeLabels)")
        #expect(vmHK12.longestTimeLabels.contains { $0.contains("12:00") && ($0.hasPrefix("Wed ") || $0.hasPrefix("Sat ") || $0.hasPrefix("Fri ")) }, "longest needs weekday for non-NY: \(vmHK12.longestTimeLabels)")
        #expect(vmHK12.sessionBands.allSatisfy { !$0.tooltip.contains(" ET") && $0.tooltip.contains("HKT") }, "bands: \(vmHK12.sessionBands.map(\.tooltip))")

        let trackHK12 = engine.trackText(atMinute: 13 * 60 + 52, in: vmHK12, localizer: hk12Loc)
        #expect(trackHK12.contains("Sat 2:52 AM HKT") && !trackHK12.contains("ET"), "track HK12: \(trackHK12)")

        // 3. New York 24h: no AM/PM anywhere, longestTimeLabels still uses 12h widest width so track never shifts on 12h <-> 24h
        let ny24Loc = Localizer(language: .english, clock: ShownClock(zone: .newYork, format: .hour24))
        let vmNY24 = engine.timelineViewModel(localizer: ny24Loc)
        #expect(vmNY24.dateLabel == "Fri, Dec 4")
        #expect(vmNY24.timeLabelET == "13:52 ET", "got '\(vmNY24.timeLabelET)'")
        #expect(vmNY24.sessionBands.allSatisfy { !$0.tooltip.contains("AM") && !$0.tooltip.contains("PM") }, "NY24 bands: \(vmNY24.sessionBands.map(\.tooltip))")
        let trackNY24 = engine.trackText(atMinute: 13 * 60 + 52, in: vmNY24, localizer: ny24Loc)
        #expect(trackNY24.contains("13:52 ET") && !trackNY24.contains("PM") && !trackNY24.contains("AM"), "track NY24: \(trackNY24)")

        // 4. Chinese Shanghai 24h: no AM/PM, no Eastern in ZH, uses Shanghai prefix
        let sh24Loc = Localizer(language: .simplifiedChinese, clock: ShownClock(zone: .shanghai, format: .hour24))
        let vmSH24 = engine.timelineViewModel(localizer: sh24Loc)
        #expect(vmSH24.timeLabelET.contains("\u{4E0A}\u{6D77}") && vmSH24.timeLabelET.contains("02:52"), "got '\(vmSH24.timeLabelET)'")
        #expect(!vmSH24.timeLabelET.contains("AM") && !vmSH24.timeLabelET.contains("PM"))
        #expect(!vmSH24.timeLabelET.contains("\u{7F8E}\u{4E1C}"))
    }

    @Test("Replay mark text converts event times to chosen zone and format in English and Chinese")
    func replayMarkTextFollowsClock() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, dir) = try await KeelStore.makeIsolated(broker: broker, simulationControl: broker, clock: clock)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await store.start()
        defer { Task { @MainActor in await store.shutdown() } }

        let dec4 = TradeDate(year: 2026, month: 12, day: 4)
        let fillTime = dec4.easternDate(hour: 13, minute: 48) // 1:48 PM ET -> Sat 2:48 AM HKT
        let event = ReplayTimelineEvent(
            dayOffset: 0,
            minuteET: 13 * 60 + 48,
            timestamp: fillTime,
            kind: .fill,
            symbol: "NVDA",
            text: "Bought 100 NVDA @ 184.20",
            referenceId: "fill-1"
        )
        let pin = ReplayTimelineEventPin(event: event, relativeMinuteET: 13 * 60 + 48, trueX: 200, tooltip: "")

        // HK 12h EN -> must NOT keep "1:48 PM ET"
        try await store.changeSetting(.timeZone(.hongKong))
        try await store.changeSetting(.timeFormat(.hour12))
        let markHK12 = store.replayMarkText(pin)
        #expect(markHK12.time == "Sat 2:48 AM HKT", "got '\(markHK12.time)'")

        // NY 24h EN -> "13:48 ET"
        try await store.changeSetting(.timeZone(.newYork))
        try await store.changeSetting(.timeFormat(.hour24))
        let markNY24 = store.replayMarkText(pin)
        #expect(markNY24.time == "13:48 ET", "got '\(markNY24.time)'")
    }

    // MARK: - Part 3: Lock Screen

    @Test("Lock screen dateText, axis ticks, and clock tag follow HK 12h and NY 24h")
    func lockScreenFollowsZoneAndFormat() async throws {
        // Default TestClock is Fri Dec 4, 2026 1:52 PM ET (= Sat Dec 5, 2026 02:52 AM HKT)
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, dir) = try await KeelStore.makeIsolated(broker: broker, simulationControl: broker, clock: clock)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await store.start()
        defer { Task { @MainActor in await store.shutdown() } }

        let vm = LockScreenViewModel(store: store)

        // 1. NY 12h
        #expect(vm.dateText == "Friday, December 4")
        let chartNY12 = vm.chart(width: 1200, height: 600)
        #expect(chartNY12.now.text == "01:52 PM")

        // 2. HK 12h -> date under Keel must be Saturday, December 5; now tag 02:52 AM; axis has Sat 12 AM once
        try await store.changeSetting(.timeZone(.hongKong))
        try await store.changeSetting(.timeFormat(.hour12))
        #expect(vm.dateText == "Saturday, December 5", "got '\(vm.dateText)'")
        let chartHK12 = vm.chart(width: 1200, height: 600)
        #expect(chartHK12.now.text == "02:52 AM", "got '\(chartHK12.now.text)'")
        let hkLabels = chartHK12.hours.map(\.text).filter { !$0.isEmpty }
        #expect(hkLabels.contains("Sat 12 AM") || hkLabels.contains("Sat 1 AM"), "HK lock axis missing Sat midnight: \(hkLabels)")

        // 3. NY 24h -> date stays Friday, December 4; now tag 13:52 (NO AM/PM); axis has 00:00/02:00/10:00 (NO AM/PM)
        try await store.changeSetting(.timeZone(.newYork))
        try await store.changeSetting(.timeFormat(.hour24))
        #expect(vm.dateText == "Friday, December 4")
        let chartNY24 = vm.chart(width: 1200, height: 600)
        #expect(chartNY24.now.text == "13:52", "got '\(chartNY24.now.text)'")
        let ny24Labels = chartNY24.hours.map(\.text).filter { !$0.isEmpty }
        #expect(ny24Labels.allSatisfy { !$0.contains("AM") && !$0.contains("PM") }, "NY24 lock axis had AM/PM: \(ny24Labels)")
        #expect(ny24Labels.contains { $0.hasSuffix(":00") }, "NY24 lock axis expected HH:00: \(ny24Labels)")
    }
}
