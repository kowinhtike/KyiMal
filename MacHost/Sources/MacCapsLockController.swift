import CoreGraphics
import Foundation
import IOKit
import IOKit.hidsystem

/// Controls the Mac's real Caps Lock latch.
///
/// Posting a virtual key 57 event only creates a normal key event; it does not
/// toggle the HID modifier lock or the keyboard LED. IOHIDSystem owns that
/// state, so the tablet's virtual Caps Lock has to go through this API to
/// behave like the physical key.
enum MacCapsLockController {
    /// kIOHIDCapsLockState from IOHIDParameter.h.
    private static let selector: Int32 = 0x00000001
    /// IOHIDSystem's modifier-lock user client. Type 0 is rejected by macOS.
    private static let userClientType: UInt32 = 1

    /// The HID system state is the same flag the physical keyboard and the
    /// window server use. Reading it through CGEventSource is immediate and
    /// avoids a stale IOHIDSystem user-client snapshot.
    static func isEnabled() -> Bool {
        CGEventSource.flagsState(.hidSystemState).contains(.maskAlphaShift)
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        guard let connection = openConnection() else { return false }
        defer { IOServiceClose(connection) }

        let status = IOHIDSetModifierLockState(connection, selector, enabled)
        guard status == KERN_SUCCESS else {
            NSLog("Kyi Mal: IOHIDSetModifierLockState failed with \(status)")
            return false
        }
        return true
    }

    private static func openConnection() -> io_connect_t? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOHIDSystem")
        )
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var connection: io_connect_t = IO_OBJECT_NULL
        guard IOServiceOpen(service, mach_task_self_, userClientType, &connection) == KERN_SUCCESS else {
            return nil
        }
        return connection
    }
}
