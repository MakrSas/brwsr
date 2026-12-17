import AppKit
import BrowserCore
import SwiftUI

enum Brand {
    static let name = "brwsr"
    static let identifier = Bundle.main.bundleIdentifier ?? "io.github.makrsas.brwsr"
    static let version = "0.1.0"
}

enum Theme: String, Codable, CaseIterable {
    case automatic = "Системная", light = "Светлая", dark = "Тёмная"
    var scheme: ColorScheme? {
        switch self {
        case .automatic: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum Surface: String, Codable, CaseIterable {
    case aero = "Aero", glass = "Liquid Glass", blur = "Размытие", opaque = "Непрозрачная"
}

enum Palette: String, CaseIterable, Codable {
    case coral = "Коралл", indigo = "Ирис", ocean = "Лагуна", mint = "Мята", sunset = "Янтарь", slate = "Графит"
    var colors: [UInt32] {
        switch self {
        case .coral: [0xD63D4A, 0xFD8067, 0xA3346B, 0xEBF1FA]
        case .indigo: [0x6B52DB, 0x9588EE, 0xA1419F, 0xE2E9F9]
        case .ocean: [0x077DAE, 0x39BAC7, 0x344EBE, 0xDDF2F7]
        case .mint: [0x09866F, 0x6DCAA5, 0x245592, 0xE1F7E5]
        case .sunset: [0xD9660B, 0xF5AE5F, 0xAB3D56, 0xFAEED9]
        case .slate: [0x535A6D, 0x8B9EB0, 0x413C52, 0xEDEFF3]
        }
    }
    var accent: Color { Color(hex: colors[0]) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255,
                  green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum Layout: String, Codable, CaseIterable {
    case top = "Сверху", leading = "Слева", bottom = "Снизу"
}

enum IconChoice: String, Codable, CaseIterable {
    case standard = "Оригинал", midnight = "Ночь", glacier = "Лёд", custom = "Своя"
}

struct Preferences: Codable {
    var theme: Theme = .automatic
    var palette: Palette = .coral
    var surface: Surface = .aero
    var layout: Layout = .top
    var icon: IconChoice = .standard
    var engine: SearchProvider = .duck
    var nameMode: NameMode = .context
    var compact = false
    var animate = true
    var showHome = true
    var showFavorites = true
    var showClock = false
    var showArtwork = true
    var showBookmarksBar = false
    var showSidebarIcons = true
    var showDownloadButton = true
    var showExtensionButton = true
    var hideSingleTab = false
    var rememberHistory = true
    var restoreSession = false
    var showFullURL = true
    var zoom: Double = 1
    var radius: Double = 17
    var tabWidth: Double = 194
    var sleepAfterMinutes = 0
    var customHomepage: String = ""
}

struct Link: Codable, Identifiable, Hashable {
    let url: URL
    var title: String
    var date = Date()
    var id: String { url.absoluteString }
    var displayTitle: String {
        title.isEmpty ? (url.host ?? url.absoluteString) : title
    }
}

struct SessionPage: Codable {
    let url: URL
    let title: String
    let pinned: Bool
}

struct WindowState: Codable {
    let pages: [SessionPage]
    let selected: Int
}

struct ExtensionRecord: Codable, Identifiable {
    let id: UUID
    let name: String
    let version: String
    let digest: String
    let hosts: [String]
    let permissions: [String]
    var enabled: Bool
}

@MainActor @Observable
final class Library {
    let directory: URL
    private(set) var warning: String?
    var preferences: Preferences { didSet { save(preferences, "appearance") } }
    var bookmarks: [Link] { didSet { save(bookmarks, "bookmarks") } }
    var history: [Link] { didSet { save(history, "history") } }
    var extensions: [ExtensionRecord] { didSet { save(extensions, "extensions") } }

    init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func read<T: Decodable>(_ file: String, fallback: T) -> T {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(file + ".json")),
                  let item = try? JSONDecoder().decode(T.self, from: data) else { return fallback }
            return item
        }
        preferences = read("appearance", fallback: Preferences())
        bookmarks = read("bookmarks", fallback: Self.initialLinks)
        history = read("history", fallback: [])
        extensions = read("extensions", fallback: [])
    }

    private static let initialLinks: [Link] = [
        ("GitHub", "https://github.com/"),
        ("Wikipedia", "https://ru.wikipedia.org/"),
        ("YouTube", "https://www.youtube.com/"),
        ("Яндекс", "https://ya.ru/"),
    ].compactMap { title, value in URL(string: value).map { Link(url: $0, title: title) } }

    func visit(_ url: URL, title: String) {
        guard preferences.rememberHistory, Address.accepts(url) else { return }
        var entries = history.filter { $0.url != url }
        entries.insert(Link(url: url, title: String(title.prefix(320))), at: 0)
        history = Array(entries.prefix(600))
    }

    func toggleBookmark(_ url: URL, title: String) {
        guard Address.accepts(url) else { return }
        if bookmarks.contains(where: { $0.url == url }) {
            bookmarks.removeAll { $0.url == url }
        } else {
            bookmarks.insert(Link(url: url, title: String(title.prefix(320))), at: 0)
        }
    }

    func saveSession(_ windows: [WindowState]) {
        if preferences.restoreSession { save(windows, "session") }
        else { try? FileManager.default.removeItem(at: directory.appendingPathComponent("session.json")) }
    }

    func restoredWindows() -> [WindowState] {
        guard preferences.restoreSession,
              let data = try? Data(contentsOf: directory.appendingPathComponent("session.json")),
              let windows = try? JSONDecoder().decode([WindowState].self, from: data) else { return [] }
        return windows
    }

    func save<T: Encodable>(_ value: T, _ file: String) {
        do {
            try JSONEncoder().encode(value).write(to: directory.appendingPathComponent(file + ".json"),
                                                   options: .atomic)
        } catch { warning = error.localizedDescription }
    }

    func setIcon(_ choice: IconChoice) {
        let custom = directory.appendingPathComponent("DockImage")
        switch choice {
        case .standard: NSApp.applicationIconImage = nil
        case .custom:
            guard let image = NSImage(contentsOf: custom) else { return }
            NSApp.applicationIconImage = image
        case .midnight, .glacier:
            let image = NSImage(size: .init(width: 512, height: 512), flipped: false) { rect in
                let base = NSBezierPath(roundedRect: rect.insetBy(dx: 50, dy: 50), xRadius: 94, yRadius: 94)
                let dark = choice == .midnight
                (dark ? NSColor(calibratedWhite: 0.095, alpha: 1) :
                        NSColor(calibratedRed: 0.86, green: 0.97, blue: 1, alpha: 1)).setFill()
                base.fill()
                let panel = NSBezierPath(rect: .init(x: 106, y: 106, width: 300, height: 150))
                NSGradient(starting: dark ? .systemPink : .systemTeal, ending: .systemIndigo)?
                    .draw(in: panel, angle: -70)
                let disk = NSBezierPath(ovalIn: .init(x: 131, y: 131, width: 250, height: 250))
                (dark ? NSColor.white : .black).setFill()
                disk.fill()
                return true
            }
            NSApp.applicationIconImage = image
        }
        if preferences.icon != choice { preferences.icon = choice }
    }

    func pickIcon() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .icns, .tiff]
        panel.prompt = "Выбрать"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= 15_000_000 else { warning = "Выбери изображение до 15 МБ"; return }
        guard let image = NSImage(contentsOf: url), image.isValid else {
            warning = "Не удалось открыть выбранное изображение."
            return
        }
        do {
            try Data(contentsOf: url).write(to: directory.appendingPathComponent("DockImage"), options: .atomic)
            setIcon(.custom)
        } catch { warning = error.localizedDescription }
    }
}
