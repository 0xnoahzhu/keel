import Foundation

/// One-dimensional label and level de-collision engine for chart price lines, timeline markers, and the Peek 24 pt leader rail (`CHART-KIT-SPEC.md`, `PANEL.md` §2 & §W.4).
public enum LevelSpreader: Sendable {
    /// Generic 1D Pool-Adjacent-Violators (isotonic least-squares) de-collision (`KC.spread`).
    ///
    /// Returns positions in the exact order of `positions`, separated by at least `minGap` (or sharing `bounds` evenly when `(n - 1) * minGap` exceeds `bounds`), minimizing squared displacement from the original coordinates.
    public static func spread(
        _ positions: [Double],
        minGap: Double,
        bounds: ClosedRange<Double>? = nil
    ) -> [Double] {
        let n = positions.count
        guard n > 0 else { return [] }

        let sanitized: [Double] = positions.map { $0.isFinite ? $0 : 0.0 }
        let lo = bounds?.lowerBound.isFinite == true ? bounds?.lowerBound : nil
        let hi = bounds?.upperBound.isFinite == true ? bounds?.upperBound : nil

        if n == 1 {
            var single = sanitized[0]
            if let lo { single = max(lo, single) }
            if let hi { single = min(hi, single) }
            return [single]
        }

        let sortedIndices = (0..<n).sorted { lhs, rhs in
            if sanitized[lhs] != sanitized[rhs] {
                return sanitized[lhs] < sanitized[rhs]
            }
            return lhs < rhs
        }

        var gap = max(0.0, minGap.isFinite ? minGap : 0.0)
        if let lo, let hi {
            let span = max(0.0, hi - lo)
            if gap * Double(n - 1) > span {
                gap = span / Double(n - 1)
            }
        }

        let pitches = Array(repeating: gap, count: max(0, n - 1))
        let sortedTargets = sortedIndices.map { sanitized[$0] }
        let solvedSorted = solveVariablePitchPAVA(
            sortedTargets: sortedTargets,
            pitches: pitches,
            minFirst: lo,
            maxLast: hi
        )

        var output = Array(repeating: 0.0, count: n)
        for (rank, originalIndex) in sortedIndices.enumerated() {
            output[originalIndex] = solvedSorted[rank]
        }
        return output
    }

    /// De-collides pre-sorted target coordinates with per-gap minimum pitches `rawPitches` (`count == sortedTargets.count - 1`)
    /// inside `bounds` (`A164` Point 6).
    ///
    /// When `anchoredRank` is provided and total required pitches fit inside `bounds`, the anchored item keeps its target
    /// position (clamped only as needed so items above and below still fit inside `bounds`), while neighbors spread away by
    /// their exact pitches via the same Pool-Adjacent-Violators rule.
    public static func spreadVariablePitch(
        sortedTargets: [Double],
        pitches rawPitches: [Double],
        bounds: ClosedRange<Double>? = nil,
        anchoredRank: Int? = nil
    ) -> [Double] {
        let n = sortedTargets.count
        guard n > 0 else { return [] }

        let targets = sortedTargets.map { $0.isFinite ? $0 : 0.0 }
        let lo = bounds?.lowerBound.isFinite == true ? bounds?.lowerBound : nil
        let hi = bounds?.upperBound.isFinite == true ? bounds?.upperBound : nil

        if n == 1 {
            var single = targets[0]
            if let lo { single = max(lo, single) }
            if let hi { single = min(hi, single) }
            return [single]
        }

        var pitches = (0..<(n - 1)).map { idx in
            let p = idx < rawPitches.count ? rawPitches[idx] : 0.0
            return max(0.0, p.isFinite ? p : 0.0)
        }
        let totalRequired = pitches.reduce(0.0, +)
        var scaled = false
        if let lo, let hi {
            let span = max(0.0, hi - lo)
            if totalRequired > span, totalRequired > 1e-9 {
                let scale = span / totalRequired
                pitches = pitches.map { $0 * scale }
                scaled = true
            }
        }

        if !scaled, let anchor = anchoredRank, (0..<n).contains(anchor) {
            let needBefore = (0..<anchor).reduce(0.0) { $0 + pitches[$1] }
            let needAfter = (anchor..<(n - 1)).reduce(0.0) { $0 + pitches[$1] }
            var anchorY = targets[anchor]
            if let lo { anchorY = max(anchorY, lo + needBefore) }
            if let hi { anchorY = min(anchorY, hi - needAfter) }

            var result = Array(repeating: 0.0, count: n)
            result[anchor] = anchorY
            if anchor > 0 {
                let before = solveVariablePitchPAVA(
                    sortedTargets: Array(targets[0..<anchor]),
                    pitches: Array(pitches[0..<(anchor - 1)]),
                    minFirst: lo,
                    maxLast: anchorY - pitches[anchor - 1]
                )
                for i in 0..<anchor {
                    result[i] = before[i]
                }
            }
            if anchor + 1 < n {
                let after = solveVariablePitchPAVA(
                    sortedTargets: Array(targets[(anchor + 1)..<n]),
                    pitches: Array(pitches[(anchor + 1)..<(n - 1)]),
                    minFirst: anchorY + pitches[anchor],
                    maxLast: hi
                )
                for i in 0..<after.count {
                    result[anchor + 1 + i] = after[i]
                }
            }
            return result
        }

        return solveVariablePitchPAVA(
            sortedTargets: targets,
            pitches: pitches,
            minFirst: lo,
            maxLast: hi
        )
    }

    /// De-collides horizontal chart price lines (`average cost`, `working orders`, `alerts`, `draft entry/stop/target`) inside `frame.plot` (`KC.levels`).
    public static func spreadChartLevels(
        in frame: ChartFrame,
        items: [ChartPriceLevel],
        minGap: Double = 20.0,
        bounds: ClosedRange<Double>? = nil
    ) -> [PlacedChartPriceLevel] {
        guard !items.isEmpty else { return [] }
        let plotTop = frame.plot.minY
        let plotBottom = frame.plot.maxY
        let gap = max(0.0, minGap.isFinite ? minGap : 20.0)

        let rawYs: [Double] = items.map { item in
            let price = item.price.isFinite ? item.price : frame.minPrice
            return frame.y(forPrice: price)
        }

        let resolvedBounds: ClosedRange<Double>
        if let bounds {
            let bLo = min(bounds.lowerBound, bounds.upperBound)
            let bHi = max(bounds.lowerBound, bounds.upperBound)
            resolvedBounds = bLo...bHi
        } else {
            let lo = min(plotTop + gap / 2.0, (plotTop + plotBottom) / 2.0)
            let hi = max(lo, plotBottom - gap / 2.0)
            resolvedBounds = lo...hi
        }

        let spreadYs = spread(rawYs, minGap: gap, bounds: resolvedBounds)
        return items.enumerated().map { index, item in
            let trueY = rawYs[index]
            let clampedY = ChartGeometry.round1(min(max(trueY, plotTop), plotBottom))
            let labelY = ChartGeometry.round1(spreadYs[index])
            let off: LevelOffRange?
            if trueY < plotTop - 0.05 {
                off = .above
            } else if trueY > plotBottom + 0.05 {
                off = .below
            } else {
                off = nil
            }
            return PlacedChartPriceLevel(
                level: item,
                y: clampedY,
                labelY: labelY,
                offRange: off
            )
        }
    }

    /// De-collides Peek preview panel rail entries along the 24 pt leader corridor (`PANEL.md` §2 region 4a & §W.4).
    ///
    /// - Enforces at least `36 pt` top-to-top pitch (`31 pt` height + `5 pt` gap for 2-line entries, `46 pt` height + `5 pt` gap = `51 pt` pitch after 3-line entries).
    /// - Sorts entries top-to-bottom by descending price (ties preserve input order so two levels at one price share a line and stack cleanly).
    /// - Generates a smooth 24 pt horizontal-tangent cubic Bézier leader from `plotMaxX` (`320`) to `knotX` (`344`).
    public static func layoutPeekRail(
        entries: [PeekRailLevel],
        in frame: ChartFrame,
        geometry: PeekStageGeometry = .standard
    ) -> PeekRailLayout {
        guard !entries.isEmpty else {
            return PeekRailLayout(
                geometry: geometry,
                entries: [],
                isCapacityExceeded: false
            )
        }

        let plotTop = geometry.plot.minY
        let plotBottom = geometry.plot.maxY

        // Sort highest price first (smallest Y first); ties keep original order.
        let orderedIndices = entries.indices.sorted { lhs, rhs in
            let lp = entries[lhs].price.isFinite ? entries[lhs].price : -Double.greatestFiniteMagnitude
            let rp = entries[rhs].price.isFinite ? entries[rhs].price : -Double.greatestFiniteMagnitude
            if lp != rp {
                return lp > rp
            }
            return lhs < rhs
        }

        let orderedLevels = orderedIndices.map { entries[$0] }
        let heights: [Double] = orderedLevels.map { level in
            level.hasThirdLine ? geometry.threeLineEntryHeight : geometry.twoLineEntryHeight
        }
        let lineYs: [Double] = orderedLevels.map { level in
            let rawY = frame.y(forPrice: level.price.isFinite ? level.price : frame.minPrice)
            return min(max(rawY, plotTop), plotBottom)
        }

        // Desired top aligns the knot (line 1 center, +knotOffsetFromTop) with the price line's Y.
        let desiredTops: [Double] = lineYs.map { $0 - geometry.knotOffsetFromEntryTop }

        let baseGap = max(0.0, geometry.minEntryGap)
        let basePitches: [Double] = (0..<(orderedLevels.count - 1)).map { idx in
            max(geometry.minEntryPitch, heights[idx] + baseGap)
        }

        let lastHeight = heights[heights.count - 1]
        let requiredHeight = basePitches.reduce(0.0, +) + lastHeight
        let availableHeight = max(0.0, geometry.railMaxBottom - geometry.railMinTop)
        let isCapacityExceeded = requiredHeight > availableHeight + 1e-6

        // Enforce the 36 pt minimum pitch invariant strictly. When capacity is exceeded (> 6 two-line entries or > 5 with a three-line entry, PANEL.md W.4), anchor the bottom at railMaxBottom and let excess entries overflow above railMinTop as documented.
        let minFirstTop: Double? = isCapacityExceeded ? nil : geometry.railMinTop
        let maxLastTop: Double = geometry.railMaxBottom - lastHeight

        let solvedTops = pushedDown(desiredTops, pitches: basePitches, minFirst: minFirstTop, maxLast: maxLastTop)

        let controlMidX = ChartGeometry.round1((geometry.leaderStartX + geometry.knotX) / 2.0)
        let startX = ChartGeometry.round1(geometry.leaderStartX)
        let endX = ChartGeometry.round1(geometry.knotX)

        let placed: [PlacedPeekRailEntry] = orderedLevels.enumerated().map { rank, level in
            let top = ChartGeometry.round1(solvedTops[rank])
            let height = heights[rank]
            let bottom = ChartGeometry.round1(top + height)
            let lineY = ChartGeometry.round1(lineYs[rank])
            let knotY = ChartGeometry.round1(min(max(top + geometry.knotOffsetFromEntryTop, top), bottom))
            let leaderPath = "M\(ChartGeometry.svgNumber(startX)) \(ChartGeometry.svgNumber(lineY))C\(ChartGeometry.svgNumber(controlMidX)) \(ChartGeometry.svgNumber(lineY)),\(ChartGeometry.svgNumber(controlMidX)) \(ChartGeometry.svgNumber(knotY)),\(ChartGeometry.svgNumber(endX)) \(ChartGeometry.svgNumber(knotY))"
            let line1Count = level.label.count + 1 + level.priceText.count
            let isTextTruncated =
                line1Count > geometry.maxLine1Characters
                || level.line2.count > geometry.maxDetailLineCharacters
                || (level.line3?.count ?? 0) > geometry.maxDetailLineCharacters

            return PlacedPeekRailEntry(
                level: level,
                rank: rank,
                lineY: lineY,
                top: top,
                height: height,
                bottom: bottom,
                knotX: endX,
                knotY: knotY,
                leaderWidth: ChartGeometry.round1(endX - startX),
                leaderPath: leaderPath,
                exceedsCharacterBudget: isTextTruncated
            )
        }

        return PeekRailLayout(
            geometry: geometry,
            entries: placed,
            isCapacityExceeded: isCapacityExceeded
        )
    }

    /// De-collides variable-width horizontal tags along an axis (such as Peek marker tags and vertical-line tags, `PANEL.md` §W.4).
    ///
    /// Tags keep at least `minGap` points between adjacent edges while staying inside `minX...maxX`, flagging any tag displaced from its anchor so a bent stem/elbow can be drawn.
    public static func spreadHorizontalTags(
        _ tags: [HorizontalAxisTag],
        minGap: Double = 4.0,
        minX: Double = 0.0,
        maxX: Double = 320.0
    ) -> [PlacedHorizontalAxisTag] {
        let n = tags.count
        guard n > 0 else { return [] }

        let cleanMinX = minX.isFinite ? minX : 0.0
        let cleanMaxX = maxX.isFinite ? maxX : 320.0
        let loX = min(cleanMinX, cleanMaxX)
        let hiX = max(cleanMinX, cleanMaxX)
        let gap = max(0.0, minGap.isFinite ? minGap : 4.0)
        let sortedIndices = tags.indices.sorted { lhs, rhs in
            if tags[lhs].anchorX != tags[rhs].anchorX {
                return tags[lhs].anchorX < tags[rhs].anchorX
            }
            return lhs < rhs
        }

        let sortedTags = sortedIndices.map { tags[$0] }
        let widths = sortedTags.map { max(0.0, $0.width.isFinite ? $0.width : 0.0) }
        let desiredLefts = zip(sortedTags, widths).map { tag, w in
            (tag.anchorX.isFinite ? tag.anchorX : loX) - w / 2.0
        }
        let pitches: [Double] = (0..<(n - 1)).map { idx in
            widths[idx] + gap
        }

        let lastWidth = widths[n - 1]
        let totalRequired = pitches.reduce(0.0, +) + lastWidth
        let available = max(0.0, hiX - loX)
        let effectivePitches: [Double]
        if totalRequired > available, n > 1 {
            let scale = max(0.0, available - lastWidth) / max(1e-9, pitches.reduce(0.0, +))
            effectivePitches = pitches.map { $0 * scale }
        } else {
            effectivePitches = pitches
        }

        let solvedLefts = solveVariablePitchPAVA(
            sortedTargets: desiredLefts,
            pitches: effectivePitches,
            minFirst: loX,
            maxLast: max(loX, hiX - lastWidth)
        )

        var output = Array<PlacedHorizontalAxisTag?>(repeating: nil, count: n)
        for (rank, originalIndex) in sortedIndices.enumerated() {
            let tag = sortedTags[rank]
            let w = widths[rank]
            let left = ChartGeometry.round1(solvedLefts[rank])
            let centerX = ChartGeometry.round1(left + w / 2.0)
            let isBent = abs(centerX - tag.anchorX) > 0.5
            output[originalIndex] = PlacedHorizontalAxisTag(
                id: tag.id,
                label: tag.label,
                anchorX: ChartGeometry.round1(tag.anchorX),
                leftX: left,
                centerX: centerX,
                rightX: ChartGeometry.round1(left + w),
                width: ChartGeometry.round1(w),
                needsBentStem: isBent
            )
        }
        return output.compactMap { $0 }
    }

    /// The tops of the rail: the upper entry stays at its price and pushes the ones below it down; only the lower edge pushes back up.
    private static func pushedDown(_ wanted: [Double], pitches: [Double], minFirst: Double?, maxLast: Double) -> [Double] {
        var tops = wanted
        for index in tops.indices {
            let least = index == 0 ? minFirst : tops[index - 1] + pitches[index - 1]
            if let least { tops[index] = max(tops[index], least) }
        }
        for index in tops.indices.reversed() {
            tops[index] = min(tops[index], index == tops.count - 1 ? maxLast : tops[index + 1] - pitches[index])
        }
        return tops
    }

    // MARK: - Variable-Pitch Pool Adjacent Violators (PAVA)

    /// Solves `min sum_k (x_k - target_k)^2` subject to `x_{k+1} - x_k >= pitches[k]`, `x_0 >= minFirst`, `x_{n-1} <= maxLast`.
    internal static func solveVariablePitchPAVA(
        sortedTargets: [Double],
        pitches: [Double],
        minFirst: Double?,
        maxLast: Double?
    ) -> [Double] {
        let n = sortedTargets.count
        guard n > 0 else { return [] }

        var cumulativeOffsets = Array(repeating: 0.0, count: n)
        for i in 1..<n {
            cumulativeOffsets[i] = cumulativeOffsets[i - 1] + pitches[i - 1]
        }

        // Transform z_k = x_k - cumulativeOffsets[k], targetZ_k = target_k - cumulativeOffsets[k]
        // Constraints become z_0 <= z_1 <= ... <= z_{n-1} within [zLower, zUpper].
        let zLower = minFirst
        let zUpper = maxLast.map { $0 - cumulativeOffsets[n - 1] }

        var blockSums: [Double] = []
        var blockCounts: [Int] = []
        blockSums.reserveCapacity(n)
        blockCounts.reserveCapacity(n)

        for k in 0..<n {
            let zTarget = sortedTargets[k] - cumulativeOffsets[k]
            blockSums.append(zTarget)
            blockCounts.append(1)

            while blockSums.count >= 2 {
                let lastIdx = blockSums.count - 1
                let prevMean = blockSums[lastIdx - 1] / Double(blockCounts[lastIdx - 1])
                let currMean = blockSums[lastIdx] / Double(blockCounts[lastIdx])
                if prevMean > currMean {
                    let mergedSum = blockSums[lastIdx - 1] + blockSums[lastIdx]
                    let mergedCount = blockCounts[lastIdx - 1] + blockCounts[lastIdx]
                    blockSums.removeLast()
                    blockCounts.removeLast()
                    blockSums[lastIdx - 1] = mergedSum
                    blockCounts[lastIdx - 1] = mergedCount
                } else {
                    break
                }
            }
        }

        var result = Array(repeating: 0.0, count: n)
        var cursor = 0
        for b in 0..<blockSums.count {
            var zMean = blockSums[b] / Double(blockCounts[b])
            if let zUpper {
                zMean = min(zMean, zUpper)
            }
            if let zLower {
                zMean = max(zMean, zLower)
            }
            for _ in 0..<blockCounts[b] {
                result[cursor] = zMean + cumulativeOffsets[cursor]
                cursor += 1
            }
        }
        return result
    }
}

// MARK: - Chart & Peek Rail Level Value Types

/// Direction when a price level lies outside the visible plot Y range.
public enum LevelOffRange: String, Sendable, Hashable, Codable {
    case above
    case below
}

/// Semantic kind of a horizontal chart price line.
public enum ChartPriceLevelKind: String, Sendable, Hashable, Codable, CaseIterable {
    case averageCost
    case order
    case alert
    case draft
    case last
    case mark
}

/// Input descriptor for a horizontal price line on a price chart (`KC.levels`).
public struct ChartPriceLevel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let price: Double
    public let label: String
    public let kind: ChartPriceLevelKind
    public let isDraggable: Bool

    public init(
        id: String,
        price: Double,
        label: String = "",
        kind: ChartPriceLevelKind = .mark,
        isDraggable: Bool = false
    ) {
        self.id = id
        self.price = price
        self.label = label
        self.kind = kind
        self.isDraggable = isDraggable
    }
}

/// Output descriptor of a horizontal price line with its clamped plot `y` and non-overlapping `labelY`.
public struct PlacedChartPriceLevel: Sendable, Hashable, Codable, Identifiable {
    public let level: ChartPriceLevel
    public let y: Double
    public let labelY: Double
    public let offRange: LevelOffRange?

    public init(
        level: ChartPriceLevel,
        y: Double,
        labelY: Double,
        offRange: LevelOffRange?
    ) {
        self.level = level
        self.y = y
        self.labelY = labelY
        self.offRange = offRange
    }

    public var id: String { level.id }
    public var price: Double { level.price }
    public var label: String { level.label }
}

/// Semantic tone of a Peek preview panel rail entry (`PANEL.md` §2 & §W.4).
public enum PeekRailTone: String, Sendable, Hashable, Codable, CaseIterable {
    case last
    case up
    case down
    case warn
    case avg
    case plain
}

/// Input level for the Peek preview panel's right-hand leader rail (`PANEL.md` §W.4).
public struct PeekRailLevel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let price: Double
    public let priceText: String
    public let tone: PeekRailTone
    public let label: String
    public let line2: String
    public let line3: String?
    public let line3Tone: PeekRailTone?
    public let iconName: String?
    public let isLegendFromEnd: Bool

    public init(
        id: String,
        price: Double,
        priceText: String? = nil,
        tone: PeekRailTone = .plain,
        label: String,
        line2: String = "",
        line3: String? = nil,
        line3Tone: PeekRailTone? = nil,
        iconName: String? = nil,
        isLegendFromEnd: Bool = false
    ) {
        self.id = id
        self.price = price
        self.priceText = priceText ?? KeelFormat.price(price)
        self.tone = tone
        self.label = label
        self.line2 = line2
        let trimmedL3 = line3?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.line3 = (trimmedL3?.isEmpty == false) ? trimmedL3 : nil
        self.line3Tone = line3Tone
        self.iconName = iconName
        self.isLegendFromEnd = isLegendFromEnd
    }

    public var hasThirdLine: Bool {
        line3 != nil
    }
}

/// Fixed coordinate dimensions of the Peek preview panel stage (`PANEL.md` §2 region 4a & §W.4).
public struct PeekStageGeometry: Sendable, Hashable, Codable {
    /// Canonical 488 × 232 pt Peek Overview stage (`plot` 320 × 178 at y 26..204, 24 pt leader corridor 320..344, 138 pt rail 350..488, 36 pt minimum pitch).
    public static let standard = PeekStageGeometry()

    public let stageWidth: Double
    public let stageHeight: Double
    public let plot: ChartBox
    public let leaderStartX: Double
    public let knotX: Double
    public let railTextMinX: Double
    public let railTextMaxX: Double
    public let railMinTop: Double
    public let railMaxBottom: Double
    public let twoLineEntryHeight: Double
    public let threeLineEntryHeight: Double
    public let minEntryGap: Double
    public let minEntryPitch: Double
    public let knotOffsetFromEntryTop: Double
    public let maxLine1Characters: Int
    public let maxDetailLineCharacters: Int

    public init(
        stageWidth: Double = 488.0,
        stageHeight: Double = 232.0,
        plot: ChartBox = ChartBox(x: 0.0, y: 26.0, width: 320.0, height: 178.0),
        leaderWidth: Double = 24.0,
        railTextGapFromKnot: Double = 6.0,
        railMinTop: Double = 0.0,
        railBottomMargin: Double = 4.0,
        twoLineEntryHeight: Double = 31.0,
        threeLineEntryHeight: Double = 46.0,
        minEntryGap: Double = 5.0,
        minEntryPitch: Double = 36.0,
        knotOffsetFromEntryTop: Double = 10.0,
        maxLine1Characters: Int = 22,
        maxDetailLineCharacters: Int = 24
    ) {
        self.stageWidth = stageWidth
        self.stageHeight = stageHeight
        self.plot = plot
        self.leaderStartX = plot.maxX
        self.knotX = plot.maxX + leaderWidth
        self.railTextMinX = self.knotX + railTextGapFromKnot
        self.railTextMaxX = stageWidth
        self.railMinTop = railMinTop
        self.railMaxBottom = stageHeight - railBottomMargin
        self.twoLineEntryHeight = twoLineEntryHeight
        self.threeLineEntryHeight = threeLineEntryHeight
        self.minEntryGap = minEntryGap
        self.minEntryPitch = minEntryPitch
        self.knotOffsetFromEntryTop = knotOffsetFromEntryTop
        self.maxLine1Characters = maxLine1Characters
        self.maxDetailLineCharacters = maxDetailLineCharacters
    }

    public var leaderCorridorWidth: Double {
        knotX - leaderStartX
    }

    public var railWidth: Double {
        railTextMaxX - railTextMinX
    }
}

/// De-collided Peek rail entry paired with its 24 pt curved leader geometry (`PANEL.md` §W.4).
public struct PlacedPeekRailEntry: Sendable, Hashable, Codable, Identifiable {
    public let level: PeekRailLevel
    public let rank: Int
    public let lineY: Double
    public let top: Double
    public let height: Double
    public let bottom: Double
    public let knotX: Double
    public let knotY: Double
    public let leaderWidth: Double
    public let leaderPath: String
    public let exceedsCharacterBudget: Bool

    public init(
        level: PeekRailLevel,
        rank: Int,
        lineY: Double,
        top: Double,
        height: Double,
        bottom: Double,
        knotX: Double,
        knotY: Double,
        leaderWidth: Double,
        leaderPath: String,
        exceedsCharacterBudget: Bool
    ) {
        self.level = level
        self.rank = rank
        self.lineY = lineY
        self.top = top
        self.height = height
        self.bottom = bottom
        self.knotX = knotX
        self.knotY = knotY
        self.leaderWidth = leaderWidth
        self.leaderPath = leaderPath
        self.exceedsCharacterBudget = exceedsCharacterBudget
    }

    public var id: String { level.id }
}

/// Full layout result of the Peek preview panel's right-hand leader rail.
public struct PeekRailLayout: Sendable, Hashable, Codable {
    public let geometry: PeekStageGeometry
    public let entries: [PlacedPeekRailEntry]
    public let isCapacityExceeded: Bool

    public init(
        geometry: PeekStageGeometry,
        entries: [PlacedPeekRailEntry],
        isCapacityExceeded: Bool
    ) {
        self.geometry = geometry
        self.entries = entries
        self.isCapacityExceeded = isCapacityExceeded
    }
}

/// Variable-width horizontal tag input for time-axis markers or vertical payoff lines (`PANEL.md` §W.4).
public struct HorizontalAxisTag: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let anchorX: Double
    public let width: Double

    public init(
        id: String,
        label: String,
        anchorX: Double,
        width: Double? = nil,
        isFigures: Bool = false
    ) {
        self.id = id
        self.label = label
        self.anchorX = anchorX
        self.width = width ?? Self.estimatedWidth(for: label, isFigures: isFigures)
    }

    /// Deterministic glyph-width table for 11 pt tags: SF Pro Text when `isFigures == false` (`PANEL.md` §2 & §W.4 `QP.textW`),
    /// or Menlo (`0.602 * 11 pt` per ASCII glyph) when `isFigures == true` (`A153`).
    public static func estimatedWidth(for text: String, horizontalPadding: Double = 12.0, isFigures: Bool = false) -> Double {
        if isFigures {
            var total = horizontalPadding
            for scalar in text.unicodeScalars {
                total += scalar.isASCII ? 11.0 * 0.602 : 11.0
            }
            return ChartGeometry.round1(total)
        }
        var total = horizontalPadding
        for scalar in text.unicodeScalars {
            switch scalar {
            case "0"..."9", "T", "+", "\u{2212}", "\u{00D7}", "\u{00B1}", "$", "#":
                total += 7.0
            case "i", "j":
                total += 2.8
            case "l":
                total += 2.9
            case "I":
                total += 3.0
            case " ":
                total += 3.1
            case ".", ",", ":", ";", "\u{00B7}", "'", "\u{2019}":
                total += 3.3
            case "/", "|":
                total += 3.4
            case "!":
                total += 3.5
            case "f":
                total += 4.0
            case "t":
                total += 4.1
            case "(", ")", "[", "]":
                total += 4.3
            case "r":
                total += 4.4
            case "-":
                total += 5.3
            case "s", "?":
                total += 5.7
            case "x":
                total += 5.8
            case "J", "k", "v", "y", "z":
                total += 6.0
            case "a":
                total += 6.1
            case "c":
                total += 6.2
            case "L":
                total += 6.3
            case "F", "e":
                total += 6.4
            case "h", "n", "u":
                total += 6.5
            case "E", "o":
                total += 6.6
            case "b", "d", "g", "p", "q":
                total += 6.8
            case "P", "S":
                total += 7.1
            case "B", "K", "R", "Y", "Z":
                total += 7.3
            case "A", "V", "X":
                total += 7.5
            case "C", "&":
                total += 7.9
            case "D":
                total += 8.1
            case "H", "N", "U":
                total += 8.2
            case "G":
                total += 8.3
            case "\u{25B2}", "\u{25BC}":
                total += 8.5
            case "O", "Q", "w":
                total += 8.6
            case "\u{2026}", "\u{2014}":
                total += 8.9
            case "m":
                total += 9.6
            case "M":
                total += 9.7
            case "%", "@":
                total += 10.2
            case "W":
                total += 10.7
            default:
                total += 6.5
            }
        }
        return ChartGeometry.round1(total)
    }
}

/// Placed horizontal axis tag after 1D edge-to-edge de-collision.
public struct PlacedHorizontalAxisTag: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let anchorX: Double
    public let leftX: Double
    public let centerX: Double
    public let rightX: Double
    public let width: Double
    public let needsBentStem: Bool

    public init(
        id: String,
        label: String,
        anchorX: Double,
        leftX: Double,
        centerX: Double,
        rightX: Double,
        width: Double,
        needsBentStem: Bool
    ) {
        self.id = id
        self.label = label
        self.anchorX = anchorX
        self.leftX = leftX
        self.centerX = centerX
        self.rightX = rightX
        self.width = width
        self.needsBentStem = needsBentStem
    }
}
