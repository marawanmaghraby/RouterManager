import Foundation
import Combine

/// Persists user-defined Custom DNS Primary & Secondary IPv4 addresses and
/// NextDNS Dynamic IP Auto-Link settings locally in `UserDefaults` only.
@MainActor
final class CustomDNSStore: ObservableObject {
    static let nextDNSUpdateURLPrefix = "https://link-ip.nextdns.io/"
    static let autoLinkThrottleInterval: TimeInterval = 5 * 60

    private static let primaryKey = "rm_custom_dns_primary_v1"
    private static let secondaryKey = "rm_custom_dns_secondary_v1"
    private static let nextDNSURLKey = "rm_nextdns_update_url_v1"
    private static let autoLinkEnabledKey = "rm_nextdns_auto_link_enabled_v1"
    private static let lastLinkedDateKey = "rm_nextdns_last_linked_date_v1"
    private static let lastLinkStatusKey = "rm_nextdns_last_link_status_v1"
    private static let lastLinkSucceededKey = "rm_nextdns_last_link_succeeded_v1"
    private static let customDNSSelectedKey = "rm_custom_dns_selected_v1"

    @Published private(set) var primaryDNS: String = ""
    @Published private(set) var secondaryDNS: String = ""

    @Published private(set) var nextDNSUpdateURL: String = ""
    @Published var autoLinkOnAppOpen: Bool = true {
        didSet {
            userDefaults.set(autoLinkOnAppOpen, forKey: Self.autoLinkEnabledKey)
        }
    }
    @Published private(set) var isCustomDNSSelected: Bool = false
    @Published private(set) var isLinkingNextDNS: Bool = false
    @Published private(set) var lastLinkedDate: Date?
    @Published private(set) var lastLinkStatus: String = ""
    @Published private(set) var lastLinkSucceeded: Bool = false

    private let userDefaults: UserDefaults
    private let linkSession: URLSession
    private var lastAutoLinkAttemptDate: Date?

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false
        self.linkSession = URLSession(configuration: config)

        load()
    }

    deinit {
        linkSession.invalidateAndCancel()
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

    static func validatedNextDNSURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(nextDNSUpdateURLPrefix) else {
            return nil
        }
        let remainder = String(trimmed.dropFirst(nextDNSUpdateURLPrefix.count))
        guard !remainder.isEmpty,
              !remainder.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            return nil
        }
        guard let url = URL(string: trimmed),
              url.scheme == "https",
              url.host?.lowercased() == "link-ip.nextdns.io" else {
            return nil
        }
        return url
    }

    static func nextDNSValidationError(for raw: String, isRequired: Bool = false) -> String? {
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

    func saveNextDNSUpdateURL(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let hadValidBefore = hasValidNextDNSUpdateURL
        nextDNSUpdateURL = trimmed
        userDefaults.set(trimmed, forKey: Self.nextDNSURLKey)

        // Default Auto-Link to ON when the user saves a valid Update URL for the first time
        if !hadValidBefore && Self.validatedNextDNSURL(trimmed) != nil {
            if userDefaults.object(forKey: Self.autoLinkEnabledKey) == nil {
                autoLinkOnAppOpen = true
            }
        }
    }

    func setCustomDNSSelected(_ selected: Bool) {
        if isCustomDNSSelected != selected {
            isCustomDNSSelected = selected
            userDefaults.set(selected, forKey: Self.customDNSSelectedKey)
        }
    }

    func clear() {
        primaryDNS = ""
        secondaryDNS = ""
        userDefaults.removeObject(forKey: Self.primaryKey)
        userDefaults.removeObject(forKey: Self.secondaryKey)
    }

    // MARK: - NextDNS Linked IP Networking

    @discardableResult
    func linkNextDNSIP(using urlOverride: String? = nil) async -> Bool {
        guard !isLinkingNextDNS else { return false }

        let candidate = (urlOverride ?? nextDNSUpdateURL).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.validatedNextDNSURL(candidate) else {
            let errMessage = Self.nextDNSValidationError(for: candidate, isRequired: true) ?? "Invalid NextDNS Update URL."
            recordLinkOutcome(succeeded: false, status: "Error: \(errMessage)", updateTimestamp: false)
            return false
        }

        if candidate != nextDNSUpdateURL {
            saveNextDNSUpdateURL(candidate)
        }

        isLinkingNextDNS = true
        defer { isLinkingNextDNS = false }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache, no-store, must-revalidate", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        do {
            let (data, response) = try await linkSession.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                recordLinkOutcome(succeeded: false, status: "Error: Invalid response from NextDNS.", updateTimestamp: false)
                return false
            }

            let bodyText = (String(data: data, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if httpResponse.statusCode == 200 {
                let isCleanSnippet = !bodyText.isEmpty
                    && bodyText.count <= 48
                    && !bodyText.contains("\n")
                    && !bodyText.lowercased().contains("<html")
                let status = isCleanSnippet ? "IP Linked ✓ (\(bodyText))" : "IP Linked ✓"
                recordLinkOutcome(succeeded: true, status: status, updateTimestamp: true)
                return true
            } else {
                let detail = bodyText.isEmpty ? "HTTP \(httpResponse.statusCode)" : "HTTP \(httpResponse.statusCode) — \(String(bodyText.prefix(80)))"
                recordLinkOutcome(succeeded: false, status: "Error: \(detail)", updateTimestamp: false)
                return false
            }
        } catch {
            recordLinkOutcome(succeeded: false, status: "Error: \(error.localizedDescription)", updateTimestamp: false)
            return false
        }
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

    private func recordLinkOutcome(succeeded: Bool, status: String, updateTimestamp: Bool) {
        lastLinkSucceeded = succeeded
        lastLinkStatus = status
        userDefaults.set(succeeded, forKey: Self.lastLinkSucceededKey)
        userDefaults.set(status, forKey: Self.lastLinkStatusKey)

        if updateTimestamp {
            let now = Date()
            lastLinkedDate = now
            lastAutoLinkAttemptDate = now
            userDefaults.set(now.timeIntervalSince1970, forKey: Self.lastLinkedDateKey)
        }
    }

    private func load() {
        primaryDNS = userDefaults.string(forKey: Self.primaryKey) ?? ""
        secondaryDNS = userDefaults.string(forKey: Self.secondaryKey) ?? ""
        nextDNSUpdateURL = userDefaults.string(forKey: Self.nextDNSURLKey) ?? ""

        if userDefaults.object(forKey: Self.autoLinkEnabledKey) != nil {
            autoLinkOnAppOpen = userDefaults.bool(forKey: Self.autoLinkEnabledKey)
        } else {
            autoLinkOnAppOpen = true
        }

        isCustomDNSSelected = userDefaults.bool(forKey: Self.customDNSSelectedKey)

        let timestamp = userDefaults.double(forKey: Self.lastLinkedDateKey)
        if timestamp > 0 {
            lastLinkedDate = Date(timeIntervalSince1970: timestamp)
        } else {
            lastLinkedDate = nil
        }

        lastLinkStatus = userDefaults.string(forKey: Self.lastLinkStatusKey) ?? ""
        lastLinkSucceeded = userDefaults.bool(forKey: Self.lastLinkSucceededKey)
    }
}
