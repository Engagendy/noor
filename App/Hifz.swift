import ContentDB
import Foundation
import Observation

// The hifz (memorization) tracker, pure value logic first (identical on
// Android: `Hifz.kt`), then the small store the screens observe.
//
// Source of truth: per surah, the set of memorized ayat as sorted,
// non-overlapping, merged inclusive ranges. Review units are the Madani
// pages (1...604) that contain at least one memorized ayah.
//
// Stored under one UserDefaults key, `hifz.v1`, as compact JSON in a fixed
// key order so both platforms write the very same bytes:
//
//     {"surahs":{"2":[[1,5],[255,255]],"112":[[1,4]]},
//      "reviews":{"12":{"last":20500,"level":2}},"startedAt":1767225600}
//
// Nothing here knows any Quran TEXT: ayah numbers only.

struct HifzRange: Equatable, Hashable {
    var from: Int
    var to: Int
}

/// What the tracker needs to know about the mushaf, all from the bundled
/// database: ayah counts, where each Madani page starts, where each juz
/// starts. Everything is turned into a "global ayah index" (0-based, mushaf
/// order) so pages, juz and surahs are plain integer intervals.
struct HifzGeometry: Equatable {
    static let intervals = [1, 2, 4, 7, 15, 30]
    static let pageCount = 604
    static let juzCount = 30

    let ayahCounts: [Int]
    /// `prefix[s - 1]` = global index of surah s, ayah 1; `prefix[114]` = total.
    let prefix: [Int]
    /// Global index of the first ayah of page p (index p - 1), 604 entries.
    let pageStarts: [Int]
    /// Global index of the first ayah of juz j (index j - 1), 30 entries.
    let juzStarts: [Int]

    var total: Int { prefix[ayahCounts.count] }

    /// nil unless the inputs describe the real mushaf shape (114 surahs,
    /// 604 pages, 30 juz, all starts ascending and inside the book).
    init?(ayahCounts: [Int], pageStarts: [(surah: Int, ayah: Int)], juzStarts: [(surah: Int, ayah: Int)]) {
        guard ayahCounts.count == 114, ayahCounts.allSatisfy({ $0 > 0 }),
              pageStarts.count == Self.pageCount, juzStarts.count == Self.juzCount else { return nil }
        var prefix = [0]
        for count in ayahCounts { prefix.append(prefix.last! + count) }
        func global(_ ref: (surah: Int, ayah: Int)) -> Int? {
            guard (1...114).contains(ref.surah), ref.ayah >= 1, ref.ayah <= ayahCounts[ref.surah - 1]
            else { return nil }
            return prefix[ref.surah - 1] + ref.ayah - 1
        }
        let pages = pageStarts.compactMap(global)
        let juz = juzStarts.compactMap(global)
        guard pages.count == Self.pageCount, juz.count == Self.juzCount,
              pages == pages.sorted(), juz == juz.sorted(), pages.first == 0, juz.first == 0
        else { return nil }
        self.ayahCounts = ayahCounts
        self.prefix = prefix
        self.pageStarts = pages
        self.juzStarts = juz
    }

    /// Reads the geometry from the bundled Quran database.
    init?(database: QuranDatabase) {
        guard let surahs = try? database.allSurahs(), let structure = try? database.structure()
        else { return nil }
        let counts = surahs.sorted { $0.id < $1.id }.map(\.ayahCount)
        self.init(ayahCounts: counts,
                  pageStarts: structure.pageStarts.sorted { $0.idx < $1.idx }.map { ($0.surahId, $0.ayah) },
                  juzStarts: structure.juzStarts.sorted { $0.idx < $1.idx }.map { ($0.surahId, $0.ayah) })
    }

    func count(surah: Int) -> Int { (1...114).contains(surah) ? ayahCounts[surah - 1] : 0 }

    func globalIndex(surah: Int, ayah: Int) -> Int { prefix[surah - 1] + ayah - 1 }

    func position(of global: Int) -> (surah: Int, ayah: Int) {
        var low = 0, high = 113
        while low < high {
            let mid = (low + high + 1) / 2
            if prefix[mid] <= global { low = mid } else { high = mid - 1 }
        }
        return (low + 1, global - prefix[low] + 1)
    }

    /// Madani page (1...604) holding this global index.
    func page(ofGlobal global: Int) -> Int {
        var low = 0, high = pageStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if pageStarts[mid] <= global { low = mid } else { high = mid - 1 }
        }
        return low + 1
    }

    func page(surah: Int, ayah: Int) -> Int { page(ofGlobal: globalIndex(surah: surah, ayah: ayah)) }

    /// Global indexes printed on `page`.
    func globalRange(page: Int) -> ClosedRange<Int> {
        let end = page < Self.pageCount ? pageStarts[page] - 1 : total - 1
        return pageStarts[page - 1]...end
    }

    func globalRange(juz: Int) -> ClosedRange<Int> {
        let end = juz < Self.juzCount ? juzStarts[juz] - 1 : total - 1
        return juzStarts[juz - 1]...end
    }
}

enum HifzRating: Equatable { case solid, shaky, forgot }

/// One page waiting for review. `dueDay` and `lastDay` are nil when the page
/// has never been reviewed (it is due immediately).
struct HifzDue: Equatable {
    var page: Int
    var dueDay: Int?
    var lastDay: Int?
}

struct HifzReview: Equatable {
    var last: Int
    var level: Int
}

struct HifzState: Equatable {
    var surahs: [Int: [HifzRange]] = [:]
    var reviews: [Int: HifzReview] = [:]
    var startedAt = 0

    var isEmpty: Bool { surahs.isEmpty }

    // MARK: Reading

    func isMemorized(surah: Int, ayah: Int) -> Bool {
        surahs[surah]?.contains { $0.from <= ayah && ayah <= $0.to } ?? false
    }

    func memorizedCount(surah: Int) -> Int {
        (surahs[surah] ?? []).reduce(0) { $0 + $1.to - $1.from + 1 }
    }

    var memorizedCount: Int { surahs.keys.reduce(0) { $0 + memorizedCount(surah: $1) } }

    /// Memorized ayat inside one global interval, as (surah, ayah) pairs in
    /// mushaf order.
    func memorizedAyat(in interval: ClosedRange<Int>, _ geo: HifzGeometry) -> [(surah: Int, ayah: Int)] {
        var out: [(surah: Int, ayah: Int)] = []
        for surah in surahs.keys.sorted() {
            let base = geo.prefix[surah - 1] - 1   // global = base + ayah
            for range in surahs[surah] ?? [] {
                let lo = max(range.from, interval.lowerBound - base)
                let hi = min(range.to, interval.upperBound - base)
                if lo <= hi { for ayah in lo...hi { out.append((surah, ayah)) } }
            }
        }
        return out
    }

    /// Ayat memorized inside a global interval (a juz, a page).
    func memorizedCount(in interval: ClosedRange<Int>, _ geo: HifzGeometry) -> Int {
        var total = 0
        for (surah, ranges) in surahs {
            let base = geo.prefix[surah - 1] - 1
            for range in ranges {
                let lo = max(range.from, interval.lowerBound - base)
                let hi = min(range.to, interval.upperBound - base)
                if lo <= hi { total += hi - lo + 1 }
            }
        }
        return total
    }

    /// Fraction (0...1) of each juz that is memorized, index 0 = juz 1.
    func juzFractions(_ geo: HifzGeometry) -> [Double] {
        (1...HifzGeometry.juzCount).map { juz in
            let range = geo.globalRange(juz: juz)
            return Double(memorizedCount(in: range, geo)) / Double(range.count)
        }
    }

    func fraction(surah: Int, _ geo: HifzGeometry) -> Double {
        let count = geo.count(surah: surah)
        return count == 0 ? 0 : Double(memorizedCount(surah: surah)) / Double(count)
    }

    /// Whole-percent of the Quran memorized (rounded down so 100 means all).
    func percent(_ geo: HifzGeometry) -> Int {
        geo.total == 0 ? 0 : memorizedCount * 100 / geo.total
    }

    /// Pages that contain at least one memorized ayah, ascending.
    func reviewPages(_ geo: HifzGeometry) -> [Int] {
        var pages = Set<Int>()
        for (surah, ranges) in surahs {
            for range in ranges {
                let first = geo.page(surah: surah, ayah: range.from)
                let last = geo.page(surah: surah, ayah: range.to)
                pages.formUnion(first...last)
            }
        }
        return pages.sorted()
    }

    /// The memorized ayat printed on one page.
    func memorizedAyat(onPage page: Int, _ geo: HifzGeometry) -> [(surah: Int, ayah: Int)] {
        memorizedAyat(in: geo.globalRange(page: page), geo)
    }

    // MARK: Editing

    /// Marks `from...to` of `surah` (clamped to the surah's real ayah
    /// count). A range that falls entirely outside it does nothing.
    mutating func mark(surah: Int, from: Int, to: Int, _ geo: HifzGeometry, now: Int = 0) {
        guard let range = Self.clamped(surah: surah, from: from, to: to, geo) else { return }
        surahs[surah] = Self.normalized((surahs[surah] ?? []) + [range])
        if startedAt == 0 { startedAt = max(0, now) }
        prune(geo)
    }

    /// Removes `from...to` of `surah`, splitting a range when the hole is in
    /// its middle. A surah with nothing left loses its key.
    mutating func unmark(surah: Int, from: Int, to: Int, _ geo: HifzGeometry) {
        guard let cut = Self.clamped(surah: surah, from: from, to: to, geo),
              let ranges = surahs[surah] else { return }
        var kept: [HifzRange] = []
        for range in ranges {
            if range.to < cut.from || range.from > cut.to { kept.append(range); continue }
            if range.from < cut.from { kept.append(HifzRange(from: range.from, to: cut.from - 1)) }
            if range.to > cut.to { kept.append(HifzRange(from: cut.to + 1, to: range.to)) }
        }
        surahs[surah] = kept.isEmpty ? nil : kept
        if surahs.isEmpty { startedAt = 0 }
        prune(geo)
    }

    /// Drops review records of pages that no longer hold a memorized ayah.
    mutating func prune(_ geo: HifzGeometry) {
        guard !reviews.isEmpty else { return }
        let live = Set(reviewPages(geo))
        reviews = reviews.filter { live.contains($0.key) }
    }

    private static func clamped(surah: Int, from: Int, to: Int, _ geo: HifzGeometry) -> HifzRange? {
        guard (1...114).contains(surah) else { return nil }
        let low = max(1, min(from, to)), high = min(geo.count(surah: surah), max(from, to))
        return low <= high ? HifzRange(from: low, to: high) : nil
    }

    /// Sorted, with overlapping and ADJACENT ranges merged.
    static func normalized(_ ranges: [HifzRange]) -> [HifzRange] {
        var out: [HifzRange] = []
        for range in ranges.sorted(by: { ($0.from, $0.to) < ($1.from, $1.to) }) {
            if let last = out.last, range.from <= last.to + 1 {
                out[out.count - 1].to = max(last.to, range.to)
            } else {
                out.append(range)
            }
        }
        return out
    }

    // MARK: Review scheduling

    static func interval(level: Int) -> Int { HifzGeometry.intervals[min(max(level, 0), 5)] }

    /// First day on which the page is due again, or nil if never reviewed.
    func dueDay(page: Int) -> Int? {
        reviews[page].map { $0.last + Self.interval(level: $0.level) }
    }

    /// Pages due on `today` (an epoch day): reviewed ones, most overdue
    /// first, then pages never reviewed (due immediately), in page order.
    func due(today: Int, _ geo: HifzGeometry) -> [HifzDue] {
        var reviewed: [HifzDue] = []
        var fresh: [HifzDue] = []
        for page in reviewPages(geo) {
            if let record = reviews[page] {
                let day = record.last + Self.interval(level: record.level)
                if day <= today { reviewed.append(HifzDue(page: page, dueDay: day, lastDay: record.last)) }
            } else {
                fresh.append(HifzDue(page: page, dueDay: nil, lastDay: nil))
            }
        }
        reviewed.sort { ($0.dueDay ?? 0, $0.page) < ($1.dueDay ?? 0, $1.page) }
        return reviewed + fresh
    }

    /// Records a review of `page` finished on `today`.
    mutating func record(page: Int, rating: HifzRating, today: Int) {
        guard (1...HifzGeometry.pageCount).contains(page) else { return }
        let level = reviews[page]?.level ?? 0
        let next: Int
        switch rating {
        case .solid: next = min(5, level + 1)
        case .shaky: next = level
        case .forgot: next = 0
        }
        reviews[page] = HifzReview(last: today, level: next)
    }

    // MARK: Merge

    /// Union of memorized ranges; per page the later `last` wins (a tie
    /// keeps the local record); the earlier non-zero `startedAt` is kept.
    static func merged(local: HifzState, imported: HifzState, _ geo: HifzGeometry) -> HifzState {
        var out = local
        for (surah, ranges) in imported.surahs {
            out.surahs[surah] = normalized((out.surahs[surah] ?? []) + ranges)
        }
        for (page, theirs) in imported.reviews where theirs.last > (out.reviews[page]?.last ?? -1) {
            out.reviews[page] = theirs
        }
        let starts = [local.startedAt, imported.startedAt].filter { $0 > 0 }
        out.startedAt = starts.min() ?? 0
        out.prune(geo)
        return out
    }
}

// MARK: - Days

enum HifzDay {
    /// Days since 1970-01-01 of the LOCAL Gregorian calendar day of `date`.
    static func epochDay(for date: Date, calendar: Calendar = .current) -> Int {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return epochDay(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Howard Hinnant's days-from-civil, so no Calendar/locale is involved.
    static func epochDay(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}

// MARK: - JSON (strict, total)

extension HifzState {
    /// Compact JSON, fixed key order, numeric key order inside the maps —
    /// the same bytes on iOS and Android.
    func encoded() -> String {
        var out = "{\"surahs\":{"
        out += surahs.keys.sorted().map { surah in
            "\"\(surah)\":[" + (surahs[surah] ?? []).map { "[\($0.from),\($0.to)]" }.joined(separator: ",") + "]"
        }.joined(separator: ",")
        out += "},\"reviews\":{"
        out += reviews.keys.sorted().map { page in
            let record = reviews[page]!
            return "\"\(page)\":{\"last\":\(record.last),\"level\":\(record.level)}"
        }.joined(separator: ",")
        out += "},\"startedAt\":\(startedAt)}"
        return out
    }

    /// The same content as a JSON object for the backup file.
    func jsonObject() -> [String: Any] {
        var surahObject: [String: Any] = [:]
        for (surah, ranges) in surahs { surahObject["\(surah)"] = ranges.map { [$0.from, $0.to] } }
        var reviewObject: [String: Any] = [:]
        for (page, record) in reviews { reviewObject["\(page)"] = ["last": record.last, "level": record.level] }
        return ["surahs": surahObject, "reviews": reviewObject, "startedAt": startedAt]
    }

    /// Validates a decoded JSON object. Invalid entries (bad key, a range
    /// outside its surah, from > to, a page outside 1...604, a level outside
    /// 0...5) are dropped and counted; valid ranges are merged. Returns nil
    /// when `value` is not an object at all. Review records of pages that
    /// hold no memorized ayah are NOT judged here (that needs page data) —
    /// `HifzState.prune` does it when the state is applied.
    static func parse(_ value: Any?, ayahCounts: [Int]) -> (state: HifzState, dropped: Int)? {
        guard let root = value as? [String: Any] else { return nil }
        var state = HifzState()
        var dropped = 0
        func limit(_ surah: Int) -> Int { ayahCounts.count == 114 ? ayahCounts[surah - 1] : 286 }

        if let raw = root["surahs"], !(raw is NSNull) {
            if let map = raw as? [String: Any] {
                for (key, list) in map {
                    guard let surah = digits(key), (1...114).contains(surah) else { dropped += 1; continue }
                    guard let pairs = list as? [Any] else { dropped += 1; continue }
                    var ranges: [HifzRange] = []
                    for pair in pairs {
                        guard let two = pair as? [Any], two.count == 2,
                              let from = int(two[0]), let to = int(two[1]),
                              from >= 1, from <= to, to <= limit(surah) else { dropped += 1; continue }
                        ranges.append(HifzRange(from: from, to: to))
                    }
                    if !ranges.isEmpty { state.surahs[surah] = normalized(ranges) }
                }
            } else {
                dropped += 1
            }
        }
        if let raw = root["reviews"], !(raw is NSNull) {
            if let map = raw as? [String: Any] {
                for (key, entry) in map {
                    guard let page = digits(key), (1...HifzGeometry.pageCount).contains(page),
                          let dict = entry as? [String: Any],
                          let last = int(dict["last"]), last >= 0,
                          let level = int(dict["level"]), (0...5).contains(level)
                    else { dropped += 1; continue }
                    state.reviews[page] = HifzReview(last: last, level: level)
                }
            } else {
                dropped += 1
            }
        }
        if let raw = root["startedAt"], !(raw is NSNull) {
            if let seconds = int(raw), seconds >= 0 { state.startedAt = seconds } else { dropped += 1 }
        }
        return (state, dropped)
    }

    /// Parses the stored string (`hifz.v1`); nil when absent or unreadable.
    static func decode(_ string: String?, ayahCounts: [Int]) -> HifzState? {
        guard let string, let data = string.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return parse(object, ayahCounts: ayahCounts)?.state
    }

    /// ASCII digits only (no sign, no Arabic-Indic digits, no spaces).
    private static func digits(_ s: String) -> Int? {
        guard !s.isEmpty, s.count <= 4, s.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return nil }
        return Int(s)
    }

    /// Integral JSON numbers only, never booleans.
    private static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(), abs(double) < 1e15 else { return nil }
        return Int(double)
    }
}

// MARK: - Store

/// What the screens observe. Every change goes through one of the methods
/// below (called from button handlers), which persist immediately — nothing
/// ever writes defaults from a view body or an observer.
@MainActor
@Observable
final class HifzStore {
    nonisolated static let defaultsKey = "hifz.v1"

    private(set) var state: HifzState
    let geometry: HifzGeometry
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: () -> Date

    init(geometry: HifzGeometry, defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init) {
        self.geometry = geometry
        self.defaults = defaults
        self.clock = clock
        var loaded = HifzState.decode(defaults.string(forKey: Self.defaultsKey),
                                      ayahCounts: geometry.ayahCounts) ?? HifzState()
        loaded.prune(geometry)
        state = loaded
    }

    private static var shared: HifzStore?

    /// The app's one store, built from the bundled database.
    static func sharedInstance() -> HifzStore? {
        if let shared { return shared }
        guard let database = try? QuranDatabase(), let geometry = HifzGeometry(database: database) else { return nil }
        let store = HifzStore(geometry: geometry)
        shared = store
        return store
    }

    var today: Int { HifzDay.epochDay(for: clock()) }

    var hasMemorized: Bool { !state.isEmpty }

    func due() -> [HifzDue] { state.due(today: today, geometry) }

    func mark(surah: Int, from: Int, to: Int) {
        var next = state
        next.mark(surah: surah, from: from, to: to, geometry, now: Int(clock().timeIntervalSince1970))
        commit(next)
    }

    func unmark(surah: Int, from: Int, to: Int) {
        var next = state
        next.unmark(surah: surah, from: from, to: to, geometry)
        commit(next)
    }

    func toggle(surah: Int, ayah: Int) {
        if state.isMemorized(surah: surah, ayah: ayah) {
            unmark(surah: surah, from: ayah, to: ayah)
        } else {
            mark(surah: surah, from: ayah, to: ayah)
        }
    }

    func record(page: Int, rating: HifzRating) {
        var next = state
        next.record(page: page, rating: rating, today: today)
        commit(next)
    }

    /// Backup import: the state becomes exactly `new` (pruned against the
    /// real page layout first).
    func replace(with new: HifzState) {
        var next = new
        next.prune(geometry)
        commit(next)
    }

    private func commit(_ next: HifzState) {
        guard next != state else { return }
        state = next
        if next.isEmpty && next.reviews.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(next.encoded(), forKey: Self.defaultsKey)
        }
    }
}
