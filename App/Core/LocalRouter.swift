import Foundation

enum Route: Equatable {
    case plan(String, [PlanAction])
    case say(String)
    case cloud(String, research: Bool)
    case needsInput(String)
}

enum LocalRouter {
    static let suggestions = ["Resuma meu dia", "Quais tarefas estão atrasadas?", "Continue de onde paramos"]
    static let help = """
    Experimente um destes comandos locais:

    • Resuma meu dia
    • Nova tarefa: ligar para Ana
    • Crie as tarefas: comprar vasos; plantar salsa
    • Evento: almoço amanhã às 12h
    • Lembrete: buscar a encomenda hoje às 17h30
    • Avise em 20 minutos
    • Novo projeto: Horta
    • Lembre que café = sem açúcar
    • O que você lembra sobre café?
    • Continue de onde paramos
    • Rotina de manhã

    Para outras perguntas, configure o Gemini nas integrações.
    """

    static func route(_ input: String, db: Workspace, now: Date = Date(),
                      calendar: Calendar = .current) throws -> Route {
        let original = try ContentGuard.clean(input, limit: 6000)
        let phrase = original.spokenWords
        let normalized = original.normalizedPT

        func remainder(_ starts: [String]) -> String? {
            for start in starts {
                if phrase == start { return "" }
                guard phrase.hasPrefix(start + " ") else { continue }
                let count = start.split(separator: " ").count
                // Conserva acentos, pontuação interna e capitalização do conteúdo.
                if let colon = original.firstIndex(of: ":"), original[..<colon].description.spokenWords == start {
                    return String(original[original.index(after: colon)...]).trimmed
                }
                var cursor = original.startIndex
                for _ in 0..<count {
                    while cursor < original.endIndex && !original[cursor].isLetter && !original[cursor].isNumber {
                        cursor = original.index(after: cursor)
                    }
                    while cursor < original.endIndex && (original[cursor].isLetter || original[cursor].isNumber) {
                        cursor = original.index(after: cursor)
                    }
                }
                return String(original[cursor...]).trimmingCharacters(in: CharacterSet(charactersIn: ":,–- "))
            }
            return nil
        }
        if ["oi", "ola", "bom dia", "boa tarde", "boa noite", "oi jarvis", "ola jarvis", "jarvis"].contains(phrase) {
            return .say("Olá! Posso organizar seu dia, criar tarefas ou revisar seu projeto mais recente.")
        }
        if ["ajuda", "o que voce faz", "comandos", "o que voce pode fazer"].contains(phrase) { return .say(help) }
        if ["que horas sao", "horas", "que horas sao agora"].contains(phrase) {
            return .say("Agora são " + LocalDate.time(now, calendar: calendar) + ".")
        }
        if ["que dia e hoje", "data de hoje"].contains(phrase) {
            return .say("Hoje é " + LocalDate.day(now, calendar: calendar) + ".")
        }
        if ["resuma meu dia", "resumir meu dia", "meu dia", "resumir minha agenda", "resuma minha agenda",
            "minha agenda", "agenda de hoje", "o que tenho hoje", "como esta meu dia"].contains(phrase) {
            return .plan("Resumo do dia", [.overview])
        }
        if phrase.contains("tarefa") && phrase.contains("atrasad") && !phrase.hasPrefix("cria") && !phrase.hasPrefix("nova") {
            return .plan("Tarefas atrasadas", [.tasks(overdue: true)])
        }
        if ["minhas tarefas", "listar tarefas", "tarefas", "liste minhas tarefas", "quais as minhas tarefas",
            "o que esta pendente", "quais sao minhas tarefas"].contains(phrase) {
            return .plan("Tarefas pendentes", [.tasks(overdue: false)])
        }
        if ["rotina de manha", "comecar o dia", "iniciar meu dia", "modo viagem", "preparar viagem", "rotina de estudos"].contains(phrase) {
            let routine = Routine.builtins[phrase.contains("viagem") ? 3 : phrase.contains("estudos") ? 2 : 0]
            return .plan(routine.name, routine.operations)
        }
        if let value = remainder(["me avise em", "avise em", "crie um aviso em"]) {
            let date = try Schedule.offset(value, now: now)
            return .plan("Aviso local", [.notification(date)])
        }
        if let value = remainder(["crie um evento", "marque um evento", "agende um evento", "evento"]) {
            guard let slot = try Schedule.datedTitle(value, now: now, calendar: calendar) else {
                return .needsInput("Informe o assunto e a hora. Exemplo: “Evento: treino amanhã às 18h”. A duração sugerida é de uma hora.")
            }
            return .plan("Evento de uma hora", [.event(title: slot.title, start: slot.date, end: slot.date.addingTimeInterval(3600))])
        }
        if let value = remainder(["me lembre de", "lembre me de", "criar lembrete", "crie um lembrete para", "crie um lembrete", "lembrete"]) {
            guard let slot = try Schedule.datedTitle(value, now: now, calendar: calendar) else {
                return .needsInput("Diga o que lembrar, o dia e a hora. Exemplo: “Lembrete: ligar para Ana amanhã às nove”.")
            }
            return .plan("Novo lembrete", [.reminder(title: slot.title, due: slot.date)])
        }
        if phrase.hasPrefix("etapa de "), let colon = original.firstIndex(of: ":") {
            let name = String(original[..<colon]).split(whereSeparator: { $0.isWhitespace }).dropFirst(2).joined(separator: " ")
            guard let project = db.projects.first(where: { $0.name.normalizedPT == name.normalizedPT }) else {
                return .needsInput("Confira o nome do projeto. Exemplo: “Etapa de Horta: comprar terra”.")
            }
            let title = String(original[original.index(after: colon)...]).trimmed
            return .plan("Etapa de " + project.name, [.createTask(title: title, due: nil, project: project.id)])
        }
        if let list = remainder(["crie as tarefas", "criar tarefas", "novas tarefas", "crie tarefas"]) {
            let entries = list.split(whereSeparator: { $0 == ";" || $0.isNewline }).map { String($0).trimmed }
            guard (2...12).contains(entries.count), !entries.contains(where: { $0.isEmpty }) else {
                return .needsInput("Separe de 2 a 12 tarefas com ponto e vírgula. Exemplo: “Crie as tarefas: comprar vasos; plantar salsa”.")
            }
            let actions: [PlanAction] = try entries.map { raw in
                let slot = try Schedule.datedTitle(raw, now: now, calendar: calendar)
                return .createTask(title: try ContentGuard.clean(slot?.title ?? raw), due: slot?.date, project: nil)
            }
            return .plan("Criar \(entries.count) tarefas", actions)
        }
        if let title = remainder(["crie uma tarefa para", "criar uma tarefa", "crie uma tarefa",
                                  "adicionar tarefa", "adicione uma tarefa", "nova tarefa", "criar tarefa", "tarefa"]) {
            guard !title.isEmpty else { return .needsInput("Qual é o título da tarefa? Use “Nova tarefa: título”.") }
            if let slot = try Schedule.datedTitle(title, now: now, calendar: calendar) {
                return .plan("Nova tarefa", [.createTask(title: slot.title, due: slot.date, project: nil)])
            }
            return .plan("Nova tarefa", [.createTask(title: title, due: nil, project: nil)])
        }
        if let name = remainder(["crie um projeto", "novo projeto", "criar projeto", "criar um projeto"]) {
            guard !name.isEmpty else { return .needsInput("Diga o nome após “Novo projeto”.") }
            return .plan("Novo projeto", [.createProject(name: name, goal: "")])
        }
        if let note = remainder(["lembre que", "guarde que", "anote que", "memorize"]) {
            let fields = note.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let text = fields.last.map(String.init)?.trimmed, !text.isEmpty else {
                return .needsInput("Use “Lembre que assunto = informação”.")
            }
            let label = fields.count == 2 ? String(fields[0]).trimmed : text.limited(48)
            return .plan("Nova memória", [.remember(label: label, text: text)])
        }
        if let query = remainder(["o que voce lembra sobre", "o que lembra sobre", "procure na memoria", "memoria sobre"]) {
            if query.isEmpty { return .needsInput("Qual assunto devo buscar na memória local?") }
            return .plan("Buscar na memória", [.recall(query)])
        }
        if let place = remainder(["abrir no mapas", "abrir mapas", "como chegar em", "como chegar a", "rota para"]) {
            if place.isEmpty { return .needsInput("Qual destino devo abrir no Mapas?") }
            return .plan("Ver destino", [.map(place)])
        }
        if ["continue de onde paramos", "onde paramos", "o que falta", "qual foi nossa ultima decisao",
            "qual foi a ultima decisao", "em que etapa esta meu projeto", "o projeto de ontem",
            "como esta meu projeto", "meu projeto"].contains(phrase) || phrase.hasPrefix("como esta o projeto ") {
            var project: Project?
            if phrase.contains("ontem") {
                let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
                project = db.projects.sorted { $0.updated > $1.updated }.first { calendar.isDate($0.updated, inSameDayAs: yesterday) }
                if project == nil { return .say("Nenhum projeto foi alterado ontem.") }
            } else if phrase.hasPrefix("como esta o projeto ") {
                project = db.projects.first { phrase == "como esta o projeto " + $0.name.spokenWords }
                if project == nil { return .say("Não encontrei esse projeto. Confira o nome em Projetos.") }
            }
            return .plan("Retomar projeto", [.project(project?.id)])
        }
        if normalized.hasPrefix("pesquise ") || normalized.hasPrefix("pesquisar ") || normalized.hasPrefix("pesquisa:") {
            return .cloud(original, research: true)
        }
        return .cloud(original, research: db.preferences.mode == .research)
    }
}

/// Migração de conteúdo independente do esquema físico usado pelo SwiftData.
enum WorkspaceCodec {
    private struct Header: Codable { var version: Int }
    private struct Envelope: Codable { var version: Int; var workspace: Workspace }
    private struct Legacy: Codable { var version: Int; var tasks: [String] }

    static func encode(_ workspace: Workspace) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Envelope(version: 2, workspace: workspace))
    }

    static func decode(_ data: Data) throws -> Workspace {
        let decoder = JSONDecoder()
        let version = try decoder.decode(Header.self, from: data).version
        switch version {
        case 0:
            let old = try decoder.decode(Legacy.self, from: data)
            var value = Workspace()
            value.tasks = try old.tasks.map { TodoItem(title: try ContentGuard.clean($0)) }
            return value
        case 1, 2: return try decoder.decode(Envelope.self, from: data).workspace
        default: throw AssistantError.unsupportedVersion
        }
    }
}
