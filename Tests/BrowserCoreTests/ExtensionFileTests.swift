import Foundation
import XCTest
@testable import BrowserCore

final class ExtensionFileTests: XCTestCase {
    func testSnapshotIntegrityAndLinks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        let dest = root.appendingPathComponent("dest")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        XCTAssertThrowsError(try ExtensionFiles.digest(at: source))
        try Data("{}".utf8).write(to: source.appendingPathComponent("manifest.json"))
        try Data("original".utf8).write(to: source.appendingPathComponent("script.js"))
        let digest = try ExtensionFiles.digest(at: source, copyingTo: dest)
        XCTAssertEqual(try ExtensionFiles.digest(at: dest), digest)
        try Data("changed".utf8).write(to: source.appendingPathComponent("script.js"))
        XCTAssertNotEqual(try ExtensionFiles.digest(at: source), digest)
        XCTAssertEqual(try ExtensionFiles.digest(at: dest), digest)
        try fm.createSymbolicLink(at: source.appendingPathComponent("link"),
                                  withDestinationURL: dest.appendingPathComponent("script.js"))
        XCTAssertThrowsError(try ExtensionFiles.digest(at: source))
    }
}
