import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// A191: what comes out of the bell stands there whole. Every text of Keel's own is laid out in the real tool bar, at every width.
@Suite("A191: every notice reads to its end")
@MainActor
struct EveryNoticeReadsToItsEndA191Tests {
    private nonisolated static let languages: [AppLanguageChoice] = [.english, .simplifiedChinese]
    private nonisolated static let widths: [CGFloat] = [960, 1000, 1280, 1440, 1728]

    /// Where a narrow window shows them without their last parts, and what stays says enough: each was read. Anything else has to fit whole.
    private nonisolated static let endsEarlier: Set<String> = [
        "alert boll", "alert lose", "alert oUp", "alerts more", "alerts without a line", "cancel", "cancel all", "close.fact.stoppedInPart",
        "closing.note.goesOn", "files", "filled", "filled in part", "log", "lost", "order answerLost", "order changed", "order endedUnseen",
        "order message", "order notWrittenDown", "order partsDiffer", "order placed", "order stopGone", "order without stop",
        "review.fact.closeStopped", "review.fact.closeStoppedFilled", "review.fact.errorExerciseHeld", "review.fact.errorExerciseShort",
        "review.fact.readOnly", "risk", "waits",
    ]

    /// The tool bar of a window that nobody sees.
    private func withBar(_ store: KeelStore, width: CGFloat, _ work: (ToolbarBarView) throws -> Void) rethrows {
        try GlassStage.withActiveStage {
            let size = NSSize(width: width, height: 76), window = GlassHiddenWindow(size: size, dark: true)
            defer { window.finish() }
            let ground = KeelFlippedView(frame: CGRect(origin: .zero, size: size))
            window.contentView = ground
            let controller = ToolbarController(store: store, theme: .default), bar = controller.toolbarView
            bar.sidebarWidth = 264
            bar.frame = CGRect(x: 0, y: 12, width: width, height: KeelMetrics.toolbarHeight)
            ground.addSubview(bar)
            bar.reloadFromStore()
            ground.layoutSubtreeIfNeeded()
            try work(bar)
        }
    }

    /// What is drawn for a notice in the room that the bar gives it.
    private func drawn(_ notice: Notice, in bar: ToolbarBarView) throws -> [DrawnText] {
        let capsule = bar.noticeCapsule
        capsule.show(notice, isAnimated: false)
        bar.needsLayout = true
        bar.layoutSubtreeIfNeeded()
        let stage = capsule.contentStageView
        let picture = try #require(stage.bitmapImageRepForCachingDisplay(in: stage.bounds))
        DrawnTextRecorder.start()
        stage.cacheDisplay(in: stage.bounds, to: picture)
        // The button is as wide as its word.
        return DrawnTextRecorder.stop().filter { $0.text != notice.actTitle }
    }

    /// Without what stands between the parts.
    private func letters(_ text: String) -> String { text.filter { $0.isLetter || $0.isNumber } }

    @Test("No text of Keel's own is cut, in any window, with the longest symbols, prices and names", arguments: languages)
    func nothingIsCut(language: AppLanguageChoice) async throws {
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        await store.market.settled()
        let every = try await EveryNotice.collected(from: store)

        // A text that nobody has laid out here would be found by the first person who cannot read it.
        let unknown = Localizer.allKeys(for: .english).filter { $0.hasPrefix("notice.") && !every.keys.contains($0) }.sorted()
        #expect(unknown.isEmpty, "add a sample to EveryNotice: \(unknown)")

        var table = ["place\torigin\twindow\tcapsule\tcut\ttitle\ttext\tshown"], cut: [String] = [], bareOrders: [String] = [], shortened: Set<String> = []
        for width in Self.widths {
            try withBar(store, width: width) { bar in
                for said in every.all {
                    let notice = said.notice, capsule = bar.noticeCapsule
                    let texts = try drawn(notice, in: bar), shown = texts.map(\.text).joined(separator: " / "), size = capsule.frame.width
                    #expect(size <= NoticeCapsuleView.widestInWideWindow + 0.5 && !capsule.frame.intersects(bar.searchField.frame), "\(said.place) \(width)")
                    // What has no room there is said by VoiceOver and by the tip.
                    #expect(capsule.toolTip == notice.spoken && capsule.accessibilityLabel() == notice.spoken, "\(said.place)")
                    let isCut = texts.isEmpty || texts.contains(where: \.isCutOff)
                    table.append("\(said.place)\t\(said.origin)\t\(Int(width))\t\(Int(size))\t\(isCut)\t\(notice.title)\t\(notice.text)\t\(shown)")
                    guard said.origin != .ibkr else { continue }
                    if isCut { cut.append("\(Int(width)) \(said.place): \(notice.spoken)") }
                    if said.place.hasPrefix("order placed") || said.place.hasPrefix("order changed"), !notice.text.isEmpty, letters(shown) == letters(notice.title) {
                        bareOrders.append("\(Int(width)) \(notice.spoken)")
                    }
                    if ![notice.title, notice.text].allSatisfy({ $0.isEmpty || letters(shown).contains(letters($0)) }) { shortened.insert(String(said.place.prefix { $0 != "," })) }
                }
            }
        }
        if let place = ProcessInfo.processInfo.environment["KEEL_NOTICE_TABLE"] {
            try (table + ["#\(shortened.sorted())"]).joined(separator: "\n").write(toFile: "\(place)-\(language.rawValue).tsv", atomically: true, encoding: .utf8)
        }
        let unexpected = shortened.subtracting(Self.endsEarlier).sorted()
        #expect(unexpected.isEmpty, "Its last part is left out somewhere: a shorter sentence, or into the list above once what stays says enough. \(unexpected)")
        #expect(cut.isEmpty, "\(cut.count) of \(every.all.count * Self.widths.count): \(cut.prefix(12).joined(separator: "\n"))")
        // An order whose prices find no room still says what kind of order it is.
        for said in every.all where said.place.hasPrefix("order placed") || said.place.hasPrefix("order changed") {
            #expect(said.notice.shorter?.isEmpty == false || said.notice.text.isEmpty || said.place.contains("combination"), "\(said.place)")
        }
        #expect(bareOrders.isEmpty, "only the head is left: \(bareOrders.prefix(6))")
        await store.shutdown()
    }

    /// A217: of an order that was sent or changed the narrow window names the contract and every price that was asked.
    @Test("Every kind of order says at 960 which contract it is and what was asked", arguments: languages)
    func ordersSayWhatWasAsked(language: AppLanguageChoice) async throws {
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        await store.market.settled()
        let every = try await EveryNotice.collected(from: store), option = try #require(try EveryNotice.option().option)
        // `1002.5 Put` or `1002.5 P`; in Chinese the right has one word.
        let rights = language == .english ? ["10025P"] : ["\u{770B}\u{8DCC}"]
        var told: [String: Int] = [:], silent: [String] = [], unnamed: [String] = []
        try withBar(store, width: 960) { bar in
            for said in every.all where ["order placed", "order changed"].contains(said.place.prefix { $0 != "," }) && !said.notice.text.isEmpty {
                let shown = letters(try drawn(said.notice, in: bar).map(\.text).joined())
                // In words, or in IBKR's abbreviations where the words have no room.
                let first = said.notice.text.components(separatedBy: " \u{00B7} ")[0]
                let asked = first + (said.place.contains("TRAIL LIMIT") ? said.notice.text.components(separatedBy: " \u{00B7} ")[1] : "")
                let figures = asked.matches(of: #/[0-9][0-9.,]*[0-9]/#).map { letters(String($0.output)) }
                let hasFigures = figures.allSatisfy(shown.contains)
                let says = hasFigures && shown.contains(letters(first)) ? "words" : hasFigures && !figures.isEmpty ? "abbreviations" : "nothing"
                told[says, default: 0] += 1
                if says == "nothing" { silent.append("\(said.place): \(shown)") }
                // Symbol, strike and right stay, whatever goes.
                guard said.notice.spoken.contains(option.strikeLabel) else { continue }
                let isWhole = shown.contains(EveryNotice.stock) && shown.contains(letters(option.strikeLabel)) && rights.contains { shown.contains($0) }
                if !isWhole { unnamed.append("\(said.place): \(shown)") }
            }
        }
        #expect(silent.isEmpty, "\(told): \(silent.joined(separator: "\n"))")
        #expect(unnamed.isEmpty, "\(unnamed.joined(separator: "\n"))")
        #expect(told.values.reduce(0, +) >= 100, "\(told)")
        await store.shutdown()
    }

    @Test("The notice about an alert that could not be saved, and three long ones, for the eye", .enabled(if: ProcessInfo.processInfo.environment["KEEL_GLASS_PICTURES"] != nil), arguments: languages, widths.filter { [960, 1440].contains($0) })
    func pictures(language: AppLanguageChoice, width: CGFloat) async throws {
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        await store.market.settled()
        let every = try await EveryNotice.collected(from: store)
        let notices = try ["alertwin.notSaved", "order placed, STP LMT", "cancel, unknownOne", "order without stop, cancelled, STP LMT", "risk, pin", "lost, attempt",
            "order changed, TRAIL MIT", "order changed, TRAIL LIMIT", "order changed, LIT", "order changed, STP LMT"].map { place in
            try #require(every.all.first { $0.place == place && ($0.place.hasPrefix("order") ? $0.notice.spoken.contains("1002.5") : true) }?.notice)
        }
        for dark in [true, false] {
            try GlassStage.withActiveStage {
                let size = NSSize(width: width, height: 60 * CGFloat(notices.count)), window = GlassHiddenWindow(size: size, dark: dark)
                defer { window.finish() }
                let ground = NoticeStageBackdropView(frame: CGRect(origin: .zero, size: size), style: .plain(theme: .default))
                window.contentView = ground
                let controllers = notices.map { _ in ToolbarController(store: store, theme: .default) }
                for (row, controller) in controllers.enumerated() {
                    let bar = controller.toolbarView
                    bar.sidebarWidth = 264
                    bar.frame = CGRect(x: 0, y: 4 + 60 * CGFloat(row), width: width, height: KeelMetrics.toolbarHeight)
                    ground.addSubview(bar)
                    bar.reloadFromStore()
                    bar.noticeCapsule.show(notices[row], isAnimated: false)
                    bar.needsLayout = true
                }
                ground.layoutSubtreeIfNeeded()
                GlassStage.pass(0.2)
                let shot = try #require(GlassCamera.photo(ground, scale: 2))
                try NoticeCapsuleGlassTests().saveCropIfRequested(
                    shot, crop: CGRect(x: width - 620, y: 0, width: 620, height: size.height),
                    name: "a191-\(Int(width))-\(dark ? "dark" : "light")-\(language.rawValue).png"
                )
            }
        }
        await store.shutdown()
    }
}
