import Foundation
import SwiftUI

struct ExtendedScreens: View {
    @ObservedObject var store: AssistantStore
    private var requirement: Tool? {
        switch store.screen {
        case .profile: return .profile
        case .theme: return .appearance
        case .calendar, .planner, .availability, .event, .planReview, .revisions: return .planner
        case .physicalProfile, .fitness, .builder, .workout, .exerciseLibrary: return .fitness
        case .finance, .simulation, .statement: return .finance
        case .engineering, .weekly: return .readProjects
        case .lights: return .lights
        case .location: return .location
        case .research, .study: return .research
        case .spotify: return .spotify
        default: return nil
        }
    }
    var body: some View {
        if let tool = requirement, !store.isEnabled(tool) {
            Page(store, tool.title) {
                Hint(store.privateMode ? "Este recurso está bloqueado na sessão privada." : AssistantError.disabled.message)
                MenuLine("lock", "Revisar permissões") { store.show(.abilities) }
            }
        } else { content }
    }
    @ViewBuilder private var content: some View {
        switch store.screen {
        case .profile: ProfileScreen(store)
        case .theme: ThemeScreen(store)
        case .planner: PlannerScreen(store: store)
        case .calendar: CalendarScreen(store: store)
        case .availability: AvailabilityScreen(store)
        case .event(let id): EventScreen(store, id: id)
        case .planReview: ScheduleReview(store: store)
        case .revisions: ScheduleHistory(store: store)
        case .fitness: FitnessScreen(store: store)
        case .physicalProfile: PhysicalScreen(store)
        case .builder: WorkoutBuilder(store)
        case .workout: SessionScreen(store: store)
        case .exerciseLibrary: ExerciseLibraryScreen(store: store)
        case .engineering(let id): DevelopmentScreen(store, id: id)
        case .weekly(let id): WeeklyScreen(store: store, id: id)
        case .editRoutine(let id): RoutineBuilder(store: store, editing: id)
        case .finance: MoneyScreen(store: store)
        case .statement: StatementScreen(store: store)
        case .simulation: PurchaseScreen(store: store)
        case .research: ResearchScreen(store: store)
        case .study(let id): ResearchDetails(store: store, id: id)
        case .alerts: AlertScreen(store: store)
        case .lights: LightingScreen(store: store)
        case .spotify: SpotifyScreen(store: store)
        case .location: LocationScreen(store: store)
        default: EmptyView()
        }
    }
}

struct ProfileScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var person: UserProfile
    @State private var age: String
    @State private var formal: Bool
    @State private var style: VisualStyle

    init(_ store: AssistantStore) {
        self.store = store
        let user = store.db.hub.profile
        _person = State(initialValue: user)
        _age = State(initialValue: user.age.map(String.init) ?? "")
        _formal = State(initialValue: store.preferences.formal)
        _style = State(initialValue: store.db.hub.style)
    }

    var body: some View {
        Page(store, "Meu perfil") {
            if !store.db.hub.introduced {
                Text("Boas-vindas ao JARVIS").font(.title3.bold())
                Hint("Preencha só o que quiser. Você pode mudar tudo depois em Configurações.")
            }
            TextField("Seu nome", text: $person.name).formField()
            TextField("Como prefere ser chamado?", text: $person.nickname).formField()
            TextField("Idade em anos, opcional", text: $age).formField()
            Eyebrow("Seu contexto")
            TextField("Interesses e assuntos favoritos", text: $person.interests, axis: .vertical).formField()
            TextField("Objetivos pessoais e profissionais", text: $person.goals, axis: .vertical).formField()
            TextField("O que você já conhece?", text: $person.experience, axis: .vertical).formField()
            Eyebrow("Comunicação")
            Picker("Preferência", selection: $person.channel) {
                ForEach(ChannelChoice.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }.pickerStyle(.segmented)
            Toggle("Linguagem formal", isOn: $formal).formField()
            if !store.db.hub.introduced && store.isEnabled(.appearance) {
                Eyebrow("Tema de início")
                ThemeOptions(style: $style)
            }
            Toggle("Propor contexto para o Gemini", isOn: $person.shareContext).formField()
            Hint("Se ativado, você poderá revisar o tratamento preferido, a indicação de menoridade e assuntos relevantes antes de enviar cada pedido escrito. O perfil físico e o extrato continuam locais.")
            ActionButton("Salvar perfil", "checkmark") {
                if store.update({ state in
                    if !age.trimmed.isEmpty && Int(age.trimmed) == nil { throw AssistantError.invalidValue }
                    var next = person
                    next.age = Int(age.trimmed)
                    state.hub.profile = try next.validated()
                    state.preferences.formal = formal
                    if !state.hub.introduced && store.isEnabled(.appearance) { state.hub.style = style }
                    state.hub.introduced = true
                    state.record(Trace(tool: .profile, result: .ok, approved: true))
                }) { store.back(); store.notify("Perfil atualizado.") }
            }
            if !store.db.hub.introduced {
                ActionButton("Pular por agora", primary: false) {
                    if store.update({ $0.hub.introduced = true }) { store.back() }
                }
            } else {
                ActionButton("Apagar perfil", "trash", dangerous: true) {
                    store.ask("Apagar seu perfil?", "Remove as informações pessoais desta tela. O diário de treinos e as mensagens têm controles próprios.", action: "Apagar", destructive: true) {
                        if store.update({ $0.hub.profile = UserProfile() }) { store.back() }
                    }
                }
            }
        }
    }
}

struct ThemeOptions: View {
    @Binding var style: VisualStyle
    var body: some View {
        HStack(spacing: 8) {
            option("Azul", VisualStyle())
            option("Violeta", .violet)
            option("Discreto", .quiet)
        }
    }
    private func option(_ label: String, _ value: VisualStyle) -> some View {
        Button { style = value } label: {
            VStack(spacing: 8) {
                Circle().fill(value.accent.color).frame(width: 21, height: 21)
                Text(label).font(.subheadline)
            }.frame(maxWidth: .infinity, minHeight: 74).panel(radius: 14, edge: style == value ? value.accent.color : Palette.line)
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct ThemeScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var style: VisualStyle
    init(_ store: AssistantStore) { self.store = store; _style = State(initialValue: store.db.hub.style) }
    var body: some View {
        Page(store, "Aparência") {
            ThemeOptions(style: $style)
            HStack(spacing: 12) {
                Circle().stroke(style.core.color.opacity(style.glow), lineWidth: 3).frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 6) {
                    Text(style.name).font(.headline).foregroundStyle(style.accent.color)
                    Text("Prévia de cores").font(.caption).foregroundStyle(Palette.muted)
                }
                Spacer()
                Image(systemName: "checkmark.circle.fill").foregroundStyle(style.success.color)
            }.padding(18).panel(edge: style.secondary.color.opacity(0.7))
            tone("Principal", $style.accent)
            tone("Secundária", $style.secondary)
            tone("Núcleo", $style.core)
            tone("Confirmações", $style.success)
            Text("Brilho do núcleo · \(Int(style.glow * 100))%").font(.subheadline)
            Slider(value: $style.glow, in: 0.35...1, step: 0.05).accessibilityLabel("Brilho")
            Toggle("Animar o núcleo", isOn: $style.motion).formField()
            Hint("Reduzir movimento, no aparelho ou no app, tem prioridade.")
            ActionButton("Aplicar aparência", "checkmark") { store.applyStyle(style, manual: true) }
            if let old = store.db.hub.previousStyle {
                ActionButton("Desfazer aparência", "arrow.uturn.backward", primary: false) {
                    style = old
                    store.applyStyle(old, manual: true, undo: true)
                }
            }
        }
    }
    private func tone(_ label: String, _ selection: Binding<TintChoice>) -> some View {
        HStack {
            Circle().fill(selection.wrappedValue.color).frame(width: 14, height: 14)
            Text(label).font(.subheadline)
            Spacer()
            Picker(label, selection: selection) {
                ForEach(TintChoice.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
            }.pickerStyle(.menu)
        }.formField()
    }
}

struct AlertScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var options = false
    @State private var urgentOnly = false
    var body: some View {
        Page(store, "Central de avisos") {
            Toggle("Só alta prioridade", isOn: $urgentOnly).formField()
            Button(options ? "Fechar preferências" : "Configurar categorias") { options.toggle() }.font(.subheadline)
            if options {
                ForEach(AlertKind.allCases, id: \.self) { kind in
                    Toggle(kind.rawValue, isOn: Binding(get: { !store.db.hub.mutedAlerts.contains(kind) }, set: { enabled in
                        store.update { state in
                            if enabled { state.hub.mutedAlerts.remove(kind) }
                            else { state.hub.mutedAlerts.insert(kind) }
                        }
                    })).formField()
                }
                MenuLine("clock", "Horário de silêncio", "Sugestões na tela inicial") { store.show(.settings) }
                MenuLine("bell", "Notificações no iPhone", "Consultar ou agendar avisos") { store.show(.apple) }
            }
            let alerts = store.db.alerts(now: Date()).filter { !urgentOnly || $0.urgent }
            if alerts.isEmpty { EmptyBlock("bell", "Nenhum aviso", "Prazos, resultados e pedidos de aprovação serão listados aqui.") }
            ForEach(Array(alerts.prefix(80))) { alert in
                MenuLine(alert.urgent ? "exclamationmark.circle" : "clock", alert.title,
                         alert.kind.rawValue + " · " + LocalDate.label(alert.date), tint: alert.urgent ? Palette.warning : Palette.cyan) {
                    guard let key = alert.reference else { return }
                    if store.run(key) != nil { store.show(.run(key)) }
                    else if alert.kind == .due { store.show(.editTask(key)) }
                    else if alert.kind == .planning { store.show(.event(key)) }
                    else if alert.kind == .project { store.show(.weekly(key)) }
                    else { store.show(.study(key)) }
                }
            }
        }
    }
}
