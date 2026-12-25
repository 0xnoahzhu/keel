import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport

/// Files word for word as Keel wrote them before `A36`, on the simulated market; only the port is another one. Whoever changes what is kept leaves these as they are.
@Suite("KeelCore A36 — files that Keel has written before")
@MainActor
struct FilesOfEarlierVersionsTests {
    private static let files: [(path: String, text: String)] = [
        ("config/settings.json", #"""
            {"alertConfiguration":{"allowIndexAlerts":false,"coalesceLimitPerMinute":20,"defaultHours":{"id":"ext"},"defaultQuietMinutes":5,
            "defaultRepeatRule":"off","letAlertsThroughFocus":false,"redactBalancesInNotifications":false,"redactLockedNotifications":true,
            "scanMissedWhileClosed":true},"attachBracketByDefault":false,"autoLockTimeout":"15","autoReconnect":true,"candleStyle":"hollow",
            "dataBudget":{"depthLinesLimit":3,"depthLinesUsed":0,"depthSubscribedSymbols":[],"historyRequestsLast10Min":87,"historyRequestsPer10MinLimit":60,
            "marketDataLinesLimit":100,"marketDataLinesUsed":16,"scannersLimit":10,"scannersUsed":1,"tickByTickStreamsLimit":3,"tickByTickStreamsUsed":0},
            "defaultBracketStopDistance":"2%","defaultBracketStopType":"STP LMT","defaultBracketTargetDistance":"2R","defaultQuantityMode":"shares",
            "defaultRiskPerTradeUSD":500,"defaultTimeInForce":"DAY","defaultTradingHours":"regular","enableMacOSNotifications":true,"flexQueryId":"",
            "gatewayClientId":0,"gatewayHost":"127.0.0.1","gatewayPort":4100,"hideBalancesWhileSharing":true,"language":"system","lastVisitedPage":"portfolio",
            "launchPage":"portfolio","lockSoundEnabled":true,"marketStripSymbols":["SPX","NDX","RUT","VIX"],"notificationChannels":["order",
            {"inKeel":true,"macOS":false,"sound":false},"fill",{"inKeel":true,"macOS":true,"sound":true},"margin",{"inKeel":true,"macOS":true,
            "sound":true},"opt",{"inKeel":true,"macOS":true,"sound":true},"conn",{"inKeel":true,"macOS":true,"sound":true},"reject",{"inKeel":true,
            "macOS":true,"sound":true},"sys",{"inKeel":true,"macOS":false,"sound":false},"price",{"inKeel":true,"macOS":true,"sound":true}],
            "notificationRetentionDays":90,"orderWording":"long","pinnedChartIntervals":["1m","5m","15m","1h","1D"],"portfolioColumnLayout":{"customWidths":[],
            "visibleColumns":["sym","qty","avg","last","day","unr","mv","pct"]},"riseAndFall":"greenUp","schemaVersion":1,"showMarketStrip":true,
            "showMarketStripMiniChart":false,"showMovingAverages":true,"showReplayBar":true,"showSidebar":true,"showTradeDetails":true,
            "showVolumeProfile":false,"textSize":"default","theme":"auto","unlockMethod":"touch"}
            """#),
        ("config/layout.json", #"""
            {"chartMode":"candles","chartsArrangeMode":"list","chartsIsCrosshairSynced":true,"chartsIsIntervalSynced":true,"chartsToolbarInterval":"5m",
            "enabledMovingAverages":[20,50],"pinnedIntervals":["1m","5m","15m","1h","D"],"portfolioDisplayMode":"list","schemaVersion":1,
            "showExtendedHours":true,"showVolume":true,"sidebarWidth":263,"tradeDisplayMode":"list"}
            """#),
        ("data/lock-symbols.json", #"""
            {"activeSymbol":"NVDA","schemaVersion":1,"userSymbols":[{"isBuiltIn":false,"kind":"stock","name":"Advanced Micro Devices",
            "primaryExchange":"NASDAQ","symbol":"AMD"},{"isBuiltIn":false,"kind":"etf","name":"SPDR S&P 500 ETF Trust","primaryExchange":"ARCA",
            "symbol":"SPY"}]}
            """#),
        ("data/watchlists.json", #"""
            {"columnLayout":{"columns":["sym","last","chg","pct"],"customWidths":[]},"lists":[{"id":"all","isAutomatic":true,"isHidden":false,
            "name":"All","symbols":["NVDA","AAPL","MSFT","AMZN","META","TSLA","AMD","SPY","QQQ","AVGO","TSM","IWM"]},{"id":"held","isAutomatic":true,
            "isHidden":false,"name":"Held","symbols":["NVDA","AAPL","MSFT","AMD","META","TSLA","SPY"]},{"id":"mine","isAutomatic":false,
            "isHidden":false,"name":"Mine","symbols":["NVDA","AAPL","MSFT","AMZN","META","TSLA","AMD","SPY","QQQ"]},{"id":"macro","isAutomatic":false,
            "isHidden":false,"name":"Macro","symbols":["SPY","QQQ","IWM","AAPL","AMZN","META"]},{"id":"semis","isAutomatic":false,"isHidden":false,
            "name":"Semis","symbols":["NVDA","AMD","AVGO","TSM"]},{"id":"etfs","isAutomatic":false,"isHidden":false,"name":"Index ETFs",
            "symbols":["SPY","QQQ","IWM"]},{"id":"alerts","isAutomatic":true,"isHidden":false,"name":"With alerts","symbols":["NVDA",
            "AAPL","TSLA"]},{"id":"l1","isAutomatic":false,"isHidden":false,"name":"Hot by volume","scannerCode":"HOT_BY_VOLUME","symbols":["SOXL",
            "SMCI","NIO","UBER","NVDA","INTC"]}],"nextListSequence":2,"schemaVersion":2,"selectedListId":"mine","sortByListId":{"mine":{"ascending":false,
            "field":"chg"}}}
            """#),
        ("data/alerts.json", #"""
            [{"chartLevelPrice":184.4,"condition":{"indicatorTiming":"close","kind":"up","parameters":{"storage":["v",{"number":{"_0":184.4}}]},
            "priceBasis":"last"},"createdAt":"2026-11-30T14:30:00.000Z","createdViaGesture":false,"hours":{"id":"ext"},"id":"a1","isArmed":true,
            "isEnabled":true,"lastEvaluatedTradeDate":{"tradeDate":{"day":4,"month":12,"year":2026}},"lastEvaluatedValue":184.39,"marks":[{"didSound":true,
            "minuteOfDayET":837,"reason":"Sounded 1:57 PM at 184.50","timestamp":"2026-12-04T18:57:22.666Z","tradeDate":{"day":4,"month":12,
            "year":2026},"value":184.5}],"note":"","repeatRule":"every","seenHeadlineIds":[],"sounds":[{"formattedValue":"184.50","minuteOfDayET":837,
            "occurredDuringOutageGap":false,"timestamp":"2026-12-04T18:57:22.666Z","tradeDate":{"day":4,"month":12,"year":2026},"value":184.5}],
            "subject":{"symbol":{"_0":{"category":"Semiconductors","conId":4815747,"currency":"USD","dividend":{"nextAmount":0.01,"nextExDate":"Mar 10 2027",
            "nextExTradeDate":{"day":10,"month":3,"year":2027},"nextTwelveMonths":0.04,"trailingTwelveMonths":0.04},"earnings":{"dateLabel":"Feb 24 2027",
            "daysToEarnings":82,"isEstimated":true,"shortLabel":"Feb 24","timing":"after close","tradeDate":{"day":24,"month":2,"year":2027}},
            "exchange":"SMART","industry":"Technology","kind":"stock","marketRuleIds":[26],"minTick":0.01,"name":"NVIDIA Corp","primaryExchange":"NASDAQ",
            "subcategory":"Electronic Compo-Semicon","supportedOrderTypes":["LMT","MKT","MTL","MIDPRICE","STP","STP LMT","TRAIL","TRAIL LIMIT",
            "TRAIL MIT","MIT","LIT","MOC","LOC","REL","SNAP MID","SNAP MKT"],"symbol":"NVDA","tradingHours":"Mon–Fri ET · Early 8:00–9:00 PM the evening before (Sunday from 6:00 PM) · overnight 9:00 PM–4:00 AM · pre-market 4:00–9:30 AM · regular 9:30 AM–4:00 PM · after-hours 4:00–8:00 PM"}}},
            "summaryText":"NVDA rises above 184.40"},{"chartLevelPrice":215,"condition":{"indicatorTiming":"close","kind":"down","parameters":{"storage":["v",
            {"number":{"_0":215}}]},"priceBasis":"last"},"createdAt":"2026-12-01T14:30:00.000Z","createdViaGesture":false,"hours":{"id":"ext"},
            "id":"a2","isArmed":true,"isEnabled":true,"lastEvaluatedTradeDate":{"tradeDate":{"day":4,"month":12,"year":2026}},"lastEvaluatedValue":221.38,
            "marks":[],"note":"","repeatRule":"off","seenHeadlineIds":[],"sounds":[],"subject":{"symbol":{"_0":{"category":"Computers",
            "conId":265598,"currency":"USD","dividend":{"nextAmount":0.26,"nextExDate":"Feb 8 2027","nextExTradeDate":{"day":8,"month":2,
            "year":2027},"nextTwelveMonths":1.06,"trailingTwelveMonths":1.04},"earnings":{"dateLabel":"Jan 28 2027","daysToEarnings":55,
            "isEstimated":true,"shortLabel":"Jan 28","timing":"after close","tradeDate":{"day":28,"month":1,"year":2027}},"exchange":"SMART",
            "industry":"Technology","kind":"stock","marketRuleIds":[26],"minTick":0.01,"name":"Apple Inc","primaryExchange":"NASDAQ",
            "subcategory":"Computers","supportedOrderTypes":["LMT","MKT","MTL","MIDPRICE","STP","STP LMT","TRAIL","TRAIL LIMIT","TRAIL MIT",
            "MIT","LIT","MOC","LOC","REL","SNAP MID","SNAP MKT"],"symbol":"AAPL","tradingHours":"Mon–Fri ET · Early 8:00–9:00 PM the evening before (Sunday from 6:00 PM) · overnight 9:00 PM–4:00 AM · pre-market 4:00–9:30 AM · regular 9:30 AM–4:00 PM · after-hours 4:00–8:00 PM"}}},
            "summaryText":"AAPL falls below 215.00"}]
            """#),
        ("data/notifications.json", #"""
            {"entries":[{"isHandled":false,"item":{"actionGuidance":"Look at the chain: roll down / out, buy back, or keep it if you are happy to own TSLA at 340.",
            "actionLabel":"Open the option chain","body":"Short 2 puts · 14 days left · assignment would buy 200 TSLA at 340.","destination":"chain",
            "facts":[{"label":"Position","value":"Short 2 · TSLA Dec 18 340 P"},{"label":"Underlying","value":"TSLA 346.77"},{"label":"Delta",
            "value":"−0.38 per contract (IB model greeks)"},{"label":"Assignment cost","value":"68,000.00"}],"id":"n2","isUnread":true,
            "kind":"opt","lead":"TSLA is 6.77 above your short 340 put. If it closes below 340 on Dec 18 you will likely be assigned 200 shares (68,000 in cash or margin).",
            "needsAction":true,"symbol":"TSLA","timestamp":"2026-12-04T18:00:00.000Z","title":"TSLA Dec 18 340 P is 2.0% out of the money"},
            "originallyNeededAction":true},{"isHandled":false,"item":{"actionGuidance":"","actionLabel":"Show in Filled","body":"Realized +412.60 after 2.40 commission.",
            "destination":"filled","facts":[{"label":"Fill","value":"SLD 50 AAPL @ 222.80 · ARCA"},{"label":"Commission","value":"2.40"},
            {"label":"Realized","value":"+412.60"}],"id":"n5","isUnread":true,"kind":"fill","lead":"Your sell limit for 50 AAPL filled in full at 222.80 on ARCA.",
            "needsAction":false,"symbol":"AAPL","timestamp":"2026-12-04T17:48:00.000Z","title":"Sold 50 AAPL @ 222.80"},"originallyNeededAction":false}],
            "retentionDays":90,"schemaVersion":1}
            """#),
        ("data/ledger/DU0000000/fills.jsonl", #"""
            {"accountId":"DU0000000","clientId":0,"commission":2.4,"contract":{"category":"Computers","conId":265598,"currency":"USD","dividend":{"nextAmount":0.26,"nextExDate":"Feb 8 2027","nextExTradeDate":{"day":8,"month":2,"year":2027},"nextTwelveMonths":1.06,"trailingTwelveMonths":1.04},"earnings":{"dateLabel":"Jan 28 2027","daysToEarnings":55,"isEstimated":true,"shortLabel":"Jan 28","timing":"after close","tradeDate":{"day":28,"month":1,"year":2027}},"exchange":"SMART","industry":"Technology","kind":"stock","marketRuleIds":[26],"minTick":0.01,"name":"Apple Inc","primaryExchange":"NASDAQ","subcategory":"Computers","supportedOrderTypes":["LMT","MKT","MTL","MIDPRICE","STP","STP LMT","TRAIL","TRAIL LIMIT","TRAIL MIT","MIT","LIT","MOC","LOC","REL","SNAP MID","SNAP MKT"],"symbol":"AAPL","tradingHours":"Mon–Fri ET · Early 8:00–9:00 PM the evening before (Sunday from 6:00 PM) · overnight 9:00 PM–4:00 AM · pre-market 4:00–9:30 AM · regular 9:30 AM–4:00 PM · after-hours 4:00–8:00 PM"},"execId":"exec-f1","id":"f1","isLiquidation":false,"orderId":3901,"pendingPriceRevision":false,"price":222.8,"quantity":50,"realizedPnL":412.6,"session":"regular","side":"SELL","source":"ib","timestamp":"2026-12-04T17:48:00.000Z","tradeDayOffset":0,"venue":"ARCA"}
            """#),
        ("data/ledger/DU0000000/known-dates.json", #"""
            {"runningTradeDates":[{"day":4,"month":12,"year":2026}],"schemaVersion":1,"statementTradeDates":[{"day":27,"month":11,"year":2026},
            {"day":30,"month":11,"year":2026},{"day":1,"month":12,"year":2026},{"day":2,"month":12,"year":2026}],"tradeDates":[{"day":30,
            "month":11,"year":2026},{"day":1,"month":12,"year":2026},{"day":2,"month":12,"year":2026},{"day":3,"month":12,"year":2026}]}
            """#)
    ]

    @Test("N99: the switch of before for screen sharing goes on as the one for notifications", arguments: [true, false])
    func switchOfBefore(isOn: Bool) throws {
        let text = #"{"schemaVersion":1,"hideBalancesWhileSharing":\#(isOn)}"#
        let read = try JSONDecoder().decode(KeelSettings.self, from: Data(text.utf8))
        #expect(read.hideBalancesInNotifications == isOn)
        let again = try JSONDecoder().decode(KeelSettings.self, from: JSONEncoder().encode(read))
        #expect(again.hideBalancesInNotifications == isOn)
    }

    @Test("Everything in them is read, nothing is put aside, and nobody is told anything")
    func filesOfBefore() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-before")
        defer { try? FileManager.default.removeItem(at: root) }
        for file in Self.files {
            let url = root.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // The record of fills has one fill a line, and a line end after the last.
            try Data((file.text + (file.path.hasSuffix("jsonl") ? "\n" : "")).utf8).write(to: url)
        }
        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        #expect(store.settings.riskPerTrade(in: .sample) == 500 && store.settings.marketStripSymbols == ["SPX", "NDX", "RUT", "VIX"])
        #expect(store.watchlistUIState.sidebarWidth == 263)
        // `A50`: another Mac gives `l1` to a list of its own, so this one has a random id now.
        let scanner = try #require(store.watchlists.first { $0.name == "Hot by volume" })
        #expect(scanner.id != "l1" && scanner.id.hasPrefix("l-") && store.watchlists.count == 8)
        #expect(try await store.lockSymbolList.load().userSymbols.map(\.symbol) == ["AMD", "SPY"])
        #expect(store.alertEngineState.rules.map(\.id).sorted() == ["a1", "a2"])
        #expect(store.notificationEntries.contains { $0.id == "n2" } && store.notificationEntries.contains { $0.id == "n5" })
        #expect(await store.diskStore.takeKeptFileNotices().isEmpty)
        #expect(!store.notificationEntries.contains { $0.id.hasPrefix("kept-files") })
        let names = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String } ?? []
        #expect(!names.contains { $0.contains(".damaged-") })
        await store.shutdown()
        // What is no longer read is left where it is: the record of fills Keel kept, and the choices that went with it.
        for file in Self.files where file.path.contains("ledger") {
            #expect(try Data(contentsOf: root.appendingPathComponent(file.path)) == Data((file.text + (file.path.hasSuffix("jsonl") ? "\n" : "")).utf8))
        }
    }

    @Test("A wait after wrong PINs that was written without the second clock still holds")
    func waitOfBefore() async throws {
        let clock = TestClock()
        let secrets = InMemorySecretStore()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-wait")
        defer { try? FileManager.default.removeItem(at: root) }
        func manager() throws -> LockManager {
            LockManager(diskStore: try DiskStore(rootDirectory: root), secretStore: secrets, biometricAuth: MockBiometricAuth(), clock: clock)
        }
        _ = try await manager().setInitialPIN("123456")
        struct RecordOfBefore: Codable { let failedAttempts: Int; let lockoutUntil: Date? }
        try secrets.writeCodable(
            RecordOfBefore(failedAttempts: 5, lockoutUntil: clock.now.addingTimeInterval(20)), forKey: SecretStoreKeys.lockoutRecord
        )
        let lock = try manager()
        #expect(try await lock.load().isLockedOut)
        clock.advance(by: .seconds(21))
        #expect(try await lock.enterText("123456", capsLock: false).isLocked == false)
    }

    @Test("A150: earlier settings, export files with textSize, and former 264 sidebar width migrate silently")
    func textSizeAndFormerSidebarWidthFromEarlierVersions() async throws {
        // 1. Settings file with `textSize` reads without error and re-encodes without `textSize`
        let oldSettingsJSON = #"{"schemaVersion":1,"textSize":"large","theme":"dark"}"#
        let decodedSettings = try JSONDecoder().decode(KeelSettings.self, from: Data(oldSettingsJSON.utf8))
        #expect(decodedSettings.theme == .dark)
        let reencoded = String(decoding: try JSONEncoder().encode(decodedSettings), as: UTF8.self)
        #expect(!reencoded.contains("textSize"))

        // 2. Settings General pane no longer exposes a textSize row
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a150-old-files")
        defer { try? FileManager.default.removeItem(at: root) }
        // Former default sidebar width `264` in config/layout.json migrates to `296`; dragged width stays.
        let layoutURL = root.appendingPathComponent("config/layout.json")
        try FileManager.default.createDirectory(at: layoutURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let oldLayout = #"{"chartMode":"candles","chartsArrangeMode":"list","chartsIsCrosshairSynced":true,"chartsIsIntervalSynced":true,"chartsToolbarInterval":"5m","enabledMovingAverages":[20,50],"pinnedIntervals":["1m","5m","15m","1h","D"],"portfolioDisplayMode":"list","schemaVersion":1,"showExtendedHours":true,"showVolume":true,"sidebarWidth":264,"tradeDisplayMode":"list"}"#
        try Data(oldLayout.utf8).write(to: layoutURL)

        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        #expect(store.watchlistUIState.sidebarWidth == WatchlistColumnLayout.defaultSidebarWidth)
        #expect(store.watchlistUIState.sidebarWidth == 296)
        #expect(await store.diskStore.takeKeptFileNotices().isEmpty)

        // Once saved by this version, dragging back to exactly 264 stays 264 across restarts (migrated only once per file).
        store.setWatchlistSidebarWidth(264)
        await store.shutdown()
        let (restarted, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await restarted.start()
        #expect(restarted.watchlistUIState.sidebarWidth == 264)
        await restarted.shutdown()

        let general = SettingsViewModel(store: store)
        general.choosePane(.general)
        let rowIds = general.sections.flatMap { section -> [String] in
            if case .rows(let rows) = section.content { return rows.map(\.id) }
            return []
        }
        #expect(!rowIds.contains("textSize"))

        // 3. Another-Mac export file containing `textSize` reads cleanly with empty `leftOut` and writes without `textSize`
        let baseState = PersonState(untouched: PersonData(settings: [.theme: .text("dark"), .sidebarWidth: .number(264)]))
        let baseFile = MacFile(
            keelVersion: "1.0",
            macName: "Older Mac",
            mac: MacNumber(7),
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            state: baseState
        )
        let rawEncoded = String(decoding: try baseFile.encoded(), as: UTF8.self)
        let injected = rawEncoded.replacingOccurrences(
            of: #""theme":{"value":"dark"}"#,
            with: #""textSize":{"value":"large"},"theme":{"value":"dark"}"#
        )
        #expect(injected.contains("textSize"))
        let sealedOld = MacFile.sealed(Data(injected.utf8))
        let parsed = try MacFile.read(sealedOld)
        #expect(parsed.leftOut.isEmpty, "Unexpected leftOut when reading export with retired textSize: \(parsed.leftOut)")
        #expect(parsed.state.settings[.theme]?.value == .text("dark"))
        let rewritten = String(decoding: try parsed.encoded(), as: UTF8.self)
        #expect(!rewritten.contains("textSize"))

        await store.shutdown()
    }
}
