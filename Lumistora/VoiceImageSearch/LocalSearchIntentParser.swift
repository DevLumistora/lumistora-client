import Foundation

/// Produces a useful local metadata-search intent when the AI service is unavailable.
/// Voice search does not require generative AI to extract the core nouns from common
/// requests such as "show me photos of Nike shoes at the beach".
enum LocalSearchIntentParser {
    private static let fillerWords: Set<String> = [
        "a", "an", "and", "can", "containing", "could", "find", "for", "from",
        "has", "have", "image", "images", "in", "look", "looking", "me", "my",
        "of", "photo", "photos", "picture", "pictures", "please", "search", "show",
        "that", "the", "those", "to", "with", "would", "you"
    ]

    static func parse(_ transcript: String) throws -> AssistantResponse {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw VoiceSearchError.emptyTranscript
        }

        let normalized = trimmed.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-"
                ? Character(String(scalar))
                : " "
        }

        let words = String(normalized)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        let meaningfulWords = words.filter { !fillerWords.contains($0.lowercased()) }
        let searchQuery = (meaningfulWords.isEmpty ? words : meaningfulWords)
            .joined(separator: " ")

        guard !searchQuery.isEmpty else {
            throw VoiceSearchError.emptyTranscript
        }

        return AssistantResponse(
            searchQuery: searchQuery,
            brand: nil,
            object: nil,
            product: nil,
            scene: nil,
            personContext: nil,
            assistantMessage: "I'll search your photos for \"\(searchQuery)\"."
        )
    }
}
