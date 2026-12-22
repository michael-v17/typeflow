import XCTest
@testable import TypeFlow

/// Fast mode needs two things together: the tier, and `fast_mode` left on.
final class CodexFastModeTests: XCTestCase {
    private let features = ["apps", "code_mode_host", "fast_mode", "web_search"]

    func testLunaAndTerraRunFast() {
        for model in CoachProvider.CodexModel.allCases {
            XCTAssertEqual(EnglishCoach.speedArgs(model: model.rawValue, enabledFeatures: features),
                           ["-c", "service_tier=priority", "--disable", "apps", "--disable", "web_search"])
        }
    }

    func testTheDeeperCheckStaysOnTheStandardTier() {
        let deep = CoachProvider.default.deepModel
        XCTAssertEqual(EnglishCoach.speedArgs(model: deep, enabledFeatures: features),
                       ["--disable", "apps", "--disable", "fast_mode", "--disable", "web_search"])
    }
}
