#if os(iOS) && !JARVIS_NO_SPOTIFY
import Foundation
import SwiftUI
import AuthenticationServices
import CryptoKit
import UIKit

/// Integração opcional. Não há código de reprodução, áudio, cache de catálogo ou encaminhamento à IA.
@MainActor final class SpotifyClient: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    struct Session: Codable {
        var clientID: String
        var access: String
        var refresh: String?
        var expiry: Date
        var control: Bool
    }
    struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Int
        let scope: String?
    }
    struct Player: Decodable {
        struct Device: Decodable {
            let name: String
            let is_active: Bool
            let is_restricted: Bool
            let id: String?
        }
        struct Item: Decodable { var id: String? }
        var device: Device
        var is_playing: Bool
        var item: Item?
    }
    struct Problem: Error { let message: String; init(_ message: String) { self.message = message } }
    enum Command: String { case play, pause, next, previous }

    @Published var connected = false
    @Published var canControl = false
    @Published var status = ""
    @Published var busy = false
    @Published var results: [SpotifyContract.Hit] = []
    @Published var lastRead: Date?
    private var authorization: ASWebAuthenticationSession?
    private var worker: Task<Void, Never>?
    private var generation = UUID()
    private var anchor: UIWindow?
    static var vault: KeyVault { KeyVault(service: (Bundle.main.bundleIdentifier ?? "app.jarvis.local") + ".spotify") }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { self.anchor ?? ASPresentationAnchor() }
    }

    private func saved() throws -> Session {
        guard let value = try Self.vault.read(), let data = Data(base64Encoded: value),
              let session = try? JSONDecoder().decode(Session.self, from: data) else {
            throw Problem("Conecte sua conta pelo Spotify.")
        }
        return session
    }

    func restore() {
        if let session = try? saved() {
            connected = true
            canControl = session.control
            status = "Autorização no Keychain. Consulte o dispositivo para conferir o acesso."
        }
    }

    func authorize(clientID: String, controls: Bool) {
        guard !busy else { return }
        let nonce = UUID().uuidString + UUID().uuidString
        let verifier = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        guard let url = try? SpotifyContract.login(clientID: clientID, nonce: nonce, challenge: challenge, controls: controls) else {
            status = "Informe o Client ID público de 32 caracteres do Spotify. Não cole o Client Secret."; return
        }
        anchor = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
        guard anchor != nil else { status = "Abra o painel em primeiro plano."; return }
        let current = generation
        let auth = ASWebAuthenticationSession(url: url, callbackURLScheme: SpotifyContract.scheme) { [weak self] callback, _ in
            Task { @MainActor in
                guard let self, current == self.generation else { return }
                self.authorization = nil
                self.anchor = nil
                self.busy = false
                guard let callback, let code = try? SpotifyContract.exchangeCode(callback, nonce: nonce) else {
                    self.status = "Autorização cancelada ou retorno inválido."; return
                }
                self.run {
                    let body = ["grant_type": "authorization_code", "code": code, "client_id": clientID,
                                "code_verifier": verifier, "redirect_uri": SpotifyContract.callback]
                    let session = try await self.exchange(body, prior: nil, clientID: clientID, control: controls)
                    self.connected = true
                    self.canControl = session.control
                    self.status = "Autorização confirmada pelo Spotify."
                }
            }
        }
        authorization = auth
        auth.presentationContextProvider = self
        auth.prefersEphemeralWebBrowserSession = true
        busy = auth.start()
        if !busy { authorization = nil; anchor = nil; status = "O iOS não abriu a autenticação." }
    }

    private func exchange(_ values: [String: String], prior: Session?, clientID: String, control: Bool) async throws -> Session {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else { throw AssistantError.invalidState }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = SpotifyContract.form(values)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let data = try await perform(request)
        let result = try JSONDecoder().decode(Tokens.self, from: data)
        let granted = Set((result.scope ?? "").split(separator: " ").map(String.init))
        guard !result.access_token.isEmpty, result.expires_in > 0 else { throw Problem("Token inválido. Conecte a conta de novo.") }
        let supported = result.scope == nil ? (prior?.control ?? false) :
            granted.contains(SpotifyContract.read) && granted.contains(SpotifyContract.change)
        let session = Session(clientID: clientID, access: result.access_token, refresh: result.refresh_token ?? prior?.refresh,
                              expiry: Date().addingTimeInterval(TimeInterval(result.expires_in)), control: control && supported)
        try Task.checkCancellation()
        try Self.vault.save(try JSONEncoder().encode(session).base64EncodedString())
        return session
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        guard let url = request.url, url.scheme == "https", let host = url.host,
              ["accounts.spotify.com", "api.spotify.com"].contains(host) else { throw AssistantError.invalidState }
        let session = URLSession(configuration: GoogleTransport.configuration(), delegate: GoogleTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, data.count <= 2_000_000 else { throw AssistantError.malformed }
        switch http.statusCode {
        case 200...299: return data
        case 400, 401: throw Problem("Autorização inválida ou expirada. Confira o Client ID e a URL de retorno.")
        case 403: throw Problem("Acesso recusado. Confira Premium, as permissões e os usuários autorizados no Spotify Developer Dashboard.")
        case 404: throw Problem("Nenhum dispositivo ativo. Abra o Spotify e inicie a reprodução no dispositivo desejado.")
        case 429: throw Problem("Cota do Spotify atingida. Aguarde antes de tentar novamente.")
        default: throw Problem("Serviço indisponível. Nenhuma mudança foi confirmada.")
        }
    }

    private func api(path: String, method: String = "GET", fields: [URLQueryItem] = []) async throws -> Data {
        var session = try saved()
        if session.expiry.timeIntervalSinceNow < 45 {
            guard let refresh = session.refresh else { throw Problem("Conecte a conta novamente.") }
            session = try await exchange(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": session.clientID],
                                         prior: session, clientID: session.clientID, control: session.control)
        }
        guard path == "search" || session.control else { throw Problem("Conecte novamente com a permissão de controle.") }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.spotify.com"
        components.path = "/v1/" + path
        if !fields.isEmpty { components.queryItems = fields }
        guard let url = components.url else { throw AssistantError.invalidState }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + session.access, forHTTPHeaderField: "Authorization")
        request.httpMethod = method
        return try await perform(request)
    }

    func search(_ phrase: String, category: SpotifyContract.Category) {
        results = []
        run {
            let q = try ContentGuard.clean(phrase, limit: 160)
            let fields = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "type", value: category.rawValue),
                          URLQueryItem(name: "limit", value: "5"), URLQueryItem(name: "market", value: "BR")]
            self.results = try SpotifyContract.results(await self.api(path: "search", fields: fields), category: category)
            self.lastRead = Date()
            self.status = self.results.isEmpty ? "Nenhum resultado encontrado." : "Resultados do Spotify. Toque para abrir no aplicativo."
        }
    }

    private func player() async throws -> Player {
        let data = try await api(path: "me/player")
        guard !data.isEmpty, let value = try? JSONDecoder().decode(Player.self, from: data),
              value.device.is_active else { throw Problem("Abra o Spotify em um dispositivo ativo antes de usar o controle.") }
        guard !value.device.is_restricted else { throw Problem("O Spotify não permite controlar este dispositivo.") }
        lastRead = Date()
        return value
    }

    func control(_ command: Command?, result: @escaping (Outcome) -> Void) {
        run {
            let before = try await self.player()
            guard let command else {
                self.status = before.device.name + (before.is_playing ? " · Reproduzindo" : " · Em pausa")
                result(.ok); return
            }
            if (command == .play && before.is_playing) || (command == .pause && !before.is_playing) {
                self.status = "O dispositivo já estava no estado solicitado."; result(.ok); return
            }
            let device = before.device.id.map { [URLQueryItem(name: "device_id", value: $0)] } ?? []
            let method = command == .next || command == .previous ? "POST" : "PUT"
            self.status = "Enviando ao dispositivo ativo…"
            _ = try await self.api(path: "me/player/" + command.rawValue, method: method, fields: device)
            self.status = "Ação aceita. Conferindo o estado…"
            try await Task.sleep(nanoseconds: 900_000_000)
            let after = try await self.player()
            let changed: Bool
            switch command {
            case .play: changed = after.is_playing
            case .pause: changed = !after.is_playing
            case .next, .previous: changed = after.item?.id != nil && before.item?.id != nil && before.item?.id != after.item?.id
            }
            let confirmed = changed && before.device.id != nil && before.device.id == after.device.id
            self.status = confirmed ? "Estado confirmado pelo Spotify · " + after.device.name : "Ação aceita, mas o estado não foi confirmado."
            result(confirmed ? .ok : .failed)
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        let id = generation
        worker = Task { @MainActor [weak self] in
            defer { if self?.generation == id { self?.busy = false; self?.worker = nil } }
            do { try await work() }
            catch { if !Task.isCancelled { self?.status = (error as? Problem)?.message ?? "Não consegui confirmar a operação no Spotify. Confira o acesso e a rede." } }
        }
    }
    func cancel() {
        generation = UUID()
        authorization?.cancel()
        authorization = nil
        worker?.cancel(); worker = nil; anchor = nil
        busy = false
        results = []
    }
    func disconnect() {
        cancel()
        do {
            try Self.vault.erase()
            connected = false; canControl = false
            lastRead = nil
            status = "Token local removido. Para revogar a autorização, use a página de aplicativos do Spotify."
        } catch { status = AssistantError.storage.message }
    }
}

struct SpotifyPanel: View {
    @ObservedObject var store: AssistantStore
    @StateObject private var spotify = SpotifyClient()
    @State private var clientID = ""
    @State private var controls = true
    @State private var term = ""
    @State private var category = SpotifyContract.Category.track
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !spotify.connected {
                TextField("Client ID público do Spotify", text: $clientID).textInputAutocapitalization(.never).autocorrectionDisabled().formField()
                Text(SpotifyContract.callback).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(Palette.cyan)
                Hint("Cadastre o retorno acima no painel de desenvolvedor do Spotify. O login acontece no navegador do sistema por OAuth com PKCE.")
                Toggle("Consultar e controlar reprodução", isOn: $controls).formField()
                ActionButton("Conectar Spotify") { spotify.authorize(clientID: clientID.trimmed, controls: controls) }.disabled(spotify.busy)
            } else {
                if spotify.canControl {
                    ActionButton("Consultar dispositivo", primary: false) { control(nil) }.disabled(spotify.busy)
                    HStack {
                        SymbolButton("backward.end.fill", "Anterior") { control(.previous) }
                        Spacer()
                        SymbolButton("play.fill", "Retomar", tint: Palette.cyan) { control(.play) }
                        Spacer()
                        SymbolButton("pause.fill", "Pausar", tint: Palette.cyan) { control(.pause) }
                        Spacer()
                        SymbolButton("forward.end.fill", "Próxima") { control(.next) }
                    }.disabled(spotify.busy)
                }
                Picker("Pesquisar", selection: $category) {
                    ForEach(SpotifyContract.Category.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
                }.pickerStyle(.menu).formField()
                TextField("Buscar no Spotify", text: $term).formField()
                ActionButton("Buscar", "magnifyingglass") { spotify.search(term, category: category) }.disabled(spotify.busy || term.trimmed.isEmpty)
                ForEach(spotify.results) { hit in Link(hit.title, destination: hit.url).font(.headline) }
                if let time = spotify.lastRead { Hint("Última consulta · " + LocalDate.label(time)) }
                ActionButton("Desconectar Spotify", "trash", dangerous: true) {
                    store.ask("Desconectar?", "Apagar o token deste iPhone.", action: "Desconectar", destructive: true) { spotify.disconnect() }
                }
            }
            if spotify.busy { ProgressView() }
            if !spotify.status.isEmpty { Hint(spotify.status, color: Palette.cyan) }
            if let url = URL(string: "https://www.spotify.com/account/apps/") { Link("Revogar no Spotify", destination: url) }
        }.onAppear { spotify.restore() }.onDisappear { spotify.cancel() }
    }
    private func control(_ cmd: SpotifyClient.Command?) {
        guard store.isEnabled(.spotify) else { return }
        spotify.control(cmd) { outcome in
            store.update { $0.record(Trace(tool: .spotify, result: outcome, approved: true, disclosure: .spotify)) }
        }
    }
}
#endif
