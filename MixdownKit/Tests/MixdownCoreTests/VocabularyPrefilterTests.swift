import Testing

@testable import MixdownCore

struct VocabularyPrefilterTests {
    private func mayMatch(_ phrases: [String], _ text: String) -> Bool {
        VocabularyPrefilter(phrases).mayMatch(in: text)
    }

    @Test func findsPhrasesWhereAWordStarts() {
        #expect(mayMatch(["cooper netties"], "We run Cooper Netties."))
        #expect(mayMatch(["cooper netties"], "(COOPER"))
        #expect(mayMatch([".net"], "on .NET 9"))
        #expect(!mayMatch(["cooper netties"], "Nothing to see here, for once."))
        #expect(!mayMatch(["art"], "smart party"))
        #expect(!mayMatch([], "anything"))
    }

    /// `ß` is `ss` and the Kelvin sign `k` when ignoring case, which only the regular expression knows.
    @Test func isUnsureAboutCharactersThatMayCountAsASCII() {
        #expect(mayMatch(["ssl"], "ßl"))
        #expect(mayMatch(["kay"], "\u{212A}ay"))
        #expect(!mayMatch(["kay"], "Köln, für später – “schön”"))
    }

    @Test func isUnsureAboutPhrasesThatDoNotStartWithASCII() {
        #expect(mayMatch(["über"], "Über uns"))
        #expect(mayMatch(["\u{1F}x"], "a \u{1F}x"))
        #expect(!mayMatch(["über"], "About us"))
    }
}
