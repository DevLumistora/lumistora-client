//
//  AuthManager.swift
//  Lumistora
//
//  Single source of truth for identity. The app signs in anonymously on first
//  launch so it is usable immediately. A durable identity is established with a
//  verified phone number (primary) and, optionally, Sign in with Apple. Either
//  path links onto the anonymous account in place so no local data is lost.
//  After a durable sign-in the user claims a @username (see ProfileManager).
//

import Foundation
import AuthenticationServices
import CryptoKit
import UIKit
import FirebaseAuth

@MainActor
final class AuthManager: ObservableObject {
    static let shared = AuthManager()

    enum State: Equatable {
        case loading
        case anonymous
        case signedIn          // durable identity (Sign in with Apple)
        case signedOut
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var uid: String?
    @Published private(set) var displayName: String?
    @Published private(set) var phoneNumber: String?
    @Published private(set) var isPhoneAuthReady = false

    private var stateListener: AuthStateDidChangeListenerHandle?
    private var pendingNonce: String?
    private var pendingPhoneVerificationID: String?
    private let pendingPhoneVerificationKey = "lumistora.phoneAuth.verificationID"

    private init() {}

    /// Call once after `FirebaseApp.configure()`.
    func start() {
        guard stateListener == nil else { return }
        stateListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in
                self?.handle(user: user)
                self?.isPhoneAuthReady = true
            }
        }
        Task { await signInAnonymouslyIfNeeded() }
    }

    private func handle(user: User?) {
        guard let user else {
            uid = nil
            phoneNumber = nil
            state = .signedOut
            return
        }
        uid = user.uid
        displayName = user.displayName
        phoneNumber = user.phoneNumber
        let wasDurable = (state == .signedIn)
        state = user.isAnonymous ? .anonymous : .signedIn

        // Keep the local Core Data user record aligned with the Firebase identity.
        UserManager.shared.bindFirebaseUser(uid: user.uid, email: user.email)
        AnalyticsService.shared.bindUser(uid: user.uid)

        // On (re)gaining a durable identity, restore the @username + republish key.
        if state == .signedIn, !wasDurable {
            Task { await ProfileManager.shared.syncFromServer() }
        } else if state == .anonymous {
            ProfileManager.shared.clearLocal()
        }
    }

    /// True once the account has a durable identity (verified phone or Apple).
    var hasDurableIdentity: Bool { state == .signedIn }
    var providerIDs: [String] {
        Auth.auth().currentUser?.providerData.map(\.providerID) ?? []
    }
    var isPhoneVerified: Bool { providerIDs.contains("phone") }
    var isLinkedWithApple: Bool { providerIDs.contains("apple.com") }

    // MARK: - Anonymous

    func signInAnonymouslyIfNeeded() async {
        guard Auth.auth().currentUser == nil else { return }
        do {
            _ = try await Auth.auth().signInAnonymously()
        } catch let error as NSError {
            // Non-fatal: app still works locally; sharing will prompt sign-in.
            print("⚠️ Anonymous sign-in failed: \(error.localizedDescription)")
            if error.code == AuthErrorCode.operationNotAllowed.rawValue {
                print("   → Enable it: Firebase console → Authentication → Sign-in method → Anonymous → Enable.")
            }
        }
    }

    // MARK: - Sign in with Apple (drives `SignInWithAppleButton`)

    /// Configures the Apple request with scopes and a hashed nonce (replay-safe).
    func configureAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Self.randomNonceString()
        pendingNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = Self.sha256(nonce)
    }

    /// Completes Sign in with Apple, upgrading the current (often anonymous)
    /// account in place. Throws on failure so the UI can surface it.
    func finishAppleSignIn(_ authorization: ASAuthorization) async throws {
        guard
            let credentialApple = authorization.credential as? ASAuthorizationAppleIDCredential,
            let nonce = pendingNonce,
            let tokenData = credentialApple.identityToken,
            let idToken = String(data: tokenData, encoding: .utf8)
        else {
            throw NSError(domain: "AuthManager", code: -10,
                          userInfo: [NSLocalizedDescriptionKey: "Apple did not return a valid token."])
        }
        defer { pendingNonce = nil }

        let credential = OAuthProvider.appleCredential(
            withIDToken: idToken, rawNonce: nonce, fullName: credentialApple.fullName)

        try await linkOrSignIn(with: credential, method: "apple")

        // Persist the display name on first Apple sign-in (Apple sends it once).
        if let name = credentialApple.fullName, let user = Auth.auth().currentUser {
            let formatted = PersonNameComponentsFormatter().string(from: name).trimmingCharacters(in: .whitespaces)
            if !formatted.isEmpty {
                let change = user.createProfileChangeRequest()
                change.displayName = formatted
                try? await change.commitChanges()
                displayName = formatted
            }
        }
    }

    // MARK: - Phone verification (primary durable identity)

    /// Sends an SMS code to an E.164 phone number and returns a verification id.
    /// Uses silent APNs when available and falls back to reCAPTCHA (which routes
    /// its callback URL back through `Auth.auth().canHandle(_:)`).
    func startPhoneVerification(_ e164PhoneNumber: String) async throws -> String {
        guard isPhoneAuthReady else {
            throw NSError(
                domain: "AuthManager",
                code: -22,
                userInfo: [NSLocalizedDescriptionKey:
                    "Secure phone verification is still preparing. Please try again in a moment."]
            )
        }
        (UIApplication.shared.delegate as? AppDelegate)?.prepareForPhoneVerification()
        Auth.auth().useAppLanguage()
        let verificationID: String = try await withCheckedThrowingContinuation { cont in
            PhoneAuthProvider.provider().verifyPhoneNumber(e164PhoneNumber, uiDelegate: nil) { id, error in
                if let error {
                    #if DEBUG
                    let nsError = error as NSError
                    print("❌ Phone verification failed [\(nsError.domain):\(nsError.code)]: \(nsError.localizedDescription)")
                    #endif
                    cont.resume(throwing: error)
                    return
                }
                guard let id else {
                    cont.resume(throwing: NSError(domain: "AuthManager", code: -20,
                        userInfo: [NSLocalizedDescriptionKey: "Could not start phone verification. Check the number and try again."]))
                    return
                }
                cont.resume(returning: id)
            }
        }
        pendingPhoneVerificationID = verificationID
        // Keep the verification session if iOS terminates the app while the user
        // switches to Messages to read the code.
        UserDefaults.standard.set(verificationID, forKey: pendingPhoneVerificationKey)
        return verificationID
    }

    /// Confirms the SMS code, linking the phone credential onto the current
    /// (often anonymous) account so local capsules are preserved.
    func confirmPhoneCode(_ code: String, verificationID: String? = nil) async throws {
        guard let id = verificationID
                ?? pendingPhoneVerificationID
                ?? UserDefaults.standard.string(forKey: pendingPhoneVerificationKey) else {
            throw NSError(domain: "AuthManager", code: -21,
                userInfo: [NSLocalizedDescriptionKey: "Request a new code and try again."])
        }
        let credential = PhoneAuthProvider.provider().credential(
            withVerificationID: id, verificationCode: code)
        try await linkOrSignIn(with: credential, method: "phone")
        pendingPhoneVerificationID = nil
        UserDefaults.standard.removeObject(forKey: pendingPhoneVerificationKey)
    }

    // MARK: - Shared credential upgrade

    /// Links a credential onto the anonymous account, or signs into the existing
    /// account it already belongs to. Records the login and syncs the profile.
    private func linkOrSignIn(with credential: AuthCredential, method: String) async throws {
        let authenticatedUser: User
        do {
            if let current = Auth.auth().currentUser, current.isAnonymous {
                authenticatedUser = try await current.link(with: credential).user
            } else {
                authenticatedUser = try await Auth.auth().signIn(with: credential).user
            }
        } catch let error as NSError where error.code == AuthErrorCode.credentialAlreadyInUse.rawValue {
            // This credential already maps to an existing account — sign into it,
            // abandoning the throwaway anonymous account.
            if let updated = error.userInfo[AuthErrorUserInfoUpdatedCredentialKey] as? AuthCredential {
                authenticatedUser = try await Auth.auth().signIn(with: updated).user
            } else {
                authenticatedUser = try await Auth.auth().signIn(with: credential).user
            }
        }

        // Linking a provider upgrades the existing anonymous user in place. An
        // auth-state listener is not guaranteed to fire when the UID does not
        // change, so reconcile our published state from the successful result.
        // Sharing gates depend on `state` and otherwise keep showing setup even
        // though Firebase already considers the phone verified.
        handle(user: authenticatedUser)

        AnalyticsService.shared.logLogin(method: method)
        if method == "phone" { AnalyticsService.shared.log(.phoneVerified) }
        await UserActivityRecorder.shared.recordLogin()
        await ProfileManager.shared.syncFromServer()
    }

    // MARK: - Nonce helpers

    private static func randomNonceString(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remaining = length
        while remaining > 0 {
            var random: UInt8 = 0
            if SecRandomCopyBytes(kSecRandomDefault, 1, &random) == errSecSuccess,
               random < UInt8(charset.count) {
                result.append(charset[Int(random)])
                remaining -= 1
            }
        }
        return result
    }

    private static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Sign out / delete

    func signOut() throws {
        try Auth.auth().signOut()
    }

    func currentIDToken(forceRefresh: Bool = false) async throws -> String {
        guard let user = Auth.auth().currentUser else {
            throw NSError(domain: "AuthManager", code: 401,
                          userInfo: [NSLocalizedDescriptionKey: "Not signed in."])
        }
        return try await user.getIDToken(forcingRefresh: forceRefresh)
    }
}
