import AppKit
import KeelCore
import Testing
@testable import KeelUI

/// The ground of the app since 2026-12-24 (`PLAN.md` `A125`, 3): a black that is black, and what stands on it stays readable.
@Suite("KeelUI A125: the grounds")
@MainActor
struct GroundColorsTests {
    private let theme = KeelTheme.default

    private func rgb(_ color: NSColor, _ name: NSAppearance.Name) throws -> [CGFloat] {
        let appearance = try #require(NSAppearance(named: name))
        var parts: [CGFloat] = []
        appearance.performAsCurrentDrawingAppearance {
            if let color = color.usingColorSpace(.sRGB) { parts = [color.redComponent, color.greenComponent, color.blueComponent] }
        }
        try #require(parts.count == 3)
        return parts
    }

    private func hex(_ color: NSColor, _ name: NSAppearance.Name) throws -> String {
        try rgb(color, name).map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
    }

    private func contrast(_ ink: NSColor, _ ground: NSColor, _ name: NSAppearance.Name) throws -> Double {
        func light(_ color: NSColor) throws -> Double {
            let linear = try rgb(color, name).map { part -> Double in
                let part = Double(part)
                return part <= 0.040_45 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.212_6 * linear[0] + 0.715_2 * linear[1] + 0.072_2 * linear[2]
        }
        let (one, other) = (try light(ink), try light(ground))
        return (max(one, other) + 0.05) / (min(one, other) + 0.05)
    }

    @Test("Every ground has its new tone in dark and in light")
    func tones() throws {
        let tones: [(String, NSColor, dark: String, light: String)] = [
            ("ground", theme.background, "16161C", "F4F6F4"), ("side bar", theme.sidebarBackground, "101015", "EAEDEA"),
            ("card", theme.panel, "1E1E25", "FFFFFF"), ("sunk", theme.sunk, "27272F", "E9ECE9"), ("line", theme.line, "32323B", "DCE0DC"),
            ("chart grid", theme.grid, "212129", "E9EDE9"), ("accent soft", theme.accentSoft, "1D2A40", "E1EAF7"),
            ("selection", theme.selectionSoft, "233352", "DCE5F3"), ("green soft", theme.baseGreenSoft, "1B342A", "E4F0E9"),
            ("red soft", theme.dangerSoft, "3C252A", "F7E7E6"), ("warning soft", theme.warningSoft, "382D22", "F5ECE0"),
            ("tip", theme.tooltipFill, "32323A", "F1F3F1"), ("edge", theme.edgeBand, "1C1C23", "F4F6F4"),
        ]
        for tone in tones {
            #expect(try hex(tone.1, .darkAqua) == tone.dark, "\(tone.0), dark")
            #expect(try hex(tone.1, .aqua) == tone.light, "\(tone.0), light")
        }
    }

    @Test("Glass follows, also where Reduce Transparency puts an opaque tone in its place")
    func glass() throws {
        var opaque = theme
        opaque.reduceTransparency = true
        #expect(try hex(theme.glassFill(for: .popover, isOffscreen: false), .darkAqua) == "3E3E45")
        #expect(try hex(theme.glassFill(for: .popover, isOffscreen: false), .aqua) == "F6F8F6")
        #expect(try hex(opaque.glassFill(for: .menu, isOffscreen: false), .darkAqua) == "2B2B33")
        #expect(try hex(opaque.glassFill(for: .menu, isOffscreen: false), .aqua) == "F6F8F6")
    }

    @Test("Both side bars share one opaque colour across dark, light, high contrast, Reduce Transparency, active/inactive, and every glass level")
    func oneSidebarColor() throws {
        #expect(!KeelGlassKind.allCases.map(\.rawValue).contains("sidebarPane"), ".sidebarPane must leave KeelGlassKind")
        for level in LiquidGlassLevel.allCases {
            for inactive in [false, true] {
                for rt in [false, true] {
                    let t = KeelTheme(glassLevel: level, reduceTransparency: rt, isWindowInactive: inactive)
                    #expect(try hex(t.sidebarBackground, .darkAqua) == "101015", "\(level) inactive=\(inactive) rt=\(rt) dark")
                    #expect(try hex(t.sidebarBackground, .aqua) == "EAEDEA", "\(level) inactive=\(inactive) rt=\(rt) light")
                    for name in [NSAppearance.Name.darkAqua, .aqua] {
                        let appearance = try #require(NSAppearance(named: name))
                        var alpha: CGFloat = 0
                        appearance.performAsCurrentDrawingAppearance {
                            alpha = t.sidebarBackground.usingColorSpace(.sRGB)?.alphaComponent ?? 0
                        }
                        #expect(alpha == 1.0, "sidebarBackground must be opaque")
                    }
                }
            }
        }
        let hc = KeelTheme(increaseContrast: true)
        #expect(try hex(hc.sidebarBackground, .darkAqua) == "0E0E10", "high contrast dark")
        #expect(try hex(hc.sidebarBackground, .aqua) == "F4F6F4", "high contrast light")
        #expect(try hex(hc.sidebarBackground, .accessibilityHighContrastDarkAqua) == "0E0E10", "high contrast dark appearance")
        #expect(try hex(hc.sidebarBackground, .accessibilityHighContrastAqua) == "F4F6F4", "high contrast light appearance")
        #expect(try contrast(hc.line, hc.sidebarBackground, .darkAqua) >= 3.0, "high contrast dark line")
        #expect(try contrast(hc.line, hc.sidebarBackground, .aqua) >= 3.0, "high contrast light line")
    }

    @Test("Text, accent, green, red and muted keep their contrast on the ground")
    func contrasts() throws {
        // Green, red and warning on the light ground are those of large figures; small text has the darker inks.
        let dark: [(String, NSColor, Double)] = [
            ("text", theme.text, 14.5), ("muted", theme.muted, 6.6), ("accent", theme.accent, 7.7), ("green", theme.baseGreenFill, 8.2),
            ("red", theme.dangerFill, 6.5),
        ]
        let light: [(String, NSColor, Double)] = [
            ("text", theme.text, 15.5), ("muted", theme.muted, 4.9), ("accent", theme.accent, 4.8), ("green", theme.baseGreenFill, 4.3),
            ("red", theme.dangerFill, 5.0),
        ]
        for (name, ink, least) in dark { #expect(try contrast(ink, theme.background, .darkAqua) >= least - 0.06, "\(name), dark") }
        for (name, ink, least) in light { #expect(try contrast(ink, theme.background, .aqua) >= least - 0.06, "\(name), light") }
        for ground in [theme.panel, theme.sunk, theme.background, theme.sidebarBackground] {
            for name in [NSAppearance.Name.darkAqua, .aqua] {
                for ink in [theme.text, theme.accentInk, theme.baseGreen, theme.danger, theme.warning] {
                    let (written, below) = (try hex(ink, name), try hex(ground, name))
                    #expect(try contrast(ink, ground, name) >= 4.5, "\(written) on \(below)")
                }
            }
        }
    }

    @Test("None of the old greys stands anywhere in the code")
    func oldGreys() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")
        let old = ["1E1E20", "18181A", "252528", "2E2E32", "38383D", "29292D", "3A3A3E", "242426", "F5F5F7", "ECECEE", "EBEBEE", "DEDEE3", "ECECEF", "F2F2F4"]
            .map { hex in
                let parts = [hex.prefix(2), hex.dropFirst(2).prefix(2), hex.suffix(2)]
                return parts.map { "0x\($0)" }.joined(separator: ", ")
            }
        for folder in ["KeelUI", "KeelApp"] {
            let files = try #require(FileManager.default.enumerator(at: sources.appending(path: folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                for grey in old { #expect(!text.contains(grey), "\(grey) in \(file.lastPathComponent)") }
            }
        }
    }
}
