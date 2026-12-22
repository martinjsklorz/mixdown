import Foundation

// Notes run to hundreds of thousands of characters, and comparing `Character`s, which looks up how
// each combines with its neighbors, is a hundred times slower than comparing bytes. So these look
// at the bytes, and leave text where the two could differ to the slower way.

extension StringProtocol {
    /// The text on a single line, with each run of whitespace and line breaks made one space and
    /// none at either end. How `MarkdownBlock.plainText(_:)` reads text back, so text written this
    /// way reads back as it was.
    var collapsingWhitespace: String {
        if isWhitespaceCollapsed { return String(self) }
        return split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether `collapsingWhitespace` surely changes nothing, so the text's words are what's
    /// between its spaces. `false` if that takes a closer look.
    var isWhitespaceCollapsed: Bool {
        utf8.withContiguousStorageIfAvailable { bytes in
            // The start and end count as spaces: there may be none next to them.
            var isAfterSpace = true
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                switch byte {
                case 0x20:
                    if isAfterSpace { return false }
                    isAfterSpace = true
                    index += 1
                    continue
                case 0x21...0x7E:
                    index += 1
                // Letters and punctuation that don't combine with a space before them: accented
                // Latin, basic Cyrillic and Chinese ones, and from U+2010 to U+2027.
                case 0xC3, 0xD0, 0xD1:
                    index += 2
                case 0xE5...0xE8:
                    index += 3
                case 0xE2 where bytes[index + 1] == 0x80 && (0x90...0xA7).contains(bytes[index + 2]):
                    index += 3
                default:
                    return false
                }
                isAfterSpace = false
            }
            return !isAfterSpace || bytes.isEmpty
        } ?? false
    }
}

extension Substring {
    /// Like `trimmingCharacters(in: .whitespaces)`, without copying the text.
    var trimmingSpaces: Substring {
        var bytes = utf8[...]
        while let first = bytes.first, first == 0x20 || first == 0x09 { bytes.removeFirst() }
        while let last = bytes.last, last == 0x20 || last == 0x09 { bytes.removeLast() }
        let trimmed = Substring(bytes)
        guard let first = trimmed.unicodeScalars.first, let last = trimmed.unicodeScalars.last else { return trimmed }
        if Self.isSpace(first) || Self.isSpace(last) { return trimmed.trimmingCharacters(in: .whitespaces)[...] }
        return trimmed
    }

    /// Whether `scalar` may be in `CharacterSet.whitespaces`, other than a space or tab.
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        guard !scalar.isASCII else { return false }
        return scalar.properties.generalCategory == .spaceSeparator || scalar.properties.generalCategory == .format
    }
}

extension String {
    /// Whether the text has a `\r`, on its own or in a `\r\n`.
    var hasCarriageReturn: Bool {
        var text = self
        return text.withUTF8 { $0.offset(of: 0x0D) != nil }
    }

    /// Calls `body` with each line of the text, without its `\n`, until it returns `false`. An
    /// empty text has one empty line. Expects `Frontmatter.normalized(_:)` text.
    func forEachLine(_ body: (Substring) -> Bool) {
        // `\r\n`, which only odd text still has once normalized, is a single `Character` and no
        // line's end.
        guard !hasCarriageReturn else {
            for line in split(separator: "\n", omittingEmptySubsequences: false) where !body(line) { return }
            return
        }
        var text = self
        text.makeContiguousUTF8()
        var start = text.startIndex
        while true {
            let rest = text.utf8[start...]
            let length = rest.withContiguousStorageIfAvailable { $0.offset(of: 0x0A) } ?? nil
            guard let length else {
                _ = body(text[start...])
                return
            }
            let end = text.utf8.index(start, offsetBy: length)
            guard body(text[start..<end]) else { return }
            start = text.utf8.index(after: end)
        }
    }
}

extension UnsafeBufferPointer<UInt8> {
    /// The offset of the first `byte`.
    fileprivate func offset(of byte: UInt8) -> Int? {
        guard let baseAddress, let found = memchr(baseAddress, Int32(byte), count) else { return nil }
        return UnsafePointer(found.assumingMemoryBound(to: UInt8.self)) - baseAddress
    }
}
