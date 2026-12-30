import Foundation

/// Decides which picture the panel shows while the user walks from row to row.
///
/// When only the row changed, the last picture stays until the values of the new row have arrived or IB has refused them,
/// at most for `patience` seconds; then the new row's own panel takes over, with `—` for what is still missing. Everything
/// else the user does to the panel (another tab, range or picture, floating it, its menu) is answered at once.
@MainActor
public final class PeekPanelContinuity {
    public static let patience: TimeInterval = 1.0

    private struct Look: Equatable {
        let tab: PeekTabId
        let range: PeekChartRange
        let picture: PeekContractPictureMode
        let alertChartIntervalId: String
        let openNewsArticleId: String?
        let isFloating: Bool
        let isMoreMenuOpen: Bool
        let layoutWidth: Double
    }

    private var last: (panel: PeekPanelViewModel, look: Look)?
    /// When the wait for the next row ends; `nil` while nothing is waited for.
    public private(set) var waitsUntil: Date?

    public init() {}

    /// - Parameter fresh: the panel of the row that is selected now.
    /// - Returns: the panel to draw.
    public func shown(for fresh: PeekPanelViewModel, settings: PeekWorkspaceState, now: Date) -> PeekPanelViewModel {
        let look = Look(
            tab: settings.preferredTab,
            range: settings.selectedRange,
            picture: settings.contractPictureMode,
            alertChartIntervalId: fresh.alertPreview?.intervalId ?? settings.alertPreviewChartIntervalId,
            openNewsArticleId: fresh.openNewsArticle?.id,
            isFloating: fresh.isFloating,
            isMoreMenuOpen: fresh.commandBar.isMoreMenuOpen,
            layoutWidth: fresh.layout.windowWidth
        )
        if let last, last.panel.isOpen, fresh.isOpen, !fresh.isLockedRedacted,
           fresh.isWaitingForMarket, last.panel.target != fresh.target, last.look == look {
            // Walking on does not begin the wait anew: a held key would otherwise keep the first row for good.
            let deadline = waitsUntil ?? now.addingTimeInterval(Self.patience)
            if now < deadline {
                waitsUntil = deadline
                return last.panel
            }
        }
        waitsUntil = nil
        last = (fresh, look)
        return fresh
    }
}
