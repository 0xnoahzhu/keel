import Foundation
import KeelDomain
import KeelStorage

// MARK: - Charts Grid Intervals, Sync Moment, Set-Tab Drag, & Pop-Out State

/// Candle interval used by the `Charts` multi-chart grid and its tiles, backed directly by `ChartIntervalCatalog` (`A186`).
/// Legacy serialized names (`"1D"`, `"1W"`, `"1M"`) remain readable and normalize to the catalog's canonical id (`"D"`, `"W"`, `"M"`).
public struct ChartsGridInterval: RawRepresentable, Sendable, Hashable, Codable, Identifiable, CaseIterable {
    public let rawValue: String

    public var id: String { rawValue }

    public static let day1 = ChartsGridInterval(catalogId: "D")
    public static let week1 = ChartsGridInterval(catalogId: "W")
    public static let month1 = ChartsGridInterval(catalogId: "M")
    public static let quarter1 = ChartsGridInterval(catalogId: "Q")
    public static let year1 = ChartsGridInterval(catalogId: "Y")
    public static let minute1 = ChartsGridInterval(catalogId: "1m")
    public static let minute5 = ChartsGridInterval(catalogId: "5m")
    public static let minute15 = ChartsGridInterval(catalogId: "15m")
    public static let minute30 = ChartsGridInterval(catalogId: "30m")
    public static let hour1 = ChartsGridInterval(catalogId: "1h")
    public static let hour4 = ChartsGridInterval(catalogId: "4h")

    /// The 5 rapid-switch intervals shown in the `Charts` bar (`CHART-BAR.md` §4): `D 1m 5m 15m 1h`.
    public static let toolbarIntervals: [ChartsGridInterval] = [.day1, .minute1, .minute5, .minute15, .hour1]

    /// The 11 candle intervals offered in the single-button menu of a tile, popped-out window, or order chart (`A186`):
    /// `D W M Q Y 1m 5m 15m 30m 1h 4h`.
    public static let tileMenuIntervals: [ChartsGridInterval] = [
        .day1, .week1, .month1, .quarter1, .year1,
        .minute1, .minute5, .minute15, .minute30, .hour1, .hour4
    ]

    /// Every candle interval from `ChartIntervalCatalog` (no second list).
    public static var allCases: [ChartsGridInterval] {
        ChartIntervalCatalog.all.map { ChartsGridInterval(catalogId: $0.id) }
    }

    private init(catalogId: String) {
        self.rawValue = catalogId
    }

    public init?(rawValue: String) {
        guard let canonical = ChartIntervalCatalog.canonicalIntervalId(for: rawValue) else { return nil }
        self.rawValue = canonical
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = Self(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown chart interval '\(raw)'")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var spec: ChartIntervalSpec { ChartIntervalCatalog.spec(for: rawValue) }
    public var label: String { spec.shortLabel }
    public var barInterval: BarInterval { spec.barInterval }
}

/// Shared Eastern timestamp `(date, minuteOfDayET)` linking crosshairs across tiles of equal or differing intervals (`1m`, `15m`, `1D`; `grid.js` `cross`).
public struct SyncedCrosshairMoment: Sendable, Hashable, Codable {
    public let sourceSymbol: String
    /// The calendar day of the marked bar.
    public let date: TradeDate
    public let minuteOfDayET: Double

    public init(sourceSymbol: String, date: TradeDate, minuteOfDayET: Double) {
        self.sourceSymbol = sourceSymbol
        self.date = date
        self.minuteOfDayET = minuteOfDayET
    }

    var wallTime: EasternWallTime {
        let whole = Int(minuteOfDayET.rounded(.down))
        return EasternWallTime(
            calendarDate: date,
            minuteOfDay: whole,
            second: Int(((minuteOfDayET - Double(whole)) * 60.0).rounded())
        )
    }
}

/// Active horizontal drag session on a `Charts` set tab (`> 4 pt` threshold; `Esc` cancels; drop reorders visible lists in `WatchlistStore`, keeping hidden lists in place).
public struct ChartsSetTabDragSession: Sendable, Hashable, Codable {
    public static let dragThresholdPoints: Double = 4.0

    public let setId: String
    public let shownSetIds: [String]
    public let fromIndex: Int
    public var toIndex: Int
    public let startX: Double
    public var currentX: Double
    public var hasExceededThreshold: Bool
    public let tabPitch: Double
    public let settleDurationSeconds: Double

    public init(
        setId: String,
        shownSetIds: [String],
        fromIndex: Int,
        toIndex: Int,
        startX: Double,
        currentX: Double? = nil,
        hasExceededThreshold: Bool = false,
        tabPitch: Double = 88.0,
        reduceMotion: Bool = false
    ) {
        self.setId = setId
        self.shownSetIds = shownSetIds
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.startX = startX
        self.currentX = currentX ?? startX
        self.hasExceededThreshold = hasExceededThreshold
        self.tabPitch = max(24.0, tabPitch)
        self.settleDurationSeconds = reduceMotion ? 0.0 : 0.16
    }

    public var dragOffsetX: Double {
        currentX - startX
    }
}

/// Auxiliary popped-out multi-chart window state (`640 × 460` default frame, so that four cells have room for candles; `Keep on Top`, `Back to Main Window`; `grid.js` `outs`).
/// Holds its own interval and range state (plus optional per-symbol overrides when Sync > Interval is off) so its ranges never leak to or from Charts or Trade (`A186`).
public struct ChartPopOutWindowState: Sendable, Hashable, Codable, Identifiable {
    public static let defaultWidth: Double = 640.0
    public static let defaultHeight: Double = 460.0

    public var id: String { setId }
    public let setId: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var keepOnTop: Bool
    /// Window-own default interval (optional for backward-compatible layout files; defaults to `5m`).
    public var interval: ChartsGridInterval?
    /// Window-own active range (`5D..Max`), independent of Charts and Trade (`A186`).
    public var rangeId: ChartRangeId?
    /// Per-tile interval overrides within this window when `Sync > Interval` is off (`A186`).
    public var perSymbolIntervals: [String: ChartsGridInterval]?
    /// Per-tile active range overrides within this window when `Sync > Interval` is off (`A186`).
    public var perSymbolRanges: [String: ChartRangeId]?

    private enum CodingKeys: String, CodingKey {
        case setId, x, y, width, height, keepOnTop
        case interval, rangeId, perSymbolIntervals, perSymbolRanges
    }

    public init(
        setId: String,
        x: Double,
        y: Double,
        width: Double = ChartPopOutWindowState.defaultWidth,
        height: Double = ChartPopOutWindowState.defaultHeight,
        keepOnTop: Bool = false,
        interval: ChartsGridInterval? = nil,
        rangeId: ChartRangeId? = nil,
        perSymbolIntervals: [String: ChartsGridInterval]? = nil,
        perSymbolRanges: [String: ChartRangeId]? = nil
    ) {
        self.setId = setId
        self.x = x
        self.y = y
        self.width = max(320.0, width)
        self.height = max(240.0, height)
        self.keepOnTop = keepOnTop
        self.interval = interval
        self.rangeId = rangeId
        self.perSymbolIntervals = perSymbolIntervals
        self.perSymbolRanges = perSymbolRanges
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.setId = try c.decode(String.self, forKey: .setId)
        self.x = try c.decode(Double.self, forKey: .x)
        self.y = try c.decode(Double.self, forKey: .y)
        self.width = max(320.0, try c.decode(Double.self, forKey: .width))
        self.height = max(240.0, try c.decode(Double.self, forKey: .height))
        self.keepOnTop = try c.decode(Bool.self, forKey: .keepOnTop)

        let rawIv = try c.decodeIfPresent(String.self, forKey: .interval)
        let rawRange = try c.decodeIfPresent(String.self, forKey: .rangeId)
        if rawIv != nil || rawRange != nil {
            let norm = ChartIntervalCatalog.normalizedChartSelection(interval: rawIv, range: rawRange)
            self.interval = ChartsGridInterval(rawValue: norm.intervalId) ?? .minute5
            self.rangeId = norm.rangeId
        } else {
            self.interval = nil
            self.rangeId = nil
        }

        let rawSymIvs = try c.decodeIfPresent([String: String].self, forKey: .perSymbolIntervals)
        let rawSymRanges = try c.decodeIfPresent([String: String].self, forKey: .perSymbolRanges)
        if rawSymIvs != nil || rawSymRanges != nil {
            var normIvs: [String: ChartsGridInterval] = [:]
            var normRanges: [String: ChartRangeId] = [:]
            let allKeys = Set(rawSymIvs?.keys.map { $0 } ?? []).union(rawSymRanges?.keys.map { $0 } ?? [])
            for sym in allKeys {
                let norm = ChartIntervalCatalog.normalizedChartSelection(
                    interval: rawSymIvs?[sym],
                    range: rawSymRanges?[sym]
                )
                normIvs[sym] = ChartsGridInterval(rawValue: norm.intervalId) ?? .minute5
                if let r = norm.rangeId { normRanges[sym] = r }
            }
            self.perSymbolIntervals = normIvs.isEmpty ? nil : normIvs
            self.perSymbolRanges = normRanges.isEmpty ? nil : normRanges
        } else {
            self.perSymbolIntervals = nil
            self.perSymbolRanges = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(setId, forKey: .setId)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(keepOnTop, forKey: .keepOnTop)
        try c.encodeIfPresent(interval, forKey: .interval)
        try c.encodeIfPresent(rangeId, forKey: .rangeId)
        if let perSymbolIntervals, !perSymbolIntervals.isEmpty {
            try c.encode(perSymbolIntervals, forKey: .perSymbolIntervals)
        }
        if let perSymbolRanges, !perSymbolRanges.isEmpty {
            try c.encode(perSymbolRanges, forKey: .perSymbolRanges)
        }
    }

    public var frameRect: OverlayAnchorRect {
        OverlayAnchorRect(x: x, y: y, width: width, height: height)
    }
}

/// Mutable state slice for the `Charts` 1–16 multi-chart grid (`KeelStore.chartsGridState`).
/// The candles of one tile at one interval.
struct ChartsTileSeriesId: Sendable, Hashable, Codable {
    let hostId: String
    let symbol: String
    let interval: ChartsGridInterval
}

struct ChartsTileOlderBars: Sendable, Hashable, Codable {
    var count = 0
    /// How many candles there were before the first older ones were asked for.
    let shownBefore: Int
}

public struct ChartsGridWorkspaceState: Sendable, Hashable, Codable {
    public var activeSetId: String
    /// The user has chosen a set since Keel was opened. Until then a set without a symbol gives way to Held (`A102`).
    public var isSetChosen = false
    public var selectedTileSymbol: String?
    public var toolbarInterval: ChartsGridInterval
    /// Active lookback range on the `Charts` bar (`5D..Max`), or `nil` when showing an interval by itself (`A186`).
    public var toolbarRange: ChartRangeId? = nil
    public var perSymbolIntervals: [String: ChartsGridInterval]
    /// Per-tile active lookback ranges on the `Charts` page when `Sync > Interval` is off (`A186`).
    public var perSymbolRanges: [String: ChartRangeId] = [:]
    public var isIntervalSynced: Bool
    public var isCrosshairSynced: Bool
    public var isLensEnabled: Bool
    public var hoveredLensIndex: Int?
    public var pinnedLensIndex: Int?
    public var arrangeMode: GridArrangeMode
    public var syncedCrosshairTime: SyncedCrosshairMoment?
    public var addQuery: String
    public var renamingSetId: String?
    public var setRenameText: String
    public var pendingDeleteSetId: String?
    public var setTabDrag: ChartsSetTabDragSession?
    public var poppedOutWindows: [ChartPopOutWindowState]
    public var rememberedPopOutFramesBySetId: [String: OverlayAnchorRect]
    /// Counts the requests for the window of a set, so that the page raises a window that is open already.
    public var popOutRequestCount: Int = 0
    /// Where the window of a set stands or stood on the screen, by the id of the set; only the app knows the screens.
    public var popOutScreenFrames: [String: OverlayAnchorRect] = [:]
    /// The candles that joined on the left of a tile because the user scrolled there, by tile and interval, as long as it can be seen.
    var olderBars: [ChartsTileSeriesId: ChartsTileOlderBars] = [:]
    /// Where the user dragged or zoomed a candle tile, by `(hostId, symbol, interval)`, so putting a range out never jumps (`A186`).
    var tileViewedParts: [ChartsTileSeriesId: ChartViewedPart] = [:]
    /// The windows that went with their set: Undo brings the set back, and its window with it.
    private var windowsOfDeletedSets: [ChartPopOutWindowState] = []

    /// A window stands only as long as its set is there.
    mutating func keepWindows(of sets: [WatchlistSet]) {
        let ids = Set(sets.map(\.id))
        let back = windowsOfDeletedSets.filter { window in
            ids.contains(window.setId) && !poppedOutWindows.contains { $0.setId == window.setId }
        }
        let gone = poppedOutWindows.filter { !ids.contains($0.setId) }
        guard !back.isEmpty || !gone.isEmpty else { return }
        poppedOutWindows = poppedOutWindows.filter { ids.contains($0.setId) } + back
        windowsOfDeletedSets = windowsOfDeletedSets.filter { !ids.contains($0.setId) } + gone
    }

    public init(
        activeSetId: String = WatchlistSet.defaultSelectedId,
        selectedTileSymbol: String? = nil,
        toolbarInterval: ChartsGridInterval = .minute5,
        toolbarRange: ChartRangeId? = nil,
        perSymbolIntervals: [String: ChartsGridInterval] = [:],
        perSymbolRanges: [String: ChartRangeId] = [:],
        isIntervalSynced: Bool = true,
        isCrosshairSynced: Bool = true,
        isLensEnabled: Bool = false,
        hoveredLensIndex: Int? = nil,
        pinnedLensIndex: Int? = nil,
        arrangeMode: GridArrangeMode = .myOrder,
        syncedCrosshairTime: SyncedCrosshairMoment? = nil,
        addQuery: String = "",
        renamingSetId: String? = nil,
        setRenameText: String = "",
        pendingDeleteSetId: String? = nil,
        setTabDrag: ChartsSetTabDragSession? = nil,
        poppedOutWindows: [ChartPopOutWindowState] = [],
        rememberedPopOutFramesBySetId: [String: OverlayAnchorRect] = [:]
    ) {
        self.activeSetId = activeSetId
        self.selectedTileSymbol = selectedTileSymbol
        self.toolbarInterval = toolbarInterval
        self.toolbarRange = toolbarRange
        self.perSymbolIntervals = perSymbolIntervals
        self.perSymbolRanges = perSymbolRanges
        self.isIntervalSynced = isIntervalSynced
        self.isCrosshairSynced = isCrosshairSynced
        self.isLensEnabled = isLensEnabled
        self.hoveredLensIndex = hoveredLensIndex
        self.pinnedLensIndex = pinnedLensIndex
        self.arrangeMode = arrangeMode
        self.syncedCrosshairTime = syncedCrosshairTime
        self.addQuery = addQuery
        self.renamingSetId = renamingSetId
        self.setRenameText = setRenameText
        self.pendingDeleteSetId = pendingDeleteSetId
        self.setTabDrag = setTabDrag
        self.poppedOutWindows = poppedOutWindows
        self.rememberedPopOutFramesBySetId = rememberedPopOutFramesBySetId
    }
}

// MARK: - Charts Grid Set Tabs, Tiles, Add Popover, & Pop-Out Presentation Models

/// Visual detail level of a grid tile (`<= 4` tiles or Lens-focused tile -> `.detailedCandles`; `> 4` non-focused tiles -> `.miniSparkline`; `grid.js` `tileMode`).
public enum ChartsGridTileRenderMode: String, Sendable, Hashable, Codable {
    case detailedCandles = "tile"
    case miniSparkline = "mini"
}

/// Classification of a `Charts` set tab (`user`, `automatic`, or `scanner`).
public enum ChartsSetKind: String, Sendable, Hashable, Codable, CaseIterable {
    case user
    case automatic
    case scanner

    public init(set: WatchlistSet) {
        if set.isAutomatic {
            self = .automatic
        } else if set.isScanner {
            self = .scanner
        } else {
            self = .user
        }
    }
}

/// Set tab shown along the left side of the `Charts` toolbar (`grid.js` `tab`).
public struct ChartsSetTabViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { setId }
    public let setId: String
    public let name: String
    public let kind: ChartsSetKind
    public let isSelected: Bool
    public let isPoppedOut: Bool
    public let popOutBadgeGlyph: String?
    public let isRenaming: Bool
    public let renameText: String?
    public let isDragLifted: Bool
    public let dragTranslationX: Double
    public let settleDurationSeconds: Double
    public let tooltip: String
}

/// Overflow menu item inside the `+N` set overflow button (`grid.js` `moreMenu`).
public struct ChartsOverflowSetItemViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { setId }
    public let setId: String
    public let name: String
    public let displayLabel: String
    public let isPoppedOut: Bool
}

/// Interval segment button in the `Charts` toolbar (`1m`, `5m`, `15m`, `1h`, `1D`).
public struct ChartsIntervalSegmentViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { interval.rawValue }
    public let interval: ChartsGridInterval
    public let label: String
    public let isSelected: Bool
    public let tooltip: String
}

/// Horizontal price level (`Avg`, `Working Order`, `Alert`) inside a `.detailedCandles` tile.
public struct ChartsTileHorizontalLevelViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: ChartPriceLevelKind
    public let price: Double
    public let y: Double
    public let labelY: Double
    public let label: String
}

/// Synced vertical crosshair line projected onto a grid tile via `ChartGeometry.indexAtTime` (`grid.js` `crossD` / `link`).
public struct ChartsTileSyncedCrosshairViewModel: Sendable, Hashable, Codable {
    public let barIndex: Int
    public let x: Double
    public let height: Double
    public let svgPath: String
    public let barTimestamp: Date
}

/// Single chart tile in the 1–16 `Charts` grid or in a popped-out set window (`grid.js` `tile`).
public struct ChartsGridTileViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { "\(hostId):\(symbol)" }
    public let hostId: String
    public let tileIndex: Int
    public let symbol: String
    public let name: String
    public let isReadOnlyIndex: Bool
    public let isDelayed: Bool
    public let isFrozen: Bool
    public let frozenStatusText: String?
    /// Why the price stands: no connection, or no new prices for this symbol alone.
    public let frozenTooltip: String
    public let cell: CellRect
    public let renderMode: ChartsGridTileRenderMode
    public let isSelected: Bool
    public let isLensFocused: Bool
    public let isLensPinned: Bool
    public let interval: ChartsGridInterval
    public let isIntervalFixedBySync: Bool
    public let intervalTooltip: String
    public let lastText: String
    public let changePercentText: String
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let canRemoveFromSet: Bool
    public let removeTooltip: String
    public let bars: [Bar]
    public let frame: ChartFrame
    public let readout: BarReadout?
    public let countdownOrStatusText: String?
    public let horizontalLevels: [ChartsTileHorizontalLevelViewModel]
    public let syncedCrosshair: ChartsTileSyncedCrosshairViewModel?
    /// Why the tile has no candles, or why the newest ones are missing: they are on their way, or IB refused them.
    public let messageText: String?
    /// The last candle is the newest there can be (`Latest`).
    public var endsNow = true
    /// The close of the bar before the first one of `bars`, when it is known.
    public let closeBefore: Double?
    /// The candles before the first shown one, for the moving averages (`A102`).
    public var barsBefore: [Bar] = []
    /// What `Halted` in the tag of the price means (`A102`).
    public var haltedTooltip: String?
    /// The colour of the line: the change of the quote, or of the candles while no quote says one (A122).
    public var lineTone: SemanticValueTone = .neutral
    /// Active lookback range for this tile (`5D..Max`), or `nil` when showing an interval by itself (`A186`).
    public var rangeId: ChartRangeId? = nil
    /// Compact label for the tile's single button or fixed text (`"5m"`, or `"1M · D"` when a range is active, `A186`).
    public var intervalButtonLabel: String = ""
    /// Preserved manual viewport (`ChartPart`) for candle tiles after pan/zoom or clearing a range without a jump (`A186`).
    public var viewedPart: ChartPart? = nil
    /// Default candle count for double-clicking the time axis (`A186`).
    public var automaticBarCount: Double = 0.0
    /// The price of now that no quote names: the close of the running candles (`A211`).
    public var runningPrice: Double? = nil
    /// There is no price of now (`PriceOfNow`).
    public var lacksPrice = false
    /// `As of …` for an old price.
    public var asOfText: String? = nil
}

/// Search candidate row in the `+ Add symbol` popover (`grid.js` `addVals`).
public struct ChartsAddSymbolCandidateViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let name: String
    public let kindLabel: String
    public let isAlreadyInSet: Bool
    public let isHighlighted: Bool
    public let tooltip: String
}

/// `+ Add symbol` popover (`16`-symbol cap, `Return` adds & keeps open; `grid.js` `addVals`).
public struct ChartsAddSymbolPopoverViewModel: Sendable, Hashable, Codable {
    public static let popoverId = "grid.add"

    public let isOpen: Bool
    public let query: String
    public let candidates: [ChartsAddSymbolCandidateViewModel]
    public let hasNoMatches: Bool
    /// The search is under way, or IB refused it.
    public let statusText: String?
    public let footerText: String
}

/// Popped-out auxiliary set window presentation model (`620 × 420` remembered frame, `Keep on Top`, `Back to Main Window`; `grid.js` `outVals`).
public struct ChartsPopOutWindowViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { setId }
    public let setId: String
    public let setName: String
    public let windowTitle: String
    public let frame: OverlayAnchorRect
    public let isFrontmostPopOut: Bool
    public let keepOnTop: Bool
    public let keepOnTopButtonLabel: String
    public let backToMainWindowButtonLabel: String
    public let tiles: [ChartsGridTileViewModel]
}

/// Result of fitting visible set tabs into `availableWidth` (`ANSWERS.md`, `grid.js` `fitTabs`).
public struct FittedChartsSetTabs: Sendable, Hashable, Codable {
    public let shown: [WatchlistSet]
    public let overflowing: [WatchlistSet]

    public init(shown: [WatchlistSet], overflowing: [WatchlistSet]) {
        self.shown = shown
        self.overflowing = overflowing
    }
}

/// Complete immutable, `Sendable` presentation model for the `Charts` 1–16 multi-chart grid and its popped-out set windows (`PLAN.md` §2 T16).
public struct ChartsGridViewModel: Sendable, Hashable, Codable {
    public static let maxTiles = GridLayout.maxTilesPerSet // 16
    public static let mainHostId = "main"
    public static let rangePopoverId = "grid.range"
    /// The room a tile of a set in its own window needs to show candles (`DECISIONS-X1`).
    static let leastCandleCellInWindow: (width: Double, height: Double) = (300.0, 190.0)

    public let activeSetId: String?
    public let activeSetName: String
    public let activeSetKind: ChartsSetKind
    public let visibleTabSets: [ChartsSetTabViewModel]
    public let overflowSets: [ChartsOverflowSetItemViewModel]
    public let hasOverflowMenu: Bool
    public let overflowButtonLabel: String?
    public let toolbarIntervals: [ChartsIntervalSegmentViewModel]
    public let activeToolbarInterval: ChartsGridInterval
    /// Active lookback range on the `Charts` bar (`5D..Max`), or `nil` when no range is lit (`A186`).
    public let activeToolbarRange: ChartRangeId?
    /// Label of the `Range ▾` capsule on the `Charts` bar (`"Range"` or active range short label, `A186`).
    public let rangeButtonLabel: String
    public let rangeButtonTooltip: String
    public let isIntervalSynced: Bool
    public let isCrosshairSynced: Bool
    public let isLensEnabled: Bool
    public let isLensAvailable: Bool
    public let isLensPinned: Bool
    public let lensTooltip: String
    public let arrangeMode: GridArrangeMode
    public let arrangeButtonLabel: String
    public let availableArrangeModes: [GridArrangeMode]
    public let tileCount: Int
    public let tileCounterText: String
    public let canAddSymbol: Bool
    public let addSymbolTooltip: String
    public let addPopover: ChartsAddSymbolPopoverViewModel
    public let canPopOutActiveSet: Bool
    public let isActiveSetPoppedOut: Bool
    public let popOutButtonTooltip: String
    public let gridAreaBox: ChartBox
    public let tiles: [ChartsGridTileViewModel]
    public let isEmpty: Bool
    public let emptyMessage: String?
    public let isReplaying: Bool
    public let replayBannerText: String?
    public let poppedOutWindows: [ChartsPopOutWindowViewModel]

    /// Fits visible set tabs into `availableWidth`, ensuring `activeSetId` is always shown and placing ONLY non-fitting sets into `overflowing` (`ANSWERS.md`, `grid.js` `fitTabs`).
    public static func fitTabs(
        sets: [WatchlistSet],
        activeSetId: String?,
        poppedOutSetIds: Set<String> = [],
        availableWidth: Double,
        localizer: Localizer = .english
    ) -> FittedChartsSetTabs {
        func estimatedTabWidth(_ set: WatchlistSet) -> Double {
            let badgeWidth = poppedOutSetIds.contains(set.id) ? 18.0 : 0.0
            // 13 pt semibold tab title: ASCII ~7.8 pt, CJK as wide as the text is high (13 pt).
            let textWidth = set.localizedDisplayName(using: localizer).reduce(0.0) { $0 + ($1.isASCII ? 7.8 : 13.0) }
            return 20.0 + textWidth + badgeWidth + 3.0
        }

        var used = 0.0
        var shown: [WatchlistSet] = []
        var rest: [WatchlistSet] = []

        for set in sets {
            let w = estimatedTabWidth(set)
            if used + w <= availableWidth {
                shown.append(set)
                used += w
            } else {
                rest.append(set)
            }
        }

        if let activeSetId,
           let overflowIdx = rest.firstIndex(where: { $0.id == activeSetId }) {
            let active = rest.remove(at: overflowIdx)
            if !shown.isEmpty {
                let displaced = shown.removeLast()
                rest.insert(displaced, at: 0)
            }
            shown.append(active)
        }

        return FittedChartsSetTabs(shown: shown, overflowing: rest)
    }
}

extension ChartsGridInterval {
    /// Localized short label directly from `ChartIntervalCatalog` (`D`, `1m`, `5m`, `15m`, `1h`, …; `A186`).
    public func localizedLabel(using localizer: Localizer) -> String {
        spec.localizedShortLabel(using: localizer)
    }
}

extension GridArrangeMode {
    public func localizedLabel(using localizer: Localizer) -> String {
        localizer.string("charts.arrange.\(rawValue)")
    }
}

// MARK: - KeelStore Multi-Chart Grid View-Model Projection & Actions

extension KeelStore {
    /// Builds the `ChartsGridViewModel` for `box` (default `1160 × 760` workspace content area).
    public func chartsGridViewModel(
        box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 1160.0, height: 760.0),
        availableTabsWidth explicitTabsWidth: Double? = nil
    ) async -> ChartsGridViewModel {
        let wlSnapshot = (await log.attempt("read the lists") { try await watchlistStore.snapshot() })
            ?? WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId)
        return buildChartsGridViewModel(
            box: box,
            explicitTabsWidth: explicitTabsWidth,
            watchlistSnapshot: wlSnapshot
        )
    }

    // MARK: - Set Tab Selection (Independent of Sidebar), Drag Reorder, Rename, Hide, & Delete

    /// Selects a set tab on the `Charts` page **without** changing `selectedWatchlistId` in the sidebar (`ANSWERS.md`).
    public func selectChartsGridSet(id: String) {
        let act = LoggedAct(log, "select-charts-grid-set", ["id": id]); defer { act.end() }
        chartsGridState.activeSetId = id
        chartsGridState.isSetChosen = true
        letGoOfChartsLens()
        chartsGridState.renamingSetId = nil
        notifyT16StateChanged()
    }

    public func beginChartsSetRename(id: String) async {
        let act = LoggedAct(log, "begin-charts-set-rename", ["id": id]); defer { act.end() }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }),
              let target = snap.lists.first(where: { $0.id == id }),
              target.canRename else {
            act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() }...")
            return
        }
        chartsGridState.renamingSetId = id
        chartsGridState.setRenameText = target.localizedDisplayName(using: localizer)
        setTextInputFocused(true)
    }

    public func updateChartsSetRenameText(_ text: String) {
        chartsGridState.setRenameText = text
        notifyT16StateChanged()
    }

    public func commitChartsSetRename() async {
        let act = LoggedAct(log, "commit-charts-set-rename"); defer { act.end() }
        guard let setId = chartsGridState.renamingSetId else { act.no("let setId = chartsGridState.renamingSetId"); return }
        let text = chartsGridState.setRenameText
        chartsGridState.renamingSetId = nil
        setTextInputFocused(false)
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("rename list") { try await watchlistStore.renameList(id: setId, to: text) }
        await refreshT16UndoAndWatchlists()
    }

    public func cancelChartsSetRename() {
        guard chartsGridState.renamingSetId != nil else { return }
        chartsGridState.renamingSetId = nil
        setTextInputFocused(false)
    }

    /// Starts dragging a shown set tab horizontally along the `Charts` toolbar (`> 4 pt` threshold; `Esc` cancels).
    public func beginChartsSetTabDrag(
        atShownIndex shownIndex: Int,
        startX: Double,
        box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 1160.0, height: 760.0),
        availableTabsWidth: Double? = nil
    ) async {
        let vm = await chartsGridViewModel(box: box, availableTabsWidth: availableTabsWidth)
        let shownIds = vm.visibleTabSets.map(\.setId)
        guard shownIds.indices.contains(shownIndex) else { return }
        let setId = shownIds[shownIndex]
        guard chartsGridState.renamingSetId != setId else { return }
        chartsGridState.setTabDrag = ChartsSetTabDragSession(
            setId: setId,
            shownSetIds: shownIds,
            fromIndex: shownIndex,
            toIndex: shownIndex,
            startX: startX,
            reduceMotion: reduceMotion
        )
        notifyT16StateChanged()
    }

    public func updateChartsSetTabDrag(currentX: Double, tabMidpoints: [Double] = []) {
        guard var drag = chartsGridState.setTabDrag else { return }
        drag.currentX = currentX
        let dx = currentX - drag.startX
        if abs(dx) >= ChartsSetTabDragSession.dragThresholdPoints {
            drag.hasExceededThreshold = true
        }
        if drag.hasExceededThreshold {
            if tabMidpoints.count == drag.shownSetIds.count {
                var dest = 0
                for idx in 1..<tabMidpoints.count where currentX > tabMidpoints[idx] {
                    dest = idx
                }
                drag.toIndex = max(0, min(drag.shownSetIds.count - 1, dest))
            } else {
                let slotShift = Int((dx / drag.tabPitch).rounded())
                drag.toIndex = max(0, min(drag.shownSetIds.count - 1, drag.fromIndex + slotShift))
            }
        }
        chartsGridState.setTabDrag = drag
        notifyT16StateChanged()
    }

    /// Commits or cancels a horizontal set-tab drag, reordering `WatchlistStore` as 1 Undo step while keeping hidden sets in place (`ANSWERS.md`).
    public func endChartsSetTabDrag(cancelled: Bool = false) async {
        let act = LoggedAct(log, "end-charts-set-tab-drag", ["cancelled": cancelled]); defer { act.end() }
        guard let drag = chartsGridState.setTabDrag else { act.no("let drag = chartsGridState.setTabDrag"); return }
        chartsGridState.setTabDrag = nil
        if !drag.hasExceededThreshold {
            if !cancelled {
                selectChartsGridSet(id: drag.setId)
            } else {
                notifyT16StateChanged()
            }
            return
        }
        guard !cancelled, drag.fromIndex != drag.toIndex else {
            notifyT16StateChanged()
            return
        }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("move visible list") { try await watchlistStore.moveVisibleList(
            shownIds: drag.shownSetIds,
            from: drag.fromIndex,
            to: drag.toIndex
        ) }
        await refreshT16UndoAndWatchlists()
    }

    /// Builds the right-click context menu for a `Charts` set tab (`Rename`, `Pop Out`/`Bring Window to Front`, `Delete Set…` or `Hide Set`; zero `Move Left`/`Move Right` items per `ANSWERS.md`).
    public func chartsSetContextMenu(
        setId: String,
        x: Double = 0.0,
        y: Double = 0.0,
        present: Bool = true
    ) async -> [ContextMenuItemSpec] {
        guard let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }),
              let set = snap.lists.first(where: { $0.id == setId }) else {
            return []
        }
        let isOut = chartsGridState.poppedOutWindows.contains(where: { $0.setId == setId })
        let popTitle = isOut
            ? localizer.string("charts.bringToFront")
            : localizer.string("charts.popOut")

        let items: [ContextMenuItemSpec]
        if set.isAutomatic {
            items = [
                ContextMenuItemSpec(id: "popOut:\(setId)", title: popTitle),
                ContextMenuItemSpec(id: "hideSet:\(setId)", title: localizer.string("charts.hideSet"))
            ]
        } else {
            items = [
                ContextMenuItemSpec(id: "rename:\(setId)", title: localizer.string("watchlist.rename")),
                ContextMenuItemSpec(id: "popOut:\(setId)", title: popTitle),
                ContextMenuItemSpec(
                    id: "deleteSet:\(setId)",
                    title: localizer.string("charts.deleteSet"),
                    isDestructive: true
                )
            ]
        }
        if present {
            presentContextMenu(ContextMenuOverlay(x: x, y: y, items: items))
        }
        return items
    }

    /// Presents the `Delete Set…` confirmation alert (`grid.js` `askDelete`).
    @discardableResult
    public func requestDeleteChartsSet(id: String) async -> Bool {
        let act = LoggedAct(log, "request-delete-charts-set", ["id": id]); defer { act.end() }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }),
              let target = snap.lists.first(where: { $0.id == id }),
              target.canDelete else {
            return act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() }...")
        }
        let targetName = target.localizedDisplayName(using: localizer)
        chartsGridState.pendingDeleteSetId = id
        presentT16ConfirmationAlert(
            ConfirmationAlertOverlay(
                kind: .informational,
                title: localizer.format("charts.deleteSetTitle", targetName),
                message: localizer.format("charts.deleteSetMessage", targetName),
                buttons: [
                    AlertButtonSpec(id: "cancel", title: localizer.string("portfolio.modify.cancel"), role: .cancel),
                    AlertButtonSpec(id: "deleteSet", title: localizer.string("charts.deleteSetButton"), role: .destructive)
                ]
            )
        )
        return true
    }

    @discardableResult
    public func confirmPendingChartsSetDeletion() async -> Bool {
        let act = LoggedAct(log, "confirm-pending-charts-set-deletion"); defer { act.end() }
        guard let id = chartsGridState.pendingDeleteSetId else { return act.no("let id = chartsGridState.pendingDeleteSetId") }
        chartsGridState.pendingDeleteSetId = nil
        dismissT16ConfirmationAlert()
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard (await act.attempt("delete list") { try await watchlistStore.deleteList(id: id) }) != nil else { return act.no("(await act.attempt('delete list') { try await watchlistStore.deleteList(id: id) }) != nil") }
        if chartsGridState.activeSetId == id,
           let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) {
            chartsGridState.activeSetId = snap.selectedListId
            letGoOfChartsLens()
        }
        await refreshT16UndoAndWatchlists()
        return true
    }

    // MARK: - Range, Interval, Sync (`Interval` & `Crosshair`), `Lens`, `Arrange`, & Tile Navigation

    /// Chooses a lookback range (`5D..Max`) on the `Charts` bar (`A186`): holds for all tiles on the Charts page,
    /// sets its paired interval, clears per-symbol overrides on the page, and never leaks into Trade or pop-out windows.
    public func selectChartsToolbarRange(_ rangeId: ChartRangeId) {
        let act = LoggedAct(log, "select-charts-toolbar-range", ["rangeId": rangeId.rawValue]); defer { act.end() }
        let rangeSpec = ChartRangeCatalog.spec(for: rangeId)
        let paired = ChartsGridInterval(rawValue: rangeSpec.intervalId) ?? .day1
        chartsGridState.toolbarRange = rangeSpec.id
        chartsGridState.toolbarInterval = paired
        chartsGridState.perSymbolIntervals.removeAll()
        chartsGridState.perSymbolRanges.removeAll()
        clearTileViewports(forHost: Self.chartsPageHostId)
        closeT16PopoverIfMatching(ChartsGridViewModel.rangePopoverId)
        notifyT16StateChanged()
    }

    public func setChartsToolbarInterval(_ interval: ChartsGridInterval) {
        let act = LoggedAct(log, "set-charts-toolbar-interval", ["interval": interval.rawValue]); defer { act.end() }
        let clearingActiveRangeSameInterval = (chartsGridState.toolbarInterval == interval && chartsGridState.toolbarRange != nil && chartsGridState.perSymbolIntervals.isEmpty)
        if clearingActiveRangeSameInterval {
            snapshotHostRangeViewports(hostId: Self.chartsPageHostId)
            chartsGridState.toolbarRange = nil
        } else {
            chartsGridState.toolbarInterval = interval
            chartsGridState.toolbarRange = nil
            chartsGridState.perSymbolIntervals.removeAll()
            chartsGridState.perSymbolRanges.removeAll()
            clearTileViewports(forHost: Self.chartsPageHostId)
        }
        closeT16PopoverIfMatching(ChartsGridViewModel.rangePopoverId)
        notifyT16StateChanged()
    }

    public func setChartsIntervalSync(_ synced: Bool) {
        let act = LoggedAct(log, "set-charts-interval-sync", ["synced": synced]); defer { act.end() }
        guard chartsGridState.isIntervalSynced != synced else { act.no("chartsGridState.isIntervalSynced != synced"); return }
        chartsGridState.isIntervalSynced = synced
        if synced {
            chartsGridState.perSymbolIntervals.removeAll()
            chartsGridState.perSymbolRanges.removeAll()
            for idx in chartsGridState.poppedOutWindows.indices {
                chartsGridState.poppedOutWindows[idx].perSymbolIntervals = nil
                chartsGridState.poppedOutWindows[idx].perSymbolRanges = nil
            }
        }
        notifyT16StateChanged()
    }

    public func setChartsCrosshairSync(_ synced: Bool) {
        let act = LoggedAct(log, "set-charts-crosshair-sync", ["synced": synced]); defer { act.end() }
        guard chartsGridState.isCrosshairSynced != synced else { act.no("chartsGridState.isCrosshairSynced != synced"); return }
        chartsGridState.isCrosshairSynced = synced
        if !synced {
            chartsGridState.syncedCrosshairTime = nil
        }
        notifyT16StateChanged()
    }

    /// Sets a lookback range on a tile (or on its host when `Sync > Interval` is on), scoped strictly to `hostId` (`"main"` or a pop-out window's `setId`, `A186`).
    public func selectChartsTileRange(
        symbol rawSymbol: String,
        rangeId: ChartRangeId,
        hostId: String = ChartsGridViewModel.mainHostId
    ) {
        let act = LoggedAct(log, "select-charts-tile-range", ["symbol": rawSymbol, "rangeId": rangeId.rawValue, "hostId": hostId]); defer { act.end() }
        guard let sym = try? Contract.normalizeUSSymbol(rawSymbol) else { act.no("normalize symbol"); return }
        let rangeSpec = ChartRangeCatalog.spec(for: rangeId)
        let contract = chartContract(forSymbol: sym)
        if chartRangeRefusal(rangeSpec, for: contract) != nil {
            act.no("chartRangeRefusal for \(rangeId.rawValue)")
            return
        }
        let paired = ChartsGridInterval(rawValue: rangeSpec.intervalId) ?? .day1
        if hostId == Self.chartsPageHostId {
            if chartsGridState.isIntervalSynced {
                chartsGridState.toolbarRange = rangeSpec.id
                chartsGridState.toolbarInterval = paired
                chartsGridState.perSymbolIntervals.removeAll()
                chartsGridState.perSymbolRanges.removeAll()
                clearTileViewports(forHost: hostId)
            } else {
                chartsGridState.perSymbolIntervals[sym] = paired
                chartsGridState.perSymbolRanges[sym] = rangeSpec.id
                clearTileViewports(forHost: hostId, symbol: sym)
            }
        } else if let idx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == hostId }) {
            if chartsGridState.isIntervalSynced {
                chartsGridState.poppedOutWindows[idx].rangeId = rangeSpec.id
                chartsGridState.poppedOutWindows[idx].interval = paired
                chartsGridState.poppedOutWindows[idx].perSymbolIntervals = nil
                chartsGridState.poppedOutWindows[idx].perSymbolRanges = nil
                clearTileViewports(forHost: hostId)
            } else {
                var ivs = chartsGridState.poppedOutWindows[idx].perSymbolIntervals ?? [:]
                var ranges = chartsGridState.poppedOutWindows[idx].perSymbolRanges ?? [:]
                ivs[sym] = paired
                ranges[sym] = rangeSpec.id
                chartsGridState.poppedOutWindows[idx].perSymbolIntervals = ivs
                chartsGridState.poppedOutWindows[idx].perSymbolRanges = ranges
                clearTileViewports(forHost: hostId, symbol: sym)
            }
        }
        notifyT16StateChanged()
    }

    /// Sets an interval on a tile (or on its host when `Sync > Interval` is on), scoped strictly to `hostId` (`A186`).
    /// Choosing the already-lit interval while a range is lit puts the range out without jumping the visible candles.
    public func setChartsTileInterval(
        symbol rawSymbol: String,
        interval: ChartsGridInterval,
        hostId: String = ChartsGridViewModel.mainHostId
    ) {
        let act = LoggedAct(log, "set-charts-tile-interval",
            ["symbol": rawSymbol, "interval": interval.rawValue, "hostId": hostId]
        ); defer { act.end() }
        guard let sym = try? Contract.normalizeUSSymbol(rawSymbol) else { act.no("let sym = try? Contract.normalizeUSSymbol(rawSymbol)"); return }
        let current = chartsTileSelection(hostId: hostId, symbol: sym)
        let sameIntervalClearingRange = (current.interval == interval && current.rangeId != nil)
        if hostId == Self.chartsPageHostId {
            if chartsGridState.isIntervalSynced {
                if sameIntervalClearingRange {
                    snapshotHostRangeViewports(hostId: hostId)
                } else {
                    clearTileViewports(forHost: hostId)
                }
                chartsGridState.toolbarInterval = interval
                chartsGridState.toolbarRange = nil
                chartsGridState.perSymbolIntervals.removeAll()
                chartsGridState.perSymbolRanges.removeAll()
            } else {
                if sameIntervalClearingRange {
                    snapshotTileRangeViewport(hostId: hostId, symbol: sym, interval: interval, rangeId: current.rangeId!)
                } else {
                    clearTileViewports(forHost: hostId, symbol: sym)
                }
                chartsGridState.perSymbolIntervals[sym] = interval
                chartsGridState.perSymbolRanges.removeValue(forKey: sym)
            }
        } else if let idx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == hostId }) {
            if chartsGridState.isIntervalSynced {
                if sameIntervalClearingRange {
                    snapshotHostRangeViewports(hostId: hostId)
                } else {
                    clearTileViewports(forHost: hostId)
                }
                chartsGridState.poppedOutWindows[idx].interval = interval
                chartsGridState.poppedOutWindows[idx].rangeId = nil
                chartsGridState.poppedOutWindows[idx].perSymbolIntervals = nil
                chartsGridState.poppedOutWindows[idx].perSymbolRanges = nil
            } else {
                if sameIntervalClearingRange {
                    snapshotTileRangeViewport(hostId: hostId, symbol: sym, interval: interval, rangeId: current.rangeId!)
                } else {
                    clearTileViewports(forHost: hostId, symbol: sym)
                }
                var ivs = chartsGridState.poppedOutWindows[idx].perSymbolIntervals ?? [:]
                var ranges = chartsGridState.poppedOutWindows[idx].perSymbolRanges ?? [:]
                ivs[sym] = interval
                ranges.removeValue(forKey: sym)
                chartsGridState.poppedOutWindows[idx].perSymbolIntervals = ivs
                chartsGridState.poppedOutWindows[idx].perSymbolRanges = ranges.isEmpty ? nil : ranges
            }
        }
        notifyT16StateChanged()
    }

    /// Records a manual pan/zoom gesture on a candle tile (`hostId` = `"main"` or pop-out `setId`), putting any active range
    /// out without a jump (`A186`).
    public func viewChartsTile(
        _ part: ChartPart,
        of bars: [Bar],
        tile: ChartsGridTileViewModel,
        isAtRest: Bool = true,
        needsOlder: Bool = false,
        clearsRange: Bool = true
    ) {
        guard !bars.isEmpty else { return }
        let sym = tile.symbol
        let hostId = tile.hostId
        let seriesId = ChartsTileSeriesId(hostId: hostId, symbol: sym, interval: tile.interval)
        let selection = chartsTileSelection(hostId: hostId, symbol: sym)
        let clearedRange = clearsRange && selection.rangeId != nil

        if clearedRange {
            if hostId == Self.chartsPageHostId {
                if chartsGridState.isIntervalSynced {
                    snapshotHostRangeViewports(hostId: hostId, excludingSymbol: sym)
                    chartsGridState.toolbarRange = nil
                } else {
                    chartsGridState.perSymbolIntervals[sym] = selection.interval
                    chartsGridState.perSymbolRanges.removeValue(forKey: sym)
                }
            } else if let idx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == hostId }) {
                if chartsGridState.isIntervalSynced {
                    snapshotHostRangeViewports(hostId: hostId, excludingSymbol: sym)
                    chartsGridState.poppedOutWindows[idx].rangeId = nil
                } else {
                    var ivs = chartsGridState.poppedOutWindows[idx].perSymbolIntervals ?? [:]
                    var ranges = chartsGridState.poppedOutWindows[idx].perSymbolRanges ?? [:]
                    ivs[sym] = selection.interval
                    ranges.removeValue(forKey: sym)
                    chartsGridState.poppedOutWindows[idx].perSymbolIntervals = ivs
                    chartsGridState.poppedOutWindows[idx].perSymbolRanges = ranges.isEmpty ? nil : ranges
                }
            }
        }

        let viewed = ChartViewedPart(
            subject: chartsTileSubject(symbol: sym, interval: tile.interval),
            part: part,
            of: bars
        )
        let isNew = chartsGridState.tileViewedParts[seriesId] != viewed || clearedRange
        chartsGridState.tileViewedParts[seriesId] = viewed
        if needsOlder { showOlderChartsTileBars(for: tile) }
        if clearedRange || (isNew && isAtRest) { notifyT16StateChanged() }
    }

    private func clearTileViewports(forHost hostId: String, symbol: String? = nil) {
        for key in chartsGridState.tileViewedParts.keys where key.hostId == hostId && (symbol == nil || key.symbol == symbol) {
            chartsGridState.tileViewedParts.removeValue(forKey: key)
        }
        for key in chartsGridState.olderBars.keys where key.hostId == hostId && (symbol == nil || key.symbol == symbol) {
            chartsGridState.olderBars.removeValue(forKey: key)
        }
    }

    private func snapshotTileRangeViewport(hostId: String, symbol: String, interval: ChartsGridInterval, rangeId: ChartRangeId) {
        guard let contract = chartContract(forSymbol: symbol) else { return }
        let seriesId = ChartsTileSeriesId(hostId: hostId, symbol: symbol, interval: interval)
        if chartsTileViewedPart(for: seriesId) != nil { return }
        let request = chartsTileRequest(
            contract,
            interval: interval,
            rangeId: rangeId,
            viewedPart: nil,
            renderMode: .detailedCandles,
            cellWidth: 400.0
        )
        let bars = chartSeries(request, quote: chartQuote(forSymbol: symbol)).bars
        guard !bars.isEmpty else { return }
        let schedule = chartSchedule(forSymbol: symbol)
        let startIdx = ChartRangeCatalog.spec(for: rangeId).firstBarIndex(in: bars, schedule: schedule)
        let part = ChartPart(left: Double(startIdx), count: Double(bars.count - startIdx) + ChartViewedPart.room)
        chartsGridState.tileViewedParts[seriesId] = ChartViewedPart(
            subject: chartsTileSubject(symbol: symbol, interval: interval),
            part: part,
            of: bars
        )
    }

    private func snapshotHostRangeViewports(hostId: String, excludingSymbol: String? = nil) {
        let resolvedSets = resolveResolvedSets(from: WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId))
        let targetSet: WatchlistSet?
        if hostId == Self.chartsPageHostId {
            let visible = resolvedSets.filter { !$0.isHidden }
            targetSet = chartsSet(among: visible) ?? visible.first(where: { $0.id == selectedWatchlistId }) ?? visible.first
        } else {
            targetSet = resolvedSets.first(where: { $0.id == hostId })
        }
        let symbols = Array(arrangeGridSymbols(targetSet?.symbols ?? []).prefix(ChartsGridViewModel.maxTiles))
        for sym in symbols where sym != excludingSymbol {
            let sel = chartsTileSelection(hostId: hostId, symbol: sym)
            if let rangeId = sel.rangeId {
                snapshotTileRangeViewport(hostId: hostId, symbol: sym, interval: sel.interval, rangeId: rangeId)
            }
        }
    }

    /// Toggles `Lens` magnification (`factor = 2.2`, requires `>= 2` tiles; `grid.js` `lens`).
    @discardableResult
    public func toggleChartsLens() async -> Bool {
        let act = LoggedAct(log, "toggle-charts-lens"); defer { act.end() }
        let vm = await chartsGridViewModel()
        guard vm.tileCount >= 2 else { return act.no("vm.tileCount >= 2") }
        chartsGridState.isLensEnabled.toggle()
        chartsGridState.hoveredLensIndex = nil
        chartsGridState.pinnedLensIndex = nil
        updateChartsTransientMarker()
        notifyT16StateChanged()
        return true
    }

    public func hoverChartsLensTile(at index: Int?) {
        guard chartsGridState.isLensEnabled, chartsGridState.pinnedLensIndex == nil else { return }
        if chartsGridState.hoveredLensIndex != index {
            chartsGridState.hoveredLensIndex = index
            notifyT16StateChanged()
        }
    }

    /// Clicks a tile to select it and (when `Lens` is enabled on `>= 2` tiles) toggle Lens pinning on that tile (`grid.js` `tile.pick`).
    public func clickChartsTile(at index: Int) async {
        let act = LoggedAct(log, "click-charts-tile", ["index": index]); defer { act.end() }
        let vm = await chartsGridViewModel()
        guard vm.tiles.indices.contains(index) else { act.no("vm.tiles.indices.contains(index)"); return }
        let sym = vm.tiles[index].symbol
        chartsGridState.selectedTileSymbol = sym
        let isIdx = chartContract(forSymbol: sym)?.kind == .index
        setSelection(isIdx ? .index(sym) : .symbol(sym))

        if chartsGridState.isLensEnabled && vm.tileCount >= 2 {
            if chartsGridState.pinnedLensIndex == index {
                chartsGridState.pinnedLensIndex = nil
            } else {
                chartsGridState.pinnedLensIndex = index
                chartsGridState.hoveredLensIndex = index
            }
            updateChartsTransientMarker()
            notifyT16StateChanged()
        }
    }

    public func unpinChartsLens() {
        let act = LoggedAct(log, "unpin-charts-lens"); defer { act.end() }
        guard chartsGridState.pinnedLensIndex != nil else { act.no("chartsGridState.pinnedLensIndex != nil"); return }
        chartsGridState.pinnedLensIndex = nil
        updateChartsTransientMarker()
        notifyT16StateChanged()
    }

    /// Changes display-only tile ordering (`My Order`, `By Change`, `Nearest to an Alert`, `Position Size`) without mutating the underlying `WatchlistSet` (`grid.js` `arrange`).
    public func setChartsArrangeMode(_ mode: GridArrangeMode) {
        let act = LoggedAct(log, "set-charts-arrange-mode", ["mode": String(describing: mode)]); defer { act.end() }
        guard chartsGridState.arrangeMode != mode else { act.no("chartsGridState.arrangeMode != mode"); return }
        chartsGridState.arrangeMode = mode
        chartsGridState.hoveredLensIndex = nil
        chartsGridState.pinnedLensIndex = nil
        updateChartsTransientMarker()
        notifyT16StateChanged()
    }

    /// Updates the synced crosshair timestamp from hovering bar `barIndex` of `symbol` (`ChartGeometry.timeAt`), projecting onto all other tiles via `ChartGeometry.indexAtTime`.
    public func hoverChartsTileBar(symbol rawSymbol: String, barIndex: Int) async {
        guard let sym = try? Contract.normalizeUSSymbol(rawSymbol) else { return }
        let vm = await chartsGridViewModel()
        guard let tile = vm.tiles.first(where: { $0.symbol == sym }),
              let wall = ChartGeometry.timeAt(bars: tile.bars, index: barIndex) else {
            return
        }
        let minute = Double(wall.minuteOfDay) + Double(wall.second) / 60.0
        chartsGridState.syncedCrosshairTime = SyncedCrosshairMoment(
            sourceSymbol: sym,
            date: wall.calendarDate,
            minuteOfDayET: minute
        )
        notifyT16StateChanged()
    }

    public func hoverChartsTilePoint(symbol rawSymbol: String, localX: Double) async {
        guard let sym = try? Contract.normalizeUSSymbol(rawSymbol) else { return }
        let vm = await chartsGridViewModel()
        guard let tile = vm.tiles.first(where: { $0.symbol == sym }) else { return }
        let idx = tile.frame.barIndex(atX: localX)
        guard idx >= 0 else { return }
        await hoverChartsTileBar(symbol: sym, barIndex: idx)
    }

    public func clearChartsSyncedCrosshair() {
        guard chartsGridState.syncedCrosshairTime != nil else { return }
        chartsGridState.syncedCrosshairTime = nil
        notifyT16StateChanged()
    }

    /// Walks tile selection (and pinned `Lens` focus when pinned) across the 1–16 grid with arrow keys (`GridLayout.neighbor`, `grid.js` `key`).
    @discardableResult
    public func walkChartsGrid(direction: GridNavigationDirection) async -> Bool {
        let act = LoggedAct(log, "walk-charts-grid"); defer { act.end() }
        let vm = await chartsGridViewModel()
        guard !vm.tiles.isEmpty else { return act.no("!vm.tiles.isEmpty") }
        let cells = vm.tiles.map(\.cell)

        if chartsGridState.isLensEnabled, let pinned = chartsGridState.pinnedLensIndex, cells.indices.contains(pinned) {
            let next = GridLayout.neighbor(in: cells, from: pinned, direction: direction) ?? pinned
            chartsGridState.pinnedLensIndex = next
            chartsGridState.hoveredLensIndex = next
            let sym = vm.tiles[next].symbol
            chartsGridState.selectedTileSymbol = sym
            let isIdx = chartContract(forSymbol: sym)?.kind == .index
            setSelection(isIdx ? .index(sym) : .symbol(sym))
            return true
        }

        let currentIdx = vm.tiles.firstIndex(where: \.isSelected)
        let nextIdx: Int
        if let currentIdx {
            guard let neighbor = GridLayout.neighbor(in: cells, from: currentIdx, direction: direction) else {
                return act.no()
            }
            nextIdx = neighbor
        } else {
            nextIdx = 0
        }
        let sym = vm.tiles[nextIdx].symbol
        chartsGridState.selectedTileSymbol = sym
        let isIdx = chartContract(forSymbol: sym)?.kind == .index
        setSelection(isIdx ? .index(sym) : .symbol(sym))
        return true
    }

    /// The same in the window of a set: the arrow keys stay among its own tiles.
    @discardableResult
    public func walkChartsWindow(setId: String, direction: GridNavigationDirection) async -> Bool {
        let act = LoggedAct(log, "walk-charts-window", ["setId": setId]); defer { act.end() }
        let tiles = await chartsGridViewModel().poppedOutWindows.first { $0.setId == setId }?.tiles ?? []
        guard let first = tiles.first else { return act.no("let first = tiles.first") }
        var next = first
        if let current = tiles.firstIndex(where: \.isSelected) {
            guard let neighbor = GridLayout.neighbor(in: tiles.map(\.cell), from: current, direction: direction) else { return act.no() }
            next = tiles[neighbor]
        }
        setSelection(next.isReadOnlyIndex ? .index(next.symbol) : .symbol(next.symbol))
        return true
    }

    // MARK: - `+ Add symbol` (`N/16` Cap) & Tile Removal

    @discardableResult
    public func openChartsAddSymbolPopover(anchor: OverlayAnchorRect? = nil) async -> Bool {
        let act = LoggedAct(log, "open-charts-add-symbol-popover"); defer { act.end() }
        let vm = await chartsGridViewModel()
        guard vm.canAddSymbol else { return act.no("vm.canAddSymbol") }
        chartsGridState.addQuery = ""
        chartsAddPointedSymbol = nil
        openT16Popover(ChartsAddSymbolPopoverViewModel.popoverId, anchor: anchor)
        return true
    }

    public func updateChartsAddSymbolQuery(_ query: String) {
        chartsGridState.addQuery = query
        chartsAddPointedSymbol = nil
        heldReturn.end()
        market.search(query)
        notifyT16StateChanged()
    }

    public func moveChartsAddSymbolHighlight(by delta: Int) async {
        let candidates = await chartsGridViewModel().addPopover.candidates
        guard !candidates.isEmpty else { return }
        // Nothing is highlighted while the typed symbol is in the set already: the first step goes to the first row.
        let index = candidates.firstIndex(where: \.isHighlighted).map { $0 + delta } ?? 0
        chartsAddPointedSymbol = candidates[max(0, min(candidates.count - 1, index))].symbol
        notifyT16StateChanged()
    }

    /// Adds `symbol`, or what `Return` takes (`ReturnInField`), to the active `Charts` set, enforcing the `16`-symbol cap and keeping the popover open (`grid.js` `addSym`).
    @discardableResult
    public func commitChartsAddSymbol(_ explicitSymbol: String? = nil) async -> Bool {
        let act = LoggedAct(log, "commit-charts-add-symbol", ["explicitSymbol": explicitSymbol]); defer { act.end() }
        let vm = await chartsGridViewModel()
        guard let setId = vm.activeSetId, vm.canAddSymbol else { return act.no("let setId = vm.activeSetId, vm.canAddSymbol") }

        let chosen: String
        if let explicitSymbol {
            chosen = explicitSymbol
        } else {
            let typed = typedChartsAddQuery
            let rows = vm.addPopover.candidates.map {
                ReturnInField.Row(id: $0.symbol, symbol: $0.symbol, canBeTaken: !$0.isAlreadyInSet)
            }
            let answer = searchAnswer(for: typed, hasRows: !rows.isEmpty)
            switch ReturnInField.outcome(typed: typed, rows: rows, pointedAt: chartsAddPointedSymbol, answer: answer) {
            case .take(let symbol):
                chosen = symbol
            case .wait:
                holdReturn(
                    in: .charts,
                    stands: { [weak self] in
                        self?.overlays.popover?.id == ChartsAddSymbolPopoverViewModel.popoverId && self?.typedChartsAddQuery == typed
                    },
                    answer: { [weak self] in self?.searchAnswer(for: typed) ?? .refused },
                    take: { [weak self] in _ = await self?.commitChartsAddSymbol() }
                )
                return act.no("IBKR has not answered yet")
            case .nothing:
                return act.no("nothing to take")
            }
        }

        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard (await act.attempt("add symbol") { try await watchlistStore.addSymbol(
            chosen,
            toListId: setId,
            enforceChartsGridLimit: true
        ) }) != nil else {
            return act.no()
        }
        // The new tile asks for its own quote and bars as soon as it is drawn.
        if let contract = market.knownContract(chosen) { registerT16Contract(contract) }
        chartsGridState.addQuery = ""
        chartsAddPointedSymbol = nil
        await refreshT16UndoAndWatchlists()
        return true
    }

    private var typedChartsAddQuery: String { chartsGridState.addQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    @discardableResult
    public func removeSymbolFromActiveChartsSet(_ rawSymbol: String) async -> Bool {
        let act = LoggedAct(log, "remove-symbol-from-active-charts-set", ["symbol": rawSymbol]); defer { act.end() }
        let vm = await chartsGridViewModel()
        guard let setId = vm.activeSetId,
              let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }),
              let set = snap.lists.first(where: { $0.id == setId }),
              set.canEditSymbols else {
            return act.no("let setId = vm.activeSetId, let snap = (await act.attempt('read the lists') { try await...")
        }
        // The set whose last symbol goes stays on the page.
        chartsGridState.isSetChosen = true
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard (await act.attempt("remove symbol") { try await watchlistStore.removeSymbol(rawSymbol, fromListId: setId) }) != nil else {
            return act.no("(await act.attempt('remove symbol') { try await watchlistStore.removeSymbol(rawSymbol, ...")
        }
        await refreshT16UndoAndWatchlists()
        return true
    }

    // MARK: - Multiple Simultaneous `Pop Out` Windows (`640 × 460` Remembered Frame, `Keep on Top`, `Back to Main Window`)

    /// Opens `setId` (the active `Charts` set by default) in an auxiliary pop-out window, or brings its existing pop-out window to the front (`grid.js` `popOut`).
    @discardableResult
    public func popOutChartsSet(id explicitSetId: String? = nil) async -> Bool {
        let act = LoggedAct(log, "pop-out-charts-set", ["explicitSetId": explicitSetId]); defer { act.end() }
        let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() })
            ?? WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId)
        let resolvedId = explicitSetId
            ?? resolveActiveChartsSet(from: snap)?.id
        guard let setId = resolvedId,
              snap.lists.contains(where: { $0.id == setId }) else {
            return act.no("let setId = resolvedId, snap.lists.contains(where: { $0.id == setId })")
        }
        chartsGridState.popOutRequestCount += 1

        if let existingIdx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == setId }) {
            let existing = chartsGridState.poppedOutWindows.remove(at: existingIdx)
            chartsGridState.poppedOutWindows.append(existing)
            notifyT16StateChanged()
            return true
        }

        let initialInterval: ChartsGridInterval = chartsGridState.toolbarRange == nil ? chartsGridState.toolbarInterval : .minute5
        let windowState: ChartPopOutWindowState
        if let remembered = chartsGridState.rememberedPopOutFramesBySetId[setId] {
            windowState = ChartPopOutWindowState(
                setId: setId,
                x: remembered.x,
                y: remembered.y,
                width: remembered.width,
                height: remembered.height,
                keepOnTop: false,
                interval: initialInterval,
                rangeId: nil
            )
        } else {
            let stagger = Double(chartsGridState.poppedOutWindows.count % 5) * 28.0
            windowState = ChartPopOutWindowState(
                setId: setId,
                x: 380.0 + stagger,
                y: 140.0 + stagger,
                width: ChartPopOutWindowState.defaultWidth,
                height: ChartPopOutWindowState.defaultHeight,
                keepOnTop: false,
                interval: initialInterval,
                rangeId: nil
            )
        }
        chartsGridState.poppedOutWindows.append(windowState)
        chartsGridState.rememberedPopOutFramesBySetId[setId] = windowState.frameRect
        notifyT16StateChanged()
        return true
    }

    public func toggleChartsPopOutKeepOnTop(setId: String) {
        let act = LoggedAct(log, "toggle-charts-pop-out-keep-on-top", ["setId": setId]); defer { act.end() }
        guard let idx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == setId }) else {
            act.no("let idx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == setId })")
            return
        }
        chartsGridState.poppedOutWindows[idx].keepOnTop.toggle()
        notifyT16StateChanged()
    }

    public func moveChartsPopOutWindow(
        setId: String,
        x: Double,
        y: Double,
        width: Double? = nil,
        height: Double? = nil
    ) {
        guard let idx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == setId }) else {
            return
        }
        // Measured from the main window. Left of it or on another screen is fine: only the app knows the screens, and
        // it keeps a window on one of them (`ChartPopoutWindowController.placement`).
        chartsGridState.poppedOutWindows[idx].x = x
        chartsGridState.poppedOutWindows[idx].y = y
        if let width {
            chartsGridState.poppedOutWindows[idx].width = max(320.0, width)
        }
        if let height {
            chartsGridState.poppedOutWindows[idx].height = max(240.0, height)
        }
        chartsGridState.rememberedPopOutFramesBySetId[setId] = chartsGridState.poppedOutWindows[idx].frameRect
        notifyT16StateChanged()
    }

    public func closeChartsPopOutWindow(setId: String) {
        let act = LoggedAct(log, "close-charts-pop-out-window", ["setId": setId]); defer { act.end() }
        if let idx = chartsGridState.poppedOutWindows.firstIndex(where: { $0.setId == setId }) {
            let win = chartsGridState.poppedOutWindows.remove(at: idx)
            chartsGridState.rememberedPopOutFramesBySetId[setId] = win.frameRect
            notifyT16StateChanged()
        }
    }

    /// Closes `setId`'s pop-out window, focuses `setId` on the `Charts` page, and navigates to `Charts` without mutating the sidebar watchlist selection (`grid.js` `backToMain`).
    public func returnChartsPopOutToMainWindow(setId: String) async {
        let act = LoggedAct(log, "return-charts-pop-out-to-main-window", ["setId": setId]); defer { act.end() }
        closeChartsPopOutWindow(setId: setId)
        if chartsGridState.activeSetId != setId { letGoOfChartsLens() }
        chartsGridState.activeSetId = setId
        chartsGridState.isSetChosen = true
        await navigate(to: .charts)
        notifyT16StateChanged()
    }

    /// Evaluates `Escape` on the `Charts` page (`setTabDrag -> renamingSetId -> pinnedLensIndex`; `grid.js` `esc`).
    @discardableResult
    public func handleChartsGridEscape() -> Bool {
        if chartsGridState.setTabDrag != nil {
            chartsGridState.setTabDrag = nil
            notifyT16StateChanged()
            return true
        }
        if chartsGridState.renamingSetId != nil {
            cancelChartsSetRename()
            return true
        }
        if chartsGridState.isLensEnabled && chartsGridState.pinnedLensIndex != nil {
            unpinChartsLens()
            return true
        }
        return false
    }

    // MARK: - Internal Multi-Chart Grid Assembly

    private func resolveResolvedSets(from snapshot: WatchlistWorkspaceSnapshot) -> [WatchlistSet] {
        // The same symbols as in the sidebar: also those that are held through an option only.
        let baseResolved = snapshot.resolvedLists(
            heldSymbols: currentHeldUnderlyingSymbols(),
            activeAlertSymbols: currentActiveAlertSymbols()
        )
        return baseResolved.map { list in
            guard list.isScanner, let preset = list.scannerPreset else { return list }
            let scanned = (watchlistUIState.scannerRowsByCode[preset.rawValue]?.map(\.symbol))
                ?? market.scan(preset.rawValue).value?.map(\.symbol)
                ?? list.symbols
            return WatchlistSet(
                id: list.id,
                name: list.localizedDisplayName(using: localizer),
                symbols: scanned,
                isAutomatic: false,
                isHidden: list.isHidden,
                scannerCode: list.scannerCode
            )
        }
    }

    private func resolveActiveChartsSet(from snapshot: WatchlistWorkspaceSnapshot) -> WatchlistSet? {
        let visible = resolveResolvedSets(from: snapshot).filter { !$0.isHidden }
        if let active = chartsSet(among: visible) {
            return active
        }
        if let sidebarSel = visible.first(where: { $0.id == snapshot.selectedListId }) {
            return sidebarSel
        }
        return visible.first
    }

    private func buildChartsGridViewModel(
        box: ChartBox,
        explicitTabsWidth: Double?,
        watchlistSnapshot: WatchlistWorkspaceSnapshot,
        includeMainPage: Bool = true,
        skipPopOutSetIds: Set<String> = []
    ) -> ChartsGridViewModel {
        viewModelBuildCount &+= 1
        let cleanW = max(200.0, floor(box.width))
        let cleanH = max(160.0, floor(box.height))
        let allResolvedSets = resolveResolvedSets(from: watchlistSnapshot)
        let isFrozen = !connectionState.isConnected && !replayEngine.isReplaying

        // Popped-out windows (skip tile builds for windows currently covered or minimized, `A138`)
        let popOutVMs: [ChartsPopOutWindowViewModel] = chartsGridState.poppedOutWindows.enumerated().map { idx, win in
            let set = allResolvedSets.first(where: { $0.id == win.setId })
            let popTiles: [ChartsGridTileViewModel]
            if skipPopOutSetIds.contains(win.setId) {
                popTiles = []
            } else {
                let setSyms = Array(arrangeGridSymbols(set?.symbols ?? []).prefix(ChartsGridViewModel.maxTiles))
                let popArea = ChartBox(
                    x: 0.0,
                    y: 0.0,
                    width: max(80.0, win.width - 16.0),
                    height: max(80.0, win.height - 60.0)
                )
                let popCells = GridLayout.cells(count: setSyms.count, box: popArea, gap: 6.0)
                popTiles = zip(setSyms.indices, popCells).map { tIdx, cell in
                    buildGridTile(
                        hostId: win.setId,
                        set: set,
                        symbol: setSyms[tIdx],
                        tileIndex: tIdx,
                        cell: cell,
                        totalCount: setSyms.count,
                        lensFocusIndex: nil,
                        leastCandleCell: ChartsGridViewModel.leastCandleCellInWindow,
                        isFrozen: isFrozen
                    )
                }
            }
            let setName = set?.localizedDisplayName(using: localizer) ?? localizer.string("charts.setWord")
            let isTopmost = (idx == chartsGridState.poppedOutWindows.count - 1)
            return ChartsPopOutWindowViewModel(
                setId: win.setId,
                setName: setName,
                windowTitle: localizer.format("charts.windowTitle", setName),
                frame: win.frameRect,
                isFrontmostPopOut: isTopmost,
                keepOnTop: win.keepOnTop,
                keepOnTopButtonLabel: win.keepOnTop
                    ? localizer.string("charts.keepOnTopOn")
                    : localizer.string("charts.keepOnTop"),
                backToMainWindowButtonLabel: localizer.string("charts.backToMainWindow"),
                tiles: popTiles
            )
        }

        if !includeMainPage {
            return ChartsGridViewModel(
                activeSetId: nil,
                activeSetName: localizer.string("charts.setWord"),
                activeSetKind: .user,
                visibleTabSets: [],
                overflowSets: [],
                hasOverflowMenu: false,
                overflowButtonLabel: nil,
                toolbarIntervals: [],
                activeToolbarInterval: chartsGridState.toolbarInterval,
                activeToolbarRange: chartsGridState.toolbarRange,
                rangeButtonLabel: chartsGridState.toolbarRange
                    .map { ChartRangeCatalog.spec(for: $0).localizedShortLabel(using: localizer) }
                    ?? localizer.string("trade.rangeLabel"),
                rangeButtonTooltip: chartsGridState.toolbarRange
                    .map { ChartRangeCatalog.spec(for: $0).localizedLongLabel(using: localizer) }
                    ?? localizer.string("trade.rangeTip"),
                isIntervalSynced: chartsGridState.isIntervalSynced,
                isCrosshairSynced: chartsGridState.isCrosshairSynced,
                isLensEnabled: chartsGridState.isLensEnabled,
                isLensAvailable: false,
                isLensPinned: false,
                lensTooltip: "",
                arrangeMode: chartsGridState.arrangeMode,
                arrangeButtonLabel: chartsGridState.arrangeMode.localizedLabel(using: localizer),
                availableArrangeModes: GridArrangeMode.allCases,
                tileCount: 0,
                tileCounterText: "0/\(ChartsGridViewModel.maxTiles)",
                canAddSymbol: false,
                addSymbolTooltip: "",
                addPopover: ChartsAddSymbolPopoverViewModel(
                    isOpen: false, query: "", candidates: [], hasNoMatches: false, statusText: nil, footerText: ""
                ),
                canPopOutActiveSet: false,
                isActiveSetPoppedOut: false,
                popOutButtonTooltip: "",
                gridAreaBox: ChartBox(x: 0, y: 0, width: cleanW, height: cleanH),
                tiles: [],
                isEmpty: true,
                emptyMessage: nil,
                isReplaying: replayEngine.isReplaying,
                replayBannerText: nil,
                poppedOutWindows: popOutVMs
            )
        }

        let visibleSets = allResolvedSets.filter { !$0.isHidden }
        let activeSet = chartsSet(among: visibleSets)
            ?? visibleSets.first(where: { $0.id == watchlistSnapshot.selectedListId })
            ?? visibleSets.first

        let poppedIds = Set(chartsGridState.poppedOutWindows.map(\.setId))
        let defaultTabsAvail = max(
            60.0,
            cleanW - 16.0 - 640.0 - (replayEngine.isReplaying ? 170.0 : 0.0)
        )
        let fitted = ChartsGridViewModel.fitTabs(
            sets: visibleSets,
            activeSetId: activeSet?.id,
            poppedOutSetIds: poppedIds,
            availableWidth: explicitTabsWidth ?? defaultTabsAvail,
            localizer: localizer
        )

        let drag = chartsGridState.setTabDrag
        let tabVMs: [ChartsSetTabViewModel] = fitted.shown.enumerated().map { idx, set in
            let isPopped = poppedIds.contains(set.id)
            let isRenaming = (chartsGridState.renamingSetId == set.id)
            let isLifted = (drag?.hasExceededThreshold == true && drag?.fromIndex == idx)
            var shiftX = 0.0
            if let drag, drag.hasExceededThreshold {
                if idx == drag.fromIndex {
                    shiftX = drag.dragOffsetX
                } else if drag.fromIndex < drag.toIndex && idx > drag.fromIndex && idx <= drag.toIndex {
                    shiftX = -drag.tabPitch
                } else if drag.toIndex < drag.fromIndex && idx >= drag.toIndex && idx < drag.fromIndex {
                    shiftX = drag.tabPitch
                }
            }
            let tip: String
            if let fillWhy = set.fillReason.map(explained) {
                tip = fillWhy
            } else {
                tip = localizer.string("charts.renameTip")
            }
            return ChartsSetTabViewModel(
                setId: set.id,
                name: set.localizedDisplayName(using: localizer),
                kind: ChartsSetKind(set: set),
                isSelected: set.id == activeSet?.id,
                isPoppedOut: isPopped,
                popOutBadgeGlyph: isPopped ? "\u{29C9}" : nil,
                isRenaming: isRenaming,
                renameText: isRenaming ? chartsGridState.setRenameText : nil,
                isDragLifted: isLifted,
                dragTranslationX: shiftX,
                settleDurationSeconds: drag?.settleDurationSeconds ?? (reduceMotion ? 0.0 : 0.16),
                tooltip: tip
            )
        }

        let overflowVMs: [ChartsOverflowSetItemViewModel] = fitted.overflowing.map { set in
            let isOut = poppedIds.contains(set.id)
            let displayName = set.localizedDisplayName(using: localizer)
            return ChartsOverflowSetItemViewModel(
                setId: set.id,
                name: displayName,
                displayLabel: displayName + (isOut ? localizer.string("charts.inOwnWindowSuffix") : ""),
                isPoppedOut: isOut
            )
        }

        // Arrange symbols without mutating the underlying WatchlistSet
        let arrangedSymbols = arrangeGridSymbols(activeSet?.symbols ?? [])
        let cappedSymbols = Array(arrangedSymbols.prefix(ChartsGridViewModel.maxTiles))
        let count = cappedSymbols.count

        // The sidebar shows this note too: one Undo at a time, the page has it while the sidebar is hidden.
        let areaW = max(80.0, cleanW - 2.0 * GridLayout.defaultGap)
        let areaH = max(
            80.0,
            cleanH - 46.0 - GridLayout.defaultGap
        )
        let areaBox = ChartBox(x: 0.0, y: 0.0, width: areaW, height: areaH)

        let activeLensFocus: Int?
        if chartsGridState.isLensEnabled && count >= 2 {
            if let pin = chartsGridState.pinnedLensIndex, (0..<count).contains(pin) {
                activeLensFocus = pin
            } else if let hov = chartsGridState.hoveredLensIndex, (0..<count).contains(hov) {
                activeLensFocus = hov
            } else {
                activeLensFocus = nil
            }
        } else {
            activeLensFocus = nil
        }

        let cells = GridLayout.cells(
            count: count,
            box: areaBox,
            gap: GridLayout.defaultGap,
            lensFocus: activeLensFocus,
            lensFactor: GridLayout.chartsPageLensFactor
        )

        let tiles: [ChartsGridTileViewModel] = zip(cappedSymbols.indices, cells).map { idx, cell in
            buildGridTile(
                hostId: Self.chartsPageHostId,
                set: activeSet,
                symbol: cappedSymbols[idx],
                tileIndex: idx,
                cell: cell,
                totalCount: count,
                lensFocusIndex: activeLensFocus,
                isFrozen: isFrozen
            )
        }

        // Toolbar interval segments (`D 1m 5m 15m 1h`, `CHART-BAR.md` §4)
        let intervalSegments: [ChartsIntervalSegmentViewModel] = ChartsGridInterval.toolbarIntervals.map { iv in
            let label = iv.localizedLabel(using: localizer)
            return ChartsIntervalSegmentViewModel(
                interval: iv,
                label: label,
                isSelected: chartsGridState.toolbarInterval == iv,
                tooltip: localizer.format("charts.intervalTip", label)
            )
        }

        let canAdd = (activeSet?.canEditSymbols == true) && (count < ChartsGridViewModel.maxTiles)
        let addWhy: String
        if let activeSet {
            if let fillWhy = activeSet.fillReason.map(explained) {
                addWhy = fillWhy
            } else if count >= ChartsGridViewModel.maxTiles {
                addWhy = localizer.string("charts.setFull")
            } else {
                addWhy = localizer.format("charts.addToSetTip", activeSet.localizedDisplayName(using: localizer))
            }
        } else {
            addWhy = localizer.string("charts.chooseSetFirst")
        }

        let addPopover = buildAddSymbolPopover(activeSet: activeSet, currentTileCount: count)

        let lensAvailable = count >= 2
        let lensTip: String
        if lensAvailable {
            lensTip = chartsGridState.isLensEnabled
                ? localizer.string("charts.lensOffTip")
                : localizer.string("charts.lensOnTip")
        } else {
            lensTip = localizer.string("charts.lensNeedsTwo")
        }

        let emptyMsg: String?
        if count == 0 {
            if let activeSet {
                let activeName = activeSet.localizedDisplayName(using: localizer)
                if !activeSet.canEditSymbols {
                    emptyMsg = emptySetText(activeSet, named: activeName)
                } else {
                    emptyMsg = localizer.format("charts.emptyUserSet", activeName)
                }
            } else {
                emptyMsg = localizer.string("charts.emptyNoSet")
            }
        } else {
            emptyMsg = nil
        }

        let replayBanner: String?
        if replayEngine.isReplaying {
            let m = replayEngine.moment
            if localizer.clock.isDefault {
                let dayShort = WorkspaceDayNames(language: localizer.language).translated(
                    m.calendarDate.shortLabel
                )
                replayBanner = localizer.format(
                    "charts.replayingBanner",
                    dayShort,
                    KeelFormat.timeOfDay(minute: m.calendarMinuteET)
                )
            } else {
                let localWall = localizer.clock.wallTime(of: m.timestamp)
                let dayShort = WorkspaceDayNames(language: localizer.language).date(localWall.date)
                replayBanner = localizer.format(
                    "time.charts.replayingBanner",
                    dayShort,
                    localizer.formattedTimeWithZone(of: m.timestamp)
                )
            }
        } else {
            replayBanner = nil
        }

        let isActivePopped = activeSet.map { poppedIds.contains($0.id) } ?? false

        return ChartsGridViewModel(
            activeSetId: activeSet?.id,
            activeSetName: activeSet?.localizedDisplayName(using: localizer) ?? localizer.string("charts.setWord"),
            activeSetKind: activeSet.map(ChartsSetKind.init(set:)) ?? .user,
            visibleTabSets: tabVMs,
            overflowSets: overflowVMs,
            hasOverflowMenu: !overflowVMs.isEmpty,
            overflowButtonLabel: overflowVMs.isEmpty ? nil : "+\(overflowVMs.count)",
            toolbarIntervals: intervalSegments,
            activeToolbarInterval: chartsGridState.toolbarInterval,
            activeToolbarRange: chartsGridState.toolbarRange,
            rangeButtonLabel: chartsGridState.toolbarRange
                .map { ChartRangeCatalog.spec(for: $0).localizedShortLabel(using: localizer) }
                ?? localizer.string("trade.rangeLabel"),
            rangeButtonTooltip: chartsGridState.toolbarRange
                .map { ChartRangeCatalog.spec(for: $0).localizedLongLabel(using: localizer) }
                ?? localizer.string("trade.rangeTip"),
            isIntervalSynced: chartsGridState.isIntervalSynced,
            isCrosshairSynced: chartsGridState.isCrosshairSynced,
            isLensEnabled: chartsGridState.isLensEnabled,
            isLensAvailable: lensAvailable,
            isLensPinned: chartsGridState.isLensEnabled && activeLensFocus != nil && chartsGridState.pinnedLensIndex == activeLensFocus,
            lensTooltip: lensTip,
            arrangeMode: chartsGridState.arrangeMode,
            arrangeButtonLabel: chartsGridState.arrangeMode.localizedLabel(using: localizer),
            availableArrangeModes: GridArrangeMode.allCases,
            tileCount: count,
            tileCounterText: "\(count)/\(ChartsGridViewModel.maxTiles)",
            canAddSymbol: canAdd,
            addSymbolTooltip: addWhy,
            addPopover: addPopover,
            canPopOutActiveSet: activeSet != nil,
            isActiveSetPoppedOut: isActivePopped,
            popOutButtonTooltip: activeSet.map { localizer.format("charts.popOutTip", $0.localizedDisplayName(using: localizer)) } ?? "",
            gridAreaBox: areaBox,
            tiles: tiles,
            isEmpty: count == 0,
            emptyMessage: emptyMsg,
            isReplaying: replayEngine.isReplaying,
            replayBannerText: replayBanner,
            poppedOutWindows: popOutVMs
        )
    }

    private func arrangeGridSymbols(_ symbols: [String]) -> [String] {
        guard chartsGridState.arrangeMode != .myOrder else { return symbols }
        var quotesMap: [String: Quote] = [:]
        for sym in symbols {
            if let q = chartQuote(forSymbol: sym) {
                quotesMap[sym] = q
            }
        }
        var alertLevelsMap: [String: [Double]] = [:]
        for rule in alertEngineState.rules where rule.isEnabled {
            if let sym = rule.subject.underlyingSymbol, let lvl = rule.chartLevelPrice, lvl > 0.0 {
                alertLevelsMap[sym, default: []].append(lvl)
            }
        }
        var posSizeMap: [String: Double] = [:]
        for row in currentPortfolioPositionRows() {
            posSizeMap[row.underlyingSymbol, default: 0.0] += abs(row.marketValue ?? 0.0)
        }
        return GridLayout.arrange(
            symbols: symbols,
            mode: chartsGridState.arrangeMode,
            quotesBySymbol: quotesMap,
            activeAlertLevelsBySymbol: alertLevelsMap,
            positionMarketValueBySymbol: posSizeMap
        )
    }

    private func buildGridTile(
        hostId: String,
        set: WatchlistSet?,
        symbol: String,
        tileIndex: Int,
        cell: CellRect,
        totalCount: Int,
        lensFocusIndex: Int?,
        leastCandleCell: (width: Double, height: Double) = (0.0, 0.0),
        isFrozen: Bool
    ) -> ChartsGridTileViewModel {
        let contract = chartContract(forSymbol: symbol)
        let schedule = chartSchedule(forSymbol: symbol)
        let isIdx = contract?.kind == .index
        let dp = chartPriceDecimals(forSymbol: symbol)
        let quote = chartQuote(forSymbol: symbol)

        let selection = chartsTileSelection(hostId: hostId, symbol: symbol)
        let effectiveIv = selection.interval
        let effectiveRangeId = selection.rangeId
        let activeRange = effectiveRangeId.map(ChartRangeCatalog.spec(for:))
        let isFocused = (lensFocusIndex == tileIndex)
        let hasRoomForCandles = cell.width >= leastCandleCell.width && cell.height >= leastCandleCell.height
        let renderMode: ChartsGridTileRenderMode = (hasRoomForCandles && cell.usesDetailedTile(totalCount: totalCount))
            ? .detailedCandles
            : .miniSparkline

        let seriesId = ChartsTileSeriesId(hostId: hostId, symbol: symbol, interval: effectiveIv)
        let storedViewed = renderMode == .detailedCandles ? chartsTileViewedPart(for: seriesId) : nil
        let series = contract
            .map { contract in
                var request = chartsTileRequest(
                    contract,
                    interval: effectiveIv,
                    rangeId: effectiveRangeId,
                    viewedPart: storedViewed,
                    renderMode: renderMode,
                    cellWidth: cell.width
                )
                if renderMode == .detailedCandles { request.olderCount = chartsGridState.olderBars[seriesId]?.count ?? 0 }
                return request
            }
            .map { chartSeries($0, quote: quote) } ?? .waiting
        let rawBars = series.bars
        let bars: [Bar] = (renderMode == .miniSparkline && activeRange != nil && !rawBars.isEmpty)
            ? Array(rawBars[activeRange!.firstBarIndex(in: rawBars, schedule: schedule)...])
            : rawBars
        // A tile that has neither a price nor candles has nothing that could stand still.
        let tileFrozen = (isFrozen || quote?.feedKind.isFrozen == true) && (quote?.hasPrice == true || !bars.isEmpty)

        let frame: ChartFrame
        let readout: BarReadout?
        let countdownText: String?
        let tileLevels: [ChartsTileHorizontalLevelViewModel]
        let plotHeightForCrosshair: Double
        var resolvedViewedPart: ChartPart? = nil
        var automaticBarCount: Double = 0.0

        if renderMode == .detailedCandles {
            let smallTile = cell.height < 260.0
            let headerAllowance = smallTile ? 26.0 : (26.0 + 22.0)
            let plotH = max(40.0, cell.height - headerAllowance)
            let fw = max(60.0, cell.width - 46.0)
            let fh = max(36.0, plotH - 18.0)
            plotHeightForCrosshair = fh

            let want = Self.fittingBarCount(plotWidth: fw, interval: effectiveIv.barInterval, zoomLevel: 0)
            automaticBarCount = (activeRange?.span == .allHistory)
                ? .greatestFiniteMagnitude
                : Double(want) + ChartViewedPart.room
            let part = storedViewed?.part(in: bars)
            resolvedViewedPart = part
            let fromIdx: Int
            let toIdx: Int?
            if let part, !bars.isEmpty {
                fromIdx = min(max(0, Int(floor(part.left + 1e-6))), bars.count - 1)
                toIdx = min(max(fromIdx, Int(ceil(part.right - 1e-6)) - 1), bars.count - 1)
            } else if let activeRange, !bars.isEmpty {
                fromIdx = activeRange.firstBarIndex(in: bars, schedule: schedule)
                toIdx = nil
            } else {
                fromIdx = max(0, bars.count - want)
                toIdx = nil
            }
            var opts = ChartFrameOptions(
                showVolume: showsChartVolume(forSymbol: symbol),
                movingAverages: settings.showMovingAverages ? tradeChartState.enabledMovingAverages : [],
                fromIndex: fromIdx,
                toIndex: toIdx,
                gapRight: 3.0,
                decimals: dp,
                mode: .candles,
                previousClose: quote?.previousClose,
                targetYTicks: max(3, Int((fh / 60.0).rounded())),
                interval: effectiveIv.barInterval,
                schedule: schedule
            )
            let tileExtended = effectiveChartExtendedHours(for: contract)
            opts.writesPaths = false
            opts.extendedHours = tileExtended
            opts.part = part
            opts.today = chartToday(schedule)
            opts.clock = localizer.clock
            frame = ChartGeometry.frame(
                bars: bars,
                box: ChartBox(x: 0.0, y: 0.0, width: fw, height: fh),
                options: opts
            )
            readout = bars.isEmpty
                ? nil
                : ChartGeometry.readout(
                    bars: bars, at: bars.count - 1, closeBefore: series.closeBefore, decimals: dp,
                    extendedHours: tileExtended, schedule: schedule, clock: localizer.clock
                )

            if replayEngine.isReplaying || (isFrozen && !tileFrozen) {
                countdownText = nil
            } else if tileFrozen {
                countdownText = localizer.string("common.frozen")
            } else if isTradingHalted(contract) {
                countdownText = localizer.string("trade.halted")
            } else {
                let cd = ChartGeometry.countdown(
                    of: bars, interval: effectiveIv.barInterval, extendedHours: tileExtended, at: clock.now, schedule: schedule
                )
                countdownText = cd.isEmpty ? nil : cd
            }

            // Avg / Order / Alert levels inside detailed candle tiles
            var rawItems: [ChartPriceLevel] = []
            if let pos = effectivePositions.first(where: {
                $0.contract.symbol == symbol && $0.contract.kind != .option && $0.quantity != 0
            }) {
                rawItems.append(
                    ChartPriceLevel(
                        id: "avg",
                        price: pos.averagePrice,
                        label: localizer.format("trade.chartAvgOnly", KeelFormat.price(pos.averagePrice, upTo: dp)),
                        kind: .averageCost
                    )
                )
            }
            for ord in effectiveOpenOrders where ord.contract.symbol == symbol && ord.isOnShares && ord.status.isWorking {
                if let px = ord.relevantStopPrice ?? ord.relevantTriggerPrice ?? ord.relevantLimitPrice, px > 0.0 {
                    let sideWord = localizer.string(ord.side == .buy ? "trade.buy" : "trade.sell")
                    rawItems.append(
                        ChartPriceLevel(
                            id: "o:\(ord.id)",
                            price: px,
                            label: "\(sideWord) \(KeelFormat.price(px, upTo: dp))",
                            kind: .order
                        )
                    )
                }
            }
            for rule in alertEngineState.rules where rule.isEnabled && rule.subject.underlyingSymbol == symbol {
                if let lvl = rule.chartLevelPrice, lvl > 0.0 {
                    rawItems.append(
                        ChartPriceLevel(
                            id: "a:\(rule.id)",
                            price: lvl,
                            label: localizer.format("trade.chartAlertPrice", KeelFormat.price(lvl, upTo: dp)),
                            kind: .alert
                        )
                    )
                }
            }
            let placed = smallTile ? [] : ChartGeometry.levels(in: frame, items: rawItems, minGap: 20.0)
            tileLevels = placed.filter { $0.offRange == nil }.map { p in
                ChartsTileHorizontalLevelViewModel(
                    id: p.id,
                    kind: p.level.kind,
                    price: p.price,
                    y: p.y,
                    labelY: p.labelY,
                    label: p.label
                )
            }
        } else {
            let pw = max(40.0, cell.width - 2.0)
            let ph = max(30.0, cell.height - 32.0)
            plotHeightForCrosshair = ph
            frame = ChartGeometry.mini(
                bars: bars,
                box: ChartBox(x: 0.0, y: 0.0, width: pw, height: ph),
                mode: .line,
                previousClose: quote?.previousClose,
                decimals: dp
            )
            readout = nil
            countdownText = tileFrozen ? localizer.string("common.frozen") : nil
            tileLevels = []
        }

        // Cross-interval synced crosshair (`ChartGeometry.indexAtTime`)
        let syncedCrosshair: ChartsTileSyncedCrosshairViewModel?
        if chartsGridState.isCrosshairSynced,
           let syncMoment = resolveActiveCrosshairSyncMoment(),
           let matchedIdx = ChartGeometry.indexAtTime(
               bars: bars,
               wallTime: syncMoment.wallTime,
               extendedHours: effectiveChartExtendedHours(for: contract),
               schedule: schedule
           ),
           matchedIdx >= frame.fromIndex && matchedIdx <= frame.toIndex,
           bars.indices.contains(matchedIdx) {
            let cx = ChartGeometry.snap(frame.x(forBarAt: matchedIdx), to: 0.1)
            let roundedH = ChartGeometry.snap(plotHeightForCrosshair, to: 0.1)
            syncedCrosshair = ChartsTileSyncedCrosshairViewModel(
                barIndex: matchedIdx,
                x: cx,
                height: plotHeightForCrosshair,
                svgPath: "M\(cx) 0V\(roundedH)",
                barTimestamp: bars[matchedIdx].timestamp
            )
        } else {
            syncedCrosshair = nil
        }

        let tone = SemanticValueTone.forChange(quote?.change, ofSymbol: symbol)
        // One tile at the most has the ring, and the keys act on it (A122).
        let isTileSelected = markedSymbol == symbol
        let canRemove = (set?.canEditSymbols == true)
        let removeTip: String
        if let set {
            if let fillWhy = set.fillReason.map(explained) {
                removeTip = fillWhy
            } else {
                removeTip = localizer.format("charts.removeFromSetTip", symbol, set.localizedDisplayName(using: localizer))
            }
        } else {
            removeTip = ""
        }

        var tile = ChartsGridTileViewModel(
            hostId: hostId,
            tileIndex: tileIndex,
            symbol: symbol,
            name: chartName(forSymbol: symbol),
            isReadOnlyIndex: isIdx,
            isDelayed: quote?.feedKind.isDelayed == true || (!replayEngine.isReplaying && market.hasLateCandles(chartContract(forSymbol: symbol))),
            isFrozen: tileFrozen,
            frozenStatusText: tileFrozen ? localizer.string("common.frozen") : nil,
            frozenTooltip: isFrozen ? localizer.string("chartsPage.frozenTip") : standingHelp(quote) ?? localizer.string("common.frozenHelp"),
            cell: cell,
            renderMode: renderMode,
            isSelected: isTileSelected,
            isLensFocused: isFocused,
            isLensPinned: isFocused && chartsGridState.pinnedLensIndex == tileIndex,
            interval: effectiveIv,
            isIntervalFixedBySync: chartsGridState.isIntervalSynced,
            intervalTooltip: (chartsGridState.isIntervalSynced && renderMode == .miniSparkline)
                ? localizer.string("charts.intervalSyncedTip")
                : localizer.string("charts.tileRangeIntervalTip"),
            lastText: KeelFormat.price(quote?.shownPrice, upTo: dp),
            changePercentText: localizer.closeInPlaceOfChange(quote) ?? KeelFormat.percent(quote?.changePercent, decimals: 2, signed: true),
            tone: tone,
            colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
            canRemoveFromSet: canRemove,
            removeTooltip: removeTip,
            bars: bars,
            frame: frame,
            readout: readout,
            countdownOrStatusText: countdownText,
            horizontalLevels: tileLevels,
            syncedCrosshair: syncedCrosshair,
            // Short: a tile can be narrow, and its text has one line there.
            messageText: series.status == .refused(.notConnected) ? noConnectionText : shortHistoryNote(series) ?? chartSeriesMessage(series),
            endsNow: series.endsNow,
            closeBefore: series.closeBefore,
            barsBefore: series.barsBefore,
            haltedTooltip: !tileFrozen && isTradingHalted(contract) ? localizer.haltedHelp(symbol) : nil,
            lineTone: quote?.change != nil ? tone : GalleryDay(
                of: bars, closeBefore: series.closeBefore, lacksEnd: false, today: chartSchedule(forSymbol: symbol).tradeDate(at: clock.now),
                message: nil, schedule: chartSchedule(forSymbol: symbol)
            ).tone(previousClose: quote?.previousClose, symbol: symbol),
            rangeId: effectiveRangeId,
            intervalButtonLabel: ChartIntervalCatalog.compactButtonLabel(
                intervalId: effectiveIv.rawValue,
                rangeId: effectiveRangeId,
                using: localizer
            ),
            viewedPart: resolvedViewedPart,
            automaticBarCount: automaticBarCount
        )
        let priceNow = priceOfNow(of: contract, quote: quote, key: series.key)
        if case .running(let price) = priceNow { tile.runningPrice = price }
        tile.lacksPrice = priceNow.isMissing
        tile.asOfText = asOfOldPrice(quote)
        return tile
    }

    private func resolveActiveCrosshairSyncMoment() -> SyncedCrosshairMoment? {
        if let gridMoment = chartsGridState.syncedCrosshairTime {
            return gridMoment
        }
        if let chartHov = tradeChartState.hover,
           let day = chartHov.date,
           let min = chartHov.minuteOfDayET {
            return SyncedCrosshairMoment(
                sourceSymbol: navigation.activeSymbol,
                date: day,
                minuteOfDayET: min
            )
        }
        return nil
    }

    private func buildAddSymbolPopover(
        activeSet: WatchlistSet?,
        currentTileCount: Int
    ) -> ChartsAddSymbolPopoverViewModel {
        let isOpen = (overlays.popover?.id == ChartsAddSymbolPopoverViewModel.popoverId)
        let trimmed = chartsGridState.addQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingSymbols = Set(activeSet?.symbols ?? [])

        let answer = trimmed.isEmpty ? .ready([], asOf: clock.now) : market.searchReading(trimmed)
        let matches = SymbolRanking.ranked(
            (answer.value ?? []).filter { $0.kind != .option }.sorted { $0.symbol < $1.symbol },
            typed: trimmed, keepsUnmatched: true, symbol: \.symbol, name: \.name
        ).prefix(7)
        let statusText: String?
        switch answer {
        case .ready: statusText = nil
        case .waiting: statusText = localizer.string("charts.searching")
        case .refused(let error): statusText = refusalText(for: error)
        }

        let highlighted = ReturnInField.highlight(
            typed: trimmed,
            rows: matches.map { .init(id: $0.symbol, symbol: $0.symbol, canBeTaken: !existingSymbols.contains($0.symbol)) },
            pointedAt: chartsAddPointedSymbol
        )
        let setName = activeSet?.localizedDisplayName(using: localizer) ?? localizer.string("charts.theSet")
        let rows: [ChartsAddSymbolCandidateViewModel] = matches.map { inst in
            let inSet = existingSymbols.contains(inst.symbol)
            let kindLabel: String
            switch inst.kind {
            case .stock: kindLabel = localizer.string("watchlist.kind.stock")
            case .etf: kindLabel = "ETF"
            case .index: kindLabel = localizer.string("watchlist.kind.indexReadOnly")
            case .option: kindLabel = localizer.string("watchlist.kind.option")
            }
            return ChartsAddSymbolCandidateViewModel(
                symbol: inst.symbol,
                name: inst.name,
                kindLabel: kindLabel,
                isAlreadyInSet: inSet,
                isHighlighted: inst.symbol == highlighted,
                tooltip: inSet
                    ? localizer.format("watchlist.alreadyInList", setName)
                    : localizer.format("watchlist.addMatchToTip", inst.symbol, setName)
            )
        }

        let footer = currentTileCount < ChartsGridViewModel.maxTiles
            ? localizer.format(
                "charts.addFooter",
                activeSet?.localizedDisplayName(using: localizer) ?? localizer.string("charts.setWord"),
                KeelFormat.integer(currentTileCount),
                KeelFormat.integer(ChartsGridViewModel.maxTiles)
            )
            : localizer.string("charts.setFull")
        return ChartsAddSymbolPopoverViewModel(
            isOpen: isOpen,
            query: chartsGridState.addQuery,
            candidates: rows,
            hasNoMatches: !trimmed.isEmpty && rows.isEmpty && statusText == nil,
            statusText: statusText,
            footerText: footer
        )
    }

    /// Another set is shown: the pinned tile was one of the old set, and the mark it had goes back, so that the next Esc does something.
    func letGoOfChartsLens() {
        chartsGridState.hoveredLensIndex = nil
        chartsGridState.pinnedLensIndex = nil
        updateChartsTransientMarker()
    }

    private func updateChartsTransientMarker() {
        let hasPinnedLens = chartsGridState.isLensEnabled && chartsGridState.pinnedLensIndex != nil
        if hasPinnedLens {
            setActiveTransientTool("charts.lens")
        } else if overlays.activeTransientToolId == "charts.lens" {
            setActiveTransientTool(nil)
        }
    }
}

// MARK: - A04: the Charts page, built at once

/// A price line of a chart tile: the average cost, a working order, an alert or the open order ticket.
public struct ChartTilePriceLine: Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: ChartPriceLevelKind
    public let price: Double
    public let label: String
    public let side: OrderSide?
    public let hasBellIcon: Bool
    public let tooltip: String
}

/// What a tile with candles shows besides its view model.
public struct ChartTileContext: Sendable, Hashable {
    public let previousClose: Double?
    public let lastPrice: Double?
    public let schedule: SessionSchedule
    /// The session outside regular hours, for the head of the tile.
    public let sessionTag: String?
    public let lines: [ChartTilePriceLine]
    /// The trade date of now, for candles of an earlier one.
    public var today: TradeDate?

    public init(
        previousClose: Double?,
        lastPrice: Double?,
        schedule: SessionSchedule,
        sessionTag: String?,
        lines: [ChartTilePriceLine]
    ) {
        self.previousClose = previousClose
        self.lastPrice = lastPrice
        self.schedule = schedule
        self.sessionTag = sessionTag
        self.lines = lines
    }
}

extension KeelStore {
    /// The Charts page from the lists the store holds, without waiting for the list store (`ChartsPageViewController`).
    public func chartsGridViewModelImmediate(
        box: ChartBox,
        availableTabsWidth: Double? = nil,
        includeMainPage: Bool = true,
        skipPopOutSetIds: Set<String> = []
    ) -> ChartsGridViewModel {
        buildChartsGridViewModel(
            box: box,
            explicitTabsWidth: availableTabsWidth,
            watchlistSnapshot: WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId),
            includeMainPage: includeMainPage,
            skipPopOutSetIds: skipPopOutSetIds
        )
    }

    /// Takes over the bar under the pointer, or none, so that the other tiles mark the same moment (`Sync`,
    /// `Crosshair`). It moves with the pointer: the page asks its tiles again instead of building everything anew.
    @discardableResult
    public func setChartsCrosshairBar(symbol: String, bar: Bar?) -> Bool {
        var moment: SyncedCrosshairMoment?
        if let bar, chartsGridState.isCrosshairSynced {
            let wall = EasternWallTime(date: bar.timestamp)
            moment = SyncedCrosshairMoment(
                sourceSymbol: symbol,
                date: wall.calendarDate,
                minuteOfDayET: Double(wall.minuteOfDay) + Double(wall.second) / 60.0
            )
        }
        guard chartsGridState.syncedCrosshairTime != moment else { return false }
        chartsGridState.syncedCrosshairTime = moment
        return true
    }

    /// The bar of `tile` that holds the moment another tile points at; nil when there is none or it is out of sight.
    /// `shown` are the bars in sight when the user scrolled the tile.
    public func chartsLinkedBarIndex(in tile: ChartsGridTileViewModel, shown: ClosedRange<Int>? = nil) -> Int? {
        let shown = shown ?? tile.frame.fromIndex...max(tile.frame.fromIndex, tile.frame.toIndex)
        guard chartsGridState.isCrosshairSynced, let moment = chartsGridState.syncedCrosshairTime,
              let index = ChartGeometry.indexAtTime(
                  bars: tile.bars,
                  wallTime: moment.wallTime,
                  extendedHours: tradeChartState.showExtendedHours,
                  schedule: chartSchedule(forSymbol: tile.symbol)
              ),
              tile.bars.indices.contains(index),
              shown.contains(index) else {
            return nil
        }
        return index
    }

    // MARK: - What the Visible Tiles Need (`PLAN.md` A17)

    /// The host of the tiles on the page itself; a window's is the id of its set.
    static let chartsPageHostId = ChartsGridViewModel.mainHostId

    private func chartsTileSubject(symbol: String, interval: ChartsGridInterval) -> ChartViewedPart.Subject {
        ChartViewedPart.Subject(
            symbol: symbol,
            intervalId: interval.rawValue,
            showsExtendedHours: tradeChartState.showExtendedHours,
            replayedDay: replayEngine.isReplaying ? replayEngine.moment.tradeDate : nil
        )
    }

    private func chartsTileViewedPart(for id: ChartsTileSeriesId) -> ChartViewedPart? {
        guard let part = chartsGridState.tileViewedParts[id],
              part.subject == chartsTileSubject(symbol: id.symbol, interval: id.interval) else {
            return nil
        }
        return part
    }

    private func chartsTileSelection(hostId: String, symbol: String) -> (interval: ChartsGridInterval, rangeId: ChartRangeId?) {
        if hostId == Self.chartsPageHostId {
            if !chartsGridState.isIntervalSynced, let ownIv = chartsGridState.perSymbolIntervals[symbol] {
                return (ownIv, chartsGridState.perSymbolRanges[symbol])
            }
            return (chartsGridState.toolbarInterval, chartsGridState.toolbarRange)
        }
        if let win = chartsGridState.poppedOutWindows.first(where: { $0.setId == hostId }) {
            if !chartsGridState.isIntervalSynced, let ownIv = win.perSymbolIntervals?[symbol] {
                return (ownIv, win.perSymbolRanges?[symbol])
            }
            return (win.interval ?? .minute5, win.rangeId)
        }
        return (.minute5, nil)
    }

    private func chartsTileRequest(
        _ contract: Contract,
        interval: ChartsGridInterval,
        rangeId: ChartRangeId? = nil,
        viewedPart: ChartViewedPart? = nil,
        renderMode: ChartsGridTileRenderMode,
        cellWidth: Double
    ) -> ChartSeriesRequest {
        let width = renderMode == .detailedCandles ? max(60.0, cellWidth - 46.0) : max(40.0, cellWidth - 2.0)
        var request = ChartSeriesRequest(
            contract: contract,
            spec: interval.spec,
            range: rangeId.map(ChartRangeCatalog.spec(for:)),
            extendedHours: tradeChartState.showExtendedHours,
            visibleCount: Self.fittingBarCount(plotWidth: width, interval: interval.barInterval, zoomLevel: 0),
            schedule: chartSchedule(for: contract)
        )
        if let viewedPart {
            request.visibleCount = max(request.visibleCount, viewedPart.barCount)
            request.isZoomedOut = true
            request.firstBar = viewedPart.followsNewest ? nil : viewedPart.firstBar
        }
        request.warmUpCount = settings.showMovingAverages ? (tradeChartState.enabledMovingAverages.max() ?? 0) : 0
        // The small line shows the whole day when no range is active and the interval is intraday.
        request.needsWholeDay = renderMode == .miniSparkline && rangeId == nil && interval.barInterval.isIntraday
        return request
    }

    /// The user reached the left end of a tile: older candles join there, as on the chart of Trade.
    public func showOlderChartsTileBars(for tile: ChartsGridTileViewModel) {
        guard tile.renderMode == .detailedCandles, let contract = chartContract(forSymbol: tile.symbol) else { return }
        let id = ChartsTileSeriesId(hostId: tile.hostId, symbol: tile.symbol, interval: tile.interval)
        var request = chartsTileRequest(
            contract,
            interval: tile.interval,
            rangeId: tile.rangeId,
            viewedPart: chartsTileViewedPart(for: id),
            renderMode: tile.renderMode,
            cellWidth: tile.cell.width
        )
        request.olderCount = chartsGridState.olderBars[id]?.count ?? 0
        // Those asked for last time are on their way, or there are no older ones.
        let key = chartSeriesKey(request)
        let shown = chartSeries(request, quote: nil).bars.count
        let available = market.bars(key).value?.count ?? 0
        var older = chartsGridState.olderBars[id] ?? ChartsTileOlderBars(shownBefore: shown)
        guard shown > 0, (shown >= older.shownBefore + older.count && available > shown) || market.mayHaveOlderBars(key) else { return }
        older.count += request.visibleCount
        chartsGridState.olderBars[id] = older
        request.olderCount = older.count
        loadOlderBars(for: request)
        notifyT16StateChanged()
    }

    /// A tile that is not seen any more, or shows another interval, begins with its newest candles again.
    private func forgetOlderBars(of hostId: String, except tiles: [ChartsGridTileViewModel]) {
        let shown = Set(tiles.map { ChartsTileSeriesId(hostId: $0.hostId, symbol: $0.symbol, interval: $0.interval) })
        let goneOlder = chartsGridState.olderBars.keys.filter { $0.hostId == hostId && !shown.contains($0) }
        goneOlder.forEach { chartsGridState.olderBars[$0] = nil }
        let goneViewed = chartsGridState.tileViewedParts.keys.filter { $0.hostId == hostId && !shown.contains($0) }
        goneViewed.forEach { chartsGridState.tileViewedParts[$0] = nil }
    }

    /// The window of the set `setId` was closed or hidden.
    public func releaseChartsWindow(setId: String) {
        forgetOlderBars(of: setId, except: [])
        // While Keel is locked the window stays where it is: covered or minimized as before.
        if !chartsGridState.poppedOutWindows.contains(where: { $0.setId == setId }) { chartsWindowsOutOfSight.remove(setId) }
        market.release(MarketSurface("charts.window.\(setId)"))
    }

    /// The tiles of the page, or of the window of the set `windowSetId`, that can be seen now; an empty list when they are hidden.
    public func setChartsTilesVisible(_ tiles: [ChartsGridTileViewModel], setId: String?, windowSetId: String? = nil) {
        let surface = windowSetId.map { MarketSurface("charts.window.\($0)") } ?? .chartsGrid
        let set = watchlists.first { $0.id == (windowSetId ?? setId) }
        forgetOlderBars(of: windowSetId ?? Self.chartsPageHostId, except: tiles)
        var needs: Set<MarketNeed> = []
        if let code = set?.scannerPreset?.rawValue, setId != nil || windowSetId != nil { needs.insert(.scan(code)) }
        if !tiles.isEmpty, chartsGridState.arrangeMode != .myOrder {
            // The order depends on the quotes of the whole set.
            needs.formUnion((set?.symbols ?? []).compactMap(chartContract(forSymbol:)).map { .quote($0) })
        }
        for tile in tiles {
            guard let contract = chartContract(forSymbol: tile.symbol) else { continue }
            needs.insert(.quote(contract))
            // The hours of its contract shade its candles.
            needs.insert(.facts(contract.symbol))
            needs.insert(.pastSessions(contract))
            let seriesId = ChartsTileSeriesId(hostId: tile.hostId, symbol: tile.symbol, interval: tile.interval)
            var request = chartsTileRequest(
                contract,
                interval: tile.interval,
                rangeId: tile.rangeId,
                viewedPart: tile.renderMode == .detailedCandles ? chartsTileViewedPart(for: seriesId) : nil,
                renderMode: tile.renderMode,
                cellWidth: tile.cell.width
            )
            if tile.renderMode == .detailedCandles {
                request.olderCount = chartsGridState.olderBars[seriesId]?.count ?? 0
            }
            needs.formUnion(chartSeriesNeeds(request))
        }
        if !tiles.isEmpty { refreshReplayNeeds() }
        // A tile keeps its line before a symbol that is read for the order alone.
        let shown = Set(tiles.compactMap { chartContract(forSymbol: $0.symbol)?.symbol })
        market.setOutOfSight(Set(needs.compactMap { $0.quoted?.contract.symbol }).subtracting(shown), for: surface)
        market.setNeeds(needs, for: surface)
    }

    /// Prices, session and lines for the candles of `tile`.
    public func chartTileContext(for tile: ChartsGridTileViewModel) -> ChartTileContext {
        let schedule = chartSchedule(forSymbol: tile.symbol)
        let moment = replayEngine.moment
        let session = schedule.session(at: moment.isLive ? clock.now : moment.timestamp)
        let quote = chartQuote(forSymbol: tile.symbol)
        var context = ChartTileContext(
            previousClose: quote?.previousClose,
            lastPrice: quote?.last ?? tile.runningPrice,
            schedule: schedule,
            sessionTag: session == .regular ? nil : phraseBook.sessionName(session),
            lines: tile.renderMode == .detailedCandles ? chartTilePriceLines(symbol: tile.symbol) : []
        )
        context.today = chartToday(chartSchedule(forSymbol: tile.symbol))
        return context
    }

    /// Keeps the lens on this tile (`Pin Lens Here`).
    public func pinChartsLens(at index: Int) {
        let act = LoggedAct(log, "pin-charts-lens", ["index": index]); defer { act.end() }
        guard chartsGridState.isLensEnabled, chartsGridState.pinnedLensIndex != index else { act.no("chartsGridState.isLensEnabled, chartsGridState.pinnedLensIndex != index"); return }
        chartsGridState.pinnedLensIndex = index
        chartsGridState.hoveredLensIndex = index
        updateChartsTransientMarker()
        notifyT16StateChanged()
    }

    /// Takes `symbol` out of a set that need not be the one on the page: it can be in a window of its own.
    public func removeChartsSymbol(_ symbol: String, fromSetId setId: String) async {
        let act = LoggedAct(log, "remove-charts-symbol", ["symbol": symbol, "setId": setId]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard watchlists.first(where: { $0.id == setId })?.canEditSymbols == true,
              (await act.attempt("remove symbol") { try await watchlistStore.removeSymbol(symbol, fromListId: setId) }) != nil else { act.no("watchlists.first(where: { $0.id == setId })?.canEditSymbols == true, (await log.attempt..."); return }
        await refreshT16UndoAndWatchlists()
    }

    /// The pointer is on this row of the symbols found.
    public func highlightChartsAddSymbol(_ symbol: String) {
        guard chartsAddPointedSymbol != symbol else { return }
        chartsAddPointedSymbol = symbol
        notifyT16StateChanged()
    }

    /// Puts the set at `from` in the place of the one at `to`; hidden sets keep theirs, and one Undo takes it back.
    public func moveChartsSetTab(shownIds: [String], from: Int, to: Int) async {
        let act = LoggedAct(log, "move-charts-set-tab", ["from": from, "to": to]); defer { act.end() }
        guard shownIds.indices.contains(from), shownIds.indices.contains(to), from != to else { act.no("shownIds.indices.contains(from), shownIds.indices.contains(to), from != to"); return }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("move visible list") { try await watchlistStore.moveVisibleList(shownIds: shownIds, from: from, to: to) }
        await refreshT16UndoAndWatchlists()
    }

    /// Lets the chosen tile follow a symbol chosen elsewhere (the sidebar, the quick search), so that only one is marked.
    public func alignChartsTileWithSelection() {
        guard !isBellPreviewActive else { return }
        switch selection {
        case .symbol(let symbol), .index(let symbol):
            if chartsGridState.selectedTileSymbol != symbol {
                chartsGridState.selectedTileSymbol = symbol
            }
        case nil:
            break
        default:
            chartsGridState.selectedTileSymbol = nil
        }
    }
}
