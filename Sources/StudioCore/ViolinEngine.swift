import Foundation

/// Hands in, violin out. It comes and goes with the same gesture as the guitar, so that part is the guitar's engine.
/// The upper hand holds the neck, the other one the bow. As on a real one the bow chooses the string by its slope and
/// sounds it by its way, and there are no frets: the note is exactly where the finger is. All in picture units.
public final class ViolinEngine {
    /// A real violin in millimetres, from the bridge along the strings: 328 mm swing, the fingerboard ends 58 mm before the bridge.
    public static let length = 328.0, board = 58.0, bowAt = 28.0, hair = 650.0, frog = 15.0
    /// Half the fingerboard at the nut and at its end.
    static let half = (nut: 12.0, end: 21.0)
    /// The top does not look at the camera but half up, as it does on a shoulder.
    public static let tilt = 0.61
    /// Slope of the bow, seen from the strings: 0 is along them towards the player, a right angle straight down. The
    /// strings are 20 degrees apart, the G string is played with the hand high, the E string with the hand low.
    static let first = 20.0, apart = 20.0

    public let summon = GuitarEngine()
    public private(set) var bridge = Vec(0, 0), angle = 0.0, side = 1.0
    /// Millimetres are this long in the picture.
    public private(set) var mm = 0.00128
    public var along: Vec { Vec(cos(angle), sin(angle)) }
    public var across: Vec { Vec(-sin(angle) * side, cos(angle) * side) }      // from the G to the E string
    public var contact: Vec { bridge + along * (Self.bowAt * mm) }
    public var playing: Bool { summon.phase == .playing }

    /// The bow: where the hand has it, if it is on the strings, metres a second (+ is down-bow), and how firmly on every string.
    public private(set) var hand: Vec?, touching = false, speed = 0.0, press = [0.0, 0.0, 0.0, 0.0]
    /// Slope as a string number: 0 = G, 1.5 = both middle strings.
    public private(set) var slope = 1.0
    /// Semitones above the open string for every string, and the fingertips that hold them, for drawing.
    public private(set) var stops = [0.0, 0.0, 0.0, 0.0], tips: [Vec] = []
    /// An aid, off on a real violin: the finger slides to the nearest semitone.
    public var tuned = false

    private struct Tip { var at: Vec?, down = false, slowT: Double?, seenT = 0.0, stop = 0.0 }
    private var fingers = [Tip](repeating: Tip(), count: 5)
    private var beganT = 0.0, lastT: Double?, handT = 0.0, reach: Double?, reach2 = 0.0, movedT = -10.0
    private var shoulder: Vec?, rest: Vec?, turnRest = 0.0, lead = Vec(0, 0)
    private static let joints = [4, 8, 12, 16, 20]
    let settle = 1.0, landSpeed = 0.25, landTime = 0.035, keep = 0.2

    public init() { summon.byFinger = true }
    public func reset() { summon.reset(); clear() }
    private func clear() {
        hand = nil; touching = false; speed = 0; press = [0, 0, 0, 0]; stops = [0, 0, 0, 0]; tips = []; reach = nil; movedT = -10
        fingers = Array(repeating: Tip(), count: 5); shoulder = nil; rest = nil; turnRest = 0
    }

    /// Only spark, appear and vanish come out as events; the playing is in the properties.
    public func process(_ all: [HandObs], motion: Vec? = nil, face: FaceObs? = nil, _ t: Double) -> [GuitarEvent] {
        let dt = min(0.1, max(0.001, t - (lastT ?? t - 0.017)))
        lastT = t
        let events = summon.process(all, motion: motion, face: face, t).filter { [.spark, .appear, .vanish].contains($0) }
        if events.contains(.appear) { clear(); beganT = t; side = summon.side; angle = summon.angle }
        if events.contains(.vanish) || !playing { if touching || hand != nil { clear() }; return events }
        let settling = t - beganT < settle
        hold(face, settling, t, dt)
        if let n = summon.seen.neck { finger(n, t, dt) } else { for i in 0..<5 where t - fingers[i].seenT > keep { fingers[i] = Tip() } }
        bow(settling, t, dt)
        note()
        return events
    }

    /// Between the collar bone and the hand at the neck. The first finger opens it a whole tone above the open string, where
    /// it belongs in first position. Then it hangs still like the guitar, and goes along only when the player really moves.
    private func hold(_ face: FaceObs?, _ settling: Bool, _ t: Double, _ dt: Double) {
        if let f = face, f.height > 0.04 {
            let at = f.at + Vec(side * 0.35 * f.height, 0.85 * f.height)
            shoulder = shoulder.map { $0 + (at - $0) * 0.3 } ?? at
        }
        let from = shoulder ?? summon.body * summon.scale
        if let n = summon.seen.neck {
            let ok = [8, 12, 16].filter { n.ok($0) }.map { n.p[$0] }
            let now = ok.isEmpty ? n.center : ok.reduce(Vec(0, 0), +) * (1 / Double(ok.count))
            lead = settling && turnRest == 0 && lead == Vec(0, 0) ? now : lead + (now - lead) * (1 - exp(-dt / (settling ? 0.08 : 0.5)))
            if settling {
                let v = lead - from
                guard v.length > 0.1 else { return }
                side = v.x >= 0 ? 1 : -1; angle = level(atan2(v.y, v.x))
                let index = n.ok(8) ? n.p[8] : lead, far = (index - from).dot(along), part = pow(2, -2.0 / 12)      // the bridge is a hand's width from the shoulder
                let want = (far - 0.16 * summon.scale) / part / Self.length
                mm += (min(0.00165, max(0.00105, want / summon.scale)) * summon.scale - mm) * (1 - exp(-dt / 0.10))
                bridge = from + along * (far - part * Self.length * mm)
                rest = from
                return
            }
            // A hand that comes near the bridge plays high notes; from there it says nothing about where the neck points.
            guard (lead - bridge).dot(along) > 0.45 * Self.length * mm else { return follow(from, dt) }
            var d = level(atan2(lead.y - bridge.y, lead.x - bridge.x)) - angle
            while d > .pi { d -= 2 * .pi }
            while d < -.pi { d += 2 * .pi }
            angle += GuitarEngine.beyond(d, 0.20) * (1 - exp(-dt / 0.4))
        }
        follow(from, dt)
    }
    /// Nobody holds a violin steeper than this, 35 degrees up or down.
    private func level(_ a: Double) -> Double {
        let e = min(0.6, max(-0.6, atan2(sin(a), cos(a) * side)))
        return atan2(sin(e), cos(e) * side)
    }
    private func follow(_ from: Vec, _ dt: Double) {
        if let r = rest {                                       // the player moved
            let d = from - r, far = GuitarEngine.beyond(d.length, 0.05 * summon.scale)
            if far > 0 { let step = d * (far / d.length * (1 - exp(-dt / 0.35))); bridge = bridge + step; rest = r + step }
        }
    }

    /// Millimetres from the bridge, and across from the middle of the fingerboard, of a point in the picture.
    func place(_ p: Vec) -> (x: Double, y: Double) { let d = (p - bridge) * (1 / mm); return (d.dot(along), d.dot(across) / cos(Self.tilt)) }
    public static func semitones(_ x: Double) -> Double { x >= length ? 0 : 12 * log2(length / max(20, x)) }
    /// Where on the string a note is, in millimetres from the bridge.
    public static func spot(_ semitones: Double) -> Double { length * pow(2, -semitones / 12) }

    /// A fingertip that has come to rest over the fingerboard is down; it stays down while it slides along or rocks.
    private func finger(_ h: HandObs, _ t: Double, _ dt: Double) {
        for i in 1..<5 {                                         // the thumb is behind the neck
            guard h.ok(Self.joints[i]) else { if t - fingers[i].seenT > keep { fingers[i] = Tip() }; continue }
            var f = fingers[i]
            let raw = h.p[Self.joints[i]], was = f.at ?? raw, now = was + (raw - was) * (1 - exp(-dt / 0.018))
            let v = f.at == nil ? 9 : abs((now - was).dot(across)) / dt / summon.scale, all = f.at == nil ? 9 : (now - was).length / dt / summon.scale
            f.at = now; f.seenT = t
            let (x, y) = place(now), extra = f.down ? 7.0 : 3.0
            let wide = Self.half.end + (Self.half.nut - Self.half.end) * (x - Self.board) / (Self.length - Self.board)
            guard x > Self.board - 5, x < Self.length + (f.down ? 4 : 0), abs(y) < wide + extra else { f.down = false; f.slowT = nil; fingers[i] = f; continue }
            if all < landSpeed { f.slowT = f.slowT ?? t } else if !f.down { f.slowT = nil }
            if f.down, v > 0.6 { f.down = false; f.slowT = nil }
            let stop = Self.semitones(x)
            if f.down { f.stop += (stop - f.stop) * (1 - exp(-dt / 0.022)) } else if let s = f.slowT, t - s >= landTime { f.down = true; f.stop = stop }
            fingers[i] = f
        }
    }

    private func bow(_ settling: Bool, _ t: Double, _ dt: Double) {
        guard let p = summon.pick.map({ $0 * summon.scale }) else {
            if t - handT > keep { hand = nil; reach = nil; speed = 0; touching = false; press = [0, 0, 0, 0] }
            return
        }
        let now = hand.map { $0 + (p - $0) * (1 - exp(-dt / 0.015)) } ?? p
        hand = now; handT = t
        let v = now - contact, r = v.length / mm                                       // millimetres of bow between hand and string
        let a = atan2(v.dot(across), -v.dot(along)) * 180 / .pi
        if r > 45 {                                                                    // so near the slope says nothing
            let s = (a - Self.first) / Self.apart
            slope += (min(3.4, max(-0.4, s)) - slope) * (1 - exp(-dt / 0.035))
        }
        // The way of the bow is what the hand gets farther from the string or nearer. Twice smoothed: speed is loudness.
        let was = reach ?? r
        let next = was + (r - was) * (1 - exp(-dt / 0.02))
        let raw = reach == nil ? 0 : (next - was) / dt / 1000
        reach = next
        reach2 += (raw - reach2) * (1 - exp(-dt / 0.025))
        // The hand at the end of its stroke is not a lifted bow: the sound goes on through the change.
        if abs(reach2) > (touching ? 0.035 : 0.06) { movedT = t }
        let over = r < Self.hair + Self.frog && a > -15 && a < 115 && !settling
        touching = over && t - movedT < 0.09
        speed = touching ? min(1.2, max(-1.2, reach2)) : 0
        for i in 0..<4 {                                                               // between two strings the hair is on both
            let d = abs(slope - Double(i)), end = i == 0 && slope < 0 || i == 3 && slope > 3
            press[i] = !touching ? 0 : end ? 1 : min(1, max(0, (0.62 - d) / 0.12))
        }
    }

    /// The finger nearest to the bridge makes the note. With two strings under the bow and two fingers down, each string has its own.
    private func note() {
        let down = fingers.filter(\.down).sorted { $0.stop > $1.stop }
        func value(_ f: Tip) -> Double { tuned ? max(1, f.stop.rounded()) : max(0, f.stop) }
        let sounding = (0..<4).filter { press[$0] > 0 }
        stops = Array(repeating: down.first.map(value) ?? 0, count: 4)
        tips = down.first.map { [$0.at!] } ?? []
        if sounding.count == 2, down.count > 1 {
            let two = down.prefix(2).sorted { place($0.at!).y < place($1.at!).y }     // the lower string is farther up
            stops[sounding[0]] = value(two[0]); stops[sounding[1]] = value(two[1])
            tips = two.map { $0.at! }
        }
    }

    public func midi(_ string: Int) -> Double { Double(Bowed.tuning[string]) + stops[string] }
    /// What sounds now, or what would.
    public var label: String {
        let on = (0..<4).filter { press[$0] > 0.3 }
        return (on.isEmpty ? [min(3, max(0, Int(slope.rounded())))] : on).map { i in
            let m = midi(i), n = m.rounded(), c = Int(((m - n) * 20).rounded()) * 5                  // cents, in fives
            return Theory.name(Int(n)) + (on.count > 1 || abs(c) < 10 ? "" : c > 0 ? " +\(c)" : " −\(-c)")
        }.joined(separator: " ")
    }
}
