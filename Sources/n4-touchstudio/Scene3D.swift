import AppKit
import CoreVideo
import Metal
import RealityKit
import StudioCore

/// The guitar as a solid thing: RealityKit draws it into a picture with a clear background, and the stage lays that
/// between the video and the player's hands. All lengths are the engine's player units; `Pose` puts it in front of the camera.
@available(macOS 15, *)
@MainActor
final class Scene3D {
    struct Look {
        var state: GuitarEngine.State, grow: Double, aspect: Double
        var swing: [Double]                    // how far each string moves, 0...1
        var frets: [Int], cell: Int?, cellBright: Bool   // where each string is held; the fret of the whole chord, lit
    }

    private let renderer: RealityRenderer, device: MTLDevice
    private let root = Entity(), sun = DirectionalLight(), fill = DirectionalLight(), camera = PerspectiveCamera()
    private var guitars: [Double: Model] = [:], fiddles: [Double: Fiddle] = [:], keybed: Keybed?
    private var textures: [(MTLTexture, IOSurfaceRef)] = [], turn = 0, lastT: Double?
    private var ray: SIMD3<Float> = [-0.6, 1.0, 1.1]        // where the light comes from
    private(set) var size = (w: 0, h: 0), lit = false

    init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let r = try? RealityRenderer() else { return nil }
        device = d; renderer = r
        renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: 0))
        renderer.cameraSettings.antialiasing = .multisample4X
        camera.camera.near = 0.05; camera.camera.far = 6
        camera.camera.fieldOfViewInDegrees = Float(2 * atan(0.5 / Hand3D.focal) * 180 / .pi)
        camera.camera.fieldOfViewOrientation = .vertical
        camera.position = [0, 0, Float(Hand3D.focal)]
        sun.light.intensity = 3200
        var fall = DirectionalLightComponent.Shadow()         // the guitar is a few hand widths of these units: a tight box, for sharp shadows
        fall.shadowProjection = .fixed(zNear: 0.2, zFar: 3.2, orthographicScale: 2.4); fall.depthBias = 0.1
        sun.shadow = fall
        fill.light.intensity = 700
        fill.look(at: .zero, from: [0.9, -0.1, 1.0], relativeTo: nil)
        for e in [root, sun, fill, camera] { renderer.entities.append(e) }
        renderer.activeCamera = camera
        light(nil)
        root.isEnabled = false
        for side in [1.0, -1.0] { guard let m = try? Model(side) else { return nil }; guitars[side] = m; root.addChild(m.root) }
    }

    /// The violin is only built when somebody wants to play it.
    private func fiddle(_ side: Double) -> Fiddle? {
        if let f = fiddles[side] { return f }
        guard let f = try? Fiddle(side) else { return nil }
        fiddles[side] = f; root.addChild(f.root); root.addChild(f.bow)
        return f
    }

    /// The room lights the guitar: what the camera sees is what its varnish and metal reflect, with a window above.
    func light(_ b: CVPixelBuffer?) {
        let W = 256, H = 128
        let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: 0.34, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        if let b, let room = Room(b) {
            c.interpolationQuality = .high; c.setAlpha(0.7)
            for i in 0..<2 {        // in front of the guitar and behind it: only one of them is known, and a room is alike all around
                c.draw(room.small, in: CGRect(x: CGFloat(i) * 128, y: 14, width: 128, height: 100))
            }
            c.setAlpha(1)
            // The brighter side of the picture is where the light comes from.
            let l = min(1, max(-1, Double(room.right - room.left) / Double(max(0.05, room.right + room.left)) * 2.5))
            ray = [Float(l == 0 ? -0.4 : l * 0.9), 1.0, 1.1]
            sun.light.color = NSColor(cgColor: room.tint) ?? .white
            sun.light.intensity = Float(2600 + 4200 * min(1, room.mean * 2))
            lit = true
        }
        for x in [40, 168] {
            c.setFillColor(CGColor(gray: 1, alpha: 0.95)); c.fill(CGRect(x: x, y: 92, width: 46, height: 14))
            c.setFillColor(CGColor(gray: 1, alpha: 0.5)); c.fill(CGRect(x: x + 58, y: 60, width: 5, height: 40))
            // a pale floor and a soft lamp low in front: flat metal looking at the player's desk would be black
            c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [CGColor(gray: 0.9, alpha: 0), CGColor(gray: 0.95, alpha: 0.55), CGColor(gray: 0.9, alpha: 0)] as CFArray, locations: [0, 0.5, 1])!,
                                 start: CGPoint(x: 0, y: 28), end: CGPoint(x: 0, y: 58), options: [])
        }
        if let i = c.makeImage(), let r = try? EnvironmentResource(equirectangular: i) {
            renderer.lighting.resource = r; renderer.lighting.intensityExponent = 0.2
        }
    }

    private func texture(_ w: Int, _ h: Int) -> (MTLTexture, IOSurfaceRef)? {
        if size != (w, h) {
            textures = []; size = (w, h)
            for _ in 0..<4 {
                guard let s = IOSurfaceCreate([kIOSurfaceWidth: w, kIOSurfaceHeight: h, kIOSurfaceBytesPerElement: 4, kIOSurfacePixelFormat: kCVPixelFormatType_32BGRA] as CFDictionary) else { return nil }
                IOSurfaceSetValue(s, kIOSurfaceColorSpace, CGColorSpace(name: CGColorSpace.sRGB)!.copyPropertyList()!)
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: false)
                d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
                guard let t = device.makeTexture(descriptor: d, iosurface: s, plane: 0) else { return nil }
                textures.append((t, s))
            }
        }
        guard !textures.isEmpty else { return nil }
        turn = (turn + 1) % textures.count
        return textures[turn]
    }

    /// Draws every part once, unseen. The graphics chip gets its programs ready then, half a second on a first start,
    /// and not in the moment the guitar is pulled open.
    func warm(_ i: Instrument = .guitar) {
        if i == .keys {
            let l = KeyLayout(first: 36, count: 61)
            var s = GuitarEngine.State()
            s.phase = .playing; s.keys = Keyboard(layout: l, corner: Vec(0.12, 0.8), mm: 0.00128, down: [60, 61], over: [62, 63])
            draw(Look(state: s, grow: 1, aspect: 4.0 / 3, swing: [0, 0, 0, 0, 0, 0], frets: [0, 0, 0, 0, 0, 0], cell: nil, cellBright: true), width: 640, height: 480, now: 0) { _ in }
            lastT = nil
            return
        }
        if i == .violin {
            for side in [1.0, -1.0] {
                var s = GuitarEngine.State()
                s.phase = .playing; s.violin = Violin(bridge: Vec(0.6, 0.6), contact: Vec(0.63, 0.6), angle: side > 0 ? 0 : .pi, side: side, mm: 0.00128, hand: Vec(0.4, 0.8), stops: [0, 0, 0, 0], press: [1, 1, 1, 1], speed: 0.5)
                draw(Look(state: s, grow: 1, aspect: 4.0 / 3, swing: [0, 0, 0, 0, 0, 0], frets: [0, 0, 0, 0, 0, 0], cell: nil, cellBright: true), width: 640, height: 480, now: 0) { _ in }
            }
            lastT = nil
            return
        }
        for side in [1.0, -1.0] {
            var s = GuitarEngine.State()
            s.phase = .playing; s.body = Vec(0.6, 0.6); s.nut = 0.7; s.bridge = GuitarEngine.bridge; s.side = side; s.angle = side > 0 ? -0.2 : .pi + 0.2
            draw(Look(state: s, grow: 1, aspect: 4.0 / 3, swing: [1, 1, 1, 0, 0, 0], frets: [3, 3, 3, 3, 3, 3], cell: 3, cellBright: true), width: 640, height: 480, now: 0) { _ in }
        }
        lastT = nil
    }

    /// Draws one picture; `done` comes on the main thread when it is ready to be shown, nil if that failed.
    func draw(_ l: Look, width: Int, height: Int, now: Double, done: @escaping @MainActor (IOSurfaceRef?) -> Void) {
        let s = l.state
        guard let (t, surface) = texture(width, height), let out = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: t)) else { done(nil); return }
        let p = Pose(body: s.body, angle: s.angle, side: s.side, nut: s.nut, bridge: s.bridge, board: GuitarEngine.boardStart * s.scale, lean: s.lean, aspect: l.aspect)
        for (side, m) in guitars { m.root.isEnabled = side == s.side && s.violin == nil && s.keys == nil; if m.root.isEnabled { m.place(p, l, now) } }
        if let v = s.violin { fiddle(v.side)?.place(v, grow: l.grow, aspect: l.aspect) }
        for (side, f) in fiddles { f.root.isEnabled = side == s.violin?.side; if !f.root.isEnabled { f.bow.isEnabled = false } }
        let dt = min(0.1, max(0.001, now - (lastT ?? now))); lastT = now
        if let k = s.keys {
            if keybed?.layout != k.layout, let new = try? Keybed(k.layout) { keybed?.root.removeFromParent(); keybed = new; root.addChild(new.root) }
            keybed?.place(k, grow: l.grow, aspect: l.aspect, dt: dt)
        }
        keybed?.root.isEnabled = s.keys != nil
        if var fall = sun.shadow, (fall.depthBias > 0.2) != (s.keys != nil) { fall.depthBias = s.keys != nil ? 0.8 : 0.1; sun.shadow = fall }   // wide flat keys would shade themselves in stripes
        root.isEnabled = true
        let c = p.point((p.nut + p.bridge) / 2, 0), middle: SIMD3<Float> = s.keys == nil ? [Float(c.x), Float(c.y), Float(c.z)] : [Float(s.body.x - l.aspect / 2), Float(0.5 - s.body.y), -0.1]
        sun.look(at: middle, from: middle + ray, relativeTo: nil)       // its shadows are only worked out in a box around where it looks
        struct Ready: @unchecked Sendable { let s: IOSurfaceRef }
        let ready = Ready(s: surface)
        do {
            try renderer.updateAndRender(deltaTime: dt, cameraOutput: out, onComplete: { _ in DispatchQueue.main.async { MainActor.assumeIsolated { done(ready.s) } } })
        } catch { done(nil) }
    }
}

/// The camera picture, very small: colours and brightness of the room.
struct Room {
    let small: CGImage, tint: CGColor, mean: Double, left: Double, right: Double
    init?(_ b: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_32BGRA, let base = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b), n = 16, m = 12
        var out = [UInt8](repeating: 255, count: n * m * 4), sum = [0.0, 0.0, 0.0], side = [0.0, 0.0]
        for r in 0..<m { for c in 0..<n {
            var v = [0, 0, 0]
            for i in 0..<8 { for j in 0..<8 {
                let q = base + (r * h / m + i * h / m / 8) * row + (c * w / n + j * w / n / 8) * 4
                for k in 0..<3 { v[k] += Int(q[2 - k]) }
            } }
            for k in 0..<3 { out[(r * n + (n - 1 - c)) * 4 + k] = UInt8(v[k] / 64); sum[k] += Double(v[k]) / 64 / 255 / Double(n * m) }
            side[c < n / 2 ? 1 : 0] += Double(v[1]) / 64 / 255 / Double(n * m / 2)          // mirrored
        } }
        guard let p = CGDataProvider(data: Data(out) as CFData),
              let i = CGImage(width: n, height: m, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        small = i; mean = (sum[0] + sum[1] + sum[2]) / 3; left = side[0]; right = side[1]
        let top = max(0.05, sum.max()!)                 // the colour of the light, half as strong as measured: walls have a colour too
        tint = CGColor(srgbRed: 0.5 + 0.5 * sum[0] / top, green: 0.5 + 0.5 * sum[1] / top, blue: 0.5 + 0.5 * sum[2] / top, alpha: 1)
    }
}

/// The parts of the guitar. x towards the nut (mirrored for a neck to the left), y towards the low E, z out of the strings.
@available(macOS 15, *)
@MainActor
final class Model {
    let root = Entity()
    private let m: Float                                // -1: mirrored
    private let u = GuitarArt.unit, mm = 0.76 / 648     // a real scale is 648 mm
    private let bridge = Entity(), neck = Entity(), board = Entity(), head = Entity()
    private var frets: [ModelEntity] = [], inlays: [(Int, ModelEntity)] = [], still: [ModelEntity] = [], live: [ModelEntity] = [], beyond: [ModelEntity] = [], blur: [ModelEntity] = []
    private var posts: [SIMD3<Float>] = [], cell: ModelEntity, nutBone: ModelEntity
    private var built = 0.0                             // neck length the wood was made for
    private var boardLook: PhysicallyBasedMaterial, maple: PhysicallyBasedMaterial
    private let fretTop = -0.0022, boardTop = -0.0040, boardThick = 0.0065, neckThick = 0.0225

    static func mesh(_ s: Solid) throws -> MeshResource {
        var d = MeshDescriptor()
        d.positions = .init(s.points); d.normals = .init(s.normals); d.textureCoordinates = .init(s.uv); d.primitives = .triangles(s.corners)
        return try MeshResource.generate(from: [d])
    }
    static func paint(_ r: Double, _ g: Double, _ b: Double, rough: Float, metal: Float = 0, coat: Float = 0) -> PhysicallyBasedMaterial {
        var p = PhysicallyBasedMaterial()
        p.baseColor = .init(tint: NSColor(srgbRed: r, green: g, blue: b, alpha: 1)); p.roughness = .init(floatLiteral: rough); p.metallic = .init(floatLiteral: metal)
        p.clearcoat = .init(floatLiteral: coat); p.clearcoatRoughness = 0.06
        return p
    }
    static func texture(_ w: Int, _ h: Int, _ f: (CGContext) -> Void) throws -> TextureResource {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        f(c)
        return try TextureResource(image: c.makeImage()!, options: .init(semantic: .color))
    }
    /// Points all along a path, evenly spaced, in player units.
    static func line(_ p: CGPath, _ k: Double, step: Double = 0.006) -> [SIMD2<Float>] {
        var out: [CGPoint] = [], last = CGPoint.zero
        func add(_ q: CGPoint) {
            let d = hypot(q.x - last.x, q.y - last.y), n = max(1, Int(d / step))
            for i in 1...n { let t = CGFloat(i) / CGFloat(n); out.append(CGPoint(x: last.x + (q.x - last.x) * t, y: last.y + (q.y - last.y) * t)) }
            last = q
        }
        p.flattened(threshold: 0.0004).applyWithBlock { e in
            let e = e.pointee
            switch e.type { case .moveToPoint: last = e.points[0]; out.append(last); case .addLineToPoint: add(e.points[0]); case .closeSubpath: if let f = out.first { add(f) }; default: break }
        }
        var clean: [SIMD2<Float>] = []
        for q in out { let v = SIMD2(Float(q.x * k), Float(q.y * k)); if clean.isEmpty || simd_distance(clean.last!, v) > 0.0012 { clean.append(v) } }
        while clean.count > 3, simd_distance(clean.first!, clean.last!) < 0.0012 { clean.removeLast() }
        return clean
    }

    private func solid(_ s: Solid, _ mat: any RealityKit.Material, _ parent: Entity? = nil, shadow: Bool = true) throws -> ModelEntity {
        let e = ModelEntity(mesh: try Self.mesh(m < 0 ? s.mirrored : s), materials: [mat])
        if !shadow { e.components.set(GroundingShadowComponent(castsShadow: false)) }
        (parent ?? root).addChild(e)
        return e
    }
    private func at(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Float> { [m * Float(x), Float(y), Float(z)] }

    init(_ side: Double) throws {
        m = Float(side)
        let chrome = Self.paint(0.86, 0.87, 0.90, rough: 0.16, metal: 1), cream = Self.paint(0.90, 0.84, 0.68, rough: 0.35, coat: 0.6), black = Self.paint(0.035, 0.035, 0.04, rough: 0.3, coat: 0.8)
        boardLook = Self.paint(1, 1, 1, rough: 0.55)
        boardLook.baseColor.texture = .init(try Self.texture(1024, 128) { c in
            c.setFillColor(CGColor(srgbRed: 0.20, green: 0.105, blue: 0.065, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1024, height: 128))
            var seed: UInt64 = 5
            func any() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
            for _ in 0..<420 {          // pores of rosewood
                let y = any() * 128, x = any() * 1024, d = any()
                c.setStrokeColor(d > 0.5 ? CGColor(srgbRed: 0.34, green: 0.19, blue: 0.11, alpha: 0.35) : CGColor(srgbRed: 0.07, green: 0.03, blue: 0.02, alpha: 0.5)); c.setLineWidth(0.6 + any())
                c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x + 30 + any() * 160, y: y + (any() - 0.5) * 5)); c.strokePath()
            }
        })
        maple = Self.paint(0.80, 0.56, 0.30, rough: 0.35, coat: 0.7)
        var glow = UnlitMaterial(color: NSColor(srgbRed: 1, green: 0.70, blue: 0.22, alpha: 1)); glow.blending = .transparent(opacity: 0.42)
        cell = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [glow])
        nutBone = ModelEntity(mesh: .generateBox(size: 1), materials: [Self.paint(0.93, 0.91, 0.83, rough: 0.4)])

        // Body: sunburst under varnish, all edges round
        let k = u, box = (x: -0.62, y: -0.42, w: 1.10, h: 0.84)
        func planar(_ p: SIMD3<Float>) -> SIMD2<Float> { [Float((Double(p.x) / k - box.x) / box.w), Float((Double(p.y) / k - box.y) / box.h)] }
        var lacquer = Self.paint(1, 1, 1, rough: 0.32, coat: 1)
        lacquer.baseColor.texture = .init(try Self.texture(1100, 840) { c in
            c.scaleBy(x: 1000, y: 1000); c.translateBy(x: -box.x, y: -box.y)
            GuitarArt.drawSunburst(c)
            // dark towards the edge, as it is sprayed
            for (w, a) in [(0.10, 0.10), (0.075, 0.14), (0.05, 0.20), (0.03, 0.30)] { c.addPath(GuitarArt.body()); c.setStrokeColor(CGColor(srgbRed: 0.05, green: 0.005, blue: 0.01, alpha: a)); c.setLineWidth(w); c.strokePath() }
        })
        let bodyTop = -0.0125, bodyThick = 45 * mm
        _ = try solid(.plate(Self.line(GuitarArt.body(), k), from: Float(bodyTop - bodyThick), to: Float(bodyTop), round: 0.011, steps: 7, uv: planar), lacquer)

        let guardTop = bodyTop + 0.0024
        let plastic = Self.line(GuitarArt.pickguard(), k), middle = plastic.reduce(SIMD2<Float>(0, 0), +) / Float(plastic.count)
        _ = try solid(.plate(plastic, from: Float(bodyTop - 0.001), to: Float(guardTop - 0.0007), round: 0.0006, steps: 2), cream)       // three layers, the white one shows at the edge
        _ = try solid(.plate(plastic.map { let d = $0 - middle; return $0 - d / max(0.001, simd_length(d)) * 0.0022 }, from: Float(bodyTop), to: Float(guardTop), round: 0.0006, steps: 2), black)
        func round(_ w: Double, _ h: Double, _ r: Double, _ x: Double, _ y: Double) -> [SIMD2<Float>] {
            Self.line(CGPath(roundedRect: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil), 1, step: 0.02)
        }
        let e = GuitarEngine.spacing * 2.5
        for x in [0.085 * k, -0.095 * k] {
            _ = try solid(.plate(round(0.040, 2 * e + 0.034, 0.007, x, 0), from: Float(bodyTop - 0.001), to: Float(bodyTop + 0.0036), round: 0.001, steps: 2), black)
            _ = try solid(.plate(round(0.028, 2 * e + 0.020, 0.0055, x, 0), from: Float(bodyTop), to: Float(bodyTop + 0.0066), round: 0.002, steps: 4), cream)
            let pole = try Self.mesh(.turned([[0, 0], [0.0032, 0], [0.0032, 0.0008], [0.0026, 0.0011], [0, 0.0011]], around: 16))
            for i in 0..<6 {
                let p = ModelEntity(mesh: pole, materials: [chrome]); p.position = at(x, (2.5 - Double(i)) * GuitarEngine.spacing * 0.97, bodyTop + 0.0066); root.addChild(p)
            }
        }
        // Knobs with a skirt, a switch, strap buttons
        let knob: [SIMD2<Float>] = [[0, 0], [0.0175, 0], [0.0175, 0.0015], [0.0120, 0.0045], [0.0112, 0.0125], [0.0100, 0.0138], [0, 0.0138]]
        for (x, y) in [(-0.20, -0.265), (-0.30, -0.235), (-0.385, -0.18)] { try solid(.turned(knob), cream).position = at(x * k, y * k, bodyTop) }
        let lever = try solid(.turned([[0, 0], [0.0018, 0], [0.0018, 0.012], [0.0036, 0.014], [0.0036, 0.018], [0.002, 0.0205], [0, 0.0205]], around: 16), cream)
        lever.position = at(-0.075 * k, -0.215 * k, guardTop); lever.orientation = simd_quatf(angle: 0.35, axis: [0, 1, 0])
        let button: [SIMD2<Float>] = [[0, 0], [0.004, 0], [0.004, 0.006], [0.0085, 0.008], [0.0085, 0.010], [0, 0.011]]
        let end = try solid(.turned(button), chrome); end.position = at(-0.565 * k, 0, bodyTop - bodyThick / 2); end.orientation = simd_quatf(from: [0, 0, 1], to: [-m, 0, 0])
        let horn = try solid(.turned(button), chrome); horn.position = at(0.375 * k, 0.312 * k, bodyTop - bodyThick / 2); horn.orientation = simd_quatf(from: [0, 0, 1], to: simd_normalize([m * 0.6, 1, 0]))

        // Bridge: a plate with a wall, six saddles with two screws
        root.addChild(bridge)
        _ = try solid(.plate(round(0.044, 2 * e + 0.030, 0.003, -0.010, 0), from: Float(bodyTop - 0.001), to: Float(bodyTop + 0.0022), round: 0.0008, steps: 2), chrome, bridge)
        _ = try solid(.plate(round(0.004, 2 * e + 0.030, 0.0015, -0.030, 0), from: Float(bodyTop), to: Float(bodyTop + 0.0095), round: 0.001, steps: 2), chrome, bridge)
        for i in 0..<6 {
            let y = (2.5 - Double(i)) * GuitarEngine.spacing
            _ = try solid(.plate(round(0.020, 0.0150, 0.002, -0.009, y), from: Float(bodyTop + 0.0022), to: -0.0006, round: 0.0016, steps: 3), chrome, bridge)
            for d in [-0.0045, 0.0045] { try solid(.turned([[0, 0], [0.0016, 0], [0.0016, 0.0022], [0, 0.0026]], around: 10), black, bridge).position = at(-0.013, y + d, -0.0010) }
        }

        // Neck: wood is made to length in `carve`
        root.addChild(neck); neck.addChild(board)
        let wire = try Self.mesh({
            var s = Solid()
            let rows: [[SIMD3<Float>]] = [-1, 1].map { (y: Float) in (0...8).map { let a = Float($0) / 8 * .pi; return SIMD3(cos(a) * -0.0016, y, sin(a) * 0.0019) } }
            s.net(rows, closed: false)
            return s
        }())
        for _ in 1...22 { let f = ModelEntity(mesh: wire, materials: [chrome]); neck.addChild(f); frets.append(f) }
        let pearl = Self.paint(0.93, 0.92, 0.88, rough: 0.2, coat: 0.8), dot = try Self.mesh(.turned([[0, 0], [0.0052, 0], [0.0050, 0.0003], [0, 0.0003]], around: 24))
        for f in [3, 5, 7, 9, 12, 12, 15, 17, 19, 21] { let d = ModelEntity(mesh: dot, materials: [pearl]); neck.addChild(d); inlays.append((f, d)) }
        neck.addChild(nutBone); neck.addChild(cell)

        // Head: lies a little deeper, with posts, keys and the name
        root.addChild(head)
        let hz = -0.0095
        _ = try solid(.plate(Self.line(GuitarArt.headstock(), k), from: Float(hz - 0.0165), to: Float(hz), round: 0.003, steps: 4), Self.paint(0.10, 0.018, 0.022, rough: 0.3, coat: 1), head)
        for i in 0..<6 {
            let x = (1.075 + 0.048 * Double(i)) * k, y = (0.118 - 0.0055 * Double(i)) * k
            try solid(.turned([[0, 0], [0.0072, 0], [0.0072, 0.0012], [0.0040, 0.0016], [0.0034, 0.0075], [0.0038, 0.0110], [0, 0.0114]], around: 20), chrome, head).position = at(x, y - 0.031 * k, hz)
            let key = try solid(.plate(round(0.0165, 0.016, 0.006, 0, 0), from: -0.0030, to: 0.0030, round: 0.0022, steps: 4), chrome, head); key.position = at(x, y + 0.022 * k, hz - 0.008)
            let stem = try solid(.turned([[0, 0], [0.0018, 0], [0.0018, 0.020], [0, 0.020]], around: 10), chrome, head); stem.position = at(x, y - 0.006 * k, hz - 0.008); stem.orientation = simd_quatf(from: [0, 0, 1], to: [0, 1, 0])
            posts.append(at(x, y - 0.031 * k, hz + 0.0060))
        }
        let name = ModelEntity(mesh: .generateText("n4", extrusionDepth: 0.0006, font: .systemFont(ofSize: 0.040, weight: .heavy)), materials: [Self.paint(0.93, 0.86, 0.62, rough: 0.25, metal: 0.8)])
        name.position = at(m > 0 ? 1.19 * k : 1.29 * k, -0.045 * k, hz); head.addChild(name)

        // Strings: from the nut to the fret still, from the fret to the bridge moving; wound ones are thicker and warmer
        let thread = MeshResource.generateCylinder(height: 1, radius: 1)
        let (spindle, veil) = try Self.veil()
        for i in 0..<6 {
            let steel = i < 3 ? Self.paint(0.80, 0.72, 0.58, rough: 0.34, metal: 1) : Self.paint(0.90, 0.90, 0.92, rough: 0.22, metal: 1)
            for (list, parent) in [(\Model.still, root), (\Model.live, root), (\Model.beyond, root)] as [(ReferenceWritableKeyPath<Model, [ModelEntity]>, Entity)] {
                let s = ModelEntity(mesh: thread, materials: [steel]); parent.addChild(s); self[keyPath: list].append(s)
            }
            let b = ModelEntity(mesh: spindle, materials: [veil]); root.addChild(b); blur.append(b)
        }

        // The guitar's shadow on whatever is behind it
        let dark = try Self.texture(420, 360) { c in
            c.scaleBy(x: 300, y: 300); c.translateBy(x: 0.80, y: 0.58)
            c.setShadow(offset: .zero, blur: 34, color: CGColor(gray: 0, alpha: 0.75)); c.addPath(GuitarArt.body()); c.setFillColor(CGColor(gray: 0, alpha: 0.6)); c.fillPath()
        }
        var soft = UnlitMaterial(applyPostProcessToneMap: false); soft.color = .init(tint: .white, texture: .init(dark)); soft.blending = .transparent(opacity: 0.55)
        let shade = ModelEntity(mesh: .generatePlane(width: Float(1.4 * k), height: Float(1.2 * k)), materials: [soft])
        shade.position = at((-0.80 + 0.70) * k, (-0.58 + 0.60) * k - 0.03, bodyTop - bodyThick - 0.03); shade.scale = [m, 1, 1]
        if m > 0 { root.addChild(shade) } else { soft.faceCulling = .none; shade.model?.materials = [soft]; root.addChild(shade) }
    }

    /// What a swinging string looks like: a thin spindle one long and two wide, brightest where the string turns round.
    static func veil() throws -> (MeshResource, UnlitMaterial) {
        let haze = try texture(4, 64) { c in
            for y in 0..<64 { let v = abs(Double(y) - 31.5) / 32, a = min(0.55, 0.13 / sqrt(max(0.02, 1 - v * v))); c.setFillColor(CGColor(srgbRed: 1, green: 0.93, blue: 0.78, alpha: a)); c.fill(CGRect(x: 0, y: y, width: 4, height: 1)) }
        }
        var spindle = Solid()
        spindle.net([-1.0, 1.0].map { (s: Float) in (0...24).map { let x = Float($0) / 24; return [x, s * sin(x * .pi), 0] } }, closed: false)
        for i in spindle.uv.indices { spindle.uv[i] = [spindle.points[i].x, i < 25 ? 0 : 1] }
        spindle.normals = spindle.normals.map { _ in [0, 0, 1] }
        var veil = UnlitMaterial(applyPostProcessToneMap: false); veil.color = .init(tint: .white, texture: .init(haze)); veil.blending = .transparent(opacity: 1.0); veil.faceCulling = .none
        return (try mesh(spindle), veil)
    }

    private static func gap(_ x: Double, _ nut: Double, _ bridge: Double) -> Double { GuitarEngine.spacing * (1 + (GuitarEngine.nutWidth - 1) * (x - bridge) / (nut - bridge)) }

    /// Fretboard and neck for this length.
    private func carve(_ nut: Double, _ bridge: Double, _ start: Double) throws {
        built = nut
        for c in Array(board.children) { c.removeFromParent() }
        func half(_ x: Double) -> Double { 2.5 * Self.gap(x, nut, bridge) + 0.0095 }
        let a = half(start), b = half(nut), end = nut + 0.004
        let edge: [SIMD2<Float>] = [[Float(start), Float(-a)], [Float(end), Float(-b)], [Float(end), Float(b)], [Float(start), Float(a)]]
        _ = try solid(.plate(edge, from: Float(boardTop - boardThick), to: Float(boardTop), round: 0.0012, steps: 3, uv: { [Float((Double($0.x) - start) / (end - start)), $0.y / Float(2 * a) + 0.5] }), boardLook, board)
        // The neck behind it: half round, blending into the heel
        var wood = Solid()
        let top = boardTop - boardThick, rows = 14
        wood.net((0...rows).map { i in
            let x = start - 0.02 + (end + 0.006 - start + 0.02) * Double(i) / Double(rows), w = half(max(start, x)) - 0.0006
            return (0...16).map { let t = Double($0) / 16 * .pi; return [Float(x), Float(-cos(t) * w), Float(top - pow(sin(t), 0.7) * (neckThick - boardThick))] }
        }, closed: false)
        _ = try solid(wood, maple, board)
    }

    /// A string between two places.
    private func span(_ e: ModelEntity, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ r: Float) {
        let d = b - a, l = max(1e-5, simd_length(d))
        e.position = (a + b) / 2; e.orientation = simd_quatf(from: [0, 1, 0], to: d / l); e.scale = [r, l, r]
    }

    func place(_ p: Pose, _ look: Scene3D.Look, _ now: Double) {
        let s = look.state.scale, nut = p.nut / s, br = p.bridge / s, start = p.board / s
        func v(_ a: Vec3) -> SIMD3<Float> { [Float(a.x), Float(a.y), Float(a.z)] }
        root.transform = Transform(scale: SIMD3(repeating: Float(s * max(0.001, look.grow))), rotation: simd_quatf(simd_float3x3(v(p.along) * m, v(p.up), v(p.out))), translation: v(p.at))
        if abs(nut / max(0.01, built) - 1) > 0.02 { try? carve(nut, br, start) }
        board.scale = [Float((nut - start) / (built - start)), 1, 1]; board.position.x = m * Float(start - start * (nut - start) / (built - start))
        bridge.position.x = m * Float(br); head.position.x = m * Float(nut - u)
        func wire(_ f: Int) -> Double { nut - (nut - br) * (1 - pow(2, -Double(f) / 12)) }
        for (i, f) in frets.enumerated() {
            let x = wire(i + 1)
            f.isEnabled = x > start + 0.002
            f.position = at(x, 0, boardTop - 0.0001); f.scale = [1, Float(2.5 * Self.gap(x, nut, br) + 0.0088), 1]
        }
        var twelve = 1.0
        for (f, d) in inlays {
            let x = (wire(f) + wire(f - 1)) / 2
            var y = 0.0
            if f == 12 { y = twelve * Self.gap(x, nut, br) * 1.5; twelve = -1 }
            d.isEnabled = x > start + 0.006; d.position = at(x, y, boardTop - 0.0001)
        }
        let wide = 2.5 * Self.gap(nut, nut, br)
        nutBone.position = at(nut + 0.0025, 0, boardTop + 0.0002); nutBone.scale = [0.005, Float(2 * wide + 0.018), 0.0066]
        cell.isEnabled = look.cell != nil
        if let f = look.cell {
            let a = wire(f), b = wire(f - 1)
            cell.position = at((a + b) / 2, 0, boardTop + 0.0004); cell.scale = [Float(b - a), Float(2 * wide + 0.016), 1]
            cell.components.set(OpacityComponent(opacity: look.cellBright ? 1 : 0.45))
        }
        for i in 0..<6 {
            let y = 2.5 - Double(i), r = Float(0.00175 - 0.00017 * Double(i))
            let a = at(br, y * Self.gap(br, nut, br), 0), n = at(nut, y * Self.gap(nut, nut, br), 0)
            var stop = n
            let f = look.frets[i]
            if f > 0 {
                let x = wire(f)
                stop = at(x, (y - look.state.pushed[i]) * Self.gap(x, nut, br), fretTop + Double(r))        // bent: pushed along the fret
                still[i].isEnabled = true; span(still[i], n, stop, r)
            } else { still[i].isEnabled = false }
            let swing = Float(min(1, look.swing[i])) * 0.0072 * (1.15 - 0.07 * Float(i)), moving = swing > r * 0.9
            live[i].isEnabled = true
            span(live[i], a, stop, moving ? r * 0.55 : r)          // thinner in the middle of where it swings
            blur[i].isEnabled = moving
            if moving {
                let d = stop - a, l = simd_length(d)
                let q = simd_quatf(from: [m, 0, 0], to: d / l)
                blur[i].transform = Transform(scale: [m * l, swing + r, 1], rotation: q, translation: a + [0, 0, Float(0.0006)])
            }
            span(beyond[i], n, head.position + posts[i], r)
        }
    }
}

/// n4-touchstudio --guitar out.png [turn in degrees] [room photo] [--left] [--violin | --keys]: one instrument alone, for pictures of it and to look at its light.
@available(macOS 15, *)
@MainActor
func guitarPicture(_ out: String, turn: Double, room: String?, left: Bool, _ i: Instrument) async {
    guard let scene = Scene3D() else { print("no graphics"); exit(1) }
    let ci = CIContext(), W = 1920, H = 1080
    if let room, let i = CIImage(contentsOf: URL(fileURLWithPath: room)) {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(i.extent.width), Int(i.extent.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &b)
        ci.render(i, to: b!); scene.light(b)
    }
    var s = GuitarEngine.State()
    s.phase = .playing; s.body = Vec(0.62, 0.60); s.angle = -0.16; s.nut = 0.86; s.bridge = GuitarEngine.bridge * 1.15; s.scale = 1.15; s.byFinger = true; s.lean = tan(turn * .pi / 180)
    if left { s.body.x = Double(W) / Double(H) - s.body.x; s.angle = .pi - s.angle; s.side = -1 }
    if i == .keys {
        let n = KeyLayout(first: 36, count: 61), k = 0.0018, a = Double(W) / Double(H)
        s.keys = Keyboard(layout: n, corner: Vec(a / 2 - n.width * k / 2, 0.68), mm: k, down: [60, 63, 67], over: [72, 75]); s.body = Vec(a / 2, 0.6)
    }
    if i == .violin {
        let b = Vec(0.62, 0.66), a = -0.12, k = 0.00215, side = left ? -1.0 : 1.0
        func flip(_ v: Vec) -> Vec { left ? Vec(Double(W) / Double(H) - v.x, v.y) : v }
        s.violin = Violin(bridge: flip(b), contact: flip(b + Vec(cos(a), sin(a)) * (ViolinEngine.bowAt * k)), angle: left ? .pi - a : a, side: side, mm: k, hand: flip(Vec(0.36, 0.93)), stops: [0, 0, 2, 0], press: [0, 0, 1, 0], speed: 0.5)
    }
    let l = Scene3D.Look(state: s, grow: 1, aspect: Double(W) / Double(H), swing: [0, 0.9, 0.6, 0.3, 0, 0], frets: [0, 2, 2, 1, 0, 0], cell: nil, cellBright: true)
    for i in 0..<3 {        // the first pictures come before everything is loaded
        let p: IOSurfaceRef? = await withCheckedContinuation { c in scene.draw(l, width: W, height: H, now: Double(i) / 60) { c.resume(returning: $0) } }
        guard let p, i == 2 else { continue }
        let g = CIImage(ioSurface: p).composited(over: CIImage(color: CIColor(red: 0.62, green: 0.60, blue: 0.58)).cropped(to: CGRect(x: 0, y: 0, width: W, height: H)))
        try? ci.writePNGRepresentation(of: g, to: URL(fileURLWithPath: out), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}
