import Foundation
import KeelDomain
import KeelStorage

/// Content display mode on `Portfolio` and `Trade` (`List | Gallery`, `⌥⌘1` / `⌥⌘2`, `Q-Peek.src.html`).
public enum WorkspaceDisplayMode: String, Sendable, Hashable, Codable, CaseIterable {
    case list
    case gallery
}

/// Localized VoiceOver and programmatic AppKit accessibility labels & help strings (`LIQUID-GLASS-RULES.md` §3, `PLAN.md` §1.3).
///
/// Every icon-only control, color-coded badge, strip ticker cell, and replay button carries an explicit text cue so
/// assistive technologies never depend on glyphs or green/red color alone.
public struct AccessibilityLabels: Sendable, Hashable {
    public static let english = AccessibilityLabels(localizer: .english)

    public let localizer: Localizer

    public init(localizer: Localizer = .english) {
        self.localizer = localizer
    }

    // MARK: - Window Toolbar & Sidebar Chrome

    public func sidebarToggleLabel() -> String {
        localizer.string("a11y.sidebarToggle")
    }

    public func sidebarToggleHelp(isSidebarVisible: Bool) -> String {
        localizer.string(isSidebarVisible ? "a11y.sidebarHideHelp" : "a11y.sidebarShowHelp")
    }

    public func inspectorToggleLabel() -> String {
        localizer.string("a11y.inspectorToggle")
    }

    public func displayModeLabel(_ mode: WorkspaceDisplayMode) -> String {
        switch mode {
        case .list: return localizer.string("a11y.viewModeList")
        case .gallery: return localizer.string("a11y.viewModeGallery")
        }
    }

    public func quickLookLabel() -> String {
        localizer.string("a11y.quickLook")
    }

    public func quickLookHelp(isOpen: Bool) -> String {
        localizer.string(isOpen ? "a11y.quickLookCloseHelp" : "a11y.quickLookOpenHelp")
    }

    public func backToTodayLabel() -> String {
        localizer.string("a11y.backToToday")
    }

    public func notificationsBellLabel(badge: NotificationBadgeSummary) -> String {
        if badge.unreadCount > 0 && badge.isUrgent {
            return localizer.format("a11y.notificationsBellUnreadUrgent", badge.unreadCount)
        }
        if badge.unreadCount > 0 {
            return localizer.format("a11y.notificationsBellUnread", badge.unreadCount)
        }
        if badge.isUrgent {
            return localizer.string("a11y.notificationsBellUrgent")
        }
        return localizer.string("a11y.notificationsBell")
    }

    public func lockButtonLabel() -> String {
        localizer.string("a11y.lockKeel")
    }

    public func searchFieldLabel() -> String {
        localizer.string("a11y.searchField")
    }

    public func sidebarDestinationLabel(page: WorkspacePageId, badgeCount: Int) -> String {
        let phraseBook = PhraseBook(localizer: localizer)
        let title = phraseBook.pageTitle(page)
        guard badgeCount > 0 else { return title }
        switch page {
        case .portfolio:
            let key = badgeCount == 1 ? "toolbar.workingOrdersOne" : "toolbar.workingOrdersMany"
            return [title, localizer.format(key, badgeCount)].spokenList()
        case .notifications:
            let key = badgeCount == 1 ? "toolbar.unreadNotificationsOne" : "toolbar.unreadNotificationsMany"
            return [title, localizer.format(key, badgeCount)].spokenList()
        case .trade, .charts, .history:
            return [title, "\(badgeCount)"].spokenList()
        }
    }

    // MARK: - Market Strip

    public func marketStripLabel() -> String {
        localizer.string("a11y.marketStrip")
    }

    public func marketStripEditLabel() -> String {
        localizer.string("a11y.marketStripEdit")
    }

    /// Accessibility announcement for a draggable Market Strip chip in `Settings › General › Market Strip` (`settings.js` line 73).
    public func marketStripChipLabel(symbol: String, zeroBasedIndex: Int, totalCount: Int) -> String {
        localizer.format(
            "a11y.marketStripChip",
            symbol,
            max(1, zeroBasedIndex + 1),
            max(1, totalCount)
        )
    }

    public func marketStripCellLabel(
        displaySymbol: String,
        tagText: String?,
        formattedLast: String,
        formattedChangePercent: String,
        isFrozen: Bool,
        standingHelp: String? = nil
    ) -> String {
        var components: [String] = [displaySymbol]
        if let tagText, !tagText.isEmpty {
            components.append(tagText)
        }
        components.append(formattedLast)
        components.append(formattedChangePercent)
        if isFrozen {
            components.append(standingHelp ?? localizer.string("phrase.frozen"))
        }
        return components.spokenList()
    }

    // MARK: - Day Replay Timeline

    public func replayTimelineLabel(dateLabel: String, timeLabel: String, isLive: Bool, isConnected: Bool = true) -> String {
        let key = !isLive ? "a11y.replayTimelineReplaying" : isConnected ? "a11y.replayTimelineLive" : "a11y.replayTimelineFrozen"
        return localizer.format(key, dateLabel, timeLabel)
    }

    public func replayPlayPauseLabel(isPlaying: Bool) -> String {
        localizer.string(isPlaying ? "a11y.replayPause" : "a11y.replayPlay")
    }

    public func replayPreviousDayLabel() -> String {
        localizer.string("a11y.replayPreviousDay")
    }

    public func replayNextDayLabel() -> String {
        localizer.string("a11y.replayNextDay")
    }

    public func replayCalendarButtonLabel(dateLabel: String) -> String {
        localizer.format("a11y.replayCalendar", dateLabel)
    }

    public func tradeDetailsToggleLabel(areDetailsVisible: Bool) -> String {
        localizer.string(areDetailsVisible ? "replay.hideDetailsLabel" : "replay.showDetailsLabel")
    }

    // MARK: - Banners & Inline Notes

    public func connectionBannerLabel(_ banner: ConnectionBannerState) -> String {
        switch banner {
        case .lost(_, _, let title, let body, let attemptSubtitle, _, _):
            return "\(title) \(body) \(attemptSubtitle)"
        case .restored(_, _, let title, let body, _),
             .viewOnly(let title, let body, _),
             .accountChanged(let title, let body, _), .anotherMac(let title, let body, _, _, _), .quotesPaused(let title, let body, _):
            return "\(title) \(body)"
        }
    }

    public func inlineNoteLabel(_ note: InlineNote) -> String {
        guard note.canUndo else { return note.text }
        return "\(note.text) \(undoButtonLabel(operationLabel: note.undoLabel))"
    }

    public func dismissButtonLabel() -> String {
        localizer.string("a11y.dismiss")
    }

    public func undoButtonLabel(operationLabel: String? = nil) -> String {
        guard let operationLabel, !operationLabel.isEmpty else {
            return localizer.string("a11y.undo")
        }
        return localizer.format("a11y.undoNamed", operationLabel)
    }
}
