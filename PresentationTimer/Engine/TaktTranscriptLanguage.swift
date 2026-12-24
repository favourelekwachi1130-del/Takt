import Foundation

/// Language tags on verbatim meeting lines. Takt never translates the transcript.
/// Unknown stays unknown rather than guessing a default language.
enum TaktTranscriptLanguage {
    /// ISO 639-2 undetermined. Stored as `nil` on lines; this token is for tool output.
    static let unknownCode = "und"

    /// Empty, undetermined, or placeholder values become unknown (`nil`).
    static func normalized(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        if ["und", "unknown", "un", "zxx", "mul", "auto"].contains(lowered) {
            return nil
        }
        if let dash = lowered.firstIndex(of: "-") {
            let language = String(lowered[..<dash])
            return language.isEmpty ? nil : language
        }
        if let underscore = lowered.firstIndex(of: "_") {
            let language = String(lowered[..<underscore])
            return language.isEmpty ? nil : language
        }
        return lowered
    }

    static func code(for line: TaktTranscriptLine) -> String {
        normalized(line.language) ?? unknownCode
    }

    static func displayName(for code: String?) -> String {
        guard let normalized = normalized(code) else { return "Unknown language" }
        return Locale.current.localizedString(forLanguageCode: normalized)?.capitalized ?? normalized
    }

    /// Unique known languages in first-seen order, then unknown if any line lacked a tag.
    static func present(in lines: [TaktTranscriptLine]) -> [String] {
        var seen: [String] = []
        var sawUnknown = false
        for line in lines where line.isFinal {
            if let code = normalized(line.language) {
                if !seen.contains(code) { seen.append(code) }
            } else {
                sawUnknown = true
            }
        }
        if sawUnknown { seen.append(unknownCode) }
        return seen
    }

    static func isMixed(_ lines: [TaktTranscriptLine]) -> Bool {
        let known = Set(lines.compactMap { normalized($0.language) })
        return known.count > 1
    }
}
