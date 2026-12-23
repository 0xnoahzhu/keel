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

    /// - Parameter file: the file that was made for somebody else.
    public func tellThatProblemIsNoted(exportedTo file: String?) {
        presentT16ConfirmationAlert(ConfirmationAlertOverlay(
            kind: .informational,
            title: localizer.string(file == nil ? "problem.noted" : "problem.exported"),
            message: file.map { localizer.format("problem.exported.text", $0) } ?? localizer.string("problem.noted.text"),
            buttons: [AlertButtonSpec(id: "ok", title: localizer.string("problem.ok"), role: .default)]
        ))
    }
}
