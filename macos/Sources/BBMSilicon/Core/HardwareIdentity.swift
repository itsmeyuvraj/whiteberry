import Foundation
import CryptoKit
import IOKit

/// Immutable hardware-backed identity derived from Apple Silicon IOKit platform identifiers.
///
/// The raw `IOPlatformSerialNumber` and `IOPlatformUUID` never leave the device.
/// Only the HKDF-SHA256-derived 8-character uppercase hexadecimal BBM PIN is broadcast.
public struct HardwareIdentity: Sendable, Equatable {
    public static let pinSalt = "BBM-SILICON-SALT-2026-V1"
    public static let pinInfo = "BBM-SILICON-PIN-v1"

    /// Immutable 8-character uppercase hex BBM PIN (e.g. "5392A46B").
    public let pin: String
    /// Formatted PIN for display (e.g. "5392-A46B").
    public var formattedPIN: String {
        guard pin.count == 8 else { return pin }
        let idx = pin.index(pin.startIndex, offsetBy: 4)
        return "\(pin[..<idx])-\(pin[idx...])"
    }
    /// Extended 32-char uppercase hex hardware fingerprint for security inspection.
    public let extendedFingerprint: String
    /// Source used for PIN derivation ("IOPlatformSerialNumber" or "IOPlatformUUID").
    public let identifierSource: String
    /// Apple Silicon Mac model identifier (e.g. "Mac15,3").
    public let hardwareModel: String
    /// Marketing chip / CPU description (e.g. "Apple M3 Pro").
    public let chipDescription: String
    /// Masked representation of the local hardware ID for on-device audit display only.
    public let maskedLocalIdentifier: String

    /// Reads Apple Silicon hardware metadata and deterministically derives the permanent BBM PIN.
    public static func current() -> HardwareIdentity {
        let serial = readIOPlatformString(key: kIOPlatformSerialNumberKey)
        let uuid = readIOPlatformString(key: kIOPlatformUUIDKey)

        let rawID: String
        let source: String
        if let serial, !serial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawID = serial
            source = "IOPlatformSerialNumber"
        } else if let uuid, !uuid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawID = uuid
            source = "IOPlatformUUID"
        } else {
            // Last-resort deterministic host fallback (only reached inside severely restricted sandboxes).
            rawID = Host.current().localizedName ?? "APPLE-SILICON-FALLBACK"
            source = "HostFallback"
        }

        let derived = derivePIN(from: rawID)
        let model = sysctlString("hw.model") ?? "Apple Silicon Mac"
        let chip = sysctlString("machdep.cpu.brand_string") ?? architectureDescription()

        return HardwareIdentity(
            pin: derived.pin,
            extendedFingerprint: derived.fingerprint,
            identifierSource: source,
            hardwareModel: model,
            chipDescription: chip,
            maskedLocalIdentifier: maskIdentifier(rawID)
        )
    }

    /// Exact HKDF-SHA256 derivation shared with `relay-server/internal/identity/pin.go`
    /// and verified by `protocol/test-vectors.json`.
    public static func derivePIN(from rawHardwareID: String) -> (pin: String, fingerprint: String) {
        let canonical = rawHardwareID
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let ikm = Data(canonical.utf8)
        let salt = Data(pinSalt.utf8)
        let info = Data(pinInfo.utf8)

        // HKDF-Extract: PRK = HMAC-SHA256(salt, IKM)
        let prkKey = SymmetricKey(data: salt)
        let prk = Data(HMAC<SHA256>.authenticationCode(for: ikm, using: prkKey))

        // HKDF-Expand (single 32-byte block): OKM = HMAC-SHA256(PRK, info || 0x01)
        var expandInput = info
        expandInput.append(0x01)
        let expandKey = SymmetricKey(data: prk)
        let okm = Data(HMAC<SHA256>.authenticationCode(for: expandInput, using: expandKey))

        let pin = okm.prefix(4).map { String(format: "%02X", $0) }.joined()
        let fingerprint = okm.prefix(16).map { String(format: "%02X", $0) }.joined()
        return (pin, fingerprint)
    }

    /// Deterministic BBM Channel PIN formatted as `C00XXXXX`.
    public static func deriveChannelPIN(creatorPIN: String, channelName: String, uniqueID: String = UUID().uuidString) -> String {
        let input = "BBM-CHANNEL-v1:\(creatorPIN.uppercased()):\(channelName):\(uniqueID)"
        let digest = SHA256.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02X", $0) }.joined()
        return "C00" + String(hex.prefix(5))
    }

    public static func isValidPIN(_ candidate: String) -> Bool {
        let upper = candidate.uppercased().replacingOccurrences(of: "-", with: "")
        guard upper.count == 8 else { return false }
        return upper.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) || (scalar.value >= 65 && scalar.value <= 70)
        }
    }

    public static func normalizePIN(_ candidate: String) -> String {
        candidate
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
    }

    /// Reads a string property from `IOPlatformExpertDevice`.
    private static func readIOPlatformString(key: String) -> String? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("IOPlatformExpertDevice")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let cfValue = IORegistryEntryCreateCFProperty(
            service,
            key as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }

        if let str = cfValue as? String {
            return str
        }
        return nil
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func architectureDescription() -> String {
        #if arch(arm64)
        return "Apple Silicon (arm64)"
        #else
        return "x86_64"
        #endif
    }

    private static func maskIdentifier(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleaned.count > 6 else { return String(repeating: "•", count: cleaned.count) }
        let start = cleaned.prefix(3)
        let end = cleaned.suffix(3)
        return "\(start)••••\(end)"
    }
}
