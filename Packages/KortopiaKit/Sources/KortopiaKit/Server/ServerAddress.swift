import Foundation

/// Where the user's server is. Always https: the key to the user's portfolio is sent with every request.
public struct ServerAddress: Codable, Hashable, Sendable {
    /// Without a slash at the end.
    public let text: String

    /// What somebody typed, such as "cards.example.org". Nil if it can't be an address.
    public init?(_ typed: String) {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) { text.removeFirst(scheme.count) }
        guard !text.isEmpty, !text.contains(where: \.isWhitespace), !text.contains("@"), var parts = URLComponents(string: "https://" + text),
              let host = parts.host?.lowercased(), !host.isEmpty, host.contains(".") || host == "localhost" || host.contains(":"), !host.hasPrefix("."),
              !host.hasSuffix(".") else { return nil }
        parts.host = host
        parts.query = nil
        parts.fragment = nil
        // Copied from a page of the server.
        for page in ["/api/v1", "/backoffice"] {
            if let range = parts.path.range(of: "\(page)(/|$)", options: .regularExpression) { parts.path.removeSubrange(range.lowerBound...) }
        }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard let made = parts.string, URL(string: made) != nil else { return nil }
        self.text = made
    }

    /// To show: without "https://".
    public var name: String { String(text.dropFirst("https://".count)) }

    /// - Parameter path: percent-encoded, after `/api/v1`.
    func url(_ path: String, _ query: [URLQueryItem] = []) -> URL {
        var parts = URLComponents(string: "\(text)/api/v1\(path)")!
        if !query.isEmpty {
            parts.queryItems = query
            // "+" is a space to some servers, and URLComponents leaves it as it is.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return parts.url!
    }

    /// One part of a path.
    static func encoded(_ part: some StringProtocol) -> String {
        part.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))!
    }
}
