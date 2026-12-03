import Foundation
import Security

/// Secrets that don't belong in a settings file (Google Calendar clients and sign-ins), all in one Keychain item
/// as JSON, read once and kept in memory. Friday is signed per build, so macOS asks again for each item on a new
/// build: one item means one prompt per build, however many secrets there are.
enum Secrets {
    /// Selftests keep their own item, so they never touch (or prompt for) the real one.
    static let service = "com.kristianvastveit.friday.keys" + (CommandLine.arguments.contains("--selftest") ? ".selftest" : "")
    static let account = "friday-secrets"

    private static let lock = NSLock()
    private static var cache: [String: String]?
    private static var unavailable = false

    static func read(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return load()?[key]
    }

    /// Drops the in-memory copy so a value written by another Friday process (`--set-google-client`) is seen.
    static func reload() {
        lock.lock(); cache = nil; unavailable = false; lock.unlock()
    }

    @discardableResult
    static func write(_ value: String, _ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard var all = fetch() ?? load() else { return false }
        if all[key] == (value.isEmpty ? nil : value) { cache = all; return true }
        all[key] = value.isEmpty ? nil : value
        guard store(all) else { return false }
        cache = all
        return true
    }

    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    /// Returns nil when the Keychain refused (for example the prompt was cancelled), and won't ask again this launch.
    private static func load() -> [String: String]? {
        if let cache { return cache }
        if unavailable { return nil }
        var status: OSStatus = errSecSuccess
        if let stored = fetch(&status) {
            cache = stored
            return stored
        }
        guard status == errSecItemNotFound else {
            unavailable = true
            Log.write("secrets: Keychain read failed (\(status)); not asking again until Friday restarts")
            return nil
        }
        cache = [:]
        return [:]
    }

    private static func fetch() -> [String: String]? {
        var status: OSStatus = errSecSuccess
        return fetch(&status)
    }

    private static func fetch(_ status: inout OSStatus) -> [String: String]? {
        var request = base
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        status = SecItemCopyMatching(request as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private static func store(_ all: [String: String]) -> Bool {
        if all.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(all) else { return false }
        var status = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "Friday secrets"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess { Log.write("secrets: Keychain write failed (\(status))") }
        return status == errSecSuccess
    }

    static func selftest() -> Bool {
        guard service.hasSuffix(".selftest") else { print("secrets selftest: refusing to run on the real Keychain item"); return false }
        func reset() {
            lock.lock(); cache = nil; unavailable = false; lock.unlock()
            SecItemDelete(base as CFDictionary)
        }
        reset()
        defer { reset() }
        guard read("a") == nil, write("one", "a"), write("two", "b"), read("a") == "one" else { print("secrets selftest: write failed"); return false }
        guard write("", "a"), read("a") == nil else { print("secrets selftest: clear failed"); return false }
        lock.lock(); cache = nil; lock.unlock()
        guard read("b") == "two", fetch()?.count == 1 else { print("secrets selftest: reload failed"); return false }
        guard write("", "b"), fetch() == nil else { print("secrets selftest: empty store left an item"); return false }
        print("secrets selftest: passed")
        return true
    }
}
