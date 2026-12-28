import AppKit
import StudioCore

/// The guitar in three parts, each drawn once: the body and the head keep their size, only the neck
/// stretches between them. Units: string spacing = bandUnit; the neck is drawn with the nut at 1.
/// Origin at the plucking point, x towards the nut, y towards the low E string.
enum GuitarArt {
    static let minX = -0.62, maxX = 1.42, half = 0.44
    static let bridge = Sheet.bridge / unit
    static let nutWidth = Sheet.nutWidth      // string spread at the nut compared with the bridge
    static let bandUnit = 0.034     // string spacing at the plucking point

    /// Picture heights per unit, so that the strings are where the engine has them.
    static let unit = GuitarEngine.spacing / bandUnit
    static let boardStart = GuitarEngine.boardStart / unit                          // where the fretboard ends on the body
    static let twelfth = 0.37                             // of this drawing; the stage stretches it to the real place
    static let board = 1.46                               // the board ends just after fret 22, in parts of nut to 12th
    enum Part { case body, neck, head }

    static func image(_ part: Part, pixelsPerUnit k: CGFloat = 900) -> CGImage {
        let w = Int((maxX - minX) * k), h = Int(half * 2 * k)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: k, y: k)
        c.translateBy(x: -minX, y: half)
        switch part {
        case .body: drawBody(c)
        case .neck: drawNeck(c)
        case .head: drawHead(c)
        }
        return c.makeImage()!
    }

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    private static func gradient(_ s: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: s.map(\.1) as CFArray, locations: s.map(\.0))!
    }
    private static func half(_ x: Double) -> CGFloat {   // neck half width
        let e = bandUnit * 2.5
        return CGFloat(e * (1 + (nutWidth - 1) * x) + 0.016)
    }

    static func body() -> CGPath {
        let p = CGMutablePath()
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        p.move(to: P(0.17, 0.10))
        p.addCurve(to: P(0.40, 0.255), control1: P(0.22, 0.17), control2: P(0.33, 0.15))     // upper horn, inside
        p.addCurve(to: P(0.20, 0.325), control1: P(0.43, 0.32), control2: P(0.31, 0.35))
        p.addCurve(to: P(-0.14, 0.275), control1: P(0.08, 0.30), control2: P(-0.02, 0.235))  // waist
        p.addCurve(to: P(-0.56, 0.06), control1: P(-0.34, 0.375), control2: P(-0.54, 0.31))
        p.addCurve(to: P(-0.27, -0.36), control1: P(-0.58, -0.19), control2: P(-0.47, -0.36))
        p.addCurve(to: P(0.04, -0.275), control1: P(-0.14, -0.36), control2: P(-0.07, -0.275))
        p.addCurve(to: P(0.29, -0.265), control1: P(0.13, -0.275), control2: P(0.20, -0.33))
        p.addCurve(to: P(0.21, -0.10), control1: P(0.36, -0.20), control2: P(0.27, -0.15))   // lower horn
        p.closeSubpath()
        return p
    }

    static func drawSunburst(_ c: CGContext) {
        c.drawRadialGradient(gradient([(0, rgb(1.0, 0.62, 0.16)), (0.42, rgb(0.93, 0.25, 0.09)), (0.78, rgb(0.42, 0.03, 0.07)), (1, rgb(0.06, 0.01, 0.03))]),
                             startCenter: CGPoint(x: -0.10, y: -0.02), startRadius: 0, endCenter: CGPoint(x: -0.10, y: -0.02), endRadius: 0.47, options: .drawsAfterEndLocation)
        c.setLineWidth(0.004)
        for i in 0..<60 {   // wood grain
            let y = -0.40 + 0.0135 * CGFloat(i)
            c.setStrokeColor(rgb(0.2, 0.02, 0, 0.05 + 0.05 * CGFloat(i % 3)))
            c.move(to: CGPoint(x: -0.6, y: y))
            c.addCurve(to: CGPoint(x: 0.45, y: y + 0.012), control1: CGPoint(x: -0.25, y: y + 0.03), control2: CGPoint(x: 0.1, y: y - 0.03))
            c.strokePath()
        }
    }

    static func pickguard() -> CGPath {
        let g = CGMutablePath()
        g.move(to: CGPoint(x: 0.19, y: -0.09))
        g.addCurve(to: CGPoint(x: 0.24, y: -0.235), control1: CGPoint(x: 0.25, y: -0.14), control2: CGPoint(x: 0.29, y: -0.20))
        g.addCurve(to: CGPoint(x: -0.22, y: -0.225), control1: CGPoint(x: 0.10, y: -0.29), control2: CGPoint(x: -0.06, y: -0.20))
        g.addCurve(to: CGPoint(x: -0.14, y: -0.10), control1: CGPoint(x: -0.27, y: -0.19), control2: CGPoint(x: -0.20, y: -0.11))
        g.closeSubpath()
        return g
    }

    static func headstock() -> CGPath {
        let n = half(1), hs = CGMutablePath()
        hs.move(to: CGPoint(x: 1.0, y: n))
        hs.addCurve(to: CGPoint(x: 1.10, y: 0.105), control1: CGPoint(x: 1.04, y: n), control2: CGPoint(x: 1.05, y: 0.10))
        hs.addLine(to: CGPoint(x: 1.35, y: 0.075))
        hs.addCurve(to: CGPoint(x: 1.33, y: -0.055), control1: CGPoint(x: 1.41, y: 0.06), control2: CGPoint(x: 1.38, y: -0.03))
        hs.addCurve(to: CGPoint(x: 1.0, y: -n), control1: CGPoint(x: 1.2, y: -0.10), control2: CGPoint(x: 1.07, y: -n))
        hs.closeSubpath()
        return hs
    }

    private static func drawBody(_ c: CGContext) {
        let shape = body()
        // body with an edge, a sunburst and a gloss
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -12), blur: 34, color: rgb(0, 0, 0, 0.55))
        c.addPath(shape); c.setFillColor(rgb(0.05, 0.01, 0.02)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(shape); c.clip()
        drawSunburst(c)
        c.drawLinearGradient(gradient([(0, rgb(1, 1, 1, 0.30)), (0.35, rgb(1, 1, 1, 0.04)), (1, rgb(1, 1, 1, 0))]),
                             start: CGPoint(x: -0.2, y: 0.34), end: CGPoint(x: -0.12, y: -0.1), options: [])
        c.addPath(shape); c.setStrokeColor(rgb(0.96, 0.91, 0.78)); c.setLineWidth(0.018); c.strokePath()
        c.restoreGState()

        let g = pickguard()
        c.addPath(g); c.setFillColor(rgb(0.07, 0.07, 0.08, 0.94)); c.fillPath()
        c.addPath(g); c.setStrokeColor(rgb(0.85, 0.85, 0.85, 0.7)); c.setLineWidth(0.004); c.strokePath()

        // pickups, bridge, knobs
        let e = CGFloat(bandUnit * 2.5)
        for x in [0.085, -0.095] as [CGFloat] {
            let r = CGRect(x: x - 0.034, y: -e - 0.028, width: 0.068, height: 2 * e + 0.056)
            c.addPath(CGPath(roundedRect: r, cornerWidth: 0.012, cornerHeight: 0.012, transform: nil)); c.setFillColor(rgb(0.03, 0.03, 0.035)); c.fillPath()
            c.addPath(CGPath(roundedRect: r.insetBy(dx: 0.008, dy: 0.012), cornerWidth: 0.008, cornerHeight: 0.008, transform: nil)); c.setFillColor(rgb(0.93, 0.88, 0.74)); c.fillPath()
            for i in 0..<6 { c.setFillColor(rgb(0.35, 0.35, 0.37)); c.fillEllipse(in: CGRect(x: x - 0.006, y: CGFloat(2.5 - Double(i)) * CGFloat(bandUnit) - 0.006, width: 0.012, height: 0.012)) }
        }
        let br = CGRect(x: bridge - 0.045, y: -e - 0.022, width: 0.055, height: 2 * e + 0.044)
        c.saveGState()
        c.addPath(CGPath(roundedRect: br, cornerWidth: 0.008, cornerHeight: 0.008, transform: nil)); c.clip()
        c.drawLinearGradient(gradient([(0, rgb(0.55, 0.56, 0.6)), (0.5, rgb(0.97, 0.97, 0.99)), (1, rgb(0.5, 0.51, 0.55))]),
                             start: CGPoint(x: br.minX, y: 0), end: CGPoint(x: br.maxX, y: 0), options: [])
        c.restoreGState()
        for (x, y) in [(-0.20, -0.265), (-0.30, -0.235), (-0.385, -0.18)] as [(CGFloat, CGFloat)] {
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -4), blur: 8, color: rgb(0, 0, 0, 0.6))
            c.setFillColor(rgb(0.90, 0.85, 0.70)); c.fillEllipse(in: CGRect(x: x - 0.030, y: y - 0.030, width: 0.06, height: 0.06))
            c.restoreGState()
            c.setFillColor(rgb(0.78, 0.72, 0.56)); c.fillEllipse(in: CGRect(x: x - 0.019, y: y - 0.019, width: 0.038, height: 0.038))
        }
    }

    private static func drawHead(_ c: CGContext) {
        // headstock
        let hs = headstock()
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: rgb(0, 0, 0, 0.5))
        c.addPath(hs); c.setFillColor(rgb(0.09, 0.02, 0.03)); c.fillPath()
        c.restoreGState()
        c.addPath(hs); c.setStrokeColor(rgb(0.96, 0.91, 0.78)); c.setLineWidth(0.007); c.strokePath()
        for i in 0..<6 {
            let x = 1.075 + 0.048 * CGFloat(i), y = 0.118 - 0.0055 * CGFloat(i)
            c.setFillColor(rgb(0.80, 0.81, 0.84)); c.fillEllipse(in: CGRect(x: x - 0.013, y: y + 0.002, width: 0.026, height: 0.034))
            c.setFillColor(rgb(0.62, 0.63, 0.67)); c.fillEllipse(in: CGRect(x: x - 0.011, y: y - 0.042, width: 0.022, height: 0.022))
        }
        let name = NSAttributedString(string: "n4", attributes: [.font: NSFont.systemFont(ofSize: 0.075, weight: .heavy), .foregroundColor: NSColor(white: 0.95, alpha: 0.9)])
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        name.draw(at: NSPoint(x: 1.20, y: -0.052))
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func drawNeck(_ c: CGContext) {
        let n = half(1)
        // fretboard
        // Drawn further than the body lets it be seen; the stage cuts it at boardStart.
        let b0 = 1 - (1 - twelfth) * board, fb = CGMutablePath()
        fb.move(to: CGPoint(x: b0, y: half(b0))); fb.addLine(to: CGPoint(x: 1, y: n)); fb.addLine(to: CGPoint(x: 1, y: -n)); fb.addLine(to: CGPoint(x: b0, y: -half(b0)))
        fb.closeSubpath()
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: rgb(0, 0, 0, 0.6))
        c.addPath(fb); c.setFillColor(rgb(0.18, 0.09, 0.06)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(fb); c.clip()
        c.drawLinearGradient(gradient([(0, rgb(0.30, 0.16, 0.10)), (0.5, rgb(0.15, 0.07, 0.05)), (1, rgb(0.10, 0.05, 0.04))]),
                             start: CGPoint(x: 0, y: 0.1), end: CGPoint(x: 0, y: -0.1), options: [])
        func fretX(_ f: Int) -> Double { 1 - (1 - twelfth) * GuitarEngine.part(ofFret: Double(f)) }
        for f in 1...22 {
            let x = fretX(f), y = half(x)
            c.setStrokeColor(rgb(0.84, 0.84, 0.80)); c.setLineWidth(0.0065)
            c.move(to: CGPoint(x: x, y: -Double(y))); c.addLine(to: CGPoint(x: x, y: Double(y))); c.strokePath()
            if [3, 5, 7, 9, 12, 15, 17, 19, 21].contains(f) {
                let m = (x + fretX(f - 1)) / 2
                c.setFillColor(rgb(0.93, 0.92, 0.86))
                for y in f == 12 ? [-0.032, 0.032] : [0] { c.fillEllipse(in: CGRect(x: m - 0.0095, y: y - 0.0095, width: 0.019, height: 0.019)) }
            }
        }
        c.restoreGState()
        c.setFillColor(rgb(0.95, 0.94, 0.88)); c.fill(CGRect(x: 0.994, y: -n, width: 0.014, height: n * 2))
    }
}
