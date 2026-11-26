import AppKit
import Foundation

// Premium: the engine side (light layer, Claude working, Figma tool, colour picker, focus timer).
// The models and the light design notes are in Premium.swift.

/// Commands for the running app from the command line (and so from Shortcuts):
/// `FlowControl focus start|stop|toggle|pause|skip`, `FlowControl copy-colour`, `FlowControl figma-tool pen`.
enum RemoteCommand {
    static let name = Notification.Name("com.local.flowcontrol.command")

    static func send(_ args: [String]) -> Never {
        DistributedNotificationCenter.default().postNotificationName(name, object: args.joined(separator: " "), userInfo: nil, deliverImmediately: true)
        print("ok")
        exit(0)
    }
}

extension Engine {
    func listenForCommands() {
        DistributedNotificationCenter.default().addObserver(forName: RemoteCommand.name, object: nil, queue: .main) { [weak self] n in
            let parts = ((n.object as? String) ?? "").split(separator: " ").map(String.init)
            MainActor.assumeIsolated { self?.command(parts) }
        }
    }

    private func command(_ a: [String]) {
        guard let first = a.first else { return }
        switch (first, a.count > 1 ? a[1] : "") {
        case ("focus", "start"): startFocus()
        case ("focus", "stop"): stopFocus()
        case ("focus", "toggle"): toggleFocus()
        case ("focus", "pause"): pauseFocus()
        case ("focus", "skip"): skipFocusPhase()
        case ("copy-colour", _), ("copy-color", _): copyColourUnderPointer()
        case ("show", _): AppDelegate.shared?.showMainWindow()
        case ("figma-tool", let t): if let tool = FigmaTool(rawValue: t) { figmaToolChanged(tool) }
        default: note("unknown command: \(a.joined(separator: " "))")
        }
    }

    var claudeWorkingOn: Bool { settings.premium.enabled && settings.premium.claude.workingLight }

    /// The light for a look.
    func target(_ look: LightLook, layer: LightLayer = .premium, label: String) -> LightTarget {
        switch look.effect {
        case .steady:
            return solid(look.colour, brightness: settings.brightness, layer: layer, label: label)
        case .breathing:
            // Breathing fades in the colour-table colour, so the look's colour fills every slot.
            return LightTarget(effect: .breathing, brightness: settings.brightness, speed: look.speed, reverse: false,
                               slots: Array(repeating: look.colour, count: 8), layer: layer, label: label)
        default:
            return LightTarget(effect: look.effect, brightness: settings.brightness, speed: look.speed, reverse: look.reverse,
                               slots: settings.dpiColours, layer: layer, label: label)
        }
    }

    /// The Premium layer: a just-copied colour, then the first active light in your order.
    var premiumLayer: LightTarget? {
        guard settings.premium.enabled else { return nil }
        if let c = pickedColour { return solid(c, brightness: settings.brightness, layer: .premium, label: "Copied \(c.uppercased())") }
        for l in settings.premium.order { if let t = premiumTarget(l) { return t } }
        return nil
    }

    func premiumTarget(_ l: PremiumLayer) -> LightTarget? {
        let p = settings.premium
        switch l {
        case .claudeWorking:
            guard p.claude.workingLight, !claudeWorking.isEmpty else { return nil }
            if p.claude.onlyWhenAway, frontApp == SmartApp.claudeBundle { return nil }
            return target(p.claude.working, label: claudeWorking.count > 1 ? "Claude working (\(claudeWorking.count) sessions)" : "Claude working")
        case .focus:
            guard let r = focusRun, r.pausedLeft == nil else { return nil }
            let f = p.focus
            switch r.phase {
            case .focus:
                if f.warnMinutes > 0, r.left() <= Double(f.warnMinutes * 60) { return target(f.warn, label: "Focus · last \(f.warnMinutes) min") }
                return target(f.focus, label: "Focus · round \(r.round)")
            case .breakTime, .longBreak: return target(f.breakLook, label: r.phase.rawValue)
            case .done: return target(f.done, label: "Focus timer: time's up")
            }
        case .figmaTools:
            guard p.figma.toolLight, frontApp == FigmaTool.bundle else { return nil }
            if figmaTool == .eyedropper, p.figma.liveColour, let c = liveColour {
                return solid(c, brightness: settings.brightness, layer: .premium, label: "Figma colour picker · \(c.uppercased())")
            }
            return target(p.figma.look(figmaTool), label: "Figma · \(figmaTool.name)")
        }
    }

    // MARK: Previews and re-asserting

    /// Shows a look on the mouse for a few seconds (canvas mode only).
    func previewLook(_ look: LightLook, label: String) {
        guard canvasMode, link != nil else { return }
        lookPreview = target(look, layer: .preview, label: "Preview · \(label)")
        lookPreviewEnd?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.lookPreview = nil; self?.updateLight() }
        }
        lookPreviewEnd = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (look.effect.usesPalette ? 3 : 5), execute: w)
        updateLight()
    }

    /// After a multicolour effect, sends the light once more a moment later, in case the mouse
    /// missed the switch back (it then keeps animating).
    func reassertLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.playback == nil, self.showing.map({ $0.effect.usesPalette || $0.effect == .off }) ?? false else { return }
                self.updateLight(force: true)
            }
        }
    }

    // MARK: Every second

    func premiumTick() {
        let limit = TimeInterval(max(settings.premium.claude.timeoutMinutes, 1) * 60)
        let now = Date()
        if claudeWorking.contains(where: { now.timeIntervalSince($0.value) >= limit }) {
            claudeWorking = claudeWorking.filter { now.timeIntervalSince($0.value) < limit }
            note("Claude working light: timed out")
            updateLight()
        }
        guard let r = focusRun, r.pausedLeft == nil else { return }
        if now >= r.endsAt { advanceFocus(flash: true) } else { updateLight() }   // updateLight only writes on a change
    }

    // MARK: Claude

    /// Plays the working light for a few seconds, then finishes like a real answer.
    func testClaudeWorking() {
        claudeEvent(.working, session: "test")
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            MainActor.assumeIsolated { self?.claudeEvent(.done, session: "test") }
        }
    }

    // MARK: Figma

    func figmaToolChanged(_ t: FigmaTool) {
        figmaTool = t
        if settings.premium.enabled, settings.premium.figma.toolLight { note("Figma tool: \(t.name)") }
        syncLiveColour()
        updateLight()
    }

    /// Samples the colour under the pointer while Figma's colour picker is active.
    func syncLiveColour() {
        let p = settings.premium
        let want = p.enabled && p.figma.toolLight && p.figma.liveColour && figmaTool == .eyedropper
            && frontApp == FigmaTool.bundle && ColourSampler.hasPermission
        if want {
            guard liveTimer == nil else { return }
            liveTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sampleLive() }
            }
        } else {
            liveTimer?.invalidate(); liveTimer = nil; liveLast = nil
            if liveColour != nil { liveColour = nil; updateLight() }
        }
    }

    /// One sample each time the pointer comes to rest (each colour change is a write, and a blink).
    private func sampleLive() {
        guard !liveBusy else { return }
        let pt = ColourSampler.pointer
        guard let last = liveLast, hypot(last.point.x - pt.x, last.point.y - pt.y) < 2 else {
            liveLast = (pt, Date()); return
        }
        guard Date().timeIntervalSince(last.since) >= 0.2 else { return }
        liveLast = (pt, .distantFuture)          // sampled: wait for the next move
        liveBusy = true
        Task { @MainActor in
            let hex = await ColourSampler.colour(at: pt)
            self.liveBusy = false
            guard let hex, self.liveTimer != nil else { return }
            if self.liveColour.map({ ColourSampler.distance($0, hex) > 12 }) ?? true {
                self.liveColour = hex
                self.updateLight()
            }
        }
    }

    /// Copies the colour under the pointer (as #RRGGBB) and shows it on the mouse for a moment.
    func copyColourUnderPointer() {
        guard ColourSampler.hasPermission else {
            ColourSampler.requestPermission()
            note("Copy colour: allow Screen Recording for Flow Control (System Settings → Privacy & Security)")
            return
        }
        let pt = ColourSampler.pointer
        Task { @MainActor in
            guard let hex = await ColourSampler.colour(at: pt) else { self.note("Copy colour: couldn't read the screen"); return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hex.uppercased(), forType: .string)
            self.note("Copied \(hex.uppercased())")
            self.lastCopied = CopiedColour(hex: hex)
            guard self.settings.premium.enabled else { return }
            self.pickedColour = hex
            self.updateLight()
            self.pickedEnd?.cancel()
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.pickedColour = nil; self?.updateLight() } }
            self.pickedEnd = w
            DispatchQueue.main.asyncAfter(deadline: .now() + max(self.settings.premium.figma.copyFlashSeconds, 1), execute: w)
        }
    }

    // MARK: Focus timer

    func toggleFocus() { focusRun == nil ? startFocus() : stopFocus() }

    func startFocus() {
        begin(.focus, round: 1)
    }

    func stopFocus() {
        guard focusRun != nil else { return }
        focusRun = nil
        note("Focus timer stopped")
        updateLight()
    }

    func pauseFocus() {
        guard var r = focusRun else { return }
        if let left = r.pausedLeft {
            r.endsAt = Date().addingTimeInterval(left); r.pausedLeft = nil
        } else {
            r.pausedLeft = r.left()
        }
        focusRun = r
        updateLight()
    }

    /// Ends the current phase now and moves on (no "time's up" flash).
    func skipFocusPhase() { advanceFocus(flash: false) }

    private func minutes(_ phase: FocusRun.Phase) -> Int {
        let f = settings.premium.focus
        switch phase {
        case .focus: return f.focusMinutes
        case .breakTime: return f.breakMinutes
        case .longBreak: return f.longBreakMinutes
        case .done: return 0
        }
    }

    private func begin(_ phase: FocusRun.Phase, round: Int, paused: Bool = false) {
        let secs = TimeInterval(max(minutes(phase), 1) * 60)
        focusRun = FocusRun(phase: phase, endsAt: Date().addingTimeInterval(secs), round: round, pausedLeft: paused ? secs : nil)
        note("Focus timer: \(phase.rawValue)\(phase == .focus ? " (round \(round))" : "")\(paused ? ", press Resume to start" : "")")
        updateLight()
    }

    private func advanceFocus(flash: Bool) {
        guard let r = focusRun else { return }
        let f = settings.premium.focus
        if r.phase == .done {
            let next = r.next ?? .focus
            begin(next, round: next == .focus ? r.round + 1 : r.round, paused: !f.autoContinue)
            return
        }
        let next: FocusRun.Phase = r.phase == .focus ? (r.round % max(f.rounds, 1) == 0 ? .longBreak : .breakTime) : .focus
        if flash {
            if f.sound { NSSound(named: r.phase == .focus ? "Glass" : "Hero")?.play() }
            focusRun = FocusRun(phase: .done, endsAt: Date().addingTimeInterval(max(f.doneSeconds, 2)), round: r.round, next: next)
            note("Focus timer: \(r.phase.rawValue) finished")
            updateLight()
        } else {
            begin(next, round: next == .focus ? r.round + 1 : r.round)
        }
    }
}
