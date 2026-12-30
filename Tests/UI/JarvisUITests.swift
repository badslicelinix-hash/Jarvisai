import XCTest

final class JarvisUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-jarvis-ui-test", "-AppleLanguages", "(pt-BR)", "-AppleLocale", "pt_BR"]
        app.launch()
        continueAfterFailure = false
        return app
    }

    func testLocalTaskAndCompletion() {
        let app = launch()
        app.buttons["Nova tarefa"].firstMatch.tap()
        let field = app.textFields["Título da tarefa"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Revisar proposta")
        app.buttons["Criar tarefa"].firstMatch.tap()
        let complete = app.buttons["Concluir tarefa"].firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        complete.tap()
        app.buttons["Feitas"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Reabrir tarefa"].firstMatch.waitForExistence(timeout: 4))
    }

    func testRoutineNeedsApprovalAndCanBeCancelled() {
        let app = launch()
        app.buttons["Rotinas"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Sessão de estudo")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.buttons["Autorizar e iniciar"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Cancelar execução"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Cancelada"].waitForExistence(timeout: 4))
    }

    func testExplicitTextCommand() {
        let app = launch()
        let field = app.textFields["Mensagem"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Nova tarefa: Ligar para Ana\n")
        XCTAssertTrue(app.staticTexts["Tarefa criada: Ligar para Ana."].firstMatch.waitForExistence(timeout: 6))
    }
}
