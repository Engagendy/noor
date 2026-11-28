import ContentDB
import Foundation
import Learn

/// The groups of the one-search screen, in the order they are shown.
enum UniversalSearchSection: Int, CaseIterable, Identifiable, Hashable {
    case surahs, ayat, bookmarks, hadith, athkar, learn, tafsir
    var id: Int { rawValue }
}

/// Where tapping a result goes. The app target owns this (it may import every
/// feature module); `MainTabView.routeSearch` turns it into tab + state.
enum UniversalSearchRoute {
    case quran(surah: Int, ayah: Int?)
    case hadith(HadithLibrary.SearchHit)
    /// Exact athkar.json category title (the key the reminder deep link uses).
    case athkar(category: String)
    /// A matn line or a tafsir entry — both are `LearnRoute`s pushed onto the
    /// Quran tab's stack, behind the Learn hub.
    case learn(LearnRoute)
}

/// Pure slicing rule for a section: top 3 until the user expands it.
enum SearchSlicing {
    static let collapsedCount = 3

    static func visible<T>(_ items: [T], expanded: Bool) -> [T] {
        expanded ? items : Array(items.prefix(collapsedCount))
    }

    /// How many results the "Show all (n)" row would reveal; 0 hides the row.
    /// `total` may exceed `items.count` (a source capped its list) — the row
    /// then still offers everything that was kept.
    static func hiddenCount(shown itemCount: Int, expanded: Bool) -> Int {
        expanded ? 0 : max(0, itemCount - collapsedCount)
    }
}

/// Recently submitted queries: most recent first, no duplicates (compared the
/// way the search compares — folded), capped at 8. Stored on the device only.
enum RecentQueries {
    static let cap = 8
    static let defaultsKey = "search.recent"

    static func adding(_ query: String, to list: [String]) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        let folded = ArabicSearch.fold(trimmed)
        var result = list.filter { ArabicSearch.fold($0) != folded }
        result.insert(trimmed, at: 0)
        return Array(result.prefix(cap))
    }

    static func load(_ defaults: UserDefaults = .standard) -> [String] {
        Array((defaults.stringArray(forKey: defaultsKey) ?? []).prefix(cap))
    }

    static func save(_ list: [String], _ defaults: UserDefaults = .standard) {
        if list.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(Array(list.prefix(cap)), forKey: defaultsKey)
        }
    }
}

/// "2:255" / "2 255" / "٢:٢٥٥" → a surah/ayah the search can offer directly.
enum SearchReference {
    /// Wraps the shared `QuranReference.parse` (which already folds
    /// Arabic-Indic digits and range-checks the surah) and adds the ayah
    /// range check, so "2:999" is nil rather than a dead link. A bare surah
    /// number is returned with `ayah == nil`.
    static func parse(_ text: String, ayahCount: (Int) -> Int?) -> QuranReference? {
        guard let reference = QuranReference.parse(text) else { return nil }
        if let ayah = reference.ayah {
            guard let count = ayahCount(reference.surahId), ayah <= count else { return nil }
        }
        return reference
    }
}
