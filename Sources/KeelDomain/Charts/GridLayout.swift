import Foundation

/// Single positioned cell in the 1–16 multi-chart `Charts` grid (`CHART-KIT-SPEC.md`, `design/kit/app/guide/grid.md`).
public struct CellRect: Sendable, Hashable, Codable {
    public let index: Int
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let row: Int
    public let col: Int
    public let isFocused: Bool

    public init(
        index: Int,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        row: Int,
        col: Int,
        isFocused: Bool = false
    ) {
        self.index = index
        self.x = x
        self.y = y
        self.width = max(0.0, width)
        self.height = max(0.0, height)
        self.row = row
        self.col = col
        self.isFocused = isFocused
    }

    /// Shorthand width matching `CHART-KIT-SPEC.md` `w`.
    public var w: Double { width }
    /// Shorthand height matching `CHART-KIT-SPEC.md` `h`.
    public var h: Double { height }
    /// Shorthand focus flag matching `CHART-KIT-SPEC.md` `focus`.
    public var focus: Bool { isFocused }
    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var centerX: Double { x + width / 2.0 }
    public var centerY: Double { y + height / 2.0 }

    public var box: ChartBox {
        ChartBox(x: x, y: y, width: width, height: height)
    }

    /// Display mode recommended by `grid.md`: `1...4` tiles and any Lens-focused tile use full/tile candles; larger grids use mini lines.
    public func usesDetailedTile(totalCount: Int) -> Bool {
        totalCount <= 4 || isFocused
    }
}

/// Cardinal navigation direction for walking multi-chart grid tiles with arrow keys (`grid.md`).
public enum GridNavigationDirection: String, Sendable, Hashable, Codable, CaseIterable {
    case left
    case right
    case up
    case down
}

/// Display-only tile ordering modes on the `Charts` page (`grid.md`: orders tiles only, never mutates the underlying watchlist set).
public enum GridArrangeMode: String, Sendable, Hashable, Codable, CaseIterable {
    case myOrder = "list"
    case byChange = "chg"
    case nearestToAlert = "alert"
    case positionSize = "size"

    public var label: String {
        switch self {
        case .myOrder: return "My Order"
        case .byChange: return "By Change"
        case .nearestToAlert: return "Nearest to an Alert"
        case .positionSize: return "Position Size"
        }
    }
}

/// Multi-chart 1–16 grid tiler, Lens magnifier, arrow-key neighbor resolver, and display-order arranger (`CHART-KIT-SPEC.md`, `grid.md`).
public enum GridLayout: Sendable {
    /// Maximum symbols displayed simultaneously in a single `Charts` set (`grid.md`).
    public static let maxTilesPerSet: Int = 16
    /// Standard default pixel gap between grid tiles (`CHART-KIT-SPEC.md`).
    public static let defaultGap: Double = 8.0
    /// Standard default Lens magnification factor (`CHART-KIT-SPEC.md`).
    public static let defaultLensFactor: Double = 1.9
    /// Charts-page interactive hover Lens factor (`grid.md`).
    public static let chartsPageLensFactor: Double = 2.2

    /// Returns `(columns, rows)` for `count` charts:
    /// `1..3 -> (n, 1)`, `4 -> (2, 2)`, `5..6 -> (3, 2)`, `7..9 -> (3, 3)`, `10..12 -> (4, 3)`, `13..16 -> (4, 4)`.
    public static func shape(forCount count: Int) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (0, 0) }
        let cols: Int
        switch count {
        case 1...3:
            cols = count
        case 4:
            cols = 2
        case 5...9:
            cols = 3
        case 10...16:
            cols = 4
        default:
            cols = Int(ceil(Double(count).squareRoot()))
        }
        let rows = (count + cols - 1) / cols
        return (cols, rows)
    }

    /// Computes non-overlapping grid cells filling `box`, widening cells in an incomplete final row and optionally enlarging `lensFocus` by `lensFactor`.
    public static func cells(
        count: Int,
        box: ChartBox,
        gap: Double = defaultGap,
        lensFocus: Int? = nil,
        lensFactor: Double = defaultLensFactor
    ) -> [CellRect] {
        guard count > 0 else { return [] }
        let cleanBox = box.sanitized
        let cleanGap = max(0.0, gap.isFinite ? gap : defaultGap)
        let (cols, rows) = shape(forCount: count)
        guard cols > 0, rows > 0 else { return [] }

        func rowItemCount(_ row: Int) -> Int {
            row == rows - 1 ? (count - row * cols) : cols
        }

        let validFocus: Int?
        if let lensFocus, (0..<count).contains(lensFocus) {
            validFocus = lensFocus
        } else {
            validFocus = nil
        }

        let focusRow = validFocus.map { $0 / cols } ?? -1
        let focusCol = validFocus.map { $0 - focusRow * cols } ?? -1
        let cleanFactor = lensFactor.isFinite ? lensFactor : defaultLensFactor

        let effectiveGapY: Double = (rows > 1 && cleanBox.height < cleanGap * Double(rows - 1))
            ? (cleanBox.height / Double(rows - 1))
            : cleanGap
        let yTracks = splitTracks(
            weights: trackWeights(trackCount: rows, focusedTrack: focusRow, factor: cleanFactor),
            origin: cleanBox.y,
            total: cleanBox.height,
            gap: effectiveGapY
        )

        var output: [CellRect] = []
        output.reserveCapacity(count)

        var cellIndex = 0
        for r in 0..<rows {
            let k = rowItemCount(r)
            let effectiveGapX: Double = (k > 1 && cleanBox.width < cleanGap * Double(k - 1))
                ? (cleanBox.width / Double(k - 1))
                : cleanGap
            let focusedColForRow = (focusRow >= 0 && k == rowItemCount(focusRow)) ? focusCol : -1
            let xTracks = splitTracks(
                weights: trackWeights(trackCount: k, focusedTrack: focusedColForRow, factor: cleanFactor),
                origin: cleanBox.x,
                total: cleanBox.width,
                gap: effectiveGapX
            )

            for c in 0..<k {
                output.append(
                    CellRect(
                        index: cellIndex,
                        x: xTracks[c].start,
                        y: yTracks[r].start,
                        width: xTracks[c].size,
                        height: yTracks[r].size,
                        row: r,
                        col: c,
                        isFocused: (r == focusRow && c == focusCol)
                    )
                )
                cellIndex += 1
            }
        }

        return output
    }

    /// Finds the nearest neighboring cell index in `direction` for arrow-key selection or pinned-Lens walking (`grid.js` `near`).
    public static func neighbor(
        in cells: [CellRect],
        from index: Int,
        direction: GridNavigationDirection
    ) -> Int? {
        guard cells.indices.contains(index) else { return nil }
        let current = cells[index]
        let cx = current.centerX
        let cy = current.centerY

        var bestIndex: Int?
        var bestDistanceSquared = Double.greatestFiniteMagnitude

        for (candidateIndex, candidate) in cells.enumerated() where candidateIndex != index {
            let dx = candidate.centerX - cx
            let dy = candidate.centerY - cy
            let yBand = (current.height + candidate.height) / 2.0
            let xBand = (current.width + candidate.width) / 2.0

            let matchesDirection: Bool
            switch direction {
            case .left:
                matchesDirection = dx < -1.0 && abs(dy) < yBand
            case .right:
                matchesDirection = dx > 1.0 && abs(dy) < yBand
            case .up:
                matchesDirection = dy < -1.0 && abs(dx) < xBand
            case .down:
                matchesDirection = dy > 1.0 && abs(dx) < xBand
            }

            guard matchesDirection else { continue }
            let distSq = dx * dx + dy * dy
            if distSq < bestDistanceSquared {
                bestDistanceSquared = distSq
                bestIndex = candidateIndex
            }
        }

        return bestIndex
    }

    /// Orders symbols for display in the `Charts` grid without mutating the underlying `Watchlist` (`grid.md`).
    public static func arrange(
        symbols: [String],
        mode: GridArrangeMode,
        quotesBySymbol: [String: Quote] = [:],
        activeAlertLevelsBySymbol: [String: [Double]] = [:],
        positionMarketValueBySymbol: [String: Double] = [:]
    ) -> [String] {
        switch mode {
        case .myOrder:
            return symbols
        case .byChange:
            return symbols.enumerated().sorted { lhs, rhs in
                let rawL = quotesBySymbol[lhs.element]?.changePercent
                let rawR = quotesBySymbol[rhs.element]?.changePercent
                let lChg = (rawL?.isFinite == true ? rawL : nil) ?? -Double.greatestFiniteMagnitude
                let rChg = (rawR?.isFinite == true ? rawR : nil) ?? -Double.greatestFiniteMagnitude
                if lChg != rChg {
                    return lChg > rChg
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        case .nearestToAlert:
            func minAlertDistance(_ symbol: String) -> Double {
                guard let last = quotesBySymbol[symbol]?.referencePrice, last.isFinite, last > 0,
                      let levels = activeAlertLevelsBySymbol[symbol] else {
                    return Double.greatestFiniteMagnitude
                }
                let validDistances = levels
                    .filter { $0.isFinite && $0 > 0 }
                    .map { abs($0 / last - 1.0) }
                    .filter(\.isFinite)
                return validDistances.min() ?? Double.greatestFiniteMagnitude
            }
            return symbols.enumerated().sorted { lhs, rhs in
                let ld = minAlertDistance(lhs.element)
                let rd = minAlertDistance(rhs.element)
                if ld != rd {
                    return ld < rd
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        case .positionSize:
            func cleanPositionSize(_ symbol: String) -> Double {
                guard let raw = positionMarketValueBySymbol[symbol], raw.isFinite else {
                    return 0.0
                }
                return abs(raw)
            }
            return symbols.enumerated().sorted { lhs, rhs in
                let lv = cleanPositionSize(lhs.element)
                let rv = cleanPositionSize(rhs.element)
                if lv != rv {
                    return lv > rv
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    // MARK: - Private Track Helpers

    private static func trackWeights(
        trackCount: Int,
        focusedTrack: Int,
        factor: Double
    ) -> [Double] {
        guard trackCount > 0 else { return [] }
        let big: Double
        if focusedTrack >= 0 && focusedTrack < trackCount && trackCount > 1 {
            big = min(max(factor, 1.0), Double(trackCount + 1) / 2.0)
        } else {
            big = 1.0
        }
        let other = trackCount > 1 ? (Double(trackCount) - big) / Double(trackCount - 1) : 1.0
        return (0..<trackCount).map { idx in
            (idx == focusedTrack || trackCount == 1) ? big : other
        }
    }

    private static func splitTracks(
        weights: [Double],
        origin: Double,
        total: Double,
        gap: Double
    ) -> [(start: Double, size: Double)] {
        let k = weights.count
        guard k > 0 else { return [] }

        let weightSum = weights.reduce(0.0, +)
        let denom = weightSum > 0 ? weightSum : 1.0
        let free = max(0.0, total - gap * Double(k - 1))
        let snapWholePixels = isExactInteger(origin) && isExactInteger(total) && isExactInteger(gap)

        var end = -gap
        var used = 0.0
        var tracks: [(start: Double, size: Double)] = []
        tracks.reserveCapacity(k)

        for i in 0..<k {
            let a = end + gap
            used += (weights[i] / denom) * free
            if i == k - 1 {
                end = max(a, total)
            } else {
                let rawEnd = used + Double(i) * gap
                end = snapWholePixels ? rawEnd.rounded() : rawEnd
            }
            tracks.append((start: origin + a, size: max(0.0, end - a)))
        }
        return tracks
    }

    private static func isExactInteger(_ value: Double) -> Bool {
        value.isFinite && value.rounded() == value
    }
}
