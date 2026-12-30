import Foundation

enum AssistantIntent: Equatable {
    case theme(VisualStyle), undoTheme, home(LightAdjustment, String), planner, plannerDay(Date)
    case event(PlannerEvent), reorganize, week, workout, trainingStatus, challenge(UUID)
    case money, expenses, simulation, research(String, Int), jobs, routine(UUID), profile
    case clarify(String)
}

/// Resolução local por conceitos, horário e contexto autorizado. Em caso de dúvida pede revisão.
enum IntentCenter {
    static func route(_ text: String, db: Workspace, now: Date = Date(), calendar: Calendar = .current) throws -> AssistantIntent? {
        var original = try ContentGuard.clean(text, limit: 6000)
        if original.spokenWords.hasPrefix("jarvis ") {
            original = String(original.dropFirst(6)).trimmingCharacters(in: CharacterSet(charactersIn: ",.: "))
        }
        let words = original.spokenWords
        let tokens = words.split(separator: " ").map(String.init)
        let set = Set(tokens)
        func any(_ list: [String]) -> Bool { list.contains(where: { set.contains($0) }) }
        func contains(_ list: [String]) -> Bool { list.contains(where: { words.contains($0) }) }
        if any(["nao", "nunca", "evite", "cancele"]) && any(["luz", "luzes", "iluminacao", "tema", "interface", "rotina"]) {
            return .clarify("Não alterei nada. Revise a ação desejada no painel correspondente.")
        }
        if words == "meu perfil" || words == "editar perfil" { return .profile }
        if ["andamento das pesquisas", "minhas pesquisas", "tarefas em andamento", "meus trabalhos", "central de tarefas"].contains(words) { return .jobs }
        if ["pesquise", "pesquisar", "investigue", "pesquisa"].contains(tokens.first ?? ""),
           let unit = tokens.firstIndex(where: { ["minuto", "minutos", "min"].contains($0) }), unit >= 2,
           let minutes = Int(tokens[unit - 1]) {
            let after = tokens.dropFirst(unit + 1).joined(separator: " ")
            let before = tokens.dropFirst().prefix(unit - 2).filter { !["por", "durante"].contains($0) }.joined(separator: " ")
            let subject = [before, after].filter { !$0.isEmpty }.joined(separator: " ")
            if !(1...60).contains(minutes) || subject.isEmpty {
                return .clarify("Informe o tema e um prazo entre 1 e 60 minutos.")
            }
            return .research(subject, minutes)
        }
        if contains(["volte para o azul tradicional", "azul tradicional", "tema original", "restaurar o visual"]) { return .theme(VisualStyle()) }
        if any(["desfaca", "desfazer"]) && any(["tema", "cor", "aparencia", "visual"]) { return .undoTheme }
        if any(["tela", "interface", "tema", "visual", "nucleo", "aparencia"]) &&
            any(["deixe", "deixa", "coloque", "mude", "quero", "ajuste", "troque", "tema"]) {
            if any(["luz", "luzes", "iluminacao"]) { return .clarify("Você quer mudar a interface ou as luzes da casa?") }
            if any(["discreto", "discreta", "suave"]) { return .theme(.quiet) }
            var style = db.hub.style
            if any(["cinematografico", "cinematografica"]) { style.motion = true; style.glow = 1; return .theme(style) }
            guard let tint = TintChoice.infer(words) else { return .clarify("Qual cor você quer usar na interface?") }
            if !set.contains("nucleo") { style.accent = tint }
            style.core = tint
            return .theme(style)
        }
        if ["planner", "abrir planner", "abrir calendario", "calendario pessoal"].contains(words) { return .planner }
        if any(["semana", "semanal", "horarios", "rotina", "agenda"]) && contains(["reorgan", "redistrib", "replanej", "muito cheia", "sobrecarreg"]) {
            return .reorganize
        }
        if contains(["revisao semanal", "resuma a semana", "como foi minha semana", "revisar minha semana"]) { return .week }
        if any(["planner", "agenda", "atividades", "compromissos", "calendario"]) &&
            any(["hoje", "amanha", "dia"]) && !any(["novo", "nova", "crie", "adicione", "agende", "marque", "reserve"]) {
            let add = set.contains("amanha") ? (set.contains("depois") ? 2 : 1) : 0
            return .plannerDay(calendar.date(byAdding: .day, value: add, to: now) ?? now)
        }
        for prefix in ["no planner", "agende no planner", "marque no planner", "proponha no planner", "atividade", "reserve", "agende"] {
            if words.hasPrefix(prefix + " ") && !words.hasPrefix("agende um evento") {
                let raw = original.split(whereSeparator: { $0.isWhitespace }).dropFirst(prefix.split(separator: " ").count).joined(separator: " ")
                guard let slot = try Schedule.datedTitle(raw, now: now, calendar: calendar) else {
                    return .clarify("Use o nome, dia e hora, por exemplo “Agende no Planner estudar amanhã às 14h”.")
                }
                var e = PlannerEvent(title: slot.title, start: slot.date)
                if contains(["estud", "aula"]) { e.category = .study }
                else if contains(["treino", "academia"]) { e.category = .fitness }
                else if contains(["program", "codigo"]) { e.category = .code }
                return .event(e)
            }
        }
        if any(["treino", "treinos", "treinar"]) && !any(["tarefa", "evento", "lembrete", "memoria", "pesquise"]) {
            return any(["progresso", "fiz", "quantos", "historico"]) ? .trainingStatus : .workout
        }
        if any(["desafio", "desafios"]) && any(["projeto", "semana", "semanal", "novo"]) {
            let candidates = db.projects.filter { words.contains($0.name.spokenWords) }
            if candidates.count == 1, let target = candidates.first { return .challenge(target.id) }
            if db.projects.count == 1, let target = db.projects.first { return .challenge(target.id) }
            return .clarify("Indique o projeto para o desafio semanal ou escolha um em Projetos.")
        }
        if any(["nubank", "financeiro", "financas", "extrato", "fatura"]) { return .money }
        if contains(["meus gastos", "quanto gastei", "minhas despesas", "resumo financeiro", "minhas entradas"]) { return .expenses }
        if contains(["posso comprar", "simular compra", "vale a pena comprar", "cabe no meu orcamento"]) { return .simulation }

        let rest = contains(["modo descanso", "quero descansar", "casa para a noite", "modo para dormir", "hora de dormir"])
        let matches = db.routines.filter { routine in
            guard routine.enabled != false else { return false }
            let phrases = (routine.examples ?? []) + [routine.name]
            return phrases.contains { phrase in
                let f = phrase.spokenWords
                let important = f.split(separator: " ").map(String.init).filter { $0.count > 3 && !["quero", "ative", "para", "modo", "favor", "minha"].contains($0) }
                return f == words || (rest && ["descans", "dormir", "noite"].contains(where: { f.contains($0) })) ||
                (!important.isEmpty && important.allSatisfy { set.contains($0) } && any(["ative", "inicie", "executar", "execute", "rodar", "rotina"]))
            }
        }
        if matches.count > 1 { return .clarify("Mais de uma rotina corresponde ao pedido. Selecione uma em Rotinas.") }
        if let chosen = matches.first { return .routine(chosen.id) }
        if rest { return .home(LightAdjustment(scene: .night), "") }
        if any(["luz", "luzes", "lampada", "lampadas", "iluminacao"]) {
            let command: LightScene
            if any(["apague", "apagar", "desligue", "desliga"]) { command = .off }
            else if any(["filme", "cinema"]) { command = .cinema }
            else if any(["quente", "amarelada"]) { command = .warm }
            else if TintChoice.infer(words) != nil { command = .color }
            else if any(["brilho", "intensidade"]) { command = .brightness }
            else if any(["acenda", "ligue", "liga", "ligar"]) { command = .on }
            else { return .clarify("Qual ajuste de iluminação deseja? Escolha a cena e as luzes em Integrações.") }
            let brightness = tokens.compactMap { Int($0) }.first ?? 70
            guard (1...100).contains(brightness) else { return .clarify("Use um brilho entre 1 e 100 por cento.") }
            return .home(LightAdjustment(scene: command, tint: TintChoice.infer(words) ?? .blue, brightness: brightness), words)
        }
        return nil
    }
}
