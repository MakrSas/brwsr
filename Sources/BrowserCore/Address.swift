import Foundation

public enum SearchProvider: String, Codable, Sendable, CaseIterable {
    case duck = "DuckDuckGo", yandex = "Яндекс", google = "Google", bing = "Bing", startpage = "Startpage"

    public func search(_ query: String) -> URL? {
        let endpoint: String
        switch self {
        case .duck: endpoint = "https://duckduckgo.com/"
        case .yandex: endpoint = "https://ya.ru/search/"
        case .google: endpoint = "https://www.google.com/search"
        case .bing: endpoint = "https://www.bing.com/search"
        case .startpage: endpoint = "https://www.startpage.com/sp/search"
        }
        let key = self == .yandex ? "text" : self == .startpage ? "query" : "q"
        var parts = URLComponents(string: endpoint)
        parts?.queryItems = [URLQueryItem(name: key, value: query)]
        if let encoded = parts?.percentEncodedQuery {
            parts?.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
        }
        return parts?.url
    }
}

public enum Address {
    public static func accepts(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["https","http"].contains(scheme),
              let host = url.host, !host.isEmpty else { return false }
        return url.user == nil && url.password == nil && !host.contains(where: \.isWhitespace)
    }

    /// No network calls, including suggestions or DNS lookups, while the user is typing.
    public static func resolve(_ input: String, provider: SearchProvider = .duck) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if text.hasPrefix("?") {
            let query = text.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
            return query.isEmpty ? nil : provider.search(query)
        }
        let lower = text.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            guard let url = URL(string: text), accepts(url) else { return nil }
            return url
        }
        let authority = String(text.prefix { !"/?#".contains($0) })
        if authority.contains("@") && !authority.contains(" ") { return nil }
        if lower.range(of: #"^[a-z][a-z0-9+.-]*:"#,
                       options: .regularExpression) != nil,
           authority.range(of: #":\d+$"#, options: .regularExpression) == nil { return nil }
        if !authority.isEmpty, !authority.contains(where: \.isWhitespace),
           let url = URL(string: "https://" + text), let host = url.host?.lowercased(),
           accepts(url), !host.hasPrefix("."), !host.hasSuffix(".") {
            if host == "localhost" || host == "127.0.0.1" || host == "[::1]" {
                return URL(string: "http://" + text)
            }
            if host.contains(".") || host.hasPrefix("[") || url.port != nil { return url }
        }
        return provider.search(text)
    }
}
