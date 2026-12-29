import Foundation
import Testing
@testable import KeelUpdate
import KeelUpdateRehearsalKit

/// Independent reader of Apple's `.DS_Store` (Bud1 Buddy Allocator + DSDB B-tree) and tests of the release helper scripts (`A222`).
@Suite("A222: disk image .DS_Store layout and GitHub release checks")
struct DiskImageLayoutA222Tests {
    private static var repoRoot: URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: - Independent .DS_Store Reader

    private enum DSStoreValue: Equatable {
        case long(UInt32)
        case shor(UInt32)
        case bool(Bool)
        case type(String)
        case blob(Data)
        case ustr(String)
    }

    private struct DSStoreRecord: Equatable {
        let filename: String
        let structureID: String
        let value: DSStoreValue
    }

    private struct DSStoreReader {
        let data: Data

        private func u8(_ offset: Int) throws -> UInt8 {
            guard offset >= 0, offset < data.count else { throw UpdateRefusal("unexpected end of .DS_Store") }
            return data[data.startIndex + offset]
        }

        private func u16(_ offset: Int) throws -> UInt16 {
            guard offset >= 0, offset + 2 <= data.count else { throw UpdateRefusal("unexpected end of .DS_Store") }
            return UInt16(data[data.startIndex + offset]) << 8 | UInt16(data[data.startIndex + offset + 1])
        }

        private func u32(_ offset: Int) throws -> UInt32 {
            guard offset >= 0, offset + 4 <= data.count else { throw UpdateRefusal("unexpected end of .DS_Store") }
            return UInt32(data[data.startIndex + offset]) << 24
                | UInt32(data[data.startIndex + offset + 1]) << 16
                | UInt32(data[data.startIndex + offset + 2]) << 8
                | UInt32(data[data.startIndex + offset + 3])
        }

        private func slice(_ offset: Int, _ count: Int) throws -> Data {
            guard offset >= 0, count >= 0, offset + count <= data.count else { throw UpdateRefusal("slice out of bounds") }
            return data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + count))
        }

        private func ascii(_ offset: Int, _ count: Int) throws -> String {
            let bytes = try slice(offset, count)
            guard let text = String(data: bytes, encoding: .ascii) else { throw UpdateRefusal("non-ASCII fourcc") }
            return text
        }

        /// Parses the Buddy Allocator, validates the full 2^31 buddy space partition, and walks the DSDB B-tree.
        func readAll() throws -> (records: [DSStoreRecord], pageSize: UInt32, nodeCount: UInt32, internalLevels: UInt32) {
            guard try u32(0) == 1 else { throw UpdateRefusal("missing alignment word 1") }
            guard try ascii(4, 4) == "Bud1" else { throw UpdateRefusal("missing Bud1 magic") }
            let rootOffset = Int(try u32(8))
            let rootSize = Int(try u32(12))
            let rootOffset2 = Int(try u32(16))
            guard rootOffset == rootOffset2, rootSize > 0 else { throw UpdateRefusal("mismatched root offsets") }

            // Root allocator block starts at file offset 4 + rootOffset.
            var cursor = 4 + rootOffset
            let rootEnd = cursor + rootSize
            let blockCount = Int(try u32(cursor)); cursor += 4
            let unknown = try u32(cursor); cursor += 4
            guard blockCount > 0, unknown == 0 else { throw UpdateRefusal("invalid allocator root header") }

            var blocks: [(offset: UInt64, size: UInt64)] = []
            for _ in 0..<blockCount {
                let addr = try u32(cursor); cursor += 4
                let exp = addr & 0x1F
                let size = UInt64(1) << exp
                let off = UInt64(addr & ~UInt32(0x1F))
                guard exp >= 5, off % size == 0 else { throw UpdateRefusal("misaligned buddy block") }
                blocks.append((off, size))
            }
            let paddedEntries = ((blockCount + 255) / 256) * 256
            cursor += (paddedEntries - blockCount) * 4

            // Table of contents.
            let tocCount = Int(try u32(cursor)); cursor += 4
            var toc: [String: Int] = [:]
            for _ in 0..<tocCount {
                let nameLen = Int(try u8(cursor)); cursor += 1
                let name = try ascii(cursor, nameLen); cursor += nameLen
                let blockNum = Int(try u32(cursor)); cursor += 4
                toc[name] = blockNum
            }

            // Free lists: 32 lists covering exponents 0..31. Together with the 32-byte Bud1 header and all allocated blocks,
            // they must partition [0, 2^31) with zero overlap and zero gaps.
            var spans: [(start: UInt64, end: UInt64)] = [(0, 32)]
            for block in blocks {
                spans.append((block.offset, block.offset + block.size))
            }
            for exp in 0..<32 {
                let count = Int(try u32(cursor)); cursor += 4
                let size = UInt64(1) << exp
                for _ in 0..<count {
                    let off = UInt64(try u32(cursor)); cursor += 4
                    guard off % size == 0 else { throw UpdateRefusal("misaligned free block") }
                    spans.append((off, off + size))
                }
            }
            guard cursor == rootEnd else { throw UpdateRefusal("rootSize does not match allocator root content") }

            spans.sort { $0.start < $1.start }
            var expectedStart: UInt64 = 0
            for span in spans {
                guard span.start == expectedStart else { throw UpdateRefusal("buddy space gap or overlap at \(span.start) vs \(expectedStart)") }
                expectedStart = span.end
            }
            guard expectedStart == (UInt64(1) << 31) else { throw UpdateRefusal("buddy space does not cover 2^31") }

            // DSDB superblock.
            guard let dsdbBlockNum = toc["DSDB"], dsdbBlockNum < blocks.count else { throw UpdateRefusal("missing DSDB TOC entry") }
            let dsdbOffset = 4 + Int(blocks[dsdbBlockNum].offset)
            let rootNodeBlock = Int(try u32(dsdbOffset))
            let internalLevels = try u32(dsdbOffset + 4)
            let recordCount = try u32(dsdbOffset + 8)
            let nodeCount = try u32(dsdbOffset + 12)
            let pageSize = try u32(dsdbOffset + 16)

            var records: [DSStoreRecord] = []
            try walkNode(blockNumber: rootNodeBlock, blocks: blocks, into: &records)
            guard UInt32(records.count) == recordCount else { throw UpdateRefusal("record count mismatch") }

            // Verify strict B-tree sort order: case-insensitive filename, then ASCII structureID.
            for (first, second) in zip(records, records.dropFirst()) {
                let left = (first.filename.lowercased(), first.structureID)
                let right = (second.filename.lowercased(), second.structureID)
                guard left < right else { throw UpdateRefusal("B-tree records out of order: \(left) >= \(right)") }
            }
            return (records, pageSize, nodeCount, internalLevels)
        }

        private func walkNode(blockNumber: Int, blocks: [(offset: UInt64, size: UInt64)], into out: inout [DSStoreRecord]) throws {
            guard blockNumber >= 0, blockNumber < blocks.count else { throw UpdateRefusal("invalid B-tree node block") }
            let start = 4 + Int(blocks[blockNumber].offset)
            let limit = start + Int(blocks[blockNumber].size)
            var cursor = start
            let nextPointer = Int(try u32(cursor)); cursor += 4
            let count = Int(try u32(cursor)); cursor += 4
            for _ in 0..<count {
                if nextPointer != 0 {
                    let child = Int(try u32(cursor)); cursor += 4
                    try walkNode(blockNumber: child, blocks: blocks, into: &out)
                }
                let charCount = Int(try u32(cursor)); cursor += 4
                let nameBytes = try slice(cursor, charCount * 2); cursor += charCount * 2
                guard let filename = String(data: nameBytes, encoding: .utf16BigEndian) else { throw UpdateRefusal("invalid UTF-16BE filename") }
                let structureID = try ascii(cursor, 4); cursor += 4
                let dataType = try ascii(cursor, 4); cursor += 4
                let value: DSStoreValue
                switch dataType {
                case "long":
                    value = .long(try u32(cursor)); cursor += 4
                case "shor":
                    value = .shor(try u32(cursor)); cursor += 4
                case "bool":
                    value = .bool((try u8(cursor)) != 0); cursor += 1
                case "type":
                    value = .type(try ascii(cursor, 4)); cursor += 4
                case "blob":
                    let len = Int(try u32(cursor)); cursor += 4
                    value = .blob(try slice(cursor, len)); cursor += len
                case "ustr":
                    let chars = Int(try u32(cursor)); cursor += 4
                    let textBytes = try slice(cursor, chars * 2); cursor += chars * 2
                    guard let text = String(data: textBytes, encoding: .utf16BigEndian) else { throw UpdateRefusal("invalid UTF-16BE ustr") }
                    value = .ustr(text)
                default:
                    throw UpdateRefusal("unknown DS_Store data type \(dataType)")
                }
                guard cursor <= limit else { throw UpdateRefusal("B-tree record exceeds block size") }
                out.append(DSStoreRecord(filename: filename, structureID: structureID, value: value))
            }
            if nextPointer != 0 {
                try walkNode(blockNumber: nextPointer, blocks: blocks, into: &out)
            }
        }
    }

    @Test("scripts/make-ds-store.py writes a valid Buddy Allocator and B-tree with all Finder layout records")
    func makeDSStoreRoundTripWithIndependentReader() throws {
        let test = try TestFolder()
        let dsStoreURL = test.url.appending(path: ".DS_Store")
        try InventedApp.run("/usr/bin/python3", [
            Self.repoRoot.appending(path: "scripts/make-ds-store.py").path(percentEncoded: false),
            dsStoreURL.path(percentEncoded: false)
        ])

        let data = try Data(contentsOf: dsStoreURL)
        let parsed = try DSStoreReader(data: data).readAll()
        #expect(parsed.pageSize == 4096)
        #expect(parsed.nodeCount == 1)
        #expect(parsed.internalLevels == 0)

        let keys = parsed.records.map { "\($0.filename):\($0.structureID)" }
        #expect(keys == [
            ".:bwsp",
            ".:fwi0",
            ".:icvl",
            ".:icvp",
            ".:vSrn",
            "Applications:Iloc",
            "Keel.app:Iloc"
        ])

        let byKey = Dictionary(uniqueKeysWithValues: parsed.records.map { ("\($0.filename):\($0.structureID)", $0.value) })
        #expect(byKey[".:vSrn"] == .long(1))
        #expect(byKey[".:icvl"] == .type("icnv"))

        // Browser window settings (bwsp): no toolbar, no sidebar, no path/status/tab bar.
        guard case .blob(let bwspData)? = byKey[".:bwsp"] else {
            Issue.record("Missing bwsp blob")
            return
        }
        let bwsp = try #require(PropertyListSerialization.propertyList(from: bwspData, format: nil) as? [String: Any])
        #expect(bwsp["ShowToolbar"] as? Bool == false)
        #expect(bwsp["ShowSidebar"] as? Bool == false)
        #expect(bwsp["ContainerShowSidebar"] as? Bool == false)
        #expect(bwsp["ShowPathbar"] as? Bool == false)
        #expect(bwsp["ShowStatusBar"] as? Bool == false)
        #expect(bwsp["ShowTabView"] as? Bool == false)
        #expect(bwsp["SidebarWidth"] as? Int == 0)
        #expect(bwsp["WindowBounds"] as? String == "{{200, 220}, {560, 340}}")

        // Finder legacy window info (fwi0): matches 560x340 window, icnv view, flags 0.
        guard case .blob(let fwi0Data)? = byKey[".:fwi0"], fwi0Data.count == 16 else {
            Issue.record("Missing or wrong-length fwi0 blob")
            return
        }
        func be16(_ d: Data, _ at: Int) -> UInt16 { UInt16(d[d.startIndex + at]) << 8 | UInt16(d[d.startIndex + at + 1]) }
        func be32(_ d: Data, _ at: Int) -> UInt32 {
            UInt32(be16(d, at)) << 16 | UInt32(be16(d, at + 2))
        }
        let top = be16(fwi0Data, 0), left = be16(fwi0Data, 2), bottom = be16(fwi0Data, 4), right = be16(fwi0Data, 6)
        #expect(right - left == 560 && bottom - top == 340)
        #expect(String(data: fwi0Data.subdata(in: 8..<12), encoding: .ascii) == "icnv")
        #expect(be16(fwi0Data, 12) == 0 && be16(fwi0Data, 14) == 0)

        // Icon view options (icvp): large 128 pt icons, system ground (backgroundType 0, no picture/color), arrangeBy none.
        guard case .blob(let icvpData)? = byKey[".:icvp"] else {
            Issue.record("Missing icvp blob")
            return
        }
        let icvp = try #require(PropertyListSerialization.propertyList(from: icvpData, format: nil) as? [String: Any])
        #expect(icvp["arrangeBy"] as? String == "none")
        #expect(icvp["backgroundType"] as? Int == 0)
        #expect(icvp["backgroundImageAlias"] == nil && icvp["backgroundImageBookmark"] == nil)
        // Finder writes the colour with every ground; type 0 says that it is not used.
        #expect(["Red", "Green", "Blue"].allSatisfy { icvp["backgroundColor\($0)"] as? Double == 1 })
        #expect(icvp["scrollPositionX"] as? Double == 0 && icvp["scrollPositionY"] as? Double == 0)
        #expect(icvp["iconSize"] as? Double == 128.0)
        #expect(icvp["labelOnBottom"] as? Bool == true)
        #expect(icvp["showIconPreview"] as? Bool == true)
        #expect(icvp["showItemInfo"] as? Bool == false)
        #expect(icvp["viewOptionsVersion"] as? Int == 1)

        // Icon locations (Iloc): Keel on the left, Applications on the right, side by side and symmetric inside 560x340.
        guard case .blob(let keelLoc)? = byKey["Keel.app:Iloc"], keelLoc.count == 16,
              case .blob(let appsLoc)? = byKey["Applications:Iloc"], appsLoc.count == 16 else {
            Issue.record("Missing or wrong-length Iloc blobs")
            return
        }
        let (keelX, keelY) = (be32(keelLoc, 0), be32(keelLoc, 4))
        let (appsX, appsY) = (be32(appsLoc, 0), be32(appsLoc, 4))
        #expect(keelX == 160 && keelY == 148)
        #expect(appsX == 400 && appsY == 148)
        #expect(keelX < appsX && keelY == appsY)
        #expect(appsX - keelX > 128)
        #expect(keelX == 560 - appsX)
        #expect(keelLoc.subdata(in: 8..<16) == Data([0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00, 0x00]))
        #expect(appsLoc.subdata(in: 8..<16) == Data([0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00, 0x00]))
    }

    // MARK: - scripts/github-release.py (Mocked `gh`, Zero Network)

    private struct ScriptOutcome {
        let status: Int32
        let stdout: String
        let stderr: String
        let ghCalls: [String]
    }

    /// Runs `scripts/github-release.py` with a temporary fake `gh` binary in `PATH` backed by JSON state in `test.url`.
    private func runReleaseScript(
        in test: TestFolder,
        arguments: [String],
        releases: [[String: Any]],
        tags: [[String: Any]] = [],
        latestTag: String? = nil,
        tamperDigestFor: String? = nil
    ) throws -> ScriptOutcome {
        let bin = try test.folder("bin-\(UUID().uuidString.prefix(6))")
        let stateFile = bin.appending(path: "state.json")
        let logFile = bin.appending(path: "calls.log")
        let state: [String: Any] = [
            "releases": releases,
            "tags": tags,
            "latestTag": latestTag as Any,
            "tamperDigestFor": tamperDigestFor as Any
        ]
        try JSONSerialization.data(withJSONObject: state).write(to: stateFile)

        let fakeGH = bin.appending(path: "gh")
        let ghScript = """
        #!/usr/bin/env python3
        import hashlib, json, os, sys
        state_path = os.environ["FAKE_GH_STATE"]
        log_path = os.environ["FAKE_GH_LOG"]
        with open(log_path, "a", encoding="utf-8") as log:
            log.write(" ".join(sys.argv[1:]) + "\\n")
        with open(state_path, "r", encoding="utf-8") as handle:
            state = json.load(handle)
        args = sys.argv[1:]
        if args[0] == "api":
            endpoint = [a for a in args[1:] if a.startswith("repos/")][-1]
            if "--method" in args and "PATCH" in args:
                print("{}")
            elif endpoint.endswith("/releases?per_page=100"):
                print(json.dumps([state["releases"]]))
            elif "/git/matching-refs/tags/" in endpoint:
                print(json.dumps(state["tags"]))
            elif endpoint.endswith("/releases/latest"):
                print(json.dumps({"tag_name": state["latestTag"], "html_url": f"https://github.com/0xnoahzhu/keel/releases/tag/{state['latestTag']}"}))
            else:
                sys.exit(f"unexpected api endpoint: {endpoint}")
        elif args[:2] == ["release", "upload"]:
            tag = args[2]
            files = []
            i = 3
            while i < len(args):
                if args[i] == "--repo":
                    i += 2
                elif args[i].startswith("--"):
                    i += 1
                else:
                    files.append(args[i])
                    i += 1
            for rel in state["releases"]:
                if rel["draft"] and rel["tag_name"] == tag:
                    existing = {a["name"]: a for a in rel.get("assets", [])}
                    for path in files:
                        name = os.path.basename(path)
                        data = open(path, "rb").read()
                        digest = "sha256:" + hashlib.sha256(data).hexdigest()
                        if state.get("tamperDigestFor") == name:
                            digest = "sha256:" + ("0" * 64)
                        existing[name] = {"name": name, "size": len(data), "state": "uploaded", "digest": digest}
                    rel["assets"] = list(existing.values())
            with open(state_path, "w", encoding="utf-8") as handle:
                json.dump(state, handle)
        else:
            sys.exit(f"unexpected gh command: {args}")
        """
        try Data(ghScript.utf8).write(to: fakeGH)
        chmod(fakeGH.path(percentEncoded: false), 0o755)

        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/python3")
        process.arguments = [Self.repoRoot.appending(path: "scripts/github-release.py").path(percentEncoded: false)] + arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = bin.path(percentEncoded: false) + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        env["FAKE_GH_STATE"] = stateFile.path(percentEncoded: false)
        env["FAKE_GH_LOG"] = logFile.path(percentEncoded: false)
        env.removeValue(forKey: "GITHUB_ACTIONS")
        process.environment = env
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let calls = ((try? String(contentsOf: logFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        return ScriptOutcome(status: process.terminationStatus, stdout: stdout, stderr: stderr, ghCalls: calls)
    }

    @Test("github-release.py check warns without --publish when already out, and refuses with --publish")
    func githubReleaseCheckAlreadyOut() throws {
        let test = try TestFolder()
        let published: [[String: Any]] = [["id": 1, "draft": false, "tag_name": "v0.0.1", "body": "", "assets": []]]
        let tags: [[String: Any]] = [["ref": "refs/tags/v0.0.1"]]

        let trial = try runReleaseScript(in: test, arguments: ["check", "0.0.1"], releases: published, tags: tags)
        #expect(trial.status == 0, "\(trial.stderr)")
        #expect(trial.stdout.contains("Warning:") && trial.stdout.contains("0.0.1 is out already"))

        let strict = try runReleaseScript(in: test, arguments: ["check", "0.0.1", "--publish"], releases: published, tags: tags)
        #expect(strict.status != 0)
        #expect(strict.stderr.contains("0.0.1 is out already"))
    }

    @Test("github-release.py upload sends both zip and dmg, verifies both digests, and skips trials")
    func githubReleaseUploadBothAndCompareDigests() throws {
        let test = try TestFolder()
        let outDir = try test.folder("out")
        let zip = outDir.appending(path: "Keel-0.0.2.zip")
        let dmg = outDir.appending(path: "Keel-0.0.2.dmg")
        try Data("zip-bytes".utf8).write(to: zip)
        try Data("dmg-bytes".utf8).write(to: dmg)
        let notes = "## English\n- First change\n## \u{4E2D}\u{6587}\n- \u{9996}\u{9879}\u{66F4}\u{65B0}\n" // Chinese: First update
        let draft: [[String: Any]] = [["id": 2, "draft": true, "tag_name": "v0.0.2", "body": notes, "assets": []]]

        let ok = try runReleaseScript(in: test, arguments: ["upload", "0.0.2", zip.path(percentEncoded: false), dmg.path(percentEncoded: false)], releases: draft)
        #expect(ok.status == 0, "\(ok.stderr)")
        #expect(ok.stdout.contains("Keel-0.0.2.dmg is in the draft, sha256:"))
        #expect(ok.stdout.contains("Keel-0.0.2.zip is in the draft, sha256:"))
        #expect(ok.ghCalls.contains { $0.hasPrefix("release upload v0.0.2 ") })

        let badDigest = try runReleaseScript(
            in: test,
            arguments: ["upload", "0.0.2", zip.path(percentEncoded: false), dmg.path(percentEncoded: false)],
            releases: draft,
            tamperDigestFor: "Keel-0.0.2.dmg"
        )
        #expect(badDigest.status != 0)
        #expect(badDigest.stderr.contains("Keel-0.0.2.dmg"))

        let missingOne = try runReleaseScript(in: test, arguments: ["upload", "0.0.2", zip.path(percentEncoded: false)], releases: draft)
        #expect(missingOne.status != 0)

        // Trial when already published: skips upload cleanly.
        let alreadyOut: [[String: Any]] = [["id": 2, "draft": false, "tag_name": "v0.0.2", "body": notes, "assets": []]]
        let skipped = try runReleaseScript(in: test, arguments: ["upload", "0.0.2", zip.path(percentEncoded: false), dmg.path(percentEncoded: false)], releases: alreadyOut)
        #expect(skipped.status == 0 && !skipped.ghCalls.contains { $0.hasPrefix("release upload") })
    }

    @Test("github-release.py publish requires exactly Keel-<version>.dmg and Keel-<version>.zip")
    func githubReleasePublishRequiresBothFiles() throws {
        let test = try TestFolder()
        let notes = "## English\n- First change\n## \u{4E2D}\u{6587}\n- \u{9996}\u{9879}\u{66F4}\u{65B0}\n" // Chinese: First update
        let commit = String(repeating: "a", count: 40)
        let zipAsset: [String: Any] = ["name": "Keel-0.0.2.zip", "size": 10, "state": "uploaded", "digest": "sha256:" + String(repeating: "1", count: 64)]
        let dmgAsset: [String: Any] = ["name": "Keel-0.0.2.dmg", "size": 20, "state": "uploaded", "digest": "sha256:" + String(repeating: "2", count: 64)]
        let extraAsset: [String: Any] = ["name": "notes.txt", "size": 5, "state": "uploaded", "digest": "sha256:" + String(repeating: "3", count: 64)]

        let both = try runReleaseScript(
            in: test, arguments: ["publish", "0.0.2", commit],
            releases: [["id": 2, "draft": true, "tag_name": "v0.0.2", "body": notes, "assets": [zipAsset, dmgAsset]]],
            latestTag: "v0.0.2"
        )
        #expect(both.status == 0, "\(both.stderr)")
        #expect(both.stdout.contains("0.0.2 is out:"))

        let onlyZip = try runReleaseScript(
            in: test, arguments: ["publish", "0.0.2", commit],
            releases: [["id": 2, "draft": true, "tag_name": "v0.0.2", "body": notes, "assets": [zipAsset]]],
            latestTag: "v0.0.2"
        )
        #expect(onlyZip.status != 0)
        #expect(onlyZip.stderr.contains("does not hold exactly"))

        let withExtra = try runReleaseScript(
            in: test, arguments: ["publish", "0.0.2", commit],
            releases: [["id": 2, "draft": true, "tag_name": "v0.0.2", "body": notes, "assets": [zipAsset, dmgAsset, extraAsset]]],
            latestTag: "v0.0.2"
        )
        #expect(withExtra.status != 0)
    }

    @Test("Apple's answer about a file is read in zsh, in which the scripts run, and in bash, in which the workflow does", arguments: ["/bin/zsh", "/bin/bash"])
    func appleAnswerIsRead(_ shell: String) throws {
        let test = try TestFolder(), work = try test.folder("answer")
        // Only a real certificate comes this way: nothing else on a Mac of ours would notice a fault in it.
        let script = """
        set -euo pipefail
        source "$1"
        function /usr/bin/xcrun {
          if [ "$2" = submit ]; then echo "{\\"id\\":\\"x\\",\\"status\\":\\"$ANSWER\\",\\"message\\":\\"words of Apple\\"}"; fi
        }
        KEY=a; KEY_ID=b; ISSUER=c
        notarize_file "$2/file.zip" "$2"
        echo "went on"
        """
        for (answer, isAccepted) in [("Accepted", true), ("Invalid", false)] {
            let process = Process(), output = Pipe()
            process.executableURL = URL(filePath: shell)
            process.arguments = [
                "-c", script, "answer", Self.repoRoot.appending(path: "scripts/release-common.sh").path(percentEncoded: false),
                work.path(percentEncoded: false)
            ]
            process.environment = ["PATH": "/usr/bin:/bin", "ANSWER": answer]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            #expect((process.terminationStatus == 0) == isAccepted, "\(answer): \(said)")
            #expect(said.contains("went on") == isAccepted, "\(answer): \(said)")
            #expect(said.contains("Apple did not accept it: Invalid words of Apple") == !isAccepted, "\(answer): \(said)")
        }
    }
}
