import AppKit

/// The icon set of the preview: thin lines in a field of 20, drawn as large as asked for.
@MainActor
enum PeekIcons {
    private struct Part {
        /// Absolute `M`, `L`, `C` and `Z` in a field of 20 by 20.
        let path: String
        let width: CGFloat
        let isFilled: Bool
        let opacity: CGFloat

        init(_ path: String, width: CGFloat = 1.5, isFilled: Bool = false, opacity: CGFloat = 1) {
            self.path = path
            self.width = width
            self.isFilled = isFilled
            self.opacity = opacity
        }
    }

    /// Draws the icon `name` in a square of `size` in the middle of `rect`. `false` where the set has no such icon.
    static func draw(_ name: String, in rect: CGRect, size: CGFloat, color: NSColor) -> Bool {
        guard let parts = set[name], size > 0 else { return false }
        let place = NSAffineTransform()
        place.translateX(by: rect.midX - size / 2, yBy: rect.midY - size / 2)
        place.scale(by: size / 20)
        for part in parts {
            let path = place.transform(bezier(part.path))
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.lineWidth = part.width * size / 20
            let ink = part.opacity < 1 ? color.withAlphaComponent(color.alphaComponent * part.opacity) : color
            if part.isFilled {
                ink.setFill()
                path.fill()
            }
            if part.width > 0 {
                ink.setStroke()
                path.stroke()
            }
        }
        return true
    }

    private static func bezier(_ text: String) -> NSBezierPath {
        let path = NSBezierPath()
        var command = ""
        var numbers: [CGFloat] = []
        func point(_ index: Int) -> CGPoint { CGPoint(x: numbers[index], y: numbers[index + 1]) }
        for word in text.split(separator: " ") {
            if let value = Double(word) {
                numbers.append(value)
            } else {
                command = String(word)
                numbers = []
                if command == "Z" { path.close() }
            }
            switch (command, numbers.count) {
            case ("M", 2): path.move(to: point(0))
            case ("L", 2): path.line(to: point(0))
            case ("C", 6): path.curve(to: point(4), controlPoint1: point(0), controlPoint2: point(2))
            default: break
            }
        }
        return path
    }

    private static let set: [String: [Part]] = [
        "briefcase": [
            Part(
                    "M 5.25 6.75 L 14.75 6.75 C 15.85 6.75 16.75 7.65 16.75 8.75 L 16.75 14.75 C 16.75 15.85 15.85 16.75 14.75 16.75 " +
                    "L 5.25 16.75 C 4.15 16.75 3.25 15.85 3.25 14.75 L 3.25 8.75 C 3.25 7.65 4.15 6.75 5.25 6.75 Z M 7.25 6.75 " +
                    "L 7.25 4.75 C 7.25 3.92 7.92 3.25 8.75 3.25 L 11.25 3.25 C 12.08 3.25 12.75 3.92 12.75 4.75 L 12.75 6.75 " +
                    "M 3.25 10.75 L 16.75 10.75"
            ),
        ],
        "clock": [
            Part(
                    "M 3.25 10 C 3.25 13.73 6.27 16.75 10 16.75 C 13.73 16.75 16.75 13.73 16.75 10 C 16.75 6.27 13.73 3.25 10 3.25 " +
                    "C 6.27 3.25 3.25 6.27 3.25 10 Z M 10 6 L 10 10 L 12.75 11.75"
            ),
        ],
        "candles": [
            Part("M 5 7 L 5 16.75 M 10 3.25 L 10 13 M 15 5.5 L 15 15"),
            Part(
                    "M 4 9.25 L 6 9.25 L 6 14.5 L 4 14.5 Z M 9 5.5 L 11 5.5 L 11 10.75 L 9 10.75 Z M 14 8 L 16 8 L 16 12 " +
                    "L 14 12 Z",
                width: 1, isFilled: true
            ),
        ],
        "layers": [
            Part("M 10 2.9 L 17 6.5 L 10 10.1 L 3 6.5 Z M 3 10 L 10 13.6 L 17 10 M 3 13.5 L 10 17.1 L 17 13.5"),
        ],
        "chart-line": [
            Part("M 3.25 3.25 L 3.25 15.25 C 3.25 16.08 3.92 16.75 4.75 16.75 L 16.75 16.75 M 6.5 12.75 L 9.5 9.25 L 12 11.5 L 16.5 5.75"),
        ],
        "options": [
            Part("M 3.25 10.5 L 16.75 10.5", opacity: 0.4),
            Part("M 3.25 14.25 L 9.5 14.25 L 16.75 5.75"),
        ],
        "xmark": [Part("M 5.25 5.25 L 14.75 14.75 M 14.75 5.25 L 5.25 14.75")],
        "check": [
            Part("M 4.5 10.5 L 8 14.25 L 15.5 5.75"),
        ],
        "bell": [
            Part(
                    "M 3.5 14.25 C 4.75 13.35 5.5 12.5 5.5 11 L 5.5 7.75 C 5.5 5.26 7.51 3.25 10 3.25 C 12.49 3.25 14.5 5.26 14.5 7.75 " +
                    "L 14.5 11 C 14.5 12.5 15.25 13.35 16.5 14.25 Z M 8.25 16.25 C 8.68 16.78 9.32 17.09 10 17.09 C 10.68 17.09 11.32 16.78 11.75 16.25"
            ),
        ],
        "calendar": [
            Part(
                    "M 5.75 4.25 L 14.25 4.25 C 15.63 4.25 16.75 5.37 16.75 6.75 L 16.75 14.25 C 16.75 15.63 15.63 16.75 14.25 16.75 " +
                    "L 5.75 16.75 C 4.37 16.75 3.25 15.63 3.25 14.25 L 3.25 6.75 C 3.25 5.37 4.37 4.25 5.75 4.25 Z M 3.25 8.25 " +
                    "L 16.75 8.25 M 6.75 2.75 L 6.75 5.25 M 13.25 2.75 L 13.25 5.25"
            ),
        ],
        "arrow-down-right": [
            Part("M 5.5 5.5 L 14.5 14.5 M 14.5 7.75 L 14.5 14.5 L 7.75 14.5"),
        ],
        "arrow-up-right": [
            Part("M 5.5 14.5 L 14.5 5.5 M 7.75 5.5 L 14.5 5.5 L 14.5 12.25"),
        ],
        "info": [
            Part(
                    "M 3.25 10 C 3.25 13.73 6.27 16.75 10 16.75 C 13.73 16.75 16.75 13.73 16.75 10 C 16.75 6.27 13.73 3.25 10 3.25 " +
                    "C 6.27 3.25 3.25 6.27 3.25 10 Z"
            ),
            Part("M 10 9.75 L 10 14", width: 2),
            Part(
                    "M 8.6 6.25 C 8.6 7.02 9.23 7.65 10 7.65 C 10.77 7.65 11.4 7.02 11.4 6.25 C 11.4 5.48 10.77 4.85 10 4.85 " +
                    "C 9.23 4.85 8.6 5.48 8.6 6.25 Z",
                width: 0, isFilled: true
            ),
        ],
        "warning": [
            Part(
                    "M 8.48 4.12 C 8.79 3.57 9.37 3.24 10 3.24 C 10.63 3.24 11.21 3.57 11.52 4.12 L 17.29 14.12 C 17.61 14.66 17.61 15.33 17.29 15.88 " +
                    "C 16.98 16.42 16.4 16.75 15.77 16.75 L 4.23 16.75 C 3.6 16.75 3.02 16.42 2.71 15.88 C 2.39 15.33 2.39 14.66 2.71 14.12 " +
                    "Z"
            ),
            Part("M 10 6.75 L 10 10.25", width: 2),
            Part(
                    "M 8.75 13.75 C 8.75 14.44 9.31 15 10 15 C 10.69 15 11.25 14.44 11.25 13.75 C 11.25 13.06 10.69 12.5 10 12.5 " +
                    "C 9.31 12.5 8.75 13.06 8.75 13.75 Z",
                width: 0, isFilled: true
            ),
        ],
        "error": [
            Part("M 7.2 3.25 L 12.8 3.25 L 16.75 7.2 L 16.75 12.8 L 12.8 16.75 L 7.2 16.75 L 3.25 12.8 L 3.25 7.2 Z"),
            Part("M 7.5 7.5 L 12.5 12.5 M 12.5 7.5 L 7.5 12.5", width: 2),
        ],
        "list": [
            Part("M 7.75 5 L 16.75 5 M 7.75 10 L 16.75 10 M 7.75 15 L 16.75 15"),
            Part(
                    "M 2.5 5 C 2.5 5.55 2.95 6 3.5 6 C 4.05 6 4.5 5.55 4.5 5 C 4.5 4.45 4.05 4 3.5 4 C 2.95 4 2.5 4.45 2.5 5 " +
                    "Z M 2.5 10 C 2.5 10.55 2.95 11 3.5 11 C 4.05 11 4.5 10.55 4.5 10 C 4.5 9.45 4.05 9 3.5 9 C 2.95 9 2.5 9.45 2.5 10 " +
                    "Z M 2.5 15 C 2.5 15.55 2.95 16 3.5 16 C 4.05 16 4.5 15.55 4.5 15 C 4.5 14.45 4.05 14 3.5 14 C 2.95 14 2.5 14.45 2.5 15 " +
                    "Z",
                width: 0, isFilled: true
            ),
        ],
        "wifi-off": [
            Part(
                    "M 3.12 11.25 C 3.83 10.28 4.73 9.47 5.77 8.88 M 7.99 7.99 C 11.34 7.17 14.85 8.46 16.88 11.25 M 6.16 13.46 " +
                    "C 6.76 12.63 7.62 12.01 8.6 11.71 M 11.89 11.89 C 12.67 12.23 13.34 12.77 13.84 13.46 M 3.25 3.25 L 16.75 16.75"
            ),
            Part(
                    "M 8.75 16.25 C 8.75 16.94 9.31 17.5 10 17.5 C 10.69 17.5 11.25 16.94 11.25 16.25 C 11.25 15.56 10.69 15 10 15 " +
                    "C 9.31 15 8.75 15.56 8.75 16.25 Z",
                width: 0, isFilled: true
            ),
        ],
        "refresh": [
            Part(
                    "M 10.75 5 L 10 5 C 7.28 5 4.91 6.83 4.21 9.45 C 3.51 12.07 4.65 14.84 7.01 16.2 C 9.36 17.55 12.33 17.16 14.25 15.24 " +
                    "C 16.17 13.32 16.56 10.35 15.2 8 M 8.5 2.75 L 10.75 5 L 8.5 7.25"
            ),
        ],
    ]
}
