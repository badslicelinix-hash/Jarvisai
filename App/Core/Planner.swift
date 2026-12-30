import Foundation

enum PlannerCategory: String, CaseIterable, Codable {
    case study = "Estudos", fitness = "Treinos", code = "Programação", leisure = "Lazer", personal = "Pessoal"
    var symbol: String {
        switch self {
        case .study: return "book"
        case .fitness: return "figure.walk"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .leisure: return "gamecontroller"
        case .personal: return "calendar"
        }
    }
}
enum EventState: String, CaseIterable, Codable {
    case planned = "Planejado", proposed = "Proposto", approved = "Aprovado"
    case done = "Concluído", late = "Atrasado", cancelled = "Cancelado"
}
enum Recurrence: String, CaseIterable, Codable {
    case once = "Uma vez", daily = "Diária", weekly = "Semanal", selected = "Dias da semana"
    case monthly = "Mensal", every = "A cada N dias"
}
enum EventScope: String, CaseIterable {
    case one = "Só esta ocorrência", future = "Esta e as próximas", all = "Toda a série"
}
enum TimeStyle: String, CaseIterable, Codable {
    case timed = "Com horário", entire = "Dia inteiro", flexible = "Sem horário"
}
enum PlannerOrigin: String, Codable { case manual = "Manual", plan = "Plano", imported = "Importação" }

struct PlannerEvent: Identifiable, Equatable, Codable {
    var id = UUID()
    var title: String
    var notes = ""
    var category: PlannerCategory = .personal
    var start: Date
    var minutes = 60
    var style: TimeStyle = .timed
    var zone = TimeZone.current.identifier
    var fixed = false
    var important = false
    var state: EventState = .planned
    var source: PlannerOrigin = .manual
    var relationship: UUID?
    var series: UUID?
    var rule: Recurrence = .once
    var interval = 2
    var weekdays: Set<Int> = []
    var revision = 0
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone) ?? .current
        return c
    }
    var end: Date {
        if style != .timed {
            return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start)) ?? start
        }
        return start.addingTimeInterval(Double(minutes) * 60)
    }
    var active: Bool { state != .cancelled && state != .done && state != .proposed }
    var occupied: Bool { active && style != .flexible }
    var label: String {
        if style != .timed { return style.rawValue }
        return LocalDate.time(start, calendar: calendar) + " – " + LocalDate.time(end, calendar: calendar)
    }
    var dateLabel: String { LocalDate.day(start, calendar: calendar) + " · " + label }
    func display(at now: Date) -> EventState { active && end < now ? .late : state }
    func overlaps(_ other: Self) -> Bool {
        id != other.id && occupied && other.occupied && start < other.end && end > other.start
    }
    func validated() throws -> Self {
        var e = self
        e.title = try ContentGuard.clean(title, limit: 140)
        if !notes.trimmed.isEmpty { e.notes = try ContentGuard.clean(notes, limit: 2000) }
        guard (5...1440).contains(minutes), (1...365).contains(interval),
              TimeZone(identifier: zone) != nil, start.timeIntervalSince1970.isFinite else { throw AssistantError.invalidDate }
        if style != .timed { e.start = calendar.startOfDay(for: start) }
        return e
    }
    func occurrences(count: Int) throws -> [PlannerEvent] {
        var seed = try validated()
        if rule == .once { seed.series = nil; return [seed] }
        guard (2...52).contains(count) else { throw AssistantError.invalidState }
        if rule == .selected {
            guard !weekdays.isEmpty, weekdays.isSubset(of: Set(1...7)) else { throw AssistantError.invalidDate }
        }
        seed.series = UUID()
        var values: [PlannerEvent] = []
        let c = seed.calendar
        var n = 0
        while values.count < count && n < 370 {
            let delta = rule == .every ? n * interval : rule == .weekly ? 7 * n : n
            guard let next = c.date(byAdding: rule == .monthly ? .month : .day, value: delta, to: seed.start) else {
                throw AssistantError.invalidDate
            }
            n += 1
            if rule == .selected && !weekdays.contains(c.component(.weekday, from: next)) { continue }
            var item = seed
            if !values.isEmpty { item.id = UUID() }
            item.start = next
            values.append(item)
        }
        guard values.count == count else { throw AssistantError.invalidDate }
        return values
    }
}

struct Availability: Equatable, Codable {
    var from = 8
    var until = 22
    var gap = 10
    var budget = 35
    var valid: Bool {
        (0...23).contains(from) && (1...24).contains(until) && from < until &&
        (0...60).contains(gap) && (1...168).contains(budget)
    }
}

struct PlanChange: Identifiable, Equatable, Codable {
    let before: PlannerEvent?
    let after: PlannerEvent
    var id: UUID { after.id }
    var summary: String {
        let label = after.title + " · " + after.dateLabel
        if let before { return before.title + " · " + before.dateLabel + "\n→ " + label + " · " + after.state.rawValue }
        return label
    }
}

struct PlanningProposal: Identifiable, Equatable, Codable {
    var id = UUID()
    var created = Date()
    var reason: String
    var changes: [PlanChange]
    var basis: Int
    var approvedAt: Date?
}

struct PersonalCalendar: Equatable, Codable {
    var events: [PlannerEvent] = []
    var history: [PlanningProposal] = []
    var availability = Availability()
    var version = 0

    func scheduled(on date: Date, calendar c: Calendar = .current) -> [PlannerEvent] {
        let day = c.startOfDay(for: date)
        let next = c.date(byAdding: .day, value: 1, to: day) ?? day
        return events.filter { $0.start < next && $0.end > day }.sorted { $0.start < $1.start }
    }

    func conflicts(_ item: PlannerEvent) -> [String] {
        guard item.occupied else { return [] }
        var issues: [String] = []
        let cal = item.calendar
        let start = cal.startOfDay(for: item.start)
        let minutesStart = cal.component(.hour, from: item.start) * 60 + cal.component(.minute, from: item.start)
        if item.style == .timed && (minutesStart < availability.from * 60 ||
            minutesStart + item.minutes > availability.until * 60) {
            issues.append("Fora da disponibilidade de \(availability.from)h a \(availability.until)h.")
        }
        let week = Self.weekStart(start, calendar: cal)
        let weekEnd = cal.date(byAdding: .day, value: 7, to: week) ?? week
        var load = item.style == .timed ? item.minutes : 0
        for event in events where event.id != item.id && event.occupied {
            if event.start >= week && event.start < weekEnd && event.style == .timed { load += event.minutes }
            if item.overlaps(event) { issues.append("Conflito com " + event.title + " · " + event.label) }
            else if item.style == .timed && event.style == .timed &&
                max(event.start.timeIntervalSince(item.end), item.start.timeIntervalSince(event.end)) < Double(availability.gap * 60) {
                issues.append("Intervalo curto junto de " + event.title + ".")
            }
        }
        if load > availability.budget * 60 { issues.append("Semana acima de \(availability.budget) horas.") }
        return issues
    }

    static func weekStart(_ date: Date, calendar: Calendar = .current) -> Date {
        let weekday = calendar.component(.weekday, from: date)
        let day = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: -((weekday + 5) % 7), to: day) ?? day
    }

    /// Considera a duração, a grade local, intervalos e compromissos fixos, sem alterar a agenda.
    func freeTime(for item: PlannerEvent, after: Date, days: Int = 7) -> Date? {
        guard availability.valid, item.style == .timed, item.minutes > 0 else { return nil }
        let cal = item.calendar
        let from = cal.startOfDay(for: after)
        let gap = Double(availability.gap * 60)
        let blocked = events.filter { $0.id != item.id && $0.occupied }.sorted { $0.start < $1.start }
        for d in 0..<min(14, max(1, days)) {
            guard let date = cal.date(byAdding: .day, value: d, to: from) else { continue }
            let offset = max(availability.from * 60, d == 0 ? Int(ceil(after.timeIntervalSince(date) / 900)) * 15 : 0)
            var minute = offset
            while minute + item.minutes <= availability.until * 60 {
                guard let slot = cal.date(bySettingHour: minute/60, minute: minute%60, second: 0, of: date) else { break }
                let end = slot.addingTimeInterval(Double(item.minutes) * 60)
                if slot >= after && !blocked.contains(where: { $0.start < end.addingTimeInterval(gap) && $0.end > slot.addingTimeInterval(-gap) }) { return slot }
                minute += 15
            }
        }
        return nil
    }

    func propose(_ draft: PlannerEvent, editing id: UUID? = nil, scope: EventScope = .one,
                 count: Int = 1) throws -> PlanningProposal {
        let clean = try draft.validated()
        guard let id else {
            let set = try clean.occurrences(count: count)
            return PlanningProposal(reason: "Adicionar \(set.count) atividade(s) ao calendário local.",
                changes: set.map { PlanChange(before: nil, after: $0) }, basis: version)
        }
        guard let old = events.first(where: { $0.id == id }), old.revision == draft.revision else { throw AssistantError.stale }
        let cal = old.calendar
        let dayOffset = cal.dateComponents([.day], from: cal.startOfDay(for: old.start), to: cal.startOfDay(for: clean.start)).day ?? 0
        let changed: [PlanChange] = try events.compactMap { target in
            let sameSeries = old.series != nil && target.series == old.series
            guard target.id == old.id || (sameSeries && target.active &&
                    (scope == .all || (scope == .future && target.start >= old.start))) else { return nil }
            var new = clean
            new.id = target.id
            new.revision = target.revision + 1
            new.relationship = target.relationship
            if target.id != old.id {
                guard let shifted = cal.date(byAdding: .day, value: dayOffset, to: target.start),
                      let time = cal.date(bySettingHour: cal.component(.hour, from: clean.start),
                                          minute: cal.component(.minute, from: clean.start), second: 0, of: shifted)
                else { throw AssistantError.invalidDate }
                new.start = time
                if clean.state == old.state { new.state = target.state }
            }
            return PlanChange(before: target, after: new)
        }
        return PlanningProposal(reason: "Revisar \(changed.count) atividade(s). As demais ficam como estão.",
                                changes: changed, basis: version)
    }

    func reorganize(from now: Date) -> PlanningProposal {
        var preview = self
        var changes: [PlanChange] = []
        let limit = now.addingTimeInterval(7 * 86400)
        let sorted = events.sorted { a, b in
            if a.important != b.important { return !a.important }
            return a.start < b.start
        }
        for e in sorted where e.start >= now && e.start < limit && e.active && !e.fixed && e.style == .timed {
            guard !preview.conflicts(e).isEmpty, let i = preview.events.firstIndex(where: { $0.id == e.id }),
                  let next = preview.freeTime(for: e, after: max(now, e.start)), next != e.start, next < limit else { continue }
            var moved = e
            moved.start = next
            moved.revision += 1
            moved.state = .approved
            preview.events[i] = moved
            changes.append(PlanChange(before: e, after: moved))
        }
        return PlanningProposal(reason: "Resolver sobreposições e preservar pausas de \(availability.gap) minutos nos próximos 7 dias. Compromissos fixos e atividades concluídas serão preservados.", changes: changes, basis: version)
    }

    /// A versão protege o intervalo entre a exibição da proposta e a aprovação pelo usuário.
    mutating func approve(_ proposal: PlanningProposal, at date: Date = Date()) throws {
        guard proposal.basis == version, !proposal.changes.isEmpty, proposal.approvedAt == nil,
              Set(proposal.changes.map(\.id)).count == proposal.changes.count else { throw AssistantError.stale }
        var next = events
        for change in proposal.changes {
            let new = try change.after.validated()
            guard new.state != .proposed else { throw AssistantError.needsApproval }
            if let old = change.before {
                guard old.id == new.id, let pos = next.firstIndex(of: old) else { throw AssistantError.stale }
                next[pos] = new
            } else {
                guard !next.contains(where: { $0.id == new.id || ($0.active && $0.start == new.start &&
                    $0.title.spokenWords == new.title.spokenWords && $0.category == new.category) }) else {
                    throw AssistantError.conflict
                }
                next.append(new)
            }
        }
        var applied = proposal
        applied.approvedAt = date
        events = next
        history.insert(applied, at: 0)
        version += 1
    }

    func reversal() throws -> PlanningProposal {
        guard let latest = history.first, latest.basis + 1 == version,
              !latest.reason.hasPrefix("Desfazer") else { throw AssistantError.stale }
        let changes = try latest.changes.map { change -> PlanChange in
            guard events.contains(change.after) else { throw AssistantError.stale }
            var revert = change.before ?? change.after
            if change.before == nil { revert.state = .cancelled }
            revert.revision = change.after.revision + 1
            return PlanChange(before: change.after, after: revert)
        }
        return PlanningProposal(reason: "Desfazer a última alteração. Adições serão marcadas como canceladas.",
                                changes: changes, basis: version)
    }
}
