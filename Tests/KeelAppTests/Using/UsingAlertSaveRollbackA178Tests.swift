import AppKit
import Foundation
import Synchronization
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// A178 through the real window: dragging on the chart, Option-click, switch in the Bell list,
/// Move Level, Delete in Bell and Peek preview, Undo/Redo, restart on the same folder, both languages,
/// and light/dark pictures of the note on the chart and in the list.
@Suite("Using the app: A178 alert save failure rollback")
@MainActor
struct UsingAlertSaveRollbackA178Tests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private static let diskRefusal: StorageError = .ioFailure(
        path: "data/alerts.json",
        detail: "Read-only file system"
    )

    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private func openBell(_ user: AppUser, language: AppLanguageChoice = .english) async throws {
        let prefix = language == .english ? "Notifications, " : "\u{901A}\u{77E5}\u{FF0C}" // Notifications,
        try await user.click(.named(prefix))
        #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
    }

    private func switchBellTab(_ user: AppUser, to tab: NotificationPopoverTab) async throws {
        let tabs = user.controller.bellPopoverController.bodyView.tabs
        try await user.click(.view(tabs).part(tab == .notifications ? 0.25 : 0.75, 0.5))
        await user.settle()
        #expect(user.controller.alertsCoordinator.notifications.tab == tab)
    }

    private func spot(for pointInCanvas: CGPoint, in canvas: ChartCanvasView, user: AppUser) -> Spot {
        guard let content = user.window.contentView else { return .at(pointInCanvas.x, pointInCanvas.y) }
        let pt = canvas.convert(pointInCanvas, to: content)
        return .at(pt.x, pt.y)
    }

    // MARK: - 1. Chart Line Dragging & Option-Click (Real Window, Both Languages)

    @Test("A178-1: Dragging an alert line writes nothing while dragging, once on release; on failure line jumps back, 1 note, no Undo; Option-click fails cleanly too", arguments: languages)
    func chartDragAndOptionClickThroughRealWindow(language: AppLanguageChoice) async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a178-chart")
        defer { try? FileManager.default.removeItem(at: folder) }

        var initialLevel: Double = 0
        var initialRuleId: String = ""
        var initialCount: Int = 0

        try await AppUser.opensKeel(settings: KeelSettings(language: language), folder: folder) { user in
            user.marketMoves = false
            await user.store.selectSymbol("NVDA", page: .trade)
            await user.settle()
            let chart = user.controller.tradePageViewController.chartCanvasView
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            await user.settle()

            let nvdaAlert = try #require(user.store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" && $0.chartLevelPrice != nil })
            initialRuleId = nvdaAlert.id
            initialLevel = try #require(nvdaAlert.chartLevelPrice)
            initialCount = user.store.alertEngineState.rules.count

            let writeCount = Mutex(0)
            let refusal = Self.diskRefusal
            user.store.beforeWritingAlerts = { _, _ in
                writeCount.withLock { $0 += 1 }
                return refusal
            }

            // 1a. Drag alert line on the real ChartCanvasView: 0 writes during drag, 1 write on release!
            let lineId = "a:\(nvdaAlert.id)"
            let tagBefore = try #require(chart.placedTags.first { $0.lineId == lineId })
            let startSpot = spot(for: CGPoint(x: tagBefore.frame.midX, y: tagBefore.frame.midY), in: chart, user: user)
            let noticesBeforeDrag = user.store.toldNotices.count

            try await user.holdMouse(on: startSpot)
            await user.dragPointer(by: CGVector(dx: 0, dy: 28), steps: 6)
            #expect(writeCount.withLock { $0 } == 0, "Nothing may be written while dragging an alert line")
            await user.letGo()
            #expect(await user.waits { writeCount.withLock { $0 } == 1 }, "Exactly one write on letting go")

            let expected = user.store.headAndText(user.store.localizer.string("alertwin.notSaved"))
            #expect(await user.waits { user.store.toldNotices.count == noticesBeforeDrag + 1 })
            let dragNotice = try #require(user.store.toldNotices.last)
            #expect(dragNotice.tone == .error)
            #expect(dragNotice.title == expected.title)
            #expect(dragNotice.text == expected.text)
            #expect(user.capsule?.notice?.id == dragNotice.id, "Error capsule must be visible on the chart")
            #expect(!user.store.undoSnapshot.canUndo, "Failed drag must leave no Undo")
            #expect(user.store.alertEngineState.rules.first { $0.id == nvdaAlert.id }?.chartLevelPrice == initialLevel)
            let lineAfterFail = try #require(chart.model.lines.first { $0.id == lineId })
            #expect(abs(lineAfterFail.price - initialLevel) < 1e-4, "Chart line must jump back to its old level")

            // 1b. Option-click and right-click "Alert at ..." on the real ChartCanvasView fail cleanly: no alert added, no Undo, 1 error capsule, no "Alert set".
            let noticesBeforeOpt = user.store.toldNotices.count
            let optSpot = Spot.kind(ChartCanvasView.self).part(0.5, 0.35)
            try await user.click(optSpot, .option)
            #expect(await user.waits { user.store.toldNotices.count == noticesBeforeOpt + 1 })
            let optNotice = try #require(user.store.toldNotices.last)
            #expect(optNotice.tone == .error && optNotice.title == expected.title)
            #expect(user.store.alertEngineState.rules.count == initialCount)
            #expect(!user.store.undoSnapshot.canUndo)
            #expect(!user.store.toldNotices.contains { $0.spoken.contains("Alert set") })

            let noticesBeforeMenu = user.store.toldNotices.count
            try await user.rightClick(optSpot)
            let alertAtTitle = try #require(user.store.overlays.contextMenu?.items.first { $0.id.hasPrefix("ch-alertAt:") }?.title)
            try await user.click(.row(alertAtTitle))
            #expect(await user.waits { user.store.toldNotices.count == noticesBeforeMenu + 1 })
            #expect(user.store.toldNotices.last?.tone == .error && user.store.toldNotices.last?.title == expected.title)
            #expect(user.store.alertEngineState.rules.count == initialCount)
            #expect(!user.store.undoSnapshot.canUndo)

            // 1c. Disk works again -> Option-click succeeds, then Command-Z fails when disk refuses, then succeeds when disk works again!
            user.store.beforeWritingAlerts = nil
            try await user.click(optSpot, .option)
            #expect(await user.waits { user.store.alertEngineState.rules.count == initialCount + 1 })
            #expect(user.store.undoSnapshot.undoLabel == "Add Alert")

            user.store.beforeWritingAlerts = { _, _ in refusal }
            let noticesBeforeUndo = user.store.toldNotices.count
            await user.press("z", .command)
            #expect(await user.waits { user.store.toldNotices.count == noticesBeforeUndo + 1 })
            #expect(user.store.alertEngineState.rules.count == initialCount + 1, "Failed Cmd-Z must keep alert")
            #expect(user.store.undoSnapshot.undoLabel == "Add Alert", "Failed Cmd-Z must stay undoable")

            user.store.beforeWritingAlerts = nil
            await user.press("z", .command)
            #expect(await user.waits { user.store.alertEngineState.rules.count == initialCount })
        }

        // Restart on the same folder: original alert still at initialLevel, no stray instant alert!
        try await AppUser.opensKeel(settings: KeelSettings(language: language), folder: folder) { user in
            #expect(user.store.alertEngineState.rules.count == initialCount)
            #expect(user.store.alertEngineState.rules.first { $0.id == initialRuleId }?.chartLevelPrice == initialLevel)
        }
    }

    // MARK: - 2. Bell List (Switch, Move Level, Delete) & Peek Preview (Pause/Delete) Through Real Window

    @Test("A178-2: Switch, Delete, and Move Level in Bell list and Pause/Delete in Peek preview roll back and tell once", arguments: languages)
    func bellAndPeekActionsThroughRealWindow(language: AppLanguageChoice) async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a178-bell")
        defer { try? FileManager.default.removeItem(at: folder) }

        var originalIds: [String] = []
        var firstId = ""
        var firstLevel: Double = 0

        try await AppUser.opensKeel(settings: KeelSettings(language: language), folder: folder) { user in
            user.marketMoves = false
            let expectedFull = user.store.localizer.string("alertwin.notSaved")
            let expectedParts = user.store.headAndText(expectedFull)
            originalIds = user.store.alertEngineState.rules.map(\.id)
            let firstRule = try #require(user.store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" && $0.isEnabled })
            firstId = firstRule.id
            firstLevel = try #require(firstRule.chartLevelPrice)

            let refusal = Self.diskRefusal
            user.store.beforeWritingAlerts = { _, _ in refusal }

            // 2a. Bell popover -> Alerts tab -> click Switch -> flips back, quiet error line inside Bell, no Undo, no second capsule!
            try await openBell(user, language: language)
            try await switchBellTab(user, to: .alerts)
            let tab = user.controller.bellPopoverController.bodyView.alertsTab
            let row = try #require(tab.alertRows.first { $0.row?.id == firstId })
            let noticesBeforeBell = user.store.toldNotices.count

            try await user.click(.view(row.onSwitch))
            #expect(await user.waits { tab.note.note == expectedFull })
            #expect(row.onSwitch.isOn == true, "Switch must flip back to ON")
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.isEnabled == true)
            #expect(!user.store.undoSnapshot.canUndo)
            #expect(user.store.toldNotices.count == noticesBeforeBell, "Bell list note must not duplicate as toolbar capsule")

            // 2b. Click Delete button in Bell list -> alert stays in old place, count unchanged, quiet error line stays!
            try await user.click(.view(row.deleteButton))
            await user.settle()
            #expect(user.store.alertEngineState.rules.map(\.id) == originalIds)
            #expect(tab.alertRows.count == originalIds.count)
            #expect(tab.note.note == expectedFull)
            #expect(!user.store.undoSnapshot.canUndo)

            // 2c. Space opens Alert Preview (Peek); clicking Pause and Delete in Peek keeps Peek on this alert and shows 1 error capsule!
            try await user.click(.view(row))
            await user.press(.space)
            #expect(await user.nowMisses(.kind(BellPopoverBodyView.self)))
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            #expect(user.store.selection == .alert(id: firstId))

            let pauseTitle = user.store.localizer.string("peek.alert.pause")
            let deleteTitle = user.store.localizer.string("peek.alert.delete")

            let noticesBeforePeekPause = user.store.toldNotices.count
            try await user.click(.named(pauseTitle, in: PeekCommandBarView.self))
            #expect(await user.waits { user.store.toldNotices.count == noticesBeforePeekPause + 1 })
            #expect(user.store.toldNotices.last?.title == expectedParts.title)
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.isEnabled == true)
            #expect(!user.store.undoSnapshot.canUndo)

            let noticesBeforePeekDelete = user.store.toldNotices.count
            try await user.click(.named(deleteTitle, in: PeekCommandBarView.self))
            #expect(await user.waits { user.store.toldNotices.count == noticesBeforePeekDelete + 1 })
            #expect(user.store.toldNotices.last?.title == expectedParts.title)
            #expect(user.store.alertEngineState.rules.map(\.id) == originalIds)
            #expect(user.store.overlays.isPeekOpen, "Peek must stay open when Delete fails")
            #expect(user.store.selection == .alert(id: firstId), "Peek must stay on this alert when Delete fails")
            #expect(!user.store.undoSnapshot.canUndo)

            // 2d. Alert still sounds on price crossing, and Move Level... clicked through the real Bell button fails cleanly!
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            await user.broker.setPriceOverride(firstLevel + 1.0, for: nvda)
            await user.store.stepSimulatedTick()
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.sounds.isEmpty == false)

            // Close Peek, open Bell > Alerts, click the real Move Level... button on the sounded alert, type 205.00, press Return.
            await user.press(.escape)
            try await openBell(user, language: language)
            try await switchBellTab(user, to: .alerts)
            let soundedRow = try #require(user.controller.bellPopoverController.bodyView.alertsTab.alertRows.first { $0.row?.id == firstId })
            let moveTitle = user.store.localizer.string("alerts.after.move")
            let moveButton = try #require(soundedRow.afterSoundButtons.first { $0.title == moveTitle })
            try await user.click(.view(moveButton))
            #expect(await user.waits { !soundedRow.levelField.isHidden })
            await user.press("a", .command)
            await user.type("205.00")
            await user.press(.return)
            #expect(await user.waits { soundedRow.levelField.isHidden })
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.chartLevelPrice == firstLevel)
            #expect(user.controller.bellPopoverController.bodyView.alertsTab.note.note == expectedFull)
            #expect(!user.store.undoSnapshot.canUndo)
        }

        // Restart on the same folder: all alerts intact in original order!
        try await AppUser.opensKeel(settings: KeelSettings(language: language), folder: folder) { user in
            #expect(user.store.alertEngineState.rules.map(\.id) == originalIds)
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.isEnabled == true)
            #expect(user.store.alertEngineState.rules.first { $0.id == firstId }?.chartLevelPrice == firstLevel)
        }
    }

    // MARK: - 3. Light & Dark Pictures of the Note on the Chart and in the List

    @Test("A178-3: Capture light and dark pictures of the alert-not-saved note on the chart and in the list")
    func captureA178NotePictures() async throws {
        try FileManager.default.createDirectory(at: picturesDir, withIntermediateDirectories: true)

        @MainActor
        func saveLightAndDark(_ name: String, user: AppUser) async throws {
            for theme in [AppearanceThemeChoice.light, .dark] {
                try await user.store.setTheme(theme)
                await user.settle()
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(
                    view: user.controller.workspaceRootView,
                    size: CGSize(width: 1440, height: 900),
                    appearance: appearance
                )
                try data.write(to: picturesDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
        }

        let refusal = Self.diskRefusal

        for (language, suffix) in [(AppLanguageChoice.english, ""), (.simplifiedChinese, "-zh")] {
            // 1. On the chart (Trade page, error capsule out of the bell after Option-click fails)
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                await user.store.selectSymbol("NVDA", page: .trade)
                await user.settle()
                user.store.beforeWritingAlerts = { _, _ in refusal }
                try await user.click(.kind(ChartCanvasView.self).part(0.5, 0.35), .option)
                #expect(await user.waits { user.capsule?.notice?.tone == .error })
                await user.settle()
                try await saveLightAndDark("a178-note-chart\(suffix)", user: user)
            }

            // 2. In the list (Bell popover -> Alerts tab, quiet error line at top of list after Switch fails)
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                user.store.beforeWritingAlerts = { _, _ in refusal }
                try await openBell(user, language: language)
                try await switchBellTab(user, to: .alerts)
                let row = try #require(user.controller.bellPopoverController.bodyView.alertsTab.alertRows.first)
                try await user.click(.view(row.onSwitch))
                #expect(await user.waits { user.controller.bellPopoverController.bodyView.alertsTab.note.note != nil })
                await user.settle()
                try await saveLightAndDark("a178-note-list\(suffix)", user: user)
            }
        }
    }
}
