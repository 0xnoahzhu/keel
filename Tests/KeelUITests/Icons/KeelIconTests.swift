import AppKit
import KeelDomain
import Testing
@testable import KeelUI

/// Keel's own icons (`PLAN.md` `A194`): the reader of their paths, their shapes against the prototype's source, and the drawings
/// that were right before and may not change by a pixel.
@Suite("Icons: one set, the prototype's")
@MainActor
struct KeelIconTests {
    // MARK: - The reader, against points worked out by hand

    /// Points on a path, sixty-four to a curve.
    private func points(on path: CGPath) -> [CGPoint] {
        var all: [CGPoint] = [], at = CGPoint.zero
        path.applyWithBlock { step in
            let element = step.pointee, given = element.points
            switch element.type {
            case .moveToPoint, .addLineToPoint:
                at = given[0]
                all.append(at)
            case .addCurveToPoint:
                for part in 1...64 {
                    let t = CGFloat(part) / 64, s = 1 - t
                    let weights = [s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t]
                    all.append(CGPoint(
                        x: weights[0] * at.x + weights[1] * given[0].x + weights[2] * given[1].x + weights[3] * given[2].x,
                        y: weights[0] * at.y + weights[1] * given[0].y + weights[2] * given[1].y + weights[3] * given[2].y
                    ))
                }
                at = given[2]
            default: break
            }
        }
        return all
    }

    private func distance(from point: CGPoint, to path: CGPath) -> CGFloat {
        points(on: path).map { hypot($0.x - point.x, $0.y - point.y) }.min() ?? .infinity
    }

    @Test("The pencil: its rounded end is almost half a circle of 1.95 between (13.75, 3.5) and (16.5, 6.25)")
    func readsPencil() throws {
        let path = try KeelIconPath.read("M13.75 3.5a1.95 1.95 0 012.75 2.75L6.9 15.85l-3.65.9.9-3.65zM12 5.25L14.75 8")
        // Half the way between the ends is 1.9445 long, so the middle of the circle lies 0.1458 behind it and the end stands out 1.8042.
        #expect(distance(from: CGPoint(x: 16.4008, y: 3.5992), to: path) < 0.02)
        // Small letters add up: 6.9 - 3.65 = 3.25, 15.85 + 0.9 = 16.75, and back by (0.9, -3.65).
        #expect(distance(from: CGPoint(x: 3.25, y: 16.75), to: path) < 1e-9)
        #expect(distance(from: CGPoint(x: 4.15, y: 13.1), to: path) < 1e-9)
        #expect(path.currentPoint == CGPoint(x: 14.75, y: 8))
    }

    @Test("The open lock: the shackle rises to (13.625, 3.4268) and comes down at 16.75")
    func readsLock() throws {
        let path = try KeelIconPath.read("M10.5 9.25V6.38a3.13 3.13 0 016.25 0V8")
        // 3.13 squared less 3.125 squared leaves 0.0313: the middle of the circle lies 0.1769 below the ends, the top 2.9531 above.
        #expect(distance(from: CGPoint(x: 13.625, y: 3.4269), to: path) < 0.02)
        #expect(path.currentPoint == CGPoint(x: 16.75, y: 8))
        #expect(abs(path.boundingBoxOfPath.minY - 3.4269) < 0.002)
    }

    @Test("The bell: half a circle over the dome, and the clapper turned the other way")
    func readsBell() throws {
        let path = try KeelIconPath.read("M3.5 14.25c1.25-.9 2-1.75 2-3.25V7.75a4.5 4.5 0 019 0V11c0 1.5.75 2.35 2 3.25zM8.25 16.25a2.25 2.25 0 003.5 0")
        let box = path.boundingBoxOfPath
        #expect(abs(box.minY - 3.25) < 1e-6 && abs(box.minX - 3.5) < 1e-6 && abs(box.maxX - 16.5) < 1e-6)
        // The clapper hangs 2.25 - 1.4142 under its ends.
        #expect(distance(from: CGPoint(x: 10, y: 17.0858), to: path) < 0.02 && abs(box.maxY - 17.0858) < 0.002)
        // After c1.25-.9 2-1.75 2-3.25 the side of the bell starts at (5.5, 11).
        #expect(distance(from: CGPoint(x: 5.5, y: 11), to: path) < 1e-9)
    }

    @Test("The eye: a smooth curve goes on from the handle of the one before it")
    func readsEye() throws {
        let path = try KeelIconPath.read("M3 10c1.65-3.35 4.1-5 7-5s5.35 1.65 7 5")
        // The handle (7.1, 5) mirrored at (10, 5) is (12.9, 5); half the way from there over (15.35, 6.65) to (17, 10):
        #expect(distance(from: CGPoint(x: 13.96875, y: 6.24375), to: path) < 1e-9)
        #expect(path.currentPoint == CGPoint(x: 17, y: 10))
    }

    @Test("Numbers without anything between them, more pairs after a command, and what is not a path")
    func readsTightNumbers() throws {
        #expect(points(on: try KeelIconPath.read("M7.5 4.75L12.75 10 7.5 15.25")).last == CGPoint(x: 7.5, y: 15.25))
        #expect(points(on: try KeelIconPath.read("M1.5.5l-.5.25.25-.5")).last == CGPoint(x: 1.25, y: 0.25))
        #expect(points(on: try KeelIconPath.read("m1 1 2 0v3H0")).last == CGPoint(x: 0, y: 4))
        #expect(throws: KeelIconPath.Fault.unknownCommand("Q")) { try KeelIconPath.read("M0 0Q1 1 2 2") }
        #expect(throws: KeelIconPath.Fault.missingNumber) { try KeelIconPath.read("M0 0L1") }
        #expect(throws: KeelIconPath.Fault.missingFlag) { try KeelIconPath.read("M0 0a1 1 0 2 1 1 1") }
    }

    // MARK: - The shapes, against the source

    @Test("Every icon in use stands in the prototype's sheet, and no other icon is in Keel")
    func isInTheSource() {
        #expect(Set(KeelIcon.allCases.map(\.rawValue)) == Set(IconSourceSheet.names))
        #expect(KeelIcon.shapes.count == KeelIcon.allCases.count)
    }

    @Test("Large on its grid every icon is what macOS makes of the source itself", arguments: KeelIcon.allCases)
    func isTheShapeOfTheSource(icon: KeelIcon) throws {
        let side: CGFloat = 200
        let ours = try IconBitmap(side: side, scale: 1) { KeelDrawing.drawIcon(icon, box: side, in: $0, color: .black, well: .black) }
        let source = try IconBitmap(side: side, scale: 1) { rect in
            IconSourceSheet.picture(of: icon, side: side, ink: .black, well: .black)?
                .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        #expect(source.ink > 100, "the source draws something")
        let far = ours.pixelsApart(from: source, by: 64)
        #expect(far <= Int(source.ink * 0.004), "\(icon.rawValue): \(far) pixels are not those of the source")
    }

    /// The boxes in which the app draws it. A usual icon stays inside; so nothing is cut at the edge of a button.
    @Test("At its sizes an icon has the ink of the source, stands in the same place and stays in its box", arguments: KeelIcon.allCases)
    func hasTheInkOfTheSource(icon: KeelIcon) throws {
        for box in [CGFloat(10), 13, 14, 16, 16.5, 18, 22] {
            let room: CGFloat = 32
            let ours = try IconBitmap(side: room, scale: 8) { KeelDrawing.drawIcon(icon, box: box, in: $0, color: .black, well: .black) }
            let source = try IconBitmap(side: room, scale: 8) { rect in
                IconSourceSheet.picture(of: icon, side: box, ink: .black, well: .black)?
                    .draw(in: rect.insetBy(dx: (room - box) / 2, dy: (room - box) / 2), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            // The same ink inside the same bounds is the same line width too: a line of 1.6 instead of 1.5 has seven percent more.
            #expect(abs(ours.ink / source.ink - 1) < 0.01, "\(icon.rawValue) in \(box): ink \(ours.ink) against \(source.ink)")
            let mine = try #require(ours.inkBounds), theirs = try #require(source.inkBounds)
            for (a, b) in [(mine.minX, theirs.minX), (mine.maxX, theirs.maxX), (mine.minY, theirs.minY), (mine.maxY, theirs.maxY)] {
                #expect(abs(a - b) <= 0.126, "\(icon.rawValue) in \(box): \(mine) against \(theirs)")
            }
            let frame = CGRect(x: (room - box) / 2, y: (room - box) / 2, width: box, height: box)
            #expect(frame.insetBy(dx: -0.13, dy: -0.13).contains(mine), "\(icon.rawValue) leaves its box of \(box): \(mine)")
        }
    }

    @Test("In a view that counts from below an icon is not upside down")
    func standsUprightInEveryView() throws {
        let down = try IconBitmap(side: 20, scale: 2) { KeelDrawing.drawIcon(.bell, box: 20, in: $0, color: .black) }
        let up = try IconBitmap(side: 20, scale: 2, isFlipped: false) { KeelDrawing.drawIcon(.bell, box: 20, in: $0, color: .black) }
        #expect(down.bytes == up.bytes)
    }

    @Test("Turned to the right by quarters: the arrow of what opens points down, left and up")
    func turnsByQuarters() throws {
        // The tip of the arrow is where the ink of a column or a row is shortest: count the ink of the two halves along its way.
        for (turns, isAcross) in [(0, true), (1, false), (2, true), (3, false), (-1, false), (4, true)] {
            for isFlipped in [true, false] {
                let picture = try IconBitmap(side: 16, scale: 4, isFlipped: isFlipped) {
                    KeelDrawing.drawIcon(.disclosure, box: 16, in: $0, color: .black, quarterTurns: turns)
                }
                let box = try #require(picture.inkBounds)
                #expect((box.height > box.width) == isAcross, "\(turns) quarters")
                // The grid holds the arrow from 5.5 to 11: a quarter of a point behind the middle, on the side it points to.
                let ahead = isAcross ? box.midX - 8 : box.midY - 8
                #expect((ahead > 0) == [0, 1, 4].contains(turns), "\(turns) quarters: \(ahead)")
            }
        }
    }

    // MARK: - Names

    @Test("The names that come out of KeelCore, the prototype's own and the older ones of the notices")
    func knowsTheNames() {
        for icon in KeelIcon.allCases { #expect(KeelIcon.named(icon.rawValue) == icon) }
        let older: [String: KeelIcon] = [
            "checkmark": .check, "xmark.octagon": .error, "exclamationmark.triangle": .warning, "wifi.slash": .wifiOff, "pause.circle": .info,
            "person.crop.circle": .info, "arrow.up.arrow.down": .sort, "arrow.down": .arrowDown, "clock": .clock, "bell": .bell, "eye": .eye, "xmark": .xmark
        ]
        for (name, icon) in older { #expect(KeelIcon.named(name) == icon, "\(name)") }
        for name in ["arrow-down-right", "arrow-up-right", "briefcase", "calendar", "candles", "chart-line", "check", "layers", "options", "warning"] {
            #expect(KeelIcon.named(name) != nil, "the preview asks for \(name)")
        }
    }

    @Test("Every symbol of Apple that KeelCore still names has an icon")
    func knowsEveryNameInKeelCore() throws {
        let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/KeelCore")
        let files = try #require(FileManager.default.enumerator(at: core, includingPropertiesForKeys: nil))
        var names: Set<String> = []
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in text.matches(of: /"([a-z0-9]+(?:\.[a-z0-9]+)+)"/) { names.insert(String(match.1)) }
        }
        let symbols = names.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
        #expect(symbols.contains("exclamationmark.triangle") && symbols.contains("info.circle"), "the search finds them")
        for name in symbols.sorted() { #expect(KeelIcon.named(name) != nil, "KeelCore names \(name)") }
    }

    @Test("A name that nobody knows has no icon, and the log says so once")
    func tellsOfAnUnknownNameOnce() {
        final class Sink: LogSink, @unchecked Sendable {
            var entries: [LogEntry] = []
            func take(_ entry: LogEntry) { entries.append(entry) }
            func learn(_ secret: LogPrivate) {}
            func cleaned(_ text: String) -> String { text }
            func setBroker(_ broker: LogBroker) {}
            func setKeelClock(_ clock: (any KeelClock)?) {}
            func nextNumber() -> Int { entries.count }
        }
        let sink = Sink(), before = KeelPressLog.shared.log
        KeelPressLog.shared.log = KeelLog(sink: sink)
        defer { KeelPressLog.shared.log = before }
        for _ in 0..<3 { #expect(KeelIcon.named("no-such-icon-a194") == nil) }
        #expect(sink.entries.filter { $0.event == "unknown-icon" }.count == 1)
    }

    // MARK: - What was right before

    /// The drawing before A194, the one now, its box, and by how many of 255 steps a pixel may differ where the source moved it.
    private struct Kept {
        let name: String
        let icon: KeelIcon
        let side: CGFloat
        let box: CGFloat
        /// How far a pixel may be from before, in steps of 255, at 1x and at 2x: nothing, unless the drawing was a little off the source.
        var most = (0, 0)
        let before: @MainActor (CGRect, NSColor) -> Void
    }

    /// The card went through a picture that was half a pixel off at 1x; the end of the pencil and the corners of the two windows were
    /// curves close to the arcs of the source; the arms of the steps were 3.75 long and are 3.7375.
    private static let kept: [Kept] = [
        Kept(name: "close of a panel", icon: .close, side: 14, box: 14) { IconsBeforeA194.cross(in: $0, radius: 2.8, lineWidth: 1.4, color: $1) },
        Kept(name: "clear of a search field", icon: .clear, side: 18, box: 18) { IconsBeforeA194.cross(in: $0, radius: 2.8, lineWidth: 1.3, color: $1) },
        Kept(name: "card", icon: .card, side: 20, box: 13, most: (107, 0)) { IconsBeforeA194.card(in: $0, side: 13, color: $1) },
        Kept(name: "pencil", icon: .pencil, side: 20, box: 13, most: (28, 36)) { IconsBeforeA194.pencil(in: $0, side: 13, color: $1) },
        Kept(name: "pop out", icon: .popOut, side: 30, box: 16.5, most: (2, 2)) { IconsBeforeA194.popOut(in: $0.insetBy(dx: 6.75, dy: 6.75), color: $1) },
        Kept(name: "pop-up button", icon: .popUpArrows, side: 16, box: 16) { IconsBeforeA194.popUpArrows(in: $0, color: $1) },
        Kept(name: "pull-down button", icon: .pullDownArrow, side: 16, box: 16) { IconsBeforeA194.pullDownArrow(in: $0, color: $1) },
        Kept(name: "minus of a step", icon: .minus, side: 24, box: 13, most: (2, 4)) { IconsBeforeA194.step(in: $0, isPlus: false, color: $1) },
        Kept(name: "plus of a step", icon: .plus, side: 24, box: 13, most: (2, 4)) { IconsBeforeA194.step(in: $0, isPlus: true, color: $1) },
    ]

    @Test("What was right already does not change, at 1x and 2x, dark and light")
    func keepsWhatWasRight() throws {
        for one in Self.kept {
            for scale in [CGFloat(1), 2] {
                for isDark in [true, false] {
                    let ink: NSColor = isDark ? .white.withAlphaComponent(0.92) : .black.withAlphaComponent(0.85)
                    let ground: NSColor = isDark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.96, alpha: 1)
                    let before = try IconBitmap(side: one.side, scale: scale, ground: ground) { one.before($0, ink) }
                    let now = try IconBitmap(side: one.side, scale: scale, ground: ground) { KeelDrawing.drawIcon(one.icon, box: one.box, in: $0, color: ink) }
                    let most = now.largestDifference(from: before)
                    #expect(most <= (scale == 1 ? one.most.0 : one.most.1), "\(one.name) at \(scale)x")
                }
            }
        }
    }
}

/// A small picture in sRGB with its bytes from the top left.
@MainActor
struct IconBitmap {
    let width: Int
    let scale: CGFloat
    let bytes: [UInt8]

    init(side: CGFloat, scale: CGFloat, ground: NSColor? = nil, isFlipped: Bool = true, draw: (CGRect) -> Void) throws {
        let count = Int((side * scale).rounded())
        var read = [UInt8](repeating: 0, count: count * count * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try read.withUnsafeMutableBytes { place in
            let context = try #require(CGContext(
                data: place.baseAddress, width: count, height: count, bitsPerComponent: 8, bytesPerRow: count * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            if isFlipped { context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(count))) }
            context.scaleBy(x: scale, y: scale)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: isFlipped)
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            if let ground {
                ground.setFill()
                rect.fill()
            }
            draw(rect)
        }
        width = count
        self.scale = scale
        bytes = read
    }

    /// The area that is inked, in square points.
    var ink: Double {
        var sum = 0
        for place in stride(from: 3, to: bytes.count, by: 4) { sum += Int(bytes[place]) }
        return Double(sum) / 255 / Double(scale * scale)
    }

    /// The bounds of the ink in points.
    var inkBounds: CGRect? {
        var minX = width, maxX = -1, minY = width, maxY = -1
        for y in 0..<width {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 40 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale, width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    func largestDifference(from other: IconBitmap) -> Int {
        zip(bytes, other.bytes).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }

    func pixelsApart(from other: IconBitmap, by steps: Int) -> Int {
        stride(from: 0, to: min(bytes.count, other.bytes.count), by: 4).filter { place in
            (0..<4).contains { abs(Int(bytes[place + $0]) - Int(other.bytes[place + $0])) > steps }
        }.count
    }
}

/// The drawings of the icons that were right before `A194`, as they stood in `KeelDrawing` on 2026-12-27.
@MainActor
enum IconsBeforeA194 {
    static func cross(in rect: CGRect, radius: CGFloat, lineWidth: CGFloat, color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineCapStyle = .round
        path.move(to: CGPoint(x: rect.midX - radius, y: rect.midY - radius))
        path.line(to: CGPoint(x: rect.midX + radius, y: rect.midY + radius))
        path.move(to: CGPoint(x: rect.midX + radius, y: rect.midY - radius))
        path.line(to: CGPoint(x: rect.midX - radius, y: rect.midY + radius))
        color.setStroke()
        path.stroke()
    }

    static func popUpArrows(in rect: CGRect, color: NSColor) {
        lines(in: rect, [[(-3, -1.5), (0, -4.5), (3, -1.5)], [(-3, 1.5), (0, 4.5), (3, 1.5)]], color: color)
    }

    static func pullDownArrow(in rect: CGRect, color: NSColor) { lines(in: rect, [[(-4, -2), (0, 2), (4, -2)]], color: color) }

    private static func lines(in rect: CGRect, _ lines: [[(CGFloat, CGFloat)]], color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        for line in lines {
            for (index, point) in line.enumerated() {
                let at = CGPoint(x: rect.midX + point.0, y: rect.midY + point.1)
                if index == 0 { path.move(to: at) } else { path.line(to: at) }
            }
        }
        color.setStroke()
        path.stroke()
    }

    static func step(in rect: CGRect, isPlus: Bool, color: NSColor) {
        let path = NSBezierPath(), arm: CGFloat = 3.75
        path.lineWidth = 0.975
        path.lineCapStyle = .round
        path.move(to: CGPoint(x: rect.midX - arm, y: rect.midY))
        path.line(to: CGPoint(x: rect.midX + arm, y: rect.midY))
        if isPlus {
            path.move(to: CGPoint(x: rect.midX, y: rect.midY - arm))
            path.line(to: CGPoint(x: rect.midX, y: rect.midY + arm))
        }
        color.setStroke()
        path.stroke()
    }

    static func pencil(in rect: CGRect, side: CGFloat, color: NSColor) {
        let scale = side / 20
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - 10) * scale, y: rect.midY + (y - 10) * scale) }
        let path = NSBezierPath()
        path.lineWidth = 1.5 * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: at(13.75, 3.5))
        path.curve(to: at(16.5, 6.25), controlPoint1: at(15.35, 1.95), controlPoint2: at(18.05, 4.65))
        path.line(to: at(6.9, 15.85))
        path.line(to: at(3.25, 16.75))
        path.line(to: at(4.15, 13.1))
        path.close()
        path.move(to: at(12, 5.25))
        path.line(to: at(14.75, 8))
        color.setStroke()
        path.stroke()
    }

    /// Through a picture used as a mask, as the button beside Day P&L drew it.
    static func card(in rect: CGRect, side: CGFloat, color: NSColor) {
        let image = NSImage(size: CGSize(width: side, height: side), flipped: true) { bounds in
            cardLines(in: bounds, side: side)
            return true
        }
        image.isTemplate = true
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let target = CGRect(x: rect.midX - side * 0.5, y: rect.midY - side * 0.5, width: side, height: side)
        var proposed = target
        guard let mask = image.cgImage(forProposedRect: &proposed, context: NSGraphicsContext.current, hints: nil) else { return }
        context.saveGState()
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: CGRect(origin: .zero, size: target.size), mask: mask)
        color.setFill()
        context.fill(CGRect(origin: .zero, size: target.size))
        context.restoreGState()
    }

    private static func cardLines(in rect: CGRect, side: CGFloat) {
        let scale = side / 20
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.midX + (x - 10) * scale, y: rect.midY + (y - 10) * scale) }
        let corner = at(4.25, 2.75), end = at(15.75, 17.25)
        let card = NSBezierPath(
            roundedRect: CGRect(x: corner.x, y: corner.y, width: end.x - corner.x, height: end.y - corner.y), xRadius: 2.25 * scale, yRadius: 2.25 * scale
        )
        let lines = NSBezierPath()
        lines.move(to: at(6.75, 10.5))
        lines.line(to: at(9, 8.25))
        lines.line(to: at(10.75, 9.75))
        lines.line(to: at(13.25, 6.75))
        lines.move(to: at(7, 13.75))
        lines.line(to: at(13, 13.75))
        NSColor.black.setStroke()
        for path in [card, lines] {
            path.lineWidth = 1.5 * scale
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    static func popOut(in rect: CGRect, color: NSColor) {
        let unit = rect.width / 20
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        let sign = NSBezierPath()
        sign.appendRoundedRect(CGRect(origin: point(7, 3.25), size: CGSize(width: 9.75 * unit, height: 8.5 * unit)), xRadius: 2 * unit, yRadius: 2 * unit)
        sign.move(to: point(7, 5.75))
        sign.line(to: point(16.75, 5.75))
        sign.move(to: point(4.5, 8.4))
        sign.curve(to: point(3.25, 10.25), controlPoint1: point(3.75, 8.7), controlPoint2: point(3.25, 9.4))
        sign.line(to: point(3.25, 14.75))
        sign.curve(to: point(5.25, 16.75), controlPoint1: point(3.25, 15.85), controlPoint2: point(4.15, 16.75))
        sign.line(to: point(11, 16.75))
        sign.curve(to: point(13, 14.75), controlPoint1: point(12.1, 16.75), controlPoint2: point(13, 15.85))
        sign.line(to: point(13, 14.25))
        sign.lineWidth = 1.5 * unit
        sign.lineCapStyle = .round
        color.setStroke()
        sign.stroke()
    }
}
