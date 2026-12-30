import Foundation

/// Interpreta apenas indicações de tempo delimitadas. Nunca inventa dia ou horário.
enum Schedule {
    struct DatedTitle: Equatable {
        let title: String
        let date: Date
    }

    static func datedTitle(_ value: String, now: Date, calendar: Calendar) throws -> DatedTitle? {
        let cleaned = value.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".?!"))
        let tokens = cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let normalized = tokens.map { $0.normalizedPT.trimmingCharacters(in: CharacterSet(charactersIn: ",;")) }
        guard let index = normalized.lastIndex(where: { $0 == "amanha" || $0 == "hoje" }) else { return nil }
        guard !normalized.prefix(index).contains(where: { $0 == "amanha" || $0 == "hoje" }) else {
            throw AssistantError.invalidDate
        }
        var days = normalized[index] == "amanha" ? 1 : 0
        var boundary = index
        if days == 1 && index >= 2 && normalized[index - 2] == "depois" && normalized[index - 1] == "de" {
            days = 2
            boundary -= 2
        }
        if boundary > 0 && normalized[boundary - 1] == "para" { boundary -= 1 }
        var time = Array(normalized.dropFirst(index + 1))
        if let first = time.first, ["as", "a", "pelas"].contains(first) { time.removeFirst() }
        let label = tokens.prefix(boundary).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.-:"))
        guard !label.isEmpty && !time.isEmpty else { throw AssistantError.invalidDate }
        let clock = try components(time)
        guard let base = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) else {
            throw AssistantError.invalidDate
        }
        var dateParts = calendar.dateComponents([.year, .month, .day], from: base)
        dateParts.hour = clock.hour
        dateParts.minute = clock.minute
        dateParts.second = 0
        guard let date = calendar.date(from: dateParts), date > now, calendar.isDate(date, inSameDayAs: base),
              calendar.component(.hour, from: date) == clock.hour, calendar.component(.minute, from: date) == clock.minute
        else { throw AssistantError.invalidDate }
        return DatedTitle(title: label, date: date)
    }

    private static func components(_ words: [String]) throws -> (hour: Int, minute: Int) {
        var string = words.joined(separator: " ")
        var afternoon = false
        var morning = false
        for suffix in [" da tarde", " da noite", " da manha"] where string.hasSuffix(suffix) {
            afternoon = suffix != " da manha"
            morning = !afternoon
            string.removeLast(suffix.count)
            break
        }
        let half = string.hasSuffix(" e meia")
        if half { string.removeLast(" e meia".count) }
        if string.hasSuffix(" horas") { string.removeLast(" horas".count) }
        else if string.hasSuffix(" hora") { string.removeLast(" hora".count) }
        let names: [String: Int] = ["uma": 1, "duas": 2, "tres": 3, "quatro": 4, "cinco": 5, "seis": 6,
                                    "sete": 7, "oito": 8, "nove": 9, "dez": 10, "onze": 11, "doze": 12,
                                    "meio-dia": 12, "meio dia": 12, "meia-noite": 0]
        var h = 0
        var m = half ? 30 : 0
        if let spoken = names[string] {
            h = spoken
        } else {
            let clock = string.replacingOccurrences(of: " h", with: "h").replacingOccurrences(of: "h ", with: "h")
            let pieces = clock.split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "h" })
            guard pieces.count <= 2, let raw = pieces.first, (1...2).contains(raw.count),
                  raw.allSatisfy({ $0.isNumber }), let hour = Int(raw) else { throw AssistantError.invalidDate }
            h = hour
            if pieces.count == 2 {
                let tail = pieces[1]
                if tail.isEmpty && clock.hasSuffix("h") { /* hora inteira */ }
                else if tail.count == 2, tail.allSatisfy({ $0.isNumber }), let minutes = Int(tail), !half { m = minutes }
                else { throw AssistantError.invalidDate }
            }
        }
        if afternoon {
            guard h >= 1 && h <= 12 else { throw AssistantError.invalidDate }
            if h != 12 { h += 12 }
        }
        if morning && h >= 12 { throw AssistantError.invalidDate }
        guard (0...23).contains(h), (0...59).contains(m) else { throw AssistantError.invalidDate }
        return (h, m)
    }

    static func offset(_ text: String, now: Date) throws -> Date {
        let values = text.normalizedPT.trimmingCharacters(in: CharacterSet(charactersIn: ".?!")).split(separator: " ")
        guard values.count == 2, values[0].allSatisfy({ $0.isNumber }),
              let number = Int(values[0]), (1...10_080).contains(number) else {
            throw AssistantError.invalidDate
        }
        let multiplier: Int
        switch values[1] {
        case "minutos", "minuto", "min": multiplier = 60
        case "horas", "hora", "h": multiplier = 3600
        default: throw AssistantError.invalidDate
        }
        guard number * multiplier <= 604_800 else { throw AssistantError.invalidDate }
        return now.addingTimeInterval(TimeInterval(number * multiplier))
    }
}
