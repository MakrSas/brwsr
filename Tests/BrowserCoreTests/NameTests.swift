import XCTest
@testable import BrowserCore

final class NameTests: XCTestCase {
    func testTitleAndPreservation() {
        let ctx = DownloadContext(pageTitle: "Квартальный отчёт", linkLabel: "Скачать", heading: "Итоги января")
        XCTAssertEqual(ctx.fallback, "Итоги января")
        XCTAssertEqual(SuggestedFilename.propose(original: "download.pdf", stem: ctx.fallback), "Итоги января.pdf")
        XCTAssertEqual(SuggestedFilename.propose(original: "my-resume.pdf", stem: ctx.fallback), "my-resume.pdf")
        XCTAssertEqual(SuggestedFilename.propose(original: "preview.tar.gz", stem: ctx.fallback), "preview.tar.gz")
    }

    func testNoFilenameOrPathInjection() {
        for stem in ["/tmp/payload.app", "../other\\evil.command", "\u{202e}foo/../../run.sh",
                     "Confidential\nReport", String(repeating: "Фото", count: 100)] {
            let name = SuggestedFilename.propose(original: "untitled.pdf", stem: stem)
            XCTAssertTrue(name.hasSuffix(".pdf"))
            XCTAssertEqual(name.filter { $0 == "." }.count, 1)
            XCTAssertLessThan(name.utf8.count, 180)
            XCTAssertNil(name.rangeOfCharacter(from: .controlCharacters.union(.init(charactersIn: "/:\\"))))
        }
    }

    func testGenericAndFileType() {
        for value in ["download (4).jpg", "file_921.zip", "без названия.png", "23444.jpg",
                      "a0011230c019dbfdd62cf349458d4968.csv", "untitled", "blob"] {
            XCTAssertTrue(SuggestedFilename.isGeneric(value), value)
        }
        for value in ["2026-statistics.xlsx", "makr.jpg", "receipt-2026.pdf", "holiday.mov"] {
            XCTAssertFalse(SuggestedFilename.isGeneric(value), value)
        }
        XCTAssertEqual(SuggestedFilename.propose(original: "untitled", stem: "Report.app"), "Report app")
        XCTAssertEqual(SuggestedFilename.propose(original: "file.jpg", stem: nil), "file.jpg")
    }
}
