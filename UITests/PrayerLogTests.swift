import XCTest

/// Prayer tab marks, Today's five-dot row, the log and the qada counter.
/// Touches only a prayer slot that starts unmarked with nothing owed, and
/// restores it.
final class PrayerLogTests: NoorUITestCase {

    private func todayKey() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func prayedCount() -> Int {
        let value = (id("today.prayerDots").value as? String) ?? ""
        return Int(value.split(separator: " ").first ?? "") ?? -1
    }

    private func owed(_ index: Int) -> Int {
        // Label: "<Prayer>, N to make up"
        let label = id("qada.count.\(index)").label
        let digits = label.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
        return Int(digits) ?? -1
    }

    func testMarkLogEditorAndQada() throws {
        launch()
        // Baseline from Today.
        let baseline = prayedCount()
        XCTAssertGreaterThanOrEqual(baseline, 0, "Today's prayer dots missing a value")

        goToTab("Prayer")
        waitFor(app.navigationBars["Prayer Times"])
        // First enabled, unmarked slot.
        var slot: Int?
        for i in 0..<5 {
            let control = id("prayer.mark.\(i)")
            if control.exists, control.isEnabled, (control.value as? String) == "Not marked" { slot = i; break }
        }
        guard let slot else { throw XCTSkip("no started, unmarked prayer slot today") }
        let control = id("prayer.mark.\(slot)")

        // A not-yet-started prayer's control is disabled (when one exists).
        for i in 0..<5 where i != slot {
            let other = id("prayer.mark.\(i)")
            if other.exists, !other.isEnabled { XCTAssertEqual(other.value as? String, "Not marked"); break }
        }

        control.tap()
        XCTAssertEqual(control.value as? String, "Prayed")

        // Today's five-dot row follows.
        goToTab("Today")
        waitFor(id("today.prayerDots"))
        XCTAssertEqual(prayedCount(), baseline + 1)

        // The log: open today's editor, set Missed.
        goToTab("Prayer")
        tapWhenReady(id("prayer.log.open"), 10)
        waitFor(app.navigationBars["Prayer log"], 10)
        let cell = id("prayerlog.day.\(todayKey())")
        scrollTo(cell)
        waitFor(cell, 5, "today's cell").tap()

        let picker = id("dayeditor.\(slot)")
        waitFor(picker, 10, "day editor picker")
        if owed(slot) != 0 {
            // Restore the mark and leave without touching the user's counts.
            picker.tap(); app.buttons["Not marked"].tap()
            throw XCTSkip("prayer \(slot) already has make-up prayers owed")
        }
        picker.tap()
        tapWhenReady(app.buttons["Missed"])
        // Close the editor sheet to see the counts.
        app.buttons["Done"].firstMatch.tap()
        let count = id("qada.count.\(slot)")
        scrollTo(count)
        XCTAssertEqual(owed(slot), 1, "marking Missed should owe one prayer")

        let madeUp = id("qada.madeUp.\(slot)")
        XCTAssertTrue(madeUp.isEnabled)
        madeUp.tap()
        XCTAssertEqual(owed(slot), 0)
        XCTAssertFalse(id("qada.madeUp.\(slot)").isEnabled, "nothing left to make up")

        // Clear the mark again (today's cell -> Not marked).
        scrollTo(cell, maxSwipes: 4)
        if !cell.isHittable { app.swipeDown(); app.swipeDown() }
        cell.tap()
        waitFor(picker, 10).tap()
        tapWhenReady(app.buttons["Not marked"])
        app.buttons["Done"].firstMatch.tap()
        XCTAssertEqual(owed(slot), 0, "clearing must not leave anything owed")
        app.buttons["Done"].firstMatch.tap() // close the log
        goToTab("Today")
        waitFor(id("today.prayerDots"))
        XCTAssertEqual(prayedCount(), baseline, "the five-dot row is back to where it started")
        assertRunning()
    }
}
