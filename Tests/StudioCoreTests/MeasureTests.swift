import XCTest
@testable import StudioCore

final class MeasureTests: XCTestCase {
    let sheet = Sheet(guitar: .init(body: [0.45, 0.7], angle: -0.4, nut: 0.75, side: 1, scale: 1.2), asks: Sheet.asks(from: 3))

    func testEveryFingerOnEveryStringOnce() {
        let p = sheet.asks.filter { $0.kind == .press }
        XCTAssertEqual(Set(p.map { $0.finger * 10 + $0.string }).count, 24)
        XCTAssertEqual(Set(p.map(\.fret)), [1, 3, 5, 7, 9])
        for (a, b) in zip(sheet.asks, sheet.asks.dropFirst()) { XCTAssertEqual(a.end, b.ready, accuracy: 1e-9) }
    }

    /// A player whose fingertip lands `off` from the target, in the picture; the other fingers are 0.05 further on.
    func play(_ off: Vec) -> Judge.Result.Score {
        let j = Judge(sheet), e = GuitarEngine()
        e.hold(sheet.guitar)
        var t = 0.0
        while t < sheet.asks.last!.end {
            if let a = sheet.asks.first(where: { t >= $0.ready && t < $0.end }), a.kind == .press {
                let at = sheet.target(a) + off
                var p = [Vec](repeating: at + sheet.across * 0.1, count: 21)
                for (f, i) in [8, 12, 16, 20].enumerated() { p[i] = at + sheet.along * (0.05 * Double(a.finger - f)) }
                let h = [HandObs(p: p, c: Array(repeating: 0.9, count: 21))]
                j.add(t, h, chord: e.chord, events: e.process(h, t))
            }
            t += 1 / 60
        }
        return j.result.score
    }

    func testPerfectPlayer() {
        let s = play(Vec(0, 0))
        XCTAssertEqual([s.presses, s.seen, s.fret, s.string, s.finger], [24, 24, 24, 24, 24])
        XCTAssertEqual(s.fretOff, 0, accuracy: 0.01); XCTAssertEqual(s.stringOff, 0, accuracy: 0.01)
        XCTAssertEqual(s.right, 0)
    }

    func testAnotherFingerOnTheTarget() {
        let one = sheet.along * -0.05                           // everything one finger further: the wrong finger is right there
        let s = play(one)
        XCTAssertLessThan(s.finger, 8)
        XCTAssertGreaterThanOrEqual(s.nearFret, 16); XCTAssertGreaterThanOrEqual(s.nearString, 16)
    }

    func testUsualMissIsFoundAndRemoved() {
        let s = play(sheet.across * (0.020 * 1.2 * 0.75))       // about one string too far
        XCTAssertGreaterThan(s.stringOff, 0.7)
        XCTAssertLessThan(s.string, 4)
        XCTAssertEqual(s.stringFixed, 24)
    }

    func testHeldGuitarStaysStillAndPlucks() {
        let e = GuitarEngine(), j = Judge(sheet)
        e.hold(sheet.guitar)
        let a = sheet.asks.first { $0.kind == .pluck }!, before = e.guitar
        var t = a.go
        for i in 0...10 {                                       // across that string only
            let s = (Double(a.string) - 2.5) * 0.020 + 0.009 * (Double(i) / 5 - 1)
            let p = (sheet.body + sheet.across * s) * 1.2
            let h = [HandObs(p: Array(repeating: p, count: 21), c: Array(repeating: 0.9, count: 21))]
            j.add(t, h, chord: e.chord, events: e.process(h, face: FaceObs(at: Vec(0.6, 0.2), height: 0.4), t))
            t += 1 / 60
        }
        XCTAssertEqual(e.guitar.body, before.body); XCTAssertEqual(e.guitar.scale, before.scale)
        XCTAssertEqual(e.guitar.nut, before.nut); XCTAssertEqual(e.guitar.angle, before.angle)
        XCTAssertEqual(j.result.score.right, 1); XCTAssertEqual(j.result.score.extra, 0)
    }
}
