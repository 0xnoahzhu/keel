import Foundation
import KeelDomain

// MARK: - The Preview Panel in the User's Language

/// Writes the texts of the preview panel anew in the user's language.
///
/// The builders of the eleven kinds write English. Every text they make goes through here once, so a kind that says
/// something new needs only its key in the two catalogs (`peek.fact.*`), as the domain's explanations do.
struct PeekWording: Sendable {
    let phrases: TradingPhrases

    init(localizer: Localizer, now: Date) {
        phrases = TradingPhrases(localizer: localizer, now: now)
    }

    func text(_ english: String) -> String {
        phrases.line(english)
    }

    // MARK: Parts of the Panel

    func payload(_ english: PeekKindPayload) -> PeekKindPayload {
        var panel = english
        panel.accessibilityLabel = text(panel.accessibilityLabel)
        panel.titleBar.title = text(panel.titleBar.title)
        panel.titleBar.openTooltip = text(panel.titleBar.openTooltip)
        panel.head = head(panel.head)
        panel.stage = stage(panel.stage)
        panel.optionTimeLeftStrip = panel.optionTimeLeftStrip.map { strip in
            var strip = strip
            strip.label = text(strip.label)
            strip.valueText = text(strip.valueText)
            strip.noteText = text(strip.noteText)
            strip.accessibilityLabel = text(strip.accessibilityLabel)
            strip.tooltip = text(strip.tooltip)
            return strip
        }
        panel.overviewFacts = panel.overviewFacts.map(fact)
        panel.severalTable = panel.severalTable.map { table in
            var table = table
            table.symbolHeaderTitle = text(table.symbolHeaderTitle)
            table.rows = table.rows.map { row in
                var row = row
                row.symbolText = text(row.symbolText)
                return row
            }
            return table
        }
        panel.bookTab = panel.bookTab.map(book)
        panel.newsItems = panel.newsItems.map { item in
            var item = item
            item.tagText = item.mentionsSymbol ? item.tagText : phrases.localizer.string("peek.news.marketTag")
            return item
        }
        panel.newsSourceCaption = panel.newsSourceCaption.map(text)
        panel.detailGroups = panel.detailGroups.map(detailGroup)
        panel.commandBar = commandBar(panel.commandBar)
        panel.footer.text = text(panel.footer.text)
        return panel
    }

    func head(_ english: PeekHeadViewModel) -> PeekHeadViewModel {
        var head = english
        head.eyebrowBold = text(head.eyebrowBold)
        if !head.isMutedAName { head.eyebrowMuted = text(head.eyebrowMuted) }
        head.answerValue = text(head.answerValue)
        if !head.isSentenceWorded { head.sentence = text(head.sentence) }
        head.quoteColumn = head.quoteColumn.map { column in
            var column = column
            column.sessionTooltip = text(column.sessionTooltip)
            return column
        }
        return head
    }

    /// Translates calendar/weekday parts of chart x-axis labels already formatted in `localizer.clock`,
    /// without re-converting their clock times as New York times (`A162`).
    private func localizedClockAxisLabel(_ label: String) -> String {
        guard phrases.localizer.language == .simplifiedChinese else { return label }
        if let first = label.first, first.isNumber {
            return label
        }
        if label.count >= 5 {
            let idx3 = label.index(label.startIndex, offsetBy: 3)
            if label[idx3] == " " {
                let prefix = label[..<idx3]
                let rest = label[label.index(after: idx3)...]
                if rest.first?.isNumber == true {
                    let zhDay: String? = switch prefix {
                    case "Sun": "\u{5468}\u{65E5}"
                    case "Mon": "\u{5468}\u{4E00}"
                    case "Tue": "\u{5468}\u{4E8C}"
                    case "Wed": "\u{5468}\u{4E09}"
                    case "Thu": "\u{5468}\u{56DB}"
                    case "Fri": "\u{5468}\u{4E94}"
                    case "Sat": "\u{5468}\u{516D}"
                    default: nil
                    }
                    if let zhDay { return "\(zhDay) \(rest)" }
                }
            }
        }
        return text(label)
    }

    func stage(_ english: PeekStageViewModel) -> PeekStageViewModel {
        var stage = english
        stage.sessionHeaders = stage.sessionHeaders.map { mark in
            var mark = mark
            mark.label = text(mark.label)
            mark.tooltip = text(mark.tooltip)
            return mark
        }
        stage.xLabels = stage.xLabels.map { mark in
            var mark = mark
            if stage.hasClockFormattedXLabels {
                mark.label = localizedClockAxisLabel(mark.label)
            } else {
                mark.label = text(mark.label)
            }
            return mark
        }
        stage.rail = stage.rail.map { entry in
            var entry = entry
            entry.label = text(entry.label)
            entry.priceText = text(entry.priceText)
            entry.line2 = text(entry.line2)
            entry.line3 = entry.line3.map(text)
            return entry
        }
        stage.markers = stage.markers.map { marker in
            var marker = marker
            marker.label = text(marker.label)
            return marker
        }
        stage.verticalLines = stage.verticalLines.map { line in
            var line = line
            line.label = text(line.label)
            return line
        }
        stage.cancelledSpanMarks = stage.cancelledSpanMarks.map { marks in
            var marks = marks
            marks.startTooltip = text(marks.startTooltip)
            return marks
        }
        return stage
    }

    func fact(_ english: PeekFactRowViewModel) -> PeekFactRowViewModel {
        var fact = english
        fact.label = text(fact.label)
        fact.tooltip = fact.tooltip.map(text)
        guard !fact.isValueWorded else { return fact }
        switch fact.kind {
        case .text(let value, let tone, let colorRole, let note, let mark):
            fact.kind = .text(
                value: text(value), tone: tone, colorRole: colorRole, note: note.map(text), mark: mark.map(text)
            )
        case .range(let low, let high, let dot, let tick):
            fact.kind = .range(lowText: text(low), highText: text(high), dotPercent: dot, tickPercent: tick)
        case .meter(let value, let fill):
            fact.kind = .meter(valueText: text(value), fillPercent: fill)
        case .chip(let label, let tone, let iconName):
            fact.kind = .chip(text: text(label), tone: tone, iconName: iconName)
        case .twoLine(let value, let subtitle, let tone, let colorRole):
            fact.kind = .twoLine(value: text(value), subtitle: text(subtitle), tone: tone, colorRole: colorRole)
        case .sentence(let words, let tone):
            fact.kind = .sentence(text: text(words), tone: tone)
        }
        return fact
    }

    func detailGroup(_ english: PeekDetailGroupViewModel) -> PeekDetailGroupViewModel {
        guard english.dilutedCost == nil else { return english }
        var group = english
        group.title = text(group.title)
        group.trailingNote = group.trailingNote.map(text)
        group.rows = group.rows.map(fact)
        group.coverageBar = group.coverageBar.map { bar in
            var bar = bar
            bar.nowTooltip = bar.nowTooltip.map(text)
            bar.segments = bar.segments.map { segment in
                var segment = segment
                segment.tooltip = text(segment.tooltip)
                return segment
            }
            bar.ticks = bar.ticks.map { tick in
                var tick = tick
                if !phrases.localizer.clock.isDefault,
                   let domainTick = bar.domainBar?.ticks.first(where: { abs($0.position * 100.0 - tick.leftPercent) < 0.25 }) {
                    let instant = domainTick.instant ?? phrases.segmentInstant(
                        bar.domainBar?.tradeDate ?? phrases.today,
                        minute: domainTick.minuteOfDay,
                        label: domainTick.label
                    )
                    tick.label = phrases.localizer.clock.tick(
                        of: instant,
                        showWeekday: domainTick.weekday != nil,
                        weekday: phrases.localizer.shortWeekday
                    )
                } else {
                    tick.label = text(tick.label)
                }
                return tick
            }
            return bar
        }
        return group
    }

    private func book(_ english: PeekBookTabViewModel) -> PeekBookTabViewModel {
        var book = english
        book.sourceCaption = text(book.sourceCaption)
        book.note = book.note.map { phrases.localizer.bookNote($0, explained: text) }
        book.spreadSummary = text(book.spreadSummary)
        book.prints = book.prints.map { print in
            var print = print
            print.sideAtText = text(print.sideAtText)
            return print
        }
        return book
    }

    /// The titles are already in the user's language: the panel names each command by what it does.
    func commandBar(_ english: PeekCommandBarViewModel) -> PeekCommandBarViewModel {
        var bar = english
        bar.buttons = bar.buttons.map { button in
            var button = button
            button.tooltip = text(button.tooltip)
            button.disabledReason = button.disabledReason.map(text)
            return button
        }
        bar.moreItems = bar.moreItems.map { item in
            var item = item
            item.disabledReason = item.disabledReason.map(text)
            return item
        }
        return bar
    }
}

// MARK: - Texts Without Their Number

extension PeekKindPayload {
    /// The same panel without half-empty texts: as long as a number is missing, the row says `—` and nothing is written around it.
    func withoutHalfEmptyTexts() -> PeekKindPayload {
        var panel = self
        panel.titleBar.openTooltip = Self.complete(panel.titleBar.openTooltip) ?? ""
        panel.stage.rail = panel.stage.rail.map { entry in
            var entry = entry
            entry.line2 = Self.completeParts(entry.line2)
            entry.line3 = entry.line3.flatMap(Self.complete)
            return entry
        }
        panel.optionTimeLeftStrip = panel.optionTimeLeftStrip.map { strip in
            var strip = strip
            strip.noteText = Self.completeParts(strip.noteText)
            strip.tooltip = Self.complete(strip.tooltip) ?? ""
            return strip
        }
        panel.overviewFacts = panel.overviewFacts.compactMap(Self.complete)
        panel.detailGroups = panel.detailGroups.map { group in
            var group = group
            group.trailingNote = group.trailingNote.flatMap(Self.complete)
            group.rows = group.rows.compactMap(Self.complete)
            return group
        }
        panel.commandBar.buttons = panel.commandBar.buttons.map { button in
            var button = button
            button.tooltip = Self.complete(button.tooltip) ?? ""
            return button
        }
        if Self.complete(panel.footer.text) == nil {
            panel.footer = PeekFooterViewModel(isVisible: false, text: "")
        }
        return panel
    }

    private static func complete(_ text: String) -> String? {
        text.contains(KeelFormat.emDash) ? nil : text
    }

    /// The parts of `a · b · c` that have their number.
    private static func completeParts(_ text: String) -> String {
        text.components(separatedBy: " \u{00B7} ").compactMap(complete).joined(separator: " \u{00B7} ")
    }

    /// `—` instead of `— × —` or `— of a usual day`. A value that has some of its numbers stays.
    private static func value(_ text: String) -> String {
        complete(text) == nil && !text.contains(where: \.isNumber) ? KeelFormat.emDash : text
    }

    private static func complete(_ row: PeekFactRowViewModel) -> PeekFactRowViewModel? {
        var row = row
        row.tooltip = row.tooltip.flatMap(complete)
        // A dash in somebody's own words is punctuation, and no number that is missing (`A108`).
        guard !row.isValueWorded else { return row }
        switch row.kind {
        case .text(let words, let tone, let colorRole, let note, let mark):
            row.kind = .text(value: value(words), tone: tone, colorRole: colorRole, note: note.flatMap(complete), mark: mark)
        case .sentence(let words, _):
            guard complete(words) != nil else { return nil }
        case .twoLine(let words, let subtitle, let tone, let colorRole):
            row.kind = .twoLine(value: value(words), subtitle: completeParts(subtitle), tone: tone, colorRole: colorRole)
        case .range, .meter, .chip:
            break
        }
        return row
    }
}
