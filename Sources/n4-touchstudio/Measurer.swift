import AppKit
import AVFoundation
import StudioCore

/// What the stage shows during a measuring session.
struct Cue { var title = "", note = "", at: Vec?, finger: Vec?, wait = 0.0, now = false }

/// n4-touchstudio --measure folder: asks for frets, strings and fingers, and records what the camera sees.
/// Writes video.mp4, sheet.json (what was asked, when, on which guitar) and result.json. Used on the camera queue.
final class Measurer {
    let folder: URL
    private(set) var cue = Cue()
    private(set) var done = false
    private var recorder: Recorder?, sheet: Sheet?, judge: Judge?, since: Double?, sounded = -1

    init(_ path: String) {
        folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        cue.title = L("Open the guitar", "Gitarı aç")
        cue.note = L("Touch your fingertips together, then pull your hands apart", "Parmak uçlarını birleştir, sonra ellerini çapraz aç")
    }

    static func title(_ a: Ask) -> String {
        let string = L("string \(6 - a.string)", "\(6 - a.string). tel")
        return a.kind == .pluck ? L("Touch the string at the mark · \(string)", "İşaretteki tele dokun · \(string)")
            : L("Any finger on the mark · fret \(a.fret) · \(string)", "En rahat parmağınla işarete bas")
    }

    func add(_ b: CVPixelBuffer, _ hands: [HandObs], _ events: [GuitarEvent], _ engine: GuitarEngine, _ synth: Synth, aspect: Double, steady: Bool, _ t: Double) {
        guard !done else { return }
        guard let sheet, let judge, let recorder else { wait(hands, engine, aspect, steady, t); return }
        recorder.add(b, t)
        let now = recorder.seconds(t)
        judge.add(now, hands, chord: engine.chord, held: engine.held6, events: events)
        guard let i = sheet.asks.firstIndex(where: { now < $0.end }) else { finish(); return }
        let a = sheet.asks[i], first = i == 0 && now < a.ready
        cue = Cue(at: sheet.target(a), wait: first ? 1 : min(1, max(0, (a.go - now) / (a.go - a.ready))), now: now >= a.go)
        cue.title = Self.title(a)
        cue.note = first ? L("The guitar stays still now. Get ready: \(Int(a.ready - now) + 1)", "Gitar artık sabit. Hazırlan: \(Int(a.ready - now) + 1)")
            : cue.now ? (a.kind == .press ? L("PRESS", "BAS") : L("PLUCK", "ÇAL")) + "   \(i + 1)/\(sheet.asks.count)" : "\(i + 1)/\(sheet.asks.count)"
        if cue.now, sounded != i {        // the signal is the note itself; a plucked one the player makes
            sounded = i
            if a.kind == .press { synth.fret(string: a.string, a.fret); synth.pluck(string: a.string, velocity: 0.6, delay: 0) }
        }
        if a.kind == .pluck {
            for e in events { if case .pluck(let s, let v, let d) = e { synth.fret(string: s, 0); synth.pluck(string: s, velocity: v, delay: d) } }
        }
    }

    private func wait(_ hands: [HandObs], _ engine: GuitarEngine, _ aspect: Double, _ steady: Bool, _ t: Double) {
        guard engine.phase == .playing, steady else { since = nil; return }
        since = since ?? t
        guard t - since! > 1.5 else { return }
        guard engine.scale < 1.5, hands.count == 2, hands.allSatisfy({ $0.ok(0) }) else {
            cue.title = L("Too near the camera", "Kameraya çok yakınsın")
            cue.note = L("Step back until both wrists are in the picture", "İki bileğin de görünene kadar geri çekil")
            return
        }
        let s = Sheet(guitar: engine.guitar, asks: Sheet.asks(from: 4))
        guard s.asks.map(s.target).allSatisfy({ $0.x > 0.04 && $0.x < aspect - 0.04 && $0.y > 0.17 && $0.y < 0.96 }) else {
            cue.title = L("The neck leaves the picture", "Sap ekrandan taşıyor")
            cue.note = L("Step back a little, or open the guitar more to the middle", "Biraz geri çekil ya da gitarı daha ortada aç")
            return
        }
        engine.held = true
        sheet = s; judge = Judge(s)
        recorder = Recorder(folder.appendingPathComponent("video.mp4").path)
    }

    private func finish() {
        done = true
        let r = judge!.result, s = sheet!, folder = folder
        cue = Cue(title: L("Done, thank you", "Bitti, eline sağlık"), note: r.score.line)
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        try? e.encode(s).write(to: folder.appendingPathComponent("sheet.json"))
        try? e.encode(r).write(to: folder.appendingPathComponent("result.json"))
        recorder!.finish { ok in print("measured", folder.path, ok ? "" : "but the video was not written"); print(r.score.report); fflush(stdout) }
    }
}

extension Judge.Result.Score {
    private func pc(_ n: Int, _ of: Int) -> String { of == 0 ? "-" : "\(Int((100 * Double(n) / Double(of)).rounded()))%" }
    var line: String {
        L("note \(pc(note, presses)) · fret \(pc(nearFret, presses)) · string \(pc(nearString, presses)) · plucks \(pc(right, plucks))",
          "nota \(pc(note, presses)) · perde \(pc(nearFret, presses)) · tel \(pc(nearString, presses)) · tel çalma \(pc(right, plucks))")
    }
    var report: String {
        """
        presses \(presses), fingertip seen in \(seen)
        the guitar plays the right note on the asked string: finger by finger \(pc(note, presses)), one chord for the hand \(pc(hand, presses)); other strings held \(String(format: "%.1f", others))
        whichever fingertip was nearest: right fret \(pc(nearFret, presses)), right string \(pc(nearString, presses))
        fret   from the whole hand (what the guitar plays) \(pc(hand, presses)), from the fingertip \(pc(fret, presses)), usual miss removed \(pc(fretFixed, presses)) (it was \(String(format: "%+.2f", fretOff)) frets)
        string from the fingertip \(pc(string, presses)), usual miss removed \(pc(stringFixed, presses)) (it was \(String(format: "%+.2f", stringOff)) strings)
        finger the asked one is nearest to the target \(pc(finger, presses))
        plucks \(plucks), right string \(pc(right, plucks)), other strings sounded \(extra)
        """
    }
}

/// n4-touchstudio --score folder: the same session again from its video, with the tracker and engine of this build.
func score(_ path: String) async throws {
    let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    let sheet = try JSONDecoder().decode(Sheet.self, from: Data(contentsOf: folder.appendingPathComponent("sheet.json")))
    let asset = AVURLAsset(url: folder.appendingPathComponent("video.mp4"))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { print("no video track"); exit(1) }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Camera.pixels])
    reader.add(output); reader.startReading()
    let tracker = Tracker(), engine = GuitarEngine(), judge = Judge(sheet)
    engine.byFinger = true; engine.hold(sheet.guitar)
    while let s = output.copyNextSampleBuffer() {
        guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
        let t = CMSampleBufferGetPresentationTimeStamp(s).seconds
        let hands = tracker.hands(b, t)
        let events = engine.process(hands, motion: tracker.motion(b, near: engine.searchCenter), t)
        judge.add(t, hands, chord: engine.chord, held: engine.held6, events: events)
    }
    print(judge.result.score.report)
    for p in judge.result.presses {
        print("finger \(p.task.finger + 1) fret \(p.task.fret) string \(6 - p.task.string)", p.fret.map { String(format: "  off %+.2f frets %+.2f strings", $0, p.string!) } ?? "  not seen", " plays fret \(p.note ?? -1), hand fret \(p.hand ?? -1), nearest finger \((p.nearest ?? -1) + 1)")
    }
}

/// n4-touchstudio --sheet folder n out.png: how the session looked while it asked for number n.
func sheetPicture(_ path: String, _ n: Int, _ out: String) async throws {
    let folder = URL(fileURLWithPath: path)
    let sheet = try JSONDecoder().decode(Sheet.self, from: Data(contentsOf: folder.appendingPathComponent("sheet.json"))), a = sheet.asks[n]
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: folder.appendingPathComponent("video.mp4")))
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    let img = try await g.image(at: CMTime(seconds: a.go + 0.5, preferredTimescale: 600)).image
    let W = 1280, H = 1280 * img.height / img.width, stage = Stage(scale: 1), engine = GuitarEngine()
    engine.hold(sheet.guitar); stage.drive = false
    stage.layout(CGRect(x: 0, y: 0, width: W, height: H), aspect: Double(W) / Double(H))
    stage.update(frame: img, hands: [], engine: engine.state, events: [], now: 100)
    stage.show(Cue(title: Measurer.title(a), note: "\(n + 1)/\(sheet.asks.count)", at: sheet.target(a), wait: 0.3, now: false))
    CATransaction.flush()
    let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    stage.root.render(in: c)
    try NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
}
