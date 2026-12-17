import AppKit
import SwiftUI

/// A single, continuous AppKit backdrop under the titlebar, tabs and toolbar.
/// No image of the desktop is requested or stored. The WindowServer composites
/// the material from *behind the window*, never from a web page.
struct DesktopMaterial: NSViewRepresentable {
    let aero: Bool
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.identifier = NSUserInterfaceItemIdentifier("brwsr.desktopMaterial")
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = aero ? .titlebar : .sidebar
        view.alphaValue = aero ? 0.88 : 1
    }
}

struct WindowSurface: View {
    let model: WindowModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let prefs = model.prefs
        let aero = prefs.surface == .aero
        let dark = scheme == .dark
        if reduceTransparency || prefs.surface == .opaque {
            Color(nsColor: .windowBackgroundColor)
        } else {
            ZStack {
                DesktopMaterial(aero: aero)
                if aero {
                    let tint = model.isPrivate ? Palette.indigo.accent : prefs.palette.accent
                    Color(hex: dark ? 0x142C45 : 0x91CAEF).opacity(dark ? 0.22 : 0.17)
                    LinearGradient(colors: [.white.opacity(dark ? 0.13 : 0.34), .clear,
                                            tint.opacity(0.06), .white.opacity(dark ? 0.04 : 0.15), .clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    LinearGradient(colors: [.white.opacity(dark ? 0.16 : 0.48), .clear],
                                   startPoint: .top, endPoint: .init(x: 0.5, y: 0.055))
                    Rectangle().strokeBorder(.white.opacity(dark ? 0.22 : 0.46), lineWidth: 0.8)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Native momentary back/forward group, including system hit targets,
/// focus, pressed-state feedback and VoiceOver descriptions.
struct NavigationSegments: NSViewRepresentable {
    let model: WindowModel

    @MainActor final class Coordinator: NSObject {
        weak var model: WindowModel?
        @objc func clicked(_ sender: NSSegmentedControl) {
            switch sender.selectedSegment {
            case 0: model?.active?.page?.goBack()
            case 1: model?.active?.page?.goForward()
            default: break
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSSegmentedControl {
        let symbols = [("chevron.left", "Назад"), ("chevron.right", "Вперёд")]
        let images = symbols.map { NSImage(systemSymbolName: $0.0, accessibilityDescription: $0.1) ?? NSImage() }
        let control = NSSegmentedControl(images: images, trackingMode: .momentary,
                                         target: context.coordinator, action: #selector(Coordinator.clicked(_:)))
        control.segmentStyle = .automatic
        control.setToolTip("Назад  ⌘[", forSegment: 0)
        control.setToolTip("Вперёд  ⌘]", forSegment: 1)
        return control
    }
    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.model = model
        control.controlSize = model.prefs.compact ? .small : .regular
        control.setEnabled(model.active?.canGoBack == true, forSegment: 0)
        control.setEnabled(model.active?.canGoForward == true, forSegment: 1)
    }
}

/// Use the AppKit field/editor pair so text selection, input methods, focus,
/// undo, the native clear button and accessibility work like other Mac apps.
struct AddressField: NSViewRepresentable {
    let model: WindowModel

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        weak var model: WindowModel?
        var selected: UUID?
        var focusTick = -1
        var reading = ""
        var expanded = ""
        var editing = false

        func controlTextDidBeginEditing(_ note: Notification) {
            guard let field = note.object as? NSSearchField else { return }
            editing = true
            if !expanded.isEmpty && field.stringValue == reading && reading != expanded {
                field.stringValue = expanded
                field.selectText(nil)
            }
        }
        func controlTextDidEndEditing(_ note: Notification) {
            editing = false
            (note.object as? NSSearchField)?.stringValue = reading
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            if command == #selector(NSResponder.insertNewline(_:)) {
                let query = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !query.isEmpty else { return true }
                editing = false
                control.window?.makeFirstResponder(nil)
                model?.navigate(query)
                if let page = model?.active?.page { control.window?.makeFirstResponder(page) }
                return true
            }
            if command == #selector(NSResponder.cancelOperation(_:)) {
                editing = false
                control.stringValue = reading
                control.window?.makeFirstResponder(model?.active?.page)
                return true
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField(frame: .zero)
        field.identifier = .init("brwsr.address")
        field.setAccessibilityLabel("Адрес или поиск")
        field.placeholderString = "Адрес или поиск"
        field.delegate = context.coordinator
        field.maximumRecents = 0
        field.sendsWholeSearchString = true
        field.sendsSearchStringImmediately = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.lineBreakMode = .byTruncatingTail
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        let coordinator = context.coordinator
        coordinator.model = model
        let tab = model.active
        let full = tab?.address ?? ""
        coordinator.expanded = full
        coordinator.reading = model.prefs.showFullURL ? full : tab?.url?.host ?? full
        let changed = coordinator.selected != model.selectedID
        let focus = (coordinator.focusTick != model.focusTick && coordinator.focusTick >= 0)
            || (changed && tab?.isHome == true)
        coordinator.selected = model.selectedID
        coordinator.focusTick = model.focusTick
        if changed || !coordinator.editing { field.stringValue = coordinator.reading }
        field.controlSize = model.prefs.compact ? .regular : .large
        field.font = NSFont.systemFont(ofSize: model.prefs.compact ? 12 : 13)
        if focus {
            DispatchQueue.main.async { [weak field, weak coordinator] in
                guard let field, let coordinator, field.window != nil else { return }
                coordinator.editing = true
                field.stringValue = coordinator.expanded
                field.window?.makeFirstResponder(field)
                field.selectText(nil)
            }
        } else if changed && coordinator.editing {
            coordinator.editing = false
            field.window?.makeFirstResponder(tab?.page)
        }
    }
}
