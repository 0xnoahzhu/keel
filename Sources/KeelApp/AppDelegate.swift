import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelUI

/// Programmatic AppKit application delegate wiring `SimulatedBroker`, `KeelStore`, `MenuController`, and `MainWindowController`
/// (`PLAN.md` A01 & A16, `RULES.md` Rules 12, 14, 15).
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public private(set) var store: KeelStore?
    public private(set) var menuController: MenuController?
    public private(set) var mainWindowController: MainWindowController?

    private let isHeadless: Bool
    private let customRootDirectory: URL?
    private let customClock: (any KeelClock)?
    private let customEffects: SystemEffects?
    private let isolateSampleDayOverride: Bool?
    private let logWriter: LogWriter?
    private var problemRecords: ProblemRecords?

    private var sleepNotificationToken: (any NSObjectProtocol)?
    private var wakeNotificationToken: (any NSObjectProtocol)?
    private var isTerminating = false
    /// Opened in the Finder before Keel was ready.
    private var fileToOpen: URL?
    private var hasCompletedTermination = false

    public init(
        isHeadless: Bool = false,
        customRootDirectory: URL? = nil,
        customClock: (any KeelClock)? = nil,
        customEffects: SystemEffects? = nil,
        isolateSampleDay: Bool? = nil,
        logWriter: LogWriter? = nil
    ) {
        self.logWriter = logWriter
        self.isHeadless = isHeadless
        self.customRootDirectory = customRootDirectory
        self.customClock = customClock
        self.customEffects = customEffects
        self.isolateSampleDayOverride = isolateSampleDay
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        if !isHeadless {
            installSystemSleepObserver()
        }
        Task { @MainActor in
            await bootstrapWorkspace()
        }
    }

    /// The broker the app works with, the clock it lives by, and what a first start holds.
    private struct Market {
        let broker: any KeelBroker
        /// The knobs behind the menu Simulate; a real broker has none.
        let simulationControl: (any BrokerSimulationControl)?
        let clock: any KeelClock
        let firstStart: FirstStartContent
    }

    /// The one place that chooses the broker: today the simulated one on its sample day (Friday, Dec 4, 2026, from 1:52 PM ET).
    private func chooseMarket() -> Market {
        let clock = customClock ?? (isHeadless ? TestClock() : SampleDayClock(startDate: TestClock.canonicalNow))
        // The hidden hand may ask for a test market; without its word it is the sample day.
        let testMarket = LongExpiry.named(ProcessInfo.processInfo.environment["KEEL_TEST_MARKET"])
        let broker = SimulatedBroker(clock: clock, longExpiry: testMarket)
        return Market(broker: broker, simulationControl: broker, clock: clock, firstStart: DemoContent.sampleDay)
    }

    /// Bootstraps `KeelStore` backed by `SimulatedBroker` (`RULES.md` Rule 12) and constructs `MenuController` + `MainWindowController`.
    public func bootstrapWorkspace() async {
        guard store == nil else { return }
        isTerminating = false
        hasCompletedTermination = false
        if isHeadless {
            OffscreenRenderer.prepareHeadlessApplication()
        }

        do {
            let rootURL: URL
            if let customRootDirectory {
                rootURL = customRootDirectory
            } else if isHeadless {
                rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-app-headless")
            } else {
                let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory
                rootURL = base.appendingPathComponent("Keel", isDirectory: true)
            }

            let disk = try DiskStore(rootDirectory: rootURL, logWriter: logWriter)
            let effects: SystemEffects
            if let customEffects {
                effects = customEffects
            } else if isHeadless {
                effects = .silent()
            } else {
                effects = .live(lockFolder: disk.lockDirectory) { [weak self] answer in
                    self?.handle(answer)
                }
            }
            let market = chooseMarket()
            let isolateSampleDay = isolateSampleDayOverride ?? (!isHeadless && market.simulationControl != nil)
            // Before the store connects, so that nothing of the first moments is missing.
            if let logWriter {
                let records = ProblemRecords(writer: logWriter)
                records.follow(market.broker)
                problemRecords = records
            }
            let builtStore = try KeelStore(
                broker: market.broker,
                simulationControl: market.simulationControl,
                clock: market.clock,
                diskStore: disk,
                effects: effects,
                firstStart: market.firstStart,
                useIsolatedSampleDayFolder: isolateSampleDay,
                refreshInterval: .milliseconds(200)
            )
            if !isHeadless {
                builtStore.isAppInForeground = NSApplication.shared.isActive
            }
            try await builtStore.start()
            // For the hidden hand: a sample day on which IBKR refuses cancels and sends warnings.
            if CommandLine.arguments.contains("--trouble"), let simulated = market.broker as? SimulatedBroker {
                await simulated.meetTrouble()
            }

            let menuCtrl = MenuController(
                store: builtStore,
                attachToApplicationMenuBar: !isHeadless
            )
            let winCtrl = MainWindowController(
                store: builtStore,
                createLiveWindow: !isHeadless
            )

            winCtrl.problemDesk.records = problemRecords

            // The windows open and close after the menu bar has heard of a change.
            menuCtrl.otherWindows = { [weak winCtrl] in winCtrl?.otherOpenWindows ?? [] }
            winCtrl.menuBar = { [weak menuCtrl] in menuCtrl?.mainMenu }
            winCtrl.onWindowsChanged = { [weak menuCtrl] in menuCtrl?.rebuildMainMenu() }

            builtStore.anotherMac.keelVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
            if !isHeadless {
                let name = Host.current().localizedName ?? "Mac"
                builtStore.anotherMac.macName = { name }
            }
            builtStore.anotherMac.askForFile = { [weak winCtrl] in await AnotherMacSheet.askForFile(over: winCtrl?.window) }

            self.store = builtStore
            self.menuController = menuCtrl
            self.mainWindowController = winCtrl

            if !isHeadless {
                winCtrl.placeMainWindow()
                winCtrl.showWindow(nil)
                builtStore.isAppInForeground = true
            }
            if let fileToOpen { builtStore.anotherMac.open(fileToOpen) }
            fileToOpen = nil
        } catch {
            FileHandle.standardError.write(Data("KeelApp bootstrap failed: \(error)\n".utf8))
        }
    }

    /// A double click on a file of Keel, or one that was dropped on the icon.
    public func application(_ application: NSApplication, open urls: [URL]) {
        guard let file = urls.last(where: \.isFileURL) else { return }
        if let store {
            store.anotherMac.open(file)
        } else {
            fileToOpen = file
        }
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        _ = notification
        guard !isHeadless, let activeStore = store else { return }
        activeStore.isAppInForeground = true
        Task { @MainActor in
            await activeStore.refreshNotificationPermissionState()
        }
    }

    public func applicationDidResignActive(_ notification: Notification) {
        _ = notification
        guard !isHeadless else { return }
        store?.isAppInForeground = false
    }

    /// Waits up to 2 seconds for any in-flight `DiskStore` writes to finish and disconnects `broker` before quitting (`PLAN.md` A16 Quit).
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if hasCompletedTermination || store == nil {
            return .terminateNow
        }
        if isTerminating {
            return .terminateLater
        }
        isTerminating = true
        Task { @MainActor [weak self] in
            guard let self else {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            _ = await self.performGracefulQuit(maxWriteWait: WorkspaceTerminationCoordinator.defaultMaxWriteWait)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Finishes any in-flight writes (up to `maxWriteWait`, 2 seconds by default), tears down UI controllers, and disconnects `broker`.
    @discardableResult
    public func performGracefulQuit(
        maxWriteWait: Duration = WorkspaceTerminationCoordinator.defaultMaxWriteWait
    ) async -> WorkspaceTerminationOutcome {
        if let sleepNotificationToken {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepNotificationToken)
            self.sleepNotificationToken = nil
        }
        if let wakeNotificationToken {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeNotificationToken)
            self.wakeNotificationToken = nil
        }
        if hasCompletedTermination {
            return WorkspaceTerminationOutcome(writesCompletedBeforeTimeout: true, brokerDisconnected: true)
        }
        let outcome = await WorkspaceTerminationCoordinator.performTermination(
            store: store,
            windowController: mainWindowController,
            maxWriteWait: maxWriteWait
        )
        isTerminating = false
        hasCompletedTermination = true
        problemRecords?.end()
        logWriter?.end(why: "quit")
        return outcome
    }

    public func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        if let sleepNotificationToken {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepNotificationToken)
            self.sleepNotificationToken = nil
        }
        if let wakeNotificationToken {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeNotificationToken)
            self.wakeNotificationToken = nil
        }
        guard !hasCompletedTermination else { return }
        let winCtrl = mainWindowController
        if let activeStore = store {
            Task { @MainActor in
                _ = await WorkspaceTerminationCoordinator.performTermination(
                    store: activeStore,
                    windowController: winCtrl
                )
            }
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        _ = sender
        return !isHeadless
    }

    // MARK: - Notification Click & System Sleep Handling

    private func handle(_ answer: NoticeAnswer) {
        guard !isHeadless, let coordinator = mainWindowController?.alertsCoordinator else { return }
        Task { @MainActor in
            await coordinator.take(answer) { [weak self] in self?.comeForward() }
        }
    }

    private func comeForward() {
        NSApplication.shared.activate()
        if let win = mainWindowController?.window {
            if win.isMiniaturized {
                win.deminiaturize(nil)
            }
            win.makeKeyAndOrderFront(nil)
        } else {
            mainWindowController?.showWindow(nil)
        }
        store?.isAppInForeground = true
    }

    private func installSystemSleepObserver() {
        guard sleepNotificationToken == nil else { return }
        sleepNotificationToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let store = self?.store else { return }
                _ = await store.updateLock { lock in
                    _ = try await lock.handleSystemWillSleep()
                    return try await lock.state()
                }
                await store.macWillSleep()
            }
        }
        wakeNotificationToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.store?.macDidWake() }
        }
    }
}
