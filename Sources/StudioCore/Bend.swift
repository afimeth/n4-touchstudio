import Foundation

/// How much higher a string sounds when it is pushed sideways over its fret. Worked out from a real guitar: 648 mm scale,
/// a 10-46 set of steel strings and its tensions. The string gets longer, so tighter: the pitch goes with the square of the
/// way. Over the 12th fret a whole tone takes the G string a little more than one string gap, the high E almost two.
public enum Bend {
    static let scale = 648.0
    /// What stretches is the plain string or the core of a wound one, mm; the tension at rest is in newtons. Low E first.
    static let core = [0.457, 0.381, 0.356, 0.4318, 0.3302, 0.254], pull = [77.8, 86.8, 81.9, 73.9, 68.5, 72.1]
    public static let most = 3.0                       // semitones; then a real one breaks or leaves the neck

    /// Towards the middle of the neck, as players do it: the outer strings would slip off the other way. +1 is towards the high E.
    public static func way(_ string: Int) -> Double { string < 3 ? 1 : -1 }

    /// `gaps`: how far it is pushed, in distances between two strings at that fret.
    public static func semitones(string: Int, fret: Int, gaps: Double) -> Double {
        guard gaps > 0, fret > 0 else { return 0 }
        let b = scale * pow(2, -Double(fret) / 12), a = scale - b      // nut to fret, fret to bridge
        let d = gaps * (7.1 + 3.4 * a / scale)                         // 7.1 mm between strings at the nut, 10.5 at the bridge
        let longer = hypot(a, d) + hypot(b, d) - scale
        let stiff = 200_000 * .pi / 4 * core[string] * core[string]    // steel: 200 000 N/mm²
        return min(most, max(0, 6 * log2(1 + stiff * longer / scale / pull[string]) + 12 * log2(b / hypot(b, d))))
    }

    /// As tablature writes it, in whole tones.
    public static func name(_ semitones: Double) -> String? {
        let q = Int((semitones * 2).rounded())                         // quarter tones
        guard q > 0 else { return nil }
        let part = ["", "¼", "½", "¾"][q % 4]
        return "↑" + (q >= 4 ? "\(q / 4)" : "") + part
    }
}
