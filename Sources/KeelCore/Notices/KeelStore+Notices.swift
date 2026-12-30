import Foundation
import KeelDomain
import KeelStorage

/// What the capsule at the bell needs to remember (`PLAN.md` A124).
struct NoticeDesk {
    var queue = NoticeQueue()
    var leaving: Task<Void, Never>?
    /// The last ones that came, the newest at the end.
    var told: [Notice] = []
    /// What was last said of an order: the note and the entry at the bell say the same thing once.
    var facts: [String: String] = [:]
    /// The words that each state of the connection was told with (`KeelStore+ConnectionNotice.swift`).
    var states: [String: String] = [:]
    var number = 0
    var hasTipped = false
    /// Orders that ended a moment ago: a fill can come before the list that has them.
    var ended: [Order] = []
    /// The lines at the foot of a sheet that go by themselves.
    var lines: [UndoArea: Task<Void, Never>] = [:]

    static let secondsOfLine: TimeInterval = 6
    static let secondsOfGraveLine: TimeInterval = 9
}

extension KeelStore {
    // MARK: - What the Capsule Shows

    /// The one to show now. While the screen is locked nothing comes out, and the open list of the bell says it itself.
    public var notice: Notice? {
        guard !isLocked else { return nil }
        return overlays.popover?.id == NotificationsViewModel.popoverId ? noticeDesk.queue.lasting : noticeDesk.queue.visible
    }

    /// Those that came, the newest at the end.
    public var toldNotices: [Notice] { noticeDesk.told }

    /// The pointer is over the capsule, or has left it.
    public func holdNotice(_ isHeld: Bool) {
        if isHeld { noticeDesk.queue.hold() } else { noticeDesk.queue.release(at: clock.uptime) }
        followNoticeQueue()
    }

    public func endNotice(_ id: String) {
        noticeDesk.queue.end(id, at: clock.uptime)
        followNoticeQueue()
        bumpVersion()
    }

    /// Its button.
    public func perform(_ notice: Notice) async {
        guard let act = notice.act else { return }
        if !notice.stays { endNotice(notice.id) }
        switch act {
        case .reconnect: _ = await dispatchCommand(.reconnect)
        case .setUpConnection: openSettings(pane: .connection, focusTarget: SettingsViewModel.gatewayHostFocusTarget)
        case .changePrice(let id): _ = openModifyOrderReview(orderId: id)
        case .showMyOrder(let list): await resetWatchlistSortToMyOrder(forListId: list)
        }
    }

    /// A click on its words. What an entry of the bell leads to is opened by the app, which is told its id.
    public func open(_ notice: Notice) async -> String? {
        if !notice.stays { endNotice(notice.id) }
        switch notice.goal {
        case .nothing: return nil
        case .entry(let id): return id
        case .connection: openSettings(pane: .connection, focusTarget: lacksGatewayAddress ? SettingsViewModel.gatewayHostFocusTarget : nil)
        case .orders, .filled:
            await navigate(to: .portfolio)
            selectPortfolioTab(notice.goal == .orders ? .orders : .filled)
        case .history: await navigate(to: .history)
        case .alerts: await navigate(to: .notifications)
        case .about(let entryId):
            if let entryId { await setNotificationRead(id: entryId, true) }
            openSettings(pane: .about)
        }
        return nil
    }

    // MARK: - Telling

    /// Lets one come out of the bell. A warning or an error that is told here stands at the bell or at its row as well.
    public func tell(
        _ tone: Notice.Tone, _ symbolName: String, _ title: String, _ text: String = "", shorter: String? = nil,
        shorterTitles: [String] = [], codes: String = "", isOfIBKR: Bool = false, act: Notice.Act? = nil, actTitle: String = "", goal: Notice.Goal = .nothing, key: String? = nil, fact: String? = nil
    ) {
        guard !isLocked else { return }
        if let key, let fact {
            guard noticeDesk.facts[key] != fact else { return }
            if noticeDesk.facts.count > 200 { noticeDesk.facts.removeAll() }
            noticeDesk.facts[key] = fact
        }
        noticeDesk.number += 1
        let notice = Notice(
            id: "notice-\(noticeDesk.number)", tone: tone, symbolName: symbolName, title: Self.withoutStop(title), text: Self.withoutStop(text),
            shorter: shorter, shorterTitles: shorterTitles.map(Self.withoutStop), codes: codes, isOfIBKR: isOfIBKR, act: act, actTitle: actTitle, goal: goal, key: key, fact: fact
        )
        noticeDesk.told = noticeDesk.told.suffix(29) + [notice]
        noticeDesk.queue.offer(notice, at: clock.uptime)
        followNoticeQueue()
        bumpVersionOncePerMessage()
    }

    static func withoutStop(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: ". \u{3002}"))
    }

    /// Wakes up when the next one is due.
    func followNoticeQueue() {
        noticeDesk.leaving?.cancel()
        noticeDesk.leaving = nil
        guard let due = noticeDesk.queue.nextMoment else { return }
        let left = max(0, due - clock.uptime)
        noticeDesk.leaving = Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(for: .seconds(left))) != nil, !Task.isCancelled, let self else { return }
            noticeDesk.queue.advance(to: max(due, self.clock.uptime))
            followNoticeQueue()
            bumpVersion()
        }
    }

    /// Soon after the start, when the page stands still.
    func tellOfPreviewSoon() {
        Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(for: .milliseconds(1500))) != nil else { return }
            self?.tellOfPreview()
        }
    }

    /// Once for each start, when Portfolio has something to preview: what the line above its tables said until 2026-12-24.
    public func tellOfPreview() {
        guard !noticeDesk.hasTipped, !isLocked, navigation.page == .portfolio, noticeDesk.queue.visible == nil,
              connectionState.isConnected else { return }
        noticeDesk.hasTipped = true
        tell(.info, "eye", localizer.string("notice.tip.title"), localizer.string("notice.tip.text"))
    }

    // MARK: - Notes

    /// Called whenever the notes were read.
    func tellNews(of notes: [InlineNote]) async {
        for note in notes { await tell(note) }
    }

    /// The person did it and sees it: settings, columns, sorting, moving, renaming, removing, deleting, clearing and discarding are not told. An
    /// alert that was set is, and a symbol that went into a list that is not in sight.
    private func isToldAlthoughDone(_ note: InlineNote) -> Bool {
        let label = note.undoLabel ?? ""
        if note.area == .alerts { return label == "Add Alert" || label == "Change Alert" }
        guard note.area == .lists, label.hasPrefix("Add ") else { return false }
        return !isListInSight(addedTo: note)
    }

    private func isListInSight(addedTo note: InlineNote) -> Bool {
        guard isSidebarVisible || navigation.page == .trade && navigation.tradeDisplayMode == .list,
              let list = watchlists.first(where: { $0.id == selectedWatchlistId }) else { return false }
        return note.text.hasSuffix(" to \(list.name).")
    }

    private func tell(_ note: InlineNote) async {
        guard note.area != .settings, note.area != .columns else { return }
        if note.canUndo, !isToldAlthoughDone(note) { return }
        guard place(of: note) != .popover, !isInOrderWindow(note) else { return letLineGo(note) }
        // Another account came while it was on its way.
        guard undoSnapshot.note(for: note.area)?.id != nil || note.kind != .info else { return }
        if note.area == Self.orderNotes, let sent = trading.sentNote, sent.text(localizer) == note.text { return await tellOfSent(sent, note) }
        // The entry at the bell that belongs to it has been told.
        if note.atBell == .already { return }
        if let refusal = watchlistUIState.sortedDragRefusal, note.area == .lists, refusal.text == note.text {
            let (title, text) = headAndText(refusal.text)
            return tell(
                .info, "arrow.up.arrow.down", title, text, act: .showMyOrder(listId: refusal.listId), actTitle: refusal.actionButtonTitle, key: "lists"
            )
        }
        // A sentence about a list that is sorted, filled or made: the list shows it.
        if note.area == .lists, note.kind == .info, !note.canUndo { return }
        // What was typed into a strategy, and its templates.
        if note.kind == .info, note.area.rawValue.hasPrefix(Self.strategyNotes("").rawValue) { return }
        let words = engineText.note(note.text)
        let (title, text): (String, String)
        if let detail = note.detail, !detail.isEmpty {
            (title, text) = (Self.withoutStop(words), Self.withoutStop(engineText.note(detail)))
        } else {
            (title, text) = headAndText(words)
        }
        let symbol = switch note.kind {
        case .error: "xmark.octagon"
        case .warning: "exclamationmark.triangle"
        case .info: note.area == .alerts ? "bell" : "checkmark"
        }
        let goal: Notice.Goal = note.area == Self.orderNotes || note.area == Self.draftNotes ? .orders : note.area == .alerts ? .alerts : .nothing
        // "Not cancelled" out there, with the order below it. In the list of the bell the title stands alone: it names the order.
        let first = Self.firstSentence(of: words)
        let namesMore = note.area == Self.orderNotes && [":", "\u{FF1A}"].contains { first.hasPrefix(title + $0) }
        let rest = words.dropFirst(first.count + 1).trimmingCharacters(in: .whitespaces)
        let entry = await keepAtBell(note, title: namesMore ? first : title, text: namesMore ? Self.withoutStop(rest) : text)
        tell(
            note.kind == .error ? .error : note.kind == .warning ? .warning : .info, symbol, title, text, goal: entry.map { .entry($0) } ?? goal,
            key: note.area.rawValue
        )
    }

    /// The first sentence, or what stands before a colon, when it is short enough for a head; otherwise all of it is one text.
    func headAndText(_ words: String) -> (title: String, text: String) {
        let whole = Self.withoutStop(words)
        for index in whole.indices {
            let place = whole.distance(from: whole.startIndex, to: index)
            guard place <= Self.longestHead else { break }
            let mark = whole[index], after = whole.index(after: index)
            guard after < whole.endIndex else { break }
            let isEnd = "\u{3002}\u{FF1A}".contains(mark) || ".:".contains(mark) && whole[after] == " "
            guard isEnd, place >= 2 else { continue }
            let rest = whole[after...].trimmingCharacters(in: .whitespaces)
            return (String(whole[..<index]), rest.prefix(1).uppercased() + rest.dropFirst())
        }
        return (whole, "")
    }

    /// So many characters fit into a head.
    static let longestHead = 34

    /// A warning that goes by itself is found again at the bell, unless its cause has an entry there. The same one has one entry.
    private func keepAtBell(_ note: InlineNote, title: String, text: String) async -> String? {
        guard note.kind != .info else { return nil }
        let id = "note-\(note.area.rawValue)-\(Self.mark(of: note.text))"
        let isOfOrder = note.area == Self.orderNotes || note.area == Self.draftNotes
        let item = NotificationItem(
            id: id, timestamp: clock.now, kind: .system, title: title, body: text.isEmpty ? "" : text + (localizer.language == .english ? "." : "\u{3002}"),
            destination: isOfOrder ? "orders" : "none", actionLabel: isOfOrder ? "Show in Orders" : "", isUnread: note.atBell == .unread
        )
        let owner = isOfOrder ? shownAccount.map(DataOwner.account) ?? .everyone : .everyone
        await keep(item, of: owner)
        return id
    }

    func keep(_ item: NotificationItem, of owner: DataOwner) async {
        await log.attempt("keep a notification") { try await notificationStore.append(item, of: owner, asOf: clock.now) }
        await readNotificationEntries()
    }

    /// The same for the same words in every run.
    static func mark(of text: String) -> String {
        String(text.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }, radix: 36)
    }

    /// The result of an import of a statement: how many trades are new. What was left out, and why, stands at the bell.
    func tellOfStatement(_ history: TradeHistory) {
        guard let result = history.noteViewModel(localizer: localizer) else { return }
        let title = localizer.string(result.isProblem ? "notice.statement.failed" : "notice.statement.done")
        let hasMore = if case .imported(let summary, _)? = history.note { !summary.leftOut.isEmpty } else { result.isProblem }
        let id = "statement-\(Self.mark(of: result.text))"
        if hasMore { keepLater(id, title, result.text, isUnread: result.isProblem) }
        tell(
            result.isProblem ? .error : .good, result.isProblem ? "xmark.octagon" : "checkmark", title, Self.firstSentence(of: result.text),
            goal: hasMore ? .entry(id) : .history, key: "statement"
        )
    }

    // MARK: - The Line at the Foot of a Sheet

    /// It is about the draft in the open order window.
    private func isInOrderWindow(_ note: InlineNote) -> Bool {
        note.area == Self.draftNotes && overlays.sheet?.id == Self.orderWindowSheetId && !note.isOutsideWindow
    }

    /// A word about what is done inside a sheet stands at the sheet's own foot and goes by itself as well.
    private func letLineGo(_ note: InlineNote) {
        noticeDesk.lines[note.area]?.cancel()
        let seconds = note.kind == .info ? NoticeDesk.secondsOfLine : NoticeDesk.secondsOfGraveLine
        noticeDesk.lines[note.area] = Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(for: .seconds(seconds))) != nil, !Task.isCancelled, let self, undoSnapshot.note(for: note.area) == note else { return }
            await dismissInlineNote(in: note.area)
        }
    }

    /// The line that a sheet or a popover shows now: nothing that the person did there and can see.
    public func line(for area: UndoArea) -> InlineNote? {
        guard let note = shownNote(for: area), !note.canUndo else { return nil }
        return note
    }

    // MARK: - Orders

    private static let withoutStopFact = "noStop"
    /// A combination whose legs have filled and whose own price is still to come.
    private static let filledWithoutPrice = "filled-withoutPrice"

    private static func key(ofOrder id: String) -> String { "order-\(id)" }

    /// `Buy 100 NVDA, limit 184.36, day order`: what is bought, and how.
    func parts(ofSentence sentence: String) -> (String, String) {
        let all = pieces(ofSentence: sentence), line = all.dropFirst().joined(separator: " \u{00B7} ")
        return (all.first ?? sentence, line.prefix(1).uppercased() + line.dropFirst())
    }

    /// `Trailing Stop Limit`: where the prices of an order find no room its notice still does not read like one at the market.
    private func typeName(of draft: OrderDraft) -> String { draft.menuEntryId.map(tradingPhrases.typeLabel) ?? "" }

    private func codes(of draft: OrderDraft) -> String { draft.menuEntryId == nil ? "" : tradingPhrases.priceCodes(of: draft).joined(separator: " ") }

    /// `Changed: Buy 2 TSLA Dec 18 340 P` and so on: the head of a notice about one order with the shorter names of its contract (A217). Empty
    /// for a stock, whose name has no longer form, and for a combination.
    private func shorterTitles(_ key: String, _ what: String, _ contract: Contract, quantity: Decimal) -> [String] {
        let name = tradingPhrases.contractName(contract, isPlural: quantity != 1)
        guard contract.option != nil, what.contains(name) else { return [] }
        return tradingPhrases.contractNameForms(contract).dropFirst().reduce(into: []) { titles, form in
            let title = localizer.format(key, what.replacingOccurrences(of: name, with: form))
            if form != name, titles.last != title { titles.append(title) }
        }
    }

    private func pieces(ofSentence sentence: String) -> [String] {
        let comma = localizer.string("ticket.sentence.separator")
        // Both prices of an order with a stop and a limit are one piece: without the second it would be another order.
        let thens = [localizer.string("ticket.what.thenLimit"), localizer.string("ticket.what.thenLimitPast")].map { words in
            String(words.components(separatedBy: comma)[0].prefix { $0 != " " })
        }
        return sentence.components(separatedBy: comma).enumerated().reduce(into: []) { pieces, part in
            guard part.offset > 0 else { return pieces.append(part.element) }
            // The hours in brackets are said by the review and by the row.
            let piece = part.element.replacing(#/\s*[(\u{FF08}][^)\u{FF09}]*[)\u{FF09}]/#, with: "")
            guard !piece.isEmpty else { return }
            guard pieces.count > 1, thens.contains(where: piece.hasPrefix) else { return pieces.append(piece) }
            pieces = [pieces[0], (pieces.dropFirst() + [piece]).joined(separator: comma)]
        }
    }

    /// A cancel is on its way to IBKR, which may fill the order before it has it.
    func tellOfCancel(_ orders: [Order]) {
        let left = orders.filter { order in liveOpenOrders.contains { $0.id == order.id && $0.status.isWorking } }
        guard let first = left.first else { return }
        tell(
            .info, "clock", localizer.string("notice.order.cancelAsked"), localizer.string("notice.order.mayFill"), goal: .orders,
            key: left.count == 1 ? Self.key(ofOrder: first.id) : Self.orderNotes.rawValue
        )
    }

    private func tellOfSent(_ sent: SentOrderNote, _ note: InlineNote) async {
        let (what, how) = parts(ofSentence: Self.withoutStop(sent.sentence)), key = Self.key(ofOrder: sent.orderId)
        if sent.fate != .working,
           notificationEntries.contains(where: { $0.id == "waits-\(sent.orderId)" && $0.activeNeedsAction }) {
            await setNotificationHandled(id: "waits-\(sent.orderId)", true)
        }
        // The entry at the bell has said the graver thing: the position has no stop.
        if sent.fate != .working, sent.namesStopsGone || noticeDesk.facts[key] == Self.withoutStopFact { return }
        switch sent.fate {
        case .working where sent.isUnconfirmed:
            tell(.warning, "exclamationmark.triangle", localizer.string("notice.order.unconfirmed"), localizer.string("notice.order.notAgain"), goal: .orders, key: key, fact: "unconfirmed")
        case .working where sent.waiting != nil:
            let account = shownAccount.map(DataOwner.account) ?? .everyone
            let waitingOrder = liveOpenOrders.first { $0.id == sent.orderId && $0.status.isWorking }
            let facts = waitingOrder.map { [NotificationFact(label: Self.orderIdFact, value: String($0.orderId))] } ?? []
            await keep(NotificationItem(
                id: "waits-\(sent.orderId)", timestamp: clock.now, kind: .system, symbol: waitingOrder?.contract.symbol,
                title: localizer.string("notice.order.waits"), body: note.text,
                destination: "orders", actionLabel: "Show in Orders", facts: facts, needsAction: waitingOrder != nil, isUnread: true
            ), of: account)
            tell(
                .warning, "clock", localizer.string("notice.order.waits"), what, shorter: waitingOrder?.contract.symbol,
                act: orderToChange(from: note).map { .changePrice(orderId: $0) },
                actTitle: localizer.string("review.sent.changePrice"), goal: .entry("waits-\(sent.orderId)"), key: key, fact: "waits"
            )
        case .working where sent.namesStopsGone:
            tell(
                .warning, "checkmark", localizer.format("notice.order.sent", what), localizer.string("notice.order.noStopYet"), goal: .orders, key: key,
                fact: "sentWithoutStop"
            )
        // A fill can be faster than the words about the sending.
        case .working where noticeDesk.facts[key].map({ $0.hasPrefix("part") || $0.hasPrefix("filled") }) == true: return
        case .working:
            let order = liveOpenOrders.first { $0.id == sent.orderId }
            tell(
                .info, "checkmark", localizer.format("notice.order.sent", what), how, shorter: order.map { typeName(of: OrderTicketViewModel.draft(for: $0)) } ?? "",
                shorterTitles: order.map { shorterTitles("notice.order.sent", what, $0.contract, quantity: $0.totalQuantity) } ?? [],
                codes: order.map { codes(of: OrderTicketViewModel.draft(for: $0)) } ?? "", goal: .orders, key: key, fact: "sent"
            )
        case .cancelled: tell(.info, "xmark", localizer.string("notice.order.cancelled"), what, goal: .orders, key: key, fact: "cancelled")
        case .expired: tell(.info, "clock", localizer.string("notice.order.expired"), what, goal: .orders, key: key, fact: "expired")
        case .endedUnseen: tell(.info, "info.circle", localizer.string("notice.order.endedUnseen"), what, goal: .orders, key: key, fact: "endedUnseen")
        case .rejected(let reason):
            tell(
                .error, "xmark.octagon", localizer.string("notice.order.rejected"), reason ?? what, isOfIBKR: reason != nil, goal: .orders,
                key: key, fact: "rejected"
            )
        case .notArrived: tell(.error, "xmark.octagon", localizer.string("notice.order.notArrived"), what, goal: .orders, key: key, fact: "notArrived")
        case .filled(let price):
            // The fills tell more, and come first; the state alone comes when they are late.
            let told = noticeDesk.facts[key]
            guard told?.hasPrefix("filled") != true || told == Self.filledWithoutPrice && price != nil else { return }
            let at = price.map { KeelFormat.price($0, isOption: sent.isOption) }
            tell(
                .good, "checkmark", localizer.format("notice.order.filled", what), at.map { localizer.format("notice.order.at", $0) } ?? "", goal: .filled, key: key,
                fact: "filled"
            )
        }
    }

    /// One fill: how much of the order there is now.
    func tellOfFill(_ execution: OrderExecution, entry: String) {
        let order = (liveOpenOrders + liveCompletedOrders.map(\.order) + noticeDesk.ended).first {
            if let permId = execution.permId, let own = $0.permId { return permId == own }
            return $0.orderId == execution.orderId && $0.clientId == execution.clientId
        }
        let key = Self.key(ofOrder: order?.id ?? "fill-\(execution.permId ?? execution.orderId)")
        let ofOrder = liveExecutions.filter { other in
            if let permId = execution.permId, let own = other.permId { return permId == own }
            return other.orderId == execution.orderId && other.clientId == execution.clientId
        }
        // IBKR reports a combination leg by leg: only all of them together are the order.
        if let order, order.isCombo { return tellOfCombination(order, fills: ofOrder, key: key) }
        let fills = ofOrder.filter { $0.contract.id == execution.contract.id }
        let filled = fills.reduce(Decimal(0)) { $0 + $1.quantity }
        let label = tradingPhrases.contractLabel(execution.contract), isBuying = execution.side == .buy
        let price = KeelFormat.price(execution.price, isOption: execution.contract.kind == .option)
        let goal: Notice.Goal = notificationEntries.contains { $0.id == entry } ? .entry(entry) : .filled
        // One price stands for all of it only when every fill had it.
        let last = fills.contains { $0.price != execution.price } ? KeelFormat.quantity(execution.quantity) : nil
        let total = order?.totalQuantity ?? filled
        guard filled < total else {
            let isWhole = order != nil
            return tell(
                .good, "checkmark", localizer.format(isBuying ? "notice.order.bought" : "notice.order.sold", KeelFormat.quantity(filled), label),
                last.map { localizer.format(isWhole ? "notice.order.inFullLast" : "notice.order.last", $0, price) }
                    ?? localizer.format(isWhole ? "notice.order.inFull" : "notice.order.at", price),
                shorter: "", goal: goal, key: key, fact: "filled-\(filled)"
            )
        }
        tell(
            .good, "checkmark",
            localizer.format(isBuying ? "notice.order.boughtPart" : "notice.order.soldPart", KeelFormat.quantity(filled), KeelFormat.quantity(total), label),
            last.map { localizer.format("notice.order.last", $0, price) } ?? localizer.format("notice.order.restWorks", price), shorter: "", goal: goal, key: key,
            fact: "part-\(filled)"
        )
    }

    /// A combination is told when each of its legs has filled so many times.
    private func tellOfCombination(_ order: Order, fills: [OrderExecution], key: String) {
        let times = order.comboLegs.map { leg -> Int in
            let filled = fills.filter { fill in
                leg.contract.map { $0.id == fill.contract.id } ?? (fill.contract.conId == leg.conId)
            }.reduce(Decimal(0)) { $0 + $1.quantity }
            return NSDecimalNumber(decimal: filled / Decimal(leg.ratio)).intValue
        }
        guard let whole = times.min(), whole > 0 else { return }
        let schedule = order.comboLegs.first?.contract.map(orderSchedule(of:)) ?? marketSchedule
        let sentence = tradingPhrases.sentence(for: draftToTell(of: order), quantity: order.totalQuantity, schedule: schedule, now: clock.now)
        let what = parts(ofSentence: sentence).0
        guard Decimal(whole) < order.totalQuantity else {
            // Its price is the price of the whole order, and comes with the order's own state.
            let price = order.status == .filled ? order.averageFillPrice : nil
            return tell(
                .good, "checkmark", localizer.format("notice.order.filled", what), price.map { localizer.format("notice.order.at", KeelFormat.price($0, isOption: true)) } ?? "",
                goal: .filled, key: key, fact: price == nil ? Self.filledWithoutPrice : "filled"
            )
        }
        tell(
            .good, "checkmark", localizer.format("notice.order.filledPart", KeelFormat.integer(whole), KeelFormat.quantity(order.totalQuantity), what),
            localizer.string("notice.order.restOnly"), goal: .filled, key: key, fact: "part-\(whole)"
        )
    }

    // MARK: - Entries of the Bell

    /// A new entry at the bell comes out of it once. Its head is a whole message: where there is no room, the head stands alone. Orders are told whatever the bell keeps.
    func tellOfEntry(_ item: NotificationItem, orderId: String?, isKept: Bool) {
        let key = orderId.map(Self.key(ofOrder:))
        // Fills tell themselves, a lost connection stays out itself.
        guard item.kind != .fill, item.kind != .connection else { return }
        guard isKept || item.kind == .order || item.kind == .reject else { return }
        let goal: Notice.Goal = isKept ? .entry(item.id) : .orders
        let title = engineText.title(of: item), body = engineText.body(of: item)
        guard let order = item.order else {
            let words = body.isEmpty ? headAndText(title) : (title, Self.firstSentence(of: body))
            return tell(
                item.kind == .reject ? .error : item.needsAction ? .warning : .info, item.kind == .reject ? "xmark.octagon" : Self.symbol(of: item), words.0,
                words.1, shorter: "", isOfIBKR: item.brokerWrote != nil, goal: goal, key: key ?? item.id
            )
        }
        let sentence = parts(ofSentence: tradingPhrases.sentence(
            for: order.draft, quantity: order.quantity, quote: order.quote, schedule: marketSchedule, now: clock.now, wording: .long
        ))
        switch order.news {
        case .placed where key.flatMap { noticeDesk.facts[$0] }.map({ $0.hasPrefix("part") || $0.hasPrefix("filled") }) == true: return
        case .placed:
            tell(
                .info, "checkmark", localizer.format("notice.order.sent", sentence.0), sentence.1, shorter: typeName(of: order.draft),
                shorterTitles: shorterTitles("notice.order.sent", sentence.0, order.draft.contract, quantity: order.quantity),
                codes: codes(of: order.draft), goal: goal, key: key, fact: "sent"
            )
        case .changed:
            tell(
                .info, "checkmark", localizer.format("notice.order.changed", sentence.0), sentence.1, shorter: typeName(of: order.draft),
                shorterTitles: shorterTitles("notice.order.changed", sentence.0, order.draft.contract, quantity: order.quantity),
                codes: codes(of: order.draft), goal: goal, key: key
            )
        // Cancel All has one word for all of them.
        case .cancelled where order.stopsGone == nil && orderId.map(isOfCancelAll) == true: return
        case .cancelled where order.stopsGone == nil:
            tell(.info, "xmark", localizer.string("notice.order.cancelled"), sentence.0, goal: goal, key: key, fact: "cancelled")
        case .expired where order.stopsGone == nil:
            tell(.info, "clock", localizer.string("notice.order.expired"), sentence.0, goal: goal, key: key, fact: "expired")
        case .unconfirmed:
            tell(
                .warning, "exclamationmark.triangle", localizer.string("notice.order.unconfirmed"), localizer.string("notice.order.notAgain"), goal: goal, key: key,
                fact: "unconfirmed"
            )
        case .notArrived where order.stopsGone == nil:
            tell(.error, "xmark.octagon", localizer.string("notice.order.notArrived"), sentence.0, goal: goal, key: key, fact: "notArrived")
        case .rejected where order.stopsGone == nil:
            let reason = order.brokerWords ?? order.detail
            tell(
                .error, "xmark.octagon", localizer.string("notice.order.rejected"), reason.isEmpty ? sentence.0 : Self.withoutStop(reason),
                isOfIBKR: !reason.isEmpty, goal: goal, key: key, fact: "rejected"
            )
        case .changeRefused:
            tell(.warning, "exclamationmark.triangle", localizer.string("notice.order.changeRefused"), sentence.0, goal: goal, key: key)
        case .cancelRefused:
            tell(.warning, "exclamationmark.triangle", localizer.string("notice.order.cancelRefused"), sentence.0, goal: goal, key: key)
        default:
            // A position without its stop, an answer that was lost and what else is rare: the head says it, the entry tells it.
            guard order.stopsGone != nil || order.news == .stopGone || order.news == .leftWithoutStop || order.news == .stopsCoverPart else {
                // These entries begin with the whole order in English: too long for a head.
                let head = switch order.news {
                case .endedUnseen: localizer.string("notice.order.endedUnseen")
                case .notWrittenDown: localizer.string("notice.order.notWrittenDown")
                case .message: localizer.string("notice.order.message")
                default: headAndText(title).title
                }
                return tell(
                    item.needsAction ? .warning : .info, Self.symbol(of: item), head,
                    pieces(ofSentence: Self.firstSentence(of: body)).joined(separator: " \u{00B7} "), goal: goal, key: key,
                    fact: order.news == .endedUnseen ? "endedUnseen" : nil
                )
            }
            if order.news == .stopsCoverPart {
                let covered = KeelFormat.quantity(order.stopsCover ?? 0)
                let position = KeelFormat.quantity(order.positionSize ?? order.quantity)
                let shorter = order.draft.contract.option == nil ? [] : tradingPhrases.contractNameForms(order.draft.contract).dropFirst().map {
                    localizer.format("notifications.fact.sample.stopsCoverPart", $0, covered, position)
                }
                return tell(
                    .error, "xmark.octagon", title, "", shorter: "", shorterTitles: shorter, goal: goal, key: key,
                    fact: key == nil ? nil : Self.withoutStopFact
                )
            }
            let head = localizer.format("notice.order.noStop", tradingPhrases.contractLabel(order.draft.contract))
            tell(
                .error, "xmark.octagon", head, title == head ? "" : title, shorter: "", goal: goal, key: key,
                fact: key == nil ? nil : Self.withoutStopFact
            )
        }
    }

    private func isOfCancelAll(_ id: String) -> Bool {
        trading.answers.counted.contains(id) || trading.answers.questions.contains { $0.isAll && $0.orders.contains { $0.id == id } }
    }

    private static func symbol(of item: NotificationItem) -> String {
        item.needsAction ? "exclamationmark.triangle" : item.kind == .priceAlert ? "bell" : "info.circle"
    }

    static func firstSentence(of body: String) -> String {
        for (index, mark) in zip(body.indices, body) where mark == "\u{3002}" || mark == "." {
            let after = body.index(after: index)
            if after == body.endIndex || mark == "\u{3002}" || body[after] == " " { return String(body[..<index]) }
        }
        return body
    }
}
