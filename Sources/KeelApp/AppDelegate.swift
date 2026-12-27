import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelGateway
import KeelSimulate
import KeelStorage
import KeelUI
import KeelUpdate

/// Programmatic AppKit application delegate wiring the broker of the chosen market, `KeelStore`, `MenuController`, and `MainWindowController`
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
    private let appLog: AppLog?
    /// The one writer of `logs/`: that of `appLog`, or the one a test hands in.
    private let logWriter: LogWriter?
    private var problemRecords: ProblemRecords?
    /// How the simulated IB Gateway takes the connection of this start: tests and the hidden hand.
    private let customGateway: SimulatedBroker.GatewayMishap?
    private var gatewayMishap: SimulatedBroker.GatewayMishap?
    /// Makes the broker of a real IB Gateway, connecting nothing. Tests hand in one over the mock gateway.
    public typealias MakeGatewayBroker = @MainActor (
        _ place: GatewayPlace, _ isReadOnly: Bool, _ isForced: Bool, _ autoReconnect: Bool, _ clock: any KeelClock, _ log: KeelLog
    ) -> any KeelBroker & BrokerGatewayControl
    private let customGatewayBroker: MakeGatewayBroker?
    /// This run may only read, whatever stands in the files and whatever is pressed (`PLAN.md` H02). Asked once, and a constant from then on.
    private let isForcedToRead: Bool
    /// A run of the hidden hand on the mock gateway of this Mac (`PLAN.md` A77); `nil` in every other run.
    private let rehearsal: Rehearsal?
    /// Optional explicit release transport for tests; never read from environment, settings, or a file (`A192`).
    private let customReleaseTransport: (any ReleaseTransportProtocol)?
    /// The same for what puts a new version in place (`A193`).
    private let customReleaseInstaller: (any ReleaseInstalling)?
    /// Whether this launch is an ordinary interactive Keel app allowed to query GitHub for updates (`A192`).
    let allowsGitHubReleaseChecks: Bool
    private let currentAppVersion: String

    /// `KEEL_READ_ONLY=1`, and every copy that the hidden hand has opened, also when the word was forgotten. The one exception is a
    /// rehearsal with orders: it reaches the mock gateway of this Mac and nothing else (`Rehearsal`).
    static func isForcedToRead(by environment: [String: String]) -> Bool {
        environment["KEEL_READ_ONLY"] == "1" || environment["KEEL_HAND"] != nil && Rehearsal(environment: environment)?.maySend != true
    }

    /// A copy of the hidden hand on the sample day (`PLAN.md` A112).
    private let opensSimulatedMarket: Bool

    /// `KEEL_TEST_SIMULATED=1` counts only beside `KEEL_HAND`, and never in a copy that was opened for a Gateway, real or mock.
    static func opensSimulatedMarket(by environment: [String: String]) -> Bool {
        environment["KEEL_TEST_SIMULATED"] == "1" && environment["KEEL_HAND"]?.isEmpty == false
            && environment["KEEL_HAND_REAL"] == nil && environment["KEEL_TEST_REHEARSAL"] == nil
    }

    /// One rule for both GitHub release checks and opening external links in the user's browser (`A192`).
    /// Only Keel opened in the ordinary interactive way (`app.nevorix.keel`) gets a GitHub address and `LiveURLOpener`;
    /// tests, snapshot mode, the hidden hand, and rehearsals always have no address and `SilentURLOpener`.
    static func allowsGitHubReleaseChecks(
        isHeadless: Bool,
        environment: [String: String],
        bundleIdentifier: String?
    ) -> Bool {
        guard !isHeadless else { return false }
        guard environment["KEEL_HAND"] == nil else { return false }
        guard environment["KEEL_TEST_REHEARSAL"] == nil else { return false }
        guard environment["KEEL_TEST_SIMULATED"] == nil else { return false }
        guard environment["XCTestConfigurationFilePath"] == nil,
              environment["XCTestBundlePath"] == nil,
              environment["XCTestSessionIdentifier"] == nil else { return false }
        return bundleIdentifier == "app.nevorix.keel"
    }

    /// Says that the folder of Keel cannot be used, and why. Keel ends when it returns.
    private let tellOfFolder: (@MainActor (NSAlert) -> Void)?

    /// Keel's own folder on this Mac.
    static var standardRootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Keel", isDirectory: true)
    }

    private var systemLockObservers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var isTerminating = false
    /// The person was told that an order is on its way, and quits all the same.
    private var quitsWithOrderOnItsWay = false
    /// Opened in the Finder before Keel was ready.
    private var fileToOpen: URL?
    private var hasCompletedTermination = false
    private var dockIconFollower: DockIconFollower?

    public init(
        isHeadless: Bool = false,
        customRootDirectory: URL? = nil,
        customClock: (any KeelClock)? = nil,
        customEffects: SystemEffects? = nil,
        isolateSampleDay: Bool? = nil,
        log: AppLog? = nil,
        logWriter: LogWriter? = nil,
        gateway: SimulatedBroker.GatewayMishap? = nil,
        gatewayBroker: MakeGatewayBroker? = nil,
        releaseTransport: (any ReleaseTransportProtocol)? = nil,
        releaseInstaller: (any ReleaseInstalling)? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        appVersion: String? = nil,
        tellOfFolder: (@MainActor (NSAlert) -> Void)? = nil
    ) {
        self.appLog = log
        self.logWriter = log?.writer ?? logWriter
        self.isHeadless = isHeadless
        self.customRootDirectory = customRootDirectory
        self.customClock = customClock
        self.customEffects = customEffects
        self.isolateSampleDayOverride = isolateSampleDay
        customGateway = gateway
        customGatewayBroker = gatewayBroker
        customReleaseTransport = releaseTransport
        customReleaseInstaller = releaseInstaller
        isForcedToRead = Self.isForcedToRead(by: environment)
        opensSimulatedMarket = Self.opensSimulatedMarket(by: environment)
        rehearsal = Rehearsal(environment: environment)
        allowsGitHubReleaseChecks = Self.allowsGitHubReleaseChecks(
            isHeadless: isHeadless,
            environment: environment,
            bundleIdentifier: bundleIdentifier
        )
        currentAppVersion = appVersion
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? AppVersion.initial.displayString
        self.tellOfFolder = tellOfFolder
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        if !isHeadless {
            // For this run only, nothing is written: macOS waits longer before a help tag than the design does.
            UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": Int(KeelMetrics.tooltipDelay * 1000)])
            installSystemLockObservers()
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
        let gateway: GatewayRun
    }

    /// The one place that chooses the broker. A person always gets the one of IB Gateway, also before they have typed where it is
    /// (`PLAN.md` A112). The simulated one on its sample day (Friday, Dec 4, 2026, from 1:52 PM ET) is for snapshots, for runs without a
    /// window and for the copies of the hidden hand; no file is asked about it.
    private func chooseMarket(_ disk: DiskStore, minutes: LastMinutes?) async -> Market {
        if isHeadless ? customGatewayBroker == nil : opensSimulatedMarket { return simulatedMarket() }
        let choice = await disk.loadGatewayChoice()
        // Without a whole address it is a place that cannot be connected to; the store does not try either.
        let place = choice.place ?? GatewayPlace(host: "", port: 0, clientId: choice.clientId)
        let clock = customClock ?? rehearsal?.clock ?? SystemClock()
        let log = logWriter?.log ?? .silent
        if !choice.host.isEmpty { log.learn(.gateway(choice.host)) }
        log.setBroker(.paper)
        log.setKeelClock(clock)
        log.write(.gateway, "market", ["market": "gateway", "hasAddress": choice.place != nil, "viewOnly": choice.isReadOnly, "forced": isForcedToRead])
        // The file of the settings is read by the store; of it, only this has to be known now.
        let autoReconnect = (try? await disk.readJSON(KeelSettings.self, at: disk.settingsFileURL))??.autoReconnect ?? true
        let listings = OptionListingStore(diskStore: disk)
        let make = customGatewayBroker ?? { [rehearsal] place, isReadOnly, isForced, autoReconnect, clock, log in
            GatewayMarket.broker(
                place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect, clock: clock, log: log, lastMinutes: minutes,
                listings: listings, rehearsal: rehearsal
            )
        }
        let broker = make(place, choice.isReadOnly, isForcedToRead, autoReconnect, clock, log)
        return Market(
            broker: broker.logged(by: log, clock: clock), simulationControl: nil, clock: clock, firstStart: .empty,
            gateway: GatewayRun(choice: choice, control: broker, isForced: isForcedToRead)
        )
    }

    private func simulatedMarket() -> Market {
        let clock = customClock ?? (isHeadless ? TestClock() : SampleDayClock(startDate: TestClock.canonicalNow))
        let log = logWriter?.log ?? .silent
        log.setBroker(.simulated)
        log.setKeelClock(clock)
        log.write(.gateway, "market", ["market": "simulated"])
        // The hidden hand may ask for a test market; without its word it is the sample day.
        let testMarket = LongExpiry.named(ProcessInfo.processInfo.environment["KEEL_TEST_MARKET"])
        let broker = SimulatedBroker(clock: clock, longExpiry: testMarket, log: log)
        gatewayMishap = customGateway ?? .named(ProcessInfo.processInfo.environment["KEEL_TEST_GATEWAY"])
        return Market(
            broker: broker.logged(by: log, clock: clock), simulationControl: broker, clock: clock, firstStart: DemoContent.sampleDay,
            gateway: GatewayRun(isForced: isForcedToRead)
        )
    }

    /// Builds the store from what Keel has kept, then the menus and the window, and connects when they stand (`PLAN.md` G04). Returns when the
    /// first attempt has its answer; the window does not wait for it.
    public func bootstrapWorkspace() async {
        guard store == nil else { return }
        isTerminating = false
        hasCompletedTermination = false
        if isHeadless {
            OffscreenRenderer.prepareHeadlessApplication()
        }

        let built: (store: KeelStore, market: Market)
        do {
            built = try await makeStore()
        } catch {
            appLog?.log.write(.fault, "no-start", ["error": LogFields(error: error)])
            return folderCannotBeUsed(error)
        }
        let builtStore = built.store
        if !isHeadless {
            builtStore.isAppInForeground = NSApplication.shared.isActive
        }
        let simulated = built.market.simulationControl as? SimulatedBroker
        if let gatewayMishap { await simulated?.meetConnections(with: gatewayMishap) }
        await part("store") { await builtStore.open() }
        // The settings are read: the picture in the Dock has the look of the window before the window opens.
        dockIconFollower = DockIconFollower(store: builtStore, macOS: NSApplication.shared)

        let windowsBegan = ContinuousClock.now
        let menuCtrl = MenuController(
            store: builtStore,
            attachToApplicationMenuBar: !isHeadless
        )
        let winCtrl = MainWindowController(
            store: builtStore,
            createLiveWindow: !isHeadless
        )

        // The windows open and close after the menu bar has heard of a change.
        menuCtrl.otherWindows = { [weak winCtrl] in winCtrl?.otherOpenWindows ?? [] }
        winCtrl.menuBar = { [weak menuCtrl] in menuCtrl?.mainMenu }
        winCtrl.onWindowsChanged = { [weak menuCtrl] in menuCtrl?.rebuildMainMenu() }
        winCtrl.problemDesk.records = problemRecords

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
        appLog?.log.write(.app, "started", ["part": "windows", "took": windowsBegan.duration(to: .now)])
        // As the menu does it, and outside of every task: Keel closes its files and its connection first.
        builtStore.releaseUpdate.quitKeel = { Self.outsideOfTasks { NSApplication.shared.terminate(nil) } }
        arriveAfterUpdate(builtStore)
        appLog?.follow(builtStore)
        if let fileToOpen { builtStore.anotherMac.open(fileToOpen) }
        fileToOpen = nil

        await builtStore.connect()
        // For the hidden hand: a sample day on which IBKR refuses cancels and sends warnings.
        if CommandLine.arguments.contains("--trouble") {
            await simulated?.meetTrouble()
        }
        if !isHeadless, CommandLine.arguments.contains(where: HangOnPurpose.isAsked) { HangOnPurpose.inAWhile() }
    }

    private func makeStore() async throws -> (store: KeelStore, market: Market) {
        let rootURL: URL
        if let customRootDirectory {
            rootURL = customRootDirectory
        } else if isHeadless {
            rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-app-headless")
        } else {
            rootURL = Self.standardRootDirectory
        }

        let disk = try DiskStore(rootDirectory: rootURL, clock: rehearsal?.clock ?? SystemClock(), logWriter: logWriter)
        try await disk.proveUsable()
        let effects = customEffects ?? makeDefaultEffects(lockFolder: disk.lockDirectory, log: disk.log)
        let minutes = logWriter.map { LastMinutes(writer: $0) }
        let market = await chooseMarket(disk, minutes: minutes)
        let isolateSampleDay = isolateSampleDayOverride ?? (!isHeadless && market.simulationControl != nil)
        // Before the store connects, so that nothing of the first moments is missing.
        if let logWriter {
            let records = ProblemRecords(writer: logWriter, minutes: minutes)
            // `IBClient` keeps its own messages: its events beside them would be the same minutes a second time.
            if market.simulationControl != nil { records.follow(market.broker) }
            problemRecords = records
        }
        let releaseTransport = customReleaseTransport ?? makeDefaultReleaseTransport(log: disk.log)
        return (try KeelStore(
            broker: market.broker,
            simulationControl: market.simulationControl,
            clock: market.clock,
            diskStore: disk,
            effects: effects,
            firstStart: market.firstStart,
            useIsolatedSampleDayFolder: isolateSampleDay,
            refreshInterval: .milliseconds(200),
            gateway: market.gateway,
            marketConfiguration: .ofTheApp,
            releaseTransport: releaseTransport,
            releaseInstaller: customReleaseInstaller ?? makeDefaultReleaseInstaller(disk: disk, transport: releaseTransport),
            currentAppVersion: currentAppVersion
        ), market)
    }

    func makeDefaultEffects(lockFolder: URL, log: KeelLog) -> SystemEffects {
        if isHeadless {
            return .silent()
        }
        return .live(
            lockFolder: lockFolder,
            log: log,
            urlOpener: allowsGitHubReleaseChecks ? LiveURLOpener() : SilentURLOpener()
        ) { [weak self] answer in
            self?.handle(answer)
        }
    }

    func makeDefaultReleaseTransport(log: KeelLog) -> ReleaseTransport {
        ReleaseTransport(
            endpoint: allowsGitHubReleaseChecks ? ReleaseTransport.latestReleaseURL : nil,
            log: log
        )
    }

    /// Only an ordinary Keel can replace itself: one that may not ask GitHub has nothing that could (`A193`).
    func makeDefaultReleaseInstaller(disk: DiskStore, transport: any ReleaseTransportProtocol) -> (any ReleaseInstalling)? {
        guard allowsGitHubReleaseChecks, let version = AppVersion(parsing: currentAppVersion) else { return nil }
        return UpdateInstaller(
            app: Bundle.main.bundleURL, version: version,
            downloads: disk.rootDirectory.appending(path: "update", directoryHint: .isDirectory), transport: transport, log: disk.log
        )
    }

    /// Opened by the helper of an update: the new version says that it stands, and only then the old one is removed.
    private func arriveAfterUpdate(_ store: KeelStore) {
        guard allowsGitHubReleaseChecks, CommandLine.arguments.contains(UpdatePlaces.afterUpdateOption), let version = AppVersion(parsing: currentAppVersion),
              let arrival = UpdatePlaces(app: Bundle.main.bundleURL).arrive(as: version) else { return }
        store.releaseUpdate.arrived(arrival)
    }

    /// Without its folder Keel has no settings, no lists and no lock: it says so in the language of the Mac, and quits.
    private func folderCannotBeUsed(_ error: any Error) {
        let localizer = Localizer(choice: KeelSettings().language)
        var (path, reason) = ("", error.localizedDescription)
        if case .ioFailure(let place, let detail)? = error as? StorageError { (path, reason) = (place, detail) }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = localizer.string("start.folder.title")
        alert.informativeText = localizer.format(
            "start.folder.text", (path as NSString).abbreviatingWithTildeInPath, reason
        )
        alert.addButton(withTitle: localizer.string("start.folder.quit"))
        if let tellOfFolder { return tellOfFolder(alert) }
        guard !isHeadless else { return FileHandle.standardError.write(Data("Keel: \(alert.informativeText)\n".utf8)) }
        // Without its settings Keel has the look of macOS.
        LiveDockIcon().show(DockIconLook(NSApplication.shared.effectiveAppearance))
        NSApplication.shared.activate()
        alert.runModal()
        NSApplication.shared.terminate(nil)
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

    private func part<T>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
        if let appLog { try await appLog.part(name, work) } else { try await work() }
    }

    /// The records write into the log as well: they end first.
    private func endLog(why: String) {
        problemRecords?.end()
        if let appLog { appLog.end(why: why) } else { logWriter?.end(why: why) }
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
        store?.postPinKeyGuard.clearPhysicallyDownKeys()
    }

    public func applicationDidHide(_ notification: Notification) {
        store?.setAppHidden(true)
    }

    public func applicationDidUnhide(_ notification: Notification) {
        store?.setAppHidden(false)
    }

    /// Waits up to 2 seconds for any in-flight `DiskStore` writes to finish and disconnects `broker` before quitting (`PLAN.md` A16 Quit).
    /// Runs `work` as macOS runs the click on a menu. `terminate` waits in a loop of its own until the last writes are done; called inside a
    /// task of the main actor it would wait for tasks that cannot begin before it returns, and Keel would hang.
    static func outsideOfTasks(_ work: @escaping @MainActor @Sendable () -> Void) {
        RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated(work) }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if hasCompletedTermination || store == nil {
            return .terminateNow
        }
        if isTerminating {
            return .terminateLater
        }
        if !quitsWithOrderOnItsWay, store?.asksBeforeQuitting() == true {
            let updateWaits = store?.releaseUpdate.quitWasCalledOff()
            store?.quitsAnyway = { [weak self] in
                self?.quitsWithOrderOnItsWay = true
                if let updateWaits, let desk = self?.store?.releaseUpdate { return desk.quitAfterAll(for: updateWaits) }
                Self.outsideOfTasks { NSApplication.shared.terminate(nil) }
            }
            // The question stands in the main window, which may be closed.
            if !isHeadless { comeForward() }
            return .terminateCancel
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
        removeSystemLockObservers()
        if hasCompletedTermination {
            return WorkspaceTerminationOutcome(writesCompletedBeforeTimeout: true, brokerDisconnected: true)
        }
        dockIconFollower?.stop()
        dockIconFollower = nil
        let outcome = await WorkspaceTerminationCoordinator.performTermination(
            store: store,
            windowController: mainWindowController,
            maxWriteWait: maxWriteWait
        )
        isTerminating = false
        hasCompletedTermination = true
        // After the last write: from here on the helper of an update may take the end of this process for the closing of Keel.
        store?.releaseUpdate.keelIsClosing()
        appLog?.log.write(.app, "quit", [
            "writesDone": outcome.writesCompletedBeforeTimeout, "disconnected": outcome.brokerDisconnected
        ])
        endLog(why: "quit")
        return outcome
    }

    public func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        removeSystemLockObservers()
        guard !hasCompletedTermination else { return }
        endLog(why: "quit before the store was closed")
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

    /// Keel watches the alerts as long as it runs: only Quit ends it, never the closing of a window.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        _ = sender
        return false
    }

    /// The icon in the Dock opens the main window again, also while Settings or a charts window is open.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        _ = sender
        guard let window = mainWindowController?.window, !window.isVisible, !window.isMiniaturized else { return true }
        appLog?.log.write(.app, "main-window-opened-again")
        comeForward()
        return false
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

    func removeSystemLockObservers() {
        for (center, token) in systemLockObservers {
            center.removeObserver(token)
        }
        systemLockObservers.removeAll()
    }

    /// Observes system sleep, wake (`A173`), and system time zone changes (`A161`).
    func installSystemLockObservers(
        workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        defaultCenter: NotificationCenter = .default,
        targetStore: KeelStore? = nil
    ) {
        guard systemLockObservers.isEmpty else { return }
        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (KeelStore) async -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self, weak targetStore] _ in
                Task { @MainActor [weak self, weak targetStore] in
                    guard let activeStore = targetStore ?? self?.store else { return }
                    await action(activeStore)
                }
            }
            systemLockObservers.append((center, token))
        }
        observe(workspaceCenter, NSWorkspace.willSleepNotification) { store in
            _ = await store.updateLock { lock in
                _ = try await lock.handleSystemWillSleep()
                return try await lock.state()
            }
            await store.macWillSleep()
        }
        observe(workspaceCenter, NSWorkspace.didWakeNotification) { store in
            store.macDidWake()
            store.refreshSystemTimeZone()
        }
        observe(defaultCenter, .NSSystemTimeZoneDidChange) { store in
            store.refreshSystemTimeZone()
        }
    }
}
