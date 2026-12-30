import Foundation
import Combine

/// Persists custom device nicknames mapped by normalized uppercase MAC address in `UserDefaults`.
@MainActor
final class NicknameStore: ObservableObject {
    private static let storageKey = "rm_device_nicknames_v1"

    @Published private(set) var nicknames: [String: String] = [:]

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        load()
    }

    func nickname(for macAddress: String) -> String? {
        let key = normalizedKey(for: macAddress)
        guard !key.isEmpty else { return nil }
        let value = nicknames[key]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }

    func hasNickname(for macAddress: String) -> Bool {
        nickname(for: macAddress) != nil
    }

    func displayName(for device: RouterDevice) -> String {
        if let custom = nickname(for: device.macAddress) {
            return custom
        }
        return device.rawDisplayName
    }

    func displayName(forMAC macAddress: String, fallbackHostName: String? = nil) -> String {
        if let custom = nickname(for: macAddress) {
            return custom
        }
        if let host = fallbackHostName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !host.isEmpty,
           host.lowercased() != "unknown",
           host != "*" {
            return host
        }
        if !MACAddressAnalyzer.isLocallyAdministered(macAddress),
           let vendor = MACAddressAnalyzer.vendorName(for: macAddress) {
            return "\(vendor) Device"
        }
        return MACAddressAnalyzer.normalize(macAddress) ?? macAddress.uppercased()
    }

    func setNickname(_ nickname: String, for macAddress: String) {
        let key = normalizedKey(for: macAddress)
        guard !key.isEmpty else { return }

        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            nicknames.removeValue(forKey: key)
        } else {
            nicknames[key] = trimmed
        }
        persist()
    }

    func removeNickname(for macAddress: String) {
        let key = normalizedKey(for: macAddress)
        guard !key.isEmpty else { return }
        nicknames.removeValue(forKey: key)
        persist()
    }

    private func normalizedKey(for macAddress: String) -> String {
        MACAddressAnalyzer.normalize(macAddress) ?? macAddress.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func load() {
        if let stored = SharedAppStorage.dictionary(forKey: Self.storageKey) as? [String: String] {
            nicknames = stored
        }
    }

    private func persist() {
        SharedAppStorage.defaults.set(nicknames, forKey: Self.storageKey)
    }
}
