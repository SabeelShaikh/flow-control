import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum Pane: String, CaseIterable, Identifiable {
    case lighting = "Mouse lighting", appColours = "App colours"
    case appFeatures = "App features", smartLighting = "Smart app lighting"
    case premium = "Premium", claudePro = "Claude", figmaPro = "Figma", focus = "Focus timer"
    case buttons = "Buttons", scrolling = "Scrolling", macros = "Macros", performance = "Performance", profiles = "Profiles", log = "Activity"
    case general = "General"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .lighting: "lightbulb"
        case .appColours: "square.grid.2x2"
        case .appFeatures: "slider.horizontal.3"
        case .smartLighting: "sparkles"
        case .premium: "crown"
        case .claudePro: "sparkle"
        case .figmaPro: "pencil.and.outline"
        case .focus: "timer"
        case .buttons: "computermouse"
        case .scrolling: "arrow.up.and.down.and.arrow.left.and.right"
        case .macros: "keyboard"
        case .performance: "gauge.with.dots.needle.67percent"
        case .profiles: "square.stack.3d.up"
        case .log: "list.bullet.rectangle"
        case .general: "gearshape"
        }
    }
}

struct MainView: View {
    @EnvironmentObject var engine: Engine
    @State private var section: Pane? = .lighting

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Section("Lighting") {
                    ForEach([Pane.lighting, .appColours]) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                }
                Section("Per app") {
                    ForEach([Pane.appFeatures, .smartLighting]) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                }
                Section("Premium") {
                    ForEach([Pane.premium, .claudePro, .figmaPro, .focus]) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                }
                Section("Mouse") {
                    ForEach([Pane.buttons, .scrolling, .macros, .performance, .profiles]) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                }
                Section {
                    ForEach([Pane.general, .log]) { s in Label(s.rawValue, systemImage: s.icon).tag(s) }
                }
            }
            .navigationSplitViewColumnWidth(190)
            MouseCard()
            StatusFooter()
        } detail: {
            Group {
                switch section ?? .lighting {
                case .lighting: LightingView()
                case .appColours: AppColoursView()
                case .appFeatures: AppFeaturesView()
                case .smartLighting: SmartLightingView()
                case .premium: PremiumView { section = $0 }
                case .claudePro: ClaudeProView()
                case .figmaPro: FigmaProView()
                case .focus: FocusView()
                case .buttons: ButtonsView()
                case .scrolling: ScrollingView()
                case .macros: MacrosView()
                case .performance: PerformanceView()
                case .profiles: ProfilesView()
                case .log: LogView()
                case .general: GeneralView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct StatusFooter: View {
    @EnvironmentObject var engine: Engine
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: engine.shownColour ?? "#333333")).frame(width: 12, height: 12)
                    .overlay(Circle().stroke(.secondary.opacity(0.4)))
                Text(engine.shownReason.isEmpty ? "—" : engine.shownReason).font(.caption).lineLimit(1)
            }
            if engine.canvasMode && engine.link != nil {
                Label("Canvas mode", systemImage: "paintpalette").font(.caption).foregroundStyle(.tint)
                    .help("While Flow Control is in front, changes and Play preview on the mouse. Switching to another app stops previews and restores your lighting.")
            }
            Label(engine.link?.rawValue ?? "Not connected", systemImage: engine.link == nil ? "bolt.horizontal.slash" : "cable.connector")
                .font(.caption).foregroundStyle(engine.link == nil ? .red : .secondary)
            if engine.secureInput {
                Label("Paused: password field active", systemImage: "lock").font(.caption).foregroundStyle(.orange)
                    .help("macOS blocks apps from the mouse's settings while a password field is focused in any app.")
            }
            if !engine.hasPermission {
                Button("Allow Input Monitoring…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
                }.font(.caption)
            }
        }
        .padding(12)
    }
}

// MARK: - Log

struct LogView: View {
    @EnvironmentObject var engine: Engine
    var body: some View {
        ScrollViewReader { proxy in
            List(Array(engine.log.enumerated()), id: \.offset) { i, line in
                Text(line).font(.system(.caption, design: .monospaced)).textSelection(.enabled).id(i)
            }
            .onAppear { proxy.scrollTo(engine.log.count - 1) }
            .onChange(of: engine.log.count) { proxy.scrollTo(engine.log.count - 1) }
        }
        .navigationTitle("Activity")
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: String) {
        let c = RGB(hex: hex) ?? .black
        self.init(.sRGB, red: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255)
    }
    var hex: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return RGB(r: UInt8(max(0, min(255, (ns.redComponent * 255).rounded()))),
                   g: UInt8(max(0, min(255, (ns.greenComponent * 255).rounded()))),
                   b: UInt8(max(0, min(255, (ns.blueComponent * 255).rounded())))).hex
    }
}

func hexBinding(_ s: Binding<String>) -> Binding<Color> {
    Binding(get: { Color(hex: s.wrappedValue) }, set: { s.wrappedValue = $0.hex })
}

// MARK: - Profiles

struct ProfilesView: View {
    @EnvironmentObject var engine: Engine
    @State private var selection: UUID?
    @State private var message: String?
    @State private var confirmDelete = false

    var selected: Profile? { engine.settings.profiles.first { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(selection: $selection) {
                        ForEach($engine.settings.profiles) { $p in TextField("Name", text: $p.name).tag(p.id) }
                    }
                    .frame(maxHeight: .infinity)
                    Divider()
                    HStack(spacing: 12) {
                        Button { saveNew() } label: { Label("New from current", systemImage: "plus") }
                        Spacer()
                        Button { confirmDelete = true } label: { Image(systemName: "trash") }.disabled(selection == nil)
                    }
                    .buttonStyle(.borderless).padding(10)
                }
                .frame(width: 240)
                Divider()
                Form {
                    if let p = selected {
                        Section(p.name) {
                            LabeledContent("DPI levels", value: p.performance.dpiLevels.map(String.init).joined(separator: " · "))
                            LabeledContent("Polling rate", value: Performance.rates.first { $0.0 == p.performance.pollingRate }?.1 ?? "?")
                            ForEach(0..<min(p.buttons.count, 10), id: \.self) { i in
                                LabeledContent(ButtonAction.buttonNames[i], value: p.buttons[i].title(macros: engine.settings.macros))
                            }
                        }
                        Section {
                            Button("Load into editor") { engine.load(p); message = "Loaded “\(p.name)”." }
                            Button("Replace with current settings") { replace(p) }
                            Button("Export…") { export(p) }
                        }
                    } else {
                        Section {
                            Text("A profile is a saved set of buttons, DPI levels, performance settings and DPI colours. Save the current setup as a profile, load it later, or share it as a file.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        Button("Import…") { importProfile() }
                        if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                    } footer: {
                        Text("Loading a profile only fills in the Buttons and Performance screens. It reaches the mouse when you press Write to mouse.")
                    }
                }
                .formStyle(.grouped)
            }
            WriteBar(title: "Write current settings to mouse") { engine.writeAll() }
        }
        .navigationTitle("Profiles")
        .onAppear { if selection == nil { selection = engine.settings.profiles.first?.id } }
        .confirmationDialog("Delete this profile?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                engine.settings.profiles.removeAll { $0.id == selection }
                selection = engine.settings.profiles.first?.id
            }
        }
    }

    func saveNew() {
        let p = engine.snapshot(name: "Profile \(engine.settings.profiles.count + 1)")
        engine.settings.profiles.append(p)
        selection = p.id
    }

    func replace(_ p: Profile) {
        guard let i = engine.settings.profiles.firstIndex(where: { $0.id == p.id }) else { return }
        var n = engine.snapshot(name: p.name); n.id = p.id
        engine.settings.profiles[i] = n
        message = "“\(p.name)” now matches the current settings."
    }

    func export(_ p: Profile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(p.name).flowprofile.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let used = Set(p.buttons.compactMap { a -> UUID? in if case .macro(let id, _, _) = a { return id }; return nil })
        let file = ProfileFile(profile: p, macros: engine.settings.macros.filter { used.contains($0.id) })
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try enc.encode(file).write(to: url, options: .atomic); message = "Exported “\(p.name)”." }
        catch { message = "Export failed: \(error.localizedDescription)" }
    }

    func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(ProfileFile.self, from: data),
              file.profile.buttons.count == 10 else {
            message = "That file isn't a Flow Control profile."; return
        }
        var p = file.profile
        p.id = UUID()
        for m in file.macros where !engine.settings.macros.contains(where: { $0.id == m.id }) { engine.settings.macros.append(m) }
        engine.settings.profiles.append(p)
        selection = p.id
        message = "Imported “\(p.name)”."
    }
}

// MARK: - Sidebar mouse picture + battery

struct MouseCard: View {
    @EnvironmentObject var engine: Engine
    static let picture: NSImage? = Bundle.main.url(forResource: "Mouse", withExtension: "png").flatMap { NSImage(contentsOf: $0) }

    var lightColour: Color { engine.shownColour.map { Color(hex: $0) } ?? .clear }

    var body: some View {
        VStack(spacing: 10) {
            if let img = Self.picture {
                Image(nsImage: img)
                    .resizable().scaledToFit()
                    .frame(height: 120)
                    // Glow in the colour the mouse's light is showing now.
                    .shadow(color: lightColour.opacity(0.6), radius: 14)
                    .opacity(engine.link == nil ? 0.35 : 1)
            }
            if let st = engine.status, engine.link != nil {
                VStack(spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: st.charging ? "bolt.fill" : (st.full ? "checkmark.circle.fill" : "battery.75"))
                            .foregroundStyle(st.charging || st.full ? .green : .secondary)
                        Text("\(st.battery)%").monospacedDigit().fontWeight(.medium)
                        Text(st.full ? "Full" : (st.charging ? "Charging" : "On battery")).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    ProgressView(value: Double(min(max(st.battery, 0), 100)), total: 100)
                        .tint(st.battery <= 15 ? .red : (st.battery <= 35 ? .orange : .green))
                        .frame(width: 120)
                }
            } else {
                Text(engine.link == nil ? "Mouse not connected" : "Battery: checking…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.top, 4)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - General

struct GeneralView: View {
    @EnvironmentObject var engine: Engine
    @State private var confirmQuit = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Status") {
                    Label("Running in the background", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                Toggle("Show a mouse icon in the menu bar", isOn: $engine.settings.showMenuBarIcon)
            } header: {
                Text("Flow Control")
            } footer: {
                Text("Flow Control has no Dock icon and keeps running when you close this window or press ⌘Q, so your colours, buttons and Premium features keep working. It starts by itself when you log in, and restarts if it crashes. To open this window, open Flow Control from Applications, Spotlight or your Desktop.")
            }

            Section {
                Button("Quit Flow Control…", role: .destructive) { confirmQuit = true }
            } footer: {
                Text("Stops everything until you open Flow Control again or log in. Your settings are kept, and the mouse goes back to the lighting stored on it.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
        .confirmationDialog("Quit Flow Control?", isPresented: $confirmQuit) {
            Button("Quit", role: .destructive) { AppDelegate.reallyQuit = true; NSApp.terminate(nil) }
        } message: {
            Text("App colours, button and wheel changes, Claude alerts and Premium stop until you open it again.")
        }
    }
}
