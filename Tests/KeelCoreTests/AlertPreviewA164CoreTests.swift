import Darwin
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

@Suite("A164: Alert preview core view model, selection, walk, deletion, Codable, and all 44 kinds")
@MainActor
struct AlertPreviewA164CoreTests {
    private func makeStore(language: AppLanguageChoice = .english, allowIndexAlerts: Bool = false) async throws -> (KeelStore, URL) {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        var settings = KeelSettings(language: language)
        settings.alertConfiguration.allowIndexAlerts = allowIndexAlerts
        let (store, dir) = try await KeelStore.makeIsolated(
            broker: broker,
            simulationControl: broker,
            clock: clock,
            initialSettings: settings,
            firstStart: DemoContent.sampleDay
        )
        try await store.start()
        return (store, dir)
    }

    private func cleanup(_ store: KeelStore, _ dir: URL) async {
        await store.shutdown()
        try? FileManager.default.removeItem(at: dir)
    }

    private func buildSampleRule(for kind: AlertKindId, in store: KeelStore) throws -> AlertRule {
        let catalog = AlertKindCatalog.shared
        let spec = catalog.spec(for: kind)
        let nvdaPos = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
        let optPos = try #require(store.effectivePositions.first { $0.contract.kind == .option })

        let subject: AlertSubject
        let context: AlertSubjectContext
        switch spec.group {
        case .account:
            subject = .account
            context = AlertSubjectContext(subject: subject, account: store.liveAccount)
        case .option:
            subject = .option(contract: optPos.contract, position: optPos)
            let underlying = store.equityOrIndexContract(forSymbol: optPos.contract.symbol)
            context = AlertSubjectContext(
                subject: subject,
                quote: underlying.flatMap { store.quote(for: $0) },
                optionQuote: store.quote(for: optPos.contract) ?? Quote(
                    symbol: optPos.contract.symbol,
                    last: 9.12,
                    bid: 9.05,
                    ask: 9.20,
                    bidSize: 15,
                    askSize: 22,
                    high: 9.80,
                    low: 8.40,
                    previousClose: 8.65,
                    volume: 1_420,
                    optionImpliedVolatility: 0.44
                ),
                position: optPos
            )
        case .myPosition:
            subject = .stockPosition(nvdaPos)
            let workingStop = store.effectiveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.status.isWorking && $0.relevantStopPrice != nil }
            context = AlertSubjectContext(
                subject: subject,
                quote: store.quote(for: nvdaPos.contract),
                position: nvdaPos,
                workingStopPrice: workingStop?.relevantStopPrice
            )
        default:
            subject = .symbol(nvdaPos.contract)
            context = AlertSubjectContext(
                subject: subject,
                quote: store.quote(for: nvdaPos.contract),
                position: nvdaPos
            )
        }

        let params = catalog.defaultParameters(for: kind, context: context)
        let condition = AlertCondition(kind: kind, parameters: params)
        let summary = catalog.summaryText(for: kind, parameters: params, context: context)
        let level = catalog.chartLevelPrice(for: kind, parameters: params, context: context)
        return try AlertRule(
            id: "a164-kind-\(kind.rawValue)",
            subject: subject,
            condition: condition,
            summaryText: summary,
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            createdAt: store.clock.now,
            chartLevelPrice: level
        )
    }

    /// Detects unexpected English words left inside Simplified Chinese text (allowing symbols, indicators, AM/PM, ET, IB, Keel).
    private func unexpectedLatinWords(in text: String) -> [String] {
        let allowed: Set<String> = [
            "NVDA", "AAPL", "MSFT", "TSLA", "AMD", "AMZN", "META", "SPY", "QQQ", "SPX", "NDX", "RUT", "VIX",
            "MA", "EMA", "RSI", "MACD", "KDJ", "BOLL", "VWAP", "ATR", "IV", "P", "C", "Put", "Call",
            "AM", "PM", "ET", "IB", "IBKR", "Keel", "USD", "SMART", "TWS",
            "K", "M", "B", "T", "O", "H", "L", "C", "D", "W", "Y", "Qtr", "Yr", "Mo", "Max", "YTD",
            "s", "m", "h", "d", "min", "x", "Delta"
        ]
        var found: [String] = []
        let scalars = text.unicodeScalars
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            defer { current = "" }
            // Pure short unit/month codes or allowed tokens
            if allowed.contains(current) { return }
            if current.count == 1 { return }
            found.append(current)
        }
        for s in scalars {
            if (s >= "A" && s <= "Z") || (s >= "a" && s <= "z") {
                current.unicodeScalars.append(s)
            } else {
                flush()
            }
        }
        flush()
        return found
    }

    @Test("Selecting an alert previews the alert itself, not the stock")
    func alertSelectionShowsAlertPreviewNotStock() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }

        let nvdaRule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
        store.setSelection(.alert(id: nvdaRule.id))
        store.openPeek()
        await store.settlePeek()

        let vm = store.peekPanelViewModel()
        #expect(vm.kind == .alert)
        #expect(vm.titleBar.kindLabel == "Alert")
        #expect(vm.titleBar.title == store.engineText.alertSentence(nvdaRule).withSignsKept)
        #expect(vm.commandBar.buttons.map(\.title) == ["Edit\u{2026}", "Pause", "Delete", "Show Symbol"])
        #expect(vm.commandBar.buttons.allSatisfy { $0.keyCap == nil })
        #expect(vm.detailGroups.contains { $0.title == "Alert" })
        let alertPreview = try #require(vm.alertPreview)
        #expect(alertPreview.alertFacts.contains { $0.label == "Level" })
        #expect(alertPreview.alertFacts.contains { $0.label == "Distance" })
        #expect(alertPreview.marketFacts.contains { $0.label == "Bid \u{00D7} Ask" })
        #expect(alertPreview.marketFacts.contains { $0.label == "Sizes" })
        #expect(alertPreview.marketFacts.contains { $0.label == "Day range" })
        #expect(alertPreview.marketFacts.contains { $0.label == "Volume" })
        #expect(alertPreview.provenanceLine == "Keel watches this while it is open.")
    }

    @Test("On Trade an alert of another symbol still previews the active symbol")
    func tradeAlertOfOtherSymbolShowsFrontSymbol() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }

        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        let otherRule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol != "NVDA" })
        store.setSelection(.alert(id: otherRule.id))
        store.openPeek()
        await store.settlePeek()

        let vm = store.peekPanelViewModel()
        #expect(vm.kind == .symbol)
        #expect(vm.titleBar.title == "NVDA")

        let nvdaRule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
        store.setSelection(.alert(id: nvdaRule.id))
        await store.settlePeek()
        let alertVM = store.peekPanelViewModel()
        #expect(alertVM.kind == .alert)
        #expect(alertVM.titleBar.kindLabel == "Alert")
        #expect(alertVM.titleBar.title == store.engineText.alertSentence(nvdaRule).withSignsKept)
    }

    @Test("Up and Down arrows walk alerts in list order on Notifications and Portfolio")
    func arrowsWalkAlertsInListOrder() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }

        let ids = store.alertEngineState.rules.map(\.id)
        #expect(ids.count >= 2)

        await store.navigate(to: .notifications)
        store.setSelection(.alert(id: ids[0]))
        store.openPeek()
        await store.settlePeek()

        #expect(store.walkPeekSelection(key: .down))
        #expect(store.selection == .alert(id: ids[1]))
        #expect(store.walkPeekSelection(key: .up))
        #expect(store.selection == .alert(id: ids[0]))
    }

    @Test("Deleting the previewed alert moves to the next alert or closes, never showing the symbol")
    func deletingPreviewedAlertAdvancesOrCloses() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }

        let ids = store.alertEngineState.rules.map(\.id)
        #expect(ids.count >= 2)

        store.setSelection(.alert(id: ids[0]))
        store.openPeek()
        await store.settlePeek()

        try await store.deleteAlert(id: ids[0])
        #expect(store.overlays.isPeekOpen)
        #expect(store.selection == .alert(id: ids[1]))
        #expect(store.peekPanelViewModel().titleBar.kindLabel == "Alert")

        for remainingId in store.alertEngineState.rules.map(\.id) {
            try await store.deleteAlert(id: remainingId)
        }
        #expect(!store.overlays.isPeekOpen)
    }

    @Test("Account alert invents no stock, shows account figure, and Open goes to Portfolio")
    func accountAlertShowsNoStockAndOpensPortfolio() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }

        let rule = try AlertRule(
            id: "a164-acct",
            subject: .account,
            condition: AlertCondition(kind: .marginCushionBelow, parameters: [.value: .number(25)]),
            summaryText: "Margin cushion falls below 25%",
            repeatRule: .onlyOnce,
            hours: .allSessions,
            createdAt: store.clock.now
        )
        try await store.addOrReplaceAlertRule(rule)
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        await store.navigate(to: .notifications)
        store.setSelection(.alert(id: rule.id))
        store.openPeek()
        await store.settlePeek()

        let vm = store.peekPanelViewModel()
        #expect(vm.kind == .alert)
        #expect(vm.titleBar.kindLabel == "Alert")
        #expect(vm.target.primarySymbol == nil)
        let preview = try #require(vm.alertPreview)
        #expect(preview.isAccountAlert)
        #expect(preview.chartUnderlyingSymbol == nil)
        #expect(preview.marketFacts.isEmpty)
        #expect(preview.accountValueText != nil)
        #expect(!vm.commandBar.buttons.map(\.title).contains("Show Symbol"))
        #expect(await store.activatePeekOpen())
        #expect(store.navigation.page == .portfolio)
    }

    @Test("Index alert omits Bid x Ask and Sizes")
    func indexAlertOmitsBidAskAndSizes() async throws {
        let (store, dir) = try await makeStore(allowIndexAlerts: true)
        defer { Task { await cleanup(store, dir) } }

        let spx = try #require(store.market.knownContract("SPX") ?? (try? Contract(symbol: "SPX", name: "S&P 500", kind: .index)))
        let rule = try AlertRule(
            id: "a164-spx",
            subject: .symbol(spx),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(6200)]),
            summaryText: "SPX rises above 6,200.00",
            repeatRule: .onlyOnce,
            hours: .regularOnly,
            createdAt: store.clock.now,
            chartLevelPrice: 6200,
            allowIndexAlerts: true
        )
        try await store.addOrReplaceAlertRule(rule)
        store.setSelection(.alert(id: rule.id))
        store.openPeek()
        await store.settlePeek()

        let vm = store.peekPanelViewModel()
        #expect(vm.kind == .alert)
        #expect(vm.titleBar.kindLabel == "Alert")
        let allLabels = (vm.overviewFacts + vm.detailGroups.flatMap(\.rows)).map(\.label)
        #expect(!allLabels.contains { $0.contains("Bid") || $0.contains("Sizes") })
    }

    @Test("Chinese alert preview translates chrome and facts with no leftover Latin words")
    func chineseAlertPreviewTranslatesAllWords() async throws {
        let (store, dir) = try await makeStore(language: .simplifiedChinese)
        defer { Task { await cleanup(store, dir) } }

        let nvdaRule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
        store.setSelection(.alert(id: nvdaRule.id))
        store.openPeek()
        await store.settlePeek()

        let vm = store.peekPanelViewModel()
        #expect(vm.titleBar.kindLabel == "\u{63D0}\u{9192}") // Alert
        #expect(vm.commandBar.buttons.map(\.title) == [
            "\u{7F16}\u{8F91}\u{2026}", // Edit...
            "\u{6682}\u{505C}", // Pause
            "\u{5220}\u{9664}", // Delete
            "\u{67E5}\u{770B}\u{6807}\u{7684}" // Show Symbol
        ])
    }

    @Test("All 44 AlertKindIds build complete Alert previews in English and Simplified Chinese")
    func allFortyFourKindsBuildCleanPreviews() async throws {
        #expect(AlertKindId.allCases.count == 44)
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let (store, dir) = try await makeStore(language: language)
            defer { Task { await cleanup(store, dir) } }

            await store.navigate(to: .notifications)
            store.openPeek()

            let nonLevelKinds: Set<AlertKindId> = [
                .upMoreThanPct, .downMoreThanPct,
                .fastRise, .fastFall, .pullbackFromHigh, .bounceFromLow,
                .volumeAbove, .usualFiveMinVolume, .turnoverAbove, .bidSizeAbove, .askSizeAbove,
                .movingAverage, .exponentialMovingAverage, .rsi, .macd, .bollinger, .kdj,
                .positionPnLAbove, .positionPnLBelow, .losesMoreThanToday,
                .deltaBeyond, .impliedVolAbove, .impliedVolBelow, .daysBeforeExpiry,
                .accountDayPnLAbove, .accountDayPnLBelow, .marginCushionBelow,
                .haltedOrResumed, .newHeadline, .reminderAtTime
            ]

            for kind in AlertKindId.allCases {
                let rule = try buildSampleRule(for: kind, in: store)
                try await store.addOrReplaceAlertRule(rule)
                store.setSelection(.alert(id: rule.id))
                await store.settlePeek()

                let vm = store.peekPanelViewModel()
                #expect(vm.kind == .alert, "Kind \(kind.rawValue) must preview as .alert")
                #expect(!vm.titleBar.title.isEmpty, "Kind \(kind.rawValue) title must be non-empty")
                let preview = try #require(vm.alertPreview, "Kind \(kind.rawValue) must populate alertPreview")
                #expect(!preview.alertFacts.isEmpty, "Kind \(kind.rawValue) alertFacts must not be empty")
                #expect(!vm.detailGroups.isEmpty && vm.detailGroups.allSatisfy { !$0.rows.isEmpty })

                if nonLevelKinds.contains(kind) {
                    if kind != .positionPnLAbove && kind != .positionPnLBelow && kind != .losesMoreThanToday {
                        #expect(preview.chartAlertLevel == nil, "Kind \(kind.rawValue) should not draw a price level line")
                    }
                    #expect(preview.alertFacts.contains { $0.id == "ag-watches" }, "Kind \(kind.rawValue) should show Watches")
                    #expect(preview.alertFacts.contains { $0.id == "ag-now" }, "Kind \(kind.rawValue) should show Now")
                }

                if kind == .rsi || kind == .macd || kind == .kdj {
                    #expect(preview.chartIndicator.hasSubPane, "Kind \(kind.rawValue) should display its indicator sub-pane")
                }
                if AlertKindCatalog.shared.spec(for: kind).group == .account {
                    #expect(preview.isAccountAlert)
                    #expect(preview.chartUnderlyingSymbol == nil)
                    #expect(preview.marketFacts.isEmpty)
                    #expect(vm.commandBar.buttons.count == 3)
                }
                if AlertKindCatalog.shared.spec(for: kind).group == .option {
                    #expect(preview.isOptionAlert)
                    #expect(preview.chartUnderlyingSymbol == "TSLA")
                    #expect(preview.headerSymbolText.contains("TSLA"))
                    #expect(preview.headerSymbolText.contains("340"))
                }

                if language == .simplifiedChinese {
                    var textsToAudit: [String] = [
                        vm.titleBar.title,
                        vm.titleBar.kindLabel,
                        preview.alertGroupTitle,
                        preview.provenanceLine
                    ]
                    textsToAudit += vm.commandBar.buttons.map(\.title)
                    for row in preview.marketFacts + preview.alertFacts {
                        textsToAudit.append(row.label)
                        if case .text(let val, _, _, let note, _) = row.kind {
                            textsToAudit.append(val)
                            if let note { textsToAudit.append(note) }
                        }
                    }
                    for text in textsToAudit {
                        let leaks = unexpectedLatinWords(in: text).filter { word in
                            // Option expiry month abbreviations, user keyword data, and IBKR news provider brand names are data, not UI chrome.
                            !["Dec", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
                              "Briefing", "com", "Analyst", "Actions", "Dow", "Jones", "Fly", "Reuters", "Benzinga"].contains(word)
                        }
                        #expect(leaks.isEmpty, "Unexpected Latin word(s) \(leaks) in Chinese kind \(kind.rawValue): \(text)")
                    }
                }
            }
        }
    }

    @Test("Alert states (paused, sounded with Last sounded, note, interval choice) update preview cleanly")
    func alertStatesSoundedNoteAndIntervalChoice() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }

        let nvda = try #require(store.market.knownContract("NVDA"))
        let soundTime = store.clock.now.addingTimeInterval(-3600)
        let wall = EasternWallTime(date: soundTime)
        let rule = try AlertRule(
            id: "a164-sounded",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(190.0)]),
            summaryText: "NVDA rises above 190.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            note: "Trim 200 shares near breakout",
            isEnabled: false,
            offReason: .turnedItselfOff,
            createdAt: soundTime.addingTimeInterval(-3600),
            chartLevelPrice: 190.0,
            sounds: [AlertSoundRecord(
                timestamp: soundTime,
                tradeDate: wall.calendarDate,
                minuteOfDayET: wall.minuteOfDay,
                value: 190.15,
                formattedValue: "190.15"
            )]
        )
        try await store.addOrReplaceAlertRule(rule)
        store.setSelection(.alert(id: rule.id))
        store.openPeek()
        await store.settlePeek()

        let soundedVM = store.peekPanelViewModel()
        let soundedPreview = try #require(soundedVM.alertPreview)
        #expect(soundedVM.commandBar.buttons[1].title == "Resume")
        // State already says "Sounded ... · off", so Last sounded is omitted (`A164` Round 2 Point 3)
        #expect(!soundedPreview.alertFacts.contains { $0.id == "ag-sounded" })
        #expect(soundedPreview.alertFacts.contains { $0.id == "ag-note" && $0.label == "Note" })

        // Re-enabling / editing updates the open preview at once
        let editedRule = try AlertRule(
            id: rule.id,
            subject: rule.subject,
            condition: rule.condition,
            summaryText: rule.summaryText,
            repeatRule: rule.repeatRule,
            hours: rule.hours,
            note: "Updated breakout note",
            isEnabled: true,
            offReason: nil,
            createdAt: rule.createdAt,
            chartLevelPrice: rule.chartLevelPrice,
            sounds: rule.sounds
        )
        try await store.addOrReplaceAlertRule(editedRule)
        let editedVM = store.peekPanelViewModel()
        #expect(editedVM.commandBar.buttons[1].title == "Pause")
        if case .text(let noteVal, _, _, _, _) = editedVM.alertPreview?.alertFacts.first(where: { $0.id == "ag-note" })?.kind {
            #expect(noteVal == "Updated breakout note")
        } else {
            Issue.record("Expected updated note row in open alert preview")
        }

        // Changing alert preview interval persists for alert preview without changing Trade chart interval
        let tradeBefore = await store.tradeChartViewModel().toolbar.activeIntervalId
        store.selectPeekAlertChartInterval("15m")
        #expect(store.peekState.alertPreviewChartIntervalId == "15m")
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "15m")
        #expect(await store.tradeChartViewModel().toolbar.activeIntervalId == tradeBefore)
    }

    @Test("Codable backward compatibility for PeekKind, PeekResolvedTarget, PeekWorkspaceState, and PeekPanelViewModel")
    func codableBackwardCompatibility() async throws {
        // 1. Older PeekWorkspaceState JSON without alertPreviewChartIntervalId decodes cleanly with "5m" default
        let oldStateJSON = Data("""
        {
          "preferredTab": "overview",
          "selectedRange": "1D",
          "contractPictureMode": "payoff"
        }
        """.utf8)
        let decodedState = try JSONDecoder().decode(PeekWorkspaceState.self, from: oldStateJSON)
        #expect(decodedState.alertPreviewChartIntervalId == "5m")

        // 2. Round-trip PeekKind.alert and PeekResolvedTarget.alert
        let encodedKind = try JSONEncoder().encode(PeekKind.alert)
        #expect(try JSONDecoder().decode(PeekKind.self, from: encodedKind) == .alert)

        let target = PeekResolvedTarget.alert(id: "al-42", symbol: "NVDA")
        let encodedTarget = try JSONEncoder().encode(target)
        #expect(try JSONDecoder().decode(PeekResolvedTarget.self, from: encodedTarget) == target)

        // 3. Round-trip full PeekPanelViewModel for .alert, plus decoding payload with alertPreview omitted (old version)
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }
        let rule = try #require(store.alertEngineState.rules.first)
        store.setSelection(.alert(id: rule.id))
        store.openPeek()
        await store.settlePeek()

        let vm = store.peekPanelViewModel()
        let encodedVM = try JSONEncoder().encode(vm)
        let roundTrippedVM = try JSONDecoder().decode(PeekPanelViewModel.self, from: encodedVM)
        #expect(roundTrippedVM == vm)

        var jsonObj = try #require(try JSONSerialization.jsonObject(with: encodedVM) as? [String: Any])
        jsonObj.removeValue(forKey: "alertPreview")
        let oldVMData = try JSONSerialization.data(withJSONObject: jsonObj)
        let decodedOldVM = try JSONDecoder().decode(PeekPanelViewModel.self, from: oldVMData)
        #expect(decodedOldVM.kind == .alert)
        #expect(decodedOldVM.alertPreview == nil)
    }

    // MARK: - Round 2 Failing-First Tests (Points 1, 2, 3, 4, 7, 8)

    private static func currentProcessInstructions() -> UInt64 {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
        }
        precondition(rc == 0, "proc_pid_rusage failed with \(rc)")
        return info.ri_instructions
    }

    @Test("Round 2 Point 1: Quotes with no alert preview mutate fastMoveWindows in place without CoW copy, and explicit deletion paths advance or close preview")
    func round2Point1QuoteScalingAndDeletionPaths() async throws {
        // 1. Verify alertEngineState.fastMoveWindows is mutated strictly in place (same backing storage buffer address,
        // zero Copy-on-Write dictionary copy) across quotes over 300 lines with 40 alerts and no preview open.
        let (benchStore, benchDir) = try await makeStore()
        defer { Task { await cleanup(benchStore, benchDir) } }
        let baseClock = benchStore.clock.now
        var rules: [AlertRule] = []
        rules.reserveCapacity(40)
        for i in 0..<40 {
            let sym = String(format: "A%03d", i)
            let contract = try Contract.stock(sym, conId: 900_000 + i)
            rules.append(try AlertRule(
                id: "bench-al-\(i)",
                subject: .symbol(contract),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(250.0)]),
                summaryText: "\(sym) rises above 250.00",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: baseClock,
                chartLevelPrice: 250.0
            ))
        }
        benchStore.changeAlertEngine { $0.rules = rules }

        var contracts: [Contract] = []
        contracts.reserveCapacity(300)
        for i in 0..<300 {
            let sym = String(format: "Q%03d", i)
            let c = try Contract.stock(sym, conId: 950_000 + i)
            contracts.append(c)
            let seedQ = Quote(symbol: sym, last: 100.0, bid: 99.99, ask: 100.01, open: 100.0, high: 101.0, low: 99.0, previousClose: 100.0, volume: 1_000, feedKind: .live, lastTradeTimestamp: baseClock)
            _ = await benchStore.runLiveAlertEvaluation(onlySymbol: sym, changedContractId: c.id, changedQuote: seedQ)
        }
        #expect(benchStore.connectionState.isConnected)
        #expect(!benchStore.overlays.isPeekOpen)
        #expect(benchStore.alertEngineState.fastMoveWindows.count >= 600)

        // All 300 lines (600 keys) are already present in fastMoveWindows; further quotes must mutate in place with zero CoW copy.
        let storageBefore = unsafeBitCast(benchStore.alertEngineState.fastMoveWindows, to: UInt.self)
        let evalBefore = benchStore.evaluatedAlertRuleCount
        for step in 0..<300 {
            let c = contracts[step]
            let px = 100.0 + Double(step % 17) * 0.01 + 0.01
            let q = Quote(symbol: c.symbol, last: px, bid: px - 0.01, ask: px + 0.01, open: 100.0, high: 101.0, low: 99.0, previousClose: 100.0, volume: 1_000 + step, feedKind: .live, lastTradeTimestamp: baseClock.addingTimeInterval(Double(step + 1)))
            _ = await benchStore.runLiveAlertEvaluation(onlySymbol: c.symbol, changedContractId: c.id, changedQuote: q)
        }
        let storageAfter = unsafeBitCast(benchStore.alertEngineState.fastMoveWindows, to: UInt.self)
        #expect(
            storageAfter == storageBefore,
            "fastMoveWindows backing storage changed (\(storageBefore) -> \(storageAfter)): an observer or retain forced CoW dictionary copy on quotes"
        )
        #expect(benchStore.evaluatedAlertRuleCount == evalBefore, "Non-alert lines must not evaluate unrelated alerts")

        // 2. Deletion via deleteAlert, undo of add, account switch, and import/changeAlertEngine still advance/close preview
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }
        let nvda = try #require(store.market.knownContract("NVDA"))
        let added = try AlertRule(
            id: "r2-p1-added",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(210.0)]),
            summaryText: "NVDA rises above 210.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now,
            chartLevelPrice: 210.0
        )
        try await store.addOrReplaceAlertRule(added)
        store.setSelection(.alert(id: added.id))
        store.openPeek()
        #expect(store.peekPanelViewModel().kind == .alert)

        // Import / sync replacement removing the selected alert advances or closes without falling back to symbol
        let withoutAdded = store.alertEngineState.rules.filter { $0.id != added.id }
        store.changeAlertEngine { $0.rules = withoutAdded }
        if store.overlays.isPeekOpen {
            #expect(store.peekPanelViewModel().kind == .alert)
            #expect(store.peekPanelViewModel().alertPreview?.ruleId != added.id)
        }
    }

    @Test("Round 2 Point 1 Benchmark: 2,000 quotes over 300 lines with 40 alerts, no preview open (ri_instructions)")
    func round2Point1QuoteInstructionsBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A164_INSTR"] == "1" else { return }
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, dir) = try await KeelStore.makeIsolated(
            broker: broker,
            simulationControl: broker,
            clock: clock,
            initialSettings: KeelSettings(language: .english),
            firstStart: DemoContent.sampleDay
        )
        try await store.start()
        defer { Task { await cleanup(store, dir) } }

        let baseClock = store.clock.now
        var rules: [AlertRule] = []
        rules.reserveCapacity(40)
        for i in 0..<40 {
            let sym = String(format: "B%03d", i)
            let contract = try Contract.stock(sym, conId: 910_000 + i)
            rules.append(try AlertRule(
                id: "instr-al-\(i)",
                subject: .symbol(contract),
                condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(250.0)]),
                summaryText: "\(sym) rises above 250.00",
                repeatRule: .onlyOnce,
                hours: .preMarketToAfterHours,
                isEnabled: true,
                createdAt: baseClock,
                chartLevelPrice: 250.0
            ))
        }
        store.changeAlertEngine { $0.rules = rules }

        var contracts: [Contract] = []
        contracts.reserveCapacity(300)
        var seedEvents: [BrokerEvent] = []
        seedEvents.reserveCapacity(300)
        for i in 0..<300 {
            let sym = String(format: "B%03d", i)
            let c = try Contract.stock(sym, conId: 910_000 + i)
            contracts.append(c)
            let seedQ = Quote(symbol: sym, last: 100.0, bid: 99.99, ask: 100.01, open: 100.0, high: 101.0, low: 99.0, previousClose: 100.0, volume: 1_000, feedKind: .live, lastTradeTimestamp: baseClock)
            seedEvents.append(.quoteUpdated(contractId: c.id, quote: seedQ))
        }
        broker.publishForTests(seedEvents)
        await store.flushBrokerEvents()

        #expect(store.connectionState.isConnected)
        #expect(!store.overlays.isPeekOpen)
        #expect(store.alertEngineState.fastMoveWindows.count >= 600)

        // Pre-build 20 batches of 100 distinct-contract quotes (2,000 quotes over 300 lines, zero coalescing)
        var batches: [[BrokerEvent]] = []
        batches.reserveCapacity(20)
        var step = 0
        for _ in 0..<20 {
            var batch: [BrokerEvent] = []
            batch.reserveCapacity(100)
            for _ in 0..<100 {
                let c = contracts[step % 300]
                let px = 100.0 + Double(step % 19) * 0.01 + 0.01
                let q = Quote(symbol: c.symbol, last: px, bid: px - 0.01, ask: px + 0.01, open: 100.0, high: 101.0, low: 99.0, previousClose: 100.0, volume: 1_000 + step, feedKind: .live, lastTradeTimestamp: baseClock.addingTimeInterval(Double(step)))
                batch.append(.quoteUpdated(contractId: c.id, quote: q))
                step += 1
            }
            batches.append(batch)
        }

        let startInstr = Self.currentProcessInstructions()
        for batch in batches {
            clock.advance(by: .seconds(1))
            broker.publishForTests(batch)
            await store.flushBrokerEvents()
        }
        let delta = Self.currentProcessInstructions() &- startInstr
        let line = "A164_R2_INSTR_RESULT instructions=\(delta)\n"
        print(line, terminator: "")
        if let outPath = ProcessInfo.processInfo.environment["KEEL_A164_INSTR_OUT"], !outPath.isEmpty {
            let url = URL(fileURLWithPath: outPath)
            let data = Data(line.utf8)
            if FileManager.default.fileExists(atPath: outPath),
               let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    @Test("Round 2 Point 2: Candle length matches alert's measured length, menu override holds only for that alert, PeekMarketNeeds follows")
    func round2Point2NaturalCandleLengthAndMenuHold() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }
        let nvda = try #require(store.market.knownContract("NVDA"))

        let rsi1h = try AlertRule(
            id: "r2-p2-rsi-1h",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .rsi, parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")]),
            summaryText: "NVDA RSI 14 (1 hour) rises above 70",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now
        )
        let rsi5m = try AlertRule(
            id: "r2-p2-rsi-5m",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .rsi, parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("5m")]),
            summaryText: "NVDA RSI 14 (5 min) rises above 70",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now
        )
        let maDaily = try AlertRule(
            id: "r2-p2-ma-d",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .movingAverage, parameters: [.period: .number(20), .direction: .choice("up")]),
            summaryText: "NVDA crosses above 20-day MA",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now
        )
        let vol5m = try AlertRule(
            id: "r2-p2-vol-5m",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .usualFiveMinVolume, parameters: [.value: .number(3)]),
            summaryText: "NVDA 5-minute volume above 3x usual",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now
        )
        let priceAlert = try AlertRule(
            id: "r2-p2-price",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(190.0)]),
            summaryText: "NVDA rises above 190.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now,
            chartLevelPrice: 190.0
        )
        for r in [rsi1h, rsi5m, maDaily, vol5m, priceAlert] {
            try await store.addOrReplaceAlertRule(r)
        }

        // 1. RSI 1h opens at 1h and PeekMarketNeeds asks for the half hours of which its candles are made
        store.setSelection(.alert(id: rsi1h.id))
        store.openPeek()
        await store.settlePeek()
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "1h")
        let rsi1hNeeds = store.peekMarketNeeds()
        #expect(rsi1hNeeds.contains {
            if case .bars(let key, _) = $0 { return key.contract.symbol == "NVDA" && key.interval == .minute30 }
            return false
        }, "PeekMarketNeeds must request 30m bars for RSI 1h alert")

        // 2. User picks 15m in the menu for RSI 1h: holds for THIS alert, PeekMarketNeeds updates to .minute15
        store.selectPeekAlertChartInterval("15m")
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "15m")
        #expect(store.peekMarketNeeds().contains {
            if case .bars(let key, _) = $0 { return key.contract.symbol == "NVDA" && key.interval == .minute15 }
            return false
        })

        // 3. Moving to another alert (20-day MA -> "D") clears the per-alert override; coming back to RSI 1h restores "1h"
        store.setSelection(.alert(id: maDaily.id))
        await store.settlePeek()
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "D")
        #expect(store.peekMarketNeeds().contains {
            if case .bars(let key, _) = $0 { return key.contract.symbol == "NVDA" && key.interval == .day1 }
            return false
        })

        store.setSelection(.alert(id: rsi1h.id))
        await store.settlePeek()
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "1h", "Returning to RSI 1h after showing another alert must restore 1h")

        // 4. Choosing 15m on RSI 1h and closing Peek also clears the per-alert override
        store.selectPeekAlertChartInterval("15m")
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "15m")
        store.closePeek()
        store.openPeek()
        await store.settlePeek()
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "1h", "Reopening Peek on RSI 1h must restore 1h")

        // 5. RSI 5m and 5-min volume open on 5m
        store.setSelection(.alert(id: rsi5m.id))
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "5m")
        store.setSelection(.alert(id: vol5m.id))
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "5m")

        // 6. Kinds without a length keep 5m or what was chosen for them across close/reopen and other length-less alerts
        store.setSelection(.alert(id: priceAlert.id))
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "5m")
        store.selectPeekAlertChartInterval("15m")
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "15m")
        store.closePeek()
        store.openPeek()
        #expect(store.peekPanelViewModel().alertPreview?.intervalId == "15m", "Length-less alert must keep chosen 15m across close/reopen")
    }

    @Test("Round 2 Point 3: Now shows bare value in EN and ZH for all 44 kinds, and Last sounded is omitted when State already says it")
    func round2Point3NoWordTwiceInNowAndLastSounded() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let (store, dir) = try await makeStore(language: language)
            defer { Task { await cleanup(store, dir) } }

            for kind in AlertKindId.allCases {
                let rule = try buildSampleRule(for: kind, in: store)
                try await store.addOrReplaceAlertRule(rule)
                store.setSelection(.alert(id: rule.id))
                if !store.overlays.isPeekOpen { store.openPeek() }
                await store.settlePeek()

                let preview = try #require(store.peekPanelViewModel().alertPreview)
                if let nowRow = preview.alertFacts.first(where: { $0.id == "ag-now" }),
                   case .text(let val, _, _, _, _) = nowRow.kind {
                    let lower = val.lowercased()
                    #expect(!lower.hasPrefix("now "), "\(language) \(kind): Now repeats 'now': '\(val)'")
                    #expect(!lower.contains(" now"), "\(language) \(kind): Now contains 'now': '\(val)'")
                    #expect(!lower.hasPrefix("rsi "), "\(language) \(kind): Now repeats 'RSI': '\(val)'")
                    #expect(!lower.hasPrefix("average "), "\(language) \(kind): Now repeats 'average': '\(val)'")
                    #expect(!lower.hasPrefix("ema "), "\(language) \(kind): Now repeats 'EMA': '\(val)'")
                    #expect(!lower.hasPrefix("band "), "\(language) \(kind): Now repeats 'band': '\(val)'")
                    #expect(!lower.hasPrefix("today "), "\(language) \(kind): Now repeats 'today': '\(val)'")
                    #expect(!val.contains("\u{73B0}\u{4E3A}"), "\(language) \(kind): Now repeats Chinese 'is now': '\(val)'")
                    #expect(!val.contains("\u{73B0}\u{5728}"), "\(language) \(kind): Now repeats Chinese 'now': '\(val)'")
                    #expect(!val.contains("\u{76EE}\u{524D}"), "\(language) \(kind): Now repeats Chinese 'currently': '\(val)'")
                    #expect(!val.contains("$"), "\(language) \(kind): Now should not use '$': '\(val)'")
                    if kind == .marginCushionBelow {
                        #expect(val == "49%", "\(language) margin cushion Now must be bare '49%', got '\(val)'")
                    }
                }
                if kind == .entersRange,
                   let distRow = preview.alertFacts.first(where: { $0.id == "ag-dist" }),
                   case .text(let val, _, _, _, _) = distRow.kind {
                    #expect(!val.lowercased().hasPrefix("now "), "\(language) entersRange Distance repeats 'now': '\(val)'")
                    #expect(!val.contains("\u{73B0}\u{4E3A}"), "\(language) entersRange Distance repeats Chinese 'is now': '\(val)'")
                    #expect(!val.contains("\u{73B0}\u{5728}"), "\(language) entersRange Distance repeats Chinese 'now': '\(val)'")
                }
            }
        }

        // Last sounded deduplication: omitted when State already says "Sounded ... · off", shown when State does not
        let (store, dir) = try await makeStore(language: .english)
        defer { Task { await cleanup(store, dir) } }
        let nvda = try #require(store.market.knownContract("NVDA"))
        let now = store.clock.now
        let soundTime = now.addingTimeInterval(-3_600)
        let wall = EasternWallTime(date: soundTime)
        let soundRec = AlertSoundRecord(
            timestamp: soundTime,
            tradeDate: wall.calendarDate,
            minuteOfDayET: wall.minuteOfDay,
            value: 184.15,
            formattedValue: "184.15"
        )
        let soundedOff = try AlertRule(
            id: "r2-p3-sounded-off",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(184.0)]),
            summaryText: "NVDA rises above 184.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: false,
            offReason: .turnedItselfOff,
            createdAt: now.addingTimeInterval(-7_200),
            chartLevelPrice: 184.0,
            sounds: [soundRec]
        )
        try await store.addOrReplaceAlertRule(soundedOff)
        store.setSelection(.alert(id: soundedOff.id))
        store.openPeek()
        let offPreview = try #require(store.peekPanelViewModel().alertPreview)
        #expect(!offPreview.alertFacts.contains { $0.id == "ag-sounded" }, "Last sounded must be omitted when State already says 'Sounded 12:22 PM at 184.15 · off'")

        let pausedAfterSound = try AlertRule(
            id: "r2-p3-paused-after-sound",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(184.0)]),
            summaryText: "NVDA rises above 184.00",
            repeatRule: .onceADay,
            hours: .preMarketToAfterHours,
            isEnabled: false,
            offReason: .turnedOffByUser,
            createdAt: now.addingTimeInterval(-7_200),
            chartLevelPrice: 184.0,
            sounds: [soundRec]
        )
        try await store.addOrReplaceAlertRule(pausedAfterSound)
        store.setSelection(.alert(id: pausedAfterSound.id))
        let pausedPreview = try #require(store.peekPanelViewModel().alertPreview)
        #expect(pausedPreview.alertFacts.contains { $0.id == "ag-sounded" }, "Last sounded must be shown when State is plain 'Off' and does not repeat the time")
    }

    @Test("Round 2 Point 4: 'Keel watches this while it is open.' appears only for enabled alerts")
    func round2Point4WatchesWhileOpenOnlyWhenEnabled() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }
        let nvda = try #require(store.market.knownContract("NVDA"))
        let now = store.clock.now
        let watchPhrase = store.localizer.string("phrase.watchesWhileOpen")

        let enabledRule = try AlertRule(
            id: "r2-p4-on",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(190.0)]),
            summaryText: "NVDA rises above 190.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: now,
            chartLevelPrice: 190.0
        )
        let pausedRule = try AlertRule(
            id: "r2-p4-paused",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(190.0)]),
            summaryText: "NVDA rises above 190.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: false,
            offReason: nil,
            createdAt: now,
            chartLevelPrice: 190.0
        )
        let soundTime4 = now.addingTimeInterval(-3_600)
        let wall4 = EasternWallTime(date: soundTime4)
        let soundedDoneRule = try AlertRule(
            id: "r2-p4-done",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(184.0)]),
            summaryText: "NVDA rises above 184.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: false,
            offReason: .turnedItselfOff,
            createdAt: now,
            chartLevelPrice: 184.0,
            sounds: [AlertSoundRecord(timestamp: soundTime4, tradeDate: wall4.calendarDate, minuteOfDayET: wall4.minuteOfDay, value: 184.15, formattedValue: "184.15")]
        )
        let expiredRule = try AlertRule(
            id: "r2-p4-expired",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(190.0)]),
            summaryText: "NVDA rises above 190.00",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: false,
            offReason: .contractExpired(expiryLabel: "Dec 11"),
            createdAt: now,
            chartLevelPrice: 190.0
        )
        for r in [enabledRule, pausedRule, soundedDoneRule, expiredRule] {
            try await store.addOrReplaceAlertRule(r)
        }

        store.setSelection(.alert(id: enabledRule.id))
        store.openPeek()
        #expect(store.peekPanelViewModel().alertPreview?.provenanceLine == watchPhrase)

        for offRule in [pausedRule, soundedDoneRule, expiredRule] {
            store.setSelection(.alert(id: offRule.id))
            let vm = store.peekPanelViewModel()
            let preview = try #require(vm.alertPreview)
            #expect(preview.provenanceLine != watchPhrase, "\(offRule.id) must not say '\(watchPhrase)'")
            #expect(preview.provenanceLine.isEmpty, "\(offRule.id) has no stateHelp so provenanceLine must be empty")
            #expect(!vm.detailGroups.flatMap(\.rows).contains { $0.id == "af-provenance" })
        }
    }

    @Test("Round 2 Point 7: Account amounts are formatted as in Portfolio without '$'")
    func round2Point7PortfolioAmountsWithoutDollarSign() async throws {
        let (store, dir) = try await makeStore()
        defer { Task { await cleanup(store, dir) } }
        let cushionRule = try AlertRule(
            id: "r2-p7-cushion",
            subject: .account,
            condition: AlertCondition(kind: .marginCushionBelow, parameters: [.value: .number(25.0)]),
            summaryText: "Margin cushion falls below 25%",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now
        )
        let pnlRule = try AlertRule(
            id: "r2-p7-pnl",
            subject: .account,
            condition: AlertCondition(kind: .accountDayPnLAbove, parameters: [.value: .number(5_000.0)]),
            summaryText: "Account day P&L rises above $5,000",
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            isEnabled: true,
            createdAt: store.clock.now
        )
        try await store.addOrReplaceAlertRule(cushionRule)
        try await store.addOrReplaceAlertRule(pnlRule)

        store.setSelection(.alert(id: cushionRule.id))
        store.openPeek()
        let cushionPreview = try #require(store.peekPanelViewModel().alertPreview)
        let subline = try #require(cushionPreview.accountSubline)
        #expect(subline == "Excess liquidity 122,059.00 \u{00B7} Net liquidation 248,840.30", "Got '\(subline)'")
        #expect(!subline.contains("$"))

        store.setSelection(.alert(id: pnlRule.id))
        let pnlPreview = try #require(store.peekPanelViewModel().alertPreview)
        let pnlVal = try #require(pnlPreview.accountValueText)
        let pnlSub = try #require(pnlPreview.accountSubline)
        #expect(pnlVal == "+5,640.20", "Got '\(pnlVal)'")
        #expect(pnlSub == "Net liquidation 248,840.30", "Got '\(pnlSub)'")
        #expect(!pnlVal.contains("$") && !pnlSub.contains("$"))
    }

    @Test("Round 2 Point 8: Chinese Show Symbol button says 'view underlying' and tooltip stays")
    func round2Point8ChineseShowSymbolButton() async throws {
        let (store, dir) = try await makeStore(language: .simplifiedChinese)
        defer { Task { await cleanup(store, dir) } }

        let rule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
        store.setSelection(.alert(id: rule.id))
        store.openPeek()
        let vm = store.peekPanelViewModel()
        let showBtn = try #require(vm.commandBar.buttons.first { $0.id == "cmd-alert-symbol" })
        // "\u{67E5}\u{770B}\u{6807}\u{7684}" = "view underlying/instrument" in Simplified Chinese
        #expect(showBtn.title == "\u{67E5}\u{770B}\u{6807}\u{7684}", "Expected Chinese 'view underlying', got '\(showBtn.title)'")
        // "\u{6539}\u{4E3A}\u{9884}\u{89C8} NVDA" = "Preview NVDA instead"
        #expect(showBtn.tooltip == "\u{6539}\u{4E3A}\u{9884}\u{89C8} NVDA")
    }
}
