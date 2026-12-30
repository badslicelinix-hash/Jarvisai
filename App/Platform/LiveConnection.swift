#if os(iOS)
import Foundation

/// Este cliente recebe um token de uso único. A chave permanente não passa pelo WebSocket.
@MainActor protocol LiveClient: AnyObject {
    var onEvent: ((LiveWire.Event) -> Void)? { get set }
    var onError: ((AssistantError) -> Void)? { get set }
    func connect(preferences: Preferences, token: String) async throws
    func send(_ packets: [Data]) throws
    func close()
}

@MainActor final class LiveConnection: LiveClient {
    var onEvent: ((LiveWire.Event) -> Void)?
    var onError: ((AssistantError) -> Void)?
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var reader: Task<Void, Never>?
    private var writer: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var queue: [Data] = []
    private var generation = UUID()

    static func socketRequest(token: String) throws -> URLRequest {
        guard token.hasPrefix("auth_tokens/"), token.count < 8192, token.utf8.allSatisfy({ (33...126).contains($0) }),
              let url = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContentConstrained")
        else { throw AssistantError.unauthorized }
        var request = URLRequest(url: url)
        request.setValue("Token " + token, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 25
        return request
    }

    func connect(preferences: Preferences, token: String) async throws {
        close()
        let id = generation
        let request = try Self.socketRequest(token: token)
        let config = GoogleTransport.configuration()
        config.timeoutIntervalForResource = 1800
        config.timeoutIntervalForRequest = 125
        let session = URLSession(configuration: config, delegate: GoogleTransport(), delegateQueue: nil)
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 4_000_000
        self.session = session
        self.socket = socket
        socket.resume()
        timeout = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 18_000_000_000)
            guard !Task.isCancelled, let self, self.generation == id else { return }
            self.socket?.cancel(with: .goingAway, reason: nil)
        }
        do {
            try await socket.send(.string(String(decoding: try LiveWire.setup(preferences), as: UTF8.self)))
            let events = try Self.decode(await socket.receive())
            guard id == generation, !Task.isCancelled else { throw CancellationError() }
            guard events.contains(.ready) else { throw AssistantError.rejected }
            timeout?.cancel()
            timeout = nil
        } catch {
            if id == generation { close() }
            if Task.isCancelled { throw CancellationError() }
            throw (error as? AssistantError) ?? .network
        }

        reader = Task { @MainActor [weak self] in
            do {
                while !Task.isCancelled {
                    let events = try Self.decode(await socket.receive())
                    guard let self, self.generation == id, !Task.isCancelled else { return }
                    for event in events where self.generation == id { self.onEvent?(event) }
                }
            } catch {
                guard let self, self.generation == id, !Task.isCancelled else { return }
                self.signal((error as? AssistantError) ?? .network)
            }
        }
    }

    private static func decode(_ message: URLSessionWebSocketTask.Message) throws -> [LiveWire.Event] {
        switch message {
        case .data(let data): return try LiveWire.events(data)
        case .string(let text): return try LiveWire.events(Data(text.utf8))
        @unknown default: throw AssistantError.malformed
        }
    }

    /// Uma fila serial preserva activityStart → áudio → activityEnd. Nunca retransmite voz antiga.
    func send(_ packets: [Data]) throws {
        if packets.isEmpty { return }
        guard let socket, queue.count + packets.count < 48 else { throw AssistantError.network }
        queue.append(contentsOf: packets)
        if writer != nil { return }
        let id = generation
        writer = Task { @MainActor [weak self] in
            do {
                while let self, self.generation == id, !Task.isCancelled, !self.queue.isEmpty {
                    let packet = self.queue.removeFirst()
                    try await socket.send(.string(String(decoding: packet, as: UTF8.self)))
                }
                if self?.generation == id { self?.writer = nil }
            } catch {
                guard let self, self.generation == id, !Task.isCancelled else { return }
                self.signal(.network)
            }
        }
    }

    private func signal(_ failure: AssistantError) {
        // O consumidor pode fechar esta conexão ao iniciar a recuperação.
        let id = generation
        onError?(failure)
        if id == generation { close() }
    }

    func close() {
        generation = UUID()
        timeout?.cancel()
        reader?.cancel()
        writer?.cancel()
        timeout = nil
        reader = nil
        writer = nil
        queue.removeAll()
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
    }
}
#endif
