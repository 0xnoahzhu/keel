import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

@Suite("KeelApp A16 — Real Effects Decisions, Sample-Day Clock, Persistent vs Sample Folder, and Graceful Quit")
@MainActor
struct LiveEffectsAndLifecycleTests {

    private struct MarkerRecord: Sendable, Hashable, Codable {
        let tag: String
        let count: Int
    }

    @Test("Every KeelSoundCue maps to a distinct built-in macOS sound plan, lock/unlock are mirrored two soft clicks, and playing sounds never overlap")
    func soundCueSpecsDistinctnessMirroredLockClicksAndPlaybackAntiOverlapGate() {
        let allCues = KeelSoundCue.allCases
        #expect(allCues.count == 10)

        let specs = allCues.map(SoundCueSpec.spec(for:))
        for spec in specs {
            #expect(!spec.soundNames.isEmpty)
            #expect(spec.soundNames.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        }

        // Every cue has a distinct plan; fill, priceAlert, optionRisk, marginWarning, and reject never sound alike.
        #expect(Set(specs.map(\.soundNames)).count == allCues.count)
        let criticalTradingCues: [KeelSoundCue] = [.fill, .priceAlert, .optionRisk, .marginWarning, .reject]
        let criticalNames = criticalTradingCues.map { SoundCueSpec.spec(for: $0).soundNames }
        #expect(Set(criticalNames).count == criticalTradingCues.count)

        // Locking and unlocking are two soft clicks, and locking mirrors unlocking (`LOCK-SPEC.md` §7).
        let lockSpec = SoundCueSpec.spec(for: .lock)
        let unlockSpec = SoundCueSpec.spec(for: .unlock)
        #expect(lockSpec.isTwoSoftClicks)
        #expect(unlockSpec.isTwoSoftClicks)
        #expect(lockSpec.soundNames.count == 2)
        #expect(unlockSpec.soundNames == Array(lockSpec.soundNames.reversed()))

        // Anti-overlap gate: a sound that is playing is not started again on top of itself.
        var gate = SoundPlaybackGate()
        let startedFill1 = gate.tryBegin(.fill)
        #expect(startedFill1)
        #expect(!gate.canStart(.fill))
        let startedFill2 = gate.tryBegin(.fill)
        #expect(!startedFill2)
        // A different cue with disjoint sound names can still start.
        let startedReject1 = gate.tryBegin(.reject)
        #expect(startedReject1)
        let startedReject2 = gate.tryBegin(.reject)
        #expect(!startedReject2)

        // While `.lock` (`["Pop", "Tink"]`) is mid-sequence, neither `.lock` nor `.unlock` starts on top of it.
        let startedLock1 = gate.tryBegin(.lock)
        #expect(startedLock1)
        let startedLock2 = gate.tryBegin(.lock)
        #expect(!startedLock2)
        let startedUnlockDuringLock = gate.tryBegin(.unlock)
        #expect(!startedUnlockDuringLock)

        // Once finished, the cues can play again unless macOS reports the named sound is still playing.
        gate.finish(.fill)
        let fillName = SoundCueSpec.spec(for: .fill).soundNames[0]
        let startedFillWhileSystemPlaying = gate.tryBegin(.fill, currentlyPlayingSystemSounds: [fillName])
        #expect(!startedFillWhileSystemPlaying)
        let startedFillAfterSystemIdle = gate.tryBegin(.fill, currentlyPlayingSystemSounds: [])
        #expect(startedFillAfterSystemIdle)

        gate.finish(.lock)
        let startedUnlockAfterLock = gate.tryBegin(.unlock)
        #expect(startedUnlockAfterLock)
        gate.finish(.unlock)
        gate.finish(.reject)
        gate.finish(.fill)
        #expect(gate.activeCues.isEmpty)
        #expect(gate.activeSoundNames.isEmpty)
    }

    @Test("Notification payloads cover every NotificationKind, remove delivered banners when read, update Dock badge, and route clicks to destinations")
    func notificationPayloadsForEveryKindBadgeRemovalOnReadAndClickRouting() async throws {
        OffscreenRenderer.prepareHeadlessApplication()

        // 1. Pure payload construction for every NotificationKind.
        for kind in NotificationKind.allCases {
            let isAlert = (kind == .priceAlert)
            let reqId = isAlert ? "rule-nvda:20261204" : "notif-\(kind.rawValue)-1"
            let inAppId = isAlert ? "alert-rule-nvda-20261204" : reqId
            let actions: [AlertPostFireAction] = isAlert ? [.notAgainToday, .moveLevel] : []
            let req = SystemNotificationRequest(
                id: reqId,
                inAppNotificationId: inAppId,
                title: "Title for \(kind.rawValue)",
                body: "Body for \(kind.rawValue)",
                kind: kind,
                isTimeSensitive: kind == .reject || kind == .connection || isAlert,
                actions: actions,
                timestamp: TestClock.canonicalNow
            )
            let payload = MacOSNotificationPayload.make(from: req)
            #expect(payload.identifier == reqId)
            #expect(payload.inAppNotificationId == inAppId)
            #expect(payload.title == req.title)
            #expect(payload.body == req.body)
            #expect(payload.kind == kind)
            #expect(payload.threadIdentifier == "keel.thread.\(kind.rawValue)")
            #expect(payload.isTimeSensitive == req.isTimeSensitive)
            #expect(payload.playsBannerSound == false)
            #expect(payload.actionIdentifiers == actions.map(\.rawValue))
            #expect(
                SystemNotificationIds.inAppIdentifier(
                    fromNotificationIdentifier: payload.identifier,
                    userInfo: payload.userInfo
                ) == inAppId
            )
            // Fallback resolution without userInfo also maps alert replacement keys back to `alert-<ruleId>-<yyyymmdd>`.
            #expect(
                SystemNotificationIds.inAppIdentifier(
                    fromNotificationIdentifier: payload.identifier,
                    userInfo: [:]
                ) == inAppId
            )
        }

        #expect(LiveEffectDecisions.dockBadgeLabel(forUnreadCount: 0) == nil)
        #expect(LiveEffectDecisions.dockBadgeLabel(forUnreadCount: -2) == nil)
        #expect(LiveEffectDecisions.dockBadgeLabel(forUnreadCount: 4) == "4")

        // 2. Store integration with `SilentUserNotifier`: badge reflects unread count, reading removes delivered banner, and click opens destination.
        let clock = TestClock()
        let notifier = SilentUserNotifier()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            effects: .silent(notifier: notifier)
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let winCtrl = MainWindowController(store: store, createLiveWindow: false)

        let initialUnread = store.notificationBadge.unreadCount
        #expect(initialUnread > 0)
        #expect(notifier.currentBadgeCount == initialUnread)

        // Put app in background and trigger a connection outage notification -> delivered to notifier.
        store.isAppInForeground = false
        await store.setSimulatedConnection(up: false)
        let postedOutage = try #require(notifier.postedRequests.last)
        #expect(postedOutage.kind == .connection)
        #expect(notifier.activeDeliveredById[postedOutage.id] != nil)
        #expect(notifier.currentBadgeCount == store.notificationBadge.unreadCount)

        // Marking that notification read in Keel removes it from delivered macOS notifications and decrements badge.
        let badgeBeforeRead = notifier.currentBadgeCount
        await store.setNotificationRead(id: postedOutage.inAppNotificationId, true)
        #expect(notifier.activeDeliveredById[postedOutage.id] == nil)
        #expect(notifier.removedNotificationIds.contains(postedOutage.id))
        #expect(notifier.currentBadgeCount == badgeBeforeRead - 1)

        // Restore connection and place a background market fill -> delivered to notifier, then click opens `Portfolio › Filled` and marks it read.
        await store.setSimulatedConnection(up: true)
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        _ = try await store.placeOrder(
            BrokerOrderRequest(
                contract: aapl,
                side: .buy,
                orderType: "MKT",
                quantity: 10,
                tif: .day,
                tradingHours: .regular
            )
        )
        await store.stepSimulatedTick()
        let fillReq = try #require(notifier.postedRequests.last { $0.kind == .fill })
        #expect(notifier.activeDeliveredById[fillReq.id] != nil)

        await store.navigate(to: .charts)
        #expect(store.navigation.page == .charts)

        // While locked, clicking a notification never changes the underlying page or selection (`LOCK-SPEC.md` §3).
        _ = await store.lockWorkspace()
        await winCtrl.alertsCoordinator.openSystemNotification(fillReq.inAppNotificationId)
        #expect(store.navigation.page == .charts)
        #expect(notifier.activeDeliveredById[fillReq.id] != nil)

        // Once unlocked, clicking the notification opens Portfolio -> Filled tab and removes the read notification.
        _ = await store.enterLockPINText("123456")
        #expect(!store.isLocked)
        await winCtrl.alertsCoordinator.openSystemNotification(fillReq.inAppNotificationId)
        #expect(store.navigation.page == .portfolio)
        #expect(store.portfolioState.activeTab == .filled)
        #expect(notifier.activeDeliveredById[fillReq.id] == nil)

        // `Mark All Read` clears the unread badge to 0 and removes remaining delivered notifications.
        await store.markAllNotificationsRead()
        #expect(notifier.currentBadgeCount == 0)

        await winCtrl.shutdown()
        await store.shutdown()
    }

    @Test("macOS notification permission is never asked at launch, asks on first post or enabling Send to macOS, and Settings reports denied permission")
    func notificationPermissionNeverAskedAtLaunchAndSettingsExplainsDeniedState() async throws {
        // Pure policy verification.
        for state in NotificationPermissionState.allCases {
            #expect(!NotificationPermissionPolicy.shouldPromptMacOS(trigger: .appLaunch, currentState: state))
            #expect(!NotificationPermissionPolicy.shouldPromptMacOS(trigger: .userToggledSendToMacOS(isOn: false), currentState: state))
        }
        #expect(NotificationPermissionPolicy.shouldPromptMacOS(trigger: .firstNotificationPost, currentState: .notDetermined))
        #expect(!NotificationPermissionPolicy.shouldPromptMacOS(trigger: .firstNotificationPost, currentState: .authorized))
        #expect(!NotificationPermissionPolicy.shouldPromptMacOS(trigger: .firstNotificationPost, currentState: .denied))
        #expect(NotificationPermissionPolicy.shouldPromptMacOS(trigger: .userToggledSendToMacOS(isOn: true), currentState: .notDetermined))
        #expect(!NotificationPermissionPolicy.shouldPromptMacOS(trigger: .userToggledSendToMacOS(isOn: true), currentState: .denied))

        // 1. Launch with `enableMacOSNotifications == true` and `.notDetermined` permission: 0 prompts at launch!
        let clock = TestClock()
        let notifier = SilentUserNotifier(initialPermission: .notDetermined, promptOutcome: .denied)
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            effects: .silent(notifier: notifier)
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        #expect(store.settings.enableMacOSNotifications)
        #expect(notifier.permissionRequestCount == 0)
        #expect(store.notificationPermissionState == .notDetermined)

        let settingsVM = SettingsViewModel(store: store)
        settingsVM.choosePane(.notifications)
        let initialSendRow = try #require(findSettingsRow(id: "macOS.send", in: settingsVM))
        #expect(initialSendRow.help == nil)

        // 2. First background notification triggers exactly one permission request; when denied, Keel goes on alone and Settings says so.
        let inAppCountBefore = store.notificationEntries.count
        store.isAppInForeground = false
        await store.setSimulatedConnection(up: false)

        #expect(notifier.permissionRequestCount == 1)
        #expect(notifier.postedRequests.isEmpty)
        #expect(store.notificationEntries.count == inAppCountBefore + 1)
        #expect(store.notificationPermissionState == .denied)

        let deniedSendRow = try #require(findSettingsRow(id: "macOS.send", in: settingsVM))
        #expect(deniedSendRow.help == "Turned off for Keel in macOS System Settings \u{203A} Notifications.")

        await store.shutdown()

        // 3. Turning `Send to macOS` ON when permission is `.notDetermined` asks macOS immediately.
        let notifier2 = SilentUserNotifier(initialPermission: .notDetermined, promptOutcome: .authorized)
        var initialOff = KeelSettings()
        initialOff.enableMacOSNotifications = false
        let (store2, tempDir2) = try await KeelStore.makeInMemoryTestStore(
            clock: TestClock(),
            initialSettings: initialOff,
            effects: .silent(notifier: notifier2)
        )
        defer { try? FileManager.default.removeItem(at: tempDir2) }
        try await store2.start()
        #expect(notifier2.permissionRequestCount == 0)

        try await store2.changeSetting(.macOSNotifications(true))
        #expect(notifier2.permissionRequestCount == 1)
        #expect(store2.notificationPermissionState == .authorized)

        await store2.shutdown()
    }

    @Test("Without a Touch ID sensor or biometric check, the button is not offered, PIN is asked for, and Keel never unlocks without a check")
    func noBiometricSensorOrFailedCheckHidesButtonAndNeverUnlocks() async throws {
        OffscreenRenderer.prepareHeadlessApplication()

        // Keychain service name matches the app bundle identifier (`com.keel.trading`).
        #expect(LiveEffectDecisions.resolvedKeychainService(bundleIdentifier: nil) == "com.keel.trading")
        #expect(LiveEffectDecisions.resolvedKeychainService(bundleIdentifier: "  ") == "com.keel.trading")
        #expect(LiveEffectDecisions.resolvedKeychainService(bundleIdentifier: "com.keel.trading") == "com.keel.trading")

        // 1. No Touch ID sensor (`isAvailable: false`): button is not offered even with `touchIDOrPIN`, and unlock never succeeds without PIN.
        let noSensor = MockBiometricAuth(isAvailable: false, defaultResult: .authenticated)
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            effects: .silent(biometricAuth: noSensor)
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let cover = LockScreenCoverView(store: store)
        cover.frame = CGRect(x: 0, y: 0, width: 1440, height: 900)

        #expect(store.settings.unlockMethod == .touchIDOrPIN)
        #expect(await store.lockWorkspace())
        cover.reloadFromViewModel()
        cover.layoutSubtreeIfNeeded()

        #expect(!cover.viewModel.showsTouchID)
        #expect(cover.touchIDButton.isHidden)
        #expect(cover.viewModel.message.text == "Enter 6-character PIN")

        // Tab focus ring skips `.touchID` (`nil -> .stockPicker -> .forgotPIN -> nil`).
        _ = await cover.handleKeyInput(KeyInputEvent(key: .tab))
        #expect(cover.viewModel.isFocused(.stockPicker))
        _ = await cover.handleKeyInput(KeyInputEvent(key: .tab))
        #expect(cover.viewModel.isFocused(.forgotPIN))
        _ = await cover.handleKeyInput(KeyInputEvent(key: .tab))
        #expect(!cover.viewModel.isFocused(.stockPicker) && !cover.viewModel.isFocused(.touchID) && !cover.viewModel.isFocused(.forgotPIN))

        // Direct programmatic Touch ID calls never authenticate or unlock.
        await cover.viewModel.unlockWithTouchID()
        #expect(store.isLocked)
        #expect(await !store.unlockWithTouchID())
        #expect(store.isLocked)
        #expect(noSensor.authenticateCallCount == 0)

        // Entering the 6-character PIN unlocks normally.
        _ = await store.enterLockPINText("123456")
        #expect(!store.isLocked)

        await cover.stop()
        await store.shutdown()

        // 2. Sensor available, but biometric check is cancelled or fails: never unlocks without `.authenticated`.
        let sensor = MockBiometricAuth(
            isAvailable: true,
            queuedResults: [.cancelled, .failed(reason: "not recognized"), .unavailable]
        )
        let (store2, tempDir2) = try await KeelStore.makeInMemoryTestStore(
            clock: TestClock(),
            lockOnLaunch: true,
            effects: .silent(biometricAuth: sensor)
        )
        defer { try? FileManager.default.removeItem(at: tempDir2) }
        try await store2.start()
        #expect(store2.isLocked)
        #expect(store2.lockState?.showTouchIDButton == true)

        for expectedCalls in 1...3 {
            #expect(await !store2.unlockWithTouchID())
            #expect(store2.isLocked)
            #expect(sensor.authenticateCallCount == expectedCalls)
        }
        await store2.shutdown()
    }

    @Test("SampleDayClock starts at Friday Dec 4 2026 1:52 PM ET, advances at real pace, and populates today's fills and active option DTE")
    func sampleDayClockStartsAtCanonicalMomentAdvancesAndViewsUseStoreClock() async throws {
        OffscreenRenderer.prepareHeadlessApplication()

        let began = Date()
        let sampleClock = SampleDayClock(startDate: TestClock.canonicalNow)
        #expect(sampleClock.startDate == TestClock.canonicalNow)

        let t0 = sampleClock.now
        let wall0 = EasternWallTime(date: t0)
        #expect(wall0.calendarDate == TradeDate(year: 2026, month: 12, day: 4))
        #expect(wall0.hour == 13 && wall0.minute == 52)

        try await sampleClock.sleep(for: .milliseconds(25))
        let t1 = sampleClock.now
        #expect(t1 > t0)
        #expect(t1.timeIntervalSince(TestClock.canonicalNow) >= 0.02)

        let tempRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a16-sample-clock")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let delegate = AppDelegate(
            isHeadless: true,
            customRootDirectory: tempRoot,
            customClock: sampleClock,
            customEffects: .silent(),
            isolateSampleDay: true
        )
        await delegate.bootstrapWorkspace()

        let store = try #require(delegate.store)
        let winCtrl = try #require(delegate.mainWindowController)

        // Today on the sample day has canonical fills in `Portfolio › Filled`, `as of 1:50 PM`, and active Dec 18 TSLA put (not expired!).
        let todayTD = SessionSchedule.usEquities.tradeDate(at: store.clock.now)
        #expect(todayTD == TradeDate(year: 2026, month: 12, day: 4))
        let todayGroups = try await store.orderLedger.fillGroups(range: .today, currentTradeDate: todayTD)
        #expect(!todayGroups.isEmpty)
        #expect(todayGroups.first?.tradeDate == todayTD)
        #expect(store.liveAccount?.asOfLabel == "1:50 PM")

        let tslaPutPos = try #require(store.livePositions.first { $0.contract.kind == .option })
        let putExpiry = try #require(tslaPutPos.contract.option.flatMap { TradeDate(yyyymmdd: $0.expiry) })
        #expect(putExpiry.calendarDays(from: todayTD) == 14)

        // Lock chart view queries `store.clock.now` (Friday, December 4, 1:52+ PM ET), never the Mac's wall date.
        #expect(winCtrl.lockScreenCoverView.viewModel.dateText == "Friday, December 4")
        winCtrl.lockScreenCoverView.chartView.frame = CGRect(x: 0, y: 0, width: 800, height: 400)
        let chart = winCtrl.lockScreenCoverView.viewModel.chart(width: 736, height: 364)
        let storeWall = EasternWallTime(date: store.clock.now)
        #expect(storeWall.calendarDate == TradeDate(year: 2026, month: 12, day: 4))
        // As many minutes after 1:52 PM as have really passed: on a busy Mac the test arrives here much later than it began.
        let sampleTime = store.clock.now.timeIntervalSince(TestClock.canonicalNow)
        #expect(sampleTime > 0 && sampleTime <= Date().timeIntervalSince(began) + 1)
        #expect(chart.now.text == LockClockDisplay.format(date: store.clock.now).accessibilityLabel)

        _ = await delegate.performGracefulQuit()
    }

    @Test("Two starts on one folder preserve settings, lists, layouts, alerts, Lock stocks, and PIN while resetting sample-day fills/notifications and surviving mid-write crashes")
    func twoStartsOnSameFolderWithOrdersPlacedAndSimulatedCrashInBetween() async throws {
        OffscreenRenderer.prepareHeadlessApplication()

        let tempRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a16-two-starts")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let sharedSecrets = InMemorySecretStore()
        let sharedPasteboard = InMemoryPasteboardOutput()

        // --- START 1 ---
        let clock1 = TestClock()
        let effects1 = SystemEffects.silent(
            pasteboard: sharedPasteboard,
            secretStore: sharedSecrets
        )
        let app1 = AppDelegate(
            isHeadless: true,
            customRootDirectory: tempRoot,
            customClock: clock1,
            customEffects: effects1,
            isolateSampleDay: true
        )
        await app1.bootstrapWorkspace()
        let store1 = try #require(app1.store)
        let win1 = try #require(app1.mainWindowController)

        let baselineExecIds = Set(store1.liveExecutions.map(\.execId))
        let baselineNotifIds = Set(store1.notificationEntries.map(\.id))
        let baselineCompletedCount = store1.liveCompletedOrders.count

        // 1. Set PIN in shared SecretStore (`654321`).
        try await store1.changeLockPIN(current: "", new: "654321", confirmation: "654321")
        #expect(store1.lockState?.hasPIN == true)

        // 2. Modify settings (`theme = .light`, `riskPerTrade = 750`, reorder Market Strip).
        try await store1.changeSetting(.theme(.light))
        try await store1.changeSetting(.riskPerTrade(750))
        try await store1.reorderMarketStripSymbol(fromIndex: 0, toIndex: 2)

        // 3. Create a custom watchlist `"Momentum"` with `["AMD", "AVGO"]`.
        let momentumList = try await store1.watchlistStore.createList(name: "Momentum", symbols: ["AMD", "AVGO"])
        _ = await store1.selectWatchlist(id: momentumList.id)

        // 4. Modify layouts (sidebar width `304 pt`, Portfolio column layout, Trade gallery mode).
        win1.setSidebarWidth(304)
        let customPortfolioLayout = store1.portfolioState.columnLayout.resizing(.marketValue, to: 148)
        _ = try await store1.settingsStore.setPortfolioColumnLayout(customPortfolioLayout)
        store1.applyLoadedSettings(try await store1.settingsStore.current())
        store1.setDisplayMode(.gallery, for: .trade)

        // 5. Add a custom alert on AAPL via `AlertWindowViewModel`.
        let aaplContract = try #require(CanonicalMarket.contract(for: "AAPL"))
        let rulesBefore = Set(store1.alertEngineState.rules.map(\.id))
        let alertVM = try #require(AlertWindowViewModel(request: .symbol("AAPL"), store: store1))
        alertVM.setNote("Breakout watch")
        #expect(await alertVM.save())
        let savedRule = try #require(store1.alertEngineState.rules.first { !rulesBefore.contains($0.id) })

        // 6. Add a custom Lock Screen Stock (`COST`).
        let costEntry = try #require(LockSymbolList.canonicalSearchCatalog.first { $0.symbol == "COST" })
        try await store1.addLockSymbol(costEntry)

        // 7. Copy selected position via `Edit › Copy` (`store.dispatchCommand(.copy)`).
        store1.setSelection(.position(id: "NVDA"))
        #expect(await store1.dispatchCommand(.copy))
        let copiedText = try #require(await sharedPasteboard.readText())
        #expect(copiedText.contains("NVDA"))

        // 8. Place and fill an order + cancel a working order on the sample day -> writes into `<tempRoot>/sample-day/` only.
        store1.isAppInForeground = false
        _ = try await store1.placeOrder(
            BrokerOrderRequest(
                contract: aaplContract,
                side: .buy,
                orderType: "MKT",
                quantity: 25,
                tif: .day,
                tradingHours: .regular
            )
        )
        await store1.stepSimulatedTick()
        #expect(store1.liveExecutions.count > baselineExecIds.count)
        #expect(store1.notificationEntries.count > baselineNotifIds.count)

        if let workingOrder = store1.liveOpenOrders.first(where: { $0.clientId == 0 && $0.status.isWorking }) {
            try await store1.cancelOrder(id: workingOrder.id)
            await store1.flushBrokerEvents()
        }
        #expect(store1.liveCompletedOrders.count > baselineCompletedCount)

        // Confirm sample-day notifications & ledger live under `<tempRoot>/sample-day/` rather than `<tempRoot>/data/`.
        let fm = FileManager.default
        let sampleDayDir = tempRoot.appendingPathComponent("sample-day", isDirectory: true)
        #expect(fm.fileExists(atPath: sampleDayDir.appendingPathComponent("data/notifications.json").path))
        #expect(fm.fileExists(atPath: sampleDayDir.appendingPathComponent("data/ledger/DU0000000/fills.jsonl").path))
        #expect(!fm.fileExists(atPath: tempRoot.appendingPathComponent("data/notifications.json").path))
        #expect(!fm.fileExists(atPath: tempRoot.appendingPathComponent("data/ledger").path))

        let quit1 = await app1.performGracefulQuit()
        #expect(quit1.writesCompletedBeforeTimeout)
        #expect(quit1.brokerDisconnected)

        // Simulate a crash mid-write leaving truncated `.*.tmp` staging files in `config/` and `data/`.
        let orphanConfigTmp = tempRoot.appendingPathComponent("config/.settings.json.crashed.tmp")
        let orphanDataTmp = tempRoot.appendingPathComponent("data/.watchlists.json.crashed.tmp")
        try Data("{\"truncated\":".utf8).write(to: orphanConfigTmp)
        try Data("[{\"halfWritten\"".utf8).write(to: orphanDataTmp)
        #expect(fm.fileExists(atPath: orphanConfigTmp.path))
        #expect(fm.fileExists(atPath: orphanDataTmp.path))

        // --- START 2 (same folder & SecretStore) ---
        let clock2 = TestClock()
        let effects2 = SystemEffects.silent(
            pasteboard: sharedPasteboard,
            secretStore: sharedSecrets
        )
        let app2 = AppDelegate(
            isHeadless: true,
            customRootDirectory: tempRoot,
            customClock: clock2,
            customEffects: effects2,
            isolateSampleDay: true
        )
        await app2.bootstrapWorkspace()
        let store2 = try #require(app2.store)
        let win2 = try #require(app2.mainWindowController)

        // Orphaned crash `.tmp` files were cleaned up without harming committed state.
        #expect(!fm.fileExists(atPath: orphanConfigTmp.path))
        #expect(!fm.fileExists(atPath: orphanDataTmp.path))

        // Because a PIN exists in SecretStore, Keel locks on launch and unlocks with `"654321"`.
        #expect(store2.isLocked)
        _ = await store2.enterLockPINText("654321")
        #expect(!store2.isLocked)

        // Settings, lists, layouts, alerts, and lock screen symbols ALL stayed intact.
        #expect(store2.settings.theme == .light)
        #expect(store2.settings.defaultRiskPerTradeUSD == 750)
        #expect(store2.settings.marketStripSymbols == ["NDX", "RUT", "SPX", "VIX"])

        #expect(store2.watchlists.contains { $0.name == "Momentum" && $0.symbols == ["AMD", "AVGO"] })
        #expect(store2.selectedWatchlistId == momentumList.id)

        #expect(store2.watchlistUIState.sidebarWidth == 304)
        #expect(win2.sidebarWidth == 304)
        #expect(store2.portfolioState.columnLayout.width(for: .marketValue) == 148)
        #expect(store2.navigation.tradeDisplayMode == .gallery)

        #expect(store2.alertEngineState.rules.contains { $0.id == savedRule.id && $0.note == "Breakout watch" })
        await store2.refreshLockSymbols()
        #expect(store2.lockSymbols?.userSymbols.contains { $0.symbol == "COST" } == true)

        // Sample-day fills, finished orders, and notifications started clean from the canonical sample again.
        #expect(Set(store2.liveExecutions.map(\.execId)) == baselineExecIds)
        #expect(Set(store2.notificationEntries.map(\.id)) == baselineNotifIds)
        #expect(store2.liveCompletedOrders.count == baselineCompletedCount)
        let ledgerExecs2 = try await store2.orderLedger.allExecutions(
            currentTradeDate: SessionSchedule.usEquities.tradeDate(at: clock2.now)
        )
        #expect(Set(ledgerExecs2.map(\.execId)) == baselineExecIds)

        _ = await app2.performGracefulQuit()
    }

    @Test("Symbol facts MarketHub learns from the simulated broker stay in the sample-day folder and are gone at the next start")
    func simulatedSymbolFactsStayInSampleDayFolder() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let tempRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a16-hub-facts")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        func start() async throws -> (AppDelegate, KeelStore) {
            let app = AppDelegate(
                isHeadless: true,
                customRootDirectory: tempRoot,
                customClock: TestClock(),
                customEffects: .silent(),
                isolateSampleDay: true
            )
            await app.bootstrapWorkspace()
            return (app, try #require(app.store))
        }

        let (app1, store1) = try await start()
        // COST is in no list and no position of the sample day, so that no start asks for it by itself.
        store1.market.setNeeds([.facts("COST")], for: .tradeFacts)
        await store1.market.settled()
        #expect(store1.market.facts("COST").value != nil)

        let sampleDisk = try #require(store1.sampleDayDiskStore)
        #expect(try await sampleDisk.allCachedContracts().contains { $0.contract.symbol == "COST" })
        #expect(try await store1.diskStore.allCachedContracts().isEmpty)
        #expect(try await store1.diskStore.allCachedMarketRules().isEmpty)
        _ = await app1.performGracefulQuit()

        let (app2, store2) = try await start()
        await store2.market.settled()
        let factsAfterSecondStart = try await #require(store2.sampleDayDiskStore).allCachedContracts()
        #expect(!factsAfterSecondStart.contains { $0.contract.symbol == "COST" })
        #expect(store2.market.knownContract("COST") == nil)
        _ = await app2.performGracefulQuit()
    }

    @Test("Quitting waits for an in-flight DiskStore write before disconnecting the broker, and caps a hung write at 2 seconds")
    func quittingWaitsForInFlightWriteAndCapsAtTwoSecondsAndDisconnectsBroker() async throws {
        OffscreenRenderer.prepareHeadlessApplication()

        // 1. In-flight write finishing in 300 ms completes in full before quit finishes and disconnects the broker.
        let tempRoot1 = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a16-quit-wait")
        defer { try? FileManager.default.removeItem(at: tempRoot1) }

        let clock1 = TestClock()
        let app1 = AppDelegate(
            isHeadless: true,
            customRootDirectory: tempRoot1,
            customClock: clock1,
            customEffects: .silent(),
            isolateSampleDay: true
        )
        await app1.bootstrapWorkspace()
        let store1 = try #require(app1.store)
        let disk1 = store1.diskStore
        let markerURL = disk1.dataDirectory.appendingPathComponent("quit-marker.json", isDirectory: false)

        let writeSleepersBefore = clock1.pendingSleeperCount
        let writeToken = disk1.beginWriteScope()
        let delayedWriteTask = Task {
            defer { disk1.endWriteScope(writeToken) }
            try await clock1.sleep(for: .milliseconds(300))
            try await disk1.writeJSON(MarkerRecord(tag: "flushed-before-exit", count: 42), to: markerURL)
        }
        await clock1.waitForSleepers(atLeast: writeSleepersBefore + 1)
        #expect(disk1.pendingWriteCount >= 1)

        let quitSleepersBefore1 = clock1.pendingSleeperCount
        var quitOutcome1: WorkspaceTerminationOutcome?
        let quitTask1 = Task { @MainActor in
            let res = await app1.performGracefulQuit(maxWriteWait: .seconds(2))
            quitOutcome1 = res
            return res
        }
        await clock1.waitForSleepers(atLeast: quitSleepersBefore1 + 1)

        // Before the 300 ms write finishes, quit is still waiting and the marker file is not written yet.
        #expect(quitOutcome1 == nil)
        #expect(!FileManager.default.fileExists(atPath: markerURL.path))

        // Advance 300 ms: the write completes, quit wakes up immediately without waiting the full 2 seconds, and disconnects the broker.
        clock1.advance(by: .milliseconds(300))
        try await delayedWriteTask.value
        let outcome1 = await quitTask1.value
        #expect(outcome1.writesCompletedBeforeTimeout)
        #expect(outcome1.brokerDisconnected)

        let persistedMarker = try await disk1.readJSON(MarkerRecord.self, at: markerURL)
        #expect(persistedMarker == MarkerRecord(tag: "flushed-before-exit", count: 42))
        #expect(await store1.broker.connectionState() == .disconnected)

        // 2. A stuck write that exceeds 2 seconds is bounded at 2 seconds and still disconnects the broker.
        let tempRoot2 = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a16-quit-cap")
        defer { try? FileManager.default.removeItem(at: tempRoot2) }

        let clock2 = TestClock()
        let app2 = AppDelegate(
            isHeadless: true,
            customRootDirectory: tempRoot2,
            customClock: clock2,
            customEffects: .silent(),
            isolateSampleDay: true
        )
        await app2.bootstrapWorkspace()
        let store2 = try #require(app2.store)
        let stuckToken = store2.diskStore.beginWriteScope()
        defer { store2.diskStore.endWriteScope(stuckToken) }

        // Wait until `LockScreenViewModel.start()` has parked its initial 1-second timer sleeper before recording baseline sleepers.
        await clock2.waitForSleepers(atLeast: 1)
        let sleepersBeforeQuit2 = clock2.pendingSleeperCount

        var quitOutcome2: WorkspaceTerminationOutcome?
        let quitTask2 = Task { @MainActor in
            let res = await app2.performGracefulQuit(maxWriteWait: .seconds(2))
            quitOutcome2 = res
            return res
        }

        // Deterministically wait until the 2-second timeout sleeper is registered on `clock2`.
        await clock2.waitForSleepers(atLeast: sleepersBeforeQuit2 + 1)
        clock2.advance(by: .milliseconds(900))
        for _ in 0..<10 { await Task.yield() }
        #expect(quitOutcome2 == nil)

        clock2.advance(by: .milliseconds(900))
        for _ in 0..<10 { await Task.yield() }
        #expect(quitOutcome2 == nil)

        clock2.advance(by: .milliseconds(300))
        let outcome2 = await quitTask2.value
        #expect(!outcome2.writesCompletedBeforeTimeout)
        #expect(outcome2.brokerDisconnected)
        #expect(await store2.broker.connectionState() == .disconnected)
    }

    @Test("scripts/make-app.sh builds with -c release by default and keeps debug mode under --debug")
    func makeAppScriptDefaultsToReleaseAndSupportsDebugFlag() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scriptURL = repoRoot.appendingPathComponent("scripts/make-app.sh")
        let scriptText = try String(contentsOf: scriptURL, encoding: .utf8)

        #expect(scriptText.contains("BUILD_CONFIG=\"release\""))
        #expect(scriptText.contains("--debug)"))
        #expect(scriptText.contains("BUILD_CONFIG=\"debug\""))
        #expect(scriptText.contains("-c \"$BUILD_CONFIG\""))
        #expect(scriptText.contains("--bin-dir)"))
    }

    private func findSettingsRow(id: String, in viewModel: SettingsViewModel) -> SettingsRow? {
        for section in viewModel.sections {
            if case .rows(let rows) = section.content,
               let match = rows.first(where: { $0.id == id }) {
                return match
            }
        }
        return nil
    }
}
