#if os(iOS)
import AVFoundation
import Speech
import Foundation
import UIKit

enum ListeningMode { case local, live, meeting }

@MainActor final class VoiceEngine: NSObject, AVSpeechSynthesizerDelegate {
    var stateChanged: ((VoiceStatus) -> Void)?
    var metricsChanged: ((TurnManager.Metrics) -> Void)?
    var heard: ((String, ListeningMode) -> Void)?
    var liveAnswer: ((String, String) -> Void)?
    var failed: ((String, Bool) -> Void)?
    var info: ((String) -> Void)?
    private let audio = AudioIO()
    private let speaker = AVSpeechSynthesizer()
    private var utterance: ObjectIdentifier?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionID = UUID()
    private var sessionID = UUID()
    private var observation: [NSObjectProtocol] = []
    private var launch: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var provider: GeminiProvider?
    private var vault: KeyVault?
    private var client: (any LiveClient)?
    private var manager = TurnManager()
    private var buffer = LiveInputBuffer()
    private var gate = LiveResponseGate()
    private var mode: ListeningMode = .local
    private var settings = Preferences()
    private var recovering = false
    private var running = false
    private var stopped = true
    private var input = ""
    private var stable = ""
    private var output = ""
    private var recent: [AVAudioPCMBuffer] = []
    private var lastLevelUpdate = 0.0
    private var lastPower = 0.0
    private var emptyRestarts = 0
    private var lastFrameTime = 0.0

    var awaitingReply: Bool { manager.phase == .processing && mode == .local && running }
    var isActive: Bool { !stopped }

    override init() {
        super.init()
        speaker.delegate = self
        speaker.usesApplicationAudioSession = true
        audio.onDrained = { [weak self] in self?.completeIfReady() }
    }

    func start(mode: ListeningMode, preferences: Preferences, provider: GeminiProvider, vault: KeyVault) {
        stop()
        self.mode = mode
        self.settings = preferences
        self.provider = provider
        self.vault = vault
        stopped = false
        recovering = false
        manager = TurnManager(timing: preferences.timing)
        let id = sessionID
        publish(preparing: true)
        observeSystem(id)
        launch = Task { @MainActor [weak self] in
            guard let self else { return }
            let microphone = await AVAudioApplication.requestRecordPermission()
            guard self.valid(id) else { return }
            guard microphone else {
                self.fail("Microfone indisponível. Autorize o acesso nos Ajustes do iPhone.")
                return
            }
            if mode != .live {
                let status = await Self.requestSpeech()
                guard self.valid(id) else { return }
                guard status == .authorized else {
                    self.fail("Autorize o Reconhecimento de Fala nos Ajustes ou use o teclado.")
                    return
                }
                guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "pt_BR")),
                      recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
                    self.fail("O reconhecimento de português no aparelho está indisponível. Confira os idiomas instalados ou use o teclado.")
                    return
                }
                self.recognizer = recognizer
            }
            await self.activate(id: id)
        }
    }

    private static func requestSpeech() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { result in continuation.resume(returning: result) }
        }
    }

    private func valid(_ id: UUID) -> Bool { id == sessionID && !stopped && !Task.isCancelled }

    private func activate(id: UUID) async {
        guard valid(id) else { return }
        do {
            if mode == .live {
                guard let provider, let key = try vault?.read() else { throw AssistantError.unauthorized }
                let token = try await provider.liveToken(key: key)
                guard valid(id) else { return }
                let connection = LiveConnection()
                client = connection
                connection.onEvent = { [weak self] event in
                    guard let self, self.valid(id) else { return }
                    self.handle(event)
                }
                connection.onError = { [weak self] problem in
                    guard let self, self.valid(id) else { return }
                    self.disconnect(problem)
                }
                try await connection.connect(preferences: settings, token: token)
                guard valid(id) else { connection.close(); return }
            }
            guard UIApplication.shared.applicationState != .background else { stop(); return }
            manager.start()
            running = true
            if mode != .live { beginRecognition() }
            try audio.start { [weak self] packet in
                guard let self, self.sessionID == id, self.running else { return }
                guard let packet else { self.fail("O iPhone não conseguiu converter o áudio."); return }
                self.consume(packet)
            }
            lastFrameTime = ProcessInfo.processInfo.systemUptime
            installWatchdog(id)
            publish()
        } catch {
            guard valid(id) else { return }
            let detail = friendlyError(error)
            fail(mode == .live ? "Gemini Live não iniciou. " + detail : "Não consegui iniciar o áudio. Verifique o dispositivo e as permissões.")
        }
    }

    private func observeSystem(_ id: UUID) {
        let center = NotificationCenter.default
        observation.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in
                if self?.sessionID == id { self?.fail("O iOS interrompeu o áudio. A captura foi encerrada.") }
            }
        })
        observation.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) ==
                    AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in
                if self?.sessionID == id { self?.fail("Saída de áudio desconectada. Inicie a voz novamente.") }
            }
        })
        observation.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if self?.sessionID == id { self?.fail("O serviço de áudio foi reiniciado pelo iOS.") }
            }
        })
    }

    private func installWatchdog(_ id: UUID) {
        watchdog?.cancel()
        watchdog = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self, self.valid(id), self.running else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if now - self.lastFrameTime > 6 {
                    self.fail("A entrada de áudio parou. Verifique o microfone.")
                    return
                }
                if self.mode == .live && self.gate.expired(at: now) {
                    self.fail("A resposta do Live demorou demais. A sessão foi encerrada sem reenviar a sua fala.")
                    return
                }
            }
        }
    }

    private func beginRecognition(preRoll: Bool = false) {
        endRecognition()
        guard let recognizer, running else { return }
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = true
        next.shouldReportPartialResults = true
        next.addsPunctuation = true
        next.taskHint = .dictation
        let token = recognitionID
        request = next
        recognition = recognizer.recognitionTask(with: next) { [weak self] result, error in
            let phrase = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.recognitionID == token, self.running else { return }
                if let phrase, !phrase.isEmpty {
                    self.input = (self.stable + " " + phrase).trimmed.limited(5000)
                    self.manager.hypothesis(self.input, at: ProcessInfo.processInfo.systemUptime)
                    self.emptyRestarts = 0
                }
                if isFinal || failed {
                    // O Speech costuma produzir finais durante pausas. Mantém o conteúdo pendente.
                    if self.manager.hasSpeech { self.stable = self.input }
                    if failed { self.emptyRestarts += 1 }
                    if self.emptyRestarts > 3 {
                        self.fail("O reconhecimento local foi interrompido. Confira o idioma de ditado.")
                    } else { self.beginRecognition() }
                }
            }
        }
        if preRoll { for frame in recent { next.append(frame) } }
    }

    private func endRecognition() {
        recognitionID = UUID()
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
    }

    private func consume(_ packet: MicConverter.Packet) {
        lastFrameTime = packet.instant
        let previous = manager.phase
        let event = manager.observeFrame(db: packet.level, at: packet.instant)
        if mode != .live {
            recent.append(packet.mono)
            if recent.count > 5 { recent.removeFirst() }
            request?.append(packet.mono)
        }

        if event == .interrupt {
            utterance = nil
            speaker.stopSpeaking(at: .immediate)
            audio.interrupt()
            gate.interrupt()
            output = ""
            input = ""
            stable = ""
            if mode != .live { beginRecognition(preRoll: true) }
        }
        if mode == .live {
            do {
                let data = try buffer.frames(pcm: packet.pcm, event: event)
                try client?.send(data)
            } catch { disconnect(.network); return }
        }
        if event == .submit { submitted() }
        if packet.instant - lastLevelUpdate > 0.085 || previous != manager.phase {
            lastLevelUpdate = packet.instant
            if manager.phase != .speaking {
                lastPower = min(1, max(0, (packet.level + 54.0) / 43.0))
            }
            publish()
        }
    }

    func sendNow() {
        guard running, manager.submit() == .submit else { info?("Ainda não detectei uma fala para enviar."); return }
        if mode == .live {
            do { try client?.send(try buffer.frames(pcm: Data(), event: .submit)) }
            catch { disconnect(.network); return }
        }
        submitted()
        publish()
    }

    private func submitted() {
        if mode == .live {
            gate.start(at: ProcessInfo.processInfo.systemUptime)
            output = ""
            return
        }
        endRecognition()
        let words = input.trimmed
        input = ""
        stable = ""
        recent = []
        if words.isEmpty {
            info?("Não entendi a fala. Pode repetir?")
            manager.replyFinished()
            beginRecognition()
            return
        }
        heard?(words, mode)
        if mode == .meeting, running {
            manager.replyFinished()
            beginRecognition()
        }
    }

    func reply(_ text: String) {
        guard awaitingReply else { return }
        let response = AVSpeechUtterance(string: text)
        response.voice = AVSpeechSynthesisVoice(language: "pt-BR")
        response.rate = Float(max(0.32, min(0.63, settings.speechRate)))
        utterance = ObjectIdentifier(response)
        output = text
        manager.willSpeak()
        speaker.speak(response)
        publish()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.nativeFinished(id) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.nativeFinished(id) }
    }
    private func nativeFinished(_ id: ObjectIdentifier) {
        guard utterance == id, running, mode == .local else { return }
        utterance = nil
        manager.replyFinished()
        lastPower = 0
        output = ""
        recent = []
        beginRecognition()
        publish()
    }

    private func handle(_ event: LiveWire.Event) {
        guard running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        switch event {
        case .ready: break
        case .partial(let text):
            if manager.hasSpeech {
                input = (stable + text).limited(5000)
                manager.hypothesis(input, at: ProcessInfo.processInfo.systemUptime)
            }
        case .transcript(let text):
            guard manager.hasSpeech || gate.awaiting else { return }
            stable = (stable + text).limited(5000)
            input = stable
            manager.hypothesis(input, at: ProcessInfo.processInfo.systemUptime)
        case .reply(let text):
            guard gate.received(at: now) else { return }
            output = (output + text).limited(7000)
        case .sound(let pcm):
            guard !manager.hasSpeech, gate.received(at: now) else { return }
            if manager.phase == .processing { manager.willSpeak() }
            do {
                try audio.play(pcm)
                lastPower = min(1, max(0, (PCMLevel.decibels(pcm) + 55)/48))
            } catch { fail("Não consegui reproduzir a resposta do Live."); return }
        case .interrupted:
            audio.interrupt()
            output = ""
            if !manager.hasSpeech && !gate.ignoringOldFinish {
                gate.interrupt()
                manager.replyFinished()
                stable = ""
                input = ""
            }
        case .finished:
            gate.finish(at: now)
            completeIfReady()
        case .reconnect: disconnect(.network); return
        }
        publish()
    }

    private func completeIfReady() {
        guard running, mode == .live, gate.takeIfDrained(pendingAudio: audio.pendingAudio) else { return }
        liveAnswer?(input.trimmed, output.trimmed)
        manager.replyFinished()
        stable = ""
        input = ""
        output = ""
        lastPower = 0
        publish()
    }

    private func disconnect(_ problem: AssistantError) {
        guard !stopped else { return }
        guard !recovering, problem == .network else { fail("Gemini Live encerrou a sessão. " + problem.message); return }
        recovering = true
        teardown()
        let id = sessionID
        observeSystem(id)
        info?("Conexão perdida. Reconectando sem reenviar áudio anterior…")
        publish(preparing: true)
        launch = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard let self, self.valid(id) else { return }
            await self.activate(id: id)
        }
    }

    private func publish(preparing: Bool = false) {
        if running { metricsChanged?(manager.metrics) }
        stateChanged?(VoiceStatus(phase: manager.phase, listening: running, preparing: preparing,
                                  live: mode == .live, caption: output.isEmpty ? input : output, power: lastPower))
    }

    private func fail(_ reason: String) {
        let remote = mode == .live
        stop()
        failed?(reason, remote)
    }

    func stop() {
        stopped = true
        teardown()
        provider = nil
        vault = nil
        stateChanged?(VoiceStatus())
    }

    private func teardown() {
        sessionID = UUID()
        running = false
        for token in observation { NotificationCenter.default.removeObserver(token) }
        observation = []
        launch?.cancel()
        watchdog?.cancel()
        launch = nil
        watchdog = nil
        endRecognition()
        recognizer = nil
        utterance = nil
        speaker.stopSpeaking(at: .immediate)
        audio.stop()
        client?.close()
        client = nil
        buffer = LiveInputBuffer()
        manager.stop()
        stable = ""
        input = ""
        output = ""
        recent = []
        emptyRestarts = 0
        lastPower = 0
        gate = LiveResponseGate()
    }
}
#endif
