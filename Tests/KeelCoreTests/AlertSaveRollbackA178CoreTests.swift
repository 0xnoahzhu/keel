import Foundation
import Synchronization
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

/// A178: every user change of an alert that cannot be written goes back at once to what it was,
/// leaves no Undo or success note, and tells the person once in the words of `alertwin.notSaved`.
@Suite("A178: Alert save failure rollback and notice")
@MainActor
struct AlertSaveRollbackA178CoreTests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]

    private static let diskRefusal: StorageError = .ioFailure(
        path: "data/alerts.json",
        detail: "No space left on device"
    )

    private actor AsyncWriteGate {
        private var entered = false
        private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
        private var released = false
        private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

        func waitInsideWrite() async {
            entered = true
            let waiters = enteredWaiters
            enteredWaiters.removeAll()
            for w in waiters { w.resume() }
            if released { return }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if released {
                    cont.resume()
                } else {
                    releaseWaiters.append(cont)
                }
            }
        }

        func waitUntilEntered() async {
            if entered { return }
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if entered {
                    cont.resume()
                } else {
                    enteredWaiters.append(cont)
                }
            }
        }

        func release() {
            released = true
            let waiters = releaseWaiters
            releaseWaiters.removeAll()
            for w in waiters { w.resume() }
        }
    }

    private func openStore(
        folder: URL,
        language: AppLanguageChoice = .english
    ) async throws -> (store: KeelStore, broker: SimulatedBroker, clock: TestClock) {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            rootDirectory: folder,
            initialSettings: KeelSettings(language: language)
        )
        try await store.start()
        await store.market.settled()
        // The tip of the start comes whenever its own task is ready, also between two counts of these tests.
        store.noticeDesk.hasTipped = true
        return (store, broker, clock)
    }

    private func waits(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private func advanceAndWait(_ clock: TestClock, seconds: Int, until condition: @MainActor () -> Bool) async -> Bool {
        // Yield first so unstructured Task sleepers (letLineGo / followNoticeQueue) register on TestClock before advancing.
        for _ in 0..<5 { await Task.yield() }
        clock.advance(by: .seconds(seconds))
        return await waits(condition)
    }

    private func makeTempFolder() throws -> URL {
        try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a178-core")
    }

    private func refuseWrites(on store: KeelStore) {
        let refusal = Self.diskRefusal
        store.beforeWritingAlerts = { _, _ in refusal }
    }

    private func expectedNotSavedParts(_ store: KeelStore) -> (full: String, title: String, text: String) {
        let full = store.localizer.string("alertwin.notSaved")
        let (title, text) = store.headAndText(full)
        return (full, title, text)
    }

    private func expectOneCapsuleNotSaved(_ store: KeelStore, beforeCount: Int, context: String) throws {
        let expected = expectedNotSavedParts(store)
        let added = Array(store.toldNotices.dropFirst(beforeCount))
        #expect(added.count == 1, "\(context): expected 1 notice, got \(added.map(\.spoken))")
        let notice = try #require(added.first, "\(context): missing notice")
        #expect(notice.tone == .error, "\(context): expected error tone")
        #expect(notice.title == expected.title, "\(context): title \(notice.title) != \(expected.title)")
        #expect(notice.text == expected.text, "\(context): text \(notice.text) != \(expected.text)")
        #expect(store.notice?.id == notice.id, "\(context): notice should be visible")
    }

    private func expectOneBellQuietLineNotSaved(_ store: KeelStore, beforeNotices: Int, context: String) throws {
        let expected = expectedNotSavedParts(store)
        #expect(store.toldNotices.count == beforeNotices, "\(context): bell open must not also post a toolbar capsule")
        let line = try #require(store.line(for: .alerts), "\(context): expected bell quiet line")
        #expect(line.kind == .error, "\(context): expected error kind")
        #expect(line.origin == .bell, "\(context): expected bell origin")
        #expect(store.place(of: line) == .popover, "\(context): expected popover place")
        #expect(store.engineText.note(line.text) == expected.full, "\(context): quiet line text mismatch")
    }

    // MARK: - 1. Toggle, Delete, Quiet For Today, Move Level, Peek & Notification Buttons

    @Test("Toggle, Delete, Not Again Today, and Move Level roll back on failure, tell once, leave no Undo, and survive restart", arguments: languages)
    func bellAndStoreMutationsRollBackAndRecover(language: AppLanguageChoice) async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, broker, clock) = try await openStore(folder: folder, language: language)
        let nvms = NotificationsViewModel(store: store)
        let originalRules = store.alertEngineState.rules
        let first = try #require(originalRules.first { $0.subject.contract?.symbol == "NVDA" && $0.isEnabled })
        let firstIndex = try #require(originalRules.firstIndex { $0.id == first.id })
        let originalLevel = try #require(first.chartLevelPrice)

        refuseWrites(on: store)

        // 1a. Toggle off outside bell -> rolls back, 1 capsule note, no Undo.
        let notices0 = store.toldNotices.count
        await store.performAlertRowCommand(.setOn(false), onAlert: first.id)
        #expect(store.alertEngineState.rules == originalRules)
        #expect(!store.undoSnapshot.canUndo)
        try expectOneCapsuleNotSaved(store, beforeCount: notices0, context: "toggle off (\(language))")

        // 1b. Delete while Peek is open on this alert -> stays at old index, Peek stays on this alert, 1 capsule note, no Undo.
        store.setSelection(.alert(id: first.id))
        store.toggleQuickLook()
        #expect(store.overlays.isPeekOpen)
        #expect(store.selection == .alert(id: first.id))
        let notices1 = store.toldNotices.count
        await store.performAlertRowCommand(.delete, onAlert: first.id)
        #expect(store.alertEngineState.rules == originalRules)
        #expect(store.alertEngineState.rules.firstIndex { $0.id == first.id } == firstIndex)
        #expect(store.overlays.isPeekOpen, "Peek must stay open on failed delete")
        #expect(store.selection == .alert(id: first.id), "Peek must stay on this alert")
        #expect(!store.undoSnapshot.canUndo)
        try expectOneCapsuleNotSaved(store, beforeCount: notices1, context: "delete with peek (\(language))")
        store.toggleQuickLook()

        // 1c. Not Again Today -> rolls back, 1 capsule note, no Undo.
        let notices2 = store.toldNotices.count
        await store.performAlertRowCommand(.afterSound(.notAgainToday), onAlert: first.id)
        #expect(store.alertEngineState.rules == originalRules)
        #expect(!store.undoSnapshot.canUndo)
        try expectOneCapsuleNotSaved(store, beforeCount: notices2, context: "notAgainToday (\(language))")

        // 1d. Move Level inline -> rolls back, returns false, 1 capsule note, no Undo.
        nvms.beginMovingLevel(of: first.id)
        nvms.typeLevel("199.50")
        let notices3 = store.toldNotices.count
        let committed = await nvms.commitLevel()
        #expect(!committed)
        #expect(store.alertEngineState.rules == originalRules)
        #expect(store.alertEngineState.rules[firstIndex].chartLevelPrice == originalLevel)
        #expect(!store.undoSnapshot.canUndo)
        try expectOneCapsuleNotSaved(store, beforeCount: notices3, context: "commitLevel (\(language))")

        // 1e. Inside Bell popover -> shows bell quiet line, NOT a second toolbar capsule, and goes away by itself!
        nvms.togglePopover()
        nvms.chooseTab(.alerts)
        let noticesBell = store.toldNotices.count
        await nvms.perform(.setOn(false), onAlert: first.id)
        #expect(store.alertEngineState.rules == originalRules)
        #expect(!store.undoSnapshot.canUndo)
        try expectOneBellQuietLineNotSaved(store, beforeNotices: noticesBell, context: "bell toggle (\(language))")
        #expect(await advanceAndWait(clock, seconds: 10) { store.line(for: .alerts) == nil }, "Bell error quiet line must go away by itself")
        store.closePopover()

        // 1f. Alert still sounds by its old rule!
        let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
        let notifCountBefore = store.notificationEntries.count
        await broker.setPriceOverride(originalLevel + 1.0, for: nvda)
        await store.stepSimulatedTick()
        let afterSound = try #require(store.alertEngineState.rules.first { $0.id == first.id })
        #expect(!afterSound.sounds.isEmpty, "Alert must still sound by its old rule after failed mutations")
        #expect(store.notificationEntries.count > notifCountBefore)

        // 1g. Restart on the same folder -> disk still has the original rules (failed changes never persisted).
        await store.shutdown()
        let (restarted, _, _) = try await openStore(folder: folder, language: language)
        #expect(restarted.alertEngineState.rules.map(\.id) == originalRules.map(\.id))
        let restartedFirst = try #require(restarted.alertEngineState.rules.first { $0.id == first.id })
        #expect(restartedFirst.chartLevelPrice == originalLevel)
        #expect(restartedFirst.isEnabled == true)
        #expect(restartedFirst.notAgainTodayTradeDate == nil)

        // 1h. Disk works again -> mutations succeed and persist across restart!
        try await restarted.moveAlertLevel(id: first.id, to: 198.25)
        #expect(restarted.alertEngineState.rules[firstIndex].chartLevelPrice == 198.25)
        #expect(restarted.undoSnapshot.canUndo)
        await restarted.shutdown()

        let (restarted2, _, _) = try await openStore(folder: folder, language: language)
        #expect(restarted2.alertEngineState.rules[firstIndex].chartLevelPrice == 198.25)
        await restarted2.shutdown()
    }

    // MARK: - 2. Chart Drag (moveAlertLevel) & Instant Price Alert (Option-click / Menu)

    @Test("Chart moveAlertLevel and createInstantPriceAlert roll back, return false/nil, leave no Undo or success note, and tell once", arguments: languages)
    func chartMoveAndInstantAlertFailCleanly(language: AppLanguageChoice) async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, _, _) = try await openStore(folder: folder, language: language)
        await store.selectSymbol("NVDA", page: .trade)
        let originalRules = store.alertEngineState.rules
        let first = try #require(originalRules.first { $0.subject.contract?.symbol == "NVDA" && $0.chartLevelPrice != nil })
        let originalLevel = try #require(first.chartLevelPrice)

        refuseWrites(on: store)

        // 2a. Dragging line (moveAlertLevel) fails -> returns false, no Undo, no "Moved ..." note, 1 error capsule.
        let noticesBeforeMove = store.toldNotices.count
        let moved = await store.moveAlertLevel(alertId: first.id, toPrice: originalLevel + 5.0)
        #expect(!moved, "moveAlertLevel must return false when write fails")
        #expect(store.alertEngineState.rules == originalRules)
        #expect(!store.undoSnapshot.canUndo)
        #expect(store.undoSnapshot.note(for: .alerts)?.text.contains("Moved") != true)
        try expectOneCapsuleNotSaved(store, beforeCount: noticesBeforeMove, context: "chart move (\(language))")

        // 2b. Instant price alert (Option-click / right-click menu) fails -> returns nil, no Undo, no "Alert set" note, 1 error capsule.
        let noticesBeforeCreate = store.toldNotices.count
        let created = await store.createInstantPriceAlert(symbol: "NVDA", atRawPrice: 182.50)
        #expect(created == nil, "createInstantPriceAlert must return nil when write fails")
        #expect(store.alertEngineState.rules == originalRules)
        #expect(!store.undoSnapshot.canUndo)
        #expect(!store.toldNotices.contains { $0.spoken.contains("Alert set") })
        try expectOneCapsuleNotSaved(store, beforeCount: noticesBeforeCreate, context: "instant alert (\(language))")

        // 2c. Restart on same folder -> unchanged.
        await store.shutdown()
        let (restarted, _, _) = try await openStore(folder: folder, language: language)
        #expect(restarted.alertEngineState.rules.map(\.id) == originalRules.map(\.id))
        #expect(restarted.alertEngineState.rules.first { $0.id == first.id }?.chartLevelPrice == originalLevel)

        // 2d. Disk works again -> both succeed normally!
        let movedOk = await restarted.moveAlertLevel(alertId: first.id, toPrice: originalLevel + 4.0)
        #expect(movedOk)
        #expect(restarted.undoSnapshot.undoLabel == "Move Alert")
        let createdOk = await restarted.createInstantPriceAlert(symbol: "NVDA", atRawPrice: 181.50)
        #expect(createdOk != nil)
        #expect(restarted.undoSnapshot.undoLabel == "Add Alert")
        #expect(restarted.alertEngineState.rules.count == originalRules.count + 1)
        await restarted.shutdown()

        let (restarted2, _, _) = try await openStore(folder: folder, language: language)
        #expect(restarted2.alertEngineState.rules.count == originalRules.count + 1)
        #expect(restarted2.alertEngineState.rules.first { $0.id == first.id }?.chartLevelPrice == originalLevel + 4.0)
        await restarted2.shutdown()
    }

    // MARK: - 3. New Alert Window Keeps Its Own Way (No Second Bell/Capsule Note)

    @Test("New Alert window keeps its own in-window error without posting a second bell or capsule note", arguments: languages)
    func newAlertWindowKeepsOwnWay(language: AppLanguageChoice) async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, _, _) = try await openStore(folder: folder, language: language)
        store.openAlertWindow(.symbol("NVDA"))
        let vm = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
        let beforeRules = store.alertEngineState.rules
        let beforeNotices = store.toldNotices.count

        refuseWrites(on: store)
        let saved = await vm.save()
        #expect(!saved)
        #expect(store.overlays.sheet?.id == "alertwin", "New Alert sheet must stay open")
        #expect(vm.problemText == store.localizer.string("alertwin.notSaved"))
        #expect(store.alertEngineState.rules == beforeRules)
        #expect(!store.undoSnapshot.canUndo)
        #expect(store.toldNotices.count == beforeNotices, "New Alert window must not also post a toolbar capsule")
        #expect(store.line(for: .alerts) == nil, "New Alert window must not also post an inline note")

        // Disk works again -> save succeeds and closes sheet.
        store.beforeWritingAlerts = nil
        let saved2 = await vm.save()
        #expect(saved2)
        #expect(store.overlays.sheet == nil)
        #expect(store.alertEngineState.rules.count == beforeRules.count + 1)
        #expect(store.undoSnapshot.undoLabel == "Add Alert")
        await store.shutdown()
    }

    // MARK: - 4. Undo & Redo Failure Across Every Alert Operation

    @Test("Undo and Redo keep the step on the stack when disk refuses, tell once, and succeed once disk works again")
    func undoAndRedoRefuseCleanlyAndRetryLater() async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, _, _) = try await openStore(folder: folder)
        await store.selectSymbol("NVDA", page: .trade)
        let initialIds = store.alertEngineState.rules.map(\.id)
        let first = try #require(store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" && $0.chartLevelPrice != nil })
        let initialLevel = try #require(first.chartLevelPrice)

        // 4a. Instant price alert: create succeeds, Undo refuses (rule stays + Undo stays!), then Undo succeeds, Redo refuses (stays gone + Redo stays!), then Redo succeeds.
        let instant = try #require(await store.createInstantPriceAlert(symbol: "NVDA", atRawPrice: 183.00))
        let withInstantIds = store.alertEngineState.rules.map(\.id)
        #expect(withInstantIds.count == initialIds.count + 1)
        #expect(store.undoSnapshot.undoLabel == "Add Alert")

        refuseWrites(on: store)
        let n1 = store.toldNotices.count
        #expect(await store.performUndo() == false)
        #expect(store.alertEngineState.rules.map(\.id) == withInstantIds, "Failed Undo of instant alert must keep the alert in memory")
        #expect(store.undoSnapshot.undoLabel == "Add Alert", "Undo step must stay available to retry")
        #expect(!store.undoSnapshot.canRedo)
        try expectOneCapsuleNotSaved(store, beforeCount: n1, context: "undo instant alert")

        store.beforeWritingAlerts = nil
        #expect(await store.performUndo() == true)
        #expect(store.alertEngineState.rules.map(\.id) == initialIds)
        #expect(store.undoSnapshot.redoLabel == "Add Alert")

        refuseWrites(on: store)
        let n2 = store.toldNotices.count
        #expect(await store.performRedo() == false)
        #expect(store.alertEngineState.rules.map(\.id) == initialIds, "Failed Redo of instant alert must keep it removed")
        #expect(store.undoSnapshot.redoLabel == "Add Alert", "Redo step must stay available to retry")
        try expectOneCapsuleNotSaved(store, beforeCount: n2, context: "redo instant alert")

        store.beforeWritingAlerts = nil
        #expect(await store.performRedo() == true)
        #expect(store.alertEngineState.rules.map(\.id) == withInstantIds)

        // 4b. Chart Move Alert: move succeeds, Undo refuses -> stays moved & Undo stays -> Retry Undo succeeds!
        #expect(await store.moveAlertLevel(alertId: first.id, toPrice: initialLevel + 6.0))
        #expect(store.alertEngineState.rules.first { $0.id == first.id }?.chartLevelPrice == initialLevel + 6.0)

        refuseWrites(on: store)
        let n3 = store.toldNotices.count
        #expect(await store.performUndo() == false)
        #expect(store.alertEngineState.rules.first { $0.id == first.id }?.chartLevelPrice == initialLevel + 6.0)
        #expect(store.undoSnapshot.undoLabel == "Move Alert")
        try expectOneCapsuleNotSaved(store, beforeCount: n3, context: "undo chart move")

        store.beforeWritingAlerts = nil
        #expect(await store.performUndo() == true)
        #expect(store.alertEngineState.rules.first { $0.id == first.id }?.chartLevelPrice == initialLevel)

        // 4c. Delete Alert: delete succeeds, Undo refuses -> stays deleted & Undo stays -> Retry Undo brings it back in its old place!
        let oldPlace = try #require(store.alertEngineState.rules.firstIndex { $0.id == first.id })
        try await store.deleteAlert(id: first.id)
        #expect(!store.alertEngineState.rules.contains { $0.id == first.id })

        refuseWrites(on: store)
        let n4 = store.toldNotices.count
        #expect(await store.performUndo() == false)
        #expect(!store.alertEngineState.rules.contains { $0.id == first.id })
        #expect(store.undoSnapshot.undoLabel == "Delete Alert")
        try expectOneCapsuleNotSaved(store, beforeCount: n4, context: "undo delete")

        store.beforeWritingAlerts = nil
        #expect(await store.performUndo() == true)
        #expect(store.alertEngineState.rules.firstIndex { $0.id == first.id } == oldPlace)

        // 4d. Toggle Alert Off & Not Again Today: Undo refuses -> stays unchanged & Undo stays -> Retry Undo succeeds!
        try await store.setAlertEnabled(id: first.id, false)
        refuseWrites(on: store)
        let n5 = store.toldNotices.count
        #expect(await store.performUndo() == false)
        #expect(store.alertEngineState.rules.first { $0.id == first.id }?.isEnabled == false)
        #expect(store.undoSnapshot.undoLabel == "Turn Alert Off")
        try expectOneCapsuleNotSaved(store, beforeCount: n5, context: "undo toggle")

        store.beforeWritingAlerts = nil
        #expect(await store.performUndo() == true)
        #expect(store.alertEngineState.rules.first { $0.id == first.id }?.isEnabled == true)

        // Verify persisted state after restart matches final in-memory state.
        let finalIds = store.alertEngineState.rules.map(\.id)
        let finalInstantExists = store.alertEngineState.rules.contains { $0.id == instant.id }
        #expect(finalInstantExists)
        await store.shutdown()

        let (restarted, _, _) = try await openStore(folder: folder)
        #expect(restarted.alertEngineState.rules.map(\.id) == finalIds)
        await restarted.shutdown()
    }

    // MARK: - 5. Notification Reader & macOS Notification Buttons

    @Test("Notification post-fire buttons roll back and tell once on disk failure")
    func notificationButtonsRollBackOnFailure() async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, broker, clock) = try await openStore(folder: folder)
        let nvms = NotificationsViewModel(store: store)
        // Add an Every Time alert on NVDA and make it sound so its notification gets post-fire buttons.
        let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
        let rule = try AlertRule(
            id: "a178-repeat",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(188.0)]),
            repeatRule: .everyTime,
            hours: .preMarketToAfterHours,
            createdAt: store.clock.now,
            chartLevelPrice: 188.0
        )
        try await store.addOrReplaceAlertRule(rule)
        await broker.setPriceOverride(189.0, for: nvda)
        await store.stepSimulatedTick()
        // Let the alert-sounded notice finish so the next failure notice appears immediately.
        clock.advance(by: .seconds(15))

        let noticeId = try #require(store.notificationEntries.first { $0.id.hasPrefix("alert-\(rule.id)-") }?.id)
        let beforeRule = try #require(store.alertEngineState.rules.first { $0.id == rule.id })
        #expect(beforeRule.isEnabled == true)
        #expect(beforeRule.notAgainTodayTradeDate == nil)

        refuseWrites(on: store)

        // 5a. In-app notification reader button: Not Again Today
        let n1 = store.toldNotices.count
        await nvms.perform(.afterSound(.notAgainToday), on: noticeId)
        #expect(store.alertEngineState.rules.first { $0.id == rule.id }?.notAgainTodayTradeDate == nil)
        #expect(!store.undoSnapshot.canUndo)
        try expectOneCapsuleNotSaved(store, beforeCount: n1, context: "notification reader notAgainToday")

        // 5b. macOS notification action button: Turn Off
        let n2 = store.toldNotices.count
        await nvms.press(.turnOff, inNotice: noticeId)
        #expect(store.alertEngineState.rules.first { $0.id == rule.id }?.isEnabled == true)
        #expect(!store.undoSnapshot.canUndo)
        try expectOneCapsuleNotSaved(store, beforeCount: n2, context: "macOS notice turnOff")

        // Capsule goes away by itself after 12s.
        #expect(await advanceAndWait(clock, seconds: 13) { store.notice == nil }, "Error capsule must go away by itself")

        await store.shutdown()
    }

    // MARK: - 6. Late-Answering Refusing Disk: Sound In Between & Second Quick Change In Between

    @Test("Late-answering failing write keeps sound and lastEvaluatedValue that arrived while writing, with no lost or repeated sound")
    func lateRefusalPreservesSoundAndLastEvaluatedValue() async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, broker, clock) = try await openStore(folder: folder)
        let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
        let first = try #require(store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" && $0.isEnabled })
        let oldLevel = try #require(first.chartLevelPrice)

        let gate = AsyncWriteGate()
        let callCounter = Mutex(0)
        let refusal = Self.diskRefusal
        store.beforeWritingAlerts = { _, _ in
            let n = callCounter.withLock { c -> Int in c += 1; return c }
            if n == 1 {
                await gate.waitInsideWrite()
            }
            return refusal
        }

        // Start a change (moving level) whose disk write suspends and will fail.
        let pendingMove = Task { @MainActor in
            await store.moveAlertLevel(alertId: first.id, toPrice: oldLevel + 8.0)
        }
        await gate.waitUntilEntered()

        // While the write is suspended, price crosses the OLD level -> alert sounds!
        let triggerPrice = oldLevel + 1.5
        await broker.setPriceOverride(triggerPrice, for: nvda)
        await store.stepSimulatedTick()
        let soundedDuringWrite = try #require(store.alertEngineState.rules.first { $0.id == first.id })
        #expect(soundedDuringWrite.sounds.count == 1, "Alert must sound while the failing write is in flight")
        #expect(soundedDuringWrite.lastEvaluatedValue == triggerPrice)

        // Advance past the sounding notice (and any startup preview hint) so the upcoming refusal notice is visible immediately.
        _ = await advanceAndWait(clock, seconds: 15) { store.notice == nil }
        let noticesAfterSound = store.toldNotices.count

        // Now the late disk refuses!
        await gate.release()
        let moved = await pendingMove.value
        #expect(!moved)

        // After rollback: old level kept, sound NOT lost, lastEvaluatedValue kept, Only Once stays off!
        let afterFail = try #require(store.alertEngineState.rules.first { $0.id == first.id })
        #expect(afterFail.chartLevelPrice == oldLevel)
        #expect(afterFail.sounds.count == 1, "Sound must not be lost when the failed write returns")
        #expect(afterFail.lastEvaluatedValue == triggerPrice, "lastEvaluatedValue must stay true")
        if first.repeatRule == .onlyOnce {
            #expect(afterFail.isEnabled == false && afterFail.offReason == .turnedItselfOff)
        }
        try expectOneCapsuleNotSaved(store, beforeCount: noticesAfterSound, context: "late refusal after sound")

        // Next tick above the level must NOT repeat the sound!
        await broker.setPriceOverride(triggerPrice + 0.5, for: nvda)
        await store.stepSimulatedTick()
        let afterNextTick = try #require(store.alertEngineState.rules.first { $0.id == first.id })
        #expect(afterNextTick.sounds.count == 1, "Sound must not repeat after late write failure")

        await store.shutdown()
    }

    @Test("Late-answering failing write never overwrites a second quick change on the same or another alert, in memory or on disk")
    func lateRefusalDoesNotOverwriteSecondQuickChange() async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, _, _) = try await openStore(folder: folder)
        let nvdaRule = try #require(store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" && $0.chartLevelPrice != nil })
        let otherRule = try #require(store.alertEngineState.rules.first { $0.id != nvdaRule.id })
        let oldLevel = try #require(nvdaRule.chartLevelPrice)

        // Sub-case A: Change 1 on nvdaRule suspends & fails; Change 2 on SAME alert (nvdaRule) succeeds while Change 1 is in flight!
        let gateA = AsyncWriteGate()
        let callsA = Mutex(0)
        let refusal = Self.diskRefusal
        store.beforeWritingAlerts = { _, _ in
            let n = callsA.withLock { c -> Int in c += 1; return c }
            if n == 1 {
                await gateA.waitInsideWrite()
                return refusal
            }
            // Subsequent writes succeed!
            return nil
        }

        let firstTask = Task { @MainActor in
            await store.moveAlertLevel(alertId: nvdaRule.id, toPrice: oldLevel + 5.0)
        }
        await gateA.waitUntilEntered()

        // Second quick change on the SAME alert succeeds while first write is still in flight.
        let secondOk = await store.moveAlertLevel(alertId: nvdaRule.id, toPrice: oldLevel + 12.0)
        #expect(secondOk)
        #expect(store.alertEngineState.rules.first { $0.id == nvdaRule.id }?.chartLevelPrice == oldLevel + 12.0)

        // Now Change 1 fails late!
        await gateA.release()
        #expect(await firstTask.value == false)

        // Change 2 must survive intact in memory!
        #expect(store.alertEngineState.rules.first { $0.id == nvdaRule.id }?.chartLevelPrice == oldLevel + 12.0)

        // Sub-case B: Change 1 on nvdaRule suspends & fails; Change 2 on OTHER alert succeeds while Change 1 is in flight!
        let gateB = AsyncWriteGate()
        let callsB = Mutex(0)
        store.beforeWritingAlerts = { _, _ in
            let n = callsB.withLock { c -> Int in c += 1; return c }
            if n == 1 {
                await gateB.waitInsideWrite()
                return refusal
            }
            return nil
        }

        let targetOtherEnabled = !otherRule.isEnabled
        let firstTaskB = Task { @MainActor in
            await store.moveAlertLevel(alertId: nvdaRule.id, toPrice: oldLevel + 25.0)
        }
        await gateB.waitUntilEntered()

        try await store.setAlertEnabled(id: otherRule.id, targetOtherEnabled)
        #expect(store.alertEngineState.rules.first { $0.id == otherRule.id }?.isEnabled == targetOtherEnabled)

        await gateB.release()
        #expect(await firstTaskB.value == false)

        // Both memory and disk after restart must hold: nvdaRule at oldLevel + 12.0, otherRule at targetOtherEnabled!
        #expect(store.alertEngineState.rules.first { $0.id == nvdaRule.id }?.chartLevelPrice == oldLevel + 12.0)
        #expect(store.alertEngineState.rules.first { $0.id == otherRule.id }?.isEnabled == targetOtherEnabled)
        await store.shutdown()

        let (restarted, _, _) = try await openStore(folder: folder)
        #expect(restarted.alertEngineState.rules.first { $0.id == nvdaRule.id }?.chartLevelPrice == oldLevel + 12.0)
        #expect(restarted.alertEngineState.rules.first { $0.id == otherRule.id }?.isEnabled == targetOtherEnabled)
        await restarted.shutdown()
    }

    @Test("Late-answering failing delete with Peek open keeps Peek on this alert, keeps sound of an Every Time alert, and never repeats it")
    func lateFailingDeleteAndEveryTimeSound() async throws {
        let folder = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let (store, broker, clock) = try await openStore(folder: folder)
        let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
        let everyTime = try AlertRule(
            id: "a178-late-every",
            subject: .symbol(nvda),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(189.0)]),
            repeatRule: .everyTime,
            hours: .preMarketToAfterHours,
            createdAt: store.clock.now,
            chartLevelPrice: 189.0
        )
        try await store.addOrReplaceAlertRule(everyTime)
        let oldIndex = try #require(store.alertEngineState.rules.firstIndex { $0.id == everyTime.id })

        store.setSelection(.alert(id: everyTime.id))
        store.toggleQuickLook()
        #expect(store.overlays.isPeekOpen && store.selection == .alert(id: everyTime.id))

        let gate = AsyncWriteGate()
        let calls = Mutex(0)
        let refusal = Self.diskRefusal
        store.beforeWritingAlerts = { _, _ in
            let n = calls.withLock { c -> Int in c += 1; return c }
            if n == 1 { await gate.waitInsideWrite() }
            return refusal
        }

        let pendingDelete = Task { @MainActor in
            await store.performAlertRowCommand(.delete, onAlert: everyTime.id)
        }
        await gate.waitUntilEntered()

        // While delete is in flight, price crosses 189 (below the canonical 190 alert) -> everyTime sounds!
        await broker.setPriceOverride(189.25, for: nvda)
        await store.stepSimulatedTick()
        #expect(store.alertEngineState.rules.first { $0.id == everyTime.id }?.sounds.count == 1)

        clock.advance(by: .seconds(15))
        let noticesAfterSound = store.toldNotices.count

        await gate.release()
        await pendingDelete.value

        #expect(store.alertEngineState.rules.firstIndex { $0.id == everyTime.id } == oldIndex)
        #expect(store.overlays.isPeekOpen && store.selection == .alert(id: everyTime.id))
        let after = try #require(store.alertEngineState.rules.first { $0.id == everyTime.id })
        #expect(after.sounds.count == 1)
        #expect(after.lastEvaluatedValue == 189.25)
        #expect(after.isArmed == false)
        try expectOneCapsuleNotSaved(store, beforeCount: noticesAfterSound, context: "late failing delete")

        // Next tick above 189 must not repeat the sound!
        await broker.setPriceOverride(189.50, for: nvda)
        await store.stepSimulatedTick()
        #expect(store.alertEngineState.rules.first { $0.id == everyTime.id }?.sounds.count == 1)

        // Now test late-answering SUCCEEDING write while another alert sounds -> sound is preserved and persisted!
        let gateOk = AsyncWriteGate()
        let callsOk = Mutex(0)
        store.beforeWritingAlerts = { _, _ in
            let n = callsOk.withLock { c -> Int in c += 1; return c }
            if n == 1 { await gateOk.waitInsideWrite() }
            return nil
        }
        let other = try #require(store.alertEngineState.rules.first { $0.subject.contract?.symbol == "NVDA" && $0.id != everyTime.id && $0.isEnabled })
        let otherLevel = try #require(other.chartLevelPrice)
        let pendingToggle = Task { @MainActor in
            try? await store.setAlertEnabled(id: everyTime.id, false)
        }
        await gateOk.waitUntilEntered()

        await broker.setPriceOverride(otherLevel + 1.0, for: nvda)
        await store.stepSimulatedTick()
        #expect(store.alertEngineState.rules.first { $0.id == other.id }?.sounds.count == 1)

        await gateOk.release()
        await pendingToggle.value
        #expect(store.alertEngineState.rules.first { $0.id == everyTime.id }?.isEnabled == false)
        #expect(store.alertEngineState.rules.first { $0.id == other.id }?.sounds.count == 1)
        await store.shutdown()

        let (restarted, _, _) = try await openStore(folder: folder)
        #expect(restarted.alertEngineState.rules.first { $0.id == everyTime.id }?.isEnabled == false)
        #expect(restarted.alertEngineState.rules.first { $0.id == other.id }?.sounds.count == 1)
        await restarted.shutdown()
    }
}
