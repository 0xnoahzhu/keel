import AppKit
import KeelUI

/// One height that moves: the edge between two parts of a page, while one of them folds or opens. Every part is laid out from `value` at
/// every frame, so what meets at that edge meets at every moment (`PLAN.md` `A125`, 4).
@MainActor
final class PageFold {
    /// The seconds that the way is measured in; a test has a clock of its own.
    var now: () -> TimeInterval = { CACurrentMediaTime() }
    /// Whether the edge moves at all in `view`: not with Reduce Motion, and not in a window that nobody sees.
    var isWanted: (NSView, KeelTheme) -> Bool = { PageMotion.isWanted(for: $0, theme: $1) }
    /// Frames come from the screen that shows the view. A test asks for them itself, with `onFrame`.
    var drivesItself = true
    /// Lays the page out anew.
    var onFrame: (() -> Void)?

    private var way: (from: CGFloat, to: CGFloat, began: TimeInterval)?
    private var ticker: Ticker?

    var isMoving: Bool { way != nil }

    /// Sets out from `start`, where the edge stands now, also when it was on its way somewhere else.
    func begin(from start: CGFloat, to end: CGFloat, in view: NSView) {
        stop()
        guard abs(end - start) > 0.5 else { return }
        way = (start, end, now())
        if drivesItself { ticker = Ticker(view: view) { [weak self] in self?.onFrame?() } }
    }

    /// Where the edge is now; nil when it stands. The first question after the end finds it standing.
    func value() -> CGFloat? {
        guard let way else { return nil }
        let share = CGFloat((now() - way.began) / PageMotion.duration)
        guard share < 1 else {
            stop()
            return nil
        }
        return way.from + (way.to - way.from) * Self.eased(max(0, share))
    }

    /// The edge stands where it belongs at once: the window has another size, or the page shows something else.
    func stop() {
        way = nil
        ticker?.stop()
        ticker = nil
    }

    /// Slow at both ends, as the other moves of the pages.
    static func eased(_ share: CGFloat) -> CGFloat {
        share * share * (3 - 2 * share)
    }

    /// Asks once for each frame of the screen, and once more after the end in case the screen went dark on the way.
    @MainActor
    private final class Ticker: NSObject {
        private var link: CADisplayLink?
        private var last: Task<Void, Never>?
        private let tick: () -> Void

        init(view: NSView, tick: @escaping () -> Void) {
            self.tick = tick
            super.init()
            link = view.displayLink(target: self, selector: #selector(frame))
            link?.add(to: .main, forMode: .common)
            last = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(PageMotion.duration + 0.05))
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
}
