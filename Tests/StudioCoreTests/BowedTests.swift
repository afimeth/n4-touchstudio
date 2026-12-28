import XCTest
@testable import StudioCore

final class BowedTests: XCTestCase {
    /// Seconds of one string under the bow, after the first `skip`.
    static func play(_ s: Int, _ midi: Double, speed: Double, seconds: Double = 0.55, skip: Double = 0.3) -> [Double] {
        let b = Bowed(48000)
        b.pitch(s, midi); b.bow(s, 1); b.bow(speed: speed)
        return (0..<Int(seconds * 48000)).map { _ in Double(b.next()) }.suffix(Int((seconds - skip) * 48000))
    }
    static func power(_ x: [Double], _ hz: Double) -> Double {
        var a = 0.0, b = 0.0
        for (i, v) in x.enumerated() { let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(x.count)), p = 2 * .pi * hz * Double(i) / 48000; a += v * w * cos(p); b += v * w * sin(p) }
        return a * a + b * b
    }
    static func rms(_ x: [Double]) -> Double { (x.reduce(0) { $0 + $1 * $1 } / Double(max(1, x.count))).squareRoot() }
    /// Cents away from the wanted pitch, by the first three partials together.
    static func off(_ x: [Double], _ midi: Double) -> Double {
        let hz = 440 * pow(2, (midi - 69) / 12)
        func fit(_ c: Double) -> Double { (1...3).reduce(0) { $0 + power(x, hz * Double($1) * pow(2, c / 1200)) } }
        return stride(from: -30.0, through: 30, by: 3).max { fit($0) < fit($1) }!
    }

    func testEveryStringSpeaksInTuneAtEveryBowSpeed() {
        let all = (0..<4).flatMap { s in [0.0, 2, 5, 7, 12].flatMap { f in [0.08, 0.3, 0.9].map { (s, Double(Bowed.tuning[s]) + f, $0) } } }
        var lines = [String](repeating: "", count: all.count), bad = [Bool](repeating: false, count: all.count)
        lines.withUnsafeMutableBufferPointer { l in bad.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let l = l, b = b
            DispatchQueue.concurrentPerform(iterations: all.count) { i in
                let (s, m, v) = all[i], x = Self.play(s, m, speed: v), hz = 440 * pow(2, (m - 69) / 12)
                let c = Self.off(x, m), half = Self.power(x, hz / 2) / Self.power(x, hz), loud = Self.rms(x), even = Self.rms(Array(x.suffix(4800))) / loud
                l[i] = String(format: "string %d midi %.0f bow %.2f: %+.0f cents, loud %.3f, even %.2f, octave below %.4f", s, m, v, c, loud, even, half)
                b[i] = abs(c) > 9 || loud < 0.01 || even < 0.7 || even > 1.4 || half > 0.05
            }
        } }
        for i in all.indices { if bad[i] { XCTFail(lines[i]) } else { print(lines[i]) } }
    }
    func testFasterIsLouderAndNoBowIsSilence() {
        for s in 0..<4 {
            let m = Double(Bowed.tuning[s] + 2), a = Self.rms(Self.play(s, m, speed: 0.1)), b = Self.rms(Self.play(s, m, speed: 0.8))
            XCTAssertGreaterThan(b, 1.7 * a, "string \(s): \(a) \(b)")
            XCTAssertLessThan(Self.rms(Self.play(s, m, speed: 0)), 1e-4)
        }
    }
    func testUpBowSoundsLikeDownBow() {
        for s in 0..<4 {
            let m = Double(Bowed.tuning[s] + 4), a = Self.rms(Self.play(s, m, speed: 0.4)), b = Self.rms(Self.play(s, m, speed: -0.4))
            XCTAssertEqual(a, b, accuracy: 0.25 * a)
        }
    }
    func testStringDiesAwayWithoutTheBow() {
        let b = Bowed(48000)
        b.bow(2, 1); b.bow(speed: 0.5)
        let on = Self.rms((0..<24000).map { _ in Double(b.next()) }.suffix(8000))
        b.bow(2, 0); b.bow(speed: 0)
        _ = (0..<48000).map { _ in b.next() }
        XCTAssertLessThan(Self.rms((0..<4800).map { _ in Double(b.next()) }), 0.02 * on)
    }
}
