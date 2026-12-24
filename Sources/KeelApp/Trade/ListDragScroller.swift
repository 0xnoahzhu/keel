import AppKit
import KeelUI

/// Scrolls a list while something is held near one of its ends in a drag (`ANSWERS.md`: "Near the ends the list scrolls"). The three lists
/// whose drag the store keeps use it: the list itself, the popover of lists and Manage Lists.
@MainActor
final class ListDragScroller {
    private var pointer = CGPoint.zero
    private var work: Task<Void, Never>?

    /// The pointer has moved, `location` in the window. `isLifted` says whether a row is in the air: a press that never moved and a drag
    /// that was refused or taken back scroll nothing. `onMove` hears the pointer's new place among the rows after every step.
    func pointerMoved(to location: CGPoint, over rows: NSView, isLifted: @escaping () -> Bool, onMove: @escaping (CGFloat) -> Void) {
        pointer = location
        guard work == nil, step(over: rows) != 0 else { return }
        work = Task { @MainActor [weak self, weak rows] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self else { return }
                guard let rows, rows.window != nil, self.scroll(rows, isLifted: isLifted(), onMove: onMove) else {
                    self.work = nil
                    return
                }
            }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
    }

    /// `false` when there is nothing more to scroll.
    private func scroll(_ rows: NSView, isLifted: Bool, onMove: (CGFloat) -> Void) -> Bool {
        let step = step(over: rows)
        guard step != 0, let scrollView = rows.enclosingScrollView else { return false }
        guard isLifted else { return true }
        let clip = scrollView.contentView
        let end = max(0, rows.frame.height - clip.bounds.height)
        let next = min(max(0, clip.bounds.minY + step), end)
        guard next != clip.bounds.minY else { return false }
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: next))
        scrollView.reflectScrolledClipView(clip)
        onMove(rows.convert(pointer, from: nil).y)
        return true
    }

    private func step(over rows: NSView) -> CGFloat {
        guard let clip = rows.enclosingScrollView?.contentView else { return 0 }
        return KeelReorderController.edgeStep(
            pointerCoordinateInViewport: clip.convert(pointer, from: nil).y - clip.bounds.minY, viewportLength: clip.bounds.height
        )
    }
}
