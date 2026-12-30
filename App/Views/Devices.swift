import SwiftUI
import Foundation

struct LightingScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Home Assistant") {
            Hint("Luzes locais por HTTPS. Cada lâmpada exige autorização individual e leitura do estado após o comando.")
            #if os(iOS)
            LightPanel(store: store)
            #else
            EmptyBlock("lightbulb", "Configuração no iPhone", "A prévia não solicita tokens nem controla a sua casa.")
            Eyebrow("Revisar a cena")
            SceneEditor(value: $store.lightDraft)
            Hint("Nenhum dispositivo conectado à prévia.")
            #endif
        }
    }
}

struct SceneEditor: View {
    @Binding var value: LightAdjustment
    var body: some View {
        Picker("Cena", selection: $value.scene) {
            ForEach(LightScene.allCases, id: \.self) { scene in Text(scene.rawValue).tag(scene) }
        }.pickerStyle(.menu).formField()
        if value.scene == .color {
            Picker("Cor", selection: $value.tint) {
                ForEach(TintChoice.allCases, id: \.self) { color in Text(color.rawValue).tag(color) }
            }.pickerStyle(.menu).formField()
        }
        if [.brightness, .color, .warm].contains(value.scene) {
            CountLine("Brilho", value: $value.brightness, range: 1...100, unit: "%", step: 5)
        }
        if value.scene == .warm {
            CountLine("Temperatura", value: $value.kelvin, range: 1800...6500, unit: " K", step: 100)
        }
        Hint("Proposta · " + value.summary, color: Palette.cyan)
    }
}

struct LocationScreen: View {
    @ObservedObject var store: AssistantStore
    #if os(iOS)
    @StateObject private var locator = OneLocation()
    #endif
    var body: some View {
        Page(store, "Localização") {
            Hint("Uma leitura aproximada, somente durante o uso. A posição fica nesta tela e não é incluída em memórias ou perguntas ao Gemini.")
            #if os(iOS)
            ActionButton("Consultar uma vez", "location") { locator.request() }.disabled(locator.busy)
            if !locator.status.isEmpty { Hint(locator.status, color: Palette.cyan) }
            if let url = locator.map {
                Link("Ver região no Mapas", destination: url)
            }
            ActionButton("Limpar posição", primary: false) { locator.clear() }
            #else
            EmptyBlock("location", "Disponível no iPhone", "A prévia não acessa sua localização.")
            #endif
            MenuLine("lock", "Privacidade e dados", "Revogar permissão nos Ajustes do iPhone") { store.show(.privacy) }
        }
        #if os(iOS)
        .onDisappear { locator.clear() }
        #endif
    }
}

struct SpotifyScreen: View {
    @ObservedObject var store: AssistantStore
    var body: some View {
        Page(store, "Spotify") {
            Hint("Painel manual, separado da IA e dos comandos de voz. A reprodução ocorre no cliente oficial do Spotify. O controle remoto exige Premium e um dispositivo ativo.")
            #if os(iOS) && !JARVIS_NO_SPOTIFY
            SpotifyPanel(store: store)
            #else
            EmptyBlock("music.note", "Sem sessão do Spotify", "A autorização da conta requer o módulo nativo no iPhone.")
            #endif
            if let url = URL(string: "https://open.spotify.com/") { Link("Abrir Spotify", destination: url) }
            if let terms = URL(string: "https://developer.spotify.com/policy") {
                Hint("A política publicada para 7 de janeiro de 2027 restringe integrações de assistentes. Desconecte e remova este módulo antes da mudança.", color: Palette.warning)
                Link("Política para desenvolvedores", destination: terms)
            }
        }
    }
}
