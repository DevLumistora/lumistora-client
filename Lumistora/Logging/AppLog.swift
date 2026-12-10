import Foundation
import os

/// Thin wrapper over `os.Logger` used instead of `print`.
///
/// - `debug` is compiled out of Release builds and never evaluates its message there.
/// - `warning` / `error` are kept in Release builds, but interpolated values are
///   marked `.private` so user content (labels, brands, identifiers) is redacted
///   from device logs unless a debugger is attached.
enum AppLog {
    enum Category: String {
        case app = "App"
        case analytics = "Analytics"
        case auth = "Auth"
        case camera = "Camera"
        case compliance = "Compliance"
        case indexing = "Indexing"
        case product = "Product"
        case search = "Search"
        case storage = "Storage"
        case vision = "Vision"
    }

    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.lumistora.lumistora"

    private static func logger(_ category: Category) -> Logger {
        Logger(subsystem: subsystem, category: category.rawValue)
    }

    /// Verbose diagnostics. Debug builds only.
    static func debug(_ message: @autoclosure () -> String, _ category: Category = .app) {
        #if DEBUG
        let text = message()
        logger(category).debug("\(text, privacy: .private)")
        #endif
    }

    /// Recoverable problems worth surfacing in field logs.
    static func warning(_ message: @autoclosure () -> String, _ category: Category = .app) {
        let text = message()
        logger(category).warning("\(text, privacy: .private)")
    }

    /// Failures that affect functionality.
    static func error(_ message: @autoclosure () -> String, _ category: Category = .app) {
        let text = message()
        logger(category).error("\(text, privacy: .private)")
    }
}
