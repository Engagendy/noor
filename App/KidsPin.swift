import CryptoKit
import DesignSystem
import Foundation
import Security

/// The optional parent PIN that replaces the arithmetic gate.
///
/// Stored as `"<salt-hex>:<sha256-hex>"` — never the PIN itself. On Apple
/// platforms the hash lives in the Keychain (survives app removal) and is
/// mirrored to `kids.pinHash` in UserDefaults, which is what iCloud and the
/// export file carry. Empty or absent = no PIN.
enum KidsPin {
    /// Same key on Android.
    static let hashKey = "kids.pinHash"
    static let keychainService = "com.engagendy.Noor.kids"
    static let keychainAccount = "pinHash"
    static let lengthRange = 4...6
    static let saltLength = 16

    // MARK: Pure hashing

    /// 4–6 ASCII digits after folding Arabic-Indic / Persian digits.
    static func normalized(_ pin: String) -> String? {
        let digits = pin.normalizedWesternDigits
        guard lengthRange.contains(digits.count),
              digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return digits
    }

    static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func bytes(fromHex hex: String) -> [UInt8]? {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }

    static func randomSalt() -> [UInt8] {
        var salt = [UInt8](repeating: 0, count: saltLength)
        if SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) != errSecSuccess {
            salt = (0..<saltLength).map { _ in UInt8.random(in: .min ... .max) }
        }
        return salt
    }

    /// SHA-256 over the raw salt bytes followed by the PIN's UTF-8 bytes.
    static func digest(salt: [UInt8], pin: String) -> String {
        hex(SHA256.hash(data: Data(salt) + Data(pin.utf8)))
    }

    /// The textual reading of "salt+pin" (hex salt string + PIN), accepted
    /// on verify so a hash written that way by another build still works.
    static func textualDigest(saltHex: String, pin: String) -> String {
        hex(SHA256.hash(data: Data((saltHex + pin).utf8)))
    }

    /// `"<salt-hex>:<sha256-hex>"`, or nil when the PIN is not 4–6 digits.
    static func makeHash(pin: String, salt: [UInt8] = randomSalt()) -> String? {
        guard let pin = normalized(pin) else { return nil }
        return "\(hex(salt)):\(digest(salt: salt, pin: pin))"
    }

    static func isWellFormedHash(_ stored: String) -> Bool {
        let parts = stored.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].count == 64,
              bytes(fromHex: String(parts[0])) != nil,
              bytes(fromHex: String(parts[1])) != nil else { return false }
        return true
    }

    static func verify(pin: String, against stored: String) -> Bool {
        guard let pin = normalized(pin), isWellFormedHash(stored) else { return false }
        let parts = stored.split(separator: ":").map(String.init)
        let saltHex = parts[0]
        let expected = parts[1].lowercased()
        guard let salt = bytes(fromHex: saltHex) else { return false }
        return constantTimeEqual(digest(salt: salt, pin: pin), expected)
            || constantTimeEqual(textualDigest(saltHex: saltHex, pin: pin), expected)
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // MARK: Stored hash

    /// The current hash, or nil when no PIN is set.
    ///
    /// UserDefaults is the live copy (iCloud and imports write there); the
    /// Keychain is the copy that outlives an app removal. When defaults has
    /// nothing at all — a reinstall — the Keychain copy is restored into it.
    static func storedHash(defaults: UserDefaults = .standard,
                           keychain: Bool = true) -> String? {
        if let mirrored = defaults.string(forKey: hashKey) {
            if keychain, KidsPinKeychain.read() != (mirrored.isEmpty ? nil : mirrored) {
                KidsPinKeychain.write(mirrored.isEmpty ? nil : mirrored)
            }
            return mirrored.isEmpty ? nil : mirrored
        }
        guard keychain, let saved = KidsPinKeychain.read(), isWellFormedHash(saved) else { return nil }
        defaults.set(saved, forKey: hashKey)
        return saved
    }

    static func isSet(defaults: UserDefaults = .standard, keychain: Bool = true) -> Bool {
        storedHash(defaults: defaults, keychain: keychain) != nil
    }

    /// Writes (or with nil, clears) the hash in both places. Clearing
    /// stores "" rather than removing the key so iCloud carries the removal.
    static func store(_ hash: String?, defaults: UserDefaults = .standard, keychain: Bool = true) {
        defaults.set(hash ?? "", forKey: hashKey)
        if keychain { KidsPinKeychain.write(hash) }
        defaults.set(true, forKey: KidsMode.cloudReadyKey)
        if defaults == .standard { CloudSync.pushLocal() }
    }

    @discardableResult
    static func setPin(_ pin: String, defaults: UserDefaults = .standard, keychain: Bool = true) -> Bool {
        guard let hash = makeHash(pin: pin) else { return false }
        store(hash, defaults: defaults, keychain: keychain)
        return true
    }

    static func check(_ pin: String, defaults: UserDefaults = .standard, keychain: Bool = true) -> Bool {
        guard let stored = storedHash(defaults: defaults, keychain: keychain) else { return false }
        return verify(pin: pin, against: stored)
    }
}

// MARK: - Wrong-attempt limit

/// Five wrong PINs → a 30-second pause. Persisted locally (never synced)
/// so closing and reopening the pad does not reset the count.
struct KidsPinAttempts: Equatable {
    static let maxFailures = 5
    static let cooldown: TimeInterval = 30
    static let failuresKey = "kids.pinFailures"
    static let lockedUntilKey = "kids.pinLockedUntil"

    var failures: Int = 0
    var lockedUntil: Date?

    func isLocked(now: Date = Date()) -> Bool {
        guard let lockedUntil else { return false }
        return now < lockedUntil
    }

    func secondsRemaining(now: Date = Date()) -> Int {
        guard let lockedUntil, now < lockedUntil else { return 0 }
        return Int(lockedUntil.timeIntervalSince(now).rounded(.up))
    }

    mutating func recordFailure(now: Date = Date()) {
        if let lockedUntil, now >= lockedUntil { self.lockedUntil = nil }
        failures += 1
        if failures >= Self.maxFailures {
            failures = 0
            lockedUntil = now.addingTimeInterval(Self.cooldown)
        }
    }

    mutating func recordSuccess() {
        failures = 0
        lockedUntil = nil
    }

    static func load(defaults: UserDefaults = .standard) -> KidsPinAttempts {
        let until = defaults.double(forKey: lockedUntilKey)
        return KidsPinAttempts(failures: defaults.integer(forKey: failuresKey),
                               lockedUntil: until > 0 ? Date(timeIntervalSince1970: until) : nil)
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(failures, forKey: Self.failuresKey)
        defaults.set(lockedUntil?.timeIntervalSince1970 ?? 0, forKey: Self.lockedUntilKey)
    }
}

// MARK: - Keychain

enum KidsPinKeychain {
    private static var baseQuery: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: KidsPin.keychainService,
            kSecAttrAccount as String: KidsPin.keychainAccount,
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    static func read() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }

    static func write(_ value: String?) {
        SecItemDelete(baseQuery as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var query = baseQuery
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }
}
