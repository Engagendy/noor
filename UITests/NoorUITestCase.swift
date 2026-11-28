import XCTest

/// Shared plumbing for the Noor UI smoke tests.
///
/// Rules every test follows (they also make the device subset safe):
/// - Quran text is never typed: only plain words ("test note", "Test") and
///   numeric references ("2:255").
/// - A test that creates user data checks its precondition first, SKIPs when
///   the data it would touch already exists, and removes exactly what it made.
class NoorUITestCase: XCTestCase {
    var app: XCUIApplication!

    /// Real-device runs set NOOR_UITEST_DEVICE=1 (see `isRealDevice`).
    var isRealDevice: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // System alerts (notifications, location) must never block a test.
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for label in ["Allow", "Allow While Using App", "Allow Once", "OK", "Don\u{2019}t Allow", "Not Now"] {
                let button = alert.buttons[label]
                if button.exists { button.tap(); return true }
            }
            return false
        }
    }

    override func tearDown() {
        // Every test ends with the app still alive.
        XCTAssertEqual(app.state, .runningForeground, "App is no longer running in the foreground")
        app.terminate()
    }

    // MARK: Launch

    func launch(env: [String: String] = [:], language: String = "en", args: [String] = []) {
        app.terminate()
        app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(\(language))", "-AppleLocale", language == "ar" ? "ar" : "en_US"] + args
        var environment = ["NOOR_LANG": language]
        env.forEach { environment[$0.key] = $0.value }
        app.launchEnvironment = environment
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 45), "Main tab bar never appeared\n\(app.debugDescription)")
    }

    /// Opens a URL while the app is running, via the system (Safari-free) opener.
    func openURL(_ string: String) {
        let url = URL(string: string)!
        #if targetEnvironment(simulator)
        app.open(url)
        #else
        app.open(url)
        #endif
        // The system may ask "Open in Noor?" the first time.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let open = springboard.alerts.buttons["Open"]
        if open.waitForExistence(timeout: 0.7) { open.tap() }
    }

    // MARK: Finders

    func tab(_ name: String) -> XCUIElement { app.tabBars.buttons[name] }

    func goToTab(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = tab(name)
        if !button.waitForExistence(timeout: 5) {
            // Immersive reader hides the tab bar; step out with the reader's back button.
            XCTFail("Tab \(name) not found\n\(app.debugDescription)", file: file, line: line)
            return
        }
        button.tap()
    }

    func id(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func label(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
    }

    func labelContains(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    @discardableResult
    func waitFor(_ element: XCUIElement, _ timeout: TimeInterval = 10, _ message: String = "",
                 file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            XCTFail("Not found: \(element) \(message)\n\(app.debugDescription)", file: file, line: line)
        }
        return element
    }

    func tapWhenReady(_ element: XCUIElement, _ timeout: TimeInterval = 10,
                      file: StaticString = #filePath, line: UInt = #line) {
        waitFor(element, timeout, file: file, line: line)
        if !element.isHittable {
            let hittable = NSPredicate(format: "isHittable == true")
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: element)], timeout: 5)
        }
        element.tap()
    }

    /// Scrolls the first scroll container up until `element` is hittable.
    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 8) {
        var n = 0
        while !(element.exists && element.isHittable) && n < maxSwipes {
            app.swipeUp(velocity: .slow)
            n += 1
        }
    }

    func assertRunning(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, file: file, line: line)
    }

    /// True when `text` contains any Arabic-script character.
    static func hasArabic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) || (0xFB50...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) }
    }
}

extension NoorUITestCase {
    /// Leaves an open reader: "Surah list" opens the drawer, whose exit row
    /// is "Back to Quran" (which also brings the tab bar back).
    func leaveReader() {
        for _ in 0..<3 {
            let back = app.buttons["Back to Quran"]
            if back.exists { back.tap(); return }
            let list = app.buttons["Surah list"]
            if list.waitForExistence(timeout: 3), list.isHittable { list.tap() }
            if back.waitForExistence(timeout: 3) { back.tap(); return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }
    }
}
