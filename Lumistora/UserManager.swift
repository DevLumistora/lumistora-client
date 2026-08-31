import Foundation
import CoreData

class UserManager {
    static let shared = UserManager()

    private let persistentContainer: NSPersistentContainer
    @Published private(set) var currentUser: UserEntity?

    private init() {
        let container = NSPersistentContainer(name: "Lumistora")
        container.loadPersistentStores { description, error in
            if let error = error {
                // Avoid crashing the app; log the error instead.
                print("❌ Failed to load Core Data stack in UserManager: \(error)")
            }
        }
        persistentContainer = container
    }

    var viewContext: NSManagedObjectContext {
        persistentContainer.viewContext
    }

    func loginUser(email: String, completion: @escaping (Bool, String?) -> Void) {
        let context = persistentContainer.viewContext

        // Check if user exists
        let fetchRequest: NSFetchRequest<UserEntity> = UserEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "email == %@", email)

        do {
            let existingUsers = try context.fetch(fetchRequest)

            if let existingUser = existingUsers.first {
                // User exists, set as current user
                currentUser = existingUser
                createDefaultAlbumsIfNeeded(for: existingUser, context: context)
                completion(true, nil)
            } else {
                // Create new user
                let newUser = UserEntity(context: context)
                newUser.id = UUID()
                newUser.email = email
                newUser.maxImagesPerAlbum = 10 // Default value

                // Create default albums
                createDefaultAlbums(for: newUser, context: context)

                do {
                    try context.save()
                    currentUser = newUser
                    completion(true, nil)
                } catch {
                    completion(false, "Failed to save user: \(error.localizedDescription)")
                }
            }
        } catch {
            completion(false, "Failed to fetch user: \(error.localizedDescription)")
        }
    }

    private func createDefaultAlbums(for user: UserEntity, context: NSManagedObjectContext) {
        // Create the two permanent, locally owned Story Lights.
        let album1 = AlbumEntity(context: context)
        album1.id = UUID()
        album1.name = StoryLightNaming.first
        album1.maxImages = user.maxImagesPerAlbum
        album1.origin = "owned"
        album1.isReadOnly = false
        album1.user = user

        let album2 = AlbumEntity(context: context)
        album2.id = UUID()
        album2.name = StoryLightNaming.second
        album2.maxImages = user.maxImagesPerAlbum
        album2.origin = "owned"
        album2.isReadOnly = false
        album2.user = user
    }

    private func createDefaultAlbumsIfNeeded(for user: UserEntity, context: NSManagedObjectContext) {
        let originalAlbums = Array(user.albums as? Set<AlbumEntity> ?? [])

        // Classify received stories before looking at legacy display names. This
        // is the key migration guard: an external "Capsule 2" must never be
        // merged with or replace the owner's second Story Light.
        let externalAlbums = originalAlbums.filter(\.isExternalStoryLight)
        for album in externalAlbums {
            album.origin = "received"
            album.isReadOnly = true
        }

        @discardableResult
        func normalizeOwnedSlot(_ slot: Int) -> AlbumEntity {
            var candidates = originalAlbums.filter {
                !$0.isExternalStoryLight && StoryLightNaming.ownedSlot(for: $0.name) == slot
            }

            if candidates.isEmpty {
                let album = AlbumEntity(context: context)
                album.id = UUID()
                album.user = user
                candidates = [album]
            }

            // Preserve every image if an earlier version created duplicate local
            // albums. Relationship reassignment is lossless; only empty shells
            // are removed.
            let sorted = candidates.sorted { lhs, rhs in
                let leftCount = (lhs.images as? Set<ImageEntity>)?.count ?? 0
                let rightCount = (rhs.images as? Set<ImageEntity>)?.count ?? 0
                if leftCount != rightCount { return leftCount > rightCount }
                return (lhs.id?.uuidString ?? "") < (rhs.id?.uuidString ?? "")
            }
            let keeper = sorted[0]
            for duplicate in sorted.dropFirst() {
                for image in duplicate.images as? Set<ImageEntity> ?? [] {
                    image.album = keeper
                }
                context.delete(duplicate)
            }

            keeper.name = slot == 1 ? StoryLightNaming.first : StoryLightNaming.second
            keeper.origin = "owned"
            keeper.isReadOnly = false
            keeper.maxImages = user.maxImagesPerAlbum
            keeper.user = user
            return keeper
        }

        _ = normalizeOwnedSlot(1)
        _ = normalizeOwnedSlot(2)

        // Give every received story a stable, sender-attributed name. Keep names
        // already produced by this scheme, and only renumber true collisions.
        var usedNames = Set((user.albums as? Set<AlbumEntity> ?? [])
            .filter { !$0.isExternalStoryLight }
            .compactMap(\.name))
        for album in externalAlbums.sorted(by: {
            ($0.receivedAt ?? .distantPast) < ($1.receivedAt ?? .distantPast)
        }) {
            if StoryLightNaming.isUniqueExternalName(
                album.name,
                senderName: album.senderName,
                senderUsername: album.senderUsername
            ), let currentName = album.name, !usedNames.contains(currentName) {
                usedNames.insert(currentName)
            } else {
                let uniqueName = StoryLightNaming.uniqueExternalName(
                    senderName: album.senderName,
                    senderUsername: album.senderUsername,
                    existingNames: usedNames
                )
                album.name = uniqueName
                usedNames.insert(uniqueName)
            }
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            print("❌ Failed to repair Story Light repository: \(error)")
        }
    }

    /// Aligns the local Core Data user with the signed-in Firebase identity.
    /// Anonymous->Apple upgrades keep the same uid, so the local record persists.
    /// On first launch any pre-auth/demo user is migrated to this uid so existing
    /// capsules are retained.
    func bindFirebaseUser(uid: String, email: String?) {
        let context = persistentContainer.viewContext

        let byUID: NSFetchRequest<UserEntity> = UserEntity.fetchRequest()
        byUID.predicate = NSPredicate(format: "firebaseUID == %@", uid)
        if let existing = try? context.fetch(byUID).first {
            currentUser = existing
            createDefaultAlbumsIfNeeded(for: existing, context: context)
            return
        }

        // Migrate a pre-auth local user (legacy demo / first anonymous launch).
        let any: NSFetchRequest<UserEntity> = UserEntity.fetchRequest()
        if let legacy = try? context.fetch(any).first, (legacy.firebaseUID ?? "").isEmpty {
            legacy.firebaseUID = uid
            if let email, !email.isEmpty { legacy.email = email }
            currentUser = legacy
            createDefaultAlbumsIfNeeded(for: legacy, context: context)
            try? context.save()
            return
        }

        // Fresh identity with no local data yet.
        let newUser = UserEntity(context: context)
        newUser.id = UUID()
        newUser.firebaseUID = uid
        newUser.email = email ?? ""
        newUser.maxImagesPerAlbum = 10
        createDefaultAlbums(for: newUser, context: context)
        currentUser = newUser
        try? context.save()
    }

    func getCurrentUser() -> UserEntity? {
        return currentUser
    }

    /// Persists the user's chosen @username locally for the personal-info screen.
    func updateUsername(_ username: String) {
        guard let user = currentUser else { return }
        user.username = username
        try? persistentContainer.viewContext.save()
    }

    func updateMaxImagesPerAlbum(_ maxImages: Int32) {
        guard let user = currentUser else { return }
        let context = persistentContainer.viewContext

        user.maxImagesPerAlbum = maxImages

        // Received Story Lights retain their own immutable image count/limit.
        if let albums = user.albums as? Set<AlbumEntity> {
            for album in albums where !album.isExternalStoryLight {
                album.maxImages = maxImages
            }
        }

        try? context.save()
    }
}
