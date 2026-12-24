import Foundation
import KeelDomain

// Two markets on one disk (`PLAN.md` `H03`).
//
// What the person made themselves is common: lists, settings, layout, lock, imported statements. What came out of the simulated market, or
// was measured by its prices, stays in that market: `simulated/` for what is kept, `sample-day/` for what goes with every start. The folder
// of Keel itself holds what belongs to IB Gateway.

extension DiskStore {
    /// What the simulated market keeps from one start to the next. Nothing ever empties it, Reset Keel neither.
    public nonisolated var simulatedDirectory: URL {
        rootDirectory.appendingPathComponent("simulated", isDirectory: true)
    }

    /// Written last: without it the folder is of the time before the two markets, or was left in the middle of the move.
    private nonisolated var movedMarkURL: URL {
        simulatedDirectory.appendingPathComponent("moved.json", isDirectory: false)
    }

    /// Until when the alerts of `alertsFileURL` were watched.
    public nonisolated var alertsWatchedFileURL: URL {
        dataDirectory.appendingPathComponent("alerts-watched.json", isDirectory: false)
    }

    /// Whether the folder was put in order, in this run or before.
    public nonisolated var areMarketsApart: Bool {
        FileManager.default.fileExists(atPath: movedMarkURL.path(percentEncoded: false))
    }

    /// Puts a folder in which only the simulated market has worked in order, once. It has to come before anything is read.
    ///
    /// Files are renamed, never copied and deleted, so each is whole in one of the two places at any moment. A start that was broken off
    /// goes on where it stopped. When the disk refuses, nothing is lost: what is still to be moved is neither read nor written (`refusal`).
    public func keepMarketsApart() throws(StorageError) {
        try keepMarketsApart(stepsAtMost: nil)
    }

    /// The folder of a test that begins with files of the Gateway: there is nothing to move.
    public func noteMarketsAreApart() throws(StorageError) { try writeJSON(MovedMark(hasMetGateway: true), to: movedMarkURL) }

    /// `stepsAtMost` is for the tests: Keel is ended after so many steps.
    @discardableResult
    func keepMarketsApart(stepsAtMost: Int?) throws(StorageError) -> Bool {
        guard !areMarketsApart else {
            marketsTogether = nil
            return true
        }
        let token = beginWriteScope()
        defer { endWriteScope(token) }
        do {
            for (number, step) in Self.moveSteps.enumerated() {
                if let stepsAtMost, number >= stepsAtMost { return false }
                try take(step)
            }
        } catch {
            marketsTogether = error
            log.failed("keep the markets apart", error)
            throw error
        }
        marketsTogether = nil
        beginAlertsOfGateway()
        log.write(.data, "markets-apart", ["alerts": hasSimulatedAlerts])
        return true
    }

    enum MoveStep: Sendable, Hashable {
        /// From the folder of Keel into the same place below `simulated/`.
        case move(String)
        /// The stamps for another Mac say no more of the alerts that were moved.
        case book
        case contractNumbers
        case caches
        case mark
    }

    static let moveSteps: [MoveStep] = [
        .move("data/alerts.json"), .move("data/alerts-watched.json"), .move("data/notifications.json"), .move("data/ledger"),
        .book, .contractNumbers, .caches, .mark
    ]

    private func take(_ step: MoveStep) throws(StorageError) {
        switch step {
        case .move(let path): try moveToSimulated(path)
        case .book: try forgetSimulatedInChangeBook()
        case .contractNumbers: try dropContractNumbers()
        case .caches: try emptyCaches()
        case .mark: try writeJSON(MovedMark(), to: movedMarkURL)
        }
    }

    /// Why a file is neither read nor written: it is still to be moved, and holds what the simulated market made. A new one in its place
    /// would be taken for that at the next start.
    func refusal(of url: URL) -> StorageError? {
        guard let marketsTogether else { return nil }
        let name = nameInLog(url)
        let isToBeMoved = Self.moveSteps.contains { step in
            guard case .move(let path) = step else { return false }
            return name == path || name.hasPrefix(path + "/")
        }
        return isToBeMoved ? marketsTogether : nil
    }

    private func moveToSimulated(_ path: String) throws(StorageError) {
        let source = rootDirectory.appendingPathComponent(path)
        let wanted = simulatedDirectory.appendingPathComponent(path)
        // A link that leads out of the folder is moved as a link: whoever reads it says so.
        try assertInsideRoot(source.deletingLastPathComponent())
        try assertInsideRoot(wanted.deletingLastPathComponent())
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path(percentEncoded: false)) else { return }
        do {
            try fm.createDirectory(at: wanted.deletingLastPathComponent(), withIntermediateDirectories: true)
            // It refuses a name that is taken, also one that was taken this moment.
            try fm.moveItem(at: source, to: Self.freePlace(for: wanted))
        } catch {
            throw .ioFailure(path: source.path(percentEncoded: false), detail: error.localizedDescription)
        }
    }

    /// `alerts.json`, or `alerts 2.json` when that is taken.
    private static func freePlace(for wanted: URL) -> URL {
        let folder = wanted.deletingLastPathComponent(), ending = wanted.pathExtension
        let name = wanted.deletingPathExtension().lastPathComponent
        var place = wanted, number = 2
        while FileManager.default.fileExists(atPath: place.path(percentEncoded: false)) {
            place = folder.appendingPathComponent("\(name) \(number)" + (ending.isEmpty ? "" : ".\(ending)"))
            number += 1
        }
        return place
    }

    /// Only the numbers go. A file without any, a damaged one and one of a later Keel stay byte for byte; one that cannot be read is named by
    /// the start.
    private func dropContractNumbers() throws(StorageError) {
        guard let data = try? readData(at: lockSymbolsFileURL),
              var file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              file["schemaVersion"] as? Int ?? 1 == 1,
              let stocks = file["userSymbols"] as? [[String: Any]], stocks.contains(where: { $0["conId"] != nil }) else { return }
        file["userSymbols"] = stocks.map { stock in stock.filter { $0.key != "conId" } }
        let written: Data
        do {
            written = try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw .corruptedData(path: lockSymbolsFileURL.path(percentEncoded: false), detail: error.localizedDescription)
        }
        try writeDataAtomically(written + [0x0A], to: lockSymbolsFileURL)
    }

    /// IB, or the simulated market, gives all of it again.
    private func emptyCaches() throws(StorageError) {
        // Out of the folder nothing is deleted, and nothing is read there either.
        guard (try? assertInsideRoot(cachesDirectory)) != nil else { return }
        let path = cachesDirectory.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return }
        do {
            try FileManager.default.removeItem(at: cachesDirectory)
        } catch {
            throw .ioFailure(path: path, detail: error.localizedDescription)
        }
    }

    // MARK: - The First Start with a Gateway

    /// `true` once: this is the first start with IB Gateway, and the simulated market keeps alerts that it does not have.
    public func shouldTellOfSimulatedAlerts() -> Bool {
        guard areMarketsApart, let mark = try? readJSON(MovedMark.self, at: movedMarkURL), !mark.hasMetGateway else { return false }
        do {
            try writeJSON(MovedMark(hasMetGateway: true), to: movedMarkURL)
        } catch {
            log.failed("write a file", error)
        }
        return hasSimulatedAlerts
    }

    private var hasSimulatedAlerts: Bool {
        let file = simulatedDirectory.appendingPathComponent("data/alerts.json", isDirectory: false)
        guard let data = try? readData(at: file), let content = try? JSONSerialization.jsonObject(with: data) else { return false }
        let alerts = content as? [Any] ?? (content as? [String: Any])?["alerts"] as? [Any]
        return alerts?.isEmpty == false
    }
}

/// `simulated/moved.json`.
private struct MovedMark: Sendable, Codable {
    var schemaVersion = 1
    var hasMetGateway = false
}
