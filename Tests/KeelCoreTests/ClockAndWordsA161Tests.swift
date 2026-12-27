// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

@Suite("A161: One Clock for Every Word — storage immutability, Another Mac, earlier files, search, review, and source audit")
@MainActor
struct ClockAndWordsA161Tests {
    // MARK: - 1. Disk Files & Log Byte-for-Byte Immutability

    @Test("Alerts, notifications, layout, watchlists, and log stay byte-for-byte identical between NY 12-hour and HK 24-hour")
    func diskFilesAndLogStayByteForByteIdentical() async throws {
        func runSession(zone: TimeZoneChoice, format: TimeFormatChoice) async throws -> (files: [String: Data], logLines: [LogLine], rawLogLines: [String]) {
            let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a161-disk-\(zone.rawValue)")
            defer { try? FileManager.default.removeItem(at: root) }
            let clock = TestClock()
            let logDir = root.appendingPathComponent("logs-run")
            try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
            let writer = LogWriter(
                rootDirectory: logDir,
                about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"),
                macClock: clock,
                limits: LogLimits(longestWait: .seconds(60))
            )
            defer { writer.end(why: "test") }
            let broker = SimulatedBroker(clock: clock)
            var initial = KeelSettings()
            initial.timeZone = zone
            initial.timeFormat = format
            let (store, _) = try await KeelStore.makeIsolated(
                broker: broker,
                simulationControl: broker,
                clock: clock,
                rootDirectory: root,
                logWriter: writer,
                initialSettings: initial
            )
            try await store.start()
            // Perform identical scripted workspace actions (including A162 custom reminder typed in active zone!)
            let nvda = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ")
            try await store.addOrReplaceAlertRule(AlertRule(
                id: "fixed-a161-alert",
                subject: .symbol(nvda),
                condition: .priceAbove(190.0),
                hours: .preMarketToAfterHours,
                createdAt: clock.now
            ))
            let typedReminder = zone == .hongKong ? "22:45" : "9:45 AM"
            let localRemMin = try #require(TypedTime.parseMinute(typedReminder, clock: store.localizer.clock))
            let nyRemMin = TypedTime.easternMinuteOfDay(forLocalReminderMinute: localRemMin, in: store.localizer.clock, now: clock.now)
            let remChoice = AlertReminderSpec.choiceValue(forMinuteET: nyRemMin)
            try await store.addOrReplaceAlertRule(AlertRule(
                id: "fixed-a162-reminder",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice(remChoice)]),
                summaryText: AlertKindCatalog.shared.summaryText(
                    for: .reminderAtTime,
                    parameters: [.value: .choice(remChoice)],
                    context: AlertSubjectContext(subject: .symbol(nvda), currentTradeDate: SessionSchedule.usEquities.tradeDate(at: clock.now))
                ),
                repeatRule: .onceADay,
                createdAt: clock.now
            ))
            await store.selectSymbol("NVDA", page: .trade)
            await store.saveWorkspaceLayout()
            if let snap = try? await store.watchlistStore.snapshot(),
               let otherList = snap.lists.first(where: { $0.id != snap.selectedListId }) {
                _ = try? await store.watchlistStore.selectList(id: otherList.id)
            }
            _ = store.portfolioViewModelImmediate()
            _ = store.tradeChartViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 1_000, height: 500))
            _ = NotificationsViewModel(store: store).pageGroups
            await store.diskStore.waitForPendingWrites()
            writer.writeWhatWaits()

            let paths = [
                "config/settings.json",
                "config/layout.json",
                "data/alerts.json",
                "data/notifications.json",
                "data/watchlists.json"
            ]
            var captured: [String: Data] = [:]
            for rel in paths {
                let url = root.appendingPathComponent(rel)
                if let data = try? Data(contentsOf: url) {
                    captured[rel] = data
                }
            }
            let reader = LogReader(rootDirectory: logDir)
            let logLines = reader.lines()
            let rawLogLines = reader.days.flatMap { day -> [String] in
                let fileURL = reader.folder.appending(path: LogFolder.fileName(ofDay: day))
                guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
                return text.split(separator: "\n").map(String.init)
            }
            await store.shutdown()
            return (captured, logLines, rawLogLines)
        }

        let ny = try await runSession(zone: .newYork, format: .hour12)
        let hk = try await runSession(zone: .hongKong, format: .hour24)

        for rel in ["config/layout.json", "data/alerts.json", "data/notifications.json", "data/watchlists.json"] {
            let nyBytes = try #require(ny.files[rel], "missing NY \(rel)")
            let hkBytes = try #require(hk.files[rel], "missing HK \(rel)")
            #expect(nyBytes == hkBytes, "\(rel) bytes differed between NY 12h and HK 24h")
        }

        // settings.json differs ONLY in timeZone and timeFormat
        let nySettingsData = try #require(ny.files["config/settings.json"])
        let hkSettingsData = try #require(hk.files["config/settings.json"])
        let decoder = JSONDecoder()
        let nyDecoded = try decoder.decode(KeelSettings.self, from: nySettingsData)
        var hkNormalized = try decoder.decode(KeelSettings.self, from: hkSettingsData)
        #expect(nyDecoded.timeZone == .newYork && nyDecoded.timeFormat == .hour12)
        #expect(hkNormalized.timeZone == .hongKong && hkNormalized.timeFormat == .hour24)
        hkNormalized.timeZone = nyDecoded.timeZone
        hkNormalized.timeFormat = nyDecoded.timeFormat
        #expect(hkNormalized == nyDecoded, "settings.json differed outside timeZone/timeFormat")

        // Compare non-background log events (excluding `kind == .data`, whose background write/read counts vary with load)
        let nyEvents = ny.logLines.filter { $0.kind != .data }
        let hkEvents = hk.logLines.filter { $0.kind != .data }
        #expect(!nyEvents.isEmpty && !hkEvents.isEmpty)
        let sortKey: (LogLine) -> (String, String, String, String) = {
            ($0.kind.rawValue, $0.event, $0.time, $0.keelTime ?? "")
        }
        let nySorted = nyEvents.sorted { sortKey($0) < sortKey($1) }
        let hkSorted = hkEvents.sorted { sortKey($0) < sortKey($1) }
        #expect(nySorted.map { "\($0.kind.rawValue):\($0.event)" } == hkSorted.map { "\($0.kind.rawValue):\($0.event)" })

        // The times in the same event of both logs are equal
        for (nyLine, hkLine) in zip(nySorted, hkSorted) {
            #expect(nyLine.time == hkLine.time, "time differed for \(nyLine.kind.rawValue):\(nyLine.event): NY=\(nyLine.time) HK=\(hkLine.time)")
            #expect(nyLine.keelTime == hkLine.keelTime, "keelTime differed for \(nyLine.kind.rawValue):\(nyLine.event)")
            for field in nyLine.fields where field.key == "began" || field.key == "from" || field.key == "to" {
                #expect(hkLine[field.key] == field.value, "field \(field.key) differed for \(nyLine.kind.rawValue):\(nyLine.event)")
            }
        }

        // No line of the Hong Kong log holds HKT, "Hong Kong" as a zone of a time, or the Hong Kong clock time of the scripted moments:
        // - TestClock.canonicalNow (Dec 4 1:52:10 PM ET = Dec 5 02:52:10 HKT / 2:52 AM)
        // - Scripted reminder (9:45 AM ET = 22:45 HKT / 10:45 PM)
        #expect(!hk.rawLogLines.isEmpty)
        let forbiddenHKFragments = ["HKT", "Hong Kong", "+08:00", "02:52", "2:52 AM", "22:45", "10:45 PM"]
        for rawLine in hk.rawLogLines {
            for fragment in forbiddenHKFragments {
                #expect(!rawLine.contains(fragment), "Hong Kong log line leaked '\(fragment)': \(rawLine)")
            }
        }
    }

    // MARK: - 2. Another Mac Round-Trip (Both Directions, Twice)

    @Test("Time zone and time format travel in the file for another Mac in both directions, twice, and AnotherMacWords names them")
    func anotherMacRoundTripBothDirectionsTwice() async throws {
        let clockA = TestClock()
        let clockB = TestClock()
        let (desk, folderA) = try await KeelStore.makeInMemoryTestStore(clock: clockA)
        let (travel, folderB) = try await KeelStore.makeInMemoryTestStore(clock: clockB)
        defer {
            try? FileManager.default.removeItem(at: folderA)
            try? FileManager.default.removeItem(at: folderB)
        }
        desk.anotherMac.macName = { "Desk" }
        travel.anotherMac.macName = { "Travel" }
        try await desk.start()
        try await travel.start()
        defer {
            Task { @MainActor in
                await desk.shutdown()
                await travel.shutdown()
            }
        }

        func exportFile(from store: KeelStore, into folder: URL) async throws -> URL {
            let url = folder.appendingPathComponent("sync-\(UUID().uuidString).keel")
            store.anotherMac.openExport()
            await store.anotherMac.settled()
            #expect(await store.anotherMac.save(to: url))
            return url
        }

        // 1. Desk changes zone & format -> Travel imports
        clockA.advance(by: .seconds(10))
        _ = try await desk.settingsStore.setTimeZone(.hongKong)
        _ = try await desk.settingsStore.setTimeFormat(.hour24)
        await desk.reloadStoresAfterUndoRedo()
        let file1 = try await exportFile(from: desk, into: folderA)

        travel.anotherMac.open(file1)
        await travel.anotherMac.settled()
        let vm1 = travel.anotherMac.importViewModel(in: travel)
        let settingsRow1 = try #require(vm1.rows.first { $0.id == "settings" || $0.title.localizedCaseInsensitiveContains("settings") })
        #expect(settingsRow1.text.lowercased().contains("time zone"), "got: \(settingsRow1.text)")
        #expect(vm1.canImport)
        #expect(await travel.anotherMac.confirmImport())
        #expect(travel.settings.timeZone == .hongKong && travel.settings.timeFormat == .hour24)

        // 2. Second transfer same direction reports nothing new
        travel.anotherMac.open(file1)
        await travel.anotherMac.settled()
        let vm1Repeat = travel.anotherMac.importViewModel(in: travel)
        #expect(!vm1Repeat.canImport)
        travel.anotherMac.cancelImport()

        // 3. Travel changes zone & format -> Desk imports
        clockB.advance(by: .seconds(60))
        _ = try await travel.settingsStore.setTimeZone(.sydney)
        _ = try await travel.settingsStore.setTimeFormat(.hour12)
        await travel.reloadStoresAfterUndoRedo()
        let file2 = try await exportFile(from: travel, into: folderB)

        desk.anotherMac.open(file2)
        await desk.anotherMac.settled()
        let vm2 = desk.anotherMac.importViewModel(in: desk)
        #expect(vm2.canImport)
        #expect(await desk.anotherMac.confirmImport())
        #expect(desk.settings.timeZone == .sydney && desk.settings.timeFormat == .hour12)

        // 4. Second transfer back reports nothing new
        desk.anotherMac.open(file2)
        await desk.anotherMac.settled()
        let vm2Repeat = desk.anotherMac.importViewModel(in: desk)
        #expect(!vm2Repeat.canImport)
        desk.anotherMac.cancelImport()
    }

    // MARK: - 3. Files of Earlier Versions Displayed in Chosen Zone

    @Test("Stored notifications and alert sounds from earlier Keel versions display in Hong Kong 12-hour and 24-hour")
    func filesOfEarlierVersionsConvertOnDisplay() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a161-earlier")
        defer { try? FileManager.default.removeItem(at: root) }

        let oldSettings = #"{"schemaVersion":1,"language":"en","theme":"auto"}"#
        let oldAlerts = #"""
            [{"chartLevelPrice":184.4,"condition":{"indicatorTiming":"close","kind":"up","parameters":{"storage":["v",{"number":{"_0":184.4}}]},
            "priceBasis":"last"},"createdAt":"2026-11-30T14:30:00.000Z","createdViaGesture":false,"hours":{"id":"ext"},"id":"a1","isArmed":true,
            "isEnabled":true,"lastEvaluatedTradeDate":{"tradeDate":{"day":4,"month":12,"year":2026}},"lastEvaluatedValue":184.39,"marks":[{"didSound":true,
            "minuteOfDayET":837,"reason":"Sounded 1:57 PM at 184.50","timestamp":"2026-12-04T18:57:22.666Z","tradeDate":{"day":4,"month":12,
            "year":2026},"value":184.5}],"note":"My custom note 4:00 PM ET","repeatRule":"every","seenHeadlineIds":[],"sounds":[{"formattedValue":"184.50","minuteOfDayET":837,
            "occurredDuringOutageGap":false,"timestamp":"2026-12-04T18:57:22.666Z","tradeDate":{"day":4,"month":12,"year":2026},"value":184.5}],
            "subject":{"symbol":{"_0":{"conId":4815747,"currency":"USD","exchange":"SMART","kind":"stock","minTick":0.01,"name":"NVIDIA Corp",
            "primaryExchange":"NASDAQ","symbol":"NVDA"}}},"summaryText":"NVDA rises above 184.40"}]
            """#
        let oldNotifications = #"""
            {"entries":[{"isHandled":false,"item":{"actionGuidance":"","actionLabel":"Show in Filled","body":"Realized +412.60 after 2.40 commission.",
            "destination":"filled","facts":[{"label":"Fill","value":"SLD 50 AAPL @ 222.80 · ARCA"}],
            "id":"n5","isUnread":true,"kind":"fill","lead":"Your sell limit for 50 AAPL filled in full at 222.80 on ARCA.",
            "needsAction":false,"symbol":"AAPL","timestamp":"2026-12-04T17:48:00.000Z","title":"Sold 50 AAPL @ 222.80"},
            "originallyNeededAction":false},{"isHandled":false,"item":{"actionGuidance":"","actionLabel":"Show in Filled","body":"Bought 20 NVDA at 182.50.",
            "destination":"filled","facts":[{"label":"Fill","value":"BOT 20 NVDA @ 182.50 · NASDAQ"}],
            "id":"n6","isUnread":true,"kind":"fill","lead":"Your buy limit for 20 NVDA filled in full at 182.50 on NASDAQ.",
            "needsAction":false,"symbol":"NVDA","timestamp":"2026-12-04T15:30:00.000Z","title":"Bought 20 NVDA @ 182.50"},
            "originallyNeededAction":false}],"retentionDays":90,"schemaVersion":1}
            """#

        for (rel, text) in [
            ("config/settings.json", oldSettings),
            ("data/alerts.json", oldAlerts),
            ("data/notifications.json", oldNotifications)
        ] {
            let url = root.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }

        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        defer { Task { @MainActor in await store.shutdown() } }

        // Default reads as NY 12h
        #expect(store.settings.timeZone == .newYork && store.settings.timeFormat == .hour12)

        // Switch to Hong Kong 12-hour (now = 2026-12-04T18:52:00Z = Sat Dec 5 2:52 AM HKT):
        // - n5 = 2026-12-04T17:48:00Z = Sat Dec 5 1:48 AM HKT (same HK calendar day -> "1:48 AM")
        // - n6 = 2026-12-04T15:30:00Z = Fri Dec 4 11:30 PM HKT (previous HK calendar day -> "Fri 11:30 PM")
        try await store.changeSetting(.timeZone(.hongKong))
        let vm12 = NotificationsViewModel(store: store)
        vm12.chooseCategory(.all)
        let n5Row12 = try #require(vm12.pageGroups.flatMap(\.rows).first { $0.id == "n5" })
        #expect(n5Row12.timeText == "1:48 AM", "got \(n5Row12.timeText)")
        #expect(!n5Row12.timeText.contains("ET"))
        let n6Row12 = try #require(vm12.pageGroups.flatMap(\.rows).first { $0.id == "n6" })
        #expect(n6Row12.timeText == "Fri 11:30 PM", "got \(n6Row12.timeText)")

        let a1Row12 = try #require(vm12.alertRows.first { $0.id == "a1" })
        #expect(a1Row12.stateText.contains("2:57 AM") || a1Row12.stateText.contains("Sat 2:57 AM"), "got \(a1Row12.stateText)")
        #expect(a1Row12.note == "My custom note 4:00 PM ET")

        // Switch to Hong Kong 24-hour
        try await store.changeSetting(.timeFormat(.hour24))
        let vm24 = NotificationsViewModel(store: store)
        vm24.chooseCategory(.all)
        let n5Row24 = try #require(vm24.pageGroups.flatMap(\.rows).first { $0.id == "n5" })
        #expect(n5Row24.timeText == "01:48", "got \(n5Row24.timeText)")
        #expect(!n5Row24.timeText.contains("AM") && !n5Row24.timeText.contains("PM"))
        let n6Row24 = try #require(vm24.pageGroups.flatMap(\.rows).first { $0.id == "n6" })
        #expect(n6Row24.timeText == "Fri 23:30", "got \(n6Row24.timeText)")
    }

    // MARK: - 4. PalettePlaceIndex Finds Time Zone & Time Format in EN & ZH

    @Test("Toolbar search finds Time zone and Time format in English and Chinese without a second list")
    func searchFindsTimeZoneAndTimeFormat() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let clock = TestClock()
            let broker = SimulatedBroker(clock: clock)
            let (store, dir) = try await KeelStore.makeIsolated(
                broker: broker,
                simulationControl: broker,
                clock: clock,
                initialSettings: KeelSettings(language: language)
            )
            defer { try? FileManager.default.removeItem(at: dir) }
            try await store.start()
            defer { Task { @MainActor in await store.shutdown() } }

            var palette = try #require(store.commandPalette())
            for query in ["time zone", "\u{65F6}\u{533A}"] { // "time zone" in ZH
                palette.type(query)
                #expect(
                    palette.rows.contains { $0.place == .setting(pane: .general, targetId: "timeZone") },
                    "lang=\(language) query='\(query)' rows=\(palette.rows.map(\.name))"
                )
            }
            for query in ["12-hour", "24-hour", "\u{65F6}\u{95F4}\u{683C}\u{5F0F}", "24 \u{5C0F}\u{65F6}\u{5236}"] { // time format / 24-hour in ZH
                palette.type(query)
                #expect(
                    palette.rows.contains { $0.place == .setting(pane: .general, targetId: "timeFormat") },
                    "lang=\(language) query='\(query)' rows=\(palette.rows.map(\.name))"
                )
            }
        }
    }

    // MARK: - 5. Order Review New York Reference Row, Relative Words, System Refresh, & Result Cards

    @Test("Order Review adds New York time row for non-NY Good after / time condition, and omits it in New York")
    func orderReviewNewYorkTimeRow() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, dir) = try await KeelStore.makeIsolated(
            broker: broker,
            simulationControl: broker,
            clock: clock
        )
        defer { try? FileManager.default.removeItem(at: dir) }
        try await store.start()
        defer { Task { @MainActor in await store.shutdown() } }

        let nvda = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ")
        var draft = OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180.0, tif: .day, tradingHours: .regular)
        draft.goodAfterTime = "3:30 PM"

        func review(zone: TimeZoneChoice, format: TimeFormatChoice) async throws -> OrderReviewViewModel {
            try await store.changeSetting(.timeZone(zone))
            try await store.changeSetting(.timeFormat(format))
            _ = await store.openOrderTicket(draft: draft, reviews: false)
            let ticket = try #require(store.orderTicket())
            return OrderReviewViewModel.order(in: ticket)
        }

        // NY 12-hour: no separate New York time row
        let ny12VM = try await review(zone: .newYork, format: .hour12)
        #expect(!ny12VM.details.contains { $0.label == "New York time" })

        // NY 24-hour: still no separate New York time row
        let ny24VM = try await review(zone: .newYork, format: .hour24)
        #expect(!ny24VM.details.contains { $0.label == "New York time" })

        // Hong Kong 12-hour: shows Good after in HKT AND New York time in 12h
        let hk12VM = try await review(zone: .hongKong, format: .hour12)
        let nyRow12 = try #require(hk12VM.details.first { $0.label == "New York time" })
        #expect(nyRow12.value == "3:30 PM ET, Fri, Dec 4", "got \(nyRow12.value)")
        let gatRow12 = try #require(hk12VM.details.first { $0.label == "Good after" })
        #expect(gatRow12.value.contains("4:30 AM HKT"), "got \(gatRow12.value)")

        // Hong Kong 24-hour: New York time uses 24-hour format
        let hk24VM = try await review(zone: .hongKong, format: .hour24)
        let nyRow24 = try #require(hk24VM.details.first { $0.label == "New York time" })
        #expect(nyRow24.value == "15:30 ET, Fri, Dec 4", "got \(nyRow24.value)")
    }

    @Test("Today/tomorrow give way to weekday when local date differs, System updates live, and CardWords stays in NY")
    func relativeWordsSystemLiveUpdateAndCards() async throws {
        let clock = TestClock() // Fri Dec 4, 2026 1:52:10 PM ET (Sat 2:52:10 AM HKT)
        let hk12Loc = Localizer(language: .english, clock: ShownClock(zone: .hongKong, format: .hour12))
        let hkPhrases = TradingPhrases(localizer: hk12Loc, now: clock.now)

        // "Today 1:52 PM" -> weekday in HK (no "Today")
        let todayConverted = hkPhrases.line("Today 1:52 PM")
        #expect(todayConverted == "Sat 2:52 AM", "got \(todayConverted)")
        #expect(!todayConverted.contains("Today"))

        // "at 9:30 AM ET tomorrow" -> weekday in HK (no "tomorrow")
        let tomorrowConverted = hkPhrases.term("at 9:30 AM ET tomorrow")
        #expect(!tomorrowConverted.lowercased().contains("tomorrow"), "got \(tomorrowConverted)")
        #expect(tomorrowConverted.contains("HKT"), "got \(tomorrowConverted)")

        // Live System time zone refresh
        let broker = SimulatedBroker(clock: clock)
        var sysSettings = KeelSettings()
        sysSettings.timeZone = .system
        sysSettings.timeFormat = .hour12
        let (store, dir) = try await KeelStore.makeIsolated(
            broker: broker,
            simulationControl: broker,
            clock: clock,
            initialSettings: sysSettings
        )
        defer { try? FileManager.default.removeItem(at: dir) }
        try await store.start()
        defer { Task { @MainActor in await store.shutdown() } }

        store.refreshSystemTimeZone(TimeZone(identifier: "Asia/Tokyo")!)
        #expect(store.localizer.clock.shortNameEN == "JST")
        let settingsVM = SettingsViewModel(store: store)
        let generalRows: [SettingsRow] = settingsVM.sections(for: .general).flatMap { section -> [SettingsRow] in
            if case .rows(let rows) = section.content { return rows }
            return []
        }
        let tzRow = try #require(generalRows.first { $0.id == "timeZone" })
        if case .popUp(let options) = tzRow.control {
            let hasSystemTokyo = options.contains { $0.change == .timeZone(.system) && $0.title == "System \u{00B7} Tokyo" }
            #expect(hasSystemTokyo)
        } else {
            Issue.record("timeZone row is not a popUp")
        }

        // CardWords: stays in NY day/time regardless of HK, follows 12h/24h
        let today = EasternWallTime(date: clock.now).calendarDate
        let facts = try CardBook(trades: [], today: today).facts(
            .today,
            account: CardAccount(positions: [], dayResult: Decimal(500), netLiquidation: Decimal(100_000))
        ).get()
        let ny12Card = CardWords(localizer: Localizer(language: .english, clock: .newYork12Hour), today: today, company: { $0 })
            .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: clock.now)
        let hk12Card = CardWords(localizer: hk12Loc, today: today, company: { $0 })
            .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: clock.now)
        #expect(ny12Card == hk12Card && hk12Card.card.to.contains("ET"))
        let hk24Card = CardWords(localizer: Localizer(language: .english, clock: ShownClock(zone: .hongKong, format: .hour24)), today: today, company: { $0 })
            .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: clock.now)
        #expect(hk24Card.card.to.contains("13:52") && hk24Card.card.to.contains("ET"))
    }

    // MARK: - 6. Source-Audit Gate for KeelFormat.timeOfDay and Direct " ET"

    @Test("Source audit: only explicitly allowlisted files call KeelFormat.timeOfDay or write literal \" ET\"")
    func sourceAuditAllowlist() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourcesRoot = repoRoot.appendingPathComponent("Sources")

        // Explicit allowlist of every file permitted to reference `KeelFormat.timeOfDay`, with one reason each:
        let allowedTimeOfDay: Set<String> = [
            // Definition and domain English keys / log / wire
            "KeelDomain/Formatting.swift",
            "KeelDomain/Account.swift",
            "KeelDomain/Hours/EasternWallTime.swift",
            "KeelDomain/Hours/CoverageBar.swift",
            "KeelDomain/Hours/SessionSchedule.swift",
            "KeelDomain/Hours/HoursSentences.swift",
            "KeelDomain/Alerts/AlertSentences.swift",
            "KeelDomain/Trading/OrderSentences.swift",
            "KeelDomain/Trading/OrderConditionWords.swift",
            "KeelDomain/Trading/Orders.swift",
            "KeelDomain/Trading/TypedTime.swift",
            "KeelDomain/Portfolio/AccountProjection.swift",
            // Chart geometry (A162 deferred)
            "KeelDomain/Charts/ChartGeometry.swift",
            "KeelDomain/Charts/ChartDateWords.swift",
            "KeelDomain/Charts/ChartTimeAxis.swift",
            // Simulated market / IB wire / mock
            "KeelSimulate/CanonicalMarket.swift",
            "KeelSimulate/SimulatedAccountBook.swift",
            "KeelSimulate/SimulatedBroker.swift",
            "KeelIB/IBAccountAggregator.swift",
            "KeelIB/IBOrderMapper.swift",
            "KeelMock/MockGateway+Orders.swift",
            // KeelDomain canonical English domain/schedule/alert/order key producers & A162 ChartFrame
            "KeelDomain/Hours/TradeDate.swift",
            "KeelDomain/Hours/WorkingSession.swift",
            "KeelDomain/Orders.swift",
            "KeelDomain/Orders/TypedTime.swift",
            "KeelDomain/Orders/OrderSentences.swift",
            "KeelDomain/Orders/OrderConditionWords.swift",
            "KeelDomain/Alerts/AlertCondition.swift",
            "KeelDomain/Alerts/AlertRule.swift",
            "KeelDomain/Alerts/AlertPreviewBacktester.swift",
            "KeelDomain/Alerts/MissedAlertScanner.swift",
            "KeelDomain/Broker/BrokerModels.swift",
            "KeelDomain/Options/OptionChainModel.swift",
            "KeelDomain/Options/StrategyPayoff.swift",
            "KeelDomain/Charts/ChartFrame.swift",
            // KeelIB / KeelSimulate broker & simulated market English records (converted on display)
            "KeelIB/IBBroker.swift",
            "KeelIB/IBBroker+Reference.swift",
            "KeelSimulate/SimulatedOrderMatcher.swift",
            "KeelSimulate/NewsAndScannerDataset.swift",
            // KeelCore English domain-key producers, A162 deferred files, and NY-default fast paths
            "KeelCore/PhraseBook.swift",
            "KeelCore/ReplayEngine.swift",
            "KeelCore/ReplayTimelineWords.swift",
            "KeelCore/KeelStore+Replay.swift",
            "KeelCore/Workspace/LockScreenViewModel.swift",
            "KeelCore/Workspace/SettingsViewModel.swift",
            "KeelCore/Workspace/NotificationsViewModel.swift",
            "KeelCore/Trading/OrderTicketViewModel.swift",
            "KeelCore/Trading/TradingPhrases.swift",
            "KeelCore/Trading/OptionChainViewModel.swift",
            "KeelCore/Trading/StrategyBuilderViewModel.swift",
            "KeelCore/ViewModels/WatchlistViewModel.swift",
            "KeelCore/ViewModels/TradeDetailViewModel.swift",
            "KeelCore/ViewModels/ChartsGridViewModel.swift",
            "KeelCore/ViewModels/PortfolioViewModel.swift",
            "KeelCore/ViewModels/TradeChartViewModel.swift",
            // Peek English key builders (all localized via PeekWording -> TradingPhrases)
            "KeelCore/Peek/PeekMarketAndNoticeKinds.swift",
            "KeelCore/Peek/PeekPositionKinds.swift",
            "KeelCore/Peek/PeekRecordedTrade.swift",
            "KeelCore/Peek/PeekOrderAndFillKinds.swift",
            "KeelCore/Peek/PeekWorkingOrders.swift",
            "KeelCore/Peek/PeekStageBuilder.swift"
        ]

        // Explicit allowlist of every file in KeelCore/KeelUI/KeelApp permitted to contain literal `" ET"` or ` ET"` in code:
        let allowedETDisplayLayers: Set<String> = [
            // Non-breaking space helper & English-key parsing/conversion bridges
            "KeelCore/Localizer.swift",
            "KeelCore/PhraseBook.swift",
            "KeelCore/Workspace/EngineText.swift",
            "KeelCore/Workspace/NotificationsViewModel.swift",
            "KeelCore/Workspace/AlertWindowViewModel.swift",
            "KeelCore/Notices/KeelStore+ConnectionNotice.swift",
            "KeelCore/Trading/TradingPhrases.swift",
            "KeelCore/Trading/TradingPhrases+Clock.swift",
            // NY-default fast paths (guarded by localizer.clock.isDefault)
            "KeelCore/ViewModels/TradeDetailViewModel.swift",
            "KeelCore/ViewModels/PortfolioViewModel.swift",
            // A162 deferred replay / chart files
            "KeelCore/ReplayEngine.swift",
            "KeelCore/ReplayTimelineWords.swift",
            "KeelCore/KeelStore+Replay.swift",
            // Peek English key builders (all localized via PeekWording -> TradingPhrases)
            "KeelCore/Peek/PeekMarketAndNoticeKinds.swift",
            "KeelCore/Peek/PeekPositionKinds.swift",
            "KeelCore/Peek/PeekRecordedTrade.swift",
            "KeelCore/Peek/PeekOrderAndFillKinds.swift",
            "KeelCore/Peek/PeekWorkingOrders.swift",
            "KeelCore/Peek/PeekStageBuilder.swift",
            "KeelCore/Peek/PeekAlertKind.swift",
            "KeelCore/Peek/PeekNoticeWords.swift",
            "KeelCore/Peek/PeekPanelViewModel.swift",
            // Result cards (always NY time per TIME.md §2 & §3)
            "KeelCore/Cards/CardWords.swift"
        ]

        let enumerator = try #require(FileManager.default.enumerator(at: sourcesRoot, includingPropertiesForKeys: nil))
        var unexpectedTimeOfDay: [String] = []
        var unexpectedET: [String] = []

        while let fileURL = enumerator.nextObject() as? URL {
            guard fileURL.pathExtension == "swift" else { continue }
            let rel = fileURL.path.replacingOccurrences(of: sourcesRoot.path + "/", with: "")
            let raw = try String(contentsOf: fileURL, encoding: .utf8)
            let codeLines = raw.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
                let s = String(line)
                if let commentRange = s.range(of: "//") {
                    return String(s[..<commentRange.lowerBound])
                }
                return s
            }
            let codeOnly = codeLines.joined(separator: "\n")

            if codeOnly.contains("KeelFormat.timeOfDay"), !allowedTimeOfDay.contains(rel) {
                unexpectedTimeOfDay.append(rel)
            }
            if rel.hasPrefix("KeelApp/") || rel.hasPrefix("KeelUI/") || rel.hasPrefix("KeelCore/") {
                if (codeOnly.contains("\" ET\"") || codeOnly.contains(" ET\"")), !allowedETDisplayLayers.contains(rel) {
                    unexpectedET.append(rel)
                }
            }
        }

        #expect(unexpectedTimeOfDay.isEmpty, "Unexpected KeelFormat.timeOfDay call sites: \(unexpectedTimeOfDay)")
        #expect(unexpectedET.isEmpty, "Unexpected \" ET\" literals in display layers: \(unexpectedET)")
    }

    // MARK: - 7. A198 + A161/A162 Join: Saturday Noon & Sunday 9 PM New York Across Zones & Formats

    @Test("Saturday noon and Sunday 9 PM in New York convert weekend spans, Trading hours column, Filled, Activity, and Replay into chosen zone and format while Weekend heading keeps market days")
    func saturdayNoonAndSunday9PMFollowChosenClock() async throws {
        let satNoon = TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 12, minute: 0)
        let sun9pm = TradeDate(year: 2026, month: 12, day: 27).easternDate(hour: 21, minute: 0)
        let satFill = TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 11, minute: 15)
        let sunFill = TradeDate(year: 2026, month: 12, day: 27).easternDate(hour: 14, minute: 15)
        let enDash = "\u{2013}"
        let zhSat = "\u{5468}\u{516D}"
        let zhSun = "\u{5468}\u{65E5}"
        let zhMon = "\u{5468}\u{4E00}"
        let zhTue = "\u{5468}\u{4E8C}"
        let zhTo = "\u{81F3}"
        let zhShanghai = "\u{4E0A}\u{6D77}"
        let zhWeekendHead = "\u{5468}\u{672B}\u{FF0C}12\u{6708}26\(enDash)27\u{65E5}"

        struct Case {
            let label: String
            let zone: TimeZoneChoice
            let format: TimeFormatChoice
            let language: AppLanguageChoice
            let expectedFactsWeekend: String
            let expectedTradingHoursCol: String
            let expectedSatFillTime: String
            let expectedSunFillTime: String
            let expectedWeekendHead: String
        }

        let cases: [Case] = [
            Case(
                label: "NY 12h EN", zone: .newYork, format: .hour12, language: .english,
                expectedFactsWeekend: "Fri 8:00 PM to Sun 9:00 PM ET",
                expectedTradingHoursCol: "Fri 8:00 PM \(enDash) Mon 8:00 PM",
                expectedSatFillTime: "Sat 11:15 AM",
                expectedSunFillTime: "Sun 2:15 PM",
                expectedWeekendHead: "Weekend, Dec 26\(enDash)27"
            ),
            Case(
                label: "NY 24h EN", zone: .newYork, format: .hour24, language: .english,
                expectedFactsWeekend: "Fri 20:00 to Sun 21:00 ET",
                expectedTradingHoursCol: "Fri 20:00 \(enDash) Mon 20:00",
                expectedSatFillTime: "Sat 11:15",
                expectedSunFillTime: "Sun 14:15",
                expectedWeekendHead: "Weekend, Dec 26\(enDash)27"
            ),
            Case(
                label: "HK 12h EN", zone: .hongKong, format: .hour12, language: .english,
                expectedFactsWeekend: "Sat 9:00 AM to Mon 10:00 AM HKT",
                expectedTradingHoursCol: "Sat 9:00 AM \(enDash) Tue 9:00 AM",
                expectedSatFillTime: "Sun 12:15 AM",
                expectedSunFillTime: "Mon 3:15 AM",
                expectedWeekendHead: "Weekend, Dec 26\(enDash)27"
            ),
            Case(
                label: "Shanghai 24h ZH", zone: .shanghai, format: .hour24, language: .simplifiedChinese,
                expectedFactsWeekend: "\(zhShanghai) \(zhSat) 09:00 \(zhTo) \(zhMon) 10:00",
                expectedTradingHoursCol: "\(zhSat) 09:00 \(enDash) \(zhTue) 09:00",
                expectedSatFillTime: "\(zhSun) 00:15",
                expectedSunFillTime: "\(zhMon) 03:15",
                expectedWeekendHead: zhWeekendHead
            ),
            Case(
                label: "London 12h EN", zone: .london, format: .hour12, language: .english,
                expectedFactsWeekend: "Sat 1:00 AM to Mon 2:00 AM London",
                expectedTradingHoursCol: "Sat 1:00 AM \(enDash) Tue 1:00 AM",
                expectedSatFillTime: "Sat 4:15 PM",
                expectedSunFillTime: "Sun 7:15 PM",
                expectedWeekendHead: "Weekend, Dec 26\(enDash)27"
            ),
            Case(
                label: "LA 12h EN", zone: .losAngeles, format: .hour12, language: .english,
                expectedFactsWeekend: "Fri 5:00 PM to Sun 6:00 PM PT",
                expectedTradingHoursCol: "Fri 5:00 PM \(enDash) Mon 5:00 PM",
                expectedSatFillTime: "Sat 8:15 AM",
                expectedSunFillTime: "Sun 11:15 AM",
                expectedWeekendHead: "Weekend, Dec 26\(enDash)27"
            ),
            Case(
                label: "Sydney 12h EN", zone: .sydney, format: .hour12, language: .english,
                expectedFactsWeekend: "Sat 12:00 PM to Mon 1:00 PM Sydney",
                expectedTradingHoursCol: "Sat 12:00 PM \(enDash) Tue 12:00 PM",
                expectedSatFillTime: "Sun 3:15 AM",
                expectedSunFillTime: "Mon 6:15 AM",
                expectedWeekendHead: "Weekend, Dec 26\(enDash)27"
            )
        ]

        // 1. Saturday noon ET (inside Weekend, Dec 26-27)
        for c in cases {
            let clock = TestClock(now: satNoon)
            let broker = OtherMarketBroker(clock: clock, mode: .normal)
            let dir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a161-sat-\(c.zone.rawValue)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try KeelStore(
                broker: broker,
                clock: clock,
                diskStore: DiskStore(rootDirectory: dir),
                effects: .silent(),
                firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA"])])
            )
            try await store.start()
            try await store.changeSetting(.language(c.language))
            try await store.changeSetting(.timeZone(c.zone))
            try await store.changeSetting(.timeFormat(c.format))
            await store.selectSymbol("ZZTA", page: .trade)
            await store.market.settled()

            let zzta = OtherMarketBroker.contract(for: "ZZTA")
            await broker.emit(.executionRecorded(try OrderExecution(
                execId: "sat-fill-\(c.zone.rawValue)",
                orderId: 901,
                accountId: OtherMarketBroker.accountId,
                contract: zzta,
                side: .buy,
                quantity: 10,
                price: 120.50,
                venue: "IBEOS",
                timestamp: satFill,
                commission: 1.0,
                realizedPnL: 25.0
            )))
            await store.flushBrokerEvents()

            let detail = await store.tradeDetailViewModel(symbol: "ZZTA")
            let hoursSec = try #require(detail.facts.sections.first { $0.id == "hours" })
            let wkRow = try #require(hoursSec.rows.first { $0.id.contains(":weekend") })
            #expect(wkRow.value == c.expectedFactsWeekend, "[\(c.label)] Sat noon Facts weekend: '\(wkRow.value)'")

            let pf = await store.portfolioViewModel()
            let filledSec = try #require(pf.filledTab.daySections.first { $0.tradeDate == TradeDate(year: 2026, month: 12, day: 28) })
            #expect(filledSec.dayLabel == c.expectedWeekendHead, "[\(c.label)] Sat noon Filled heading: '\(filledSec.dayLabel)'")
            let filledRow = try #require(filledSec.rows.first { $0.executionId == "sat-fill-\(c.zone.rawValue)" })
            #expect(filledRow.timeLabel == c.expectedSatFillTime, "[\(c.label)] Sat noon Filled time: '\(filledRow.timeLabel)'")

            let actGrp = try #require(detail.activity.dayGroups.first { $0.rows.contains { $0.referenceId == "sat-fill-\(c.zone.rawValue)" } })
            #expect(actGrp.title == c.expectedWeekendHead, "[\(c.label)] Sat noon Activity heading: '\(actGrp.title)'")
            let actRow = try #require(actGrp.rows.first { $0.referenceId == "sat-fill-\(c.zone.rawValue)" })
            #expect(actRow.timeLabel == c.expectedSatFillTime, "[\(c.label)] Sat noon Activity time: '\(actRow.timeLabel)'")

            // Portfolio Trading hours column across weekend-bearing Monday Dec 28
            let wkColVal = PortfolioColumnValue.hoursAcrossDays(
                start: EasternWallTime(calendarDate: TradeDate(year: 2026, month: 12, day: 25), minuteOfDay: 1_200),
                end: EasternWallTime(calendarDate: TradeDate(year: 2026, month: 12, day: 28), minuteOfDay: 1_200)
            )
            let wkColText = store.columnText(wkColVal, isGain: false, isOption: false).0
            #expect(wkColText == c.expectedTradingHoursCol, "[\(c.label)] Trading hours col: '\(wkColText)'")

            // Replay timeline date stays Sat, Dec 26 (market weekend calendar date) while time follows chosen zone
            let timeline = store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40)
            let expectedSatDate = c.language == .simplifiedChinese ? "12\u{6708}26\u{65E5} \(zhSat)" : "Sat, Dec 26"
            #expect(timeline.dateLabel == expectedSatDate, "[\(c.label)] Sat noon Replay date: '\(timeline.dateLabel)'")
            if !c.zone.resolvedTimeZone().identifier.contains("New_York") {
                #expect(!timeline.timeLabelET.contains(" ET"), "[\(c.label)] Sat noon Replay time leaked ET: '\(timeline.timeLabelET)'")
            }
            await store.shutdown()
        }

        // 2. Sunday 9:00 PM ET (overnight for Mon Dec 28 has started; weekend fill retains chosen-zone weekday)
        for c in cases {
            let clock = TestClock(now: sun9pm)
            let broker = OtherMarketBroker(clock: clock, mode: .normal)
            let dir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a161-sun-\(c.zone.rawValue)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try KeelStore(
                broker: broker,
                clock: clock,
                diskStore: DiskStore(rootDirectory: dir),
                effects: .silent(),
                firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA"])])
            )
            try await store.start()
            try await store.changeSetting(.language(c.language))
            try await store.changeSetting(.timeZone(c.zone))
            try await store.changeSetting(.timeFormat(c.format))
            await store.selectSymbol("ZZTA", page: .trade)
            await store.market.settled()

            let zzta = OtherMarketBroker.contract(for: "ZZTA")
            await broker.emit(.executionRecorded(try OrderExecution(
                execId: "sun-fill-\(c.zone.rawValue)",
                orderId: 902,
                accountId: OtherMarketBroker.accountId,
                contract: zzta,
                side: .buy,
                quantity: 10,
                price: 120.50,
                venue: "IBEOS",
                timestamp: sunFill,
                commission: 1.0,
                realizedPnL: 35.0
            )))
            await store.flushBrokerEvents()

            let pf = await store.portfolioViewModel()
            let filledSec = try #require(pf.filledTab.daySections.first { $0.tradeDate == TradeDate(year: 2026, month: 12, day: 28) })
            let expectedMonHead = c.language == .simplifiedChinese ? "12\u{6708}28\u{65E5} \(zhMon)" : "Mon, Dec 28"
            #expect(filledSec.dayLabel == expectedMonHead, "[\(c.label)] Sun 9pm Filled heading: '\(filledSec.dayLabel)'")
            let filledRow = try #require(filledSec.rows.first { $0.executionId == "sun-fill-\(c.zone.rawValue)" })
            #expect(filledRow.timeLabel == c.expectedSunFillTime, "[\(c.label)] Sun 9pm Filled time: '\(filledRow.timeLabel)'")

            let detail = await store.tradeDetailViewModel(symbol: "ZZTA")
            let actRow = try #require(detail.activity.dayGroups.flatMap(\.rows).first { $0.referenceId == "sun-fill-\(c.zone.rawValue)" })
            #expect(actRow.timeLabel == c.expectedSunFillTime, "[\(c.label)] Sun 9pm Activity time: '\(actRow.timeLabel)'")

            let timeline = store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40)
            #expect(timeline.dateLabel == expectedMonHead, "[\(c.label)] Sun 9pm Replay date: '\(timeline.dateLabel)'")
            await store.shutdown()
        }
    }
}
