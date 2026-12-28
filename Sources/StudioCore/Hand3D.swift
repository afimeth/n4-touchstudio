import Foundation

public struct Vec3: Equatable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, k: Double) -> Vec3 { Vec3(a.x * k, a.y * k, a.z * k) }
    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    public var length: Double { dot(self).squareRoot() }
}

/// What the 3D hand model says about one hand: where the joints are in the mirrored picture (picture heights, y down),
/// and their shape in metres around the middle of the hand (x right, y down, z away from the camera).
public struct HandLook {
    public var picture: [Vec], shape: [Vec3]
    public init(picture: [Vec], shape: [Vec3]) { self.picture = picture; self.shape = shape }
}

/// The player's bones. The model gives the same bone another length in every picture (5-13% apart), so the
/// lengths are measured once, as the middle of many pictures, and stay.
public struct Bones: Codable, Equatable {
    public static let parent = [0, 0, 1, 2, 3, 0, 5, 6, 7, 0, 9, 10, 11, 0, 13, 14, 15, 0, 17, 18, 19]
    static let needed = 600
    public private(set) var length: [Double]?
    private var seen: [[Double]] = []
    public init() {}
    public var measured: Bool { seen.isEmpty && length != nil }

    static func lengths(_ s: [Vec3]) -> [Double] { (1..<21).map { (s[$0] - s[parent[$0]]).length } }

    mutating func learn(_ s: [Vec3]) {
        guard !measured else { return }
        seen.append(Self.lengths(s))
        if seen.count == 1 || seen.count % 30 == 0 {
            length = (0..<20).map { b in let v = seen.map { $0[b] }.sorted(); return v[v.count / 2] }
        }
        if seen.count >= Self.needed { seen = [] }
    }
}

/// One hand in the room, in metres from the camera, with bones that keep their length.
/// Joints stay on the line of sight on which the picture shows them; only their depth is worked out.
public final class Hand3D {
    /// Focal length in picture heights. macOS does not tell it; an error only makes everything nearer or farther.
    public static let focal = 1.0
    public private(set) var joints: [Vec3] = []
    private var depth: Double?, steps: [Double] = [], lastT = 0.0
    public init() {}

    public func reset() { depth = nil; steps = []; joints = [] }

    static func sight(_ p: Vec, _ aspect: Double) -> Vec3 { Vec3((p.x - aspect / 2) / focal, (p.y - 0.5) / focal, 1) }
    public static func picture(_ v: Vec3, _ aspect: Double) -> Vec { Vec(v.x / v.z * focal + aspect / 2, v.y / v.z * focal + 0.5) }

    /// Distance of the shape's origin at which it covers the picture points best.
    static func distance(_ shape: [Vec3], _ sights: [Vec3]) -> Double? {
        // X + sx = u (Z + sz), the same for y: least squares, with X and Y taken out by using what is left of the means.
        let n = Double(shape.count)
        var u = 0.0, v = 0.0, a = 0.0, b = 0.0
        for (s, r) in zip(shape, sights) { u += r.x / n; v += r.y / n; a += (r.x * s.z - s.x) / n; b += (r.y * s.z - s.y) / n }
        var top = 0.0, low = 0.0
        for (s, r) in zip(shape, sights) {
            top -= (r.x - u) * (r.x * s.z - s.x - a) + (r.y - v) * (r.y * s.z - s.y - b)
            low += (r.x - u) * (r.x - u) + (r.y - v) * (r.y - v)
        }
        let z = top / low
        return z.isFinite && z > 0.05 && z < 6 ? z : nil
    }

    @discardableResult
    public func solve(_ look: HandLook, _ bones: inout Bones, aspect: Double, _ t: Double) -> [Vec3] {
        bones.learn(look.shape)
        let length = bones.length!, now = Bones.lengths(look.shape)
        let k = length.reduce(0, +) / now.reduce(0, +)
        let shape = look.shape.map { $0 * k }, sights = look.picture.map { Self.sight($0, aspect) }
        guard let z = Self.distance(shape, sights) else { return joints }
        let dt = t - lastT
        lastT = t
        let follows = dt > 0 && dt < 0.25
        let d = depth.map { follows ? $0 + (z - $0) * (1 - exp(-dt / 0.06)) : z } ?? z
        depth = d
        // how much deeper every joint is than the one before it
        let deeper = (0..<21).map { shape[$0].z - shape[Bones.parent[$0]].z }
        steps = follows && steps.count == 21 ? zip(steps, deeper).map { $0 + ($1 - $0) * (1 - exp(-dt / 0.03)) } : deeper
        var out = [sights[0] * (d + shape[0].z)]
        for i in 1..<21 {
            let from = out[Bones.parent[i]], l = length[i - 1]
            let guess = from.z + steps[i]
            // On the line of sight there are two places at this distance from the last joint, or none.
            let r = sights[i], a = r.dot(r), b = r.dot(from), root = b * b - a * (from.dot(from) - l * l)
            let s = max(0, root).squareRoot() / a
            let there = abs(b / a + s - guess) < abs(b / a - s - guess) ? b / a + s : b / a - s
            // The flatter a bone lies in the picture, the more a pixel changes this depth: there the model's guess counts more.
            let flat = 0.6 * max(0, l * l - s * s * a).squareRoot() / max(s, 1e-4)
            let v = r * (guess + (there - guess) / (1 + flat * flat)) - from
            out.append(from + v * (l / max(v.length, 1e-6)))
        }
        joints = out
        return out
    }
}
