import Foundation
import CryptoKit
import Security

/// Manages the device's persistent Ed25519 signing key, X25519 key-agreement key,
/// optional Secure Enclave P-256 hardware-binding attestation, and E2EE AES-256-GCM envelopes.
public final class CryptoEngine: @unchecked Sendable {
    private static let signingKeyAccount = "com.bbmsilicon.identity.ed25519"
    private static let agreementKeyAccount = "com.bbmsilicon.identity.x25519"
    private static let enclaveKeyAccount = "com.bbmsilicon.identity.secure_enclave_p256"
    private static let serviceName = "BBMSiliconIdentity"

    public let signingPrivateKey: Curve25519.Signing.PrivateKey
    public let agreementPrivateKey: Curve25519.KeyAgreement.PrivateKey
    public let secureEnclaveActive: Bool
    public let keyWasFreshlyProvisioned: Bool

    public var signingPublicKeyBase64: String {
        signingPrivateKey.publicKey.rawRepresentation.base64EncodedString()
    }

    public var agreementPublicKeyBase64: String {
        agreementPrivateKey.publicKey.rawRepresentation.base64EncodedString()
    }

    /// Short human-comparable safety number fingerprint for a remote contact's Ed25519 key.
    public static func safetyNumber(localPIN: String, localPubKeyB64: String, remotePIN: String, remotePubKeyB64: String) -> String {
        let pair: [(String, String)] = [(localPIN, localPubKeyB64), (remotePIN, remotePubKeyB64)]
            .sorted { $0.0 < $1.0 }
        let transcript = "BBM-SAFETY-v1|\(pair[0].0)|\(pair[0].1)|\(pair[1].0)|\(pair[1].1)"
        let digest = SHA256.hash(data: Data(transcript.utf8))
        let hex = digest.prefix(12).map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { offset in
            let s = hex.index(hex.startIndex, offsetBy: offset)
            let e = hex.index(s, offsetBy: min(4, hex.count - offset))
            return String(hex[s..<e])
        }.joined(separator: " ")
    }

    public init() {
        var freshlyProvisioned = false

        if let existingSign = Self.loadKeyData(account: Self.signingKeyAccount),
           let signKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: existingSign) {
            self.signingPrivateKey = signKey
        } else {
            let newKey = Curve25519.Signing.PrivateKey()
            Self.saveKeyData(newKey.rawRepresentation, account: Self.signingKeyAccount)
            self.signingPrivateKey = newKey
            freshlyProvisioned = true
        }

        if let existingAgree = Self.loadKeyData(account: Self.agreementKeyAccount),
           let agreeKey = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: existingAgree) {
            self.agreementPrivateKey = agreeKey
        } else {
            let newKey = Curve25519.KeyAgreement.PrivateKey()
            Self.saveKeyData(newKey.rawRepresentation, account: Self.agreementKeyAccount)
            self.agreementPrivateKey = newKey
            freshlyProvisioned = true
        }

        self.secureEnclaveActive = Self.ensureSecureEnclaveBinding()
        self.keyWasFreshlyProvisioned = freshlyProvisioned
    }

    /// Signs the WebSocket / LAN challenge-response transcript using Ed25519.
    public func signAuthChallenge(pin: String, nonce: String, timestampMs: Int64) throws -> String {
        let transcript = "BBM-AUTH-v1|\(pin)|\(nonce)|\(timestampMs)"
        let sig = try signingPrivateKey.signature(for: Data(transcript.utf8))
        return sig.base64EncodedString()
    }

    /// Encrypts and signs a 1-on-1 message envelope using X25519 + HKDF-SHA256 + AES-256-GCM + Ed25519.
    public func encryptEnvelope(
        plaintext: Data,
        messageID: String,
        senderPIN: String,
        recipientPIN: String,
        recipientAgreementPubKeyB64: String,
        timestampMs: Int64
    ) throws -> EncryptedEnvelope {
        guard let recipientPubData = Data(base64Encoded: recipientAgreementPubKeyB64) else {
            throw CryptoEngineError.invalidPublicKey
        }
        let recipientPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: recipientPubData)
        let sharedSecret = try agreementPrivateKey.sharedSecretFromKeyAgreement(with: recipientPub)

        let salt = Self.randomBytes(count: 16)
        let info = Data("BBM-SILICON-E2EE-v1|\(senderPIN)|\(recipientPIN)|\(messageID)".utf8)
        let symmetricKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )

        let sealed = try AES.GCM.seal(plaintext, using: symmetricKey)
        guard let combined = sealed.combined else {
            throw CryptoEngineError.encryptionFailed
        }
        let ciphertextB64 = combined.base64EncodedString()
        let sigTranscript = "BBM-SIG-v1|\(messageID)|\(senderPIN)|\(recipientPIN)|\(timestampMs)|\(ciphertextB64)"
        let sig = try signingPrivateKey.signature(for: Data(sigTranscript.utf8))

        return EncryptedEnvelope(
            salt: salt.base64EncodedString(),
            ciphertext: ciphertextB64,
            signature: sig.base64EncodedString(),
            algorithm: "X25519-HKDF-AES256GCM-ED25519"
        )
    }

    /// Verifies the sender's Ed25519 signature and decrypts an incoming E2EE envelope.
    public func decryptEnvelope(
        _ envelope: EncryptedEnvelope,
        messageID: String,
        senderPIN: String,
        recipientPIN: String,
        senderSigningPubKeyB64: String,
        senderAgreementPubKeyB64: String,
        timestampMs: Int64
    ) throws -> Data {
        guard let signPubData = Data(base64Encoded: senderSigningPubKeyB64),
              let agreePubData = Data(base64Encoded: senderAgreementPubKeyB64),
              let salt = Data(base64Encoded: envelope.salt),
              let combined = Data(base64Encoded: envelope.ciphertext),
              let sig = Data(base64Encoded: envelope.signature) else {
            throw CryptoEngineError.invalidEnvelope
        }

        let signPub = try Curve25519.Signing.PublicKey(rawRepresentation: signPubData)
        let sigTranscript = "BBM-SIG-v1|\(messageID)|\(senderPIN)|\(recipientPIN)|\(timestampMs)|\(envelope.ciphertext)"
        guard signPub.isValidSignature(sig, for: Data(sigTranscript.utf8)) else {
            throw CryptoEngineError.invalidSignature
        }

        let agreePub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: agreePubData)
        let sharedSecret = try agreementPrivateKey.sharedSecretFromKeyAgreement(with: agreePub)
        let info = Data("BBM-SILICON-E2EE-v1|\(senderPIN)|\(recipientPIN)|\(messageID)".utf8)
        let symmetricKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )

        let box = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(box, using: symmetricKey)
    }

    /// Encrypts an attachment blob (voice note, image, document) with a fresh AES-256-GCM key.
    public static func encryptBlob(_ data: Data) throws -> (ciphertext: Data, keyB64: String, sha256Hex: String) {
        let key = SymmetricKey(size: .bits256)
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else {
            throw CryptoEngineError.encryptionFailed
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let keyData = key.withUnsafeBytes { Data($0) }
        return (combined, keyData.base64EncodedString(), digest)
    }

    public static func decryptBlob(_ ciphertext: Data, keyB64: String) throws -> Data {
        guard let keyData = Data(base64Encoded: keyB64) else {
            throw CryptoEngineError.invalidEnvelope
        }
        let key = SymmetricKey(data: keyData)
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: key)
    }

    // MARK: - Keychain & Secure Enclave

    private static func saveKeyData(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private static func loadKeyData(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    /// Creates/verifies a non-exportable Secure Enclave P-256 binding key on Apple Silicon.
    private static func ensureSecureEnclaveBinding() -> Bool {
        guard SecureEnclave.isAvailable else { return false }
        if let existing = loadKeyData(account: enclaveKeyAccount),
           (try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: existing)) != nil {
            return true
        }
        guard let key = try? SecureEnclave.P256.Signing.PrivateKey() else {
            return false
        }
        saveKeyData(key.dataRepresentation, account: enclaveKeyAccount)
        return true
    }

    private static func randomBytes(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }
}

public struct EncryptedEnvelope: Codable, Sendable, Equatable {
    public let salt: String
    public let ciphertext: String
    public let signature: String
    public let algorithm: String
}

public enum CryptoEngineError: Error, LocalizedError {
    case invalidPublicKey
    case encryptionFailed
    case invalidEnvelope
    case invalidSignature

    public var errorDescription: String? {
        switch self {
        case .invalidPublicKey: return "Invalid peer public key."
        case .encryptionFailed: return "Failed to seal encrypted payload."
        case .invalidEnvelope: return "Malformed encrypted message envelope."
        case .invalidSignature: return "Ed25519 signature verification failed — possible tampering!"
        }
    }
}
