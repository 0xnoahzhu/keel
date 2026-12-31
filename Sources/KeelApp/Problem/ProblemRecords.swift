import AppKit
import KeelCore
import KeelDomain
import KeelStorage

/// What stands beside the lines of the log while Keel runs: the last minutes complete, the watch over the main thread, and the
/// reports of macOS after a run that did not end in order.
@MainActor
final class ProblemRecords {
    let writer: LogWriter
    let minutes: LastMinutes
    private let watch: HangWatch
    private var following: Task<Void, Never>?

    init(writer: LogWriter, minutes: LastMinutes? = nil, reports: URL = MacReports.folder) {
        self.writer = writer
        let minutes = minutes ?? LastMinutes(writer: writer)
        self.minutes = minutes
        watch = HangWatch(writer: writer, minutes: minutes, standstill: .ofThisProgram)
        watch.start()
        guard !writer.unfinishedRuns.isEmpty else { return }
        let program = ProcessInfo.processInfo.processName
        Task.detached(priority: .utility) {
            MacReports.nameNewOnes(of: program, in: reports, to: writer)
            // macOS takes a while to write a report.
            try? await Task.sleep(for: .seconds(60))
            MacReports.nameNewOnes(of: program, in: reports, to: writer)
        }
    }

    /// The simulated broker sends no messages: its events are the last minutes. `IBClient` keeps its own messages.
    func follow(_ broker: any KeelBroker) {
        let events = broker.events()
        let minutes = minutes
        following = Task.detached(priority: .utility) {
            for await event in events {
                minutes.keep(LastMinutesMessage(direction: .event, connection: 0, content: .fields("event") {
                    let (name, fields) = LogFields.naming(event)
                    return (["event": name] as LogFields).with(fields)
                }))
                switch event {
                case .orderRejected: minutes.putAside(why: "order-refused", [:])
                case .orderCancelRefused: minutes.putAside(why: "cancel-refused", [:])
                case .connectionChanged(.reconnecting): minutes.putAside(why: "connection-lost", [:])
                default: break
                }
            }
        }
    }

    func end() {
        following?.cancel()
        watch.end()
        minutes.end()
    }
}
