// The score of the ten sounds. usage: make-glass <folder for the ten files> <folder with lock.wav and unlock.wav of the drawer (../lock)>
import AVFoundation
let out = CommandLine.arguments[1]+"/", drawer = CommandLine.arguments[2]+"/"
func save(_ name: String, _ lv: Double, _ s: Snd) { _ = write(s, out+name+".wav", level: lv) }

/// One stroke on a bowl: the tone, and the glitter above it. `place`: where the bowl stands; its two sides drift apart towards that side.
func stroke(_ at: Double, _ dB: Double, _ f: Double, _ c: Double, glitter: Double, t60: Double, swell: Double = 48, hold: Double = 40, spark: Double = 500, place: Double, bright: Double = 0, soft: Double = 1, bodyEcho: Double = -17, glintEcho: Double = -3, stand: Double = 0, exact: Bool = false, seed: UInt64) -> [Part] { let side = place < 0 ? -1.0 : 1.0
    return [ Part(at: at, dB: dB, s: placed(bowl(f, t60: t60, swell: swell, hold: hold, drift: 0.8*side), place), echo: bodyEcho), Part(at: at, dB: dB+glitter, s: placed(glint(c, t60: spark, side: side, bright: bright, soft: soft, stand: stand, exact: exact, seed: seed), place*0.6), echo: glintEcho) ] }

// Filled: two bowls 122 ms apart, the second a fifth smaller and 4 phon stronger; D glitters over the G, B over the D: all of it stands on one G (2 : 3 : 12 : 20), a bright chord that sounds like one thing. The glitter falls and comes back with every echo (7 to 10 dB, as in Glass) instead of standing as a thin line.
save("fill", -27, room(stroke(0, 1, G4, D7, glitter: -15.5, t60: 460, swell: 42, hold: 34, spark: 340, place: -0.16, glintEcho: -7, stand: 25, exact: true, seed: 1) + stroke(beats(48), 0, D5, B7, glitter: -12, t60: 415, swell: 46, hold: 80, spark: 340, place: 0.16, glintEcho: -7, stand: 25, exact: true, seed: 2), by: -8, every: beats(48), seed: 11))
// An order was accepted, changed, cancelled: a fingertip on the rim, twice.
let rim = { (s: UInt64, place: Double) in placed(sing([Partial(f: B5, dB: 0, t60: 118, up: 3.4, drift: 0.5, hold: 8)], ms: 220).with(glint(D7, t60: 110, bright: -2.5, soft: 1.8, seed: s), -11), place) }
save("order", -31, room([Part(at: 0, dB: 0, s: rim(3, -0.22), echo: -19), Part(at: beats(34), dB: -2, s: rim(4, 0.22), echo: -18)], by: -11, dark: 4200, times: 3, every: beats(34), air: -27, airMs: 240, seed: 12))
// Any other notice: two drops that rise and roll away; both tones come up from below like water, with a very small bright tick between them.
let up = drop(D5, A5, turn: 150, tick: -16, tickHz: 7000, tickMs: 0.35, bend: 2.5, bend2: 1.3, low: A4/2), upEcho = drop(D5, A5, turn: 150, tick: -16, tickHz: 7000, tickMs: 0.35, bend: 2.5, bend2: 1.3, low: A4/2, one: false)
save("systemNotice", -27.8, room([Part(at: 0, dB: 0, s: up, echo: -15, wet: upEcho), Part(at: beats(44), dB: -1.5, s: mirrored(up), echo: -13.5, wet: mirrored(upEcho))], by: -9.5, dark: 2800, wide: 9, times: 5, every: beats(44), air: -31, airMs: 260, seed: 13))
// A price alert came true: a small high bowl, three times, growing; under the last one the G opens.
func ting(_ at: Double, _ dB: Double, _ t: Double, _ hold: Double, _ place: Double, _ s: UInt64) -> [Part] { [Part(at: at, dB: dB, s: placed(bowl(D6, t60: t, swell: 9, touch: 0.5, hold: hold, drift: 1.2), place), echo: -18), Part(at: at, dB: dB-11, s: placed(glint(G7, t60: 240, side: s%2 == 0 ? 1 : -1, seed: s), place), echo: -5)] }
save("priceAlert", -25.1, room(ting(0, -6, 220, 14, -0.22, 5) + ting(beats(42), -3, 230, 16, 0.22, 6) + ting(beats(84), 0, 390, 36, 0, 7) + [Part(at: beats(84), dB: -7, s: bowl(G5, t60: 400, swell: 40, touch: 0.2, hold: 50, drift: -0.9), echo: -17)], every: beats(42), seed: 14))
// The connection is gone: two drops that fall and go under; each comes up by two semitones first, then falls.
func fall(_ one: Bool) -> Snd { drop(A5, D5, first: 30, glide: 9, t60: 150, before: -0.5, hold: 14, release: 50, turn: 135, tick: -20, tickMs: 0.6, bend: 2, bend2: 1.2, low: D4, depth: -18, one: one) }
func under(_ one: Bool) -> Snd { mirrored(drop(D5, G4, first: 38, glide: 13, t60: 300, before: -0.5, hold: 20, release: 110, sink: 0.6, turn: 100, tick: -26, tickMs: 0.6, bend: 2, bend2: 1.2, low: G4/2, depth: -15, one: one)) }
save("connectionLost", -23, room([Part(at: 0, dB: -1, s: fall(true), echo: -17, wet: fall(false)), Part(at: beats(66), dB: 0, s: under(true), echo: -14, wet: under(false))], by: -11.5, dark: 1400, wide: 8, times: 2, every: beats(66), air: -27, airMs: 320, seed: 15))
// Refused: the bowl with a hand on it, twice, a little left and right, and nothing after it but the breath of the room.
save("reject", -26, room([Part(at: 0, dB: 0, s: placed(muted(E4, seed: 8), -0.1), echo: -60), Part(at: beats(44), dB: 0, s: placed(muted(E4, seed: 9), 0.1), echo: -60)], times: 0, every: 100, air: -24, airMs: 240, seed: 16))
// An option is about to expire: one calm bowl, twice, slow. The echo keeps the distance of the strokes, so that nothing ticks between them.
save("optionRisk", -24, room(stroke(0, 0, B4, B6, glitter: -23, t60: 340, swell: 60, hold: 50, spark: 340, place: -0.12, bright: -2.5, soft: 2, bodyEcho: -21, glintEcho: -10, seed: 20) + stroke(beats(96), -1, B4, B6, glitter: -23, t60: 350, swell: 60, hold: 56, spark: 340, place: 0.12, bright: -2.5, soft: 2, bodyEcho: -21, glintEcho: -10, seed: 21), by: -10, times: 1, every: beats(96), seed: 17))
// The margin gets thin: a low bell, E with its octave and its twelfth; three times, firm.
func firm(_ at: Double, _ dB: Double, _ t: Double, _ s: UInt64) -> [Part] { let side = s%2 == 0 ? 1.0 : -1.0
    let bell = sing([ Partial(f: E4, dB: 0, t60: t, up: 14, touch: 0.35, drift: 0.8*side, hold: 46),
        Partial(f: E5, dB: -3, t60: t*0.72, up: 5, touch: 0.6, pan: 0.3*side, drift: 0.8), Partial(f: B5, dB: -10, t60: t*0.5, up: 3, touch: 0.7, pan: -0.4*side, drift: 1) ], ms: t*1.35+20)
    return [ Part(at: at, dB: dB, s: bell, echo: -19), Part(at: at, dB: dB-19, s: glint(B6, t60: 280, side: side, bright: -1, seed: s), echo: -8) ] }
save("marginWarning", -25.6, room(firm(0, -1, 270, 22) + firm(beats(60), -0.5, 270, 23) + firm(beats(120), 0, 330, 24), by: -11, times: 2, every: beats(60), air: -25, seed: 18))

// ---- lock and unlock: the lock of the drawer itself, with the glass of the set on its two clicks and in the same room.
// Its clicks stand 40 ms apart (lock 0.5 and 40.5 ms, unlock 0.5 and 38.5 ms). Locking falls and is shut at once, dry; unlocking is left open, with the echo of the set behind it.
func load(_ p: String) -> Snd { let f = try! AVAudioFile(forReading: URL(fileURLWithPath: p)); let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!; try! f.read(into: b); let n = Int(b.frameLength)
    return Snd(l: (0..<n).map { Double(b.floatChannelData![0][$0]) }, r: (0..<n).map { Double(b.floatChannelData![Int(f.processingFormat.channelCount)-1][$0]) }) }
/// A fingertip on small glass: it speaks at once.
func tap(_ f: Double, _ c: Double, t60: Double, spark: Double, glitter: Double, hold: Double = 4, bright: Double = -2, seed: UInt64) -> Snd {
    sing([Partial(f: f, dB: 0, t60: t60, up: 1.8, touch: 0.4, drift: 0.6, hold: hold), Partial(f: f*2.36, dB: -13, t60: t60*0.45, up: 0.9, touch: 0.5, pan: 0.3, drift: 1.2)], ms: t60*1.35+hold+20).with(glint(c, t60: spark, bright: bright, soft: 1.3, seed: seed), glitter) }
save("lock", -27, room([Part(at: 0, dB: 0, s: load(drawer+"lock.wav"), echo: -60), Part(at: 0.5, dB: -27, s: placed(tap(B5, D7, t60: 60, spark: 70, glitter: -5, seed: 35), -0.2), echo: -60), Part(at: 40.5, dB: -19, s: placed(muted(D5, stands: 26, closes: 44, seed: 36), 0.12), echo: -60)], times: 0, every: 100, air: -25, airMs: 220, seed: 25))
save("unlock", -27, room([Part(at: 0, dB: 0, s: load(drawer+"unlock.wav"), echo: -60), Part(at: 38.5, dB: -19.5, s: placed(tap(B5, D7, t60: 240, spark: 210, glitter: -8, hold: 14, seed: 37), -0.12), echo: -13)], by: -10, dark: 4200, times: 3, every: beats(42), air: -25, airMs: 240, seed: 26))
extension Snd { func with(_ s: Snd, _ dB: Double) -> Snd { var o = self; o.add(s, at: 0, dB); return o } }
