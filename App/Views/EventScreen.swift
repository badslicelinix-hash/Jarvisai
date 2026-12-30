import SwiftUI
import Foundation

struct EventScreen: View {
    @ObservedObject var store: AssistantStore
    let original: PlannerEvent?
    @State private var item: PlannerEvent
    @State private var scope = EventScope.one
    @State private var count = 4
    @State private var preview: PlanningProposal?

    init(_ store: AssistantStore, id: UUID?) {
        self.store = store
        let saved = store.db.hub.calendar.events.first { $0.id == id }
        original = saved
        _item = State(initialValue: saved ?? store.pendingEvent ?? PlannerEvent(title: "", start: Date().addingTimeInterval(3600)))
    }
    var body: some View {
        Page(store, original == nil ? "Novo evento" : "Editar evento") {
            TextField("Título do evento", text: $item.title).formField()
            Picker("Categoria", selection: $item.category) {
                ForEach(PlannerCategory.allCases, id: \.self) { cat in Text(cat.rawValue).tag(cat) }
            }.pickerStyle(.menu).formField()
            Picker("Horário", selection: $item.style) {
                ForEach(TimeStyle.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
            }.pickerStyle(.menu).formField()
            DatePicker("Início", selection: $item.start, displayedComponents: item.style == .timed ? [.date, .hourAndMinute] : [.date])
                .environment(\.locale, Locale(identifier: "pt_BR")).environment(\.timeZone, item.calendar.timeZone).formField()
            Hint(item.dateLabel + " · " + item.zone)
            if item.style == .timed {
                CountLine("Duração", value: $item.minutes, range: 5...1440, unit: " min", step: 5)
            }
            Toggle("Compromisso fixo", isOn: $item.fixed).formField()
            Toggle("Alta prioridade", isOn: $item.important).formField()
            if original == nil { recurrence }
            else if item.series != nil {
                Eyebrow("Quais ocorrências alterar?")
                Picker("Alcance", selection: $scope) {
                    ForEach(EventScope.allCases, id: \.self) { o in Text(o.rawValue).tag(o) }
                }.pickerStyle(.menu).formField()
                Hint("As outras ocorrências concluídas e canceladas permanecem no histórico.")
            }
            TextField("Descrição e observações", text: $item.notes, axis: .vertical).lineLimit(2...6).formField()
            if let old = original {
                Hint("Origem · " + old.source.rawValue + "  /  " + old.state.rawValue)
            }
            ActionButton("Revisar evento", "checkmark") { review(.approved) }
            if let old = original {
                ActionButton("Duplicar", "doc.on.doc", primary: false) {
                    var copy = item
                    copy.id = UUID()
                    copy.start = item.calendar.date(byAdding: .day, value: 1, to: item.start) ?? item.start
                    copy.rule = .once
                    copy.series = nil
                    copy.revision = 0
                    copy.source = .manual
                    copy.state = .planned
                    store.pendingEvent = copy
                    store.show(.event(nil))
                }
                if old.state != .done && old.state != .cancelled {
                    ActionButton("Marcar como concluído", "checkmark.circle", primary: false) { review(.done) }
                    ActionButton("Cancelar evento", "xmark", dangerous: true) { review(.cancelled) }
                }
            }
        }
    }

    @ViewBuilder private var recurrence: some View {
        Eyebrow("Recorrência")
        Picker("Repetir", selection: $item.rule) {
            ForEach(Recurrence.allCases, id: \.self) { rule in Text(rule.rawValue).tag(rule) }
        }.pickerStyle(.menu).formField()
        if item.rule != .once {
            CountLine("Ocorrências", value: $count, range: 2...52)
            if item.rule == .every { CountLine("Intervalo", value: $item.interval, range: 1...365, unit: " dias") }
            if item.rule == .selected { DayButtons(days: $item.weekdays) }
        }
    }

    private func review(_ state: EventState) {
        do {
            var draft = item
            draft.state = state
            let proposal = try store.db.hub.calendar.propose(draft, editing: original?.id, scope: scope, count: count)
            store.scheduleReview(proposal)
        } catch { store.notify(friendlyError(error), warning: true) }
    }
}

struct DayButtons: View {
    @Binding var days: Set<Int>
    static let names = ["Dom", "Seg", "Ter", "Qua", "Qui", "Sex", "Sáb"]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(1..<8, id: \.self) { i in
                let active = days.contains(i)
                Button {
                    if active { days.remove(i) } else { days.insert(i) }
                } label: {
                    Text(Self.names[i-1]).font(.caption.bold()).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(active ? Palette.black : Palette.bright)
                        .panel(radius: 10, color: active ? Palette.cyan : Palette.card)
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}

struct ScheduleReview: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Revisar agenda") {
            if let proposal = store.pendingSchedule {
                let checks = projected(proposal)
                Hint(proposal.reason)
                Eyebrow("Proposta · \(proposal.changes.count) alteração(ões)")
                ForEach(proposal.changes) { change in
                    let warnings = checks.conflicts(change.after)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(change.summary).font(.subheadline.bold())
                        Hint(change.after.category.rawValue + (change.after.fixed ? " · Fixo" : "") + (change.after.important ? " · Prioridade" : ""))
                        if !change.after.notes.isEmpty { Hint(change.after.notes) }
                        if !warnings.isEmpty {
                            Hint(warnings.prefix(3).joined(separator: "\n"), color: Palette.warning)
                            if proposal.changes.count == 1, change.after.start >= Date(),
                               let next = checks.freeTime(for: change.after, after: change.after.start), next != change.after.start {
                                Button("Sugerir " + LocalDate.label(next)) {
                                    var moved = change.after
                                    moved.start = next
                                    var updated = proposal
                                    updated.changes = [PlanChange(before: change.before, after: moved)]
                                    store.pendingSchedule = updated
                                }.font(.subheadline)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(15).panel()
                }
                if proposal.basis == store.db.hub.calendar.version {
                    let warning = proposal.changes.contains { !checks.conflicts($0.after).isEmpty }
                    if warning { Hint("Ainda há alertas de horário. Confira antes de aceitar.", color: Palette.warning) }
                    ActionButton(warning ? "Aprovar com alertas" : "Aprovar alterações", "checkmark") {
                        store.acceptSchedule(proposal)
                    }
                } else { Hint(AssistantError.stale.message, color: Palette.warning) }
                ActionButton("Rejeitar proposta", primary: false) { store.pendingSchedule = nil; store.back() }
            } else { Hint("Não há proposta pendente.") }
        }
    }

    private func projected(_ proposal: PlanningProposal) -> PersonalCalendar {
        var calendar = store.db.hub.calendar
        let ids = Set(proposal.changes.map(\.id))
        calendar.events.removeAll { ids.contains($0.id) }
        calendar.events += proposal.changes.map(\.after)
        return calendar
    }
}

struct ScheduleHistory: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Histórico do Planner") {
            let agenda = store.db.hub.calendar
            if let reversal = try? agenda.reversal() {
                ActionButton("Revisar última reversão", "arrow.uturn.backward", primary: false) { store.scheduleReview(reversal) }
            }
            if agenda.history.isEmpty { Hint("Sem alterações aprovadas.") }
            ForEach(agenda.history) { entry in
                VStack(alignment: .leading, spacing: 7) {
                    Text(LocalDate.label(entry.approvedAt ?? entry.created)).font(.caption).foregroundStyle(Palette.cyan)
                    Text(entry.reason).font(.subheadline.bold())
                    ForEach(entry.changes) { change in Hint(change.summary) }
                }.padding(15).panel()
            }
        }
    }
}
