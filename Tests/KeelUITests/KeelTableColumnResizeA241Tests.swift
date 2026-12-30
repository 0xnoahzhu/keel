import AppKit
import Foundation
import Testing
@testable import KeelUI

/// A241 P6: `KeelTableView` column edge resize obeys P1-P3 (begins from shown rect, >2 pt threshold,
/// click sorts, double-click resets without sorting in between, Esc cancels, release moves nothing).
@Suite("KeelUI A241 — KeelTableView column edge resize", .serialized)
@MainActor
struct KeelTableColumnResizeA241Tests {
    private func makeHostedTable(width: CGFloat = 720, height: CGFloat = 240) -> (NSWindow, KeelTableView) {
        OffscreenRenderer.prepareHeadlessApplication()
        // Sum of base widths = 120 + 80 + 80 + 80 = 360 < 720, so column 0 (flexible) is shown much wider (~460 pt)!
        let columns = [
            KeelTableColumn(id: "sym", title: "Symbol", alignment: .left, width: 120, minWidth: 72, maxWidth: 640, isFlexible: true, isPinnedLeading: true),
            KeelTableColumn(id: "last", title: "Last", alignment: .right, width: 80, minWidth: 48, maxWidth: 320),
            KeelTableColumn(id: "chg", title: "Chg", alignment: .right, width: 80, minWidth: 48, maxWidth: 320),
            KeelTableColumn(id: "val", title: "Value", alignment: .right, width: 80, minWidth: 48, maxWidth: 320)
        ]
        let table = KeelTableView(columns: columns, entries: [])
        table.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = table
        table.layoutSubtreeIfNeeded()
        return (window, table)
    }

    private func makeEvent(
        _ type: NSEvent.EventType,
        in window: NSWindow,
        table: KeelTableView,
        headerPoint: CGPoint,
        clickCount: Int = 1
    ) throws -> NSEvent {
        let winPt = table.convert(headerPoint, to: nil)
        return try #require(NSEvent.mouseEvent(
            with: type,
            location: winPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: clickCount,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
    }

    private func hitView(in table: KeelTableView, at headerPoint: CGPoint) -> NSView? {
        let ptInSuper = table.convert(headerPoint, to: table.superview)
        return table.hitTest(ptInSuper)
    }

    @Test("Press on flexible column edge moves nothing, >2 pt drag starts from shown width without jump, release moves nothing, Esc reverts")
    func dragFlexibleColumnStartsFromShownRect() throws {
        let (window, table) = makeHostedTable()
        let before = table.columnFrames()
        // Column 0 is shown much wider than its base width 120.
        #expect(before[0].width > 300)
        let edgeX = before[0].maxX
        let y = before[0].midY

        let target = try #require(hitView(in: table, at: CGPoint(x: edgeX, y: y)))
        // Press moves nothing.
        target.mouseDown(with: try makeEvent(.leftMouseDown, in: window, table: table, headerPoint: CGPoint(x: edgeX, y: y)))
        table.layoutSubtreeIfNeeded()
        #expect(table.columnFrames() == before)

        // +1 pt moves nothing (<= 2 pt threshold).
        target.mouseDragged(with: try makeEvent(.leftMouseDragged, in: window, table: table, headerPoint: CGPoint(x: edgeX + 1, y: y)))
        table.layoutSubtreeIfNeeded()
        #expect(table.columnFrames() == before)

        // +10 pt moves edge +10 pt from SHOWN edge (not jumping back to col.width 120!).
        target.mouseDragged(with: try makeEvent(.leftMouseDragged, in: window, table: table, headerPoint: CGPoint(x: edgeX + 10, y: y)))
        table.layoutSubtreeIfNeeded()
        let atPlus10 = table.columnFrames()
        #expect(abs(atPlus10[0].maxX - (edgeX + 10)) <= 0.5,
                "KeelTableView edge jumped to \(atPlus10[0].maxX) instead of \(edgeX + 10)")

        // Escape reverts back to before press.
        #expect(table.handleKeyEvent(keyCode: 53) == true)
        table.layoutSubtreeIfNeeded()
        #expect(table.columnFrames() == before)
        target.mouseUp(with: try makeEvent(.leftMouseUp, in: window, table: table, headerPoint: CGPoint(x: edgeX + 10, y: y)))
        table.layoutSubtreeIfNeeded()
        #expect(table.columnFrames() == before)

        // Drag -20 pt and release: release moves nothing!
        target.mouseDown(with: try makeEvent(.leftMouseDown, in: window, table: table, headerPoint: CGPoint(x: edgeX, y: y)))
        target.mouseDragged(with: try makeEvent(.leftMouseDragged, in: window, table: table, headerPoint: CGPoint(x: edgeX - 20, y: y)))
        table.layoutSubtreeIfNeeded()
        let beforeRelease = table.columnFrames()
        #expect(abs(beforeRelease[0].maxX - (edgeX - 20)) <= 0.5,
                "KeelTableView -20 pt edge at \(beforeRelease[0].maxX), expected \(edgeX - 20)")
        target.mouseUp(with: try makeEvent(.leftMouseUp, in: window, table: table, headerPoint: CGPoint(x: edgeX - 20, y: y)))
        table.layoutSubtreeIfNeeded()
        #expect(table.columnFrames() == beforeRelease, "KeelTableView release moved columns")
    }

    @Test("Click on edge without movement sorts the head it is in; last column has no trailing grip while filled")
    func edgeClickSortsAndLastColumnHasNoGripWhileFilled() async throws {
        let (window, table) = makeHostedTable()
        let before = table.columnFrames()
        let edgeX = before[1].maxX
        let y = before[1].midY

        // Click 2 pt left of column 1's right edge (inside "last"): sorts "last" without changing widths.
        let target = try #require(hitView(in: table, at: CGPoint(x: edgeX - 2, y: y)))
        target.mouseDown(with: try makeEvent(.leftMouseDown, in: window, table: table, headerPoint: CGPoint(x: edgeX - 2, y: y)))
        target.mouseUp(with: try makeEvent(.leftMouseUp, in: window, table: table, headerPoint: CGPoint(x: edgeX - 2, y: y)))
        // The sort waits 250 ms for a second click; a busy Mac may need longer.
        for _ in 0..<100 where table.sortState == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(table.sortState?.columnId == "last")
        #expect(table.columnFrames() == before)

        // Double-click on edge after dragging resets to default width without sorting in between.
        table.sortState = nil
        target.mouseDown(with: try makeEvent(.leftMouseDown, in: window, table: table, headerPoint: CGPoint(x: edgeX, y: y)))
        target.mouseDragged(with: try makeEvent(.leftMouseDragged, in: window, table: table, headerPoint: CGPoint(x: edgeX + 20, y: y)))
        target.mouseUp(with: try makeEvent(.leftMouseUp, in: window, table: table, headerPoint: CGPoint(x: edgeX + 20, y: y)))
        table.layoutSubtreeIfNeeded()
        let newEdgeX = table.columnFrames()[1].maxX
        target.mouseDown(with: try makeEvent(.leftMouseDown, in: window, table: table, headerPoint: CGPoint(x: newEdgeX, y: y), clickCount: 1))
        target.mouseUp(with: try makeEvent(.leftMouseUp, in: window, table: table, headerPoint: CGPoint(x: newEdgeX, y: y), clickCount: 1))
        #expect(table.sortState == nil, "double-click must not sort between clicks")
        target.mouseDown(with: try makeEvent(.leftMouseDown, in: window, table: table, headerPoint: CGPoint(x: newEdgeX, y: y), clickCount: 2))
        target.mouseUp(with: try makeEvent(.leftMouseUp, in: window, table: table, headerPoint: CGPoint(x: newEdgeX, y: y), clickCount: 2))
        try await Task.sleep(for: .milliseconds(320))
        table.layoutSubtreeIfNeeded()
        #expect(table.sortState == nil, "double-click must leave sort unchanged")
        #expect(abs(table.columns[1].width - table.columns[1].defaultWidth) <= 0.5)

        // Last column's trailing edge has no resize grip while table is filled.
        let afterReset = table.columnFrames()
        let lastEdgeX = afterReset[3].maxX
        target.mouseDown(with: try makeEvent(.leftMouseDown, in: window, table: table, headerPoint: CGPoint(x: lastEdgeX - 2, y: y)))
        target.mouseDragged(with: try makeEvent(.leftMouseDragged, in: window, table: table, headerPoint: CGPoint(x: lastEdgeX - 30, y: y)))
        target.mouseUp(with: try makeEvent(.leftMouseUp, in: window, table: table, headerPoint: CGPoint(x: lastEdgeX - 30, y: y)))
        table.layoutSubtreeIfNeeded()
        #expect(abs(table.columnFrames()[3].width - afterReset[3].width) <= 0.5)
    }
}
