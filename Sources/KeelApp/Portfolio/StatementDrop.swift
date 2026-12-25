import AppKit
import KeelUI

/// A place that takes the CSV file of a statement from Finder. What the file is, is found out by reading it: a wrong one is named, not refused silently.
@MainActor
enum StatementDrop {
    static func register(_ view: NSView) {
        view.registerForDraggedTypes([.fileURL])
    }

    /// One file, and no folder.
    static func file(of dragging: any NSDraggingInfo) -> URL? {
        let read = dragging.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        guard let files = read as? [URL], files.count == 1, let file = files.first, !file.hasDirectoryPath else { return nil }
        return file
    }
}

/// An empty page: a title, a sentence, and the one thing that can be done about it.
@MainActor
enum PageMessage {
    /// The height of title and sentence together with the room for a button under them.
    static func top(in rect: CGRect, hasButton: Bool) -> CGFloat {
        guard hasButton else { return (rect.midY - 22).rounded() }
        return max(rect.minY + 8, (rect.midY - 90).rounded()) // the design leaves 90 free below
    }

    /// From the title to the button.
    static let buttonDrop: CGFloat = 54

    /// Where the title and the sentence stand, which may take two lines.
    static func words(in rect: CGRect, hasButton: Bool) -> CGRect {
        CGRect(x: rect.minX, y: top(in: rect, hasButton: hasButton), width: rect.width, height: 58).insetBy(dx: 0, dy: -4)
    }

    static func draw(title: String, text: String, in rect: CGRect, hasButton: Bool, theme: KeelTheme) {
        let y = top(in: rect, hasButton: hasButton), body = KeelTypography.font(.body, tabularDigits: false)
        KeelTypography.drawSingleLine(
            title, in: CGRect(x: rect.minX, y: y, width: rect.width, height: 18),
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false), color: theme.text, alignment: .center
        )
        // A narrow window needs two lines.
        for (place, line) in KeelTypography.inTwoLines(text, font: body, width: max(120, rect.width - 40)).enumerated() {
            KeelTypography.drawSingleLine(
                line, in: CGRect(x: rect.minX, y: y + 22 + CGFloat(place) * 18, width: rect.width, height: 18),
                font: body, color: theme.muted, alignment: .center
            )
        }
    }
}
