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
    case sidebarPane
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
    public var layoutDirection: LayoutDirection
    /// Points added to every text (`KeelTypography.textStep`). Part of the theme so that a change measures and draws everything again.
    public var textStep: CGFloat = 0

    public init(
        riseAndFallSwapped: Bool = false,
        glassLevel: LiquidGlassLevel = .default,
        reduceTransparency: Bool = false,
        increaseContrast: Bool = false,
        showBorders: Bool = false,
        reduceMotion: Bool = false,
        isWindowInactive: Bool = false,
        layoutDirection: LayoutDirection = .leftToRight
    ) {
        self.riseAndFallSwapped = riseAndFallSwapped
        self.glassLevel = glassLevel
        self.reduceTransparency = reduceTransparency
        self.increaseContrast = increaseContrast
        self.showBorders = showBorders
        self.reduceMotion = reduceMotion
        self.isWindowInactive = isWindowInactive
        self.layoutDirection = layoutDirection
    }

    public var appKitLayoutDirection: NSUserInterfaceLayoutDirection {
        layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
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

    // MARK: - Content & Chrome Dynamic Colors (`Graphite` Palette)

    /// Primary opaque content background (`--bg`: `#1E1E20` dark, `#F5F5F7` light).
    public var background: NSColor {
        dynamicColor(
            dark: srgb(0x1E, 0x1E, 0x20),
            light: srgb(0xF5, 0xF5, 0xF7),
            highContrastDark: srgb(0x14, 0x14, 0x16),
            highContrastLight: srgb(0xFA, 0xFA, 0xFC)
        )
    }

    /// Sidebar opaque fallback / auxiliary settings sidebar (`--side`: `#18181A` dark, `#ECECEE` light).
    public var sidebarBackground: NSColor {
        dynamicColor(
            dark: srgb(0x18, 0x18, 0x1A),
            light: srgb(0xEC, 0xEC, 0xEE),
            highContrastDark: srgb(0x10, 0x10, 0x12),
            highContrastLight: srgb(0xE4, 0xE4, 0xE8)
        )
    }

    /// Card, sheet, and elevated tile surface (`--panel`: `#252528` dark, `#FFFFFF` light).
    public var panel: NSColor {
        dynamicColor(
            dark: srgb(0x25, 0x25, 0x28),
            light: srgb(0xFF, 0xFF, 0xFF),
            highContrastDark: srgb(0x22, 0x22, 0x26),
            highContrastLight: srgb(0xFF, 0xFF, 0xFF)
        )
    }

    /// Sunk inset well, input background, and day-group banner (`--sunk`: `#2E2E32` dark, `#EBEBEE` light).
    public var sunk: NSColor {
        dynamicColor(
            dark: srgb(0x2E, 0x2E, 0x32),
            light: srgb(0xEB, 0xEB, 0xEE),
            highContrastDark: srgb(0x2A, 0x2A, 0x2F),
            highContrastLight: srgb(0xE2, 0xE2, 0xE7)
        )
    }

    /// Uniform toolbar / sticky table-header band (`--edge-bg`: `#242426` dark, `#F5F5F7` light).
    public var edgeBand: NSColor {
        dynamicColor(
            dark: srgb(0x24, 0x24, 0x26),
            light: srgb(0xF5, 0xF5, 0xF7),
            highContrastDark: srgb(0x1C, 0x1C, 0x1F),
            highContrastLight: srgb(0xF5, 0xF5, 0xF7)
        )
    }

    /// Bordered control fill (`--ctl`: `#333338` dark, `#FFFFFF` light).
    public var controlFill: NSColor {
        dynamicColor(
            dark: srgb(0x33, 0x33, 0x38),
            light: srgb(0xFF, 0xFF, 0xFF),
            highContrastDark: srgb(0x38, 0x38, 0x3E),
            highContrastLight: srgb(0xFF, 0xFF, 0xFF)
        )
    }

    /// Subtle control fill (`--ctl-f`).
    public var controlSubtleFill: NSColor {
        dynamicColor(
            dark: srgb(0x2B, 0x2B, 0x30),
            light: srgb(0xF0, 0xF0, 0xF3),
            highContrastDark: srgb(0x30, 0x30, 0x36),
            highContrastLight: srgb(0xEA, 0xEA, 0xEF)
        )
    }

    /// Lifted item surface while dragging (`cr-lift`: `#3C3C40` dark, `#FFFFFF` light).
    public var liftedSurface: NSColor {
        dynamicColor(
            dark: srgb(0x3C, 0x3C, 0x40),
            light: srgb(0xFF, 0xFF, 0xFF)
        )
    }

    /// Primary structural rule and border (`--line`: `#38383D` dark, `#DEDEE3` light).
    public var line: NSColor {
        dynamicColor(
            dark: srgb(0x38, 0x38, 0x3D),
            light: srgb(0xDE, 0xDE, 0xE3),
            highContrastDark: srgb(0x64, 0x64, 0x6E),
            highContrastLight: srgb(0x9E, 0x9E, 0xA8)
        )
    }

    /// Subtle form/table hairline (`--sep`).
    public var separator: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.09),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.08),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.24),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.22)
        )
    }

    /// Column header vertical separator (`--th-sep`, `MACOS27-MEASURED.md` §4).
    public var tableHeaderSeparator: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.17),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.13),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.34),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.28)
        )
    }

    /// Chart plot grid line (`--grid`: `#29292D` dark, `#ECECEF` light).
    public var grid: NSColor {
        dynamicColor(
            dark: srgb(0x29, 0x29, 0x2D),
            light: srgb(0xEC, 0xEC, 0xEF),
            highContrastDark: srgb(0x38, 0x38, 0x3F),
            highContrastLight: srgb(0xD8, 0xD8, 0xDF)
        )
    }

    /// Alternating wide-table row stripe (`--alt`, `MACOS27-MEASURED.md` §4: white 4.7% dark).
    public var alternatingRow: NSColor {
        dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.047),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.028),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.075),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: 0.05)
        )
    }

    /// Primary content text (`--text`: `#E6E6EA` dark, `#1D1D1F` light; never dimmed when window is inactive).
    public var text: NSColor {
        dynamicColor(
            dark: srgb(0xE6, 0xE6, 0xEA),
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
            highContrastDark: srgb(0xC8, 0xC8, 0xD0),
            highContrastLight: srgb(0x42, 0x42, 0x47)
        )
    }

    /// Tertiary decoration text (`--faint`: passes >= 3:1 contrast).
    public var faint: NSColor {
        dynamicColor(
            dark: srgb(0x6E, 0x6E, 0x76),
            light: srgb(0x88, 0x88, 0x90),
            highContrastDark: srgb(0x9A, 0x9A, 0xA4),
            highContrastLight: srgb(0x5E, 0x5E, 0x66)
        )
    }

    /// Foreground ink on Liquid Glass (`--ink`).
    public var glassInk: NSColor {
        let inactive = isWindowInactive
        return dynamicColor(
            dark: srgb(0xF5, 0xF5, 0xF7, alpha: inactive ? 0.64 : 1.0),
            light: srgb(0x1D, 0x1D, 0x1F, alpha: inactive ? 0.64 : 1.0),
            highContrastDark: srgb(0xFF, 0xFF, 0xFF, alpha: inactive ? 0.72 : 1.0),
            highContrastLight: srgb(0x00, 0x00, 0x00, alpha: inactive ? 0.72 : 1.0)
        )
    }

    /// Secondary ink on Liquid Glass (`--ink2` / `--muted-g`).
    public var glassSecondaryInk: NSColor {
        let inactive = isWindowInactive
        return dynamicColor(
            dark: srgb(0xB7, 0xB4, 0xB3, alpha: inactive ? 0.50 : 1.0),
            light: srgb(0x5F, 0x5F, 0x64, alpha: inactive ? 0.50 : 1.0),
            highContrastDark: srgb(0xDC, 0xDC, 0xE2, alpha: inactive ? 0.62 : 1.0),
            highContrastLight: srgb(0x36, 0x36, 0x3B, alpha: inactive ? 0.62 : 1.0)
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
            highContrastDark: srgb(0xA4, 0xC4, 0xF4),
            highContrastLight: srgb(0x23, 0x50, 0x94)
        )
    }

    /// Soft accent chip fill (`--accent-soft`: `#253145` dark, `#E1EAF7` light).
    public var accentSoft: NSColor {
        dynamicColor(
            dark: srgb(0x25, 0x31, 0x45),
            light: srgb(0xE1, 0xEA, 0xF7),
            highContrastDark: srgb(0x2C, 0x3D, 0x58),
            highContrastLight: srgb(0xD2, 0xE1, 0xF5)
        )
    }

    /// System accent fill for default buttons, switches, checkboxes, value segments, and focused rows (`--tint`: `#3D6DB3`).
    public var tint: NSColor {
        if isWindowInactive {
            return dynamicColor(
                dark: srgb(0x48, 0x48, 0x4E),
                light: srgb(0xC8, 0xC8, 0xCE)
            )
        }
        return dynamicColor(
            dark: srgb(0x3D, 0x6D, 0xB3),
            light: srgb(0x3D, 0x6D, 0xB3),
            highContrastDark: srgb(0x2E, 0x5E, 0xA6),
            highContrastLight: srgb(0x26, 0x52, 0x96)
        )
    }

    /// Foreground on `tint` (`--on-tint`).
    public var onTint: NSColor {
        if isWindowInactive {
            return text
        }
        return srgb(0xFF, 0xFF, 0xFF)
    }

    /// Soft selection background (`--sel`: `#2A3A55` dark, `#DCE5F3` light).
    public var selectionSoft: NSColor {
        if isWindowInactive {
            return selectedRowUnfocused
        }
        return dynamicColor(
            dark: srgb(0x2A, 0x3A, 0x55),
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
            dark: srgb(0x38, 0x38, 0x3E),
            light: srgb(0xDC, 0xDC, 0xE2),
            highContrastDark: srgb(0x48, 0x48, 0x50),
            highContrastLight: srgb(0xCE, 0xCE, 0xD6)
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
    public var searchPanelFill: NSColor { dynamicColor(dark: srgb(0x2B, 0x2B, 0x2E), light: srgb(0xFF, 0xFF, 0xFF)) }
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
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: 0.12),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.09)
        )
    }

    /// Keyboard focus ring (`--focus`).
    public var focusRing: NSColor {
        dynamicColor(
            dark: srgb(0x86, 0xAB, 0xE2, alpha: 0.72),
            light: srgb(0x3D, 0x6D, 0xB3, alpha: 0.62)
        )
    }

    /// Modal sheet & confirmation alert backdrop scrim (`--scrim`).
    public var scrim: NSColor {
        dynamicColor(
            dark: srgb(0x00, 0x00, 0x00, alpha: 0.48),
            light: srgb(0x00, 0x00, 0x00, alpha: 0.28)
        )
    }

    // MARK: - Semantic Green / Red / Warning and Rise/Fall Swap (`ud-swap`)

    /// Unswapped Graphite green (`#4CC47F` dark, `#1E8449` light).
    public var baseGreen: NSColor {
        dynamicColor(
            dark: srgb(0x4C, 0xC4, 0x7F),
            light: srgb(0x1E, 0x84, 0x49),
            highContrastDark: srgb(0x68, 0xE0, 0x9A),
            highContrastLight: srgb(0x13, 0x68, 0x36)
        )
    }

    public var baseGreenSoft: NSColor {
        dynamicColor(
            dark: srgb(0x4C, 0xC4, 0x7F, alpha: 0.18),
            light: srgb(0x1E, 0x84, 0x49, alpha: 0.14),
            highContrastDark: srgb(0x68, 0xE0, 0x9A, alpha: 0.25),
            highContrastLight: srgb(0x13, 0x68, 0x36, alpha: 0.20)
        )
    }

    /// Unswapped Graphite red (`#F2766B` dark, `#C0392B` light). Used for errors & destructive actions regardless of `ud-swap`.
    public var danger: NSColor {
        dynamicColor(
            dark: srgb(0xF2, 0x76, 0x6B),
            light: srgb(0xC0, 0x39, 0x2B),
            highContrastDark: srgb(0xFF, 0x96, 0x8C),
            highContrastLight: srgb(0x9C, 0x22, 0x16)
        )
    }

    public var dangerSoft: NSColor {
        dynamicColor(
            dark: srgb(0xF2, 0x76, 0x6B, alpha: 0.18),
            light: srgb(0xC0, 0x39, 0x2B, alpha: 0.14),
            highContrastDark: srgb(0xFF, 0x96, 0x8C, alpha: 0.25),
            highContrastLight: srgb(0x9C, 0x22, 0x16, alpha: 0.20)
        )
    }

    /// Urgent badge bright red (`--red`).
    public var urgentBadgeRed: NSColor {
        dynamicColor(
            dark: srgb(0xE5, 0x48, 0x3F),
            light: srgb(0xD9, 0x38, 0x2E)
        )
    }

    /// Graphite warning amber (`--warn`: `#D9A55B` dark, `#B7791F` light).
    public var warning: NSColor {
        dynamicColor(
            dark: srgb(0xD9, 0xA5, 0x5B),
            light: srgb(0xB7, 0x79, 0x1F),
            highContrastDark: srgb(0xF0, 0xC1, 0x78),
            highContrastLight: srgb(0x8C, 0x58, 0x0C)
        )
    }

    public var warningSoft: NSColor {
        dynamicColor(
            dark: srgb(0xD9, 0xA5, 0x5B, alpha: 0.18),
            light: srgb(0xB7, 0x79, 0x1F, alpha: 0.14),
            highContrastDark: srgb(0xF0, 0xC1, 0x78, alpha: 0.25),
            highContrastLight: srgb(0x8C, 0x58, 0x0C, alpha: 0.20)
        )
    }

    /// Rising price / gain / Buy color (`--up`, swapped with `fall` when `riseAndFallSwapped` is true).
    public var rise: NSColor {
        riseAndFallSwapped ? danger : baseGreen
    }

    public var riseSoft: NSColor {
        riseAndFallSwapped ? dangerSoft : baseGreenSoft
    }

    /// Falling price / loss / Sell color (`--down`, swapped with `rise` when `riseAndFallSwapped` is true).
    public var fall: NSColor {
        riseAndFallSwapped ? baseGreen : danger
    }

    public var fallSoft: NSColor {
        riseAndFallSwapped ? baseGreenSoft : dangerSoft
    }

    /// Resolves a semantic `KeelTextTone` to its dynamic `NSColor`.
    public func color(for tone: KeelTextTone) -> NSColor {
        switch tone {
        case .primary: return text
        case .muted: return muted
        case .faint: return faint
        case .accent: return accent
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
        case .sidebarPane:
            return .sidebar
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
            return isWindowInactive ? selectedRowUnfocused : rise
        case .tintedFall:
            return isWindowInactive ? selectedRowUnfocused : fall
        case .sidebarPane, .inspectorPane:
            let opaque = isOffscreen || reduceTransparency || increaseContrast
            let alpha = opaque ? 1.0 : glassAlpha(base: 0.86)
            return dynamicColor(
                dark: srgb(0x27, 0x27, 0x29, alpha: alpha),
                light: srgb(0xEC, 0xEC, 0xEE, alpha: alpha),
                highContrastDark: srgb(0x16, 0x16, 0x18, alpha: 1.0),
                highContrastLight: srgb(0xF2, 0xF2, 0xF5, alpha: 1.0)
            )
        case .menu, .popover, .alert:
            let opaque = isOffscreen || reduceTransparency || increaseContrast
            let alpha = opaque ? 1.0 : glassAlpha(base: 0.92)
            return dynamicColor(
                dark: srgb(0x38, 0x38, 0x3C, alpha: alpha),
                light: srgb(0xF8, 0xF8, 0xFA, alpha: alpha),
                highContrastDark: srgb(0x1E, 0x1E, 0x22, alpha: 1.0),
                highContrastLight: srgb(0xFF, 0xFF, 0xFF, alpha: 1.0)
            )
        case .capsule, .floatingPanel, .chip:
            let opaque = isOffscreen || reduceTransparency || increaseContrast
            let alpha = opaque ? 1.0 : glassAlpha(base: 0.84)
            if isWindowInactive {
                return dynamicColor(
                    dark: srgb(0x3A, 0x39, 0x38, alpha: opaque ? 1.0 : 0.88),
                    light: srgb(0xEB, 0xEB, 0xEE, alpha: opaque ? 1.0 : 0.88)
                )
            }
            return dynamicColor(
                dark: srgb(0x47, 0x45, 0x46, alpha: alpha),
                light: srgb(0xEE, 0xEE, 0xF1, alpha: alpha),
                highContrastDark: srgb(0x26, 0x26, 0x2B, alpha: 1.0),
                highContrastLight: srgb(0xFF, 0xFF, 0xFF, alpha: 1.0)
            )
        }
    }

    /// Top specular highlight rim on glass capsules, menus, and popovers (`--g-rim-hi`, suppressed when inactive).
    public var glassTopRim: NSColor {
        if isWindowInactive {
            return .clear
        }
        return dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: increaseContrast ? 0.34 : 0.20),
            light: srgb(0xFF, 0xFF, 0xFF, alpha: 0.85)
        )
    }

    /// Outer edge ring on glass shapes (`--g-edge`, strengthened by `showBorders` and `increaseContrast`).
    public var glassBorderRing: NSColor {
        let strong = showBorders || increaseContrast
        return dynamicColor(
            dark: srgb(0xFF, 0xFF, 0xFF, alpha: strong ? 0.36 : 0.14),
            light: srgb(0x00, 0x00, 0x00, alpha: strong ? 0.28 : 0.10)
        )
    }

    /// Selected pill inside a glass toolbar capsule or sidebar (`--g-sel`, `MACOS27-MEASURED.md` §2 & §3).
    public var glassSelectedPill: NSColor {
        dynamicColor(
            dark: srgb(0x5D, 0x5B, 0x5A),
            light: srgb(0xFF, 0xFF, 0xFF),
            highContrastDark: srgb(0x6E, 0x6E, 0x76),
            highContrastLight: srgb(0xDC, 0xDC, 0xE4)
        )
    }

    // MARK: - Internal Dynamic Color Construction

    private func glassAlpha(base: CGFloat) -> CGFloat {
        switch glassLevel {
        case .clear:
            return max(0.62, base - 0.14)
        case .default:
            return base
        case .tinted:
            return min(0.96, base + 0.08)
        }
    }

    private func dynamicColor(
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

/// Adopted by `KeelUI` views so a root container can propagate `KeelTheme` updates recursively.
@MainActor
public protocol KeelThemeable: AnyObject {
    var theme: KeelTheme { get set }
}

extension NSView {
    /// Recursively applies `theme` and its `NSUserInterfaceLayoutDirection` across a view subtree.
    @MainActor
    public func applyKeelTheme(_ theme: KeelTheme) {
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        if let themeable = self as? any KeelThemeable {
            themeable.theme = theme
        }
        needsDisplay = true
        for child in subviews {
            child.applyKeelTheme(theme)
        }
    }

    /// Lets every view of the subtree measure its texts, lay out and draw again, after the size of all texts has changed.
    @MainActor
    public func measureTextsAgain() {
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
        for child in subviews {
            child.measureTextsAgain()
        }
    }
}
