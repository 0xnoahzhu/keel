import Synchronization

/// The two pictures of Keel's icon (`PLAN.md` A86).
public enum DockIconLook: String, Sendable, Hashable, CaseIterable {
    case light
    case dark
}

/// Where macOS gets the picture it draws for Keel while it is open: in the Dock, in the switcher and in Keel's own panels.
public protocol DockIconOutput: Sendable {
    @MainActor func show(_ look: DockIconLook)
}

/// For tests and pictures: it remembers what it was given and touches nothing of macOS.
public final class InMemoryDockIcon: DockIconOutput, Sendable {
    private let recorded = Mutex<[DockIconLook]>([])

    public init() {}

    public var shownLooks: [DockIconLook] {
        recorded.withLock { $0 }
    }

    @MainActor public func show(_ look: DockIconLook) {
        recorded.withLock { $0.append(look) }
    }
}
