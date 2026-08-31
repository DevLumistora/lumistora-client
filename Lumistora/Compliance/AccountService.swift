//
//  AccountService.swift
//  Lumistora
//
//  In-app account deletion required by App Store Guideline 5.1.1(v). Asks the
//  Capsule Share service to erase the user's cloud footprint (outgoing shares +
//  ciphertext blobs, username reservation, profile doc), deletes the Firebase
//  account, then wipes local data + the on-device E2E key. Apple may require a
//  recent login to delete; callers should re-verify and retry when
//  `requiresRecentLogin` occurs.
//

import Foundation
import FirebaseAuth

enum AccountServiceError: Error, LocalizedError {
    case requiresRecentLogin
    case notSignedIn

    var errorDescription: String? {
        switch self {
        case .requiresRecentLogin:
            return "For your security, please verify your phone again to confirm account deletion."
        case .notSignedIn:
            return "No account is currently signed in."
        }
    }
}

final class AccountService {
    static let shared = AccountService()
    private init() {}

    /// Permanently deletes the account and associated data.
    func deleteAccount() async throws {
        guard let user = Auth.auth().currentUser else { throw AccountServiceError.notSignedIn }

        // 1) Server-side erasure while still authenticated (best-effort, idempotent):
        //    revokes outgoing shares + blobs, releases the username, deletes profile.
        do {
            let _: DeleteAccountResponse = try await BackendClient.shared.delete("v1/account")
        } catch {
            // Non-fatal — proceed with auth + local deletion regardless.
        }

        // 2) Delete the Firebase auth account.
        do {
            try await user.delete()
        } catch let error as NSError where error.code == AuthErrorCode.requiresRecentLogin.rawValue {
            throw AccountServiceError.requiresRecentLogin
        }

        // 3) Wipe on-device state: the E2E key, cached profile, and all local data.
        CapsuleKeyStore.shared.deleteKey()
        await MainActor.run {
            ProfileManager.shared.clearLocal()
            LocalDataWiper.wipeAll()
        }
    }
}
