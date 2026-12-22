import AppKit
import Foundation

/// Errors thrown by `OffscreenRenderer`.
public enum OffscreenRenderError: Error, Sendable, Equatable {
    case invalidSize(width: Double, height: Double)
    case unsupportedAppearance(String)
    case bitmapAllocationFailed
    case pngEncodingFailed
}

/// Summary statistics of an offscreen-rendered bitmap used by unit tests and snapshot checks (`check-snapshots.py`).
public struct RenderedImageMetrics: Sendable, Hashable {
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let pointSize: CGSize
    public let distinctQuantizedColors: Int
    public let meanBrightness: Double

    public init(
        pixelWidth: Int,
        pixelHeight: Int,
        pointSize: CGSize,
        distinctQuantizedColors: Int,
        meanBrightness: Double
    ) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.pointSize = pointSize
        self.distinctQuantizedColors = distinctQuantizedColors
        self.meanBrightness = meanBrightness
    }

    public var isBlank: Bool {
        distinctQuantizedColors < 8
    }
}

/// Headless 2x Retina renderer drawing any AppKit `NSView` hierarchy in light (`.aqua`) and dark (`.darkAqua`)
/// without creating or ordering a window on screen (`RULES.md` Rule 15, `PLAN.md` A13 item 6).
///
/// While rendering offscreen, `OffscreenRenderer.isRenderingOffscreen` is `true` so Liquid Glass surfaces draw
/// their measured plain Graphite fill instead of relying on a window backdrop.
@MainActor
public enum OffscreenRenderer {
    /// True during an active `OffscreenRenderer` capture pass.
    public private(set) static var isRenderingOffscreen: Bool = false

    private static var didConfigureHeadlessProcess = false

    /// Configures `NSApplication` with `.prohibited` activation policy so headless tests and `--snapshot` runs
    /// never show a Dock icon, menu bar, or keyboard focus steal (`ANSWERS.md`, Rule 15).
    public static func prepareHeadlessApplication() {
        guard !didConfigureHeadlessProcess else { return }
        didConfigureHeadlessProcess = true
        let app = NSApplication.shared
        if app.activationPolicy() != .prohibited {
            _ = app.setActivationPolicy(.prohibited)
        }
    }

    /// Renders `view` into a 2x (by default) `NSBitmapImageRep` under `appearanceName` without opening a window.
    public static func renderBitmap(
        view: NSView,
        size explicitSize: CGSize? = nil,
        appearance appearanceName: NSAppearance.Name,
        scale: CGFloat = 2.0
    ) throws -> NSBitmapImageRep {
        prepareHeadlessApplication()

        let targetSize: CGSize
        if let explicitSize {
            targetSize = explicitSize
        } else if view.bounds.width > 0, view.bounds.height > 0 {
            targetSize = view.bounds.size
        } else {
            let fitting = view.fittingSize
            targetSize = fitting
        }

        guard targetSize.width >= 1, targetSize.height >= 1, scale > 0 else {
            throw OffscreenRenderError.invalidSize(
                width: Double(targetSize.width),
                height: Double(targetSize.height)
            )
        }

        guard let appearance = NSAppearance(named: appearanceName) else {
            throw OffscreenRenderError.unsupportedAppearance(appearanceName.rawValue)
        }

        let pixelWidth = max(1, Int((targetSize.width * scale).rounded()))
        let pixelHeight = max(1, Int((targetSize.height * scale).rounded()))

        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )?.retagging(with: .sRGB) else {  // calibrated means the old generic RGB with gamma 1.8: the numbers in the file would be darker
            throw OffscreenRenderError.bitmapAllocationFailed
        }
        bitmap.size = targetSize

        let previousAppearance = view.appearance
        let previousTranslatesMask = view.translatesAutoresizingMaskIntoConstraints
        let previousFrame = view.frame
        let wasRenderingOffscreen = isRenderingOffscreen

        isRenderingOffscreen = true
        defer {
            isRenderingOffscreen = wasRenderingOffscreen
            view.appearance = previousAppearance
            view.translatesAutoresizingMaskIntoConstraints = previousTranslatesMask
            if explicitSize != nil && previousFrame.width > 0 && previousFrame.height > 0 && previousFrame.size != targetSize {
                view.frame = previousFrame
            }
        }

        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = CGRect(origin: .zero, size: targetSize)
        view.appearance = appearance

        appearance.performAsCurrentDrawingAppearance {
            markSubtreeNeedsDisplay(view)
            view.layoutSubtreeIfNeeded()
            view.cacheDisplay(in: view.bounds, to: bitmap)
        }

        return bitmap
    }

    /// Renders `view` into PNG `Data` at `scale` (default `2.0`) under `appearanceName`.
    public static func renderPNGData(
        view: NSView,
        size: CGSize? = nil,
        appearance appearanceName: NSAppearance.Name,
        scale: CGFloat = 2.0
    ) throws -> Data {
        let bitmap = try renderBitmap(
            view: view,
            size: size,
            appearance: appearanceName,
            scale: scale
        )
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw OffscreenRenderError.pngEncodingFailed
        }
        return png
    }

    /// Renders `view` in both `.aqua` (`<name>-light.png`) and `.darkAqua` (`<name>-dark.png`) at `scale` (default `2.0`)
    /// into `directory`, returning the written file URLs and image metrics.
    @discardableResult
    public static func renderLightAndDark(
        view: NSView,
        size: CGSize? = nil,
        scale: CGFloat = 2.0,
        to directory: URL,
        name: String
    ) throws -> (
        lightURL: URL,
        darkURL: URL,
        lightMetrics: RenderedImageMetrics,
        darkMetrics: RenderedImageMetrics
    ) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let lightBitmap = try renderBitmap(view: view, size: size, appearance: .aqua, scale: scale)
        guard let lightData = lightBitmap.representation(using: .png, properties: [:]) else {
            throw OffscreenRenderError.pngEncodingFailed
        }

        let darkBitmap = try renderBitmap(view: view, size: size, appearance: .darkAqua, scale: scale)
        guard let darkData = darkBitmap.representation(using: .png, properties: [:]) else {
            throw OffscreenRenderError.pngEncodingFailed
        }

        let lightURL = directory.appendingPathComponent("\(name)-light.png", isDirectory: false)
        let darkURL = directory.appendingPathComponent("\(name)-dark.png", isDirectory: false)

        try writeAtomicallyByRename(data: lightData, to: lightURL)
        try writeAtomicallyByRename(data: darkData, to: darkURL)

        return (
            lightURL: lightURL,
            darkURL: darkURL,
            lightMetrics: inspect(bitmap: lightBitmap),
            darkMetrics: inspect(bitmap: darkBitmap)
        )
    }

    /// Computes non-blank color diversity and mean RGB brightness (`0..255`) of a rendered `NSBitmapImageRep`.
    public static func inspect(bitmap: NSBitmapImageRep) -> RenderedImageMetrics {
        let w = bitmap.pixelsWide
        let h = bitmap.pixelsHigh
        guard w > 0, h > 0 else {
            return RenderedImageMetrics(
                pixelWidth: w,
                pixelHeight: h,
                pointSize: bitmap.size,
                distinctQuantizedColors: 0,
                meanBrightness: 0
            )
        }

        let stepX = max(1, w / 160)
        let stepY = max(1, h / 120)
        var colors = Set<UInt32>()
        var brightnessSum: Double = 0
        var sampleCount: Int = 0

        for y in stride(from: 0, to: h, by: stepY) {
            for x in stride(from: 0, to: w, by: stepX) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let r = Int((color.redComponent * 255.0).rounded())
                let g = Int((color.greenComponent * 255.0).rounded())
                let b = Int((color.blueComponent * 255.0).rounded())
                let a = Int((color.alphaComponent * 255.0).rounded())
                let key = UInt32((r >> 2) << 18 | (g >> 2) << 12 | (b >> 2) << 6 | (a >> 2))
                colors.insert(key)
                brightnessSum += Double(r + g + b) / 3.0
                sampleCount += 1
            }
        }

        let mean = sampleCount > 0 ? (brightnessSum / Double(sampleCount)) : 0
        return RenderedImageMetrics(
            pixelWidth: w,
            pixelHeight: h,
            pointSize: bitmap.size,
            distinctQuantizedColors: colors.count,
            meanBrightness: mean
        )
    }

    private static func markSubtreeNeedsDisplay(_ view: NSView) {
        view.needsLayout = true
        view.needsDisplay = true
        for child in view.subviews {
            markSubtreeNeedsDisplay(child)
        }
    }

    /// Writes `data` via temporary sibling + POSIX `rename` (never `FileManager.replaceItemAt`, per `MILESTONE.md`).
    private static func writeAtomicallyByRename(data: Data, to destination: URL) throws {
        let tempURL = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tempURL)
        let rc = tempURL.path.withCString { srcPtr in
            destination.path.withCString { dstPtr in
                Darwin.rename(srcPtr, dstPtr)
            }
        }
        if rc != 0 {
            let err = errno
            try? FileManager.default.removeItem(at: tempURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
        }
    }
}
