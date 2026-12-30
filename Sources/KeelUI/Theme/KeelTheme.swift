import AppKit
import KeelCore
import KeelDomain

/// Semantic foreground tone used across labels, table cells, and readouts (`GLASS-KIT.md` §3, §4.5).
public enum KeelTextTone: String, Sendable, Hashable, Codable, CaseIterable {
    case primary
    case muted
    case faint
    case accent
    case rise
    case fall
    case warning
    case onTint
    case onGlass
    case onGlassSecondary
}

/// Liquid Glass surface category (`GLASS-KIT-SPEC.md`, `MACOS27-MEASURED.md`).
public enum KeelGlassKind: String, Sendable, Hashable, Codable, CaseIterable {
    case capsule
    case floatingPanel
    case chip
    case inspectorPane
    case menu
    case popover
    case alert
    case tintedPrimary
    case tintedRise
    case tintedFall
}

/// Value configuration of visual & accessibility presentation flags (`GLASS-KIT.md` §3, `LIQUID-GLASS-RULES.md`).
///
/// Holds no global mutable state of the app: views receive a `KeelTheme` value and resolve dynamic `NSColor`s
/// against their current `NSAppearance`.
public struct KeelTheme: Sendable, Hashable, Codable {
    public static let `default` = KeelTheme()

    public var riseAndFallSwapped: Bool
    public var glassLevel: LiquidGlassLevel
    public var reduceTransparency: Bool
    public var increaseContrast: Bool
    public var showBorders: Bool
    public var reduceMotion: Bool
    public var isWindowInactive: Bool
    /// What stands on a popover, a menu or a question is written in the ink of the glass (`--ink`), white in dark.
    public private(set) var isOnGlass = false

    /// The same look for the words and buttons on a card of glass.
    public var onGlass: KeelTheme {
        var theme = self
        theme.isOnGlass = true
        return theme
    }

    /// What stands inside a window card, sheet, Settings group, or preview panel: in light mode, capsules with several
    /// choices get `choiceGround` (`rgba(30, 46, 74, 0.095)`) so the white lens stands out.
    public private(set) var isOnChoiceSurface = false

    /// The same look for controls standing inside a sheet, window card, Settings group, or preview panel.
    public var onChoiceSurface: KeelTheme {
        var theme = self
        theme.isOnChoiceSurface = true
        return theme
    }

    public init(
        riseAndFallSwapped: Bool = false,
        glassLevel: LiquidGlassLevel = .default,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        showBorders: Bool = false,
        reduceMotion: Bool = false,
        isWindowInactive: Bool = false
    ) {
        self.riseAndFallSwapped = riseAndFallSwapped
        self.glassLevel = glassLevel
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.showBorders = showBorders
        self.reduceMotion = reduceMotion
        self.isWindowInactive = isWindowInactive
    }

    // MARK: - Animation Durations (Respecting Reduce Motion)

    public var reorderAnimationDuration: TimeInterval {
        reduceMotion ? 0.0 : KeelMetrics.reorderAnimationDuration
    }

    public var tickFlashDuration: TimeInterval {
        reduceMotion ? 0.0 : KeelMetrics.tickFlashDuration
    }

    public var popoverAnimationDuration: TimeInterval {
        reduceMotion ? 0.0 : KeelMetrics.popoverAnimationDuration
    }

    public var sheetAnimationDuration: TimeInterval {
        reduceMotion ? 0.0 : KeelMetrics.sheetAnimationDuration
    }

    public var switchAnimationDuration: TimeInterval {
        reduceMotion ? 0.0 : KeelMetrics.switchAnimationDuration
    }

    // MARK: - Content & Chrome Dynamic Colors (`Graphite` Palette)

    /// Primary opaque content background (`--bg`: `#16161C` dark, `#F4F6F4` light).
    public var background: NSColor {
        dynamicColor(
            dark: srgb(0x16, 0x16, 0x1C),
            light: srgb(0xF4, 0xF6, 0xF4)
        )
    }

    /// Sidebar opaque background for the main window and Settings (`--side`: `#101015` dark, `#EAEDEA` light; `#0E0E10` / `#F4F6F4` in Increase Contrast).
    public var sidebarBackground: NSColor {
        dynamicColor(
            dark: srgb(0x10, 0x10, 0x15),
            light: srgb(0xEA, 0xED, 0xEA),
            highContrastDark: srgb(0x0E, 0x0E, 0x10),
            highContrastLight: srgb(0xF4, 0xF6, 0xF4)
        )
    }

    /// Card, sheet, and elevated tile surface (`--panel`: `#1E1E25` dark, `#FFFFFF` light).
    public var panel: NSColor {
        dynamicColor(
            dark: srgb(0x1E, 0x1E, 0x25),
            light: srgb(0xFF, 0xFF, 0xFF)
        )
    }

    /// Sunk inset well, input background, and day-group banner (`--sunk`: `#27272F` dark, `#E9ECE9` light).
    public var sunk: NSColor {
        dynamicColor(
            dark: srgb(0x27, 0x27, 0x2F),
            light: srgb(0xE9, 0xEC, 0xE9)
        )
    }

    /// Ground veil for non-regular session bands on candle charts (weekend, early, overnight, pre-market, after-hours; `A243`).
    public var sessionBand: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.018),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.011),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.06),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.05)
        )
    }

    /// Uniform toolbar / sticky table-header band (`--edge-bg`: `#1C1C23` dark, `#F4F6F4` light).
    public var edgeBand: NSColor {
        dynamicColor(
            dark: srgb(0x1C, 0x1C, 0x23),
            light: srgb(0xF4, 0xF6, 0xF4)
        )
    }

    /// Fill of a button, a pop-up, a segmented control, a tag (`--ctl`). Translucent and without a border: it takes the tone of what it lies on.
    /// Dim it with `faded(by:)`, not with `withAlphaComponent`, which would make it solid white or black.
    public var controlFill: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.13),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.075),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.2),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.13)
        )
    }

    /// Fill of a field, a tab bar, a chip, a disabled button (`--ctl-f`). Translucent, like `controlFill`.
    public var controlSubtleFill: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.055),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.055),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.1),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.07)
        )
    }

    /// Track of a meter, a slider or a progress bar (`--ctl-t`).
    public var controlTrack: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.12),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.09),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.26),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.2)
        )
    }

    /// Fill of the search field on side bar glass (`--ctl-s`).
    public var sidebarSearchFill: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.25),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.015)
        )
    }

    /// Light on the upper and lower rim of a search field (`--rim-s`).
    public var fieldRim: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.18),
            light: srgb(0xFF, 0xFF, 0xFF, alpha: 0.6)
        )
    }

    /// Fill of a group of rows in a form (`--box`).
    public var groupBox: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.019),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.034)
        )
    }

    /// Line below the head of a table (`--th-line`).
    public var tableHeaderLine: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.125),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.105),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.5),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.5)
        )
    }

    /// Fill of a help tag (`--tip-bg`).
    public var tooltipFill: NSColor {
        dynamicColor(
            dark: srgb(0x32, 0x32, 0x3A),
            light: srgb(0xF1, 0xF3, 0xF1)
        )
    }

    /// Edge of a control. The controls have none: only Show Borders and Increase Contrast of macOS ask for one (`--bord`, `--bord-c`).
    public var controlEdge: NSColor? {
        guard increaseContrast || showBorders else { return nil }
        return dynamicColor(
            dark: srgb(0xE6, 0xE6, 0xEA, alpha: 0.3),
            light: srgb(0x1D, 0x1D, 0x1F, alpha: 0.3),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.55),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.55)
        )
    }

    /// Lifted item surface while dragging (`cr-lift`: `#34343C` dark, `#FFFFFF` light).
    public var liftedSurface: NSColor {
        dynamicColor(
            dark: srgb(0x34, 0x34, 0x3C),
            light: srgb(0xFF, 0xFF, 0xFF)
        )
    }

    /// Primary structural rule and border (`--line`: `#32323B` dark, `#DCE0DC` light).
    public var line: NSColor {
        dynamicColor(
            dark: srgb(0x32, 0x32, 0x3B),
            light: srgb(0xDC, 0xE0, 0xDC),
            highContrastDark: srgb(0x6C, 0x6C, 0x74),
            highContrastLight: srgb(0x8C, 0x8C, 0x95)
        )
    }

    /// Subtle form/table hairline (`--sep`).
    public var separator: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.1),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.09),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.42),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.42)
        )
    }

    /// Column header vertical separator (`--th-sep`, `MACOS27-MEASURED.md` §4).
    public var tableHeaderSeparator: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.17),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.1),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.5),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.45)
        )
    }

    /// Chart plot grid line (`--grid`: `#212129` dark, `#E9EDE9` light).
    public var grid: NSColor {
        dynamicColor(
            dark: srgb(0x21, 0x21, 0x29),
            light: srgb(0xE9, 0xED, 0xE9),
            highContrastDark: srgb(0x3A, 0x3A, 0x40),
            highContrastLight: srgb(0xC9, 0xC9, 0xD0)
        )
    }

    /// Alternating wide-table row stripe (`--alt`, `MACOS27-MEASURED.md` §4: white 4.7% dark).
    public var alternatingRow: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.047),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.03)
        )
    }

    /// Primary content text (`--text`: `#E6E6EA` dark, `#1D1D1F` light; never dimmed when window is inactive).
    public var text: NSColor {
        dynamicColor(
            dark: isOnGlass ? srgb(0xFF, 0xFF, 0xFF) : srgb(0xE6, 0xE6, 0xEA),
            light: srgb(0x1D, 0x1D, 0x1F),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF),
            highContrastLight: srgb(0x00, 0x00, 0x00)
        )
    }

    /// Secondary label text (`--muted`: `#9C9CA3` dark, `#6B6B70` light; >= 4.6:1 contrast).
    public var muted: NSColor {
        dynamicColor(
            dark: srgb(0x9C, 0x9C, 0xA3),
            light: srgb(0x6B, 0x6B, 0x70),
            highContrastDark: srgb(0xCD, 0xCD, 0xD3),
            highContrastLight: srgb(0x3B, 0x3B, 0x41)
        )
    }

    /// Tertiary decoration text (`--faint`: passes >= 3:1 contrast).
    public var faint: NSColor {
        dynamicColor(
            dark: srgb(0x7C, 0x7C, 0x84),
            light: srgb(0x85, 0x85, 0x8B),
            highContrastDark: srgb(0xA9, 0xA9, 0xB1),
            highContrastLight: srgb(0x56, 0x56, 0x5D)
        )
    }

    /// Foreground ink on Liquid Glass (`--ink`).
    public var glassInk: NSColor {
        let inactive = isWindowInactive
        return dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: inactive ? 0.64 : 1.0),
            light: srgb(0x1D, 0x1D, 0x1F, alpha: inactive ? 0.64 : 1.0),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: inactive ? 0.72 : 1.0),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: inactive ? 0.72 : 1.0)
        )
    }

    /// Placeholders, headings of menus and other secondary words on glass (`--ink2`); a label beside a value is `glassLabel`.
    public var glassSecondaryInk: NSColor {
        let inactive = isWindowInactive
        return dynamicColor(
            dark: srgb(0xB4, 0xB4, 0xB9, alpha: inactive ? 0.50 : 1.0),
            light: srgb(0x55, 0x55, 0x5A, alpha: inactive ? 0.50 : 1.0),
            highContrastDark: srgb(0xD0, 0xD0, 0xD6, alpha: inactive ? 0.62 : 1.0),
            highContrastLight: srgb(0x3B, 0x3B, 0x41, alpha: inactive ? 0.62 : 1.0)
        )
    }

    /// The number beside the chosen tab (`--lq-n-on`).
    public var glassChosenCountInk: NSColor {
        let inactive = isWindowInactive
        return dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: inactive ? 0.56 : 0.88),
            light: srgb(0x55, 0x55, 0x5A, alpha: inactive ? 0.50 : 1.0),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: inactive ? 0.72 : 1.0),
            highContrastLight: srgb(0x3B, 0x3B, 0x41, alpha: inactive ? 0.62 : 1.0)
        )
    }

    /// Labels on glass and in the side bar (`--muted-g`).
    public var glassLabel: NSColor {
        dynamicColor(
            dark: srgb(0x9C, 0x9C, 0xA3),
            light: srgb(0x62, 0x62, 0x67),
            highContrastDark: srgb(0xCD, 0xCD, 0xD3),
            highContrastLight: srgb(0x3B, 0x3B, 0x41)
        )
    }

    /// Content marks, links, sidebar icons, and focus ring (`--accent`: `#86ABE2` dark, `#3D6DB3` light).
    public var accent: NSColor {
        if isWindowInactive {
            return muted
        }
        return dynamicColor(
            dark: srgb(0x86, 0xAB, 0xE2),
            light: srgb(0x3D, 0x6D, 0xB3),
            highContrastDark: srgb(0xA9, 0xC8, 0xF7),
            highContrastLight: srgb(0x1F, 0x4C, 0x8F)
        )
    }

    /// Links and other words in the accent colour (`--accent-ink`); `accent` is for icons and marks.
    public var accentInk: NSColor {
        if isWindowInactive { return muted }
        return dynamicColor(
            dark: srgb(0x86, 0xAB, 0xE2),
            light: srgb(0x2F, 0x5A, 0x9A),
            highContrastDark: srgb(0xA9, 0xC8, 0xF7),
            highContrastLight: srgb(0x1F, 0x4C, 0x8F)
        )
    }

    /// Soft accent chip fill (`--accent-soft`: `#1D2A40` dark, `#E1EAF7` light).
    public var accentSoft: NSColor {
        dynamicColor(
            dark: srgb(0x1D, 0x2A, 0x40),
            light: srgb(0xE1, 0xEA, 0xF7)
        )
    }

    /// System accent fill for default buttons, switches, checkboxes, value segments, and focused rows (`--tint`: `#3D6DB3`).
    public var tint: NSColor {
        if isWindowInactive {
            return dynamicColor(
                dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.26),
                light: srgb(0x00, 0x00, 0x00, alpha: 0.2)
            )
        }
        return dynamicColor(
            dark: srgb(0x3D, 0x6D, 0xB3),
            light: srgb(0x3D, 0x6D, 0xB3),
            highContrastDark: srgb(0x2B, 0x56, 0x99),
            highContrastLight: srgb(0x1F, 0x4C, 0x8F)
        )
    }

    /// Foreground on `tint` (`--on-tint`).
    public var onTint: NSColor {
        if isWindowInactive {
            return text
        }
        return srgb(0xFF, 0xFF, 0xFF)
    }

    /// Soft selection background (`--sel`: `#233352` dark, `#DCE5F3` light).
    public var selectionSoft: NSColor {
        if isWindowInactive {
            return selectedRowUnfocused
        }
        return dynamicColor(
            dark: srgb(0x23, 0x33, 0x52),
            light: srgb(0xDC, 0xE5, 0xF3)
        )
    }

    /// Focused row selection background (`--sel-row`).
    public var selectedRowFocused: NSColor {
        isWindowInactive ? selectedRowUnfocused : tint
    }

    /// Unfocused or inactive row selection background (`--sel-row-dim`).
    public var selectedRowUnfocused: NSColor {
        dynamicColor(
            dark: srgb(0x35, 0x35, 0x3B),
            light: srgb(0xDD, 0xDF, 0xDD),
            highContrastDark: srgb(0x58, 0x58, 0x5A),
            highContrastLight: srgb(0xC4, 0xC4, 0xC6)
        )
    }

    /// Current or highlighted row on any surface: the sidebar, a popover, a settings list (`--sel-row-dim` as the design has it).
    /// Translucent, so it is lighter than whatever it lies on. `selectedRowUnfocused` is the opaque one, for fills that cover text.
    public var selectedRowOverlay: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.135),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.095),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.26),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.2)
        )
    }

    /// The flat ground of the toolbar's controls (`--tb-well`): a quiet fill without a rim or a shadow, in light too (A60).
    public var toolbarWell: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.10),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.06),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.18),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.12)
        )
    }

    /// The opaque ground and the edge of the panel that opens on the search field (`--pal-fill`, `--pal-edge`, A60).
    public var searchPanelFill: NSColor { dynamicColor(dark: srgb(0x2B, 0x2B, 0x33), light: srgb(0xFF, 0xFF, 0xFF)) }
    public var searchPanelEdge: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.20),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.16),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.6),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.6)
        )
    }

    /// Hover overlay (`--hov`).
    public var hoverOverlay: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.08),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.06)
        )
    }

    /// Pressed overlay (`--press`).
    public var pressOverlay: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.11),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.09)
        )
    }

    /// Keyboard focus ring (`--focus`).
    public var focusRing: NSColor {
        dynamicColor(
            dark: srgb(0x86, 0xAB, 0xE2, alpha: 0.72),
            light: srgb(0x3D, 0x6D, 0xB3, alpha: 0.6),
            highContrastDark: srgb(0xC9, 0xDD, 0xFB),
            highContrastLight: srgb(0x1F, 0x4C, 0x8F)
        )
    }

    /// Modal sheet & confirmation alert backdrop scrim (`--scrim`).
    public var scrim: NSColor {
        dynamicColor(
            dark: srgb(0x00, 0x00, 0x00, alpha: 0.45),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.22)
        )
    }

    // MARK: - Semantic Green / Red / Warning and Rise/Fall Swap (`ud-swap`)

    /// Unswapped green for text, icons and thin lines (`--c-g-ink`); `baseGreenFill` is the one for areas and candles.
    public var baseGreen: NSColor {
        dynamicColor(
            dark: srgb(0x4C, 0xC4, 0x7F),
            light: srgb(0x17, 0x69, 0x3A),
            highContrastDark: srgb(0x6F, 0xE3, 0xA2),
            highContrastLight: srgb(0x0E, 0x63, 0x33)
        )
    }

    public var baseGreenSoft: NSColor {
        dynamicColor(
            dark: srgb(0x1B, 0x34, 0x2A),
            light: srgb(0xE4, 0xF0, 0xE9)
        )
    }

    /// Red for the text and the icon of an error (`--c-r-ink`), regardless of `ud-swap`; `dangerFill` is the one for areas.
    public var danger: NSColor {
        dynamicColor(
            dark: srgb(0xF2, 0x76, 0x6B),
            light: srgb(0xA8, 0x32, 0x26),
            highContrastDark: srgb(0xFF, 0x98, 0x8D),
            highContrastLight: srgb(0x9B, 0x26, 0x19)
        )
    }

    public var dangerSoft: NSColor {
        dynamicColor(
            dark: srgb(0x3C, 0x25, 0x2A),
            light: srgb(0xF7, 0xE7, 0xE6)
        )
    }

    /// Urgent badge bright red (`--red`).
    public var urgentBadgeRed: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0x42, 0x45),
            light: srgb(0xFF, 0x38, 0x3C)
        )
    }

    /// Amber for text and icons (`--warn-ink`); `warningFill` is the one for areas and marks.
    public var warning: NSColor {
        dynamicColor(
            dark: srgb(0xD9, 0xA5, 0x5B),
            light: srgb(0x7D, 0x52, 0x10),
            highContrastDark: srgb(0xF2, 0xC5, 0x7F),
            highContrastLight: srgb(0x6B, 0x44, 0x09)
        )
    }

    public var warningSoft: NSColor {
        dynamicColor(
            dark: srgb(0x38, 0x2D, 0x22),
            light: srgb(0xF5, 0xEC, 0xE0)
        )
    }

    /// Text of a rising price or a gain (`--up-ink`, swapped with `fall` when `riseAndFallSwapped` is true).
    public var rise: NSColor {
        riseAndFallSwapped ? danger : baseGreen
    }

    public var riseSoft: NSColor {
        riseAndFallSwapped ? dangerSoft : baseGreenSoft
    }

    /// Text of a falling price or a loss (`--down-ink`, swapped with `rise` when `riseAndFallSwapped` is true).
    public var fall: NSColor {
        riseAndFallSwapped ? baseGreen : danger
    }

    public var fallSoft: NSColor {
        riseAndFallSwapped ? baseGreenSoft : dangerSoft
    }

    /// The light of a figure that just rose, where it lies over the figure and not behind it (`riseSoft`): one reads the figure through it.
    public var riseLight: NSColor { riseFill.withAlphaComponent(0.14) }

    /// The same for a figure that just fell.
    public var fallLight: NSColor { fallFill.withAlphaComponent(0.14) }

    /// Green of areas, candles and marks (`--c-g`). In light it is brighter than the green of text.
    public var baseGreenFill: NSColor {
        dynamicColor(
            dark: srgb(0x4C, 0xC4, 0x7F),
            light: srgb(0x1E, 0x84, 0x49),
            highContrastDark: srgb(0x6F, 0xE3, 0xA2),
            highContrastLight: srgb(0x0E, 0x63, 0x33)
        )
    }

    /// Red of areas, candles and marks (`--c-r`).
    public var dangerFill: NSColor {
        dynamicColor(
            dark: srgb(0xF2, 0x76, 0x6B),
            light: srgb(0xC0, 0x39, 0x2B),
            highContrastDark: srgb(0xFF, 0x98, 0x8D),
            highContrastLight: srgb(0x9B, 0x26, 0x19)
        )
    }

    /// Amber of areas and marks (`--warn`).
    public var warningFill: NSColor {
        dynamicColor(
            dark: srgb(0xD9, 0xA5, 0x5B),
            light: srgb(0xB7, 0x79, 0x1F),
            highContrastDark: srgb(0xF2, 0xC5, 0x7F),
            highContrastLight: srgb(0x7A, 0x4E, 0x0B)
        )
    }

    /// Title of a button that cancels or deletes, and of such an entry in a menu (`--danger`).
    public var destructiveInk: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xC5, 0xBF),
            light: srgb(0x96, 0x25, 0x1A),
            highContrastDark: srgb(0xFF, 0xC5, 0xBF),
            highContrastLight: srgb(0x8A, 0x1E, 0x14)
        )
    }

    /// Candles, bars and buttons that stand for rising and Buy (`--up`, swapped like `rise`).
    public var riseFill: NSColor { riseAndFallSwapped ? dangerFill : baseGreenFill }

    /// Candles, bars and buttons that stand for falling and Sell (`--down`, swapped like `fall`).
    public var fallFill: NSColor { riseAndFallSwapped ? baseGreenFill : dangerFill }

    /// Title on `riseFill` and `fallFill` (`--on-accent`): nearly black in dark, white in light.
    public var onAccent: NSColor {
        dynamicColor(
            dark: srgb(0x10, 0x14, 0x18),
            light: srgb(0xFF, 0xFF, 0xFF)
        )
    }

    /// Resolves a semantic `KeelTextTone` to its dynamic `NSColor`.
    public func color(for tone: KeelTextTone) -> NSColor {
        switch tone {
        case .primary: return text
        case .muted: return muted
        case .faint: return faint
        case .accent: return accentInk
        case .rise: return rise
        case .fall: return fall
        case .warning: return warning
        case .onTint: return onTint
        case .onGlass: return glassInk
        case .onGlassSecondary: return glassSecondaryInk
        }
    }

    // MARK: - Liquid Glass Materials & Plain Offscreen Fills

    /// System `NSVisualEffectView.Material` for live window glass when transparency is enabled.
    public func visualEffectMaterial(for kind: KeelGlassKind) -> NSVisualEffectView.Material {
        switch kind {
        case .inspectorPane:
            return .headerView
        case .menu:
            return .menu
        case .popover:
            return .popover
        case .alert:
            return .hudWindow
        case .capsule, .floatingPanel, .chip, .tintedPrimary, .tintedRise, .tintedFall:
            return .hudWindow
        }
    }

    /// Plain/translucent fill for a glass surface.
    ///
    /// When `isOffscreen` or `reduceTransparency` or `increaseContrast` is true, returns an opaque plain fill of the
    /// exact measured macOS 27 tone (`A13`: "Glass has no backdrop there: it draws a plain fill of the same tone.").
    public func glassFill(for kind: KeelGlassKind, isOffscreen: Bool) -> NSColor {
        switch kind {
        case .tintedPrimary:
            return tint
        case .tintedRise:
            return isWindowInactive ? selectedRowUnfocused : riseFill
        case .tintedFall:
            return isWindowInactive ? selectedRowUnfocused : fallFill
        case .inspectorPane:
            let opaque = isOffscreen || reduceTransparency || increaseContrast
            let alpha = opaque ? 1.0 : paneAlpha
            return dynamicColor(
                dark: srgb(0x1D, 0x1D, 0x24, alpha: alpha),
                light: opaque ? srgb(0xEA, 0xED, 0xEA) : srgb(0xEB, 0xEE, 0xEB, alpha: alpha),
                highContrastDark: srgb(0x0E, 0x0E, 0x10, alpha: 1.0),
                highContrastLight: srgb(0xF4, 0xF6, 0xF4, alpha: 1.0)
            )
        case .menu, .popover, .alert:
            // Over the blurred page the glass is thin. A picture has no blur: there it is the tone that comes out over the page,
            // and below a question the page is dimmed.
            let opaque = isOffscreen || reduceTransparency || increaseContrast
            if opaque {
                let isDimmed = kind == .alert && !reduceTransparency
                return dynamicColor(
                    dark: reduceTransparency ? srgb(0x2B, 0x2B, 0x33) : isDimmed ? srgb(0x2A, 0x2A, 0x2F) : srgb(0x2E, 0x2E, 0x35),
                    light: isDimmed ? srgb(0xEB, 0xED, 0xEB) : srgb(0xF6, 0xF8, 0xF6),
                    highContrastDark: srgb(0x0A, 0x0A, 0x0C),
                    highContrastLight: srgb(0xFF, 0xFF, 0xFF)
                )
            }
            let (darkAlpha, lightAlpha): (CGFloat, CGFloat) = switch glassLevel {
            case .clear: (0.5, 0.5)
            case .default: (0.6, 0.8)
            case .tinted: (0.95, 0.95)
            }
            return dynamicColor(
                dark: srgb(0x3E, 0x3E, 0x45, alpha: darkAlpha),
                light: srgb(0xF6, 0xF8, 0xF6, alpha: lightAlpha)
            )
        case .capsule, .floatingPanel, .chip:
            // The controls of the toolbar are flat: a translucent well without a rim (owner, 2026-12-23), in every contrast.
            return dynamicColor(
                dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.1),
                light: srgb(0x00, 0x00, 0x00, alpha: 0.06),
                highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.1),
                highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.06)
            )
        }
    }

    // MARK: - Glass of the controls (`KeelGlassBody`, `KeelGlassLens`)

    /// Plain where macOS makes Liquid Glass plain itself (Reduce Transparency or Increase Contrast): clear glass turns dark there.
    /// Real `NSGlassEffectView` renders cleanly over `KeelLayerSurfaceView` popovers, menus, and alerts in dark and light (`A142`).
    public var isGlassPlain: Bool { reduceTransparency || increaseContrast }

    /// The ground of a control where it is not glass.
    public var glassWell: NSColor {
        dynamicColor(dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.1), light: srgb(0x00, 0x00, 0x00, alpha: 0.06))
    }

    /// Darker frosted body for controls and fields on a chosen (blue) table row (`--lq-row-body`).
    public var glassRowBody: NSColor {
        if increaseContrast {
            return dynamicColor(dark: srgb(0x0A, 0x0A, 0x0C), light: srgb(0xFF, 0xFF, 0xFF))
        }
        if reduceTransparency {
            return dynamicColor(dark: srgb(0x25, 0x27, 0x30), light: srgb(0xFF, 0xFF, 0xFF))
        }
        return dynamicColor(
            dark: srgb(0x1C, 0x1E, 0x26, alpha: 0.74),
            light: srgb(0xFF, 0xFF, 0xFF, alpha: 0.86)
        )
    }

    /// Frosted danger body for destructive controls (`Close…`, `Cancel…`) on a chosen (blue) table row (`--lq-row-red`).
    public var glassRowDanger: NSColor {
        if increaseContrast {
            return dynamicColor(dark: srgb(0x4E, 0x16, 0x16), light: srgb(0xFC, 0xDA, 0xD6))
        }
        if reduceTransparency {
            return dynamicColor(dark: srgb(0x4B, 0x24, 0x26), light: srgb(0xFB, 0xE9, 0xE7))
        }
        return dynamicColor(
            dark: srgb(0x44, 0x1A, 0x1E, alpha: 0.84),
            light: srgb(0xFF, 0xEC, 0xEA, alpha: 0.92)
        )
    }

    /// Single disabled strength shared by disabled glass controls across the app (`A145`).
    public static let disabledStrength: CGFloat = 0.6

    /// Plain ground of a disabled glass control (no glass, flat muted well).
    public var disabledGlassFill: NSColor {
        controlSubtleFill.faded(by: Self.disabledStrength)
    }

    /// Plain ground of a disabled button standing on a chosen (blue) table row.
    public var disabledSelectedRowGlassFill: NSColor {
        panel.faded(by: 0.85)
    }

    /// Foreground ink for words and icons inside a disabled glass control.
    public var disabledInk: NSColor {
        faint.faded(by: Self.disabledStrength)
    }

    /// Hairline dividing the two halves (`−` and `+`, or `▲` and `▼`) of a glass stepper.
    public func stepperDividerColor(isEnabled: Bool) -> NSColor {
        text.withAlphaComponent(isEnabled ? 0.18 : 0.18 * Self.disabledStrength)
    }

    /// Light under the pointer on a neutral glass control: uses `glassPress` only when pressed on a plain ground.
    public func glassPointerOverlay(isPressed: Bool, isPlain: Bool) -> NSColor {
        (isPressed && isPlain) ? glassPress : glassGlow
    }

    /// Light under the pointer on a tinted glass control (primary, buy, sell).
    public func tintedGlassPointerOverlay(isPressed: Bool) -> NSColor {
        isPressed ? glassPressOnTint : glassGlowOnTint
    }

    /// Subtle key-cap badge fill inside a tinted Buy/Sell glass button (`sample/glass.css`).
    public var tintedKeyCapFill: NSColor {
        dynamicColor(
            dark: NSColor.black.withAlphaComponent(0.14),
            light: NSColor.white.withAlphaComponent(0.20)
        )
    }

    /// The colour in the bar below a row of tabs: on white a touch darker than the page, so that the white lens on it is seen.
    public var glassBar: NSColor {
        dynamicColor(dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0), light: srgb(0x00, 0x00, 0x00, alpha: 0.06))
    }

    /// Ground of a capsule with several choices (`KeelTabBar`, `KeelSegmentedControl`, alert choices).
    /// Inside windows, sheets, popovers, Settings groups, and the preview in light mode (without Reduce Transparency
    /// or Increase Contrast), returns `rgba(30, 46, 74, 0.095)` so the white lens stands out clearly; page bars,
    /// dark mode, Reduce Transparency, and Increase Contrast keep `glassBar`.
    public var choiceGround: NSColor {
        guard (isOnGlass || isOnChoiceSurface), !isGlassPlain else { return glassBar }
        return dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0),
            light: srgb(30, 46, 74, alpha: 0.095)
        )
    }

    /// Plain ground for a multi-choice capsule when rendered offscreen or in Reduce Transparency / Increase Contrast:
    /// uses `choiceGround` in light mode and `glassWell` (`white 0.10`) in dark mode so nothing doubles up when plain.
    public var plainChoiceGround: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.1),
            light: (isOnGlass || isOnChoiceSurface) && !isGlassPlain
                ? srgb(30, 46, 74, alpha: 0.095)
                : srgb(0x00, 0x00, 0x00, alpha: 0.06)
        )
    }

    /// The chosen place of a row of tabs where the lens is not glass.
    public var glassPlainLens: NSColor {
        dynamicColor(dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.16), light: srgb(0x00, 0x00, 0x00, alpha: 0.13))
    }

    /// Light under the pointer on a glass button of its own (measured on the button of macOS: 20 lighter in the dark, 10 darker on white).
    public var glassGlow: NSColor {
        dynamicColor(dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.1), light: srgb(0x00, 0x00, 0x00, alpha: 0.04))
    }

    /// The same on tinted glass: deepens slightly so white and black words both stay >= 4.5:1 under hover.
    public var glassGlowOnTint: NSColor {
        dynamicColor(dark: srgb(0x00, 0x00, 0x00, alpha: 0.06), light: srgb(0x00, 0x00, 0x00, alpha: 0.07))
    }

    /// Pressed tinted glass: on white the light of the glass itself would be too bright for white words.
    public var glassPressOnTint: NSColor {
        dynamicColor(dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0), light: srgb(0x00, 0x00, 0x00, alpha: 0.2))
    }

    /// A breath of red in the glass of a button that takes something away.
    public var glassDanger: NSColor { dangerFill.withAlphaComponent(0.14) }

    /// A breath of blue in the glass of a button that is switched on.
    public var glassSwitchedOn: NSColor { accent.withAlphaComponent(0.25) }

    /// Top specular highlight rim on glass capsules, menus, and popovers (`--g-rim-hi`, suppressed when inactive).
    public var glassTopRim: NSColor {
        if isWindowInactive {
            return .clear
        }
        return dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.13),
            light: srgb(0xFF, 0xFF, 0xFF, alpha: 0.9),
            highContrastDark: .clear,
            highContrastLight: .clear
        )
    }

    /// Hairline around menus, popovers and questions (`--g-edge`); with more contrast a clear edge (`--g-ring`).
    public var glassBorderRing: NSColor {
        dynamicColor(
            dark: showBorders ? srgb(0xE6, 0xE6, 0xEA, alpha: 0.3) : srgb(0x00, 0x00, 0x00, alpha: 0.6),
            light: showBorders ? srgb(0x1D, 0x1D, 0x1F, alpha: 0.3) : srgb(0x00, 0x00, 0x00, alpha: 0.17),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.72),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.75)
        )
    }

    /// Hairline around a sheet (`--sheet-shadow`).
    public var sheetEdge: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.14),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.16),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.72),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.75)
        )
    }

    /// Selected pill inside a glass toolbar capsule or sidebar (`--g-sel`, `MACOS27-MEASURED.md` §2 & §3).
    public var glassSelectedPill: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.11),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.085)
        )
    }

    /// Pointed at, on glass and on a tab (`--g-hov`).
    public var glassHover: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.07),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.05)
        )
    }

    /// Pressed, on glass and on a tab (`--g-press`).
    public var glassPress: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.14),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.1)
        )
    }

    /// Line between the side bar or the inspector and the page (`--g-div`).
    public var glassDivider: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.135),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.13),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.55),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.55)
        )
    }

    /// Entry of a menu: a little softer than the ink of the window.
    public var menuText: NSColor {
        dynamicColor(
            dark: srgb(0xE6, 0xE6, 0xEA, alpha: 0.92),
            light: srgb(0x1D, 0x1D, 0x1F, alpha: 0.92),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.92),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.92)
        )
    }

    /// Shortcut and submenu arrow of a menu (`--mi-k`).
    public var menuShortcut: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.5),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.56),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.75),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.75)
        )
    }

    /// Dimmed entry of a menu (`--mi-off`).
    public var menuDisabled: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.27),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.28),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.45),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.45)
        )
    }

    /// Line between the groups of a menu (`--mi-sep`).
    public var menuSeparator: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.14),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.11),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.5),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.5)
        )
    }

    // MARK: - Internal Dynamic Color Construction

    private var paneAlpha: CGFloat {
        switch glassLevel {
        case .clear: 0.62
        case .default: 0.86
        case .tinted: 0.97
        }
    }

    func dynamicColor(
        dark: NSColor,
        light: NSColor,
        highContrastDark: NSColor? = nil,
        highContrastLight: NSColor? = nil
    ) -> NSColor {
        let forceContrast = increaseContrast
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .accessibilityHighContrastDarkAqua,
                .darkAqua,
                .accessibilityHighContrastAqua,
                .aqua
            ])
            let isDark = (match == .darkAqua || match == .accessibilityHighContrastDarkAqua)
            let isHighContrast = forceContrast
                || match == .accessibilityHighContrastDarkAqua
                || match == .accessibilityHighContrastAqua
            if isDark {
                return (isHighContrast ? highContrastDark : nil) ?? dark
            } else {
                return (isHighContrast ? highContrastLight : nil) ?? light
            }
        }
    }

    public static func srgb(_ r: Int, _ g: Int, _ b: Int, alpha: CGFloat = 1.0) -> NSColor {
        NSColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: alpha
        )
    }

    private func srgb(_ r: Int, _ g: Int, _ b: Int, alpha: CGFloat = 1.0) -> NSColor {
        Self.srgb(r, g, b, alpha: alpha)
    }
}

extension NSColor {
    /// The same colour, `share` as strong as it is. The fills of the controls are translucent already, so `withAlphaComponent`,
    /// which sets the strength anew, would draw them solid.
    public func faded(by share: CGFloat) -> NSColor {
        guard share < 1 else { return self }
        return NSColor(name: nil) { appearance in
            var faded = self
            appearance.performAsCurrentDrawingAppearance {
                let color = self.usingColorSpace(.sRGB) ?? self
                faded = color.withAlphaComponent(color.alphaComponent * share)
            }
            return faded
        }
    }
}

/// Adopted by `KeelUI` views so a root container can propagate `KeelTheme` updates recursively.
@MainActor
public protocol KeelThemeable: AnyObject {
    var theme: KeelTheme { get set }
}

/// A popover, alert, or compound glass capsule: the words on it are white in dark, brighter than those of a page.
@MainActor
public protocol KeelGlassGround: NSView {}

/// A sheet, window card, Settings group, or preview panel where one-of-several choice capsules use `KeelTheme.choiceGround`.
@MainActor
public protocol KeelChoiceSurface: NSView {}

extension NSView {
    /// Recursively applies `theme` across a view subtree.
    @MainActor
    public func applyKeelTheme(_ theme: KeelTheme) {
        if let themeable = self as? any KeelThemeable {
            themeable.theme = theme
        }
        needsDisplay = true
        var inside = self is any KeelGlassGround ? theme.onGlass : theme
        if self is any KeelChoiceSurface { inside = inside.onChoiceSurface }
        for child in subviews {
            child.applyKeelTheme(inside)
        }
    }
}
