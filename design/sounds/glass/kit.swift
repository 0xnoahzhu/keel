// The workshop: numbers, filters, the measure of loudness, the file. Everything is computed at 48 kHz from sines and fixed random numbers; the same files come out every time.
import Foundation

let sr = 48000.0
func dbl(_ d: Double) -> Double { pow(10, d/20) }
struct Rng { var s: UInt64
    init(_ s: UInt64) { self.s = s &* 0x9E3779B97F4A7C15 &+ 77; for _ in 0..<4 { _ = u() } }
    mutating func u() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; var x = s; x ^= x >> 33; x = x &* 0xff51afd7ed558ccd; x ^= x >> 33; return Double(x >> 11)/9007199254740992 }
    mutating func pm() -> Double { 2*u()-1 }
    mutating func bell() -> Double { (-2*log(max(u(), 1e-12))).squareRoot()*cos(2*Double.pi*u()) } }

struct Snd { var l, r: [Double]
    init(ms: Double) { l = .init(repeating: 0, count: Int(ms*48)); r = l }
    init(l: [Double], r: [Double]) { self.l = l; self.r = r }
    var n: Int { l.count }
    mutating func add(_ s: Snd, at: Double = 0, _ dB: Double = 0) { let d = Int((at*48).rounded()), g = dbl(dB); let need = d+s.n-n; if need > 0 { l += [Double](repeating: 0, count: need); r += [Double](repeating: 0, count: need) }
        for i in 0..<s.n { l[d+i] += g*s.l[i]; r[d+i] += g*s.r[i] } }
    func scaled(_ dB: Double) -> Snd { let g = dbl(dB); return Snd(l: l.map { $0*g }, r: r.map { $0*g }) } }

func biquad(_ x: [Double], _ b: [Double], _ a: [Double]) -> [Double] { var y = x, x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    for i in x.indices { let v = b[0]*x[i]+b[1]*x1+b[2]*x2-a[0]*y1-a[1]*y2; x2 = x1; x1 = x[i]; y2 = y1; y1 = v; y[i] = v }; return y }
func highpass(_ x: [Double], _ f: Double) -> [Double] { let w = 2*Double.pi*f/sr, al = sin(w)/1.4142, a0 = 1+al, c = cos(w); return biquad(x, [(1+c)/2/a0, -(1+c)/a0, (1+c)/2/a0], [-2*c/a0, (1-al)/a0]) }
func lowpass(_ x: [Double], _ f: Double) -> [Double] { let w = 2*Double.pi*min(f, 22000)/sr, al = sin(w)/1.4142, a0 = 1+al, c = cos(w); return biquad(x, [(1-c)/2/a0, (1-c)/a0, (1-c)/2/a0], [-2*c/a0, (1-al)/a0]) }

/// A-weighting (IEC 61672 poles, bilinear), 0 dB at 1 kHz.
func aWeight(_ x: [Double]) -> [Double] { let K = 2*sr; var y = x
    func one(_ z: [Double], _ p: Double, high: Bool) -> [Double] { let w = 2*Double.pi*p, a = (w-K)/(w+K), g = (high ? K : w)/(w+K); var o = z, x1 = 0.0, y1 = 0.0
        for i in z.indices { let v = g*(z[i]+(high ? -x1 : x1))-a*y1; x1 = z[i]; y1 = v; o[i] = v }; return o }
    for p in [20.598997, 20.598997, 107.65265, 737.86223] { y = one(y, p, high: true) }; for _ in 0..<2 { y = one(y, 12194.217, high: false) }
    return y.map { $0*1.258925 } }
/// The largest A-weighted RMS value over 125 ms, both sides together, dBFS.
func level(_ s: Snd) -> Double { let a = aWeight(s.l), b = aWeight(s.r); var sum = 0.0, best = 1e-30; for i in a.indices { sum += a[i]*a[i]+b[i]*b[i]; if i >= 6000 { sum -= a[i-6000]*a[i-6000]+b[i-6000]*b[i-6000] }; best = max(best, sum) }; return 10*log10(best/12000) }

func fft(_ re: inout [Double], _ im: inout [Double]) { let n = re.count; var j = 0
    for i in 1..<n { var b = n>>1; while j & b != 0 { j ^= b; b >>= 1 }; j |= b; if i < j { re.swapAt(i, j); im.swapAt(i, j) } }
    var len = 2; while len <= n { let h = len/2, a = -2*Double.pi/Double(len); for k in 0..<h { let c = cos(a*Double(k)), s = sin(a*Double(k)); var i = k
        while i < n { let u = re[i+h]*c-im[i+h]*s, v = re[i+h]*s+im[i+h]*c; re[i+h] = re[i]-u; im[i+h] = im[i]-v; re[i] += u; im[i] += v; i += len } }; len <<= 1 } }
/// x through the answers a (left) and b (right) of a room.
func through(_ x: [Double], _ a: [Double], _ b: [Double]) -> Snd { let n = x.count+a.count; var N = 1; while N < n { N <<= 1 }
    func f(_ v: [Double]) -> ([Double], [Double]) { var re = v+[Double](repeating: 0, count: N-v.count), im = [Double](repeating: 0, count: N); fft(&re, &im); return (re, im) }
    let X = f(x); func run(_ h: [Double]) -> [Double] { let H = f(h); var re = (0..<N).map { X.0[$0]*H.0[$0]-X.1[$0]*H.1[$0] }, im = (0..<N).map { -(X.0[$0]*H.1[$0]+X.1[$0]*H.0[$0]) }; fft(&re, &im); return re.prefix(n).map { $0/Double(N) } }
    return Snd(l: run(a), r: run(b)) }

/// To the loudness asked for; the end is left to fade by itself down to -80 dBFS, then 20 ms to nothing and 12 ms of nothing. 48 kHz, 24 bit, stereo.
func write(_ s0: Snd, _ path: String, level want: Double) -> Double {
    var s = Snd(l: highpass(s0.l, 90), r: highpass(s0.r, 90)); s = s.scaled(want-level(s))
    let floor = dbl(-80), last = s.l.indices.last { abs(s.l[$0]) > floor || abs(s.r[$0]) > floor }!, end = min(s.n, last+960)
    for i in 0..<960 { let g = 0.5+0.5*cos(Double.pi*Double(i+1)/960); s.l[end-960+i] *= g; s.r[end-960+i] *= g }
    s.l = Array(s.l.prefix(end))+[Double](repeating: 0, count: 576); s.r = Array(s.r.prefix(end))+[Double](repeating: 0, count: 576)
    let peak = 20*log10(max(s.l.map { abs($0) }.max()!, s.r.map { abs($0) }.max()!)); precondition(peak < -5, "\(path): peak \(peak)")
    var d = Data(); func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }; func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
    let bytes = s.n*6; d.append("RIFF".data(using: .ascii)!); u32(36+bytes); d.append("WAVEfmt ".data(using: .ascii)!); u32(16); u16(1); u16(2); u32(48000); u32(288000); u16(6); u16(24); d.append("data".data(using: .ascii)!); u32(bytes)
    for i in s.l.indices { for v in [s.l[i], s.r[i]] { let q = Int32((v*8388607).rounded()); d.append(UInt8(truncatingIfNeeded: q)); d.append(UInt8(truncatingIfNeeded: q >> 8)); d.append(UInt8(truncatingIfNeeded: q >> 16)) } }
    try! d.write(to: URL(fileURLWithPath: path)); return peak }
