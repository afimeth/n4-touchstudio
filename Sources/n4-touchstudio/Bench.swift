import AVFoundation
import QuartzCore

/// n4-touchstudio --bench clip.mov [seconds]: the real window and the real frame path at 60 pictures a second,
/// from a video instead of the camera, without sound. Prints where the time goes.
final class Bench {
    let path: String, seconds: Double
    private(set) var sent = 0, dropped = 0
    private var working = false
    private let lock = NSLock()
    init(_ path: String, _ seconds: Double) { self.path = path; self.seconds = seconds }

    func run(on queue: DispatchQueue, _ frame: @escaping (CVPixelBuffer) -> Void, done: @escaping () -> Void) {
        Thread.detachNewThread { [self] in
            let start = CACurrentMediaTime()
            while CACurrentMediaTime() - start < seconds {
                let asset = AVURLAsset(url: URL(fileURLWithPath: path)), wait = DispatchSemaphore(value: 0)
                var track: AVAssetTrack?
                asset.loadTracks(withMediaType: .video) { t, _ in track = t?.first; wait.signal() }
                wait.wait()
                guard let track, let reader = try? AVAssetReader(asset: asset) else { print("no video"); break }
                let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Camera.pixels,
                                                                                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
                reader.add(out); reader.startReading()
                var next = CACurrentMediaTime()
                while let s = out.copyNextSampleBuffer(), CACurrentMediaTime() - start < seconds {
                    guard let b = CMSampleBufferGetImageBuffer(s) else { continue }
                    next += 1 / 60
                    let d = next - CACurrentMediaTime()
                    if d > 0 { Thread.sleep(forTimeInterval: d) }
                    sent += 1
                    lock.lock(); let late = working; working = true; lock.unlock()
                    if late { dropped += 1; continue }           // as the camera output does
                    queue.async { frame(b); self.lock.lock(); self.working = false; self.lock.unlock() }
                }
                reader.cancelReading()
            }
            queue.async(execute: done)
        }
    }
}
