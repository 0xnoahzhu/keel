import Foundation

/// Chart measurement tool modes (`design/kit/app/guide/chart.md`: Ruler, Price Range, Time Range).
public enum MeasureKind: String, Sendable, Hashable, Codable, CaseIterable {
    case ruler
    case priceRange
    case timeRange

    public var title: String {
        switch self {
        case .ruler: return "Ruler"
        case .priceRange: return "Price Range"
        case .timeRange: return "Time Range"
        }
    }
}

/// Evaluated distance, percentage, bar count, and duration of a drag measurement on a chart.
public struct ChartMeasurement: Sendable, Hashable, Codable {
    public let kind: MeasureKind
    public let startBarIndex: Int
    public let endBarIndex: Int
    public let startPrice: Double
    public let endPrice: Double
    public let priceChange: Double
    public let priceChangePercent: Double
    public let barSpan: Int
    public let durationSeconds: Int
    public let durationLabel: String
    public let summaryLines: [String]

    public init(
        kind: MeasureKind,
        startBarIndex: Int,
        endBarIndex: Int,
        startPrice: Double,
        endPrice: Double,
        priceChange: Double,
        priceChangePercent: Double,
        barSpan: Int,
        durationSeconds: Int,
        durationLabel: String,
        summaryLines: [String]
    ) {
        self.kind = kind
        self.startBarIndex = startBarIndex
        self.endBarIndex = endBarIndex
        self.startPrice = startPrice
        self.endPrice = endPrice
        self.priceChange = priceChange
        self.priceChangePercent = priceChangePercent
        self.barSpan = barSpan
        self.durationSeconds = durationSeconds
        self.durationLabel = durationLabel
        self.summaryLines = summaryLines
    }
}

/// Chart technical pattern kinds (`design/kit/app/guide/chart.md` & `design/mockup-src/app/parts/chart.js`).
public enum PatternKind: String, Sendable, Hashable, Codable, CaseIterable {
    case triangle = "tri"
    case wedge = "wedge"
    case channel = "chan"
    case elliottWave3 = "ew3"
    case elliottWave5 = "ew5"
    case elliottWave8 = "ew8"
    case headAndShoulders = "hs"
    case doubleTop = "dt"
    case doubleBottom = "db"

    public var title: String {
        switch self {
        case .triangle: return "Triangle"
        case .wedge: return "Wedge"
        case .channel: return "Channel"
        case .elliottWave3: return "Elliott Wave 3"
        case .elliottWave5: return "Elliott Wave 5"
        case .elliottWave8: return "Elliott Wave 8"
        case .headAndShoulders: return "Head and Shoulders"
        case .doubleTop: return "Double Top"
        case .doubleBottom: return "Double Bottom"
        }
    }
}

/// Pivot point detected on a bar range for Elliott Wave, Head and Shoulders, or Double Top/Bottom patterns.
public struct PatternPivot: Sendable, Hashable, Codable {
    public let barIndex: Int
    public let price: Double
    public let isHigh: Bool
    public let label: String

    public init(
        barIndex: Int,
        price: Double,
        isHigh: Bool,
        label: String = ""
    ) {
        self.barIndex = barIndex
        self.price = price
        self.isHigh = isHigh
        self.label = label
    }
}

/// Trendline segment connecting two `(barIndex, price)` anchors (used for Triangle, Wedge, Channel, Neckline, and Target projection).
public struct PatternLineSegment: Sendable, Hashable, Codable {
    public let startBarIndex: Int
    public let startPrice: Double
    public let endBarIndex: Int
    public let endPrice: Double
    public let isDashed: Bool

    public init(
        startBarIndex: Int,
        startPrice: Double,
        endBarIndex: Int,
        endPrice: Double,
        isDashed: Bool = false
    ) {
        self.startBarIndex = startBarIndex
        self.startPrice = startPrice
        self.endBarIndex = endBarIndex
        self.endPrice = endPrice
        self.isDashed = isDashed
    }

    public var slopePerBar: Double {
        let dx = endBarIndex - startBarIndex
        guard dx != 0 else { return 0.0 }
        return (endPrice - startPrice) / Double(dx)
    }
}

/// Single plain-English rule check for a detected pattern (e.g. `"Wave 3 is not the shortest: yes"`).
public struct PatternRuleCheck: Sendable, Hashable, Codable {
    public let rule: String
    public let passed: Bool

    public init(rule: String, passed: Bool) {
        self.rule = rule
        self.passed = passed
    }

    /// Verbatim UI display line (`"<rule>: yes"` or `"<rule>: no"`).
    public var formatted: String {
        "\(rule): \(passed ? "yes" : "no")"
    }
}

/// Full geometric and rule-validation result for a chart pattern over `bars[from...to]`.
public struct PatternAnalysis: Sendable, Hashable, Codable {
    public let kind: PatternKind
    public let title: String
    public let fromIndex: Int
    public let toIndex: Int
    public let isSufficientSpan: Bool
    public let isUpward: Bool
    public let pivots: [PatternPivot]
    public let lines: [PatternLineSegment]
    public let necklinePrice: Double?
    public let targetPrice: Double?
    public let ruleChecks: [PatternRuleCheck]
    public let guidanceMessage: String?

    public init(
        kind: PatternKind,
        title: String,
        fromIndex: Int,
        toIndex: Int,
        isSufficientSpan: Bool,
        isUpward: Bool,
        pivots: [PatternPivot],
        lines: [PatternLineSegment],
        necklinePrice: Double? = nil,
        targetPrice: Double? = nil,
        ruleChecks: [PatternRuleCheck] = [],
        guidanceMessage: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.isSufficientSpan = isSufficientSpan
        self.isUpward = isUpward
        self.pivots = pivots
        self.lines = lines
        self.necklinePrice = necklinePrice
        self.targetPrice = targetPrice
        self.ruleChecks = ruleChecks
        self.guidanceMessage = guidanceMessage
    }

    /// True when the bar span was sufficient (`>= 6` bars) and every rule check for `kind` passed.
    public var allRulesPassed: Bool {
        isSufficientSpan && !ruleChecks.isEmpty && ruleChecks.allSatisfy(\.passed)
    }

    /// Plain-English display lines matching the chart overlay card (`guidanceMessage` when too short, else formatted rule checks).
    public var displayRules: [String] {
        if let guidanceMessage {
            return [guidanceMessage]
        }
        return ruleChecks.map(\.formatted)
    }
}

/// Framework-free chart Measure (`Ruler`, `Price Range`, `Time Range`) and Pattern (`Triangle`, `Wedge`, `Channel`, `Elliott 3/5/8`, `Head and Shoulders`, `Double Top/Bottom`) analyzer (`chart.md`).
public enum PatternDetector: Sendable {
    /// Minimum bar-index span (`to - from >= 6`) required to evaluate a multi-pivot pattern (`chart.js`).
    public static let minimumPatternBarSpan: Int = 6
    /// Verbatim guidance prompt shown when a drag spans fewer than 6 bar steps.
    public static let insufficientSpanMessage = "Drag across more bars to find a pattern."

    /// Evaluates a `Ruler`, `Price Range`, or `Time Range` drag measurement across `bars`.
    public static func measure(
        kind: MeasureKind,
        bars: [Bar],
        from startBarIndex: Int,
        startPrice: Double? = nil,
        to endBarIndex: Int,
        endPrice: Double? = nil,
        interval: BarInterval? = nil,
        decimals: Int = 2
    ) -> ChartMeasurement {
        let clampedStart: Int
        let clampedEnd: Int
        if bars.isEmpty {
            clampedStart = max(0, startBarIndex)
            clampedEnd = max(0, endBarIndex)
        } else {
            clampedStart = min(max(0, startBarIndex), bars.count - 1)
            clampedEnd = min(max(0, endBarIndex), bars.count - 1)
        }

        let p0 = startPrice ?? (bars.indices.contains(clampedStart) ? bars[clampedStart].close : 0.0)
        let p1 = endPrice ?? (bars.indices.contains(clampedEnd) ? bars[clampedEnd].close : 0.0)
        let cleanP0 = p0.isFinite ? p0 : 0.0
        let cleanP1 = p1.isFinite ? p1 : 0.0

        let delta = cleanP1 - cleanP0
        let pct = abs(cleanP0) > 1e-12 ? (delta / cleanP0) * 100.0 : 0.0
        let barSpan = abs(clampedEnd - clampedStart)

        let resolvedInterval = interval ?? (bars.first?.interval ?? .minute5)
        let perBarSeconds = secondsPerBar(for: resolvedInterval)
        let totalSeconds = barSpan * perBarSeconds
        let durationText = formatDuration(seconds: totalSeconds)

        let clampedDecimals = max(0, min(8, decimals))
        var lines: [String] = []
        if kind != .timeRange {
            let sign = delta >= 0 ? KeelFormat.plusSign : KeelFormat.minusSign
            let absPrice = KeelFormat.decimal(abs(delta), decimals: clampedDecimals)
            let absPct = KeelFormat.decimal(abs(pct), decimals: 2)
            lines.append("\(sign)\(absPrice) (\(sign)\(absPct)%)")
        }
        if kind != .priceRange {
            lines.append("\(barSpan) bars \u{00B7} \(durationText)")
        }

        return ChartMeasurement(
            kind: kind,
            startBarIndex: clampedStart,
            endBarIndex: clampedEnd,
            startPrice: cleanP0,
            endPrice: cleanP1,
            priceChange: delta,
            priceChangePercent: pct,
            barSpan: barSpan,
            durationSeconds: totalSeconds,
            durationLabel: durationText,
            summaryLines: lines
        )
    }

    /// Analyzes `kind` across `bars[from...to]`, returning pivots, trendlines, neckline/target levels, and plain-English rule checks.
    public static func analyze(
        kind: PatternKind,
        bars: [Bar],
        from: Int,
        to: Int
    ) -> PatternAnalysis {
        analyze(
            kind: kind,
            bars: bars,
            from: from,
            to: to,
            startPrice: nil,
            endPrice: nil
        )
    }

    /// Overload of `analyze(kind:bars:from:to:)` accepting explicit drag start/end prices (so upward vs downward Elliott Wave orientation can follow cursor prices when provided).
    public static func analyze(
        kind: PatternKind,
        bars: [Bar],
        from: Int,
        to: Int,
        startPrice: Double?,
        endPrice: Double?
    ) -> PatternAnalysis {
        guard !bars.isEmpty else {
            return PatternAnalysis(
                kind: kind,
                title: kind.title,
                fromIndex: 0,
                toIndex: 0,
                isSufficientSpan: false,
                isUpward: true,
                pivots: [],
                lines: [],
                guidanceMessage: insufficientSpanMessage
            )
        }

        let i0 = max(0, min(from, to, bars.count - 1))
        let i1 = min(bars.count - 1, max(0, from, to))
        let chronologicalStartPrice: Double
        let chronologicalEndPrice: Double
        if from <= to {
            chronologicalStartPrice = startPrice ?? bars[i0].close
            chronologicalEndPrice = endPrice ?? bars[i1].close
        } else {
            chronologicalStartPrice = endPrice ?? bars[i0].close
            chronologicalEndPrice = startPrice ?? bars[i1].close
        }
        let isUpward = chronologicalEndPrice >= chronologicalStartPrice

        guard i1 - i0 >= minimumPatternBarSpan else {
            return PatternAnalysis(
                kind: kind,
                title: kind.title,
                fromIndex: i0,
                toIndex: i1,
                isSufficientSpan: false,
                isUpward: isUpward,
                pivots: [],
                lines: [],
                guidanceMessage: insufficientSpanMessage
            )
        }

        switch kind {
        case .elliottWave3, .elliottWave5, .elliottWave8:
            return analyzeElliottWave(
                kind: kind,
                bars: bars,
                i0: i0,
                i1: i1,
                isUpward: isUpward
            )
        case .headAndShoulders, .doubleTop, .doubleBottom:
            return analyzeReversalPattern(
                kind: kind,
                bars: bars,
                i0: i0,
                i1: i1
            )
        case .triangle, .wedge, .channel:
            return analyzeChannelFamily(
                kind: kind,
                bars: bars,
                i0: i0,
                i1: i1,
                isUpward: isUpward
            )
        }
    }

    // MARK: - Private Pattern Builders

    private static func analyzeElliottWave(
        kind: PatternKind,
        bars: [Bar],
        i0: Int,
        i1: Int,
        isUpward: Bool
    ) -> PatternAnalysis {
        let waveCount: Int
        let labels: [String]
        switch kind {
        case .elliottWave3:
            waveCount = 3
            labels = ["", "A", "B", "C"]
        case .elliottWave5:
            waveCount = 5
            labels = ["", "1", "2", "3", "4", "5"]
        default:
            waveCount = 8
            labels = ["", "1", "2", "3", "4", "5", "A", "B", "C"]
        }

        let rawPivots = alternatingPivots(
            bars: bars,
            i0: i0,
            i1: i1,
            segments: waveCount,
            startWithLow: isUpward
        )
        let labeledPivots = rawPivots.enumerated().map { idx, p in
            PatternPivot(
                barIndex: p.barIndex,
                price: p.price,
                isHigh: p.isHigh,
                label: idx < labels.count ? labels[idx] : ""
            )
        }

        let segments = zip(labeledPivots.dropLast(), labeledPivots.dropFirst()).map { a, b in
            PatternLineSegment(
                startBarIndex: a.barIndex,
                startPrice: a.price,
                endBarIndex: b.barIndex,
                endPrice: b.price,
                isDashed: false
            )
        }

        let sign = isUpward ? 1.0 : -1.0
        func waveLength(_ k: Int) -> Double {
            abs(labeledPivots[k].price - labeledPivots[k - 1].price)
        }

        var checks: [PatternRuleCheck] = []
        if waveCount == 3 {
            checks.append(
                PatternRuleCheck(
                    rule: "Wave B does not pass the start of wave A",
                    passed: sign * (labeledPivots[2].price - labeledPivots[0].price) > 0
                )
            )
            checks.append(
                PatternRuleCheck(
                    rule: "Wave C goes past the end of wave A",
                    passed: sign * (labeledPivots[3].price - labeledPivots[1].price) > 0
                )
            )
        } else {
            checks.append(
                PatternRuleCheck(
                    rule: "Wave 2 stays above the start of wave 1",
                    passed: sign * (labeledPivots[2].price - labeledPivots[0].price) > 0
                )
            )
            checks.append(
                PatternRuleCheck(
                    rule: "Wave 3 is not the shortest",
                    passed: !(waveLength(3) < waveLength(1) && waveLength(3) < waveLength(5))
                )
            )
            checks.append(
                PatternRuleCheck(
                    rule: "Wave 4 stays out of wave 1",
                    passed: sign * (labeledPivots[4].price - labeledPivots[1].price) > 0
                )
            )
            if waveCount == 8 {
                checks.append(
                    PatternRuleCheck(
                        rule: "Waves A to C retrace part of waves 1 to 5",
                        passed: sign * (labeledPivots[5].price - labeledPivots[8].price) > 0
                            && sign * (labeledPivots[8].price - labeledPivots[0].price) > 0
                    )
                )
            }
        }

        return PatternAnalysis(
            kind: kind,
            title: kind.title,
            fromIndex: i0,
            toIndex: i1,
            isSufficientSpan: true,
            isUpward: isUpward,
            pivots: labeledPivots,
            lines: segments,
            ruleChecks: checks
        )
    }

    private static func analyzeReversalPattern(
        kind: PatternKind,
        bars: [Bar],
        i0: Int,
        i1: Int
    ) -> PatternAnalysis {
        let isTop = (kind != .doubleBottom)
        let segmentCount = (kind == .headAndShoulders) ? 6 : 4
        let rawPivots = alternatingPivots(
            bars: bars,
            i0: i0,
            i1: i1,
            segments: segmentCount,
            startWithLow: isTop
        )

        let labeledPivots = rawPivots.enumerated().map { idx, p -> PatternPivot in
            let label: String
            if kind == .headAndShoulders {
                switch idx {
                case 1, 5: label = "S"
                case 3: label = "H"
                default: label = ""
                }
            } else {
                switch idx {
                case 1: label = "1"
                case 3: label = "2"
                default: label = ""
                }
            }
            return PatternPivot(barIndex: p.barIndex, price: p.price, isHigh: p.isHigh, label: label)
        }

        let neckline: Double
        let peak: Double
        if kind == .headAndShoulders {
            neckline = (labeledPivots[2].price + labeledPivots[4].price) / 2.0
            peak = labeledPivots[3].price
        } else {
            neckline = labeledPivots[2].price
            peak = (labeledPivots[1].price + labeledPivots[3].price) / 2.0
        }
        let target = neckline - (peak - neckline)

        var segments = zip(labeledPivots.dropLast(), labeledPivots.dropFirst()).map { a, b in
            PatternLineSegment(
                startBarIndex: a.barIndex,
                startPrice: a.price,
                endBarIndex: b.barIndex,
                endPrice: b.price,
                isDashed: false
            )
        }
        let lastIdx = labeledPivots[labeledPivots.count - 1].barIndex
        segments.append(
            PatternLineSegment(
                startBarIndex: labeledPivots[1].barIndex,
                startPrice: neckline,
                endBarIndex: lastIdx,
                endPrice: neckline,
                isDashed: true
            )
        )
        segments.append(
            PatternLineSegment(
                startBarIndex: lastIdx,
                startPrice: target,
                endBarIndex: lastIdx,
                endPrice: target,
                isDashed: true
            )
        )

        let sign = isTop ? 1.0 : -1.0
        var checks: [PatternRuleCheck] = []
        if kind == .headAndShoulders {
            let headBeyond = sign * (labeledPivots[3].price - labeledPivots[1].price) > 0
                && sign * (labeledPivots[3].price - labeledPivots[5].price) > 0
            let shouldersAligned = abs(labeledPivots[1].price) > 1e-9
                && abs(labeledPivots[1].price - labeledPivots[5].price) / abs(labeledPivots[1].price) < 0.05
            checks.append(PatternRuleCheck(rule: "The head is beyond both shoulders", passed: headBeyond))
            checks.append(PatternRuleCheck(rule: "The shoulders are within 5% of each other", passed: shouldersAligned))
        } else {
            let noun = isTop ? "peaks" : "troughs"
            let aligned = abs(labeledPivots[1].price) > 1e-9
                && abs(labeledPivots[1].price - labeledPivots[3].price) / abs(labeledPivots[1].price) < 0.03
            checks.append(PatternRuleCheck(rule: "The two \(noun) are within 3% of each other", passed: aligned))
        }

        return PatternAnalysis(
            kind: kind,
            title: kind.title,
            fromIndex: i0,
            toIndex: i1,
            isSufficientSpan: true,
            isUpward: isTop,
            pivots: labeledPivots,
            lines: segments,
            necklinePrice: neckline,
            targetPrice: target,
            ruleChecks: checks
        )
    }

    private static func analyzeChannelFamily(
        kind: PatternKind,
        bars: [Bar],
        i0: Int,
        i1: Int,
        isUpward: Bool
    ) -> PatternAnalysis {
        let mid = Int((Double(i0 + i1) / 2.0).rounded())
        let secondStart = min(i1, mid + 1)

        let h1 = extremePivot(bars: bars, from: i0, to: mid, wantHigh: true, label: "H1")
        let h2 = extremePivot(bars: bars, from: secondStart, to: i1, wantHigh: true, label: "H2")
        let l1 = extremePivot(bars: bars, from: i0, to: mid, wantHigh: false, label: "L1")
        let l2 = extremePivot(bars: bars, from: secondStart, to: i1, wantHigh: false, label: "L2")

        let slopeUpper = (h2.price - h1.price) / Double(max(1, h2.barIndex - h1.barIndex))
        let slopeLower = (l2.price - l1.price) / Double(max(1, l2.barIndex - l1.barIndex))

        let upperStart = h1.price + slopeUpper * Double(i0 - h1.barIndex)
        let upperEnd = h1.price + slopeUpper * Double(i1 - h1.barIndex)
        let lowerStart = l1.price + slopeLower * Double(i0 - l1.barIndex)
        let lowerEnd = l1.price + slopeLower * Double(i1 - l1.barIndex)

        let upperLine = PatternLineSegment(
            startBarIndex: i0,
            startPrice: upperStart,
            endBarIndex: i1,
            endPrice: upperEnd,
            isDashed: false
        )
        let lowerLine = PatternLineSegment(
            startBarIndex: i0,
            startPrice: lowerStart,
            endBarIndex: i1,
            endPrice: lowerEnd,
            isDashed: false
        )

        var checks: [PatternRuleCheck] = []
        switch kind {
        case .triangle:
            checks.append(
                PatternRuleCheck(
                    rule: "The lines converge",
                    passed: slopeUpper < slopeLower
                )
            )
        case .wedge:
            let sameSlopeSign = slopeUpper * slopeLower > 0
            checks.append(
                PatternRuleCheck(
                    rule: "Both lines slope the same way",
                    passed: sameSlopeSign
                )
            )
            checks.append(
                PatternRuleCheck(
                    rule: "The lines converge",
                    passed: sameSlopeSign && slopeUpper < slopeLower
                )
            )
        case .channel:
            let maxAbsSlope = max(abs(slopeUpper), abs(slopeLower), 1e-9)
            checks.append(
                PatternRuleCheck(
                    rule: "The lines are parallel within 25%",
                    passed: abs(slopeUpper - slopeLower) <= 0.25 * maxAbsSlope
                )
            )
        default:
            break
        }

        return PatternAnalysis(
            kind: kind,
            title: kind.title,
            fromIndex: i0,
            toIndex: i1,
            isSufficientSpan: true,
            isUpward: isUpward,
            pivots: [h1, l1, h2, l2],
            lines: [upperLine, lowerLine],
            ruleChecks: checks
        )
    }

    private static func alternatingPivots(
        bars: [Bar],
        i0: Int,
        i1: Int,
        segments: Int,
        startWithLow: Bool
    ) -> [PatternPivot] {
        let len = max(1, i1 - i0)
        let halfWindow = len / segments / 2
        var result: [PatternPivot] = []
        result.reserveCapacity(segments + 1)

        for k in 0...segments {
            let at = i0 + Int((Double(len * k) / Double(segments)).rounded())
            let lo = max(i0, at - halfWindow)
            let hi = min(i1, at + halfWindow)
            let wantHigh = (k % 2 == 1) == startWithLow
            var best = at
            for j in lo...hi {
                if wantHigh {
                    if bars[j].high > bars[best].high {
                        best = j
                    }
                } else {
                    if bars[j].low < bars[best].low {
                        best = j
                    }
                }
            }
            result.append(
                PatternPivot(
                    barIndex: best,
                    price: wantHigh ? bars[best].high : bars[best].low,
                    isHigh: wantHigh
                )
            )
        }
        return result
    }

    private static func extremePivot(
        bars: [Bar],
        from: Int,
        to: Int,
        wantHigh: Bool,
        label: String
    ) -> PatternPivot {
        var best = from
        for j in from...to {
            if wantHigh {
                if bars[j].high > bars[best].high { best = j }
            } else {
                if bars[j].low < bars[best].low { best = j }
            }
        }
        return PatternPivot(
            barIndex: best,
            price: wantHigh ? bars[best].high : bars[best].low,
            isHigh: wantHigh,
            label: label
        )
    }

    private static func secondsPerBar(for interval: BarInterval) -> Int {
        if let seconds = interval.durationSeconds {
            return seconds
        }
        switch interval {
        case .day1:
            return 86_400
        case .week1:
            return 7 * 86_400
        case .month1:
            return 30 * 86_400
        case .quarter1:
            return 91 * 86_400
        case .year1:
            return 365 * 86_400
        default:
            return 300
        }
    }

    private static func formatDuration(seconds: Int) -> String {
        guard seconds > 0 else { return "0m" }
        if seconds < 60 {
            return "\(seconds)s"
        }
        let minutes = seconds / 60
        let remSeconds = seconds % 60
        if minutes < 60 && remSeconds != 0 {
            let paddedSec = remSeconds < 10 ? "0\(remSeconds)" : "\(remSeconds)"
            return "\(minutes)m \(paddedSec)s"
        }
        if minutes >= 1_440 {
            let days = Int((Double(minutes) / 1_440.0).rounded())
            return "\(days)d"
        }
        if minutes >= 60 {
            let hours = minutes / 60
            let rem = minutes % 60
            let padded = rem < 10 ? "0\(rem)" : "\(rem)"
            return "\(hours)h \(padded)m"
        }
        return "\(minutes)m"
    }
}
