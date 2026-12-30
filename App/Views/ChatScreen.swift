import Foundation
import SwiftUI

struct ConversationsScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var search = ""
    var matches: [Conversation] {
        guard store.preferences.categories.contains(.conversation) else { return [] }
        if search.trimmed.isEmpty { return store.db.conversations }
        let query = search.normalizedPT
        let ids = Set(store.db.messages.filter { $0.text.normalizedPT.contains(query) }.map(\.thread))
        return store.db.conversations.filter { ids.contains($0.id) }
    }

    var body: some View {
        Page(store, "Conversas") {
            ActionButton("Nova conversa", "plus") { store.newThread() }
            if !store.temporary.isEmpty || store.working != nil {
                MenuLine("bubble.left", "Conversa em andamento", "Mensagens temporárias nesta sessão") {
                    store.show(.chat)
                }
            }
            if !store.preferences.categories.contains(.conversation) {
                EmptyBlock("lock", "Histórico desativado", "A conversa atual fica disponível até você iniciar outra. Ajuste essa preferência em Memória.")
            } else if store.db.messages.isEmpty {
                EmptyBlock("bubble.left", "Seu histórico começa aqui", "Escreva uma pergunta ou escolha um dos comandos locais abaixo.")
                Eyebrow("Experimente")
                ForEach(LocalRouter.suggestions, id: \.self) { item in
                    MenuLine("arrow.up.right", item) { store.newThread(open: false); store.send(item) }
                }
            } else {
                TextField("Buscar nas mensagens", text: $search).formField()
                if matches.isEmpty { Hint("Nenhuma mensagem encontrada.") }
                ForEach(matches) { conversation in
                    HStack(spacing: 4) {
                        Button { store.openThread(conversation.id) } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(conversation.title).font(.body.weight(.medium)).lineLimit(2)
                                Text(LocalDate.label(conversation.last)).font(.caption).foregroundStyle(Palette.muted)
                            }.frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                .multilineTextAlignment(.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        SymbolButton("trash", "Apagar conversa", tint: Palette.muted, filled: false) {
                            store.deleteThread(conversation.id)
                        }
                    }.padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 10).panel()
                }
            }
        }
    }
}

struct ChatScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        VStack(spacing: 0) {
            TopBar(store, store.preferences.name) {
                SymbolButton("plus", "Nova conversa") { store.newThread() }
            }
            HStack {
                Circle().fill(Palette.mint).frame(width: 6, height: 6)
                Text(store.cloudLabel)
                Text("·")
                Text(store.preferences.mode.rawValue)
                Spacer()
                if !store.preferences.categories.contains(.conversation) || store.privateMode {
                    Text("Temporária")
                }
            }.font(.caption).foregroundStyle(Palette.muted).padding(.horizontal, 23).padding(.bottom, 10)
            transcript
            if let suggestion = store.taskSuggestion {
                ActionButton("Revisar tarefa sugerida", "checkmark.circle", primary: false) {
                    store.taskSuggestion = nil
                    store.startPlan("Sugestão do Gemini", operations: [.createTask(title: suggestion, due: nil, project: nil)],
                                    thread: store.thread, reviewFirst: true)
                }.padding(.horizontal, 18)
            }
            ComposerBar(store: store, home: false)
                .padding(.horizontal, 16).padding(.vertical, 12)
        }
    }

    private var transcript: some View {
        let list = store.conversation
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 14) {
                    if list.isEmpty {
                        Emblem().frame(width: 60, height: 60).padding(.top, 34)
                        Text("Por onde começamos?").font(.title3.bold()).padding(.bottom, 12)
                        ForEach(LocalRouter.suggestions, id: \.self) { text in
                            MenuLine("arrow.up.right", text) { store.send(text) }
                        }
                        if !store.cloudEnabled {
                            MenuLine("link", "Conectar o Gemini", "Para perguntas abertas e pesquisa") { store.show(.setup) }
                        }
                    }
                    ForEach(list) { message in
                        MessageView(store: store, item: message).id(message.id)
                    }
                    if let work = store.working {
                        HStack {
                            ProgressView().tint(Palette.cyan)
                            Text(work.rawValue + "…").foregroundStyle(Palette.muted)
                            Spacer()
                        }.font(.subheadline)
                    }
                    Color.clear.frame(height: 4).id("latest")
                }.padding(.horizontal, 17).padding(.top, 10).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }.onAppear { if !list.isEmpty { proxy.scrollTo("latest", anchor: .bottom) } }
                .onChange(of: list.last?.id) { _, _ in proxy.scrollTo("latest", anchor: .bottom) }
        }
    }
}

struct MessageView: View {
    @ObservedObject var store: AssistantStore
    let item: Message

    var body: some View {
        let mine = item.speaker == .person
        HStack {
            if mine { Spacer(minLength: 28) }
            VStack(alignment: .leading, spacing: 9) {
                if !mine {
                    HStack(spacing: 8) {
                        Emblem().frame(width: 21, height: 21)
                        Text(item.origin.rawValue).font(.caption.weight(.semibold)).foregroundStyle(Palette.cyan)
                        if store.temporary.contains(where: { $0.id == item.id }) {
                            Text("· Temporária").font(.caption2).foregroundStyle(Palette.muted)
                        }
                    }
                }
                Text(verbatim: item.text).font(.body).foregroundStyle(Palette.bright)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                #if os(iOS)
                if let suggestions = item.searchSuggestions, !suggestions.isEmpty {
                    SearchSuggestions(html: suggestions).frame(maxWidth: .infinity).frame(height: 122)
                }
                #endif
                if !item.sources.isEmpty {
                    SourceList(sources: item.sources, at: item.time)
                }
                HStack {
                    Text(LocalDate.time(item.time)).font(.caption2).foregroundStyle(Palette.muted)
                    if !mine {
                        Spacer()
                        if store.preferences.categories.contains(.knowledge) {
                            SymbolButton("bookmark", "Salvar como nota", tint: Palette.cyan, filled: false) { store.saveMessage(item) }
                        }
                        #if os(iOS)
                        if !store.privateMode && item.origin != .research {
                            ShareLink(item: item.text + item.sources.map { "\n" + $0.link }.joined()) {
                                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                            }.accessibilityLabel("Compartilhar resposta")
                        }
                        #endif
                    }
                }.frame(minHeight: mine ? 14 : 38)
            }.frame(maxWidth: mine ? nil : .infinity, alignment: .leading)
                .padding(.horizontal, 15).padding(.top, 13).padding(.bottom, mine ? 12 : 3)
                .panel(radius: 18, color: mine ? Palette.blue.opacity(0.23) : Palette.card,
                       edge: mine ? Palette.blue.opacity(0.33) : Palette.line.opacity(0.7))
        }.padding(.trailing, mine ? 0 : 20)
    }
}

struct SourceList: View {
    let sources: [Source]
    let at: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Fontes · consulta em " + LocalDate.label(at)).font(.caption).foregroundStyle(Palette.muted)
            ForEach(sources) { source in
                if let url = source.safeURL {
                    Link(destination: url) {
                        HStack(alignment: .top) {
                            Image(systemName: "link")
                            Text(source.title).underline().multilineTextAlignment(.leading)
                        }.font(.subheadline).foregroundStyle(Palette.cyan)
                    }
                }
            }
        }
    }
}
