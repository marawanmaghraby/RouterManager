import Foundation

/// Provides App Group shared `UserDefaults` when available (e.g. signed with App Group entitlement),
/// with an automatic, crash-free fallback to `UserDefaults.standard` for sideloaded / Container builds.
enum SharedAppStorage {
    static let appGroupID = "group.com.routermanager.hg630v2"

    /// Returns `true` only when the current signing / container environment actually grants the App Group container.
    static var isAppGroupAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil
    }

    static var defaults: UserDefaults {
        if isAppGroupAvailable, let shared = UserDefaults(suiteName: appGroupID) {
            return shared
        }
        return .standard
    }

    /// Reads a string from shared storage, transparently falling back to `UserDefaults.standard`
    /// if a legacy key was saved before App Groups were enabled.
    static func string(forKey key: String) -> String? {
        let store = defaults
        if let val = store.string(forKey: key) {
            return val
        }
        if store !== UserDefaults.standard, let legacy = UserDefaults.standard.string(forKey: key) {
            store.set(legacy, forKey: key)
            return legacy
        }
        return nil
    }

    static func data(forKey key: String) -> Data? {
        let store = defaults
        if let val = store.data(forKey: key) {
            return val
        }
        if store !== UserDefaults.standard, let legacy = UserDefaults.standard.data(forKey: key) {
            store.set(legacy, forKey: key)
            return legacy
        }
        return nil
    }

    static func dictionary(forKey key: String) -> [String: Any]? {
        let store = defaults
        if let val = store.dictionary(forKey: key) {
            return val
        }
        if store !== UserDefaults.standard, let legacy = UserDefaults.standard.dictionary(forKey: key) {
            store.set(legacy, forKey: key)
            return legacy
        }
        return nil
    }

    static func bool(forKey key: String, defaultValue: Bool = false) -> Bool {
        let store = defaults
        if store.object(forKey: key) != nil {
            return store.bool(forKey: key)
        }
        if store !== UserDefaults.standard, UserDefaults.standard.object(forKey: key) != nil {
            let legacy = UserDefaults.standard.bool(forKey: key)
            store.set(legacy, forKey: key)
            return legacy
        }
        return defaultValue
    }

    static func double(forKey key: String) -> Double {
        let store = defaults
        if store.object(forKey: key) != nil {
            return store.double(forKey: key)
        }
        if store !== UserDefaults.standard, UserDefaults.standard.object(forKey: key) != nil {
            let legacy = UserDefaults.standard.double(forKey: key)
            store.set(legacy, forKey: key)
            return legacy
        }
        return 0
    }
}
