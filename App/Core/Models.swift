import Foundation

enum Mode: String, Codable, CaseIterable, Identifiable {
    case casual = "Casual", work = "Trabalho", research = "Pesquisa", development = "Desenvolvimento"
    case urgent = "Urgência", travel = "Viagem"
    var id: String { rawValue }
    var instruction: String {
        switch self {
        case .casual: return "Converse de forma simples e acolhedora."
        case .work: return "Seja profissional. Destaque decisões e próximos passos."
        case .research: return "Diferencie evidências, estimativas e opiniões. Explicite datas, fontes e lacunas."
        case .development: return "Explique as decisões técnicas e inclua uma forma de testar."
        case .urgent: return "Priorize a medida imediata em poucas palavras. Seja claro sobre riscos."
        case .travel: return "Organize roteiro, horários, margem de deslocamento e documentos. Não faça reservas."
        }
    }
}

enum MemoryKind: String, Codable, CaseIterable, Identifiable {
    case personal = "Pessoal", knowledge = "Conhecimento", conversation = "Conversas"
    case operations = "Atividade", projects = "Projetos"
    var id: String { rawValue }
    var explanation: String {
        switch self {
        case .personal: return "Preferências e fatos salvos por você."
        case .knowledge: return "Notas, resumos, fontes e referências."
        case .conversation: return "Histórico e contexto das mensagens."
        case .operations: return "Metadados de ações, sem conteúdo ou áudio."
        case .projects: return "Registro automático de mudanças nos projetos."
        }
    }
}

enum Autonomy: Int, CaseIterable, Codable, Identifiable {
    case assisted = 1, controlled = 2, advanced = 3
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .assisted: return "Assistida"
        case .controlled: return "Controlada"
        case .advanced: return "Avançada"
        }
    }
    var detail: String {
        switch self {
        case .assisted: return "Revise cada etapa, inclusive leituras."
        case .controlled: return "Execute etapas locais autorizadas e revise cada plano composto."
        case .advanced: return "Encadeie passos locais autorizados. Ações externas continuam exigindo revisão."
        }
    }
}

struct Preferences: Codable, Equatable {
    var name = "JARVIS"
    var mode: Mode = .casual
    var autonomy: Autonomy = .controlled
    var categories: Set<MemoryKind> = Set(MemoryKind.allCases)
    var approved: Set<Tool> = [.overview, .readTasks, .readProjects, .createTask, .createProject, .appearance]
    var disabled: Set<Tool> = []
    var model = "gemini-3.8-flash"
    var liveModel = "gemini-live-1"
    var voice = "Kore"
    var useGemini = false
    var useLive = false
    var shareHistory = false
    var shareMemory = false
    var wait = 2.5
    var threshold = -40.0
    var manualTurn = false
    var speechRate = 0.48
    var reduceMotion = false
    var proactive = true
    var quietStart = 22
    var quietEnd = 7
    var formal = false
    var humor = false
    var verbose = false

    var timing: TurnManager.Timing { .init(silence: wait, thresholdDB: threshold, manual: manualTurn) }
    func quiet(at date: Date, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        if quietStart == quietEnd { return false }
        if quietStart < quietEnd { return hour >= quietStart && hour < quietEnd }
        return hour >= quietStart || hour < quietEnd
    }
}

struct TodoItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var due: Date?
    var priority = false
    var projectID: UUID?
    var created = Date()
    var completed: Date?
    var spec: TaskSpec?
    var done: Bool { completed != nil }
    func overdue(_ now: Date) -> Bool { !done && (due.map { $0 < now } ?? false) }

    static func before(_ a: Self, _ b: Self) -> Bool {
        if a.done != b.done { return !a.done }
        if a.priority != b.priority { return a.priority }
        if a.due != b.due { return (a.due ?? .distantFuture) < (b.due ?? .distantFuture) }
        return a.created < b.created
    }
}

enum ProjectStatus: String, CaseIterable, Codable, Identifiable {
    case active = "Em andamento", paused = "Em pausa", done = "Concluído"
    case idea = "Ideia", planned = "Planejado", archived = "Arquivado"
    var id: String { rawValue }
}

struct ProjectLog: Identifiable, Codable, Equatable {
    var id = UUID()
    var time = Date()
    var text: String
    var decision = false
}

struct Project: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var goal: String
    var status: ProjectStatus = .active
    var updated = Date()
    var log: [ProjectLog] = []
    var references: [String] = []
    var technical: ProjectSpec?
    var cycles: [Challenge]?
}

struct Source: Identifiable, Codable, Equatable {
    var title: String
    var link: String
    var id: String { link }
    var safeURL: URL? {
        guard let value = URLComponents(string: link),
              value.scheme?.lowercased() == "https", let host = value.host, !host.isEmpty,
              value.user == nil, value.password == nil else { return nil }
        return value.url
    }
}

struct Memory: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: MemoryKind
    var label: String
    var text: String
    var time = Date()
    var sources: [Source] = []
    // Só entradas assinaladas individualmente poderão compor o contexto remoto.
    var shareable = false
}

enum Speaker: String, Codable { case person, assistant }
enum Origin: String, Codable {
    case local = "Local", gemini = "Gemini", live = "Gemini Live", research = "Pesquisa", device = "iPhone"
}

struct Message: Identifiable, Codable, Equatable {
    var id = UUID()
    var thread: UUID
    var speaker: Speaker
    var text: String
    var origin: Origin = .local
    var time = Date()
    var sources: [Source] = []
    /// Partes de arquivos, falhas e conversas locais são excluídas de reenvios automáticos.
    var remoteContext = false
    var searchSuggestions: String?
}

struct Conversation: Identifiable, Equatable {
    var id: UUID
    var title: String
    var last: Date
}

enum Outcome: String, Codable { case ok = "Concluída", failed = "Falhou", cancelled = "Cancelada", pending = "Pendente" }
enum Disclosure: String, Codable {
    case none = "Somente no aparelho"
    case prompt = "Texto para o Google"
    case context = "Texto e contexto autorizado para o Google"
    case document = "Arquivo ou trecho para o Google"
    case audio = "Áudio para o Gemini Live"
    case calendar = "Assunto e horário para Calendário"
    case reminder = "Tarefa para Lembretes"
    case notification = "Horário para notificações locais"
    case location = "Destino para Mapas"
    case search = "Consulta para a Pesquisa Google"
    case validation = "Teste de acesso ao Gemini"
    case light = "Ajuste das luzes selecionadas no Home Assistant"
    case spotify = "Ação manual enviada ao Spotify"
    case publicQuery = "Termos de pesquisa para Wikipédia e Crossref"
}

struct Trace: Identifiable, Codable, Equatable {
    var id = UUID()
    var time = Date()
    var tool: Tool
    var result: Outcome
    var approved: Bool
    var disclosure: Disclosure = .none
    var runID: UUID?
}

struct Workspace: Codable, Equatable {
    var personalSpace: PersonalSpace?
    var preferences = Preferences()
    var tasks: [TodoItem] = []
    var projects: [Project] = []
    var memories: [Memory] = []
    var messages: [Message] = []
    var traces: [Trace] = []
    var runs: [Run] = []
    var routines: [Routine] = []
    var openTasks: [TodoItem] { tasks.filter { !$0.done }.sorted(by: TodoItem.before) }

    var conversations: [Conversation] {
        var seen: Set<UUID> = []
        var titles: [UUID: String] = [:]
        for msg in messages where titles[msg.thread] == nil { titles[msg.thread] = msg.text.limited(55) }
        return messages.reversed().compactMap { msg in
            guard seen.insert(msg.thread).inserted else { return nil }
            return Conversation(id: msg.thread, title: titles[msg.thread] ?? "Conversa", last: msg.time)
        }
    }

    mutating func record(_ trace: Trace) {
        guard preferences.categories.contains(.operations) else { return }
        traces.insert(trace, at: 0)
        if traces.count > 200 { traces.removeLast(traces.count - 200) }
    }

    mutating func append(_ message: Message) {
        guard preferences.categories.contains(.conversation), !ContentGuard.privateText(message.text),
              message.origin != .research, message.searchSuggestions == nil else { return }
        messages.append(message)
        if messages.count > 400 { messages.removeFirst(messages.count - 400) }
    }

    mutating func noteProject(_ id: UUID?, _ text: String, decision: Bool = false, now: Date = Date()) {
        guard let id, let p = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[p].updated = now
        if decision || preferences.categories.contains(.projects) {
            projects[p].log.insert(ProjectLog(time: now, text: text, decision: decision), at: 0)
        }
    }

    func projectTasks(_ id: UUID) -> [TodoItem] {
        tasks.filter { $0.projectID == id }.sorted(by: TodoItem.before)
    }

    func taskSummary(now: Date = Date(), onlyOverdue: Bool = false) -> String {
        let list = openTasks.filter { !onlyOverdue || $0.overdue(now) }
        if list.isEmpty { return onlyOverdue ? "Nenhuma tarefa atrasada." : "Nenhuma tarefa pendente." }
        let lines = list.prefix(8).map { t in
            let when = t.due.map { " · " + LocalDate.label($0) } ?? ""
            return "• " + t.title + when + (t.overdue(now) ? " · atrasada" : "")
        }
        let heading = onlyOverdue ? "Atrasadas" : "Pendentes"
        return "\(heading) (\(list.count))\n" + lines.joined(separator: "\n")
    }

    func projectSummary(_ id: UUID? = nil) -> String {
        let sorted = projects.sorted { $0.updated > $1.updated }
        guard let project = sorted.first(where: { id == nil || $0.id == id }) else {
            return "Nenhum projeto encontrado."
        }
        let list = projectTasks(project.id)
        let next = list.first(where: { !$0.done }).map { "Próxima ação: " + $0.title } ??
            (list.isEmpty ? "Defina a primeira etapa." : "Todas as etapas foram concluídas.")
        let decision = project.log.first(where: { $0.decision }).map { "\nÚltima decisão: " + $0.text } ?? ""
        return "\(project.name) · \(project.status.rawValue)\n\(list.filter(\.done).count) de \(list.count) etapas concluídas.\n\(next)" + decision
    }

    func overview(now: Date = Date(), calendar: Calendar = .current) -> String {
        let list = openTasks
        let today = list.filter { item in item.due.map { calendar.isDate($0, inSameDayAs: now) } ?? false }
        let overdue = list.filter { $0.overdue(now) }
        let title = "Hoje, \(LocalDate.day(now))\nTarefas para hoje: \(today.count). Em atraso: \(overdue.count)."
        let suggestion = (overdue.first ?? today.first ?? list.first).map { "\nSugestão: " + $0.title } ?? ""
        return title + suggestion + "\nProjetos ativos: \(projects.filter { $0.status == .active }.count)."
    }

    func matching(_ query: String, external: Bool = false) -> [Memory] {
        let tokens: [Substring] = query.spokenWords.split(separator: " ")
        let terms = Set<Substring>(tokens.filter { $0.count >= 3 })
        var ranked: [(Memory, Int)] = memories.compactMap { item -> (Memory, Int)? in
            guard preferences.categories.contains(item.kind), !external || item.shareable else { return nil }
            let corpus = Set<Substring>((item.label + " " + item.text).spokenWords.split(separator: " "))
            let score = terms.intersection(corpus).count
            return score > 0 ? (item, score) : nil
        }
        ranked.sort { a, b in
            if a.1 == b.1 { return a.0.time > b.0.time }
            return a.1 > b.1
        }
        return ranked.map { $0.0 }
    }

    mutating func saveMemory(_ item: Memory, replacing id: UUID? = nil) throws {
        guard [.knowledge, .personal].contains(item.kind), preferences.categories.contains(item.kind) else {
            throw AssistantError.disabled
        }
        var value = item
        value.label = try ContentGuard.clean(value.label, limit: 120)
        value.text = try ContentGuard.clean(value.text, limit: 16_000)
        guard !memories.contains(where: { $0.id != id && $0.kind == value.kind && $0.label.spokenWords == value.label.spokenWords }) else {
            throw AssistantError.conflict
        }
        if let id {
            guard let i = memories.firstIndex(where: { $0.id == id }) else { throw AssistantError.missing }
            value.id = id
            memories[i] = value
        } else {
            memories.insert(value, at: 0)
        }
    }
}
