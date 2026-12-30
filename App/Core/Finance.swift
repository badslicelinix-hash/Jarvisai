import Foundation

enum Money {
    /// Quantias em centavos. Aceita vírgula brasileira ou ponto decimal de extrato.
    static func parse(_ raw: String) throws -> Int64 {
        var value = raw.trimmed.replacingOccurrences(of: "R$", with: "").trimmed
        let sign: Int64 = value.hasPrefix("-") ? -1 : 1
        if value.hasPrefix("-") || value.hasPrefix("+") { value.removeFirst() }
        if value.contains(",") {
            let pieces = value.components(separatedBy: ",")
            guard pieces.count == 2, !pieces[1].contains(".") else { throw AssistantError.invalidValue }
            let thousands = pieces[0].components(separatedBy: ".")
            if thousands.count > 1 {
                guard (1...3).contains(thousands[0].count), thousands.dropFirst().allSatisfy({ $0.count == 3 })
                else { throw AssistantError.invalidValue }
            }
            value = thousands.joined() + "." + pieces[1]
        }
        let pieces = value.components(separatedBy: ".")
        guard (1...2).contains(pieces.count), !pieces[0].isEmpty, pieces[0].count <= 10,
              pieces[0].allSatisfy({ $0.isNumber }), let amount = Int64(pieces[0]) else { throw AssistantError.invalidValue }
        var fraction: Int64 = 0
        if pieces.count == 2 {
            guard (1...2).contains(pieces[1].count), pieces[1].allSatisfy({ $0.isNumber }),
                  let digits = Int64(pieces[1]) else { throw AssistantError.invalidValue }
            fraction = digits * (pieces[1].count == 1 ? 10 : 1)
        }
        return sign * (amount * 100 + fraction)
    }

    static func brl(_ cents: Int64) -> String {
        let n = abs(cents)
        return (cents < 0 ? "−" : "") + "R$ " + String(n/100) + "," + (n%100 < 10 ? "0" : "") + String(n%100)
    }
}

enum ExpenseType: String, CaseIterable, Codable {
    case food = "Alimentação", travel = "Transporte", home = "Moradia", study = "Estudos", fun = "Lazer", income = "Renda", other = "Outros"
}

struct Movement: Identifiable, Equatable, Codable {
    var id = UUID()
    var date: Date
    var title: String
    var cents: Int64
    var category: ExpenseType
    var localReference: String?
    var imported = false

    func duplicate(of item: Movement, calendar c: Calendar = .current) -> Bool {
        if let a = localReference, let b = item.localReference { return a == b }
        return cents == item.cents && title.spokenWords == item.title.spokenWords && c.isDate(date, inSameDayAs: item.date)
    }
    var valid: Bool {
        !title.trimmed.isEmpty && title.count <= 180 && !ContentGuard.privateText(title) && cents != 0 &&
        (-999_999_999_999...999_999_999_999).contains(cents)
    }
}
struct SavingsGoal: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var target: Int64
    var saved: Int64
}

struct Ledger: Codable, Equatable {
    var items: [Movement] = []
    var goals: [SavingsGoal] = []
    var lastImport: Date?
    func period(_ date: Date, calendar c: Calendar = .current) -> [Movement] {
        items.filter { c.isDate($0.date, equalTo: date, toGranularity: .month) }.sorted { $0.date > $1.date }
    }
    static func totals(_ rows: [Movement]) -> (income: Int64, expenses: Int64) {
        var plus: Int64 = 0
        var minus: Int64 = 0
        for item in rows {
            if item.cents > 0 { plus += item.cents } else { minus -= item.cents }
        }
        return (plus, minus)
    }
    func recurring(calendar c: Calendar = .current) -> [String] {
        var periods: [String: Set<Int>] = [:]
        for row in items where row.cents < 0 {
            let month = c.component(.year, from: row.date) * 12 + c.component(.month, from: row.date)
            periods[row.title.spokenWords, default: []].insert(month)
        }
        return periods.filter { $0.value.count >= 2 }.map(\.key).sorted()
    }
    func report(at month: Date = Date()) -> String {
        let list = period(month)
        guard !list.isEmpty else { return "Não há lançamentos nesse mês. Cadastre ou importe um extrato para calcular os totais." }
        let sum = Self.totals(list)
        var lines = ["Entradas · " + Money.brl(sum.income), "Saídas · " + Money.brl(sum.expenses),
                     "Resultado do mês · " + Money.brl(sum.income - sum.expenses)]
        for cat in ExpenseType.allCases {
            let spend = Self.totals(list.filter { $0.category == cat }).expenses
            if spend > 0 { lines.append(cat.rawValue + " · " + Money.brl(spend)) }
        }
        return lines.joined(separator: "\n") + "\nSomente os registros locais. O saldo do banco pode ser diferente."
    }

    static func assessment(goal: String, cost: Int64?, available: Int64?, reserved: Int64?, age: Int?) -> String {
        guard !goal.trimmed.isEmpty, let cost, cost > 0, let available, available >= 0,
              let reserved, reserved >= 0 else {
            return "Faltam o objetivo, o preço, o dinheiro disponível ou os compromissos previstos. Informe zero se não houver compromissos."
        }
        let remainder = available - reserved - cost
        var result = "Após reservar " + Money.brl(reserved) + " e pagar " + Money.brl(cost) + ", o valor restante seria " + Money.brl(remainder) + ". "
        if remainder < 0 { result += "A compra comprometeria recursos já necessários. Considere esperar ou buscar uma alternativa mais barata." }
        else if remainder == 0 { result += "A compra consumiria toda a margem informada. Vale adiar para preservar uma reserva." }
        else { result += "O valor cabe nos números informados. Para “" + goal.limited(100) + "”, compare utilidade, manutenção e alternativas antes de decidir." }
        if let age, age < 18 { result += "Converse com um responsável antes de assumir compromissos." }
        result += " A conta não prevê imprevistos, juros ou despesas omitidas."
        return result
    }

    mutating func add(_ entries: [Movement], fromImport: Bool = false) throws -> Int {
        guard !entries.isEmpty, entries.count <= 2000, items.count + entries.count <= 20_000,
              entries.allSatisfy({ $0.valid }) else { throw AssistantError.invalidValue }
        var result = items
        let count = result.count
        for item in entries where !result.contains(where: { $0.id == item.id || $0.duplicate(of: item) }) { result.append(item) }
        guard result.count > count else { throw AssistantError.conflict }
        items = result
        if fromImport { lastImport = Date() }
        return items.count - count
    }
}

/// Importação iniciada pelo usuário. Somente arquivos CSV, sem login no banco ou chamada de rede.
enum StatementReader {
    static func rows(_ value: String, calendar: Calendar = .current) throws -> [Movement] {
        guard value.utf8.count <= 1_500_000 else { throw AssistantError.fileSize }
        let lines = value.split(whereSeparator: { $0.isNewline }).map(String.init)
        guard let raw = lines.first, (2...2001).contains(lines.count) else { throw AssistantError.fileType }
        let separator: Character = raw.contains(";") ? ";" : ","
        let fields = try split(raw, separator: separator).map { $0.spokenWords }
        let card = fields.contains("amount") && fields.contains("title")
        guard let when = fields.firstIndex(where: { ["data", "date"].contains($0) }),
              let label = fields.firstIndex(where: { ["descricao", "title"].contains($0) }),
              let amount = fields.firstIndex(where: { ["valor", "amount"].contains($0) }) else {
            throw AssistantError.fileType
        }
        let reference = fields.firstIndex(of: "identificador")
        return try lines.dropFirst().map { line in
            let cells = try split(line, separator: separator)
            guard cells.count == fields.count else { throw AssistantError.fileType }
            let date = try DayText.parse(cells[when], calendar: calendar)
            let cents = try Money.parse(cells[amount]) * (card ? -1 : 1)
            let name = cells[label].trimmed
            let title = ContentGuard.privateText(name) ? "Lançamento com descrição protegida" : name.limited(180)
            let uuid = reference.flatMap { UUID(uuidString: cells[$0].trimmed) }
            let result = Movement(date: date, title: title, cents: cents, category: cents > 0 ? .income : .other,
                                  localReference: uuid?.uuidString, imported: true)
            guard result.valid else { throw AssistantError.invalidValue }
            return result
        }
    }

    static func split(_ line: String, separator: Character) throws -> [String] {
        var parts: [String] = []
        var value = ""
        var quoted = false
        var at = line.startIndex
        while at < line.endIndex {
            let token = line[at]
            at = line.index(after: at)
            if token == "\"" {
                if quoted && at < line.endIndex && line[at] == "\"" { value.append("\""); at = line.index(after: at) }
                else { quoted.toggle() }
            } else if token == separator && !quoted {
                parts.append(value.trimmed)
                value = ""
            } else { value.append(token) }
        }
        guard !quoted else { throw AssistantError.fileType }
        parts.append(value.trimmed)
        return parts
    }
}

enum DayText {
    static func parse(_ value: String, time: String = "00:00", calendar c: Calendar = .current) throws -> Date {
        let raw = value.trimmed.split(whereSeparator: { $0 == "-" || $0 == "/" })
        let parts = raw.compactMap { Int($0) }
        let clock = time.trimmed.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 3 && raw.count == 3 && clock.count == 2,
              (0...23).contains(clock[0]) && (0...59).contains(clock[1]) else { throw AssistantError.invalidDate }
        let y = raw[0].count == 4 ? parts[0] : parts[2]
        let d = raw[0].count == 4 ? parts[2] : parts[0]
        guard (1900...2200).contains(y), (1...12).contains(parts[1]), (1...31).contains(d) else { throw AssistantError.invalidDate }
        let components = DateComponents(year: y, month: parts[1], day: d, hour: clock[0], minute: clock[1])
        guard let date = c.date(from: components), c.component(.day, from: date) == d,
              c.component(.hour, from: date) == clock[0] else { throw AssistantError.invalidDate }
        return date
    }

    static func label(_ date: Date, calendar c: Calendar = .current) -> String {
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return pad(c.component(.day, from: date)) + "/" + pad(c.component(.month, from: date)) + "/" + String(c.component(.year, from: date))
    }
}
