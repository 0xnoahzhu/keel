import AppKit

/// The colours of words and of buttons that lie on a panel, as the prototype has them (`--up-ink`, `--ctl-f`): in the light appearance
/// a gain, a loss and a mark are darker as words than as lines, so that small figures can be read.
extension KeelTheme {
    public var riseInk: NSColor { riseAndFallSwapped ? dangerInk : baseGreenInk }
    public var fallInk: NSColor { riseAndFallSwapped ? baseGreenInk : dangerInk }
    public var baseGreenInk: NSColor { ink(of: baseGreen, light: Self.srgb(0x17, 0x69, 0x3A)) }
    public var dangerInk: NSColor { ink(of: danger, light: Self.srgb(0xA8, 0x32, 0x26)) }
    public var accentInk: NSColor { isWindowInactive ? accent : ink(of: accent, light: Self.srgb(0x2F, 0x5A, 0x9A)) }

    /// A button on a panel: no edge, unless the user asks for borders or more contrast.
    public var buttonGround: NSColor { ground(light: 0.084, dark: 0.145) }
    public var keyCapGround: NSColor { ground(light: 0.063, dark: 0.06) }
    public var keyCapEdge: NSColor { ground(light: 0.12, dark: 0.12) }
    /// The capsule of tabs, and the chosen tab on it.
    public var tabsGround: NSColor { ground(light: 0.062, dark: 0.062) }
    public var chosenTabGround: NSColor { ground(light: 0.1, dark: 0.127) }
    public var drawsButtonEdges: Bool { increaseContrast || showBorders }

    private func ground(light: CGFloat, dark: CGFloat) -> NSColor {
        let text = text
        return NSColor(name: nil) { appearance in
            Self.resolved(text, in: appearance).withAlphaComponent(Self.isDark(appearance) ? dark : light)
        }
    }

    private func ink(of base: NSColor, light: NSColor) -> NSColor {
        let isContrastIncreased = increaseContrast
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.accessibilityHighContrastAqua, .aqua, .darkAqua])
            return match == .aqua && !isContrastIncreased ? light : Self.resolved(base, in: appearance)
        }
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    private static func resolved(_ color: NSColor, in appearance: NSAppearance) -> NSColor {
        var found = color
        appearance.performAsCurrentDrawingAppearance { found = color.usingColorSpace(.sRGB) ?? color }
        return found
    }
}
