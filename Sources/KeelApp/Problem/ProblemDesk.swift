import AppKit
import ImageIO
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI
import UniformTypeIdentifiers

/// Help › Note a Problem…: takes the pictures before the sheet opens, writes the sentence into the log, puts the last minutes aside,
/// and makes the file for somebody else. Nothing is sent.
@MainActor
final class ProblemDesk {
    static let sheetId = "problem"

    /// Without a log there is nothing to note into; the sheet says so.
    var records: ProblemRecords?
    var downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    var reports = MacReports.folder
    var clock: any KeelClock = SystemClock()
    /// The windows that stand on the screen, the main window first.
    var windows: () -> [NSWindow] = {
        NSApplication.shared.windows.filter { $0.isVisible && $0.contentView != nil }
    }

    var text = ""
    var hasPictures = true
    private(set) var pictures: [CGImage] = []
    /// What was noted while the sheet stayed open because the file could not be made: trying again must not note it twice.
    private var noted: (text: String, hasPictures: Bool)?
    /// Weak: the store holds the desk by `willNoteProblem`.
    private weak var store: KeelStore?

    init(store: KeelStore) { self.store = store }

    /// The command was chosen, and nothing on the screen has changed yet.
    func begin() {
        forget()
        pictures = windows().compactMap(picture)
    }

    /// Cancel, or done.
    func forget() {
        text = ""
        hasPictures = true
        pictures = []
        noted = nil
    }

    private func picture(of window: NSWindow) -> CGImage? {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        // The number of the account is in the head of the window, and those of the others in the list below it; a picture that is handed
        // on must not have them, and not their last four digits either.
        let numbers = (store?.accountChoices ?? []).map(\.number)
        // The address of the Gateway is nobody else's business either.
        let host = [store?.gatewayChoice.host ?? ""].filter { !$0.isEmpty }
        KeelTypography.hiddenTexts = (numbers.map(\.text) + numbers.map(\.masked) + host).sorted { ($0.count, $0) > ($1.count, $1) }
        defer { KeelTypography.hiddenTexts = [] }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        KeelTextField.coverPrivate(in: view, on: bitmap)
        return bitmap.cgImage
    }

    /// The line, the state, the last minutes and the pictures.
    func note() async -> Bool {
        guard let records else { return false }
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let noted, noted == (sentence, hasPictures) { return true }
        let log = records.writer.log
        log.write(.mark, "problem", ["sentence": sentence, "pictures": hasPictures ? pictures.count : 0])
        log.write(.state, "problem", state())
        records.writer.writeWhatWaits()
        guard records.writer.trouble == nil, let folder = await records.minutes.putAsideNow([:]) else { return false }
        noted = (sentence, hasPictures)
        guard hasPictures, !pictures.isEmpty else { return true }
        let pictures = pictures
        let areWritten = await Task.detached(priority: .userInitiated) {
            pictures.enumerated().allSatisfy { place, picture in
                let file = folder.appending(path: "window-\(place + 1).png")
                guard let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
                CGImageDestinationAddImage(target, picture, nil)
                return CGImageDestinationFinalize(target)
            }
        }.value
        if !areWritten { noted = nil }
        return areWritten
    }

    /// The name of the file, or `nil` when it could not be written.
    func export() async -> String? {
        guard let records, let downloads else { return nil }
        let export = LogExport(
            writer: records.writer,
            macReports: MacReports.of(ProcessInfo.processInfo.processName, in: reports, since: Date(timeIntervalSinceNow: -7 * 86_400)),
            page: page(for: records.writer)
        )
        let date = EasternWallTime(date: clock.now).calendarDate
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let name = "Keel Log \(months[date.month - 1]) \(date.day)"
        let log = records.writer.log
        return await Task.detached(priority: .userInitiated) {
            do {
                let file = try export.write(into: downloads, name: name)
                log.write(.do, "log-exported", ["file": file.lastPathComponent])
                return file.lastPathComponent
            } catch {
                log.write(.data, "log-not-exported", ["error": LogFields(error: error)])
                return nil
            }
        }.value
    }

    /// What stands on the screen and what Keel holds.
    private func state() -> LogFields {
        guard let store else { return [:] }
        return [
            "page": store.navigation.page.rawValue, "symbol": store.navigation.activeSymbol, "keelTime": store.clock.now,
            "connection": LogFields(reflecting: store.connectionState), "figures": store.liveAccount.map { LogFields(reflecting: $0) },
            "positions": store.livePositions.map { "\($0.contract.symbol) \($0.quantity)" },
            "orders": store.liveOpenOrders.map { "\($0.id) \($0.contract.symbol) \($0.status.rawValue)" }
        ]
    }

    /// Versions and settings, from what the app knows, never from the files in `config/`.
    private func page(for writer: LogWriter) -> String {
        let info = Bundle.main.infoDictionary
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        let gateway = store?.gatewayInfo
        return writer.page([
            ("Keel", [
                "version": info?["CFBundleShortVersionString"] as? String, "build": info?["CFBundleVersion"] as? String, "macOS": system,
                "language": store?.localizer.language.rawValue, "run": writer.run
            ]),
            ("IB Gateway", gateway.map { LogFields(reflecting: $0) } ?? [:]),
            ("Settings", store.map { LogFields(reflecting: $0.settings) } ?? [:])
        ])
    }
}
