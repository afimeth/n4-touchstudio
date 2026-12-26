import CoreVideo
import StudioCore
import Vision

/// Apple Vision hand pose (Neural Engine) plus a small motion meter for the strumming
/// hand: a fast stroke smears it over several finger widths and the joints disappear.
final class Tracker {
    private static let joints: [VNHumanHandPoseObservation.JointName] = [
        .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip,
    ]
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()
    private(set) var aspect = 4.0 / 3
    private let awake = Awake()
    let watchers = Watchers([MotionWatcher(), ShapeWatcher()])

    func reset() { small = []; seen = nil; lookedT = -1; watchers.reset() }

    // The face tells how far away the player is. Four times a second is enough, and beside the hands, not before them.
    private let looking = DispatchQueue(label: "face", qos: .utility), lock = NSLock()
    private var seen: FaceObs?, busy = false, lookedT = -1.0

    /// The newest face, once. `wait` is for replays, which have to give the same result every time.
    func face(_ b: CVPixelBuffer, _ t: Double, wait: Bool = false) -> FaceObs? {
        let a = aspect
        let look = { [self] in
            let r = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cvPixelBuffer: b, orientation: .up).perform([r])
            let f = r.results?.max { $0.boundingBox.height < $1.boundingBox.height }?.boundingBox
            lock.lock(); defer { lock.unlock() }
            seen = f.map { FaceObs(at: Vec((1 - $0.midX) * a, 1 - $0.midY), height: $0.height) }
            busy = false
        }
        lock.lock()
        let due = !busy && (t - lookedT >= 0.24 || t < lookedT)
        if due { busy = true; lookedT = t }
        lock.unlock()
        if due { if wait { look() } else { looking.async(execute: look) } }
        lock.lock(); defer { lock.unlock(); seen = nil }
        return seen
    }

    func hands(_ b: CVPixelBuffer, _ t: Double) -> [HandObs] {
        aspect = Double(CVPixelBufferGetWidth(b)) / Double(max(1, CVPixelBufferGetHeight(b)))
        awake.during { try? VNImageRequestHandler(cvPixelBuffer: b, orientation: .up).perform([request]) }
        var out: [HandObs] = []
        for o in request.results ?? [] {
            guard let pts = try? o.recognizedPoints(.all) else { continue }
            var p: [Vec] = [], c: [Double] = []
            for j in Self.joints {
                let q = pts[j]
                let x = q?.location.x ?? 0, y = q?.location.y ?? 0
                p.append(Vec((1 - x) * aspect, 1 - y))
                // joints outside the picture get pinned to its edge
                let edge = x < 0.012 || x > 0.988 || y < 0.012 || y > 0.988
                c.append(edge ? 0 : Double(q?.confidence ?? 0))
            }
            let h = HandObs(p: p, c: c)
            if let f = out.first, (f.p[9] - h.p[9]).length < 0.05, (f.p[0] - h.p[0]).length < 0.05 { continue }   // same hand twice
            out.append(h)
        }
        return watchers.watch(out, t)
    }

    private static let rows = 120
    private var small: [UInt8] = [], cols = 0

    /// Centre of the change since the last frame, within reach of `at`.
    func motion(_ b: CVPixelBuffer, near at: Vec?) -> Vec? {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), stride = CVPixelBufferGetBytesPerRow(b)
        let rows = Self.rows, n = Int(Double(rows) * aspect)
        let step = Double(h) / Double(rows)
        var now = [UInt8](repeating: 0, count: rows * n)
        for r in 0..<rows {
            let line = base + Int((Double(r) + 0.5) * step) * stride
            for c in 0..<n {
                let x = min(w - 3, Int((Double(c) + 0.5) * step))
                now[r * n + (n - 1 - c)] = UInt8((Int(line[x * 4 + 1]) + Int(line[(x + 2) * 4 + 1])) / 2)   // green, mirrored
            }
        }
        defer { small = now; cols = n }
        guard let at, small.count == now.count, cols == n else { return nil }
        let R = 0.24, k = Double(rows)
        var sx = 0.0, sy = 0.0, sw = 0.0, hits = 0
        for r in max(0, Int((at.y - R) * k))..<max(0, min(rows, Int((at.y + R) * k))) where r < rows {
            for c in max(0, min(n, Int((at.x - R) * k)))..<max(0, min(n, Int((at.x + R) * k))) {
                let d = abs(Int(now[r * n + c]) - Int(small[r * n + c]))
                if d > 14 { sx += Double(c * d); sy += Double(r * d); sw += Double(d); hits += 1 }
            }
        }
        return hits > 25 ? Vec((sx / sw + 0.5) / k, (sy / sw + 0.5) / k) : nil
    }
}
