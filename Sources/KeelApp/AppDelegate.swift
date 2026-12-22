import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelUI

/// Programmatic AppKit application delegate wiring `SimulatedBroker`, `KeelStore`, `MenuController`, and `MainWindowController`
/// (`PLAN.md` A01, `RULES.md` Rules 12, 14, 15).
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public private(set) var store: KeelStore?
    public private(set) var menuController: MenuController?
    public private(set) var mainWindowController: MainWindowController?

    private let isHeadless: Bool
    private let customRootDirectory: URL?

    public init(isHeadless: Bool = false, customRootDirectory: URL? = nil) {
        self.isHeadless = isHeadless
        self.customRootDirectory = customRootDirectory
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            await bootstrapWorkspace()
        }
    }

    /// Bootstraps `KeelStore` backed by `SimulatedBroker` (`RULES.md` Rule 12) and constructs `MenuController` + `MainWindowController`.
    public func bootstrapWorkspace() async {
        guard store == nil else { return }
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

            let disk = try DiskStore(rootDirectory: rootURL)
            let clock: any KeelClock = isHeadless ? TestClock() : SystemClock()
            let broker = SimulatedBroker(clock: clock)
            let builtStore = try KeelStore(
                broker: broker,
                clock: clock,
                diskStore: disk,
                effects: .silent(),
                seedCanonicalDataOnEmptyDisk: true
            )
            try await builtStore.start()

            let menuCtrl = MenuController(
                store: builtStore,
                attachToApplicationMenuBar: !isHeadless
            )
            let winCtrl = MainWindowController(
                store: builtStore,
                createLiveWindow: !isHeadless
            )

            self.store = builtStore
            self.menuController = menuCtrl
            self.mainWindowController = winCtrl

            if !isHeadless {
                winCtrl.window?.center()
                winCtrl.showWindow(nil)
            }
        } catch {
            FileHandle.standardError.write(Data("KeelApp bootstrap failed: \(error)\n".utf8))
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        let winCtrl = mainWindowController
        if let activeStore = store {
            Task { @MainActor in
                await winCtrl?.lockScreenCoverView.stop()
                await activeStore.shutdown()
            }
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !isHeadless
    }
}
