// DRAWER: the small cam lock of a wooden desk drawer with its little key. usage: make <output folder>
import Foundation
// ---- the parts
/// the plug and its housing: a thimble of zinc and brass, held by the wood
let plug = Body(seed: 211, count: 20, lo: 1500, hi: 8200, shape: [(1500, -7), (2300, 0), (4200, 0), (5600, -7), (8200, -16)], t60: 24, slope: 0.7, crowd: 0.5)
/// the cam: a small flat steel tongue
let cam = Body(seed: 223, count: 12, lo: 1100, hi: 5200, shape: [(1100, -3), (1900, 0), (3200, -5), (5200, -13)], t60: 20, slope: 0.6)
/// the drawer front: a small solid board
let board = Body(seed: 239, count: 24, lo: 290, hi: 2600, shape: [(290, -4), (420, 0), (850, 0), (1400, -7), (2600, -19)], t60: 36, slope: 0.5, crowd: 0.7)

func detent(_ f: inout Force, _ at: Double, _ q: inout Rng) { f.contact(at, n: 3, spread: 0.9, tau: (0.05, 0.12), fall: 12, &q) }
func lock() -> Stereo {
    let m = Mix(ms: 240); var q = Rng(s: 8009)
    var d = Force(m.ms); detent(&d, 0.5, &q)
    m.add(plug.play(d.x, at: 0.24), -5); m.add(board.play(d.x, at: 0.35), -14)
    var s = Force(m.ms); s.rub(4, 40, perMs: 6, tau: (0.05, 0.12), speed: { sin(Double.pi*(0.15+0.8*$0)) }, &q)
    m.add(plug.play(s.x, at: 0.6), -29)
    let e = 40.5
    var h = Force(m.ms); h.contact(e, n: 4, spread: 1.5, tau: (0.12, 0.3), fall: 13, &q)
    var w = Force(m.ms); w.contact(e, n: 4, spread: 1.8, tau: (0.3, 0.6), fall: 12, &q)
    m.add(board.play(w.x, at: 0.68), 0); m.add(cam.play(h.x, at: 0.9), -6)
    return m.finish(level: -26.6, end: 140, reflections: [(1.4, -18, -21, 2600), (3.7, -23, -21, 2000)], lowCut: 120)
}
func unlock() -> Stereo {
    let m = Mix(ms: 240); var q = Rng(s: 8017)
    var h = Force(m.ms); h.contact(0.5, n: 3, spread: 1.3, tau: (0.12, 0.3), fall: 13, &q)
    var w = Force(m.ms); w.contact(0.5, n: 3, spread: 1.5, tau: (0.26, 0.5), fall: 12, &q)
    m.add(board.play(w.x, at: 0.52), -3); m.add(cam.play(h.x, at: 0.9), -12)
    var s = Force(m.ms); s.rub(5, 38, perMs: 6, tau: (0.05, 0.12), speed: { sin(Double.pi*(0.05+0.8*$0)) }, &q)
    m.add(plug.play(s.x, at: 0.6), -29)
    var d = Force(m.ms); detent(&d, 38.5, &q)
    m.add(plug.play(d.x, at: 0.24), -0.5); m.add(board.play(d.x, at: 0.35), -11)
    return m.finish(level: -26.6, end: 120, reflections: [(1.4, -18, -21, 2600), (3.7, -23, -21, 2000)], lowCut: 120)
}
let folder = CommandLine.arguments[1]
write(lock(), folder+"/lock.wav"); write(unlock(), folder+"/unlock.wav"); print("press", pressed)
