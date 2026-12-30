#if os(iOS)
import Foundation
import SwiftUI

extension AssistantStore {
    func bindVoice() {
        microphone.metricsChanged = { [weak self] counters in
            if self?.voiceMetrics != counters { self?.voiceMetrics = counters }
        }
        microphone.stateChanged = { [weak self] status in
            guard let self else { return }
            let opened = !self.voice.listening && status.listening
            self.voice = status
            if opened {
                self.update { db in
                    db.record(Trace(tool: status.live ? .geminiLive : .localVoice, result: .ok, approved: true,
                                    disclosure: status.live ? .audio : .none))
                }
            }
        }
        microphone.heard = { [weak self] phrase, mode in
            guard let self else { return }
            if mode == .meeting {
                guard self.meetingText.count + phrase.count < 28_000 else {
                    self.stopVoice()
                    self.notify("Limite da transcrição atingido. Revise o texto antes de continuar.", warning: true)
                    return
                }
                self.meetingText += (self.meetingText.isEmpty ? "" : "\n") + phrase
            } else {
                self.send(phrase, fromVoice: true)
                if self.microphone.awaitingReply {
                    self.microphone.reply("Confira o resultado na tela.")
                }
            }
        }
        microphone.liveAnswer = { [weak self] prompt, answer in
            guard let self, self.preferences.categories.contains(.conversation), !self.privateMode else { return }
            let thread = self.thread
            if !prompt.isEmpty && !ContentGuard.privateText(prompt) {
                self.append(Message(thread: thread, speaker: .person, text: prompt, origin: .live))
            }
            if !answer.isEmpty && !ContentGuard.privateText(answer) {
                self.append(Message(thread: thread, speaker: .assistant, text: answer, origin: .live))
            }
        }
        microphone.info = { [weak self] message in self?.notify(message, warning: true) }
        microphone.failed = { [weak self] message, remote in
            guard let self else { return }
            self.meetingMode = false
            self.update { db in
                db.record(Trace(tool: remote ? .geminiLive : .localVoice, result: .failed, approved: true,
                                disclosure: remote ? .audio : .none))
            }
            if remote && self.isEnabled(.localVoice) {
                self.ask("Voz ao vivo indisponível", message + "\n\nVocê pode usar comandos locais com reconhecimento e síntese de voz no aparelho.",
                         action: "Usar voz local") { [weak self] in self?.activateVoice(.local) }
            } else { self.notify(message, warning: true) }
        }
    }

    func startVoice() {
        guard !voice.active && working == nil, !deviceBusy else { notify("Aguarde a operação atual."); return }
        if cloudEnabled && preferences.useLive {
            guard isEnabled(.geminiLive) else {
                notify("O Gemini Live foi desativado nas ferramentas.", warning: true); return
            }
            ask("Iniciar Gemini Live?", "O áudio do microfone será enviado ao Google até você encerrar ou sair do app. Pode haver cobrança de API. Em caso de falha, farei uma tentativa de reconexão. As conversas ao vivo não executam ações no iPhone.",
                action: "Conectar e falar") { [weak self] in self?.activateVoice(.live) }
        } else { activateVoice(.local) }
    }

    func activateVoice(_ mode: ListeningMode) {
        let remote = mode == .live
        guard !voice.active, isEnabled(remote ? .geminiLive : .localVoice),
              !remote || (cloudEnabled && preferences.useLive) else {
            notify(AssistantError.disabled.message, warning: true)
            return
        }
        meetingMode = mode == .meeting
        if mode != .meeting { show(.home) }
        microphone.start(mode: mode, preferences: preferences, provider: google, vault: vault)
    }
}
#endif
