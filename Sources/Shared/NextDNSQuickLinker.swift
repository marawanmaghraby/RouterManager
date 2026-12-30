import Foundation

/// Shared NextDNS Linked IP helper compiled into both the Main App and Widget Extension.
/// Uses standard Apple TLS verification and reads the user's Update URL strictly from local storage.
enum NextDNSQuickLinker {
    static let urlPrefix = "https://link-ip.nextdns.io/"
    static let nextDNSURLKey = "rm_nextdns_update_url_v1"
    static let lastLinkedDateKey = "rm_nextdns_last_linked_date_v1"
    static let lastLinkStatusKey = "rm_nextdns_last_link_status_v1"
    static let lastLinkSucceededKey = "rm_nextdns_last_link_succeeded_v1"

    struct LinkResult: Sendable {
        let succeeded: Bool
        let statusMessage: String
        let timestamp: Date?
    }

    static func validatedURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(urlPrefix) else { return nil }
        let remainder = String(trimmed.dropFirst(urlPrefix.count))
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

    static func savedURLString() -> String {
        SharedAppStorage.string(forKey: nextDNSURLKey) ?? ""
    }

    static func link(urlString: String? = nil) async -> LinkResult {
        let candidate = (urlString ?? savedURLString()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = validatedURL(candidate) else {
            let msg = "Error: No valid NextDNS Update URL saved."
            persistResult(succeeded: false, status: msg, timestamp: nil)
            return LinkResult(succeeded: false, statusMessage: msg, timestamp: nil)
        }

        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.waitsForConnectivity = false

        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache, no-store, must-revalidate", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                let msg = "Error: Invalid response from NextDNS."
                persistResult(succeeded: false, status: msg, timestamp: nil)
                return LinkResult(succeeded: false, statusMessage: msg, timestamp: nil)
            }

            let bodyText = (String(data: data, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if httpResponse.statusCode == 200 {
                let isCleanSnippet = !bodyText.isEmpty
                    && bodyText.count <= 48
                    && !bodyText.contains("\n")
                    && !bodyText.lowercased().contains("<html")
                let status = isCleanSnippet ? "IP Linked ✓ (\(bodyText))" : "IP Linked ✓"
                let now = Date()
                persistResult(succeeded: true, status: status, timestamp: now)
                return LinkResult(succeeded: true, statusMessage: status, timestamp: now)
            } else {
                let detail = bodyText.isEmpty ? "HTTP \(httpResponse.statusCode)" : "HTTP \(httpResponse.statusCode) — \(String(bodyText.prefix(80)))"
                let msg = "Error: \(detail)"
                persistResult(succeeded: false, status: msg, timestamp: nil)
                return LinkResult(succeeded: false, statusMessage: msg, timestamp: nil)
            }
        } catch {
            let msg = "Error: \(error.localizedDescription)"
            persistResult(succeeded: false, status: msg, timestamp: nil)
            return LinkResult(succeeded: false, statusMessage: msg, timestamp: nil)
        }
    }

    private static func persistResult(succeeded: Bool, status: String, timestamp: Date?) {
        let store = SharedAppStorage.defaults
        store.set(succeeded, forKey: lastLinkSucceededKey)
        store.set(status, forKey: lastLinkStatusKey)
        if let ts = timestamp {
            store.set(ts.timeIntervalSince1970, forKey: lastLinkedDateKey)
        }

        WidgetSnapshotStore.update { snapshot in
            snapshot.nextDNSStatus = status
            if let ts = timestamp {
                snapshot.nextDNSLastLinked = ts
            }
        }
    }
}
