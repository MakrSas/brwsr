import AppKit
import BrowserCore
import SwiftUI
import WebKit

@main @MainActor
final class Application: NSObject, NSApplicationDelegate {
    private(set) var windows: [WindowModel] = []
    weak var current: WindowModel?
    private var library: Library!
    private var addons: Addons!
    private var initialURLs: [URL] = []
    private var launched = false
    private var inTest = false
    private var ephemeralStore: WKWebsiteDataStore?
    var cascadePoint = NSPoint.zero

    static func main() {
        let delegate = Application()
        let app = NSApplication.shared
        delegate.inTest = CommandLine.arguments.contains("--self-check")
        app.setActivationPolicy(delegate.inTest ? .accessory : .regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        let manager = FileManager.default
        do {
            let directory: URL
            if inTest {
                directory = manager.temporaryDirectory.appendingPathComponent("Browser-\(UUID().uuidString)")
                ephemeralStore = WKWebsiteDataStore(forIdentifier: UUID())
            } else {
                directory = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: true).appendingPathComponent(Brand.identifier)
            }
            library = try Library(directory: directory)
            addons = Addons(library: library, isolatedStore: ephemeralStore)
            addons.app = self
        } catch {
            if inTest { print("FAIL: \(error)"); exit(1) }
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        buildMenus()
        if inTest {
            Task { @MainActor in
                await SmokeTest.run(app: self, library: library)
            }
            return
        }
        library.setIcon(library.preferences.icon)
        Task { @MainActor in
            await addons.restore()
            launched = true
            for state in library.restoredWindows() { newWindow(state: state) }
            if windows.isEmpty {
                newWindow(origin: initialURLs.isEmpty ? nil : initialURLs.removeFirst())
            }
            for url in initialURLs { current?.open(url: url) }
            initialURLs = []
            NSApp.activate()
        }
    }

    func tearDownTest() async throws {
        guard inTest, let id = ephemeralStore?.identifier else { return }
        for window in windows { window.window?.close() }
        addons = nil
        ephemeralStore = nil
        // The network process may still be releasing the popup's store.
        // Retry only this test profile and only while WebKit reports it busy.
        for attempt in 0..<18 {
            try await Task.sleep(for: .milliseconds(220))
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: id)
                return
            } catch {
                let reason = error as NSError
                guard reason.domain == "WKWebSiteDataStore", reason.code == 1, attempt < 17 else { throw error }
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !inTest else { return }
        let pages = urls.filter(Address.accepts)
        guard launched else { initialURLs.append(contentsOf: pages); return }
        for page in pages {
            if let active = current, !active.isPrivate {
                active.open(url: page)
                active.window?.makeKeyAndOrderFront(nil)
            } else { newWindow(origin: page) }
        }
    }

    @discardableResult
    func newWindow(isPrivate: Bool = false, state: WindowState? = nil, origin: URL? = nil) -> WindowModel {
        let dataStore: WKWebsiteDataStore = isPrivate ? .nonPersistent() : (ephemeralStore ?? .default())
        let model = WindowModel(app: self, library: library, isPrivate: isPrivate, dataStore: dataStore, addons: addons)
        windows.append(model)
        current = model
        model.create(state, show: !inTest, origin: origin)
        return model
    }

    func remove(_ model: WindowModel) {
        if windows.count == 1, !model.isPrivate, let snapshot = model.snapshot() {
            library.saveSession([snapshot])
        }
        windows.removeAll { $0 === model }
        if current === model { current = windows.last }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && launched { newWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if windows.contains(where: { $0.downloads.activeCount > 0 }) && !Self.confirmCancelDownloads() {
            return .terminateCancel
        }
        if !inTest && windows.contains(where: { !$0.isPrivate }) {
            library.saveSession(windows.compactMap { $0.snapshot() })
        }
        return .terminateNow
    }

    static func confirmCancelDownloads() -> Bool {
        let panel = NSAlert()
        panel.messageText = "Идёт загрузка"
        panel.informativeText = "При закрытии незавершённые загрузки будут отменены."
        panel.addButton(withTitle: "Оставить открытым")
        panel.addButton(withTitle: "Отменить загрузки")
        return panel.runModal() == .alertSecondButtonReturn
    }

    private func buildMenus() {
        let main = NSMenu()
        NSApp.mainMenu = main
        func menu(_ title: String) -> NSMenu {
            let sub = NSMenu(title: title)
            let item = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            item.submenu = sub
            return sub
        }
        func add(_ menu: NSMenu, _ title: String, _ key: String, _ selector: Selector,
                 _ flags: NSEvent.ModifierFlags = .command, responder: Bool = false) {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
            if !responder { item.target = self }
            item.keyEquivalentModifierMask = flags
        }
        let app = menu(Brand.name)
        add(app, "О программе", "", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), responder: true)
        add(app, "Настройки…", ",", #selector(settings))
        app.addItem(.separator())
        add(app, "Скрыть", "h", #selector(NSApplication.hide(_:)), responder: true)
        add(app, "Скрыть остальные", "h", #selector(NSApplication.hideOtherApplications(_:)),
            [.command, .option], responder: true)
        add(app, "Завершить", "q", #selector(NSApplication.terminate(_:)), responder: true)

        let file = menu("Файл")
        add(file, "Новое окно", "n", #selector(createWindow))
        add(file, "Приватное окно", "n", #selector(createPrivate), [.command, .shift])
        add(file, "Новая вкладка", "t", #selector(createTab))
        add(file, "Вернуть вкладку", "t", #selector(reopenTab), [.command, .shift])
        add(file, "Закрыть вкладку", "w", #selector(closeTab))
        add(file, "Закрыть окно", "w", #selector(closeWindow), [.command, .shift])
        file.addItem(.separator())
        add(file, "Печать…", "p", #selector(printPage))

        let edit = menu("Правка")
        for (title, key, action) in [("Отменить", "z", "undo:"), ("Повторить", "Z", "redo:"),
                                     ("Вырезать", "x", "cut:"), ("Скопировать", "c", "copy:"),
                                     ("Вставить", "v", "paste:"), ("Выбрать всё", "a", "selectAll:")] {
            add(edit, title, key.lowercased(), NSSelectorFromString(action),
                key == "Z" ? [.command, .shift] : .command, responder: true)
        }
        add(edit, "Найти на странице", "f", #selector(find))

        let view = menu("Вид")
        add(view, "Адресная строка", "l", #selector(address))
        add(view, "Назад", "[", #selector(back))
        add(view, "Вперёд", "]", #selector(forward))
        add(view, "Обновить", "r", #selector(reload))
        add(view, "Обновить без кэша", "r", #selector(reloadFromOrigin), [.command, .shift])
        add(view, "Увеличить", "=", #selector(larger))
        add(view, "Уменьшить", "-", #selector(smaller))
        add(view, "Исходный размер", "0", #selector(resetZoom))
        add(view, "Во весь экран", "f", #selector(NSWindow.toggleFullScreen(_:)), [.control,.command], responder: true)

        let tools = menu("Инструменты")
        add(tools, "Добавить или убрать закладку", "d", #selector(bookmark))
        add(tools, "Закладки", "b", #selector(bookmarks), [.shift, .command])
        add(tools, "История", "y", #selector(history))
        add(tools, "Загрузки", "j", #selector(downloads))
        add(tools, "Расширения", "e", #selector(extensions), [.shift,.command])
        add(tools, "Просмотреть вкладки", "a", #selector(tabSearch), [.shift,.command])

        let window = menu("Окно")
        NSApp.windowsMenu = window
        add(window, "Свернуть", "m", #selector(NSWindow.performMiniaturize(_:)), responder: true)
        add(window, "Следующая вкладка", "\t", #selector(nextTab), [.control])
        add(window, "Предыдущая вкладка", "\t", #selector(previousTab), [.control,.shift])
        add(window, "Следующая вкладка", "]", #selector(nextTab), [.command,.shift])
        add(window, "Предыдущая вкладка", "[", #selector(previousTab), [.command,.shift])
        for number in 1...9 {
            add(window, number == 9 ? "Последняя вкладка" : "Вкладка \(number)",
                String(number), #selector(jump(_:)))
            window.items.last?.tag = number
        }
    }

    @objc func createWindow() { newWindow() }
    @objc func createPrivate() { newWindow(isPrivate: true) }
    @objc func createTab() { if let current { current.open() } else { newWindow() } }
    @objc func closeTab() {
        if let sheet = NSApp.keyWindow?.sheetParent?.attachedSheet { sheet.cancelOperation(nil); return }
        if current?.panel != nil { current?.panel = nil; return }
        if let tab = current?.active { current?.close(tab) }
    }
    @objc func closeWindow() { current?.window?.performClose(nil) }
    @objc func reopenTab() { current?.reopen() }
    @objc func address() { current?.focusAddress() }
    @objc func find() { current?.finding = true }
    @objc func history() { current?.panel = .history }
    @objc func downloads() { current?.panel = .downloads }
    @objc func bookmarks() { current?.panel = .bookmarks }
    @objc func bookmark() { current?.bookmark() }
    @objc func tabSearch() { current?.panel = .tabs }
    @objc func extensions() { current?.panel = .extensions }
    @objc func settings() { (current ?? newWindow()).panel = .settings }
    @objc func back() { current?.active?.page?.goBack() }
    @objc func forward() { current?.active?.page?.goForward() }
    @objc func reload() { current?.active?.refreshOrStop() }
    @objc func reloadFromOrigin() { current?.active?.page?.reloadFromOrigin() }
    @objc func nextTab() { current?.selectRelative(1) }
    @objc func previousTab() { current?.selectRelative(-1) }
    @objc func larger() { if let tab = current?.active { tab.changeZoom(tab.zoom + 0.1) } }
    @objc func smaller() { if let tab = current?.active { tab.changeZoom(tab.zoom - 0.1) } }
    @objc func resetZoom() { current?.active?.changeZoom(1) }
    @objc func jump(_ sender: NSMenuItem) {
        guard let current else { return }
        let index = sender.tag == 9 ? current.tabs.count - 1 : sender.tag - 1
        if current.tabs.indices.contains(index) { current.select(current.tabs[index]) }
    }
    @objc func printPage() {
        guard let view = current?.active?.page else { return }
        view.printOperation(with: NSPrintInfo.shared).run()
    }
}
