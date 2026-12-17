import Foundation
import XCTest
@testable import BrowserCore

final class NamingPolicyTests: XCTestCase {
    func testStoredOptInWhenSystemOrLanguageUnavailable() throws {
        let saved = try JSONEncoder().encode(NameMode.intelligent)
        let preference = try JSONDecoder().decode(NameMode.self, from: saved)
        XCTAssertEqual(preference, .intelligent)
        for (loaded, locale) in [(false, false), (false, true), (true, false)] {
            let policy = NamingPolicy(available: loaded, localeSupported: locale, isPrivate: false)
            XCTAssertFalse(policy.offersIntelligence)
            XCTAssertEqual(policy.effective(preference), .context)
            XCTAssertEqual(policy.effective(.original), .original)
        }
    }

    func testOnlyAvailableOptedInNonPrivateProfileCanGenerate() {
        let privateWindow = NamingPolicy(available: true, localeSupported: true, isPrivate: true)
        XCTAssertFalse(privateWindow.offersIntelligence)
        for mode in NameMode.allCases { XCTAssertEqual(privateWindow.effective(mode), .original) }
        let active = NamingPolicy(available: true, localeSupported: true, isPrivate: false)
        XCTAssertTrue(active.offersIntelligence)
        XCTAssertEqual(active.effective(.context), .context)
        XCTAssertEqual(active.effective(.intelligent), .intelligent)
    }

    func testNoImplicitOptInForLegacyPreview() throws {
        let oldPreference = try JSONEncoder().encode("Локальный ИИ")
        XCTAssertEqual(try JSONDecoder().decode(NameMode.self, from: oldPreference), .context)
    }
}
