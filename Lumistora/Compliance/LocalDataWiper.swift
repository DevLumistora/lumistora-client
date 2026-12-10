//
//  LocalDataWiper.swift
//  Lumistora
//
//  Removes all on-device user data: Core Data entities, stored image files, and
//  local preferences (block list, legal acceptance). Used by account deletion and
//  available as a hard "reset" for QA.
//

import Foundation
import CoreData

enum LocalDataWiper {

    static func wipeAll() {
        IndexingQueue.shared.resetForLocalDataWipe()
        wipeCoreData()
        wipeImageFiles()
        wipePreferences()
        UserManager.shared.clearCurrentUser()
        UserManager.shared.ensureDefaultAlbumsForCurrentUser()
        NotificationCenter.default.post(name: .localDataDidReset, object: nil)
    }

    private static func wipeCoreData() {
        let context = UserManager.shared.viewContext
        let entities = ["LabelEntity", "ObjectEntity", "SceneEntity",
                        "ColorEntity", "BrandEntity", "FaceEntity",
                        "ImageEntity", "AlbumEntity", "UserEntity"]

        context.performAndWait {
            context.reset()
            do {
                for name in entities {
                    let fetch = NSFetchRequest<NSManagedObject>(entityName: name)
                    for object in try context.fetch(fetch) where !object.isDeleted {
                        context.delete(object)
                    }
                }
                try context.save()
            } catch {
                context.rollback()
                AppLog.error("Failed to completely clear local Core Data: \(error)", .compliance)
            }
            context.reset()
        }
    }

    private static func wipeImageFiles() {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let imagesDir = appSupport.appendingPathComponent("Images", isDirectory: true)
        try? fm.removeItem(at: imagesDir)
    }

    private static func wipePreferences() {
        let defaults = UserDefaults.standard
        let removableKeys = defaults.dictionaryRepresentation().keys.filter {
            ($0.hasPrefix("lumistora.") && $0 != InstallationLifecycle.markerKey)
                || $0 == "hasSeenCapsuleShareHint"
        }
        for key in removableKeys {
            defaults.removeObject(forKey: key)
        }
    }
}

extension Notification.Name {
    static let localDataDidReset = Notification.Name("lumistora.localDataDidReset")
}
