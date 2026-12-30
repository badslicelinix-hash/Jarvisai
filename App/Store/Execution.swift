import Foundation
import SwiftUI

extension AssistantStore {
    func startPlan(_ title: String, operations: [PlanAction], thread: UUID? = nil, agent: Agent? = nil,
                   showDetails: Bool = true, reviewFirst: Bool = false) {
        guard activeRunID == nil, !deviceBusy else {
            notify("Pause ou termine a execução atual antes de iniciar outra.", warning: true)
            return
        }
        do {
            var run = try Run(title: title, operations: operations, thread: thread, agent: agent)
            guard operations.allSatisfy({ isEnabled($0.tool) }) else { throw AssistantError.disabled }
            #if !os(iOS)
            if let device = operations.first(where: { $0.requiresDevice }) {
                let warning = device.tool.title + " requer o app no iPhone. Nenhuma etapa foi executada."
                reportPlanError(warning, thread: thread)
                return
            }
            #endif
            if reviewFirst { run.status = .awaitingApproval }
            if operations.count == 1, let step = run.current,
               step.operation.tool == .storeMemory || step.operation.tool == .readMemory {
                // Uma anotação não deve ser persistida em um plano ainda não autorizado.
                processMemory(step, thread: thread)
                return
            }
            let id = run.id
            guard update({ state in
                state.runs.insert(run, at: 0)
                if state.runs.count > 60, let pos = state.runs.lastIndex(where: { $0.status.terminal }) {
                    state.runs.remove(at: pos)
                }
            }) else { return }
            if showDetails || operations.count > 1 || reviewFirst { show(.run(id)) }
            if !reviewFirst { advance(id) }
        } catch {
            reportPlanError(friendlyError(error), thread: thread)
        }
    }

    private func processMemory(_ step: Step, thread: UUID?) {
        let tool = step.operation.tool
        let decision = Policy.decision(tool, preferences: preferences, privateMode: privateMode)
        guard decision != .deny else { reportPlanError(AssistantError.disabled.message, thread: thread); return }
        let perform = { [weak self] in
            guard let self, self.isEnabled(tool) else { return }
            var result = ""
            let saved = self.update { state in
                result = try TaskOrchestrator.applyLocal(step, to: &state)
                state.record(Trace(tool: tool, result: .ok, approved: decision == .ask))
            }
            if saved {
                if let thread { self.say(result, in: thread, temporaryOnly: true) }
                else { self.notify(result) }
            } else if let thread {
                self.say("Não consegui realizar essa ação. Confira o aviso.", in: thread, temporaryOnly: true)
            }
        }
        if decision == .ask {
            ask(tool.title, step.operation.description, action: "Autorizar", cancel: { [weak self] in
                if let thread { self?.say("Ação cancelada.", in: thread, temporaryOnly: true) }
            }, confirm: perform)
        } else { perform() }
    }

    func run(_ id: UUID) -> Run? { db.runs.first { $0.id == id } }

    func advance(_ id: UUID, approved: UUID? = nil) {
        guard (activeRunID == nil || activeRunID == id), !deviceBusy, var plan = run(id),
              !plan.status.terminal, let step = plan.current else { return }
        do {
            let action = try TaskOrchestrator.prepare(&plan, preferences: preferences, privateMode: privateMode, approvedStep: approved)
            guard replaceRun(plan) else { return }
            switch action {
            case .denied:
                stopRunner(id)
                reportPlanError(AssistantError.disabled.message, thread: plan.thread)
            case .review:
                stopRunner(id)
                if screen != .run(id) { show(.run(id)) }
            case .local:
                activeRunID = id
                finishLocal(plan)
            case .device(_, let operation):
                activeRunID = id
                performDevice(plan: plan, step: step, operation: operation)
            case .finished: stopRunner(id)
            }
        } catch {
            stopRunner(id)
            notify(friendlyError(error), warning: true)
        }
    }

    @discardableResult
    private func replaceRun(_ run: Run) -> Bool {
        update { state in
            guard let i = state.runs.firstIndex(where: { $0.id == run.id }) else { throw AssistantError.missing }
            state.runs[i] = run
        }
    }

    private func finishLocal(_ run: Run) {
        guard let step = run.current else { return }
        var next = run
        var message = ""
        var failure: AssistantError?
        let saved = update { state in
            guard let idx = state.runs.firstIndex(where: { $0.id == run.id }) else { throw AssistantError.stale }
            var transaction = state
            do {
                message = try TaskOrchestrator.applyLocal(step, to: &transaction)
                try TaskOrchestrator.finish(&next, stepID: step.id, result: message)
                state = transaction
            } catch {
                failure = (error as? AssistantError) ?? .storage
                try TaskOrchestrator.fail(&next, stepID: step.id, reason: failure ?? .storage)
            }
            state.runs[idx] = next
            if next.status == .completed && next.steps.count == 1 && next.thread != nil && screen != .run(next.id) {
                state.runs.remove(at: idx)
            }
            state.record(Trace(tool: step.operation.tool, result: failure == nil ? .ok : .failed,
                               approved: step.approved, runID: run.id))
        }
        guard saved else { recoverStorageError(run); return }
        if let failure {
            stopRunner(run.id)
            reportPlanError(failure.message, thread: run.thread)
        } else {
            didFinishStep(next, message: message)
        }
    }

    private func performDevice(plan: Run, step: Step, operation: PlanAction) {
        guard plan.current?.approved == true else {
            deviceResult(plan: plan, step: step, result: .failure(.needsApproval))
            return
        }
        deviceBusy = true
        #if os(iOS)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try operation.validate(now: Date())
                let message = try await self.apple.perform(operation, id: step.id) {
                    self.isEnabled(operation.tool) && self.run(plan.id)?.current?.id == step.id &&
                    self.run(plan.id)?.status == .running && !self.privateMode
                }
                self.deviceResult(plan: plan, step: step, result: .success(message))
            } catch {
                let reason = (error as? AssistantError) ?? .unavailable
                self.deviceResult(plan: plan, step: step, result: .failure(reason))
            }
        }
        #else
        deviceResult(plan: plan, step: step, result: .failure(.unavailable))
        requireDevice(operation.tool.title)
        #endif
    }

    private func deviceResult(plan: Run, step: Step, result: Result<String, AssistantError>) {
        deviceBusy = false
        guard run(plan.id)?.status == .running, run(plan.id)?.current?.id == step.id else {
            stopRunner(plan.id); return
        }
        var next = plan
        var message = ""
        let saved = update { state in
            guard let i = state.runs.firstIndex(where: { $0.id == plan.id }) else { throw AssistantError.stale }
            switch result {
            case .success(let value):
                try TaskOrchestrator.finish(&next, stepID: step.id, result: value)
                message = value
            case .failure(let reason):
                try TaskOrchestrator.fail(&next, stepID: step.id, reason: reason)
                message = reason.message
            }
            state.runs[i] = next
            let ok = next.status != .failed
            state.record(Trace(tool: step.operation.tool, result: ok ? .ok : .failed, approved: true,
                               disclosure: step.operation.disclosure, runID: plan.id))
        }
        guard saved else { recoverStorageError(plan); return }
        if next.status == .failed {
            stopRunner(plan.id)
            reportPlanError(message, thread: plan.thread)
        } else { didFinishStep(next, message: message) }
    }

    private func recoverStorageError(_ run: Run) {
        var paused = run
        TaskOrchestrator.recover(&paused)
        _ = replaceRun(paused)
        stopRunner(run.id)
        notify("Não consegui confirmar a gravação. Confira o destino antes de continuar.", warning: true)
    }

    private func didFinishStep(_ plan: Run, message: String) {
        if plan.status == .completed {
            stopRunner(plan.id)
            let answer = plan.steps.count == 1 ? message : plan.steps.compactMap(\.result).joined(separator: "\n\n")
            if let thread = plan.thread {
                say(answer, in: thread)
            } else { notify(plan.steps.count == 1 ? message : "Rotina concluída.") }
            return
        }
        runner = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, let self, self.activeRunID == plan.id, self.run(plan.id)?.status == .ready else { return }
            self.advance(plan.id)
        }
    }

    func pause(_ id: UUID) {
        guard !deviceBusy else { return }
        stopRunner(id)
        update { state in
            guard let idx = state.runs.firstIndex(where: { $0.id == id }) else { throw AssistantError.missing }
            try TaskOrchestrator.pause(&state.runs[idx])
        }
    }

    func cancelRun(_ id: UUID) {
        guard let current = run(id), !deviceBusy else { return }
        stopRunner(id)
        let saved = update { state in
            guard let idx = state.runs.firstIndex(where: { $0.id == id }) else { throw AssistantError.missing }
            try TaskOrchestrator.cancel(&state.runs[idx])
            if let tool = current.current?.operation.tool {
                state.record(Trace(tool: tool, result: .cancelled, approved: false, runID: id))
            }
        }
        if saved, let thread = current.thread { say("Execução cancelada. Etapas concluídas foram mantidas.", in: thread) }
    }

    private func stopRunner(_ id: UUID) {
        if activeRunID == id {
            runner?.cancel()
            runner = nil
            activeRunID = nil
        }
    }

    private func reportPlanError(_ text: String, thread: UUID?) {
        if let thread { say(text, in: thread) }
        notify(text, warning: true)
    }
}
