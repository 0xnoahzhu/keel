import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// A52: what a person does in the real window stands in the log, and nothing of what they typed does.
@Suite("Using the app: the log")
@MainActor
struct UsingTheLogTests {
    private func played(_ work: @MainActor (AppUser) async throws -> Void) async throws -> (lines: [LogLine], files: String) {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-app")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(rootDirectory: root)
        try await AppUser.opensKeel(log: writer, work)
        writer.end(why: "test")
        let folder = root.appendingPathComponent("logs")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }.map { try String(contentsOf: $0, encoding: .utf8) }
        return (LogReader(rootDirectory: root).lines(), files.joined())
    }

    @Test("Each click is one line with the window, the place and the control, and what came of it follows")
    func clicks() async throws {
        let (lines, _) = try await played { user in
            try await user.click("Orders 4")
            try await user.click(.row("AMD", in: PortfolioTableView.self))
            await user.press("b")
        }
        let clicks = lines.filter { $0.kind == .press && $0.event == "click" }
        #expect(clicks.count == 2)
        for click in clicks {
            #expect(click["window"]?.text?.isEmpty == false)
            #expect(click["x"]?.integer != nil && click["width"]?.integer == 1440)
            #expect(click["view"]?.text?.isEmpty == false)
        }
        let first = try #require(clicks.first)
        // The table draws its rows itself: the number of the row, and the selection that follows, say which order it was.
        #expect(clicks.last?["row"]?.integer != nil)
        #expect(lines.contains { $0.kind == .view && $0.event == "selection" && $0["to"]?.text?.hasPrefix("order") == true })
        #expect(lines.contains { $0.number > first.number && $0.kind == .view && $0.event == "portfolioTab" })
        let keys = lines.filter { $0.kind == .press && $0.event == "key" }
        #expect(keys.map { $0["key"]?.text } == ["b"])
        #expect(lines.contains { $0.number > (keys.first?.number ?? .max) && $0.kind == .order && $0.event == "opened" })
    }

    @Test("A click that did nothing: a press, and no act and no change of the view behind it")
    func nothingHappened() async throws {
        let (lines, _) = try await played { user in
            await user.settle()
            user.store.log.write(.mark, "before the click")
            // The empty end of the toolbar.
            try await user.click(.at(720, 896))
            await user.settle()
            user.store.log.write(.mark, "after the click")
        }
        let marks = lines.filter { $0.kind == .mark }.map(\.number)
        let between = lines.filter { $0.number > marks[0] && $0.number < marks[1] }
        #expect(between.filter { $0.kind == .press }.count == 1)
        let after = between.filter { $0.kind == .do || $0.kind == .view }.map { "\($0.event) \($0.fields)" }
        #expect(after.isEmpty)
    }

    @Test("One invented word in every private field, and not one of them in the log")
    func privateWords() async throws {
        let word = "quixomel"
        let (lines, files) = try await played { user in
            let store = user.store
            // The palette, the search of the lists, the shortcuts, the alert window.
            await user.press("k", .command)
            await user.type(word)
            await user.press(.escape)
            // A list, its name, a second one of the same name.
            let first = try await store.watchlistStore.createList(name: word, symbols: ["NVDA"])
            await store.log.attempt("create a list with a name that is taken") {
                _ = try await store.watchlistStore.createList(name: word, symbols: ["NVDA"])
            }
            _ = await store.selectWatchlist(id: first.id)
            _ = await store.requestDeleteWatchlist(id: first.id)
            await user.press(.escape)
            // A note on an alert and a note on an order.
            if let rule = store.alertEngineState.rules.first {
                try await store.addOrReplaceAlertRule(AlertRule(
                    id: rule.id, subject: rule.subject, condition: rule.condition, repeatRule: rule.repeatRule,
                    hours: rule.hours, note: word, createdAt: rule.createdAt
                ))
            }
            if store.openOrderTicket(symbol: "NVDA", side: .buy), var draft = store.activeOrderDraft {
                draft.note = word
                store.updateOrderDraft(draft)
            }
            // Behind the lock.
            await store.closeOrderWindow()
            _ = await store.lockWorkspace()
            await user.settle()
            await user.type("864209")
            await user.settle()
            store.logState(why: "test")
        }
        #expect(!files.localizedCaseInsensitiveContains(word))
        #expect(!files.contains("864209"))
        #expect(lines.contains { $0.kind == .press && $0.event == "typing" })
        #expect(!files.contains(NSUserName() + "/"))
    }

    @Test("Days marked in the curve of History are one line, with the days where the pointer let go, however often it moved on the way")
    func markedDays() async throws {
        let (lines, _) = try await played { user in
            try await user.click("History")
            let page = try #require(user.sight.views(of: HistoryView.self).first as? HistoryView)
            try await user.drag(Spot.view(page.curve).part(0.4, 0.5), to: Spot.view(page.curve).part(0.7, 0.5))
            let marked = try #require(page.model?.marked)
            #expect(user.store.tradeHistory.page.marked == marked)
        }
        let marks = lines.filter { $0.event == "show-history" && $0["what"]?.text == "days" }
        #expect(marks.count == 1 && marks.first?["to"]?.text?.isEmpty == false)
    }

    @Test("The other private places: Reset Keel, the shortcuts, a new PIN, the search of History, a statement and an article")
    func morePrivateWords() async throws {
        let word = "quixomel"
        var news: [String] = []
        let (lines, files) = try await played { user in
            let store = user.store
            // An article: neither its headline nor its text.
            await store.selectSymbol("NVDA", page: .trade)
            await user.settle()
            let headline = try #require(store.liveHeadlines.first { $0.relatedSymbols.contains("NVDA") } ?? store.liveHeadlines.first)
            #expect(await store.openNewsArticle(id: headline.id))
            news = [headline.headline] + (store.tradeDetailState.loadedArticle?.paragraphs ?? [])
            // A statement with an account of its own, and a file that is none.
            let rows = [StatementWriter.Row(symbol: "NVDA", time: "2026-12-01, 10:00:00", quantity: "10", price: "180")]
            _ = await store.tradeHistory.importStatement(StatementWriter(account: "U7654321", rows: rows).data)
            #expect(await store.tradeHistory.importStatement(StatementWriter(title: word, account: "U7654321", rows: rows).data) == false)
            let missing = FileManager.default.temporaryDirectory.appendingPathComponent("U7654321_\(UUID().uuidString).csv")
            #expect(await store.tradeHistory.importFile(missing) == false)
            await store.navigate(to: .history)
            await user.settle()
            try await user.click(.kind(NSTextField.self, in: HistoryView.self))
            await user.type(word)
            #expect(user.keyboardOwner.text == word)
            // The window of the shortcuts.
            await user.press(.escape)
            let main = user.window
            store.openAuxiliaryWindow("settings.shortcuts")
            await user.turns(to: try #require(await user.opensWindow("settings.shortcuts")))
            await user.type(word)
            #expect(user.keyboardOwner.text == word)
            store.closeAuxiliaryWindow("settings.shortcuts")
            await user.turns(to: main)
            // Reset Keel, on the lock.
            await user.press("l", .command)
            #expect(await user.waits { store.isLocked })
            #expect(await user.nowSees("Forgot PIN?"))
            try await user.click("Forgot PIN?")
            await user.type(word)
            #expect(user.keyboardOwner.text?.localizedCaseInsensitiveContains(word) == true)
        }
        #expect(!files.localizedCaseInsensitiveContains(word))
        #expect(!files.contains("7654321"))
        #expect(news.count > 1)
        for text in news where !text.isEmpty { #expect(!files.contains(text.prefix(40))) }
        #expect(lines.contains { $0.kind == .data && $0.event == "imported" })
        #expect(lines.filter { $0.kind == .data && $0.event == "not-imported" }.count == 2)
    }

    @Test("A digit that misses the field of a new PIN is typing, not a key with a name")
    func pinBesideItsField() async throws {
        let (lines, _) = try await played { user in
            try await UsingTheKeyboardTests.Opening.toPrivacy(user)
            try await user.click("Change PIN…")
            let sheet = try #require(user.sight.views(of: ChangePinSheet.self).first)
            sheet.window?.makeFirstResponder(sheet)
            user.store.log.write(.mark, "beside the field")
            await user.press("7")
        }
        let mark = try #require(lines.first { $0.kind == .mark })
        let presses = lines.filter { $0.kind == .press && $0.number > mark.number }
        #expect(presses.map(\.event) == ["typing"])
        #expect(presses.allSatisfy { $0["key"] == nil })
    }

    @Test("The range of a chart: who set it, a person or Keel")
    func rangeOfAChart() async throws {
        let (lines, _) = try await played { user in
            let store = user.store
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            await user.settle()
            store.zoomTradeChart(by: 1)
            store.selectTradeChartInterval("1h")
            await user.settle()
        }
        let ranges = lines.filter { $0.kind == .view && $0.event == "chartPart" }
        #expect(ranges.map { $0["by"]?.text } == ["person", "Keel"])
    }

    @Test("Making an alert in its window: each choice has its act, and so has the alert that is kept")
    func alertWindow() async throws {
        let (lines, _) = try await played { user in
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: user.store))
            #expect(window.chooseKind(.fallsBelow))
            window.chooseRepeat(.onceADay)
            window.typeText("abc", in: .value)
            #expect(await window.save() == false)
            window.typeText("150", in: .value)
            #expect(await window.save())
        }
        let acts = lines.filter { $0.kind == .do }
        #expect(acts.contains { $0.event == "choose-alert-kind" && $0["condition"]?.text == AlertKindId.fallsBelow.rawValue })
        #expect(acts.filter { $0.event == "save-alert" }.map { $0["result"]?.text } == ["refused", "done"])
        let kept = try #require(acts.first { $0.event == "keep-alert" })
        #expect(kept["result"]?.text == "done")
        #expect(String(describing: kept.fields).contains("v=150"))
    }

    @Test("The app opens with one log for everything: its parts in their order, the connection after the windows, and the end as the last line")
    func startAndEnd() async throws {
        // The place of the clicks belongs to the whole program: no other test writes there meanwhile.
        try await AppUser.opensKeel { _ in
            let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-start")
            defer { try? FileManager.default.removeItem(at: root) }
            let log = AppLog(rootDirectory: root)
            let app = AppDelegate(
                isHeadless: true, customRootDirectory: root, customClock: TestClock(), customEffects: .silent(), isolateSampleDay: true,
                log: log
            )
            await app.bootstrapWorkspace()
            let store = try #require(app.store)
            #expect(store.connectionState.isConnected)
            #expect(app.mainWindowController?.problemDesk.records?.writer === log.writer)
            await app.performGracefulQuit()

            let lines = LogReader(rootDirectory: root).lines()
            #expect(Set(lines.map(\.run)).count == 1)
            let starts = lines.filter { $0.kind == .app && $0.event == "started" }
            #expect(starts.map { $0["part"]?.text } == ["kept-files", "store", "windows", "broker"])
            let ready = try #require(lines.first { $0.kind == .app && $0.event == "ready" })
            let connect = try #require(lines.first { $0.kind == .broker && $0.event == "connect" })
            #expect(ready.number < connect.number)
            #expect(lines.last?.kind == .log && lines.last?.event == "end")
            #expect(lines.contains { $0.kind == .app && $0.event == "quit" })
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("sample-day/logs").path(percentEncoded: false)))
        }
    }

    @Test("A thousand prices a second cost the main thread nothing worth naming")
    func manyPrices() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-fast")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(rootDirectory: root)
        let hub = BrokerEventHub(log: writer.log)
        let quote = Quote(symbol: "NVDA", last: 180, feedKind: .live)
        let clock = ContinuousClock()
        for _ in 0..<100 { hub.publish(.quoteUpdated(contractId: "NVDA", quote: quote)) }
        let silent = BrokerEventHub()
        let rounds = (0..<9).map { _ in
            let with = clock.measure { for _ in 0..<1_000 { hub.publish(.quoteUpdated(contractId: "NVDA", quote: quote)) } }
            let without = clock.measure { for _ in 0..<1_000 { silent.publish(.quoteUpdated(contractId: "NVDA", quote: quote)) } }
            return with - without
        }
        // One percent of a core is ten milliseconds of each second.
        #expect((rounds.min() ?? .seconds(1)) < .milliseconds(10))
        writer.end(why: "test")
        #expect(LogReader(rootDirectory: root).lines(kind: .broker).count < 20)
    }
}
