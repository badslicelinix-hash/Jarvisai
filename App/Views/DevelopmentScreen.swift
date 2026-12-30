import SwiftUI
import Foundation

struct DevelopmentScreen: View {
    @ObservedObject var store: AssistantStore
    let id: UUID
    @State private var settings: ProjectSpec
    init(_ store: AssistantStore, id: UUID) {
        self.store = store; self.id = id
        _settings = State(initialValue: store.db.projects.first { $0.id == id }?.technical ?? ProjectSpec())
    }
    var body: some View {
        Page(store, "Projeto técnico") {
            if let project = store.db.projects.first(where: { $0.id == id }) {
                Text(project.name).font(.title2.bold())
                MenuLine("flag", "Desafio semanal", "Propor, ajustar, aprovar e revisar") { store.show(.weekly(id)) }
                Picker("Tipo de projeto", selection: $settings.kind) {
                    ForEach(ProjectKind.allCases, id: \.self) { kind in Text(kind.rawValue).tag(kind) }
                }.pickerStyle(.menu).formField()
                TextField("Descrição do projeto", text: $settings.summary, axis: .vertical).formField()
                TextField("Linguagem, engine, framework e ferramentas", text: $settings.stack, axis: .vertical).formField()
                TextField("Repositório HTTPS", text: $settings.repository).formField()
                Picker("Experiência", selection: $settings.level) {
                    ForEach(["Iniciante", "Intermediário", "Avançado"], id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu).formField()
                CountLine("Por semana", value: $settings.hours, range: 0...80, unit: "h")
                DatePicker("Início", selection: $settings.start, displayedComponents: .date).formField()
                Toggle("Prazo final", isOn: Binding(get: { settings.due != nil }, set: { flag in
                    settings.due = flag ? settings.start.addingTimeInterval(28*86400) : nil
                })).formField()
                if settings.due != nil {
                    DatePicker("Prazo", selection: Binding(get: { settings.due ?? settings.start }, set: { settings.due = $0 }), displayedComponents: .date).formField()
                }
                ActionButton("Salvar detalhes", "checkmark") { save([]) }
                ActionButton("Propor marcos e etapas", "list.bullet", primary: false) {
                    var copy = project
                    copy.technical = settings
                    let pieces = DevelopmentPlanner.breakdown(copy)
                    let missing = pieces.filter { t in !store.db.projectTasks(id).contains(where: { $0.title.spokenWords == t.title.spokenWords }) }
                    guard missing.count == pieces.count else { store.notify("Já existem etapas desse roteiro. Confira o projeto."); return }
                    let details = pieces.map { $0.title + "\n" + ($0.spec?.criterion ?? "") }.joined(separator: "\n\n")
                    store.ask("Adicionar quatro marcos?", "Os detalhes técnicos serão salvos. Cada etapa depende da anterior.\n\n" + details, action: "Aprovar marcos") { save(pieces) }
                }
                if let url = Source(title: "", link: settings.repository).safeURL { Link("Abrir repositório", destination: url) }
            }
        }
    }
    private func save(_ items: [TodoItem]) {
        guard store.isEnabled(.createProject), items.isEmpty || store.isEnabled(.createTask) else {
            store.notify(AssistantError.disabled.message, warning: true); return
        }
        if store.update({ state in
            try settings.validate()
            guard let i = state.projects.firstIndex(where: { $0.id == id }) else { throw AssistantError.missing }
            state.projects[i].technical = settings
            for t in items { try DevelopmentPlanner.validateChain(t, tasks: state.tasks); state.tasks.append(t) }
            state.noteProject(id, items.isEmpty ? "Detalhes técnicos atualizados" : "Quatro marcos aprovados")
            state.record(Trace(tool: .createProject, result: .ok, approved: true))
        }) { store.back() }
    }
}

struct WeeklyScreen: View {
    @ObservedObject var store: AssistantStore
    let id: UUID
    @State private var draft: Challenge?
    @State private var result = ChallengeResult.partial
    @State private var notes = ""
    var body: some View {
        Page(store, "Desafio semanal") {
            if let project = store.db.projects.first(where: { $0.id == id }) {
                let tasks = store.db.projectTasks(id)
                let previous = project.cycles ?? []
                Text(project.name).font(.title2.bold())
                Hint("\(tasks.filter(\.done).count) de \(tasks.count) etapas completas · \(project.technical?.hours ?? 4) h por semana")
                if let open = previous.first, open.result == .open {
                    Text(open.title).font(.headline)
                    Hint(open.test, color: Palette.bright)
                    Hint("Tempo estimado · \(open.minutes) min")
                    if store.isEnabled(.planner) {
                        ActionButton("Reservar horário no Planner", "calendar", primary: false) {
                            let e = PlannerEvent(title: open.title.limited(140), category: .code, start: Date().addingTimeInterval(3600),
                                                 minutes: open.minutes, source: .plan, relationship: open.id)
                            store.pendingEvent = e
                            store.show(.event(nil))
                        }
                    }
                    Eyebrow("Revisão")
                    Picker("Resultado", selection: $result) {
                        ForEach([ChallengeResult.partial, .difficult, .done, .easy], id: \.self) { v in Text(v.rawValue).tag(v) }
                    }.pickerStyle(.menu).formField()
                    TextField("Evidência, dificuldade ou bloqueio", text: $notes, axis: .vertical).formField()
                    Hint("O registro do desafio mantém as tarefas independentes. Confira o critério da etapa antes de marcá-la no projeto.")
                    ActionButton("Registrar revisão", "checkmark") {
                        guard store.isEnabled(.createProject) else { store.notify(AssistantError.disabled.message, warning: true); return }
                        if store.update({ db in try db.reviewChallenge(open.id, project: id, result: result, evidence: notes) }) { notes = "" }
                    }
                } else if draft != nil {
                    proposal
                } else if tasks.contains(where: { !$0.done }) {
                    ActionButton("Gerar proposta da semana", "flag") {
                        do { draft = try DevelopmentPlanner.challenge(project: project, tasks: tasks) }
                        catch { store.notify(friendlyError(error), warning: true) }
                    }
                } else {
                    Hint("Adicione uma etapa ao projeto para desbloquear o próximo desafio.")
                    MenuLine("plus", "Adicionar etapa") { store.show(.createTask(id)) }
                }
                Eyebrow("Marcos e pendências")
                ForEach(tasks) { task in
                    let ready = DevelopmentPlanner.ready(task, in: tasks)
                    MenuLine(task.done ? "checkmark.circle" : ready ? "circle" : "lock", task.title,
                             (task.spec?.milestone ?? "Etapa") + " · " + (task.done ? "Concluída" : ready ? "Disponível" : "Aguarda dependência")) {
                        store.show(.editTask(task.id))
                    }
                }
                if !previous.isEmpty {
                    Eyebrow("Ciclos anteriores")
                    ForEach(previous) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            Hint(DayText.label(item.accepted) + " · " + item.result.rawValue)
                            if !item.evidence.isEmpty { Hint(item.evidence) }
                        }.padding(13).panel()
                    }
                }
            }
        }
    }
    @ViewBuilder private var proposal: some View {
        if let value = draft {
            Hint(value.reason, color: Palette.cyan)
            TextField("Desafio", text: Binding(get: { draft?.title ?? "" }, set: { draft?.title = $0 }), axis: .vertical).formField()
            TextField("Critério de conclusão", text: Binding(get: { draft?.test ?? "" }, set: { draft?.test = $0 }), axis: .vertical).formField()
            CountLine("Estimativa", value: Binding(get: { draft?.minutes ?? 30 }, set: { draft?.minutes = $0 }), range: 5...600, unit: " min", step: 5)
            ActionButton("Aprovar desafio", "checkmark") { decide(value, true) }
            ActionButton("Rejeitar", primary: false) { decide(value, false) }
        }
    }
    private func decide(_ value: Challenge, _ approve: Bool) {
        guard store.isEnabled(.createProject) else { store.notify(AssistantError.disabled.message, warning: true); return }
        if store.update({ db in try db.addChallenge(value, to: id, approve: approve) }) { draft = nil }
    }
}
