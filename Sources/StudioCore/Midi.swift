import CoreMIDI
import Foundation

public enum MidiEvent: Equatable {
    case down(Int, velocity: Double), up(Int), pedal(Bool), still
    /// One word of MIDI 1.0 as CoreMIDI hands it over.
    init?(word w: UInt32) {
        guard w >> 28 == 2 else { return nil }
        let a = Int(w >> 8 & 0x7f), b = Int(w & 0x7f)
        switch w >> 20 & 0xf {
        case 9: self = b > 0 ? .down(a, velocity: Double(b) / 127) : .up(a)
        case 8: self = .up(a)
        case 11 where a == 64: self = .pedal(b >= 64)
        case 11 where a == 120 || a == 123: self = .still
        default: return nil
        }
    }
    var word: UInt32 {
        func w(_ s: UInt32, _ a: Int, _ b: Int) -> UInt32 { 2 << 28 | s << 20 | UInt32(a & 0x7f) << 8 | UInt32(b & 0x7f) }
        switch self {
        case .down(let m, let v): return w(9, m, max(1, min(127, Int((v * 127).rounded()))))
        case .up(let m): return w(8, m, 0)
        case .pedal(let on): return w(11, 64, on ? 127 : 0)
        case .still: return w(11, 123, 0)
        }
    }
}

/// Every MIDI keyboard that is plugged in plays here, and what is played in the air goes out as a MIDI source
/// other music programs can listen to.
public final class Midi {
    private var client = MIDIClientRef(), port = MIDIPortRef(), out = MIDIEndpointRef(), joined = Set<MIDIEndpointRef>()
    /// Names of the keyboards that are heard.
    public private(set) var names: [String] = []
    public var changed: (() -> Void)?

    /// `heard` comes on CoreMIDI's own thread.
    public init?(name: String, heard: @escaping (MidiEvent) -> Void) {
        guard MIDIClientCreateWithBlock(name as CFString, &client, { [weak self] n in
            let id = n.pointee.messageID
            if id == .msgObjectAdded || id == .msgObjectRemoved || id == .msgSetupChanged { DispatchQueue.main.async { self?.join() } }
        }) == noErr else { return nil }
        guard MIDIInputPortCreateWithProtocol(client, "in" as CFString, ._1_0, &port, { list, _ in
            for p in list.unsafeSequence() {
                for w in p.words() { if let e = MidiEvent(word: w) { heard(e) } }
            }
        }) == noErr, MIDISourceCreateWithProtocol(client, name as CFString, ._1_0, &out) == noErr else { MIDIClientDispose(client); return nil }
        join()
    }
    deinit { MIDIClientDispose(client) }

    /// Listens to all sources but its own.
    public func join() {
        let all = (0..<MIDIGetNumberOfSources()).map(MIDIGetSource).filter { $0 != out && $0 != 0 }
        for e in all where !joined.contains(e) { MIDIPortConnectSource(port, e, nil) }
        joined = Set(all)
        let now = all.map { e -> String in
            var s: Unmanaged<CFString>?
            return MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &s) == noErr ? (s?.takeRetainedValue() as String? ?? "?") : "?"
        }
        if now != names { names = now; changed?() }
    }

    public func send(_ e: MidiEvent) {
        var list = MIDIEventList(), word = e.word
        let p = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, p, 0, 1, &word)
        MIDIReceivedEventList(out, &list)
    }
}
