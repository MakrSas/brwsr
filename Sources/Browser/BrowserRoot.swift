import BrowserCore
import SwiftUI
import WebKit

struct BrowserRoot: View {
    @Bindable var model: WindowModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let prefs = model.prefs
        let single = model.tabs.count <= 1 && prefs.hideSingleTab
        let topTabs = prefs.layout == .top && !single
        let sidebar = prefs.layout == .leading && !single
        let bottom = prefs.layout == .bottom && !single
        let gap: CGFloat = prefs.compact ? 4 : 7
        let leading: CGFloat = model.fullscreen ? 0 : 79
        ZStack {
            if model.active?.isHome ?? true { Wallpaper(prefs: prefs, isPrivate: model.isPrivate) }
            else {
                Color(nsColor: .windowBackgroundColor)
                LinearGradient(colors: [prefs.palette.accent.opacity(0.13), .clear, .clear],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
            VStack(spacing: gap) {
                if topTabs {
                    TabStrip(model: model, vertical: false)
                        .padding(.leading, leading).padding(.trailing, 7)
                        .padding(.top, prefs.compact ? 2 : 5)
                }
                HStack(spacing: gap) {
                    if sidebar {
                        TabStrip(model: model, vertical: true)
                            .frame(width: min(247, prefs.tabWidth))
                            .padding(.leading, gap)
                            .padding(.top, model.fullscreen ? 0 : 34)
                    }
                    VStack(spacing: gap) {
                        NavigationRow(model: model)
                            .padding(.leading, sidebar ? 0 : (topTabs ? gap : leading + gap))
                            .padding(.trailing, gap)
                            .padding(.top, topTabs ? 0 : gap)
                        if let issue = model.issue {
                            HStack {
                                Image(systemName: "info.circle")
                                Text(issue).lineLimit(2)
                                Spacer()
                                SymbolButton("xmark", "Закрыть", size: 23) { model.issue = nil }
                            }.padding(.horizontal, 12).font(.callout)
                        }
                        if prefs.showBookmarksBar && !model.isPrivate && !model.library.bookmarks.isEmpty {
                            FavoritesBar(model: model)
                        }
                        PageContainer(model: model)
                            .padding(.leading, sidebar ? 0 : gap)
                            .padding(.trailing, gap)
                    }
                }
                if bottom {
                    TabStrip(model: model, vertical: false).padding(.horizontal, gap)
                }
            }
            .padding(.bottom, gap)
        }
        .ignoresSafeArea(.container, edges: .top)
        .tint(prefs.palette.accent)
        .preferredColorScheme(prefs.theme.scheme)
        .animation(!reduceMotion && prefs.animate ? .smooth(duration: 0.21) : nil, value: prefs.layout)
        .animation(!reduceMotion && prefs.animate ? .smooth(duration: 0.2) : nil, value: model.tabs.map(\.id))
        .sheet(item: $model.panel) { panel in
            BrowserPanel(model: model, panel: panel)
                .tint(prefs.palette.accent)
                .preferredColorScheme(prefs.theme.scheme)
        }
    }
}

private struct PageContainer: View {
    let model: WindowModel
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let active = model.active, let failure = active.failure {
                ContentUnavailableView {
                    Label("Не удалось открыть страницу", systemImage: "network.slash")
                } description: {
                    Text(failure).textSelection(.enabled).frame(maxWidth: 475)
                } actions: {
                    Button("Повторить") { active.refreshOrStop() }.buttonStyle(.borderedProminent)
                    Button("На начальную") { active.goHome() }
                }
            } else if let tab = model.active, let page = tab.page {
                WebHost(page: page)
                    .clipShape(RoundedRectangle(cornerRadius: model.prefs.radius * 0.68, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: model.prefs.radius * 0.68, style: .continuous)
                        .strokeBorder(.primary.opacity(0.095), lineWidth: 0.7).allowsHitTesting(false))
                    .overlay(alignment: .topLeading) {
                        if tab.isLoading {
                            ProgressView(value: tab.progress).progressViewStyle(.linear)
                                .controlSize(.small).padding(.horizontal, 8)
                        }
                    }
                if model.finding { PageFind(model: model, page: page).padding(10) }
            } else { StartPage(model: model).id(model.selectedID) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WebHost: NSViewRepresentable {
    let page: WKWebView
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ host: NSView, context: Context) {
        guard host.subviews.first !== page else { return }
        host.subviews.forEach { $0.removeFromSuperview() }
        page.frame = host.bounds
        page.autoresizingMask = [.width, .height]
        host.addSubview(page)
    }
}

private struct PageFind: View {
    let model: WindowModel
    let page: WKWebView
    @State private var text = ""
    @State private var notFound = false
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 5) {
            TextField("Найти на странице", text: $text)
                .focused($focused)
                .textFieldStyle(.roundedBorder)
                .frame(width: 185)
                .onSubmit { find(back: false) }
                .onExitCommand { dismiss() }
            if notFound { Text("Нет").font(.caption).foregroundStyle(.secondary) }
            SymbolButton("chevron.up", "Предыдущее", size: 23) { find(back: true) }
            SymbolButton("chevron.down", "Следующее", size: 23) { find(back: false) }
            SymbolButton("xmark", "Закрыть", size: 23) { dismiss() }
        }
        .padding(9).chrome(model.prefs, radius: 13).shadow(color: .black.opacity(0.1), radius: 9)
        .onAppear { focused = true }
    }
    private func find(back: Bool) {
        let config = WKFindConfiguration()
        config.backwards = back
        config.wraps = true
        page.find(text, configuration: config) { notFound = !$0.matchFound }
    }
    private func dismiss() {
        page.find("") { _ in }
        model.finding = false
        model.window?.makeFirstResponder(page)
    }
}

private struct NavigationRow: View {
    let model: WindowModel
    @State private var address = ""
    @State private var textSelection: TextSelection?
    @FocusState private var editing: Bool
    @Environment(\.colorScheme) var scheme
    private var display: String {
        guard let tab = model.active else { return "" }
        return model.prefs.showFullURL ? tab.address : tab.url?.host ?? tab.address
    }

    var body: some View {
        let active = model.active
        let prefs = model.prefs
        let ctl: CGFloat = prefs.compact ? 24 : 30
        HStack(spacing: prefs.compact ? 2 : 4) {
            if model.isPrivate {
                Image(systemName: "eyeglasses").font(.title3).padding(.horizontal, 5)
                    .help("Приватное окно")
            }
            SymbolButton("chevron.left", "Назад  ⌘[", size: ctl) { active?.page?.goBack() }
                .disabled(active?.canGoBack != true)
            SymbolButton("chevron.right", "Вперёд  ⌘]", size: ctl) { active?.page?.goForward() }
                .disabled(active?.canGoForward != true)
            SymbolButton(active?.isLoading == true ? "xmark" : "arrow.clockwise",
                         "Остановить или обновить  ⌘R", size: ctl) { active?.refreshOrStop() }
                .disabled(active?.isHome != false)
            if prefs.showHome {
                SymbolButton("house", "На начальную", size: ctl) { active?.goHome() }
            }
            HStack(spacing: 8) {
                let icon = active?.isHome == true ? "magnifyingglass" :
                    (active?.isSecure == true ? "lock.fill" : "exclamationmark.triangle")
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active?.url?.scheme == "http" ? Color.orange : Color.secondary)
                    .help(active?.isSecure == true ? "Соединение HTTPS" : "Адрес сайта")
                TextField("Адрес или поиск", text: $address, selection: $textSelection)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5)).focused($editing)
                    .onSubmit {
                        let query = address
                        editing = false
                        model.navigate(query)
                    }
                    .onExitCommand { editing = false; address = display }
                    .onChange(of: model.focusTick) { focusAddress() }
                    .onChange(of: editing) {
                        if editing { selectText() } else { address = display }
                    }
                    .onChange(of: display, initial: true) { if !editing { address = display } }
                    .onChange(of: model.selectedID) {
                        address = display
                        editing = model.active?.isHome == true
                    }
                if let active, abs(active.zoom - 1) > 0.01 && !active.isHome {
                    Button("\(Int((active.zoom * 100).rounded()))%") { active.changeZoom(1) }
                        .buttonStyle(.plain).font(.caption).help("Сбросить масштаб")
                }
                if let url = active?.url, Address.accepts(url) {
                    SymbolButton(model.saved ? "star.fill" : "star", "Закладка  ⌘D", size: 23) {
                        model.bookmark()
                    }.foregroundStyle(model.saved ? prefs.palette.accent : .secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: prefs.compact ? 28 : 33)
            .background((scheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.71)),
                        in: RoundedRectangle(cornerRadius: prefs.radius * 0.75))
            .overlay(RoundedRectangle(cornerRadius: prefs.radius * 0.75)
                .stroke(editing ? prefs.palette.accent.opacity(0.78) : .primary.opacity(0.12),
                        lineWidth: editing ? 1.4 : 0.7).allowsHitTesting(false))
            .padding(.horizontal, 3)
            if prefs.showDownloadButton {
                SymbolButton("arrow.down.circle", "Загрузки  ⌘J", size: ctl) { model.panel = .downloads }
                    .overlay(alignment: .topTrailing) {
                        if model.downloads.activeCount > 0 {
                            Circle().fill(prefs.palette.accent).frame(width: 7, height: 7)
                        }
                    }
            }
            if prefs.showExtensionButton && !model.isPrivate {
                SymbolButton("puzzlepiece.extension", "Расширения", size: ctl) { model.panel = .extensions }
            }
            if prefs.hideSingleTab && model.tabs.count == 1 {
                SymbolButton("plus", "Новая вкладка", size: ctl) { model.open() }
            }
            ActionsMenu(model: model, size: ctl)
        }
        .padding(.horizontal, 7).padding(.vertical, prefs.compact ? 3 : 5)
        .chrome(prefs)
        .onAppear { if model.active?.isHome == true { focusAddress() } }
    }

    private func focusAddress() {
        editing = true
        selectText()
    }
    private func selectText() {
        address = model.active?.address ?? ""
        textSelection = TextSelection(range: address.startIndex..<address.endIndex)
    }
}

private struct ActionsMenu: View {
    let model: WindowModel
    let size: CGFloat
    var body: some View {
        Menu {
            Button("Новая вкладка") { model.open() }
            Button("Новое окно") { model.app?.newWindow() }
            Button("Приватное окно") { model.app?.newWindow(isPrivate: true) }
            Button("Вернуть закрытую вкладку") { model.reopen() }.disabled(model.closed.isEmpty)
            Divider()
            Button("Найти на странице") { model.finding = true }.disabled(model.active?.page == nil)
            Button("Закладки") { model.panel = .bookmarks }
            if !model.isPrivate { Button("История") { model.panel = .history } }
            Button("Загрузки") { model.panel = .downloads }
            if !model.isPrivate { Button("Расширения") { model.panel = .extensions } }
            Button("Все вкладки") { model.panel = .tabs }
            Divider()
            Button("Настройки…") { model.panel = .settings }
        } label: {
            Image(systemName: "ellipsis").frame(width: size, height: size)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(width: size).fixedSize().accessibilityLabel("Меню")
    }
}

private struct TabStrip: View {
    let model: WindowModel
    let vertical: Bool
    private var height: CGFloat { model.prefs.compact ? 28 : 34 }
    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 5))
        layout {
            ScrollViewReader { reader in
                ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                    layout {
                        ForEach(model.tabs, id: \.id) { tab in
                            TabCell(model: model, tab: tab, vertical: vertical)
                                .frame(width: vertical ? nil : (tab.pinned ? 48 : model.prefs.tabWidth))
                                .frame(height: height)
                                .id(tab.id)
                        }
                    }.padding(3)
                }.onChange(of: model.selectedID) {
                    if let id = model.selectedID { reader.scrollTo(id, anchor: .center) }
                }
            }
            HStack(spacing: 1) {
                SymbolButton("plus", "Новая вкладка  ⌘T") { model.open() }
                if vertical { Spacer() }
                SymbolButton("square.on.square", "Все вкладки") { model.panel = .tabs }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: vertical ? nil : height + 6)
        .chrome(model.prefs)
    }
}

private struct TabCell: View {
    let model: WindowModel
    let tab: BrowserTab
    let vertical: Bool
    @State private var hover = false
    @State private var target = false
    var body: some View {
        let selected = model.active === tab
        let radius = model.prefs.radius * 0.8
        HStack(spacing: 3) {
            Button { model.select(tab) } label: {
                HStack(spacing: 7) {
                    if !vertical || model.prefs.showSidebarIcons {
                        if tab.isLoading {
                            ProgressView().controlSize(.mini).frame(width: 17)
                        } else if tab.pinned || tab.suspended || tab.isHome {
                            Image(systemName: tab.pinned ? "pin.fill" : tab.suspended ? "moon.zzz" : "house")
                                .font(.system(size: 12, weight: .medium))
                        } else { SiteBadge(title: tab.url?.host ?? tab.title, size: 16) }
                    }
                    if !tab.pinned || vertical {
                        Text(tab.title).font(.system(size: 12.5, weight: selected ? .medium : .regular))
                            .lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !tab.pinned && (hover || selected) {
                SymbolButton("xmark", "Закрыть вкладку", size: 19) { model.close(tab) }
            }
        }
        .padding(.leading, tab.pinned && !vertical ? 0 : 9)
        .padding(.trailing, tab.pinned && !vertical ? 0 : 5)
        .foregroundStyle(selected ? .primary : .secondary)
        .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(selected ? Color(nsColor: .controlBackgroundColor).opacity(0.84) :
                    Color.primary.opacity(hover ? 0.07 : 0)))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(model.prefs.palette.accent.opacity(target ? 0.9 : selected ? 0.22 : 0), lineWidth: 1)
            .allowsHitTesting(false))
        .contentShape(Rectangle())
        .contextMenu {
            Button(tab.pinned ? "Открепить" : "Закрепить") { model.pin(tab) }
            if let url = tab.url, Address.accepts(url) {
                Button("Дублировать") { model.open(url: url) }
                Button("Скопировать адрес") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
            if !selected && !tab.pinned && tab.page != nil {
                Button("Усыпить вкладку") {
                    Task {
                        if !(await tab.suspend()) { model.issue = "Вкладка активна или содержит форму, медиа либо загрузку." }
                    }
                }
            }
            Divider()
            Button("Закрыть") { model.close(tab) }
        }
        .onHover { hover = $0 }
        .help(tab.title)
        .draggable(tab.id.uuidString)
        .dropDestination(for: String.self) { payload, _ in
            guard let id = payload.first.flatMap(UUID.init(uuidString:)),
                  let dragged = model.tabs.first(where: { $0.id == id }),
                  let index = model.tabs.firstIndex(of: tab) else { return false }
            model.move(dragged, to: index)
            return true
        } isTargeted: { target = $0 }
    }
}

private struct FavoritesBar: View {
    let model: WindowModel
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(model.library.bookmarks) { link in
                    Button { model.visit(link.url) } label: {
                        HStack(spacing: 5) {
                            SiteBadge(title: link.displayTitle, size: 14)
                            Text(link.displayTitle).font(.caption).lineLimit(1).frame(maxWidth: 140)
                        }
                    }.buttonStyle(.plain).help(link.url.absoluteString)
                }
            }.padding(.horizontal, 10)
        }.frame(height: 20)
    }
}
