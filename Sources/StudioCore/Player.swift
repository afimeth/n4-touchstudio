/// Turns guitar events into notes. Same code for the live app and for --replay.
public final class Player {
    public let synth: Synth
    public private(set) var drive = true
    private var sounding = -1

    public init(_ synth: Synth) { self.synth = synth }

    private func finger(_ chord: Int) {
        sounding = chord
        for (i, f) in Chord.neck[chord].frets(drive: drive).enumerated() { synth.fret(string: i, f) }
    }

    public func setDrive(_ on: Bool) { drive = on; synth.setDrive(on); if sounding >= 0 { finger(sounding) } }

    public func handle(_ events: [GuitarEvent], _ engine: GuitarEngine) {
        for e in events {
            switch e {
            case .appear:
                finger(engine.sounding)
                for i in 0..<6 { synth.pluck(string: i, velocity: 0.45, delay: 0.05 * Double(i)) }   // it arrives ringing
            case .vanish: synth.mute()
            case .chord:
                finger(engine.sounding)
                for i in 0..<(drive ? 3 : 6) { synth.hammer(string: i, velocity: 0.5, delay: 0.006 * Double(i)) }
            case .finger(let down):
                finger(engine.sounding)
                for i in 0..<3 { synth.pluck(string: i + (drive ? 0 : 3), velocity: down ? 0.45 : 0.32, delay: 0) }
            case .pluck(let s, let v, let d): synth.pluck(string: s, velocity: v, delay: d)
            case .spark: break
            }
        }
    }
}
