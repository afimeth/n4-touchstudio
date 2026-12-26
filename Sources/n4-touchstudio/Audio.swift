import AVFoundation
import CoreAudio
import StudioCore

final class Audio {
    let synth: Synth
    private let engine = AVAudioEngine()
    private(set) var latency = 0.0

    init() {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        synth = Synth(sampleRate: rate > 0 ? rate : 48000)
        let f = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48000, channels: 2)!
        let synth = synth
        let source = AVAudioSourceNode(format: f) { _, _, n, list in
            let b = UnsafeMutableAudioBufferListPointer(list)
            synth.render(Int(n), b[0].mData!.assumingMemoryBound(to: Float.self), b[1].mData!.assumingMemoryBound(to: Float.self))
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: f)
        // headphones in or out: the engine stops itself, start again
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in try? self?.start() }
    }

    func start() throws {
        var frames: UInt32 = 128
        if let unit = engine.outputNode.audioUnit {
            AudioUnitSetProperty(unit, kAudioDevicePropertyBufferFrameSize, kAudioUnitScope_Global, 0, &frames, 4)
        }
        try engine.start()
        latency = engine.outputNode.presentationLatency
    }
    func stop() { engine.stop() }
}
