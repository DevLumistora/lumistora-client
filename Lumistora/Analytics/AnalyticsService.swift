//
//  AnalyticsService.swift
//  Lumistora
//
//  Minimal, first-party analytics over Firebase Analytics. We log a small set of
//  product events and never any PII or photo content. All collection is
//  first-party (not shared for cross-app ad tracking), so no ATT prompt is
//  required — disclose "Identifiers / Usage Data" in the privacy label.
//

import Foundation
import FirebaseAnalytics

enum AnalyticsEvent: String {
    case capsuleCreated = "capsule_created"
    case capsuleShared  = "capsule_shared"
    case capsuleReceived = "capsule_received"
    case itemTapped     = "item_tapped"
    case shopOpened     = "shop_opened"
    case contentReported = "content_reported"
    case userBlocked    = "user_blocked"
    case phoneVerified  = "phone_verified"
    case usernameSet    = "username_set"
    case capsuleDeclined = "capsule_declined"
}

final class AnalyticsService {
    static let shared = AnalyticsService()
    private init() {}

    func bindUser(uid: String) {
        Analytics.setUserID(uid)
    }

    func clearUser() {
        Analytics.setUserID(nil)
    }

    func logLogin(method: String) {
        Analytics.logEvent(AnalyticsEventLogin, parameters: [AnalyticsParameterMethod: method])
    }

    func log(_ event: AnalyticsEvent, _ params: [String: Any]? = nil) {
        Analytics.logEvent(event.rawValue, parameters: params)
    }
}
