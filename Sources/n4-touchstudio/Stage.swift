import AppKit
import IOSurface
import StudioCore

/// Mirror picture, guitar over it, and the hands cut out of the picture on top, so the
/// player's hands are in front of the guitar. Video and overlay come from the same frame.
final class Stage {
    let root = CALayer()
    private let picture = CALayer(), video = CALayer(), guitar = CALayer(), press = CALayer(), board = CALayer()
    private let art = [GuitarArt.Part.body, .head, .neck].map { p in let l = CALayer(); l.contents = GuitarArt.image(p); l.contentsGravity = .resize; return l }
    private let hands = CALayer(), mask = CALayer(), bones = CAShapeLayer(), palms = CAShapeLayer()
    private let spark = CAGradientLayer(), chord = CATextLayer(), hint = CATextLayer(), chordBack = CALayer()
    private let deep = (0..<8).map { _ in CAShapeLayer() }, above = (0..<8).map { _ in CAShapeLayer() }, map = CALayer(), mapName = CATextLayer()
    private let mark = CAShapeLayer(), touch = CAShapeLayer(), ring = CAShapeLayer(), dot = CAShapeLayer(), title = CATextLayer(), note = CATextLayer(), titleBack = CALayer()
    private var lines: [CAShapeLayer] = [], glow: [Double] = Array(repeating: 0, count: 6), pops: [(Double, Double)] = []
    private var aspect = 4.0 / 3, size = CGSize(width: 800, height: 600)
    private let scale: CGFloat
    /// The solid guitar, and what the hands darken on it. Without it (macOS 14, or switched off) the flat drawing is used.
    private let solid = CALayer(), shade = CAShapeLayer(), shadeMask = CALayer()
    private var scene: Any?, order = 0, shownOrder = 0, litT = -100.0
    private var swing: [Double] = Array(repeating: 0, count: 6), struck: [(t: Double, v: Double)] = Array(repeating: (-100, 0), count: 6)
    private var behind = 0.0                 // the neck hand's thumb: 1 = behind the neck
    var in3D = true
    /// Pictures the 3D scene could not draw; pictures shown, and how long each waited for the guitar, in ms. For the measurements.
    private(set) var lost = 0, waits: [Double] = [], lights: [Double] = []
    var counting = false
    /// Violin and keyboard are only there as solid things.
    var instrument = Instrument.guitar
    private var warmed = Set<Instrument>()
    private var solidOn: Bool { in3D || instrument != .guitar }

    /// Loads the 3D guitar, a third of a second: before the first picture, not during it.
    func prepare() {
        guard solidOn, #available(macOS 15, *) else { return }
        MainActor.assumeIsolated {
            defer { if instrument != .guitar, warmed.insert(instrument).inserted { (scene as? Scene3D)?.warm(instrument) } }
            guard scene == nil else { return }
            let s = Scene3D()
            s?.warm(); scene = s
            if s == nil { in3D = false; instrument = .guitar }
        }
    }
    private var appearT = -10.0, vanishT = -10.0, last = (body: Vec(0, 0), angle: 0.0, nut: 0.6, twelfth: 0.2, side: 1.0, scale: 1.0)
    var drive = true

    init(scale: CGFloat) {
        self.scale = scale
        root.backgroundColor = .black
        for l in [video, guitar, solid, shade, hands] { picture.addSublayer(l) }
        solid.contentsGravity = .resize; shadeMask.contentsGravity = .resize; shade.mask = shadeMask
        shade.fillColor = CGColor(gray: 0, alpha: 0.5); shade.shadowColor = .black; shade.shadowOpacity = 0.75
        picture.masksToBounds = true
        root.addSublayer(picture)
        for l in [video, hands] { l.contentsGravity = .resize; l.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1)) }
        guitar.addSublayer(art[0]); guitar.addSublayer(art[1]); guitar.addSublayer(board)
        board.addSublayer(art[2]); board.masksToBounds = true
        press.backgroundColor = CGColor(srgbRed: 1, green: 0.72, blue: 0.25, alpha: 0.42)
        guitar.addSublayer(press)
        for i in 0..<6 {
            let l = CAShapeLayer()
            l.fillColor = nil
            l.lineCap = .round
            l.shadowOffset = .zero
            l.shadowColor = CGColor(srgbRed: 1, green: 0.75, blue: 0.3, alpha: 1)
            l.name = "\(i)"
            guitar.addSublayer(l); lines.append(l)
        }
        for l in [bones, palms] {
            l.strokeColor = .white
            l.lineCap = .round; l.lineJoin = .round
            mask.addSublayer(l)
        }
        bones.fillColor = nil
        palms.fillColor = .white
        hands.mask = mask
        spark.type = .radial
        spark.colors = [CGColor(srgbRed: 1, green: 1, blue: 0.9, alpha: 1), CGColor(srgbRed: 1, green: 0.6, blue: 0.2, alpha: 0.7), CGColor(srgbRed: 1, green: 0.3, blue: 0.1, alpha: 0)]
        spark.startPoint = CGPoint(x: 0.5, y: 0.5); spark.endPoint = CGPoint(x: 1, y: 1)
        picture.addSublayer(spark)
        chordBack.backgroundColor = CGColor(gray: 0, alpha: 0.45)
        picture.addSublayer(chordBack)
        titleBack.backgroundColor = CGColor(gray: 0, alpha: 0.65); titleBack.isHidden = true
        map.backgroundColor = CGColor(gray: 0, alpha: 0.6); map.isHidden = true; map.masksToBounds = true
        picture.addSublayer(map)
        for (i, l) in (deep + above).enumerated() {
            l.fillColor = nil; l.lineCap = .round; l.isHidden = true
            l.strokeColor = NSColor(calibratedHue: CGFloat(i % 8) / 7 * 0.6, saturation: 0.85, brightness: 1, alpha: 1).cgColor   // near is red, far is blue
            if i < 8 { picture.addSublayer(l) } else { map.addSublayer(l) }
        }
        mapName.string = L("Seen from above", "Üstten görünüş"); mapName.contentsScale = scale; mapName.foregroundColor = .white
        map.addSublayer(mapName)
        touch.fillColor = CGColor(srgbRed: 1, green: 0.72, blue: 0.25, alpha: 0.9); touch.strokeColor = .white
        for l in [touch, mark, ring, dot, titleBack] { picture.addSublayer(l) }
        for (l, f) in [(chord, 54.0), (hint, 22.0), (title, 40.0), (note, 40.0)] {
            l.font = NSFont.systemFont(ofSize: 10, weight: .bold)
            l.fontSize = f; l.alignmentMode = .center; l.contentsScale = scale
            l.foregroundColor = .white
            l.shadowOpacity = 0.8; l.shadowRadius = 6; l.shadowOffset = .zero
            picture.addSublayer(l)
        }
        hint.string = ""
    }

    func layout(_ bounds: CGRect, aspect a: Double) {
        aspect = a
        let w = min(bounds.width, bounds.height * a), h = w / a
        size = CGSize(width: w, height: h)
        quiet {
            root.frame = bounds
            picture.frame = CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
            for l in [video, hands] { l.bounds = CGRect(origin: .zero, size: size); l.position = CGPoint(x: w / 2, y: h / 2) }
            for l in [solid, shade, shadeMask] { l.frame = CGRect(origin: .zero, size: size) }
            shade.shadowRadius = h * 0.010; shade.shadowOffset = CGSize(width: h * 0.004, height: -h * 0.012)
            mask.frame = CGRect(origin: .zero, size: size)
            // the hands layer is flipped as a whole, so its mask has to be flipped back
            mask.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
            guitar.bounds = .zero; guitar.anchorPoint = .zero
            title.fontSize = h * 0.056; note.fontSize = h * 0.042
            titleBack.frame = CGRect(x: 0, y: h * 0.85, width: w, height: h * 0.15)
            title.frame = CGRect(x: 0, y: h * 0.913, width: w, height: h * 0.075); note.frame = CGRect(x: 0, y: h * 0.86, width: w, height: h * 0.055)
            chord.fontSize = h * 0.085; hint.fontSize = h * 0.032
            chordBack.frame = CGRect(x: 24, y: 24, width: h * 0.27, height: h * 0.125); chordBack.cornerRadius = h * 0.03
            chord.frame = chordBack.frame.offsetBy(dx: 0, dy: -h * 0.010)
            hint.frame = CGRect(x: 0, y: h * 0.93, width: w, height: h * 0.045)
        }
    }

    /// Measuring: what to play, and a ring that closes on the place until it is time.
    func show(_ c: Cue) {
        quiet {
            chord.isHidden = true; chordBack.isHidden = true; press.isHidden = true; measuring = true
            titleBack.isHidden = false
            title.string = c.title; note.string = c.note
            note.foregroundColor = c.now ? CGColor(srgbRed: 0.45, green: 1, blue: 0.5, alpha: 1) : .white
            ring.isHidden = c.at == nil; dot.isHidden = c.at == nil
            mark.isHidden = c.finger == nil
            guard let at = c.at.map(pt) else { return }
            if let f = c.finger.map(pt) {
                let r = size.height * 0.02
                mark.path = CGPath(ellipseIn: CGRect(x: f.x - r, y: f.y - r, width: 2 * r, height: 2 * r), transform: nil)
                mark.fillColor = CGColor(srgbRed: 1, green: 0.85, blue: 0.2, alpha: 0.35); mark.strokeColor = CGColor(srgbRed: 1, green: 0.85, blue: 0.2, alpha: 1); mark.lineWidth = r * 0.2
            }
            func circle(_ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r), transform: nil) }
            let r = size.height * 0.011
            let color = c.now ? CGColor(srgbRed: 0.45, green: 1, blue: 0.5, alpha: 1) : CGColor(srgbRed: 0.3, green: 0.85, blue: 1, alpha: 1)
            dot.path = circle(r * 0.7); dot.fillColor = color
            ring.path = circle(r * (1.6 + 5 * CGFloat(c.wait))); ring.fillColor = nil; ring.strokeColor = color; ring.lineWidth = r * 0.4
        }
    }

    /// The hands in 3D: bones over the picture, coloured by depth, and the same seen from above, camera at the bottom.
    func show(_ hands: [[Vec3]]?) {
        quiet {
            map.isHidden = hands == nil
            for l in deep { l.isHidden = hands == nil }
            guard let hands else { return }
            let side = size.height * 0.30
            map.frame = CGRect(x: size.width - side - 24, y: 24, width: side, height: side); map.cornerRadius = side * 0.06
            mapName.fontSize = side * 0.065; mapName.frame = CGRect(x: side * 0.05, y: side * 0.88, width: side * 0.9, height: side * 0.09)
            let all = hands.flatMap { $0 }
            let a = deep.map { _ in CGMutablePath() }, b = deep.map { _ in CGMutablePath() }
            if !all.isEmpty {
                let mx = (all.map(\.x).min()! + all.map(\.x).max()!) / 2, mz = (all.map(\.z).min()! + all.map(\.z).max()!) / 2
                let k = side / 0.62                                     // 62 cm across
                for j in hands {
                    for i in 1..<21 {
                        let p = j[Bones.parent[i]], q = j[i]
                        let c = min(7, max(0, Int(((p.z + q.z) / 2 - j[9].z) / 0.12 * 8 + 4)))    // 12 cm from red to blue
                        a[c].move(to: pt(Hand3D.picture(p, aspect))); a[c].addLine(to: pt(Hand3D.picture(q, aspect)))
                        b[c].move(to: CGPoint(x: side / 2 + (p.x - mx) * k, y: side / 2 + (p.z - mz) * k))
                        b[c].addLine(to: CGPoint(x: side / 2 + (q.x - mx) * k, y: side / 2 + (q.z - mz) * k))
                    }
                }
            }
            for i in 0..<8 {
                deep[i].path = a[i]; deep[i].lineWidth = size.height * 0.007
                above[i].path = b[i]; above[i].lineWidth = side * 0.014; above[i].isHidden = false
            }
        }
    }

    func setHint(_ s: String) { quiet { hint.string = s } }

    private func quiet(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }
    private func pt(_ v: Vec) -> CGPoint { CGPoint(x: v.x * size.height, y: (1 - v.y) * size.height) }

    private static let fingers = [[1, 2, 3, 4], [5, 6, 7, 8], [9, 10, 11, 12], [13, 14, 15, 16], [17, 18, 19, 20]]
    private static let palm = [0, 1, 5, 9, 13, 17]

    /// Main thread, once per camera frame. The 3D guitar takes a few milliseconds on the graphics chip; the video, the hands
    /// and everything else wait for it, so that all of them are from the same moment. `shown` comes when they are on.
    func update(frame: Any, pixels: CVPixelBuffer? = nil, hands obs: [HandObs], engine e: GuitarEngine.State, events: [GuitarEvent], now: Double, shown: (() -> Void)? = nil) {
        for ev in events {
            switch ev {
            case .appear: appearT = now
            case .vanish: vanishT = now; pops = []; struck = Array(repeating: (-100, 0), count: 6)
            case .pluck(let s, let v, let d): pops.append((now + d, Double(s) + min(0.99, v) )); struck[s] = (now + d, v)
            case .finger, .chord: for i in 0..<3 { glow[drive ? i : i + 3] = max(glow[drive ? i : i + 3], 0.45); struck[drive ? i : i + 3] = (now, 0.45) }
            case .hold(let s, _, let tap): if tap { struck[s] = (now, 0.45) }
            default: break
            }
        }
        order += 1
        let mine = order, asked = CACurrentMediaTime()
        func present(_ guitarPicture: Any?) {
            guard mine > shownOrder else { shown?(); return }      // a newer one is already there
            shownOrder = mine
            if counting { waits.append((CACurrentMediaTime() - asked) * 1000) }
            quiet {
                video.contents = frame
                hands.contents = frame
                cut(obs, e, now)
                drawGuitar(e, now)
                solid.isHidden = guitarPicture == nil || guitar.isHidden; shade.isHidden = solid.isHidden
                if let g = guitarPicture {
                    solid.contents = g; shadeMask.contents = g; solid.opacity = guitar.opacity
                    guitar.isHidden = true
                }
                if instrument != .guitar { guitar.isHidden = true }   // there is no other flat one
            }
            shown?()
        }
        if solidOn, #available(macOS 15, *), draw3D(pixels, e, now, present) { return }
        present(nil)
    }

    /// False if there is nothing to draw in 3D.
    @available(macOS 15, *)
    private func draw3D(_ pixels: CVPixelBuffer?, _ e: GuitarEngine.State, _ now: Double, _ present: @escaping (Any?) -> Void) -> Bool {
        MainActor.assumeIsolated {
            prepare()
            guard let scene = scene as? Scene3D else { return false }
            let live = e.phase == .playing || (e.phase == .opening && e.growth > 0)
            let gone = min(1, max(0, (now - vanishT) / 0.25))
            // Before the guitar comes: light it as the room is now.
            if !scene.lit || (e.phase == .touching && now - litT > 20) {
                let t = CACurrentMediaTime()
                scene.light(pixels); litT = now
                if counting { lights.append((CACurrentMediaTime() - t) * 1000) }
            }
            guard live || (gone < 1 && vanishT > appearT) else { return false }
            if live { lastState = e }
            guard let state = lastState else { return false }
            for i in 0..<6 {        // a plucked string jumps, falls quickly at first, then rings
                let t = now - struck[i].t
                swing[i] = t < 0 ? swing[i] : struck[i].v * (0.55 * exp(-t / 0.12) + 0.45 * exp(-t / 0.9))
            }
            let chord = Chord.neck[state.sounding]
            let l = Scene3D.Look(state: state, grow: live ? e.growth : 1 - gone, aspect: aspect, swing: swing,
                                 frets: state.byFinger ? state.held.map { $0 ?? 0 } : chord.frets(drive: drive),
                                 cell: state.byFinger || state.phase != .playing || measuring ? nil : max(1, Chord.neck[state.chord].root), cellBright: state.sounding == state.chord)
            let k = min(scale, 1440 / max(1, size.height))
            scene.draw(l, width: max(16, Int(size.width * k)), height: max(16, Int(size.height * k)), now: now) { [self] s in
                if s == nil { lost += 1 }
                present(s.map { picture3D?($0) ?? $0 })
            }
            return true
        }
    }
    private var lastState: GuitarEngine.State?, measuring = false
    /// For replays: a layer drawn into a bitmap cannot show a surface, so it is turned into an image first.
    var picture3D: ((IOSurfaceRef) -> Any)?

    /// Cuts the hands out of the picture, so that they are in front of the guitar. The thumb of the neck hand is behind the
    /// neck, as on a real one, unless it holds a string over the top.
    private func cut(_ obs: [HandObs], _ e: GuitarEngine.State, _ now: Double) {
        let b = CGMutablePath(), p = CGMutablePath(), dark = CGMutablePath()
        var width = 0.03
        let along = Vec(cos(e.angle), sin(e.angle)), across = Vec(-sin(e.angle) * e.side, cos(e.angle) * e.side)
        let seen = obs.filter { $0.c.filter { $0 > 0.25 }.count >= 12 }
        let far = seen.map { ($0.p[9] - e.body).dot(along) }
        let on = solidOn && e.phase == .playing
        behind += ((on && !e.thumbHolds ? 1 : 0) - behind) * 0.2
        for (i, h) in seen.enumerated() {
            width = max(0.016, (h.p[5] - h.p[17]).length * (solidOn ? 0.235 : 0.29))
            let neckHand = on && far[i] == far.max() && far[i] > e.nut * 0.3 && abs((h.p[9] - e.body).dot(across)) < 0.3
            for (n, f) in Self.fingers.enumerated() {
                if n == 0, neckHand, behind > 0.5 { continue }
                var seen = f.filter { h.c[$0] > 0.2 }.map { pt(h.p[$0]) }
                if solidOn, seen.count > 1, h.c[f[3]] > 0.2 {      // the round end of the line reaches past the fingertip: shirt around it
                    let a = seen[seen.count - 2], z = seen[seen.count - 1], l = hypot(z.x - a.x, z.y - a.y), k = min(0.6, CGFloat(width) * size.height * 0.22 / max(1, l))
                    seen[seen.count - 1] = CGPoint(x: z.x + (a.x - z.x) * k, y: z.y + (a.y - z.y) * k)
                }
                if seen.count > 1 { b.addLines(between: seen) }
            }
            let q = Self.palm.filter { h.c[$0] > 0.2 && !($0 == 1 && neckHand && behind > 0.5) }.map { pt(h.p[$0]) }
            if q.count > 2 { p.addLines(between: q); p.closeSubpath() }
        }
        bones.path = b; palms.path = p
        bones.lineWidth = CGFloat(width) * size.height; palms.lineWidth = CGFloat(width) * size.height * 1.05
        if solidOn {
            dark.addPath(b.copy(strokingWithWidth: bones.lineWidth * 0.8, lineCap: .round, lineJoin: .round, miterLimit: 2))
            dark.addPath(p.copy(strokingWithWidth: palms.lineWidth * 0.8, lineCap: .round, lineJoin: .round, miterLimit: 2)); dark.addPath(p)
            shade.path = dark
        }
    }

    private func drawGuitar(_ e: GuitarEngine.State, _ now: Double) {
        let live = e.phase == .playing || (e.phase == .opening && e.growth > 0)
        if live { last = (e.body, e.angle, e.nut, e.twelfth, e.side, e.scale) }
        let gone = min(1, max(0, (now - vanishT) / 0.25))
        let shown = live || (gone < 1 && vanishT > appearT)
        guitar.isHidden = !shown
        hands.isHidden = !shown
        chord.isHidden = e.phase != .playing; chordBack.isHidden = chord.isHidden || (e.byFinger && e.note.isEmpty)
        // spark between the fingertips, then a flash when it is complete
        let flash = max(0, 1 - (now - appearT) / 0.45)
        let touching = (e.phase == .touching || e.phase == .opening) && e.growth > 0
        spark.isHidden = !touching && flash <= 0
        if !spark.isHidden {
            let r = size.height * CGFloat(touching ? 0.10 + 0.02 * sin(now * 25) : 0.15 + 0.5 * (1 - flash))
            let at = pt(touching ? e.spark : e.body)
            spark.frame = CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)
            spark.opacity = Float(touching ? 0.95 : flash * 0.8)
        }
        touch.isHidden = !e.byFinger || e.phase != .playing
        guard shown else { return }
        if e.phase == .playing {
            let c = Chord.neck[e.sounding]
            let name = e.byFinger ? e.note : drive ? c.power : c.name
            chord.string = name
            chord.fontSize = min(chordBack.bounds.height * 0.68, chordBack.bounds.width * 1.5 / CGFloat(max(1, name.count)))   // long names fit too
        }
        // The body keeps its size whatever the arms do: strings must match the engine's spacing.
        let unit = CGFloat(GuitarArt.unit * last.scale) * size.height, nut = CGFloat(last.nut) * size.height
        let grow = CGFloat(live ? e.growth : 1 - gone)
        var t = CGAffineTransform(translationX: pt(last.body).x, y: pt(last.body).y)
        t = t.rotated(by: CGFloat(-last.angle)).scaledBy(x: 1, y: CGFloat(last.side)).scaledBy(x: grow, y: grow)
        guitar.setAffineTransform(t)
        guitar.opacity = Float(live ? min(1, 0.3 + e.growth) : 1 - gone)
        let twelfth = CGFloat(last.twelfth) * size.height
        let start = max(CGFloat(GuitarArt.boardStart) * unit, nut - (nut - twelfth) * CGFloat(GuitarArt.board))
        func place(_ l: CALayer, _ k: CGFloat, _ x0: CGFloat) {   // k = points per unit along the neck, x0 = where the drawing's 0 is
            l.frame = CGRect(x: x0 + CGFloat(GuitarArt.minX) * k, y: CGFloat(-GuitarArt.half) * unit * 1.15,
                             width: CGFloat(GuitarArt.maxX - GuitarArt.minX) * k, height: CGFloat(GuitarArt.half * 2) * unit * 1.15)
        }
        let k = (nut - twelfth) / CGFloat(1 - GuitarArt.twelfth)
        place(art[0], unit, 0)
        place(art[1], unit, nut - unit)
        board.frame = CGRect(x: start, y: -unit / 2, width: nut - start + unit * 0.012, height: unit)
        place(art[2], k, nut - k - start)
        art[2].position.y += unit / 2
        // The fret under the hand, dimmer while the index finger is lifted. An open chord lights the first one.
        let root = max(1, Chord.neck[e.chord].root)
        press.opacity = e.sounding == e.chord ? 1 : 0.45
        func wire(_ f: Int) -> CGFloat { nut - (nut - twelfth) * CGFloat(GuitarEngine.part(ofFret: Double(f))) }
        let wide = unit * CGFloat(GuitarArt.bandUnit * 2.5 * GuitarArt.nutWidth + 0.02)
        press.isHidden = e.phase != .playing || e.byFinger
        let dots = CGMutablePath(), r = unit * 0.034
        for p in e.presses { let c = pt(p); dots.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }
        touch.path = dots; touch.lineWidth = r * 0.25
        press.frame = CGRect(x: wire(root), y: -wide, width: wire(root - 1) - wire(root), height: 2 * wide)
        pops.removeAll { (at, v) in
            if at > now + 0.02 { return false }
            glow[Int(v)] = v - floor(v)
            return true
        }
        for (i, l) in lines.enumerated() {
            let y0 = CGFloat(2.5 - Double(i)) * CGFloat(GuitarArt.bandUnit) * unit, y1 = y0 * CGFloat(GuitarArt.nutWidth)
            let x0 = CGFloat(GuitarArt.bridge) * unit, x1 = nut
            let a = CGFloat(glow[i]) * unit * 0.018 * CGFloat(sin(now * 95 + Double(i)))
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x0, y: y0))
            if e.pushed[i] != 0, let f = e.held[i] {        // bent: a corner at the fret
                let x = wire(f), k = (x - x0) / (x1 - x0), wide = CGFloat(GuitarArt.bandUnit) * unit * (1 + (CGFloat(GuitarArt.nutWidth) - 1) * k)
                path.addLine(to: CGPoint(x: x, y: y0 + (y1 - y0) * k - CGFloat(e.pushed[i]) * wide)); path.addLine(to: CGPoint(x: x1, y: y1))
            } else { path.addQuadCurve(to: CGPoint(x: x1, y: y1), control: CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2 + 2 * a)) }
            l.path = path
            l.lineWidth = max(1, unit * (0.0085 - 0.0009 * CGFloat(i)))
            let g = CGFloat(min(1, glow[i] * 1.6))
            l.strokeColor = CGColor(srgbRed: 0.86 + 0.14 * g, green: 0.86, blue: 0.84 - 0.5 * g, alpha: 1)
            l.shadowOpacity = Float(g); l.shadowRadius = unit * 0.02
            glow[i] *= 0.90
        }
    }
}

extension GuitarEngine {
    /// Copy for the main thread.
    struct State {
        var phase = Phase.idle, body = Vec(0, 0), angle = 0.0, nut = 0.6, twelfth = 0.2, side = 1.0, growth = 0.0, spark = Vec(0, 0), chord = 0, sounding = 0, scale = 1.0, byFinger = false, presses: [Vec] = [], note = ""
        var held = [Int?](repeating: nil, count: 6), thumbHolds = false, lean = 0.0, bridge = 0.0, pushed = [Double](repeating: 0, count: 6), violin: Violin?, keys: Keyboard?
    }
    var state: State {
        State(phase: phase, body: body * scale, angle: angle, nut: nut * scale, twelfth: twelfth * scale, side: side, growth: growth, spark: sparkAt * scale, chord: chord, sounding: sounding, scale: scale,
              byFinger: byFinger, presses: presses.map { $0 * scale }, held: held6, thumbHolds: thumbHolds, lean: lean / scale, bridge: bridge * scale, pushed: byFinger ? pushed : State().pushed)
    }
}
