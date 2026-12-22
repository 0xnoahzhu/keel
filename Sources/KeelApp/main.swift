import AppKit
import Darwin
import Foundation
import KeelUI

/// Command-line options parsed by `KeelApp` (`--snapshot <folder>` and optional `--only <name>`).
public enum KeelCommandLineMode: Sendable, Equatable {
    case interactive
    case snapshot(outputDirectory: URL, filterNames: Set<String>?)

    public static func parse(arguments: [String]) throws -> KeelCommandLineMode {
        var idx = 1
        var snapshotPath: String?
        var filterNames = Set<String>()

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
                filterNames.insert(arguments[idx + 1])
                idx += 2
            } else {
                idx += 1
            }
        }

        if let snapshotPath {
            let folderURL = URL(fileURLWithPath: snapshotPath, isDirectory: true)
            return .snapshot(
                outputDirectory: folderURL,
                filterNames: filterNames.isEmpty ? nil : filterNames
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
    case .snapshot(let outputDirectory, let filterNames):
        // Rule 15 & ANSWERS.md: `.prohibited` activation policy, zero windows, zero Dock icon, zero menu bar, zero focus steal.
        OffscreenRenderer.prepareHeadlessApplication()
        Task { @MainActor in
            do {
                let records = try await SnapshotHarness.runAll(
                    outputDirectory: outputDirectory,
                    filterNames: filterNames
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
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.regular)
        let delegate = AppDelegate(isHeadless: false)
        app.delegate = delegate
        app.run()
    }
}

runKeelApplication()
