import Foundation
import IOKit.hid

// Button mapping, macros, DPI, performance and status. Layouts from ../PROTOCOL.md.
// Only opcodes 1–8, 15, 16, 17 are ever sent.

// MARK: - Button actions

enum ButtonAction: Codable, Hashable {
    case mouse(UInt8)                                 // 0x10 bitmask: 1 L, 2 R, 4 M, 8 Back, 16 Forward, 32 wheel up, 64 wheel down
    case fire(interval: UInt8, count: UInt8)          // 0x30
    case dpi(UInt8)                                   // 0x40: 1 cycle, 2 up, 3 down
    case dpiLock(UInt8)                               // 0x50: n → 100 + 100·n DPI
    case special(UInt8)                               // 0x60: 0 disabled, 1 mode switch, 4 lighting toggle, 6/7 tilt, 8 show desktop
    case key(mods: UInt8, usage: UInt8)               // 0x70: mods 1 ⌃, 2 ⇧, 4 ⌥, 8 ⌘
    case media(UInt16)                                // 0x80: consumer usage
    case macro(id: UUID, mode: MacroMode, repeat: UInt8) // 0x90

    func code(buttonID: Int) -> [UInt8] {
        switch self {
        case .mouse(let m): [0x10, m, 0]
        case .fire(let i, let c): [0x30, max(i, 5), c]
        case .dpi(let d): [0x40, d, 0]
        case .dpiLock(let n): [0x50, n, 0]
        case .special(let s): [0x60, s, 0]
        case .key(let m, let u): [0x70, m, u]
        case .media(let u): [0x80, UInt8(u & 0xFF), UInt8(u >> 8)]
        case .macro(_, let mode, let r): [0x90, (mode.rawValue << 4) | UInt8(buttonID & 0x0F), mode == .times ? max(r, 1) : 0]
        }
    }

    func title(macros: [Macro]) -> String {
        switch self {
        case .mouse(let m): Self.mouseNames[m] ?? "Mouse button"
        case .fire(let i, let c): c == 0 ? "Rapid fire (\(i))" : "Fire ×\(c) (\(i))"
        case .dpi(let d): ["", "DPI cycle", "DPI up", "DPI down"][Int(min(d, 3))]
        case .dpiLock(let n): "DPI lock \(100 + 100 * Int(n))"
        case .special(let s): Self.specialNames[s] ?? "Special"
        case .key(let m, let u): KeyNames.combo(mods: m, usage: u)
        case .media(let u): Self.mediaNames[u] ?? "Media key"
        case .macro(let id, let mode, let r):
            "Macro: \(macros.first { $0.id == id }?.name ?? "missing") (\(mode == .times ? "×\(r)" : mode.name.lowercased()))"
        }
    }

    var isLeftClick: Bool { self == .mouse(1) }

    static let mouseNames: [UInt8: String] = [1: "Left click", 2: "Right click", 4: "Middle click", 8: "Back", 16: "Forward", 32: "Scroll up", 64: "Scroll down"]
    static let specialNames: [UInt8: String] = [0: "Disabled", 1: "Connection mode switch", 4: "Lighting on/off", 6: "Tilt left", 7: "Tilt right", 8: "Show desktop"]
    static let mediaNames: [UInt16: String] = [0xCD: "Play / pause", 0xB5: "Next track", 0xB6: "Previous track", 0xB7: "Stop",
                                               0xE2: "Mute", 0xE9: "Volume up", 0xEA: "Volume down", 0x192: "Calculator",
                                               0x183: "Media player", 0x18A: "Mail"]
    /// The web app's "Text Office" shortcuts, with ⌘ instead of Ctrl for macOS.
    static let presets: [(String, ButtonAction)] = [
        ("Copy ⌘C", .key(mods: 8, usage: 6)), ("Paste ⌘V", .key(mods: 8, usage: 25)), ("Cut ⌘X", .key(mods: 8, usage: 27)),
        ("Select all ⌘A", .key(mods: 8, usage: 4)), ("Undo ⌘Z", .key(mods: 8, usage: 29)), ("Redo ⇧⌘Z", .key(mods: 10, usage: 29)),
        ("New ⌘N", .key(mods: 8, usage: 17)), ("Open ⌘O", .key(mods: 8, usage: 18)), ("Save ⌘S", .key(mods: 8, usage: 22)),
        ("Print ⌘P", .key(mods: 8, usage: 19)), ("Find ⌘F", .key(mods: 8, usage: 9)), ("Close tab ⌘W", .key(mods: 8, usage: 26)),
        ("Switch app ⌘Tab", .key(mods: 8, usage: 43)), ("Mission Control ⌃↑", .key(mods: 1, usage: 82)),
        ("Screenshot area ⇧⌘4", .key(mods: 10, usage: 33)),
    ]

    /// Factory defaults (web app template), ids 1…10.
    static let factory: [ButtonAction] = [.mouse(1), .mouse(2), .mouse(4), .mouse(16), .mouse(8),
                                          .special(1), .dpi(1), .special(6), .special(7), .special(8)]
    static let buttonNames = ["Left button", "Right button", "Wheel click", "Forward (side)", "Back (side)",
                              "Mode button (⇅)", "DPI button", "Thumb wheel: scroll left", "Thumb wheel: scroll right", "Thumb-rest button"]
}

enum MacroMode: UInt8, Codable, CaseIterable, Hashable {
    case whileHeld = 1, times = 2, untilKey = 4
    var name: String {
        switch self {
        case .whileHeld: "While held"
        case .times: "Repeat N times"
        case .untilKey: "Until any key"
        }
    }
}

// MARK: - Macro encoding

extension Macro {
    /// 3 bytes per record: [(up ? 0x80 : 0) | type | delayHi, delayLo, code]. Delay = wait after the action.
    func encoded() -> [UInt8] {
        var out: [[UInt8]] = []
        for e in events {
            switch e.kind {
            case .delay:
                // Folded into the previous key/button record's 12-bit delay (what the web app does on save).
                guard var last = out.last, ![0x40, 0x50].contains(last[0] & 0x70) else { continue }
                let d = min(((Int(last[0] & 0x0F) << 8) | Int(last[1])) + max(e.delayMs, 0), 4095)
                last[0] = (last[0] & 0xF0) | UInt8(d >> 8); last[1] = UInt8(d & 0xFF)
                out[out.count - 1] = last
            case .moveX, .moveY:
                let v = Int8(clamping: min(max(e.code, -127), 127))
                guard v != 0 else { continue }
                out.append([e.kind == .moveX ? 0x40 : 0x50, 0, UInt8(bitPattern: v)])
            case .down, .up:
                let delay = min(max(e.delayMs, 0), 4095)
                var type: UInt8
                let code: UInt8
                switch e.code {
                case 224...231: type = 0x20; code = 1 << UInt8(e.code & 7)
                case 240...244: type = 0x10; code = 1 << UInt8(e.code & 7)
                case 1..<145: type = 0x30; code = UInt8(e.code)
                default: continue
                }
                if e.kind == .up { type |= 0x80 }
                out.append([type | UInt8((delay >> 8) & 0x0F), UInt8(delay & 0xFF), code])
            }
        }
        return out.flatMap { $0 }
    }
}

// MARK: - Performance

struct Performance: Codable, Equatable {
    var dpiLevels: [Int] = [800, 1600, 2400, 3200, 4800, 6400]
    var dpiCurrent: Int = 3
    var pollingRate: UInt8 = 1        // 8 125 Hz, 4 250, 2 500, 1 1000, 17 2k, 18 4k, 20 8k
    var liftOff: UInt8 = 2            // mm
    var sleepMinutes: Int = 1
    var wakeOnMove = true
    /// Power flag 3, labelled "turn off lighting on movement" by Amkette, whose app always sends 0.
    /// Tested 2026-11-25: 0, 1 and 255 all leave the idle light-off unchanged, so it stays at Amkette's 0.
    var lightsOffOnMove = false
    var angleSnap = false
    var motionSync = true
    var rippleControl = false

    static let rates: [(UInt8, String)] = [(8, "125 Hz"), (4, "250 Hz"), (2, "500 Hz"), (1, "1000 Hz"), (17, "2000 Hz"), (18, "4000 Hz"), (20, "8000 Hz")]
    static func rank(_ code: UInt8) -> Int { [8: 0, 4: 1, 2: 2, 1: 3, 17: 4, 18: 5, 20: 6][code] ?? 3 }
}

struct DeviceStatus: Equatable {
    var link: UInt8
    var dpiLevel: Int
    var pollingRate: UInt8
    var battery: Int
    var charging: Bool
    var full: Bool
    var maxRate: UInt8
    var sensor: UInt8

    var sensorName: String { [0x11: "PAW3311", 0x95: "PAW3395", 0x50: "PAW3950", 0x20: "PAW3220", 0x12: "PAW3212", 0x09: "PAW3809",
                              0x03: "Instant S203", 0x06: "S205", 0x70: "OM70"][sensor] ?? String(format: "0x%02x", sensor) }
    var maxDPI: Int { [0x11: 12000, 0x95: 26000, 0x50: 30000, 0x20: 8000, 0x12: 4800, 0x09: 6000, 0x03: 6400, 0x06: 12800, 0x70: 30000][sensor] ?? 6400 }
    var dpiStep: Int { sensor == 0x95 || sensor == 0x50 ? 50 : 100 }
}

// MARK: - Device commands

extension MouseDevice {
    func setButtons(_ actions: [ButtonAction]) -> Bool {
        precondition(actions.count == 10)
        let order = [0, 1, 2, 4, 3, 5, 6, 7, 8]   // ids 1,2,3,5,4,6,7,8,9 (4 and 5 swapped)
        var a: [UInt8] = [1, nextSeq(), 0x02]
        for i in order { a += actions[i].code(buttonID: i + 1) }
        guard send(a) else { return false }
        usleep(150_000)
        return send([1, nextSeq(), 0x12] + actions[9].code(buttonID: 10))
    }

    /// Erases all macros, then uploads each (button id, macro) pair in 25-byte chunks.
    func uploadMacros(_ bound: [(buttonID: Int, macro: Macro)]) -> Bool {
        guard send([17, nextSeq(), 1, 255], fill: 0) else { return false }
        usleep(100_000)
        for (bid, macro) in bound {
            let data = macro.encoded()
            guard !data.isEmpty else { continue }
            let chunks = stride(from: 0, to: data.count, by: 25).map { Array(data[$0..<min($0 + 25, data.count)]) }
            guard chunks.count <= 15 else { return false }
            for (i, chunk) in chunks.enumerated() {
                let head: [UInt8] = [16, nextSeq(), UInt8((i << 4) & 0xF0) | UInt8(chunks.count & 0x0F), UInt8(1 + chunk.count), UInt8(bid)]
                guard send(head + chunk, fill: 0) else { return false }
                usleep(120_000)
            }
        }
        return true
    }

    func setDPI(levels: [Int], current: Int, step: Int) -> Bool {
        let n = min(max(levels.count, 1), 7)
        let mask = UInt8((1 << n) - 1)
        func table(_ axis: UInt8) -> [UInt8] {
            var p: [UInt8] = [2, nextSeq(), axis, UInt8(min(max(current, 0), n - 1)), mask]
            for i in 0..<8 {
                if i < n {
                    let v = max(levels[i] / step - 1, 0)
                    p += [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
                } else { p += [0xFF, 0xFF] }
            }
            return p
        }
        guard send(table(0x02)) else { return false }
        usleep(200_000)
        return send(table(0x12))
    }

    func setPerformance(_ p: Performance) -> Bool {
        var ok = send([4, nextSeq(), 1, p.pollingRate], fill: 0)
        usleep(100_000)
        ok = send([5, nextSeq(), 1, min(max(p.liftOff, 1), 2)]) && ok
        usleep(100_000)
        ok = send([7, nextSeq(), 1, UInt8(min(max(p.sleepMinutes, 1), 15)), p.wakeOnMove ? 1 : 0, p.lightsOffOnMove ? 1 : 0]) && ok
        usleep(100_000)
        ok = send([8, nextSeq(), 1, p.angleSnap ? 1 : 0, p.motionSync ? 1 : 0, p.rippleControl ? 1 : 0]) && ok
        return ok
    }

    /// Power settings only (opcode 7): sleep after N minutes, wake on movement, lights off while moving.
    func setPower(_ p: Performance) -> Bool {
        send([7, nextSeq(), 1, UInt8(min(max(p.sleepMinutes, 1), 15)), p.wakeOnMove ? 1 : 0, p.lightsOffOnMove ? 1 : 0])
    }

    func factoryReset() -> Bool { send([15, nextSeq(), 1, 255]) }

    /// Sets the 8 DPI-level colours individually (Steady shows the active level's colour).
    func setPalette(_ colours: [RGB]) -> Bool {
        var head: [UInt8] = [3, nextSeq(), 1]
        for i in 0..<8 { let c = i < colours.count ? colours[i] : .black; head += [c.r, c.g, c.b] }
        return send(head)
    }

    /// Asks for status (GET feature 5) and waits for input report 4.
    /// The callback context and buffer live for the whole process: IOKit keeps calling a registered
    /// callback on later reads, so they must never be freed.
    func readStatus() -> DeviceStatus? {
        statusLock.lock(); defer { statusLock.unlock() }
        guard let dev = device(), IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return nil }
        defer { IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone)) }
        StatusSink.shared.data = nil
        IOHIDDeviceRegisterInputReportCallback(dev, StatusSink.buffer, 64, { _, _, _, _, id, report, len in
            guard id == 4, len >= 9 else { return }
            StatusSink.shared.data = Array(UnsafeBufferPointer(start: report, count: len))
        }, nil)
        guard let rl = CFRunLoopGetCurrent() else { return nil }
        IOHIDDeviceScheduleWithRunLoop(dev, rl, CFRunLoopMode.defaultMode.rawValue)
        defer {
            IOHIDDeviceUnscheduleFromRunLoop(dev, rl, CFRunLoopMode.defaultMode.rawValue)
            IOHIDDeviceRegisterInputReportCallback(dev, StatusSink.buffer, 64, nil, nil)
        }
        var fb = [UInt8](repeating: 0, count: 32); var len = CFIndex(32)
        _ = fb.withUnsafeMutableBufferPointer { IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, 5, $0.baseAddress!, &len) }
        let deadline = Date().addingTimeInterval(0.35)
        while StatusSink.shared.data == nil && Date() < deadline { CFRunLoopRunInMode(.defaultMode, 0.05, true) }
        guard var d = StatusSink.shared.data, d.count >= 9 else { return nil }
        if d.first == 4 { d.removeFirst() }   // macOS includes the report ID
        guard d.count >= 9 else { return nil }
        return DeviceStatus(link: d[0], dpiLevel: Int(d[1]), pollingRate: d[2], battery: Int(d[3]),
                            charging: d[4] == 1, full: d[4] == 2, maxRate: d[7], sensor: d[8])
    }
}

private let statusLock = NSLock()

final class StatusSink: @unchecked Sendable {
    static let shared = StatusSink()
    static let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)   // never freed
    var data: [UInt8]?
}

// MARK: - Key names / macOS key codes → HID usages

enum KeyNames {
    static let usageNames: [UInt8: String] = {
        var m: [UInt8: String] = [:]
        for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() { m[UInt8(4 + i)] = String(c) }
        for (i, c) in "1234567890".enumerated() { m[UInt8(30 + i)] = String(c) }
        for i in 0..<12 { m[UInt8(58 + i)] = "F\(i + 1)" }
        for i in 0..<7 { m[UInt8(104 + i)] = "F\(i + 13)" }
        let extra: [UInt8: String] = [40: "↩", 41: "Esc", 42: "⌫", 43: "⇥", 44: "Space", 45: "-", 46: "=", 47: "[", 48: "]", 49: "\\",
                                      51: ";", 52: "'", 53: "`", 54: ",", 55: ".", 56: "/", 57: "⇪", 74: "Home", 75: "Page Up", 76: "⌦",
                                      77: "End", 78: "Page Down", 79: "→", 80: "←", 81: "↓", 82: "↑", 84: "Num /", 85: "Num *", 86: "Num -",
                                      87: "Num +", 88: "Num ↩", 98: "Num 0", 99: "Num .",
                                      224: "⌃", 225: "⇧", 226: "⌥", 227: "⌘", 228: "Right ⌃", 229: "Right ⇧", 230: "Right ⌥", 231: "Right ⌘"]
        for i in 0..<9 { m[UInt8(89 + i)] = "Num \(i + 1)" }
        m.merge(extra) { $1 }
        return m
    }()

    static func name(_ usage: Int) -> String {
        switch usage {
        case 240: "Left click"; case 241: "Right click"; case 242: "Middle click"
        default: usageNames[UInt8(clamping: usage)] ?? "Key \(usage)"
        }
    }

    static func combo(mods: UInt8, usage: UInt8) -> String {
        var s = ""
        if mods & 1 != 0 { s += "⌃" }
        if mods & 4 != 0 { s += "⌥" }
        if mods & 2 != 0 { s += "⇧" }
        if mods & 8 != 0 { s += "⌘" }
        return s + (usage == 0 ? "" : name(Int(usage)))
    }

    /// macOS virtual key code → HID keyboard usage.
    static let fromMac: [UInt16: UInt8] = [
        0: 4, 11: 5, 8: 6, 2: 7, 14: 8, 3: 9, 5: 10, 4: 11, 34: 12, 38: 13, 40: 14, 37: 15, 46: 16, 45: 17, 31: 18, 35: 19,
        12: 20, 15: 21, 1: 22, 17: 23, 32: 24, 9: 25, 13: 26, 7: 27, 16: 28, 6: 29,
        18: 30, 19: 31, 20: 32, 21: 33, 23: 34, 22: 35, 26: 36, 28: 37, 25: 38, 29: 39,
        36: 40, 53: 41, 51: 42, 48: 43, 49: 44, 27: 45, 24: 46, 33: 47, 30: 48, 42: 49, 41: 51, 39: 52, 50: 53, 43: 54, 47: 55, 44: 56, 57: 57,
        122: 58, 120: 59, 99: 60, 118: 61, 96: 62, 97: 63, 98: 64, 100: 65, 101: 66, 109: 67, 103: 68, 111: 69,
        105: 104, 107: 105, 113: 106, 106: 107, 64: 108, 79: 109, 80: 110,
        115: 74, 116: 75, 117: 76, 119: 77, 121: 78, 124: 79, 123: 80, 125: 81, 126: 82,
        75: 84, 67: 85, 78: 86, 69: 87, 76: 88, 83: 89, 84: 90, 85: 91, 86: 92, 87: 93, 88: 94, 89: 95, 91: 96, 92: 97, 82: 98, 65: 99,
    ]
    /// macOS modifier key codes → HID modifier usages (224…231).
    static let modifierFromMac: [UInt16: Int] = [59: 224, 56: 225, 58: 226, 55: 227, 62: 228, 60: 229, 61: 230, 54: 231]
}
