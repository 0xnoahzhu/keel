import Foundation

/// Help › Note a Problem… (`PLAN.md` A53). The app writes the log; the store opens the sheet and says that it is done.
extension KeelStore {
    /// The app takes its pictures before the sheet opens and before anything closes.
    func openProblemSheet() {
        guard !isLocked else { return }
        willNoteProblem?()
        if let window = overlays.auxiliaryWindow { closeAuxiliaryWindow(window.id) }
        openSheet("problem")
        bringMainWindowForward?()
    }

    /// The line above the pages that says that it is done.
    /// - Parameter file: the file that was made for somebody else.
    public func tellThatProblemIsNoted(exportedTo file: String?) {
        problemNote = ProblemNote(
            title: localizer.string(file == nil ? "problem.noted" : "problem.exported"),
            text: file.map { localizer.format("problem.exported.text", $0) } ?? localizer.string("problem.noted.text"),
            madeAt: clock.now, isExported: file != nil
        )
    }

    /// An outage that came after it is more important, and so is what was missed in it.
    var problemBanner: ConnectionBannerState? {
        guard let problemNote else { return nil }
        if !connectionState.isConnected || lastOutageRecovery != nil, let lost = lastDisconnectedAt, lost > problemNote.madeAt { return nil }
        return .anotherMac(
            title: problemNote.title, body: problemNote.text, isProblem: false, dismissButtonTitle: phraseBook.dismiss
        )
    }
}

/// What Note a Problem… did, until it is dismissed or another problem is noted.
struct ProblemNote: Equatable {
    let title: String
    let text: String
    let madeAt: Date
    var isExported = false
}
