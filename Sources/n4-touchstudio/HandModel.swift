import AVFoundation
import CoreML
import StudioCore

/// MediaPipe's hand landmark model on the Neural Engine: 21 joints in 3D for a hand that Vision has found.
/// The model file comes from scripts/convert-hand-model.py.
final class HandModel {
    static let side = 224
    private let model: MLModel, input: CVPixelBuffer, feed: MLDictionaryFeatureProvider

    init?() {
        let places = [Bundle.main.resourceURL, URL(fileURLWithPath: "Resources")].compactMap { $0?.appendingPathComponent("HandLandmarks.mlmodelc") }
        guard let url = places.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return nil }
        let c = MLModelConfiguration(); c.computeUnits = .cpuAndNeuralEngine
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, Self.side, Self.side, Camera.pixels, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
        guard let m = try? MLModel(contentsOf: url, configuration: c), let b,
              let f = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: b)]) else { return nil }
        model = m; input = b; feed = f
    }

    /// `h` in mirrored picture units, as everywhere. Nil if the model sees no hand there.
    func look(_ picture: CVPixelBuffer, _ h: HandObs) -> HandLook? {
        let W = CVPixelBufferGetWidth(picture), H = CVPixelBufferGetHeight(picture), k = Double(H), n = Double(Self.side)
        func px(_ i: Int) -> Vec { Vec(Double(W) - h.p[i].x * k, h.p[i].y * k) }
        // The square around the hand, wrist down, fingers up: the way the model learned it.
        let middle = [5, 9, 9, 13].reduce(Vec(0, 0)) { $0 + px($1) * 0.25 }, up = middle - px(0)
        guard h.ok(0), h.ok(9), up.length > 8 else { return nil }
        let e = up * (1 / up.length), right = Vec(-e.y, e.x)
        var lo = Vec(1e9, 1e9), hi = Vec(-1e9, -1e9)
        for i in [0, 1, 2, 3, 5, 6, 9, 10, 13, 14, 17, 18] where h.ok(i) {
            let x = px(i).dot(right), y = -px(i).dot(e)
            lo = Vec(min(lo.x, x), min(lo.y, y)); hi = Vec(max(hi.x, x), max(hi.y, y))
        }
        let size = max(hi.x - lo.x, hi.y - lo.y) * 2
        let c = (lo + hi) * 0.5 + Vec(0, -0.1 * (hi.y - lo.y)), centre = right * c.x + e * -c.y
        let dx = right * (size / n), dy = e * (-size / n), corner = centre - dx * (n / 2) - dy * (n / 2)
        crop(picture, W, H, corner, dx, dy)

        guard let r = try? model.prediction(from: feed), let sure = r.featureValue(for: "presence")?.multiArrayValue, sure[0].doubleValue > 0.5,
              let p = r.featureValue(for: "points")?.multiArrayValue, let w = r.featureValue(for: "world")?.multiArrayValue else { return nil }
        var out = HandLook(picture: [], shape: [])
        for i in 0..<21 {
            let q = corner + dx * p[i * 3].doubleValue + dy * p[i * 3 + 1].doubleValue
            out.picture.append(Vec((Double(W) - q.x) / k, q.y / k))
            let s = right * w[i * 3].doubleValue - e * w[i * 3 + 1].doubleValue
            out.shape.append(Vec3(-s.x, s.y, w[i * 3 + 2].doubleValue))
        }
        return out
    }

    /// Four neighbours mixed for every pixel, black outside the picture.
    private func crop(_ from: CVPixelBuffer, _ W: Int, _ H: Int, _ corner: Vec, _ dx: Vec, _ dy: Vec) {
        CVPixelBufferLockBaseAddress(from, .readOnly); CVPixelBufferLockBaseAddress(input, [])
        defer { CVPixelBufferUnlockBaseAddress(from, .readOnly); CVPixelBufferUnlockBaseAddress(input, []) }
        let src = CVPixelBufferGetBaseAddress(from)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(from)
        let dst = CVPixelBufferGetBaseAddress(input)!.assumingMemoryBound(to: UInt8.self), out = CVPixelBufferGetBytesPerRow(input)
        for r in 0..<Self.side {
            var d = dst + r * out
            let y0 = Double(r) + 0.5
            for c in 0..<Self.side {
                let x0 = Double(c) + 0.5
                let x = corner.x + dx.x * x0 + dy.x * y0 - 0.5, y = corner.y + dx.y * x0 + dy.y * y0 - 0.5
                if x >= 0, y >= 0, x < Double(W - 1), y < Double(H - 1) {
                    let ix = Int(x), iy = Int(y), fx = Int32((x - Double(ix)) * 128), fy = Int32((y - Double(iy)) * 128)
                    let a = src + iy * row + ix * 4, b = a + row
                    for j in 0..<3 {
                        let t = Int32(a[j]) * (128 - fx) + Int32(a[j + 4]) * fx, u = Int32(b[j]) * (128 - fx) + Int32(b[j + 4]) * fx
                        d[j] = UInt8(truncatingIfNeeded: (t * (128 - fy) + u * fy) >> 14)
                    }
                } else { d[0] = 0; d[1] = 0; d[2] = 0 }
                d[3] = 255
                d += 4
            }
        }
    }
}

/// Both hands in 3D: the model, the player's bones (kept between starts) and one solver for each side of the picture.
final class Hands3D {
    private let model: HandModel, solver = [Hand3D(), Hand3D()]
    private(set) var bones = Bones(), looks: [HandLook?] = []
    private let keep: Bool

    init?(keep: Bool = false) {
        guard let m = HandModel() else { return nil }
        model = m; self.keep = keep
        if keep, let d = UserDefaults.standard.data(forKey: "bones"), let b = try? JSONDecoder().decode(Bones.self, from: d) { bones = b }
    }
    func reset() { solver.forEach { $0.reset() } }

    /// Distance of the hand: the middle of its palm, which the fingers do not move.
    static func far(_ j: [Vec3]?) -> Double? { j.map { j in [0, 5, 9, 13, 17].reduce(0) { $0 + j[$1].z } / 5 } }

    /// Same order as `hands`; nil where the model saw no hand.
    func see(_ b: CVPixelBuffer, _ hands: [HandObs], aspect: Double, _ t: Double) -> [[Vec3]?] {
        looks = hands.map { model.look(b, $0) }
        let was = bones.measured
        let out = hands.indices.map { i -> [Vec3]? in
            guard let l = looks[i] else { return nil }
            let left = hands.count == 2 ? hands[i].p[9].x <= hands[1 - i].p[9].x : hands[i].p[9].x < aspect / 2
            let j = solver[left ? 0 : 1].solve(l, &bones, aspect: aspect, t)
            return j.count == 21 ? j : nil
        }
        if keep, !was, bones.measured { UserDefaults.standard.set(try? JSONEncoder().encode(bones), forKey: "bones") }
        return out
    }
}

/// n4-touchstudio --hands3d video out.jsonl: every joint of both hands as Vision and as the 3D model see it.
func hands3d(_ path: String, _ out: String) async throws {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { print("no video track"); exit(1) }
    guard let hands3 = Hands3D() else { print("no model"); exit(1) }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Camera.pixels])
    reader.add(output); reader.startReading()
    let tracker = Tracker()
    var text = "", ms: [Double] = [], found = 0, all = 0
    func list(_ v: [Vec]) -> String { "[" + v.map { String(format: "[%.5f,%.5f]", $0.x, $0.y) }.joined(separator: ",") + "]" }
    func list(_ v: [Vec3]) -> String { "[" + v.map { String(format: "[%.5f,%.5f,%.5f]", $0.x, $0.y, $0.z) }.joined(separator: ",") + "]" }
    while let s = output.copyNextSampleBuffer() {
        guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
        let t = CMSampleBufferGetPresentationTimeStamp(s).seconds
        var parts: [String] = []
        let hands = tracker.hands(b, t), t0 = ProcessInfo.processInfo.systemUptime
        let joints = hands3.see(b, hands, aspect: tracker.aspect, t)
        ms.append((ProcessInfo.processInfo.systemUptime - t0) * 1000)
        for (i, h) in hands.enumerated() {
            all += 1
            var s = "{\"v\":\(list(h.p)),\"c\":\(h.c)"
            if let j = joints[i], let l = hands3.looks[i] { found += 1; s += ",\"m\":\(list(l.picture)),\"w\":\(list(l.shape)),\"j\":\(list(j))" }
            parts.append(s + "}")
        }
        text += "{\"t\":\(t),\"hands\":[\(parts.joined(separator: ","))]}\n"
    }
    try text.write(toFile: out, atomically: true, encoding: .utf8)
    ms.sort()
    print("hands \(all), seen by the 3D model \(found), ms for both: median \(ms[ms.count / 2]), 95% \(ms[ms.count * 95 / 100])")
    print("bones mm", (hands3.bones.length ?? []).map { Int(($0 * 1000).rounded()) })
}
