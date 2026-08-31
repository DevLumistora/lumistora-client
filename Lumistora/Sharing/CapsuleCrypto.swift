//
//  CapsuleCrypto.swift
//  Lumistora
//
//  End-to-end encryption for shared capsules. The symmetric key is generated on
//  device, used to seal the capsule bundle with AES-256-GCM, and transmitted
//  only inside the share-link fragment — never to any server. See
//  backend/capsule-service/PROTOCOL.md for the wire format.
//

import Foundation
import CryptoKit

enum CapsuleCryptoError: Error, LocalizedError {
    case sealFailed
    case openFailed
    case integrityMismatch
    case badKey
    case keyWrapFailed
    case keyUnwrapFailed

    var errorDescription: String? {
        switch self {
        case .sealFailed: return "Could not encrypt the capsule."
        case .openFailed: return "Could not decrypt this capsule."
        case .integrityMismatch: return "The downloaded capsule failed its integrity check."
        case .badKey: return "The capsule key is invalid."
        case .keyWrapFailed: return "Could not secure the capsule for the recipient."
        case .keyUnwrapFailed: return "Could not unlock this capsule. It may not be addressed to you."
        }
    }
}

/// The opaque, per-recipient wrapped content key. Mirrors the backend
/// `wrappedKey` envelope in `backend/capsule-service/PROTOCOL.md`:
/// `epk` = ephemeral X25519 public key, `n` = AES-GCM nonce, `ct` = ciphertext+tag.
/// The server stores this but can never open it.
struct WrappedKey: Codable, Equatable {
    let epk: String
    let n: String
    let ct: String
}

/// Stateless AES-256-GCM helpers plus URL-safe key encoding.
enum CapsuleCrypto {

    /// Additional authenticated data binds ciphertext to our format/version.
    private static let aad = Data("SCAP1".utf8)

    /// Generates a fresh 256-bit key for a single share.
    static func newKey() -> SymmetricKey {
        SymmetricKey(size: .bits256)
    }

    /// Seals `plaintext`. The returned blob is `nonce(12) || ciphertext || tag(16)`
    /// — exactly what the server stores and the receiver downloads.
    static func seal(_ plaintext: Data, with key: SymmetricKey) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: aad)
        guard let combined = sealed.combined else { throw CapsuleCryptoError.sealFailed }
        return combined
    }

    /// Opens a `nonce || ciphertext || tag` blob produced by `seal`.
    static func open(_ blob: Data, with key: SymmetricKey) throws -> Data {
        do {
            let box = try AES.GCM.SealedBox(combined: blob)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw CapsuleCryptoError.openFailed
        }
    }

    /// SHA-256 of a blob, lowercase hex — used as an integrity checksum end to end.
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Directed key wrapping (hybrid X25519 → HKDF → AES-GCM)

    /// Info string that binds the derived wrap key to this app + scheme version.
    private static let wrapInfo = Data("lumistora/keywrap/v1".utf8)

    /// Wraps a capsule content key so that ONLY `recipientPublicKey`'s owner can
    /// recover it. Uses an ephemeral X25519 key + ECDH + HKDF + AES-256-GCM. The
    /// share id is authenticated (AAD) so a wrapped key can't be replayed onto a
    /// different share.
    static func wrapKey(
        _ contentKey: SymmetricKey,
        to recipientPublicKey: Curve25519.KeyAgreement.PublicKey,
        shareId: String
    ) throws -> WrappedKey {
        do {
            let ephemeral = Curve25519.KeyAgreement.PrivateKey()
            let shared = try ephemeral.sharedSecretFromKeyAgreement(with: recipientPublicKey)
            let wrapKey = shared.hkdfDerivedSymmetricKey(
                using: SHA256.self, salt: Data(), sharedInfo: wrapInfo, outputByteCount: 32)

            let ckData = contentKey.withUnsafeBytes { Data($0) }
            let sealed = try AES.GCM.seal(ckData, using: wrapKey,
                                          authenticating: Data(shareId.utf8))
            return WrappedKey(
                epk: ephemeral.publicKey.rawRepresentation.base64URLEncodedString(),
                n: Data(sealed.nonce).base64URLEncodedString(),
                ct: (sealed.ciphertext + sealed.tag).base64URLEncodedString())
        } catch {
            throw CapsuleCryptoError.keyWrapFailed
        }
    }

    /// Unwraps a content key addressed to us, using our long-term private key and
    /// the sender's ephemeral public key carried in the envelope.
    static func unwrapKey(
        _ wrapped: WrappedKey,
        using privateKey: Curve25519.KeyAgreement.PrivateKey,
        shareId: String
    ) throws -> SymmetricKey {
        do {
            guard
                let epkData = Data(base64URLEncoded: wrapped.epk),
                let nonceData = Data(base64URLEncoded: wrapped.n),
                let ctData = Data(base64URLEncoded: wrapped.ct)
            else { throw CapsuleCryptoError.keyUnwrapFailed }

            let ephemeralPublic = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: epkData)
            let shared = try privateKey.sharedSecretFromKeyAgreement(with: ephemeralPublic)
            let wrapKey = shared.hkdfDerivedSymmetricKey(
                using: SHA256.self, salt: Data(), sharedInfo: wrapInfo, outputByteCount: 32)

            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: nonceData),
                ciphertext: ctData.dropLast(16),
                tag: ctData.suffix(16))
            let ckData = try AES.GCM.open(box, using: wrapKey, authenticating: Data(shareId.utf8))
            guard ckData.count == 32 else { throw CapsuleCryptoError.keyUnwrapFailed }
            return SymmetricKey(data: ckData)
        } catch {
            throw CapsuleCryptoError.keyUnwrapFailed
        }
    }
}

// MARK: - Base64URL (no padding) helpers

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URLEncoded string: String) {
        var s = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let pad = s.count % 4
        if pad > 0 { s += String(repeating: "=", count: 4 - pad) }
        self.init(base64Encoded: s)
    }
}
