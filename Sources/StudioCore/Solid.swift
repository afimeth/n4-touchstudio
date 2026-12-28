import Foundation
import simd

/// A surface made of triangles. No 3D framework in here, so its shape can be tested.
public struct Solid {
    public var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = [], corners: [UInt32] = []
    public init() {}

    /// A net of points, smooth. Rows go around the shape (`closed` joins the last point of a row with its first), and
    /// the outside is on the side of rows x columns.
    public mutating func net(_ rows: [[SIMD3<Float>]], closed: Bool, uv f: (SIMD3<Float>) -> SIMD2<Float> = { [$0.x, $0.y] }) {
        let n = rows.count, m = rows[0].count, base = UInt32(points.count)
        for i in 0..<n {
            for j in 0..<m {
                let next = closed ? (j + 1) % m : min(m - 1, j + 1), last = closed ? (j + m - 1) % m : max(0, j - 1)
                var a = rows[i][next] - rows[i][last]
                if simd_length(a) < 1e-7 { a = rows[min(n - 1, i + 1)][next] + rows[max(0, i - 1)][next] - rows[min(n - 1, i + 1)][last] - rows[max(0, i - 1)][last] }
                let v = simd_cross(a, rows[min(n - 1, i + 1)][j] - rows[max(0, i - 1)][j]), l = simd_length(v)
                points.append(rows[i][j]); normals.append(l > 1e-12 ? v / l : [0, 0, 1]); uv.append(f(rows[i][j]))
            }
        }
        for i in 0..<n - 1 {
            for j in 0..<(closed ? m : m - 1) {
                let k = (j + 1) % m, a = base + UInt32(i * m + j), b = base + UInt32(i * m + k), c = base + UInt32((i + 1) * m + k), d = base + UInt32((i + 1) * m + j)
                corners += [a, b, c, a, c, d]
            }
        }
    }

    /// A flat face at height z, from an outline that goes counterclockwise.
    public mutating func face(_ line: [SIMD2<Float>], z: Float, up: Bool, uv f: (SIMD3<Float>) -> SIMD2<Float> = { [$0.x, $0.y] }) {
        let base = UInt32(points.count)
        for p in line { let q = SIMD3(p.x, p.y, z); points.append(q); normals.append([0, 0, up ? 1 : -1]); uv.append(f(q)) }
        for t in Self.triangles(line) { corners += (up ? [t.0, t.1, t.2] : [t.0, t.2, t.1]).map { base + UInt32($0) } }
    }

    /// A plate with this outline, its edges rounded with radius r.
    public static func plate(_ line: [SIMD2<Float>], from z0: Float, to z1: Float, round r: Float, steps: Int = 5, uv f: (SIMD3<Float>) -> SIMD2<Float> = { [$0.x, $0.y] }) -> Solid {
        let line = area(line) < 0 ? line.reversed() : line, n = line.count
        let inward: [SIMD2<Float>] = (0..<n).map { i in
            let a = line[(i + 1) % n] - line[(i + n - 1) % n], l = max(1e-9, simd_length(a))
            return SIMD2(-a.y, a.x) / l
        }
        func ring(_ inset: Float, _ z: Float) -> [SIMD3<Float>] { (0..<n).map { let p = line[$0] + inward[$0] * inset; return SIMD3(p.x, p.y, z) } }
        var rows: [[SIMD3<Float>]] = []
        for i in 0...steps { let a = Float(i) / Float(steps) * .pi / 2; rows.append(ring(r * (1 - sin(a)), z0 + r * (1 - cos(a)))) }
        for i in 0...steps { let a = Float(i) / Float(steps) * .pi / 2; rows.append(ring(r * (1 - cos(a)), z1 - r * (1 - sin(a)))) }
        var s = Solid()
        s.net(rows, closed: true, uv: f)
        s.face(rows.last!.map { [$0.x, $0.y] }, z: z1, up: true, uv: f)
        s.face(rows[0].map { [$0.x, $0.y] }, z: z0, up: false, uv: f)
        return s
    }

    /// Turned on a lathe around z: (radius, height) from the bottom to the top.
    public static func turned(_ line: [SIMD2<Float>], around m: Int = 28) -> Solid {
        var s = Solid()
        s.net(line.map { p in (0..<m).map { let a = Float($0) / Float(m) * 2 * .pi; return [p.x * cos(a), p.x * sin(a), p.y] } }, closed: true)
        return s
    }

    /// The other hand's guitar.
    public var mirrored: Solid {
        var s = self
        for i in points.indices { s.points[i].x *= -1; s.normals[i].x *= -1 }
        for i in stride(from: 0, to: corners.count, by: 3) { s.corners.swapAt(i + 1, i + 2) }
        return s
    }

    /// Volume inside, positive when every triangle looks outwards.
    var volume: Float {
        stride(from: 0, to: corners.count, by: 3).reduce(0) { v, i in
            v + simd_dot(points[Int(corners[i])], simd_cross(points[Int(corners[i + 1])], points[Int(corners[i + 2])])) / 6
        }
    }

    static func area(_ p: [SIMD2<Float>]) -> Float { p.indices.reduce(0) { let a = p[$1], b = p[($1 + 1) % p.count]; return $0 + (a.x * b.y - b.x * a.y) / 2 } }

    /// Cuts one ear after the other off a simple outline.
    static func triangles(_ p: [SIMD2<Float>]) -> [(Int, Int, Int)] {
        func turn(_ a: Int, _ b: Int, _ c: Int) -> Float { let u = p[b] - p[a], v = p[c] - p[a]; return u.x * v.y - u.y * v.x }
        var left = Array(p.indices), out: [(Int, Int, Int)] = [], i = 0, tries = 0
        while left.count > 3 {
            let n = left.count, a = left[(i + n - 1) % n], b = left[i % n], c = left[(i + 1) % n]
            let ear = turn(a, b, c) > 0 && !left.contains { q in q != a && q != b && q != c && turn(a, b, q) >= 0 && turn(b, c, q) >= 0 && turn(c, a, q) >= 0 }
            if ear || tries > n { if turn(a, b, c) != 0 || !ear { out.append((a, b, c)) }; left.remove(at: i % n); tries = 0; i += 1 } else { i += 1; tries += 1 }
            i %= max(1, left.count)
        }
        out.append((left[0], left[1], left[2]))
        return out
    }
}
