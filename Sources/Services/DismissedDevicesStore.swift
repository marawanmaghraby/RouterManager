import Foundation
import Combine

/// Persists locally dismissed offline device MAC addresses (normalized uppercase) in `UserDefaults`.
/// Dismissed offline devices are hidden from BOTH the `Offline` and `All` views until they reconnect
/// and become Online again (Smart Re-appear Rule).
@MainActor
final class DismissedDevicesStore: ObservableObject {
    private static let storageKey = "rm_dismissed_offline_macs_v1"

    @Published private(set) var dismissedMACs: Set<String> = []

    init() {
        load()
    }

    func isDismissed(_ macAddress: String) -> Bool {
        let key = normalizedKey(for: macAddress)
        guard !key.isEmpty else { return false }
        return dismissedMACs.contains(key)
    }

    func dismiss(macAddress: String) {
        let key = normalizedKey(for: macAddress)
        guard !key.isEmpty else { return }
        if dismissedMACs.insert(key).inserted {
            persist()
        }
    }

    func dismiss(macAddresses: [String]) {
        var changed = false
        for mac in macAddresses {
            let key = normalizedKey(for: mac)
            guard !key.isEmpty else { continue }
            if dismissedMACs.insert(key).inserted {
                changed = true
            }
        }
        if changed {
            persist()
        }
    }

    func unDismiss(macAddress: String) {
        let key = normalizedKey(for: macAddress)
        guard !key.isEmpty else { return }
        if dismissedMACs.remove(key) != nil {
            persist()
        }
    }

    /// Smart Re-appear Rule: Any previously dismissed device that is now Online automatically
    /// reappears so Unknown Devices Radar and live client monitoring stay accurate.
    func unDismissOnlineDevices(_ devices: [RouterDevice]) {
        var changed = false
        for device in devices where device.isActive && !device.macAddress.isEmpty {
            let key = normalizedKey(for: device.macAddress)
            if dismissedMACs.remove(key) != nil {
                changed = true
            }
        }
        if changed {
            persist()
        }
    }

    func clearAll() {
        guard !dismissedMACs.isEmpty else { return }
        dismissedMACs.removeAll()
        persist()
    }

    private func normalizedKey(for macAddress: String) -> String {
        MACAddressAnalyzer.normalize(macAddress) ?? macAddress.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func load() {
        if let arr = SharedAppStorage.defaults.stringArray(forKey: Self.storageKey) {
            dismissedMACs = Set(arr)
        } else if let legacy = UserDefaults.standard.stringArray(forKey: Self.storageKey) {
            dismissedMACs = Set(legacy)
            persist()
        }
    }

    private func persist() {
        SharedAppStorage.defaults.set(Array(dismissedMACs), forKey: Self.storageKey)
    }
}
