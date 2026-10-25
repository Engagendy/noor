import Foundation

// MARK: - Parent notes

/// A parent's note on one ayah of one child's recitation. Never contains
/// Quranic text — only a surah/ayah reference and the parent's own words.
///
/// JSON (shared with Android, the iCloud mirror and the export file):
/// `{"id":"<uuid>","surah":112,"ayah":2,"category":"tajweed","text":"",
///   "createdAt":<unix s>,"resolvedAt":<unix s, absent while open>}`
struct KidsNote: Codable, Equatable, Identifiable, Hashable {
    enum Category: String, Codable, CaseIterable, Hashable {
        case memorization, tajweed, pronunciation, fluency, other
    }

    /// Same cap as Android; keeps a family's roster inside iCloud KV's 1 MB.
    static let maxTextLength = 2000

    var id: String
    var surah: Int
    var ayah: Int
    var category: Category
    var text: String
    var createdAt: Int
    var resolvedAt: Int?

    var isOpen: Bool { resolvedAt == nil }

    init(id: String = UUID().uuidString.lowercased(), surah: Int, ayah: Int,
         category: Category = .memorization, text: String = "",
         createdAt: Int = Int(Date().timeIntervalSince1970), resolvedAt: Int? = nil) {
        self.id = id
        self.surah = surah
        self.ayah = ayah
        self.category = category
        self.text = KidsNote.sanitizedText(text)
        self.createdAt = createdAt
        self.resolvedAt = resolvedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, surah, ayah, category, text, createdAt, resolvedAt
    }

    /// `id`, `surah` (1…114) and `ayah` (≥ 1) are required; an unknown
    /// category reads as `other`, a missing text as "", fractional seconds
    /// are truncated.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        surah = try c.decode(Int.self, forKey: .surah)
        ayah = try c.decode(Int.self, forKey: .ayah)
        guard !id.isEmpty, (1...114).contains(surah), ayah >= 1 else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c,
                                                   debugDescription: "bad note reference")
        }
        category = (try? c.decode(String.self, forKey: .category))
            .flatMap(Category.init(rawValue:)) ?? .other
        text = KidsNote.sanitizedText((try? c.decode(String.self, forKey: .text)) ?? "")
        createdAt = KidsLog.seconds(c, .createdAt) ?? 0
        resolvedAt = KidsLog.seconds(c, .resolvedAt)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(surah, forKey: .surah)
        try c.encode(ayah, forKey: .ayah)
        try c.encode(category.rawValue, forKey: .category)
        try c.encode(text, forKey: .text)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(resolvedAt, forKey: .resolvedAt)
    }

    static func sanitizedText(_ raw: String) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTextLength))
    }

    /// When two copies of one note meet: the copy touched last wins — its
    /// `resolvedAt` when resolved, else its `createdAt`. On a tie a
    /// resolved copy beats an open one, then `b` (the incoming copy) wins.
    static func newer(_ a: KidsNote, _ b: KidsNote) -> KidsNote {
        let stampA = a.resolvedAt ?? a.createdAt
        let stampB = b.resolvedAt ?? b.createdAt
        if stampA != stampB { return stampA > stampB ? a : b }
        if a.isOpen != b.isOpen { return a.isOpen ? b : a }
        return b
    }
}

// MARK: - "Recited to me" sessions

/// One time the child recited a surah to the parent.
///
/// JSON: `{"id":"<uuid>","surah":112,"date":<unix s>,"verdict":"clean|needsWork"}`
struct KidsSession: Codable, Equatable, Identifiable, Hashable {
    enum Verdict: String, Codable, CaseIterable, Hashable {
        case clean, needsWork
    }

    var id: String
    var surah: Int
    var date: Int
    var verdict: Verdict

    init(id: String = UUID().uuidString.lowercased(), surah: Int,
         date: Int = Int(Date().timeIntervalSince1970), verdict: Verdict) {
        self.id = id
        self.surah = surah
        self.date = date
        self.verdict = verdict
    }

    private enum CodingKeys: String, CodingKey { case id, surah, date, verdict }

    /// `id` and `surah` are required (else the session is dropped — the
    /// caller decodes sessions one by one, see `KidsLossy`). As on Android,
    /// a missing or unknown verdict reads as `needsWork` and a missing
    /// date as 0.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        surah = try c.decode(Int.self, forKey: .surah)
        guard !id.isEmpty, (1...114).contains(surah) else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c,
                                                   debugDescription: "bad session")
        }
        verdict = (try? c.decode(String.self, forKey: .verdict))
            .flatMap(Verdict.init(rawValue:)) ?? .needsWork
        date = KidsLog.seconds(c, .date) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(surah, forKey: .surah)
        try c.encode(date, forKey: .date)
        try c.encode(verdict.rawValue, forKey: .verdict)
    }
}

// MARK: - Decoding helpers

/// Decodes one array element without ever throwing, so a single malformed
/// entry is skipped instead of failing the whole array (and the index
/// always advances, which a bare `try?` on an unkeyed container does not
/// guarantee).
struct KidsLossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

enum KidsLog {
    /// Whole unix seconds from an Int or a Double field.
    static func seconds<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> Int? {
        if let whole = try? c.decode(Int.self, forKey: key) { return whole }
        if let fractional = try? c.decode(Double.self, forKey: key) { return Int(fractional) }
        return nil
    }
}

// MARK: - Progress

/// Where a surah stands for one child.
enum KidsSurahProgress: CaseIterable, Hashable {
    /// Three stars.
    case memorized
    /// One or two stars, or any session or note.
    case inProgress
    case notStarted
}

/// The header numbers of the progress report, over the child's age band.
struct KidsProgressSummary: Equatable {
    var memorized: [Int]
    var inProgress: [Int]
    var notStarted: [Int]
    var openNotes: Int
    /// Unix seconds of the latest "Recited to me" session, if any.
    var lastRecited: Int?
}

// MARK: - Profile rules

extension KidsProfile {
    static func sanitizedPracticed(_ raw: [String: Int]) -> [String: Int] {
        raw.reduce(into: [String: Int]()) { result, pair in
            guard let surahId = Int(pair.key), (1...114).contains(surahId), pair.value > 0 else { return }
            result[String(surahId)] = max(result[String(surahId)] ?? 0, pair.value)
        }
    }

    /// Unique ids (the first copy wins), notes and sessions oldest first.
    /// Sessions are not capped (Android keeps them all, and a cap on one
    /// side only would churn through the iCloud union); at ~80 bytes each,
    /// years of daily sessions stay far inside the KV store's 1 MB.
    mutating func sanitizeLog() {
        var seenNotes = Set<String>()
        notes = notes
            .filter { seenNotes.insert($0.id).inserted }
            .map { note in
                var copy = note
                copy.text = KidsNote.sanitizedText(note.text)
                return copy
            }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        var seenSessions = Set<String>()
        sessions = sessions
            .filter { seenSessions.insert($0.id).inserted }
            .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    // MARK: Practice

    func lastPracticed(surahId: Int) -> Int? { lastPracticed[String(surahId)] }

    /// Only ever moves forward (a clock set back never rewinds it).
    mutating func markPracticed(surahId: Int, now: Date = Date()) {
        guard (1...114).contains(surahId) else { return }
        let seconds = Int(now.timeIntervalSince1970)
        lastPracticed[String(surahId)] = max(lastPracticed[String(surahId)] ?? 0, seconds)
    }

    // MARK: Notes

    func notes(surahId: Int) -> [KidsNote] { notes.filter { $0.surah == surahId } }

    func notes(surahId: Int, ayah: Int) -> [KidsNote] {
        notes.filter { $0.surah == surahId && $0.ayah == ayah }
    }

    var openNotes: [KidsNote] { notes.filter(\.isOpen) }

    func openNoteCount(surahId: Int) -> Int {
        notes.filter { $0.surah == surahId && $0.isOpen }.count
    }

    /// Ayat of this surah with at least one open note (the child's marker).
    func ayatWithOpenNotes(surahId: Int) -> Set<Int> {
        Set(notes.filter { $0.surah == surahId && $0.isOpen }.map(\.ayah))
    }

    @discardableResult
    mutating func addNote(surah: Int, ayah: Int, category: KidsNote.Category,
                          text: String = "", id: String = UUID().uuidString.lowercased(),
                          now: Date = Date()) -> KidsNote? {
        guard (1...114).contains(surah), ayah >= 1, !notes.contains(where: { $0.id == id }) else {
            return nil
        }
        let note = KidsNote(id: id, surah: surah, ayah: ayah, category: category, text: text,
                            createdAt: Int(now.timeIntervalSince1970))
        notes.append(note)
        return note
    }

    @discardableResult
    mutating func setNoteResolved(id: String, _ resolved: Bool, now: Date = Date()) -> Bool {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        notes[index].resolvedAt = resolved ? Int(now.timeIntervalSince1970) : nil
        return true
    }

    @discardableResult
    mutating func deleteNote(id: String) -> Bool {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return false }
        notes.remove(at: index)
        return true
    }

    // MARK: Sessions

    /// Appends a "Recited to me" session and marks the surah practiced.
    @discardableResult
    mutating func logSession(surah: Int, verdict: KidsSession.Verdict,
                             id: String = UUID().uuidString.lowercased(),
                             now: Date = Date()) -> KidsSession? {
        guard (1...114).contains(surah), !sessions.contains(where: { $0.id == id }) else { return nil }
        let session = KidsSession(id: id, surah: surah, date: Int(now.timeIntervalSince1970),
                                  verdict: verdict)
        sessions.append(session)
        markPracticed(surahId: surah, now: now)
        sanitizeLog()
        return session
    }

    /// Newest first.
    func sessions(surahId: Int) -> [KidsSession] {
        sessions.filter { $0.surah == surahId }.sorted { $0.date > $1.date }
    }

    func lastSession(surahId: Int) -> KidsSession? { sessions(surahId: surahId).first }

    // MARK: Report

    func progress(surahId: Int) -> KidsSurahProgress {
        let earned = stars(surahId: surahId)
        if earned >= KidsMode.maxStars { return .memorized }
        if earned > 0 || sessions.contains(where: { $0.surah == surahId })
            || notes.contains(where: { $0.surah == surahId }) {
            return .inProgress
        }
        return .notStarted
    }

    /// Over the surahs of the child's age band, in mushaf order.
    var progressSummary: KidsProgressSummary {
        var summary = KidsProgressSummary(memorized: [], inProgress: [], notStarted: [],
                                          openNotes: openNotes.count,
                                          lastRecited: sessions.map(\.date).max())
        for surahId in KidsMode.surahIds(age: age) {
            switch progress(surahId: surahId) {
            case .memorized: summary.memorized.append(surahId)
            case .inProgress: summary.inProgress.append(surahId)
            case .notStarted: summary.notStarted.append(surahId)
            }
        }
        return summary
    }

    // MARK: Merge

    /// `self` (the winning copy) with the other copy's log folded in:
    /// notes and sessions by id (`KidsNote.newer` decides a clash, self is
    /// the incoming side), `lastPracticed` by the later time per surah.
    func mergingLog(from other: KidsProfile) -> KidsProfile {
        var copy = self
        copy.notes = KidsProfile.mergedNotes(other.notes, notes)
        copy.sessions = KidsProfile.mergedSessions(other.sessions, sessions)
        copy.lastPracticed = KidsProfile.maxPracticed(other.lastPracticed, lastPracticed)
        copy.sanitizeLog()
        return copy
    }

    /// Union by id; on a clash `KidsNote.newer(a, b)` (b is incoming).
    static func mergedNotes(_ a: [KidsNote], _ b: [KidsNote]) -> [KidsNote] {
        var byId: [String: KidsNote] = [:]
        for note in a { byId[note.id] = note }
        for note in b { byId[note.id] = byId[note.id].map { KidsNote.newer($0, note) } ?? note }
        return byId.values.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// Union by id (sessions never change once written; b wins a clash).
    static func mergedSessions(_ a: [KidsSession], _ b: [KidsSession]) -> [KidsSession] {
        var byId: [String: KidsSession] = [:]
        for session in a + b { byId[session.id] = session }
        return byId.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    static func maxPracticed(_ a: [String: Int], _ b: [String: Int]) -> [String: Int] {
        a.merging(b) { max($0, $1) }
    }
}

// MARK: - Stored roster helpers

extension KidsMode {
    /// Read–modify–write of ONE child, whichever is active.
    @discardableResult
    static func updateProfile(id: String, defaults: UserDefaults = .standard,
                              _ change: (inout KidsProfile) -> Void) -> Bool {
        updateRoster(defaults: defaults) { $0.update(id: id, change) }
    }
}

// MARK: - Parent unlock inside kids mode

/// After the parent PIN is entered once in the kids reader (to leave a
/// note), further notes skip the pad for ten minutes. Memory only — never
/// persisted, so a relaunch always asks again.
struct KidsParentUnlock: Equatable {
    static let window: TimeInterval = 10 * 60

    var parentUnlockedUntil: Date?

    func isUnlocked(now: Date = Date()) -> Bool {
        guard let parentUnlockedUntil else { return false }
        return now < parentUnlockedUntil
    }

    mutating func unlock(now: Date = Date()) {
        parentUnlockedUntil = now.addingTimeInterval(Self.window)
    }

    /// The app session's one copy.
    @MainActor static var session = KidsParentUnlock()
}
