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
}
