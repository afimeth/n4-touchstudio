import Foundation

/// Notes and chords as musicians write them. Equal temperament, A4 = 440 Hz = MIDI 69.
public enum Theory {
    static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
    /// Scientific pitch: the open low E is E2, the open high E is E4.
    public static func name(_ midi: Int) -> String { names[midi % 12] + "\(midi / 12 - 1)" }

    /// For the keys that are down: one note or two by name, three and more as a chord if it has a name.
    public static func label(_ midi: [Int]) -> String {
        (midi.count > 2 ? chord(midi) : nil) ?? midi.suffix(4).map(name).joined(separator: " ")
    }

    /// Intervals above the root, simple chords before richer ones.
    static let kinds: [(String, Set<Int>)] = [
        ("5", [0, 7]), ("", [0, 4, 7]), ("m", [0, 3, 7]), ("dim", [0, 3, 6]), ("aug", [0, 4, 8]), ("sus4", [0, 5, 7]), ("sus2", [0, 2, 7]),
        ("7", [0, 4, 7, 10]), ("maj7", [0, 4, 7, 11]), ("m7", [0, 3, 7, 10]), ("m(maj7)", [0, 3, 7, 11]), ("6", [0, 4, 7, 9]), ("m6", [0, 3, 7, 9]),
        ("m7♭5", [0, 3, 6, 10]), ("dim7", [0, 3, 6, 9]), ("7sus4", [0, 5, 7, 10]), ("add9", [0, 2, 4, 7]), ("m(add9)", [0, 2, 3, 7]),
        ("9", [0, 2, 4, 7, 10]), ("maj9", [0, 2, 4, 7, 11]), ("m9", [0, 2, 3, 7, 10]),
    ]
    /// The chord these notes make, with the bass after a slash if it is not the root. Nil if they have no common name.
    /// The same notes can have two names (C6 is Am7): the one whose root is in the bass wins.
    public static func chord(_ midi: [Int]) -> String? {
        guard let bass = midi.min() else { return nil }
        let notes = Set(midi.map { $0 % 12 })
        for root in [bass % 12] + notes.sorted().filter({ $0 != bass % 12 }) {
            let above = Set(notes.map { ($0 - root + 12) % 12 })
            if let k = kinds.first(where: { $0.1 == above }) { return names[root] + k.0 + (root == bass % 12 ? "" : "/" + names[bass % 12]) }
        }
        return nil
    }
}
