import XCTest

/// noor:// routes (see App/DeepLink.swift), from a cold start and while the
/// app is already running, plus a garbage URL that must be ignored.
final class DeepLinkTests: NoorUITestCase {

    private struct Route {
        let url: String
        /// The navigation bar (identifier) that proves the screen is up.
        let navBar: String
        let tab: String
    }

    private static let routes: [Route] = [
        Route(url: "noor://prayer", navBar: "Prayer Times", tab: "Prayer"),
        Route(url: "noor://qibla", navBar: "Qibla", tab: "Prayer"),
        Route(url: "noor://athkar/tasbih", navBar: "Tasbih", tab: "Athkar"),
        Route(url: "noor://hifz", navBar: "Hifz", tab: "Quran"),
        Route(url: "noor://hadith/continue", navBar: "Hadith", tab: "Hadith"),
        // Without a saved matn place this is the Learn hub; with one, the matn.
        Route(url: "noor://learn/continue", navBar: "Learn", tab: "Quran"),
    ]

    private func waitForScreen(_ route: Route, _ timeout: TimeInterval) {
        let bar = app.navigationBars[route.navBar]
        if route.url == "noor://learn/continue" {
            let matn = app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS 'Tuhfat'")).firstMatch
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline, !bar.exists, !matn.exists { usleep(300_000) }
            XCTAssertTrue(bar.exists || matn.exists, "learn/continue: neither the Learn hub nor a matn opened\n\(app.debugDescription)")
        } else {
            waitFor(bar, timeout, route.url)
        }
    }

    private func assertReader(surah: String, ayah: Int) {
        // Flow mode exposes one element per ayah: "<surah>, ayah N".
        let element = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "\(surah), ayah \(ayah)")).firstMatch
        waitFor(element, 20, "reader did not open at \(surah) \(ayah)")
        XCTAssertTrue(element.isSelected, "ayah \(ayah) should be the selected one")
    }

    func testQuranSurahAyahWhileRunning() {
        launch()
        openURL("noor://quran/2/255")
        assertReader(surah: "Al-Baqara", ayah: 255)
        assertRunning()
    }

    func testQuranSurahAyahColdStart() {
        launch()
        app.terminate()
        app.open(URL(string: "noor://quran/2/255")!)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        assertReader(surah: "Al-Baqara", ayah: 255)
    }

    func testEachRouteWhileRunning() {
        launch()
        for route in Self.routes {
            goToTab("Today")
            openURL(route.url)
            waitForScreen(route, 20)
            XCTAssertTrue(tab(route.tab).isSelected, "\(route.url) should select the \(route.tab) tab")
        }
        assertRunning()
    }

    func testEachRouteFromColdStart() {
        for route in Self.routes {
            app.terminate()
            app.launchArguments = ["-onboarded", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            app.launchEnvironment = ["NOOR_LANG": "en"]
            app.open(URL(string: route.url)!)
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), route.url)
            waitForScreen(route, 30)
            XCTAssertTrue(tab(route.tab).isSelected, "\(route.url) should select the \(route.tab) tab")
        }
        assertRunning()
    }

    func testGarbageURLsAreIgnored() {
        launch()
        let before = app.tabBars.buttons.matching(NSPredicate(format: "isSelected == true")).firstMatch.label
        for bad in ["noor://nope", "noor://quran/0", "noor://quran/115", "noor://quran/2/9999",
                    "noor://quran/page/9999", "noor://quran/abc", "noor://prayer/extra",
                    "noor://hifz/x", "noor://learn", "noor://athkar/unknown", "noor:///", "noor://"] {
            openURL(bad)
        }
        XCTAssertTrue(app.tabBars.firstMatch.exists)
        let after = app.tabBars.buttons.matching(NSPredicate(format: "isSelected == true")).firstMatch.label
        XCTAssertEqual(before, after, "a garbage URL must not move the app")
        assertRunning()
    }
}
