import Foundation

/// Finds a search term in lines of notes like `localizedStandardContains(_:)` does, ignoring case
/// and accents, but much faster: that takes microseconds for each line, and a folder of notes has
/// hundreds of thousands.
///
/// Compares bytes, with accented Latin letters taken as their plain ones, for lines and terms of
/// just the characters it knows, and asks `localizedStandardContains(_:)` about the rest.
struct NoteTextMatcher {
    let term: String
    /// `term` in plain lowercase letters; `nil` if it has characters that can't be compared as bytes.
    private let folded: [UInt8]?

    /// The languages in which `i` and `I`, and a letter with an accent and one without, are surely
    /// the same letter. In Turkish or Swedish, say, they needn't be.
    private static let languages: Set = ["en", "de", "fr", "it", "nl", "pt"]

    init(_ term: String, locale: Locale = .current) {
        self.term = term
        let isKnownLanguage = Self.languages.contains(locale.language.languageCode?.identifier ?? "")
        var folded: [UInt8] = []
        var term = term
        let isKnown = term.withUTF8 { bytes in
            var index = 0
            while index < bytes.count {
                guard let (byte, length) = Self.foldedByte(at: index, in: bytes), byte != Self.other else {
                    return false
                }
                folded.append(byte)
                index += length
            }
            return !folded.isEmpty
        }
        self.folded = isKnown && isKnownLanguage ? folded : nil
    }

    func matches(_ text: String) -> Bool {
        guard let folded else { return text.localizedStandardContains(term) }
        let match = text.utf8.withContiguousStorageIfAvailable { Self.contains(folded, in: $0) } ?? nil
        return match ?? text.localizedStandardContains(term)
    }

    /// Whether `term` is in `text`; `nil` if `text` has characters that take a closer look.
    private static func contains(_ term: [UInt8], in text: UnsafeBufferPointer<UInt8>) -> Bool? {
        let first = term[0]
        var index = 0
        var isFound = false
        while index < text.count {
            let byte = text[index]
            if byte < 0x80 {
                if !isFound, fold[Int(byte)] == first { isFound = hasPrefix(term, at: index, in: text) }
                index += 1
            } else {
                guard let (folded, length) = foldedByte(at: index, in: text) else { return nil }
                if !isFound, folded == first { isFound = hasPrefix(term, at: index, in: text) }
                index += length
            }
        }
        return isFound
    }

    private static func hasPrefix(_ term: [UInt8], at start: Int, in text: UnsafeBufferPointer<UInt8>) -> Bool {
        var index = start
        for byte in term {
            guard index < text.count, let (folded, length) = foldedByte(at: index, in: text), folded == byte else {
                return false
            }
            index += length
        }
        return true
    }

    /// What `foldedByte(at:in:)` gives for a character that's no letter, digit or space. No term
    /// that's compared as bytes has any, so it matches nothing.
    private static let other: UInt8 = 0

    /// The plain lowercase letter, digit or space the character at `index` counts as, and how many
    /// bytes it takes. `nil` if that can't be told, as for letters without a plain one, like `ß`,
    /// and marks that combine with the letter before them.
    private static func foldedByte(
        at index: Int,
        in bytes: UnsafeBufferPointer<UInt8>
    ) -> (byte: UInt8, length: Int)? {
        let byte = bytes[index]
        if byte < 0x80 { return (fold[Int(byte)], 1) }
        if byte == 0xC3, index + 1 < bytes.count {
            let letter = LatinLetters.plain(afterC3: bytes[index + 1])
            return letter == 0 ? nil : (letter, 2)
        }
        // Dashes, curly quotes, bullets and `…`, from U+2010 to U+2027.
        if byte == 0xE2, index + 2 < bytes.count, bytes[index + 1] == 0x80, (0x90...0xA7).contains(bytes[index + 2]) {
            return (other, 3)
        }
        return nil
    }

    /// ASCII letters in lowercase, digits and the space as they are, and the rest as `other`.
    private static let fold: [UInt8] = (0..<128).map { (byte: UInt8) in
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): byte + 0x20
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"), 0x20: byte
        default: other
        }
    }
}

/// The accented letters from U+00C0 to U+00FF without their accents.
enum LatinLetters {
    /// The plain lowercase letter of the character with the UTF-8 bytes `0xC3` and `byte`, like `u`
    /// for `Ü`; 0 for those that aren't a plain letter with an accent, like `ß`, `ø` and `×`.
    static func plain(afterC3 byte: UInt8) -> UInt8 {
        // Upper and lower case are 0x20 apart, but for `ÿ`, where uppercase has `ß`.
        if byte == 0xBF { return UInt8(ascii: "y") }
        switch byte | 0x20 {
        case 0xA0...0xA5: return UInt8(ascii: "a")
        case 0xA7: return UInt8(ascii: "c")
        case 0xA8...0xAB: return UInt8(ascii: "e")
        case 0xAC...0xAF: return UInt8(ascii: "i")
        case 0xB1: return UInt8(ascii: "n")
        case 0xB2...0xB6: return UInt8(ascii: "o")
        case 0xB9...0xBC: return UInt8(ascii: "u")
        case 0xBD: return UInt8(ascii: "y")
        default: return 0
        }
    }
}
