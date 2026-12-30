import SwiftUI
import Foundation

struct ProjectsScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var search = ""
    var filtered: [Project] {
        store.db.projects.filter { search.trimmed.isEmpty || $0.name.normalizedPT.contains(search.normalizedPT) }
            .sorted { $0.updated > $1.updated }
    }
    var body: some View {
        Page(store, "Projetos") {
            ActionButton("Novo projeto", "plus") { store.show(.createProject) }
            if store.db.projects.isEmpty {
                EmptyBlock("folder", "Tudo começa com um objetivo", "Divida um projeto em etapas e registre as decisões para retomar de onde parou.")
            } else {
                if store.db.projects.count > 3 { TextField("Buscar por nome", text: $search).formField() }
                Eyebrow("Atualizados recentemente")
                ForEach(filtered) { project in
                    Button { store.show(.project(project.id)) } label: {
                        ProjectCard(project: project, tasks: store.db.projectTasks(project.id))
                    }.buttonStyle(.plain)
                }
                if filtered.isEmpty { Hint("Nenhum projeto com esse nome.") }
            }
        }
    }
}

struct ProjectCard: View {
    let project: Project
    let tasks: [TodoItem]
    var body: some View {
        let count = tasks.filter { $0.done }.count
        let fraction = tasks.isEmpty ? 0.0 : Double(count) / Double(tasks.count)
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Image(systemName: "folder").foregroundStyle(Palette.cyan)
                Text(project.name).font(.headline).lineLimit(2)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Palette.muted)
            }
            HStack {
                Text(project.status.rawValue).foregroundStyle(project.status == .done ? Palette.mint : Palette.muted)
                Spacer()
                Text("\(count)/\(tasks.count) etapas").foregroundStyle(Palette.cyan)
            }.font(.caption.weight(.medium))
            ProgressView(value: fraction).tint(Palette.cyan)
            if let task = tasks.first(where: { !$0.done }) {
                Hint("A seguir: " + task.title)
            } else if !project.goal.isEmpty { Hint(project.goal) }
        }.multilineTextAlignment(.leading).padding(17).panel().contentShape(Rectangle())
    }
}

struct ProjectEditor: View {
    @ObservedObject var store: AssistantStore
    @State private var draft: Project
    let existing: Bool

    init(_ store: AssistantStore, project: Project? = nil) {
        self.store = store
        existing = project != nil
        _draft = State(initialValue: project ?? Project(name: "", goal: ""))
    }

    var body: some View {
        Page(store, existing ? "Editar projeto" : "Novo projeto") {
            Eyebrow("Nome")
            TextField("Nome do projeto", text: $draft.name).formField()
            Eyebrow("Objetivo")
            TextField("Qual resultado você quer alcançar?", text: $draft.goal, axis: .vertical)
                .lineLimit(2...8).formField()
            if existing {
                Eyebrow("Situação")
                Picker("Situação", selection: $draft.status) {
                    ForEach(ProjectStatus.allCases) { status in Text(status.rawValue).tag(status) }
                }.pickerStyle(.menu).formField()
            }
            ActionButton(existing ? "Salvar alterações" : "Criar projeto", "checkmark") { store.saveProject(draft, existing: existing) }
            if existing { ActionButton("Excluir projeto", "trash", dangerous: true) { store.deleteProject(draft) } }
        }
    }
}

struct ProjectDetail: View {
    @ObservedObject var store: AssistantStore
    let id: UUID
    @State private var text = ""
    @State private var category = 0
    @State private var allHistory = false

    private var project: Project? { store.db.projects.first { $0.id == id } }
    var body: some View {
        Page(store, project?.name ?? "Projeto") {
            if let p = project {
                let tasks = store.db.projectTasks(id)
                Button { store.show(.editProject(id)) } label: {
                    ProjectCard(project: p, tasks: tasks)
                }.buttonStyle(.plain).accessibilityLabel("Editar projeto")
                if !p.goal.isEmpty && tasks.contains(where: { !$0.done }) { Hint(p.goal) }
                if let next = tasks.first(where: { !$0.done }) {
                    ActionButton("Continuar próxima etapa", "arrow.right") { store.show(.editTask(next.id)) }
                }
                Eyebrow("Etapas")
                ForEach(tasks) { item in TaskLine(store: store, item: item) }
                ActionButton("Adicionar etapa", "plus", primary: tasks.isEmpty) { store.show(.createTask(id)) }
                MenuLine("chevron.left.forwardslash.chevron.right", "Projeto técnico", "Tecnologias, marcos e dependências") { store.show(.engineering(id)) }
                MenuLine("flag", "Desafio semanal", p.cycles?.first?.title ?? "Proposta com critério verificável") { store.show(.weekly(id)) }
                Eyebrow("Registros")
                Picker("Tipo de registro", selection: $category) {
                    Text("Decisão").tag(0)
                    Text("Referência").tag(1)
                }.pickerStyle(.segmented)
                TextField(category == 0 ? "O que foi decidido?" : "Nome de arquivo ou link HTTPS", text: $text, axis: .vertical)
                    .lineLimit(1...6).formField()
                ActionButton(category == 0 ? "Registrar decisão" : "Vincular referência", "plus", primary: false) {
                    let saved = store.update { db in
                        guard let i = db.projects.firstIndex(where: { $0.id == id }) else { throw AssistantError.missing }
                        let value = try ContentGuard.clean(text, limit: 1100)
                        if category == 0 { db.noteProject(id, value, decision: true) }
                        else {
                            db.projects[i].references.insert(value, at: 0)
                            db.noteProject(id, "Referência adicionada")
                        }
                    }
                    if saved { text = "" }
                }
                if !p.references.isEmpty {
                    Eyebrow("Arquivos e links")
                    ForEach(Array(p.references.indices), id: \.self) { i in
                        let value = p.references[i]
                        HStack {
                            if let url = Source(title: "", link: value).safeURL {
                                Link(value, destination: url).lineLimit(2)
                            } else { Text(value).font(.subheadline) }
                            Spacer()
                            SymbolButton("trash", "Remover referência", tint: Palette.red, filled: false) {
                                store.ask("Remover referência?", value, action: "Remover", destructive: true) {
                                    store.update { db in
                                        guard let pos = db.projects.firstIndex(where: { $0.id == id }),
                                              let ref = db.projects[pos].references.firstIndex(of: value) else { throw AssistantError.missing }
                                        db.projects[pos].references.remove(at: ref)
                                    }
                                }
                            }
                        }.padding(.leading, 14).panel()
                    }
                }
                Eyebrow("Histórico")
                if p.log.isEmpty { Hint("Nenhum registro neste projeto.") }
                ForEach(Array(p.log.prefix(allHistory ? p.log.count : 5))) { event in
                    HStack(alignment: .top, spacing: 12) {
                        Circle().fill(event.decision ? Palette.cyan : Palette.line).frame(width: 8, height: 8).padding(.top, 5)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(LocalDate.label(event.time) + (event.decision ? " · Decisão" : ""))
                                .font(.caption).foregroundStyle(Palette.muted)
                            Text(event.text).font(.subheadline)
                        }
                    }.padding(.vertical, 4)
                }
                if p.log.count > 5 {
                    ActionButton(allHistory ? "Ver menos" : "Ver tudo", primary: false) { allHistory.toggle() }
                }
            } else { Hint("Este projeto foi removido.") }
        }
    }
}
