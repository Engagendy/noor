import XCTest
@testable import Noor

/// Parent notes, the "Recited to me" log, `lastPracticed`, the progress
/// report, their merges and the backup file. References only — no
/// Quranic text is involved anywhere here.
final class KidsNotesTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "KidsNotesTests"
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: Notes CRUD

    func testAddResolveUnresolveAndDeleteNotes() throws {
        var child = KidsProfile(id: "a", name: "A", age: 7)
        let note = try XCTUnwrap(child.addNote(surah: 112, ayah: 2, category: .tajweed,
                                               text: "  Stretch the madd  ", id: "n1", now: t0))
        XCTAssertEqual(note.text, "Stretch the madd", "text is trimmed")
        XCTAssertEqual(note.createdAt, 1_700_000_000)
        XCTAssertTrue(note.isOpen)
        XCTAssertNil(child.addNote(surah: 112, ayah: 2, category: .other, id: "n1"), "ids stay unique")
        XCTAssertNil(child.addNote(surah: 115, ayah: 1, category: .other), "surah must exist")
        XCTAssertNil(child.addNote(surah: 1, ayah: 0, category: .other), "ayah starts at 1")

        child.addNote(surah: 112, ayah: 3, category: .memorization, id: "n2", now: t0)
        child.addNote(surah: 113, ayah: 1, category: .fluency, id: "n3", now: t0)
        XCTAssertEqual(child.openNoteCount(surahId: 112), 2)
        XCTAssertEqual(child.ayatWithOpenNotes(surahId: 112), [2, 3])
        XCTAssertEqual(child.notes(surahId: 112, ayah: 2).map(\.id), ["n1"])

        XCTAssertTrue(child.setNoteResolved(id: "n1", true, now: t0.addingTimeInterval(60)))
        XCTAssertEqual(child.notes.first { $0.id == "n1" }?.resolvedAt, 1_700_000_060)
        XCTAssertEqual(child.openNoteCount(surahId: 112), 1)
        XCTAssertEqual(child.ayatWithOpenNotes(surahId: 112), [3])
        XCTAssertTrue(child.setNoteResolved(id: "n1", false))
        XCTAssertNil(child.notes.first { $0.id == "n1" }?.resolvedAt)
        XCTAssertFalse(child.setNoteResolved(id: "missing", true))

        XCTAssertTrue(child.deleteNote(id: "n2"))
        XCTAssertFalse(child.deleteNote(id: "n2"))
        XCTAssertEqual(child.notes.map(\.id), ["n1", "n3"])
        XCTAssertEqual(child.openNotes.count, 2)
    }

    func testNoteTextIsCapped() {
        let note = KidsNote(surah: 1, ayah: 1, text: String(repeating: "x", count: 2500))
        XCTAssertEqual(note.text.count, KidsNote.maxTextLength)
    }

    func testNotesWrittenThroughStorageReachTheRightChild() {
        let roster = KidsMode.roster(defaults: defaults, defaultName: { "First" })
        let first = roster.active.id
        KidsMode.updateRoster(defaults: defaults) { $0.add(name: "Second", age: 5, id: "b") }
        XCTAssertTrue(KidsMode.updateProfile(id: "b", defaults: defaults) {
            $0.addNote(surah: 114, ayah: 1, category: .pronunciation, id: "n")
        })
        let stored = KidsMode.roster(defaults: defaults)
        XCTAssertEqual(stored.profile(id: "b")?.notes.map(\.id), ["n"])
        XCTAssertEqual(stored.profile(id: first)?.notes, [])
        XCTAssertEqual(stored.activeId, first, "editing a child does not activate them")
        XCTAssertFalse(KidsMode.updateProfile(id: "nobody", defaults: defaults) { _ in })
    }

    // MARK: Sessions and lastPracticed

    func testLoggingASessionUpdatesLastPracticed() throws {
        var child = KidsProfile(id: "a", name: "A", age: 7)
        let session = try XCTUnwrap(child.logSession(surah: 112, verdict: .needsWork, id: "s1", now: t0))
        XCTAssertEqual(session.date, 1_700_000_000)
        XCTAssertEqual(child.lastPracticed(surahId: 112), 1_700_000_000)
        child.logSession(surah: 112, verdict: .clean, id: "s2", now: t0.addingTimeInterval(100))
        XCTAssertEqual(child.lastPracticed(surahId: 112), 1_700_000_100)
        XCTAssertEqual(child.lastSession(surahId: 112)?.verdict, .clean)
        XCTAssertEqual(child.sessions(surahId: 112).map(\.id), ["s2", "s1"], "newest first")
        XCTAssertNil(child.logSession(surah: 0, verdict: .clean))

        // lastPracticed never moves backwards.
        child.logSession(surah: 112, verdict: .clean, id: "s3", now: t0)
        XCTAssertEqual(child.lastPracticed(surahId: 112), 1_700_000_100)
    }

    func testEarningAStarUpdatesLastPracticedEvenWhenFull() {
        var child = KidsProfile(id: "a", name: "A", age: 7, stars: ["113": 3])
        child.awardStar(surahId: 113, now: t0)
        XCTAssertEqual(child.stars(surahId: 113), 3)
        XCTAssertEqual(child.lastPracticed(surahId: 113), 1_700_000_000)

        KidsMode.awardStar(surahId: 112, defaults: defaults)
        XCTAssertNotNil(KidsMode.activeProfile(defaults: defaults).lastPracticed(surahId: 112))
    }

    // MARK: Progress report

    func testProgressBucketsFollowTheAgeBand() {
        var child = KidsProfile(id: "a", name: "A", age: 5,
                                stars: ["114": 3, "113": 2, "2": 3])
        child.addNote(surah: 112, ayah: 1, category: .memorization, now: t0)
        child.logSession(surah: 111, verdict: .needsWork, now: t0.addingTimeInterval(5))
        XCTAssertEqual(child.progress(surahId: 114), .memorized)
        XCTAssertEqual(child.progress(surahId: 113), .inProgress)
        XCTAssertEqual(child.progress(surahId: 112), .inProgress, "a note counts as started")
        XCTAssertEqual(child.progress(surahId: 111), .inProgress, "a session counts as started")
        XCTAssertEqual(child.progress(surahId: 110), .notStarted)

        let summary = child.progressSummary
        XCTAssertEqual(summary.memorized, [114], "surah 2 is outside the 4–6 band")
        XCTAssertEqual(summary.inProgress, [111, 112, 113])
        XCTAssertEqual(summary.notStarted, [1] + Array(105...110))
        XCTAssertEqual(summary.openNotes, 1)
        XCTAssertEqual(summary.lastRecited, 1_700_000_005)
        XCTAssertNil(KidsProfile(name: "B", age: 7).progressSummary.lastRecited)
    }

    // MARK: Merges

    func testNoteMergePrefersTheLaterTouch() {
        let open = KidsNote(id: "n", surah: 1, ayah: 1, createdAt: 100)
        var resolved = open
        resolved.resolvedAt = 200
        XCTAssertEqual(KidsNote.newer(open, resolved), resolved)
        XCTAssertEqual(KidsNote.newer(resolved, open), resolved)
        var edited = open
        edited.text = "later"
        edited.createdAt = 300
        XCTAssertEqual(KidsNote.newer(resolved, edited), edited)
        var tieResolved = open
        tieResolved.resolvedAt = 100
        XCTAssertEqual(KidsNote.newer(tieResolved, open), tieResolved, "a tie favours resolved")
    }

    func testRemoteMergeUnionsNotesAndSessionsAndMaxesPractice() {
        var local = KidsProfile(id: "a", name: "A", age: 7, stars: ["112": 3],
                                lastPracticed: ["112": 500, "113": 100])
        local.addNote(surah: 112, ayah: 1, category: .tajweed, id: "local", now: t0)
        local.addNote(surah: 112, ayah: 2, category: .tajweed, id: "shared", now: t0)
        local.logSession(surah: 112, verdict: .clean, id: "s-local", now: t0)

        var remote = KidsProfile(id: "a", name: "A", age: 8, stars: ["113": 1],
                                 lastPracticed: ["113": 900, "1": 50], showNotesToChild: true)
        remote.notes = [KidsNote(id: "shared", surah: 112, ayah: 2, category: .tajweed,
                                 createdAt: 1_700_000_000, resolvedAt: 1_700_000_500),
                        KidsNote(id: "remote", surah: 1, ayah: 3, category: .other, createdAt: 5)]
        remote.sessions = [KidsSession(id: "s-remote", surah: 113, date: 10, verdict: .needsWork)]

        let merged = KidsRoster(single: local).mergingRemote([remote], activeId: nil).active
        XCTAssertEqual(merged.age, 8)
        XCTAssertTrue(merged.showNotesToChild, "settings follow the remote copy")
        XCTAssertEqual(merged.stars, ["112": 3, "113": 1])
        XCTAssertEqual(Set(merged.notes.map(\.id)), ["local", "shared", "remote"])
        XCTAssertEqual(merged.notes.first { $0.id == "shared" }?.resolvedAt, 1_700_000_500)
        XCTAssertEqual(Set(merged.sessions.map(\.id)), ["s-local", "s-remote"])
        XCTAssertEqual(merged.lastPracticed["112"], max(500, 1_700_000_000))
        XCTAssertEqual(merged.lastPracticed["113"], 900)
        XCTAssertEqual(merged.lastPracticed["1"], 50)
    }

    func testImportMergeKeepsLocalLogButTakesTheFilesSettings() {
        var local = KidsProfile(id: "a", name: "Local", age: 7, stars: ["112": 3])
        local.addNote(surah: 112, ayah: 1, category: .fluency, id: "mine", now: t0)
        var imported = KidsProfile(id: "a", name: "File", age: 9, stars: ["1": 1],
                                   showNotesToChild: true)
        imported.logSession(surah: 1, verdict: .clean, id: "theirs", now: t0)
        let merged = KidsRoster(single: local).mergingImported([imported], activeId: nil).active
        XCTAssertEqual(merged.name, "File")
        XCTAssertEqual(merged.stars, ["1": 1], "the file still wins the stars on import")
        XCTAssertTrue(merged.showNotesToChild)
        XCTAssertEqual(merged.notes.map(\.id), ["mine"])
        XCTAssertEqual(merged.sessions.map(\.id), ["theirs"])
        XCTAssertEqual(merged.lastPracticed["1"], 1_700_000_000)
    }

    // MARK: JSON and backup file

    func testNoteAndSessionJSONUseTheSharedKeys() throws {
        let child = KidsProfile(
            id: "a", name: "A", age: 7, createdAt: 1,
            notes: [KidsNote(id: "n", surah: 112, ayah: 2, category: .pronunciation,
                             text: "", createdAt: 10),
                    KidsNote(id: "r", surah: 112, ayah: 3, category: .fluency,
                             text: "ok", createdAt: 11, resolvedAt: 12)],
            sessions: [KidsSession(id: "s", surah: 112, date: 20, verdict: .needsWork)],
            lastPracticed: ["112": 20], showNotesToChild: true)
        let json = KidsMode.encodeProfiles([child])
        let object = try XCTUnwrap(
            (JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])?.first)
        let notes = try XCTUnwrap(object["notes"] as? [[String: Any]])
        XCTAssertEqual(Set(notes[0].keys), ["id", "surah", "ayah", "category", "text", "createdAt"],
                       "resolvedAt is absent while a note is open")
        XCTAssertEqual(notes[0]["category"] as? String, "pronunciation")
        XCTAssertEqual(notes[1]["resolvedAt"] as? Int, 12)
        let sessions = try XCTUnwrap(object["sessions"] as? [[String: Any]])
        XCTAssertEqual(Set(sessions[0].keys), ["id", "surah", "date", "verdict"])
        XCTAssertEqual(sessions[0]["verdict"] as? String, "needsWork")
        XCTAssertEqual(object["lastPracticed"] as? [String: Int], ["112": 20])
        XCTAssertEqual(object["showNotesToChild"] as? Bool, true)
        XCTAssertEqual(KidsMode.decodeProfiles(json), [child])
    }

    func testMalformedEntriesAreDroppedOneByOne() {
        let json = #"""
        [{"id":"a","name":"A","age":7,
          "notes":[{"id":"ok","surah":112,"ayah":1,"category":"someday","createdAt":5.7},
                   {"id":"","surah":112,"ayah":1},
                   {"id":"far","surah":200,"ayah":1},
                   "junk"],
          "sessions":[{"id":"s","surah":112,"date":9,"verdict":"clean"},
                      {"id":"t","surah":112,"verdict":"great"},
                      {"surah":112,"date":9,"verdict":"clean"}],
          "lastPracticed":{"112":9.5,"999":3},
          "showNotesToChild":"yes"}]
        """#
        let child = KidsMode.decodeProfiles(json)?.first
        XCTAssertEqual(child?.notes.map(\.id), ["ok"])
        XCTAssertEqual(child?.notes.first?.category, .other)
        XCTAssertEqual(child?.notes.first?.text, "")
        XCTAssertEqual(child?.notes.first?.createdAt, 5)
        XCTAssertEqual(child?.sessions.map(\.id), ["t", "s"], "no id = dropped; the rest sort by date")
        XCTAssertEqual(child?.sessions.first?.verdict, .needsWork, "unknown verdicts read as needs work")
        XCTAssertEqual(child?.sessions.first?.date, 0)
        XCTAssertEqual(child?.lastPracticed, ["112": 9])
        XCTAssertEqual(child?.showNotesToChild, false)
    }

    func testBackupRoundTripCarriesTheNewFieldsAtVersionOne() throws {
        var child = KidsProfile(id: "a", name: "A", age: 7, stars: ["112": 2], createdAt: 1)
        child.addNote(surah: 112, ayah: 4, category: .memorization, text: "Again tomorrow",
                      id: "n", now: t0)
        child.setNoteResolved(id: "n", true, now: t0.addingTimeInterval(30))
        child.logSession(surah: 112, verdict: .clean, id: "s", now: t0)
        child.showNotesToChild = true
        let backup = KidsBackup(version: 1, profiles: [child], activeProfile: "a", pinHash: "")
        let data = try backup.encoded()
        let top = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(top["version"] as? Int, 1)
        let parsed = try KidsBackup.parse(data).get()
        XCTAssertEqual(parsed, backup)

        // And merging it on import into a device that already knows the child.
        var onDevice = KidsProfile(id: "a", name: "A", age: 7)
        onDevice.addNote(surah: 1, ayah: 1, category: .other, id: "device-only", now: t0)
        let merged = KidsRoster(single: onDevice)
            .mergingImported(parsed.profiles, activeId: parsed.activeProfile).active
        XCTAssertEqual(Set(merged.notes.map(\.id)), ["n", "device-only"])
        XCTAssertEqual(merged.notes.first { $0.id == "n" }?.resolvedAt, 1_700_000_030)
        XCTAssertEqual(merged.sessions.map(\.id), ["s"])
        XCTAssertTrue(merged.showNotesToChild)
    }

    func testAVersionOneFileWithoutTheNewFieldsStillImports() throws {
        let file = #"""
        {"version":1,"activeProfile":"a","pinHash":"",
         "profiles":[{"id":"a","name":"Sara","age":6,"stars":{"112":3},
                      "listenMode":true,"createdAt":1700000000}]}
        """#
        let backup = try KidsBackup.parse(Data(file.utf8)).get()
        let child = try XCTUnwrap(backup.profiles.first)
        XCTAssertEqual(child.name, "Sara")
        XCTAssertEqual(child.stars, ["112": 3])
        XCTAssertEqual(child.notes, [])
        XCTAssertEqual(child.sessions, [])
        XCTAssertEqual(child.lastPracticed, [:])
        XCTAssertFalse(child.showNotesToChild)
    }

    // MARK: Parent unlock

    func testParentUnlockLastsTenMinutes() {
        var unlock = KidsParentUnlock()
        XCTAssertFalse(unlock.isUnlocked(now: t0))
        unlock.unlock(now: t0)
        XCTAssertTrue(unlock.isUnlocked(now: t0.addingTimeInterval(599)))
        XCTAssertFalse(unlock.isUnlocked(now: t0.addingTimeInterval(600)))
    }
}
