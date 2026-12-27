import AppKit
import CoreGraphics
import Foundation
import KeelDomain

// MARK: - Sanitized Coordinate Helpers (Zero-NaN Guarantee)

internal enum ChartMath {
    @inline(__always)
    static func cg(_ value: Double, fallback: CGFloat = 0.0) -> CGFloat {
        value.isFinite ? CGFloat(value) : fallback
    }

    @inline(__always)
    static func pixelAligned(_ value: Double) -> CGFloat {
        guard value.isFinite else { return 0.5 }
        return floor(CGFloat(value)) + 0.5
    }

    @inline(__always)
    static func clamp(_ value: CGFloat, _ lower: CGFloat, _ upper: CGFloat) -> CGFloat {
        if upper <= lower { return lower }
        return min(max(value, lower), upper)
    }

    @inline(__always)
    static func safeRect(x: Double, y: Double, width: Double, height: Double) -> CGRect {
        let sx = x.isFinite ? x : 0.0
        let sy = y.isFinite ? y : 0.0
        let sw = width.isFinite ? max(0.0, width) : 0.0
        let sh = height.isFinite ? max(0.0, height) : 0.0
        return CGRect(x: sx, y: sy, width: sw, height: sh)
    }

    static func hasAnyNonFinite(_ rect: CGRect) -> Bool {
        !rect.origin.x.isFinite
            || !rect.origin.y.isFinite
            || !rect.size.width.isFinite
            || !rect.size.height.isFinite
    }
}

// MARK: - Computed Sub-Pane Geometry

/// Precomputed coordinates and series for an `RSI`, `MACD`, `KDJ`, or custom oscillator sub-pane.
public struct ChartSubPaneLayout: Sendable, Hashable {
    public struct LinePath: Sendable, Hashable {
        public let role: ChartSubPaneLineRole
        public let values: [Double?]
    }

    public struct HistogramBar: Sendable, Hashable {
        public let barIndex: Int
        public let x: Double
        public let y0: Double
        public let y1: Double
        public let width: Double
        public let isPositive: Bool
    }

    public struct ReferenceLine: Sendable, Hashable {
        public let value: Double
        public let y: Double
        public let label: String
    }

    public let containerRect: CGRect
    public let titleRect: CGRect
    public let plotRect: CGRect
    public let title: String
    public let minValue: Double
    public let maxValue: Double
    public let zeroY: Double
    public let lines: [LinePath]
    public let histogramBars: [HistogramBar]
    public let referenceLines: [ReferenceLine]

    public func y(forValue value: Double) -> Double {
        let clean = value.isFinite ? value : minValue
        let pad = 4.0
        let usable = max(1.0, Double(plotRect.height) - 2.0 * pad)
        let span = max(1e-9, maxValue - minValue)
        return Double(plotRect.minY) + pad + ((maxValue - clean) / span) * usable
    }
}

// MARK: - Computed Average & Bollinger Curves

internal struct ComputedAverageCurve: Sendable, Hashable {
    let spec: ChartAverageSpec
    let values: [Double?]
}

internal struct ComputedBollingerCurves: Sendable, Hashable {
    let spec: ChartBollingerSpec
    let points: [BollingerPoint?]
}

// MARK: - Complete Resolved Chart Layout

/// Resolved frame, pane rectangles, indicator series, and scale parameters for one `(ChartCanvasModel, ChartStyle, CGSize)`.
public struct ChartResolvedLayout: Sendable, Hashable {
    public let style: ChartStyle
    public let viewSize: CGSize
    public let isCompactSparkTile: Bool
    public let stageWellRect: CGRect?
    public let stageGeometry: PeekStageGeometry?
    public let mainBox: ChartBox
    public let priceAxisRect: CGRect
    public let timeAxisRect: CGRect
    public let frame: ChartFrame
    public let subPane: ChartSubPaneLayout?
    public let volumeProfile: VolumeProfileGeometry?
    public let customPayoff: PayoffChartGeometry?

    internal let averages: [ComputedAverageCurve]
    internal let bollinger: ComputedBollingerCurves?
    internal let projectedLockTicks: [TimeTick]

    /// The colour of the surface that the chart lies on: the page, or the sheet or tile around it.
    func ground(_ theme: KeelTheme) -> NSColor {
        isCompactSparkTile || [.alert, .order].contains(style) ? theme.panel : theme.background
    }

    /// Builds the complete geometric layout for `model` in `size` under `style`.
    public static func build(
        model: ChartCanvasModel,
        style: ChartStyle,
        size: CGSize
    ) -> ChartResolvedLayout {
        let totalW = max(1.0, size.width.isFinite ? Double(size.width) : 1.0)
        let totalH = max(1.0, size.height.isFinite ? Double(size.height) : 1.0)

        let compactTile = (style == .tile) && (model.isCompactTile || totalH < 150.0 || totalW < 190.0)

        // Stage uses `PANEL.md` §2 region 4a geometry enclosed in `qp-well`
        if style == .stage {
            return buildStageLayout(model: model, totalW: totalW, totalH: totalH)
        }

        let axisW: Double
        let timeAxisH: Double
        switch style {
        case .full:
            axisW = 64.0
            timeAxisH = 20.0
        case .tile:
            axisW = compactTile ? 0.0 : 54.0
            timeAxisH = compactTile ? 0.0 : 20.0
        case .order:
            axisW = 54.0
            timeAxisH = 20.0
        case .alert:
            axisW = 66.0
            timeAxisH = 20.0
        case .lock:
            axisW = 66.0
            timeAxisH = 36.0
        case .stage:
            axisW = 0.0
            timeAxisH = 0.0
        }

        // The axis is as wide as its widest label needs: `6,151.40` is wider than `184.35`.
        let fittedAxisW = axisW > 0 ? max(axisW, Double(ChartOverlays.priceAxisWidthNeeded(model: model, style: style))) : 0.0
        let plotW = max(1.0, totalW - min(fittedAxisW, totalW - 1.0))

        // Sub-pane vertical allocation:
        // - In `.alert` (`alert-window-rsi-pane-dark.png`), X-axis sits directly below the candle+volume box and the 92 pt sub-pane sits below the X-axis.
        // - In `.full` / `.order` / `.tile`, the sub-pane sits above the bottom X-axis strip so time labels anchor the bottom edge.
        let requestedSubPaneH: Double
        if !compactTile, style != .lock, let subSpec = model.subPane {
            requestedSubPaneH = min(subSpec.height, max(0.0, totalH * 0.38))
        } else {
            requestedSubPaneH = 0.0
        }

        let mainH: Double
        let timeAxisY: Double
        let subPaneTopY: Double

        if requestedSubPaneH > 0 {
            if style == .alert {
                mainH = max(40.0, totalH - timeAxisH - requestedSubPaneH - 4.0)
                timeAxisY = mainH
                subPaneTopY = mainH + timeAxisH + 4.0
            } else {
                mainH = max(40.0, totalH - requestedSubPaneH - timeAxisH)
                subPaneTopY = mainH
                timeAxisY = mainH + requestedSubPaneH
            }
        } else {
            mainH = max(1.0, totalH - timeAxisH)
            timeAxisY = mainH
            subPaneTopY = mainH
        }

        let mainBox = ChartBox(x: 0.0, y: 0.0, width: plotW, height: mainH)
        let priceAxisRect = ChartMath.safeRect(x: plotW, y: 0.0, width: max(0.0, totalW - plotW), height: mainH)
        let timeAxisRect = ChartMath.safeRect(x: 0.0, y: timeAxisY, width: plotW, height: timeAxisH)

        let showVolume: Bool
        if compactTile || style == .lock {
            showVolume = false
        } else if let explicit = model.showsVolume {
            showVolume = explicit
        } else {
            showVolume = (model.seriesMode == .candles)
        }

        let volFrac: Double
        switch style {
        case .alert:
            volFrac = 48.0 / 348.0
        default:
            volFrac = 0.18
        }

        let effectiveGapRight: Double
        if let explicitGap = model.gapRightBars, explicitGap.isFinite {
            effectiveGapRight = max(0.0, explicitGap)
        } else if compactTile {
            effectiveGapRight = 0.0
        } else if style == .lock {
            // 23h trade date (9:00 PM to 8:00 PM) = 92 fifteen-minute slots; keeps 1:52 PM around ~75-80% width with room to 4 PM / 8 PM.
            let visibleCount = visibleBarCountEstimate(model: model)
            effectiveGapRight = visibleCount > 0 && visibleCount < 92 ? Double(92 - visibleCount) : 4.0
        } else if style == .alert {
            effectiveGapRight = 1.0
        } else {
            effectiveGapRight = 3.0
        }

        let included = resolvedIncludedPrices(model: model, style: style)
        let averageCurves = computeAverageCurves(
            bars: model.bars, before: model.barsBefore, specs: compactTile || style == .lock ? [] : model.averages
        )
        let bollingerCurves: ComputedBollingerCurves?
        if !compactTile, style != .lock, let bollSpec = model.bollinger {
            bollingerCurves = ComputedBollingerCurves(
                spec: bollSpec,
                points: KeptIndicators.bollinger(model.bars, period: bollSpec.period, width: bollSpec.width)
            )
        } else {
            bollingerCurves = nil
        }

        // Include active Bollinger band extremes in scale when Bollinger is displayed so bands never clip unexpectedly.
        var allIncluded = included
        if let bollingerCurves, !model.bars.isEmpty {
            let range = resolvedFromTo(barsCount: model.bars.count, visibleRange: model.part.map(Self.candles) ?? model.visibleRange)
            var bollMin = Double.infinity
            var bollMax = -Double.infinity
            let display = bollingerCurves.spec.display
            for idx in range where bollingerCurves.points.indices.contains(idx) {
                guard let pt = bollingerCurves.points[idx] else { continue }
                switch display {
                case .allBands:
                    if pt.upper.isFinite {
                        if pt.upper < bollMin { bollMin = pt.upper }
                        if pt.upper > bollMax { bollMax = pt.upper }
                    }
                    if pt.lower.isFinite {
                        if pt.lower < bollMin { bollMin = pt.lower }
                        if pt.lower > bollMax { bollMax = pt.lower }
                    }
                case .upperOnly:
                    if pt.upper.isFinite {
                        if pt.upper < bollMin { bollMin = pt.upper }
                        if pt.upper > bollMax { bollMax = pt.upper }
                    }
                case .lowerOnly:
                    if pt.lower.isFinite {
                        if pt.lower < bollMin { bollMin = pt.lower }
                        if pt.lower > bollMax { bollMax = pt.lower }
                    }
                }
            }
            if bollMin.isFinite { allIncluded.append(bollMin) }
            if bollMax.isFinite, bollMax != bollMin { allIncluded.append(bollMax) }
        }

        let frame: ChartFrame
        if compactTile {
            frame = ChartGeometry.mini(
                bars: model.bars,
                box: ChartBox(x: 0.0, y: 2.0, width: plotW, height: max(1.0, mainH - 4.0)),
                mode: model.seriesMode == .candles ? .candles : .line,
                previousClose: model.previousClose,
                decimals: model.decimals
            )
        } else {
            let fromIdx = model.visibleRange.map { max(0, $0.lowerBound) }
            let toIdx = model.visibleRange.map { min(max(0, model.bars.count - 1), $0.upperBound) }
            let targetTicks = max(3, Int((mainH / (style == .lock ? 64.0 : 58.0)).rounded()))
            var opts = ChartFrameOptions(
                showVolume: showVolume,
                volumeFraction: volFrac,
                padTop: style == .lock ? 24.0 : 16.0,
                padBottom: style == .lock ? 16.0 : 8.0,
                axisWidth: 0.0,
                movingAverages: [],
                includePrices: allIncluded,
                fromIndex: fromIdx,
                toIndex: toIdx,
                gapRight: effectiveGapRight,
                maxBarWidth: style == .lock ? 9.0 : 14.0,
                minStep: model.seriesMode == .line ? 0.5 : ChartPart.narrowestCandle,
                decimals: model.decimals,
                mode: model.seriesMode == .line ? .line : .candles,
                previousClose: model.previousClose,
                targetYTicks: targetTicks,
                interval: model.interval,
                dayLabelStyle: model.dayLabelStyle,
                customDayLabels: model.customDayLabels,
                schedule: model.schedule
            )
            opts.writesPaths = false
            opts.extendedHours = model.extendedHours ?? (model.showsSessionBands ? nil : false)
            opts.part = model.part
            opts.namesTimesToCome = style != .lock
            opts.today = model.today
            opts.clock = model.clock
            frame = ChartGeometry.frame(bars: model.bars, box: mainBox, options: opts)
        }

        let resolvedSubPane: ChartSubPaneLayout?
        if requestedSubPaneH > 0, let subSpec = model.subPane {
            resolvedSubPane = buildSubPaneLayout(
                spec: subSpec,
                bars: model.bars,
                frame: frame,
                topY: subPaneTopY,
                width: plotW,
                height: requestedSubPaneH
            )
        } else {
            resolvedSubPane = nil
        }

        let resolvedProfile: VolumeProfileGeometry?
        if !compactTile, style != .lock, let vpSpec = model.volumeProfile {
            let bins = vpSpec.bins.isEmpty
                ? ChartGeometry.buildVolumeProfileBins(from: visibleSlice(bars: model.bars, frame: frame), decimals: model.decimals)
                : vpSpec.bins
            resolvedProfile = ChartGeometry.volumeProfile(
                bins: bins,
                in: frame,
                maxWidth: frame.plot.width * vpSpec.maxWidthFraction
            )
        } else {
            resolvedProfile = nil
        }

        let lockFutureTicks = style == .lock ? buildLockFutureTimeTicks(bars: model.bars, frame: frame) : []

        return ChartResolvedLayout(
            style: style,
            viewSize: CGSize(width: totalW, height: totalH),
            isCompactSparkTile: compactTile,
            stageWellRect: nil,
            stageGeometry: nil,
            mainBox: mainBox,
            priceAxisRect: priceAxisRect,
            timeAxisRect: timeAxisRect,
            frame: frame,
            subPane: resolvedSubPane,
            volumeProfile: resolvedProfile,
            customPayoff: nil,
            averages: averageCurves,
            bollinger: bollingerCurves,
            projectedLockTicks: lockFutureTicks
        )
    }

    // MARK: - Stage Layout (`PANEL.md` §2 region 4a & §W.4)

    private static func buildStageLayout(
        model: ChartCanvasModel,
        totalW: Double,
        totalH: Double
    ) -> ChartResolvedLayout {
        let insetX = 8.0
        let contentW = max(160.0, totalW - 2.0 * insetX)
        let leaderW = 24.0
        let railGap = 6.0
        let railW = min(148.0, max(92.0, (contentW * 0.303).rounded()))
        let plotW = max(60.0, contentW - leaderW - railGap - railW)
        let plotTop = 26.0
        let timeH = 28.0
        let plotH = max(40.0, totalH - plotTop - timeH)

        let stageGeom = PeekStageGeometry(
            stageWidth: insetX + contentW,
            stageHeight: totalH,
            plot: ChartBox(x: insetX, y: plotTop, width: plotW, height: plotH),
            leaderWidth: leaderW,
            railTextGapFromKnot: railGap
        )
        let stageWellRect = ChartMath.safeRect(x: 0.0, y: 0.0, width: totalW, height: totalH)

        var included = resolvedIncludedPrices(model: model, style: .stage)
        for line in model.lines where line.price.isFinite {
            included.append(line.price)
        }
        for mark in model.marks {
            if let px = mark.price, px.isFinite {
                included.append(px)
            }
        }
        for extra in model.comparisonSeries {
            for bar in extra.bars {
                if bar.high.isFinite { included.append(bar.high) }
                if bar.low.isFinite { included.append(bar.low) }
            }
        }

        let isCandleMode = (model.seriesMode == .candles)
        let fromIdx = model.visibleRange.map { max(0, $0.lowerBound) }
        let toIdx = model.visibleRange.map { min(max(0, model.bars.count - 1), $0.upperBound) }

        var opts = ChartFrameOptions(
            showVolume: false,
            padTop: 10.0,
            padBottom: 8.0,
            includePrices: included,
            fromIndex: fromIdx,
            toIndex: toIdx,
            gapRight: isCandleMode ? 1.0 : 0.0,
            maxBarWidth: 12.0,
            minStep: isCandleMode ? 2.0 : 0.5,
            decimals: model.decimals,
            mode: isCandleMode ? .candles : .line,
            previousClose: model.previousClose,
            targetYTicks: 5,
            interval: model.interval,
            dayLabelStyle: model.dayLabelStyle,
            customDayLabels: model.customDayLabels,
            schedule: model.schedule
        )
        opts.writesPaths = false
        opts.extendedHours = model.extendedHours ?? (model.showsSessionBands ? nil : false)
        opts.part = model.part
        opts.today = model.today
        opts.clock = model.clock
        let frame = ChartGeometry.frame(bars: model.bars, box: stageGeom.plot, options: opts)

        let payoffGeom: PayoffChartGeometry?
        if model.seriesMode == .custom, let payoffSpec = model.customPayoff, !payoffSpec.points.isEmpty {
            payoffGeom = ChartGeometry.payoff(points: payoffSpec.points, box: stageGeom.plot)
        } else {
            payoffGeom = nil
        }

        return ChartResolvedLayout(
            style: .stage,
            viewSize: CGSize(width: totalW, height: totalH),
            isCompactSparkTile: false,
            stageWellRect: stageWellRect,
            stageGeometry: stageGeom,
            mainBox: stageGeom.plot,
            priceAxisRect: ChartMath.safeRect(
                x: stageGeom.railTextMinX,
                y: 0.0,
                width: max(0.0, totalW - stageGeom.railTextMinX),
                height: totalH
            ),
            timeAxisRect: ChartMath.safeRect(
                x: stageGeom.plot.minX,
                y: stageGeom.plot.maxY,
                width: stageGeom.plot.width,
                height: max(0.0, totalH - stageGeom.plot.maxY)
            ),
            frame: frame,
            subPane: nil,
            volumeProfile: nil,
            customPayoff: payoffGeom,
            averages: computeAverageCurves(bars: model.bars, before: model.barsBefore, specs: model.averages),
            bollinger: nil,
            projectedLockTicks: []
        )
    }

    // MARK: - Internal Helpers

    private static func visibleBarCountEstimate(model: ChartCanvasModel) -> Int {
        guard !model.bars.isEmpty else { return 0 }
        let r = resolvedFromTo(barsCount: model.bars.count, visibleRange: model.visibleRange)
        return r.count
    }

    private static func candles(of part: ChartPart) -> ClosedRange<Int> {
        let lower = max(0, Int(floor(part.left + 1e-6)))
        return lower...max(lower, Int(ceil(part.right - 1e-6)) - 1)
    }

    private static func resolvedFromTo(barsCount: Int, visibleRange: ClosedRange<Int>?) -> ClosedRange<Int> {
        guard barsCount > 0 else { return 0...0 }
        let lo = min(max(0, visibleRange?.lowerBound ?? 0), barsCount - 1)
        let hi = min(max(lo, visibleRange?.upperBound ?? (barsCount - 1)), barsCount - 1)
        return lo...hi
    }

    private static func visibleSlice(bars: [Bar], frame: ChartFrame) -> [Bar] {
        guard frame.visibleCount > 0,
              bars.indices.contains(frame.fromIndex),
              bars.indices.contains(frame.toIndex),
              frame.fromIndex <= frame.toIndex else {
            return []
        }
        return Array(bars[frame.fromIndex...frame.toIndex])
    }

    private static func resolvedIncludedPrices(model: ChartCanvasModel, style: ChartStyle) -> [Double] {
        guard style != .lock else { return [] }
        var out = model.includePrices.filter(\.isFinite)
        let refPrice = model.lastPrice ?? model.bars.last?.close
        for zone in model.shadedZones {
            if zone.lowPrice.isFinite { out.append(zone.lowPrice) }
            if zone.highPrice.isFinite { out.append(zone.highPrice) }
        }
        for line in model.lines where line.price.isFinite {
            if let explicit = line.includeInAutoScale {
                if explicit { out.append(line.price) }
                continue
            }
            switch style {
            case .stage, .alert:
                out.append(line.price)
            case .full, .tile, .order:
                if [.draftEntry, .draftStop, .draftTrigger, .draftTarget, .draftPegged, .draftBuy, .draftSell].contains(line.tone) {
                    out.append(line.price)
                } else if let refPrice, refPrice > 0, abs(line.price - refPrice) / refPrice < 0.035 {
                    out.append(line.price)
                }
            case .lock:
                break
            }
        }
        return out
    }

    /// Over all candles that are there, and then cut to the shown ones: an average does not begin twenty candles after the left edge.
    private static func computeAverageCurves(bars shown: [Bar], before: [Bar], specs: [ChartAverageSpec]) -> [ComputedAverageCurve] {
        guard !shown.isEmpty, !specs.isEmpty else { return [] }
        let bars = before + shown
        func cut(_ values: [Double?]) -> [Double?] { before.isEmpty ? values : Array(values.dropFirst(before.count)) }
        return specs.map { spec in
            if let custom = spec.customValues {
                return ComputedAverageCurve(spec: spec, values: custom)
            }
            switch spec.kind {
            case .simple:
                return ComputedAverageCurve(spec: spec, values: cut(KeptIndicators.ma(bars, period: spec.period)))
            case .exponential:
                return ComputedAverageCurve(spec: spec, values: cut(KeptIndicators.ema(bars, period: spec.period)))
            }
        }
    }

    private static func buildSubPaneLayout(
        spec: ChartSubPaneSpec,
        bars: [Bar],
        frame: ChartFrame,
        topY: Double,
        width: Double,
        height: Double
    ) -> ChartSubPaneLayout {
        let titleH = 16.0
        let containerRect = ChartMath.safeRect(x: 0.0, y: topY, width: width, height: height)
        let titleRect = ChartMath.safeRect(x: 0.0, y: topY + 2.0, width: max(0.0, width - 6.0), height: 14.0)
        let plotRect = ChartMath.safeRect(x: 0.0, y: topY + titleH, width: width, height: max(12.0, height - titleH))

        var lines: [ChartSubPaneLayout.LinePath] = []
        var rawHist: [Double] = []
        var refs: [Double] = []
        var fixedMin: Double?
        var fixedMax: Double?

        switch spec.indicator {
        case .rsi(let period, let referenceLevels):
            let vals = KeptIndicators.rsi(bars, period: period)
            lines = [ChartSubPaneLayout.LinePath(role: .primary, values: vals)]
            refs = referenceLevels
            fixedMin = 0.0
            fixedMax = 100.0

        case .macd(let fast, let slow, let signal):
            let pts = KeptIndicators.macd(bars, fast: fast, slow: slow, signal: signal)
            lines = [
                ChartSubPaneLayout.LinePath(role: .primary, values: pts.map { Optional($0.dif) }),
                ChartSubPaneLayout.LinePath(role: .secondary, values: pts.map { Optional($0.dea) })
            ]
            rawHist = pts.map(\.histogram)
            refs = [0.0]

        case .kdj(let period, let kSmooth, let dSmooth, let referenceLevels):
            let pts = KeptIndicators.kdj(bars, period: period, kSmooth: kSmooth, dSmooth: dSmooth)
            lines = [
                ChartSubPaneLayout.LinePath(role: .primary, values: pts.map { Optional($0.k) }),
                ChartSubPaneLayout.LinePath(role: .secondary, values: pts.map { Optional($0.d) }),
                ChartSubPaneLayout.LinePath(role: .tertiary, values: pts.map { Optional($0.j) })
            ]
            refs = referenceLevels
            fixedMin = 0.0
            fixedMax = 100.0

        case .custom(let customLines, let referenceLevels, let fMin, let fMax):
            lines = customLines.map { ChartSubPaneLayout.LinePath(role: $0.role, values: $0.values) }
            refs = referenceLevels
            fixedMin = fMin
            fixedMax = fMax
        }

        var minV = fixedMin ?? Double.greatestFiniteMagnitude
        var maxV = fixedMax ?? -Double.greatestFiniteMagnitude

        if frame.visibleCount > 0, frame.fromIndex <= frame.toIndex {
            for idx in frame.fromIndex...frame.toIndex {
                for line in lines where line.values.indices.contains(idx) {
                    if let v = line.values[idx], v.isFinite {
                        if fixedMin == nil { minV = min(minV, v) }
                        if fixedMax == nil { maxV = max(maxV, v) }
                    }
                }
                if rawHist.indices.contains(idx), rawHist[idx].isFinite {
                    minV = min(minV, rawHist[idx])
                    maxV = max(maxV, rawHist[idx])
                }
            }
        }
        for r in refs where r.isFinite {
            minV = min(minV, r)
            maxV = max(maxV, r)
        }
        if !minV.isFinite || !maxV.isFinite || maxV < minV {
            minV = 0.0
            maxV = 100.0
        }
        if abs(maxV - minV) < 1e-6 {
            minV -= 1.0
            maxV += 1.0
        }

        let pad = 4.0
        let usable = max(1.0, Double(plotRect.height) - 2.0 * pad)
        let span = max(1e-9, maxV - minV)
        func mapY(_ val: Double) -> Double {
            Double(plotRect.minY) + pad + ((maxV - val) / span) * usable
        }

        let zeroY = mapY(0.0)
        var histBars: [ChartSubPaneLayout.HistogramBar] = []
        if !rawHist.isEmpty, frame.visibleCount > 0, frame.fromIndex <= frame.toIndex {
            let bw = max(1.0, min(frame.barWidth, 8.0))
            for idx in frame.fromIndex...frame.toIndex where rawHist.indices.contains(idx) {
                let hVal = rawHist[idx]
                guard hVal.isFinite else { continue }
                let cx = frame.x(forBarAt: idx)
                let vy = mapY(hVal)
                histBars.append(
                    ChartSubPaneLayout.HistogramBar(
                        barIndex: idx,
                        x: cx - bw * 0.5,
                        y0: min(zeroY, vy),
                        y1: max(zeroY, vy),
                        width: bw,
                        isPositive: hVal >= 0.0
                    )
                )
            }
        }

        let refStructs: [ChartSubPaneLayout.ReferenceLine] = refs.filter(\.isFinite).map { r in
            let dp = (abs(r) < 10.0 && r.truncatingRemainder(dividingBy: 1.0) != 0.0) ? 2 : 0
            return ChartSubPaneLayout.ReferenceLine(
                value: r,
                y: mapY(r),
                label: KeelFormat.decimal(r, decimals: dp)
            )
        }

        return ChartSubPaneLayout(
            containerRect: containerRect,
            titleRect: titleRect,
            plotRect: plotRect,
            title: spec.title,
            minValue: minV,
            maxValue: maxV,
            zeroY: zeroY,
            lines: lines,
            histogramBars: histBars,
            referenceLines: refStructs
        )
    }

    /// Projects future 2-hour clock ticks (`2 PM`, `4 PM`, `6 PM`) across `.lock` empty right-hand trade-date slots (`lock-screen-stock-dark.png`).
    private static func buildLockFutureTimeTicks(bars: [Bar], frame: ChartFrame) -> [TimeTick] {
        guard frame.visibleCount > 0,
              bars.indices.contains(frame.toIndex),
              frame.step > 0 else {
            return []
        }
        let lastBar = bars[frame.toIndex]
        let wall = EasternWallTime(date: lastBar.timestamp)
        let barMinutes = max(1, (modelIntervalMinutes(lastBar.interval)))
        let lastRightTickX = frame.xTicks.last?.x ?? frame.plot.minX
        let maxFutureSlots = Int(ceil((frame.plot.maxX - frame.x(forBarAt: frame.toIndex)) / frame.step))
        guard maxFutureSlots > 0 else { return [] }

        var ticks: [TimeTick] = []
        var prevTickX = lastRightTickX
        for slot in 1...maxFutureSlots {
            let futureMinute = (wall.minuteOfDay + slot * barMinutes) % 1_440
            // 2-hour clock marks (e.g. 2 PM = 840, 4 PM = 960, 6 PM = 1080)
            guard futureMinute.isMultiple(of: 120) else { continue }
            let x = frame.x(forBarAt: frame.toIndex + slot) - frame.step / 2
            guard x >= prevTickX + ChartGeometry.minTimeTickGap,
                  x <= frame.plot.maxX - ChartGeometry.minTimeEdgeInset else {
                continue
            }
            let hour24 = futureMinute / 60
            let hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12)
            let suffix = hour24 < 12 ? "AM" : "PM"
            let label = "\(hour12) \(suffix)"
            ticks.append(TimeTick(x: x, label: label, isMajor: false, barIndex: frame.toIndex + slot))
            prevTickX = x
        }
        return ticks
    }

    private static func modelIntervalMinutes(_ interval: BarInterval) -> Int {
        if let secs = interval.durationSeconds {
            return max(1, secs / 60)
        }
        return 15
    }
}

// MARK: - Core Graphics Static & Live-Tail Drawing Engine

/// Everything `drawStaticHistoricalLayer` draws from, as it is drawn: the bars before the last one and the geometry they stand in.
/// The stored picture is good for as long as this stays the same. Whoever draws something new there adds it here.
///
/// The last bar is not in it, but what it moves is: the scale of the volume bars, of an indicator and of the prices.
internal struct ChartStaticLayerContent: Hashable {
    private let style: ChartStyle
    private let viewSize: CGSize
    private let isCompactSparkTile: Bool
    private let rects: [CGRect]
    private let boxes: [ChartBox?]
    private let scale: [Double]
    private let bars: ArraySlice<Bar>
    private let volumeBars: [[BarColumnRect]]
    private let yTicks: [PriceTick]
    private let bands: [ChartSessionBand]
    private let separators: [ChartDaySeparator]
    private let seriesMode: ChartSeriesMode
    private let candleFillStyle: ChartCandleFillStyle
    private let isFrozen: Bool
    private let previousClose: Double?
    private let isUpLine: Bool?
    private let shadedZones: [ChartShadedZone]
    private let averages: [ComputedAverageCurve]
    private let bollinger: ComputedBollingerCurves?
    private let comparisonSeries: [ChartComparisonSeries]
    private let volumeProfile: VolumeProfileGeometry?
    private let volumeProfileCaption: ChartWord?
    private let dayWords: [ChartWord]
    private let payoff: PayoffChartGeometry?
    private let payoffSpec: ChartCustomPayoffSpec?
    private let subPane: SubPane?
    private let pinnedColumn: CGRect?

    private struct SubPane: Hashable {
        let title: String
        let rects: [CGRect]
        let scale: [Double]
        let lines: [ChartSubPaneLayout.LinePath]
        let histogramBars: [ChartSubPaneLayout.HistogramBar]
        let referenceLines: [ChartSubPaneLayout.ReferenceLine]
    }

    init(model: ChartCanvasModel, layout: ChartResolvedLayout) {
        let frame = layout.frame
        // The bars before the last visible one. With a single bar everything belongs to the live layer.
        let history = frame.visibleCount > 1 ? max(0, frame.fromIndex)..<max(0, frame.toIndex) : 0..<0
        func past<Value>(_ values: [Value]) -> [Value] { Array(values[history.clamped(to: values.indices)]) }

        style = layout.style
        viewSize = layout.viewSize
        isCompactSparkTile = layout.isCompactSparkTile
        rects = [layout.stageWellRect ?? .null, layout.priceAxisRect]
        boxes = [frame.plot, frame.volumeBox]
        scale = [frame.part.left, Double(frame.fromIndex), Double(frame.toIndex), frame.step, frame.barWidth, frame.minPrice, frame.maxPrice, frame.baseY]
        bars = model.bars[history.clamped(to: model.bars.indices)]
        volumeBars = [frame.paths.volumeUpBars, frame.paths.volumeDownBars].map { $0.filter { history.contains($0.index) } }
        yTicks = frame.yTicks
        bands = model.showsSessionBands ? frame.bands : []
        separators = frame.separators
        seriesMode = model.seriesMode
        candleFillStyle = model.candleFillStyle
        isFrozen = model.isFrozen
        previousClose = layout.isCompactSparkTile ? model.previousClose : nil
        isUpLine = layout.isCompactSparkTile && model.seriesMode == .line ? model.lastPriceIsUp ?? frame.lastMark.isUp : nil
        shadedZones = model.shadedZones
        averages = layout.averages.map { curve in
            var spec = curve.spec
            spec.customValues = nil
            return ComputedAverageCurve(spec: spec, values: past(curve.values))
        }
        bollinger = layout.bollinger.map { ComputedBollingerCurves(spec: $0.spec, points: past($0.points)) }
        comparisonSeries = model.comparisonSeries
        volumeProfile = layout.volumeProfile
        volumeProfileCaption = ChartOverlays.profileWord(model: model, layout: layout)
        dayWords = ChartOverlays.dayWords(model: model, layout: layout)
        payoff = layout.customPayoff
        payoffSpec = model.customPayoff
        pinnedColumn = ChartOverlays.pinnedColumn(model: model, layout: layout)
        subPane = layout.subPane.map { pane in
            SubPane(
                title: pane.title,
                rects: [pane.containerRect, pane.titleRect, pane.plotRect],
                scale: [pane.minValue, pane.maxValue, pane.zeroY],
                lines: pane.lines.map { ChartSubPaneLayout.LinePath(role: $0.role, values: past($0.values)) },
                histogramBars: pane.histogramBars.filter { history.contains($0.barIndex) },
                referenceLines: pane.referenceLines
            )
        }
    }
}

/// Where candles stand on the pixels of the screen: each wick on whole ones, each body as wide as the others and with its wick in the
/// middle, wherever the chart has been moved to (`A119`).
struct CandleGrid {
    private let frame: ChartFrame
    /// Pixels in a point.
    private let scale: Double
    /// The width between the middles of the edges of a body; the line around it is one point wide.
    let width: Double

    init(_ ctx: CGContext, frame: ChartFrame) {
        self.frame = frame
        let size = ctx.convertToDeviceSpace(CGSize(width: 1, height: 1))
        let scale = max(1, abs(Double(size.width)).rounded())
        self.scale = scale
        var pixels = max(scale, ((frame.barWidth + 1) * scale).rounded())
        // As many pixels on the left of the wick as on the right.
        if (pixels - scale).truncatingRemainder(dividingBy: 2) != 0 { pixels -= 1 }
        width = pixels / scale - 1
    }

    /// The middle of the wick.
    func wick(_ index: Int) -> CGFloat {
        ChartMath.cg(((frame.x(forBarAt: index) - 0.5) * scale).rounded() / scale + 0.5)
    }

    private func row(_ y: Double) -> Double { ((y - 0.5) * scale).rounded() / scale + 0.5 }

    /// What is filled and has a line of one point on its edge.
    func body(_ index: Int, top: Double, height: Double) -> CGRect {
        let (upper, lower) = (row(top), row(top + height))
        return ChartMath.safeRect(x: Double(wick(index)) - width / 2, y: upper, width: width > 0 ? width : 0.01, height: max(1 / scale, lower - upper))
    }

    /// A volume bar below the candle, as wide as its body without the line, and at least one point.
    func column(_ index: Int, top: Double, height: Double) -> CGRect {
        let wide = max(1, width)
        let upper = (top * scale).rounded() / scale, lower = ((top + height) * scale).rounded() / scale
        return ChartMath.safeRect(x: Double(wick(index)) - wide / 2, y: upper, width: wide, height: max(1 / scale, lower - upper))
    }
}

/// Core Graphics renderer splitting static historical bars (`fromIndex ..< toIndex`) from the live forming bar (`toIndex`)
/// so a market tick never redraws historical candles, grid lines, session bands, or moving-average history (`PLAN.md` A12).
internal enum ChartDrawing {
    private static var dayWordFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .semibold) }
    private static var zoneLabelFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .semibold) }
    private static var captionFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular) }
    private static var subPaneTitleFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .medium) }
    private static var subPaneRefFont: NSFont { KeelTypography.figures(ofSize: 11, weight: .regular) }
    // MARK: - Static Historical Base (`fromIndex ..< toIndex`)

    static func drawStaticHistoricalLayer(
        in ctx: CGContext,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        theme: KeelTheme
    ) {
        let size = layout.viewSize
        let fullRect = CGRect(origin: .zero, size: size)

        // 1. Surface ground
        if layout.style == .stage, let wellRect = layout.stageWellRect {
            theme.panel.setFill()
            ctx.fill(fullRect)
            KeelDrawing.fillRoundedRect(wellRect, radius: 12.0, color: theme.background)
            KeelDrawing.strokeRoundedRect(wellRect, radius: 12.0, lineWidth: 1.0, color: theme.separator)
        } else {
            layout.ground(theme).setFill()
            ctx.fill(fullRect)
        }

        let frame = layout.frame
        let plotRect = ChartMath.safeRect(
            x: frame.plot.x,
            y: frame.plot.y,
            width: frame.plot.width,
            height: frame.plot.height
        )
        let bandBottomY: Double
        if let vol = frame.volumeBox {
            bandBottomY = vol.maxY
        } else {
            bandBottomY = frame.plot.maxY
        }

        // 2. Non-regular session bands (`Weekend`, `Early`, `Overnight`, `Pre-market`, `After-hours`)
        if model.showsSessionBands, !layout.isCompactSparkTile, layout.style != .lock {
            let bandColor: NSColor
            if layout.style == .stage {
                bandColor = theme.text.withAlphaComponent(0.045)
            } else {
                bandColor = theme.sunk
            }
            bandColor.setFill()
            for band in frame.bands {
                let rect = ChartMath.safeRect(
                    x: band.x,
                    y: frame.plot.minY,
                    width: band.width,
                    height: max(0.0, bandBottomY - frame.plot.minY)
                )
                if rect.width > 0, rect.height > 0 {
                    ctx.fill(rect)
                }
            }
        }

        // 3. Horizontal price grid hairlines (`yTicks`)
        if !layout.isCompactSparkTile {
            drawHorizontalGrid(in: ctx, layout: layout, theme: theme)
        } else if let prev = model.previousClose, prev.isFinite {
            // Compact sparkline tile previous-close dashed baseline (`.gr-base`)
            let baseY = ChartMath.pixelAligned(frame.y(forPrice: prev))
            if baseY >= plotRect.minY, baseY <= plotRect.maxY {
                ctx.saveGState()
                ctx.setStrokeColor(theme.muted.withAlphaComponent(0.6).cgColor)
                ctx.setLineWidth(1.0)
                ctx.setLineDash(phase: 0, lengths: [3, 3])
                ctx.move(to: CGPoint(x: plotRect.minX, y: baseY))
                ctx.addLine(to: CGPoint(x: plotRect.maxX, y: baseY))
                ctx.strokePath()
                ctx.restoreGState()
            }
        }

        // 4. 8:00 PM trade-date boundary separators (`HOURS-SPEC.md`)
        if !layout.isCompactSparkTile, layout.style != .lock {
            drawDaySeparators(
                in: ctx, frame: frame, bottomY: bandBottomY, style: layout.style, words: ChartOverlays.dayWords(model: model, layout: layout), theme: theme
            )
        }

        // 5. Shaded risk/reward/trail/alert zones (behind candles, matching `chart.html` layer order)
        if !layout.isCompactSparkTile, layout.style != .lock {
            drawShadedZones(in: ctx, zones: model.shadedZones, frame: frame, theme: theme)
        }

        // 6. The column of the pinned bar, under the volume bars
        if let column = ChartOverlays.pinnedColumn(model: model, layout: layout) {
            theme.accent.withAlphaComponent(0.30).setFill()
            ctx.fill(column)
        }

        // 7. Custom Payoff stage mode (`PANEL.md` QK7)
        if layout.style == .stage,
           model.seriesMode == .custom,
           let payoff = layout.customPayoff,
           let rawPoints = model.customPayoff?.points {
            drawCustomPayoff(in: ctx, payoff: payoff, points: rawPoints, plotRect: plotRect, theme: theme)
            return
        }

        // 8. Historical volume bars & price series strictly BEFORE `frame.toIndex`
        let historicalEndExclusive = frame.visibleCount > 1 ? frame.toIndex : frame.fromIndex
        if frame.visibleCount > 1 {
            drawVolumeBars(
                in: ctx,
                frame: frame,
                indexFilter: { $0 < historicalEndExclusive },
                theme: theme
            )
        }
        // The volume at each price lies over the volume bars and under the candles.
        if let profile = layout.volumeProfile, !profile.rows.isEmpty {
            drawVolumeProfile(in: ctx, profile: profile, caption: ChartOverlays.profileWord(model: model, layout: layout), layout: layout, theme: theme)
        }
        if frame.visibleCount > 1 {
            switch model.seriesMode {
            case .candles:
                drawCandles(
                    in: ctx,
                    frame: frame,
                    fillStyle: model.candleFillStyle,
                    isFrozen: model.isFrozen,
                    groundColor: layout.ground(theme),
                    indexFilter: { $0 < historicalEndExclusive },
                    theme: theme
                )
            case .line:
                drawCloseLineAndArea(
                    in: ctx,
                    model: model,
                    layout: layout,
                    upToBarIndexInclusive: frame.toIndex - 1,
                    startBarIndex: frame.fromIndex,
                    theme: theme
                )
            case .custom:
                break
            }

            // 9. Historical Bollinger Bands & Moving Averages up to `toIndex - 1`
            if let boll = layout.bollinger {
                drawBollingerSegment(
                    in: ctx,
                    bollinger: boll,
                    frame: frame,
                    fromIndex: frame.fromIndex,
                    toIndexInclusive: frame.toIndex - 1,
                    theme: theme
                )
            }
            for avg in layout.averages {
                drawAverageSegment(
                    in: ctx,
                    curve: avg,
                    frame: frame,
                    style: layout.style,
                    fromIndex: frame.fromIndex,
                    toIndexInclusive: frame.toIndex - 1,
                    theme: theme
                )
            }
        }

        // 10. Additional comparison series in `.stage` (`Several` positions `qp-ln1..3`)
        if layout.style == .stage, !model.comparisonSeries.isEmpty {
            drawComparisonSeries(in: ctx, seriesList: model.comparisonSeries, frame: frame, theme: theme)
        }

        // 11. Sub-pane static background, separator, title, reference lines, and historical segments (`..< toIndex`)
        if let sub = layout.subPane {
            drawSubPaneStatic(
                in: ctx,
                subPane: sub,
                priceAxisRect: layout.priceAxisRect,
                theme: theme
            )
            if frame.visibleCount > 1 {
                drawSubPaneRange(
                    in: ctx,
                    subPane: sub,
                    frame: frame,
                    fromIndex: frame.fromIndex,
                    toIndexInclusive: frame.toIndex - 1,
                    theme: theme
                )
            }
        }
    }

    // MARK: - Live Last Bar Tail (`toIndex` & Segment `toIndex - 1 ... toIndex`)

    static func drawLiveLastBarLayer(
        in ctx: CGContext,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        theme: KeelTheme
    ) {
        let frame = layout.frame
        guard frame.visibleCount > 0, model.seriesMode != .custom else { return }
        let lastIdx = frame.toIndex
        let segStart = max(frame.fromIndex, lastIdx - 1)

        // 1. Forming bar's volume column (`lastIdx`)
        drawVolumeBars(
            in: ctx,
            frame: frame,
            onlyIndex: lastIdx,
            indexFilter: { $0 == lastIdx },
            theme: theme
        )

        // 2. Forming bar's candle or final line/area segment (`segStart...lastIdx`)
        switch model.seriesMode {
        case .candles:
            drawCandles(
                in: ctx,
                frame: frame,
                fillStyle: model.candleFillStyle,
                isFrozen: model.isFrozen,
                groundColor: layout.ground(theme),
                onlyIndex: lastIdx,
                indexFilter: { $0 == lastIdx },
                theme: theme
            )
        case .line:
            drawCloseLineAndArea(
                in: ctx,
                model: model,
                layout: layout,
                upToBarIndexInclusive: lastIdx,
                startBarIndex: segStart,
                theme: theme
            )
        case .custom:
            break
        }

        // 3. Final segment of Bollinger Bands & Moving Averages (`segStart...lastIdx`)
        if let boll = layout.bollinger {
            drawBollingerSegment(
                in: ctx,
                bollinger: boll,
                frame: frame,
                fromIndex: segStart,
                toIndexInclusive: lastIdx,
                theme: theme
            )
        }
        for avg in layout.averages {
            drawAverageSegment(
                in: ctx,
                curve: avg,
                frame: frame,
                style: layout.style,
                fromIndex: segStart,
                toIndexInclusive: lastIdx,
                theme: theme
            )
        }

        // 4. Final segment & histogram bar of oscillator sub-pane (`segStart...lastIdx`)
        if let sub = layout.subPane {
            drawSubPaneRange(
                in: ctx,
                subPane: sub,
                frame: frame,
                fromIndex: segStart,
                toIndexInclusive: lastIdx,
                theme: theme
            )
        }
    }

    // MARK: - Primitive Vector Renderers

    private static func drawHorizontalGrid(
        in ctx: CGContext,
        layout: ChartResolvedLayout,
        theme: KeelTheme
    ) {
        let frame = layout.frame
        let minX = ChartMath.cg(frame.plot.minX)
        let maxX = ChartMath.cg(frame.plot.maxX)
        guard maxX > minX else { return }

        ctx.saveGState()
        let gridColor = layout.style == .stage ? theme.text.withAlphaComponent(0.07) : theme.grid
        ctx.setStrokeColor(gridColor.cgColor)
        ctx.setLineWidth(1.0)

        let ticks: [Double]
        if layout.style == .stage, let payoff = layout.customPayoff {
            ticks = payoff.yTicks.map(\.y)
        } else {
            ticks = frame.yTicks.map(\.y)
        }

        for ty in ticks where ty.isFinite {
            let py = ChartMath.pixelAligned(ty)
            if py >= ChartMath.cg(frame.plot.minY) + 1.0, py <= ChartMath.cg(frame.plot.maxY) - 1.0 {
                ctx.move(to: CGPoint(x: minX, y: py))
                ctx.addLine(to: CGPoint(x: maxX, y: py))
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawDaySeparators(
        in ctx: CGContext,
        frame: ChartFrame,
        bottomY: Double,
        style: ChartStyle,
        words: [ChartWord],
        theme: KeelTheme
    ) {
        guard !frame.separators.isEmpty else { return }
        ctx.saveGState()
        // Quiet and solid like the lines of the prices, for dashes belong to the pointer and to prices (`A119`); in the colour of
        // `.ch-sepl`, because that of the grid is lost on the shaded hours, where most days begin.
        ctx.setStrokeColor(theme.line.cgColor)
        ctx.setLineWidth(1.0)

        let topY = ChartMath.cg(frame.plot.minY)
        let botY = ChartMath.cg(bottomY)
        for sep in frame.separators where sep.x.isFinite {
            let sx = ChartMath.pixelAligned(sep.x)
            ctx.move(to: CGPoint(x: sx, y: topY))
            ctx.addLine(to: CGPoint(x: sx, y: botY))
        }
        ctx.strokePath()
        ctx.restoreGState()

        // The days beside them (`chart.js` line 183: `top: 16px`, bold 11 pt)
        for word in words { KeelTypography.drawSingleLine(word.text, in: word.rect, font: dayWordFont, color: theme.text) }
    }

    private static func drawShadedZones(
        in ctx: CGContext,
        zones: [ChartShadedZone],
        frame: ChartFrame,
        theme: KeelTheme
    ) {
        guard !zones.isEmpty else { return }
        let labelFont = zoneLabelFont

        for zone in zones {
            let z = ChartGeometry.zone(in: frame, priceA: zone.lowPrice, priceB: zone.highPrice)
            let rect = ChartMath.safeRect(x: frame.plot.minX, y: z.y, width: frame.plot.width, height: max(1.0, z.height))
            guard rect.width > 0, rect.height > 0 else { continue }

            let fill: NSColor
            switch zone.tone {
            case .gain:
                fill = theme.riseFill.withAlphaComponent(0.12)
            case .loss:
                fill = theme.fallFill.withAlphaComponent(0.12)
            case .trail:
                fill = theme.fallFill.withAlphaComponent(0.07)
            case .alertRange:
                fill = theme.warningFill.withAlphaComponent(0.16)
            case .accent:
                fill = theme.accent.withAlphaComponent(0.12)
            }
            fill.setFill()
            ctx.fill(rect)

            if let label = zone.label, !label.isEmpty, rect.height > 14 {
                let labelRect = CGRect(
                    x: rect.minX + 8,
                    y: rect.midY - 8,
                    width: max(0, min(160, rect.width * 0.45)),
                    height: 16
                )
                KeelTypography.drawSingleLine(label, in: labelRect, font: labelFont, color: theme.text)
            }
        }
    }

    private static func drawVolumeProfile(
        in ctx: CGContext,
        profile: VolumeProfileGeometry,
        caption: ChartWord?,
        layout: ChartResolvedLayout,
        theme: KeelTheme
    ) {
        theme.accent.withAlphaComponent(0.18).setFill()
        for row in profile.rows where row.width > 0 && row.height > 0 {
            ctx.fill(ChartMath.safeRect(x: row.x, y: row.y, width: row.width, height: row.height))
        }

        if let caption {
            KeelTypography.drawSingleLine(caption.text, in: caption.rect, font: captionFont, color: theme.muted, alignment: .right)
        }
    }

    private static func drawVolumeBars(
        in ctx: CGContext,
        frame: ChartFrame,
        onlyIndex: Int? = nil,
        indexFilter: (Int) -> Bool,
        theme: KeelTheme
    ) {
        guard frame.volumeBox != nil else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        clipSideways(ctx, to: frame.plot)

        let grid = CandleGrid(ctx, frame: frame)
        let upFill = theme.riseFill.withAlphaComponent(0.30).cgColor
        let downFill = theme.fallFill.withAlphaComponent(0.30).cgColor

        if let target = onlyIndex {
            ctx.setFillColor(upFill)
            for bar in frame.paths.volumeUpBars.reversed() {
                if bar.index == target {
                    let rect = grid.column(bar.index, top: bar.y, height: bar.height)
                    if rect.width > 0, rect.height > 0 { ctx.fill(rect) }
                    return
                }
                if bar.index < target { break }
            }
            ctx.setFillColor(downFill)
            for bar in frame.paths.volumeDownBars.reversed() {
                if bar.index == target {
                    let rect = grid.column(bar.index, top: bar.y, height: bar.height)
                    if rect.width > 0, rect.height > 0 { ctx.fill(rect) }
                    return
                }
                if bar.index < target { break }
            }
            return
        }

        var upRects: [CGRect] = []
        upRects.reserveCapacity(frame.paths.volumeUpBars.count)
        for bar in frame.paths.volumeUpBars where indexFilter(bar.index) {
            let rect = grid.column(bar.index, top: bar.y, height: bar.height)
            if rect.width > 0, rect.height > 0 { upRects.append(rect) }
        }
        if !upRects.isEmpty {
            ctx.setFillColor(upFill)
            ctx.fill(upRects)
        }

        var downRects: [CGRect] = []
        downRects.reserveCapacity(frame.paths.volumeDownBars.count)
        for bar in frame.paths.volumeDownBars where indexFilter(bar.index) {
            let rect = grid.column(bar.index, top: bar.y, height: bar.height)
            if rect.width > 0, rect.height > 0 { downRects.append(rect) }
        }
        if !downRects.isEmpty {
            ctx.setFillColor(downFill)
            ctx.fill(downRects)
        }
    }

    /// A candle that the edge of the plot cuts ends there, and not under the prices beside it.
    private static func clipSideways(_ ctx: CGContext, to plot: ChartBox) {
        let whole = ctx.boundingBoxOfClipPath
        ctx.clip(to: CGRect(x: ChartMath.cg(plot.minX), y: whole.minY, width: ChartMath.cg(plot.width), height: whole.height))
    }

    private static func drawCandles(
        in ctx: CGContext,
        frame: ChartFrame,
        fillStyle: ChartCandleFillStyle,
        isFrozen: Bool,
        groundColor: NSColor,
        onlyIndex: Int? = nil,
        indexFilter: (Int) -> Bool,
        theme: KeelTheme
    ) {
        ctx.saveGState()
        if isFrozen {
            ctx.setAlpha(0.55)
        }

        clipSideways(ctx, to: frame.plot)
        let upColor = theme.riseFill
        let downColor = theme.fallFill

        let grid = CandleGrid(ctx, frame: frame)
        if let target = onlyIndex {
            // Fast O(1) tail lookup for live-tick forming candle (`A138`).
            for (wicks, color) in [(frame.paths.upWicks, upColor), (frame.paths.downWicks, downColor)] {
                ctx.setFillColor(color.cgColor)
                // A candle has up to two: one above its body and one below (`A204`).
                for wick in wicks.reversed() {
                    if wick.index < target { break }
                    guard wick.index == target else { continue }
                    ctx.fill(CGRect(x: grid.wick(wick.index) - 0.5, y: ChartMath.cg(wick.y0), width: 1, height: ChartMath.cg(wick.y1 - wick.y0)))
                }
            }
            ctx.setLineWidth(1.0)
            for (bodies, color, fill) in [
                (frame.paths.upBodies, upColor, fillStyle == .hollow ? groundColor : upColor),
                (frame.paths.downBodies, downColor, downColor)
            ] {
                for body in bodies.reversed() {
                    if body.index == target {
                        let rect = grid.body(body.index, top: body.y, height: body.height)
                        if rect.width > 0, rect.height > 0 {
                            ctx.setStrokeColor(color.cgColor)
                            ctx.setFillColor(fill.cgColor)
                            ctx.fill(rect)
                            ctx.stroke(rect)
                        }
                        break
                    }
                    if body.index < target { break }
                }
            }
            ctx.restoreGState()
            return
        }

        // Rectangles of one point: for thousands of candles they cost a third of what stroking a path costs.
        for (wicks, color) in [(frame.paths.upWicks, upColor), (frame.paths.downWicks, downColor)] {
            ctx.setFillColor(color.cgColor)
            ctx.fill(wicks.compactMap { wick in
                guard indexFilter(wick.index) else { return nil }
                return CGRect(x: grid.wick(wick.index) - 0.5, y: ChartMath.cg(wick.y0), width: 1, height: ChartMath.cg(wick.y1 - wick.y0))
            })
        }
        ctx.setLineWidth(1.0)

        // Bodies reach half a point past their own edge on each side, so that neighbours nearly touch and a quiet bar is still seen.
        // Batch solid fills (and non-overlapping or hairline hollow bodies) so 4,000 candles take 2 CG calls instead of 8,000 (`A138`).
        let groups = [
            (bodies: frame.paths.upBodies, color: upColor, isHollow: fillStyle == .hollow),
            (bodies: frame.paths.downBodies, color: downColor, isHollow: false)
        ]
        for (bodies, color, isHollow) in groups {
            guard !bodies.isEmpty else { continue }
            if !isHollow || grid.width <= 0.01 {
                var solidRects: [CGRect] = []
                solidRects.reserveCapacity(bodies.count)
                for body in bodies where indexFilter(body.index) {
                    let rect = grid.body(body.index, top: body.y, height: body.height)
                    guard rect.width > 0, rect.height > 0 else { continue }
                    solidRects.append(rect.insetBy(dx: -0.5, dy: -0.5))
                }
                if !solidRects.isEmpty {
                    ctx.setFillColor(color.cgColor)
                    ctx.fill(solidRects)
                }
            } else if frame.step >= grid.width + 1.0 {
                var rects: [CGRect] = []
                rects.reserveCapacity(bodies.count)
                for body in bodies where indexFilter(body.index) {
                    let rect = grid.body(body.index, top: body.y, height: body.height)
                    guard rect.width > 0, rect.height > 0 else { continue }
                    rects.append(rect)
                }
                if !rects.isEmpty {
                    ctx.setFillColor(groundColor.cgColor)
                    ctx.fill(rects)
                    ctx.setStrokeColor(color.cgColor)
                    ctx.addRects(rects)
                    ctx.strokePath()
                }
            } else {
                ctx.setStrokeColor(color.cgColor)
                ctx.setFillColor(groundColor.cgColor)
                for body in bodies where indexFilter(body.index) {
                    let rect = grid.body(body.index, top: body.y, height: body.height)
                    guard rect.width > 0, rect.height > 0 else { continue }
                    ctx.fill(rect)
                    ctx.stroke(rect)
                }
            }
        }

        ctx.restoreGState()
    }

    private static func drawCloseLineAndArea(
        in ctx: CGContext,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        upToBarIndexInclusive: Int,
        startBarIndex: Int,
        theme: KeelTheme
    ) {
        let frame = layout.frame
        guard frame.visibleCount > 0 else { return }
        let lo = max(frame.fromIndex, startBarIndex)
        let hi = min(frame.toIndex, upToBarIndexInclusive)
        guard lo <= hi else { return }

        let plotRect = ChartMath.safeRect(
            x: frame.plot.x,
            y: frame.plot.y,
            width: frame.plot.width,
            height: frame.plot.height
        )

        var points: [CGPoint] = []
        points.reserveCapacity(hi - lo + 1)
        for idx in lo...hi where model.bars.indices.contains(idx) {
            let px = ChartMath.cg(frame.x(forBarAt: idx))
            let py = ChartMath.cg(frame.y(forPrice: model.bars[idx].close))
            points.append(CGPoint(x: px, y: py))
        }
        guard !points.isEmpty else { return }

        ctx.saveGState()
        ctx.clip(to: plotRect)
        if model.isFrozen {
            ctx.setAlpha(0.55)
        }

        let isUp: Bool
        if let explicitUp = model.lastPriceIsUp {
            isUp = explicitUp
        } else {
            isUp = frame.lastMark.isUp
        }

        let lineColor: NSColor
        let areaColor: NSColor
        let lineWidth: CGFloat

        if layout.style == .stage {
            lineColor = theme.accent
            areaColor = theme.accent.withAlphaComponent(0.18)
            lineWidth = 1.6
        } else if layout.isCompactSparkTile {
            lineColor = isUp ? theme.riseFill : theme.fallFill
            areaColor = theme.accent.withAlphaComponent(0.07)
            lineWidth = 1.4
        } else {
            lineColor = theme.accent
            areaColor = theme.accent.withAlphaComponent(0.12)
            lineWidth = 1.5
        }

        if points.count == 1 {
            let p = points[0]
            let half = max(1.0, ChartMath.cg(frame.barWidth) * 0.5)
            ctx.setStrokeColor(lineColor.cgColor)
            ctx.setLineWidth(lineWidth)
            ctx.move(to: CGPoint(x: p.x - half, y: p.y))
            ctx.addLine(to: CGPoint(x: p.x + half, y: p.y))
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        // Closed area under the line segment
        ctx.beginPath()
        ctx.move(to: CGPoint(x: points[0].x, y: plotRect.maxY))
        for pt in points {
            ctx.addLine(to: pt)
        }
        ctx.addLine(to: CGPoint(x: points[points.count - 1].x, y: plotRect.maxY))
        ctx.closePath()
        ctx.setFillColor(areaColor.cgColor)
        ctx.fillPath()

        // Smooth polyline stroke
        ctx.beginPath()
        ctx.move(to: points[0])
        for pt in points.dropFirst() {
            ctx.addLine(to: pt)
        }
        ctx.setStrokeColor(lineColor.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.strokePath()

        ctx.restoreGState()
    }

    private static func drawAverageSegment(
        in ctx: CGContext,
        curve: ComputedAverageCurve,
        frame: ChartFrame,
        style: ChartStyle,
        fromIndex: Int,
        toIndexInclusive: Int,
        theme: KeelTheme
    ) {
        let lo = max(frame.fromIndex, fromIndex)
        let hi = min(frame.toIndex, toIndexInclusive)
        guard lo <= hi else { return }

        let plotRect = ChartMath.safeRect(
            x: frame.plot.x,
            y: frame.plot.y,
            width: frame.plot.width,
            height: frame.plot.height
        )

        let color: NSColor
        let dashes: [CGFloat]
        let lineWidth: CGFloat = style == .alert ? 1.5 : 1.3

        if style == .alert {
            color = theme.tint
            dashes = []
        } else {
            switch (curve.spec.kind, curve.spec.period) {
            case (.simple, 5):
                color = theme.muted
                dashes = [2, 2]
            case (.simple, 10):
                color = theme.accent
                dashes = [4, 2]
            case (.simple, 20):
                color = theme.accent
                dashes = []
            case (.simple, 50):
                color = theme.warningFill
                dashes = []
            case (.simple, 200):
                color = theme.text.withAlphaComponent(0.55)
                dashes = []
            default:
                color = curve.spec.kind == .exponential ? theme.tint : theme.accent
                dashes = curve.spec.kind == .exponential ? [5, 2] : []
            }
        }

        ctx.saveGState()
        ctx.clip(to: plotRect)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.setLineJoin(.round)
        if !dashes.isEmpty {
            ctx.setLineDash(phase: 0, lengths: dashes)
        }

        strokeSeriesValues(
            in: ctx,
            values: curve.values,
            fromIndex: lo,
            toIndexInclusive: hi,
            xForIndex: { ChartMath.cg(frame.x(forBarAt: $0)) },
            yForValue: { ChartMath.cg(frame.y(forPrice: $0)) }
        )
        ctx.restoreGState()
    }

    private static func drawBollingerSegment(
        in ctx: CGContext,
        bollinger: ComputedBollingerCurves,
        frame: ChartFrame,
        fromIndex: Int,
        toIndexInclusive: Int,
        theme: KeelTheme
    ) {
        let lo = max(frame.fromIndex, fromIndex)
        let hi = min(frame.toIndex, toIndexInclusive)
        guard lo <= hi else { return }

        let plotRect = ChartMath.safeRect(
            x: frame.plot.x,
            y: frame.plot.y,
            width: frame.plot.width,
            height: frame.plot.height
        )

        ctx.saveGState()
        ctx.clip(to: plotRect)

        let upperValues: [Double?] = bollinger.points.map { $0?.upper }
        let middleValues: [Double?] = bollinger.points.map { $0?.middle }
        let lowerValues: [Double?] = bollinger.points.map { $0?.lower }

        if bollinger.spec.display == .allBands && hi > lo {
            // Soft shaded channel between upper and lower band
            var upperPts: [CGPoint] = []
            var lowerPts: [CGPoint] = []
            for idx in lo...hi where bollinger.points.indices.contains(idx) {
                if let pt = bollinger.points[idx] {
                    let px = ChartMath.cg(frame.x(forBarAt: idx))
                    upperPts.append(CGPoint(x: px, y: ChartMath.cg(frame.y(forPrice: pt.upper))))
                    lowerPts.append(CGPoint(x: px, y: ChartMath.cg(frame.y(forPrice: pt.lower))))
                }
            }
            if upperPts.count >= 2 {
                ctx.beginPath()
                ctx.move(to: upperPts[0])
                for p in upperPts.dropFirst() { ctx.addLine(to: p) }
                for p in lowerPts.reversed() { ctx.addLine(to: p) }
                ctx.closePath()
                ctx.setFillColor(theme.accent.withAlphaComponent(0.07).cgColor)
                ctx.fillPath()
            }
        }

        ctx.setLineJoin(.round)

        if bollinger.spec.display == .allBands || bollinger.spec.display == .upperOnly {
            ctx.setStrokeColor(theme.tint.cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [])
            strokeSeriesValues(
                in: ctx,
                values: upperValues,
                fromIndex: lo,
                toIndexInclusive: hi,
                xForIndex: { ChartMath.cg(frame.x(forBarAt: $0)) },
                yForValue: { ChartMath.cg(frame.y(forPrice: $0)) }
            )
        }

        if bollinger.spec.display == .allBands {
            ctx.setStrokeColor(theme.warningFill.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(1.1)
            ctx.setLineDash(phase: 0, lengths: [3, 2])
            strokeSeriesValues(
                in: ctx,
                values: middleValues,
                fromIndex: lo,
                toIndexInclusive: hi,
                xForIndex: { ChartMath.cg(frame.x(forBarAt: $0)) },
                yForValue: { ChartMath.cg(frame.y(forPrice: $0)) }
            )
        }

        if bollinger.spec.display == .allBands || bollinger.spec.display == .lowerOnly {
            ctx.setStrokeColor(theme.tint.cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineDash(phase: 0, lengths: [])
            strokeSeriesValues(
                in: ctx,
                values: lowerValues,
                fromIndex: lo,
                toIndexInclusive: hi,
                xForIndex: { ChartMath.cg(frame.x(forBarAt: $0)) },
                yForValue: { ChartMath.cg(frame.y(forPrice: $0)) }
            )
        }

        ctx.restoreGState()
    }

    private static func drawComparisonSeries(
        in ctx: CGContext,
        seriesList: [ChartComparisonSeries],
        frame: ChartFrame,
        theme: KeelTheme
    ) {
        let plotRect = ChartMath.safeRect(
            x: frame.plot.x,
            y: frame.plot.y,
            width: frame.plot.width,
            height: frame.plot.height
        )
        ctx.saveGState()
        ctx.clip(to: plotRect)

        for series in seriesList where series.bars.count >= 2 {
            ctx.saveGState()
            switch series.style {
            case .solidAccent:
                ctx.setStrokeColor(theme.accent.cgColor)
                ctx.setLineWidth(1.6)
            case .dashedPrimary:
                ctx.setStrokeColor(theme.text.cgColor)
                ctx.setLineWidth(1.6)
                ctx.setLineDash(phase: 0, lengths: [6, 3])
            case .dottedMuted:
                ctx.setStrokeColor(theme.muted.cgColor)
                ctx.setLineWidth(2.0)
                ctx.setLineCap(.round)
                ctx.setLineDash(phase: 0, lengths: [1.5, 3.0])
            }
            let values = series.bars.map { Optional($0.close) }
            strokeSeriesValues(
                in: ctx,
                values: values,
                fromIndex: 0,
                toIndexInclusive: series.bars.count - 1,
                xForIndex: { ChartMath.cg(frame.x(forBarAt: $0)) },
                yForValue: { ChartMath.cg(frame.y(forPrice: $0)) }
            )
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    private static func drawCustomPayoff(
        in ctx: CGContext,
        payoff: PayoffChartGeometry,
        points: [PayoffPoint],
        plotRect: CGRect,
        theme: KeelTheme
    ) {
        let sorted = points.filter { $0.price.isFinite && $0.atExpiry.isFinite }.sorted { $0.price < $1.price }
        guard sorted.count >= 2 else { return }
        ctx.saveGState()
        ctx.clip(to: plotRect)

        let zeroY = ChartMath.cg(payoff.zeroY)

        // Zero reference line
        ctx.saveGState()
        ctx.setStrokeColor(theme.muted.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.move(to: CGPoint(x: plotRect.minX, y: ChartMath.pixelAligned(payoff.zeroY)))
        ctx.addLine(to: CGPoint(x: plotRect.maxX, y: ChartMath.pixelAligned(payoff.zeroY)))
        ctx.strokePath()
        ctx.restoreGState()

        // Profit & loss shaded areas clipped above and below `zeroY`
        let expiryPts = sorted.map { pt in
            CGPoint(
                x: ChartMath.cg(payoff.x(forPrice: pt.price)),
                y: ChartMath.cg(payoff.y(forValue: pt.atExpiry))
            )
        }

        for isProfit in [true, false] {
            let clipHalf = isProfit
                ? CGRect(x: plotRect.minX, y: plotRect.minY, width: plotRect.width, height: max(0, zeroY - plotRect.minY))
                : CGRect(x: plotRect.minX, y: zeroY, width: plotRect.width, height: max(0, plotRect.maxY - zeroY))
            guard clipHalf.height > 0 else { continue }
            ctx.saveGState()
            ctx.clip(to: clipHalf)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: expiryPts[0].x, y: zeroY))
            for p in expiryPts { ctx.addLine(to: p) }
            ctx.addLine(to: CGPoint(x: expiryPts[expiryPts.count - 1].x, y: zeroY))
            ctx.closePath()
            ctx.setFillColor((isProfit ? theme.riseFill : theme.fallFill).withAlphaComponent(0.14).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }

        // Today dashed curve
        let todayPts: [CGPoint] = sorted.compactMap { pt in
            guard let td = pt.today, td.isFinite else { return nil }
            return CGPoint(
                x: ChartMath.cg(payoff.x(forPrice: pt.price)),
                y: ChartMath.cg(payoff.y(forValue: td))
            )
        }
        if todayPts.count >= 2 {
            ctx.saveGState()
            ctx.setStrokeColor(theme.text.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(1.3)
            ctx.setLineDash(phase: 0, lengths: [5, 3])
            ctx.beginPath()
            ctx.move(to: todayPts[0])
            for p in todayPts.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
            ctx.restoreGState()
        }

        // At-expiry primary curve
        ctx.setStrokeColor(theme.accent.cgColor)
        ctx.setLineWidth(1.7)
        ctx.setLineJoin(.round)
        ctx.beginPath()
        ctx.move(to: expiryPts[0])
        for p in expiryPts.dropFirst() { ctx.addLine(to: p) }
        ctx.strokePath()

        ctx.restoreGState()
    }

    // MARK: - Sub-Pane Renderers (`RSI`, `MACD`, `KDJ`)

    private static func drawSubPaneStatic(
        in ctx: CGContext,
        subPane: ChartSubPaneLayout,
        priceAxisRect: CGRect,
        theme: KeelTheme
    ) {
        // Hairline top divider across plot + right axis
        let sepY = ChartMath.pixelAligned(Double(subPane.containerRect.minY))
        ctx.saveGState()
        ctx.setStrokeColor(theme.separator.cgColor)
        ctx.setLineWidth(1.0)
        ctx.move(to: CGPoint(x: subPane.containerRect.minX, y: sepY))
        ctx.addLine(to: CGPoint(x: max(subPane.containerRect.maxX, priceAxisRect.maxX), y: sepY))
        ctx.strokePath()
        ctx.restoreGState()

        // Title (`RSI 14`, `MACD 12, 26, 9`, `KDJ 9, 3, 3`)
        if !subPane.title.isEmpty {
            KeelTypography.drawSingleLine(subPane.title, in: subPane.titleRect, font: subPaneTitleFont, color: theme.muted)
        }

        // Dashed horizontal reference levels (`70`, `30`, `0`, `20`, `80`) & right-axis labels
        let refFont = subPaneRefFont
        ctx.saveGState()
        ctx.setStrokeColor(theme.faint.cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [2, 3])
        for ref in subPane.referenceLines where ref.y.isFinite {
            let ry = ChartMath.pixelAligned(ref.y)
            ctx.move(to: CGPoint(x: subPane.plotRect.minX, y: ry))
            ctx.addLine(to: CGPoint(x: subPane.plotRect.maxX, y: ry))
        }
        ctx.strokePath()
        ctx.restoreGState()

        if priceAxisRect.width >= 24 {
            for ref in subPane.referenceLines where ref.y.isFinite {
                let labelRect = CGRect(
                    x: subPane.plotRect.maxX + 6,
                    y: ChartMath.cg(ref.y) - 7,
                    width: max(0, priceAxisRect.width - 8),
                    height: 14
                )
                KeelTypography.drawSingleLine(ref.label, in: labelRect, font: refFont, color: theme.muted)
            }
        }
    }

    private static func drawSubPaneRange(
        in ctx: CGContext,
        subPane: ChartSubPaneLayout,
        frame: ChartFrame,
        fromIndex: Int,
        toIndexInclusive: Int,
        theme: KeelTheme
    ) {
        let lo = max(frame.fromIndex, fromIndex)
        let hi = min(frame.toIndex, toIndexInclusive)
        guard lo <= hi else { return }

        ctx.saveGState()
        ctx.clip(to: subPane.plotRect)

        // MACD histogram bars (batched by sign so thousands of bars take 2 CG calls instead of 4,000, `A138`)
        var posRects: [CGRect] = []
        var negRects: [CGRect] = []
        if lo == hi {
            for bar in subPane.histogramBars.reversed() {
                if bar.barIndex == lo {
                    let rect = ChartMath.safeRect(x: bar.x, y: bar.y0, width: bar.width, height: max(1.0, bar.y1 - bar.y0))
                    if bar.isPositive { posRects.append(rect) } else { negRects.append(rect) }
                    break
                }
                if bar.barIndex < lo { break }
            }
        } else {
            for bar in subPane.histogramBars where bar.barIndex >= lo && bar.barIndex <= hi {
                let rect = ChartMath.safeRect(x: bar.x, y: bar.y0, width: bar.width, height: max(1.0, bar.y1 - bar.y0))
                if bar.isPositive { posRects.append(rect) } else { negRects.append(rect) }
            }
        }
        if !posRects.isEmpty {
            ctx.setFillColor(theme.riseFill.withAlphaComponent(0.42).cgColor)
            ctx.fill(posRects)
        }
        if !negRects.isEmpty {
            ctx.setFillColor(theme.fallFill.withAlphaComponent(0.42).cgColor)
            ctx.fill(negRects)
        }

        // Oscillator polylines
        for line in subPane.lines {
            let color: NSColor
            switch line.role {
            case .primary:
                color = theme.tint
            case .secondary:
                color = theme.warningFill
            case .tertiary:
                color = theme.text.withAlphaComponent(0.65)
            }
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.3)
            ctx.setLineJoin(.round)
            strokeSeriesValues(
                in: ctx,
                values: line.values,
                fromIndex: lo,
                toIndexInclusive: hi,
                xForIndex: { ChartMath.cg(frame.x(forBarAt: $0)) },
                yForValue: { ChartMath.cg(subPane.y(forValue: $0)) }
            )
        }

        ctx.restoreGState()
    }

    private static func strokeSeriesValues(
        in ctx: CGContext,
        values: [Double?],
        fromIndex: Int,
        toIndexInclusive: Int,
        xForIndex: (Int) -> CGFloat,
        yForValue: (Double) -> CGFloat
    ) {
        guard fromIndex <= toIndexInclusive else { return }
        ctx.beginPath()
        var penDown = false
        for idx in fromIndex...toIndexInclusive {
            guard values.indices.contains(idx), let val = values[idx], val.isFinite else {
                penDown = false
                continue
            }
            let pt = CGPoint(x: xForIndex(idx), y: yForValue(val))
            guard pt.x.isFinite, pt.y.isFinite else {
                penDown = false
                continue
            }
            if !penDown {
                ctx.move(to: pt)
                penDown = true
            } else {
                ctx.addLine(to: pt)
            }
        }
        ctx.strokePath()
    }
}
