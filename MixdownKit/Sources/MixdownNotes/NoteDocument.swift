import Foundation
import MixdownCore
import Synchronization

/// A Markdown note read back from disk: its frontmatter metadata and Markdown body.
///
/// Parsing is lenient, so notes edited by hand or by other apps still show up. A missing title
/// falls back to the first `#` heading, then the file name; a missing `created` date falls back
/// to the date the caller got from the file system.
public struct NoteDocument: Sendable, Equatable, Identifiable {
    public var url: URL { didSet { derived = .init() } }
    public var title: String { didSet { derived = .init() } }
    public var createdAt: Date { didSet { derived = .init() } }
    /// In seconds. `nil` unless the frontmatter has a usable `duration`.
    public var duration: TimeInterval?
    /// Names of the recorded inputs, from the frontmatter's `sources` list or single `source`.
    public var sources: [String] { didSet { derived = .init() } }
    /// How the recording was started. `nil` for notes from before Mixdown recorded it, and ones
    /// edited to something else.
    public var trigger: RecordingTrigger?
    /// Whether the recording was of a call: from the frontmatter's `call: true` or `trigger:
    /// automatic`, or for notes from before Mixdown recorded that, a title worded as a call's.
    public var isCall: Bool
    /// The summary template the recording was summarized with, from the frontmatter's `template`:
    /// a built-in template's id, such as `oneOnOne`, or the name of one of the user's. `nil` for
    /// `general`, which Mixdown doesn't write, and for notes from before it did.
    public var template: String?
    /// The Markdown after the frontmatter.
    public var body: String { didSet { derived = .init() } }
    /// The first text of the body as a single line of plain text. Empty if there is none.
    public var snippet: String
    /// The subfolder of the notes folder the note is in, like `Clients/Acme`, or `nil` if it's
    /// directly inside. Set by `NoteLibrary`.
    public var folder: String? { didSet { derived = .init() } }
    /// Whether the note is listed above the others, from the frontmatter's `pinned: true`.
    public var isPinned: Bool
    /// The transcript's speakers in order of first appearance, from the frontmatter's `speakers`
    /// list. Empty for a transcript without labels.
    public var speakers: [String]
    /// How long each side talked, minute by minute, from the frontmatter's `talk_microphone` and
    /// `talk_system_audio` lists. `nil` if they're missing or unusable.
    public var talkTimeline: TalkTimeline? { didSet { derived = .init() } }

    /// What's worked out from the fields above, like `NoteSearchIndex.fingerprint(of:)` and
    /// `lines(of:)`, kept so it's worked out once rather than on every search, index update and
    /// redraw. Emptied when a field it's made from changes.
    var derived = DerivedValues()

    public var id: URL { url }

    static let maxSnippetLength = 200
    /// About 31 years. Larger values, like `inf` or `1e30`, would overflow `Duration`.
    static let maxDuration: TimeInterval = 1_000_000_000

    public init(url: URL, contents: String, fileDate: Date) {
        let (fields, body) = Frontmatter.split(contents)
        let scalars = fields.mapValues(Frontmatter.yamlScalar)
        let (title, snippet) = Self.titleAndSnippet(fields: scalars, body: body, url: url)

        self.url = url
        self.body = body
        self.title = title
        self.createdAt = scalars["created"].flatMap(Frontmatter.date(fromYAML:)) ?? fileDate
        // `nan` fails the range check too.
        self.duration = scalars["duration"].flatMap(TimeInterval.init).flatMap {
            (0...Self.maxDuration).contains($0) ? $0 : nil
        }
        let sources = fields["sources"].flatMap(Frontmatter.yamlSequence) ?? scalars["source"].map { [$0] } ?? []
        self.sources = sources.filter { !$0.isEmpty }
        self.trigger = scalars["trigger"].flatMap(RecordingTrigger.init(rawValue:))
        self.template = scalars["template"].flatMap { $0.isEmpty ? nil : $0 }
        // YAML's `true`, `True` and `TRUE`.
        self.isPinned = scalars["pinned"]?.lowercased() == "true"
        self.speakers = (fields["speakers"].flatMap(Frontmatter.yamlSequence) ?? []).filter { !$0.isEmpty }
        self.talkTimeline = Self.talkTimeline(fields: fields)
        self.snippet = snippet
        self.isCall =
            scalars["call"]?.lowercased() == "true" || trigger == .automatic
            || template == SummaryTemplate.clientCall.id
            || NoteTitle.isWordedAsCall(title)
    }

    /// The body's blocks without a leading `# Title` that repeats `title`, which the window
    /// already shows. A first heading with different text is kept. With a `talkTimeline`, which
    /// the window shows as a chart, the `## Talk Time` section is left out too.
    public func displayBlocks() -> [MarkdownBlock] {
        derived.value(\.displayBlocks) { uncachedDisplayBlocks() }
    }

    /// `displayBlocks()` without keeping them, for when only something made from them is kept.
    func uncachedDisplayBlocks() -> [MarkdownBlock] {
        var blocks = MarkdownBlock.parse(body)
        // Collapsed like the heading's plain text, so a title with runs of spaces still matches.
        if case .heading(1, let text) = blocks.first, MarkdownBlock.plainText(text) == title.collapsingWhitespace {
            blocks.removeFirst()
        }
        if talkTimeline != nil, let section = Self.section(MarkdownNoteRenderer.talkTimeHeading, in: blocks) {
            blocks.removeSubrange(section)
        }
        return blocks
    }

    /// The `##` section headed `heading`, from the heading to the next of level 2 or above.
    private static func section(_ heading: String, in blocks: [MarkdownBlock]) -> Range<Int>? {
        guard
            let start = blocks.firstIndex(where: { block in
                guard case .heading(2, let text) = block else { return false }
                return MarkdownBlock.plainText(text) == heading
            })
        else { return nil }
        let end = blocks[(start + 1)...].firstIndex { block in
            guard case .heading(let level, _) = block else { return false }
            return level <= 2
        }
        return start..<(end ?? blocks.endIndex)
    }

    private static func talkTimeline(fields: [String: String]) -> TalkTimeline? {
        let seconds = { (key: String) -> [TimeInterval]? in
            guard let items = fields[key].flatMap(Frontmatter.yamlSequence), !items.isEmpty else { return nil }
            let values = items.compactMap(TimeInterval.init)
            // `nan` fails the range check too.
            guard values.count == items.count, values.allSatisfy({ (0...TalkTimeline.interval).contains($0) })
            else { return nil }
            return values
        }
        guard let microphone = seconds("talk_microphone"), let systemAudio = seconds("talk_system_audio") else {
            return nil
        }
        let labels = fields["talk_labels"].flatMap(Frontmatter.yamlSequence) ?? []
        return TalkTimeline(
            microphoneLabel: labels.count == 2 ? labels[0] : SourceLabels.defaultMicrophone,
            systemAudioLabel: labels.count == 2 ? labels[1] : SourceLabels.defaultSystemAudio,
            microphone: microphone,
            systemAudio: systemAudio
        )
    }

    /// The title, from the frontmatter's `fields`, else the first `#` heading, else the file name,
    /// and the snippet. Only reads `body` as far as it takes to find them.
    private static func titleAndSnippet(fields: [String: String], body: String, url: URL) -> (String, String) {
        var title = fields["title"]?.trimmingCharacters(in: .whitespaces) ?? ""
        var snippet = ""
        MarkdownBlock.forEach(in: body) { block in
            switch block {
            case .heading(1, let text):
                if title.isEmpty { title = MarkdownBlock.plainText(text) }
            case .paragraph(let text), .listItem(_, _, let text), .quote(let text):
                if snippet.isEmpty { snippet = MarkdownBlock.plainText(text) }
            case .heading, .code, .rule:
                break
            }
            return title.isEmpty || snippet.isEmpty
        }
        if title.isEmpty { title = url.deletingPathExtension().lastPathComponent }
        return (title, String(snippet.prefix(maxSnippetLength)))
    }

    // MARK: - Transcript

    /// The `## Transcript` section as plain text, or the whole body if there is none. Blocks are
    /// separated by a blank line, list items by a line break.
    public var transcriptText: String {
        let blocks = MarkdownBlock.parse(body)
        // Without its heading.
        let section =
            Self.section(MarkdownNoteRenderer.transcriptHeading, in: blocks).map {
                blocks[($0.lowerBound + 1)..<$0.upperBound]
            } ?? blocks[...]

        var text = ""
        var previous: MarkdownBlock?
        for block in section {
            let line: String
            switch block {
            case .heading(_, let markdown), .paragraph(let markdown), .quote(let markdown):
                line = MarkdownBlock.plainText(markdown)
            case .listItem(let number, let depth, let markdown):
                let marker = number.map { "\($0)." } ?? "•"
                line = String(repeating: "  ", count: depth) + "\(marker) \(MarkdownBlock.plainText(markdown))"
            case .code(_, let code):
                line = code
            case .rule:
                continue
            }
            if !text.isEmpty {
                if case .listItem = previous, case .listItem = block {
                    text += "\n"
                } else {
                    text += "\n\n"
                }
            }
            text += line
            previous = block
        }
        return text
    }
}

/// What's worked out from a note's fields, kept with it. Each value is worked out the first time
/// it's asked for, on whichever thread asks, and shared by the note's copies, so the copy the
/// sidebar shows and the one `NoteLibrary.Cache` keeps work it out once between them. A note gets
/// new, empty values when a field changes, so they never go stale; a field the values are made
/// from needs a `didSet` that does that. Left out when comparing notes, as it only saves work.
final class DerivedValues: Sendable, Equatable {
    struct Values {
        /// `NoteSearchIndex.fingerprint(of:)`.
        var fingerprint: String?
        /// `NoteDocument.displayBlocks()`, kept only for notes shown, as it's as long as the note.
        var displayBlocks: [MarkdownBlock]?
        /// `NoteSearchIndex.lines(of:)`.
        var lines: [NoteSearchIndex.Line]?
        /// `NoteQuestion.terms(of:)`.
        var terms: Set<String>?
    }

    private let values = Mutex(Values())

    /// The value at `key`, made with `make` if there isn't one yet. Two threads asking at once may
    /// both make it; they make the same.
    func value<Value: Sendable>(_ key: WritableKeyPath<Values, Value?> & Sendable, make: () -> Value) -> Value {
        if let value = values.withLock({ $0[keyPath: key] }) { return value }
        // Made without holding the lock, as making one value may ask for another.
        let value = make()
        values.withLock { $0[keyPath: key] = value }
        return value
    }

    static func == (lhs: DerivedValues, rhs: DerivedValues) -> Bool { true }
}
