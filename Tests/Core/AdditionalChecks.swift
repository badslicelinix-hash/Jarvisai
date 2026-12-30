import Foundation
#if SWIFT_PACKAGE
@testable import JarvisCore
#elseif os(iOS)
@testable import JARVIS
#endif

extension CoreChecks {
    mutating func datesAndDocuments() throws {
        var calendar = Calendar(identifier: .gregorian)
        guard let fixed = TimeZone(secondsFromGMT: -10_800) else { throw AssistantError.unavailable }
        calendar.timeZone = fixed
        let now = Date(timeIntervalSince1970: 1_704_110_400) // 1º de janeiro de 2024 às 09h, GMT-3
        func parse(_ input: String) throws -> Schedule.DatedTitle? {
            try Schedule.datedTitle(input, now: now, calendar: calendar)
        }
        let lunch = try parse("Almoço amanhã às 12h30")
        check("título preservado", lunch?.title == "Almoço")
        check("horário de amanhã", lunch?.date == now.addingTimeInterval(27.5*3600))
        check("hora de hoje", try parse("Visita hoje às 14:45")?.date == now.addingTimeInterval(5.75*3600))
        check("hora falada", try parse("Aula amanhã às três e meia da tarde")?.date == now.addingTimeInterval(30.5*3600))
        check("dois dias", try parse("Aula para depois de amanhã às nove") == Schedule.DatedTitle(title: "Aula", date: now.addingTimeInterval(48*3600)))
        fails("dois dias incompatíveis", .invalidDate) { _ = try parse("Aula hoje ou amanhã às nove") }
        fails("período contraditório", .invalidDate) { _ = try parse("Aula amanhã às 17 da manhã") }
        check("hora com espaço", try parse("Sair hoje às 19 h 30.")?.date == now.addingTimeInterval(10.5*3600))
        check("sem marcador", try parse("Telefonar ao dentista") == nil)
        fails("não confunde ontem", .invalidDate) { _ = try parse("Ligar hoje às 8h") }
        fails("hora incompleta", .invalidDate) { _ = try parse("Ligar amanhã") }
        fails("hora impossível", .invalidDate) { _ = try parse("Ligar amanhã às 25h17") }
        fails("minuto impossível", .invalidDate) { _ = try parse("Ligar amanhã às 19:75") }
        check("aviso relativo", try Schedule.offset("20 minutos", now: now) == now.addingTimeInterval(1200))
        fails("limite de aviso", .invalidDate) { _ = try Schedule.offset("450 horas", now: now) }
        fails("aviso negativo", .invalidDate) { _ = try Schedule.offset("-4 horas", now: now) }
        let db = Workspace()
        let when = now.addingTimeInterval(24*3600)
        check("lembrete com hífen", try LocalRouter.route("Lembre-me de ligar amanhã às nove", db: db, now: now, calendar: calendar)
              == .plan("Novo lembrete", [.reminder(title: "ligar", due: when)]))
        check("evento com prazo", try LocalRouter.route("Evento: aula amanhã às 09:00", db: db, now: now, calendar: calendar)
              == .plan("Evento de uma hora", [.event(title: "aula", start: when, end: when.addingTimeInterval(3600))]))
        let local = try LocalRouter.route("Nova tarefa: correr amanhã às 9h", db: db, now: now, calendar: calendar)
        check("tarefa local datada", local == .plan("Nova tarefa", [.createTask(title: "correr", due: when, project: nil)]))
        let multiple = try LocalRouter.route("Crie as tarefas: Pegar cesta; Comprar pão amanhã às 9h", db: db, now: now, calendar: calendar)
        check("tarefas em lote", multiple == .plan("Criar 2 tarefas", [
            .createTask(title: "Pegar cesta", due: nil, project: nil),
            .createTask(title: "Comprar pão", due: when, project: nil)
        ]))
        fails("horário inválido bloqueia o lote", .invalidDate) {
            _ = try LocalRouter.route("Novas tarefas: Pegar cesta; Comprar pão hoje às 5h", db: db, now: now, calendar: calendar)
        }
        let tooMany = "Criar tarefas: " + Array(repeating: "Comprar pão", count: 13).joined(separator: "; ")
        if case .needsInput = try LocalRouter.route(tooMany, db: db) { check("máximo de 12 etapas", true) }
        else { check("máximo de 12 etapas", false) }
        var restricted = Workspace()
        restricted.preferences.shareMemory = true
        restricted.preferences.disabled = [.readMemory]
        restricted.memories = [Memory(kind: .personal, label: "Café", text: "Sem açúcar", shareable: true)]
        let query = try AIQuery.make(text: "Café", db: restricted, thread: UUID())
        check("revogar leitura bloqueia o contexto", query.memories.isEmpty)
        var forced = query
        forced.memories = restricted.memories
        let body = String(decoding: try GeminiWire.request(forced).body, as: UTF8.self)
        check("segunda verificação na serialização", !body.contains("Sem açúcar"))
        let report = DocumentReview.extract("Reunião geral. Decidimos mudar a data. Enviar uma proposta!\nEnviar uma proposta!")
        check("título extraído", report.heading == "Reunião geral")
        check("decisão literal", report.decisions == ["Decidimos mudar a data"])
        check("elimina tarefas repetidas", report.actions == ["Enviar uma proposta"])
        let empty = DocumentReview.extract("  ")
        check("relatório vazio", empty.preview.isEmpty && empty.words == 0)
        var voice = TurnManager()
        voice.start()
        _ = voice.observe(db: -20, at: 0.1)
        _ = voice.observe(db: -20, at: 0.2)
        voice.hypothesis("Hum...", at: 0.23)
        check("hesitação isolada mantém turno", voice.observe(db: -90, at: 9.0) == .none)
        voice.hypothesis("Hum... agora pode", at: 9.1)
        _ = voice.observe(db: -16, at: 9.1)
        check("após hesitação", voice.observe(db: -91, at: 11.7) == .submit)
        let t = TodoItem(title: "Com data", due: now.addingTimeInterval(-30))
        check("vencimento", t.overdue(now))
        var state = Workspace()
        state.tasks = [t]
        state.tasks[0].completed = now
        check("concluída não fica atrasada", !state.tasks[0].overdue(now) && state.openTasks.isEmpty)
        state.preferences.quietStart = 20
        state.preferences.quietEnd = 9
        check("limite de silêncio", !state.preferences.quiet(at: now, calendar: calendar))
        check("silêncio à noite", state.preferences.quiet(at: now.addingTimeInterval(43200), calendar: calendar))
    }
}
