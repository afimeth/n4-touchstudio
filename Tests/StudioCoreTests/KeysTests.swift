import XCTest
@testable import StudioCore

final class KeysTests: XCTestCase {
    static func play(_ sound: KeySound, _ midi: Int, _ vel: Double = 0.7, seconds: Double, off: Double? = nil, pedal: Bool = false) -> [Double] {
        let k = Keys(48000); k.sound = sound; k.pedal(pedal); k.down(midi, vel)
        return (0..<Int(seconds * 48000)).map { i in if let off, i == Int(off * 48000) { k.up(midi) }; let v = k.next(); return Double(v.0 + v.1) }
    }
    static func rms(_ x: ArraySlice<Double>) -> Double { (x.reduce(0) { $0 + $1 * $1 } / Double(max(1, x.count))).squareRoot() }

    func testEveryNoteIsInTune() {
        for s in KeySound.allCases {
            for m in stride(from: 24, through: 108, by: 7) {
                let x = Array(Self.play(s, m, seconds: 0.6).suffix(24000)), hz = 440 * pow(2, Double(m - 69) / 12)
                let c = stride(from: -30.0, through: 30, by: 2).max { BowedTests.power(x, hz * pow(2, $0 / 1200)) < BowedTests.power(x, hz * pow(2, $1 / 1200)) }!
                XCTAssertLessThanOrEqual(abs(c), 4, "\(s) \(m)")
            }
        }
    }
    func testHarderIsLouderAndBrighter() {
        for s in [KeySound.piano, .electric] {
            let a = Self.play(s, 60, 0.3, seconds: 0.3), b = Self.play(s, 60, 0.9, seconds: 0.3), hz = 261.626
            XCTAssertGreaterThan(Self.rms(b[...]), 2.5 * Self.rms(a[...]))
            func high(_ x: [Double]) -> Double { (3...6).reduce(0) { $0 + BowedTests.power(x, hz * Double($1)) } / BowedTests.power(x, hz) }
            XCTAssertGreaterThan(high(b), 1.3 * high(a), "\(s)")
        }
        XCTAssertEqual(Self.rms(Self.play(.organ, 60, 0.3, seconds: 0.2)[...]), Self.rms(Self.play(.organ, 60, 0.9, seconds: 0.2)[...]), accuracy: 1e-6)
    }
    func testStringsFadeBassLastsLongerOrganStays() {
        func left(_ s: KeySound, _ m: Int) -> Double { let x = Self.play(s, m, seconds: 3); return Self.rms(x.suffix(9600)) / Self.rms(x[2400..<12000]) }
        let low = left(.piano, 36), mid = left(.piano, 60), high = left(.piano, 96)
        XCTAssertGreaterThan(low, mid); XCTAssertGreaterThan(mid, high); XCTAssertLessThan(high, 0.02); XCTAssertGreaterThan(low, 0.15)
        XCTAssertEqual(left(.organ, 60), 1, accuracy: 0.05)
    }
    func testDamperAndPedal() {
        for s in KeySound.allCases {
            let on = Self.play(s, 60, seconds: 1), off = Self.play(s, 60, seconds: 1, off: 0.4), pedal = Self.play(s, 60, seconds: 1, off: 0.4, pedal: true)
            XCTAssertLessThan(Self.rms(off.suffix(4800)), 0.02 * Self.rms(on.suffix(4800)), "\(s)")
            XCTAssertEqual(Self.rms(pedal.suffix(4800)), Self.rms(on.suffix(4800)), accuracy: 1e-9)
        }
        let k = Keys(48000)
        k.pedal(true); k.down(60, 0.8); k.up(60); for _ in 0..<9600 { _ = k.next() }
        k.pedal(false); for _ in 0..<24000 { _ = k.next() }
        XCTAssertLessThan(abs(k.next().0), 1e-3)
    }
    /// Sixty-one keys at once, again and again: bounded, and quiet when all is over.
    func testManyKeys() {
        let y = Synth(sampleRate: 48000), n = 480
        var l = [Float](repeating: 0, count: n), r = l, peak: Float = 0
        func run(_ s: Double) { for _ in 0..<Int(s * 100) { y.render(n, &l, &r); peak = max(peak, l.map(abs).max()!) } }
        y.play(.keys); run(0.05)
        for _ in 0..<4 { for m in 36...96 { y.down(m, velocity: 1) }; run(0.1) }
        XCTAssertLessThanOrEqual(peak, 1); XCTAssertGreaterThan(peak, 0.3)
        for m in 36...96 { y.up(m) }
        run(8); peak = 0; run(0.1)
        XCTAssertLessThan(peak, 0.003)
    }
    func testOneChordDoesNotDistort() {
        let y = Synth(sampleRate: 48000), n = 24000
        var l = [Float](repeating: 0, count: n), r = l
        y.play(.keys); for m in [48, 60, 64, 67] { y.down(m, velocity: 0.8) }
        y.render(n, &l, &r)
        XCTAssertLessThan(l.map(abs).max()!, 0.75); XCTAssertGreaterThan(l.map(abs).max()!, 0.15)
    }

    func testMidiWords() {
        XCTAssertEqual(MidiEvent(word: 0x2090_3C7F), .down(60, velocity: 1)); XCTAssertEqual(MidiEvent(word: 0x2093_3C00), .up(60)); XCTAssertEqual(MidiEvent(word: 0x2080_4040), .up(64))
        XCTAssertEqual(MidiEvent(word: 0x20B0_407F), .pedal(true)); XCTAssertEqual(MidiEvent(word: 0x20B0_4000), .pedal(false)); XCTAssertNil(MidiEvent(word: 0x20E0_0040)); XCTAssertNil(MidiEvent(word: 0x4090_3C00))
        for e in [MidiEvent.down(61, velocity: 100.0 / 127), .up(61), .pedal(true), .still] { XCTAssertEqual(MidiEvent(word: e.word), e) }
    }
    /// Two of them in one program: what one plays the other hears, through the MIDI system of the Mac.
    func testMidiGoesOutAndIn() throws {
        let got = NSLock(); nonisolated(unsafe) var heard: [MidiEvent] = []
        guard let a = Midi(name: "n4 test A", heard: { e in got.lock(); heard.append(e); got.unlock() }), let b = Midi(name: "n4 test B", heard: { _ in }) else { throw XCTSkip("no MIDI system here") }
        a.join()
        XCTAssertTrue(a.names.contains { $0.contains("n4 test B") }); XCTAssertFalse(a.names.contains { $0.contains("n4 test A") })
        let sent: [MidiEvent] = [.down(60, velocity: 1), .down(64, velocity: 0), .pedal(true), .up(60)]
        sent.forEach(b.send)
        for _ in 0..<100 { got.lock(); let n = heard.count; got.unlock(); if n >= 4 { break }; usleep(10_000) }
        XCTAssertEqual(heard, [.down(60, velocity: 1), .down(64, velocity: 1.0 / 127), .pedal(true), .up(60)])
    }
}

final class KeyboardTests: XCTestCase {
    func testKeysAreWhereTheyAreOnARealOne() {
        let l = KeyLayout(first: 36, count: 61)
        XCTAssertEqual(l.whites, 36); XCTAssertEqual(l.last, 96); XCTAssertEqual(l.width, 846, accuracy: 0.1)
        XCTAssertEqual(l.x(48) - l.x(36), 164.5, accuracy: 1e-9)                            // an octave
        XCTAssertEqual((36...96).filter(KeyLayout.isBlack).count, 25)
        for m in 36..<96 { XCTAssertGreaterThan(l.x(m + 1), l.x(m)) }
        for m in 36...96 { XCTAssertEqual(KeyLayout.isBlack(m) ? l.black(l.x(m), 100) : l.whiteKey(l.x(m), 25), m) }
        XCTAssertNil(l.black(l.x(37), 25)); XCTAssertNil(l.black(l.x(40) + 11.75, 100))        // no black key between E and F
    }

    /// Two hands made of points over the keys.
    struct Player {
        let e = KeyboardEngine()
        var t = 0.0, events: [KeyEvent] = [], seed: UInt64 = 5, fps = 60.0
        /// Where every finger is, left hand first: key, millimetres from the front, and how far down in the picture.
        var at: [(x: Double, y: Double)] = [], sink = [Double](repeating: 0, count: 10), noise = 0.0
        mutating func open() {
            func both(_ a: Vec, _ b: Vec) {
                t += 1 / fps
                events += e.process([ViolinTests.Player.hand(a + Vec(0.06, 0), [4: a, 8: a, 12: a, 16: a]), ViolinTests.Player.hand(b + Vec(-0.06, 0.05), [4: b, 8: b, 12: b])], face: FaceObs(at: Vec(0.6, 0.3), height: 0.193), t)
            }
            for _ in 0..<15 { both(Vec(0.70, 0.55), Vec(0.69, 0.56)) }
            for i in 0..<25 { let k = Double(i) / 24; both(Vec(0.70 + 0.25 * k, 0.55 + 0.17 * k), Vec(0.69 - 0.25 * k, 0.56 + 0.16 * k)) }
            for _ in 0..<70 { both(Vec(0.95, 0.72), Vec(0.44, 0.72)) }
        }
        mutating func over(_ keys: [Int]) { at = keys.map { (e.layout.x($0), KeyLayout.isBlack($0) ? 90 : 35) } }
        mutating func frame() {
            t += 1 / fps
            func r() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return (Double(seed >> 33) / Double(1 << 31) - 0.5) * 2 * noise }
            let hands = (0..<2).map { h -> HandObs in
                var tips: [Int: Vec] = [:]
                for f in 0..<5 { let k = h * 5 + f, (x, y) = at[k]; tips[[4, 8, 12, 16, 20][f]] = e.picture(x, y) + Vec(r(), sink[k] + r()) }
                let m = e.picture((at[h * 5].x + at[h * 5 + 4].x) / 2, 95 + at[h * 5 + 2].y)       // the knuckles are over the back of the keys
                return ViolinTests.Player.hand(m, tips)
            }
            events += e.process(hands, face: nil, t)
        }
        /// These fingers strike together, stay, and go up again. The others come along by `along`.
        mutating func strike(_ f: [Int], depth: Double = 0.028, time: Double = 0.07, hold: Double = 0.2, along: Double = 0.25) {
            let n = max(1, Int(time * fps))
            func to(_ k: Double) { for i in 0..<10 { sink[i] = depth * k * (f.contains(i) ? 1 : f.contains { $0 / 5 == i / 5 } ? along : 0) } }
            for i in 1...n { to(Double(i) / Double(n)); frame() }
            for _ in 0..<Int(hold * fps) { frame() }
            for i in 1...n { to(1 - Double(i) / Double(n)); frame() }
            for _ in 0..<Int(0.12 * fps) { frame() }
        }
        mutating func wait(_ s: Double) { for _ in 0..<Int(s * fps) { frame() } }
        var downs: [Int] { events.compactMap { if case .down(let m, _) = $0 { return m }; return nil } }
        var ups: [Int] { events.compactMap { if case .up(let m) = $0 { return m }; return nil } }
    }
    static let resting = [48, 50, 52, 53, 55, 72, 74, 76, 77, 79]

    func testAppearsUnderTheHands() {
        var p = Player()
        p.open()
        XCTAssertEqual(p.events, [.spark, .appear]); XCTAssertEqual(p.e.layout.count, 61)
        let c = p.e.place(Vec(0.95, 0.72))
        XCTAssertEqual(c.y, 42, accuracy: 6)                                              // over the white keys, before the black ones
        for (x, y, z) in [(10.0, 20.0, 0.0), (400, 100, 0), (800, 140, 12)] { let q = p.e.place(p.e.picture(x, y, z), z); XCTAssertEqual(q.x, x, accuracy: 1e-6); XCTAssertEqual(q.y, y, accuracy: 1e-6) }
        for m in 36...96 { XCTAssertEqual(p.e.key(at: p.e.picture(p.e.layout.x(m), KeyLayout.isBlack(m) ? 90 : 25, KeyLayout.isBlack(m) ? 12 : 0)), m) }
    }
    /// While one hand is still higher, as the gesture leaves them, it does not lie down yet.
    func testWaitsForBothHands() {
        let e = KeyboardEngine()
        var t = 0.0
        func both(_ a: Vec, _ b: Vec) { t += 1 / 60; _ = e.process([ViolinTests.Player.hand(a + Vec(0.06, 0), [4: a, 8: a, 12: a, 16: a]), ViolinTests.Player.hand(b + Vec(-0.06, 0.05), [4: b, 8: b, 12: b, 16: b])], face: FaceObs(at: Vec(0.6, 0.3), height: 0.193), t) }
        for _ in 0..<15 { both(Vec(0.70, 0.55), Vec(0.69, 0.56)) }
        for i in 0..<25 { let k = Double(i) / 24; both(Vec(0.70 + 0.25 * k, 0.55 - 0.15 * k), Vec(0.69 - 0.25 * k, 0.56 + 0.14 * k)) }
        for _ in 0..<80 { both(Vec(0.95, 0.40), Vec(0.44, 0.70)) }
        for i in 0..<20 { both(Vec(0.95, 0.40 + 0.34 * Double(i) / 19), Vec(0.44, 0.74)) }
        for _ in 0..<60 { both(Vec(0.95, 0.74), Vec(0.44, 0.74)) }
        XCTAssertEqual(e.place(Vec(0.95, 0.74)).y, 42, accuracy: 8)
        let c = e.corner
        for _ in 0..<60 { both(Vec(0.95, 0.68), Vec(0.44, 0.68)) }
        XCTAssertEqual(e.corner, c, "now it lies still")
    }
    func testEveryFingerStrikesItsKeyAndNoOther() {
        for (fps, noise) in [(60.0, 0.0), (60, 0.0015), (30, 0.001)] {
            var p = Player(); p.fps = fps
            p.open(); p.over(Self.resting); p.noise = noise; p.wait(0.5)
            XCTAssertEqual(p.downs, [], "resting hands are silent")
            for f in 0..<10 { p.strike([f]) }
            XCTAssertEqual(p.downs, Self.resting, "\(fps) \(noise)"); XCTAssertEqual(p.ups, Self.resting); XCTAssertTrue(p.e.down.isEmpty)
        }
    }
    func testBlackKeysAndChords() {
        var p = Player()
        p.open(); p.over([49, 51, 54, 56, 58, 73, 75, 78, 80, 82]); p.wait(0.3)
        for f in 0..<10 { p.strike([f]) }
        XCTAssertEqual(p.downs, [49, 51, 54, 56, 58, 73, 75, 78, 80, 82])
        p.events = []; p.over(Self.resting); p.wait(0.3)
        XCTAssertEqual(p.downs, [], "going to other keys is not playing")
        p.strike([5, 7, 9], hold: 0)
        XCTAssertEqual(Set(p.downs), [72, 76, 79])
    }
    func testChordHasItsName() {
        var p = Player()
        p.open(); p.over(Self.resting); p.wait(0.3)
        for i in 1...5 { for f in [5, 7, 9] { p.sink[f] = 0.028 * Double(i) / 5 }; p.frame() }
        p.wait(0.1)
        XCTAssertEqual(p.e.label, "C"); XCTAssertEqual(p.e.down, [72, 76, 79])
    }
    func testFasterIsLouderAndSlowIsNothing() {
        func loud(_ time: Double) -> Double? { var p = Player(); p.open(); p.over(Self.resting); p.wait(0.3); p.strike([7], time: time); for case .down(_, let v) in p.events { return v }; return nil }
        XCTAssertGreaterThan(loud(0.05)!, loud(0.12)! + 0.1)
        XCTAssertNil(loud(0.6))
    }
    /// Hands next to each other on the keys do not put it away; fingertips together above the keys do.
    func testGoesAwayOnlyAboveTheKeys() {
        var p = Player()
        p.open()
        func together(_ v: Vec, _ s: Double) { for _ in 0..<Int(s * 60) { p.t += 1 / 60; p.events += p.e.process([ViolinTests.Player.hand(v + Vec(0.06, 0), [4: v, 8: v, 12: v]), ViolinTests.Player.hand(v - Vec(0.06, 0), [4: v, 8: v, 12: v])], face: nil, p.t) } }
        together(p.e.picture(400, 60), 1)
        XCTAssertTrue(p.e.on)
        together(Vec(0.66, 0.40), 0.6)
        XCTAssertFalse(p.e.on); XCTAssertEqual(p.events.last, .vanish)
        together(Vec(0.66, 0.40), 1)
        XCTAssertFalse(p.e.on, "it does not come back before the hands have parted")
    }
    func testAPluggedKeyboardShowsUp() {
        let e = KeyboardEngine()
        e.plugged(60, true, 1)
        XCTAssertTrue(e.on); XCTAssertEqual(e.down, [60]); XCTAssertEqual(e.label, "C4")
        XCTAssertEqual(e.process([], face: nil, 1.02), [])
        e.plugged(60, false, 1.5); XCTAssertTrue(e.down.isEmpty)
        XCTAssertEqual(e.process([], face: nil, 14), [.vanish])
    }
    func testOctaves() {
        let e = KeyboardEngine()
        e.shift(1); e.plugged(60, true, 1); XCTAssertEqual(e.layout.first, 48); XCTAssertEqual(e.layout.last, 108)
        e.shift(1); XCTAssertEqual(e.octave, 1); XCTAssertTrue(e.down.isEmpty)
        e.shift(-1); e.shift(-1); e.shift(-1); XCTAssertEqual(e.layout.first, 24)
    }
}
