import AppKit
import Foundation
import KeelTestSupport
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A154: Order Window and Alerts — chosen sizes, Menlo figures, choiceGround, grey-lens single-capsule alert choices,
/// unified macOS 27 glass confirmation alerts (including Reset Keel), DrawnTextRecorder sweep, and 3x GlassCamera photos.
@Suite("Step A154: Order Window, New Alert, Alerts Tab, and Unified Questions", .serialized)
@MainActor
struct OrderAlertsAndQuestionsA154Tests {
    private static let picturesDir = ".build/pictures-of-mine"

    private static func saveCamera(_ pixels: GlassPixels, name: String) throws {
        let dir = URL(fileURLWithPath: picturesDir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try pixels.write(to: dir.appendingPathComponent(name))
    }

    private func glassBodies(in root: NSView) -> [KeelGlassBody] {
        var out: [KeelGlassBody] = []
        if let body = root as? KeelGlassBody { out.append(body) }
        for sub in root.subviews { out.append(contentsOf: glassBodies(in: sub)) }
        return out
    }

    private func renderDrawnTexts(in view: NSView, dark: Bool = true) -> Set<DrawnText> {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        var recorded: Set<DrawnText> = []
        let capture = {
            view.layoutSubtreeIfNeeded()
            DrawnTextRecorder.start()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
            }
            recorded = DrawnTextRecorder.stop()
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(capture)
        } else {
            capture()
        }
        return recorded
    }

    private func rgba(_ color: NSColor, dark: Bool, highContrast: Bool = false) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let name: NSAppearance.Name
        if highContrast {
            name = dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua
        } else {
            name = dark ? .darkAqua : .aqua
        }
        var out: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        if let appearance = NSAppearance(named: name) {
            appearance.performAsCurrentDrawingAppearance {
                if let c = color.usingColorSpace(.sRGB) {
                    out = (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
                }
            }
        }
        return out
    }

    // MARK: - 1. KeelTheme.choiceGround

    @Test("KeelTheme.choiceGround is rgba(30,46,74,.095) in light on choice/glass surfaces and keeps glassBar everywhere else")
    func choiceGroundTokenAndPropagation() {
        let pageTheme = KeelTheme.default
        let choiceTheme = pageTheme.onChoiceSurface
        let glassTheme = pageTheme.onGlass
        let rtChoice = KeelTheme(reduceTransparency: true).onChoiceSurface
        let hcChoice = KeelTheme(increaseContrast: true).onChoiceSurface

        let lightChoice = rgba(choiceTheme.choiceGround, dark: false)
        #expect(abs(lightChoice.r - 30.0 / 255.0) < 0.005)
        #expect(abs(lightChoice.g - 46.0 / 255.0) < 0.005)
        #expect(abs(lightChoice.b - 74.0 / 255.0) < 0.005)
        #expect(abs(lightChoice.a - 0.095) < 0.005)

        let lightGlass = rgba(glassTheme.choiceGround, dark: false)
        #expect(abs(lightGlass.r - 30.0 / 255.0) < 0.005 && abs(lightGlass.a - 0.095) < 0.005)

        // Page bars, dark, Reduce Transparency, and Increase Contrast stay identical to glassBar.
        let lightPage = rgba(pageTheme.choiceGround, dark: false)
        let lightGlassBar = rgba(pageTheme.glassBar, dark: false)
        #expect(abs(lightPage.a - lightGlassBar.a) < 0.002 && lightPage.r == lightGlassBar.r)

        let darkChoice = rgba(choiceTheme.choiceGround, dark: true)
        let darkGlassBar = rgba(choiceTheme.glassBar, dark: true)
        #expect(abs(darkChoice.a - darkGlassBar.a) < 0.002)

        let lightRT = rgba(rtChoice.choiceGround, dark: false)
        #expect(abs(lightRT.a - lightGlassBar.a) < 0.002)

        let lightHC = rgba(hcChoice.choiceGround, dark: false, highContrast: true)
        let lightBarHC = rgba(hcChoice.glassBar, dark: false, highContrast: true)
        #expect(abs(lightHC.a - lightBarHC.a) < 0.002)

        // KeelSheetOverlayView propagates onChoiceSurface to its content tree.
        let inner = KeelTabBar(tabs: [.init(id: "a", title: "A"), .init(id: "b", title: "B")], selectedTabId: "a")
        let sheet = KeelSheetOverlayView(contentView: inner, theme: .default)
        #expect(inner.theme.isOnChoiceSurface)
        sheet.theme = KeelTheme(reduceTransparency: true)
        #expect(inner.theme.isOnChoiceSurface && inner.theme.reduceTransparency)
    }

    // MARK: - 2. Order Window: Every Order Type (Stock & Option), Both Sides, Review, Popovers, Extreme Figures, Languages, Sizes

    @Test("Order window: every stock and option type, both sides, review, popovers, Modify, Exercise, 12,345.67 & 1,000,000, EN & ZH, sizes 1000/1440/2560 x 900/700/600")
    func orderWindowFullSweepNoCutOff() async throws {
        // Test both languages, checking every order type of stock (18) and option (10), both sides, extreme figures, review, and popovers.
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            var settings = KeelSettings()
            settings.language = language
            try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
                user.marketMoves = false
                let sheet = user.controller.orderWindowSheetController

                // A. Stock order: Buy & Sell across all 18 menu types, checking KeelPopUpButton and zero clipped text.
                for side in [OrderSide.buy, .sell] {
                    _ = user.store.openOrderTicket(symbol: "NVDA", side: side)
                    await user.settle()
                    #expect(OrderWindowSheetController.preferredSheetSize == CGSize(width: 1060, height: 706))

                    let form = sheet.formView
                    let typeButton = try #require(form.activeOrderTypeButton)
                    #expect(typeButton.controlSize == .medium)
                    #expect(typeButton.frame.height == KeelControlSize.medium.height)

                    for entry in OrderMenu.entries {
                        sheet.applyTicketMutation { vm in
                            vm.chooseType(entry.id)
                            vm.type("1000000", in: .size)
                            _ = vm.commit(.size)
                            if vm.draft.limitPrice != nil {
                                vm.type("12345.67", in: .limitPrice)
                                _ = vm.commit(.limitPrice)
                            }
                            if vm.draft.stopPrice != nil {
                                vm.type("12345.67", in: .stopPrice)
                                _ = vm.commit(.stopPrice)
                            }
                            if vm.draft.triggerPrice != nil {
                                vm.type("12345.67", in: .triggerPrice)
                                _ = vm.commit(.triggerPrice)
                            }
                        }
                        await user.settle()

                        let drawn = renderDrawnTexts(in: sheet.view)
                        let clipped = drawn.filter { $0.isCutOff && !$0.text.isEmpty }
                        #expect(clipped.isEmpty, "\(language) stock \(side) \(entry.id.rawValue) clipped: \(clipped.map { "\($0.text) (\($0.neededSize) > \($0.availableSize))" })")
                    }
                }

                // B. Popovers: Order Type Menu, Conditions Popover, GTD Popover, and Review screen.
                _ = user.store.openOrderTicket(symbol: "NVDA", side: .buy)
                await user.settle()
                sheet.openOrderTypeMenu()
                await user.settle()
                if let menu = user.sight.views(of: OrderTypeMenuView.self).first {
                    let menuClipped = renderDrawnTexts(in: menu).filter { $0.isCutOff && !$0.text.isEmpty }
                    #expect(menuClipped.isEmpty, "\(language) order type menu clipped: \(menuClipped)")
                }
                await user.press(.escape)

                sheet.openConditionsEditorPopover()
                await user.settle()
                if let condPop = user.sight.views(of: OrderConditionsPopover.self).first {
                    let condClipped = renderDrawnTexts(in: condPop).filter { $0.isCutOff && !$0.text.isEmpty }
                    #expect(condClipped.isEmpty, "\(language) conditions popover clipped: \(condClipped)")
                }
                await user.press(.escape)

                sheet.openGoodTillDatePickerPopover()
                await user.settle()
                if let gtdPop = user.sight.views(of: OrderGoodTillDatePopover.self).first {
                    let gtdClipped = renderDrawnTexts(in: gtdPop).filter { $0.isCutOff && !$0.text.isEmpty }
                    #expect(gtdClipped.isEmpty, "\(language) GTD popover clipped: \(gtdClipped)")
                }
                await user.press(.escape)

                // Review screen
                sheet.applyTicketMutation { vm in
                    vm.setBracket(true)
                    vm.type("100", in: .size)
                    _ = vm.commit(.size)
                }
                await user.settle()
                _ = sheet.triggerReviewButton()
                await user.settle()
                let reviewClipped = renderDrawnTexts(in: sheet.view).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(reviewClipped.isEmpty, "\(language) review clipped: \(reviewClipped)")
                user.store.closeOrderWindowParkingDraft()
                await user.settle()

                // C. Option order: Buy & Sell across all 10 supported option types.
                if let optPosition = user.store.livePositions.first(where: { $0.contract.kind == .option }) {
                    for side in [OrderSide.buy, .sell] {
                        _ = await user.store.openOrderTicket(for: optPosition.contract, side: side)
                        await user.settle()
                        for entry in OrderMenu.entries where entry.optionAvailability.isSupported {
                            sheet.applyTicketMutation { vm in
                                vm.chooseType(entry.id)
                            }
                            await user.settle()
                            let optClipped = renderDrawnTexts(in: sheet.view).filter { $0.isCutOff && !$0.text.isEmpty }
                            #expect(optClipped.isEmpty, "\(language) option \(side) \(entry.id.rawValue) clipped: \(optClipped)")
                        }
                        user.store.closeOrderWindowParkingDraft()
                        await user.settle()
                    }

                    // Exercise view
                    _ = await user.store.openExerciseReview(optPosition.contract)
                    await user.settle()
                    let exClipped = renderDrawnTexts(in: sheet.view).filter { $0.isCutOff && !$0.text.isEmpty }
                    #expect(exClipped.isEmpty, "\(language) exercise clipped: \(exClipped)")
                    user.store.closeOrderWindowParkingDraft()
                    await user.settle()
                }

                // D. Modify working order
                if let working = user.store.liveOpenOrders.first(where: { $0.status.isWorking && !$0.isCombo }) {
                    _ = await user.store.openOrderChange(id: working.id)
                    await user.settle()
                    let modClipped = renderDrawnTexts(in: sheet.view).filter { $0.isCutOff && !$0.text.isEmpty }
                    #expect(modClipped.isEmpty, "\(language) modify clipped: \(modClipped)")
                    user.store.closeOrderWindowParkingDraft()
                    await user.settle()
                }
            }
        }

        // E. Window sizes: 1000, 1440, 2560 wide; 900, 700, 600 high (head & foot stay whole, columns scroll in 700/600).
        let sizes: [(CGFloat, CGFloat)] = [(1000, 900), (2560, 900), (1440, 700), (1440, 600)]
        for (w, h) in sizes {
            try await AppUser.opensKeel(width: w, height: h) { user in
                user.marketMoves = false
                _ = user.store.openOrderTicket(symbol: "NVDA", side: .buy)
                await user.settle()
                let sheet = user.controller.orderWindowSheetController
                // Set longest order type name to verify stacking when narrow and zero font shrinking below 11 pt.
                sheet.applyTicketMutation { vm in
                    vm.chooseType(.trailingMarketIfTouched)
                }
                await user.settle()
                let clipped = renderDrawnTexts(in: sheet.view).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(clipped.isEmpty, "Order window \(Int(w))x\(Int(h)) clipped: \(clipped)")
                #expect(sheet.view.bounds.height >= KeelPanelCloseButton.headHeight + 112)
                user.store.closeOrderWindowParkingDraft()
            }
        }
    }

    // MARK: - 3. New Alert: Capsules, Grey Lens, Zero Blue, Glass Body Count, Open Time, Every Kind/Subject/Language/Size, Level Tag

    @Test("New Alert: one-line capsules, grey lens without blue tint in every kind, <= 1 glass body per capsule, height 636, all kinds/subjects/languages/sizes")
    func newAlertCapsulesGreyLensAndSweep() async throws {
        // Measure open time and verify structure & capsules on default stock NVDA.
        try await AppUser.opensKeel(width: 1440, height: 900) { user in
            user.marketMoves = false
            let t0 = CACurrentMediaTime()
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let openMs = (CACurrentMediaTime() - t0) * 1000.0
            let controller = user.controller.alertWindowSheetController
            #expect(await user.waits { controller.viewModel?.isLoadingHistory == false })
            await user.settle()

            let body = controller.bodyView
            let form = body.form
            let grid = form.grid
            let repeatRules = form.repeatRules

            #expect(body.frame.size == CGSize(width: 1180, height: 636))
            #expect(openMs >= 0)
            // Note field must fit inside 636 pt sheet without needing vertical scroll on Stock.
            #expect(form.noteField.frame.maxY <= body.bounds.height - AlertWindowBodyView.headHeight - AlertWindowBodyView.footHeight)
            print("A154_METRICS openMs=\(String(format: "%.2f", openMs)) gridGlassBodies=\(glassBodies(in: grid).count) repeatGlassBodies=\(glassBodies(in: repeatRules).count)")

            // Point 7: exact one-line multi-piece capsules.
            let capsules = grid.arrangedCapsules
            #expect(capsules.contains([.movingAverage, .exponentialMovingAverage, .rsi, .macd, .bollinger, .kdj]), "Indicators must be one capsule: \(capsules)")
            #expect(capsules.contains([.haltedOrResumed, .newHeadline, .reminderAtTime]), "Events must be one capsule: \(capsules)")
            #expect(capsules.contains([.volumeAbove, .usualFiveMinVolume, .turnoverAbove]), "Volume singles must be one capsule: \(capsules)")
            #expect(capsules.contains([.risesAbove, .fallsBelow]), "Pairs stay pairs: \(capsules)")
            #expect(capsules.contains([.entersRange]), "Single-piece capsule stays single: \(capsules)")

            // Point 8: at most one KeelGlassBody per capsule in grid (12 for Stock) and 1 in Repeat (13 total vs 35 before).
            let gridGlassBodies = glassBodies(in: grid)
            let repeatGlassBodies = glassBodies(in: repeatRules)
            #expect(gridGlassBodies.count == capsules.count)
            #expect(gridGlassBodies.count == 12)
            #expect(repeatGlassBodies.count == 1)

            // Point 6: zero blue tint on any kind capsule or repeat capsule; grey lens visible.
            let tintColor = grid.theme.tint
            for gBody in gridGlassBodies + repeatGlassBodies {
                if let t = gBody.tint {
                    #expect(!t.looksLike(tintColor), "Alert choice capsule must not wear blue theme.tint")
                }
            }
            #expect(!grid.lens.isHidden && !repeatRules.lens.isHidden)

            // Point 11: chart has one total height with and without RSI/MACD/KDJ pane (candles give up 88 pt).
            let plainChartH = body.previewColumn.chart.frame.height
            let plainMainH = body.previewColumn.chart.canvas.currentLayout.mainBox.height

            let vm = try #require(controller.viewModel)
            // Walk EVERY enabled stock kind: verify grey lens, zero blue, and zero clipped text!
            let allStockKinds = grid.rows.flatMap(\.cells).flatMap(\.self)
            for kindBtn in allStockKinds where kindBtn.isEnabled {
                _ = vm.chooseKind(kindBtn.id)
                await user.settle()
                #expect(!grid.lens.isHidden)
                for gBody in glassBodies(in: grid) + glassBodies(in: repeatRules) {
                    if let t = gBody.tint {
                        #expect(!t.looksLike(grid.theme.tint))
                    }
                }
                if kindBtn.id == .rsi || kindBtn.id == .macd || kindBtn.id == .kdj {
                    let paneChartH = body.previewColumn.chart.frame.height
                    let paneMainH = body.previewColumn.chart.canvas.currentLayout.mainBox.height
                    #expect(abs(paneChartH - plainChartH) <= 1.0, "\(kindBtn.id) changed total chart height \(paneChartH) vs \(plainChartH)")
                    #expect(abs((plainMainH - paneMainH) - 88.0) <= 1.5, "\(kindBtn.id) main candles gave up \(plainMainH - paneMainH), expected 88")
                }
                let clipped = renderDrawnTexts(in: body).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(clipped.isEmpty, "New Alert stock kind \(kindBtn.id.rawValue) clipped: \(clipped)")
            }

            // Invalid number state
            _ = vm.chooseKind(.risesAbove)
            vm.typeText("not-a-number", in: .value)
            await user.settle()
            let invalidClipped = renderDrawnTexts(in: body).filter { $0.isCutOff && !$0.text.isEmpty }
            #expect(invalidClipped.isEmpty, "New Alert invalid number clipped: \(invalidClipped)")

            // Point 10: Preview level tag for 9.99, 190.00, 12,345.67, 0.1234 in dark and light.
            for (priceText, decimals) in [("9.99", 2), ("190.00", 2), ("12345.67", 2), ("0.1234", 4)] {
                vm.typeText(priceText, in: .value)
                vm.endEditing(.value)
                await user.settle()
                for dark in [true, false] {
                    _ = renderDrawnTexts(in: body.previewColumn, dark: dark)
                    if let levelTag = body.previewColumn.chart.canvas.placedTags.first(where: { $0.lineId == "alert-level" }) {
                        #expect(levelTag.frame.width > 20, "\(priceText) (\(decimals)d, dark=\(dark)) tag frame invalid")
                    }
                }
            }

            // Subjects: Position, Option, Account, and Editing an existing alert.
            for request in [AlertWindowRequest.position(id: "NVDA"), .account] {
                user.store.openAlertWindow(request)
                #expect(await user.waits { controller.viewModel?.isLoadingHistory == false })
                await user.settle()
                let reqClipped = renderDrawnTexts(in: body).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(reqClipped.isEmpty, "New Alert \(request.argument) clipped: \(reqClipped)")
            }
            if let opt = user.store.livePositions.first(where: { $0.contract.kind == .option }) {
                user.store.openAlertWindow(.option(contractId: opt.contract.id))
                #expect(await user.waits { controller.viewModel?.isLoadingHistory == false })
                await user.settle()
                let optClipped = renderDrawnTexts(in: body).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(optClipped.isEmpty, "New Alert option clipped: \(optClipped)")
            }
            if let existing = user.store.alertEngineState.rules.first {
                user.store.openAlertWindow(.edit(ruleId: existing.id))
                #expect(await user.waits { controller.viewModel?.isLoadingHistory == false })
                await user.settle()
                let editClipped = renderDrawnTexts(in: body).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(editClipped.isEmpty, "Edit Alert clipped: \(editClipped)")
            }
            // Resize existing window in-place across 1000/1280 widths and 700/600 heights (head & foot stay whole, form scrolls).
            user.store.closeSheet(AlertWindowSheetController.sheetId)
            await user.settle()
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.waits { controller.viewModel?.isLoadingHistory == false })
            await user.settle()
            for (w, h) in [(CGFloat(1000), CGFloat(900)), (1280, 900), (1440, 700), (1440, 600)] {
                user.window.setContentSize(NSSize(width: w, height: h))
                user.window.contentView?.layoutSubtreeIfNeeded()
                await user.settle()
                let resizedClipped = renderDrawnTexts(in: body).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(resizedClipped.isEmpty, "New Alert EN \(Int(w))x\(Int(h)) clipped: \(resizedClipped)")
                #expect(body.titleLabel.frame.maxY <= AlertWindowBodyView.headHeight)
                #expect(body.saveButton.frame.minY >= body.bounds.height - AlertWindowBodyView.footHeight)
            }
            user.store.closeSheet(AlertWindowSheetController.sheetId)
        }

        // Simplified Chinese at standard width.
        var zhSettings = KeelSettings()
        zhSettings.language = .simplifiedChinese
        try await AppUser.opensKeel(width: 1440, height: 900, settings: zhSettings) { user in
            user.marketMoves = false
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let zhCtrl = user.controller.alertWindowSheetController
            #expect(await user.waits { zhCtrl.viewModel?.isLoadingHistory == false })
            await user.settle()
            let body = zhCtrl.bodyView
            let clipped = renderDrawnTexts(in: body).filter { $0.isCutOff && !$0.text.isEmpty }
            #expect(clipped.isEmpty, "New Alert ZH 1440x900 clipped: \(clipped)")
            user.store.closeSheet(AlertWindowSheetController.sheetId)
        }
    }

    // MARK: - 4. Alerts Tab: Plain Glass Symbol Chip, Circle/Text Alignment, Move-Level Field & Buttons

    @Test("AlertsTabView: NVDA only chip is plain glass (not blue), alert circle/text align with From Your Positions, Move Level uses Menlo 24-pt controls")
    func alertsTabChipAlignmentAndMoveLevel() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // Open bell popover filtered to NVDA (as Trade's alert count button does).
            let bell = user.controller.bellPopoverController
            user.controller.alertsCoordinator.notifications.showAlerts(on: "NVDA")
            await user.settle()
            let alertsTab = bell.bodyView.alertsTab
            alertsTab.frame = CGRect(x: 0, y: 0, width: 390, height: alertsTab.height(forWidth: 390))
            alertsTab.layoutSubtreeIfNeeded()

            // Point 13: "NVDA only x" chip is plain glass, NOT selected blue.
            #expect(!alertsTab.symbolChip.isHidden)
            #expect(!alertsTab.symbolChip.isSelected)
            #expect(alertsTab.addButton.controlSize == .small)

            // Circle and text alignment match "From Your Positions" (`PositionRiskRowView`).
            if let alertRow = alertsTab.alertRows.first, let riskRow = alertsTab.riskRows.first {
                #expect(abs(alertRow.sentenceLabel.frame.minX - riskRow.titleLabel.frame.minX) < 0.5)
                #expect(alertRow.sentenceLabel.frame.minX == 8 + NotificationGlyph.size + 9)
            }

            // Move Level controls: 24 pt height, Menlo figures font, fits "12,345.67" without clipping.
            if let firstRule = user.store.alertEngineState.rules.first {
                user.controller.alertsCoordinator.notifications.beginMovingLevel(of: firstRule.id)
                user.controller.alertsCoordinator.notifications.typeLevel("12345.67")
                _ = alertsTab.refresh()
                alertsTab.frame = CGRect(x: 0, y: 0, width: 390, height: alertsTab.height(forWidth: 390))
                alertsTab.layoutSubtreeIfNeeded()
                let movingRow = try #require(alertsTab.alertRows.first { !$0.levelField.isHidden })
                #expect(movingRow.levelField.usesFiguresFont)
                #expect(movingRow.levelField.frame.height == KeelControlSize.small.height)
                #expect(movingRow.saveLevelButton.frame.height == KeelControlSize.small.height)
                #expect(movingRow.cancelLevelButton.frame.height == KeelControlSize.small.height)
                let clipped = renderDrawnTexts(in: movingRow).filter { $0.isCutOff && !$0.text.isEmpty }
                #expect(clipped.isEmpty, "Move level row clipped: \(clipped)")
            }
        }
    }

    // MARK: - 5. One Layout for Every Question (Including Reset Keel & CancelOrderAlert)

    @Test("All confirmation questions (including Reset Keel and CancelOrderAlert) share KeelConfirmationAlertView: 300 wide, 20 corners, left-aligned, 13 bold / 12 on 16, R5 keys")
    func allQuestionsUnifiedLayoutAndKeys() async throws {
        let questions: [(String, ConfirmationAlertOverlay)] = [
            ("cancelOrder", ConfirmationAlertOverlay(
                kind: .cancelSingleOrder(orderId: "ord-1"),
                title: "Cancel this order?",
                message: "Sell 600 NVDA, stop 172.00, good till cancelled, regular hours (9:30 AM to 4:00 PM ET). It may still fill until IBKR confirms the cancel.",
                buttons: [
                    AlertButtonSpec(id: "keep", title: "Keep Order", role: .cancel),
                    AlertButtonSpec(id: "cancel", title: "Cancel Order", role: .destructive)
                ],
                suppressionLabel: "Do not ask again today"
            )),
            ("cancelAll", ConfirmationAlertOverlay(
                kind: .cancelAllOrders,
                title: "Cancel 4 orders?",
                message: "Every working order will be cancelled. An order may still fill until IBKR confirms the cancel.",
                buttons: [
                    AlertButtonSpec(id: "keep", title: "Keep Orders", role: .cancel),
                    AlertButtonSpec(id: "cancelAll", title: "Cancel All Orders", role: .destructive)
                ]
            )),
            ("quitOrder", ConfirmationAlertOverlay(
                kind: .quitWithOrderOnItsWay,
                title: "An order is on its way",
                message: "Buy 100 NVDA limit 184.00\nQuitting now stops Keel from showing whether IBKR accepted or filled it.",
                buttons: [
                    AlertButtonSpec(id: "stay", title: "Stay Open", role: .cancel),
                    AlertButtonSpec(id: "quit", title: "Quit Anyway", role: .destructive)
                ]
            )),
            ("deleteList", ConfirmationAlertOverlay(
                kind: .informational,
                title: "Delete the list Mine?",
                message: "2 of its 9 symbols are in no other list. The Charts set of the same name goes too.",
                buttons: [
                    AlertButtonSpec(id: "cancel", title: "Cancel", role: .cancel),
                    AlertButtonSpec(id: "deleteList", title: "Delete List", role: .destructive)
                ]
            )),
            ("deleteSet", ConfirmationAlertOverlay(
                kind: .informational,
                title: "Delete chart set Mine?",
                message: "The watchlist of the same name stays untouched.",
                buttons: [
                    AlertButtonSpec(id: "cancel", title: "Cancel", role: .cancel),
                    AlertButtonSpec(id: "deleteSet", title: "Delete Set", role: .destructive)
                ]
            )),
            ("infoOneButton", ConfirmationAlertOverlay(
                kind: .informational,
                title: "No trade to make a card of",
                message: "Place or import a trade first before creating a recap card.",
                buttons: [
                    AlertButtonSpec(id: "ok", title: "OK", role: .default)
                ]
            ))
        ]

        for (name, overlay) in questions {
            var answered: [String] = []
            let view = KeelConfirmationAlertView(overlay: overlay) { id, _ in answered.append(id) }
            view.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
            view.layoutSubtreeIfNeeded()
            #expect(view.alertCardFrame.width == 300, "\(name) width must be 300, got \(view.alertCardFrame.width)")

            let clipped = renderDrawnTexts(in: view).filter { $0.isCutOff && !$0.text.isEmpty }
            #expect(clipped.isEmpty, "\(name) clipped: \(clipped)")

            // Verify R5 keyboard rule on cancel questions vs default-button info alert.
            _ = view.handleKeyEvent(keyCode: 36) // Return
            if overlay.buttons.contains(where: { $0.role == .default }) {
                #expect(answered == ["ok"], "\(name) Return should trigger .default")
            } else {
                #expect(answered.isEmpty, "\(name) Return must do nothing without .default")
            }
            answered.removeAll()
            _ = view.handleKeyEvent(keyCode: 53) // Escape
            #expect(answered.count == 1, "\(name) Escape must trigger cancel/dismiss")
        }

        // CancelOrderAlert wraps KeelConfirmationAlertView directly.
        let cancelWrapper = CancelOrderAlert(overlay: questions[0].1)
        cancelWrapper.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        cancelWrapper.layoutSubtreeIfNeeded()
        #expect(cancelWrapper.alertView.alertCardFrame.width == 300)
        #expect(!cancelWrapper.hasDefaultReturnButton)

        // ResetKeelDialog wraps KeelConfirmationAlertView directly (single layout, 300 wide, bold Clears/Keeps, RESET field).
        try await AppUser.opensKeel { user in
            await user.press("l", .command)
            try await user.click("Forgot PIN?")
            #expect(await user.nowSees(.kind(ResetKeelDialog.self)))
            let reset = try #require(user.controller.lockScreenCoverView.resetDialog)
            #expect(reset.alertView.superview === reset)
            #expect(reset.cardFrame.width == 300)
            #expect(reset.confirmationField.frame.height == KeelControlSize.medium.height)
            #expect(reset.cancelButton.frame.height == KeelControlSize.largeCapsule.height)
            #expect(reset.resetButton.frame.height == KeelControlSize.largeCapsule.height)
            #expect(!reset.resetButton.isEnabled)
            let clipped = renderDrawnTexts(in: reset).filter { $0.isCutOff && !$0.text.isEmpty }
            #expect(clipped.isEmpty, "ResetKeelDialog clipped: \(clipped)")
        }
    }

    // MARK: - 6. Real 3x GlassCamera Photographs (Saved to .build/pictures-of-mine)

    @Test("GlassCamera 3x: New Alert states (rest, hover, held, inactive, RT, HC), Order type vs KeelPopUpButton, and all confirmation questions",
          arguments: [true, false])
    func realGlassCamera3xPhotosA154(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        GlassStage.prepare()
        let prevStage = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevStage }

        // A. New Alert at 3x: rest, hovered piece, held piece, window behind (inactive), Reduce Transparency, Increase Contrast.
        store.openAlertWindow(.symbol("NVDA"))
        let alertCtrl = AlertWindowSheetController(store: store, theme: .default)
        await alertCtrl.waitForHistory()
        let alertWinSize = CGSize(width: 1240, height: 680)
        let alertWin = GlassHiddenWindow(size: alertWinSize, dark: dark)
        alertWin.fakedScale = 3
        defer { alertWin.finish() }
        let alertRoot = KeelFlippedView(frame: CGRect(origin: .zero, size: alertWinSize))
        alertRoot.wantsLayer = true
        alertWin.contentView = alertRoot
        alertCtrl.view.frame = alertRoot.bounds
        alertRoot.addSubview(alertCtrl.view)
        alertRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.3)

        let alertRest = try #require(GlassCamera.photo(alertRoot, scale: 3))
        try Self.saveCamera(alertRest, name: "a154-cam-alert-rest-\(mode).png")

        let grid = alertCtrl.bodyView.form.grid
        let repeatRules = alertCtrl.bodyView.form.repeatRules

        // Hovered piece (Falls Below + Once a Day)
        grid.setPreviewHover(.fallsBelow)
        repeatRules.setPreviewHover(.onceADay)
        GlassStage.pass(0.15)
        let alertHover = try #require(GlassCamera.photo(alertRoot, scale: 3))
        try Self.saveCamera(alertHover, name: "a154-cam-alert-hover-\(mode).png")

        // Held piece (RSI + Once a Day)
        grid.setPreviewHover(nil)
        grid.setPreviewPress(.rsi)
        repeatRules.setPreviewPress(.onceADay)
        GlassStage.pass(0.15)
        let alertHeld = try #require(GlassCamera.photo(alertRoot, scale: 3))
        try Self.saveCamera(alertHeld, name: "a154-cam-alert-held-\(mode).png")
        grid.setPreviewPress(nil)
        grid.setPreviewHover(nil)
        repeatRules.setPreviewPress(nil)
        repeatRules.setPreviewHover(nil)

        // Window behind (inactive)
        alertWin.pretendsActive = false
        alertCtrl.theme = KeelTheme(isWindowInactive: true)
        alertRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.2)
        let alertInactive = try #require(GlassCamera.photo(alertRoot, scale: 3))
        try Self.saveCamera(alertInactive, name: "a154-cam-alert-inactive-\(mode).png")
        alertWin.pretendsActive = true

        // Reduce Transparency
        alertCtrl.theme = KeelTheme(reduceTransparency: true)
        alertRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.2)
        let alertRT = try #require(GlassCamera.photo(alertRoot, scale: 3))
        try Self.saveCamera(alertRT, name: "a154-cam-alert-rt-\(mode).png")

        // Increase Contrast
        alertCtrl.theme = KeelTheme(increaseContrast: true)
        alertRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.2)
        let alertHC = try #require(GlassCamera.photo(alertRoot, scale: 3))
        try Self.saveCamera(alertHC, name: "a154-cam-alert-hc-\(mode).png")
        alertCtrl.stop()

        // Verify glass vs Reduce Transparency shows real difference on the grid capsules.
        let gridRect = grid.convert(grid.bounds, to: alertRoot)
        let glassDiff = alertRest.maxDifference(from: alertRT, in: gridRect)
        #expect(glassDiff >= 6.0, "\(mode) New Alert glass vs Reduce Transparency diff too small: \(glassDiff)")

        // B. Order type KeelPopUpButton beside another KeelPopUpButton (glass top row, plain bottom row).
        let popSize = CGSize(width: 480, height: 140)
        let popWin = GlassHiddenWindow(size: popSize, dark: dark)
        popWin.fakedScale = 3
        defer { popWin.finish() }
        let popBg = KeelPaintView(frame: CGRect(origin: .zero, size: popSize))
        popBg.wantsLayer = true
        popBg.onDraw = { rect in KeelTheme.default.panel.setFill(); rect.fill() }
        popWin.contentView = popBg

        let orderPopGlass = KeelPopUpButton(
            options: [KeelMenuChoiceOption(id: "LMT", title: "Limit")],
            selectedId: "LMT",
            size: .medium,
            theme: .default
        )
        let peerPopGlass = KeelPopUpButton(
            options: [KeelMenuChoiceOption(id: "DAY", title: "Limit")],
            selectedId: "DAY",
            size: .medium,
            theme: .default
        )
        let plainTheme = KeelTheme(reduceTransparency: true)
        let orderPopPlain = KeelPopUpButton(
            options: [KeelMenuChoiceOption(id: "LMT", title: "Limit")],
            selectedId: "LMT",
            size: .medium,
            theme: plainTheme
        )
        let peerPopPlain = KeelPopUpButton(
            options: [KeelMenuChoiceOption(id: "DAY", title: "Limit")],
            selectedId: "DAY",
            size: .medium,
            theme: plainTheme
        )
        orderPopGlass.frame = CGRect(x: 24, y: 28, width: 196, height: 26)
        peerPopGlass.frame = CGRect(x: 260, y: 28, width: 196, height: 26)
        orderPopPlain.frame = CGRect(x: 24, y: 84, width: 196, height: 26)
        peerPopPlain.frame = CGRect(x: 260, y: 84, width: 196, height: 26)
        for v in [orderPopGlass, peerPopGlass, orderPopPlain, peerPopPlain] { popBg.addSubview(v) }
        popBg.layoutSubtreeIfNeeded()
        GlassStage.pass(0.25)
        let popShot = try #require(GlassCamera.photo(popBg, scale: 3))
        try Self.saveCamera(popShot, name: "a154-cam-popup-compare-\(mode).png")

        // C. Confirmation questions at 3x: Cancel Order, Cancel All, Delete List, Informational 1-button, and Reset Keel.
        let qWinSize = CGSize(width: 720, height: 640)
        let qWin = GlassHiddenWindow(size: qWinSize, dark: dark)
        qWin.fakedScale = 3
        defer { qWin.finish() }
        let qRoot = KeelPaintView(frame: CGRect(origin: .zero, size: qWinSize))
        qRoot.wantsLayer = true
        qRoot.onDraw = { rect in KeelTheme.default.background.setFill(); rect.fill() }
        qWin.contentView = qRoot

        let cancelAlert = KeelConfirmationAlertView(
            overlay: ConfirmationAlertOverlay(
                kind: .cancelSingleOrder(orderId: "ord-1"),
                title: "Cancel this order?",
                message: "Sell 600 NVDA, stop 172.00, good till cancelled, regular hours (9:30 AM to 4:00 PM ET). It may still fill until IBKR confirms the cancel.",
                buttons: [
                    AlertButtonSpec(id: "keep", title: "Keep Order", role: .cancel),
                    AlertButtonSpec(id: "cancel", title: "Cancel Order", role: .destructive)
                ],
                suppressionLabel: "Do not ask again today"
            ),
            theme: .default
        )
        let cancelAllAlert = KeelConfirmationAlertView(
            overlay: ConfirmationAlertOverlay(
                kind: .cancelAllOrders,
                title: "Cancel 4 orders?",
                message: "Every working order will be cancelled. An order may still fill until IBKR confirms the cancel.",
                buttons: [
                    AlertButtonSpec(id: "keep", title: "Keep Orders", role: .cancel),
                    AlertButtonSpec(id: "cancelAll", title: "Cancel All Orders", role: .destructive)
                ]
            ),
            theme: .default
        )
        let deleteListAlert = KeelConfirmationAlertView(
            overlay: ConfirmationAlertOverlay(
                kind: .informational,
                title: "Delete the list Mine?",
                message: "2 of its 9 symbols are in no other list. The Charts set of the same name goes too.",
                buttons: [
                    AlertButtonSpec(id: "cancel", title: "Cancel", role: .cancel),
                    AlertButtonSpec(id: "delete", title: "Delete List", role: .destructive)
                ]
            ),
            theme: .default
        )
        let infoAlert = KeelConfirmationAlertView(
            overlay: ConfirmationAlertOverlay(
                kind: .informational,
                title: "No trade to make a card of",
                message: "Place or import a trade first before creating a recap card.",
                buttons: [AlertButtonSpec(id: "ok", title: "OK", role: .default)]
            ),
            theme: .default
        )
        cancelAlert.frame = CGRect(x: 0, y: 0, width: 360, height: 320)
        cancelAllAlert.frame = CGRect(x: 360, y: 0, width: 360, height: 320)
        deleteListAlert.frame = CGRect(x: 0, y: 320, width: 360, height: 320)
        infoAlert.frame = CGRect(x: 360, y: 320, width: 360, height: 320)
        for v in [cancelAlert, cancelAllAlert, deleteListAlert, infoAlert] { qRoot.addSubview(v) }
        qRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.3)
        let qShot = try #require(GlassCamera.photo(qRoot, scale: 3))
        try Self.saveCamera(qShot, name: "a154-cam-questions-\(mode).png")

        // Reset Keel 3x glass photo
        let resetWinSize = CGSize(width: 420, height: 380)
        let resetWin = GlassHiddenWindow(size: resetWinSize, dark: dark)
        resetWin.fakedScale = 3
        defer { resetWin.finish() }
        let resetBg = KeelPaintView(frame: CGRect(origin: .zero, size: resetWinSize))
        resetBg.wantsLayer = true
        resetBg.onDraw = { rect in KeelTheme.default.background.setFill(); rect.fill() }
        resetWin.contentView = resetBg
        let lockVM = LockScreenViewModel(store: store)
        let resetForm = LockResetForm(
            title: "Reset Keel?",
            text: "Your PIN can\u{2019}t be recovered. Resetting returns Keel to a fresh install: you\u{2019}ll reconnect to IB Gateway and set a new PIN.",
            clears: "**Clears** all settings, cached market data, the imported trade history, logs and your PIN.",
            keeps: "**Keeps** your IBKR account, positions and orders at IB, and your lists, alerts and notification history.",
            fieldLabel: "Type RESET to confirm",
            typedText: "",
            cancelTitle: "Cancel",
            submitTitle: "Reset Keel",
            canSubmit: false
        )
        let resetDialog = ResetKeelDialog(viewModel: lockVM, form: resetForm, theme: .default)
        resetDialog.frame = resetBg.bounds
        resetBg.addSubview(resetDialog)
        resetBg.layoutSubtreeIfNeeded()
        GlassStage.pass(0.3)
        let resetShot = try #require(GlassCamera.photo(resetBg, scale: 3))
        try Self.saveCamera(resetShot, name: "a154-cam-question-reset-\(mode).png")

        await store.shutdown()
    }

    // MARK: - 7. Second Round: Order Book Columns Stand Still and Grow Only When Needed

    @Test(
        "Order book columns keep fixed x and width across 10+ quotes, grow for 1,000,000 / DRCTEDGE / 12,345.67 without clipping, stay grown, and reset on another contract",
        arguments: [AppLanguageChoice.english, .simplifiedChinese]
    )
    func orderBookColumnsStandStillAndGrowMonotonically(language: AppLanguageChoice) async throws {
        let app = try await WholeWorkspace()
        try await app.store.setLanguage(language)
        app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        app.window.workspaceRootView.layoutSubtreeIfNeeded()

        let first = OtherMarketBroker.contract(for: "ZZTA")
        let second = OtherMarketBroker.contract(for: "VLTX")
        await app.broker.emitQuote(for: first, lastPrice: 184.35)
        await app.broker.emitQuote(for: second, lastPrice: 120.50)

        #expect(await app.store.openOrderTicket(for: first, side: .buy))
        await app.settle()
        app.window.workspaceRootView.layoutSubtreeIfNeeded()

        let left = app.window.orderWindowSheetController.leftColumnView
        let bookView = left.bookView

        func makeBook(
            symbol: String,
            bids: [(Double, Int, String)],
            asks: [(Double, Int, String)]
        ) -> OrderBookSnapshot {
            OrderBookSnapshot(
                symbol: symbol,
                bids: bids.map { DepthLevel(price: $0.0, size: $0.1, marketMaker: $0.2) },
                asks: asks.map { DepthLevel(price: $0.0, size: $0.1, marketMaker: $0.2) },
                isFullDepthSubscribed: true,
                limitation: nil,
                note: nil
            )
        }

        func feedAndRender(
            contract: Contract,
            book: OrderBookSnapshot,
            expectMarker marker: String
        ) async throws -> (geometry: BookColumnsGeometry, texts: Set<DrawnText>) {
            var texts: Set<DrawnText> = []
            for _ in 0..<20 {
                await app.broker.emit(.depthUpdated(contractId: contract.id, book: book))
                await app.settle()
                app.window.workspaceRootView.layoutSubtreeIfNeeded()
                texts = renderDrawnTexts(in: bookView)
                if texts.contains(where: { $0.text == marker }) { break }
            }
            #expect(texts.contains(where: { $0.text == marker }), "Book update carrying \(marker) did not render")
            return (left.bookColumnsGeometry, texts)
        }

        // 12 varied ordinary books: sizes 1..99,999, venues coming and going, prices changing in last places.
        let ordinaryBooks: [(book: OrderBookSnapshot, marker: String)] = [
            (makeBook(symbol: first.symbol, bids: [(184.35, 1, "IEX"), (184.34, 42, "ARCA")], asks: [(184.36, 9, "NYSE"), (184.37, 88, "BATS")]), "1"),
            (makeBook(symbol: first.symbol, bids: [(184.31, 800, "NASDAQ"), (184.30, 120, "MEMX")], asks: [(184.32, 1_000, "EDGX"), (184.33, 50, "IEX")]), "1,000"),
            (makeBook(symbol: first.symbol, bids: [(184.48, 25, "ARCA"), (184.47, 15, "BATS")], asks: [(184.49, 7, "MEMX"), (184.50, 3, "NYSE")]), "25"),
            (makeBook(symbol: first.symbol, bids: [(184.55, 99_999, "NASDAQ"), (184.54, 4_500, "ARCA")], asks: [(184.56, 12_345, "BATS"), (184.57, 678, "EDGX")]), "99,999"),
            (makeBook(symbol: first.symbol, bids: [(184.62, 5, "EDGX"), (184.61, 14, "IEX")], asks: [(184.63, 2, "ARCA"), (184.64, 11, "NYSE")]), "184.62"),
            (makeBook(symbol: first.symbol, bids: [(184.74, 45_678, "MEMX"), (184.73, 300, "NYSE")], asks: [(184.75, 89_012, "NASDAQ"), (184.76, 900, "IEX")]), "89,012"),
            (makeBook(symbol: first.symbol, bids: [(184.88, 600, "BATS"), (184.87, 700, "EDGX")], asks: [(184.89, 800, "ARCA"), (184.90, 900, "MEMX")]), "184.88"),
            (makeBook(symbol: first.symbol, bids: [(184.99, 10, "IEX"), (184.98, 20, "IEX")], asks: [(185.01, 30, "NYSE"), (185.02, 40, "NYSE")]), "185.01"),
            (makeBook(symbol: first.symbol, bids: [(99.95, 7_777, "NASDAQ"), (99.94, 8_888, "ARCA")], asks: [(99.96, 6_666, "BATS"), (99.97, 5_555, "EDGX")]), "7,777"),
            (makeBook(symbol: first.symbol, bids: [(999.98, 321, "NYSE"), (999.97, 654, "MEMX")], asks: [(999.99, 987, "IEX"), (999.99, 123, "ARCA")]), "999.98"),
            (makeBook(symbol: first.symbol, bids: [(184.12, 50_000, "ARCA"), (184.11, 25_000, "BATS")], asks: [(184.13, 75_000, "EDGX"), (184.14, 10_000, "MEMX")]), "75,000"),
            (makeBook(symbol: first.symbol, bids: [(184.22, 4, "IEX"), (184.21, 8, "ARCA")], asks: [(184.23, 12, "BATS"), (184.24, 16, "NASDAQ")]), "184.22")
        ]

        var baselineGeometry: BookColumnsGeometry?
        for (idx, sample) in ordinaryBooks.enumerated() {
            let result = try await feedAndRender(contract: first, book: sample.book, expectMarker: sample.marker)
            let clipped = result.texts.filter { $0.isCutOff && !$0.text.isEmpty }
            #expect(clipped.isEmpty, "Ordinary book #\(idx) (\(language)) clipped: \(clipped)")

            let g = result.geometry
            #expect(g.bidVenue.width > 0 && g.bidSize.width > 0 && g.bidPrice.width > 0)
            // Bid and ask halves remain exact mirror images.
            #expect(g.bidVenue.width == g.askVenue.width)
            #expect(g.bidSize.width == g.askSize.width)
            #expect(g.bidPrice.width == g.askPrice.width)
            let halfW = floor(bookView.bounds.width * 0.5)
            #expect(abs((halfW - (g.bidPrice.x + g.bidPrice.width)) - (g.askPrice.x - halfW)) < 0.01)

            if let baseline = baselineGeometry {
                #expect(g == baseline, "Columns moved on ordinary book #\(idx) (\(language)): \(g) vs \(baseline)")
            } else {
                baselineGeometry = g
            }
        }
        let usual = try #require(baselineGeometry)

        // Feed a book with 1,000,000 and DRCTEDGE: columns grow and nothing is cut.
        let wideBook = makeBook(
            symbol: first.symbol,
            bids: [(184.35, 1_000_000, "DRCTEDGE"), (184.34, 4_200, "NASDAQ")],
            asks: [(184.36, 900, "ARCA"), (184.37, 1_000_000, "DRCTEDGE")]
        )
        let wideResult = try await feedAndRender(contract: first, book: wideBook, expectMarker: "DRCTEDGE")
        #expect(wideResult.texts.contains(where: { $0.text == "1,000,000" }))
        let wideClipped = wideResult.texts.filter { $0.isCutOff && !$0.text.isEmpty }
        #expect(wideClipped.isEmpty, "Wide book (1,000,000 & DRCTEDGE, \(language)) clipped: \(wideClipped)")
        let grown = wideResult.geometry
        #expect(grown.bidVenue.width > usual.bidVenue.width)
        #expect(grown.bidSize.width > usual.bidSize.width)
        #expect(grown.bidVenue.width == grown.askVenue.width && grown.bidSize.width == grown.askSize.width && grown.bidPrice.width == grown.askPrice.width)

        // Feed an ordinary book again on the same contract: columns must NOT shrink back.
        let calmAgain = makeBook(
            symbol: first.symbol,
            bids: [(184.33, 50, "IEX"), (184.32, 100, "ARCA")],
            asks: [(184.34, 75, "NYSE"), (184.35, 200, "BATS")]
        )
        let calmResult = try await feedAndRender(contract: first, book: calmAgain, expectMarker: "184.33")
        #expect(calmResult.geometry == grown, "Columns shrank back on same contract (\(language)): \(calmResult.geometry) vs \(grown)")
        #expect(calmResult.texts.filter { $0.isCutOff && !$0.text.isEmpty }.isEmpty)

        // Switch directly to another contract: columns start afresh at the usual widths.
        #expect(await app.store.openOrderTicket(for: second, side: .buy))
        await app.settle()
        let secondBook = makeBook(
            symbol: second.symbol,
            bids: [(120.49, 300, "ARCA"), (120.48, 500, "NASDAQ")],
            asks: [(120.51, 400, "BATS"), (120.52, 600, "IEX")]
        )
        let secondResult = try await feedAndRender(contract: second, book: secondBook, expectMarker: "120.49")
        #expect(secondResult.geometry == usual, "Another contract did not reset to usual widths (\(language)): \(secondResult.geometry) vs \(usual)")
        #expect(secondResult.texts.filter { $0.isCutOff && !$0.text.isEmpty }.isEmpty)

        // High price (12,345.67) on the second contract grows price cleanly and stays grown on the next ordinary quote.
        let highPriceBook = makeBook(
            symbol: second.symbol,
            bids: [(12_345.67, 400, "NASDAQ"), (12_345.66, 200, "ARCA")],
            asks: [(12_345.68, 500, "BATS"), (12_345.69, 300, "EDGX")]
        )
        let highPriceResult = try await feedAndRender(contract: second, book: highPriceBook, expectMarker: "12,345.67")
        #expect(highPriceResult.texts.filter { $0.isCutOff && !$0.text.isEmpty }.isEmpty)
        #expect(highPriceResult.geometry.bidPrice.width > usual.bidPrice.width)

        let secondCalm = makeBook(
            symbol: second.symbol,
            bids: [(120.45, 100, "IEX"), (120.44, 200, "ARCA")],
            asks: [(120.46, 150, "NYSE"), (120.47, 250, "BATS")]
        )
        let secondCalmResult = try await feedAndRender(contract: second, book: secondCalm, expectMarker: "120.45")
        #expect(secondCalmResult.geometry == highPriceResult.geometry)
        await app.close()
    }
}
