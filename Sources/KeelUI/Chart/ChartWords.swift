import AppKit
import KeelDomain

// The words that lie on the chart itself, each with its place: the names of the hours in the first row, the days in the second, the words
// of the volume by price where neither stands (`PLAN.md` `A102`, point 12). One list for what draws them and for what gives way to them.

struct ChartWord: Hashable {
    let text: String
    let rect: CGRect
}

extension ChartOverlays {
    private static var wordFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular) }
    private static var dayWordFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .semibold) }

    /// `Overnight`, `Pre-market`, ... by the place of their band in the frame.
    static func hourWords(model: ChartCanvasModel, layout: ChartResolvedLayout) -> [(band: Int, word: ChartWord)] {
        guard model.showsSessionBands, !layout.isCompactSparkTile, [.full, .tile, .order].contains(layout.style) else { return [] }
        return layout.frame.bands.enumerated().compactMap { index, band in
            guard band.width > 64, let name = model.sessionLabels[band.session], !name.isEmpty else { return nil }
            let width = KeelTypography.measureSingleLine(name, font: wordFont).width + 4
            guard width + 8 <= CGFloat(band.width) else { return nil }
            let rect = CGRect(x: ChartMath.cg(band.x) + 4, y: ChartMath.cg(layout.frame.plot.minY) + 2, width: width, height: 14)
            return (index, ChartWord(text: name, rect: rect))
        }
    }

    /// The days beside the lines between them. One that does not fit whole at the right end stands on the other side of its line, and
    /// where another day stands there it is left out: the axis below has it.
    static func dayWords(model: ChartCanvasModel, layout: ChartResolvedLayout) -> [ChartWord] {
        guard !layout.isCompactSparkTile, [.full, .tile, .order].contains(layout.style) else { return [] }
        let font = dayWordFont
        let dates = ChartDateWords(localeIdentifier: model.dateLocaleIdentifier)
        let plot = layout.frame.plot
        var words: [ChartWord] = []
        for separator in layout.frame.separators where !separator.label.isEmpty && separator.x.isFinite {
            let text = dates.shown(separator.label)
            let width = KeelTypography.measureSingleLine(text, font: font).width + 4
            var rect = CGRect(x: ChartMath.cg(separator.x) + 4, y: ChartMath.cg(plot.minY) + 16, width: width, height: 14)
            if rect.maxX > ChartMath.cg(plot.maxX) - 2 { rect.origin.x = ChartMath.cg(separator.x) - 4 - width }
            guard rect.minX >= ChartMath.cg(plot.minX), !words.contains(where: { $0.rect.insetBy(dx: -4, dy: 0).intersects(rect) }) else { continue }
            words.append(ChartWord(text: text, rect: rect))
        }
        return words
    }

    /// `Volume profile: last 5 days (IB)`, at the right end of the first row that is free.
    static func profileWord(
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        hours: [(band: Int, word: ChartWord)]? = nil,
        days: [ChartWord]? = nil
    ) -> ChartWord? {
        guard layout.volumeProfile?.rows.isEmpty == false, let caption = model.volumeProfile?.caption, !caption.isEmpty else { return nil }
        let plot = layout.frame.plot
        let width = KeelTypography.measureSingleLine(caption, font: wordFont).width + 4
        let taken = (hours ?? hourWords(model: model, layout: layout)).map(\.word.rect)
            + (days ?? dayWords(model: model, layout: layout)).map(\.rect)
        let places = [2, 16, 30].map {
            CGRect(x: max(4, ChartMath.cg(plot.maxX) - width - 6), y: ChartMath.cg(plot.minY) + $0, width: width, height: 14)
        }
        let free = places.first { place in !taken.contains { $0.insetBy(dx: -4, dy: 0).intersects(place) } } ?? places[2]
        return ChartWord(text: caption, rect: free)
    }

    static var cornerNoteFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .semibold) }

    /// The note in the lower left corner, for example that option prices are not drawn here, with the plate that it stands on.
    static func cornerNoteWord(model: ChartCanvasModel, layout: ChartResolvedLayout) -> ChartWord? {
        guard let note = model.cornerNote, !note.isEmpty, !layout.isCompactSparkTile else { return nil }
        let plot = layout.frame.plot
        let width = min(max(0, ChartMath.cg(plot.width) - 16), KeelTypography.measureSingleLine(note, font: cornerNoteFont).width)
        let y = max(ChartMath.cg(plot.minY) + 4, ChartMath.cg(layout.mainBox.maxY) - 24)
        return ChartWord(text: note, rect: CGRect(x: ChartMath.cg(plot.minX) + 4, y: y - 2, width: width + 8, height: 18))
    }

    /// Of the tag of an average cost, an order or an alert that had to move aside: from its edge to the line it speaks of.
    static func leader(of pill: CGRect, to lineY: CGFloat, isAtLeft: Bool) -> (from: CGPoint, to: CGPoint)? {
        guard abs(pill.midY - lineY) > pill.height * 0.5 + 1 else { return nil }
        let x = isAtLeft ? pill.maxX + 1 : pill.minX - 1
        return (CGPoint(x: x, y: pill.midY), CGPoint(x: x + (isAtLeft ? 10 : -10), y: lineY))
    }
}
