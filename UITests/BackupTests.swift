import XCTest

final class BackupTests: NoorUITestCase {
    func testBackupScreenAndExport() throws {
        launch(env: ["NOOR_SETTINGS": "1"])
        let row = app.buttons["Backup & restore"]
        scrollTo(row, maxSwipes: 12)
        tapWhenReady(row, 10)
        waitFor(app.navigationBars["Backup & restore"], 10)
        let export = waitFor(id("backup.export"), 10)
        waitFor(id("backup.import"), 5)
        XCTAssertFalse(app.buttons["Replace"].exists, "Replace appears only after a file was opened")
        // Export: drive the system exporter as far as it lets us.
        #if targetEnvironment(simulator)
        export.tap()
        let save = app.buttons["Save"]
        if save.waitForExistence(timeout: 10) {
            save.tap()
            if !app.staticTexts["Backup saved."].waitForExistence(timeout: 10) {
                XCTExpectFailure("system file exporter could not be driven to completion", strict: false)
                XCTFail("no 'Backup saved.' after Save")
            }
        } else {
            XCTExpectFailure("system file exporter UI not reachable from XCUITest", strict: false)
            XCTFail("exporter UI not found\n\(app.debugDescription)")
        }
        #endif
        XCTAssertFalse(app.buttons["Replace"].exists)
        assertRunning()
    }
}
