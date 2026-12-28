import Foundation

/// Four bowed strings and a wooden body. A string is two waves that run from the bow to the bridge and to the finger and
/// back; under the bow the hair sticks to the string and slips again, once in every turn (Helmholtz motion). That is the
/// whole sound, there are no samples. `next` runs on the audio thread.
final class Bowed {
    /// Violin, in fifths: G3 D4 A4 E5.
    static let tuning = [55, 62, 69, 76]
    private static let line = 1024                     // enough for G3 at 96 kHz
    private struct Line {
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: Bowed.line)
        var w = 0
        init() { buf.initialize(repeating: 0, count: Bowed.line) }
        /// What was put in `d` samples ago.
        func read(_ d: Float) -> Float {
            var r = Float(w) - d
            if r < 0 { r += Float(Bowed.line) }
            let i = Int(r), f = r - Float(i), m = Bowed.line - 1
            let a = buf[(i + m) & m], b = buf[i & m], c = buf[(i + 1) & m], e = buf[(i + 2) & m]
            let c1 = 0.5 * (c - a), c2 = a - 2.5 * b + 2 * c - 0.5 * e, c3 = 0.5 * (e - a) + 1.5 * (b - c)
            return ((c3 * f + c2) * f + c1) * f + b
        }
        mutating func write(_ x: Float) { buf[w] = x; w = (w + 1) & (Bowed.line - 1) }
    }
    private final class Str {
        var bridge = Line(), finger = Line()
        var turn: Float = 200, turnTo: Float = 200     // samples of one whole turn
        var press: Float = 0, pressTo: Float = 0       // the hair on the string, 0...1
        var held: Float = 0, loud: Float = 0, open: Float = 1
        deinit { bridge.buf.deallocate(); finger.buf.deallocate() }
    }
    private let s = (0..<4).map { _ in Str() }
    private let sr: Float, dull: Float, glide: Float
    private var speed: Float = 0, speedTo: Float = 0, seed: UInt32 = 77, rough: Float = 0
    /// The body: its air, its wood and the bridge, each with frequency, sharpness and strength.
    private static let wood: [(hz: Float, q: Float, gain: Float)] = [(278, 14, 1.0), (465, 18, 1.1), (555, 20, 1.2), (840, 9, 0.7), (1150, 8, 0.7), (1650, 6, 0.6), (2500, 2.6, 1.3), (3600, 3, 0.6)]
    private var body: [(b: Float, a1: Float, a2: Float, z1: Float, z2: Float)] = []
    private var low: Float = 0, soft: Float = 0

    init(_ rate: Float) {
        sr = rate; dull = exp(-2 * .pi * 5200 / rate); glide = 1 - exp(-1 / (0.007 * rate))
        for m in Self.wood {
            let w = 2 * Float.pi * m.hz / rate, al = sin(w) / (2 * m.q), a0 = 1 + al
            body.append((al / a0 * m.gain, -2 * cos(w) / a0, (1 - al) / a0, 0, 0))
        }
        for i in 0..<4 { pitch(i, Double(Self.tuning[i])); s[i].turn = s[i].turnTo }
    }

    func pitch(_ i: Int, _ midi: Double) {
        let f = Float(440 * pow(2, (midi - 69) / 12)), w = 2 * Float.pi * f / sr
        s[i].turnTo = sr / f - atan2(dull * sin(w), 1 - dull * cos(w)) / w + 0.16     // the bridge filter holds it back too; the rest is measured
        s[i].open = midi < Double(Self.tuning[i]) + 0.3 ? 1 : 0
    }
    /// `v` in metres a second, + is a down-bow; `press` how firmly every string is under the hair.
    func bow(_ i: Int, _ press: Double) { s[i].pressTo = Float(press) }
    func bow(speed v: Double) { speedTo = Float(v) }

    func next() -> Float {
        speed += (speedTo - speed) * glide
        seed = seed &* 1664525 &+ 1013904223
        rough += (Float(Int32(bitPattern: seed)) / 2147483648 - rough) * 0.35          // rosin
        // Slow bows still speak: the string needs some speed to be pulled along at all.
        let v = abs(speed), pull = speed == 0 ? 0 : (speed < 0 ? -1 : 1) * min(1, v / 0.04) * (0.035 + 0.19 * min(1, v)) * (1 + 0.05 * rough)
        var sum: Float = 0
        for t in s {
            t.press += (t.pressTo - t.press) * glide
            if t.press < 0.0005, t.loud < 1e-6 { continue }
            t.turn += (t.turnTo - t.turn) * glide
            let near = t.turn * 0.135                                                   // the bow is a seventh of the string from the bridge
            t.held = (1 - dull) * t.bridge.read(near) + dull * t.held
            let fromBridge = -0.965 * t.held, fromFinger = -(t.open > 0 ? 0.995 : 0.985) * t.finger.read(t.turn - near)
            let slip = pull - fromBridge - fromFinger
            var grip: Float = 0
            if t.press > 0.0005 {      // a firm bow, and this far from the bridge: with these no note breaks at any speed
                let x = abs(slip * (3.2 - 2 * t.press)) + 0.75, y = x * x
                grip = min(0.98, max(0.01, 1 / (y * y))) * min(1, t.press * 3)
            }
            t.finger.write(fromBridge + slip * grip); t.bridge.write(fromFinger + slip * grip)
            t.loud = max(abs(t.held), t.loud * 0.9995)
            sum += t.held
        }
        var out = sum * 0.22
        for i in body.indices {
            let x = sum * body[i].b, y = x + body[i].z1
            body[i].z1 = body[i].z2 - body[i].a1 * y; body[i].z2 = -x - body[i].a2 * y
            out += y
        }
        low += (out - low) * (2 * .pi * 150 / sr); out -= low                           // so small a body has no lows
        soft += (out - soft) * 0.62
        return soft
    }
}
