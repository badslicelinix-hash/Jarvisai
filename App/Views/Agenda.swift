import Foundation
import SwiftUI

struct AgendaScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var selection = 0
    @State private var search = ""
    private var visible: [TodoItem] {
        let now = Date()
        return store.db.tasks.filter { item in
            let matches = search.trimmed.isEmpty || item.title.normalizedPT.contains(search.normalizedPT)
            if selection == 1 { return matches && !item.done && (item.due.map { Calendar.current.isDateInToday($0) } ?? false) }
            if selection == 2 { return matches && item.overdue(now) }
            return matches && (selection == 3 ? item.done : !item.done)
        }.sorted(by: TodoItem.before)
    }

    var body: some View {
        Page(store, "Agenda") {
            ActionButton("Nova tarefa", "plus") { store.show(.createTask(nil)) }
            MenuLine("calendar", "JARVIS Planner", "Agenda própria, treinos e semana") { store.show(.planner) }
            MenuLine("calendar", "Calendário e Lembretes", "Consultar ou criar no iPhone") { store.show(.apple) }
            Eyebrow("Tarefas locais")
            Picker("Exibir", selection: $selection) {
                Text("A fazer").tag(0)
                Text("Hoje").tag(1)
                Text("Atrasadas").tag(2)
                Text("Feitas").tag(3)
            }.pickerStyle(.segmented)
            if store.db.tasks.count > 4 {
                TextField("Buscar tarefas", text: $search).formField()
            }
            if visible.isEmpty {
                EmptyBlock("checkmark.circle", ["Nenhuma tarefa pendente", "Dia livre por aqui", "Tudo em dia", "Nenhuma tarefa concluída"][selection],
                    search.isEmpty ? "Crie uma tarefa, defina uma data ou vincule uma etapa a um projeto." : "Experimente outro termo de busca.")
            } else {
                ForEach(visible) { task in TaskLine(store: store, item: task) }
            }
            if store.ephemeral { Hint("Nesta sessão, as tarefas ficam apenas na memória.").padding(.top, 2) }
        }
    }
}

struct TaskLine: View {
    @ObservedObject var store: AssistantStore
    let item: TodoItem
    var body: some View {
        HStack(spacing: 4) {
            SymbolButton(item.done ? "checkmark.circle.fill" : "circle", item.done ? "Reabrir tarefa" : "Concluir tarefa",
                         tint: item.done ? Palette.mint : Palette.cyan, filled: false) { store.toggleTask(item.id) }
            Button { store.show(.editTask(item.id)) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.body.weight(.medium)).strikethrough(item.done)
                            .foregroundStyle(item.done ? Palette.muted : Palette.bright)
                        if let due = item.due {
                            let late = item.overdue(Date())
                            Text(LocalDate.label(due) + (late ? " · Atrasada" : ""))
                                .font(.caption).foregroundStyle(late ? Palette.warning : Palette.muted)
                        }
                        if let project = store.db.projects.first(where: { $0.id == item.projectID }) {
                            Text(project.name).font(.caption).foregroundStyle(Palette.cyan)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if item.priority && !item.done { Image(systemName: "flag.fill").font(.caption).foregroundStyle(Palette.warning) }
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.muted)
                }.multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(.vertical, 9).padding(.leading, 5).padding(.trailing, 15).panel()
    }
}

struct TaskEditor: View {
    @ObservedObject var store: AssistantStore
    @State private var draft: TodoItem
    @State private var dated: Bool
    @State private var date: Date
    @State private var spec: TaskSpec
    let existing: Bool

    init(_ store: AssistantStore, item: TodoItem? = nil, project: UUID? = nil) {
        self.store = store
        existing = item != nil
        _draft = State(initialValue: item ?? TodoItem(title: "", projectID: project))
        _date = State(initialValue: item?.due ?? Date().addingTimeInterval(3600))
        _dated = State(initialValue: item?.due != nil)
        _spec = State(initialValue: item?.spec ?? TaskSpec())
    }
    var body: some View {
        Page(store, existing ? "Editar tarefa" : "Nova tarefa") {
            Eyebrow("Título")
            TextField("O que precisa ser feito?", text: $draft.title).formField().accessibilityLabel("Título da tarefa")
            Toggle("Alta prioridade", isOn: $draft.priority).formField()
            Toggle("Definir prazo", isOn: $dated).formField()
            if dated {
                DatePicker("Prazo", selection: $date, displayedComponents: [.date, .hourAndMinute])
                    .environment(\.locale, Locale(identifier: "pt_BR")).formField()
                Hint("O prazo fica na agenda local. Para receber um aviso, use a opção de notificação depois de salvar.")
            }
            if !store.db.projects.isEmpty {
                Eyebrow("Projeto")
                Picker("Projeto", selection: $draft.projectID) {
                    Text("Sem projeto").tag(UUID?.none)
                    ForEach(store.db.projects) { project in Text(project.name).tag(Optional(project.id)) }
                }.pickerStyle(.menu).formField()
            }
            if let key = draft.projectID {
                Eyebrow("Planejamento da etapa")
                TextField("Marco", text: $spec.milestone).formField()
                TextField("Critério de conclusão", text: $spec.criterion, axis: .vertical).formField()
                CountLine("Estimativa", value: $spec.minutes, range: 5...600, unit: " min", step: 5)
                CountLine("Semana", value: $spec.week, range: 1...52)
                Picker("Depende de", selection: $spec.dependsOn) {
                    Text("Sem dependência").tag(UUID?.none)
                    ForEach(store.db.projectTasks(key).filter { $0.id != draft.id }) { other in
                        Text(other.title).tag(Optional(other.id))
                    }
                }.pickerStyle(.menu).formField()
                TextField("Notas da etapa", text: $spec.notes, axis: .vertical).formField()
                TextField("Evidência da entrega", text: $spec.evidence, axis: .vertical).formField()
            }
            ActionButton(existing ? "Salvar alterações" : "Criar tarefa", "checkmark") {
                draft.spec = draft.projectID == nil ? nil : spec
                draft.due = dated ? date : nil
                store.editTask(draft, existing: existing)
            }
            if existing {
                if let saved = store.db.tasks.first(where: { $0.id == draft.id }), let when = saved.due, when > Date() {
                    ActionButton("Avisar no prazo salvo", "bell", primary: false) {
                        store.startPlan("Aviso de tarefa", operations: [.notification(when)])
                    }
                }
                ActionButton("Excluir tarefa", "trash", dangerous: true) { store.deleteTask(draft) }
            }
        }
    }
}
