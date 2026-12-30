import SwiftUI
import Foundation

struct MoreScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Mais") {
            if store.ephemeral && !store.privateMode {
                #if !os(iOS)
                Hint("Prévia temporária. O conteúdo desta sessão é descartado ao recarregar.")
                #endif
            }
            Eyebrow("Ferramentas")
            MenuLine("calendar", "JARVIS Planner", "Calendário próprio e revisão semanal") { store.show(.planner) }
            MenuLine("figure.walk", "Treinos", "Plano, modalidades e sessões") { store.show(.fitness) }
            MenuLine("chart.bar", "Financeiro", "Lançamentos, metas e simulação de compra") { store.show(.finance) }
            MenuLine("magnifyingglass", "Pesquisas", "Trabalhos em andamento e fontes") { store.show(.research) }
            MenuLine("bell", "Central de avisos", "Prazos, falhas e aprovações") { store.show(.alerts) }
            MenuLine("play.fill", "Rotinas", "Executar, pausar e retomar etapas") { store.show(.routines) }
            MenuLine("bookmark", "Memória", "Notas, pesquisa e categorias") { store.show(.memory) }
            MenuLine("doc", "Analisar arquivo", "Imagem, captura de tela, PDF ou texto") { store.show(.attachments) }
            MenuLine("mic", "Reunião", "Transcrição local com consentimento") { store.show(.meeting) }
            Eyebrow("Assistente")
            MenuLine("link", "Integrações", "Gemini, Apple e Atalhos") { store.show(.integrations) }
            MenuLine("slider.horizontal.3", "Configurações", "Voz, personalidade e movimento") { store.show(.settings) }
            MenuLine("lock", "Privacidade e dados", store.privateMode ? "Sessão privada ativa" : "Sessão privada, exportação e exclusão") { store.show(.privacy) }
            MenuLine("checkmark.circle", "Autonomia e ferramentas", store.preferences.autonomy.title) { store.show(.abilities) }
            MenuLine("clock", "Atividade", "Ações e resultados recentes") { store.show(.log) }
        }
    }
}

struct SettingsScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var name = ""
    @State private var timing = 2.5
    @State private var threshold = -40.0
    @State private var rate = 0.48
    @State private var loaded = false

    var body: some View {
        Page(store, "Configurações") {
            Eyebrow("Identidade")
            MenuLine("person", "Meu perfil", "Tratamento, interesses e objetivos") { store.show(.profile) }
            MenuLine("paintpalette", "Aparência", store.db.hub.style.name) { store.show(.theme) }
            HStack {
                TextField("Nome do assistente", text: $name).formField()
                SymbolButton("checkmark", "Salvar nome", tint: Palette.cyan) {
                    if store.update({ $0.preferences.name = try ContentGuard.clean(name, limit: 32) }) {
                        store.notify("Nome atualizado.")
                    }
                }
            }
            Picker("Modo de comunicação", selection: store.preference(\.mode)) {
                ForEach(Mode.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }.pickerStyle(.menu).formField()
            Hint(store.preferences.mode.instruction)
            VStack(spacing: 12) {
                Toggle("Linguagem formal", isOn: store.preference(\.formal))
                Toggle("Humor discreto", isOn: store.preference(\.humor))
                Toggle("Respostas detalhadas", isOn: store.preference(\.verbose))
            }.padding(15).panel()
            Hint("As preferências de linguagem se aplicam às respostas do Gemini.")
            Eyebrow("Conversa por voz")
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Encerrar cada fala manualmente", isOn: store.preference(\.manualTurn))
                if !store.preferences.manualTurn {
                    Text("Pausa mínima: " + String(format: "%.1f", timing) + " s").font(.subheadline)
                    Slider(value: $timing, in: 2.2...6, step: 0.1).accessibilityLabel("Pausa mínima")
                    Hint("Hesitações como “hum” e “deixa eu pensar” aumentam a espera.")
                }
                Text("Limiar: \(Int(threshold)) dB").font(.subheadline)
                Slider(value: $threshold, in: -60 ... -20, step: 1).accessibilityLabel("Limiar de voz")
                Hint("Valores mais negativos captam sons mais baixos e mais ruído de fundo.")
                Text("Velocidade da voz nativa").font(.subheadline)
                Slider(value: $rate, in: 0.32...0.63, step: 0.01).accessibilityLabel("Velocidade da voz nativa")
            }.padding(16).panel()
            ActionButton("Aplicar ajustes de voz", "checkmark", primary: false) {
                if store.update({ db in
                    db.preferences.wait = timing
                    db.preferences.threshold = threshold
                    db.preferences.speechRate = rate
                }) { store.notify("Ajustes válidos para a próxima sessão.") }
            }
            if let metrics = store.voiceMetrics {
                Eyebrow(store.voice.active ? "Sessão de voz atual" : "Última sessão de voz")
                VStack(alignment: .leading, spacing: 9) {
                    Text("Turnos automáticos · \(metrics.automatic)   Manuais · \(metrics.manual)").font(.subheadline.bold())
                    Text("Pausas retomadas · \(metrics.pauses)\nInterrupções da resposta · \(metrics.interruptions)\nRetomadas em até 1,5 s · \(metrics.quickResumptions)\nFalhas de continuidade do áudio · \(metrics.gaps)").font(.subheadline)
                    Hint("Retomar logo após o envio pode indicar um corte. Se isso se repetir, aumente a pausa mínima. Estes contadores ficam na memória, sem áudio.")
                    if !store.voice.active {
                        Button("Limpar contadores") { store.voiceMetrics = nil }.font(.subheadline)
                    }
                }.padding(15).panel()
            }
            MenuLine("link", "Integrações", "Gemini, Live e atalhos de voz") { store.show(.integrations) }
            Eyebrow("Acessibilidade e sugestões")
            Toggle("Reduzir movimento", isOn: store.preference(\.reduceMotion)).formField()
            Toggle("Sugerir prioridades no início", isOn: store.preference(\.proactive)).formField()
            if store.preferences.proactive {
                HStack {
                    Picker("Silêncio a partir de", selection: store.preference(\.quietStart)) {
                        ForEach(0..<24, id: \.self) { h in Text("\(h)h").tag(h) }
                    }.pickerStyle(.menu)
                    Text("até")
                    Picker("Fim do silêncio", selection: store.preference(\.quietEnd)) {
                        ForEach(0..<24, id: \.self) { h in Text("\(h)h").tag(h) }
                    }.pickerStyle(.menu)
                }.formField()
                Hint("O período de silêncio oculta sugestões. Avisos marcados por você seguem o horário escolhido.")
            }
            MenuLine("lock", "Privacidade e dados") { store.show(.privacy) }
            MenuLine("checkmark.circle", "Autonomia e ferramentas") { store.show(.abilities) }
            MenuLine("bookmark", "Memória") { store.show(.memory) }
        }.onAppear {
            guard !loaded else { return }
            name = store.preferences.name
            timing = store.preferences.wait
            threshold = store.preferences.threshold
            rate = store.preferences.speechRate
            loaded = true
        }
    }
}

struct AbilitiesScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var expanded: Tool?
    @State private var filter: Agent?
    var body: some View {
        Page(store, "Autonomia") {
            Eyebrow("Nível de autonomia")
            ForEach(Autonomy.allCases) { choice in
                Button { store.update { $0.preferences.autonomy = choice } } label: {
                    HStack(alignment: .top, spacing: 12) {
                        let active = store.preferences.autonomy == choice
                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(active ? Palette.cyan : Palette.muted)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(choice.rawValue) · " + choice.title).font(.headline)
                            Hint(choice.detail)
                        }
                    }.multilineTextAlignment(.leading).padding(14).panel()
                }.buttonStyle(.plain)
            }
            Hint("Os níveis se aplicam a comandos e rotinas. Ações manuais nos formulários já incluem uma confirmação explícita.")
            Eyebrow("Biblioteca de ferramentas")
            Picker("Filtrar por agente", selection: $filter) {
                Text("Todos os agentes").tag(Agent?.none)
                ForEach(Agent.allCases) { agent in Text(agent.rawValue).tag(Optional(agent)) }
            }.pickerStyle(.menu).formField()
            ForEach(filter?.capabilities ?? Tool.available) { tool in
                entry(tool)
            }
        }
    }

    private func entry(_ tool: Tool) -> some View {
        let skill = tool.descriptor
        let enabled = !store.preferences.disabled.contains(tool)
        let automatic = store.preferences.approved.contains(tool)
        return VStack(alignment: .leading, spacing: 9) {
            Toggle(tool.title, isOn: Binding(get: { enabled }, set: { store.setTool(tool, enabled: $0) }))
            Button { expanded = expanded == tool ? nil : tool } label: {
                HStack {
                    Text(skill.risk == .local ? skill.permission : skill.permission + " · revisão obrigatória")
                    Spacer()
                    Image(systemName: expanded == tool ? "chevron.up" : "chevron.down")
                }.multilineTextAlignment(.leading).font(.caption).foregroundStyle(Palette.cyan).frame(minHeight: 32)
            }.buttonStyle(.plain)
            if expanded == tool {
                Hint("Entrada: \(skill.input)\nSaída: \(skill.output)\nVerificação: \(skill.verification)")
                Hint("Versão \(skill.version) · " + (skill.reversible ? "Pode ser alterada no destino" : "Sem reversão automática"))
                Hint(skill.failure)
                if skill.risk == .local && enabled {
                    Toggle("Autorizar em rotinas e comandos", isOn: Binding(get: { automatic }, set: { allow in
                        store.update { db in
                            if allow { db.preferences.approved.insert(tool) }
                            else { db.preferences.approved.remove(tool) }
                        }
                    })).font(.subheadline)
                }
            }
        }.padding(14).panel()
    }
}

struct AuditScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Atividade") {
            if !store.preferences.categories.contains(.operations) {
                Hint("O registro de atividade está desativado em Memória. Novas ações não serão registradas.")
            } else if store.db.traces.isEmpty {
                EmptyBlock("clock", "Sem registros por enquanto", "Ações mostram aqui a ferramenta, o horário, o resultado e o tipo de dado envolvido.")
            } else {
                Hint("Até 200 registros. Sem conteúdo de mensagens, áudio ou credenciais.")
                ForEach(store.db.traces) { trace in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(trace.tool.title).font(.headline)
                            Spacer()
                            Text(trace.result.rawValue).font(.caption)
                                .foregroundStyle(trace.result == .ok ? Palette.mint : Palette.warning)
                        }
                        Hint(trace.disclosure.rawValue)
                        Text(LocalDate.label(trace.time) + (trace.approved ? " · Com confirmação" : " · Sem confirmação individual"))
                            .font(.caption).foregroundStyle(Palette.muted)
                    }.padding(15).panel()
                }
            }
            if !store.db.traces.isEmpty {
                ActionButton("Apagar atividade", "trash", dangerous: true) {
                    store.ask("Apagar atividade?", "Os registros de auditoria serão removidos.", action: "Apagar", destructive: true) {
                        store.update { $0.traces = [] }
                    }
                }
            }
        }
    }
}
