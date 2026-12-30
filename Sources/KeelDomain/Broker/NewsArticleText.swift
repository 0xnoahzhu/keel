import Foundation

/// Converts raw broker news article text (which may contain untrusted HTML) into plain text paragraphs.
///
/// Never evaluates scripts or styles, never invokes WebKit or `NSAttributedString(html:)`,
/// and never loads or emits image or hyperlink URLs (`A239` P5).
public enum NewsArticleText: Sendable {
    /// Elements whose opening tag, inner contents, and closing tag are dropped completely.
    private static let droppedContainers: Set<String> = [
        "script", "style", "picture", "svg", "iframe", "object", "head", "template", "noscript"
    ]

    /// Block-level and line-break elements that separate paragraphs.
    private static let blockElements: Set<String> = [
        "br", "hr", "p", "div", "li", "tr", "h1", "h2", "h3", "h4", "h5", "h6",
        "pre", "blockquote", "table", "ul", "ol", "section", "article", "header",
        "footer", "dt", "dd", "figcaption"
    ]

    /// Extracts sanitized plain-text paragraphs from a single raw string (plain text or HTML).
    public static func plainParagraphs(from raw: String) -> [String] {
        let withoutPrefix = stripIBMetadataPrefix(raw)
        guard !withoutPrefix.isEmpty else { return [] }

        let stripped = stripHTMLToLineSeparatedText(withoutPrefix)
        let decoded = decodeHTMLEntities(stripped)

        return decoded
            .split(whereSeparator: { $0.isNewline })
            .map { collapseHorizontalWhitespace(String($0)) }
            .filter { !$0.isEmpty }
    }

    /// Strips leading IB wire headline metadata blocks strictly of the form `{...}!`.
    private static func stripIBMetadataPrefix(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("{"), let close = text.firstIndex(of: "}") {
            let after = text.index(after: close)
            guard after < text.endIndex, text[after] == "!" else { break }
            text = String(text[text.index(after: after)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    /// Single-pass scanner that removes comments, drops active/media container elements with their bodies,
    /// converts block tags to newlines, and strips remaining HTML tags without corrupting plain `<` comparisons.
    private static func stripHTMLToLineSeparatedText(_ input: String) -> String {
        let chars = Array(input)
        let count = chars.count
        var out = ""
        out.reserveCapacity(count)

        var i = 0
        while i < count {
            if chars[i] != "<" {
                out.append(chars[i])
                i += 1
                continue
            }

            // HTML comment `<!-- ... -->` (or unclosed to end of input).
            if i + 3 < count,
               chars[i + 1] == "!",
               chars[i + 2] == "-",
               chars[i + 3] == "-" {
                var j = i + 4
                var closed = false
                while j + 2 < count {
                    if chars[j] == "-", chars[j + 1] == "-", chars[j + 2] == ">" {
                        i = j + 3
                        closed = true
                        break
                    }
                    j += 1
                }
                if !closed { break }
                continue
            }

            // Declaration / processing instruction (`<!DOCTYPE ...>`, `<?xml ...?>`).
            if i + 1 < count, chars[i + 1] == "!" || chars[i + 1] == "?" {
                if let end = findTagClose(in: chars, from: i + 2) {
                    i = end + 1
                    continue
                }
                break
            }

            // Check whether `<` starts an HTML tag (`<name...>` or `</name...>`).
            guard i + 1 < count else {
                out.append("<")
                break
            }
            var cursor = i + 1
            let isClosing = chars[cursor] == "/"
            if isClosing { cursor += 1 }
            guard cursor < count, isASCIILetter(chars[cursor]) else {
                // Plain `<` such as `EPS < 2.00`.
                out.append("<")
                i += 1
                continue
            }

            let nameStart = cursor
            while cursor < count, isTagNameChar(chars[cursor]) {
                cursor += 1
            }
            let tagName = String(chars[nameStart..<cursor]).lowercased()

            // A real tag must follow its name with whitespace, `/`, or `>`.
            guard cursor < count,
                  chars[cursor] == ">" || chars[cursor] == "/" || chars[cursor].isWhitespace else {
                out.append("<")
                i += 1
                continue
            }

            guard let tagEnd = findTagClose(in: chars, from: cursor) else {
                // Unclosed tag at end of input: drop it so broken markup cannot leak attributes or scripts.
                break
            }

            let isSelfClosing = tagEnd > i + 1 && chars[tagEnd - 1] == "/"

            if !isClosing, droppedContainers.contains(tagName) {
                if isSelfClosing {
                    i = tagEnd + 1
                } else {
                    i = skipPastClosingTag(named: tagName, in: chars, from: tagEnd + 1)
                }
                continue
            }

            if blockElements.contains(tagName) {
                out.append("\n")
            }
            i = tagEnd + 1
        }

        return out
    }

    private static func findTagClose(in chars: [Character], from start: Int) -> Int? {
        var i = start
        var quote: Character?
        while i < chars.count {
            let ch = chars[i]
            if let q = quote {
                if ch == q { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == ">" {
                return i
            }
            i += 1
        }
        return nil
    }

    /// Scans past the matching `</tagName>` (supporting nesting for containers like `<picture>` or `<svg>`).
    /// If unclosed, consumes through the end of input so raw script/style code is never surfaced.
    private static func skipPastClosingTag(named target: String, in chars: [Character], from start: Int) -> Int {
        let count = chars.count
        var i = start
        var depth = 1
        while i < count {
            if chars[i] != "<" {
                i += 1
                continue
            }
            var cursor = i + 1
            let isClosing = cursor < count && chars[cursor] == "/"
            if isClosing { cursor += 1 }
            let nameStart = cursor
            while cursor < count, isTagNameChar(chars[cursor]) {
                cursor += 1
            }
            if cursor > nameStart,
               cursor < count,
               chars[cursor] == ">" || chars[cursor] == "/" || chars[cursor].isWhitespace {
                let name = String(chars[nameStart..<cursor]).lowercased()
                if name == target, let end = findTagClose(in: chars, from: cursor) {
                    let selfClosing = end > i + 1 && chars[end - 1] == "/"
                    if isClosing {
                        depth -= 1
                        if depth == 0 {
                            return end + 1
                        }
                    } else if !selfClosing {
                        depth += 1
                    }
                    i = end + 1
                    continue
                }
            }
            i += 1
        }
        return count
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }
        let chars = Array(input)
        let count = chars.count
        var out = ""
        out.reserveCapacity(count)

        var i = 0
        while i < count {
            if chars[i] == "&" {
                var j = i + 1
                let maxEnd = min(count, i + 12)
                while j < maxEnd, chars[j] != ";", chars[j] != "&", !chars[j].isWhitespace {
                    j += 1
                }
                if j < maxEnd, chars[j] == ";", j > i + 1 {
                    let entity = String(chars[(i + 1)..<j])
                    if let decoded = decodeSingleEntity(entity) {
                        out.append(decoded)
                        i = j + 1
                        continue
                    }
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func decodeSingleEntity(_ entity: String) -> String? {
        if entity.hasPrefix("#") {
            let body = entity.dropFirst()
            let scalarValue: UInt32?
            if body.hasPrefix("x") || body.hasPrefix("X") {
                scalarValue = UInt32(body.dropFirst(), radix: 16)
            } else {
                scalarValue = UInt32(body, radix: 10)
            }
            guard let scalarValue, let scalar = UnicodeScalar(scalarValue) else { return nil }
            if scalarValue == 0xA0 { return " " }
            if scalarValue < 0x20 && scalarValue != 0x09 && scalarValue != 0x0A && scalarValue != 0x0D {
                return " "
            }
            return String(scalar)
        }
        switch entity.lowercased() {
        case "nbsp": return " "
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "amp": return "&"
        case "ndash": return "\u{2013}"
        case "mdash": return "\u{2014}"
        case "hellip": return "\u{2026}"
        case "lsquo": return "\u{2018}"
        case "rsquo": return "\u{2019}"
        case "ldquo": return "\u{201C}"
        case "rdquo": return "\u{201D}"
        case "bull": return "\u{2022}"
        case "middot": return "\u{00B7}"
        case "copy": return "\u{00A9}"
        case "reg": return "\u{00AE}"
        case "trade": return "\u{2122}"
        default: return nil
        }
    }

    private static func collapseHorizontalWhitespace(_ line: String) -> String {
        var out = ""
        out.reserveCapacity(line.count)
        var lastWasSpace = true
        for ch in line {
            if ch.isWhitespace {
                if !lastWasSpace {
                    out.append(" ")
                    lastWasSpace = true
                }
            } else {
                out.append(ch)
                lastWasSpace = false
            }
        }
        if out.last == " " {
            out.removeLast()
        }
        return out
    }

    private static func isASCIILetter(_ ch: Character) -> Bool {
        guard let ascii = ch.asciiValue else { return false }
        return (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122)
    }

    private static func isTagNameChar(_ ch: Character) -> Bool {
        guard let ascii = ch.asciiValue else { return false }
        return (ascii >= 65 && ascii <= 90)
            || (ascii >= 97 && ascii <= 122)
            || (ascii >= 48 && ascii <= 57)
            || ascii == 45
            || ascii == 58
    }
}
