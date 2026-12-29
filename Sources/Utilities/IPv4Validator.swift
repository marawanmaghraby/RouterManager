import Foundation

/// Strict IPv4 validation helper for router DNS server configuration.
enum IPv4Validator {
    /// Validates and normalizes a dotted-quad IPv4 address for use as a DNS server.
    /// Rejects malformed addresses, out-of-range octets, leading zeros (e.g. `01`),
    /// unspecified (`0.0.0.0`), and broadcast (`255.255.255.255`).
    static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }

        var octets: [Int] = []
        octets.reserveCapacity(4)

        for part in parts {
            guard !part.isEmpty, part.count <= 3 else { return nil }
            guard part.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
            if part.count > 1 && part.first == "0" {
                return nil
            }
            guard let value = Int(part), value >= 0 && value <= 255 else {
                return nil
            }
            octets.append(value)
        }

        let canonical = "\(octets[0]).\(octets[1]).\(octets[2]).\(octets[3])"
        if canonical == "0.0.0.0" || canonical == "255.255.255.255" {
            return nil
        }
        return canonical
    }

    static func isValidDNSServer(_ raw: String) -> Bool {
        normalize(raw) != nil
    }

    static func validationError(for raw: String, fieldLabel: String, isRequired: Bool) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return isRequired ? "\(fieldLabel) is required." : nil
        }
        if normalize(trimmed) == nil {
            return "\(fieldLabel) must be a valid IPv4 address (e.g. 45.90.28.0)."
        }
        return nil
    }
}
