import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelUI

/// The sheets of A194: every button that shows only an icon, as the prototype has it, as it was, and as it is. The first column is
/// drawn by macOS from the prototype's own icon sheet, the second is cut out of the pictures of A189, the third is Keel's own control
/// on real glass. They need the folder of samples beside the repository and are left out where it is missing.
@MainActor
@Suite(.serialized)
struct IconSheetTests {
    private static let tile = CGSize(width: 60, height: 44)
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    nonisolated private static let samples = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("sample/icons")
    nonisolated private static var hasSamples: Bool {
        FileManager.default.fileExists(atPath: samples.appendingPathComponent("a189-icons-dark-1.png").path)
    }

    private enum Ground { case page, panel }
    private enum Ink { case glass, text, quiet, star }

    /// The button of the prototype: which icon, the side of its box, the size of the button, and whether it is glass.
    private struct Source {
        var icons: [(String, CGFloat)]
        var box: CGFloat
        var size: CGSize
        var ink = Ink.glass
        var isGlass = true
        var isVertical = false
        var hasWell = false
        /// Instead of an icon alone: the middle of the control in a photograph of a whole window of the prototype. The thin line
        /// between two halves stands in its windows and not in its icon sheet.
        var photograph: (name: String, middle: CGPoint)?

        init(_ icon: String, _ box: CGFloat, _ width: CGFloat, _ height: CGFloat? = nil, ink: Ink = .glass, isGlass: Bool = true) {
            icons = [(icon, 0)]
            self.box = box
            size = CGSize(width: width, height: height ?? width)
            self.ink = ink
            self.isGlass = isGlass
        }
    }

    private struct Row {
        let name: String
        let sizes: String
        /// Sheet and row of the picture of A189.
        let before: (Int, Int)
        let ground: Ground
        let source: Source
        let now: @MainActor (CGRect, KeelTheme) -> NSView
    }

    private static func centered(_ view: NSView, _ size: CGSize, in host: CGRect) -> NSView {
        view.frame = CGRect(x: host.midX - size.width / 2, y: host.midY - size.height / 2, width: size.width, height: size.height)
        return view
    }

    private static func button(
        _ icon: KeelIcon, _ size: KeelIconButton.SizeStyle, box: CGFloat? = nil, height: CGFloat? = nil, bordered: Bool = false,
        glass: KeelButtonGlass = .regular
    ) -> @MainActor (CGRect, KeelTheme) -> NSView {
        { host, theme in
            let view = KeelIconButton(
                icon: icon, accessibilityTitle: "", sizeStyle: size, iconBox: box, isBordered: bordered, theme: theme, glass: glass
            )
            let size = view.intrinsicContentSize
            return centered(view, CGSize(width: size.width, height: height ?? size.height), in: host)
        }
    }

    private static func toolbar(_ icon: KeelIcon) -> @MainActor (CGRect, KeelTheme) -> NSView {
        { host, theme in
            let group = KeelGlassCapsuleGroup(items: [KeelGlassCapsuleItem(id: "one", icon: icon, accessibilityLabel: "")], theme: theme)
            return centered(group, group.intrinsicContentSize, in: host)
        }
    }

    /// A place that a page draws by itself, on the glass that stands behind it there.
    private static func drawn(
        _ width: CGFloat, _ height: CGFloat? = nil, isGlass: Bool = true, _ draw: @escaping @MainActor (CGRect, KeelTheme) -> Void
    ) -> @MainActor (CGRect, KeelTheme) -> NSView {
        { host, theme in
            let size = CGSize(width: width, height: height ?? width)
            guard isGlass else {
                let view = KeelPaintView(frame: host)
                view.onDraw = { draw(CGRect(x: $0.midX - size.width / 2, y: $0.midY - size.height / 2, width: size.width, height: size.height), theme) }
                return view
            }
            let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
            body.onDraw = { draw($0, theme) }
            return centered(body, size, in: host)
        }
    }

    private static func segment(_ icon: KeelIcon) -> @MainActor (CGRect, KeelTheme) -> NSView {
        { host, theme in
            let control = KeelSegmentedControl(
                segments: [KeelSegmentItem(id: "list", icon: .list, accessibilityLabel: ""), KeelSegmentItem(id: "grid", icon: .grid, accessibilityLabel: "")],
                selectedId: "list", size: .largeCapsule, theme: theme
            )
            let size = control.intrinsicContentSize
            control.frame = CGRect(
                x: host.midX - size.width * (icon == .list ? 0.25 : 0.75), y: host.midY - size.height / 2, width: size.width, height: size.height
            )
            return control
        }
    }

    private static var rows: [Row] {
        let pair = Source("minus", 13, 48, 26), stepper = Source("chevron-up", 10, 18, 26)
        var signs = pair, arrows = stepper, clear = Source("clear", 18, 18, ink: .quiet, isGlass: false)
        signs.icons = [("minus", -12), ("plus", 12)]
        arrows.icons = [("chevron-up", -6), ("chevron-down", 6)]
        arrows.isVertical = true
        signs.photograph = ("order-window", CGPoint(x: 902, y: 275))
        arrows.photograph = ("new-alert", CGPoint(x: 888, y: 525))
        clear.hasWell = true
        return [
            Row(name: "Show or hide the side bar", sizes: "36; icon 22", before: (1, 0), ground: .page, source: Source("sidebar", 22, 36), now: toolbar(.sidebar)),
            Row(name: "Notifications", sizes: "36; icon 22", before: (1, 1), ground: .page, source: Source("bell", 22, 36), now: toolbar(.bell)),
            Row(name: "Notifications, Do Not Disturb", sizes: "36; icon 22", before: (1, 2), ground: .page, source: Source("bell-slash", 22, 36), now: toolbar(.bellSlash)),
            Row(name: "Lock Keel", sizes: "36; icon 22", before: (1, 3), ground: .page, source: Source("lock-open", 22, 36), now: toolbar(.lockOpen)),
            Row(name: "Make Card", sizes: "20 to 24; icon 13", before: (1, 4), ground: .page, source: Source("card", 13, 24), now: button(.card, .regular24)),
            Row(name: "List as tiles", sizes: "26; icon 13", before: (1, 5), ground: .page, source: Source("grid", 13, 26), now: button(.grid, .medium26)),
            Row(name: "Add a symbol", sizes: "26; icon 13", before: (1, 6), ground: .page, source: Source("plus", 13, 26), now: button(.plus, .medium26)),
            Row(name: "Rename a list, edit an alert", sizes: "20 to 24; icon 13", before: (1, 7), ground: .panel, source: Source("pencil", 13, 24), now: button(.pencil, .regular24)),
            Row(name: "Delete a list, an alert", sizes: "20 to 24; icon 13", before: (1, 8), ground: .panel, source: Source("trash", 13, 24), now: button(.trash, .regular24)),
            Row(name: "Delete a notification", sizes: "24 to 26; icon 13", before: (1, 9), ground: .page, source: Source("trash", 13, 26), now: button(.trash, .medium26, bordered: true)),
            Row(name: "Portfolio as a list", sizes: "45 x 30; icon 16.5", before: (1, 10), ground: .page, source: Source("list", 16.5, 45, 30), now: segment(.list)),
            Row(name: "Portfolio as a gallery", sizes: "45 x 30; icon 16.5", before: (1, 11), ground: .page, source: Source("grid", 16.5, 45, 30), now: segment(.grid)),
            Row(name: "Preview", sizes: "30; icon 16.5", before: (1, 12), ground: .page, source: Source("eye", 16.5, 30), now: button(.eye, .bar30, bordered: true)),
            Row(name: "Show an order on the chart", sizes: "22 to 24; icon 13", before: (1, 13), ground: .page, source: Source("chart-line", 13, 24), now: drawn(24) {
                PortfolioRowButtonSign.icon(.chartLine).draw(in: $0, color: $1.glassInk)
            }),
            Row(name: "Drop a change that waits", sizes: "no glass; icon 13", before: (1, 15), ground: .page, source: Source("xmark", 13, 20, ink: .text, isGlass: false), now: drawn(20, isGlass: false) {
                KeelDrawing.drawIcon(.xmark, box: 13, in: $0, color: $1.accent)
            }),
            Row(name: "Hide a column", sizes: "20; icon 13", before: (1, 16), ground: .panel, source: Source("xmark", 13, 20), now: button(.xmark, .compact20)),
            Row(name: "Show a column", sizes: "20; icon 13", before: (1, 17), ground: .panel, source: Source("plus", 13, 20), now: button(.plus, .compact20)),
            Row(name: "Set in a window of its own", sizes: "30; icon 16.5", before: (1, 18), ground: .page, source: Source("pop-out", 16.5, 30), now: button(.popOut, .bar30)),
            Row(name: "Open a chart in Trade", sizes: "20 to 24; icon 13", before: (1, 19), ground: .page, source: Source("arrow-up-right", 13, 24), now: button(.arrowUpRight, .regular24)),
            Row(name: "Take a chart out of the set", sizes: "20; icon 13", before: (1, 20), ground: .page, source: Source("xmark", 13, 20), now: button(.xmark, .compact20)),
            Row(name: "Dismiss a notification", sizes: "20 to 24; icon 13", before: (1, 20), ground: .page, source: Source("xmark", 13, 24), now: button(.xmark, .regular24)),
            Row(name: "Pin an interval", sizes: "no glass; icon 13", before: (2, 0), ground: .panel, source: Source("star", 13, 20, ink: .quiet, isGlass: false), now: drawn(20, isGlass: false) {
                KeelDrawing.drawIcon(.star, box: 13, in: $0, color: $1.muted)
            }),
            Row(name: "Interval is pinned", sizes: "no glass; icon 13", before: (2, 1), ground: .panel, source: Source("star-fill", 13, 20, ink: .star, isGlass: false), now: drawn(20, isGlass: false) {
                KeelDrawing.drawIcon(.starFill, box: 13, in: $0, color: $1.warningFill)
            }),
            Row(name: "Drop a dragged line", sizes: "18; icon 13", before: (2, 2), ground: .page, source: Source("xmark", 13, 18), now: drawn(18) {
                KeelDrawing.drawIcon(.xmark, box: 13, in: $0, color: $1.glassInk)
            }),
            Row(name: "Day, month, expiry before", sizes: "24; icon 13", before: (2, 3), ground: .page, source: Source("chevron-left", 13, 24), now: button(.chevronLeft, .regular24)),
            Row(name: "Day, month, expiry after", sizes: "24; icon 13", before: (2, 4), ground: .page, source: Source("chevron-right", 13, 24), now: button(.chevronRight, .regular24)),
            Row(name: "Play", sizes: "24; icon 13", before: (2, 5), ground: .page, source: Source("play", 13, 24), now: button(.play, .regular24)),
            Row(name: "Pause", sizes: "24; icon 13", before: (2, 6), ground: .page, source: Source("pause", 13, 24), now: button(.pause, .regular24)),
            Row(name: "Hide the details", sizes: "24; icon 13", before: (2, 7), ground: .page, source: Source("chevron-down", 13, 24), now: button(.chevronDown, .regular24)),
            Row(name: "Leg: one less", sizes: "24 as it was; icon 13", before: (2, 8), ground: .page, source: Source("minus", 13, 24), now: drawn(24) {
                KeelDrawing.drawIcon(.minus, box: 13, in: $0, color: $1.glassInk)
            }),
            Row(name: "Leg: one more", sizes: "24 as it was; icon 13", before: (2, 9), ground: .page, source: Source("plus", 13, 24), now: drawn(24) {
                KeelDrawing.drawIcon(.plus, box: 13, in: $0, color: $1.glassInk)
            }),
            Row(name: "Leg: take out", sizes: "24 as it was; icon 13", before: (2, 10), ground: .page, source: Source("xmark", 13, 24), now: drawn(24) {
                KeelDrawing.drawIcon(.xmark, box: 13, in: $0, color: $1.glassInk)
            }),
            Row(name: "Close a panel", sizes: "14; icon 14", before: (2, 11), ground: .panel, source: Source("close", 14, 14, ink: .quiet), now: { host, theme in
                let view = KeelPanelCloseButton(spokenTitle: "Close", theme: theme)
                return centered(view, view.frame.size, in: host)
            }),
            Row(name: "Preview: More", sizes: "32 to 30 x 32; icon 16", before: (2, 12), ground: .panel, source: Source("ellipsis", 16, 30, 32), now: drawn(30, 32) {
                KeelDrawing.drawIcon(.ellipsis, box: 16, in: $0, color: $1.glassInk)
            }),
            Row(name: "Notification settings", sizes: "30; icon 16", before: (2, 13), ground: .panel, source: Source("gear", 16, 30), now: button(.gear, .bar30, box: 16, bordered: true)),
            Row(name: "Mark All Read, narrow page", sizes: "24; icon 16", before: (2, 14), ground: .page, source: Source("envelope-open", 16, 24), now: button(.envelopeOpen, .regular24, box: 16, bordered: true)),
            Row(name: "New Alert: number up, down", sizes: "20 to 18 x 26; icon 10", before: (2, 15), ground: .panel, source: arrows, now: { host, theme in
                centered(AlertNumberStepper(theme: theme), CGSize(width: 20, height: 26), in: host)
            }),
            Row(name: "Number fields: less, more", sizes: "48 x 26; icon 13", before: (2, 16), ground: .panel, source: signs, now: { host, theme in
                let field = KeelNumberField(value: 1, theme: theme)
                let view = centered(field, CGSize(width: 160, height: field.intrinsicContentSize.height), in: host)
                view.frame.origin.x = host.midX - 160 + 24
                return view
            }),
            Row(name: "Lock screen stocks: add", sizes: "24 x 26; icon 13", before: (2, 17), ground: .panel, source: Source("plus", 13, 24, 26), now: button(.plus, .regular24, height: 26)),
            Row(name: "Lock screen stocks: remove", sizes: "24 x 26; icon 13", before: (2, 18), ground: .panel, source: Source("minus", 13, 24, 26), now: button(.minus, .regular24, height: 26)),
            Row(name: "Take a chip away", sizes: "18; icon 13", before: (2, 19), ground: .panel, source: Source("xmark", 13, 18), now: drawn(18) {
                KeelDrawing.drawIcon(.xmark, box: 13, in: $0, color: $1.glassInk)
            }),
            Row(name: "Clear a search field", sizes: "18; icon 18", before: (2, 20), ground: .panel, source: clear, now: { host, theme in
                let field = KeelSearchField(placeholder: "", theme: theme)
                field.text = "NVDA"
                let view = centered(field, CGSize(width: 160, height: field.intrinsicContentSize.height), in: host)
                view.frame.origin.x = host.midX - 160 + 17
                return view
            })
        ]
    }

    // MARK: Pictures

    private static func photo(dark: Bool, ground: Ground, _ make: (CGRect, KeelTheme) -> NSView) throws -> CGImage {
        let window = GlassHiddenWindow(size: tile, dark: dark)
        defer { window.finish() }
        let theme = KeelTheme.default
        let page = KeelPaintView(frame: CGRect(origin: .zero, size: tile))
        page.wantsLayer = true
        page.onDraw = { rect in
            (ground == .page ? theme.background : theme.panel).setFill()
            rect.fill()
        }
        window.contentView = page
        page.addSubview(make(page.bounds, theme))
        page.layoutSubtreeIfNeeded()
        GlassStage.pass(0.06)
        let shot = try #require(GlassCamera.photo(page, scale: 2))
        let provider = try #require(CGDataProvider(data: Data(shot.bytes) as CFData)), space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        return try #require(CGImage(
            width: shot.width, height: shot.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: shot.width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
    }

    /// The prototype's button: its icon drawn by macOS from the prototype's own sheet, on glass as large as the prototype's.
    private static func prototype(_ source: Source, symbols: String, dark: Bool, ground: Ground) throws -> CGImage {
        try photo(dark: dark, ground: ground) { host, theme in
            drawn(source.size.width, source.size.height, isGlass: source.isGlass) { rect, theme in
                let ink = switch source.ink {
                case .glass: theme.glassInk
                case .text: theme.accent
                case .quiet: source.icons[0].0 == "close" ? theme.glassSecondaryInk : theme.muted
                case .star: theme.warningFill
                }
                for (name, offset) in source.icons {
                    let middle = CGPoint(x: rect.midX + (source.isVertical ? 0 : offset), y: rect.midY + (source.isVertical ? offset : 0))
                    let room = CGRect(x: middle.x - 16, y: middle.y - 16, width: 32, height: 32)
                    svg(name, in: symbols, side: source.box, room: 32, ink: ink, well: theme.controlSubtleFill)?.draw(
                        in: room,
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
                    )
                }
            }(host, theme)
        }
    }

    /// The icon `side` wide in the middle of a picture `room` wide: a picture that starts between two pixels would be drawn blurred.
    private static func svg(_ name: String, in symbols: String, side: CGFloat, room: CGFloat, ink: NSColor, well: NSColor) -> NSImage? {
        guard let start = symbols.range(of: "<symbol id=\"k-\(name)\""),
              let end = symbols.range(of: "</symbol>", range: start.lowerBound..<symbols.endIndex) else { return nil }
        let edge = (room - side) / 2
        let text = String(symbols[start.lowerBound..<end.lowerBound])
            .replacingOccurrences(
                of: "<symbol ",
                with: "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(room)\" height=\"\(room)\"><svg x=\"\(edge)\" y=\"\(edge)\" width=\"\(side)\" height=\"\(side)\" "
            )
            .replacingOccurrences(of: "currentColor", with: web(ink)).replacingOccurrences(of: "var(--ctl-f)", with: web(well)) + "</svg></svg>"
        return NSImage(data: Data(text.utf8))
    }

    private static func web(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "none" }
        return String(format: "rgba(%.0f,%.0f,%.0f,%.3f)", c.redComponent * 255, c.greenComponent * 255, c.blueComponent * 255, c.alphaComponent)
    }

    private static func picture(_ url: URL) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    @Test("A194: prototype, before and after, side by side", .enabled(if: hasSamples), arguments: [true, false])
    func sheets(dark: Bool) throws {
        let mode = dark ? "dark" : "light"
        var symbols = try String(contentsOf: Self.samples.appendingPathComponent("keel-icons.html"), encoding: .utf8)
        let account = try String(contentsOf: Self.samples.appendingPathComponent("parts/account.html"), encoding: .utf8)
        let frame = try #require(account.range(of: #"<rect x="4\.25".*?/><path d="[^"]+"/>"#, options: .regularExpression))
        symbols += "<symbol id=\"k-card\" viewBox=\"0 0 20 20\"><g fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.5\" "
            + "stroke-linecap=\"round\" stroke-linejoin=\"round\">\(account[frame])</g></symbol>"
        let old = try [1, 2].map { try Self.picture(Self.samples.appendingPathComponent("a189-icons-\(mode)-\($0).png")) }

        var pictures: [(Row, [CGImage])] = []
        try GlassStage.withActiveStage {
            for row in Self.rows {
                let y = 62 + 52 * row.before.1
                let before = try #require(old[row.before.0 - 1].cropping(to: CGRect(x: 612, y: y * 2, width: 120, height: 88)))
                let model = try row.source.photograph.map { photograph in
                    let whole = try Self.picture(Self.samples.appendingPathComponent("proto/\(photograph.name)-\(mode).png"))
                    let place = CGRect(x: photograph.middle.x - Self.tile.width / 2, y: photograph.middle.y - Self.tile.height / 2, width: Self.tile.width, height: Self.tile.height)
                    return try #require(whole.cropping(to: place.applying(CGAffineTransform(scaleX: 2, y: 2))))
                } ?? Self.prototype(row.source, symbols: symbols, dark: dark, ground: row.ground)
                pictures.append((row, [
                    model,
                    before,
                    try Self.photo(dark: dark, ground: row.ground, row.now)
                ]))
            }
        }
        let folder = Self.root.appendingPathComponent(".build/pictures-of-mine")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let half = (pictures.count + 1) / 2
        for (number, part) in [Array(pictures.prefix(half)), Array(pictures.dropFirst(half))].enumerated() {
            try Self.write(part, dark: dark, title: "A194, buttons that show only an icon, \(mode), \(number + 1) of 2",
                           to: folder.appendingPathComponent("a194-icons-\(mode)-\(number + 1).png"))
        }
    }

    /// Two blocks beside each other; every picture twice as large as on a Retina screen, point for point.
    private static func write(_ rows: [(Row, [CGImage])], dark: Bool, title: String, to url: URL) throws {
        let perBlock = (rows.count + 1) / 2, rowHeight: CGFloat = 92, blockWidth: CGFloat = 580
        let size = CGSize(width: blockWidth * 2 + 12, height: 62 + rowHeight * CGFloat(perBlock) + 26)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let base = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        let cg = base.cgContext
        cg.translateBy(x: 0, y: size.height * 2)
        cg.scaleBy(x: 2, y: -2)
        cg.interpolationQuality = .none
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let ink = dark ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 0.1, alpha: 1), quiet = dark ? NSColor(white: 0.66, alpha: 1) : NSColor(white: 0.38, alpha: 1)
        (dark ? NSColor(srgbRed: 0.085, green: 0.09, blue: 0.11, alpha: 1) : NSColor(srgbRed: 0.965, green: 0.968, blue: 0.978, alpha: 1)).setFill()
        CGRect(origin: .zero, size: size).fill()
        func say(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ side: NSTextAlignment = .left) {
            KeelTypography.drawSingleLine(
                text, in: CGRect(x: x, y: y, width: width, height: 20), font: KeelTypography.systemFont(ofSize: size, weight: weight), color: color, alignment: side
            )
        }
        say(title, 14, 8, 900, 15, .bold, ink)
        for (index, row) in rows.enumerated() {
            let left = CGFloat(index / perBlock) * (blockWidth + 12), y = 58 + CGFloat(index % perBlock) * rowHeight
            if index % perBlock == 0 {
                for (column, name) in ["Prototype", "Before", "After"].enumerated() {
                    say(name, left + 192 + CGFloat(column) * 128, 34, 120, 12, .semibold, quiet, .center)
                }
            }
            say(row.0.name, left + 14, y + 24, 176, 12.5, .semibold, ink)
            say(row.0.sizes, left + 14, y + 44, 176, 11, .regular, quiet)
            for (column, image) in row.1.enumerated() {
                let place = CGRect(x: left + 192 + CGFloat(column) * 128, y: y + 2, width: 120, height: 88)
                cg.saveGState()
                cg.translateBy(x: place.minX, y: place.maxY)
                cg.scaleBy(x: 1, y: -1)
                cg.draw(image, in: CGRect(origin: .zero, size: place.size))
                cg.restoreGState()
            }
        }
        say("Every picture is twice its size on a Retina screen. Prototype: drawn by macOS from keel-icons.html on Keel's glass and in Keel's colors. "
            + "Up, down, less and more: from photographs of its windows. Before: cut from the pictures of A189, where some buttons stood smaller than in Keel. After: Keel now.", 14, size.height - 22, size.width - 28, 11, .regular, quiet)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
