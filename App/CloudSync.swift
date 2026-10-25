import Foundation

/// Mirrors the small reading-progress values through iCloud's key-value
/// store so a new device picks up where the others left off. Only derived
/// progress numbers sync — never location or anything personal.
///
/// Kids mode rides along so a family's children, their stars and the parent
/// PIN survive an app removal or a new device: `kids.profiles` (a JSON
/// array, ~1–2 KB per child), `kids.activeProfile` and `kids.pinHash` (only
/// ever the salted hash). Ten keys and a few KB in all — far inside the KV
/// store's 1024-key / 1 MB limits.
enum CloudSync {
    private static let keys = [
        "khatmah.maxPage", "khatmah.goalDays", "khatmah.goalStart",
        "khatmah.goalStartPage", "khatmah.page", "reader.lastSurah", "reader.lastPage",
    ]
    /// String-valued keys, mirrored as strings (the list above is numeric).
    static let kidsKeys = [KidsMode.profilesKey, KidsMode.activeProfileKey, KidsPin.hashKey]

    @MainActor private static var started = false
    /// Local-only: set once this device has merged the remote kids roster.
    private static let firstPullKey = "kids.cloudPulled"

    /// Idempotent: the main tabs and the kids shell both call it, and only
    /// one of them is on screen at a time.
    @MainActor
    static func start() {
        guard !started else { return }
        started = true
        let store = NSUbiquitousKeyValueStore.default
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store, queue: .main
        ) { _ in
            Task { @MainActor in pullRemote() }
        }
        store.synchronize()
        pullRemote()
        pushLocal()
    }

    /// Called whenever local progress changes (cheap; values are tiny).
    static func pushLocal() {
        let store = NSUbiquitousKeyValueStore.default
        let defaults = UserDefaults.standard
        for key in keys {
            store.set(defaults.double(forKey: key), forKey: key)
        }
        // Kids data only once this device holds something real (see
        // `KidsMode.cloudReadyKey`): a fresh install's default child must
        // never overwrite the family's profiles before they download.
        if defaults.bool(forKey: KidsMode.cloudReadyKey) {
            for key in kidsKeys {
                if let value = defaults.string(forKey: key) { store.set(value, forKey: key) }
            }
        }
        store.synchronize()
    }

    /// Merge remote → local. Progress counters take the furthest value;
    /// plan settings follow whichever device set them last (KV store's
    /// last-writer-wins is fine for these).
    @MainActor
    private static func pullRemote() {
        let store = NSUbiquitousKeyValueStore.default
        let defaults = UserDefaults.standard
        let remoteMax = Int(store.double(forKey: "khatmah.maxPage"))
        if remoteMax > defaults.integer(forKey: "khatmah.maxPage") {
            defaults.set(remoteMax, forKey: "khatmah.maxPage")
        }
        let remoteFrontier = Int(store.double(forKey: "khatmah.page"))
        if remoteFrontier > defaults.integer(forKey: "khatmah.page") {
            defaults.set(remoteFrontier, forKey: "khatmah.page")
        }
        for key in ["khatmah.goalDays", "khatmah.goalStart", "khatmah.goalStartPage"] {
            let remote = store.double(forKey: key)
            if remote > 0 { defaults.set(remote, forKey: key) }
        }
        // goalDays is read as an integer elsewhere.
        let days = Int(store.double(forKey: "khatmah.goalDays"))
        if days > 0 { defaults.set(days, forKey: "khatmah.goalDays") }
        pullKids(store: store, defaults: defaults)
    }

    /// Remote decides who exists (deletions stick); a child on both sides
    /// keeps the best stars per surah. The PIN hash follows the remote
    /// (its removal travels as "").
    @MainActor
    private static func pullKids(store: NSUbiquitousKeyValueStore, defaults: UserDefaults) {
        var pulled = false
        if let remote = KidsMode.decodeProfiles(store.string(forKey: KidsMode.profilesKey)) {
            let local = KidsMode.roster(defaults: defaults)
            let remoteActive = store.string(forKey: KidsMode.activeProfileKey)
            // The FIRST pull on a device unions instead, so children that
            // only ever lived here (e.g. migrated from the single-child
            // keys) are added to the family rather than dropped; only
            // after that does the remote list decide membership.
            let firstPull = !defaults.bool(forKey: firstPullKey)
                && defaults.bool(forKey: KidsMode.cloudReadyKey)
            var merged = local.mergingRemote(remote, activeId: remoteActive)
            if firstPull {
                let onlyLocal = local.profiles.filter { mine in !remote.contains { $0.id == mine.id } }
                merged = merged.mergingImported(onlyLocal, activeId: nil)
            }
            defaults.set(true, forKey: firstPullKey)
            defaults.set(KidsMode.encodeProfiles(merged.profiles), forKey: KidsMode.profilesKey)
            defaults.set(merged.activeId, forKey: KidsMode.activeProfileKey)
            pulled = true
        }
        if let remotePin = store.string(forKey: KidsPin.hashKey),
           remotePin.isEmpty || KidsPin.isWellFormedHash(remotePin) {
            if remotePin != defaults.string(forKey: KidsPin.hashKey) {
                defaults.set(remotePin, forKey: KidsPin.hashKey)
                KidsPinKeychain.write(remotePin.isEmpty ? nil : remotePin)
            }
            pulled = true
        }
        if pulled { defaults.set(true, forKey: KidsMode.cloudReadyKey) }
    }
}
