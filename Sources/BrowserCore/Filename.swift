import Foundation

public struct DownloadContext: Sendable, Equatable, Codable {
    public var pageTitle: String
    public var linkLabel: String
    public var heading: String
    public var host: String
    public var fileType: String

    public init(pageTitle: String = "", linkLabel: String = "", heading: String = "",
                host: String = "", fileType: String = "") {
        self.pageTitle = String(pageTitle.prefix(180))
        self.linkLabel = String(linkLabel.prefix(120))
        self.heading = String(heading.prefix(180))
        self.host = String(host.prefix(140))
        self.fileType = String(fileType.prefix(80))
    }

    public var fallback: String? {
        for source in [linkLabel, heading, pageTitle, host] {
            let words = source.split(whereSeparator: \.isWhitespace)
                .filter { !["скачать", "загрузить", "скачивание", "download", "here", "file", "файл",
                            "save", "pdf", "читать", "link", "сохранить", "ссылка", "open", "click"]
                    .contains($0.lowercased()) }
            let candidate = SuggestedFilename.safeStem(words.prefix(9).joined(separator: " "))
            if !candidate.isEmpty, !SuggestedFilename.isGeneric(candidate),
               candidate.contains(where: \.isLetter) { return candidate }
        }
        return nil
    }
}

public enum SuggestedFilename {
    private static let placeholders: Set<String> = [
        "download", "downloads", "attachment", "untitled", "unknown", "unnamed", "no name",
        "file", "index", "default", "get", "export", "data", "файл", "скачать", "загрузка",
        "без названия", "без имени", "документ", "image", "picture", "document", "blob",
        "attachment file", "noname", "screenshot"
    ]

    public static func isGeneric(_ filename: String) -> Bool {
        let name = (filename as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension.lowercased()
        if stem.isEmpty || stem.hasPrefix(".") { return true }
        let normalized = stem.replacingOccurrences(of: #"[\s\-_\(\)\d]+$"#, with: "",
                                                   options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if placeholders.contains(normalized) || normalized.isEmpty { return true }
        return stem.range(of: #"^[0-9a-f]{24,64}$|^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$"#,
                          options: .regularExpression) != nil
    }

    /// Both web content and generated text are untrusted. Only keep a short plain stem.
    public static func safeStem(_ text: String) -> String {
        let cleaned = text.precomposedStringWithCanonicalMapping.unicodeScalars.map {
            CharacterSet.alphanumerics.contains($0) || "-_()".unicodeScalars.contains($0) ? String($0) : " "
        }.joined()
        let stem = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return truncated(stem, bytes: 130).trimmingCharacters(in: CharacterSet(charactersIn: " -_()"))
    }

    public static func cleanSource(_ source: String) -> String {
        let name = (source as NSString).lastPathComponent
        let invalid = CharacterSet.controlCharacters.union(.illegalCharacters)
            .union(.newlines).union(.init(charactersIn: "/:\\"))
        let cleaned = name.unicodeScalars.map { invalid.contains($0) ? "_" : String($0) }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".")))
        guard !cleaned.isEmpty else { return "download" }
        let ext = (cleaned as NSString).pathExtension
        if ext.utf8.count > 30 { return truncated(cleaned, bytes: 210) }
        return truncated((cleaned as NSString).deletingPathExtension, bytes: 180)
            + (ext.isEmpty ? "" : "." + ext)
    }

    /// The model cannot select a destination or change the server's file extension.
    public static func propose(original: String, stem: String?) -> String {
        let source = cleanSource(original)
        guard isGeneric(source), let stem else { return source }
        let base = safeStem(stem)
        guard !base.isEmpty, base.contains(where: \.isLetter) else { return source }
        let suffix = (source as NSString).pathExtension
        return suffix.isEmpty ? base : base + "." + suffix
    }

    private static func truncated(_ string: String, bytes: Int) -> String {
        var result = ""
        for char in string {
            guard result.utf8.count + char.utf8.count <= bytes else { break }
            result.append(char)
        }
        return result
    }
}
