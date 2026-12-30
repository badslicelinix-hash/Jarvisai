import Foundation
import SwiftUI

extension AssistantStore {
    func job(_ id: UUID) -> ResearchJob? { db.hub.jobs.first { $0.id == id } }

    func requestStudy(_ text: String, minutes: Int, priority: Bool) {
        guard isEnabled(.research) else { notify(AssistantError.disabled.message, warning: true); return }
        #if os(iOS)
        do {
            let proposal = try ResearchJob.plan(text, minutes: minutes)
            guard !db.hub.jobs.contains(where: { !$0.phase.terminal && $0.subject.spokenWords == proposal.subject.spokenWords }) else {
                throw AssistantError.conflict
            }
            guard researchers.count < 2 else { throw AssistantError.noTime }
            let hosts = proposal.steps.contains(where: { $0.role == .technical }) ? "Wikipédia em português e inglês e Crossref" : "Wikipédia em português e Crossref"
            let detail = "\(proposal.subject)\n\n\(minutes) min · \(proposal.cycles) ciclo(s) · \(proposal.steps.count) consultas. Até três consultas paralelas por ciclo. As palavras da busca e suas variações serão enviadas a \(hosts). A consulta não inclui seu perfil ou histórico. O app deve permanecer aberto. Falhas de leitura permitem uma nova tentativa após sua revisão."
            ask("Iniciar pesquisa pública?", detail, action: "Autorizar pesquisa") { [weak self] in
                guard let self, self.isEnabled(.research), self.researchers.count < 2 else { return }
                do {
                    var item = try ResearchJob.plan(text, minutes: minutes)
                    item.priority = priority
                    if self.update({ state in
                        state.hub.jobs.insert(item, at: 0)
                        state.record(Trace(tool: .research, result: .pending, approved: true, disclosure: .publicQuery, runID: item.id))
                    }) {
                        self.researchTopic = ""
                        self.show(.study(item.id))
                        self.launchStudy(item.id, priority: priority)
                    }
                } catch { self.notify(friendlyError(error), warning: true) }
            }
        } catch { notify(friendlyError(error), warning: true) }
        #else
        requireDevice("A pesquisa em rede")
        #endif
    }

    func stopStudy(_ id: UUID, cancel: Bool) {
        researchGenerations[id] = nil
        researchers.removeValue(forKey: id)?.cancel()
        update { state in
            guard let i = state.hub.jobs.firstIndex(where: { $0.id == id }) else { return }
            state.hub.jobs[i].stop(cancel ? .cancelled : .paused, reason: cancel ? "Cancelada pelo usuário." : "Em pausa. O prazo original continua valendo.", at: Date())
            state.record(Trace(tool: .research, result: cancel ? .cancelled : .pending, approved: true, disclosure: .publicQuery, runID: id))
        }
    }

    func pauseStudies() {
        for id in Array(researchers.keys) { stopStudy(id, cancel: false) }
    }

    func resumeStudy(_ id: UUID) {
        #if os(iOS)
        guard isEnabled(.research), researchers.count < 2, let value = job(id) else {
            notify("Revise a permissão ou pause outra pesquisa.", warning: true); return
        }
        ask("Retomar pesquisa?", "Usar as mesmas fontes públicas. O prazo original é \(LocalDate.label(value.deadline)). Consultas com falha poderão ser repetidas uma vez.", action: "Retomar") { [weak self] in
            guard let self, self.isEnabled(.research), self.researchers.count < 2 else { return }
            if self.update({ state in
                guard let i = state.hub.jobs.firstIndex(where: { $0.id == id }) else { throw AssistantError.missing }
                try state.hub.jobs[i].resume(at: Date())
            }) { self.launchStudy(id, priority: value.priority) }
        }
        #endif
    }

    #if os(iOS)
    private func launchStudy(_ id: UUID, priority: Bool) {
        let generation = UUID()
        researchGenerations[id] = generation
        researchers[id] = Task(priority: priority ? .userInitiated : .utility) { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.researchGenerations[id] == generation {
                    self.researchGenerations[id] = nil
                    self.researchers[id] = nil
                }
            }
            while !Task.isCancelled, self.researchGenerations[id] == generation, self.isEnabled(.research),
                  let session = self.job(id), session.phase == .running {
                let now = Date()
                if now >= session.deadline {
                    if self.update({ state in
                        guard let i = state.hub.jobs.firstIndex(where: { $0.id == id }) else { throw AssistantError.stale }
                        state.hub.jobs[i].finish(at: now)
                        let ok = state.hub.jobs[i].phase == .finished
                        state.record(Trace(tool: .research, result: ok ? .ok : .failed, approved: true, disclosure: .publicQuery, runID: id))
                    }) { self.notify("Prazo encerrado. Confira a pesquisa e suas limitações.") }
                    return
                }
                let delay = min(session.nextDate, session.deadline).timeIntervalSince(now)
                if delay > 0 {
                    try? await Task.sleep(nanoseconds: UInt64(min(15, delay) * 1_000_000_000))
                    continue
                }
                guard let cycle = session.currentCycle else { continue }
                let steps = session.steps.filter { $0.cycle == cycle && $0.completed == nil }
                let results = await ResearchCoordinator.execute(steps, deadline: session.deadline)
                guard !Task.isCancelled, self.researchGenerations[id] == generation, self.isEnabled(.research) else { return }
                if !self.update({ state in
                    guard let index = state.hub.jobs.firstIndex(where: { $0.id == id }) else { throw AssistantError.stale }
                    for result in results where result.time <= session.deadline {
                        try state.hub.jobs[index].receive(result.id, values: result.values, error: result.error, at: result.time)
                    }
                    if state.hub.jobs[index].phase == .failed {
                        state.record(Trace(tool: .research, result: .failed, approved: true, disclosure: .publicQuery, runID: id))
                    }
                }) { self.stopStudy(id, cancel: false); return }
            }
        }
    }
    #endif
}

#if os(iOS)
enum ResearchCoordinator {
    struct ResultStep {
        let id: UUID
        var values: [Finding] = []
        var error: AssistantError?
        var time = Date()
    }

    /// Consultas públicas de leitura independentes. Nenhuma chave do Google ou cookie segue para as fontes.
    static func execute(_ steps: [ResearchStep], deadline: Date) async -> [ResultStep] {
        await withTaskGroup(of: ResultStep.self) { group in
            for step in steps.prefix(3) {
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        let remaining = deadline.timeIntervalSinceNow
                        guard remaining > 0.15 else { throw AssistantError.interrupted }
                        let url = try step.role.serviceURL(step.phrase)
                        var request = URLRequest(url: url)
                        request.timeoutInterval = min(remaining, 16)
                        request.setValue("JarvisPlanner/1.2 (iOS; https://github.com/badslicelinix-hash/Jarvisai)", forHTTPHeaderField: "User-Agent")
                        request.setValue("application/json", forHTTPHeaderField: "Accept")
                        let config = GoogleTransport.configuration()
                        config.timeoutIntervalForResource = min(remaining, 20)
                        let session = URLSession(configuration: config, delegate: GoogleTransport(), delegateQueue: nil)
                        defer { session.invalidateAndCancel() }
                        let (data, response) = try await session.data(for: request)
                        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                            throw (response as? HTTPURLResponse)?.statusCode == 429 ? AssistantError.quota : AssistantError.network
                        }
                        try Task.checkCancellation()
                        let values = try ResearchDecoder.decode(data, role: step.role, date: Date())
                        guard !values.isEmpty else { throw AssistantError.noSources }
                        return ResultStep(id: step.id, values: values)
                    } catch { return ResultStep(id: step.id, error: (error as? AssistantError) ?? .network) }
                }
            }
            var output: [ResultStep] = []
            for await result in group { output.append(result) }
            return output.sorted { $0.time < $1.time }
        }
    }
}
#endif
