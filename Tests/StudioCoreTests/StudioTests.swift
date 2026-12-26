import XCTest
@testable import StudioCore

final class StudioTests: XCTestCase {
    /// A hand whose index and thumb tip are at `tip`; the wrist lies towards `away`.
    func hand(_ tip: Vec, away: Vec, lift: Bool = false) -> HandObs {
        var p = [Vec](repeating: tip + away * 0.12, count: 21)
        p[0] = tip + away * 0.20; p[9] = tip + away * 0.07; p[4] = tip; p[8] = lift ? tip - away * 0.06 : tip; p[12] = tip + away * 0.01
        return HandObs(p: p, c: Array(repeating: 0.8, count: 21))
    }
    let up = Vec(0.7, -0.7), down = Vec(-0.7, 0.7)

    /// Touch, pull apart, hold. Returns the engine, the time and the events.
    func summon(_ e: GuitarEngine, mirror: Bool = false) -> (Double, [GuitarEvent]) {
        var t = 0.0, ev: [GuitarEvent] = []
        func m(_ v: Vec) -> Vec { mirror ? Vec(-v.x, v.y) : v }
        for i in 0..<45 {
            let k = Double(min(max(i - 10, 0), 12)) / 12
            let c = Vec(0.65, 0.5)
            ev += e.process([hand(c + m(up) * (0.32 * k + 0.01), away: m(up)), hand(c + m(down) * (0.32 * k + 0.01), away: m(down))], t)
            t += 1 / 30
        }
        return (t, ev)
    }

    func testSummonBothWays() {
        for mirror in [false, true] {
            let e = GuitarEngine()
            let (_, ev) = summon(e, mirror: mirror)
            XCTAssertEqual(ev.filter { $0 == .spark || $0 == .appear }, [.spark, .appear])
            XCTAssertEqual(e.phase, .playing)
            XCTAssertLessThan(e.along.y, 0)                      // the neck points up
            XCTAssertEqual(e.along.x > 0, !mirror)
            XCTAssertGreaterThan(e.across.y, 0)                  // low E stays on top
            XCTAssertFalse(ev.contains { if case .pluck = $0 { return true }; return false })
        }
    }

    func testHandsPassingDoNotSummon() {
        let e = GuitarEngine()
        var ev: [GuitarEvent] = []
        for i in 0..<30 {
            let x = Double(i) / 30
            ev += e.process([hand(Vec(x * 1.3, 0.5), away: up), hand(Vec(1.3 - x * 1.3, 0.5), away: down)], Double(i) / 30)
        }
        XCTAssertEqual(ev, [])
    }

    func strum(_ e: GuitarEngine, _ t0: Double, from a: Double, to b: Double, frames: Int, hide: ClosedRange<Int>? = nil) -> (Double, [GuitarEvent]) {
        var t = t0, ev: [GuitarEvent] = []
        let neck = e.body + e.along * 0.5
        for i in 0...frames {
            let s = a + (b - a) * Double(i) / Double(frames)
            let p = e.body + e.across * s
            var hands = [hand(neck, away: up)]
            if hide?.contains(i) != true { hands.append(hand(p, away: down)) }
            ev += e.process(hands, t)
            t += 1 / 30
        }
        return (t, ev)
    }
    func plucked(_ ev: [GuitarEvent]) -> [Int] { ev.compactMap { if case .pluck(let s, _, _) = $0 { return s }; return nil } }

    func testStrumDownUpAndBlur() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        var ev: [GuitarEvent]
        (t, _) = strum(e, t, from: 0, to: -0.12, frames: 4)
        (t, ev) = strum(e, t, from: -0.12, to: 0.12, frames: 4)
        XCTAssertEqual(plucked(ev), [0, 1, 2, 3, 4, 5])
        (t, ev) = strum(e, t, from: 0.12, to: -0.12, frames: 4)
        XCTAssertEqual(plucked(ev).sorted(), [0, 1, 2, 3, 4, 5])
        // the hand is a blur in the middle of the stroke
        (t, ev) = strum(e, t, from: -0.12, to: 0.12, frames: 5, hide: 2...3)
        XCTAssertEqual(plucked(ev), [0, 1, 2, 3, 4, 5])
    }

    func testRestingHandIsSilent() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        let neck = e.body + e.along * 0.5, rest = e.body
        var ev: [GuitarEvent] = []
        for i in 0..<90 {
            let j = Vec(0.003 * sin(Double(i) * 1.7), 0.003 * cos(Double(i) * 2.3))
            ev += e.process([hand(neck, away: up), hand(rest + j, away: down)], t); t += 1 / 30
        }
        XCTAssertEqual(plucked(ev), [])
    }

    /// A hand whose four fingertips, which is what the engine follows on the neck, are at `c`.
    func neckHand(_ c: Vec) -> HandObs { var h = hand(c, away: up); for i in [8, 12, 16, 20] { h.p[i] = c }; return h }
    /// The point in the middle of fret `f` on the drawn neck.
    func fretPoint(_ e: GuitarEngine, _ f: Double) -> Vec {
        e.body + e.along * (e.nut - (e.nut - GuitarEngine.twelfth) * GuitarEngine.part(ofFret: f - 0.5))
    }

    /// What is drawn is what sounds: pressing the 5th fret gives A, and so on, on any neck length.
    func testChordIsTheOneOfThePressedFret() {
        let expected = ["E5", "F5", "F♯5", "G5", "G♯5", "A5", "A♯5", "B5", "C5", "C♯5", "D5", "D♯5", "E5′"]
        for f in 1...12 {
            let e = GuitarEngine()
            var (t, _) = summon(e)
            let at = fretPoint(e, Double(f)), rest = e.body
            for _ in 0..<20 { _ = e.process([neckHand(at), hand(rest, away: down)], t); t += 1 / 30 }
            XCTAssertEqual(Chord.neck[e.chord].power, expected[f], "fret \(f)")
        }
    }

    func testLiftingOneFingerDoesNotMoveTheFret() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        let at = fretPoint(e, 5), rest = e.body
        for _ in 0..<20 { _ = e.process([neckHand(at), hand(rest, away: down)], t); t += 1 / 30 }
        var h = neckHand(at), ev: [GuitarEvent] = []
        h.p[8] = at - up * 0.12
        for _ in 0..<20 { ev += e.process([h, hand(rest, away: down)], t); t += 1 / 30 }
        XCTAssertEqual(chords(ev), [])
        XCTAssertEqual(e.chord, 5)
    }

    /// Only the index finger coming up is a lift; the whole hand opening is not.
    func testOnlyTheIndexFingerIsALift() {
        for all in [false, true] {
            let e = GuitarEngine()
            var (t, _) = summon(e)
            let at = fretPoint(e, 5), rest = e.body
            var ev: [GuitarEvent] = []
            for i in 0..<60 {
                var h = neckHand(at)
                h.p[9] = h.p[5]
                if (30..<36).contains(i) { for j in all ? [8, 12, 16, 20] : [8] { h.p[j] = at - up * 0.05 } }
                ev += e.process([h, hand(rest, away: down)], t); t += 1 / 30
            }
            let lifts = ev.filter { if case .finger = $0 { return true }; return false }
            XCTAssertEqual(lifts, all ? [] : [.finger(down: false), .finger(down: true)])
        }
    }

    func chords(_ ev: [GuitarEvent]) -> [Int] { ev.compactMap { if case .chord(let c) = $0 { return c }; return nil } }

    /// The strumming hand sinks and moves along the neck; the hand on the neck stays put.
    func testChordStaysWhenOnlyTheStrummingHandMoves() {
        for toward in [Vec(0, 0.14), Vec(0.10, 0.02), Vec(-0.10, 0.05)] {
            let e = GuitarEngine()
            var (t, _) = summon(e)
            let neck = fretPoint(e, 3), from = e.body
            var ev: [GuitarEvent] = []
            for _ in 0..<30 { _ = e.process([neckHand(neck), hand(from, away: down)], t); t += 1 / 30 }
            for i in 0..<120 {
                let k = min(1, Double(i) / 25), wobble = 0.05 * sin(Double(i) * 0.6)
                let tremble = Vec(0.003 * sin(Double(i) * 1.3), 0.003 * cos(Double(i) * 1.9))
                ev += e.process([neckHand(neck + tremble), hand(from + toward * k + e.across * wobble, away: down)], t); t += 1 / 30
            }
            XCTAssertEqual(e.chord, 3)
            XCTAssertEqual(chords(ev), [], "strumming hand moved by \(toward)")
        }
    }

    /// Playing does not move the guitar: strokes, slides and unsteady hands leave it exactly where it is.
    func testGuitarHangsStillWhilePlaying() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        let at = fretPoint(e, 5), rest = e.body, turn = e.angle, along = e.along, across = e.across
        for i in 0..<300 {
            let s = Double(i)
            let neck = at + along * (0.10 * sin(s * 0.05)) + across * (0.03 * sin(s * 0.21))
            _ = e.process([neckHand(neck), hand(rest + across * (0.07 * sin(s * 0.9)) + along * (0.03 * sin(s * 0.13)), away: down)], t); t += 1 / 30
        }
        XCTAssertLessThan((e.body - rest).length, 0.002)
        XCTAssertEqual(e.angle, turn, accuracy: 0.01)
    }

    func testGuitarComesAlongWhenThePlayerMoves() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        let at = fretPoint(e, 5), rest = e.body, move = Vec(0.15, 0.10)
        for i in 0..<150 {
            let k = min(1, Double(i) / 30)
            _ = e.process([neckHand(at + move * k), hand(rest + move * k, away: down)], t); t += 1 / 30
        }
        XCTAssertLessThan(abs((rest + move - e.body).dot(e.across)), 0.035)
        XCTAssertEqual(Set(plucked(strum(e, t, from: -0.09, to: 0.09, frames: 5).1)).count, 6)
    }

    func testSlidingTheNeckHandChangesTheChord() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        let start = e.body + e.along * e.nut, dir = e.along, rest = e.body, way = e.nut - GuitarEngine.twelfth
        for _ in 0..<20 { _ = e.process([neckHand(start), hand(rest, away: down)], t); t += 1 / 30 }
        var ev: [GuitarEvent] = []
        for i in 0..<60 { ev += e.process([neckHand(start - dir * (way * min(1, Double(i) / 45))), hand(rest, away: down)], t); t += 1 / 30 }
        XCTAssertGreaterThanOrEqual(chords(ev).count, 9)
        XCTAssertEqual(chords(ev), chords(ev).sorted())
        for i in 0..<60 { ev += e.process([neckHand(start - dir * (way * (1 - min(1, Double(i) / 45)))), hand(rest, away: down)], t); t += 1 / 30 }
        XCTAssertLessThanOrEqual(e.chord, 1)
    }

    func rms(_ x: [Float]) -> Double { sqrt(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count)) }

    func testChordChangeSoundsAndKeepsARingingChord() {
        for drive in [true, false] {
            let e = GuitarEngine(), y = Synth(sampleRate: 48000), p = Player(y)
            p.setDrive(drive)
            _ = render(y, 0.3)
            p.handle([.chord(1)], e)                       // nothing was ringing
            let alone = rms(render(y, 0.3))
            XCTAssertGreaterThan(alone, 0.02, "drive \(drive)")
            let loud = Synth(sampleRate: 48000), q = Player(loud)
            q.setDrive(drive)
            _ = render(loud, 0.3)
            for s in 0..<6 { loud.pluck(string: s, velocity: 0.9, delay: 0) }
            _ = render(loud, 0.2)
            let before = rms(render(loud, 0.1))
            q.handle([.chord(2)], e)
            let after = rms(render(loud, 0.1))
            XCTAssertGreaterThan(after, before * 0.7, "drive \(drive)")
            XCTAssertLessThan(alone, before, "softer than a strum, drive \(drive)")
        }
    }

    func testDismissNeedsHandsToPart() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        t += 1
        var ev: [GuitarEvent] = []
        for _ in 0..<20 { ev += e.process([hand(Vec(0.6, 0.5), away: up), hand(Vec(0.62, 0.52), away: down)], t); t += 1 / 30 }
        XCTAssertEqual(ev.last, .vanish)
        XCTAssertEqual(e.phase, .closed)
    }

    /// The thumb picks inside the gap between two strings; a hand that only rests and trembles is silent.
    func testThumbAlonePicksOneString() {
        for picks in [true, false] {
            let e = GuitarEngine()
            var (t, _) = summon(e)
            let rest = e.body, neck = fretPoint(e, 3), across = e.across
            var ev: [GuitarEvent] = []
            for i in 0..<60 {
                var h = hand(rest, away: down)
                let snap = picks && (30..<34).contains(i) ? [0.004, 0.012, 0.018, 0.018][i - 30] : (picks && i > 33 ? 0.018 : 0)
                h.p[4] = rest + across * (-0.009 + snap + 0.002 * sin(Double(i) * 2.1))
                h.p[8] = rest + across * (0.009 - snap)      // the index comes to meet it: the middle stays
                ev += e.process([neckHand(neck), h], t); t += 1 / 30
            }
            XCTAssertEqual(plucked(ev), picks ? [3] : [])
        }
    }

    /// The same playing, seen nearer or farther, gives the same notes.
    func testDistanceDoesNotChangeTheMusic() {
        func perform(_ zoom: Double) -> [GuitarEvent] {
            let e = GuitarEngine(), model = GuitarEngine()
            let face = FaceObs(at: Vec(0.65, 0.3) * zoom, height: GuitarEngine.faceHeight * pow(zoom, 1 / GuitarEngine.nearer))
            func z(_ h: HandObs) -> HandObs { HandObs(p: h.p.map { $0 * zoom }, c: h.c) }
            var ev: [GuitarEvent] = [], t = 0.0
            func both(_ h: [HandObs]) { _ = model.process(h, t); ev += e.process(h.map(z), face: face, t); t += 1 / 30 }
            for i in 0..<45 {
                let k = Double(min(max(i - 10, 0), 12)) / 12, c = Vec(0.65, 0.5)
                both([hand(c + up * (0.32 * k + 0.01), away: up), hand(c + down * (0.32 * k + 0.01), away: down)])
            }
            XCTAssertEqual(e.scale, zoom, accuracy: 0.001)
            for i in 0..<60 {
                let s = 0.08 * sin(Double(i) * 0.7)
                both([neckHand(fretPoint(model, i < 30 ? 3 : 7)), hand(model.body + model.across * s, away: down)])
            }
            return ev.map { if case .pluck(let s, _, _) = $0 { return .pluck(string: s, velocity: 0, delay: 0) }; return $0 }
        }
        let usual = perform(1)
        XCTAssertGreaterThan(plucked(usual).count, 40)
        for zoom in [0.7, 1.4] { XCTAssertEqual(perform(zoom), usual, "zoom \(zoom)") }
    }

    /// The camera or the player moves: the guitar comes along. The head alone, or a hand alone: it stays.
    func testGuitarFollowsThePlayer() {
        for (head, hands, follows) in [(true, true, true), (true, false, false)] {
            let e = GuitarEngine()
            var (t, _) = summon(e)
            let body = e.body, neck = fretPoint(e, 3), way = Vec(0.12, 0.02)
            var ev: [GuitarEvent] = []
            for i in 0..<150 {
                let k = min(1, max(0, Double(i - 30) / 20))
                let f = FaceObs(at: Vec(0.65, 0.2) + way * (head ? k : 0), height: GuitarEngine.faceHeight)
                let d = way * (hands ? k : 0)
                ev += e.process([neckHand(neck + d), hand(body + d, away: down)], face: i % 6 == 0 ? f : nil, t); t += 1 / 30
            }
            XCTAssertEqual((e.body - body).length, follows ? way.length : 0, accuracy: 0.03, "head \(head) hands \(hands)")
            if !follows { XCTAssertEqual(plucked(ev), []) }
        }
    }

    /// Leaning in while playing: the guitar grows with the player and stays in place.
    func testGuitarGrowsWithTheFace() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        let body = e.body, neck = fretPoint(e, 3)
        for i in 0..<150 {
            let h = GuitarEngine.faceHeight * (1 + 0.25 * min(1, Double(i) / 40)) * (1 + 0.02 * sin(Double(i)))
            _ = e.process([neckHand(neck), hand(body, away: down)], face: i % 6 == 0 ? FaceObs(at: Vec(0.65, 0.2), height: h) : nil, t); t += 1 / 30
        }
        XCTAssertEqual(e.scale, pow(1.25, GuitarEngine.nearer), accuracy: 0.09)
        XCTAssertLessThan((e.body * e.scale - body).length, 0.02)
    }

    /// The first look at the face is wrong, and later a hand hides it for almost a second.
    func testWrongFaceDoesNotChangeTheGuitar() {
        let e = GuitarEngine()
        let good = FaceObs(at: Vec(0.65, 0.2), height: GuitarEngine.faceHeight), bad = FaceObs(at: Vec(0.75, 0.3), height: 0.14)
        _ = e.process([], face: bad, -1); _ = e.process([], face: good, -0.7); _ = e.process([], face: good, -0.4)
        var (t, _) = summon(e)
        let body = e.body, nut = e.nut
        for i in 0..<120 {
            let hidden = (40..<64).contains(i)
            _ = e.process([neckHand(fretPoint(e, 3)), hand(body, away: down)], face: i % 6 == 0 ? (hidden ? bad : good) : nil, t); t += 1 / 30
            XCTAssertEqual(e.scale, 1, accuracy: 0.001)
        }
        XCTAssertLessThan((e.body - body).length, 0.005)
        XCTAssertEqual(e.nut, nut, accuracy: 0.01)
    }

    /// A gentle stroke is quieter than a hard one, and still sounds.
    func testVelocityFollowsTheStroke() {
        func loud(_ frames: Int) -> Double {
            let e = GuitarEngine()
            var (t, _) = summon(e)
            (t, _) = strum(e, t, from: 0, to: -0.10, frames: 8)
            let (_, ev) = strum(e, t, from: -0.10, to: 0.10, frames: frames)
            let v = ev.compactMap { if case .pluck(_, let v, _) = $0 { return v }; return nil }
            XCTAssertEqual(v.count, 6)
            return v.reduce(0, +) / 6
        }
        let (soft, hard) = (loud(40), loud(3))
        XCTAssertLessThan(soft, 0.65); XCTAssertGreaterThan(hard, 0.9)
    }

    func testPlayingHighOnTheNeckDoesNotDismiss() {
        let e = GuitarEngine()
        var (t, _) = summon(e)
        t += 1
        var ev: [GuitarEvent] = []
        for _ in 0..<60 { ev += e.process([hand(e.body + e.along * 0.07, away: up), hand(e.body, away: down)], t); t += 1 / 30 }
        XCTAssertFalse(ev.contains(.vanish))
        XCTAssertEqual(e.phase, .playing)
    }

    func render(_ y: Synth, _ seconds: Double) -> [Float] {
        let n = Int(48000 * seconds)
        var l = [Float](repeating: 0, count: n), r = l
        var i = 0
        while i < n {
            let k = min(256, n - i)
            l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in y.render(k, a.baseAddress! + i, b.baseAddress! + i) } }
            i += k
        }
        return l
    }

    func testPitchOfEveryString() {
        for drive in [false, true] {
            for s in 0..<6 {
                for fret in [0, 7, 14] {
                    let y = Synth(sampleRate: 48000)
                    y.setDrive(drive)
                    y.fret(string: s, fret)
                    _ = render(y, 0.3)
                    y.pluck(string: s, velocity: 0.8, delay: 0)
                    _ = render(y, 0.2)
                    let x = render(y, 0.25)
                    let want = 440 * pow(2, (Double(Synth.tuning[s] + fret) - 69) / 12)
                    // autocorrelation over several periods, near the wanted pitch
                    let periods = 6.0, c = 48000 / want * periods
                    var best = (-1e9, 0.0)
                    for lag in Int(c * 0.97)...Int(c * 1.03) {
                        var a = 0.0
                        for i in 0..<(x.count - lag - 1) { a += Double(x[i] * x[i + lag]) }
                        a /= Double(x.count - lag)
                        if a > best.0 { best = (a, Double(lag)) }
                    }
                    let cents = 1200 * log2(c / best.1)
                    XCTAssertLessThan(abs(cents), 12, "string \(s) fret \(fret) drive \(drive)")
                }
            }
        }
    }

    func testSoundIsBoundedAndFades() {
        let y = Synth(sampleRate: 48000)
        for k in 0..<40 { for s in 0..<6 { y.pluck(string: s, velocity: 1, delay: 0.004 * Double(s)) }; let x = render(y, 0.05); XCTAssert(x.allSatisfy { $0.isFinite && abs($0) <= 1 }, "\(k)") }
        y.mute()
        _ = render(y, 4)
        XCTAssertLessThan(render(y, 0.2).map(abs).max()!, 0.01)
    }

    func testRenderSpeed() {
        let y = Synth(sampleRate: 48000)
        for s in 0..<6 { y.pluck(string: s, velocity: 1, delay: 0) }
        let t = Date()
        _ = render(y, 2)
        print("render 2 s of sound in", Date().timeIntervalSince(t), "s")
    }
}
