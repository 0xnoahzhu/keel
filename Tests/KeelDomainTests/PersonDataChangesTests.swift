import Foundation
import Testing
@testable import KeelDomain

@Suite("What the stores changed, put onto what the state holds")
struct PersonDataChangesTests {
    private func lists(_ ids: String...) -> PersonData {
        PersonData(lists: ids.map { PersonList(id: $0, name: $0) })
    }

    @Test("The change from one to the other, put onto the first, gives the other", arguments: [UInt64](1...4))
    func wholeChange(seed: UInt64) throws {
        var numbers = SeededNumbers(seed: seed)
        var data = PersonData(settings: [.theme: .text("auto")])
        for _ in 0..<300 {
            let old = data
            let id = "l\(Int.random(in: 0..<9, using: &numbers))", symbol = ["AMD", "TSM", "NVDA", "SPY"].randomElement(using: &numbers) ?? "SPY"
            let place = Int.random(in: 0...data.lists.count, using: &numbers)
            switch Int.random(in: 0..<7, using: &numbers) {
            case 0: if data.list(id) == nil { data.lists.insert(PersonList(id: id, name: id), at: place) }
            case 1: data.lists.removeAll { $0.id == id }
            case 2: data.lists.shuffle(using: &numbers)
            case 3: for index in data.lists.indices where !data.lists[index].symbols.contains(symbol) { data.lists[index].symbols.insert(symbol, at: 0) }
            case 4: for index in data.lists.indices { data.lists[index].symbols.shuffle(using: &numbers) }
            case 5: data.settings[.theme] = .text(symbol)
            default: data.riskPerTrade = [RiskPerTrade(account: AccountNumber(written: "DU0000000"), amount: Double(place + 1))]
            }
            #expect(old.changed(as: old, data) == data)
        }
    }

    @Test("What the stores never held stays, in its place")
    func unknownStays() {
        let state = lists("a", "x", "b", "c")
        #expect(state.changed(as: lists("a", "b", "c"), lists("a", "c")) == lists("a", "x", "c"))
        #expect(state.changed(as: lists("a", "b", "c"), lists("c", "b", "a")) == lists("c", "x", "b", "a"))
        #expect(state.changed(as: lists("a", "b", "c"), lists("a", "b", "n", "c")) == lists("a", "x", "b", "n", "c"))
        // Another order in the state, and no new one from the person.
        #expect(lists("c", "a", "b").changed(as: lists("a", "b", "c"), lists("a", "b", "c", "d")) == lists("c", "d", "a", "b"))
    }

    @Test("A choice that this Keel cannot hold is no change of the person")
    func foreignChoice() {
        let mac = MacNumber(1), now = Date(timeIntervalSince1970: 1_782_000_000)
        let first = PersonState(untouched: PersonData(settings: [.theme: .text("auto"), .candleStyle: .text("hollow")]))
        let sepia = first.changed(to: PersonData(settings: [.theme: .text("sepia")]), at: now, on: mac)
        let here = PersonData(settings: [.theme: .text("auto"), .candleStyle: .text("hollow")])
        var next = here
        next.settings[.candleStyle] = .text("solid")
        let after = sepia.changed(from: here, to: next, at: now + 1, on: mac)
        #expect(after.data.settings == [.theme: .text("sepia"), .candleStyle: .text("solid")])
        #expect(after.settings[.theme] == sepia.settings[.theme])
        #expect(sepia.changed(from: here, to: here, at: now + 1, on: mac) == sepia)
    }

    @Test("After Reset Keel the settings lose against every choice, and the lists do not")
    func reset() {
        let mac = MacNumber(1), now = Date(timeIntervalSince1970: 1_782_000_000)
        let own = PersonState(untouched: PersonData()).changed(
            to: PersonData(
                lists: [PersonList(id: "a", name: "A")], settings: [.theme: .text("dark")],
                riskPerTrade: [RiskPerTrade(account: AccountNumber(written: "DU0000000"), amount: 5)]
            ), at: now, on: mac
        )
        let again = own.withUntouchedSettings([.theme: .text("auto")])
        #expect(again.data.lists == own.data.lists && again.data.riskPerTrade.isEmpty && again.data.settings == [.theme: .text("auto")])
        #expect(again.settings[.theme]?.stamp == nil)
        #expect(again.joined(with: own) == own)
    }
}
