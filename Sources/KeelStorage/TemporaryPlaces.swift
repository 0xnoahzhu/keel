import Foundation
import Synchronization

/// What a test, or a run without a window, has made for itself alone in the temporary folder of the Mac. It goes when the process ends: macOS
/// clears that folder only after days, and a thousand tests leave a thousand folders behind.
public enum TemporaryPlaces {
    private static let places = Mutex<[String]>([])

    /// A place that nobody else has. Nothing is there yet.
    public static func place(_ name: String, ending: String = "") -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)\(ending)")
        removeAtTheEnd(url)
        return url
    }

    /// Removes this folder or file when the process ends.
    public static func removeAtTheEnd(_ url: URL) {
        let isFirst = places.withLock { places in
            places.append(url.path(percentEncoded: false))
            return places.count == 1
        }
        if isFirst { atexit { TemporaryPlaces.removeAll() } }
    }

    private static func removeAll() {
        // One that is gone already, or never came, needs no word.
        for path in places.withLock({ $0 }) { try? FileManager.default.removeItem(atPath: path) }
    }
}
