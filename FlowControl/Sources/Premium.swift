import AppKit
import Foundation
import ScreenCaptureKit

// Premium
// -------
// Productivity features built around the light, for Claude and Figma, plus a focus timer.
//
// Light design: every state is a `LightLook` (any of the mouse's effects, with colour, speed and
// direction), and the looks follow one language so the light can be read at a glance:
//   Steady    a state you're in (a Figma tool, focusing)
//   Breathing something in progress or temporary (Claude working, hand tool, last minutes)
//   Rainbow   celebrate or present (break time, Figma presentation)
//   Neon      look at me (timer done, comment mode)
// Each change is one write to the mouse (it blinks once), so states only change when something
// really changes, never continuously.
//
// The Premium layers sit above app colours and below alerts / edit previews. Their order is yours.

/// One way the light can look: an effect, and the colour / speed / direction it uses.
struct LightLook: Codable, Equatable {
    var effect: LightEffect = .steady
    var colour = "#ffffff"
    var speed = 2            // 1 slow, 2 medium, 3 fast
    var reverse = false

    init(_ effect: LightEffect = .steady, _ colour: String = "#ffffff", speed: Int = 2, reverse: Bool = false) {
        self.effect = effect; self.colour = colour; self.speed = speed; self.reverse = reverse
    }

    var usesColour: Bool { effect.usesPalette }

    var summary: String {
        var s = effect.name
        if effect.usesSpeed { s += " · " + (["", "slow", "medium", "fast"][min(max(speed, 1), 3)]) }
        return s
    }
}

enum PremiumLayer: String, Codable, CaseIterable, Identifiable {
    case claudeWorking, focus, figmaTools
    var id: String { rawValue }
    var name: String {
        switch self {
        case .claudeWorking: "Claude working"
        case .focus: "Focus timer"
        case .figmaTools: "Figma tool light"
        }
    }
    var icon: String {
        switch self {
        case .claudeWorking: "sparkle"
        case .focus: "timer"
        case .figmaTools: "pencil.and.outline"
        }
    }
}

struct PremiumSettings: Codable, Equatable {
    var enabled = true
    /// Which Premium light wins when several want to show (first = highest).
    var order: [PremiumLayer] = [.claudeWorking, .focus, .figmaTools]
    var claude = ClaudePro()
    var figma = FigmaPro()
    var focus = FocusSettings()

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = PremiumSettings()
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? def.enabled
        order = (try? c.decodeIfPresent([PremiumLayer].self, forKey: .order)) ?? def.order
        for l in PremiumLayer.allCases where !order.contains(l) { order.append(l) }
        claude = (try? c.decodeIfPresent(ClaudePro.self, forKey: .claude)) ?? def.claude
        figma = (try? c.decodeIfPresent(FigmaPro.self, forKey: .figma)) ?? def.figma
        focus = (try? c.decodeIfPresent(FocusSettings.self, forKey: .focus)) ?? def.focus
    }

    /// Every colour in every look, keyed by where it lives (for live colour previews while editing).
    var lookColours: [String: String] {
        var d = ["claude.working": claude.working.colour,
                 "focus.focus": focus.focus.colour, "focus.warn": focus.warn.colour,
                 "focus.break": focus.breakLook.colour, "focus.done": focus.done.colour]
        for (k, v) in figma.looks { d["figma.\(k)"] = v.colour }
        return d
    }
}

// MARK: - Claude

struct ClaudePro: Codable, Equatable {
    /// Light while Claude Code is working on an answer (needs a UserPromptSubmit hook, so off until
    /// you switch it on: it changes Claude Code's settings).
    var workingLight = false
    var working = LightLook(.breathing, SmartApp.claudeOrange, speed: 2)
    /// Only show the working light while Claude isn't the app in front.
    var onlyWhenAway = false
    /// If an answer never reports finishing (e.g. you stopped it), the light goes out after this.
    var timeoutMinutes = 10

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = ClaudePro()
        workingLight = (try? c.decodeIfPresent(Bool.self, forKey: .workingLight)) ?? def.workingLight
        working = (try? c.decodeIfPresent(LightLook.self, forKey: .working)) ?? def.working
        onlyWhenAway = (try? c.decodeIfPresent(Bool.self, forKey: .onlyWhenAway)) ?? def.onlyWhenAway
        timeoutMinutes = (try? c.decodeIfPresent(Int.self, forKey: .timeoutMinutes)) ?? def.timeoutMinutes
    }

    /// Button layout for Claude (applied to App features; software only, nothing is written to the mouse).
    static let buttonPreset: [(String, String, ButtonOverride)] = [
        ("Wheel click", "New chat (⌘N)", ButtonOverride(mods: 8, usage: 17)),
        ("Back (side)", "Stop the answer (Esc)", ButtonOverride(mods: 0, usage: 41)),
        ("Forward (side)", "Send (Return)", ButtonOverride(mods: 0, usage: 40)),
    ]

    static func apply(to f: inout AppFeatures) {
        f.middle = buttonPreset[0].2; f.back = buttonPreset[1].2; f.forward = buttonPreset[2].2
        f.thumbWheel = "vertical"
    }
}

// MARK: - Figma

enum FigmaTool: String, Codable, CaseIterable, Identifiable {
    case move, scale, frame, shape, pen, pencil, text, hand, comment, eyedropper, present
    var id: String { rawValue }
    static let bundle = "com.figma.Desktop"

    var name: String {
        switch self {
        case .move: "Move"
        case .scale: "Scale"
        case .frame: "Frame"
        case .shape: "Shapes"
        case .pen: "Pen"
        case .pencil: "Pencil"
        case .text: "Text"
        case .hand: "Hand"
        case .comment: "Comment"
        case .eyedropper: "Colour picker"
        case .present: "Presenting"
        }
    }
    var keys: String {
        switch self {
        case .move: "V"
        case .scale: "K"
        case .frame: "F, A"
        case .shape: "R (rectangle), O (ellipse), L (line), ⇧L (arrow)"
        case .pen: "P"
        case .pencil: "⇧P"
        case .text: "T"
        case .hand: "H, or hold Space"
        case .comment: "C"
        case .eyedropper: "I"
        case .present: "⌥⌘↩"
        }
    }
    var icon: String {
        switch self {
        case .move: "cursorarrow"
        case .scale: "arrow.up.left.and.arrow.down.right"
        case .frame: "number"
        case .shape: "square.on.circle"
        case .pen: "pencil.tip"
        case .pencil: "pencil"
        case .text: "textformat"
        case .hand: "hand.raised"
        case .comment: "bubble.left"
        case .eyedropper: "eyedropper"
        case .present: "play.rectangle"
        }
    }

    /// Figma's own colours where it has them; every effect gets a job.
    static let defaultLooks: [FigmaTool: LightLook] = [
        .move: LightLook(.steady, "#ffffff"),
        .scale: LightLook(.steady, "#00c2ff"),
        .frame: LightLook(.steady, "#a259ff"),
        .shape: LightLook(.steady, "#1abcfe"),
        .pen: LightLook(.breathing, "#f24e1e", speed: 2),
        .pencil: LightLook(.breathing, "#ff7262", speed: 3),
        .text: LightLook(.steady, "#ffc700"),
        .hand: LightLook(.breathing, "#0acf83", speed: 3),
        .comment: LightLook(.neon, "#ff7262", speed: 2),
        .eyedropper: LightLook(.steady, "#ffffff"),
        .present: LightLook(.wave, "#ffffff", speed: 2),
    ]
}

struct FigmaPro: Codable, Equatable {
    /// The light follows the tool you pick with Figma's shortcuts.
    var toolLight = true
    var looks: [String: LightLook] = Dictionary(uniqueKeysWithValues: FigmaTool.defaultLooks.map { ($0.key.rawValue, $0.value) })
    /// With the colour picker (I) active, the light shows the colour under the pointer.
    var liveColour = true
    /// How long "Copy colour under pointer" shows the copied colour.
    var copyFlashSeconds: Double = 3

    func look(_ t: FigmaTool) -> LightLook { looks[t.rawValue] ?? FigmaTool.defaultLooks[t] ?? LightLook() }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = FigmaPro()
        toolLight = (try? c.decodeIfPresent(Bool.self, forKey: .toolLight)) ?? def.toolLight
        looks = def.looks.merging((try? c.decodeIfPresent([String: LightLook].self, forKey: .looks)) ?? [:]) { _, new in new }
        liveColour = (try? c.decodeIfPresent(Bool.self, forKey: .liveColour)) ?? def.liveColour
        copyFlashSeconds = (try? c.decodeIfPresent(Double.self, forKey: .copyFlashSeconds)) ?? def.copyFlashSeconds
    }

    static let buttonPreset: [(String, String, ButtonOverride)] = [
        ("Back (side)", "Undo (⌘Z)", ButtonOverride(mods: 8, usage: 29)),
        ("Forward (side)", "Redo (⇧⌘Z)", ButtonOverride(mods: 10, usage: 29)),
    ]

    /// Back/forward → undo/redo, thumb wheel → zoom. The wheel click keeps Figma's own pan.
    static func apply(to f: inout AppFeatures, holdToPan: Bool) {
        f.back = holdToPan ? ButtonOverride(drag: true) : buttonPreset[0].2
        f.forward = buttonPreset[1].2
        f.thumbWheel = "zoom"
    }
}

/// Follows Figma's active tool from the shortcuts you press (Figma doesn't tell other apps).
/// Typing is told apart from shortcuts by timing: a tool shortcut is a lone key press.
@MainActor
final class FigmaToolTracker {
    enum Input {
        case key(code: Int64, flags: CGEventFlags, down: Bool, repeating: Bool)
        case leftUp
    }

    private(set) var tool: FigmaTool = .move
    var onChange: ((FigmaTool) -> Void)?

    private var pending: DispatchWorkItem?
    private var pendingAt = Date.distantPast
    private var typingUntil = Date.distantPast
    private var editingText = false
    private var spaceWork: DispatchWorkItem?
    private var beforeSpace: FigmaTool?

    // macOS virtual key codes (ANSI layout).
    private static let letters: [Int64: FigmaTool] = [
        9: .move, 40: .scale, 3: .frame, 0: .frame, 15: .shape, 31: .shape, 37: .shape,
        35: .pen, 17: .text, 4: .hand, 8: .comment, 34: .eyedropper,
    ]
    private static let esc: Int64 = 53, ret: Int64 = 36, enter: Int64 = 76, space: Int64 = 49

    func reset() { set(.move) }

    func handle(_ input: Input) {
        let now = Date()
        switch input {
        case .leftUp:
            switch tool {
            case .frame, .shape, .eyedropper: set(.move)       // Figma goes back to Move after one use
            case .text: editingText = true                       // typing into the new text box
            default: break
            }
        case .key(let code, let flags, let down, let repeating):
            let cmd = flags.contains(.maskCommand), ctrl = flags.contains(.maskControl)
            let alt = flags.contains(.maskAlternate), shift = flags.contains(.maskShift)
            if code == Self.space {
                handleSpace(down: down, repeating: repeating, now: now); return
            }
            guard down, !repeating else { return }
            if code == Self.esc {
                pending?.cancel(); pending = nil; editingText = false; typingUntil = .distantPast
                set(.move); return
            }
            if (code == Self.ret || code == Self.enter) {
                if cmd && alt { set(.present); return }
                if tool == .pen, !editingText { set(.move) }
                return
            }
            if cmd || ctrl || alt { return }                      // other shortcuts: not a tool
            if editingText { return }
            // Two keys in quick succession = typing, not a shortcut.
            if now < typingUntil || (pending != nil && now.timeIntervalSince(pendingAt) < 0.3) {
                pending?.cancel(); pending = nil
                typingUntil = now.addingTimeInterval(1.2)
                return
            }
            guard var t = Self.letters[code] else {
                typingUntil = now.addingTimeInterval(0.6)          // some other key: probably typing
                return
            }
            if shift {
                if code == 35 { t = .pencil } else if code == 37 { t = .shape } else { return }
            }
            pending?.cancel()
            pendingAt = now
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.pending = nil
                    self.set(t)
                }
            }
            pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
    }

    /// Holding Space is Figma's temporary hand tool; a quick Space (typing) is ignored.
    private func handleSpace(down: Bool, repeating: Bool, now: Date) {
        if down {
            guard !repeating, spaceWork == nil, !editingText, now >= typingUntil else { return }
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.tool != .hand else { return }
                    self.beforeSpace = self.tool
                    self.set(.hand)
                }
            }
            spaceWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
        } else {
            spaceWork?.cancel(); spaceWork = nil
            if let b = beforeSpace { beforeSpace = nil; set(b) }
        }
    }

    private func set(_ t: FigmaTool) {
        if t != .text { editingText = false }
        guard t != tool else { return }
        tool = t
        onChange?(t)
    }
}

// MARK: - Focus timer

struct FocusSettings: Codable, Equatable {
    var focusMinutes = 25
    var breakMinutes = 5
    var longBreakMinutes = 15
    /// Focus sessions before a long break.
    var rounds = 4
    /// The light changes to the "almost done" look this many minutes before the end (0 = never).
    var warnMinutes = 2
    /// Start the break (and the next focus session) by itself.
    var autoContinue = true
    var sound = true
    var doneSeconds: Double = 8
    var focus = LightLook(.steady, "#2f6bff")
    var warn = LightLook(.breathing, "#ffb000", speed: 3)
    var breakLook = LightLook(.wave, "#00ff66", speed: 1)
    var done = LightLook(.neon, "#ff2d55", speed: 3)

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = FocusSettings()
        focusMinutes = (try? c.decodeIfPresent(Int.self, forKey: .focusMinutes)) ?? def.focusMinutes
        breakMinutes = (try? c.decodeIfPresent(Int.self, forKey: .breakMinutes)) ?? def.breakMinutes
        longBreakMinutes = (try? c.decodeIfPresent(Int.self, forKey: .longBreakMinutes)) ?? def.longBreakMinutes
        rounds = (try? c.decodeIfPresent(Int.self, forKey: .rounds)) ?? def.rounds
        warnMinutes = (try? c.decodeIfPresent(Int.self, forKey: .warnMinutes)) ?? def.warnMinutes
        autoContinue = (try? c.decodeIfPresent(Bool.self, forKey: .autoContinue)) ?? def.autoContinue
        sound = (try? c.decodeIfPresent(Bool.self, forKey: .sound)) ?? def.sound
        doneSeconds = (try? c.decodeIfPresent(Double.self, forKey: .doneSeconds)) ?? def.doneSeconds
        focus = (try? c.decodeIfPresent(LightLook.self, forKey: .focus)) ?? def.focus
        warn = (try? c.decodeIfPresent(LightLook.self, forKey: .warn)) ?? def.warn
        breakLook = (try? c.decodeIfPresent(LightLook.self, forKey: .breakLook)) ?? def.breakLook
        done = (try? c.decodeIfPresent(LightLook.self, forKey: .done)) ?? def.done
    }
}

struct FocusRun: Equatable {
    enum Phase: String { case focus = "Focus", breakTime = "Break", longBreak = "Long break", done = "Time's up" }
    var phase: Phase
    var endsAt: Date
    /// Focus session number (1-based).
    var round: Int
    /// While paused, the time that was left.
    var pausedLeft: TimeInterval?
    /// After the done flash: what comes next.
    var next: Phase?

    func left(_ now: Date = Date()) -> TimeInterval { pausedLeft ?? max(0, endsAt.timeIntervalSince(now)) }
}

// MARK: - Colour under the pointer

struct CopiedColour: Equatable { var hex: String; var id = UUID() }

enum ColourSampler {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
    static func requestPermission() { _ = CGRequestScreenCaptureAccess() }

    nonisolated(unsafe) private static var cached: (content: SCShareableContent, at: Date)?

    /// The pointer's position, global coordinates with a top-left origin.
    static var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// Colour of the screen pixel at `point` (global, top-left origin), as #rrggbb.
    static func colour(at point: CGPoint) async -> String? {
        guard hasPermission else { return nil }
        do {
            let content: SCShareableContent
            if let c = cached, Date().timeIntervalSince(c.at) < 10 { content = c.content }
            else { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true); cached = (content, Date()) }
            guard let display = content.displays.first(where: { $0.frame.contains(point) }) ?? content.displays.first else { return nil }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = SCStreamConfiguration()
            cfg.sourceRect = CGRect(x: point.x - display.frame.minX, y: point.y - display.frame.minY, width: 1, height: 1)
            cfg.width = 1; cfg.height = 1
            cfg.showsCursor = false
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            var px = [UInt8](repeating: 0, count: 4)
            guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return RGB(r: px[0], g: px[1], b: px[2]).hex
        } catch {
            return nil
        }
    }

    /// How different two colours look (0…441).
    static func distance(_ a: String, _ b: String) -> Double {
        let x = RGB(hex: a) ?? .black, y = RGB(hex: b) ?? .black
        let dr = Double(x.r) - Double(y.r), dg = Double(x.g) - Double(y.g), db = Double(x.b) - Double(y.b)
        return (dr * dr + dg * dg + db * db).squareRoot()
    }
}
