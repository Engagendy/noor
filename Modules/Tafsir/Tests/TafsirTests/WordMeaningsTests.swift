import XCTest
@testable import Tafsir

/// Every Arabic string here is ordinary, deliberately NON-Quranic prose —
/// Quran text is never typed into tests (CLAUDE.md, hard rule 1).
final class WordMeaningsTests: XCTestCase {
    private let words = ["ذَهَبَ", "الْوَلَدُ", "إِلَى", "الْمَدْرَسَةِ", "الْكَبِيرَةِ", "ثُمَّ", "عَادَ", "الْوَلَدُ"]

    func testParserSplitsPhraseFromMeaning() {
        let glosses = WordMeaningParser.parse("""
            ﴿الولد﴾: الصبي الصغير.

            ﴿إلى المدرسة﴾: نحو مكان التعليم،
            حيث يدرس.
            """)
        XCTAssertEqual(glosses.count, 2)
        XCTAssertEqual(glosses[0].phrase, "الولد")
        XCTAssertEqual(glosses[0].meaning, "الصبي الصغير.")
        XCTAssertEqual(glosses[1].phrase, "إلى المدرسة")
        XCTAssertEqual(glosses[1].meaning, "نحو مكان التعليم،\nحيث يدرس.")
    }

    func testParserIgnoresTextBeforeAnyPhrase() {
        XCTAssertTrue(WordMeaningParser.parse("سطر بلا عبارة").isEmpty)
    }

    func testFoldIgnoresMarksTatweelAndHamzaCarriers() {
        // Same letters, different marks / tatweel / alef form.
        XCTAssertEqual(WordMeaningMatcher.fold("ٱلۡمَدۡرَسَةِ"), WordMeaningMatcher.fold("الْمَدْرَسَةِ"))
        XCTAssertEqual(WordMeaningMatcher.fold("الـمدرسة"), "المدرسه")
        XCTAssertEqual(WordMeaningMatcher.fold("أَكَلَ"), "اكل")
        XCTAssertEqual(WordMeaningMatcher.fold("كِتَاب", loose: true), "كتب")
    }

    func testAnchorsSingleWordAndPhrase() {
        let ranges = WordMeaningMatcher.anchor(
            phrases: ["ٱلۡوَلَدُ", "إِلَى ٱلۡمَدۡرَسَةِ"], words: words)
        XCTAssertEqual(ranges[0], 2...2)
        XCTAssertEqual(ranges[1], 3...4)
    }

    func testRepeatedWordPrefersTheOccurrenceAfterThePreviousGloss() {
        let ranges = WordMeaningMatcher.anchor(phrases: ["عاد", "الولد"], words: words)
        XCTAssertEqual(ranges[0], 7...7)
        XCTAssertEqual(ranges[1], 8...8)   // not the first الولد at 2
    }

    func testPhraseSpacedDifferentlyStillAnchors() {
        // The edition splits what the text writes as one word, and joins two.
        XCTAssertEqual(WordMeaningMatcher.anchor(phrases: ["ال ولد"], words: words)[0], 2...2)
        XCTAssertEqual(WordMeaningMatcher.anchor(phrases: ["ثمعاد"], words: words)[0], 6...7)
    }

    func testPartOfAWordAnchorsToThatWord() {
        XCTAssertEqual(WordMeaningMatcher.anchor(phrases: ["مدرسة"], words: words)[0], 4...4)
    }

    func testUnknownPhraseStaysUnanchored() {
        XCTAssertNil(WordMeaningMatcher.anchor(phrases: ["قمر"], words: words)[0])
        XCTAssertNil(WordMeaningMatcher.anchor(phrases: ["۞"], words: words)[0])
    }

    @MainActor
    func testStoreReturnsTheMostSpecificMeaningForAWord() {
        let store = WordMeaningStore()
        store.install(surah: 200, ayah: 1, text: """
            ﴿إلى المدرسة الكبيرة﴾: نحو المبنى.

            ﴿المدرسة﴾: مكان التعليم.
            """)
        let all = store.meanings(surah: 200, ayah: 1) { self.words }
        XCTAssertEqual(all.map(\.words), [3...5, 4...4])
        XCTAssertEqual(store.meaning(surah: 200, ayah: 1, word: 4) { self.words }?.meaning,
                       "مكان التعليم.")
        XCTAssertEqual(store.meaning(surah: 200, ayah: 1, word: 5) { self.words }?.meaning,
                       "نحو المبنى.")
        XCTAssertNil(store.meaning(surah: 200, ayah: 1, word: 1) { self.words })
        XCTAssertEqual(store.glossedWords(surah: 200, ayah: 1) { self.words }, [3, 4, 5])
        // An ayah the edition does not gloss.
        XCTAssertTrue(store.meanings(surah: 200, ayah: 2) { self.words }.isEmpty)
    }
}
