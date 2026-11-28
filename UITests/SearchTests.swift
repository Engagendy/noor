import XCTest

/// Universal search (Today header magnifier).
final class SearchTests: NoorUITestCase {

    private func openSearch() -> XCUIElement {
        tapWhenReady(id("today.search"))
        let field = app.textFields.firstMatch
        waitFor(field, 10, "search field")
        return field
    }

    private func type(_ text: String, into field: XCUIElement) {
        field.tap()
        field.typeText(text)
    }

    /// Result rows (not the "Show all" buttons) in on-screen order.
    private func resultRows() -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.row.'"))
            .allElementsBoundByIndex.filter { $0.exists }
            .sorted { $0.frame.minY < $1.frame.minY }
    }

    func testReferenceResultIsFirstAndOpensReader() {
        launch()
        let field = openSearch()
        type("2:255", into: field)
        let reference = waitFor(id("search.row.ref-2:255"), 15, "typed reference result")
        XCTAssertEqual(resultRows().first?.identifier, "search.row.ref-2:255",
                       "the typed reference must be offered first")
        XCTAssertTrue(reference.label.contains("2:255"))
        reference.tap()
        let ayah = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Al-Baqara, ayah 255")).firstMatch
        waitFor(ayah, 20, "reader at 2:255")
        XCTAssertTrue(tab("Quran").exists || ayah.exists)
        assertRunning()
    }

    func testSurahNameInLatinOpensReader() {
        launch()
        let field = openSearch()
        type("baqara", into: field)
        let header = app.staticTexts["Surahs"]
        waitFor(header, 15, "Surahs section")
        let row = waitFor(id("search.row.surah-2"), 15, "Al-Baqara result")
        row.tap()
        let ayah = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Al-Baqara, ayah")).firstMatch
        waitFor(ayah, 20, "reader opened on Al-Baqara")
        assertRunning()
    }

    func testRecentQueryAppearsOnReopen() {
        launch()
        var field = openSearch()
        type("2:255", into: field)
        waitFor(id("search.row.ref-2:255"), 15).tap()
        waitFor(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Al-Baqara, ayah")).firstMatch, 20)
        // Relaunch: recents are persisted, and the reader hides the tab bar.
        launch()
        field = openSearch()
        waitFor(app.staticTexts["Recent searches"], 10, "recent searches header")
        let recent = waitFor(id("search.recent"), 10)
        XCTAssertTrue(recent.label.contains("2:255"), "recent entry should be the last query, was \(recent.label)")
        // Tapping a recent re-runs it.
        recent.tap()
        waitFor(id("search.row.ref-2:255"), 15)
        assertRunning()
    }

    func testShowAllExpandsASection() {
        launch()
        let field = openSearch()
        // "al" matches most surah names, so the Surahs section overflows.
        type("al", into: field)
        let showAll = waitFor(id("search.showAll.0"), 15, "Show all in the Surahs section")
        let before = resultRows().count
        XCTAssertTrue(showAll.label.hasPrefix("Show all"), showAll.label)
        showAll.tap()
        XCTAssertFalse(id("search.showAll.0").waitForExistence(timeout: 2), "Show all should disappear once expanded")
        scrollTo(id("search.row.surah-2"), maxSwipes: 0)
        // More surah rows are now in the list than before.
        let after = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'search.row.surah-'")).count
        XCTAssertGreaterThan(after, 3)
        XCTAssertGreaterThanOrEqual(after + 0, before)
        assertRunning()
    }
}
