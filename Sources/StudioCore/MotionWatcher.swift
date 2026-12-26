import Foundation

public final class MotionWatcher: Watcher {
    private static let palmIdx = [0, 5, 9, 13, 17]
    private static let palmMinFc = 4.5, palmBeta = 28.0, palmVelTau = 0.070, palmPredGain = 0.80
    private static let locMinFc = 2.5, locBeta = 26.0, locVelTau = 0.040, locPredGain = 0.40
    private static let innovDeadzone = 0.006, innovBoost = 60.0, spikeGate = 0.030
    private static let maxDAng = 0.45, trackTTL = 0.30, lvelFc = 6.0

    private struct Joint {
        var loc = Vec(0, 0), vel = Vec(0, 0)
        var has = false, conf = 0.0, missT = 0.0
        var pending: Vec? = nil
    }

    private struct Track {
        var pos: Vec, ang: Double
        var vel = Vec(0, 0), omega = 0.0
        var joints: [Joint]
        var lastT: Double
    }

    private var tracks: [Track] = []
    private var lastT: Double? = nil

    public init() {}

    public func reset() {
        tracks.removeAll(keepingCapacity: true)
        lastT = nil
    }

    public func watch(_ hands: [HandObs], _ t: Double) -> [HandObs] {
        guard t.isFinite else { return hands.map(Self.sanitize) }
        if let prev = lastT, t < prev - 1e-4 { tracks.removeAll(keepingCapacity: true) }
        lastT = t
        tracks.removeAll { (t - $0.lastT) > Self.trackTTL }
        if hands.isEmpty { return [] }

        let centers = hands.map(Self.handCenter)
        var predC = [Vec](repeating: Vec(0, 0), count: tracks.count)
        var gates = [Double](repeating: 0, count: tracks.count)
        for i in 0..<tracks.count {
            let dt = max(0.0, t - tracks[i].lastT)
            let edt = Self.palmVelTau * (1.0 - exp(-dt / Self.palmVelTau))
            predC[i] = tracks[i].pos + tracks[i].vel * edt
            gates[i] = 0.40 + 2.5 * min(dt, 0.15)
        }

        var assigned = [Int?](repeating: nil, count: hands.count)
        var used = [Bool](repeating: false, count: tracks.count)
        if hands.count == 2 && tracks.count >= 2 {
            var bestCost = Double.infinity
            var bestPair: (Int, Int)? = nil
            for i in 0..<tracks.count {
                let d0 = (centers[0] - predC[i]).length
                if d0 >= gates[i] { continue }
                for j in 0..<tracks.count where j != i {
                    let d1 = (centers[1] - predC[j]).length
                    if d1 < gates[j] && d0 + d1 < bestCost {
                        bestCost = d0 + d1
                        bestPair = (i, j)
                    }
                }
            }
            if let (i0, i1) = bestPair {
                assigned[0] = i0; assigned[1] = i1
                used[i0] = true; used[i1] = true
            }
        }
        for hi in 0..<hands.count where assigned[hi] == nil {
            var bestD = Double.infinity, bestTi: Int? = nil
            for ti in 0..<tracks.count where !used[ti] {
                let d = (centers[hi] - predC[ti]).length
                if d < gates[ti] && d < bestD { bestD = d; bestTi = ti }
            }
            if let ti = bestTi { assigned[hi] = ti; used[ti] = true }
        }

        var out: [HandObs] = []
        out.reserveCapacity(hands.count)
        for hi in 0..<hands.count {
            if let ti = assigned[hi] {
                out.append(update(&tracks[ti], hands[hi], t))
            } else {
                var tr = newTrack(hands[hi], t)
                out.append(update(&tr, hands[hi], t))
                tracks.append(tr)
            }
        }
        return out
    }

    private func newTrack(_ obs: HandObs, _ t: Double) -> Track {
        let pos = Self.handCenter(obs)
        var ang = 0.0
        if Self.isGood(obs, 0) && Self.isGood(obs, 9) {
            let d = obs.p[9] - obs.p[0]; ang = atan2(d.y, d.x)
        } else if Self.isGood(obs, 5) && Self.isGood(obs, 17) {
            let d = obs.p[17] - obs.p[5]; ang = atan2(d.y, d.x)
        }
        let ca = cos(ang), sa = sin(ang)
        var joints = [Joint](repeating: Joint(), count: 21)
        for j in 0..<21 where Self.isGood(obs, j) {
            joints[j].loc = Self.unrot(obs.p[j] - pos, ca, sa)
            joints[j].has = true
            joints[j].conf = Self.cleanConf(obs, j)
        }
        return Track(pos: pos, ang: ang, joints: joints, lastT: t)
    }

    private func update(_ tr: inout Track, _ obs: HandObs, _ t: Double) -> HandObs {
        let dt = t - tr.lastT
        if dt <= 0 {
            let ca = cos(tr.ang), sa = sin(tr.ang)
            var p = [Vec](repeating: Vec(0, 0), count: 21)
            var c = [Double](repeating: 0, count: 21)
            for j in 0..<21 {
                if tr.joints[j].has {
                    p[j] = tr.pos + Self.rot(tr.joints[j].loc, ca, sa)
                    c[j] = tr.joints[j].conf
                } else {
                    p[j] = Self.safePos(obs, j, fallback: tr.pos)
                }
            }
            return HandObs(p: p, c: c)
        }

        // Layer 1: rigid palm motion (predict -> robust 2D Kabsch -> adaptive filter).
        let decP = exp(-dt / Self.palmVelTau)
        let effDtP = Self.palmVelTau * (1.0 - decP)
        let predPos = tr.pos + tr.vel * (effDtP * Self.palmPredGain)
        let predAng = Self.wrap(tr.ang + tr.omega * effDtP * Self.palmPredGain)

        var locs: [Vec] = [], wrds: [Vec] = [], ws: [Double] = []
        locs.reserveCapacity(5); wrds.reserveCapacity(5); ws.reserveCapacity(5)
        for j in Self.palmIdx where Self.isGood(obs, j) && tr.joints[j].has {
            locs.append(tr.joints[j].loc)
            wrds.append(obs.p[j])
            ws.append(Self.cleanConf(obs, j))
        }

        var measPos = predPos, measAng = predAng, palmSeen = false
        if locs.count >= 2, var fit = Self.fitRigid(locs, wrds, ws, refAng: predAng) {
            if locs.count >= 3 {
                let ca = cos(fit.1), sa = sin(fit.1)
                var ws2 = ws
                for k in 0..<locs.count {
                    let r = (wrds[k] - (fit.0 + Self.rot(locs[k], ca, sa))).length
                    ws2[k] = ws[k] / (1.0 + (r / 0.009) * (r / 0.009))
                }
                if let fit2 = Self.fitRigid(locs, wrds, ws2, refAng: predAng) { fit = fit2 }
            }
            measPos = fit.0; measAng = fit.1; palmSeen = true
        } else if locs.count == 1 {
            measPos = wrds[0] - Self.rot(locs[0], cos(predAng), sin(predAng))
            palmSeen = true
        }

        if palmSeen {
            let rawV = Self.clampSpeed((measPos - tr.pos) * (1.0 / dt), max: 5.0)
            let rawOm = min(8.0, max(-8.0, Self.wrap(measAng - tr.ang) / dt))
            let pBoost = max(0.0, (measPos - predPos).length - Self.innovDeadzone) / dt * Self.innovBoost
            let spd = max(rawV.length, tr.vel.length)
            let ap = Self.alpha(Self.palmMinFc + Self.palmBeta * spd + pBoost, dt)
            let aa = Self.alpha(Self.palmMinFc + 3.0 * abs(rawOm), dt)
            let newPos = predPos + (measPos - predPos) * ap
            let newAng = Self.wrap(predAng + aa * Self.wrap(measAng - predAng))
            let av = Self.alpha(12.0, dt)
            tr.vel = tr.vel + ((newPos - tr.pos) * (1.0 / dt) - tr.vel) * av
            tr.omega += av * (Self.wrap(newAng - tr.ang) / dt - tr.omega)
            tr.pos = newPos; tr.ang = newAng
        } else {
            tr.pos = predPos; tr.ang = predAng
            tr.vel = tr.vel * decP; tr.omega *= decP
        }

        // Layer 2: per-joint motion in palm-local coordinates with spike gating.
        let ca = cos(tr.ang), sa = sin(tr.ang)
        let decL = exp(-dt / Self.locVelTau)
        let effDtL = Self.locVelTau * (1.0 - decL)
        let confDec = exp(-dt / 0.14) * (palmSeen ? 0.90 : 0.72)
        let avL = Self.alpha(Self.lvelFc, dt)
        var outP = [Vec](repeating: Vec(0, 0), count: 21)
        var outC = [Double](repeating: 0, count: 21)

        for j in 0..<21 {
            let ok = Self.isGood(obs, j)
            let cObs = Self.cleanConf(obs, j)
            if !tr.joints[j].has {
                if ok {
                    tr.joints[j].loc = Self.unrot(obs.p[j] - tr.pos, ca, sa)
                    tr.joints[j].vel = Vec(0, 0)
                    tr.joints[j].has = true; tr.joints[j].conf = cObs
                    tr.joints[j].missT = 0; tr.joints[j].pending = nil
                    outP[j] = obs.p[j]; outC[j] = cObs
                } else {
                    outP[j] = Self.safePos(obs, j, fallback: tr.pos); outC[j] = 0
                }
                continue
            }

            let lpPrev = tr.joints[j].loc, lv = tr.joints[j].vel
            let lpPred = lpPrev + lv * (effDtL * Self.locPredGain)
            var accepted = false
            if ok {
                let lpMeas = Self.unrot(obs.p[j] - tr.pos, ca, sa)
                let innov = (lpMeas - lpPred).length
                let gate = Self.spikeGate + 0.75 * tr.joints[j].missT + 0.40 * dt
                if innov <= gate {
                    accepted = true; tr.joints[j].pending = nil
                } else if let pend = tr.joints[j].pending, (lpMeas - pend).length <= gate {
                    accepted = true; tr.joints[j].pending = nil
                } else {
                    tr.joints[j].pending = lpMeas
                }
                if accepted {
                    let rawLV = Self.clampSpeed((lpMeas - lpPrev) * (1.0 / dt), max: 3.5)
                    let isPalm = j == 0 || j == 5 || j == 9 || j == 13 || j == 17
                    let fc = (isPalm ? Self.locMinFc * 0.5 : Self.locMinFc)
                        + (isPalm ? Self.locBeta * 0.4 : Self.locBeta) * max(rawLV.length, lv.length)
                        + max(0.0, innov - Self.innovDeadzone) / dt * (isPalm ? 18.0 : Self.innovBoost)
                    var al = Self.alpha(fc, dt)
                    if tr.joints[j].missT > 0 { al = max(al, 0.88) }
                    let cw = min(1.0, max(0.5, cObs / 0.60))
                    let newLoc = lpPred + (lpMeas - lpPred) * (al * (0.65 + 0.35 * cw))
                    let newVel = lv + ((newLoc - lpPrev) * (1.0 / dt) - lv) * avL
                    tr.joints[j].vel = Self.clampSpeed(newVel, max: 1.8)
                    tr.joints[j].loc = newLoc
                    tr.joints[j].missT = 0
                    tr.joints[j].conf = min(0.98, max(cObs, 0.65 * tr.joints[j].conf + 0.35 * cObs))
                }
            }
            if !accepted {
                tr.joints[j].loc = lpPrev + lv * effDtL
                tr.joints[j].vel = lv * decL
                tr.joints[j].missT += dt
                let nc = tr.joints[j].conf * confDec
                tr.joints[j].conf = nc < 0.02 ? 0.0 : nc
            }
            outP[j] = tr.pos + Self.rot(tr.joints[j].loc, ca, sa)
            outC[j] = tr.joints[j].conf
        }
        tr.lastT = t
        return HandObs(p: outP, c: outC)
    }

    private static func fitRigid(_ locs: [Vec], _ wrds: [Vec], _ ws: [Double], refAng: Double) -> (Vec, Double)? {
        var sw = 0.0, lc = Vec(0, 0), wc = Vec(0, 0)
        for i in 0..<ws.count { sw += ws[i]; lc = lc + locs[i] * ws[i]; wc = wc + wrds[i] * ws[i] }
        guard sw > 1e-9, ws.count >= 2 else { return nil }
        lc = lc * (1.0 / sw); wc = wc * (1.0 / sw)
        var a = 0.0, b = 0.0, denom = 0.0
        for i in 0..<ws.count {
            let u = locs[i] - lc, v = wrds[i] - wc, w = ws[i]
            a += w * (u.x * v.x + u.y * v.y); b += w * (u.x * v.y - u.y * v.x)
            denom += w * (u.x * u.x + u.y * u.y)
        }
        var ang = refAng
        if hypot(a, b) >= 1e-6 && denom >= 1e-4 {
            let raw = atan2(b, a)
            if abs(wrap(raw - refAng)) <= maxDAng { ang = raw }
        }
        return (wc - rot(lc, cos(ang), sin(ang)), ang)
    }

    private static func handCenter(_ obs: HandObs) -> Vec {
        var s = Vec(0, 0), w = 0.0
        for j in palmIdx where isGood(obs, j) { let c = cleanConf(obs, j); s = s + obs.p[j] * c; w += c }
        if w > 0 { return s * (1.0 / w) }
        for j in 0..<21 where isGood(obs, j) { let c = cleanConf(obs, j); s = s + obs.p[j] * c; w += c }
        return w > 0 ? s * (1.0 / w) : safePos(obs, 9, fallback: Vec(0, 0))
    }

    private static func sanitize(_ obs: HandObs) -> HandObs {
        var p = [Vec](repeating: Vec(0, 0), count: 21), c = [Double](repeating: 0, count: 21)
        for j in 0..<21 { p[j] = safePos(obs, j, fallback: Vec(0, 0)); c[j] = isGood(obs, j) ? cleanConf(obs, j) : 0 }
        return HandObs(p: p, c: c)
    }

    private static func isGood(_ obs: HandObs, _ i: Int) -> Bool {
        i < obs.p.count && i < obs.c.count && obs.ok(i) && obs.c[i].isFinite && obs.p[i].x.isFinite && obs.p[i].y.isFinite
    }
    private static func safePos(_ obs: HandObs, _ i: Int, fallback: Vec) -> Vec {
        (i < obs.p.count && obs.p[i].x.isFinite && obs.p[i].y.isFinite) ? obs.p[i] : fallback
    }
    private static func cleanConf(_ obs: HandObs, _ i: Int) -> Double {
        (i < obs.c.count && obs.c[i].isFinite) ? min(1.0, max(0.0, obs.c[i])) : 0.0
    }
    private static func alpha(_ fc: Double, _ dt: Double) -> Double {
        (dt <= 0 || fc <= 0) ? 1.0 : 1.0 / (1.0 + 1.0 / (2.0 * Double.pi * fc * dt))
    }
    private static func wrap(_ a: Double) -> Double { a.isFinite ? atan2(sin(a), cos(a)) : 0.0 }
    private static func rot(_ v: Vec, _ c: Double, _ s: Double) -> Vec { Vec(c * v.x - s * v.y, s * v.x + c * v.y) }
    private static func unrot(_ v: Vec, _ c: Double, _ s: Double) -> Vec { Vec(c * v.x + s * v.y, -s * v.x + c * v.y) }
    private static func clampSpeed(_ v: Vec, max m: Double) -> Vec { let l = v.length; return l > m ? v * (m / l) : v }
}
