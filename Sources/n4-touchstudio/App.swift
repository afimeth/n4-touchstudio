import AppKit
import AVFoundation
import os
import StudioCore

final class StageView: NSView {
    let stage: Stage
    var aspect = 4.0 / 3 { didSet { needsLayout = true } }
    init(_ s: Stage) {
        stage = s
        super.init(frame: .zero)
        layer = CALayer()
        wantsLayer = true
        layer?.addSublayer(s.root)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() { super.layout(); stage.layout(bounds, aspect: aspect) }
}

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let camera = Camera(), tracker = Tracker(), engine = GuitarEngine()
    private let audio = Audio()
    private lazy var player = Player(audio.synth)
    private let stage = Stage(scale: NSScreen.main?.backingScaleFactor ?? 2)
    private lazy var view = StageView(stage)
    private var window: NSWindow!
    private let cameraMenu = NSMenu(title: L("Camera", "Kamera"))
    private let defaults = UserDefaults.standard
    private let log = Logger(subsystem: "tech.n4u.n4-touchstudio", category: "state")
    /// --record file.mp4 [seconds]: until the guitar is put away, or for that long
    private let recorder: Recorder?
    private let recordFor: Double?
    private let bench: Bench?
    private var parts = [Double](repeating: 0, count: 4), slow: [Double] = []   // hands, motion, engine, main thread
    private var vanishedAt: Double?                      // camera queue
    private var frames = 0, firstT = 0.0, busy = 0.0     // camera queue
    private static let welcome = L("Touch your fingertips together, then pull your hands apart", "Parmak uçlarını birleştir, sonra ellerini çapraz aç")

    override init() {
        let a = CommandLine.arguments, i = a.firstIndex(of: "--record")
        recorder = i.flatMap { $0 + 1 < a.count ? Recorder(a[$0 + 1]) : nil }
        recordFor = i.flatMap { $0 + 2 < a.count ? Double(a[$0 + 2]) : nil }
        let k = a.firstIndex(of: "--bench")
        bench = k.flatMap { $0 + 1 < a.count ? Bench(a[$0 + 1], $0 + 2 < a.count ? Double(a[$0 + 2]) ?? 20 : 20) : nil }
        super.init()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        // Two copies would play every note twice: the older one stays.
        let me = NSRunningApplication.current
        if let first = NSRunningApplication.runningApplications(withBundleIdentifier: me.bundleIdentifier ?? "").first(where: {
            $0.processIdentifier != me.processIdentifier && ($0.launchDate ?? .distantPast) <= (me.launchDate ?? .distantFuture) }) {
            first.activate()
            exit(0)
        }
        defaults.register(defaults: ["drive": true])
        menus()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "n4-touchstudio"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = view
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        stage.setHint(recorder == nil ? Self.welcome : L("● Recording: open the guitar, play, then touch your fingertips to put it away", "● Kayıt: gitarı aç, çal, sonra parmaklarını birleştirip kapat"))
        setDrive(defaults.bool(forKey: "drive"))
        if let bench {
            bench.run(on: camera.queue, { [weak self] in self?.frame($0) }) { [self] in
                slow.sort()
                print("sent \(bench.sent) dropped \(bench.dropped)", "median", slow[slow.count / 2], "95%", slow[slow.count * 95 / 100])
                exit(0)
            }
            return
        }
        do { try audio.start() } catch { stage.setHint(L("No sound: ", "Ses açılamadı: ") + error.localizedDescription) }
        camera.onFrame = { [weak self] in self?.frame($0) }
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async { ok ? self.open() : self.stage.setHint(L("No camera permission: System Settings → Privacy & Security → Camera", "Kamera izni yok: Sistem Ayarları → Gizlilik ve Güvenlik → Kamera")) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { camera.session.stopRunning(); audio.stop() }

    private func open() {
        let id = defaults.string(forKey: "camera")
        camera.queue.async { [self] in
            engine.reset(); tracker.reset(); frames = 0; busy = 0
            let err = camera.start(id)
            DispatchQueue.main.async { if let err { self.stage.setHint(err) } }
        }
    }

    // MARK: menus and keys

    private func menus() {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = m
        }
        func item(_ t: String, _ s: Selector, _ k: String, _ mod: NSEvent.ModifierFlags = []) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.keyEquivalentModifierMask = mod
            return i
        }
        add("n4-touchstudio", [item(L("Quit", "Çık"), #selector(NSApplication.terminate(_:)), "q", .command)])
        let d = item(L("Distortion / clean", "Distortion / temiz ton"), #selector(toggleDrive), "d"); d.target = self
        let x = item(L("Put the guitar away", "Gitarı kaldır"), #selector(drop), "x"); x.target = self
        add(L("Guitar", "Gitar"), [d, x])
        add(L("View", "Görünüm"), [item(L("Full screen", "Tam ekran"), #selector(NSWindow.toggleFullScreen(_:)), "f")])
        cameraMenu.delegate = self
        bar.addItem(withTitle: L("Camera", "Kamera"), action: nil, keyEquivalent: "").submenu = cameraMenu
        NSApp.mainMenu = bar
    }
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        for d in Camera.devices {
            let i = m.addItem(withTitle: d.localizedName + (d.isContinuityCamera ? " (60 fps)" : ""), action: #selector(pick), keyEquivalent: "")
            i.target = self; i.representedObject = d.uniqueID
            i.state = d.uniqueID == camera.device?.uniqueID ? .on : .off
        }
    }
    @objc private func pick(_ i: NSMenuItem) { defaults.set(i.representedObject as? String, forKey: "camera"); open() }
    @objc private func toggleDrive() { setDrive(!defaults.bool(forKey: "drive")) }
    @objc private func drop() { camera.queue.async { self.engine.reset(); self.player.synth.mute() } }
    private func setDrive(_ on: Bool) {
        defaults.set(on, forKey: "drive")
        stage.drive = on
        camera.queue.async { self.player.setDrive(on) }
    }

    // MARK: frames (camera queue)

    private func frame(_ b: CVPixelBuffer) {
        let t = ProcessInfo.processInfo.systemUptime
        let hands = tracker.hands(b, t)
        let t1 = ProcessInfo.processInfo.systemUptime
        let motion = tracker.motion(b, near: engine.searchCenter)
        let t2 = ProcessInfo.processInfo.systemUptime
        let events = engine.process(hands, motion: motion, face: tracker.face(b, t), t)
        player.handle(events, engine)
        if let r = recorder, !r.done, camera.steady {
            r.add(b, t)
            if events.contains(.vanish) { vanishedAt = t }
            if r.seconds(t) > recordFor ?? 90 || t - (vanishedAt ?? t) > 1 {
                let n = r.frames, s = r.seconds(t)
                r.finish { ok in
                    self.log.notice("recorded \(n) frames, \(s, format: .fixed(precision: 1)) s, ok \(ok)")
                    DispatchQueue.main.async { self.stage.setHint(ok ? L("Recording saved", "Kayıt bitti, teşekkürler") : L("Could not save the recording", "Kayıt yazılamadı")) }
                }
            }
        }
        let state = engine.state, aspect = tracker.aspect
        let t3 = ProcessInfo.processInfo.systemUptime
        busy += t3 - t
        parts[0] += t1 - t; parts[1] += t2 - t1; parts[2] += t3 - t2
        if bench != nil { slow.append((t3 - t) * 1000) }
        if frames == 0 { firstT = t }
        frames += 1
        if frames % 300 == 0 {
            let fps = 299 / (t - firstT), ms = busy / 300 * 1000
            log.notice("\(CVPixelBufferGetWidth(b))x\(CVPixelBufferGetHeight(b)) \(fps, format: .fixed(precision: 1)) fps, \(ms, format: .fixed(precision: 1)) ms per frame, audio latency \(self.audio.latency * 1000, format: .fixed(precision: 1)) ms")
            if bench != nil { print(String(format: "%.1f fps  %.1f ms  hands %.1f  motion %.1f  engine %.1f  main %.1f  playing \(engine.phase == .playing)", fps, ms, parts[0] / 0.3, parts[1] / 0.3, parts[2] / 0.3, parts[3] / 0.3)); fflush(stdout) }
            firstT = t; busy = 0; frames = 1; parts = [0, 0, 0, 0]
        }
        if events.contains(.appear) || events.contains(.vanish) { log.notice("\(String(describing: events), privacy: .public)") }
        DispatchQueue.main.async { [self] in
            if abs(view.aspect - aspect) > 0.001 { view.aspect = aspect; view.layoutSubtreeIfNeeded() }
            let m = ProcessInfo.processInfo.systemUptime
            stage.update(frame: b, hands: hands, engine: state, events: events, now: t)
            let spent = ProcessInfo.processInfo.systemUptime - m
            if bench != nil { camera.queue.async { self.parts[3] += spent } }
            if events.contains(.appear) { stage.setHint("") }
            if events.contains(.vanish) { stage.setHint(Self.welcome) }
        }
    }
}
