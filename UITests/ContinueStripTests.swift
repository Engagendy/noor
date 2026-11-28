import XCTest

/// Today's Continue strip: reading card always, matn card after reading a
/// matn, and the matn's "Continue from where you stopped" banner.
/// Writes the matn resume place (user data), so it is simulator-only.
final class ContinueStripTests: NoorUITestCase {
    func testMatnCardAndBanner() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("overwrites the saved matn place; simulator only")
        #endif
        launch(env: ["NOOR_TAB": "quran", "NOOR_LEARN": "matn"])
        // The matn reader is open; scroll it.
        sleep(2)
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        sleep(1)
        // Background the app: the reader saves its place when the scene leaves the foreground.
        XCUIDevice.shared.press(.home)
        sleep(2)

        launch()
        waitFor(id("resume.reading"), 15, "the reading card is always present")
        let card = waitFor(id("resume.matn"), 15, "matn card after reading a matn")
        XCTAssertTrue(card.label.contains("Tuhfat"), card.label)
        // The card opens the matn directly AT the saved line (through the
        // same route search results use), so no banner is needed there.
        card.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS 'Tuhfat'")).firstMatch
                        .waitForExistence(timeout: 15), "matn reader should be open\n\(app.debugDescription)")
        XCTAssertFalse(id("resume.matn").exists, "left Today")

        // Opening the same matn from Learn offers the banner instead.
        launch(env: ["NOOR_TAB": "quran", "NOOR_LEARN": "matn"])
        waitFor(app.staticTexts["Continue from where you stopped"], 15, "resume banner")
        tapWhenReady(id("resume.banner.continue"))
        XCTAssertFalse(app.staticTexts["Continue from where you stopped"].waitForExistence(timeout: 2),
                       "banner should go away after jumping")
        assertRunning()
    }

    func testReadingCardAlwaysPresent() {
        launch()
        waitFor(id("resume.reading"), 15)
        assertRunning()
    }
}
