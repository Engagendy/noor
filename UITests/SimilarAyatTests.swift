import XCTest

final class SimilarAyatTests: NoorUITestCase {
    func testSheetCreditAndGoToAyah() {
        launch(env: ["NOOR_TAB": "quran", "NOOR_SIMILAR": "2:58"])
        waitFor(app.navigationBars["Similar ayat"], 20, "similar-ayat sheet")
        let footer = waitFor(id("similar.footer"), 10, "credit footer")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'CC0'")).count > 0
                      || footer.exists)
        let goTo = id("similar.goto.7:161")
        scrollTo(goTo)
        waitFor(goTo, 10, "Go to ayah for 7:161").tap()
        let ayah = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Al-A'raaf, ayah 161")).firstMatch
        waitFor(ayah, 20, "reader at 7:161")
        assertRunning()
    }

    func testReaderAyahMenuOffersSimilarAyat() {
        // Ayah-by-ayah mode: every ayah is its own long-pressable row.
        launch(env: ["NOOR_TAB": "quran"], args: ["-reader.mode", "ayah"])
        openURL("noor://quran/2/58")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ayah 58'")).firstMatch
        waitFor(row, 20, "ayah 58 row")
        scrollTo(row, maxSwipes: 4)
        row.press(forDuration: 1.2)
        let similar = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Similar ayat'")).firstMatch
        waitFor(similar, 8, "Similar ayat entry in the ayah menu")
        assertRunning()
    }
}
