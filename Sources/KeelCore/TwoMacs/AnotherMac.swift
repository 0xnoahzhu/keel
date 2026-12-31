import Foundation
import KeelDomain
import KeelStorage

/// Why an export or an import did nothing.
public enum AnotherMacProblem: Error, Sendable, Hashable {
    case refused(MacFileError)
    /// The disk does not give the chosen file.
    case unreadable
    /// A file of Keel on this Mac cannot be read or written; its name.
    case ownFile(String)
    /// The history of trades did not take, or not give, the statements.
    case history
    /// The file for the other Mac could not be written.
    case notWritten
}

/// The one file that takes along what the person has made in Keel to another Mac, in both directions (`PLAN.md` A50,
/// `FEATURE-SPEC.md` 9.9). Keel reads a file only when the person opens it, and says what is new in it before it takes it in.
@MainActor
public final class AnotherMac {
    public static let exportSheetId = "mac.export"
    public static let importSheetId = "mac.import"
    public static let fileExtension = "keel"

    /// A file that was read, and what it brings.
    public struct Incoming: Sendable {
        public let file: MacFile
        public let news: JoinNews
        let isFromThisMac: Bool
    }

    /// What the export window says is in the file.
    public struct Contents: Sendable, Hashable {
        public let lists: Int
        public let alerts: Int
        public let trades: Int
    }

    /// The line above the page.
    public struct Done: Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            case saved(file: String, folder: String)
            case shared
            case imported(mac: String, JoinNews)
            case problem(AnotherMacProblem, isUndo: Bool)
        }

        public let kind: Kind
        let madeAt: Date
    }

    public private(set) var incoming: Incoming?
    /// Why the chosen file is refused, or why the export has failed; the window on show says it.
    public private(set) var problem: AnotherMacProblem?
    public private(set) var contents: Contents?
    public private(set) var done: Done?
    public private(set) var isWorking = false
    /// A file that was opened while Keel was locked, was starting, or had a question or a sheet open.
    public private(set) var waitingFile: URL?

    /// What this Mac is called, for the title of the import window on the other one.
    public var macName: @Sendable () -> String = { "Mac" }
    public var keelVersion = "1.0"
    /// The panel of macOS that asks for a file. The app puts it here, a test its own.
    public var askForFile: (@MainActor () async -> URL?)?
    var readFile: @Sendable (URL) -> Data? = { try? Data(contentsOf: $0, options: .mappedIfSafe) }

    private weak var store: KeelStore?
    private var observer: UUID?
    private var isBringingAlerts = false

    init() {}

    func connect(to store: KeelStore) {
        self.store = store
    }

    // MARK: - Export

    public func openExport() {
        guard let store, isFree(in: store) else { return }
        problem = nil
        contents = nil
        comeForward(in: store)
        store.openSheet(Self.exportSheetId)
        Task { await countContents() }
    }

    func countContents() async {
        guard let store else { return }
        do {
            let file = try await makeFile()
            let data = file.state.data
            var trades = 0
            for account in try await store.tradeHistory.database.accounts() {
                trades += try await store.tradeHistory.database.effectiveTradeCount(account: account)
            }
            contents = Contents(lists: data.lists.count { !$0.isAutomatic }, alerts: data.alerts.count, trades: trades)
        } catch {
            problem = error as? AnotherMacProblem ?? .history
        }
        store.notifyT16StateChanged()
    }

    /// `Keel, Dec 4, 2026.keel`.
    public var fileName: String {
        guard let store else { return "Keel.keel" }
        return AnotherMacWords(store: store).fileName(at: store.diskStore.clock.now)
    }

    func makeFile() async throws(AnotherMacProblem) -> MacFile {
        guard let store else { throw .notWritten }
        await store.saveWorkspaceLayout()
        await store.tradeHistory.finishPendingWrites()
        let person: (mac: MacNumber, state: PersonState, statements: [String: Stamped<Bool>])
        do {
            person = try await store.diskStore.personState()
        } catch {
            throw .ownFile(error.fileName)
        }
        let recorded: [RecordedStatement]
        let keptFills: [KeptFill]
        do {
            recorded = try await store.tradeHistory.database.recordedStatements()
            keptFills = try await store.tradeHistory.database.allKeptFills()
        } catch {
            throw .history
        }
        var entries: [String: Stamped<RecordedStatement?>] = [:]
        for (key, mark) in person.statements where !mark.value { entries[key] = Stamped(nil, mark.stamp) }
        for statement in recorded { entries[statement.key] = Stamped(statement, person.statements[statement.key]?.stamp) }
        return MacFile(
            keelVersion: keelVersion, macName: macName(), mac: person.mac, savedAt: store.diskStore.clock.now, state: person.state,
            history: StampedTable(entries: entries), fills: keptFills
        )
    }

    /// Writes the file to the place that the person chose.
    @discardableResult
    public func save(to place: URL) async -> Bool {
        guard let store, await write(to: place) else { return false }
        finish(.saved(file: place.lastPathComponent, folder: FileManager.default.displayName(atPath: place.deletingLastPathComponent().path(percentEncoded: false))))
        store.closeSheet(Self.exportSheetId)
        return true
    }

    /// Writes the file into a folder of Keel's own, for the Share menu of macOS. The one of the last time goes: it holds account numbers.
    public func fileToShare() async -> URL? {
        guard let store else { return nil }
        if let pending = pendingShareRemoval {
            pendingShareRemoval = nil
            await pending.value
        }
        await store.diskStore.removeItemIfPresent(at: sharedFolder(of: store))
        let place = sharedFolder(of: store).appendingPathComponent(fileName, isDirectory: false)
        return await write(to: place) ? place : nil
    }

    /// The Share menu has given the file away.
    public func wasShared() {
        finish(.shared)
        store?.closeSheet(Self.exportSheetId)
    }

    private var pendingShareRemoval: Task<Void, Never>?

    public func removeSharedFile() {
        guard let store else { return }
        let diskStore = store.diskStore
        let folder = sharedFolder(of: store)
        if let previous = pendingShareRemoval {
            pendingShareRemoval = Task {
                await previous.value
                await diskStore.scheduleRemoveItemIfPresent(at: folder).value
            }
        } else {
            pendingShareRemoval = diskStore.scheduleRemoveItemIfPresent(at: folder)
        }
    }

    private func sharedFolder(of store: KeelStore) -> URL {
        store.diskStore.cachesDirectory.appendingPathComponent("share", isDirectory: true)
    }

    private func write(to place: URL) async -> Bool {
        guard let store, !isWorking else { return false }
        isWorking = true
        problem = nil
        store.notifyT16StateChanged()
        defer {
            isWorking = false
            store.notifyT16StateChanged()
        }
        do throws(AnotherMacProblem) {
            let file = try await makeFile()
            let isWritten = await store.diskStore.withTrackedWrite { @Sendable [diskStore = store.diskStore] in
                guard let data = try? file.encoded() else { return false }
                return await diskStore.writeProtectedData(data, to: place)
            }
            if !isWritten { problem = .notWritten }
        } catch {
            problem = error
        }
        return problem == nil
    }

    // MARK: - Import

    /// `Import from Another Mac…` in the File menu and in Settings.
    public func chooseFile() {
        guard let store, isFree(in: store), let askForFile else { return }
        comeForward(in: store)
        Task { [weak self] in
            if let file = await askForFile() { self?.open(file) }
        }
    }

    /// A file that the person chose, opened in the Finder or dropped on Keel's icon.
    public func open(_ file: URL) {
        waitingFile = file
        guard let store else { return }
        observer = observer ?? store.addObserver { [weak self] in self?.takeWaitingFile() }
        takeWaitingFile()
    }

    /// Nothing is in front that an answer is waited for in, and nothing covers Keel.
    private func isFree(in store: KeelStore) -> Bool {
        store.isStarted && !store.isLocked && !store.isOrderReviewOpen && store.activeOrderDraft == nil && store.overlays.sheet == nil
            && store.overlays.confirmationAlert == nil && !isWorking
    }

    /// The question stands in the main window, and Settings would cover it.
    private func comeForward(in store: KeelStore) {
        store.closeAuxiliaryWindow("settings")
        store.bringMainWindowForward?()
    }

    private func takeWaitingFile() {
        guard let file = waitingFile, let store, isFree(in: store) else { return }
        waitingFile = nil
        if let observer { store.removeObserver(observer) }
        observer = nil
        incoming = nil
        problem = nil
        isWorking = true
        comeForward(in: store)
        store.openSheet(Self.importSheetId)
        Task {
            await read(file)
            isWorking = false
            store.notifyT16StateChanged()
        }
    }

    private func read(_ place: URL) async {
        guard let store else { return }
        let read = await Task.detached(priority: .userInitiated) { [readFile] () -> Result<MacFile, AnotherMacProblem> in
            guard let data = readFile(place) else { return .failure(.unreadable) }
            do throws(MacFileError) {
                return .success(try MacFile.read(data))
            } catch {
                return .failure(.refused(error))
            }
        }.value
        do throws(AnotherMacProblem) {
            let file = try read.get()
            let own = try await makeFile()
            let history = Self.joined(own, with: file)
            let trades: [TradeNews]
            do {
                trades = try await store.tradeHistory.database.takeIn(
                    history.incoming, fills: history.fills, removing: history.removed, isTrial: true
                ).news
            } catch {
                throw AnotherMacProblem.history
            }
            incoming = Incoming(file: file, news: JoinNews(from: file.state, to: own.state, trades: trades), isFromThisMac: file.mac == own.mac)
        } catch {
            problem = error
        }
    }

    /// Of the statements and kept fills of both: which come in, and which statements go.
    private nonisolated static func joined(_ own: MacFile, with file: MacFile) -> StatementsToTake {
        func marks(_ table: StampedTable<RecordedStatement>) -> [String: Stamped<Bool>] {
            table.entries.mapValues { Stamped($0.value != nil, $0.stamp) }
        }
        let joined = marks(own.history).merging(marks(file.history)) { $0.joined(with: $1) }
        return StatementsToTake(
            marks: joined, incoming: file.history.things.filter { joined[$0.key]?.value == true },
            removed: Set(joined.filter { !$0.value.value }.keys),
            fills: file.fills
        )
    }

    public func cancelImport() {
        guard !isWorking else { return }
        incoming = nil
        problem = nil
        store?.closeSheet(Self.importSheetId)
    }

    /// Takes in what the window shows. With anything that fails everything is as before, and the window says why.
    @discardableResult
    public func confirmImport() async -> Bool {
        guard let store, let incoming, !isWorking else { return false }
        isWorking = true
        store.changesOnTheWay.begin(); defer { store.changesOnTheWay.end() }
        store.notifyT16StateChanged()
        let file = incoming.file
        let take = { @Sendable @MainActor [weak self, weak store] () async throws(AnotherMacProblem) -> ImportReceipt in
            guard let self, let store else { throw .notWritten }
            let own = try await self.makeFile()
            return try await store.takeOver(file.state, Self.joined(own, with: file))
        }
        let receipts: ReceiptBox
        do throws(AnotherMacProblem) {
            receipts = ReceiptBox(try await take())
        } catch {
            isWorking = false
            problem = error
            store.notifyT16StateChanged()
            return false
        }
        await store.undoStack.record(
            label: "Import from Another Mac",
            undo: { [weak store] in try await store?.takeBack(receipts) },
            redo: { [weak store] in
                do throws(AnotherMacProblem) {
                    await receipts.keep(try await take())
                } catch {
                    await store?.anotherMac.undoFailed(error)
                    throw error
                }
            }
        )
        await store.refreshUndoSnapshot()
        done = Done(kind: .imported(mac: file.macName, incoming.news), madeAt: store.clock.now)
        self.incoming = nil
        isWorking = false
        store.closeSheet(Self.importSheetId)
        store.notifyT16StateChanged()
        return true
    }

    /// Until a file is read, written or taken in: for pictures and tests.
    public func settled() async {
        while isWorking || (store?.overlays.sheet?.id == Self.exportSheetId && contents == nil && problem == nil) {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - The line above the page

    private func finish(_ kind: Done.Kind) {
        guard let store else { return }
        done = Done(kind: kind, madeAt: store.clock.now)
        store.notifyT16StateChanged()
    }

    func undone() {
        done = nil
    }

    func undoFailed(_ problem: AnotherMacProblem) {
        finish(.problem(problem, isUndo: true))
    }

    public func dismissDone() {
        guard done != nil else { return }
        done = nil
        store?.notifyT16StateChanged()
    }

    /// An outage that came after it is more important, and so is what was missed in it.
    var banner: ConnectionBannerState? {
        guard let store, let done else { return nil }
        if !store.connectionState.isConnected || store.lastOutageRecovery != nil, let lost = store.lastDisconnectedAt, lost > done.madeAt {
            return nil
        }
        let words = AnotherMacWords(store: store).line(done)
        var isProblem = false
        if case .problem = done.kind { isProblem = true }
        return .anotherMac(
            title: words.title, body: words.text, isProblem: isProblem,
            dismissButtonTitle: store.phraseBook.dismiss
        )
    }

    // MARK: - Alerts that wait for their position

    /// An alert on a position of this account came along, and the position is here only now.
    func positionsCame() {
        guard let store, !isBringingAlerts, !isWorking else { return }
        isBringingAlerts = true
        Task { [weak store] in
            await store?.bringWaitingAlerts()
            isBringingAlerts = false
        }
    }
}

/// How the statements and kept fills stand after joining, which come in, and which statements go.
struct StatementsToTake: Sendable {
    let marks: [String: Stamped<Bool>]
    let incoming: [RecordedStatement]
    let removed: Set<String>
    let fills: [KeptFill]
}

/// What an import changed, to take it back.
struct ImportReceipt: Sendable {
    let stateBefore: PersonState
    let stateAfter: PersonState
    let marksBefore: [String: Stamped<Bool>]
    let marksAfter: [String: Stamped<Bool>]
    /// What the stores held, before and after.
    let hereBefore: PersonData
    let hereAfter: PersonData
    let filesBefore: PersonFiles
    let filesAfter: PersonFiles
    let statements: StatementsBefore
}

/// The import that the step of the undo list means: a repeated one is a new one.
@MainActor
final class ReceiptBox: Sendable {
    private(set) var receipt: ImportReceipt
    init(_ receipt: ImportReceipt) { self.receipt = receipt }
    func keep(_ receipt: ImportReceipt) { self.receipt = receipt }
}
