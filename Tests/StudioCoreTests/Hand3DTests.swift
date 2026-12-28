import XCTest
@testable import StudioCore

final class Hand3DTests: XCTestCase {
    let aspect = 4.0 / 3

    /// A hand in the room, 0.5 m away, with the fingers bent by `bend`.
    func hand(_ bend: Double, at: Vec3 = Vec3(0.05, 0.08, 0.5)) -> [Vec3] {
        var j = [at]
        for f in 0..<5 {
            let side = Double(f - 2) * 0.35, long = [0.04, 0.09, 0.09, 0.085, 0.08][f]
            var p = at + Vec3(sin(side), -cos(side), -0.1) * long, a = 0.2
            j.append(p)
            for l in [0.035, 0.027, 0.022] {
                a += bend
                p = p + Vec3(sin(side) * cos(a), -cos(side) * cos(a), -sin(a)) * l
                j.append(p)
            }
        }
        return j
    }
    /// What the model would say about it: every bone a little wrong, like the real one.
    func look(_ j: [Vec3], wrong: (Int) -> Double = { _ in 0 }) -> HandLook {
        var s = j
        for i in 1..<21 { s[i] = s[Bones.parent[i]] + (j[i] - j[Bones.parent[i]]) * (1 + wrong(i)) }
        let m = s.reduce(Vec3(0, 0, 0), +) * (1 / 21)
        return HandLook(picture: j.map { Hand3D.picture($0, aspect) }, shape: s.map { $0 - m })
    }

    func testFindsTheHand() {
        let s = Hand3D(), j = hand(0.4)
        var b = Bones()
        let r = s.solve(look(j), &b, aspect: aspect, 0)
        for i in 0..<21 { XCTAssertLessThan((r[i] - j[i]).length, 0.002, "joint \(i)") }
    }

    func testBonesKeepTheirLengthAndTipsStayInThePicture() {
        let s = Hand3D()
        var b = Bones(), first: [Double]?, seed: UInt64 = 5
        func noise() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 40) / Double(1 << 24) - 0.5 }
        for n in 0..<900 {
            let j = hand(0.4 + 0.3 * sin(Double(n) / 20)), t = Double(n) / 60
            let l = look(j) { _ in noise() * 0.2 }
            let r = s.solve(l, &b, aspect: aspect, t)
            guard n > 700 else { continue }
            XCTAssertTrue(b.measured)
            let now = Bones.lengths(r)
            if let first { for (x, y) in zip(first, now) { XCTAssertEqual(x, y, accuracy: 1e-6) } }
            first = first ?? now
            for i in [4, 8, 12, 16, 20] {
                XCTAssertLessThan((Hand3D.picture(r[i], aspect) - l.picture[i]).length, 0.012)
                XCTAssertLessThan(abs((r[i].z - r[0].z) - (j[i].z - j[0].z)), 0.02)
            }
        }
        for (x, y) in zip(b.length!, Bones.lengths(hand(0.4))) { XCTAssertEqual(x, y, accuracy: y * 0.05) }
    }

    func testMeasuredBonesAreKept() throws {
        var b = Bones()
        for _ in 0..<600 { b.learn(look(hand(0.3)).shape) }
        XCTAssertTrue(b.measured)
        let again = try JSONDecoder().decode(Bones.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(again, b)
        XCTAssertTrue(again.measured)
    }

    func testBadPictureGivesNoNumbersOutOfRange() {
        let s = Hand3D()
        var b = Bones()
        let flat = HandLook(picture: Array(repeating: Vec(0.5, 0.5), count: 21), shape: look(hand(0.4)).shape)
        XCTAssertTrue(s.solve(flat, &b, aspect: aspect, 0).allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }
}
