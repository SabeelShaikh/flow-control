import Foundation
import IOKit.hid

/// Listens to the mouse's own input reports (not the system cursor), so it knows which physical
/// button was pressed even when the button is mapped to a keyboard shortcut.
///   • Button page 1…5 → left, right, wheel click, back, forward
///   • Wheel / AC Pan → main wheel, thumb wheel
///   • Keyboard / consumer keys from the mouse → whichever button is mapped to that key
/// The DPI button is handled on the mouse itself; the engine sees it as a DPI level change.
final class ButtonWatcher {
    enum Event {
        case button(Int, Bool)        // button id − 1, down?
        case wheel(Int)               // 2 = main wheel (pulse), 7 / 8 = thumb wheel direction
        case key(usage: Int, down: Bool)
        case consumer(usage: Int, down: Bool)
    }

    private var manager: IOHIDManager?
    var onEvent: ((Event) -> Void)?

    func start() {
        guard manager == nil else { return }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(m, [kIOHIDVendorIDKey: MouseDevice.vendorID] as CFDictionary)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(m, { ctx, _, _, value in
            guard let ctx else { return }
            Unmanaged<ButtonWatcher>.fromOpaque(ctx).takeUnretainedValue().handle(value)
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = m
    }

    func stop() {
        guard let m = manager else { return }
        IOHIDManagerRegisterInputValueCallback(m, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = nil
    }

    private func handle(_ value: IOHIDValue) {
        let el = IOHIDValueGetElement(value)
        let page = Int(IOHIDElementGetUsagePage(el))
        let usage = Int(IOHIDElementGetUsage(el))
        let v = IOHIDValueGetIntegerValue(value)
        switch (page, usage) {
        case (0x09, 1...5):
            // HID button numbers → our button ids (1 left, 2 right, 3 wheel click, 4 forward, 5 back)
            let id = [1: 0, 2: 1, 3: 2, 4: 4, 5: 3][usage]!
            onEvent?(.button(id, v != 0))
        case (0x01, 0x38):                         // vertical wheel
            if v != 0 { onEvent?(.wheel(2)) }
        case (0x0C, 0x238):                        // AC Pan: the thumb wheel
            if v != 0 { onEvent?(.wheel(v > 0 ? 8 : 7)) }
        case (0x07, 4...231):                      // keyboard keys sent by a remapped button
            onEvent?(.key(usage: usage, down: v != 0))
        case (0x0C, 1...0x3FF) where usage != 0x238:
            onEvent?(.consumer(usage: usage, down: v != 0))
        default:
            break
        }
    }
}
