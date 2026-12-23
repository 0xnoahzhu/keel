// Contacts, bodies, level, file. Everything is computed; nothing is sampled. The same file serves both lock sets.
import Foundation
let fs = 48000.0
struct Rng { var s: UInt64
    mutating func u() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; var x = s; x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; x ^= x >> 33; return Double(x >> 11) / 9007199254740992 }
    mutating func pm() -> Double { 2*u()-1 } }
func amp(_ d: Double) -> Double { pow(10, d/20) }
typealias Stereo = (l: [Double], r: [Double])

/// One part of the object: irregular, inharmonic modes. `shape` gives the level in dB at some frequencies, `t60` the decay in ms at 1 kHz, `slope` how fast it falls with pitch.
struct Body {
    var f = [Double](), g = [Double](), t = [Double](), a = [Double](), b = [Double](), side = [Double]()
    init(seed: UInt64, count: Int, lo: Double, hi: Double, shape: [(Double, Double)], t60: Double, slope: Double, spread: Double = 5, crowd: Double = 0.7) {
        var q = Rng(s: seed); for _ in 0..<5 { _ = q.u() }
        for i in 0..<count {                               // spacing between even in Hz (a plate) and even in octaves (a small lump)
            let x = (Double(i)+0.5+0.38*q.pm())/Double(count), e = lo*pow(hi/lo, x), p = lo+(hi-lo)*x, fr = e*crowd+p*(1-crowd)
            var d = shape[0].1; for k in 1..<shape.count { if fr >= shape[k-1].0 { let w = min(1, log(fr/shape[k-1].0)/log(shape[k].0/shape[k-1].0)); d = shape[k-1].1+(shape[k].1-shape[k-1].1)*w } }
            f.append(fr); g.append(amp(d+spread*q.pm())); t.append(t60*pow(fr/1000, -slope)*(1+0.25*q.pm()))
            a.append(1+3.5*Double(i)*0.6+2*q.u()); b.append(2*Double.pi*q.u()); side.append(0.035*q.pm()) }
    }
    /// The force acts at one place `at` (0...1): each mode takes its own share of it, with its own sign.
    func play(_ force: [Double], at: Double) -> Stereo {
        var l = [Double](repeating: 0, count: force.count), r = l
        for j in f.indices {
            let w = 2*Double.pi*f[j]/fs, d = exp(-6.9078/(t[j]*48)), c = cos(w)*d, s = sin(w)*d
            let share = g[j]*cos(a[j]*at*Double.pi+b[j]), gl = share*(1+side[j]), gr = share*(1-side[j]), turn = w*0.12*side[j]/0.035*0.8   // some microseconds between the ears
            let ct = cos(turn), st = sin(turn); var x = 0.0, y = 0.0
            for i in force.indices { let nx = x*c-y*s+force[i], ny = x*s+y*c; x = nx; y = ny; l[i] += gl*y; r[i] += gr*(y*ct+x*st) } }
        return (l, r)
    }
}
/// A force over time, made of half-sine pulses (Hertz contacts).
struct Force { var x: [Double]; init(_ ms: Double) { x = .init(repeating: 0, count: Int(ms*48)) }
    mutating func pulse(_ at: Double, tau: Double, _ impulse: Double) {     // sub-sample placed, area = impulse
        let s = at*48, n = max(tau*48, 1.6), i0 = Int(s.rounded(.up)); var i = i0
        while Double(i) < s+n { if i >= 0 && i < x.count { x[i] += impulse*Double.pi/(2*n)*sin(Double.pi*(Double(i)-s)/n) }; i += 1 } }
    /// A contact: `n` micro-contacts within `spread` ms, irregular, falling in strength.
    mutating func contact(_ at: Double, n: Int, spread: Double, tau: (Double, Double), fall: Double, _ q: inout Rng) {
        pulse(at, tau: (tau.0*tau.1).squareRoot(), 1)
        for k in 1..<max(n, 2) { let p = (Double(k)+0.45*q.pm())/Double(n), t = at+spread*pow(p, 1.35); pulse(t, tau: tau.0*pow(tau.1/tau.0, q.u()), amp(-4-fall*p)*(0.55+0.45*q.u())) } }
    /// Friction: a dense row of tiny irregular contacts; how many there are and how strong they are follows the speed.
    mutating func rub(_ from: Double, _ to: Double, perMs: Double, tau: (Double, Double), speed: (Double) -> Double, _ q: inout Rng) {
        var t = from; while t < to { let v = max(0.03, speed((t-from)/(to-from))); t += -log(max(1e-6, q.u()))/(perMs*v); if t < to { pulse(t, tau: tau.0+(tau.1-tau.0)*q.u(), v*pow(q.u(), 2)*(q.u() < 0.5 ? -1 : 1)) } } }
}
func biquad(_ x: [Double], _ b: [Double], _ a: [Double]) -> [Double] { var y = x, x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    for i in x.indices { let v = b[0]*x[i]+b[1]*x1+b[2]*x2-a[0]*y1-a[1]*y2; x2 = x1; x1 = x[i]; y2 = y1; y1 = v; y[i] = v }; return y }
/// A-weighting: the analog poles through the bilinear transform, 0 dB at 1 kHz.
func aWeight(_ x: [Double]) -> [Double] {
    func sec(_ f1: Double, _ f2: Double, high: Bool) -> ([Double],[Double]) { let k = 2*fs, p = 2*Double.pi*f1, q = 2*Double.pi*f2, a0 = (k+p)*(k+q)
        let a = [((p-k)*(k+q)+(q-k)*(k+p))/a0, (p-k)*(q-k)/a0]; return (high ? [k*k/a0, -2*k*k/a0, k*k/a0] : [p*q/a0, 2*p*q/a0, p*q/a0], a) }
    let s = [sec(20.6, 20.6, high: true), sec(107.7, 737.9, high: true), sec(12194, 12194, high: false)]; var y = x; for (b, a) in s { y = biquad(y, b, a) }
    var g = 1.0; let w = 2*Double.pi*1000/fs
    for (b, a) in s { func m(_ c: [Double]) -> Double { let re = c[0]+c[1]*cos(w)+c[2]*cos(2*w), im = c[1]*sin(w)+c[2]*sin(2*w); return (re*re+im*im).squareRoot() }; g *= m(b)/m([1, a[0], a[1]]) }
    return y.map { $0/g } }
/// Largest A-weighted RMS over a window, mean of both channels.
func levelA(_ s: Stereo, ms: Double) -> Double { let a = aWeight(s.l), b = aWeight(s.r), n = Int(ms*48); var q = 0.0, m = 0.0
    for i in a.indices { q += a[i]*a[i]+b[i]*b[i]; if i >= n { q -= a[i-n]*a[i-n]+b[i-n]*b[i-n] }; m = max(m, q) }; return (m/Double(2*n)).squareRoot() }

/// The mixture. Every part is first brought to the same 10 ms level, so the dB figures in the score are true relations of what is heard.
var pressed = 0.0   // the deepest dip in dB, for the record
final class Mix { var l, r: [Double]; let ms: Double
    init(ms: Double) { self.ms = ms; l = .init(repeating: 0, count: Int(ms*48)); r = l }
    func add(_ s: Stereo, _ db: Double) { let g = amp(db)/levelA(s, ms: 10); for i in l.indices { l[i] += g*s.l[i]; r[i] += g*s.r[i] } }
    func finish(level: Double, end: Double, reflections: [(ms: Double, l: Double, r: Double, cut: Double)], lowCut: Double) -> Stereo {
        var out = [[Double]]()
        for (c, src) in [l, r].enumerated() { var y = src
            for t in reflections { var z = 0.0; let k = 1-exp(-2*Double.pi*t.cut/fs), d = Int(t.ms*48), g = amp(c == 0 ? t.l : t.r); for i in d..<y.count { z += k*(src[i-d]-z); y[i] += g*z } }
            let w = 2*Double.pi*lowCut/fs, al = sin(w)/1.4142, a0 = 1+al, co = cos(w)
            y = biquad(y, [(1+co)/2/a0, -(1+co)/a0, (1+co)/2/a0], [-2*co/a0, (1-al)/a0]); y = Array(y.prefix(Int((end+12)*48)))
            let f = 25*48, e = Int(end*48); for i in 0..<y.count { if i >= e { y[i] = 0 } else if i > e-f { y[i] *= 0.5+0.5*cos(Double.pi*Double(i-(e-f))/Double(f)) } }
            out.append(y) }
        // A gentle press: where the needle of a contact stands over the ceiling the gain dips for about a millisecond on both sides together; the body stays as it is.
        let n = out[0].count, ceil = amp(-5.2), w = 40, han = (0...2*w).map { 0.5-0.5*cos(2*Double.pi*(Double($0)+0.5)/Double(2*w+1)) }, hs = han.reduce(0,+)
        for _ in 0..<12 { let g = amp(level)/levelA((out[0], out[1]), ms: 125); for c in 0..<2 { for i in 0..<n { out[c][i] *= g } }
            let need = (0..<n).map { min(1, ceil/max(abs(out[0][$0]), abs(out[1][$0]), 1e-9)) }; if need.min()! > 0.99 { break }
            let hold = (0..<n).map { need[max(0,$0-w)...min(n-1,$0+w)].min()! }, dip = (0..<n).map { i in (0...2*w).reduce(0.0) { $0+han[$1]*hold[min(n-1,max(0,i+$1-w))] }/hs }
            pressed = min(pressed, 20*log10(dip.min()!)); for c in 0..<2 { for i in 0..<n { out[c][i] *= dip[i] } } }
        return (out[0], out[1]) }
}
func write(_ s: Stereo, _ path: String) {
    var d = Data(); func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }; func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    let n = s.l.count*6; d.append("RIFF".data(using: .ascii)!); u32(36+n); d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(2); u32(48000); u32(288000); u16(6); u16(24); d.append("data".data(using: .ascii)!); u32(n)
    for i in s.l.indices { for v in [s.l[i], s.r[i]] { let q = Int((max(-1, min(1, v))*8388607).rounded()); for k in [0, 8, 16] { d.append(UInt8(truncatingIfNeeded: q >> k)) } } }
    try! d.write(to: URL(fileURLWithPath: path)) }
