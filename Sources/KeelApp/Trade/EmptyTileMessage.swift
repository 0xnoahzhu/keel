import AppKit
import KeelUI

/// Why a tile of a gallery has no curve, in the middle of its place: on as many lines as it needs, for a sentence of IB is wider
/// than a tile (`A91`).
@MainActor
enum EmptyTileMessage {
    static func draw(_ message: String, in chart: CGRect, theme: KeelTheme) {
        let width = KeelTypography.measureSingleLine(message, font: KeelTypography.font(.callout)).width
        // Words that do not fit move on, so the last line is rarely full.
        let lines = width <= chart.width ? 1 : (width * 1.15 / max(1, chart.width)).rounded(.up)
        let height = min(chart.height, lines * 16)
        KeelTypography.drawWrapped(
            message, in: CGRect(x: chart.minX, y: chart.midY - height / 2, width: chart.width, height: height), style: .callout,
            color: theme.muted, alignment: .center
        )
    }
}
