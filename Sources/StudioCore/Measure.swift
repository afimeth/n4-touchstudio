import Foundation

/// A measuring session: the app says what to play, so the right answer is known before the hand moves.
/// The guitar hangs still during it. Times are seconds from the start of the recording.
public struct Ask: Codable, Equatable {
    public enum Kind: String, Codable { case press, pluck }
    public var kind: Kind, string: Int, fret: Int, finger: Int      // string 0 = low E, finger 0 = index
    public var ready: Double, go: Double, end: Double
}

/// Where the guitar hung, in player units, and what was asked.
public struct Sheet: Codable {
    public struct Guitar: Codable {
        public var body: [Double], angle: Double, nut: Double, side: Double, scale: Double
        public var bridge: Double?         // missing in recordings made before 0.8
    }
    public var guitar: Guitar, asks: [Ask]
    public init(guitar: Guitar, asks: [Ask]) { self.guitar = guitar; self.asks = asks }

    var body: Vec { Vec(guitar.body[0], guitar.body[1]) }
    var along: Vec { Vec(cos(guitar.angle), sin(guitar.angle)) }
    var across: Vec { Vec(-sin(guitar.angle) * guitar.side, cos(guitar.angle) * guitar.side) }

    /// How far apart the strings are at this distance from the plucking point: the drawing gets narrower to the nut.
    func gap(_ x: Double) -> Double {
        GuitarEngine.gap(x, nut: guitar.nut, bridge: bridge)
    }
    var bridge: Double { guitar.bridge ?? GuitarEngine.oldBridge }
    var twelfth: Double { GuitarEngine.twelfth(nut: guitar.nut, bridge: bridge) }
    public static let bridge = GuitarEngine.bridge, nutWidth = GuitarEngine.nutWidth

    /// Middle of the fret on the string, or the plucking point of the string. Player units.
    func spot(_ t: Ask) -> Vec {
        var x = 0.0
        if t.kind == .press {
            let part = (GuitarEngine.part(ofFret: Double(t.fret - 1)) + GuitarEngine.part(ofFret: Double(t.fret))) / 2
            x = guitar.nut - (guitar.nut - twelfth) * part
        }
        return body + along * x + across * ((Double(t.string) - 2.5) * gap(x))
    }
    /// The same in the picture.
    public func target(_ t: Ask) -> Vec { spot(t) * guitar.scale }

    /// The hand that is farther up the neck, if one is there.
    public func neckHand(_ hands: [HandObs]) -> HandObs? {
        let there = hands.filter { $0.goodCount >= 4 }.map { h in (h, (h.center * (1 / guitar.scale) - body).dot(along)) }
        guard let (h, x) = there.max(by: { $0.1 < $1.1 }), x > 0.1 else { return nil }
        return h
    }

    /// Every finger on every string once, spread over the neck, then every string plucked twice.
    public static func asks(from start: Double) -> [Ask] {
        var t = start, out: [Ask] = []
        var pairs = (0..<24).map { (finger: $0 % 4, string: $0 / 4) }
        var seed: UInt64 = 7                                       // the same order every time, so sessions compare
        for i in stride(from: 23, to: 0, by: -1) {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            pairs.swapAt(i, Int((seed >> 33) % UInt64(i + 1)))
        }
        for p in pairs {
            out.append(Ask(kind: .press, string: p.string, fret: [1, 3, 5, 7, 9][(p.finger * 2 + p.string) % 5], finger: p.finger, ready: t, go: t + 2.3, end: t + 3.2))
            t += 3.2
        }
        for s in [0, 3, 1, 5, 2, 4, 5, 0, 4, 2, 3, 1] {
            out.append(Ask(kind: .pluck, string: s, fret: 0, finger: 0, ready: t, go: t + 1.1, end: t + 1.8))
            t += 1.8
        }
        return out
    }
}

/// Compares what was seen with what was asked. Gets every frame of the session, live or from the recording.
public final class Judge {
    public struct Press: Codable {
        public var task: Ask, frames: Int
        public var hand: Int?                  // fret the engine takes from the whole hand
        public var note: Int?                  // fret the asked string is held at, finger by finger; 0 = open
        public var others: Int?                // other strings that were held too
        public var fret: Double?, string: Double?   // where the asked fingertip is: frets and strings away from the target
        public var nearest: Int?               // the finger that is nearest to the target, 4 = thumb
        public var nearFret: Double?, nearString: Double?   // where that one is: the player may have used another finger
    }
    public struct Result: Codable {
        public var presses: [Press], plucks: [[Int]]   // strings that sounded for every pluck asked
        public var asked: [Int]
    }

    private let sheet: Sheet
    private var seen: [[(chord: Int, held: [Int?], tips: [Vec?])]], struck: [[Int]]
    private static let tipJoints = [8, 12, 16, 20, 4]

    public init(_ s: Sheet) {
        sheet = s
        seen = Array(repeating: [], count: s.asks.count); struck = Array(repeating: [], count: s.asks.count)
    }

    /// `hands` in picture units, as they come from the tracker.
    public func add(_ t: Double, _ hands: [HandObs], chord: Int, held: [Int?] = Array(repeating: nil, count: 6), events: [GuitarEvent]) {
        for (i, k) in sheet.asks.enumerated() where t >= k.ready && t < k.end + 0.1 {
            if k.kind == .pluck {
                guard t >= k.go - 0.15 else { continue }        // some come a little early
                for e in events { if case .pluck(let s, _, _) = e { struck[i].append(s) } }
            } else if t >= k.go + 0.35, t < k.end {             // time to react to the signal
                guard let h = sheet.neckHand(hands) else { continue }
                seen[i].append((chord, held, Self.tipJoints.map { h.ok($0) ? h.p[$0] * (1 / sheet.guitar.scale) : nil }))
            }
        }
    }

    public var result: Result {
        func middle(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        var out = Result(presses: [], plucks: [], asked: [])
        for (i, k) in sheet.asks.enumerated() {
            if k.kind == .pluck { out.plucks.append(struck[i]); out.asked.append(k.string); continue }
            var p = Press(task: k, frames: seen[i].count)
            let spot = sheet.spot(k)
            if seen[i].count >= 5 {
                p.hand = Dictionary(grouping: seen[i].map(\.chord)) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
                p.note = Dictionary(grouping: seen[i].map { $0.held[k.string] ?? 0 }) { $0 }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
                p.others = Int((Double(seen[i].reduce(0) { $0 + $1.held.enumerated().filter { $0.offset != k.string && $0.element != nil }.count }) / Double(seen[i].count)).rounded())
                let tips: [Vec?] = (0..<5).map { f in
                    let v = seen[i].compactMap { $0.tips[f] }
                    return v.count >= 5 ? Vec(middle(v.map(\.x)), middle(v.map(\.y))) : nil
                }
                p.nearest = (0..<5).filter { tips[$0] != nil }.min { (tips[$0]! - spot).length < (tips[$1]! - spot).length }
                func off(_ tip: Vec) -> (Double, Double) {
                    let d = tip - sheet.body, x = d.dot(sheet.along)
                    let part = (sheet.guitar.nut - x) / (sheet.guitar.nut - sheet.twelfth)
                    return (-12 * log2(1 - min(1.8, max(-0.5, part)) / 2) - (Double(k.fret) - 0.5), d.dot(sheet.across) / sheet.gap(x) + 2.5 - Double(k.string))
                }
                if let tip = tips[k.finger] { (p.fret, p.string) = off(tip) }
                if let n = p.nearest { (p.nearFret, p.nearString) = off(tips[n]!) }
            }
            out.presses.append(p)
        }
        return out
    }
}

extension Judge.Result {
    public struct Score: Equatable {
        public var presses = 0, seen = 0, hand = 0, note = 0, others = 0.0, fret = 0, string = 0, finger = 0
        public var fretOff = 0.0, stringOff = 0.0      // the usual miss, taken away for the next two
        public var fretFixed = 0, stringFixed = 0
        public var nearFret = 0, nearString = 0         // the same for the finger that was really there
        public var plucks = 0, right = 0, extra = 0
    }
    public var score: Score {
        func middle(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }
        var s = Score()
        s.presses = presses.count; s.plucks = plucks.count
        s.fretOff = middle(presses.compactMap(\.fret)); s.stringOff = middle(presses.compactMap(\.string))
        for p in presses {
            if p.hand == p.task.fret { s.hand += 1 }
            if p.note == p.task.fret { s.note += 1 }
            s.others += Double(p.others ?? 0) / Double(max(1, presses.count))
            if p.nearest == p.task.finger { s.finger += 1 }
            if let f = p.nearFret, abs(f) <= 0.5 { s.nearFret += 1 }
            if let t = p.nearString, abs(t) <= 0.5 { s.nearString += 1 }
            guard let f = p.fret, let t = p.string else { continue }
            s.seen += 1
            if abs(f) <= 0.5 { s.fret += 1 }
            if abs(t) <= 0.5 { s.string += 1 }
            if abs(f - s.fretOff) <= 0.5 { s.fretFixed += 1 }
            if abs(t - s.stringOff) <= 0.5 { s.stringFixed += 1 }
        }
        for (a, p) in zip(asked, plucks) {
            if p.contains(a) { s.right += 1 }
            s.extra += p.filter { $0 != a }.count
        }
        return s
    }
}

extension GuitarEngine {
    /// The guitar of a recorded session, playing and still.
    public func hold(_ g: Sheet.Guitar) { put(Vec(g.body[0], g.body[1]), g.angle, g.nut, g.side, g.scale); bridge = g.bridge ?? Self.oldBridge }
    public var guitar: Sheet.Guitar { Sheet.Guitar(body: [body.x, body.y], angle: angle, nut: nut, side: side, scale: scale, bridge: bridge) }
}
