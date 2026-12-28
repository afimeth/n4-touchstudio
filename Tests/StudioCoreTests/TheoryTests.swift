import XCTest
@testable import StudioCore

final class TheoryTests: XCTestCase {
    /// Chord charts are written from the low E: nil is a string that is not played.
    func name(_ f: [Int?]) -> String? { Theory.chord(zip(Synth.tuning, f).compactMap { t, f in f.map { t + $0 } }) }

    func testOpenStringsAndTwelfthFret() {
        XCTAssertEqual(Synth.tuning.map(Theory.name), ["E2", "A2", "D3", "G3", "B3", "E4"])
        XCTAssertEqual(Synth.tuning.map { Theory.name($0 + 12) }, ["E3", "A3", "D4", "G4", "B4", "E5"])
        XCTAssertEqual(Theory.name(69), "A4"); XCTAssertEqual(Theory.name(60), "C4")
    }
    func testFifthFretTunesTheNextString() {
        for (s, f) in [5, 5, 5, 4, 5].enumerated() { XCTAssertEqual(Synth.tuning[s] + f, Synth.tuning[s + 1]) }
    }
    func testChordCharts() {
        let charts: [(String, [Int?])] = [
            ("E", [0, 2, 2, 1, 0, 0]), ("Em", [0, 2, 2, 0, 0, 0]), ("A", [nil, 0, 2, 2, 2, 0]), ("Am", [nil, 0, 2, 2, 1, 0]),
            ("D", [nil, nil, 0, 2, 3, 2]), ("Dm", [nil, nil, 0, 2, 3, 1]), ("C", [nil, 3, 2, 0, 1, 0]), ("G", [3, 2, 0, 0, 0, 3]),
            ("F", [1, 3, 3, 2, 1, 1]), ("Bm", [nil, 2, 4, 4, 3, 2]), ("E7", [0, 2, 0, 1, 0, 0]), ("Am7", [nil, 0, 2, 0, 1, 0]),
            ("Cmaj7", [nil, 3, 2, 0, 0, 0]), ("Dsus4", [nil, nil, 0, 2, 3, 3]), ("E5", [0, 2, 2, nil, nil, nil]), ("C/G", [3, 3, 2, 0, 1, 0]), ("D/F♯", [2, 0, 0, 2, 3, 2])]
        for (n, f) in charts { XCTAssertEqual(name(f), n) }
        XCTAssertNil(name([0, 1, 2, 3, 4, 5]))
    }
    func testNeckChordsHaveTheirNames() {
        for c in Chord.neck {
            XCTAssertEqual(name(c.frets(drive: false).map { $0 }), c.name.replacingOccurrences(of: "′", with: ""))
            XCTAssertEqual(name(c.frets(drive: true).map { $0 }), c.power.replacingOccurrences(of: "′", with: ""))
        }
    }
    /// The sounding pitch itself, not only its name: every string, open and at frets 1, 5 and 12.
    func testSynthIsInTune() {
        for (s, open) in Synth.tuning.enumerated() { for f in [0, 1, 5, 12] {
            let y = Synth(sampleRate: 48000), n = 48000
            y.setDrive(false)
            y.fret(string: s, f); 
            var l = [Float](repeating: 0, count: n), r = l
            func render() { l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in y.render(n, a.baseAddress!, b.baseAddress!) } } }
            render()                                              // the pitch settles
            y.pluck(string: s, velocity: 0.5, delay: 0); render()
            let hz = 440 * pow(2, Double(open + f - 69) / 12), x = l[12000..<44000].map(Double.init)
            func power(_ hz: Double) -> Double {
                var a = 0.0, b = 0.0
                for (i, v) in x.enumerated() {
                    let w = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(x.count)), p = 2 * .pi * hz * Double(i) / 48000
                    a += v * w * cos(p); b += v * w * sin(p)
                }
                return a * a + b * b
            }
            let best = stride(from: -30.0, through: 30, by: 2).max { power(hz * pow(2, $0 / 1200)) < power(hz * pow(2, $1 / 1200)) }!
            XCTAssertLessThanOrEqual(abs(best), 6, "string \(6 - s) fret \(f): \(best) cents")
        } }
    }
}
