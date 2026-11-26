import AppKit
import SwiftUI

// MARK: - Look editor (any effect, colour, speed, direction) with a live swatch

/// An animated picture of a look, close to what the mouse shows.
struct LookSwatch: View {
    var look: LightLook
    var size: CGFloat = 30
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let rainbow: [Color] = [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red]

    var body: some View {
        Group {
            // A continuous loop, like the light itself. With Reduce Motion on it holds still:
            // breathing at full colour, the rainbow effects as a still gradient.
            if reduceMotion {
                tile(t: 0.25, rate: 1)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    tile(t: ctx.date.timeIntervalSinceReferenceDate, rate: [0, 0.35, 0.7, 1.2][min(max(look.speed, 1), 3)])
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(look.summary)
    }

    private func tile(t: Double, rate: Double) -> some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(fill(t: t, rate: rate))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).stroke(.white.opacity(0.15)))
            .shadow(color: glow(t: t, rate: rate).opacity(0.7), radius: size * 0.25)
    }

    private func fill(t: Double, rate: Double) -> AnyShapeStyle {
        let c = Color(hex: look.colour)
        switch look.effect {
        case .off: return AnyShapeStyle(Color.black)
        case .steady: return AnyShapeStyle(c)
        case .breathing:
            let k = 0.15 + 0.85 * (0.5 + 0.5 * sin(t * rate * 2 * .pi))
            return AnyShapeStyle(c.opacity(k))
        case .rainbowFlow:
            let a = Angle.degrees((look.reverse ? -1 : 1) * t * rate * 360)
            return AnyShapeStyle(AngularGradient(colors: Self.rainbow, center: .center, angle: a))
        case .rainbowSteady:
            return AnyShapeStyle(AngularGradient(colors: Self.rainbow, center: .center))
        case .wave:
            let x = (t * rate).truncatingRemainder(dividingBy: 1)
            return AnyShapeStyle(LinearGradient(colors: Self.rainbow, startPoint: UnitPoint(x: -x, y: 0), endPoint: UnitPoint(x: 2 - x, y: 1)))
        case .neon:
            let i = Int(t * rate * 3) % (Self.rainbow.count - 1)
            return AnyShapeStyle(Self.rainbow[i])
        case .marquee:
            let x = (t * rate * 2).truncatingRemainder(dividingBy: 1)
            return AnyShapeStyle(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: Self.rainbow[Int(t * rate) % 7], location: x),
                .init(color: .clear, location: min(x + 0.35, 1)),
            ], startPoint: .leading, endPoint: .trailing))
        }
    }

    private func glow(t: Double, rate: Double) -> Color {
        switch look.effect {
        case .steady, .breathing: Color(hex: look.colour)
        case .off: .clear
        default: Self.rainbow[Int(t * rate * 3) % 7]
        }
    }
}

/// One row: name, live swatch, effect menu, colour, speed, direction, and a Preview button.
struct LookRow: View {
    @EnvironmentObject var engine: Engine
    var title: String
    var subtitle: String? = nil
    var icon: String? = nil
    @Binding var look: LightLook

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                LookSwatch(look: look, size: 24)
                Button { engine.previewLook(look, label: title) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Preview \(title) on the mouse")
                    .help(engine.canvasMode ? "Show this on the mouse for a few seconds" : "Previews work while Flow Control is in front")
            }
            HStack(spacing: 8) {
                Picker("", selection: $look.effect) {
                    ForEach(LightEffect.allCases) { e in Text(e.name).tag(e) }
                }
                .labelsHidden().fixedSize()
                if look.usesColour {
                    ColorPicker("", selection: hexBinding($look.colour), supportsOpacity: false).labelsHidden()
                    Menu {
                        ForEach(LookPalette.colours, id: \.0) { name, hex in
                            Button { look.colour = hex } label: { Label(name, systemImage: "circle.fill") }
                        }
                    } label: { Image(systemName: "swatchpalette") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Suggested colours")
                    .help("Suggested colours that look clean on the mouse")
                }
                if look.effect.usesSpeed {
                    Picker("", selection: $look.speed) {
                        Text("Slow").tag(1); Text("Medium").tag(2); Text("Fast").tag(3)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if look.effect.usesDirection {
                    Toggle("Reverse", isOn: $look.reverse).toggleStyle(.checkbox)
                }
                Spacer()
            }
            .padding(.leading, icon == nil ? 0 : 28)
        }
        .padding(.vertical, 2)
    }
}

/// Colours chosen to look clean on an RGB LED (fully saturated, no muddy mid-tones).
enum LookPalette {
    static let colours: [(String, String)] = [
        ("Claude orange", "#d97757"), ("Ember", "#ff3b1f"), ("Amber", "#ffb000"), ("Lemon", "#ffe600"),
        ("Mint", "#00ff88"), ("Figma green", "#0acf83"), ("Cyan", "#00e5ff"), ("Figma blue", "#1abcfe"),
        ("Deep blue", "#2f6bff"), ("Figma purple", "#a259ff"), ("Magenta", "#ff2bd6"), ("Rose", "#ff2d55"),
        ("White", "#ffffff"), ("Warm white", "#ffd9a8"),
    ]
}

// MARK: - Shared bits

struct PremiumHeader: View {
    var title: String
    var subtitle: String
    var icon: String
    var colours: [Color]

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: colours, startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)
            .shadow(color: colours.first?.opacity(0.5) ?? .clear, radius: 8)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.title2.weight(.semibold))
                    Text("PREMIUM").font(.caption2.weight(.bold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .leading, endPoint: .trailing)))
                        .foregroundStyle(.white)
                }
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// A preset of button overrides for one app, with Apply / Remove.
struct ButtonPresetSection: View {
    @EnvironmentObject var engine: Engine
    var bundle: String
    var rows: [(String, String)]
    var footer: String
    var apply: (inout AppFeatures) -> Void

    var features: AppFeatures { engine.settings.appFeatures[bundle] ?? AppFeatures() }
    var applied: Bool {
        var f = features; apply(&f); return f == features && !features.isDefault
    }

    var body: some View {
        Section {
            ForEach(rows, id: \.0) { button, does in
                LabeledContent(button) { Text(does).foregroundStyle(.secondary) }
            }
            HStack {
                if applied {
                    Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if !features.isDefault {
                    Label("\(AppInfo.name(for: bundle)) already has settings (\(features.summary)). This layout replaces its buttons and thumb wheel.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                if applied {
                    Button("Stop using") { engine.settings.appFeatures[bundle] = nil }
                } else {
                    Button("Use this layout") {
                        var f = features; apply(&f); engine.settings.appFeatures[bundle] = f
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        } header: {
            Text("Buttons & wheels in \(AppInfo.name(for: bundle))")
        } footer: {
            Text(footer)
        }
    }
}

// MARK: - Premium home

struct PremiumView: View {
    @EnvironmentObject var engine: Engine
    var open: (Pane) -> Void

    var p: Binding<PremiumSettings> { $engine.settings.premium }

    var body: some View {
        Form {
            Section {
                PremiumHeader(title: "Flow Control Premium", subtitle: "Your mouse, tuned for Claude, Figma and focused work. Every state has its own light.",
                              icon: "crown.fill", colours: [Color(hex: "#d97757"), Color(hex: "#a259ff"), Color(hex: "#1abcfe")])
                Toggle("Use Premium features", isOn: p.enabled)
            }

            Section("Live") {
                StatusTile(icon: "sparkle", title: "Claude",
                           value: engine.claudeWorking.isEmpty ? (engine.settings.premium.claude.workingLight ? "Idle" : "Working light off")
                                : "Working" + (engine.claudeWorking.count > 1 ? " · \(engine.claudeWorking.count) sessions" : ""),
                           look: engine.claudeWorking.isEmpty ? nil : engine.settings.premium.claude.working) { open(.claudePro) }
                StatusTile(icon: "pencil.and.outline", title: "Figma",
                           value: engine.settings.premium.figma.toolLight ? "Tool: \(engine.figmaTool.name)" : "Tool light off",
                           look: engine.settings.premium.figma.toolLight ? engine.settings.premium.figma.look(engine.figmaTool) : nil) { open(.figmaPro) }
                StatusTile(icon: "timer", title: "Focus timer", value: FocusClock.text(engine.focusRun),
                           look: engine.focusRun.map { focusLook($0) }) { open(.focus) }
                LabeledContent("Mouse is showing") {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: engine.shownColour ?? "#333333")).frame(width: 10, height: 10)
                        Text(engine.shownReason.isEmpty ? "—" : engine.shownReason).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(!engine.settings.premium.enabled)

            Section {
                ForEach(Array(engine.settings.premium.order.enumerated()), id: \.element) { i, l in
                    HStack {
                        Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 14)
                        Label(l.name, systemImage: l.icon)
                        Spacer()
                        Button { move(i, -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0)
                            .accessibilityLabel("Move \(l.name) up")
                        Button { move(i, 1) } label: { Image(systemName: "chevron.down") }.disabled(i == engine.settings.premium.order.count - 1)
                            .accessibilityLabel("Move \(l.name) down")
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                Text("Which light wins")
            } footer: {
                Text("If more than one wants the light at once, the one higher in this list shows. Claude's blink alerts and previews always come first. When none of these is active, you see your app colours or mouse lighting.")
            }
            .disabled(!engine.settings.premium.enabled)

            Section {
                DesignRow(look: LightLook(.steady, "#a259ff"), title: "Steady", text: "A state you're in: a Figma tool, a focus session.")
                DesignRow(look: LightLook(.breathing, "#d97757", speed: 2), title: "Breathing", text: "Something in progress: Claude working, the hand tool, the last minutes.")
                DesignRow(look: LightLook(.wave, speed: 2), title: "Rainbow", text: "Celebrate or present: break time, presenting in Figma.")
                DesignRow(look: LightLook(.neon, speed: 3), title: "Neon", text: "Look at me: time's up, comment mode.")
            } header: {
                Text("Light language")
            } footer: {
                Text("The defaults follow these meanings so you can read the light at a glance. You can give any state any effect. The mouse blinks once each time the light changes, so it changes only when something actually happens.")
            }

            Section("Put Premium on a button") {
                Text("On the Buttons screen, choose Flow Control action, then Copy colour under pointer or Start / stop focus timer. Open app is useful too, for example to bring up Claude.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Premium")
    }

    func focusLook(_ r: FocusRun) -> LightLook {
        let f = engine.settings.premium.focus
        switch r.phase {
        case .focus: return f.focus
        case .breakTime, .longBreak: return f.breakLook
        case .done: return f.done
        }
    }

    func move(_ i: Int, _ d: Int) {
        var o = engine.settings.premium.order
        let j = i + d
        guard o.indices.contains(j) else { return }
        o.swapAt(i, j)
        engine.settings.premium.order = o
    }
}

struct StatusTile: View {
    var icon: String
    var title: String
    var value: String
    var look: LightLook?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary)
                Text(title)
                Spacer()
                Text(value).foregroundStyle(.secondary)
                if let look { LookSwatch(look: look, size: 18) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct DesignRow: View {
    var look: LightLook
    var title: String
    var text: String
    var body: some View {
        HStack(spacing: 12) {
            LookSwatch(look: look, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Claude

struct ClaudeProView: View {
    @EnvironmentObject var engine: Engine
    @State private var hooks = ClaudeHooks.installedEvents

    var c: Binding<ClaudePro> { $engine.settings.premium.claude }
    var smart: Binding<SmartApp> {
        Binding(get: { engine.settings.smartApps[SmartApp.claudeBundle] ?? .claudeDefault },
                set: { engine.settings.smartApps[SmartApp.claudeBundle] = $0 })
    }

    var body: some View {
        Form {
            Section {
                PremiumHeader(title: "Claude", subtitle: "Know what Claude is doing without looking: working, needs you, done.",
                              icon: "sparkle", colours: [Color(hex: "#d97757"), Color(hex: "#ff3b1f")])
            }

            Section {
                Toggle("Light up while Claude is working", isOn: c.workingLight)
                if c.wrappedValue.workingLight {
                    LookRow(title: "Working", subtitle: "From when you send a message until the answer finishes", icon: "ellipsis.bubble", look: c.working)
                    Toggle("Only when Claude isn't the app in front", isOn: c.onlyWhenAway)
                    Picker("Turn off if an answer hasn't finished after", selection: c.timeoutMinutes) {
                        ForEach([2, 5, 10, 20, 30, 60], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    HStack {
                        Label(engine.claudeWorking.isEmpty ? "Claude is idle"
                              : "Claude is working" + (engine.claudeWorking.count > 1 ? " (\(engine.claudeWorking.count) sessions)" : ""),
                              systemImage: engine.claudeWorking.isEmpty ? "moon.zzz" : "bolt.fill")
                            .foregroundStyle(engine.claudeWorking.isEmpty ? Color.secondary : Color.orange)
                        Spacer()
                        Button("Try it") { engine.testClaudeWorking() }
                            .help("Shows the working light for 6 seconds, then the done alert")
                    }
                }
            } header: {
                Text("Working light")
            } footer: {
                Text("Flow Control adds a small hook to Claude Code's settings so it knows when you send a message and when an answer finishes. Works in the terminal and in the Claude app's Code tab. \(hooks.contains(.working) ? "Connected." : "Not connected yet: switch the working light on.")")
                    .help("Hooks in ~/.claude/settings.json: \(hooks.isEmpty ? "none" : hooks.map(\.hook).sorted().joined(separator: ", "))")
            }
            .disabled(!engine.settings.premium.enabled)

            BlinkAlertsSection(alerts: smart.alerts)

            ButtonPresetSection(bundle: SmartApp.claudeBundle,
                                rows: ClaudePro.buttonPreset.map { ($0.0, $0.1) } + [("Thumb wheel", "Scrolls the chat up and down")],
                                footer: "Works only while Claude is in front. Nothing is written to the mouse. To change single buttons, go to App features.") {
                ClaudePro.apply(to: &$0)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Claude")
        .onAppear { hooks = ClaudeHooks.installedEvents }
        .onChange(of: engine.settings.premium.claude.workingLight) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { hooks = ClaudeHooks.installedEvents } }
        .onChange(of: engine.settings.smartApps) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { hooks = ClaudeHooks.installedEvents } }
    }
}

// MARK: - Figma

struct FigmaProView: View {
    @EnvironmentObject var engine: Engine
    @State private var screenOK = ColourSampler.hasPermission
    @State private var holdToPan = false

    var f: Binding<FigmaPro> { $engine.settings.premium.figma }

    func look(_ t: FigmaTool) -> Binding<LightLook> {
        Binding(get: { engine.settings.premium.figma.look(t) }, set: { engine.settings.premium.figma.looks[t.rawValue] = $0 })
    }

    var body: some View {
        Form {
            Section {
                PremiumHeader(title: "Figma", subtitle: "The light shows your tool. Undo, redo and zoom on the mouse. Pick colours from anywhere.",
                              icon: "pencil.and.outline", colours: [Color(hex: "#f24e1e"), Color(hex: "#a259ff"), Color(hex: "#1abcfe"), Color(hex: "#0acf83")])
            }

            Section {
                Toggle("Light follows the tool", isOn: f.toolLight)
                if f.wrappedValue.toolLight {
                    LabeledContent("Tool now") {
                        HStack(spacing: 8) {
                            Image(systemName: engine.figmaTool.icon)
                            Text(engine.figmaTool.name).foregroundStyle(.secondary)
                            LookSwatch(look: engine.settings.premium.figma.look(engine.figmaTool), size: 18)
                        }
                    }
                }
            } header: {
                Text("Tool light")
            } footer: {
                Text("While Figma is in front, the light follows its tool shortcuts (V, F, R, P, T, H, C, I, or holding Space). Tools you click in the toolbar aren't seen. Typing in a text box doesn't change the light.")
            }
            .disabled(!engine.settings.premium.enabled)

            if f.wrappedValue.toolLight {
                Section("Tool looks") {
                    ForEach(FigmaTool.allCases) { t in
                        LookRow(title: t.name, subtitle: t.keys, icon: t.icon, look: look(t))
                    }
                    Button("Restore default looks") {
                        engine.settings.premium.figma.looks = FigmaPro().looks
                    }
                }
                .disabled(!engine.settings.premium.enabled)
            }

            Section {
                Toggle("Show the colour under the pointer while using the colour picker (I)", isOn: f.liveColour)
                Picker("Show a copied colour on the mouse for", selection: f.copyFlashSeconds) {
                    ForEach([2.0, 3, 5, 8], id: \.self) { Text("\(Int($0)) s").tag($0) }
                }
                HStack {
                    if screenOK {
                        Label("Screen Recording allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Label("Screen Recording permission needed", systemImage: "lock").foregroundStyle(.orange)
                    }
                    Spacer()
                    if !screenOK {
                        Button("Open Settings…") {
                            ColourSampler.requestPermission()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                        }
                    }
                    CopyColourButton().disabled(!screenOK)
                }
            } header: {
                Text("Colours from the screen")
            } footer: {
                Text("Flow Control reads only the pixel under the pointer, only when you pick a colour, and keeps nothing. Colours are copied as #RRGGBB. To copy with a mouse button: Buttons → Flow Control action → Copy colour under pointer.")
            }
            .disabled(!engine.settings.premium.enabled)
            .onAppear { screenOK = ColourSampler.hasPermission }
            .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
                if !screenOK { screenOK = ColourSampler.hasPermission; if screenOK { engine.syncLiveColour() } }
            }

            Section {
                Toggle("Use Back to pan: hold it and move the mouse", isOn: $holdToPan)
            } footer: {
                Text("Replaces undo on Back. To pan this way in other apps: App features → choose a button → Hold & move to pan.")
            }
            ButtonPresetSection(bundle: FigmaTool.bundle,
                                rows: (holdToPan ? [("Back (side)", "Hold & move to pan the canvas")] : [(FigmaPro.buttonPreset[0].0, FigmaPro.buttonPreset[0].1)])
                                    + [(FigmaPro.buttonPreset[1].0, FigmaPro.buttonPreset[1].1),
                                       ("Thumb wheel", "Zoom in and out (⌘ + scroll)"), ("Wheel click", "Unchanged: Figma's own pan")],
                                footer: "Works only while Figma is in front. Nothing is written to the mouse. To change single buttons, go to App features.") {
                FigmaPro.apply(to: &$0, holdToPan: holdToPan)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Figma")
        .onAppear { holdToPan = engine.settings.appFeatures[FigmaTool.bundle]?.back?.isPan ?? false }
    }
}

// MARK: - Focus timer

enum FocusClock {
    static func text(_ r: FocusRun?, now: Date = Date()) -> String {
        guard let r else { return "Off" }
        let left = Int(r.left(now).rounded(.up))
        let clock = String(format: "%d:%02d", left / 60, left % 60)
        if r.phase == .done { return "Time's up" }
        return "\(r.phase.rawValue) · \(clock)\(r.pausedLeft != nil ? " (paused)" : "")"
    }
}

struct FocusView: View {
    @EnvironmentObject var engine: Engine
    var f: Binding<FocusSettings> { $engine.settings.premium.focus }

    var body: some View {
        Form {
            Section {
                PremiumHeader(title: "Focus timer", subtitle: "Work in rounds. The light tells you when to stop, without a notification.",
                              icon: "timer", colours: [Color(hex: "#2f6bff"), Color(hex: "#00e5ff")])
            }

            Section {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    VStack(spacing: 10) {
                        Text(clock(ctx.date)).font(.system(size: 54, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text(phaseText).foregroundStyle(.secondary)
                        if let r = engine.focusRun, r.phase != .done {
                            ProgressView(value: progress(r, ctx.date)).frame(maxWidth: 320)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                HStack {
                    Spacer()
                    if engine.focusRun == nil {
                        Button { engine.startFocus() } label: { Label("Start focus", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Button { engine.pauseFocus() } label: {
                            Label { Text(engine.focusRun?.pausedLeft != nil ? "Resume" : "Pause") } icon: {
                                IconSwap(systemName: engine.focusRun?.pausedLeft != nil ? "play.fill" : "pause.fill")
                            }
                        }
                        Button { engine.skipFocusPhase() } label: { Label("Skip", systemImage: "forward.end.fill") }
                        Button(role: .destructive) { engine.stopFocus() } label: { Label("Stop", systemImage: "stop.fill") }
                    }
                    Spacer()
                }
            }
            .disabled(!engine.settings.premium.enabled)

            Section("Rounds") {
                Stepper("Focus: \(f.wrappedValue.focusMinutes) min", value: f.focusMinutes, in: 1...180)
                Stepper("Break: \(f.wrappedValue.breakMinutes) min", value: f.breakMinutes, in: 1...60)
                Stepper("Long break: \(f.wrappedValue.longBreakMinutes) min", value: f.longBreakMinutes, in: 1...120)
                Stepper("Long break after \(f.wrappedValue.rounds) rounds", value: f.rounds, in: 1...12)
                Stepper(f.wrappedValue.warnMinutes == 0 ? "No \"almost done\" light" : "\"Almost done\" light: last \(f.wrappedValue.warnMinutes) min",
                        value: f.warnMinutes, in: 0...30)
                Toggle("Start breaks and rounds automatically", isOn: f.autoContinue)
                Toggle("Play a sound when time's up", isOn: f.sound)
                Stepper("Show the time's-up light for \(Int(f.wrappedValue.doneSeconds)) s", value: f.doneSeconds, in: 2...60, step: 1)
            }

            Section {
                LookRow(title: "Focus", icon: "brain.head.profile", look: f.focus)
                LookRow(title: "Almost done", icon: "hourglass", look: f.warn)
                LookRow(title: "Break", icon: "cup.and.saucer", look: f.breakLook)
                LookRow(title: "Time's up", icon: "bell", look: f.done)
            } header: {
                Text("Looks")
            } footer: {
                Text("Put the timer on a mouse button: Buttons → Flow Control action → Start / stop focus timer. It's also in the menu bar.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Focus timer")
    }

    var phaseText: String {
        guard let r = engine.focusRun else { return "\(engine.settings.premium.focus.focusMinutes) min focus, then a \(engine.settings.premium.focus.breakMinutes) min break" }
        if r.phase == .done { return "Next: \(r.next?.rawValue ?? "Focus")" }
        return r.phase == .focus ? "Round \(r.round) of \(engine.settings.premium.focus.rounds)" : r.phase.rawValue
    }

    func clock(_ now: Date) -> String {
        guard let r = engine.focusRun else { return String(format: "%d:00", engine.settings.premium.focus.focusMinutes) }
        if r.phase == .done { return "Time's up" }
        let left = Int(r.left(now).rounded(.up))
        return String(format: "%d:%02d", left / 60, left % 60)
    }

    func progress(_ r: FocusRun, _ now: Date) -> Double {
        let f = engine.settings.premium.focus
        let total = Double(max(r.phase == .focus ? f.focusMinutes : (r.phase == .longBreak ? f.longBreakMinutes : f.breakMinutes), 1) * 60)
        return min(max(1 - r.left(now) / total, 0), 1)
    }
}

// MARK: - Icon swap

/// Cross-fades one SF Symbol into another on an infrequent state change (play → pause, copy → copied):
/// scale 0.25 → 1, opacity 0 → 1, blur 4 → 0, on a 0.3 s spring with no bounce.
/// With Reduce Motion on, a plain 150 ms opacity cross-fade.
struct IconSwap: View {
    var systemName: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {      // both icons share the spot while they cross-fade
            Image(systemName: systemName)
                .id(systemName)
                .transition(reduceMotion ? .opacity : .iconSwap)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.3, bounce: 0), value: systemName)
    }
}

private struct IconSwapEffect: ViewModifier {
    var hidden: Bool
    func body(content: Content) -> some View {
        content.scaleEffect(hidden ? 0.25 : 1).opacity(hidden ? 0 : 1).blur(radius: hidden ? 4 : 0)
    }
}

extension AnyTransition {
    static var iconSwap: AnyTransition {
        .modifier(active: IconSwapEffect(hidden: true), identity: IconSwapEffect(hidden: false))
    }
}

/// "Copy colour under pointer", which says what it copied for a moment afterwards.
struct CopyColourButton: View {
    @EnvironmentObject var engine: Engine
    @State private var shown: String?
    @State private var clear: DispatchWorkItem?

    var body: some View {
        Button { engine.copyColourUnderPointer() } label: {
            Label {
                Text(shown.map { "Copied \($0.uppercased())" } ?? "Copy colour under pointer").monospacedDigit()
            } icon: {
                IconSwap(systemName: shown == nil ? "eyedropper" : "checkmark")
            }
        }
        .onChange(of: engine.lastCopied) {
            guard let c = engine.lastCopied else { return }
            shown = c.hex
            clear?.cancel()
            let w = DispatchWorkItem { shown = nil }
            clear = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
        }
    }
}
