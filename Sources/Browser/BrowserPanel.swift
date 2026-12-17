import BrowserCore
import SwiftUI
import WebKit

struct BrowserPanel: View {
    let model: WindowModel
    let panel: Panel
    @State private var filter = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(panel.rawValue).font(.title2.bold())
                Spacer()
                if panel == .history && !model.library.history.isEmpty {
                    Button("Очистить…") { clearHistory() }.disabled(model.isPrivate)
                }
                if panel == .downloads {
                    Button("Убрать завершённые") { model.downloads.items.removeAll { !$0.active } }
                        .disabled(!model.downloads.items.contains { !$0.active })
                }
                Button("Готово") { dismiss() }
                    .keyboardShortcut(.cancelAction).buttonStyle(.borderedProminent)
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            switch panel {
            case .settings: SettingsView(model: model, library: model.library)
            case .history, .bookmarks, .tabs:
                VStack(spacing: 0) {
                    TextField("Поиск по названию или адресу", text: $filter)
                        .textFieldStyle(.roundedBorder).padding(.horizontal, 17).padding(.vertical, 12)
                    if panel == .tabs { tabList }
                    else if panel == .history && model.isPrivate {
                        ContentUnavailableView("Приватное окно", systemImage: "eyeglasses",
                                               description: Text("В этом окне история не сохраняется."))
                    } else { links }
                }
            case .downloads: downloads
            case .extensions:
                if let addons = model.extensions { ExtensionPanel(model: model, addons: addons) }
                else {
                    ContentUnavailableView("Расширения отключены", systemImage: "eyeglasses",
                                           description: Text("Открой обычное окно для работы с расширениями."))
                }
            }
        }
        .frame(width: 660, height: 490)
    }

    private func matches(_ name: String, _ url: String) -> Bool {
        filter.isEmpty || name.localizedCaseInsensitiveContains(filter) ||
        url.localizedCaseInsensitiveContains(filter)
    }

    private var links: some View {
        let history = panel == .history
        let sites = (history ? model.library.history : model.library.bookmarks)
            .filter { matches($0.displayTitle, $0.id) }
        return List(sites) { site in
            HStack(spacing: 12) {
                SiteBadge(title: site.displayTitle, size: 31)
                Button { model.visit(site.url) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(site.displayTitle).font(.body.weight(.medium)).lineLimit(1)
                        Text(site.id).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if history {
                    Text(site.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
                SymbolButton("plus.square", "Открыть в новой вкладке") {
                    model.panel = nil
                    model.open(url: site.url)
                }
                SymbolButton("trash", "Удалить") {
                    if history { model.library.history.removeAll { $0.id == site.id } }
                    else { model.library.bookmarks.removeAll { $0.id == site.id } }
                }
            }.padding(.vertical, 4)
        }.overlay {
            if sites.isEmpty {
                ContentUnavailableView(history ? "История пуста" : "Нет закладок", systemImage: history ? "clock" : "star")
            }
        }
    }

    private var tabList: some View {
        List(model.tabs.filter { matches($0.title, $0.address) }, id: \.id) { tab in
            HStack {
                Image(systemName: tab.suspended ? "moon.zzz" : model.active === tab ? "checkmark.circle.fill" : "square")
                    .foregroundStyle(model.prefs.palette.accent)
                Button {
                    model.select(tab)
                    model.panel = nil
                } label: {
                    VStack(alignment: .leading) {
                        Text(tab.title).lineLimit(1)
                        Text(tab.suspended ? "Выгружена · \(tab.address)" : tab.address)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
                SymbolButton(tab.pinned ? "pin.fill" : "pin", "Закрепить или открепить") { model.pin(tab) }
                SymbolButton("xmark", "Закрыть") { model.close(tab) }.disabled(model.tabs.count < 2)
            }.padding(.vertical, 3)
        }
    }

    private var downloads: some View {
        List(model.downloads.items) { item in
            HStack(spacing: 14) {
                Image(systemName: item.state == .done ? "checkmark.circle.fill" : "arrow.down.doc")
                    .font(.title2).foregroundStyle(model.prefs.palette.accent)
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.filename).font(.body.weight(.medium)).lineLimit(1)
                    if item.state == .running { ProgressView(value: item.progress).progressViewStyle(.linear) }
                    Text(item.reason ?? "\(item.state.rawValue)  ·  \(item.origin?.host ?? "")")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                if item.state == .done, let target = item.destination {
                    SymbolButton("magnifyingglass", "Показать в Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([target])
                    }
                } else if item.active { SymbolButton("xmark", "Отменить") { item.cancel() } }
            }.padding(.vertical, 8)
        }.overlay {
            if model.downloads.items.isEmpty {
                ContentUnavailableView("Загрузок пока нет", systemImage: "arrow.down.circle",
                                       description: Text("Здесь видны загрузки текущего окна."))
            }
        }
    }

    private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Очистить историю посещений?"
        alert.informativeText = "Это удалит журнал браузера, но не файлы, закладки или данные сайтов."
        alert.addButton(withTitle: "Отмена")
        alert.addButton(withTitle: "Очистить")
        if alert.runModal() == .alertSecondButtonReturn { model.library.history = [] }
    }
}

private enum SettingsTab: String, CaseIterable {
    case style = "Оформление", tabs = "Интерфейс", general = "Основные", data = "Данные"
}

private struct SettingsView: View {
    let model: WindowModel
    @Bindable var library: Library
    @Environment(\.locale) private var locale
    @State private var section: SettingsTab = .style
    @State private var deleting = false
    @State private var isClearing = false
    @State private var message: String?
    var body: some View {
        VStack(spacing: 0) {
            Picker("Раздел", selection: $section) {
                ForEach(SettingsTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 20).padding(.top, 14)
            if let warning = library.warning { Text(warning).font(.caption).foregroundStyle(.red).padding(5) }
            Form {
                switch section {
                case .style: appearance
                case .tabs: interface
                case .general: general
                case .data: data
                }
            }.formStyle(.grouped)
        }
    }

    @ViewBuilder private var appearance: some View {
        Section {
            Picker("Режим", selection: $library.preferences.theme) {
                ForEach(Theme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            LabeledContent("Палитра") {
                HStack(spacing: 10) {
                    ForEach(Palette.allCases, id: \.self) { item in
                        Button { library.preferences.palette = item } label: {
                            Circle().fill(LinearGradient(colors: [Color(hex: item.colors[1]), item.accent],
                                                         startPoint: .top, endPoint: .bottom))
                                .frame(width: 25, height: 25)
                                .overlay {
                                    if item == model.prefs.palette {
                                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                    }
                                }
                        }.buttonStyle(.plain).help(item.rawValue).accessibilityLabel(item.rawValue)
                    }
                }
            }
            Picker("Панели", selection: $library.preferences.surface) {
                ForEach(Surface.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if #unavailable(macOS 26) {
                Text("До macOS 26 вместо Liquid Glass используется системное размытие.")
                    .foregroundStyle(.secondary).font(.caption)
            }
            LabeledContent("Скругление") {
                Slider(value: $library.preferences.radius, in: 3...23, step: 1).frame(width: 235)
                Text("\(Int(model.prefs.radius))").monospacedDigit().frame(width: 24)
            }
            Toggle("Анимации", isOn: $library.preferences.animate)
        }
        Section("Значок в Dock во время работы") {
            HStack {
                ForEach(IconChoice.allCases, id: \.self) { choice in
                    Button {
                        if choice == .custom { library.pickIcon() } else { library.setIcon(choice) }
                    } label: {
                        HStack(spacing: 4) {
                            if choice == library.preferences.icon { Image(systemName: "checkmark") }
                            Text(choice.rawValue)
                        }
                    }
                }
            }
            Text("Иконка самого приложения в Finder остаётся оригинальной.")
                .foregroundStyle(.secondary).font(.caption)
        }
    }

    @ViewBuilder private var interface: some View {
        Section {
            Picker("Вкладки", selection: $library.preferences.layout) {
                ForEach(Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            LabeledContent("Ширина вкладок") {
                Slider(value: $library.preferences.tabWidth, in: 125...275, step: 5).frame(width: 220)
                Text("\(Int(model.prefs.tabWidth))").monospacedDigit()
            }
            Toggle("Компактные панели", isOn: $library.preferences.compact)
            Toggle("Скрывать единственную вкладку", isOn: $library.preferences.hideSingleTab)
            Toggle("Значки в боковой панели", isOn: $library.preferences.showSidebarIcons)
            Toggle("Показывать полный адрес", isOn: $library.preferences.showFullURL)
        }
        Section("Панель инструментов") {
            Toggle("Домой", isOn: $library.preferences.showHome)
            Toggle("Загрузки", isOn: $library.preferences.showDownloadButton)
            Toggle("Расширения", isOn: $library.preferences.showExtensionButton)
            Toggle("Строка закладок", isOn: $library.preferences.showBookmarksBar)
        }
        Section("Новая вкладка") {
            Toggle("Цветной фон", isOn: $library.preferences.showArtwork)
            Toggle("Часы", isOn: $library.preferences.showClock)
            Toggle("Избранное", isOn: $library.preferences.showFavorites)
        }
    }

    @ViewBuilder private var general: some View {
        Section {
            Picker("Поисковая система", selection: $library.preferences.engine) {
                ForEach(SearchProvider.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            TextField("Домашняя страница", text: $library.preferences.customHomepage,
                      prompt: Text("https://… или пусто"))
                .textFieldStyle(.roundedBorder)
            LabeledContent("Масштаб новых страниц") {
                Slider(value: $library.preferences.zoom, in: 0.6...2, step: 0.1).frame(width: 190)
                Text("\(Int((model.prefs.zoom * 100).rounded()))%").monospacedDigit().frame(width: 42)
            }
            Toggle("Открывать вкладки прошлого сеанса", isOn: $library.preferences.restoreSession)
                .onChange(of: model.prefs.restoreSession) {
                    if !model.prefs.restoreSession { library.saveSession([]) }
                }
        }
        Section("Экономия памяти") {
            Picker("Выгружать неактивные вкладки", selection: $library.preferences.sleepAfterMinutes) {
                Text("Вручную").tag(0)
                ForEach([5, 15, 30, 60, 120], id: \.self) { Text("Через \($0) мин").tag($0) }
            }
            Text("Вкладки с формами, медиа, активными загрузками и закреплённые пропускаются. Состояние веб‑приложений может сброситься при выгрузке.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Section {
            Button("Вернуть стандартное оформление и настройки") {
                library.preferences = Preferences()
                library.setIcon(.standard)
                library.saveSession([])
            }
        }
    }

    @ViewBuilder private var data: some View {
        if Naming.policy(isPrivate: model.isPrivate, locale: locale).offersIntelligence {
            Section("Имена загрузок") {
                Picker("Безымянные файлы", selection: $library.preferences.nameMode) {
                    ForEach(NameMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text("По выбору Apple Intelligence предложит имя для файлов вроде download.pdf по тексту ссылки, заголовку страницы и типу файла. Обработка на этом Mac. Имя можно изменить перед сохранением.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        Section("Конфиденциальность") {
            Toggle("Вести историю посещений", isOn: $library.preferences.rememberHistory)
            Button("Очистить данные сайтов…", role: .destructive) { deleting = true }
                .disabled(isClearing)
                .confirmationDialog("Удалить cookies, кэш и хранилища сайтов в этом профиле?",
                                    isPresented: $deleting, titleVisibility: .visible) {
                    Button("Очистить и выйти из аккаунтов", role: .destructive) {
                        Task {
                            isClearing = true
                            await model.clearData()
                            isClearing = false
                            message = "Данные сайтов удалены."
                        }
                    }
                }
            if let message { Text(message).font(.caption) }
        }
        Section {
            Text("\(Brand.name) · \(Brand.version)  /  WebKit")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct ExtensionPanel: View {
    let model: WindowModel
    let addons: Addons

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Button("Выбрать папку…") { addons.choose() }
                if let example = Bundle.main.url(forResource: "QuietReader", withExtension: nil) {
                    Button("Попробовать Quiet Reader") { addons.installFromUserSelection(example) }
                }
                Spacer()
                if addons.busy { ProgressView().controlSize(.small) }
            }.disabled(addons.busy)
            Text("Распакованные WebExtensions, совместимые с WebKit. Файлы .crx и магазины расширений не поддерживаются.")
                .font(.callout).foregroundStyle(.secondary)
            if let notice = addons.notice { Text(notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            List(model.library.extensions) { record in
                let loaded = addons.contexts[record.id]
                HStack(spacing: 11) {
                    Image(systemName: "puzzlepiece.extension").font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(record.name) · \(record.version)").fontWeight(.medium)
                        Text((record.permissions + record.hosts).joined(separator: ", "))
                            .foregroundStyle(.secondary).font(.caption).lineLimit(2)
                    }
                    Spacer()
                    if let context = loaded, context.action(for: model.active) != nil {
                        Button("Запустить") { addons.perform(record, window: model) }
                    }
                    Toggle("Активно", isOn: .init(get: { loaded != nil }, set: { _ in addons.toggle(record) }))
                        .toggleStyle(.switch).labelsHidden()
                    SymbolButton("trash", "Удалить расширение") { addons.remove(record) }
                }.disabled(addons.busy).padding(.vertical, 8)
            }.overlay {
                if model.library.extensions.isEmpty {
                    ContentUnavailableView("Нет расширений", systemImage: "puzzlepiece.extension",
                                           description: Text("В приватных окнах они всегда выключены."))
                }
            }
        }.padding(20)
    }
}
