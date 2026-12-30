import Foundation
import Combine

/// Persists user-defined Custom DNS Primary & Secondary IPv4 addresses and
/// NextDNS Dynamic IP Auto-Link settings locally in shared storage (`UserDefaults` / App Group).
@MainActor
final class CustomDNSStore: ObservableObject {
    static let nextDNSUpdateURLPrefix = NextDNSQuickLinker.urlPrefix
    static let autoLinkThrottleInterval: TimeInterval = 5 * 60

    private static let primaryKey = "rm_custom_dns_primary_v1"
    private static let secondaryKey = "rm_custom_dns_secondary_v1"
    private static let nextDNSURLKey = NextDNSQuickLinker.nextDNSURLKey
    private static let autoLinkEnabledKey = "rm_nextdns_auto_link_enabled_v1"
    private static let lastLinkedDateKey = NextDNSQuickLinker.lastLinkedDateKey
    private static let lastLinkStatusKey = NextDNSQuickLinker.lastLinkStatusKey
    private static let lastLinkSucceededKey = NextDNSQuickLinker.lastLinkSucceededKey
    private static let customDNSSelectedKey = "rm_custom_dns_selected_v1"

    @Published private(set) var primaryDNS: String = ""
    @Published private(set) var secondaryDNS: String = ""

    @Published private(set) var nextDNSUpdateURL: String = ""
    @Published var autoLinkOnAppOpen: Bool = true {
        didSet {
            guard isLoaded else { return }
            SharedAppStorage.defaults.set(autoLinkOnAppOpen, forKey: Self.autoLinkEnabledKey)
        }
    }
    @Published private(set) var isCustomDNSSelected: Bool = false
    @Published private(set) var isLinkingNextDNS: Bool = false
    @Published private(set) var lastLinkedDate: Date?
    @Published private(set) var lastLinkStatus: String = ""
    @Published private(set) var lastLinkSucceeded: Bool = false

    private var isLoaded = false
    private var lastAutoLinkAttemptDate: Date?

    init() {
        load()
        isLoaded = true
    }

    // MARK: - Custom DNS Properties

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

    // MARK: - NextDNS Update URL Validation

    var hasValidNextDNSUpdateURL: Bool {
        Self.validatedNextDNSURL(nextDNSUpdateURL) != nil
    }

    nonisolated static func validatedNextDNSURL(_ raw: String) -> URL? {
        NextDNSQuickLinker.validatedURL(raw)
    }

    nonisolated static func nextDNSValidationError(for raw: String, isRequired: Bool = false) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return isRequired ? "Enter your NextDNS Update URL." : nil
        }
        if !trimmed.hasPrefix(nextDNSUpdateURLPrefix) {
            return "URL must start with \(nextDNSUpdateURLPrefix)"
        }
        if validatedNextDNSURL(trimmed) == nil {
            return "Enter a complete NextDNS Update URL (e.g. https://link-ip.nextdns.io/...)."
        }
        return nil
    }

    var formattedLastLinkedDate: String {
        guard let date = lastLinkedDate else {
            return "Never"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    // MARK: - Persistence Actions

    func reloadFromStorage() {
        isLoaded = false
        load()
        isLoaded = true
    }

    func save(primary: String, secondary: String) {
        let normalizedPrimary = IPv4Validator.normalize(primary) ?? primary.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecondary = secondary.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSecondary = trimmedSecondary.isEmpty
            ? ""
            : (IPv4Validator.normalize(trimmedSecondary) ?? trimmedSecondary)

        primaryDNS = normalizedPrimary
        secondaryDNS = normalizedSecondary

        let store = SharedAppStorage.defaults
        store.set(normalizedPrimary, forKey: Self.primaryKey)
        store.set(normalizedSecondary, forKey: Self.secondaryKey)
    }

    func saveNextDNSUpdateURL(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let hadValidBefore = hasValidNextDNSUpdateURL
        nextDNSUpdateURL = trimmed
        let store = SharedAppStorage.defaults
        store.set(trimmed, forKey: Self.nextDNSURLKey)

        // Default Auto-Link to ON when the user saves a valid Update URL for the first time
        if !hadValidBefore && Self.validatedNextDNSURL(trimmed) != nil {
            if store.object(forKey: Self.autoLinkEnabledKey) == nil {
                autoLinkOnAppOpen = true
            }
        }
    }

    func setCustomDNSSelected(_ selected: Bool) {
        if isCustomDNSSelected != selected {
            isCustomDNSSelected = selected
            SharedAppStorage.defaults.set(selected, forKey: Self.customDNSSelectedKey)
        }
    }

    func clear() {
        primaryDNS = ""
        secondaryDNS = ""
        let store = SharedAppStorage.defaults
        store.removeObject(forKey: Self.primaryKey)
        store.removeObject(forKey: Self.secondaryKey)
    }

    // MARK: - NextDNS Linked IP Networking

    @discardableResult
    func linkNextDNSIP(using urlOverride: String? = nil) async -> Bool {
        guard !isLinkingNextDNS else { return false }

        let candidate = (urlOverride ?? nextDNSUpdateURL).trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate != nextDNSUpdateURL && Self.validatedNextDNSURL(candidate) != nil {
            saveNextDNSUpdateURL(candidate)
        }

        isLinkingNextDNS = true
        defer { isLinkingNextDNS = false }

        let result = await NextDNSQuickLinker.link(urlString: candidate)
        lastLinkSucceeded = result.succeeded
        lastLinkStatus = result.statusMessage
        if let ts = result.timestamp {
            lastLinkedDate = ts
            lastAutoLinkAttemptDate = ts
        }
        return result.succeeded
    }

    /// Silently links the current public IP with NextDNS on app launch / foreground resume.
    /// Runs only when Auto-Link is ON, Custom DNS is selected/active, a valid Update URL is saved,
    /// and at least 5 minutes have elapsed since the last link/attempt.
    func autoLinkNextDNSIfNeeded(knownRouterProfile: DNSFilterProfile? = nil) async {
        guard autoLinkOnAppOpen else { return }
        guard hasValidNextDNSUpdateURL else { return }
        guard !isLinkingNextDNS else { return }

        let customActive: Bool
        if let profile = knownRouterProfile {
            customActive = (profile == .custom)
        } else {
            customActive = isCustomDNSSelected
        }
        guard customActive else { return }

        let now = Date()
        if let lastAttempt = lastAutoLinkAttemptDate,
           now.timeIntervalSince(lastAttempt) < Self.autoLinkThrottleInterval {
            return
        }
        if let lastSuccess = lastLinkedDate,
           now.timeIntervalSince(lastSuccess) < Self.autoLinkThrottleInterval {
            return
        }

        lastAutoLinkAttemptDate = now
        _ = await linkNextDNSIP()
    }

    // MARK: - Private Helpers

    private func load() {
        primaryDNS = SharedAppStorage.string(forKey: Self.primaryKey) ?? ""
        secondaryDNS = SharedAppStorage.string(forKey: Self.secondaryKey) ?? ""
        nextDNSUpdateURL = SharedAppStorage.string(forKey: Self.nextDNSURLKey) ?? ""
        autoLinkOnAppOpen = SharedAppStorage.bool(forKey: Self.autoLinkEnabledKey, defaultValue: true)
        isCustomDNSSelected = SharedAppStorage.bool(forKey: Self.customDNSSelectedKey, defaultValue: false)

        let timestamp = SharedAppStorage.double(forKey: Self.lastLinkedDateKey)
        lastLinkedDate = timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
        lastLinkStatus = SharedAppStorage.string(forKey: Self.lastLinkStatusKey) ?? ""
        lastLinkSucceeded = SharedAppStorage.bool(forKey: Self.lastLinkSucceededKey, defaultValue: false)
    }
}
