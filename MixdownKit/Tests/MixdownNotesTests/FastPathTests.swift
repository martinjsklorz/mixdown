import Foundation
import Testing

@testable import MixdownNotes

/// Reading, searching and indexing notes takes shortcuts for text it can tell the outcome of from
/// its bytes. These check each shortcut against the long way.
struct FastPathTests {
    private static let transcriptLine = "**[00:12:34] Anna:** Let's ship “it” – on Friday…"

    /// Against the real Markdown parser, which macOS has.
    @Test(arguments: [
        transcriptLine, "**[00:12:34]** No speaker", "**[1:02:03] Speaker 2:**", "**[00:00:01] Zoë B.:** Über uns",
        "Plain text, isn't it? Yes -- it is... \"quoted\" (really): 50 % @ 3 $", "https://example.com/a?b=c is a link",
        "Größe und Maß", "Привет, мир", "会議です", "Text with  two spaces  ", "",
    ])
    func unformattedTextIsWhatTheMarkdownParserMakesOfIt(markdown: String) throws {
        #expect(
            try #require(MarkdownBlock.unformattedText(markdown)) == String(MarkdownBlock.inline(markdown).characters)
        )
    }

    @Test(arguments: [
        "Some *emphasis*", "snake_case_name", "a `code` span", "[link](https://example.com)", "Tom &amp; Jerry",
        "1 < 2",
        "escaped \\* star", "~~gone~~", "two\nlines", "- item", "# Heading", "1. one", "**bold** text",
        "**[00:12:34] Me: **text", "**[00:12:34] Me:**text", "**[00:12:34] *Me*:** text", "**[00:12:34] Me",
    ])
    func formattedTextIsLeftToTheMarkdownParser(markdown: String) {
        #expect(MarkdownBlock.unformattedText(markdown) == nil)
    }

    @Test func datesReadLikeTheFormatterReadsThem() {
        let formatter = ISO8601DateFormatter()
        for value in [
            "2026-10-15T08:14:28Z", "2026-10-15T08:14:28+02:00", "2026-01-01T00:00:00-11:30", "2024-02-29T23:59:59Z",
            "2000-02-29T12:00:00Z", "1999-12-31T23:59:59+05:45", "2026-03-31T01:00:00Z",
        ] {
            #expect(Frontmatter.date(fromYAML: value) == formatter.date(from: value))
        }
        #expect(Frontmatter.date(fromYAML: "2026-13-01T00:00:00Z") == nil)
        #expect(Frontmatter.date(fromYAML: "2026-10-15T08:14:28.500Z") != nil)
    }

    @Test(arguments: ["release", "RELEASE", "zurich", "Zürich", "groß", "ship it", "50 %", "é", "会議", "x"])
    func searchMatchesLikeLocalizedStandardContains(term: String) {
        let texts = [
            "The release ships", "Release", "rele ase", "In Zürich", "in ZURICH", "Zu\u{308}rich", "Größe", "GROSS",
            "ship  it", "Ship It", "about 50 % of it", "Café", "cafe", "CAFÉ’s", "会議です", "…", "", "extra", "ﬁx",
        ]
        let matcher = NoteTextMatcher(term, locale: Locale(identifier: "en_US"))
        for text in texts {
            #expect(matcher.matches(text) == text.localizedStandardContains(term), "\(term) in \(text)")
        }
    }

    /// Spotlight's and Chat's saved indexes have it, so another hash would index every note again.
    @Test func hashStaysTheSame() {
        #expect(NoteSearchIndex.hash(["note", "Größe"]) == Self.slowHash(["note", "Größe"]))
        #expect(NoteSearchIndex.hash([]) == "cbf29ce484222325")
    }

    private static func slowHash(_ fields: [String]) -> String {
        let hash = fields.flatMap { Array($0.utf8) + [0] }.reduce(UInt64(0xcbf2_9ce4_8422_2325)) {
            ($0 ^ UInt64($1)) &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    @Test func sectionsAreEachNotesDateGroup() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        // Two days after the clocks went back, with the previous seven days reaching into October.
        let now = try #require(Frontmatter.date(fromYAML: "2026-11-03T09:00:00+01:00"))
        let notes = (-10..<800).map { hours in
            let date = now.addingTimeInterval(-Double(hours) * 3600)
            var note = NoteDocument(url: URL(filePath: "/notes/\(hours).md"), contents: "", fileDate: date)
            note.isPinned = hours.isMultiple(of: 50)
            return note
        }
        let sections = NoteSection.sections(for: notes, now: now, calendar: calendar)

        #expect(sections.map(\.group).first == .pinned)
        #expect(Set(sections.map(\.group)).count == sections.count)
        #expect(sections.flatMap(\.notes).count == notes.count)
        for section in sections.dropFirst() {
            for note in section.notes {
                #expect(section.group == .date(NoteDateGroup(date: note.createdAt, now: now, calendar: calendar)))
            }
        }
    }

    @Test(arguments: ["\r\n", "\n"])
    func bodyFollowsTheFrontmatter(lineEnd: String) {
        let lines = ["---", "title: Sync", "---", "", "First", "", "Second"]
        let (fields, body) = Frontmatter.split(lines.joined(separator: lineEnd))

        #expect(fields == ["title": "Sync"])
        #expect(body == "\nFirst\n\nSecond")
        #expect(Frontmatter.split("---\ntitle: Sync\n---").body.isEmpty)
        #expect(Frontmatter.split("---\ntitle: Sync").body == "---\ntitle: Sync")
    }
}
