import AppKit
import Foundation
import Synchronization
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelCore

@Suite("KeelCore A11 — Final App Packaging, Layered Icon Pipeline, and Bundle Smoke Verification", .serialized)
struct BundlePackagingCheckTests {

    private struct CommandResult: Sendable {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private struct PackagingTestError: Error, CustomStringConvertible {
        let description: String
    }

    /// Repository root resolved from `#filePath` (`.../Tests/KeelCoreTests/BundlePackagingCheckTests.swift`).
    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Locates an already-compiled SwiftPM binary directory containing both `KeelApp` and `Keel_KeelCore.bundle`,
    /// building into an isolated scratch folder only if `KeelApp` was not yet compiled (never contending for `.build/.lock`).
    private static func resolvePrebuiltBinDirectory(scratchContainer: URL) async throws -> URL {
        let fm = FileManager.default
        let activeBinDir = Localizer.resourceBundle.bundleURL.deletingLastPathComponent()
        let candidateDirs = [
            activeBinDir,
            repoRootURL.appendingPathComponent(".build/debug", isDirectory: true),
            repoRootURL.appendingPathComponent(".build/arm64-apple-macosx/debug", isDirectory: true),
            repoRootURL.appendingPathComponent(".build/x86_64-apple-macosx/debug", isDirectory: true),
            repoRootURL.appendingPathComponent(".build/release", isDirectory: true),
            repoRootURL.appendingPathComponent(".build/arm64-apple-macosx/release", isDirectory: true),
            repoRootURL.appendingPathComponent(".build/x86_64-apple-macosx/release", isDirectory: true)
        ]

        for dir in candidateDirs {
            let exe = dir.appendingPathComponent("KeelApp", isDirectory: false)
            let resBundle = dir.appendingPathComponent("Keel_KeelCore.bundle", isDirectory: true)
            if fm.isExecutableFile(atPath: exe.path), fm.fileExists(atPath: resBundle.path) {
                return dir
            }
        }

        // Isolated fallback scratch build if a single-target test filter ran before `KeelApp` was compiled.
        let isolatedScratch = scratchContainer.appendingPathComponent("keel-isolated-build", isDirectory: true)
        let moduleCache = isolatedScratch.appendingPathComponent("module-cache", isDirectory: true)
        try fm.createDirectory(at: moduleCache, withIntermediateDirectories: true)

        var env = ProcessInfo.processInfo.environment
        env["CLANG_MODULE_CACHE_PATH"] = moduleCache.path
        env["SWIFTPM_MODULECACHE_OVERRIDE"] = moduleCache.path

        let buildRes = try await runCommand(
            executable: "/usr/bin/swift",
            arguments: [
                "build",
                "--disable-sandbox",
                "--jobs", "4",
                "--scratch-path", isolatedScratch.path,
                "--product", "KeelApp"
            ],
            currentDirectory: repoRootURL,
            environment: env,
            logDirectory: scratchContainer
        )
        guard buildRes.status == 0 else {
            throw PackagingTestError(
                description: "Isolated KeelApp build failed (\(buildRes.status)): \(buildRes.stderr)"
            )
        }

        let pathRes = try await runCommand(
            executable: "/usr/bin/swift",
            arguments: [
                "build",
                "--disable-sandbox",
                "--jobs", "4",
                "--scratch-path", isolatedScratch.path,
                "--show-bin-path"
            ],
            currentDirectory: repoRootURL,
            environment: env,
            logDirectory: scratchContainer
        )
        guard pathRes.status == 0 else {
            throw PackagingTestError(
                description: "Failed to query isolated bin path (\(pathRes.status)): \(pathRes.stderr)"
            )
        }
        let resolvedPath = pathRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(fileURLWithPath: resolvedPath, isDirectory: true)
    }

    /// Runs an external process non-blockingly (zero semaphores, zero `DispatchGroup.wait()`, zero pipe buffer deadlocks),
    /// terminating the child cleanly on cancellation or stall.
    private static func runCommand(
        executable: String,
        arguments: [String],
        currentDirectory: URL,
        environment: [String: String]? = nil,
        logDirectory: URL,
        stallTimeoutSeconds: Int = 120,
        progressDirectory: URL? = nil
    ) async throws -> CommandResult {
        let fm = FileManager.default
        let runId = UUID().uuidString
        let stdoutURL = logDirectory.appendingPathComponent("cmd-\(runId)-out.log")
        let stderrURL = logDirectory.appendingPathComponent("cmd-\(runId)-err.log")
        fm.createFile(atPath: stdoutURL.path, contents: nil)
        fm.createFile(atPath: stderrURL.path, contents: nil)

        let outHandle = try FileHandle(forWritingTo: stdoutURL)
        let errHandle = try FileHandle(forWritingTo: stderrURL)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        if let environment {
            process.environment = environment
        }
        process.standardOutput = outHandle
        process.standardError = errHandle

        let finished = Atomic<Bool>(false)
        process.terminationHandler = { _ in
            finished.store(true, ordering: .releasing)
        }

        defer {
            if process.isRunning {
                process.terminate()
            }
            try? outHandle.close()
            try? errHandle.close()
            try? fm.removeItem(at: stdoutURL)
            try? fm.removeItem(at: stderrURL)
        }

        try process.run()

        var seenPNGFiles = Set<String>()
        var lastProgressInstant = ContinuousClock.now

        try await withTaskCancellationHandler {
            while !finished.load(ordering: .acquiring) {
                try await Task.sleep(for: .milliseconds(75))

                if let progressDirectory {
                    let entries = (try? fm.contentsOfDirectory(atPath: progressDirectory.path)) ?? []
                    let pngEntries = entries.filter { $0.hasSuffix(".png") }
                    if pngEntries.count > seenPNGFiles.count {
                        for file in pngEntries where !seenPNGFiles.contains(file) {
                            let url = progressDirectory.appendingPathComponent(file)
                            if let header = try? Data(contentsOf: url, options: .mappedIfSafe), header.count >= 24 {
                                seenPNGFiles.insert(file)
                            }
                        }
                        lastProgressInstant = ContinuousClock.now
                    }
                }

                let elapsedWithoutProgress = lastProgressInstant.duration(to: ContinuousClock.now)
                if elapsedWithoutProgress > .seconds(stallTimeoutSeconds) {
                    process.terminate()
                    throw PackagingTestError(
                        description: "Command \(executable) \(arguments.joined(separator: " ")) stalled for \(stallTimeoutSeconds)s"
                    )
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }

        try? outHandle.close()
        try? errHandle.close()

        let stdoutData = (try? Data(contentsOf: stdoutURL)) ?? Data()
        let stderrData = (try? Data(contentsOf: stderrURL)) ?? Data()
        return CommandResult(
            status: process.terminationStatus,
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrData, as: UTF8.self)
        )
    }

    /// Reads big-endian `UInt32` at `offset` in `data`.
    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[data.startIndex + offset]) << 24
        let b1 = UInt32(data[data.startIndex + offset + 1]) << 16
        let b2 = UInt32(data[data.startIndex + offset + 2]) << 8
        let b3 = UInt32(data[data.startIndex + offset + 3])
        return b0 | b1 | b2 | b3
    }

    /// Parses PNG magic signature and `IHDR` pixel dimensions `(width, height)`.
    private static func parsePNGDimensions(from pngData: Data) throws -> (width: Int, height: Int) {
        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        guard pngData.count >= 24,
              pngData.prefix(8) == pngSignature,
              String(decoding: pngData.subdata(in: 12..<16), as: UTF8.self) == "IHDR" else {
            throw PackagingTestError(description: "Invalid PNG signature or missing IHDR header")
        }
        let width = Int(readUInt32BE(pngData, at: 16))
        let height = Int(readUInt32BE(pngData, at: 20))
        return (width, height)
    }

    /// Four channels one after the other, each in the run lengths of ICNS, unpack to a square picture.
    private static func argbDimensions(of packed: Data) throws -> (width: Int, height: Int) {
        var (count, at) = (0, packed.startIndex)
        while at < packed.endIndex {
            let control = Int(packed[at])
            count += control < 0x80 ? control + 1 : control - 0x80 + 3
            at += control < 0x80 ? control + 2 : 2
        }
        let side = Int(Double(count / 4).squareRoot())
        guard at == packed.endIndex, side * side * 4 == count else { throw PackagingTestError(description: "Broken ARGB picture") }
        return (side, side)
    }

    /// Parses an Apple `.icns` container and returns its `OSType -> (width, height)` slot map (PNG, and ARGB for the two smallest).
    private static func inspectICNSFile(at url: URL) throws -> [String: (width: Int, height: Int)] {
        let data = try Data(contentsOf: url)
        guard data.count >= 16,
              String(decoding: data.subdata(in: 0..<4), as: UTF8.self) == "icns" else {
            throw PackagingTestError(description: "\(url.lastPathComponent) lacks 'icns' magic header")
        }
        let declaredTotal = Int(readUInt32BE(data, at: 4))
        #expect(declaredTotal == data.count)

        var cursor = 8
        var hasTOC = false
        var slotDimensions: [String: (width: Int, height: Int)] = [:]

        while cursor + 8 <= data.count {
            let chunkType = String(decoding: data.subdata(in: cursor..<(cursor + 4)), as: UTF8.self)
            let chunkLength = Int(readUInt32BE(data, at: cursor + 4))
            guard chunkLength >= 8, cursor + chunkLength <= data.count else {
                throw PackagingTestError(description: "Malformed ICNS chunk \(chunkType) in \(url.lastPathComponent)")
            }
            if chunkType == "TOC " {
                hasTOC = true
            } else {
                let payload = data.subdata(in: (cursor + 8)..<(cursor + chunkLength))
                slotDimensions[chunkType] = payload.starts(with: Data("ARGB".utf8))
                    ? try argbDimensions(of: payload.dropFirst(4)) : try parsePNGDimensions(from: payload)
            }
            cursor += chunkLength
        }

        #expect(cursor == data.count)
        #expect(hasTOC)
        return slotDimensions
    }

    @Test("Sources/KeelApp/Resources/Info.plist declares macOS 27 metadata, high-DPI, 7 localizations, the icon, and zero xib/storyboard keys")
    func infoPlistTemplateMetadataAndSevenLanguages() throws {
        let plistURL = Self.repoRootURL.appendingPathComponent("Sources/KeelApp/Resources/Info.plist")
        let plistData = try Data(contentsOf: plistURL)
        let rawPlist = try PropertyListSerialization.propertyList(from: plistData, options: [], format: nil)
        let plist = try #require(rawPlist as? [String: Any])

        #expect(plist["CFBundleIdentifier"] as? String == "app.nevorix.keel")
        #expect(plist["CFBundleName"] as? String == "Keel")
        #expect(plist["CFBundleDisplayName"] as? String == "Keel")
        #expect(plist["CFBundleExecutable"] as? String == "KeelApp")
        #expect(plist["CFBundlePackageType"] as? String == "APPL")
        #expect(plist["CFBundleShortVersionString"] as? String == "0.0.10")
        #expect(plist["CFBundleVersion"] as? String == "1")
        #expect(plist["LSMinimumSystemVersion"] as? String == "27.0")
        #expect(plist["NSHighResolutionCapable"] as? Bool == true)
        #expect(plist["NSPrincipalClass"] as? String == "NSApplication")
        #expect(plist["CFBundleDevelopmentRegion"] as? String == "en")

        // Rule 16: both languages declared in CFBundleLocalizations.
        let localizations = try #require(plist["CFBundleLocalizations"] as? [String])
        let expectedLanguages = SupportedLanguage.allCases.map(\.rawValue)
        #expect(localizations == expectedLanguages)
        #expect(localizations == ["en", "zh-Hans"])

        // A86: the icon of Assets.car by its name, the .icns beside it, and none of the keys of iOS, which macOS does not read.
        #expect(plist["CFBundleIconFile"] as? String == "AppIcon")
        #expect(plist["CFBundleIconName"] as? String == "AppIcon")
        #expect(plist["CFBundleIcons"] == nil)

        // Local network permission description (GATEWAY-FACTS.md §Settings and connection).
        let localNetDesc = try #require(plist["NSLocalNetworkUsageDescription"] as? String)
        #expect(!localNetDesc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        // Rule 14 & LIQUID-GLASS-RULES.md §17: programmatic AppKit only, native macOS 27 Liquid Glass.
        #expect(plist["NSMainStoryboardFile"] == nil)
        #expect(plist["NSMainNibFile"] == nil)
        #expect(plist["UIDesignRequiresCompatibility"] == nil)
    }

    @Test("scripts/build-icons.py writes both looks as .icns with every size and the margin of a macOS icon, and a document of Icon Composer")
    func buildIconsPipelineProducesMultiSlotIcnsAndLayeredIconBundle() async throws {
        let tempDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a11-icons-test")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let outResources = tempDir.appendingPathComponent("Resources", isDirectory: true)
        let result = try await Self.runCommand(
            executable: "/usr/bin/python3",
            arguments: [
                Self.repoRootURL.appendingPathComponent("scripts/build-icons.py").path,
                "--source-dir", Self.repoRootURL.appendingPathComponent("design/icon").path,
                "--output-dir", outResources.path,
                "--document-dir", tempDir.path
            ],
            currentDirectory: Self.repoRootURL,
            logDirectory: tempDir
        )
        #expect(result.status == 0, "build-icons.py failed: \(result.stderr)")

        let expectedSlots: [String: Int] = [
            // As PNG (icp4, icp5) macOS draws these two as coloured noise for an app and a volume.
            "ic04": 16,
            "ic11": 32,
            "ic05": 32,
            "ic12": 64,
            "ic07": 128,
            "ic13": 256,
            "ic08": 256,
            "ic14": 512,
            "ic09": 512,
            "ic10": 1024
        ]

        for icnsName in ["AppIcon.icns", "AppIconDark.icns"] {
            let icnsURL = outResources.appendingPathComponent(icnsName)
            let slots = try Self.inspectICNSFile(at: icnsURL)
            #expect(slots.count == expectedSlots.count)
            for (slotCode, px) in expectedSlots {
                let dims = try #require(slots[slotCode], "Missing \(slotCode) in \(icnsName)")
                #expect(dims.width == px && dims.height == px)
            }
        }

        // The two looks: the same tile in the same place, light and dark.
        let light = try #require(NSImage(contentsOf: outResources.appendingPathComponent("AppIcon.icns")))
        let dark = try #require(NSImage(contentsOf: outResources.appendingPathComponent("AppIconDark.icns")))
        for icon in [light, dark] {
            #expect(try Self.tile(of: icon) == Self.tileOfMacOS)
        }
        #expect(try Self.ground(of: light) > 0.9)
        #expect(try Self.ground(of: dark) < 0.2)

        // The document of Icon Composer: one finished picture for each appearance, without any effect of the system.
        let document = tempDir.appendingPathComponent("AppIcon.icon", isDirectory: true)
        let manifestData = try Data(contentsOf: document.appendingPathComponent("icon.json"))
        let manifest = try #require(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        let group = try #require((manifest["groups"] as? [[String: Any]])?.first)
        #expect(group["specular"] as? Bool == false)
        let layers = try #require(group["layers"] as? [[String: Any]])
        #expect(layers.count == 1)
        #expect(layers[0]["glass"] as? Bool == false)
        let pictures = try #require(layers[0]["image-name-specializations"] as? [[String: String]])
        #expect(pictures.map { $0["appearance"] } == [nil, "dark", "tinted"])
        // The default icon is the white one, in the dark appearance as well: that is the one in Notification Center (the owner, 2026-12-24).
        #expect(pictures.map { $0["value"] } == ["light.png", "light.png", "dark.png"])
        for name in ["light.png", "dark.png"] {
            let dims = try Self.parsePNGDimensions(from: Data(contentsOf: document.appendingPathComponent("Assets/\(name)")))
            #expect(dims.width == 1024 && dims.height == 1024)
        }

        // The pictures of the About window, and nothing that no one reads.
        for png512 in ["icon-dark-512.png", "icon-light-512.png"] {
            let data = try Data(contentsOf: outResources.appendingPathComponent(png512))
            let dims = try Self.parsePNGDimensions(from: data)
            #expect(dims.width == 512 && dims.height == 512)
        }
        #expect(
            try Set(FileManager.default.contentsOfDirectory(atPath: outResources.path))
                == ["AppIcon.icns", "AppIconDark.icns", "icon-dark-512.png", "icon-light-512.png"]
        )
    }

    /// The tile of a macOS icon on a canvas of 1024: 824 wide with a margin of 100 on every side.
    private static let tileOfMacOS = CGRect(x: 100, y: 100, width: 824, height: 824)

    private static func drawn(_ icon: NSImage) throws -> NSBitmapImageRep {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
        return rep
    }

    /// Where the tile lies, without its soft shadow, measured through the middle.
    private static func tile(of icon: NSImage) throws -> CGRect {
        let rep = try drawn(icon)
        let across = (0..<1024).filter { (rep.colorAt(x: $0, y: 512)?.alphaComponent ?? 0) > 0.5 }
        let down = (0..<1024).filter { (rep.colorAt(x: 512, y: $0)?.alphaComponent ?? 0) > 0.5 }
        let (left, right) = try (#require(across.first), #require(across.last))
        let (top, bottom) = try (#require(down.first), #require(down.last))
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    /// How bright the ground is beside the candles, 0 to 1.
    private static func ground(of icon: NSImage) throws -> CGFloat {
        try #require(drawn(icon).colorAt(x: 340, y: 240)?.usingColorSpace(.sRGB)).brightnessComponent
    }

    /// The compiled icon of the app at `appURL`: both appearances, and what macOS draws from it.
    private static func checkCompiledIcon(of appURL: URL, logDirectory: URL) async throws {
        let info = try await runCommand(
            executable: "/usr/bin/xcrun",
            arguments: ["assetutil", "--info", appURL.appendingPathComponent("Contents/Resources/Assets.car").path],
            currentDirectory: repoRootURL,
            logDirectory: logDirectory
        )
        #expect(info.status == 0, "assetutil failed: \(info.stderr)")
        let entries = try #require(JSONSerialization.jsonObject(with: Data(info.stdout.utf8)) as? [[String: Any]])
        let icons = entries.filter { $0["AssetType"] as? String == "IconImageStack" && $0["Name"] as? String == "AppIcon" }
        #expect(Set(icons.compactMap { $0["Appearance"] as? String }).isSuperset(of: ["NSAppearanceNameAqua", "NSAppearanceNameDarkAqua"]))
        let pictures = entries.filter { $0["AssetType"] as? String == "Image" }.compactMap { $0["Name"] as? String }
        #expect(Set(pictures) == ["AppIcon_Assets/light", "AppIcon_Assets/dark"])
        let drawnByMacOS = NSWorkspace.shared.icon(forFile: appURL.path)
        #expect(try tile(of: drawnByMacOS) == tileOfMacOS)
        #expect(try ground(of: drawnByMacOS) > 0.9)
    }

    /// Takes an app out of the list macOS keeps by the id. Whatever was started stands in it, and of several with one id macOS takes any for
    /// the icon of a notice: a copy that was built for a check must not lend its picture to the Keel of the person.
    private static func forget(_ appURL: URL, logDirectory: URL) async throws {
        let services = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        _ = try await runCommand(executable: services, arguments: ["-u", appURL.path], currentDirectory: repoRootURL, logDirectory: logDirectory)
        let known = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: "app.nevorix.keel").map(\.standardizedFileURL.path)
        #expect(!known.contains(appURL.standardizedFileURL.path))
    }

    @Test("The packaged app holds the icon compiled for both appearances, and macOS draws the white one with the margin of a macOS icon")
    func packagedAppHoldsTheCompiledIcon() async throws {
        let tempDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a86-icon")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let appURL = tempDir.appendingPathComponent("Keel.app", isDirectory: true)
        let made = try await Self.runCommand(
            executable: "/bin/zsh",
            arguments: [
                Self.repoRootURL.appendingPathComponent("scripts/make-app.sh").path,
                "--bin-dir", Self.resolvePrebuiltBinDirectory(scratchContainer: tempDir).path,
                "--output", appURL.path
            ],
            currentDirectory: Self.repoRootURL,
            logDirectory: tempDir
        )
        #expect(made.status == 0, "make-app.sh failed: \(made.stderr)")

        // An id of its own, so that macOS never takes this copy for the Keel of the person.
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        let plist = try String(contentsOf: plistURL, encoding: .utf8)
        try plist.replacingOccurrences(of: ">app.nevorix.keel<", with: ">app.nevorix.keel.probe<").write(to: plistURL, atomically: true, encoding: .utf8)
        try await Self.checkCompiledIcon(of: appURL, logDirectory: tempDir)
    }

    @Test("scripts/make-app.sh builds ad-hoc signed build/Keel.app with the .lproj catalogs of both languages and renders every registered snapshot cleanly")
    func makeAppBuildsSignedSelfContainedBundleAndRendersCumulativeSnapshotSuite() async throws {
        let fm = FileManager.default
        let tempDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a11-bundle-smoke")
        defer { try? fm.removeItem(at: tempDir) }

        let prebuiltBinDir = try await Self.resolvePrebuiltBinDirectory(scratchContainer: tempDir)
        let appURL = Self.repoRootURL.appendingPathComponent("build/Keel.app", isDirectory: true)

        // 1. Assemble and ad-hoc sign build/Keel.app via scripts/make-app.sh.
        let makeRes = try await Self.runCommand(
            executable: "/bin/zsh",
            arguments: [
                Self.repoRootURL.appendingPathComponent("scripts/make-app.sh").path,
                "--bin-dir", prebuiltBinDir.path,
                "--output", appURL.path
            ],
            currentDirectory: Self.repoRootURL,
            logDirectory: tempDir
        )
        #expect(makeRes.status == 0, "make-app.sh failed: \(makeRes.stderr)")

        // 2. Verify strict deep ad-hoc code signature.
        let signRes = try await Self.runCommand(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path],
            currentDirectory: Self.repoRootURL,
            logDirectory: tempDir
        )
        #expect(signRes.status == 0, "codesign verification failed: \(signRes.stderr)")

        // 3. Verify Contents/ structure, Info.plist, Keel_KeelCore.bundle, the .lproj catalogs, and icon resources.
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSBinaryURL = contentsURL.appendingPathComponent("MacOS/KeelApp", isDirectory: false)
        let resourcesURL = contentsURL.appendingPathComponent("Resources", isDirectory: true)

        #expect(fm.isExecutableFile(atPath: macOSBinaryURL.path))
        let pkgInfo = try String(contentsOf: contentsURL.appendingPathComponent("PkgInfo"), encoding: .utf8)
        #expect(pkgInfo == "APPL????")

        let sourcePlistData = try Data(contentsOf: Self.repoRootURL.appendingPathComponent("Sources/KeelApp/Resources/Info.plist"))
        let bundledPlistData = try Data(contentsOf: contentsURL.appendingPathComponent("Info.plist"))
        #expect(bundledPlistData == sourcePlistData)

        #expect(fm.fileExists(atPath: resourcesURL.appendingPathComponent("Keel_KeelCore.bundle").path))

        // A63: the ten sounds, as they stand in the sources, and no other file.
        let bundle = try #require(Bundle(url: resourcesURL.appendingPathComponent("Keel_KeelCore.bundle")))
        let sounds = try #require(bundle.url(forResource: "Sounds", withExtension: nil))
        #expect(try Set(fm.contentsOfDirectory(atPath: sounds.path)) == Set(KeelSoundCue.allCases.map { "\($0.rawValue).caf" }))
        for cue in KeelSoundCue.allCases {
            let source = Self.repoRootURL.appendingPathComponent("Sources/KeelCore/Sounds/\(cue.rawValue).caf")
            #expect(try Data(contentsOf: sounds.appendingPathComponent("\(cue.rawValue).caf")) == Data(contentsOf: source), "\(cue)")
        }

        let languageFolders = try fm.subpathsOfDirectory(atPath: resourcesURL.path).filter { $0.hasSuffix(".lproj") }
        #expect(Set(languageFolders.map { ($0 as NSString).lastPathComponent.lowercased() }) == ["en.lproj", "zh-hans.lproj"])

        let expectedEnglishCount = Localizer.allKeys(for: .english).count
        for lang in SupportedLanguage.allCases {
            let stringsURL = resourcesURL
                .appendingPathComponent("\(lang.rawValue).lproj", isDirectory: true)
                .appendingPathComponent("Localizable.strings", isDirectory: false)
            #expect(fm.fileExists(atPath: stringsURL.path), "Missing \(lang.rawValue).lproj/Localizable.strings")
            let data = try Data(contentsOf: stringsURL)
            let rawDict = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            let dict = try #require(rawDict as? [String: String])
            #expect(dict.count == expectedEnglishCount)
        }

        for requiredResource in [
            "Assets.car",
            "AppIcon.icns",
            "AppIconDark.icns",
            "icon-dark-512.png",
            "icon-light-512.png"
        ] {
            #expect(
                fm.fileExists(atPath: resourcesURL.appendingPathComponent(requiredResource).path),
                "Missing bundled icon resource \(requiredResource)"
            )
        }

        // 4. Parse docs/dev/snapshots.tsv (confirming A11\t- registration and collecting all registered screens).
        let snapshotsTSVURL = Self.repoRootURL.appendingPathComponent("docs/dev/snapshots.tsv")
        let tsvText = try String(contentsOf: snapshotsTSVURL, encoding: .utf8)
        var hasA11Entry = false
        var expectedScreenNames: [String] = []
        for rawLine in tsvText.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix("#") { continue }
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 2 else { continue }
            let milestone = String(cols[0]).trimmingCharacters(in: .whitespaces)
            let screen = String(cols[1]).trimmingCharacters(in: .whitespaces)
            if milestone == "A11" && screen == "-" {
                hasA11Entry = true
            }
            if screen != "-" && !screen.isEmpty {
                expectedScreenNames.append(screen)
            }
        }
        #expect(hasA11Entry, "Expected A11\\t- registration in docs/dev/snapshots.tsv")
        #expect(!expectedScreenNames.isEmpty)

        // 5. Execute build/Keel.app/Contents/MacOS/KeelApp --snapshot <tmp> end-to-end across all registered screens (Rules 14-16):
        // four processes at the same time, because one alone draws for four to seven minutes. The complete check (docs/dev/tests.py)
        // names a folder of its own and looks at the same pictures afterwards.
        let snapshotsOutURL = ProcessInfo.processInfo.environment["KEEL_PICTURES_FOLDER"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? tempDir.appendingPathComponent("snapshots", isDirectory: true)
        let folders = (1...4).map { snapshotsOutURL.appendingPathComponent("part-\($0)", isDirectory: true) }
        try await withThrowingTaskGroup(of: CommandResult.self) { group in
            for (index, folder) in folders.enumerated() {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let names = stride(from: index, to: expectedScreenNames.count, by: folders.count).map { expectedScreenNames[$0] }
                group.addTask {
                    try await Self.runCommand(
                        executable: macOSBinaryURL.path,
                        arguments: ["--snapshot", folder.path] + names.flatMap { ["--only", $0] },
                        currentDirectory: Self.repoRootURL,
                        logDirectory: tempDir,
                        // One picture shows all thirty cards: half a minute without a new file on a quiet Mac, far more on a busy one.
                        stallTimeoutSeconds: 400,
                        progressDirectory: folder
                    )
                }
            }
            for try await drawn in group {
                #expect(drawn.status == 0, "Keel.app --snapshot exited with \(drawn.status): \(drawn.stderr)")
            }
        }
        try await Self.forget(appURL, logDirectory: tempDir)

        for (index, screenName) in expectedScreenNames.enumerated() {
            let folder = folders[index % folders.count]
            let lightURL = folder.appendingPathComponent("\(screenName)-light.png")
            let darkURL = folder.appendingPathComponent("\(screenName)-dark.png")
            #expect(fm.fileExists(atPath: lightURL.path), "Missing \(screenName)-light.png from Keel.app --snapshot")
            #expect(fm.fileExists(atPath: darkURL.path), "Missing \(screenName)-dark.png from Keel.app --snapshot")

            let lightData = try Data(contentsOf: lightURL)
            let darkData = try Data(contentsOf: darkURL)
            let lightDims = try Self.parsePNGDimensions(from: lightData)
            let darkDims = try Self.parsePNGDimensions(from: darkData)
            #expect(lightDims.width >= 600 && lightDims.height >= 400)
            #expect(darkDims.width == lightDims.width && darkDims.height == lightDims.height)
            #expect(lightData != darkData, "Light and Dark snapshots for \(screenName) must differ")
        }
    }
}
