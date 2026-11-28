import XCTest

final class HadithBookmarkTests: NoorUITestCase {
    private let rowID = "hadith.row.nawawi:1"
    private let bookmarkRow = "hadith.bookmark.row.nawawi:1"

    func testBookmarkListAndRemove() throws {
        launch(env: ["NOOR_TAB": "hadith"])
        // Precondition: nawawi:1 not already saved.
        if id("hadith.bookmarked").waitForExistence(timeout: 3) {
            id("hadith.bookmarked").tap()
            let existing = id(bookmarkRow).waitForExistence(timeout: 5)
            app.navigationBars.buttons.firstMatch.tap()
            if existing { throw XCTSkip("Nawawi 1 is already bookmarked") }
        }
        tapWhenReady(id("hadith.forty.nawawi"), 10)
        tapWhenReady(id(rowID), 10)
        tapWhenReady(id("hadith.bookmark"), 10)
        app.buttons["Done"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()   // back to the Hadith list
        tapWhenReady(id("hadith.bookmarked"), 10)
        let saved = waitFor(id(bookmarkRow), 10, "saved hadith in the bookmarked list")
        XCTAssertTrue(saved.exists)
        // Remove: swipe, then the destructive action.
        saved.swipeLeft()
        let remove = app.buttons["Remove"].exists ? app.buttons["Remove"] : app.buttons["bookmark.slash"]
        if remove.waitForExistence(timeout: 3) { remove.tap() } else {
            app.buttons.matching(identifier: "bookmark.slash").firstMatch.tap()
        }
        XCTAssertFalse(id(bookmarkRow).waitForExistence(timeout: 3), "bookmark should be removed")
        assertRunning()
    }
}
