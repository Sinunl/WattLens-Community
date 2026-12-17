// Modified by WattLens Community for offline vendor data. See Vendor/LICENSE.
import Foundation

/// Heuristic flags raised against a cable's e-marker data. We trust the
/// e-marker by design, so wording is hedged: "looks unusual," never "this
/// cable is fake." A blank vendor ID in particular reads as a calm note
/// when the rest of the e-marker is well-formed (see `zeroVendorID`); it
/// only escalates to a warning when other capability data is inconsistent.
public struct CableTrustReport: Hashable {
    public let flags: [TrustFlag]

    public var isEmpty: Bool { flags.isEmpty }

    public init(flags: [TrustFlag]) {
        self.flags = flags
    }

    /// Build a report from an SOP' / SOP'' e-marker identity. Returns an
    /// empty report when no flags fire so callers can decide whether to
    /// render anything.
    ///
    /// - Parameters:
    ///   - identity: the cable's e-marker (SOP' / SOP'') Discover Identity.
    ///   - partner: retained for API compatibility. Community VID names
    ///     do not establish a partner's registration or a cable's origin.
    public init(identity: USBPDSOP, partner: USBPDSOP? = nil) {
        guard identity.endpoint == .sopPrime || identity.endpoint == .sopDoublePrime else {
            self.flags = []
            return
        }

        // The e-marker endpoint can be present with no identity VDOs read: a
        // connection at 3A or below, with no Thunderbolt, never wakes the
        // e-marker, so its vendor ID parses as 0 with no capability data. That
        // is "not read on this connection", not a blank or suspicious cable,
        // and there is nothing to judge. Emit no flags so we don't fire a
        // false zeroVendorID warning. A genuinely zeroed cable still carries
        // its VDOs (a populated ID header and Cable VDO), so it is unaffected.
        guard !identity.vdos.isEmpty else {
            self.flags = []
            return
        }

        // Belt and braces for issue #542. The flag catalogue below judges
        // cable e-marker data, and a VCONN-powered device's VDOs are not
        // that, so there is nothing here to judge. Strict `isCable`, not the
        // looser `identifiesAsCable` heuristic: the point is to exclude
        // responders that positively declare a non-cable product type.
        guard identity.idHeader?.isCable == true else {
            self.flags = []
            return
        }

        var collected: [TrustFlag] = []
        // No official registry in this edition. Presence or absence of a
        // name in the community list says nothing about VID registration.
        if identity.vendorID == 0 {
            let corroborated = identity.cableVDO?.decodeWarnings.isEmpty == true
            collected.append(.zeroVendorID(corroborated: corroborated))
        }

        if let cv = identity.cableVDO {
            for warning in cv.decodeWarnings {
                switch warning {
                case .reservedSpeedEncoding(let bits):
                    collected.append(.reservedSpeedEncoding(bits))
                case .reservedCurrentEncoding(let bits):
                    collected.append(.reservedCurrentEncoding(bits))
                case .reservedCableLatencyEncoding(let bits):
                    collected.append(.reservedCableLatencyEncoding(bits))
                case .invalidVDOVersion(let bits):
                    collected.append(.invalidVDOVersion(bits))
                case .invalidCableTermination(let bits):
                    collected.append(.invalidCableTermination(bits))
                case .eprClaimedWithLowMaxVoltage:
                    collected.append(.eprClaimedWithLowMaxVoltage)
                }
            }
        }

        self.flags = collected
    }
}

public enum TrustFlag: Hashable {
    /// How strongly a flag should read. A `.warning` is a real "this looks
    /// unusual" signal; a `.note` is neutral, informational context that
    /// happens to live in the same list (so the UI can render it calmly
    /// rather than as an alarm).
    public enum Severity: Hashable {
        case note
        case warning
    }

    /// E-marker present but vendor ID is zero. Many genuine cables ship
    /// without a USB-IF vendor ID, so this is not a fault on its own. The
    /// associated `corroborated` flag is true when the cable still presents
    /// a well-formed Cable VDO (real capability bits, no decode warnings):
    /// in that case the blank ID is a calm `.note`. When the VDO is missing
    /// or malformed, `corroborated` is false and the flag reads as a
    /// `.warning`, since a blank ID alongside bad capability data is the
    /// shape worth a closer look.
    ///
    /// Note: the spec-defined sentinel `0xFFFF` (vendor opted out of
    /// USB-IF registration) is intentionally NOT a TrustFlag: it's
    /// allowed by the PD spec, so flagging it as a warning would be
    /// misleading. It's surfaced via VendorDB / the cable report instead.
    case zeroVendorID(corroborated: Bool)

    /// Cable VDO speed field uses a reserved bit pattern (5, 6, or 7).
    /// Real e-marker chips shouldn't emit reserved values.
    case reservedSpeedEncoding(Int)

    /// Cable VDO current field uses the reserved bit pattern (3).
    case reservedCurrentEncoding(Int)

    /// Cable VDO cable-latency field uses a reserved value. Bounds depend
    /// on cable type (passive: 0000 / 1001..1111; active: 0000 /
    /// 1011..1111).
    case reservedCableLatencyEncoding(Int)

    /// Cable VDO Version (bits 23..21) is a value the spec marks as
    /// Invalid for this cable type.
    case invalidVDOVersion(Int)

    /// Cable Termination (bits 12..11) is a value the spec marks as
    /// Invalid for this cable type.
    case invalidCableTermination(Int)

    /// Passive cable claims EPR Capable but reports only 20V Max VBUS.
    /// The two fields contradict each other: EPR requires 48V or 50V.
    case eprClaimedWithLowMaxVoltage

    /// How strongly this flag should read in the UI. Everything is a
    /// `.warning` except the explicitly neutral notes.
    public var severity: Severity {
        switch self {
        case .zeroVendorID(let corroborated):
            // A blank vendor ID next to a well-formed capability word is
            // overwhelmingly a genuine no-VID cable, so it reads as a calm
            // note. A blank ID with a missing or malformed VDO keeps the
            // warning.
            return corroborated ? .note : .warning
        default:
            return .warning
        }
    }

    /// Short identifier suitable for JSON output. Stable across releases.
    public var code: String {
        switch self {
        case .zeroVendorID: return "zeroVendorID"
        case .reservedSpeedEncoding: return "reservedSpeedEncoding"
        case .reservedCurrentEncoding: return "reservedCurrentEncoding"
        case .reservedCableLatencyEncoding: return "reservedCableLatencyEncoding"
        case .invalidVDOVersion: return "invalidVDOVersion"
        case .invalidCableTermination: return "invalidCableTermination"
        case .eprClaimedWithLowMaxVoltage: return "eprClaimedWithLowMaxVoltage"
        }
    }

    /// One-line headline for UI surfacing.
    public var title: String {
        switch self {
        case .zeroVendorID:
            return String(localized: "E-marker reports no vendor identity", bundle: _coreLocalizedBundle)
        case .reservedSpeedEncoding:
            return String(localized: "E-marker uses a reserved data-speed value", bundle: _coreLocalizedBundle)
        case .reservedCurrentEncoding:
            return String(localized: "E-marker uses a reserved current-rating value", bundle: _coreLocalizedBundle)
        case .reservedCableLatencyEncoding:
            return String(localized: "E-marker uses a reserved cable-latency value", bundle: _coreLocalizedBundle)
        case .invalidVDOVersion:
            return String(localized: "E-marker uses an invalid VDO version", bundle: _coreLocalizedBundle)
        case .invalidCableTermination:
            return String(localized: "E-marker uses an invalid cable-termination value", bundle: _coreLocalizedBundle)
        case .eprClaimedWithLowMaxVoltage:
            return String(localized: "E-marker claims EPR support but reports only 20V max VBUS", bundle: _coreLocalizedBundle)
        }
    }

    /// Longer hedged explanation, safe to show next to the title.
    public var detail: String {
        switch self {
        case .zeroVendorID:
            return String(localized: "This cable's e-marker doesn't report a vendor ID, which is common on genuine cables. It's only worth a closer look if the cable's other capability data is also inconsistent.", bundle: _coreLocalizedBundle)
        case .reservedSpeedEncoding(let bits):
            return String(localized: "The cable's e-marker reports speed value \(bits), which is reserved by the USB-PD spec. Real e-marker chips should not emit reserved values.", bundle: _coreLocalizedBundle)
        case .reservedCurrentEncoding(let bits):
            return String(localized: "The cable's e-marker reports current value \(bits), which is reserved by the USB-PD spec. Real e-marker chips should not emit reserved values.", bundle: _coreLocalizedBundle)
        case .reservedCableLatencyEncoding(let bits):
            return String(localized: "The cable's e-marker reports cable-latency value \(bits), which is reserved by the USB-PD spec for this cable type. Real e-marker chips should not emit reserved values.", bundle: _coreLocalizedBundle)
        case .invalidVDOVersion(let bits):
            return String(localized: "The cable's e-marker reports VDO version \(bits), which is reserved or marked Invalid by the USB-PD spec for this cable type. Real e-marker silicon should not emit Invalid version values.", bundle: _coreLocalizedBundle)
        case .invalidCableTermination(let bits):
            return String(localized: "The cable's e-marker reports cable termination \(bits), which the USB-PD spec marks as Invalid for this cable type. Mis-flashed e-markers commonly disagree with the cable's actual physical wiring here.", bundle: _coreLocalizedBundle)
        case .eprClaimedWithLowMaxVoltage:
            return String(localized: "The cable's e-marker advertises EPR Capable, but reports its Max VBUS Voltage as 20V. EPR operation needs 48V or 50V VBUS, so the two fields contradict each other.", bundle: _coreLocalizedBundle)
        }
    }
}
