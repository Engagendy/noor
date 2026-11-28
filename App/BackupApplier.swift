import Athkar
import Foundation
import Learn
import Library
import Observation
import PrayerTimes

extension Notification.Name {
    /// Posted after a backup was applied, so screens holding their own copy
    /// (the Prayer log, Today's Continue strip) re-read it.
    static let noorBackupRestored = Notification.Name("com.engagendy.noor.backupRestored")
}

enum BackupMode: Equatable { case merge, replace }

/// Builds a backup from the live stores and applies an imported one back.
/// Everything goes through each store's own API; nothing is written until
/// `apply` is called (after the user chose Merge or Replace).
@MainActor
struct BackupApplier {
    var library: LibraryStore?
    var prayerLog: PrayerLogStore
    var athkar: AthkarFavorites
    var hadith: HadithBookmarks
    /// The live hifz store; nil leaves the section out of exports and
    /// ignores it on import (tests, previews).
    var hifz: HifzStore?
    var defaults: UserDefaults = .standard

    // MARK: Export

    func makeFile(now: Date = Date(), appVersion: String, platform: String = "ios") -> BackupFile {
        var data = BackupData()
        data.prayerLog = prayerLog.log
        if let library { data.bookmarks = library.snapshot() }
        let resume = Self.localResume(defaults)
        data.resume = resume.isEmpty ? nil : resume
        data.khatmah = KhatmahState.load(defaults)
        data.athkarFavorites = athkar.keys.sorted()
        data.hadithBookmarks = hadith.keys.sorted()
        if let hifz, hifz.hasMemorized { data.hifz = hifz.state }
        return BackupFile(createdAt: Int(now.timeIntervalSince1970), platform: platform,
                          appVersion: appVersion, data: data)
    }

    // MARK: Import

    func apply(_ file: BackupFile, mode: BackupMode) {
        let incoming = file.data
        if let log = incoming.prayerLog {
            prayerLog.replace(mode == .replace
                ? log : PrayerLog.merged(local: prayerLog.log, imported: log))
        }
        if let snapshot = incoming.bookmarks, let library {
            library.restore(mode == .replace
                ? snapshot : BookmarkSnapshot.merged(local: library.snapshot(), imported: snapshot))
        }
        if let resume = incoming.resume {
            let toWrite = mode == .replace
                ? resume : BackupMerge.resume(local: Self.localResume(defaults), imported: resume)
            Self.write(resume: toWrite, to: defaults)
        }
        if let khatmah = incoming.khatmah {
            let next = mode == .replace
                ? khatmah : BackupMerge.khatmah(local: KhatmahState.load(defaults), imported: khatmah)
            next.write(to: defaults)
        }
        if let favorites = incoming.athkarFavorites {
            athkar.setKeys(mode == .replace ? Set(favorites) : BackupMerge.union(athkar.keys, favorites))
        }
        if let keys = incoming.hadithBookmarks {
            hadith.setKeys(mode == .replace ? Set(keys) : BackupMerge.union(hadith.keys, keys))
        }
        if let imported = incoming.hifz, let hifz {
            hifz.replace(with: mode == .replace
                ? imported : HifzState.merged(local: hifz.state, imported: imported, hifz.geometry))
        }
        NotificationCenter.default.post(name: .noorBackupRestored, object: nil)
    }

    // MARK: Resume <-> defaults

    static func localResume(_ defaults: UserDefaults) -> BackupResume {
        var resume = BackupResume()
        let page = defaults.integer(forKey: "reader.lastPage")
        let surah = defaults.integer(forKey: "reader.lastSurah")
        let readAt = defaults.double(forKey: "reader.lastReadAt")
        if readAt > 0 || page > 0 {
            resume.reader = .init(page: page > 0 ? min(page, 604) : nil,
                                  surah: (1...114).contains(surah) ? surah : nil,
                                  mode: nil, at: max(0, readAt))
            if resume.reader?.page == nil && resume.reader?.surah == nil { resume.reader = nil }
        }
        let audioSurah = defaults.integer(forKey: "audio.lastSurah")
        let audioAyah = defaults.integer(forKey: "audio.lastAyah")
        if (1...114).contains(audioSurah), audioAyah >= 1 {
            resume.audio = .init(surah: audioSurah, ayah: audioAyah,
                                 at: max(0, defaults.double(forKey: "audio.lastAt")))
        }
        resume.hadith = HadithResume.load(defaults)
        resume.matn = MatnResume.decode(defaults.string(forKey: MatnResume.defaultsKey))
        return resume
    }

    static func write(resume: BackupResume, to defaults: UserDefaults) {
        if let reader = resume.reader {
            if let page = reader.page { defaults.set(page, forKey: "reader.lastPage") }
            if let surah = reader.surah { defaults.set(surah, forKey: "reader.lastSurah") }
            defaults.set(reader.at, forKey: "reader.lastReadAt")
        }
        if let audio = resume.audio {
            defaults.set(audio.surah, forKey: "audio.lastSurah")
            defaults.set(audio.ayah, forKey: "audio.lastAyah")
            defaults.set(audio.at, forKey: "audio.lastAt")
        }
        if let hadith = resume.hadith { defaults.set(hadith.encoded(), forKey: HadithResume.defaultsKey) }
        if let matn = resume.matn { defaults.set(matn.encoded(), forKey: MatnResume.defaultsKey) }
    }
}

// MARK: - Summary shown before the user chooses

struct BackupSummary: Equatable {
    var createdAt: Date?
    var platform: String
    var bookmarks = 0
    var notes = 0
    var highlights = 0
    var folders = 0
    var loggedDays = 0
    var qadaOwed = 0
    var hasResume = false
    var hasKhatmah = false
    var athkarFavorites = 0
    var hadithBookmarks = 0
    var hifzAyat = 0
    var skipped = 0

    init(_ file: BackupFile) {
        createdAt = file.createdAt > 0 ? Date(timeIntervalSince1970: TimeInterval(file.createdAt)) : nil
        platform = file.platform
        skipped = file.skipped
        let data = file.data
        if let snapshot = data.bookmarks {
            bookmarks = snapshot.bookmarks.count
            notes = snapshot.bookmarks.filter { !$0.note.isEmpty }.count
            highlights = snapshot.bookmarks.filter { $0.highlight != 0 }.count
            folders = snapshot.folders.count
        }
        loggedDays = data.prayerLog?.days.count ?? 0
        qadaOwed = data.prayerLog?.qada.reduce(0, +) ?? 0
        hasResume = !(data.resume?.isEmpty ?? true)
        hasKhatmah = data.khatmah != nil
        athkarFavorites = data.athkarFavorites?.count ?? 0
        hadithBookmarks = data.hadithBookmarks?.count ?? 0
        hifzAyat = data.hifz?.memorizedCount ?? 0
    }

    /// Nothing the file carries could be imported.
    var isEmpty: Bool {
        bookmarks == 0 && folders == 0 && loggedDays == 0 && qadaOwed == 0 && !hasResume
            && !hasKhatmah && athkarFavorites == 0 && hadithBookmarks == 0 && hifzAyat == 0
    }
}
