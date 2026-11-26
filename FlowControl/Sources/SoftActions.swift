import AppKit
import Foundation

// Flow Control actions
// --------------------
// The mouse's firmware has a fixed list of functions. For anything else, the button is written to the
// mouse as a reserved key combination (⌃⌥⇧ + F13…F19, or ⌃⌥⇧⌘ + F13…F15, one per button), and
// Flow Control catches that key (ScrollRemapper's event tap) and runs the action instead.
// These need Flow Control running; macOS functions (below) don't.

enum SoftAction: Codable, Equatable {
    case openApp(bundle: String)
    case openURL(String)
    case runShortcut(String)
    case typeText(String)
    case toggleAppColours
    case lockScreen
    case copyColour
    case focusTimer

    enum Kind: String, CaseIterable, Identifiable {
        case openApp = "Open app", openURL = "Open website or file", runShortcut = "Run a Shortcut",
             typeText = "Type text", toggleAppColours = "Turn app colours on/off", lockScreen = "Lock screen",
             copyColour = "Copy colour under pointer", focusTimer = "Start / stop focus timer"
        var id: String { rawValue }
    }

    var kind: Kind {
        switch self {
        case .openApp: .openApp
        case .openURL: .openURL
        case .runShortcut: .runShortcut
        case .typeText: .typeText
        case .toggleAppColours: .toggleAppColours
        case .lockScreen: .lockScreen
        case .copyColour: .copyColour
        case .focusTimer: .focusTimer
        }
    }

    static func make(_ k: Kind) -> SoftAction {
        switch k {
        case .openApp: .openApp(bundle: "com.apple.finder")
        case .openURL: .openURL("https://")
        case .runShortcut: .runShortcut("")
        case .typeText: .typeText("")
        case .toggleAppColours: .toggleAppColours
        case .lockScreen: .lockScreen
        case .copyColour: .copyColour
        case .focusTimer: .focusTimer
        }
    }

    var title: String {
        switch self {
        case .openApp(let b): "Open \(AppInfo.name(for: b))"
        case .openURL(let u): "Open \(URL(string: u)?.host ?? u)"
        case .runShortcut(let n): n.isEmpty ? "Run a Shortcut" : "Shortcut: \(n)"
        case .typeText(let t): t.isEmpty ? "Type text" : "Type “\(t.count > 18 ? String(t.prefix(18)) + "…" : t)”"
        case .toggleAppColours: "App colours on/off"
        case .lockScreen: "Lock screen"
        case .copyColour: "Copy colour under pointer"
        case .focusTimer: "Start / stop focus timer"
        }
    }

    /// The key combination button `i` (0…9) sends so Flow Control can recognise it.
    static func reservedKey(for i: Int) -> ButtonAction {
        let fkeys: [UInt8] = [104, 105, 106, 107, 108, 109, 110]       // F13…F19
        return i < 7 ? .key(mods: 7, usage: fkeys[i]) : .key(mods: 15, usage: fkeys[i - 7])
    }

    /// Which button a key event is, if it's one of the reserved combinations.
    static func button(forMacKey code: Int64, flags: CGEventFlags) -> Int? {
        let mods: UInt8 = (flags.contains(.maskControl) ? 1 : 0) | (flags.contains(.maskShift) ? 2 : 0)
            | (flags.contains(.maskAlternate) ? 4 : 0) | (flags.contains(.maskCommand) ? 8 : 0)
        for i in 0..<10 {
            if case .key(let m, let u) = reservedKey(for: i), m == mods, KeyNames.toMac[u].map(Int64.init) == code { return i }
        }
        return nil
    }

    @MainActor
    func run() {
        switch self {
        case .openApp(let b):
            if let u = AppInfo.url(for: b) { NSWorkspace.shared.openApplication(at: u, configuration: .init()) }
        case .openURL(let s):
            let u = s.hasPrefix("/") || s.hasPrefix("~") ? URL(fileURLWithPath: NSString(string: s).expandingTildeInPath) : URL(string: s)
            if let u { NSWorkspace.shared.open(u) }
        case .runShortcut(let n):
            guard !n.isEmpty else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["run", n]
            try? p.run()
        case .typeText(let t):
            Self.type(t)
        case .toggleAppColours:
            Engine.shared.settings.appColoursEnabled.toggle()
        case .lockScreen:
            // ⌃⌘Q is macOS's own Lock Screen shortcut.
            KeyNames.post(mods: 9, usage: 20)
        case .copyColour:
            Engine.shared.copyColourUnderPointer()
        case .focusTimer:
            Engine.shared.toggleFocus()
        }
    }

    /// Types `text` as keyboard input (in chunks, as macOS limits the length of one event).
    static func type(_ text: String) {
        let src = CGEventSource(stateID: .privateState)
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 16, units.count)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e.post(tap: .cgSessionEventTap)
            }
            i += 16
        }
    }
}

/// macOS functions, written to the mouse as their standard shortcuts (work without Flow Control).
/// A shortcut held on the button stays held, so e.g. holding "App switcher" keeps the switcher open.
enum MacFunctions {
    static let groups: [(String, [(String, ButtonAction)])] = [
        ("Windows & desktops", [
            ("Mission Control", .key(mods: 1, usage: 82)),            // ⌃↑
            ("App windows (App Exposé)", .key(mods: 1, usage: 81)),   // ⌃↓
            ("Previous desktop", .key(mods: 1, usage: 80)),           // ⌃←
            ("Next desktop", .key(mods: 1, usage: 79)),               // ⌃→
            ("Next window of app", .key(mods: 8, usage: 53)),         // ⌘`
            ("Full screen on/off", .key(mods: 9, usage: 9)),          // ⌃⌘F
            ("Minimise window", .key(mods: 8, usage: 16)),            // ⌘M
            ("Close window or tab", .key(mods: 8, usage: 26)),        // ⌘W
            ("New window", .key(mods: 8, usage: 17)),                 // ⌘N
        ]),
        ("Apps & Dock", [
            ("App switcher (hold to browse)", .key(mods: 8, usage: 43)),     // ⌘Tab
            ("App switcher, backwards", .key(mods: 10, usage: 43)),           // ⇧⌘Tab
            ("Show / hide Dock", .key(mods: 12, usage: 7)),                   // ⌥⌘D
            ("Spotlight", .key(mods: 8, usage: 44)),                          // ⌘Space
            ("Hide app", .key(mods: 8, usage: 11)),                           // ⌘H
            ("Hide other apps", .key(mods: 12, usage: 11)),                   // ⌥⌘H
            ("App settings", .key(mods: 8, usage: 54)),                       // ⌘,
            ("Quit app", .key(mods: 8, usage: 20)),                           // ⌘Q
            ("Force quit…", .key(mods: 12, usage: 41)),                       // ⌥⌘Esc
        ]),
        ("Tabs & browsing", [
            ("Next tab (⌃Tab)", .key(mods: 1, usage: 43)),            // ⌃Tab
            ("Previous tab (⌃⇧Tab)", .key(mods: 3, usage: 43)),       // ⌃⇧Tab
            ("New tab", .key(mods: 8, usage: 23)),                    // ⌘T
            ("Reopen closed tab", .key(mods: 10, usage: 23)),         // ⇧⌘T
            ("Go back", .key(mods: 8, usage: 47)),                    // ⌘[
            ("Go forward", .key(mods: 8, usage: 48)),                 // ⌘]
            ("Reload", .key(mods: 8, usage: 21)),                     // ⌘R
            ("Address bar", .key(mods: 8, usage: 15)),                // ⌘L
            ("Zoom in", .key(mods: 8, usage: 46)),                    // ⌘=
            ("Zoom out", .key(mods: 8, usage: 45)),                   // ⌘-
        ]),
        ("Editing", [
            ("Copy", .key(mods: 8, usage: 6)), ("Paste", .key(mods: 8, usage: 25)), ("Cut", .key(mods: 8, usage: 27)),
            ("Undo", .key(mods: 8, usage: 29)), ("Redo", .key(mods: 10, usage: 29)),
            ("Select all", .key(mods: 8, usage: 4)), ("Find", .key(mods: 8, usage: 9)), ("Save", .key(mods: 8, usage: 22)),
        ]),
        ("System", [
            ("Emoji & symbols", .key(mods: 9, usage: 44)),            // ⌃⌘Space
            ("Screenshot tool", .key(mods: 10, usage: 34)),           // ⇧⌘5
            ("Screenshot area", .key(mods: 10, usage: 33)),           // ⇧⌘4
            ("Screenshot whole screen", .key(mods: 10, usage: 32)),   // ⇧⌘3
            ("Lock screen", .key(mods: 9, usage: 20)),                // ⌃⌘Q
            ("Switch input language", .key(mods: 1, usage: 44)),      // ⌃Space
        ]),
    ]

    static let list: [(String, ButtonAction)] = groups.flatMap(\.1)

    static func name(for a: ButtonAction) -> String? { list.first { $0.1 == a }?.0 }
}
