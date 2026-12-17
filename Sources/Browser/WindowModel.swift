import AppKit
import BrowserCore
import SwiftUI
import WebKit

enum Panel: String, Identifiable {
    case history = "История", bookmarks = "Закладки", downloads = "Загрузки"
    case settings = "Настройки", extensions = "Расширения", tabs = "Вкладки"
    var id: String { rawValue }
}

@MainActor @Observable
final class WindowModel: NSObject, NSWindowDelegate, WKWebExtensionWindow {
    let library: Library
    let isPrivate: Bool
    let dataStore: WKWebsiteDataStore
    let downloads = Downloads()
    let extensions: Addons?
    private(set) var tabs: [BrowserTab] = []
    private(set) var selectedID: UUID?
    private(set) var closed: [SessionPage] = []
    var panel: Panel?
    var finding = false
    var focusTick = 0
    var issue: String?
    var fullscreen = false
    @ObservationIgnored var window: NSWindow?
    @ObservationIgnored weak var app: Application?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    var active: BrowserTab? { tabs.first { $0.id == selectedID } }
    var selectedIndex: Int { tabs.firstIndex { $0.id == selectedID } ?? 0 }
    var saved: Bool { library.bookmarks.contains { $0.url == active?.url } }
    var prefs: Preferences { library.preferences }

    init(app: Application, library: Library, isPrivate: Bool, dataStore: WKWebsiteDataStore, addons: Addons?) {
        self.app = app
        self.library = library
        self.isPrivate = isPrivate
        self.dataStore = dataStore
        self.extensions = isPrivate ? nil : addons
        super.init()
        downloads.owner = self
    }

    func create(_ state: WindowState? = nil, show: Bool = true, origin: URL? = nil) {
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 1180, height: 770),
                         styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = Brand.name
        w.isReleasedWhenClosed = false
        w.titleVisibility = .hidden
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.tabbingMode = .disallowed
        w.contentMinSize = .init(width: 720, height: 470)
        w.delegate = self
        window = w
        extensions?.controller.didOpenWindow(self)
        if let state, !state.pages.isEmpty {
            for page in state.pages where Address.accepts(page.url) {
                let restored = BrowserTab(owner: self, restored: page)
                tabs.append(restored)
                extensions?.controller.didOpenTab(restored)
            }
            if !tabs.isEmpty { select(tabs.indices.contains(state.selected) ? tabs[state.selected] : tabs[0]) }
        }
        if tabs.isEmpty { open(url: origin, useHomepage: !isPrivate) }
        let host = NSHostingController(rootView: BrowserRoot(model: self))
        host.sizingOptions = []
        w.contentViewController = host
        // NSHostingController may initially report the minimum fitting size.
        // Set the actual first window frame only after the controller is attached.
        let available = (w.screen ?? NSScreen.main)?.visibleFrame.size ?? .init(width: 1280, height: 840)
        w.setContentSize(.init(width: max(720, min(1180, available.width - 92)),
                               height: max(470, min(770, available.height - 65))))
        w.center()
        if let position = app?.cascadePoint, show {
            let first = NSPoint(x: w.frame.minX, y: w.frame.maxY)
            app?.cascadePoint = w.cascadeTopLeft(from: position == .zero ? first : position)
        }
        if show {
            w.makeKeyAndOrderFront(nil)
        } else {
            w.setFrameOrigin(.init(x: -5000, y: -5000))
            w.orderBack(nil)
        }
        sleepTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) }
                catch { break }
                guard let self else { break }
                await self.prune()
            }
        }
    }

    func snapshot() -> WindowState? {
        guard !isPrivate else { return nil }
        let keep = tabs.filter { $0.url.map(Address.accepts) == true }
        let pages = keep.compactMap { tab in
            tab.url.map { SessionPage(url: $0, title: tab.title, pinned: tab.pinned) }
        }
        return pages.isEmpty ? nil : WindowState(pages: pages, selected: keep.firstIndex { $0.id == selectedID } ?? 0)
    }

    @discardableResult
    func open(url: URL? = nil, activate: Bool = true, useHomepage: Bool = true) -> BrowserTab {
        let tab = BrowserTab(owner: self)
        tabs.append(tab)
        extensions?.controller.didOpenTab(tab)
        if activate || tabs.count == 1 { select(tab) }
        if let url { tab.navigate(url) }
        else if useHomepage && !isPrivate { tab.goHome() }
        if activate && tab.isHome { focusAddress() }
        return tab
    }

    func navigate(_ value: String) {
        guard let url = Address.resolve(value, provider: prefs.engine) else {
            issue = "Проверь адрес. Можно открыть HTTP, HTTPS или ввести поисковый запрос."
            return
        }
        visit(url)
    }

    func visit(_ url: URL) {
        issue = nil
        panel = nil
        finding = false
        active?.navigate(url)
        window?.makeFirstResponder(active?.page)
    }

    func focusAddress() {
        panel = nil
        finding = false
        focusTick += 1
    }

    func select(_ tab: BrowserTab) {
        guard tabs.contains(tab), active !== tab else { return }
        let previous = active
        previous?.lastUsed = Date()
        issue = nil
        finding = false
        selectedID = tab.id
        tab.wake()
        extensions?.controller.didActivateTab(tab, previousActiveTab: previous)
        updateTitle()
    }

    func selectRelative(_ offset: Int) {
        guard !tabs.isEmpty else { return }
        select(tabs[(selectedIndex + offset + tabs.count) % tabs.count])
    }

    func move(_ tab: BrowserTab, to index: Int) {
        guard let original = tabs.firstIndex(of: tab), tabs.indices.contains(index), original != index else { return }
        tabs.remove(at: original)
        tabs.insert(tab, at: index)
        extensions?.controller.didMoveTab(tab, from: original)
    }

    func pin(_ tab: BrowserTab) {
        tab.pinned.toggle()
        if tab.pinned { move(tab, to: 0) }
        extensions?.controller.didChangeTabProperties(.pinned, for: tab)
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(of: tab) else { return }
        if tabs.count == 1 { window?.performClose(nil); return }
        if let url = tab.url, Address.accepts(url) {
            closed.insert(.init(url: url, title: tab.title, pinned: false), at: 0)
            closed = Array(closed.prefix(20))
        }
        if active === tab { select(tabs[index + 1 < tabs.count ? index + 1 : index - 1]) }
        extensions?.controller.didCloseTab(tab)
        tabs.remove(at: index)
        tab.releasePage()
    }

    func reopen() {
        guard !closed.isEmpty else { return }
        open(url: closed.removeFirst().url)
    }

    func bookmark() {
        guard let active, let url = active.url else { return }
        library.toggleBookmark(url, title: active.title)
    }

    func updateTitle() {
        let text = active?.title ?? Brand.name
        window?.title = isPrivate ? "Приватная вкладка · \(Brand.name)" : "\(text) · \(Brand.name)"
    }

    func prune() async {
        let delay = prefs.sleepAfterMinutes
        guard delay > 0 else { return }
        let limit = Date().addingTimeInterval(-Double(delay) * 60)
        for tab in tabs where tab !== active && tab.lastUsed < limit { _ = await tab.suspend() }
    }

    func clearData() async {
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        app?.current = self
        extensions?.controller.didFocusWindow(self)
    }
    func windowDidEnterFullScreen(_ notification: Notification) { fullscreen = true }
    func windowDidExitFullScreen(_ notification: Notification) { fullscreen = false }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard downloads.activeCount > 0 else { return true }
        return Application.confirmCancelDownloads()
    }

    func windowWillClose(_ notification: Notification) {
        sleepTask?.cancel()
        for item in downloads.items where item.active { item.cancel() }
        for tab in tabs {
            extensions?.controller.didCloseTab(tab, windowIsClosing: true)
            tab.releasePage()
        }
        extensions?.controller.didCloseWindow(self)
        window?.delegate = nil
        window = nil
        app?.remove(self)
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { active }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { isPrivate }
    func frame(for context: WKWebExtensionContext) -> CGRect { window?.frame ?? .zero }
    func focus(for context: WKWebExtensionContext) async throws { window?.makeKeyAndOrderFront(nil) }
}
