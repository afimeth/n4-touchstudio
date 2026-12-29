import XCTest
import simd
@testable import StudioCore

final class PoseTests: XCTestCase {
    /// Two hands at rest, a guitar opened between them, the neck hand `deeper` metres farther away than the other.
    func engine(_ deeper: Double, mirrored: Bool = false, seconds: Double = 6, _ byFinger: Bool = true) -> GuitarEngine {
        let e = GuitarEngine(); e.byFinger = byFinger
        func hand(_ x: Double, _ y: Double, _ far: Double) -> HandObs {
            let left: Double = mirrored ? 1.333 - x : x
            let joints: [Vec] = (0..<21).map { i in Vec(left + 0.012 * Double(i % 4), y + 0.012 * Double(i / 4)) }
            return HandObs(p: joints, c: Array(repeating: 0.9, count: 21), far: far)
        }
        var t = 0.0
        func go(_ s: Double, _ d: (Double) -> Double) {
            for i in 0..<Int(s * 60) { t += 1 / 60; let k = d(Double(i) / (s * 60)); _ = e.process([hand(0.62 - 0.25 * k, 0.55 + 0.15 * k, 0.6), hand(0.62 + 0.27 * k, 0.55 - 0.15 * k, 0.6 + deeper)], t) }
        }
        go(0.3) { _ in 0 }; go(0.4) { $0 }; go(seconds) { _ in 1 }
        XCTAssertEqual(e.phase, .playing)
        return e
    }
    func pose(_ e: GuitarEngine) -> Pose {
        Pose(body: e.body * e.scale, angle: e.angle, side: e.side, nut: e.nut * e.scale, bridge: e.bridge * e.scale, board: GuitarEngine.boardStart * e.scale, lean: e.lean / e.scale, aspect: 4.0 / 3)
    }

    func testNeckTurnsWithTheHandsButNotFar() {
        XCTAssertEqual(engine(0).lean, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(engine(0.12).lean, 0.05)
        XCTAssertLessThan(engine(-0.12).lean, -0.05)
        XCTAssertLessThanOrEqual(engine(0.9).lean, tan(GuitarEngine.maxTurn) + 1e-9)
    }

    func testTurnedNeckKeepsRealFrets() {
        for d in [-0.5, 0.5] {
            let e = engine(d)
            XCTAssertNotEqual(e.lean, 0)
            XCTAssertEqual(e.flat(e.twelfth), (e.flat(e.nut) + e.flat(e.bridge)) / 2, accuracy: 1e-12)
            for x in stride(from: 0.12, to: e.nut, by: 0.05) { XCTAssertEqual(e.seen(e.flat(x)), x, accuracy: 1e-12) }
            XCTAssertEqual(e.place(e.body + e.along * e.twelfth).fret, 12, accuracy: 1e-9)
            XCTAssertEqual(e.place(e.body + e.along * e.nut).fret, 0, accuracy: 1e-9)
        }
    }

    /// The solid guitar, seen by the camera, has every string and fret where the engine looks for them.
    func testCameraShowsStringsAndFretsWhereTheEngineHasThem() {
        for (d, m) in [(0.0, false), (0.5, false), (-0.5, false), (0.0, true), (0.5, true)] {
            let e = engine(d, mirrored: m), p = pose(e), s = e.scale
            XCTAssertGreaterThan(p.out.z, 0.9); XCTAssertGreaterThan(p.up.y, 0.5)
            for f in 0...e.lastFret { for i in 0..<6 {
                let x = p.nut - (p.nut - p.bridge) * (1 - pow(2, -Double(f) / 12))
                let y = (2.5 - Double(i)) * GuitarEngine.spacing * s * (1 + (GuitarEngine.nutWidth - 1) * (x - p.bridge) / (p.nut - p.bridge))
                let seen = e.place(Pose.picture(p.point(x, y), aspect: 4.0 / 3) * (1 / s))
                XCTAssertEqual(seen.fret, Double(f), accuracy: 0.12, "fret \(f) string \(i) depth \(d)")
                XCTAssertEqual(seen.string, Double(i), accuracy: 0.05)
            } }
        }
    }

    func testPlateLooksOutwardsOnAllSides() {
        let line: [SIMD2<Float>] = [[0, 0], [2, 0], [2, 1], [1, 1], [1, 2], [0, 2]]     // an L
        let s = Solid.plate(line, from: 0, to: 0.5, round: 0.01)
        XCTAssertEqual(s.volume, 1.5, accuracy: 0.03)
        XCTAssertEqual(s.mirrored.volume, s.volume, accuracy: 1e-4)
        XCTAssertEqual(Solid.plate(line.reversed(), from: 0, to: 0.5, round: 0.01).volume, s.volume, accuracy: 1e-3)
        for i in stride(from: 0, to: s.corners.count, by: 3) {      // the light sees the same side as the camera
            let (a, b, c) = (Int(s.corners[i]), Int(s.corners[i + 1]), Int(s.corners[i + 2]))
            let n = simd_cross(s.points[b] - s.points[a], s.points[c] - s.points[a])
            if simd_length(n) > 1e-6 { XCTAssertGreaterThan(simd_dot(simd_normalize(n), s.normals[a] + s.normals[b] + s.normals[c]), 0) }
        }
        XCTAssertGreaterThan(Solid.turned([[0, 0], [1, 0], [1, 1], [0, 1]]).volume, 2.9)
    }
}
