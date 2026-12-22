import Foundation

/// A block-level element of a Markdown document. Inline Markdown (emphasis, links, code spans)
/// stays in the text; render it with `MarkdownBlock.inline(_:)`.
///
/// Covers the blocks notes realistically contain. Anything else (tables, HTML) becomes a
/// paragraph and shows as written. Line breaks inside a block are kept, like Obsidian does.
public enum MarkdownBlock: Sendable, Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    /// `number` is `nil` for bullets. `depth` is the nesting level, starting at 0.
    case listItem(number: Int?, depth: Int, text: String)
    case quote(String)
    case code(language: String?, text: String)
    case rule

    public static func parse(_ markdown: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        forEach(in: markdown) {
            blocks.append($0)
            return true
        }
        return blocks
    }

    /// Calls `body` with each block of `markdown`, in order, until it returns `false`. Only reads
    /// as far as that, so finding something near the start of a long note is quick.
    static func forEach(in markdown: String, _ body: (MarkdownBlock) -> Bool) {
        var parser = Parser()
        var isStopped = false
        // `\r\n` is a single `Character`, so it has to go before splitting on `\n`.
        Frontmatter.withoutCarriageReturns(markdown).forEachLine { line in
            parser.consume(line)
            isStopped = !parser.takeBlocks().allSatisfy(body)
            return !isStopped
        }
        guard !isStopped else { return }
        parser.close()
        _ = parser.takeBlocks().allSatisfy(body)
    }

    /// Inline Markdown as an attributed string, keeping line breaks. Falls back to the raw text.
    public static func inline(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }

    /// Inline Markdown reduced to plain text on a single line.
    public static func plainText(_ markdown: String) -> String {
        (unformattedText(markdown) ?? String(inline(markdown).characters)).collapsingWhitespace
    }

    /// What `inline(_:)` makes of `markdown` if that takes no Markdown parser to tell: text with
    /// none of the characters that start inline Markdown, optionally after a transcript line's
    /// `**[00:01:02] Speaker:** `. That's most lines of a note, and the parser is slow enough that
    /// reading a folder of long transcripts with it takes minutes. `nil` for anything else.
    static func unformattedText(_ markdown: String) -> String? {
        var markdown = markdown
        return markdown.withUTF8 { bytes -> String? in
            guard let first = bytes.first else { return "" }
            guard first == UInt8(ascii: "*") else {
                // Not a number or symbol, which might start a block.
                guard isLetter(first) || first == UInt8(ascii: "\"") || first == UInt8(ascii: "("),
                    bytes.allSatisfy(isUnformatted)
                else { return nil }
                return String(decoding: bytes, as: UTF8.self)
            }
            // The label: `**[`, the time, `]`, maybe a speaker, `**`, then a space or nothing.
            guard bytes.count > 4, bytes[1] == UInt8(ascii: "*"), bytes[2] == UInt8(ascii: "["),
                let bracket = bytes[3...].firstIndex(where: { !(0x30...0x3A).contains($0) }),
                bytes[bracket] == UInt8(ascii: "]"),
                let end = bytes[(bracket + 1)...].firstIndex(where: { !isUnformatted($0) }),
                end + 1 < bytes.count, bytes[end] == UInt8(ascii: "*"), bytes[end + 1] == UInt8(ascii: "*"),
                // After a space, `**` doesn't close.
                (0x21...0x7E).contains(bytes[end - 1]),
                end + 2 == bytes.count || bytes[end + 2] == 0x20,
                bytes[(end + 2)...].allSatisfy(isUnformatted)
            else { return nil }
            return String(decoding: bytes[2..<end], as: UTF8.self)
                + String(decoding: bytes[(end + 2)...], as: UTF8.self)
        }
    }

    /// Whether `byte` is part of text that's no Markdown: not one of the characters that can start
    /// inline Markdown, an entity or a table, nor a control character.
    private static func isUnformatted(_ byte: UInt8) -> Bool {
        switch byte {
        case ..<0x20, 0x7F: false
        case UInt8(ascii: "\\"), UInt8(ascii: "`"), UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "["),
            UInt8(ascii: "]"), UInt8(ascii: "<"), UInt8(ascii: ">"), UInt8(ascii: "&"), UInt8(ascii: "~"),
            UInt8(ascii: "^"), UInt8(ascii: "|"):
            false
        default: true
        }
    }

    /// Whether `byte` starts a letter: an ASCII one, or an accented Latin, Cyrillic or Chinese one.
    static func isLetter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"): true
        case 0xC3, 0xD0, 0xD1, 0xE4...0xE9: true
        default: false
        }
    }
}

// MARK: - Parser

/// Line-based parser for a CommonMark subset. Lists don't nest other blocks, and a blank line
/// always ends the current block. Its line classification is internal so renaming can find a
/// note's title heading.
struct Parser {
    /// Text is kept with its line breaks.
    private enum OpenBlock {
        case paragraph(String)
        case listItem(number: Int?, depth: Int, text: String)
        case quote(String)
        case code(fence: Substring, language: String?, lines: [String])
    }

    /// The blocks closed since the last `takeBlocks()`.
    private var blocks: [MarkdownBlock] = []
    /// The block following lines may be added to.
    private var open: OpenBlock?
    /// Indents of the enclosing list items, outermost first. Determines an item's depth.
    private var listIndents: [Int] = []

    /// Reads the next line.
    mutating func consume(_ line: Substring) {
        if case .code(let fence, let language, var lines) = open {
            if Self.isClosingFence(line, for: fence) {
                close()
            } else {
                // Let go of first, so adding to it doesn't copy it.
                open = nil
                lines.append(String(line))
                open = .code(fence: fence, language: language, lines: lines)
            }
            return
        }

        let trimmedLine = line.trimmingSpaces
        if trimmedLine.isEmpty {
            close()
            return
        }
        if Self.isPlainText(trimmedLine) {
            addText(String(trimmedLine))
            return
        }

        let trimmed = String(trimmedLine)
        if let (fence, language) = Self.openingFence(trimmedLine) {
            start(.code(fence: fence, language: language, lines: []))
        } else if let (level, text) = Self.atxHeading(trimmedLine) {
            start(nil)
            blocks.append(.heading(level: level, text: text))
        } else if case .paragraph(let text) = open, let level = Self.setextLevel(trimmed) {
            open = nil
            blocks.append(.heading(level: level, text: text))
        } else if Self.isRule(trimmed) {
            start(nil)
            blocks.append(.rule)
        } else if let (indent, number, text) = Self.listItem(line) {
            close()
            open = .listItem(number: number, depth: depth(forIndent: indent), text: text)
        } else if trimmed.hasPrefix(">") {
            var content = trimmed.dropFirst()
            if content.first == " " { content = content.dropFirst() }
            if case .quote(let text) = open {
                open = .quote(text + "\n" + content)
            } else {
                start(.quote(String(content)))
            }
        } else {
            addText(trimmed)
        }
    }

    /// The blocks read since the last call. The one following lines may still be added to isn't
    /// one of them until `close()`.
    mutating func takeBlocks() -> [MarkdownBlock] {
        guard !blocks.isEmpty else { return [] }
        defer { blocks.removeAll(keepingCapacity: true) }
        return blocks
    }

    /// Adds a line of plain text, which continues the open block (CommonMark's "lazy
    /// continuation") or starts a paragraph.
    private mutating func addText(_ line: String) {
        let block = open
        // Let go of, so adding to its text doesn't copy it.
        open = nil
        switch consume block {
        case .paragraph(var text):
            text.append("\n")
            text.append(line)
            open = .paragraph(text)
        case .listItem(let number, let depth, var text):
            text.append("\n")
            text.append(line)
            open = .listItem(number: number, depth: depth, text: text)
        case .quote(var text):
            text.append("\n")
            text.append(line)
            open = .quote(text)
        case .code, nil:
            start(.paragraph(line))
        }
    }

    /// Closes the open block and any list, then opens `block`.
    private mutating func start(_ block: OpenBlock?) {
        close()
        listIndents.removeAll()
        open = block
    }

    /// Ends the open block, if there is one.
    mutating func close() {
        switch open {
        case .paragraph(let text):
            blocks.append(.paragraph(text))
        case .listItem(let number, let depth, let text):
            blocks.append(.listItem(number: number, depth: depth, text: text))
        case .quote(let text):
            blocks.append(.quote(text))
        case .code(_, let language, let lines):
            blocks.append(.code(language: language, text: lines.joined(separator: "\n")))
        case nil:
            break
        }
        open = nil
    }

    /// Items indented further than the previous one nest below it; items at an earlier indent
    /// go back to that level.
    private mutating func depth(forIndent indent: Int) -> Int {
        while let last = listIndents.last, last > indent { listIndents.removeLast() }
        if listIndents.last != indent { listIndents.append(indent) }
        return listIndents.count - 1
    }

    // MARK: Line classification

    /// Whether `trimmed`, a line without the whitespace around it, is surely text, judged by how it
    /// starts: with a letter, a bracket or a quote, or with `**` and more text, like a transcript
    /// line. Most lines are, and needn't be checked for being anything else.
    private static func isPlainText(_ trimmed: Substring) -> Bool {
        var bytes = trimmed.utf8.makeIterator()
        guard let first = bytes.next() else { return false }
        switch first {
        case UInt8(ascii: "["), UInt8(ascii: "("), UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "|"):
            return true
        case UInt8(ascii: "*"):
            guard bytes.next() == first, let third = bytes.next() else { return false }
            return (0x21...0x7E).contains(third) && third != first
        default:
            return MarkdownBlock.isLetter(first)
        }
    }

    /// `## Title ##` → (2, "Title"). A `#` must be followed by a space, so `#tag` is not a heading.
    static func atxHeading(_ trimmed: Substring) -> (Int, String)? {
        guard trimmed.utf8.first == UInt8(ascii: "#") else { return nil }
        let level = trimmed.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.isEmpty || rest.first?.isWhitespace == true else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        if let closing = text.range(of: #"(^|\s)#+$"#, options: .regularExpression) {
            text = text[..<closing.lowerBound].trimmingCharacters(in: .whitespaces)
        }
        return (level, text)
    }

    /// A line of `=` (level 1) or `-` (level 2) under a paragraph.
    private static func setextLevel(_ trimmed: String) -> Int? {
        if trimmed.allSatisfy({ $0 == "=" }) { return 1 }
        if trimmed.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    /// Three or more `-`, `*` or `_`, optionally separated by spaces.
    private static func isRule(_ trimmed: String) -> Bool {
        let marks = trimmed.filter { !$0.isWhitespace }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    /// `- item`, `* item`, `+ item`, `1. item` or `1) item`, with the indent in columns (a tab is 4).
    private static func listItem(_ line: Substring) -> (Int, Int?, String)? {
        let leading = line.prefix(while: { $0 == " " || $0 == "\t" })
        let indent = leading.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.dropFirst(leading.count)

        let number: Int?
        let markerLength: Int
        if let first = rest.first, "-*+".contains(first) {
            number = nil
            markerLength = 1
        } else {
            let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
            guard (1...9).contains(digits.count),
                let delimiter = rest.dropFirst(digits.count).first,
                delimiter == "." || delimiter == ")"
            else { return nil }
            number = Int(digits)
            markerLength = digits.count + 1
        }

        let text = rest.dropFirst(markerLength)
        guard text.isEmpty || text.first?.isWhitespace == true else { return nil }
        return (indent, number, text.trimmingCharacters(in: .whitespaces))
    }

    /// ```` ```swift ```` → ("```", "swift").
    static func openingFence(_ trimmed: Substring) -> (Substring, String?)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let fence = trimmed.prefix(while: { $0 == first })
        guard fence.count >= 3 else { return nil }
        let info = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
        // Backtick fences can't have backticks in their info string; it would be inline code.
        if first == "`", info.contains("`") { return nil }
        let language = info.split(separator: " ").first.map(String.init)
        return (fence, language)
    }

    static func isClosingFence(_ line: Substring, for fence: Substring) -> Bool {
        let trimmed = line.trimmingSpaces
        guard let mark = fence.first else { return false }
        return trimmed.count >= fence.count && trimmed.allSatisfy { $0 == mark }
    }
}
