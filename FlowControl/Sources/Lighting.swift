import Foundation

// Lighting architecture
// ---------------------
// Base (Amkette's own model, stored on the mouse and working without this app):
//   • one lighting effect (opcode 6) with brightness / speed / direction
//   • eight DPI-level colours (opcode 3); the Steady effect shows the active level's colour
//
// Flow Control adds layers on top. The highest active layer decides what the light shows:
//   4. Editing     the colour you're changing in Flow Control, live, for a moment after each change
//   3. Smart       a custom animation for the app in front (Smart app lighting), while it plays
//  2½. Premium     Claude working, focus timer, Figma tool (Premium.swift), in the order you choose
//   2. App colour  a solid colour for the app in front (only apps that have one)
//   1. Mouse       the base lighting above
//
// Every layer resolves to a `LightTarget`. `LightDriver` remembers what the mouse was last told and
// sends only the difference, because each write is saved to the mouse's memory.

enum LightLayer: String {
    case mouse = "Mouse lighting", app = "App colour", premium = "Premium", animation = "Smart lighting", preview = "Editing"
}

/// What the light should show.
struct LightTarget: Equatable {
    var effect: LightEffect
    var brightness: Int
    var speed: Int
    var reverse: Bool
    /// The eight DPI-level colour slots. Steady shows the slot of the active level, so a solid colour is eight equal slots.
    var slots: [String]
    var layer: LightLayer
    var label: String
    /// The colour a solid layer means to show. With the DPI indicator on, only the active level's slot
    /// holds it; the other slots keep their level colours so a DPI press still flashes the new level.
    var colour: String?

    init(effect: LightEffect, brightness: Int, speed: Int, reverse: Bool, slots: [String], layer: LightLayer, label: String) {
        self.effect = effect
        // Parameters an effect ignores are zeroed so they never cause a write.
        self.brightness = effect.usesBrightness ? min(max(brightness, 1), 4) : 0
        self.speed = effect.usesSpeed ? min(max(speed, 1), 3) : 0
        self.reverse = effect.usesDirection && reverse
        var s = slots.map { $0.lowercased() }
        while s.count < 8 { s.append("#000000") }
        self.slots = Array(s.prefix(8))
        self.layer = layer
        self.label = label
    }

    static func solid(_ hex: String, brightness: Int, layer: LightLayer, label: String) -> LightTarget {
        var t = LightTarget(effect: .steady, brightness: brightness, speed: 0, reverse: false,
                            slots: Array(repeating: hex, count: 8), layer: layer, label: label)
        t.colour = hex.lowercased()
        return t
    }

    /// A solid colour that keeps the DPI indicator working: `hex` goes in the active level's slot only.
    static func solid(_ hex: String, activeLevel: Int, levelColours: [String], brightness: Int, layer: LightLayer, label: String) -> LightTarget {
        var slots = levelColours
        while slots.count < 8 { slots.append(hex) }
        if (0..<8).contains(activeLevel) { slots[activeLevel] = hex }
        var t = LightTarget(effect: .steady, brightness: brightness, speed: 0, reverse: false, slots: slots, layer: layer, label: label)
        t.colour = hex.lowercased()
        return t
    }

    /// Same light on the mouse (label and layer don't matter).
    static func == (a: LightTarget, b: LightTarget) -> Bool {
        a.effect == b.effect && a.brightness == b.brightness && a.speed == b.speed && a.reverse == b.reverse
            && (!a.effect.usesPalette || a.slots == b.slots)
    }

    var isSolid: Bool { effect == .steady && (colour != nil || Set(slots).count == 1) }
}

/// Writes lighting to the mouse. All state lives on `queue` (the serial HID queue).
final class LightDriver: @unchecked Sendable {
    private struct Effect: Equatable { var effect: LightEffect; var brightness: Int; var speed: Int; var reverse: Bool }

    private let mouse: MouseDevice
    private let queue: DispatchQueue
    private var effect: Effect?        // what the mouse was last told (nil = unknown)
    private var slots: [String]?

    init(mouse: MouseDevice, queue: DispatchQueue) {
        self.mouse = mouse
        self.queue = queue
    }

    /// Forget what the mouse shows: after wake, reconnect, or anything else that may have changed it.
    func invalidate() {
        queue.async { self.effect = nil; self.slots = nil }
    }

    /// Brings the mouse to `target` with the fewest writes. `done(ok, what was written)`.
    func apply(_ t: LightTarget, done: @escaping (Bool, [String]) -> Void) {
        queue.async {
            var wrote: [String] = []
            var ok = true
            let want = Effect(effect: t.effect, brightness: t.brightness, speed: t.speed, reverse: t.reverse)
            // Leaving an animated effect: the mouse sometimes misses that write and keeps animating
            // (seen 2026-11-25, stuck in Marquee), so it's sent again after the colours.
            let leavingAnimation = self.effect.map { $0.effect != .steady && $0.effect != .off } ?? true
            var confirm = false
            if want != self.effect {
                if self.mouse.setLighting(t.effect, brightness: max(t.brightness, 1), speed: max(t.speed, 1), reverse: t.reverse) {
                    self.effect = want
                    wrote.append("effect \(t.effect.name)")
                    confirm = leavingAnimation && (t.effect == .steady || t.effect == .off)
                } else { ok = false }
                usleep(120_000)       // back-to-back commands are where writes went missing
            }
            // Colours only show in Steady and Breathing; for other effects the write waits until one returns.
            if ok, t.effect.usesPalette, t.slots != self.slots {
                if self.mouse.setPalette(t.slots.map { RGB(hex: $0) ?? .black }) {
                    self.slots = t.slots
                    wrote.append(t.isSolid ? (t.colour ?? t.slots[0]) : (Set(t.slots).count == 1 ? t.slots[0] : "level colours"))
                } else { ok = false }
            }
            if ok, confirm {
                usleep(150_000)
                _ = self.mouse.setLighting(t.effect, brightness: max(t.brightness, 1), speed: max(t.speed, 1), reverse: t.reverse)
            }
            done(ok, wrote)
        }
    }


}
