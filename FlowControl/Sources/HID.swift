// HID transport for the Amkette XS Flow Plus.
//
// Protocol (from Amkette's WebHID configurator, see ../PROTOCOL.md):
//   Feature report 6, 31 data bytes: [cmd, seq, 1, checksum, payload..., padding]
//   checksum = (6 + sum of the 30 bytes before insertion) & 0xFF, inserted at index 3.
//   Ack: GET feature report 6, byte[1] == 1 means success.

import Foundation
import IOKit.hid

enum Link: String { case cable = "USB-C cable", receiver = "2.4G receiver" }

final class MouseDevice {
    static let vendorID = 1267            // 0x04F3
    static let cablePID = 622
    static let receiverPID = 623
    private static let reportID: CFIndex = 6

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var seq: UInt8 = UInt8.random(in: 1...200)
    private let lock = NSLock()
    var onLog: ((String) -> Void)?

    init() {
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: Self.vendorID] as CFDictionary)
    }

    private func pid(_ d: IOHIDDevice) -> Int { IOHIDDeviceGetProperty(d, kIOHIDProductIDKey as CFString) as? Int ?? 0 }

    /// The vendor interface (32-byte feature reports). Prefers the cable: when the mouse is
    /// plugged in it ignores commands sent through the receiver.
    func device() -> IOHIDDevice? {
        guard let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return nil }
        let candidates = set.filter { d in
            let feat = IOHIDDeviceGetProperty(d, kIOHIDMaxFeatureReportSizeKey as CFString) as? Int ?? 0
            return [Self.cablePID, Self.receiverPID].contains(pid(d)) && feat >= 32
        }
        return candidates.first { pid($0) == Self.cablePID } ?? candidates.first { pid($0) == Self.receiverPID }
    }

    var link: Link? {
        guard let d = device() else { return nil }
        return pid(d) == Self.cablePID ? .cable : .receiver
    }

    static var hasPermission: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }
    static func requestPermission() { _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }

    func nextSeq() -> UInt8 { seq = seq &+ 1; if seq == 0 { seq = 1 }; return seq }

    static func packet(_ head: [UInt8], fill: UInt8) -> [UInt8] {
        var b = head
        while b.count < 30 { b.append(fill) }
        let sum = b.reduce(6) { ($0 + Int($1)) & 0xFF }
        b.insert(UInt8(sum), at: 3)
        return b
    }

    /// Sends one command and waits for the mouse's ack. Thread-safe (serialised).
    @discardableResult
    func send(_ head: [UInt8], fill: UInt8 = 0xFF, retries: Int = 3) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let dev = device() else { onLog?("mouse not found"); return false }
        let r0 = IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone))
        guard r0 == kIOReturnSuccess else {
            let why: String
            switch r0 {
            case kIOReturnNotPermitted: why = "allow Input Monitoring for Flow Control"
            case kIOReturnNotReady: why = "the mouse isn't answering (asleep, or connected by Bluetooth)"
            default: why = "unexpected error"
            }
            onLog?("can't open mouse (\(String(format: "0x%08x", r0))): \(why)")
            return false
        }
        defer { IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone)) }
        for attempt in 1...retries {
            var cmd = head
            if attempt > 1 && cmd.count > 1 { cmd[1] = nextSeq() }
            let data = [UInt8(Self.reportID)] + Self.packet(cmd, fill: fill)
            let r = data.withUnsafeBufferPointer {
                IOHIDDeviceSetReport(dev, kIOHIDReportTypeFeature, Self.reportID, $0.baseAddress!, $0.count)
            }
            if r != kIOReturnSuccess { onLog?("send failed: \(String(format: "0x%08x", r))") }
            for _ in 0..<60 {
                usleep(10_000)
                if ack(dev) { return true }
            }
            usleep(150_000)
        }
        onLog?("no ack for command \(head.first ?? 0)")
        return false
    }

    private func ack(_ dev: IOHIDDevice) -> Bool {
        var buf = [UInt8](repeating: 0, count: 32)
        var len = CFIndex(buf.count)
        let r = buf.withUnsafeMutableBufferPointer {
            IOHIDDeviceGetReport(dev, kIOHIDReportTypeFeature, Self.reportID, $0.baseAddress!, &len)
        }
        return r == kIOReturnSuccess && len > 1 && buf[1] == 1
    }

    // MARK: Lighting

    /// Sets all 8 DPI-level colours — what Steady lighting shows.
    func setColour(_ c: RGB) -> Bool {
        var head: [UInt8] = [3, nextSeq(), 1]
        for _ in 0..<8 { head += [c.r, c.g, c.b] }
        return send(head)
    }

    func setLighting(_ effect: LightEffect, brightness: Int, speed: Int, reverse: Bool = false) -> Bool {
        let b = UInt8(min(max(brightness, 1), 4)) << 4
        let s = UInt8(min(max(speed, 1), 3))
        let bs = (effect.usesBrightness ? b : 0) | (effect.usesSpeed ? s : 0)
        return send([6, nextSeq(), 1, 255, effect.rawValue, bs, reverse && effect.usesDirection ? 1 : 0])
    }
}

struct RGB: Equatable, Codable {
    var r: UInt8, g: UInt8, b: UInt8
    static let black = RGB(r: 0, g: 0, b: 0)

    init(r: UInt8, g: UInt8, b: UInt8) { self.r = r; self.g = g; self.b = b }

    init?(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(r: UInt8(v >> 16 & 0xFF), g: UInt8(v >> 8 & 0xFF), b: UInt8(v & 0xFF))
    }

    var hex: String { String(format: "#%02x%02x%02x", r, g, b) }
}

enum LightEffect: UInt8, CaseIterable, Identifiable, Codable {
    case off = 0, rainbowFlow = 1, breathing = 2, steady = 3, neon = 4, marquee = 5, rainbowSteady = 6, wave = 7
    var id: UInt8 { rawValue }
    var name: String {
        switch self {
        case .off: "Off"
        case .rainbowFlow: "Rainbow flow"
        case .breathing: "Breathing"
        case .steady: "Steady"
        case .neon: "Neon"
        case .marquee: "Marquee"
        case .rainbowSteady: "Rainbow steady"
        case .wave: "Rainbow wave"
        }
    }
    var usesBrightness: Bool { self == .steady || self == .rainbowSteady }
    var usesSpeed: Bool { [.rainbowFlow, .breathing, .neon, .marquee, .wave].contains(self) }
    var usesDirection: Bool { self == .rainbowFlow }
    /// Only Steady shows the custom (per-app / progress) colour.
    var showsCustomColour: Bool { self == .steady }
    /// Effects that take their colour from the DPI-level colour table (cmd 3): Steady, and Breathing
    /// (PROTOCOL.md: likely; Flow Control writes the table for both).
    var usesPalette: Bool { self == .steady || self == .breathing }
}
