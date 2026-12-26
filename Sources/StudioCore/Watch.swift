import Foundation

/// A watcher looks at the detector's hands over time and gives back what it believes the hands really are:
/// noise removed, wrong joints corrected, missing joints filled in. It may never be late: a fast finger
/// must come out in the same frame. Same order and number of hands as it was given.
public protocol Watcher: AnyObject {
    /// `hands` have 21 joints in MediaPipe order (0 wrist, 1-4 thumb, 5-8 index, 9-12 middle, 13-16 ring, 17-20 little),
    /// in picture heights, x right, y down, with the detector's confidence 0...1. `t` in seconds, 24 to 60 times a second.
    /// `result.c` is the watcher's own confidence in the joint it returns; 0 = it does not know.
    func watch(_ hands: [HandObs], _ t: Double) -> [HandObs]
    func reset()
}

/// The detector and its watchers together. The detector is never late, so a joint it sees well stays as it is, a little
/// calmer. A joint it does not see comes from the watchers, and one that both contradict in the same way is replaced.
public final class Watchers {
    private let all: [Watcher]
    let enough = 12, calm = 0.006, agree = 0.014, wrong = 0.030
    public private(set) var filled = 0, corrected = 0

    public init(_ all: [Watcher]) { self.all = all }
    public func reset() { all.forEach { $0.reset() }; filled = 0; corrected = 0 }

    public func watch(_ hands: [HandObs], _ t: Double) -> [HandObs] {
        let seen = all.map { $0.watch(hands, t) }.filter { $0.count == hands.count }
        guard !seen.isEmpty else { return hands }
        return hands.indices.map { n in
            var h = hands[n]
            // A hand blurred by a fast stroke shows a few loose joints: a whole hand made out of those plays wrong notes.
            guard h.goodCount >= enough else { return h }
            for i in 0..<21 {
                let w = seen.compactMap { s -> (p: Vec, c: Double)? in
                    let (p, c) = (s[n].p[i], s[n].c[i])
                    return c > HandObs.good && p.x.isFinite && p.y.isFinite ? (p, min(1, c)) : nil
                }
                guard let best = w.max(by: { $0.c < $1.c }) else { continue }
                let sum = w.reduce(0) { $0 + $1.c }, mean = w.reduce(Vec(0, 0)) { $0 + $1.p * ($1.c / sum) }
                let together = w.count > 1 && w.allSatisfy { ($0.p - mean).length < agree / 2 }
                if h.ok(i) {
                    let off = (h.p[i] - mean).length
                    if off < calm { h.p[i] = h.p[i] * 0.5 + mean * 0.5 }
                    else if together && off > wrong { h.p[i] = mean; h.c[i] = min(h.c[i], 0.5); corrected += 1 }
                } else {
                    // Good enough to place the hand, never sure enough to play a note by itself.
                    h.p[i] = together ? mean : best.p
                    h.c[i] = together ? min(0.5, best.c) : min(0.35, best.c)
                    filled += 1
                }
            }
            return h
        }
    }
}
