import CoreGraphics
import Synchronization

/// One text that a view drew while `DrawnTextRecorder` was listening.
public struct DrawnText: Sendable, Hashable {
    public let text: String
    /// Room the view gave the text.
    public let availableSize: CGSize
    /// Room the whole text needs in its font.
    public let neededSize: CGSize
    public let isWrapped: Bool
    /// Rectangle where the text was drawn, in the drawing view's coordinates.
    public let frame: CGRect
    /// The lines as actually laid out and drawn (single-line calls record `[text]`; wrapped callers may record each drawn line).
    public let lines: [String]

    public init(
        text: String,
        availableSize: CGSize,
        neededSize: CGSize,
        isWrapped: Bool,
        frame: CGRect = .zero,
        lines: [String]? = nil
    ) {
        self.text = text
        self.availableSize = availableSize
        self.neededSize = neededSize
        self.isWrapped = isWrapped
        self.frame = frame
        self.lines = lines ?? (isWrapped ? [] : [text])
    }

    /// True when the reader sees less than the whole text.
    public var isCutOff: Bool {
        isWrapped
            ? neededSize.height > availableSize.height + 2
            : neededSize.width > availableSize.width + 0.5
    }
}

/// Listens to every text drawn through `KeelTypography` during an off-screen picture, so that a check can read a
/// whole screen in one language and find what is not translated or does not fit (`RULES.md` Rule 16).
/// It is silent in the running app: nothing is kept unless a check has started it.
public enum DrawnTextRecorder {
    private static let isListening = Atomic<Bool>(false)
    private static let collected = Mutex<Set<DrawnText>>([])

    public static func start() {
        collected.withLock { $0.removeAll() }
        isListening.store(true, ordering: .releasing)
    }

    public static func stop() -> Set<DrawnText> {
        isListening.store(false, ordering: .releasing)
        return collected.withLock { texts in
            defer { texts.removeAll() }
            return texts
        }
    }

    /// For a view that draws its text by itself instead of through `KeelTypography`.
    public static func note(_ text: @autoclosure () -> DrawnText) {
        guard isListening.load(ordering: .acquiring) else { return }
        let entry = text()
        collected.withLock { _ = $0.insert(entry) }
    }
}
