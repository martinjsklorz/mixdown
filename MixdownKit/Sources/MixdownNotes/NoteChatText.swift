import Foundation

/// Splitting chat questions and notes into words to match.
enum NoteChatText {
    /// The words of `text` as written: runs of letters, digits and apostrophes.
    static func words(in text: some StringProtocol) -> [String] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'’")) }
            .filter { !$0.isEmpty }
    }

    /// The words of `text` to search for: folded to lowercase without accents, without
    /// `stopwords`, and with an English plural `s` dropped, so "Releases" finds "release".
    static func terms(in text: some StringProtocol) -> [String] {
        foldedWords(in: String(text)).compactMap { term in
            guard !isSingleCharacter(term) || term.first?.isNumber == true, !stopwords.contains(term) else {
                return nil
            }
            return singular(term)
        }
    }

    /// Every word of `text` folded like `terms(in:)`, stopwords and single letters too.
    static func allTerms(in text: String) -> [String] {
        foldedWords(in: text).map(singular)
    }

    /// `word` folded like `terms(in:)`, whether or not it's a stopword or a single letter.
    static func term(_ word: some StringProtocol) -> String {
        singular(folded(word))
    }

    private static func folded(_ word: some StringProtocol) -> String {
        var term = word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        if term.hasSuffix("'s") || term.hasSuffix("’s") { term.removeLast(2) }
        return term
    }

    private static func isSingleCharacter(_ term: String) -> Bool {
        // Counting characters takes longer, and only matters for text that isn't ASCII.
        term.utf8.allSatisfy { $0 < 0x80 } ? term.utf8.count == 1 : term.count == 1
    }

    private static func singular(_ term: String) -> String {
        guard term.utf8.last == UInt8(ascii: "s") else { return term }
        guard term.count > 3, term.hasSuffix("s"), !["ss", "us", "is"].contains(where: term.hasSuffix) else {
            return term
        }
        return String(term.dropLast())
    }

    // MARK: Folding whole texts

    /// `words(in: text)`, each `folded(_:)`. Indexing a note folds every word in it, so this reads
    /// the text's bytes, and only takes what it can't tell from those the slower way: single words
    /// with letters like `ß`, and text in scripts other than Latin as a whole.
    private static func foldedWords(in text: String) -> [String] {
        var text = text
        return text.withUTF8(foldedWords) ?? words(in: text).map(folded)
    }

    /// `foldedWords(in:)` of the text with these UTF-8 bytes; `nil` if it has characters that take
    /// a closer look at the text.
    private static func foldedWords(in bytes: UnsafeBufferPointer<UInt8>) -> [String]? {
        var words: [String] = []
        var word = OpenWord()
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "'"):
                word.append(byte, at: index)
                index += 1
            case UInt8(ascii: "A")...UInt8(ascii: "Z"):
                word.append(byte + 0x20, at: index)
                index += 1
            case ..<0x80:
                word.end(at: index, in: bytes, addingTo: &words)
                index += 1
            // From U+00C0 to U+00FF: letters, but for `×` and `÷`.
            case 0xC3 where index + 1 < bytes.count:
                if bytes[index + 1] == 0x97 || bytes[index + 1] == 0xB7 {
                    word.end(at: index, in: bytes, addingTo: &words)
                } else {
                    word.append(LatinLetters.plain(afterC3: bytes[index + 1]), at: index)
                }
                index += 2
            // From U+2010 to U+2027: `’`, and dashes, other curly quotes, bullets and `…`.
            case 0xE2
            where index + 2 < bytes.count && bytes[index + 1] == 0x80
                && (0x90...0xA7).contains(bytes[index + 2]):
                if bytes[index + 2] == 0x99 {
                    for offset in 0..<3 { word.append(bytes[index + offset], at: index) }
                } else {
                    word.end(at: index, in: bytes, addingTo: &words)
                }
                index += 3
            default:
                return nil
            }
        }
        word.end(at: bytes.count, in: bytes, addingTo: &words)
        return words
    }

    /// The word `foldedWords(in:)` is reading.
    private struct OpenWord {
        /// Folded so far.
        private var folded: [UInt8] = []
        /// Where it starts in the text.
        private var start = 0
        /// Whether it has letters that aren't a plain letter with an accent, like `ß`, so only
        /// `NoteChatText.folded(_:)` can fold it.
        private var isSpecial = false

        /// Adds a folded `byte`, 0 for a letter it can't fold, of the character at `index`.
        mutating func append(_ byte: UInt8, at index: Int) {
            if folded.isEmpty { start = index }
            if byte == 0 { isSpecial = true }
            folded.append(byte)
        }

        /// Adds the word, if there is one, to `words` and starts the next.
        mutating func end(at end: Int, in bytes: UnsafeBufferPointer<UInt8>, addingTo words: inout [String]) {
            guard !folded.isEmpty else { return }
            defer {
                folded.removeAll(keepingCapacity: true)
                isSpecial = false
            }
            if isSpecial {
                let written = String(decoding: bytes[start..<end], as: UTF8.self)
                words += NoteChatText.words(in: written).map(NoteChatText.folded)
                return
            }
            // Without the apostrophes around it, then without a possessive `'s`.
            var word = folded[...]
            while let length = apostropheLength(atStartOf: word) { word.removeFirst(length) }
            while let length = apostropheLength(atEndOf: word) { word.removeLast(length) }
            guard !word.isEmpty else { return }
            if word.last == UInt8(ascii: "s"), let length = apostropheLength(atEndOf: word.dropLast()) {
                word.removeLast(length + 1)
            }
            words.append(String(decoding: word, as: UTF8.self))
        }
    }

    /// `’` in UTF-8.
    private static let apostrophe: [UInt8] = [0xE2, 0x80, 0x99]

    private static func apostropheLength(atStartOf word: ArraySlice<UInt8>) -> Int? {
        switch word.first {
        case UInt8(ascii: "'"): 1
        case apostrophe[0]: word.starts(with: apostrophe) ? 3 : nil
        default: nil
        }
    }

    private static func apostropheLength(atEndOf word: ArraySlice<UInt8>) -> Int? {
        switch word.last {
        case UInt8(ascii: "'"): 1
        case apostrophe[2]: word.suffix(3).elementsEqual(apostrophe) ? 3 : nil
        default: nil
        }
    }

    static func isStopword(_ word: String) -> Bool {
        stopwords.contains(word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
    }

    /// Words too common to search for, in English and German, folded like `terms(in:)`.
    static let stopwords: Set<String> = [
        // English
        "a", "about", "after", "again", "all", "also", "am", "an", "and", "any", "are", "as", "at", "be", "been",
        "before", "being", "but", "by", "can", "could", "did", "do", "does", "doing", "done", "for", "from", "get",
        "got", "had", "has", "have", "having", "he", "her", "here", "him", "his", "how", "i", "if", "in", "into",
        "is", "it", "its", "just", "let", "lets", "me", "my", "of", "on", "or", "our", "ours", "out", "over",
        "please", "said", "say", "she", "should", "so", "some", "tell", "than", "that", "the", "their", "them",
        "then", "there", "these", "they", "this", "those", "to", "up", "us", "was", "we", "were", "what", "when",
        "where", "which", "who", "whom", "why", "will", "with", "would", "you", "your", "happen", "happened",
        "talk", "talked", "discuss", "discussed", "mention", "mentioned", "know", "anything", "something",
        // German
        "aber", "alle", "als", "am", "an", "auch", "auf", "aus", "bei", "bin", "bis", "da", "das", "dass", "dem",
        "den", "der", "des", "die", "dies", "diese", "dieser", "doch", "du", "ein", "eine", "einem", "einen",
        "einer", "es", "fur", "gab", "gibt", "hab", "habe", "haben", "hat", "hatte", "hatten", "ich", "ihr", "im",
        "in", "ist", "ja", "kann", "mal", "man", "mein", "meine", "mir", "mit", "nach", "nicht", "noch", "nur",
        "oder", "ob", "sich", "sie", "sind", "so", "uber", "um", "und", "uns", "unser", "unsere", "von", "vor",
        "war", "waren", "was", "welche", "welcher", "wenn", "wer", "wie", "wir", "wo", "zu", "zum", "zur",
        "besprochen", "gesagt", "passiert",
    ]
}
