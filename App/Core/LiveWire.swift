import Foundation

/// Pacotes BidiGenerateContent. O emissor transporta o token efêmero em Authorization.
enum LiveWire {
    typealias Empty = GeminiWire.Empty

    struct Setup: Encodable {
        let model: String
        let generationConfig: Generation
        let systemInstruction: GeminiWire.Content
        let inputAudioTranscription = ["languageCodes": ["pt-BR"]]
        let outputAudioTranscription = Empty()
        let realtimeInputConfig = RealtimeConfig()

        struct RealtimeConfig: Encodable {
            let automaticActivityDetection = ["disabled": true]
            let activityHandling = "START_OF_ACTIVITY_INTERRUPTS"
        }

        struct Generation: Encodable {
            let responseModalities = ["AUDIO"]
            let speechConfig: [String: [String: [String: String]]]
        }
    }

    struct Input: Encodable {
        var activityStart: Empty?
        var activityEnd: Empty?
        var audio: GeminiWire.Blob?
    }

    struct Server: Decodable {
        struct Transcript: Decodable { let text: String? }
        struct ServerContent: Decodable {
            var inputTranscription: Transcript?
            var interimInputTranscription: Transcript?
            var outputTranscription: Transcript?
            var modelTurn: GeminiWire.Content?
            var interrupted: Bool?
            var turnComplete: Bool?
            var waitingForInput: Bool?
            var interactionStatus: String?
        }
        var setupComplete: Empty?
        var serverContent: ServerContent?
        var goAway: Empty?
        var error: Empty?
    }

    enum Event: Equatable {
        case ready, transcript(String), partial(String), reply(String), sound(Data)
        case interrupted, finished, reconnect
    }

    static func setup(_ p: Preferences) throws -> Data {
        guard GeminiWire.validModel(p.liveModel), (1...55).contains(p.voice.count),
              p.voice.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            throw AssistantError.badModel
        }
        let speech = ["voiceConfig": ["prebuiltVoiceConfig": ["voiceName": p.voice]]]
        let prompt = AIQuery(text: "", preferences: p).systemPrompt + "\nFale em português do Brasil. Espere a pessoa terminar e responda em frases curtas. Esta sessão é apenas conversacional."
        let config = Setup(model: "models/" + p.liveModel, generationConfig: .init(speechConfig: speech),
                           systemInstruction: .init(parts: [.init(text: prompt)]))
        return try JSONEncoder().encode(["setup": config])
    }

    static func start() throws -> Data {
        try JSONEncoder().encode(["realtimeInput": Input(activityStart: Empty())])
    }

    static func audio(_ pcm: Data) throws -> Data {
        guard !pcm.isEmpty && pcm.count % 2 == 0 && pcm.count <= 64_000 else { throw AssistantError.malformed }
        let blob = GeminiWire.Blob(mimeType: "audio/pcm;rate=16000", data: pcm)
        return try JSONEncoder().encode(["realtimeInput": Input(audio: blob)])
    }

    static func end() throws -> Data {
        try JSONEncoder().encode(["realtimeInput": Input(activityEnd: Empty())])
    }

    static func events(_ packet: Data) throws -> [Event] {
        guard packet.count <= 4_000_000,
              let server = try? JSONDecoder().decode(Server.self, from: packet) else {
            throw AssistantError.malformed
        }
        if server.error != nil { throw AssistantError.rejected }
        var events: [Event] = []
        if server.setupComplete != nil { events.append(.ready) }
        if let frame = server.serverContent {
            if frame.interrupted == true { events.append(.interrupted) }
            if let text = frame.interimInputTranscription?.text { events.append(.partial(text)) }
            if let text = frame.inputTranscription?.text { events.append(.transcript(text)) }
            if frame.interrupted != true {
                if let text = frame.outputTranscription?.text { events.append(.reply(text)) }
                for part in frame.modelTurn?.parts ?? [] where part.thought != true {
                    guard let audio = part.inlineData else { continue }
                    let mime = audio.mimeType.lowercased().replacingOccurrences(of: " ", with: "")
                    guard ["audio/pcm", "audio/pcm;rate=24000"].contains(mime), audio.data.count % 2 == 0 else {
                        throw AssistantError.malformed
                    }
                    if !audio.data.isEmpty { events.append(.sound(audio.data)) }
                }
            }
            if (frame.turnComplete == true && frame.interactionStatus != "IN_PROGRESS") || frame.waitingForInput == true {
                events.append(.finished)
            }
        }
        if server.goAway != nil { events.append(.reconnect) }
        return events
    }
}

/// Um pré-buffer de 280 ms preserva a primeira sílaba durante a detecção de voz.
/// O conteúdo existe somente em memória e é descartado ao encerrar a sessão.
struct LiveInputBuffer {
    private var preRoll = Data()
    private(set) var active = false
    private let capacity = 8960 // 16.000 × 2 × 0,28

    mutating func frames(pcm: Data, event: TurnManager.Event) throws -> [Data] {
        var packets: [Data] = []
        if event == .begin || event == .interrupt {
            if !active {
                packets.append(try LiveWire.start())
                if !preRoll.isEmpty { packets.append(try LiveWire.audio(preRoll)) }
                preRoll.removeAll()
                active = true
            }
        }
        if active {
            if !pcm.isEmpty { packets.append(try LiveWire.audio(pcm)) }
            if event == .submit {
                packets.append(try LiveWire.end())
                active = false
            }
        } else if !pcm.isEmpty {
            preRoll.append(pcm)
            if preRoll.count > capacity { preRoll = Data(preRoll.suffix(capacity)) }
        }
        return packets
    }
}

/// O servidor pode fechar um turno antes que o alto-falante termine de reproduzir os buffers.
/// A chegada de uma nova fala nessa janela não deve consumir o fim do turno seguinte.
struct LiveResponseGate {
    private(set) var awaiting = false
    private(set) var serverComplete = false
    private(set) var ignoringOldFinish = false
    private var lastPacket = 0.0

    mutating func start(at now: Double) {
        awaiting = true
        serverComplete = false
        lastPacket = now
    }

    mutating func interrupt() {
        if awaiting { ignoringOldFinish = !serverComplete }
        awaiting = false
        serverComplete = false
    }

    mutating func received(at now: Double) -> Bool {
        guard awaiting, !serverComplete else { return false }
        // Os pacotes de saída do próximo turno chegam em ordem no mesmo WebSocket.
        ignoringOldFinish = false
        lastPacket = now
        return true
    }

    mutating func finish(at now: Double) {
        if ignoringOldFinish { ignoringOldFinish = false; return }
        guard awaiting else { return }
        serverComplete = true
        lastPacket = now
    }

    mutating func takeIfDrained(pendingAudio: Int) -> Bool {
        guard awaiting, serverComplete, pendingAudio == 0 else { return false }
        awaiting = false
        serverComplete = false
        return true
    }

    func expired(at now: Double) -> Bool {
        awaiting && now - lastPacket > (serverComplete ? 120 : 45)
    }
}
