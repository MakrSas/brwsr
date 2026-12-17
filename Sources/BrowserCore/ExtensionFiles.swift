import CryptoKit
import Foundation

public enum ExtensionFiles {
    public enum Problem: LocalizedError {
        case noManifest, invalidResource, tooBig, changed

        public var errorDescription: String? {
            switch self {
            case .noManifest: "В выбранной папке нет manifest.json."
            case .invalidResource: "Папка содержит ссылку, технический или нечитаемый файл."
            case .tooBig: "Размер расширения превышает 32 МБ или 2 000 файлов."
            case .changed: "Копия расширения изменилась с момента установки. Установи её заново."
            }
        }
    }

    /// Imports a snapshot, never a live link to a changing checkout. A content
    /// hash binds consent to these exact paths and bytes on subsequent launches.
    public static func digest(at source: URL, copyingTo destination: URL? = nil) throws -> String {
        let manager = FileManager.default
        // DirectoryEnumerator returns canonical paths (e.g. /private/var)
        // even when URL.standardizedFileURL returns the /var alias.
        let attributes = try source.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard attributes.isSymbolicLink != true, attributes.isDirectory == true,
              let resolved = realpath(source.path, nil) else { throw Problem.invalidResource }
        defer { free(resolved) }
        let root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var failed = false
        guard let iterator = manager.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                 errorHandler: { _, _ in failed = true; return false }) else {
            throw Problem.invalidResource
        }
        let prefix = root.path + "/"
        var hashes = [String]()
        var totalBytes = 0
        var hasManifest = false
        for case let url as URL in iterator {
            let item = try url.resourceValues(forKeys: keys)
            guard item.isSymbolicLink != true, url.path.hasPrefix(prefix) else { throw Problem.invalidResource }
            if item.isDirectory == true {
                if url.lastPathComponent == ".git" { iterator.skipDescendants() }
                continue
            }
            if url.lastPathComponent == ".DS_Store" { continue }
            guard item.isRegularFile == true, let size = item.fileSize else { throw Problem.invalidResource }
            totalBytes += size
            guard totalBytes <= 32 * 1024 * 1024, hashes.count < 2_000 else { throw Problem.tooBig }
            let relative = String(url.path.dropFirst(prefix.count))
            if relative == "manifest.json" { hasManifest = true }
            let data = try Data(contentsOf: url)
            guard data.count == size else { throw Problem.changed }
            if let destination {
                let copy = destination.appendingPathComponent(relative)
                try manager.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: copy, options: .withoutOverwriting)
            }
            hashes.append("\(relative.utf8.count):\(relative):\(SHA256.hash(data: data))")
        }
        guard !failed else { throw Problem.invalidResource }
        guard hasManifest else { throw Problem.noManifest }
        return SHA256.hash(data: Data(hashes.sorted().joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}
