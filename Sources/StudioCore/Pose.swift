import Foundation

/// The guitar in front of the camera. One unit is a picture height at the guitar; the camera looks from (0, 0, focal)
/// at the middle of the picture, x to the right, y up, z towards the camera.
/// Worked out so that the strings and frets come out exactly where the engine has them in the picture.
public struct Pose: Equatable {
    public var at: Vec3, along: Vec3, up: Vec3, out: Vec3     // plucking point; towards the nut, towards the low E, out of the strings
    /// Lengths on the guitar, from the plucking point: to the nut, the bridge and the end of the fretboard.
    public var nut: Double, bridge: Double, board: Double
    private var lean: Double, short: Double

    /// Everything in picture heights: multiply the engine's lengths by its scale before, and divide `lean` by it.
    public init(body: Vec, angle: Double, side: Double, nut: Double, bridge: Double, board: Double, lean: Double, aspect: Double) {
        let f = Hand3D.focal, p = Vec3(body.x - aspect / 2, 0.5 - body.y, 0), a = Vec3(cos(angle), -sin(angle), 0), k = lean * f
        // The direction whose picture is `a`, for a line that gets farther from the camera as it goes.
        let d = Vec3(a.x + lean * p.x, a.y + lean * p.y, -k)
        short = 1 / d.length
        along = d * short
        let c = Vec3(sin(angle) * side, cos(angle) * side, 0), u = c - along * c.dot(along)
        up = u * (1 / u.length)
        let o = Vec3(along.y * up.z - along.z * up.y, along.z * up.x - along.x * up.z, along.x * up.y - along.y * up.x)
        out = o.z < 0 ? o * -1 : o
        at = p
        self.lean = lean
        (self.nut, self.bridge, self.board) = (0, 0, board / short)
        self.nut = length(nut); self.bridge = length(bridge)
    }

    /// On the guitar, for a distance along the neck in the picture.
    public func length(_ x: Double) -> Double { x / (1 - lean * x) / short }
    /// Where a place on the guitar is: along the neck, towards the low E, out of the strings.
    public func point(_ x: Double, _ y: Double, _ z: Double = 0) -> Vec3 { at + along * x + up * y + out * z }
    /// Where the camera shows it, in picture units, y down.
    public static func picture(_ v: Vec3, aspect: Double) -> Vec {
        let k = Hand3D.focal / (Hand3D.focal - v.z)
        return Vec(v.x * k + aspect / 2, 0.5 - v.y * k)
    }
}
