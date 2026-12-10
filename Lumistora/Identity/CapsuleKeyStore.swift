//
//  CapsuleKeyStore.swift
//  Lumistora
//
//  Manages this device's long-term X25519 key pair used for end-to-end encrypted
//  capsule sharing. The private key is generated on device and stored in the
//  Keychain (device-only, not iCloud-synced) and never leaves the device. The
//  public key is published to the Lumistora user directory so other users can
//  encrypt capsules to it. See CapsuleCrypto for the wrap/unwrap primitives.
//

import Foundation
import Security
import CryptoKit

enum CapsuleKeyStoreError: Error, LocalizedError {
    case keychainFailure(OSStatus)
    case corruptKey

    var errorDescription: String? {
        switch self {
        case .keychainFailure: return "Could not access the secure key store."
        case .corruptKey: return "Your encryption key is corrupted. Re-create it in Account settings."
        }
    }
}

/// Thread-safe accessor for the device identity keypair.
final class CapsuleKeyStore {
    static let shared = CapsuleKeyStore()
    private init() {}

    private let service = "com.lumistora.e2e"
    private let account = "capsule.identity.x25519.privateKey"
    private let lock = NSLock()

    // MARK: - Public API

    /// Returns the existing private key or generates + persists a new one.
    func loadOrCreatePrivateKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        lock.lock(); defer { lock.unlock() }
        if let existing = try readPrivateKey() { return existing }
        let key = Curve25519.KeyAgreement.PrivateKey()
        try storePrivateKey(key)
        return key
    }

    /// The device public key, base64url-encoded for publishing to the directory.
    func publicKeyBase64URL() throws -> String {
        let key = try loadOrCreatePrivateKey()
        return key.publicKey.rawRepresentation.base64URLEncodedString()
    }

    /// True once a keypair exists on this device.
    var hasKey: Bool {
        (try? readPrivateKey()) != nil
    }

    /// Removes the keypair (used on account deletion / sign-out cleanup).
    func deleteKey() {
        lock.lock(); defer { lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Decodes a peer's published base64url public key.
    static func publicKey(fromBase64URL string: String) throws -> Curve25519.KeyAgreement.PublicKey {
        guard let data = Data(base64URLEncoded: string) else { throw CapsuleKeyStoreError.corruptKey }
        return try Curve25519.KeyAgreement.PublicKey(rawRepresentation: data)
    }

    // MARK: - Keychain plumbing

    private func readPrivateKey() throws -> Curve25519.KeyAgreement.PrivateKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw CapsuleKeyStoreError.keychainFailure(status)
        }
        do {
            return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
        } catch {
            throw CapsuleKeyStoreError.corruptKey
        }
    }

    private func storePrivateKey(_ key: Curve25519.KeyAgreement.PrivateKey) throws {
        let data = key.rawRepresentation
        // Remove any stale item first so this is an upsert.
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)

        var attributes = base
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw CapsuleKeyStoreError.keychainFailure(status) }
    }
}
