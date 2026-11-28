import Adhan
import Foundation
import Observation

/// The five fard prayers, in order. The raw value is the index used in the
/// serialised log and the qada counts (shared verbatim with Android).
public enum FardPrayer: Int, CaseIterable, Identifiable, Sendable {
    case fajr, dhuhr, asr, maghrib, isha

    public var id: Int { rawValue }

    /// `nil` for sunrise — it is a boundary, not a prayer, and has no mark.
    public init?(_ prayer: Prayer) {
        switch prayer {
        case .fajr: self = .fajr
        case .dhuhr: self = .dhuhr
        case .asr: self = .asr
        case .maghrib: self = .maghrib
        case .isha: self = .isha
        case .sunrise: return nil
        }
    }

    public var name: LocalizedStringResource {
        switch self {
        case .fajr: "Fajr"
        case .dhuhr: "Dhuhr"
        case .asr: "Asr"
        case .maghrib: "Maghrib"
        case .isha: "Isha"
        }
    }
}

/// Unmarked is the default and is NEVER converted to missed automatically:
/// only what the user explicitly marked is counted.
public enum PrayerMark: Int, Sendable {
    case unmarked = 0, prayed = 1, missed = 2
}

/// The whole prayer log as a plain value: day key -> five marks, plus five
/// owed (qada) counts. Pure logic — storage lives in `PrayerLogStore`.
///
/// Serialised form (identical on Android, and what the backup file embeds):
///
///     {"days":{"2026-11-28":"01200"},"qada":[0,2,0,0,1]}
///
/// Each day is a 5-character string of digits (0 unmarked, 1 prayed,
/// 2 missed) in fajr…isha order. All-unmarked days are not stored.
public struct PrayerLog: Codable, Equatable, Sendable {
    public private(set) var days: [String: String] = [:]
    public private(set) var qada: [Int] = Array(repeating: 0, count: 5)

    public static let maxQada = 99_999

    public init() {}

    /// Builds a log from already-validated values (backup import): marks
    /// that are not five 0/1/2 digits are dropped, counts clamped.
    public init(days: [String: String], qada: [Int]) {
        self.days = days.filter { Self.isValidMarks($0.value) && $0.value != "00000" }
        self.qada = (0..<5).map { index in
            index < qada.count ? min(Self.maxQada, max(0, qada[index])) : 0
        }
    }

    /// Exactly five characters, each 0, 1 or 2.
    public static func isValidMarks(_ marks: String) -> Bool {
        marks.utf8.count == 5 && marks.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x32 }
    }

    /// Backup merge: per day and prayer, a local unmarked slot takes the
    /// imported mark and a local mark always wins; owed counts are the larger
    /// of the two. The +1/-1 qada deltas are deliberately NOT re-applied —
    /// both counts already include the days they came from.
    public static func merged(local: PrayerLog, imported: PrayerLog) -> PrayerLog {
        var days = local.days
        for (key, incoming) in imported.days {
            let mine = Array(days[key] ?? "00000")
            let theirs = Array(incoming)
            guard mine.count == 5, theirs.count == 5 else { continue }
            let next = (0..<5).map { mine[$0] == "0" ? theirs[$0] : mine[$0] }
            let text = String(next)
            days[key] = text == "00000" ? nil : text
        }
        let qada = (0..<5).map { max(local.qada[$0], imported.qada[$0]) }
        return PrayerLog(days: days, qada: qada)
    }

    // MARK: Day keys

    /// `yyyy-MM-dd` in the local Gregorian calendar and the calendar's time
    /// zone, built from numeric components — never localized digits, even in
    /// an Arabic locale or with a Hijri/Buddhist device calendar.
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", locale: Locale(identifier: "en_US_POSIX"),
                      parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    // MARK: Reading

    public func mark(_ prayer: FardPrayer, on dayKey: String) -> PrayerMark {
        guard let raw = days[dayKey] else { return .unmarked }
        let chars = Array(raw)
        guard chars.count == 5, let value = chars[prayer.rawValue].wholeNumberValue else {
            return .unmarked
        }
        return PrayerMark(rawValue: value) ?? .unmarked
    }

    public func marks(on dayKey: String) -> [PrayerMark] {
        FardPrayer.allCases.map { mark($0, on: dayKey) }
    }

    public func prayedCount(on dayKey: String) -> Int {
        marks(on: dayKey).filter { $0 == .prayed }.count
    }

    public func isComplete(_ dayKey: String) -> Bool { prayedCount(on: dayKey) == 5 }

    /// How many of `dayKeys` have all five prayers marked prayed.
    public func completeDays(in dayKeys: [String]) -> Int {
        dayKeys.filter { isComplete($0) }.count
    }

    public func owed(_ prayer: FardPrayer) -> Int { qada[prayer.rawValue] }

    // MARK: Mutating

    /// Sets a mark and applies the qada delta of the transition: entering
    /// missed adds 1, leaving it removes 1 (never below 0). prayed <->
    /// unmarked leaves the counts alone.
    public mutating func set(_ mark: PrayerMark, for prayer: FardPrayer, on dayKey: String) {
        let old = self.mark(prayer, on: dayKey)
        guard old != mark else { return }
        var chars = Array(days[dayKey] ?? "00000")
        if chars.count != 5 { chars = Array("00000") }
        chars[prayer.rawValue] = Character(String(mark.rawValue))
        let next = String(chars)
        if next == "00000" { days[dayKey] = nil } else { days[dayKey] = next }
        if mark == .missed {
            qada[prayer.rawValue] = min(Self.maxQada, qada[prayer.rawValue] + 1)
        } else if old == .missed {
            qada[prayer.rawValue] = max(0, qada[prayer.rawValue] - 1)
        }
    }

    /// "Made up one": decrement, never below 0.
    public mutating func madeUpOne(_ prayer: FardPrayer) {
        qada[prayer.rawValue] = max(0, qada[prayer.rawValue] - 1)
    }

    /// Manual count (older debts from before using the app), clamped 0…max.
    public mutating func setOwed(_ count: Int, for prayer: FardPrayer) {
        qada[prayer.rawValue] = min(Self.maxQada, max(0, count))
    }

    // MARK: Decoding hardening

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawDays = try container.decodeIfPresent([String: String].self, forKey: .days) ?? [:]
        days = rawDays.filter { $0.value.count == 5 && $0.value != "00000" }
        let rawQada = try container.decodeIfPresent([Int].self, forKey: .qada) ?? []
        qada = (0..<5).map { index in
            index < rawQada.count ? min(Self.maxQada, max(0, rawQada[index])) : 0
        }
    }

    private enum CodingKeys: String, CodingKey { case days, qada }
}

/// Persists the log as one JSON string under `prayer.log` in UserDefaults
/// (the same place the khatmah plan and athkar favourites live) and
/// publishes it for the Prayer tab, the log screen and Today.
/// Mutated only from handlers, never from a view body.
@Observable
@MainActor
public final class PrayerLogStore {
    public static let defaultsKey = "prayer.log"

    public private(set) var log: PrayerLog
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let text = defaults.string(forKey: Self.defaultsKey),
           let data = text.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(PrayerLog.self, from: data) {
            log = decoded
        } else {
            log = PrayerLog()
        }
    }

    public func set(_ mark: PrayerMark, for prayer: FardPrayer, on dayKey: String) {
        var next = log
        next.set(mark, for: prayer, on: dayKey)
        commit(next)
    }

    public func madeUpOne(_ prayer: FardPrayer) {
        var next = log
        next.madeUpOne(prayer)
        commit(next)
    }

    public func setOwed(_ count: Int, for prayer: FardPrayer) {
        var next = log
        next.setOwed(count, for: prayer)
        commit(next)
    }

    /// Backup import: the whole log becomes `next`.
    public func replace(_ next: PrayerLog) { commit(next) }

    /// Re-reads the stored log (another instance — the backup importer —
    /// wrote it).
    public func reload() {
        if let text = defaults.string(forKey: Self.defaultsKey),
           let data = text.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(PrayerLog.self, from: data) {
            if decoded != log { log = decoded }
        } else if log != PrayerLog() {
            log = PrayerLog()
        }
    }

    private func commit(_ next: PrayerLog) {
        guard next != log else { return }
        log = next
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(next), let text = String(data: data, encoding: .utf8) {
            defaults.set(text, forKey: Self.defaultsKey)
        }
    }
}
