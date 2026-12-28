import AppKit
import Foundation
import JavaScriptCore
import KeelTestSupport
import Testing
import WebKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// Permanent fast tests for A203 (card hover smoothness, filter hygiene, picture manifest, and pausing when hidden).
@Suite("A203: card hover and render hygiene", .serialized)
@MainActor
struct CardHoverA203Tests {

    // MARK: - 1. card.js never writes --hx, --hy, --hu, --hd to .hold (JavaScriptCore)

    @Test("A203: set, take, flat, tilt, pose never write --hx..--hd to .hold (JavaScriptCore)")
    func cardJSNeverWritesTiltVarsToHold() throws {
        let folder = try #require(CardFiles.folder)
        let cardJS = try String(contentsOf: folder.appendingPathComponent("card.js"), encoding: .utf8)

        let ctx = try #require(JSContext())
        var jsErrors: [String] = []
        ctx.exceptionHandler = { _, exception in
            jsErrors.append(exception?.toString() ?? "unknown JS error")
        }

        // Lightweight DOM stand-in that records every style.setProperty / style.removeProperty call.
        let harness = """
        const globalThisObj = this;
        const styleOps = [];
        const rafQueue = [];

        class MockClassList {
          constructor(el) { this.el = el; this._set = new Set(); }
          _sync(str) { this._set = new Set((str || '').trim().split(/\\s+/).filter(Boolean)); }
          _write() { this.el._attrs.set('class', [...this._set].join(' ')); }
          add(...cs) { cs.forEach(c => this._set.add(c)); this._write(); }
          remove(...cs) { cs.forEach(c => this._set.delete(c)); this._write(); }
          toggle(c, on) {
            const want = on === undefined ? !this._set.has(c) : !!on;
            if (want) this._set.add(c); else this._set.delete(c);
            this._write();
            return want;
          }
          contains(c) { return this._set.has(c); }
        }

        class MockStyle {
          constructor(el) { this.el = el; this._map = new Map(); this.cssText = ''; this.background = ''; this.display = ''; }
          setProperty(name, value) {
            this._map.set(name, String(value));
            styleOps.push({ op: 'set', tag: this.el.localName, cls: this.el.getAttribute('class') || '', name, value: String(value) });
          }
          removeProperty(name) {
            this._map.delete(name);
            styleOps.push({ op: 'remove', tag: this.el.localName, cls: this.el.getAttribute('class') || '', name, value: '' });
          }
          getPropertyValue(name) { return this._map.get(name) || ''; }
        }

        class MockNode {
          constructor(nodeType) { this.nodeType = nodeType; this.parentElement = null; this.childNodes = []; }
        }

        class MockText extends MockNode {
          constructor(data) { super(3); this.data = String(data); }
          get textContent() { return this.data; }
        }

        class MockElement extends MockNode {
          constructor(tag, ns) {
            super(1);
            this.localName = tag;
            this.tagName = tag.toUpperCase();
            this.namespaceURI = ns || 'http://www.w3.org/1999/xhtml';
            this._attrs = new Map();
            this.classList = new MockClassList(this);
            this.style = new MockStyle(this);
            this._listeners = new Map();
            this.offsetHeight = 680;
          }
          get attributes() {
            return [...this._attrs.entries()].map(([name, value]) => ({ name, value }));
          }
          setAttribute(name, value) {
            this._attrs.set(name, String(value));
            if (name === 'class') this.classList._sync(String(value));
          }
          getAttribute(name) { return this._attrs.has(name) ? this._attrs.get(name) : null; }
          get textContent() {
            return this.childNodes.map(c => c.textContent || '').join('');
          }
          set textContent(v) {
            this.childNodes = v ? [new MockText(v)] : [];
          }
          append(...nodes) {
            for (const n of nodes) {
              const child = typeof n === 'string' ? new MockText(n) : n;
              child.parentElement = this;
              this.childNodes.push(child);
            }
          }
          insertBefore(node, ref) {
            node.parentElement = this;
            const i = this.childNodes.indexOf(ref);
            if (i < 0) this.childNodes.push(node); else this.childNodes.splice(i, 0, node);
          }
          replaceChildren(...nodes) {
            this.childNodes = [];
            this.append(...nodes);
          }
          cloneNode(deep) {
            const c = new MockElement(this.localName, this.namespaceURI);
            for (const [k, v] of this._attrs.entries()) c.setAttribute(k, v);
            if (deep) this.childNodes.forEach(ch => c.append(ch.nodeType === 3 ? new MockText(ch.data) : ch.cloneNode(true)));
            return c;
          }
          addEventListener(type, fn) {
            if (!this._listeners.has(type)) this._listeners.set(type, []);
            this._listeners.get(type).push(fn);
          }
          dispatchEvent(ev) {
            ev.currentTarget = this;
            (this._listeners.get(ev.type) || []).forEach(fn => fn(ev));
          }
          getBoundingClientRect() { return { left: 28, top: 57, width: 441.6, height: 625.6, right: 469.6, bottom: 682.6 }; }
          _matchesSimple(sel) {
            const parts = sel.trim().split(/\\s+/);
            const last = parts[parts.length - 1];
            const classes = [...last.matchAll(/\\.([a-zA-Z0-9_-]+)/g)].map(m => m[1]);
            const tagMatch = last.match(/^([a-zA-Z0-9_-]+)/);
            if (tagMatch && this.localName !== tagMatch[1]) return false;
            if (!classes.every(c => this.classList.contains(c))) return false;
            if (parts.length === 1) return true;
            let p = this.parentElement;
            const prefix = parts.slice(0, -1).join(' ');
            while (p) {
              if (p._matchesSimple && p._matchesSimple(prefix)) return true;
              p = p.parentElement;
            }
            return false;
          }
          matches(selector) {
            return selector.split(',').some(s => this._matchesSimple(s));
          }
          querySelectorAll(selector) {
            const out = [];
            const walk = node => {
              for (const ch of node.childNodes) {
                if (ch.nodeType === 1) {
                  if (ch.matches(selector)) out.push(ch);
                  walk(ch);
                }
              }
            };
            walk(this);
            return out;
          }
          querySelector(selector) { return this.querySelectorAll(selector)[0] || null; }
          get children() { return this.childNodes.filter(n => n.nodeType === 1); }
          get ownerDocument() { return document; }
          contains(node) { for (let n = node; n; n = n.parentElement) if (n === this) return true; return false; }
          getAnimations() { return []; }
        }

        // Build card template: .cd-r > section.cd-c.hold.h-gloss.h-foil > (.h-near, .qc30-pct, .hold-g, .hold-s, .hold-f)
        const tplContent = new MockElement('template-content');
        const cdR = new MockElement('div'); cdR.setAttribute('class', 'cd-r');
        const sec = new MockElement('section'); sec.setAttribute('class', 'cd-c qc30-card hold h-gloss h-foil {{cards.sh}}');
        const near = new MockElement('div'); near.setAttribute('class', 'h-near');
        const pct = new MockElement('div'); pct.setAttribute('class', 'qc30-pct');
        const hg = new MockElement('i'); hg.setAttribute('class', 'hold-g');
        const hs = new MockElement('i'); hs.setAttribute('class', 'hold-s');
        const hf = new MockElement('i'); hf.setAttribute('class', 'hold-f');
        sec.append(near, pct, hg, hs, hf);
        cdR.append(sec);
        tplContent.append(cdR);

        const stageEl = new MockElement('div'); stageEl.setAttribute('id', 'stage');
        const styleJsonEl = new MockElement('script'); styleJsonEl.textContent = JSON.stringify({ n: 30, calm: true, x: {}, m: {}, tilt: ['.qc30-pct'] });
        const cardTplEl = new MockElement('template'); cardTplEl.content = tplContent;
        const headEl = new MockElement('head');
        const bodyEl = new MockElement('body'); bodyEl.setAttribute('class', 'keel');
        const docEl = new MockElement('html');

        const document = {
          documentElement: docEl,
          head: headEl,
          body: bodyEl,
          hidden: false,
          fonts: { ready: Promise.resolve() },
          getElementById(id) {
            if (id === 'stage') return stageEl;
            if (id === 'style') return styleJsonEl;
            if (id === 'card') return cardTplEl;
            return null;
          },
          createElement(tag) {
            if (tag === 'canvas') {
              return { getContext() { return { font: '', measureText(t) { return { width: t.length * 60 }; } }; } };
            }
            return new MockElement(tag);
          },
          createElementNS(ns, tag) { return new MockElement(tag, ns); },
          addEventListener() {}
        };
        const window = globalThisObj;
        window.document = document;
        function matchMedia() { return { matches: false, addEventListener() {} }; }
        function getComputedStyle() { return { getPropertyValue(k) { return k === '--edge' ? '#8FA6CF' : ''; }, visibility: 'visible', overflowX: 'visible' }; }
        function requestAnimationFrame(fn) { rafQueue.push(fn); return rafQueue.length; }
        function setTimeout(fn) { fn(); return 1; }
        const NodeFilter = { SHOW_TEXT: 4 };
        """

        ctx.evaluateScript(harness)
        ctx.evaluateScript(cardJS)
        // Verify card.js loaded cleanly with no JS exceptions.
        // Note: JavaScriptCore Promise microtasks settle synchronously when we drive via JS.
        let testScript = """
        (function() {
          const cardData = {
            title: 'NVDA', sub: 'NVIDIA Corp', tag: '', unit: 'USD', res: '',
            l1: 'Bought at', v1: '100.00', l2: 'Sold at', v2: '120.00',
            l3: 'Held', n3: '20', u3: ' days', v3: '20 days', h3: '',
            qty: '100 shares', qk: 'Shares', from: 'Sep 1, 2026', to: 'Sep 21, 2026',
            span: 'Sep 1 → Sep 21, 2026', date: 'Sep 21, 2026', pct: 20.0,
            num: ['+', '20.0%'], amtText: '+1,998.00', amt: 1998.0,
            named: true, prices: true, live: false, short: false, wait: false,
            path: { a: 100, b: 120, wait: false }
          };
          const opts = { amt: true, qty: true, zh: false, paper: '', p1: '', p2: '', p3: '', words: 'Steady', x: {}, alt: 'card', ground: 'rgb(30,30,34)', calm: false };

          // Initial render (sync DOM setup happens before first await inside keel.show)
          keel.show(cardData, opts);
          const hold = stageEl.querySelector('.hold');
          const wrap = stageEl.querySelector('.hold-wrap');
          if (!hold || !wrap) return JSON.stringify({ error: 'missing .hold or .hold-wrap after show' });

          const tiltVars = new Set(['--hx', '--hy', '--hu', '--hd']);
          const isHoldItself = op => {
            const cs = op.cls.split(/\\s+/);
            return cs.includes('hold') && !cs.includes('hold-wrap');
          };
          const hasClass = (op, c) => op.cls.split(/\\s+/).includes(c);

          function recordPhase(name, fn) {
            styleOps.length = 0;
            fn();
            const tiltOps = styleOps.filter(o => tiltVars.has(o.name));
            const onHold = tiltOps.filter(isHoldItself);
            const targets = {
              wrap: [...new Set(tiltOps.filter(o => hasClass(o, 'hold-wrap')).map(o => o.op + ':' + o.name))].sort(),
              g: [...new Set(tiltOps.filter(o => hasClass(o, 'hold-g')).map(o => o.op + ':' + o.name))].sort(),
              s: [...new Set(tiltOps.filter(o => hasClass(o, 'hold-s')).map(o => o.op + ':' + o.name))].sort(),
              f: [...new Set(tiltOps.filter(o => hasClass(o, 'hold-f')).map(o => o.op + ':' + o.name))].sort(),
              near: [...new Set(tiltOps.filter(o => hasClass(o, 'h-near')).map(o => o.op + ':' + o.name))].sort(),
              pct30: [...new Set(tiltOps.filter(o => hasClass(o, 'qc30-pct')).map(o => o.op + ':' + o.name))].sort()
            };
            const poly = stageEl.querySelector('.hold-edge polygon');
            return { name, onHoldCount: onHold.length, onHoldSample: onHold.slice(0, 4), targets, polyPoints: poly ? poly.getAttribute('points') : null };
          }

          const results = [];

          // 1. set (pointer enter + move + spring rAF frames)
          results.push(recordPhase('set', () => {
            rafQueue.length = 0;
            hold.dispatchEvent({ type: 'mouseenter', clientX: 380, clientY: 200 });
            hold.dispatchEvent({ type: 'mousemove', clientX: 400, clientY: 220 });
            let t = 16;
            for (let i = 0; i < 4 && rafQueue.length > 0; i++) {
              const fn = rafQueue.shift();
              fn(t);
              t += 16;
            }
          }));

          // 2. tilt
          results.push(recordPhase('tilt', () => {
            keel.tilt(0.7, -0.5, 1, 0);
          }));

          // 3. pose
          const hasPose = typeof keel.pose === 'function';
          results.push(recordPhase('pose', () => {
            if (hasPose) keel.pose(0.25, 1);
          }));

          // 4. take (another card via show while tilted so HOLD.take transfers state to the new DOM; the same card would stay in the page, A219)
          results.push(recordPhase('take', () => {
            keel.show(cardData, { ...opts, zh: true });
          }));

          // 5. flat (still(true))
          results.push(recordPhase('flat', () => {
            keel.still(true);
          }));

          return JSON.stringify({ hasPose, results });
        })();
        """

        let raw = try #require(ctx.evaluateScript(testScript)?.toString())
        #expect(jsErrors.isEmpty, "JS errors: \(jsErrors.joined(separator: "; "))")

        struct PhaseTargets: Decodable {
            let wrap: [String]
            let g: [String]
            let s: [String]
            let f: [String]
            let near: [String]
            let pct30: [String]
        }
        struct PhaseResult: Decodable {
            let name: String
            let onHoldCount: Int
            let targets: PhaseTargets
            let polyPoints: String?
        }
        struct Report: Decodable {
            let error: String?
            let hasPose: Bool?
            let results: [PhaseResult]?
        }

        let report = try JSONDecoder().decode(Report.self, from: Data(raw.utf8))
        #expect(report.error == nil, "Harness error: \(report.error ?? "")")
        #expect(report.hasPose == true, "card.js must expose keel.pose so pose is testable and goes through the same path")

        let expectedSet = ["set:--hd", "set:--hu", "set:--hx", "set:--hy"]
        let expectedRemove = ["remove:--hd", "remove:--hu", "remove:--hx", "remove:--hy"]

        for phase in try #require(report.results) {
            #expect(phase.onHoldCount == 0, "\(phase.name) wrote --hx..--hd to .hold (\(phase.onHoldCount) calls)")
            let want = phase.name == "flat" ? expectedRemove : expectedSet
            #expect(phase.targets.wrap == want, "\(phase.name) .hold-wrap got \(phase.targets.wrap)")
            #expect(phase.targets.g == want, "\(phase.name) .hold-g got \(phase.targets.g)")
            #expect(phase.targets.s == want, "\(phase.name) .hold-s got \(phase.targets.s)")
            #expect(phase.targets.f == want, "\(phase.name) .hold-f got \(phase.targets.f)")
            #expect(phase.targets.near == want, "\(phase.name) .h-near got \(phase.targets.near)")
            #expect(phase.targets.pct30 == want, "\(phase.name) .qc30-pct got \(phase.targets.pct30)")
            if phase.name == "flat" {
                #expect((phase.polyPoints ?? "").isEmpty, "flat must clear .hold-edge polygon points")
            } else {
                #expect(!(phase.polyPoints ?? "").isEmpty, "\(phase.name) must update .hold-edge polygon points")
            }
        }
    }

    // MARK: - 2. No page has an SVG filter, filter:, or backdrop-filter in a piece drawn at every frame

    private final class TreeNode {
        let tag: String
        let attrs: [String: String]
        let classes: Set<String>
        weak var parent: TreeNode?
        var children: [TreeNode] = []

        init(tag: String, attrs: [String: String], parent: TreeNode?) {
            self.tag = tag
            self.attrs = attrs
            let rawClass = attrs["class"] ?? ""
            self.classes = Set(rawClass.split(whereSeparator: \.isWhitespace).map(String.init))
            self.parent = parent
        }

        var descriptor: String {
            let cls = attrs["class"].map { $0.isEmpty ? "" : ".\($0.replacingOccurrences(of: " ", with: "."))" } ?? ""
            return "<\(tag)\(cls)>"
        }

        var enclosingSVG: TreeNode? {
            var cur: TreeNode? = self
            while let n = cur {
                if n.tag == "svg" { return n }
                cur = n.parent
            }
            return nil
        }
    }

    private struct CSSRule {
        let selectors: [String]
        let declarations: String
    }

    private static func parseTemplateTree(_ html: String) -> TreeNode {
        let root = TreeNode(tag: "template", attrs: [:], parent: nil)
        guard let startRange = html.range(of: "<template id=\"card\">"),
              let endRange = html.range(of: "</template>", range: startRange.upperBound..<html.endIndex)
        else { return root }
        let body = String(html[startRange.upperBound..<endRange.lowerBound])
        let voidTags: Set<String> = ["img", "br", "hr", "input", "meta", "link", "source"]
        let tagRegex = try! NSRegularExpression(pattern: "<(/?)([a-zA-Z0-9_-]+)([^>]*?)(/?)>", options: [.dotMatchesLineSeparators])
        let attrRegex = try! NSRegularExpression(pattern: "([a-zA-Z0-9_:-]+)\\s*=\\s*\"([^\"]*)\"")
        var stack: [TreeNode] = [root]
        let nsBody = body as NSString
        for match in tagRegex.matches(in: body, range: NSRange(location: 0, length: nsBody.length)) {
            let isClose = nsBody.substring(with: match.range(at: 1)) == "/"
            let tag = nsBody.substring(with: match.range(at: 2)).lowercased()
            let rawAttrs = nsBody.substring(with: match.range(at: 3))
            let isSelfClosing = nsBody.substring(with: match.range(at: 4)) == "/" || voidTags.contains(tag)
            if isClose {
                while stack.count > 1 {
                    let popped = stack.removeLast()
                    if popped.tag == tag { break }
                }
            } else {
                var attrs: [String: String] = [:]
                let nsAttrs = rawAttrs as NSString
                for am in attrRegex.matches(in: rawAttrs, range: NSRange(location: 0, length: nsAttrs.length)) {
                    attrs[nsAttrs.substring(with: am.range(at: 1)).lowercased()] = nsAttrs.substring(with: am.range(at: 2))
                }
                let node = TreeNode(tag: tag, attrs: attrs, parent: stack.last)
                stack.last?.children.append(node)
                if !isSelfClosing { stack.append(node) }
            }
        }
        return root
    }

    private static func parseActiveCSSRules(_ html: String) -> [CSSRule] {
        guard let sStart = html.range(of: "<style>"),
              let sEnd = html.range(of: "</style>", range: sStart.upperBound..<html.endIndex)
        else { return [] }
        var css = String(html[sStart.upperBound..<sEnd.lowerBound])
        // Strip CSS comments.
        css = css.replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: "", options: .regularExpression)
        // Strip @keyframes and @media blocks (prefers-reduced-motion resets).
        func stripAtBlocks(_ text: String) -> String {
            var out = ""
            var i = text.startIndex
            while i < text.endIndex {
                if text[i] == "@" {
                    if let open = text[i...].firstIndex(of: "{") {
                        var depth = 1
                        var j = text.index(after: open)
                        while j < text.endIndex && depth > 0 {
                            if text[j] == "{" { depth += 1 } else if text[j] == "}" { depth -= 1 }
                            j = text.index(after: j)
                        }
                        i = j
                        continue
                    }
                }
                out.append(text[i])
                i = text.index(after: i)
            }
            return out
        }
        let flat = stripAtBlocks(css)
        let ruleRegex = try! NSRegularExpression(pattern: "([^{}]+)\\{([^{}]*)\\}")
        let nsFlat = flat as NSString
        var rules: [CSSRule] = []
        for m in ruleRegex.matches(in: flat, range: NSRange(location: 0, length: nsFlat.length)) {
            let selText = nsFlat.substring(with: m.range(at: 1))
            let decls = nsFlat.substring(with: m.range(at: 2))
            let sels = selText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !sels.isEmpty { rules.append(CSSRule(selectors: sels, declarations: decls)) }
        }
        return rules
    }

    private static func selectorMatches(_ rawSelector: String, node: TreeNode) -> Bool {
        // Ignore .still, .calm, and pseudo-elements.
        if rawSelector.contains(".still") || rawSelector.contains(".calm") || rawSelector.contains("::") { return false }
        // Strip outer wrapper prefixes that exist outside <template> (.keel, .cd-box, .cd-<n>).
        let cleaned = rawSelector
            .replacingOccurrences(of: "\\s*>\\s*", with: " > ", options: .regularExpression)
            .replacingOccurrences(of: ":not\\([^)]*\\)", with: "", options: .regularExpression)
            .replacingOccurrences(of: ":[a-zA-Z0-9_-]+(\\([^)]*\\))?", with: "", options: .regularExpression)
        let rawTokens = cleaned.split(whereSeparator: \.isWhitespace).map(String.init)
        var parts: [(combinator: String, simple: String)] = []
        var pendingCombinator = " "
        for tok in rawTokens {
            if tok == ">" {
                pendingCombinator = ">"
                continue
            }
            // Skip ancestors outside the template (.keel, .cd-box, .cd-1..30).
            if tok == ".keel" || tok == ".cd-box" || tok.range(of: "^\\.cd-\\d+$", options: .regularExpression) != nil {
                pendingCombinator = " "
                continue
            }
            parts.append((pendingCombinator, tok))
            pendingCombinator = " "
        }
        guard !parts.isEmpty else { return false }

        func simpleMatches(_ simple: String, _ n: TreeNode) -> Bool {
            if simple == "*" { return true }
            let withoutAttrs = simple.replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression)
            var rem = withoutAttrs[...]
            var wantTag: String?
            if let first = rem.first, first != "." && first != "#" {
                let end = rem.firstIndex(where: { $0 == "." || $0 == "#" }) ?? rem.endIndex
                wantTag = String(rem[..<end]).lowercased()
                rem = rem[end...]
            }
            if let wantTag, wantTag != n.tag { return false }
            while !rem.isEmpty {
                let marker = rem.removeFirst()
                let end = rem.firstIndex(where: { $0 == "." || $0 == "#" }) ?? rem.endIndex
                let ident = String(rem[..<end])
                rem = rem[end...]
                if marker == "." {
                    if !n.classes.contains(ident) { return false }
                } else if marker == "#" {
                    if n.attrs["id"] != ident { return false }
                }
            }
            return true
        }

        func matchAt(_ idx: Int, _ n: TreeNode) -> Bool {
            guard simpleMatches(parts[idx].simple, n) else { return false }
            if idx == 0 { return true }
            let comb = parts[idx].combinator
            if comb == ">" {
                guard let p = n.parent else { return false }
                return matchAt(idx - 1, p)
            } else {
                var p = n.parent
                while let ancestor = p {
                    if matchAt(idx - 1, ancestor) { return true }
                    p = ancestor.parent
                }
                return false
            }
        }
        return matchAt(parts.count - 1, node)
    }

    private static func activeCSSFilter(in declarations: String) -> String? {
        for rawDecl in declarations.split(separator: ";") {
            let parts = rawDecl.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let prop = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let val = parts[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if (prop == "filter" || prop == "backdrop-filter" || prop == "-webkit-backdrop-filter"),
               !val.isEmpty, val != "none", val != "none!important" {
                return "\(prop): \(parts[1].trimmingCharacters(in: .whitespacesAndNewlines))"
            }
        }
        return nil
    }

    private static func declarations(_ text: String) -> [(String, String)] {
        text.split(separator: ";").compactMap { raw in
            let parts = raw.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return (parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// The properties each `@keyframes` of a page changes.
    private static func keyframes(_ html: String) -> [String: Set<String>] {
        guard let sStart = html.range(of: "<style>"), let sEnd = html.range(of: "</style>", range: sStart.upperBound..<html.endIndex) else { return [:] }
        let css = String(html[sStart.upperBound..<sEnd.lowerBound]) as NSString
        let head = try! NSRegularExpression(pattern: "@keyframes\\s+([a-zA-Z0-9_-]+)\\s*\\{")
        var out: [String: Set<String>] = [:]
        for m in head.matches(in: css as String, range: NSRange(location: 0, length: css.length)) {
            var depth = 1, i = m.range.location + m.range.length
            let start = i
            while i < css.length, depth > 0 {
                let c = css.character(at: i)
                if c == 123 { depth += 1 } else if c == 125 { depth -= 1 }
                i += 1
            }
            let body = css.substring(with: NSRange(location: start, length: max(0, i - 1 - start)))
            var props: Set<String> = []
            for inner in body.components(separatedBy: "{").dropFirst() {
                for (k, _) in declarations(inner.components(separatedBy: "}").first ?? "") { props.insert(k) }
            }
            out[css.substring(with: m.range(at: 1))] = props
        }
        return out
    }

    /// The names of the animations that run on a node (rules and its own style), `none` left out.
    private static func animationNames(_ node: TreeNode, rules: [CSSRule], frames: [String: Set<String>]) -> [String] {
        var names: [String] = []
        var bodies = rules.filter { $0.selectors.contains(where: { selectorMatches($0, node: node) }) }.map(\.declarations)
        if let own = node.attrs["style"] { bodies.append(own) }
        for body in bodies {
            for (k, v) in declarations(body) where k == "animation" || k == "animation-name" {
                if v.lowercased().hasPrefix("none") { names = []; continue }
                names += v.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init).filter { frames[$0] != nil }
            }
        }
        return names
    }

    private static func willChangeTransform(_ node: TreeNode, rules: [CSSRule]) -> Bool {
        var bodies = rules.filter { $0.selectors.contains(where: { selectorMatches($0, node: node) }) }.map(\.declarations)
        if let own = node.attrs["style"] { bodies.append(own) }
        return bodies.contains { body in declarations(body).contains { $0.0 == "will-change" && $0.1.contains("transform") } }
    }

    private static func usesTiltVariable(_ node: TreeNode, rules: [CSSRule]) -> Bool {
        if node.classes.contains("hold") || node.classes.contains("cd-r") { return false }
        return rules.contains { rule in
            (rule.declarations.contains("var(--hx") || rule.declarations.contains("var(--hy") || rule.declarations.contains("var(--hu")
                || rule.declarations.contains("var(--hd")) && rule.selectors.contains(where: { selectorMatches($0, node: node) })
        }
    }

    /// A piece is drawn at every frame when what changes in it is not only the place of a layer of the compositor of its own:
    /// the light, the shine and the foil over the card, the shadow of the outer box, a figure that is moved by the pointer or by a
    /// small animation inside an `svg` (no child of an `svg` gets a layer of its own), or one that is moved without a layer.
    /// What is drawn again is everything that lies in the same layer. No filter may stand there.
    @Test("A203: no page has an SVG filter, filter:, or backdrop-filter in a piece drawn at every frame")
    func noFilterInAnyPerFramePiece() throws {
        let folder = try #require(CardFiles.folder)
        var violations: [String] = []
        let accelerated: Set<String> = ["transform", "translate", "rotate", "scale", "opacity"]

        for style in CardStyle.all {
            let html = try String(contentsOf: folder.appendingPathComponent("s\(style.number).html"), encoding: .utf8)
            let root = Self.parseTemplateTree(html)
            let rules = Self.parseActiveCSSRules(html)
            let frames = Self.keyframes(html)

            var all: [TreeNode] = []
            func collect(_ n: TreeNode) {
                all.append(n)
                n.children.forEach(collect)
            }
            collect(root)
            var byId: [String: TreeNode] = [:]
            for n in all { if let id = n.attrs["id"] { byId[id] = n } }

            func insideSVG(_ n: TreeNode) -> Bool { n.parent?.enclosingSVG != nil }
            func animatesOnlyLayers(_ n: TreeNode) -> Bool {
                let names = Self.animationNames(n, rules: rules, frames: frames)
                return !names.isEmpty && names.allSatisfy { (frames[$0] ?? []).isSubset(of: accelerated) }
            }
            /// A layer of the compositor of its own: the outer box (a 3D transform), `will-change: transform`, or an animation of the
            /// place or the opacity of a box. A child of an `svg` never is one.
            func isLayer(_ n: TreeNode) -> Bool {
                guard n.tag != "template", !insideSVG(n) else { return false }
                return n.classes.contains("cd-r") || Self.willChangeTransform(n, rules: rules) || animatesOnlyLayers(n)
            }
            var layer: [ObjectIdentifier: Bool] = [:]
            for n in all { layer[ObjectIdentifier(n)] = isLayer(n) }

            var dirty: [(TreeNode, String)] = []
            for n in all where n.tag != "template" {
                let own = layer[ObjectIdentifier(n)] ?? false
                if n.classes.contains("hold-g") || n.classes.contains("hold-s") || n.classes.contains("hold-f") {
                    dirty.append((n, "light over the card"))
                } else if n.classes.contains("cd-r") {
                    dirty.append((n, "shadow of the outer box"))
                } else if n.classes.contains("h-near"), !own {
                    dirty.append((n, "moved by the pointer"))
                } else if Self.usesTiltVariable(n, rules: rules), !n.classes.contains("h-near") {
                    dirty.append((n, "drawn with the pointer's place"))
                } else if !Self.animationNames(n, rules: rules, frames: frames).isEmpty, !(own && animatesOnlyLayers(n)) {
                    dirty.append((n, "small animation"))
                }
            }

            func layerOf(_ n: TreeNode) -> TreeNode {
                var cur: TreeNode? = n
                while let c = cur {
                    if layer[ObjectIdentifier(c)] == true { return c }
                    if c.parent == nil { return c }
                    cur = c.parent
                }
                return n
            }
            func paintedWith(_ l: TreeNode) -> [TreeNode] {
                var out: [TreeNode] = [l]
                func go(_ n: TreeNode) {
                    // what stands in these is drawn only where something refers to it, which `referencesFilter` follows
                    for ch in n.children where layer[ObjectIdentifier(ch)] != true && !["defs", "symbol", "mask", "clipPath", "pattern", "marker", "filter"].contains(ch.tag) {
                        out.append(ch)
                        go(ch)
                    }
                }
                go(l)
                return out
            }
            func referencesFilter(_ n: TreeNode, _ seen: Set<String> = []) -> Bool {
                var stack = [n]
                while let x = stack.popLast() {
                    if let f = x.attrs["filter"], !f.isEmpty, f != "none" { return true }
                    if let st = x.attrs["style"], Self.activeCSSFilter(in: st) != nil { return true }
                    for key in ["href", "xlink:href"] {
                        if let h = x.attrs[key], h.hasPrefix("#"), !seen.contains(h), let t = byId[String(h.dropFirst())],
                           referencesFilter(t, seen.union([h])) { return true }
                    }
                    if let m = x.attrs["mask"], let r = m.range(of: "url\\(#([^)]+)\\)", options: .regularExpression) {
                        let id = String(m[r].dropFirst(5).dropLast())
                        if !seen.contains(id), let t = byId[id], referencesFilter(t, seen.union([id])) { return true }
                    }
                    stack += x.children
                }
                return false
            }

            // card.js gives the four numbers to the light, to `.h-near` and to what the page names in `tilt`; anything else would stand still
            struct Named: Decodable { var tilt: [String]? }
            let json = try #require(html.range(of: "id=\"style\">[^<]*", options: .regularExpression))
            let named = try JSONDecoder().decode(Named.self, from: Data(html[json].dropFirst("id=\"style\">".count).utf8)).tilt ?? []
            for n in all where Self.usesTiltVariable(n, rules: rules) && n.classes.isDisjoint(with: ["cd-r", "hold", "hold-g", "hold-s", "hold-f", "h-near"]) {
                #expect(named.contains { Self.selectorMatches($0, node: n) }, "s\(style.number) \(n.descriptor) is drawn with the pointer's place, which card.js does not give it")
            }

            var reported: Set<String> = []
            for (d, why) in dirty {
                let l = layerOf(d)
                for n in paintedWith(l) where n.tag != "filter" && n.tag != "defs" {
                    var hit: String?
                    if let f = n.attrs["filter"], !f.isEmpty, f != "none" { hit = "filter=\"\(f)\"" }
                    if hit == nil, let st = n.attrs["style"], let h = Self.activeCSSFilter(in: st) { hit = "style \(h)" }
                    if hit == nil {
                        for rule in rules {
                            if let h = Self.activeCSSFilter(in: rule.declarations), rule.selectors.contains(where: { Self.selectorMatches($0, node: n) }) {
                                hit = "CSS \(h)"
                                break
                            }
                        }
                    }
                    if hit == nil, n.tag == "use" || n.attrs["mask"] != nil, referencesFilter(n) { hit = "refers to a filter" }
                    guard let hit else { continue }
                    let line = "s\(style.number) \(n.descriptor): \(hit), drawn with \(d.descriptor) (\(why)) in the layer of \(l.descriptor)"
                    if reported.insert(line).inserted { violations.append(line) }
                }
            }
        }

        #expect(violations.isEmpty, "\(violations.count) filter(s) in pieces drawn at every frame:\n\(violations.prefix(40).joined(separator: "\n"))")
    }

    // MARK: - 3. Picture manifest & 6 MB size budget

    @Test("A203: every picture named by a card page exists, none is left over, and added pictures stay under 6 MB")
    func cardPicturesManifestAndSizeBudget() throws {
        let folder = try #require(CardFiles.folder)
        var baseNames: Set<String> = ["card.js"]
        for style in CardStyle.all {
            baseNames.insert("s\(style.number).html")
            baseNames.insert("t\(style.number)-en.jpg")
            baseNames.insert("t\(style.number)-zh.jpg")
        }

        let imgRefRegex = try NSRegularExpression(pattern: "(?:src|href|xlink:href)\\s*=\\s*\"([^\"]+)\"|url\\(([^)]+)\\)")
        let dataImageRegex = try NSRegularExpression(pattern: "data:image/[a-zA-Z0-9+.-]+;base64,([A-Za-z0-9+/=\\s]+)")
        var namedPictures: Set<String> = []
        var embeddedDataBytes = 0

        for style in CardStyle.all {
            let html = try String(contentsOf: folder.appendingPathComponent("s\(style.number).html"), encoding: .utf8)
            let nsHTML = html as NSString
            for match in imgRefRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) {
                let raw: String
                if match.range(at: 1).location != NSNotFound {
                    raw = nsHTML.substring(with: match.range(at: 1))
                } else {
                    raw = nsHTML.substring(with: match.range(at: 2)).trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
                }
                if raw.isEmpty || raw.hasPrefix("#") || raw.hasPrefix("data:") || raw == "card.js" || raw.contains("{{") { continue }
                let fileName: String
                if raw.hasPrefix("keel-card://cards/") {
                    fileName = String(raw.dropFirst("keel-card://cards/".count))
                } else {
                    fileName = raw
                }
                namedPictures.insert(fileName)
            }
            for match in dataImageRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) {
                embeddedDataBytes += match.range(at: 0).length
            }
        }

        let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        let actualNames = Set(entries.map(\.lastPathComponent))
        let extraFiles = actualNames.subtracting(baseNames)

        let missing = namedPictures.subtracting(actualNames)
        #expect(missing.isEmpty, "Card pages reference missing picture(s): \(missing.sorted())")

        let leftover = extraFiles.subtracting(namedPictures)
        #expect(leftover.isEmpty, "Unreferenced picture file(s) left over in Resources/Cards: \(leftover.sorted())")

        var addedFileBytes = 0
        for name in namedPictures.sorted() {
            let url = folder.appendingPathComponent(name)
            let data = try Data(contentsOf: url)
            #expect(data.count > 16, "\(name) is empty")
            let isPNG = data.prefix(8).elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            let isJPG = data.prefix(2).elementsEqual([0xFF, 0xD8])
            let isWebP = data.count >= 12 && data.prefix(4).elementsEqual("RIFF".utf8) && data[8..<12].elementsEqual("WEBP".utf8)
            #expect(isPNG || isJPG || isWebP, "\(name) is not a valid PNG/JPEG/WebP image")
            addedFileBytes += data.count
        }

        let totalAdded = addedFileBytes + embeddedDataBytes
        let limit = 6 * 1024 * 1024
        #expect(totalAdded < limit, "Added pictures total \(totalAdded) bytes (files=\(addedFileBytes), dataURI=\(embeddedDataBytes)), exceeds 6 MB (\(limit))")
    }

    // MARK: - 4. Sheet closed, hidden, minimized, or fully covered draws no frame and resumes when seen again

    private final class OcclusionTestableWindow: NSWindow {
        var simulatedMiniaturized = false
        var simulatedOccluded = false
        /// Taken off the screen. Not by `orderOut`: once a test with a pretended user has run, that does nothing in this process.
        var isGone = false

        override var isVisible: Bool { !isGone && super.isVisible }
        override var isMiniaturized: Bool { simulatedMiniaturized || super.isMiniaturized }
        /// A process of tests is never told by the system that its windows are seen, so the window says it as long as it is on the screen.
        override var occlusionState: NSWindow.OcclusionState { simulatedOccluded || !isVisible ? [] : .visible }
        /// The notice that the system sends (outside of a process of tests) when a window or a sheet comes onto the screen or leaves it.
        func tellSeenOrNot() { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) }
    }

    @Test("A203: closed, hidden, minimized, or covered card draws no frame and resumes when seen again", .timeLimit(.minutes(2)))
    func pausesWhenNobodyLooksAndResumesWhenSeen() async throws {
        let win = OcclusionTestableWindow(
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

        let page = CardPageView(log: KeelLog(sink: nil))
        page.ground = KeelTheme.default.sunk
        win.contentView = page
        page.layoutSubtreeIfNeeded()
        win.orderFrontRegardless()
        win.tellSeenOrNot()
        defer {
            page.end()
            win.contentView = nil
            win.orderOut(nil)
            win.close()
        }

        let style1 = try #require(CardStyle(1))
        page.show(try SampleCard.gain.page(style1, .english))
        try await page.whenDrawn()
        try await Task.sleep(for: .milliseconds(120))

        // Wrap requestAnimationFrame to count every callback scheduled by card.js.
        _ = try await page.web.callAsyncJavaScript("""
            if (!window.__a203OrigRAF) {
              window.__a203OrigRAF = window.requestAnimationFrame.bind(window);
              window.__a203RAFCount = 0;
              window.requestAnimationFrame = function(cb) {
                return window.__a203OrigRAF(function(ts) {
                  window.__a203RAFCount++;
                  return cb(ts);
                });
              };
            }
            return 1;
            """, arguments: [:], in: nil, contentWorld: .page)

        @MainActor func runningAnimations() async throws -> Int {
            let count = try await page.web.callAsyncJavaScript(
                "return document.getAnimations().filter(a => a.playState === 'running').length;",
                arguments: [:], in: nil, contentWorld: .page
            ) as? Int
            return count ?? -1
        }

        @MainActor func pumpHoverAndCountRAF() async throws -> Int {
            // Frames that were asked for before are let go first; then only what the pointer asks for is counted.
            _ = try await page.web.callAsyncJavaScript("window.__a203RAFCount = 0; return 1;", arguments: [:], in: nil, contentWorld: .page)
            try await Task.sleep(for: .milliseconds(80))
            _ = try await page.web.callAsyncJavaScript("""
                window.__a203RAFCount = 0;
                const el = document.querySelector('.hold');
                if (el) {
                  const b = el.getBoundingClientRect();
                  el.dispatchEvent(new MouseEvent('mouseenter', { clientX: b.left + b.width * 0.75, clientY: b.top + b.height * 0.3, bubbles: false }));
                  el.dispatchEvent(new MouseEvent('mousemove', { clientX: b.left + b.width * 0.85, clientY: b.top + b.height * 0.7, bubbles: true }));
                }
                return 1;
                """, arguments: [:], in: nil, contentWorld: .page)
            try await Task.sleep(for: .milliseconds(220))
            let count = try await page.web.callAsyncJavaScript(
                "const n = window.__a203RAFCount; const el = document.querySelector('.hold'); if (el) el.dispatchEvent(new MouseEvent('mouseleave', {clientX: 0, clientY: 0})); return n;",
                arguments: [:], in: nil, contentWorld: .page
            ) as? Int
            return count ?? -1
        }

        /// Waits up to two seconds until the animations stand still (or run again).
        @MainActor func animationsSettle(running: Bool) async throws -> Int {
            var count = try await runningAnimations()
            for _ in 0..<40 where (count > 0) != running {
                try await Task.sleep(for: .milliseconds(50))
                count = try await runningAnimations()
            }
            return count
        }

        // Seen: animations run and the pointer moves the card.
        #expect(try await animationsSettle(running: true) > 0, "Visible animated card must have running CSS animations")
        #expect(try await pumpHoverAndCountRAF() > 0, "Visible card hover must schedule requestAnimationFrame")

        let ways: [(String, @MainActor () -> Void, @MainActor () -> Void)] = [
            ("hidden", { page.isHidden = true }, { page.isHidden = false }),
            ("minimized", {
                win.simulatedMiniaturized = true
                NotificationCenter.default.post(name: NSWindow.didMiniaturizeNotification, object: win)
            }, {
                win.simulatedMiniaturized = false
                NotificationCenter.default.post(name: NSWindow.didDeminiaturizeNotification, object: win)
            }),
            ("covered", {
                win.simulatedOccluded = true
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: win)
            }, {
                win.simulatedOccluded = false
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: win)
            }),
            ("ordered out", { win.isGone = true; win.tellSeenOrNot() }, { win.isGone = false; win.tellSeenOrNot() })
        ]
        for (way, away, back) in ways {
            away()
            #expect(try await animationsSettle(running: false) == 0, "\(way): no animation may run while nobody looks")
            #expect(try await pumpHoverAndCountRAF() == 0, "\(way): no frame may be drawn while nobody looks")
            back()
            #expect(try await animationsSettle(running: true) > 0, "\(way): the animations go on when the card is seen again")
            #expect(try await pumpHoverAndCountRAF() > 0, "\(way): the pointer moves the card again when it is seen")
        }

        // The window goes away, or comes back, in the middle of a drawing: another ground (light or dark) draws the same card once more.
        // How soon the page answers is its own affair: when it was faster than the five turns, the change comes right after the drawing.
        var inTheMiddle = 0
        for (way, away, back) in ways {
            for (isGoing, change) in [(true, away), (false, back)] {
                page.ground = isGoing ? KeelTheme.default.background : KeelTheme.default.sunk
                #expect(page.drawn == nil, "\(way): the card is drawn once more")
                // The drawing has left for the page, and the page has not answered.
                for _ in 0..<5 { await Task.yield() }
                if page.drawn == nil { inTheMiddle += 1 }
                change()
                try await page.whenDrawn()
                #expect((try await animationsSettle(running: !isGoing) > 0) != isGoing, "\(way), while the card is drawn, going away: \(isGoing)")
            }
        }
        #expect(inTheMiddle > 0, "Not one change came while the card was being drawn")

        // 5. Closed (end()).
        page.end()
        #expect(page.web.superview == nil, "Closed card must remove web view from superview")
    }
}
