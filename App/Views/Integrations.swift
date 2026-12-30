import Foundation
import SwiftUI

struct IntegrationsScreen: View {
    @ObservedObject var store: AssistantStore
    @State private var destination = ""
    var body: some View {
        Page(store, "Integrações") {
            Eyebrow("Inteligência")
            MenuLine("sparkles", "Google Gemini", store.cloudEnabled ? "Ativo · " + store.preferences.model : "Conversas, pesquisa e voz ao vivo") { store.show(.setup) }
            if let verified = store.db.hub.lastKeyTest {
                Hint("Última validação do modelo de texto · " + LocalDate.label(verified))
            }
            if store.privateMode { Hint("As integrações externas ficam bloqueadas durante a sessão privada.", color: Palette.warning) }
            Eyebrow("Serviços")
            MenuLine("lightbulb", "Home Assistant", store.db.hub.lights.server.isEmpty ? "Configurar iluminação" : "Luzes, grupos e cenas") { store.show(.lights) }
            #if !JARVIS_NO_SPOTIFY
            MenuLine("music.note", "Spotify", "Conta e controles manuais") { store.show(.spotify) }
            #endif
            MenuLine("chart.bar", "Nubank e extratos", "Importação local · sem vínculo bancário") { store.show(.statement) }
            MenuLine("calendar", "JARVIS Planner", "Dados locais · sem conta externa") { store.show(.planner) }
            MenuLine("location", "Localização", "Solicitar apenas uma leitura") { store.show(.location) }
            Eyebrow("iPhone")
            MenuLine("calendar", "Calendário e Lembretes", "Próximos eventos, compromissos e avisos") { store.show(.apple) }
            MenuLine("mic", "Siri e Atalhos", "Voz, perguntas, resumo e Tocar Atrás") { store.show(.shortcuts) }
            MenuLine("doc", "Arquivos e fotos", "Câmera, capturas e texto local") { store.show(.attachments) }
            Eyebrow("Mapas")
            HStack {
                TextField("Destino ou endereço", text: $destination).formField()
                SymbolButton("arrow.up.right", "Revisar destino", tint: Palette.cyan) {
                    #if os(iOS)
                    store.startPlan("Abrir Mapas", operations: [.map(destination)])
                    #else
                    store.requireDevice("O Mapas")
                    #endif
                }
            }
            Hint("O destino será enviado ao Mapas após sua revisão. O app não monitora a sua localização.")
            Eyebrow("Compartilhamento")
            Hint("No iPhone, use Compartilhar nas respostas para escolher um app e revisar o envio. Acesso à caixa de entrada e envio automático não estão disponíveis.")
        }
    }
}

struct ShortcutsScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Siri e Atalhos") {
            EmptyBlock("mic", "Uma vez para falar, outra para parar", "O atalho Alternar voz abre o JARVIS e muda o estado do microfone. A captura exige autorização e acontece em primeiro plano.")
            Eyebrow("Ativar com o Tocar Atrás")
            step(1, "No app Atalhos, crie um atalho e procure as ações do JARVIS.")
            step(2, "Adicione “Alternar voz” e salve o atalho com um nome fácil de encontrar.")
            step(3, "Abra Ajustes › Acessibilidade › Toque › Tocar Atrás › Tocar Duas Vezes. Escolha o atalho salvo, se ele aparecer.")
            step(4, "Com o aparelho desbloqueado, teste o gesto e verifique o indicador do microfone. Repita para parar.")
            Eyebrow("Outras ações")
            Hint("Iniciar voz, Encerrar voz, Perguntar e Resumir meu dia também aparecem em Atalhos. Você pode adicionar um atalho à Tela de Início.")
            Hint("O iOS controla a disponibilidade e pode pedir desbloqueio. As combinações do botão lateral com volume continuam reservadas ao sistema.")
            if let url = URL(string: "https://support.apple.com/pt-br/111772") {
                Link("Guia oficial da Apple", destination: url).font(.subheadline)
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)").font(.headline).foregroundStyle(Palette.cyan)
                .frame(width: 30, height: 30).background(Circle().fill(Palette.raised))
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.padding(13).panel()
    }
}

struct GeminiSetup: View {
    @ObservedObject var store: AssistantStore
    #if os(iOS)
    @State private var key = ""
    @State private var model = ""
    @State private var liveModel = ""
    @State private var voice = "Kore"
    @Environment(\.scenePhase) private var phase
    #endif

    var body: some View {
        Page(store, "Google Gemini") {
            if store.privateMode {
                EmptyBlock("lock", "Sessão privada", "Encerre a sessão privada antes de configurar uma integração.")
            } else {
                #if os(iOS)
                nativeControls
                #else
                EmptyBlock("lock", "Configure no iPhone", "Esta prévia não coleta chaves nem acessa o microfone. O app nativo usa o Keychain do aparelho.")
                Eyebrow("Modelos configuráveis")
                Hint("Texto e visão · " + store.preferences.model)
                Hint("Voz em tempo real · " + store.preferences.liveModel)
                #endif
                Eyebrow("Antes de ativar")
                Hint("A API tem cotas e pode gerar cobrança conforme seu projeto no Google. Uma assinatura do Gemini não garante uso da API. O app continua disponível no modo local.")
                Hint("O Keychain protege a chave em repouso e a restringe ao aparelho desbloqueado. Não elimina os riscos de um aparelho comprometido.")
                if let url = URL(string: "https://aistudio.google.com/apikey") {
                    Link("Criar ou revogar chave no Google AI Studio", destination: url).font(.subheadline)
                }
            }
        }
        #if os(iOS)
        .onAppear {
            model = store.preferences.model
            liveModel = store.preferences.liveModel
            voice = store.preferences.voice
        }
        .onDisappear { key = "" }
        .onChange(of: phase) { _, value in if value != .active { key = "" } }
        #endif
    }

    #if os(iOS)
    @ViewBuilder private var nativeControls: some View {
        HStack {
            Circle().fill(store.keyAvailable ? Palette.mint : Palette.warning).frame(width: 8, height: 8)
            Text(store.keyAvailable ? "Chave no Keychain" : "Nenhuma chave salva").font(.subheadline)
            Spacer()
        }.padding(14).panel()
        Eyebrow("Chave de API")
        SecureField(store.keyAvailable ? "Substituir chave" : "Cole a chave aqui", text: $key)
            .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive().formField()
        Hint("Ao testar, o app envia uma pergunta curta ao modelo de texto. Uma chave nova só é salva depois da resposta.")
        Eyebrow("Modelo de texto e visão")
        TextField("Modelo de texto", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled().formField()
        Eyebrow("Modelo de voz")
        TextField("Modelo Live", text: $liveModel).textInputAutocapitalization(.never).autocorrectionDisabled().formField()
        Picker("Voz Live", selection: $voice) {
            ForEach(["Kore", "Puck", "Charon", "Fenrir", "Aoede"], id: \.self) { name in Text(name).tag(name) }
        }.pickerStyle(.menu).formField()
        if store.working == .testing {
            ActionButton("Cancelar teste", "stop.fill", primary: false) { store.cancelJob() }
        } else {
            ActionButton("Testar e salvar", "checkmark") {
                store.testGoogle(replacement: key.trimmed, model: model.trimmed, liveModel: liveModel.trimmed, voice: voice)
                key = ""
            }.disabled(store.working != nil || store.voice.active)
        }
        if store.keyAvailable {
            Eyebrow("Permissões de envio")
            Toggle("Usar Gemini para perguntas", isOn: Binding(get: { store.preferences.useGemini }, set: { enabled in
                if !enabled { store.stopVoice(); store.cancelJob() }
                store.update { db in
                    db.preferences.useGemini = enabled
                    if !enabled { db.preferences.useLive = false }
                }
            })).formField()
            if store.preferences.useGemini {
                Toggle("Conversar com Gemini Live", isOn: Binding(get: { store.preferences.useLive }, set: { value in
                    store.stopVoice()
                    store.update { $0.preferences.useLive = value }
                })).formField()
                Hint("O Live envia áudio ao Google após sua autorização a cada sessão. Com o Live desligado, a fala usa apenas o reconhecimento local disponível no iPhone.")
                Toggle("Incluir histórico autorizado", isOn: store.preference(\.shareHistory)).formField()
                Toggle("Incluir memórias permitidas", isOn: store.preference(\.shareMemory)).formField()
                Hint("Até 8 mensagens anteriores enviadas nesta conversa e 3 notas marcadas como compartilháveis. A pesquisa não recebe esse contexto.")
            }
            ActionButton("Apagar chave deste iPhone", "trash", dangerous: true) { store.forgetKey() }
        }
    }
    #endif
}
