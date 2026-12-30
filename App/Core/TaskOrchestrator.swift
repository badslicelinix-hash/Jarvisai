import Foundation

enum RunStatus: String, Codable, CaseIterable {
    case draft, awaitingApproval = "awaiting_approval", ready, running, paused, completed, failed, cancelled

    var label: String {
        switch self {
        case .draft: return "Rascunho"
        case .awaitingApproval: return "Requer confirmação"
        case .ready: return "Pronta"
        case .running: return "Executando"
        case .paused: return "Em pausa"
        case .completed: return "Concluída"
        case .failed: return "Falha"
        case .cancelled: return "Cancelada"
        }
    }

    var terminal: Bool { self == .completed || self == .cancelled }
}

struct Step: Identifiable, Codable, Equatable {
    var id = UUID()
    let operation: PlanAction
    let predecessor: UUID?
    var attempts = 0
    var approved = false
    var result: String?
    var failure: String?
    var uncertain = false
}

struct Routine: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var operations: [PlanAction]
    var examples: [String]?
    var reviewEveryTime: Bool?
    var enabled: Bool?

    static let builtins = [
        Routine(name: "Começar o dia", operations: [.overview, .tasks(overdue: false), .project(nil)]),
        Routine(name: "Revisar pendências", operations: [.tasks(overdue: true), .project(nil)]),
        Routine(name: "Sessão de estudo", operations: [
            .tasks(overdue: false), .createTask(title: "Revisar as anotações", due: nil, project: nil),
            .createTask(title: "Praticar com exercícios", due: nil, project: nil)
        ]),
        Routine(name: "Preparar viagem", operations: [
            .createTask(title: "Separar documentos da viagem", due: nil, project: nil),
            .createTask(title: "Conferir reservas e horários", due: nil, project: nil),
            .createTask(title: "Revisar bagagem e transporte", due: nil, project: nil)
        ])
    ]
}

struct Run: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    let created: Date
    let agent: Agent?
    var steps: [Step]
    var status: RunStatus = .draft
    var reviewed = false
    var thread: UUID?
    var cursor: Int { steps.firstIndex { $0.result == nil } ?? steps.count }
    var current: Step? { cursor < steps.count ? steps[cursor] : nil }
    var progress: Double { Double(cursor) / Double(max(1, steps.count)) }

    init(title: String, operations: [PlanAction], thread: UUID? = nil, agent: Agent? = nil,
         now: Date = Date()) throws {
        guard (1...12).contains(operations.count) else { throw AssistantError.invalidState }
        self.id = UUID()
        self.title = try ContentGuard.clean(title, limit: 120)
        self.created = now
        self.thread = thread
        self.agent = agent
        self.steps = []
        for op in operations {
            try op.validate(now: now)
            if let agent, !agent.capabilities.contains(op.tool) { throw AssistantError.disabled }
            let previous = steps.last?.id
            steps.append(Step(operation: op, predecessor: previous))
        }
    }
}

/// Nenhuma intenção textual, resposta de IA ou transcrição equivale a uma autorização.
/// O chamador persiste o checkpoint .running antes de chamar um serviço externo.
enum TaskOrchestrator {
    enum Next: Equatable {
        case review, local(UUID), device(UUID, PlanAction), finished, denied
    }

    static func prepare(_ run: inout Run, preferences p: Preferences,
                        privateMode: Bool, approvedStep: UUID? = nil) throws -> Next {
        guard !run.status.terminal, run.status != .running, let step = run.current else {
            throw AssistantError.invalidState
        }
        if let predecessor = step.predecessor,
           !run.steps.contains(where: { $0.id == predecessor && $0.result != nil }) { throw AssistantError.stale }
        guard !step.uncertain else { throw AssistantError.uncertain }
        if let approvedStep, approvedStep != step.id || run.status != .awaitingApproval {
            throw AssistantError.stale
        }
        let i = run.cursor
        let decision = Policy.decision(step.operation.tool, agent: run.agent, preferences: p,
                                       privateMode: privateMode, compound: run.steps.count > 1, reviewed: run.reviewed)
        if decision == .deny {
            run.status = .failed
            run.steps[i].failure = AssistantError.disabled.message
            return .denied
        }
        if decision == .ask && approvedStep == nil {
            run.status = .awaitingApproval
            return .review
        }
        if approvedStep != nil { run.reviewed = true }
        run.status = .running
        run.steps[i].attempts += 1
        run.steps[i].approved = approvedStep != nil
        run.steps[i].failure = nil
        if step.operation.requiresDevice { return .device(step.id, step.operation) }
        return .local(step.id)
    }

    static func applyLocal(_ step: Step, to db: inout Workspace, now: Date = Date()) throws -> String {
        let op = step.operation
        try op.validate(now: now)
        switch op {
        case .overview: return db.overview(now: now)
        case .tasks(let overdue): return db.taskSummary(now: now, onlyOverdue: overdue)
        case .project(let id): return db.projectSummary(id)
        case .createTask(let title, let due, let project):
            guard project == nil || db.projects.contains(where: { $0.id == project }) else { throw AssistantError.missing }
            if !db.tasks.contains(where: { $0.id == step.id }) {
                let task = TodoItem(id: step.id, title: title.trimmed, due: due, projectID: project, created: now)
                db.tasks.append(task)
                db.noteProject(project, "Etapa criada: " + task.title, now: now)
            }
            guard db.tasks.contains(where: { $0.id == step.id && $0.title == title.trimmed }) else {
                throw AssistantError.storage
            }
            return "Tarefa criada: \(title.trimmed)."
        case .createProject(let name, let goal):
            if !db.projects.contains(where: { $0.id == step.id }) {
                guard !db.projects.contains(where: { $0.name.normalizedPT == name.normalizedPT }) else {
                    throw AssistantError.conflict
                }
                db.projects.append(Project(id: step.id, name: name.trimmed, goal: goal.trimmed, updated: now))
                db.noteProject(step.id, "Projeto criado", now: now)
            }
            guard db.projects.contains(where: { $0.id == step.id && $0.name == name.trimmed }) else {
                throw AssistantError.storage
            }
            return "Projeto criado: \(name.trimmed)."
        case .remember(let label, let text):
            if !db.memories.contains(where: { $0.id == step.id }) {
                try db.saveMemory(Memory(id: step.id, kind: .personal, label: label, text: text, time: now))
            }
            guard db.memories.contains(where: { $0.id == step.id }) else { throw AssistantError.storage }
            return "Memória salva: \(label)."
        case .recall(let query):
            let list = db.matching(query)
            if list.isEmpty { return "Não encontrei uma memória autorizada sobre esse assunto." }
            return list.prefix(3).map { $0.label + " · " + $0.text.limited(600) }.joined(separator: "\n")
        default: throw AssistantError.invalidState
        }
    }

    static func finish(_ run: inout Run, stepID: UUID, result: String) throws {
        guard run.status == .running, run.current?.id == stepID, !result.trimmed.isEmpty else {
            throw AssistantError.stale
        }
        let i = run.cursor
        run.steps[i].result = result
        run.status = run.cursor == run.steps.count ? .completed : .ready
    }

    static func fail(_ run: inout Run, stepID: UUID, reason: AssistantError) throws {
        guard run.status == .running, run.current?.id == stepID else { throw AssistantError.stale }
        let i = run.cursor
        run.steps[i].failure = reason.message
        run.steps[i].uncertain = reason == .uncertain
        run.status = .failed
    }

    static func pause(_ run: inout Run) throws {
        guard !run.status.terminal, run.status != .running else { throw AssistantError.invalidState }
        run.status = .paused
        run.reviewed = false
    }

    static func cancel(_ run: inout Run) throws {
        guard !run.status.terminal, run.status != .running else { throw AssistantError.invalidState }
        run.status = .cancelled
    }

    /// Uma escrita externa incompleta exige conferência manual e não é reenviada.
    static func recover(_ run: inout Run) {
        if run.status == .running, let active = run.current {
            let i = run.cursor
            run.steps[i].uncertain = active.operation.requiresDevice
            run.steps[i].failure = (active.operation.requiresDevice ? AssistantError.uncertain : .interrupted).message
        }
        if [.ready, .running, .draft].contains(run.status) { run.status = .paused }
        run.reviewed = false
    }
}
