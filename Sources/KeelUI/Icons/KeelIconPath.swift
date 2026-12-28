import CoreGraphics
import Foundation

/// Reads the path data of the prototype's icons: `M L H V C S A Z` and their small letters, numbers written as tightly as SVG allows.
struct KeelIconPath {
    enum Fault: Error, Equatable {
        case unknownCommand(Character)
        case missingNumber
        case missingFlag
    }

    static func read(_ data: String) throws -> CGPath {
        var reader = KeelIconPath(data)
        return try reader.path()
    }

    private let text: [Character]
    private var place = 0

    private init(_ data: String) { text = Array(data) }

    private mutating func path() throws -> CGPath {
        let path = CGMutablePath()
        var command: Character = " ", at = CGPoint.zero, start = CGPoint.zero
        /// The second handle of the curve just read: a smooth curve (`S`) goes on from it.
        var handle: CGPoint?
        while let next = nextSign() {
            if next.isLetter {
                command = next
                place += 1
            }
            let base = command.isLowercase ? at : .zero, smooth = handle.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
            handle = nil
            switch command.uppercased() {
            case "M":
                at = try point(from: base)
                start = at
                path.move(to: at)
                // More pairs after a move are lines.
                command = command.isLowercase ? "l" : "L"
            case "L":
                at = try point(from: base)
                path.addLine(to: at)
            case "H":
                at.x = base.x + (try number())
                path.addLine(to: at)
            case "V":
                at.y = base.y + (try number())
                path.addLine(to: at)
            case "C":
                let first = try point(from: base), second = try point(from: base)
                at = try point(from: base)
                path.addCurve(to: at, control1: first, control2: second)
                handle = second
            case "S":
                let second = try point(from: base)
                at = try point(from: base)
                path.addCurve(to: at, control1: smooth, control2: second)
                handle = second
            case "A":
                let radii = CGSize(width: try number(), height: try number()), turn = try number()
                let isLarge = try flag(), isForward = try flag(), end = try point(from: base)
                Self.addArc(to: path, from: at, to: end, radii: radii, turn: turn * .pi / 180, isLarge: isLarge, isForward: isForward)
                at = end
            case "Z":
                path.closeSubpath()
                at = start
                command = " "
            default:
                throw Fault.unknownCommand(next)
            }
        }
        return path
    }

    private mutating func nextSign() -> Character? {
        while place < text.count, text[place] == "," || text[place].isWhitespace { place += 1 }
        return place < text.count ? text[place] : nil
    }

    private mutating func point(from base: CGPoint) throws -> CGPoint {
        let x = try number(), y = try number()
        return CGPoint(x: base.x + x, y: base.y + y)
    }

    /// A number ends where another begins: at a sign, or at a second point (`.9-.75` and `4.25.5` are two each).
    private mutating func number() throws -> CGFloat {
        guard nextSign() != nil else { throw Fault.missingNumber }
        let from = place
        var hasPoint = false
        while place < text.count {
            let sign = text[place]
            if sign == ".", !hasPoint {
                hasPoint = true
            } else if !(sign.isNumber || place == from && sign == "-") {
                break
            }
            place += 1
        }
        guard let value = Double(String(text[from..<place])) else { throw Fault.missingNumber }
        return CGFloat(value)
    }

    /// The two flags of an arc are one digit each and need nothing between them and what follows.
    private mutating func flag() throws -> Bool {
        guard let sign = nextSign(), sign == "0" || sign == "1" else { throw Fault.missingFlag }
        place += 1
        return sign == "1"
    }

    /// The arc of an ellipse between two points as SVG describes it (SVG 1.1, F.6), in pieces of a quarter turn at most.
    private static func addArc(
        to path: CGMutablePath, from: CGPoint, to end: CGPoint, radii: CGSize, turn: CGFloat, isLarge: Bool, isForward: Bool
    ) {
        guard from != end else { return }
        var rx = abs(radii.width), ry = abs(radii.height)
        guard rx > 0, ry > 0 else { return path.addLine(to: end) }
        let halfX = (from.x - end.x) / 2, halfY = (from.y - end.y) / 2
        let x = cos(turn) * halfX + sin(turn) * halfY, y = cos(turn) * halfY - sin(turn) * halfX
        // Radii too short for the way between the points grow until they reach.
        let reach = x * x / (rx * rx) + y * y / (ry * ry)
        if reach > 1 {
            rx *= reach.squareRoot()
            ry *= reach.squareRoot()
        }
        let below = rx * rx * y * y + ry * ry * x * x
        let away = max(0, rx * rx * ry * ry / below - 1).squareRoot() * (isLarge == isForward ? -1 : 1)
        let middleX = away * rx * y / ry, middleY = -away * ry * x / rx
        let first = atan2((y - middleY) / ry, (x - middleX) / rx)
        var sweep = atan2((-y - middleY) / ry, (-x - middleX) / rx) - first
        if isForward, sweep < 0 { sweep += 2 * .pi }
        if !isForward, sweep > 0 { sweep -= 2 * .pi }

        let place = CGAffineTransform(
            a: rx * cos(turn), b: rx * sin(turn), c: -ry * sin(turn), d: ry * cos(turn),
            tx: cos(turn) * middleX - sin(turn) * middleY + (from.x + end.x) / 2,
            ty: sin(turn) * middleX + cos(turn) * middleY + (from.y + end.y) / 2
        )
        let pieces = max(1, Int((abs(sweep) / (.pi / 2) - 1e-6).rounded(.up))), step = sweep / CGFloat(pieces)
        let handle = 4 / 3 * tan(step / 4)
        for piece in 0..<pieces {
            let a = first + step * CGFloat(piece), b = a + step
            path.addCurve(
                to: piece == pieces - 1 ? end : CGPoint(x: cos(b), y: sin(b)).applying(place),
                control1: CGPoint(x: cos(a) - handle * sin(a), y: sin(a) + handle * cos(a)).applying(place),
                control2: CGPoint(x: cos(b) + handle * sin(b), y: sin(b) - handle * cos(b)).applying(place)
            )
        }
    }
}
