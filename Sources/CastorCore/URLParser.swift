import Foundation

public enum URLParser {
    private static let bareIDRegex = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_-]{8,64}$"#)

    /// Trims whitespace and strips a single leading `c_` prefix if present.
    public static func normalize(_ id: String) -> String {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("c_") {
            return String(trimmed.dropFirst(2))
        }
        return trimmed
    }

    /// Extracts a bare Gemini conversation ID from web URLs, `googlegemini://` deep links, `c_...`, or bare IDs.
    public static func extractConversationId(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Handle googlegemini://conversation/<id>
        if let components = URLComponents(string: trimmed),
           let scheme = components.scheme?.lowercased(),
           scheme == "googlegemini" || scheme == "comgooglegemini" {
            let host = components.host?.lowercased() ?? ""
            let pathParts = components.path
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty }

            if host == "conversation", let candidate = pathParts.first {
                return validateAndNormalize(candidate)
            }
            if pathParts.count >= 2, pathParts[0].lowercased() == "conversation" {
                return validateAndNormalize(pathParts[1])
            }
            return nil
        }

        // Handle https://gemini.google.com/... URLs
        if let components = URLComponents(string: trimmed),
           let scheme = components.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            guard let host = components.host?.lowercased(),
                  host == "gemini.google.com" || host.hasSuffix(".gemini.google.com") else {
                return nil
            }

            let parts = components.path
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty }

            // Strip optional /u/<index> prefix
            let effective: [String]
            if parts.count >= 2, parts[0] == "u", Int(parts[1]) != nil {
                effective = Array(parts.dropFirst(2))
            } else {
                effective = parts
            }

            // /app/<id>
            if effective.count >= 2, effective[0] == "app" {
                return validateAndNormalize(effective[1])
            }
            // /gem/<gemId>/<id>
            if effective.count >= 3, effective[0] == "gem" {
                return validateAndNormalize(effective[2])
            }
            return nil
        }

        // Bare ID or c_<id> (reject inputs containing spaces or slashes/schemes)
        if trimmed.contains("/") || trimmed.contains(":") || trimmed.contains(" ") {
            return nil
        }
        return validateAndNormalize(trimmed)
    }

    public static func deepLinkURL(for conversationId: String) -> URL? {
        let normalized = normalize(conversationId)
        guard isValidBareID(normalized) else { return nil }
        return URL(string: "googlegemini://conversation/\(normalized)")
    }

    public static func webURL(for conversationId: String) -> URL? {
        let normalized = normalize(conversationId)
        guard isValidBareID(normalized) else { return nil }
        return URL(string: "https://gemini.google.com/app/\(normalized)")
    }

    private static func validateAndNormalize(_ candidate: String) -> String? {
        let cleaned = normalize(candidate)
        guard isValidBareID(cleaned) else { return nil }
        return cleaned
    }

    private static func isValidBareID(_ value: String) -> Bool {
        let range = NSRange(location: 0, length: value.utf16.count)
        return bareIDRegex.firstMatch(in: value, options: [], range: range) != nil
    }
}
