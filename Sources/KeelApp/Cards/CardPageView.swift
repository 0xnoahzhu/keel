import AppKit
import ImageIO
import KeelCore
import KeelDomain
import KeelUI
import UniformTypeIdentifiers
import WebKit

/// Gives the pages of the cards out of the app's own files. Nothing else can be asked for.
@MainActor
final class CardFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "keel-card"

    /// What a page asked for and did not get.
    private(set) var refused: [String] = []
    /// Test-only pages served under `keel-card://cards/<name>` without touching the shared cache.
    var testPages: [String: Data] = [:]
    private var activeTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private static var cachedCardFiles: [String: Data] = [:]

    /// In the app beside the other resources; in a build folder where SwiftPM puts them.
    static let folder: URL? = {
        let name = "Keel_KeelApp.bundle"
        let bundled = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent(name)) }
        return (bundled ?? Bundle.module).resourceURL?.appendingPathComponent("Cards", isDirectory: true)
    }()

    static func address(of style: CardStyle) -> URL? { URL(string: "\(scheme)://cards/s\(style.number).html") }

    static func thumbnail(of style: CardStyle, isChinese: Bool) -> NSImage? {
        folder.flatMap { NSImage(contentsOf: $0.appendingPathComponent("t\(style.number)-\(isChinese ? "zh" : "en").jpg")) }
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let address = task.request.url, name = address?.lastPathComponent ?? ""
        guard let address, address.host() == "cards",
              name == "card.js" || testPages[name] != nil || CardStyle.all.contains(where: { name == "s\($0.number).html" }),
              let answer = HTTPURLResponse(url: address, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                  "Content-Type": name == "card.js" ? "text/javascript; charset=utf-8" : "text/html; charset=utf-8", "Cache-Control": "no-store"
              ])
        else {
            refused.append(address?.absoluteString ?? "")
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        if let custom = testPages[name] {
            task.didReceive(answer)
            task.didReceive(custom)
            task.didFinish()
            return
        }
        guard let folder = Self.folder else {
            refused.append(address.absoluteString)
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        if let cached = Self.cachedCardFiles[name] {
            task.didReceive(answer)
            task.didReceive(cached)
            task.didFinish()
            return
        }
        let fileURL = folder.appendingPathComponent(name)
        let taskKey = ObjectIdentifier(task as AnyObject)
        nonisolated(unsafe) let schemeTask = task
        activeTasks[taskKey] = Task { @MainActor [weak self] in
            let data = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: fileURL)
            }.value
            guard let self, self.activeTasks.removeValue(forKey: taskKey) != nil, !Task.isCancelled else { return }
            guard let data else {
                self.refused.append(address.absoluteString)
                schemeTask.didFailWithError(URLError(.fileDoesNotExist))
                return
            }
            Self.cachedCardFiles[name] = data
            schemeTask.didReceive(answer)
            schemeTask.didReceive(data)
            schemeTask.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        let taskKey = ObjectIdentifier(task as AnyObject)
        activeTasks.removeValue(forKey: taskKey)?.cancel()
    }
}

/// Shows a page and nothing more: no keys, no menu.
private final class CardWebView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) { menu.removeAllItems() }
}

/// The card as the design draws it (`PLAN.md` `A61`): one page for each style, in the one web view of the app, which is gone with the window.
@MainActor
final class CardPageView: KeelFlippedView, WKNavigationDelegate {
    /// The page has its card at 28, 57 of a pane of this size, 442 x 626 points large.
    static let paneSize = CGSize(width: 498, height: 740)
    /// The card's own size (`480 x 680`), the one source for its picture.
    static let cardSize = CGSize(width: 480, height: 680)
    /// What the note below the card needs in a low window.
    static let footRoom: CGFloat = 34
    /// Output pixel scale for a copied or saved card (`960 x 1360`).
    static let pictureScale: CGFloat = 2
    /// Output pixel dimensions of an exported card (`960 x 1360`).
    static let picturePixels = CGSize(width: cardSize.width * pictureScale, height: cardSize.height * pictureScale)

    enum PictureError: Error { case notDrawn, notWritten }

    struct OpenPixel: Sendable, Equatable {
        let x: Int
        let y: Int
        let alpha: UInt8
    }

    struct CapturedPicture: Sendable {
        let data: Data
        let openPixel: OpenPixel?
    }

    let web: WKWebView
    let files = CardFiles()
    /// Called when a card stands in the page.
    var onDrawn: (() -> Void)?
    private(set) var drawn: CardPage?
    private var wanted: CardPage?
    private var loaded: CardStyle?
    private var work: Task<Void, Never>?
    private var loading: CheckedContinuation<Bool, Never>?
    private let cover = NSImageView()
    private let log: KeelLog
    private var isGone = false

    /// Behind the card. It has another value in the light and in the dark, as every color of the theme.
    var ground: NSColor = .clear { didSet { if ground != oldValue { groundChanged() } } }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        groundChanged()
    }

    private var groundOfPage = ""

    private func groundChanged() {
        needsDisplay = true
        web.underPageBackgroundColor = ground
        let next = css(ground)
        guard next != groundOfPage else { return }
        groundOfPage = next
        if !held.isEmpty { cover.image = held[next] } else if drawn != nil { redraw() }
    }

    var standsStill = false {
        didSet { if standsStill != oldValue, drawn != nil { redraw() } }
    }

    init(log: KeelLog) {
        self.log = log
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(files, forURLScheme: CardFiles.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isTextInteractionEnabled = false
        web = CardWebView(frame: CGRect(origin: .zero, size: Self.paneSize), configuration: configuration)
        super.init(frame: CGRect(origin: .zero, size: Self.paneSize))
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.allowsMagnification = false
        web.allowsLinkPreview = false
        web.isHidden = true
        cover.imageScaling = .scaleAxesIndependently
        cover.isHidden = true
        addSubview(web)
        addSubview(cover)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("cards.card")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// The label says what the card says; the page itself is not read out a second time.
    override func accessibilityChildren() -> [Any]? { [] }

    override func layout() {
        super.layout()
        // The design has ground below the card, and the note of the sheet stands in it. In a low window the whole card is smaller and stands
        // above the note (A117). The two points are the edge of the sheet.
        let isLow = bounds.height < Self.paneSize.height - 2, height = bounds.height - (isLow ? Self.footRoom : 0)
        let fit = isLow ? max(0.3, height / Self.paneSize.height) : 1
        let size = CGSize(width: (Self.paneSize.width * fit).rounded(), height: (Self.paneSize.height * fit).rounded())
        let place = CGRect(
            x: ((Self.paneSize.width - size.width) / 2).rounded(), y: ((height - size.height) / 2).rounded(), width: size.width, height: size.height
        )
        cover.frame = place
        guard !isTaken else { return }
        web.frame = place
        if web.pageZoom != fit { web.pageZoom = fit }
    }

    /// The page as large as the design, for a picture of it.
    private func takeFullSize() {
        web.frame = CGRect(origin: web.frame.origin, size: Self.paneSize)
        web.pageZoom = 1
    }

    override func draw(_ dirtyRect: NSRect) {
        ground.setFill()
        bounds.fill()
    }

    // MARK: - Seen (A203)

    /// Whether somebody can see the card: in a window on the screen, not minimized, not fully covered, and not hidden.
    var isSeen: Bool {
        guard let window, !isHiddenOrHasHiddenAncestor else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    /// What the page was told last: while nobody looks it draws no frame.
    private var isAsleep = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        guard let window else { return }
        for name in Self.seenNotifications { NotificationCenter.default.removeObserver(self, name: name, object: window) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            for name in Self.seenNotifications {
                NotificationCenter.default.addObserver(self, selector: #selector(seenMayHaveChanged(_:)), name: name, object: window)
            }
        }
        syncSleep()
    }

    override func viewDidHide() {
        super.viewDidHide()
        syncSleep()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncSleep()
    }

    private static let seenNotifications: [NSNotification.Name] = [
        NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
        NSWindow.willCloseNotification
    ]

    @objc private func seenMayHaveChanged(_ notification: Notification) {
        syncSleep(closing: notification.name == NSWindow.willCloseNotification)
    }

    private func syncSleep(closing: Bool = false) {
        let asleep = closing || !isSeen
        guard asleep != isAsleep, !isGone else { return }
        isAsleep = asleep
        tellSleep()
    }

    private func tellSleep() {
        web.evaluateJavaScript("window.keel ? keel.sleep(\(isAsleep)) : false", completionHandler: nil)
    }

    // MARK: - Drawing

    /// Draws this card; when several are asked for at once, the last one stays.
    func show(_ page: CardPage) {
        guard page != wanted else { return }
        wanted = page
        setAccessibilityLabel(page.options.alt)
        start()
    }

    /// Counts what changed besides the card: its ground, and whether it stands still.
    private var round = 0

    private func redraw() {
        drawn = nil
        round += 1
        start()
    }

    /// While the picture is taken nothing else is drawn: another style or a new price would come into it.
    private var isTaken = false

    private func start() {
        guard work == nil, !isGone, !isTaken else { return }
        work = Task { [weak self] in
            await self?.drawWhatIsWanted()
            self?.work = nil
        }
    }

    private func drawWhatIsWanted() async {
        while let page = wanted, page != drawn, !isGone {
            do {
                if loaded != page.style {
                    if drawn != nil { await coverUp() }
                    loaded = nil
                    guard await load(page.style) else { throw PictureError.notDrawn }
                    loaded = page.style
                }
                let round = round
                try await draw(page)
                guard !isGone else { return }
                guard round == self.round else { continue }
                drawn = page
                web.isHidden = false
                cover.isHidden = true
            } catch {
                guard !isGone else { return }
                log.failed("draw a card", error)
                // The same card is not tried again and again; the next one is.
                if wanted == page { wanted = nil }
                loaded = nil
            }
        }
        onDrawn?()
    }

    private func load(_ style: CardStyle) async -> Bool {
        guard let address = CardFiles.address(of: style) else { return false }
        return await withCheckedContinuation { continuation in
            loading = continuation
            web.load(URLRequest(url: address))
        }
    }

    private func draw(_ page: CardPage) async throws {
        let encoder = JSONEncoder()
        let card = String(decoding: try encoder.encode(page.card), as: UTF8.self)
        let options = String(decoding: try encoder.encode(page.options), as: UTF8.self)
        let look = ["ground": css(ground), "calm": standsStill] as [String: Any], wasAsleep = isAsleep
        _ = try await web.callAsyncJavaScript(
            "const drawn = await keel.show(JSON.parse(card), {...JSON.parse(options), ...look}); keel.sleep(asleep); return drawn",
            arguments: ["card": card, "options": options, "look": look, "asleep": wasAsleep], in: nil, contentWorld: .page
        )
        // Hidden or seen again while it was drawn: the page has just been told what was true before.
        if isAsleep != wasAsleep { tellSleep() }
    }

    private func css(_ color: NSColor) -> String {
        var seen: NSColor?
        effectiveAppearance.performAsCurrentDrawingAppearance { seen = color.usingColorSpace(.sRGB) }
        guard let seen else { return "transparent" }
        let parts = [seen.redComponent, seen.greenComponent, seen.blueComponent].map { String(Int($0 * 255 + 0.5)) }
        return "rgba(\(parts.joined(separator: ",")),\(Double((seen.alphaComponent * 1_000).rounded() / 1_000)))"
    }

    /// Comes back when the card that was asked for last stands in the page.
    func whenDrawn() async throws {
        while let work, !isGone { await work.value }
        guard drawn != nil, drawn == wanted, !isGone else { throw PictureError.notDrawn }
    }

    /// Ends the page and its process.
    func end() {
        isGone = true
        loading?.resume(returning: false)
        loading = nil
        web.navigationDelegate = nil
        web.stopLoading()
        web.configuration.userContentController.removeAllUserScripts()
        web.removeFromSuperview()
    }

    // MARK: - The Picture

    /// What is seen now, as a still picture over the page, so that nobody sees the page change behind it.
    private func coverUp() async {
        guard !web.isHidden, let image = try? await snapshot(web.bounds, scale: window?.backingScaleFactor ?? 2) else { return }
        cover.image = image
        cover.isHidden = false
    }

    /// The page in the light and in the dark, for the pictures of the window: a web view is not drawn into them.
    private var held: [String: NSImage] = [:]

    func holdStill() async throws {
        // Only a page in a window is drawn to its end.
        let window = Self.hiddenWindow(Self.paneSize), home = web.superview
        window.contentView?.addSubview(web)
        takeFullSize()
        web.frame.origin = .zero
        defer {
            home?.addSubview(web, positioned: .below, relativeTo: cover)
            window.close()
            needsLayout = true
        }
        var taken: [String: NSImage] = [:]
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            appearance = NSAppearance(named: name)
            redraw()
            try await whenDrawn()
            taken[css(ground)] = try await snapshot(CGRect(origin: .zero, size: Self.paneSize), scale: 2)
        }
        appearance = nil
        held = taken
        cover.image = held[css(ground)]
        cover.isHidden = false
    }

    /// Far outside every screen.
    static func hiddenWindow(_ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func snapshot(_ part: CGRect, scale: CGFloat) async throws -> NSImage {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = part
        configuration.afterScreenUpdates = true
        configuration.snapshotWidth = NSNumber(value: Double(part.width * scale / (window?.backingScaleFactor ?? 2)))
        return try await web.takeSnapshot(configuration: configuration)
    }

    /// The card from the front as an opaque `960 x 1360` PNG without an alpha channel.
    func picture() async throws -> Data {
        let captured = try await capturePicture()
        if let open = captured.openPixel {
            log.write(.app, "card-open-pixel", ["style": drawn?.style.number ?? 0, "x": open.x, "y": open.y, "alpha": Int(open.alpha)])
        }
        return captured.data
    }

    func capturePicture() async throws -> CapturedPicture {
        try await whenDrawn()
        isTaken = true
        let windowBacking = max(1, window?.backingScaleFactor ?? Self.pictureScale)
        let previousUnderPage = web.underPageBackgroundColor
        let home = web.superview
        var zoomWindow: NSWindow?
        await coverUp()
        if windowBacking < Self.pictureScale {
            let offscreenSize = CGSize(
                width: Self.cardSize.width * (Self.pictureScale / windowBacking),
                height: Self.cardSize.height * (Self.pictureScale / windowBacking)
            )
            let offscreen = Self.hiddenWindow(offscreenSize)
            offscreen.contentView?.addSubview(web)
            zoomWindow = offscreen
        }
        let actualBacking = max(1, web.window?.backingScaleFactor ?? windowBacking)
        let zoom = Self.pictureScale / actualBacking
        let captureSize = CGSize(width: Self.cardSize.width * zoom, height: Self.cardSize.height * zoom)
        if zoomWindow != nil || zoom > 1.001 {
            web.frame = CGRect(origin: .zero, size: captureSize)
            web.pageZoom = zoom
        } else {
            takeFullSize()
        }
        web.underPageBackgroundColor = .clear
        defer {
            web.underPageBackgroundColor = previousUnderPage
            if let zoomWindow {
                home?.addSubview(web, positioned: .below, relativeTo: cover)
                zoomWindow.close()
            }
            cover.isHidden = true
            isTaken = false
            needsLayout = true
            if wanted != drawn { start() }
        }
        _ = try await web.callAsyncJavaScript("return await keel.still(true)", arguments: [:], in: nil, contentWorld: .page)
        let taken: Result<Settled<[UInt8]>, any Error>
        do {
            taken = .success(try await inStrips(captureSize, backing: actualBacking))
        } catch {
            taken = .failure(error)
        }
        _ = try? await web.callAsyncJavaScript("return await keel.still(false)", arguments: [:], in: nil, contentWorld: .page)
        let settled = try taken.get()
        if settled.times > 2 || !settled.isSure {
            log.write(.app, "card-picture-again", ["style": drawn?.style.number ?? 0, "times": settled.times, "isSure": settled.isSure])
        }
        guard settled.isSure else { throw PictureError.notDrawn }
        return try Self.encodeOpaquePNG(settled.value, size: Self.picturePixels)
    }

    /// Strips one under the other: a full card (style 7) takes a busy computer so long that WebKit gives up in the middle of it.
    static let strips = 4

    private func inStrips(_ size: CGSize, backing: CGFloat) async throws -> Settled<[UInt8]> {
        let strip = CGSize(width: Self.picturePixels.width, height: Self.picturePixels.height / CGFloat(Self.strips))
        var whole: [UInt8] = [], times = 0, isSure = true
        for place in 0..<Self.strips {
            let configuration = WKSnapshotConfiguration()
            configuration.rect = CGRect(x: 0, y: size.height * CGFloat(place) / CGFloat(Self.strips), width: size.width, height: size.height / CGFloat(Self.strips))
            configuration.afterScreenUpdates = true
            configuration.snapshotWidth = NSNumber(value: Double(strip.width / backing))
            let settled = try await Self.settled(same: Self.isSame) {
                try Self.pixels(of: try await self.web.takeSnapshot(configuration: configuration), size: strip)
            }
            whole += settled.value
            times = max(times, settled.times)
            isSure = isSure && settled.isSure
        }
        return Settled(value: whole, times: times, isSure: isSure)
    }

    struct Settled<Value> {
        let value: Value
        let times: Int
        let isSure: Bool
    }

    /// While the computer is busy WebKit hands over a picture before everything in it is drawn: a card without its boat, or an empty one.
    /// A card that stands still looks the same every time, so its picture counts when two in a row are the same.
    static func settled<Value>(atMost most: Int = 6, same: (Value, Value) -> Bool, take: () async throws -> Value) async rethrows -> Settled<Value> {
        var last = try await take()
        for times in 2...max(2, most) {
            let next = try await take()
            if same(last, next) { return Settled(value: next, times: times, isSure: true) }
            last = next
        }
        return Settled(value: last, times: max(2, most), isSure: false)
    }

    private static func isSame(_ one: [UInt8], _ other: [UInt8]) -> Bool {
        one.count == other.count && one.withUnsafeBytes { a in other.withUnsafeBytes { b in memcmp(a.baseAddress!, b.baseAddress!, a.count) == 0 } }
    }

    /// Four bytes for each pixel, in sRGB.
    private static func pixels(of image: NSImage, size: CGSize) throws -> [UInt8] {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0,
              let drawn = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        else { throw PictureError.notWritten }

        // Normalize WebKit's snapshot to canonical sRGB so dark/light and 1x/2x outputs agree across screens.
        // If WebKit tagged CSS sRGB bytes with genericRGB or nil, retag them as sRGB instead of applying a gamma-1.8 shift.
        let sourceImage: CGImage
        if let srcSpace = drawn.colorSpace, (srcSpace.name as String?) == "kCGColorSpaceGenericRGB" || srcSpace.name == nil {
            sourceImage = drawn.copy(colorSpace: srgb) ?? drawn
        } else {
            sourceImage = drawn
        }

        let rgbaBytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: rgbaBytesPerRow * height)
        let didDraw = rgba.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                      data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rgbaBytesPerRow, space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  )
            else { return false }
            context.interpolationQuality = .high
            context.draw(sourceImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard didDraw else { throw PictureError.notWritten }
        return rgba
    }

    private static func encodeOpaquePNG(_ rgba: [UInt8], size: CGSize) throws -> CapturedPicture {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard rgba.count == width * height * 4, let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { throw PictureError.notWritten }

        var openPixel: OpenPixel?
        let rgbBytesPerRow = width * 3
        var rgb = Data(count: rgbBytesPerRow * height)
        rgb.withUnsafeMutableBytes { dstRaw in
            rgba.withUnsafeBytes { srcRaw in
                let dst = dstRaw.bindMemory(to: UInt8.self)
                let src = srcRaw.bindMemory(to: UInt8.self)
                var si = 0, di = 0
                for y in 0..<height {
                    for x in 0..<width {
                        let a = src[si + 3]
                        // WebKit GPU box-shadow compositing over a solid card can round alpha by 1 LSB (254/255); flag any truly open pixel (<= 253).
                        if openPixel == nil, a < 254 {
                            openPixel = OpenPixel(x: x, y: y, alpha: a)
                        }
                        dst[di] = src[si]
                        dst[di + 1] = src[si + 1]
                        dst[di + 2] = src[si + 2]
                        si += 4
                        di += 3
                    }
                }
            }
        }

        guard let provider = CGDataProvider(data: rgb as CFData),
              let opaqueImage = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: rgbBytesPerRow,
                  space: srgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { throw PictureError.notWritten }

        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            throw PictureError.notWritten
        }
        CGImageDestinationAddImage(destination, opaqueImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw PictureError.notWritten }
        return CapturedPicture(data: out as Data, openPixel: openPixel)
    }

    // MARK: - Loading

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.scheme == CardFiles.scheme ? .allow : .cancel)
    }

    private func finished(_ isLoaded: Bool) {
        loading?.resume(returning: isLoaded)
        loading = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finished(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finished(false) }

    /// The process of the page ended by itself: the card is drawn anew.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finished(false)
        (loaded, drawn) = (nil, nil)
        web.isHidden = true
        start()
    }
}
