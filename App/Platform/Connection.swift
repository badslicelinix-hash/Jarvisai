#if os(iOS)
import Foundation
import Network

final class NetworkState {
    private let monitor = NWPathMonitor()
    func observe(_ report: @escaping @MainActor (Bool) -> Void) {
        monitor.pathUpdateHandler = { path in
            let accessible = path.status == .satisfied
            Task { @MainActor in report(accessible) }
        }
        monitor.start(queue: DispatchQueue(label: "app.jarvis.connectivity"))
    }
    deinit { monitor.cancel() }
}

extension AssistantStore {
    func testGoogle(replacement: String, model: String, liveModel: String, voice: String) {
        guard !privateMode, !blockedByStorage, isEnabled(.checkKey) else { notify(AssistantError.disabled.message, warning: true); return }
        guard !self.voice.active, working == nil else { return }
        guard GeminiWire.validModel(model), GeminiWire.validModel(liveModel) else {
            notify(AssistantError.badModel.message, warning: true); return
        }
        let candidate: String
        let previous: String?
        do {
            previous = try vault.read()
            candidate = replacement.isEmpty ? (previous ?? "") : replacement
        } catch { notify(AssistantError.storage.message, warning: true); return }
        guard !candidate.isEmpty, candidate.count < 512, candidate.utf8.allSatisfy({ (33...126).contains($0) }) else {
            notify("Informe uma chave válida no campo protegido.", warning: true)
            return
        }
        let job = UUID()
        currentJob = job
        working = .testing
        pendingJob = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.endJob(job) }
            do {
                try await self.google.validate(key: candidate, model: model)
                guard !Task.isCancelled, self.currentJob == job, !self.privateMode, self.isEnabled(.checkKey) else { return }
                if candidate != previous { try self.vault.save(candidate) }
                let saved = self.update { state in
                    state.preferences.model = model
                    state.preferences.liveModel = liveModel
                    state.preferences.voice = voice
                    state.preferences.useGemini = true
                    state.hub.lastKeyTest = Date()
                    state.record(Trace(tool: .checkKey, result: .ok, approved: true, disclosure: .validation))
                }
                if !saved {
                    if candidate != previous {
                        if let previous { try self.vault.save(previous) }
                        else { try self.vault.erase() }
                    }
                    throw AssistantError.storage
                }
                self.keyAvailable = true
                self.notify("Modelo de texto validado. O Live será verificado ao iniciar a voz.")
            } catch {
                guard self.currentJob == job && !Task.isCancelled else { return }
                self.keyAvailable = (try? self.vault.read()) != nil
                self.update { $0.record(Trace(tool: .checkKey, result: .failed, approved: true, disclosure: .validation)) }
                self.notify(friendlyError(error), warning: true)
            }
        }
    }

    func forgetKey() {
        ask("Apagar a chave local?", "A conexão será desligada. Para revogar a chave também no Google, acesse o AI Studio.",
            action: "Apagar chave", destructive: true) { [weak self] in
            guard let self else { return }
            self.stopVoice()
            self.cancelJob()
            do {
                try self.vault.erase()
                self.keyAvailable = false
                if self.update({ db in
                    db.preferences.useGemini = false
                    db.hub.lastKeyTest = nil
                    db.preferences.useLive = false
                    db.preferences.shareHistory = false
                    db.preferences.shareMemory = false
                }) { self.notify("Chave apagada do aparelho.") }
            } catch { self.notify(AssistantError.storage.message, warning: true) }
        }
    }
}
#endif
