import Foundation

/// Fits dictated text into what's already in the field: a space when you continue right after a word,
/// a capital letter at the start of a sentence, a small letter when you continue one.
/// Without a readable field it falls back to "text + space".
enum Shaper {
    static func shape(_ raw: String, before: String?, words: [String]) -> String {
        var t = raw.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return t }
        guard let before else { return t.hasSuffix("\n") ? t : t + " " }

        let lastVisible = before.last { !$0.isWhitespace || $0 == "\n" }
        let startOfSentence = lastVisible == nil || lastVisible == "\n" || ".!?".contains(lastVisible!)
        if startOfSentence {
            t = capitalizeFirst(t)
        } else if shouldLowercase(t, words: words) {
            t = t.prefix(1).lowercased() + t.dropFirst()
        }
        if let last = before.last, !last.isWhitespace, let first = t.first, !".,!?:;)".contains(first) {
            t = " " + t
        }
        return t
    }

    private static func capitalizeFirst(_ s: String) -> String {
        guard let i = s.firstIndex(where: { $0.isLetter }) else { return s }
        return s.replacingCharacters(in: i...i, with: s[i].uppercased())
    }

    /// Whisper capitalises every utterance. Mid-sentence that's wrong, unless it's a name,
    /// an acronym, "I", or a word you spelled that way in your dictionary.
    private static func shouldLowercase(_ s: String, words: [String]) -> Bool {
        let first = String(s.prefix { $0.isLetter || $0 == "'" })
        guard let c = first.first, c.isUppercase else { return false }
        if first.count > 1, first.dropFirst().contains(where: { $0.isUppercase }) { return false }  // PR, iPhone
        if ["I", "I'm", "I've", "I'll", "I'd"].contains(first) { return false }
        if words.contains(where: { $0 == first || $0.hasPrefix(first + " ") }) { return false }
        return true
    }
}
