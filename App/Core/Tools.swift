import Foundation

enum Agent: String, CaseIterable, Identifiable, Codable {
    case organization = "Organização", projects = "Projetos", knowledge = "Memória"
    case research = "Pesquisa", vision = "Visão", conversation = "Conversa", travel = "Viagem"
    case routines = "Rotinas", development = "Desenvolvimento", documents = "Documentos"
    case planning = "Planejamento", wellness = "Treino", home = "Casa", finance = "Finanças"
    var id: String { rawValue }
    var capabilities: [Tool] {
        switch self {
        case .organization: return [.overview, .readTasks, .createTask, .events, .reminders, .notify]
        case .projects: return [.readProjects, .createProject, .createTask]
        case .knowledge: return [.storeMemory, .readMemory]
        case .research: return [.research]
        case .vision: return [.ocr, .analyzeFile]
        case .conversation: return [.gemini, .localVoice, .geminiLive]
        case .travel: return [.maps, .readTasks, .createTask, .events]
        case .routines: return [.readTasks, .readProjects, .overview, .createTask, .createProject, .storeMemory, .notify]
        case .development: return [.gemini]
        case .documents: return [.ocr, .analyzeFile]
        case .planning: return [.planner, .readTasks, .readProjects]
        case .wellness: return [.fitness, .planner]
        case .home: return [.lights]
        case .finance: return [.finance]
        }
    }
}

enum Tool: String, CaseIterable, Codable, Identifiable {
    case overview, readTasks, readProjects, createTask, createProject, storeMemory, readMemory
    case events, reminders, maps, notify, gemini, geminiLive, ocr, analyzeFile, research, localVoice, checkKey
    case planner, fitness, finance, lights, location, appearance, spotify, profile
    var id: String { rawValue }
    static var available: [Tool] {
        #if JARVIS_NO_SPOTIFY
        return allCases.filter { $0 != .spotify }
        #else
        return allCases
        #endif
    }
    var descriptor: Skill {
        switch self {
        case .overview: return Skill("Resumo do dia", "Data", "Contagem de pendências e projetos", "Ler a base local")
        case .readTasks: return Skill("Consultar tarefas", "Filtro de atraso", "Lista local ordenada", "Comparar prazos")
        case .readProjects: return Skill("Revisar projeto", "Projeto opcional", "Progresso e última decisão", "Ler o registro local")
        case .createTask: return Skill("Criar tarefa", "Título e prazo opcional", "Tarefa no app", "Conferir o identificador", reversible: true)
        case .createProject: return Skill("Criar projeto", "Nome e objetivo", "Projeto no app", "Conferir o identificador", reversible: true)
        case .storeMemory: return Skill("Salvar memória", "Assunto e conteúdo", "Nota local", "Conferir assunto e categoria", risk: .sensitive, reversible: true)
        case .readMemory: return Skill("Consultar memória", "Termos", "Notas relacionadas", "Filtrar por categoria habilitada")
        case .events: return Skill("Calendário", "Assunto e intervalo", "Eventos do iPhone", "Reler pelo EventKit", permission: "Calendário", risk: .external, reversible: true)
        case .reminders: return Skill("Lembretes", "Título e data", "Lembrete do iPhone", "Reler pelo EventKit", permission: "Lembretes", risk: .external, reversible: true)
        case .maps: return Skill("Mapas", "Destino", "Abertura solicitada", "Conferir retorno do iOS", permission: "Mapas", risk: .external)
        case .notify: return Skill("Aviso local", "Horário", "Notificação agendada", "Consultar pedidos pendentes", permission: "Notificações", risk: .sensitive, reversible: true)
        case .gemini: return Skill("Gemini", "Mensagem", "Texto", "Validar o candidato retornado", permission: "Google e internet", risk: .external)
        case .checkKey: return Skill("Validar chave", "Chave no campo seguro", "Confirmação do modelo", "Checar resposta do serviço", permission: "Google e internet", risk: .external)
        case .geminiLive: return Skill("Gemini Live", "Microfone", "Áudio e transcrição", "Receber confirmação e turnos", permission: "Microfone, Google e internet", risk: .external)
        case .ocr: return Skill("Ler arquivo", "Imagem, PDF ou texto", "Texto extraído", "Verificar conteúdo", permission: "Seleção ou câmera", risk: .sensitive)
        case .analyzeFile: return Skill("Analisar arquivo", "Imagem ou trecho revisado", "Texto", "Validar a resposta", permission: "Google e internet", risk: .external)
        case .research: return Skill("Pesquisa com fontes", "Pergunta", "Síntese e links", "Verificar referências do provedor", permission: "Google e internet", risk: .external)
        case .localVoice: return Skill("Voz do iPhone", "Microfone", "Comando transcrito", "Reconhecer no aparelho", permission: "Microfone e Fala", risk: .sensitive)
        case .planner: return Skill("Planner", "Atividades", "Propostas locais", "Verificar versão e conflitos", risk: .sensitive, reversible: true)
        case .fitness: return Skill("Treinos", "Perfil e disponibilidade", "Plano e diário", "Guardar a versão aprovada", risk: .sensitive)
        case .finance: return Skill("Financeiro", "Lançamentos", "Relatório local", "Somar centavos e evitar repetições", risk: .sensitive)
        case .lights: return Skill("Iluminação", "Luzes selecionadas", "Estado observado", "Consultar após o comando", permission: "Home Assistant", risk: .external)
        case .location: return Skill("Localização", "Uma leitura", "Local aproximado", "Checar hora e autorização", permission: "Durante o uso", risk: .sensitive)
        case .appearance: return Skill("Aparência", "Tema", "Visual aplicado", "Conferir a preferência", reversible: true)
        case .spotify: return Skill("Spotify", "Controle manual", "Resultado da API", "Consultar o dispositivo ativo", permission: "OAuth do Spotify", risk: .external)
        case .profile: return Skill("Perfil", "Preferências pessoais", "Contexto autorizado", "Usar somente campos preenchidos", risk: .sensitive)
        }
    }
    var title: String { descriptor.name }
}

struct Skill {
    enum Risk { case local, sensitive, external }
    let version = 1
    let name: String
    let input: String
    let output: String
    let verification: String
    let permission: String
    let risk: Risk
    let reversible: Bool
    let failure = "Interromper e apresentar o resultado. Não repetir efeitos incertos."

    init(_ name: String, _ input: String, _ output: String, _ verification: String,
         permission: String = "Dados locais", risk: Risk = .local, reversible: Bool = false) {
        self.name = name
        self.input = input
        self.output = output
        self.verification = verification
        self.permission = permission
        self.risk = risk
        self.reversible = reversible
    }
}

enum Policy {
    enum Decision: Equatable { case allow, ask, deny }

    static func decision(_ tool: Tool, agent: Agent? = nil, preferences p: Preferences,
                         privateMode: Bool, compound: Bool = false, reviewed: Bool = false) -> Decision {
        #if JARVIS_NO_SPOTIFY
        if tool == .spotify { return .deny }
        #endif
        guard agent?.capabilities.contains(tool) != false, !p.disabled.contains(tool) else { return .deny }
        if privateMode && tool.descriptor.risk == .external { return .deny }
        if privateMode && [.notify, .location].contains(tool) { return .deny }
        if tool == .storeMemory && !p.categories.contains(.personal) { return .deny }
        if tool.descriptor.risk != .local || p.autonomy == .assisted { return .ask }
        if !p.approved.contains(tool) { return .ask }
        if compound && !reviewed && p.autonomy == .controlled { return .ask }
        return .allow
    }
}

enum PlanAction: Codable, Equatable {
    case overview, tasks(overdue: Bool), project(UUID?), createTask(title: String, due: Date?, project: UUID?)
    case createProject(name: String, goal: String), remember(label: String, text: String), recall(String)
    case event(title: String, start: Date, end: Date), reminder(title: String, due: Date)
    case notification(Date), map(String)

    var tool: Tool {
        switch self {
        case .overview: return .overview
        case .tasks: return .readTasks
        case .project: return .readProjects
        case .createTask: return .createTask
        case .createProject: return .createProject
        case .remember: return .storeMemory
        case .recall: return .readMemory
        case .event: return .events
        case .reminder: return .reminders
        case .notification: return .notify
        case .map: return .maps
        }
    }

    var description: String {
        switch self {
        case .overview: return "Tarefas e projetos deste aparelho"
        case .tasks(let overdue): return overdue ? "Somente atrasadas" : "Todas as pendentes"
        case .project(let id): return id == nil ? "Projeto mais recente" : "Projeto selecionado"
        case .createTask(let title, let due, _): return title + (due.map { " · " + LocalDate.label($0) } ?? "")
        case .createProject(let name, let goal): return name + (goal.isEmpty ? "" : " · " + goal)
        case .remember(let key, let value): return key + " · " + value
        case .recall(let query): return query
        case .event(let title, let from, let to): return "\(title) · \(LocalDate.label(from)) até \(LocalDate.label(to))"
        case .reminder(let title, let due): return title + " · " + LocalDate.label(due)
        case .notification(let at): return "Aviso de revisão em " + LocalDate.label(at)
        case .map(let destination): return "Abrir no Mapas: " + destination
        }
    }

    var disclosure: Disclosure {
        switch self {
        case .event: return .calendar
        case .reminder: return .reminder
        case .notification: return .notification
        case .map: return .location
        default: return .none
        }
    }

    var requiresDevice: Bool { disclosure != .none }

    func validate(now: Date) throws {
        switch self {
        case .event(let title, let from, let to):
            _ = try ContentGuard.clean(title)
            guard from > now, to > from else { throw AssistantError.invalidDate }
        case .notification(let at):
            guard at.timeIntervalSince(now) > 5 else { throw AssistantError.invalidDate }
        case .reminder(let title, let at):
            _ = try ContentGuard.clean(title)
            guard at > now else { throw AssistantError.invalidDate }
        case .map(let destination): _ = try ContentGuard.clean(destination)
        case .createTask(let title, let due, _):
            _ = try ContentGuard.clean(title)
            if let due, due <= now { throw AssistantError.invalidDate }
        case .createProject(let name, let goal):
            _ = try ContentGuard.clean(name, limit: 90)
            if !goal.isEmpty { _ = try ContentGuard.clean(goal, limit: 1500) }
        case .remember(let key, let value):
            _ = try ContentGuard.clean(key, limit: 120)
            _ = try ContentGuard.clean(value, limit: 16_000)
        case .recall(let query): _ = try ContentGuard.clean(query)
        default: break
        }
    }
}
