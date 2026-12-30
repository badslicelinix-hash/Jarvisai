import XCTest
#if SWIFT_PACKAGE
@testable import JarvisCore
#else
@testable import JARVIS
#endif

final class JarvisCoreTests: XCTestCase {
    func testPlannerAndTraining() throws {
        var suite = CoreChecks()
        try suite.plannerSuite()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }
    func testFinanceResearchLightingAndVoice() throws {
        var suite = CoreChecks()
        try suite.extensionSuite()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }
    func testDatesAndMeetingReview() throws {
        var suite = CoreChecks()
        try suite.datesAndDocuments()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }

    func testGenerativeAPIAndLive() throws {
        var suite = CoreChecks()
        try suite.providers()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }

    func testVoiceAndHesitations() {
        var suite = CoreChecks()
        suite.voice()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }

    func testLocalStateAndCommands() throws {
        var suite = CoreChecks()
        try suite.local()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }

    func testToolsAndRecovery() throws {
        var suite = CoreChecks()
        try suite.plans()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }
}
