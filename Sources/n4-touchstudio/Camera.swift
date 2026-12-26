import AVFoundation
import QuartzCore

final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let pixels = kCVPixelFormatType_32BGRA
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "tech.n4u.n4-touchstudio.camera", qos: .userInteractive)
    var onFrame: ((CVPixelBuffer) -> Void)?
    private(set) var device: AVCaptureDevice?

    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
                                         mediaType: .video, position: .unspecified).devices
    }
    static var builtIn: AVCaptureDevice? {
        devices.first { $0.deviceType == .builtInWideAngleCamera && !$0.isContinuityCamera }
    }

    /// Use the camera with this id, or the built-in one. Returns an error text.
    func start(_ id: String?) -> String? {
        guard let d = Self.devices.first(where: { $0.uniqueID == id }) ?? Self.builtIn else { return L("No camera found", "Kamera bulunamadı") }
        // Center Stage pans after the face; the guitar would swim.
        AVCaptureDevice.centerStageControlMode = .app
        AVCaptureDevice.isCenterStageEnabled = false
        guard let input = try? AVCaptureDeviceInput(device: d) else { return L("Could not open the camera", "Kamera açılamadı") }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        guard session.canAddInput(input) else { session.commitConfiguration(); return L("Could not connect the camera", "Kamera bağlanamadı") }
        session.addInput(input)
        if session.outputs.isEmpty {
            let out = AVCaptureVideoDataOutput()
            out.alwaysDiscardsLateVideoFrames = true
            out.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Self.pixels,
                                 kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]]
            out.setSampleBufferDelegate(self, queue: queue)
            session.addOutput(out)
        }
        if let c = session.outputs.first?.connection(with: .video), c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = false   // the stage mirrors
        }
        session.commitConfiguration()
        device = d
        // The lock has to be held across startRunning, or the session picks its own format.
        if let (format, fps) = Self.best(d), (try? d.lockForConfiguration()) != nil {
            d.activeFormat = format
            let one = CMTime(value: 1, timescale: CMTimeScale(fps))
            d.activeVideoMinFrameDuration = one
            // Not letting the rate drop in the dark also caps the exposure, so less blur.
            d.activeVideoMaxFrameDuration = one
            session.startRunning()
            d.unlockForConfiguration()
        } else { session.startRunning() }
        run += 1
        steady = !d.isContinuityCamera
        if !steady { keepRate(d, run, tries: 5) }
        return nil
    }

    private var run = 0          // a new start() ends the old checks
    private var arrived = 0      // frames since the last check
    private(set) var steady = false   // camera queue: the rate has settled

    /// An iPhone falls back to 30 fps while it starts, whatever was asked for, and may still report 60.
    /// Changing the format of a running camera brings the rate back, so count what really arrives.
    /// On the camera queue, like start().
    private func keepRate(_ d: AVCaptureDevice, _ id: Int, tries: Int) {
        guard tries > 0, let (format, fps) = Self.best(d) else { steady = true; return }
        // A start or a format change stops the picture for a moment; do not count that.
        queue.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, id == self.run else { return }
            self.arrived = 0
            let from = CACurrentMediaTime()
            self.queue.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self, id == self.run else { return }
                let rate = Double(self.arrived) / (CACurrentMediaTime() - from)
                if rate > fps * 0.8 { self.steady = true; return }
                if rate > 1, (try? d.lockForConfiguration()) != nil {
                    let one = CMTime(value: 1, timescale: CMTimeScale(fps))
                    // Setting the format it already has does nothing: go through another one.
                    if d.activeFormat == format, let other = d.formats.first(where: { $0 != format }) { d.activeFormat = other }
                    d.activeFormat = format
                    d.activeVideoMinFrameDuration = one
                    d.activeVideoMaxFrameDuration = one
                    d.unlockForConfiguration()
                }
                self.keepRate(d, id, tries: tries - 1)
            }
        }
    }

    /// 4:3, it sees more of the arms. iPhone: at 60 fps, half the blur and delay.
    private static func best(_ d: AVCaptureDevice) -> (AVCaptureDevice.Format, Double)? {
        func size(_ f: AVCaptureDevice.Format) -> CMVideoDimensions { CMVideoFormatDescriptionGetDimensions(f.formatDescription) }
        func fps(_ f: AVCaptureDevice.Format) -> Double { f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0 }
        for (w, h) in d.isContinuityCamera ? [(1920, 1440), (1280, 720)] : [(1760, 1328), (1280, 720)] {
            if let f = d.formats.filter({ size($0).width == w && size($0).height == h }).max(by: { fps($0) < fps($1) }) { return (f, min(60, fps(f))) }
        }
        return nil
    }

    func captureOutput(_ o: AVCaptureOutput, didOutput s: CMSampleBuffer, from c: AVCaptureConnection) {
        arrived += 1
        if let b = CMSampleBufferGetImageBuffer(s) { onFrame?(b) }
    }
}
