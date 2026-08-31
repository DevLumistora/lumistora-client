//
//  ProfileManager.swift
//  Lumistora
//
//  Owns the user's public identity: the Telegram-style @username and the E2E
//  public key published to the Lumistora directory. The username is the
//  shareable handle other users type to send you a capsule. The private key lives
//  only in the Keychain (see CapsuleKeyStore); the directory stores the matching
//  public key so senders can end-to-end-encrypt to you.
//

import Foundation
import FirebaseAuth
import FirebaseFirestore

@MainActor
final class ProfileManager: ObservableObject {
    static let shared = ProfileManager()
    private init() {}

    @Published private(set) var username: String?
    /// True once the user has claimed a handle (and can send/receive capsules).
    var hasUsername: Bool { !(username ?? "").isEmpty }

    private let db = Firestore.firestore()

    // MARK: - Username rules (mirror the server so the UI can validate instantly)

    private static let usernameRegex = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]{4,31}$")
    private static let reserved: Set<String> = [
        "admin", "administrator", "root", "support", "help", "info", "contact",
        "lumistora", "lumi", "team", "staff", "moderator", "mod", "system",
        "security", "abuse", "report", "official", "api", "null", "undefined", "me",
        "you", "everyone", "all", "anonymous", "user", "users", "test", "capsule",
    ]

    enum UsernameValidation: Equatable {
        case valid(String)   // normalized handle
        case invalid(String) // reason

        var normalized: String? { if case let .valid(u) = self { return u }; return nil }
    }

    static func validate(_ raw: String) -> UsernameValidation {
        let normalized = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if normalized.isEmpty { return .invalid("Choose a username.") }
        let range = NSRange(normalized.startIndex..., in: normalized)
        guard usernameRegex.firstMatch(in: normalized, range: range) != nil else {
            return .invalid("5–32 chars, start with a letter, and use only a–z, 0–9 or _.")
        }
        if reserved.contains(normalized) { return .invalid("That username is reserved.") }
        return .valid(normalized)
    }

    // MARK: - Lifecycle

    /// Restores the handle for the signed-in account and makes sure the directory
    /// carries this device's current public key. Safe to call on every launch and
    /// after auth changes.
    func syncFromServer() async {
        guard let uid = Auth.auth().currentUser?.uid,
              Auth.auth().currentUser?.isAnonymous == false else {
            username = nil
            return
        }
        do {
            let snap = try await db.collection("users").document(uid).getDocument()
            let serverUsername = snap.data()?["username"] as? String
            let serverPublicKey = snap.data()?["publicKey"] as? String
            username = serverUsername

            // On a fresh device the Keychain key is new, so republish it under the
            // existing handle (idempotent server-side) to keep the directory current.
            if let handle = serverUsername, !handle.isEmpty {
                let localKey = try CapsuleKeyStore.shared.publicKeyBase64URL()
                if serverPublicKey != localKey {
                    _ = try? await register(username: handle,
                                            displayName: Auth.auth().currentUser?.displayName)
                }
            }
            cacheLocally(username)
        } catch {
            // Non-fatal: fall back to whatever we cached locally.
            username = cachedUsername()
        }
    }

    // MARK: - Registration

    /// Availability check for the setup UI (also runs the server-side check).
    func checkAvailability(_ handle: String) async -> Bool {
        guard case let .valid(normalized) = Self.validate(handle) else { return false }
        do {
            let resp: UsernameCheckResponse = try await BackendClient.shared.get(
                "v1/username/check", query: [URLQueryItem(name: "u", value: normalized)])
            return resp.available
        } catch {
            return false
        }
    }

    /// Claims/updates the handle and publishes this device's public key. Requires
    /// a durable (non-anonymous) session.
    @discardableResult
    func register(username handle: String, displayName: String?) async throws -> String {
        guard case let .valid(normalized) = Self.validate(handle) else {
            throw ProfileError.invalidUsername
        }
        let publicKey = try CapsuleKeyStore.shared.publicKeyBase64URL()
        let resp: RegisterResponse = try await BackendClient.shared.post(
            "v1/register",
            body: RegisterRequest(username: normalized, publicKey: publicKey,
                                  displayName: displayName))
        username = resp.username
        cacheLocally(resp.username)
        AnalyticsService.shared.log(.usernameSet)
        return resp.username
    }

    /// Resolves a recipient handle to their routing info + public key for sending.
    func lookup(_ handle: String) async throws -> UserLookupResponse {
        guard case let .valid(normalized) = Self.validate(handle) else {
            throw ProfileError.invalidUsername
        }
        return try await BackendClient.shared.get(
            "v1/users/lookup", query: [URLQueryItem(name: "u", value: normalized)])
    }

    // MARK: - Cleanup

    func clearLocal() {
        username = nil
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }

    // MARK: - Local cache (for the personal-info screen + offline display)

    private var cacheKey: String { "lumistora.username.\(Auth.auth().currentUser?.uid ?? "anon")" }

    private func cachedUsername() -> String? {
        UserDefaults.standard.string(forKey: cacheKey)
    }

    private func cacheLocally(_ handle: String?) {
        if let handle, !handle.isEmpty {
            UserDefaults.standard.set(handle, forKey: cacheKey)
            UserManager.shared.updateUsername(handle)
        }
    }
}

enum ProfileError: Error, LocalizedError {
    case invalidUsername
    var errorDescription: String? {
        switch self {
        case .invalidUsername: return "That username isn't valid."
        }
    }
}
