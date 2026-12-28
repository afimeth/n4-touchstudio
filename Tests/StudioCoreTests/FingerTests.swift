import XCTest
@testable import StudioCore

final class FingerTests: XCTestCase {
    let sheet = Sheet(guitar: .init(body: [0.45, 0.7], angle: -0.4, nut: 0.75, side: 1, scale: 1.2, bridge: GuitarEngine.bridge), asks: Sheet.asks(from: 3))

    /// The index fingertip at a string and fret, everything else far below the neck.
    func hand(_ string: Int, _ fret: Int, up: Double = 0) -> [HandObs] {
        let a = Ask(kind: .press, string: string, fret: fret, finger: 0, ready: 0, go: 0, end: 0)
        let far = sheet.target(Ask(kind: .press, string: 5, fret: 5, finger: 0, ready: 0, go: 0, end: 0)) + sheet.across * 0.3
        var p = [Vec](repeating: far, count: 21)
        p[8] = sheet.target(a) + sheet.across * -up
        return [HandObs(p: p, c: Array(repeating: 0.9, count: 21))]
    }
    func engine() -> GuitarEngine { let e = GuitarEngine(); e.byFinger = true; e.hold(sheet.guitar); return e }
    /// Runs frames at 60 a second, returns the hold events.
    func run(_ e: GuitarEngine, _ t: inout Double, _ n: Int, _ h: (Int) -> [HandObs]) -> [GuitarEvent] {
        var out: [GuitarEvent] = []
        for i in 0..<n { t += 1 / 60; out += e.process(h(i), t) }
        return out
    }

    func testRestingFingertipHoldsItsStringAndFret() {
        for s in 0..<6 { for f in [1, 4, 9, 12, 15] {
            let e = engine()
            var t = 0.0
            _ = run(e, &t, 15) { _ in hand(s, f) }
            XCTAssertEqual(e.held6[s], f); XCTAssertEqual(e.held6.compactMap { $0 }.count, 1)
        } }
    }

    func testSingleFingerTapsAndLifts() {
        let e = engine()
        var t = 0.0
        _ = run(e, &t, 30) { _ in hand(2, 5, up: 0.3) }
        XCTAssertEqual(run(e, &t, 15) { _ in hand(2, 5) }, [.hold(string: 2, fret: 5, tap: true)])
        XCTAssertEqual(run(e, &t, 15) { _ in hand(2, 5, up: 0.3) }, [.hold(string: 2, fret: nil, tap: false)])
    }

    func testNameStaysWhileAnotherStringIsHeld() {
        let e = engine(), p = Player(Synth(sampleRate: 48000))
        p.setByFinger(true, e)
        var t = 0.0
        func two(_ up: Double) -> [HandObs] { var h = hand(5, 7)[0]; h.p[12] = hand(1, 2, up: up)[0].p[8]; return [h] }
        p.handle(run(e, &t, 20) { _ in hand(5, 7) }, e)
        XCTAssertEqual(p.label(e), "B4")
        p.handle(run(e, &t, 20) { _ in two(0) }, e)
        XCTAssertEqual(e.held6[1], 2); XCTAssertEqual(e.held6[5], 7)
        p.handle(run(e, &t, 20) { _ in two(0.4) }, e)
        XCTAssertEqual(p.label(e), "B4")
    }

    func testPassingFingerPressesNothing() {
        let e = engine()
        var t = 0.0
        let out = run(e, &t, 20) { i in hand(2, 5, up: 0.2 - 0.02 * Double(i)) }     // straight across all strings
        XCTAssertEqual(out, [])
    }

    func testChordModeIsUntouched() {
        let e = GuitarEngine()
        e.hold(sheet.guitar)
        var t = 0.0
        for ev in run(e, &t, 30, { _ in hand(2, 9) }) { if case .hold = ev { XCTFail("no single strings here") } }
        XCTAssertEqual(e.held6.compactMap { $0 }, [])
    }

    func testEverythingFits() {
        for s in 0..<6 { for f in 1...12 {
            let g = Easy.fret(string: s, f)
            XCTAssertTrue(Easy.notes.contains((Synth.tuning[s] + g) % 12))
            XCTAssertLessThanOrEqual(abs(g - f), 2); XCTAssertGreaterThan(g, 0)
        } }
        for drive in [true, false] {
            for (s, f) in Easy.frets(Array(repeating: nil, count: 6), drive: drive).enumerated() { XCTAssertTrue([4, 7, 11].contains((Synth.tuning[s] + f) % 12)) }
        }
    }
}
