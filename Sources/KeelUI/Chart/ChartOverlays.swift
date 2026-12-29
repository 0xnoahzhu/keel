import AppKit
import CoreGraphics
import Foundation
import KeelDomain

// MARK: - Public Tag & Overlay Inspection Snapshots

/// Semantic placement bucket of a rendered chart label or pill tag.
public enum ChartTagCategory: String, Sendable, Hashable, Codable, CaseIterable {
    case plotLineTag
    case priceAxisTag
    case priceAxisTick
    case timeAxisTag
    case timeAxisTick
    case extremeCallout
    case sessionHeader
    case railEntry
    case topReferenceTag
    case pinnedVolumeTag
}

/// Exact positioned bounding box of a rendered tag on `ChartCanvasView` (used for hit-testing and non-overlap verification).
public struct ChartPlacedTag: Sendable, Hashable, Identifiable {
    public let id: String
    public let category: ChartTagCategory
    public let text: String
    public let frame: CGRect
    public let lineId: String?
    public let dropButtonFrame: CGRect?
    public let isDraggable: Bool

    public init(
        id: String,
        category: ChartTagCategory,
        text: String,
        frame: CGRect,
        lineId: String? = nil,
        dropButtonFrame: CGRect? = nil,
        isDraggable: Bool = false
    ) {
        self.id = id
        self.category = category
        self.text = text
        self.frame = frame
        self.lineId = lineId
        self.dropButtonFrame = dropButtonFrame
        self.isDraggable = isDraggable
    }
}

/// Complete de-collided overlay geometry for a single chart render pass.
public struct ChartOverlayPlan: Sendable, Hashable {
    public let placedTags: [ChartPlacedTag]
    public let toolResultCardRect: CGRect?
    public let toolClearButtonRect: CGRect?
    public let emptyStateActionRect: CGRect?
    public let lastPriceLineY: CGFloat?
    public let lastPriceTagRect: CGRect?

    internal let plotLineEntries: [ResolvedPlotLineOverlay]
    internal let stageRailLayout: PeekRailLayout?
    internal let stageSessionSeamXs: [CGFloat]
    internal let stageVerticalLines: [ResolvedStageVerticalLine]
    internal let stageEventMarkers: [ResolvedEventMarker]
    internal let priceAxisPills: [ResolvedAxisPill]
    internal let priceAxisTicks: [ResolvedAxisTick]
    internal let timeAxisPills: [ResolvedAxisPill]
    internal let timeAxisTicks: [ResolvedAxisTick]
    internal let sessionHeaders: [ResolvedTextCallout]
    internal let extremeCallouts: [ResolvedExtremeCallout]
    internal let pinnedColumn: ResolvedPinnedColumn?
    internal let crosshairGeometry: ResolvedCrosshairOverlay?
    internal let toolDrawing: ResolvedToolDrawing?
    internal let cornerNote: ChartWord?
    internal let lineObstructionRects: [CGRect]

    /// The line whose × drop button contains `point` (topmost draw order wins).
    internal func dropButtonLineId(at point: CGPoint) -> String? {
        plotLineEntries.reversed().first { $0.dropButtonRect?.contains(point) == true }?.line.id
    }

    /// True when `point` sits in the 3 pt gap (or vertical margins around the ×) between a tag pill and its × button.
    internal func isInDropGap(at point: CGPoint) -> Bool {
        plotLineEntries.contains { entry in
            guard let pill = entry.pillRect, let drop = entry.dropButtonRect else { return false }
            return pill.union(drop).contains(point) && !pill.contains(point) && !drop.contains(point)
        }
    }
}

// MARK: - Internal Resolved Overlay Primitives

internal struct ResolvedPlotLineOverlay: Sendable, Hashable {
    let line: ChartTaggedLine
    let lineY: CGFloat
    let offRange: LevelOffRange?
    let drawHorizontalLine: Bool
    let pillRect: CGRect?
    let dropButtonRect: CGRect?
    let displayText: String
    let showsGripDots: Bool
}

internal struct ResolvedAxisPill: Sendable, Hashable {
    enum Style: Sendable, Hashable {
        case lastUp
        case lastDown
        case lastFrozen
        case lastFlat
        case lastNeutral
        case alertWarning
        case highContrastPointer
        case lockClock(timeText: String, periodText: String)
        case eventMarker(tone: PeekRailTone)
    }

    let id: String
    let primaryText: String
    let secondaryText: String?
    let showsBellIcon: Bool
    let rect: CGRect
    let style: Style
    let lineId: String?
    let isDraggable: Bool
}

internal struct ResolvedAxisTick: Sendable, Hashable {
    let id: String
    let text: String
    let rect: CGRect
    let isMajor: Bool
    let alignment: NSTextAlignment
}

internal struct ResolvedTextCallout: Sendable, Hashable {
    let id: String
    let text: String
    let rect: CGRect
}

internal struct ResolvedExtremeCallout: Sendable, Hashable {
    let id: String
    let anchorX: CGFloat
    let anchorY: CGFloat
    let leaderEndX: CGFloat
    /// Level with the candle, or where the price stands that had to give way to a tag.
    let leaderEndY: CGFloat
    /// Empty where no place was free: the line alone marks the candle.
    let text: String
    let textRect: CGRect
    let alignment: NSTextAlignment

    /// The text and the line to it, with a little room around both.
    var drawnRect: CGRect {
        CGRect(
            x: min(anchorX, leaderEndX), y: min(anchorY, leaderEndY), width: abs(leaderEndX - anchorX), height: abs(leaderEndY - anchorY)
        ).union(textRect).insetBy(dx: -4.0, dy: -4.0)
    }
}

internal struct ResolvedPinnedColumn: Sendable, Hashable {
    let badgeText: String?
    let badgeRect: CGRect?
}

internal struct ResolvedCrosshairOverlay: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        case full(x: CGFloat, y: CGFloat?, topY: CGFloat, bottomY: CGFloat, minX: CGFloat, maxX: CGFloat)
        case linked(x: CGFloat, topY: CGFloat, bottomY: CGFloat)
        case lockNow(x: CGFloat, topY: CGFloat, bottomY: CGFloat)
    }
    let kind: Kind
}

internal struct ResolvedStageVerticalLine: Sendable, Hashable {
    let spec: ChartVerticalLineSpec
    let lineX: CGFloat
    let plotTopY: CGFloat
    let plotBottomY: CGFloat
    let tagRect: CGRect?
    let elbowEndX: CGFloat?
}

internal struct ResolvedEventMarker: Sendable, Hashable {
    let id: String
    let dotX: CGFloat
    let dotY: CGFloat
    let tone: PeekRailTone
    let tagRect: CGRect?
    let tagText: String?
    let needsBentStem: Bool
}

internal struct ResolvedToolDrawing: Sendable, Hashable {
    struct Segment: Sendable, Hashable {
        let p0: CGPoint
        let p1: CGPoint
        let isDashed: Bool
    }
    struct PivotLabel: Sendable, Hashable {
        let text: String
        let rect: CGRect
        let isFigure: Bool
    }
    struct RuleRow: Sendable, Hashable {
        let text: String
        let isWarning: Bool
        let isFigure: Bool
    }

    let shadedBox: CGRect?
    let segments: [Segment]
    let labels: [PivotLabel]
    let title: String
    let clearButtonTitle: String?
    let rules: [RuleRow]
    let cardRect: CGRect
    let clearButtonRect: CGRect?
}

/// What the pointer is over and what shows it: a label that can be dragged, and the buttons drawn on the chart.
internal enum ChartHotSpot: Sendable, Hashable {
    case label(String)
    case drop(String)
    case clearTool
    case emptyAction
}

// MARK: - Overlay Planner & Core Graphics Renderer

internal enum ChartOverlays {
    // Kept fonts: cached in `KeelTypography` and never allocated per frame or per tick (`A153`).
    private static var figure11: NSFont { KeelTypography.figures(ofSize: 11, weight: .regular) }
    private static var figure11Bold: NSFont { KeelTypography.figures(ofSize: 11, weight: .semibold) }
    private static var figure12Bold: NSFont { KeelTypography.figures(ofSize: 12, weight: .semibold) }
    private static var figure13Bold: NSFont { KeelTypography.figures(ofSize: 13, weight: .semibold) }
    private static var figure18Bold: NSFont { KeelTypography.figures(ofSize: 18, weight: .semibold) }
    private static var word11: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular) }
    private static var word11Medium: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .medium) }
    private static var word11Bold: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .semibold) }
    private static var word12: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .regular) }
    private static var word12Bold: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .semibold) }
    private static var word13: NSFont { KeelTypography.systemFont(ofSize: 13, weight: .regular) }
    private static var actionFont: NSFont { KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .regular, tabularDigits: false) }

    /// Splits a `"Vol 804.8K"`-style pair into its word prefix and numeric suffix so each draws in its own font.
    private static func splitLabelAndFigure(_ text: String) -> (word: String, figure: String)? {
        guard let space = text.lastIndex(of: " ") else { return nil }
        let suffix = text[text.index(after: space)...]
        guard let first = suffix.first, first.isNumber || first == "+" || first == "-" || first == "\u{2212}" else { return nil }
        return (String(text[...space]), String(suffix))
    }

    // MARK: - De-Collided Layout Planning

    static func plan(
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        activeDragPriceByLineId: [String: Double] = [:],
        hoverCrosshairOverride: ChartCrosshairState? = nil,
        hotSpot: ChartHotSpot? = nil
    ) -> ChartOverlayPlan {
        if layout.style == .stage {
            return planStageOverlays(
                model: model,
                layout: layout,
                hoverCrosshairOverride: hoverCrosshairOverride
            )
        }

        let frame = layout.frame
        let plotRect = ChartMath.safeRect(
            x: frame.plot.x,
            y: frame.plot.y,
            width: frame.plot.width,
            height: frame.plot.height
        )

        var allTags: [ChartPlacedTag] = []

        // Effective lines with live drag overrides applied
        let effectiveLines: [ChartTaggedLine] = (layout.style == .lock) ? [] : model.lines.map { item in
            if let overridePx = activeDragPriceByLineId[item.id], overridePx.isFinite {
                var updated = item
                updated.price = overridePx
                return updated
            }
            return item
        }

        // 1. Partition lines by resolved tag placement
        var plotTrailingLines: [ChartTaggedLine] = []
        var priceAxisLines: [ChartTaggedLine] = []
        var untaggedLines: [ChartTaggedLine] = []

        for line in effectiveLines where line.price.isFinite {
            let resolvedPlacement: ChartTagPlacement
            if layout.isCompactSparkTile {
                resolvedPlacement = .none
            } else {
                switch line.tagPlacement {
                case .automatic:
                    if layout.style == .alert && line.tone == .alert {
                        resolvedPlacement = .priceAxis
                    } else {
                        resolvedPlacement = .plotTrailing
                    }
                case .leaderRail:
                    resolvedPlacement = .plotTrailing
                default:
                    resolvedPlacement = line.tagPlacement
                }
            }
            switch resolvedPlacement {
            case .plotTrailing:
                plotTrailingLines.append(line)
            case .priceAxis:
                priceAxisLines.append(line)
            case .none, .automatic, .leaderRail:
                untaggedLines.append(line)
            }
        }

        // Compute chart words once for layout, extreme avoidance, and line-obstruction splitting.
        let computedHours = (model.showsSessionBands && !layout.isCompactSparkTile
            && (layout.style == .full || layout.style == .tile || layout.style == .order))
            ? hourWords(model: model, layout: layout) : []
        let computedDays = dayWords(model: model, layout: layout)
        let computedProfile = profileWord(model: model, layout: layout, hours: computedHours, days: computedDays)
        let computedCornerNote = cornerNoteWord(model: model, layout: layout)

        // 2. De-collide plot-trailing line tags (22 pt pill + outer border/focus ring + at least 2 pt clear gap; whole tag in 11 pt Menlo)
        let tagFont = figure11
        let tagHeight: CGFloat = 22.0
        let minCompactPitch: Double = 22.0
        let minTagClearGap: Double = 2.0
        // On daily and longer charts the newest candles stay in sight: the tags stand at the left end (`A102`, point 3), and so they do
        // where somebody has gone back and other candles stand at the right edge (`A119`).
        let isPagedBack = frame.visibleCount > 0 && frame.toIndex < model.bars.count - 1
        let tagsAreAtLeft = (!model.interval.isIntraday || isPagedBack) && [.full, .tile, .order].contains(layout.style)
        let noteRoom = tagsAreAtLeft && frame.volumeBox == nil && model.cornerNote?.isEmpty == false ? 24.0 : 0.0
        var resolvedPlotLines: [ResolvedPlotLineOverlay] = []

        if !plotTrailingLines.isEmpty && plotRect.height >= tagHeight + 2.0 {
            let maxFittingTags = max(1, Int(floor(Double(plotRect.height - 2.0) / minCompactPitch)))
            let prioritizedIndices: [Int]
            if plotTrailingLines.count > maxFittingTags {
                prioritizedIndices = Array(
                    plotTrailingLines.indices.sorted { a, b in
                        lineTagPriority(plotTrailingLines[a]) > lineTagPriority(plotTrailingLines[b])
                    }.prefix(maxFittingTags)
                ).sorted()
            } else {
                prioritizedIndices = Array(plotTrailingLines.indices)
            }
            let keptSet = Set(prioritizedIndices)

            struct TagSortEntry {
                let idx: Int
                let line: ChartTaggedLine
                let rawY: Double
                let off: LevelOffRange?
                let outerMargin: Double
            }
            let sortedEntries: [TagSortEntry] = prioritizedIndices.map { idx in
                let l = plotTrailingLines[idx]
                let px = l.price.isFinite ? l.price : frame.minPrice
                let rawY = frame.y(forPrice: px)
                let off: LevelOffRange? = rawY < frame.plot.minY - 0.05 ? .above : (rawY > frame.plot.maxY + 0.05 ? .below : nil)
                return TagSortEntry(
                    idx: idx,
                    line: l,
                    rawY: rawY,
                    off: off,
                    outerMargin: tagOuterVerticalMargin(for: l)
                )
            }.sorted { lhs, rhs in
                // Selected alert keeps its edge place when sharing the top or bottom edge with another off-range tag (`A164`).
                if lhs.off == .above && rhs.off == .above && lhs.line.isSelected != rhs.line.isSelected {
                    return lhs.line.isSelected
                }
                if lhs.off == .below && rhs.off == .below && lhs.line.isSelected != rhs.line.isSelected {
                    return !lhs.line.isSelected
                }
                if lhs.rawY != rhs.rawY {
                    return lhs.rawY < rhs.rawY
                }
                return lhs.idx < rhs.idx
            }

            let topMargin = sortedEntries.first?.outerMargin ?? 1.0
            let bottomMargin = sortedEntries.last?.outerMargin ?? 1.0
            // At the right end the words of the volume by price stand above the tags.
            let words = tagsAreAtLeft ? nil : computedProfile?.rect
            let loBound = (words.map { Double($0.maxY) } ?? frame.plot.minY) + Double(tagHeight) * 0.5 + max(1.0, topMargin)
            let hiBound = max(loBound, frame.plot.maxY - noteRoom - Double(tagHeight) * 0.5 - max(1.0, bottomMargin))

            let pitches: [Double] = (0..<max(0, sortedEntries.count - 1)).map { k in
                Double(tagHeight) + sortedEntries[k].outerMargin + sortedEntries[k + 1].outerMargin + minTagClearGap
            }
            let anchoredRank = sortedEntries.firstIndex { $0.line.isSelected }
            let solvedYs = LevelSpreader.spreadVariablePitch(
                sortedTargets: sortedEntries.map(\.rawY),
                pitches: pitches,
                bounds: loBound...hiBound,
                anchoredRank: anchoredRank
            )
            var placedByLineId: [String: (labelY: Double, offRange: LevelOffRange?)] = [:]
            for (rank, entry) in sortedEntries.enumerated() {
                let roundedY = (solvedYs[rank] * 10.0).rounded() / 10.0
                placedByLineId[entry.line.id] = (roundedY, entry.off)
            }

            for (idx, line) in plotTrailingLines.enumerated() {
                let rawY = frame.y(forPrice: line.price)
                let clampedY = ChartMath.cg(min(max(rawY, frame.plot.minY), frame.plot.maxY))
                let off: LevelOffRange? = rawY < frame.plot.minY - 0.05 ? .above : (rawY > frame.plot.maxY + 0.05 ? .below : nil)

                guard keptSet.contains(idx), let placed = placedByLineId[line.id] else {
                    resolvedPlotLines.append(
                        ResolvedPlotLineOverlay(
                            line: line,
                            lineY: clampedY,
                            offRange: off,
                            drawHorizontalLine: off == nil,
                            pillRect: nil,
                            dropButtonRect: nil,
                            displayText: line.label,
                            showsGripDots: false
                        )
                    )
                    continue
                }

                let isActivelyDragged = activeDragPriceByLineId[line.id] != nil
                let showGrip = line.isDraggable
                    && (line.showsPendingDropButton || isActivelyDragged || hotSpot == .label(line.id))
                    && layout.style != .tile
                let prefix = placed.offRange == .above ? "\u{2191} " : (placed.offRange == .below ? "\u{2193} " : "")
                let iconExtra: CGFloat = (line.showsBellIcon ? 16.0 : 0.0) + (showGrip ? 16.0 : 0.0)
                let dropGap: CGFloat = 3.0
                let dropSide: CGFloat = ChartButtonLook.miniHeight
                let dropExtra: CGFloat = line.showsPendingDropButton ? (dropGap + dropSide) : 0.0
                let plotAvailableForPill = max(0, plotRect.width - 8.0 - dropExtra)
                let maxPillW = min(max(36.0, plotRect.width - 12.0 - dropExtra), plotAvailableForPill)
                let maxTextW = max(0, maxPillW - 12.0 - iconExtra)
                let (display, textW) = fittedPlotLineDisplayText(
                    prefix: prefix,
                    label: line.label,
                    leadingWord: line.leadingWord,
                    font: tagFont,
                    maxWidth: maxTextW
                )
                let pillW = min(textW + 12.0 + iconExtra, maxPillW)
                let pillRight = plotRect.maxX - 4.0 - dropExtra
                let pillRect = CGRect(
                    x: tagsAreAtLeft ? plotRect.minX + 4.0 : max(plotRect.minX + 4.0, pillRight - pillW),
                    y: ChartMath.cg(placed.labelY) - tagHeight * 0.5,
                    width: pillW,
                    height: tagHeight
                )
                let dropRect: CGRect? = line.showsPendingDropButton
                    ? CGRect(
                        x: pillRect.maxX + dropGap,
                        y: pillRect.minY + (tagHeight - dropSide) * 0.5,
                        width: dropSide,
                        height: dropSide
                    )
                    : nil
                let unionFrame = dropRect.map { pillRect.union($0) } ?? pillRect

                resolvedPlotLines.append(
                    ResolvedPlotLineOverlay(
                        line: line,
                        lineY: clampedY,
                        offRange: placed.offRange,
                        drawHorizontalLine: placed.offRange == nil,
                        pillRect: pillRect,
                        dropButtonRect: dropRect,
                        displayText: display,
                        showsGripDots: showGrip
                    )
                )
                allTags.append(
                    ChartPlacedTag(
                        id: "line-tag-\(line.id)",
                        category: .plotLineTag,
                        text: display,
                        frame: unionFrame,
                        lineId: line.id,
                        dropButtonFrame: dropRect,
                        isDraggable: line.isDraggable
                    )
                )
            }
        }

        for line in untaggedLines {
            let rawY = frame.y(forPrice: line.price)
            let off: LevelOffRange? = rawY < frame.plot.minY - 0.05 ? .above : (rawY > frame.plot.maxY + 0.05 ? .below : nil)
            let clampedY = ChartMath.cg(min(max(rawY, frame.plot.minY), frame.plot.maxY))
            resolvedPlotLines.append(
                ResolvedPlotLineOverlay(
                    line: line,
                    lineY: clampedY,
                    offRange: off,
                    drawHorizontalLine: off == nil,
                    pillRect: nil,
                    dropButtonRect: nil,
                    displayText: line.label,
                    showsGripDots: false
                )
            )
        }

        for line in priceAxisLines {
            let rawY = frame.y(forPrice: line.price)
            let off: LevelOffRange? = rawY < frame.plot.minY - 0.05 ? .above : (rawY > frame.plot.maxY + 0.05 ? .below : nil)
            let clampedY = ChartMath.cg(min(max(rawY, frame.plot.minY), frame.plot.maxY))
            resolvedPlotLines.append(
                ResolvedPlotLineOverlay(
                    line: line,
                    lineY: clampedY,
                    offRange: off,
                    drawHorizontalLine: off == nil,
                    pillRect: nil,
                    dropButtonRect: nil,
                    displayText: line.label,
                    showsGripDots: false
                )
            )
        }

        // 3. Session band top labels (`.full`, `.tile`, `.order` when `band.width > 64` and `sessionLabels` provided)
        var sessionHeaders: [ResolvedTextCallout] = []
        for (bIdx, word) in computedHours where !intersectsAny(word.rect.insetBy(dx: -2, dy: -1), in: allTags) {
            let id = "session-\(bIdx)-\(frame.bands[bIdx].session.rawValue)"
            sessionHeaders.append(ResolvedTextCallout(id: id, text: word.text, rect: word.rect))
            allTags.append(ChartPlacedTag(id: id, category: .sessionHeader, text: word.text, frame: word.rect))
        }

        // 4. Visible High & Low extreme callouts (`185.83`, `177.50`), yielding to plot-trailing line tags
        let showExtremes: Bool
        if let explicit = model.showsVisibleExtremes {
            showExtremes = explicit && !layout.isCompactSparkTile
        } else {
            showExtremes = !layout.isCompactSparkTile && (layout.style == .full || layout.style == .tile || layout.style == .order)
        }

        // The days and the words of the volume by price are drawn with the candles; the two prices give way to them.
        // So does the note in the lower left corner (A117), any shifted tag's leader, and no line of an order or average cost runs through them.
        let chartWords = computedDays + [computedProfile, computedCornerNote].compactMap(\.self)
        let words = chartWords.map {
            ChartPlacedTag(id: "word-\($0.text)", category: .sessionHeader, text: $0.text, frame: $0.rect)
        }
        let lineObstructionRects = (chartWords.map(\.rect) + sessionHeaders.map(\.rect)).map { $0.insetBy(dx: -3.0, dy: -1.0) }
        let tagLeaders: [ChartPlacedTag] = resolvedPlotLines.compactMap { item in
            guard item.drawHorizontalLine, let pillRect = item.pillRect,
                  let seg = leader(of: pillRect, to: item.lineY, isAtLeft: pillRect.midX < plotRect.midX) else { return nil }
            let box = CGRect(
                x: min(seg.from.x, seg.to.x),
                y: min(seg.from.y, seg.to.y),
                width: max(1.0, abs(seg.to.x - seg.from.x)),
                height: max(1.0, abs(seg.to.y - seg.from.y))
            )
            return ChartPlacedTag(id: "leader-\(item.line.id)", category: .plotLineTag, text: "", frame: box)
        }
        // The dotted one of the last price is drawn under the same conditions below.
        let lastPrice = model.isPastSeries || layout.style == .alert ? nil : model.lastPrice ?? model.bars.last?.close
        let lineYs = resolvedPlotLines.filter(\.drawHorizontalLine).map(\.lineY)
            + [lastPrice].compactMap(\.self).filter(\.isFinite).map { ChartMath.cg(frame.y(forPrice: $0)) }
        var extremeCallouts: [ResolvedExtremeCallout] = []
        if showExtremes && frame.visibleCount > 0 {
            let hlFont = figure11
            let marks: [(id: String, mark: PriceExtremeMark, isLow: Bool)] = [
                ("extreme-high", frame.highMark, false),
                ("extreme-low", frame.lowMark, true)
            ]
            for entry in marks where entry.mark.index >= 0 && !entry.mark.label.isEmpty {
                let measured = KeelTypography.measureSingleLine(entry.mark.label, font: hlFont)
                let textW = measured.width + 4.0
                let textH = max(14.0, ceil(measured.height))
                let dx: CGFloat = entry.mark.side == .left ? -22.0 : 22.0
                let anchorX = ChartMath.cg(entry.mark.x)
                let anchorY = ChartMath.cg(entry.mark.y)
                let endX = anchorX + dx
                let textX = dx < 0 ? (endX - 3.0 - textW) : (endX + 3.0)
                let textRect = CGRect(
                    x: textX,
                    y: anchorY + (entry.isLow ? 3.0 : -(textH - 1.0)),
                    width: textW,
                    height: textH
                )
                let anchor = CGPoint(x: anchorX, y: anchorY)
                let place = extremePlace(
                    of: textRect, anchor: anchor, isLow: entry.isLow, among: allTags + tagLeaders + words,
                    layout: layout,
                    words: words, lines: lineYs, bars: model.bars, frame: frame, in: plotRect
                )
                let isLeft = (place?.midX ?? textRect.midX) < anchorX
                // A line through a date would strike it out: then the price stands beside its candle without one (`A116`).
                let end: CGPoint
                if let place, place.minX <= anchorX && anchorX <= place.maxX {
                    end = CGPoint(x: anchorX, y: place.midY > anchorY ? place.minY - 2.0 : place.maxY + 2.0)
                } else {
                    end = CGPoint(x: isLeft ? anchorX - 22.0 : anchorX + 22.0, y: place.map { $0.minY == textRect.minY ? anchorY : $0.midY } ?? anchorY)
                }
                let hasLeader = place != nil && !leader(from: anchor, to: end, runsThrough: words)
                let align: NSTextAlignment = (place.map { $0.minX <= anchorX && anchorX <= $0.maxX } == true) ? .center : (isLeft ? .right : .left)
                extremeCallouts.append(
                    ResolvedExtremeCallout(
                        id: entry.id,
                        anchorX: anchorX,
                        anchorY: anchorY,
                        leaderEndX: hasLeader ? end.x : anchorX,
                        leaderEndY: hasLeader ? end.y : anchorY,
                        text: place == nil ? "" : entry.mark.label,
                        textRect: place ?? CGRect(x: isLeft ? anchorX - 22.0 : anchorX, y: anchorY, width: 22.0, height: 1.0),
                        alignment: align
                    )
                )
                if let place {
                    allTags.append(ChartPlacedTag(id: entry.id, category: .extremeCallout, text: entry.mark.label, frame: place))
                }
            }
        }

        // 5. Pinned bar volume highlight & `"Vol ..."` pill
        var resolvedPin: ResolvedPinnedColumn?
        if !layout.isCompactSparkTile,
           layout.style != .lock,
           let pinned = model.pinnedBar,
           pinned.barIndex >= frame.fromIndex,
           pinned.barIndex <= frame.toIndex,
           let volBox = frame.volumeBox {
            let cx = frame.x(forBarAt: pinned.barIndex)
            var badgeRect: CGRect?
            if let badge = pinned.volumeBadgeText, !badge.isEmpty {
                let textW: CGFloat
                if let pair = splitLabelAndFigure(badge) {
                    textW = KeelTypography.measureSingleLine(pair.word, font: word11Bold).width
                        + KeelTypography.measureSingleLine(pair.figure, font: figure11Bold).width
                } else {
                    textW = KeelTypography.measureSingleLine(badge, font: word11Bold).width
                }
                let bw = textW + 8.0
                let right = max(plotRect.minX, min(plotRect.maxX - max(90.0, bw), ChartMath.cg(cx) + 6.0))
                // Where the label of a line would lie over it, it goes to the other side of the column, and then up to the label's edge.
                let y = ChartMath.cg(volBox.minY) - 17.0
                let nextToLabels = allTags.map { $0.frame.minX - bw - 3.0 }.sorted(by: >)
                let place = ([right, ChartMath.cg(cx) - 6.0 - bw] + nextToLabels)
                    .map { CGRect(x: $0, y: y, width: bw, height: 15.0) }
                    .first { $0.minX >= plotRect.minX && !intersectsAny($0.insetBy(dx: -1, dy: -1), in: allTags) }
                if let place {
                    badgeRect = place
                    allTags.append(ChartPlacedTag(id: "pinned-vol-badge", category: .pinnedVolumeTag, text: badge, frame: place))
                }
            }
            resolvedPin = ResolvedPinnedColumn(badgeText: pinned.volumeBadgeText, badgeRect: badgeRect)
        }

        // 6. Active Crosshair / Linked Crosshair / Lock `"now"` line
        let effectiveCrosshairState = hoverCrosshairOverride ?? model.crosshair
        var resolvedCrosshair: ResolvedCrosshairOverlay?
        var crosshairPricePillInput: (y: Double, label: String)?
        var crosshairTimePill: ResolvedAxisPill?

        let verticalSpanBottom: CGFloat
        if let sub = layout.subPane, layout.style != .alert {
            verticalSpanBottom = sub.plotRect.maxY
        } else if let vol = frame.volumeBox {
            verticalSpanBottom = ChartMath.cg(vol.maxY)
        } else {
            verticalSpanBottom = plotRect.maxY
        }

        if let crossState = effectiveCrosshairState, frame.visibleCount > 0 {
            switch crossState {
            case .pointer(let px, let py, let explicitTime):
                let c = ChartGeometry.crosshair(in: frame, px: px, py: py)
                if c.isInsidePlot || c.isInsideVolume {
                    resolvedCrosshair = ResolvedCrosshairOverlay(
                        kind: .full(
                            x: ChartMath.cg(c.x),
                            y: c.isInsidePlot ? ChartMath.cg(c.y) : nil,
                            topY: plotRect.minY,
                            bottomY: verticalSpanBottom,
                            minX: plotRect.minX,
                            maxX: plotRect.maxX
                        )
                    )
                    if c.isInsidePlot && !layout.isCompactSparkTile {
                        crosshairPricePillInput = (y: c.y, label: c.priceLabel)
                    }
                    if !layout.isCompactSparkTile, layout.timeAxisRect.height >= 16.0,
                       let start = ChartGeometry.candleStart(
                           bars: model.bars, at: c.slot, interval: model.interval,
                           extendedHours: model.extendedHours ?? (model.showsSessionBands ? nil : false), schedule: model.schedule
                       ) {
                        let tText = explicitTime ?? defaultCrosshairTimeLabel(start: start, slot: c.slot, model: model)
                        crosshairTimePill = makeTimeAxisCrosshairPill(text: tText, centerX: ChartMath.cg(c.x), timeAxisRect: layout.timeAxisRect)
                    }
                }

            case .barAndPrice(let bIdx, let price, let explicitTime):
                if bIdx >= frame.fromIndex && bIdx <= frame.toIndex {
                    let cx = frame.x(forBarAt: bIdx)
                    let cy = min(max(frame.y(forPrice: price), frame.plot.minY), frame.plot.maxY)
                    resolvedCrosshair = ResolvedCrosshairOverlay(
                        kind: .full(
                            x: ChartMath.cg(cx),
                            y: ChartMath.cg(cy),
                            topY: plotRect.minY,
                            bottomY: verticalSpanBottom,
                            minX: plotRect.minX,
                            maxX: plotRect.maxX
                        )
                    )
                    if !layout.isCompactSparkTile {
                        crosshairPricePillInput = (y: cy, label: KeelFormat.price(price, upTo: model.decimals))
                        if layout.timeAxisRect.height >= 16.0, model.bars.indices.contains(bIdx) {
                            let tText = explicitTime ?? defaultCrosshairTimeLabel(
                                start: EasternWallTime(date: model.bars[bIdx].timestamp), slot: bIdx, model: model
                            )
                            crosshairTimePill = makeTimeAxisCrosshairPill(text: tText, centerX: ChartMath.cg(cx), timeAxisRect: layout.timeAxisRect)
                        }
                    }
                }

            case .linkedBar(let bIdx):
                if bIdx >= frame.fromIndex && bIdx <= frame.toIndex {
                    resolvedCrosshair = ResolvedCrosshairOverlay(
                        kind: .linked(
                            x: ChartMath.cg(frame.x(forBarAt: bIdx)),
                            topY: plotRect.minY,
                            bottomY: verticalSpanBottom
                        )
                    )
                }

            case .lockNow(let bIdx, let timeText, let periodText):
                let clampedIdx = min(max(frame.fromIndex, bIdx), frame.toIndex)
                let cx = ChartMath.cg(frame.x(forBarAt: clampedIdx))
                resolvedCrosshair = ResolvedCrosshairOverlay(
                    kind: .lockNow(x: cx, topY: plotRect.minY, bottomY: plotRect.maxY)
                )
                let tFont = figure18Bold
                let pFont = word11Bold
                let pillW = max(84.0, KeelTypography.measureSingleLine(timeText, font: tFont).width + KeelTypography.measureSingleLine(periodText, font: pFont).width + 24.0)
                let pillH = min(32.0, max(24.0, layout.timeAxisRect.height - 2.0))
                let pillX = ChartMath.clamp(cx - pillW * 0.5, 4.0, max(4.0, layout.timeAxisRect.maxX - pillW - 4.0))
                let pillRect = CGRect(
                    x: pillX,
                    y: layout.timeAxisRect.minY + 2.0,
                    width: pillW,
                    height: pillH
                )
                crosshairTimePill = ResolvedAxisPill(
                    id: "lock-now-clock",
                    primaryText: timeText,
                    secondaryText: periodText,
                    showsBellIcon: false,
                    rect: pillRect,
                    style: .lockClock(timeText: timeText, periodText: periodText),
                    lineId: nil,
                    isDraggable: false
                )
            }
        }

        // 7. Right Y-axis pills (`lastPrice` + countdown, `.priceAxis` alert pills), the pointer's price over them & de-collided Y tick labels
        var rawAxisPillSpecs: [(id: String, wantTop: Double, height: CGFloat, primary: String, secondary: String?, bell: Bool, style: ResolvedAxisPill.Style, lineId: String?, draggable: Bool)] = []

        var resolvedLastPriceY: CGFloat?
        let effectiveLastPrice = model.lastPrice ?? (model.bars.last?.close)
        if !layout.isCompactSparkTile,
           !model.isPastSeries,
           !model.lacksPrice,
           frame.visibleCount > 0,
           let lastPx = effectiveLastPrice,
           lastPx.isFinite {
            let ly = frame.y(forPrice: lastPx)
            let off: LevelOffRange? = ly < frame.plot.minY - 0.05 ? .above : (ly > frame.plot.maxY + 0.05 ? .below : nil)
            if off == nil {
                resolvedLastPriceY = ChartMath.cg(ly)
            }
            if layout.priceAxisRect.width >= 28.0 {
                let showCountdown = (layout.style == .full || layout.style == .tile) && (model.countdownText?.isEmpty == false)
                let pillH: CGFloat = layout.style == .lock ? 22.0 : (showCountdown ? 32.0 : 20.0)
                let isUp = model.lastPriceIsUp ?? frame.lastMark.isUp
                let pillStyle: ResolvedAxisPill.Style
                if layout.style == .lock {
                    pillStyle = .lastNeutral
                } else if model.isFrozen {
                    pillStyle = .lastFrozen
                } else if model.lastPriceHasNoDirection {
                    pillStyle = .lastFlat
                } else {
                    pillStyle = isUp ? .lastUp : .lastDown
                }
                let prefix = off == .above ? "\u{2191} " : (off == .below ? "\u{2193} " : "")
                let wantTop: Double
                switch off {
                case .above: wantTop = frame.plot.minY
                case .below: wantTop = frame.plot.maxY - Double(pillH)
                case nil: wantTop = ly - (layout.style == .lock ? 11.0 : 10.0)
                }
                rawAxisPillSpecs.append((
                    id: "axis-last-price",
                    // The price itself stands on the line, the countdown below it; off-scale it sits at the upper or lower edge (`PRF-candles-4`).
                    wantTop: wantTop,
                    height: pillH,
                    primary: prefix + KeelFormat.price(lastPx, upTo: model.decimals),
                    secondary: showCountdown ? model.countdownText : nil,
                    bell: false,
                    style: pillStyle,
                    lineId: nil,
                    draggable: false
                ))
            }
        }

        if layout.priceAxisRect.width >= 28.0 {
            for line in priceAxisLines {
                let ly = min(max(frame.y(forPrice: line.price), frame.plot.minY), frame.plot.maxY)
                let pText = line.priceText ?? KeelFormat.price(line.price, upTo: model.decimals)
                rawAxisPillSpecs.append((
                    id: "axis-line-\(line.id)",
                    wantTop: ly - 10.0,
                    height: 20.0,
                    primary: pText,
                    secondary: nil,
                    bell: line.showsBellIcon || line.tone == .alert,
                    style: .alertWarning,
                    lineId: line.id,
                    draggable: line.isDraggable
                ))
            }
        }

        var priceAxisPills = layoutVerticalAxisPills(
            specs: rawAxisPillSpecs,
            axisRect: layout.priceAxisRect,
            isFittedToText: layout.style == .alert
        )
        var resolvedLastTagRect: CGRect?
        for pill in priceAxisPills {
            if pill.id == "axis-last-price" {
                resolvedLastTagRect = pill.rect
            }
            allTags.append(
                ChartPlacedTag(
                    id: pill.id,
                    category: .priceAxisTag,
                    text: pill.secondaryText.map { "\(pill.primaryText) \($0)" } ?? pill.primaryText,
                    frame: pill.rect,
                    lineId: pill.lineId,
                    isDraggable: pill.isDraggable
                )
            )
        }

        var pointerPriceRect = crosshairPricePillInput.map {
            CGRect(x: layout.priceAxisRect.minX + 2.0, y: ChartMath.cg($0.y) - 10.0, width: max(0, layout.priceAxisRect.width - 4.0), height: 20.0)
        }
        var priceAxisTicks: [ResolvedAxisTick] = []
        if !layout.isCompactSparkTile && layout.priceAxisRect.width >= 24.0 {
            let yFont = figure11
            for (idx, tick) in frame.yTicks.enumerated() where tick.y.isFinite {
                // No word of the axis beside the last price and its countdown.
                if let last = resolvedLastPriceY, ChartMath.cg(tick.y) >= last - 19.0, ChartMath.cg(tick.y) <= last + 31.0 { continue }
                // Nor half of one behind the pointer's price.
                if let pointerPriceRect, abs(ChartMath.cg(tick.y) + 1.0 - pointerPriceRect.midY) < 18.0 { continue }
                let tw = min(layout.priceAxisRect.width - 6.0, KeelTypography.measureSingleLine(tick.label, font: yFont).width + 4.0)
                let rect = CGRect(
                    x: layout.priceAxisRect.minX + 6.0,
                    y: ChartMath.cg(tick.y) - 7.5,
                    width: max(0, tw),
                    height: 15.0
                )
                guard rect.minY >= 0, rect.maxY <= layout.priceAxisRect.maxY else { continue }
                if !intersectsAny(rect.insetBy(dx: -1, dy: -2), in: allTags) {
                    let id = "ytick-\(idx)"
                    priceAxisTicks.append(ResolvedAxisTick(id: id, text: tick.label, rect: rect, isMajor: false, alignment: .left))
                    allTags.append(ChartPlacedTag(id: id, category: .priceAxisTick, text: tick.label, frame: rect))
                }
            }
        }

        // The pointer's price stands exactly at the pointer, over everything else on the axis.
        // Where it would lie over the last price it stands beside it, on the plot, so that both can be read (`A119`).
        if let last = resolvedLastTagRect, let own = pointerPriceRect, own.intersects(last), layout.priceAxisRect.width >= 28.0 {
            pointerPriceRect = own.offsetBy(dx: -own.width - 4.0, dy: 0)
        }
        if let cp = crosshairPricePillInput, let pointerPriceRect, layout.priceAxisRect.width >= 28.0 {
            let pill = ResolvedAxisPill(
                id: "axis-crosshair-price",
                primaryText: cp.label,
                secondaryText: nil,
                showsBellIcon: false,
                rect: pointerPriceRect,
                style: .highContrastPointer,
                lineId: nil,
                isDraggable: false
            )
            priceAxisPills.append(pill)
            allTags.append(ChartPlacedTag(id: pill.id, category: .priceAxisTag, text: pill.primaryText, frame: pill.rect))
        }

        // 8. Bottom X-axis pills & de-collided X tick labels
        var timeAxisPills: [ResolvedAxisPill] = []
        if let cPill = crosshairTimePill {
            timeAxisPills.append(cPill)
            allTags.append(
                ChartPlacedTag(
                    id: cPill.id,
                    category: .timeAxisTag,
                    text: cPill.secondaryText.map { "\(cPill.primaryText) \($0)" } ?? cPill.primaryText,
                    frame: cPill.rect
                )
            )
        }

        var timeAxisTicks: [ResolvedAxisTick] = []
        if !layout.isCompactSparkTile && layout.timeAxisRect.height >= 14.0 {
            let combinedXTicks = frame.xTicks + layout.projectedLockTicks
            let dates = ChartDateWords(localeIdentifier: model.dateLocaleIdentifier)
            if !showsWeekendBlock(frame: frame) {
                for (idx, tick) in combinedXTicks.enumerated() where tick.x.isFinite && !tick.label.isEmpty {
                    let text = dates.shown(tick.label)
                    let xFont = tick.isMajor ? word11Bold : word11
                    let tw = KeelTypography.measureSingleLine(text, font: xFont).width + 6.0
                    let left = ChartMath.clamp(
                        ChartMath.cg(tick.x) - tw * 0.5,
                        layout.timeAxisRect.minX + 2.0,
                        max(layout.timeAxisRect.minX + 2.0, layout.timeAxisRect.maxX - tw - 2.0)
                    )
                    let topOffset: CGFloat = layout.style == .lock ? 9.0 : 3.0
                    let rect = CGRect(
                        x: left,
                        y: layout.timeAxisRect.minY + topOffset,
                        width: tw,
                        height: 14.0
                    )
                    if !intersectsAny(rect.insetBy(dx: -4, dy: -1), in: allTags) {
                        let id = "xtick-\(idx)"
                        timeAxisTicks.append(ResolvedAxisTick(id: id, text: text, rect: rect, isMajor: tick.isMajor, alignment: .center))
                        allTags.append(ChartPlacedTag(id: id, category: .timeAxisTick, text: text, frame: rect))
                    }
                }
            } else {
                let maxLabelW = max(0.0, layout.timeAxisRect.width - 4.0)
                let topOffset: CGFloat = layout.style == .lock ? 9.0 : 3.0
                var placedTicks: [(tick: ResolvedAxisTick, tag: ChartPlacedTag)] = []
                // Place from newest back so the newest block keeps its label and wide weekend ranges fall back to short form cleanly (`A196`).
                for (idx, tick) in combinedXTicks.enumerated().reversed() where tick.x.isFinite && !tick.label.isEmpty {
                    let xFont = tick.isMajor ? word11Bold : word11
                    let full = dates.shown(tick.label)
                    let candidates: [String]
                    if let short = dates.shortShown(tick.label), short != full {
                        candidates = [full, short]
                    } else {
                        candidates = [full]
                    }
                    for text in candidates {
                        let tw = KeelTypography.measureSingleLine(text, font: xFont).width + 6.0
                        guard tw <= maxLabelW else { continue }
                        let left = ChartMath.clamp(
                            ChartMath.cg(tick.x) - tw * 0.5,
                            layout.timeAxisRect.minX + 2.0,
                            max(layout.timeAxisRect.minX + 2.0, layout.timeAxisRect.maxX - tw - 2.0)
                        )
                        let rect = CGRect(
                            x: left,
                            y: layout.timeAxisRect.minY + topOffset,
                            width: tw,
                            height: 14.0
                        )
                        let padded = rect.insetBy(dx: -4, dy: -1)
                        let hitsExisting = intersectsAny(padded, in: allTags)
                            || placedTicks.contains { $0.tag.frame.intersects(padded) }
                        if !hitsExisting {
                            let id = "xtick-\(idx)"
                            placedTicks.append((
                                ResolvedAxisTick(id: id, text: text, rect: rect, isMajor: tick.isMajor, alignment: .center),
                                ChartPlacedTag(id: id, category: .timeAxisTick, text: text, frame: rect)
                            ))
                            break
                        }
                    }
                }
                for item in placedTicks.reversed() {
                    timeAxisTicks.append(item.tick)
                    allTags.append(item.tag)
                }
            }
        }

        // 9. Measure ruler / Pattern overlay & result card
        let resolvedTool: ResolvedToolDrawing?
        if !layout.isCompactSparkTile, layout.style != .lock, let overlay = model.toolOverlay, !model.bars.isEmpty {
            resolvedTool = buildToolDrawing(model: model, overlay: overlay, frame: frame, plotRect: plotRect, canvas: layout.viewSize)
        } else {
            resolvedTool = nil
        }

        // 10. Empty state action button hit rect
        let emptyActionRect: CGRect?
        if model.bars.isEmpty, let empty = model.emptyState, let actionTitle = empty.actionTitle, !actionTitle.isEmpty {
            let bw = KeelTypography.measureSingleLine(actionTitle, font: actionFont).width + 2 * ChartButtonLook.padding
            // The sentence, 10 pt, the button: in the middle of the whole chart, axes included.
            emptyActionRect = CGRect(
                x: ((layout.viewSize.width - bw) * 0.5).rounded(),
                y: ((layout.viewSize.height - (26.0 + ChartButtonLook.height)) * 0.5).rounded() + 26.0,
                width: bw,
                height: ChartButtonLook.height
            )
        } else {
            emptyActionRect = nil
        }

        return ChartOverlayPlan(
            placedTags: allTags,
            toolResultCardRect: resolvedTool?.cardRect,
            toolClearButtonRect: resolvedTool?.clearButtonRect,
            emptyStateActionRect: emptyActionRect,
            lastPriceLineY: resolvedLastPriceY,
            lastPriceTagRect: resolvedLastTagRect,
            plotLineEntries: resolvedPlotLines,
            stageRailLayout: nil,
            stageSessionSeamXs: [],
            stageVerticalLines: [],
            stageEventMarkers: [],
            priceAxisPills: priceAxisPills,
            priceAxisTicks: priceAxisTicks,
            timeAxisPills: timeAxisPills,
            timeAxisTicks: timeAxisTicks,
            sessionHeaders: sessionHeaders,
            extremeCallouts: extremeCallouts,
            pinnedColumn: resolvedPin,
            crosshairGeometry: resolvedCrosshair,
            toolDrawing: resolvedTool,
            cornerNote: computedCornerNote,
            lineObstructionRects: lineObstructionRects
        )
    }

    /// The column of the pinned bar in the volume strip.
    static func pinnedColumn(model: ChartCanvasModel, layout: ChartResolvedLayout) -> CGRect? {
        let frame = layout.frame
        guard !layout.isCompactSparkTile, layout.style != .lock, let pinned = model.pinnedBar, let strip = frame.volumeBox,
              pinned.barIndex >= frame.fromIndex, pinned.barIndex <= frame.toIndex else { return nil }
        let width = max(4.0, frame.step)
        return ChartMath.safeRect(x: frame.x(forBarAt: pinned.barIndex) - width * 0.5, y: strip.minY, width: width, height: strip.height)
    }

    // MARK: - Stage Overlay Planner (`PANEL.md` §2 region 4a & §W.4)

    private static func planStageOverlays(
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        hoverCrosshairOverride: ChartCrosshairState?
    ) -> ChartOverlayPlan {
        let frame = layout.frame
        let stageGeom = layout.stageGeometry ?? .standard
        let plotRect = ChartMath.safeRect(
            x: stageGeom.plot.x,
            y: stageGeom.plot.y,
            width: stageGeom.plot.width,
            height: stageGeom.plot.height
        )

        var allTags: [ChartPlacedTag] = []

        // 1. Right-hand 24 pt Bézier leader rail (`LevelSpreader.layoutPeekRail`)
        var railInputs: [PeekRailLevel] = []
        let effectiveLast = model.lastPrice ?? model.bars.last?.close
        let hasExplicitLast = model.lines.contains(where: { $0.tone == .lastPrice })
        if !hasExplicitLast, !model.lacksPrice, model.seriesMode != .custom, let lastPx = effectiveLast, lastPx.isFinite {
            railInputs.append(
                PeekRailLevel(
                    id: "stage-auto-last",
                    price: lastPx,
                    priceText: KeelFormat.price(lastPx, upTo: model.decimals),
                    tone: .last,
                    label: model.lastRailBadgeText ?? "",
                    line2: model.countdownText ?? ""
                )
            )
        }
        for line in model.lines where line.price.isFinite && line.tagPlacement != .none {
            railInputs.append(
                PeekRailLevel(
                    id: line.id,
                    price: line.price,
                    priceText: line.priceText ?? KeelFormat.price(line.price, upTo: model.decimals),
                    tone: mapPeekRailTone(line.tone),
                    label: line.label,
                    line2: line.detailLine ?? "",
                    line3: line.consequenceLine,
                    line3Tone: line.consequenceTone,
                    iconName: line.showsBellIcon ? KeelIcon.bell.rawValue : nil,
                    isLegendFromEnd: line.isLegendFromSeriesEnd
                )
            )
        }

        let railLayout = LevelSpreader.layoutPeekRail(entries: railInputs, in: frame, geometry: stageGeom)
        for entry in railLayout.entries {
            let rect = CGRect(
                x: ChartMath.cg(stageGeom.railTextMinX),
                y: ChartMath.cg(entry.top),
                width: ChartMath.cg(stageGeom.railWidth),
                height: ChartMath.cg(entry.height)
            )
            allTags.append(
                ChartPlacedTag(
                    id: "rail-\(entry.id)",
                    category: .railEntry,
                    text: "\(entry.level.label) \(entry.level.priceText)",
                    frame: rect,
                    lineId: entry.id
                )
            )
        }

        // 2. Top vertical reference line tags (`PANEL.md` §W.4 `vlines`)
        var stageVLines: [ResolvedStageVerticalLine] = []
        if !model.verticalLines.isEmpty {
            let rawTopTags: [HorizontalAxisTag] = model.verticalLines.compactMap { v in
                guard let label = v.label, !label.isEmpty else { return nil }
                return HorizontalAxisTag(id: v.id, label: label, anchorX: v.plotX)
            }
            let spreadTop = LevelSpreader.spreadHorizontalTags(
                rawTopTags,
                minGap: 6.0,
                minX: stageGeom.plot.minX,
                maxX: stageGeom.plot.maxX
            )
            var topById: [String: PlacedHorizontalAxisTag] = [:]
            for t in spreadTop { topById[t.id] = t }

            for v in model.verticalLines where v.plotX.isFinite {
                let vx = ChartMath.clamp(ChartMath.cg(v.plotX), plotRect.minX, plotRect.maxX)
                if let placed = topById[v.id] {
                    let tagRect = CGRect(
                        x: ChartMath.cg(placed.leftX),
                        y: 7.0,
                        width: ChartMath.cg(placed.width),
                        height: 16.0
                    )
                    let elbowEnd: CGFloat?
                    if abs(ChartMath.cg(placed.centerX) - vx) > ChartMath.cg(placed.width) * 0.5 - 6.0 {
                        let dir: CGFloat = vx > ChartMath.cg(placed.centerX) ? 1.0 : -1.0
                        elbowEnd = ChartMath.cg(placed.centerX) + dir * (ChartMath.cg(placed.width) * 0.5 - 3.0)
                    } else {
                        elbowEnd = nil
                    }
                    stageVLines.append(
                        ResolvedStageVerticalLine(
                            spec: v,
                            lineX: vx,
                            plotTopY: plotRect.minY,
                            plotBottomY: plotRect.maxY,
                            tagRect: tagRect,
                            elbowEndX: elbowEnd
                        )
                    )
                    allTags.append(ChartPlacedTag(id: "vline-\(v.id)", category: .topReferenceTag, text: placed.label, frame: tagRect))
                } else {
                    stageVLines.append(
                        ResolvedStageVerticalLine(
                            spec: v,
                            lineX: vx,
                            plotTopY: plotRect.minY,
                            plotBottomY: plotRect.maxY,
                            tagRect: nil,
                            elbowEndX: nil
                        )
                    )
                }
            }
        }

        // 3. Top session band headers (`y = 7`) across ALL contiguous sessions (incl. `Regular`) + dotted session seams (`panel.js` lines 155–166)
        var sessionHeaders: [ResolvedTextCallout] = []
        var sessionSeamXs: [CGFloat] = []
        if model.showsSessionBands, model.seriesMode != .custom, frame.visibleCount > 0 {
            let sFont = word11
            let halfStep = frame.step * 0.5
            // A chart of days has no sessions: one stretch without a seam, as in regular hours.
            let runs = model.interval.isIntraday
                ? ChartGeometry.sessionRuns(
                    of: model.bars, from: frame.fromIndex, to: frame.toIndex, interval: model.interval,
                    extendedHours: model.extendedHours ?? (model.showsSessionBands ? nil : false), schedule: model.schedule
                )
                : [ChartSessionRun(session: .regular, start: Double(frame.fromIndex), end: Double(frame.toIndex + 1))]
            /// `place` counted in candles from the first one, inside candle `index`.
            func edge(_ place: Double, in index: Int) -> Double {
                let middle = frame.x(forBarAt: index), share = place - Double(index)
                return share == 0 ? middle - halfStep : share == 1 ? middle + halfStep : middle + (share - 0.5) * frame.step
            }
            for (rIdx, run) in runs.enumerated() {
                let x0 = max(stageGeom.plot.minX, min(stageGeom.plot.maxX, edge(run.start, in: Int(run.start))))
                let x1 = max(stageGeom.plot.minX, min(stageGeom.plot.maxX, edge(run.end, in: Int(run.end.rounded(.up)) - 1)))
                let runW = x1 - x0
                if rIdx > 0 {
                    sessionSeamXs.append(ChartMath.cg(x0))
                }
                if runW >= 44.0, let name = model.sessionLabels[run.session], !name.isEmpty {
                    let w = KeelTypography.measureSingleLine(name, font: sFont).width + 4.0
                    if w + 10.0 <= CGFloat(runW) {
                        let rect = CGRect(x: ChartMath.cg(x0) + 6.0, y: 7.0, width: w, height: 14.0)
                        if !intersectsAny(rect.insetBy(dx: -3, dy: -1), in: allTags) {
                            let id = "stage-session-\(rIdx)"
                            sessionHeaders.append(ResolvedTextCallout(id: id, text: name, rect: rect))
                            allTags.append(ChartPlacedTag(id: id, category: .sessionHeader, text: name, frame: rect))
                        }
                    }
                }
            }
        }

        // 4. Event markers & spread X-axis tags (`PANEL.md` §W.4 `markers`)
        var rawEventMarkers: [(mark: ChartMark, x: Double, y: Double, tone: PeekRailTone, label: String?)] = []
        for mark in model.marks {
            guard case .event(let tone, let axisLabel) = mark.kind else { continue }
            let mx: Double
            if let cx = mark.customPlotX, cx.isFinite {
                mx = cx
            } else if mark.barIndex >= frame.fromIndex && mark.barIndex <= frame.toIndex {
                mx = frame.x(forBarAt: mark.barIndex)
            } else {
                continue
            }
            let rawPx = mark.price ?? (model.bars.indices.contains(mark.barIndex) ? model.bars[mark.barIndex].close : frame.minPrice)
            let my: Double
            if let payoff = layout.customPayoff {
                my = payoff.y(forValue: rawPx)
            } else {
                my = frame.y(forPrice: rawPx)
            }
            rawEventMarkers.append((mark, mx, min(max(my, stageGeom.plot.minY), stageGeom.plot.maxY), tone, axisLabel))
        }

        let markerTagInputs: [HorizontalAxisTag] = rawEventMarkers.compactMap { item in
            guard let label = item.label, !label.isEmpty else { return nil }
            return HorizontalAxisTag(
                id: item.mark.id,
                label: label,
                anchorX: item.x,
                width: HorizontalAxisTag.estimatedWidth(for: label, horizontalPadding: 14.0)
            )
        }
        let spreadMarkerTags = LevelSpreader.spreadHorizontalTags(
            markerTagInputs,
            minGap: 4.0,
            minX: stageGeom.plot.minX + 4.0,
            maxX: stageGeom.plot.maxX - 4.0
        )
        var markerTagById: [String: PlacedHorizontalAxisTag] = [:]
        for t in spreadMarkerTags { markerTagById[t.id] = t }

        var stageMarkers: [ResolvedEventMarker] = []
        for item in rawEventMarkers {
            if let placed = markerTagById[item.mark.id] {
                let tagRect = CGRect(
                    x: ChartMath.cg(placed.leftX),
                    y: plotRect.maxY + 4.0,
                    width: ChartMath.cg(placed.width),
                    height: 18.0
                )
                stageMarkers.append(
                    ResolvedEventMarker(
                        id: item.mark.id,
                        dotX: ChartMath.cg(item.x),
                        dotY: ChartMath.cg(item.y),
                        tone: item.tone,
                        tagRect: tagRect,
                        tagText: placed.label,
                        needsBentStem: placed.needsBentStem
                    )
                )
                allTags.append(ChartPlacedTag(id: "marker-tag-\(item.mark.id)", category: .timeAxisTag, text: placed.label, frame: tagRect))
            } else {
                stageMarkers.append(
                    ResolvedEventMarker(
                        id: item.mark.id,
                        dotX: ChartMath.cg(item.x),
                        dotY: ChartMath.cg(item.y),
                        tone: item.tone,
                        tagRect: nil,
                        tagText: nil,
                        needsBentStem: false
                    )
                )
            }
        }

        // 5. X-axis time labels (`y = 210`), omitting any label that touches a marker tag
        var timeAxisTicks: [ResolvedAxisTick] = []
        let xFont = word11
        let sourceXTicks: [(x: Double, label: String)]
        if let customSpec = model.customPayoff, !customSpec.xLabels.isEmpty {
            sourceXTicks = customSpec.xLabels
        } else if let payoff = layout.customPayoff {
            sourceXTicks = payoff.xTicks.map { ($0.x, $0.label) }
        } else {
            let dates = ChartDateWords(localeIdentifier: model.dateLocaleIdentifier)
            sourceXTicks = frame.xTicks.map { ($0.x, dates.shown($0.label)) }
        }

        let hasWeekendStage = showsWeekendBlock(frame: frame)
            || (model.customPayoff != nil && sourceXTicks.contains {
                ChartDayBlock.parseWeekendRange($0.label) != nil
                    || ($0.label.contains("\u{2013}") && $0.label.contains { !$0.isASCII })
            })
        if !hasWeekendStage {
            for (idx, tick) in sourceXTicks.enumerated() where tick.x.isFinite && !tick.label.isEmpty {
                let tw = KeelTypography.measureSingleLine(tick.label, font: xFont).width + 4.0
                let cx = ChartMath.clamp(ChartMath.cg(tick.x), plotRect.minX + 18.0, plotRect.maxX - 18.0)
                let rect = CGRect(x: cx - tw * 0.5, y: plotRect.maxY + 6.0, width: tw, height: 14.0)
                if !intersectsAny(rect.insetBy(dx: -4, dy: -1), in: allTags) {
                    let id = "stage-xtick-\(idx)"
                    timeAxisTicks.append(ResolvedAxisTick(id: id, text: tick.label, rect: rect, isMajor: false, alignment: .center))
                    allTags.append(ChartPlacedTag(id: id, category: .timeAxisTick, text: tick.label, frame: rect))
                }
            }
        } else {
            var placedStageTicks: [(tick: ResolvedAxisTick, tag: ChartPlacedTag)] = []
            let datesForStage = ChartDateWords(localeIdentifier: model.dateLocaleIdentifier)
            for (idx, tick) in sourceXTicks.enumerated().reversed() where tick.x.isFinite && !tick.label.isEmpty {
                let candidates: [String]
                if let short = datesForStage.shortShown(tick.label), short != tick.label {
                    candidates = [tick.label, short]
                } else {
                    candidates = [tick.label]
                }
                for text in candidates {
                    let tw = KeelTypography.measureSingleLine(text, font: xFont).width + 4.0
                    let half = max(18.0, tw * 0.5)
                    let cx = ChartMath.clamp(ChartMath.cg(tick.x), plotRect.minX + half, max(plotRect.minX + half, plotRect.maxX - half))
                    let rect = CGRect(x: cx - tw * 0.5, y: plotRect.maxY + 6.0, width: tw, height: 14.0)
                    let padded = rect.insetBy(dx: -4, dy: -1)
                    let hitsExisting = intersectsAny(padded, in: allTags)
                        || placedStageTicks.contains { $0.tag.frame.intersects(padded) }
                    if !hitsExisting {
                        let id = "stage-xtick-\(idx)"
                        placedStageTicks.append((
                            ResolvedAxisTick(id: id, text: text, rect: rect, isMajor: false, alignment: .center),
                            ChartPlacedTag(id: id, category: .timeAxisTick, text: text, frame: rect)
                        ))
                        break
                    }
                }
            }
            for item in placedStageTicks.reversed() {
                timeAxisTicks.append(item.tick)
                allTags.append(item.tag)
            }
        }

        // Optional hover crosshair inside `.stage` plot
        var resolvedCrosshair: ResolvedCrosshairOverlay?
        if let cross = hoverCrosshairOverride ?? model.crosshair {
            switch cross {
            case .pointer(let px, let py, _):
                let c = ChartGeometry.crosshair(in: frame, px: px, py: py)
                if c.isInsidePlot {
                    resolvedCrosshair = ResolvedCrosshairOverlay(
                        kind: .full(
                            x: ChartMath.cg(c.x),
                            y: ChartMath.cg(c.y),
                            topY: plotRect.minY,
                            bottomY: plotRect.maxY,
                            minX: plotRect.minX,
                            maxX: plotRect.maxX
                        )
                    )
                }
            case .linkedBar(let bIdx):
                if bIdx >= frame.fromIndex && bIdx <= frame.toIndex {
                    resolvedCrosshair = ResolvedCrosshairOverlay(
                        kind: .linked(
                            x: ChartMath.cg(frame.x(forBarAt: bIdx)),
                            topY: plotRect.minY,
                            bottomY: plotRect.maxY
                        )
                    )
                }
            default:
                break
            }
        }

        let lastEntry = railLayout.entries.first(where: { $0.level.tone == .last })
        let lastTagRect = lastEntry.map {
            CGRect(
                x: ChartMath.cg(stageGeom.railTextMinX),
                y: ChartMath.cg($0.top),
                width: ChartMath.cg(stageGeom.railWidth),
                height: ChartMath.cg($0.height)
            )
        }

        return ChartOverlayPlan(
            placedTags: allTags,
            toolResultCardRect: nil,
            toolClearButtonRect: nil,
            emptyStateActionRect: nil,
            lastPriceLineY: lastEntry.map { ChartMath.cg($0.lineY) },
            lastPriceTagRect: lastTagRect,
            plotLineEntries: [],
            stageRailLayout: railLayout,
            stageSessionSeamXs: sessionSeamXs,
            stageVerticalLines: stageVLines,
            stageEventMarkers: stageMarkers,
            priceAxisPills: [],
            priceAxisTicks: [],
            timeAxisPills: [],
            timeAxisTicks: timeAxisTicks,
            sessionHeaders: sessionHeaders,
            extremeCallouts: [],
            pinnedColumn: nil,
            crosshairGeometry: resolvedCrosshair,
            toolDrawing: nil,
            cornerNote: nil,
            lineObstructionRects: []
        )
    }

    // MARK: - Core Graphics Overlay Rendering

    static func draw(
        in ctx: CGContext,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        plan: ChartOverlayPlan,
        theme: KeelTheme,
        hotSpot: ChartHotSpot? = nil,
        pressed: ChartHotSpot? = nil,
        skipLiveTickOverlays: Bool = false,
        skipPriceAxis: Bool = false
    ) {
        if layout.style == .stage {
            drawStageOverlays(in: ctx, model: model, layout: layout, plan: plan, theme: theme)
            return
        }

        let frame = layout.frame
        let plotRect = ChartMath.safeRect(
            x: frame.plot.x,
            y: frame.plot.y,
            width: frame.plot.width,
            height: frame.plot.height
        )

        // 2. Horizontal price lines (`Avg`, `Order`, `Alert`, `Draft`)
        for item in plan.plotLineEntries where item.drawHorizontalLine {
            drawHorizontalPriceLine(
                in: ctx,
                tone: item.line.tone,
                style: layout.style,
                y: item.lineY,
                minX: plotRect.minX,
                maxX: plotRect.maxX,
                avoiding: plan.lineObstructionRects,
                theme: theme
            )
        }

        // 3. Last-price dotted horizontal hairline across plot (A08: the preview of an alert has only the tag)
        if !skipLiveTickOverlays, let ly = plan.lastPriceLineY, !layout.isCompactSparkTile, layout.style != .alert {
            ctx.saveGState()
            ctx.setStrokeColor(theme.muted.cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: [1, 3])
            let py = ChartMath.pixelAligned(Double(ly))
            strokeHorizontalLineSegments(in: ctx, y: py, minX: plotRect.minX, maxX: plotRect.maxX, avoiding: plan.lineObstructionRects)
            ctx.restoreGState()
        }

        // 4. Visible High & Low leader callouts (`185.83`, `177.50`)
        if !plan.extremeCallouts.isEmpty {
            let hlFont = figure11
            ctx.saveGState()
            ctx.setStrokeColor(theme.muted.cgColor)
            ctx.setLineWidth(1.0)
            for callout in plan.extremeCallouts {
                let py = ChartMath.pixelAligned(Double(callout.anchorY))
                ctx.move(to: CGPoint(x: callout.anchorX, y: py))
                ctx.addLine(to: CGPoint(
                    x: callout.leaderEndX,
                    y: callout.leaderEndY == callout.anchorY ? py : ChartMath.pixelAligned(Double(callout.leaderEndY))
                ))
            }
            ctx.strokePath()
            ctx.restoreGState()

            for callout in plan.extremeCallouts where !callout.text.isEmpty {
                KeelTypography.drawSingleLine(
                    callout.text,
                    in: callout.textRect,
                    font: hlFont,
                    color: theme.muted,
                    alignment: callout.alignment
                )
            }
        }

        // 5. Session band top labels (`Overnight`, `Pre-market`, ...)
        if !plan.sessionHeaders.isEmpty {
            let sesFont = word11
            for header in plan.sessionHeaders {
                KeelTypography.drawSingleLine(header.text, in: header.rect, font: sesFont, color: theme.muted)
            }
        }

        // 6. Alert preview dots & rings (`ChartMark`) on the candles
        if !model.marks.isEmpty, !layout.isCompactSparkTile, layout.style != .lock {
            drawMarks(in: ctx, marks: model.marks, bars: model.bars, layout: layout, theme: theme)
        }

        // 7. Measure ruler / range & Pattern trendlines
        if let tool = plan.toolDrawing {
            drawToolLines(in: ctx, tool: tool, plotRect: plotRect, theme: theme)
        }

        // 8. Crosshair / linked crosshair / Lock `"now"` vertical dashed line
        if let cross = plan.crosshairGeometry {
            drawCrosshairLines(in: ctx, crosshair: cross, theme: theme)
        }

        // The volume of the pinned bar, above its column
        if let badge = plan.pinnedColumn, let text = badge.badgeText, let rect = badge.badgeRect {
            KeelDrawing.fillRoundedRect(rect, radius: 4.0, color: theme.panel)
            let inner = rect.insetBy(dx: 4, dy: 0)
            if let pair = splitLabelAndFigure(text) {
                let wordW = KeelTypography.measureSingleLine(pair.word, font: word11Bold).width
                KeelTypography.drawSingleLine(pair.word, in: CGRect(x: inner.minX, y: inner.minY, width: wordW + 1, height: inner.height), font: word11Bold, color: theme.text)
                KeelTypography.drawSingleLine(pair.figure, in: CGRect(x: inner.minX + wordW, y: inner.minY, width: max(0, inner.width - wordW), height: inner.height), font: figure11Bold, color: theme.text)
            } else {
                KeelTypography.drawSingleLine(text, in: inner, font: word11Bold, color: theme.text)
            }
        }

        // 9. Plot-trailing line tags (`Alert 190.00`, `↓ Avg 176.20 · 600`, `↓ Sell stop 172.00 × 600`, draft pills)
        for item in plan.plotLineEntries {
            if let pillRect = item.pillRect {
                if item.drawHorizontalLine, let leader = leader(of: pillRect, to: item.lineY, isAtLeft: pillRect.midX < plotRect.midX) {
                    ctx.saveGState()
                    ctx.setStrokeColor(leaderColor(item.line.tone, theme: theme).cgColor)
                    ctx.setLineWidth(1.0)
                    ctx.move(to: leader.from)
                    ctx.addLine(to: leader.to)
                    ctx.strokePath()
                    ctx.restoreGState()
                }
                drawPlotLineTag(
                    in: ctx,
                    item: item,
                    pillRect: pillRect,
                    hotSpot: hotSpot,
                    pressed: pressed,
                    theme: theme
                )
            }
        }

        if skipLiveTickOverlays || skipPriceAxis {
            drawTimeAxis(in: ctx, plan: plan, theme: theme)
        } else {
            drawAxes(in: ctx, plan: plan, theme: theme)
        }

        // 12. Bottom-left corner note (e.g. option/auction note in `.order`)
        if let note = plan.cornerNote {
            // On a plate of the ground's colour: candles and the bars of the volume would run through the words (A111).
            ctx.saveGState()
            ctx.setFillColor(theme.background.withAlphaComponent(0.88).cgColor)
            ctx.addPath(CGPath(roundedRect: note.rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()
            KeelTypography.drawSingleLine(note.text, in: note.rect.insetBy(dx: 4, dy: 2), font: cornerNoteFont, color: theme.text)
        }

        // The result of measuring lies over the labels.
        if let tool = plan.toolDrawing {
            drawResultCard(in: ctx, tool: tool, theme: theme)
        }

        // 13. Empty state overlay when `bars.isEmpty`
        if model.bars.isEmpty, let empty = model.emptyState {
            drawEmptyState(in: ctx, spec: empty, actionRect: plan.emptyStateActionRect, layout: layout, theme: theme)
        }
    }

    static func cornerNoteRect(model: ChartCanvasModel, layout: ChartResolvedLayout) -> CGRect? {
        cornerNoteWord(model: model, layout: layout)?.rect
    }

    static func drawPlotOverlaysOverLastBar(
        in ctx: CGContext,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        plan: ChartOverlayPlan,
        theme: KeelTheme,
        hotSpot: ChartHotSpot? = nil,
        pressed: ChartHotSpot? = nil
    ) {
        draw(
            in: ctx,
            model: model,
            layout: layout,
            plan: plan,
            theme: theme,
            hotSpot: hotSpot,
            pressed: pressed,
            skipLiveTickOverlays: false,
            skipPriceAxis: true
        )
    }

    static func drawPriceAxis(in ctx: CGContext, plan: ChartOverlayPlan, theme: KeelTheme) {
        let shown = ctx.boundingBoxOfClipPath
        let yTickFont = figure11
        for tick in plan.priceAxisTicks where tick.rect.intersects(shown) {
            KeelTypography.drawSingleLine(tick.text, in: tick.rect, font: yTickFont, color: theme.muted, alignment: .left)
        }
        for pill in plan.priceAxisPills where pill.rect.intersects(shown) {
            drawAxisPill(in: ctx, pill: pill, theme: theme)
        }
    }

    static func drawTimeAxis(in ctx: CGContext, plan: ChartOverlayPlan, theme: KeelTheme) {
        let shown = ctx.boundingBoxOfClipPath
        for tick in plan.timeAxisTicks where tick.rect.intersects(shown) {
            let xFont = tick.isMajor ? word11Bold : word11
            let color = tick.isMajor ? theme.text : theme.muted
            KeelTypography.drawSingleLine(tick.text, in: tick.rect, font: xFont, color: color, alignment: tick.alignment)
        }
        for pill in plan.timeAxisPills where pill.rect.intersects(shown) {
            drawAxisPill(in: ctx, pill: pill, theme: theme)
        }
    }

    static func drawAxes(in ctx: CGContext, plan: ChartOverlayPlan, theme: KeelTheme) {
        drawPriceAxis(in: ctx, plan: plan, theme: theme)
        drawTimeAxis(in: ctx, plan: plan, theme: theme)
    }

    // MARK: - Stage Overlay Renderer (`PANEL.md` §2 region 4a & §W.4)

    private static func drawStageOverlays(
        in ctx: CGContext,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        plan: ChartOverlayPlan,
        theme: KeelTheme
    ) {
        let frame = layout.frame
        let stageGeom = layout.stageGeometry ?? .standard
        let plotRect = ChartMath.safeRect(
            x: stageGeom.plot.x,
            y: stageGeom.plot.y,
            width: stageGeom.plot.width,
            height: stageGeom.plot.height
        )

        // 1. Vertical reference lines (`strike`, `breakeven`, `today`) + top pill tags
        for v in plan.stageVerticalLines {
            let stroke = colorForPeekTone(v.spec.tone, theme: theme)
            ctx.saveGState()
            ctx.setStrokeColor(stroke.cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            let lx = ChartMath.pixelAligned(Double(v.lineX))
            ctx.move(to: CGPoint(x: lx, y: v.plotBottomY))
            if let elbowX = v.elbowEndX {
                ctx.addLine(to: CGPoint(x: lx, y: 15.0))
                ctx.addLine(to: CGPoint(x: elbowX, y: 15.0))
            } else {
                ctx.addLine(to: CGPoint(x: lx, y: v.plotTopY))
            }
            ctx.strokePath()
            ctx.restoreGState()

            if let tagRect = v.tagRect, let label = v.spec.label {
                KeelDrawing.fillRoundedRect(tagRect, radius: 8.0, color: theme.panel)
                KeelDrawing.strokeRoundedRect(tagRect, radius: 8.0, lineWidth: 1.0, color: theme.text.withAlphaComponent(0.17))
                KeelTypography.drawSingleLine(label, in: tagRect.insetBy(dx: 4, dy: 0), font: word11, color: theme.text, alignment: .center)
            }
        }

        // 2. Top session names, dotted session boundary seams, & narrow session ticks
        if !plan.stageSessionSeamXs.isEmpty {
            ctx.saveGState()
            ctx.setStrokeColor(theme.text.withAlphaComponent(0.17).cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: [2, 3])
            for sx in plan.stageSessionSeamXs {
                let px = ChartMath.pixelAligned(Double(sx))
                ctx.move(to: CGPoint(x: px, y: 0.0))
                ctx.addLine(to: CGPoint(x: px, y: plotRect.maxY))
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        for header in plan.sessionHeaders {
            KeelTypography.drawSingleLine(header.text, in: header.rect, font: word11, color: theme.muted)
        }
        if model.showsSessionBands, model.seriesMode != .custom {
            for band in frame.bands where band.width < 44.0 && band.width > 2.0 {
                let tickRect = CGRect(x: ChartMath.cg(band.x + band.width * 0.5) - 0.75, y: 7.0, width: 1.5, height: 8.0)
                KeelDrawing.fillRoundedRect(tickRect, radius: 0.75, color: theme.muted)
            }
        }

        // 3. Live `"now"` dot + soft halo at last bar
        let hasNow = (model.seriesMode != .custom) && (frame.visibleCount > 0) && !model.isPastSeries && !model.lacksPrice
        let nowX = ChartMath.cg(frame.lastMark.x)
        let nowY = ChartMath.cg(frame.lastMark.y)

        // 4. Horizontal level lines, 24 pt cubic Bézier leaders, knots, and de-collided rail entries
        if let rail = plan.stageRailLayout {
            let lineSpecsById = Dictionary(uniqueKeysWithValues: model.lines.map { ($0.id, $0) })

            for entry in rail.entries {
                let toneColor = colorForPeekTone(entry.level.tone, theme: theme)
                let lineSpec = lineSpecsById[entry.id]
                let lineY = ChartMath.cg(entry.lineY)
                let knotX = ChartMath.cg(entry.knotX)
                let knotY = ChartMath.cg(entry.knotY)
                let plotMaxX = plotRect.maxX

                // Horizontal line across plot (or active span + ghost, or legend short connector)
                ctx.saveGState()
                ctx.setStrokeColor(toneColor.cgColor)
                ctx.setLineWidth(1.2)
                if entry.level.tone == .last {
                    ctx.setLineDash(phase: 0, lengths: [1.5, 3.0])
                    let startX = model.isPastSeries ? plotRect.minX : (hasNow ? nowX : plotRect.minX)
                    if startX < plotMaxX - 1.0 {
                        ctx.move(to: CGPoint(x: startX, y: lineY))
                        ctx.addLine(to: CGPoint(x: plotMaxX, y: lineY))
                        ctx.strokePath()
                    }
                } else if entry.level.isLegendFromEnd {
                    let fx = hasNow ? nowX : plotMaxX - 16.0
                    if fx < plotMaxX - 1.0 {
                        ctx.move(to: CGPoint(x: fx, y: lineY))
                        ctx.addLine(to: CGPoint(x: plotMaxX, y: lineY))
                        ctx.strokePath()
                    }
                } else if let span = lineSpec?.activeBarSpan, frame.visibleCount > 0 {
                    let a = max(frame.fromIndex, min(frame.toIndex, span.lowerBound))
                    let b = max(a, min(frame.toIndex, span.upperBound))
                    let xa = ChartMath.cg(frame.x(forBarAt: a))
                    let xb = ChartMath.cg(frame.x(forBarAt: b))
                    ctx.setLineDash(phase: 0, lengths: [5, 4])
                    if xb > xa {
                        ctx.move(to: CGPoint(x: xa, y: lineY))
                        ctx.addLine(to: CGPoint(x: xb, y: lineY))
                        ctx.strokePath()
                    }
                    if xb < plotMaxX {
                        ctx.setStrokeColor(toneColor.withAlphaComponent(0.55).cgColor)
                        ctx.setLineDash(phase: 0, lengths: [1.5, 4.0])
                        ctx.move(to: CGPoint(x: xb, y: lineY))
                        ctx.addLine(to: CGPoint(x: plotMaxX, y: lineY))
                        ctx.strokePath()
                    }
                } else {
                    ctx.setLineDash(phase: 0, lengths: [5, 4])
                    ctx.move(to: CGPoint(x: plotRect.minX, y: lineY))
                    ctx.addLine(to: CGPoint(x: plotMaxX, y: lineY))
                    ctx.strokePath()
                }
                ctx.restoreGState()

                // 24 pt cubic Bézier leader from `plotMaxX` to `(knotX, knotY)`
                let dx = knotX - plotMaxX
                ctx.saveGState()
                ctx.setStrokeColor(toneColor.withAlphaComponent(0.85).cgColor)
                ctx.setLineWidth(1.2)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: plotMaxX, y: lineY))
                if abs(knotY - lineY) < 0.6 {
                    ctx.addLine(to: CGPoint(x: knotX, y: knotY))
                } else {
                    ctx.addCurve(
                        to: CGPoint(x: knotX, y: knotY),
                        control1: CGPoint(x: plotMaxX + dx * 0.55, y: lineY),
                        control2: CGPoint(x: knotX - dx * 0.55, y: knotY)
                    )
                }
                ctx.strokePath()
                ctx.restoreGState()

                // Knot circle (`radius 3 pt` filled with toneColor, `2 pt` well-background stroke)
                let knotRect = CGRect(x: knotX - 3.0, y: knotY - 3.0, width: 6.0, height: 6.0)
                ctx.saveGState()
                ctx.setFillColor(toneColor.cgColor)
                ctx.setStrokeColor(theme.background.cgColor)
                ctx.setLineWidth(2.0)
                ctx.fillEllipse(in: knotRect)
                ctx.strokeEllipse(in: knotRect)
                ctx.restoreGState()

                // Rail entry text block (`x: railTextMinX .. railTextMaxX`)
                drawStageRailEntry(
                    in: ctx,
                    entry: entry,
                    swatch: lineSpec?.legendSwatch,
                    minX: ChartMath.cg(stageGeom.railTextMinX),
                    width: ChartMath.cg(stageGeom.railWidth),
                    theme: theme
                )
            }
        }

        // 5. Event markers (dot + outer ring + dotted vertical/bent stem + X-axis pill)
        for marker in plan.stageEventMarkers {
            let mColor = colorForPeekTone(marker.tone, theme: theme)
            if let tagRect = marker.tagRect {
                ctx.saveGState()
                ctx.setStrokeColor(mColor.withAlphaComponent(0.7).cgColor)
                ctx.setLineWidth(1.0)
                ctx.setLineDash(phase: 0, lengths: [1.5, 2.5])
                ctx.beginPath()
                ctx.move(to: CGPoint(x: marker.dotX, y: marker.dotY + 7.0))
                if marker.needsBentStem {
                    let kneeY = tagRect.minY - 10.0
                    ctx.addLine(to: CGPoint(x: marker.dotX, y: kneeY))
                    ctx.addLine(to: CGPoint(x: tagRect.midX, y: tagRect.minY))
                } else {
                    ctx.addLine(to: CGPoint(x: marker.dotX, y: tagRect.minY))
                }
                ctx.strokePath()
                ctx.restoreGState()

                if let text = marker.tagText {
                    KeelDrawing.fillRoundedRect(tagRect, radius: 9.0, color: theme.panel)
                    KeelDrawing.strokeRoundedRect(tagRect, radius: 9.0, lineWidth: 1.0, color: theme.text.withAlphaComponent(0.17))
                    KeelTypography.drawSingleLine(text, in: tagRect.insetBy(dx: 5, dy: 0), font: word11Medium, color: theme.text, alignment: .center)
                }
            }

            // Outer ring + inner dot
            let ringRect = CGRect(x: marker.dotX - 6.0, y: marker.dotY - 6.0, width: 12.0, height: 12.0)
            let dotRect = CGRect(x: marker.dotX - 3.5, y: marker.dotY - 3.5, width: 7.0, height: 7.0)
            ctx.saveGState()
            ctx.setStrokeColor(mColor.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: ringRect)
            ctx.setFillColor(mColor.cgColor)
            ctx.setStrokeColor(theme.background.cgColor)
            ctx.setLineWidth(2.0)
            ctx.fillEllipse(in: dotRect)
            ctx.strokeEllipse(in: dotRect)
            ctx.restoreGState()
        }

        // 6. Live `"now"` dot + halo on top of series
        if hasNow {
            let haloRect = CGRect(x: nowX - 7.5, y: nowY - 7.5, width: 15.0, height: 15.0)
            let dotRect = CGRect(x: nowX - 3.5, y: nowY - 3.5, width: 7.0, height: 7.0)
            ctx.saveGState()
            ctx.setFillColor(theme.accent.withAlphaComponent(0.20).cgColor)
            ctx.fillEllipse(in: haloRect)
            ctx.setFillColor(theme.accent.cgColor)
            ctx.setStrokeColor(theme.background.cgColor)
            ctx.setLineWidth(2.0)
            ctx.fillEllipse(in: dotRect)
            ctx.strokeEllipse(in: dotRect)
            ctx.restoreGState()
        }

        // 7. Crosshair if hovered
        if let cross = plan.crosshairGeometry {
            drawCrosshairLines(in: ctx, crosshair: cross, theme: theme)
        }

        // 8. Stage X-axis time labels
        for tick in plan.timeAxisTicks {
            KeelTypography.drawSingleLine(tick.text, in: tick.rect, font: word11, color: theme.muted, alignment: .center)
        }
    }

    // MARK: - Private Drawing Helpers

    private static func drawStageRailEntry(
        in ctx: CGContext,
        entry: PlacedPeekRailEntry,
        swatch: ChartComparisonLineStyle?,
        minX: CGFloat,
        width: CGFloat,
        theme: KeelTheme
    ) {
        let top = ChartMath.cg(entry.top)
        let priceFont = figure13Bold
        let labelFont = word12
        let detailFont = word11

        let priceText = entry.level.priceText
        let priceW = KeelTypography.measureSingleLine(priceText, font: priceFont).width + 2.0
        let priceColor = entry.level.tone == .last ? theme.accent : theme.text
        let priceRect = CGRect(x: minX + max(0, width - priceW), y: top, width: priceW, height: 17.0)
        KeelTypography.drawSingleLine(priceText, in: priceRect, font: priceFont, color: priceColor, alignment: .right)

        var leadX = minX
        let maxLabelRight = max(leadX, priceRect.minX - 5.0)

        if entry.level.tone == .last && !entry.level.label.isEmpty {
            let badgeFont = word11Bold
            let bw = min(maxLabelRight - leadX, KeelTypography.measureSingleLine(entry.level.label, font: badgeFont).width + 12.0)
            if bw > 14.0 {
                let badgeRect = CGRect(x: leadX, y: top, width: bw, height: 17.0)
                KeelDrawing.fillRoundedRect(badgeRect, radius: 8.5, color: theme.accent)
                KeelTypography.drawSingleLine(entry.level.label, in: badgeRect, font: badgeFont, color: theme.onTint, alignment: .center)
            }
        } else {
            if let swatch {
                let swMidY = top + 8.5
                ctx.saveGState()
                switch swatch {
                case .solidAccent:
                    ctx.setStrokeColor(theme.accent.cgColor)
                    ctx.setLineWidth(1.6)
                case .dashedPrimary:
                    ctx.setStrokeColor(theme.text.cgColor)
                    ctx.setLineWidth(1.6)
                    ctx.setLineDash(phase: 0, lengths: [4, 2])
                case .dottedMuted:
                    ctx.setStrokeColor(theme.muted.cgColor)
                    ctx.setLineWidth(2.0)
                    ctx.setLineDash(phase: 0, lengths: [1.5, 2.5])
                }
                ctx.move(to: CGPoint(x: leadX, y: swMidY))
                ctx.addLine(to: CGPoint(x: leadX + 16.0, y: swMidY))
                ctx.strokePath()
                ctx.restoreGState()
                leadX += 21.0
            } else if entry.level.iconName != nil || entry.level.tone == .warn {
                drawBell(in: CGRect(x: leadX, y: top + 2.5, width: 11.0, height: 11.0), color: colorForPeekTone(entry.level.tone, theme: theme))
                leadX += 14.0
            }
            if maxLabelRight > leadX {
                let lRect = CGRect(x: leadX, y: top, width: maxLabelRight - leadX, height: 17.0)
                KeelTypography.drawSingleLine(entry.level.label, in: lRect, font: labelFont, color: theme.muted)
            }
        }

        if !entry.level.line2.isEmpty {
            let l2Rect = CGRect(x: minX, y: top + 17.0, width: width, height: 14.0)
            KeelTypography.drawSingleLine(entry.level.line2, in: l2Rect, font: detailFont, color: theme.muted)
        }

        if let l3 = entry.level.line3, !l3.isEmpty {
            let l3Color: NSColor
            switch entry.level.line3Tone {
            case .up: l3Color = theme.rise
            case .down: l3Color = theme.fall
            case .warn: l3Color = theme.warning
            case .last: l3Color = theme.accent
            default: l3Color = theme.text
            }
            let l3Rect = CGRect(x: minX, y: top + 31.0, width: width, height: 15.0)
            KeelTypography.drawSingleLine(l3, in: l3Rect, font: detailFont, color: l3Color)
        }
    }

    /// Strokes a horizontal line at `y` from `minX` to `maxX`, skipping any word rectangles so a line never runs through a word.
    private static func strokeHorizontalLineSegments(
        in ctx: CGContext,
        y: CGFloat,
        minX: CGFloat,
        maxX: CGFloat,
        avoiding: [CGRect]
    ) {
        let blockers = avoiding
            .filter { $0.minY <= y && $0.maxY >= y && $0.maxX > minX && $0.minX < maxX }
            .sorted { $0.minX < $1.minX }
        if blockers.isEmpty {
            ctx.move(to: CGPoint(x: minX, y: y))
            ctx.addLine(to: CGPoint(x: maxX, y: y))
            ctx.strokePath()
            return
        }
        var cursor = minX
        for block in blockers {
            if block.minX > cursor {
                ctx.move(to: CGPoint(x: cursor, y: y))
                ctx.addLine(to: CGPoint(x: min(block.minX, maxX), y: y))
            }
            cursor = max(cursor, block.maxX)
        }
        if cursor < maxX {
            ctx.move(to: CGPoint(x: cursor, y: y))
            ctx.addLine(to: CGPoint(x: maxX, y: y))
        }
        ctx.strokePath()
    }

    private static func drawHorizontalPriceLine(
        in ctx: CGContext,
        tone: ChartLineTone,
        style: ChartStyle,
        y: CGFloat,
        minX: CGFloat,
        maxX: CGFloat,
        avoiding: [CGRect],
        theme: KeelTheme
    ) {
        let color: NSColor
        let dashes: [CGFloat]
        var width: CGFloat = 1.0

        switch tone {
        case .averageCost:
            color = theme.accent
            dashes = []
        case .buyOrder:
            color = theme.riseFill
            dashes = [5, 4]
        case .sellOrder:
            color = theme.fallFill
            dashes = [5, 4]
        case .draftTrigger:
            color = theme.fallFill
            dashes = [4, 3]
        case .alert:
            color = theme.warningFill
            if style == .alert {
                dashes = [5, 3]
                width = 1.2
            } else {
                dashes = [2, 3]
            }
        case .draftEntry:
            color = theme.text
            dashes = [6, 3]
        case .draftStop:
            color = theme.fallFill
            dashes = []
        case .draftTarget:
            color = theme.riseFill
            dashes = []
        case .draftPegged:
            color = theme.text.withAlphaComponent(0.8)
            dashes = [1, 3]
        case .lastPrice:
            color = theme.muted
            dashes = [1, 3]
        case .neutral:
            color = theme.muted
            dashes = [4, 3]
        }

        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        if !dashes.isEmpty {
            ctx.setLineDash(phase: 0, lengths: dashes)
        }
        let py = ChartMath.pixelAligned(Double(y))
        strokeHorizontalLineSegments(in: ctx, y: py, minX: minX, maxX: maxX, avoiding: avoiding)
        ctx.restoreGState()
    }

    private static func leaderColor(_ tone: ChartLineTone, theme: KeelTheme) -> NSColor {
        switch tone {
        case .averageCost: theme.accent
        case .buyOrder, .draftTarget: theme.riseFill
        case .sellOrder, .draftTrigger, .draftStop: theme.fallFill
        case .alert: theme.warningFill
        case .draftEntry, .draftPegged: theme.text
        case .lastPrice, .neutral: theme.muted
        }
    }

    private static func drawPlotLineTag(
        in ctx: CGContext,
        item: ResolvedPlotLineOverlay,
        pillRect: CGRect,
        hotSpot: ChartHotSpot?,
        pressed: ChartHotSpot?,
        theme: KeelTheme
    ) {
        let fill: NSColor
        let ring: NSColor?
        let ink: NSColor

        switch item.line.tone {
        case .averageCost:
            (fill, ring, ink) = (theme.panel, theme.accent, theme.accentInk)
        case .buyOrder:
            (fill, ring, ink) = (theme.panel, theme.riseFill, theme.rise)
        case .sellOrder:
            (fill, ring, ink) = (theme.panel, theme.fallFill, theme.fall)
        case .alert:
            (fill, ring, ink) = (theme.panel, theme.warningFill, theme.warning)
        case .draftEntry:
            (fill, ring, ink) = (theme.text, nil, theme.background)
        case .draftStop, .draftTrigger:
            (fill, ring, ink) = (theme.fallFill, nil, .white)
        case .draftTarget:
            (fill, ring, ink) = (theme.riseFill, nil, .white)
        case .draftPegged, .neutral, .lastPrice:
            (fill, ring, ink) = (theme.panel, theme.line, theme.text)
        }

        if item.line.tone == .draftPegged {
            fillWithShadow(pillRect, radius: 5.0, color: fill, offsetY: 1.0, blur: 3.0, in: ctx)
        } else {
            KeelDrawing.fillRoundedRect(pillRect, radius: 5.0, color: fill)
        }
        // The line around the label lies outside of its 20 points.
        if let ring { KeelDrawing.strokeRoundedRect(pillRect.insetBy(dx: -1, dy: -1), radius: 6.0, lineWidth: 1.0, color: ring) }
        if item.line.isSelected {
            KeelDrawing.drawFocusRing(pillRect, radius: 5.0, color: theme.focusRing)
        }

        var contentX = pillRect.minX + 6.0
        if item.showsGripDots {
            KeelDrawing.drawIcon(.grip, box: 13, in: CGRect(x: contentX, y: pillRect.midY - 6.5, width: 13, height: 13), color: ink.withAlphaComponent(0.7))
            contentX += 16.0
        }
        if item.line.showsBellIcon {
            drawBell(in: CGRect(x: contentX, y: pillRect.midY - 6.5, width: 13.0, height: 13.0), color: ink)
            contentX += 16.0
        }

        let textRect = CGRect(
            x: contentX,
            y: pillRect.minY,
            width: max(0, pillRect.maxX - 5.0 - contentX),
            height: pillRect.height
        )
        KeelTypography.drawSingleLine(item.displayText, in: textRect, font: figure11, color: ink)

        if let dropRect = item.dropButtonRect {
            ChartButtonLook.drawGround(
                dropRect, radius: ChartButtonLook.miniRadius, fill: theme.panel, isHovered: hotSpot == .drop(item.line.id),
                isPressed: pressed == .drop(item.line.id), theme: theme
            )
            KeelDrawing.drawIcon(.xmark, box: 13, in: dropRect, color: theme.text)
        }
    }

    /// The bell of `Alert…`, in a square of `rect`.
    private static func drawBell(in rect: CGRect, color: NSColor) {
        KeelDrawing.drawIcon(.bell, box: rect.height, in: rect, color: color)
    }

    /// A surface that floats a little over the chart. The shadow falls downwards: its offset counts in the context's own points, where up is positive.
    private static func fillWithShadow(_ rect: CGRect, radius: CGFloat, color: NSColor, offsetY: CGFloat, blur: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -offsetY), blur: blur, color: NSColor.black.withAlphaComponent(0.18).cgColor)
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: color)
        ctx.restoreGState()
    }

    private static func drawAxisPill(
        in ctx: CGContext,
        pill: ResolvedAxisPill,
        theme: KeelTheme
    ) {
        switch pill.style {
        case .lockClock(let timeText, let periodText):
            KeelDrawing.fillRoundedRect(pill.rect, radius: 7.0, color: theme.text)
            let tFont = figure18Bold
            let pFont = word11Bold
            let tSize = KeelTypography.measureSingleLine(timeText, font: tFont)
            let pSize = KeelTypography.measureSingleLine(periodText, font: pFont)
            let totalW = tSize.width + (periodText.isEmpty ? 0 : 4.0 + pSize.width)
            let startX = pill.rect.midX - totalW * 0.5
            KeelTypography.drawSingleLine(
                timeText,
                in: CGRect(x: startX, y: pill.rect.minY, width: tSize.width + 2, height: pill.rect.height),
                font: tFont,
                color: theme.background
            )
            if !periodText.isEmpty {
                KeelTypography.drawSingleLine(
                    periodText,
                    in: CGRect(x: startX + tSize.width + 4.0, y: pill.rect.minY + 2.0, width: pSize.width + 2, height: pill.rect.height - 2.0),
                    font: pFont,
                    color: theme.background.withAlphaComponent(0.68)
                )
            }
            return

        case .lastUp, .lastDown, .lastFrozen, .lastFlat, .lastNeutral, .alertWarning, .highContrastPointer, .eventMarker:
            break
        }

        let fill: NSColor
        let border: NSColor?
        let ink: NSColor
        let radius: CGFloat = pill.style == .lastNeutral ? 5.0 : 4.0

        switch pill.style {
        case .lastUp:
            fill = theme.riseFill
            border = nil
            ink = KeelTheme.srgb(0xFF, 0xFF, 0xFF)
        case .lastDown:
            fill = theme.fallFill
            border = nil
            ink = KeelTheme.srgb(0xFF, 0xFF, 0xFF)
        case .lastFrozen:
            fill = theme.faint
            border = nil
            ink = theme.background
        case .lastFlat:
            fill = theme.muted
            border = nil
            ink = theme.background
        case .lastNeutral, .highContrastPointer:
            fill = theme.text
            border = nil
            ink = theme.background
        case .alertWarning:
            fill = theme.panel
            border = theme.warningFill
            ink = theme.warning
        case .eventMarker:
            fill = theme.panel
            border = theme.line
            ink = theme.text
        case .lockClock:
            return
        }

        KeelDrawing.fillRoundedRect(pill.rect, radius: radius, color: fill)
        if let border {
            KeelDrawing.strokeRoundedRect(pill.rect.insetBy(dx: -1, dy: -1), radius: radius + 1.0, lineWidth: 1.0, color: border)
        }

        let font: NSFont
        if pill.id == timePillId {
            font = word11
        } else if pill.style == .lastNeutral {
            font = figure12Bold
        } else {
            font = figure11
        }

        if let secondary = pill.secondaryText, !secondary.isEmpty {
            let topRect = CGRect(x: pill.rect.minX + 3.0, y: pill.rect.minY + 1.0, width: max(0, pill.rect.width - 6.0), height: 16.0)
            let botRect = CGRect(x: pill.rect.minX + 3.0, y: pill.rect.minY + 17.0, width: max(0, pill.rect.width - 6.0), height: 14.0)
            KeelTypography.drawSingleLine(pill.primaryText, in: topRect, font: font, color: ink)
            KeelTypography.drawSingleLine(secondary, in: botRect, font: figure11, color: ink.withAlphaComponent(0.9))
        } else {
            var leadX = pill.rect.minX + (pill.showsBellIcon ? 3.0 : 4.0)
            if pill.showsBellIcon {
                drawBell(in: CGRect(x: leadX, y: pill.rect.midY - 5.5, width: 11.0, height: 11.0), color: ink)
                leadX += 13.0
            }
            let align: NSTextAlignment = pill.id == timePillId ? .center : .left
            let textRect = pill.id == timePillId
                ? pill.rect : CGRect(x: leadX, y: pill.rect.minY, width: max(0, pill.rect.maxX - 2.5 - leadX), height: pill.rect.height)
            KeelTypography.drawSingleLine(pill.primaryText, in: textRect, font: font, color: ink, alignment: align)
        }
    }

    private static func drawMarks(
        in ctx: CGContext,
        marks: [ChartMark],
        bars: [Bar],
        layout: ChartResolvedLayout,
        theme: KeelTheme
    ) {
        let frame = layout.frame
        guard frame.visibleCount > 0 else { return }

        for mark in marks {
            guard mark.barIndex >= frame.fromIndex && mark.barIndex <= frame.toIndex else { continue }
            let cx = ChartMath.cg(frame.x(forBarAt: mark.barIndex))
            let cy: CGFloat
            if let px = mark.price, px.isFinite {
                let rawY = frame.y(forPrice: px)
                cy = ChartMath.clamp(ChartMath.cg(rawY), ChartMath.cg(frame.plot.minY) + 5.0, ChartMath.cg(frame.plot.maxY) - 5.0)
            } else if bars.indices.contains(mark.barIndex) {
                let rawY = frame.y(forPrice: bars[mark.barIndex].high) - 8.0
                cy = ChartMath.clamp(ChartMath.cg(rawY), ChartMath.cg(frame.plot.minY) + 5.0, ChartMath.cg(frame.plot.maxY) - 5.0)
            } else {
                continue
            }

            switch mark.kind {
            case .alertPreview(let willSound):
                drawAlertPreviewCircle(in: ctx, center: CGPoint(x: cx, y: cy), willSound: willSound, theme: theme)

            case .event(let tone, _):
                let color = colorForPeekTone(tone, theme: theme)
                let dotRect = CGRect(x: cx - 3.5, y: cy - 3.5, width: 7.0, height: 7.0)
                let ringRect = CGRect(x: cx - 6.0, y: cy - 6.0, width: 12.0, height: 12.0)
                ctx.saveGState()
                ctx.setStrokeColor(color.withAlphaComponent(0.6).cgColor)
                ctx.setLineWidth(1.2)
                ctx.strokeEllipse(in: ringRect)
                ctx.setFillColor(color.cgColor)
                ctx.setStrokeColor(theme.background.cgColor)
                ctx.setLineWidth(1.8)
                ctx.fillEllipse(in: dotRect)
                ctx.strokeEllipse(in: dotRect)
                ctx.restoreGState()
            }
        }
    }

    private static func drawAlertPreviewCircle(
        in ctx: CGContext,
        center: CGPoint,
        willSound: Bool,
        theme: KeelTheme
    ) {
        // Both kinds have the same size and rim (`alertwin.css` `.aw-mk`); only the filling says whether it sounds.
        let r: CGFloat = 4.5
        let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2.0, height: r * 2.0)
        ctx.saveGState()
        ctx.setFillColor((willSound ? theme.warningFill : theme.panel).cgColor)
        ctx.setStrokeColor(theme.warningFill.cgColor)
        ctx.setLineWidth(1.5)
        ctx.fillEllipse(in: rect)
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()
    }

    private static func drawCrosshairLines(
        in ctx: CGContext,
        crosshair: ResolvedCrosshairOverlay,
        theme: KeelTheme
    ) {
        ctx.saveGState()
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [3, 3])

        switch crosshair.kind {
        case .full(let x, let y, let topY, let bottomY, let minX, let maxX):
            ctx.setStrokeColor(theme.muted.cgColor)
            let px = ChartMath.pixelAligned(Double(x))
            ctx.move(to: CGPoint(x: px, y: topY))
            ctx.addLine(to: CGPoint(x: px, y: bottomY))
            if let y {
                let py = ChartMath.pixelAligned(Double(y))
                ctx.move(to: CGPoint(x: minX, y: py))
                ctx.addLine(to: CGPoint(x: maxX, y: py))
            }
        case .linked(let x, let topY, let bottomY):
            ctx.setStrokeColor(theme.accent.cgColor)
            let px = ChartMath.pixelAligned(Double(x))
            ctx.move(to: CGPoint(x: px, y: topY))
            ctx.addLine(to: CGPoint(x: px, y: bottomY))
        case .lockNow(let x, let topY, let bottomY):
            ctx.setStrokeColor(theme.muted.withAlphaComponent(0.75).cgColor)
            let px = ChartMath.pixelAligned(Double(x))
            ctx.move(to: CGPoint(x: px, y: topY))
            ctx.addLine(to: CGPoint(x: px, y: bottomY))
        }

        ctx.strokePath()
        ctx.restoreGState()
    }

    private static func drawToolLines(
        in ctx: CGContext,
        tool: ResolvedToolDrawing,
        plotRect: CGRect,
        theme: KeelTheme
    ) {
        ctx.saveGState()
        ctx.clip(to: plotRect)

        if let box = tool.shadedBox, box.width > 0, box.height > 0 {
            theme.accent.withAlphaComponent(0.14).setFill()
            ctx.fill(box)
            ctx.saveGState()
            ctx.setStrokeColor(theme.accent.cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.stroke(box.insetBy(dx: 0.5, dy: 0.5))
            ctx.restoreGState()
        }

        for seg in tool.segments {
            ctx.saveGState()
            ctx.setStrokeColor(theme.accent.cgColor)
            ctx.setLineWidth(1.5)
            if seg.isDashed {
                ctx.setLineDash(phase: 0, lengths: [4, 3])
            }
            ctx.move(to: seg.p0)
            ctx.addLine(to: seg.p1)
            ctx.strokePath()
            ctx.restoreGState()
        }

        for label in tool.labels {
            KeelTypography.drawSingleLine(
                label.text,
                in: label.rect,
                font: label.isFigure ? figure11Bold : word11Bold,
                color: theme.accentInk,
                alignment: .center
            )
        }

        ctx.restoreGState()
    }

    /// The card with the result (`.ch-res`), 10 pt from the left and 30 above the foot of the chart.
    private static func drawResultCard(in ctx: CGContext, tool: ResolvedToolDrawing, theme: KeelTheme) {
        let card = tool.cardRect
        guard card.width > 0, card.height > 0 else { return }
        fillWithShadow(card, radius: 8.0, color: theme.panel, offsetY: 4.0, blur: 14.0, in: ctx)
        KeelDrawing.strokeRoundedRect(card.insetBy(dx: -0.5, dy: -0.5), radius: 8.5, lineWidth: 0.5, color: theme.line)

        let titleRect = CGRect(
            x: card.minX + 10.0, y: card.minY + 6.0,
            width: max(0, (tool.clearButtonRect?.minX ?? card.maxX) - card.minX - 18.0), height: 22.0
        )
        KeelTypography.drawSingleLine(tool.title, in: titleRect, font: word12Bold, color: theme.text)
        // Clear button itself renders as a Liquid Glass `ChartOverlayGlassButton` subview hosted by `ChartCanvasView`.

        for (index, row) in tool.rules.enumerated() {
            KeelTypography.drawSingleLine(
                row.text,
                in: CGRect(x: card.minX + 10.0, y: card.minY + 28.0 + CGFloat(index) * 17.0, width: max(0, card.width - 20.0), height: 17.0),
                font: row.isFigure ? figure11 : word11,
                color: row.isWarning ? theme.warning : theme.text
            )
        }
    }

    private static func drawEmptyState(
        in ctx: CGContext,
        spec: ChartEmptyStateSpec,
        actionRect: CGRect?,
        layout: ChartResolvedLayout,
        theme: KeelTheme
    ) {
        let whole = CGRect(origin: .zero, size: layout.viewSize)
        layout.ground(theme).setFill()
        ctx.fill(whole)
        let sentence = CGRect(
            x: 16.0, y: actionRect.map { $0.minY - 26.0 } ?? (whole.midY - 8.0).rounded(), width: max(0, whole.width - 32.0), height: 16.0
        )
        KeelTypography.drawSingleLine(
            spec.message, in: sentence, font: word13, color: theme.muted, alignment: .center
        )
        // Empty-state action button renders as a Liquid Glass `ChartOverlayGlassButton` subview hosted by `ChartCanvasView`.
    }

    // MARK: - Vector Micro-Glyphs (Zero External Image Assets)

    // MARK: - Tool Geometry Builder (`PatternDetector.measure` / `PatternDetector.analyze`)

    private static func shownRules(
        _ rules: [ResolvedToolDrawing.RuleRow],
        of overlay: ChartToolOverlay
    ) -> [ResolvedToolDrawing.RuleRow] {
        guard let texts = overlay.ruleTexts, texts.count == rules.count else { return rules }
        return zip(texts, rules).map { ResolvedToolDrawing.RuleRow(text: $0, isWarning: $1.isWarning, isFigure: $1.isFigure) }
    }

    private static func buildToolDrawing(
        model: ChartCanvasModel,
        overlay: ChartToolOverlay,
        frame: ChartFrame,
        plotRect: CGRect,
        canvas: CGSize
    ) -> ResolvedToolDrawing {
        switch overlay.tool {
        case .measure(let kind):
            let m = PatternDetector.measure(
                kind: kind,
                bars: model.bars,
                from: overlay.start.barIndex,
                startPrice: overlay.start.price,
                to: overlay.end.barIndex,
                endPrice: overlay.end.price,
                interval: model.interval,
                decimals: model.decimals
            )
            let x0 = ChartMath.cg(frame.x(forBarAt: m.startBarIndex))
            let x1 = ChartMath.cg(frame.x(forBarAt: m.endBarIndex))
            let y0 = ChartMath.cg(frame.y(forPrice: m.startPrice))
            let y1 = ChartMath.cg(frame.y(forPrice: m.endPrice))

            var box: CGRect?
            var segs: [ResolvedToolDrawing.Segment] = []

            switch kind {
            case .ruler:
                let a = CGPoint(x: x0, y: y0)
                let b = CGPoint(x: x1, y: y1)
                segs = [ResolvedToolDrawing.Segment(p0: a, p1: b, isDashed: false)]
            case .priceRange:
                box = CGRect(x: plotRect.minX, y: min(y0, y1), width: plotRect.width, height: max(1.0, abs(y1 - y0)))
            case .timeRange:
                box = CGRect(x: min(x0, x1), y: plotRect.minY, width: max(1.0, abs(x1 - x0)), height: plotRect.height)
            }

            let rawRules = m.summaryLines.enumerated().map { idx, line in
                // First line of ruler & priceRange is the signed price/percent figure (`+5.86 (+3.28%)`); bar-count/duration lines hold words.
                ResolvedToolDrawing.RuleRow(text: line, isWarning: false, isFigure: idx == 0 && kind != .timeRange)
            }
            let rules = shownRules(rawRules, of: overlay)
            let title = overlay.titleOverride ?? kind.title
            let cardLayout = layoutToolResultCard(
                title: title,
                clearTitle: overlay.clearActionTitle,
                rules: rules,
                canvas: canvas
            )

            return ResolvedToolDrawing(
                shadedBox: box,
                segments: segs,
                labels: [],
                title: title,
                clearButtonTitle: overlay.clearActionTitle,
                rules: rules,
                cardRect: cardLayout.card,
                clearButtonRect: cardLayout.clear
            )

        case .pattern(let kind):
            let analysis = PatternDetector.analyze(
                kind: kind,
                bars: model.bars,
                from: overlay.start.barIndex,
                to: overlay.end.barIndex,
                startPrice: overlay.start.price,
                endPrice: overlay.end.price
            )

            var segs: [ResolvedToolDrawing.Segment] = []
            for seg in analysis.lines {
                let sx = ChartMath.cg(frame.x(forBarAt: seg.startBarIndex))
                let sy = ChartMath.cg(frame.y(forPrice: seg.startPrice))
                var ex = ChartMath.cg(frame.x(forBarAt: seg.endBarIndex))
                let ey = ChartMath.cg(frame.y(forPrice: seg.endPrice))
                if seg.isDashed && seg.startBarIndex == seg.endBarIndex {
                    ex = min(plotRect.maxX, sx + 80.0)
                }
                segs.append(ResolvedToolDrawing.Segment(p0: CGPoint(x: sx, y: sy), p1: CGPoint(x: ex, y: ey), isDashed: seg.isDashed))
            }

            var labels: [ResolvedToolDrawing.PivotLabel] = []
            for pivot in analysis.pivots where !pivot.label.isEmpty && pivot.label != "H1" && pivot.label != "H2" && pivot.label != "L1" && pivot.label != "L2" {
                let isNumeric = pivot.label.allSatisfy(\.isNumber)
                let font = isNumeric ? figure11Bold : word11Bold
                let px = ChartMath.cg(frame.x(forBarAt: pivot.barIndex))
                let py = ChartMath.cg(frame.y(forPrice: pivot.price))
                let w = max(24.0, KeelTypography.measureSingleLine(pivot.label, font: font).width + 6.0)
                let ly = pivot.isHigh ? (py - 17.0) : (py + 3.0)
                labels.append(
                    ResolvedToolDrawing.PivotLabel(
                        text: pivot.label,
                        rect: CGRect(x: px - w * 0.5, y: ly, width: w, height: 14.0),
                        isFigure: isNumeric
                    )
                )
            }

            if let nk = analysis.necklinePrice, let firstPivot = analysis.pivots.dropFirst().first {
                let text = [overlay.necklinePrefix, KeelFormat.price(nk, upTo: model.decimals)]
                    .compactMap { $0 }
                    .joined(separator: " ")
                let tw = KeelTypography.measureSingleLine(text, font: figure11Bold).width + 6.0
                let px = ChartMath.cg(frame.x(forBarAt: firstPivot.barIndex))
                let py = ChartMath.cg(frame.y(forPrice: nk))
                labels.append(ResolvedToolDrawing.PivotLabel(text: text, rect: CGRect(x: px, y: py + 3.0, width: tw, height: 14.0), isFigure: true))
            }
            if let target = analysis.targetPrice, let lastPivot = analysis.pivots.last {
                let text = [overlay.targetPrefix, KeelFormat.price(target, upTo: model.decimals)]
                    .compactMap { $0 }
                    .joined(separator: " ")
                let tw = KeelTypography.measureSingleLine(text, font: figure11Bold).width + 6.0
                let px = min(plotRect.maxX - tw - 4.0, ChartMath.cg(frame.x(forBarAt: lastPivot.barIndex)))
                let py = ChartMath.cg(frame.y(forPrice: target))
                labels.append(ResolvedToolDrawing.PivotLabel(text: text, rect: CGRect(x: max(plotRect.minX, px), y: py + 3.0, width: tw, height: 14.0), isFigure: true))
            }

            var rules: [ResolvedToolDrawing.RuleRow]
            if let msg = analysis.guidanceMessage {
                rules = [ResolvedToolDrawing.RuleRow(text: msg, isWarning: true, isFigure: false)]
            } else {
                rules = analysis.ruleChecks.map {
                    ResolvedToolDrawing.RuleRow(text: $0.formatted, isWarning: !$0.passed, isFigure: false)
                }
            }
            rules = shownRules(rules, of: overlay)
            let title = overlay.titleOverride ?? analysis.title
            let cardLayout = layoutToolResultCard(
                title: title,
                clearTitle: overlay.clearActionTitle,
                rules: rules,
                canvas: canvas
            )

            return ResolvedToolDrawing(
                shadedBox: nil,
                segments: segs,
                labels: labels,
                title: title,
                clearButtonTitle: overlay.clearActionTitle,
                rules: rules,
                cardRect: cardLayout.card,
                clearButtonRect: cardLayout.clear
            )
        }
    }

    private static func layoutToolResultCard(
        title: String,
        clearTitle: String?,
        rules: [ResolvedToolDrawing.RuleRow],
        canvas: CGSize
    ) -> (card: CGRect, clear: CGRect?) {
        let clearW: CGFloat
        if let clearTitle, !clearTitle.isEmpty {
            clearW = KeelTypography.measureSingleLine(clearTitle, font: word11).width + 14.0
        } else {
            clearW = 20.0
        }

        var width = max(220.0, KeelTypography.measureSingleLine(title, font: word12Bold).width + clearW + 28.0)
        for rule in rules {
            let font = rule.isFigure ? figure11 : word11
            width = max(width, KeelTypography.measureSingleLine(rule.text, font: font).width + 20.0)
        }
        width = min(width, max(220.0, canvas.width * 0.6))
        let height = CGFloat(6 + 22 + rules.count * 17 + 8)
        let card = CGRect(x: 10.0, y: max(6.0, canvas.height - 30.0 - height), width: width, height: height)
        let clear = CGRect(x: card.maxX - 10.0 - clearW, y: card.minY + 8.0, width: clearW, height: ChartButtonLook.miniHeight)
        return (card, clear)
    }

    // MARK: - Axis De-Collision & Utility Helpers

    /// The width the price axis needs for its widest label: the prices of the candles, the last price and the lines
    /// that have a label there (`drawAxisPill` leaves 2 pt around a label and 4 pt inside).
    static func priceAxisWidthNeeded(model: ChartCanvasModel, style: ChartStyle) -> CGFloat {
        // Of all candles and not only those in view: an axis that grew under a moving chart would push it aside (`A119`).
        var highest: Double?
        var lowest: Double?
        for bar in model.bars {
            if bar.high.isFinite && bar.high > (highest ?? -.infinity) { highest = bar.high }
            if bar.low.isFinite && bar.low < (lowest ?? .infinity) { lowest = bar.low }
        }
        let font = style == .lock ? figure12Bold : figure11
        func width(_ price: Double, lead: CGFloat) -> CGFloat {
            KeelTypography.measureSingleLine(KeelFormat.price(price, upTo: model.decimals), font: font).width + lead
        }
        var needed: CGFloat = 0
        if let highest, highest.isFinite { needed = max(needed, width(highest, lead: 14)) }
        if let lowest, lowest.isFinite { needed = max(needed, width(lowest, lead: 14)) }
        if let lastPrice = model.lastPrice ?? model.bars.last?.close, lastPrice.isFinite {
            // Out of sight its tag has an arrow (`PRF-candles-4`). Room for that is kept whatever part of the candles is shown: the axis stands still (`A119`).
            let arrow = [.full, .tile, .order].contains(style) && !model.isPastSeries ? "\u{2191} " : ""
            let text = arrow + KeelFormat.price(lastPrice, upTo: model.decimals)
            needed = max(needed, KeelTypography.measureSingleLine(text, font: font).width + 14)
        }
        // `78h 00m` on a weekend is wider than the price above it (A75). Every digit counts as wide as a 0, so the axis stands still.
        if style == .full || style == .tile, let countdown = model.countdownText, !countdown.isEmpty {
            let widest = String(countdown.map { $0.isNumber ? "0" : $0 })
            needed = max(needed, KeelTypography.measureSingleLine(widest, font: figure11).width + 14)
        }
        for line in model.lines where line.price.isFinite {
            guard line.tagPlacement == .priceAxis || (line.tagPlacement == .automatic && style == .alert && line.tone == .alert) else {
                continue
            }
            let bell: CGFloat = line.showsBellIcon || line.tone == .alert ? 13.0 : 0
            needed = max(needed, width(line.price, lead: 10.0 + bell))
        }
        return ceil(needed)
    }

    private static func layoutVerticalAxisPills(
        specs: [(id: String, wantTop: Double, height: CGFloat, primary: String, secondary: String?, bell: Bool, style: ResolvedAxisPill.Style, lineId: String?, draggable: Bool)],
        axisRect: CGRect,
        isFittedToText: Bool
    ) -> [ResolvedAxisPill] {
        guard !specs.isEmpty, axisRect.width > 8.0, axisRect.height > 18.0 else { return [] }

        let ordered = specs.indices.sorted { a, b in
            if specs[a].wantTop != specs[b].wantTop {
                return specs[a].wantTop < specs[b].wantTop
            }
            return a < b
        }

        let sortedSpecs = ordered.map { specs[$0] }
        let targets = sortedSpecs.map(\.wantTop)
        let pitches: [Double] = (0..<(sortedSpecs.count - 1)).map { idx in
            Double(sortedSpecs[idx].height) + 2.0
        }
        let lastH = Double(sortedSpecs[sortedSpecs.count - 1].height)
        let solvedTops = solveVariablePitch(
            sortedTargets: targets,
            pitches: pitches,
            minFirst: Double(axisRect.minY),
            maxLast: max(Double(axisRect.minY), Double(axisRect.maxY) - lastH)
        )

        return sortedSpecs.enumerated().map { rank, item in
            // In the window of a new alert the labels are as wide as their text, and that of the alert begins at the edge.
            let isAlert = isFittedToText && item.style == .alertWarning
            let whole = max(0, axisRect.width - (isAlert ? 1.0 : 4.0))
            let width: CGFloat
            if isFittedToText {
                let font = item.style == .lastNeutral ? figure12Bold : figure11
                let fitted = KeelTypography.measureSingleLine(item.primary, font: font).width + (isAlert ? 6.0 : 8.0) + (item.bell ? 13.0 : 0.0)
                width = min(whole, fitted)
            } else {
                width = whole
            }
            let pillRect = CGRect(
                x: axisRect.minX + (isAlert ? 0.0 : 2.0),
                y: ChartMath.cg(solvedTops[rank]),
                width: width,
                height: item.height
            )
            return ResolvedAxisPill(
                id: item.id,
                primaryText: item.primary,
                secondaryText: item.secondary,
                showsBellIcon: item.bell,
                rect: pillRect,
                style: item.style,
                lineId: item.lineId,
                isDraggable: item.draggable
            )
        }
    }

    private static let timePillId = "time-crosshair-pill"

    private static func makeTimeAxisCrosshairPill(
        text: String,
        centerX: CGFloat,
        timeAxisRect: CGRect
    ) -> ResolvedAxisPill {
        // 120 pt, and wider only for a text that needs it.
        let pillW = min(timeAxisRect.width, max(120.0, KeelTypography.measureSingleLine(text, font: word11).width + 6.0))
        let left = ChartMath.clamp(centerX - pillW * 0.5, timeAxisRect.minX, max(timeAxisRect.minX, timeAxisRect.maxX - pillW))
        let rect = CGRect(x: left, y: timeAxisRect.minY + 1.0, width: pillW, height: min(18.0, timeAxisRect.height))
        return ResolvedAxisPill(
            id: timePillId,
            primaryText: text,
            secondaryText: nil,
            showsBellIcon: false,
            rect: rect,
            style: .highContrastPointer,
            lineId: nil,
            isDraggable: false
        )
    }

    private static func defaultCrosshairTimeLabel(start wall: EasternWallTime, slot: Int, model: ChartCanvasModel) -> String {
        switch model.interval {
        case .day1, .week1, .month1, .quarter1, .year1:
            let yearOfNow = (model.today ?? model.bars.last.map { EasternWallTime(date: $0.timestamp).calendarDate } ?? wall.calendarDate).year
            return CandleDateWords.text(
                for: wall.calendarDate, interval: model.interval, yearOfNow: yearOfNow, localeIdentifier: model.dateLocaleIdentifier
            ) ?? ChartDateWords(localeIdentifier: model.dateLocaleIdentifier).withWeekday(wall.calendarDate)
        default:
            let clock = model.clock
            let startDate = model.bars.indices.contains(slot) ? model.bars[slot].timestamp : wall.toDate()
            let shownDate = clock.isNewYork ? wall.calendarDate : clock.wallTime(of: startDate).date
            let yearOfNow: Int
            if clock.isNewYork {
                yearOfNow = (model.today ?? model.bars.last.map { EasternWallTime(date: $0.timestamp).calendarDate } ?? shownDate).year
            } else {
                yearOfNow = (model.bars.last.map { clock.wallTime(of: $0.timestamp).date } ?? model.today ?? shownDate).year
            }
            let day = CandleDateWords.text(
                for: shownDate, interval: model.interval, yearOfNow: yearOfNow, localeIdentifier: model.dateLocaleIdentifier
            ) ?? ChartDateWords(localeIdentifier: model.dateLocaleIdentifier).withWeekday(shownDate)
            let extended = model.extendedHours ?? (model.showsSessionBands ? nil : false)
            let span = ChartGeometry.spanLabel(
                of: model.bars, at: slot, interval: model.interval, extendedHours: extended, schedule: model.schedule, clock: clock
            )
            if clock.isNewYork {
                return "\(day) \u{00B7} \(span)"
            }
            let isChinese = model.dateLocaleIdentifier?.lowercased().hasPrefix("zh") == true
            return "\(day) \u{00B7} \(clock.withZone(span, isChinese: isChinese))"
        }
    }

    /// Fits a plot-line tag into `maxWidth` by dropping whole parts from the back (hours mark, then amount, keeping the price);
    /// never cuts a word in half and never appends an ellipsis (`A158`). Fast path does a single measurement when it fits.
    private static func fittedPlotLineDisplayText(
        prefix: String,
        label: String,
        leadingWord: String?,
        font: NSFont,
        maxWidth: CGFloat
    ) -> (text: String, width: CGFloat) {
        let full = prefix + label
        let fullW = KeelTypography.measureSingleLine(full, font: font).width
        if fullW <= maxWidth {
            return (full, fullW)
        }

        // 1. Drop trailing middle-dot clauses from the back (e.g. `" · EXT"`, localized extended-hours marks, `" · 24/7"`, `" · 600"`).
        var current = label
        let dotSep = " \u{00B7} "
        while let range = current.range(of: dotSep, options: .backwards) {
            current = String(current[..<range.lowerBound])
            let candidate = prefix + current
            let w = KeelTypography.measureSingleLine(candidate, font: font).width
            if w <= maxWidth { return (candidate, w) }
        }

        // 2. Drop `" × <amount>"` from the back (e.g. `" × 200"`).
        let timesSep = " \u{00D7} "
        if let range = current.range(of: timesSep, options: .backwards) {
            current = String(current[..<range.lowerBound])
            let candidate = prefix + current
            let w = KeelTypography.measureSingleLine(candidate, font: font).width
            if w <= maxWidth { return (candidate, w) }
        }

        // 3. Keep the price (and direction arrow when it fits) so the price always stands whole.
        if let priceMatch = current.firstMatch(of: #/[0-9][0-9,]*(?:\.[0-9]+)?/#) {
            let priceText = String(priceMatch.0)
            // Only this word says the side of a draft: it stays before the price, and alone where not even both have room.
            if let leadingWord, label.hasPrefix(leadingWord) {
                let shorter = [prefix + leadingWord + " " + priceText, leadingWord + " " + priceText, prefix + leadingWord, leadingWord]
                for candidate in shorter {
                    let w = KeelTypography.measureSingleLine(candidate, font: font).width
                    if w <= maxWidth || candidate == shorter.last { return (candidate, w) }
                }
            }
            if !prefix.isEmpty {
                let withPrefix = prefix + priceText
                let pw = KeelTypography.measureSingleLine(withPrefix, font: font).width
                if pw <= maxWidth { return (withPrefix, pw) }
            }
            let priceW = KeelTypography.measureSingleLine(priceText, font: font).width
            return (priceText, priceW)
        }

        // 4. Fallback for word-only tags: drop whole trailing words from the back.
        var words = current.split(separator: " ").map(String.init)
        while words.count > 1 {
            words.removeLast()
            let candidate = prefix + words.joined(separator: " ")
            let w = KeelTypography.measureSingleLine(candidate, font: font).width
            if w <= maxWidth { return (candidate, w) }
        }
        let shortest = words.first ?? current
        return (shortest, KeelTypography.measureSingleLine(shortest, font: font).width)
    }

    /// Where the price of the highest or the lowest candle stands: at `wanted`, on the other side, centered, or shifted clear of
    /// candles (body & wick), moving averages, words, tags, and horizontal lines. Returns `nil` when no free place exists (`A153`).
    private static func extremePlace(
        of wanted: CGRect,
        anchor: CGPoint,
        isLow: Bool,
        among tags: [ChartPlacedTag],
        layout: ChartResolvedLayout,
        words: [ChartPlacedTag],
        lines: [CGFloat],
        bars: [Bar],
        frame: ChartFrame,
        in plotRect: CGRect
    ) -> CGRect? {
        let bottomLimit: CGFloat = (isLow && frame.volumeBox != nil) ? min(ChartMath.cg(frame.box.maxY), plotRect.maxY + 6.0) : plotRect.maxY
        func line(through rect: CGRect) -> CGFloat? { lines.first { $0 > rect.minY + 1 && $0 < rect.maxY - 1 } }
        func isInside(_ rect: CGRect) -> Bool {
            plotRect.minX <= rect.minX && rect.maxX <= plotRect.maxX
                && plotRect.minY <= rect.minY && rect.maxY <= bottomLimit
        }
        func isFree(_ rect: CGRect) -> Bool {
            let tagBox = rect.insetBy(dx: -3, dy: -2)
            return isInside(rect)
                && !intersectsAny(tagBox, in: tags)
                && line(through: rect) == nil
                && averageOverlapY(under: tagBox, layout: layout) == nil
                && candleOverlapY(under: rect.insetBy(dx: -2, dy: -2), bars: bars, frame: frame) == nil
        }
        /// Whether the line from the candle to this place strikes out no date.
        func isReached(_ rect: CGRect) -> Bool {
            guard !words.isEmpty else { return true }
            let endX: CGFloat = (rect.minX <= anchor.x && anchor.x <= rect.maxX)
                ? anchor.x
                : anchor.x + (rect.midX < anchor.x ? -22 : 22)
            let endY: CGFloat
            if rect.minY == wanted.minY {
                endY = anchor.y
            } else if endX == anchor.x {
                endY = rect.midY > anchor.y ? rect.minY - 2 : rect.maxY + 2
            } else {
                endY = rect.midY
            }
            return !leader(from: anchor, to: CGPoint(x: endX, y: endY), runsThrough: words)
        }

        let mirrored = CGRect(x: 2 * anchor.x - wanted.maxX, y: wanted.minY, width: wanted.width, height: wanted.height)
        let sides = [wanted, mirrored].filter { plotRect.minX <= $0.minX && $0.maxX <= plotRect.maxX }
        var fallback: CGRect?

        // 1. Exact resting side (`wanted`, then opposite side `mirrored`): return immediately when free and reached (`A158`).
        for side in sides where isFree(side) {
            if isReached(side) { return side }
            if fallback == nil { fallback = side }
        }

        let centeredX = ChartMath.clamp(anchor.x - wanted.width * 0.5, plotRect.minX + 2, max(plotRect.minX + 2, plotRect.maxX - wanted.width - 2))
        let centered = CGRect(
            x: centeredX,
            y: isLow ? anchor.y + 4.0 : anchor.y - wanted.height - 4.0,
            width: wanted.width,
            height: wanted.height
        )
        let allColumns = sides + [centered].filter { col in
            plotRect.minX <= col.minX && col.maxX <= plotRect.maxX && !sides.contains(where: { abs($0.minX - col.minX) < 4 })
        }
        let maxShift = max(70.0, plotRect.height * 0.45)

        func shifted(from start: CGRect, moveDown: Bool) -> CGRect? {
            var rect = start
            var clearedPlotTag = false
            for _ in 0..<14 {
                let tagBox = rect.insetBy(dx: -3, dy: -2)
                var tagMinY = CGFloat.greatestFiniteMagnitude
                var tagMaxY = -CGFloat.greatestFiniteMagnitude
                var hitTag = false
                for existing in tags where existing.frame.intersects(tagBox) {
                    hitTag = true
                    if existing.category == .plotLineTag { clearedPlotTag = true }
                    if existing.frame.minY < tagMinY { tagMinY = existing.frame.minY }
                    if existing.frame.maxY > tagMaxY { tagMaxY = existing.frame.maxY }
                }
                let avgHit = averageOverlapY(under: tagBox, layout: layout)
                let candleHit = candleOverlapY(under: rect.insetBy(dx: -2, dy: -2), bars: bars, frame: frame)
                if hitTag || avgHit != nil || candleHit != nil {
                    if moveDown {
                        let y1 = hitTag ? tagMaxY : -CGFloat.greatestFiniteMagnitude
                        let y2 = avgHit?.maxY ?? -CGFloat.greatestFiniteMagnitude
                        let y3 = candleHit?.maxY ?? -CGFloat.greatestFiniteMagnitude
                        rect.origin.y = max(y1, max(y2, y3)) + 3.0
                    } else {
                        let y1 = hitTag ? tagMinY : CGFloat.greatestFiniteMagnitude
                        let y2 = avgHit?.minY ?? CGFloat.greatestFiniteMagnitude
                        let y3 = candleHit?.minY ?? CGFloat.greatestFiniteMagnitude
                        rect.origin.y = min(y1, min(y2, y3)) - rect.height - 3.0
                    }
                } else if let y = line(through: rect) {
                    rect.origin.y = moveDown ? y + 1.0 : y - rect.height - 1.0
                } else {
                    break
                }
            }
            let limit = clearedPlotTag ? maxShift : 70.0
            return isInside(rect) && abs(rect.midY - start.midY) <= limit && isFree(rect) ? rect : nil
        }

        // 2. Outward first (below and lower for a low; above and higher for a high) across all candidate columns.
        for col in allColumns {
            if let p = shifted(from: col, moveDown: isLow) {
                if isReached(p) { return p }
                if fallback == nil { fallback = p }
            }
        }
        // 3. Inward fallback (above and higher for a low; below and lower for a high), clearing candles and averages completely.
        for col in allColumns {
            let start = CGRect(
                x: col.minX,
                y: isLow ? anchor.y - col.height - 3.0 : anchor.y + 3.0,
                width: col.width,
                height: col.height
            )
            if let p = shifted(from: start, moveDown: !isLow) {
                if isReached(p) { return p }
                if fallback == nil { fallback = p }
            }
        }
        return fallback
    }

    /// Vertical span `(minY, maxY)` of moving-average segments overlapping `rect`, inspecting only the local bars under `rect`
    /// with zero heap allocations (`A158`).
    private static func averageOverlapY(under rect: CGRect, layout: ChartResolvedLayout) -> (minY: CGFloat, maxY: CGFloat)? {
        let frame = layout.frame
        guard !layout.averages.isEmpty, frame.fromIndex < frame.toIndex else { return nil }
        let start = max(frame.fromIndex, frame.barIndex(atX: Double(rect.minX)) - 1)
        let end = min(frame.toIndex - 1, frame.barIndex(atX: Double(rect.maxX)) + 1)
        guard start <= end else { return nil }
        var hitMinY = CGFloat.greatestFiniteMagnitude
        var hitMaxY = -CGFloat.greatestFiniteMagnitude
        for curve in layout.averages {
            for n in start...end where curve.values.indices.contains(n + 1) {
                guard let from = curve.values[n], let to = curve.values[n + 1] else { continue }
                let left = ChartMath.cg(frame.x(forBarAt: n))
                let right = ChartMath.cg(frame.x(forBarAt: n + 1))
                guard right >= rect.minX, left <= rect.maxX else { continue }
                let y0 = ChartMath.cg(frame.y(forPrice: from))
                let y1 = ChartMath.cg(frame.y(forPrice: to))
                let segMinY = min(y0, y1)
                let segMaxY = max(y0, y1)
                guard segMaxY >= rect.minY, segMinY <= rect.maxY else { continue }
                if segMinY < hitMinY { hitMinY = segMinY }
                if segMaxY > hitMaxY { hitMaxY = segMaxY }
            }
        }
        return hitMinY <= hitMaxY ? (hitMinY, hitMaxY) : nil
    }

    /// Vertical span `(minY, maxY)` of visible candles (full wick `high...low`, enclosing body) overlapping `rect`,
    /// inspecting only the local bars under `rect` so moving frames incur negligible overhead (`A153`).
    private static func candleOverlapY(under rect: CGRect, bars: [Bar], frame: ChartFrame) -> (minY: CGFloat, maxY: CGFloat)? {
        guard frame.visibleCount > 0, frame.fromIndex <= frame.toIndex else { return nil }
        let pad = max(2.0, frame.barWidth * 0.5 + 1.0)
        let first = max(frame.fromIndex, frame.barIndex(atX: Double(rect.minX) - pad) - 1)
        let last = min(frame.toIndex, frame.barIndex(atX: Double(rect.maxX) + pad) + 1)
        guard first <= last else { return nil }
        let halfW = max(0.75, ChartMath.cg(frame.barWidth) * 0.5)
        var hitMinY = CGFloat.greatestFiniteMagnitude
        var hitMaxY = -CGFloat.greatestFiniteMagnitude
        for index in first...last where bars.indices.contains(index) {
            let cx = ChartMath.cg(frame.x(forBarAt: index))
            guard cx + halfW >= rect.minX, cx - halfW <= rect.maxX else { continue }
            let bar = bars[index]
            let topY = ChartMath.cg(frame.y(forPrice: bar.high))
            let botY = ChartMath.cg(frame.y(forPrice: bar.low))
            guard botY >= rect.minY, topY <= rect.maxY else { continue }
            if topY < hitMinY { hitMinY = topY }
            if botY > hitMaxY { hitMaxY = botY }
        }
        return hitMinY <= hitMaxY ? (hitMinY, hitMaxY) : nil
    }

    private static func leader(from start: CGPoint, to end: CGPoint, runsThrough words: [ChartPlacedTag]) -> Bool {
        words.contains { word in
            (0...22).contains { step in
                let part = CGFloat(step) / 22
                return word.frame.insetBy(dx: -1, dy: -1).contains(CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
            }
        }
    }

    private static func intersectsAny(_ candidate: CGRect, in placed: [ChartPlacedTag]) -> Bool {
        for existing in placed where existing.frame.intersects(candidate) {
            return true
        }
        return false
    }

    /// Outer vertical stroke extent outside `pillRect` (4 pt for selected focus ring, 1 pt for outer border ring, 0 for solid draft pills).
    private static func tagOuterVerticalMargin(for line: ChartTaggedLine) -> Double {
        if line.isSelected {
            return 4.0
        }
        switch line.tone {
        case .draftEntry, .draftStop, .draftTrigger, .draftTarget:
            return 0.0
        case .averageCost, .buyOrder, .sellOrder, .alert, .draftPegged, .neutral, .lastPrice:
            return 1.0
        }
    }

    private static func lineTagPriority(_ line: ChartTaggedLine) -> Int {
        if line.isSelected {
            return 100
        }
        switch line.tone {
        case .draftEntry, .draftStop, .draftTrigger, .draftTarget, .draftPegged:
            return 50
        case .buyOrder, .sellOrder:
            return 40
        case .alert:
            return 30
        case .averageCost:
            return 20
        case .lastPrice, .neutral:
            return 10
        }
    }

    private static func mapPeekRailTone(_ tone: ChartLineTone) -> PeekRailTone {
        switch tone {
        case .lastPrice:
            return .last
        case .buyOrder, .draftTarget:
            return .up
        case .sellOrder, .draftStop, .draftTrigger:
            return .down
        case .alert:
            return .warn
        case .averageCost:
            return .avg
        case .draftEntry, .draftPegged, .neutral:
            return .plain
        }
    }

    private static func solveVariablePitch(
        sortedTargets: [Double],
        pitches: [Double],
        minFirst: Double,
        maxLast: Double
    ) -> [Double] {
        let n = sortedTargets.count
        guard n > 0 else { return [] }
        var offsets = Array(repeating: 0.0, count: n)
        for i in 1..<n {
            offsets[i] = offsets[i - 1] + pitches[i - 1]
        }
        let zLower = minFirst
        let zUpper = max(zLower, maxLast - offsets[n - 1])

        var sums: [Double] = []
        var counts: [Int] = []
        for k in 0..<n {
            sums.append(sortedTargets[k] - offsets[k])
            counts.append(1)
            while sums.count >= 2 {
                let last = sums.count - 1
                if sums[last - 1] / Double(counts[last - 1]) > sums[last] / Double(counts[last]) {
                    let s = sums.removeLast()
                    let c = counts.removeLast()
                    sums[last - 1] += s
                    counts[last - 1] += c
                } else {
                    break
                }
            }
        }

        var result = Array(repeating: 0.0, count: n)
        var cursor = 0
        for b in 0..<sums.count {
            let zMean = min(max(sums[b] / Double(counts[b]), zLower), zUpper)
            for _ in 0..<counts[b] {
                result[cursor] = zMean + offsets[cursor]
                cursor += 1
            }
        }
        return result
    }

    private static func colorForPeekTone(_ tone: PeekRailTone, theme: KeelTheme) -> NSColor {
        switch tone {
        case .last:
            return theme.accent
        case .up:
            return theme.riseFill
        case .down:
            return theme.fallFill
        case .warn:
            return theme.warningFill
        case .avg, .plain:
            return theme.muted
        }
    }
}
