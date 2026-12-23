// The workshop shared by the three stroke sets: contacts, modes, assembling, levelling, writing. Everything is deterministic.
import Foundation

let hi = 192000.0                       // everything is struck at 192 kHz and brought down to 48 kHz at the end
let sr = 48000.0
func dbl(_ d: Double) -> Double { pow(10, d/20) }
struct Rng { var s: UInt64
    init(_ s: UInt64) { self.s = s &* 0x9E3779B97F4A7C15 &+ 77; for _ in 0..<4 { _ = u() } }
    mutating func u() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; var x = s; x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; x ^= x >> 33; return Double(x >> 11)/9007199254740992 }
    mutating func pm() -> Double { 2*u()-1 } }

struct Mode { var f, g, t60: Double }   // Hz, signed linear strength, milliseconds for 60 dB
struct Contact { var t, w, a: Double }  // ms after the event, width in ms, share of the impulse

/// n modes between lo and hi: irregular spacing, irregular strength. eta is the loss factor of the material, hold (ms) the longest a mode may live because of how the part is held.
func bank(_ seed: UInt64, _ n: Int, _ lo: Double, _ hi: Double, eta: Double, hold: Double, rough: Double = 6, _ shape: (Double) -> Double) -> [Mode] {
    var r = Rng(seed); return (0..<n).map { i in
        let f = lo*pow(hi/lo, (Double(i)+0.5+0.38*r.pm())/Double(n)), t = 1/(eta*f/2200+1/hold)
        return Mode(f: f, g: dbl(shape(f)+rough*r.pm())*(r.u() < 0.5 ? -1 : 1), t60: t*(1+0.15*r.pm())) } }
/// A bell-shaped level curve over the logarithm of the frequency: 0 dB at f0, -down dB one `oct` away.
func hump(_ f0: Double, _ oct: Double, _ down: Double) -> (Double) -> Double { { f in let x = log2(f/f0)/oct; return -down*x*x } }
/// The same part touched at another place: other strengths, other signs, the same frequencies.
func elsewhere(_ m: [Mode], _ seed: UInt64, _ dB: Double = 5, flips: Double = 0.4) -> [Mode] { var r = Rng(seed); return m.map { Mode(f: $0.f, g: $0.g*dbl(dB*r.pm())*(r.u() < flips ? -1 : 1), t60: $0.t60) } }
/// 3 to 9 micro-contacts, irregular, falling.
func cluster(_ seed: UInt64, _ n: Int, over span: Double, w: Double, fall: Double = 0.6) -> [Contact] {
    var r = Rng(seed); var c = [Contact(t: 0, w: w, a: 1)]
    for k in 1..<max(n, 2) { let t = span*pow((Double(k)+0.45*r.pm())/Double(n-1 == 0 ? 1 : n-1), 1.25); c.append(Contact(t: max(0.03, t), w: w*(1+0.4*r.pm()), a: pow(fall, Double(k))*(1+0.35*r.pm()))) }
    let s = c.map { $0.a }.reduce(0, +); return c.map { Contact(t: $0.t, w: $0.w, a: $0.a/s) } }

final class Take {
    var l: [Double], r: [Double]; let seed: UInt64
    init(ms: Double, seed: UInt64) { l = .init(repeating: 0, count: Int(ms*hi/1000)); r = l; self.seed = seed }
    /// Force of the cluster (Hertz pulses, sine to the power 1.5) into every mode.
    func hit(_ at: Double, _ cs: [Contact], _ modes: [Mode], dB: Double, salt: UInt64 = 1) {
        var rg = Rng(seed &* 31 &+ salt); let k = hi/1000, s0 = Int(at*k); let end = cs.map { $0.t+$0.w }.max()!; let m = Int(end*k)+2
        var x = [Double](repeating: 0, count: m)
        for c in cs { let a = c.t*k, w = max(6, c.w*k); var sum = 0.0; let i0 = Int(a), i1 = min(m-1, Int(a+w)); var p = [Double](); if i1 < i0 { continue }
            for i in i0...i1 { let q = (Double(i)+0.5-a)/w; let v = q > 0 && q < 1 ? pow(sin(Double.pi*q), 1.5) : 0; p.append(v); sum += v }
            for (j, v) in p.enumerated() { x[i0+j] += c.a*v/max(sum, 1e-9) } }
        let g0 = dbl(dB)
        for md in modes { let w = 2*Double.pi*md.f/hi, d = exp(-6.9078/(md.t60*k)), co = cos(w)*d, si = sin(w)*d
            let gl = g0*md.g*dbl(0.3*rg.pm()), gr = g0*md.g*dbl(0.3*rg.pm()); var a = 0.0, b = 0.0, i = 0
            while s0+i+1 < l.count { let na = a*co-b*si+(i < m ? x[i] : 0); b = a*si+b*co; a = na
                l[s0+i] += gl*a; r[s0+i+1] += gr*a; i += 1            // the right side hears it 5 microseconds later
                if i > m && a*a+b*b < 1e-12 { break } } } }
    /// To 48 kHz, with a few small early reflections (ms, dB left, dB right, cut-off) of the desk.
    func down(_ taps: [(Double, Double, Double, Double)] = []) -> Snd {
        var out = [[Double]]()
        for (c, src) in [l, r].enumerated() { var y = src
            for t in taps { var z = 0.0, z2 = 0.0; let k = 1-exp(-2*Double.pi*t.3/hi), d = Int(t.0*hi/1000), g = dbl(c == 0 ? t.1 : t.2); for i in d..<y.count { z += k*(src[i-d]-z); z2 += k*(z-z2); y[i] += g*z2 } }
            let H = 48; var h = [Double](); for i in -H...H { let q = 2*20000/hi*Double(i); h.append((i == 0 ? 1 : sin(Double.pi*q)/(Double.pi*q))*(0.42+0.5*cos(Double.pi*Double(i)/Double(H+1))+0.08*cos(2*Double.pi*Double(i)/Double(H+1)))) }
            let s = h.reduce(0, +); var o = [Double](); var i = 0; while i < y.count { var v = 0.0; for j in -H...H where i+j >= 0 && i+j < y.count { v += h[j+H]*y[i+j] }; o.append(v/s); i += 4 }
            out.append(highpass(o, 90)) }
        return Snd(l: out[0], r: out[1]) }
}
struct Snd { var l, r: [Double] }
func biquad(_ x: [Double], _ b: [Double], _ a: [Double]) -> [Double] { var y = x, x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    for i in x.indices { let v = b[0]*x[i]+b[1]*x1+b[2]*x2-a[0]*y1-a[1]*y2; x2 = x1; x1 = x[i]; y2 = y1; y1 = v; y[i] = v }; return y }
func highpass(_ x: [Double], _ f: Double) -> [Double] { let w = 2*Double.pi*f/sr, al = sin(w)/(2*0.7071), a0 = 1+al, c = cos(w); return biquad(x, [(1+c)/2/a0, -(1+c)/a0, (1+c)/2/a0], [-2*c/a0, (1-al)/a0]) }
/// A-weighting (IEC 61672 poles, bilinear), 0 dB at 1 kHz.
func aWeight(_ x: [Double]) -> [Double] { let K = 2*sr; var y = x
    func one(_ z: [Double], _ p: Double, high: Bool) -> [Double] { let w = 2*Double.pi*p, a = (w-K)/(w+K), g = (high ? K : w)/(w+K); var o = z, x1 = 0.0, y1 = 0.0
        for i in z.indices { let v = g*(z[i]+(high ? -x1 : x1))-a*y1; x1 = z[i]; y1 = v; o[i] = v }; return o }
    for p in [20.598997, 20.598997, 107.65265, 737.86223] { y = one(y, p, high: true) }; for _ in 0..<2 { y = one(y, 12194.217, high: false) }
    return y.map { $0*1.258925 } }
/// The largest A-weighted RMS value over 125 ms, both sides together, dBFS.
func level(_ s: Snd) -> Double { let a = aWeight(s.l), b = aWeight(s.r); var sum = 0.0, best = 1e-30; for i in a.indices { sum += a[i]*a[i]+b[i]*b[i]; if i >= 6000 { sum -= a[i-6000]*a[i-6000]+b[i-6000]*b[i-6000] }; best = max(best, sum) }; return 10*log10(best/12000) }
func scaled(_ s: Snd, _ g: Double) -> Snd { Snd(l: s.l.map { $0*g }, r: s.r.map { $0*g }) }
/// Strokes at their times, each brought to the same strength first.
func score(_ parts: [(Double, Snd)]) -> Snd { let n = parts.map { Int($0.0*48)+$0.1.l.count }.max()!; var o = Snd(l: .init(repeating: 0, count: n), r: .init(repeating: 0, count: n))
    for (t, s) in parts { let q = scaled(s, dbl(-level(s))); let d = Int(t*48); for i in q.l.indices { o.l[d+i] += q.l[i]; o.r[d+i] += q.r[i] } }; return o }
/// To the level asked for; where a needle stands above the ceiling the gain of both sides dips for half a millisecond around it. Returns the deepest dip.
@discardableResult func write(_ s0: Snd, _ path: String, level want: Double, ceiling: Double = -5.0) -> Double {
    var s = s0, deep = 0.0
    for _ in 0..<10 { s = scaled(s, dbl(want-level(s))); let n = s.l.count, c = dbl(ceiling); var need = s.l.indices.map { min(1, c/max(abs(s.l[$0]), abs(s.r[$0]), 1e-12)) }
        if need.min()! > 0.999 { break }
        let W = 24; var mn = need; for i in 0..<n { mn[i] = need[max(0, i-W)...min(n-1, i+W)].min()! }
        for i in 0..<n { var v = 0.0, c = 0.0; for j in -W...W where i+j >= 0 && i+j < n { let q = 0.5+0.5*cos(Double.pi*Double(j)/Double(W+1)); v += q*mn[i+j]; c += q }; need[i] = v/c }
        deep = min(deep, 20*log10(need.min()!)); for i in 0..<n { s.l[i] *= need[i]; s.r[i] *= need[i] } }
    // the end: where nothing is left above -84 dBFS a fade of 4 ms, then 12 ms of nothing
    let floor = dbl(-84), last = s.l.indices.last { abs(s.l[$0]) > floor || abs(s.r[$0]) > floor }!, end = min(s.l.count, last+192)
    for i in 0..<192 { let g = 0.5+0.5*cos(Double.pi*Double(i+1)/192); s.l[end-192+i] *= g; s.r[end-192+i] *= g }
    s.l = Array(s.l.prefix(end))+[Double](repeating: 0, count: 576); s.r = Array(s.r.prefix(end))+[Double](repeating: 0, count: 576)
    var d = Data(); func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }; func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    let bytes = s.l.count*6; d.append("RIFF".data(using: .ascii)!); u32(36+bytes); d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(2); u32(48000); u32(288000); u16(6); u16(24); d.append("data".data(using: .ascii)!); u32(bytes)
    for i in s.l.indices { for v in [s.l[i], s.r[i]] { let q = Int32((v*8388607).rounded()); d.append(UInt8(truncatingIfNeeded: q)); d.append(UInt8(truncatingIfNeeded: q >> 8)); d.append(UInt8(truncatingIfNeeded: q >> 16)) } }
    try! d.write(to: URL(fileURLWithPath: path)); return deep }

/// The whole system: three strokes and a tick, eight files.
func eight(high: (UInt64) -> Snd, middle: (UInt64) -> Snd, low: (UInt64) -> Snd, tick: (UInt64) -> Snd, ceiling: Double = -5.0) {
    let out = CommandLine.arguments[1]+"/"
    let files: [(String, Double, [(Double, Snd)])] = [ ("fill", -25, [(0, high(1))]), ("order", -33, [(0, tick(1))]), ("systemNotice", -31, [(0, middle(1))]),
        ("priceAlert", -24, [(0, middle(1)), (120, high(1))]), ("connectionLost", -24, [(0, high(1)), (150, low(1))]), ("reject", -24, [(0, low(1)), (105, low(2))]),
        ("optionRisk", -24, [(0, middle(1)), (230, middle(2))]), ("marginWarning", -23, [(0, low(1)), (190, low(2)), (380, low(3))]) ]
    for (n, lv, p) in files { let d = write(score(p), out+n+".wav", level: lv, ceiling: ceiling); print(n, d < -0.05 ? "needle taken down by \((-d*10).rounded()/10) dB" : "no dip") }
}
