import KeelDomain

// The lines above the pages (`PLAN.md` A94). Each says one thing, and none hides another: what keeps orders and money from the person
// stands first, then the prices, then the news.

extension KeelStore {
    /// All that apply now, the most important first.
    public var connectionBanners: [ConnectionBannerState] {
        let ofConnection = outageBanner(phraseBook.connectionBanner(
            connectionState: connectionState,
            lastRecovery: nil,
            fallbackLostTime: lastDisconnectedAt ?? clock.now,
            isAfterReset: isAwaitingConnectionAfterReset,
            readOnlyReasons: readOnlyReasons,
            isTryingOn: isLookingForConnection
        ))
        return [
            accountBanner, foundOrdersBanner, firstConnectionBanner == nil ? restoredBanner ?? bannerBeforeWord : nil, firstConnectionBanner ?? endedConnectionBanner ?? ofConnection,
            quotesPausedBanner, problemBanner ?? anotherMac.banner ?? simulatedAlertsBanner
        ].compactMap(\.self)
    }

    /// What came during an outage. It does not hide that nothing can be sent.
    private var restoredBanner: ConnectionBannerState? {
        guard connectionState.isConnected, let lastOutageRecovery else { return nil }
        return outageBanner(phraseBook.connectionBanner(connectionState: connectionState, lastRecovery: lastOutageRecovery))
    }

    /// Another session of the login has the prices (10197). It goes by itself when they come again.
    private var quotesPausedBanner: ConnectionBannerState? {
        guard connectionState.isConnected, dataBudget.isPausedByCompetingSession else { return nil }
        return .quotesPaused(
            title: localizer.string("price.paused.title"), body: localizer.string("price.paused.text"),
            settingsButtonTitle: phraseBook.connectionSettings
        )
    }

    /// `Dismiss` on one of the lines; the others stay.
    public func dismiss(_ banner: ConnectionBannerState) {
        let act = LoggedAct(log, "dismiss-connection-banner"); defer { act.end() }
        guard banner.canBeDismissed else {
            act.no("it goes with its cause")
            return
        }
        if banner == problemBanner {
            problemNote = nil
        } else if banner == anotherMac.banner {
            anotherMac.dismissDone()
        } else if banner == accountBanner {
            accountDesk.note = nil
        } else if banner == foundOrdersBanner {
            trading.found = []
        } else if banner == simulatedAlertsBanner {
            accountDesk.tellsOfSimulatedAlerts = false
        } else {
            lastOutageRecovery = nil
        }
        bumpVersion()
    }
}
