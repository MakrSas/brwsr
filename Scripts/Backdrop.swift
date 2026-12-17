import AppKit

/// The Finder backdrop is a hand-drawn vector composition. All measurements
/// are in points in a 720 x 436 window; rasterize at 2x for Retina displays.
@main
struct Backdrop {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        try Bitmap.render(width: 1440, height: 872, to: out) {
            NSGraphicsContext.current!.cgContext.scaleBy(x: 2, y: 2)
            let bounds = NSRect(x: 0, y: 0, width: 720, height: 436)
            func ink(_ rgb: Int, _ alpha: Double = 1) -> NSColor {
                NSColor(srgbRed: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                        blue: Double(rgb & 255) / 255, alpha: alpha)
            }
            func word(_ string: String, _ font: NSFont, _ tracking: CGFloat,
                      _ y: CGFloat, _ color: NSColor) {
                let font = font.fontDescriptor.withDesign(.rounded).flatMap {
                    NSFont(descriptor: $0, size: font.pointSize)
                } ?? font
                let caption = NSAttributedString(string: string, attributes: [
                    .foregroundColor: color, .kern: tracking, .font: font
                ])
                let size = caption.size()
                caption.draw(at: .init(x: bounds.midX - size.width / 2, y: bounds.maxY - y - size.height / 2))
            }

            NSGradient(colors: [ink(0xEEF2F7), ink(0xFFFCFB), ink(0xFFE7E0)])!.draw(in: bounds, angle: -32)
            let title = NSFont.systemFont(ofSize: 41, weight: .semibold)
            word("brwsr", title, -1.6, 55, ink(0x1B191D))
            word("Перетащите brwsr в «Программы»", .systemFont(ofSize: 17, weight: .medium),
                 -0.15, 98, ink(0x584B51))

            // The real app and Applications icons are placed by Finder.
            // Subtle landing rings leave their names clear in either theme.
            for x: CGFloat in [170, 550] {
                let y: CGFloat = bounds.maxY - 212
                let ring = NSBezierPath(ovalIn: NSRect(x: x - 76, y: y - 76, width: 152, height: 152))
                NSGradient(colors: [ink(0xFFFFFF, 0.94), ink(0xFFFFFF, 0.04)])!.draw(in: ring, angle: -78)
                ink(0xFFFFFF, 0.72).setStroke()
                ring.lineWidth = 1.25
                ring.stroke()
            }

            let y = bounds.maxY - 212
            let arrow = NSBezierPath()
            arrow.move(to: NSPoint(x: 305, y: y))
            arrow.line(to: NSPoint(x: 412, y: y))
            arrow.move(to: NSPoint(x: 396, y: y + 16))
            arrow.line(to: NSPoint(x: 412, y: y))
            arrow.line(to: NSPoint(x: 396, y: y - 16))
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.lineWidth = 5
            ink(0xE42D37).setStroke()
            arrow.stroke()

            // An enlarged echo of the icon's black disk and translucent red pane.
            let red = NSBezierPath()
            red.move(to: .init(x: -10, y: 71))
            red.curve(to: NSPoint(x: 730, y: 122), controlPoint1: NSPoint(x: 280, y: -59),
                      controlPoint2: NSPoint(x: 470, y: 87))
            red.line(to: NSPoint(x: 730, y: -10))
            red.line(to: NSPoint(x: -10, y: -10))
            red.close()
            NSGradient(colors: [ink(0xFF947C, 0.26), ink(0xF2344D, 0.42)])!.draw(in: red, angle: 12)
            let disk = NSBezierPath(ovalIn: NSRect(x: 410, y: -274, width: 366, height: 366))
            NSGradient(colors: [ink(0x32313B), ink(0x07080B)])!.draw(in: disk, angle: -63)
            let glass = NSBezierPath(rect: .init(x: 0, y: -1, width: 720, height: 46))
            NSGradient(colors: [ink(0xFF7C70, 0.84), ink(0xF31C31, 0.86),
                                ink(0xFD2938, 0.51)])!.draw(in: glass, angle: 1)
            ink(0xFFFFFF, 0.57).setFill()
            NSRect(x: 0, y: 44.25, width: 720, height: 0.75).fill()
        }
    }
}
