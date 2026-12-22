import AppKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelUI

/// Rows, tiles and menu items that a view draws without telling VoiceOver. A person sees and clicks them all the same, so the
/// user finds them by their text. A view that learns to speak to VoiceOver needs no entry here any more.
///
/// A row of a table has the name of its texts one after the other: `.row("AAPL")` finds the row with the cell "AAPL".
extension WindowSight {
    func drawnThings(of view: NSView) -> [SeenThing] {
        let drawn: [(role: String, name: String, value: String, rect: CGRect, isEnabled: Bool)]
        switch view {
        case let table as NSTableView: drawn = rows(of: table)
        case let menu as KeelMenuView: drawn = items(of: menu)
        case let chart as ChartCanvasView: drawn = chart.placedTags.map { ("Tag", $0.text, "", $0.frame, true) }
        case let bar as PeekCommandBarView:
            let more = bar.moreButtonRect.isEmpty ? [] : [("Button", "More", "", bar.moreButtonRect, true)]
            drawn = bar.buttonHitRects.map { ("Button", $0.button.title, "", $0.rect, $0.button.isEnabled) } + more
        case let gallery as PortfolioGalleryView:
            guard let document = Self.stored("gridDocumentView", of: gallery) as? NSView else { return [] }
            let tiles = zip(gallery.portfolioViewModel.gallery.tiles, gallery.tileFrames()).map { tile, frame in
                ("Tile", tile.titleText, tile.subtitleText, frame, true)
            }
            return shown(tiles, in: document)
        default:
            // The symbols of a list in the sidebar.
            guard let rows = Self.stored("rows", of: view) as? [ListRowDisplayItem] else { return [] }
            drawn = rows.enumerated().map { index, row in
                ("Row", row.symbol, "\(row.formattedLast) \(row.formattedThird) \(row.formattedChangePercent)",
                 CGRect(x: 0, y: CGFloat(index) * 28, width: view.bounds.width, height: 28), true)
            }
        }
        return shown(drawn, in: view)
    }

    private func shown(_ things: [(role: String, name: String, value: String, rect: CGRect, isEnabled: Bool)], in view: NSView) -> [SeenThing] {
        guard let visible = visibleFrame(of: view) else { return [] }
        return things.compactMap { thing in
            let frame = toWindow(view.convert(thing.rect, to: nil)).intersection(visible)
            guard frame.width >= 1, frame.height >= 1 else { return nil }
            return SeenThing(
                role: thing.role, name: thing.name, value: thing.value, placeholder: "", frame: frame,
                isEnabled: thing.isEnabled, view: view, isOnlyDrawn: true
            )
        }
    }

    private func rows(of table: NSTableView) -> [(role: String, name: String, value: String, rect: CGRect, isEnabled: Bool)] {
        (0..<table.numberOfRows).map { row in
            let texts = table.tableColumns.compactMap { column in
                table.dataSource?.tableView?(table, objectValueFor: column, row: row) as? String
            }
            return ("Row", texts.joined(separator: " | "), "", table.rect(ofRow: row), true)
        }
    }

    private func items(of menu: KeelMenuView) -> [(role: String, name: String, value: String, rect: CGRect, isEnabled: Bool)] {
        var y = KeelMetrics.menuPadding
        return menu.rows.compactMap { row in
            let top = y
            switch row {
            case .separator: y += KeelMetrics.menuSeparatorHeight
            case .header: y += KeelMetrics.menuHeaderHeight
            case .item(let item):
                y += KeelMetrics.menuItemHeight
                let rect = CGRect(x: 0, y: top, width: menu.bounds.width, height: KeelMetrics.menuItemHeight)
                return ("MenuItem", item.title, item.isChecked == true ? "checked" : "", rect, item.isEnabled)
            }
            return nil
        }
    }

    /// A stored property that its view keeps to itself.
    private static func stored(_ name: String, of view: NSView) -> Any? {
        Mirror(reflecting: view).children.first { $0.label == name }?.value
    }
}
