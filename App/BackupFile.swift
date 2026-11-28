import CoreFoundation
import Foundation
import Learn
import Library
import PrayerTimes

/// The backup file: ONE plain UTF-8 JSON document holding the user's own
/// data, readable by the iOS and the Android app alike (no server, no
/// account). Pure value logic here — encode, strict decode/validate, merge —
/// so it is unit-tested without any store or UI. Applying the result to the
/// live stores is `BackupApplier`.
///
///     {"format":"noor-backup","version":1,"createdAt":1767225600,
///      "platform":"ios","appVersion":"2.4.0","data":{ … }}
///
/// Every `data` section is optional and unknown sections/keys are ignored,
/// so a newer or older file still imports whatever it can. Never in the
/// file: location or city, notification settings, the kids-mode PIN,
/// downloaded content, device identifiers.
struct BackupFile: Equatable {
    static let format = "noor-backup"
    static let currentVersion = 1
    static let maxBytes = 10 * 1024 * 1024
    static let fileExtension = "noorbackup"

    var createdAt: Int
    var platform: String
    var appVersion: String
    var data: BackupData
    /// Entries dropped while decoding (invalid, duplicated, out of range).
    var skipped = 0

    /// `noor-backup-2026-11-28` (no extension; the exporter adds it). ASCII
    /// digits, whatever the UI language or device calendar.
    static func fileName(for date: Date, calendar: Calendar = .current) -> String {
        "noor-backup-" + PrayerLog.dayKey(for: date, calendar: calendar)
    }
}

/// The sections. `nil` = absent from the file (so Replace leaves it alone).
struct BackupData: Equatable {
    var prayerLog: PrayerLog?
    var bookmarks: BookmarkSnapshot?
    var resume: BackupResume?
    var khatmah: KhatmahState?
    var athkarFavorites: [String]?
    var hadithBookmarks: [String]?
    /// The hifz tracker (`hifz.v1`), carried as-is.
    var hifz: HifzState?
}

/// Saved positions, each with the moment it was last used (epoch seconds).
///
///     "resume":{"reader":{"page":12,"surah":2,"mode":"page","at":1767225600},
///               "audio":{"surah":2,"ayah":5,"at":1767225600},
///               "hadith":{"at":…,"book":3,"collection":"bukhari","number":"1234"},
///               "matn":{"at":…,"id":"…","line":17}}
struct BackupResume: Equatable {
    struct Reader: Equatable {
        var page: Int?
        var surah: Int?
        /// "page" | "surah" — only Android keeps it; iOS neither writes nor reads it.
        var mode: String?
        var at: Double
    }
    struct Audio: Equatable {
        var surah: Int
        var ayah: Int
        var at: Double
    }
    var reader: Reader?
    var audio: Audio?
    var hadith: HadithResume?
    var matn: MatnResume?

    var isEmpty: Bool { reader == nil && audio == nil && hadith == nil && matn == nil }
}

enum BackupError: Error, Equatable {
    case tooLarge
    case notJSON
    case wrongFormat
    case unsupportedVersion(Int)
    /// The envelope, or a whole section, has the wrong type.
    case malformed(String)
}

// MARK: - Encode

extension BackupFile {
    /// Sorted keys, so the same data always gives the same bytes.
    func encoded() throws -> Data {
        var sections: [String: Any] = [:]
        if let log = data.prayerLog {
            sections["prayerLog"] = [
                "days": log.days,
                "qada": log.qada,
            ] as [String: Any]
        }
        if let snapshot = data.bookmarks {
            sections["bookmarks"] = [
                "version": snapshot.version,
                "folders": snapshot.folders,
                "bookmarks": snapshot.bookmarks.map { record -> [String: Any] in
                    [
                        "surahId": record.surahId, "ayah": record.ayah,
                        "createdAt": record.createdAt, "note": record.note,
                        "highlight": record.highlight,
                        "folder": record.folder.map { $0 as Any } ?? NSNull(),
                    ]
                },
            ] as [String: Any]
        }
        if let resume = data.resume, !resume.isEmpty {
            var out: [String: Any] = [:]
            if let reader = resume.reader {
                var value: [String: Any] = ["at": reader.at]
                if let page = reader.page { value["page"] = page }
                if let surah = reader.surah { value["surah"] = surah }
                if let mode = reader.mode { value["mode"] = mode }
                out["reader"] = value
            }
            if let audio = resume.audio {
                out["audio"] = ["surah": audio.surah, "ayah": audio.ayah, "at": audio.at] as [String: Any]
            }
            if let hadith = resume.hadith {
                out["hadith"] = ["collection": hadith.collection, "book": hadith.book,
                                 "number": hadith.number, "at": hadith.at] as [String: Any]
            }
            if let matn = resume.matn {
                out["matn"] = ["id": matn.id, "line": matn.line, "at": matn.at] as [String: Any]
            }
            sections["resume"] = out
        }
        if let khatmah = data.khatmah {
            sections["khatmah"] = [
                "goalDays": khatmah.goalDays, "goalStart": khatmah.goalStart,
                "goalStartPage": khatmah.goalStartPage, "page": khatmah.page,
                "maxPage": khatmah.maxPage, "completions": khatmah.completions,
                "completionDates": khatmah.completionDates,
            ] as [String: Any]
        }
        if let favorites = data.athkarFavorites { sections["athkarFavorites"] = favorites.sorted() }
        if let keys = data.hadithBookmarks { sections["hadithBookmarks"] = keys.sorted() }
        if let hifz = data.hifz { sections["hifz"] = hifz.jsonObject() }

        let root: [String: Any] = [
            "format": Self.format, "version": Self.currentVersion,
            "createdAt": createdAt, "platform": platform,
            "appVersion": appVersion, "data": sections,
        ]
        return try JSONSerialization.data(
            withJSONObject: root, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

// MARK: - Decode (strict and total)

extension BackupFile {
    /// Parses and validates `raw`. Throws before returning anything if the
    /// file as a whole is wrong; a bad ENTRY inside an otherwise valid
    /// section is dropped and counted in `skipped`. `ayahCounts[i]` is the
    /// ayah count of surah i+1 (from the bundled database).
    static func decode(_ raw: Data, ayahCounts: [Int]) throws -> BackupFile {
        guard raw.count <= maxBytes else { throw BackupError.tooLarge }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: raw, options: [])
        } catch {
            throw BackupError.notJSON
        }
        guard let root = object as? [String: Any] else { throw BackupError.wrongFormat }
        guard root["format"] as? String == format else { throw BackupError.wrongFormat }
        guard let version = Parse.int(root["version"]) else { throw BackupError.malformed("version") }
        guard version >= 1 else { throw BackupError.malformed("version") }
        guard version <= currentVersion else { throw BackupError.unsupportedVersion(version) }

        var createdAt = 0
        if let value = root["createdAt"], !(value is NSNull) {
            guard let seconds = Parse.int(value), seconds >= 0 else { throw BackupError.malformed("createdAt") }
            createdAt = seconds
        }
        let platform = (root["platform"] as? String).map { String($0.prefix(16)) } ?? ""
        let appVersion = (root["appVersion"] as? String).map { String($0.prefix(32)) } ?? ""

        var sections: [String: Any] = [:]
        if let value = root["data"], !(value is NSNull) {
            guard let dict = value as? [String: Any] else { throw BackupError.malformed("data") }
            sections = dict
        }

        let rules = Rules(ayahCounts: ayahCounts)
        var skipped = 0
        var out = BackupData()
        if let section = sections["prayerLog"], !(section is NSNull) {
            guard let dict = section as? [String: Any] else { throw BackupError.malformed("prayerLog") }
            out.prayerLog = rules.prayerLog(dict, skipped: &skipped)
        }
        if let section = sections["bookmarks"], !(section is NSNull) {
            guard let dict = section as? [String: Any] else { throw BackupError.malformed("bookmarks") }
            out.bookmarks = try rules.bookmarks(dict, skipped: &skipped)
        }
        if let section = sections["resume"], !(section is NSNull) {
            guard let dict = section as? [String: Any] else { throw BackupError.malformed("resume") }
            out.resume = rules.resume(dict, skipped: &skipped)
        }
        if let section = sections["khatmah"], !(section is NSNull) {
            guard let dict = section as? [String: Any] else { throw BackupError.malformed("khatmah") }
            out.khatmah = rules.khatmah(dict, skipped: &skipped)
        }
        if let section = sections["athkarFavorites"], !(section is NSNull) {
            guard let list = section as? [Any] else { throw BackupError.malformed("athkarFavorites") }
            out.athkarFavorites = rules.keys(list, skipped: &skipped) { !$0.isEmpty }
        }
        if let section = sections["hadithBookmarks"], !(section is NSNull) {
            guard let list = section as? [Any] else { throw BackupError.malformed("hadithBookmarks") }
            out.hadithBookmarks = rules.keys(list, skipped: &skipped) { key in
                guard let colon = key.firstIndex(of: ":") else { return false }
                let collection = String(key[..<colon])
                // The Sahih packs plus the bundled Forty ("nawawi:7", "qudsi:3").
                return (HadithCollectionID(rawValue: collection) != nil
                        || ["nawawi", "qudsi"].contains(collection))
                    && !key[key.index(after: colon)...].isEmpty
            }
        }
        if let section = sections["hifz"], !(section is NSNull) {
            guard let parsed = HifzState.parse(section, ayahCounts: ayahCounts) else {
                throw BackupError.malformed("hifz")
            }
            out.hifz = parsed.state
            skipped += parsed.dropped
        }
        return BackupFile(createdAt: createdAt, platform: platform, appVersion: appVersion,
                          data: out, skipped: skipped)
    }

    /// Reads a file at `url` (security-scoped when it came from a picker),
    /// refusing anything over the cap BEFORE loading it. Call off the main
    /// thread.
    static func read(url: URL, ayahCounts: [Int]) throws -> BackupFile {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes {
            throw BackupError.tooLarge
        }
        let raw = try Data(contentsOf: url, options: .mappedIfSafe)
        return try decode(raw, ayahCounts: ayahCounts)
    }
}

/// JSON number helpers: integral NSNumbers only, never booleans.
private enum Parse {
    static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(), abs(double) < 1e15 else { return nil }
        return Int(double)
    }

    static func double(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, !isBool(number) else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    private static func isBool(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}

private struct Rules {
    let ayahCounts: [Int]

    func ayahLimit(surah: Int) -> Int {
        ayahCounts.count == 114 ? ayahCounts[surah - 1] : 286
    }

    func validAyah(surah: Int?, ayah: Int?) -> Bool {
        guard let surah, let ayah, (1...114).contains(surah) else { return false }
        return ayah >= 1 && ayah <= ayahLimit(surah: surah)
    }

    // MARK: prayerLog

    func prayerLog(_ dict: [String: Any], skipped: inout Int) -> PrayerLog {
        var days: [String: String] = [:]
        if let raw = dict["days"] as? [String: Any] {
            for (key, value) in raw {
                if Self.isDayKey(key), let marks = value as? String, PrayerLog.isValidMarks(marks) {
                    days[key] = marks
                } else {
                    skipped += 1
                }
            }
        } else if let value = dict["days"], !(value is NSNull) {
            skipped += 1
        }
        var qada = [0, 0, 0, 0, 0]
        if let raw = dict["qada"] as? [Any] {
            let values = raw.map { Parse.int($0) }
            if values.count == 5, values.allSatisfy({ $0 != nil && (0...PrayerLog.maxQada).contains($0!) }) {
                qada = values.map { $0! }
            } else {
                skipped += 1
            }
        } else if let value = dict["qada"], !(value is NSNull) {
            skipped += 1
        }
        return PrayerLog(days: days, qada: qada)
    }

    /// `yyyy-MM-dd`, ASCII digits, a plausible calendar date.
    static func isDayKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        guard bytes.count == 10, bytes[4] == 0x2D, bytes[7] == 0x2D else { return false }
        func number(_ range: Range<Int>) -> Int? {
            var total = 0
            for byte in bytes[range] {
                guard byte >= 0x30, byte <= 0x39 else { return nil }
                total = total * 10 + Int(byte - 0x30)
            }
            return total
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10) else { return false }
        return year >= 1900 && year <= 2200 && (1...12).contains(month) && (1...31).contains(day)
    }

    // MARK: bookmarks

    func bookmarks(_ dict: [String: Any], skipped: inout Int) throws -> BookmarkSnapshot {
        var folders: [String] = []
        func addFolder(_ name: String) {
            if !folders.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                folders.append(name)
            }
        }
        if let value = dict["folders"], !(value is NSNull) {
            guard let list = value as? [Any] else { throw BackupError.malformed("bookmarks") }
            for item in list {
                if let name = item as? String {
                    let clean = BookmarkRules.normalizedFolderName(name)
                    if !clean.isEmpty, name.trimmingCharacters(in: .whitespacesAndNewlines).count
                        <= BookmarkRules.folderNameLimit {
                        addFolder(clean)
                        continue
                    }
                }
                skipped += 1
            }
        }
        var records: [BookmarkSnapshot.Record] = []
        var seen = Set<String>()
        if let value = dict["bookmarks"], !(value is NSNull) {
            guard let list = value as? [Any] else { throw BackupError.malformed("bookmarks") }
            for item in list {
                guard let entry = item as? [String: Any], let record = record(entry),
                      seen.insert("\(record.surahId):\(record.ayah)").inserted else {
                    skipped += 1
                    continue
                }
                if let folder = record.folder {
                    // Re-use an existing spelling of the same folder.
                    if let hit = folders.first(where: { $0.caseInsensitiveCompare(folder) == .orderedSame }) {
                        var fixed = record
                        fixed.folder = hit
                        records.append(fixed)
                        continue
                    }
                    addFolder(folder)
                }
                records.append(record)
            }
        }
        return BookmarkSnapshot(folders: folders, bookmarks: records)
    }

    private func record(_ entry: [String: Any]) -> BookmarkSnapshot.Record? {
        guard let surah = Parse.int(entry["surahId"]), let ayah = Parse.int(entry["ayah"]),
              validAyah(surah: surah, ayah: ayah) else { return nil }
        var createdAt = 0
        if let value = entry["createdAt"], !(value is NSNull) {
            guard let seconds = Parse.int(value), seconds >= 0 else { return nil }
            createdAt = seconds
        }
        var note = ""
        if let value = entry["note"], !(value is NSNull) {
            guard let text = value as? String, text.count <= BookmarkRules.noteLimit else { return nil }
            note = text
        }
        var highlight = 0
        if let value = entry["highlight"], !(value is NSNull) {
            guard let index = Parse.int(value), (0...BookmarkRules.highlightRange.upperBound).contains(index)
            else { return nil }
            highlight = index
        }
        var folder: String?
        if let value = entry["folder"], !(value is NSNull) {
            guard let name = value as? String else { return nil }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= BookmarkRules.folderNameLimit else { return nil }
            folder = trimmed.isEmpty ? nil : trimmed
        }
        return .init(surahId: surah, ayah: ayah, createdAt: createdAt, note: note,
                     highlight: highlight, folder: folder)
    }

    // MARK: resume

    func resume(_ dict: [String: Any], skipped: inout Int) -> BackupResume {
        var out = BackupResume()
        func timestamp(_ value: Any?, required: Bool) -> Double? {
            if value == nil || value is NSNull { return required ? nil : 0 }
            guard let at = Parse.double(value), at >= 0 else { return nil }
            return at
        }
        if let raw = present(dict["reader"]) {
            if let entry = raw as? [String: Any], let at = timestamp(entry["at"], required: false) {
                let page = present(entry["page"]).map { Parse.int($0) }
                let surah = present(entry["surah"]).map { Parse.int($0) }
                let pageOK = page == nil || (page! != nil && (1...604).contains(page!!))
                let surahOK = surah == nil || (surah! != nil && (1...114).contains(surah!!))
                let mode = (entry["mode"] as? String).flatMap { ["page", "surah"].contains($0) ? $0 : nil }
                if pageOK, surahOK, page != nil || surah != nil {
                    out.reader = .init(page: page ?? nil, surah: surah ?? nil, mode: mode, at: at)
                } else {
                    skipped += 1
                }
            } else {
                skipped += 1
            }
        }
        if let raw = present(dict["audio"]) {
            if let entry = raw as? [String: Any],
               let surah = Parse.int(entry["surah"]), let ayah = Parse.int(entry["ayah"]),
               validAyah(surah: surah, ayah: ayah), let at = timestamp(entry["at"], required: false) {
                out.audio = .init(surah: surah, ayah: ayah, at: at)
            } else {
                skipped += 1
            }
        }
        if let raw = present(dict["hadith"]) {
            if let entry = raw as? [String: Any],
               let collection = entry["collection"] as? String,
               HadithCollectionID(rawValue: collection) != nil,
               let book = Parse.int(entry["book"]), book >= 0, book < 100_000,
               let number = entry["number"] as? String, !number.isEmpty, number.count <= 64,
               let at = Parse.double(entry["at"]), at > 0 {
                out.hadith = HadithResume(collection: collection, book: book, number: number, at: at)
            } else {
                skipped += 1
            }
        }
        if let raw = present(dict["matn"]) {
            if let entry = raw as? [String: Any],
               let id = entry["id"] as? String, !id.isEmpty, id.count <= 128,
               let line = Parse.int(entry["line"]), (1...100_000).contains(line),
               let at = Parse.double(entry["at"]), at > 0 {
                out.matn = MatnResume(id: id, line: line, at: at)
            } else {
                skipped += 1
            }
        }
        return out
    }

    private func present(_ value: Any?) -> Any? {
        guard let value, !(value is NSNull) else { return nil }
        return value
    }

    // MARK: khatmah

    func khatmah(_ dict: [String: Any], skipped: inout Int) -> KhatmahState? {
        func intField(_ key: String, _ range: ClosedRange<Int>) -> Int? {
            guard let value = present(dict[key]) else { return 0 }
            guard let number = Parse.int(value), range.contains(number) else { return nil }
            return number
        }
        guard let goalDays = intField("goalDays", 0...3650),
              let goalStartPage = intField("goalStartPage", 0...604),
              let page = intField("page", 0...604),
              let maxPage = intField("maxPage", 0...604),
              let completions = intField("completions", 0...PrayerLog.maxQada)
        else { skipped += 1; return nil }
        var goalStart = 0.0
        if let value = present(dict["goalStart"]) {
            guard let seconds = Parse.double(value), seconds >= 0 else { skipped += 1; return nil }
            goalStart = seconds
        }
        // An active plan needs a start moment.
        guard goalDays == 0 || goalStart > 0 else { skipped += 1; return nil }
        var dates: [Double] = []
        if let value = present(dict["completionDates"]) {
            guard let list = value as? [Any] else { skipped += 1; return nil }
            for item in list.prefix(2_000) {
                if let seconds = Parse.double(item), seconds > 0 { dates.append(seconds) } else { skipped += 1 }
            }
            if list.count > 2_000 { skipped += list.count - 2_000 }
        }
        return KhatmahState(goalDays: goalDays, goalStart: goalStart, goalStartPage: goalStartPage,
                            page: page, maxPage: maxPage, completions: completions,
                            completionDates: dates)
    }

    // MARK: key lists

    func keys(_ list: [Any], skipped: inout Int, valid: (String) -> Bool) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for item in list {
            guard let key = item as? String, key.count <= 200, valid(key),
                  !key.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { skipped += 1; continue }
            if seen.insert(key).inserted { out.append(key) }
        }
        return out
    }
}

// MARK: - Merge rules

enum BackupMerge {
    /// Which of the imported positions overwrite the local ones: each is
    /// taken only when it is newer. No timestamps (equal) = local wins.
    static func resume(local: BackupResume, imported: BackupResume) -> BackupResume {
        var winners = BackupResume()
        if let theirs = imported.reader, theirs.at > (local.reader?.at ?? -1) { winners.reader = theirs }
        if let theirs = imported.audio, theirs.at > (local.audio?.at ?? -1) { winners.audio = theirs }
        if let theirs = imported.hadith, theirs.at > (local.hadith?.at ?? -1) { winners.hadith = theirs }
        if let theirs = imported.matn, theirs.at > (local.matn?.at ?? -1) { winners.matn = theirs }
        return winners
    }

    /// Plan = whichever started later (the same plan keeps the further
    /// page); finished-khatmah count and the furthest page ever reached are
    /// the larger of the two; completion dates are the union.
    static func khatmah(local: KhatmahState, imported: KhatmahState) -> KhatmahState {
        var merged = local
        merged.completions = max(local.completions, imported.completions)
        merged.maxPage = max(local.maxPage, imported.maxPage)
        merged.completionDates = Array(Set(local.completionDates + imported.completionDates)).sorted()
        if imported.goalDays > 0 {
            if local.goalDays == 0 || imported.goalStart > local.goalStart {
                merged.goalDays = imported.goalDays
                merged.goalStart = imported.goalStart
                merged.goalStartPage = imported.goalStartPage
                merged.page = imported.page
            } else if imported.goalStart == local.goalStart, imported.goalDays == local.goalDays {
                merged.page = max(local.page, imported.page)
            }
        }
        return merged
    }

    static func union(_ local: Set<String>, _ imported: [String]) -> Set<String> {
        local.union(imported)
    }
}
