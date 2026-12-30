import SwiftUI
import Foundation

struct FitnessScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Treinos") {
            let diary = store.db.hub.fitness
            let date = diary.profile.map { "Atualizado em " + DayText.label($0.updated) } ?? "Peso, altura e idade"
            MenuLine("person", "Perfil físico", date) { store.show(.physicalProfile) }
            if let profile = diary.profile, profile.valid && !profile.needsReview(at: Date()) {
                if let plan = diary.current {
                    VStack(alignment: .leading, spacing: 10) {
                        Eyebrow("Plano atual · versão \(plan.version)")
                        Text(plan.answers.goal).font(.headline)
                        Hint("\(plan.answers.days) dias por semana · \(plan.answers.minutes) min · \(plan.answers.hour)h")
                        Hint(plan.weekdays.map { DayButtons.names[$0-1] }.joined(separator: " · "), color: Palette.cyan)
                        Hint(plan.guidance)
                        ActionButton("Ver e registrar sessão", "figure.walk") { store.show(.workout) }
                    }.padding(16).panel()
                    Hint(diary.feedback, color: diary.caution ? Palette.warning : Palette.muted)
                    if let offer = try? diary.adjustment() {
                        ActionButton("Revisar plano mais leve", "arrow.right", primary: false) {
                            var changes = offer
                            changes.step = 3
                            if store.update({ $0.hub.fitness.draft = changes }) { store.show(.builder) }
                        }
                    }
                }
                let label = diary.draft != nil ? "Continuar entrevista" : diary.current == nil ? "Montar treino" : "Editar plano"
                ActionButton(label, "plus", primary: diary.current == nil) { store.show(.builder) }
            } else { Hint("Confirme seu perfil antes de montar o treino. Os dados precisam ser revisados após 90 dias.", color: Palette.warning) }
            MenuLine("magnifyingglass", "Exercícios", "Filtrar por grupo, nível ou equipamento") { store.show(.exerciseLibrary) }
            if !diary.sessions.isEmpty {
                Eyebrow("Diário · \(diary.sessions.count) sessões")
                ForEach(diary.sessions) { log in
                    let version = diary.plans.first { $0.id == log.planID }?.version ?? 0
                    VStack(alignment: .leading, spacing: 6) {
                        Text((log.completed ? "Concluído" : "Interrompido") + " · \(log.minutes) min").font(.headline)
                        Hint(DayText.label(log.at) + " · v\(version) · " + log.variant.rawValue)
                        Hint("Esforço \(log.effort)/5 · \(log.done.count) exercícios registrados")
                        if !log.replacement.isEmpty { Hint("Substituição · " + log.replacement) }
                        if log.discomfort { Hint("Desconforto informado", color: Palette.warning) }
                        if !log.notes.isEmpty { Hint(log.notes) }
                    }.padding(14).panel()
                }
            }
            if diary.plans.count > 1 {
                Eyebrow("Versões anteriores")
                ForEach(Array(diary.plans.dropFirst())) { plan in
                    MenuLine("clock", "v\(plan.version) · " + plan.answers.goal, "\(plan.answers.days) dias · \(plan.answers.minutes) min · revisar como novo plano") {
                        var draft = plan.answers
                        draft.step = 0
                        if store.update({ $0.hub.fitness.draft = draft }) { store.show(.builder) }
                    }
                }
            }
            if diary.profile != nil || !diary.plans.isEmpty {
                ActionButton("Excluir diário e perfil", "trash", dangerous: true) {
                    store.ask("Excluir dados de treino?", "Remove perfil, versões, sessões e atividades vinculadas do calendário e do histórico. Esta exclusão é definitiva.", action: "Excluir", destructive: true) {
                        store.update { state in
                            let ids = Set(state.hub.fitness.plans.map(\.id))
                            state.hub.fitness = FitnessDiary()
                            var calendar = state.hub.calendar
                            calendar.events.removeAll { $0.relationship.map(ids.contains) ?? false }
                            calendar.history.removeAll { item in item.changes.contains { $0.after.relationship.map(ids.contains) ?? false } }
                            calendar.version += 1
                            state.hub.calendar = calendar
                        }
                    }
                }
            }
        }
    }
}

struct PhysicalScreen: View {
    @ObservedObject var store: AssistantStore
    @State var weight: String
    @State var height: String
    @State var age: String
    init(_ store: AssistantStore) {
        self.store = store
        let p = store.db.hub.fitness.profile
        _weight = State(initialValue: p.map { String($0.weight) } ?? "")
        _height = State(initialValue: p.map { String($0.height) } ?? "")
        _age = State(initialValue: p.map { String($0.age) } ?? "")
    }
    var body: some View {
        Page(store, "Perfil físico") {
            Hint("Os três campos são obrigatórios apenas para montar treinos. Ficam no aparelho e entram no backup que você exportar.")
            TextField("Peso em kg", text: $weight).formField()
            TextField("Altura em cm", text: $height).formField()
            TextField("Idade em anos", text: $age).formField()
            ActionButton("Confirmar perfil físico", "checkmark") {
                guard let kg = Double(weight.trimmed.replacingOccurrences(of: ",", with: ".")),
                      let cm = Double(height.trimmed.replacingOccurrences(of: ",", with: ".")),
                      let years = Int(age.trimmed) else { store.notify(AssistantError.invalidValue.message, warning: true); return }
                let profile = FitnessProfile(weight: kg, height: cm, age: years)
                guard profile.valid else { store.notify(AssistantError.invalidValue.message, warning: true); return }
                if store.update({ $0.hub.fitness.profile = profile }) { store.back() }
            }
            if store.db.hub.fitness.profile != nil {
                ActionButton("Apagar medidas e idade", "trash", dangerous: true) {
                    store.ask("Apagar o perfil físico?", "Os planos já criados ficarão no diário.", action: "Apagar", destructive: true) {
                        if store.update({ $0.hub.fitness.profile = nil }) { store.back() }
                    }
                }
            }
        }
    }
}

struct ExerciseLibraryScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var query = ""
    var body: some View {
        Page(store, "Exercícios") {
            TextField("Nome, grupo, equipamento ou nível", text: $query).formField()
            let list = Exercise.search(query)
            Hint("\(list.count) resultado(s) · exercícios gerais de intensidade leve")
            ForEach(list) { item in
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.name).font(.headline)
                    Hint(item.group + " · " + (item.gear.isEmpty ? "Sem equipamento" : item.gear) + " · " + item.level)
                    Hint(item.dose + ". " + item.instruction)
                    Hint("Alternativa · " + item.alternative, color: Palette.cyan)
                }.padding(14).panel()
            }
        }
    }
}

struct WorkoutBuilder: View {
    @ObservedObject var store: AssistantStore
    @State private var draft: WorkoutDraft
    @State private var proposal: WorkoutPlan?
    @State private var changes: PlanningProposal?
    @State private var week: Set<Int> = []
    @State private var schedule = true

    init(_ store: AssistantStore) {
        self.store = store
        let diary = store.db.hub.fitness
        var initial = diary.draft ?? diary.current?.answers ?? WorkoutDraft()
        if diary.draft == nil { initial.step = 0 }
        _draft = State(initialValue: initial)
    }

    var body: some View {
        Page(store, "Montar treino") {
            if let plan = proposal { review(plan) }
            else {
                Eyebrow("Etapa \(draft.step+1) de 4")
                ProgressView(value: Double(draft.step+1) / 4)
                questions
                ActionButton(draft.step == 3 ? "Preparar proposta" : "Continuar", "arrow.right") {
                    if draft.step < 3 { draft.step += 1 }
                    else {
                        do {
                            let value = try store.db.hub.fitness.build(draft)
                            week = Set(value.weekdays)
                            proposal = value
                        } catch { store.notify(friendlyError(error), warning: true) }
                    }
                }
                if draft.step > 0 { ActionButton("Etapa anterior", primary: false) { draft.step -= 1 } }
                ActionButton("Salvar e continuar depois", "bookmark", primary: false) {
                    if store.update({ state in
                        for value in [draft.goal, draft.location, draft.equipment, draft.avoid, draft.limitations]
                            where !value.trimmed.isEmpty { _ = try ContentGuard.clean(value, limit: 500) }
                        state.hub.fitness.draft = draft
                    }) { store.back() }
                }
            }
        }
    }

    @ViewBuilder private var questions: some View {
        switch draft.step {
        case 0:
            Text("Qual é o seu objetivo?").font(.title3.bold())
            TextField("Objetivo do treino", text: $draft.goal).formField()
            Eyebrow("Qual é sua experiência?")
            Picker("Experiência", selection: $draft.level) {
                ForEach(["Iniciante", "Intermediário", "Avançado"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu).formField()
        case 1:
            Text("Quanto tempo você tem?").font(.title3.bold())
            CountLine("Dias por semana", value: $draft.days, range: 1...7)
            CountLine("Por sessão", value: $draft.minutes, range: 10...90, unit: " min", step: 5)
            CountLine("Horário", value: $draft.hour, range: 0...23, unit: "h")
        case 2:
            Text("Onde costuma treinar?").font(.title3.bold())
            TextField("Casa, parque ou academia", text: $draft.location).formField()
            TextField("Quais equipamentos estão disponíveis?", text: $draft.equipment, axis: .vertical).formField()
            Hint("Catálogo atual · bicicleta, esteira, cadeira, halteres e elástico. Deixe vazio se não houver.")
        default:
            Text("O que devemos evitar?").font(.title3.bold())
            TextField("Exercícios a evitar", text: $draft.avoid).formField()
            TextField("Há limitações ou desconfortos?", text: $draft.limitations, axis: .vertical).formField()
            Hint("Responda “não” se não houver. Se sentir dor, pare e procure orientação profissional. Este plano não substitui uma avaliação individual.")
        }
    }

    @ViewBuilder private func review(_ plan: WorkoutPlan) -> some View {
        Eyebrow("Proposta · versão \(plan.version)")
        Text(plan.answers.goal).font(.title2.bold())
        Hint("\(plan.answers.days) dias · \(plan.answers.minutes) min incluindo pausas de \(plan.rest) s · \(plan.answers.hour)h")
        DayButtons(days: $week)
        ForEach(WorkoutVariant.allCases, id: \.self) { variant in
            let values = plan.exercises(variant)
            if !values.isEmpty {
                Eyebrow(variant.rawValue)
                ForEach(values) { exercise in Hint(exercise.name + " · " + exercise.dose, color: Palette.bright) }
            }
        }
        Hint(plan.guidance, color: plan.requiresGuidance ? Palette.warning : Palette.muted)
        Toggle("Reservar 4 semanas no Planner", isOn: $schedule).formField().disabled(!store.isEnabled(.planner))
        ActionButton("Revisar e aprovar", "checkmark") { confirm(plan) }
        ActionButton("Editar respostas", primary: false) { proposal = nil; draft.step = 0 }
    }

    private func confirm(_ value: WorkoutPlan) {
        guard week.count == value.answers.days else { store.notify("Selecione exatamente \(value.answers.days) dias da semana.", warning: true); return }
        var plan = value
        plan.weekdays = week.sorted()
        let diary = store.db.hub.fitness
        let calendar = store.db.hub.calendar
        let timing = schedule && store.isEnabled(.planner) ? plan.proposedDates(in: calendar, after: Date(), replacing: diary.current?.id) : nil
        var detail = "Salvar a versão \(plan.version), preservando as sessões anteriores."
        if let timing {
            var projected = calendar
            let removed = Set(timing.changes.compactMap { $0.before?.id })
            projected.events.removeAll { removed.contains($0.id) }
            detail += "\n" + timing.reason
            for item in timing.changes {
                detail += "\n• " + item.after.dateLabel + (item.after.state == .cancelled ? " · cancelar" : "")
                if let alert = projected.conflicts(item.after).first { detail += "\n  " + alert }
            }
        } else { detail += "\nO calendário ficará como está." }
        store.ask("Aprovar treino?", detail, action: "Aprovar plano") {
            if store.update({ state in
                guard state.hub.fitness == diary, store.isEnabled(.fitness) else { throw AssistantError.stale }
                if let timing { guard store.isEnabled(.planner) else { throw AssistantError.disabled }; try state.hub.calendar.approve(timing) }
                state.hub.fitness.plans.insert(plan, at: 0)
                state.hub.fitness.draft = nil
                state.record(Trace(tool: .fitness, result: .ok, approved: true))
            }) { store.back() }
        }
    }
}

struct SessionScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var variant = WorkoutVariant.free
    @State private var done = Set<String>()
    @State private var minutes = 20
    @State private var difficulty = 3
    @State private var pain = false
    @State private var replacement = ""
    @State private var notes = ""
    var body: some View {
        Page(store, "Sessão de treino") {
            if let plan = store.db.hub.fitness.current {
                Text(plan.answers.goal).font(.title3.bold())
                if !plan.equipped.isEmpty {
                    Picker("Modalidade", selection: $variant) {
                        ForEach(WorkoutVariant.allCases, id: \.self) { v in Text(v.rawValue).tag(v) }
                    }.pickerStyle(.segmented).disabled(!done.isEmpty)
                    if !done.isEmpty { Hint("Registre esta sessão ou desmarque os exercícios para trocar a modalidade.") }
                }
                Hint(plan.guidance, color: plan.requiresGuidance ? Palette.warning : Palette.muted)
                Hint("Descanso de \(plan.rest) s entre exercícios. Registre somente o que realizou.")
                let items = plan.exercises(variant)
                ForEach(items) { move in
                    Button {
                        if done.contains(move.name) { done.remove(move.name) } else { done.insert(move.name) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: done.contains(move.name) ? "checkmark.circle.fill" : "circle").foregroundStyle(Palette.cyan)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(move.name).font(.headline)
                                Hint(move.dose + " · " + move.instruction)
                                Hint("Alternativa · " + move.alternative)
                            }
                        }.multilineTextAlignment(.leading).padding(13).panel()
                    }.buttonStyle(.plain).accessibilityLabel(move.name)
                }
                CountLine("Tempo real", value: $minutes, range: 0...240, unit: " min")
                CountLine("Dificuldade", value: $difficulty, range: 1...5, unit: "/5")
                Toggle("Senti dor ou desconforto", isOn: $pain).formField()
                if pain { Hint("Pare agora. Procure orientação profissional antes de continuar.", color: Palette.warning) }
                TextField("O que você substituiu?", text: $replacement).formField()
                TextField("Observações da sessão", text: $notes, axis: .vertical).formField()
                ActionButton("Concluir sessão", "checkmark") { save(plan, completed: true) }
                    .disabled(pain || minutes == 0 || done.count != items.count)
                ActionButton("Registrar interrupção", "stop.fill", primary: false) { save(plan, completed: false) }
            }
        }
    }
    private func save(_ plan: WorkoutPlan, completed: Bool) {
        let log = SessionLog(planID: plan.id, variant: variant, completed: completed, minutes: minutes, effort: difficulty,
                             done: done.sorted(), replacement: replacement, discomfort: pain, notes: notes)
        if store.update({ state in
            try state.hub.fitness.record(log)
            state.record(Trace(tool: .fitness, result: .ok, approved: true))
        }) { store.back(); store.notify("Sessão registrada no diário.") }
    }
}
