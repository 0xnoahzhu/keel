// BLOCK: a wooden stick on three blocks of hard wood. The bending modes of a short thick bar stand at 1, 2.6, 4.5 and 6.7 times the lowest one.
import Foundation
let desk: [(Double, Double, Double, Double)] = [(1.7, -21, -23, 4200), (4.4, -25, -22, 3000), (8.9, -29, -28, 2200)]
/// The stick itself: 12 g of beech in two fingers. Heard only in the first milliseconds.
let stick = bank(11, 16, 1900, 9500, eta: 0.045, hold: 14, rough: 5, hump(3300, 1.2, 9))
func modes(_ f0: Double, _ t: [(Double, Double, Double)]) -> [Mode] { t.enumerated().map { Mode(f: f0*$1.0, g: dbl($1.1)*([1, -1, 1, 1, -1, 1, -1, -1, 1, 1, -1, 1][$0 % 12]), t60: $1.2) } }
let solid: [(Double, Double, Double)] = [ (1, 0, 1), (1.79, -20, 0.52), (2.61, -8, 0.42), (3.37, -19, 0.33), (4.52, -12, 0.22), (5.23, -18, 0.19), (6.71, -15, 0.14), (7.9, -21, 0.11), (9.3, -19, 0.09) ]
let hollow: [(Double, Double, Double)] = [ (1, 0, 1), (1.31, -13, 0.42), (1.72, -15, 0.5), (2.36, -8, 0.42), (2.93, -14, 0.33), (3.61, -13, 0.27), (4.4, -15, 0.21), (5.7, -17, 0.16), (7.2, -19, 0.12), (9.1, -21, 0.09) ]
func block(_ f0: Double, _ table: [(Double, Double, Double)], t60: Double, soft: Double, stickDB: Double, seed: UInt64, v: UInt64) -> Snd {
    let t = Take(ms: 170, seed: seed), m = elsewhere(modes(f0, table).map { Mode(f: $0.f, g: $0.g, t60: $0.t60*t60) }, seed*10+v, 0.5, flips: 0)
    let c = cluster(seed*7, 4, over: 0.9, w: soft, fall: 0.38)
    t.hit(0.4, c, m, dB: 0)
    t.hit(0.4, cluster(seed*7+3, 5, over: 1.1, w: soft*0.45, fall: 0.6), elsewhere(stick, seed*10+v+50, 1), dB: stickDB)
    return t.down(desk) }
eight(high:   { block(1030, solid, t60: 88, soft: 0.26, stickDB: -17, seed: 1, v: $0) },
      middle: { block(772, solid, t60: 104, soft: 0.32, stickDB: -17, seed: 2, v: $0) },
      low:    { block(505, hollow, t60: 116, soft: 0.40, stickDB: -17, seed: 3, v: $0) },
      tick:   { v in let t = Take(ms: 90, seed: 4)      // the edge: the long bending hardly moves, the short modes and the stick do
          let e = modes(1030, solid.map { ($0.0*1.0, $0.0 < 1.5 ? -15 : $0.1+9, $0.2*0.45) }).map { Mode(f: $0.f, g: $0.g, t60: $0.t60*88) }
          t.hit(0.4, cluster(29, 4, over: 0.8, w: 0.16, fall: 0.45), e, dB: 0); t.hit(0.4, cluster(31, 4, over: 0.8, w: 0.1, fall: 0.5), stick, dB: -10); return t.down(desk) })
