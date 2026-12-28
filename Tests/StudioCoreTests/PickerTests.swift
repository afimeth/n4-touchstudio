import XCTest
@testable import StudioCore

final class PickerTests: XCTestCase {
    /// Moves along `path` (seconds, string) at 60 frames a second; the strings that sounded.
    func play(_ path: [(Double, Double)]) -> [Int] {
        var p = Picker(), out: [Int] = [], t = path[0].0
        while t < path.last!.0 {
            let i = path.lastIndex { $0.0 <= t }!, (a, b) = (path[i], path[min(i + 1, path.count - 1)])
            let s = a.1 + (b.1 - a.1) * (b.0 > a.0 ? (t - a.0) / (b.0 - a.0) : 0)
            for case .pluck(let k, _, _) in p.watch(s, t) { out.append(k) }
            t += 1 / 60
        }
        return out
    }

    func testStrumSoundsEveryStringInOrder() {
        XCTAssertEqual(play([(0, -2), (0.02, -2), (0.17, 7), (0.6, 7)]), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(play([(0, 7), (0.02, 7), (0.17, -2), (0.6, -2)]), [5, 4, 3, 2, 1, 0])
    }
    func testStrokeThatStartsAndEndsSlowlyMissesNothing() {
        XCTAssertEqual(play([(0, -1), (0.1, -1), (0.2, 0.7), (0.3, 4.4), (0.4, 6), (0.8, 6)]), [0, 1, 2, 3, 4, 5])
    }
    func testSlowWaySoundsOnlyTheStringItEndsOn() {
        for s in 0..<6 { XCTAssertEqual(play([(0, 8), (0.9, Double(s)), (2, Double(s))]), [s]) }
    }
    func testRestingFingerSoundsOnce() {
        var p = Picker(), n = 0
        for i in 0..<300 { n += p.watch(3 + 0.25 * sin(Double(i) * 0.9) * (i % 7 == 0 ? 1 : 0.3), Double(i) / 60).count }
        XCTAssertLessThanOrEqual(n, 1)
    }

    /// The nut, the 12th fret and the bridge: halfway, whatever the length of the arm.
    func testTwelfthFretIsHalfway() {
        for nut in [0.42, 0.6, 0.8, 1.1] {
            let e = GuitarEngine()
            e.hold(.init(body: [0.4, 0.5], angle: 0.1, nut: nut, side: 1, scale: 1, bridge: GuitarEngine.bridge))
            let length = nut - GuitarEngine.bridge
            for f in 1...e.lastFret {                                 // fret wire f leaves 2^(-f/12) of the string
                let x = GuitarEngine.bridge + length * pow(2, -Double(f) / 12)
                XCTAssertEqual(e.place(e.body + e.along * x).fret, Double(f), accuracy: 1e-6)
                XCTAssertGreaterThanOrEqual(x, GuitarEngine.boardStart - 1e-9)
            }
            XCTAssertEqual(e.twelfth, GuitarEngine.bridge + length / 2, accuracy: 1e-9)
        }
    }
}
