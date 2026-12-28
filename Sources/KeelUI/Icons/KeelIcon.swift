import AppKit

/// Keel's own icons, each under one name. The shapes are those of the prototype (`KeelIconShape`), drawn by `KeelDrawing.drawIcon`.
public enum KeelIcon: String, CaseIterable, Sendable {
    case sidebar
    case bell
    case bellSlash = "bell-slash"
    case lockOpen = "lock-open"
    case grid
    case list
    case eye
    case plus
    case minus
    case pencil
    case trash
    case card
    case chartLine = "chart-line"
    case popOut = "pop-out"
    case arrowUpRight = "arrow-up-right"
    case xmark
    /// The cross of a window or a panel, on a grid of its own (14).
    case close
    /// The cross in its well at the end of a search field, on a grid of its own (18).
    case clear
    case star
    case starFill = "star-fill"
    case chevronUp = "chevron-up"
    case chevronDown = "chevron-down"
    case chevronLeft = "chevron-left"
    case chevronRight = "chevron-right"
    case play
    case pause
    case ellipsis
    case gear
    case envelopeOpen = "envelope-open"
    case lock
    case clock
    case calendar
    case search
    case check
    case info
    case warning
    case error
    case wifiOff = "wifi-off"
    case refresh
    case briefcase
    case candles
    case layers
    case options
    case dollar
    case link
    case sliders
    case grip
    case keyboard
    case sort
    case arrowDown = "arrow-down"
    case arrowDownRight = "arrow-down-right"
    /// The two arrows of the button that picks the stock of the lock screen, 8 wide on a grid of its own (12).
    case lockPick = "lock-pick"
    // The four small signs that the style sheet of the prototype draws, on a grid of 16.
    /// The two arrows of a button that shows the value chosen.
    case popUpArrows = "i-ud"
    /// The arrow of a button that opens a list, and of a sorted column.
    case pullDownArrow = "i-dn"
    /// The arrow of what opens: a group, more fields, a menu beside a menu.
    case disclosure = "i-rt"
    /// The tick of a menu and of a check box.
    case tick = "i-ck"
}

extension KeelDrawing {
    /// Draws an icon with the middle of its grid in the middle of `rect`; `box` is the side of that grid in points, so the line of a
    /// usual icon is `1.5 / 20` of it. `well` fills the circle behind `KeelIcon.clear` and nothing else; `quarterTurns` turns an arrow
    /// to the right.
    public static func drawIcon(
        _ icon: KeelIcon, box: CGFloat, in rect: CGRect, color: NSColor, well: NSColor = .clear, quarterTurns: Int = 0
    ) {
        guard box > 0, !rect.isNull, let drawing = NSGraphicsContext.current, let shape = KeelIcon.shapes[icon] else { return }
        let context = drawing.cgContext, scale = box / shape.side
        var place = CGAffineTransform(translationX: rect.midX, y: rect.midY)
            .scaledBy(x: scale, y: drawing.isFlipped ? scale : -scale)
        if quarterTurns % 4 != 0 {
            // Whole numbers instead of a sine: a line that lies on the pixels stays there.
            let turn: (x: CGFloat, y: CGFloat) = [(1, 0), (0, 1), (-1, 0), (0, -1)][((quarterTurns % 4) + 4) % 4]
            place = CGAffineTransform(a: turn.x, b: turn.y, c: -turn.y, d: turn.x, tx: 0, ty: 0).concatenating(place)
        }
        place = place.translatedBy(x: -shape.middle.x, y: -shape.middle.y)
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // The round ends as AppKit's own paths have them, so that an icon which was right already stays the same to the last bit.
        context.setFlatness(NSBezierPath.defaultFlatness)
        context.setFillColor(color.cgColor)
        context.setStrokeColor(color.cgColor)
        for part in shape.parts {
            guard let path = part.path.copy(using: &place) else { continue }
            context.addPath(path)
            switch part.paint {
            case .line(let width, let strength):
                context.setLineWidth(width * scale)
                if strength < 1 { context.setStrokeColor(color.withAlphaComponent(color.alphaComponent * strength).cgColor) }
                context.strokePath()
                if strength < 1 { context.setStrokeColor(color.cgColor) }
            case .area:
                context.fillPath()
            case .well:
                context.saveGState()
                context.setFillColor(well.cgColor)
                context.fillPath()
                context.restoreGState()
            case .lineInside(let width, let cut):
                context.saveGState()
                context.beginPath()
                if let cut = cut.copy(using: &place) { context.addPath(cut) }
                context.clip()
                context.addPath(path)
                context.setLineWidth(width * scale)
                context.strokePath()
                context.restoreGState()
            }
        }
        context.restoreGState()
    }
}
