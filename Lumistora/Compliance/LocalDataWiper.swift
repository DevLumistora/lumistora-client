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
        wipeCoreData()
        wipeImageFiles()
        wipePreferences()
    }

    private static func wipeCoreData() {
        let context = UserManager.shared.viewContext
        let entities = ["UserEntity", "AlbumEntity", "ImageEntity",
                        "LabelEntity", "ObjectEntity", "SceneEntity",
                        "ColorEntity", "BrandEntity", "FaceEntity"]
        for name in entities {
            let fetch = NSFetchRequest<NSFetchRequestResult>(entityName: name)
            let delete = NSBatchDeleteRequest(fetchRequest: fetch)
            _ = try? context.execute(delete)
        }
        context.reset()
        try? context.save()
    }

    private static func wipeImageFiles() {
        let fm = FileManager.default
        guard let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let imagesDir = appSupport.appendingPathComponent("Images", isDirectory: true)
        try? fm.removeItem(at: imagesDir)
    }

    private static func wipePreferences() {
        let defaults = UserDefaults.standard
        for key in ["lumistora.blockedSenderIds", "lumistora.blockedSenderNames",
                    LegalAcceptance.acceptedKey] {
            defaults.removeObject(forKey: key)
        }
    }
}
