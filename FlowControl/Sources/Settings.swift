import Foundation

/// Stored at ~/.config/mouse-rgb/config.json (compatible with the earlier MouseRGB helper,
/// so older files keep working).
struct AppSettings: Codable, Equatable {
    var effect: LightEffect = .steady
    var reverse = false                 // direction, for effects that have one
    /// Layer 2 switch: show a solid colour for apps that have one.
    var appColoursEnabled = true
    /// Keep level colours in the inactive slots so the mouse itself flashes the new level on a DPI press.
    var dpiIndicator = true
    var dpiIndicatorSeconds: Double = 1.5
    /// Set when you pick an animation as the mouse lighting (app colours step aside so it plays);
    /// cleared when you turn on or edit app colours. The most recent choice wins.
    var pausedForAnimation = false
    /// Thumb wheel: "sideways" (as the mouse sends it), "vertical" (always up/down) or "auto".
    var thumbWheelMode: String = "auto"
    var thumbWheelInvert = false
    /// Apps where the thumb wheel keeps scrolling sideways in "auto".
    var sidewaysApps: [String] = ["com.figma.Desktop"]
    var brightness: Int = 4
    var speed: Int = 2
    var debounceSeconds: Double = 1.5
    var defaultColour: String = "#ffffff"
    var apps: [String: String] = [:]
    /// Apps without their own colour show their icon's main colour (instead of the mouse lighting).
    var iconColours = false
    /// Flow Control actions by button index ("0"…"9"); the button sends SoftAction.reservedKey.
    var softActions: [String: SoftAction] = [:]


    var buttons: [ButtonAction] = ButtonAction.factory
    var macros: [Macro] = []
    var performance = Performance()
    /// True once Flow Control has written buttons/performance (the mouse can't report its own).
    var buttonsWritten = false

    /// Flow Control action for button `i`, if the button is set to send its reserved key.
    func softAction(_ i: Int) -> SoftAction? {
        guard buttons.indices.contains(i), buttons[i] == SoftAction.reservedKey(for: i) else { return nil }
        return softActions[String(i)]
    }

    /// What button `i` does, in words.
    func buttonTitle(_ i: Int) -> String {
        if let s = softAction(i) { return s.title }
        if let n = MacFunctions.name(for: buttons[i]) { return n }
        if case .macro(let id, _, _) = buttons[i], let m = Macro.builtIn.first(where: { $0.id == id }) { return m.name }
        if buttons[i] == .special(6) { return "Scroll left" }
        if buttons[i] == .special(7) { return "Scroll right" }
        return buttons[i].title(macros: macros)
    }

    /// Saved snapshots of buttons + performance + DPI colours (the web app calls these configs).
    var profiles: [Profile] = []
    /// What the light's colour follows when nothing overrides it: "apps" or "dpi" (one colour per DPI level).
    var colourSource: String = "apps"
    var dpiColours: [String] = Profile.defaultDPIColours

    /// Per-app wheel and side-button behaviour (App features screen), keyed by bundle id.
    var appFeatures: [String: AppFeatures] = [:]
    /// Smart app lighting: per-app animations, keyed by bundle id.
    var smartLightingEnabled = true
    var smartApps: [String: SmartApp] = [SmartApp.claudeBundle: .claudeDefault]
    /// Premium: Claude working light, Figma tool light, focus timer.
    var premium = PremiumSettings()
    /// A mouse icon in the menu bar (off: Flow Control is fully in the background).
    var showMenuBarIcon = false

    enum CodingKeys: String, CodingKey {
        case effect = "mode", brightness, speed, debounceSeconds, defaultColour, apps
        case buttons, macros, performance, buttonsWritten, profiles, colourSource, dpiColours
        case reverse, appColoursEnabled, dpiIndicator, dpiIndicatorSeconds, pausedForAnimation
        case thumbWheelMode, thumbWheelInvert, sidewaysApps
        case appFeatures, smartLightingEnabled, smartApps, iconColours, softActions, premium, showMenuBarIcon
    }

    init() {}

    // Every key optional so older / hand-edited files still load.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let def = AppSettings()
        effect = (try? c.decodeIfPresent(LightEffect.self, forKey: .effect)) ?? def.effect
        brightness = (try? c.decodeIfPresent(Int.self, forKey: .brightness)) ?? def.brightness
        speed = (try? c.decodeIfPresent(Int.self, forKey: .speed)) ?? def.speed
        debounceSeconds = (try? c.decodeIfPresent(Double.self, forKey: .debounceSeconds)) ?? def.debounceSeconds
        defaultColour = (try? c.decodeIfPresent(String.self, forKey: .defaultColour)) ?? def.defaultColour
        apps = (try? c.decodeIfPresent([String: String].self, forKey: .apps)) ?? def.apps
        profiles = (try? c.decodeIfPresent([Profile].self, forKey: .profiles)) ?? def.profiles
        colourSource = (try? c.decodeIfPresent(String.self, forKey: .colourSource)) ?? def.colourSource
        dpiColours = (try? c.decodeIfPresent([String].self, forKey: .dpiColours)) ?? def.dpiColours
        if dpiColours.count != 8 { dpiColours = def.dpiColours }
        reverse = (try? c.decodeIfPresent(Bool.self, forKey: .reverse)) ?? false
        dpiIndicator = (try? c.decodeIfPresent(Bool.self, forKey: .dpiIndicator)) ?? true
        dpiIndicatorSeconds = (try? c.decodeIfPresent(Double.self, forKey: .dpiIndicatorSeconds)) ?? 1.5
        pausedForAnimation = (try? c.decodeIfPresent(Bool.self, forKey: .pausedForAnimation)) ?? (effect != .steady && effect != .off)
        thumbWheelMode = (try? c.decodeIfPresent(String.self, forKey: .thumbWheelMode)) ?? def.thumbWheelMode
        thumbWheelInvert = (try? c.decodeIfPresent(Bool.self, forKey: .thumbWheelInvert)) ?? false
        sidewaysApps = (try? c.decodeIfPresent([String].self, forKey: .sidewaysApps)) ?? def.sidewaysApps
        // Older configs chose between "apps" and "dpi"; now level colours are the base and app colours a layer.
        appColoursEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .appColoursEnabled)) ?? (colourSource != "dpi")
        buttons = (try? c.decodeIfPresent([ButtonAction].self, forKey: .buttons)) ?? def.buttons
        if buttons.count != 10 { buttons = def.buttons }
        performance = (try? c.decodeIfPresent(Performance.self, forKey: .performance)) ?? def.performance
        performance.lightsOffOnMove = false   // see Performance.lightsOffOnMove
        buttonsWritten = (try? c.decodeIfPresent(Bool.self, forKey: .buttonsWritten)) ?? false
        macros = (try? c.decodeIfPresent([Macro].self, forKey: .macros)) ?? def.macros
        appFeatures = (try? c.decodeIfPresent([String: AppFeatures].self, forKey: .appFeatures)) ?? def.appFeatures
        smartLightingEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .smartLightingEnabled)) ?? true
        smartApps = (try? c.decodeIfPresent([String: SmartApp].self, forKey: .smartApps)) ?? def.smartApps
        iconColours = (try? c.decodeIfPresent(Bool.self, forKey: .iconColours)) ?? false
        softActions = (try? c.decodeIfPresent([String: SoftAction].self, forKey: .softActions)) ?? [:]
        premium = (try? c.decodeIfPresent(PremiumSettings.self, forKey: .premium)) ?? PremiumSettings()
        showMenuBarIcon = (try? c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon)) ?? false
    }

    /// Changes whenever something that affects the light changes.
    var lightingKey: String {
        "\(effect.rawValue)|\(brightness)|\(speed)|\(reverse)|\(appColoursEnabled)|\(pausedForAnimation)|\(dpiIndicator)|\(dpiColours)|\(iconColours)|\(apps.sorted { $0.key < $1.key })"
    }

    static let directory = URL(fileURLWithPath: NSString(string: "~/.config/mouse-rgb").expandingTildeInPath)
    static let url = directory.appendingPathComponent("config.json")

    static func load() -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return s
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(self) { try? data.write(to: Self.url, options: .atomic) }
    }
}

struct Macro: Codable, Equatable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var events: [MacroEvent] = []
}

extension Macro {
    /// Clicks built into Flow Control's Mouse menu, stored on the mouse as macros when written.
    /// They have fixed ids and don't appear on the Macros screen.
    static let doubleClickID = UUID(uuidString: "F10C0000-0000-4000-8000-000000000002")!
    static let tripleClickID = UUID(uuidString: "F10C0000-0000-4000-8000-000000000003")!

    static func clicks(_ n: Int, id: UUID, name: String) -> Macro {
        var ev: [MacroEvent] = []
        for i in 0..<n {
            ev.append(MacroEvent(kind: .down, code: 240, delayMs: 25))
            ev.append(MacroEvent(kind: .up, code: 240, delayMs: i == n - 1 ? 0 : 45))
        }
        return Macro(id: id, name: name, events: ev)
    }

    static let builtIn: [Macro] = [clicks(2, id: doubleClickID, name: "Double click"), clicks(3, id: tripleClickID, name: "Triple click")]
    static func isBuiltIn(_ id: UUID) -> Bool { builtIn.contains { $0.id == id } }
}

struct MacroEvent: Codable, Equatable, Identifiable, Hashable {
    var id = UUID()
    var kind: Kind
    var code: Int = 0          // HID usage (4…231) or mouse pseudo-code 240 L, 241 R, 242 M
    var delayMs: Int = 50      // wait after this event (0…4095 ms)
    /// down/up: key or mouse button. delay: extra wait (delayMs). moveX/moveY: cursor move, `code` = −127…127.
    enum Kind: String, Codable { case down, up, delay, moveX, moveY }
}

struct Profile: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var buttons: [ButtonAction]
    var performance: Performance
    var dpiColours: [String]

    static let defaultDPIColours = ["#ea5e56", "#0066ff", "#32aa70", "#f59c25", "#00dde4", "#b500ec", "#ff6b6b", "#4ecdc4"]
}

/// Export / import format: a profile plus the macros its buttons use.
struct ProfileFile: Codable {
    var format = "flow-control-profile-1"
    var profile: Profile
    var macros: [Macro]
}
