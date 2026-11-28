import XCTest

/// One Arabic (RTL) pass that opens every new screen to catch layout crashes.
final class ArabicPassTests: NoorUITestCase {
    func testOpenEveryNewScreenInArabic() {
        func ok(_ what: String, _ el: XCUIElement, _ t: TimeInterval = 20) {
            waitFor(el, t, what)
            assertRunning()
        }
        // Today + search.
        launch(language: "ar")
        tapWhenReady(id("today.search"))
        ok("search field", app.textFields.firstMatch)
        app.textFields.firstMatch.tap()
        app.textFields.firstMatch.typeText("2:255")
        ok("search reference row", id("search.row.ref-2:255"))
        // Prayer tab + log + day editor.
        launch(env: ["NOOR_TAB": "prayer"], language: "ar")
        tapWhenReady(id("prayer.log.open"), 15)
        let any = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'prayerlog.day.'")).firstMatch
        ok("prayer log grid", any)
        any.tap()
        ok("day editor", id("dayeditor.0"))
        // Quran tab: bookmarks list (third segment).
        launch(env: ["NOOR_TAB": "quran"], language: "ar")
        let segments = app.segmentedControls.firstMatch.buttons
        if segments.element(boundBy: 2).waitForExistence(timeout: 10) { segments.element(boundBy: 2).tap() }
        assertRunning()
        // Hifz + surah sheet.
        launch(env: ["NOOR_TAB": "quran", "NOOR_HIFZ": "1"], language: "ar")
        ok("hifz list", id("hifz.surah.1"))
        launch(env: ["NOOR_TAB": "quran", "NOOR_HIFZ": "surah:112"], language: "ar")
        ok("hifz surah sheet", id("hifz.markWhole"))
        // Similar ayat.
        launch(env: ["NOOR_TAB": "quran", "NOOR_SIMILAR": "2:58"], language: "ar")
        ok("similar footer", id("similar.footer"))
        // Backup & restore.
        launch(env: ["NOOR_SETTINGS": "1", "NOOR_BACKUP": "1"], language: "ar")
        ok("backup export", id("backup.export"))
        // Reader menu in RTL (ayah mode so the row is addressable).
        launch(env: ["NOOR_TAB": "quran"], language: "ar", args: ["-reader.mode", "ayah"])
        openURL("noor://quran/2/58")
        sleep(3)
        assertRunning()
    }
}
