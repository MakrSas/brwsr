import AppKit
import BrowserCore
import WebKit

/// Runs in the built app with isolated storage, a local-only HTTP fixture and
/// a temporary download directory. It never uses the real browser profile.
@MainActor
enum SmokeTest {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ text: String) { description = text }
    }

    private static func check(_ condition: Bool, _ topic: String) throws {
        if !condition { throw Failure(topic) }
        print("PASS \(topic)")
    }

    private static func wait(_ topic: String, _ predicate: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(14)
        while !predicate() {
            if clock.now >= deadline { throw Failure("timeout: \(topic)") }
            try await Task.sleep(for: .milliseconds(90))
        }
        print("PASS \(topic)")
    }

    static func run(app: Application, library: Library) async {
        let tmp = library.directory
        do {
            try await exercise(app: app, library: library)
            try await app.tearDownTest()
            try? FileManager.default.removeItem(at: tmp)
            print("BRWSR SELF-CHECK OK")
            exit(0)
        } catch {
            try? await app.tearDownTest()
            try? FileManager.default.removeItem(at: tmp)
            let problem = error as NSError
            print("BRWSR SELF-CHECK FAILED · \(error) · \(problem.domain) #\(problem.code) · \(problem.localizedDescription) · \(problem.localizedFailureReason ?? "")")
            exit(1)
        }
    }

    private static func exercise(app: Application, library: Library) async throws {
        guard let last = CommandLine.arguments.last, let port = UInt16(last), port > 1024,
              let base = URL(string: "http://127.0.0.1:\(port)/") else { throw Failure("test port missing") }
        let window = app.newWindow()
        guard let initial = window.active, let host = window.window?.contentView,
              let addons = window.extensions else { throw Failure("window bootstrap") }
        try check(initial.isHome && !window.isPrivate && host.bounds.width > 600, "window + initial tab")
        try check(Bundle.main.image(forResource: "AppIcon") != nil, "layered app icon")
        try await Task.sleep(for: .milliseconds(420))
        try capture(host, name: "home")
        func find(_ node: NSView, _ id: String) -> NSView? {
            if node.identifier?.rawValue == id { return node }
            for child in node.subviews { if let match = find(child, id) { return match } }
            return nil
        }
        let material = find(host, "brwsr.desktopMaterial") as? NSVisualEffectView
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        try check(window.window?.isOpaque == false && window.window?.titlebarAppearsTransparent == true &&
                  (reduced || (material?.blendingMode == .behindWindow && material?.state == .active &&
                               material?.material == .titlebar)), "native Aero WindowServer backdrop or reduced transparency")
        guard let addressField = find(host, "brwsr.address") as? NSSearchField,
              let editor = addressField.delegate as? AddressField.Coordinator else { throw Failure("address field") }
        try check(addressField.maximumRecents == 0, "native address field without saved recent queries")
        let currentPolicy = Naming.policy()
        if !currentPolicy.offersIntelligence {
            library.preferences.nameMode = .intelligent
            let reopened = try Library(directory: library.directory)
            try check(currentPolicy.effective(reopened.preferences.nameMode) == .context,
                      "stored opt-in does not bypass unavailable system or language")
        }

        let sample = library.directory.appendingPathComponent("Fixture")
        try FileManager.default.createDirectory(at: sample, withIntermediateDirectories: true)
        let manifest = """
        {"manifest_version":3,"name":"Offline test","description":"An isolated integration fixture","version":"1.0",
         "content_scripts":[{"matches":["http://127.0.0.1/*"],"js":["probe.js"],"run_at":"document_end"}]}
        """
        try Data(manifest.utf8).write(to: sample.appendingPathComponent("manifest.json"))
        try Data("document.documentElement.dataset.brwsrProbe='ready';".utf8)
            .write(to: sample.appendingPathComponent("probe.js"))
        try await addons.install(from: sample) { _ in false }
        try check(library.extensions.isEmpty && addons.contexts.isEmpty, "deny extension without loading")
        try await addons.install(from: sample) { record in record.hosts == ["http://127.0.0.1/*"] }
        try check(addons.contexts.count == 1, "extension review and load")

        library.preferences.nameMode = .context
        let input = NSTextView()
        input.string = base.absoluteString
        try check(editor.control(addressField, textView: input,
                                doCommandBy: #selector(NSResponder.insertNewline(_:))), "submit through native address field")
        try await wait("address → WKWebView") { initial.title == "Local fixture" && !initial.isLoading }
        guard let page = initial.page else { throw Failure("missing WebKit view") }
        let probe = try await page.evaluateJavaScript("document.documentElement.dataset.brwsrProbe") as? String
        try check(probe == "ready", "WebExtension injected only after grant")
        let found = try await page.find("Report")
        try check(found.matchFound, "find in page")
        try await Task.sleep(for: .milliseconds(130))
        try capture(host, name: "page")

        window.bookmark()
        try check(window.saved, "bookmark")
        window.bookmark()
        try check(!window.saved, "remove bookmark")
        try await wait("visit history") { library.history.count == 1 }
        let file = library.directory.appendingPathComponent("received.report")
        var proposed = ""
        window.downloads.testDestination = { name in proposed = name; return file }
        _ = try await page.evaluateJavaScript("document.querySelector('#file').click()")
        try await wait("WKDownload finished") { window.downloads.items.first?.state == .done }
        try check(proposed == "Annual Report.pdf", "download name from link: \(proposed)")
        try check(try Data(contentsOf: file) == Data("fixture-payload".utf8), "saved bytes")

        _ = try await page.evaluateJavaScript("document.querySelector('#next').click()")
        try await wait("navigate a link") { initial.title == "Second page" && initial.canGoBack && !initial.isLoading }
        app.back()
        try await wait("back") { initial.title == "Local fixture" && initial.canGoForward && !initial.isLoading }
        app.forward()
        try await wait("forward") { initial.title == "Second page" && !initial.isLoading }
        let second = window.open(url: base)
        try await wait("new tab") { second.title == "Local fixture" && window.tabs.count == 2 && !second.isLoading }
        window.pin(initial)
        try check(!(await initial.suspend()), "pinned tab cannot be discarded")
        window.pin(initial)
        try check(await initial.suspend() && initial.suspended, "idle unload")
        window.select(initial)
        try await wait("wake tab") { initial.page?.title == "Second page" && !initial.isLoading }
        app.closeTab()
        try check(window.active === second && window.tabs.count == 1, "close tab")
        app.reopenTab()
        try await wait("reopen tab") { window.tabs.count == 2 && window.active?.title == "Second page" }
        library.preferences.layout = .leading
        library.preferences.surface = .blur
        library.preferences.theme = .dark
        library.preferences.palette = .ocean
        try await Task.sleep(for: .milliseconds(400))
        try capture(host, name: "side")
        library.preferences.layout = .bottom
        library.preferences.surface = .opaque
        try await Task.sleep(for: .milliseconds(350))
        try capture(host, name: "bottom")
        try await wait("opaque mode removes backdrop") {
            guard let backdrop = find(host, "brwsr.desktopMaterial") else { return true }
            return backdrop.isHiddenOrHasHiddenAncestor || backdrop.alphaValue < 0.01 || backdrop.window == nil
        }
        library.preferences.surface = .glass
        try await Task.sleep(for: .milliseconds(260))
        try capture(host, name: "glass")
        library.preferences.restoreSession = true
        library.saveSession([window.snapshot()].compactMap { $0 })
        let reloaded = try Library(directory: library.directory)
        try check(reloaded.preferences.layout == .bottom && reloaded.restoredWindows().first?.pages.count == 2,
                  "profile and session persistence")

        let oldHistory = library.history
        let privateWindow = app.newWindow(isPrivate: true)
        privateWindow.visit(base.appendingPathComponent("private"))
        try await wait("private window") { privateWindow.active?.title == "Private" && privateWindow.active?.isLoading == false }
        let privateProbe = try await privateWindow.active?.page?.evaluateJavaScript(
            "document.documentElement.dataset.brwsrProbe || 'none'") as? String
        try check(privateWindow.extensions == nil && privateProbe == "none" && privateWindow.snapshot() == nil
                  && library.history == oldHistory && privateWindow.dataStore !== window.dataStore, "private isolation")
        privateWindow.window?.performClose(nil)
        if let item = library.extensions.first { addons.remove(item) }
        try check(addons.contexts.isEmpty && library.extensions.isEmpty, "unload and remove extension")
        if let path = Bundle.main.url(forResource: "QuietReader", withExtension: nil) {
            try await addons.install(from: path) { $0.name == "Quiet Reader" }
            try check(addons.contexts.count == 1, "bundled action extension loads")
            guard let context = addons.contexts.values.first, let tab = window.active, let view = tab.page,
                  let action = context.action(for: tab), action.presentsPopup,
                  let popup = action.popupWebView else { throw Failure("extension popup missing") }
            context.userGesturePerformed(in: tab)
            try await wait("bundled popup document") { !popup.isLoading && popup.url != nil }
            let state = try await popup.callAsyncJavaScript("""
                document.querySelector("button").click();
                const status = document.getElementById("status");
                for (let i = 0; i < 80; ++i) {
                    if (status.textContent) return status.textContent;
                    await new Promise(resolve => setTimeout(resolve, 50));
                }
                return "timeout";
                """, arguments: [:], in: nil, contentWorld: .page) as? String
            let applied = try await view.evaluateJavaScript("!!document.getElementById('quiet-reader-style')") as? Bool
            action.closePopup()
            try check(applied == true && state == "Готово", "Quiet Reader styles active document")
            if let item = library.extensions.first { addons.remove(item) }
        } else { throw Failure("missing bundled sample") }
        window.window?.performClose(nil)
    }

    /// Take only this test window's SwiftUI layer, never the desktop or other apps.
    static func capture(_ view: NSView, name: String) throws {
        guard ProcessInfo.processInfo.environment["BRWSR_CAPTURE"] == "1" else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure("capture") }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let cg = rep.cgImage, let context = CGContext(data: nil, width: cg.width, height: cg.height,
                bitsPerComponent: 8, bytesPerRow: 4 * cg.width, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let pixels = context.data else {
            throw Failure("capture buffer")
        }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("brwsr-\(UUID().uuidString).rgba")
        try Data(bytes: pixels, count: cg.width * cg.height * 4).write(to: path, options: .withoutOverwriting)
        print("CAPTURE \(name) \(cg.width) \(cg.height) \(path.path)")
    }
}
