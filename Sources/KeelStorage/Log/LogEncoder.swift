import Foundation
import KeelDomain

/// A line that waits for its turn, with everything that was true when it was handed over.
struct LogWaiting: Sendable {
    var number: Int
    var time: Date
    /// Seconds since the start of the run.
    var seconds: Double
    /// Keel's own time, when it is not that of the Mac.
    var keelTime: Date?
    var broker: LogBroker
    var kind: LogKind
    var event: String
    var fields: LogFields
}

/// Dates in the time of New York, without a formatter: a line needs two of them.
struct NewYorkTime: Sendable {
    /// The clocks change at a full hour, so one offset is good for the hour it was asked in.
    private var hour = Int.min
    private var offset = 0
    private var namedDay = Int.min
    private var dayName = ""

    private mutating func parts(of date: Date) -> (day: Int, millisecond: Int) {
        let limited = min(max(date.timeIntervalSince1970, -62_000_000_000), 250_000_000_000)
        let milliseconds = Int((limited * 1_000).rounded(.down))
        let nowHour = milliseconds.flooredQuotient(3_600_000)
        if nowHour != hour {
            hour = nowHour
            offset = TradeDate.easternTimeZone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(nowHour) * 3_600))
        }
        let local = milliseconds + offset * 1_000
        let day = local.flooredQuotient(86_400_000)
        return (day, local - day * 86_400_000)
    }

    /// `2026-12-23`
    mutating func day(of date: Date) -> String {
        name(ofDay: parts(of: date).day)
    }

    /// The day `days` before the day with this name, which is one of ours.
    static func day(_ name: String, minus days: Int) -> String? {
        TradeDate(yyyymmdd: name.replacing("-", with: ""))?.addingCalendarDays(-days).isoDateString
    }

    /// `2026-12-23T09:31:02.123-05:00`
    mutating func text(of date: Date) -> String {
        let (day, millisecond) = parts(of: date)
        var text = name(ofDay: day)
        text.reserveCapacity(29)
        text += "T"
        Self.append(millisecond / 3_600_000, 2, to: &text)
        text += ":"
        Self.append(millisecond / 60_000 % 60, 2, to: &text)
        text += ":"
        Self.append(millisecond / 1_000 % 60, 2, to: &text)
        text += "."
        Self.append(millisecond % 1_000, 3, to: &text)
        text += offset < 0 ? "-" : "+"
        Self.append(abs(offset) / 3_600, 2, to: &text)
        text += ":"
        Self.append(abs(offset) / 60 % 60, 2, to: &text)
        return text
    }

    private mutating func name(ofDay day: Int) -> String {
        if day != namedDay {
            namedDay = day
            dayName = TradeDate(year: 1970, month: 1, day: 1).addingCalendarDays(day).isoDateString
        }
        return dayName
    }

    private static func append(_ number: Int, _ width: Int, to text: inout String) {
        let digits = String(number)
        for _ in digits.count..<max(width, digits.count) { text += "0" }
        text += digits
    }
}

extension Int {
    fileprivate func flooredQuotient(_ divisor: Int) -> Int {
        let quotient = self / divisor
        return self % divisor < 0 ? quotient - 1 : quotient
    }
}

/// Writes lines as JSON into a buffer. Nothing reaches the buffer that did not go through the cleaner.
struct LogEncoder {
    /// A longer text is cut off: one line must not fill the file.
    static let longestText = 16_384

    let run: String
    let cleaner: LogCleaner
    var newYork = NewYorkTime()

    mutating func append(_ line: LogWaiting, to buffer: inout [UInt8]) {
        buffer += "{\"time\":\"".utf8
        buffer += newYork.text(of: line.time).utf8
        buffer += "\",\"run\":\"".utf8
        buffer += run.utf8
        buffer += "\",\"n\":".utf8
        buffer += String(line.number).utf8
        buffer += ",\"up\":".utf8
        buffer += String((line.seconds * 1_000).rounded() / 1_000).utf8
        buffer += ",\"broker\":\"".utf8
        buffer += line.broker.rawValue.utf8
        buffer += "\",\"kind\":\"".utf8
        buffer += line.kind.rawValue.utf8
        buffer += "\",\"event\":".utf8
        appendText(line.event, to: &buffer)
        if let keelTime = line.keelTime {
            buffer += ",\"keel\":\"".utf8
            buffer += newYork.text(of: keelTime).utf8
            buffer += "\"".utf8
        }
        if !line.fields.isEmpty {
            buffer += ",\"fields\":".utf8
            append(line.fields, in: line.kind, to: &buffer)
        }
        buffer += "}\n".utf8
    }

    private mutating func append(_ fields: LogFields, in kind: LogKind, to buffer: inout [UInt8]) {
        buffer.append(0x7B)
        var isFirst = true
        for field in fields {
            if !isFirst { buffer.append(0x2C) }
            isFirst = false
            appendText(field.key, to: &buffer)
            buffer.append(0x3A)
            let rule = cleaner.rule(for: field.key, in: kind)
            let value = rule == .written
                ? field.value : cleaner.replacement(for: field.value, key: field.key, rule: rule) ?? field.value
            append(value, in: kind, to: &buffer)
        }
        buffer.append(0x7D)
    }

    private mutating func append(_ value: LogValue, in kind: LogKind, to buffer: inout [UInt8]) {
        switch value {
        case .text(let text):
            appendText(text, to: &buffer)
        case .integer(let integer):
            buffer += String(integer).utf8
        case .number(let number):
            // JSON has no word for these.
            if number.isFinite { buffer += String(number).utf8 } else { appendText(String(number), to: &buffer) }
        case .flag(let flag):
            buffer += (flag ? "true" : "false").utf8
        case .time(let date):
            buffer.append(0x22)
            buffer += newYork.text(of: date).utf8
            buffer.append(0x22)
        case .list(let list):
            buffer.append(0x5B)
            for (index, value) in list.enumerated() {
                if index > 0 { buffer.append(0x2C) }
                append(value, in: kind, to: &buffer)
            }
            buffer.append(0x5D)
        case .fields(let fields):
            append(fields, in: kind, to: &buffer)
        case .bytes(let bytes):
            appendText(cleaner.cleaned(bytes), to: &buffer)
        }
    }

    private func appendText(_ text: String, to buffer: inout [UInt8]) {
        // Cleaned first, cut afterwards: the cut could go through the middle of an account number.
        let cleaned = cleaner.cleaned(text)
        buffer.append(0x22)
        var written = 0
        for byte in cleaned.utf8 {
            // A character of several bytes is not cut in two.
            if written >= Self.longestText, byte & 0xC0 != 0x80 {
                buffer += "\u{2026} (\(cleaned.utf8.count) bytes)".utf8
                break
            }
            written += 1
            switch byte {
            case 0x22: buffer += [0x5C, 0x22]
            case 0x5C: buffer += [0x5C, 0x5C]
            case 0x0A: buffer += [0x5C, 0x6E]
            case 0x0D: buffer += [0x5C, 0x72]
            case 0x09: buffer += [0x5C, 0x74]
            case 0..<0x20, 0x7F: buffer += String(format: "\\u%04x", Int(byte)).utf8
            default: buffer.append(byte)
            }
        }
        buffer.append(0x22)
    }
}
