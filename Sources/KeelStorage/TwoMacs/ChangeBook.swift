import Foundation
import KeelDomain

/// The parts of what the person makes, each with a file of its own.
public enum PersonPart: String, Sendable, CaseIterable {
    case lists, alerts, lockStocks, settings, layout
}

/// When each thing of the person was changed last, and on which Mac: `data/changes.json` (`PLAN.md` `A50`, point 1).
///
/// `here` is what the stores of this Mac held when they were written last. What differs from it at the next writing was changed by the
/// person, and gets its stamp then: one place for all of a store, whichever button or key it came from. What the stores cannot hold (an
/// alert on a position that is not here, a choice of a later Keel) is only in `state`, and is no change.
struct ChangeBook: Sendable, Equatable {
    var mac: MacNumber
    var state: PersonState
    var here: PersonData
    /// The imported statements by their keys: `false` for one that was removed.
    var statements: [String: Stamped<Bool>] = [:]
}

private struct ChangeBookFile: Sendable, Codable {
    static let version = 1
    var schemaVersion = ChangeBookFile.version
    var mac: MacNumber
    var state: PersonState
    /// Without stamps; written in the form that `PersonState` has.
    var here: PersonState
    var statements: [String: Stamped<Bool>]
}

/// Why something of the person could not be taken over or given out: the name of the file.
public struct PersonFileProblem: Error, Sendable, Hashable {
    public let fileName: String
}

/// The files of the person as they were, to put them back byte by byte.
public struct PersonFiles: Sendable {
    var bytes: [PersonPart: Data] = [:]
    public init() {}
}

extension PersonData {
    /// This data with one part of another.
    public func taking(_ part: PersonPart, of other: PersonData) -> PersonData {
        var result = self
        switch part {
        case .lists: result.lists = other.lists
        case .alerts: result.alerts = other.alerts
        case .lockStocks: result.lockStocks = other.lockStocks
        case .settings: result.riskPerTrade = other.riskPerTrade
        case .layout: break
        }
        result.settings.merge(other.settings.filter { $0.key.part == part }) { $1 }
        return result
    }
}

extension PersonSetting {
    var part: PersonPart {
        switch self {
        case .listColumns, .listColumnWidths: .lists
        case .sidebarWidth, .tradeDetailHeight, .portfolioView, .tradeView, .chartMode, .pinnedIntervals, .showsExtendedHours, .showsVolume, .movingAverages,
             .chartsInterval, .chartsRange, .chartsIntervalBySymbol, .chartsRangeBySymbol, .chartsSyncIntervals, .chartsSyncCrosshair, .chartsArrangement,
             .quickLookHintClosed, .chartInterval, .chartRange, .orderChartInterval, .orderChartRange, .chainColumns: .layout
        default: .settings
        }
    }
}

extension DiskStore {
    private nonisolated var changeBookURL: URL {
        dataDirectory.appendingPathComponent("changes.json", isDirectory: false)
    }

    private nonisolated func fileURL(of part: PersonPart) -> URL {
        switch part {
        case .lists: watchlistsFileURL
        case .alerts: alertsFileURL
        case .lockStocks: lockSymbolsFileURL
        case .settings: settingsFileURL
        case .layout: layoutFileURL
        }
    }

    /// Called at every start, when all stores are loaded. `first` is what Keel brings along, `held` what the stores hold now.
    ///
    /// What was changed since the book was written last (Keel was ended between two files, or it is of a time before the book) gets its
    /// stamp now. A file that is missing, damaged or cannot be read tells nothing: what is not in it was not deleted by the person.
    public func beginChangeBook(first: PersonData, held: PersonData, clock: any KeelClock) {
        firstPersonSettings = first.settings
        bookClock = clock
        changeBook = nil
        var numbers = SystemRandomNumberGenerator()
        let fresh = ChangeBookFile(
            mac: .random(using: &numbers), state: PersonState(untouched: first), here: PersonState(untouched: first), statements: [:]
        )
        let isThere = FileManager.default.fileExists(atPath: changeBookURL.path(percentEncoded: false))
        let read = try? readKept(ChangeBookFile.self, at: changeBookURL, defaults: fresh, newestVersion: ChangeBookFile.version)
        guard !isLeftAlone(changeBookURL), !isThere || read != nil else { return }
        let file = read ?? fresh
        var book = ChangeBook(mac: file.mac, state: file.state, here: file.here.data, statements: file.statements)
        for part in PersonPart.allCases {
            let next = book.here.taking(part, of: held)
            let url = fileURL(of: part)
            if isWhole(url) {
                // Of the time before the book only the last writing of the file is known.
                let written = isThere ? nil : (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
                book.state = book.state.changed(from: book.here, to: next, at: min(written ?? clock.now, clock.now), on: book.mac)
            }
            book.here = next
        }
        book.state = book.state.withoutOldMarks(at: clock.now)
        changeBook = book
        saveChangeBook()
    }

    private func isWhole(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        return !filesReadInPart.contains(path) && !isLeftAlone(url) && FileManager.default.fileExists(atPath: path)
    }

    /// Each store calls it after it has written its file; `data` holds that part.
    func note(_ part: PersonPart, _ data: PersonData) {
        if heldBook != nil { notedMeanwhile[part] = data }
        guard var book = changeBook, let now = bookClock?.now, !isLeftAlone(fileURL(of: part)) else { return }
        let next = book.here.taking(part, of: data)
        guard next != book.here || isChangeBookUnsaved else { return }
        book.state = book.state.changed(from: book.here, to: next, at: now, on: book.mac)
        book.here = next
        changeBook = book
        saveChangeBook()
    }

    public func noteLayout(_ settings: [PersonSetting: SettingValue]) {
        note(.layout, PersonData(settings: settings))
    }

    /// `keys` are in the history. One that is missing says nothing: only `noteRemoved` marks it.
    public func noteStatements(_ keys: [String]) {
        noteStatements(keys, isThere: true)
    }

    public func noteRemovedStatements(_ keys: [String]) {
        noteStatements(keys, isThere: false)
    }

    private func noteStatements(_ keys: [String], isThere: Bool) {
        guard var book = changeBook, let now = bookClock?.now else { return }
        for key in keys where book.statements[key]?.value != isThere {
            book.statements[key] = Stamped(isThere, .next(after: book.statements[key]?.stamp, at: now, on: book.mac))
        }
        guard book != changeBook else { return }
        changeBook = book
        saveChangeBook()
    }

    /// The first settings are back, and nobody has chosen them; the statements are gone, and nobody has removed them.
    func beginSettingsAgainInChangeBook() {
        guard var book = changeBook else { return }
        book.state = book.state.withUntouchedSettings(firstPersonSettings)
        book.here.settings = firstPersonSettings
        book.here.riskPerTrade = []
        book.statements = [:]
        changeBook = book
        saveChangeBook()
    }

    /// The book of the time before the two markets (`MarketFolders.swift`): its alerts are those of the simulated market, and so are the
    /// numbers of its stocks. A book that cannot be read is dealt with at the start.
    func forgetSimulatedInChangeBook() throws(StorageError) {
        guard let read = try? readJSON(ChangeBookFile.self, at: changeBookURL), read.schemaVersion <= ChangeBookFile.version else { return }
        var file = read
        file.state = read.state.withoutAlerts().withoutContractNumbers()
        file.here = read.here.withoutAlerts().withoutContractNumbers()
        guard file.state != read.state || file.here != read.here else { return }
        try writeJSON(file, to: changeBookURL)
    }

    /// A book that cannot be written now is written with the next change; until then it is complete in memory.
    private func saveChangeBook() {
        guard let book = changeBook else { return }
        isChangeBookUnsaved = (try? writeChangeBook(book)) == nil
    }

    private func writeChangeBook(_ book: ChangeBook) throws(StorageError) {
        try writeJSON(
            ChangeBookFile(mac: book.mac, state: book.state, here: PersonState(untouched: book.here), statements: book.statements),
            to: changeBookURL
        )
    }

    // MARK: - The file for another Mac

    /// What the person has made, with its stamps. It throws while something cannot be read, so that nothing is missing without a word.
    public func personState() throws(PersonFileProblem) -> (mac: MacNumber, state: PersonState, statements: [String: Stamped<Bool>]) {
        for part in PersonPart.allCases where isLeftAlone(fileURL(of: part)) {
            throw PersonFileProblem(fileName: fileURL(of: part).lastPathComponent)
        }
        // Alerts of both markets would stand in one file, and the next start would take the real ones for simulated ones.
        if marketsTogether != nil { throw PersonFileProblem(fileName: alertsFileURL.lastPathComponent) }
        guard let book = changeBook else { throw PersonFileProblem(fileName: changeBookURL.lastPathComponent) }
        return (book.mac, book.state, book.statements)
    }

    /// What the stores of this Mac hold, as they were written last.
    public var personDataHere: PersonData { (changeBook ?? heldBook)?.here ?? PersonData() }

    /// The alerts that only a position lets this Mac watch, also those whose position is not here.
    public var alertsOnPositions: [PersonAlert] { changeBook?.state.alertsOnPositions ?? [] }

    /// The files as they are, before an import or an undo changes them.
    public func personFiles() throws(PersonFileProblem) -> PersonFiles {
        _ = try personState()
        var files = PersonFiles()
        for part in PersonPart.allCases {
            do {
                files.bytes[part] = try readData(at: fileURL(of: part))
            } catch {
                throw PersonFileProblem(fileName: fileURL(of: part).lastPathComponent)
            }
        }
        return files
    }

    /// Whether the file of a part is still as in `files`.
    public func isSame(_ part: PersonPart, as files: PersonFiles) -> Bool {
        (try? readData(at: fileURL(of: part))) == .some(files.bytes[part])
    }

    /// Puts the file of a part back as it was. One that was not there goes.
    public func putBack(_ part: PersonPart, from files: PersonFiles) throws(PersonFileProblem) {
        do {
            if let bytes = files.bytes[part] {
                try writeDataAtomically(bytes, to: fileURL(of: part))
            } else {
                try removeFileIfExists(at: fileURL(of: part))
            }
        } catch {
            throw PersonFileProblem(fileName: fileURL(of: part).lastPathComponent)
        }
    }

    /// From here on the stores write without a stamp of their own: what they write comes from another Mac, or is put back. At the end
    /// stands `state`, and the stores hold what they could take of it. What the person changes meanwhile gets its stamp at the end.
    public func beginTakingOver() {
        heldBook = changeBook
        changeBook = nil
        notedMeanwhile = [:]
    }

    /// `state` as it was, or as it is joined. Everything that was written meanwhile belongs to it.
    public func endTakingOver(_ state: PersonState, here: PersonData, statements: [String: Stamped<Bool>]) throws(PersonFileProblem) {
        guard let held = heldBook else { return }
        heldBook = nil
        let book = ChangeBook(mac: held.mac, state: state, here: here, statements: statements)
        changeBook = book
        isChangeBookUnsaved = true
        do {
            try writeChangeBook(book)
            isChangeBookUnsaved = false
        } catch {
            throw PersonFileProblem(fileName: changeBookURL.lastPathComponent)
        }
        noteWhatCameMeanwhile()
    }

    private func noteWhatCameMeanwhile() {
        let noted = notedMeanwhile
        notedMeanwhile = [:]
        for part in PersonPart.allCases { noted[part].map { note(part, $0) } }
    }

    /// The import has failed, and the stores hold what they held before it.
    public func stopTakingOver(_ state: PersonState, here: PersonData, statements: [String: Stamped<Bool>]) {
        guard let mac = (heldBook ?? changeBook)?.mac else { return }
        heldBook = nil
        notedMeanwhile = [:]
        changeBook = ChangeBook(mac: mac, state: state, here: here, statements: statements)
        saveChangeBook()
    }

    // MARK: - The alerts of all accounts

    /// Every alert in the file with its account, but those of before `A49` that nobody has claimed yet.
    public func alertsOfEveryone() throws(StorageError) -> [(account: AccountNumber?, rule: AlertRule)] {
        (try readAlertsFile() ?? []).filter { !$0.rule.belongsToAccount || $0.account != nil }.map { ($0.account, $0.rule) }
    }

    /// Writes the alerts of all accounts. Those that nobody has claimed stay.
    public func saveAlertsOfEveryone(_ alerts: [(account: AccountNumber?, rule: AlertRule)]) throws(StorageError) {
        let unclaimed = (try readAlertsFile() ?? []).filter { $0.rule.belongsToAccount && $0.account == nil }
        try writeAlerts(alerts.map { KeptAlert(account: $0.account, rule: $0.rule) } + unclaimed)
    }

    /// Before `A50` an alert that was set in the chart had a number that another Mac gives too.
    public func giveAlertsRandomIds() throws(StorageError) {
        guard let kept = try readAlertsFile(), kept.contains(where: { $0.rule.id.hasPrefix("t16-al-") }) else { return }
        try writeAlerts(kept.map { alert in
            alert.rule.id.hasPrefix("t16-al-") ? KeptAlert(account: alert.account, rule: alert.rule.withId(UUID().uuidString)) : alert
        })
    }
}
