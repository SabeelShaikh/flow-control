import AppKit
import SwiftUI

// MARK: - Shared: app list column

/// The left column of the per-app screens: apps with icons, plus Add / Remove.
struct AppListColumn: View {
    var apps: [String]
    @Binding var selection: String?
    var subtitle: (String) -> String
    var onAdd: ([String]) -> Void
    var onRemove: (String) -> Void

    var sorted: [String] {
        apps.sorted { AppInfo.name(for: $0).localizedCaseInsensitiveCompare(AppInfo.name(for: $1)) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(sorted, id: \.self) { b in
                    HStack(spacing: 8) {
                        Image(nsImage: AppInfo.icon(for: b)).resizable().frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(AppInfo.name(for: b)).lineLimit(1)
                            Text(subtitle(b)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .tag(b)
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 12) {
                Button { pickApps() } label: { Label("Add app…", systemImage: "plus") }
                Spacer()
                Button { if let s = selection { onRemove(s) } } label: { Image(systemName: "trash") }
                    .disabled(selection == nil)
            }
            .buttonStyle(.borderless).padding(10)
        }
        .frame(width: 250)
    }

    func pickApps() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.application]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        let ids = p.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter { !apps.contains($0) }
        onAdd(ids)
        if let first = ids.first { selection = first }
    }
}

// MARK: - App features

struct AppFeaturesView: View {
    @EnvironmentObject var engine: Engine
    @State private var selection: String?

    var body: some View {
        HStack(spacing: 0) {
            AppListColumn(apps: Array(engine.settings.appFeatures.keys), selection: $selection,
                          subtitle: { engine.settings.appFeatures[$0]?.summary ?? "" },
                          onAdd: { for id in $0 { engine.settings.appFeatures[id] = AppFeatures() } },
                          onRemove: { b in
                              engine.settings.appFeatures.removeValue(forKey: b)
                              selection = engine.settings.appFeatures.keys.sorted().first
                          })
            Divider()
            Form {
                if !engine.hasAccessibility {
                    Section {
                        Label("App features need Accessibility permission to change scrolling and buttons.", systemImage: "lock")
                            .foregroundStyle(.orange)
                        Button("Allow in System Settings…") {
                            ScrollRemapper.requestAccessibility()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
                if let b = selection, engine.settings.appFeatures[b] != nil {
                    AppFeaturesEditor(bundle: b, features: featureBinding(b))
                } else {
                    Section {
                        Text("Give an app its own scrolling and side-button behaviour. It applies while you use that app: scrolling follows the window under the pointer, buttons follow the app in front.")
                            .foregroundStyle(.secondary)
                    } footer: {
                        Text("Nothing here is written to the mouse; Flow Control changes the events as they arrive.")
                    }
                }
            }
            .formStyle(.grouped)
        }
        .navigationTitle("App features")
        .onAppear { if selection == nil { selection = engine.settings.appFeatures.keys.sorted().first } }
    }

    func featureBinding(_ b: String) -> Binding<AppFeatures> {
        Binding(get: { engine.settings.appFeatures[b] ?? AppFeatures() }, set: { engine.settings.appFeatures[b] = $0 })
    }
}

struct AppFeaturesEditor: View {
    var bundle: String
    @Binding var features: AppFeatures

    static let speeds: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6]

    var body: some View {
        Section {
            HStack(spacing: 10) {
                Image(nsImage: AppInfo.icon(for: bundle)).resizable().frame(width: 32, height: 32)
                Text(AppInfo.name(for: bundle)).font(.title3.weight(.semibold))
                Spacer()
                Button("Reset") { features = AppFeatures() }.disabled(features.isDefault)
            }
        }

        Section {
            Picker("Scrolls", selection: $features.thumbWheel) {
                Text("As on the Scrolling screen").tag(String?.none)
                Text("Automatic").tag(String?.some("auto"))
                Text("Up and down").tag(String?.some("vertical"))
                Text("Sideways").tag(String?.some("sideways"))
                Text("Zoom (⌘ + scroll)").tag(String?.some("zoom"))
            }
            if features.thumbWheel != nil && features.thumbWheel != "sideways" {
                Toggle("Reverse direction", isOn: $features.thumbInvert)
            }
        } header: {
            Text("Thumb wheel")
        }

        Section {
            Picker("Speed", selection: $features.wheelSpeed) {
                ForEach(Self.speeds, id: \.self) { v in Text(v == 1 ? "Normal (1×)" : String(format: "%g×", v)).tag(v) }
            }
            Toggle("Reverse direction", isOn: $features.wheelReverse)
        } header: {
            Text("Main wheel")
        } footer: {
            Text("Applies to clicky mouse wheels only; trackpad and Magic Mouse scrolling are left alone.")
        }

        Section {
            ButtonOverrideRow(name: "Wheel click", override: $features.middle)
            ButtonOverrideRow(name: "Back (side)", override: $features.back)
            ButtonOverrideRow(name: "Forward (side)", override: $features.forward)
        } header: {
            Text("Buttons")
        } footer: {
            Text("Works when the button sends its normal click (as set on the Buttons screen). A button you've mapped to a key on the mouse keeps that key.")
        }
    }
}

struct ButtonOverrideRow: View {
    var name: String
    @Binding var override: ButtonOverride?

    enum Choice: Hashable { case normal, shortcut, pan, disabled }

    var choice: Binding<Choice> {
        Binding(get: {
            guard let o = override else { return .normal }
            return o.disabled ? .disabled : (o.isPan ? .pan : .shortcut)
        }, set: { c in
            switch c {
            case .normal: override = nil
            case .disabled: override = ButtonOverride(disabled: true)
            case .pan: override = ButtonOverride(drag: true)
            case .shortcut: override = ButtonOverride(disabled: false, mods: override?.mods ?? 8, usage: override?.usage ?? 0)
            }
        })
    }

    var body: some View {
        Picker(name, selection: choice) {
            Text("Normal").tag(Choice.normal)
            Text("Keyboard shortcut").tag(Choice.shortcut)
            Text("Hold & move to pan").tag(Choice.pan)
            Text("Do nothing").tag(Choice.disabled)
        }
        if let o = override, !o.disabled, !o.isPan {
            ShortcutRecorder(mods: o.mods, usage: o.usage) { m, u in override = ButtonOverride(disabled: false, mods: m, usage: u) }
                .padding(.leading, 16)
            HStack {
                Text("Presets").foregroundStyle(.secondary)
                Spacer()
                Menu("Choose…") {
                    ForEach(ButtonAction.presets, id: \.0) { name, action in
                        if case .key(let m, let u) = action {
                            Button(name) { override = ButtonOverride(disabled: false, mods: m, usage: u) }
                        }
                    }
                }
                .fixedSize()
            }
            .padding(.leading, 16)
        }
    }
}

// MARK: - Smart app lighting

struct SmartLightingView: View {
    @EnvironmentObject var engine: Engine
    @State private var selection: String?

    var body: some View {
        HStack(spacing: 0) {
            AppListColumn(apps: Array(engine.settings.smartApps.keys), selection: $selection,
                          subtitle: subtitle,
                          onAdd: { for id in $0 { engine.settings.smartApps[id] = SmartApp() } },
                          onRemove: { b in
                              engine.settings.smartApps.removeValue(forKey: b)
                              selection = engine.settings.smartApps.keys.sorted().first
                          })
            Divider()
            Form {
                Section {
                    Toggle("Smart app lighting", isOn: $engine.settings.smartLightingEnabled)
                } footer: {
                    Text("Lighting extras for specific apps. They take over from app colours while they play.")
                }
                if let b = selection, engine.settings.smartApps[b] != nil {
                    SmartAppEditor(bundle: b, app: appBinding(b))
                        .disabled(!engine.settings.smartLightingEnabled)
                }
            }
            .formStyle(.grouped)
        }
        .navigationTitle("Smart app lighting")
        .onAppear {
            if selection == nil {
                selection = engine.settings.smartApps[SmartApp.claudeBundle] != nil ? SmartApp.claudeBundle : engine.settings.smartApps.keys.sorted().first
            }
        }
    }

    func subtitle(_ b: String) -> String {
        guard let sa = engine.settings.smartApps[b] else { return "" }
        if let id = sa.playOnFront, let a = sa.animations.first(where: { $0.id == id }) { return "Plays “\(a.name)”" }
        return sa.animations.isEmpty ? "No animations" : "\(sa.animations.count) animation\(sa.animations.count == 1 ? "" : "s"), none on"
    }

    func appBinding(_ b: String) -> Binding<SmartApp> {
        Binding(get: { engine.settings.smartApps[b] ?? SmartApp() }, set: { engine.settings.smartApps[b] = $0 })
    }
}

struct SmartAppEditor: View {
    @EnvironmentObject var engine: Engine
    var bundle: String
    @Binding var app: SmartApp
    @State private var editing: UUID?

    var appName: String { AppInfo.name(for: bundle) }

    var body: some View {
        Section {
            HStack(spacing: 10) {
                Image(nsImage: AppInfo.icon(for: bundle)).resizable().frame(width: 32, height: 32)
                Text(appName).font(.title3.weight(.semibold))
            }
            Picker("When \(appName) comes to the front, play", selection: $app.playOnFront) {
                Text("Nothing").tag(UUID?.none)
                ForEach(app.animations) { a in Text(a.name).tag(UUID?.some(a.id)) }
            }
        }

        if bundle == SmartApp.claudeBundle { BlinkAlertsSection(alerts: $app.alerts) }

        Section {
            ForEach($app.animations) { $a in
                AnimationRow(animation: a, isOn: app.playOnFront == a.id, expanded: editing == a.id,
                             onToggle: { editing = editing == a.id ? nil : a.id },
                             onDelete: {
                                 if app.playOnFront == a.id { app.playOnFront = nil }
                                 if engine.playback?.animation.id == a.id { engine.stopAnimation() }
                                 app.animations.removeAll { $0.id == a.id }
                             })
            }
            Button {
                let a = LightAnimation(name: "Animation \(app.animations.count + 1)",
                                       steps: [LightStep(colour: SmartApp.claudeOrange), LightStep(colour: "#ffffff")])
                app.animations.append(a)
                editing = a.id
            } label: { Label("New animation", systemImage: "plus") }
        } header: {
            Text("Custom animations")
        } footer: {
            Text("An animation is a list of steps, each a colour or one of the mouse's built-in effects, held for a time. The mouse can't fade between colours (it blinks on each change), and every step is a write to its memory, so steps last at least a second. For smooth motion, use a built-in effect step.")
        }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            if let i = app.animations.firstIndex(where: { $0.id == editing }) {
                AnimationSheet(animation: $app.animations[i]) { editing = nil }
            }
        }
    }
}

/// The animation editor, in a sheet so its rows have room.
struct AnimationSheet: View {
    @EnvironmentObject var engine: Engine
    @Binding var animation: LightAnimation
    var done: () -> Void

    var playing: Bool { engine.playback?.animation.id == animation.id }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Edit animation").font(.headline)
                Spacer()
                Button { playing ? engine.stopAnimation() : engine.previewAnimation(animation) } label: {
                    Label(playing ? "Stop" : "Play on mouse", systemImage: playing ? "stop.fill" : "play.fill")
                }
                .disabled(engine.link == nil || animation.steps.isEmpty)
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
            .padding(14)
            Divider()
            ScrollView {
                AnimationEditor(animation: $animation).padding(16)
            }
        }
        .frame(width: 560, height: 520)
    }
}

struct AnimationRow: View {
    @EnvironmentObject var engine: Engine
    var animation: LightAnimation
    var isOn: Bool
    var expanded: Bool
    var onToggle: () -> Void
    var onDelete: () -> Void

    var playing: Bool { engine.playback?.animation.id == animation.id }

    var body: some View {
        HStack(spacing: 10) {
            // Mini strip of the steps.
            HStack(spacing: 2) {
                ForEach(animation.steps) { st in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(st.kind == .colour ? AnyShapeStyle(Color(hex: st.colour))
                              : AnyShapeStyle(LinearGradient(colors: [.red, .yellow, .green, .blue, .purple], startPoint: .leading, endPoint: .trailing)))
                        .frame(width: max(6, min(st.seconds, 6) * 6), height: 14)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(animation.name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onToggle)
            Spacer()
            if isOn { Text("On").font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(.green.opacity(0.2))) }
            Button { playing ? engine.stopAnimation() : engine.previewAnimation(animation) } label: {
                Image(systemName: playing ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(engine.link == nil || animation.steps.isEmpty)
            .help(playing ? "Stop" : "Play on the mouse now")
            Button("Edit…", action: onToggle).buttonStyle(.borderless)
            Button(role: .destructive, action: onDelete) { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
        }
    }

    var detail: String {
        let n = animation.steps.count
        let run = String(format: "%.1f s", animation.duration)
        let rep = animation.loop ? "loops" : (animation.repeats == 1 ? "plays once" : "plays \(animation.repeats)×")
        return "\(n) step\(n == 1 ? "" : "s") · \(run) · \(rep)"
    }
}

struct AnimationEditor: View {
    @EnvironmentObject var engine: Engine
    @Binding var animation: LightAnimation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: $animation.name).textFieldStyle(.roundedBorder).font(.title3)
            Text("Steps").font(.subheadline.weight(.semibold)).padding(.top, 4)

            ForEach(Array(animation.steps.enumerated()), id: \.element.id) { i, _ in
                StepRow(index: i, step: $animation.steps[i], count: animation.steps.count,
                        playing: engine.playback?.animation.id == animation.id && engine.playback?.step == i,
                        move: { d in
                            let j = i + d
                            guard animation.steps.indices.contains(j) else { return }
                            animation.steps.swapAt(i, j)
                        },
                        delete: { animation.steps.remove(at: i) })
            }
            HStack {
                Button { animation.steps.append(LightStep(kind: .colour, colour: animation.steps.last?.colour ?? SmartApp.claudeOrange)) } label: {
                    Label("Colour step", systemImage: "plus")
                }
                Button { animation.steps.append(LightStep(kind: .effect)) } label: { Label("Effect step", systemImage: "plus") }
            }
            .buttonStyle(.borderless)

            Divider()
            Toggle("Keep looping while the app is in front", isOn: $animation.loop)
            if animation.loop {
                Text("Looping keeps writing to the mouse for as long as the app is in front. Prefer long effect steps for this.")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Stepper(value: $animation.repeats, in: 1...10) {
                    Text(animation.repeats == 1 ? "Play once, then show the app colour" : "Play \(animation.repeats) times, then show the app colour")
                }
            }
        }
        .padding(.vertical, 6)
    }
}

struct StepRow: View {
    var index: Int
    @Binding var step: LightStep
    var count: Int
    var playing: Bool
    var move: (Int) -> Void
    var delete: () -> Void

    static let effects: [LightEffect] = LightEffect.allCases.filter { $0 != .steady }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("\(index + 1)").font(.caption.monospacedDigit().weight(.semibold)).frame(width: 16)
                    .foregroundStyle(playing ? Color.accentColor : .secondary)
                Picker("", selection: $step.kind) {
                    Text("Colour").tag(LightStep.Kind.colour)
                    Text("Effect").tag(LightStep.Kind.effect)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 4)
                Stepper(value: $step.seconds, in: LightStep.minSeconds...60, step: 0.5) {
                    Text("\(step.seconds, specifier: "%.1f") s").monospacedDigit()
                }
                .fixedSize()
                Menu {
                    Button("Move up") { move(-1) }.disabled(index == 0)
                    Button("Move down") { move(1) }.disabled(index == count - 1)
                    Divider()
                    Button("Delete step", role: .destructive, action: delete).disabled(count <= 1)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            HStack(spacing: 8) {
                if step.kind == .colour {
                    ColorPicker("", selection: hexBinding($step.colour), supportsOpacity: false).labelsHidden()
                    Text(step.colour.uppercased()).font(.caption.monospaced()).foregroundStyle(.secondary)
                } else {
                    Picker("", selection: $step.effect) {
                        ForEach(Self.effects) { e in Text(e.name).tag(e) }
                    }
                    .labelsHidden().fixedSize()
                    if step.effect == .breathing {
                        ColorPicker("", selection: hexBinding($step.colour), supportsOpacity: false).labelsHidden()
                    }
                    if step.effect.usesSpeed {
                        Picker("", selection: $step.speed) {
                            Text("Slow").tag(1); Text("Medium").tag(2); Text("Fast").tag(3)
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                Spacer()
            }
            .padding(.leading, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(playing ? Color.accentColor.opacity(0.12) : .clear))
    }
}

// MARK: - Claude blink alerts

struct BlinkAlertsSection: View {
    @EnvironmentObject var engine: Engine
    @Binding var alerts: BlinkAlerts?

    var a: Binding<BlinkAlerts> {
        Binding(get: { alerts ?? BlinkAlerts() }, set: { alerts = $0 })
    }
    var isOn: Bool { alerts?.anyOn ?? false }

    var body: some View {
        Section {
            Toggle("Blink when Claude needs me", isOn: Binding(
                get: { alerts?.onAttention ?? false },
                set: { v in var x = alerts ?? BlinkAlerts(); if alerts == nil { x.onDone = false }; x.onAttention = v; alerts = x }))
            if alerts?.onAttention == true {
                alertRow(colour: a.attentionColour, test: "Claude needs you")
            }
            Toggle("Blink when an answer is complete", isOn: Binding(
                get: { alerts?.onDone ?? false },
                set: { v in var x = alerts ?? BlinkAlerts(); if alerts == nil { x.onAttention = false }; x.onDone = v; alerts = x }))
            if alerts?.onDone == true {
                alertRow(colour: a.doneColour, test: "Claude is done")
            }
            if isOn {
                Picker("Style", selection: a.style) {
                    ForEach(AlertStyle.allCases) { st in Text(st.name).tag(st) }
                }
                HStack(spacing: 8) {
                    Text(a.wrappedValue.style.detail).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if a.wrappedValue.style.usesSecondColour {
                        // Preview of the gradient from the "needs me" colour to the second colour.
                        LinearGradient(colors: [Color(hex: alerts?.onAttention == true ? a.wrappedValue.attentionColour : a.wrappedValue.doneColour),
                                                Color(hex: a.wrappedValue.secondColour)],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: 80, height: 12).clipShape(Capsule())
                    }
                }
                if a.wrappedValue.style.usesSecondColour {
                    HStack {
                        Text("Second colour").foregroundStyle(.secondary)
                        Spacer()
                        ColorPicker("", selection: hexBinding(a.secondColour), supportsOpacity: false).labelsHidden()
                    }
                    .padding(.leading, 16)
                }
                if a.wrappedValue.style.usesPalette {
                    PaletteEditor(colours: a.palette, needed: a.wrappedValue.style == .twoTone ? 2 : nil)
                }
                if a.wrappedValue.style == .rainbow {
                    RainbowBurstEditor(burst: a.rainbow)
                } else {
                    Stepper(value: a.blinks, in: 1...6) { Text(countText) }
                }
                Toggle("Stay lit until I open Claude", isOn: a.holdUntilSeen)
                Toggle("Only when Claude isn't the app in front", isOn: a.onlyWhenAway)
            }
        } header: {
            Text("Blink alerts")
        } footer: {
            Text(isOn
                 ? "Works with Claude Code (the Code tab and the terminal). Flow Control has added two hooks to ~/.claude/settings.json; they're removed when you turn both switches off. Ordinary chats don't send these signals."
                 : "Blinks the mouse when Claude Code asks for permission or a question, or finishes answering. Turning one on adds two small hooks to ~/.claude/settings.json.")
        }
    }

    var countText: String {
        let x = a.wrappedValue
        if x.style == .rainbow { return "Run for \(String(format: "%g", Double(x.blinks) * 1.5)) s" }
        return "\(x.style.countWord) \(x.blinks) time\(x.blinks == 1 ? "" : "s")"
    }

    func alertRow(colour: Binding<String>, test: String) -> some View {
        HStack {
            Text("Colour").foregroundStyle(.secondary)
            Spacer()
            ColorPicker("", selection: hexBinding(colour), supportsOpacity: false).labelsHidden()
            Button("Try it") { engine.blink(colour.wrappedValue, alerts: a.wrappedValue, label: test) }
                .disabled(engine.link == nil)
        }
        .padding(.leading, 16)
    }
}

struct RainbowBurstEditor: View {
    @Binding var burst: RainbowBurst

    var body: some View {
        Group {
            Picker("Effect", selection: $burst.effect) {
                ForEach(RainbowBurst.effects) { e in Text(e.name).tag(e) }
            }
            if burst.effect.usesSpeed {
                Picker("Speed", selection: $burst.speed) {
                    Text("Slow").tag(1); Text("Medium").tag(2); Text("Fast").tag(3)
                }
                .pickerStyle(.segmented)
            }
            if burst.effect.usesDirection {
                Toggle("Reverse direction", isOn: $burst.reverse)
            }
            Stepper(value: $burst.seconds, in: 1...15, step: 0.5) {
                Text("Run for \(burst.seconds, specifier: "%g") s")
            }
            Toggle("End on the alert colour", isOn: $burst.endOnColour)
        }
        .padding(.leading, 16)
    }
}

/// A row of 2–6 colours you can change, add to and remove from.
struct PaletteEditor: View {
    @Binding var colours: [String]
    /// When the style only uses the first N colours, the rest are shown faded.
    var needed: Int?

    var body: some View {
        HStack(spacing: 10) {
            Text("Colours").foregroundStyle(.secondary)
            Spacer()
            ForEach(colours.indices, id: \.self) { i in
                ColorPicker("", selection: hexBinding($colours[i]), supportsOpacity: false).labelsHidden()
                    .opacity(needed.map { i < $0 ? 1 : 0.35 } ?? 1)
            }
            Button { colours.removeLast() } label: { Image(systemName: "minus.circle") }
                .disabled(colours.count <= 2).help("Remove the last colour")
            Button { colours.append(Self.next(after: colours)) } label: { Image(systemName: "plus.circle") }
                .disabled(colours.count >= 6).help("Add a colour")
        }
        .buttonStyle(.borderless)
        .padding(.leading, 16)
    }

    /// A colour not already in the list.
    static func next(after list: [String]) -> String {
        let pool = ["#ff0000", "#ffb000", "#ffee00", "#00ff66", "#00e5ff", "#0080ff", "#b000ff", "#ff00aa", "#ffffff"]
        return pool.first { !list.contains($0) } ?? "#ffffff"
    }
}
