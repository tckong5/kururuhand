import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import IOKit.pwr_mgt

/// Uses the real system cursor: posting a CGEvent really moves the pointer (needs the Accessibility permission)
class Mouse {
    private let source = CGEventSource(stateID: .hidSystemState)

    init() {
        // By default macOS locks the real trackpad for 0.25 s after every posted event.
        // Zero lets a person fight for the cursor.
        source?.localEventsSuppressionInterval = 0
    }

    var location: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    func move(to p: CGPoint) {
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    func click(at p: CGPoint, count: Int64 = 1) async {
        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                           mouseCursorPosition: p, mouseButton: .left)
        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                         mouseCursorPosition: p, mouseButton: .left)
        down?.setIntegerValueField(.mouseEventClickState, value: count)
        up?.setIntegerValueField(.mouseEventClickState, value: count)
        down?.post(tap: .cghidEventTap)
        try? await Task.sleep(nanoseconds: 60_000_000)
        up?.post(tap: .cghidEventTap)
    }

    /// Pastes through the clipboard, which also works for Chinese, then restores it
    func paste(_ text: String) async {
        let pb = NSPasteboard.general, old = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)
        press(Move.Key(code: UInt16(kVK_ANSI_V), command: true))
        try? await Task.sleep(nanoseconds: 500_000_000)
        pb.clearContents()
        if let old { pb.setString(old, forType: .string) }
    }

    /// Negative = scroll down (usually). If it goes the wrong way, flip the sign in Settings.scrollLines.
    func scroll(lines: Int32) {
        CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1,
                wheel1: lines, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    func press(_ key: Move.Key) {
        var flags: CGEventFlags = []
        if key.command { flags.insert(.maskCommand) }
        if key.shift { flags.insert(.maskShift) }
        if key.option { flags.insert(.maskAlternate) }
        if key.control { flags.insert(.maskControl) }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key.code), keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }
}

/// Keeps the display and the Mac awake while the hand works
final class KeepAwake {
    private var id: IOPMAssertionID = 0
    private(set) var active = false

    func set(_ on: Bool) {
        if on && !active {
            active = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Kururuhand is working" as CFString, &id) == kIOReturnSuccess
        } else if !on && active {
            IOPMAssertionRelease(id)
            active = false
        }
    }
}
