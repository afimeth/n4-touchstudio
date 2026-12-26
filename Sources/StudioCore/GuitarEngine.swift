import Foundation

/// Mirrored picture coordinates in units of picture height: x right, y down.
public struct Vec: Equatable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static func + (a: Vec, b: Vec) -> Vec { Vec(a.x + b.x, a.y + b.y) }
    public static func - (a: Vec, b: Vec) -> Vec { Vec(a.x - b.x, a.y - b.y) }
    public static func * (a: Vec, k: Double) -> Vec { Vec(a.x * k, a.y * k) }
    public var length: Double { hypot(x, y) }
    public func dot(_ b: Vec) -> Double { x * b.x + y * b.y }
}

/// 21 joints in MediaPipe order. Joints the detector is unsure of have a low confidence.
public struct HandObs {
    public var p: [Vec], c: [Double]
    public init(p: [Vec], c: [Double]) { self.p = p; self.c = c }
    static let good = 0.25
    var goodCount: Int { c.reduce(0) { $0 + ($1 > Self.good ? 1 : 0) } }
    /// Mean of the joints that were really seen.
    var center: Vec {
        var s = Vec(0, 0), w = 0.0
        for i in 0..<21 where c[i] > Self.good { s = s + p[i] * c[i]; w += c[i] }
        return w > 0 ? s * (1 / w) : p[9]
    }
    func ok(_ i: Int) -> Bool { c[i] > Self.good }
}

/// Where the player's face is, and how high it is in the picture.
public struct FaceObs {
    public var at: Vec, height: Double
    public init(at: Vec, height: Double) { self.at = at; self.height = height }
}

/// Six notes, low string first, as frets above standard tuning.
public struct Chord: Equatable {
    public let name: String, power: String, root: Int, minor: Bool
    /// Clean sound: the full barre chord. Drive: root and fifth only, thirds turn to mud there.
    public func frets(drive: Bool) -> [Int] {
        (drive ? [0, 2, 2, 4, 0, 0] : minor ? [0, 2, 2, 0, 0, 0] : [0, 2, 2, 1, 0, 0]).map { $0 + root }
    }
    /// One for every fret, 0 = open strings. Clean, the ones in E minor keep the chord of that key.
    public static let neck: [Chord] = zip(
        ["E", "F", "F♯", "G", "G♯", "A", "A♯", "B", "C", "C♯", "D", "D♯", "E"],
        [true, false, true, false, true, false, false, true, false, true, false, true, true]
    ).enumerated().map { fret, c in
        let high = fret == 12 ? "′" : ""
        return Chord(name: c.0 + (c.1 ? "m" : "") + high, power: c.0 + "5" + high, root: fret, minor: c.1)
    }
}

public enum GuitarEvent: Equatable {
    case spark, appear, vanish
    /// string 0 = low E; delay in seconds, so one sweep is a strum and not a block
    case pluck(string: Int, velocity: Double, delay: Double)
    case chord(Int)
    /// index finger on the neck: pressed (hammer-on) or lifted (pull-off)
    case finger(down: Bool)
}

/// Hands in, guitar out. No clock, camera or sound in here.
/// All lengths inside are in player units: picture heights at the distance where `scale` is 1. A player who
/// is nearer to the camera, or a longer lens, gets a bigger guitar with the same feel. `state` is in picture units.
public final class GuitarEngine {
    public enum Phase: Equatable { case idle, touching, opening, playing, closed }

    // summon / dismiss
    /// Hands meet at 0.06...0.10 when playing high on the neck; put together on purpose they are at 0.03.
    let closeDist = 0.045
    let touchDist = 0.10, partDist = 0.15, openDist = 0.24, touchHold = 0.10, closeHold = 0.30
    // strings, as distance across the neck
    public static let spacing = 0.020
    let edge = 0.004, minSpeed = 0.02, gap = 0.25
    // The thumb alone, snapping down: how far, within how long, and how surely seen
    let snapDist = 0.014, snapTime = 0.11, snapSure = 0.6
    // The guitar hangs still. It follows only by what a hand is beyond these, on average: the player moved.
    let looseAngle = 0.17, looseAcross = 0.012, looseAlong = 0.12
    // neck
    /// The 12th fret is this far from the plucking point, the nut at the other end. Any closer and the hands meet.
    public static let twelfth = 0.17
    let slack = 0.012, restFret = 2.5, liftOn = 0.12, liftOff = 0.05

    // the player's distance and place, from the face: it is always seen, and playing does not change it
    /// Face height at scale 1. The guitar is nearer to the camera than the face, so it grows faster.
    static let faceHeight = 0.193, nearer = 1.3
    let looseScale = 0.10, looseFace = 0.06

    public private(set) var phase = Phase.idle
    public private(set) var scale = 1.0
    public private(set) var body = Vec(0, 0)      // where the strings are plucked
    public private(set) var angle = 0.0           // of the neck, y down
    public private(set) var nut = 0.6             // body -> nut
    public private(set) var side = 1.0            // which way across the neck is "down"
    public private(set) var growth = 0.0          // 0...1 while it is pulled open
    public private(set) var sparkAt = Vec(0, 0)
    public private(set) var chord = 0
    public private(set) var fingerDown = true
    public private(set) var pick: Vec?            // plucking point, for drawing
    /// Where the strumming hand should be looked for if its joints blur away.
    public var searchCenter: Vec? { phase == .playing ? (pick ?? body) * scale : nil }

    /// The chord that sounds: a lifted index finger gives the one two frets down, or G over the open strings.
    public var sounding: Int { fingerDown ? chord : (chord == 0 ? 3 : max(0, chord - 2)) }

    private var phaseT = 0.0, farT = 0.0, closeT: Double?, lastSeenT = 0.0
    private var neckP = Vec(0, 0), strumP = Vec(0, 0), neckT = 0.0, strumT = 0.0
    private var lastTips: (Vec, Vec)?
    private var thumb: [(t: Double, s: Double, palm: Double)] = [], pluckedT = 0.0, pickT = 0.0
    private var lift: Double?, liftRest = 0.0     // how much longer the index is than its neighbours: now, and usually
    private var openNut = 0.6, chordAt = Vec(0, 0)   // neck length when it was opened; fingertips at the last chord
    private var neckRest = 0.0, strumRest = Vec(0, 0)   // where the hands are on average: angle of the neck hand, plucking point
    private var tipP = Vec(0, 0), tipOffset: Vec?    // fingertips on the neck, and where they are from the middle of the hand
    private var offsets = [Vec](repeating: Vec(0, 0), count: 21), learned = false
    private var motionOffset: Vec?
    private var passed = [Bool?](repeating: nil, count: 6)
    private var lastT: Double?
    private var faces: [FaceObs] = [], face: FaceObs?, faceRest: Vec?, resizing = false, following = false

    public init() {}

    public func reset() {
        phase = .idle; growth = 0; closeT = nil; lastT = nil; pick = nil; learned = false; motionOffset = nil; lastTips = nil
    }

    /// Unit vector along the neck, and across it from the low to the high string.
    public var along: Vec { Vec(cos(angle), sin(angle)) }
    public var across: Vec { Vec(-sin(angle) * side, cos(angle) * side) }

    static func tipDistance(_ a: HandObs, _ b: HandObs) -> (Double, Vec)? {
        var best: (Double, Vec)?
        for i in [4, 8, 12] where a.ok(i) {
            for j in [4, 8, 12] where b.ok(j) {
                let d = (a.p[i] - b.p[j]).length
                if d < best?.0 ?? 9 { best = (d, (a.p[i] + b.p[j]) * 0.5) }
            }
        }
        return best
    }

    /// `motion` is the centre of what moved near the strumming hand, if the caller measured it.
    /// `face` is given whenever it was measured, which may be less often than the hands.
    public func process(_ all: [HandObs], motion: Vec? = nil, face: FaceObs? = nil, _ t: Double) -> [GuitarEvent] {
        let dt = min(max(t - (lastT ?? t - 0.033), 0.001), 0.2)
        lastT = t
        adapt(face, t, dt)
        let k = 1 / scale
        let hands = all.filter { $0.goodCount >= 4 }.map { HandObs(p: $0.p.map { $0 * k }, c: $0.c) }
        let motion = motion.map { $0 * k }
        if !hands.isEmpty { lastSeenT = t }
        let tips = hands.count == 2 ? Self.tipDistance(hands[0], hands[1]) : nil
        switch phase {
        case .idle:
            if let (d, at) = tips, d < touchDist { sparkAt = at; phase = .touching; phaseT = t; farT = t }
            return []
        case .closed:   // after a dismissal the hands have to part once before a new guitar
            if hands.count < 2 || (tips?.0 ?? 1) > 0.3 { phase = .idle }
            return []
        case .touching, .opening:
            return open(hands, tips, t)
        case .playing:
            return play(hands, tips, motion, t, dt)
        }
    }

    /// Follow the player, not the hands: size with the distance, place when face and strumming hand moved the same way.
    private func adapt(_ seen: FaceObs?, _ t: Double, _ dt: Double) {
        if let f = seen, f.height > 0.04 {
            // A hand in front of the face gives a wrong one for up to a second: take the middle of the last ones.
            faces = faces.suffix(8) + [f]
            func middle(_ n: Int, _ v: (FaceObs) -> Double) -> Double { let s = faces.suffix(n).map(v).sorted(); return s[s.count / 2] }
            face = FaceObs(at: Vec(middle(5) { $0.at.x }, middle(5) { $0.at.y }), height: middle(9) { $0.height })
        }
        guard let f = face else { return }
        let fits = min(1.8, max(0.6, pow(f.height / Self.faceHeight, Self.nearer)))
        switch phase {
        case .idle, .closed: resize(fits); faceRest = nil
        case .touching, .opening: break
        case .playing:
            if t - phaseT < 0.7 { resize(fits); faceRest = f.at; resizing = false; following = false; return }
            let off = log(fits / scale)
            if abs(off) > looseScale { resizing = true } else if abs(off) < 0.02 { resizing = false }
            if resizing { resize(scale * exp(off * (1 - exp(-dt / 0.5)))) }

            let rest = faceRest ?? f.at, d = f.at - rest
            if d.length > looseFace { following = true } else if d.length < 0.01 { following = false }
            faceRest = rest + d * (1 - exp(-dt / 6))         // sitting differently is not moving
            guard following else { return }
            let way = d * (1 / max(d.length, 0.001))
            let hand = ((strumRest - body) * scale).dot(way)   // a head that turns alone moves nothing
            guard t - strumT < gap, hand > 0.4 * d.length else { return }
            let step = way * (min(hand, d.length) * (1 - exp(-dt / 0.25)))
            body = body + step * (1 / scale); faceRest = rest + step
        }
    }

    /// Everything stays where it is in the picture; only the guitar changes its size.
    private func resize(_ to: Double) {
        let k = scale / to
        guard k != 1 else { return }
        scale = to
        for v in [\GuitarEngine.body, \.neckP, \.strumP, \.sparkAt, \.tipP, \.chordAt, \.strumRest] { self[keyPath: v] = self[keyPath: v] * k }
        pick = pick.map { $0 * k }
        lastTips = lastTips.map { ($0.0 * k, $0.1 * k) }
        tipOffset = tipOffset.map { $0 * k }; motionOffset = motionOffset.map { $0 * k }
        for i in 0..<21 { offsets[i] = offsets[i] * k }
        thumb = []
    }

    private func open(_ hands: [HandObs], _ tips: (Double, Vec)?, _ t: Double) -> [GuitarEvent] {
        var out: [GuitarEvent] = []
        if let (d, at) = tips {
            lastTips = (hands[0].center, hands[1].center)
            farT = t
            if d < touchDist {
                if phase == .opening { phase = .touching; phaseT = t; growth = 0 }
                sparkAt = at
                if t - phaseT >= touchHold && growth == 0 { growth = 0.001; out.append(.spark) }
                return out
            }
            if d > partDist {
                guard growth > 0 else { phase = .idle; return [] }   // brushed past each other
                phase = .opening
            }
            if phase == .opening {
                growth = min(1, max(0.05, (d - touchDist) / (openDist - touchDist)))
                place(hands[0].center, hands[1].center)
                if d >= openDist { return out + begin(hands, t) }
            }
            return out
        }
        // One hand blurred or left the picture while pulling: finish from what we saw last.
        if phase == .opening, growth > 0.45, t - farT > 0.08 { return out + begin(hands, t) }
        if t - farT > 0.5 { phase = .idle; growth = 0 }
        return out
    }

    /// The higher hand holds the neck; works for left and right handed players.
    private func place(_ a: Vec, _ b: Vec) {
        (neckP, strumP) = a.y < b.y ? (a, b) : (b, a)
        body = strumP
        let v = neckP - strumP
        angle = atan2(v.y, v.x)
        side = cos(angle) >= 0 ? 1 : -1
        nut = max(0.42, v.length)
    }

    private func begin(_ hands: [HandObs], _ t: Double) -> [GuitarEvent] {
        if let (a, b) = lastTips { place(a, b) }
        phase = .playing; phaseT = t; growth = 1
        neckT = t; strumT = t; closeT = nil
        chord = Self.chord(atFret: restFret); fingerDown = true; pick = nil
        learned = false; motionOffset = nil; tipOffset = nil; tipP = neckP; lift = nil; thumb = []
        passed = Array(repeating: nil, count: 6)
        return [.appear]
    }

    private func play(_ hands: [HandObs], _ tips: (Double, Vec)?, _ motion: Vec?, _ t: Double, _ dt: Double) -> [GuitarEvent] {
        var out: [GuitarEvent] = []
        // Fingertips together again, held: the guitar goes away.
        if let (d, _) = tips, d < touchDist, t - phaseT > 1 {
            closeT = closeT ?? t
            if t - closeT! >= closeHold, d < closeDist { reset(); phase = .closed; return [.vanish] }
        } else { closeT = nil }
        if t - lastSeenT > 12 { reset(); return [.vanish] }

        // Which hand is which: whatever is nearest to where each one was.
        var neck: HandObs?, strum: HandObs?
        if hands.count == 2 {
            let (a, b) = (hands[0].center, hands[1].center)
            let straight = (a - neckP).length + (b - strumP).length, crossed = (b - neckP).length + (a - strumP).length
            (neck, strum) = straight <= crossed ? (hands[0], hands[1]) : (hands[1], hands[0])
        } else if let h = hands.first {
            if (h.center - neckP).length <= (h.center - strumP).length { neck = h } else { strum = h }
        }

        let settling = t - phaseT < 0.7
        if let h = neck, h.goodCount >= 10 {
            neckT = t
            let v = h.center - body
            if v.length > 0.15 {
                var d = atan2(v.y, v.x) - angle
                while d > .pi { d -= 2 * .pi }
                while d < -.pi { d += 2 * .pi }
                if settling {
                    angle += d * (1 - exp(-dt / 0.05)); neckRest = 0
                } else {
                    neckRest += (d - neckRest) * (1 - exp(-dt / 0.5))
                    let pull = Self.beyond(neckRest, looseAngle) * (1 - exp(-dt / 0.4))
                    angle += pull; neckRest -= pull
                }
                neckP = h.center
                let before = tipP
                tipP = settling ? fingertips(h) : tipP + (fingertips(h) - tipP) * (1 - exp(-dt / 0.025))
                let reach = (tipP - body).dot(along)
                if settling {
                    // The hand opens the guitar at the third fret: chords on both sides of it.
                    let part = Self.part(ofFret: restFret)
                    nut = max(0.42, min(1.1, (reach - part * Self.twelfth) / (1 - part))); openNut = nut; chordAt = tipP
                } else {
                    // Back to the length it was opened with, but only under a moving hand.
                    if (tipP - before).length / dt > 0.2 { nut += (openNut - nut) * (1 - exp(-dt / 2)) }
                    out += fret(reach)
                }
            }
            out += finger(h, dt, settling)
        }

        var point: Vec?
        if let h = strum {
            point = pickPoint(h)
            strumP = h.center; strumT = t
            if let m = motion, let p = point, h.goodCount >= 12 {
                let o = p - m
                motionOffset = motionOffset.map { $0 + (o - $0) * 0.2 } ?? o
            }
        } else if let m = motion, let o = motionOffset, (m + o - (pick ?? body)).length < 0.3 {
            point = m + o
            strumP = strumP + (m + o - (pick ?? strumP)) * 0.8
        }
        if let p = point {
            if settling { body = body + (p - body) * (1 - exp(-dt / 0.10)); strumRest = body } else {
                let hit = strings(p, t, dt)
                if !hit.isEmpty { pluckedT = t }
                out += hit
                if let h = strum { out += snap(h, t) }
            }
            pick = p; pickT = t
            strumT = t
        } else if t - strumT > gap { pick = nil }
        return out
    }

    /// Between the thumb and the index tip. If they are blurred, the seen joints tell where it would be.
    private func pickPoint(_ h: HandObs) -> Vec {
        if h.ok(4) && h.ok(8) && h.goodCount >= 14 {
            let p = (h.p[4] + h.p[8]) * 0.5
            let k = learned ? 0.15 : 1.0
            for i in 0..<21 where h.ok(i) { offsets[i] = offsets[i] + (p - h.p[i] - offsets[i]) * k }
            learned = true
        }
        guard learned else { return h.center }
        var s = Vec(0, 0), w = 0.0
        for i in 0..<21 where h.ok(i) { s = s + (h.p[i] + offsets[i]) * h.c[i]; w += h.c[i] }
        return s * (1 / w)
    }

    /// What is left of `v` outside -limit...limit.
    static func beyond(_ v: Double, _ limit: Double) -> Double { v > limit ? v - limit : v < -limit ? v + limit : 0 }

    public static func stringPosition(_ i: Int) -> Double { (Double(i) - 2.5) * spacing }

    private func strings(_ p: Vec, _ t: Double, _ dt: Double) -> [GuitarEvent] {
        var out: [GuitarEvent] = []
        let s = (p - body).dot(across), x = (p - body).dot(along)
        if let last = pick, t - pickT <= gap {
            let s0 = (last - body).dot(across)
            let took = max(t - pickT, 0.001), speed = abs(s - s0) / took
            for i in 0..<6 {
                let k = Self.stringPosition(i)
                let now: Bool? = s > k + edge ? true : s < k - edge ? false : nil
                guard let now else { continue }
                if let was = passed[i], was != now, speed > minSpeed, abs(x) < 0.3 {
                    let f = min(1, max(0, (k - s0) / (s - s0)))
                    out.append(.pluck(string: i, velocity: min(1, 0.35 + 0.65 * (speed / 2).squareRoot()), delay: f * min(took, 0.030)))
                }
                passed[i] = now
            }
        } else {
            for i in 0..<6 { passed[i] = s > Self.stringPosition(i) }
        }
        strumRest = strumRest + (p - strumRest) * (1 - exp(-dt / 0.8))
        let k = 1 - exp(-dt / 0.4), off = strumRest - body
        let move = across * (Self.beyond(off.dot(across), looseAcross) * k) + along * (Self.beyond(off.dot(along), looseAlong) * k)
        // The frets stay where they are in the picture: only the neck hand may change the chord.
        let before = (tipP - body).dot(along)
        body = body + move
        nut = max(0.36, min(1.2, nut + (tipP - body).dot(along) - before))
        return out
    }

    /// The thumb picks one string with less movement than there is between two strings, so it crosses none
    /// of them. A quick way down is a pluck of the string it ends on, unless the hand has just played or
    /// goes down with it: that is the start of a strum.
    private func snap(_ h: HandObs, _ t: Double) -> [GuitarEvent] {
        let d = h.p[4] - body, s = d.dot(across)
        guard h.c[4] >= snapSure, h.ok(5), h.ok(9), abs(d.dot(along)) < 0.3 else { return [] }
        let palm = ((h.p[5] + h.p[9]) * 0.5 - body).dot(across)
        thumb = thumb.filter { t - $0.t <= snapTime } + [(t, s, palm)]
        let from = thumb.min { $0.s < $1.s }!
        guard s - from.s > snapDist, palm - from.palm < 0.6 * (s - from.s), t - pluckedT > 0.09, abs(s) < 0.065 else { return [] }
        pluckedT = t; thumb = [(t, s, palm)]
        let string = (0..<6).min { abs(Self.stringPosition($0) - s) < abs(Self.stringPosition($1) - s) }!
        return [.pluck(string: string, velocity: min(1, 0.35 + (s - from.s) / max(0.016, t - from.t) / 1.5), delay: 0)]
    }

    /// Where the fingers press: the middle of the four fingertips along the neck, so that one lifted
    /// or badly seen finger does not move it.
    private func fingertips(_ h: HandObs) -> Vec {
        let tips = [8, 12, 16, 20].filter(h.ok).map { h.p[$0] }.sorted { $0.dot(along) < $1.dot(along) }
        guard tips.count >= 3 else { return h.center + (tipOffset ?? Vec(0, 0)) }
        let p = (tips[(tips.count - 1) / 2] + tips[tips.count / 2]) * 0.5
        tipOffset = tipOffset.map { $0 + (p - h.center - $0) * 0.15 } ?? p - h.center
        return p
    }

    /// How far fret wire `f` is from the nut, as a part of the way to the 12th. Real fret spacing.
    public static func part(ofFret f: Double) -> Double { 2 * (1 - pow(2, -f / 12)) }

    /// Fret number, with fractions, at this distance from the plucking point. Between 2 and 3 a finger presses the 3rd.
    func fretNumber(_ reach: Double) -> Double {
        let part = (nut - reach) / (nut - Self.twelfth)
        return -12 * log2(1 - min(1.8, max(0, part)) / 2)
    }

    /// A finger between two fret wires presses the one towards the body. Open only at the nut or beyond it.
    static func chord(atFret u: Double) -> Int { u < 0.15 ? 0 : min(Chord.neck.count - 1, Int(u.rounded(.up))) }

    private func fret(_ reach: Double) -> [GuitarEvent] {
        let n = Self.chord(atFret: fretNumber(reach))
        guard n != chord, (tipP - chordAt).length > slack * 1.5,
              Self.chord(atFret: fretNumber(reach + (n > chord ? slack : -slack))) != chord else { return [] }
        chord = n
        chordAt = tipP
        return [.chord(n)]
    }

    /// Index finger lifted off the neck: it gets longer in the picture while its neighbours do not.
    /// Compared with how this hand usually looks, so its turn to the camera, or opening the whole hand, is no lift.
    private func finger(_ h: HandObs, _ dt: Double, _ settling: Bool) -> [GuitarEvent] {
        guard [0, 5, 9, 12, 13, 16, 17].allSatisfy(h.ok), h.c[8] > 0.4 else { return [] }
        // A hand held up beside the neck plays nothing.
        guard abs((tipP - body).dot(across)) < 0.15 else { return [] }
        func far(_ a: Int, _ b: Int) -> Double { (h.p[a] - h.p[b]).length }
        let palm = max(0.01, far(0, 9), far(5, 17) * 1.3)
        let now = (far(5, 8) - (far(9, 12) + far(13, 16)) / 2) / palm
        guard let last = lift else { lift = now; liftRest = now; return [] }
        let v = last + (now - last) * (1 - exp(-dt / 0.015))
        lift = v
        liftRest += (v - liftRest) * (1 - exp(-dt / (settling ? 0.15 : fingerDown ? 0.5 : 1.5)))
        if settling { return [] }
        let down = v - liftRest < (fingerDown ? liftOn : liftOff)
        if down == fingerDown { return [] }
        fingerDown = down
        return [.finger(down: down)]
    }
}
