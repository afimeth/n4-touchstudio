import XCTest
@testable import StudioCore

final class ViolinTests: XCTestCase {
    /// A player made of points: face, neck hand up and out, bow hand below. `flip`: the neck points to the left of the picture.
    struct Player {
        let e = ViolinEngine(), flip: Bool
        var t = 0.0, events: [GuitarEvent] = []
        private var seed: UInt64 = 9
        init(flip: Bool = false) { self.flip = flip }
        func m(_ v: Vec) -> Vec { flip ? Vec(1.333 - v.x, v.y) : v }
        mutating func noise(_ k: Double) -> Vec {
            func one() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 2 * k }
            return Vec(one(), one())
        }
        static func hand(_ palm: Vec, _ tips: [Int: Vec]) -> HandObs {
            var p = [Vec](repeating: palm, count: 21)
            for (i, v) in tips { p[i] = v }
            return HandObs(p: p, c: Array(repeating: 0.9, count: 21))
        }
        mutating func frame(_ a: HandObs, _ b: HandObs) {
            t += 1 / 60
            events += e.process([a, b], face: FaceObs(at: m(Vec(0.55, 0.32)), height: 0.193), t)
        }
        /// The gesture, then the hands go to where a violin is held.
        mutating func open() {
            func both(_ a: Vec, _ b: Vec) { frame(Self.hand(m(a + Vec(0.06, 0)), [4: m(a), 8: m(a), 12: m(a), 16: m(a)]), Self.hand(m(b + Vec(-0.06, 0.05)), [4: m(b), 8: m(b), 12: m(b)])) }
            for _ in 0..<15 { both(Vec(0.70, 0.55), Vec(0.69, 0.56)) }
            for i in 0..<25 { let k = Double(i) / 24; both(Vec(0.70 + 0.45 * k, 0.55 - 0.07 * k), Vec(0.69 - 0.20 * k, 0.56 + 0.15 * k)) }
            for _ in 0..<90 { both(Vec(1.15, 0.48), Vec(0.49, 0.71)) }
        }
        /// `stop`: semitones under the first finger, nil = all lifted; the bow at this slope and this far out, in metres.
        mutating func play(stop: Double?, string: Double, out r: Double, shake: Double = 0) {
            func at(_ x: Double, _ y: Double) -> Vec { e.bridge + e.along * (x * e.mm) + e.across * (y * e.mm) }
            let up = -70.0, a = (20 + 20 * string) * .pi / 180
            var tips = [4: at(300, 60), 8: at(ViolinEngine.spot(stop ?? 2), stop == nil ? up : 0) + noise(shake)]
            for (n, i) in [12, 16, 20].enumerated() { tips[i] = at(260 - 25 * Double(n), up) }
            let bow = e.contact + (e.along * -cos(a) + e.across * sin(a)) * (r * 1000 * e.mm) + noise(shake)
            frame(Self.hand(at(300, 50), tips), Self.hand(bow + Vec(0, 0.05), [4: bow, 8: bow, 12: bow]))
        }
        /// Long bows down and up at this speed; every tenth of a second what is heard.
        mutating func strokes(_ seconds: Double, stop: Double?, string: Double, speed: Double = 0.4, shake: Double = 0, _ see: (ViolinEngine) -> Void) {
            let n = Int(seconds * 60), way = 0.45
            for i in 0..<n {
                let s = (Double(i) / 60 * speed / way).truncatingRemainder(dividingBy: 2)
                play(stop: stop, string: string, out: 0.1 + way * (s < 1 ? s : 2 - s), shake: shake)
                if i > 20, i % 6 == 0 { see(e) }
            }
        }
    }

    func testAppearsAndIsHeldLikeAViolin() {
        for flip in [false, true] {
            var p = Player(flip: flip)
            p.open()
            XCTAssertEqual(p.events, [.spark, .appear])
            XCTAssertTrue(p.e.playing); XCTAssertEqual(p.e.side, flip ? -1 : 1)
            // The first finger lies on the string a whole tone above the open one.
            XCTAssertEqual(ViolinEngine.semitones(p.e.place(p.m(Vec(1.15, 0.48))).x), 2, accuracy: 0.15)
            XCTAssertEqual(ViolinEngine.length * p.e.mm, 0.42, accuracy: 0.08)
        }
    }

    func testTheBowChoosesTheString() {
        for flip in [false, true] { for s in 0..<4 {
            var p = Player(flip: flip)
            p.open()
            var wrong = 0, silent = 0, n = 0
            p.strokes(2.5, stop: nil, string: Double(s), shake: 0.002) { e in
                n += 1
                if !e.touching { silent += 1 }
                for i in 0..<4 where i != s && e.press[i] > 0.1 { wrong += 1 }
            }
            XCTAssertEqual(wrong, 0, "string \(s)"); XCTAssertLessThan(Double(silent) / Double(n), 0.08, "string \(s)")
            XCTAssertEqual(p.e.midi(s), Double(Bowed.tuning[s]), accuracy: 0.001)      // no finger: open string
        } }
    }
    func testBetweenTwoStringsBothSound() {
        var p = Player()
        p.open()
        var both = 0, n = 0
        p.strokes(1.5, stop: nil, string: 1.5) { e in n += 1; if e.press[1] > 0.9, e.press[2] > 0.9, e.press[0] == 0, e.press[3] == 0 { both += 1 } }
        XCTAssertGreaterThan(Double(both) / Double(n), 0.9)
    }

    /// No frets: any place is a note of its own.
    func testTheNoteIsWhereTheFingerIs() {
        for stop in [1.0, 2, 3.5, 5, 7, 12] {
            var p = Player(), off: [Double] = []
            p.open()
            p.strokes(1.2, stop: stop, string: 2, shake: 0.0012) { e in off.append(abs(e.midi(2) - 69 - stop)) }
            XCTAssertLessThan(off.sorted()[off.count / 2], 0.12, "\(stop)")
        }
        var p = Player()
        p.e.tuned = true; p.open()
        p.strokes(1, stop: 4.3, string: 2) { _ in }
        XCTAssertEqual(p.e.midi(2), 73, accuracy: 1e-9)
    }
    func testVibratoGoesThrough() {
        var p = Player(), v: [Double] = []
        p.open()
        for i in 0..<120 { p.play(stop: 5 + 0.3 * sin(2 * .pi * 5.5 * Double(i) / 60), string: 2, out: 0.1 + Double(i) / 60 * 0.2); if i > 40 { v.append(p.e.midi(2)) } }
        XCTAssertGreaterThan(v.max()! - v.min()!, 0.3); XCTAssertLessThan(v.max()! - v.min()!, 0.65)
    }
    func testStillBowIsSilentAndFasterIsFaster() {
        var p = Player()
        p.open()
        for _ in 0..<60 { p.play(stop: 2, string: 1, out: 0.3, shake: 0.0015) }
        var loud = 0
        for _ in 0..<60 { p.play(stop: 2, string: 1, out: 0.3, shake: 0.0015); if p.e.touching { loud += 1 } }
        XCTAssertLessThan(loud, 6)
        for v in [0.2, 0.6] {
            var s: [Double] = []
            p.strokes(1.4, stop: 2, string: 1, speed: v) { s.append(abs($0.speed)) }
            XCTAssertEqual(s.sorted()[s.count / 2], v, accuracy: 0.15 * v)
        }
    }
    /// High notes bring the neck hand to the bridge; the violin stays where it is, and it never hangs down.
    func testTheViolinStaysUp() {
        for flip in [false, true] {
            var p = Player(flip: flip)
            p.open()
            let was = p.e.angle, b = p.e.bridge
            for i in 0..<180 {
                let far = 300 - 270 * min(1, Double(i) / 60), at = p.e.bridge + p.e.along * (far * p.e.mm) + p.e.across * (90 * p.e.mm)
                p.frame(Player.hand(at, [:]), Player.hand(p.m(Vec(0.49, 0.71)), [:]))
            }
            XCTAssertLessThan(abs(atan2(sin(p.e.angle - was), cos(p.e.angle - was))), 0.25); XCTAssertLessThan((p.e.bridge - b).length, 0.02)
            XCTAssertLessThan(abs(sin(p.e.angle)), sin(0.61))
        }
    }
    func testNotesOfTheStrings() {
        XCTAssertEqual(Bowed.tuning.map(Theory.name), ["G3", "D4", "A4", "E5"])
        XCTAssertEqual(ViolinEngine.spot(12), 164, accuracy: 1e-9)
        XCTAssertEqual(ViolinEngine.semitones(ViolinEngine.spot(7)), 7, accuracy: 1e-9)
    }
}
