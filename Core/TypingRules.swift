import Foundation

public enum CapStyle { case none, words, sentences, all }

public enum TypingRules {
    /// The word being typed, and the finished word before it.
    public static func words(before: String) -> (current: String, previous: String?) {
        func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "'" || c == "\u{2019}" || c == "_" }
        let current = String(before.reversed().prefix(while: isWordChar).reversed())
        let rest = before.dropLast(current.count)
        guard let last = rest.last, last == " " else { return (current, nil) }
        let trimmed = rest.reversed().drop(while: { $0 == " " })
        let prev = String(trimmed.prefix(while: isWordChar).reversed())
        return (current, prev.isEmpty ? nil : prev)
    }

    public static func shouldCapitalize(before: String?, style: CapStyle) -> Bool {
        switch style {
        case .none: return false
        case .all: return true
        case .words: return before?.last.map { $0.isWhitespace } ?? true
        case .sentences:
            guard let b = before, let last = b.last else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            let t = b.reversed().drop(while: { $0.isWhitespace && !$0.isNewline })
            guard let c = t.first else { return true }
            if c.isNewline { return true }
            let skipClosers = t.drop(while: { "\")'\u{201D}\u{2019}".contains($0) })
            return skipClosers.first.map { ".!?".contains($0) } ?? false
        }
    }

    /// Two quick spaces after a word become a full stop.
    public static func doubleSpaceMakesPeriod(before: String) -> Bool {
        guard before.hasSuffix(" "), let c = before.dropLast().last else { return false }
        return c.isLetter || c.isNumber || ")\"'".contains(c)
    }

    /// After a suggestion or swipe adds a space, typing . , ? ! moves up against the word.
    public static func hugsPreviousWord(_ s: String) -> Bool { [".", ",", "?", "!", ":", ";", ")"].contains(s) }

    public static let alternates: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å"], "c": ["ç", "ć", "č"], "e": ["è", "é", "ê", "ë", "ē"],
        "i": ["ì", "í", "î", "ï"], "l": ["ł"], "n": ["ñ", "ń"], "o": ["ò", "ó", "ô", "ö", "õ", "ø", "œ"],
        "s": ["ß", "ś", "š"], "u": ["ù", "ú", "û", "ü"], "y": ["ÿ"], "z": ["ž", "ź", "ż"],
        ".": ["…", "!", "?", ",", ":", ";", "'", "\"", "-"], ",": ["!", "?", "'", "\"", ";", ":"], "@": [".com", ",", "_", "-"],
        "/": [".com", ",", "-", "_"], "$": ["€", "£", "¥", "¢"], "-": ["–", "—", "•"], "?": ["¿"], "!": ["¡"],
        "\"": ["“", "”", "„", "«", "»"], "'": ["‘", "’", "`"], "&": ["§"], "0": ["°"], "%": ["‰"], "=": ["≠", "≈"],
    ]
    /// Gboard-style: hold the top row for digits.
    public static let topRowDigits = Dictionary(uniqueKeysWithValues: zip("qwertyuiop".map(String.init), "1234567890".map(String.init)))

    public static func holdOptions(_ key: String, numberRow: Bool) -> [String] {
        var o = alternates[key] ?? []
        if !numberRow, let d = topRowDigits[key] { o.insert(d, at: 0) }
        return o
    }
}
