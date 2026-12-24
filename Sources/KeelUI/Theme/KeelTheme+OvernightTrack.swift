import AppKit

extension KeelTheme {
    /// The overnight session on the strip of the day: the quietest piece, darker than the others in both looks (`PLAN.md` `A102`, point 9).
    public var overnightTrack: NSColor {
        dynamicColor(
            dark: Self.srgb(0x25, 0x25, 0x28),
            light: Self.srgb(0xDC, 0xDC, 0xE1)
        )
    }
}
