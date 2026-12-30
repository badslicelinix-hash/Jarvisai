import Foundation
#if SWIFT_PACKAGE
@testable import JarvisCore
#elseif os(iOS)
@testable import JARVIS
#endif

extension CoreChecks {
    mutating func providers() throws {
        func sample(_ text: String, status: Int = 200) -> HTTPResult { .init(status: status, data: Data(text.utf8)) }
        func string(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }
        var db = Workspace()
        let thread = UUID()
        db.append(Message(thread: thread, speaker: .person, text: "histórico autorizado", remoteContext: true))
        db.append(Message(thread: UUID(), speaker: .person, text: "oculta", remoteContext: true))
        db.append(Message(thread: thread, speaker: .assistant, text: "resposta local"))
        try db.saveMemory(.init(kind: .knowledge, label: "Bicicleta", text: "Segredo local"))
        try db.saveMemory(.init(kind: .personal, label: "Ciclismo", text: "Bicicleta amarela", shareable: true))
        var query = try AIQuery.make(text: "Bicicleta", db: db, thread: thread)
        check("privacidade padrão", query.history.isEmpty && query.memories.isEmpty)
        db.preferences.shareHistory = true
        db.preferences.shareMemory = true
        query = try AIQuery.make(text: "Bicicleta", db: db, thread: thread)
        check("somente conversa atual", query.history.count == 1 && query.history.first?.text == "histórico autorizado")
        check("somente memória autorizada", query.memories.count == 1 && query.memories.first?.label == "Ciclismo")
        let request = try GeminiWire.request(query)
        check("caminho fixo", request.path == "v1beta/models/\(db.preferences.model):generateContent")
        let body = string(request.body)
        check("separa dados locais", !body.contains("Segredo local") && !body.contains("oculta") && !body.contains("resposta local"))
        check("proposta estruturada", body.contains("propor_tarefa") && !body.contains("googleSearch"))
        check("desativa registro por solicitação", body.contains(#""store":false"#))
        query.preferences.model = "gemini-X/../../evil?x"
        fails("rejeita desvio de destino", .badModel) { _ = try GeminiWire.request(query) }
        let search = try AIQuery.make(text: "Bicicleta", db: db, thread: thread, research: true)
        let researchBody = string(try GeminiWire.request(search).body)
        check("pesquisa isolada", researchBody.contains("googleSearch") && !researchBody.contains("amarela") && !researchBody.contains("propor_tarefa"))
        let valid = sample(#"{"candidates":[{"content":{"parts":[{"text":"privado","thought":true},{"text":"Olá!"}]},"finishReason":"STOP"}]}"#)
        check("texto sem raciocínio interno", try GeminiWire.reply(valid, research: false).text == "Olá!")
        fails("sem fontes", .noSources) { _ = try GeminiWire.reply(valid, research: true) }
        let sources = sample(#"{"candidates":[{"content":{"parts":[{"text":"Resumo"}]},"groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://example.org","title":"Fonte"}},{"web":{"uri":"https://example.org"}},{"web":{"uri":"javascript:fake"}},{"web":{"uri":"https://user:senha@example.org"}}]}}]}"#)
        check("descarta links inseguros e duplicados", try GeminiWire.reply(sources, research: true).sources == [Source(title: "Fonte", link: "https://example.org")])
        let proposal = sample(#"{"candidates":[{"content":{"parts":[{"functionCall":{"name":"propor_tarefa","args":{"title":"Estudar"}}}]}}]}"#)
        check("proposta sem efeito", try GeminiWire.reply(proposal, research: false, canPropose: true).proposedTask == "Estudar" && db.tasks.isEmpty)
        fails("proposta desabilitada", .rejected) { _ = try GeminiWire.reply(proposal, research: false) }
        let unknown = sample(#"{"candidates":[{"content":{"parts":[{"functionCall":{"name":"enviar","args":{}}}]}}]}"#)
        fails("sem ferramentas arbitrárias", .rejected) { _ = try GeminiWire.reply(unknown, research: false, canPropose: true) }
        fails("filtro", .blocked) { _ = try GeminiWire.reply(sample(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#), research: false) }
        fails("formato inválido", .malformed) { _ = try GeminiWire.reply(sample("..."), research: false) }
        for (code, expected) in [(401, AssistantError.unauthorized), (403, .unauthorized), (404, .badModel),
                                 (429, .quota), (503, .unavailable), (400, .rejected)] {
            fails("HTTP \(code)", expected) {
                _ = try GeminiWire.reply(sample("detalhe privado", status: code), research: false)
            }
        }
        check("credencial temporária", try GeminiWire.token(sample(#"{"name":"auth_tokens/sessao"}"#)) == "auth_tokens/sessao")
        fails("token inválido", .malformed) { _ = try GeminiWire.token(sample(#"{"name":"invalido"}"#)) }
        let setup = string(try LiveWire.setup(db.preferences))
        check("VAD manual", setup.contains("automaticActivityDetection") && setup.contains(#""disabled":true"#))
        check("voz e idioma", setup.contains("Kore") && setup.contains("pt-BR") && setup.contains("AUDIO"))
        let packet = Data(#"{"serverContent":{"inputTranscription":{"text":"Eu"},"outputTranscription":{"text":"Você"},"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm;rate=24000","data":"AAE="}}]},"turnComplete":true}}"#.utf8)
        check("pacote combinado", try LiveWire.events(packet) == [.transcript("Eu"), .reply("Você"), .sound(Data([0,1])), .finished])
        check("interrupção descarta áudio", try LiveWire.events(Data(#"{"serverContent":{"interrupted":true,"modelTurn":{"parts":[{"inlineData":{"mimeType":"audio/pcm","data":"AAE="}}]}}}"#.utf8)) == [.interrupted])
        check("aviso de reconexão", try LiveWire.events(Data(#"{"goAway":{"timeLeft":"3s"}}"#.utf8)) == [.reconnect])
        check("conexão confirmada", try LiveWire.events(Data(#"{"setupComplete":{}}"#.utf8)) == [.ready])
        var buffer = LiveInputBuffer()
        check("silêncio não enviado", try buffer.frames(pcm: Data([0,0]), event: .none).isEmpty)
        let start = try buffer.frames(pcm: Data([1,0]), event: .begin)
        check("preserva a primeira sílaba", start.count == 3 && string(start[0]).contains("activityStart") && string(start[1]).contains("16000"))
        let end = try buffer.frames(pcm: Data(), event: .submit)
        check("fim explícito", end.count == 1 && string(end[0]).contains("activityEnd") && !buffer.active)
        fails("PCM truncado", .malformed) { _ = try LiveWire.audio(Data([1])) }
    }
}
