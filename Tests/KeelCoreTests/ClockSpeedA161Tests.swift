// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Release-build speed benchmark and cache-invalidation tests for A161/A162 display clocks.
///
/// The speed benchmark is a no-op unless `KEEL_A161_SPEED` is set in the environment (to `"1"` or a report output file path).
@Suite("A161/A162 Display Clock Speed & Cache Invalidation", .serialized)
@MainActor
struct ClockSpeedA161Tests {
    private static func median(_ samples: [Double]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2)
            ? (sorted[mid - 1] + sorted[mid]) * 0.5
            : sorted[mid]
    }

    private static func microseconds(_ duration: Duration) -> Double {
        let comps = duration.components
        return Double(comps.seconds) * 1_000_000.0 + Double(comps.attoseconds) / 1_000_000_000_000.0
    }

    // MARK: - 1. Release-Build Speed Benchmark (Gated by KEEL_A161_SPEED)

    @Test("Release benchmark: changed quote in lists, incoming tick, and prints across NY and HK (off unless KEEL_A161_SPEED is set)")
    func clockSpeedBenchmark() async throws {
        guard let target = ProcessInfo.processInfo.environment["KEEL_A161_SPEED"], !target.isEmpty else { return }

        struct Variant {
            let tag: String
            let language: AppLanguageChoice
            let zone: TimeZoneChoice
            let format: TimeFormatChoice
            let store: KeelStore
            let broker: SimulatedBroker
            let dir: URL
        }

        let specs: [(String, AppLanguageChoice, TimeZoneChoice, TimeFormatChoice)] = [
            ("en-ny12", .english, .newYork, .hour12),
            ("en-hk12", .english, .hongKong, .hour12),
            ("en-hk24", .english, .hongKong, .hour24),
            ("zh-ny12", .simplifiedChinese, .newYork, .hour12),
            ("zh-hk12", .simplifiedChinese, .hongKong, .hour12),
            ("zh-hk24", .simplifiedChinese, .hongKong, .hour24)
        ]

        var variants: [Variant] = []
        defer {
            for v in variants {
                try? FileManager.default.removeItem(at: v.dir)
            }
        }

        for (tag, lang, zone, fmt) in specs {
            let clock = TestClock()
            let broker = SimulatedBroker(clock: clock)
            var settings = KeelSettings(language: lang)
            settings.timeZone = zone
            settings.timeFormat = fmt
            let (store, dir) = try await KeelStore.makeIsolated(
                broker: broker,
                simulationControl: broker,
                clock: clock,
                initialSettings: settings
            )
            try await store.start()
            await store.setPortfolioColumnVisible(.tradingHours, isVisible: true)
            await store.setPortfolioColumnVisible(.regularHours, isVisible: true)
            store.selectPortfolioTab(.positions)
            _ = store.portfolioViewModelImmediate()
            _ = await store.watchlistViewModel()
            _ = await store.tradeDetailViewModel()
            variants.append(Variant(tag: tag, language: lang, zone: zone, format: fmt, store: store, broker: broker, dir: dir))
        }
        defer {
            let stores = variants.map(\.store)
            Task { @MainActor in
                for s in stores { await s.shutdown() }
            }
        }

        let turns = 40
        let clock = ContinuousClock()

        // 1. Changed quote in lists (10x Portfolio immediate + Watchlist rebuild per turn, alternating variants)
        var listTotals: [String: [Double]] = [:]
        var portfolioOnly: [String: [Double]] = [:]
        var portfolioAllTabs: [String: [Double]] = [:]
        var accountHeaderOnly: [String: [Double]] = [:]
        var watchlistOnly: [String: [Double]] = [:]
        var ordersTabOnly: [String: [Double]] = [:]
        var filledTabOnly: [String: [Double]] = [:]
        var galleryOnly: [String: [Double]] = [:]

        // Warmup
        for v in variants {
            await v.broker.stepTick()
            await v.store.flushBrokerEvents(cycles: 2)
            _ = v.store.portfolioViewModelImmediate()
            _ = await v.store.watchlistViewModel()
        }

        for turn in 0..<turns {
            let order = turn.isMultiple(of: 2) ? variants : variants.reversed()
            for v in order {
                await v.broker.stepTick()
                await v.store.flushBrokerEvents(cycles: 2)

                let dBoth = await clock.measure {
                    for _ in 0..<10 {
                        _ = v.store.portfolioViewModelImmediate()
                        _ = await v.store.watchlistViewModel()
                    }
                }
                listTotals[v.tag, default: []].append(Self.microseconds(dBoth))

                let dPf = clock.measure {
                    for _ in 0..<10 {
                        _ = v.store.portfolioViewModelImmediate()
                    }
                }
                portfolioOnly[v.tag, default: []].append(Self.microseconds(dPf))

                let dWl = await clock.measure {
                    for _ in 0..<10 {
                        _ = await v.store.watchlistViewModel()
                    }
                }
                watchlistOnly[v.tag, default: []].append(Self.microseconds(dWl))

                let dAcct = clock.measure {
                    for _ in 0..<10 {
                        _ = v.store.accountHeaderViewModel()
                    }
                }
                accountHeaderOnly[v.tag, default: []].append(Self.microseconds(dAcct))

                let dFull = await clock.measure {
                    for _ in 0..<5 {
                        _ = await v.store.portfolioViewModel()
                    }
                }
                portfolioAllTabs[v.tag, default: []].append(Self.microseconds(dFull))

                v.store.selectPortfolioTab(.orders)
                let dOrd = clock.measure {
                    for _ in 0..<5 {
                        _ = v.store.portfolioViewModelImmediate()
                    }
                }
                ordersTabOnly[v.tag, default: []].append(Self.microseconds(dOrd))

                v.store.selectPortfolioTab(.filled)
                let dFill = clock.measure {
                    for _ in 0..<5 {
                        _ = v.store.portfolioViewModelImmediate()
                    }
                }
                filledTabOnly[v.tag, default: []].append(Self.microseconds(dFill))

                v.store.selectPortfolioTab(.positions)
                v.store.setDisplayMode(.gallery, for: .portfolio)
                let dGal = clock.measure {
                    for _ in 0..<5 {
                        _ = v.store.portfolioViewModelImmediate()
                    }
                }
                galleryOnly[v.tag, default: []].append(Self.microseconds(dGal))
                v.store.setDisplayMode(.list, for: .portfolio)
            }
        }

        // 2. Incoming tick on Trade & Page of prints (EN NY12 / HK12 / HK24)
        let enVariants = Array(variants.prefix(3))
        var tradeTicks: [String: [Double]] = [:]
        var tradePrints: [String: [Double]] = [:]
        for turn in 0..<turns {
            let order = turn.isMultiple(of: 2) ? enVariants : enVariants.reversed()
            for v in order {
                let dTick = await clock.measure {
                    for _ in 0..<20 {
                        await v.broker.stepTick()
                        await v.store.flushBrokerEvents(cycles: 2)
                        _ = await v.store.tradeDetailViewModel()
                    }
                }
                tradeTicks[v.tag, default: []].append(Self.microseconds(dTick))

                let dPrints = await clock.measure {
                    for _ in 0..<20 {
                        _ = await v.store.tradeDetailViewModel()
                    }
                }
                tradePrints[v.tag, default: []].append(Self.microseconds(dPrints))
            }
        }

        var lines: [String] = []
        lines.append("=== A161/A162 Speed Benchmark (median of \(turns) alternating turns, us) ===")
        func reportSection(_ name: String, _ map: [String: [Double]], baselineTag: String, tags: [String]) {
            let base = Self.median(map[baselineTag] ?? [])
            var parts: [String] = []
            for tag in tags {
                let med = Self.median(map[tag] ?? [])
                let pct = base > 0 ? ((med - base) / base) * 100.0 : 0
                parts.append(String(format: "%@=%.1f us (%+.2f%%)", tag, med, pct))
            }
            lines.append("\(name): " + parts.joined(separator: " | "))
        }

        let enTags = ["en-ny12", "en-hk12", "en-hk24"]
        let zhTags = ["zh-ny12", "zh-hk12", "zh-hk24"]
        reportSection("EN Lists (10x Pf+Wl)", listTotals, baselineTag: "en-ny12", tags: enTags)
        reportSection("ZH Lists (10x Pf+Wl)", listTotals, baselineTag: "zh-ny12", tags: zhTags)
        reportSection("EN Portfolio immediate (10x)", portfolioOnly, baselineTag: "en-ny12", tags: enTags)
        reportSection("ZH Portfolio immediate (10x)", portfolioOnly, baselineTag: "zh-ny12", tags: zhTags)
        reportSection("EN Watchlist (10x)", watchlistOnly, baselineTag: "en-ny12", tags: enTags)
        reportSection("ZH Watchlist (10x)", watchlistOnly, baselineTag: "zh-ny12", tags: zhTags)
        reportSection("EN AccountHeader (10x)", accountHeaderOnly, baselineTag: "en-ny12", tags: enTags)
        reportSection("ZH AccountHeader (10x)", accountHeaderOnly, baselineTag: "zh-ny12", tags: zhTags)
        reportSection("EN Portfolio ALL tabs (5x)", portfolioAllTabs, baselineTag: "en-ny12", tags: enTags)
        reportSection("ZH Portfolio ALL tabs (5x)", portfolioAllTabs, baselineTag: "zh-ny12", tags: zhTags)
        reportSection("EN Orders tab (5x)", ordersTabOnly, baselineTag: "en-ny12", tags: enTags)
        reportSection("EN Filled tab (5x)", filledTabOnly, baselineTag: "en-ny12", tags: enTags)
        reportSection("EN Gallery (5x)", galleryOnly, baselineTag: "en-ny12", tags: enTags)
        reportSection("EN Trade 20 ticks", tradeTicks, baselineTag: "en-ny12", tags: enTags)
        reportSection("EN TradeDetail 20 pages", tradePrints, baselineTag: "en-ny12", tags: enTags)

        let report = lines.joined(separator: "\n") + "\n"
        print(report)
        if target.contains("/") || target.hasSuffix(".txt") {
            try report.write(toFile: target, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - 2. Cache Invalidation Across Zone, Format, Language, Day, and System Zone Changes

    @Test("Changing zone, format, language, day, or system zone invalidates every cached time string across all pages")
    func cachesInvalidateOnEveryClockAndDateChange() async throws {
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

        await store.selectSymbol("NVDA", page: .trade)
        for _ in 0..<4 {
            await broker.stepTick()
            await store.flushBrokerEvents(cycles: 3)
        }

        // 1. New York 12-hour EN (include Trading hours column to verify .hours WrittenCells invalidation too)
        await store.setPortfolioColumnVisible(.tradingHours, isVisible: true)
        let pfNY12 = await store.portfolioViewModel()
        #expect(pfNY12.accountHeader.freshnessStamp.contains("PM"))
        #expect(pfNY12.filledTab.daySections.first?.rows.first?.timeLabel.contains("PM") == true)
        let hoursColNY12 = pfNY12.positionsTab.rows.first?.cells.first(where: { $0.columnKey == PortfolioColumnId.tradingHours.rawValue })?.text ?? ""
        #expect(hoursColNY12.contains("PM") && hoursColNY12.contains("8:00"), "got \(hoursColNY12)")
        let tdNY12 = await store.tradeDetailViewModel(symbol: "NVDA")
        let factsNY12 = tdNY12.facts.sections.flatMap(\.rows).map(\.value).joined(separator: " ")
        #expect(factsNY12.contains("PM") || factsNY12.contains("AM"), "got \(factsNY12)")

        // 2. Switch to Hong Kong 12-hour EN -> must update everywhere including .hours WrittenCells
        try await store.changeSetting(.timeZone(.hongKong))
        let pfHK12 = await store.portfolioViewModel()
        #expect(pfHK12.accountHeader.freshnessStamp.contains("Sat") && pfHK12.accountHeader.freshnessStamp.contains("AM"))
        #expect(pfHK12.filledTab.daySections.first?.rows.first?.timeLabel.contains("AM") == true)
        #expect(pfHK12.positionsTab.headers.compactMap(\.tooltip).contains { $0.contains("HKT") })
        let hoursColHK12 = pfHK12.positionsTab.rows.first?.cells.first(where: { $0.columnKey == PortfolioColumnId.tradingHours.rawValue })?.text ?? ""
        #expect(hoursColHK12.contains("9:00 AM"), "got \(hoursColHK12)")
        let tdHK12 = await store.tradeDetailViewModel(symbol: "NVDA")
        let factsHK12 = tdHK12.facts.sections.flatMap(\.rows).map(\.value).joined(separator: " ")
        #expect(factsHK12.contains("HKT"), "got \(factsHK12)")
        let notifHK12 = NotificationsViewModel(store: store)
        #expect(notifHK12.pageGroups.flatMap(\.rows).allSatisfy { !$0.timeText.contains("ET") })

        // 3. Switch to 24-hour -> AM/PM disappears everywhere including .hours WrittenCells
        try await store.changeSetting(.timeFormat(.hour24))
        let pfHK24 = await store.portfolioViewModel()
        #expect(!pfHK24.accountHeader.freshnessStamp.contains("AM") && !pfHK24.accountHeader.freshnessStamp.contains("PM"))
        #expect(pfHK24.filledTab.daySections.first?.rows.allSatisfy { !$0.timeLabel.contains("AM") && !$0.timeLabel.contains("PM") } == true)
        let hoursColHK24 = pfHK24.positionsTab.rows.first?.cells.first(where: { $0.columnKey == PortfolioColumnId.tradingHours.rawValue })?.text ?? ""
        #expect(hoursColHK24.contains("09:00") && !hoursColHK24.contains("AM") && !hoursColHK24.contains("PM"), "got \(hoursColHK24)")
        let tdHK24 = await store.tradeDetailViewModel(symbol: "NVDA")
        let factsHK24 = tdHK24.facts.sections.flatMap(\.rows).map(\.value).joined(separator: " ")
        #expect(!factsHK24.contains("AM") && !factsHK24.contains("PM") && factsHK24.contains("HKT"), "got \(factsHK24)")

        // 4. Switch language to Simplified Chinese -> localized HK zone name & Chinese column help
        try await store.changeSetting(.language(.simplifiedChinese))
        let pfZH = await store.portfolioViewModel()
        #expect(store.localizer.tradingHoursColumnHelp.contains("\u{9999}\u{6E2F}"))
        #expect(pfZH.accountHeader.freshnessStamp.contains("\u{5468}\u{516D}")) // "Sat" in ZH

        // 5. Switch to System and refresh System time zone live (Tokyo -> London)
        try await store.changeSetting(.language(.english))
        try await store.changeSetting(.timeFormat(.hour12))
        try await store.changeSetting(.timeZone(.system))
        store.refreshSystemTimeZone(TimeZone(identifier: "Asia/Tokyo")!)
        #expect(store.phraseBook.toolbarSessionStatus(schedule: .usEquities, at: clock.now).contains("JST"))
        let pfTokyo = await store.portfolioViewModel()
        #expect(pfTokyo.accountHeader.freshnessStamp.contains("Sat 3:"))

        store.refreshSystemTimeZone(TimeZone(identifier: "Europe/London")!)
        #expect(store.phraseBook.toolbarSessionStatus(schedule: .usEquities, at: clock.now).contains("London"))
        let pfLondon = await store.portfolioViewModel()
        #expect(pfLondon.accountHeader.freshnessStamp.contains("6:") && pfLondon.accountHeader.freshnessStamp.contains("PM"))

        // 6. Advance calendar day across DST boundary (Dec 4 -> Mar 16, 2027, US EDT while London still GMT!)
        clock.advance(by: .seconds(102 * 86_400)) // ~Mar 16, 2027
        let toolbarGap = store.phraseBook.toolbarSessionStatus(schedule: .usEquities, at: clock.now)
        #expect(toolbarGap.contains("8:00 PM London"), "got \(toolbarGap)")
        let phrasesMar = TradingPhrases(localizer: store.localizer, now: clock.now)
        #expect(phrasesMar.text("Regular hours, closes 4:00 PM ET").contains("8:00 PM London"))
    }
}
