import Foundation
import SwiftUI
#if os(iOS)
import UIKit
import UserNotifications
#endif

enum Screen: Hashable {
    case home, conversations, chat, agenda, projects, more
    case routines, integrations, settings, privacy, memory, log, abilities
    case project(UUID), run(UUID), createTask(UUID?), editTask(UUID), createProject, editProject(UUID)
    case note(UUID?), newRoutine, apple, attachments, shortcuts, meeting, setup
    case profile, theme, planner, calendar, availability, event(UUID?), planReview, revisions
    case fitness, physicalProfile, builder, workout, exerciseLibrary
    case engineering(UUID), weekly(UUID), editRoutine(UUID)
    case finance, statement, simulation, lights, spotify, research, study(UUID), alerts, location
}

struct Review {
    let title: String
    let detail: String
    let action: String
    let destructive: Bool
    let confirm: () -> Void
    let cancel: () -> Void
}

struct Notice: Identifiable {
    let id = UUID()
    let text: String
    var warning = false
}

struct VoiceStatus: Equatable {
    var phase: TurnManager.Phase = .idle
    var listening = false
    var preparing = false
    var live = false
    var caption = ""
    var power = 0.0
    var active: Bool { preparing || listening }
}

enum WorkKind: String { case thinking = "Pensando", searching = "Pesquisando", executing = "Executando", testing = "Validando" }

@MainActor final class AssistantStore: ObservableObject {
    @Published private(set) var db = Workspace() {
        didSet { Palette.style = db.hub.style }
    }
    @Published var pendingSchedule: PlanningProposal?
    @Published var pendingEvent: PlannerEvent?
    @Published var selectedDate = Date()
    @Published var lightDraft = LightAdjustment()
    @Published var lightQuery = ""
    @Published var researchTopic = ""
    @Published var researchDuration = 10
    var researchers: [UUID: Task<Void, Never>] = [:]
    var researchGenerations: [UUID: UUID] = [:]
    @Published private(set) var path: [Screen] = [.home]
    @Published private(set) var privateMode = false
    @Published var review: Review?
    @Published var notice: Notice?
    @Published var composer = ""
    @Published var thread = UUID()
    @Published var temporary: [Message] = []
    @Published var voice = VoiceStatus()
    @Published var voiceMetrics: TurnManager.Metrics?
    @Published var working: WorkKind?
    @Published var keyAvailable = false
    @Published var online: Bool?
    @Published var blockedByStorage = false
    @Published var taskSuggestion: String?
    @Published var noteDraft: Memory?
    @Published var activeRunID: UUID?
    @Published var deviceBusy = false
    @Published var highlightTaskID: UUID?
    var pendingJob: Task<Void, Never>?
    var runner: Task<Void, Never>?
    var currentJob: UUID?
    private var original: Workspace?
    private var toastTimer: Task<Void, Never>?

    #if os(iOS)
    var repository: DeviceRepository?
    let vault = KeyVault()
    let google = GeminiProvider(transport: GoogleTransport())
    let apple = AppleServices()
    let microphone = VoiceEngine()
    let connection = NetworkState()
    var lastCommandID: UUID?
    @Published var agendaItems: [AppleItem] = []
    @Published var reminderItems: [AppleItem] = []
    @Published var meetingText = ""
    @Published var meetingMode = false
    @Published var inspected: SharedContent?
    @Published var inspecting = false
    @Published var fileGeneration = UUID()
    var documentJob: Task<SharedContent, Error>?
    #endif

    var screen: Screen { path.last ?? .home }
    var preferences: Preferences { db.preferences }
    var cloudEnabled: Bool { keyAvailable && preferences.useGemini && !privateMode }
    var conversation: [Message] {
        let base = preferences.categories.contains(.conversation) ? db.messages + temporary : temporary
        return base.filter { $0.thread == thread }.sorted { $0.time < $1.time }
    }
    var cloudLabel: String {
        if privateMode { return "Privado" }
        if online == false { return "Sem rede" }
        if voice.live && voice.listening { return "Live" }
        if cloudEnabled { return "Gemini" }
        return "Local"
    }
    var ephemeral: Bool {
        #if os(iOS)
        return privateMode || blockedByStorage
        #else
        return true
        #endif
    }

    init() {
        #if os(iOS)
        restore()
        connection.observe { [weak self] available in self?.online = available }
        bindVoice()
        #endif
    }

    #if os(iOS)
    func restore() {
        do {
            let testing = ProcessInfo.processInfo.arguments.contains("-jarvis-ui-test")
            let target = try DeviceRepository(memoryOnly: testing)
            var value = try target.read()
            for i in value.hub.jobs.indices where value.hub.jobs[i].phase == .running {
                value.hub.jobs[i].stop(.paused, reason: "Execução interrompida ao fechar o aplicativo.", at: Date())
            }
            for i in value.runs.indices { TaskOrchestrator.recover(&value.runs[i]) }
            if !value.runs.isEmpty || !value.hub.jobs.isEmpty { try target.write(value) }
            db = value
            repository = target
            blockedByStorage = false
            if !testing { keyAvailable = (try? vault.read()) != nil }
        } catch {
            blockedByStorage = true
            repository = nil
            notice = Notice(text: "Não foi possível abrir os dados. Base preservada. Modo temporário.", warning: true)
        }
    }
    #endif

    func show(_ destination: Screen, reset: Bool = false) {
        notice = nil
        if destination == .home { path = [.home] }
        else if reset { path = [.home, destination] }
        else if screen != destination { path.append(destination) }
    }

    func back() {
        notice = nil
        #if os(iOS)
        if screen == .attachments { discardFile() }
        #endif
        if path.count > 1 { path.removeLast() } else { path = [.home] }
        noteDraft = nil
    }

    func notify(_ text: String, warning: Bool = false) {
        let entry = Notice(text: text, warning: warning)
        notice = entry
        toastTimer?.cancel()
        toastTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: warning ? 7_000_000_000 : 3_600_000_000)
            guard !Task.isCancelled, self?.notice?.id == entry.id else { return }
            self?.notice = nil
        }
    }

    func ask(_ title: String, _ detail: String, action: String = "Confirmar", destructive: Bool = false,
             cancel: @escaping () -> Void = {}, confirm: @escaping () -> Void) {
        guard review == nil else { return }
        review = Review(title: title, detail: detail, action: action,
                        destructive: destructive, confirm: confirm, cancel: cancel)
    }

    func answer(_ granted: Bool) {
        let item = review
        review = nil
        if granted { item?.confirm() } else { item?.cancel() }
    }

    func requireDevice(_ feature: String) {
        notify("\(feature) requer o app instalado no iPhone. A prévia usa apenas dados temporários.", warning: true)
    }

    func isEnabled(_ tool: Tool) -> Bool {
        Policy.decision(tool, preferences: preferences, privateMode: privateMode) != .deny
    }

    @discardableResult
    func update(_ edit: (inout Workspace) throws -> Void) -> Bool {
        do {
            var next = db
            try edit(&next)
            #if os(iOS)
            if !privateMode && !blockedByStorage {
                guard let repository else { throw AssistantError.storage }
                try repository.write(next)
            }
            #endif
            db = next
            return true
        } catch {
            notify(friendlyError(error), warning: true)
            return false
        }
    }

    func preference<T>(_ path: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { self.db.preferences[keyPath: path] }, set: { value in
            self.update { $0.preferences[keyPath: path] = value }
        })
    }

    func setCategory(_ kind: MemoryKind, allowed: Bool) {
        if update({ state in
            if allowed { state.preferences.categories.insert(kind) }
            else { state.preferences.categories.remove(kind) }
        }), kind == .conversation { newThread(open: false) }
    }

    func setTool(_ tool: Tool, enabled: Bool) {
        if !enabled {
            if tool == .research { pauseStudies() }
            #if os(iOS)
            if tool == .ocr { discardFile() }
            #endif
            if [.geminiLive, .localVoice].contains(tool) { stopVoice() }
            if [.gemini, .analyzeFile, .research, .checkKey].contains(tool) { cancelJob() }
        }
        update { state in
            if enabled { state.preferences.disabled.remove(tool) }
            else {
                state.preferences.disabled.insert(tool)
                state.preferences.approved.remove(tool)
            }
        }
    }

    func togglePrivacy() {
        guard !deviceBusy else { notify("Aguarde o retorno do iOS.", warning: true); return }
        let title = privateMode ? "Sair do modo privado?" : "Iniciar sessão privada?"
        let detail = privateMode ? "Os dados criados na sessão serão descartados. Seus dados anteriores voltarão a aparecer."
            : "Você terá uma área vazia e temporária. Gemini, calendário e ações externas ficarão bloqueados. As tarefas em andamento serão pausadas."
        ask(title, detail, action: privateMode ? "Sair e descartar" : "Iniciar", destructive: privateMode) { [weak self] in
            guard let self, !self.deviceBusy else { return }
            self.stopAll()
            if let saved = self.original {
                self.db = saved
                self.original = nil
                self.privateMode = false
            } else {
                self.original = self.db
                var isolated = Workspace()
                isolated.preferences = self.preferences
                isolated.preferences.useGemini = false
                isolated.preferences.useLive = false
                self.db = isolated
                self.privateMode = true
            }
            self.show(.home)
        }
    }

    func stopAll() {
        pauseStudies()
        stopVoice()
        voiceMetrics = nil
        cancelJob()
        if let id = activeRunID { pause(id) }
        newThread(open: false)
        review = nil
        noteDraft = nil
        pendingSchedule = nil
        pendingEvent = nil
        selectedDate = Date()
        lightQuery = ""
        lightDraft = LightAdjustment()
        researchTopic = ""
        researchDuration = 10
        #if os(iOS)
        discardFile()
        agendaItems = []
        reminderItems = []
        meetingText = ""
        meetingMode = false
        #endif
    }

    func clearAll() {
        guard !privateMode, !deviceBusy, !blockedByStorage else { return }
        ask("Apagar os dados do app?", "Remove todos os registros, inclusive Planner, perfil físico, finanças e credenciais locais. Eventos e lembretes já salvos no iPhone e autorizações nas contas externas serão mantidos.",
            action: "Apagar tudo", destructive: true) { [weak self] in
            guard let self else { return }
            self.stopAll()
            #if os(iOS)
            do {
                try self.vault.erase()
                self.keyAvailable = false
                let appID = Bundle.main.bundleIdentifier ?? "app.jarvis.local"
                try KeyVault(service: appID + ".home").erase()
                try KeyVault(service: appID + ".spotify").erase()
                self.apple.removeNotices()
            } catch {
                self.notify("Não consegui excluir todas as credenciais. Os registros foram mantidos. Tente novamente com o iPhone desbloqueado.", warning: true)
                return
            }
            #endif
            if self.update({ $0 = Workspace() }) {
                self.show(.home)
                self.notify("Dados locais apagados.")
            }
        }
    }

    func background() {
        pauseStudies()
        stopVoice()
        cancelJob()
        if let id = activeRunID, !deviceBusy { pause(id) }
        review = nil
        #if os(iOS)
        if privateMode {
            discardFile()
            meetingText = ""
            if screen == .attachments || screen == .meeting { show(.home) }
        }
        #endif
    }

    func stopVoice() {
        #if os(iOS)
        microphone.stop()
        meetingMode = false
        #endif
        voice = VoiceStatus()
    }

    func toggleVoice() {
        if voice.active { stopVoice(); return }
        #if os(iOS)
        startVoice()
        #else
        requireDevice("O microfone")
        #endif
    }

    func finishVoiceTurn() {
        #if os(iOS)
        microphone.sendNow()
        #endif
    }
}
