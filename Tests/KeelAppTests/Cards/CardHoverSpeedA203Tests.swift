import AppKit
import Foundation
import ImageIO
import KeelTestSupport
import Testing
import UniformTypeIdentifiers
import WebKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Makes the pictures that take the place of filters in the pages of the cards, and compares the pages with the ones before the change. Both
/// run only when they are given a folder.
/// - `KEEL_A203_BAKE=<folder>` makes the pictures out of the pages that `docs/dev/cards/build.py --bake-pages .build/a203-bake-pages` writes;
///   `build.py --pictures <folder>` then puts them into the pages.
/// - `KEEL_A203_LOOK=<folder>` compares the exported pictures, three tilted previews and the small animations with the pages in
///   `.build/a203-before` (`KEEL_A203_BEFORE_DIR`, `KEEL_A203_AFTER_DIR`, `KEEL_A203_STYLES`) and writes the texts of the cards for a measurement.
@Suite("A203: the pictures in the pages of the cards, and how the cards look", .serialized)
@MainActor
struct CardHoverSpeedA203Tests {

    private final class FolderSchemeHandler: NSObject, WKURLSchemeHandler {
        var folder: URL
        init(folder: URL) { self.folder = folder }

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            guard let url = task.request.url else {
                task.didFailWithError(URLError(.badURL))
                return
            }
            let name = url.lastPathComponent
            let fileURL = folder.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: fileURL) else {
                task.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            let mime: String
            if name.hasSuffix(".js") {
                mime = "text/javascript; charset=utf-8"
            } else if name.hasSuffix(".png") {
                mime = "image/png"
            } else if name.hasSuffix(".webp") {
                mime = "image/webp"
            } else if name.hasSuffix(".jpg") || name.hasSuffix(".jpeg") {
                mime = "image/jpeg"
            } else {
                mime = "text/html; charset=utf-8"
            }
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": mime, "Cache-Control": "no-store"]
            )!
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
    }

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static var beforeFolder: URL {
        if let env = ProcessInfo.processInfo.environment["KEEL_A203_BEFORE_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        return repoRoot.appendingPathComponent(".build/a203-before", isDirectory: true)
    }

    private static var afterFolder: URL {
        if let env = ProcessInfo.processInfo.environment["KEEL_A203_AFTER_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env, isDirectory: true)
        }
        return CardFiles.folder ?? repoRoot.appendingPathComponent("Sources/KeelApp/Resources/Cards", isDirectory: true)
    }

    private static func selectedStyles() -> [Int] {
        if let raw = ProcessInfo.processInfo.environment["KEEL_A203_STYLES"], !raw.isEmpty {
            let nums = raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { (1...30).contains($0) }
            if !nums.isEmpty { return nums }
        }
        return Array(1...30)
    }

    private static func makeWindow(handler: FolderSchemeHandler) -> (NSWindow, WKWebView) {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .nonPersistent()
        conf.setURLSchemeHandler(handler, forURLScheme: CardFiles.scheme)
        let web = WKWebView(frame: CGRect(origin: .zero, size: CardPageView.paneSize), configuration: conf)
        web.setValue(false, forKey: "drawsBackground")
        let win = NSWindow(
            contentRect: CGRect(x: 40, y: 40, width: CardPageView.paneSize.width, height: CardPageView.paneSize.height),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.alphaValue = 0.02
        win.ignoresMouseEvents = true
        win.level = .floating
        win.hasShadow = false
        win.isReleasedWhenClosed = false
        win.contentView = web
        win.orderFrontRegardless()
        return (win, web)
    }

    private static func loadStyle(_ web: WKWebView, style: Int) async -> Bool {
        guard let url = URL(string: "\(CardFiles.scheme)://cards/s\(style).html") else { return false }
        web.load(URLRequest(url: url))
        for _ in 0..<150 {
            try? await Task.sleep(for: .milliseconds(20))
            if !web.isLoading, (try? await web.evaluateJavaScript("typeof keel")) as? String == "object" {
                return true
            }
        }
        return false
    }

    private static func showCard(_ web: WKWebView, page: CardPage, short: Bool = false) async throws {
        let encoder = JSONEncoder()
        let card = String(decoding: try encoder.encode(page.card), as: UTF8.self)
        let options = String(decoding: try encoder.encode(page.options), as: UTF8.self)
        let look: [String: Any] = ["ground": "rgb(38,38,46)", "calm": false]
        _ = try await web.callAsyncJavaScript(
            "return await keel.show({...JSON.parse(card), ...(short ? {short: true} : {})}, {...JSON.parse(options), ...look})",
            arguments: ["card": card, "options": options, "look": look, "short": short], in: nil, contentWorld: .page
        )
    }

    // MARK: - 1. Pictures of the pieces with a filter inside moving pieces (KEEL_A203_BAKE=<folder>)

    private struct BakeJob: Decodable {
        let id: String
        let style: Int
        let side: String
        let mode: String
        let mask: String?
        let inner: [String]?
        /// a short sale: the scene is turned round
        let short: Bool?
        /// what is seen of the piece is cut off by something that is not turned round: then a short sale needs a picture of its own
        let cut: Bool?
    }

    /// The opacity (0 to 255 for each pixel) of the piece alone, and of all that the drawing has over it, both without the glow around them;
    /// what lies over it (over the moving piece `group` that it stands in) is marked `data-a203-later` in the page.
    @MainActor
    private static func markAndBare(_ web: WKWebView, id: String, group: String, inner: [String], window: NSWindow) async throws -> (piece: [UInt8], over: [UInt8]) {
        let show = """
            const t = document.querySelector('[data-a203="' + group + '"]'), own = '#stage#stage#stage svg.a203-svg [data-a203="' + id + '"]';
            for (let p = t.parentNode; p && p.id !== 'stage'; p = p.parentNode) p.classList.add('a203-bare');
            for (const e of document.querySelectorAll('#stage svg.a203-svg *')) {
              if (!e.hasAttribute('data-a203-after') && !e.closest('defs,mask,clipPath,pattern,symbol,marker,filter') && !t.contains(e) && !e.contains(t) && (t.compareDocumentPosition(e) & Node.DOCUMENT_POSITION_FOLLOWING)) e.setAttribute('data-a203-later', '');
              else e.removeAttribute('data-a203-later');
            }
            let st = document.getElementById('a203-only');
            if (!st) { st = document.createElement('style'); st.id = 'a203-only'; document.head.append(st); }
            st.textContent = what === '' ? '' :
              '#stage#stage svg.a203-svg *:not(defs):not(defs *):not(mask *):not(clipPath *):not(pattern *):not(symbol *):not(marker *):not(filter *){visibility:hidden!important}#stage .a203-bare{filter:none!important}'
              + (what === 'over' ? '#stage#stage#stage svg.a203-svg [data-a203-later]:not([data-a203]):not([data-a203] *){visibility:visible!important}'
                : own + ',' + own + ' *{visibility:visible!important}' + inner.map(i => own + ' [data-a203="' + i + '"],' + own + ' [data-a203="' + i + '"] *{visibility:hidden!important}').join(''));
            const h = document.getElementById('a203-hide'); if (h && what !== '') h.textContent = '';
            await new Promise(ok => setTimeout(ok, 80));
            return 1;
            """
        var seen: [[UInt8]] = []
        for what in ["piece", "over", ""] {
            _ = try await web.callAsyncJavaScript(show, arguments: ["id": id, "group": group, "inner": inner, "what": what], in: nil, contentWorld: .page)
            if what.isEmpty { break }
            let picture = try await captureCard(web, window: window)
            seen.append((0..<(960 * 1360)).map { picture[$0 * 4 + 3] })
        }
        return (seen[0], seen[1])
    }

    /// The least opaque picture that turns `from` into `to` when it lies over it. It is at least as opaque as `solid`, or what lies behind
    /// would shine through as soon as it moves; where nothing is solid and the two differ by no more than `noise` it is empty.
    private static func difference(from: [UInt8], to: [UInt8], solid: [UInt8], noise: Int) -> [UInt8] {
        var picture = [UInt8](repeating: 0, count: to.count)
        for i in stride(from: 0, to: to.count, by: 4) {
            let least = Double(solid[i / 4]) / 255
            if least == 0, (0..<4).allSatisfy({ abs(Int(to[i + $0]) - Int(from[i + $0])) <= noise }) { continue }
            let w = (0..<4).map { Double(to[i + $0]) / 255 }, b = (0..<4).map { Double(from[i + $0]) / 255 }
            var alpha: Double
            if b[3] < 0.999 {
                alpha = (w[3] - b[3]) / (1 - b[3])
            } else {
                alpha = 0
                for c in 0..<3 {
                    if b[c] > 0 { alpha = max(alpha, (b[c] - w[c]) / b[c]) }
                    if b[c] < 1 { alpha = max(alpha, (w[c] - b[c]) / (1 - b[c])) }
                }
            }
            alpha = min(1, max(0, alpha, least))
            picture[i + 3] = UInt8((alpha * 255).rounded())
            for c in 0..<3 { picture[i + c] = UInt8((min(alpha, max(0, w[c] - b[c] * (1 - alpha))) * 255).rounded()) }
        }
        return picture
    }

    private static func lay(_ picture: [UInt8], over ground: inout [UInt8]) {
        for i in stride(from: 0, to: ground.count, by: 4) where picture[i + 3] > 0 {
            let open = 1 - Double(picture[i + 3]) / 255
            for c in 0..<4 { ground[i + c] = UInt8(min(255, Double(picture[i + c]) + Double(ground[i + c]) * open).rounded()) }
        }
    }

    /// Every pixel of the card that is not farther than `by` from one that is drawn, along and across.
    private static func widened(_ mask: [UInt8], by reach: Int) -> [UInt8] {
        var across = [UInt8](repeating: 0, count: mask.count), out = across
        for y in 0..<1360 {
            var last = -10_000
            for x in 0..<960 { if mask[y * 960 + x] > 0 { last = x }; if x - last <= reach { across[y * 960 + x] = 1 } }
            last = 10_000
            for x in (0..<960).reversed() { if mask[y * 960 + x] > 0 { last = x }; if last - x <= reach { across[y * 960 + x] = 1 } }
        }
        for x in 0..<960 {
            var last = -10_000
            for y in 0..<1360 { if across[y * 960 + x] > 0 { last = y }; if y - last <= reach { out[y * 960 + x] = 1 } }
            last = 10_000
            for y in (0..<1360).reversed() { if across[y * 960 + x] > 0 { last = y }; if last - y <= reach { out[y * 960 + x] = 1 } }
        }
        return out
    }

    private struct Placement: Encodable {
        let width: String
        let height: String
        let transform: String
    }

    /// The card at 2x as an sRGB RGBA buffer (premultiplied, top row first), from the front, on a transparent ground.
    private static func captureCard(_ web: WKWebView, window: NSWindow) async throws -> [UInt8] {
        let backing = max(1, window.backingScaleFactor)
        let zoom = 2.0 / backing
        web.frame = CGRect(origin: .zero, size: CGSize(width: 480 * zoom, height: 680 * zoom))
        web.pageZoom = zoom
        let cfg = WKSnapshotConfiguration()
        cfg.rect = CGRect(origin: .zero, size: CGSize(width: 480 * zoom, height: 680 * zoom))
        cfg.afterScreenUpdates = true
        cfg.snapshotWidth = NSNumber(value: 960.0 / backing)
        let image = try await web.takeSnapshot(configuration: cfg)
        return try srgbRGBA(image, width: 960, height: 1360)
    }

    private static func pngData(rgba: [UInt8], width: Int, height: Int) throws -> Data {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: Data(rgba) as CFData))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let out = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return out as Data
    }

    /// Makes the pictures that `docs/dev/cards/build.py --pictures` puts into the pages: each piece drawn alone, exactly as the page of the
    /// design draws it, standing still, at 2x. A group with a shadow whose children move becomes several (`parts`): its shadow, each child that
    /// moves, and what is drawn before, between and after them. A filter blends in linear RGB unless told otherwise, so these are drawn through
    /// the same filter with a shadow that is not seen: the colours stay those of the group.
    @Test("A203: make the pictures of the pieces with a filter inside moving pieces (KEEL_A203_BAKE)", .timeLimit(.minutes(10)))
    func bakeLayers() async throws {
        guard let outPath = ProcessInfo.processInfo.environment["KEEL_A203_BAKE"], !outPath.isEmpty else { return }
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let pagesDir = ProcessInfo.processInfo.environment["KEEL_A203_BAKE_PAGES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? Self.repoRoot.appendingPathComponent(".build/a203-bake-pages", isDirectory: true)
        let jobs = try JSONDecoder().decode([BakeJob].self, from: Data(contentsOf: pagesDir.appendingPathComponent("bake-spec.json")))

        let handler = FolderSchemeHandler(folder: pagesDir)
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .nonPersistent()
        conf.setURLSchemeHandler(handler, forURLScheme: CardFiles.scheme)
        let web = WKWebView(frame: CGRect(origin: .zero, size: CardPageView.cardSize), configuration: conf)
        web.setValue(false, forKey: "drawsBackground")
        let win = CardPageView.hiddenWindow(CardPageView.cardSize)
        win.contentView = web
        defer {
            win.contentView = nil
            win.close()
        }

        var placements: [String: Placement] = [:]
        /// Writes what is drawn in `picture` and where it stands in the piece whose matrix is `ctm`; false when nothing is drawn.
        func store(_ id: String, _ picture: [UInt8], _ ctm: [Double]) throws -> Bool {
            // what is drawn, to the pixel
            var x0 = 960, y0 = 1360, x1 = -1, y1 = -1
            for y in 0..<1360 {
                for x in 0..<960 where picture[(y * 960 + x) * 4 + 3] > 0 {
                    x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                }
            }
            guard x1 >= x0 else { return false }
            // whole points, so that the picture lies on the pixels of a 2x card
            x0 -= x0 % 2
            y0 -= y0 % 2
            x1 = min(959, x1 | 1)
            y1 = min(1359, y1 | 1)
            let w = x1 - x0 + 1, h = y1 - y0 + 1
            var crop = [UInt8](repeating: 0, count: w * h * 4)
            for y in 0..<h {
                for x in 0..<(w * 4) { crop[y * w * 4 + x] = picture[((y0 + y) * 960 + x0) * 4 + x] }
            }
            try Self.pngData(rgba: crop, width: w, height: h).write(to: outDir.appendingPathComponent(id + ".png"))
            // from the picture's own points to those of the piece it stands in: the inverse of that piece's matrix, after the place
            let (a, b, c, d, e, f) = (ctm[0], ctm[1], ctm[2], ctm[3], ctm[4], ctm[5])
            let det = a * d - b * c
            try #require(abs(det) > 1e-9, "\(id): the matrix of its piece cannot be turned round")
            let (ia, ib, ic, idd, ie, iff) = (d / det, -b / det, -c / det, a / det, (c * f - d * e) / det, (b * e - a * f) / det)
            let (px, py) = (Double(x0) / 2, Double(y0) / 2)
            let numbers = [ia, ib, ic, idd, ia * px + ic * py + ie, ib * px + idd * py + iff].enumerated().map { place, v -> String in
                // the matrix with four digits after the point, the place with two: a hundredth of a point
                let digits = place < 4 ? 10_000.0 : 100, r = (v * digits).rounded() / digits
                return r == r.rounded() ? String(Int(r)) : String(format: "%.4f", r).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
            }
            placements[id] = Placement(width: Self.points(Double(w) / 2), height: Self.points(Double(h) / 2), transform: "matrix(\(numbers.joined(separator: " ")))")
            print("A203 picture \(id): \(w)x\(h) at \(x0),\(y0)")
            fflush(stdout)
            return true
        }
        // What the pages of the pieces taken out of a glow show so far, and how far those pieces reach.
        struct Stack { var now: [UInt8], reach: [UInt8] }
        var stacks: [String: Stack] = [:]
        for job in jobs {
            try #require(await Self.loadStyle(web, style: job.style), "s\(job.style).html did not load")
            let style = try #require(CardStyle(job.style))
            // A long position on both sides, so that nothing is turned round, unless the picture is the one for a short sale.
            try await Self.showCard(web, page: try (job.side == "loss" ? SampleCard.amountOnly : .gain).page(style, .english), short: job.short == true)
            _ = try await web.callAsyncJavaScript("return await keel.still(true)", arguments: [:], in: nil, contentWorld: .page)
            // Only the piece is seen (for `over`: only its svg); what lies around it changes nothing of it.
            let isolate = """
                const t = document.querySelector('[data-a203="' + id + '"]');
                if (!t) return [];
                const keep = ':not(defs):not(defs *):not(mask *):not(clipPath *):not(pattern *):not(symbol *):not(marker *):not(filter *)';
                let shown, place, seen;
                if (mode === 'mask') {
                  // white under the mask: what is seen of it is the mask
                  const c = document.createElementNS('http://www.w3.org/2000/svg', 'rect'); place = t.ownerSVGElement;
                  for (const [k, v] of [['width', 480], ['height', 680], ['fill', '#fff'], ['mask', 'url(#' + mask + ')'], ['data-a203', id + '-c']]) c.setAttribute(k, v);
                  place.append(c); shown = '[data-a203="' + id + '-c"]'; seen = c;
                } else if (mode === 'over' || mode === 'over-in') {
                  let o = t;
                  for (let p = t.parentNode; p && p.id !== 'stage'; p = p.parentNode) if (p.localName === 'svg') o = p;
                  o.classList.add('a203-svg', 'a203-anc');
                  // what is drawn after the group with the glow is no part of it: it stays where it is, over the pictures
                  let glow = t;
                  for (let p = t.parentNode; p !== o; p = p.parentNode) if (p.hasAttribute('filter')) glow = p;
                  for (const e of o.querySelectorAll('*')) if (!glow.contains(e) && !e.contains(glow) && !e.closest('defs,mask,clipPath,pattern,symbol,marker,filter') && (glow.compareDocumentPosition(e) & Node.DOCUMENT_POSITION_FOLLOWING)) e.setAttribute('data-a203-after', '');
                  shown = 'svg.a203-svg'; place = t; seen = o;
                } else {
                  shown = '[data-a203="' + id + '"]'; place = mode === 'parts' ? t.querySelector('[data-a203-host]') || t : mode === 'whole' ? t : t.parentNode; seen = t;
                }
                const st = document.createElement('style');
                st.textContent = '#stage *' + keep + '{visibility:hidden!important}'
                  + '#stage ' + shown + ',#stage ' + shown + ' *{visibility:visible!important}'
                  // WebKit draws nothing in a hidden outer svg, a child that is visible neither
                  + '#stage svg.a203-anc{visibility:visible!important}'
                  // what a piece refers to inherits it as well: a mask or a clip of hidden shapes leaves nothing
                  + '#stage#stage :is(mask,clipPath,pattern,marker){visibility:visible!important}'
                  + '#stage#stage#stage#stage svg.a203-svg [data-a203-after]{visibility:hidden!important}'
                  + '#stage .a203-anc{opacity:1!important;clip-path:none!important;mask:none!important;-webkit-mask:none!important;filter:none!important}';
                document.head.append(st);
                for (let p = seen.parentNode; p && p.id !== 'stage'; p = p.parentNode) p.classList.add('a203-anc');
                const m = place.getScreenCTM();
                await new Promise(ok => setTimeout(ok, 80));
                return [m.a, m.b, m.c, m.d, m.e, m.f];
                """
            let ctm = try #require(try await web.callAsyncJavaScript(
                isolate, arguments: ["id": job.id, "mode": job.mode, "mask": job.mask ?? ""], in: nil, contentWorld: .page
            ) as? [Double])
            try #require(ctm.count == 6, "\(job.id) is not in the page of style \(job.style), side \(job.side)")
            @MainActor func hide(_ hidden: [String], later: Bool = false) async throws {
                _ = try await web.callAsyncJavaScript("""
                    let st = document.getElementById('a203-hide');
                    if (!st) { st = document.createElement('style'); st.id = 'a203-hide'; document.head.append(st); }
                    st.textContent = ids.map(i => '#stage svg.a203-svg [data-a203="' + i + '"],#stage svg.a203-svg [data-a203="' + i + '"] *{visibility:hidden!important}').join('')
                      + (later ? '#stage#stage svg.a203-svg [data-a203-later]{visibility:hidden!important}' : '');
                    await new Promise(ok => setTimeout(ok, 80));
                    return 1;
                    """, arguments: ["ids": hidden, "later": later], in: nil, contentWorld: .page)
            }
            var picture: [UInt8]
            switch job.mode {
            case "parts":
                let whole = try await Self.captureCard(web, window: win)
                let places = try #require(try await web.callAsyncJavaScript("""
                    const t = document.querySelector('[data-a203="' + id + '"]'), f = document.getElementById((t.getAttribute('filter') || '').slice(5, -1));
                    if (f) {
                    const same = f.cloneNode(true);
                    same.id = 'a203-same'; same.querySelectorAll('feDropShadow').forEach(s => s.setAttribute('flood-opacity', '0')); f.after(same);
                    t.setAttribute('filter', 'url(#a203-same)');
                    }
                    const ms = inner.map(i => t.querySelector('[data-a203="' + i + '"]')), after = Node.DOCUMENT_POSITION_FOLLOWING;
                    for (const e of t.querySelectorAll('*')) {
                      if (e.closest('defs,mask,clipPath,pattern,symbol,marker,filter') || ms.some(m => m !== e && e.contains(m))) continue;
                      const k = ms.findIndex(m => m.contains(e));
                      e.setAttribute('data-a203-run', k >= 0 ? inner[k] : id + '-r' + ms.filter(m => m.compareDocumentPosition(e) & after).length);
                    }
                    const st = document.createElement('style'); st.id = 'a203-run'; document.head.append(st);
                    await new Promise(ok => setTimeout(ok, 80));
                    return ms.map(m => { const c = m.getScreenCTM(); return [c.a, c.b, c.c, c.d, c.e, c.f]; });
                    """, arguments: ["id": job.id, "inner": job.inner ?? []], in: nil, contentWorld: .page) as? [[Double]])
                // whole = bare + shadow * (1 - bare alpha), all premultiplied: the shadow alone goes under the bare group
                picture = whole
                let bare = try await Self.captureCard(web, window: win)
                for i in stride(from: 0, to: picture.count, by: 4) {
                    let open = 1 - Double(bare[i + 3]) / 255
                    guard open > 0.02 else {
                        for c in 0..<4 { picture[i + c] = 0 }
                        continue
                    }
                    let alpha = min(255, max(0, (Double(picture[i + 3]) - Double(bare[i + 3])) / open))
                    picture[i + 3] = UInt8(alpha.rounded())
                    for c in 0..<3 { picture[i + c] = UInt8(min(alpha, max(0, (Double(picture[i + c]) - Double(bare[i + c])) / open)).rounded()) }
                }
                // a shadow has one colour; what the division left of others where it is thin is noise and makes the picture three times as large
                var sums = [0.0, 0, 0, 0]
                for i in stride(from: 0, to: picture.count, by: 4) { for c in 0..<4 { sums[c] += Double(picture[i + c]) } }
                for i in stride(from: 0, to: picture.count, by: 4) {
                    for c in 0..<3 { picture[i + c] = UInt8((Double(picture[i + 3]) * min(1, sums[c] / max(1, sums[3]))).rounded()) }
                }
                let inner = job.inner ?? []
                for run in (0...inner.count).map({ "\(job.id)-r\($0)" }) + inner {
                    _ = try await web.callAsyncJavaScript("""
                        document.getElementById('a203-run').textContent = '#stage#stage [data-a203-run]{visibility:hidden!important}#stage#stage [data-a203-run="' + run + '"]{visibility:visible!important}';
                        await new Promise(ok => setTimeout(ok, 80));
                        return 1;
                        """, arguments: ["run": run], in: nil, contentWorld: .page)
                    let drawn = try store(run, try await Self.captureCard(web, window: win), inner.firstIndex(of: run).map { places[$0] } ?? ctm)
                    #expect(drawn || !inner.contains(run), "\(run) draws nothing")
                }
            case "over", "over-in":
                // One after another in the order in which they are drawn, so that all of them together give the whole again.
                let all = jobs.filter { $0.style == job.style && $0.side == job.side && $0.short != true && $0.mode.hasPrefix("over") }
                let place = try #require(all.firstIndex { $0.id == job.id })
                let key = "\(job.style) \(job.side) \(job.short == true)"
                let before = all[place...].map(\.id), after = all[(place + 1)...].map(\.id)
                if job.mode == "over" {
                    try await hide(before)
                    stacks[key] = Stack(now: try await Self.captureCard(web, window: win), reach: [UInt8](repeating: 0, count: 960 * 1360))
                }
                var stack = try #require(stacks[key])
                let group = try #require(all[...place].last { $0.mode == "over" }).id
                // The piece itself, and what the drawing has over it, each alone and without the glow around them.
                let itself = try await Self.markAndBare(web, id: job.id, group: group, inner: job.mode == "over" ? job.inner ?? [] : [], window: win)
                // The picture: what the whole looks like with the piece less what it looks like without it, both without what lies over it.
                try await hide(before, later: true)
                let without = try await Self.captureCard(web, window: win)
                try await hide(after, later: true)
                picture = Self.difference(from: without, to: try await Self.captureCard(web, window: win), solid: itself.piece, noise: 0)
                Self.lay(picture, over: &stack.now)
                for i in stack.reach.indices { stack.reach[i] = max(stack.reach[i], itself.piece[i]) }
                stacks[key] = stack
                // What lies over the piece stands still when the piece moves: it is drawn once more over it, as far as the piece reaches.
                if place + 1 == all.count || all[place + 1].mode == "over" {
                    try await hide(after)
                    let whole = try await Self.captureCard(web, window: win), near = Self.widened(stack.reach, by: 36)
                    var solid = try await Self.markAndBare(web, id: group, group: group, inner: [], window: win).over
                    for i in solid.indices where near[i] == 0 { solid[i] = 0 }
                    // Two of them. While the card moves: out of the scene without any piece that moves, for a trace of one would stand still
                    // while the piece moves away from it.
                    try await hide(all.map(\.id))
                    let still = try await Self.captureCard(web, window: win)
                    let live = Self.difference(from: still, to: still, solid: solid, noise: 0)
                    // For the still card, which is the exported one: to the pixel what the drawing looks like, close to what lies over the piece.
                    let close = Self.widened(solid, by: 12)
                    var now = stack.now
                    for i in solid.indices where near[i] == 0 || close[i] == 0 {
                        solid[i] = 0
                        for c in 0..<4 { now[i * 4 + c] = whole[i * 4 + c] }
                    }
                    let top = Self.difference(from: now, to: whole, solid: solid, noise: 3)
                    let root = try #require(try await web.callAsyncJavaScript(
                        "const m = document.querySelector('svg.a203-svg').getScreenCTM(); return [m.a, m.b, m.c, m.d, m.e, m.f]", arguments: [:], in: nil, contentWorld: .page
                    ) as? [Double])
                    _ = try store(group + "-top" + (job.short == true ? "-short" : ""), top, root)
                    _ = try store(group + "-live" + (job.short == true ? "-short" : ""), live, root)
                }
            default:
                picture = try await Self.captureCard(web, window: win)
            }
            // turned round the piece is the same picture, unless it is cut off; only what lies over it is another one
            if job.short == true, job.cut != true { continue }
            if job.mode == "parts", picture.allSatisfy({ $0 == 0 }) { continue }
            #expect(try store(job.id + (job.mode == "parts" ? "-s" : job.short == true ? "-short" : ""), picture, ctm), "\(job.id) draws nothing")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(placements).write(to: outDir.appendingPathComponent("placements.json"))
    }

    private static func points(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    // MARK: - 2. Visual look, tilted preview, and animation comparison (KEEL_A203_LOOK=<folder>)

    private static func srgbRGBA(_ image: NSImage, width: Int, height: Int) throws -> [UInt8] {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let src: CGImage
        if let sp = cg.colorSpace, (sp.name as String?) == "kCGColorSpaceGenericRGB" || sp.name == nil {
            src = cg.copy(colorSpace: srgb) ?? cg
        } else {
            src = cg
        }
        var out = [UInt8](repeating: 0, count: width * height * 4)
        let ok = out.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(
                      data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  )
            else { return false }
            ctx.draw(src, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(ok)
        return out
    }

    private static func diffBuffers(_ a: [UInt8], _ b: [UInt8]) -> (maxDiff: Int, over2: Int, over8: Int) {
        let count = min(a.count, b.count) / 4
        var maxD = 0, over2 = 0, over8 = 0
        for i in 0..<count {
            let o = i * 4
            let d = max(
                abs(Int(a[o]) - Int(b[o])),
                abs(Int(a[o + 1]) - Int(b[o + 1])),
                abs(Int(a[o + 2]) - Int(b[o + 2]))
            )
            if d > maxD { maxD = d }
            if d > 2 { over2 += 1 }
            if d > 8 { over8 += 1 }
        }
        return (maxD, over2, over8)
    }

    private static func writeSideBySide(left: [UInt8], right: [UInt8], width: Int, height: Int, to url: URL) throws {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let gap = 16
        let outW = width * 2 + gap
        let rowBytes = outW * 4
        var buf = [UInt8](repeating: 38, count: rowBytes * height)
        for y in 0..<height {
            let dL = y * rowBytes, dR = y * rowBytes + (width + gap) * 4, sRow = y * width * 4
            for x in 0..<(width * 4) {
                buf[dL + x] = left[sRow + x]
                buf[dR + x] = right[sRow + x]
            }
            for x in 0..<gap {
                buf[y * rowBytes + (width + x) * 4 + 3] = 255
            }
        }
        let prov = try #require(CGDataProvider(data: Data(buf) as CFData))
        let cg = try #require(CGImage(
            width: outW, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
            space: srgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: prov, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let mdata = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(mdata, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        try #require(CGImageDestinationFinalize(dest))
        try (mdata as Data).write(to: url)
    }

    @Test("A203: compare still exports, tilted previews, and animations before vs after (KEEL_A203_LOOK)", .timeLimit(.minutes(20)))
    func compareLookAndAnimations() async throws {
        guard let outPath = ProcessInfo.processInfo.environment["KEEL_A203_LOOK"], !outPath.isEmpty else { return }
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let styles = Self.selectedStyles()
        let handlerBefore = FolderSchemeHandler(folder: Self.beforeFolder)
        let handlerAfter = FolderSchemeHandler(folder: Self.afterFolder)
        let (winB, webB) = Self.makeWindow(handler: handlerBefore)
        let (winA, webA) = Self.makeWindow(handler: handlerAfter)
        defer {
            winB.contentView = nil; winB.orderOut(nil); winB.close()
            winA.contentView = nil; winA.orderOut(nil); winA.close()
        }

        let cases: [(name: String, sample: SampleCard, lang: SupportedLanguage, short: Bool)] = [
            ("gain-en", .gain, .english, false),
            ("loss-en", .shortLoss, .english, false),
            ("zero-en", .zero, .english, false),
            ("gain-zh", .gain, .simplifiedChinese, false),
            ("loss-zh", .shortLoss, .simplifiedChinese, false),
            ("zero-zh", .zero, .simplifiedChinese, false),
            // the other way round: a short sale that gained, a purchase that lost
            ("gain-short", .gain, .english, true),
            ("loss-long", .wholeStock, .english, false)
        ]

        @MainActor func snapStill(_ web: WKWebView) async throws -> [UInt8] {
            let backing = max(1, web.window?.backingScaleFactor ?? 2)
            let zoom = 2.0 / backing
            web.frame = CGRect(origin: .zero, size: CGSize(width: 480 * zoom, height: 680 * zoom))
            web.pageZoom = zoom
            _ = try await web.callAsyncJavaScript("return await keel.still(true)", arguments: [:], in: nil, contentWorld: .page)
            let cfg = WKSnapshotConfiguration()
            cfg.rect = CGRect(origin: .zero, size: CGSize(width: 480 * zoom, height: 680 * zoom))
            cfg.afterScreenUpdates = true
            cfg.snapshotWidth = NSNumber(value: 960.0 / backing)
            let img = try await web.takeSnapshot(configuration: cfg)
            _ = try? await web.callAsyncJavaScript("return await keel.still(false)", arguments: [:], in: nil, contentWorld: .page)
            web.frame = CGRect(origin: .zero, size: CardPageView.paneSize)
            web.pageZoom = 1
            return try Self.srgbRGBA(img, width: 960, height: 1360)
        }

        @MainActor func snapPreview(_ web: WKWebView) async throws -> [UInt8] {
            web.frame = CGRect(origin: .zero, size: CardPageView.paneSize)
            web.pageZoom = 1
            let cfg = WKSnapshotConfiguration()
            cfg.rect = CGRect(origin: .zero, size: CardPageView.paneSize)
            cfg.afterScreenUpdates = true
            cfg.snapshotWidth = NSNumber(value: Double(CardPageView.paneSize.width))
            let img = try await web.takeSnapshot(configuration: cfg)
            let backing = Int(max(1, web.window?.backingScaleFactor ?? 2))
            return try Self.srgbRGBA(img, width: Int(CardPageView.paneSize.width) * backing, height: Int(CardPageView.paneSize.height) * backing)
        }

        var sent: [String: [String: String]] = [:]
        var stillTSV = "style\tcase\tmax_diff\tpixels_over_2\tpixels_over_8\n"
        var tiltTSV = "style\tpose\tmax_diff\tpixels_over_2\tpixels_over_8\n"
        var animTSV = "style\tside\tanimations\tmoves_max\tmoves_over_8\tbefore_after_max\tbefore_after_over_8\tnot_stopped_by_reduce_motion\n"

        let tiltPoses: [(name: String, x: Double, y: Double)] = [
            ("tl", -0.82, -0.65),
            ("tr", 0.85, -0.55),
            ("br", 0.58, 0.78)
        ]

        for styleNum in styles {
            let style = try #require(CardStyle(styleNum))
            try #require(await Self.loadStyle(webB, style: styleNum))
            try #require(await Self.loadStyle(webA, style: styleNum))

            var worstDiff = -1
            var worstPair: ([UInt8], [UInt8])?

            for entry in cases {
                let page = try entry.sample.page(style, entry.lang)
                let encoder = JSONEncoder()
                sent["\(styleNum)-\(entry.name)"] = [
                    "card": String(decoding: try encoder.encode(page.card), as: UTF8.self), "options": String(decoding: try encoder.encode(page.options), as: UTF8.self)
                ]
                try await Self.showCard(webB, page: page, short: entry.short)
                try await Self.showCard(webA, page: page, short: entry.short)
                let bufB = try await snapStill(webB)
                let bufA = try await snapStill(webA)
                let d = Self.diffBuffers(bufB, bufA)
                stillTSV += "\(styleNum)\t\(entry.name)\t\(d.maxDiff)\t\(d.over2)\t\(d.over8)\n"
                if d.maxDiff > worstDiff {
                    worstDiff = d.maxDiff
                    worstPair = (bufB, bufA)
                }
            }
            if let pair = worstPair, worstDiff > 2 {
                try Self.writeSideBySide(
                    left: pair.0, right: pair.1, width: 960, height: 1360,
                    to: outDir.appendingPathComponent("a203-look-\(styleNum).png")
                )
            }

            // 3 fixed tilted previews on gain-en (freeze CSS animations at t=0 via pause so both compare at identical phase).
            let gainPage = try SampleCard.gain.page(style, .english)
            try await Self.showCard(webB, page: gainPage)
            try await Self.showCard(webA, page: gainPage)
            let freezeAnim = """
            const st = document.getElementById('a203-freeze') || document.createElement('style');
            st.id = 'a203-freeze';
            st.textContent = '* { animation: none !important; transition: none !important; }';
            document.head.append(st);
            return 1;
            """
            _ = try await webB.callAsyncJavaScript(freezeAnim, arguments: [:], in: nil, contentWorld: .page)
            _ = try await webA.callAsyncJavaScript(freezeAnim, arguments: [:], in: nil, contentWorld: .page)
            let backing = Int(max(1, winA.backingScaleFactor))
            let pw = Int(CardPageView.paneSize.width) * backing, ph = Int(CardPageView.paneSize.height) * backing
            var worstTiltDiff = -1
            var worstTiltPair: ([UInt8], [UInt8])?
            for pose in tiltPoses {
                _ = try await webB.callAsyncJavaScript("return await keel.tilt(\(pose.x), \(pose.y), 1, 0)", arguments: [:], in: nil, contentWorld: .page)
                _ = try await webA.callAsyncJavaScript("return await keel.tilt(\(pose.x), \(pose.y), 1, 0)", arguments: [:], in: nil, contentWorld: .page)
                let tb = try await snapPreview(webB)
                let ta = try await snapPreview(webA)
                let td = Self.diffBuffers(tb, ta)
                tiltTSV += "\(styleNum)\t\(pose.name)\t\(td.maxDiff)\t\(td.over2)\t\(td.over8)\n"
                if td.maxDiff > worstTiltDiff {
                    worstTiltDiff = td.maxDiff
                    worstTiltPair = (tb, ta)
                }
            }
            if let tpair = worstTiltPair, worstTiltDiff > 6 {
                try Self.writeSideBySide(
                    left: tpair.0, right: tpair.1, width: pw, height: ph,
                    to: outDir.appendingPathComponent("a203-tilt-\(styleNum).png")
                )
            }

            // The small animations, their clock set by hand so that the display does not matter: the page after the change at two moments (it
            // still moves), both pages at the same moment (it moves the same way), and with Reduce Motion (nothing runs).
            var animCount = 0
            for (side, page) in [("gain", gainPage), ("loss", try SampleCard.shortLoss.page(style, .english))] {
                for web in [webB, webA] {
                    _ = try await web.callAsyncJavaScript("document.getElementById('a203-freeze')?.remove(); return 1;", arguments: [:], in: nil, contentWorld: .page)
                    try await Self.showCard(web, page: page)
                }
                let count = (try? await webA.callAsyncJavaScript("return document.getAnimations().length", arguments: [:], in: nil, contentWorld: .page) as? Int) ?? 0
                animCount += count
                if count > 0 {
                    @MainActor func at(_ web: WKWebView, _ ms: Int) async throws -> [UInt8] {
                        _ = try await web.callAsyncJavaScript(
                            "document.getAnimations().forEach(a => { a.pause(); a.currentTime = ms; }); await new Promise(ok => setTimeout(ok, 120)); return 1;",
                            arguments: ["ms": ms], in: nil, contentWorld: .page
                        )
                        return try await snapPreview(web)
                    }
                    let a1 = try await at(webA, 300), b1 = try await at(webB, 1100), a2 = try await at(webA, 1100)
                    let moves = Self.diffBuffers(a1, a2), same = Self.diffBuffers(b1, a2)
                    if same.over8 > 0 {
                        try Self.writeSideBySide(left: b1, right: a2, width: pw, height: ph, to: outDir.appendingPathComponent("a203-anim-\(styleNum)-\(side).png"))
                    }
                    // the setting itself belongs to the system: what is checked is that the rule of the page for it stops each piece that moves
                    let calm = (try? await webA.callAsyncJavaScript("""
                        const stops = [...document.styleSheets].flatMap(s => [...s.cssRules]).filter(r => r.media && /prefers-reduced-motion:\\s*reduce/.test(r.media.mediaText))
                          .flatMap(r => [...r.cssRules]).filter(r => r.style.animationName === 'none').map(r => r.selectorText);
                        return document.getAnimations().filter(a => !stops.some(s => a.effect.target.matches(s))).length;
                        """, arguments: [:], in: nil, contentWorld: .page) as? Int) ?? -1
                    animTSV += "\(styleNum)\t\(side)\t\(count)\t\(moves.maxDiff)\t\(moves.over8)\t\(same.maxDiff)\t\(same.over8)\t\(calm)\n"
                }
            }
            print("look s\(styleNum): worstStill=\(worstDiff) worstTilt=\(worstTiltDiff) anims=\(animCount)")
            fflush(stdout)
        }

        try JSONEncoder().encode(sent).write(to: outDir.appendingPathComponent("cases.json"))
        try stillTSV.write(to: outDir.appendingPathComponent("look-still.tsv"), atomically: true, encoding: .utf8)
        try tiltTSV.write(to: outDir.appendingPathComponent("look-tilt.tsv"), atomically: true, encoding: .utf8)
        try animTSV.write(to: outDir.appendingPathComponent("look-anim.tsv"), atomically: true, encoding: .utf8)
    }
}
