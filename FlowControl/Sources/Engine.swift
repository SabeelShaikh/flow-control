import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

/// Coordinates the app: resolves which lighting layer wins, follows the frontmost app, reads mouse status and runs write jobs. All HID work happens on `hid` (a serial queue).
/// The lighting model itself is described in Lighting.swift.
@MainActor
final class Engine: ObservableObject {
    static let shared = Engine()

    @Published var settings = AppSettings.load() {
        didSet {
            guard settings != oldValue else { return }
            // The most recent choice wins: picking an animation pauses app colours;
            // turning on or editing app colours brings them back over the animation.
            if settings.effect != oldValue.effect {
                settings.pausedForAnimation = settings.effect != .steady && settings.effect != .off
            } else if (settings.appColoursEnabled && !oldValue.appColoursEnabled) || settings.apps != oldValue.apps {
                settings.pausedForAnimation = false
            }
            scheduleSave()
            if started, settings.thumbWheelMode != oldValue.thumbWheelMode || settings.thumbWheelInvert != oldValue.thumbWheelInvert
                || settings.sidewaysApps != oldValue.sidewaysApps || settings.appFeatures != oldValue.appFeatures
                || settings.softActions != oldValue.softActions || settings.buttons != oldValue.buttons {
                applyScrollSettings()
            }
            if started, settings.smartApps != oldValue.smartApps || settings.smartLightingEnabled != oldValue.smartLightingEnabled {
                DispatchQueue.main.async { [weak self] in self?.syncAnimation(); self?.syncClaudeHooks() }
            }
            if started, settings.premium != oldValue.premium {
                let a = settings.premium, b = oldValue.premium
                if a.enabled != b.enabled || a.figma.toolLight != b.figma.toolLight { applyScrollSettings() }
                if a.enabled != b.enabled || a.claude.workingLight != b.claude.workingLight {
                    if !a.enabled || !a.claude.workingLight { claudeWorking = [:] }
                    syncClaudeHooks()
                }
                if !a.enabled { stopFocus(); pickedColour = nil; liveColour = nil }
                syncLiveColour()
            }
            // A colour being edited shows on the mouse straight away, whichever layer it belongs to.
            if started, let hex = Self.editedColour(oldValue, settings) { preview(hex) }
            // Anything that affects the light applies as soon as it changes, from any screen.
            else if started, settings.lightingKey != oldValue.lightingKey || settings.premium != oldValue.premium {
                DispatchQueue.main.async { [weak self] in self?.updateLight() }
            }
        }
    }
    @Published private(set) var link: Link?
    @Published private(set) var hasPermission = MouseDevice.hasPermission
    @Published private(set) var frontApp: String?
    /// What the light is showing now, and which layer decided it.
    @Published private(set) var showing: LightTarget?
    @Published private(set) var log: [String] = []
    @Published private(set) var status: DeviceStatus?
    /// True while a password field is focused somewhere: macOS then blocks apps from the mouse's settings interface.
    @Published private(set) var secureInput = false
    @Published var busy: String?          // e.g. "Writing buttons…"
    @Published var lastResult: (ok: Bool, message: String)?

    let mouse = MouseDevice()
    let hid = DispatchQueue(label: "flowcontrol.hid")

    // Premium state (see PremiumEngine.swift).
    /// Claude Code sessions working on an answer, and when each started.
    @Published var claudeWorking: [String: Date] = [:]
    @Published var figmaTool: FigmaTool = .move
    @Published var focusRun: FocusRun?
    /// A colour just copied with "Copy colour under pointer", shown for a moment.
    @Published var pickedColour: String?
    /// The last colour copied (a new value each time, even for the same colour).
    @Published var lastCopied: CopiedColour?
    /// The colour under the pointer while Figma's colour picker is active.
    @Published var liveColour: String?
    /// A look being previewed from the editor.
    @Published var lookPreview: LightTarget?
    var lookPreviewEnd: DispatchWorkItem?
    var pickedEnd: DispatchWorkItem?
    var liveTimer: Timer?
    var liveLast: (point: CGPoint, since: Date)?
    var liveBusy = false
    let figmaTracker = FigmaToolTracker()
    private lazy var driver = LightDriver(mouse: mouse, queue: hid)

    private var requested: LightTarget?      // last target the mouse confirmed
    private var inFlight = false             // an apply is on the HID queue
    private var dirty = false                // the target changed while one was in flight
    private var retries = 0
    private var pendingSwitch: DispatchWorkItem?
    private var saveWork: DispatchWorkItem?
    private var timers: [Timer] = []
    private var started = false
    private var ticks = 0

    private let logURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/mouse-rgb.log")

    /// The single colour on the light right now, when there is one (Steady only).
    var shownColour: String? {
        guard let t = showing, link != nil, t.effect == .steady else { return nil }
        return t.slots[min(max(status?.dpiLevel ?? 0, 0), 7)]
    }
    var shownReason: String {
        if secureInput { return "Paused: password field active" }
        return showing?.label ?? ""
    }

    func start() {
        guard !started else { return }
        started = true
        mouse.onLog = { [weak self] msg in Task { @MainActor in self?.note(msg) } }
        if !MouseDevice.hasPermission { MouseDevice.requestPermission() }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in self?.appChanged(app?.bundleIdentifier) }
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.updateLight(force: true) }
        }
        timers.append(Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        })
        frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        syncAnimation()
        listenForClaude()
        listenForCommands()
        syncClaudeHooks()
        scroller.onLog = { [weak self] msg in Task { @MainActor in self?.note(msg) } }
        scroller.onFigmaInput = { [weak self] input in MainActor.assumeIsolated { self?.figmaTracker.handle(input) } }
        figmaTracker.onChange = { [weak self] t in self?.figmaToolChanged(t) }
        applyScrollSettings()
        note("started")   // the first tick sees the mouse connect and applies the light once
    }

    // MARK: Tick: connection, secure input, mouse status

    private func tick() {
        let hp = MouseDevice.hasPermission
        if hp != hasPermission { hasPermission = hp }      // only publish real changes
        let ax = ScrollRemapper.hasAccessibility
        if ax != hasAccessibility { hasAccessibility = ax; applyScrollSettings() }
        let si = IsSecureEventInputEnabled()
        if si != secureInput {
            secureInput = si
            note(si ? "paused: a password field is active (macOS secure input)" : "resumed")
            if !si { updateLight(force: true); readStatus() }
        }
        premiumTick()
        if si { return }
        let l = mouse.link
        if l != link {
            link = l
            if l != nil {
                // Read the DPI level first, so the first write already has colours in the right slots.
                driver.invalidate(); requested = nil; retries = 0; composedLevel = nil
                readStatus()
                schedulePowerWrite()     // the sleep timer, in case a reconnect or mode switch reset it
            } else { status = nil; showing = nil; requested = nil; composedLevel = nil }
        }
        ticks += 1
        readStatus()      // keeps the active DPI level and battery current
    }

    func note(_ s: String) {
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(s)"
        log.append(line)
        if log.count > 200 { log.removeFirst(log.count - 200) }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); try? h.close()
        } else {
            try? (line + "\n").write(to: logURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Lighting layers

    /// Canvas mode: while Flow Control is in front, what you edit or play previews on the mouse.
    /// The moment you switch away, previews stop and the light goes back to normal.
    var canvasMode: Bool { frontApp == Bundle.main.bundleIdentifier }

    private func leaveCanvas() {
        previewEnd?.cancel(); previewThrottle?.cancel(); previewThrottle = nil
        previewColour = nil
        if lookPreview != nil { lookPreview = nil; lookPreviewEnd?.cancel(); reassertLater() }
        if let p = playback, p.app == nil, !p.alert {
            stepWork?.cancel(); stepWork = nil; playback = nil
            if p.animation.steps.contains(where: { $0.kind == .effect }) { reassertSoon() }
        }
        updateLight()
    }

    private func appChanged(_ bundle: String?) {
        let wasCanvas = canvasMode
        frontApp = bundle
        if wasCanvas && !canvasMode { leaveCanvas() }
        syncLiveColour()
        pendingSwitch?.cancel()
        if settings.debounceSeconds <= 0 { syncAnimation(); return }   // instant
        // Optional wait so quick ⌘Tab hops don't each write to the mouse.
        let work = DispatchWorkItem { [weak self] in Task { @MainActor in self?.syncAnimation() } }
        pendingSwitch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.debounceSeconds, execute: work)
    }

    /// Layer 1: Amkette's own lighting, as stored on the mouse.
    var mouseLayer: LightTarget {
        let s = settings
        return LightTarget(effect: s.effect, brightness: s.brightness, speed: s.speed, reverse: s.reverse, slots: s.dpiColours,
                           layer: .mouse, label: s.effect == .steady ? "DPI level colour" : s.effect.name)
    }

    /// The DPI level the solid colours were last composed for (see `solid`).
    private var composedLevel: Int?
    private var levelTimer: DispatchWorkItem?
    private var statusInFlight = false

    /// A solid colour for a layer. With the DPI indicator on it sits in the active level's slot only,
    /// so pressing the DPI button makes the mouse itself show the new level's colour straight away.
    func solid(_ hex: String, brightness: Int, layer: LightLayer, label: String) -> LightTarget {
        guard settings.dpiIndicator, let level = composedLevel else {
            return .solid(hex, brightness: brightness, layer: layer, label: label)
        }
        return .solid(hex, activeLevel: level, levelColours: settings.dpiColours, brightness: brightness, layer: layer, label: label)
    }

    /// Layer 2: a solid colour for the app in front, if it has one.
    /// App colours step aside while the mouse lighting is one of the built-in animations, so it keeps running.
    var appColoursPaused: Bool { settings.pausedForAnimation && settings.effect != .steady && settings.effect != .off }

    var appLayer: LightTarget? {
        guard settings.appColoursEnabled, !appColoursPaused, let b = frontApp else { return nil }
        if let c = settings.apps[b] {
            return solid(c, brightness: settings.brightness, layer: .app, label: AppInfo.name(for: b))
        }
        // Other apps: their icon's colour. Flow Control itself keeps showing the mouse lighting (canvas).
        guard settings.iconColours, b != Bundle.main.bundleIdentifier else { return nil }
        return solid(IconColour.colour(for: b), brightness: settings.brightness, layer: .app, label: "\(AppInfo.name(for: b)) (icon colour)")
    }

    // MARK: Thumb-wheel scrolling

    let scroller = ScrollRemapper()
    @Published private(set) var hasAccessibility = ScrollRemapper.hasAccessibility

    func applyScrollSettings() {
        let s = settings
        scroller.config = .init(mode: s.thumbWheelMode, invert: s.thumbWheelInvert, sidewaysApps: Set(s.sidewaysApps),
                                perApp: s.appFeatures.filter { !$0.value.isDefault },
                                softButtons: Set((0..<10).filter { s.softAction($0) != nil }),
                                observeFigma: s.premium.enabled && s.premium.figma.toolLight)
        scroller.onSoftAction = { [weak self] i in
            Task { @MainActor in
                guard let self, let a = self.settings.softAction(i) else { return }
                self.note("\(ButtonAction.buttonNames[i]): \(a.title)")
                a.run()
            }
        }
        hasAccessibility = ScrollRemapper.hasAccessibility
        if scroller.config.needed { scroller.start() } else { scroller.stop() }
    }

    // MARK: Quitting

    /// Called when Flow Control quits: saves settings now (not after the usual short delay) and puts
    /// your own mouse lighting back on the mouse, so it stays as you set it while the app is closed
    /// instead of keeping whatever app colour was showing.
    func shutdown() {
        saveWork?.cancel()
        settings.save()
        guard link != nil, !secureInput else { return }
        let done = DispatchSemaphore(value: 0)
        driver.apply(mouseLayer) { _, _ in done.signal() }
        _ = done.wait(timeout: .now() + 2)
        note("quit: saved settings, mouse lighting restored")
    }

    // MARK: Live button presses (Buttons screen)

    /// Buttons (id − 1) currently held, or pulsing from a recent wheel turn / DPI press.
    @Published private(set) var pressed: Set<Int> = []
    @Published private(set) var lastPressed: Int?
    private let watcher = ButtonWatcher()
    private var watchers = 0
    private var pulseWork: [Int: DispatchWorkItem] = [:]

    /// Start / stop listening (the Buttons screen calls these when it appears / disappears).
    func watchButtons(_ on: Bool) {
        watchers = max(0, watchers + (on ? 1 : -1))
        if watchers > 0 {
            watcher.onEvent = { [weak self] e in Task { @MainActor in self?.buttonEvent(e) } }
            watcher.start()
        } else {
            watcher.stop()
            pressed = []
        }
    }

    private func buttonEvent(_ e: ButtonWatcher.Event) {
        switch e {
        case .button(let i, let down): press(i, down)
        case .wheel(let i): pulse(i)
        case .key(let usage, let down):
            // A remapped button sends its shortcut's main key; find which button that is.
            if let i = settings.buttons.firstIndex(where: { if case .key(_, let u) = $0 { return Int(u) == usage }; return false }) {
                press(i, down)
            }
        case .consumer(let usage, let down):
            if let i = settings.buttons.firstIndex(where: { if case .media(let u) = $0 { return Int(u) == usage }; return false }) {
                press(i, down)
            }
        }
    }

    private func press(_ i: Int, _ down: Bool) {
        if down { pressed.insert(i); lastPressed = i } else { pressed.remove(i) }
    }

    /// Lights a button briefly (wheel ticks and the DPI button have no "release").
    func pulse(_ i: Int) {
        pressed.insert(i); lastPressed = i
        pulseWork[i]?.cancel()
        let w = DispatchWorkItem { [weak self] in Task { @MainActor in self?.pressed.remove(i) } }
        pulseWork[i] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    // MARK: Sleep timer (lights go out when the mouse sleeps)

    private var powerWork: DispatchWorkItem?

    /// Sends the power settings shortly after they stop changing (stepper clicks come in bursts).
    func schedulePowerWrite() {
        powerWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, self.link != nil, !self.secureInput else { return }
                let p = self.settings.performance
                self.hid.async { [weak self] in
                    let ok = self?.mouse.setPower(p) ?? false
                    Task { @MainActor in self?.note("Sleep after \(p.sleepMinutes) min" + (ok ? "" : " FAILED")) }
                }
            }
        }
        powerWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    /// Brings app colours back while an animation is the mouse lighting.
    func resumeLayers() { settings.pausedForAnimation = false }

    // MARK: Live preview while editing colours

    private var previewColour: String?
    private var previewEnd: DispatchWorkItem?
    private var lastPreviewWrite = Date.distantPast
    private var previewThrottle: DispatchWorkItem?

    /// Layer 4: the colour being edited, shown for 2 s after the last change.
    var previewLayer: LightTarget? {
        guard canvasMode else { return nil }
        return previewColour.map { solid($0, brightness: settings.brightness, layer: .preview, label: "Editing \($0)") }
    }

    /// Shows `hex` on the mouse while it's being edited. Dragging a colour picker sends many changes, so
    /// writes are limited to about 8 a second; the last colour always gets through.
    func preview(_ hex: String) {
        previewColour = hex.lowercased()
        previewEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.previewColour = nil; self?.updateLight() }
        }
        previewEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: end)

        let wait = 0.12 - Date().timeIntervalSince(lastPreviewWrite)
        if wait <= 0 {
            lastPreviewWrite = Date()
            updateLight()
        } else if previewThrottle == nil {
            let w = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.previewThrottle = nil
                    self.lastPreviewWrite = Date()
                    self.updateLight()
                }
            }
            previewThrottle = w
            DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: w)
        }
    }

    /// The colour that changed between two settings, if one did.
    static func editedColour(_ a: AppSettings, _ b: AppSettings) -> String? {
        for (k, v) in b.apps where a.apps[k] != v && a.apps[k] != nil { return v }
        for i in b.dpiColours.indices where i < a.dpiColours.count && a.dpiColours[i] != b.dpiColours[i] { return b.dpiColours[i] }
        // A blink alert colour, or a colour step in a Smart app lighting animation.
        if a.smartApps != b.smartApps {
            for (k, sa) in b.smartApps {
                guard let n = sa.alerts, let o = a.smartApps[k]?.alerts else { continue }
                if n.attentionColour != o.attentionColour { return n.attentionColour }
                if n.doneColour != o.doneColour { return n.doneColour }
                if n.secondColour != o.secondColour { return n.secondColour }
                for i in n.palette.indices where i < o.palette.count && n.palette[i] != o.palette[i] { return n.palette[i] }
            }
            var before: [UUID: LightStep] = [:]
            for sa in a.smartApps.values { for an in sa.animations { for st in an.steps { before[st.id] = st } } }
            for sa in b.smartApps.values { for an in sa.animations { for st in an.steps where st.kind == .colour {
                if let old = before[st.id], old.kind == .colour, old.colour != st.colour { return st.colour }
            } } }
        }
        if a.premium != b.premium {
            let o = a.premium.lookColours
            for (k, v) in b.premium.lookColours where o[k] != nil && o[k] != v { return v }
        }
        return nil
    }

    /// True while the Mouse lighting screen is open. With Flow Control in front, the light then shows
    /// the mouse lighting itself, so effect / brightness / speed changes are visible as you make them.
    @Published var editingBase = false { didSet { if editingBase != oldValue { updateLight() } } }

    var editingBaseLayer: LightTarget? {
        guard editingBase, frontApp == Bundle.main.bundleIdentifier else { return nil }
        var t = mouseLayer
        t.layer = .preview
        t.label = "Previewing mouse lighting"
        return t
    }

    /// The highest active layer wins.
    /// Order: what you're editing → the app in front → your mouse lighting.
    func resolveTarget() -> LightTarget {
        previewLayer ?? lookPreview ?? editingBaseLayer ?? animationLayer ?? premiumLayer ?? appLayer ?? mouseLayer
    }

    // MARK: Smart app lighting (custom animations)

    /// What's playing: the animation, which app it's for (nil = a preview from the editor), the step and the pass.
    struct Playback: Equatable {
        var animation: LightAnimation; var app: String?; var step = 0; var pass = 0
        /// A Claude blink alert: plays over everything, ignores app switches, and isn't held to the 1 s minimum.
        var alert = false
        /// Alert only: after the steps, keep showing the last one until this app is in front.
        var holdUntil: String?
        var holding = false
    }
    @Published private(set) var playback: Playback?
    private var stepWork: DispatchWorkItem?

    /// Layer 3: the current step of a playing animation.
    var animationLayer: LightTarget? {
        guard let p = playback, p.step < p.animation.steps.count else { return nil }
        let st = p.animation.steps[p.step]
        let label = "\(p.animation.name) · step \(p.step + 1)"
        switch st.kind {
        case .colour:
            return solid(st.colour, brightness: settings.brightness, layer: .animation, label: label)
        case .effect:
            // Breathing fades in the step's colour; other effects use their own colours.
            let slots = st.effect == .breathing ? Array(repeating: st.colour, count: 8) : settings.dpiColours
            return LightTarget(effect: st.effect, brightness: settings.brightness, speed: st.speed, reverse: st.reverse ?? false,
                               slots: slots, layer: .animation, label: label)
        }
    }

    /// The animation set to play when `bundle` comes to the front.
    func frontAnimation(for bundle: String?) -> LightAnimation? {
        guard settings.smartLightingEnabled, let b = bundle, let sa = settings.smartApps[b], let id = sa.playOnFront,
              let a = sa.animations.first(where: { $0.id == id }), !a.steps.isEmpty else { return nil }
        return a
    }

    // MARK: Claude blink alerts

    var claudeAlerts: BlinkAlerts? {
        guard settings.smartLightingEnabled, let a = settings.smartApps[SmartApp.claudeBundle]?.alerts, a.anyOn else { return nil }
        return a
    }

    private func listenForClaude() {
        DistributedNotificationCenter.default().addObserver(forName: ClaudeSignal.name, object: nil, queue: .main) { [weak self] n in
            let kind = (n.object as? String).flatMap(ClaudeEvent.init(rawValue:))
            let session = (n.userInfo?["session"] as? String) ?? "unknown"
            Task { @MainActor in if let kind { self?.claudeEvent(kind, session: session) } }
        }
    }

    func claudeEvent(_ e: ClaudeEvent, session: String) {
        switch e {
        case .working:
            guard claudeWorkingOn else { return }
            if claudeWorking[session] == nil { note("Claude is working · session \(session.prefix(8))") }
            claudeWorking[session] = Date()
            updateLight()
            return
        case .done:
            // An unknown session (older hook) ends them all.
            if session == "unknown" { claudeWorking = [:] } else if claudeWorking.removeValue(forKey: session) != nil {
                note("Claude finished · session \(session.prefix(8))" + (claudeWorking.isEmpty ? "" : ", \(claudeWorking.count) still working"))
            }
            updateLight()
        case .attention:
            break
        }
        guard let a = claudeAlerts else { return }
        guard e == .attention ? a.onAttention : a.onDone else { return }
        if a.onlyWhenAway, frontApp == SmartApp.claudeBundle { return }
        note("Claude \(e == .attention ? "needs you" : "finished an answer")")
        blink(e == .attention ? a.attentionColour : a.doneColour, alerts: a,
              label: e == .attention ? "Claude needs you" : "Claude is done", hold: a.holdUntilSeen)
    }

    /// Plays an alert in `hex` with the alert settings' style. Used by Claude events and the Test buttons.
    func blink(_ hex: String, alerts a: BlinkAlerts, label: String, hold: Bool = false) {
        guard link != nil else { return }
        let steps = a.style.steps(hex, alerts: a)
        startPlayback(Playback(animation: LightAnimation(name: label, steps: steps), app: "alert", alert: true,
                               holdUntil: hold ? SmartApp.claudeBundle : nil))
    }

    /// Keeps Claude Code's hooks in step with the alert switches.
    func syncClaudeHooks() {
        var want: Set<ClaudeEvent> = []
        if let a = claudeAlerts { if a.onAttention { want.insert(.attention) }; if a.onDone { want.insert(.done) } }
        if claudeWorkingOn { want.formUnion([.working, .done]) }
        if let msg = ClaudeHooks.sync(events: want) { note(msg) }
    }

    /// Plays an animation now, from the editor (stops when it ends or you press Stop).
    func previewAnimation(_ a: LightAnimation) {
        guard !a.steps.isEmpty, canvasMode else { return }
        startPlayback(Playback(animation: a, app: nil))
    }

    func stopAnimation() {
        stepWork?.cancel(); stepWork = nil
        guard let p = playback else { return }
        playback = nil
        updateLight()
        if p.animation.steps.contains(where: { $0.kind == .effect }) { reassertSoon() }
    }

    /// After an animated effect, sends the light once more a moment later, in case the mouse missed
    /// the switch back (it then keeps animating while Flow Control thinks it's Steady).
    private func reassertSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.playback == nil else { return }
            self.updateLight(force: true)
        }
    }

    /// Starts, keeps or stops the front app's animation after the app or the settings change.
    private func syncAnimation() {
        if let p = playback, p.alert {
            // A held alert ends when you open the app it's waiting for; a blink finishes first.
            if p.holding, p.holdUntil == frontApp { playback = nil; syncAnimation() } else { updateLight() }
            return
        }
        let want = frontAnimation(for: frontApp)
        if let p = playback {
            if p.app == nil {                                                     // an editor preview keeps playing, with your edits
                if let fresh = settings.smartApps.values.flatMap(\.animations).first(where: { $0.id == p.animation.id }), fresh != p.animation {
                    playback?.animation = fresh
                    if p.step >= fresh.steps.count { playback?.step = 0 }
                    updateLight()
                }
                return
            }
            if let want, p.app == frontApp, p.animation.id == want.id {
                if p.animation != want { playback?.animation = want; if p.step >= want.steps.count { playback?.step = 0 } }
                return
            }
            stepWork?.cancel(); stepWork = nil; playback = nil
        }
        if let want, let b = frontApp {
            note("smart lighting: \(want.name) for \(AppInfo.name(for: b))")
            startPlayback(Playback(animation: want, app: b))
        } else {
            updateLight()
        }
    }

    private func startPlayback(_ p: Playback) {
        stepWork?.cancel()
        playback = p
        updateLight()
        scheduleStep()
    }

    private func scheduleStep() {
        guard let p = playback, p.step < p.animation.steps.count else { return }
        let secs = p.alert ? p.animation.steps[p.step].seconds : max(p.animation.steps[p.step].seconds, LightStep.minSeconds)
        let w = DispatchWorkItem { [weak self] in Task { @MainActor in self?.advanceStep() } }
        stepWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    private func advanceStep() {
        guard var p = playback else { return }
        p.step += 1
        if p.step >= p.animation.steps.count {
            p.step = 0
            p.pass += 1
            if p.alert, let h = p.holdUntil, frontApp != h {
                // Hold the final colour until you open the app.
                p.step = p.animation.steps.count - 1
                p.holding = true
                playback = p
                updateLight()
                return
            }
            if !p.animation.loop && p.pass >= max(p.animation.repeats, 1) {
                // Finished: back to the app colour / mouse lighting underneath.
                playback = nil; stepWork = nil
                if p.alert { syncAnimation(); return }
                updateLight()
                if p.animation.steps.contains(where: { $0.kind == .effect }) { reassertSoon() }
                return
            }
        }
        playback = p
        updateLight()
        scheduleStep()
    }

    /// Works out what the light should show and sends only what changed.
    /// `force` re-sends everything (after wake, reconnect, or a write that may have changed the mouse).
    func updateLight(force: Bool = false) {
        guard started, link != nil, !secureInput else { return }
        if force { driver.invalidate(); requested = nil; retries = 0 }
        let target = resolveTarget()
        if let was = showing, !was.effect.usesPalette, was.effect != .off, target.effect.usesPalette || target.effect == .off,
           playback == nil { reassertLater() }
        showing = target
        guard !inFlight else { dirty = true; return }
        guard target != requested else { return }
        inFlight = true
        driver.apply(target) { [weak self] ok, wrote in
            Task { @MainActor in
                guard let self else { return }
                self.inFlight = false
                if ok {
                    self.requested = target
                    self.retries = 0
                    if !wrote.isEmpty { self.note("\(target.layer.rawValue) · \(target.label): \(wrote.joined(separator: ", "))") }
                } else if self.retries < 20 {
                    // The mouse is probably asleep or busy: try again shortly.
                    self.retries += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.updateLight() }
                } else if self.retries == 20 {
                    self.retries += 1        // logged once; tries again when the mouse reconnects or wakes
                    self.note("\(target.label): gave up after 20 tries")
                }
                if self.dirty { self.dirty = false; self.updateLight() }
            }
        }
    }

    // Older call sites.
    func refresh() { updateLight() }
    func pushLighting() { updateLight(force: true) }

    /// Reads battery, DPI level and so on. Polled every second (reads don't wear the mouse's memory).
    func readStatus() {
        guard busy == nil, !secureInput, !statusInFlight, link != nil else { return }
        statusInFlight = true
        hid.async { [weak self] in
            let st = self?.mouse.readStatus()
            Task { @MainActor in
                guard let self else { return }
                self.statusInFlight = false
                if let st, st != self.status { self.status = st }
                self.levelMayHaveChanged()
                if st != nil, self.requested == nil, !self.inFlight {
                    if self.retries > 20 { self.retries = 0 }   // the mouse answered again: retry
                    self.updateLight()
                }
            }
        }
    }

    /// After a DPI press the mouse shows the new level's colour by itself. Leave that on screen for a
    /// moment, then move the layer's colour into the new level's slot.
    private func levelMayHaveChanged() {
        guard let level = status?.dpiLevel else { return }
        if composedLevel == nil { composedLevel = level; return }
        guard level != composedLevel, levelTimer == nil else { return }
        if watchers > 0 { pulse(6) }      // the DPI button
        note("DPI level \((composedLevel ?? 0) + 1) → \(level + 1)")
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.levelTimer = nil
                self.composedLevel = self.status?.dpiLevel
                self.updateLight()
            }
        }
        levelTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(settings.dpiIndicatorSeconds, 0.2), execute: work)
    }

    /// Runs a write job on the HID queue with a busy indicator and a result message.
    private func run(_ title: String, done: String, _ job: @escaping (MouseDevice) -> Bool) {
        guard busy == nil else { return }
        guard !secureInput else {
            lastResult = (false, "macOS blocks access to the mouse while a password field is active. Click out of it and try again."); return
        }
        busy = title
        lastResult = nil
        hid.async { [weak self] in
            guard let self else { return }
            let ok = job(self.mouse)
            Task { @MainActor in
                self.busy = nil
                self.lastResult = (ok, ok ? done : "\(title.replacingOccurrences(of: "…", with: "")) failed: the mouse didn't confirm. Check the cable and try again.")
                self.note(ok ? done : "\(title) FAILED")
                self.updateLight(force: true)   // a write may have changed what the mouse shows
                self.readStatus()
            }
        }
    }

    /// Validates the button layout and returns the job that writes all 10 buttons plus bound macros.
    private func buttonJob() -> ((MouseDevice) -> Bool)? {
        let s = settings
        guard s.buttons.contains(where: \.isLeftClick) else {
            lastResult = (false, "At least one button must stay Left click."); return nil
        }
        var bound: [(Int, Macro)] = []
        for (i, a) in s.buttons.enumerated() {
            if case .macro(let id, _, _) = a {
                guard let m = (s.macros + Macro.builtIn).first(where: { $0.id == id }), !m.encoded().isEmpty else {
                    lastResult = (false, "\(ButtonAction.buttonNames[i]) uses a macro that is missing or empty."); return nil
                }
                guard m.encoded().count <= 375 else {
                    lastResult = (false, "Macro “\(m.name)” is too long (max 125 steps)."); return nil
                }
                bound.append((i + 1, m))
            }
        }
        return { mouse in
            guard mouse.setButtons(s.buttons) else { return false }
            usleep(150_000)
            return bound.isEmpty ? true : mouse.uploadMacros(bound.map { (buttonID: $0.0, macro: $0.1) })
        }
    }

    private func performanceJob() -> (MouseDevice) -> Bool {
        let p = settings.performance
        let step = status?.dpiStep ?? 100
        let max = status?.maxDPI ?? 6400
        let levels = p.dpiLevels.map { Swift.min(Swift.max($0, step * 2), max) / step * step }
        return { mouse in
            guard mouse.setDPI(levels: levels, current: p.dpiCurrent, step: step) else { return false }
            usleep(150_000)
            return mouse.setPerformance(p)
        }
    }

    /// Writes all 10 buttons, then (if any are bound) re-uploads every bound macro.
    func writeButtons() {
        guard let job = buttonJob() else { return }
        run("Writing buttons…", done: "Buttons saved to the mouse", job)
        settings.buttonsWritten = true
    }

    func writePerformance() {
        run("Writing performance settings…", done: "Performance settings saved to the mouse", performanceJob())
    }

    /// Writes everything a profile holds: buttons, macros, DPI and performance.
    func writeAll() {
        guard let b = buttonJob() else { return }
        let p = performanceJob()
        run("Writing profile…", done: "Profile saved to the mouse") { mouse in
            guard b(mouse) else { return false }
            usleep(150_000)
            return p(mouse)
        }
        settings.buttonsWritten = true
    }

    // MARK: Profiles

    func snapshot(name: String) -> Profile {
        Profile(name: name, buttons: settings.buttons, performance: settings.performance, dpiColours: settings.dpiColours)
    }

    /// Loads a profile into the editor. Nothing is sent until "Write to mouse".
    func load(_ p: Profile) {
        settings.buttons = p.buttons.count == 10 ? p.buttons : ButtonAction.factory
        settings.performance = p.performance
        settings.dpiColours = p.dpiColours.count == 8 ? p.dpiColours : Profile.defaultDPIColours
        lastResult = (true, "Loaded “\(p.name)”. Press Write to mouse to apply it.")
        updateLight()
    }

    func factoryReset() {
        run("Resetting the mouse…", done: "Mouse reset to factory settings") { $0.factoryReset() }
        settings.buttons = ButtonAction.factory
        settings.performance = Performance()
        settings.buttonsWritten = false
    }

    // MARK: Saving

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in Task { @MainActor in self?.settings.save() } }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
}

enum AppInfo {
    static func url(for bundle: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) }
    static func name(for bundle: String) -> String {
        guard let u = url(for: bundle) else { return bundle }
        return FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
    }
    static func icon(for bundle: String) -> NSImage {
        guard let u = url(for: bundle) else { return NSImage(systemSymbolName: "app", accessibilityDescription: nil)! }
        return NSWorkspace.shared.icon(forFile: u.path)
    }
}
