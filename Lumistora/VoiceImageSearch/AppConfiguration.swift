import Foundation

/// Loads runtime configuration from `Config.plist`, `Secrets.plist`, or environment variables.
/// Keeps secrets out of source code and makes a future backend proxy swap straightforward.
enum AppConfiguration {
    /// Direct Gemini API key (development / local builds only).
    static var geminiAPIKey: String? {
        AppSecrets.geminiAPIKey
    }

    /// Optional proxy URL that accepts `{ "transcript": "..." }` and returns the same JSON schema.
    /// When set, the app never sends the API key from the client.
    static var geminiProxyURL: URL? {
        guard let raw = resolvedString(forKey: "GeminiProxyURL", environmentKeys: ["GEMINI_PROXY_URL"]) else {
            return nil
        }
        return URL(string: raw)
    }

    static var geminiModelName: String {
        resolvedString(forKey: "GeminiModelName", environmentKeys: ["GEMINI_MODEL_NAME"])
            ?? "gemini-2.5-flash-lite"
    }

    /// App Check protected Cloud Run proxy for Cloud Vision `images:annotate`.
    static var visionProxyURL: URL? {
        guard let raw = resolvedString(forKey: "VisionProxyURL", environmentKeys: ["VISION_PROXY_URL"]) else {
            return nil
        }
        return URL(string: raw)
    }

    /// Cloud Run proxy URL for eBay product search (`GET /shopping/search`).
    static var shoppingProxyURL: URL? {
        guard let raw = resolvedString(forKey: "ShoppingProxyURL", environmentKeys: ["SHOPPING_PROXY_URL"]) else {
            return nil
        }
        return URL(string: raw)
    }

    /// Cloud Run base URL for the Capsule Share service (`POST /v1/shares`, …).
    /// Falls back to the deployed default when no override is provided.
    static var capsuleServiceURL: URL {
        let raw = resolvedString(forKey: "CapsuleServiceURL", environmentKeys: ["CAPSULE_SERVICE_URL"])
            ?? Self.defaultCapsuleServiceURL
        return URL(string: raw) ?? URL(string: Self.defaultCapsuleServiceURL)!
    }

    // CONFIG: replace with your deployed Capsule Share service URL (see CONFIGURATION.md).
    private static let defaultCapsuleServiceURL =
        "https://capsule-service-REPLACE_ME.europe-west1.run.app"

    private static func resolvedString(forKey key: String, environmentKeys: [String]) -> String? {
        AppSecrets.string(plistKey: key, environmentKeys: environmentKeys)
    }
}
