import Foundation
import StudioCore

// watch-judge clip.jsonl... : break the joints of real recordings on purpose and see who repairs them, and how late.
struct Rng: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return (s ^ (s >> 29)) &* 0x9E3779B97F4A7C15 } }
typealias Frame = (t: Double, hands: [HandObs])
func load(_ f: String) -> [Frame] {
    (try! String(contentsOfFile: f, encoding: .utf8)).split(separator: "\n").map { l in
        let d = try! JSONSerialization.jsonObject(with: Data(l.utf8)) as! [String: Any]
        return ((d["t"] as! NSNumber).doubleValue, (d["hands"] as! [[[NSNumber]]]).map { h in
            HandObs(p: h.map { Vec($0[0].doubleValue, $0[1].doubleValue) }, c: h.map { $0[2].doubleValue }) })
    }
}
/// What everybody has to beat: the detector as it is, a lost joint stays where it was in the hand.
final class Hold: Watcher {
    var last: [[Vec?]] = [[Vec?](repeating: nil, count: 21), [Vec?](repeating: nil, count: 21)], at = [Vec(0, 0), Vec(0, 0)]
    func reset() {}
    func watch(_ hands: [HandObs], _ t: Double) -> [HandObs] {
        var free = [0, 1]
        return hands.map { h in
            var h = h
            let ok = [5, 9, 13, 17].filter { h.c[$0] > 0.25 }
            guard !ok.isEmpty, let k = free.min(by: { (at[$0] - h.p[ok[0]]).length < (at[$1] - h.p[ok[0]]).length }) else { return h }
            free.removeAll { $0 == k }
            let m = ok.reduce(Vec(0, 0)) { $0 + h.p[$1] } * (1 / Double(ok.count)); at[k] = m
            for i in 0..<21 { if h.c[i] > 0.25 { last[k][i] = h.p[i] - m } else if let o = last[k][i] { h.p[i] = m + o; h.c[i] = 0.4 } }
            return h
        }
    }
}
func q(_ v: [Double], _ p: Double) -> Double { v.isEmpty ? .nan : v.sorted()[min(v.count - 1, Int(p * Double(v.count)))] }

let makers: [(String, () -> Watcher)] = [("hold", { Hold() }), ("motion", { MotionWatcher() }), ("shape", { ShapeWatcher() })]
final class Both: Watcher { let w = Watchers([MotionWatcher(), ShapeWatcher()]); func reset() { w.reset() }; func watch(_ h: [HandObs], _ t: Double) -> [HandObs] { w.watch(h, t) } }
let clips = CommandLine.arguments.dropFirst().map(load)
print("errors in 1/1000 picture height (a string gap is 20)")
for (name, make) in makers + [("fused", { Both() })] {
    var thumb: [Double] = [], other: [Double] = [], noise: [Double] = [], spike: [Double] = [], lag: [Double] = [], keep: [Double] = [], us: [Double] = []
    var unknown = 0, asked = 0
    for clip in clips {
        var r = Rng(s: 7)
        let sure = clip.map { $0.hands.map { $0.c.map { $0 > 0.5 } } }
        // 1 lost joints
        var broken = clip, lost: [(Int, Int, Int)] = []
        for n in stride(from: 40, to: clip.count - 8, by: 5) {
            guard let h = clip[n].hands.indices.randomElement(using: &r) else { continue }
            let i = Bool.random(using: &r) ? 4 : [0, 8, 12, 16, 20].randomElement(using: &r)!
            for m in n..<(n + Int.random(in: 1...6, using: &r)) {
                guard let g = broken[m].hands.indices.min(by: { (clip[m].hands[$0].p[9] - clip[n].hands[h].p[9]).length < (clip[m].hands[$1].p[9] - clip[n].hands[h].p[9]).length }) else { continue }
                if broken[m].hands[g].c[i] > 0 { lost.append((m, g, i)) }
                broken[m].hands[g].c[i] = 0; broken[m].hands[g].p[i] = Vec(0, 1)
            }
        }
        var w = make(), out = broken.map { f -> [HandObs] in
            let t0 = DispatchTime.now().uptimeNanoseconds; let o = w.watch(f.hands, f.t); us.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000); return o }
        for (m, g, i) in lost where sure[m][g][i] {
            asked += 1
            guard out[m][g].c[i] > 0.25 else { unknown += 1; continue }
            let e = (out[m][g].p[i] - clip[m].hands[g].p[i]).length * 1000
            if i == 4 { thumb.append(e) } else { other.append(e) }
        }
        // 2 noise and spikes
        var noisy = clip, spikes = Set<[Int]>()
        for m in clip.indices { for g in clip[m].hands.indices { for i in 0..<21 {
            let s = m > 30 && Int.random(in: 0..<100, using: &r) == 0
            func n(_ a: Double) -> Double { (0..<4).reduce(0) { x, _ in x + Double.random(in: -1...1, using: &r) } * a * 0.866 }
            if s { spikes.insert([m, g, i]); let a = Double.random(in: 0...6.28, using: &r); noisy[m].hands[g].p[i] = noisy[m].hands[g].p[i] + Vec(cos(a), sin(a)) * 0.06 }
            else { noisy[m].hands[g].p[i] = noisy[m].hands[g].p[i] + Vec(n(0.004), n(0.004)) }
        } } }
        w = make(); out = noisy.map { w.watch($0.hands, $0.t) }
        for m in 31..<clip.count { for g in clip[m].hands.indices { for i in 0..<21 where sure[m][g][i] {
            let e = (out[m][g].p[i] - clip[m].hands[g].p[i]).length * 1000
            if spikes.contains([m, g, i]) { spike.append(e) } else { noise.append(e) }
        } } }
        // 3 untouched: how far behind a fast joint, and how much of it is kept
        w = make(); out = clip.map { w.watch($0.hands, $0.t) }
        for m in 1..<clip.count { for g in clip[m].hands.indices { for i in [4, 8, 12] where sure[m][g][i] {
            guard let b = clip[m - 1].hands.min(by: { ($0.p[9] - clip[m].hands[g].p[9]).length < ($1.p[9] - clip[m].hands[g].p[9]).length }), b.c[i] > 0.5 else { continue }
            let v = clip[m].hands[g].p[i] - b.p[i], dt = clip[m].t - clip[m - 1].t
            guard v.length / dt > 0.35, v.length < 0.2 else { continue }
            let d = clip[m].hands[g].p[i] - out[m][g].p[i]
            lag.append(d.dot(v) / v.dot(v) * dt * 1000); keep.append(d.length * 1000)
        } } }
    }
    func f(_ v: [Double]) -> String { String(format: "%5.1f /%6.1f", q(v, 0.5), q(v, 0.95)) }
    print(name.padding(toLength: 7, withPad: " ", startingAt: 0), "| lost thumb", f(thumb), "| lost other", f(other), String(format: "| no answer %2d%%", 100 * unknown / max(1, asked)),
          "| noise", f(noise), "| spike", f(spike), "| lag ms", f(lag), "| fast error", f(keep), "| us", f(us))
}
// 4 nothing may crash it
var r = Rng(s: 3)
for (_, make) in makers + [("fused", { Both() })] {
    let w = make(); var t = 0.0
    for _ in 0..<20000 {
        t += [0, -0.5, 0.016, 0.04, 3].randomElement(using: &r)!
        let hands = (0..<Int.random(in: 0...2, using: &r)).map { _ in HandObs(p: (0..<21).map { _ in Bool.random(using: &r) ? Vec(0, 1) : Vec(.random(in: 0...1.4, using: &r), .random(in: 0...1, using: &r)) }, c: (0..<21).map { _ in [0, 0.1, 0.3, 0.9].randomElement(using: &r)! }) }
        let o = w.watch(hands, t)
        precondition(o.count == hands.count && o.allSatisfy { h in h.p.count == 21 && h.c.count == 21 && h.p.allSatisfy { $0.x.isFinite && $0.y.isFinite } && h.c.allSatisfy(\.isFinite) })
    }
}
print("no crash, no NaN")
