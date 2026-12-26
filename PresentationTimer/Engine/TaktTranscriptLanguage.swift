import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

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
        let token: String
        if let dash = lowered.firstIndex(of: "-") {
            token = String(lowered[..<dash])
        } else if let underscore = lowered.firstIndex(of: "_") {
            token = String(lowered[..<underscore])
        } else {
            token = lowered
        }
        guard !token.isEmpty else { return nil }
        return aliases[token] ?? token
    }

    /// Keeps a short line in the language already heard when this window could not name one.
    /// A named language on this line always wins, including a real switch mid-meeting.
    /// A meeting that already switched languages does not carry the previous tag.
    static func carried(
        detected: String?,
        previous: String?,
        text: String,
        mixedMeeting: Bool = false
    ) -> String? {
        if let detected = normalized(detected) { return detected }
        if mixedMeeting { return nil }
        let words = text.split { $0.isWhitespace || $0.isNewline }
        guard words.count <= 4 else { return nil }
        return normalized(previous)
    }

    /// Whisper and locale tags that should land on the same ISO code.
    private static let aliases: [String: String] = [
        "eng": "en", "english": "en",
        "fra": "fr", "fre": "fr", "french": "fr",
        "deu": "de", "ger": "de", "german": "de",
        "spa": "es", "spanish": "es",
        "ita": "it", "italian": "it",
        "por": "pt", "portuguese": "pt",
        "nld": "nl", "dut": "nl", "dutch": "nl",
        "zho": "zh", "chi": "zh", "chinese": "zh", "cmn": "zh",
        "jpn": "ja", "japanese": "ja",
        "kor": "ko", "korean": "ko",
        "rus": "ru", "russian": "ru",
        "ara": "ar", "arabic": "ar",
        "hin": "hi", "hindi": "hi",
        "pol": "pl", "polish": "pl",
        "tur": "tr", "turkish": "tr",
        "ukr": "uk", "ukrainian": "uk",
        "vie": "vi", "vietnamese": "vi",
        "tha": "th", "thai": "th",
        "swe": "sv", "swedish": "sv",
        "nob": "no", "nor": "no", "norwegian": "no",
        "dan": "da", "danish": "da",
        "fin": "fi", "finnish": "fi",
        "ces": "cs", "cze": "cs", "czech": "cs",
        "ron": "ro", "rum": "ro", "romanian": "ro",
        "hun": "hu", "hungarian": "hu",
        "ell": "el", "gre": "el", "greek": "el",
        "heb": "he", "hebrew": "he",
        "ind": "id", "indonesian": "id",
        "msa": "ms", "may": "ms", "malay": "ms",
        "yue": "yue", "cantonese": "yue"
    ]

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

/// On-device language of already transcribed words. Used when the speech engine
/// does not name a language. Never translates, and never guesses from a few letters.
enum TaktSpokenLanguage {
    static func detect(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { return nil }
        #if canImport(NaturalLanguage)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        guard let language = recognizer.dominantLanguage else { return nil }
        let confidence = recognizer.languageHypotheses(withMaximum: 1)[language] ?? 0
        guard confidence >= 0.55 else { return nil }
        return TaktTranscriptLanguage.normalized(language.rawValue)
        #else
        return nil
        #endif
    }

    static func tagged(
        engineLanguage: String?,
        text: String,
        previous: String?,
        mixedMeeting: Bool = false
    ) -> String? {
        let detected = TaktTranscriptLanguage.normalized(engineLanguage) ?? detect(in: text)
        return TaktTranscriptLanguage.carried(
            detected: detected,
            previous: previous,
            text: text,
            mixedMeeting: mixedMeeting
        )
    }
}

/// Saved names and terms used as on-device decode hints. Never a translation.
enum TaktListenHints {
    private static let lock = NSLock()
    private static var stored: [String] = []

    static var terms: [String] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = cleaned(newValue)
            lock.unlock()
        }
    }

    static func terms(from cards: [TaktKnowledgeCard]) -> [String] {
        cleaned(cards.flatMap { card -> [String] in
            switch card.kind {
            case .vocabulary, .person, .project:
                return [card.topic, card.note]
            default:
                return []
            }
        })
    }

    static func promptText() -> String {
        terms.prefix(24).joined(separator: ", ")
    }

    private static func cleaned(_ raw: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= 2, trimmed.count <= 40 else { continue }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { continue }
            result.append(trimmed)
            if result.count == 24 { break }
        }
        return result
    }
}

/// Word error against a known transcript. Used to measure a finished meeting on device.
enum TaktTranscriptAccuracy {
    static func wordErrorRate(reference: String, hypothesis: String) -> Double {
        let ref = words(reference)
        let hyp = words(hypothesis)
        if ref.isEmpty { return hyp.isEmpty ? 0 : 1 }
        let distance = levenshtein(ref, hyp)
        return Double(distance) / Double(ref.count)
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private static func levenshtein(_ left: [String], _ right: [String]) -> Int {
        if left.isEmpty { return right.count }
        if right.isEmpty { return left.count }
        var previous = Array(0...right.count)
        for (i, leftWord) in left.enumerated() {
            var current = [i + 1]
            for (j, rightWord) in right.enumerated() {
                let cost = leftWord == rightWord ? 0 : 1
                current.append(min(
                    previous[j + 1] + 1,
                    current[j] + 1,
                    previous[j] + cost
                ))
            }
            previous = current
        }
        return previous[right.count]
    }
}
