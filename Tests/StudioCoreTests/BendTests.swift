import XCTest
@testable import StudioCore

final class BendTests: XCTestCase {
    let sheet = Sheet(guitar: .init(body: [0.45, 0.7], angle: -0.4, nut: 0.75, side: 1, scale: 1.2, bridge: GuitarEngine.bridge), asks: [])
    private var seed: UInt64 = 3
    private func noise() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 2 }

    /// Index fingertip of the neck hand on a string (with fractions), and the other hand far below or with its edge at the bridge.
    func hands(_ string: Double, _ fret: Int, palm: Double? = nil, shake: Double = 0, hand: Double = 0, pick: Bool = false) -> [HandObs] {
        let g = sheet.guitar, e = engine()
        let x = g.nut - (g.nut - e.twelfth) * (GuitarEngine.part(ofFret: Double(fret - 1)) + GuitarEngine.part(ofFret: Double(fret))) / 2
        let tip = e.body + e.along * x + e.across * ((string - 2.5) * sheet.gap(x) + noise() * shake)
        var a = [Vec](repeating: (e.body + e.along * x + e.across * 0.3) * g.scale, count: 21)
        a[8] = tip * g.scale
        for i in [5, 9, 17] { a[i] = (e.body + e.along * x + e.across * (0.06 + 0.02 * hand)) * g.scale }
        var b = [Vec](repeating: (e.body + e.across * 0.15) * g.scale, count: 21)
        if let p = palm {      // wrist and root of the little finger beside the strings, `p` strings above the low E
            b[0] = (e.body + e.along * (GuitarEngine.bridge - 0.03) + e.across * ((p - 2.5) * 0.02 - 0.05)) * g.scale
            b[17] = (e.body + e.along * (GuitarEngine.bridge + 0.03) + e.across * ((p - 2.5) * 0.02)) * g.scale
        }
        b[8] = (e.body + e.across * (pick ? 0.1 : -0.1)) * g.scale       // the picking fingertip, on one side of the strings or the other
        let c = Array(repeating: 0.9, count: 21)
        return [HandObs(p: a, c: c), HandObs(p: b, c: c)]
    }
    func engine() -> GuitarEngine { let e = GuitarEngine(); e.byFinger = true; e.hold(sheet.guitar); return e }

    /// The finger lands, the other hand strums, then the finger goes `gaps` over in `took` seconds and stays. Highest bend, last bend, what is held.
    func push(_ string: Int, _ fret: Int, gaps: Double, took: Double, shake: Double = 0, wait: Double = 0.5, whole: Bool = false) -> (e: GuitarEngine, last: Double, wander: Double) {
        let e = engine(), way = Bend.way(string)
        var t = 0.0, late: [Double] = []
        for _ in 0..<20 { t += 1 / 60; _ = e.process(hands(9, fret), t) }
        while t < 0.33 + wait { t += 1 / 60; _ = e.process(hands(Double(string), fret, shake: shake, pick: t > 0.6), t) }
        let from = t
        while t < from + took + 0.6 {
            t += 1 / 60
            _ = e.process(hands(Double(string) + way * gaps * min(1, (t - from) / took), fret, shake: shake, hand: whole ? way * gaps * min(1, (t - from) / took) : 0, pick: true), t)
            if t > from + took + 0.3 { late.append(e.bends[string]) }
        }
        return (e, e.bends[string], (late.max() ?? 0) - (late.min() ?? 0))
    }

    func testRealAmounts() {
        // Known from real guitars: at the 12th fret a whole tone takes the G string 11...13 mm, the B 13...16, the high E 17...21.
        for (s, mm) in [(3, 11.0...13.0), (4, 13.0...16.0), (5, 17.0...21.0)] {
            let d = stride(from: 0.0, to: 3, by: 0.001).first { Bend.semitones(string: s, fret: 12, gaps: $0) >= 2 }! * (7.1 + 1.7)
            XCTAssertTrue(mm.contains(d), "string \(s): \(d) mm")
        }
        XCTAssertEqual(Bend.semitones(string: 3, fret: 0, gaps: 1), 0)
        XCTAssertEqual(Bend.name(2), "↑1"); XCTAssertEqual(Bend.name(1), "↑½"); XCTAssertEqual(Bend.name(3), "↑1½"); XCTAssertNil(Bend.name(0.1))
    }

    func testWholeToneIsReachedAndHeldInTune() {
        for s in 3..<6 {
            let g = stride(from: 0.0, to: 3, by: 0.001).first { Bend.semitones(string: s, fret: 9, gaps: $0) >= 2 }! + Fingers.slack
            let r = push(s, 9, gaps: g, took: 0.25, shake: 0.0015)
            XCTAssertEqual(r.last, 2, accuracy: 0.06, "string \(s)"); XCTAssertLessThan(r.wander, 0.08)
            XCTAssertEqual(r.e.held6[s], 9)
        }
    }
    func testRestingFingerStaysInTune() {
        for s in 0..<6 { for f in [1, 5, 12] { XCTAssertEqual(push(s, f, gaps: 0, took: 0.5, shake: 0.002).last, 0) } }
    }
    func testComesBackToTheNote() {
        let r = push(3, 9, gaps: 1.5, took: 0.25)
        var t = 5.0
        for i in 0..<30 { t = 1.68 + Double(i) / 60; _ = r.e.process(hands(3 - 1.5 * max(0, 1 - Double(i) / 15), 9, pick: true), t) }
        XCTAssertEqual(r.e.bends[3], 0); XCTAssertEqual(r.e.held6[3], 9)
    }
    func testFastFingerOrSilentStringGoesToTheNextString() {
        let fast = push(3, 9, gaps: 1, took: 0.03)
        XCTAssertEqual(fast.e.held6[2], 9); XCTAssertEqual(fast.e.held6[3], nil)
        let silent = push(3, 9, gaps: 1, took: 0.3, wait: 6)
        XCTAssertEqual(silent.e.held6[2], 9); XCTAssertEqual(silent.last, 0)
        let moved = push(3, 9, gaps: 1, took: 0.3, whole: true)
        XCTAssertEqual(moved.e.held6[2], 9); XCTAssertEqual(moved.last, 0)
    }
    func testWrongWayIsNoBend() {
        let e = engine()
        var t = 0.0
        for i in 0..<90 { t += 1 / 60; _ = e.process(hands(i < 40 ? 4 : 4 + min(1, Double(i - 40) / 15), 9, pick: i > 25), t) }
        XCTAssertEqual(e.bends, GuitarEngine.straight); XCTAssertEqual(e.held6[5], 9)
    }

    func testPalmCoversOnlyWhatIsUnderIt() {
        let e = engine()
        var t = 0.0, out: [GuitarEvent] = []
        for _ in 0..<30 { t += 1 / 60; out += e.process(hands(9, 5), t) }
        XCTAssertEqual(e.palm, Array(repeating: false, count: 6))
        for _ in 0..<15 { t += 1 / 60; out += e.process(hands(9, 5, palm: 0), t) }
        XCTAssertTrue(e.palm[0]); XCTAssertTrue(e.palm[1]); XCTAssertFalse(e.palm[4]); XCTAssertFalse(e.palm[5])
        for _ in 0..<15 { t += 1 / 60; out += e.process(hands(9, 5), t) }
        XCTAssertEqual(e.palm, Array(repeating: false, count: 6))
        XCTAssertEqual(out.filter { if case .palm = $0 { true } else { false } }.count, 2 * out.filter { if case .palm(_, true) = $0 { true } else { false } }.count)
    }

    // MARK: sound

    private func sound(_ s: Int, _ midi: Double, palm: Bool) -> [Double] {
        let y = Synth(sampleRate: 48000), n = 48000
        y.setDrive(false); y.pitch(string: s, midi); y.palm(string: s, palm)
        var l = [Float](repeating: 0, count: n), r = l
        func render() { l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in y.render(n, a.baseAddress!, b.baseAddress!) } } }
        render(); y.pluck(string: s, velocity: 0.7, delay: 0); render()
        return l.map(Double.init)
    }
    private func power(_ x: ArraySlice<Double>, _ hz: Double) -> Double {
        var a = 0.0, b = 0.0
        for (i, v) in x.enumerated() { let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(x.count)), p = 2 * .pi * hz * Double(i) / 48000; a += v * w * cos(p); b += v * w * sin(p) }
        return a * a + b * b
    }
    private func cents(_ x: ArraySlice<Double>, _ hz: Double) -> Double {
        stride(from: -60.0, through: 60, by: 2).max { power(x, hz * pow(2, $0 / 1200)) < power(x, hz * pow(2, $1 / 1200)) }!
    }
    func testMutedAndBentNotesAreInTune() {
        for s in 0..<6 {
            let m = Double(Synth.tuning[s])
            XCTAssertLessThanOrEqual(abs(cents(sound(s, m + 5, palm: true)[2000..<18000], 440 * pow(2, (m + 5 - 69) / 12))), 12, "muted \(s)")
            XCTAssertLessThanOrEqual(abs(cents(sound(s, m + 5.5, palm: false)[12000..<44000], 440 * pow(2, (m + 5.5 - 69) / 12))), 6, "quarter tone \(s)")
        }
    }
    func testPalmMakesItShortAndDull() {
        func loud(_ x: ArraySlice<Double>) -> Double { (x.reduce(0) { $0 + $1 * $1 } / Double(x.count)).squareRoot() }
        for s in 0..<3 {
            let open = sound(s, Double(Synth.tuning[s]), palm: false), muted = sound(s, Double(Synth.tuning[s]), palm: true)
            XCTAssertGreaterThan(loud(muted[500..<4000]), 0.01)                                    // still a note
            XCTAssertLessThan(loud(muted[24000..<30000]) / loud(muted[500..<4000]), 0.3 * loud(open[24000..<30000]) / loud(open[500..<4000]))
            let hz = 440 * pow(2, (Double(Synth.tuning[s]) - 69) / 12)
            func bright(_ x: [Double]) -> Double { (8...20).reduce(0) { $0 + power(x[2000..<10000], hz * Double($1)) } / power(x[2000..<10000], hz) }
            XCTAssertLessThan(bright(muted), 0.5 * bright(open))
        }
    }
}
