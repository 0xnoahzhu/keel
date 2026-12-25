import Foundation
import Testing
@testable import KeelDomain

@Suite("KeelDomain A56 — joining the data of two Macs")
struct TwoMacsJoiningTests {
    // MARK: - Stamps

    @Test("A stamp is newer than the one it replaces, also after the clock was set back")
    func stamps() {
        let (one, two) = (MacNumber(1), MacNumber(2))
        let first = ChangeStamp.next(after: nil, at: TestMac.start, on: one)
        #expect(first.date == TestMac.start)
        let later = ChangeStamp.next(after: first, at: TestMac.start - 86_400 * 400, on: two)
        #expect(later > first && later.time == first.time + 1 && later.mac == two)
        #expect(ChangeStamp.next(after: first, at: TestMac.start, on: one) > first)
        #expect(ChangeStamp.next(after: first, at: TestMac.start + 5, on: one).time == first.time + 5_000)
        // Clocks that say nothing of use.
        #expect(ChangeStamp.next(after: nil, at: Date(timeIntervalSince1970: -.infinity), on: one).time == 0)
        #expect(ChangeStamp.next(after: nil, at: .distantPast, on: one).time == 0)
        let far = ChangeStamp.next(after: nil, at: Date(timeIntervalSince1970: 1e300), on: one)
        #expect(ChangeStamp.next(after: far, at: TestMac.start, on: one) > far)
    }

    @Test("With equal times the larger number of the Mac decides; without a stamp a thing is older than any other")
    func equalTimes() {
        let (a, b) = (Stamped("a", .next(after: nil, at: TestMac.start, on: MacNumber(9))), Stamped("b", .next(after: nil, at: TestMac.start, on: MacNumber(8))))
        #expect(a.joined(with: b) == a && b.joined(with: a) == a)
        let old = Stamped("c", ChangeStamp(time: 0, mac: MacNumber(0)))
        #expect(Stamped("z").joined(with: old) == old && old.joined(with: Stamped("z")) == old)
        // Two first starts that differ come to the same, whoever asks.
        #expect(Stamped("x").joined(with: Stamped("y")) == Stamped("y").joined(with: Stamped("x")))
        // The same stamp on both sides of a deletion, as after a backup was put back: nothing gets lost.
        let thing = Stamped<String?>("x", a.stamp), gone = Stamped<String?>(nil, a.stamp)
        #expect(thing.joined(with: gone) == thing && gone.joined(with: thing) == thing)
    }

    @Test("Saving what is there already gives no stamp")
    func nothingChanged() throws {
        var mac = TestMac(1)
        let untouched = mac.state
        mac.change { _ in }
        #expect(mac.state == untouched)
        try mac.change { $0.put(try priceAlert("a")); $0.lists[1].symbols = ["NVDA"]; $0.lockStocks = [lockStock("AMD")] }
        let touched = mac.state
        mac.change { _ in }
        #expect(mac.state == touched)
        // Keel has looked up the number and the name of the stock in the meantime.
        let detailed = try Contract(conId: 4391, symbol: "AMD", name: "ADVANCED MICRO DEVICES", kind: .stock, primaryExchange: "NASDAQ")
        let rule = try AlertRule(id: "a", subject: .symbol(detailed), condition: .priceAbove(150), createdAt: mac.now)
        mac.change {
            $0.alerts = [PersonAlert(rule, account: nil)]
            $0.lockStocks = [LockStock(symbol: "AMD", name: "Advanced Micro Devices", primaryExchange: "NASDAQ", conId: 4391)]
        }
        #expect(mac.state == touched)
    }

    @Test("What was changed comes out as it was put in")
    func roundTrip() throws {
        var numbers = SeededNumbers(seed: 5)
        var mac = TestMac(1)
        for _ in 0..<300 {
            var wanted = mac.data
            try randomChange(&wanted, &numbers)
            mac.change { $0 = wanted }
            #expect(mac.data == wanted)
        }
    }

    // MARK: - Every kind of thing

    private func two(_ common: (inout PersonData) throws -> Void) throws -> (TestMac, TestMac) {
        var one = TestMac(1)
        try one.change { try common(&$0) }
        var two = TestMac(2, now: one.now)
        two.take(try one.file())
        #expect(two.data == one.data)
        return (one, two)
    }

    private func exchange(_ one: inout TestMac, _ two: inout TestMac) throws {
        let (first, second) = (try one.file(), try two.file())
        one.take(second)
        two.take(first)
        #expect(one.state == two.state)
        #expect(JoinNews(from: first.state, to: two.state).isNothingNew && two.state.joined(with: first.state) == two.state)
    }

    @Test("Lists: new, changed, deleted, changed on both")
    func lists() throws {
        var (one, two) = try two {
            $0.editList("mine") { $0.symbols = ["NVDA", "AMD", "TSLA"] }
            $0.lists.append(PersonList(id: "r1", name: "Chips", symbols: ["TSM"]))
        }
        one.change { $0.editList("mine") { $0.symbols = ["NVDA", "AMD", "TSLA", "AVGO"] } }
        one.change { $0.lists.removeAll { $0.id == "r1" }; $0.lists.insert(PersonList(id: "r2", name: "Banks", symbols: ["JPM", "BAC"]), at: 0) }
        two.change(after: 60) { $0.editList("mine") { $0.symbols = ["TSLA", "NVDA", "MU"]; $0.name = "Mine too" } }
        let file = try one.file()
        let news = JoinNews(from: file.state, to: two.state)
        #expect(news.lists.count == 3 && !news.isNothingNew)
        guard case .new(let banks) = news.lists.first(where: { $0.thing.id == "r2" }) else { Issue.record("no new list"); return }
        #expect(banks.name == "Banks" && banks.symbols == ["JPM", "BAC"])
        #expect(news.lists.last == .deleted(PersonList(id: "r1", name: "Chips", symbols: ["TSM"])))
        let mine = try #require(news.lists.first { $0.thing.id == "mine" })
        #expect(mine.addedSymbols == ["AVGO"] && mine.removedSymbols == [] && mine.formerName == nil && !mine.isReordered)
        #expect(news.staying.contains(.deletedSymbol("AMD", in: mine.thing)))
        #expect(news.staying.contains(.list(mine.thing)) == false)

        try exchange(&one, &two)
        // Symbol by symbol, in the order of the Mac that ordered them last.
        #expect(one.data.list("mine")?.symbols == ["TSLA", "NVDA", "MU", "AVGO"])
        #expect(one.data.list("mine")?.name == "Mine too")
        #expect(one.data.list("r1") == nil)
        #expect(one.data.lists.map(\.id) == ["r2", "all", "mine", "alerts"])
    }

    @Test("A symbol that was added on both Macs, and one that was taken out and put back")
    func symbols() throws {
        var (one, two) = try two { $0.editList("mine") { $0.symbols = ["NVDA", "AMD"] } }
        one.change { $0.editList("mine") { $0.symbols = ["NVDA", "AMD", "MU"] } }
        two.change(after: 5) { $0.editList("mine") { $0.symbols = ["NVDA", "AMD", "TSM", "MU"] } }
        one.change(after: 10) { $0.editList("mine") { $0.symbols = ["AMD", "MU"] } }
        one.change(after: 10) { $0.editList("mine") { $0.symbols = ["AMD", "MU", "NVDA"] } }
        try exchange(&one, &two)
        #expect(Set(one.data.list("mine")?.symbols ?? []) == ["AMD", "MU", "NVDA", "TSM"])
        #expect(one.data.list("mine")?.symbols.count == 4)
    }

    @Test("A list that was deleted here and changed there: the later of both counts, and it comes back whole")
    func deletedAndChanged() throws {
        var (one, two) = try two { $0.lists.append(PersonList(id: "r1", name: "Chips", symbols: ["TSM", "MU"])) }
        var (three, four) = (one, two)
        one.change(after: 10) { $0.lists.removeAll { $0.id == "r1" } }
        two.change(after: 20) { $0.editList("r1") { $0.symbols.append("AVGO") } }
        let news = JoinNews(from: try two.file().state, to: one.state)
        #expect(news.lists.map(\.thing.symbols) == [["TSM", "MU", "AVGO"]])
        try exchange(&one, &two)
        #expect(one.data.list("r1") == PersonList(id: "r1", name: "Chips", symbols: ["TSM", "MU", "AVGO"]))

        three.change(after: 30) { $0.lists.removeAll { $0.id == "r1" } }
        four.change(after: 20) { $0.editList("r1") { $0.symbols.append("AVGO"); $0.name = "Chips 2" } }
        let stays = JoinNews(from: try four.file().state, to: three.state)
        #expect(stays.isNothingNew)
        #expect(stays.staying == [.deletedList(PersonList(id: "r1", name: "Chips 2", symbols: ["TSM", "MU", "AVGO"]))])
        // Sorted by a click there after it was deleted here: that alone does not bring it back.
        four.change(after: 40) { $0.editList("r1") { $0.sorting = ListSorting(field: "chg", isAscending: false) } }
        try exchange(&three, &four)
        #expect(three.data.list("r1") == nil)
        // Undo, and its stamp is newer than the deletion.
        three.now -= 86_400
        three.change { $0.lists.append(PersonList(id: "r1", name: "Chips", symbols: ["TSM"])) }
        try exchange(&three, &four)
        #expect(four.data.list("r1")?.symbols == ["TSM"] && four.data.list("r1")?.name == "Chips")
    }

    @Test("Automatic lists and those of a scanner: order, hiding and sorting go along, their symbols are not the person's")
    func otherLists() throws {
        var (one, two) = try two { $0.lists.append(PersonList(id: "s1", name: "Top % gainers", symbols: ["AAPL"], scannerCode: "TOP_PERC_GAIN")) }
        #expect(two.data.list("s1")?.symbols == [] && two.data.list("s1")?.scannerCode == "TOP_PERC_GAIN")
        one.change { $0.editList("all") { $0.symbols = ["TSLA", "AMD"]; $0.isHidden = true } }
        two.change { $0.editList("all") { $0.sorting = ListSorting(field: "pct", isAscending: false) } }
        // An automatic list cannot be deleted; data without it are not a deletion.
        two.change { $0.lists.removeAll { $0.id == "alerts" } }
        try exchange(&one, &two)
        #expect(one.data.list("all") == PersonList(
            id: "all", name: "All", symbols: ["TSLA", "AMD"], isAutomatic: true, isHidden: true, sorting: ListSorting(field: "pct", isAscending: false)
        ))
        #expect(one.data.list("alerts") != nil)
    }

    @Test("Alerts: new, changed, deleted, changed on both")
    func alerts() throws {
        var (one, two) = try two { data in
            for id in ["changed", "deleted", "both", "deletedThere"] { data.put(try priceAlert(id)) }
        }
        try one.change {
            $0.put(try priceAlert("new", "NVDA"))
            $0.put(try priceAlert("changed", above: 160))
            $0.put(try priceAlert("both", above: 170))
            $0.put(try priceAlert("deletedThere", note: "still wanted"))
            $0.alerts.removeAll { $0.id == "deleted" }
        }
        try two.change(after: 60) {
            $0.put(try priceAlert("both", above: 180))
            $0.alerts.removeAll { $0.id == "deletedThere" }
        }
        let news = JoinNews(from: try one.file().state, to: two.state)
        #expect(news.alerts.contains(.new(try priceAlert("new", "NVDA"))))
        #expect(news.alerts.contains(.changed(from: try priceAlert("changed"), to: try priceAlert("changed", above: 160))))
        #expect(news.alerts.contains(.deleted(try priceAlert("deleted"))))
        #expect(news.alerts.count == 3 && news.lists.isEmpty && news.settings.isEmpty && news.layouts.isEmpty)
        #expect(Set(news.staying) == [.alert(try priceAlert("both", above: 180)), .deletedAlert(try priceAlert("deletedThere", note: "still wanted"))])
        try exchange(&one, &two)
        #expect(Set(one.data.alerts.map(\.id)) == ["new", "changed", "both"])
        #expect(one.data.alert("both")?.numbers == ["v": 180])
    }

    @Test("Lock screen stocks: new, deleted, in the order of the Mac that ordered them last, more than twenty too")
    func lockStocks() throws {
        var (one, two) = try two { $0.lockStocks = ["AMD", "SPY", "QQQ"].map(lockStock) }
        one.change { $0.lockStocks = ["QQQ", "AMD", "MU"].map(lockStock) }
        two.change(after: 60) { $0.lockStocks.append(lockStock("DIS")) }
        let news = JoinNews(from: try one.file().state, to: two.state)
        #expect(news.lockStocks == [.new(lockStock("MU")), .deleted(lockStock("SPY"))] && news.isLockOrderNew)
        try exchange(&one, &two)
        #expect(one.data.lockStocks.map(\.symbol) == ["QQQ", "AMD", "MU", "DIS"])
        #expect(JoinNews(from: two.state, to: one.state).staying.isEmpty)
        one.change { $0.lockStocks += (0..<12).map { lockStock("AA" + String(UnicodeScalar(UInt8(65 + $0)))) } }
        two.change { $0.lockStocks += (0..<12).map { lockStock("BB" + String(UnicodeScalar(UInt8(65 + $0)))) } }
        try exchange(&one, &two)
        #expect(one.data.lockStocks.count == 28)
    }

    @Test("Settings, layouts and the risk of each account: the newer one of each")
    func settings() throws {
        let paper = AccountNumber("DU0000000"), live = AccountNumber("U0000000")
        var (one, two) = try two { $0.riskPerTrade = [RiskPerTrade(account: paper, amount: 200)] }
        one.change {
            $0.settings[.theme] = .text("dark")
            $0.settings[.showsMarketStrip] = .flag(false)
            $0.settings[.sidebarWidth] = .number(300)
            $0.riskPerTrade = [RiskPerTrade(account: paper, amount: 500), RiskPerTrade(account: live, amount: 50)]
        }
        two.change(after: 60) { $0.settings[.showsMarketStrip] = .flag(true) }
        #expect(two.state.settings[.showsMarketStrip]?.stamp == nil)
        two.change(after: 60) { $0.settings[.theme] = .text("light") }
        let news = JoinNews(from: try one.file().state, to: two.state)
        #expect(news.settings == [.showsMarketStrip] && news.layouts == [.sidebarWidth])
        #expect(news.riskPerTrade == [
            .changed(from: RiskPerTrade(account: paper, amount: 200), to: RiskPerTrade(account: paper, amount: 500)),
            .new(RiskPerTrade(account: live, amount: 50))
        ])
        #expect(news.staying == [.setting(.theme)])
        try exchange(&one, &two)
        #expect(one.data.settings[.theme] == .text("light") && one.data.settings[.sidebarWidth] == .number(300))
        // A value that this setting cannot have, and a risk that is none.
        let before = one.state
        one.change {
            $0.settings[.theme] = .flag(true)
            $0.settings[.sidebarWidth] = .number(.infinity)
            $0.riskPerTrade = [RiskPerTrade(account: paper, amount: .nan), RiskPerTrade(account: live, amount: -5)]
        }
        #expect(one.state == before)
    }

    @Test("What nobody has touched loses, however old the change is")
    func untouched() throws {
        var old = TestMac(1, now: Date(timeIntervalSince1970: 1_000_000))
        old.change { $0.settings[.theme] = .text("dark"); $0.lists.removeAll { $0.id == "mine" } }
        var fresh = TestMac(2)
        let news = fresh.take(try old.file())
        #expect(news.settings == [.theme] && news.lists == [.deleted(PersonList(id: "mine", name: "Mine"))])
        #expect(old.take(try TestMac(3).file()).isNothingNew)
        // A setting that a new version of Keel brings is no change of the person.
        fresh.change { $0.settings[.candleStyle] = .text("hollow") }
        old.change { $0.settings[.candleStyle] = .text("filled") }
        old.change { $0.settings[.candleStyle] = .text("hollow") }
        fresh.take(try old.file())
        #expect(fresh.data.settings[.candleStyle] == .text("hollow"))
    }

    @Test("A clock that was set back changes nothing about what is newer")
    func clockSetBack() throws {
        var (one, two) = try two { $0.settings[.theme] = .text("dark"); $0.put(try priceAlert("a")) }
        two.now -= 86_400 * 700
        two.change { $0.settings[.theme] = .text("light"); $0.alerts = []; $0.editList("mine") { $0.symbols = ["NVDA"] } }
        two.change { $0.editList("mine") { $0.symbols = [] } }
        two.change { $0.editList("mine") { $0.symbols = ["NVDA", "AMD"] } }
        try exchange(&one, &two)
        #expect(one.data.settings[.theme] == .text("light") && one.data.alerts.isEmpty)
        #expect(one.data.list("mine")?.symbols == ["NVDA", "AMD"])
    }

    @Test("The mark of a deletion is kept for two years")
    func marks() throws {
        var (one, two) = try two {
            $0.put(try priceAlert("a"))
            $0.lists.append(PersonList(id: "r1", name: "Chips", symbols: ["TSM"]))
            $0.editList("mine") { $0.symbols = ["NVDA", "AMD"] }
            $0.lockStocks = [lockStock("MU")]
        }
        let old = try two.file()
        one.change { $0.alerts = []; $0.lockStocks = []; $0.lists.removeAll { $0.id == "r1" }; $0.editList("mine") { $0.symbols = ["AMD"] } }
        let twoYears = one.state.withoutOldMarks(at: one.now + 86_400 * 731)
        #expect(twoYears == one.state && JoinNews(from: old.state, to: twoYears).isNothingNew)
        let later = one.state.withoutOldMarks(at: one.now + 86_400 * 733)
        #expect(later != one.state && later.data == one.data)
        #expect(later.lists["r1"] == nil && later.alerts.entries.isEmpty && later.lockStocks.entries.isEmpty && later.lists["mine"]?.symbols.keys.sorted() == ["AMD"])
        // A list that was deleted once and is there again stays.
        one.change { $0.lists.append(PersonList(id: "r1", name: "Chips", symbols: ["TSM"])) }
        #expect(one.state.withoutOldMarks(at: one.now + 86_400 * 900).data == one.data)
        two.take(try one.file())
        #expect(two.data == one.data)
    }

    // MARK: - Hundreds of changes

    private static let symbols = ["NVDA", "AMD", "TSLA", "MU", "TSM", "AVGO", "INTC", "BRK B", "SPY", "QQQ"]

    private func randomChange(_ data: inout PersonData, _ numbers: inout SeededNumbers) throws {
        let symbol = Self.symbols.randomElement(using: &numbers) ?? "NVDA"
        let place = Int.random(in: 0..<max(1, data.lists.count), using: &numbers)
        switch Int.random(in: 0..<14, using: &numbers) {
        case 0: data.lists.append(PersonList(id: "r\(numbers.next())", name: "List \(Int.random(in: 0..<100, using: &numbers))", symbols: [symbol]))
        case 1: if !data.lists[place].isAutomatic, data.lists.count > 4 { data.lists.remove(at: place) }
        case 2, 3, 4: if !data.lists[place].symbols.contains(symbol) { data.lists[place].symbols.append(symbol) }
        case 5: data.lists[place].symbols.removeAll { $0 == symbol }
        case 6: data.lists[place].symbols.shuffle(using: &numbers)
        case 7: data.lists.shuffle(using: &numbers)
        case 8: data.lists[place].name = "Name \(Int.random(in: 0..<100, using: &numbers))"; data.lists[place].isHidden.toggle()
        case 9, 10:
            let id = "a\(Int.random(in: 0..<12, using: &numbers))"
            data.put(try priceAlert(id, symbol, above: Double(Int.random(in: 1..<900, using: &numbers)) / 4, isOn: Bool.random(using: &numbers)))
            data.alerts.sort { $0.id < $1.id }
        case 11: if !data.alerts.isEmpty { data.alerts.remove(at: Int.random(in: 0..<data.alerts.count, using: &numbers)) }
        case 12: if data.lockStocks.contains(where: { $0.symbol == symbol }) { data.lockStocks.removeAll { $0.symbol == symbol } } else { data.lockStocks.append(lockStock(symbol)) }
        default:
            data.settings[.sidebarWidth] = .number(Double(Int.random(in: 212...340, using: &numbers)))
            data.settings[.theme] = .text(["auto", "light", "dark"].randomElement(using: &numbers) ?? "auto")
            let account = try AccountNumber("DU000000\(Int.random(in: 0..<3, using: &numbers))")
            data.riskPerTrade.removeAll { $0.account == account }
            data.riskPerTrade.append(RiskPerTrade(account: account, amount: Double(Int.random(in: 1..<9, using: &numbers))))
            data.riskPerTrade.sort { $0.account < $1.account }
        }
    }

    @Test("A few hundred changes on two Macs with two clocks, files in any order: both come to the same", arguments: [UInt64](1...6))
    func manyChanges(seed: UInt64) throws {
        var numbers = SeededNumbers(seed: seed)
        var macs = [TestMac(numbers.next()), TestMac(numbers.next(), now: TestMac.start - 7_200)]
        var files: [MacFile] = []
        for _ in 0..<600 {
            let which = Int.random(in: 0..<2, using: &numbers)
            // Often in the same second; now and then a clock is set back.
            var data = macs[which].data
            try randomChange(&data, &numbers)
            macs[which].change(after: Double(Int.random(in: 0..<3, using: &numbers))) { $0 = data }
            if Int.random(in: 0..<90, using: &numbers) == 0 { macs[which].now -= 5_000 }
            if Int.random(in: 0..<40, using: &numbers) == 0 { files.append(try macs[which].file()) }
            if Int.random(in: 0..<120, using: &numbers) == 0, let file = files.randomElement(using: &numbers) { macs[which].take(file) }
        }
        files += [try macs[0].file(), try macs[1].file()]
        #expect(files.count > 8 && macs[0].state != macs[1].state)
        for file in files.shuffled(using: &numbers) { macs[0].take(file) }
        for file in files.shuffled(using: &numbers) { macs[1].take(file) }
        #expect(macs[0].state == macs[1].state && macs[0].data == macs[1].data)
        for file in files { #expect(macs[0].take(file).isNothingNew) }
        #expect(macs[0].state == macs[1].state)
        // One after another or together gives the same.
        let (a, b, c) = (files[0].state, files[files.count - 1].state, files[files.count / 2].state)
        #expect(a.joined(with: b) == b.joined(with: a) && a.joined(with: b).joined(with: c) == a.joined(with: b.joined(with: c)))
        // Nothing is there twice.
        for list in macs[0].data.lists { #expect(Set(list.symbols).count == list.symbols.count) }
    }

    @Test("With clocks that agree, each thing is as it was changed last, wherever that was")
    func lastChangeCounts() throws {
        var numbers = SeededNumbers(seed: 77)
        var macs = [TestMac(1), TestMac(2)]
        var lastAlerts: [String: PersonAlert?] = [:]
        var lastSymbols: [String: Bool] = [:]
        var now = TestMac.start
        for step in 0..<400 {
            now += 1
            let which = Int.random(in: 0..<2, using: &numbers)
            macs[which].now = now
            let symbol = Self.symbols[Int.random(in: 0..<Self.symbols.count, using: &numbers)]
            if Bool.random(using: &numbers) {
                let id = "a\(Int.random(in: 0..<20, using: &numbers))"
                let alert: PersonAlert? = Int.random(in: 0..<3, using: &numbers) == 0 ? nil : try priceAlert(id, above: Double(step + 1))
                guard alert != nil || macs[which].data.alert(id) != nil else { continue }
                macs[which].change(after: 0) { data in
                    data.alerts.removeAll { $0.id == id }
                    if let alert { data.alerts.append(alert) }
                }
                lastAlerts[id] = .some(alert)
            } else {
                let isIn = !(macs[which].data.list("mine")?.symbols.contains(symbol) ?? false)
                macs[which].change(after: 0) { data in
                    data.editList("mine") { if isIn { $0.symbols.append(symbol) } else { $0.symbols.removeAll { $0 == symbol } } }
                }
                lastSymbols[symbol] = isIn
            }
        }
        macs[0].take(try macs[1].file())
        #expect(Set(macs[0].data.alerts) == Set(lastAlerts.values.compactMap { $0 }))
        #expect(Set(macs[0].data.list("mine")?.symbols ?? []) == Set(lastSymbols.filter(\.value).keys))
    }
}
