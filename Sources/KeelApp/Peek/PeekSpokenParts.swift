import AppKit
import KeelCore
import KeelUI

/// What VoiceOver finds in the preview (`PLAN.md` A30, `PANEL.md` R12). The panel is drawn, so every button, every number and
/// every sentence that a person sees is told here, at its place.
struct PeekSpokenPart {
    let label: String
    var value: String?
    let rect: CGRect
    var help: String?
    var isEnabled = true
    /// A button; without it the part is text.
    var press: (@MainActor () -> Void)?

    static func text(_ label: String, _ value: String? = nil, rect: CGRect, help: String? = nil) -> PeekSpokenPart {
        PeekSpokenPart(label: label, value: value, rect: rect, help: help)
    }

    static func button(
        _ label: String, rect: CGRect, help: String? = nil, isEnabled: Bool = true, press: @escaping @MainActor () -> Void
    ) -> PeekSpokenPart {
        PeekSpokenPart(label: label, rect: rect, help: help, isEnabled: isEnabled, press: press)
    }

    @MainActor
    func element(in view: NSView) -> NSAccessibilityElement? {
        guard !label.isEmpty, !rect.isEmpty else { return nil }
        let element = PageAccessibilityElement.make(label: label, value: value, rect: rect, in: view, onPress: press)
        element.setAccessibilityEnabled(isEnabled)
        if let help, !help.isEmpty, help != label { element.setAccessibilityHelp(help) }
        return element
    }

    /// The pieces that are not empty, one after the other.
    static func joined(_ pieces: String?...) -> String {
        pieces.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

extension PeekFactGridRenderer.PlacedFactItem {
    var spoken: PeekSpokenPart {
        let value: String
        switch row.kind {
        case .text(let text, _, _, let note, let mark): value = PeekSpokenPart.joined(mark, text, note)
        case .range(let low, let high, _, _): value = "\(low) \u{2013} \(high)"
        case .meter(let text, _): value = text
        case .chip(let text, _, _): value = text
        case .twoLine(let text, let subtitle, _, _): value = PeekSpokenPart.joined(text, subtitle)
        case .sentence(let text, _): value = text
        }
        return row.hasLabel && !row.label.isEmpty
            ? .text(row.label, value, rect: frame, help: row.tooltip)
            : .text(value, rect: frame, help: row.tooltip)
    }
}
