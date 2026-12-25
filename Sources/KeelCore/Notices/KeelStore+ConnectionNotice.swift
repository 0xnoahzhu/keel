import Foundation
import KeelDomain

/// The connection at the bell (`PLAN.md` A124, point 3): every case that was a line above the pages until 2026-12-24, as a head of at most
/// 34 characters and one short line. What is longer stands in the entry at the bell and in Settings, Connection.
extension KeelStore {
    /// Lost and back are about one thing: the later word takes the place of the earlier.
    private static let connectionKey = "connection"

    /// The state that stays out until it is over.
    var lastingNotice: Notice? {
        func state(_ title: String, _ text: String, shorter: String = "", act: Notice.Act? = nil, button: String = "", symbol: String = "wifi.slash", isHopeful: Bool = false) -> Notice {
            Notice(
                id: "connection", tone: isHopeful ? .info : .warning, symbolName: symbol, title: title, text: text, shorter: shorter, act: act, actTitle: button,
                goal: .connection, key: Self.connectionKey, stays: true
            )
        }
        let off = localizer.string("notice.connection.off")
        if connectionState.isConnected {
            // The broker still collects what came meanwhile.
            if bannerBeforeWord != nil {
                return state(localizer.string("notice.connection.connecting"), localizer.string("notice.connection.toGateway"), isHopeful: true)
            }
            guard dataBudget.isPausedByCompetingSession else { return nil }
            return state(localizer.string("notice.quotes.title"), localizer.string("notice.quotes.text"), symbol: "pause.circle")
        }
        guard case .lost(let since, let attempt, _, _, _, let button, _)? = connectionBanners.first(where: { if case .lost = $0 { true } else { false } })
        else { return nil }
        if case .connecting? = firstConnectionDesk.state {
            return state(localizer.string("notice.connection.connecting"), localizer.string("notice.connection.toGateway"), isHopeful: true)
        }
        if firstConnectionDesk.state == .withoutAddress, lacksGatewayAddress {
            return state(off, localizer.string("notice.connection.noAddress"), act: .setUpConnection, button: localizer.string("notice.connection.setUp"))
        }
        let line = lineOfConnection(since: since, attempt: attempt)
        guard !button.isEmpty else { return state(off, line.long, shorter: line.short) }
        return state(off, line.long, shorter: line.short, act: .reconnect, button: localizer.string(isAwaitingFirstConnection ? "start.connect" : "notice.connection.reconnect"))
    }

    /// The second line: why, or since when and how often it was tried.
    private func lineOfConnection(since: String, attempt: Int) -> (long: String, short: String) {
        func t(_ key: String) -> (String, String) { (localizer.string("notice.connection.\(key)"), "") }
        if marketsBanner != nil { return t("files") }
        switch firstConnectionDesk.state {
        case .withoutAddress?: return t("pressConnect")
        case .afterReset?: return t("afterReset")
        case .refused(.gatewayProblem(let problem))?: return t("why.\(problem)")
        case .refused(Self.serversAway)?: return t("why.serversAway")
        case .refused(.accountNotInDollars)?: return t("why.notInDollars")
        case .refused(.notConnected)?: return t("why.noAnswer")
        case .refused?: return t("why.refused")
        case .connecting?, nil: break
        }
        if isAwaitingConnectionAfterReset { return t("afterReset") }
        if outageDesk.ownTry == .running { return t("trying") }
        if let problem = gatewayInfo?.problem, problem.isFinal || problem == .serversAway { return t("why.\(problem)") }
        let time = Self.shortTime(since)
        guard !time.isEmpty else { return t("why.noAnswer") }
        if connectionState == .disconnected { return (localizer.format("notice.connection.since", time), "") }
        let number = KeelFormat.integer(attempt)
        return outageDesk.ownTry == .failed
            ? (localizer.format("notice.connection.failed", time, number), localizer.format("notice.connection.failed.short", number))
            : (localizer.format("notice.connection.attempt", time, number), localizer.format("notice.connection.attempt.short", time, number))
    }

    /// `1:52 PM` of `1:52:07 PM ET`: the entry at the bell has the second.
    static func shortTime(_ label: String) -> String {
        label.replacing(#/(\d{1,2}:\d{2}):\d{2}/#) { String($0.1) }.replacing(" ET", with: "")
    }

    // MARK: - Once

    /// Called with every change of the store: the state that lasts, and what a login, a new connection or an import has to say.
    func followConnectionNotice() {
        noticeDesk.queue.setLasting(lastingNotice, at: clock.uptime)
        guard !isLocked else {
            // What was there when the screen was locked does not come out behind it.
            if noticeDesk.queue.shown != nil { noticeDesk.queue.clear(); followNoticeQueue() }
            return
        }
        // Nobody closes one any more: one that was told does not keep another one from being told.
        for banner in connectionBanners + [anotherMac.banner, simulatedAlertsBanner].compactMap(\.self) where banner.canBeDismissed { tellOnce(banner) }
        if dataBudget.isPausedByCompetingSession, connectionState.isConnected {
            guard noticeDesk.states["quotes"] == nil else { return }
            noticeDesk.states["quotes"] = "told"
            keepLater("quotes-paused", localizer.string("price.paused.title"), localizer.string("price.paused.text"), isUnread: false)
        } else {
            noticeDesk.states["quotes"] = nil
        }
    }

    private func tellOnce(_ banner: ConnectionBannerState) {
        // Several of them can stand at the same time, and none is told again because the language changed: each has a mark of its own.
        switch banner {
        case .restored(_, let summary, _, _, _): return tellOfReturn(summary)
        case .accountChanged:
            if banner == accountBanner, let note = accountDesk.note {
                guard isNew("account", "\(note.hashValue)") else { return }
                let kept = note.kept + note.stillHere
                if note.kept > 0 { keepLater("account-changed", banner.title, banner.body, isUnread: true) }
                tell(
                    .info, "person.crop.circle", localizer.format("notice.account.title", note.account.masked),
                    kept == 0 ? localizer.string("notice.account.text") : localizer.string(note.kept > 0 ? "notice.account.kept" : "notice.account.stillHere"),
                    goal: .connection, key: "account"
                )
            } else {
                guard isNew("alerts-of-gateway", "told") else { return }
                keepLater("alerts-of-gateway", banner.title, banner.body, isUnread: false)
                tell(.info, "bell", localizer.string("notice.alerts.title"), localizer.string("notice.alerts.text"), goal: .alerts, key: "alerts-of-gateway")
            }
        case .anotherMac(let title, let body, let isProblem, _):
            if banner == foundOrdersBanner {
                guard isNew("found", "\(trading.found.hashValue)") else { return }
                let isOne = trading.found.count == 1, (head, _) = headAndText(title)
                // Each of them has its own entry at the bell.
                tell(
                    isProblem ? .warning : .info, isProblem ? "exclamationmark.triangle" : "checkmark",
                    isOne && head != Self.withoutStop(title) ? head
                        : localizer.string(isOne ? "notice.found.one" : "notice.found.many"),
                    isOne ? headAndText(title).text : localizer.string("notice.found.text"), goal: .orders, key: "found-orders"
                )
            } else if banner == problemBanner, let problemNote {
                guard isNew("problem", "\(problemNote.madeAt.timeIntervalSince1970)") else { return }
                tell(.info, "checkmark", title, localizer.string(problemNote.isExported ? "notice.problem.exported" : "notice.problem.noted"), key: "problem")
            } else {
                tellOfOtherMac(title, body, isProblem: isProblem)
            }
        case .lost, .viewOnly, .quotesPaused: break
        }
    }

    private func tellOfOtherMac(_ title: String, _ body: String, isProblem: Bool) {
        guard let done = anotherMac.done, isNew("other-mac", "\(done.kind) \(done.madeAt.timeIntervalSince1970)") else { return }
        let words = title + (localizer.language == .english ? " " : "") + body
        if isProblem { keepLater("other-mac", title, body, isUnread: true) }
        let (head, line): (String, String) = switch done.kind {
        case .imported(_, let news):
            (localizer.string("notice.mac.imported"), news.isNothingNew ? localizer.string("notice.mac.nothing") : localizer.string("notice.mac.joined"))
        case .problem(_, let isUndo): (localizer.string(isUndo ? "notice.mac.notUndone" : "notice.mac.failed"), localizer.string("notice.mac.why"))
        default: (localizer.string("notice.mac.exported"), body.count <= 60 ? body : localizer.string("notice.mac.open"))
        }
        if case .imported = done.kind { keepLater("other-mac-\(Self.mark(of: words))", title, body, isUnread: false) }
        tell(
            isProblem ? .error : .good, isProblem ? "xmark.octagon" : "checkmark", head, line,
            goal: isProblem ? .entry("other-mac") : .nothing, key: "other-mac"
        )
    }

    /// `Connected again`, with what was caught up: at once, and once more when the search has found something.
    private func tellOfReturn(_ summary: BrokerOutageRecoverySummary) {
        let found = findings(of: summary)
        func count(_ number: Int, _ key: String) -> String? {
            number == 0 ? nil : number == 1 ? localizer.string("notice.back.\(key).one") : localizer.format("notice.back.\(key)", KeelFormat.integer(number))
        }
        let isOrderLost = trading.lastNotArrivedAt.map { $0 >= summary.lostAt } == true
        let parts = [
            isOrderLost ? localizer.string("notice.back.orderLost") : nil, count(found.fills, "fills"), count(found.alertsCameTrue, "alerts"),
            found.fillsWereRead ? nil : localizer.string("notice.back.fillsNotRead"), count(found.alertsNotChecked, "notChecked")
        ].compactMap(\.self)
        let isSearching = found.alerts == .beingLookedUp
        let line = !parts.isEmpty ? parts.prefix(2).joined(separator: " \u{00B7} ")
            : isSearching ? localizer.string("notice.back.searching")
            : found.alerts == .notLookedUp ? localizer.string("notice.back.notLookedUp") : localizer.string("notice.back.nothing")
        let key = "back-\(Int(summary.restoredAt.timeIntervalSince1970))", before = noticeDesk.states["back"]
        let words = "\(key) \(isOrderLost) \(found.fills) \(found.fillsWereRead) \(found.alerts) \(found.alertsCameTrue) \(found.alertsNotChecked)"
        guard before != words else { return }
        // That nothing was missed needs no second word once the first has gone.
        let isAgain = before?.hasPrefix(key) == true
        if isAgain, parts.isEmpty, noticeDesk.queue.shown?.key != Self.connectionKey {
            noticeDesk.states["back"] = words
            return
        }
        noticeDesk.states["back"] = words
        let isGrave = isOrderLost || found.alertsNotChecked > 0
        tell(
            isGrave ? .warning : .good, isGrave ? "exclamationmark.triangle" : "checkmark", localizer.string("notice.back.title"), line,
            goal: found.fills > 0 ? .filled : parts.isEmpty ? .connection : .alerts, key: Self.connectionKey
        )
    }

    private func isNew(_ key: String, _ words: String) -> Bool {
        guard noticeDesk.states[key] != words else { return false }
        noticeDesk.states[key] = words
        return true
    }

    /// The whole of it at the bell.
    func keepLater(_ id: String, _ title: String, _ body: String, isUnread: Bool) {
        let item = NotificationItem(id: id, timestamp: clock.now, kind: .system, title: Self.withoutStop(title), body: body, isUnread: isUnread)
        Task { [weak self] in
            await self?.keep(item, of: .everyone)
            self?.bumpVersion()
        }
    }
}

extension KeelStore {
    /// The tag VIEW ONLY beside PAPER. Without a connection the capsule says the graver thing.
    public var isViewOnlyTold: Bool { connectionState.isConnected && isReadOnlyAPI }

    /// Its help: whose switch it is.
    public var whyViewOnly: String { phraseBook.viewOnlyBody(readOnlyReasons) }
}
