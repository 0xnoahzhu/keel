// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A190: `Replay This Moment` of a done order on Orders says what it does wherever the words have room, and the buttons of the chosen row on
/// Positions never cover a figure when a person has added columns.
@Suite("Using the app: A190 words on the replay button, and buttons that cover no figure", .serialized)
@MainActor
struct UsingRowWordsA190Tests {
    static let pictures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent(".build/pictures-of-mine")
    static let sides: [(name: String, width: CGFloat?)] = [
        ("none", nil), ("244", KeelMetrics.sidebarMinWidth), ("296", KeelMetrics.sidebarDefaultWidth), ("380", KeelMetrics.sidebarMaxWidth)
    ]

    private func table(_ user: AppUser) -> PortfolioTableView { user.controller.portfolioPageViewController.tableView }

    private func arrange(_ user: AppUser, width: CGFloat, height: CGFloat = 900, side: CGFloat?) async {
        user.window.setContentSize(CGSize(width: width, height: height))
        user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        if user.store.isSidebarVisible != (side != nil) { await user.store.setSidebarVisible(side != nil) }
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        if let side { user.controller.setSidebarWidth(side) }
        user.controller.workspaceRootView.layoutSubtreeIfNeeded()
        await user.settle()
    }

    /// The room between the end of the time of a done order and a button with the words at the end of the row (4 points of air taken off).
    private func roomForWords(_ tv: PortfolioTableView, _ localizer: Localizer) -> CGFloat {
        let time = tv.ordersTrackWidths.prefix { $0.id != "time" }.reduce(CGFloat(4)) { $0 + $1.width }
        let texts = tv.portfolioViewModel.ordersTab.doneTodayRows.filter { !$0.isRejected }.compactMap(\.timeLabel)
        let text = texts.map { ceil(KeelTypography.measureSingleLine($0, font: KeelTypography.figures(ofSize: 13)).width) }.max() ?? 0
        let font = KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .regular, tabularDigits: false)
        let words = ceil(KeelTypography.measureSingleLine(localizer.string("portfolio.action.replayThisMoment"), font: font).width + 10)
        let edge = tv.ordersTableView.enclosingScrollView?.contentView.bounds.maxX ?? 0
        return edge - 8 - words - 4 - (time + 4 + text)
    }

    private func placesLongOrder(_ user: AppUser) async throws {
        let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
        _ = try await user.store.placeOrder(BrokerOrderRequest(
            contract: nvda, side: .sell, orderType: "TRAIL LIMIT", quantity: 100,
            auxPrice: 2.35, trailStopPrice: 170.05, limitPriceOffset: 0.15, tif: .gtc
        ))
        await user.store.flushBrokerEvents()
    }

    private func drawn(by view: NSView) throws -> [DrawnText] {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        return Array(DrawnTextRecorder.stop())
    }

    /// The replay button of a done order as it stands on the screen, in the coordinates of the table.
    private func replayButton(_ tv: PortfolioTableView) -> CGRect? {
        let canvas = tv.ordersTableView
        return canvas.rowActionsOverlay.bodiesById.first { $0.key.contains("replay:") && !$0.value.isHidden }.map { canvas.convert($0.value.bounds, from: $0.value) }
    }

    /// The row of the first done order that has a moment to replay.
    private func doneRow(_ tv: PortfolioTableView) throws -> (index: Int, row: PortfolioDoneTodayRowViewModel) {
        let tab = tv.portfolioViewModel.ordersTab
        let working = tab.workingRows.isEmpty ? 1 : tab.workingRows.count + (tab.caption != nil ? 1 : 0)
        let place = try #require(tab.doneTodayRows.firstIndex { !$0.isRejected && $0.happenedAt != nil })
        return (working + 1 + place, tab.doneTodayRows[place])
    }

    private func spot(_ user: AppUser, _ canvas: NSView, _ point: CGPoint) -> Spot {
        let place = canvas.convert(point, to: nil)
        return .at(place.x, user.window.frame.height - place.y)
    }

    @Test("At 1440 a done order says Replay This Moment beside its time, and only letting go on the button replays", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func wordsInAWideWindow(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 1440, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.ordersTableView
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let widths = tv.ordersTrackWidths.map(\.width)
            let done = try doneRow(tv), place = canvas.rect(ofRow: done.index), time = try #require(done.row.timeLabel)
            #expect(replayButton(tv) == nil)
            try await user.hover(over: spot(user, canvas, CGPoint(x: place.minX + 60, y: place.midY)))
            #expect(tv.ordersTrackWidths.map(\.width) == widths && canvas.rect(ofRow: done.index) == place)

            let button = try #require(replayButton(tv)), name = user.store.localizer.string("portfolio.action.replayThisMoment")
            #expect(button.height == 22, "as high as Clear and the buttons of Positions")
            let texts = try drawn(by: canvas)
            let words = try #require(texts.first { $0.text == name })
            #expect(!words.isCutOff)
            for text in texts where text.text != name && text.frame.midY > place.minY && text.frame.midY < place.maxY {
                #expect(text.frame.minX + text.neededSize.width <= button.minX || text.frame.minX >= button.maxX, "\(text.text)")
            }
            #expect(texts.contains { $0.text == time && !$0.isCutOff })

            // Pulled away before letting go it does nothing; let go on the button it replays.
            user.clock.advance(by: .milliseconds(650))
            let middle = spot(user, canvas, CGPoint(x: button.midX, y: button.midY))
            try await user.holdMouse(on: middle)
            #expect(!user.store.replayEngine.isReplaying)
            await user.dragPointer(by: CGVector(dx: -300, dy: 0))
            await user.letGo()
            #expect(!user.store.replayEngine.isReplaying)
            try await user.click(middle)
            #expect(await user.waits { user.store.replayEngine.isReplaying })
        }
    }

    @Test("From 960 to 1600 the words stand on the second line and wherever they fit on one line, and neither they nor the clock cover a text", arguments: [AppLanguageChoice.english, .simplifiedChinese], [false, true])
    func wordsWhereTheyFit(language: AppLanguageChoice, hasLongOrder: Bool) async throws {
        try await AppUser.opensKeel(width: 1440, settings: KeelSettings(language: language)) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.ordersTableView
            // A long order takes the room: Distance, TIF and Hours go and come back while the window grows, and the words with them.
            if hasLongOrder { try await placesLongOrder(user) }
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let name = user.store.localizer.string("portfolio.action.replayThisMoment"), fill = try #require(user.store.liveExecutions.first)
            user.store.setSelection(.fill(id: fill.id))
            for side in Self.sides {
                var shows: [Bool] = []
                for width in stride(from: CGFloat(960), through: 1600, by: 20) {
                    await arrange(user, width: width, side: side.width)
                    let what = "side \(side.name), window \(Int(width))"
                    let index = try #require(canvas.selectedRowIndexes.first), place = canvas.rect(ofRow: index)
                    let button = try #require(replayButton(tv), "\(what)")
                    #expect(button.minY >= place.minY && button.maxY <= place.maxY, "\(what)")
                    #expect(abs(button.maxX - (canvas.visibleRect.maxX - 8)) <= 1, "\(what)")
                    let texts = try drawn(by: canvas)
                    let hasWords = texts.contains { $0.text == name }
                    #expect(hasWords == (button.width > 40), "\(what)")
                    for text in texts where text.text != name && text.frame.midY > button.minY && text.frame.midY < button.maxY {
                        #expect(text.frame.maxX - (text.frame.width - min(text.frame.width, text.neededSize.width)) <= button.minX, "\(what): \(text.text)")
                    }
                    let room = roomForWords(tv, user.store.localizer)
                    if tv.ordersActionsHaveOwnLine {
                        #expect(hasWords && place.height == 66 && button.minY >= place.minY + 36, "\(what): on the second line")
                    } else if abs(room) > 9 {
                        #expect(hasWords == (room > 0), "\(what): \(room)")
                    }
                    shows.append(hasWords)
                }
                if !hasLongOrder { #expect(shows.last == true, "side \(side.name): the words stand in a wide window") }
            }
        }
    }

    @Test("Beside the docked preview the button has the second line of the chosen row for itself and says its words at every width")
    func wordsBesideThePreview() async throws {
        try await AppUser.opensKeel(width: 1440) { user in
            user.marketMoves = false
            let tv = table(user), canvas = tv.ordersTableView
            user.store.selectPortfolioTab(.orders)
            user.store.setSelection(.fill(id: try #require(user.store.liveExecutions.first).id))
            await user.settle()
            user.store.openPeek()
            #expect(await user.waits { tv.isPreviewDocked })
            let name = user.store.localizer.string("portfolio.action.replayThisMoment")
            for width in stride(from: CGFloat(960), through: 1600, by: 80) {
                await arrange(user, width: width, side: KeelMetrics.sidebarDefaultWidth)
                let index = try #require(canvas.selectedRowIndexes.first), place = canvas.rect(ofRow: index), button = try #require(replayButton(tv))
                #expect(place.height == 66 && button.minY >= place.minY + 36, "\(Int(width))")
                #expect(button.minX >= canvas.visibleRect.minX && button.maxX <= canvas.visibleRect.maxX, "\(Int(width))")
                #expect(try drawn(by: canvas).contains { $0.text == name && !$0.isCutOff }, "\(Int(width))")
            }
        }
    }

    @Test("Pictures: a done order chosen on Orders, wide and narrow, dark and light, both languages (KEEL_A190_PICTURES)")
    func pictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A190_PICTURES"] != nil else { return }
        try FileManager.default.createDirectory(at: Self.pictures, withIntermediateDirectories: true)
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            for width in [CGFloat(1440), 1100, 960] {
                try await AppUser.opensKeel(width: width, settings: KeelSettings(language: language)) { user in
                    user.marketMoves = false
                    user.store.selectPortfolioTab(.orders)
                    user.store.setSelection(.fill(id: try #require(user.store.liveExecutions.first).id))
                    for theme in [AppearanceThemeChoice.dark, .light] {
                        try await user.store.setTheme(theme)
                        await user.settle()
                        let file = "a190-replay-\(Int(width))-\(language == .english ? "en" : "zh")-\(theme.rawValue).png"
                        try user.takesPicture(to: Self.pictures.appendingPathComponent(file))
                    }
                }
            }
        }
    }

    @Test("Measured: the room for the words behind the time of a done order, by window, side bar and language (KEEL_A190_MEASURE)")
    func measuresRoom() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A190_MEASURE"] != nil else { return }
        var out = ""
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            for isLong in [false, true] {
                try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                    user.marketMoves = false
                    let tv = table(user), localizer = user.store.localizer
                    if isLong { try await placesLongOrder(user) }
                    user.store.selectPortfolioTab(.orders)
                    user.store.setSelection(nil)
                    for side in Self.sides {
                        out += "\(language.rawValue) long=\(isLong) side=\(side.name):"
                        for width in stride(from: CGFloat(960), through: 1600, by: 20) {
                            await arrange(user, width: width, side: side.width)
                            out += " \(Int(width))[\(Int(tv.bounds.width))]\(tv.ordersActionsHaveOwnLine ? "L2" : "L1")\(tv.ordersReplayHasWords ? "W" : "s"):\(Int(roomForWords(tv, localizer).rounded(.down)))"
                        }
                        out += "\n"
                    }
                }
            }
        }
        try FileManager.default.createDirectory(at: Self.pictures, withIntermediateDirectories: true)
        try out.write(to: Self.pictures.appendingPathComponent("a190-measure.txt"), atomically: true, encoding: .utf8)
    }
}
