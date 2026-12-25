import AppKit
import KeelDomain

/// Asks once for each frame of the screen (`view.displayLink(target:selector:)` in `.common` mode so motion runs while a
/// menu is open or the window is resized), and once more after `duration` in case the screen went dark on the way.
/// Holds its target while running, so callers must call `stop()` when motion ends, when the view leaves its window, or
/// when dismissed.
@MainActor
final class DisplayLinkTicker: NSObject {
    private var link: CADisplayLink?
    private var last: Task<Void, Never>?
    private let tick: () -> Void

    var isRunning: Bool { link != nil || last != nil }

    init(view: NSView, duration: TimeInterval, clock: any KeelClock = SystemClock(), tick: @escaping () -> Void) {
        self.tick = tick
        super.init()
        link = view.displayLink(target: self, selector: #selector(frame))
        link?.add(to: .main, forMode: .common)
        last = Task { @MainActor [weak self] in
            try? await clock.sleep(for: .seconds(duration + 0.05))
            guard !Task.isCancelled else { return }
            self?.tick()
        }
    }

    /// The link holds its target, so somebody has to end it.
    func stop() {
        link?.invalidate()
        link = nil
        last?.cancel()
        last = nil
    }

    @objc private func frame() { tick() }
}
