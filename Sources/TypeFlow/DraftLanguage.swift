import AppKit
import NaturalLanguage

/// The draft's language, for the composer's local helpers: English (the default)
/// or Spanish (a draft written to get a quick ⌘K translation). Spanish switches the
/// shared spell checker to Spanish and pauses the English-only helpers, so Spanish
/// words are no longer "corrected" into English.
enum DraftLanguage: String {
    case english = "EN", spanish = "ES"

    /// On-device guess, constrained to English vs Spanish. Nil when there isn't
    /// enough text to tell — the caller keeps the language it has. Spanish-only
    /// characters (ñ, ¿, ¡, accented vowels) decide it from the first word, unless the
    /// rest is clearly English ("ask José to review it").
    static func detect(_ text: String) -> DraftLanguage? {
        let marked = text.contains(where: { "ñÑ¿¡áéíóúÁÉÍÓÚ".contains($0) })
        let words = text.split(whereSeparator: { !$0.isLetter }).count
        if marked, words < 4 || text.contains(where: { "¿¡".contains($0) }) { return .spanish }
        guard words >= 2 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .spanish]
        recognizer.processString(text)
        let guess = recognizer.languageHypotheses(withMaximum: 1).first
        if marked { return guess?.key == .english && (guess?.value ?? 0) >= 0.9 ? .english : .spanish }
        guard let (lang, p) = guess,
              p >= (words >= 3 ? 0.65 : 0.8) else { return nil }
        return lang == .spanish ? .spanish : .english
    }

    /// Spanish enough to translate instead of coach. Stricter than `detect`, where
    /// one accent decides: an English draft with some Spanish in it must still get
    /// its full check, so most words have to sit in clearly Spanish sentences.
    static func isMostlySpanish(_ text: String) -> Bool {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var spanish = 0, total = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range])
            let words = sentence.split(whereSeparator: { !$0.isLetter }).count
            total += words
            if spanishConfidence(sentence) >= 0.8 { spanish += words }
            return true
        }
        return total >= 3 && Double(spanish) >= 0.7 * Double(total) && spanishConfidence(text) >= 0.9
    }

    private static func spanishConfidence(_ text: String) -> Double {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .spanish]
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 2)[.spanish] ?? 0
    }

    /// The identifier this machine's spell checker offers for the language.
    var spellLanguage: String {
        let available = NSSpellChecker.shared.availableLanguages
        switch self {
        case .english:
            return available.first(where: { $0 == "en_US" })
                ?? available.first(where: { $0 == "en" })
                ?? available.first(where: { $0.hasPrefix("en") }) ?? "en"
        case .spanish:
            return available.first(where: { $0 == "es" })
                ?? available.first(where: { $0.hasPrefix("es") }) ?? "es"
        }
    }
}
