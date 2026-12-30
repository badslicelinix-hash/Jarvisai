import Foundation
import SwiftUI

extension AssistantStore {
    func applyStyle(_ value: VisualStyle, manual: Bool = false, undo: Bool = false) {
        let policy = Policy.decision(.appearance, preferences: preferences, privateMode: privateMode)
        guard policy != .deny else { notify(AssistantError.disabled.message, warning: true); return }
        let previous = db.hub.style
        let action = { [weak self] in
            guard let self, self.isEnabled(.appearance) else { return }
            if self.update({ db in
                guard db.hub.style == previous else { throw AssistantError.stale }
                if undo { guard db.hub.previousStyle == value else { throw AssistantError.stale } }
                if previous != value { db.hub.previousStyle = undo ? nil : previous }
                db.hub.style = value
                db.record(Trace(tool: .appearance, result: .ok, approved: manual || policy == .ask))
            }) { self.notify("Aparência aplicada · " + value.name) }
        }
        if policy == .ask && !manual {
            ask("Alterar aparência?", value.name + " · núcleo " + value.core.rawValue, action: "Aplicar", confirm: action)
        } else { action() }
    }

    /// Atalhos, voz local e texto usam as mesmas intenções. Nenhum dado de página ou documento entra aqui.
    func handle(_ intent: AssistantIntent, text: String, target: UUID, fromVoice: Bool) throws {
        var response = ""
        var destination: Screen?
        var temporaryOnly = false
        func require(_ tool: Tool) throws { if !isEnabled(tool) { throw AssistantError.disabled } }
        switch intent {
        case .theme(let value):
            try require(.appearance)
            applyStyle(value)
            response = db.hub.style == value ? "Tema atual · " + value.name + ". Para voltar, diga “desfazer aparência”." : "Confira a alteração de aparência na tela."
        case .undoTheme:
            try require(.appearance)
            if let previous = db.hub.previousStyle {
                applyStyle(previous, undo: true)
                response = db.hub.style == previous ? "Aparência anterior restaurada." : "Confira a alteração na tela."
            } else { response = "Não há mudança de aparência para desfazer." }
        case .home(let adjustment, let words):
            try require(.lights)
            lightDraft = adjustment
            lightQuery = words
            destination = .lights
            response = "Revise as lâmpadas e a cena. Nenhum comando foi enviado."
            temporaryOnly = true
        case .planner:
            try require(.planner)
            destination = .planner
            response = "Seu Planner está aberto."
        case .plannerDay(let date):
            try require(.planner)
            response = db.plannerDay(on: date)
            temporaryOnly = true
        case .event(let event):
            try require(.planner)
            pendingEvent = event
            destination = .event(nil)
            response = "Confira o título e a duração do novo compromisso antes de salvar."
            temporaryOnly = true
        case .reorganize:
            try require(.planner)
            let proposal = db.hub.calendar.reorganize(from: Date())
            if proposal.changes.isEmpty { response = "Não encontrei uma mudança segura para os próximos sete dias. Confira o Planner." }
            else {
                pendingSchedule = proposal
                destination = .planReview
                response = "Encontrei \(proposal.changes.count) alteração(ões) para você avaliar. A agenda continua como estava."
            }
        case .week:
            try require(.planner)
            try require(.fitness)
            try require(.readProjects)
            try require(.readTasks)
            response = db.weeklyReview(now: Date())
            temporaryOnly = true
        case .workout, .trainingStatus:
            try require(.fitness)
            temporaryOnly = true
            if intent == .trainingStatus {
                let diary = db.hub.fitness
                response = "\(diary.sessions.filter(\.completed).count) sessões concluídas em \(diary.sessions.count) registros. " + diary.feedback
            } else {
                destination = .fitness
                response = "Abra seu plano de treino para verificar as modalidades e os registros."
            }
        case .challenge(let id):
            try require(.readProjects)
            destination = .weekly(id)
            response = "Confira o desafio e os critérios antes de aprovar."
        case .simulation, .money, .expenses:
            try require(.finance)
            temporaryOnly = true
            if intent == .expenses {
                // A leitura em voz alta de valores privados também exige confirmação.
                if fromVoice { response = "Confira o resumo financeiro na tela."; destination = .finance }
                else { response = db.hub.ledger.report() }
            } else {
                destination = intent == .simulation ? .simulation : .finance
                response = "A análise é local. O JARVIS não movimenta dinheiro."
            }
        case .jobs, .research:
            try require(.research)
            if case .research(let topic, let minutes) = intent {
                researchTopic = topic
                researchDuration = minutes
                response = "Revise o tema, o prazo e as fontes antes de iniciar a pesquisa."
            } else {
                response = "\(db.hub.jobs.filter { $0.phase == .running }.count) pesquisa(s) em execução. Consulte os resultados no painel."
            }
            destination = .research
            temporaryOnly = true
        case .routine(let key):
            guard let routine = db.routines.first(where: { $0.id == key && $0.enabled != false }) else { throw AssistantError.missing }
            append(Message(thread: target, speaker: .person, text: text))
            startPlan(routine.name, operations: routine.operations, thread: target, agent: .routines,
                      reviewFirst: routine.reviewEveryTime != false)
            return
        case .profile:
            try require(.profile)
            destination = .profile
            response = "Confira as informações do seu perfil."
            temporaryOnly = true
        case .clarify(let prompt): response = prompt
        }
        append(Message(thread: target, speaker: .person, text: text), temporaryOnly: temporaryOnly)
        say(response, in: target, temporaryOnly: temporaryOnly)
        if let destination { show(destination) }
    }

    func scheduleReview(_ proposal: PlanningProposal) {
        pendingSchedule = proposal
        show(.planReview)
    }

    func acceptSchedule(_ value: PlanningProposal) {
        guard isEnabled(.planner), pendingSchedule == value else { notify(AssistantError.stale.message, warning: true); return }
        if update({ state in
            try state.hub.calendar.approve(value)
            state.record(Trace(tool: .planner, result: .ok, approved: true))
        }) {
            pendingSchedule = nil
            pendingEvent = nil
            selectedDate = value.changes.first?.after.start ?? Date()
            show(.calendar, reset: true)
            notify("Calendário atualizado.")
        }
    }

    func newEvent(at date: Date) {
        let c = Calendar.current
        let suggested = c.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        let when = c.isDateInToday(date) && suggested <= Date() ? Date().addingTimeInterval(3600) : suggested
        pendingEvent = PlannerEvent(title: "", start: when)
        show(.event(nil))
    }
}
