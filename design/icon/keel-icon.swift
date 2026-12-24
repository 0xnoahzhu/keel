// Draws the icon of Keel: four glass candlesticks rising in steps on a rounded tile, the last one blue. A dark and a light picture
// with the same drawing. Everything is computed from the outline of the candlesticks: there is no picture in it, no grain and no noise.
//
//   xcrun swiftc -O -swift-version 5 keel-icon.swift -o /tmp/keel-icon
//   /tmp/keel-icon <folder> [black=16161C] [white=F4F6F4]
//
// writes icon-<look>-source.png (1024, the tile on a grey ground, where the old pictures had it) and icon-<look>-1024.png (the tile cut
// out); icon-<look>-512.png is the second one, half as large. The places, the sizes and the light on the glass were measured in the pair
// that the owner chose on 2026-12-21; what is new is the ground, the shadow and the hairline. All lengths are pixels of the source.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

typealias RGB = SIMD3<Double>

func rgb(_ text: String) -> RGB {
    let v = Int(text, radix: 16)!
    return RGB(Double(v >> 16), Double((v >> 8) & 255), Double(v & 255))
}

func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { a + (b - a) * t }

func smooth(_ from: Double, _ to: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - from) / (to - from)))
    return t * t * (3 - 2 * t)
}

// MARK: - The drawing

/// One candlestick. The fills are the colours of the glass from top to bottom: the upper wick, the top, the middle and the bottom of
/// the body, the lower wick.
struct Candle {
    let centre: Double, top: Double, bottom: Double
    let dark: [RGB], light: [RGB]
    let isBlue: Bool

    var tip: Double { top - Candle.upperWick }
    var foot: Double { bottom + Candle.lowerWick }

    static let halfBody = 51.75, halfWick = 15.8, corner = 20.6, upperWick = 68.1, lowerWick = 68.5
}

/// Grey glass is given by its lightness alone, so that its hue is the same from top to bottom: a cool grey on black, bluer where it is
/// darker, and a nearly neutral one on white. On black the lightness is that of the chosen picture; on white it is a little darker (7 at the
/// top, 17 at the bottom), so that the three grey candlesticks stay crisp at 32 and 16 pixels.
func grey(_ centre: Double, _ top: Double, _ bottom: Double, dark: [Double], light: [Double]) -> Candle {
    Candle(centre: centre, top: top, bottom: bottom,
           dark: dark.map { v in RGB(v, v + 1.5 + (142 - v) * 0.027, v + 7 + (142 - v) * 0.075) },
           light: light.map { v in RGB(v - 1.5, v, v + 3.5) }, isBlue: false)
}

func blue(_ centre: Double, _ top: Double, _ bottom: Double, dark: String, light: String) -> Candle {
    let colours = { (text: String) in text.split(separator: " ").map { rgb(String($0)) } }
    return Candle(centre: centre, top: top, bottom: bottom, dark: colours(dark), light: colours(light), isBlue: true)
}

let candles = [
    grey(296.325, 544.70, 692.30, dark: [129, 122, 108.5, 98, 98.5], light: [198, 183, 163, 141, 145]),
    grey(439.975, 422.90, 636.60, dark: [142, 137, 117, 100.5, 100], light: [204, 195, 165.5, 143, 148]),
    grey(583.625, 448.80, 588.25, dark: [136, 130.5, 117, 106, 103.5], light: [203, 192, 168.5, 149.5, 151]),
    blue(727.275, 331.70, 565.70, dark: "96BBE9 90B6E8 7AA3DE 6E96D9 6E96D8", light: "5F93CB 5284BF 3766A4 2B5291 2F5897"),
]

/// The tile: a square with the continuous corners of macOS. The cut-outs show a box of 672 of it, along an outline of their own.
let tileCentre = 512.0, tileHalf = 347.0, tileCorner = 146.0
let box = (from: 176.0, side: 672.0)

// MARK: - The light on the glass

/// How much lighter (above 0) or darker (below 0) than its colour the glass is at a distance from its edge: at the top edge, at the round
/// upper corners and caps, at the sides, at the bottom edge.
struct Shine {
    let distance, up, corner, side, down: Double

    init(_ distance: Double, _ up: Double, _ corner: Double, _ side: Double, _ down: Double) {
        (self.distance, self.up, self.corner, self.side, self.down) = (distance, up, corner, side, down)
    }
}

/// Dark: frosted glass with a rim of two fine lines of light, the inner one the brighter.
let darkShine = [
    Shine(0.0, 0.64, 0.33, 0.57, 0.46), Shine(1.1, 0.62, 0.32, 0.56, 0.45), Shine(1.5, 0.53, 0.30, 0.47, 0.34),
    Shine(1.9, 0.50, 0.27, 0.40, 0.31), Shine(2.3, 0.74, 0.28, 0.43, 0.37), Shine(2.7, 0.93, 0.34, 0.52, 0.42),
    Shine(3.2, 0.91, 0.36, 0.54, 0.41), Shine(3.6, 0.62, 0.30, 0.42, 0.27), Shine(4.0, 0.22, 0.14, 0.19, 0.07),
    Shine(4.4, 0.08, 0.05, 0.07, 0.025), Shine(5.0, 0.08, 0.05, 0.05, 0.03), Shine(6.0, 0.08, 0.055, 0.055, 0.035),
    Shine(8.0, 0.06, 0.05, 0.05, 0.035), Shine(10.0, 0.05, 0.04, 0.04, 0.03), Shine(12.0, 0.035, 0.03, 0.03, 0.02),
    Shine(14.0, 0.025, 0.02, 0.02, 0.015), Shine(16.0, 0.015, 0.01, 0.01, 0.01), Shine(20.0, 0, 0, 0, 0),
]

/// Light: smoked glass with a dark edge and a bevel that catches the light from above.
let lightShine = [
    Shine(0.0, -0.68, -0.70, -0.70, -0.80), Shine(1.1, -0.66, -0.70, -0.69, -0.76), Shine(1.7, -0.62, -0.66, -0.64, -0.66),
    Shine(2.3, -0.60, -0.66, -0.70, -0.60), Shine(2.9, -0.56, -0.62, -0.66, -0.50), Shine(3.2, -0.33, -0.50, -0.47, -0.33),
    Shine(3.55, 0.32, -0.36, -0.14, 0.16), Shine(4.0, 0.78, -0.22, 0.08, 0.46), Shine(4.5, 0.92, -0.14, 0.20, 0.52),
    Shine(5.1, 0.50, -0.16, 0.12, 0.42), Shine(5.7, 0.84, -0.18, 0.05, 0.36), Shine(6.3, 0.60, -0.19, 0.01, 0.30),
    Shine(6.9, 0.24, -0.21, -0.09, 0.12), Shine(7.5, -0.16, -0.24, -0.14, 0.11), Shine(8.1, -0.29, -0.26, -0.17, 0.25),
    Shine(8.8, -0.31, -0.27, -0.17, 0.44), Shine(9.3, -0.18, -0.22, -0.07, 0.38), Shine(9.9, -0.07, -0.14, 0.04, 0.26),
    Shine(10.5, -0.03, -0.07, 0.12, 0.13), Shine(11.2, -0.05, -0.03, 0.15, 0.06), Shine(12.0, -0.08, -0.02, 0.13, 0.03),
    Shine(13.0, -0.10, -0.02, 0.10, 0), Shine(14.0, -0.11, -0.02, 0.07, 0), Shine(16.0, -0.08, 0, 0.03, 0), Shine(20.0, 0, 0, 0, 0),
]

enum Look: String { case dark, light }

/// What the light and the dark places of the glass turn to. A value above 255 keeps a pale blue from going grey. `rim` and `bevel` say
/// how strongly the outer line of light and the light further in are drawn.
struct Tint { let bright: RGB, deep: RGB, rim: Double, bevel: Double }

func tint(_ look: Look, isBlue: Bool) -> Tint {
    switch (look, isBlue) {
    case (.dark, false): Tint(bright: rgb("F9FAFF"), deep: rgb("000000"), rim: 1, bevel: 1)
    case (.dark, true): Tint(bright: rgb("E2F3FF"), deep: rgb("000028"), rim: 1.42, bevel: 1.2)
    case (.light, false): Tint(bright: rgb("FFFFFF"), deep: rgb("4E5157"), rim: 1, bevel: 1)
    case (.light, true): Tint(bright: RGB(215, 245, 290), deep: rgb("051946"), rim: 1, bevel: 0.95)
    }
}

/// What the tile is made of.
struct Ground {
    let tile: RGB
    /// The shadow of the glass on the tile: black, how strong, how far down, how soft.
    let shadow: (strength: Double, drop: Double, blur: Double)
    /// The hairline just inside the outline of the tile, so that a black tile does not vanish on black nor a white one on white.
    let hairline: (colour: RGB, top: Double, bottom: Double, width: Double)
}

// MARK: - Geometry

/// `x` is the distance from the middle line of the candlestick: both halves are the same.
@inline(__always) func isInside(_ c: Candle, _ x: Double, _ y: Double) -> Bool {
    let (body, wick, corner) = (Candle.halfBody, Candle.halfWick, Candle.corner)
    if x <= wick {
        if y >= c.tip + wick && y <= c.foot - wick { return true }
        let above = y - (c.tip + wick), below = y - (c.foot - wick)
        if x * x + above * above <= wick * wick || x * x + below * below <= wick * wick { return true }
    }
    guard x <= body, y >= c.top, y <= c.bottom else { return false }
    let ex = x - (body - corner), ey = max(c.top + corner - y, y - (c.bottom - corner))
    return ex <= 0 || ey <= 0 || ex * ex + ey * ey <= corner * corner
}

/// The nearest place of the outline: how far away it is, how far it faces up (1) or down (-1), how high it is, and whether it is an
/// inner corner, where a wick meets the body.
struct Edge { var distance: Double, up: Double, y: Double, isInner: Bool }

@inline(__always) func nearestEdge(_ c: Candle, _ x: Double, _ y: Double) -> Edge {
    let (body, wick, corner) = (Candle.halfBody, Candle.halfWick, Candle.corner)
    var best = Double.infinity, bestX = 0.0, bestY = 0.0
    @inline(__always) func point(_ px: Double, _ py: Double) {
        let square = (px - x) * (px - x) + (py - y) * (py - y)
        if square < best { (best, bestX, bestY) = (square, px, py) }
    }
    @inline(__always) func arc(_ ax: Double, _ ay: Double, _ radius: Double, _ side: Double) {   // side: -1 upper, 1 lower quarter
        let vx = x - ax, vy = y - ay
        if vx >= 0 && vy * side >= 0 {
            let length = max(1e-9, (vx * vx + vy * vy).squareRoot())
            point(ax + vx / length * radius, ay + vy / length * radius)
        } else {
            point(ax + radius, ay)
            point(ax, ay + side * radius)
        }
    }
    arc(0, c.tip + wick, wick, -1)
    point(wick, min(max(y, c.tip + wick), c.top))
    point(min(max(x, wick), body - corner), c.top)
    arc(body - corner, c.top + corner, corner, -1)
    point(body, min(max(y, c.top + corner), c.bottom - corner))
    arc(body - corner, c.bottom - corner, corner, 1)
    point(min(max(x, wick), body - corner), c.bottom)
    point(wick, min(max(y, c.bottom), c.foot - wick))
    arc(0, c.foot - wick, wick, 1)
    let distance = best.squareRoot()
    return Edge(distance: distance, up: distance > 1e-6 ? (y - bestY) / distance : 0, y: bestY,
                isInner: bestX == wick && (bestY == c.top || bestY == c.bottom))
}

/// Apple's continuous corner: how far the outline stands in from the side at a height above the corner, for a radius of 1.
let continuousCorner: [(along: Double, inward: Double)] = {
    let curves: [[(Double, Double)]] = [
        [(1.52866483, 0), (1.08849296, 0), (0.86840694, 0), (0.63149379, 0.07491139)],
        [(0.63149379, 0.07491139), (0.37282383, 0.16905956), (0.16905956, 0.37282383), (0.07491139, 0.63149379)],
        [(0.07491139, 0.63149379), (0, 0.86840694), (0, 1.08849296), (0, 1.52866483)],
    ]
    var points: [(along: Double, inward: Double)] = []
    for p in curves {
        for i in 0...48 {
            let t = Double(i) / 48, u = 1 - t
            let (a, b, c, d) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
            points.append((a * p[0].0 + b * p[1].0 + c * p[2].0 + d * p[3].0, a * p[0].1 + b * p[1].1 + c * p[2].1 + d * p[3].1))
        }
    }
    return points
}()

/// How far a place is inside an outline (negative: outside), good near the outline, where it is needed.
protocol Outline { func depth(_ x: Double, _ y: Double) -> Double }

struct Tile: Outline {
    let points: [(Double, Double)]   // one quarter of the outline, from the top middle to the right middle, around the centre

    init() {
        var p: [(Double, Double)] = [(0, -tileHalf)]
        for q in continuousCorner { p.append((tileHalf - q.along * tileCorner, -(tileHalf - q.inward * tileCorner))) }
        p.append((tileHalf, 0))
        points = p
    }

    func depth(_ px: Double, _ py: Double) -> Double {
        let x = abs(px - tileCentre), y = -abs(py - tileCentre)
        // beside the straight sides, and far inside, the side itself is the nearest place
        let straight = tileHalf - max(x, -y), along = min(x, -y)
        if along < tileHalf - tileCorner * 1.53 || (straight > 30 && along < tileHalf - tileCorner) { return straight }
        var best = Double.infinity, inside = true
        for i in 1..<points.count {
            let (ax, ay) = points[i - 1], (bx, by) = points[i]
            let vx = bx - ax, vy = by - ay, length = vx * vx + vy * vy
            if length == 0 { continue }
            let t = max(0, min(1, ((x - ax) * vx + (y - ay) * vy) / length))
            let dx = x - (ax + t * vx), dy = y - (ay + t * vy), square = dx * dx + dy * dy
            if square < best { best = square; inside = vx * dy - vy * dx >= 0 }
        }
        return inside ? best.squareRoot() : -best.squareRoot()
    }
}

/// The outline of the cut-outs of the chosen pair, measured in their transparency: |x|^5.7 + |y|^5.7 = 1 with a half side of 337.3.
struct CutOut: Outline {
    let half = 337.3, power = 5.7

    func depth(_ px: Double, _ py: Double) -> Double {
        let x = abs(px - tileCentre) / half, y = abs(py - tileCentre) / half
        let sum = pow(x, power) + pow(y, power)
        if sum == 0 { return half }
        let value = pow(sum, 1 / power), scale = pow(sum, 1 / power - 1)
        let gx = scale * pow(x, power - 1) / half, gy = scale * pow(y, power - 1) / half
        return (1 - value) / max(1e-9, (gx * gx + gy * gy).squareRoot())
    }
}

// MARK: - Colour

func fill(_ colours: [RGB], _ c: Candle, _ y: Double) -> RGB {
    let stops = [c.tip + 20, c.top + 4, (c.top + c.bottom) / 2, c.bottom - 4, c.foot - 20]
    if y <= stops[0] { return colours[0] }
    for i in 0..<4 where y <= stops[i + 1] { return mix(colours[i], colours[i + 1], (y - stops[i]) / (stops[i + 1] - stops[i])) }
    return colours[4]
}

func shine(_ look: Look, _ c: Candle, _ y: Double, _ edge: Edge) -> Double {
    let rows = look == .dark ? darkShine : lightShine
    // how far in a wick: 0 in the body, 1 a little way out of it
    let inWick = smooth(0, 12, max(c.top - y, y - c.bottom))
    // A wick is narrow: its middle is even, and the light from its two sides does not meet in a line.
    let d = edge.distance - max(0, edge.distance - 11.5) * inWick
    var i = 0
    while i < rows.count - 2 && d > rows[i + 1].distance { i += 1 }
    let a = rows[i], b = rows[i + 1], t = max(0, min(1, (d - a.distance) / (b.distance - a.distance)))
    @inline(__always) func at(_ part: KeyPath<Shine, Double>) -> Double { a[keyPath: part] + (b[keyPath: part] - a[keyPath: part]) * t }

    // Round the upper corners the light is weaker than at the top and at the sides; the sides get theirs a little further down.
    let ofUpperWick = edge.y <= c.top, ofLowerWick = edge.y >= c.bottom
    let isWick = (ofUpperWick || ofLowerWick) && (edge.isInner || y < c.top || y > c.bottom)
    let under = 1 - smooth(0, 14, edge.y - (isWick ? c.tip + Candle.halfWick : c.top + Candle.corner))
    let calm: Double
    switch (look, isWick) {
    case (_, false): calm = under
    case (.dark, true): calm = c.isBlue ? under : 0.5
    case (.light, true): calm = ofUpperWick ? 1 : 0.25 + 0.75 * smooth(8, 9.5, d)
    }
    var side = at(\.side) + (at(\.corner) - at(\.side)) * calm
    switch look {
    case .dark:
        if d > 4.4 { side *= 1 - 0.65 * inWick }
        // the rim along the sides is brighter at the top than at the bottom
        if d < 4.6 { side *= 1 + 0.42 * (0.5 - (y - c.tip) / (c.foot - c.tip)) }
    case .light:
        // a soft shade in the middle of the upper wick, under its cap
        if y < c.top { side -= 0.2 * inWick * smooth(8, 11, d) * (1 - smooth(17, 34, y - c.tip)) }
    }
    // The light of the top and of the bottom edge is gone soon after the edge turns away. Only in an inner corner it goes round.
    let facing = pow(abs(edge.up), edge.isInner ? 2 : look == .dark ? 4.5 : 7) * (1 - inWick * smooth(9, Candle.halfWick, edge.distance))
    return side * (1 - facing) + (edge.up >= 0 ? at(\.up) : at(\.down)) * facing
}

func glass(_ look: Look, _ c: Candle, _ x: Double, _ y: Double) -> RGB {
    let base = fill(look == .dark ? c.dark : c.light, c, y), t = tint(look, isBlue: c.isBlue)
    var edge = nearestEdge(c, x, y)
    // The dark edge of the blue candlestick in the light picture is a little finer than that of the grey ones.
    if look == .light && c.isBlue && edge.distance > 1.5 { edge.distance += 0.25 }
    let light = shine(look, c, y, edge)
    if light < 0 { return mix(base, t.deep, -light) }
    return mix(base, t.bright, min(1, light > 0.1 ? light * (t.rim + (t.bevel - t.rim) * smooth(1.4, 2.4, edge.distance)) : light))
}

// MARK: - Pictures

struct Picture {
    let size: Int
    var pixels: [RGB]
    var alpha: [Double]
}

func blurred(_ values: [Double], _ size: Int, _ sigma: Double) -> [Double] {
    let reach = Int((sigma * 3.2).rounded(.up))
    var kernel = (-reach...reach).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
    let sum = kernel.reduce(0, +)
    kernel = kernel.map { $0 / sum }
    var once = values, twice = values
    for y in 0..<size {
        for x in 0..<size {
            var v = 0.0
            for k in -reach...reach { v += kernel[k + reach] * values[y * size + min(size - 1, max(0, x + k))] }
            once[y * size + x] = v
        }
    }
    for y in 0..<size {
        for x in 0..<size {
            var v = 0.0
            for k in -reach...reach { v += kernel[k + reach] * once[min(size - 1, max(0, y + k)) * size + x] }
            twice[y * size + x] = v
        }
    }
    return twice
}

/// Draws the square from `from` with the side `side` as a picture of `size` pixels.
func draw(_ look: Look, _ ground: Ground, from: Double, side: Double, size: Int, outline: any Outline, desk: RGB?) -> Picture {
    let step = side / Double(size), fine = 8, count = Double(fine * fine)
    var cover = [Double](repeating: 0, count: size * size)
    var colour = [RGB](repeating: RGB(repeating: 0), count: size * size)
    for c in candles {
        let columns = max(0, Int((c.centre - Candle.halfBody - from) / step) - 1)...min(size - 1, Int((c.centre + Candle.halfBody - from) / step) + 1)
        let rows = max(0, Int((c.tip - from) / step) - 1)...min(size - 1, Int((c.foot - from) / step) + 1)
        for j in rows {
            for i in columns {
                var sum = RGB(repeating: 0), hits = 0.0
                for b in 0..<fine {
                    let y = from + (Double(j) + (Double(b) + 0.5) / Double(fine)) * step
                    for a in 0..<fine {
                        let x = abs(from + (Double(i) + (Double(a) + 0.5) / Double(fine)) * step - c.centre)
                        if isInside(c, x, y) {
                            sum += glass(look, c, x, y)
                            hits += 1
                        }
                    }
                }
                if hits > 0 {
                    cover[j * size + i] = hits / count
                    colour[j * size + i] = sum / hits
                }
            }
        }
    }
    let soft = blurred(cover, size, ground.shadow.blur / step)
    let drop = ground.shadow.drop / step
    var picture = Picture(size: size, pixels: colour, alpha: [Double](repeating: 1, count: size * size))
    for j in 0..<size {
        for i in 0..<size {
            let n = j * size + i
            let x = from + (Double(i) + 0.5) * step, y = from + (Double(j) + 0.5) * step
            // the tile and the shadow of the glass on it
            let up = Double(j) - drop, row = Int(up.rounded(.down)), part = up - Double(row)
            func shade(_ r: Int) -> Double { r >= 0 && r < size ? soft[r * size + i] : 0 }
            var p = ground.tile * (1 - ground.shadow.strength * (shade(row) * (1 - part) + shade(row + 1) * part))
            // the hairline inside the outline: strongest at the top, like the light of macOS at the rim of its icons
            let depth = outline.depth(x, y)
            if depth < 30 {
                let height = (y - (tileCentre - tileHalf)) / (2 * tileHalf)
                let line = ground.hairline.top + (ground.hairline.bottom - ground.hairline.top) * smooth(0.02, 0.6, height)
                p = mix(p, ground.hairline.colour, line * (1 - smooth(ground.hairline.width * 0.55, ground.hairline.width * 1.45, depth)))
            }
            p = mix(p, colour[n], cover[n])
            // the outline of the tile, one pixel soft
            let edge = max(0, min(1, depth / step + 0.5))
            if let desk {
                // a soft shadow under the tile, as the old pictures had it
                let under = max(0, 1 - max(0, -outline.depth(x, y - 7)) / 34)
                p = mix(desk * (1 - 0.16 * under * under), p, edge)
            } else {
                picture.alpha[n] = edge
            }
            picture.pixels[n] = p
        }
    }
    return picture
}

func write(_ picture: Picture, to path: String) throws {
    let size = picture.size
    var bytes = [UInt8](repeating: 0, count: size * size * 4)
    for n in 0..<(size * size) {
        // The gradients are finer than 256 levels: the rounding is spread by a pattern of less than one level, so that no bands show.
        // An even colour is a whole number and stays exactly what it is.
        let place = 0.06711056 * Double(n % size) + 0.00583715 * Double(n / size), spread = 52.9829189 * (place - place.rounded(.down))
        let part = (spread - spread.rounded(.down) - 0.5) * 0.98
        for k in 0..<3 { bytes[n * 4 + k] = UInt8(max(0, min(255, (picture.pixels[n][k] + part).rounded()))) }
        bytes[n * 4 + 3] = UInt8((picture.alpha[n] * 255).rounded())
    }
    let isOpaque = !picture.alpha.contains { $0 < 1 }
    let info: CGImageAlphaInfo = isOpaque ? .noneSkipLast : .last
    guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB),
          let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4, space: space,
                              bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), provider: data, decode: nil, shouldInterpolate: false,
                              intent: .defaultIntent),
          let file = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
}

// MARK: - Run

var options: [String: String] = [:]
for argument in CommandLine.arguments.dropFirst(2) {
    let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
    if parts.count == 2 { options[parts[0]] = parts[1] }
}
guard CommandLine.arguments.count > 1 else {
    print("usage: keel-icon <folder> [black=16161C] [white=F4F6F4]")
    exit(2)
}
let folder = CommandLine.arguments[1]
let grounds: [Look: Ground] = [
    .dark: Ground(tile: rgb(options["black"] ?? "16161C"), shadow: (0.45, 6, 7), hairline: (rgb("FFFFFF"), 0.30, 0.13, 3)),
    .light: Ground(tile: rgb(options["white"] ?? "F4F6F4"), shadow: (0.18, 5, 6), hairline: (rgb("000000"), 0.10, 0.14, 3)),
]
DispatchQueue.concurrentPerform(iterations: 4) { n in
    let look: Look = n < 2 ? .dark : .light, ground = grounds[look]!, isSource = n % 2 == 0
    let picture = isSource
        ? draw(look, ground, from: 0, side: 1024, size: 1024, outline: Tile(), desk: rgb("90959B"))
        : draw(look, ground, from: box.from, side: box.side, size: 1024, outline: CutOut(), desk: nil)
    do {
        try write(picture, to: "\(folder)/icon-\(look.rawValue)-\(isSource ? "source" : "1024").png")
    } catch {
        print("could not write into \(folder): \(error)")
        exit(1)
    }
}
