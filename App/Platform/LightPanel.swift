#if os(iOS)
import SwiftUI
import Foundation

/// HTTPS com host e entidade selecionados explicitamente. Nunca repete um POST de controle.
struct HomeAssistantClient {
    let origin: URL
    let token: String
    init(server: String, token: String) throws {
        self.origin = try LightConfiguration.validatedServer(server)
        guard !token.isEmpty, token.count < 8192, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw AssistantError.unauthorized }
        self.token = token
    }

    private func request(_ path: String, body: Data? = nil) async throws -> Data {
        try Task.checkCancellation()
        var request = URLRequest(url: origin.appendingPathComponent("api").appendingPathComponent(path))
        request.httpMethod = body == nil ? "GET" : "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let config = GoogleTransport.configuration()
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: GoogleTransport(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AssistantError.network }
        if http.statusCode == 401 || http.statusCode == 403 { throw AssistantError.devicePermission }
        guard (200..<300).contains(http.statusCode), data.count <= 10_000_000 else { throw AssistantError.unavailable }
        return data
    }

    func lights() async throws -> [LightSnapshot] {
        struct Envelope: Decodable {
            let value: LightSnapshot?
            init(from decoder: Decoder) throws { value = try? LightSnapshot(from: decoder) }
        }
        let data = try await request("states")
        let states = try JSONDecoder().decode([Envelope].self, from: data).compactMap(\.value)
        var seen = Set<String>()
        return states.filter { LightBinding.validID($0.id) && seen.insert($0.id).inserted }.sorted { $0.name < $1.name }
    }

    func state(_ id: String) async throws -> LightSnapshot {
        guard LightBinding.validID(id) else { throw AssistantError.unsupportedLight }
        let value = try JSONDecoder().decode(LightSnapshot.self, from: await request("states/" + id))
        guard value.id == id else { throw AssistantError.uncertain }
        return value
    }

    func send(_ action: LightAdjustment, using state: LightSnapshot) async throws {
        let data = try state.payload(action)
        _ = try await request(action.scene == .off ? "services/light/turn_off" : "services/light/turn_on", body: data)
    }
}

struct LightPanel: View {
    @ObservedObject var store: AssistantStore
    @State private var server = ""
    @State private var token = ""
    @State private var statuses: [String: LightSnapshot] = [:]
    @State private var selected = Set<String>()
    @State private var states: [String: DeviceActionState] = [:]
    @State private var operation: Task<Void, Never>?
    @State private var status = ""
    @State private var working = false
    @State private var lastRead: Date?
    @Environment(\.scenePhase) private var phase
    static var vault: KeyVault { KeyVault(service: (Bundle.main.bundleIdentifier ?? "app.jarvis.local") + ".home") }
    private var config: LightConfiguration { store.db.hub.lights }
    private var enabled: [LightBinding] { config.lights.filter(\.enabled) }
    private var groups: [String] {
        Array(Set(enabled.flatMap { [$0.room, $0.group] }.filter { !$0.trimmed.isEmpty })).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            TextField("https://seu-servidor:8123", text: $server).textInputAutocapitalization(.never).autocorrectionDisabled().formField()
            SecureField(config.server.isEmpty ? "Token de longa duração" : "Substituir token", text: $token)
                .privacySensitive().textInputAutocapitalization(.never).autocorrectionDisabled().formField()
            Hint("Use um servidor seu com certificado confiável. Para descobrir lâmpadas, a API retorna os estados da instalação. O app descarta as outras entidades.")
            ActionButton(config.server.isEmpty ? "Testar e conectar" : "Atualizar dispositivos", "arrow.clockwise") { connect() }.disabled(working)
            if working { ProgressView() }
            if !status.isEmpty { Hint(status, color: Palette.cyan) }
            if let date = config.synced { Hint("Última consulta completa · " + LocalDate.label(date)) }
            if !config.server.isEmpty {
                Eyebrow("Permissões por dispositivo")
                ForEach(config.lights) { light in row(light) }
                if !enabled.isEmpty {
                    Eyebrow("Escolher destino")
                    Button("Todas as luzes autorizadas") { selected = Set(enabled.map(\.id)) }
                    ForEach(groups, id: \.self) { group in
                        Button(group) { selected = Set(enabled.filter { $0.group == group || $0.room == group }.map(\.id)) }
                    }
                    SceneEditor(value: $store.lightDraft)
                    ActionButton("Revisar \(selected.count) luz(es)", "lightbulb") { review() }.disabled(working || selected.isEmpty)
                }
                ActionButton("Desconectar Home Assistant", "trash", dangerous: true) {
                    store.ask("Desconectar?", "Apaga o token local e as permissões das lâmpadas. Revogue o token no perfil do Home Assistant para invalidá-lo no servidor.", action: "Desconectar", destructive: true) {
                        do {
                            cancel()
                            try Self.vault.erase()
                            store.update { $0.hub.lights = LightConfiguration() }
                            server = ""; selected = []; statuses = [:]; states = [:]; status = "Desconectado."
                        } catch { store.notify(AssistantError.storage.message, warning: true) }
                    }
                }.disabled(working)
            }
        }.onAppear { server = config.server; selectMatches() }.onDisappear { cancel() }
            .onChange(of: phase) { _, value in if value != .active { cancel() } }
    }

    private func row(_ item: LightBinding) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(item.name, isOn: bind(item, \.enabled))
            Hint(item.id + " · " + (statuses[item.id]?.summary ?? "Atualize para consultar"))
            if let action = states[item.id] { Hint(action.rawValue, color: action == .confirmed ? Palette.mint : Palette.warning) }
            if item.enabled {
                TextField("Cômodo", text: bind(item, \.room)).formField()
                TextField("Grupo", text: bind(item, \.group)).formField()
                Toggle("Selecionar", isOn: Binding(get: { selected.contains(item.id) }, set: { on in
                    if on { selected.insert(item.id) } else { selected.remove(item.id) }
                }))
            }
        }.padding(15).panel().disabled(working)
    }

    private func bind<T>(_ item: LightBinding, _ path: WritableKeyPath<LightBinding, T>) -> Binding<T> {
        Binding(get: { config.lights.first(where: { $0.id == item.id })?[keyPath: path] ?? item[keyPath: path] }, set: { new in
            store.update { db in
                guard let i = db.hub.lights.lights.firstIndex(where: { $0.id == item.id }) else { throw AssistantError.stale }
                if let value = new as? String, !value.isEmpty { _ = try ContentGuard.clean(value, limit: 80) }
                db.hub.lights.lights[i][keyPath: path] = new
            }
            selected = selected.intersection(Set(enabled.map(\.id)))
        })
    }

    private func selectMatches() {
        let query = store.lightQuery
        guard !query.isEmpty else { return }
        selected = Set(enabled.filter { light in
            [light.name, light.room, light.group].contains { !$0.trimmed.isEmpty && query.contains($0.spokenWords) }
        }.map(\.id))
        if query.contains("todas") { selected = Set(enabled.map(\.id)) }
    }

    private func connect() {
        let host = server.trimmed
        guard (try? LightConfiguration.validatedServer(host)) != nil else { store.notify("Use uma origem HTTPS sem usuário, caminho ou consulta.", warning: true); return }
        let newToken = token.trimmed
        token = ""
        store.ask("Conectar a este servidor?", host + "\nSomente autorize se você reconhece a instalação. O token irá no cabeçalho e ficará no Keychain deste dispositivo.", action: "Conectar") {
            working = true
            operation = Task { @MainActor in
                defer { working = false }
                do {
                    let stored = config.server == host ? try Self.vault.read() : nil
                    let candidate = newToken.isEmpty ? (stored ?? "") : newToken
                    let client = try HomeAssistantClient(server: host, token: candidate)
                    let lights = try await client.lights()
                    try Task.checkCancellation()
                    guard store.isEnabled(.lights) else { throw AssistantError.disabled }
                    let old = try Self.vault.read()
                    try Self.vault.save(candidate)
                    let records: [LightBinding] = lights.map { light in
                        if host == config.server, let previous = config.lights.first(where: { $0.id == light.id }) { return previous }
                        return LightBinding(id: light.id, name: light.name.limited(100))
                    }
                    guard store.update({ $0.hub.lights = LightConfiguration(server: host, lights: records, synced: Date()) }) else {
                        if let old { try Self.vault.save(old) } else { try Self.vault.erase() }
                        throw AssistantError.storage
                    }
                    statuses = Dictionary(uniqueKeysWithValues: lights.map { ($0.id, $0) })
                    states = [:]; selected = []; selectMatches(); lastRead = Date()
                    status = "\(lights.count) luz(es) encontradas. Revise as permissões."
                } catch {
                    if !Task.isCancelled { status = "Sem conexão confirmada. Confira HTTPS, token e acesso à rede local." }
                }
            }
        }
    }

    private func review() {
        let items = enabled.filter { selected.contains($0.id) }
        guard server.trimmed == config.server && !items.isEmpty else { store.notify("Atualize os dispositivos antes de enviar.", warning: true); return }
        let action = store.lightDraft
        let host = config.server
        let info = action.summary + "\n" + items.map { $0.name + " · " + $0.id }.joined(separator: "\n")
        store.ask("Aplicar iluminação?", info + "\nA confirmação depende do estado devolvido por cada luz.", action: "Enviar ajuste") {
            working = true
            operation = Task { @MainActor in
                defer { working = false }
                guard let key = try? Self.vault.read(), let client = try? HomeAssistantClient(server: host, token: key) else {
                    status = "Conecte novamente o Home Assistant."; return
                }
                for item in items {
                    guard !Task.isCancelled, store.isEnabled(.lights), config.server == host, enabled.contains(item) else { return }
                    states[item.id] = .requested
                    do {
                        let initial = try await client.state(item.id)
                        guard initial.online else { throw AssistantError.unsupportedLight }
                        _ = try initial.payload(action)
                        if !initial.confirms(action) {
                            try Task.checkCancellation()
                            guard enabled.contains(item) && store.isEnabled(.lights) && host == config.server else { return }
                            states[item.id] = .sent
                            try await client.send(action, using: initial)
                            states[item.id] = .accepted
                            try await Task.sleep(nanoseconds: 800_000_000)
                        }
                        let final = try await client.state(item.id)
                        try Task.checkCancellation()
                        statuses[item.id] = final
                        states[item.id] = final.confirms(action) ? .confirmed : .unknown
                    } catch {
                        if Task.isCancelled { return }
                        states[item.id] = states[item.id] == .requested ? .offline : .unknown
                    }
                    let outcome: Outcome = states[item.id] == .confirmed ? .ok : .failed
                    store.update { $0.record(Trace(tool: .lights, result: outcome, approved: true, disclosure: .light)) }
                }
                let confirmed = items.filter { states[$0.id] == .confirmed }.count
                status = "\(confirmed) de \(items.count) luz(es) confirmadas pelo Home Assistant."
            }
        }
    }
    private func cancel() {
        token = ""
        operation?.cancel()
        operation = nil
        if working { status = "Operação interrompida. Consulte o estado antes de repetir." }
        working = false
    }
}
#endif
