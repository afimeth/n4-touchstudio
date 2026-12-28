import AppKit
import RealityKit
import StudioCore

/// Violin and bow as solid things, built in millimetres. x from the bridge towards the scroll, y towards the G string,
/// z out of the strings, which lie at z = 0. Measures are those of a full-size violin.
@available(macOS 15, *)
@MainActor
final class Fiddle {
    let root = Entity(), bow = Entity()
    private let m: Float
    private var strings: [ModelEntity] = [], blur: [ModelEntity] = [], ends: [(SIMD3<Float>, SIMD3<Float>)] = []
    private static let low = -160.0, top = -48.0, ribs = 30.0       // where the body starts; its edge under the strings; its height

    /// Half the width of the body, from its lower end. The corners are the two peaks around the waist.
    private static let outline: [(Double, Double)] = [(0, 0), (1.5, 18), (5, 38), (12, 61), (24, 81), (40, 95), (58, 102.5), (76, 104), (94, 101), (110, 94.5), (124, 88), (133, 87), (139, 92),
        (142, 86), (147, 75), (155, 65.5), (167, 58.5), (182, 55.5), (197, 56), (211, 60), (221, 66), (228, 73), (232, 80),
        (237, 76.5), (246, 76), (258, 79), (272, 82.5), (288, 84), (304, 82), (320, 75), (334, 63), (345, 46), (352, 28), (355, 12), (355.5, 0)]
    static func half(_ u: Double) -> Double {
        let p = outline, i = max(0, min(p.count - 2, (p.firstIndex { $0.0 > u } ?? p.count) - 1)), t = min(1, max(0, (u - p[i].0) / (p[i + 1].0 - p[i].0)))
        func slope(_ k: Int) -> Double {                    // corners stay sharp
            guard k > 0, k < p.count - 1, k != 12, k != 22 else { return k == 0 || k == p.count - 1 ? 0 : (p[k].1 - p[k - 1].1) / (p[k].0 - p[k - 1].0) }
            return (p[k + 1].1 - p[k - 1].1) / (p[k + 1].0 - p[k - 1].0)
        }
        if i == 0 { return 18 * (1 - pow(1 - t, 2)).squareRoot() }
        if i == p.count - 2 { return p[i].1 * (1 - t) }
        let d = p[i + 1].0 - p[i].0, a = slope(i) * d, b = i + 1 == 12 || i + 1 == 22 ? p[i + 1].1 - p[i].1 : slope(i + 1) * d
        let a2 = i == 12 || i == 22 ? p[i + 1].1 - p[i].1 : a, t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * p[i].1 + (t3 - 2 * t2 + t) * a2 + (3 * t2 - 2 * t3) * p[i + 1].1 + (t3 - t2) * b
    }
    private static let along: [Double] = {
        var u: [Double] = [0, 0.4, 1, 2, 3.5, 5, 8, 12]
        var x = 16.0
        while x < 340 { u.append(x); x += (128...150).contains(x) || (222...242).contains(x) ? 1.5 : 4 }
        return u + [342, 346, 349, 352, 354, 355, 355.5]
    }()
    private static let plan: [SIMD2<Float>] = {
        let r = along.map { SIMD2(Float($0 + low), Float(half($0))) }
        return r.dropLast().map { [$0.x, -$0.y] } + r.reversed().dropLast()
    }()

    private func add(_ s: Solid, _ mat: any RealityKit.Material, _ to: Entity? = nil) throws -> ModelEntity {
        let e = ModelEntity(mesh: try Model.mesh(m < 0 ? s.mirrored : s), materials: [mat])
        (to ?? root).addChild(e)
        return e
    }
    private func at(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Float> { [m * Float(x), Float(y), Float(z)] }
    /// A round rod from a to b, its radius given at both ends.
    private func rod(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ r0: Float, _ r1: Float, _ mat: any RealityKit.Material, _ to: Entity? = nil) throws {
        let l = simd_length(b - a), e = ModelEntity(mesh: try Model.mesh(.turned([[0, 0], [r0 * 0.8, 0], [r0, r0 * 0.25], [r1, l - r1 * 0.25], [r1 * 0.8, l], [0, l]], around: 18)), materials: [mat])
        e.position = a; e.orientation = simd_quatf(from: [0, 0, 1], to: (b - a) / l); (to ?? root).addChild(e)
    }

    /// An f-hole, on the side of the G string, as a path in body millimetres.
    private static func hole(_ y: Double) -> CGPath {
        let p = CGMutablePath(), k = y > 0 ? 1.0 : -1.0
        func q(_ u: Double, _ v: Double) -> CGPoint { CGPoint(x: u + low, y: k * v) }
        p.addEllipse(in: CGRect(x: 192 + low - 3.6, y: k * 22 - 3.6, width: 7.2, height: 7.2))
        p.addEllipse(in: CGRect(x: 130 + low - 4.6, y: k * 55 - 4.6, width: 9.2, height: 9.2))
        p.move(to: q(195, 22)); p.addCurve(to: q(166, 39), control1: q(203, 34), control2: q(184, 36)); p.addCurve(to: q(127, 53), control1: q(146, 42), control2: q(122, 40))
        p.addCurve(to: q(160, 45), control1: q(131, 47), control2: q(146, 48)); p.addCurve(to: q(195, 22), control1: q(192, 38), control2: q(210, 30)); p.closeSubpath()
        return p
    }

    init(_ side: Double) throws {
        m = Float(side)
        let ebony = Model.paint(0.028, 0.024, 0.024, rough: 0.34, coat: 0.5), maple = Model.paint(0.56, 0.20, 0.055, rough: 0.34, coat: 1), pale = Model.paint(0.82, 0.63, 0.38, rough: 0.5)
        let steel = Model.paint(0.88, 0.88, 0.90, rough: 0.25, metal: 1), silver = Model.paint(0.90, 0.88, 0.84, rough: 0.2, metal: 1)
        let low = Self.low, top = Self.top
        func planar(_ p: SIMD3<Float>) -> SIMD2<Float> { [Float((Double(p.x) - low + 5) / 366), Float((Double(p.y) + 110) / 220)] }

        // Spruce top: straight grain under a warm varnish, worn paler in the middle, purfling along the edge, f-holes
        var spruce = Model.paint(1, 1, 1, rough: 0.30, coat: 1)
        let outline = CGMutablePath(); outline.addLines(between: Self.plan.map { CGPoint(x: Double($0.x), y: Double($0.y)) }); outline.closeSubpath()
        spruce.baseColor.texture = .init(try Model.texture(1464, 880) { c in
            c.scaleBy(x: 4, y: 4); c.translateBy(x: 5 - low, y: 110)
            c.setFillColor(CGColor(srgbRed: 0.40, green: 0.12, blue: 0.03, alpha: 1)); c.fill(CGRect(x: low - 10, y: -120, width: 400, height: 240))
            let g = CGGradient(colorsSpace: nil, colors: [CGColor(srgbRed: 0.90, green: 0.46, blue: 0.13, alpha: 1), CGColor(srgbRed: 0.74, green: 0.29, blue: 0.07, alpha: 0.9), CGColor(srgbRed: 0.42, green: 0.12, blue: 0.03, alpha: 0)] as CFArray, locations: [0, 0.55, 1])!
            for (x, r) in [(80.0, 125.0), (180, 95), (285, 110)] { c.drawRadialGradient(g, startCenter: CGPoint(x: x + low, y: 0), startRadius: 0, endCenter: CGPoint(x: x + low, y: 0), endRadius: r, options: []) }
            var seed: UInt64 = 11
            func any() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
            var y: CGFloat = -110
            while y < 110 { c.setStrokeColor(CGColor(srgbRed: 0.25, green: 0.07, blue: 0.02, alpha: 0.10 + 0.16 * any())); c.setLineWidth(0.25 + 0.3 * any()); c.move(to: CGPoint(x: low, y: y)); c.addLine(to: CGPoint(x: low + 356, y: y + any() - 0.5)); c.strokePath(); y += 0.7 + 0.9 * any() }
            c.saveGState(); c.addPath(outline); c.clip()
            c.addPath(outline); c.setStrokeColor(CGColor(srgbRed: 0.14, green: 0.03, blue: 0.01, alpha: 0.55)); c.setLineWidth(5); c.strokePath()
            for (w, col) in [(11.0, CGColor(srgbRed: 0.08, green: 0.03, blue: 0.02, alpha: 1)), (9.2, CGColor(srgbRed: 0.75, green: 0.45, blue: 0.18, alpha: 1)), (8.2, CGColor(srgbRed: 0.08, green: 0.03, blue: 0.02, alpha: 1))] {
                c.addPath(outline); c.setStrokeColor(col); c.setLineWidth(w); c.strokePath()
            }
            c.addPath(outline); c.setStrokeColor(CGColor(srgbRed: 0.60, green: 0.21, blue: 0.05, alpha: 1)); c.setLineWidth(6.4); c.strokePath()
            c.restoreGState()
            for k in [1.0, -1] { c.addPath(Self.hole(k)); c.setFillColor(CGColor(srgbRed: 0.02, green: 0.008, blue: 0.004, alpha: 1)); c.fillPath() }
        })
        // Arched plates: highest in the middle, a shallow groove towards the edge
        func arch(_ height: Double, _ z: Double, up: Bool) -> Solid {
            var s = Solid()
            s.net(Self.along.map { u in
                let wide = (-12...12).reduce(0) { $0 + Self.half(min(355, max(0.5, u + 2.5 * Double($1)))) } / 25     // the arch does not know the corners
                let w = max(0.05, Self.half(u) - 0.8), ends = pow(max(0, sin(.pi * min(1, max(0, u / 355.5)))), 0.55)
                return (0...28).map { j in
                    let t = (1 - Double(j) / 14) * (up ? 1 : -1), e = min(1, max(0, (1 - abs(t)) * w / 9 - 0.15)), swell = pow(cos(min(1, abs(t) * w / max(1, wide)) * .pi / 2), 1.25)
                    return [Float(u + low), Float(t * w), Float(z + (up ? 1 : -1) * (0.15 + height * ends * swell * e * (2 - e)))]
                }
            }, closed: false, uv: planar)
            return s
        }
        _ = try add(.plate(Self.plan, from: Float(top - 4), to: Float(top), round: 1.7, steps: 4, uv: planar), spruce)
        _ = try add(arch(15.5, top, up: true), spruce)
        let bottom = top - Self.ribs
        _ = try add(.plate(Self.plan, from: Float(bottom - 4), to: Float(bottom), round: 1.7, steps: 4), maple)
        _ = try add(arch(14, bottom - 4, up: false), maple)
        let n = Self.plan.count
        _ = try add(.plate((0..<n).map { i in let a = Self.plan[(i + 1) % n] - Self.plan[(i + n - 1) % n]; return Self.plan[i] + SIMD2(-a.y, a.x) / max(1e-4, simd_length(a)) * 3 }, from: Float(bottom - 1), to: Float(top - 2), round: 0.1, steps: 1), maple)

        // Neck, fingerboard with its round top, nut
        func wide(_ x: Double) -> Double { 12 + 9 * (328 - x) / 270 }
        func boardTop(_ x: Double) -> Double { -1.0 - 4.5 * (328 - x) / 270 }
        var board = Solid()
        let xs = [58.0, 58.01] + (1...12).map { 58 + 270 * Double($0) / 12 }
        board.net(xs.enumerated().map { i, x in
            let w = wide(x), z = boardTop(x)
            var r: [SIMD3<Float>] = (0...16).map { let y = w * (1 - Double($0) / 8); return [Float(x), Float(y), Float(z - (42 - (42 * 42 - y * y).squareRoot()))] }
            r += [[Float(x), Float(-w), Float(z - 11)], [Float(x), Float(w), Float(z - 11)]]
            return i == 0 ? r.map { _ in [Float(x), 0, Float(z - 6)] } : r
        }, closed: true)
        _ = try add(board, ebony)
        var neck = Solid()
        neck.net((0...12).map { i in
            let x = 186 + 148 * Double(i) / 12, w = wide(x) - 0.6, z = boardTop(x) - 9, deep = 13 + 34 * pow(max(0, 1 - Double(i) / 4), 2)
            return (0...16).map { let t = Double($0) / 16 * .pi; return [Float(x), Float(-cos(t) * w), Float(z - pow(sin(t), 0.75) * deep)] }
        }, closed: false)
        _ = try add(neck, maple)
        let nut = ModelEntity(mesh: .generateBox(size: [5, 24, 9], cornerRadius: 1), materials: [ebony]); nut.position = at(330.5, 0, -4.5); root.addChild(nut)

        // Peg box, a little back, with four pegs and the scroll
        let head = Entity(); head.position = at(332, 0, -8); head.orientation = simd_quatf(angle: m * 0.20, axis: [0, 1, 0]); root.addChild(head)
        for k in [1.0, -1] {
            _ = try add(.plate([[0, Float(k * 12)], [0, Float(k * 7)], [70, Float(k * 5)], [70, Float(k * 9)]], from: -20, to: 1, round: 1.2, steps: 3), maple, head)
        }
        _ = try add(.plate([[-2, -11], [72, -8], [72, 8], [-2, 11]], from: -22, to: -12, round: 2, steps: 3), maple, head)
        for (i, x) in [14.0, 30, 46, 60].enumerated() {
            let k = i % 2 == 0 ? 1.0 : -1
            try rod(at(x, -k * 13, -8), at(x, k * 26, -8), 2.8, 3.8, ebony, head)
            let grip = try add(.plate(Model.line(CGPath(ellipseIn: CGRect(x: -9, y: -7, width: 18, height: 14), transform: nil), 1, step: 1.6), from: -2.6, to: 2.6, round: 2.2, steps: 4), ebony, head); grip.position = at(x, k * 32, -8)
        }
        var scroll = Solid()                                   // one and a half turns that get thinner
        scroll.net((0...44).map { i in
            let t = Double(i) / 44, a = -0.5 * .pi + 3.4 * .pi * t, r = 17 * pow(1 - t, 0.8) + 2.5, w = 8 + 10 * t, c = (x: 84.0, z: -9.0), th = 6.5 * (1 - 0.55 * t)
            return (0..<14).map { j in
                let b = Double(j) / 14 * 2 * .pi, q = r + cos(b) * th
                return [Float(c.x - cos(a + .pi / 2) * q * 0.95), Float(sin(b) * w), Float(c.z - sin(a + .pi / 2) * q)]
            }
        }, closed: true)
        _ = try add(scroll, maple, head)
        try rod(at(84, -20, -9), at(84, 20, -9), 5, 5, maple, head)

        // Tailpiece, chin rest on the side of the G string, end button, bridge
        _ = try add(.plate([[-50, 20], [-56, 21], [-150, 11], [-154, 7], [-154, -7], [-150, -11], [-56, -21], [-50, -20]], from: -18, to: -11, round: 3, steps: 4), ebony)
        try rod(at(-150, 0, -16), at(-168, 0, -60), 1.4, 1.4, ebony); try rod(at(-158, 0, -66), at(-174, 0, -66), 5, 6.5, ebony)
        for (i, y) in [16.0, 5.5, -5.5, -16].enumerated() { try rod(at(-60, y, -13), at(-60, y, -4), 1.6, i == 3 ? 3.4 : 1.6, silver) }
        let chin = Model.line(CGPath(ellipseIn: CGRect(x: -48, y: -30, width: 96, height: 60), transform: nil), 1, step: 5)
        var cup = Solid()
        cup.net([(1.0, -4.0), (1.05, 0), (1.0, 3), (0.9, 3.4), (0.6, 0.4), (0.3, -0.8), (0.01, -1)].map { k, z in chin.map { [$0.x * Float(k), $0.y * Float(k), Float(z)] } }, closed: true)
        try { let e = try add(cup, ebony); e.position = at(-118, 58, -24); e.orientation = simd_quatf(angle: m * -0.35, axis: [0, 0, 1]) }()
        let shape = CGMutablePath()
        shape.move(to: CGPoint(x: -20.5, y: 0)); shape.addLine(to: CGPoint(x: -20.5, y: 5)); shape.addCurve(to: CGPoint(x: -19, y: 28), control1: CGPoint(x: -12, y: 12), control2: CGPoint(x: -21, y: 18))
        shape.addQuadCurve(to: CGPoint(x: 19, y: 28), control: CGPoint(x: 0, y: 39)); shape.addCurve(to: CGPoint(x: 20.5, y: 5), control1: CGPoint(x: 21, y: 18), control2: CGPoint(x: 12, y: 12)); shape.addLine(to: CGPoint(x: 20.5, y: 0))
        shape.addLine(to: CGPoint(x: 9, y: 0)); shape.addQuadCurve(to: CGPoint(x: -9, y: 0), control: CGPoint(x: 0, y: 11)); shape.closeSubpath()
        let saddle = ModelEntity(mesh: try Model.mesh(.plate(Model.line(shape, 1, step: 1.5), from: -2, to: 2, round: 0.5, steps: 2)), materials: [pale])
        saddle.position = at(0, 0, top + 14.5); saddle.orientation = simd_quatf(simd_float3x3([0, 1, 0], [0, 0, 1], [1, 0, 0])); root.addChild(saddle)

        // Marks where the first four fingers fall in first position, as teachers stick them on
        var tape = UnlitMaterial(color: NSColor(srgbRed: 0.95, green: 0.92, blue: 0.80, alpha: 1)); tape.blending = .transparent(opacity: 0.75)
        for s in [2.0, 4, 5, 7] {
            let x = ViolinEngine.spot(s), w = wide(x)
            var t = Solid()
            t.net([x - 0.7, x + 0.7].map { x in (0...12).map { let y = w * (1 - Double($0) / 6) * 0.98; return [Float(x), Float(y), Float(boardTop(x) + 0.25 - (42 - (42 * 42 - y * y).squareRoot()))] } }, closed: false)
            _ = try add(t, tape)
        }

        // Strings: nut to bridge, then down to the tailpiece, and into the peg box
        let thread = MeshResource.generateCylinder(height: 1, radius: 1), veil = try Model.veil()
        for i in 0..<4 {
            let k = 1.5 - Double(i), r = Float(0.42 - 0.05 * Double(i)), yb = k * 11.2, yn = k * 5.5
            let zb = 42 - 42.0 - (42 - (42 * 42 - yb * yb).squareRoot()), zn = -(42 - (42 * 42 - yn * yn).squareRoot())
            let a = at(0, yb, zb), b = at(328, yn, zn)
            for (p, q) in [(a, b), (a, at(-58, k * 10.7, -8)), (b, at(346 + 14 * Double(i), k * 2, -14))] {
                let s = ModelEntity(mesh: thread, materials: [i == 3 ? steel : silver]); root.addChild(s)
                Self.span(s, p, q, r)
                if p == a, q == b { strings.append(s) }
            }
            ends.append((a, b))
            let v = ModelEntity(mesh: veil.0, materials: [veil.1]); root.addChild(v); blur.append(v)
        }

        // The bow: x from the hand to the tip, z from the hair to the stick
        let wood = Model.paint(0.34, 0.11, 0.04, rough: 0.3, coat: 1), hair = Model.paint(0.93, 0.91, 0.84, rough: 0.6)
        var stick = Solid()                                    // bent towards the hair, thinner at the tip
        stick.net((0...30).map { i in
            let t = Double(i) / 30, x = -45 + 735 * t, r = 4.3 - 1.6 * t, z = 21 - 13 * sin(.pi * min(1, max(0, t * 1.02)))
            return (0..<12).map { let a = Double($0) / 12 * 2 * .pi; return [Float(x), Float(cos(a) * r), Float(z + sin(a) * r)] }
        }, closed: true)
        _ = try { let e = ModelEntity(mesh: try Model.mesh(stick), materials: [wood]); bow.addChild(e) }()
        func box(_ size: SIMD3<Float>, _ c: SIMD3<Float>, _ mat: any RealityKit.Material, _ r: Float = 1) { let e = ModelEntity(mesh: .generateBox(size: size, cornerRadius: r), materials: [mat]); e.position = c; bow.addChild(e) }
        box([660, 9, 0.8], [345, 0, 0.4], hair, 0.2); box([46, 12, 17], [-8, 0, 8.6], ebony, 2.5); box([9, 12.5, 6], [16, 0, 2.6], silver); box([10, 9, 22], [681, 0, 10], wood, 3)
        box([11, 9.4, 1.6], [681, 0, -0.6], Model.paint(0.92, 0.89, 0.80, rough: 0.4), 0.4)
        try rod([-47, 0, 21], [-60, 0, 21], 4.2, 4.2, silver, bow); try rod([30, 0, 20.3], [95, 0, 16.2], 4.9, 4.7, silver, bow)
    }

    private static func span(_ e: ModelEntity, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ r: Float) {
        let d = b - a, l = max(1e-5, simd_length(d))
        e.position = (a + b) / 2; e.orientation = simd_quatf(from: [0, 1, 0], to: d / l); e.scale = [r, l, r]
    }

    func place(_ v: Violin, grow: Double, aspect: Double) {
        let along = SIMD3<Float>(Float(cos(v.angle)), Float(-sin(v.angle)), 0), up = SIMD3<Float>(Float(sin(v.angle) * v.side), Float(cos(v.angle) * v.side), 0)
        let c = Float(cos(ViolinEngine.tilt)), s = Float(sin(ViolinEngine.tilt)), k = Float(v.mm * max(0.001, grow))
        let out = SIMD3<Float>(0, 0, 1) * c + up * s, y = up * c - SIMD3<Float>(0, 0, 1) * s
        func world(_ p: Vec) -> SIMD3<Float> { [Float(p.x - aspect / 2), Float(0.5 - p.y), 0] }
        root.transform = Transform(scale: SIMD3(repeating: k), rotation: simd_quatf(simd_float3x3(along * m, y, out)), translation: world(v.bridge))
        for i in 0..<4 {
            let (a, b) = ends[i], x = Float(ViolinEngine.spot(v.stops[i]) / ViolinEngine.length), p = a + (b - a) * x, d = p - a, l = simd_length(d)
            let swing = Float(v.press[i] * min(1, 0.35 + abs(v.speed))) * 2.6
            blur[i].isEnabled = swing > 0.2
            if swing > 0.2 { blur[i].transform = Transform(scale: [m * l, swing, 1], rotation: simd_quatf(from: [m, 0, 0], to: d / l), translation: a + [0, 0, 0.4]) }
        }
        bow.isEnabled = v.hand != nil && grow > 0.9
        if let h = v.hand {
            // The stick lies on the strings and goes through the hand, both as the picture shows them; a little nearer to the camera than the strings.
            // The hair lies on the string that is played: the bridge is round, so for every string the bow leans another way.
            let on = world(v.contact), lean = Float(1.5 - min(3, max(0, v.slope))) * 0.21, n = out * cos(lean) + y * sin(lean)
            let eye = SIMD3<Float>(0, 0, Float(Hand3D.focal)), ray = world(h) - eye, slant = simd_dot(ray, n)
            let from = slant < -0.05 ? eye + ray * min(1.15, max(0.6, simd_dot(on - eye, n) / slant)) : world(h)
            let lift = out * Float(v.mm) * 1.2, d = on - from, l = max(1e-4, simd_length(d)), dir = d / l
            let z = simd_normalize(out - dir * simd_dot(out, dir))
            let near = on + lift, back = near - dir * l
            bow.transform = Transform(scale: SIMD3(repeating: k), rotation: simd_quatf(simd_float3x3(dir, simd_cross(z, dir), z)), translation: back)
        }
    }
}

/// What the stage needs to know about the violin, in picture units.
struct Violin {
    var bridge: Vec, contact: Vec, angle: Double, side: Double, mm: Double, hand: Vec?, stops: [Double], press: [Double], speed: Double, slope = 1.5
}

extension ViolinEngine {
    var state: GuitarEngine.State {
        var s = summon.state
        guard playing || s.phase == .opening else { return s }
        if playing {
            s.body = bridge; s.angle = angle; s.side = side; s.nut = Self.length * mm; s.bridge = 0; s.twelfth = s.nut / 2; s.lean = 0
            s.held = State6.none; s.pushed = State6.zero; s.thumbHolds = false
            s.presses = tips.map { p in let x = (p - bridge).dot(along); return bridge + along * x }
            s.violin = Violin(bridge: bridge, contact: contact, angle: angle, side: side, mm: mm, hand: hand, stops: stops, press: press, speed: speed, slope: slope)
        } else {        // being pulled out: where it will be is not known yet, it grows in the middle
            let k = 0.42 / Self.length * s.scale
            s.violin = Violin(bridge: s.body, contact: s.body, angle: s.angle, side: s.side, mm: k, hand: nil, stops: stops, press: press, speed: 0)
        }
        s.byFinger = true
        return s
    }
    private enum State6 { static let none = [Int?](repeating: nil, count: 6), zero = [Double](repeating: 0, count: 6) }
}
