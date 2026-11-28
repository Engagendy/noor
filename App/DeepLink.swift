import Foundation

/// The app's `noor://` URL grammar (shared 1:1 with Android's `DeepLink.kt`):
///
///     noor://today
///     noor://quran/{surah}[/{ayah}]   noor://quran/page/{page}   noor://quran/continue
///     noor://prayer                   noor://qibla
///     noor://athkar                   noor://athkar/tasbih
///     noor://hadith                   noor://hadith/daily   noor://hadith/continue
///     noor://learn/continue
///     noor://hifz
///
/// Pure value parsing — no UI, no database. Anything unknown or out of range
/// parses to `nil` and is ignored by the caller.
enum DeepLink: Equatable {
    case today
    case quranSurah(Int, ayah: Int?)
    case quranPage(Int)
    case quranContinue
    case prayer
    case qibla
    case athkar
    case tasbih
    case hadith
    case hadithDaily
    case hadithContinue
    case learnContinue
    case hifz

    static let scheme = "noor"
    static let surahRange = 1...114
    static let pageRange = 1...604

    /// `ayahCount` returns a surah's number of ayat so an ayah can be range
    /// checked; when nil (or it returns nil) only `ayah >= 1` is enforced.
    static func parse(_ url: URL, ayahCount: ((Int) -> Int?)? = nil) -> DeepLink? {
        guard url.scheme?.lowercased() == scheme, let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "today": return parts.isEmpty ? .today : nil
        case "prayer": return parts.isEmpty ? .prayer : nil
        case "qibla": return parts.isEmpty ? .qibla : nil
        case "athkar":
            switch parts {
            case []: return .athkar
            case ["tasbih"]: return .tasbih
            default: return nil
            }
        case "hadith":
            switch parts {
            case []: return .hadith
            case ["daily"]: return .hadithDaily
            case ["continue"]: return .hadithContinue
            default: return nil
            }
        case "hifz": return parts.isEmpty ? .hifz : nil
        case "learn":
            return parts == ["continue"] ? .learnContinue : nil
        case "quran":
            return parseQuran(parts, ayahCount: ayahCount)
        default:
            return nil
        }
    }

    static func parse(_ string: String, ayahCount: ((Int) -> Int?)? = nil) -> DeepLink? {
        URL(string: string).flatMap { parse($0, ayahCount: ayahCount) }
    }

    private static func parseQuran(_ parts: [String], ayahCount: ((Int) -> Int?)?) -> DeepLink? {
        switch parts.count {
        case 1 where parts[0] == "continue":
            return .quranContinue
        case 2 where parts[0] == "page":
            guard let page = number(parts[1]), pageRange.contains(page) else { return nil }
            return .quranPage(page)
        case 1, 2:
            guard let surah = number(parts[0]), surahRange.contains(surah) else { return nil }
            guard parts.count == 2 else { return .quranSurah(surah, ayah: nil) }
            guard let ayah = number(parts[1]), ayah >= 1 else { return nil }
            if let count = ayahCount?(surah), ayah > count { return nil }
            return .quranSurah(surah, ayah: ayah)
        default:
            return nil
        }
    }

    /// ASCII digits only (no signs, no Arabic-Indic digits, no whitespace).
    private static func number(_ s: String) -> Int? {
        guard !s.isEmpty, s.count <= 4, s.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int(s)
    }

    /// URL strings, for widgets and notifications.
    static func quranURL(surah: Int, ayah: Int) -> URL? { URL(string: "noor://quran/\(surah)/\(ayah)") }
}
