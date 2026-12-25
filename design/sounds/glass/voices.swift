// The glass, the water and the room of the set. All computed; pitches, partials and times are Keel's own.
import Foundation

/// G major without its two sharp corners (G A B D E), in whole-number ratios to G4 = 392 Hz: what sounds together stands still instead of beating.
let G4 = 392.0, A4 = G4*9/8, B4 = G4*5/4, D4 = G4*3/4, E4 = G4*5/6, D5 = G4*3/2, E5 = G4*5/3, G5 = G4*2, A5 = A4*2, B5 = B4*2, D6 = D5*2, E6 = E5*2, G6 = G4*4, A6 = A4*4, B6 = B4*4, D7 = D5*4, E7 = E5*4, G7 = G4*8, B7 = B4*8
/// Times are counted in periods of G4 (2.55 ms), so that a tone, its next stroke and its echo come back in step with themselves: 42 for G, D, E and the high B (107 ms), 48 and 60 for all five notes (122 and 153 ms).
func beats(_ n: Double) -> Double { n/G4*1000 }

func rise(_ x: Double) -> Double { x <= 0 ? 0 : x >= 1 ? 1 : 0.5-0.5*cos(Double.pi*x) }       // raised cosine

/// One partial: Hz, dB, ms for 60 dB, ms to rise, how much of it is there at once (in 3 ms) before the rest swells, place (-1 left … 1 right), Hz between the two sides, how long it stands (ms) before it falls, where in its period it begins (radians).
struct Partial { var f, dB, t60, up: Double; var touch = 0.0, pan = 0.0, drift = 0.0, hold = 0.0, phase = 0.0 }
func sing(_ ps: [Partial], ms: Double) -> Snd { var o = Snd(ms: ms)
    for p in ps where p.f < 15500 { let k = 6.9078/(p.t60*48), g = dbl(p.dB), a = 2*Double.pi*(p.f-p.drift/2)/sr, b = 2*Double.pi*(p.f+p.drift/2)/sr, gl = g*cos((p.pan+1)*Double.pi/4)*1.41421, gr = g*sin((p.pan+1)*Double.pi/4)*1.41421
        for i in 0..<o.n { let t = Double(i)/48, fall = p.hold > 0 ? t-p.hold*(1-exp(-t/p.hold)) : t, e = exp(-fall*48*k)*(p.touch*rise(t/3)+(1-p.touch)*rise(t/p.up)); if t > 60 && e < 1e-6 { break }; o.l[i] += gl*e*sin(a*Double(i)+p.phase); o.r[i] += gr*e*sin(b*Double(i)+p.phase) } }
    return o }

/// The tone of a bowl: nearly a pure sine that swells under the touch, stands for a moment and falls.
func bowl(_ f: Double, t60: Double, swell: Double = 48, touch: Double = 0, hold: Double = 0, drift: Double = 0.8) -> Snd {
    sing([ Partial(f: f, dB: 0, t60: t60, up: swell, touch: touch, drift: drift, hold: hold), Partial(f: 2*f*1.0012, dB: -33, t60: t60*0.6, up: swell*0.6, touch: touch, pan: 0.3, drift: 0.9), Partial(f: 3*f*1.002, dB: -41, t60: t60*0.45, up: swell*0.4, touch: touch, pan: -0.3, drift: 1.1) ], ms: t60*1.35+hold+20) }
/// The glitter: a tiny glass touched at once, gone in a moment (`bright`: dB more for every octave above its lowest tone; `soft`: how many times slower it is touched). `c` its lowest tone; the others stand where a small round glass has them. Real glass is never quite round: every tone has a twin a few Hertz away on the other side, which makes the high ones sparkle. `stand`: how long (ms) it stands before it falls; `exact`: its lowest tone stays exactly on `c`, so that an echo one beat later adds to it.
struct Fine { var ratio, dB, t60, up, twin, split: Double }     // times c, dB, share of the time, ms to rise, dB of the twin, Hz to the twin
let glass: [Fine] = [ Fine(ratio: 1, dB: 0, t60: 1, up: 0.9, twin: -24, split: 9), Fine(ratio: 2.36, dB: -4, t60: 0.56, up: 0.6, twin: -6, split: 23), Fine(ratio: 4.21, dB: -1, t60: 0.42, up: 0.4, twin: -5, split: 37), Fine(ratio: 6.5, dB: -6, t60: 0.3, up: 0.3, twin: -5, split: 43) ]
func glint(_ c: Double, t60: Double = 500, side: Double = 1, bright: Double = 0, soft: Double = 1, stand: Double = 0, exact: Bool = false, seed: UInt64) -> Snd { var rg = Rng(seed), ps = [Partial]()
    for (i, q) in glass.enumerated() { let off = 0.0006*rg.pm(), f = c*q.ratio*(1+(exact && i == 0 ? 0 : off)), dB = q.dB+bright*log2(q.ratio)+0.8*rg.pm(), t = t60*q.t60*(1+0.06*rg.pm()), pan = side*[0.1, -0.4, 0.45, -0.3][i]
        ps.append(Partial(f: f, dB: dB, t60: t, up: q.up*soft, pan: pan, drift: exact && i == 0 ? 0 : [0.8, 1.9, 2.6, 3.1][i], hold: stand)); ps.append(Partial(f: f+q.split*(1+0.1*rg.pm()), dB: dB+q.twin, t60: t*0.9, up: q.up*soft, pan: -1.3*pan, drift: 1.3, hold: stand)) }
    return sing(ps, ms: t60*1.3+stand+20) }
/// The same glass with a hand on it: it speaks softly, stands for a moment and is closed.
func muted(_ f: Double, stands: Double = 46, closes: Double = 40, seed: UInt64) -> Snd { var rg = Rng(seed)
    let q: [(Double, Double, Double, Double)] = [ (1, 0, 320, 6), (2.4, -7.5, 130, 2.5), (4.21, -16.5, 70, 1.4), (6.5, -23.5, 45, 0.8) ]
    var o = sing(q.enumerated().map { i, q in Partial(f: f*q.0, dB: q.1+0.6*rg.pm(), t60: q.2, up: q.3, pan: [0, 0.15, -0.2, 0.2][i], drift: 0.5) }, ms: stands+closes+4)
    for i in 0..<o.n { let g = 1-rise((Double(i)/48-stands)/closes); o.l[i] *= g; o.r[i] *= g }
    return o }
/// A drop of water: a short soft tone that steps to another. The first swells, the second speaks at once and is soft at its end; where it begins a very small high tick, the skin of the water, and under it a short low tone (`low` Hz, `depth` dB), its weight. The two sides turn away from each other while it sounds (`turn`, degrees in all), which makes it wide and lets it move. With `one` false only the second tone is made: that is what the echo repeats. `bend`, `bend2`: how many semitones too low the first and the second tone begin; they rise to their pitch in 0.6 of `first` and in 10 ms and sink back by about half. `tickHz`, `tickMs`: pitch and length of the tick.
func drop(_ a: Double, _ b: Double, first: Double = 24, glide: Double = 5, t60: Double = 75, up: Double = 11, before: Double = -2, hold: Double = 7, release: Double = 34, sink: Double = 0, turn: Double = 105, tick: Double = -23, tickHz: Double = 4200, tickMs: Double = 0.9, bend: Double = 0, bend2: Double = 0, low: Double, depth: Double = -16, one: Bool = true) -> Snd {
    var o = Snd(ms: first+hold+release*2+t60), p = 0.0; let whole = first+hold+t60*0.45
    for i in 0..<o.n { let t = Double(i)/48, s = rise((t-first+glide/2)/glide), late = max(0, t-first); let q0 = min(1, t/first), arc = -bend*(1-rise(t/(first*0.6)))-0.5*bend*rise((q0-0.6)/0.4), arc2 = -bend2*(1-rise(late/10))-0.6*bend2*rise((late-10)/16); let f = a*pow(b/a, s)*pow(2, (arc*(1-s)+arc2*s)/12)*pow(2, -sink/12*(1-exp(-late/(t60*0.5)))); p += 2*Double.pi*f/sr
        let x = one ? dbl(before)*rise(t/up)*(0.8+0.2*t/first)*(1-rise((t-first+5)/6)) : 0, y = rise((t-first+0.8)/3.4)*exp(-6.9078*max(0, late-hold)/t60)*(1-rise((late-hold-release)/(release+t60*0.6))), th = turn*Double.pi/360*min(1.3, 0.1+0.9*t/whole)
        let q = t-first, k = q > -0.3 && q < tickMs-0.3 ? dbl(tick)*0.5*(1-cos(2*Double.pi*(q+0.3)/tickMs))*cos(2*Double.pi*tickHz*(q+0.3-tickMs/2)/1000) : 0
        let w = one && q > -2 ? dbl(depth)*rise((q+2)/5)*exp(-6.9078*max(0, q)/70)*sin(2*Double.pi*low*(q+2)/1000) : 0
        func v(_ th: Double) -> Double { (x+y)*(sin(p+th)+0.032*sin(2*p+0.6+th)+0.014*sin(3*p+1.1+th))+k+w }
        o.l[i] = v(th); o.r[i] = v(-th) }
    return o }
/// The same sound a little to one side (-1 … 1), as strong as before.
func placed(_ s: Snd, _ pan: Double) -> Snd { let l = cos((pan+1)*Double.pi/4)*1.41421, r = sin((pan+1)*Double.pi/4)*1.41421; return Snd(l: s.l.map { $0*l }, r: s.r.map { $0*r }) }
func mirrored(_ s: Snd) -> Snd { Snd(l: s.r, r: s.l) }

/// Takes the high end away without moving anything in time (a bell curve, -3 dB at f, -12 at twice f).
func dull(_ x: [Double], _ f: Double) -> [Double] { let sd = 0.1323/f*sr, H = Int(sd*5)+1; var h = (-H...H).map { exp(-0.5*pow(Double($0)/sd, 2)) }; let q = h.reduce(0, +); h = h.map { $0/q }
    return x.indices.map { i in var v = 0.0; for j in max(-H, -i)...min(H, x.count-1-i) { v += h[j+H]*x[i+j] }; return v } }
/// What is struck: when (ms), how strong, and how much of it goes into the echo.
struct Part { var at, dB: Double; var s: Snd; var echo: Double; var wet: Snd? = nil }      // `wet`: what the echo repeats, when it is not the whole sound
/// The room all of them stand in. The echo comes back every beat, each time weaker, darker and from the other side; behind it a short breath of air.
func room(_ parts: [Part], by: Double = -8, dark: Double = 5200, wide: Double = 5, times: Int = 6, every: Double, air: Double = -21, airMs: Double = 420, seed: UInt64 = 7) -> Snd {
    var o = Snd(ms: 10), e = Snd(ms: 10); for p in parts { o.add(p.s, at: p.at, p.dB); e.add(p.wet ?? p.s, at: p.at, p.dB+p.echo) }
    let near = 1/((1+pow(dbl(-wide), 2))/2).squareRoot(), far = near*dbl(-wide)
    for j in 1...max(times, 1) where times > 0 { e = Snd(l: dull(e.l, dark), r: dull(e.r, dark)); if j > 1 { e = e.scaled(by) }
        let right = j%2 == 1, d = every*Double(j); var a = e, b = e; a.r = .init(repeating: 0, count: e.n); b.l = a.r
        // weaker at the far ear, and no time between the ears: added up on a Mac with one speaker the echo is still there
        o.add(a.scaled(20*log10(right ? far : near)), at: d); o.add(b.scaled(20*log10(right ? near : far)), at: d) }
    if air > -60 { let n = Int(airMs*1.5*48); func answer(_ q: UInt64) -> [Double] { var g = Rng(q), z = 0.0, z2 = 0.0; var h = (0..<n).map { i -> Double in let t = Double(i)/48; let c = 1100+8500*exp(-t/(airMs*0.16)), k = 1-exp(-2*Double.pi*c/sr); z += k*(g.bell()-z); z2 += k*(z-z2)
            return z2*rise((t-7)/22)*exp(-6.9078*t/airMs) }; h = highpass(h, 240); let e = h.map { $0*$0 }.reduce(0, +).squareRoot(); return h.map { $0/e } }
        o.add(through(zip(o.l, o.r).map { ($0+$1)/2 }, answer(seed), answer(seed+1000)), at: 0, air) }
    return o }
