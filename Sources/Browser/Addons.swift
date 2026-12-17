import AppKit
import BrowserCore
import Observation
import WebKit

@MainActor @Observable
final class Addons: NSObject, WKWebExtensionControllerDelegate {
    let controller: WKWebExtensionController
    let library: Library
    private(set) var contexts = [UUID: WKWebExtensionContext]()
    private(set) var busy = false
    var notice: String?
    @ObservationIgnored weak var app: Application?
    @ObservationIgnored private weak var presentFrom: NSView?
    @ObservationIgnored private var popup: NSPopover?

    init(library: Library, isolatedStore: WKWebsiteDataStore?) {
        self.library = library
        if let isolatedStore {
            let config = WKWebExtensionController.Configuration.nonPersistent()
            config.defaultWebsiteDataStore = isolatedStore
            self.controller = WKWebExtensionController(configuration: config)
        } else {
            self.controller = WKWebExtensionController()
        }
        super.init()
        controller.delegate = self
    }

    var directory: URL { library.directory.appendingPathComponent("Extensions", isDirectory: true) }
    func folder(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }

    func restore() async {
        busy = true
        defer { busy = false }
        for item in library.extensions where item.enabled {
            do { try await load(item) } catch { notice = "\(item.name): \(error.localizedDescription)" }
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Проверить"
        panel.message = "Выбери папку WebExtension с manifest.json. Запуск только после подтверждения."
        if panel.runModal() == .OK, let url = panel.url { installFromUserSelection(url) }
    }

    func installFromUserSelection(_ source: URL) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do { try await install(from: source, approve: Self.requestConfirmation) }
            catch { notice = error.localizedDescription }
        }
    }

    func install(from source: URL, approve: (ExtensionRecord) -> Bool) async throws {
        let id = UUID()
        let destination = folder(id)
        let fm = FileManager.default
        let sourcePath = source.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard !destination.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(sourcePath) else {
            throw ExtensionFiles.Problem.invalidResource
        }
        var keep = false
        defer { if !keep { try? fm.removeItem(at: destination) } }
        let hash = try await Task.detached(priority: .userInitiated) {
            try ExtensionFiles.digest(at: source, copyingTo: destination)
        }.value
        if library.extensions.contains(where: { $0.digest == hash }) {
            notice = "Это расширение уже установлено."
            return
        }
        let ext = try await WKWebExtension(resourceBaseURL: destination)
        if let error = ext.errors.first { throw error }
        let record = ExtensionRecord(
            id: id, name: String((ext.displayName ?? "WebExtension").prefix(100)),
            version: String((ext.version ?? "—").prefix(30)), digest: hash,
            hosts: ext.requestedPermissionMatchPatterns.union(ext.allRequestedMatchPatterns).map(\.string).sorted(),
            permissions: ext.requestedPermissions.map(\.rawValue).sorted(), enabled: true
        )
        guard approve(record) else { return }
        try await load(record)
        library.extensions.append(record)
        keep = true
    }

    private static func requestConfirmation(_ record: ExtensionRecord) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Разрешить «\(record.name)»?"
        alert.informativeText = """
        Расширение может читать и менять страницы в пределах выданных прав.
        Устанавливай только проверенные расширения. Приватные окна недоступны.
        """
        let text = NSTextView(frame: .init(x: 0, y: 0, width: 424, height: 164))
        text.isEditable = false
        text.isSelectable = true
        text.isVerticallyResizable = true
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.string = "Права\n" + (record.permissions.isEmpty ? "Нет" : record.permissions.joined(separator: "\n"))
            + "\n\nСайты\n" + (record.hosts.isEmpty ? "Нет постоянного доступа" : record.hosts.joined(separator: "\n"))
        let scroll = NSScrollView(frame: text.frame)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        text.sizeToFit()
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Разрешить и установить")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func load(_ record: ExtensionRecord) async throws {
        guard contexts[record.id] == nil else { return }
        let path = folder(record.id)
        let digest = try await Task.detached { try ExtensionFiles.digest(at: path) }.value
        guard record.digest == digest else { throw ExtensionFiles.Problem.changed }
        let ext = try await WKWebExtension(resourceBaseURL: path)
        if let error = ext.errors.first { throw error }
        let context = WKWebExtensionContext(for: ext)
        context.uniqueIdentifier = record.id.uuidString.lowercased()
        context.hasAccessToPrivateData = false
        for permission in ext.requestedPermissions where record.permissions.contains(permission.rawValue) {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        for pattern in ext.requestedPermissionMatchPatterns.union(ext.allRequestedMatchPatterns)
            where record.hosts.contains(pattern.string) {
            context.setPermissionStatus(.grantedExplicitly, for: pattern)
        }
        try controller.load(context)
        contexts[record.id] = context
    }

    func toggle(_ record: ExtensionRecord) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let enable = contexts[record.id] == nil
                if enable { try await load(record) }
                else { try unload(record) }
                if let index = library.extensions.firstIndex(where: { $0.id == record.id }) {
                    library.extensions[index].enabled = enable
                }
                notice = "Обнови открытые страницы, чтобы применить изменения."
            } catch { notice = error.localizedDescription }
        }
    }

    private func unload(_ record: ExtensionRecord) throws {
        guard let context = contexts[record.id] else { return }
        try controller.unload(context)
        contexts[record.id] = nil
    }

    func remove(_ record: ExtensionRecord) {
        do {
            try unload(record)
            let path = folder(record.id)
            if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
            library.extensions.removeAll { $0.id == record.id }
            notice = "Расширение удалено. Обнови открытые страницы."
        } catch { notice = error.localizedDescription }
    }

    func perform(_ record: ExtensionRecord, window: WindowModel) {
        guard !window.isPrivate, let context = contexts[record.id], let tab = window.active else { return }
        window.panel = nil
        presentFrom = window.window?.contentView
        context.userGesturePerformed(in: tab)
        context.performAction(for: tab)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        app?.windows.filter { !$0.isPrivate } ?? []
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        guard let current = app?.current, !current.isPrivate else { return nil }
        return current
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openNewTabUsing config: WKWebExtension.TabConfiguration,
                                for context: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        guard let model = (config.window as? WindowModel) ?? app?.current,
              !model.isPrivate, config.url.map(Address.accepts) ?? true else {
            completionHandler(nil, CocoaError(.userCancelled)); return
        }
        let tab = model.open(url: config.url, activate: config.shouldBeActive, useHomepage: false)
        if config.shouldBePinned { model.pin(tab) }
        completionHandler(tab, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        guard let anchor = presentFrom, anchor.window != nil, let view = action.popupPopover else {
            completionHandler(CocoaError(.userCancelled)); return
        }
        popup = view
        view.behavior = .transient
        view.show(relativeTo: NSRect(x: anchor.bounds.maxX - 100, y: anchor.isFlipped ? 48 : anchor.bounds.maxY - 48,
                                     width: 10, height: 10), of: anchor, preferredEdge: .minY)
        presentFrom = nil
        completionHandler(nil)
    }
}
