import SwiftUI
import Foundation
#if os(iOS)
import UniformTypeIdentifiers
import UIKit

struct DataExport: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let content = configuration.file.regularFileContents else { throw AssistantError.fileType }
        data = content
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

struct PrivacyScreen: View {
    @ObservedObject var store: AssistantStore
    #if os(iOS)
    @State private var export: DataExport?
    @State private var exporting = false
    @Environment(\.openURL) private var openURL
    #endif

    var body: some View {
        Page(store, "Privacidade e dados") {
            EmptyBlock("lock", store.privateMode ? "Modo privado ativo" : "Você controla seus dados",
                       store.privateMode ? "Os dados desta sessão serão descartados ao sair. O acesso à nuvem está bloqueado." :
                        "Inicie uma área temporária e isolada para fazer consultas locais sem gravar os resultados na sua base.")
            ActionButton(store.privateMode ? "Encerrar sessão privada" : "Ativar modo privado", "lock") { store.togglePrivacy() }
            MenuLine("bookmark", "Memória", "Categorias e notas") { store.show(.memory) }
            MenuLine("checkmark.circle", "Autonomia e ferramentas") { store.show(.abilities) }
            MenuLine("clock", "Atividade") { store.show(.log) }
            if !store.privateMode {
                Eyebrow("Permissões do sistema")
                ActionButton("Abrir Ajustes do iPhone", "gearshape", primary: false) {
                    #if os(iOS)
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    #else
                    store.requireDevice("Os ajustes")
                    #endif
                }
                Hint("Você pode revogar o uso do microfone, da fala, da câmera, de calendários e notificações no iOS. A chave da API é gerenciada em Integrações.")
                Eyebrow("Dados locais")
                if store.blockedByStorage {
                    #if os(iOS)
                    ActionButton("Reabrir base local", primary: false) {
                        store.ask("Reabrir a base?", "O conteúdo temporário será descartado. Exporte-o antes, se necessário.",
                                  action: "Reabrir", destructive: true) { store.restore() }
                    }
                    #endif
                }
                ActionButton("Exportar dados em JSON", "square.and.arrow.up", primary: false) { beginExport() }
                Hint("O JSON contém textos, histórico, perfil físico, agenda, finanças e configurações, mesmo de categorias ocultas. Credenciais do Keychain, imagens e áudio ficam fora. Guarde o arquivo em local protegido.")
                ActionButton("Apagar conversas", "trash", dangerous: true) {
                    store.ask("Apagar todas as conversas?", "Memórias e projetos salvos separadamente serão mantidos.", action: "Apagar", destructive: true) {
                        store.stopVoice(); store.cancelJob(); store.newThread(open: false)
                        store.update { $0.messages = [] }
                    }
                }
                ActionButton("Apagar memórias", "trash", dangerous: true) {
                    store.ask("Apagar as notas?", "Remove todas as notas pessoais e de conhecimento, inclusive as ocultas.", action: "Apagar", destructive: true) {
                        store.cancelJob()
                        store.update { $0.memories = [] }
                    }
                }
                if !store.blockedByStorage {
                    ActionButton("Apagar todos os dados", "trash", dangerous: true) { store.clearAll() }
                }
            }
        }
        #if os(iOS)
        .fileExporter(isPresented: $exporting, document: export, contentType: .json, defaultFilename: "JARVIS-dados") { result in
            export = nil
            switch result {
            case .success: store.notify("Arquivo exportado.")
            case .failure: store.notify("Não foi possível concluir a exportação.", warning: true)
            }
        }
        #endif
    }

    private func beginExport() {
        #if os(iOS)
        store.ask("Exportar seus registros?", "O JSON é legível e pode conter informações pessoais. Salve apenas em um destino confiável.",
                  action: "Escolher destino") {
            do {
                export = try DataExport(WorkspaceCodec.encode(store.db))
                exporting = true
            } catch { store.notify("Falha ao gerar o arquivo.", warning: true) }
        }
        #else
        store.requireDevice("A exportação")
        #endif
    }
}
