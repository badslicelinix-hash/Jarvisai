import Foundation

enum ProjectKind: String, CaseIterable, Codable {
    case app = "Aplicativo", game = "Jogo", website = "Site", service = "Serviço", other = "Outro"
}

struct ProjectSpec: Equatable, Codable {
    var kind: ProjectKind = .app
    var stack = ""
    var level = "Iniciante"
    var hours = 4
    var summary = ""
    var start = Date()
    var due: Date?
    var repository = ""
    func validate() throws {
        guard (0...80).contains(hours), due == nil || (due ?? start) >= start else { throw AssistantError.invalidValue }
        if !repository.trimmed.isEmpty && Source(title: "", link: repository.trimmed).safeURL == nil { throw AssistantError.invalidValue }
        for txt in [stack, summary, repository] where !txt.trimmed.isEmpty { _ = try ContentGuard.clean(txt, limit: 800) }
    }
}

struct TaskSpec: Equatable, Codable {
    var milestone = ""
    var criterion = ""
    var minutes = 45
    var dependsOn: UUID?
    var notes = ""
    var evidence = ""
    var week = 1
}

enum ChallengeResult: String, CaseIterable, Codable {
    case open = "Não iniciado", partial = "Parcial", difficult = "Com dificuldade", done = "Concluído", easy = "Com facilidade", rejected = "Recusado"
    var resolved: Bool { self == .done || self == .easy }
}

struct Challenge: Identifiable, Codable, Equatable {
    var id = UUID()
    var task: UUID
    var title: String
    var test: String
    var minutes: Int
    var reason: String
    var accepted: Date
    var result: ChallengeResult = .open
    var evidence = ""
    var reviewed: Date?
}

enum DevelopmentPlanner {
    /// Uma sequência mínima verificável, diferente para cada entrega técnica.
    static func breakdown(_ project: Project) -> [TodoItem] {
        let spec = project.technical ?? ProjectSpec()
        let primary: (String, String)
        switch spec.kind {
        case .game: primary = ("Implementar controle e colisões", "Testar movimento livre, colisão frontal e colisão lateral.")
        case .website: primary = ("Montar a página principal", "Comparar o conteúdo em 320, 768 e 1280 pontos sem rolagem horizontal.")
        case .app: primary = ("Construir o fluxo principal", "Salvar um item e relê-lo após fechar e reabrir a tela.")
        case .service: primary = ("Implementar o primeiro endpoint", "Testar entrada válida, inválida e recurso ausente com respostas distintas.")
        case .other: primary = ("Construir a primeira entrega de " + project.name, "Reproduzir o objetivo com entrada e resultado de referência.")
        }
        let pieces = [("Fundação", "Preparar " + project.name, "Rodar o projeto limpo e registrar no README os comandos de execução."),
                      ("Protótipo", primary.0, primary.1),
                      ("Validação", "Cobrir falhas do fluxo principal", "Registrar uma falha reproduzível e um teste de regressão que passe."),
                      ("Entrega", "Preparar versão demonstrável", "Validar uma instalação limpa e documentar o que ainda falta.")]
        var result: [TodoItem] = []
        for (i, part) in pieces.enumerated() {
            let spec = TaskSpec(milestone: part.0, criterion: part.2, minutes: i == 1 ? 90 : 45,
                                dependsOn: result.last?.id, notes: project.goal.limited(500), week: i + 1)
            result.append(TodoItem(title: part.1, priority: i == 0, projectID: project.id, spec: spec))
        }
        return result
    }

    static func challenge(project: Project, tasks: [TodoItem], now: Date = Date()) throws -> Challenge {
        let config = project.technical ?? ProjectSpec()
        guard config.hours > 0 else { throw AssistantError.noTime }
        guard ![.paused, .archived, .done].contains(project.status), project.cycles?.first?.result != .open else {
            throw AssistantError.invalidState
        }
        let owned = tasks.filter { $0.projectID == project.id }.sorted(by: TodoItem.before)
        guard let task = owned.first(where: { !$0.done && ready($0, in: owned) }) else {
            throw owned.contains(where: { !$0.done }) ? AssistantError.prerequisites : AssistantError.missing
        }
        let spec = task.spec ?? TaskSpec()
        var minutes = min(spec.minutes, config.level == "Iniciante" ? 45 : 90)
        var title = task.title
        var test = spec.criterion.isEmpty ? "Demonstrar a etapa “\(task.title)” com um exemplo reproduzível e uma evidência." : spec.criterion
        var reason = "Primeira etapa liberada pelas dependências. Há \(config.hours) h disponíveis por semana."
        switch project.cycles?.first?.result {
        case .partial, .difficult:
            minutes = max(15, minutes / 2)
            title = "Isolar uma parte de " + title
            test = "Reproduzir o bloqueio e comprovar uma correção pequena. Referência da etapa · " + test
            reason = "A revisão anterior indicou dificuldade. O objetivo foi reduzido para uma entrega menor."
        case .easy:
            minutes += min(15, minutes / 4)
            test += " Acrescentar um teste de limite."
            reason = "A última etapa foi fácil. A proposta inclui um teste de limite adicional."
        default: break
        }
        minutes = min(minutes, config.hours * 60)
        return Challenge(task: task.id, title: title, test: test, minutes: minutes, reason: reason, accepted: now)
    }

    static func ready(_ task: TodoItem, in tasks: [TodoItem]) -> Bool {
        guard let dep = task.spec?.dependsOn else { return true }
        return tasks.contains { $0.id == dep && $0.projectID == task.projectID && $0.done }
    }

    static func validateChain(_ task: TodoItem, tasks: [TodoItem]) throws {
        var seen: Set<UUID> = [task.id]
        var cursor = task.spec?.dependsOn
        while let dependency = cursor {
            guard seen.insert(dependency).inserted, task.projectID != nil,
                  let found = tasks.first(where: { $0.id == dependency && $0.projectID == task.projectID }) else {
                throw AssistantError.prerequisites
            }
            cursor = found.spec?.dependsOn
        }
        if task.done && !ready(task, in: tasks) { throw AssistantError.prerequisites }
        if let spec = task.spec {
            guard (5...10080).contains(spec.minutes), (1...520).contains(spec.week) else { throw AssistantError.invalidValue }
            for value in [spec.milestone, spec.criterion, spec.notes, spec.evidence] where !value.trimmed.isEmpty {
                _ = try ContentGuard.clean(value, limit: 1000)
            }
        }
    }
}

extension Workspace {
    mutating func addChallenge(_ proposal: Challenge, to project: UUID, approve: Bool) throws {
        guard let i = projects.firstIndex(where: { $0.id == project }),
              let item = tasks.first(where: { $0.id == proposal.task && $0.projectID == project && !$0.done }),
              DevelopmentPlanner.ready(item, in: tasks), projects[i].cycles?.first?.result != .open,
              projects[i].cycles?.contains(where: { $0.id == proposal.id }) != true else { throw AssistantError.stale }
        var cycle = proposal
        let hours = projects[i].technical?.hours ?? 4
        guard (5...max(5, hours * 60)).contains(cycle.minutes), hours > 0 else { throw AssistantError.noTime }
        cycle.title = try ContentGuard.clean(cycle.title, limit: 400)
        cycle.test = try ContentGuard.clean(cycle.test, limit: 1500)
        cycle.result = approve ? .open : .rejected
        if !approve { cycle.reviewed = Date() }
        projects[i].cycles = [cycle] + (projects[i].cycles ?? [])
        noteProject(project, approve ? "Desafio aprovado · " + cycle.title : "Proposta recusada")
    }

    mutating func reviewChallenge(_ id: UUID, project: UUID, result: ChallengeResult, evidence: String) throws {
        guard let i = projects.firstIndex(where: { $0.id == project }), var item = projects[i].cycles?.first,
              item.id == id && item.result == .open, result != .open else { throw AssistantError.stale }
        item.evidence = try ContentGuard.clean(evidence, limit: 1000)
        item.reviewed = Date()
        item.result = result
        projects[i].cycles?[0] = item
        // Concluir um desafio mais curto não equivale a concluir automaticamente todo o marco.
        noteProject(project, "Desafio · " + result.rawValue + " · " + item.title)
    }
}
