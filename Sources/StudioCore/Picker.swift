import Foundation

/// Which strings the picking hand sounds, when it plays string by string. The tip of the index finger is what touches
/// them; held against the thumb, as with a pick, both tips are in the same place.
/// A camera cannot see the finger lifted off the strings on its way to another one. The speed tells: a fast stroke
/// sounds every string it crosses, a slow way only the string where the finger comes to rest.
struct Picker {
    let strum = 0.4, still = 0.08, rest = 0.07, away = 0.7, again = 1.0, lost = 0.25, reach = 0.75
    private var at: Double?, lastT = 0.0, slowT: Double?, sounded: Double?, peak = 0.0
    private var heading = 0.0, fast = false, early: [(string: Int, t: Double)] = []

    /// `s` is the string under the fingertip, with fractions; `speed` limits are in player units a second.
    mutating func watch(_ s: Double, _ t: Double) -> [GuitarEvent] {
        guard let was = at, t - lastT <= lost else { at = s; lastT = t; slowT = nil; peak = 0; fast = false; early = []; return [] }
        let took = max(0.001, t - lastT), now = was + (s - was) * (1 - exp(-took / 0.015))
        let speed = abs(now - was) / took * GuitarEngine.spacing
        at = now; lastT = t; peak = max(speed, peak * exp(-took / 0.15))
        var out: [GuitarEvent] = []
        // A stroke starts and ends slowly: once it was fast, what it crossed just before counts, and what is still to come.
        let way = now > was ? 1.0 : -1.0
        if way != heading { heading = way; early = []; fast = false }
        if speed > strum { fast = true } else if speed < still { fast = false; early = [] }
        early.removeAll { t - $0.t > 0.10 }
        let between: [Int] = (0..<6).filter { i in
            let line = Double(i)
            return (line > was) != (line > now)
        }
        let crossed: [Int] = way > 0 ? between : between.reversed()
        let loud = min(1, 0.35 + 0.65 * (max(speed, strum) / 2).squareRoot())
        if fast {
            for e in early { out.append(.pluck(string: e.string, velocity: loud, delay: 0)) }
            early = []
            for i in crossed { out.append(.pluck(string: i, velocity: loud, delay: (Double(i) - was) / (now - was) * min(took, 0.030))) }
            if !out.isEmpty { sounded = now }
        } else { early += crossed.map { ($0, t) } }
        // Free for the next string a little sooner than for the same one, or a slow arrival would sound it twice.
        let string = min(5, max(0, Int(now.rounded())))
        let free = sounded.map { abs(now - $0) > (Int($0.rounded()) == string || !(0...5).contains($0.rounded()) ? again : away) } ?? true
        if let from = sounded, abs(now - from) > again { sounded = nil }
        if speed < still { slowT = slowT ?? t } else { slowT = nil }
        if let slow = slowT, free, t - slow >= rest, now > -reach, now < 5 + reach {
            out.append(.pluck(string: string, velocity: min(0.9, 0.45 + 0.65 * (peak / 2).squareRoot()), delay: 0))
            sounded = now; peak = 0
        }
        return out
    }
}
