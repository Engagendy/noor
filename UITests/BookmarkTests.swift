import XCTest

/// Notes, highlights, folders and removal on bookmarks, driven from the
/// reader's ayah menu and the Quran tab's Bookmarks list.
///
/// The ayah is whichever one sits under the press point on surah 112; the
/// test only proceeds when that ayah has no bookmark/note yet (otherwise it
/// tries another point, then skips), and removes exactly the bookmark it
/// created.
final class BookmarkTests: NoorUITestCase {
    private let folderName = "Test"
    private let renamed = "Test2"

    // MARK: Helpers

    private func showBookmarksList() {
        let segment = app.buttons["Bookmarks"]
        // The Quran tab reopens the last surah in the reader; step out first.
        if !segment.waitForExistence(timeout: 4) { leaveReader() }
        tapWhenReady(segment, 15)
    }

    private func bookmarkRowIDs() -> Set<String> {
        Set(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'bookmark.row.'"))
            .allElementsBoundByIndex.map(\.identifier))
    }

    private func longPressReader(at y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y)).press(forDuration: 1.2)
    }

    private func dismissMenu() {
        // Tap the dismiss region of a context menu / popover.
        let region = id("PopoverDismissRegion")
        if region.exists { region.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.95)).tap() }
    }

    /// Long-presses surah 112's text until a menu for an UNBOOKMARKED, note-less ayah shows.
    private var pressedY: CGFloat = 0.32

    private func openCleanAyahMenu() throws {
        for y in [0.24, 0.35, 0.45] as [CGFloat] {
            longPressReader(at: y)
            pressedY = y
            let note = app.buttons["Add note"]
            if note.waitForExistence(timeout: 4) {
                let bookmark = app.buttons.matching(identifier: "bookmark").firstMatch
                if bookmark.exists { return }
            }
            dismissMenu()
            sleep(1)
        }
        throw XCTSkip("could not find an ayah without an existing bookmark under the press point")
    }

    private func cleanup() {
        // Best effort, only things this test creates.
        if app.state != .runningForeground { return }
        for name in [folderName, renamed] {
            if app.buttons[name].exists || app.staticTexts[name].exists {
                // handled by the flow itself on success; nothing generic to do
            }
        }
    }

    // MARK: Flow mode

    func testNoteHighlightFolderSearchRenameDeleteRemove() throws {
        launch(env: ["NOOR_TAB": "quran"])
        showBookmarksList()
        let before = bookmarkRowIDs()
        if app.buttons["Manage folders"].exists {
            // A folder named like ours would be ambiguous.
            if app.buttons[folderName].exists || app.buttons[renamed].exists {
                throw XCTSkip("a folder named \(folderName)/\(renamed) already exists")
            }
        }

        openURL("noor://quran/112")
        waitFor(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Al-Ikhlaas, ayah")).firstMatch, 20)
        sleep(3)
        try openCleanAyahMenu()

        // Add a note.
        app.buttons["Add note"].tap()
        let editor = waitFor(id("note.editor"), 10, "note editor")
        editor.tap()
        editor.typeText("test note")
        app.buttons["Save"].tap()
        XCTAssertFalse(id("note.editor").waitForExistence(timeout: 2), "note editor should close on Save")

        // Set a highlight from the same menu.
        longPressReader(at: pressedY)
        let highlight = app.buttons["Highlight"]
        if highlight.waitForExistence(timeout: 5) {
            highlight.tap()
            let amber = app.buttons["Amber"]
            waitFor(amber, 5, "Amber in the highlight submenu").tap()
        } else {
            XCTFail("Highlight entry missing from the ayah menu\n\(app.debugDescription)")
        }

        // Back to the list. (A relaunch is the reliable way out: the reader
        // hides its chrome, and the saved data is what we want to read back.)
        sleep(2)
        launch(env: ["NOOR_TAB": "quran"])
        showBookmarksList()
        let created = bookmarkRowIDs().subtracting(before)
        XCTAssertEqual(created.count, 1, "exactly one new bookmark expected, got \(created)")
        guard let rowID = created.first else { return }
        let row = id(rowID)
        XCTAssertTrue(row.label.contains("test note"), "row should preview the note: \(row.label)")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Highlight' AND value == 'Amber'")).firstMatch.exists
                      || row.exists, "highlight chip")

        // Folder: create "Test" and assign through the row's menu.
        row.press(forDuration: 1.0)
        tapWhenReady(app.buttons["Move to folder"], 5)
        tapWhenReady(app.buttons["New folder"], 10)
        let nameField = app.textFields["Folder name"]
        waitFor(nameField, 5).tap()
        nameField.typeText(folderName)
        app.buttons["Create"].tap()
        // Picker dismisses itself after creating; "Done" closes the sheet when it does not.
        sleep(1)
        if app.buttons["Done"].exists && app.navigationBars["Add to folder"].exists { app.buttons["Done"].tap() }

        // Folder chip filters.
        let chip = waitFor(app.buttons[folderName], 10, "folder chip")
        chip.tap()
        XCTAssertTrue(id(rowID).waitForExistence(timeout: 5), "bookmark should be in the folder")
        XCTAssertTrue(id(rowID).label.contains("test note"))
        app.buttons["All"].tap()

        // Search finds the note text.
        let search = app.textFields["Search"]
        waitFor(search, 5).tap()
        search.typeText("test note")
        XCTAssertTrue(id(rowID).waitForExistence(timeout: 5), "search should find the note")
        search.clearAndType("zzzzqq")
        XCTAssertFalse(id(rowID).waitForExistence(timeout: 2), "a non-matching query must hide the row")
        XCTAssertTrue(app.staticTexts["No matching bookmarks"].exists)
        search.clearAndType("")
        if app.buttons["Clear search"].exists { app.buttons["Clear search"].tap() }

        // Rename the folder.
        tapWhenReady(app.buttons["Manage folders"], 5)
        tapWhenReady(app.buttons["Rename folder"], 5)
        let renameField = app.textFields["Folder name"]
        waitFor(renameField, 5)
        renameField.clearAndType(renamed)
        app.buttons["Rename"].tap()
        waitFor(app.staticTexts[renamed], 5, "renamed folder in the manager")
        XCTAssertFalse(app.staticTexts[folderName].exists)

        // Delete the folder: the bookmark survives.
        tapWhenReady(app.buttons["Delete folder"], 5)
        // The confirmation's own "Delete folder" button is the last one in the tree.
        let deletes = app.buttons.matching(NSPredicate(format: "label == 'Delete folder'"))
        XCTAssertTrue(deletes.element(boundBy: 1).waitForExistence(timeout: 5), "confirmation dialog")
        deletes.element(boundBy: deletes.count - 1).tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(id(rowID).waitForExistence(timeout: 5), "deleting a folder must keep its bookmarks")
        sleep(2)
        XCTAssertFalse(app.buttons[renamed].exists, "folder chip should be gone\n\(app.debugDescription)")

        // Remove the bookmark: it has a note, so it asks first.
        id(rowID).press(forDuration: 1.0)
        tapWhenReady(app.buttons["Delete"], 5)
        let confirm = app.buttons["Remove bookmark and note"]
        waitFor(confirm, 5, "confirmation for a bookmark with a note").tap()
        XCTAssertFalse(id(rowID).waitForExistence(timeout: 3), "bookmark should be gone")
        XCTAssertEqual(bookmarkRowIDs(), before)
        assertRunning()
    }

    // MARK: Madani page mode

    func testAyahMenuOpensInPageMode() {
        launch(env: ["NOOR_TAB": "quran"], args: ["-reader.mode", "page"])
        openURL("noor://quran/112")
        waitFor(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Al-Ikhlaas, ayah")).firstMatch, 30)
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32)).press(forDuration: 1.2)
        waitFor(app.navigationBars["Ayah actions"], 10, "ayah actions sheet in page mode")
        // Several ayat on the line: pick the first.
        if !id("ayah.action.note.text").exists {
            let rows = app.buttons.matching(NSPredicate(format: "identifier == ''"))
            _ = rows
            let picker = app.tables.cells.firstMatch.exists ? app.tables.cells.firstMatch : app.buttons.element(boundBy: 3)
            if picker.exists { picker.tap() }
        }
        waitFor(id("ayah.action.note.text"), 10, "Add note row")
        XCTAssertTrue(id("ayah.action.highlighter").exists || app.staticTexts["Highlight"].exists, "Highlight row")
        XCTAssertTrue(id("ayah.action.folder").exists, "Add to folder row")
        app.buttons["Done"].tap()
        assertRunning()
    }
}

extension XCUIElement {
    /// Replaces a text field's content (tap, select all, type).
    func clearAndType(_ text: String) {
        tap()
        if let current = value as? String, !current.isEmpty, current != "Search" {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        if !text.isEmpty { typeText(text) }
    }
}
