import Foundation
import Security

/// Secure Keychain wrapper for persisting router credentials when "Remember Me" is enabled.
enum KeychainService {
    private static let serviceName = "com.routermanager.hg630v2.credentials"

    static func save(_ value: String, forKey key: String) {
        guard let data = value.data(using: .utf8) else { return }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    static func load(forKey key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    static func delete(forKey key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Manages optional local persistence of router IP, username, and Keychain-stored password.
struct SavedCredentials {
    let routerIP: String
    let username: String
    let password: String
    let rememberMe: Bool
}

enum CredentialsStore {
    private static let routerIPKey = "rm_router_ip"
    private static let usernameKey = "rm_router_username"
    private static let rememberMeKey = "rm_remember_me"
    private static let passwordKeychainKey = "router_admin_password"

    static func load() -> SavedCredentials {
        let remember = SharedAppStorage.bool(forKey: rememberMeKey, defaultValue: false)
        let ip = SharedAppStorage.string(forKey: routerIPKey) ?? "192.168.1.1"
        let username = SharedAppStorage.string(forKey: usernameKey) ?? "admin"
        let password = remember ? (KeychainService.load(forKey: passwordKeychainKey) ?? "") : ""

        return SavedCredentials(
            routerIP: ip.isEmpty ? "192.168.1.1" : ip,
            username: username.isEmpty ? "admin" : username,
            password: password,
            rememberMe: remember
        )
    }

    static func save(routerIP: String, username: String, password: String, rememberMe: Bool) {
        let defaults = SharedAppStorage.defaults
        defaults.set(routerIP, forKey: routerIPKey)
        defaults.set(username, forKey: usernameKey)
        defaults.set(rememberMe, forKey: rememberMeKey)

        if rememberMe {
            KeychainService.save(password, forKey: passwordKeychainKey)
        } else {
            KeychainService.delete(forKey: passwordKeychainKey)
        }
    }

    static func clearSavedPassword() {
        SharedAppStorage.defaults.set(false, forKey: rememberMeKey)
        KeychainService.delete(forKey: passwordKeychainKey)
    }
}
