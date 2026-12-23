import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Snapshot of macOS accessibility display preferences (`LIQUID-GLASS-RULES.md`, `GLASS-KIT.md` §3).
///
/// Defaults to `.none` during headless unit tests and `--snapshot` renders so visual output stays deterministic
/// across machines, while reading `NSWorkspace.shared` when running inside a live interactive window.
public struct SystemAccessibilityPreferences: Sendable, Hashable {
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var showBorders: Bool
    public var reduceMotion: Bool
    public var differentiateWithoutColor: Bool

    public static let none = SystemAccessibilityPreferences()

    public init(
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        showBorders: Bool = false,
        reduceMotion: Bool = false,
        differentiateWithoutColor: Bool = false
    ) {
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.showBorders = showBorders
        self.reduceMotion = reduceMotion
        self.differentiateWithoutColor = differentiateWithoutColor
    }

    @MainActor
    public static func currentSystem() -> SystemAccessibilityPreferences {
        let ws = NSWorkspace.shared
        let contrast = ws.accessibilityDisplayShouldIncreaseContrast
        return SystemAccessibilityPreferences(
            reduceTransparency: ws.accessibilityDisplayShouldReduceTransparency,
            increaseContrast: contrast,
            showBorders: contrast,
            reduceMotion: ws.accessibilityDisplayShouldReduceMotion,
            differentiateWithoutColor: ws.accessibilityDisplayShouldDifferentiateWithoutColor
        )
    }
}

/// Single accessibility or `FEATURE-SPEC.md` §9.6 geometry violation found during a workspace audit.
public struct WorkspaceAccessibilityIssue: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case missingVoiceOverLabel
        case missingAccessibilityRole
        case rawLocalizationKeyInLabel
        case lockScreenLeak
        case criticalControlPinnedToBottomEdge
    }

    public let kind: Kind
    public let viewClassName: String
    public let frameDescription: String
    public let detail: String

    public init(
        kind: Kind,
        viewClassName: String,
        frameDescription: String,
        detail: String
    ) {
        self.kind = kind
        self.viewClassName = viewClassName
        self.frameDescription = frameDescription
        self.detail = detail
    }
}

/// Structured result of auditing an AppKit view hierarchy for VoiceOver completeness, lock redaction, and bottom-edge safety.
public struct WorkspaceAccessibilityAuditReport: Sendable, Hashable {
    public let checkedControlCount: Int
    public let issues: [WorkspaceAccessibilityIssue]

    public var isClean: Bool { issues.isEmpty }

    public var missingLabelIssues: [WorkspaceAccessibilityIssue] {
        issues.filter { $0.kind == .missingVoiceOverLabel || $0.kind == .rawLocalizationKeyInLabel }
    }

    public var missingRoleIssues: [WorkspaceAccessibilityIssue] {
        issues.filter { $0.kind == .missingAccessibilityRole }
    }

    public var lockLeakIssues: [WorkspaceAccessibilityIssue] {
        issues.filter { $0.kind == .lockScreenLeak }
    }

    public var bottomEdgeIssues: [WorkspaceAccessibilityIssue] {
        issues.filter { $0.kind == .criticalControlPinnedToBottomEdge }
    }

    public init(checkedControlCount: Int, issues: [WorkspaceAccessibilityIssue]) {
        self.checkedControlCount = checkedControlCount
        self.issues = issues
    }
}

/// Centralizes Graphite `Auto / Light / Dark` appearance resolution, visual accessibility modes
/// (`Reduce Transparency`, `Increase Contrast`, `Show Borders`, `Reduce Motion`, `ud-swap`),
/// and workspace accessibility/geometry audits (`PLAN.md` A10).
///
/// VoiceOver roles, labels, and values are updated directly by each control when created or when its text changes,
/// never by walking the whole view tree on store updates (`PLAN.md` A10 Speed rule).
@MainActor
public enum AppearanceAndAccessibilityApplier {
    /// Resolves `KeelTheme` from `KeelStore` state merged with optional macOS `SystemAccessibilityPreferences`.
    public static func resolveTheme(
        from store: KeelStore,
        systemPreferences: SystemAccessibilityPreferences = .none
    ) -> KeelTheme {
        let auxOpen = (store.overlays.auxiliaryWindow != nil && store.overlays.auxiliaryWindow?.id != "grid.popout")
        var theme = KeelTheme(
            riseAndFallSwapped: store.settings.riseAndFall.isSwapped,
            glassLevel: store.glassLevel,
            reduceTransparency: store.reduceTransparency || systemPreferences.reduceTransparency,
            increaseContrast: store.increaseContrast || systemPreferences.increaseContrast,
            showBorders: store.showBorders || systemPreferences.showBorders,
            reduceMotion: store.reduceMotion || systemPreferences.reduceMotion,
            isWindowInactive: store.isWindowInactive || auxOpen
        )
        theme.textStep = textStep(for: store.settings.textSize)
        return theme
    }

    /// Settings > General > Text size: one point smaller or larger in every text (A31).
    static func textStep(for choice: TextSizeChoice) -> CGFloat {
        switch choice {
        case .small: -1
        case .default: 0
        case .large: 1
        }
    }

    /// Maps `AppearanceThemeChoice` and `increaseContrast` to the matching AppKit `NSAppearance` (`nil` for `.auto`).
    public static func resolveAppearance(
        for choice: AppearanceThemeChoice,
        increaseContrast: Bool = false
    ) -> NSAppearance? {
        switch choice {
        case .auto:
            return nil
        case .light:
            if increaseContrast, let hc = NSAppearance(named: .accessibilityHighContrastAqua) {
                return hc
            }
            return NSAppearance(named: .aqua)
        case .dark:
            if increaseContrast, let hc = NSAppearance(named: .accessibilityHighContrastDarkAqua) {
                return hc
            }
            return NSAppearance(named: .darkAqua)
        }
    }

    /// Hands the display options of macOS to the store of a live window, now and whenever the person changes them in
    /// System Settings. The store is the one source of these four, so animations and every window follow them too.
    public static func followSystemSettings(for store: KeelStore) -> any NSObjectProtocol {
        let hand = { @MainActor [weak store] in
            guard let store else { return }
            let preferences = SystemAccessibilityPreferences.currentSystem()
            store.setDisplayOptions(
                reduceTransparency: preferences.reduceTransparency,
                increaseContrast: preferences.increaseContrast,
                showBorders: preferences.showBorders,
                reduceMotion: preferences.reduceMotion
            )
        }
        hand()
        return NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { hand() }
        }
    }

    /// Audits all visible, non-accessibility-hidden interactive controls in `rootView` for VoiceOver labels/roles,
    /// lock-screen redaction (`LOCK-SPEC.md`), and bottom-edge control placement (`FEATURE-SPEC.md` §9.6).
    public static func auditWorkspaceAccessibilityAndGeometry(
        in rootView: NSView,
        isLocked: Bool = false
    ) -> WorkspaceAccessibilityAuditReport {
        var checkedCount = 0
        var issues: [WorkspaceAccessibilityIssue] = []

        auditRecursive(
            view: rootView,
            rootView: rootView,
            isInsideModalOrCard: false,
            isInsideLockCover: false,
            isLocked: isLocked,
            checkedCount: &checkedCount,
            issues: &issues
        )

        return WorkspaceAccessibilityAuditReport(
            checkedControlCount: checkedCount,
            issues: issues
        )
    }

    private static func auditRecursive(
        view: NSView,
        rootView: NSView,
        isInsideModalOrCard: Bool,
        isInsideLockCover: Bool,
        isLocked: Bool,
        checkedCount: inout Int,
        issues: inout [WorkspaceAccessibilityIssue]
    ) {
        guard !view.isHidden,
              view.alphaValue > 0.01,
              !view.isAccessibilityHidden() else {
            return
        }

        let className = String(describing: type(of: view))
        let nowInsideLockCover = isInsideLockCover || className.contains("LockScreenCoverView")
        let nowInsideModalOrCard = isInsideModalOrCard
            || className.contains("Sheet")
            || className.contains("Popover")
            || className.contains("Peek")
            || className.contains("ConfirmationAlert")
            || className.contains("Settings")
            || className.contains("Shortcuts")
            || className.contains("About")
            || nowInsideLockCover

        if isLocked && !nowInsideLockCover && view !== rootView {
            // While locked, no unlocked workspace surface may remain exposed to VoiceOver.
            if isInteractiveControl(view) || className.contains("PortfolioTable") || className.contains("AccountSummary") {
                let frameInRoot = view.convert(view.bounds, to: rootView)
                issues.append(
                    WorkspaceAccessibilityIssue(
                        kind: .lockScreenLeak,
                        viewClassName: className,
                        frameDescription: describeRect(frameInRoot),
                        detail: "Unlocked workspace view remains exposed to VoiceOver while locked."
                    )
                )
            }
        }

        if view.bounds.width > 0.5, view.bounds.height > 0.5, isInteractiveControl(view) {
            checkedCount += 1
            let frameInRoot = view.convert(view.bounds, to: rootView)

            if view.accessibilityRole() == nil {
                issues.append(
                    WorkspaceAccessibilityIssue(
                        kind: .missingAccessibilityRole,
                        viewClassName: className,
                        frameDescription: describeRect(frameInRoot),
                        detail: "Interactive control has nil accessibilityRole()."
                    )
                )
            }

            let resolvedLabel = resolvedAccessibilityLabel(for: view)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if resolvedLabel.isEmpty {
                issues.append(
                    WorkspaceAccessibilityIssue(
                        kind: .missingVoiceOverLabel,
                        viewClassName: className,
                        frameDescription: describeRect(frameInRoot),
                        detail: "Interactive control has an empty VoiceOver label."
                    )
                )
            } else if looksLikeRawLocalizationKey(resolvedLabel) {
                issues.append(
                    WorkspaceAccessibilityIssue(
                        kind: .rawLocalizationKeyInLabel,
                        viewClassName: className,
                        frameDescription: describeRect(frameInRoot),
                        detail: "VoiceOver label appears to be an untranslated key: \(resolvedLabel)"
                    )
                )
            }

            // FEATURE-SPEC.md §9.6: no critical primary/buy/sell action button pinned solely to the window bottom edge.
            if !nowInsideModalOrCard,
               let keelBtn = view as? KeelButton,
               (keelBtn.role == .buy || keelBtn.role == .sell || keelBtn.role == .primary),
               rootView.bounds.height >= 400,
               frameInRoot.minY >= rootView.bounds.height - 20,
               frameInRoot.maxY >= rootView.bounds.height - 2 {
                issues.append(
                    WorkspaceAccessibilityIssue(
                        kind: .criticalControlPinnedToBottomEdge,
                        viewClassName: className,
                        frameDescription: describeRect(frameInRoot),
                        detail: "Critical order/primary button '\(keelBtn.title)' is pinned solely to the window bottom edge."
                    )
                )
            }
        }

        // Composite KeelUI text inputs expose their embedded NSTextField; avoid double-auditing non-control subviews inside atomic buttons.
        if view is KeelButton || view is KeelIconButton || view is KeelSwitch || view is KeelCheckbox || view is KeelChip {
            return
        }

        for child in view.subviews {
            auditRecursive(
                view: child,
                rootView: rootView,
                isInsideModalOrCard: nowInsideModalOrCard,
                isInsideLockCover: nowInsideLockCover,
                isLocked: isLocked,
                checkedCount: &checkedCount,
                issues: &issues
            )
        }
    }

    /// Identifies interactive leaf controls across AppKit and `KeelUI` (`LIQUID-GLASS-RULES.md`).
    public static func isInteractiveControl(_ view: NSView) -> Bool {
        if view is KeelButton
            || view is KeelIconButton
            || view is KeelSegmentedControl
            || view is KeelTabBar
            || view is KeelPopUpButton
            || view is KeelPullDownButton
            || view is KeelSwitch
            || view is KeelCheckbox
            || view is KeelChip
            || view is NSButton
            || view is NSSegmentedControl
            || view is NSSlider
            || view is NSPopUpButton {
            return true
        }
        if let tf = view as? NSTextField {
            return tf.isEditable
        }
        // Custom interactive button subclasses inside KeelApp (e.g. CompactToolbarPullDownButton, TradeAlertHeaderButton)
        if view.isAccessibilityElement(),
           let role = view.accessibilityRole(),
           (role == .button || role == .popUpButton || role == .checkBox || role == .radioGroup || role == .tabGroup || role == .textField) {
            return true
        }
        return false
    }

    /// Resolves the spoken VoiceOver label for `view` across `accessibilityLabel()`, titles, placeholders, and tooltips.
    public static func resolvedAccessibilityLabel(for view: NSView) -> String {
        if let label = view.accessibilityLabel(), !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return label
        }
        if let title = view.accessibilityTitle(), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return title
        }
        if let btn = view as? KeelButton, !btn.title.isEmpty {
            return btn.title
        }
        if let iconBtn = view as? KeelIconButton, !iconBtn.accessibilityTitle.isEmpty {
            return iconBtn.accessibilityTitle
        }
        if let nsBtn = view as? NSButton, !nsBtn.title.isEmpty {
            return nsBtn.title
        }
        if let tf = view as? NSTextField {
            if let ph = tf.placeholderString, !ph.isEmpty {
                return ph
            }
            if !tf.stringValue.isEmpty {
                return tf.stringValue
            }
        }
        if let tip = view.toolTip, !tip.isEmpty {
            return tip
        }
        return ""
    }

    /// Every label, value, help text and placeholder that VoiceOver or a pointer at rest finds under `rootView`.
    public static func spokenTexts(in rootView: NSView) -> Set<String> {
        var result: Set<String> = []
        func visit(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0.01 else { return }
            var texts = [view.toolTip, view.accessibilityHelp()]
            if !view.isAccessibilityHidden() {
                texts += [view.accessibilityLabel(), view.accessibilityTitle(), view.accessibilityValue() as? String]
                for case let element as NSAccessibilityElement in view.accessibilityChildren() ?? [] {
                    texts += [element.accessibilityLabel(), element.accessibilityHelp(), element.accessibilityValue() as? String]
                }
            }
            if let field = view as? NSTextField {
                texts += [field.placeholderString, field.stringValue]
            }
            result.formUnion(texts.compactMap { $0 }.filter { !$0.isEmpty })
            view.subviews.forEach(visit)
        }
        visit(rootView)
        return result
    }

    private static func looksLikeRawLocalizationKey(_ text: String) -> Bool {
        guard !text.contains(" "), text.contains(".") else { return false }
        let prefixes = [
            "toolbar.", "sidebar.", "portfolio.", "account.", "trade.", "charts.",
            "watchlist.", "peek.", "ticket.", "review.", "palette.", "chain.",
            "alerts.", "alertwin.", "settings.", "lock.", "shortcuts.", "about.",
            "replay.", "strip.", "menu.", "common.", "a11y."
        ]
        return prefixes.contains(where: { text.hasPrefix($0) })
    }

    private static func describeRect(_ rect: CGRect) -> String {
        "(\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())),\(Int(rect.width.rounded()))x\(Int(rect.height.rounded())))"
    }
}
