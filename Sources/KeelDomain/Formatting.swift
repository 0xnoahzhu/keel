import Foundation

/// Locale-independent tabular US number, currency, percentage, compact, volume, and time formatters using Unicode minus (`U+2212`).
public enum KeelFormat: Sendable {
    /// True typographic minus sign (`U+2212`, `"−"`), never ASCII hyphen-minus (`U+002D`).
    public static let minusSign = "\u{2212}"
    /// Explicit positive sign (`"+"`).
    public static let plusSign = "+"
    /// Em dash (`U+2014`, `"—"`) shown when a numeric figure is `nil`, `NaN`, or infinite.
    public static let emDash = "\u{2014}"

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// Formats a floating-point number with US thousands separators, `decimals` fraction digits, `U+2212` for negatives, and no negative zero.
    public static func decimal(_ value: Double?, decimals: Int = 2) -> String {
        formatFixed(value, decimals: decimals, positivePrefix: "", symbolPrefix: "")
    }

    /// Alias for `decimal(_:decimals:)` matching mockup `fmt.n`.
    public static func number(_ value: Double?, decimals: Int = 2) -> String {
        decimal(value, decimals: decimals)
    }

    /// Formats a whole integer with US thousands separators and `U+2212` for negatives.
    public static func integer(_ value: Int?) -> String {
        guard let value else { return emDash }
        if value == 0 { return "0" }
        let magnitudeDigits: String
        if value == Int.min {
            magnitudeDigits = String(UInt(bitPattern: value))
        } else {
            magnitudeDigits = String(abs(value))
        }
        let sign = value < 0 ? minusSign : ""
        return sign + groupIntegerDigits(magnitudeDigits)
    }

    /// Formats a signed number (`+` for positive, `U+2212` for negative, unsigned when rounded value is zero).
    public static func signed(_ value: Double?, decimals: Int = 2) -> String {
        formatFixed(value, decimals: decimals, positivePrefix: plusSign, symbolPrefix: "")
    }

    /// An exact number with at least and at most so many digits after the point: a fraction of a share is `0.0371`, a price `9.80`.
    public static func exact(_ value: Decimal, digits: ClosedRange<Int>, signed isSigned: Bool = false) -> String {
        guard !value.isNaN else { return emDash }
        var magnitude = abs(value), rounded = Decimal()
        NSDecimalRound(&rounded, &magnitude, digits.upperBound, .plain)
        let parts = NSDecimalString(&rounded, posixLocale).split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let fraction = parts.count > 1 ? parts[1] : ""
        let shown = fraction + String(repeating: "0", count: max(0, digits.lowerBound - fraction.count))
        let sign = rounded.isZero ? "" : value < 0 ? minusSign : isSigned ? plusSign : ""
        return sign + groupIntegerDigits(parts.first ?? "0") + (shown.isEmpty ? "" : ".\(shown)")
    }

    /// Exact money, to the cent.
    public static func money(_ value: Decimal, signed isSigned: Bool = false) -> String {
        exact(value, digits: 2...2, signed: isSigned)
    }

    /// Formats a percentage value (`+3.34%`, `−2.14%`, `0.00%`), with optional unsigned positive mode.
    public static func percent(_ value: Double?, decimals: Int = 2, signed isSigned: Bool = true) -> String {
        guard let value, value.isFinite else { return emDash }
        let formatted = formatFixed(
            value,
            decimals: decimals,
            positivePrefix: isSigned ? plusSign : "",
            symbolPrefix: ""
        )
        return formatted + "%"
    }

    /// Formats a US dollar amount (`$1,234.50`, `−$237,296`, `+$412.60`), suppressing negative zero (`$0.00`).
    public static func usd(_ value: Double?, decimals: Int = 2, signed isSigned: Bool = false) -> String {
        formatFixed(
            value,
            decimals: decimals,
            positivePrefix: isSigned ? plusSign : "",
            symbolPrefix: "$"
        )
    }

    /// Formats a compact number (`950`, `1.2k`, `−12.5k`, `3.4M`, `1.5B`) matching `DATA-KIT` `fmt.k`.
    public static func compact(_ value: Double?) -> String {
        guard let value, value.isFinite else { return emDash }
        let magnitude = abs(value)
        // The limits are where the smaller unit would be written as 1000: from 100 on there are no decimals.
        if magnitude >= 999.5e6 {
            let sign = value < 0 ? minusSign : ""
            return sign + cutCompactScaled(magnitude / 1e9) + "B"
        }
        if magnitude >= 999_500 {
            let sign = value < 0 ? minusSign : ""
            return sign + cutCompactScaled(magnitude / 1e6) + "M"
        }
        if magnitude >= 999.5 {
            let sign = value < 0 ? minusSign : ""
            return sign + cutCompactScaled(magnitude / 1e3) + "k"
        }
        let roundedInt = Int(magnitude.rounded(.toNearestOrAwayFromZero))
        if roundedInt == 0 {
            return "0"
        }
        let sign = value < 0 ? minusSign : ""
        return sign + String(roundedInt)
    }

    /// Formats trading volume (`800`, `53.2K`, `182.40M`, `1.25B`) matching `DATA-KIT` `fmt.vol`.
    public static func volume(_ value: Double?) -> String {
        guard let value, value.isFinite else { return emDash }
        let magnitude = abs(value)
        // The limits are where the smaller unit would be written as 1000.
        if magnitude >= 999_995_000 {
            let sign = value < 0 ? minusSign : ""
            return sign + roundMagnitudeDigits(magnitude / 1e9, decimals: 2).formatted + "B"
        }
        if magnitude >= 999_950 {
            let sign = value < 0 ? minusSign : ""
            return sign + roundMagnitudeDigits(magnitude / 1e6, decimals: 2).formatted + "M"
        }
        if magnitude >= 999.5 {
            let sign = value < 0 ? minusSign : ""
            return sign + roundMagnitudeDigits(magnitude / 1e3, decimals: 1).formatted + "K"
        }
        let roundedInt = Int(magnitude.rounded(.toNearestOrAwayFromZero))
        if roundedInt == 0 {
            return "0"
        }
        let sign = value < 0 ? minusSign : ""
        return sign + String(roundedInt)
    }

    /// Integer overload of `volume(_:)`.
    public static func volume(_ value: Int?) -> String {
        guard let value else { return emDash }
        return volume(Double(value))
    }

    /// Formats leverage ratios (`1.97×`).
    public static func leverage(_ value: Double?, decimals: Int = 2) -> String {
        guard let value, value.isFinite else { return emDash }
        return decimal(value, decimals: decimals) + "\u{00D7}"
    }

    /// Formats a minute-of-day in US 12-hour clock (`832` -> `"1:52 PM"`, `0` -> `"12:00 AM"`), with optional seconds.
    public static func timeOfDay(minute: Int, second: Int? = nil) -> String {
        let wrapped = ((minute % 1_440) + 1_440) % 1_440
        let hour24 = wrapped / 60
        let minutePart = wrapped % 60
        let hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12)
        let meridiem = hour24 < 12 ? "AM" : "PM"
        let minuteString = minutePart < 10 ? "0\(minutePart)" : "\(minutePart)"
        if let second {
            let clampedSec = ((second % 60) + 60) % 60
            let secondString = clampedSec < 10 ? "0\(clampedSec)" : "\(clampedSec)"
            return "\(hour12):\(minuteString):\(secondString) \(meridiem)"
        }
        return "\(hour12):\(minuteString) \(meridiem)"
    }

    /// Converts typographic minus signs and dashes (`U+2212`, en-dash `U+2013`, em-dash `U+2014`) into ASCII `"-"` for numeric user-input parsing (`keel-ui.js` `KU.clean`).
    public static func normalizeMinus(_ text: String) -> String {
        text
            .replacingOccurrences(of: minusSign, with: "-")
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: emDash, with: "-")
    }

    // MARK: - Internal deterministic decimal & grouping helpers

    private static func formatFixed(
        _ value: Double?,
        decimals: Int,
        positivePrefix: String,
        symbolPrefix: String
    ) -> String {
        guard let value, value.isFinite else { return emDash }
        let clampedDecimals = max(0, min(12, decimals))
        let rounded = roundMagnitudeDigits(abs(value), decimals: clampedDecimals)
        let sign: String
        if rounded.isZero {
            sign = ""
        } else if value < 0 {
            sign = minusSign
        } else {
            sign = positivePrefix
        }
        return sign + symbolPrefix + rounded.grouped
    }

    private static func cutCompactScaled(_ scaled: Double) -> String {
        let decimals = scaled >= 100.0 ? 0 : 1
        let raw = roundMagnitudeDigits(scaled, decimals: decimals).formatted
        if raw.hasSuffix(".0") {
            return String(raw.dropLast(2))
        }
        return raw
    }

    private static func roundMagnitudeDigits(
        _ magnitude: Double,
        decimals: Int
    ) -> (isZero: Bool, formatted: String, grouped: String) {
        if let quick = roundedDigits(of: magnitude, decimals: decimals) { return quick }
        if var source = Decimal(string: String(magnitude), locale: posixLocale), !source.isNaN {
            var rounded = Decimal()
            NSDecimalRound(&rounded, &source, decimals, .plain)
            let raw = NSDecimalString(&rounded, posixLocale)
            if !raw.contains("E") && !raw.contains("e") {
                return splitAndPadDigits(raw, decimals: decimals, isZeroHint: rounded == .zero)
            }
        }
        let fallback = String(format: "%.*f", decimals, magnitude)
        return splitAndPadDigits(fallback, decimals: decimals, isZeroHint: nil)
    }

    /// The same out of the digits that Swift writes, without a `Decimal`: a table of a hundred columns writes thousands of figures a
    /// second (A123). `nil` for what is written with an exponent.
    private static func roundedDigits(of magnitude: Double, decimals: Int) -> (isZero: Bool, formatted: String, grouped: String)? {
        let zero = UInt8(ascii: "0"), nine = UInt8(ascii: "9")
        let written = Array(String(magnitude).utf8)
        guard let point = written.firstIndex(of: UInt8(ascii: ".")) else { return nil }
        var digits: [UInt8] = []
        digits.reserveCapacity(point + decimals + 1)
        var roundsUp = false
        for (place, digit) in written.enumerated() where place != point {
            guard digit >= zero, digit <= nine else { return nil }
            if place <= point + decimals { digits.append(digit) }
            if place == point + decimals + 1 { roundsUp = digit >= UInt8(ascii: "5") }
        }
        var whole = point
        while digits.count < whole + decimals { digits.append(zero) }
        if roundsUp {
            var place = digits.count - 1
            while place >= 0, digits[place] == nine {
                digits[place] = zero
                place -= 1
            }
            if place >= 0 {
                digits[place] += 1
            } else {
                digits.insert(UInt8(ascii: "1"), at: 0)
                whole += 1
            }
        }
        var plain: [UInt8] = [], grouped: [UInt8] = []
        plain.reserveCapacity(digits.count + 1)
        grouped.reserveCapacity(digits.count + 1 + whole / 3)
        for (place, digit) in digits.enumerated() {
            if place == whole {
                plain.append(UInt8(ascii: "."))
                grouped.append(UInt8(ascii: "."))
            } else if place > 0, place < whole, (whole - place).isMultiple(of: 3) {
                grouped.append(UInt8(ascii: ","))
            }
            plain.append(digit)
            grouped.append(digit)
        }
        return (digits.allSatisfy { $0 == zero }, String(decoding: plain, as: UTF8.self), String(decoding: grouped, as: UTF8.self))
    }

    private static func splitAndPadDigits(
        _ plainDecimalString: String,
        decimals: Int,
        isZeroHint: Bool?
    ) -> (isZero: Bool, formatted: String, grouped: String) {
        let parts = plainDecimalString.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let intDigits = parts.first.map(String.init) ?? "0"
        var fracDigits = parts.count > 1 ? String(parts[1]) : ""

        if decimals == 0 {
            fracDigits = ""
        } else if fracDigits.count < decimals {
            fracDigits += String(repeating: "0", count: decimals - fracDigits.count)
        } else if fracDigits.count > decimals {
            fracDigits = String(fracDigits.prefix(decimals))
        }

        let isZero = isZeroHint ?? (intDigits.allSatisfy({ $0 == "0" }) && fracDigits.allSatisfy({ $0 == "0" }))
        let groupedInt = groupIntegerDigits(intDigits)
        if decimals == 0 {
            return (isZero, intDigits, groupedInt)
        }
        return (isZero, "\(intDigits).\(fracDigits)", "\(groupedInt).\(fracDigits)")
    }

    private static func groupIntegerDigits(_ digits: String) -> String {
        guard digits.count > 3 else { return digits }
        let chars = Array(digits)
        var result: [Character] = []
        result.reserveCapacity(chars.count + (chars.count - 1) / 3)
        for (index, ch) in chars.enumerated() {
            if index > 0 && (chars.count - index).isMultiple(of: 3) {
                result.append(",")
            }
            result.append(ch)
        }
        return String(result)
    }
}
