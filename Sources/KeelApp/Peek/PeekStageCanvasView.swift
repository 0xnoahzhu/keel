import AppKit
import CoreGraphics
import KeelCore
import KeelDomain
import KeelUI

/// Core Graphics renderer for Region 4a (`PeekStageViewModel`, `PANEL.md` §2 region 4a & §W.4, `panel-stage.html`,
/// `cancelled-marks.html`, `optionpos.css`, `several.css`, `notification.css`).
///
/// Draws the `504 × 232` `qp-well` (`panel x = 8..512`, `radius = 12 pt`) enclosing:
/// - `320 × 178` plot (`stage x = 0..320, y = 26..204`), session bands & headers/ticks, grid, dotted separators,
///   line + gradient area / hollow-rising candles / option payoff areas / 289-point day P&L curve / 3-style `%` multi-series,
///   coincident alternating dashes (`qx-pair`), cancelled active-span start-fade + end-cap + drop (`cancelled-marks.html`),
///   rejected-stop vertical gap bracket (`qx-gap`), vertical reference lines with top elbow pills, event markers with
///   straight/bent stems & X-axis pills, and live `now` dot + halo;
/// - `24 pt` cubic Bézier leaders (`stage x = 320..344`) and knots (`x = 344`);
/// - De-collided `138 pt` right rail (`stage x = 350..488` = `panel x = 366..504`, `>= 36 pt` / `51 pt` pitch).
@MainActor
public final class PeekStageCanvasView: KeelFlippedView, KeelThemeable {
    public static let stageHeight: CGFloat = CGFloat(PeekPanelMetrics.wellHeight)

    public var stage: PeekStageViewModel {
        didSet {
            rebuildPlacedGeometry()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    public var onBackgroundInteraction: (() -> Void)?

    /// Exact bounding rectangles (in `PeekStageCanvasView` coordinates) of every rendered rail entry (`>= 36 pt` pitch).
    public private(set) var placedRailEntryFrames: [CGRect] = []

    /// Exact bounding rectangles of rendered marker pills and top vertical-line pills.
    public private(set) var placedAxisTagFrames: [CGRect] = []

    private var tooltipRegions: [(rect: CGRect, text: String)] = []
    private var activeTooltipText: String?
    private var trackingAreaRef: NSTrackingArea?

    public init(stage: PeekStageViewModel, theme: KeelTheme = .default) {
        self.stage = stage
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        rebuildPlacedGeometry()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var stageOriginX: CGFloat {
        CGFloat(PeekPanelMetrics.contentInsetX)
    }

    public var wellRect: CGRect {
        CGRect(
            x: stageOriginX + CGFloat(PeekPanelMetrics.wellMinX),
            y: 0.0,
            width: CGFloat(PeekPanelMetrics.wellWidth),
            height: CGFloat(PeekPanelMetrics.wellHeight)
        )
    }

    private func rebuildPlacedGeometry() {
        let ox = stageOriginX
        let railX = ox + CGFloat(stage.geometry.railTextMinX)
        let railW = CGFloat(stage.geometry.railWidth)

        placedRailEntryFrames = stage.rail.map { entry in
            CGRect(
                x: railX,
                y: CGFloat(entry.top),
                width: railW,
                height: CGFloat(entry.height)
            )
        }

        var tags: [CGRect] = []
        for vline in stage.verticalLines where !vline.label.isEmpty {
            let w = ceil(CGFloat(vline.labelWidth))
            tags.append(CGRect(x: ox + CGFloat(vline.labelCenterX) - w * 0.5, y: 7.0, width: w, height: 16.0))
        }
        for marker in stage.markers where !marker.label.isEmpty {
            let w = ceil(CGFloat(marker.tagWidth))
            tags.append(CGRect(x: ox + CGFloat(marker.tagCenterX) - w * 0.5, y: CGFloat(marker.tagY), width: w, height: 18.0))
        }
        placedAxisTagFrames = tags

        var tips: [(CGRect, String)] = []
        for hdr in stage.sessionHeaders where !hdr.tooltip.isEmpty {
            if hdr.isFullNameVisible {
                let font = KeelTypography.systemFont(ofSize: 11, weight: .regular)
                let w = max(24.0, KeelTypography.measureSingleLine(hdr.label, font: font).width + 6.0)
                tips.append((CGRect(x: ox + CGFloat(hdr.x), y: 4.0, width: w, height: 18.0), hdr.tooltip))
            } else {
                tips.append((CGRect(x: ox + CGFloat(hdr.x) - 7.0, y: 4.0, width: 14.0, height: 18.0), hdr.tooltip))
            }
        }
        if let cancelMarks = stage.cancelledSpanMarks,
           cancelMarks.showStartFade,
           !cancelMarks.startTooltip.isEmpty {
            let r = CGRect(
                x: CGFloat(cancelMarks.startPanelX),
                y: CGFloat(cancelMarks.lineY) - 10.0,
                width: max(24.0, CGFloat(cancelMarks.fadeWidth)),
                height: 20.0
            )
            tips.append((r, cancelMarks.startTooltip))
        }
        tooltipRegions = tips
    }

    /// The picture itself is only its times; what stands beside its lines and at its marks is told in words.
    override public func accessibilityChildren() -> [Any]? {
        let plot = CGRect(x: stageOriginX, y: 26, width: 320, height: 178)
        var parts: [PeekSpokenPart] = stage.statusText.map { [.text($0, rect: plot)] } ?? []
        parts += zip(stage.rail, placedRailEntryFrames).map { entry, frame in
            .text(entry.label, PeekSpokenPart.joined(entry.priceText, entry.line2, entry.line3), rect: frame)
        }
        let tags = stage.verticalLines.map(\.label).filter { !$0.isEmpty } + stage.markers.map(\.label).filter { !$0.isEmpty }
        parts += zip(tags, placedAxisTagFrames).map { .text($0, rect: $1) }
        parts += tooltipRegions.map { .text($0.text, rect: $0.rect) }
        return parts.compactMap { $0.element(in: self) }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let matched = tooltipRegions.first(where: { $0.rect.contains(pt) })?.text
        if matched != activeTooltipText {
            activeTooltipText = matched
            toolTip = matched
        }
    }

    override public func mouseExited(with event: NSEvent) {
        activeTooltipText = nil
        toolTip = nil
    }

    override public func mouseDown(with event: NSEvent) {
        onBackgroundInteraction?()
        super.mouseDown(with: event)
    }

    // MARK: - Core Graphics Rendering

    override public func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let ox = stageOriginX
        let well = wellRect
        let isDark = PeekThemePalette.isDarkCurrentAppearance()

        // 1. Rounded `qp-well` ground (`--qp-well = var(--bg)`)
        let wellCGPath = CGPath(
            roundedRect: well,
            cornerWidth: CGFloat(PeekPanelMetrics.wellCornerRadius),
            cornerHeight: CGFloat(PeekPanelMetrics.wellCornerRadius),
            transform: nil
        )
        ctx.saveGState()
        ctx.addPath(wellCGPath)
        ctx.setFillColor(theme.background.cgColor)
        ctx.fillPath()

        // Clip plot & inner SVG layers to the rounded well
        ctx.addPath(wellCGPath)
        ctx.clip()

        // 2. Non-regular session bands (`qp-band`)
        let bandColor = theme.text.withAlphaComponent(isDark ? 0.045 : 0.04)
        ctx.setFillColor(bandColor.cgColor)
        for band in stage.bands where band.width > 0 && band.height > 0 {
            ctx.fill(CGRect(x: ox + CGFloat(band.x), y: 0, width: CGFloat(band.width), height: CGFloat(band.height)))
        }

        // 3. Horizontal grid lines (`qp-grid`)
        let gridColor = theme.text.withAlphaComponent(isDark ? 0.07 : 0.075)
        strokeSVGPaths(stage.gridPaths, offsetX: ox, in: ctx, color: gridColor, lineWidth: 1.0)

        // 4. Dotted session & day separators (`qp-seam`)
        let seamColor = theme.text.withAlphaComponent(0.17)
        strokeSVGPaths(stage.separatorPaths, offsetX: ox, in: ctx, color: seamColor, lineWidth: 1.0, dashes: [2.0, 3.0])

        // 5. Horizontal level lines & ghost continuations (`qp-lv`, `qx-pair`, `qx-zero`)
        drawHorizontalLevels(in: ctx, offsetX: ox, seamColor: seamColor)

        // 6. Primary series (Line + Area gradient, Hollow-rising / filled-falling Candles, and Custom Paths)
        drawPrimaryAndCustomSeries(in: ctx, offsetX: ox, isDark: isDark)

        // 7. Kind 6 Cancelled Order Start-Fade & End-Cap (`cancelled-marks.html`)
        if let cancelMarks = stage.cancelledSpanMarks {
            drawCancelledSpanMarks(cancelMarks, in: ctx, offsetX: ox, isDark: isDark)
        }

        // 8. Dashed vertical reference lines (`qp-vl`, Kind 7 Strike / Breakeven / Today)
        for vline in stage.verticalLines where !vline.path.isEmpty {
            let vColor = PeekThemePalette.railColor(for: vline.tone, theme: theme)
            strokeSVGPaths([vline.path], offsetX: ox, in: ctx, color: vColor, lineWidth: 1.0, dashes: [3.0, 3.0])
        }

        // 9. Event markers (`qp-mks` stem, `qp-mkr` outer ring, `qp-mk` dot)
        drawEventMarkers(in: ctx, offsetX: ox)

        // 10. Live `now` dot + halo (`qp-halo`, `qp-now`)
        if stage.hasNowDot {
            let nx = ox + CGFloat(stage.nowX)
            let ny = CGFloat(stage.nowY)
            ctx.saveGState()
            ctx.setFillColor(theme.accent.withAlphaComponent(0.20).cgColor)
            ctx.fillEllipse(in: CGRect(x: nx - 7.0, y: ny - 7.0, width: 14.0, height: 14.0))
            ctx.setFillColor(theme.accent.cgColor)
            ctx.setStrokeColor(theme.background.cgColor)
            ctx.setLineWidth(2.0)
            let dotRect = CGRect(x: nx - 3.5, y: ny - 3.5, width: 7.0, height: 7.0)
            ctx.fillEllipse(in: dotRect)
            ctx.strokeEllipse(in: dotRect)
            ctx.restoreGState()
        }

        // 11. 24 pt Cubic Bézier Leaders & Knots (`qp-lead`, `qp-knot`)
        drawLeadersAndKnots(in: ctx, offsetX: ox)

        ctx.restoreGState()

        // 12. Crisp hairline rim around `qp-well` (`box-shadow: inset 0 0 0 .5px var(--qp-rim)`)
        KeelDrawing.strokeRoundedRect(
            well,
            radius: CGFloat(PeekPanelMetrics.wellCornerRadius),
            lineWidth: 0.5,
            color: theme.text.withAlphaComponent(0.09)
        )

        // An empty frame says why it is empty.
        if let status = stage.statusText, !status.isEmpty {
            let plot = stage.plotBox
            let box = CGRect(x: ox + CGFloat(plot.minX) + 16.0, y: 0, width: max(40.0, CGFloat(plot.width) - 32.0), height: 120.0)
            let measured = (status as NSString).boundingRect(
                with: box.size,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: KeelTypography.attributes(style: .callout, color: theme.muted, alignment: .center, lineBreakMode: .byWordWrapping)
            )
            let height = min(box.height, ceil(measured.height))
            _ = KeelTypography.drawWrapped(
                status,
                in: CGRect(x: box.minX, y: CGFloat(plot.minY) + (CGFloat(plot.height) - height) / 2.0, width: box.width, height: height + 2.0),
                style: .callout,
                color: theme.muted,
                alignment: .center
            )
        }

        // 13. Text & Pill Overlays (Session headers/ticks, Vertical-line top pills, Marker X-axis pills, X-axis labels, and Rail entries)
        drawSessionHeadersAndTicks(offsetX: ox)
        drawVerticalLineLabels(offsetX: ox, seamColor: seamColor)
        drawXAxisLabels(offsetX: ox)
        drawMarkerPills(offsetX: ox, seamColor: seamColor)
        drawRailEntries(offsetX: ox)
    }

    private func drawHorizontalLevels(in ctx: CGContext, offsetX ox: CGFloat, seamColor: NSColor) {
        let isMultiSeriesBaseline = stage.customPaths.contains(where: { $0.style == .line1 })
            && stage.customPaths.contains(where: { $0.style == .line2 })

        for level in stage.levels {
            if !level.linePath.isEmpty {
                if isMultiSeriesBaseline && level.id == "zero" && level.swatchStyle == nil {
                    // `several.css` `.qx-zero .qp-lv.plain`: solid 1 pt seam baseline
                    strokeSVGPaths([level.linePath], offsetX: ox, in: ctx, color: seamColor, lineWidth: 1.0)
                } else if let swatch = level.swatchStyle {
                    let sColor: NSColor
                    let dashes: [CGFloat]
                    let width: CGFloat
                    switch swatch {
                    case .line1, .payoffGain:
                        sColor = theme.accent
                        dashes = []
                        width = 1.6
                    case .line2:
                        sColor = theme.text
                        dashes = [6.0, 3.0]
                        width = 1.6
                    case .line3, .payoffLoss:
                        sColor = theme.muted
                        dashes = [1.5, 3.0]
                        width = 2.0
                    case .rejectedStopGapBracket:
                        sColor = theme.warningFill
                        dashes = []
                        width = 1.4
                    }
                    strokeSVGPaths([level.linePath], offsetX: ox, in: ctx, color: sColor, lineWidth: width, dashes: dashes)
                } else if level.isCoincidentPair {
                    // `optionpos.css` `.qx-pair`: alternating 6 pt dashes (`dashoffset: 6` on warn)
                    let lColor = PeekThemePalette.railColor(for: level.tone, theme: theme)
                    let phase: CGFloat = (level.tone == .warn) ? 6.0 : 0.0
                    strokeSVGPaths(
                        [level.linePath],
                        offsetX: ox,
                        in: ctx,
                        color: lColor,
                        lineWidth: 1.2,
                        dashes: [6.0, 6.0],
                        dashPhase: phase
                    )
                } else if level.tone == .last {
                    strokeSVGPaths(
                        [level.linePath],
                        offsetX: ox,
                        in: ctx,
                        color: theme.accent,
                        lineWidth: 1.2,
                        dashes: [1.5, 3.0]
                    )
                } else {
                    let lColor = PeekThemePalette.railColor(for: level.tone, theme: theme)
                    strokeSVGPaths(
                        [level.linePath],
                        offsetX: ox,
                        in: ctx,
                        color: lColor,
                        lineWidth: 1.2,
                        dashes: [5.0, 4.0]
                    )
                }
            }

            if !level.ghostPath.isEmpty {
                let gColor = PeekThemePalette.railColor(for: level.tone, theme: theme).withAlphaComponent(0.55)
                strokeSVGPaths(
                    [level.ghostPath],
                    offsetX: ox,
                    in: ctx,
                    color: gColor,
                    lineWidth: 1.2,
                    dashes: [1.5, 4.0]
                )
            }
        }
    }

    private func drawPrimaryAndCustomSeries(in ctx: CGContext, offsetX ox: CGFloat, isDark: Bool) {
        // 1. Line series + gradient area fill (`qp-line`, `#qpFill`)
        if stage.isLineSeries {
            if !stage.areaPath.isEmpty,
               let areaCG = PeekSVGPathParser.parse(stage.areaPath, offsetX: ox) {
                ctx.saveGState()
                ctx.addPath(areaCG)
                ctx.clip()
                let topAlpha: CGFloat = isDark ? 0.26 : 0.17
                let colors = [
                    theme.accent.withAlphaComponent(topAlpha).cgColor,
                    theme.accent.withAlphaComponent(0.0).cgColor
                ] as CFArray
                if let space = CGColorSpace(name: CGColorSpace.sRGB),
                   let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 1.0]) {
                    ctx.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: ox, y: CGFloat(stage.plotBox.minY)),
                        end: CGPoint(x: ox, y: CGFloat(stage.plotBox.maxY)),
                        options: []
                    )
                }
                ctx.restoreGState()
            }
            if !stage.linePath.isEmpty {
                strokeSVGPaths([stage.linePath], offsetX: ox, in: ctx, color: theme.accent, lineWidth: 1.6)
            }
        }

        // 2. Candle series (`1M`: rising hollow filled with `--qp-well`, falling filled)
        if stage.isCandleSeries {
            if !stage.upWickPath.isEmpty {
                strokeSVGPaths([stage.upWickPath], offsetX: ox, in: ctx, color: theme.riseFill, lineWidth: 1.0)
            }
            if !stage.downWickPath.isEmpty {
                strokeSVGPaths([stage.downWickPath], offsetX: ox, in: ctx, color: theme.fallFill, lineWidth: 1.0)
            }
            if !stage.upBodyPath.isEmpty,
               let upCG = PeekSVGPathParser.parse(stage.upBodyPath, offsetX: ox) {
                ctx.saveGState()
                ctx.addPath(upCG)
                ctx.setFillColor(theme.background.cgColor)
                ctx.fillPath()
                ctx.addPath(upCG)
                ctx.setStrokeColor(theme.riseFill.cgColor)
                ctx.setLineWidth(1.0)
                ctx.strokePath()
                ctx.restoreGState()
            }
            if !stage.downBodyPath.isEmpty,
               let downCG = PeekSVGPathParser.parse(stage.downBodyPath, offsetX: ox) {
                ctx.saveGState()
                ctx.addPath(downCG)
                ctx.setFillColor(theme.fallFill.cgColor)
                ctx.fillPath()
                ctx.addPath(downCG)
                ctx.setStrokeColor(theme.fallFill.cgColor)
                ctx.setLineWidth(1.0)
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        // 3. Custom paths (Option Payoff profit/loss areas & curves, Day P&L curve, Multi-position `%` lines, Rejected-stop gap bracket)
        for custom in stage.customPaths where !custom.path.isEmpty {
            switch custom.style {
            case .payoffGain:
                if let cg = PeekSVGPathParser.parse(custom.path, offsetX: ox) {
                    ctx.saveGState()
                    ctx.addPath(cg)
                    ctx.setFillColor(theme.riseFill.withAlphaComponent(0.14).cgColor)
                    ctx.fillPath()
                    ctx.restoreGState()
                }
            case .payoffLoss:
                if let cg = PeekSVGPathParser.parse(custom.path, offsetX: ox) {
                    ctx.saveGState()
                    ctx.addPath(cg)
                    ctx.setFillColor(theme.fallFill.withAlphaComponent(0.14).cgColor)
                    ctx.fillPath()
                    ctx.restoreGState()
                }
            case .line1:
                strokeSVGPaths([custom.path], offsetX: ox, in: ctx, color: theme.accent, lineWidth: 1.6)
            case .line2:
                strokeSVGPaths([custom.path], offsetX: ox, in: ctx, color: theme.text, lineWidth: 1.6, dashes: [6.0, 3.0])
            case .line3:
                strokeSVGPaths([custom.path], offsetX: ox, in: ctx, color: theme.muted, lineWidth: 2.0, dashes: [1.5, 3.0])
            case .rejectedStopGapBracket:
                strokeSVGPaths([custom.path], offsetX: ox, in: ctx, color: theme.warningFill, lineWidth: 1.4)
            }
        }
    }

    private func drawCancelledSpanMarks(
        _ marks: PeekCancelledSpanMarks,
        in ctx: CGContext,
        offsetX ox: CGFloat,
        isDark: Bool
    ) {
        if marks.showStartFade, marks.fadeWidth > 1.0 {
            let fadeRect = CGRect(
                x: CGFloat(marks.startPanelX),
                y: CGFloat(marks.lineY) - 3.0,
                width: CGFloat(marks.fadeWidth),
                height: 6.0
            )
            // Soft left-edge fade matching `cancelled.css` `.qx-fade`
            let startStop = theme.background.cgColor
            let endStop = theme.background.withAlphaComponent(0.0).cgColor
            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let gradient = CGGradient(colorsSpace: space, colors: [startStop, endStop] as CFArray, locations: [0.0, 1.0]) {
                ctx.saveGState()
                ctx.clip(to: fadeRect)
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: fadeRect.minX, y: fadeRect.midY),
                    end: CGPoint(x: fadeRect.maxX, y: fadeRect.midY),
                    options: []
                )
                ctx.restoreGState()
            }
            _ = isDark
        }

        if marks.showEndCap {
            if !marks.dropPath.isEmpty {
                strokeSVGPaths(
                    [marks.dropPath],
                    offsetX: ox,
                    in: ctx,
                    color: theme.text.withAlphaComponent(0.70),
                    lineWidth: 1.0,
                    dashes: [1.5, 2.5]
                )
            }
            if !marks.capPath.isEmpty {
                let capColor = PeekThemePalette.railColor(for: marks.tone, theme: theme)
                strokeSVGPaths([marks.capPath], offsetX: ox, in: ctx, color: capColor, lineWidth: 1.5)
            }
        }
    }

    private func drawEventMarkers(in ctx: CGContext, offsetX ox: CGFloat) {
        for marker in stage.markers {
            let mColor = PeekThemePalette.mark(for: marker.tone, theme: theme)
            if !marker.stemPath.isEmpty {
                strokeSVGPaths(
                    [marker.stemPath],
                    offsetX: ox,
                    in: ctx,
                    color: mColor.withAlphaComponent(0.70),
                    lineWidth: 1.0,
                    dashes: [1.5, 2.5]
                )
            }
            let mx = ox + CGFloat(marker.x)
            let my = CGFloat(marker.y)
            ctx.saveGState()
            ctx.setStrokeColor(mColor.withAlphaComponent(0.60).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: CGRect(x: mx - 7.5, y: my - 7.5, width: 15.0, height: 15.0))
            ctx.setFillColor(mColor.cgColor)
            ctx.setStrokeColor(theme.background.cgColor)
            ctx.setLineWidth(2.0)
            let dotRect = CGRect(x: mx - 4.0, y: my - 4.0, width: 8.0, height: 8.0)
            ctx.fillEllipse(in: dotRect)
            ctx.strokeEllipse(in: dotRect)
            ctx.restoreGState()
        }
    }

    private func drawLeadersAndKnots(in ctx: CGContext, offsetX ox: CGFloat) {
        for level in stage.levels {
            let baseColor: NSColor
            if let swatch = level.swatchStyle {
                switch swatch {
                case .payoffGain: baseColor = theme.accent
                // Several positions: the lines have the colours, what leads to their names is quiet.
                case .line1, .line2, .line3, .payoffLoss: baseColor = theme.muted
                case .rejectedStopGapBracket: baseColor = theme.warningFill
                }
            } else {
                baseColor = PeekThemePalette.railColor(for: level.tone, theme: theme)
            }

            if !level.leaderPath.isEmpty {
                strokeSVGPaths(
                    [level.leaderPath],
                    offsetX: ox,
                    in: ctx,
                    color: baseColor.withAlphaComponent(0.85),
                    lineWidth: 1.2
                )
            }

            let kx = ox + CGFloat(level.knotX)
            let ky = CGFloat(level.knotY)
            ctx.saveGState()
            ctx.setFillColor(baseColor.cgColor)
            ctx.setStrokeColor(theme.background.cgColor)
            ctx.setLineWidth(2.0)
            let knotRect = CGRect(x: kx - 3.5, y: ky - 3.5, width: 7.0, height: 7.0)
            ctx.fillEllipse(in: knotRect)
            ctx.strokeEllipse(in: knotRect)
            ctx.restoreGState()
        }
    }

    private func drawSessionHeadersAndTicks(offsetX ox: CGFloat) {
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        for hdr in stage.sessionHeaders {
            if hdr.isFullNameVisible {
                let w = KeelTypography.measureSingleLine(hdr.label, font: font).width + 4.0
                KeelTypography.drawSingleLine(
                    hdr.label,
                    in: CGRect(x: ox + CGFloat(hdr.x), y: 7.0, width: w, height: 14.0),
                    font: font,
                    color: theme.muted
                )
            } else {
                let tickRect = CGRect(x: ox + CGFloat(hdr.x) - 0.75, y: 7.0, width: 1.5, height: 8.0)
                KeelDrawing.fillRoundedRect(tickRect, radius: 0.75, color: theme.muted)
            }
        }
    }

    private func drawVerticalLineLabels(offsetX ox: CGFloat, seamColor: NSColor) {
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        for vline in stage.verticalLines where !vline.label.isEmpty {
            let w = ceil(CGFloat(vline.labelWidth))
            let pillRect = CGRect(x: ox + CGFloat(vline.labelCenterX) - w * 0.5, y: 7.0, width: w, height: 16.0)
            KeelDrawing.fillRoundedRect(pillRect, radius: 8.0, color: theme.panel)
            KeelDrawing.strokeRoundedRect(pillRect, radius: 8.0, lineWidth: 1.0, color: seamColor)
            KeelTypography.drawSingleLine(
                vline.label,
                in: pillRect.insetBy(dx: 3, dy: 0),
                font: font,
                color: theme.text,
                alignment: .center
            )
        }
    }

    private func drawXAxisLabels(offsetX ox: CGFloat) {
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        for xl in stage.xLabels where !xl.label.isEmpty {
            let w = KeelTypography.measureSingleLine(xl.label, font: font).width + 4.0
            KeelTypography.drawSingleLine(
                xl.label,
                in: CGRect(x: ox + CGFloat(xl.x) - w * 0.5, y: CGFloat(PeekPanelMetrics.timeAxisLabelY), width: w, height: 14.0),
                font: font,
                color: theme.muted,
                alignment: .center
            )
        }
    }

    private func drawMarkerPills(offsetX ox: CGFloat, seamColor: NSColor) {
        let font = KeelTypography.systemFont(ofSize: 11, weight: .medium, tabularDigits: true)
        for marker in stage.markers where !marker.label.isEmpty {
            let w = ceil(CGFloat(marker.tagWidth))
            let pillRect = CGRect(
                x: ox + CGFloat(marker.tagCenterX) - w * 0.5,
                y: CGFloat(marker.tagY),
                width: w,
                height: 18.0
            )
            KeelDrawing.fillRoundedRect(pillRect, radius: 9.0, color: theme.panel)
            KeelDrawing.strokeRoundedRect(pillRect, radius: 9.0, lineWidth: 1.0, color: seamColor)
            KeelTypography.drawSingleLine(
                marker.label,
                in: pillRect.insetBy(dx: 3, dy: 0),
                font: font,
                color: theme.text,
                alignment: .center
            )
        }
    }

    private func drawRailEntries(offsetX ox: CGFloat) {
        let minX = ox + CGFloat(stage.geometry.railTextMinX)
        let railW = CGFloat(stage.geometry.railWidth)
        let priceFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let tagFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)
        let detailFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)

        for entry in stage.rail {
            let topY = CGFloat(entry.top)
            let priceW = KeelTypography.measureSingleLine(entry.priceText, font: priceFont).width + 1.0
            let priceX = minX + max(0, railW - priceW)
            let priceColor = entry.isLastTag ? theme.accentInk : theme.text
            KeelTypography.drawSingleLine(
                entry.priceText,
                in: CGRect(x: priceX, y: topY, width: priceW, height: 17.0),
                font: priceFont,
                color: priceColor,
                alignment: .right
            )

            var leadX = minX
            let maxLabelRight = max(leadX, priceX - 5.0)

            if entry.isLastTag {
                let tagW = min(maxLabelRight - leadX, ceil(KeelTypography.measureSingleLine(entry.label, font: tagFont).width + 12.0))
                if tagW > 14.0 {
                    let tagRect = CGRect(x: leadX, y: topY, width: tagW, height: 17.0)
                    KeelDrawing.fillRoundedRect(tagRect, radius: 8.5, color: theme.accent)
                    KeelTypography.drawSingleLine(
                        entry.label,
                        in: tagRect,
                        font: tagFont,
                        color: PeekThemePalette.onAccentColor(),
                        alignment: .center
                    )
                }
            } else {
                if let swatch = entry.swatchStyle {
                    PeekThemePalette.drawLineStyleSwatch(
                        swatch,
                        in: CGRect(x: leadX, y: topY + 5.5, width: 18.0, height: 6.0),
                        theme: theme
                    )
                    leadX += 23.0
                } else if let icon = entry.iconName, !icon.isEmpty {
                    let iconColor = PeekThemePalette.railColor(for: entry.tone, theme: theme)
                    PeekThemePalette.drawIcon(
                        named: icon,
                        in: CGRect(x: leadX, y: topY + 2.5, width: 12.0, height: 12.0),
                        pointSize: 10.5,
                        color: iconColor
                    )
                    leadX += 16.0
                }

                if maxLabelRight > leadX + 4.0 {
                    let labelWidth = maxLabelRight - leadX
                    let label = PeekFittingText.lineLabel(entry.label, smallest: 10, width: labelWidth)
                    KeelTypography.drawSingleLine(
                        label,
                        in: CGRect(x: leadX, y: topY, width: labelWidth, height: 17.0),
                        font: PeekFittingText.font(for: label, size: 12, smallest: 10, width: labelWidth),
                        color: theme.muted
                    )
                }
            }

            if !entry.line2.isEmpty {
                KeelTypography.drawSingleLine(
                    entry.line2,
                    in: CGRect(x: minX, y: topY + 17.0, width: railW, height: 14.0),
                    font: detailFont,
                    color: theme.muted
                )
            }

            if let l3 = entry.line3, !l3.isEmpty {
                let l3Color: NSColor
                if let l3Tone = entry.line3Tone {
                    switch l3Tone {
                    case .up: l3Color = theme.rise
                    case .down: l3Color = theme.fall
                    case .warn: l3Color = theme.warning
                    case .last: l3Color = theme.accentInk
                    case .avg, .plain: l3Color = theme.text
                    }
                } else {
                    l3Color = theme.text
                }
                KeelTypography.drawSingleLine(
                    l3,
                    in: CGRect(x: minX, y: topY + 31.0, width: railW, height: 15.0),
                    font: detailFont,
                    color: l3Color
                )
            }
        }
    }

    private func strokeSVGPaths(
        _ rawPaths: [String],
        offsetX: CGFloat,
        in ctx: CGContext,
        color: NSColor,
        lineWidth: CGFloat,
        dashes: [CGFloat] = [],
        dashPhase: CGFloat = 0.0
    ) {
        guard !rawPaths.isEmpty else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        if !dashes.isEmpty {
            ctx.setLineDash(phase: dashPhase, lengths: dashes)
        }
        var added = false
        for raw in rawPaths where !raw.isEmpty {
            if let cg = PeekSVGPathParser.parse(raw, offsetX: offsetX) {
                ctx.addPath(cg)
                added = true
            }
        }
        if added {
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

// MARK: - Deterministic SVG Path Parser (`M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `Z/z`)

internal enum PeekSVGPathParser {
    static func parse(_ svgPath: String, offsetX: CGFloat = 0.0, offsetY: CGFloat = 0.0) -> CGPath? {
        guard !svgPath.isEmpty else { return nil }
        let path = CGMutablePath()
        let utf8 = Array(svgPath.utf8)
        let count = utf8.count
        var index = 0
        var currentCmd: UInt8 = 0
        var curX: CGFloat = 0
        var curY: CGFloat = 0
        var subpathStartX: CGFloat = 0
        var subpathStartY: CGFloat = 0
        var hasElements = false

        func skipSeparators() {
            while index < count {
                let b = utf8[index]
                if b == 32 || b == 44 || b == 9 || b == 10 || b == 13 {
                    index += 1
                } else {
                    break
                }
            }
        }

        func isCommandByte(_ b: UInt8) -> Bool {
            switch b {
            case 77, 109, 76, 108, 72, 104, 86, 118, 67, 99, 90, 122:
                return true
            default:
                return false
            }
        }

        func readNumber() -> CGFloat? {
            skipSeparators()
            guard index < count, !isCommandByte(utf8[index]) else { return nil }
            let start = index
            if utf8[index] == 45 || utf8[index] == 43 {
                index += 1
            }
            var sawDigit = false
            while index < count && utf8[index] >= 48 && utf8[index] <= 57 {
                sawDigit = true
                index += 1
            }
            if index < count && utf8[index] == 46 {
                index += 1
                while index < count && utf8[index] >= 48 && utf8[index] <= 57 {
                    sawDigit = true
                    index += 1
                }
            }
            if index < count && (utf8[index] == 101 || utf8[index] == 69) {
                index += 1
                if index < count && (utf8[index] == 45 || utf8[index] == 43) {
                    index += 1
                }
                while index < count && utf8[index] >= 48 && utf8[index] <= 57 {
                    index += 1
                }
            }
            guard sawDigit else { return nil }
            let slice = String(decoding: utf8[start..<index], as: UTF8.self)
            guard let val = Double(slice), val.isFinite else { return nil }
            return CGFloat(val)
        }

        while index < count {
            skipSeparators()
            guard index < count else { break }

            if isCommandByte(utf8[index]) {
                currentCmd = utf8[index]
                index += 1
            } else if currentCmd == 0 {
                break
            }

            switch currentCmd {
            case 77: // M
                guard let x = readNumber(), let y = readNumber() else { return hasElements ? path : nil }
                curX = x + offsetX
                curY = y + offsetY
                subpathStartX = curX
                subpathStartY = curY
                path.move(to: CGPoint(x: curX, y: curY))
                hasElements = true
                currentCmd = 76 // implicit subsequent coords are L
            case 109: // m
                guard let dx = readNumber(), let dy = readNumber() else { return hasElements ? path : nil }
                curX += dx
                curY += dy
                subpathStartX = curX
                subpathStartY = curY
                path.move(to: CGPoint(x: curX, y: curY))
                hasElements = true
                currentCmd = 108 // implicit subsequent coords are l
            case 76: // L
                guard let x = readNumber(), let y = readNumber() else { return hasElements ? path : nil }
                curX = x + offsetX
                curY = y + offsetY
                path.addLine(to: CGPoint(x: curX, y: curY))
                hasElements = true
            case 108: // l
                guard let dx = readNumber(), let dy = readNumber() else { return hasElements ? path : nil }
                curX += dx
                curY += dy
                path.addLine(to: CGPoint(x: curX, y: curY))
                hasElements = true
            case 72: // H
                guard let x = readNumber() else { return hasElements ? path : nil }
                curX = x + offsetX
                path.addLine(to: CGPoint(x: curX, y: curY))
                hasElements = true
            case 104: // h
                guard let dx = readNumber() else { return hasElements ? path : nil }
                curX += dx
                path.addLine(to: CGPoint(x: curX, y: curY))
                hasElements = true
            case 86: // V
                guard let y = readNumber() else { return hasElements ? path : nil }
                curY = y + offsetY
                path.addLine(to: CGPoint(x: curX, y: curY))
                hasElements = true
            case 118: // v
                guard let dy = readNumber() else { return hasElements ? path : nil }
                curY += dy
                path.addLine(to: CGPoint(x: curX, y: curY))
                hasElements = true
            case 67: // C
                guard let x1 = readNumber(), let y1 = readNumber(),
                      let x2 = readNumber(), let y2 = readNumber(),
                      let x = readNumber(), let y = readNumber() else {
                    return hasElements ? path : nil
                }
                curX = x + offsetX
                curY = y + offsetY
                path.addCurve(
                    to: CGPoint(x: curX, y: curY),
                    control1: CGPoint(x: x1 + offsetX, y: y1 + offsetY),
                    control2: CGPoint(x: x2 + offsetX, y: y2 + offsetY)
                )
                hasElements = true
            case 99: // c
                guard let dx1 = readNumber(), let dy1 = readNumber(),
                      let dx2 = readNumber(), let dy2 = readNumber(),
                      let dx = readNumber(), let dy = readNumber() else {
                    return hasElements ? path : nil
                }
                let c1 = CGPoint(x: curX + dx1, y: curY + dy1)
                let c2 = CGPoint(x: curX + dx2, y: curY + dy2)
                curX += dx
                curY += dy
                path.addCurve(to: CGPoint(x: curX, y: curY), control1: c1, control2: c2)
                hasElements = true
            case 90, 122: // Z, z
                path.closeSubpath()
                curX = subpathStartX
                curY = subpathStartY
                currentCmd = 0
            default:
                return hasElements ? path : nil
            }
        }

        return hasElements ? path : nil
    }
}
