import Foundation
import os

/// Electric guitar: six plucked strings (Karplus-Strong), amp, speaker, echo, room.
/// `render` runs on the audio thread: it allocates nothing and never waits.
public final class Synth {
    public static let tuning = [40, 45, 50, 55, 59, 64]   // E A D G B E, MIDI

    private struct Command { var kind = 0, string = 0, a = 0.0, b = 0.0 }   // 0 pluck, 1 pitch, 2 drive, 3 mute, 4 hammer, 5 palm, 6 which instrument, 7 bow on a string, 8 bow speed, 9 violin pitch, 10 key down, 11 key up, 12 pedal, 13 sound of the keys
    private static let ringSize = 256, line = 4096
    /// Palm: how much of the high tones passes at each turn; share of the string's swing it takes, per second.
    private static let felt: Float = 0.42, choke: Float = 14
    private var lock = os_unfair_lock_s()
    private let ring = UnsafeMutablePointer<Command>.allocate(capacity: Synth.ringSize)
    private var head = 0, tail = 0

    private final class StringState {
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: Synth.line)
        var w = 0, delay: Float = 400, target: Float = 400, loss: Float = 0, damp: Float = 0.996
        var prev: Float = 0, noise: Float = 0, wait = -1, burst = 0, level: Float = 0, env: Float = 0, soft = false
        // The palm on the string near the bridge: it takes the high tones away within a few turns, and the rest soon.
        var palm: Float = 0, palmTo: Float = 0, dull: Float = 0, late: Float = 0, hz: Float = 100
        init() { buf.initialize(repeating: 0, count: Synth.line) }
        deinit { buf.deallocate() }
    }
    private let s = (0..<6).map { _ in StringState() }
    private let bowed: Bowed
    private let keys: Keys
    private var now = Instrument.guitar
    private let sr: Float
    private var seed: UInt32 = 0x1234567
    private var drive: Float = 1, driveTo: Float = 1
    private var hpX: Float = 0, hpY: Float = 0, lastIn: Float = 0, dcX: Float = 0, dcY: Float = 0
    private var cab1 = Biquad(), cab2 = Biquad(), cab3 = Biquad()
    private let echo: UnsafeMutablePointer<Float>, echoLen: Int
    private var echoI = 0, echoLP: Float = 0
    private let comb: [UnsafeMutablePointer<Float>], combLen: [Int]
    private var combI = [0, 0, 0, 0]

    private struct Biquad {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0, z1: Float = 0, z2: Float = 0
        mutating func run(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
        static func lowpass(_ f: Float, _ q: Float, _ sr: Float) -> Biquad {
            let w = 2 * Float.pi * f / sr, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al
            return Biquad(b0: (1 - c) / 2 / a0, b1: (1 - c) / a0, b2: (1 - c) / 2 / a0, a1: -2 * c / a0, a2: (1 - al) / a0)
        }
        static func peak(_ f: Float, _ q: Float, _ db: Float, _ sr: Float) -> Biquad {
            let g = pow(10, db / 40), w = 2 * Float.pi * f / sr, al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al / g
            return Biquad(b0: (1 + al * g) / a0, b1: -2 * c / a0, b2: (1 - al * g) / a0, a1: -2 * c / a0, a2: (1 - al / g) / a0)
        }
    }

    public init(sampleRate: Double) {
        sr = Float(sampleRate); bowed = Bowed(Float(sampleRate)); keys = Keys(Float(sampleRate))
        ring.initialize(repeating: Command(), count: Synth.ringSize)
        func zeros(_ n: Int) -> UnsafeMutablePointer<Float> {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
        }
        echoLen = Int(sampleRate * 0.36)
        echo = zeros(echoLen)
        combLen = [0.0297, 0.0371, 0.0411, 0.0437].map { Int(sampleRate * $0) }
        comb = combLen.map(zeros)
        cab1 = .lowpass(4600, 0.75, sr); cab2 = .lowpass(5200, 0.6, sr); cab3 = .peak(2300, 0.9, 4, sr)
        for i in 0..<6 { setPitch(s[i], Double(Synth.tuning[i]), now: true) }
    }
    deinit { ring.deallocate(); echo.deallocate(); comb.forEach { $0.deallocate() } }

    // MARK: any thread

    private func send(_ c: Command) {
        os_unfair_lock_lock(&lock)
        let n = (head + 1) % Synth.ringSize
        if n != tail { ring[head] = c; head = n }
        os_unfair_lock_unlock(&lock)
    }
    public func pluck(string: Int, velocity: Double, delay: Double) { send(Command(kind: 0, string: string, a: velocity, b: delay)) }
    /// Changes the note under a ringing string: a slide, hammer-on or pull-off.
    public func fret(string: Int, _ fret: Int) { send(Command(kind: 1, string: string, a: Double(Synth.tuning[string] + fret))) }
    /// The same with fractions, for a bent string.
    public func pitch(string: Int, _ midi: Double) { send(Command(kind: 1, string: string, a: midi)) }
    /// The edge of the hand on this string at the bridge.
    public func palm(string: Int, _ on: Bool) { send(Command(kind: 5, string: string, a: on ? 1 : 0)) }
    /// A finger coming down on the neck: wakes a quiet string, leaves a ringing one alone.
    public func hammer(string: Int, velocity: Double, delay: Double) { send(Command(kind: 4, string: string, a: velocity, b: delay)) }
    public func play(_ i: Instrument) { send(Command(kind: 6, string: i.rawValue)) }
    public func down(_ midi: Int, velocity: Double) { send(Command(kind: 10, string: midi, a: velocity)) }
    public func up(_ midi: Int) { send(Command(kind: 11, string: midi)) }
    public func pedal(_ on: Bool) { send(Command(kind: 12, a: on ? 1 : 0)) }
    public func setSound(_ s: KeySound) { send(Command(kind: 13, string: KeySound.allCases.firstIndex(of: s)!)) }
    /// How firmly the bow is on every violin string, its speed in metres a second, and what the fingers hold.
    public func bow(press: [Double], speed: Double, midi: [Double]) {
        for i in 0..<4 { send(Command(kind: 9, string: i, a: midi[i])); send(Command(kind: 7, string: i, a: press[i])) }
        send(Command(kind: 8, a: speed))
    }
    public func setDrive(_ on: Bool) { send(Command(kind: 2, a: on ? 1 : 0)) }
    public func mute() { send(Command(kind: 3)) }

    // MARK: audio thread

    private func setPitch(_ v: StringState, _ midi: Double, now: Bool) {
        let f = Float(440 * pow(2, (midi - 69) / 12))
        v.loss = 0.22; v.hz = f
        // The dull filter holds this note back by so many samples; the string is made shorter by them.
        let w = 2 * Float.pi * f / sr, q = 1 - Synth.felt
        v.late = atan2(q * sin(w), 1 - q * cos(w)) / w
        v.target = sr / f - v.loss          // the loss filter adds its own delay
        if now { v.delay = v.target }
        v.damp = pow(0.001, 1 / (f * (5.5 - 2.2 * min(1, f / 660))))   // seconds to fade by 60 dB
    }

    private func take() {
        guard os_unfair_lock_trylock(&lock) else { return }   // next buffer, a few ms later
        while tail != head {
            let c = ring[tail]
            tail = (tail + 1) % Synth.ringSize
            switch c.kind {
            case 0: s[c.string].wait = Int(c.b * Double(sr)); s[c.string].level = Float(c.a); s[c.string].soft = false
            case 4 where s[c.string].wait < 0: s[c.string].wait = Int(c.b * Double(sr)); s[c.string].level = Float(c.a); s[c.string].soft = true
            case 4: break   // a stroke is already on its way
            case 1: setPitch(s[c.string], c.a, now: false)
            case 5: s[c.string].palmTo = Float(c.a)
            case 2: driveTo = Float(c.a)
            case 6: now = Instrument(rawValue: c.string) ?? .guitar
            case 7: bowed.bow(c.string, c.a)
            case 8: bowed.bow(speed: c.a)
            case 9: bowed.pitch(c.string, c.a)
            case 10: keys.down(c.string, c.a)
            case 11: keys.up(c.string)
            case 12: keys.pedal(c.a > 0)
            case 13: keys.still(); keys.sound = KeySound.allCases[c.string]
            default:
                keys.still()
                for i in 0..<4 { bowed.bow(i, 0) }
                bowed.bow(speed: 0)
                for v in s { v.damp = 0.90; v.wait = -1; v.burst = 0 }     // everything still
            }
        }
        os_unfair_lock_unlock(&lock)
    }

    private func strings() -> Float {
        var sum: Float = 0
        for v in s {
            if v.wait >= 0 {
                if v.wait == 0 {
                    v.burst = Int(v.target)
                    let f = sr / (v.target + v.loss)
                    v.damp = pow(0.001, 1 / (f * (5.5 - 2.2 * min(1, f / 660))))
                    if v.soft { v.level *= max(0.15, 1 - v.env / 0.12) }
                    else { for i in 0..<Synth.line { v.buf[i] *= 0.35 } }   // the pick stops the old note
                }
                v.wait -= 1
            }
            v.delay += (v.target - v.delay) * 0.0012
            v.palm += (v.palmTo - v.palm) * 0.002
            if v.palmTo == 0, v.palm < 0.001 { v.palm = 0 }
            var r = Float(v.w) - v.delay + v.palm * v.late
            if r < 0 { r += Float(Synth.line) }
            let i = Int(r), fr = r - Float(i)
            // cubic interpolation keeps the high strings from dying early
            let m = Synth.line - 1
            let y0 = v.buf[(i + m) & m], y1 = v.buf[i & m], y2 = v.buf[(i + 1) & m], y3 = v.buf[(i + 2) & m]
            let c0 = y1, c1 = 0.5 * (y2 - y0), c2 = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3, c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
            let x = ((c3 * fr + c2) * fr + c1) * fr + c0
            var y = v.damp * ((1 - v.loss) * x + v.loss * v.prev)
            v.prev = x
            if v.palm > 0 {
                v.dull += (y - v.dull) * Synth.felt
                y += (v.dull * (1 - Synth.choke / v.hz) - y) * v.palm
            } else { v.dull = y }
            if v.burst > 0 {
                seed = seed &* 1664525 &+ 1013904223
                let n = Float(Int32(bitPattern: seed)) / 2147483648
                v.noise += (n - v.noise) * (0.25 + 0.6 * v.level) * (1 - 0.5 * v.palm)      // harder is brighter
                y += v.noise * v.level * 0.6
                v.burst -= 1
            }
            v.env = max(abs(y), v.env * 0.9995)
            v.buf[v.w] = y
            v.w = (v.w + 1) & m
            sum += y
        }
        return sum
    }

    private func amp(_ x: Float) -> Float {
        drive += (driveTo - drive) * 0.0005
        // tighten the lows before the distortion
        let hp = x - hpX + 0.985 * hpY
        hpX = x; hpY = hp
        let gain = 1.6 + 26 * drive
        var acc: Float = 0
        for k in 1...4 {                       // 4x oversampled
            let u = (lastIn + (hp - lastIn) * Float(k) * 0.25) * gain
            acc += tanh(u + 0.18) - 0.178
        }
        lastIn = hp
        let y = acc * 0.25 * (0.85 - 0.45 * drive)
        let dc = y - dcX + 0.998 * dcY
        dcX = y; dcY = dc
        return cab3.run(cab2.run(cab1.run(dc)))
    }

    public func render(_ n: Int, _ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>) {
        take()
        for i in 0..<n {
            var a: Float = 0, b: Float = 0
            switch now {
            case .guitar: a = amp(strings()); b = a
            case .violin: a = bowed.next() * 1.6; b = a
            case .keys: (a, b) = keys.next()
            }
            let dry = 0.5 * (a + b), e = now == .guitar ? echo[echoI] : 0          // an amplifier has an echo, the others only the room
            echoLP += (e - echoLP) * 0.4
            echo[echoI] = dry + echoLP * 0.33
            echoI = (echoI + 1) % echoLen
            var l: Float = 0, r: Float = 0
            for k in 0..<4 {
                let o = comb[k][combI[k]]
                comb[k][combI[k]] = dry * 0.25 + o * 0.74
                combI[k] = (combI[k] + 1) % combLen[k]
                if k & 1 == 0 { l += o } else { r += o }
            }
            let wet: Float = now == .violin ? 0.45 : 0.28
            left[i] = tanh(0.75 * (a + 0.16 * e + wet * l))
            right[i] = tanh(0.75 * (b + 0.24 * e + wet * r))
        }
    }
}
