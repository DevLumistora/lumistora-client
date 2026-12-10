import Foundation
import FirebaseAuth

enum InstallationLifecycle {
    static let markerKey = "lumistora.installation.containerInitialized.v1"

    /// iOS may preserve Firebase and app Keychain entries after uninstall. A new
    /// app container has neither our marker nor a Core Data store, which lets us
    /// distinguish a reinstall from an ordinary launch. Existing stores without
    /// the marker are treated as upgrades from an older app version.
    static func prepareAfterFirebaseConfiguration(
        defaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) {
        let hasMarker = defaults.bool(forKey: markerKey)
        let hasExistingStore = localCoreDataStoreExists(fileManager: fileManager)

        if shouldClearRestoredCredentials(
            hasInstallationMarker: hasMarker,
            hasExistingLocalStore: hasExistingStore
        ) {
            try? Auth.auth().signOut()
            CapsuleKeyStore.shared.deleteKey()
            defaults.removeObject(forKey: "lumistora.phoneAuth.verificationID")
        }

        defaults.set(true, forKey: markerKey)
    }

    static func shouldClearRestoredCredentials(
        hasInstallationMarker: Bool,
        hasExistingLocalStore: Bool
    ) -> Bool {
        !hasInstallationMarker && !hasExistingLocalStore
    }

    private static func localCoreDataStoreExists(fileManager: FileManager) -> Bool {
        guard let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return false }

        let store = appSupport.appendingPathComponent("Lumistora.sqlite")
        return fileManager.fileExists(atPath: store.path)
    }
}
