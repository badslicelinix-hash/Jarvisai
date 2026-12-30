#if os(iOS)
import AppIntents
import Foundation

extension Notification.Name {
    static let jarvisCommand = Notification.Name("app.jarvis.foregroundCommand")
}

/// O App Intent abre o processo do app. A pergunta só vive em RAM até a interface ficar ativa.
@MainActor final class ForegroundCommands {
    enum Request { case toggle, start, stop, summary, ask(String) }
    static let shared = ForegroundCommands()
    private var pending: Request?
    func publish(_ request: Request) {
        pending = request
        NotificationCenter.default.post(name: .jarvisCommand, object: nil)
    }
    func take() -> Request? {
        defer { pending = nil }
        return pending
    }
}

extension AssistantStore {
    func receiveCommand() {
        guard let command = ForegroundCommands.shared.take() else { return }
        switch command {
        case .stop: stopVoice()
        case .toggle:
            if voice.active { stopVoice() }
            else if review == nil { show(.home); startVoice() }
        case .start:
            if !voice.active && review == nil { show(.home); startVoice() }
        case .summary:
            guard review == nil else { return }
            newThread()
            send("Resuma meu dia")
        case .ask(let text):
            guard review == nil else { return }
            newThread()
            send(text)
        }
    }
}

struct ToggleVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "Alternar voz"
    static var description = IntentDescription("Inicia ou encerra a sessão de voz do JARVIS em primeiro plano.")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult {
        ForegroundCommands.shared.publish(.toggle)
        return .result()
    }
}

struct StartVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "Iniciar voz"
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult {
        ForegroundCommands.shared.publish(.start)
        return .result()
    }
}

struct StopVoiceIntent: AppIntent {
    static var title: LocalizedStringResource = "Encerrar voz"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        ForegroundCommands.shared.publish(.stop)
        return .result()
    }
}

struct AskIntent: AppIntent {
    static var title: LocalizedStringResource = "Perguntar"
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Pergunta") var question: String
    @MainActor func perform() async throws -> some IntentResult {
        let clean = try ContentGuard.clean(question, limit: 6000)
        ForegroundCommands.shared.publish(.ask(clean))
        return .result()
    }
}

struct SummaryIntent: AppIntent {
    static var title: LocalizedStringResource = "Resumir meu dia"
    static var description = IntentDescription("Abre um resumo das tarefas e dos projetos locais do JARVIS.")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult {
        ForegroundCommands.shared.publish(.summary)
        return .result()
    }
}

struct JarvisShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ToggleVoiceIntent(), phrases: ["Alternar voz no \(.applicationName)"],
                    shortTitle: "Alternar voz", systemImageName: "waveform")
        AppShortcut(intent: StartVoiceIntent(), phrases: ["Iniciar \(.applicationName)", "Iniciar voz no \(.applicationName)"],
                    shortTitle: "Iniciar voz", systemImageName: "mic")
        AppShortcut(intent: StopVoiceIntent(), phrases: ["Encerrar voz no \(.applicationName)"],
                    shortTitle: "Encerrar voz", systemImageName: "stop.fill")
        AppShortcut(intent: AskIntent(), phrases: ["Perguntar ao \(.applicationName)"],
                    shortTitle: "Perguntar", systemImageName: "bubble.left")
        AppShortcut(intent: SummaryIntent(), phrases: ["Resumir meu dia com o \(.applicationName)"],
                    shortTitle: "Resumir meu dia", systemImageName: "calendar")
    }
}
#endif
