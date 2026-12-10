//
//  ModerationService.swift
//  Lumistora
//
//  User-generated-content safety controls required by App Store Guideline 1.2:
//  report objectionable content and block abusive users. Reports are written to
//  Firestore for review (server-only readable); blocks are enforced locally
//  (received capsules from a blocked sender are refused) and mirrored to
//  Firestore for cross-device consistency.
//

import Foundation
import FirebaseAuth
import FirebaseFirestore

final class ModerationService {
    static let shared = ModerationService()

    private let db = Firestore.firestore()
    private let blockedKey = "lumistora.blockedSenderIds"
    private let blockedNamesKey = "lumistora.blockedSenderNames"
    private let defaults = UserDefaults.standard

    private init() {}

    // MARK: - Blocking (local-enforced, cloud-mirrored)

    var blockedIds: Set<String> {
        Set(defaults.stringArray(forKey: blockedKey) ?? [])
    }

    private func persistBlocked(_ set: Set<String>) {
        defaults.set(Array(set), forKey: blockedKey)
    }

    func isBlocked(_ senderId: String) -> Bool {
        blockedIds.contains(senderId)
    }

    /// Human-readable label cached for a blocked uid (its @username, if known).
    func displayName(for senderId: String) -> String? {
        (defaults.dictionary(forKey: blockedNamesKey) as? [String: String])?[senderId]
    }

    func block(senderId: String, senderName: String?, senderUsername: String? = nil) {
        guard !senderId.isEmpty else { return }
        var set = blockedIds
        set.insert(senderId)
        persistBlocked(set)

        // Cache a friendly label (username) for the blocked-senders screen.
        var names = (defaults.dictionary(forKey: blockedNamesKey) as? [String: String]) ?? [:]
        if let handle = senderUsername, !handle.isEmpty { names[senderId] = "@\(handle)" }
        else if let n = senderName, !n.isEmpty { names[senderId] = n }
        defaults.set(names, forKey: blockedNamesKey)

        AnalyticsService.shared.log(.userBlocked)
        // Keyed by uid so the Capsule Share service can refuse future deliveries.
        guard let me = Auth.auth().currentUser?.uid else { return }
        db.collection("users").document(me).collection("blocks").document(senderId)
            .setData(["blockedAt": FieldValue.serverTimestamp(),
                      "senderName": senderName ?? "",
                      "senderUsername": senderUsername ?? ""], merge: true)
    }

    func unblock(senderId: String) {
        var set = blockedIds
        set.remove(senderId)
        persistBlocked(set)
        guard let me = Auth.auth().currentUser?.uid else { return }
        db.collection("users").document(me).collection("blocks").document(senderId).delete()
    }

    // MARK: - Reporting

    enum ReportReason: String, CaseIterable, Identifiable {
        case sexual = "Sexual or explicit"
        case violence = "Violence or threats"
        case hate = "Hate or harassment"
        case spam = "Spam or scam"
        case other = "Other"
        var id: String { rawValue }
    }

    /// Files a report for a received capsule. Create-only by rule; the team reviews
    /// the `reports` collection and acts within 24h.
    func reportCapsule(shareId: String?, senderId: String?, senderName: String?,
                       senderUsername: String? = nil,
                       reason: ReportReason, note: String?, commentId: String? = nil) async throws {
        guard let reporter = Auth.auth().currentUser?.uid else { return }
        let payload: [String: Any] = [
            "reporterUid": reporter,
            "shareId": shareId ?? "",
            "commentId": commentId ?? "",
            "senderId": senderId ?? "",
            "senderName": senderName ?? "",
            "senderUsername": senderUsername ?? "",
            "reason": reason.rawValue,
            "note": String((note ?? "").prefix(500)),
            "platform": "ios",
            "createdAt": FieldValue.serverTimestamp(),
            "status": "open",
        ]
        try await db.collection("reports").addDocument(data: payload)
        AnalyticsService.shared.log(.contentReported, ["reason": reason.rawValue])
    }
}
