/// Turns guitar events into notes. Same code for the live app and for --replay.
public final class Player {
    public let synth: Synth
    public private(set) var drive = true
    private var sounding = -1, byFinger = false, held = [Int?](repeating: nil, count: 6), bent = [Double](repeating: 0, count: 6), palm = [Bool](repeating: false, count: 6)

    public init(_ synth: Synth) { self.synth = synth }

    private func finger(_ chord: Int) {
        sounding = chord
        for (i, f) in Chord.neck[chord].frets(drive: drive).enumerated() { synth.fret(string: i, f) }
    }

    private func open(_ held: [Int?]) { self.held = held; bent = Array(repeating: 0, count: 6); for (i, f) in frets.enumerated() { synth.fret(string: i, f) } }
    /// Normally a real guitar: a string without a finger is open.
    private var frets: [Int] { easy ? Easy.frets(held, drive: drive) : held.map { $0 ?? 0 } }
    public private(set) var easy = false
    public func setEasy(_ on: Bool) { easy = on; if byFinger { open(held) } }
    /// What the display says: the chord of all six strings, or nothing if it has no name.
    public var chordName: String? { Theory.chord(zip(Synth.tuning, frets).map(+)) }
    public func noteName(_ n: (string: Int, fret: Int)) -> String { Theory.name(Synth.tuning[n.string] + frets[n.string]) }

    public func setByFinger(_ on: Bool, _ engine: GuitarEngine) {
        byFinger = on; engine.byFinger = on
        if on { open(engine.held6) } else { finger(engine.sounding) }
    }

    public func setDrive(_ on: Bool) { drive = on; synth.setDrive(on); if byFinger { open(held) } else if sounding >= 0 { finger(sounding) } }

    public func handle(_ events: [GuitarEvent], _ engine: GuitarEngine) {
        for e in events {
            switch e {
            case .appear:
                if byFinger { open(engine.held6) } else { finger(engine.sounding) }
                for i in 0..<6 { synth.pluck(string: i, velocity: 0.45, delay: 0.05 * Double(i)) }   // it arrives ringing
            case .hold(let s, let f, let tap):
                held[s] = f
                synth.pitch(string: s, Double(Synth.tuning[s] + frets[s]) + bent[s])   // a ringing string changes its note: hammer-on, pull-off, slide
                if tap { synth.hammer(string: s, velocity: 0.45, delay: 0) }
            case .bend(let s, let by):
                bent[s] = by
                synth.pitch(string: s, Double(Synth.tuning[s] + frets[s]) + by)
            case .palm(let s, let on): palm[s] = on; synth.palm(string: s, on)
            case .vanish:
                for i in 0..<6 where palm[i] { palm[i] = false; synth.palm(string: i, false) }
                synth.mute()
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

    /// The violin, once per picture.
    public func handle(_ events: [GuitarEvent], _ v: ViolinEngine) {
        if events.contains(.vanish) || !v.playing { synth.mute(); return }
        synth.bow(press: v.press, speed: v.speed, midi: (0..<4).map(v.midi))
    }

    public func handle(_ events: [KeyEvent]) {
        for e in events {
            switch e {
            case .down(let m, let v): synth.down(m, velocity: v)
            case .up(let m): synth.up(m)
            case .vanish: synth.mute()
            case .spark, .appear: break
            }
        }
    }

    /// Chord of the strings while something is held, else the newest note.
    public func label(_ e: GuitarEngine) -> String {
        guard byFinger, e.held6.contains(where: { $0 != nil }) else { return "" }
        let palm = e.palm.contains(true) ? " P.M." : ""         // as in tablature
        if let s = e.bends.indices.max(by: { e.bends[$0] < e.bends[$1] }), let b = Bend.name(e.bends[s]) { return noteName((s, e.held6[s] ?? 0)) + " " + b + palm }
        return named(e) + palm
    }
    private func named(_ e: GuitarEngine) -> String {
        if let c = chordName { return c }
        if let n = e.lastNote, e.held6[n.string] != nil { return noteName(n) }
        let i = e.held6.lastIndex { $0 != nil }!              // the newest one was lifted: the highest string still held
        return noteName((i, e.held6[i]!))
    }
}
