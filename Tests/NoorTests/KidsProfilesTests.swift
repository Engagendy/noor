import XCTest
@testable import Noor

/// Kids profiles (migration, CRUD invariants, merges, backup file) and the
/// parent PIN hash. No Quranic text is involved anywhere here.
final class KidsProfilesTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "KidsProfilesTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func roster() -> KidsRoster {
        KidsMode.roster(defaults: defaults, defaultName: { "Child" })
    }

    // MARK: Migration

    func testLegacyKeysMigrateIntoOneActiveProfileOnce() {
        defaults.set(5, forKey: KidsMode.ageKey)
        defaults.set(["112": 3, "113": 1, "bogus": 2, "1": 9], forKey: KidsMode.starsKey)
        defaults.set(true, forKey: KidsMode.listenModeKey)

        let migrated = roster()
        XCTAssertEqual(migrated.profiles.count, 1)
        let child = migrated.active
        XCTAssertEqual(child.name, "Child")
        XCTAssertEqual(child.age, 5)
        XCTAssertEqual(child.stars, ["112": 3, "113": 1, "1": 3])
        XCTAssertTrue(child.listenMode)
        XCTAssertEqual(defaults.string(forKey: KidsMode.activeProfileKey), child.id)
        XCTAssertNotNil(defaults.string(forKey: KidsMode.profilesKey))
        XCTAssertTrue(defaults.bool(forKey: KidsMode.cloudReadyKey))

        // Legacy keys are left in place, and a second read does not re-migrate.
        XCTAssertEqual(defaults.integer(forKey: KidsMode.ageKey), 5)
        defaults.set(11, forKey: KidsMode.ageKey)
        XCTAssertEqual(roster(), migrated)
    }

    func testLegacyAgeClampsDuringMigration() {
        defaults.set(99, forKey: KidsMode.ageKey)
        XCTAssertEqual(roster().active.age, 12)
    }

    func testNoLegacyDataGivesOneDefaultChildNotMarkedForCloud() {
        let fresh = roster()
        XCTAssertEqual(fresh.profiles.count, 1)
        XCTAssertEqual(fresh.active.age, KidsMode.defaultAge)
        XCTAssertTrue(fresh.active.stars.isEmpty)
        XCTAssertFalse(defaults.bool(forKey: KidsMode.cloudReadyKey))
    }

    func testWritesGoThroughTheActiveProfileOnly() {
        KidsMode.awardStar(surahId: 112, defaults: defaults)
        KidsMode.setListenMode(true, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: KidsMode.starsKey))
        XCTAssertNil(defaults.object(forKey: KidsMode.listenModeKey))
        XCTAssertEqual(roster().active.stars(surahId: 112), 1)
    }

    // MARK: JSON contract

    func testProfileJSONUsesTheSharedKeys() throws {
        let profile = KidsProfile(id: "abc", name: "Sara", age: 7,
                                  stars: ["112": 3], listenMode: false, createdAt: 1_700_000_000)
        let json = KidsMode.encodeProfiles([profile])
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]).first
        XCTAssertEqual(Set(object?.keys ?? [:].keys),
                       ["id", "name", "age", "stars", "listenMode", "createdAt",
                        "notes", "sessions", "lastPracticed", "showNotesToChild"])
        XCTAssertEqual(object?["createdAt"] as? Int, 1_700_000_000)
        XCTAssertEqual(KidsMode.decodeProfiles(json), [profile])
    }

    func testDecodingIsTolerantOfMissingOptionalFields() {
        let json = #"[{"id":"x","name":"Omar","createdAt":1700000000.5}]"#
        let decoded = KidsMode.decodeProfiles(json)?.first
        XCTAssertEqual(decoded?.age, KidsMode.defaultAge)
        XCTAssertEqual(decoded?.stars, [:])
        XCTAssertEqual(decoded?.listenMode, false)
        XCTAssertEqual(decoded?.createdAt, 1_700_000_000)
    }

    // MARK: Reader layout (per child)

    func testReaderLayoutRoundTripsUnderTheSharedKey() throws {
        let profile = KidsProfile(id: "r", name: "Maryam", age: 11, createdAt: 1,
                                  readerLayout: .ayah)
        let json = KidsMode.encodeProfiles([profile])
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]).first
        XCTAssertEqual(object?["readerLayout"] as? String, "ayah")
        XCTAssertEqual(KidsMode.decodeProfiles(json), [profile])

        let flow = #"[{"id":"f","name":"Ali","age":10,"readerLayout":"flow"}]"#
        XCTAssertEqual(KidsMode.decodeProfiles(flow)?.first?.readerLayout, .flow)
    }

    func testReaderLayoutIsOptionalAndToleratesUnknownValues() throws {
        let absent = KidsProfile(id: "n", name: "Noor", age: 11, createdAt: 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: Data(KidsMode.encodeProfiles([absent]).utf8)) as? [[String: Any]]).first
        XCTAssertNil(object?["readerLayout"], "not written until the child picks one")

        let odd = #"[{"id":"o","name":"Omar","age":11,"readerLayout":"pages"}]"#
        let decoded = try XCTUnwrap(KidsMode.decodeProfiles(odd)?.first)
        XCTAssertNil(decoded.readerLayout)
        XCTAssertEqual(KidsMode.readerLayout(for: decoded), .flow)
    }

    func testReaderLayoutDefaultsPerAgeBand() {
        for age in 4...9 {
            let child = KidsProfile(name: "A", age: age, readerLayout: .flow)
            XCTAssertEqual(KidsMode.readerLayout(for: child), .ayah,
                           "age \(age) is always ayah by ayah")
        }
        for age in 10...12 {
            XCTAssertEqual(KidsMode.readerLayout(for: KidsProfile(name: "A", age: age)), .flow)
            XCTAssertEqual(KidsMode.readerLayout(for: KidsProfile(name: "A", age: age,
                                                                  readerLayout: .ayah)), .ayah)
        }
    }

    func testReaderLayoutIsStoredPerChild() throws {
        var roster = KidsMode.roster(defaults: defaults, defaultName: { "A" })
        let second = try XCTUnwrap(roster.add(name: "B", age: 11, id: "b"))
        KidsMode.save(roster, defaults: defaults)
        KidsMode.updateProfile(id: second.id, defaults: defaults) { $0.readerLayout = .ayah }
        roster = KidsMode.roster(defaults: defaults)
        XCTAssertEqual(roster.profile(id: "b")?.readerLayout, .ayah)
        XCTAssertNil(roster.active.readerLayout, "the other child is untouched")
    }

    // MARK: Child picker on entry

    func testChildPickerOnlyWithMoreThanOneProfile() {
        XCTAssertFalse(KidsMode.needsChildPicker(profileCount: 0))
        XCTAssertFalse(KidsMode.needsChildPicker(profileCount: 1))
        XCTAssertTrue(KidsMode.needsChildPicker(profileCount: 2))
        XCTAssertTrue(KidsMode.needsChildPicker(profileCount: 5))
    }

    func testAgeSheetOnlyForTheUntouchedLoneDefaultChild() throws {
        XCTAssertTrue(KidsMode.needsAgeConfirmation(profileCount: 1, cloudReady: false))
        XCTAssertFalse(KidsMode.needsAgeConfirmation(profileCount: 1, cloudReady: true))
        XCTAssertFalse(KidsMode.needsAgeConfirmation(profileCount: 2, cloudReady: false))

        XCTAssertTrue(KidsMode.needsAgeConfirmation(defaults: defaults), "fresh install")
        KidsMode.setAge(9, defaults: defaults)
        XCTAssertFalse(KidsMode.needsAgeConfirmation(defaults: defaults), "edited once")
    }

    // MARK: CRUD invariants

    func testAddRenameAgeAndActivate() throws {
        var r = KidsRoster(single: KidsProfile(id: "a", name: "A", age: 7))
        XCTAssertNil(r.add(name: "   ", age: 6), "blank names are refused")
        let b = try XCTUnwrap(r.add(name: "  Bilal  ", age: 30, id: "b"))
        XCTAssertEqual(b.name, "Bilal")
        XCTAssertEqual(b.age, 12)
        XCTAssertEqual(r.activeId, "a", "adding does not switch child")
        XCTAssertNil(r.add(name: "Dup", age: 5, id: "b"), "ids stay unique")

        XCTAssertTrue(r.rename(id: "b", to: String(repeating: "x", count: 99)))
        XCTAssertEqual(r.profile(id: "b")?.name.count, KidsRoster.maxNameLength)
        XCTAssertFalse(r.rename(id: "b", to: ""))
        XCTAssertTrue(r.setAge(id: "b", age: 2))
        XCTAssertEqual(r.profile(id: "b")?.age, 4)

        XCTAssertTrue(r.activate(id: "b"))
        XCTAssertEqual(r.active.id, "b")
        XCTAssertFalse(r.activate(id: "missing"))
        XCTAssertEqual(r.active.id, "b")
    }

    func testTheLastChildCanNeverBeDeleted() {
        var r = KidsRoster(single: KidsProfile(id: "a", name: "A", age: 7))
        XCTAssertFalse(r.delete(id: "a"))
        XCTAssertEqual(r.profiles.count, 1)
    }

    func testDeletingTheActiveChildActivatesAnother() {
        var r = KidsRoster(single: KidsProfile(id: "a", name: "A", age: 7))
        r.add(name: "B", age: 8, id: "b")
        r.activate(id: "b")
        XCTAssertTrue(r.delete(id: "b"))
        XCTAssertEqual(r.activeId, "a")
        XCTAssertEqual(r.profiles.map(\.id), ["a"])
    }

    func testStarsAreSeparatePerChild() {
        KidsMode.updateRoster(defaults: defaults) { $0.add(name: "B", age: 5, id: "b") }
        KidsMode.awardStar(surahId: 112, defaults: defaults)
        KidsMode.updateRoster(defaults: defaults) { $0.activate(id: "b") }
        XCTAssertEqual(KidsMode.stars(surahId: 112, defaults: defaults), 0)
        KidsMode.awardStar(surahId: 113, defaults: defaults)
        XCTAssertEqual(KidsMode.totalStars(defaults: defaults), 1)
        XCTAssertEqual(KidsMode.age(defaults: defaults), 5)
    }

    func testRosterRepairsDuplicatesAndUnknownActive() {
        let a = KidsProfile(id: "a", name: "A", age: 7)
        let r = KidsRoster(profiles: [a, KidsProfile(id: "a", name: "Copy", age: 9)], activeId: "zzz")
        XCTAssertEqual(r?.profiles, [a])
        XCTAssertEqual(r?.activeId, "a")
        XCTAssertNil(KidsRoster(profiles: [], activeId: nil))
    }

    // MARK: Merges

    func testImportMergeByIdImportedWins() {
        var r = KidsRoster(single: KidsProfile(id: "a", name: "Local", age: 7, stars: ["112": 3]))
        r.add(name: "Only here", age: 6, id: "c")
        let imported = [KidsProfile(id: "a", name: "From file", age: 9, stars: ["1": 1]),
                        KidsProfile(id: "b", name: "New", age: 5)]
        let merged = r.mergingImported(imported, activeId: "b")
        XCTAssertEqual(merged.profiles.map(\.id), ["a", "c", "b"])
        XCTAssertEqual(merged.profile(id: "a")?.name, "From file")
        XCTAssertEqual(merged.profile(id: "a")?.stars, ["1": 1])
        XCTAssertEqual(merged.activeId, "b")
    }

    func testRemoteMergeKeepsBestStarsAndRemoteMembership() {
        var r = KidsRoster(single: KidsProfile(id: "a", name: "A", age: 7, stars: ["112": 3, "113": 1]))
        r.add(name: "Deleted elsewhere", age: 6, id: "gone")
        let remote = [KidsProfile(id: "a", name: "A", age: 8, stars: ["113": 2, "114": 1])]
        let merged = r.mergingRemote(remote, activeId: nil)
        XCTAssertEqual(merged.profiles.map(\.id), ["a"])
        XCTAssertEqual(merged.active.stars, ["112": 3, "113": 2, "114": 1])
        XCTAssertEqual(merged.active.age, 8)
    }

    // MARK: Backup file

    func testBackupRoundTripAndValidation() throws {
        let backup = KidsBackup(version: 1,
                                profiles: [KidsProfile(id: "a", name: "A", age: 7, stars: ["112": 2])],
                                activeProfile: "a",
                                pinHash: KidsPin.makeHash(pin: "1234")!)
        let data = try backup.encoded()
        let top = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(top.keys), ["version", "profiles", "activeProfile", "pinHash"])
        XCTAssertEqual(try KidsBackup.parse(data).get(), backup)

        XCTAssertEqual(KidsBackup.parse(Data(#"{"version":2,"profiles":[]}"#.utf8)),
                       .failure(.unsupportedVersion))
        XCTAssertEqual(KidsBackup.parse(Data(#"{"version":1,"profiles":[]}"#.utf8)),
                       .failure(.noProfiles))
        XCTAssertEqual(KidsBackup.parse(Data("not json".utf8)), .failure(.unreadable))
        XCTAssertEqual(KidsBackup.parse(Data(
            #"{"version":1,"profiles":[{"id":"a","name":"A"}],"pinHash":"nope"}"#.utf8)),
                       .failure(.badPinHash))
    }

    func testBackupFileNameUsesAsciiDate() {
        let date = Date(timeIntervalSince1970: 1_761_350_400) // 2025-10-25 UTC
        XCTAssertTrue(KidsBackup.fileName(date: date).hasPrefix("noor-kids-2025-10-2"))
        XCTAssertTrue(KidsBackup.fileName(date: date).hasSuffix(".json"))
    }

    // MARK: PIN

    func testPinHashFormatAndVerify() throws {
        let salt: [UInt8] = Array(0..<16)
        let hash = try XCTUnwrap(KidsPin.makeHash(pin: "4821", salt: salt))
        let parts = hash.split(separator: ":")
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(String(parts[0]), "000102030405060708090a0b0c0d0e0f")
        XCTAssertEqual(parts[1].count, 64)
        XCTAssertTrue(KidsPin.isWellFormedHash(hash))
        XCTAssertTrue(KidsPin.verify(pin: "4821", against: hash))
        XCTAssertTrue(KidsPin.verify(pin: "٤٨٢١", against: hash), "Arabic-Indic digits fold")
        XCTAssertFalse(KidsPin.verify(pin: "4822", against: hash))
        XCTAssertFalse(KidsPin.verify(pin: "4821", against: "garbage"))
        XCTAssertNotEqual(KidsPin.makeHash(pin: "4821"), KidsPin.makeHash(pin: "4821"),
                          "random salt per hash")
    }

    func testPinMustBeFourToSixDigits() {
        XCTAssertNil(KidsPin.makeHash(pin: "123"))
        XCTAssertNil(KidsPin.makeHash(pin: "1234567"))
        XCTAssertNil(KidsPin.makeHash(pin: "12a4"))
        XCTAssertNotNil(KidsPin.makeHash(pin: "123456"))
    }

    func testTextualSaltPlusPinHashIsAlsoAccepted() {
        let saltHex = "abcdef0123456789abcdef0123456789"
        let stored = "\(saltHex):\(KidsPin.textualDigest(saltHex: saltHex, pin: "2580"))"
        XCTAssertTrue(KidsPin.verify(pin: "2580", against: stored))
        XCTAssertFalse(KidsPin.verify(pin: "0852", against: stored))
    }

    func testStoredPinSetCheckAndRemove() {
        XCTAssertFalse(KidsPin.isSet(defaults: defaults, keychain: false))
        XCTAssertTrue(KidsPin.setPin("9090", defaults: defaults, keychain: false))
        XCTAssertTrue(KidsPin.check("9090", defaults: defaults, keychain: false))
        XCTAssertFalse(KidsPin.check("0909", defaults: defaults, keychain: false))
        KidsPin.store(nil, defaults: defaults, keychain: false)
        XCTAssertFalse(KidsPin.isSet(defaults: defaults, keychain: false))
        XCTAssertEqual(defaults.string(forKey: KidsPin.hashKey), "", "removal syncs as empty")
    }

    func testFiveWrongAttemptsLockForThirtySeconds() {
        var attempts = KidsPinAttempts()
        let start = Date(timeIntervalSince1970: 1000)
        for _ in 0..<4 { attempts.recordFailure(now: start) }
        XCTAssertFalse(attempts.isLocked(now: start))
        attempts.recordFailure(now: start)
        XCTAssertTrue(attempts.isLocked(now: start))
        XCTAssertEqual(attempts.secondsRemaining(now: start), 30)
        XCTAssertTrue(attempts.isLocked(now: start.addingTimeInterval(29)))
        XCTAssertFalse(attempts.isLocked(now: start.addingTimeInterval(30)))
        attempts.recordSuccess()
        XCTAssertEqual(attempts, KidsPinAttempts())

        attempts.recordFailure(now: start)
        attempts.save(defaults: defaults)
        XCTAssertEqual(KidsPinAttempts.load(defaults: defaults).failures, 1)
    }
}
