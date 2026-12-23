import Foundation
import Testing
@testable import KeelDomain

@Suite("KeelDomain A56 — the file for another Mac")
struct MacFileTests {
    private let account = AccountNumber(written: "DU0000000")
    private let owner = AccountNumber(written: "DU0000000")

    private func full() throws -> TestMac {
        var mac = TestMac(0xAB)
        try mac.change { data in
            data.editList("mine") { $0.symbols = ["NVDA", "BRK B"]; $0.sorting = ListSorting(field: "chg", isAscending: false) }
            data.lists.append(PersonList(id: "gone", name: "Gone"))
            data.put(try priceAlert("a", above: 150.05, note: "a \"note\" / with signs"))
            data.lockStocks = [lockStock("AMD")]
            data.settings[.portfolioColumnWidths] = .table(["qty": .number(81.5)])
            data.settings[.notifyFills] = .table(["inKeel": .flag(true), "macOS": .flag(false), "sound": .flag(true)])
            data.settings[.movingAverages] = .numbers([5, 20])
            data.settings[.pinnedIntervals] = .texts([])
            data.riskPerTrade = [RiskPerTrade(account: account, amount: 250)]
        }
        mac.change { $0.lists.removeAll { $0.id == "gone" } }
        return mac
    }

    private func statement(_ days: ClosedRange<Int> = 1...20, trades: Int = 2) throws -> RecordedStatement {
        let first = TradeDate(year: 2026, month: 7, day: days.lowerBound)
        let option = RecordedContract(symbol: "NVDA", conId: 77, option: .init(expiry: TradeDate(year: 2026, month: 12, day: 18), strike: Decimal(string: "182.5") ?? 0, right: .put))
        let all = (0..<trades).map { number in
            RecordedTrade(
                account: owner, contract: number.isMultiple(of: 2) ? RecordedContract(symbol: "TSM", names: ["TSM", "OLD"]) : option,
                time: first.easternDate(hour: 10, minute: number % 60), tradeDate: first, signedQuantity: Decimal(string: "-0.0371") ?? 0,
                price: Decimal(string: "12345678901.123456789") ?? 0, amount: Decimal(string: "0.1") ?? 0,
                commission: Decimal(string: "-1.0000001") ?? 0, realizedProfit: number == 0 ? nil : Decimal(string: "3.30"), codes: ["C", "Ep"]
            )
        }
        return RecordedStatement(
            account: account, period: first...TradeDate(year: 2026, month: 7, day: days.upperBound),
            generatedAt: first.easternDate(hour: 20, minute: 1), trades: all, cancelled: Array(all.prefix(1))
        )
    }

    private func object(_ mac: TestMac, history: StampedTable<RecordedStatement> = StampedTable()) throws -> [String: Any] {
        let data = try MacFile(keelVersion: "1.0", macName: "Mac", mac: mac.number, savedAt: mac.now, state: mac.state, history: history).encoded()
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func read(_ object: [String: Any]) throws -> MacFile {
        // As a Keel that knows these things would have written it, with the check sum of all of it.
        try MacFile.read(MacFile.sealed(JSONSerialization.data(withJSONObject: object, options: .sortedKeys)))
    }

    @Test("What is written is read again, exactly, and the same state gives the same bytes")
    func roundTrip() throws {
        let mac = try full()
        var history = StampedTable<RecordedStatement>()
        history.put(try statement(), at: mac.now, on: mac.number)
        history.put(try statement(5...9), at: mac.now, on: mac.number)
        history.remove(try statement(5...9).key, at: mac.now, on: mac.number)
        let file = MacFile(keelVersion: "1.0 (7)", macName: "Studio / 2", mac: mac.number, savedAt: mac.now + 0.7, state: mac.state, history: history)
        let read = try MacFile.read(file.encoded())
        #expect(read == file && read.leftOut.isEmpty)
        #expect(read.state.data == mac.data && read.savedAt == mac.now && read.mac == mac.number)
        #expect(read.history.things == [try statement()] && read.history.entries.count == 2)
        #expect(try read.encoded() == file.encoded())
        // The stores of A50 can keep a state by itself.
        #expect(try JSONDecoder().decode(PersonState.self, from: JSONEncoder().encode(mac.state)) == mac.state)
    }

    @Test("A removed statement does not come back with an older file")
    func removedStatement() throws {
        let mac = try full()
        var here = StampedTable<RecordedStatement>()
        here.put(try statement(), at: mac.now, on: mac.number)
        let there = try mac.file(history: here).history
        here.remove(try statement().key, at: mac.now + 5, on: mac.number)
        #expect(here.joined(with: there).things.isEmpty && there.joined(with: here) == here)
    }

    @Test("Only what belongs to the person is in it")
    func noOtherFields() throws {
        let mac = try full()
        var history = StampedTable<RecordedStatement>()
        history.put(try statement(), at: mac.now, on: mac.number)
        let object = try object(mac, history: history)
        #expect(Set(object.keys) == ["app", "check", "form", "keel", "mac", "savedAt", "content", "history"])
        let content = try #require(object["content"] as? [String: Any])
        #expect(Set(content.keys) == ["lists", "listOrder", "alerts", "lockStocks", "lockOrder", "settings", "riskPerTrade"])
        // No name of a setting speaks of the PIN, the lock, the Gateway or a place of a window.
        let forbidden = ["pin", "lock", "gateway", "host", "port", "client", "frame", "window", "budget", "reconnect", "lastpage"]
        let allowed: Set<PersonSetting> = [.pinnedIntervals, .alertsHideTextWhileLocked]
        for setting in PersonSetting.allCases where !allowed.contains(setting) {
            // `portfolio` holds the letters of a port.
            let name = setting.rawValue.lowercased().replacingOccurrences(of: "portfolio", with: "")
            #expect(!forbidden.contains { name.contains($0) }, "\(setting)")
        }
    }

    @Test("An alert on a position goes along without the position, and is watched again when the position is known")
    func positionAlert() throws {
        let contract = try Contract.stock("NVDA", conId: 1)
        let position = try Position(accountId: owner, contract: contract, quantity: 98_765, averagePrice: 171.77, unrealizedPnL: 54_321)
        let sound = AlertSoundRecord(timestamp: TestMac.start, tradeDate: TradeDate(year: 2026, month: 6, day: 1), minuteOfDayET: 600, value: 1, formattedValue: "SOUNDED")
        let rule = try AlertRule(
            id: "p", subject: .stockPosition(position), condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(500)]),
            note: "take some", lastEvaluatedValue: 424_242, seenHeadlineIds: ["HEADLINE"], sounds: [sound]
        )
        var mac = TestMac(1)
        mac.change { $0.put(PersonAlert(rule, account: account)) }
        let text = String(decoding: try MacFile(keelVersion: "1", macName: "M", mac: mac.number, savedAt: mac.now, state: mac.state).encoded(), as: UTF8.self)
        for word in ["98765", "171.77", "54321", "424242", "HEADLINE", "SOUNDED"] { #expect(!text.contains(word), "\(word)") }

        let alert = try #require(try mac.file().state.data.alert("p"))
        #expect(alert.account == account && alert.needsPosition)
        #expect(try alert.rule(now: mac.now) == nil)
        #expect(try alert.rule(position: Position(accountId: owner, contract: .stock("AMD"), quantity: 1, averagePrice: 1), now: mac.now) == nil)
        let made = try #require(try alert.rule(position: position, now: mac.now))
        #expect(made.subject == rule.subject && made.condition == rule.condition && made.note == rule.note && made.id == "p")
        #expect(made.createdAt == mac.now && !made.watch.knowsSide && made.sounds.isEmpty && made.seenHeadlineIds.isEmpty)
        #expect(PersonAlert(made, account: account).saysTheSame(as: alert))
    }

    @Test("An alert that watches the same thing keeps what it has seen here; another one begins anew")
    func alertsOfTheEngine() throws {
        let old = try AlertRule(id: "a", subject: .stock("AMD"), condition: .priceAbove(150), isEnabled: false, offReason: .turnedItselfOff, isArmed: false, createdAt: TestMac.start, lastEvaluatedValue: 151)
        let now = TestMac.start + 86_400
        let same = try #require(try priceAlert("a", note: "again").rule(replacing: old, now: now))
        #expect(same.createdAt == old.createdAt && same.lastEvaluatedValue == 151 && same.note == "again")
        // Turned on by the other Mac while the price is beyond the level: no sound for that.
        #expect(same.isEnabled && same.isArmed && same.offReason == nil && !same.watch.knowsSide)
        let other = try #require(try priceAlert("a", above: 160).rule(replacing: old, now: now))
        #expect(other.createdAt == now && other.lastEvaluatedValue == nil && !other.watch.knowsSide && other.chartLevelPrice == 160)

        let option = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
        let index = try Contract(symbol: "VIX", kind: .index)
        let rules = [
            try AlertRule(id: "o", subject: .option(contract: option, position: nil), condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(3)], priceBasis: .bid), hours: .custom([.early, .regular])),
            try AlertRule(id: "i", subject: .symbol(index), condition: .priceAbove(30), allowIndexAlerts: true),
            try AlertRule(id: "c", subject: .account, condition: AlertCondition(kind: .risesAbove), isEnabled: false)
        ]
        var mac = TestMac(1)
        mac.change { $0.alerts = rules.map { PersonAlert($0, account: $0.subject == .account ? account : nil) } }
        let file = try mac.file()
        #expect(file.leftOut.isEmpty && file.state == mac.state)
        for rule in rules {
            let made = try #require(try file.state.data.alert(rule.id)?.rule(now: now))
            #expect(made.subject == rule.subject && made.condition == rule.condition && made.hours == rule.hours && made.isEnabled == rule.isEnabled)
        }
    }

    @Test("What was true already when an alert came along makes no sound; the next crossing does")
    func noSoundForThePast() throws {
        // 11:00 AM on a trading day, with the price beyond the level.
        let now = TradeDate.canonicalMockToday.easternDate(hour: 11, minute: 0)
        let rule = try #require(try priceAlert("a", above: 150).rule(now: now))
        var state = AlertEngineState(rules: [rule])
        var sounds: [Bool] = []
        for (step, price) in [155.0, 156, 149, 148, 151].enumerated() {
            let result = AlertEvaluator.evaluate(state: state, snapshot: AlertMarketSnapshot(
                timestamp: now + Double(step + 1) * 60, isConnected: true, quotesBySymbol: ["AMD": Quote(symbol: "AMD", last: price, previousClose: 140)]
            ))
            state = result.state
            sounds.append(!result.deliveries.isEmpty)
        }
        #expect(sounds == [false, false, false, false, true])
    }

    // MARK: - Files that are not right

    private func refusal(_ data: Data) -> MacFileError? {
        do throws(MacFileError) {
            _ = try MacFile.read(data)
            return nil
        } catch {
            return error
        }
    }

    @Test("A foreign file")
    func foreign() throws {
        for text in ["", "hello", "{}", "[]", "[1, 2]", "null", "{\"app\": \"other\", \"form\": 1}", "{\"form\": 1}", "Statement,Header,Field Name", "{\"app\": 5}"] {
            #expect(refusal(Data(text.utf8)) == .notKeel, "\(text)")
        }
        #expect(refusal(Data([0x89, 0x50, 0x4E, 0x47, 0, 0xFF, 0xFE])) == .notKeel)
    }

    @Test("One changed digit in a file that is still JSON: damaged")
    func changedDigit() throws {
        let data = try MacFile(keelVersion: "1", macName: "M", mac: MacNumber(1), savedAt: TestMac.start, state: try full().state).encoded()
        let text = String(decoding: data, as: UTF8.self)
        #expect(refusal(data) == nil)
        for (old, new) in [("\"amount\":250", "\"amount\":950"), ("\"check\":\"", "\"check\":\"0"), ("\"keel\":\"1\"", "\"keel\":\"2\"")] {
            try #require(text.contains(old))
            #expect(refusal(Data(text.replacingOccurrences(of: old, with: new).utf8)) == .damaged, "\(old)")
        }
    }

    @Test("A newer form, whatever else is in it")
    func newer() throws {
        var object = try object(try full())
        object["form"] = 2
        #expect(throws: MacFileError.newerForm(2)) { try read(object) }
        #expect(throws: MacFileError.newerForm(9)) { try read(["app": MacFile.mark, "form": 9, "content": "quite another"]) }
    }

    @Test("A damaged file: cut off anywhere, or without a part")
    func damaged() throws {
        let data = try MacFile(keelVersion: "1", macName: "M", mac: MacNumber(1), savedAt: TestMac.start, state: try full().state).encoded()
        for length in stride(from: 40, to: data.count, by: 97) { #expect(refusal(data.prefix(length)) == .damaged, "\(length)") }
        let object = try object(try full())
        for key in object.keys where key != "app" {
            var other = object
            other[key] = nil
            #expect(throws: MacFileError.damaged, "\(key)") { try read(other) }
            other[key] = ["nonsense"]
            #expect(throws: MacFileError.damaged, "\(key)") { try read(other) }
        }
        let content = try #require(object["content"] as? [String: Any])
        for key in content.keys {
            var (other, less) = (object, content)
            less[key] = nil
            other["content"] = less
            #expect(throws: MacFileError.damaged, "\(key)") { try read(other) }
        }
    }

    @Test("Fields and things that this version does not know are left out and counted, all others are taken")
    func unknown() throws {
        let mac = try full()
        var history = StampedTable<RecordedStatement>()
        history.put(try statement(), at: mac.now, on: mac.number)
        var object = try object(mac, history: history)
        let known = try read(object)
        object["more"] = ["a": 1]
        var content = try #require(object["content"] as? [String: Any])
        content["drawings"] = [1, 2]
        let stamp: [String: Any] = ["time": 5, "mac": "00000000000000ab"]

        var settings = try #require(content["settings"] as? [String: Any])
        settings["showsClouds"] = ["value": true, "stamp": stamp]
        settings["theme"] = ["value": 7, "stamp": stamp]
        content["settings"] = settings

        var alerts = try #require(content["alerts"] as? [String: Any])
        var alert = try #require(alerts["a"] as? [String: Any])
        var value = try #require(alert["value"] as? [String: Any])
        value["colour"] = "red"
        alert["value"] = value
        alerts["a"] = alert
        value["kind"] = "earthquake"
        alerts["b"] = ["value": value, "stamp": stamp]
        alerts["c"] = alert // the id is another one
        alerts["d"] = ["value": NSNull()] // a deletion without a time
        alerts["e"] = ["value": NSNull(), "stamp": ["time": -4, "mac": "00000000000000ab"]]
        alerts["f"] = ["value": NSNull(), "stamp": ["time": Int64.max, "mac": "00000000000000ab"]]
        content["alerts"] = alerts

        var lists = try #require(content["lists"] as? [String: Any])
        var mine = try #require(lists["mine"] as? [String: Any])
        var symbols = try #require(mine["symbols"] as? [String: Any])
        symbols["not a symbol!"] = ["value": true, "stamp": stamp]
        mine["symbols"] = symbols
        lists["mine"] = mine
        lists["x"] = ["name": "of another kind"]
        content["lists"] = lists
        content["riskPerTrade"] = ["DU0000000": ["value": ["account": "DU0000000", "amount": -3], "stamp": stamp]]
        object["content"] = content
        var statements = try #require(object["history"] as? [String: Any])
        statements["x"] = 5
        object["history"] = statements

        let file = try read(object)
        #expect(file.leftOut == [.settings: 2, .alerts: 5, .lists: 1, .listSymbols: 1, .riskPerTrade: 1, .history: 1])
        #expect(file.state.lists == known.state.lists && file.state.alerts == known.state.alerts && file.history == known.history)
        #expect(file.state.data.settings.count == known.state.data.settings.count - 1)
        // What was left out does no harm to what is here.
        #expect(known.state.joined(with: file.state) == known.state)
    }

    @Test("What an import brings says whether anything is new, the trades included")
    func news() throws {
        let mac = try full()
        var news = JoinNews(from: try mac.file().state, to: mac.state, trades: [TradeNews(account: account, new: 0, alreadyThere: 41)])
        #expect(news.isNothingNew && news.staying.isEmpty && news.joined == mac.state)
        news.trades = [TradeNews(account: account, new: 1)]
        #expect(!news.isNothingNew)
        let first = JoinNews(from: mac.state, to: TestMac(2).state)
        #expect(first.alerts.count == 1 && first.lockStocks.count == 1 && first.riskPerTrade.count == 1)
        #expect(first.lists.map(\.addedSymbols) == [["NVDA", "BRK B"]])
        #expect(first.settings == [.notifyFills] && first.layouts == [.portfolioColumnWidths, .pinnedIntervals, .movingAverages])
    }

    @Test("5,000 trades are the same after they went through the file")
    func manyTrades() throws {
        let mac = try full()
        var history = StampedTable<RecordedStatement>()
        history.put(try statement(trades: 5_000), at: mac.now, on: mac.number)
        let file = try mac.file(history: history)
        #expect(file.history.things.first?.trades.count == 5_000 && file.history == history)
    }
}
