import AppKit
import SwiftUI

struct ChromeSurface: ViewModifier {
    let preferences: Preferences
    let radius: Double
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if preferences.surface == .opaque || reduce {
            content.background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.75).allowsHitTesting(false))
        } else if #available(macOS 26, *), preferences.surface == .glass {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(scheme == .dark ? 0.12 : 0.4), lineWidth: 0.75)
                    .allowsHitTesting(false))
        }
    }
}

extension View {
    func chrome(_ prefs: Preferences, radius: Double? = nil) -> some View {
        modifier(ChromeSurface(preferences: prefs, radius: radius ?? prefs.radius))
    }
}

struct SymbolButton: View {
    let icon: String
    let tooltip: String
    let action: () -> Void
    var size: CGFloat = 30
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    init(_ icon: String, _ tooltip: String, size: CGFloat = 30, action: @escaping () -> Void) {
        self.icon = icon
        self.tooltip = tooltip
        self.action = action
        self.size = size
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: min(14, size * 0.47), weight: .medium))
                .frame(width: size, height: size)
                .contentShape(Rectangle())
                .background(.primary.opacity(hovered && enabled ? 0.085 : 0),
                            in: RoundedRectangle(cornerRadius: size * 0.28))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

struct SiteBadge: View {
    let title: String
    var size: CGFloat = 18
    var body: some View {
        let palettes = Palette.allCases
        let seed = title.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % palettes.count }
        let tones = palettes[seed].colors
        Text(String(title.prefix(1)).uppercased())
            .font(.system(size: size * 0.52, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [Color(hex: tones[1]), Color(hex: tones[0])],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Three hand-drawn bezier ribbons. Their palette follows the active browser theme.
struct Wallpaper: View {
    let prefs: Preferences
    let isPrivate: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let colors = (isPrivate ? Palette.indigo : prefs.palette).colors.map { Color(hex: $0) }
        let bg = dark ? Color(hex: 0x12131A) : Color(hex: 0xFCFAF9)
        ZStack {
            bg
            if prefs.showArtwork {
                LinearGradient(colors: [colors[3].opacity(dark ? 0.045 : 0.7), bg,
                                        colors[1].opacity(dark ? 0.23 : 0.29)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas { context, size in
                    let w = size.width, h = size.height
                    let top = CGPoint(x: 0.08 * w, y: 0.18 * h)
                    let end = CGPoint(x: w, y: h)
                    var far = Path()
                    far.move(to: .init(x: -10, y: h * 0.72))
                    far.addCurve(to: .init(x: w * 1.05, y: h * 0.26),
                                 control1: .init(x: w * 0.54, y: h * 1.18),
                                 control2: .init(x: w * 0.76, y: h * 0.56))
                    far.addLine(to: .init(x: w + 10, y: h + 10))
                    far.addLine(to: .init(x: -10, y: h + 10))
                    far.closeSubpath()
                    context.fill(far, with: .linearGradient(.init(colors: [
                        colors[1].opacity(0.2), colors[1].opacity(0.62), colors[2].opacity(0.9)
                    ]), startPoint: top, endPoint: end))

                    var middle = Path()
                    middle.move(to: .init(x: -5, y: h * 0.47))
                    middle.addCurve(to: .init(x: w + 6, y: h * 0.78),
                                    control1: .init(x: w * 0.32, y: h * 0.89),
                                    control2: .init(x: w * 0.57, y: h * 0.7))
                    middle.addLine(to: .init(x: w + 8, y: h + 4))
                    middle.addLine(to: .init(x: -10, y: h + 4))
                    middle.closeSubpath()
                    context.fill(middle, with: .linearGradient(.init(colors: [
                        colors[1].opacity(0.8), colors[0].opacity(0.47), colors[2].opacity(0.32)
                    ]), startPoint: .init(x: 0, y: h * 0.7), endPoint: end))

                    var near = Path()
                    near.move(to: .init(x: -4, y: h * 0.92))
                    near.addCurve(to: .init(x: w + 10, y: h * 0.79),
                                  control1: .init(x: w * 0.4, y: h * 0.53),
                                  control2: .init(x: w * 0.5, y: h * 1.25))
                    near.addLine(to: .init(x: w + 10, y: h + 6))
                    near.addLine(to: .init(x: -5, y: h + 6))
                    near.closeSubpath()
                    context.fill(near, with: .linearGradient(.init(colors: [
                        colors[2].opacity(0.6), colors[0].opacity(0.81), colors[1].opacity(0.66)
                    ]), startPoint: .init(x: -w * 0.2, y: h * 0.05), endPoint: end))
                    for ribbon in [near, far, middle] {
                        context.stroke(ribbon, with: .color(.white.opacity(0.24)), lineWidth: 0.8)
                    }
                }
                .opacity(dark ? 0.59 : 0.86)
            }
        }
        .allowsHitTesting(false)
    }
}

struct StartPage: View {
    let model: WindowModel
    @State private var query = ""
    @FocusState private var focused: Bool
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let prefs = model.prefs
        let privateMode = model.isPrivate
        GeometryReader { geo in
            let short = geo.size.height < 500
            VStack(spacing: short ? 16 : 26) {
                Spacer(minLength: 10)
                if prefs.showClock && !short {
                    TimelineView(.everyMinute) { clock in
                        Text(clock.date, format: .dateTime.hour().minute())
                            .font(.system(size: 44, weight: .light, design: .rounded)).monospacedDigit()
                    }
                }
                HStack(spacing: 8) {
                    if privateMode {
                        Image(systemName: "eyeglasses").font(.system(size: 28, weight: .medium))
                    } else if let icon = Bundle.main.image(forResource: "AppIcon") {
                        Image(nsImage: icon).resizable().scaledToFit().frame(width: 57, height: 57)
                    }
                    Text(privateMode ? "Приватное окно" : Brand.name)
                        .font(.system(size: short ? 26 : 34, weight: .semibold, design: .rounded))
                        .tracking(-0.9)
                }
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("Адрес или поиск в \(prefs.engine.rawValue)", text: $query)
                        .font(.system(size: 17)).textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit { if !query.isEmpty { model.navigate(query) } }
                        .onExitCommand { query = ""; focused = false }
                    if !query.isEmpty {
                        Button { model.navigate(query) } label: {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.system(size: 24)).foregroundStyle(prefs.palette.accent)
                        }.buttonStyle(.plain).accessibilityLabel("Перейти")
                    } else {
                        Text("↵").font(.title3).foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 570, minHeight: 57)
                .chrome(prefs, radius: max(12, prefs.radius + 9))
                .overlay(RoundedRectangle(cornerRadius: max(12, prefs.radius + 9))
                    .stroke(prefs.palette.accent.opacity(focused ? 0.55 : 0), lineWidth: 1.3).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.06), radius: 25, y: 9)
                if privateMode {
                    Text("В этом окне история не сохраняется, а расширения отключены.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                } else if prefs.showFavorites && !model.library.bookmarks.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(model.library.bookmarks.prefix(max(1, min(6, Int(geo.size.width / 92) - 1)))) { site in
                            Button { model.visit(site.url) } label: {
                                VStack(spacing: 7) {
                                    SiteBadge(title: site.displayTitle, size: short ? 31 : 39)
                                    Text(site.displayTitle).font(.system(size: 12, weight: .medium))
                                        .lineLimit(1).truncationMode(.tail)
                                }
                                .frame(width: 78)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(site.url.absoluteString)
                            .contextMenu {
                                Button("Открыть в новой вкладке") { model.open(url: site.url) }
                                Button("Удалить из закладок") { model.library.toggleBookmark(site.url, title: site.title) }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                Spacer(minLength: 18)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 25)
            .frame(width: geo.size.width, height: geo.size.height)
            .opacity(revealed ? 1 : 0.1)
            .offset(y: revealed ? 0 : 7)
            .onAppear {
                withAnimation(prefs.animate && !reduceMotion ? .easeOut(duration: 0.28) : nil) { revealed = true }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Button { model.panel = .settings } label: {
                Label("Оформление", systemImage: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).padding(.vertical, 9)
                    .chrome(prefs, radius: 17)
            }.buttonStyle(.plain).padding(18)
        }
    }
}
