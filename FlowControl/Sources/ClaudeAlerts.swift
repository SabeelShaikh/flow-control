import AppKit
import Foundation

// Claude blink alerts
// -------------------
// Claude Code runs hooks on events. Flow Control installs two (in ~/.claude/settings.json) while
// blink alerts are on:
//   Notification → `FlowControl notify attention`   Claude needs you (permission prompt, question)
//   Stop         → `FlowControl notify done`        an answer finished
// The hook command only posts a distributed notification and exits; the running app does the
// blinking, so the mouse is only ever driven by one process.

struct BlinkAlerts: Codable, Equatable {
    var onAttention = true
    var onDone = true
    var attentionColour = "#ffb000"
    var doneColour = "#00ff66"
    var blinks = 3
    /// Skip the blink while Claude is the app in front.
    var onlyWhenAway = false
    var style: AlertStyle = .flash
    /// Second colour for the Alternate style.
    var secondColour = "#ffffff"
    /// After the pattern, keep the alert colour on until Claude is brought to the front.
    var holdUntilSeen = false
    var rainbow = RainbowBurst()
    /// Your own colours, for the multi-colour styles (2–6).
    var palette: [String] = BlinkAlerts.defaultPalette
    static let defaultPalette = ["#ff0000", "#ffb000", "#00ff66", "#0080ff", "#b000ff"]

    /// Roughly one breath of the Breathing effect at fast speed (to be measured on the mouse).
    static let breathSeconds = 2.0

    var anyOn: Bool { onAttention || onDone }

    enum CodingKeys: String, CodingKey {
        case onAttention, onDone, attentionColour, doneColour, blinks, onlyWhenAway, style, secondColour, holdUntilSeen, rainbow, palette
        case smooth   // read only (older settings)
    }

    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(onAttention, forKey: .onAttention); try c.encode(onDone, forKey: .onDone)
        try c.encode(attentionColour, forKey: .attentionColour); try c.encode(doneColour, forKey: .doneColour)
        try c.encode(blinks, forKey: .blinks); try c.encode(onlyWhenAway, forKey: .onlyWhenAway)
        try c.encode(style, forKey: .style); try c.encode(secondColour, forKey: .secondColour)
        try c.encode(holdUntilSeen, forKey: .holdUntilSeen)
        try c.encode(rainbow, forKey: .rainbow)
        try c.encode(palette, forKey: .palette)
    }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = BlinkAlerts()
        onAttention = (try? c.decodeIfPresent(Bool.self, forKey: .onAttention)) ?? def.onAttention
        onDone = (try? c.decodeIfPresent(Bool.self, forKey: .onDone)) ?? def.onDone
        attentionColour = (try? c.decodeIfPresent(String.self, forKey: .attentionColour)) ?? def.attentionColour
        doneColour = (try? c.decodeIfPresent(String.self, forKey: .doneColour)) ?? def.doneColour
        blinks = (try? c.decodeIfPresent(Int.self, forKey: .blinks)) ?? def.blinks
        onlyWhenAway = (try? c.decodeIfPresent(Bool.self, forKey: .onlyWhenAway)) ?? def.onlyWhenAway
        // Older settings had a "smooth" switch, which is now the Smooth style.
        let oldSmooth = (try? c.decodeIfPresent(Bool.self, forKey: .smooth)) ?? false
        style = (try? c.decodeIfPresent(AlertStyle.self, forKey: .style)) ?? (oldSmooth ? .smooth : .flash)
        secondColour = (try? c.decodeIfPresent(String.self, forKey: .secondColour)) ?? def.secondColour
        holdUntilSeen = (try? c.decodeIfPresent(Bool.self, forKey: .holdUntilSeen)) ?? false
        rainbow = (try? c.decodeIfPresent(RainbowBurst.self, forKey: .rainbow)) ?? RainbowBurst()
        palette = (try? c.decodeIfPresent([String].self, forKey: .palette)) ?? def.palette
        if palette.count < 2 { palette = def.palette }
    }
}

enum ClaudeEvent: String, CaseIterable {
    case attention, done, working
    /// The Claude Code hook event that sends it.
    var hook: String {
        switch self {
        case .attention: "Notification"
        case .done: "Stop"
        case .working: "UserPromptSubmit"
        }
    }
}

/// Options for the Rainbow burst alert style.
struct RainbowBurst: Codable, Equatable {
    /// The mouse's built-in multicolour effect to run.
    var effect: LightEffect = .rainbowFlow
    var speed = 3                 // 1 slow, 2 medium, 3 fast
    var reverse = false           // direction (Rainbow flow only)
    var seconds: Double = 3
    /// Finish with a moment of the alert colour, so you can tell which alert it was.
    var endOnColour = true

    static let effects: [LightEffect] = [.rainbowFlow, .wave, .rainbowSteady, .neon, .marquee]

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = RainbowBurst()
        effect = (try? c.decodeIfPresent(LightEffect.self, forKey: .effect)) ?? def.effect
        speed = (try? c.decodeIfPresent(Int.self, forKey: .speed)) ?? def.speed
        reverse = (try? c.decodeIfPresent(Bool.self, forKey: .reverse)) ?? def.reverse
        seconds = (try? c.decodeIfPresent(Double.self, forKey: .seconds)) ?? def.seconds
        endOnColour = (try? c.decodeIfPresent(Bool.self, forKey: .endOnColour)) ?? def.endOnColour
    }
}

enum AlertStyle: String, Codable, CaseIterable, Identifiable {
    case flash, quick, heartbeat, alternate, smoothGradient, smooth, rainbow
    case sequence, smoothSequence, twoTone, sparkle

    /// The stepped "gradient" style flickered (the mouse blinks on every colour write, tested
    /// 2026-11-25) and was removed; saved settings that used it get the fading gradient.
    init(from d: Decoder) throws {
        let raw = try d.singleValueContainer().decode(String.self)
        self = raw == "gradient" ? .smoothGradient : (AlertStyle(rawValue: raw) ?? .flash)
    }
    var id: String { rawValue }
    var name: String {
        switch self {
        case .flash: "Flash"
        case .quick: "Quick flashes"
        case .heartbeat: "Heartbeat"
        case .alternate: "Alternate two colours"
        case .smoothGradient: "Gradient"
        case .smooth: "Smooth fade"
        case .rainbow: "Rainbow burst"
        case .sequence: "Colour sequence"
        case .smoothSequence: "Smooth colour sequence"
        case .twoTone: "Two-tone strobe"
        case .sparkle: "Sparkle"
        }
    }
    var detail: String {
        switch self {
        case .flash: "On and off, about twice a second."
        case .quick: "Fast, urgent flashes."
        case .heartbeat: "Two quick beats, then a pause."
        case .alternate: "Switches between the alert colour and a second colour."
        case .smoothGradient: "Fades in and out, each fade a step further from the alert colour to a second colour, and back."
        case .smooth: "Fades in and out (the mouse's Breathing effect)."
        case .rainbow: "One of the mouse's multicolour effects for a few seconds."
        case .sequence: "Flashes your colours one after another."
        case .smoothSequence: "Fades in and out, one breath per colour in your list."
        case .twoTone: "Two quick flashes of your first colour, then two of your second, like an emergency light."
        case .sparkle: "Your colours in a quick random order."
        }
    }
    var countWord: String {
        switch self {
        case .smooth, .smoothGradient: "Fade"
        case .sequence, .smoothSequence: "Play the colours"
        case .twoTone: "Repeat"
        case .sparkle: "Sparkle"
        case .heartbeat: "Beat"
        case .rainbow: "Run for"
        default: "Blink"
        }
    }
}

extension AlertStyle {
    /// The steps of one alert.
    func steps(_ hex: String, alerts a: BlinkAlerts) -> [LightStep] {
        let n = min(max(a.blinks, 1), 6), second = a.secondColour
        func c(_ h: String, _ s: Double) -> LightStep { LightStep(kind: .colour, colour: h, seconds: s) }
        let off = "#000000"
        var st: [LightStep] = []
        switch self {
        case .flash:
            for _ in 0..<n { st += [c(hex, 0.45), c(off, 0.35)] }
        case .quick:
            for _ in 0..<(n * 2) { st += [c(hex, 0.2), c(off, 0.18)] }
        case .heartbeat:
            // A softer version (dimming instead of going dark) was tried on 2026-11-25; the user preferred this.
            for _ in 0..<n { st += [c(hex, 0.2), c(off, 0.15), c(hex, 0.25), c(off, 0.7)] }
        case .alternate:
            for _ in 0..<n { st += [c(hex, 0.5), c(second, 0.5)] }
        case .smoothGradient:
            // One breath per colour, along the gradient and back (at least 2 breaths).
            let g = Self.gradient(hex, second, stops: max(n, 2))
            return (g + g.reversed().dropFirst()).map {
                LightStep(kind: .effect, colour: $0, effect: .breathing, speed: 3, seconds: BlinkAlerts.breathSeconds)
            }
        case .smooth:
            return [LightStep(kind: .effect, colour: hex, effect: .breathing, speed: 3, seconds: Double(n) * BlinkAlerts.breathSeconds)]
        case .sequence:
            for _ in 0..<n { for h in a.palette { st += [c(h, 0.45), c(off, 0.2)] } }
        case .smoothSequence:
            var seq: [LightStep] = []
            for _ in 0..<n {
                seq += a.palette.map { LightStep(kind: .effect, colour: $0, effect: .breathing, speed: 3, seconds: BlinkAlerts.breathSeconds) }
            }
            return seq
        case .twoTone:
            let x = a.palette[0], y = a.palette.count > 1 ? a.palette[1] : second
            for _ in 0..<n { st += [c(x, 0.12), c(off, 0.08), c(x, 0.12), c(off, 0.15), c(y, 0.12), c(off, 0.08), c(y, 0.12), c(off, 0.15)] }
        case .sparkle:
            var last = ""
            for _ in 0..<(n * 8) {
                var h = a.palette.randomElement() ?? hex
                if h == last, a.palette.count > 1 { h = a.palette.filter { $0 != last }.randomElement()! }
                last = h
                st.append(c(h, 0.22))
            }
        case .rainbow:
            let r = a.rainbow
            st = [LightStep(kind: .effect, effect: r.effect, speed: min(max(r.speed, 1), 3),
                            seconds: min(max(r.seconds, 1), 15), reverse: r.reverse)]
            if !r.endOnColour { return st }
        }
        st.append(c(hex, 0.8))      // end on the alert colour
        return st
    }

    /// Whether the style uses the second colour.
    var usesSecondColour: Bool { self == .alternate || self == .smoothGradient }
    /// Whether the style uses your colour list.
    var usesPalette: Bool { [.sequence, .smoothSequence, .twoTone, .sparkle].contains(self) }

    /// `hex` at a fraction of its brightness.
    static func dim(_ hex: String, _ k: Double) -> String {
        let x = RGB(hex: hex) ?? .black
        func f(_ v: UInt8) -> UInt8 { UInt8((Double(v) * k).rounded()) }
        return RGB(r: f(x.r), g: f(x.g), b: f(x.b)).hex
    }

    /// `stops` colours from `a` to `b`, mixed in RGB.
    static func gradient(_ a: String, _ b: String, stops: Int) -> [String] {
        let x = RGB(hex: a) ?? .black, y = RGB(hex: b) ?? .black
        let n = max(stops, 2)
        return (0..<n).map { i in
            let t = Double(i) / Double(n - 1)
            func mix(_ p: UInt8, _ q: UInt8) -> UInt8 { UInt8((Double(p) + (Double(q) - Double(p)) * t).rounded()) }
            return RGB(r: mix(x.r, y.r), g: mix(x.g, y.g), b: mix(x.b, y.b)).hex
        }
    }
}

enum ClaudeSignal {
    static let name = Notification.Name("com.local.flowcontrol.claude")

    /// `FlowControl notify attention|done|working` (run by the hook). Reads the hook's JSON from stdin.
    static func send(_ kind: String) -> Never {
        guard let event = ClaudeEvent(rawValue: kind) else { print("usage: FlowControl notify attention|done|working"); exit(2) }
        var info: [String: String] = [:]
        if isatty(0) == 0 {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                // Claude Code also sends a Notification after a minute of waiting for input; the Stop hook
                // has already blinked for that answer, so it's skipped.
                if event == .attention, (obj["notification_type"] as? String) == "idle_prompt" { exit(0) }
                // Which session, so several Claude sessions working at once are tracked separately.
                if let sid = obj["session_id"] as? String { info["session"] = sid }
            }
        }
        DistributedNotificationCenter.default().postNotificationName(name, object: event.rawValue, userInfo: info, deliverImmediately: true)
        exit(0)
    }
}

/// Adds / removes Flow Control's hooks in ~/.claude/settings.json without touching anything else.
enum ClaudeHooks {
    static let settingsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    static var executable: String { Bundle.main.executablePath ?? "\(NSHomeDirectory())/Applications/Flow Control.app/Contents/MacOS/FlowControl" }

    static func command(_ e: ClaudeEvent) -> String { "\"\(executable)\" notify \(e.rawValue)" }

    private static func load() -> [String: Any]? {
        guard let data = try? Data(contentsOf: settingsURL) else { return [:] }   // no file yet: start empty
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]  // nil = unreadable: leave it alone
    }

    private static func isOurs(_ group: Any) -> Bool {
        guard let g = group as? [String: Any], let hooks = g["hooks"] as? [[String: Any]] else { return false }
        return hooks.contains { h in
            guard let c = h["command"] as? String else { return false }
            return c.contains("/FlowControl") && c.contains(" notify ")
        }
    }

    /// The events Flow Control currently has a hook for.
    static var installedEvents: Set<ClaudeEvent> {
        guard let s = load(), let hooks = s["hooks"] as? [String: Any] else { return [] }
        return Set(ClaudeEvent.allCases.filter { ((hooks[$0.hook] as? [Any]) ?? []).contains(where: isOurs) })
    }

    static var installed: Bool { installedEvents.isSuperset(of: [.attention, .done]) }

    /// Makes the settings file have a hook for exactly the events in `events`.
    /// Returns a message for the activity log when it changed something.
    @discardableResult
    static func sync(events want: Set<ClaudeEvent>) -> String? {
        guard var s = load() else { return "Claude hooks: ~/.claude/settings.json isn't valid JSON, left unchanged" }
        var hooks = (s["hooks"] as? [String: Any]) ?? [:]
        var changed = false
        for kind in ClaudeEvent.allCases {
            let event = kind.hook
            let on = want.contains(kind)
            var groups = (hooks[event] as? [Any]) ?? []
            let had = groups.contains(where: isOurs)
            let fresh: [String: Any] = ["hooks": [["type": "command", "command": command(kind), "timeout": 5]]]
            if on {
                // Replace ours if the app moved; otherwise leave it.
                let ours = groups.filter(isOurs)
                let currentCmd = ((ours.first as? [String: Any])?["hooks"] as? [[String: Any]])?.first?["command"] as? String
                if ours.count != 1 || currentCmd != command(kind) {
                    groups.removeAll(where: isOurs); groups.append(fresh); changed = true
                }
            } else if had {
                groups.removeAll(where: isOurs); changed = true
            }
            if groups.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = groups }
        }
        guard changed else { return nil }
        if hooks.isEmpty { s.removeValue(forKey: "hooks") } else { s["hooks"] = hooks }
        let fm = FileManager.default
        let backup = settingsURL.deletingLastPathComponent().appendingPathComponent("settings.before-flowcontrol.json")
        if fm.fileExists(atPath: settingsURL.path), !fm.fileExists(atPath: backup.path) { try? fm.copyItem(at: settingsURL, to: backup) }
        guard let data = try? JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return "Claude hooks: couldn't write settings"
        }
        try? fm.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try data.write(to: settingsURL, options: .atomic) } catch { return "Claude hooks: \(error.localizedDescription)" }
        return want.isEmpty ? "Claude hooks removed" : "Claude hooks now: " + want.map(\.hook).sorted().joined(separator: ", ")
    }
}
