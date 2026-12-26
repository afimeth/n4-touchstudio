import AppKit
import StudioCore

/// Mirror picture, guitar over it, and the hands cut out of the picture on top, so the
/// player's hands are in front of the guitar. Video and overlay come from the same frame.
final class Stage {
    let root = CALayer()
    private let picture = CALayer(), video = CALayer(), guitar = CALayer(), press = CALayer(), board = CALayer()
    private let art = [GuitarArt.Part.body, .head, .neck].map { p in let l = CALayer(); l.contents = GuitarArt.image(p); l.contentsGravity = .resize; return l }
    private let hands = CALayer(), mask = CALayer(), bones = CAShapeLayer(), palms = CAShapeLayer()
    private let spark = CAGradientLayer(), chord = CATextLayer(), hint = CATextLayer(), chordBack = CALayer()
    private var lines: [CAShapeLayer] = [], glow: [Double] = Array(repeating: 0, count: 6), pops: [(Double, Double)] = []
    private var aspect = 4.0 / 3, size = CGSize(width: 800, height: 600)
    private let scale: CGFloat
    private var appearT = -10.0, vanishT = -10.0, last = (body: Vec(0, 0), angle: 0.0, nut: 0.6, side: 1.0, scale: 1.0)
    var drive = true

    init(scale: CGFloat) {
        self.scale = scale
        root.backgroundColor = .black
        for l in [video, guitar, hands] { picture.addSublayer(l) }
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
        for (l, f) in [(chord, 54.0), (hint, 22.0)] {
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
            mask.frame = CGRect(origin: .zero, size: size)
            // the hands layer is flipped as a whole, so its mask has to be flipped back
            mask.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
            guitar.bounds = .zero; guitar.anchorPoint = .zero
            chord.fontSize = h * 0.085; hint.fontSize = h * 0.032
            chordBack.frame = CGRect(x: 24, y: 24, width: h * 0.27, height: h * 0.125); chordBack.cornerRadius = h * 0.03
            chord.frame = chordBack.frame.offsetBy(dx: 0, dy: -h * 0.010)
            hint.frame = CGRect(x: 0, y: h * 0.93, width: w, height: h * 0.045)
        }
    }

    func setHint(_ s: String) { quiet { hint.string = s } }

    private func quiet(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }
    private func pt(_ v: Vec) -> CGPoint { CGPoint(x: v.x * size.height, y: (1 - v.y) * size.height) }

    private static let fingers = [[1, 2, 3, 4], [5, 6, 7, 8], [9, 10, 11, 12], [13, 14, 15, 16], [17, 18, 19, 20]]
    private static let palm = [0, 1, 5, 9, 13, 17]

    /// Main thread, once per camera frame.
    func update(frame: Any, hands obs: [HandObs], engine e: GuitarEngine.State, events: [GuitarEvent], now: Double) {
        for ev in events {
            switch ev {
            case .appear: appearT = now
            case .vanish: vanishT = now; pops = []
            case .pluck(let s, let v, let d): pops.append((now + d, Double(s) + min(0.99, v) ))
            case .finger, .chord: for i in 0..<3 { glow[drive ? i : i + 3] = max(glow[drive ? i : i + 3], 0.45) }
            default: break
            }
        }
        quiet {
            video.contents = frame
            hands.contents = frame
            let b = CGMutablePath(), p = CGMutablePath()
            var width = 0.03
            for h in obs where h.c.filter({ $0 > 0.25 }).count >= 12 {
                width = max(0.016, (h.p[5] - h.p[17]).length * 0.29)
                for f in Self.fingers {
                    let seen = f.filter { h.c[$0] > 0.2 }.map { pt(h.p[$0]) }
                    if seen.count > 1 { b.addLines(between: seen) }
                }
                let q = Self.palm.filter { h.c[$0] > 0.2 }.map { pt(h.p[$0]) }
                if q.count > 2 { p.addLines(between: q); p.closeSubpath() }
            }
            bones.path = b; palms.path = p
            bones.lineWidth = CGFloat(width) * size.height; palms.lineWidth = CGFloat(width) * size.height * 1.05
            drawGuitar(e, now)
        }
    }

    private func drawGuitar(_ e: GuitarEngine.State, _ now: Double) {
        let live = e.phase == .playing || (e.phase == .opening && e.growth > 0)
        if live { last = (e.body, e.angle, e.nut, e.side, e.scale) }
        let gone = min(1, max(0, (now - vanishT) / 0.25))
        let shown = live || (gone < 1 && vanishT > appearT)
        guitar.isHidden = !shown
        hands.isHidden = !shown
        chord.isHidden = e.phase != .playing; chordBack.isHidden = chord.isHidden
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
        guard shown else { return }
        if e.phase == .playing {
            let c = Chord.neck[e.sounding]
            chord.string = drive ? c.power : c.name
        }
        // The body keeps its size whatever the arms do: strings must match the engine's spacing.
        let unit = CGFloat(GuitarArt.unit * last.scale) * size.height, nut = CGFloat(last.nut) * size.height
        let grow = CGFloat(live ? e.growth : 1 - gone)
        var t = CGAffineTransform(translationX: pt(last.body).x, y: pt(last.body).y)
        t = t.rotated(by: CGFloat(-last.angle)).scaledBy(x: 1, y: CGFloat(last.side)).scaledBy(x: grow, y: grow)
        guitar.setAffineTransform(t)
        guitar.opacity = Float(live ? min(1, 0.3 + e.growth) : 1 - gone)
        let twelfth = CGFloat(GuitarEngine.twelfth * last.scale) * size.height, start = CGFloat(GuitarArt.boardStart) * unit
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
        press.isHidden = e.phase != .playing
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
            path.addQuadCurve(to: CGPoint(x: x1, y: y1), control: CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2 + 2 * a))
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
        var phase = Phase.idle, body = Vec(0, 0), angle = 0.0, nut = 0.6, side = 1.0, growth = 0.0, spark = Vec(0, 0), chord = 0, sounding = 0, scale = 1.0
    }
    var state: State {
        State(phase: phase, body: body * scale, angle: angle, nut: nut * scale, side: side, growth: growth, spark: sparkAt * scale, chord: chord, sounding: sounding, scale: scale)
    }
}
