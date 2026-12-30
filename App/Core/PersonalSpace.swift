import Foundation

enum ChannelChoice: String, Codable, CaseIterable { case both = "Voz e texto", text = "Texto", voice = "Voz" }

struct UserProfile: Equatable, Codable {
    var name = ""
    var nickname = ""
    var age: Int?
    var interests = ""
    var goals = ""
    var experience = ""
    var channel = ChannelChoice.both
    var shareContext = false
    var updated: Date?
    var address: String { nickname.trimmed.isEmpty ? name.trimmed : nickname.trimmed }
    func validated(now: Date = Date()) throws -> UserProfile {
        if let age, !(1...120).contains(age) { throw AssistantError.invalidValue }
        for text in [name, nickname] where !text.trimmed.isEmpty { _ = try ContentGuard.clean(text, limit: 45) }
        for text in [interests, goals, experience] where !text.trimmed.isEmpty { _ = try ContentGuard.clean(text, limit: 350) }
        var result = self
        result.updated = now
        return result
    }
    /// Opt-in do perfil não inclui idade exata, dados físicos, despesas nem inventário da casa.
    func relevant(to text: String) -> [String] {
        guard shareContext else { return [] }
        let words = Set(text.spokenWords.split(separator: " ").filter { $0.count >= 4 })
        var fragments: [String] = []
        if !address.isEmpty { fragments.append("Tratamento preferido · " + address) }
        if let age, age < 18 { fragments.append("Adapte a orientação para menor de idade.") }
        for (title, value) in [("Interesses", interests), ("Objetivos", goals), ("Experiência", experience)] {
            if !words.isDisjoint(with: value.spokenWords.split(separator: " ")) {
                fragments.append(title + " · " + value.limited(180))
            }
        }
        return fragments.filter { !ContentGuard.privateText($0) }
    }
}

enum TintChoice: String, CaseIterable, Codable {
    case cyan = "Azul-claro", blue = "Azul", violet = "Roxo", mint = "Verde", amber = "Âmbar", rose = "Rosa", white = "Branco"
    static func infer(_ phrase: String) -> Self? {
        if phrase.contains("azul claro") || phrase.contains("ciano") { return .cyan }
        if phrase.contains("azul") || phrase.contains("azuis") { return .blue }
        if phrase.contains("rox") || phrase.contains("violeta") || phrase.contains("lilas") { return .violet }
        if phrase.contains("verde") { return .mint }
        if phrase.contains("rosa") { return .rose }
        if phrase.contains("ambar") || phrase.contains("laranja") || phrase.contains("quente") { return .amber }
        if phrase.contains("branc") { return .white }
        return nil
    }
}

struct VisualStyle: Equatable, Codable {
    var accent: TintChoice = .cyan
    var secondary: TintChoice = .blue
    var core: TintChoice = .cyan
    var success: TintChoice = .mint
    var glow = 1.0
    var motion = true
    static let violet = VisualStyle(accent: .violet, secondary: .rose, core: .violet, success: .cyan)
    static let quiet = VisualStyle(accent: .white, secondary: .cyan, core: .cyan, glow: 0.55, motion: false)
    var name: String {
        if self == Self() { return "Azul tradicional" }
        if self == Self.quiet { return "Discreto" }
        if self == Self.violet { return "Violeta" }
        return "Personalizado · " + accent.rawValue
    }
}

struct PersonalSpace: Equatable, Codable {
    var introduced = false
    var profile = UserProfile()
    var style = VisualStyle()
    var previousStyle: VisualStyle?
    var calendar = PersonalCalendar()
    var fitness = FitnessDiary()
    var ledger = Ledger()
    var lights = LightConfiguration()
    var jobs: [ResearchJob] = []
    var mutedAlerts: Set<AlertKind> = []
    var readAt: Date?
    var lastKeyTest: Date?
}

extension Workspace {
    var hub: PersonalSpace {
        get { personalSpace ?? PersonalSpace() }
        set { personalSpace = newValue }
    }
    func plannerDay(on date: Date) -> String {
        let calendar = hub.calendar
        let items = calendar.scheduled(on: date).filter { $0.state != .cancelled }
        if items.isEmpty { return "Nenhuma atividade no Planner em " + LocalDate.day(date) + "." }
        return "Planner · " + LocalDate.day(date) + "\n" + items.prefix(12).map {
            $0.label + " · " + $0.title + (calendar.conflicts($0).isEmpty ? "" : " · conferir disponibilidade")
        }.joined(separator: "\n")
    }
    func weeklyReview(now: Date) -> String {
        let start = PersonalCalendar.weekStart(now)
        let until = Calendar.current.date(byAdding: .day, value: 7, to: start) ?? now
        let calendar = hub.calendar
        let items = calendar.events.filter { $0.start >= start && $0.start < until && $0.state != .cancelled }
        let issues = items.filter { !calendar.conflicts($0).isEmpty }.count
        let sessions = hub.fitness.sessions.filter { $0.at >= start && $0.at < until }
        let challenges = projects.flatMap { $0.cycles ?? [] }.filter { $0.accepted >= start && $0.accepted < until }
        var summary = ["Semana de " + LocalDate.day(start), "\(items.filter { $0.state == .done }.count) de \(items.count) atividades concluídas · \(issues) com alerta.",
                       "\(sessions.filter(\.completed).count) de \(sessions.count) treinos registrados como completos.",
                       "\(challenges.filter { $0.result.resolved }.count) de \(challenges.count) desafios concluídos.",
                       "\(openTasks.filter { $0.overdue(now) }.count) tarefas em atraso."]
        if issues > 0 { summary.append("Abra o Planner para avaliar mudanças antes de aplicá-las.") }
        return summary.joined(separator: "\n")
    }
}

enum AlertKind: String, Codable, CaseIterable {
    case approval = "Aprovações", due = "Prazos", completion = "Conclusões", fault = "Falhas", planning = "Planner", project = "Projetos"
}

struct LocalAlert: Identifiable {
    var id: String
    var kind: AlertKind
    var title: String
    var date: Date
    var urgent: Bool
    var reference: UUID?
}

extension Workspace {
    func alerts(now: Date) -> [LocalAlert] {
        var list: [LocalAlert] = []
        for run in runs where [.failed, .awaitingApproval, .completed].contains(run.status) {
            let kind: AlertKind = run.status == .failed ? .fault : run.status == .completed ? .completion : .approval
            list.append(LocalAlert(id: run.id.uuidString, kind: kind, title: run.title, date: run.created, urgent: kind != .completion, reference: run.id))
        }
        for task in openTasks {
            guard let date = task.due, date < now.addingTimeInterval(86400) else { continue }
            list.append(LocalAlert(id: task.id.uuidString, kind: .due, title: task.title, date: date, urgent: task.overdue(now), reference: task.id))
        }
        for event in hub.calendar.events where event.active && event.start < now.addingTimeInterval(86400) {
            list.append(LocalAlert(id: event.id.uuidString, kind: .planning, title: event.title, date: event.start, urgent: event.important, reference: event.id))
        }
        for project in projects {
            if let challenge = project.cycles?.first, challenge.result == .open {
                list.append(LocalAlert(id: challenge.id.uuidString, kind: .project, title: challenge.title, date: challenge.accepted, urgent: false, reference: project.id))
            }
        }
        for job in hub.jobs where job.phase == .finished || job.phase == .failed {
            list.append(LocalAlert(id: job.id.uuidString, kind: job.phase == .finished ? .completion : .fault, title: job.subject,
                                   date: job.updated, urgent: job.phase == .failed, reference: job.id))
        }
        let muted = hub.mutedAlerts
        return list.filter { !muted.contains($0.kind) }.sorted { a, b in
            if a.urgent != b.urgent { return a.urgent }
            return a.date > b.date
        }
    }
}
