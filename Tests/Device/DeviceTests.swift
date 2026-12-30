import XCTest
import Foundation
import UIKit
import SwiftData
import PDFKit
@testable import JARVIS

final class DeviceTests: XCTestCase {
    @MainActor func testSwiftDataRoundTripAndInterruptedPlan() throws {
        let repository = try DeviceRepository(memoryOnly: true)
        var state = Workspace()
        state.tasks.append(TodoItem(title: "Revisar dados", priority: true))
        var run = try Run(title: "Revisão", operations: [.tasks(overdue: false)])
        _ = try TaskOrchestrator.prepare(&run, preferences: state.preferences, privateMode: false)
        state.runs = [run]
        try repository.write(state)
        let result = try repository.read()
        XCTAssertEqual(result, state)
        var recovered = try XCTUnwrap(result.runs.first)
        TaskOrchestrator.recover(&recovered)
        XCTAssertEqual(recovered.status, .paused)
        XCTAssertEqual(recovered.steps.first?.uncertain, false)
        try repository.write(Workspace())
        XCTAssertTrue(try repository.read().tasks.isEmpty)
    }

    func testKeychainCanReplaceAndRemoveAnIsolatedTestItem() throws {
        let vault = KeyVault(service: "local.jarvis.tests." + UUID().uuidString)
        defer { try? vault.erase() }
        let value = UUID().uuidString
        XCTAssertNil(try vault.read())
        try vault.save(value)
        XCTAssertTrue(try vault.read() == value)
        let second = UUID().uuidString
        try vault.save(second)
        XCTAssertTrue(try vault.read() == second)
        try vault.erase()
        XCTAssertNil(try vault.read())
    }

    @MainActor func testNoPersistentSecretInRequestURLs() throws {
        let key = UUID().uuidString
        let request = try GeminiWire.request(AIQuery(text: "Teste", preferences: Preferences()))
        let signed = try GoogleTransport.signedRequest(request, key: key)
        XCTAssertEqual(signed.url?.host, "generativelanguage.googleapis.com")
        XCTAssertNil(signed.url?.query)
        XCTAssertTrue(signed.value(forHTTPHeaderField: "x-goog-api-key") == key)
        let live = try LiveConnection.socketRequest(token: "auth_tokens/" + UUID().uuidString)
        XCTAssertNil(live.url?.query)
        XCTAssertTrue(live.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Token ") == true)
        XCTAssertThrowsError(try GoogleTransport.signedRequest(RequestBody(path: "//example.org", body: Data()), key: key))
    }

    @MainActor func testMapsEscapesSpecialCharacters() throws {
        let place = "Rua A & B, nº 8"
        let url = try XCTUnwrap(AppleServices.mapURL(place))
        XCTAssertEqual(url.host, "maps.apple.com")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, place)
    }

    func testTextReaderBounds() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let text = String(repeating: "olá ", count: 8000)
        try text.write(to: tmp, atomically: true, encoding: .utf8)
        let doc = try DocumentReader.extract(tmp)
        XCTAssertEqual(doc.text.count, DocumentReader.textLimit)
        XCTAssertNotNil(doc.limitation)
        XCTAssertNil(doc.jpeg)
    }

    @MainActor func testPDFReaderPreservesPageNumber() throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 600, height: 700))
        let bytes = renderer.pdfData { context in
            context.beginPage()
            ("Pauta de teste" as NSString).draw(at: CGPoint(x: 30, y: 30), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        let doc = try DocumentReader.pdf(bytes, name: "Pauta.pdf")
        XCTAssertTrue(doc.text.contains("Página 1"))
        XCTAssertTrue(doc.text.contains("Pauta de teste"))
    }

    @MainActor func testCommandIsConsumedOnlyOnce() {
        let queue = ForegroundCommands()
        queue.publish(.summary)
        XCTAssertNotNil(queue.take())
        XCTAssertNil(queue.take())
    }
}
