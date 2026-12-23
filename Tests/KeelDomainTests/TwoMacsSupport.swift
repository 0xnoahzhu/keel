import Foundation
@testable import KeelDomain

/// The same numbers in every run.
struct SeededNumbers: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var number = state
        number = (number ^ (number >> 30)) &* 0xBF58_476D_1CE4_E5B9
        number = (number ^ (number >> 27)) &* 0x94D0_49BB_1331_11EB
        return number ^ (number >> 31)
    }
}

/// A Mac with its number, its clock and what it holds.
struct TestMac {
    let number: MacNumber
    var now: Date
    var state: PersonState

    init(_ number: UInt64, now: Date = TestMac.start, untouched: PersonData = TestMac.firstStart) {
        self.number = MacNumber(number)
        self.now = now
        state = PersonState(untouched: untouched)
    }

    static let start = Date(timeIntervalSince1970: 1_782_000_000)

    /// What Keel brings along: the same on every Mac.
    static let firstStart = PersonData(
        lists: [
            PersonList(id: "all", name: "All", isAutomatic: true),
            PersonList(id: "mine", name: "Mine"),
            PersonList(id: "alerts", name: "With alerts", isAutomatic: true)
        ],
        settings: [.theme: .text("auto"), .showsMarketStrip: .flag(true), .marketStripSymbols: .texts(["SPX", "NDX"]), .sidebarWidth: .number(264)]
    )

    var data: PersonData { state.data }

    mutating func change(after seconds: TimeInterval = 1, _ edit: (inout PersonData) throws -> Void) rethrows {
        now += seconds
        var data = state.data
        try edit(&data)
        state = state.changed(to: data, at: now, on: number)
    }

    /// The file of this Mac, written and read.
    func file(history: StampedTable<RecordedStatement> = StampedTable()) throws -> MacFile {
        try MacFile.read(
            MacFile(keelVersion: "1.0", macName: "Mac \(number.value)", mac: number, savedAt: now, state: state, history: history).encoded()
        )
    }

    /// What the import brings, which is taken in.
    @discardableResult
    mutating func take(_ file: MacFile) -> JoinNews {
        let news = JoinNews(from: file.state, to: state)
        state = news.joined
        return news
    }
}

extension PersonData {
    func list(_ id: String) -> PersonList? { lists.first { $0.id == id } }
    func alert(_ id: String) -> PersonAlert? { alerts.first { $0.id == id } }

    mutating func editList(_ id: String, _ edit: (inout PersonList) -> Void) {
        guard let place = lists.firstIndex(where: { $0.id == id }) else { return }
        edit(&lists[place])
    }

    mutating func put(_ alert: PersonAlert) {
        alerts.removeAll { $0.id == alert.id }
        alerts.append(alert)
    }
}

func priceAlert(_ id: String, _ symbol: String = "AMD", above level: Double = 150, note: String = "", isOn: Bool = true) throws -> PersonAlert {
    PersonAlert(
        try AlertRule(id: id, subject: .stock(symbol), condition: .priceAbove(level), note: note, isEnabled: isOn, createdAt: TestMac.start),
        account: nil
    )
}

func lockStock(_ symbol: String) -> LockStock {
    LockStock(symbol: symbol, name: symbol + " Corp", primaryExchange: "NASDAQ")
}
