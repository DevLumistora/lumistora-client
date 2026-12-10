//
//  UserActivityRecorder.swift
//  Lumistora
//
//  Authoritative, queryable per-user activity log in Firestore `users/{uid}`.
//  This complements Firebase Analytics (which is aggregated and delayed) and
//  gives you precise, real-time records of logins and key activity. Only
//  non-sensitive operational fields are stored — never photos or their contents.
//

import Foundation
import FirebaseAuth
import FirebaseFirestore

actor UserActivityRecorder {
    static let shared = UserActivityRecorder()

    private let db = Firestore.firestore()
    private init() {}

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// Upserts the user doc on login. A transaction sets `createdAt` exactly once
    /// and increments `loginCount` atomically, while refreshing `lastLoginAt`.
    func recordLogin() async {
        guard let user = Auth.auth().currentUser else { return }
        let uid = user.uid
        let isAnonymous = user.isAnonymous
        let doc = db.collection("users").document(uid)
        let version = appVersion
        do {
            _ = try await db.runTransaction { transaction, _ -> Any? in
                let snapshot = try? transaction.getDocument(doc)
                var data: [String: Any] = [
                    "uid": uid,
                    "platform": "ios",
                    "appVersion": version,
                    "isAnonymous": isAnonymous,
                    "lastLoginAt": FieldValue.serverTimestamp(),
                    "loginCount": FieldValue.increment(Int64(1)),
                ]
                if snapshot?.exists != true {
                    data["createdAt"] = FieldValue.serverTimestamp()
                }
                transaction.setData(data, forDocument: doc, merge: true)
                return nil
            }
        } catch {
            AppLog.warning("recordLogin failed: \(error.localizedDescription)", .analytics)
        }
    }

    /// Lightweight activity ping for high-signal actions (kept minimal/coarse).
    func recordActivity(_ kind: String) async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        let doc = db.collection("users").document(uid)
        do {
            try await doc.setData([
                "lastActiveAt": FieldValue.serverTimestamp(),
                "lastAction": kind,
            ], merge: true)
        } catch {
            AppLog.warning("recordActivity failed: \(error.localizedDescription)", .analytics)
        }
    }
}
