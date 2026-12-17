// Modified by WattLens Community for offline vendor data. See Vendor/LICENSE.
import Foundation

/// WattLens Community uses the BSD-licensed USB ID Repository for names only.
public enum VendorDB {
    public static func name(for vendorID: Int) -> String? {
        if vendorID == 0 {
            return "No vendor reported"
        }
        // 0xFFFF is the USB-PD spec-defined "no vendor ID assigned"
        // sentinel (PID forced to 0). Surface that neutrally rather
        // than letting it look unregistered.
        if vendorID == 0xFFFF {
            return "No vendor ID assigned (USB-PD spec sentinel)"
        }
        return CableDB.vendorName(vid: vendorID)
    }

    /// Returns "Apple (0x05AC)" if known, else "0x05AC".
    public static func label(for vendorID: Int) -> String {
        if vendorID == 0 { return "No vendor reported" }
        if let n = name(for: vendorID) {
            return "\(n) (0x\(String(format: "%04X", vendorID)))"
        }
        return "0x\(String(format: "%04X", vendorID))"
    }
}
