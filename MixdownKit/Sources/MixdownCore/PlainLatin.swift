import Foundation

extension StringProtocol {
    /// Like `folding(options: [.caseInsensitive], locale: nil)`, but without Foundation for ASCII
    /// text, which makes it many times faster for the single words it's mostly used on.
    var caseFolded: String {
        let isASCII = utf8.allSatisfy { $0 < 0x80 }
        return isASCII ? lowercased() : folding(options: [.caseInsensitive], locale: nil)
    }
}

extension String {
    /// Whether the text is all ASCII, accented Latin letters like `é` and `ß`, and typographic
    /// punctuation like `’`, `–` and `…`. Each byte below 0x80 of it is a character of its own, so
    /// it can be split into words by its bytes, which is many times faster.
    var isPlainLatin: Bool {
        var text = self
        return text.withUTF8 { bytes in
            var index = 0
            while index < bytes.count {
                switch bytes[index] {
                case ..<0x80:
                    index += 1
                // From U+00C0 to U+00FF.
                case 0xC3:
                    index += 2
                // From U+2010 to U+2027.
                case 0xE2 where bytes[index + 1] == 0x80 && (0x90...0xA7).contains(bytes[index + 2]):
                    index += 3
                default:
                    return false
                }
            }
            return true
        }
    }
}
