import Foundation
#if SWIFT_PACKAGE
@testable import JarvisCore
#elseif os(iOS)
@testable import JARVIS
#endif

extension CoreChecks {
    mutating func plannerSuite() throws {
        var c = Calendar(identifier: .gregorian)
        guard let tz = TimeZone(secondsFromGMT: 0) else { throw AssistantError.invalidState }
        c.timeZone = tz
        let now = try DayText.parse("2026-10-05", time: "08:00", calendar: c)
        fails("dia inválido", .invalidDate) { _ = try DayText.parse("31/02/2027", calendar: c) }
        check("data brasileira", DayText.label(now, calendar: c) == "05/10/2026")
        let fixed = PlannerEvent(title: "Aula", start: now, zone: tz.identifier, fixed: true)
        var cal = PersonalCalendar()
        let p = try cal.propose(fixed)
        check("proposta sem efeito", cal.events.isEmpty)
        try cal.approve(p, at: now)
        check("proposta aprovada", cal.events == [fixed])
        let old = cal
        fails("aprovação não reutilizável", .stale) { var another = old; try another.approve(p) }
        let dup = try cal.propose(PlannerEvent(title: "Aula", start: now, zone: tz.identifier))
        fails("evento equivalente", .conflict) { var another = old; try another.approve(dup) }
        let clash = PlannerEvent(title: "Leitura", start: now.addingTimeInterval(900), zone: tz.identifier)
        check("conflito real", cal.conflicts(clash).count == 1)
        check("sugestão com intervalo", cal.freeTime(for: clash, after: now) == now.addingTimeInterval(4500))
        let flexible = PlannerEvent(title: "Sem horário", start: now, style: .flexible, zone: tz.identifier)
        check("flexível não ocupa o dia", cal.conflicts(flexible).isEmpty)
        try cal.approve(cal.propose(clash))
        let changes = cal.reorganize(from: now)
        check("preserva fixo", changes.changes.count == 1 && changes.changes.first?.after.id == clash.id)
        check("prévia preserva original", cal.events[1].start == clash.start)
        try cal.approve(changes)
        check("remove choque", cal.conflicts(cal.events[1]).isEmpty)
        try cal.approve(cal.reversal())
        check("reversão segura", cal.events[1].start == clash.start)
        var recurring = PlannerEvent(title: "Revisão", start: now, zone: tz.identifier, rule: .weekly)
        var weekly = PersonalCalendar()
        try weekly.approve(weekly.propose(recurring, count: 4))
        check("quatro ocorrências", weekly.events.count == 4 && Set(weekly.events.map(\.id)).count == 4)
        var edit = weekly.events[1]
        edit.title = "Novo título"
        check("escopo da série", try weekly.propose(edit, editing: edit.id, scope: .all).changes.count == 4)
        check("escopo isolado", try weekly.propose(edit, editing: edit.id).changes.count == 1)
        try weekly.approve(weekly.propose(edit, editing: edit.id, scope: .future))
        check("futuras", weekly.events.filter { $0.title == edit.title }.count == 3)
        recurring.rule = .selected
        recurring.weekdays = [2, 4]
        let selected = try recurring.occurrences(count: 6)
        check("dias selecionados", selected.allSatisfy { recurring.weekdays.contains(c.component(.weekday, from: $0.start)) })
        recurring.rule = .monthly
        let monthly = try recurring.occurrences(count: 4)
        check("mensal cruza ano", c.component(.year, from: monthly.last?.start ?? now) == 2027)
        recurring.rule = .every
        recurring.interval = 3
        check("personalizada", try recurring.occurrences(count: 2)[1].start == now.addingTimeInterval(3*86400))

        var diary = FitnessDiary()
        let answers = WorkoutDraft(goal: "Mobilidade", location: "Casa", equipment: "elástico e cadeira", limitations: "Não")
        let blank = diary
        fails("perfil obrigatório", .invalidProfile) { _ = try blank.build(answers, now: now) }
        diary.profile = FitnessProfile(weight: 65, height: 170, age: 25, updated: now)
        let expired = diary
        fails("perfil vencido", .invalidProfile) { _ = try expired.build(answers, now: now.addingTimeInterval(91*86400)) }
        let plan = try diary.build(answers, now: now)
        check("duas modalidades", !plan.free.isEmpty && !plan.equipped.isEmpty && plan.free != plan.equipped)
        let first = plan.proposedDates(in: cal, after: now, calendar: c)
        check("calendário de treino", first.changes.count == 8 && first.changes.allSatisfy { $0.after.relationship == plan.id })
        diary.plans = [plan]
        var log = SessionLog(planID: plan.id, at: now, variant: .free, completed: true, minutes: 20, effort: 4,
                             done: [], replacement: "", discomfort: false, notes: "Difícil")
        let unrecorded = diary
        fails("sem marcar exercícios", .invalidState) { var value = unrecorded; try value.record(log) }
        log.done = plan.free.map(\.name)
        try diary.record(log)
        check("ajuste leve somente proposto", try diary.adjustment().minutes < plan.answers.minutes && diary.current == plan)
        log.id = UUID()
        log.variant = .equipped
        log.done = []
        log.discomfort = true
        log.completed = false
        try diary.record(log)
        check("histórico de modalidades", diary.sessions.map(\.variant) == [.equipped, .free])
        check("dor bloqueia progressão", (try? diary.adjustment()) == nil && diary.caution)
        check("filtro de catálogo", Exercise.search("elástico costas").count == 1)
        var project = Project(name: "Jogo", goal: "Jogo local", technical: ProjectSpec(kind: .game))
        let tasks = DevelopmentPlanner.breakdown(project)
        check("dependências sequenciais", tasks.count == 4 && tasks[1].spec?.dependsOn == tasks[0].id)
        check("não libera marco cedo", !DevelopmentPlanner.ready(tasks[1], in: tasks))
        var cycleTask = tasks[0]
        cycleTask.spec?.dependsOn = tasks[1].id
        fails("ciclo detectado", .prerequisites) { try DevelopmentPlanner.validateChain(cycleTask, tasks: tasks) }
        var challenge = try DevelopmentPlanner.challenge(project: project, tasks: tasks, now: now)
        challenge.result = .difficult
        project.cycles = [challenge]
        let simpler = try DevelopmentPlanner.challenge(project: project, tasks: tasks, now: now)
        check("reduz após dificuldade", simpler.minutes < challenge.minutes && !simpler.test.isEmpty)
        project.technical?.hours = 0
        fails("sem disponibilidade", .noTime) { _ = try DevelopmentPlanner.challenge(project: project, tasks: tasks) }
        var db = Workspace()
        db.hub.fitness = diary
        db.hub.calendar = weekly
        db.projects = [project]; db.tasks = tasks
        check("backup novo", try WorkspaceCodec.decode(WorkspaceCodec.encode(db)) == db)
    }

    mutating func extensionSuite() throws {
        #if !JARVIS_NO_SPOTIFY
        let nonce = String(repeating: "n", count: 40)
        let publicID = String(repeating: "2", count: 32)
        let challenge = String(repeating: "x", count: 43)
        let entry = try SpotifyContract.login(clientID: publicID, nonce: nonce, challenge: challenge, controls: false)
        let params = URLComponents(url: entry, resolvingAgainstBaseURL: false)?.queryItems ?? []
        check("OAuth sem escopos de controle por padrão", !params.contains { $0.name == "scope" })
        check("OAuth com PKCE", params.contains { $0.name == "code_challenge_method" && $0.value == "S256" })
        let callback = SpotifyContract.callback + "?state=" + nonce + "&code=sample"
        guard let good = URL(string: callback), let repeated = URL(string: callback + "&state=" + nonce),
              let denied = URL(string: callback + "&error=denied") else { throw AssistantError.invalidState }
        check("retorno OAuth validado", try SpotifyContract.exchangeCode(good, nonce: nonce) == "sample")
        for invalid in [repeated, denied] {
            fails("OAuth ambíguo ou negado", .unauthorized) { _ = try SpotifyContract.exchangeCode(invalid, nonce: nonce) }
        }
        fails("estado OAuth inválido", .unauthorized) { _ = try SpotifyContract.exchangeCode(good, nonce: "outro") }
        let hits = Data(#"{"tracks":{"items":[null,{"name":"A","external_urls":{"spotify":"https://open.spotify.com/track/123"}},{"name":"B","external_urls":{"spotify":"https://example.org/track/4"}},{"name":"A","external_urls":{"spotify":"https://open.spotify.com/track/123"}}]}}"#.utf8)
        let catalog = try SpotifyContract.results(hits, category: .track)
        check("somente links oficiais únicos", catalog.count == 1 && catalog.first?.title == "A")
        check("sem Spotify na sessão privada", Policy.decision(.spotify, preferences: Preferences(), privateMode: true) == .deny)
        #else
        check("Spotify indisponível", !Tool.available.contains(.spotify))
        #endif
        let pages = Data(#"{"pages":[{"key":"Teste_um","title":"Teste","excerpt":"<b>Uma</b> frase."}]}"#.utf8)
        let wiki = try ResearchDecoder.decode(pages, role: .background, date: Date())
        check("limpeza de trecho", wiki.first?.excerpt == "Uma frase.")
        check("link PT verificado", wiki.first?.source.link == "https://pt.wikipedia.org/wiki/Teste_um")
        let articles = Data(#"{"message":{"items":[{"DOI":"10.0000/exemplo","title":["Teste"],"publisher":"Editora","published":{"date-parts":[[2025]]}},{"DOI":"inválido","title":["Outro"]}]}}"#.utf8)
        let refs = try ResearchDecoder.decode(articles, role: .sources, date: Date())
        check("DOI com ano de publicação", refs.count == 1 && refs.first?.excerpt == "Editora · 2025")
        fails("formato inesperado", .malformed) { _ = try ResearchDecoder.decode(pages, role: .sources, date: Date()) }
        let csv = "Data,Valor,Identificador,Descrição\n01/12/2026,1500.00,x,Receita\n02/12/2026,-22.10,y,\"Loja, Centro\""
        let rows = try StatementReader.rows(csv)
        check("importar conta", rows.count == 2 && rows[1].title == "Loja, Centro" && rows[1].cents == -2210)
        let card = try StatementReader.rows("date,title,amount\n2026-11-03,Loja,34.99")
        check("importar cartão", card.first?.cents == -3499)
        check("valor brasileiro", try Money.parse("R$ 1.200,25") == 120025)
        fails("rejeitar ambiguidade", .invalidValue) { _ = try Money.parse("12.33,40") }
        var ledger = Ledger()
        check("inclusão atômica", try ledger.add(rows) == 2)
        fails("evitar duplicidade do extrato", .conflict) { var other = ledger; _ = try other.add(rows) }
        let stats = Ledger.totals(ledger.items)
        check("soma exata", stats.income - stats.expenses == 147790)
        check("cuidado com recursos", Ledger.assessment(goal: "Curso", cost: 200, available: 200, reserved: 100, age: 16).contains("responsável"))
        check("contexto insuficiente", Ledger.assessment(goal: "", cost: nil, available: 200, reserved: 100, age: nil).hasPrefix("Faltam"))
        check("privacidade de perfil", UserProfile(name: "Ana").relevant(to: "olá").isEmpty)

        let db = Workspace()
        check("comando de aparência", try IntentCenter.route("Deixe a interface roxa.", db: db) ==
              .theme(VisualStyle(accent: .violet, core: .violet)))
        check("separar luz física", try IntentCenter.route("Deixe as luzes azuis.", db: db) ==
              .home(LightAdjustment(scene: .color), "deixe as luzes azuis"))
        for phrase in ["Ative o modo descanso", "Quero descansar", "Prepare a casa para a noite", "Ative aquele modo para dormir"] {
            check("sinônimo de descanso", try IntentCenter.route(phrase, db: db) == .home(LightAdjustment(scene: .night), ""))
        }
        if case .clarify = try IntentCenter.route("Mude a interface e as luzes", db: db) { check("ambiguidade", true) }
        else { check("ambiguidade", false) }
        let lamp = LightSnapshot(entity_id: "light.sala", state: "on",
                                 attributes: .init(brightness: 179, supported_color_modes: ["color_temp"]))
        fails("lâmpada branca não aceita RGB", .unsupportedLight) { _ = try lamp.payload(LightAdjustment(scene: .color)) }
        check("intensidade confirmada", lamp.confirms(LightAdjustment(scene: .brightness)))
        check("sem falsa confirmação", !lamp.confirms(LightAdjustment(scene: .warm)))
        fails("recusar transporte inseguro", .invalidValue) { _ = try LightConfiguration.validatedServer("http://example.org/") }
        check("bloqueio privado", Policy.decision(.lights, preferences: Preferences(), privateMode: true) == .deny)
        let now = Date(timeIntervalSince1970: 10000)
        let input = try IntentCenter.route("Pesquise durante 20 minutos desenvolvimento de jogos", db: db)
        check("duração extraída", input == .research("desenvolvimento de jogos", 20))
        var job = try ResearchJob.plan("jogo multiplayer", minutes: 20, now: now)
        check("prazos e paralelismo", job.deadline == now.addingTimeInterval(1200) && job.steps.count == 9)
        let finding = Finding(source: Source(title: "Jogo", link: "https://example.org/"), excerpt: "Trecho", role: .background)
        try job.receive(job.steps[0].id, values: [finding, finding], error: nil, at: now)
        check("deduplicação de fontes", job.findings.count == 1)
        job.stop(.paused, reason: "Pausa", at: now)
        fails("sem resultado tardio", .stale) { var saved = job; try saved.receive(saved.steps[1].id, values: [], error: nil, at: now) }
        try job.resume(at: now.addingTimeInterval(30))
        check("retomada mantém resultados", job.completed == 1 && job.findings.count == 1)
        job.finish(at: now.addingTimeInterval(1300))
        check("parcial explícita ao expirar", job.phase == .failed && !job.report.isEmpty)
        var gate = LiveResponseGate()
        gate.start(at: 1)
        gate.finish(at: 2)
        check("aguarda esvaziar reprodução", !gate.takeIfDrained(pendingAudio: 1))
        gate.interrupt()
        gate.start(at: 3)
        gate.finish(at: 4)
        check("fim da próxima resposta aceito", gate.takeIfDrained(pendingAudio: 0))
        gate.start(at: 5)
        gate.interrupt()
        gate.start(at: 6)
        gate.finish(at: 7)
        check("ignora final da resposta antiga", !gate.takeIfDrained(pendingAudio: 0))
        check("tempo limite de resposta", gate.expired(at: 54))
        var voice = TurnManager()
        voice.start()
        _ = voice.observeFrame(db: -15, at: 1)
        _ = voice.observeFrame(db: -15, at: 1.08)
        check("perda de frames não é silêncio", voice.observeFrame(db: -90, at: 6) == .none && voice.metrics.gaps == 1)
    }
}
