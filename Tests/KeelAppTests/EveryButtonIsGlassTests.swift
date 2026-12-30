import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A145: Future-proof VoiceOver audit proving that every interactive button, pop-up, tab, and radio button
/// across every page, sheet, popover, auxiliary window, preview kind, lock screen, bell message, empty state,
/// and chosen-row state stands on a `KeelGlassBody` (its own, or the capsule of its row), except for the short
/// list of surfaces excluded by `design/docs/LIQUID-GLASS-RULES.md`, section 0.
@Suite("Every button is Liquid Glass (A145)", .serialized)
@MainActor
struct EveryButtonIsGlassTests {

    // MARK: - VoiceOver Glass Audit Engine

    private static let checkedRoles: Set<String> = [
        NSAccessibility.Role.button.rawValue,
        NSAccessibility.Role.popUpButton.rawValue,
        "AXTab",
        NSAccessibility.Role.radioButton.rawValue,
        NSAccessibility.Role.menuButton.rawValue
    ]

    private struct Violation: Hashable, CustomStringConvertible {
        let screen: String
        let role: String
        let label: String
        let ownerType: String
        let elementType: String
        let frame: String
        let reason: String

        var description: String {
            "[\(screen)] \(role) \"\(label)\" owner=\(ownerType) el=\(elementType) @\(frame) -> \(reason)"
        }
    }

    private struct GlassRect {
        let body: KeelGlassBody
        let frameInWindow: CGRect
    }

    /// Short list of VoiceOver elements allowed to stand without a `KeelGlassBody`, each with its reason from
    /// `design/docs/LIQUID-GLASS-RULES.md`, section 0 ("Never glass"):
    /// - rows of tables, lists, and cards/tiles
    /// - links inside a line of text
    /// - sidebar rows
    /// - menu rows
    /// - column heads
    /// - the system's own controls (window buttons, scrollers, tick boxes, switches, sliders, radio rows)
    /// - the thumbnails of Appearance and of the card styles
    private static func allowedWithoutGlassReason(
        element: NSObject,
        owner: NSView,
        role: String,
        label: String
    ) -> String? {
        let ownerType = String(describing: type(of: owner))
        let elementType = String(describing: type(of: element))

        // 1. System's own controls (window buttons, scrollers, tick boxes, switches, sliders, radio rows).
        if owner is NSScroller
            || owner is KeelSwitch
            || owner is KeelCheckbox
            || owner is KeelSlider
            || ownerType.hasPrefix("_NSTheme")
            || ownerType.hasPrefix("NSTheme")
            || elementType.hasPrefix("_NSTheme")
            || ownerType == "FormHoursRadioRowView"
            || ownerType == "OrderReviewWarningRowView"
        {
            return "system/form choice control (design/docs/LIQUID-GLASS-RULES.md, section 0)"
        }

        // 2. Sidebar rows (main watchlist sidebar, Settings sidebar, Notifications category sidebar).
        if ownerType == "SidebarNavRowButton"
            || ownerType == "ListRowsContentView"
            || ownerType == "NotificationCategoryRowView"
            || ownerType == "SettingsSidebarView"
        {
            return "sidebar row (design/docs/LIQUID-GLASS-RULES.md, section 0)"
        }

        // 3. Menu rows (Keel menus, watchlist picker popover rows/commands, option column chooser menu rows).
        if owner is KeelMenuView
            || ownerType == "KeelMenuContentView"
            || ownerType == "OrderTypeMenuBodyView"
            || ownerType == "WatchlistPickerRowsCanvasView"
            || ownerType == "WatchlistPickerPopover"
            || ownerType == "ChooserBodyView"
            || (owner is KeelPopoverView && owner.superview is OptionColumnChooserPopover)
        {
            return "menu row (design/docs/LIQUID-GLASS-RULES.md, section 0)"
        }

        // 4. Table & list column heads.
        if ownerType == "WatchlistColumnHeaderButtonView"
            || ownerType == "PortfolioHeaderView"
            || ownerType == "HistoryHeadView"
            || ownerType == "OptionChainHeaderView"
        {
            return "column head (design/docs/LIQUID-GLASS-RULES.md, section 0)"
        }

        // 5. Table/list rows, order-book rows, chart tiles, account/market figures, replay chart pins, and option-chain bid/ask cells.
        if ownerType == "PageRowsDocumentView"
            || ownerType == "PeekNewsHeadlineRowView"
            || (ownerType == "TradeDetailSurfaceView" && elementType == "PageAccessibilityElement")
            || ownerType == "NotificationRowView"
            || ownerType == "TradeGalleryTilesView"
            || ownerType == "ChartTileView"
            || ownerType == "AccountSummaryView"
            || ownerType == "MarketStripView"
            || ownerType == "ReplayTrackView"
            || ownerType == "LockStocksListBoxView"
            || (owner is KeelScrollView
                && owner.superview is OptionChainTableView
                && elementType == "PageAccessibilityElement"
                && !label.localizedCaseInsensitiveContains("shares"))
        {
            return "table/list/card/chart/figure or option-chain cell (design/docs/LIQUID-GLASS-RULES.md, section 0)"
        }

        // 6. Inline links inside a line of text ("Forgot PIN?", "Diluted cost … ›", "More from IB").
        if ownerType == "LockForgotPinButton"
            || (ownerType == "PeekCardSurfaceView" && (label.localizedCaseInsensitiveContains("diluted") || label.localizedCaseInsensitiveContains("cost")))
            || (ownerType == "OrderFormView" && label.localizedCaseInsensitiveContains("More from IB"))
        {
            return "inline link in a line of text (design/docs/LIQUID-GLASS-RULES.md, section 0)"
        }

        // 7. Thumbnails of Appearance and of the card styles.
        if ownerType == "AppearancePreviewSectionView"
            || ownerType == "CardStylePicker"
            || ownerType == "CardStyleCell"
        {
            return "Appearance or card style thumbnail (design/docs/LIQUID-GLASS-RULES.md, section 0)"
        }

        _ = role
        return nil
    }

    private func collectGlassRects(in root: NSView, window: NSWindow) -> [GlassRect] {
        var result: [GlassRect] = []
        func walk(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0.01 else { return }
            if let body = view as? KeelGlassBody, body.showsSurface {
                let vis = body.visibleRect.intersection(body.bounds)
                if vis.width >= 1, vis.height >= 1 {
                    let rectInWin = toWindowYDown(body.convert(vis, to: nil), in: window)
                    result.append(GlassRect(body: body, frameInWindow: rectInWin))
                }
            }
            for sub in view.subviews { walk(sub) }
        }
        walk(root)
        return result
    }

    private func toWindowYDown(_ rect: CGRect, in window: NSWindow) -> CGRect {
        CGRect(x: rect.minX, y: window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func visibleFrame(of view: NSView, in window: NSWindow) -> CGRect? {
        guard view.window === window, !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0.01 else { return nil }
        let visible = view.visibleRect.intersection(view.bounds)
        guard visible.width >= 1, visible.height >= 1 else { return nil }
        return toWindowYDown(view.convert(visible, to: nil), in: window)
    }

    private func elementHasAction(_ element: NSObject, view: NSView?, role: String) -> Bool {
        if let control = view as? NSControl {
            if control is NSButton {
                return control.action != nil || control is KeelPanelCloseButton || control is ChartFitButton
            }
            return control.action != nil
        }
        if role == "AXTab"
            || role == NSAccessibility.Role.radioButton.rawValue
            || role == NSAccessibility.Role.popUpButton.rawValue {
            return true
        }
        return true
    }

    private func standsOnGlass(
        elementRect: CGRect,
        owner: NSView,
        glassRects: [GlassRect]
    ) -> KeelGlassBody? {
        let center = CGPoint(x: elementRect.midX, y: elementRect.midY)
        for item in glassRects {
            let body = item.body
            let bodyRect = item.frameInWindow
            let coversCenter = bodyRect.insetBy(dx: -1.5, dy: -1.5).contains(center)
            let centeredInside = elementRect.insetBy(dx: -1.5, dy: -1.5).contains(CGPoint(x: bodyRect.midX, y: bodyRect.midY))
                && bodyRect.width >= 12 && bodyRect.height >= 12
            guard coversCenter || centeredInside else { continue }
            if body.isDescendant(of: owner)
                || owner.isDescendant(of: body)
                || body.superview === owner.superview
                || body.superview?.superview === owner.superview
                || (body.superview != nil && owner.isDescendant(of: body.superview!))
                || (owner.superview != nil && body.isDescendant(of: owner.superview!))
                || (body.superview is NoticeCapsuleView && body.superview?.superview != nil && owner.isDescendant(of: body.superview!.superview!))
            {
                return body
            }
        }
        return nil
    }

    /// Walks everything VoiceOver finds in `window` and records every interactive button/pop-up/tab/radio
    /// not backed by a `KeelGlassBody` and not on the short exclusion list.
    private func audit(
        window: NSWindow,
        screen: String,
        into violations: inout [Violation],
        inspectedCount: inout Int
    ) {
        window.layoutIfNeeded()
        guard let root = window.contentView else { return }
        root.layoutSubtreeIfNeeded()
        let glassRects = collectGlassRects(in: root, window: window)
        var seen = Set<ObjectIdentifier>()

        func ask(_ obj: NSObject, _ selectorName: String) -> Any? {
            let sel = NSSelectorFromString(selectorName)
            return obj.responds(to: sel) ? obj.value(forKey: selectorName) : nil
        }

        func textValue(_ val: Any?) -> String {
            switch val {
            case let s as String: return s
            case let a as NSAttributedString: return a.string
            case let n as NSNumber: return n.stringValue
            default: return ""
            }
        }

        func elementFrame(_ obj: NSObject, view: NSView?, owner: NSView) -> CGRect? {
            if let view { return visibleFrame(of: view, in: window) }
            guard let ownerVis = visibleFrame(of: owner, in: window),
                  let screenRect = (ask(obj, "accessibilityFrame") as? NSValue)?.rectValue else { return nil }
            let winRect = toWindowYDown(window.convertFromScreen(screenRect), in: window).intersection(ownerVis)
            return (winRect.width >= 1 && winRect.height >= 1) ? winRect : nil
        }

        func walk(_ node: AnyObject, owner: NSView, depth: Int) {
            guard depth < 64, let obj = node as? NSObject, seen.insert(ObjectIdentifier(obj)).inserted else { return }
            let view = obj as? NSView ?? (obj as? NSCell)?.controlView
            if let view, view.isHiddenOrHasHiddenAncestor { return }
            let home = view ?? owner

            let isElement = (ask(obj, "isAccessibilityElement") as? Bool) == true
            if isElement, let frame = elementFrame(obj, view: view, owner: home) {
                let role = textValue(ask(obj, "accessibilityRole"))
                if Self.checkedRoles.contains(role), elementHasAction(obj, view: view, role: role) {
                    inspectedCount += 1
                    let rawLabel = textValue(ask(obj, "accessibilityLabel"))
                    let label = rawLabel.isEmpty ? textValue(ask(obj, "accessibilityTitle")) : rawLabel
                    if standsOnGlass(elementRect: frame, owner: home, glassRects: glassRects) == nil {
                        if Self.allowedWithoutGlassReason(
                            element: obj,
                            owner: home,
                            role: role,
                            label: label
                        ) == nil {
                            let frameDesc = "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
                            violations.append(Violation(
                                screen: screen,
                                role: role,
                                label: label,
                                ownerType: String(describing: type(of: home)),
                                elementType: String(describing: type(of: obj)),
                                frame: frameDesc,
                                reason: "no KeelGlassBody"
                            ))
                        }
                    }
                }
            }

            if let children = ask(obj, "accessibilityChildren") as? NSArray {
                for child in children {
                    walk(child as AnyObject, owner: home, depth: depth + 1)
                }
            }
        }

        walk(root, owner: root, depth: 0)
    }

    private func reportAndExpectClean(_ violations: [Violation], inspected: Int, group: String) {
        let unique = Array(NSOrderedSet(array: violations).compactMap { $0 as? Violation })
        if !unique.isEmpty {
            print("=== EveryButtonIsGlass (\(group)): \(unique.count) violation(s) out of \(inspected) checked ===")
            for v in unique { print("  \(v)") }
        }
        let msg = "\(group): found \(unique.count) non-glass interactive VoiceOver control(s):\n"
            + unique.prefix(50).map(\.description).joined(separator: "\n")
        #expect(unique.isEmpty, Comment(rawValue: msg))
        #expect(inspected > 0, "\(group): VoiceOver audit inspected 0 controls")
    }

    // MARK: - 1. Portfolio & History (all tabs, popovers, alerts, chosen rows, empty states)

    @Test("1. Portfolio and History: every VoiceOver button/pop-up/tab/radio stands on KeelGlassBody")
    func portfolioAndHistoryStates() async throws {
        var violations: [Violation] = []
        var inspected = 0

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // Portfolio Positions (default + chosen row)
            audit(window: user.window, screen: "Portfolio-Positions", into: &violations, inspectedCount: &inspected)
            user.store.setSelection(.position(id: "NVDA"))
            await user.settle()
            audit(window: user.window, screen: "Portfolio-Positions-Chosen", into: &violations, inspectedCount: &inspected)

            // What If open
            user.store.setWhatIfOpen(true)
            user.store.setWhatIfMovePercent(-5.0)
            await user.settle()
            audit(window: user.window, screen: "Portfolio-WhatIf", into: &violations, inspectedCount: &inspected)
            user.store.setWhatIfOpen(false)
            await user.settle()

            // Margin Outlook popover
            user.store.toggleMarginOutlookPopover()
            await user.settle()
            audit(window: user.window, screen: "Portfolio-MarginOutlook", into: &violations, inspectedCount: &inspected)
            user.store.closePopover()
            await user.settle()

            // Column Chooser popover
            let pvc = user.controller.portfolioPageViewController
            let colRect = pvc.tableView.columnsButtonAnchorRect(in: user.controller.workspaceRootView)
            user.store.togglePortfolioColumnChooser(anchor: OverlayAnchorRect(
                x: Double(colRect.minX), y: Double(colRect.minY), width: Double(colRect.width), height: Double(colRect.height)
            ))
            await user.settle()
            audit(window: user.window, screen: "Portfolio-Columns", into: &violations, inspectedCount: &inspected)
            user.store.closePopover()
            await user.settle()

            // Orders tab + chosen row + Modify popover + Cancel Order alert + Cancel All alert
            user.store.selectPortfolioTab(.orders)
            user.store.setSelection(.order(id: "o2"))
            await user.settle()
            audit(window: user.window, screen: "Portfolio-Orders-Chosen", into: &violations, inspectedCount: &inspected)

            let modRect = pvc.tableView.modifyAnchorRect(forOrderId: "o2", in: user.controller.workspaceRootView).map {
                OverlayAnchorRect(x: Double($0.minX), y: Double($0.minY), width: Double($0.width), height: Double($0.height))
            }
            _ = user.store.openModifyOrderPopover(orderId: "o2", anchor: modRect)
            await user.settle()
            audit(window: user.window, screen: "Portfolio-ModifyPopover", into: &violations, inspectedCount: &inspected)
            user.store.closePopover()
            await user.settle()

            _ = user.store.askCancelOrder(id: "o1")
            await user.settle()
            audit(window: user.window, screen: "Portfolio-CancelOrderAlert", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            try await user.click("Cancel All\u{2026}")
            await user.settle()
            audit(window: user.window, screen: "Portfolio-CancelAllAlert", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            // Filled & Cancelled + chosen rows
            user.store.selectPortfolioTab(.filled)
            user.store.setSelection(.fill(id: "f1"))
            await user.settle()
            audit(window: user.window, screen: "Portfolio-Filled-Chosen", into: &violations, inspectedCount: &inspected)

            user.store.selectPortfolioTab(.cancelled)
            user.store.setSelection(.cancelledOrder(id: "c1"))
            await user.settle()
            audit(window: user.window, screen: "Portfolio-Cancelled-Chosen", into: &violations, inspectedCount: &inspected)

            // Portfolio Gallery
            user.store.selectPortfolioTab(.positions)
            user.store.setDisplayMode(.gallery, for: .portfolio)
            user.store.setSelection(.position(id: "NVDA"))
            await user.settle()
            audit(window: user.window, screen: "Portfolio-Gallery", into: &violations, inspectedCount: &inspected)
            user.store.setDisplayMode(.list, for: .portfolio)
            await user.settle()

            // History page (empty + with data + chosen row + Statements popover)
            _ = await user.store.dispatchCommand(.history)
            await user.settle()
            audit(window: user.window, screen: "History-Empty", into: &violations, inspectedCount: &inspected)

            let sample = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 11, day: 30))
            await user.store.tradeHistory.importStatement(ActivityStatement(
                account: sample.account, period: sample.period, generatedAt: sample.generatedAt, trades: sample.trades
            ))
            await user.settle()
            if let first = user.store.tradeHistory.content.trades.first {
                user.store.setSelection(.trade(first.id))
            }
            await user.settle()
            audit(window: user.window, screen: "History-Chosen", into: &violations, inspectedCount: &inspected)

            let hist = user.controller.historyPageViewController
            hist.historyView.statementsButton.onPress?(hist.historyView.statementsButton.bounds)
            await user.settle()
            audit(window: user.window, screen: "History-Statements", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()
        }

        // Portfolio not-connected empty state
        try await AppUser.opensKeel(gateway: .refuses(.notConnected)) { user in
            user.marketMoves = false
            audit(window: user.window, screen: "Portfolio-NotConnected", into: &violations, inspectedCount: &inspected)
        }

        reportAndExpectClean(violations, inspected: inspected, group: "Portfolio+History")
    }

    // MARK: - 2. Trade, Options, and Charts

    @Test("2. Trade, Options, and Charts: every VoiceOver button/pop-up/tab/radio stands on KeelGlassBody")
    func tradeOptionsAndChartsStates() async throws {
        var violations: [Violation] = []
        var inspected = 0

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            _ = await user.store.dispatchCommand(.trade)
            await user.settle()
            audit(window: user.window, screen: "Trade-Chart", into: &violations, inspectedCount: &inspected)

            // Trade detail tabs: Book, News + News Reader, Facts & Hours, Activity
            for (tab, tabName) in [(TradeDetailTabId.book, "book"), (.news, "news"), (.facts, "facts"), (.activity, "activity")] {
                user.store.selectTradeDetailTab(tab)
                await user.settle()
                audit(window: user.window, screen: "Trade-Detail-\(tabName)", into: &violations, inspectedCount: &inspected)
            }
            user.store.selectTradeDetailTab(.news)
            await user.settle()
            let detailVC = user.controller.tradePageViewController.detailViewController
            if let headline = detailVC.viewModel.news.headlines.first {
                await detailVC.openArticle(id: headline.id)
                await user.settle()
                audit(window: user.window, screen: "Trade-NewsReader", into: &violations, inspectedCount: &inspected)
                await user.press(.escape)
                await user.settle()
            }

            // Replay bar calendar popover
            user.controller.tradePageViewController.replayTimelineBarView.toggleCalendar()
            await user.settle()
            audit(window: user.window, screen: "Trade-ReplayCalendar", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            // Sidebar list popover & Add Symbol
            let titleAnchor = user.controller.sidebarViewController.listPaneView.titleAnchorInRoot(user.controller.workspaceRootView)
            await user.store.toggleWatchlistPickerPopover(anchor: OverlayAnchorRect(
                x: Double(titleAnchor.minX), y: Double(titleAnchor.minY), width: Double(titleAnchor.width), height: Double(titleAnchor.height)
            ))
            await user.settle()
            audit(window: user.window, screen: "Sidebar-ListPopover", into: &violations, inspectedCount: &inspected)
            user.store.closePopover()
            await user.settle()

            // Trade with sidebar hidden (List in its pane)
            await user.press("s", [.control, .command])
            await user.settle()
            audit(window: user.window, screen: "Trade-ListInPane", into: &violations, inspectedCount: &inspected)
            await user.press("s", [.control, .command])
            await user.settle()

            // Trade Gallery
            user.store.setDisplayMode(.gallery, for: .trade)
            await user.settle()
            audit(window: user.window, screen: "Trade-Gallery", into: &violations, inspectedCount: &inspected)
            user.store.setDisplayMode(.list, for: .trade)
            await user.settle()

            // Options Chain + Iron Condor Strategy Builder + Columns popover + Index empty state
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            let oc = user.controller.tradePageViewController.optionChainViewController
            await oc.ensureChainLoaded()
            await user.settle()
            audit(window: user.window, screen: "Options-Chain", into: &violations, inspectedCount: &inspected)

            _ = await oc.applyStrategyTemplate(.ironCondor)
            await user.settle()
            audit(window: user.window, screen: "Options-IronCondor", into: &violations, inspectedCount: &inspected)

            oc.toggleColumnChooserPopover()
            await user.settle()
            audit(window: user.window, screen: "Options-Columns", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            await user.store.selectSymbol("SPX", page: .trade, tradeSubView: .optionChain)
            await oc.ensureChainLoaded()
            await user.settle()
            audit(window: user.window, screen: "Options-IndexEmpty", into: &violations, inspectedCount: &inspected)

            // Charts 4-up, Add Symbol popover, Empty set
            _ = await user.store.dispatchCommand(.charts)
            await user.settle()
            audit(window: user.window, screen: "Charts-Grid", into: &violations, inspectedCount: &inspected)

            _ = await user.store.openChartsAddSymbolPopover()
            await user.settle()
            audit(window: user.window, screen: "Charts-AddSymbol", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            user.store.selectChartsGridSet(id: "etfs")
            await user.settle()
            for tile in user.controller.chartsPageViewController.viewModel.tiles {
                _ = await user.store.removeSymbolFromActiveChartsSet(tile.symbol)
            }
            await user.settle()
            audit(window: user.window, screen: "Charts-EmptySet", into: &violations, inspectedCount: &inspected)
        }

        reportAndExpectClean(violations, inspected: inspected, group: "Trade+Options+Charts")
    }

    // MARK: - 3. Bell Popover, Notices at the Bell, Toolbar Search, and Notifications Page

    @Test("3. Bell, Notices, Search, and Notifications: every VoiceOver button/pop-up/tab/radio stands on KeelGlassBody")
    func bellNotificationsAndToolbarStates() async throws {
        var violations: [Violation] = []
        var inspected = 0

        try await AppUser.opensKeel { user in
            user.marketMoves = false

            // Notice capsule coming out of the bell
            let loc = user.store.localizer
            user.store.tell(.info, "checkmark", loc.format("notice.order.sent", "Buy 100 NVDA"), "Limit 184.36", goal: .orders)
            await user.settle()
            audit(window: user.window, screen: "Toolbar-NoticeCapsule", into: &violations, inspectedCount: &inspected)

            // Command Palette / Toolbar Search
            await user.press("k", .command)
            await user.settle()
            audit(window: user.window, screen: "Toolbar-SearchPalette", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            // Bell Popover (Notifications + Alerts + Move Level)
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            let notifModel = user.controller.alertsCoordinator.notifications
            notifModel.chooseTab(.notifications)
            notifModel.togglePopover(anchor: OverlayAnchorRect(
                x: Double(bell.minX), y: Double(bell.minY), width: Double(bell.width), height: Double(bell.height)
            ))
            await user.settle()
            audit(window: user.window, screen: "Bell-Notifications", into: &violations, inspectedCount: &inspected)

            notifModel.chooseTab(.alerts)
            await user.settle()
            audit(window: user.window, screen: "Bell-Alerts", into: &violations, inspectedCount: &inspected)

            if let first = notifModel.alertRows.first {
                notifModel.beginMovingLevel(of: first.id)
                await user.settle()
                audit(window: user.window, screen: "Bell-Alerts-MoveLevel", into: &violations, inspectedCount: &inspected)
            }
            await user.press(.escape)
            await user.press(.escape)
            await user.settle()

            // Notifications Page (normal + empty state)
            _ = await user.store.dispatchCommand(.notifications)
            notifModel.chooseCategory(.needsAction)
            await user.settle()
            audit(window: user.window, screen: "Notifications-Page", into: &violations, inspectedCount: &inspected)

            for row in notifModel.pageGroups.flatMap(\.rows) {
                await notifModel.perform(.setHandled(true), on: row.id)
            }
            await user.settle()
            audit(window: user.window, screen: "Notifications-Empty", into: &violations, inspectedCount: &inspected)
        }

        reportAndExpectClean(violations, inspected: inspected, group: "Bell+Search+Notifications")
    }

    // MARK: - 4. Sheets, Auxiliary Windows, and Lock Screen

    @Test("4. Sheets, Own Windows, and Lock Screen: every VoiceOver button/pop-up/tab/radio stands on KeelGlassBody")
    func sheetsAndOwnWindowsStates() async throws {
        var violations: [Violation] = []
        var inspected = 0

        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let mainWindow = user.window

            // Order Window: Stock + Bracket + More from IB + GTD popover + Conditions popover + Order Type menu + Review
            _ = await user.store.dispatchCommand(.trade)
            _ = await user.store.dispatchCommand(.buy)
            await user.settle()
            let orderCtrl = user.controller.orderWindowSheetController
            orderCtrl.applyTicketMutation { vm in
                vm.setBracket(true)
                vm.isMoreFromIBOpen = true
            }
            await user.settle()
            audit(window: mainWindow, screen: "OrderWindow-StockForm", into: &violations, inspectedCount: &inspected)

            orderCtrl.openOrderTypeMenu(highlightedType: .marketToLimit)
            await user.settle()
            audit(window: mainWindow, screen: "OrderWindow-TypeMenu", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            orderCtrl.openConditionsEditorPopover()
            await user.settle()
            audit(window: mainWindow, screen: "OrderWindow-Conditions", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            orderCtrl.openGoodTillDatePickerPopover()
            await user.settle()
            audit(window: mainWindow, screen: "OrderWindow-GTD", into: &violations, inspectedCount: &inspected)
            await user.press(.escape)
            await user.settle()

            _ = orderCtrl.triggerReviewButton()
            await user.settle()
            audit(window: mainWindow, screen: "OrderWindow-Review", into: &violations, inspectedCount: &inspected)
            await user.store.closeOrderWindow()
            await user.settle()

            // New Alert Window (Price)
            user.store.openAlertWindow(.symbol("NVDA"))
            _ = await user.nowSees(.kind(AlertWindowBodyView.self))
            await user.settle()
            audit(window: mainWindow, screen: "NewAlert-Price", into: &violations, inspectedCount: &inspected)
            if let id = user.store.overlays.sheet?.id { user.store.closeSheet(id) }
            await user.settle()

            // Make Card Sheet
            user.store.setSelection(.position(id: "NVDA"))
            user.store.cards.open()
            await user.settle()
            audit(window: mainWindow, screen: "MakeCard-Sheet", into: &violations, inspectedCount: &inspected)
            user.store.cards.close()
            await user.settle()

            // Manage Lists Sheet
            user.store.openSheet("manageLists")
            await user.settle()
            audit(window: mainWindow, screen: "ManageLists-Sheet", into: &violations, inspectedCount: &inspected)
            if let id = user.store.overlays.sheet?.id { user.store.closeSheet(id) }
            await user.settle()

            // Import Statement Sheet
            user.store.openSheet(ImportStatementSheet.sheetId)
            await user.settle()
            audit(window: mainWindow, screen: "ImportStatement-Sheet", into: &violations, inspectedCount: &inspected)
            if let id = user.store.overlays.sheet?.id { user.store.closeSheet(id) }
            await user.settle()

            // Note a Problem Sheet
            _ = await user.store.dispatchCommand(.noteProblem)
            await user.settle()
            audit(window: mainWindow, screen: "NoteProblem-Sheet", into: &violations, inspectedCount: &inspected)
            if let id = user.store.overlays.sheet?.id { user.store.closeSheet(id) }
            await user.settle()

            // Export for Another Mac Sheet
            user.store.anotherMac.openExport()
            await user.store.anotherMac.settled()
            await user.settle()
            audit(window: mainWindow, screen: "AnotherMac-Export", into: &violations, inspectedCount: &inspected)
            if let id = user.store.overlays.sheet?.id { user.store.closeSheet(id) }
            await user.settle()

            // Settings Window: all 6 panes + Change PIN
            user.store.openSettings(pane: .general)
            if let win = await user.opensWindow("settings") {
                await user.turns(to: win)
                for pane in SettingsPane.allCases {
                    user.controller.settingsWindowController.viewModel.choosePane(pane)
                    user.controller.settingsWindowController.reloadFromViewModel()
                    await user.settle()
                    audit(window: win, screen: "Settings-\(pane.rawValue)", into: &violations, inspectedCount: &inspected)
                }
                user.controller.settingsWindowController.viewModel.choosePane(.privacyAndSecurity)
                user.controller.settingsWindowController.viewModel.beginPINChange()
                user.controller.settingsWindowController.reloadFromViewModel()
                await user.settle()
                audit(window: win, screen: "Settings-ChangePIN", into: &violations, inspectedCount: &inspected)
                user.controller.settingsWindowController.viewModel.cancelPINChange()
                user.controller.settingsWindowController.reloadFromViewModel()
                win.close()
                await user.settle()
            }
            await user.turns(to: mainWindow)

            // Keyboard Shortcuts Window
            _ = await user.store.dispatchCommand(.shortcuts)
            if let win = await user.opensWindow("settings.shortcuts") {
                await user.turns(to: win)
                audit(window: win, screen: "Window-Shortcuts", into: &violations, inspectedCount: &inspected)
                win.close()
                await user.settle()
            }
            await user.turns(to: mainWindow)

            // About (Settings › About)
            _ = await user.store.dispatchCommand(.about)
            if let win = await user.opensWindow("settings") {
                await user.turns(to: win)
                audit(window: win, screen: "Window-About", into: &violations, inspectedCount: &inspected)
                win.close()
                await user.settle()
            }
            await user.turns(to: mainWindow)

            // Pop-out Chart Window
            _ = await user.store.dispatchCommand(.charts)
            await user.settle()
            _ = await user.store.popOutChartsSet(id: "semis")
            await user.settle()
            if let popWin = user.controller.chartsPageViewController.popOutWindows["semis"]?.window {
                await user.turns(to: popWin)
                audit(window: popWin, screen: "Window-ChartPopOut", into: &violations, inspectedCount: &inspected)
            }
            await user.turns(to: mainWindow)

            // Lock Screen (default + picker + Reset Keel)
            _ = await user.store.lockWorkspace()
            await user.controller.lockScreenCoverView.refreshLockStateAndCandles()
            await user.settle()
            audit(window: mainWindow, screen: "LockScreen-Default", into: &violations, inspectedCount: &inspected)

            await user.controller.lockScreenCoverView.viewModel.togglePicker()
            user.controller.lockScreenCoverView.reloadFromViewModel()
            await user.settle()
            audit(window: mainWindow, screen: "LockScreen-Picker", into: &violations, inspectedCount: &inspected)
            await user.controller.lockScreenCoverView.viewModel.togglePicker()

            await user.controller.lockScreenCoverView.viewModel.openReset()
            user.controller.lockScreenCoverView.reloadFromViewModel()
            await user.settle()
            audit(window: mainWindow, screen: "LockScreen-Reset", into: &violations, inspectedCount: &inspected)
        }

        reportAndExpectClean(violations, inspected: inspected, group: "Sheets+OwnWindows+Lock")
    }

    // MARK: - 5. Every Kind of Preview (Docked & Floating)

    @Test("5. Every Preview kind (docked and floating): every VoiceOver button/pop-up/tab/radio stands on KeelGlassBody")
    func everyPreviewKindStates() async throws {
        var violations: [Violation] = []
        var inspected = 0

        try await AppUser.opensKeel { user in
            user.marketMoves = false

            let targets: [(String, WorkspaceSelection)] = [
                ("StockPosition", .position(id: "NVDA")),
                ("OptionPosition", .position(id: "TSLA-P340")),
                ("Symbol", .symbol("AMZN")),
                ("WorkingOrder", .order(id: "o2")),
                ("Fill", .fill(id: "f1")),
                ("CancelledOrder", .cancelledOrder(id: "c1")),
                ("Notification", .notification(id: "n1")),
                ("Index", .index("SPX")),
                ("TradingDay", .tradeDay(id: "d-0")),
                ("Alert", .alert(id: try #require(user.store.alertEngineState.rules.first).id))
            ]

            for (name, target) in targets {
                user.store.setSelection(target)
                user.store.openPeek()
                await user.store.settlePeek()
                await user.settle()
                audit(window: user.window, screen: "Peek-\(name)", into: &violations, inspectedCount: &inspected)
            }

            // Symbol tabs: Book, News, Details
            user.store.setSelection(.symbol("AMZN"))
            user.store.openPeek()
            await user.store.settlePeek()
            for tab in [PeekTabId.book, .news, .details] {
                user.store.selectPeekTab(tab)
                await user.store.settlePeek()
                await user.settle()
                audit(window: user.window, screen: "Peek-Symbol-\(tab.rawValue)", into: &violations, inspectedCount: &inspected)
            }

            // Several positions
            user.store.setSelection(.position(id: "NVDA"))
            _ = user.store.toggleMultiSelectedPosition(id: "AAPL")
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()
            audit(window: user.window, screen: "Peek-Several", into: &violations, inspectedCount: &inspected)

            // Option contract (Payoff & Price)
            let callContract = try CanonicalMarket.optionContract(
                underlying: "NVDA",
                expiry: "20261218",
                strike: 185.0,
                right: .call
            )
            user.store.previewOptionContract(callContract)
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()
            audit(window: user.window, screen: "Peek-OptionContract", into: &violations, inspectedCount: &inspected)

            // Floating detached preview
            user.store.setSelection(.position(id: "NVDA"))
            user.store.openPeek()
            user.store.floatPeek(to: PeekPanelPoint(x: 420.0, y: 112.0))
            await user.store.settlePeek()
            await user.settle()
            if let floating = user.controller.peekContainerController.floatingPanel {
                audit(window: floating, screen: "Peek-Floating", into: &violations, inspectedCount: &inspected)
            }
        }

        reportAndExpectClean(violations, inspected: inspected, group: "EveryPreviewKind")
    }
}
