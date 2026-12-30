import Foundation
import SwiftUI

struct MemoryScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var search = ""
    @State private var showControls = false
    private var matches: [Memory] {
        let enabled = store.preferences.categories
        if search.trimmed.isEmpty { return store.db.memories.filter { enabled.contains($0.kind) }.sorted { $0.time > $1.time } }
        return store.db.matching(search)
    }

    var body: some View {
        Page(store, "Memória") {
            ActionButton("Nova memória", "plus") { store.noteDraft = nil; store.show(.note(nil)) }
            MenuLine("slider.horizontal.3", "Categorias", "O que guardar e usar no aparelho") { showControls.toggle() }
            if showControls {
                Hint("Desativar oculta os registros e interrompe o uso da categoria. Os dados existentes podem ser apagados separadamente.")
                ForEach(MemoryKind.allCases) { kind in
                    VStack(alignment: .leading, spacing: 5) {
                        Toggle(kind.rawValue, isOn: Binding(
                            get: { store.preferences.categories.contains(kind) },
                            set: { store.setCategory(kind, allowed: $0) }
                        ))
                        Hint(kind.explanation)
                    }.padding(14).panel()
                }
                Hint("Tarefas, planos e decisões inseridos por você têm registros próprios. Desativar Atividade ou Projetos interrompe o registro automático de metadados e mudanças.")
            }
            Eyebrow("Notas salvas")
            TextField("Buscar na memória", text: $search).formField()
            if matches.isEmpty {
                EmptyBlock("bookmark", "Nenhuma memória encontrada", "Salve uma preferência, uma decisão ou uma resposta. Você escolhe o que pode entrar no contexto do Gemini.")
            }
            ForEach(matches) { memory in
                Button { store.show(.note(memory.id)) } label: {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(memory.kind.rawValue.uppercased()).font(.caption2.bold()).foregroundStyle(Palette.cyan)
                            Spacer()
                            Text(memory.shareable ? "Compartilhável" : "Só local").font(.caption).foregroundStyle(Palette.muted)
                        }
                        Text(memory.label).font(.headline)
                        Text(memory.text).font(.subheadline).foregroundStyle(Palette.muted).lineLimit(3)
                    }.multilineTextAlignment(.leading).padding(16).panel().contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            MenuLine("lock", "Privacidade e dados", "Exportar, apagar ou abrir uma sessão privada") { store.show(.privacy) }
        }
    }
}

struct MemoryEditor: View {
    @ObservedObject var store: AssistantStore
    let id: UUID?
    @State private var draft: Memory
    init(_ store: AssistantStore, id: UUID?) {
        self.store = store
        self.id = id
        let existing = store.db.memories.first { $0.id == id }
        _draft = State(initialValue: existing ?? store.noteDraft ?? Memory(kind: .personal, label: "", text: ""))
    }
    var body: some View {
        Page(store, id == nil ? "Nova memória" : "Editar memória") {
            Picker("Categoria", selection: $draft.kind) {
                Text("Pessoal").tag(MemoryKind.personal)
                Text("Conhecimento").tag(MemoryKind.knowledge)
            }.pickerStyle(.segmented)
            Eyebrow("Assunto")
            TextField("Exemplo: meu café", text: $draft.label).formField()
            Eyebrow("Conteúdo")
            TextField("Informação que você quer guardar", text: $draft.text, axis: .vertical).lineLimit(4...20).formField()
            Hint("Use um assunto único. Se a informação mudar, edite a mesma nota. Evite senhas, documentos pessoais e chaves.")
            if !draft.sources.isEmpty { SourceList(sources: draft.sources, at: draft.time) }
            if !store.privateMode {
                Toggle("Permitir como contexto do Gemini", isOn: $draft.shareable).formField()
                Hint("Também é necessário ativar o envio de memórias nas integrações e confirmar a consulta.")
            }
            ActionButton("Salvar memória", "checkmark") {
                guard store.isEnabled(.storeMemory) || (!store.preferences.disabled.contains(.storeMemory) && draft.kind == .knowledge) else {
                    store.notify(AssistantError.disabled.message, warning: true); return
                }
                draft.time = Date()
                if store.update({ db in
                    try db.saveMemory(draft, replacing: id)
                    db.record(Trace(tool: .storeMemory, result: .ok, approved: true))
                }) {
                    store.back()
                    store.notify("Memória salva.")
                }
            }
            if let id {
                ActionButton("Excluir memória", "trash", dangerous: true) {
                    store.ask("Excluir memória?", "Esta nota e as referências dela serão removidas. Mensagens e arquivos de origem são independentes.",
                              action: "Excluir", destructive: true) {
                        if store.update({ $0.memories.removeAll { $0.id == id } }) { store.back() }
                    }
                }
            }
        }
    }
}
