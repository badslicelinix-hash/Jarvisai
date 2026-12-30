import Foundation
#if SWIFT_PACKAGE
@testable import JarvisCore
#elseif os(iOS)
@testable import JARVIS
#endif

/// Os mesmos casos são usados pelo XCTest e pela verificação portátil sem SDK da Apple.
struct CoreChecks {
    var count = 0
    var problems: [String] = []
    var summary: String {
        "\(count - problems.count)/\(count) verificações passaram.\n" + problems.joined(separator: "\n")
    }

    mutating func check(_ name: String, _ condition: @autoclosure () throws -> Bool) {
        count += 1
        do {
            if try !condition() { problems.append(name) }
        } catch { problems.append(name + " (exceção)") }
    }

    mutating func fails(_ name: String, _ expected: AssistantError, _ test: () throws -> Void) {
        count += 1
        do { try test(); problems.append(name + " (sem erro)") }
        catch { if error as? AssistantError != expected { problems.append(name + " (erro inesperado)") } }
    }

    static func run() -> Self {
        var suite = CoreChecks()
        suite.voice()
        do {
            try suite.local()
            try suite.plans()
            try suite.providers()
            try suite.datesAndDocuments()
            try suite.plannerSuite()
            try suite.extensionSuite()
        } catch {
            suite.count += 1
            suite.problems.append("Falha não prevista em teste: " + friendlyError(error))
        }
        return suite
    }

    mutating func voice() {
        var t = TurnManager()
        check("início em repouso", t.phase == .idle)
        check("ignora áudio desligado", t.observe(db: -4, at: 0) == .none)
        t.start()
        check("pico curto", t.observe(db: -20, at: 0.1) == .none)
        check("ruído", t.observe(db: -63, at: 0.12) == .none && !t.hasSpeech)
        _ = t.observe(db: -21, at: 0.16)
        check("fala sustentada", t.observe(db: -20, at: 0.25) == .begin)
        t.hypothesis("Podemos marcar", at: 0.25)
        check("não interrompe em 1 s", t.observe(db: -80, at: 1.25) == .none && t.phase == .userPaused)
        check("não interrompe em 2 s", t.observe(db: -80, at: 2.25) == .none)
        check("retoma", t.observe(db: -18, at: 2.28) == .none && t.resumedPauses == 1)
        t.hypothesis("Podemos marcar, deixa eu pensar…", at: 2.30)
        check("pausa estendida", t.observe(db: -78, at: 6.5) == .none)
        for word in ["é", "hum...", "ahn", "então", "como é que fala", "deixa eu pensar", "Queria saber se é", "amanhã ou"] {
            check("hesitação \(word)", TurnManager.seemsIncomplete(word))
        }
        check("frase completa", !TurnManager.seemsIncomplete("Amanhã às nove."))
        _ = t.observe(db: -15, at: 6.52)
        t.hypothesis("Podemos marcar amanhã às nove.", at: 6.6)
        check("encerra depois da fala", t.observe(db: -90, at: 9.2) == .submit && t.phase == .processing)
        check("envio único", t.submit() == .none && t.submitted == 1)
        t.willSpeak()
        check("fala em andamento", t.phase == .speaking)
        check("ruído não corta a resposta", t.observe(db: -10, at: 10) == .none)
        check("interrupção", t.observe(db: -10, at: 10.18) == .interrupt)
        t.replyFinished()
        check("resposta tardia ignorada", t.phase == .interrupted && t.interruptions == 1)
        t.stop()
        check("libera dados", !t.hasSpeech && t.partial.isEmpty && t.phase == .idle)
        t = TurnManager(timing: .init(silence: -1, thresholdDB: .infinity, manual: true))
        t.start()
        _ = t.observe(db: -30, at: 0)
        _ = t.observe(db: -30, at: 0.1)
        check("modo manual", t.observe(db: -80, at: 30) == .none && t.submit() == .submit)
        check("limites de configuração", t.timing.silence > 2 && t.timing.thresholdDB == -40)
        check("PCM vazio", PCMLevel.decibels(Data()) < -100)
        check("PCM metade da escala", abs(PCMLevel.decibels(Data([0,64,0,192])) + 6.0206) < 0.001)
    }

    mutating func local() throws {
        var db = Workspace()
        check("acentos", "AÇÃO  útil".normalizedPT == "acao util")
        check("comando de tarefa", try LocalRouter.route("Nova tarefa: Rever ação!", db: db) ==
                .plan("Nova tarefa", [.createTask(title: "Rever ação!", due: nil, project: nil)]))
        check("consulta por atraso", try LocalRouter.route("Quais tarefas estão atrasadas?", db: db) ==
                .plan("Tarefas atrasadas", [.tasks(overdue: true)]))
        check("pesquisa explícita", try LocalRouter.route("Pesquise sobre café", db: db) == .cloud("Pesquise sobre café", research: true))
        fails("não registra senha", .secret) { _ = try LocalRouter.route("Minha senha é exemplo", db: db) }
        let memo = Memory(kind: .personal, label: "Café", text: "Sem açúcar")
        try db.saveMemory(memo)
        check("busca com acento", db.matching("cafe").first == memo)
        check("local por padrão", db.matching("café", external: true).isEmpty)
        fails("nota ambígua", .conflict) { try db.saveMemory(Memory(kind: .personal, label: "Cafe", text: "Com açúcar")) }
        db.preferences.categories.remove(.personal)
        check("categoria oculta", db.matching("cafe").isEmpty)
        fails("categoria negada", .disabled) { try db.saveMemory(memo) }
        db.preferences.categories.remove(.conversation)
        db.append(Message(thread: UUID(), speaker: .person, text: "teste"))
        check("não acumula histórico", db.messages.isEmpty)
        check("persistência", try WorkspaceCodec.decode(WorkspaceCodec.encode(db)) == db)
        let legacy = Data(#"{"version":0,"tasks":["Teste"]}"#.utf8)
        check("migração", try WorkspaceCodec.decode(legacy).tasks.first?.title == "Teste")
        fails("não apaga base futura", .unsupportedVersion) {
            _ = try WorkspaceCodec.decode(Data(#"{"version":9}"#.utf8))
        }
    }

    mutating func plans() throws {
        var db = Workspace()
        let task = PlanAction.createTask(title: "Validar", due: nil, project: nil)
        var run = try Run(title: "Teste", operations: [task, .overview])
        let id = run.steps[0].id
        check("plano composto pede revisão", try TaskOrchestrator.prepare(&run, preferences: db.preferences, privateMode: false) == .review)
        fails("rejeita outra autorização", .stale) {
            _ = try TaskOrchestrator.prepare(&run, preferences: db.preferences, privateMode: false, approvedStep: UUID())
        }
        check("inicia revisão aceita", try TaskOrchestrator.prepare(&run, preferences: db.preferences, privateMode: false, approvedStep: id) == .local(id))
        let value = try TaskOrchestrator.applyLocal(run.steps[0], to: &db)
        _ = try TaskOrchestrator.applyLocal(run.steps[0], to: &db)
        check("sem duplicação", db.tasks.count == 1)
        try TaskOrchestrator.finish(&run, stepID: id, result: value)
        check("avanço", run.status == .ready && run.progress == 0.5 && run.current?.predecessor == id)
        try TaskOrchestrator.pause(&run)
        db.runs = [run]
        let resumed = try WorkspaceCodec.decode(WorkspaceCodec.encode(db))
        check("checkpoint", resumed.runs == [run] && resumed.runs[0].status == .paused)
        try TaskOrchestrator.cancel(&run)
        fails("cancelada", .invalidState) { _ = try TaskOrchestrator.prepare(&run, preferences: db.preferences, privateMode: false) }
        db.preferences.autonomy = .advanced
        db.preferences.approved.insert(.events)
        check("confirmação externa obrigatória", Policy.decision(.events, preferences: db.preferences, privateMode: false) == .ask)
        check("sessão privada", Policy.decision(.events, preferences: db.preferences, privateMode: true) == .deny)
        fails("limites do agente", .disabled) { _ = try Run(title: "Teste", operations: [.map("Recife")], agent: .routines) }
        var external = try Run(title: "Destino", operations: [.map("Recife")])
        let xid = external.steps[0].id
        _ = try TaskOrchestrator.prepare(&external, preferences: db.preferences, privateMode: false)
        _ = try TaskOrchestrator.prepare(&external, preferences: db.preferences, privateMode: false, approvedStep: xid)
        TaskOrchestrator.recover(&external)
        check("interrupção em serviço externo", external.current?.uncertain == true && external.status == .paused)
        fails("não reenvia efeito incerto", .uncertain) {
            _ = try TaskOrchestrator.prepare(&external, preferences: db.preferences, privateMode: false)
        }
        var blocked = try Run(title: "Tarefa", operations: [task])
        db.preferences.disabled.insert(.createTask)
        check("revogação prevalece", try TaskOrchestrator.prepare(&blocked, preferences: db.preferences, privateMode: false) == .denied)
    }
}
