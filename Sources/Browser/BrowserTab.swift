import AppKit
import BrowserCore
import Observation
import WebKit

@MainActor @Observable
final class BrowserTab: NSObject, WKNavigationDelegate, WKUIDelegate, WKWebExtensionTab {
    let id = UUID()
    private(set) var page: WKWebView?
    private(set) var title = "Новая вкладка"
    private(set) var url: URL?
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    var failure: String?
    var pinned = false
    var zoom: Double = 1
    var lastUsed = Date()
    private var parkedState: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored weak var owner: WindowModel?
    var suspended: Bool { page == nil && url != nil }
    var isHome: Bool { page == nil && url == nil }
    var address: String { url?.absoluteString ?? "" }
    var isSecure: Bool { url?.scheme == "https" && page?.hasOnlySecureContent == true }

    init(owner: WindowModel, restored: SessionPage? = nil) {
        self.owner = owner
        self.zoom = owner.library.preferences.zoom
        if let restored {
            self.url = restored.url
            self.title = restored.title
            self.pinned = restored.pinned
        }
        super.init()
    }

    private func listen<Value>(_ path: KeyPath<WKWebView, Value>, _ view: WKWebView) {
        observations.append(view.observe(path, options: [.new]) { [weak self] view, _ in
            Task { @MainActor in
                guard let self, self.page === view else { return }
                self.refresh(view)
            }
        })
    }

    func attach(_ supplied: WKWebViewConfiguration? = nil) -> WKWebView {
        if let page { return page }
        let config = supplied ?? WKWebViewConfiguration()
        if let owner, supplied == nil {
            config.websiteDataStore = owner.dataStore
            config.webExtensionController = owner.extensions?.controller
            config.preferences.javaScriptCanOpenWindowsAutomatically = false
            config.preferences.isElementFullscreenEnabled = true
            config.mediaTypesRequiringUserActionForPlayback = .audio
        }
        let view = WKWebView(frame: .init(x: 0, y: 0, width: 900, height: 600), configuration: config)
        view.uiDelegate = self
        view.navigationDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        view.pageZoom = zoom
        self.page = view
        listen(\.title, view)
        listen(\.url, view)
        listen(\.isLoading, view)
        listen(\.estimatedProgress, view)
        listen(\.canGoBack, view)
        listen(\.canGoForward, view)
        return view
    }

    private func refresh(_ view: WKWebView) {
        var changed: WKWebExtension.TabChangedProperties = []
        if let current = view.url, current.absoluteString != "about:blank", current != url {
            url = current
            changed.insert(.URL)
        }
        let display = view.title.flatMap { $0.isEmpty ? nil : String($0.prefix(320)) }
            ?? url?.host ?? "Новая вкладка"
        if title != display { title = display; changed.insert(.title) }
        if isLoading != view.isLoading { isLoading = view.isLoading; changed.insert(.loading) }
        progress = view.estimatedProgress
        canGoBack = view.canGoBack
        canGoForward = view.canGoForward
        if !changed.isEmpty {
            owner?.extensions?.controller.didChangeTabProperties(changed, for: self)
            if owner?.active === self { owner?.updateTitle() }
        }
    }

    func navigate(_ target: URL) {
        guard Address.accepts(target) else { failure = "Неподдерживаемый адрес"; return }
        parkedState = nil
        failure = nil
        url = target
        title = target.host ?? "Загрузка…"
        attach().load(URLRequest(url: target))
    }

    func wake() {
        lastUsed = Date()
        guard suspended, let url else { return }
        let view = attach()
        if let parkedState {
            view.interactionState = parkedState
            self.parkedState = nil
            if view.backForwardList.currentItem != nil { view.reload(); return }
        }
        navigate(url)
    }

    /// Suspending discards the live document. Auto-sleep is opt-in. Avoid
    /// unloading tabs with downloads, camera/mic, playback, or editable fields.
    func suspend() async -> Bool {
        guard let view = page, let owner, let url, Address.accepts(url), owner.active !== self, !pinned,
              !view.isLoading, !owner.downloads.items.contains(where: { $0.active && $0.download.webView === view }),
              view.cameraCaptureState == .none, view.microphoneCaptureState == .none,
              await view.requestMediaPlaybackState() != .playing else { return false }
        let safe = try? await view.evaluateJavaScript("""
        !document.querySelector('input:not([type=hidden]), textarea, select, [contenteditable], iframe,
          video, audio, object, embed')
        """.replacingOccurrences(of: "\n", with: " "), in: nil, contentWorld: .defaultClient) as? Bool
        guard safe == true, self.page === view, owner.active !== self,
              !view.isLoading, self.url == url, !pinned else { return false }
        parkedState = view.interactionState
        releasePage()
        return true
    }

    func releasePage() {
        observations.removeAll()
        page?.navigationDelegate = nil
        page?.uiDelegate = nil
        page?.stopLoading()
        page?.removeFromSuperview()
        page = nil
        canGoBack = false
        canGoForward = false
        isLoading = false
    }

    func goHome() {
        releasePage()
        parkedState = nil
        url = nil
        failure = nil
        title = "Новая вкладка"
        if let value = owner?.library.preferences.customHomepage.trimmingCharacters(in: .whitespaces),
           !value.isEmpty, let target = URL(string: value), Address.accepts(target) { navigate(target) }
        owner?.updateTitle()
    }

    func changeZoom(_ factor: Double) {
        zoom = min(max(factor, 0.4), 3)
        page?.pageZoom = zoom
        owner?.extensions?.controller.didChangeTabProperties(.zoomFactor, for: self)
    }

    func refreshOrStop() {
        if isLoading { page?.stopLoading() }
        else if failure != nil, let url { navigate(url) }
        else { page?.reload() }
    }

    func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
        refresh(view)
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        refresh(view)
        if let url, let owner, !owner.isPrivate { owner.library.visit(url, title: title) }
    }

    func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        navigationFailed(view, error)
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        navigationFailed(view, error)
    }

    private func navigationFailed(_ view: WKWebView, _ error: any Error) {
        let detail = error as NSError
        if detail.domain == NSURLErrorDomain && detail.code == NSURLErrorCancelled { return }
        if detail.domain == "WebKitErrorDomain" && detail.code == 102 { return }
        refresh(view)
        if let failed = detail.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
           Address.accepts(failed) { url = failed }
        failure = detail.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) {
        failure = "Веб-процесс остановлен. Перезагрузи страницу."
        isLoading = false
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        let scheme = url.scheme?.lowercased()
        let internalURL = scheme == "about" || scheme == "blob"
            || (scheme == "data" && (action.shouldPerformDownload || action.targetFrame?.isMainFrame == false))
        guard Address.accepts(url) || internalURL else {
            if action.navigationType == .linkActivated, scheme == "mailto" {
                let question = NSAlert()
                question.messageText = "Открыть почтовое приложение?"
                question.informativeText = String(url.absoluteString.prefix(340))
                question.addButton(withTitle: "Открыть")
                question.addButton(withTitle: "Отмена")
                if question.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
            }
            decisionHandler(.cancel)
            return
        }
        if action.shouldPerformDownload { decisionHandler(.download); return }
        if action.navigationType == .linkActivated, action.modifierFlags.contains(.command), Address.accepts(url) {
            owner?.open(url: url, activate: action.modifierFlags.contains(.shift))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ view: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void) {
        let disposition = (response.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased().trimmingCharacters(in: .whitespaces)
        if response.isForMainFrame && (!response.canShowMIMEType || disposition?.hasPrefix("attachment") == true) {
            decisionHandler(.download)
        } else { decisionHandler(.allow) }
    }

    func webView(_ view: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        owner?.downloads.record(download, tab: self)
    }

    func webView(_ view: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        owner?.downloads.record(download, tab: self)
    }

    func webView(_ view: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        return owner?.open(useHomepage: false).attach(configuration)
    }

    func webViewDidClose(_ view: WKWebView) { owner?.close(self) }

    private func dialog(_ text: String, frame: WKFrameInfo) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host
        alert.informativeText = String(text.prefix(1500))
        alert.addButton(withTitle: "ОК")
        return alert
    }

    func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        if owner?.active === self { _ = dialog(message, frame: frame).runModal() }
        completionHandler()
    }

    func webView(_ view: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = dialog(message, frame: frame)
        alert.addButton(withTitle: "Отмена")
        completionHandler(owner?.active === self && alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ view: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor (String?) -> Void) {
        let alert = dialog(prompt, frame: frame)
        alert.addButton(withTitle: "Отмена")
        let field = NSTextField(frame: .init(x: 0, y: 0, width: 340, height: 26))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        completionHandler(owner?.active === self && alert.runModal() == .alertFirstButtonReturn ? field.stringValue : nil)
    }

    func webView(_ view: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        guard owner?.active === self else { completionHandler(nil); return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.message = "Файлы для \(frame.securityOrigin.host)"
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }

    // MARK: WebExtension tab access (private windows have no controller)
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { owner }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { owner?.tabs.firstIndex(of: self) ?? 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { page }
    func title(for context: WKWebExtensionContext) -> String? { title }
    func url(for context: WKWebExtensionContext) -> URL? { url }
    func isSelected(for context: WKWebExtensionContext) -> Bool { owner?.active === self }
    func isPinned(for context: WKWebExtensionContext) -> Bool { pinned }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !isLoading }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { zoom }
    func activate(for context: WKWebExtensionContext) async throws { owner?.select(self) }
    func close(for context: WKWebExtensionContext) async throws { owner?.close(self) }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws {
        if fromOrigin { page?.reloadFromOrigin() } else { page?.reload() }
    }
}
