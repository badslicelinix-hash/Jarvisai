import Foundation
import XCTest
#if SWIFT_PACKAGE
@testable import JarvisCore
#else
@testable import JARVIS
#endif

final class ProviderIntegrationTests: XCTestCase {
    func testEndToEndContractsWithoutNetwork() async throws {
        var suite = CoreChecks()
        try await suite.transport()
        XCTAssertTrue(suite.problems.isEmpty, suite.summary)
    }

    func testProviderRoutesThroughInjectedTransport() async throws {
        let transport = ReplyTransport()
        let provider = GeminiProvider(transport: transport)
        try await provider.validate(key: UUID().uuidString, model: Preferences().model)
        let paths = await transport.paths
        let received = await transport.receivedKey
        let exposed = await transport.bodyHasKey
        XCTAssertEqual(paths, ["v1beta/models/" + Preferences().model + ":generateContent"])
        XCTAssertTrue(received)
        XCTAssertFalse(exposed)
    }

    func testQuotaDoesNotRetryOrDiscloseResponse() async {
        let transport = ReplyTransport(status: 429, json: "mensagem bruta do provedor")
        do {
            try await GeminiProvider(transport: transport).validate(key: UUID().uuidString, model: Preferences().model)
            XCTFail("Deveria recusar")
        } catch {
            XCTAssertEqual(error as? AssistantError, .quota)
            XCTAssertFalse(friendlyError(error).contains("bruta"))
        }
        let paths = await transport.paths
        XCTAssertEqual(paths.count, 1)
    }

    func testLiveTokenUsesDedicatedPath() async throws {
        let transport = ReplyTransport(json: #"{"name":"auth_tokens/uso-unico"}"#)
        let token = try await GeminiProvider(transport: transport).liveToken(key: UUID().uuidString)
        let paths = await transport.paths
        XCTAssertEqual(paths, ["v1beta/auth_tokens"])
        XCTAssertEqual(token, "auth_tokens/uso-unico")
    }
}
