import XCTest
@testable import StudioCore

final class WatchTests: XCTestCase {
    /// An open hand with its wrist at `at`.
    private func hand(_ at: Vec) -> HandObs {
        var p = [at]
        for f in 0..<5 {
            let a = -0.6 + 0.3 * Double(f), d = Vec(sin(a), -cos(a))
            for r in f == 0 ? [0.05, 0.09, 0.12, 0.15] : [0.13, 0.18, 0.21, 0.24] { p.append(at + d * r) }
        }
        return HandObs(p: p, c: Array(repeating: 0.8, count: 21))
    }
    private func run(_ frames: Int, _ change: (Int, inout HandObs) -> Void) -> (seen: HandObs, out: HandObs, truth: HandObs) {
        let w = Watchers([MotionWatcher(), ShapeWatcher()])
        var last = (hand(Vec(0, 0)), hand(Vec(0, 0)), hand(Vec(0, 0)))
        for i in 0..<frames {
            let truth = hand(Vec(0.5 + 0.002 * Double(i), 0.6))
            var h = truth
            change(i, &h)
            last = (h, w.watch([h], Double(i) / 60)[0], truth)
        }
        return last
    }

    func testLostJointIsFilledButNeverSure() {
        let (_, out, truth) = run(63) { i, h in if i >= 60 { h.c[4] = 0.05; h.p[4] = Vec(0.1, 0.1) } }
        XCTAssertLessThan((out.p[4] - truth.p[4]).length, 0.01)
        XCTAssertGreaterThan(out.c[4], HandObs.good)
        XCTAssertLessThanOrEqual(out.c[4], 0.5)                  // a repaired thumb cannot pick a string by itself
    }

    func testJumpedJointIsCorrected() {
        let (seen, out, truth) = run(61) { i, h in if i == 60 { h.p[8] = h.p[8] + Vec(0.07, 0.03) } }
        XCTAssertGreaterThan((seen.p[8] - truth.p[8]).length, 0.07)
        XCTAssertLessThan((out.p[8] - truth.p[8]).length, 0.015)
    }

    func testBlurredHandIsLeftAlone() {
        let (seen, out, _) = run(61) { i, h in if i == 60 { for j in 0..<21 where j % 4 != 0 { h.c[j] = 0.1 } } }
        XCTAssertEqual(out.c, seen.c)
    }

    func testNothingInNothingOut() {
        let w = Watchers([MotionWatcher(), ShapeWatcher()])
        XCTAssertTrue(w.watch([], 0).isEmpty)
        XCTAssertEqual(w.watch([hand(Vec(0.5, 0.5)), hand(Vec(1, 0.5))], 0.1).count, 2)
    }
}
