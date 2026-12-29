import Foundation
import Combine

/// Persists user-defined Custom DNS Primary & Secondary IPv4 addresses locally in `UserDefaults`.
@MainActor
final class CustomDNSStore: ObservableObject {
    private static let primaryKey = "rm_custom_dns_primary_v1"
    private static let secondaryKey = "rm_custom_dns_secondary_v1"

    @Published private(set) var primaryDNS: String = ""
    @Published private(set) var secondaryDNS: String = ""

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        load()
    }

    var hasSavedDNS: Bool {
        IPv4Validator.isValidDNSServer(primaryDNS)
    }

    var summaryText: String {
        guard !primaryDNS.isEmpty else {
            return "Not configured yet"
        }
        if secondaryDNS.isEmpty {
            return primaryDNS
        }
        return "\(primaryDNS)  •  \(secondaryDNS)"
    }

    func save(primary: String, secondary: String) {
        let normalizedPrimary = IPv4Validator.normalize(primary) ?? primary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecondary = secondary.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSecondary = trimmedSecondary.isEmpty
            ? ""
            : (IPv4Validator.normalize(trimmedSecondary) ?? trimmedSecondary)

        primaryDNS = normalizedPrimary
        secondaryDNS = normalizedSecondary

        userDefaults.set(normalizedPrimary, forKey: Self.primaryKey)
        userDefaults.set(normalizedSecondary, forKey: Self.secondaryKey)
    }

    func clear() {
        primaryDNS = ""
        secondaryDNS = ""
        userDefaults.removeObject(forKey: Self.primaryKey)
        userDefaults.removeObject(forKey: Self.secondaryKey)
    }

    private func load() {
        primaryDNS = userDefaults.string(forKey: Self.primaryKey) ?? ""
        secondaryDNS = userDefaults.string(forKey: Self.secondaryKey) ?? ""
    }
}
