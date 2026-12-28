import Foundation

/// Which strings the fingertips hold down, and at which fret. Any fingertip counts, the thumb too: in the measuring
/// sessions the player always took the one that was nearest. A camera cannot see a string being touched, so a fingertip
/// presses when it is over the neck and has come to rest there.
struct Fingers {
    /// Per fingertip, thumb first.
    struct Tip {
        var at: Vec?, string = 0, fret = 0, down = false, slowT: Double?, seenT = 0.0
        var home = 0.0, downT = 0.0                  // where it came down, in strings with fractions, and when
        var palm = 0.0, along = 0.0                  // where the palm was then, and at which fret the tip
        var pushed = 0.0, raw = 0.0, bend = 0.0, bending = false     // how far it pushes the string, in gaps; the pitch, in semitones
        mutating func straight() { pushed = 0; raw = 0; bend = 0; bending = false }
    }
    private(set) var tips = [Tip](repeating: Tip(), count: 5)
    private var palm: Vec?, palmFast = 0.0, lastT: Double?
    static let joints = [4, 8, 12, 16, 20]
    let landSpeed = 0.22, liftSpeed = 0.55, rest = 0.05, keep = 0.25, edge = 0.18
    /// Less than this is the unrest of a hand and of the camera, not a bend.
    static let slack = 0.3
    let grip = 0.12, farthest = 3.2, bendSpeed = 0.28, own = 0.5, stray = 0.6

    /// The highest fret held on every string; nil is an open string.
    var held: [Int?] {
        var f = [Int?](repeating: nil, count: 6)
        for t in tips where t.down { f[t.string] = max(f[t.string] ?? 0, t.fret) }
        return f
    }

    /// The finger that makes the note of a string: the one nearest to the bridge.
    private func top(_ s: Int) -> Tip? { tips.filter { $0.down && $0.string == s }.max { $0.fret < $1.fret } }
    /// Semitones every string is bent up, and how far it is pushed, in gaps, + towards the high E.
    var bends: [Double] { (0..<6).map { top($0)?.bend ?? 0 } }
    var pushed: [Double] { (0..<6).map { s in top(s).map { $0.pushed * Bend.way(s) } ?? 0 } }

    /// A finger that stays down and moves across the neck pushes its string along. The camera cannot see it lifted, so it must
    /// look like a bend: the string was struck, the finger pushes and the palm stays behind, it keeps to its fret, and it goes at
    /// the pace of a hand that has to pull. Otherwise the finger is on its way elsewhere.
    private func push(_ f: inout Tip, _ s: Double, _ fret: Double, _ palm: Double, _ speed: Double, _ rings: Bool, _ t: Double, _ dt: Double) {
        let far = (s - f.home) * Bend.way(f.string)
        if !f.bending {
            let mine = far - (palm - f.palm) * Bend.way(f.string)
            if far > Self.slack, rings, t - f.downT > grip, speed < bendSpeed, mine > own * far, abs(fret - f.along) < stray { f.bending = true }
            else {
                if abs(far) < Self.slack { let k = 1 - exp(-dt / 2); f.home += (s - f.home) * k; f.palm += (palm - f.palm) * k; f.along += (fret - f.along) * k }
                f.straight(); return
            }
        }
        if far - (palm - f.palm) * Bend.way(f.string) < own * 0.6 * far || abs(fret - f.along) > stray * 1.5 { f.straight(); f.home = s; f.palm = palm; f.along = fret; return }
        if far < Self.slack / 2 || (!rings && speed < landSpeed / 3) { f.straight(); if !rings { f.home = s }; return }
        f.pushed += (max(0, far - Self.slack) - f.pushed) * (1 - exp(-dt / 0.035))
        let was = f.raw
        f.raw = Bend.semitones(string: f.string, fret: f.fret, gaps: f.pushed)
        // Players hear when they are there and stop. A finger that has stopped near a semitone is on it: what is left is the camera's.
        let near = f.raw.rounded(), stopped = abs(f.raw - was) / dt < 4 && near >= 1 && abs(f.raw - near) < 0.35
        f.bend += ((stopped ? near : f.raw) - f.bend) * (1 - exp(-dt / 0.03))
    }

    /// `place` gives the string (0 = the low one, with fractions) and the fret (2.4 = in the third fret) under a point.
    /// Returns the strings whose fret changed, and if one finger landed by itself while the hand was still.
    mutating func watch(_ h: HandObs, _ t: Double, top: Int, rings: [Bool] = Array(repeating: false, count: 6), place: (Vec) -> (string: Double, fret: Double)) -> [(string: Int, fret: Int?, tap: Bool)] {
        let before = held, dt = min(0.1, max(0.001, t - (lastT ?? t - 0.017)))
        lastT = t
        let p = (h.p[5] + h.p[9] + h.p[17]) * (1.0 / 3)
        if let q = palm, (p - q).length / dt > 0.15 { palmFast = t }
        palm = p
        let hand = place(p).string
        for i in 0..<5 {
            guard h.ok(Self.joints[i]) else {                     // hidden for a moment: it stays where it was
                if t - tips[i].seenT > keep { tips[i] = Tip() }
                continue
            }
            var f = tips[i]
            let raw = h.p[Self.joints[i]], was = f.at ?? raw, now = was + (raw - was) * (1 - exp(-dt / 0.020))
            let speed = f.at == nil ? 9 : (now - was).length / dt
            f.at = now; f.seenT = t
            let (s, n) = place(now), extra = f.down ? edge : 0
            if f.down, speed <= liftSpeed { push(&f, s, n, hand, speed, rings[f.string], t, dt) }
            guard s > -0.5 - extra, s < 5.5 + extra, n > 0 - extra, n < Double(top) + extra else {
                f.down = false; f.slowT = nil; f.straight(); tips[i] = f
                continue
            }
            // A string or fret is left only when the fingertip is clearly over the next one.
            let string = f.down && (abs(s - Double(f.string)) < 0.5 + edge || f.bending && (s - f.home) * Bend.way(f.string) < farthest) ? f.string : min(5, max(0, Int(s.rounded())))
            let fret = f.down && n > Double(f.fret) - 1 - edge && n < Double(f.fret) + edge ? f.fret : min(top, max(1, Int(n.rounded(.up))))
            if speed < landSpeed { f.slowT = f.slowT ?? t } else { f.slowT = nil }
            if f.down {
                if string != f.string || speed > liftSpeed && fret == f.fret { f.down = false; f.straight() }   // along its string it slides
                else { f.fret = fret }
            }
            if !f.down, let slow = f.slowT, t - slow >= rest { f.down = true; f.string = string; f.fret = fret; f.home = s; f.downT = t; f.palm = hand; f.along = n; f.straight() }
            tips[i] = f
        }
        let after = held
        return (0..<6).filter { after[$0] != before[$0] }.map { ($0, after[$0], after[$0] != nil && t - palmFast > 0.12) }
    }
}

/// An aid that can be switched on, not how a guitar works: makes every press fit, so that nobody has to know the guitar: the notes are those of E minor pentatonic, in which
/// no two notes clash, and the strings without a finger ring in the E chord under them.
public enum Easy {
    static let notes: Set<Int> = [4, 7, 9, 11, 2]     // E G A B D
    /// The nearest fret that fits, never an open string: a press must be heard as one.
    public static func fret(string: Int, _ fret: Int) -> Int {
        (1...24).filter { notes.contains((Synth.tuning[string] + $0) % 12) }.min { (abs($0 - fret), -$0) < (abs($1 - fret), -$1) }!
    }
    /// All six strings with what is held.
    public static func frets(_ held: [Int?], drive: Bool) -> [Int] {
        let rest = Chord.neck[0].frets(drive: drive)
        return (0..<6).map { i in held[i].map { fret(string: i, $0) } ?? rest[i] }
    }
}
