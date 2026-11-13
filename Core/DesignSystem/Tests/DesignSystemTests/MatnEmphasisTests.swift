import XCTest
@testable import DesignSystem

/// Every Arabic sentence here is a made-up placeholder shaped like the
/// collections' wording — never a real hadith, never Quran text.
final class MatnEmphasisTests: XCTestCase {
    private func bold(_ text: String) -> [String] {
        MatnEmphasis.ranges(in: text).map { String(text[$0]) }
    }

    func testProphetSaidThenSourceLine() {
        let text = "عَنْ فُلَانٍ رَضِيَ اللهُ عَنْهُ قَالَ: قَالَ رَسُولُ اللهِ صلى الله عليه وسلم: نَصٌّ تَجْرِيبِيٌّ لِلِاخْتِبَارِ فَقَطْ. [رَوَاهُ فُلَانٌ]"
        XCTAssertEqual(bold(text), ["نَصٌّ تَجْرِيبِيٌّ لِلِاخْتِبَارِ فَقَطْ."])
    }

    func testHeardHimSayAndTrailingDiacriticsStayInside() {
        let text = "عن فلان رضي الله عنهما قال: سمعت رسول الله صلى الله عليه و سلم يقول: نص تجريبي قصيرٌ رواه فلان"
        XCTAssertEqual(bold(text), ["نص تجريبي قصيرٌ"])
    }

    func testDivineSayingPreambleBelongsToTheChain() {
        let text = "عن فلان رضي الله عنه، قال: قال رسول الله صلى الله عليه وسلم: قال الله تعالى: نص تجريبي أول. رواه فلان"
        XCTAssertEqual(bold(text), ["نص تجريبي أول."])
    }

    func testNarrativeFallsBackToTheCompanionsWords() {
        let text = "عن فلان رضي الله عنه قال: بينما نحن جلوس ذات يوم إذ جاء رجل. رواه فلان"
        XCTAssertEqual(bold(text), ["بينما نحن جلوس ذات يوم إذ جاء رجل."])
    }

    func testSaidTheyIsNotSaid() {
        // قالوا must not be read as قال + something.
        let text = "عن فلان رضي الله عنه أيضا، أن ناسا من أصحاب رسول الله صلى الله عليه وسلم قالوا للنبي كلاما تجريبيا. رواه فلان"
        XCTAssertEqual(bold(text), ["أن ناسا من أصحاب رسول الله صلى الله عليه وسلم قالوا للنبي كلاما تجريبيا."])
    }

    func testAthkarDoubleParentheses() {
        let text = "كان إذا أصبح قال: ((ذكر تجريبي أول)) ثم يقول ((ذكر تجريبي ثان))."
        XCTAssertEqual(bold(text), ["ذكر تجريبي أول", "ذكر تجريبي ثان"])
    }

    func testFullChainUsesQuotationMarks() {
        let text = "حدثنا فلان، حدثنا فلان، عن فلان، عن النبي صلى الله عليه وسلم قال \u{200F}\"\u{200F} نص تجريبي بين علامتين \u{200F}\"\u{200F}\u{200F}.\u{200F} ثم ذكر كلاما آخر"
        XCTAssertEqual(bold(text), ["نص تجريبي بين علامتين"])
    }

    func testPlainDhikrIsLeftAlone() {
        XCTAssertTrue(bold("ذكر تجريبي بلا سند ولا علامات").isEmpty)
        XCTAssertNil(MatnEmphasis.attributed("ذكر تجريبي بلا سند", size: 18))
    }

    func testLineBreakTagIsShownAsALineBreak() {
        XCTAssertEqual(MatnEmphasis.display("سطر أول<br>سطر ثان"), "سطر أول\nسطر ثان")
        XCTAssertEqual(MatnEmphasis.display("بلا وسوم"), "بلا وسوم")
    }
}
