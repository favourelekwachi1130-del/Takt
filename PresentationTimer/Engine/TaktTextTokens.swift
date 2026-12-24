import Foundation

/// Shared tokenizer for coverage matching and the on-device RAG index.
/// One implementation: coach, retriever, and tests all see the same tokens.
enum TaktTextTokens {
    static func tokens(of text: String) -> [String] {
        let lowered = text.lowercased()
        let scalars = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(scalars)
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count >= 3 && !stopwords.contains($0) }
    }

    static func uniqueTokens(of text: String) -> Set<String> {
        Set(tokens(of: text))
    }

    /// Exact match, or a short inflection of the same stem (plurals, -ed, -ing).
    /// Bare prefixes such as "plan"/"planet" do not count as a hit.
    static func matches(_ needle: String, in haystack: Set<String>) -> Bool {
        if haystack.contains(needle) { return true }
        return haystack.contains { inflected($0, needle) }
    }

    static func inflected(_ a: String, _ b: String) -> Bool {
        let short: String
        let long: String
        if a.count <= b.count {
            short = a
            long = b
        } else {
            short = b
            long = a
        }
        guard short.count >= 4, long.hasPrefix(short), long.count > short.count else { return false }
        let suffix = String(long.dropFirst(short.count))
        return inflections.contains(suffix)
    }

    private static let inflections: Set<String> = [
        "s", "es", "ed", "ing", "er", "ers", "ly", "ion", "ions"
    ]

    /// FNV-1a over UTF-8 — stable across launches, no Foundation hashing salt.
    static func fnv1a(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    static let stopwords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "you", "your", "yours", "are", "was",
        "were", "will", "would", "should", "could", "have", "has", "had", "not", "but",
        "from", "into", "onto", "over", "under", "then", "than", "when", "what", "why",
        "how", "who", "whom", "our", "ours", "their", "theirs", "its", "his", "her",
        "him", "she", "they", "them", "one", "two", "three", "all", "any", "each",
        "per", "via", "out", "off", "about", "before", "after", "again", "once",
        "just", "like", "don", "does", "did", "let", "say", "said", "tell", "told",
        "now", "next", "here", "there", "back", "tie", "advance", "advancing",
        "sentence", "point", "slide", "talk", "move", "land", "wrap"
    ]
}
