import SwiftUI
import Foundation

struct AppleScreen: View {
    @ObservedObject var store: AssistantStore
    #if os(iOS)
    @State private var selected = 0
    @State private var title = ""
    @State private var date = Date().addingTimeInterval(3600)
    @State private var duration = 60
    @State private var busy = false
    @State private var loaded = false
    @State private var notices: [AppleItem] = []
    @State private var job: Task<Void, Never>?
    @State private var failure = ""
    private var tool: Tool { [.events, .reminders, .notify][selected] }
    private var items: [AppleItem] { [store.agendaItems, store.reminderItems, notices][selected] }
    #endif
    var body: some View {
        Page(store, "Agenda do iPhone") {
            if store.privateMode {
                Hint("As integrações com a agenda ficam desativadas em sessões privadas.")
            } else {
                #if os(iOS)
                device
                #else
                EmptyBlock("calendar", "Disponível no iPhone", "O app nativo pode ler e criar eventos e lembretes após autorização, além de agendar avisos locais.")
                ActionButton("Voltar às tarefas locais", "checkmark.circle") { store.show(.agenda, reset: true) }
                #endif
            }
        }
        #if os(iOS)
        .onDisappear { job?.cancel() }
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var device: some View {
        Picker("Serviço", selection: $selected) {
            Text("Calendário").tag(0)
            Text("Lembretes").tag(1)
            Text("Avisos").tag(2)
        }.pickerStyle(.segmented).onChange(of: selected) { _, _ in
            job?.cancel(); busy = false; loaded = false; failure = ""
        }
        if store.isEnabled(tool) {
            Eyebrow(selected == 0 ? "Novo evento" : selected == 1 ? "Novo lembrete" : "Novo aviso")
            if selected != 2 { TextField("Título", text: $title).formField() }
            DatePicker("Quando", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .environment(\.locale, Locale(identifier: "pt_BR")).formField()
            if selected == 0 {
                Stepper("Duração: \(duration) min", value: $duration, in: 15...480, step: 15).formField()
            } else if selected == 2 {
                Hint("O aviso exibe uma mensagem genérica para proteger o conteúdo da agenda na tela bloqueada.")
            }
            ActionButton("Revisar antes de criar", "checkmark") {
                let op: PlanAction
                if selected == 0 {
                    op = .event(title: title, start: date, end: date.addingTimeInterval(Double(duration)*60))
                } else if selected == 1 { op = .reminder(title: title, due: date) }
                else { op = .notification(date) }
                store.startPlan(tool.title, operations: [op])
            }
            Eyebrow(["Próximos 7 dias", "Lembretes pendentes", "Avisos agendados"][selected])
            Hint(selected == 2 ? "Somente os avisos deste aplicativo." :
                "A consulta exibe até 80 itens. O acesso completo permite conferir uma gravação. Os dados consultados não são enviados ao Gemini.")
            ActionButton(busy ? "Consultando…" : "Consultar no iPhone", "arrow.clockwise", primary: false) {
                if selected == 2 { load() }
                else {
                    store.ask("Consultar " + tool.title + "?", "Esta consulta lê seus registros no aparelho. Autorize o acesso no diálogo do iOS se solicitado.",
                              action: "Consultar") { load() }
                }
            }.disabled(busy)
            if !failure.isEmpty {
                Hint(failure, color: Palette.warning)
                MenuLine("lock", "Revisar permissões") { store.show(.privacy) }
            }
            if loaded {
                if items.isEmpty { Hint("Nenhum item encontrado.") }
                ForEach(items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).font(.headline)
                            Hint([item.subtitle, item.date.map { LocalDate.label($0) } ?? "Sem prazo"].joined(separator: " · "))
                        }
                        if selected == 2 {
                            SymbolButton("trash", "Cancelar aviso", tint: Palette.red, filled: false) {
                                store.ask("Cancelar o aviso?", item.title, action: "Cancelar aviso", destructive: true) {
                                    Task { @MainActor in
                                        if await store.apple.cancelNotice(item.id) {
                                            notices.removeAll { $0.id == item.id }
                                            store.notify("Aviso cancelado.")
                                        } else { store.notify(AssistantError.uncertain.message, warning: true) }
                                    }
                                }
                            }
                        }
                    }.padding(14).panel()
                }
            }
        } else {
            Hint(AssistantError.disabled.message, color: Palette.warning)
            MenuLine("lock", "Revisar ferramentas") { store.show(.abilities) }
        }
    }

    private func load() {
        guard !busy, store.isEnabled(tool), !store.privateMode else { return }
        let index = selected
        let service = tool
        loaded = false
        failure = ""
        busy = true
        job = Task { @MainActor in
            defer { if selected == index { busy = false } }
            do {
                let values: [AppleItem]
                if index == 0 { values = try await store.apple.upcoming() }
                else if index == 1 { values = try await store.apple.reminders() }
                else { values = await store.apple.notices() }
                guard !Task.isCancelled, store.isEnabled(service), !store.privateMode else { return }
                if index == 0 { store.agendaItems = values }
                else if index == 1 { store.reminderItems = values }
                else { notices = values }
                loaded = true
                store.update { $0.record(Trace(tool: service, result: .ok, approved: true)) }
            } catch {
                guard !Task.isCancelled else { return }
                failure = friendlyError(error)
                store.update { $0.record(Trace(tool: service, result: .failed, approved: true)) }
            }
        }
    }
    #endif
}
