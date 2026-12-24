import AppKit
import KeelUI

/// Fills a view with rows that live as long as what they show.
///
/// A form that throws its controls away at every quote takes the keyboard, the cursor and the pressed button with them. Here
/// every fill asks for its rows again by name: a row that was there is handed back to be updated, a new one is made, and the
/// ones that nobody asked for leave.
@MainActor
final class KeptViews {
    private let container: NSView
    private var kept: [String: NSView] = [:]
    private var asked: Set<String> = []
    private var counts: [String: Int] = [:]
    private weak var last: NSView?

    init(in container: NSView) {
        self.container = container
    }

    /// Runs `fill` and removes the rows that it did not ask for.
    func refill<Result>(_ fill: () -> Result) -> Result {
        asked = []
        counts = [:]
        last = nil
        let result = fill()
        for (name, view) in kept where !asked.contains(name) {
            kept[name] = nil
            (view as? LeavingView)?.leave()
            view.removeFromSuperview()
        }
        return result
    }

    /// The view called `name`. Without a name it is the next one of its kind, which is enough for views that only draw.
    func view<View: NSView>(_ name: String? = nil, _ make: () -> View) -> View {
        let base = name ?? String(describing: View.self)
        let count = counts[base, default: 0]
        counts[base] = count + 1
        let key = count == 0 ? base : "\(base)#\(count)"
        asked.insert(key)
        if let view = kept[key] as? View {
            last = view
            return view
        }
        kept[key]?.removeFromSuperview()
        let view = make()
        kept[key] = view
        if let last {
            container.addSubview(view, positioned: .above, relativeTo: last)
        } else {
            container.addSubview(view, positioned: .below, relativeTo: nil)
        }
        last = view
        return view
    }
}

/// A view that has to let go of its callbacks before it leaves, because leaving ends the typing in it.
@MainActor
protocol LeavingView {
    func leave()
}

extension NSObjectProtocol where Self: NSView {
    /// Sets a property only when it changes, so that a view does not draw or build itself again for nothing.
    @MainActor
    func set<Value: Equatable>(_ property: ReferenceWritableKeyPath<Self, Value>, _ value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }
}

extension KeptViews {
    func segmented(
        _ name: String,
        segments: [KeelSegmentItem],
        selectedId: String?,
        size: KeelControlSize,
        isEnabled: Bool = true,
        fitsTitles: Bool = false,
        titleSize: CGFloat? = nil,
        accessibilityLabel: String,
        theme: KeelTheme,
        onSelect: @escaping (String) -> Void
    ) -> KeelSegmentedControl {
        let control = view(name) {
            KeelSegmentedControl(
                segments: segments, selectedId: selectedId, size: size, fitsTitles: fitsTitles,
                accessibilityLabel: accessibilityLabel, theme: theme
            )
        }
        control.set(\.segments, segments)
        control.set(\.selectedId, selectedId)
        control.set(\.titleSize, titleSize)
        control.set(\.isEnabled, isEnabled)
        control.setAccessibilityLabel(accessibilityLabel)
        control.onSelect = onSelect
        return control
    }

    func switchControl(
        _ name: String,
        isOn: Bool,
        accessibilityLabel: String,
        isInvalidWhenOn: Bool = false,
        isEnabled: Bool,
        theme: KeelTheme,
        onToggle: @escaping (Bool) -> Void
    ) -> KeelSwitch {
        let control = view(name) {
            KeelSwitch(isOn: isOn, accessibilityLabel: accessibilityLabel, isEnabled: isEnabled, theme: theme)
        }
        control.set(\.isOn, isOn)
        control.setAccessibilityLabel(accessibilityLabel)
        control.set(\.isInvalidWhenOn, isInvalidWhenOn)
        control.set(\.isEnabled, isEnabled)
        control.onToggle = onToggle
        return control
    }

    func button(
        _ name: String,
        title: String,
        role: KeelButtonRole = .standard,
        size: KeelControlSize = .small,
        isEnabled: Bool = true,
        disabledReason: String? = nil,
        theme: KeelTheme,
        onAction: (() -> Void)? = nil
    ) -> KeelButton {
        let control = view(name) { KeelButton(title: title, role: role, size: size, theme: theme) }
        control.set(\.title, title)
        control.set(\.role, role)
        control.set(\.isEnabled, isEnabled)
        control.set(\.disabledReason, disabledReason)
        control.onAction = onAction
        return control
    }

    func noteBar(
        _ name: String,
        model: KeelNoteBarModel,
        theme: KeelTheme,
        onUndo: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) -> KeelNoteBarView {
        let bar = view(name) { KeelNoteBarView(model: model, theme: theme) }
        bar.set(\.model, model)
        bar.onUndo = onUndo
        bar.onDismiss = onDismiss
        return bar
    }
}

/// Leads a value from 0 to 1 at an even pace. It gets there also in a window that macOS does not draw at the moment, where an
/// animator stands still.
@MainActor
final class EvenChange {
    private var task: Task<Void, Never>?

    func run(for duration: TimeInterval, step: @escaping (CGFloat) -> Void) {
        task?.cancel()
        let start = ProcessInfo.processInfo.systemUptime
        task = Task { @MainActor in
            while !Task.isCancelled {
                let share = min(1, (ProcessInfo.processInfo.systemUptime - start) / max(0.001, duration))
                step(share)
                guard share < 1 else { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    func stop() { task?.cancel() }
}
