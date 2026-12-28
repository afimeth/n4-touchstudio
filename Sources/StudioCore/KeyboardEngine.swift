import Foundation

/// The keys of a real keyboard, in millimetres: x from its left end, y from the front edge backwards.
public struct KeyLayout: Equatable {
    public static let white = 23.5, length = 150.0, blackLength = 95.0, blackWidth = 11.0, blackHeight = 12.0
    public let first: Int, count: Int                        // both ends are a C
    public init(first: Int, count: Int) { self.first = first; self.count = count }
    public var last: Int { first + count - 1 }
    public var width: Double { Double(whites) * Self.white }
    public var whites: Int { (count - 1) / 12 * 7 + 1 }
    public static func isBlack(_ midi: Int) -> Bool { [1, 3, 6, 8, 10].contains((midi % 12 + 12) % 12) }
    /// Middle of a key. The black ones are not in the middle between two white ones: from C to E and from F to B every key
    /// has the same room at the back.
    public func x(_ midi: Int) -> Double {
        let k = midi - first, o = Double(k / 12) * 7 * Self.white, n = k % 12
        if Self.isBlack(midi) { return o + (n < 5 ? (Double(n) + 0.5) * 3 * Self.white / 5 : 3 * Self.white + (Double(n - 5) + 0.5) * 4 * Self.white / 7) }
        return o + (Double([0, 0, 1, 1, 2, 3, 3, 4, 4, 5, 5, 6][n]) + 0.5) * Self.white
    }
    /// The black key here, a fingertip being wider than a point.
    func black(_ x: Double, _ y: Double) -> Int? {
        guard y > Self.length - Self.blackLength - 3, y < Self.length + 25 else { return nil }
        return (first...last).first { Self.isBlack($0) && abs(self.x($0) - x) < Self.blackWidth / 2 + 1.5 }
    }
    func whiteKey(_ x: Double, _ y: Double) -> Int? {
        guard x > -4, x < width + 4, y > -18, y < Self.length + 25 else { return nil }
        let i = min(whites - 1, max(0, Int(x / Self.white)))
        return first + i / 7 * 12 + [0, 2, 4, 5, 7, 9, 11][i % 7]
    }
}

public enum KeyEvent: Equatable {
    case spark, appear, vanish
    case down(Int, velocity: Double), up(Int)
}

/// Hands in, keys out. The same gesture brings it. It then lies still, like one on a desk, its front towards the camera,
/// low notes on the player's left. A finger that comes down strikes the key it was over; faster is louder.
public final class KeyboardEngine {
    /// How far the keys are tipped towards the camera, so that it sees them from above.
    public static let tilt = 0.87
    public static let sizes = [61, 49, 37, 25]
    public let summon = GuitarEngine()
    public private(set) var layout = KeyLayout(first: 36, count: 61)
    /// Its front left corner in the picture, millimetres in the picture, and the picture's width.
    public private(set) var corner = Vec(0, 0), mm = 0.00128
    public var aspect = 4.0 / 3
    public private(set) var on = false
    /// Octaves up or down.
    public private(set) var octave = 0
    /// The keyboard stays where it is, its notes change. Whoever calls it lets go of the keys first.
    public func shift(_ by: Int) {
        octave = min(1, max(-1, octave + by))
        for i in 0..<2 { for k in 0..<5 { tips[i][k].key = nil } }
        outside = []
        if on { layout = KeyLayout(first: lowest(layout.count), count: layout.count) }
    }
    private func lowest(_ count: Int) -> Int { (count > 37 ? 36 : 48) + 12 * octave }

    private struct Tip { var at: Vec?, raw = Vec(0, 0), v = 0.0, top = Vec(0, 0), knuckles = 0.0, low = 0.0, key: Int?, downT = -1.0, upT = -1.0, seenT = 0.0, over: Int? }
    private var tips = [[Tip]](repeating: [Tip](repeating: Tip(), count: 5), count: 2)
    private var palms: [Vec?] = [nil, nil], palmT = [0.0, 0.0]
    private var outside = Set<Int>(), lastT: Double?, beganT = 0.0, seenT = 0.0, closeT: Double?, rest: Double?, levelT: Double?, lies = false
    private static let joints = [4, 8, 12, 16, 20]
    /// A stroke: this far down, this fast (picture heights at the usual distance).
    let travel = 0.010, speed = 0.15, tooFast = 2.2, settle = 0.9, longest = 3.0, keep = 0.2, alone = 45.0

    public init() {}
    public func reset() { summon.reset(); clear() }
    private func clear() {
        on = false; tips = Array(repeating: Array(repeating: Tip(), count: 5), count: 2); palms = [nil, nil]; closeT = nil; rest = nil; levelT = nil; lastT = nil; lies = false
    }

    public var down: Set<Int> { Set(tips.flatMap { $0.compactMap(\.key) }).union(outside) }
    public var over: Set<Int> { Set(tips.flatMap { $0.compactMap { $0.key == nil ? $0.over : nil } }) }
    /// Fingertips that hold a key, for drawing.
    public var presses: [Vec] { tips.flatMap { $0.compactMap { $0.key == nil ? nil : $0.at } } }

    /// A key of a real keyboard that is plugged in. It shows up on the screen too, even if nobody made the gesture.
    public func plugged(_ midi: Int, _ isDown: Bool, _ t: Double) {
        if isDown { outside.insert(midi) } else { outside.remove(midi) }
        if isDown, !on { put(at: 0.80, t) }
        seenT = t
    }
    func put(at y: Double, _ t: Double) { clear(); on = true; beganT = t - settle; seenT = t; lies = true; size(); lay(y) }

    private func size() {
        mm = 0.00128 * summon.scale
        let count = Self.sizes.first { KeyLayout(first: 36, count: $0).width * mm * 1.12 < 0.98 * aspect } ?? 25
        layout = KeyLayout(first: lowest(count), count: count)
    }
    /// So that fingers resting at this height are over the white keys, just before the black ones.
    private func lay(_ y: Double) {
        let front = min(0.94, y + 42 * mm * sin(Self.tilt))
        corner = Vec(aspect / 2 - layout.width * mm / 2, front)
    }

    /// A point of the keyboard, `z` above the white keys, in the picture. The camera sees the back smaller.
    public func picture(_ x: Double, _ y: Double, _ z: Double = 0) -> Vec {
        let X = corner.x - aspect / 2 + x * mm, Y = 0.5 - corner.y + (y * sin(Self.tilt) + z * cos(Self.tilt)) * mm, Z = (z * sin(Self.tilt) - y * cos(Self.tilt)) * mm
        let k = Hand3D.focal / (Hand3D.focal - Z)
        return Vec(aspect / 2 + X * k, 0.5 - Y * k)
    }
    /// The same backwards: what of the keyboard is seen at this point, at height `z`.
    func place(_ p: Vec, _ z: Double = 0) -> (x: Double, y: Double) {
        let u = (p.x - aspect / 2) / Hand3D.focal, v = (0.5 - p.y) / Hand3D.focal, s = sin(Self.tilt), c = cos(Self.tilt)
        // Y = v (f - Z) with Y and Z as above, solved for y
        let y = (v * (Hand3D.focal - z * s * mm) - (0.5 - corner.y) - z * c * mm) / (mm * (s - v * c))
        let Z = (z * s - y * c) * mm
        return ((u * (Hand3D.focal - Z) - (corner.x - aspect / 2)) / mm, y)
    }
    public func key(at p: Vec) -> Int? {
        let b = place(p, KeyLayout.blackHeight)
        if let k = layout.black(b.x, b.y) { return k }
        let w = place(p)
        return layout.whiteKey(w.x, w.y)
    }

    public func process(_ all: [HandObs], motion: Vec? = nil, face: FaceObs? = nil, _ t: Double) -> [KeyEvent] {
        let dt = min(0.1, max(0.001, t - (lastT ?? t - 0.017)))
        lastT = t
        guard on else {
            var out: [KeyEvent] = []
            for e in summon.process(all, motion: motion, face: face, t) {
                if e == .spark { out.append(.spark) }
                if e == .appear { clear(); on = true; lastT = t; beganT = t; seenT = t; size(); lay(min(0.85, summon.body.y * summon.scale)); out.append(.appear) }
            }
            return out
        }
        let hands = all.filter { $0.goodCount >= 6 }
        if !hands.isEmpty || !outside.isEmpty { seenT = t }
        var out: [KeyEvent] = []
        if t - seenT > 12 || closing(hands, t) { return away() }
        let settling = !lies
        if settling {
            let y = hands.flatMap { h in [8, 12, 16].filter(h.ok).map { h.p[$0].y } }
            if !y.isEmpty {
                let now = y.reduce(0, +) / Double(y.count)
                rest = rest.map { $0 + (now - $0) * (1 - exp(-dt / 0.12)) } ?? now
                lay(rest!)
                // It stays where both hands are at one height and quiet. The gesture leaves one of them higher.
                let level = y.max()! - y.min()! < 0.09 * summon.scale && abs(now - rest!) < 0.008
                levelT = level ? levelT ?? t : nil
                if t - beganT > settle, let l = levelT, t - l > 0.3 { lies = true }
            }
            if t - beganT > longest { lies = true }
        }
        // Which hand is which: the one nearest to where it was.
        var seen: [HandObs?] = [nil, nil]
        for i in 0..<2 where t - palmT[i] > 0.5 { palms[i] = nil }
        if hands.count == 2 {
            let (a, b) = (hands[0].center, hands[1].center)
            func far(_ v: Vec, _ i: Int) -> Double { palms[i].map { ($0 - v).length } ?? ((i == 0) == (v.x == min(a.x, b.x)) ? 0 : 0.3) }
            seen = far(a, 0) + far(b, 1) <= far(a, 1) + far(b, 0) ? [hands[0], hands[1]] : [hands[1], hands[0]]
        } else if let h = hands.first {
            let d = palms.map { $0.map { ($0 - h.center).length } ?? 0.4 }
            seen[d[0] == d[1] ? (h.center.x < aspect / 2 ? 0 : 1) : d[0] < d[1] ? 0 : 1] = h
        }
        for i in 0..<2 {
            if let h = seen[i] { palms[i] = h.center; palmT[i] = t }
            out += play(i, seen[i], settling, t, dt)
        }
        return out
    }

    private func away() -> [KeyEvent] {
        let up = Set(tips.flatMap { $0.compactMap(\.key) }).sorted().map { KeyEvent.up($0) }
        clear(); summon.close()
        return up + [.vanish]
    }
    /// Both hands with their fingertips together, above the keys. Hands that play next to each other come that near too, but on the keys.
    private func closing(_ hands: [HandObs], _ t: Double) -> Bool {
        let p = hands.flatMap { h in [4, 8, 12].filter(h.ok).map { h.p[$0] } }
        let m = p.reduce(Vec(0, 0), +) * (1 / Double(max(1, p.count))), s = summon.scale
        let near = hands.count == 2 && p.count >= 5 && p.allSatisfy { ($0 - m).length < 0.06 * s } && m.y < picture(0, KeyLayout.length + 25).y
        closeT = near ? closeT ?? t : nil
        return t - beganT > settle && t - (closeT ?? t) > 0.3
    }

    private func play(_ i: Int, _ h: HandObs?, _ settling: Bool, _ t: Double, _ dt: Double) -> [KeyEvent] {
        var out: [KeyEvent] = []
        let s = mm / 0.00128
        func lift(_ k: Int) { if let m = tips[i][k].key { tips[i][k].key = nil; tips[i][k].upT = t; out.append(.up(m)) } }
        var deep = [Double](repeating: 0, count: 5), strokes: [Int] = []
        // A hand that goes to another place takes its knuckles along; a stroke comes from the finger and the wrist.
        let mid = [5, 9, 13, 17].filter { h?.ok($0) ?? false }.map { h!.p[$0].y }, knuckles = mid.isEmpty ? nil : mid.reduce(0, +) / Double(mid.count)
        for (k, j) in Self.joints.enumerated() {
            guard let h, h.ok(j) else {
                if t - tips[i][k].seenT > keep { lift(k); tips[i][k] = Tip() }
                continue
            }
            // No finger moves at two metres a second: the detector took another one for it, or the hand was lost for a while.
            let raw = h.p[j], step = raw - (tips[i][k].at == nil ? raw : tips[i][k].raw), jumped = step.length / dt / s > tooFast
            let was = jumped ? raw : tips[i][k].at ?? raw, now = was + (raw - was) * (1 - exp(-dt / 0.012))
            tips[i][k].raw = raw
            if jumped { lift(k); tips[i][k].top = now; tips[i][k].knuckles = knuckles ?? 0; tips[i][k].v = 0 }
            if tips[i][k].at == nil { tips[i][k].top = now; tips[i][k].knuckles = knuckles ?? 0 }
            tips[i][k].at = now; tips[i][k].seenT = t
            tips[i][k].v += ((now.y - was.y) / dt / s - tips[i][k].v) * (1 - exp(-dt / 0.014))
            let v = tips[i][k].v
            if tips[i][k].key != nil {
                tips[i][k].low = max(tips[i][k].low, now.y)
                let depth = tips[i][k].low - tips[i][k].top.y
                if t - tips[i][k].downT < 0.10 { deep[k] = depth }
                // Even the shortest note keeps the key down for a moment.
                if t - tips[i][k].downT > 0.06, tips[i][k].low - now.y > max(0.006 * s, 0.4 * depth) || t - tips[i][k].downT > 0.06 && abs(now.x - tips[i][k].top.x) > KeyLayout.white * 1.2 * mm { lift(k); tips[i][k].top = now; tips[i][k].knuckles = knuckles ?? 0 }
            } else {
                if v < 0.06 { tips[i][k].top = now; tips[i][k].knuckles = knuckles ?? 0 }
                let d = now - tips[i][k].top
                deep[k] = d.y
                if !settling, d.y > travel * s, v > speed, abs(d.x) < d.y, (knuckles ?? 0) - tips[i][k].knuckles < 0.8 * d.y, t - tips[i][k].upT > 0.04 { strokes.append(k) }
            }
            tips[i][k].over = settling ? nil : key(at: tips[i][k].top)
        }
        // A finger pulls its neighbours along a little; those do not strike.
        let most = deep.max() ?? 0
        for k in strokes where deep[k] >= 0.6 * most {
            guard let m = key(at: tips[i][k].top), !tips.joined().contains(where: { $0.key == m }) else { continue }
            tips[i][k].key = m; tips[i][k].low = tips[i][k].at!.y; tips[i][k].downT = t
            out.append(.down(m, velocity: min(1, max(0.15, 0.10 + 0.95 * tips[i][k].v))))
        }
        return out
    }

    /// The notes that are down, and the chord they make.
    public var label: String { Theory.label(down.sorted()) }
}
