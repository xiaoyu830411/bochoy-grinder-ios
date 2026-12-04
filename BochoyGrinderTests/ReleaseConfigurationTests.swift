import XCTest

final class ReleaseConfigurationTests: XCTestCase {
    func test_appBundleIdentifier_usesPublicTestFlightIdentity() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.yanglinkui.bochoy.grinder")
    }

    func test_testFlightRelease_marketingVersionIsZeroPointEightFive() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, "0.8.5")
    }

    func test_testFlightRelease_buildNumberIsFour() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String, "4")
    }

    func test_nativeLaunchMetadata_isIncludedInAppBundle() throws {
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        let sceneManifest = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any]
        )
        XCTAssertEqual(sceneManifest["UIApplicationSupportsMultipleScenes"] as? Bool, true)
        XCTAssertNotNil(sceneManifest["UISceneConfigurations"] as? [String: Any])
    }

    func test_nonExemptEncryption_isDeclaredFalse() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool, false)
    }

    func test_privacyManifest_isIncludedInAppBundle() {
        XCTAssertNotNil(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
    }

    func test_privacyManifest_disablesTracking() throws {
        let manifest = try privacyManifest()

        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
    }

    func test_privacyManifest_declaresNoCollectedData() throws {
        let manifest = try privacyManifest()
        let collectedDataTypes = try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [Any])

        XCTAssertTrue(collectedDataTypes.isEmpty)
    }

    func test_privacyManifest_declaresOnlyUserDefaultsRequiredReason() throws {
        let manifest = try privacyManifest()
        let accessedAPITypes = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(accessedAPITypes.count, 1)
        let userDefaults = try XCTUnwrap(accessedAPITypes.first)

        XCTAssertEqual(userDefaults["NSPrivacyAccessedAPIType"] as? String, "NSPrivacyAccessedAPICategoryUserDefaults")
        XCTAssertEqual(userDefaults["NSPrivacyAccessedAPITypeReasons"] as? [String], ["CA92.1"])
    }

    private func privacyManifest() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }
}
