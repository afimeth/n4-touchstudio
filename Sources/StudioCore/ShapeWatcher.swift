import Foundation

public final class ShapeWatcher: Watcher {
    private static let bones = [(0,1),(1,2),(2,3),(3,4),(0,5),(5,6),(6,7),(7,8),(0,9),(9,10),(10,11),(11,12),(0,13),(13,14),(14,15),(15,16),(0,17),(17,18),(18,19),(19,20)]
    private static let prior: [Double] = [0.46,0.37,0.42,0.35, 1.00,0.56,0.35,0.28, 0.95,0.63,0.40,0.29, 0.84,0.59,0.37,0.28, 0.80,0.48,0.27,0.24]
    private static let palm = [0, 1, 5, 9, 13, 17]
    private static let palmSet: Set<Int> = [0, 1, 5, 9, 13, 17]
    private static let par = [-1,0,1,2,3, 0,5,6,7, 0,9,10,11, 0,13,14,15, 0,17,18,19]
    private static let child = [-1,2,3,4,-1, 6,7,8,-1, 10,11,12,-1, 14,15,16,-1, 18,19,20,-1]
    private static let tips = [4, 8, 12, 16, 20], mids = [2,3, 6,7, 10,11, 14,15, 18,19]
    private static let fwd = [2,3,4, 6,7,8, 10,11,12, 14,15,16, 18,19,20]
    private static let clampIdx = [1,2,3,4, 6,7,8, 10,11,12, 14,15,16, 18,19,20]
    private static let chords = [(0,5,1.0),(0,9,1.05),(0,13,1.15),(0,17,1.25),(5,17,1.5)]
    private static let subChords = [(5,9,3.1),(9,13,3.5),(13,17,3.3)]
    private static let wristKn = [(5,4),(9,8),(13,12),(17,16)]

    private struct Aff {
        var a, b, c, d, tx, ty: Double
        func apply(_ p: Vec) -> Vec { Vec(a * p.x + b * p.y + tx, c * p.x + d * p.y + ty) }
        func vec(_ v: Vec) -> Vec { Vec(a * v.x + b * v.y, c * v.x + d * v.y) }
        func singular() -> (Double, Double) {
            let s1 = a*a + b*b + c*c + d*d, disc = sqrt(max(0.0, s1*s1 - 4.0*pow(a*d - b*c, 2)))
            return (sqrt(max(0.0, 0.5*(s1 + disc))), sqrt(max(0.0, 0.5*(s1 - disc))))
        }
    }

    private final class Slot {
        var center = Vec(0.5, 0.5), lastT: Double?, seen = false, scale = 0.16
        var boneMax = ShapeWatcher.prior, boneN = [Int](repeating: 0, count: 20)
        var lastP = [Vec?](repeating: nil, count: 21), age = [Int](repeating: 99, count: 21)
        var rejStreak = [Int](repeating: 0, count: 21), mid = [Vec?](repeating: nil, count: 21)
        var br = [Vec?](repeating: nil, count: 21), brLen = [Double?](repeating: nil, count: 21)
        var lastPalm = [Vec?](repeating: nil, count: 6), palmVec = [Vec?](repeating: nil, count: 21)

        func process(_ hand: HandObs, _ t: Double) -> HandObs {
            let H = ShapeWatcher.self
            if let lt = lastT, t - lt > 1.0 { for i in 0..<21 { age[i] = max(age[i], 4); rejStreak[i] = 0 } }
            let p = hand.p, c = hand.c.map { $0.isFinite ? min(1.0, max(0.0, $0)) : 0.0 }
            var ok = [Bool](repeating: false, count: 21), rej = [Bool](repeating: false, count: 21)
            for i in 0..<21 {
                age[i] = min(99, age[i] + 1); let v = p[i]
                ok[i] = c[i] > HandObs.good && v.x.isFinite && v.y.isFinite && v.x > -0.5 && v.x < 2.5 && v.y > -0.5 && v.y < 1.5
            }
            let sc0 = H.palmScale(p, ok)
            var sc = (sc0 == nil || (seen && (sc0 ?? 0.0) > 1.7 * scale)) ? scale : (sc0 ?? scale)
            var sf = H.clamp(sc / 0.16, 0.70, 1.30)

            // Reject up to 2 palm spikes via IRLS similarity + leave-one-out check.
            for _ in 0..<2 {
                let idx = (0..<6).filter { ok[H.palm[$0]] && lastPalm[$0] != nil }; if idx.count < 4 { break }
                let src = idx.compactMap { lastPalm[$0] }, dst = idx.map { p[H.palm[$0]] }
                var ws = idx.map { c[H.palm[$0]] }, mRob: Aff?
                for _ in 0..<3 {
                    guard let m = H.fitSim(src, dst, ws) else { mRob = nil; break }
                    mRob = m; let th = max(0.010, 0.07 * sc)
                    ws = (0..<idx.count).map { i in let r = (m.apply(src[i]) - dst[i]).length; return c[H.palm[idx[i]]] * (r < th ? 1.0 : (th * th) / (r * r)) }
                }
                guard let m = mRob else { break }
                var worstK: Int?, worstR = 0.0
                for i in 0..<idx.count { let r = (m.apply(src[i]) - dst[i]).length; if r > worstR { worstR = r; worstK = idx[i] } }
                let thP = 0.030 * sf
                guard let wk = worstK, worstR > thP, let lpW = lastPalm[wk] else { break }
                let j = H.palm[wk], rem = idx.filter { $0 != wk }
                let rS = rem.compactMap { lastPalm[$0] }, rD = rem.map { p[H.palm[$0]] }, rW = rem.map { c[H.palm[$0]] }
                if let ms = H.fitSim(rS, rD, rW), (0.45...2.2).contains(ms.singular().0) {
                    var rChk = (ms.apply(lpW) - p[j]).length
                    if rem.count >= 4 {
                        let (ma, cond) = H.fitAff(rS, rD, rW, ms, 0.12), (s1, s2) = ma.singular()
                        if (0.45...2.2).contains(s1) && s1 / max(s2, 1e-6) < 4.5 && cond >= 0.08 { rChk = min(rChk, (ma.apply(lpW) - p[j]).length) }
                    }
                    if rChk > thP && (rejStreak[j] < 1 || rChk > 1.8 * thP) { ok[j] = false; rej[j] = true; continue }
                }
                break
            }
            if let sc2 = H.palmScale(p, ok), sc2 > 0.03 && sc2 < 0.65 {
                scale = !seen ? sc2 : (sc2 > 0.65 * scale && sc2 < 1.55 * scale ? 0.82 * scale + 0.18 * sc2 : (sc2 < 0.65 * scale ? 0.94 * scale + 0.06 * sc2 : scale))
                sc = scale; sf = H.clamp(sc / 0.16, 0.70, 1.30)
            }
            // Regularized affine pose fit to palm plane; similarity fallback when tilted/sparse.
            let pGood = (0..<6).filter { ok[H.palm[$0]] && lastPalm[$0] != nil }
            var mRec: Aff?
            if pGood.count >= 3 {
                let src = pGood.compactMap { lastPalm[$0] }, dst = pGood.map { p[H.palm[$0]] }, ws = pGood.map { c[H.palm[$0]] }
                if let ms = H.fitSim(src, dst, ws), (0.45...2.2).contains(ms.singular().0) {
                    if pGood.count >= 4 {
                        let (ma, cond) = H.fitAff(src, dst, ws, ms, 0.12), (s1, s2) = ma.singular()
                        mRec = ((0.45...2.2).contains(s1) && s1 / max(s2, 1e-6) < 4.5 && cond >= 0.06) ? ma : ms
                    } else { mRec = ms }
                }
            }
            // Reject bones exceeding learned max (projection only shortens).
            for j in 1..<21 where !H.palmSet.contains(j) && ok[j] {
                let pr = H.par[j], ch = H.child[j], ml = boneMax[j - 1] * sc
                if ok[pr] && (p[j] - p[pr]).length > 1.24 * ml + 0.010 {
                    if ch >= 0 && ok[ch] {
                        let mc = boneMax[ch - 1] * sc
                        if (p[ch] - p[pr]).length <= 1.22 * (ml + mc) + 0.014 || (p[j] - p[ch]).length > 1.24 * mc + 0.010 { ok[j] = false; rej[j] = true }
                    } else { ok[j] = false; rej[j] = true }
                } else if !ok[pr] && ch >= 0 && ok[ch] && (p[j] - p[ch]).length > 1.24 * boneMax[ch - 1] * sc + 0.010 { ok[j] = false; rej[j] = true }
            }
            // Check tips before mid joints so a tip spike never blames its DIP.
            for j in H.tips where ok[j] {
                let pr = H.par[j], gp = H.par[pr]; guard ok[pr], gp >= 0, ok[gp], let loc = br[j] else { continue }
                let ax = p[pr] - p[gp], th = (c[j] < 0.55 ? 0.028 : 0.036) * sf
                if ax.length > 0.08 * sc { let r = (p[j] - H.fromLoc(p[pr], ax, loc)).length; if r > th && (rejStreak[j] < 1 || r > 1.7 * th) { ok[j] = false; rej[j] = true } }
            }
            for j in H.mids where ok[j] {
                let pr = H.par[j], ch = H.child[j]
                if ok[pr] && ok[ch], let loc = mid[j], (p[ch] - p[pr]).length > 0.010 {
                    let r = (p[j] - H.fromLoc(p[pr], p[ch] - p[pr], loc)).length, th = 0.032 * sf
                    if r > th && (rejStreak[j] < 1 || r > 1.7 * th) && (p[ch] - p[pr]).length <= (boneMax[j - 1] + boneMax[ch - 1]) * sc * 1.25 + 0.015 { ok[j] = false; rej[j] = true }
                } else if !ok[ch] && ok[pr] && H.par[pr] >= 0 && ok[H.par[pr]], let loc = br[j], (p[pr] - p[H.par[pr]]).length > 0.08 * sc {
                    if (p[j] - H.fromLoc(p[pr], p[pr] - p[H.par[pr]], loc)).length > 0.038 * sf && rejStreak[j] < 1 { ok[j] = false; rej[j] = true }
                }
            }
            for j in 0..<21 { rejStreak[j] = rej[j] ? rejStreak[j] + 1 : 0 }

            var outP = p, outC = c, reb = [Bool](repeating: false, count: 21)
            for k in 0..<6 where !ok[H.palm[k]] {
                let j = H.palm[k]
                if let m = mRec, let lp = lastPalm[k] {
                    var cand = m.apply(lp)
                    if j == 0 { for (nk, bi) in H.wristKn where ok[nk] { let dv = cand - outP[nk], dl = dv.length, ml = boneMax[bi] * sc * 1.08; if dl > ml && dl > 1e-6 { cand = outP[nk] + dv * (ml / dl) } } }
                    outP[j] = cand; reb[j] = true; outC[j] = max(0.15, (0.45 + 0.05 * Double(min(5, pGood.count))) * pow(0.92, Double(min(8, age[j]))))
                } else if !pGood.isEmpty, let lp = lastPalm[k] {
                    let d = pGood.reduce(Vec(0, 0)) { acc, m in lastPalm[m].map { acc + (p[H.palm[m]] - $0) } ?? acc }
                    outP[j] = lp + d * (1.0 / Double(pGood.count)); outC[j] = 0.25; reb[j] = true
                } else if let prev = lastP[j] { outP[j] = prev; outC[j] = 0.10 } else { outC[j] = 0.0 }
            }
            for j in H.mids where !ok[j] {
                let pr = H.par[j], ch = H.child[j]
                if (ok[pr] || reb[pr]) && (ok[ch] || reb[ch]), let loc = mid[j], (outP[ch] - outP[pr]).length > 0.004 {
                    outP[j] = H.fromLoc(outP[pr], outP[ch] - outP[pr], loc); reb[j] = true
                    outC[j] = max(0.20, 0.72 * ((reb[pr] || reb[ch]) ? 0.78 : 1.0) * pow(0.93, Double(min(8, age[j]))))
                }
            }
            for j in H.fwd where !ok[j] && !reb[j] {
                let pr = H.par[j], gp = H.par[pr]; var pred: Vec?, conf = 0.0
                if (ok[pr] || reb[pr]) && gp >= 0 && (ok[gp] || reb[gp]), let loc = br[j] {
                    let ax = outP[pr] - outP[gp], lu = ax.length
                    if lu > 0.08 * sc {
                        var cand = H.fromLoc(outP[pr], ax, loc), dv = cand - outP[pr], dl = dv.length, ml = boneMax[j - 1] * sc * 1.05
                        if dl > ml && dl > 1e-6 { cand = outP[pr] + dv * (ml / dl) }
                        if j == 4 && lu < 0.20 * sc, let m = mRec, let pv = palmVec[4] {
                            let wt = H.clamp((lu - 0.08 * sc) / (0.12 * sc), 0.2, 1.0)
                            cand = cand * wt + (outP[pr] + m.vec(pv)) * (1.0 - wt)
                        }
                        pred = cand; conf = (j == 4 ? 0.50 : 0.56) * (lu < 0.16 * sc ? 0.85 : 1.0) * ((reb[pr] || reb[gp]) ? 0.78 : 1.0)
                    } else if let bl = brLen[j], lu > 1e-4 { pred = outP[pr] + ax * ((bl * sc) / lu); conf = 0.35 }
                }
                if pred == nil && (ok[pr] || reb[pr]), let m = mRec, let pv = palmVec[j] { pred = outP[pr] + m.vec(pv); conf = j == 4 ? 0.34 : 0.38 }
                if let q = pred { outP[j] = q; outC[j] = max(0.12, conf * pow(0.92, Double(min(8, age[j])))); reb[j] = true }
                else if let prev = lastP[j] { outP[j] = prev; outC[j] = 0.08 } else { outC[j] = 0.0 }
            }
            for j in H.clampIdx where ok[j] && ok[H.par[j]] {
                let pr = H.par[j], ml = boneMax[j - 1] * sc * 1.06, dv = outP[j] - outP[pr], dl = dv.length
                if dl > ml && dl > 1e-6 && c[j] <= c[pr] + 0.15 { outP[j] = outP[pr] + dv * (ml / dl) }
            }
            // Learn strictly from un-rebuilt valid observations.
            for (bi, (a, b)) in H.bones.enumerated() where ok[a] && ok[b] && c[a] > 0.40 && c[b] > 0.40 {
                let r = (p[a] - p[b]).length / sc, pr0 = H.prior[bi]
                if r > 0.15 * pr0 && r < 1.6 * pr0 {
                    boneN[bi] += 1
                    boneMax[bi] = boneN[bi] <= 5 ? (boneN[bi] == 1 ? max(0.75 * pr0, r) : max(boneMax[bi], r))
                        : (r > boneMax[bi] ? boneMax[bi] + min(0.03, 0.12 * (r - boneMax[bi])) : boneMax[bi] - 0.002 * (boneMax[bi] - r))
                }
            }
            for k in 0..<6 where ok[H.palm[k]] { lastPalm[k] = p[H.palm[k]] }
            for j in 1..<21 where ok[j] {
                let pr = H.par[j], gp = H.par[pr], ch = H.child[j]
                if ok[pr] {
                    let dv = p[j] - p[pr]
                    if dv.length < 1.5 * boneMax[j - 1] * sc { palmVec[j] = palmVec[j].map { $0 * 0.65 + dv * 0.35 } ?? dv }
                    if gp >= 0 && ok[gp], (p[pr] - p[gp]).length > 0.08 * sc, let loc = H.toLoc(p[pr], p[pr] - p[gp], p[j]), loc.length < 2.2 {
                        br[j] = br[j].map { $0 * 0.65 + loc * 0.35 } ?? loc
                        let rl = dv.length / sc; if rl < 1.5 * boneMax[j - 1] { brLen[j] = brLen[j].map { $0 * 0.7 + rl * 0.3 } ?? rl }
                    }
                    if ch >= 0 && ok[ch], (p[ch] - p[pr]).length > 0.01, let loc = H.toLoc(p[pr], p[ch] - p[pr], p[j]), abs(loc.x) < 1.5 && abs(loc.y) < 1.0 {
                        mid[j] = mid[j].map { $0 * 0.7 + loc * 0.3 } ?? loc
                    }
                }
                lastP[j] = p[j]; age[j] = 0
            }
            if ok[0] { lastP[0] = p[0]; age[0] = 0 }
            var sum = Vec(0, 0), cnt = 0
            for i in 0..<21 where ok[i] { sum = sum + outP[i]; cnt += 1 }
            if cnt > 0 { center = sum * (1.0 / Double(cnt)) }
            lastT = t; seen = true
            return HandObs(p: outP, c: outC.map { min(1.0, max(0.0, $0)) })
        }
    }

    private var slots = [Slot(), Slot()]
    public init() {}
    public func reset() { slots = [Slot(), Slot()] }

    public func watch(_ hands: [HandObs], _ t: Double) -> [HandObs] {
        var out = hands
        let safeT = t.isFinite ? t : 0.0, valid = hands.indices.filter { hands[$0].p.count >= 21 && hands[$0].c.count >= 21 }
        if valid.isEmpty { return out }
        let cs = valid.map { i -> Vec in let g = hands[i].center; return (g.x.isFinite && g.y.isFinite) ? g : Vec(0.5, 0.5) }
        let assign: [Int]
        if valid.count >= 2 {
            assign = (slots[0].seen && slots[1].seen)
                ? ((cs[0] - slots[0].center).length + (cs[1] - slots[1].center).length <= (cs[1] - slots[0].center).length + (cs[0] - slots[1].center).length ? [0, 1] : [1, 0])
                : (cs[0].x <= cs[1].x ? [0, 1] : [1, 0])
        } else { assign = (slots[0].seen && slots[1].seen && (cs[0] - slots[1].center).length < (cs[0] - slots[0].center).length) ? [1] : [0] }
        for k in 0..<min(2, valid.count) { out[valid[k]] = slots[assign[k]].process(hands[valid[k]], safeT) }
        return out
    }

    private static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { max(lo, min(hi, x)) }
    private static func toLoc(_ o: Vec, _ ax: Vec, _ pt: Vec) -> Vec? {
        let l2 = ax.x * ax.x + ax.y * ax.y; if l2 < 1e-10 { return nil }
        let w = pt - o; return Vec((w.x * ax.x + w.y * ax.y) / l2, (-w.x * ax.y + w.y * ax.x) / l2)
    }
    private static func fromLoc(_ o: Vec, _ ax: Vec, _ loc: Vec) -> Vec { Vec(o.x + ax.x * loc.x - ax.y * loc.y, o.y + ax.y * loc.x + ax.x * loc.y) }
    private static func palmScale(_ p: [Vec], _ ok: [Bool]) -> Double? {
        var best = 0.0
        for (a, b, k) in chords where ok[a] && ok[b] { let d = (p[a] - p[b]).length; if d > 0.015 && d < 0.8 { best = max(best, d * k) } }
        if best > 0 { return best }
        let vals = subChords.compactMap { (a, b, k) -> Double? in guard ok[a] && ok[b] else { return nil }; let d = (p[a] - p[b]).length; return (d > 0.005 && d < 0.4) ? d * k : nil }.sorted()
        return vals.isEmpty ? nil : vals[vals.count / 2]
    }
    private static func cov(_ src: [Vec], _ dst: [Vec], _ w: [Double]) -> (Int, Double, Double, Double, Double, Double, Double, Double, Double, Double, Double, Double)? {
        let n = min(src.count, min(dst.count, w.count)); var sw = 0.0, mx = 0.0, my = 0.0, nx = 0.0, ny = 0.0
        for i in 0..<n { sw += w[i]; mx += w[i] * src[i].x; my += w[i] * src[i].y; nx += w[i] * dst[i].x; ny += w[i] * dst[i].y }
        if sw < 1e-9 { return nil }; mx /= sw; my /= sw; nx /= sw; ny /= sw
        var sxx = 0.0, sxy = 0.0, syy = 0.0, qxx = 0.0, qxy = 0.0, qyx = 0.0, qyy = 0.0
        for i in 0..<n {
            let px = src[i].x - mx, py = src[i].y - my, qx = dst[i].x - nx, qy = dst[i].y - ny
            sxx += w[i]*px*px; sxy += w[i]*px*py; syy += w[i]*py*py; qxx += w[i]*qx*px; qxy += w[i]*qx*py; qyx += w[i]*qy*px; qyy += w[i]*qy*py
        }
        return (n, mx, my, nx, ny, sxx, sxy, syy, qxx, qxy, qyx, qyy)
    }
    private static func fitSim(_ src: [Vec], _ dst: [Vec], _ w: [Double]) -> Aff? {
        guard let (n, mx, my, nx, ny, sxx, _, syy, qxx, qxy, qyx, qyy) = cov(src, dst, w), sxx + syy >= 1e-9 else { return nil }
        let den = sxx + syy, a = (qxx + qyy) / den, b = (qyx - qxy) / den, ar = (qxx - qyy) / den, br = (qyx + qxy) / den
        var e1 = 0.0, e2 = 0.0
        for i in 0..<n {
            let px = src[i].x - mx, py = src[i].y - my, qx = dst[i].x - nx, qy = dst[i].y - ny
            e1 += w[i] * (pow(qx - (a*px - b*py), 2) + pow(qy - (b*px + a*py), 2)); e2 += w[i] * (pow(qx - (ar*px + br*py), 2) + pow(qy - (br*px - ar*py), 2))
        }
        return e1 <= e2 ? Aff(a: a, b: -b, c: b, d: a, tx: nx - (a*mx - b*my), ty: ny - (b*mx + a*my))
                        : Aff(a: ar, b: br, c: br, d: -ar, tx: nx - (ar*mx + br*my), ty: ny - (br*mx - ar*my))
    }
    private static func fitAff(_ src: [Vec], _ dst: [Vec], _ w: [Double], _ ms: Aff, _ lamRel: Double) -> (Aff, Double) {
        guard let (_, mx, my, nx, ny, sxx, sxy, syy, qxx, qxy, qyx, qyy) = cov(src, dst, w), sxx + syy >= 1e-9 else { return (ms, 0.0) }
        let tr = sxx + syy, cond = max(0.0, (sxx*syy - sxy*sxy) / (0.25*tr*tr)); if cond < 0.06 { return (ms, cond) }
        let lam = max(1e-9, lamRel * tr), axx = sxx + lam, ayy = syy + lam, det = axx*ayy - sxy*sxy; if det < 1e-12 { return (ms, cond) }
        let bxx = qxx + lam*ms.a, bxy = qxy + lam*ms.b, byx = qyx + lam*ms.c, byy = qyy + lam*ms.d
        let a = (bxx*ayy - bxy*sxy)/det, b = (bxy*axx - bxx*sxy)/det, c = (byx*ayy - byy*sxy)/det, d = (byy*axx - byx*sxy)/det
        return (Aff(a: a, b: b, c: c, d: d, tx: nx - (a*mx + b*my), ty: ny - (c*mx + d*my)), cond)
    }
}
