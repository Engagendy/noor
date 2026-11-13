import DesignSystem
import Foundation

// MARK: - Profile

/// One child: their name, their age (which drives the surah set, text size
/// and repeats — see `KidsMode`), their own star ledger and their own
/// listen/memorise choice.
///
/// The JSON shape is shared with Android, the iCloud KV mirror and the
/// export file, so the coding keys below are a contract:
/// `{"id","name","age","stars":{"112":3},"listenMode","createdAt",
///   "notes":[…],"sessions":[…],"lastPracticed":{"112":<unix s>},
///   "showNotesToChild":false,"readerLayout":"flow","repeats":3}`
/// with every time in whole unix seconds. The last four fields (the
/// parent's notes and listening log, see `KidsNotes.swift`) are optional on
/// read, so files and iCloud values written before they existed still load.
/// `readerLayout` ("flow" | "ayah") is optional too, and is written only once
/// the child (10–12) has picked a layout — absent means the band default.
/// `repeats` (1…10) is optional the same way: written only once someone has
/// set how many times each ayah plays in Memorise; absent = the age band's.
struct KidsProfile: Codable, Equatable, Identifiable, Hashable {
    var id: String
    var name: String
    var age: Int
    /// Surah id (as a string, the JSON object key) → stars 0…3.
    var stars: [String: Int]
    var listenMode: Bool
    var createdAt: Int
    /// The parent's notes on this child's ayat (open and resolved).
    var notes: [KidsNote]
    /// The "Recited to me" log, oldest first.
    var sessions: [KidsSession]
    /// Surah id (string key) → unix seconds of the last practice: a star,
    /// a completed surah, or a logged session.
    var lastPracticed: [String: Int]
    /// When true the kids reader shows a quiet dot on ayat with open notes.
    var showNotesToChild: Bool
    /// The kids reader layout this child last chose; nil = the age band's
    /// default (see `KidsMode.readerLayout(for:)`). Unknown values read as nil.
    var readerLayout: KidsReaderLayout?
    /// Times each ayah plays in Memorise, when set by hand; nil = the age
    /// band's count (`KidsMode.repeatCount(age:)`). Out-of-range reads as nil.
    var repeats: Int?

    init(id: String = UUID().uuidString.lowercased(), name: String, age: Int,
         stars: [String: Int] = [:], listenMode: Bool = false,
         createdAt: Int = Int(Date().timeIntervalSince1970),
         notes: [KidsNote] = [], sessions: [KidsSession] = [],
         lastPracticed: [String: Int] = [:], showNotesToChild: Bool = false,
         readerLayout: KidsReaderLayout? = nil) {
        self.id = id
        self.name = name
        self.age = KidsMode.clampAge(age)
        self.stars = KidsProfile.sanitizedStars(stars)
        self.listenMode = listenMode
        self.createdAt = createdAt
        self.notes = notes
        self.sessions = sessions
        self.lastPracticed = KidsProfile.sanitizedPracticed(lastPracticed)
        self.showNotesToChild = showNotesToChild
        self.readerLayout = readerLayout
        sanitizeLog()
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, age, stars, listenMode, createdAt
        case notes, sessions, lastPracticed, showNotesToChild, readerLayout, repeats
    }

    /// Tolerant on purpose: a file written by another build (or another
    /// platform) that leaves out an optional field, or writes `createdAt`
    /// as a double, must still import. `id` and `name` are required.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        age = KidsMode.clampAge((try? c.decode(Int.self, forKey: .age)) ?? KidsMode.defaultAge)
        stars = KidsProfile.sanitizedStars((try? c.decode([String: Int].self, forKey: .stars)) ?? [:])
        listenMode = (try? c.decode(Bool.self, forKey: .listenMode)) ?? false
        if let seconds = try? c.decode(Int.self, forKey: .createdAt) {
            createdAt = seconds
        } else if let seconds = try? c.decode(Double.self, forKey: .createdAt) {
            createdAt = Int(seconds)
        } else {
            createdAt = 0
        }
        // One bad note or session (another build's unknown verdict, a
        // missing id) is dropped on its own; it never sinks the child.
        notes = ((try? c.decode([KidsLossy<KidsNote>].self, forKey: .notes)) ?? [])
            .compactMap(\.value)
        sessions = ((try? c.decode([KidsLossy<KidsSession>].self, forKey: .sessions)) ?? [])
            .compactMap(\.value)
        if let whole = try? c.decode([String: Int].self, forKey: .lastPracticed) {
            lastPracticed = KidsProfile.sanitizedPracticed(whole)
        } else if let fractional = try? c.decode([String: Double].self, forKey: .lastPracticed) {
            lastPracticed = KidsProfile.sanitizedPracticed(fractional.mapValues { Int($0) })
        } else {
            lastPracticed = [:]
        }
        showNotesToChild = (try? c.decode(Bool.self, forKey: .showNotesToChild)) ?? false
        readerLayout = (try? c.decode(String.self, forKey: .readerLayout))
            .flatMap(KidsReaderLayout.init(rawValue:))
        repeats = (try? c.decode(Int.self, forKey: .repeats))
            .flatMap { KidsMode.repeatsRange.contains($0) ? $0 : nil }
        sanitizeLog()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(age, forKey: .age)
        try c.encode(stars, forKey: .stars)
        try c.encode(listenMode, forKey: .listenMode)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(notes, forKey: .notes)
        try c.encode(sessions, forKey: .sessions)
        try c.encode(lastPracticed, forKey: .lastPracticed)
        try c.encode(showNotesToChild, forKey: .showNotesToChild)
        try c.encodeIfPresent(readerLayout?.rawValue, forKey: .readerLayout)
        try c.encodeIfPresent(repeats, forKey: .repeats)
    }

    /// Drops keys that are not surah ids and clamps every count to 0…3.
    static func sanitizedStars(_ raw: [String: Int]) -> [String: Int] {
        raw.reduce(into: [String: Int]()) { result, pair in
            guard let surahId = Int(pair.key), (1...114).contains(surahId) else { return }
            result[String(surahId)] = min(max(pair.value, 0), KidsMode.maxStars)
        }
    }

    // MARK: Pure rules on one profile

    var allStars: [Int: Int] {
        stars.reduce(into: [Int: Int]()) { result, pair in
            if let surahId = Int(pair.key) { result[surahId] = pair.value }
        }
    }

    func stars(surahId: Int) -> Int { stars[String(surahId)] ?? 0 }

    var totalStars: Int { stars.values.reduce(0, +) }

    /// One completed play = one star, up to three. A completed play is
    /// practice even once the stars are full, so `lastPracticed` moves too.
    @discardableResult
    mutating func awardStar(surahId: Int, now: Date = Date()) -> Int {
        let updated = min(stars(surahId: surahId) + 1, KidsMode.maxStars)
        stars[String(surahId)] = updated
        markPracticed(surahId: surahId, now: now)
        return updated
    }

    /// The per-surah best of two ledgers — used when two copies of the same
    /// child meet (iCloud), so a star earned on either device is never lost.
    static func maxStars(_ a: [String: Int], _ b: [String: Int]) -> [String: Int] {
        a.merging(b) { max($0, $1) }
    }
}

// MARK: - Roster

/// Every child plus which one is active. A value type with all the CRUD
/// invariants, so they can be tested without any storage:
/// - there is ALWAYS at least one profile;
/// - `activeId` always names one of them;
/// - ids are unique;
/// - names are trimmed, non-empty and at most `maxNameLength` characters.
struct KidsRoster: Equatable {
    static let maxNameLength = 40

    private(set) var profiles: [KidsProfile]
    private(set) var activeId: String

    /// `profiles` must not be empty; duplicate ids keep the first copy and
    /// an unknown `activeId` falls back to the first child.
    init?(profiles: [KidsProfile], activeId: String?) {
        var seen = Set<String>()
        let unique = profiles.filter { seen.insert($0.id).inserted }
        guard let first = unique.first else { return nil }
        self.profiles = unique
        if let activeId, unique.contains(where: { $0.id == activeId }) {
            self.activeId = activeId
        } else {
            self.activeId = first.id
        }
    }

    init(single profile: KidsProfile) {
        profiles = [profile]
        activeId = profile.id
    }

    var active: KidsProfile {
        profiles.first { $0.id == activeId } ?? profiles[0]
    }

    func profile(id: String) -> KidsProfile? { profiles.first { $0.id == id } }

    /// Trimmed and capped, or nil when nothing is left.
    static func sanitizedName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxNameLength))
    }

    /// Adds a child (not activated). Nil when the name is blank.
    @discardableResult
    mutating func add(name: String, age: Int,
                      id: String = UUID().uuidString.lowercased(),
                      now: Date = Date()) -> KidsProfile? {
        guard let clean = Self.sanitizedName(name), profile(id: id) == nil else { return nil }
        let profile = KidsProfile(id: id, name: clean, age: age,
                                  createdAt: Int(now.timeIntervalSince1970))
        profiles.append(profile)
        return profile
    }

    @discardableResult
    mutating func rename(id: String, to name: String) -> Bool {
        guard let clean = Self.sanitizedName(name),
              let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        profiles[index].name = clean
        return true
    }

    @discardableResult
    mutating func setAge(id: String, age: Int) -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        profiles[index].age = KidsMode.clampAge(age)
        return true
    }

    /// The last child can never be deleted (returns false — offer a rename
    /// instead). Deleting the active child activates the first remaining.
    @discardableResult
    mutating func delete(id: String) -> Bool {
        guard profiles.count > 1,
              let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        profiles.remove(at: index)
        if activeId == id { activeId = profiles[0].id }
        return true
    }

    @discardableResult
    mutating func activate(id: String) -> Bool {
        guard profile(id: id) != nil else { return false }
        activeId = id
        return true
    }

    mutating func updateActive(_ change: (inout KidsProfile) -> Void) {
        update(id: activeId, change)
    }

    /// Changes one child (the parent screens edit any child, not only the
    /// active one). The same invariants are re-applied afterwards.
    @discardableResult
    mutating func update(id: String, _ change: (inout KidsProfile) -> Void) -> Bool {
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return false }
        change(&profiles[index])
        profiles[index].age = KidsMode.clampAge(profiles[index].age)
        profiles[index].stars = KidsProfile.sanitizedStars(profiles[index].stars)
        profiles[index].lastPracticed = KidsProfile.sanitizedPracticed(profiles[index].lastPracticed)
        profiles[index].sanitizeLog()
        return true
    }

    /// Import merge: by id, the imported copy wins (name, age, stars,
    /// settings) — except the parent's log, which is merged so nothing
    /// written on this device is lost: notes and sessions by id,
    /// `lastPracticed` by the later time. Children only on this device are
    /// kept; the file's active child becomes active when given.
    func mergingImported(_ imported: [KidsProfile], activeId importedActive: String?) -> KidsRoster {
        var merged = profiles
        for profile in imported {
            if let index = merged.firstIndex(where: { $0.id == profile.id }) {
                merged[index] = profile.mergingLog(from: merged[index])
            } else {
                merged.append(profile)
            }
        }
        let active = importedActive.flatMap { id in merged.contains { $0.id == id } ? id : nil }
            ?? activeId
        return KidsRoster(profiles: merged, activeId: active) ?? self
    }

    /// iCloud merge: the remote list decides WHO exists (so a deletion on
    /// one device sticks), but a child present on both keeps the best star
    /// count per surah from either copy, and the union of both copies'
    /// notes and sessions (see `KidsProfile.mergingLog`).
    func mergingRemote(_ remote: [KidsProfile], activeId remoteActive: String?) -> KidsRoster {
        guard !remote.isEmpty else { return self }
        let merged = remote.map { incoming -> KidsProfile in
            guard let local = profile(id: incoming.id) else { return incoming }
            var copy = incoming.mergingLog(from: local)
            copy.stars = KidsProfile.maxStars(local.stars, incoming.stars)
            return copy
        }
        let preferred = remoteActive.flatMap { id in merged.contains { $0.id == id } ? id : nil }
            ?? activeId
        return KidsRoster(profiles: merged, activeId: preferred) ?? self
    }
}

// MARK: - Storage (identical keys on Android)

extension KidsMode {
    /// JSON array string of `KidsProfile`.
    static let profilesKey = "kids.profiles"
    /// The active profile's id.
    static let activeProfileKey = "kids.activeProfile"
    /// Local-only: true once this device holds kids data worth sending to
    /// iCloud (a user change, a legacy migration or a pull). A freshly
    /// bootstrapped "My child" is NOT — pushing it from a new install
    /// would overwrite the family's real profiles before they download.
    static let cloudReadyKey = "kids.cloudReady"

    /// The localized default name, in the app's own interface language
    /// (not the process language — see RootView).
    static func localizedDefaultName() -> String {
        String(localized: "My child", locale: NoorLanguage.current.locale)
    }

    static func decodeProfiles(_ raw: String?) -> [KidsProfile]? {
        guard let raw, let data = raw.data(using: .utf8),
              let profiles = try? JSONDecoder().decode([KidsProfile].self, from: data),
              !profiles.isEmpty else { return nil }
        return profiles
    }

    static func encodeProfiles(_ profiles: [KidsProfile]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(profiles),
              let string = String(data: data, encoding: .utf8) else { return "[]" }
        return string
    }

    /// The roster, migrating ONCE on first access:
    /// - `kids.profiles` present → read it;
    /// - absent but any legacy key (`kids.age`, `kids.stars`,
    ///   `kids.listenMode`) present → one profile built from them, named
    ///   the localized "My child", made active. The legacy keys are left
    ///   in place and never written again;
    /// - nothing at all → one default profile (age 7, no stars).
    static func roster(defaults: UserDefaults = .standard,
                       defaultName: () -> String = localizedDefaultName,
                       now: Date = Date()) -> KidsRoster {
        let active = defaults.string(forKey: activeProfileKey)
        if let profiles = decodeProfiles(defaults.string(forKey: profilesKey)),
           let roster = KidsRoster(profiles: profiles, activeId: active) {
            return roster
        }
        let hasLegacy = [ageKey, starsKey, listenModeKey]
            .contains { defaults.object(forKey: $0) != nil }
        let legacyStars = (defaults.dictionary(forKey: starsKey) as? [String: Int]) ?? [:]
        let profile = KidsProfile(
            name: defaultName(),
            age: (defaults.object(forKey: ageKey) as? Int) ?? defaultAge,
            stars: legacyStars,
            listenMode: defaults.bool(forKey: listenModeKey),
            createdAt: Int(now.timeIntervalSince1970))
        let roster = KidsRoster(single: profile)
        write(roster, defaults: defaults)
        // Migrated legacy progress is real data and may go to iCloud; a
        // bare default must not (see `cloudReadyKey`).
        if hasLegacy { defaults.set(true, forKey: cloudReadyKey) }
        return roster
    }

    private static func write(_ roster: KidsRoster, defaults: UserDefaults) {
        defaults.set(encodeProfiles(roster.profiles), forKey: profilesKey)
        defaults.set(roster.activeId, forKey: activeProfileKey)
    }

    /// Persists a user change and mirrors it to iCloud.
    static func save(_ roster: KidsRoster, defaults: UserDefaults = .standard) {
        write(roster, defaults: defaults)
        defaults.set(true, forKey: cloudReadyKey)
        if defaults == .standard { CloudSync.pushLocal() }
    }

    /// Read–modify–write of the stored roster.
    @discardableResult
    static func updateRoster<T>(defaults: UserDefaults = .standard,
                                _ change: (inout KidsRoster) -> T) -> T {
        var roster = roster(defaults: defaults)
        let result = change(&roster)
        save(roster, defaults: defaults)
        return result
    }

    static func activeProfile(defaults: UserDefaults = .standard) -> KidsProfile {
        roster(defaults: defaults).active
    }
}

// MARK: - Export / import file

/// `noor-kids-<date>.json`:
/// `{"version":1,"profiles":[…],"activeProfile":"…","pinHash":"…"}`.
/// Plain JSON — the PIN only ever travels as its salted hash.
struct KidsBackup: Codable, Equatable {
    static let currentVersion = 1

    var version: Int
    var profiles: [KidsProfile]
    var activeProfile: String
    var pinHash: String

    enum ImportError: Error, Equatable {
        case unreadable
        case unsupportedVersion
        case noProfiles
        case badPinHash
    }

    static func current(defaults: UserDefaults = .standard) -> KidsBackup {
        let roster = KidsMode.roster(defaults: defaults)
        return KidsBackup(version: currentVersion, profiles: roster.profiles,
                          activeProfile: roster.activeId,
                          pinHash: KidsPin.storedHash(defaults: defaults) ?? "")
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Validates `version` and shape before anything is touched.
    static func parse(_ data: Data) -> Result<KidsBackup, ImportError> {
        struct Header: Decodable { let version: Int? }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else {
            return .failure(.unreadable)
        }
        guard header.version == currentVersion else { return .failure(.unsupportedVersion) }
        struct Loose: Decodable {
            let profiles: [KidsProfile]
            let activeProfile: String?
            let pinHash: String?
        }
        guard let loose = try? JSONDecoder().decode(Loose.self, from: data) else {
            return .failure(.unreadable)
        }
        let valid = loose.profiles.compactMap { profile -> KidsProfile? in
            guard !profile.id.isEmpty, let name = KidsRoster.sanitizedName(profile.name) else { return nil }
            var copy = profile
            copy.name = name
            return copy
        }
        guard !valid.isEmpty else { return .failure(.noProfiles) }
        let pin = loose.pinHash ?? ""
        guard pin.isEmpty || KidsPin.isWellFormedHash(pin) else { return .failure(.badPinHash) }
        return .success(KidsBackup(version: currentVersion, profiles: valid,
                                   activeProfile: loose.activeProfile ?? "", pinHash: pin))
    }

    /// `noor-kids-2026-10-25.json` — ASCII digits whatever the UI locale.
    static func fileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return "noor-kids-\(formatter.string(from: date)).json"
    }

    /// Writes the current backup to a fresh temporary file for sharing.
    static func writeTemporaryFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kids-export", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName())
        try current().encoded().write(to: url, options: .atomic)
        return url
    }
}
