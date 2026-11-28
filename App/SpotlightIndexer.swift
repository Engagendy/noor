import ContentDB
import CoreSpotlight
import DesignSystem
import Foundation
import Library
import UniformTypeIdentifiers

/// System Spotlight, on device only (CoreSpotlight never leaves the phone).
///
/// - the 114 surahs: the name in the interface language + the Arabic,
///   transliterated and English names as keywords. NO ayah text.
/// - the user's bookmarks: surah name + ayah reference, with the user's own
///   note as the description. No ayah text either.
///
/// An item's identifier is its `noor://` URL, so a tap on it is just a
/// deep link (`NoorApp` → `DeepLinkInbox.submit`).
enum SpotlightIndexer {
    static let surahDomain = "com.engagendy.noor.surah"
    static let bookmarkDomain = "com.engagendy.noor.bookmark"
    private static let surahStampKey = "spotlight.surahs.stamp"
    private static let bookmarkStampKey = "spotlight.bookmarks.stamp"

    // MARK: Pure item building

    static func surahItems(_ surahs: [Surah], arabicUI: Bool) -> [CSSearchableItem] {
        surahs.map { surah in
            let set = CSSearchableItemAttributeSet(contentType: .item)
            let name = surah.displayName(arabicUI: arabicUI)
            set.title = name
            set.displayName = name
            set.contentDescription = arabicUI ? surah.nameEnglish : surah.nameArabic
            set.keywords = [surah.nameArabic, surah.nameTransliterated, surah.nameEnglish,
                            "\(surah.id)"]
            let item = CSSearchableItem(uniqueIdentifier: "noor://quran/\(surah.id)",
                                        domainIdentifier: surahDomain, attributeSet: set)
            item.expirationDate = .distantFuture
            return item
        }
    }

    static func bookmarkItems(_ bookmarks: [BookmarkItem], surahs: [Surah],
                              arabicUI: Bool) -> [CSSearchableItem] {
        let byId = Dictionary(uniqueKeysWithValues: surahs.map { ($0.id, $0) })
        return bookmarks.compactMap { bookmark in
            guard let surah = byId[bookmark.surahId] else { return nil }
            let set = CSSearchableItemAttributeSet(contentType: .item)
            let title = "\(surah.displayName(arabicUI: arabicUI)) · \(bookmark.surahId):\(bookmark.ayah)"
            set.title = title
            set.displayName = title
            if !bookmark.note.isEmpty { set.contentDescription = bookmark.note }
            set.keywords = [surah.nameArabic, surah.nameTransliterated, surah.nameEnglish]
            let item = CSSearchableItem(
                uniqueIdentifier: "noor://quran/\(bookmark.surahId)/\(bookmark.ayah)",
                domainIdentifier: bookmarkDomain, attributeSet: set)
            item.expirationDate = .distantFuture
            return item
        }
    }

    /// What decides whether the bookmark index is stale.
    static func bookmarkStamp(_ bookmarks: [BookmarkItem], language: String) -> String {
        let body = bookmarks
            .sorted { ($0.surahId, $0.ayah) < ($1.surahId, $1.ayah) }
            .map { "\($0.id)|\($0.note)" }
            .joined(separator: "\n")
        // FNV-1a: `hashValue` is re-seeded every launch, a stored stamp must not be.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in body.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return "\(language)#\(hash)#\(bookmarks.count)"
    }

    // MARK: Indexing (always off the main thread, never awaited by launch)

    /// Once per app version and language.
    static func indexSurahsIfNeeded(database: QuranDatabase, language: String, arabicUI: Bool) async {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let stamp = "\(version)|\(language)"
        guard UserDefaults.standard.string(forKey: surahStampKey) != stamp else { return }
        await Task.detached(priority: .utility) {
            guard let surahs = try? database.allSurahs(), surahs.count == 114 else { return }
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [surahDomain])
            do {
                try await index.indexSearchableItems(surahItems(surahs, arabicUI: arabicUI))
                UserDefaults.standard.set(stamp, forKey: surahStampKey)
            } catch {}
        }.value
    }

    /// Replaces the bookmark domain wholesale, which also drops stale items
    /// for removed bookmarks. Skipped when nothing changed since last time.
    static func reindexBookmarks(_ bookmarks: [BookmarkItem], database: QuranDatabase,
                                 language: String, arabicUI: Bool) async {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let stamp = bookmarkStamp(bookmarks, language: language)
        guard UserDefaults.standard.string(forKey: bookmarkStampKey) != stamp else { return }
        await Task.detached(priority: .utility) {
            let surahs = (try? database.allSurahs()) ?? []
            let index = CSSearchableIndex.default()
            try? await index.deleteSearchableItems(withDomainIdentifiers: [bookmarkDomain])
            do {
                let items = bookmarkItems(bookmarks, surahs: surahs, arabicUI: arabicUI)
                if !items.isEmpty { try await index.indexSearchableItems(items) }
                UserDefaults.standard.set(stamp, forKey: bookmarkStampKey)
            } catch {}
        }.value
    }
}
