import Foundation

enum HuaweiJSONSanitizer {
    /// Strips Huawei HG630 V2 response wrappers such as `while(1);`, `/* ... */`,
    /// UTF-8 BOMs, and leading/trailing whitespace before JSON decoding.
    static func sanitize(_ data: Data) -> Data {
        guard let rawString = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1) else {
            return data
        }
        let cleaned = sanitizeString(rawString)
        return Data(cleaned.utf8)
    }

    static func sanitizeString(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip UTF-8 BOM if present
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Iteratively strip known Huawei anti-XSSI wrappers
        var didChange = true
        while didChange {
            didChange = false
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)

            // Strip leading `while(1);` or `while (1);`
            if let range = text.range(of: #"^while\s*\(\s*1\s*\)\s*;?"#, options: [.regularExpression, .caseInsensitive]) {
                text.removeSubrange(range)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                didChange = true
                continue
            }

            // Strip leading `for(;;);` just in case of firmware variant
            if let range = text.range(of: #"^for\s*\(\s*;\s*;\s*\)\s*;?"#, options: [.regularExpression, .caseInsensitive]) {
                text.removeSubrange(range)
                text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                didChange = true
                continue
            }

            // Handle `/* ... */` wrapper where JSON is inside the block comment
            if text.hasPrefix("/*") && text.hasSuffix("*/") && text.count >= 4 {
                let innerStart = text.index(text.startIndex, offsetBy: 2)
                let innerEnd = text.index(text.endIndex, offsetBy: -2)
                let inner = String(text[innerStart..<innerEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                if inner.hasPrefix("{") || inner.hasPrefix("[") {
                    text = inner
                    didChange = true
                    continue
                }
            }

            // Handle leading `/* comment */` preceding a JSON payload
            if text.hasPrefix("/*"), let endCommentRange = text.range(of: "*/") {
                let afterComment = String(text[endCommentRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if afterComment.hasPrefix("{") || afterComment.hasPrefix("[") {
                    text = afterComment
                    didChange = true
                    continue
                }
            }

            // Strip trailing semicolon if attached to JSON object/array
            if (text.hasPrefix("{") || text.hasPrefix("[")) && text.hasSuffix(";") {
                text.removeLast()
                didChange = true
                continue
            }
        }

        return text
    }

    /// Extracts `<meta name="csrf_param" content="...">` and `<meta name="csrf_token" content="...">`
    /// from Huawei HG630 V2 HTML pages (`/` or `/html/advance.html`).
    static func extractCSRFTokens(fromHTML html: String) -> CSRFTokens? {
        guard let param = extractMetaContent(named: "csrf_param", from: html),
              let token = extractMetaContent(named: "csrf_token", from: html),
              !param.isEmpty,
              !token.isEmpty else {
            return nil
        }
        return CSRFTokens(param: param, token: token)
    }

    /// Checks HTTP response headers for refreshed `csrf_param` / `csrf_token` values.
    static func extractCSRFTokens(fromHeaders headers: [AnyHashable: Any]) -> CSRFTokens? {
        var param: String?
        var token: String?

        for (key, value) in headers {
            guard let keyString = key as? String,
                  let valueString = value as? String else {
                continue
            }
            let lowerKey = keyString.lowercased()
            let trimmed = valueString.trimmingCharacters(in: .whitespacesAndNewlines)
            if lowerKey == "csrf_param" && !trimmed.isEmpty {
                param = trimmed
            } else if lowerKey == "csrf_token" && !trimmed.isEmpty {
                token = trimmed
            }
        }

        if let param = param, let token = token {
            return CSRFTokens(param: param, token: token)
        }
        return nil
    }

    private static func extractMetaContent(named metaName: String, from html: String) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: metaName)
        let patterns = [
            // <meta name="csrf_param" content="...">
            #"<meta\b[^>]*\bname\s*=\s*["']"# + escapedName + #"["'][^>]*\bcontent\s*=\s*["']([^"']*)["'][^>]*>"#,
            // <meta content="..." name="csrf_param">
            #"<meta\b[^>]*\bcontent\s*=\s*["']([^"']*)["'][^>]*\bname\s*=\s*["']"# + escapedName + #"["'][^>]*>"#
        ]

        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
                continue
            }
            if let match = regex.firstMatch(in: html, options: [], range: nsRange),
               match.numberOfRanges > 1,
               let valueRange = Range(match.range(at: 1), in: html) {
                let value = String(html[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }
}
