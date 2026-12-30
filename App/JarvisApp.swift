import SwiftUI
import Foundation
#if os(iOS)
import Combine
#endif

@main @MainActor struct JarvisApp: App {
    @StateObject private var store = AssistantStore()
    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .preferredColorScheme(.dark)
                .tint(Palette.cyan)
        }
    }
}

struct RootView: View {
    @ObservedObject var store: AssistantStore
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            Palette.black.ignoresSafeArea()
            LinearGradient(colors: [Palette.ground, Palette.black, Palette.ground.opacity(0.52)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 0) {
                if store.privateMode || store.blockedByStorage {
                    Text(store.privateMode ? "Sessão privada · dados temporários" : "Dados temporários · armazenamento indisponível")
                        .font(.caption).foregroundStyle(Palette.warning).padding(6)
                }
                if store.voice.active && store.screen != .home {
                    Button { store.stopVoice() } label: {
                        HStack {
                            Image(systemName: "mic.fill")
                            Text(store.voice.preparing ? "Iniciando…" : store.voice.phase.title)
                            Spacer()
                            Text("Encerrar")
                        }.font(.subheadline).foregroundStyle(Palette.cyan).padding(.horizontal, 20)
                            .frame(minHeight: 44).background(Palette.raised)
                    }.buttonStyle(.plain)
                }
                content.id(store.screen).frame(maxWidth: .infinity, maxHeight: .infinity)
                if showsBar { Dock(store: store) }
            }.accessibilityHidden(store.review != nil)
            if let notice = store.notice, store.review == nil {
                VStack {
                    Button { store.notice = nil } label: {
                        HStack(spacing: 10) {
                            Image(systemName: notice.warning ? "exclamationmark.circle" : "checkmark.circle")
                                .foregroundStyle(notice.warning ? Palette.warning : Palette.mint)
                            Text(notice.text).font(.subheadline).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "xmark").foregroundStyle(Palette.muted)
                        }.padding(15).panel(color: Palette.raised).shadow(color: .black.opacity(0.4), radius: 14, y: 7)
                    }.buttonStyle(.plain).padding(.leading, store.screen == .home ? 16 : 56).padding(.trailing, 12)
                        .padding(.top, 4 + (store.privateMode || store.blockedByStorage ? 29 : 0) +
                                 (store.voice.active && store.screen != .home ? 44 : 0))
                    Spacer()
                }
            }
            if let item = store.review { Confirmation(store: store, item: item) }
            #if os(iOS)
            if phase != .active {
                Palette.black.ignoresSafeArea()
                Emblem().frame(width: 54, height: 54)
            }
            #endif
        }.foregroundStyle(Palette.bright)
        #if os(iOS)
        .onAppear { store.receiveCommand() }
        .onOpenURL { store.receiveDocument($0) }
        .onChange(of: phase) { _, new in
            if new == .background { store.background() }
            if new == .active { store.receiveCommand() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .jarvisCommand)) { _ in
            if phase == .active { store.receiveCommand() }
        }
        #endif
    }

    var showsBar: Bool {
        switch store.screen {
        case .home, .conversations, .agenda, .projects, .more, .integrations, .routines, .settings: return true
        default: return false
        }
    }

    @ViewBuilder var content: some View {
        switch store.screen {
        case .home: HomeScreen(store: store)
        case .conversations: ConversationsScreen(store: store)
        case .chat: ChatScreen(store: store)
        case .agenda: AgendaScreen(store: store)
        case .createTask(let project): TaskEditor(store, project: project)
        case .editTask(let id): TaskEditor(store, item: store.db.tasks.first { $0.id == id })
        case .projects: ProjectsScreen(store: store)
        case .project(let id): ProjectDetail(store: store, id: id)
        case .createProject: ProjectEditor(store)
        case .editProject(let id): ProjectEditor(store, project: store.db.projects.first { $0.id == id })
        case .routines: RoutinesScreen(store: store)
        case .newRoutine: RoutineBuilder(store: store)
        case .run(let id): RunScreen(store: store, id: id)
        case .memory: MemoryScreen(store: store)
        case .note(let id): MemoryEditor(store, id: id)
        case .settings: SettingsScreen(store: store)
        case .more: MoreScreen(store: store)
        case .log: AuditScreen(store: store)
        case .abilities: AbilitiesScreen(store: store)
        case .privacy: PrivacyScreen(store: store)
        case .integrations: IntegrationsScreen(store: store)
        case .setup: GeminiSetup(store: store)
        case .shortcuts: ShortcutsScreen(store: store)
        case .apple: AppleScreen(store: store)
        case .attachments: AttachmentScreen(store: store)
        case .meeting: MeetingScreen(store: store)
        default: ExtendedScreens(store: store)
        }
    }
}

struct Dock: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        HStack(spacing: 0) {
            tab("house", "Início", .home)
            tab("bubble.left", "Conversas", .conversations)
            tab("calendar", "Agenda", .agenda)
            tab("folder", "Projetos", .projects)
            tab("ellipsis", "Mais", .more)
        }.padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 8)
            .background(Palette.ground).overlay(alignment: .top) {
                Rectangle().fill(Palette.line.opacity(0.55)).frame(height: 0.7)
            }
    }

    func tab(_ icon: String, _ title: String, _ destination: Screen) -> some View {
        let selected = store.screen == destination || (destination == .more && [.integrations, .settings, .routines].contains(store.screen))
        return Button { store.show(destination, reset: true) } label: {
            VStack(spacing: 5) {
                Image(systemName: selected && (destination == .home || destination == .projects) ? icon + ".fill" : icon)
                    .font(.system(size: 20, weight: selected ? .semibold : .regular)).frame(height: 24)
                Text(title).font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.83)
            }.foregroundStyle(selected ? Palette.cyan : Palette.muted)
                .frame(maxWidth: .infinity, minHeight: 49).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Confirmation: View {
    @ObservedObject var store: AssistantStore
    let item: Review
    var body: some View {
        ZStack {
            Color.black.opacity(0.73).ignoresSafeArea().onTapGesture { store.answer(false) }
            VStack(alignment: .leading, spacing: 16) {
                Text(item.title).font(.title3.bold())
                ScrollView { Hint(item.detail) }.frame(maxHeight: 220)
                ActionButton(item.action, dangerous: item.destructive) { store.answer(true) }
                ActionButton("Cancelar", primary: false) { store.answer(false) }
            }.padding(20).frame(maxWidth: 430).panel(radius: 24)
                .padding(20).accessibilityAddTraits(.isModal)
        }
    }
}
