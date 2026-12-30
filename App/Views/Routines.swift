import SwiftUI
import Foundation

struct RoutinesScreen: View {
    @ObservedObject var store: AssistantStore

    var body: some View {
        Page(store, "Rotinas") {
            ActionButton("Criar rotina", "plus") { store.show(.newRoutine) }
            Hint("Inicie uma rotina quando quiser. Ela pausa ao sair do app e pode ser retomada por aqui.")
            let pending = store.db.runs.filter { !$0.status.terminal }
            if !pending.isEmpty {
                Eyebrow("Acompanhar")
                ForEach(pending) { item in runLine(item) }
            }
            if !store.db.routines.isEmpty {
                Eyebrow("Minhas rotinas")
                ForEach(store.db.routines) { routine in
                    HStack {
                        start(routine)
                        SymbolButton("pencil", "Editar rotina") { store.show(.editRoutine(routine.id)) }
                        SymbolButton("trash", "Excluir rotina", tint: Palette.red) {
                            store.ask("Excluir rotina?", routine.name, action: "Excluir", destructive: true) {
                                store.update { $0.routines.removeAll { $0.id == routine.id } }
                            }
                        }
                    }
                }
            }
            Eyebrow("Rotinas prontas")
            ForEach(Routine.builtins) { routine in start(routine) }
            let finished = store.db.runs.filter { $0.status.terminal }
            if !finished.isEmpty {
                Eyebrow("Histórico de execuções")
                ForEach(finished) { item in runLine(item) }
                ActionButton("Limpar histórico", "trash", dangerous: true) {
                    store.ask("Remover histórico?", "Isso apaga os planos concluídos e cancelados. As ações já executadas serão mantidas.",
                              action: "Limpar", destructive: true) {
                        store.update { $0.runs.removeAll { $0.status.terminal } }
                    }
                }
            }
        }
    }

    private func runLine(_ run: Run) -> some View {
        MenuLine(run.status == .completed ? "checkmark.circle" : "clock", run.title,
                 "\(run.status.label) · \(run.cursor)/\(run.steps.count) · \(LocalDate.label(run.created))") {
            store.show(.run(run.id))
        }
    }

    private func start(_ routine: Routine) -> some View {
        let details = routine.operations.map { $0.tool == .createTask ? $0.description : $0.tool.title }.joined(separator: " · ")
        return MenuLine("play.fill", routine.name, details) {
            guard routine.enabled != false else { store.notify("Ative a rotina no editor."); return }
            store.startPlan(routine.name, operations: routine.operations, agent: .routines, reviewFirst: routine.reviewEveryTime == true)
        }
    }
}

struct RoutineBuilder: View {
    @ObservedObject var store: AssistantStore
    var editing: UUID?
    @State private var examples = ""
    @State private var review = true
    @State private var enabled = true
    @State private var name = ""
    @State private var steps: [PlanAction] = []
    @State private var title = ""
    var body: some View {
        Page(store, editing == nil ? "Nova rotina" : "Editar rotina") {
            TextField("Nome da rotina", text: $name).formField()
            TextField("Exemplos de frases, um por linha", text: $examples, axis: .vertical).lineLimit(2...5).formField()
            Toggle("Ativa", isOn: $enabled).formField()
            Toggle("Sempre revisar antes de iniciar", isOn: $review).formField()
            Eyebrow("Adicionar etapa")
            HStack {
                ActionButton("Resumo", primary: false) { add(.overview) }
                ActionButton("Tarefas", primary: false) { add(.tasks(overdue: false)) }
                ActionButton("Projeto", primary: false) { add(.project(nil)) }
            }
            HStack {
                TextField("Criar tarefa com o título", text: $title).formField()
                SymbolButton("plus", "Incluir tarefa", tint: Palette.cyan) {
                    do {
                        let clean = try ContentGuard.clean(title)
                        add(.createTask(title: clean, due: nil, project: nil))
                        title = ""
                    } catch { store.notify(friendlyError(error), warning: true) }
                }
            }
            Eyebrow("Ordem de execução · \(steps.count)/12")
            if steps.isEmpty { Hint("Escolha as ações na ordem em que elas devem ocorrer.") }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack {
                    Text("\(index + 1)").foregroundStyle(Palette.cyan)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.tool.title).font(.subheadline.bold())
                        Text(step.description).font(.caption).foregroundStyle(Palette.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    SymbolButton("xmark", "Remover etapa", filled: false) {
                        if steps.indices.contains(index) { steps.remove(at: index) }
                    }
                }.padding(.leading, 12).padding(.vertical, 5).panel()
            }
            ActionButton("Testar sem executar", "play.fill", primary: false) {
                do {
                    _ = try Run(title: name, operations: steps, agent: .routines)
                    guard steps.allSatisfy({ store.isEnabled($0.tool) }) else { throw AssistantError.disabled }
                    store.notify("Plano válido · \(steps.count) etapa(s). Nenhuma ação executada.")
                } catch { store.notify(friendlyError(error), warning: true) }
            }
            ActionButton("Salvar rotina", "checkmark") {
                guard !steps.isEmpty else { store.notify("Inclua pelo menos uma etapa.", warning: true); return }
                if store.update({ db in
                    let clean = try ContentGuard.clean(name, limit: 80)
                    if db.routines.contains(where: { $0.id != editing && $0.name.normalizedPT == clean.normalizedPT }) { throw AssistantError.conflict }
                    _ = try Run(title: clean, operations: steps, agent: .routines)
                    let phrases = try examples.split(whereSeparator: { $0.isNewline }).prefix(12).map { try ContentGuard.clean(String($0)) }
                    let value = Routine(id: editing ?? UUID(), name: clean, operations: steps, examples: phrases, reviewEveryTime: review, enabled: enabled)
                    if let editing, let idx = db.routines.firstIndex(where: { $0.id == editing }) { db.routines[idx] = value }
                    else { db.routines.append(value) }
                }) { store.back() }
            }
        }.onAppear {
            guard let editing, let previous = store.db.routines.first(where: { $0.id == editing }) else { return }
            name = previous.name
            steps = previous.operations
            examples = (previous.examples ?? []).joined(separator: "\n")
            enabled = previous.enabled != false
            review = previous.reviewEveryTime != false
        }
    }
    private func add(_ step: PlanAction) {
        guard steps.count < 12 else { store.notify("Limite de 12 etapas por rotina.", warning: true); return }
        steps.append(step)
    }
}

struct RunScreen: View {
    @ObservedObject var store: AssistantStore
    let id: UUID
    var body: some View {
        Page(store, "Execução") {
            if let run = store.run(id) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(run.title).font(.title3.bold())
                    HStack {
                        Text(run.status.label).foregroundStyle(run.status == .failed ? Palette.warning : Palette.cyan)
                        Spacer()
                        Text("\(run.cursor)/\(run.steps.count)").foregroundStyle(Palette.muted)
                    }.font(.subheadline)
                    ProgressView(value: run.progress).tint(Palette.cyan)
                }.padding(17).panel()
                if let step = run.current, !run.status.terminal {
                    if step.uncertain {
                        Hint("Confira o destino no iPhone. Para evitar duplicação, encerre este plano e só crie outro se a ação não tiver ocorrido.", color: Palette.warning)
                    } else if run.status == .awaitingApproval {
                        reviewStep(step, run)
                    } else if run.status == .paused || run.status == .failed || run.status == .draft {
                        ActionButton(run.status == .failed ? "Revisar e tentar novamente" : "Retomar", "play.fill") {
                            store.advance(id)
                        }
                    } else if !store.deviceBusy {
                        ActionButton("Pausar", "pause.fill", primary: false) { store.pause(id) }
                    } else {
                        Hint("Aguardando o retorno do iPhone. Uma gravação já iniciada pode terminar.")
                    }
                    if !store.deviceBusy {
                        ActionButton("Cancelar execução", "xmark", dangerous: true) { store.cancelRun(id) }
                    }
                }
                Eyebrow("Etapas do plano")
                ForEach(run.steps) { step in
                    stepCard(step, current: run.current?.id == step.id && !run.status.terminal)
                }
                if run.status.terminal {
                    if run.thread != nil {
                        ActionButton("Voltar à conversa", "bubble.left") {
                            if let thread = run.thread { store.openThread(thread) }
                        }
                    }
                    ActionButton("Ver rotinas", primary: false) { store.show(.routines, reset: true) }
                }
            } else { Hint("Não há mais etapas em andamento.") }
        }
    }

    @ViewBuilder private func reviewStep(_ step: Step, _ run: Run) -> some View {
        let tool = step.operation.tool
        let planReview = run.steps.count > 1 && !run.reviewed && store.preferences.autonomy == .controlled
        let detail = tool.descriptor
        VStack(alignment: .leading, spacing: 9) {
            Text(planReview ? "Revise o plano abaixo" : "Autorizar " + tool.title.lowercased() + "?").font(.headline)
            Text(step.operation.description).font(.body).fixedSize(horizontal: false, vertical: true)
            if planReview { Hint("O plano continuará pelas etapas locais permitidas. As demais pedem nova autorização.") }
            Hint(detail.permission + " · " + detail.verification)
            if step.operation.requiresDevice { Hint("Destino: " + step.operation.disclosure.rawValue, color: Palette.warning) }
        }.padding(15).panel(edge: Palette.cyan.opacity(0.45))
        ActionButton(planReview ? "Autorizar e iniciar" : "Autorizar etapa", "checkmark") {
            store.advance(id, approved: step.id)
        }
    }

    private func stepCard(_ step: Step, current: Bool) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: step.result != nil ? "checkmark.circle.fill" : current ? "play.fill" : "circle")
                .foregroundStyle(step.result != nil ? Palette.mint : current ? Palette.cyan : Palette.muted)
                .frame(width: 19, height: 19)
            VStack(alignment: .leading, spacing: 6) {
                Text(step.operation.tool.title).font(.headline)
                Hint(step.operation.description)
                if let answer = step.result { Text(answer).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                if let error = step.failure { Hint(error, color: Palette.warning) }
                if step.attempts > 0 { Text("Tentativas: \(step.attempts)").font(.caption2).foregroundStyle(Palette.muted) }
            }
        }.padding(15).panel()
    }
}
