import AppKit
import Darwin
import Foundation
import KeelStorage
import KeelUI
import KeelUpdate

/// Command-line options parsed by `KeelApp` (`--snapshot <folder>`, optional `--only <name>`,
/// and `--language <en or zh-Hans>` for the same screens in the other language).
public enum KeelCommandLineMode: Sendable, Equatable {
    case interactive
    case snapshot(outputDirectory: URL, filterNames: Set<String>?, language: AppLanguageChoice = .english)

    static let usage = "KeelApp --snapshot <folder> [--only <name> ...] [--language en|zh-Hans]"

    /// Why Keel does not open. The bare program of a build folder would open the files of the person who builds it, and once did.
    static func refusal(toOpenAs bundleIdentifier: String?) -> String? {
        bundleIdentifier == nil ? "Keel opens as an app, not as a bare program (docs/dev/hand/README.md). \(usage)" : nil
    }

    public static func parse(arguments: [String]) throws -> KeelCommandLineMode {
        var idx = 1
        var snapshotPath: String?
        var filterNames = Set<String>()
        var language = AppLanguageChoice.english

        while idx < arguments.count {
            let arg = arguments[idx]
            if arg == "--snapshot" {
                guard idx + 1 < arguments.count else {
                    throw NSError(
                        domain: "KeelAppCLI",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Missing <folder> argument after --snapshot"]
                    )
                }
                snapshotPath = arguments[idx + 1]
                idx += 2
            } else if arg == "--only" {
                guard idx + 1 < arguments.count else {
                    throw NSError(
                        domain: "KeelAppCLI",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Missing <name> argument after --only"]
                    )
                }
                // One name or several: everything up to the next option.
                idx += 1
                while idx < arguments.count, !arguments[idx].hasPrefix("-") {
                    filterNames.insert(arguments[idx])
                    idx += 1
                }
            } else if arg == "--language" {
                guard idx + 1 < arguments.count,
                      let choice = AppLanguageChoice(rawValue: arguments[idx + 1]) else {
                    throw NSError(
                        domain: "KeelAppCLI",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Missing or unknown language after --language"]
                    )
                }
                language = choice
                idx += 2
            } else if arg.hasPrefix("--"), arg != "--trouble", arg != UpdatePlaces.afterUpdateOption, !HangOnPurpose.isAsked(by: arg) {
                throw NSError(domain: "KeelAppCLI", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unknown option \(arg). \(usage)"])
            } else {
                // macOS adds words of its own, such as -NSDocumentRevisionsDebugMode YES. AppDelegate reads --trouble.
                idx += 1
            }
        }

        if let snapshotPath {
            let folderURL = URL(fileURLWithPath: snapshotPath, isDirectory: true)
            return .snapshot(
                outputDirectory: folderURL,
                filterNames: filterNames.isEmpty ? nil : filterNames,
                language: language
            )
        }
        return .interactive
    }
}

@MainActor
private func runKeelApplication() {
    let mode: KeelCommandLineMode
    do {
        mode = try KeelCommandLineMode.parse(arguments: CommandLine.arguments)
    } catch {
        FileHandle.standardError.write(Data("KeelApp CLI error: \(error.localizedDescription)\n".utf8))
        Darwin.exit(2)
    }

    switch mode {
    case .snapshot(let outputDirectory, let filterNames, let language):
        // Rule 15 & ANSWERS.md: `.prohibited` activation policy, zero windows, zero Dock icon, zero menu bar, zero focus steal.
        OffscreenRenderer.prepareHeadlessApplication()
        Task { @MainActor in
            do {
                let unknown = SnapshotHarness.unknownNames(in: filterNames)
                if !unknown.isEmpty {
                    FileHandle.standardError.write(Data("KeelApp: no picture is called \(unknown.joined(separator: ", "))\n".utf8))
                    Darwin.exit(2)
                }
                let records = try await SnapshotHarness.runAll(
                    outputDirectory: outputDirectory,
                    filterNames: filterNames,
                    language: language
                )
                FileHandle.standardOutput.write(
                    Data("Rendered \(records.count) snapshot pair(s) to \(outputDirectory.path)\n".utf8)
                )
                Darwin.exit(0)
            } catch {
                FileHandle.standardError.write(
                    Data("KeelApp snapshot failure: \(error)\n".utf8)
                )
                Darwin.exit(1)
            }
        }
        RunLoop.main.run()

    case .interactive:
        if let refusal = KeelCommandLineMode.refusal(toOpenAs: Bundle.main.bundleIdentifier) {
            FileHandle.standardError.write(Data("\(refusal)\n".utf8))
            Darwin.exit(2)
        }
        let log = AppLog(rootDirectory: AppDelegate.standardRootDirectory)
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.regular)
        let delegate = AppDelegate(isHeadless: false, log: log)
        app.delegate = delegate
        app.run()
    }
}

runKeelApplication()
