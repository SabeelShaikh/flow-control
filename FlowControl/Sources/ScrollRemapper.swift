import AppKit
import ApplicationServices

/// Turns the thumb wheel (sideways scroll) into up/down scrolling where sideways scrolling isn't useful.
///
/// It watches scroll events at the HID level, before other apps (e.g. Mac Mouse Fix) see them, and only
/// touches discrete, sideways-only events: what a mouse's horizontal wheel sends. Trackpad and Magic Mouse
/// gestures are continuous and pass through untouched.
///
/// Modes: "sideways" (leave it), "vertical" (always up/down), "auto" (up/down unless the app is in the
/// sideways list, or the view under the pointer has a horizontal scroll bar).
/// Also applies App features: per-app thumb wheel, main wheel speed/direction and side-button shortcuts.
/// Needs Accessibility permission (to change events and to look at the view under the pointer).
final class ScrollRemapper {
    struct Config: Equatable {
        var mode: String
        var invert: Bool
        var sidewaysApps: Set<String>
        /// Per-app overrides (App features screen), keyed by bundle id.
        var perApp: [String: AppFeatures] = [:]

        /// Buttons set to a Flow Control action (they send SoftAction.reservedKey).
        var softButtons: Set<Int> = []

        /// Premium: pass Figma's keys and clicks to the tool tracker (only while Figma is in front).
        var observeFigma = false

        /// True when the tap has something to do.
        var needed: Bool { mode != "sideways" || perApp.values.contains { !$0.isDefault } || !softButtons.isEmpty || observeFigma }
        var needsButtons: Bool { perApp.values.contains { $0.hasButtons } }
        var needsDrag: Bool { perApp.values.contains { $0.hasPan } }
        var needsKeys: Bool { !softButtons.isEmpty || observeFigma }

        var mask: CGEventMask {
            var m = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
            if needsKeys { m |= CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue) }
            if needsButtons { m |= CGEventMask(1 << CGEventType.otherMouseDown.rawValue) | CGEventMask(1 << CGEventType.otherMouseUp.rawValue) }
            if needsDrag { m |= CGEventMask(1 << CGEventType.otherMouseDragged.rawValue) }
            if observeFigma { m |= CGEventMask(1 << CGEventType.leftMouseUp.rawValue) }
            return m
        }
    }

    /// Called on the main thread with Figma's key presses and clicks, while Figma is in front.
    var onFigmaInput: ((FigmaToolTracker.Input) -> Void)?

    /// Called (on the main thread) when a button with a Flow Control action is pressed.
    var onSoftAction: ((Int) -> Void)?

    var config = Config(mode: "auto", invert: false, sidewaysApps: []) {
        didSet {
            if isRunning, config.mask != oldValue.mask { stop(); start() }
        }
    }
    var onLog: ((String) -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    // "auto" decides once per burst of thumb-wheel scrolling, not on every tick.
    private var burstEnd = Date.distantPast
    private var burstVertical = true

    /// Browsers and Electron apps switch on a heavy accessibility mode when inspected, so they're never
    /// inspected: they scroll up/down unless listed as sideways apps.
    private static let noInspect: Set<String> = [
        "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "com.microsoft.edgemac",
        "com.brave.Browser", "org.mozilla.firefox", "com.operasoftware.Opera", "com.figma.Desktop",
        "com.tinyspeck.slackmacgap", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.anthropic.claudefordesktop",
    ]

    static var hasAccessibility: Bool { AXIsProcessTrusted() }
    static func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil else { return }
        guard Self.hasAccessibility else { onLog?("thumb-wheel scrolling needs Accessibility permission"); return }
        let mask = config.mask
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        guard let t = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: { _, type, event, ctx in
            guard let ctx else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<ScrollRemapper>.fromOpaque(ctx).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(event)
            }
            if type == .keyDown || type == .keyUp {
                if me.handleKey(event, down: type == .keyDown) { return nil }
                me.observeFigma(event, type: type)
                return Unmanaged.passUnretained(event)
            }
            if type == .leftMouseUp {
                me.observeFigma(event, type: type)
                return Unmanaged.passUnretained(event)
            }
            if type == .otherMouseDragged {
                me.pan(event)
                return Unmanaged.passUnretained(event)
            }
            if type == .otherMouseDown || type == .otherMouseUp {
                return me.handleButton(event, down: type == .otherMouseDown) ? nil : Unmanaged.passUnretained(event)
            }
            me.handle(event)
            return Unmanaged.passUnretained(event)
        }, userInfo: ctx) else {
            onLog?("couldn't start thumb-wheel scrolling (allow Accessibility for Flow Control)")
            return
        }
        tap = t
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
        onLog?("wheel & button remapping on (thumb wheel: \(config.mode), \(config.perApp.count) app overrides)")
    }

    func stop() {
        if let t = tap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        tap = nil; source = nil
    }

    private func handle(_ e: CGEvent) {
        // Only a mouse wheel's discrete ticks; trackpad / Magic Mouse scrolling is continuous.
        guard e.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return }
        let dy = e.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let dx = e.getIntegerValueField(.scrollWheelEventDeltaAxis2)
        let fx = e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        let px = e.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
        if dy == 0, dx != 0 || fx != 0 || px != 0 {
            thumbWheel(e, dx: dx, fx: fx, px: px)
        } else if dx == 0, dy != 0 || e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) != 0 {
            mainWheel(e)
        }
    }

    /// Thumb wheel: sideways → up/down, per the app's override or the Scrolling screen.
    private func thumbWheel(_ e: CGEvent, dx: Int64, fx: Double, px: Int64) {
        let app = appForBurst(at: e.location)
        let o = app.flatMap { config.perApp[$0] }
        let mode = o?.thumbWheel ?? config.mode
        guard mode != "sideways" else { return }
        guard mode == "vertical" || mode == "zoom" || shouldGoVertical(at: e.location, app: app) else { return }

        let invert = o?.thumbWheel != nil ? o!.thumbInvert : config.invert
        let sign: Int64 = invert ? -1 : 1
        // Zoom: up/down with ⌘ held, which design apps (Figma, Sketch…) read as zoom.
        if mode == "zoom" { e.flags.insert(.maskCommand) }
        e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: dx * sign)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: fx * Double(sign))
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: px * sign)
        e.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: 0)
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: 0)
    }

    /// Main wheel: per-app speed and direction.
    private var lineRemainder = 0.0
    private var pointRemainder = 0.0
    private func mainWheel(_ e: CGEvent) {
        guard let app = appForBurst(at: e.location), let o = config.perApp[app], o.changesWheel else { return }
        let k = min(max(o.wheelSpeed, 0.25), 6) * (o.wheelReverse ? -1 : 1)
        let lines = Double(e.getIntegerValueField(.scrollWheelEventDeltaAxis1)) * k + lineRemainder
        let points = Double(e.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) * k + pointRemainder
        // Slower than 1× rounds down to whole lines, so keep the remainder for the next tick.
        lineRemainder = lines - lines.rounded(.towardZero)
        pointRemainder = points - points.rounded(.towardZero)
        e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Int64(lines.rounded(.towardZero)))
        e.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: e.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) * k)
        e.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(points.rounded(.towardZero)))
    }

    // MARK: Flow Control actions

    /// Swallows a button's reserved key and runs its action (once per press, not on auto-repeat).
    private func handleKey(_ e: CGEvent, down: Bool) -> Bool {
        guard !config.softButtons.isEmpty,
              let i = SoftAction.button(forMacKey: e.getIntegerValueField(.keyboardEventKeycode), flags: e.flags),
              config.softButtons.contains(i) else { return false }
        if down, e.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onSoftAction?(i) }
        return true
    }

    // MARK: Side buttons

    /// Buttons whose press was replaced, so their release is swallowed too.
    private var replaced: Set<Int64> = []

    /// Returns true if the event was handled (and should not reach the app).
    private func handleButton(_ e: CGEvent, down: Bool) -> Bool {
        let n = e.getIntegerValueField(.mouseEventButtonNumber)
        if !down {
            if panButton == n { panButton = nil }
            return replaced.remove(n) != nil
        }
        // Shortcuts go to the app in front, so that's the app whose override counts.
        guard let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              let o = config.perApp[app]?.button(Int(n)), o.isActive else { return false }
        replaced.insert(n)
        if o.isPan { panButton = n; return true }
        if !o.disabled { KeyNames.post(mods: o.mods, usage: o.usage) }
        return true
    }

    // MARK: Hold & move to pan

    private var panButton: Int64?

    /// While a pan button is held, mouse movement becomes smooth scrolling, so the page / canvas
    /// follows the hand (as if dragging it).
    private func pan(_ e: CGEvent) {
        guard let b = panButton, e.getIntegerValueField(.mouseEventButtonNumber) == b else { return }
        let dx = e.getIntegerValueField(.mouseEventDeltaX), dy = e.getIntegerValueField(.mouseEventDeltaY)
        guard dx != 0 || dy != 0, let s = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                                  wheel1: Int32(clamping: dy * 2), wheel2: Int32(clamping: dx * 2), wheel3: 0) else { return }
        s.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        s.location = e.location
        s.post(tap: .cgSessionEventTap)
    }

    // MARK: Figma tool tracking

    private func observeFigma(_ e: CGEvent, type: CGEventType) {
        guard config.observeFigma, let f = onFigmaInput,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == FigmaTool.bundle else { return }
        if type == .leftMouseUp { f(.leftUp); return }
        f(.key(code: e.getIntegerValueField(.keyboardEventKeycode), flags: e.flags, down: type == .keyDown,
               repeating: e.getIntegerValueField(.keyboardEventAutorepeat) != 0))
    }

    /// The app under the pointer, looked up once per burst of scrolling.
    private var appBurstEnd = Date.distantPast
    private var burstApp: String?
    private func appForBurst(at point: CGPoint) -> String? {
        let now = Date()
        defer { appBurstEnd = now.addingTimeInterval(0.35) }
        if now < appBurstEnd { return burstApp }
        lineRemainder = 0; pointRemainder = 0
        burstApp = WindowLookup.app(at: point)
        return burstApp
    }

    private func shouldGoVertical(at point: CGPoint, app: String?) -> Bool {
        let now = Date()
        defer { burstEnd = now.addingTimeInterval(0.35) }
        if now < burstEnd { return burstVertical }          // same burst: keep the decision
        burstVertical = decide(at: point, app: app)
        return burstVertical
    }

    /// Up/down unless the app is a sideways app or the view under the pointer can scroll sideways.
    private func decide(at point: CGPoint, app: String?) -> Bool {
        if let app, config.perApp[app]?.thumbWheel == "auto" { return !hasHorizontalScrollBar(at: point) }
        if let app, config.sidewaysApps.contains(app) { return false }
        if let app, Self.noInspect.contains(app) { return true }
        return !hasHorizontalScrollBar(at: point)
    }

    private func hasHorizontalScrollBar(at point: CGPoint) -> Bool {
        let sys = AXUIElementCreateSystemWide()
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(point.x), Float(point.y), &hit) == .success, var el = hit else { return false }
        for _ in 0..<30 {
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
            if (role as? String) == (kAXScrollAreaRole as String) {
                var bar: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXHorizontalScrollBarAttribute as CFString, &bar) == .success, bar != nil {
                    return true
                }
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parent) == .success,
                  let p = parent, CFGetTypeID(p) == AXUIElementGetTypeID() else { break }
            el = p as! AXUIElement
        }
        return false
    }
}
