import CoreData
import Foundation

class MetadataManager {
    static let shared = MetadataManager()
    
    private let persistentContainer: NSPersistentContainer
    
    private init() {
        let container = NSPersistentContainer(name: "Lumistora")
        container.loadPersistentStores { description, error in
            if let error = error {
                // Avoid crashing the app; log the error instead.
                print("❌ Failed to load Core Data stack in MetadataManager: \(error)")
            }
        }
        persistentContainer = container
    }
    
    // MARK: - Save Operations
    
    // MARK: - Search Operations
    
    func searchImages(query: String) -> [ImageSearchResult] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return [] }
        
        let context = persistentContainer.viewContext
        let fetchRequest = ImageEntity.fetchRequest()
        
        // Create compound predicate for searching across all metadata
        let searchPredicate = NSPredicate(format: "searchableText CONTAINS[cd] %@", trimmedQuery)
        fetchRequest.predicate = searchPredicate
        
        do {
            let results = try context.fetch(fetchRequest)
            return results.compactMap { entity -> ImageSearchResult? in
                guard let id = entity.id,
                      let timestamp = entity.timestamp,
                      let searchableText = entity.searchableText else {
                    return nil
                }
                
                return ImageSearchResult(
                    imageId: id,
                    timestamp: timestamp,
                    matchedText: searchableText
                )
            }
        } catch {
            print("Failed to fetch search results: \(error)")
            return []
        }
    }
}

