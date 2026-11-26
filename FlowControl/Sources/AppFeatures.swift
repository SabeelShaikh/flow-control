import AppKit
import Foundation

// Per-app features
// ----------------
// App features: how the wheels and the side buttons behave while an app is in use. Done entirely in
//   software (ScrollRemapper's event tap), so nothing is written to the mouse.
// Smart app lighting: per-app lighting extras, e.g. custom animations that play while an app is in
//   front. Each animation step is one write to the mouse (the mouse blinks on every colour change and
//   keeps each write in its memory), so steps last at least a second and loops are opt-in.

/// What a side button does in one app (only buttons that send a mouse click: middle, back, forward).
struct ButtonOverride: Codable, Equatable {
    var disabled = false
    var mods: UInt8 = 0       // 1 ⌃, 2 ⇧, 4 ⌥, 8 ⌘ (as in ButtonAction.key)
    var usage: UInt8 = 0      // HID keyboard usage; 0 = no shortcut yet
    /// Hold the button and move the mouse to scroll / pan (like dragging the page). Optional so older settings load.
    var drag: Bool?

    var isPan: Bool { drag == true && !disabled }
    var isActive: Bool { disabled || usage != 0 || isPan }
    var title: String {
        if disabled { return "Does nothing" }
        if isPan { return "Hold & move to pan" }
        return usage == 0 ? "Not set" : KeyNames.combo(mods: mods, usage: usage)
    }
}

struct AppFeatures: Codable, Equatable {
    /// nil = as on the Scrolling screen; otherwise "auto", "vertical" or "sideways".
    var thumbWheel: String?
    var thumbInvert = false
    /// Main wheel speed multiplier (1 = unchanged).
    var wheelSpeed: Double = 1
    var wheelReverse = false
    var middle: ButtonOverride?
    var back: ButtonOverride?
    var forward: ButtonOverride?

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        thumbWheel = try? c.decodeIfPresent(String.self, forKey: .thumbWheel)
        thumbInvert = (try? c.decodeIfPresent(Bool.self, forKey: .thumbInvert)) ?? false
        wheelSpeed = (try? c.decodeIfPresent(Double.self, forKey: .wheelSpeed)) ?? 1
        wheelReverse = (try? c.decodeIfPresent(Bool.self, forKey: .wheelReverse)) ?? false
        middle = try? c.decodeIfPresent(ButtonOverride.self, forKey: .middle)
        back = try? c.decodeIfPresent(ButtonOverride.self, forKey: .back)
        forward = try? c.decodeIfPresent(ButtonOverride.self, forKey: .forward)
    }

    /// CGEvent button numbers: 2 middle, 3 back, 4 forward.
    func button(_ n: Int) -> ButtonOverride? {
        switch n { case 2: middle; case 3: back; case 4: forward; default: nil }
    }

    var changesWheel: Bool { wheelSpeed != 1 || wheelReverse }
    var hasButtons: Bool { [middle, back, forward].contains { $0?.isActive ?? false } }
    var hasPan: Bool { [middle, back, forward].contains { $0?.isPan ?? false } }
    var isDefault: Bool { thumbWheel == nil && !changesWheel && !hasButtons }

    /// One line for the app list.
    var summary: String {
        var parts: [String] = []
        if let t = thumbWheel { parts.append("Thumb wheel: " + (["auto": "automatic", "vertical": "up/down", "sideways": "sideways", "zoom": "zoom"][t] ?? t)) }
        if wheelSpeed != 1 { parts.append(String(format: "Wheel %.2g×", wheelSpeed)) }
        if wheelReverse { parts.append("Wheel reversed") }
        let b = [("Middle", middle), ("Back", back), ("Forward", forward)].filter { $0.1?.isActive ?? false }
        if !b.isEmpty { parts.append(b.map(\.0).joined(separator: ", ") + " remapped") }
        return parts.isEmpty ? "Same as everywhere" : parts.joined(separator: " · ")
    }
}

// MARK: - Smart app lighting

struct LightStep: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case colour, effect }
    var id = UUID()
    var kind: Kind = .colour
    var colour = "#d97757"
    var effect: LightEffect = .breathing
    var speed = 2
    var seconds: Double = 2
    /// Direction, for effects that have one (optional so older saved steps still load).
    var reverse: Bool?

    static let minSeconds: Double = 1
}

struct LightAnimation: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var steps: [LightStep]
    /// How many times the steps play (when not looping).
    var repeats = 1
    /// Keep playing for as long as the app stays in front.
    var loop = false

    /// One run through the steps, in seconds.
    var duration: Double { steps.reduce(0) { $0 + max($1.seconds, LightStep.minSeconds) } }
}

struct SmartApp: Codable, Equatable {
    var animations: [LightAnimation] = []
    /// The animation that plays when this app comes to the front (nil = none).
    var playOnFront: UUID?
    /// Claude only: blink when Claude needs you or finishes an answer.
    var alerts: BlinkAlerts?

    static let claudeBundle = "com.anthropic.claudefordesktop"
    static let claudeOrange = "#d97757"

    /// Claude starts with two example animations, neither switched on.
    static var claudeDefault: SmartApp {
        SmartApp(animations: [
            LightAnimation(name: "Claude glow", steps: [
                LightStep(kind: .colour, colour: claudeOrange, seconds: 1.5),
                LightStep(kind: .effect, effect: .breathing, speed: 2, seconds: 4),
                LightStep(kind: .colour, colour: claudeOrange, seconds: 1),
            ]),
            LightAnimation(name: "Hello flash", steps: [
                LightStep(kind: .colour, colour: claudeOrange, seconds: 1),
                LightStep(kind: .colour, colour: "#ffffff", seconds: 1),
                LightStep(kind: .colour, colour: claudeOrange, seconds: 1),
            ], repeats: 2),
        ])
    }
}

// MARK: - Key posting (button overrides)

extension KeyNames {
    /// HID keyboard usage → macOS virtual key code.
    static let toMac: [UInt8: UInt16] = Dictionary(fromMac.map { ($1, $0) }, uniquingKeysWith: { a, _ in a })

    /// Presses and releases a shortcut (HID mods + usage) as if typed.
    static func post(mods: UInt8, usage: UInt8) {
        guard let key = toMac[usage] else { return }
        var flags: CGEventFlags = []
        if mods & 1 != 0 { flags.insert(.maskControl) }
        if mods & 2 != 0 { flags.insert(.maskShift) }
        if mods & 4 != 0 { flags.insert(.maskAlternate) }
        if mods & 8 != 0 { flags.insert(.maskCommand) }
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
            e.flags = flags
            e.post(tap: .cgSessionEventTap)
        }
    }
}

// MARK: - App under the pointer

enum WindowLookup {
    /// Bundle id of the app owning the topmost normal window under `point` (global, top-left origin).
    /// Uses the window list, not Accessibility, so browsers and Electron apps aren't disturbed.
    static func app(at point: CGPoint) -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        }
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  ((w[kCGWindowAlpha as String] as? Double) ?? 1) > 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: b), rect.contains(point),
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t else { continue }
            return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }
}
