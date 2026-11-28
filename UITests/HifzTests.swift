import XCTest

/// Hifz tracker. Uses surah 112 (and 2:58 for the similar-ayat button) and
/// only when that range starts un-memorized; everything it marks is cleared.
final class HifzTests: NoorUITestCase {

    private func surahSheet(_ id: Int) {
        launch(env: ["NOOR_TAB": "quran", "NOOR_HIFZ": "surah:\(id)"])
    }

    private func memorizedLabel(of surah: Int, of total: Int) -> XCUIElement {
        app.staticTexts["\(surah) of \(total) ayat memorized"]
    }

    private func clearSurah(_ id: Int) {
        surahSheet(id)
        let clear = id_("hifz.clear")
        if clear.waitForExistence(timeout: 10) {
            clear.tap()
            tapWhenReady(app.buttons["Clear"])
        }
    }

    private func id_(_ s: String) -> XCUIElement { id(s) }

    func testMarkReviewSolidAndClear() throws {
        surahSheet(112)
        guard app.staticTexts["0 of 4 ayat memorized"].waitForExistence(timeout: 20) else {
            throw XCTSkip("surah 112 already has memorized ayat")
        }
        addTeardownBlock { [self] in clearSurah(112) }
        tapWhenReady(id("hifz.markWhole"))
        waitFor(app.staticTexts["4 of 4 ayat memorized"], 5, "whole surah marked")
        app.buttons["Done"].tap()

        // Stats: the total now exists and counts these ayat.
        let total = waitFor(id("hifz.total"), 10, "total header after marking")
        XCTAssertTrue(total.label.contains("ayat memorized"), total.label)
        // A page is due.
        let due = waitFor(id("hifz.due.604"), 10, "page 604 due for review")
        due.tap()

        // Covered cards carry no ayah text, only the "hidden" wording.
        let card1 = waitFor(id("hifz.card.112:1"), 10, "first card")
        for n in 1...4 {
            let card = id("hifz.card.112:\(n)")
            XCTAssertTrue(card.label.contains("hidden"), card.label)
            XCTAssertFalse(Self.hasArabic(card.label), "covered label leaks Arabic: \(card.label)")
            XCTAssertFalse(Self.hasArabic((card.value as? String) ?? ""), "covered value leaks Arabic")
        }
        // No ayah text anywhere in the covered page (static texts).
        let leaked = app.staticTexts.allElementsBoundByIndex.contains { Self.hasArabic($0.label) }
        XCTAssertFalse(leaked, "Arabic text visible while every card is covered")

        // Tap reveals.
        card1.tap()
        XCTAssertFalse(id("hifz.card.112:1").label.contains("hidden"))
        XCTAssertTrue(Self.hasArabic((id("hifz.card.112:1").value as? String) ?? ""), "revealed card should expose its ayah")
        XCTAssertTrue(id("hifz.card.112:2").label.contains("hidden"), "other cards stay covered")

        // Reveal all / Cover all.
        app.buttons["Reveal all"].tap()
        for n in 1...4 { XCTAssertFalse(id("hifz.card.112:\(n)").label.contains("hidden")) }
        app.buttons["Cover all"].tap()
        for n in 1...4 { XCTAssertTrue(id("hifz.card.112:\(n)").label.contains("hidden")) }

        // Finish → Solid → the page leaves the due list.
        app.buttons["Finish review"].tap()
        tapWhenReady(app.buttons["Solid"])
        waitFor(id("hifz.total"), 10)
        XCTAssertFalse(id("hifz.due.604").waitForExistence(timeout: 3), "reviewed page must leave the due list")
        assertRunning()
    }

    func testAyahMenuMarkAndMemorizedUpToHere() throws {
        surahSheet(112)
        guard app.staticTexts["0 of 4 ayat memorized"].waitForExistence(timeout: 20) else {
            throw XCTSkip("surah 112 already has memorized ayat")
        }
        addTeardownBlock { [self] in clearSurah(112) }
        // Open the reader on the surah (ayah 4 sits low on the page).
        launch(env: ["NOOR_TAB": "quran"])
        openURL("noor://quran/112")
        waitFor(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Al-Ikhlaas, ayah")).firstMatch, 20)
        sleep(3)
        var found = false
        var pressY: CGFloat = 0.45
        for y in [0.45, 0.35] as [CGFloat] {
            pressY = y
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).press(forDuration: 1.2)
            if app.buttons["Memorized up to here"].waitForExistence(timeout: 4) { found = true; break }
            // Ayah 1 (no "up to here"): dismiss and try the next line.
            let region = id("PopoverDismissRegion")
            if region.exists { region.tap() }
            sleep(1)
        }
        XCTAssertTrue(found, "an ayah > 1 should offer 'Memorized up to here'")
        app.buttons["Memorized up to here"].tap()
        sleep(2)

        // Now "Unmark as memorized" is offered on a memorized ayah.
        func press(until label: String) -> XCUIElement {
            let button = app.buttons[label]
            for _ in 0..<3 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: pressY)).press(forDuration: 1.2)
                if button.waitForExistence(timeout: 4) { break }
                let region = id("PopoverDismissRegion")
                if region.exists { region.tap() }
                sleep(1)
            }
            return button
        }
        let unmark = press(until: "Unmark as memorized")
        XCTAssertTrue(unmark.exists, "memorized ayah should offer Unmark\n\(app.debugDescription)")
        unmark.tap()
        sleep(1)
        // Mark it again with the single-ayah action.
        tapWhenReady(press(until: "Mark as memorized"), 5)
        assertRunning()
    }

    func testSimilarAyatButtonOnlyWhenRevealed() throws {
        surahSheet(2)
        guard app.staticTexts["0 of 286 ayat memorized"].waitForExistence(timeout: 20) else {
            throw XCTSkip("surah 2 already has memorized ayat")
        }
        addTeardownBlock { [self] in clearSurah(2) }
        // Mark 2:58 from the reader's ayah menu (ayah-by-ayah mode: one row per ayah).
        launch(env: ["NOOR_TAB": "quran"], args: ["-reader.mode", "ayah"])
        openURL("noor://quran/2/58")
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Ayah 58'")).firstMatch
        waitFor(row, 20, "ayah 58 row")
        scrollTo(row, maxSwipes: 4)
        row.press(forDuration: 1.2)
        tapWhenReady(app.buttons["Mark as memorized"], 8)
        sleep(1)
        launch(env: ["NOOR_TAB": "quran", "NOOR_HIFZ": "1"])

        // Page 9 holds 2:58.
        let due = waitFor(id("hifz.due.9"), 10, "page 9 due")
        due.tap()
        let card = waitFor(id("hifz.card.2:58"), 10)
        XCTAssertFalse(id("hifz.similar.2:58").exists, "covered card must not show Similar ayat")
        card.tap()
        waitFor(id("hifz.similar.2:58"), 5, "revealed card shows the Similar ayat button")
        assertRunning()
    }
}
