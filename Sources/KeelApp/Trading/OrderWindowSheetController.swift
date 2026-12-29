import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Centered `1060 × 706` opaque Order Window & In-Window Review sheet controller over dimmed scrim
/// (`FEATURE-SPEC.md` §4 & §8, `TICKET.md`, `ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md`, `Q-Peek.src.html` `.sheet.tw`, `PLAN.md` A06).
///
/// Hosts:
/// - `56 pt` header (`Buy NVDA` / `Modify: …` / `Review Order`, live quote & `Bid × Ask`, `PAPER` / `LIVE` tag, `Account DU0000000`),
/// - `512 pt` body (`440 pt` `OrderLeftChartAndBookView` + `600 pt` `OrderFormView` or `OrderReviewView`),
/// - `112 pt` footer (`56 pt` `If it fills` / `Change` impact strip + `56 pt` action bar with 2-line order sentence, `[Review…]`,
///   or 0.6 s armed `[Confirm]` / `[Cancel]`),
/// - Unclipped floating `OrderTypeMenuView`, `OrderConditionsPopover`, and `OrderGoodTillDatePopover` overlays above the sheet card.
@MainActor
public final class OrderWindowSheetController: NSViewController {
    public static let preferredSheetSize = KeelMetrics.orderWindowSize

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            let sheetTheme = theme.onChoiceSurface
            overlayRootView.theme = sheetTheme
            leftColumnView.theme = sheetTheme
            formView.theme = sheetTheme
            reviewView.theme = sheetTheme
            typeMenuView.theme = theme
            conditionsPopover.theme = theme
            goodTillDatePopover.theme = theme
            chartIntervalMenuOverlay.theme = theme
        }
    }

    public let leftColumnView: OrderLeftChartAndBookView
    public let formView: OrderFormView
    public let reviewView: OrderReviewView
    public let typeMenuView: OrderTypeMenuView
    public let conditionsPopover: OrderConditionsPopover
    public let goodTillDatePopover: OrderGoodTillDatePopover
    let chartIntervalMenuOverlay: PageMenuOverlayView

    public private(set) var isTypeMenuOpen: Bool = false
    public private(set) var isGoodTillDatePopoverOpen: Bool = false
    public private(set) var isChartIntervalMenuOpen: Bool = false

    private let overlayRootView: OrderWindowRootOverlayView
    /// How often the whole window was drawn while the order window stood over it (for tests).
    var timesDrawnWhole: Int { overlayRootView.timesDrawnWhole }
    /// The review session and content version this window has really drawn (`A188`).
    var drawnReview: ShownReview? { overlayRootView.drawnReview }
    /// Reported by `MainWindowController` so miniaturizing pauses arming immediately (`A188`).
    var isHostWindowMiniaturizing: Bool = false
    /// Leading x coordinate where the header title is drawn in the overlay's coordinates.
    var headerTitleLeadingX: CGFloat { overlayRootView.headerTitleLeadingX }
    private var activeTicket: OrderTicketViewModel?
    private weak var observedReviewSession: OrderReviewSession?
    private var storeObserverToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let sheetTheme = theme.onChoiceSurface
        self.leftColumnView = OrderLeftChartAndBookView(theme: sheetTheme)
        self.formView = OrderFormView(theme: sheetTheme)
        self.reviewView = OrderReviewView(theme: sheetTheme)
        self.typeMenuView = OrderTypeMenuView(theme: theme)
        self.conditionsPopover = OrderConditionsPopover(localizer: store.localizer, theme: theme)
        self.goodTillDatePopover = OrderGoodTillDatePopover(theme: theme)
        self.chartIntervalMenuOverlay = PageMenuOverlayView(theme: theme)
        self.overlayRootView = OrderWindowRootOverlayView(
            cardSize: Self.preferredSheetSize,
            leftColumnView: leftColumnView,
            formView: formView,
            reviewView: reviewView,
            typeMenuView: typeMenuView,
            conditionsPopover: conditionsPopover,
            goodTillDatePopover: goodTillDatePopover,
            theme: sheetTheme
        )
        super.init(nibName: nil, bundle: nil)

        wireCallbacks()
        storeObserverToken = store.addObserver(isVisible: { [weak store] in
            guard let store, !store.isLocked else { return false }
            let sid = store.overlays.sheet?.id
            return sid == "orderWindow" || sid == "review" || store.activeOrderDraft != nil || store.isOrderReviewOpen
        }) { [weak self] in
            self?.reloadFromStore()
        }
        reloadFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = overlayRootView
    }

    // MARK: - Public Inspection & Programmatic Control Entry Points

    public var currentTicketViewModel: OrderTicketViewModel? {
        activeTicket
    }

    public var currentReviewSession: OrderReviewSession? {
        store.openedReview()
    }

    public var isShowingReview: Bool {
        store.isOrderReviewOpen && store.openedReview() != nil
    }

    public var isConfirmButtonEnabled: Bool {
        overlayRootView.confirmButton.isEnabled && !overlayRootView.confirmButton.isHidden
    }

    public var isReviewButtonEnabled: Bool {
        overlayRootView.reviewButton.isEnabled && !overlayRootView.reviewButton.isHidden
    }

    /// Opens the flat 18-entry `OrderTypeMenuView` overlay anchored to the `Order type` pop-up button.
    public func openOrderTypeMenu(highlightedType: OrderMenuEntryId? = nil) {
        guard let ticket = activeTicket, !ticket.isModifying else { return }
        overlayRootView.layoutSubtreeIfNeeded()
        closeChartIntervalMenu()
        isTypeMenuOpen = true
        isGoodTillDatePopoverOpen = false
        typeMenuView.resetTypeSelect()
        typeMenuView.configure(
            groups: ticket.type.groups,
            highlightedType: highlightedType,
            accessibilityTitle: store.localizer.string("ticket.ui.orderType")
        )
        typeMenuView.isHidden = false
        goodTillDatePopover.isHidden = true
        let anchor = formView.orderTypeAnchor(in: overlayRootView)
        typeMenuView.place(anchorRect: anchor, within: overlayRootView.bounds)
    }

    public func closeOrderTypeMenu() {
        guard isTypeMenuOpen else { return }
        isTypeMenuOpen = false
        let hadKeyboard = (overlayRootView.window?.firstResponder as? NSView)?.isDescendant(of: typeMenuView) == true
        typeMenuView.isHidden = true
        // Chosen or left: the arrows and letters go on in the pop-up button.
        if hadKeyboard, !formView.focusOrderType() { overlayRootView.takeKeyboard() }
    }

    /// Opens the shared two-part Range + Interval menu anchored to the chart's single button (`A186`).
    public func openChartIntervalMenu(at anchorInLeft: CGRect? = nil) {
        overlayRootView.layoutSubtreeIfNeeded()
        closeOrderTypeMenu()
        isGoodTillDatePopoverOpen = false
        goodTillDatePopover.isHidden = true
        leftColumnView.menuBuildCount += 1
        let activeIv = ChartsGridInterval(rawValue: store.trading.orderChartIntervalId) ?? .minute5
        let activeRange = store.trading.orderChartRangeId
        let contract = currentOrderChartUnderlying()
        let rows = ChartRangeAndIntervalMenu.combinedRows(
            activeInterval: activeIv,
            activeRangeId: activeRange,
            contract: contract,
            store: store
        )
        guard !rows.isEmpty else { return }
        isChartIntervalMenuOpen = true
        let rectInLeft = anchorInLeft ?? leftColumnView.intervalButtonAnchorInSelf
        let anchor = overlayRootView.convert(rectInLeft, from: leftColumnView)
        chartIntervalMenuOverlay.show(rows: rows, at: anchor, in: overlayRootView)
    }

    public func closeChartIntervalMenu() {
        guard isChartIntervalMenuOpen else { return }
        isChartIntervalMenuOpen = false
        let hadKeyboard = (overlayRootView.window?.firstResponder as? NSView)?.isDescendant(of: chartIntervalMenuOverlay) == true
        chartIntervalMenuOverlay.hide()
        if hadKeyboard {
            leftColumnView.intervalButton.takeKeyboard()
        }
    }

    private func currentOrderChartUnderlying() -> Contract? {
        let sym = activeTicket?.draft.contract.symbol ?? currentReviewSession?.review.environment.contract.symbol
        guard let sym else { return nil }
        return store.market.facts(sym).value?.contract
            ?? store.equityOrIndexContract(forSymbol: sym)
            ?? activeTicket?.draft.contract
            ?? currentReviewSession?.review.environment.contract
    }

    /// Opens the `OrderConditionsPopover` on the current ticket.
    public func openConditionsEditorPopover() {
        mutateTicket { vm in
            vm.isMoreFromIBOpen = true
            vm.openConditionEditor()
        }
    }

    /// Switches Time in force to `GTD` and opens the `OrderGoodTillDatePopover` trading-day picker.
    public func openGoodTillDatePickerPopover() {
        isGoodTillDatePopoverOpen = true
        mutateTicket { vm in
            vm.chooseTimeInForce(.gtd)
        }
    }

    /// Applies a programmatic mutation to the active `OrderTicketViewModel` and synchronizes `KeelStore`.
    public func applyTicketMutation(_ mutation: (inout OrderTicketViewModel) -> Void) {
        mutateTicket(mutation)
    }

    /// Programmatically edits a field in the ticket (used by unit tests verifying field -> chart sync).
    public func editField(_ field: OrderTicketField, text: String, commit: Bool = true) {
        mutateTicket { vm in
            vm.focus(field)
            vm.type(text, in: field)
            if commit {
                _ = vm.commit(field)
            }
        }
    }

    /// Where the review says what comes in while it is open; a test listens here.
    var announceReview: (String) -> Void {
        get { overlayRootView.announce }
        set { overlayRootView.announce = newValue }
    }

    /// Programmatically triggers the `[Review…]` button when enabled.
    @discardableResult
    public func triggerReviewButton() -> Bool {
        overlayRootView.reviewButton.trigger()
    }

    /// Programmatically triggers the `[Confirm]` button in Review when armed.
    @discardableResult
    public func triggerConfirmButton() -> Bool {
        overlayRootView.confirmButton.trigger()
    }

    /// Programmatically triggers `[Cancel]` in Review (returning to the form with nothing lost).
    @discardableResult
    public func triggerCancelReviewButton() -> Bool {
        overlayRootView.reviewCancelButton.trigger()
    }

    /// Routes a `KeyInputEvent` through the active overlay (`OrderTypeMenuView`, `OrderReviewSession`, or `OrderTicketViewModel`).
    @discardableResult
    public func handleOrderWindowKey(_ event: KeyInputEvent) async -> Bool {
        if isChartIntervalMenuOpen {
            if event.key == .escape {
                closeChartIntervalMenu()
                return true
            }
            return false
        }

        if isTypeMenuOpen {
            switch event.key {
            case .escape:
                closeOrderTypeMenu()
                return true
            case .arrowDown:
                typeMenuView.moveHighlight(delta: 1)
                return true
            case .arrowUp:
                typeMenuView.moveHighlight(delta: -1)
                return true
            case .space where typeMenuView.isTypingName(at: ProcessInfo.processInfo.systemUptime):
                _ = typeMenuView.handleTypeSelect(characters: " ", at: ProcessInfo.processInfo.systemUptime)
                return true
            case .return, .space:
                if let entry = typeMenuView.highlightedEntry, entry.isEnabled {
                    closeOrderTypeMenu()
                    mutateTicket { $0.chooseType(entry.id) }
                }
                return true
            case .character(let chars) where event.modifiers.subtracting([.shift]).isEmpty:
                _ = typeMenuView.handleTypeSelect(characters: chars, at: ProcessInfo.processInfo.systemUptime)
                return true
            default:
                return false
            }
        }

        if isGoodTillDatePopoverOpen {
            if event.key == .escape {
                isGoodTillDatePopoverOpen = false
                goodTillDatePopover.isHidden = true
            }
            return true
        }

        if let session = store.openedReview(), store.isOrderReviewOpen {
            if event.key == .return && event.modifiers.isEmpty && !event.isRepeat {
                let shown = overlayRootView.drawnReview
                if shown != session.shownIdentity || session.review.arming.isArmed {
                    await store.confirmReview(shown: shown)
                    return true
                }
                return false
            }
            switch session.review.handleKey(event) {
            case .confirm:
                await store.confirmReview(shown: overlayRootView.drawnReview)
                return true
            case .cancel:
                store.cancelReview()
                return true
            case .ignored:
                return false
            }
        }

        guard var ticket = activeTicket else { return false }
        let outcome = ticket.handleKey(event)
        switch outcome {
        case .ignored:
            let isTypingInField = (overlayRootView.window?.firstResponder is NSTextView)
            if !isTypingInField,
               event.modifiers.subtracting([.shift]).isEmpty,
               case .character(let chars) = event.key,
               ["+", "=", "-"].contains(chars) {
                leftColumnView.chartCanvasView.zoomStep(isIn: chars != "-")
                return true
            }
            return false
        case .handled:
            commitTicketMutation(ticket)
            return true
        case .review:
            commitTicketMutation(ticket)
            _ = store.openReview(of: ticket)
            return true
        case .close:
            commitTicketMutation(ticket)
            await store.closeOrderWindow()
            return true
        }
    }

    // MARK: - Store Synchronization

    private var isReviewVisibleOnScreen: Bool {
        guard !store.isLocked,
              !isHostWindowMiniaturizing,
              !overlayRootView.isHiddenOrHasHiddenAncestor,
              let window = overlayRootView.window,
              window.isVisible,
              !window.isMiniaturized,
              overlayRootView.bounds.width > 0,
              overlayRootView.bounds.height > 0 else {
            return false
        }
        return true
    }

    /// Synchronizes review visibility with the arming clock and draws the current review in the same turn when visible (`A188`).
    func syncReviewVisibilityAndDrawIfNeeded() {
        guard let session = store.openedReview(), store.isOrderReviewOpen else { return }
        guard isReviewVisibleOnScreen else {
            session.setVisibility(false)
            return
        }
        if overlayRootView.drawnReview != session.shownIdentity {
            overlayRootView.displayReviewNowIfNeeded()
        } else {
            session.noteDrawn(version: session.contentVersion, isVisible: true)
        }
    }

    public func reloadFromStore() {
        store.syncOrderWindowNeeds()
        let isVisible = !store.isLocked && (
            store.overlays.sheet?.id == "orderWindow"
                || store.overlays.sheet?.id == "review"
                || store.activeOrderDraft != nil
                || store.isOrderReviewOpen
        )
        guard isVisible else {
            if let observed = observedReviewSession {
                observed.setVisibility(false)
                observed.onChange = nil
                observedReviewSession = nil
            }
            store.openedReview()?.setVisibility(false)
            activeTicket = nil
            leftColumnView.forgetPinnedCandle()
            store.setUnreadDraftFields(of: nil)
            closeOrderTypeMenu()
            closeChartIntervalMenu()
            isGoodTillDatePopoverOpen = false
            conditionsPopover.isHidden = true
            goodTillDatePopover.isHidden = true
            overlayRootView.clearContent()
            store.watchConditionSymbol(nil)
            return
        }

        syncActiveTicketFromStore()
        if activeTicket?.conditionEditor == nil { store.watchConditionSymbol(nil) }
        let reviewSession = store.isOrderReviewOpen ? store.openedReview() : nil
        if let reviewSession, observedReviewSession !== reviewSession {
            observedReviewSession?.onChange = nil
            overlayRootView.forgetSpokenReview()
            // Only a review that opens closes the menu of the chart: this runs with every price too (`A186`).
            closeChartIntervalMenu()
            observedReviewSession = reviewSession
            reviewSession.onChange = { [weak self] in
                self?.reloadFromStore()
            }
        } else if reviewSession == nil, let observed = observedReviewSession {
            observed.setVisibility(false)
            observed.onChange = nil
            observedReviewSession = nil
            closeChartIntervalMenu()
        }

        let localizer = store.localizer
        if let session = reviewSession, store.isOrderReviewOpen {
            closeOrderTypeMenu()
            isGoodTillDatePopoverOpen = false
            conditionsPopover.isHidden = true
            goodTillDatePopover.isHidden = true

            let review = session.review
            let contract = review.environment.contract
            let reviewTicket = review.ticket
            let comboMarket = store.comboMarket(of: review.combo?.draft)
            leftColumnView.configure(
                store: store,
                contract: contract,
                ticketChart: review.chart,
                fallbackCornerNote: contract.kind == .option ? localizer.string("ticket.chart.optionNote") : nil,
                optionQuote: review.optionQuote,
                // The book of the stock is not the market of its combination.
                standaloneOptionRows: comboMarket.map(store.rows(of:))?.map { OrderLeftChartAndBookView.OptionQuoteRow(title: $0.title, value: $0.value, help: $0.help) },
                optionDisplayTitle: comboMarket == nil ? review.environment.phrases.contractNameWithYear(contract) : review.combo?.draft.comboName.map(review.environment.phrases.comboName) ?? contract.symbol,
                excludedOrderId: reviewTicket?.modifiedOrder?.id,
                changedOrder: reviewTicket.flatMap(Self.changedOrder),
                allowsInteraction: false
            )
            reviewView.configure(review: review, localizer: localizer)
            overlayRootView.configureForReview(
                review: review,
                shown: session.shownIdentity,
                store: store,
                localizer: localizer
            )
            syncReviewVisibilityAndDrawIfNeeded()
        } else if let ticket = activeTicket {
            overlayRootView.clearReviewState(hidingReviewView: false)
            leftColumnView.configure(
                store: store,
                contract: ticket.draft.contract,
                ticketChart: ticket.chart,
                optionQuote: ticket.optionQuote,
                optionDisplayTitle: ticket.environment.phrases.contractNameWithYear(ticket.draft.contract),
                excludedOrderId: ticket.modifiedOrder?.id,
                changedOrder: Self.changedOrder(ticket),
                allowsInteraction: true
            )

            let draftNote = store.draftNote(forContractId: ticket.draft.contract.id).flatMap { $0.canUndo ? nil : $0 }
            formView.configure(
                ticket: ticket,
                draftNote: draftNote,
                localizer: localizer
            )
            let focusesPrice = !ticket.isModifying && store.takeFocusesPriceInTicket(for: ticket.draft.contract.id)
            overlayRootView.configureForTicket(
                ticket: ticket,
                localizer: localizer,
                focusesPrice: focusesPrice
            )

            // Sync floating overlays (`OrderTypeMenuView`, `OrderConditionsPopover`, `OrderGoodTillDatePopover`)
            if isTypeMenuOpen {
                typeMenuView.configure(
                    groups: ticket.type.groups,
                    highlightedType: typeMenuView.highlightedEntry?.id,
                    accessibilityTitle: localizer.string("ticket.ui.orderType")
                )
                typeMenuView.isHidden = false
                let anchor = formView.orderTypeAnchor(in: overlayRootView)
                typeMenuView.place(anchorRect: anchor, within: overlayRootView.bounds)
            } else {
                typeMenuView.isHidden = true
            }

            if let editorSec = ticket.more.editor, let rawEditor = ticket.conditionEditor {
                let preview = Self.conditionPreviewSentence(editor: rawEditor, ticket: ticket, localizer: localizer)
                conditionsPopover.configure(section: editorSec, previewText: preview, localizer: localizer)
                conditionsPopover.isHidden = false
                overlayRootView.layoutSubtreeIfNeeded()
                let anchor = formView.conditionEditAnchor(in: overlayRootView)
                conditionsPopover.place(at: anchor, within: overlayRootView.bounds)
            } else {
                conditionsPopover.isHidden = true
            }

            if isGoodTillDatePopoverOpen && ticket.draft.tif == .gtd && !ticket.timeInForce.dates.isEmpty {
                goodTillDatePopover.configure(
                    title: ticket.timeInForce.datesTitle,
                    dates: ticket.timeInForce.dates,
                    footnote: ticket.timeInForce.datesNote
                )
                goodTillDatePopover.isHidden = false
                overlayRootView.layoutSubtreeIfNeeded()
                let anchor = formView.goodTillDateAnchor(in: overlayRootView)
                goodTillDatePopover.place(at: anchor, within: overlayRootView.bounds)
            } else {
                isGoodTillDatePopoverOpen = false
                goodTillDatePopover.isHidden = true
            }
        } else {
            overlayRootView.clearContent()
        }
    }

    private static func changedOrder(_ ticket: OrderTicketViewModel) -> OrderLeftChartAndBookView.ChangedOrder? {
        guard ticket.isModifying else { return nil }
        let patch = ticket.patch
        let prices = [
            patch.limitPrice, patch.stopPrice, patch.triggerPrice, patch.initialStop, patch.limitPriceOffset, patch.offsetValue,
            patch.priceCap
        ]
        return .init(
            side: ticket.draft.side, isChanged: !patch.isEmpty, movesPrice: patch.trailing != nil || prices.contains { $0 != nil }
        )
    }

    /// The dropped and returned changes that the window has seen.
    private var changeTurns = 0

    private func syncActiveTicketFromStore() {
        if let modOrder = store.orderInChange,
           let env = store.orderTicketEnvironment(for: modOrder.contract) {
            if store.overlays.sheet?.id == "review" {
                // The review of a change that was written elsewhere has no window behind it.
                activeTicket = nil
            } else if var existing = activeTicket, existing.modifiedOrder?.id == modOrder.id {
                existing.receive(env, isUnderReview: store.isOrderReviewOpen)
                existing.renew(modified: modOrder)
                if changeTurns != store.trading.changeTurns {
                    existing.write(store.portfolioState.pendingModificationsByOrderId[modOrder.id]?.patch)
                }
                activeTicket = existing
            } else {
                activeTicket = store.changeTicket(for: modOrder)
            }
            changeTurns = store.trading.changeTurns
            return
        }

        if let draft = store.activeOrderDraft,
           let env = store.orderTicketEnvironment(for: draft.contract) {
            if var existing = activeTicket,
               !existing.isModifying,
               existing.draft.contract.id == draft.contract.id {
                existing.receive(env, isUnderReview: store.isOrderReviewOpen)
                if existing.draft != draft {
                    existing.receive(draft: draft)
                }
                activeTicket = existing
            } else {
                activeTicket = OrderTicketViewModel(draft: draft, environment: env)
            }
            return
        }

        activeTicket = nil
    }

    /// What was typed into a field, when it is taken or left.
    private func tellLog(_ field: OrderTicketField) {
        if let ticket = activeTicket { store.logTyped(in: field, of: ticket) }
    }

    private func mutateTicket(_ mutation: (inout OrderTicketViewModel) -> Void) {
        guard var vm = activeTicket else { return }
        mutation(&vm)
        commitTicketMutation(vm)
    }

    private func commitTicketMutation(_ vm: OrderTicketViewModel) {
        activeTicket = vm
        if vm.isModifying {
            store.keepChange(of: vm)
        } else if store.activeOrderDraft != vm.draft {
            store.updateOrderDraft(vm.draft)
        }
        store.setUnreadDraftFields(of: vm)
        store.watchConditionSymbol(vm.conditionEditor?.symbolText)
        reloadFromStore()
    }

    // MARK: - Child View Callbacks

    private func wireCallbacks() {
        // Left column: Range/Interval menu, chart line drag & order book row click
        leftColumnView.onOpenIntervalMenu = { [weak self] rect in
            guard let self else { return }
            if self.isChartIntervalMenuOpen {
                self.closeChartIntervalMenu()
            } else {
                self.openChartIntervalMenu(at: rect)
            }
        }
        chartIntervalMenuOverlay.onDismiss = { [weak self] in
            self?.closeChartIntervalMenu()
        }
        chartIntervalMenuOverlay.onSelect = { [weak self] itemId in
            guard let self else { return }
            self.closeChartIntervalMenu()
            guard let action = ChartRangeAndIntervalMenu.parseAction(itemId) else { return }
            let underlying = self.currentOrderChartUnderlying()
            switch action {
            case .range(let rangeId):
                self.store.setOrderChartRange(rangeId)
            case .interval(let iv):
                self.store.setOrderChartInterval(iv.rawValue, for: underlying, plotWidth: self.leftColumnView.chartPlotWidth)
            }
            self.reloadFromStore()
        }

        leftColumnView.onDragDraftLine = { [weak self] lineId, price in
            self?.mutateTicket { vm in
                _ = vm.drag(lineId, to: price)
            }
        }

        leftColumnView.onPickBookPrice = { [weak self] price, _ in
            self?.mutateTicket { vm in
                if vm.draft.menuEntryId != .limit && !vm.isModifying {
                    vm.chooseType(.limit)
                }
                let formatted = vm.environment.phrases.price(price).replacingOccurrences(of: ",", with: "")
                vm.type(formatted, in: .limitPrice)
                _ = vm.commit(.limitPrice)
            }
        }

        // Order Form controls
        formView.onChooseSide = { [weak self] side in
            self?.mutateTicket { $0.chooseSide(side) }
        }
        formView.onChooseSizeMode = { [weak self] mode in
            self?.mutateTicket { $0.chooseSizeMode(mode) }
        }
        formView.onAddStop = { [weak self] in
            self?.mutateTicket { $0.addStop() }
        }
        formView.onOpenTypeMenu = { [weak self] _, byKey in
            guard let self else { return }
            if self.isTypeMenuOpen {
                self.closeOrderTypeMenu()
            } else {
                self.openOrderTypeMenu(highlightedType: byKey ? self.activeTicket?.draft.menuEntryId : nil)
            }
        }
        formView.onTypeSelectOrderType = { [weak self] chars, ts in
            guard let self, let ticket = self.activeTicket else { return }
            // The closed menu knows the types that can be chosen now, and what was typed a moment ago.
            self.typeMenuView.configure(
                groups: ticket.type.groups,
                highlightedType: ticket.draft.menuEntryId,
                accessibilityTitle: self.store.localizer.string("ticket.ui.orderType")
            )
            guard let matched = self.typeMenuView.handleTypeSelect(characters: chars, at: ts) else { return }
            self.mutateTicket { $0.chooseType(matched) }
        }
        formView.isTypingOrderType = { [weak self] ts in self?.typeMenuView.isTypingName(at: ts) ?? false }
        formView.onFocusField = { [weak self] field in
            guard let self, var vm = self.activeTicket else { return }
            let before = vm
            vm.focus(field)
            self.activeTicket = vm
            if vm.draft != before.draft {
                self.commitTicketMutation(vm)
            }
        }
        formView.onTypeField = { [weak self] text, field in
            // The chart, the sentence and the sums count with it at once. The field keeps what was typed.
            self?.mutateTicket { $0.type(text, in: field) }
        }
        formView.onCommitField = { [weak self] field in
            self?.tellLog(field)
            self?.mutateTicket { vm in
                _ = vm.commit(field)
            }
        }
        formView.onReturnInField = { [weak self] field in
            guard let self, var ticket = self.activeTicket else { return }
            // Return takes what was typed; the next one asks for the review. A key that is held down does the first only.
            if ticket.hasUnreadText(in: field) {
                self.tellLog(field)
                self.mutateTicket { _ = $0.commit(field) }
            } else if NSApp.currentEvent?.isRepeatedKey != true, ticket.commitAll(), ticket.reviewDisabledReason == nil {
                self.overlayRootView.onOpenReview?()
            }
        }
        formView.onStepField = { [weak self] field, dir, isLarge in
            self?.mutateTicket { vm in
                vm.step(field, direction: dir, isLarge: isLarge)
            }
        }
        formView.onPickQuickOption = { [weak self] pickId, field in
            self?.mutateTicket { vm in
                vm.pick(pickId, in: field)
            }
        }
        formView.onChooseTrailingUnit = { [weak self] mode in
            self?.mutateTicket { $0.chooseTrailingUnit(mode) }
        }
        formView.onChooseOffsetUnit = { [weak self] mode in
            self?.mutateTicket { $0.chooseOffsetUnit(mode) }
        }
        formView.onToggleBracket = { [weak self] isOn in
            self?.mutateTicket { $0.setBracket(isOn) }
        }
        formView.onChooseTimeInForce = { [weak self] tif in
            self?.mutateTicket { $0.chooseTimeInForce(tif) }
        }
        formView.onOpenGoodTillDatePopover = { [weak self] _ in
            guard let self else { return }
            self.closeOrderTypeMenu()
            self.isGoodTillDatePopoverOpen.toggle()
            self.reloadFromStore()
        }
        formView.onChooseHours = { [weak self] choice in
            self?.mutateTicket { $0.chooseHours(choice) }
        }
        formView.onToggleMoreFromIB = { [weak self] in
            self?.mutateTicket { $0.isMoreFromIBOpen.toggle() }
        }
        formView.onToggleAdaptive = { [weak self] isOn in
            self?.mutateTicket { $0.setAdaptive(isOn) }
        }
        formView.onChooseAdaptivePriority = { [weak self] prio in
            self?.mutateTicket { $0.chooseAdaptivePriority(prio) }
        }
        formView.onOpenConditionPopover = { [weak self] _ in
            self?.closeOrderTypeMenu()
            self?.isGoodTillDatePopoverOpen = false
            self?.openConditionsEditorPopover()
        }
        formView.onRemoveCondition = { [weak self] in
            self?.mutateTicket { $0.removeCondition() }
        }
        // Order Type Menu
        typeMenuView.onSelectType = { [weak self] entryId in
            self?.closeOrderTypeMenu()
            self?.mutateTicket { $0.chooseType(entryId) }
        }
        typeMenuView.onPressDisabledType = { [weak self] entryId, _ in
            guard let self, var vm = self.activeTicket else { return }
            vm.chooseType(entryId)
            self.activeTicket = vm
            self.overlayRootView.configureForTicket(ticket: vm, localizer: self.store.localizer)
        }
        typeMenuView.onDismiss = { [weak self] in
            self?.closeOrderTypeMenu()
        }

        // Condition Editor Popover
        conditionsPopover.onSelectKind = { [weak self] kind in
            self?.mutateTicket { vm in
                vm.updateConditionEditor { $0.kind = kind }
            }
        }
        conditionsPopover.onSymbolChanged = { [weak self] sym in
            self?.mutateTicket { vm in
                vm.updateConditionEditor { $0.symbolText = sym }
            }
        }
        conditionsPopover.symbolSearch = store.makeConditionSearch { [weak self] symbol in self?.conditionsPopover.onSymbolChanged?(symbol) }
        conditionsPopover.onSelectOperator = { [weak self] op in
            self?.mutateTicket { vm in
                vm.updateConditionEditor { $0.operator = op }
            }
        }
        conditionsPopover.onPriceChanged = { [weak self] px in
            self?.mutateTicket { vm in
                vm.updateConditionEditor { $0.priceText = px }
            }
        }
        conditionsPopover.onCommit = { [weak self] in
            self?.mutateTicket { vm in
                _ = vm.commitConditionEditor()
            }
        }
        conditionsPopover.onCancel = { [weak self] in
            self?.mutateTicket { $0.closeConditionEditor() }
        }

        // GTD Date Picker Popover
        goodTillDatePopover.onSelectDate = { [weak self] date in
            self?.isGoodTillDatePopoverOpen = false
            self?.mutateTicket { $0.chooseGoodTillDate(date) }
        }
        goodTillDatePopover.onCancel = { [weak self] in
            self?.isGoodTillDatePopoverOpen = false
            self?.goodTillDatePopover.isHidden = true
        }

        // In-Window Review actions
        reviewView.onToggleWarning = { [weak self] warningId in
            self?.store.openedReview()?.toggleWarning(warningId)
            self?.reloadFromStore()
        }
        reviewView.onSelectHoursFix = { [weak self] choice in
            self?.store.useHoursInReview(choice)
            self?.reloadFromStore()
        }
        reviewView.onAskPreviewAgain = { [weak self] in
            self?.store.askPreviewAgain()
            self?.reloadFromStore()
        }
        reviewView.onEnterPrice = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.store.enterClosingPrice()
                self?.reloadFromStore()
            }
        }
        reviewView.onUseSuggestedSize = { [weak self] in
            self?.store.useSuggestedSizeInReview()
            self?.reloadFromStore()
        }

        reviewView.onTypeContracts = { [weak self] text in
            self?.store.openedReview()?.typeContracts(text)
            self?.reloadFromStore()
        }
        reviewView.onStepContracts = { [weak self] direction, isLarge in
            self?.store.openedReview()?.stepContracts(direction, isLarge: isLarge)
            self?.reloadFromStore()
        }

        leftColumnView.onDropChange = { [weak self] in
            guard let self, let id = self.activeTicket?.modifiedOrder?.id else { return }
            self.store.keyAnswers.answer {
                await self.store.discardChange(ofOrder: id)
                (self.overlayRootView.window?.firstResponder as? NSTextView)?.forgetTyping()
                self.reloadFromStore()
            }
        }

        // Footer buttons & keyboard routing
        overlayRootView.onClear = { [weak self] in
            guard let self, self.activeTicket?.isModifying == false else { return }
            // A key that comes at once, such as ⌘Z, waits until Clear stands on the list for Undo.
            self.store.keyAnswers.answer {
                await self.store.clearOrderDraft()
                (self.overlayRootView.window?.firstResponder as? NSTextView)?.forgetTyping()
                self.activeTicket = self.store.orderTicket()
                self.reloadFromStore()
            }
        }
        overlayRootView.onCloseWindow = { [weak self] in
            guard let self, !self.store.isReviewBeingSent else { return }
            Task { @MainActor in
                // Out of the review too, and out of the window under it. What was typed stays, as with Esc.
                if self.isShowingReview { self.store.cancelReview() }
                if self.store.activeOrderDraft != nil || self.store.orderInChange != nil {
                    await self.store.closeOrderWindow()
                }
                self.reloadFromStore()
            }
        }
        overlayRootView.onDiscardChange = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.store.discardOrderChange()
                self.reloadFromStore()
            }
        }
        overlayRootView.onOpenReview = { [weak self] in
            guard let self, var ticket = self.activeTicket else { return }
            guard ticket.commitAll() else {
                self.commitTicketMutation(ticket)
                return
            }
            self.commitTicketMutation(ticket)
            _ = self.store.openReview(of: ticket)
        }
        overlayRootView.onCancelReview = { [weak self] in
            self?.store.cancelReview()
        }
        overlayRootView.onConfirmReview = { [weak self] in
            guard let self else { return }
            let shown = self.overlayRootView.drawnReview
            Task { @MainActor in
                await self.store.confirmReview(shown: shown)
            }
        }
        overlayRootView.onReviewDrawn = { [weak self] shown in
            guard let self, !self.store.isLocked, let session = self.store.openedReview(), session.id == shown.sessionId else { return }
            session.noteDrawn(version: shown.contentVersion, isVisible: self.isReviewVisibleOnScreen)
        }
        overlayRootView.onDidLayout = { [weak self] in
            self?.repositionFloatingOverlaysIfNeeded()
        }
        overlayRootView.onSideKey = { [weak self] side in
            self?.mutateTicket { $0.chooseSide(side) }
        }
        overlayRootView.onKeyEvent = { [weak self] event in
            guard let self,
                  let keyInput = MainWindowController.convertKeyEvent(event, in: self.view.window) else {
                return false
            }
            // A held Return opens the review and stays there: only a new press can confirm.
            if event.isRepeatedKey, [36, 49, 76].contains(event.keyCode) { return true }
            self.overlayRootView.answer(event, in: self.store.keyAnswers) { await self.handleOrderWindowKey(keyInput) }
            return true
        }
    }

    private func repositionFloatingOverlaysIfNeeded() {
        guard overlayRootView.bounds.width > 0, overlayRootView.bounds.height > 0 else { return }
        if (isTypeMenuOpen && !typeMenuView.isHidden) || !conditionsPopover.isHidden || (isGoodTillDatePopoverOpen && !goodTillDatePopover.isHidden) {
            formView.layoutSubtreeIfNeeded()
        }
        if isTypeMenuOpen && !typeMenuView.isHidden {
            let anchor = formView.orderTypeAnchor(in: overlayRootView)
            typeMenuView.place(anchorRect: anchor, within: overlayRootView.bounds)
        }
        if !conditionsPopover.isHidden {
            let anchor = formView.conditionEditAnchor(in: overlayRootView)
            conditionsPopover.place(at: anchor, within: overlayRootView.bounds)
        }
        if isGoodTillDatePopoverOpen && !goodTillDatePopover.isHidden {
            let anchor = formView.goodTillDateAnchor(in: overlayRootView)
            goodTillDatePopover.place(at: anchor, within: overlayRootView.bounds)
        }
        if isChartIntervalMenuOpen && chartIntervalMenuOverlay.superview != nil {
            let anchor = overlayRootView.convert(leftColumnView.intervalButtonAnchorInSelf, from: leftColumnView)
            chartIntervalMenuOverlay.reposition(at: anchor, in: overlayRootView)
        }
    }

    // MARK: - Helpers

    private static func conditionPreviewSentence(
        editor: TicketConditionEditor,
        ticket: OrderTicketViewModel,
        localizer: Localizer
    ) -> String {
        let cleaned = editor.priceText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
        guard let threshold = Double(cleaned), threshold > 0,
              !editor.symbolText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ""
        }
        let spec = OrderConditionSpec(
            kind: .price,
            operator: editor.operator,
            symbol: editor.symbolText.uppercased(),
            threshold: threshold
        )
        let isCancel = (editor.kind == .cancelIf)
        let condWords = ticket.environment.phrases.condition(spec, isCancel: isCancel)
        return localizer.format(
            isCancel ? "ticket.condition.cancelIfPreview" : "ticket.condition.sendOnlyPreview",
            condWords
        )
    }
}

// MARK: - Full-Window Scrim + Centered `1060 × 706` Opaque Card (`Q-Peek.src.html` `.sheet.tw`)

@MainActor
private final class OrderWindowRootOverlayView: KeelGroundView, KeelThemeable, KeelChoiceSurface, NumberFormKeys {
    let cardSize: CGSize
    let leftColumnView: OrderLeftChartAndBookView
    let formView: OrderFormView
    let reviewView: OrderReviewView

    let clearButton: KeelButton
    /// Leaves the window, also out of the review; the draft is kept, as with Esc.
    let panelCloseButton: KeelPanelCloseButton
    /// Throws the change of a working order away; an order that is being written has no such button.
    let discardButton: KeelButton
    let reviewButton: KeelButton
    let reviewCancelButton: KeelButton
    let confirmButton: KeelButton
    private let confirmFace: ConfirmFaceView
    private let headerStripView = OrderStripPaintView()
    private let footerImpactStripView = OrderStripPaintView()
    private let footerSentenceStripView = OrderStripPaintView()

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            lastTicketLayoutKey = nil
            clearButton.theme = theme
            panelCloseButton.theme = theme
            discardButton.theme = theme
            reviewButton.theme = theme
            reviewCancelButton.theme = theme
            confirmButton.theme = theme
            confirmFace.theme = theme
            headerStripView.needsDisplay = true
            footerImpactStripView.needsDisplay = true
            footerSentenceStripView.needsDisplay = true
            needsLayout = true
            needsDisplay = true
        }
    }

    var onClear: (() -> Void)?
    var onCloseWindow: (() -> Void)?
    var onDiscardChange: (() -> Void)?
    var onOpenReview: (() -> Void)?
    var onCancelReview: (() -> Void)?
    var onConfirmReview: (() -> Void)?
    var onReviewDrawn: ((ShownReview) -> Void)?
    var onDidLayout: (() -> Void)?
    var onKeyEvent: ((NSEvent) -> Bool)?
    var onSideKey: ((OrderSide) -> Void)?

    private var isReviewMode: Bool = false
    private var pendingReview: ShownReview?
    fileprivate private(set) var drawnReview: ShownReview?
    private var isChange = false
    private var focusesPrice = false

    // Header state
    private var headerTitle: String = ""
    private var headerTitleTone: TradingTone = .neutral
    private var headerSubtitle: String = ""
    private var lastPriceText: String = ""
    private var changeOrSpotText: String = ""
    private var changeTone: TradingTone = .neutral
    private var bidTimesAskLabel: String = ""
    private var bidAskValueText: String = ""
    private var lastHelp: String = ""
    private var sizesHelp: String = ""
    private var headerMarks: [TicketMark] = []
    private var modeTagText: String = ""
    private var isLiveAccount: Bool = false
    private var isDemoAccount = false
    private var accountText: String = ""

    // Footer impact & sentence state
    private var impactTitle: String = ""
    private var impactCells: [TicketImpactCell] = []
    private var impactChanges: [OrderChangeRow] = []
    private var impactEmptyText: String = ""
    private var showsImpactRow: Bool = true
    private var footerSentenceText: String = ""
    private var footerSentenceIsError: Bool = false
    private var reviewLeadingHintText: String = ""
    private var reviewStatusText: String = ""

    init(
        cardSize: CGSize,
        leftColumnView: OrderLeftChartAndBookView,
        formView: OrderFormView,
        reviewView: OrderReviewView,
        typeMenuView: OrderTypeMenuView,
        conditionsPopover: OrderConditionsPopover,
        goodTillDatePopover: OrderGoodTillDatePopover,
        theme: KeelTheme
    ) {
        self.cardSize = cardSize
        self.leftColumnView = leftColumnView
        self.formView = formView
        self.reviewView = reviewView
        self.theme = theme

        self.clearButton = KeelButton(title: "", role: .standard, size: .medium, theme: theme)
        self.panelCloseButton = KeelPanelCloseButton(spokenTitle: "", theme: theme)
        self.discardButton = KeelButton(title: "", role: .standard, size: .medium, theme: theme)
        self.reviewButton = KeelButton(title: "", role: .primary, size: .medium, theme: theme)
        self.reviewCancelButton = KeelButton(title: "", role: .standard, size: .largeCapsule, theme: theme)
        self.confirmButton = KeelButton(title: "", role: .primary, size: .largeCapsule, theme: theme)

        self.confirmFace = ConfirmFaceView(theme: theme)

        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)

        headerStripView.onDraw = { [weak self] _ in
            guard let self, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let card = self.sheetCardFrame
            let head = CGRect(x: card.minX, y: card.minY, width: card.width, height: Self.headerHeight)
            let strip = self.headerStripView.frame
            ctx.saveGState()
            ctx.translateBy(x: -strip.minX, y: -strip.minY)
            self.drawHeader(in: head)
            ctx.restoreGState()
        }
        footerImpactStripView.onDraw = { [weak self] _ in
            guard let self, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let card = self.sheetCardFrame
            let footerH = self.footHeight
            let foot = CGRect(x: card.minX, y: card.maxY - footerH, width: card.width, height: footerH)
            let strip = self.footerImpactStripView.frame
            ctx.saveGState()
            ctx.translateBy(x: -strip.minX, y: -strip.minY)
            self.drawFooterImpact(in: foot)
            ctx.restoreGState()
        }
        footerSentenceStripView.onDraw = { [weak self] _ in
            guard let self, let ctx = NSGraphicsContext.current?.cgContext else { return }
            let card = self.sheetCardFrame
            let footerH = self.footHeight
            let foot = CGRect(x: card.minX, y: card.maxY - footerH, width: card.width, height: footerH)
            let strip = self.footerSentenceStripView.frame
            ctx.saveGState()
            ctx.translateBy(x: -strip.minX, y: -strip.minY)
            self.drawFooterSentence(in: foot)
            ctx.restoreGState()
        }
        addSubview(headerStripView)
        addSubview(footerImpactStripView)
        addSubview(footerSentenceStripView)
        addSubview(leftColumnView)
        addSubview(formView)
        addSubview(reviewView)
        addSubview(clearButton)
        addSubview(panelCloseButton)
        addSubview(discardButton)
        addSubview(reviewButton)
        addSubview(reviewCancelButton)
        addSubview(confirmButton)
        addSubview(confirmFace)

        // Unclipped floating glass menus & popovers sit above every sheet control
        typeMenuView.isHidden = true
        conditionsPopover.isHidden = true
        goodTillDatePopover.isHidden = true
        addSubview(typeMenuView)
        addSubview(conditionsPopover)
        addSubview(goodTillDatePopover)

        // The form begins in its first field, the quantity, and that of a change (or `Enter a Price…`) in the price. The review has none: Return and Esc are heard by the window itself.
        takesKeyboard(first: { [weak self] in self.flatMap { ($0.isChange || $0.focusesPrice) ? $0.formView.priceField : nil } })
        reviewView.takesKeyboardAsPage { [weak self] in self }
        typeMenuView.takesKeyboard(first: { [weak typeMenuView] in typeMenuView })

        clearButton.onAction = { [weak self] in self?.onClear?() }
        panelCloseButton.onClose = { [weak self] in self?.onCloseWindow?() }
        discardButton.onAction = { [weak self] in self?.onDiscardChange?() }
        reviewButton.onAction = { [weak self] in self?.onOpenReview?() }
        reviewCancelButton.onAction = { [weak self] in self?.onCancelReview?() }
        confirmButton.onAction = { [weak self] in self?.onConfirmReview?() }
        reviewView.onDidDraw = { [weak self] in self?.noteReviewDidDraw() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    var sheetCardFrame: CGRect {
        let w = min(cardSize.width, max(640, bounds.width - 24))
        let h = min(cardSize.height, max(460, bounds.height - 24))
        return CGRect(
            x: ((bounds.width - w) * 0.5).rounded(),
            y: ((bounds.height - h) * 0.5).rounded(),
            width: w,
            height: h
        )
    }

    func resetPriceFocus() {
        isChange = false
        focusesPrice = false
    }

    /// Flushes layout and paints dirty strips and `reviewView` synchronously without forcing an extra whole-card redraw (`A188`).
    func displayReviewNowIfNeeded() {
        layoutSubtreeIfNeeded()
        if needsDisplay { displayIfNeeded() }
        if headerStripView.needsDisplay { headerStripView.display() }
        if !footerImpactStripView.isHidden, footerImpactStripView.needsDisplay { footerImpactStripView.display() }
        if footerSentenceStripView.needsDisplay { footerSentenceStripView.display() }
        reviewView.displayNowIfNeeded()
    }

    private func noteReviewDidDraw() {
        guard isReviewMode, let pending = pendingReview,
              !isHiddenOrHasHiddenAncestor,
              let window, window.isVisible, !window.isMiniaturized,
              bounds.width > 0, bounds.height > 0 else { return }
        drawnReview = pending
        onReviewDrawn?(pending)
    }

    /// Clears review-only state when returning to the order form (`A188`).
    /// Pass `hidingReviewView: false` when `configureForTicket` will hide `reviewView` last so keyboard focus returns to the form.
    func clearReviewState(hidingReviewView: Bool = true) {
        pendingReview = nil
        drawnReview = nil
        spokenReview = nil
        reviewView.clear()
        if hidingReviewView {
            reviewView.isHidden = true
        }
        reviewCancelButton.isHidden = true
        reviewCancelButton.title = ""
        confirmButton.isHidden = true
        confirmButton.isEnabled = false
        confirmButton.title = ""
        confirmFace.isHidden = true
        reviewLeadingHintText = ""
        reviewStatusText = ""
    }

    /// Drops all drawn content when the sheet hides, locks, ends, or changes account so nothing old can reappear (`A188`).
    func clearContent() {
        clearReviewState()
        isReviewMode = false
        resetPriceFocus()
        headerTitle = ""
        headerTitleTone = .neutral
        headerSubtitle = ""
        lastPriceText = ""
        changeOrSpotText = ""
        changeTone = .neutral
        bidTimesAskLabel = ""
        bidAskValueText = ""
        lastHelp = ""
        sizesHelp = ""
        headerMarks = []
        modeTagText = ""
        isLiveAccount = false
        isDemoAccount = false
        accountText = ""
        showsImpactRow = false
        impactTitle = ""
        impactCells = []
        impactChanges = []
        impactEmptyText = ""
        footerSentenceText = ""
        footerSentenceIsError = false
        clearButton.isHidden = true
        discardButton.isHidden = true
        reviewButton.isHidden = true
        formView.isHidden = true
        setAccessibilityLabel(nil)
        setAccessibilityValue(nil)
        lastTicketLayoutKey = nil
        strips = nil
        leftColumnView.clear()
    }

    // MARK: - Form vs Review Configuration

    func configureForTicket(ticket: OrderTicketViewModel, localizer: Localizer, focusesPrice: Bool = false) {
        let wantsPriceFocus = focusesPrice
        isReviewMode = false
        isChange = ticket.isModifying
        self.focusesPrice = focusesPrice
        spokenReview = nil
        formView.isHidden = false

        let head = ticket.header
        headerTitle = head.title
        if ticket.isModifying {
            headerTitleTone = .neutral
            let stockName = ticket.environment.conditionContracts.first { $0.symbol == ticket.draft.contract.symbol }?.name ?? head.companyName
            headerSubtitle = stockName.isEmpty
                ? ticket.draft.contract.symbol
                : "\(ticket.draft.contract.symbol) \u{00B7} \(stockName)"
        } else {
            headerTitleTone = (ticket.draft.side == .buy) ? .up : .down
            headerSubtitle = ticket.isOption ? (head.optionFigures ?? head.companyName) : head.companyName
        }

        lastPriceText = head.lastText
        if ticket.isOption {
            let sym = ticket.draft.contract.symbol
            let stockPrice = ticket.environment.conditionQuotes.values.first { $0.symbol == sym }?.last
            changeOrSpotText = "\(sym) \(KeelFormat.price(stockPrice))"
            changeTone = .neutral
        } else {
            changeOrSpotText = head.changeText
            changeTone = head.changeTone
        }

        bidTimesAskLabel = localizer.string("ticket.ui.bidTimesAsk")
        bidAskValueText = head.bidAskText
        tellQuoteHelp(ticket.environment.quote, localizer: localizer)
        headerMarks = head.marks
        modeTagText = head.modeTag
        isLiveAccount = head.isLive
        isDemoAccount = ticket.environment.isDemo
        accountText = head.accountText
        setAccessibilityLabel(headerTitle)

        let foot = ticket.footer
        showsImpactRow = true
        impactTitle = foot.title
        impactCells = foot.cells
        impactChanges = foot.changes
        impactEmptyText = foot.emptyText

        // That nothing was changed yet stands above already; the order as it works is said here.
        if let blocking = foot.reviewDisabledReason, !blocking.isEmpty, blocking != foot.emptyText {
            footerSentenceText = foot.isReasonAtField ? "" : blocking
            footerSentenceIsError = true
        } else {
            footerSentenceText = foot.sentence
            footerSentenceIsError = false
        }

        clearButton.isHidden = foot.clearTitle == nil
        clearButton.title = foot.clearTitle ?? ""
        clearButton.customToolTip = localizer.string("ticket.tip.clear")

        panelCloseButton.spokenTitle = localizer.string("panel.close")
        panelCloseButton.isEnabled = true
        discardButton.isHidden = foot.discardTitle == nil
        discardButton.title = foot.discardTitle ?? ""
        discardButton.customToolTip = localizer.string("ticket.tip.discardChange")

        reviewButton.isHidden = false
        reviewButton.title = foot.reviewTitle
        reviewButton.isEnabled = (foot.reviewDisabledReason == nil)
        reviewButton.disabledReason = foot.reviewDisabledReason
        reviewButton.customToolTip = localizer.string(ticket.isModifying ? "ticket.tip.reviewChange" : "ticket.tip.review")

        reviewCancelButton.isHidden = true
        confirmButton.isHidden = true
        confirmFace.isHidden = true
        speakHead(and: footerSentenceText)
        // Last, when the fields and the buttons of the form are back: the one with the keyboard before the review gets it again.
        reviewView.isHidden = true
        if wantsPriceFocus {
            formView.priceField?.takeKeyboard()
        }

        let card = sheetCardFrame
        let nextImpactLayout = ImpactLayout(
            cells: showsImpactRow ? impactCells : [], width: max(0, card.width - 40 - resolvedImpactTitleWidth)
        )
        let nextLayoutKey = TicketLayoutKey(
            size: bounds.size,
            isReviewMode: false,
            showsImpactRow: showsImpactRow,
            impactExtraHeight: nextImpactLayout.extraHeight,
            clearHidden: clearButton.isHidden,
            clearTitle: clearButton.title,
            discardHidden: discardButton.isHidden,
            discardTitle: discardButton.title,
            reviewHidden: reviewButton.isHidden,
            reviewTitle: reviewButton.title
        )
        if bounds.width > 0, bounds.height > 0, nextLayoutKey == lastTicketLayoutKey {
            impactLayout = nextImpactLayout
            let footerH = footHeight
            drawsWhatChanged(
                head: CGRect(x: card.minX, y: card.minY, width: card.width, height: Self.headerHeight),
                foot: CGRect(x: card.minX, y: card.maxY - footerH, width: card.width, height: footerH)
            )
        } else {
            needsLayout = true  // which also draws what changed
        }
    }

    private struct TicketLayoutKey: Equatable {
        let size: CGSize
        let isReviewMode: Bool
        let showsImpactRow: Bool
        let impactExtraHeight: CGFloat
        let clearHidden: Bool
        let clearTitle: String
        let discardHidden: Bool
        let discardTitle: String
        let reviewHidden: Bool
        let reviewTitle: String
    }
    private var lastTicketLayoutKey: TicketLayoutKey?

    private func tellQuoteHelp(_ quote: Quote?, localizer: Localizer) {
        lastHelp = localizer.string("ticket.tip.last")
        sizesHelp = quote.flatMap { quote in
            guard let bid = quote.bidSize, let ask = quote.askSize else { return nil }
            return localizer.format("ticket.tip.sizes", KeelFormat.quantity(bid), KeelFormat.quantity(ask))
        } ?? ""
    }

    func configureForReview(review: OrderReviewViewModel, shown: ShownReview, store: KeelStore, localizer: Localizer) {
        let isDifferentSession = pendingReview?.sessionId != shown.sessionId
        pendingReview = shown
        if isDifferentSession {
            drawnReview = nil
            headerStripView.needsDisplay = true
            footerSentenceStripView.needsDisplay = true
        }
        isReviewMode = true
        focusesPrice = false
        // In this order the review still sees which field had the keyboard, and gives it back on Cancel.
        reviewView.isHidden = false
        formView.isHidden = true

        let env = review.environment
        let contract = env.contract
        let phrases = env.phrases
        let stockName = store.equityOrIndexContract(forSymbol: contract.symbol)?.name ?? contract.name ?? ""

        headerTitle = review.title
        headerTitleTone = .neutral
        headerSubtitle = stockName.isEmpty ? contract.symbol : "\(contract.symbol) \u{00B7} \(stockName)"

        // The order was reviewed at the prices of its opening; the head shows the market of now.
        let quote = store.quote(for: contract) ?? env.quote
        let comboMarket = store.comboMarket(of: review.combo?.draft)
        lastPriceText = comboMarket.map { "\(localizer.string("ticket.word.mid")) \(KeelFormat.decimal($0.mid, decimals: 2))" }
            ?? (contract.kind == .option ? quote?.last : quote?.shownPrice).map(phrases.price) ?? KeelFormat.emDash
        if comboMarket != nil {
            changeOrSpotText = "\(contract.symbol) \(KeelFormat.price(quote?.last))"
            changeTone = .neutral
        } else if contract.kind == .option {
            let sym = contract.symbol
            let stockPrice = store.equityOrIndexContract(forSymbol: sym).flatMap { store.quote(for: $0)?.last }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            changeOrSpotText = "\(sym) \(KeelFormat.price(stockPrice))"
            changeTone = .neutral
        } else {
            // Without a trade today the close stands with its name, as in the form (`A116`).
            var chgText = localizer.closeInPlaceOfChange(quote) ?? ""
            if let chg = quote?.change {
                chgText = KeelFormat.signed(chg)
                if let pct = quote?.changePercent {
                    chgText += " (\(KeelFormat.percent(pct)))"
                }
            }
            changeOrSpotText = chgText
            let c = quote?.change ?? 0
            changeTone = c > 0 ? .up : (c < 0 ? .down : .neutral)
        }

        bidTimesAskLabel = localizer.string("ticket.ui.bidTimesAsk")
        bidAskValueText = "\(quote?.bid.map(phrases.price) ?? KeelFormat.emDash) \u{00D7} \(quote?.ask.map(phrases.price) ?? KeelFormat.emDash)"
        if let comboMarket {
            bidAskValueText = "\(KeelFormat.decimal(comboMarket.bid, decimals: 2)) \u{00D7} \(KeelFormat.decimal(comboMarket.ask, decimals: 2))"
        }
        tellQuoteHelp(comboMarket == nil ? quote : nil, localizer: localizer)
        // Of now, as the prices beside them, and not of the moment the review was opened.
        headerMarks = store.priceMarks(
            standing: comboMarket.map(\.standing) ?? quote?.standstill,
            isDelayed: comboMarket?.isDelayed ?? (quote?.feedKind.isDelayed == true), of: contract
        )
        // The options of a strategy have the hours, not their stock.
        if let leg = comboMarket?.legs.first(where: { $0.contract.kind == .option })?.contract, let closed = store.closedOptionMark(of: leg),
           !headerMarks.contains(closed) {
            headerMarks.append(closed)
        }
        modeTagText = review.modeTag
        isLiveAccount = review.isLive
        isDemoAccount = review.isDemo
        accountText = review.accountText
        setAccessibilityLabel(headerTitle)

        if let ticketFoot = review.ticket?.footer,
           (!ticketFoot.cells.isEmpty || !ticketFoot.changes.isEmpty) {
            showsImpactRow = true
            impactTitle = ticketFoot.title
            impactCells = review.impactCells
            impactChanges = ticketFoot.changes
            impactEmptyText = ticketFoot.emptyText
        } else {
            showsImpactRow = false
            impactTitle = ""
            impactCells = []
            impactChanges = []
            impactEmptyText = ""
        }

        clearButton.isHidden = true
        panelCloseButton.spokenTitle = localizer.string("panel.close")
        discardButton.isHidden = true
        reviewButton.isHidden = true

        let rFoot = review.footer
        reviewLeadingHintText = (review.kind == .combo) ? localizer.string("ticket.ui.comboBuiltInBuilder") : ""
        reviewStatusText = rFoot.statusText

        reviewCancelButton.isHidden = false
        reviewCancelButton.title = rFoot.cancelTitle
        reviewCancelButton.isEnabled = rFoot.isCancelEnabled
        reviewCancelButton.customToolTip = localizer.string("ticket.tip.reviewCancel")
        panelCloseButton.isEnabled = rFoot.isCancelEnabled

        confirmButton.isHidden = false
        confirmButton.title = rFoot.confirmTitle
        confirmButton.role = rFoot.isLive ? .standard : .primary
        confirmButton.glass = rFoot.isLive ? .none : .tinted
        confirmButton.isEnabled = rFoot.isConfirmEnabled
        confirmButton.customToolTip = rFoot.confirmHelp
        confirmButton.disabledReason = rFoot.statusText.isEmpty ? nil : rFoot.statusText

        confirmFace.isHidden = false
        confirmFace.show(
            liveTitle: rFoot.isLive ? rFoot.confirmTitle : nil,
            isEnabled: rFoot.isConfirmEnabled,
            armedShare: review.arming.previewPhase == .refused
                ? 1 : review.arming.elapsedSeconds / ReviewArmingState.requiredArmingDelaySeconds
        )
        speak(review)

        lastTicketLayoutKey = nil
        needsLayout = true  // which also draws what changed
        if drawnReview != shown {
            reviewView.needsDisplay = true
        }
    }

    /// The head and the sentence at the foot are drawn, so VoiceOver reads them as the value of the window.
    private func speakHead(and foot: String, lines: [String] = []) {
        let head = [headerSubtitle, lastPriceText, changeOrSpotText, "\(bidTimesAskLabel) \(bidAskValueText)"] + headerMarks.map(\.help) + [modeTagText, accountText]
        setAccessibilityValue((head + lines + [foot]).filter { !$0.isEmpty }.spokenList())
    }

    /// The review is read when it opens, from the lines that it draws. What comes later, such as the figures of IBKR's preview, is
    /// said as it comes.
    private func speak(_ review: OrderReviewViewModel) {
        let speech = review.speech
        speakHead(and: reviewStatusText, lines: speech.lines)
        let earlier = spokenReview
        spokenReview = speech
        guard let earlier else { return }
        let news = speech.news(since: earlier)
        guard !news.isEmpty else { return }
        announce(news.joined(separator: ". "))
    }

    /// What was read of the review that is open; nil while none is.
    private var spokenReview: OrderReviewSpeech?
    /// Said by VoiceOver without moving it; a test listens here.
    lazy var announce: (String) -> Void = { [weak self] text in
        guard let window = self?.window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    /// The next review is read from the start.
    func forgetSpokenReview() { spokenReview = nil }

    // MARK: - Layout & Event Interception

    private static let impactTitleMinWidth: CGFloat = 62
    private static let footerHeight: CGFloat = 112
    private static let headerHeight: CGFloat = KeelPanelCloseButton.headHeight
    private var impactLayout = ImpactLayout(cells: [], width: 0)
    /// Width reserved for the `"If it fills"` / `"Change"` caption on the left of the footer.
    private var resolvedImpactTitleWidth: CGFloat {
        let measured = KeelTypography.measureSingleLine(
            impactTitle,
            font: KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        ).width.rounded(.up)
        return max(Self.impactTitleMinWidth, measured + 12)
    }
    /// A review without figures of what comes after the fill has the buttons only: the room goes to its table (`PRF-strategies-10`, A122).
    private var footHeight: CGFloat { isReviewMode && !showsImpactRow ? 56 : Self.footerHeight + impactLayout.extraHeight }

    /// What stood in the head and at the foot when they were drawn last.
    private struct Strips {
        let head: CGRect, foot: CGRect
        let headContent: [AnyHashable], impactContent: [AnyHashable], sentenceContent: [AnyHashable]
    }
    private var strips: Strips?
    /// How often all of the card was drawn, its shadow included.
    fileprivate private(set) var timesDrawnWhole = 0

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        headerStripView.needsDisplay = true
        footerImpactStripView.needsDisplay = true
        footerSentenceStripView.needsDisplay = true
    }

    /// Every key and every price comes through here: only a strip that changed is drawn again,
    /// and each strip sits strictly outside every Liquid Glass button so quote ticks never force
    /// glass backdrop re-blurring (`A138`).
    private func drawsWhatChanged(head: CGRect, foot: CGRect) {
        let now = Strips(
            head: head, foot: foot,
            headContent: [
                headerTitle, headerTitleTone, headerSubtitle, lastPriceText, changeOrSpotText, changeTone, bidTimesAskLabel, bidAskValueText,
                headerMarks, modeTagText, isLiveAccount, isDemoAccount, accountText, sizesHelp,
            ],
            impactContent: [
                showsImpactRow, impactTitle, impactCells, impactChanges, impactEmptyText,
            ],
            sentenceContent: [
                isReviewMode, footerSentenceText, footerSentenceIsError, reviewLeadingHintText, reviewStatusText,
            ] + [clearButton, discardButton, reviewButton, reviewCancelButton, confirmButton].map { NSStringFromRect($0.frame) as AnyHashable }
        )
        let last = strips
        strips = now

        let headMinX = floor(headerTitleLeadingX)
        let headRect = CGRect(
            x: headMinX, y: head.minY, width: max(0, head.maxX - headMinX), height: max(0, head.height - 1)
        ).integral
        let impactRect = showsImpactRow
            ? CGRect(x: foot.minX, y: foot.minY + 1, width: foot.width, height: max(0, foot.height - 57)).integral
            : .zero
        let sentenceRect: CGRect
        if !isReviewMode {
            let leftEdge = ([clearButton, discardButton].filter { !$0.isHidden }.map(\.frame.maxX).max() ?? foot.minX) + 16
            let rightEdge = reviewButton.frame.minX - 16
            sentenceRect = CGRect(
                x: floor(leftEdge), y: foot.maxY - 56, width: max(0, ceil(rightEdge) - floor(leftEdge)), height: 56
            ).integral
        } else {
            let leadX = foot.minX + 20
            let leadMaxX = reviewCancelButton.frame.minX - 16
            sentenceRect = CGRect(
                x: floor(leadX), y: foot.maxY - 56, width: max(0, ceil(leadMaxX) - floor(leadX)), height: 56
            ).integral
        }

        if headerStripView.frame != headRect {
            headerStripView.frame = headRect
            headerStripView.needsDisplay = true
        }
        if footerImpactStripView.isHidden != !showsImpactRow {
            footerImpactStripView.isHidden = !showsImpactRow
        }
        if footerImpactStripView.frame != impactRect {
            footerImpactStripView.frame = impactRect
            footerImpactStripView.needsDisplay = true
        }
        if footerSentenceStripView.frame != sentenceRect {
            footerSentenceStripView.frame = sentenceRect
            footerSentenceStripView.needsDisplay = true
        }
        guard let last, last.head == head, last.foot == foot else {
            headerStripView.needsDisplay = true
            footerImpactStripView.needsDisplay = true
            footerSentenceStripView.needsDisplay = true
            needsDisplay = true
            return
        }
        if last.headContent != now.headContent { headerStripView.needsDisplay = true }
        if showsImpactRow, last.impactContent != now.impactContent { footerImpactStripView.needsDisplay = true }
        if last.sentenceContent != now.sentenceContent { footerSentenceStripView.needsDisplay = true }
    }

    override func layout() {
        super.layout()
        let card = sheetCardFrame
        let headerH = Self.headerHeight
        impactLayout = ImpactLayout(
            cells: showsImpactRow ? impactCells : [], width: max(0, card.width - 40 - resolvedImpactTitleWidth)
        )
        let footerH = footHeight
        let bodyY = card.minY + headerH
        let bodyH = max(0, card.height - headerH - footerH)
        let leftW = min(OrderLeftChartAndBookView.columnWidth, floor(card.width * 0.44))
        let rightW = max(0, card.width - leftW)

        let leftFrame = CGRect(x: card.minX, y: bodyY, width: leftW, height: bodyH)
        if leftColumnView.frame != leftFrame { leftColumnView.frame = leftFrame }
        let rightFrame = CGRect(x: card.minX + leftW, y: bodyY, width: rightW, height: bodyH)
        if formView.frame != rightFrame { formView.frame = rightFrame }
        if reviewView.frame != rightFrame { reviewView.frame = rightFrame }

        panelCloseButton.placeInHead(origin: card.origin)

        let actionsCenterY = card.maxY - 28
        func place(_ button: KeelButton, width: CGFloat, fromLeading leading: CGFloat) {
            let height = button.controlSize.height
            let nextFrame = CGRect(
                x: card.minX + leading, y: actionsCenterY - height * 0.5, width: width, height: height
            )
            if button.frame != nextFrame { button.frame = nextFrame }
        }
        if !isReviewMode {
            var leading: CGFloat = 20
            for button in [clearButton, discardButton] where !button.isHidden {
                let width = button.intrinsicContentSize.width
                place(button, width: width, fromLeading: leading)
                leading += width + 8
            }
            let width = max(104, reviewButton.intrinsicContentSize.width)
            place(reviewButton, width: width, fromLeading: card.width - 20 - width)
            lastTicketLayoutKey = TicketLayoutKey(
                size: bounds.size,
                isReviewMode: false,
                showsImpactRow: showsImpactRow,
                impactExtraHeight: impactLayout.extraHeight,
                clearHidden: clearButton.isHidden,
                clearTitle: clearButton.title,
                discardHidden: discardButton.isHidden,
                discardTitle: discardButton.title,
                reviewHidden: reviewButton.isHidden,
                reviewTitle: reviewButton.title
            )
        } else {
            let confirmW = max(96, confirmButton.intrinsicContentSize.width)
            let cancelW = reviewCancelButton.intrinsicContentSize.width
            place(confirmButton, width: confirmW, fromLeading: card.width - 20 - confirmW)
            place(reviewCancelButton, width: cancelW, fromLeading: card.width - 28 - confirmW - cancelW)
            if confirmFace.frame != confirmButton.frame { confirmFace.frame = confirmButton.frame }
            lastTicketLayoutKey = nil
        }
        drawsWhatChanged(
            head: CGRect(x: card.minX, y: card.minY, width: card.width, height: headerH),
            foot: CGRect(x: card.minX, y: card.maxY - footerH, width: card.width, height: footerH)
        )
        onDidLayout?()
    }

    override func mouseDown(with event: NSEvent) {
        // Modal scrim swallows stray clicks outside the card (`GLASS-KIT.md` R4: clicking scrim never dismisses the Order Window).
    }

    /// The window opens with the keyboard in the quantity, and `B` and `S` choose the side all the same.
    func takeFromField(_ key: KeyInputEvent) -> Bool {
        guard !isReviewMode, (window?.firstResponder as? NSView)?.isDescendant(of: formView) == true,
              case .character(let letter) = key.key, let side = ["B": OrderSide.buy, "S": .sell][letter.uppercased()] else { return false }
        onSideKey?(side)
        return true
    }

    override func keyDown(with event: NSEvent) {
        // Tab is the window's: it goes to the next control.
        if event.keyCode != 48, onKeyEvent?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Core Graphics Card, Header, & Footer Rendering

    /// The window behind the card is dimmed.
    override var ground: NSColor { theme.scrim }
    override var paintedParts: [CGRect] { [KeelLayerCard.reach(of: sheetCardFrame)] }

    override func paint(_ dirtyRect: CGRect) {
        // Centered `1060 × 706` opaque Graphite sheet card (`theme.panel`, never glass per `LIQUID-GLASS-RULES.md`).
        // Static hairlines paint on the card backdrop while dynamic header and footer text paint in non-overlapping
        // strip subviews clear of every Liquid Glass control (`A138`).
        let card = sheetCardFrame
        if dirtyRect.contains(KeelLayerCard.reach(of: card).intersection(bounds)) { timesDrawnWhole += 1 }
        KeelLayerCard.draw(card, radius: KeelMetrics.sheetCornerRadius, theme: theme)
        theme.separator.setFill()
        CGRect(x: card.minX, y: card.minY + Self.headerHeight - 0.5, width: card.width, height: 0.5).fill()
        CGRect(x: card.minX, y: card.maxY - footHeight, width: card.width, height: 0.5).fill()
    }

    var headerTitleLeadingX: CGFloat {
        panelCloseButton.frame.midX + KeelPanelCloseButton.discSize / 2 + 10
    }

    private func drawHeader(in rect: CGRect) {
        let padX: CGFloat = 20

        headTips = []

        // Trailing `PAPER` / `LIVE` tag + `Account DU0000000`
        let acctFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let acctW = KeelTypography.measureSingleLine(accountText, font: acctFont).width
        let modeModel = KeelTagModel(text: modeTagText, tone: isLiveAccount ? .danger : isDemoAccount ? .neutral : .warning, isCompact: false)
        let modeSize = KeelTagView.measuredSize(for: modeModel)

        let trailingTotalW = modeSize.width + 8 + acctW
        let acctX = rect.maxX - padX - acctW
        KeelTypography.drawSingleLine(
            accountText,
            in: CGRect(x: acctX, y: rect.minY, width: acctW + 2, height: rect.height),
            font: acctFont,
            color: theme.muted,
            alignment: .left
        )
        KeelTagView.draw(
            model: modeModel,
            in: CGRect(x: acctX - 8 - modeSize.width, y: rect.midY - modeSize.height * 0.5, width: modeSize.width, height: modeSize.height),
            theme: theme
        )

        // Leading title + subtitle + vertical divider + live quote cluster
        let maxLeadX = rect.maxX - padX - trailingTotalW - 16
        let titleFont = KeelTypography.font(.title2, tabularDigits: false)
        let titleColor: NSColor
        switch headerTitleTone {
        case .up: titleColor = theme.riseFill
        case .down: titleColor = theme.fallFill
        case .neutral: titleColor = theme.text
        }

        let lastWordFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let lastFigFont = KeelTypography.figures(ofSize: 15, weight: .semibold)
        let chgWordFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let chgFigFont = KeelTypography.figures(ofSize: 13, weight: .regular)
        let baLabelFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let baValFont = KeelTypography.figures(ofSize: 13, weight: .regular)

        func splitWordPrefixAndFigure(_ text: String) -> (wordPrefix: String?, figure: String) {
            guard let space = text.firstIndex(of: " ") else {
                let hasDigit = text.contains(where: \.isNumber)
                return hasDigit ? (nil, text) : (text, "")
            }
            let head = String(text[..<space])
            let tail = String(text[text.index(after: space)...])
            if head.contains(where: \.isLetter), !head.contains(where: \.isNumber), tail.contains(where: \.isNumber) {
                return (head, tail)
            }
            let hasDigit = text.contains(where: \.isNumber)
            return hasDigit ? (nil, text) : (text, "")
        }

        func measureMixed(_ text: String, wordFont: NSFont, figFont: NSFont) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            let split = splitWordPrefixAndFigure(text)
            var w: CGFloat = 0
            if let prefix = split.wordPrefix, !prefix.isEmpty {
                w += KeelTypography.measureSingleLine(prefix, font: wordFont).width
                if !split.figure.isEmpty { w += 4 }
            }
            if !split.figure.isEmpty {
                w += KeelTypography.measureSingleLine(split.figure, font: figFont).width
            }
            return ceil(w)
        }

        func drawMixed(_ text: String, at startX: CGFloat, in rect: CGRect, wordFont: NSFont, figFont: NSFont, color: NSColor) -> CGFloat {
            let split = splitWordPrefixAndFigure(text)
            var x = startX
            if let prefix = split.wordPrefix, !prefix.isEmpty {
                let pw = KeelTypography.measureSingleLine(prefix, font: wordFont).width
                KeelTypography.drawSingleLine(
                    prefix,
                    in: CGRect(x: x, y: rect.minY, width: pw + 2, height: rect.height),
                    font: wordFont,
                    color: color,
                    alignment: .left
                )
                x += pw + (split.figure.isEmpty ? 0 : 4)
            }
            if !split.figure.isEmpty {
                let fw = KeelTypography.measureSingleLine(split.figure, font: figFont).width
                KeelTypography.drawSingleLine(
                    split.figure,
                    in: CGRect(x: x, y: rect.minY, width: fw + 2, height: rect.height),
                    font: figFont,
                    color: color,
                    alignment: .left
                )
                x += fw
            }
            return x - startX
        }

        // Measure marks first so `Delayed` / `Frozen` keep their place before less important pieces when room is short (`A231`).
        let measuredMarks: [(mark: TicketMark, model: KeelTagModel, size: CGSize)] = headerMarks.map { mark in
            let model = KeelTagModel(text: mark.title, tone: .warning, isCompact: true)
            return (mark, model, KeelTagView.measuredSize(for: model))
        }
        let marksTotalW: CGFloat = measuredMarks.isEmpty ? 0
            : measuredMarks.reduce(CGFloat(0)) { $0 + $1.size.width } + CGFloat(max(0, measuredMarks.count - 1)) * 6
        let contentMaxX = maxLeadX - marksTotalW
        let markTailGap: CGFloat = measuredMarks.isEmpty ? 0 : 8

        let lastW = measureMixed(lastPriceText, wordFont: lastWordFont, figFont: lastFigFont)
        let chgW = measureMixed(changeOrSpotText, wordFont: chgWordFont, figFont: chgFigFont)
        let baLblW = KeelTypography.measureSingleLine(bidTimesAskLabel, font: baLabelFont).width
        let baValW = KeelTypography.measureSingleLine(bidAskValueText, font: baValFont).width
        let minQuoteW = 12 + lastW + (chgW > 0 ? 8 + chgW : 0) + markTailGap

        var cursorX = headerTitleLeadingX
        let measuredTitleW = KeelTypography.measureSingleLine(headerTitle, font: titleFont).width
        // Without marks the title keeps its old floor of 80; with them it gives way down to 40, so that the marks keep their place.
        let titleFloor: CGFloat = measuredMarks.isEmpty ? 80 : max(40, min(80, contentMaxX - cursorX - 10))
        let titleW = min(max(titleFloor, contentMaxX - cursorX - minQuoteW - 12), min(420, measuredTitleW))
        KeelTypography.drawSingleLine(
            headerTitle,
            in: CGRect(x: cursorX, y: rect.minY, width: titleW + 2, height: rect.height),
            font: titleFont,
            color: titleColor,
            alignment: .left
        )
        cursorX += titleW + 10

        let subFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let measuredSubW = KeelTypography.measureSingleLine(headerSubtitle, font: subFont).width
        if !headerSubtitle.isEmpty, cursorX + measuredSubW + 10 + minQuoteW <= contentMaxX {
            KeelTypography.drawSingleLine(
                headerSubtitle,
                in: CGRect(x: cursorX, y: rect.minY, width: measuredSubW + 2, height: rect.height),
                font: subFont,
                color: theme.muted,
                alignment: .left
            )
            headTips.append((CGRect(x: cursorX, y: rect.midY - 10, width: measuredSubW, height: 20), headerSubtitle))
            cursorX += measuredSubW + 10
        }

        // The quotes stand behind a line when room remains beside the title and status marks.
        if cursorX + 12 + lastW + markTailGap <= contentMaxX {
            theme.separator.setFill()
            CGRect(x: cursorX, y: rect.midY - 10, width: 0.5, height: 20).fill()
            cursorX += 12

            let drawnW = drawMixed(lastPriceText, at: cursorX, in: rect, wordFont: lastWordFont, figFont: lastFigFont, color: theme.text)
            headTips.append((CGRect(x: cursorX, y: rect.midY - 10, width: drawnW, height: 20), lastHelp))
            cursorX += drawnW + 8

            if !changeOrSpotText.isEmpty, cursorX + chgW + markTailGap <= contentMaxX {
                let chgColor: NSColor
                switch changeTone {
                case .up: chgColor = theme.rise
                case .down: chgColor = theme.fall
                case .neutral: chgColor = theme.muted
                }
                let drawnW = drawMixed(changeOrSpotText, at: cursorX, in: rect, wordFont: chgWordFont, figFont: chgFigFont, color: chgColor)
                cursorX += drawnW + 8
            }

            if cursorX + baLblW + 8 + baValW + markTailGap <= contentMaxX {
                KeelTypography.drawSingleLine(
                    bidTimesAskLabel,
                    in: CGRect(x: cursorX, y: rect.minY, width: baLblW + 2, height: rect.height),
                    font: baLabelFont,
                    color: theme.muted,
                    alignment: .left
                )
                cursorX += baLblW + 8
                KeelTypography.drawSingleLine(
                    bidAskValueText,
                    in: CGRect(x: cursorX, y: rect.minY, width: baValW + 2, height: rect.height),
                    font: baValFont,
                    color: theme.text,
                    alignment: .left
                )
                headTips.append((CGRect(x: cursorX, y: rect.midY - 10, width: baValW, height: 20), sizesHelp))
                cursorX += baValW + 8
            }
        }

        for entry in measuredMarks {
            let ms = entry.size
            guard cursorX + ms.width <= maxLeadX + 0.5 else { break }
            KeelTagView.draw(
                model: entry.model,
                in: CGRect(x: cursorX, y: rect.midY - ms.height * 0.5, width: ms.width, height: ms.height),
                theme: theme
            )
            headTips.append((CGRect(x: cursorX, y: rect.midY - 10, width: ms.width, height: 20), entry.mark.help))
            cursorX += ms.width + 6
        }
        tellHeadTips()
    }

    /// What the texts of the head say under the pointer, where they were drawn last.
    private var headTips: [(rect: CGRect, text: String)] = []
    private var shownHeadTips: [String] = []

    private func tellHeadTips() {
        headTips.removeAll { $0.text.isEmpty }
        let now = headTips.map { "\(NSStringFromRect($0.rect)) \($0.text)" }
        guard now != shownHeadTips else { return }
        shownHeadTips = now
        removeAllToolTips()
        for tip in headTips { addToolTip(tip.rect, owner: self, userData: nil) }
    }

    @objc func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        headTips.first { $0.rect.contains(point) }?.text ?? ""
    }

    private func drawFooterImpact(in rect: CGRect) {
        let padX: CGFloat = 20

        // 1. Upper `56 pt`: `"If it fills"` / `"Change"` impact strip
        guard showsImpactRow else { return }
        let impY = rect.minY + 8
        let capW = resolvedImpactTitleWidth
        let capX = rect.minX + padX
        KeelTypography.drawSingleLine(
            impactTitle,
            in: CGRect(x: capX, y: impactCells.isEmpty ? impY + 13 : impY, width: capW, height: 14),
            font: KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .left
        )

        let cellsStartX = rect.minX + padX + capW
        let cellsTotalW = max(0, rect.width - padX * 2 - capW)

        if !impactCells.isEmpty {
            let columns = impactLayout.columns
            for (idx, cell) in impactCells.enumerated() where columns.indices.contains(idx) {
                let column = columns[idx]
                let colW = column.width
                let cx = cellsStartX + column.x
                theme.separator.setFill()
                CGRect(x: cx, y: impY, width: 0.5, height: 46 + impactLayout.extraHeight).fill()

                let inner = CGRect(x: cx + 8, y: impY, width: max(0, colW - 14), height: 46 + impactLayout.extraHeight)
                let valColor: NSColor
                switch cell.tone {
                case .up: valColor = theme.rise
                case .down: valColor = theme.fall
                case .neutral: valColor = cell.isLater ? theme.muted : theme.text
                }
                func draw(_ line: String, y: CGFloat, height: CGFloat, font: NSFont, color: NSColor) {
                    let box = CGRect(x: inner.minX, y: inner.minY + y, width: inner.width, height: height)
                    KeelTypography.drawSingleLine(line, in: box, font: font, color: color, alignment: .left)
                }
                let small = ImpactLayout.smallFont
                for (row, line) in column.title.enumerated() {
                    draw(line, y: CGFloat(row) * ImpactLayout.lineHeight, height: 14, font: small, color: theme.muted)
                }
                let valueY = 14 + impactLayout.extraTitleHeight
                draw(cell.value, y: valueY, height: 18, font: ImpactLayout.valueFont, color: valColor)
                for (row, line) in column.detail.enumerated() {
                    draw(line, y: valueY + 18 + CGFloat(row) * ImpactLayout.lineHeight, height: 14, font: small, color: theme.muted)
                }
            }
        } else {
            let changes = impactChanges.map { "\($0.label) \($0.before) \u{2192} \($0.after)" }.joined(separator: " \u{00B7} ")
            KeelTypography.drawSingleLine(
                changes.isEmpty ? impactEmptyText : changes,
                in: CGRect(x: cellsStartX, y: impY + 13, width: cellsTotalW, height: 16),
                font: KeelTypography.systemFont(ofSize: 12, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )
        }
    }

    private func drawFooterSentence(in rect: CGRect) {
        let padX: CGFloat = 20

        // 2. Lower `56 pt`: sentence / arming status text beside action buttons
        let actionsY = rect.maxY - 56
        if !isReviewMode {
            guard !footerSentenceText.isEmpty else { return }
            let leftEdge = ([clearButton, discardButton].filter { !$0.isHidden }.map(\.frame.maxX).max() ?? rect.minX) + 16
            let rightEdge = reviewButton.frame.minX - 16
            let sentW = max(0, rightEdge - leftEdge)
            guard sentW > 20 else { return }

            let sentColor = footerSentenceIsError ? theme.danger : theme.text
            let attrs = KeelTypography.attributes(
                style: .body,
                color: sentColor,
                emphasized: !footerSentenceIsError,
                alignment: .right,
                lineBreakMode: .byWordWrapping
            )
            let needed = (footerSentenceText as NSString).boundingRect(
                with: CGSize(width: sentW, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            ).size
            let drawH = min(48, max(16, ceil(needed.height)))
            let sentRect = CGRect(
                x: leftEdge,
                y: actionsY + (56 - drawH) * 0.5,
                width: sentW,
                height: drawH
            )
            DrawnTextRecorder.note(
                DrawnText(text: footerSentenceText, availableSize: sentRect.size, neededSize: needed, isWrapped: true)
            )
            (KeelTypography.withoutHidden(footerSentenceText) as NSString).draw(
                with: sentRect,
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                attributes: attrs
            )
        } else {
            let lead = reviewStatusText.isEmpty ? reviewLeadingHintText : reviewStatusText
            guard !lead.isEmpty else { return }
            let isHint = reviewStatusText.isEmpty // where the combination comes from is smaller than what is still to do
            let leadX = rect.minX + padX
            let leadW = max(0, reviewCancelButton.frame.minX - 16 - leadX)
            KeelTypography.drawSingleLine(
                lead,
                in: CGRect(x: leadX, y: actionsY, width: leadW, height: 56),
                font: KeelTypography.font(isHint ? .subheadline : .callout),
                color: theme.muted,
                alignment: .left
            )
        }
    }
}

// MARK: - Face of Confirm

/// What lies on Confirm and takes no click: the line that grows while the review arms, and the amber face on a live account.
@MainActor
private final class ConfirmFaceView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme { didSet { needsDisplay = true } }
    private var liveTitle: String?
    private var isEnabled = false
    /// 0 when the review opens, 1 when Confirm may be pressed.
    private var armedShare: CGFloat = 1 { didSet { needsDisplay = true } }
    private var isGrowing = false
    private let growing = EvenChange()

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        layer?.zPosition = 1
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(liveTitle: String?, isEnabled: Bool, armedShare share: Double) {
        if liveTitle != self.liveTitle || isEnabled != self.isEnabled {
            (self.liveTitle, self.isEnabled) = (liveTitle, isEnabled)
            needsDisplay = true
        }
        let share = min(1, max(0, CGFloat(share)))
        guard share < 1 else {
            isGrowing = false
            growing.stop()
            if armedShare != 1 || needsDisplay { armedShare = 1 }
            return
        }
        // The line grows by itself; with Reduce Motion it stands there whole until Confirm is armed.
        // A line that is far ahead belongs to a review that was closed before.
        guard !isGrowing || share < armedShare - 0.2 else { return }
        isGrowing = true
        guard window?.isVisible == true, !theme.reduceMotion else { return needsDisplay = true }
        growing.run(for: ReviewArmingState.requiredArmingDelaySeconds * Double(1 - share)) { [weak self] part in
            self?.armedShare = share + (1 - share) * part
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        var ink = isEnabled ? theme.onTint : theme.faint
        if let liveTitle {
            let radius = bounds.height / 2
            NSGraphicsContext.saveGraphicsState()
            if !isEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.6) }
            KeelDrawing.fillRoundedRect(bounds, radius: radius, color: theme.warningSoft)
            KeelDrawing.strokeRoundedRect(bounds, radius: radius, lineWidth: 1, color: theme.warningFill)
            KeelTypography.drawSingleLine(
                liveTitle, in: bounds, font: KeelTypography.font(.body), color: theme.warning, alignment: .center
            )
            NSGraphicsContext.restoreGraphicsState()
            ink = theme.warning
        }
        guard isGrowing else { return }
        let width = max(0, bounds.width - 28)
        let grown = width * armedShare
        let x = bounds.minX + 14
        KeelDrawing.fillRoundedRect(
            CGRect(x: x, y: bounds.maxY - 6, width: grown, height: 2), radius: 1, color: ink.withAlphaComponent(0.7)
        )
    }
}

// MARK: - Columns of the Footer

/// The columns of `If it fills`: as wide as their texts need, with an equal part of what is left over; when they do not all fit,
/// the long ones share the room and continue on a second line. No text is cut that has room somewhere in the row.
@MainActor
struct ImpactLayout {
    struct Column {
        var x: CGFloat = 0
        var width: CGFloat = 0
        var title: [String] = []
        var detail: [String] = []
    }

    static let lineHeight: CGFloat = 14
    static var smallFont: NSFont { KeelTypography.font(.subheadline, emphasized: false, tabularDigits: false) }
    static var valueFont: NSFont { KeelTypography.figures(ofSize: 13, weight: .semibold) }
    private static let padding: CGFloat = 14

    private(set) var columns: [Column] = []
    private(set) var extraTitleHeight: CGFloat = 0
    private(set) var extraHeight: CGFloat = 0

    init(cells: [TicketImpactCell], width: CGFloat) {
        guard !cells.isEmpty, width > 0 else { return }
        let needed = cells.map { cell in
            max(
                KeelTypography.measureSingleLine(cell.title, font: Self.smallFont).width,
                KeelTypography.measureSingleLine(cell.value, font: Self.valueFont).width,
                KeelTypography.measureSingleLine(cell.detail, font: Self.smallFont).width
            ).rounded(.up) + Self.padding
        }
        let widths = Self.shared(width, among: needed)
        var x: CGFloat = 0
        for (cell, columnWidth) in zip(cells, widths) {
            let inner = columnWidth - Self.padding
            columns.append(Column(
                x: x,
                width: columnWidth,
                title: KeelTypography.inTwoLines(cell.title, font: Self.smallFont, width: inner),
                detail: cell.detail.isEmpty ? [] : KeelTypography.inTwoLines(cell.detail, font: Self.smallFont, width: inner)
            ))
            x += columnWidth
        }
        extraTitleHeight = columns.contains { $0.title.count > 1 } ? Self.lineHeight : 0
        extraHeight = extraTitleHeight + (columns.contains { $0.detail.count > 1 } ? Self.lineHeight : 0)
    }

    /// Short columns get what they need, the others an equal part of the rest.
    private static func shared(_ width: CGFloat, among needed: [CGFloat]) -> [CGFloat] {
        let left = width - needed.reduce(0, +)
        guard left < 0 else { return needed.map { floor($0 + left / CGFloat(needed.count)) } }
        var result = needed
        var rest = width
        var open = Array(needed.indices)
        while !open.isEmpty {
            let part = rest / CGFloat(open.count)
            let fitting = open.filter { needed[$0] <= part }
            guard !fitting.isEmpty else {
                for index in open { result[index] = floor(part) }
                return result
            }
            for index in fitting { rest -= needed[index] }
            open.removeAll { fitting.contains($0) }
        }
        return result
    }
}

private extension NSEvent {
    var isRepeatedKey: Bool { type == .keyDown && isARepeat }
}

/// Transparent strip view that paints the Order Window's dynamic header or footer without dirtying the card backdrop behind form glass (`A138`).
@MainActor
private final class OrderStripPaintView: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { onDraw?(dirtyRect) }
}
