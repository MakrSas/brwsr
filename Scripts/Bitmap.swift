import AppKit

// An uncompressed, tightly packed RGBA intermediary. This keeps artwork and
// screenshot export deterministic across ImageIO versions on the build host.
enum Bitmap {
    static func render(width: Int, height: Int, to url: URL, draw: () -> Void) throws {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bitmapFormat: [],
                                       bytesPerRow: width * 4, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: rep), let raw = rep.bitmapData else {
            throw CocoaError(.fileWriteUnknown)
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        draw()
        NSGraphicsContext.restoreGraphicsState()
        try Data(bytes: raw, count: width * height * 4).write(to: url)
    }
}
