import AppKit

@main
struct RenderIcon {
    static func main() throws {
        guard CommandLine.arguments.count == 3,
              let icon = Bundle(path: CommandLine.arguments[1])?.image(forResource: "AppIcon") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let directory = URL(fileURLWithPath: CommandLine.arguments[2])
        for edge in [16, 32, 64, 128, 256, 512, 1024] {
            try Bitmap.render(width: edge, height: edge, to: directory.appendingPathComponent("\(edge).rgba")) {
                icon.draw(in: NSRect(x: 0, y: 0, width: edge, height: edge))
            }
        }
    }
}
