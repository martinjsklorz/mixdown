/// Tells quickly that text surely has none of a vocabulary's phrases, so the regular expression
/// that looks for them, which is slow with many phrases, only runs on the few lines that may.
struct VocabularyPrefilter {
    /// How each phrase starts, in lowercase ASCII up to the first space or other character, by its
    /// first byte.
    private var starts = [[[UInt8]]](repeating: [], count: 128)
    /// Whether there are phrases that start with a character that isn't ASCII, or a control one.
    private var hasOtherStarts = false

    /// - Parameter phrases: Case folded, with single spaces.
    init(_ phrases: some Sequence<String>) {
        for phrase in phrases {
            let start = phrase.utf8.prefix { (0x21...0x7E).contains($0) }.map(Self.lowercased)
            guard let first = start.first else {
                hasOtherStarts = true
                continue
            }
            if !starts[Int(first)].contains(start) { starts[Int(first)].append(start) }
        }
    }

    /// Whether one of the phrases may be in `text`, ignoring case, starting where a word may.
    /// `false` is certain.
    func mayMatch(in text: String) -> Bool {
        var text = text
        return text.withUTF8(mayMatch)
    }

    private func mayMatch(in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        var isInWord = false
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            guard byte < 0x80 else {
                guard !hasOtherStarts, let length = Self.lengthOfUnrelatedCharacter(at: index, in: bytes) else {
                    return true
                }
                index += length
                // It may or may not be a letter; if it is, checking what follows does no harm.
                isInWord = false
                continue
            }
            if hasOtherStarts, byte < 0x20 || byte == 0x7F { return true }
            if !isInWord, starts[Int(Self.lowercased(byte))].contains(where: { Self.has($0, at: index, in: bytes) }) {
                return true
            }
            isInWord = Self.isWordCharacter(byte)
            index += 1
        }
        return false
    }

    private static func has(_ start: [UInt8], at index: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        // A character that isn't ASCII but counts as one is no match here; `mayMatch` gets to it.
        index + start.count <= bytes.count
            && start.indices.allSatisfy { lowercased(bytes[index + $0]) == start[$0] }
    }

    /// How many bytes the character at `index` takes, if it surely isn't the same as an ASCII
    /// letter in another case: `K` (the Kelvin sign) is `k`, and `ß` is `ss`. `nil` if it may be.
    private static func lengthOfUnrelatedCharacter(at index: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        switch bytes[index] {
        // Accented Latin letters, but for `ß`.
        case 0xC3: bytes[index + 1] == 0x9F ? nil : 2
        // Cyrillic.
        case 0xD0, 0xD1: 2
        // Dashes, curly quotes, bullets and `…`.
        case 0xE2: bytes[index + 1] == 0x80 && (0x90...0xA7).contains(bytes[index + 2]) ? 3 : nil
        // Chinese.
        case 0xE4...0xE9: 3
        default: nil
        }
    }

    private static func isWordCharacter(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x5F: true
        default: false
        }
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        (0x41...0x5A).contains(byte) ? byte + 0x20 : byte
    }
}
