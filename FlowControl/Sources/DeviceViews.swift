import AppKit
import SwiftUI

// MARK: - Shared

struct WriteBar: View {
    @EnvironmentObject var engine: Engine
    var title: String
    var action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let busy = engine.busy {
                ProgressView().controlSize(.small)
                Text(busy).foregroundStyle(.secondary)
            } else if let r = engine.lastResult {
                Image(systemName: r.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.ok ? .green : .orange)
                Text(r.message).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button(title, action: action)
                .buttonStyle(.borderedProminent)
                .disabled(engine.busy != nil || engine.link == nil)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
    }
}

// MARK: - Buttons

struct ButtonsView: View {
    @EnvironmentObject var engine: Engine
    @State private var selected = 3
    @State private var recording = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 24) {
                MouseDiagram(selected: $selected)
                    .frame(width: 310)
                Form {
                    Section("\(selected + 1) · \(ButtonAction.buttonNames[selected])") {
                        ActionEditor(action: $engine.settings.buttons[selected], buttonIndex: selected)
                    }
                    Section("All buttons") {
                        ForEach(0..<10, id: \.self) { i in
                            HStack {
                                Text("\(i + 1)").font(.caption.bold()).monospacedDigit()
                                    .frame(width: 20, height: 20)
                                    .background(Circle().fill(i == selected ? Color.accentColor : Color.secondary.opacity(0.2)))
                                Text(ButtonAction.buttonNames[i])
                                Spacer()
                                Text(engine.settings.buttonTitle(i))
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { selected = i }
                            .listRowBackground(i == selected ? Color.accentColor.opacity(0.15) : nil)
                        }
                        Button("Restore factory layout") { engine.settings.buttons = ButtonAction.factory }
                    }
                    Section {
                        Text("The mouse can't report its current mapping, so this shows what Flow Control last wrote" +
                             (engine.settings.buttonsWritten ? "." : " (factory layout until you write once)."))
                        Text("Pins 8–10 (thumb wheel and thumb-rest button) are matched from Amkette's template. If one doesn't do what its pin says after writing, tell me and I'll move it.")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .formStyle(.grouped)
            }
            .padding(.leading, 20)
            WriteBar(title: "Write to mouse") { engine.writeButtons() }
        }
        .navigationTitle("Buttons")
        .onAppear { engine.watchButtons(true) }
        .onDisappear { engine.watchButtons(false) }
        .onChange(of: engine.lastPressed) {
            // Pressing a side, thumb or DPI button selects it, so you can find and edit it quickly.
            if let i = engine.lastPressed, ![0, 1].contains(i) { selected = i }
        }
    }
}

/// Line drawing of the XS Flow Plus (traced from the product photo, 616 × 900 design space).
/// Each button is a clickable shape; the selected one fills with the accent colour.
struct MouseDiagram: View {
    @EnvironmentObject var engine: Engine
    @Binding var selected: Int
    static let design = CGSize(width: 616, height: 900)

    static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// Closed smooth curve through the points (Catmull-Rom).
    static func smooth(_ pts: [CGPoint]) -> Path {
        var p = Path()
        let n = pts.count
        p.move(to: pts[0])
        for i in 0..<n {
            let p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
            p.addCurve(to: p2,
                       control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                       control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
        p.closeSubpath()
        return p
    }

    static func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
    }

    static let body = smooth([pt(200, 45), pt(260, 22), pt(330, 16), pt(410, 20), pt(500, 38), pt(560, 80), pt(585, 180), pt(600, 330),
                              pt(612, 500), pt(606, 680), pt(575, 800), pt(500, 875), pt(380, 898), pt(240, 892), pt(120, 850), pt(40, 770),
                              pt(6, 660), pt(2, 540), pt(14, 440), pt(50, 378), pt(105, 350), pt(148, 318), pt(170, 240), pt(180, 120)])

    /// Button shapes, index = button id − 1.
    static let buttons: [Path] = [
        smooth([pt(215, 50), pt(300, 30), pt(334, 42), pt(336, 250), pt(336, 428), pt(364, 452), pt(364, 490), pt(270, 486),
                pt(192, 468), pt(180, 330), pt(186, 150)]),                                             // 1 left
        smooth([pt(416, 40), pt(500, 46), pt(556, 92), pt(578, 220), pt(590, 380), pt(582, 458), pt(520, 488), pt(380, 496),
                pt(380, 452), pt(410, 430), pt(412, 250)]),                                             // 2 right
        rr(347, 112, 52, 126, 14),                                                                      // 3 wheel
        rr(146, 316, 34, 56, 9),                                                                        // 4 forward
        rr(148, 488, 38, 118, 14),                                                                      // 5 back
        rr(350, 270, 46, 60, 8),                                                                        // 6 mode (⇅)
        rr(350, 338, 46, 60, 8),                                                                        // 7 DPI
        rr(146, 378, 36, 51, 6),                                                                        // 8 thumb wheel
        rr(146, 431, 36, 51, 6),                                                                        // 9 thumb wheel
        rr(14, 392, 66, 78, 12),                                                                        // 10 thumb rest
    ]

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width / Self.design.width, g.size.height / Self.design.height)
            let t = CGAffineTransform(scaleX: k, y: k)
            let line = Color.secondary.opacity(0.55)
            ZStack(alignment: .topLeading) {
                Self.body.applying(t).fill(Color.secondary.opacity(0.10))
                Self.body.applying(t).stroke(line, lineWidth: 1)
                // Centre channel and split line.
                Self.rr(338, 24, 74, 414, 16).applying(t).stroke(line.opacity(0.6), lineWidth: 1)
                Path { p in p.move(to: Self.pt(372, 440)); p.addLine(to: Self.pt(372, 496)) }.applying(t).stroke(line, lineWidth: 1)
                // Thumb-rest ribs.
                Path { p in
                    for i in 0..<3 { p.move(to: Self.pt(18, 520 + CGFloat(i) * 26)); p.addLine(to: Self.pt(84, 498 + CGFloat(i) * 26)) }
                }.applying(t).stroke(line.opacity(0.5), lineWidth: 1)
                // Light strip beside the thumb wheel, in the colour the mouse shows now.
                Path { p in
                    p.move(to: Self.pt(190, 322)); p.addLine(to: Self.pt(192, 560))
                    p.addQuadCurve(to: Self.pt(170, 628), control: Self.pt(194, 612))
                }.applying(t).stroke(Color(hex: engine.shownColour ?? "#8a8a8a"),
                                     style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                ForEach(0..<10, id: \.self) { i in
                    let shape = Self.buttons[i].applying(t)
                    let down = engine.pressed.contains(i)
                    shape.fill(down ? Color.green : (selected == i ? Color.accentColor : Color.secondary.opacity(0.22)))
                        .overlay(shape.stroke(down ? Color.green : (selected == i ? Color.accentColor : line), lineWidth: down ? 2 : 1))
                        .shadow(color: down ? Color.green.opacity(0.9) : .clear, radius: down ? 10 : 0)
                        .animation(.easeOut(duration: 0.12), value: down)
                        .contentShape(shape)
                        .onTapGesture { selected = i }
                        .help("\(i + 1) · \(ButtonAction.buttonNames[i])")
                }
                // Markings like the real mouse.
                label("⇅", 373, 300, k); label("DPI", 373, 368, k, size: 8)
                label("1", 214, 520, k, size: 8); label("2", 214, 548, k, size: 8); label("3", 214, 576, k, size: 8)
                Image(systemName: "wifi").font(.system(size: 7)).foregroundStyle(.secondary)
                    .position(x: 214 * k, y: 604 * k).allowsHitTesting(false)
                Image(systemName: "macwindow").font(.system(size: 9)).foregroundStyle(.secondary)
                    .position(x: 47 * k, y: 431 * k).allowsHitTesting(false)
            }
            .frame(width: Self.design.width * k, height: Self.design.height * k)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 440)
        .padding(.top, 24)
    }

    func label(_ s: String, _ x: CGFloat, _ y: CGFloat, _ k: CGFloat, size: CGFloat = 11) -> some View {
        Text(s).font(.system(size: size, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            .position(x: x * k, y: y * k).allowsHitTesting(false)
    }
}

/// Category + detail picker for one button.
struct ActionEditor: View {
    @EnvironmentObject var engine: Engine
    @Binding var action: ButtonAction
    var buttonIndex: Int

    enum Category: String, CaseIterable, Identifiable {
        case mouse = "Mouse", shortcut = "Keyboard shortcut", macos = "macOS", flow = "Flow Control action"
        case media = "Media", dpi = "DPI", macro = "Macro", fire = "Rapid fire", special = "Mouse function"
        var id: String { rawValue }
    }

    var category: Category {
        if engine.settings.softAction(buttonIndex) != nil { return .flow }
        if action == .special(6) || action == .special(7) { return .mouse }
        if case .macro(let id, _, _) = action, Macro.isBuiltIn(id) { return .mouse }
        return switch action {
        case .mouse: .mouse
        case .key: MacFunctions.name(for: action) != nil ? .macos : .shortcut
        case .media: .media
        case .dpi, .dpiLock: .dpi
        case .macro: .macro
        case .fire: .fire
        case .special: .special
        }
    }

    var body: some View {
        Picker("Action", selection: Binding(get: { category }, set: { setCategory($0) })) {
            ForEach(Category.allCases) { Text($0.rawValue).tag($0) }
        }
        if category == .flow {
            FlowActionEditor(action: Binding(
                get: { engine.settings.softActions[String(buttonIndex)] ?? .toggleAppColours },
                set: { engine.settings.softActions[String(buttonIndex)] = $0 }), buttonIndex: buttonIndex)
        } else if category == .macos {
            Picker("Function", selection: $action) {
                ForEach(MacFunctions.groups, id: \.0) { g in
                    Section(g.0) { ForEach(g.1, id: \.0) { n, a in Text(n).tag(a) } }
                }
            }
            Text("Saved on the mouse as \(action.title(macros: [])), so it works even when Flow Control isn't running. Holding the button holds the shortcut. To open a particular app, use Flow Control action → Open app.")
                .font(.caption).foregroundStyle(.secondary)
        } else if category == .mouse {
            mousePicker
            if case .macro = action {
                Text("Stored on the mouse as a small macro, so it works even when Flow Control isn't running.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
        switch action {
        case .mouse:
            mousePicker
        case .key(let mods, let usage):
            ShortcutRecorder(mods: mods, usage: usage) { m, u in action = .key(mods: m, usage: u) }
            Menu("Common shortcuts") {
                ForEach(ButtonAction.presets, id: \.0) { p in Button(p.0) { action = p.1 } }
            }
        case .media:
            Picker("Key", selection: $action) {
                ForEach(ButtonAction.mediaNames.keys.sorted(), id: \.self) { Text(ButtonAction.mediaNames[$0]!).tag(ButtonAction.media($0)) }
            }
        case .dpi, .dpiLock:
            Picker("DPI action", selection: $action) {
                Text("DPI cycle").tag(ButtonAction.dpi(1))
                Text("DPI up").tag(ButtonAction.dpi(2))
                Text("DPI down").tag(ButtonAction.dpi(3))
                ForEach(1...11, id: \.self) { n in Text("Hold for \(100 + 100 * n) DPI (sniper)").tag(ButtonAction.dpiLock(UInt8(n))) }
            }
        case .macro(let id, let mode, let rep):
            if engine.settings.macros.isEmpty {
                Text("Create a macro in the Macros section first.").foregroundStyle(.secondary)
            } else {
                Picker("Macro", selection: Binding(get: { id }, set: { action = .macro(id: $0, mode: mode, repeat: rep) })) {
                    ForEach(engine.settings.macros) { Text($0.name).tag($0.id) }
                }
                Picker("Runs", selection: Binding(get: { mode }, set: { action = .macro(id: id, mode: $0, repeat: rep) })) {
                    ForEach(MacroMode.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                if mode == .times {
                    Stepper("Repeat \(rep) times", value: Binding(get: { Int(rep) }, set: { action = .macro(id: id, mode: mode, repeat: UInt8($0)) }), in: 1...255)
                }
            }
        case .fire(let interval, let count):
            Stepper("Interval \(interval)", value: Binding(get: { Int(interval) }, set: { action = .fire(interval: UInt8($0), count: count) }), in: 5...255, step: 5)
            Stepper(count == 0 ? "Fire while held" : "Fire \(count) times", value: Binding(get: { Int(count) }, set: { action = .fire(interval: interval, count: UInt8($0)) }), in: 0...20)
        case .special:
            Picker("Function", selection: $action) {
                ForEach([0, 1, 4, 6, 7, 8] as [UInt8], id: \.self) { Text(ButtonAction.specialNames[$0]!).tag(ButtonAction.special($0)) }
            }
            if action == .special(0) {
                Text("This button will do nothing.").font(.caption).foregroundStyle(.orange)
            }
            Text("These are built into the mouse. For more, use macOS or Flow Control action.")
                .font(.caption).foregroundStyle(.secondary)
        }
        }
        if buttonIndex == 5 && action != .special(1) {
            Text("This button normally switches between the receiver and Bluetooth 1–3.").font(.caption).foregroundStyle(.orange)
        }
        if buttonIndex == 0 && !action.isLeftClick {
            Text("Keep Left click on another button, or the mouse can't click.").font(.caption).foregroundStyle(.orange)
        }
    }

    var mousePicker: some View {
        Picker("Button", selection: $action) {
            Section("Clicks") {
                ForEach([1, 2, 4] as [UInt8], id: \.self) { Text(ButtonAction.mouseNames[$0]!).tag(ButtonAction.mouse($0)) }
                Text("Double click").tag(ButtonAction.macro(id: Macro.doubleClickID, mode: .times, repeat: 1))
                Text("Triple click").tag(ButtonAction.macro(id: Macro.tripleClickID, mode: .times, repeat: 1))
            }
            Section("Navigation") {
                ForEach([8, 16] as [UInt8], id: \.self) { Text(ButtonAction.mouseNames[$0]!).tag(ButtonAction.mouse($0)) }
            }
            Section("Scrolling") {
                ForEach([32, 64] as [UInt8], id: \.self) { Text(ButtonAction.mouseNames[$0]!).tag(ButtonAction.mouse($0)) }
                Text("Scroll left").tag(ButtonAction.special(6))
                Text("Scroll right").tag(ButtonAction.special(7))
            }
        }
    }

    func setCategory(_ c: Category) {
        switch c {
        case .mouse: action = .mouse(1)
        case .shortcut: action = .key(mods: 8, usage: 6)          // ⌘C
        case .media: action = .media(0xCD)
        case .dpi: action = .dpi(1)
        case .macro: action = .macro(id: engine.settings.macros.first?.id ?? UUID(), mode: .times, repeat: 1)
        case .fire: action = .fire(interval: 50, count: 3)
        case .special: action = .special(8)
        case .macos: action = MacFunctions.list[0].1
        case .flow:
            if engine.settings.softActions[String(buttonIndex)] == nil {
                engine.settings.softActions[String(buttonIndex)] = .openApp(bundle: "com.apple.finder")
            }
            action = SoftAction.reservedKey(for: buttonIndex)
        }
    }
}

/// Settings for a Flow Control action (Buttons screen).
struct FlowActionEditor: View {
    @EnvironmentObject var engine: Engine
    @Binding var action: SoftAction
    var buttonIndex: Int
    @State private var shortcuts: [String] = []

    var body: some View {
        Picker("Does", selection: Binding(get: { action.kind }, set: { action = .make($0) })) {
            ForEach(SoftAction.Kind.allCases) { Text($0.rawValue).tag($0) }
        }
        switch action {
        case .openApp(let b):
            HStack {
                Image(nsImage: AppInfo.icon(for: b)).resizable().frame(width: 22, height: 22)
                Text(AppInfo.name(for: b))
                Spacer()
                Button("Choose app…") { chooseApp() }
            }
        case .openURL(let u):
            TextField("Website or file", text: Binding(get: { u }, set: { action = .openURL($0) }), prompt: Text("https://… or /path/to/file"))
        case .runShortcut(let n):
            HStack {
                TextField("Shortcut name", text: Binding(get: { n }, set: { action = .runShortcut($0) }), prompt: Text("Name in the Shortcuts app"))
                Menu("Pick") {
                    if shortcuts.isEmpty { Text("No shortcuts found") }
                    ForEach(shortcuts, id: \.self) { s in Button(s) { action = .runShortcut(s) } }
                }
                .fixedSize()
            }
            .task { shortcuts = await Self.listShortcuts() }
        case .typeText(let t):
            TextField("Text", text: Binding(get: { t }, set: { action = .typeText($0) }), prompt: Text("Typed wherever the cursor is"), axis: .vertical)
                .lineLimit(1...4)
        case .toggleAppColours, .lockScreen, .focusTimer:
            EmptyView()
        case .copyColour:
            Text("Copies the hex code of the colour under the pointer and shows it on the mouse. Needs Screen Recording permission (Premium → Figma).")
                .font(.caption).foregroundStyle(.secondary)
        }
        HStack {
            Button("Try it") { action.run() }
            Spacer()
        }
        Text("Needs Flow Control running (it catches the key the button sends: \(SoftAction.reservedKey(for: buttonIndex).title(macros: []))). Press Write to mouse once after choosing this; after that, changing what it does takes effect straight away.")
            .font(.caption).foregroundStyle(.secondary)
        if !engine.hasAccessibility {
            Label("Needs Accessibility permission (see Scrolling).", systemImage: "lock").font(.caption).foregroundStyle(.orange)
        }
    }

    func chooseApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        if p.runModal() == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier { action = .openApp(bundle: id) }
    }

    static func listShortcuts() async -> [String] {
        await Task.detached {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            p.arguments = ["list"]
            p.standardOutput = pipe
            guard (try? p.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).filter { !$0.isEmpty }.sorted()
        }.value
    }
}

/// Click "Record", then press a shortcut (e.g. ⌘⇧4).
struct ShortcutRecorder: View {
    var mods: UInt8
    var usage: UInt8
    var onChange: (UInt8, UInt8) -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack {
            Text("Shortcut")
            Spacer()
            Text(recording ? "Press keys…" : KeyNames.combo(mods: mods, usage: usage))
                .font(.system(.body, design: .rounded)).padding(.horizontal, 10).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(recording ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12)))
            Button(recording ? "Cancel" : "Record") { recording ? stop() : start() }
        }
        .onDisappear { stop() }
    }

    func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { e in
            guard let u = KeyNames.fromMac[e.keyCode] else { return nil }
            var m: UInt8 = 0
            if e.modifierFlags.contains(.control) { m |= 1 }
            if e.modifierFlags.contains(.shift) { m |= 2 }
            if e.modifierFlags.contains(.option) { m |= 4 }
            if e.modifierFlags.contains(.command) { m |= 8 }
            onChange(m, u)
            stop()
            return nil
        }
    }

    func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Macros

struct MacrosView: View {
    @EnvironmentObject var engine: Engine
    @State private var selection: UUID?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach($engine.settings.macros) { $m in
                        TextField("Name", text: $m.name).tag(m.id)
                    }
                }
                .frame(maxHeight: .infinity)
                Divider()
                HStack(spacing: 12) {
                    Button { addMacro() } label: { Label("New macro", systemImage: "plus") }
                    Spacer()
                    Button { deleteSelected() } label: { Image(systemName: "trash") }.disabled(selection == nil)
                }
                .buttonStyle(.borderless).padding(10)
            }
            .frame(width: 220)
            Divider()

            if let idx = engine.settings.macros.firstIndex(where: { $0.id == selection }) {
                MacroEditor(macro: $engine.settings.macros[idx])
            } else {
                ContentUnavailableView("No macro selected", systemImage: "keyboard",
                                       description: Text("Add a macro, record keystrokes, then assign it to a button in Buttons."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Macros")
        .onAppear { if selection == nil { selection = engine.settings.macros.first?.id } }
    }

    func addMacro() {
        let m = Macro(name: "Macro \(engine.settings.macros.count + 1)")
        engine.settings.macros.append(m)
        selection = m.id
    }

    func deleteSelected() {
        guard let id = selection else { return }
        engine.settings.macros.removeAll { $0.id == id }
        for i in engine.settings.buttons.indices {
            if case .macro(let mid, _, _) = engine.settings.buttons[i], mid == id { engine.settings.buttons[i] = ButtonAction.factory[i] }
        }
        selection = engine.settings.macros.first?.id
    }
}

struct MacroEditor: View {
    @EnvironmentObject var engine: Engine
    @Binding var macro: Macro
    @State private var recording = false
    @State private var monitor: Any?
    @State private var lastTime: Date?
    @State private var recordDelays = true
    @State private var selected: MacroEvent.ID?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(recording ? "Stop recording" : "Record keystrokes") { recording ? stop() : start() }
                    .buttonStyle(.borderedProminent).tint(recording ? .red : .accentColor)
                Toggle("Record delays", isOn: $recordDelays)
                Spacer()
                Menu("Insert") {
                    Button("Left click") { insertClick(240) }
                    Button("Right click") { insertClick(241) }
                    Button("Middle click") { insertClick(242) }
                    Divider()
                    Button("Delay") { insert(MacroEvent(kind: .delay, code: 0, delayMs: 100)) }
                    Divider()
                    Button("Cursor left") { insert(MacroEvent(kind: .moveX, code: -20, delayMs: 0)) }
                    Button("Cursor right") { insert(MacroEvent(kind: .moveX, code: 20, delayMs: 0)) }
                    Button("Cursor up") { insert(MacroEvent(kind: .moveY, code: -20, delayMs: 0)) }
                    Button("Cursor down") { insert(MacroEvent(kind: .moveY, code: 20, delayMs: 0)) }
                }
                .fixedSize()
                Button { move(-1) } label: { Image(systemName: "arrow.up") }.disabled(selected == nil).help("Move step up")
                Button { move(1) } label: { Image(systemName: "arrow.down") }.disabled(selected == nil).help("Move step down")
                Button { macro.events.removeAll { $0.id == selected }; selected = nil } label: { Image(systemName: "trash") }
                    .disabled(selected == nil).help("Delete step")
                Button("Clear") { macro.events.removeAll(); selected = nil }
            }
            .padding(12)
            if recording {
                Text("Type in this window. Keys go into the macro, not to apps.").font(.caption).foregroundStyle(.secondary)
            }
            Table($macro.events, selection: $selected) {
                TableColumn("Step") { $e in Label(title(e), systemImage: icon(e)) }
                    .width(120)
                TableColumn("Key / amount") { $e in
                    switch e.kind {
                    case .down, .up: Text(KeyNames.name(e.code))
                    case .delay: Text("—").foregroundStyle(.secondary)
                    case .moveX, .moveY:
                        HStack {
                            TextField("", value: $e.code, format: .number).frame(width: 60)
                            Text(e.kind == .moveX ? (e.code < 0 ? "left" : "right") : (e.code < 0 ? "up" : "down")).foregroundStyle(.secondary)
                        }
                    }
                }
                TableColumn("Then wait (ms)") { $e in
                    if e.kind == .moveX || e.kind == .moveY {
                        Text("—").foregroundStyle(.secondary)
                    } else {
                        TextField("", value: $e.delayMs, format: .number).frame(width: 70)
                    }
                }
                .width(120)
            }
            HStack {
                Text("\(macro.encoded().count / 3) steps on the mouse · max 125")
                    .font(.caption).foregroundStyle(macro.encoded().count > 375 ? .red : .secondary)
                Spacer()
                Text("Cursor moves are −127…127. Assign the macro in Buttons, then “Write to mouse”.").font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
        }
        .onDisappear { stop() }
    }

    func title(_ e: MacroEvent) -> String {
        switch e.kind {
        case .down: "Press"
        case .up: "Release"
        case .delay: "Delay"
        case .moveX, .moveY: "Move cursor"
        }
    }

    func icon(_ e: MacroEvent) -> String {
        switch e.kind {
        case .down: "arrow.down"
        case .up: "arrow.up"
        case .delay: "clock"
        case .moveX: "arrow.left.and.right"
        case .moveY: "arrow.up.and.down"
        }
    }

    /// Inserts after the selected step, or at the end.
    func insert(_ e: MacroEvent) {
        if let i = macro.events.firstIndex(where: { $0.id == selected }) { macro.events.insert(e, at: i + 1) } else { macro.events.append(e) }
        selected = e.id
    }

    func insertClick(_ code: Int) {
        insert(MacroEvent(kind: .down, code: code, delayMs: 50))
        insert(MacroEvent(kind: .up, code: code, delayMs: 50))
    }

    func move(_ by: Int) {
        guard let i = macro.events.firstIndex(where: { $0.id == selected }) else { return }
        let j = i + by
        guard macro.events.indices.contains(j) else { return }
        macro.events.swapAt(i, j)
    }

    func start() {
        recording = true
        lastTime = nil
        var held = Set<Int>()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { e in
            var code: Int?
            var kind: MacroEvent.Kind = .down
            switch e.type {
            case .keyDown:
                guard !e.isARepeat, let u = KeyNames.fromMac[e.keyCode] else { return nil }
                code = Int(u); kind = .down
            case .keyUp:
                guard let u = KeyNames.fromMac[e.keyCode] else { return nil }
                code = Int(u); kind = .up
            case .flagsChanged:
                guard let m = KeyNames.modifierFromMac[e.keyCode] else { return nil }
                code = m
                kind = held.contains(m) ? .up : .down
                if kind == .down { held.insert(m) } else { held.remove(m) }
            default: return e
            }
            guard let code else { return nil }
            let now = Date()
            if let last = lastTime, recordDelays, !macro.events.isEmpty {
                macro.events[macro.events.count - 1].delayMs = min(Int(now.timeIntervalSince(last) * 1000), 4095)
            }
            lastTime = now
            macro.events.append(MacroEvent(kind: kind, code: code, delayMs: recordDelays ? 0 : 30))
            return nil
        }
    }

    func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

// MARK: - Performance

struct PerformanceView: View {
    @EnvironmentObject var engine: Engine
    @State private var confirmReset = false

    var step: Int { engine.status?.dpiStep ?? 100 }
    var maxDPI: Int { engine.status?.maxDPI ?? 6400 }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                if let s = engine.status {
                    Section("Mouse") {
                        LabeledContent("Battery", value: "\(s.battery)%" + (s.charging ? " · charging" : s.full ? " · full" : ""))
                        LabeledContent("Sensor", value: "\(s.sensorName) · up to \(s.maxDPI) DPI")
                        LabeledContent("Active DPI level", value: "\(s.dpiLevel + 1)")
                        LabeledContent("Polling rate", value: Performance.rates.first { $0.0 == s.pollingRate }?.1 ?? "?")
                    }
                }
                Section {
                    Stepper("\(engine.settings.performance.dpiLevels.count) levels", value: Binding(
                        get: { engine.settings.performance.dpiLevels.count },
                        set: { n in
                            var l = engine.settings.performance.dpiLevels
                            while l.count < n { l.append(min((l.last ?? 800) * 2, maxDPI)) }
                            while l.count > n { l.removeLast() }
                            engine.settings.performance.dpiLevels = l
                            engine.settings.performance.dpiCurrent = min(engine.settings.performance.dpiCurrent, n - 1)
                        }), in: 1...7)
                    ForEach(engine.settings.performance.dpiLevels.indices, id: \.self) { i in
                        HStack {
                            Button {
                                engine.settings.performance.dpiCurrent = i
                            } label: {
                                Image(systemName: engine.settings.performance.dpiCurrent == i ? "largecircle.fill.circle" : "circle")
                            }.buttonStyle(.borderless).help("Make this the active level")
                            ColorPicker("", selection: hexBinding($engine.settings.dpiColours[i]), supportsOpacity: false)
                                .labelsHidden().help("Light colour for this level (used when the light follows the DPI level)")
                            Text("Level \(i + 1)").frame(width: 60, alignment: .leading)
                            Slider(value: Binding(
                                get: { Double(engine.settings.performance.dpiLevels[i]) },
                                set: { engine.settings.performance.dpiLevels[i] = Int($0) / step * step }),
                                   in: Double(step * 2)...Double(maxDPI), step: Double(step))
                            Text("\(engine.settings.performance.dpiLevels[i])").monospacedDigit().frame(width: 50, alignment: .trailing)
                        }
                    }
                } header: { Text("DPI levels") } footer: { Text("The DPI button cycles through these. ◉ marks the level used after writing. Each level's colour is what the light shows in Steady (also editable in Mouse lighting).") }

                Section("Tracking") {
                    Picker("Polling rate", selection: $engine.settings.performance.pollingRate) {
                        ForEach(Performance.rates.filter { Performance.rank($0.0) <= Performance.rank(engine.status?.maxRate ?? 1) }, id: \.0) {
                            Text($0.1).tag($0.0)
                        }
                    }
                    Picker("Lift-off distance", selection: $engine.settings.performance.liftOff) {
                        Text("1 mm").tag(UInt8(1)); Text("2 mm").tag(UInt8(2))
                    }.pickerStyle(.segmented)
                    Toggle("Angle snap (straightens lines)", isOn: $engine.settings.performance.angleSnap)
                    Toggle("Motion sync", isOn: $engine.settings.performance.motionSync)
                    Toggle("Ripple control (smooths jitter, adds lag)", isOn: $engine.settings.performance.rippleControl)
                }
                Section("Power") {
                    Stepper("Sleep after \(engine.settings.performance.sleepMinutes) min", value: $engine.settings.performance.sleepMinutes, in: 1...15)
                    Toggle("Wake on movement", isOn: $engine.settings.performance.wakeOnMove)
                }
                Section {
                    Button("Reset mouse to factory settings…", role: .destructive) { confirmReset = true }
                } footer: {
                    Text("The mouse can't report these settings, so this page shows what Flow Control last wrote.")
                }
            }
            .formStyle(.grouped)
            WriteBar(title: "Write to mouse") { engine.writePerformance() }
        }
        .navigationTitle("Performance")
        .onAppear { engine.readStatus() }
        .confirmationDialog("Reset the mouse to factory settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { engine.factoryReset() }
        } message: {
            Text("Clears button mappings, macros, DPI levels and lighting on the mouse. This can't be undone.")
        }
    }
}
