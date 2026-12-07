import XCTest
@testable import Aircnc

@MainActor
final class AircncTests: XCTestCase {
    func testEveryCopyKeyExistsInBothLanguages() {
        for key in CopyKey.allCases {
            XCTAssertNotNil(CopyTable.en[key.rawValue], "Missing English: \(key.rawValue)")
            XCTAssertNotNil(CopyTable.zhHans[key.rawValue], "Missing Chinese: \(key.rawValue)")
            XCTAssertFalse(CopyTable.en[key.rawValue]?.isEmpty ?? true)
            XCTAssertFalse(CopyTable.zhHans[key.rawValue]?.isEmpty ?? true)
        }
        XCTAssertEqual(CopyTable.en.count, CopyTable.zhHans.count)
    }

    func testLanguageToggleChangesVisibleCopy() {
        let app = AppModel()
        app.language = .en
        XCTAssertEqual(app.text(.welcomeRoleTitle), "How will you use Aircnc?")
        app.toggleLanguage()
        XCTAssertEqual(app.language, .zhHans)
        XCTAssertEqual(app.text(.welcomeRoleTitle), "你将如何使用 Aircnc？")
        app.toggleLanguage()
        XCTAssertEqual(app.language, .en)
    }

    func testSystemLanguageDetectionAndStoredOverride() {
        XCTAssertEqual(AppModel.resolveLanguage(stored: nil, preferredLanguages: ["zh-Hans-US"]), .zhHans)
        XCTAssertEqual(AppModel.resolveLanguage(stored: nil, preferredLanguages: ["en-US"]), .en)
        XCTAssertEqual(AppModel.resolveLanguage(stored: "zh-Hans", preferredLanguages: ["en-US"]), .zhHans)
        XCTAssertEqual(AppModel.resolveLanguage(stored: "invalid", preferredLanguages: ["fr-FR"]), .en)
    }

    func testRoleSelectionAndScreenNavigation() {
        let app = AppModel()
        app.openPreview(role: .tenant)
        XCTAssertEqual(app.selectedRole, .tenant)
        XCTAssertEqual(app.screen, .preview)
        app.returnToWelcome()
        XCTAssertEqual(app.screen, .welcome)
    }
}
