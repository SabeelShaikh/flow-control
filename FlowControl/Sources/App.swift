import AppKit
import Combine
import SwiftUI

@main
enum Entry {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let first = args.first, !first.hasPrefix("-") {
            CLI.run(args)          // e.g. `FlowControl colour #ff0000`
        } else {
            // Single instance: if Flow Control is already running, bring it forward and quit this copy.
            let me = ProcessInfo.processInfo.processIdentifier
            var others = NSRunningApplication.runningApplications(withBundleIdentifier: "com.local.flowcontrol")
                .filter { $0.processIdentifier != me }
            // The background copy starting while a hand-opened copy hands over to it (first open):
            // give that copy a moment to exit instead of quitting.
            if args.contains("--background"), !others.isEmpty {
                // (Checked by process id: NSRunningApplication doesn't update before the app's run loop starts.)
                func alive(_ a: NSRunningApplication) -> Bool { kill(a.processIdentifier, 0) == 0 }
                for _ in 0..<30 where others.contains(where: alive) { usleep(100_000) }
                others.removeAll { !alive($0) }
            }
            if !others.isEmpty {
                // Opened by hand while it's already running in the background: show its window.
                if !args.contains("--background") {
                    DistributedNotificationCenter.default().postNotificationName(RemoteCommand.name, object: "show", userInfo: nil, deliverImmediately: true)
                }
                exit(0)
            }
            // Opened by hand while not running: start the background copy (launchd keeps that one
            // running and restarts it) and have it open its window, rather than running a second kind of copy.
            if !args.contains("--background") {
                if Background.isTranslocated {
                    // Opened from Downloads / the zip: ask to move it first, so it can start at login.
                    _ = NSApplication.shared
                    let a = NSAlert()
                    a.messageText = "Move Flow Control to Applications"
                    a.informativeText = "Drag Flow Control into your Applications folder, then open it from there. It needs to live there to start at login and keep running in the background."
                    a.addButton(withTitle: "Show in Finder")
                    a.addButton(withTitle: "Cancel")
                    NSApp.activate(ignoringOtherApps: true)
                    if a.runModal() == .alertFirstButtonReturn {
                        NSWorkspace.shared.open(FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
                    }
                    exit(0)
                }
                if Background.start(showWindow: true) { exit(0) }
            }
            FlowControlApp.main()
        }
    }
}

struct FlowControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var engine = Engine.shared

    // No Dock icon (LSUIElement) and, unless you turn it on (General), no menu bar icon: Flow Control
    // runs in the background. The window and the menu bar icon are AppKit (AppDelegate), so nothing
    // needs a SwiftUI scene on screen.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    private var window: NSWindow?
    private var statusMenu: StatusMenu?
    private var menuWatch: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        Self.shared = self
        MainActor.assumeIsolated {
            Engine.shared.start()
            let sm = StatusMenu()
            statusMenu = sm
            menuWatch = Engine.shared.$settings.map(\.showMenuBarIcon).removeDuplicates()
                .sink { on in MainActor.assumeIsolated { sm.setVisible(on) } }
            // Launched at login: run in the background without opening the window.
            if !CommandLine.arguments.contains("--background") || Background.takeShowRequest() { showMainWindow() }
        }
    }

    @MainActor
    func showMainWindow() {
        if window == nil {
            let host = NSHostingController(rootView: MainView().environmentObject(Engine.shared).frame(minWidth: 940, minHeight: 760))
            host.sceneBridgingOptions = .all          // toolbar and title, as in a SwiftUI window
            let w = NSWindow(contentViewController: host)
            w.title = "Flow Control"
            w.identifier = NSUserInterfaceItemIdentifier("main")
            w.styleMask.insert(.fullSizeContentView)
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 1000, height: 800))
            w.center()
            w.setFrameAutosaveName("FlowControlMain")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Set by the menu bar's Quit, the one way to really quit from inside the app.
    static var reallyQuit = false

    /// Everything Flow Control does (app colours, button and wheel changes, Premium, alerts) needs it
    /// running, so ⌘Q (or Quit in the app menu) only closes the window and it keeps going in the menu
    /// bar. Logging out, shutting down and scripted quits (Apple events) still quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.reallyQuit { return .terminateNow }
        if let ev = NSAppleEventManager.shared().currentAppleEvent {
            // Logging out, restarting or shutting down: quit normally.
            if ev.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil { return .terminateNow }
            // Any other quit (Activity Monitor, a script): exit as a failure so launchd starts
            // Flow Control again a few seconds later. Done after replying, so the sender isn't left waiting.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Engine.shared.note("quit from outside: restarting"); Engine.shared.shutdown() }
                exit(1)
            }
            return .terminateCancel
        }
        NSApp.windows.filter { $0.identifier?.rawValue == "main" }.forEach { $0.close() }
        MainActor.assumeIsolated { Engine.shared.note("⌘Q: window closed, Flow Control keeps running in the background") }
        return .terminateCancel
    }
    func applicationWillTerminate(_ n: Notification) {
        MainActor.assumeIsolated { Engine.shared.shutdown() }
    }
    // Opening the app (Finder, Spotlight, Launchpad, the Desktop shortcut) while it runs shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { showMainWindow() }
        return true
    }
}

/// The optional menu bar icon (General → Show a mouse icon in the menu bar). Plain AppKit, built
/// fresh each time it opens, so it costs nothing while hidden.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private var item: NSStatusItem?

    func setVisible(_ on: Bool) {
        if on, item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            i.button?.image = NSImage(systemSymbolName: "computermouse.fill", accessibilityDescription: "Flow Control")
            let m = NSMenu(); m.delegate = self; i.menu = m
            item = i
        } else if !on, let i = item {
            NSStatusBar.system.removeStatusItem(i); item = nil
        }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let e = Engine.shared
        func info(_ t: String) { let x = NSMenuItem(title: t, action: nil, keyEquivalent: ""); x.isEnabled = false; m.addItem(x) }
        func action(_ t: String, _ f: @escaping () -> Void) { m.addItem(ClosureMenuItem(title: t, run: f)) }
        info(e.link.map { "Connected via \($0.rawValue)" } ?? "Mouse not connected")
        if let c = e.shownColour { info("Showing \(e.shownReason) (\(c))") }
        if e.settings.premium.enabled {
            m.addItem(.separator())
            if !e.claudeWorking.isEmpty { info("Claude is working") }
            if let r = e.focusRun {
                info("Focus timer: \(FocusClock.text(r))")
                action(r.pausedLeft != nil ? "Resume focus timer" : "Pause focus timer") { e.pauseFocus() }
                action("Stop focus timer") { e.stopFocus() }
            } else {
                action("Start focus timer (\(e.settings.premium.focus.focusMinutes) min)") { e.startFocus() }
            }
            action("Copy colour under pointer") { e.copyColourUnderPointer() }
        }
        m.addItem(.separator())
        action("Open Flow Control…") { AppDelegate.shared?.showMainWindow() }
        action("Hide this icon") { e.settings.showMenuBarIcon = false }
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

enum CLI {
    static func run(_ args: [String]) {
        if args[0] == "notify" { ClaudeSignal.send(args.count > 1 ? args[1] : "") }
        if ["focus", "copy-colour", "copy-color", "figma-tool", "show"].contains(args[0]) { RemoteCommand.send(args) }
        let m = MouseDevice()
        var ok = false
        switch args[0] {
        case "colour", "color":
            if args.count > 1, let c = RGB(hex: args[1]) { ok = m.setColour(c) }
        case "effect":
            if args.count > 1, let n = UInt8(args[1]), let e = LightEffect(rawValue: n) {
                ok = m.setLighting(e, brightness: 4, speed: args.count > 2 ? Int(args[2]) ?? 2 : 2)
            }
        case "power":
            // power MINUTES WAKE(0/1) LIGHTFLAG(0/1): opcode 7, for testing what the flags do
            if args.count > 3, let mins = UInt8(args[1]), (1...15).contains(mins), let w = UInt8(args[2]), let l = UInt8(args[3]), w <= 1 {
                ok = m.send([7, m.nextSeq(), 1, mins, w, l])
            }
        default:
            print("usage: FlowControl colour #RRGGBB | effect 0-7 [speed] | power MIN WAKE LIGHT | focus start|stop|toggle|pause|skip | copy-colour | figma-tool NAME")
            exit(2)
        }
        print(ok ? "ok" : "failed")
        exit(ok ? 0 : 1)
    }
}

/// The background copy, run by launchd (LaunchAgent com.local.flowcontrol, installed by build.sh).
enum Background {
    static let label = "com.local.flowcontrol"
    static let showFlag = AppSettings.directory.appendingPathComponent(".show-window")

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    /// True when macOS is running the app from a temporary, read-only copy (opened straight from
    /// Downloads or a zip), where it can't set itself up to start at login.
    static var isTranslocated: Bool { Bundle.main.bundlePath.contains("/AppTranslocation/") }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Writes the LaunchAgent for this copy of the app (start at login, restart if it stops) and loads it.
    /// Does nothing when it's already set up for this copy.
    static func install() {
        guard let exe = Bundle.main.executablePath, !isTranslocated else { return }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exe, "--background"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ProcessType": "Interactive",
        ]
        if let old = NSDictionary(contentsOf: plistURL) as? [String: Any],
           (old["ProgramArguments"] as? [String]) == [exe, "--background"] {
            if launchctl(["print", "gui/\(getuid())/\(label)"]) != 0 { launchctl(["bootstrap", "gui/\(getuid())", plistURL.path]) }
            return
        }
        try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
              (try? data.write(to: plistURL, options: .atomic)) != nil else { return }
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        launchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
    }

    /// Starts the background copy (setting it up first if needed). Returns false if it couldn't.
    static func start(showWindow: Bool) -> Bool {
        install()
        if showWindow { try? FileManager.default.createDirectory(at: AppSettings.directory, withIntermediateDirectories: true)
                        FileManager.default.createFile(atPath: showFlag.path, contents: Data()) }
        // Starts it if it isn't running (a fresh setup may already be starting it).
        launchctl(["kickstart", "gui/\(getuid())/\(label)"])
        let ok = launchctl(["print", "gui/\(getuid())/\(label)"]) == 0
        if !ok { try? FileManager.default.removeItem(at: showFlag) }
        return ok
    }

    /// True once if a hand-opened copy asked the background copy to show its window.
    static func takeShowRequest() -> Bool {
        guard FileManager.default.fileExists(atPath: showFlag.path) else { return false }
        try? FileManager.default.removeItem(at: showFlag)
        return true
    }
}

extension Notification.Name { static let openMainWindow = Notification.Name("FlowControl.openMainWindow") }
