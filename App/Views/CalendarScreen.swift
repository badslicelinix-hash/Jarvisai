import SwiftUI
import Foundation

struct PlannerScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "JARVIS Planner") {
            let db = store.db
            let calendar = db.hub.calendar
            let now = Date()
            let today = calendar.scheduled(on: now).filter { $0.state != .cancelled }
            let upcoming = calendar.events.filter { $0.active && $0.end > now }.sorted { $0.start < $1.start }
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Hoje · " + LocalDate.day(now))
                Text(today.isEmpty ? "Dia livre no Planner" : "\(today.filter { $0.state == .done }.count) de \(today.count) atividades concluídas")
                    .font(.title3.bold())
                if !today.isEmpty {
                    ProgressView(value: Double(today.filter { $0.state == .done }.count) / Double(max(1, today.count)))
                }
                if store.isEnabled(.readTasks) { Hint("\(db.openTasks.count) tarefas pendentes · \(db.openTasks.filter { $0.overdue(now) }.count) em atraso") }
            }.padding(17).panel(edge: Palette.cyan.opacity(0.28))
            HStack {
                ActionButton("Novo evento", "plus") { store.newEvent(at: now) }
                ActionButton("Calendário", "calendar", primary: false) { store.selectedDate = now; store.show(.calendar) }
            }
            if !upcoming.isEmpty {
                Eyebrow("A seguir")
                ForEach(Array(upcoming.prefix(3))) { item in EventLine(store: store, item: item) }
            }
            MenuLine("figure.walk", "Treinos", "Construir, ajustar e registrar sessões") { store.show(.fitness) }
            MenuLine("folder", "Projetos e desafios", "Marcos e revisão de desenvolvimento") { store.show(.projects) }
            Eyebrow("Revisão semanal")
            if store.isEnabled(.fitness) && store.isEnabled(.readTasks) && store.isEnabled(.readProjects) {
                Hint(db.weeklyReview(now: now))
                ForEach(db.projects) { project in
                    if let cycle = project.cycles?.first, cycle.result == .open {
                        MenuLine("flag", cycle.title, project.name + " · " + String(cycle.minutes) + " min") { store.show(.weekly(project.id)) }
                    }
                }
            }
            ActionButton("Propor reorganização", "arrow.triangle.2.circlepath", primary: false) {
                let proposal = calendar.reorganize(from: Date())
                if proposal.changes.isEmpty { store.notify("Nenhuma mudança segura encontrada nos próximos sete dias.") }
                else { store.scheduleReview(proposal) }
            }
            MenuLine("clock", "Disponibilidade", "\(calendar.availability.from)h a \(calendar.availability.until)h · pausas de \(calendar.availability.gap) min") { store.show(.availability) }
            MenuLine("arrow.uturn.backward", "Histórico e desfazer", "\(calendar.history.count) alteração(ões) aprovada(s)") { store.show(.revisions) }
            Hint("Calendário local do JARVIS. Os eventos ficam separados do Calendário da Apple.")
        }
    }
}

struct EventLine: View {
    @ObservedObject var store: AssistantStore
    let item: PlannerEvent
    var body: some View {
        let warnings = store.db.hub.calendar.conflicts(item)
        let status = item.display(at: Date())
        VStack(alignment: .leading, spacing: 5) {
            MenuLine(item.category.symbol, item.title, item.dateLabel + "\n" + item.category.rawValue + " · " + status.rawValue + (item.fixed ? " · Fixo" : ""),
                     tint: !warnings.isEmpty || status == .late ? Palette.warning : status == .done ? Palette.mint : Palette.cyan) {
                store.show(.event(item.id))
            }
            if let first = warnings.first { Hint(first, color: Palette.warning) }
        }
    }
}

struct CalendarScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var view = 0
    @State private var category: PlannerCategory?
    @State private var query = ""
    @State private var includeCancelled = false
    private var calendar: Calendar { Calendar.current }
    private var date: Date { store.selectedDate }
    private var base: Date {
        if view == 1 { return PersonalCalendar.weekStart(date) }
        if view == 2 { return calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date }
        return calendar.startOfDay(for: date)
    }
    private var period: String {
        if view == 1 { return "Semana de " + LocalDate.day(base) }
        if view == 2 { return LocalDate.day(base).replacingOccurrences(of: "1 de ", with: "").uppercased() + " · \(calendar.component(.year, from: base))" }
        return DayText.label(date)
    }
    private var matches: [PlannerEvent] {
        let last: Date? = view == 3 ? nil : calendar.date(byAdding: view == 2 ? .month : .day, value: view == 1 ? 7 : 1, to: base)
        return store.db.hub.calendar.events.filter { item in
            if !includeCancelled && item.state == .cancelled { return false }
            if let category, item.category != category { return false }
            if !query.trimmed.isEmpty && !(item.title + " " + item.notes).normalizedPT.contains(query.normalizedPT) { return false }
            if let last { return item.start < last && item.end > base }
            return item.active || item.end > base || includeCancelled
        }.sorted { $0.start < $1.start }
    }
    var body: some View {
        Page(store, "Calendário") {
            Picker("Período", selection: $view) {
                Text("Dia").tag(0); Text("Semana").tag(1); Text("Mês").tag(2); Text("Lista").tag(3)
            }.pickerStyle(.segmented)
            HStack {
                SymbolButton("chevron.left", "Período anterior") { move(-1) }
                Spacer()
                VStack(spacing: 3) {
                    Text(period).font(.headline)
                    Button("Hoje") { store.selectedDate = Date(); view = 0 }.font(.caption.bold())
                }
                Spacer()
                SymbolButton("chevron.right", "Próximo período") { move(1) }
            }
            if view == 1 || view == 2 { grid(matches) }
            HStack {
                TextField("Buscar eventos", text: $query).formField()
                Picker("Categoria", selection: $category) {
                    Text("Todas").tag(PlannerCategory?.none)
                    ForEach(PlannerCategory.allCases, id: \.self) { cat in Text(cat.rawValue).tag(Optional(cat)) }
                }.pickerStyle(.menu)
            }
            ActionButton("Novo evento", "plus") { store.newEvent(at: date) }
            if view == 3 { Toggle("Mostrar cancelados e anteriores", isOn: $includeCancelled).formField() }
            let rows = matches
            if rows.isEmpty { EmptyBlock("calendar", "Sem eventos", "Use Novo evento para reservar um horário neste calendário.") }
            ForEach(rows) { e in EventLine(store: store, item: e) }
        }
    }
    private func move(_ direction: Int) {
        store.selectedDate = calendar.date(byAdding: view == 2 ? .month : .day, value: (view == 1 ? 7 : 1) * direction, to: date) ?? date
    }
    private func grid(_ items: [PlannerEvent]) -> some View {
        let week = PersonalCalendar.weekStart(base)
        let days = ["S", "T", "Q", "Q", "S", "S", "D"]
        return VStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(0..<7, id: \.self) { column in
                    Text(days[column]).font(.caption.bold()).foregroundStyle(Palette.muted).frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<(view == 1 ? 1 : 6), id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { column in
                        let d = calendar.date(byAdding: .day, value: row * 7 + column, to: week) ?? week
                        let count = items.filter { calendar.isDate($0.start, inSameDayAs: d) }.count
                        cell(d, count)
                    }
                }
            }
        }.padding(9).panel()
    }
    private func cell(_ day: Date, _ count: Int) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let current = view == 1 || calendar.isDate(day, equalTo: date, toGranularity: .month)
        return Button { store.selectedDate = day; view = 0 } label: {
            VStack(spacing: 4) {
                Text(String(calendar.component(.day, from: day))).font(.subheadline)
                if view == 1 {
                    Text(String(count)).font(.caption.bold()).foregroundStyle(Palette.cyan)
                } else { Circle().fill(count > 0 ? Palette.cyan : Color.clear).frame(width: 4, height: 4) }
            }.frame(maxWidth: .infinity, minHeight: 42)
                .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Palette.cyan.opacity(0.19) : Color.clear))
                .opacity(current ? 1 : 0.4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(DayText.label(day) + " · \(count) eventos")
    }
}

struct AvailabilityScreen: View {
    @ObservedObject var store: AssistantStore
    @State var value: Availability
    init(_ store: AssistantStore) { self.store = store; _value = State(initialValue: store.db.hub.calendar.availability) }
    var body: some View {
        Page(store, "Disponibilidade") {
            CountLine("Início", value: $value.from, range: 0...23, unit: "h")
            CountLine("Fim", value: $value.until, range: 1...24, unit: "h")
            CountLine("Intervalo", value: $value.gap, range: 0...60, unit: " min", step: 5)
            CountLine("Limite semanal", value: $value.budget, range: 1...168, unit: "h")
            Hint("O limite alerta sobre sobrecarga. Alterar estas preferências não move nenhum evento.")
            ActionButton("Salvar disponibilidade") {
                guard value.valid else { store.notify("O horário final precisa vir depois do início.", warning: true); return }
                if store.update({ $0.hub.calendar.availability = value; $0.hub.calendar.version += 1 }) { store.back() }
            }
        }
    }
}

struct CountLine: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var unit: String
    var step: Int
    init(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String = "", step: Int = 1) {
        self.title = title; _value = value; self.range = range; self.unit = unit; self.step = step
    }
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            SymbolButton("minus", "Diminuir " + title, tint: Palette.cyan, filled: false) { value = max(range.lowerBound, value-step) }
                .disabled(value <= range.lowerBound)
            Text("\(value)" + unit).font(.subheadline.bold()).monospacedDigit().lineLimit(1)
            SymbolButton("plus", "Aumentar " + title, tint: Palette.cyan, filled: false) { value = min(range.upperBound, value+step) }
                .disabled(value >= range.upperBound)
        }.padding(.leading, 13).padding(.trailing, 4).padding(.vertical, 4).panel(radius: 14)
    }
}
