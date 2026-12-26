import AVFoundation

/// Writes the untouched camera picture, so that a real performance can go through --replay.
/// Only with --record on the command line. Used on the camera queue.
final class Recorder {
    let url: URL
    private var writer: AVAssetWriter?, input: AVAssetWriterInput?, adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var t0 = 0.0
    private(set) var frames = 0
    private(set) var done = false

    init(_ path: String) { url = URL(fileURLWithPath: path); try? FileManager.default.removeItem(at: url) }

    func add(_ b: CVPixelBuffer, _ t: Double) {
        guard !done else { return }
        if writer == nil {
            guard let w = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { done = true; return }
            let size = (CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b))
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.0, AVVideoHeightKey: size.1,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 20_000_000]])
            i.expectsMediaDataInRealTime = true
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: nil)
            w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero)
            writer = w; input = i; t0 = t
        }
        if input!.isReadyForMoreMediaData, adaptor!.append(b, withPresentationTime: CMTime(seconds: t - t0, preferredTimescale: 60000)) { frames += 1 }
    }

    func seconds(_ t: Double) -> Double { writer == nil ? 0 : t - t0 }

    func finish(_ then: @escaping (Bool) -> Void) {
        guard !done, let w = writer else { return }
        done = true
        input?.markAsFinished()
        w.finishWriting { then(w.status == .completed) }
    }
}
