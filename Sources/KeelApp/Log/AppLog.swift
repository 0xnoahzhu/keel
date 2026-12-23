import AppKit
import Darwin
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// The log of the opened app: `main.swift` opens it before anything else, and nothing is written after its end. It says when the
/// app opened, what each part of the start took, sleep, wake, the screens and the end, and every five minutes how Keel is.
@MainActor
public final class AppLog {
    static let interval = Duration.seconds(300)

    let writer: LogWriter
    var log: KeelLog { writer.log }

    private let opened = ContinuousClock.now
    private var tokens: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var pulse: Task<Void, Never>?
    private var processorAt: (time: ContinuousClock.Instant, seconds: Double)?

    public init(rootDirectory: URL) {
        writer = LogWriter(rootDirectory: rootDirectory)
        let unfinished = writer.unfinishedRuns
        log.write(.app, "opened", ["lastRunEnded": unfinished.isEmpty])
        for run in unfinished { log.write(.app, "run-without-an-end", ["of": run]) }
        writeScreens("screens")
    }

    /// A part of the start: how long it took, or why it did not come to an end.
    func part<T>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
        let start = ContinuousClock.now
        do {
            let result = try await work()
            log.write(.app, "started", ["part": name, "took": start.duration(to: .now)])
            return result
        } catch {
            log.write(.app, "not-started", ["part": name, "took": start.duration(to: .now), "error": LogFields(error: error)])
            throw error
        }
    }

    /// The windows stand; the connection comes afterwards. From now on the log follows the store and the Mac.
    func follow(_ store: KeelStore) {
        log.write(.app, "ready", ["took": opened.duration(to: .now)])
        KeelPressLog.shared.follow(store)
        writer.whenItCannotBeWritten { [weak store] trouble in
            Task { @MainActor in await store?.tellThatLogCannotBeWritten(isDiskFull: trouble.isDiskFull) }
        }
        let mac = NSWorkspace.shared.notificationCenter
        observe(mac, NSWorkspace.willSleepNotification) { $0.log.write(.app, "sleep", atOnce: true) }
        observe(mac, NSWorkspace.didWakeNotification) { $0.log.write(.app, "wake") }
        observe(mac, NSWorkspace.screensDidSleepNotification) { $0.log.write(.app, "screens-off") }
        observe(mac, NSWorkspace.screensDidWakeNotification) { $0.log.write(.app, "screens-on") }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.writeScreens("screens") }
        observe(.default, NSApplication.didBecomeActiveNotification) { $0.log.write(.app, "in-front") }
        observe(.default, NSApplication.didResignActiveNotification) { $0.log.write(.app, "behind") }
        writeLoad()
        pulse = Task { [weak self, weak store] in
            while true {
                do { try await Task.sleep(for: Self.interval) } catch { return }
                guard let self, let store else { return }
                self.writeLoad()
                store.logState(why: "every five minutes")
            }
        }
    }

    func end(why: String) {
        pulse?.cancel()
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
        writer.end(why: why)
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ write: @escaping @MainActor (AppLog) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { write(self) }
            }
        }
        tokens.append((center, token))
    }

    private func writeScreens(_ event: String) {
        log.write(.app, event, ["screens": NSScreen.screens.map {
            "\(Int($0.frame.width))x\(Int($0.frame.height)) @\(KeelFormat.decimal($0.backingScaleFactor, decimals: 0))"
        }])
    }

    /// Memory as Activity Monitor counts it, and the share of one core since the last line.
    private func writeLoad() {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let seconds = [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1_000_000 }
        let now = ContinuousClock.now
        let share = processorAt.map { before -> Double in
            let passed = before.time.duration(to: now) / .seconds(1)
            return passed > 0 ? ((seconds - before.seconds) / passed * 1_000).rounded() / 10 : 0
        }
        processorAt = (now, seconds)
        log.write(.app, "load", [
            "memoryMB": result == KERN_SUCCESS ? Int(info.phys_footprint / 1_000_000) : nil,
            "processorSeconds": (seconds * 10).rounded() / 10, "percentOfACore": share, "runs": opened.duration(to: now)
        ])
    }
}

private extension NSView {
    var asksForPIN: Bool { self is ChangePinSheet || subviews.contains { $0.asksForPIN } }
}

extension KeelPressLog {
    /// What the app knows of a press: the window, what lies in front in it, whether Keel is locked, and whether a text on a control
    /// is one of Keel's own.
    func follow(_ store: KeelStore) {
        log = store.log
        place = { [weak store] window in
            var place = Place(window: window.identifier?.rawValue ?? String(describing: type(of: window)))
            guard let store else { return place }
            // The fields for a PIN count as locked: a digit that misses them is one of a PIN all the same.
            place.isLocked = store.isLocked || window.contentView?.asksForPIN == true
            let overlays = store.overlays
            place.front = window.attachedSheet.map { String(describing: type(of: $0)) }
                ?? overlays.confirmationAlert.map { "question \(String(describing: $0.kind))" }
                ?? (overlays.contextMenu != nil ? "context menu" : nil)
                ?? overlays.openMenuId.map { "menu \($0)" }
                ?? overlays.popover.map { "popover \($0.id)" }
                ?? overlays.sheet.map { "sheet \($0.id)" }
            return place
        }
        isOwnText = { Localizer.isOwnText($0) }
        symbol = { [weak store] label in
            guard let store else { return nil }
            // `Buy 200 AMD`: the first word that is a symbol Keel knows, in capitals as it writes them.
            return label.prefix(200).split { !$0.isLetter && $0 != "." }.lazy.map(String.init)
                .first { $0.uppercased() == $0 && store.knownContract(forSymbol: $0)?.symbol == $0 }
        }
    }
}
