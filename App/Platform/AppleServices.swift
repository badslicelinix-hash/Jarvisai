#if os(iOS)
import EventKit
import UIKit
import UserNotifications
import Foundation

struct AppleItem: Identifiable, Equatable {
    let id: String
    let title: String
    var date: Date?
    var subtitle: String
}

@MainActor final class AppleServices {
    private let events = EKEventStore()
    private let notifications = UNUserNotificationCenter.current()
    private let noticePrefix = "jarvis.notice."

    private func access(_ kind: EKEntityType) async throws {
        let status = EKEventStore.authorizationStatus(for: kind)
        if status == .fullAccess { return }
        guard status == .notDetermined || (kind == .event && status == .writeOnly) else {
            throw AssistantError.devicePermission
        }
        let allowed: Bool
        do {
            if kind == .event { allowed = try await events.requestFullAccessToEvents() }
            else { allowed = try await events.requestFullAccessToReminders() }
        } catch { throw AssistantError.devicePermission }
        guard allowed && EKEventStore.authorizationStatus(for: kind) == .fullAccess else {
            throw AssistantError.devicePermission
        }
    }

    func upcoming(now: Date = Date()) async throws -> [AppleItem] {
        try await access(.event)
        try Task.checkCancellation()
        let end = Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(604800)
        let predicate = events.predicateForEvents(withStart: now, end: end, calendars: nil)
        let results = events.events(matching: predicate).sorted { $0.startDate < $1.startDate }
        return results.prefix(80).enumerated().map { index, item in
            AppleItem(id: "\(index)-" + item.calendarItemIdentifier, title: item.title ?? "Evento",
                      date: item.startDate, subtitle: item.isAllDay ? "Dia inteiro" : "Calendário")
        }
    }

    func reminders() async throws -> [AppleItem] {
        try await access(.reminder)
        try Task.checkCancellation()
        let query = events.predicateForReminders(in: nil)
        let items: [AppleItem]? = await withCheckedContinuation { continuation in
            _ = events.fetchReminders(matching: query) { result in
                let list = result?.filter { !$0.isCompleted }.map { item in
                    AppleItem(id: item.calendarItemIdentifier, title: item.title ?? "Lembrete",
                              date: item.dueDateComponents?.date, subtitle: "Lembretes")
                }
                continuation.resume(returning: list)
            }
        }
        try Task.checkCancellation()
        guard let items else { throw AssistantError.unavailable }
        return Array(items.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }.prefix(80))
    }

    /// Autorização é reconferida após cada diálogo assíncrono e imediatamente antes de escrever.
    func perform(_ op: PlanAction, id: UUID, stillAllowed: @MainActor () -> Bool) async throws -> String {
        try op.validate(now: Date())
        guard stillAllowed() else { throw AssistantError.disabled }
        switch op {
        case .event(let title, let start, let end):
            try await access(.event)
            guard let calendar = events.defaultCalendarForNewEvents, calendar.allowsContentModifications else {
                throw AssistantError.noCalendar
            }
            guard stillAllowed() else { throw AssistantError.disabled }
            try op.validate(now: Date())
            let event = EKEvent(eventStore: events)
            event.calendar = calendar
            event.title = title
            event.startDate = start
            event.endDate = end
            do { try events.save(event, span: .thisEvent, commit: true) }
            catch { throw AssistantError.uncertain }
            guard let identifier = event.eventIdentifier, let confirmed = events.event(withIdentifier: identifier),
                  confirmed.title == title, abs(confirmed.startDate.timeIntervalSince(start)) < 61,
                  abs(confirmed.endDate.timeIntervalSince(end)) < 61 else { throw AssistantError.uncertain }
            return "Evento confirmado no Calendário em " + LocalDate.label(start) + "."
        case .reminder(let title, let due):
            try await access(.reminder)
            guard let calendar = events.defaultCalendarForNewReminders(), calendar.allowsContentModifications else {
                throw AssistantError.noCalendar
            }
            guard stillAllowed() else { throw AssistantError.disabled }
            try op.validate(now: Date())
            let reminder = EKReminder(eventStore: events)
            reminder.calendar = calendar
            reminder.title = title
            reminder.dueDateComponents = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
            do { try events.save(reminder, commit: true) } catch { throw AssistantError.uncertain }
            guard let saved = events.calendarItem(withIdentifier: reminder.calendarItemIdentifier) as? EKReminder,
                  saved.title == title, let when = saved.dueDateComponents?.date,
                  abs(when.timeIntervalSince(due)) < 61 else { throw AssistantError.uncertain }
            return "Lembrete confirmado para " + LocalDate.label(due) + "."
        case .notification(let at):
            let granted: Bool
            do { granted = try await notifications.requestAuthorization(options: [.alert, .sound]) }
            catch { throw AssistantError.devicePermission }
            guard granted else { throw AssistantError.devicePermission }
            guard stillAllowed() else { throw AssistantError.disabled }
            try op.validate(now: Date())
            let identifier = noticePrefix + id.uuidString
            let content = UNMutableNotificationContent()
            content.title = "JARVIS"
            content.body = "Está na hora de revisar sua agenda."
            content.sound = .default
            let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            do { try await notifications.add(request) } catch { throw AssistantError.uncertain }
            let scheduled = await notifications.pendingNotificationRequests()
            guard scheduled.contains(where: { $0.identifier == identifier }) else { throw AssistantError.uncertain }
            return "Aviso agendado no iPhone para \(LocalDate.label(at)). O iOS controla a entrega."
        case .map(let place):
            guard let url = Self.mapURL(place) else { throw AssistantError.noDestination }
            let opened = await UIApplication.shared.open(url, options: [:])
            guard opened else { throw AssistantError.noDestination }
            return "O iPhone aceitou a abertura do Mapas. Confirme o trajeto no aplicativo."
        default: throw AssistantError.invalidState
        }
    }

    static func mapURL(_ place: String) -> URL? {
        guard !place.trimmed.isEmpty else { return nil }
        var target = URLComponents()
        target.scheme = "https"
        target.host = "maps.apple.com"
        target.path = "/"
        target.queryItems = [URLQueryItem(name: "daddr", value: place.trimmed)]
        return target.url
    }

    func notices() async -> [AppleItem] {
        let requests = await notifications.pendingNotificationRequests()
        return requests.filter { $0.identifier.hasPrefix(noticePrefix) }.map { item in
            let date = (item.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            return AppleItem(id: item.identifier, title: item.content.body, date: date, subtitle: "Aviso local")
        }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    func cancelNotice(_ id: String) async -> Bool {
        guard id.hasPrefix(noticePrefix) else { return false }
        notifications.removePendingNotificationRequests(withIdentifiers: [id])
        let remaining = await notifications.pendingNotificationRequests()
        return !remaining.contains(where: { $0.identifier == id })
    }

    func removeNotices() {
        notifications.removeAllPendingNotificationRequests()
        notifications.removeAllDeliveredNotifications()
    }
}
#endif
