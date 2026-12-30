import Foundation

struct FitnessProfile: Codable, Equatable {
    var weight: Double
    var height: Double
    var age: Int
    var updated = Date()
    var valid: Bool {
        weight.isFinite && height.isFinite && (1...700).contains(weight) && (30...275).contains(height) && (1...120).contains(age)
    }
    func needsReview(at now: Date) -> Bool { now.timeIntervalSince(updated) > 90 * 86400 || updated > now }
}

enum WorkoutVariant: String, CaseIterable, Codable {
    case free = "Sem equipamento", equipped = "Com equipamento"
}

struct Exercise: Codable, Identifiable, Equatable {
    var id: String { name }
    var name: String
    var group: String
    var gear: String
    var dose: String
    var instruction: String
    var alternative: String
    var level = "Iniciante"
    var variant: WorkoutVariant { gear.isEmpty ? .free : .equipped }

    static let catalog: [Exercise] = [
        Exercise(name: "Caminhada leve", group: "Corpo inteiro", gear: "", dose: "3 a 5 minutos",
                 instruction: "Use um piso regular e um ritmo em que consiga conversar.", alternative: "Marcha confortável"),
        Exercise(name: "Marcha confortável", group: "Pernas", gear: "", dose: "2 minutos",
                 instruction: "Alterne os pés devagar, com apoio estável por perto.", alternative: "Caminhada leve"),
        Exercise(name: "Flexão na parede", group: "Braços e peito", gear: "", dose: "1 série de 5",
                 instruction: "Apoie as mãos na parede e flexione os braços só até onde for confortável.", alternative: "Mobilidade de ombros"),
        Exercise(name: "Mobilidade de ombros", group: "Ombros", gear: "", dose: "1 série de 5",
                 instruction: "Faça círculos pequenos com os ombros, sem forçar.", alternative: "Pausa para respirar"),
        Exercise(name: "Elevação de calcanhares", group: "Panturrilhas", gear: "", dose: "1 série de 5",
                 instruction: "Com apoio firme, eleve um pouco os calcanhares e desça devagar.", alternative: "Marcha confortável"),
        Exercise(name: "Passos laterais", group: "Pernas", gear: "", dose: "1 minuto",
                 instruction: "Dê passos curtos em uma área desimpedida, sem saltar.", alternative: "Caminhada leve"),
        Exercise(name: "Pausa para respirar", group: "Relaxamento", gear: "", dose: "1 minuto",
                 instruction: "Respire normalmente, sem prender o ar.", alternative: "Repouso"),
        Exercise(name: "Pedalada leve", group: "Pernas", gear: "Bicicleta", dose: "3 minutos",
                 instruction: "Confira o ajuste do banco e use resistência mínima.", alternative: "Caminhada leve"),
        Exercise(name: "Caminhada na esteira", group: "Corpo inteiro", gear: "Esteira", dose: "3 minutos",
                 instruction: "Comece em ritmo lento e sem inclinação.", alternative: "Caminhada leve"),
        Exercise(name: "Remada com elástico", group: "Costas", gear: "Elástico", dose: "1 série de 5",
                 instruction: "Use tensão leve e um ponto de fixação seguro. Mantenha os ombros relaxados.", alternative: "Mobilidade de ombros"),
        Exercise(name: "Rosca com halteres", group: "Braços", gear: "Halteres", dose: "1 série de 5",
                 instruction: "Com carga leve e cotovelos junto do corpo, faça o movimento sem impulso.", alternative: "Flexão na parede"),
        Exercise(name: "Sentar e levantar", group: "Pernas", gear: "Cadeira", dose: "1 série de 4",
                 instruction: "Use cadeira firme, sem rodas, encostada na parede. Use as mãos se precisar.", alternative: "Marcha confortável")
    ]

    static func search(_ query: String) -> [Exercise] {
        let terms = query.spokenWords.split(separator: " ")
        return catalog.filter { item in
            let body = [item.name, item.group, item.gear, item.level, item.variant.rawValue].joined(separator: " ").spokenWords
            return terms.allSatisfy { body.contains(String($0)) }
        }
    }
}

struct WorkoutDraft: Equatable, Codable {
    var goal = ""
    var days = 2
    var minutes = 20
    var location = ""
    var equipment = ""
    var level = "Iniciante"
    var avoid = ""
    var limitations = ""
    var hour = 9
    var step = 0

    func validated() throws -> Self {
        var draft = self
        draft.goal = try ContentGuard.clean(goal, limit: 140)
        for value in [location, equipment, avoid, limitations, level] where !value.trimmed.isEmpty {
            _ = try ContentGuard.clean(value, limit: 500)
        }
        guard (1...7).contains(days), (10...90).contains(minutes), (0...23).contains(hour),
              !location.trimmed.isEmpty, !limitations.trimmed.isEmpty else { throw AssistantError.empty }
        return draft
    }
}

struct WorkoutPlan: Equatable, Codable, Identifiable {
    var id = UUID()
    var created = Date()
    var version: Int
    var answers: WorkoutDraft
    var weekdays: [Int]
    var free: [Exercise]
    var equipped: [Exercise]
    var rest: Int
    var guidance: String
    var requiresGuidance: Bool
    func exercises(_ variant: WorkoutVariant) -> [Exercise] {
        variant == .free ? free : equipped
    }
    var name: String { "Treino · " + answers.goal }

    func proposedDates(in agenda: PersonalCalendar, after now: Date, weeks: Int = 4,
                       calendar c: Calendar = .current, replacing id: UUID? = nil) -> PlanningProposal {
        var changes: [PlanChange] = []
        if let id {
            for event in agenda.events where event.relationship == id && event.active && event.start >= now {
                var cancelled = event
                cancelled.state = .cancelled
                cancelled.revision += 1
                changes.append(PlanChange(before: event, after: cancelled))
            }
        }
        let series = UUID()
        for i in 0...min(8, max(1, weeks))*7 {
            guard let day = c.date(byAdding: .day, value: i, to: now),
                  weekdays.contains(c.component(.weekday, from: day)),
                  let start = c.date(bySettingHour: answers.hour, minute: 0, second: 0, of: day), start > now else { continue }
            let event = PlannerEvent(title: name.limited(140), category: .fitness, start: start, minutes: answers.minutes,
                                     zone: c.timeZone.identifier, state: .approved, source: .plan, relationship: self.id,
                                     series: series, rule: .selected, weekdays: Set(weekdays))
            changes.append(PlanChange(before: nil, after: event))
            if changes.filter({ $0.before == nil }).count >= weekdays.count * weeks { break }
        }
        return PlanningProposal(reason: "Reservar quatro semanas de treino. Somente as sessões futuras da versão anterior serão canceladas.",
                                changes: changes, basis: agenda.version)
    }
}

struct SessionLog: Identifiable, Codable, Equatable {
    var id = UUID()
    var planID: UUID
    var at = Date()
    var variant: WorkoutVariant
    var completed: Bool
    var minutes: Int
    var effort: Int
    var done: [String]
    var replacement: String
    var discomfort: Bool
    var notes: String
}

struct FitnessDiary: Equatable, Codable {
    var profile: FitnessProfile?
    var draft: WorkoutDraft?
    var plans: [WorkoutPlan] = []
    var sessions: [SessionLog] = []
    var current: WorkoutPlan? { plans.first }
    var caution: Bool { sessions.first?.discomfort == true }
    var feedback: String {
        guard let last = sessions.first else { return "Registre uma sessão para receber uma sugestão de ajuste." }
        if last.discomfort { return "Interrompa o exercício com dor. Procure orientação profissional antes de retomar. Não aumente a carga." }
        if !last.completed || last.effort >= 4 { return "A última sessão exigiu bastante esforço. Proponho reduzir o tempo e aumentar o descanso." }
        return "Mantenha um esforço confortável. A duração e a frequência não serão aumentadas automaticamente."
    }

    func build(_ input: WorkoutDraft, now: Date = Date()) throws -> WorkoutPlan {
        guard let profile, profile.valid, !profile.needsReview(at: now) else { throw AssistantError.invalidProfile }
        var draft = try input.validated()
        let noLimits = ["nao", "nao tenho", "nenhum", "nenhuma", "sem limitacoes", "sem restricoes"].contains(draft.limitations.spokenWords)
        let caution = !noLimits || self.caution || profile.age < 18
        let gentle = caution || draft.level == "Iniciante" || profile.age >= 65
        let meet = gentle ? 3 : 5
        draft.days = min(draft.days, meet)
        draft.minutes = min(draft.minutes, gentle ? 25 : 45)
        var notes = ["Tempo reservado inclui aquecimento, pausas e volta à calma. Não repita séries para preencher o tempo. Pare se sentir dor."]
        if caution {
            notes.append("Revise com um profissional antes de começar. Menores de idade devem contar com um responsável. As opções servem apenas para organizar uma sessão orientada.")
        }
        if draft.days != input.days || input.minutes != draft.minutes { notes.append("Reduzi a proposta inicial para facilitar a adaptação.") }
        let rest = gentle ? 90 : 60
        let schedule = [[2], [2, 5], [2, 4, 6], [2, 3, 5, 7], [2, 3, 4, 6, 7]]
        let ignored: Set<String> = ["os", "as", "de", "do", "da", "sem", "com", "nao", "nenhum", "nenhuma"]
        let skip = draft.avoid.spokenWords.split(separator: " ").map(String.init).filter { $0.count > 2 && !ignored.contains($0) }
        let eligible = Exercise.catalog.filter { item in
            let words = (item.name + " " + item.group + " " + item.gear).spokenWords
            return !skip.contains(where: { words.contains(String($0.prefix(5))) })
        }
        let free = eligible.filter { $0.variant == .free }
        let gear = eligible.filter { item in
            item.variant == .equipped && draft.equipment.spokenWords.contains(String(item.gear.spokenWords.prefix(5)))
        }
        guard !free.isEmpty else { throw AssistantError.noExercise }
        let n = draft.minutes <= 15 ? 2 : (gentle ? 3 : 4)
        let strength = draft.goal.spokenWords.contains("forca")
        let choices = strength ? free.filter { $0.dose.contains("série") } + free.filter { !$0.dose.contains("série") } : free
        let natural = Array(choices.prefix(n))
        let alternate = gear.isEmpty ? [] : Array((gear + choices).prefix(n))
        if alternate.isEmpty { notes.append("Sem equipamento compatível identificado. Edite os equipamentos para incluir uma segunda modalidade.") }
        return WorkoutPlan(created: now, version: (current?.version ?? 0) + 1, answers: draft, weekdays: schedule[draft.days-1],
                           free: natural, equipped: alternate, rest: rest, guidance: notes.joined(separator: "\n"), requiresGuidance: caution)
    }

    func adjustment() throws -> WorkoutDraft {
        guard let last = sessions.first, let current, last.planID == current.id,
              !last.discomfort && (!last.completed || last.effort >= 4) else { throw AssistantError.invalidState }
        var answers = current.answers
        answers.minutes = max(10, min(answers.minutes, last.minutes) - 5)
        if !last.completed { answers.days = max(1, answers.days - 1) }
        return answers
    }

    mutating func record(_ log: SessionLog) throws {
        guard let current, log.planID == current.id, (1...5).contains(log.effort), (0...240).contains(log.minutes),
              !sessions.contains(where: { $0.id == log.id }) else { throw AssistantError.invalidState }
        let moves = current.exercises(log.variant)
        guard !moves.isEmpty, Set(log.done).isSubset(of: Set(moves.map(\.name))),
              !log.completed || (!log.discomfort && log.minutes > 0 && Set(log.done) == Set(moves.map(\.name))) else {
            throw AssistantError.invalidState
        }
        for value in [log.notes, log.replacement] where !value.trimmed.isEmpty { _ = try ContentGuard.clean(value, limit: 1200) }
        sessions.insert(log, at: 0)
    }
}
