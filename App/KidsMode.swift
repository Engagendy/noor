import Foundation

/// Pure kids-mode rules: which surahs a child of a given age sees, how big
/// the text is, how many times each ayah repeats, and the star ledger.
///
/// Everything here is deliberately free of SwiftUI and of any singleton so
/// it can be unit tested, and it is the single source of truth mirrored by
/// the Android build. Kids mode NEVER changes the Quran text — only which
/// surahs are surfaced and how they are presented.
enum KidsMode {
    // MARK: Defaults keys (identical on Android)

    /// Bool, default false.
    static let enabledKey = "kids.enabled"
    /// LEGACY (single child): Int, default 7, valid 4…12. Read once by the
    /// migration in `roster(defaults:)`, never written — age now lives in
    /// each `KidsProfile` (`kids.profiles`).
    static let ageKey = "kids.age"
    /// LEGACY: `[String surahId: Int stars]`, 0…3 per surah. Migration only.
    static let starsKey = "kids.stars"
    /// LEGACY: Bool, default false — false = memorise (repeats), true =
    /// listen (each ayah once, straight through). Migration only.
    static let listenModeKey = "kids.listenMode"
    /// Bool, default false. Latches true the first time kids mode is ever
    /// enabled and is NEVER reset — see `reciterOnEnable`.
    static let reciterAppliedKey = "kids.reciterApplied"

    static let defaultAge = 7
    static let ageRange = 4...12
    /// The most stars one surah can earn.
    static let maxStars = 3

    // MARK: Age bands

    enum Band: CaseIterable {
        /// 4–6: Al-Fatiha + the last ten surahs.
        case youngest
        /// 7–9: Al-Fatiha + Juz Amma.
        case middle
        /// 10–12: the whole mushaf.
        case oldest
    }

    /// Ages outside 4…12 clamp into the range rather than failing: a
    /// corrupt or unset default must still open a usable shell.
    static func clampAge(_ age: Int) -> Int {
        min(max(age, ageRange.lowerBound), ageRange.upperBound)
    }

    static func band(age: Int) -> Band {
        switch clampAge(age) {
        case 4...6: .youngest
        case 7...9: .middle
        default: .oldest
        }
    }

    /// Surahs offered to a child of this age, in mushaf order.
    static func surahIds(age: Int) -> [Int] {
        switch band(age: age) {
        case .youngest: [1] + Array(105...114)
        case .middle: [1] + Array(78...114)
        case .oldest: Array(1...114)
        }
    }

    /// Multiplier applied to the reader's Quran text size.
    static func textScale(age: Int) -> Double {
        switch band(age: age) {
        case .youngest: 1.35
        case .middle: 1.2
        case .oldest: 1.0
        }
    }

    /// How many times each ayah is played before moving on.
    static func repeatCount(age: Int) -> Int {
        switch band(age: age) {
        case .youngest: 3
        case .middle: 2
        case .oldest: 1
        }
    }

    /// What a hand-set per-child count may be (`KidsProfile.repeats`).
    static let repeatsRange = 1...10

    /// Repeats actually used: listening never repeats, whatever the age;
    /// memorising uses the child's own count when one was set, else the
    /// age band's.
    static func repeatCount(age: Int, listenMode: Bool, override: Int? = nil) -> Int {
        guard !listenMode else { return 1 }
        if let override, repeatsRange.contains(override) { return override }
        return repeatCount(age: age)
    }

    /// The reader only shows the repetition indicator when it means
    /// something — never "1 of 1".
    static func showsRepeatIndicator(age: Int, listenMode: Bool, override: Int? = nil) -> Bool {
        repeatCount(age: age, listenMode: listenMode, override: override) > 1
    }

    /// The active child's hand-set count, if any.
    static func repeatsOverride(defaults: UserDefaults = .standard) -> Int? {
        activeProfile(defaults: defaults).repeats
    }

    static func setRepeats(_ count: Int, defaults: UserDefaults = .standard) {
        let clamped = min(max(count, repeatsRange.lowerBound), repeatsRange.upperBound)
        updateRoster(defaults: defaults) { roster in
            roster.updateActive { $0.repeats = clamped }
        }
    }

    /// Only the oldest band may leave the ayah-by-ayah layout.
    static func allowsFlowLayout(age: Int) -> Bool {
        band(age: age) == .oldest
    }

    /// The layout the kids reader opens in for this child: the younger
    /// bands are always ayah by ayah; 10–12 follow their stored choice and
    /// default to flowing text.
    static func readerLayout(for profile: KidsProfile) -> KidsReaderLayout {
        guard allowsFlowLayout(age: profile.age) else { return .ayah }
        return profile.readerLayout ?? .flow
    }

    // MARK: Child picker on entry

    /// Entering kids mode asks "Who is reading?" only when there is a
    /// choice to make — one child goes straight into the shell.
    static func needsChildPicker(profileCount: Int) -> Bool {
        profileCount > 1
    }

    /// The Settings toggle confirms an age ONLY for a lone child nobody has
    /// ever touched (the auto-created default, age 7): a roster the parent
    /// edited, migrated or pulled from iCloud is `cloudReady`, and ages are
    /// otherwise edited per child on the parent screen.
    static func needsAgeConfirmation(profileCount: Int, cloudReady: Bool) -> Bool {
        profileCount <= 1 && !cloudReady
    }

    static func needsAgeConfirmation(defaults: UserDefaults = .standard) -> Bool {
        let count = roster(defaults: defaults).profiles.count
        return needsAgeConfirmation(profileCount: count,
                                    cloudReady: defaults.bool(forKey: cloudReadyKey))
    }

    // MARK: Stored settings

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: enabledKey)
    }

    /// The ACTIVE child's age (see `KidsProfile`).
    static func age(defaults: UserDefaults = .standard) -> Int {
        activeProfile(defaults: defaults).age
    }

    static func setAge(_ age: Int, defaults: UserDefaults = .standard) {
        updateRoster(defaults: defaults) { roster in
            roster.updateActive { $0.age = clampAge(age) }
        }
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledKey)
    }

    /// The reciter to store when kids mode is switched on.
    ///
    /// The Muallim teaching recitation is applied ONCE in the app's
    /// lifetime: `kids.reciterApplied` latches on the first enable and
    /// disabling kids mode never clears it, so a parent who later picks a
    /// different sheikh keeps that choice across disable and re-enable.
    ///
    /// - Parameters:
    ///   - current: what `audio.reciter` holds right now.
    ///   - teaching: `Reciter.husaryMuallim.rawValue` (passed in so this
    ///     type stays free of the audio module).
    /// - Returns: the raw value the caller should store.
    static func reciterOnEnable(current: String, teaching: String,
                                defaults: UserDefaults = .standard) -> String {
        guard !defaults.bool(forKey: reciterAppliedKey) else { return current }
        defaults.set(true, forKey: reciterAppliedKey)
        return teaching
    }

    /// Memorise is the default: the teaching behaviour leads. Per child.
    static func isListenMode(defaults: UserDefaults = .standard) -> Bool {
        activeProfile(defaults: defaults).listenMode
    }

    static func setListenMode(_ listening: Bool, defaults: UserDefaults = .standard) {
        updateRoster(defaults: defaults) { roster in
            roster.updateActive { $0.listenMode = listening }
        }
    }

    // MARK: Stars (the active child's ledger)

    /// The whole ledger, surah id → stars earned (0…3).
    static func allStars(defaults: UserDefaults = .standard) -> [Int: Int] {
        activeProfile(defaults: defaults).allStars
    }

    static func stars(surahId: Int, defaults: UserDefaults = .standard) -> Int {
        activeProfile(defaults: defaults).stars(surahId: surahId)
    }

    static func totalStars(defaults: UserDefaults = .standard) -> Int {
        activeProfile(defaults: defaults).totalStars
    }

    /// One completed play of a surah = one star, up to three. Returns the
    /// new count for that surah (unchanged once it is already at three).
    @discardableResult
    static func awardStar(surahId: Int, defaults: UserDefaults = .standard) -> Int {
        updateRoster(defaults: defaults) { roster in
            var updated = 0
            roster.updateActive { updated = $0.awardStar(surahId: surahId) }
            return updated
        }
    }
}

/// The kids reader's two layouts. Raw values are the JSON contract shared
/// with Android (`KidsProfile.readerLayout`).
enum KidsReaderLayout: String, Codable, CaseIterable, Hashable {
    case flow
    case ayah
}
