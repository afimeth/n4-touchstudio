import AppKit
import RealityKit
import StudioCore

/// What the stage needs to know about the keyboard.
struct Keyboard {
    var layout: KeyLayout, corner: Vec, mm: Double, down: Set<Int>, over: Set<Int>
}

/// The keyboard as a solid thing, built in millimetres: x from its left end, y from the front edge backwards, z up from the white keys.
@available(macOS 15, *)
@MainActor
final class Keybed {
    let root = Entity(), layout: KeyLayout
    private struct Key { let hinge: Entity, body: ModelEntity, black: Bool; var depth = 0.0, look = 0 }
    private var keys: [Int: Key] = [:]
    private let whites: [any RealityKit.Material], blacks: [any RealityKit.Material]

    init(_ l: KeyLayout) throws {
        layout = l
        let W = Float(l.width), L = Float(KeyLayout.length)
        whites = [Model.paint(0.93, 0.925, 0.90, rough: 0.22, coat: 0.8), Model.paint(0.86, 0.90, 0.95, rough: 0.22, coat: 0.8), Model.paint(1.0, 0.62, 0.20, rough: 0.25, coat: 0.8)]
        blacks = [Model.paint(0.022, 0.022, 0.025, rough: 0.28, coat: 0.6), Model.paint(0.07, 0.09, 0.13, rough: 0.28, coat: 0.6), Model.paint(0.72, 0.30, 0.04, rough: 0.28, coat: 0.6)]
        // White keys all look alike, so do the black ones: one mesh each.
        func box(_ w: Float, _ y0: Float, _ y1: Float, _ z0: Float, _ z1: Float, _ r: Float) throws -> MeshResource {
            try Model.mesh(.plate([[-w / 2, y0 - L], [w / 2, y0 - L], [w / 2, y1 - L], [-w / 2, y1 - L]], from: z0, to: z1, round: r, steps: 3))
        }
        let white = try box(Float(KeyLayout.white) - 0.9, 0, L, -19, 0, 0.9)
        var top = Solid()                                          // narrower at the top, its front sloping
        let w = Float(KeyLayout.blackWidth) / 2, b0 = L - Float(KeyLayout.blackLength) - L, h = Float(KeyLayout.blackHeight)
        func ring(_ i: Float, _ front: Float, _ z: Float) -> [SIMD3<Float>] { [[-w + i, b0 + front, z], [w - i, b0 + front, z], [w - i, 0, z], [-w + i, 0, z]] }
        for (a, b) in [(ring(0, 0, -8), ring(0, 0, 1)), (ring(0, 0, 1), ring(0.9, 5, h - 1)), (ring(0.9, 5, h - 1), ring(1.8, 6.5, h))] {      // flat sides, so every side has its own corners
            for j in 0..<4 { let k = (j + 1) % 4; top.net([[a[j], a[k]], [b[j], b[k]]], closed: false) }
        }
        top.face(ring(1.8, 6.5, h).map { [$0.x, $0.y] }, z: h, up: true)
        let black = try Model.mesh(top)
        for m in l.first...l.last {
            let isBlack = KeyLayout.isBlack(m), hinge = Entity(), e = ModelEntity(mesh: isBlack ? black : white, materials: [(isBlack ? blacks : whites)[0]])
            hinge.position = [Float(l.x(m)), L, 0]; hinge.addChild(e); root.addChild(hinge)
            keys[m] = Key(hinge: hinge, body: e, black: isBlack)
        }

        // Case: a tray under the keys, ends, and a panel behind them
        let shell = Model.paint(0.045, 0.047, 0.055, rough: 0.42, coat: 0.3), felt = Model.paint(0.45, 0.03, 0.04, rough: 0.95)
        func put(_ size: SIMD3<Float>, _ c: SIMD3<Float>, _ mat: any RealityKit.Material, _ r: Float = 2) { let e = ModelEntity(mesh: .generateBox(size: size, cornerRadius: r), materials: [mat]); e.position = c; root.addChild(e) }
        put([W + 44, L + 82, 12], [W / 2, L / 2 + 33, -34], shell, 4)
        put([W + 44, 7, 16], [W / 2, -4.5, -31], shell, 3)
        for x in [-11.5, W + 11.5] { put([21, L + 82, 40], [x, L / 2 + 33, -16], shell, 4) }
        put([W, 3, 5], [W / 2, L + 1.5, 1], felt, 1)
        put([W + 44, 70, 42], [W / 2, L + 39, -9], shell, 4)
        let glow = UnlitMaterial(color: NSColor(srgbRed: 1, green: 0.62, blue: 0.20, alpha: 1))
        put([min(120, W * 0.2), 1.6, 0.6], [W / 2, L + 14, 12.2], glow, 0.3)
        for i in 0..<4 {
            let e = ModelEntity(mesh: try Model.mesh(.turned([[0, 0], [8, 0], [7.4, 9], [6.6, 10], [0, 10]])), materials: [Model.paint(0.16, 0.16, 0.18, rough: 0.35, coat: 0.5)])
            e.position = [W - 30 - 26 * Float(i), L + 42, 12]; root.addChild(e)
            put([1.2, 5.5, 0.6], [W - 30 - 26 * Float(i), L + 45, 22.2], glow, 0.2)
        }
        let sign = MeshResource.generateText("n4-touchstudio", extrusionDepth: 0.3, font: .systemFont(ofSize: 15, weight: .semibold))
        let e = ModelEntity(mesh: sign, materials: [Model.paint(0.75, 0.75, 0.78, rough: 0.4)]); e.position = [16, L + 36, 12]; root.addChild(e)
    }

    func place(_ k: Keyboard, grow: Double, aspect: Double, dt: Double) {
        let c = Float(cos(KeyboardEngine.tilt)), s = Float(sin(KeyboardEngine.tilt)), g = Float(max(0.001, min(1, grow))), mm = Float(k.mm)
        // It opens from the middle to both sides.
        let x0 = Double(aspect) / 2 + (k.corner.x - aspect / 2) * Double(g)
        root.transform = Transform(scale: [mm * g, mm, mm], rotation: simd_quatf(simd_float3x3([1, 0, 0], [0, s, -c], [0, c, s])), translation: [Float(x0 - aspect / 2), Float(0.5 - k.corner.y), 0])
        for m in layout.first...layout.last {
            guard var q = keys[m] else { continue }
            let down = k.down.contains(m), look = down ? 2 : k.over.contains(m) ? 1 : 0
            q.depth += ((down ? 1 : 0) - q.depth) * (1 - exp(-dt / (down ? 0.012 : 0.035)))
            q.hinge.orientation = simd_quatf(angle: Float(q.depth) * 10 / Float(KeyLayout.length), axis: [1, 0, 0])
            if look != q.look { q.look = look; q.body.model?.materials = [(q.black ? blacks : whites)[look]] }
            keys[m] = q
        }
    }
}

extension KeyboardEngine {
    var state: GuitarEngine.State {
        var s = summon.state
        if on {
            s.phase = .playing; s.growth = 1
            s.keys = Keyboard(layout: layout, corner: corner, mm: mm, down: down, over: over)
            s.body = picture(layout.width / 2, KeyLayout.length / 2); s.presses = presses
        } else if s.phase == .opening {
            let l = KeyLayout(first: 36, count: 61), m = 0.00128 * s.scale
            s.keys = Keyboard(layout: l, corner: Vec(aspect / 2 - l.width * m / 2, min(0.94, s.body.y + 0.04)), mm: m, down: [], over: [])
        }
        s.nut = 9; s.thumbHolds = true; s.byFinger = true; s.held = Array(repeating: nil, count: 6); s.pushed = Array(repeating: 0, count: 6); s.lean = 0; s.angle = 0; s.side = 1; s.note = label
        return s
    }
}
