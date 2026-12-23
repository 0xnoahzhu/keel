import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// `Cancel Order` & `Cancel All` modal confirmation alert (`PLAN.md` A02, `portfolio-cancel-order-dark.png`,
/// `GLASS-KIT.md` R5, `LIQUID-GLASS-RULES.md` §9, `core.js` `askCancel` / `askCancelAll`).
///
/// Safety rule (`LIQUID-GLASS-RULES.md` R5):
/// - Irreversible order-cancel alerts NEVER assign `.default` to any button (`hasDefaultReturnButton == false`).
/// - Pressing `Return` does nothing; pressing `Escape` or `⌘.` keeps the order(s).
@MainActor
public final class CancelOrderAlert: KeelFlippedView, KeelThemeable {
    public var overlay: ConfirmationAlertOverlay {
        didSet {
            alertView.overlay = overlay
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            alertView.theme = theme
            needsDisplay = true
        }
    }

    public var onKeepOrders: (() -> Void)?
    public var onConfirmCancel: ((_ isSuppressionChecked: Bool) -> Void)?

    public let alertView: KeelConfirmationAlertView

    public init(
        overlay: ConfirmationAlertOverlay,
        theme: KeelTheme = .default,
        onKeepOrders: (() -> Void)? = nil,
        onConfirmCancel: ((_ isSuppressionChecked: Bool) -> Void)? = nil
    ) {
        self.overlay = overlay
        self.theme = theme
        self.onKeepOrders = onKeepOrders
        self.onConfirmCancel = onConfirmCancel
        self.alertView = KeelConfirmationAlertView(overlay: overlay, theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(alertView)

        alertView.onSelectButton = { [weak self] buttonId, suppressed in
            guard let self else { return }
            if buttonId == "keep" {
                self.onKeepOrders?()
            } else {
                self.onConfirmCancel?(suppressed)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Always `false` for `Cancel Order` and `Cancel All` alerts (`LIQUID-GLASS-RULES.md` R5).
    public var hasDefaultReturnButton: Bool {
        alertView.hasDefaultReturnButton
    }

    override public func layout() {
        super.layout()
        alertView.frame = bounds
    }

    /// Deterministic keyboard handler delegating to `KeelConfirmationAlertView` (`Return` -> no-op, `Esc`/`⌘.` -> `Keep Order`).
    @discardableResult
    public func handleKeyEvent(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags = [],
        characters: String? = nil
    ) -> Bool {
        alertView.handleKeyEvent(keyCode: keyCode, modifiers: modifiers, characters: characters)
    }

    // MARK: - Overlay Builders & Store Presentation (`core.js` line 560 & 567)

    /// Builds the `ConfirmationAlertOverlay` for cancelling a single working `Order` with its full plain-language sentence
    /// (`"Sell 600 NVDA, stop 172.00, good till cancelled, regular hours (until 4:00 PM ET). It may still fill until IBKR confirms the cancel."`)
    /// and zero `.default` button (`portfolio-cancel-order-dark.png`).
    public static func makeSingleOrderOverlay(
        for order: Order,
        quote: Quote?,
        now: Date,
        localizer: Localizer = .english,
        wording: OrderWordingChoice = .long
    ) -> ConfirmationAlertOverlay {
        let sentence = localizer.language == .english && wording == .long
            ? OrderDescriber.describe(order, context: OrderDescriptionContext(quote: quote, now: now)).sentence
            : TradingPhrases(localizer: localizer, now: now, wording: wording).sentence(for: order, quote: quote, schedule: .usEquities, now: now)
        return ConfirmationAlertOverlay(
            kind: .cancelSingleOrder(orderId: order.id),
            title: localizer.string("portfolio.alert.cancelOrderTitle"),
            message: localizer.format("portfolio.alert.cancelOrderSuffix", sentence),
            buttons: [
                AlertButtonSpec(
                    id: "keep",
                    title: localizer.string("portfolio.alert.keepOrder"),
                    role: .cancel
                ),
                AlertButtonSpec(
                    id: "cancel",
                    title: localizer.string("portfolio.alert.cancelOrder"),
                    role: .destructive
                )
            ],
            suppressionLabel: nil
        )
    }

    /// Builds the `ConfirmationAlertOverlay` for `Cancel All Orders` with zero `.default` button.
    public static func makeCancelAllOverlay(
        workingCount: Int,
        localizer: Localizer = .english
    ) -> ConfirmationAlertOverlay {
        let title = (workingCount == 1)
            ? localizer.string("portfolio.alert.cancelAllOneTitle")
            : localizer.format("portfolio.alert.cancelAllManyTitle", workingCount)
        let keepTitle = (workingCount == 1)
            ? localizer.string("portfolio.alert.keepOrder")
            : localizer.string("portfolio.alert.keepOrders")
        return ConfirmationAlertOverlay(
            kind: .cancelAllOrders,
            title: title,
            message: localizer.string("portfolio.alert.cancelAllBody"),
            buttons: [
                AlertButtonSpec(id: "keep", title: keepTitle, role: .cancel),
                AlertButtonSpec(
                    id: "cancelAll",
                    title: localizer.string("portfolio.alert.cancelAllOrders"),
                    role: .destructive
                )
            ],
            suppressionLabel: nil
        )
    }

    /// Presents the single-order cancel alert on `store` (respecting `tradeGate`, foreign `clientId`, and `suppressCancelOrderAlertToday`).
    @discardableResult
    public static func presentSingleOrderCancel(orderId: String, in store: KeelStore) -> Bool {
        guard store.tradeGate.isAllowed else {
            return store.askCancelOrder(id: orderId)
        }
        guard let order = store.liveOpenOrders.first(where: { $0.id == orderId && $0.status.isWorking }) else {
            return false
        }
        let ownClientId = store.gatewayInfo?.clientId ?? 0
        if order.clientId != ownClientId {
            return store.askCancelOrder(id: orderId)
        }
        if store.suppressCancelOrderAlertToday {
            return store.askCancelOrder(id: orderId)
        }
        let q = store.equityOrIndexQuote(forSymbol: order.contract.symbol)
        let nowRef = store.replayEngine.isReplaying ? store.replayEngine.moment.timestamp : store.clock.now
        let overlay = makeSingleOrderOverlay(
            for: order,
            quote: q,
            now: nowRef,
            localizer: store.localizer,
            wording: store.settings.orderWording
        )
        store.presentPortfolioConfirmationAlert(overlay)
        return true
    }
}
