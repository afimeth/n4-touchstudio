import Foundation

public enum Instrument: Int { case guitar, violin, keys }
public enum KeySound: String, CaseIterable { case piano, electric, organ }

/// The sound of the keyboard: every note is a sum of its partials, each with its own fading. No samples.
/// The piano's partials lie a little wide of whole multiples, as stiff steel strings have them, and every one is there twice,
/// a hair apart: the pair fades fast at first and then sings on. `next` runs on the audio thread.
final class Keys {
    static let voices = 40, groups = 4                       // eight partials each
    private typealias Eight = SIMD8<Float>
    private final class Voice {
        // Every partial is a pointer that turns and shrinks: its place, and what it is multiplied by at each sample.
        let re = UnsafeMutablePointer<Eight>.allocate(capacity: Keys.groups * 2), im = UnsafeMutablePointer<Eight>.allocate(capacity: Keys.groups * 2)
        let c = UnsafeMutablePointer<Eight>.allocate(capacity: Keys.groups * 2), s = UnsafeMutablePointer<Eight>.allocate(capacity: Keys.groups * 2)
        var midi = -1, held = false, age = 0, used = 0
        var gate: Float = 0, fall: Float = 1, rise: Float = 1, left: Float = 0.5, right: Float = 0.5
        var knock: Float = 0, knockFall: Float = 0, dull: Float = 0, loud: Float = 0
        init() { for p in [re, im, c, s] { p.initialize(repeating: .zero, count: Keys.groups * 2) } }
        deinit { for p in [re, im, c, s] { p.deallocate() } }
    }
    private let v = (0..<Keys.voices).map { _ in Voice() }
    private let sr: Float
    private var pedal = false, clock = 0, seed: UInt32 = 991
    var sound = KeySound.piano

    init(_ rate: Float) { sr = rate }

    /// How stiff the string of this note is: partial n is at n * sqrt(1 + stiff * n * n).
    static func stiff(_ midi: Int) -> Double { exp(0.0926 * Double(midi) - 13.64) + exp(-0.0847 * Double(midi) - 3.82) }

    func down(_ midi: Int, _ velocity: Double) {
        for o in v where o.midi == midi && o.gate > 0 { o.held = false; o.fall = fade(0.03) }      // struck again
        let o = v.first { $0.gate <= 0 } ?? v.min { ($0.held ? 1 : 0, $0.loud, $0.age) < ($1.held ? 1 : 0, $1.loud, $1.age) }!
        clock += 1
        o.midi = midi; o.held = true; o.age = clock; o.gate = sound == .organ ? 0.001 : 1; o.fall = 1; o.dull = 0
        o.rise = sound == .organ ? 1 / (0.006 * sr) : 1
        let hz = 440 * pow(2, Double(midi - 69) / 12), vel = min(1, max(0.05, velocity))
        // The player's side: low notes on the left, not far.
        let pan = min(1, max(-1, Double(midi - 64) / 40)) * 0.35
        o.left = Float((0.5 * (1 - pan)).squareRoot()); o.right = Float((0.5 * (1 + pan)).squareRoot())
        var n = 0
        for g in 0..<Keys.groups * 2 { o.re[g] = .zero; o.im[g] = .zero; o.c[g] = .zero; o.s[g] = .zero }
        func add(_ f: Double, _ a: Double, _ t60: Double) {
            guard n < Keys.groups * 16, f < Double(sr) * 0.42, abs(a) > 1e-5 else { return }
            let w = 2 * .pi * f / Double(sr), r = pow(0.001, 1 / (t60 * Double(sr)))
            o.re[n / 8][n % 8] = Float(a)
            o.c[n / 8][n % 8] = Float(r * cos(w)); o.s[n / 8][n % 8] = Float(r * sin(w))
            n += 1
        }
        switch sound {
        case .piano:
            let b = Self.stiff(midi), first = (1 + b).squareRoot(), bright = 700 + 3800 * pow(vel, 1.3) + 1.2 * hz
            let life = 14 * pow(2, -Double(midi - 48) / 15)                     // seconds the lowest partial needs for 60 dB
            let loud = 0.21 * pow(vel, 1.5)
            for k in 1...(Keys.groups * 8) {
                let d = Double(k), f = hz * d * (1 + b * d * d).squareRoot() / first       // the note itself is exactly in tune
                guard f < 11000 else { break }
                let a = loud * sin(d * .pi * 0.123) / pow(d, 0.75) / (1 + pow(f / bright, 2)) * 1.9
                let t = max(0.15, life / (1 + 0.35 * (d - 1) + pow(f / 4200, 2)))
                add(f, a * 0.78, t * 0.45); add(f * 1.00035, a * 0.22, t * 1.5)
            }
            o.knock = Float(0.034 * pow(vel, 1.4)); o.knockFall = pow(0.001, 1 / (0.045 * sr))
        case .electric:
            let loud = 0.21 * pow(vel, 1.2), life = 9 * pow(2, -Double(midi - 48) / 20), bark = pow(vel, 1.8)
            for (k, a) in [(1.0, 1.0), (2, 0.10 + 0.55 * bark), (3, 0.05 + 0.28 * bark), (4, 0.16 * bark), (5, 0.09 * bark), (6, 0.05 * bark)] {
                add(hz * k, loud * a * 0.7, life / (1 + 0.8 * (k - 1))); add(hz * k * 1.0004, loud * a * 0.3, life / (1 + 0.5 * (k - 1)))
            }
            add(hz * 7.0, loud * (0.05 + 0.16 * vel), 0.7); add(hz * 16.4, loud * 0.07 * vel, 0.18)     // the tine rings
            o.knock = 0.012 * Float(vel); o.knockFall = pow(0.001, 1 / (0.03 * sr))
        case .organ:                                                            // drawbars 16', 5 1/3', 8', 4', 2 2/3', 2'; a key is on or off
            for (k, a) in [(0.5, 0.75), (1.5, 0.45), (1, 1.0), (2, 0.55), (3, 0.30), (4, 0.22)] { add(hz * k, 0.06 * a, 600) }
            o.knock = 0.006; o.knockFall = pow(0.001, 1 / (0.006 * sr))
        }
        o.used = (n + 7) / 8
        o.loud = 1
    }

    private func fade(_ t60: Float) -> Float { pow(0.001, 1 / (t60 * sr)) }
    /// The damper falls back on the string. The highest strings of a piano have none.
    private func damp(_ o: Voice) {
        guard !(sound == .piano && o.midi >= 90) else { return }
        o.fall = fade(sound == .organ ? 0.05 : 0.18 + 0.30 * Float(max(0, 60 - o.midi)) / 40)
    }
    func up(_ midi: Int) {
        for o in v where o.midi == midi && o.held { o.held = false; if !pedal { damp(o) } }
    }
    func pedal(_ on: Bool) {
        pedal = on
        if !on { for o in v where !o.held && o.gate > 0 && o.fall == 1 { damp(o) } }
    }
    func still() { pedal = false; for o in v where o.gate > 0 { o.held = false; o.fall = fade(0.08) } }

    func next() -> (Float, Float) {
        var l: Float = 0, r: Float = 0
        seed = seed &* 1664525 &+ 1013904223
        let noise = Float(Int32(bitPattern: seed)) / 2147483648
        for o in v where o.gate > 0 {
            var sum = Eight.zero
            for g in 0..<o.used {
                let a = o.re[g], b = o.im[g], c = o.c[g], s = o.s[g]
                o.re[g] = a * c - b * s
                let y = a * s + b * c
                o.im[g] = y; sum += y
            }
            if o.rise < 1, o.fall == 1 { o.gate = min(1, o.gate + o.rise) } else { o.gate *= o.fall }
            o.knock *= o.knockFall
            o.dull += (noise * o.knock - o.dull) * 0.08
            let x = (sum.sum() + o.dull * 4) * o.gate
            o.loud = max(abs(x), o.loud * 0.9997)
            if o.loud < 2e-5 || o.gate < 1e-4 && o.fall < 1 { o.gate = 0; o.midi = -1; o.held = false }
            l += x * o.left; r += x * o.right
        }
        return (l, r)
    }
}
