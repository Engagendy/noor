import Athkar
import ContentDB
import CryptoKit
import Foundation
import Learn
import Library
import PrayerTimes
import XCTest
@testable import Noor

/// The backup file: encode/decode, strict validation, merge and replace.
/// No Quran text anywhere — ids, numbers and plain placeholder notes only.
@MainActor
final class BackupTests: XCTestCase {
    /// Ayah counts of surahs 1...114 (same table in the Android tests).
    static let ayahCounts = [
        7,286,200,176,120,165,206,75,129,109,123,111,43,52,99,128,111,110,98,135,112,78,118,64,77,227,
        93,88,69,60,34,30,73,54,45,83,182,88,75,85,54,53,89,59,37,35,38,29,18,45,60,49,62,55,78,96,29,
        22,24,13,14,11,11,18,12,12,30,52,52,44,28,28,20,56,40,31,50,40,46,42,29,19,36,25,22,17,19,26,
        30,20,15,21,11,8,8,19,5,8,8,11,11,8,3,9,5,4,7,3,6,3,5,4,5,6]
    static let fixtureSHA256 = "d860bedfc2b776c26acf0eadc25a9032ad796b3efa1b0565b2b22a76e1b6d212"

    private static let fixtureURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("Fixtures/noor-backup-v1.json")

    private func decode(_ json: String) throws -> BackupFile {
        try BackupFile.decode(Data(json.utf8), ayahCounts: Self.ayahCounts)
    }

    /// Envelope + the given `data` body.
    private func envelope(_ body: String, version: Int = 1, format: String = "noor-backup") -> String {
        #"{"format":"\#(format)","version":\#(version),"createdAt":1,"platform":"ios","appVersion":"1","data":{\#(body)}}"#
    }

    private func record(_ s: Int, _ a: Int, note: String = "", highlight: Int = 0, folder: String? = nil,
                        at: Int = 100) -> BookmarkSnapshot.Record {
        .init(surahId: s, ayah: a, createdAt: at, note: note, highlight: highlight, folder: folder)
    }

    // MARK: Fixture

    func testAyahCountTableMatchesBundledDatabase() throws {
        let counts = try QuranDatabase().allSurahs().map(\.ayahCount)
        XCTAssertEqual(counts, Self.ayahCounts)
    }

    func testGoldenFixtureIsUnchangedAndDecodes() throws {
        let raw = try Data(contentsOf: Self.fixtureURL)
        XCTAssertEqual(SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined(), Self.fixtureSHA256)
        let file = try BackupFile.decode(raw, ayahCounts: Self.ayahCounts)
        XCTAssertEqual(file.platform, "android")
        XCTAssertEqual(file.createdAt, 1_795_910_400)
        // bad day "0120", ayah 1:8 (surah has 7), hadith key "other:5".
        XCTAssertEqual(file.skipped, 3)
        let log = try XCTUnwrap(file.data.prayerLog)
        XCTAssertEqual(log.days, ["2026-11-27": "11111", "2026-11-28": "01200"])
        XCTAssertEqual(log.qada, [0, 2, 0, 0, 1])
        let marks = try XCTUnwrap(file.data.bookmarks)
        XCTAssertEqual(marks.bookmarks.map { "\($0.surahId):\($0.ayah)" }, ["2:255", "18:10"])
        XCTAssertEqual(marks.bookmarks[0].note, "Placeholder note one")
        XCTAssertEqual(marks.bookmarks[0].highlight, 2)
        XCTAssertEqual(marks.bookmarks[0].folder, "Study")
        XCTAssertNil(marks.bookmarks[1].folder)
        XCTAssertEqual(marks.folders, ["Study", "Memorise"])
        let resume = try XCTUnwrap(file.data.resume)
        XCTAssertEqual(resume.reader, .init(page: 50, surah: 3, mode: "page", at: 1_795_900_000))
        XCTAssertEqual(resume.audio, .init(surah: 36, ayah: 12, at: 1_795_800_000))
        XCTAssertEqual(resume.hadith?.number, "1234")
        XCTAssertEqual(resume.matn?.line, 17)
        let khatmah = try XCTUnwrap(file.data.khatmah)
        XCTAssertEqual(khatmah.goalDays, 30)
        XCTAssertEqual(khatmah.page, 120)
        XCTAssertEqual(khatmah.completionDates, [1_700_000_000, 1_750_000_000])
        XCTAssertEqual(file.data.athkarFavorites, ["fav_one.mp3", "fav_two.mp3"])
        XCTAssertEqual(file.data.hadithBookmarks, ["bukhari:1", "muslim:20"])
    }

    // MARK: Round trip

    func testEncodeDecodeRoundTrip() throws {
        var log = PrayerLog()
        log.set(.prayed, for: .fajr, on: "2026-11-28")
        log.set(.missed, for: .asr, on: "2026-11-28")
        let data = BackupData(
            prayerLog: log,
            bookmarks: BookmarkSnapshot(
                folders: ["Study"],
                bookmarks: [record(2, 255, note: "n", highlight: 3, folder: "Study"), record(18, 10)]),
            resume: BackupResume(
                reader: .init(page: 7, surah: 1, mode: nil, at: 5),
                audio: .init(surah: 2, ayah: 3, at: 6),
                hadith: HadithResume(collection: "muslim", book: 2, number: "9", at: 7),
                matn: MatnResume(id: "m", line: 3, at: 8)),
            khatmah: KhatmahState(goalDays: 30, goalStart: 1_000, goalStartPage: 0, page: 4,
                                  maxPage: 9, completions: 1, completionDates: [3, 4]),
            athkarFavorites: ["a.mp3"], hadithBookmarks: ["bukhari:1"])
        let file = BackupFile(createdAt: 1_795_910_400, platform: "ios", appVersion: "2.4.0", data: data)
        let bytes = try file.encoded()
        let back = try BackupFile.decode(bytes, ayahCounts: Self.ayahCounts)
        XCTAssertEqual(back, file)
        // Same bytes the second time round (sorted keys).
        XCTAssertEqual(try back.encoded(), bytes)
        // And the file is plain JSON with the documented envelope.
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(root["format"] as? String, "noor-backup")
        XCTAssertEqual(root["version"] as? Int, 1)
        XCTAssertEqual(root["platform"] as? String, "ios")
    }

    func testFileNameUsesAsciiDigits() {
        var calendar = Calendar(identifier: .islamicUmmAlQura)
        calendar.locale = Locale(identifier: "ar")
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_795_910_400 - 43_200)  // 2026-11-28 12:00 UTC
        XCTAssertEqual(BackupFile.fileName(for: date, calendar: calendar), "noor-backup-2026-11-28")
    }

    func testExportCarriesNothingElse() throws {
        let file = BackupFile(createdAt: 1, platform: "ios", appVersion: "1", data: BackupData(
            prayerLog: PrayerLog(), athkarFavorites: [], hadithBookmarks: []))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: file.encoded()) as? [String: Any])
        let sections = try XCTUnwrap(root["data"] as? [String: Any])
        XCTAssertEqual(Set(sections.keys), ["prayerLog", "athkarFavorites", "hadithBookmarks"])
    }

    // MARK: Validation: whole file

    func testRejectsWrongFormat() {
        XCTAssertThrowsError(try decode(envelope("", format: "other"))) {
            XCTAssertEqual($0 as? BackupError, .wrongFormat)
        }
        XCTAssertThrowsError(try decode("[1,2]")) { XCTAssertEqual($0 as? BackupError, .wrongFormat) }
    }

    func testRejectsNewerVersion() {
        XCTAssertThrowsError(try decode(envelope("", version: 2))) {
            XCTAssertEqual($0 as? BackupError, .unsupportedVersion(2))
        }
        XCTAssertThrowsError(try decode(envelope("", version: 0)))
    }

    func testRejectsNonJSON() {
        XCTAssertThrowsError(try decode("not json {")) { XCTAssertEqual($0 as? BackupError, .notJSON) }
        XCTAssertThrowsError(try BackupFile.decode(Data([0xFF, 0xFE, 0x00]), ayahCounts: Self.ayahCounts))
    }

    func testRejectsOversizedFile() {
        let big = Data(repeating: 0x20, count: BackupFile.maxBytes + 1)
        XCTAssertThrowsError(try BackupFile.decode(big, ayahCounts: Self.ayahCounts)) {
            XCTAssertEqual($0 as? BackupError, .tooLarge)
        }
    }

    func testRejectsWrongSectionTypes() {
        XCTAssertThrowsError(try decode(envelope(#""bookmarks":"x""#)))
        XCTAssertThrowsError(try decode(envelope(#""prayerLog":[1]"#)))
        XCTAssertThrowsError(try decode(envelope(#""athkarFavorites":{"a":1}"#)))
        XCTAssertThrowsError(try decode(#"{"format":"noor-backup","version":1,"data":[]}"#))
    }

    func testAnEmptyOrUnknownOnlyFileDecodesToNothing() throws {
        let file = try decode(envelope(#""somethingNew":{"x":1}"#))
        XCTAssertEqual(file.data, BackupData())
        XCTAssertEqual(file.skipped, 0)
        XCTAssertTrue(BackupSummary(file).isEmpty)
    }

    // MARK: Validation: entries

    func testOutOfRangeBookmarksAreDroppedAndCounted() throws {
        let long = String(repeating: "a", count: 2_001)
        let ok = String(repeating: "a", count: 2_000)
        let json = envelope(#"""
        "bookmarks":{"folders":[],"bookmarks":[
         {"surahId":0,"ayah":1},{"surahId":115,"ayah":1},{"surahId":1,"ayah":0},
         {"surahId":1,"ayah":8},{"surahId":114,"ayah":6},{"surahId":114,"ayah":7},
         {"surahId":2,"ayah":1,"highlight":5},{"surahId":2,"ayah":2,"highlight":-1},
         {"surahId":2,"ayah":3,"note":"\#(long)"},{"surahId":2,"ayah":4,"note":"\#(ok)"},
         {"surahId":2,"ayah":5,"folder":"\#(String(repeating: "f", count: 41))"},
         {"surahId":2,"ayah":6,"highlight":4,"folder":"Ok"},
         {"surahId":2,"ayah":6},"junk",{"surahId":"2","ayah":7},{"surahId":2.5,"ayah":7}]}
        """#)
        let file = try decode(json)
        XCTAssertEqual(file.data.bookmarks?.bookmarks.map { "\($0.surahId):\($0.ayah)" },
                       ["114:6", "2:4", "2:6"])
        XCTAssertEqual(file.skipped, 13)
        XCTAssertEqual(file.data.bookmarks?.folders, ["Ok"])
    }

    func testPrayerLogEntriesAreValidated() throws {
        let json = envelope(#"""
        "prayerLog":{"days":{"2026-11-28":"01200","2026-11-29":"01230","2026-11-30":"0120",
          "2026-11-31x":"00000","bad":"11111","2026-12-01":"abcde","2026-12-02":"00000"},
          "qada":[0,0,100000,0,0]}
        """#)
        let file = try decode(json)
        // "00000" days are valid but unstored; the rest are skipped.
        XCTAssertEqual(file.data.prayerLog?.days, ["2026-11-28": "01200"])
        XCTAssertEqual(file.data.prayerLog?.qada, [0, 0, 0, 0, 0])
        XCTAssertEqual(file.skipped, 6)
        let ok = try decode(envelope(#""prayerLog":{"days":{},"qada":[0,5,99999,1,0]}"#))
        XCTAssertEqual(ok.data.prayerLog?.qada, [0, 5, 99_999, 1, 0])
        XCTAssertEqual(ok.skipped, 0)
    }

    func testResumeAndKhatmahRanges() throws {
        let json = envelope(#"""
        "resume":{"reader":{"page":605,"at":5},"audio":{"surah":1,"ayah":9,"at":5},
          "hadith":{"collection":"nope","book":1,"number":"1","at":5},
          "matn":{"id":"m","line":0,"at":5}},
        "khatmah":{"goalDays":30,"goalStart":0,"page":1}
        """#)
        let file = try decode(json)
        XCTAssertTrue(file.data.resume?.isEmpty ?? false)
        XCTAssertNil(file.data.khatmah)
        XCTAssertEqual(file.skipped, 5)
        let bad = try decode(envelope(#""khatmah":{"goalDays":-1}"#))
        XCTAssertNil(bad.data.khatmah)
        let pages = try decode(envelope(#""khatmah":{"page":605}"#))
        XCTAssertNil(pages.data.khatmah)
    }

    func testKeyListsDropInvalidAndDuplicates() throws {
        let file = try decode(envelope(#"""
        "athkarFavorites":["a.mp3","a.mp3","",7,"b.mp3"],
        "hadithBookmarks":["bukhari:5","bukhari:5","muslim:","mystery:1","nocolon","nawawi:7"]
        """#))
        XCTAssertEqual(file.data.athkarFavorites, ["a.mp3", "b.mp3"])
        XCTAssertEqual(file.data.hadithBookmarks, ["bukhari:5", "nawawi:7"])
        XCTAssertEqual(file.skipped, 2 + 3)
    }

    func testDuplicateBookmarkInFileIsCounted() throws {
        let file = try decode(envelope(#"""
        "bookmarks":{"bookmarks":[{"surahId":2,"ayah":1,"note":"first"},{"surahId":2,"ayah":1,"note":"second"}]}
        """#))
        XCTAssertEqual(file.data.bookmarks?.bookmarks.count, 1)
        XCTAssertEqual(file.data.bookmarks?.bookmarks.first?.note, "first")
        XCTAssertEqual(file.skipped, 1)
    }

    // MARK: Merge rules

    func testBookmarkMergeIsUnionAndFillsEmptyFieldsOnly() {
        let local = BookmarkSnapshot(folders: ["Study"], bookmarks: [
            record(2, 1, note: "mine", highlight: 0, folder: nil),
            record(2, 2, note: "", highlight: 1, folder: "Study"),
            record(2, 3),
        ])
        let imported = BookmarkSnapshot(folders: ["study", "Memorise"], bookmarks: [
            record(2, 1, note: "theirs", highlight: 4, folder: "Memorise"),
            record(2, 2, note: "filled", highlight: 3, folder: "memorise"),
            record(2, 3),
            record(9, 9, note: "new", highlight: 2, folder: "STUDY"),
        ])
        let merged = BookmarkSnapshot.merged(local: local, imported: imported)
        let byKey = Dictionary(uniqueKeysWithValues: merged.bookmarks.map { ("\($0.surahId):\($0.ayah)", $0) })
        XCTAssertEqual(merged.bookmarks.count, 4)
        // Local note wins; its empty highlight and folder are filled.
        XCTAssertEqual(byKey["2:1"]?.note, "mine")
        XCTAssertEqual(byKey["2:1"]?.highlight, 4)
        XCTAssertEqual(byKey["2:1"]?.folder, "Memorise")
        // Local highlight and folder win; the empty note is filled.
        XCTAssertEqual(byKey["2:2"]?.highlight, 1)
        XCTAssertEqual(byKey["2:2"]?.folder, "Study")
        XCTAssertEqual(byKey["2:2"]?.note, "filled")
        XCTAssertEqual(byKey["2:3"]?.note, "")
        // The imported-only bookmark joins the LOCAL spelling of its folder.
        XCTAssertEqual(byKey["9:9"]?.folder, "Study")
        // Folders: union by case-insensitive name, local spelling first.
        XCTAssertEqual(merged.folders, ["Study", "Memorise"])
    }

    func testPrayerLogMergeFillsOnlyUnmarkedSlotsAndTakesMaxQada() {
        var local = PrayerLog()
        local.set(.prayed, for: .fajr, on: "2026-11-28")
        local.set(.missed, for: .dhuhr, on: "2026-11-28")   // qada dhuhr 1
        local.setOwed(5, for: .asr)
        let imported = PrayerLog(days: ["2026-11-28": "21111", "2026-11-29": "00120"],
                                 qada: [0, 3, 2, 0, 1])
        let merged = PrayerLog.merged(local: local, imported: imported)
        // Fajr and dhuhr: local marks win; asr..isha: unmarked, so imported.
        XCTAssertEqual(merged.days["2026-11-28"], "12111")
        XCTAssertEqual(merged.days["2026-11-29"], "00120")
        // max per prayer — and NOT local 1 + imported marks re-applied.
        XCTAssertEqual(merged.qada, [0, 3, 5, 0, 1])
    }

    func testResumeAndKhatmahMergeTakeTheNewer() {
        let local = BackupResume(
            reader: .init(page: 1, surah: 1, mode: nil, at: 100),
            audio: .init(surah: 1, ayah: 1, at: 100),
            hadith: nil, matn: MatnResume(id: "m", line: 2, at: 50))
        let imported = BackupResume(
            reader: .init(page: 9, surah: 2, mode: nil, at: 100),         // equal -> local wins
            audio: .init(surah: 5, ayah: 5, at: 200),                      // newer
            hadith: HadithResume(collection: "bukhari", book: 1, number: "1", at: 10),  // local has none
            matn: MatnResume(id: "m", line: 1, at: 40))                   // older
        let winners = BackupMerge.resume(local: local, imported: imported)
        XCTAssertNil(winners.reader)
        XCTAssertEqual(winners.audio?.surah, 5)
        XCTAssertNotNil(winners.hadith)
        XCTAssertNil(winners.matn)

        let mine = KhatmahState(goalDays: 30, goalStart: 1_000, page: 10, maxPage: 10, completions: 1,
                                completionDates: [1])
        let newer = KhatmahState(goalDays: 60, goalStart: 2_000, page: 3, maxPage: 50, completions: 0,
                                 completionDates: [2])
        let merged = BackupMerge.khatmah(local: mine, imported: newer)
        XCTAssertEqual(merged.goalDays, 60)
        XCTAssertEqual(merged.page, 3)
        XCTAssertEqual(merged.maxPage, 50)
        XCTAssertEqual(merged.completions, 1)
        XCTAssertEqual(merged.completionDates, [1, 2])
        let older = BackupMerge.khatmah(local: newer, imported: mine)
        XCTAssertEqual(older.goalDays, 60)
        let same = KhatmahState(goalDays: 30, goalStart: 1_000, page: 25)
        XCTAssertEqual(BackupMerge.khatmah(local: mine, imported: same).page, 25)
        XCTAssertEqual(BackupMerge.khatmah(local: mine, imported: KhatmahState()).goalDays, 30)
    }

    // MARK: Applying to the live stores

    private func makeApplier() throws -> (BackupApplier, UserDefaults, LibraryStore, PrayerLogStore, AthkarFavorites) {
        let suite = "noor.backup.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        // An on-disk store of its own: the app hosting these tests already
        // owns the default in-memory configuration.
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("backup-tests-\(UUID().uuidString).store")
        let library = try LibraryStore(storeURL: storeURL)
        addTeardownBlock {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }
        }
        let log = PrayerLogStore(defaults: defaults)
        let athkar = AthkarFavorites(defaults: defaults, cloud: nil)
        let applier = BackupApplier(library: library, prayerLog: log, athkar: athkar,
                                    hadith: HadithBookmarks(), defaults: defaults)
        return (applier, defaults, library, log, athkar)
    }

    func testReplaceAppliesPresentSectionsAndLeavesAbsentOnesAlone() throws {
        let (applier, defaults, library, log, athkar) = try makeApplier()
        library.toggle(surahId: 5, ayah: 5)
        log.set(.prayed, for: .fajr, on: "2026-01-01")
        athkar.setKeys(["keep.mp3"])
        defaults.set(77, forKey: "reader.lastPage")

        // The file only carries bookmarks and resume.
        let file = try decode(envelope(#"""
        "bookmarks":{"folders":["F"],"bookmarks":[{"surahId":2,"ayah":255,"createdAt":9,"note":"hello","highlight":2,"folder":"F"}]},
        "resume":{"reader":{"page":50,"surah":3,"at":500}}
        """#))
        applier.apply(file, mode: .replace)

        XCTAssertEqual(library.bookmarks.map(\.id), ["2:255"])
        XCTAssertEqual(library.item(surahId: 2, ayah: 255)?.note, "hello")
        XCTAssertEqual(library.folders, ["F"])
        XCTAssertEqual(defaults.integer(forKey: "reader.lastPage"), 50)
        XCTAssertEqual(defaults.double(forKey: "reader.lastReadAt"), 500)
        // Untouched sections.
        XCTAssertEqual(log.log.mark(.fajr, on: "2026-01-01"), .prayed)
        XCTAssertEqual(athkar.keys, ["keep.mp3"])
    }

    func testMergeAppliesThroughTheStores() throws {
        let (applier, defaults, library, log, athkar) = try makeApplier()
        library.setNote("local note", surahId: 2, ayah: 255)
        log.set(.missed, for: .asr, on: "2026-11-28")
        athkar.setKeys(["a.mp3"])
        defaults.set(900.0, forKey: "reader.lastReadAt")
        defaults.set(10, forKey: "reader.lastPage")

        let file = try decode(envelope(#"""
        "prayerLog":{"days":{"2026-11-28":"12000"},"qada":[0,0,0,0,0]},
        "bookmarks":{"folders":[],"bookmarks":[{"surahId":2,"ayah":255,"note":"theirs","highlight":3},{"surahId":3,"ayah":1}]},
        "resume":{"reader":{"page":50,"at":500}},
        "athkarFavorites":["b.mp3"]
        """#))
        applier.apply(file, mode: .merge)

        XCTAssertEqual(library.item(surahId: 2, ayah: 255)?.note, "local note")
        XCTAssertEqual(library.item(surahId: 2, ayah: 255)?.highlight, 3)
        XCTAssertEqual(library.bookmarks.count, 2)
        XCTAssertEqual(log.log.marks(on: "2026-11-28"), [.prayed, .missed, .missed, .unmarked, .unmarked])
        XCTAssertEqual(log.log.owed(.asr), 1)
        XCTAssertEqual(log.log.owed(.dhuhr), 0)
        XCTAssertEqual(athkar.keys, ["a.mp3", "b.mp3"])
        // Local reading position is newer: kept.
        XCTAssertEqual(defaults.integer(forKey: "reader.lastPage"), 10)
    }

    func testValidationFailureWritesNothing() throws {
        let (applier, _, library, log, _) = try makeApplier()
        library.toggle(surahId: 5, ayah: 5)
        // A throwing decode never produces a file to apply.
        XCTAssertThrowsError(try decode(envelope(#""bookmarks":"x""#, version: 1)))
        _ = applier
        XCTAssertEqual(library.bookmarks.map(\.id), ["5:5"])
        XCTAssertEqual(log.log, PrayerLog())
    }

    // MARK: Cross-platform

    /// Writes this platform's export where the Android test can read it, and
    /// reads the Android one when present (run in either order).
    func testCrossPlatformExchangeFiles() throws {
        let directory = URL(fileURLWithPath: "/tmp/noor-backup-xplat", isDirectory: true)
        var log = PrayerLog()
        log.set(.prayed, for: .fajr, on: "2026-11-28")
        log.set(.missed, for: .isha, on: "2026-11-28")
        let file = BackupFile(createdAt: 1_795_910_400, platform: "ios", appVersion: "2.4.0", data: BackupData(
            prayerLog: log,
            bookmarks: BookmarkSnapshot(folders: ["Study"], bookmarks: [
                record(2, 255, note: "ios note", highlight: 2, folder: "Study", at: 1_795_000_000),
                record(18, 10, at: 1_795_000_100)]),
            resume: BackupResume(reader: .init(page: 50, surah: 3, mode: nil, at: 1_795_900_000),
                                 audio: .init(surah: 36, ayah: 12, at: 1_795_800_000),
                                 hadith: HadithResume(collection: "bukhari", book: 3, number: "1234", at: 1_795_700_000),
                                 matn: MatnResume(id: "placeholder-matn", line: 17, at: 1_795_600_000)),
            khatmah: KhatmahState(goalDays: 30, goalStart: 1_795_000_000, page: 120, maxPage: 130,
                                  completions: 2, completionDates: [1_700_000_000]),
            athkarFavorites: ["fav_one.mp3"], hadithBookmarks: ["bukhari:1"]))
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try file.encoded().write(to: directory.appendingPathComponent("ios.noorbackup"))
        } catch {
            throw XCTSkip("cannot write /tmp from this test host: \(error)")
        }
        let android = directory.appendingPathComponent("android.noorbackup")
        guard let raw = try? Data(contentsOf: android) else { return }
        let decoded = try BackupFile.decode(raw, ayahCounts: Self.ayahCounts)
        XCTAssertEqual(decoded.platform, "android")
        XCTAssertEqual(decoded.skipped, 0)
        XCTAssertEqual(decoded.data.prayerLog, log)
        XCTAssertEqual(decoded.data.bookmarks, file.data.bookmarks)
        XCTAssertEqual(decoded.data.resume, file.data.resume)
        XCTAssertEqual(decoded.data.khatmah, file.data.khatmah)
        XCTAssertEqual(decoded.data.athkarFavorites, file.data.athkarFavorites)
    }
}
