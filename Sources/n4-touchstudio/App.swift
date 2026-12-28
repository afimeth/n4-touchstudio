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
    private let fiddle = ViolinEngine(), keyboard = KeyboardEngine()
    private var instrument = Instrument.guitar           // camera queue: what is played
    private var midi: Midi?                              // set once, before the camera starts
    private var pedalMonitor: Any?
    private let audio = Audio()
    private let hands3 = Hands3D(keep: true)
    private var in3D = false, solid = true               // camera queue: show the hands in 3D; the guitar is 3D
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
    /// --measure folder
    private let measurer: Measurer?
    private var parts = [Double](repeating: 0, count: 4), slow: [Double] = []   // hands, motion, engine, main thread
    private var vanishedAt: Double?                      // camera queue
    private var looks = 0, frames = 0, firstT = 0.0, busy = 0.0     // camera queue
    private static let welcome = L("Touch your fingertips together, then pull your hands apart", "Parmak uçlarını birleştir, sonra ellerini çapraz aç")

    override init() {
        let a = CommandLine.arguments, i = a.firstIndex(of: "--record")
        recorder = i.flatMap { $0 + 1 < a.count ? Recorder(a[$0 + 1]) : nil }
        recordFor = i.flatMap { $0 + 2 < a.count ? Double(a[$0 + 2]) : nil }
        let k = a.firstIndex(of: "--bench")
        bench = k.flatMap { $0 + 1 < a.count ? Bench(a[$0 + 1], $0 + 2 < a.count ? Double(a[$0 + 2]) ?? 20 : 20) : nil }
        let m = a.firstIndex(of: "--measure")
        measurer = m.flatMap { $0 + 1 < a.count ? Measurer(a[$0 + 1]) : nil }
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
        defaults.register(defaults: ["drive": true, "byFinger": true, "guitar3d": true])
        solid = defaults.bool(forKey: "guitar3d") && !CommandLine.arguments.contains("--flat"); stage.in3D = solid
        let easy = measurer == nil && defaults.bool(forKey: "easy")
        let one = measurer != nil || defaults.bool(forKey: "byFinger")
        camera.queue.async { self.player.setByFinger(one, self.engine); self.player.setEasy(easy) }
        in3D = measurer == nil && (defaults.bool(forKey: "hands3d") || CommandLine.arguments.contains("--3d"))
        let asked = Instrument.asked, start = measurer != nil || !Self.hasOthers ? .guitar : asked != .guitar ? asked : bench != nil ? .guitar : Instrument(rawValue: defaults.integer(forKey: "instrument")) ?? .guitar
        let sound = KeySound(rawValue: defaults.string(forKey: "keySound") ?? "") ?? .piano
        _ = player                                       // MIDI comes on its own thread and must find it ready
        if measurer == nil, bench == nil {
            midi = Midi(name: "n4-touchstudio") { [weak self] in self?.plugged($0) }
            midi?.changed = { [weak self] in self?.midiNames() }
        }
        fiddle.tuned = defaults.bool(forKey: "violinTuned")
        stage.instrument = start
        camera.queue.async { self.instrument = start; self.player.synth.setSound(sound); self.player.synth.play(start) }
        pedalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in      // the space bar is the sustain pedal
            guard let self, stage.instrument == .keys, e.keyCode == 49, !e.modifierFlags.contains(.command) else { return e }
            if !e.isARepeat { player.synth.pedal(e.type == .keyDown); midi?.send(.pedal(e.type == .keyDown)) }
            return nil
        }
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
        if measurer == nil { setDrive(defaults.bool(forKey: "drive")) } else { stage.setHint(""); stage.drive = false; player.setDrive(false) }
        stage.prepare()
        if let bench {
            stage.counting = true
            bench.run(on: camera.queue, { [weak self] in self?.frame($0) }) { [self] in
                slow.sort()
                print("sent \(bench.sent) dropped \(bench.dropped)", "median", slow[slow.count / 2], "95%", slow[slow.count * 95 / 100])
                DispatchQueue.main.sync {
                    let w = stage.waits.sorted()
                    if !w.isEmpty { print(String(format: "shown \(w.count), lost \(stage.lost), waited for the guitar: median %.1f ms, 95%% %.1f, longest %.1f; room light", w[w.count / 2], w[w.count * 95 / 100], w.last!), stage.lights.map { Int($0) }, "ms") }
                }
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
            engine.reset(); fiddle.reset(); keyboard.reset(); tracker.reset(); frames = 0; busy = 0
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
        instrumentItems = [L("Electric guitar", "Elektro gitar"), L("Violin", "Keman"), L("Keyboard", "Klavye")].enumerated().map { n, name in
            let i = item(name, #selector(pickInstrument(_:)), "\(n + 1)"); i.target = self; i.tag = n; i.state = stage.instrument.rawValue == n ? .on : .off
            return i
        }
        let x = item(L("Put it away", "Çalgıyı kaldır"), #selector(drop), "x"); x.target = self
        add(L("Instrument", "Çalgı"), Self.hasOthers && measurer == nil ? instrumentItems + [.separator(), x] : [x])
        let d = item(L("Distortion / clean", "Distortion / temiz ton"), #selector(toggleDrive), "d"); d.target = self
        let p = item(L("Real frets, finger by finger", "Gerçek perdeler, parmak parmak"), #selector(toggleFingers(_:)), "p"); p.target = self
        p.state = defaults.bool(forKey: "byFinger") ? .on : .off
        let easy = item(L("Help: only notes that fit (E minor pentatonic)", "Yardım: yalnız uyumlu notalar (Mi minör pentatonik)"), #selector(toggleEasy(_:)), ""); easy.target = self
        easy.state = defaults.bool(forKey: "easy") ? .on : .off
        add(L("Guitar", "Gitar"), [d, p, easy])
        if Self.hasOthers {
            let near = item(L("Help: the finger slides to the nearest semitone", "Yardım: parmak en yakın yarım sese kayar"), #selector(toggleTuned(_:)), ""); near.target = self
            near.state = defaults.bool(forKey: "violinTuned") ? .on : .off
            add(L("Violin", "Keman"), [near])
            let now = defaults.string(forKey: "keySound") ?? KeySound.piano.rawValue
            soundItems = zip(KeySound.allCases, [L("Piano", "Piyano"), L("Electric piano", "Elektrikli piyano"), L("Organ", "Org")]).map { s, name in
                let i = item(name, #selector(pickSound(_:)), ""); i.target = self; i.representedObject = s.rawValue; i.state = s.rawValue == now ? .on : .off
                return i
            }
            let lower = item(L("Octave down", "Bir oktav aşağı"), #selector(octaveDown), String(UnicodeScalar(NSLeftArrowFunctionKey)!)), higher = item(L("Octave up", "Bir oktav yukarı"), #selector(octaveUp), String(UnicodeScalar(NSRightArrowFunctionKey)!))
            lower.target = self; higher.target = self
            let pedal = NSMenuItem(title: L("Sustain pedal: hold the space bar", "Pedal: boşluk tuşunu basılı tut"), action: nil, keyEquivalent: "")
            add(L("Keyboard", "Klavye"), soundItems + [.separator(), lower, higher, pedal, .separator(), midiItem])
            midiNames()
        }
        let three = item(L("Hands in 3D", "3D el"), #selector(toggle3D(_:)), "h"); three.target = self; three.state = in3D ? .on : .off
        let g = item(L("Guitar in 3D", "3D gitar"), #selector(toggleSolid(_:)), "g"); g.target = self; g.state = solid ? .on : .off
        add(L("View", "Görünüm"), [g, three, item(L("Full screen", "Tam ekran"), #selector(NSWindow.toggleFullScreen(_:)), "f")])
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
    @objc private func drop() { camera.queue.async { self.release(); self.engine.reset(); self.fiddle.reset(); self.keyboard.reset(); self.player.synth.mute() } }
    /// The others are only drawn in 3D, and that needs macOS 15.
    private static var hasOthers: Bool { if #available(macOS 15, *) { return true } else { return false } }
    private var instrumentItems: [NSMenuItem] = [], soundItems: [NSMenuItem] = []
    private let midiItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    @objc private func pickInstrument(_ i: NSMenuItem) {
        guard let to = Instrument(rawValue: i.tag), to != stage.instrument else { return }
        defaults.set(to.rawValue, forKey: "instrument"); stage.instrument = to; stage.prepare()
        for k in instrumentItems { k.state = k === i ? .on : .off }
        stage.setHint(Self.welcome)
        camera.queue.async { [self] in release(); engine.reset(); fiddle.reset(); keyboard.reset(); player.synth.mute(); player.synth.play(to); hands3?.reset(); instrument = to }
    }
    @objc private func pickSound(_ i: NSMenuItem) {
        guard let s = (i.representedObject as? String).flatMap(KeySound.init) else { return }
        defaults.set(s.rawValue, forKey: "keySound"); player.synth.setSound(s)
        for k in soundItems { k.state = k === i ? .on : .off }
    }
    @objc private func octaveDown() { shift(-1) }
    @objc private func octaveUp() { shift(1) }
    private func shift(_ by: Int) { camera.queue.async { [self] in release(); keyboard.shift(by) } }
    private func midiNames() {
        let n = midi?.names ?? []
        midiItem.title = n.isEmpty ? L("No MIDI keyboard connected", "Bağlı MIDI klavye yok") : "MIDI: " + n.joined(separator: ", ")
    }
    /// Camera queue: nothing stays pressed when the keyboard goes or changes.
    private func release() { for m in keyboard.down { player.synth.up(m); midi?.send(.up(m)) } }
    /// From a real keyboard, on the MIDI system's thread: it sounds at once and is drawn with the next picture.
    private func plugged(_ e: MidiEvent) {
        let t = ProcessInfo.processInfo.systemUptime
        switch e {
        case .down(let m, let v): player.synth.down(m, velocity: v); camera.queue.async { if self.instrument == .keys { self.keyboard.plugged(m, true, t) } }
        case .up(let m): player.synth.up(m); camera.queue.async { self.keyboard.plugged(m, false, t) }
        case .pedal(let on): player.synth.pedal(on)
        case .still: player.synth.mute()
        }
    }
    @objc private func toggleTuned(_ i: NSMenuItem) {
        let on = !defaults.bool(forKey: "violinTuned")
        defaults.set(on, forKey: "violinTuned"); i.state = on ? .on : .off
        camera.queue.async { self.fiddle.tuned = on }
    }
    @objc private func toggleFingers(_ i: NSMenuItem) {
        let on = !defaults.bool(forKey: "byFinger")
        defaults.set(on, forKey: "byFinger"); i.state = on ? .on : .off
        camera.queue.async { self.player.setByFinger(on, self.engine) }
    }
    @objc private func toggleEasy(_ i: NSMenuItem) {
        let on = !defaults.bool(forKey: "easy")
        defaults.set(on, forKey: "easy"); i.state = on ? .on : .off
        camera.queue.async { self.player.setEasy(on) }
    }
    @objc private func toggle3D(_ i: NSMenuItem) {
        let on = !defaults.bool(forKey: "hands3d")
        defaults.set(on, forKey: "hands3d"); i.state = on ? .on : .off
        if on, hands3 == nil { stage.setHint(L("The 3D hand model is missing", "3D el modeli yok")) }
        camera.queue.async { self.in3D = on; self.hands3?.reset() }
    }
    @objc private func toggleSolid(_ i: NSMenuItem) {
        let on = !defaults.bool(forKey: "guitar3d")
        defaults.set(on, forKey: "guitar3d"); i.state = on ? .on : .off
        stage.in3D = on
        camera.queue.async { self.solid = on; self.hands3?.reset() }
    }
    private func setDrive(_ on: Bool) {
        defaults.set(on, forKey: "drive")
        stage.drive = on
        camera.queue.async { self.player.setDrive(on) }
    }

    // MARK: frames (camera queue)

    private func frame(_ b: CVPixelBuffer) {
        let t = ProcessInfo.processInfo.systemUptime
        var hands = tracker.hands(b, t)
        // The depth of the hands turns the neck; that is slow, so every third picture is enough when it is not shown.
        looks += 1
        let engine = instrument == .violin ? fiddle.summon : instrument == .keys ? keyboard.summon : self.engine
        let see = in3D || (solid && instrument == .guitar && measurer == nil && engine.phase != .idle && looks % 3 == 0)
        let joints = see ? hands3?.see(b, hands, aspect: tracker.aspect, t) : nil
        if solid, instrument == .guitar, measurer == nil, let joints { for i in hands.indices { hands[i].far = Hands3D.far(joints[i]) } }
        let deep = in3D ? joints?.compactMap { $0 } : nil
        let t1 = ProcessInfo.processInfo.systemUptime
        let motion = tracker.motion(b, near: engine.searchCenter)
        let t2 = ProcessInfo.processInfo.systemUptime
        let face = tracker.face(b, t)
        var events: [GuitarEvent] = [], struck: [KeyEvent] = []
        switch instrument {
        case .guitar: events = engine.process(hands, motion: motion, face: face, t)
        case .violin: events = fiddle.process(hands, motion: motion, face: face, t)
        case .keys:
            keyboard.aspect = tracker.aspect
            struck = keyboard.process(hands, motion: motion, face: face, t)
            events = struck.compactMap { $0 == .spark ? .spark : $0 == .appear ? .appear : $0 == .vanish ? .vanish : nil }
        }
        if let m = measurer {
            let was = m.done
            m.add(b, hands, events, engine, player.synth, aspect: tracker.aspect, steady: camera.steady || bench != nil, t)
            if m.done, !was { log.notice("measured: \(m.cue.note, privacy: .public)") }
        } else {
            switch instrument {
            case .guitar: player.handle(events, engine)
            case .violin: player.handle(events, fiddle)
            case .keys:
                player.handle(struck)
                for e in struck { if case .down(let m, let v) = e { midi?.send(.down(m, velocity: v)) } else if case .up(let m) = e { midi?.send(.up(m)) } }
            }
        }
        let cue = measurer?.cue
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
        var state = instrument == .keys ? keyboard.state : instrument == .violin ? fiddle.state : engine.state
        if instrument != .keys { state.note = instrument == .violin ? fiddle.label : player.label(engine) }
        let aspect = tracker.aspect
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
            stage.update(frame: b, pixels: b, hands: hands, engine: state, events: events, now: t)
            stage.show(deep)
            let spent = ProcessInfo.processInfo.systemUptime - m
            if bench != nil { camera.queue.async { self.parts[3] += spent } }
            if let cue { stage.show(cue); return }
            if events.contains(.appear) { stage.setHint("") }
            if events.contains(.vanish) { stage.setHint(Self.welcome) }
        }
    }
}
