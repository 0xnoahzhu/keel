import AppKit
@testable import KeelUI
import QuartzCore
import Testing
@testable import KeelApp

/// A window plays back what a view has drawn, and then cuts every filled path once more, softly, at its bounds. Round dots lost their rim
/// that way and looked square and close together in Preview: More, while every picture drawn in memory showed them round.
@MainActor
@Suite(.serialized)
struct IconRimInWindowTests {
    private static let cell: CGFloat = 24

    /// A view that draws nothing else: only then does macOS keep the drawing itself and play it back, as for every icon of the app.
    private final class Drawing: KeelFlippedView {
        let ink: (CGRect) -> Void

        init(x: CGFloat, ink: @escaping (CGRect) -> Void) {
            self.ink = ink
            super.init(frame: CGRect(x: x, y: 0, width: cell, height: cell))
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) { ink(bounds) }
    }

    /// The largest difference of a pixel between what a window shows of `draw` and what it shows of a picture of it made in memory.
    private func difference(_ draw: @escaping (CGRect) -> Void) throws -> Int {
        let side = Int(Self.cell * 2)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.concatenate(CGAffineTransform(a: 2, b: 0, c: 0, d: -2, tx: 0, ty: CGFloat(side)))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(CGRect(x: 0, y: 0, width: Self.cell, height: Self.cell))
        NSGraphicsContext.restoreGraphicsState()
        let picture = try #require(context.makeImage())
        let window = GlassHiddenWindow(size: CGSize(width: Self.cell * 2, height: Self.cell), dark: false)
        defer { window.finish() }
        let ground = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: Self.cell * 2, height: Self.cell))
        ground.wantsLayer = true
        ground.layer?.backgroundColor = .white
        window.contentView = ground
        ground.addSubview(Drawing(x: 0, ink: draw))
        ground.addSubview(Drawing(x: Self.cell) { rect in
            NSImage(cgImage: picture, size: rect.size).draw(
                in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
            )
        })
        GlassStage.pass(0.05)
        let shot = try #require(GlassCamera.photo(ground, scale: 2))
        var far = 0, inked = 0
        for y in 0..<side {
            for x in 0..<side {
                let left = (y * shot.width + x) * 4, right = left + side * 4
                inked = max(inked, 255 - Int(shot.bytes[left]))
                for part in 0..<3 { far = max(far, abs(Int(shot.bytes[left + part]) - Int(shot.bytes[right + part]))) }
            }
        }
        #expect(inked > 200, "the window shows it")
        return far
    }

    @Test("The rim of every filled part is whole in a window")
    func keepsItsRim() throws {
        try GlassStage.withActiveStage {
            for icon in [KeelIcon.ellipsis, .info, .warning, .list, .grip, .wifiOff, .keyboard, .candles] {
                for box in [CGFloat(13), 16, 18] {
                    let far = try difference { KeelDrawing.drawIcon(icon, box: box, in: $0, color: .black) }
                    #expect(far <= 6, "\(icon.rawValue) in \(box): \(far)")
                }
            }
        }
    }

    @Test("The same dot without room around it does lose its rim: the measurement sees the fault")
    func seesTheFault() throws {
        try GlassStage.withActiveStage {
            let dots = try #require(KeelIcon.shapes[.ellipsis]?.parts.first?.path.componentsSeparated().filter { $0.boundingBoxOfPath.width > 0 })
            #expect(dots.count == 3)
            let far = try difference { rect in
                guard let context = NSGraphicsContext.current?.cgContext else { return }
                context.saveGState()
                context.translateBy(x: rect.midX - 8, y: rect.midY - 8)
                context.scaleBy(x: 0.8, y: 0.8)
                context.setFillColor(NSColor.black.cgColor)
                for dot in dots { context.addPath(dot) }
                context.fillPath()
                context.restoreGState()
            }
            #expect(far > 20, "it differs by \(far) only")
        }
    }
}
