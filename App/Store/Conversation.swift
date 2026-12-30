import Foundation
import SwiftUI

extension AssistantStore {
    func newThread(open: Bool = true) {
        thread = UUID()
        composer = ""
        temporary = []
        taskSuggestion = nil
        if open { show(.chat) }
    }

    func openThread(_ id: UUID) {
        thread = id
        composer = ""
        temporary = []
        taskSuggestion = nil
        show(.chat)
    }

    func deleteThread(_ id: UUID) {
        ask("Apagar conversa?", "As mensagens desta conversa serão removidas do aparelho. Tarefas e memórias salvas separadamente serão mantidas.",
            action: "Apagar", destructive: true) { [weak self] in
            guard let self else { return }
            if self.thread == id { self.stopVoice(); self.cancelJob(); self.newThread(open: false) }
            if self.update({ $0.messages.removeAll { $0.thread == id } }), self.screen == .chat { self.back() }
        }
    }

    func append(_ message: Message, temporaryOnly: Bool = false) {
        if temporaryOnly || !preferences.categories.contains(.conversation) || ContentGuard.privateText(message.text) {
            temporary.append(message)
            if temporary.count > 100 { temporary.removeFirst(temporary.count - 100) }
        } else if !update({ $0.append(message) }) {
            temporary.append(message)
        }
    }

    func say(_ text: String, in target: UUID, origin: Origin = .local, sources: [Source] = [],
             remoteContext: Bool = false, temporaryOnly: Bool = false, suggestions: String? = nil) {
        let message = Message(thread: target, speaker: .assistant, text: text,
                              origin: origin, sources: sources, remoteContext: remoteContext, searchSuggestions: suggestions)
        append(message, temporaryOnly: temporaryOnly)
        #if os(iOS)
        if target == thread && voice.listening && !voice.live && !meetingMode && microphone.awaitingReply {
            microphone.reply(text.limited(1100))
        }
        #endif
    }

    /// Só entradas originadas pelo usuário chegam ao roteador. Respostas de IA nunca voltam como comandos.
    func send(_ raw: String, fromVoice: Bool = false) {
        guard review == nil else { notify("Responda à confirmação aberta antes de enviar outro comando."); return }
        guard working == nil else { notify("Aguarde a resposta ou interrompa a consulta."); return }
        do {
            let text = try ContentGuard.clean(raw, limit: 6000)
            if let intent = try IntentCenter.route(text, db: db) {
                composer = ""
                taskSuggestion = nil
                if !fromVoice { show(.chat) }
                try handle(intent, text: text, target: thread, fromVoice: fromVoice)
                return
            }
            let route = try LocalRouter.route(text, db: db)
            let target = thread
            composer = ""
            taskSuggestion = nil
            if !fromVoice { show(.chat) }
            let question = Message(thread: target, speaker: .person, text: text)
            switch route {
            case .say(let result), .needsInput(let result):
                append(question)
                say(result, in: target)
            case .plan(let title, let ops):
                let confidential = ops.contains { [.storeMemory, .readMemory].contains($0.tool) }
                append(question, temporaryOnly: confidential)
                startPlan(title, operations: ops, thread: target, showDetails: false)
                #if os(iOS)
                if fromVoice && (review != nil || screen != .home) && microphone.awaitingReply {
                    microphone.reply("Confira a solicitação na tela.")
                }
                #endif
            case .cloud(let prompt, let research):
                guard !fromVoice else {
                    append(question, temporaryOnly: true)
                    say("Estou usando a voz local. Para conversar com o Gemini, ative o Live ou envie a pergunta por texto.",
                        in: target, temporaryOnly: true)
                    return
                }
                guard cloudEnabled else {
                    append(question)
                    let reason = privateMode ? "A sessão privada funciona sem acesso à nuvem." :
                      "O Gemini está desligado. Você pode ativá-lo em Mais › Integrações."
                    say(reason + "\n\n" + LocalRouter.help, in: target)
                    return
                }
                guard isEnabled(research ? .research : .gemini) else { throw AssistantError.disabled }
                let query = try AIQuery.make(text: prompt, db: db, thread: target, research: research)
                requestRemote(query, target: target)
            }
        } catch {
            notify(friendlyError(error), warning: true)
            #if os(iOS)
            if fromVoice { microphone.reply(friendlyError(error)) }
            #endif
        }
    }

    func requestRemote(_ query: AIQuery, target: UUID) {
        let isFile = query.document != nil || query.image != nil
        let tool: Tool = isFile ? .analyzeFile : query.research ? .research : .gemini
        guard cloudEnabled, isEnabled(tool) else { notify("Ative a integração e a permissão correspondentes.", warning: true); return }
        guard working == nil else { return }
        if online == false { notify(AssistantError.network.message, warning: true); return }
        var detail = "O Google receberá a pergunta abaixo. Pode haver cobrança. Nos serviços gratuitos, o Google pode usar o conteúdo para melhorar produtos. Não envie informações confidenciais."
        if isFile {
            detail += query.image == nil ? "\n\nTambém será enviado o trecho revisado (\(query.document?.count ?? 0) caracteres)." :
                "\n\nTambém será enviada a imagem exibida. Confira se não há dados sensíveis."
        } else if query.research { detail += "\n\nA Busca Google pode manter a consulta e os resultados por 30 dias. O resultado ficará temporário no app, salvo se você guardar uma nota." }
        if !query.history.isEmpty || !query.memories.isEmpty {
            detail += "\n\nContexto adicional: \(query.history.count) mensagens e \(query.memories.count) memórias."
            for item in query.memories { detail += "\n• " + item.label }
        }
        if !query.profile.isEmpty { detail += "\n\nPerfil incluído\n" + query.profile.joined(separator: "\n") }
        detail += "\n\n" + query.text
        ask(tool.title, detail, action: "Enviar ao Google", cancel: { [weak self] in
            self?.composer = query.text
        }) { [weak self] in
            guard let self, self.cloudEnabled, self.isEnabled(tool), self.working == nil, self.thread == target else { return }
            #if os(iOS)
            self.runRemote(query, tool: tool, target: target)
            #else
            self.requireDevice("A conexão com o Google")
            #endif
        }
    }

    #if os(iOS)
    private func runRemote(_ query: AIQuery, tool: Tool, target: UUID) {
        let isFile = tool == .analyzeFile
        let disclosure: Disclosure = isFile ? .document : query.research ? .search :
            (query.history.isEmpty && query.memories.isEmpty && query.profile.isEmpty ? .prompt : .context)
        let job = UUID()
        currentJob = job
        working = query.research ? .searching : .thinking
        show(.chat)
        let question = Message(thread: target, speaker: .person, text: query.text, origin: .gemini, remoteContext: !isFile && !query.research)
        append(question, temporaryOnly: isFile || query.research)
        pendingJob = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.endJob(job) }
            do {
                guard let key = try self.vault.read() else { throw AssistantError.unauthorized }
                let response = try await self.google.generate(query, key: key)
                guard self.currentJob == job && !Task.isCancelled else { return }
                self.say(response.text, in: target, origin: query.research ? .research : .gemini, sources: response.sources,
                         remoteContext: !isFile && !query.research && response.proposedTask == nil, temporaryOnly: isFile || query.research,
                         suggestions: response.searchSuggestions)
                if target == self.thread { self.taskSuggestion = response.proposedTask }
                self.update { $0.record(Trace(tool: tool, result: .ok, approved: true, disclosure: disclosure)) }
            } catch {
                guard self.currentJob == job && !Task.isCancelled else { return }
                self.say(friendlyError(error), in: target, temporaryOnly: true)
                self.update { $0.record(Trace(tool: tool, result: .failed, approved: true, disclosure: disclosure)) }
            }
        }
    }
    #endif

    func endJob(_ job: UUID) {
        if currentJob == job {
            working = nil
            pendingJob = nil
            currentJob = nil
        }
    }

    func cancelJob() {
        currentJob = nil
        pendingJob?.cancel()
        pendingJob = nil
        working = nil
    }

    func saveMessage(_ message: Message) {
        let name = message.origin == .research ? "Pesquisa" : "Nota"
        noteDraft = Memory(kind: .knowledge, label: name + " · " + LocalDate.label(message.time),
                           text: message.text, sources: message.sources)
        show(.note(nil))
    }
}
