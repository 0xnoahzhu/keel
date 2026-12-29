import Foundation

/// What Keel has to say for some seconds: the capsule that comes out of the bell (`PLAN.md` A124, `parts/notice.js` of the mockup).
public struct Notice: Sendable, Hashable, Identifiable {
    public enum Tone: Sendable, Hashable, CaseIterable { case info, good, warning, error }

    /// The one plain button it may have.
    public enum Act: Sendable, Hashable {
        case reconnect
        /// The first address of IB Gateway is typed in Settings.
        case setUpConnection
        /// A closing order works and does not fill: its limit can be changed.
        case changePrice(orderId: String)
        /// A list in another order than the person's own takes no symbol by dragging.
        case showMyOrder(listId: String)
    }

    /// What a click on its words opens.
    public enum Goal: Sendable, Hashable { case nothing, orders, filled, connection, history, alerts, about(entryId: String?), entry(String) }

    public let id: String
    public let tone: Tone
    public let symbolName: String
    public let title: String
    /// The quieter second line; without one the title may take two lines.
    public let text: String
    /// What stands there instead where not even the first part of the text fits, and after it the head alone. Without one only its last parts
    /// are left out.
    public let shorter: String?
    /// The head with the contract written shorter, the longest first, as the rows of a narrow table write it: the last one without its expiry,
    /// and all of them with symbol, strike and right (A217).
    public let shorterTitles: [String]
    /// `LIT 101.15 LMT 112.45`: the type and the prices of an order in IBKR's abbreviations, where the words have no room.
    public let codes: String
    /// IBKR's words are never shortened: where they do not fit their end is cut.
    public let isOfIBKR: Bool
    public let act: Act?
    public let actTitle: String
    public let goal: Goal
    /// What it speaks about: a newer word with the same key takes the place of an older one.
    public let key: String?
    /// What it says of that, so that the bell and the page do not say it twice.
    public let fact: String?
    /// A state: it stays out until it is over.
    public let stays: Bool

    public init(
        id: String, tone: Tone = .info, symbolName: String, title: String, text: String = "", shorter: String? = nil, shorterTitles: [String] = [],
        codes: String = "", isOfIBKR: Bool = false, act: Act? = nil, actTitle: String = "", goal: Goal = .nothing, key: String? = nil, fact: String? = nil, stays: Bool = false
    ) {
        (self.id, self.tone, self.symbolName, self.title, self.text) = (id, tone, symbolName, title, text)
        (self.shorter, self.shorterTitles, self.codes, self.isOfIBKR) = (shorter, shorterTitles, codes, isOfIBKR)
        (self.act, self.actTitle, self.goal, self.key, self.fact, self.stays) = (act, actTitle, goal, key, fact, stays)
    }

    /// What stands there where the words do not fit, the longest first: without the last sentences or parts, so that what is left reads to its
    /// end (A191). Before a part goes the contract in the head is written shorter; its expiry goes only where the first part has no room
    /// otherwise, and then the prices stand there in IBKR's abbreviations (A217). The bell, VoiceOver and the tip have all of it.
    public var shorterWords: [(title: String, text: String)] {
        guard !isOfIBKR else { return [] }
        if text.isEmpty { return shorterTitles.map { ($0, "") } + Self.beginnings(of: title).map { ($0, "") } }
        // What only says a part of the head again is no line of its own.
        let all = Self.beginnings(of: text).filter { title.range(of: $0, options: .caseInsensitive) == nil }
        // Words that would leave a price out give way to the abbreviations, which have all of them.
        let prices = codes.matches(of: #/[0-9][0-9.,]*/#).map { String($0.output) }.filter(text.contains)
        let beginnings = all.filter { part in prices.allSatisfy(part.contains) }
        let last = (codes.isEmpty ? [] : [codes]) + all.dropFirst(beginnings.count) + (shorter.map { $0.isEmpty ? [""] : [$0, ""] } ?? [])
        guard let bare = shorterTitles.last else { return (beginnings + last).map { (title, $0) } }
        let dated = shorterTitles.dropLast()
        return dated.map { ($0, text) } + beginnings.flatMap { part in ([title] + dated).map { ($0, part) } } + [(bare, beginnings.last ?? text)]
            + last.flatMap { part in ([title] + shorterTitles).map { ($0, part) } }
    }

    /// `text` up to each place where a sentence, a clause before a colon or a part before a middle dot ends, without the whole.
    private static func beginnings(of text: String) -> [String] {
        text.matches(of: #/ \u{00B7} |[.:] |[\u{3002}\u{FF1A}]/#).map { String(text[..<$0.range.lowerBound]) }.filter { !$0.isEmpty }.reversed()
    }

    /// All of it, as VoiceOver says it and as the tip shows it.
    public var spoken: String { Self.spoken(title, text) }

    public static func spoken(_ title: String, _ text: String) -> String {
        guard !text.isEmpty else { return title }
        let isFullWidth = title.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        return title + (isFullWidth ? "\u{FF0C}" : ". ") + text
    }

    public var isGrave: Bool { tone == .warning || tone == .error }

    /// How long it stands: long enough to be read (the head of `parts/notice.js`).
    public var seconds: TimeInterval {
        switch tone {
        case .error: 12
        case .warning: 9
        case .good: act == nil ? 5.5 : 7
        case .info: act == nil ? 4.5 : 7
        }
    }

    /// So long nothing else takes its place.
    var leastSeconds: TimeInterval { isGrave ? 4 : 1.9 }
}

/// One notice at a time, and up to three that wait. It knows no clock: every call says which moment it is, in seconds that only go forward.
public struct NoticeQueue: Sendable {
    public static let mostWaiting = 3
    public static let secondsAfterPointer: TimeInterval = 1.8

    public private(set) var shown: Notice?
    public private(set) var waiting: [Notice] = []
    /// A state that lasts, such as a lost connection: out whenever nothing else is.
    public private(set) var lasting: Notice?
    private var bornAt: TimeInterval = 0
    private var leavesAt: TimeInterval = 0
    private(set) var isHeld = false

    public init() {}

    public var visible: Notice? { shown ?? lasting }

    public mutating func offer(_ notice: Notice, at moment: TimeInterval) {
        advance(to: moment)
        guard let now = shown else { return show(notice, at: moment) }
        if let key = notice.key, key == now.key {
            waiting.removeAll { $0.key == key }
            return show(notice, at: moment)
        }
        if let key = notice.key { waiting.removeAll { $0.key == key } }
        // The pointer may rest there by chance: a warning does not wait for it to leave.
        if isHeld, notice.isGrave, !now.isGrave { return show(notice, at: moment) }
        waiting.append(notice)
        // What is not read goes: a hint before a warning, the older one before the newer.
        while waiting.count > Self.mostWaiting { waiting.remove(at: waiting.firstIndex { !$0.isGrave } ?? 0) }
    }

    /// The state that lasts, or `nil` when it is over. A hint does not keep it waiting.
    public mutating func setLasting(_ notice: Notice?, at moment: TimeInterval) {
        guard lasting != notice else { return }
        let begins = lasting == nil
        lasting = notice
        guard begins, let notice else { return }
        // "Connected again" is not true any more.
        waiting.removeAll { $0.key != nil && $0.key == notice.key }
        guard let now = shown, now.tone == .info && now.act == nil || now.key != nil && now.key == notice.key else { return }
        next(at: moment)
    }

    /// The pointer is over it: it holds.
    public mutating func hold() { isHeld = shown != nil }

    /// The pointer has left it.
    public mutating func release(at moment: TimeInterval) {
        guard isHeld else { return }
        isHeld = false
        leavesAt = moment + Self.secondsAfterPointer
        bornAt = leavesAt - (shown?.leastSeconds ?? 0)
    }

    /// It was clicked, or what it speaks about is over.
    public mutating func end(_ id: String, at moment: TimeInterval) {
        waiting.removeAll { $0.id == id }
        if shown?.id == id { next(at: moment) }
    }

    public mutating func clear() { (shown, waiting, isHeld) = (nil, [], false) }

    /// When something changes by itself.
    public var nextMoment: TimeInterval? {
        guard let shown, !isHeld else { return nil }
        return waiting.isEmpty ? leavesAt : min(leavesAt, bornAt + shown.leastSeconds)
    }

    public mutating func advance(to moment: TimeInterval) {
        while let due = nextMoment, due <= moment + 0.001 { next(at: waiting.isEmpty ? due : moment) }
    }

    private mutating func next(at moment: TimeInterval) {
        isHeld = false
        if waiting.isEmpty { shown = nil } else { show(waiting.removeFirst(), at: moment) }
    }

    private mutating func show(_ notice: Notice, at moment: TimeInterval) {
        // Under the pointer the words change and the capsule stays.
        shown = notice
        bornAt = moment
        leavesAt = moment + notice.seconds
    }
}
