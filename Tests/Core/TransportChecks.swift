import Foundation
#if SWIFT_PACKAGE
@testable import JarvisCore
#elseif os(iOS)
@testable import JARVIS
#endif

actor ReplyTransport: GeminiTransport {
    var paths: [String] = []
    var receivedKey = false
    var bodyHasKey = false
    let response: HTTPResult
    init(status: Int = 200, json: String = #"{"candidates":[{"content":{"parts":[{"text":"OK"}]}}]}"#) {
        response = HTTPResult(status: status, data: Data(json.utf8))
    }
    func send(_ request: RequestBody, key: String) async throws -> HTTPResult {
        paths.append(request.path)
        receivedKey = !key.isEmpty
        bodyHasKey = String(decoding: request.body, as: UTF8.self).contains(key)
        return response
    }
}

extension CoreChecks {
    mutating func transport() async throws {
        // O valor de teste é um identificador aleatório sem validade externa.
        let sentinel = UUID().uuidString
        let echo = ReplyTransport()
        let ai = GeminiProvider(transport: echo)
        try await ai.validate(key: sentinel, model: Preferences().model)
        let paths = await echo.paths
        let received = await echo.receivedKey
        let exposed = await echo.bodyHasKey
        check("validação chama generateContent", paths == ["v1beta/models/" + Preferences().model + ":generateContent"])
        check("credencial recebida pelo transporte", received)
        check("credencial ausente do corpo e do caminho", !exposed && !paths.joined().contains(sentinel))

        let quota = ReplyTransport(status: 429, json: "mensagem técnica interna")
        do {
            try await GeminiProvider(transport: quota).validate(key: sentinel, model: Preferences().model)
            check("deveria detectar cota", false)
        } catch {
            check("cota retorna erro de domínio", error as? AssistantError == .quota)
            check("cota omite mensagem do provedor", !friendlyError(error).contains("interna"))
        }
        let attempts = await quota.paths
        check("não repete cota automaticamente", attempts.count == 1)

        let live = ReplyTransport(json: #"{"name":"auth_tokens/uso-unico"}"#)
        let token = try await GeminiProvider(transport: live).liveToken(key: sentinel)
        let livePath = await live.paths
        check("token por endpoint dedicado", livePath == ["v1beta/auth_tokens"] && token == "auth_tokens/uso-unico")

        let search = ReplyTransport(json: #"{"candidates":[{"content":{"parts":[{"text":"Relatório"}]},"groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://example.org","title":"Exemplo"}}],"searchEntryPoint":{"renderedContent":"<div>Busca</div>"}}}]}"#)
        var query = AIQuery(text: "Qual é a data?", preferences: Preferences(), research: true)
        let answer = try await GeminiProvider(transport: search).generate(query, key: sentinel)
        check("pesquisa com fonte única", answer.sources.first?.title == "Exemplo" && answer.text == "Relatório")
        check("sugestões devolvidas", answer.searchSuggestions == "<div>Busca</div>")
        var db = Workspace()
        db.append(Message(thread: UUID(), speaker: .assistant, text: answer.text, origin: .research, sources: answer.sources,
                          searchSuggestions: answer.searchSuggestions))
        check("resultado de pesquisa não persistido", db.messages.isEmpty)
        query.preferences.model = "gemini-../segredo"
        let blocked = ReplyTransport()
        do {
            _ = try await GeminiProvider(transport: blocked).generate(query, key: sentinel)
            check("recusar modelo malformado", false)
        } catch {
            check("modelo inválido bloqueado", error as? AssistantError == .badModel)
        }
        let calls = await blocked.paths
        check("nem inicia o transporte", calls.isEmpty)
    }

    static func runIncludingTransport() async -> Self {
        var suite = CoreChecks.run()
        do { try await suite.transport() }
        catch {
            suite.count += 1
            suite.problems.append("Falha no transporte de teste: " + friendlyError(error))
        }
        return suite
    }
}
