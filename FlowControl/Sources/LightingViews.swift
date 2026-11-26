import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Mouse lighting (base layer) + layer overview

struct LightingView: View {
    @EnvironmentObject var engine: Engine
    @State private var everyLevel = Color.white

    var levels: Int { min(max(engine.settings.performance.dpiLevels.count, 1), 8) }

    var body: some View {
        Form {
            Section {
                LayerRow(number: 2, title: "App colour", target: engine.appLayer,
                         isOn: engine.settings.appColoursEnabled && !engine.appColoursPaused,
                         idle: !engine.settings.appColoursEnabled ? "Off"
                             : engine.appColoursPaused ? "Paused while mouse lighting is an animation"
                             : "No colour for \(engine.frontApp.map(AppInfo.name) ?? "this app")",
                         showing: engine.showing?.layer == .app)
                LayerRow(number: 1, title: "Mouse lighting", target: engine.mouseLayer, isOn: true, idle: "",
                         showing: engine.showing?.layer == .mouse || engine.editingBaseLayer != nil)
            } header: {
                Text("What the light shows now")
            } footer: {
                Text(engine.editingBaseLayer != nil
                     ? "While this screen is open, the light shows the mouse lighting so you can see your changes. App colours come back when you switch away."
                     : "An app's colour shows while that app is in front; otherwise you see your mouse lighting, which is stored on the mouse and works without this app.")
            }

            Section {
                Picker("Effect", selection: $engine.settings.effect) {
                    ForEach(LightEffect.allCases) { Text($0.name).tag($0) }
                }
                if engine.settings.effect.usesBrightness {
                    Picker("Brightness", selection: $engine.settings.brightness) {
                        ForEach(1...4, id: \.self) { Text("\($0)").tag($0) }
                    }.pickerStyle(.segmented)
                }
                if engine.settings.effect.usesSpeed {
                    Picker("Speed", selection: $engine.settings.speed) {
                        Text("Slow").tag(1); Text("Medium").tag(2); Text("Fast").tag(3)
                    }.pickerStyle(.segmented)
                }
                if engine.settings.effect.usesDirection {
                    Picker("Direction", selection: $engine.settings.reverse) {
                        Text("Forward").tag(false); Text("Reverse").tag(true)
                    }.pickerStyle(.segmented)
                }
            } header: {
                Text("Mouse lighting")
            } footer: {
                Text(effectHelp)
            }

            Section {
                Stepper(value: $engine.settings.performance.sleepMinutes, in: 1...15) {
                    Text("Light turns off after \(engine.settings.performance.sleepMinutes) min without use")
                }
            } header: {
                Text("Sleep")
            } footer: {
                Text("The mouse sleeps after this long without use; moving it wakes it. Separately, the mouse dims its light a few seconds after you stop moving it. That's built into its firmware and no setting changes it.")
            }
            .onChange(of: engine.settings.performance.sleepMinutes) { engine.schedulePowerWrite() }

            Section {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(0..<levels, id: \.self) { i in
                        VStack(spacing: 4) {
                            ColorPicker("", selection: hexBinding($engine.settings.dpiColours[i]), supportsOpacity: false).labelsHidden()
                            Text("\(engine.settings.performance.dpiLevels[i])").font(.caption2).monospacedDigit()
                            Circle().fill(engine.status?.dpiLevel == i ? Color.accentColor : .clear).frame(width: 5, height: 5)
                        }
                        .help("DPI level \(i + 1)")
                    }
                    Spacer()
                }
                Toggle("Flash the level's colour when I press the DPI button", isOn: $engine.settings.dpiIndicator)
                HStack {
                    ColorPicker("Set every level to", selection: $everyLevel, supportsOpacity: false)
                        .onChange(of: everyLevel) { engine.settings.dpiColours = Array(repeating: everyLevel.hex, count: 8) }
                    Spacer()
                    Button("Amkette's colours") { engine.settings.dpiColours = Profile.defaultDPIColours }
                }
            } header: {
                Text("Level colours")
            } footer: {
                Text("In Steady, the light shows the colour of the active DPI level (the dot) and changes when you press the DPI button. Give every level the same colour for a fixed colour. With the flash on, a DPI press shows the new level's colour for a moment even while an app colour is showing.")
            }
            .disabled(engine.settings.effect != .steady)
            .opacity(engine.settings.effect == .steady ? 1 : 0.5)
        }
        .formStyle(.grouped)
        .navigationTitle("Mouse lighting")
        .onAppear { engine.editingBase = true }
        .onDisappear { engine.editingBase = false }
    }

    var effectHelp: String {
        switch engine.settings.effect {
        case .off: "The light is off unless an app colour turns it on."
        case .steady: "A constant light in the colour of the active DPI level."
        default: "One of the mouse's built-in animations. It uses the mouse's own colours, not the level colours. Picking an animation pauses app colours so it plays; turning them back on wins over the animation."
        }
    }
}

/// One row of the layer stack: what the layer would show, and whether it is the one showing.
struct LayerRow: View {
    var number: Int
    var title: String
    var target: LightTarget?
    var isOn: Bool
    var idle: String
    var showing: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("\(number)").font(.caption.bold()).frame(width: 20, height: 20)
                .background(Circle().fill(showing ? Color.accentColor : Color.secondary.opacity(0.2)))
                .foregroundStyle(showing ? .white : .primary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(target?.label ?? idle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let t = target { LightChips(target: t) }
            if showing {
                Text("Showing").font(.caption2.bold()).padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.25)))
            }
        }
        .opacity(isOn || showing ? 1 : 0.45)
    }
}

/// Small picture of a target: one dot for a solid colour, a row for level colours, a name for effects.
struct LightChips: View {
    var target: LightTarget
    var body: some View {
        if target.effect == .off {
            Image(systemName: "lightbulb.slash").foregroundStyle(.secondary)
        } else if target.effect != .steady {
            Label(target.effect.name, systemImage: "sparkles").font(.caption).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 3) {
                ForEach(Array((target.isSolid ? [target.colour ?? target.slots[0]] : Array(target.slots.prefix(6))).enumerated()), id: \.offset) { _, hex in
                    Circle().fill(Color(hex: hex)).frame(width: 12, height: 12).overlay(Circle().stroke(.secondary.opacity(0.4)))
                }
            }
        }
    }
}

// MARK: - App colours (layer 2)

struct AppColoursView: View {
    @EnvironmentObject var engine: Engine

    var sortedApps: [String] {
        engine.settings.apps.keys.sorted { AppInfo.name(for: $0).localizedCaseInsensitiveCompare(AppInfo.name(for: $1)) == .orderedAscending }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show app colours", isOn: $engine.settings.appColoursEnabled)
                if engine.appColoursPaused {
                    HStack {
                        Label("Paused so \(engine.settings.effect.name) can play.", systemImage: "pause.circle")
                            .font(.caption).foregroundStyle(.orange)
                        Spacer()
                        Button("Use app colours") { engine.resumeLayers() }
                    }
                } else if engine.settings.effect != .steady && engine.settings.effect != .off {
                    Text("Apps with a colour show it; other apps show \(engine.settings.effect.name).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text(engine.settings.iconColours
                     ? "When an app below is in front, the light turns its colour. Other apps show their icon's colour."
                     : "When an app below is in front, the light turns its colour. Other apps show the mouse lighting.")
            }
            Section("Apps") {
                ForEach(sortedApps, id: \.self) { bundle in
                    HStack {
                        Image(nsImage: AppInfo.icon(for: bundle)).resizable().frame(width: 24, height: 24)
                        Text(AppInfo.name(for: bundle))
                        Spacer()
                        ColorPicker("", selection: appBinding(bundle), supportsOpacity: false).labelsHidden()
                        Button(role: .destructive) { engine.settings.apps.removeValue(forKey: bundle) } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(.borderless)
                    }
                }
                Button { addApp() } label: { Label("Add app…", systemImage: "plus") }
            }
            .disabled(!engine.settings.appColoursEnabled)
            Section {
                Toggle("Use each app's icon colour", isOn: $engine.settings.iconColours)
                if engine.settings.iconColours {
                    ForEach(otherRunningApps, id: \.self) { b in
                        HStack {
                            Image(nsImage: AppInfo.icon(for: b)).resizable().frame(width: 22, height: 22)
                            Text(AppInfo.name(for: b)).foregroundStyle(.secondary)
                            Spacer()
                            Circle().fill(Color(hex: IconColour.colour(for: b))).frame(width: 16, height: 16)
                                .overlay(Circle().stroke(.secondary.opacity(0.4)))
                            Button("Customise") { engine.settings.apps[b] = IconColour.colour(for: b) }
                                .buttonStyle(.borderless).font(.caption)
                                .help("Add to the list above with this colour, so you can change it")
                        }
                    }
                }
            } header: {
                Text("Other apps")
            } footer: {
                Text(engine.settings.iconColours
                     ? "Apps not listed above show the main colour of their icon (mostly grey icons show white). Below: apps open now."
                     : "Apps not listed above show the mouse lighting. Turn this on to give them their icon's colour instead.")
            }
            .disabled(!engine.settings.appColoursEnabled)
            Section("Timing") {
                Stepper(value: $engine.settings.debounceSeconds, in: 0...5, step: 0.5) {
                    Text(engine.settings.debounceSeconds <= 0
                         ? "Change colour instantly"
                         : "Wait \(engine.settings.debounceSeconds, specifier: "%.1f") s before changing colour")
                }
                Text("Instant is the most responsive. A short wait saves writes to the mouse's memory when you ⌘Tab through several apps quickly.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("App colours")
    }

    /// Open apps (with a Dock icon) that don't have their own colour.
    var otherRunningApps: [String] {
        let mine = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.bundleIdentifier)
            .filter { $0 != mine && engine.settings.apps[$0] == nil }
            .sorted { AppInfo.name(for: $0).localizedCaseInsensitiveCompare(AppInfo.name(for: $1)) == .orderedAscending }
            .prefix(12).map { $0 }
    }

    func appBinding(_ bundle: String) -> Binding<Color> {
        Binding(
            get: { Color(hex: engine.settings.apps[bundle] ?? "#ffffff") },
            set: { engine.settings.apps[bundle] = $0.hex }
        )
    }

    func addApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for u in p.urls {
            if let id = Bundle(url: u)?.bundleIdentifier, engine.settings.apps[id] == nil {
                engine.settings.apps[id] = "#1a73e8"
            }
        }
    }
}

// MARK: - Scrolling (thumb wheel)

struct ScrollingView: View {
    @EnvironmentObject var engine: Engine

    var body: some View {
        Form {
            Section {
                Picker("Thumb wheel scrolls", selection: $engine.settings.thumbWheelMode) {
                    Text("Automatic").tag("auto")
                    Text("Up and down").tag("vertical")
                    Text("Sideways").tag("sideways")
                }
                .pickerStyle(.segmented)
                if engine.settings.thumbWheelMode != "sideways" {
                    Toggle("Reverse direction", isOn: $engine.settings.thumbWheelInvert)
                }
            } footer: {
                Text(help)
            }

            if engine.settings.thumbWheelMode != "sideways" && !engine.hasAccessibility {
                Section {
                    Label("Flow Control needs Accessibility permission to change how the thumb wheel scrolls.", systemImage: "lock")
                        .foregroundStyle(.orange)
                    Button("Allow in System Settings…") {
                        ScrollRemapper.requestAccessibility()
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }

            if engine.settings.thumbWheelMode == "auto" {
                Section {
                    ForEach(engine.settings.sidewaysApps.sorted { AppInfo.name(for: $0) < AppInfo.name(for: $1) }, id: \.self) { b in
                        HStack {
                            Image(nsImage: AppInfo.icon(for: b)).resizable().frame(width: 22, height: 22)
                            Text(AppInfo.name(for: b))
                            Spacer()
                            Button(role: .destructive) { engine.settings.sidewaysApps.removeAll { $0 == b } } label: {
                                Image(systemName: "minus.circle")
                            }.buttonStyle(.borderless)
                        }
                    }
                    Button { addApp() } label: { Label("Add app…", systemImage: "plus") }
                } header: {
                    Text("Always scroll sideways in")
                } footer: {
                    Text("For apps with wide canvases or timelines. Browsers count as having no sideways scrolling unless added here.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Scrolling")
    }

    var help: String {
        switch engine.settings.thumbWheelMode {
        case "auto": "The thumb wheel scrolls up and down, unless the app is listed below or the area under the pointer can scroll sideways (a horizontal scroll bar)."
        case "vertical": "The thumb wheel always scrolls up and down, like the main wheel."
        default: "The thumb wheel scrolls sideways, as the mouse sends it."
        }
    }

    func addApp() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for u in p.urls {
            if let id = Bundle(url: u)?.bundleIdentifier, !engine.settings.sidewaysApps.contains(id) { engine.settings.sidewaysApps.append(id) }
        }
    }
}
