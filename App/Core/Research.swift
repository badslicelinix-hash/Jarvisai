import Foundation

enum JobPhase: String, Codable {
    case running = "Em execução", paused = "Em pausa", finished = "Finalizada", cancelled = "Cancelada", failed = "Interrompida"
    var terminal: Bool { self == .finished || self == .cancelled }
}

enum ResearchRole: String, CaseIterable, Codable {
    case background = "Contexto", sources = "Publicações", technical = "Análise técnica"
    func serviceURL(_ term: String) throws -> URL {
        var url = URLComponents()
        url.scheme = "https"
        if self == .sources {
            url.host = "api.crossref.org"
            url.path = "/works"
            url.queryItems = [URLQueryItem(name: "query.bibliographic", value: term), URLQueryItem(name: "rows", value: "3"),
                              URLQueryItem(name: "select", value: "DOI,title,published,URL,publisher")]
        } else {
            url.host = self == .background ? "pt.wikipedia.org" : "en.wikipedia.org"
            url.path = "/w/rest.php/v1/search/page"
            url.queryItems = [URLQueryItem(name: "q", value: term), URLQueryItem(name: "limit", value: "3")]
        }
        guard let result = url.url else { throw AssistantError.invalidValue }
        return result
    }
}

struct Finding: Identifiable, Codable, Equatable {
    var source: Source
    var excerpt: String
    var role: ResearchRole
    var accessed = Date()
    var id: String { source.link }
}

struct ResearchStep: Identifiable, Codable, Equatable {
    var id = UUID()
    var role: ResearchRole
    var phrase: String
    var cycle: Int
    var completed: Date?
    var attempts = 0
    var issue: String?
    var added = 0
}

struct ResearchJob: Identifiable, Codable, Equatable {
    var id = UUID()
    var subject: String
    var started: Date
    var updated: Date
    var deadline: Date
    var priority = false
    var phase = JobPhase.running
    var steps: [ResearchStep]
    var findings: [Finding] = []
    var report = ""
    var history: [String] = []
    var lastIssue: String?
    var completed: Int { steps.filter { $0.completed != nil }.count }
    var currentCycle: Int? { steps.first { $0.completed == nil }?.cycle }
    var cycles: Int { (steps.last?.cycle ?? 0) + 1 }
    var interval: Double { deadline.timeIntervalSince(started) / Double(max(1, cycles)) }
    var nextDate: Date { started.addingTimeInterval(Double(currentCycle ?? cycles) * interval) }

    static func plan(_ subject: String, minutes: Int, now: Date = Date()) throws -> Self {
        let prompt = try ContentGuard.clean(subject, limit: 360)
        guard (1...60).contains(minutes) else { throw AssistantError.invalidValue }
        let keywords = prompt.spokenWords.split(separator: " ").filter { $0.count >= 4 }.map(String.init)
        let technical = ["jogo", "multiplayer", "servidor", "tecnologia", "codigo", "programacao", "aplicativo", "software"]
        let complex = keywords.count > 4 || technical.contains(where: { prompt.spokenWords.contains($0) })
        let roles: [ResearchRole] = complex ? [.background, .sources, .technical] : [.background, .sources]
        let rounds = minutes < 3 ? 1 : minutes < 15 ? 2 : minutes < 30 ? 3 : 4
        var steps: [ResearchStep] = []
        let narrowed = keywords.suffix(4).joined(separator: " ")
        let root = narrowed.isEmpty ? prompt : narrowed
        let game = prompt.spokenWords.contains("multiplayer")
        let angles = game ? ["multiplayer game", "multiplayer server architecture", "network latency", "survival game design"] :
            [prompt, root + " fundamentos", root + " evidências", root + " limitações"]
        for round in 0..<rounds {
            for role in roles {
                var q = angles[round]
                if role == .background && round == 0 { q = root }
                if role == .technical && game { q += [" development", " hosting", " optimization", " gameplay"][round] }
                steps.append(ResearchStep(role: role, phrase: q, cycle: round))
            }
        }
        return ResearchJob(subject: prompt, started: now, updated: now,
                           deadline: now.addingTimeInterval(Double(minutes * 60)), steps: steps,
                           history: ["Pesquisa autorizada · \(steps.count) consultas no máximo, sem contar novas tentativas."])
    }

    mutating func receive(_ stepID: UUID, values: [Finding], error: AssistantError?, at now: Date) throws {
        guard phase == .running, now <= deadline, let i = steps.firstIndex(where: { $0.id == stepID }),
              steps[i].completed == nil, steps[i].cycle == currentCycle, now >= nextDate else { throw AssistantError.stale }
        updated = now
        steps[i].attempts += 1
        steps[i].issue = error?.message
        steps[i].completed = now
        for finding in values where finding.source.safeURL != nil && finding.role == steps[i].role {
            guard !findings.contains(where: { $0.id == finding.id || $0.source.title.spokenWords == finding.source.title.spokenWords }) else { continue }
            findings.append(finding)
            steps[i].added += 1
        }
        history.append(steps[i].role.rawValue + " · " + (error?.message ?? "\(steps[i].added) referência(s) nova(s)."))
        if completed == steps.count && findings.isEmpty { stop(.failed, reason: "Nenhuma fonte verificável foi obtida.", at: now) }
    }

    mutating func stop(_ new: JobPhase, reason: String, at now: Date) {
        guard !phase.terminal else { return }
        phase = new
        updated = now
        history.append(reason)
        lastIssue = new == .failed ? reason : nil
        if new == .finished || new == .failed { report = synthesize() }
    }

    mutating func finish(at now: Date) {
        guard !phase.terminal, now >= deadline else { return }
        if completed != steps.count || findings.isEmpty || phase != .running {
            stop(.failed, reason: "O prazo acabou sem todas as consultas. Resultados parciais preservados.", at: now)
        } else {
            let issues = steps.filter { $0.issue != nil }.count
            stop(.finished, reason: issues == 0 ? "Ciclos concluídos." : "\(issues) consulta(s) falharam. Confira as limitações.", at: now)
        }
    }

    mutating func resume(at now: Date) throws {
        guard [.paused, .failed].contains(phase), now < deadline else { throw AssistantError.invalidDate }
        for i in steps.indices where steps[i].issue != nil && steps[i].attempts < 2 {
            steps[i].completed = nil
            steps[i].issue = nil
        }
        guard completed < steps.count || !findings.isEmpty else { throw AssistantError.unavailable }
        phase = .running
        lastIssue = nil
        updated = now
        history.append("Retomada autorizada, com o prazo original.")
    }

    func synthesize() -> String {
        guard !findings.isEmpty else { return "Nenhuma fonte confirmada. Não há base para uma conclusão." }
        let sources = findings.filter { $0.role == .sources }
        let contextual = findings.filter { $0.role != .sources }
        let failed = steps.filter { $0.issue != nil || $0.completed == nil }.count
        var lines = ["Pesquisa · " + subject, "\(findings.count) referências distintas em \(completed) consultas encerradas. \(failed) consultas incompletas ou com falha."]
        if let item = contextual.first { lines.append("Contexto encontrado em “\(item.source.title)”\n" + item.excerpt) }
        if let item = sources.first { lines.append("Para conferir na literatura, comece por “\(item.source.title)” · " + item.excerpt) }
        let common = Set(subject.spokenWords.split(separator: " ").filter { $0.count >= 5 })
        let relevant = findings.filter { !common.isDisjoint(with: $0.source.title.spokenWords.split(separator: " ")) }.count
        if relevant == 0 {
            lines.append("Os títulos não coincidem diretamente com os termos principais. Refine a consulta antes de concluir.")
        } else {
            lines.append("\(relevant) títulos retomam termos da pergunta. Isso indica pertinência, sem demonstrar consenso.")
        }
        lines.append(sources.isEmpty ? "Faltam referências bibliográficas para comparar com a enciclopédia." :
                     "Os registros da Crossref identificam publicações. Verifique o texto integral antes de adotar suas conclusões.")
        lines.append("Triagem local baseada em títulos e trechos. Divergências e datas de publicação precisam de conferência nas fontes.")
        return lines.joined(separator: "\n\n")
    }
}

enum ResearchDecoder {
    struct Wikipedia: Decodable {
        struct Page: Decodable { let title: String; let key: String; let excerpt: String? }
        var pages: [Page]
    }
    struct Crossref: Decodable {
        struct Message: Decodable {
            struct Article: Decodable {
                let DOI: String
                let title: [String]?
                let publisher: String?
                let published: [String: [[Int]]]?
            }
            let items: [Article]
        }
        let message: Message
    }

    static func decode(_ data: Data, role: ResearchRole, date: Date) throws -> [Finding] {
        guard data.count <= 1_000_000 else { throw AssistantError.malformed }
        if role == .sources {
            guard let response = try? JSONDecoder().decode(Crossref.self, from: data) else { throw AssistantError.malformed }
            return response.message.items.prefix(3).compactMap { article in
                guard let title = article.title?.first, !title.trimmed.isEmpty, article.DOI.hasPrefix("10."),
                      !article.DOI.contains(where: { $0.isWhitespace }) else { return nil }
                let year = article.published?["date-parts"]?.first?.first
                let publisher = (article.publisher ?? "Editora não informada").limited(160)
                let detail = publisher + (year.map { " · \($0)" } ?? " · data não informada")
                let source = Source(title: title.limited(200), link: "https://doi.org/" + article.DOI)
                return Finding(source: source, excerpt: detail, role: role, accessed: date)
            }
        }
        guard let response = try? JSONDecoder().decode(Wikipedia.self, from: data) else { throw AssistantError.malformed }
        return response.pages.prefix(3).compactMap { page in
            let host = role == .background ? "pt.wikipedia.org" : "en.wikipedia.org"
            var components = URLComponents()
            components.scheme = "https"
            components.host = host
            components.path = "/wiki/" + page.key
            guard let link = components.url?.absoluteString, !page.title.trimmed.isEmpty else { return nil }
            var inside = false
            var snippet = ""
            for character in page.excerpt ?? "" {
                if character == "<" { inside = true }
                else if character == ">" { inside = false }
                else if !inside { snippet.append(character) }
            }
            let source = Source(title: page.title.limited(200), link: link)
            return Finding(source: source, excerpt: snippet.limited(400), role: role, accessed: date)
        }
    }
}
