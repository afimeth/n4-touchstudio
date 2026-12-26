import AppKit
import AVFoundation
import StudioCore

/// n4-touchstudio --replay clip.mov out : play a video through the same code, without camera
/// or speaker. Prints the events and writes out.mp4 (picture), out.wav (sound) and out.jsonl
/// (the joints and the guitar in every frame).
func replay(_ path: String, _ out: String, clean: Bool) async throws {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { print("no video track"); exit(1) }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output); reader.startReading()

    let tracker = Tracker(), engine = GuitarEngine(), synth = Synth(sampleRate: 48000), player = Player(synth), stage = Stage(scale: 1)
    player.setDrive(!clean); stage.drive = !clean
    var left: [Float] = [], right: [Float] = [], ms: [Double] = [], blurred = 0
    var writer: AVAssetWriter?, input: AVAssetWriterInput?, adaptor: AVAssetWriterInputPixelBufferAdaptor?
    var W = 0, H = 0
    try? FileManager.default.removeItem(atPath: out + ".mp4")
    let ci = CIContext()
    func sound(until t: Double) {
        let n = Int(t * 48000) - left.count
        guard n > 0 else { return }
        var l = [Float](repeating: 0, count: n), r = l
        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in synth.render(n, a.baseAddress!, b.baseAddress!) } }
        left += l; right += r
    }
    var end = 0.0, trace = ""
    while let s = output.copyNextSampleBuffer() {
        guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
        let pts = CMSampleBufferGetPresentationTimeStamp(s), t = pts.seconds
        sound(until: t); end = t
        let t0 = ProcessInfo.processInfo.systemUptime
        let hands = tracker.hands(b, t), motion = tracker.motion(b, near: engine.searchCenter)
        if hands.count < 2, motion != nil { blurred += 1 }
        let events = engine.process(hands, motion: motion, face: tracker.face(b, t, wait: true), t)
        let joints = hands.map { h in "[" + (0..<21).map { String(format: "[%.4f,%.4f,%.2f]", h.p[$0].x, h.p[$0].y, h.c[$0]) }.joined(separator: ",") + "]" }
        let g = engine.state
        trace += String(format: "{\"t\":%.4f,\"on\":%d,\"body\":[%.4f,%.4f],\"angle\":%.4f,\"nut\":%.4f,\"scale\":%.4f,\"chord\":%d,\"hands\":[", t, g.phase == .playing ? 1 : 0, g.body.x, g.body.y, g.angle, g.nut, g.scale, engine.chord) + joints.joined(separator: ",") + "]}\n"
        ms.append((ProcessInfo.processInfo.systemUptime - t0) * 1000)
        player.handle(events, engine)
        for e in events {
            switch e {
            case .pluck(let s, let v, _): print(String(format: "%.2f  pluck %d  %.2f", t, s, v))
            default: print(String(format: "%.2f  ", t) + "\(e)" + (e == .appear ? "" : "  sounding \(engine.sounding)"))
            }
        }
        if writer == nil {
            H = 960; W = Int(960 * tracker.aspect) / 2 * 2
            stage.layout(CGRect(x: 0, y: 0, width: W, height: H), aspect: tracker.aspect)
            let w = try AVAssetWriter(outputURL: URL(fileURLWithPath: out + ".mp4"), fileType: .mp4)
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: W, AVVideoHeightKey: H])
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
            w.add(i); w.startWriting(); w.startSession(atSourceTime: pts)
            writer = w; input = i
        }
        let img = CIImage(cvPixelBuffer: b)
        stage.update(frame: ci.createCGImage(img, from: img.extent)!, hands: hands, engine: engine.state, events: events, now: t)
        CATransaction.flush()
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor!.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: W, height: H, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!),
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        stage.root.render(in: c)
        CVPixelBufferUnlockBaseAddress(pb!, [])
        while !input!.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        adaptor!.append(pb!, withPresentationTime: pts)
    }
    sound(until: end + 1.5)
    input?.markAsFinished()
    await writer?.finishWriting()
    let f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    let buf = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(left.count))!
    buf.frameLength = buf.frameCapacity
    for i in 0..<left.count { buf.floatChannelData![0][i] = left[i]; buf.floatChannelData![1][i] = right[i] }
    try AVAudioFile(forWriting: URL(fileURLWithPath: out + ".wav"), settings: f.settings).write(from: buf)
    try trace.write(toFile: out + ".jsonl", atomically: true, encoding: .utf8)
    ms.sort()
    print("watchers filled \(tracker.watchers.filled) joints, corrected \(tracker.watchers.corrected)")
    print("frames \(ms.count), motion only \(blurred), ms median \(ms[ms.count / 2]), 95% \(ms[ms.count * 95 / 100])")
}
