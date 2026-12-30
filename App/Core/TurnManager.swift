import Foundation

/// Relógio monotônico injetado. O componente não grava áudio e não depende de AVFoundation.
struct TurnManager: Equatable {
    enum Phase: String, Codable {
        case idle, listening, userPaused = "user_paused", processing, speaking, interrupted, error

        var title: String {
            switch self {
            case .idle: return "Em espera"
            case .listening: return "Estou ouvindo"
            case .userPaused: return "Pode continuar"
            case .processing: return "Pensando…"
            case .speaking: return "Falando"
            case .interrupted: return "Ouvindo de novo"
            case .error: return "Sessão interrompida"
            }
        }
    }

    struct Timing: Equatable {
        var silence: Double
        var thresholdDB: Double
        var manual: Bool

        init(silence: Double = 2.5, thresholdDB: Double = -40, manual: Bool = false) {
            self.silence = max(2.15, min(6, silence.isFinite ? silence : 2.5))
            self.thresholdDB = max(-62, min(-18, thresholdDB.isFinite ? thresholdDB : -40))
            self.manual = manual
        }
    }

    enum Event: Equatable {
        case begin, interrupt, submit, none
    }

    private(set) var phase: Phase = .idle
    private(set) var partial = ""
    private(set) var hasSpeech = false
    private(set) var interruptions = 0
    private(set) var resumedPauses = 0
    private(set) var submitted = 0
    private(set) var manualSubmissions = 0
    private(set) var audioGaps = 0
    private(set) var quickResumptions = 0
    private var lastAutoSubmit: Double?
    private var lastSpeech: Double?
    private var candidateStart: Double?
    private var lastFrame: Double?
    private var lastClock = 0.0
    var timing: Timing

    init(timing: Timing = Timing()) { self.timing = timing }

    mutating func start() {
        clearTurn()
        lastClock = 0
        lastAutoSubmit = nil
        phase = .listening
    }

    mutating func stop(failed: Bool = false) {
        clearTurn()
        phase = failed ? .error : .idle
    }

    private mutating func clearTurn() {
        partial = ""
        hasSpeech = false
        lastSpeech = nil
        candidateStart = nil
        lastFrame = nil
    }

    static func seemsIncomplete(_ text: String) -> Bool {
        let words = text.spokenWords
        let pauses = ["e", "hum", "humm", "hm", "um", "ahn", "ah", "ha", "entao",
                      "tipo", "assim", "bom", "pera", "deixa eu pensar", "como e que fala",
                      "como se diz", "deixa eu ver", "so um momento", "so um segundo",
                      "como e mesmo", "quer dizer", "na verdade", "estou pensando"]
        let open = ["para", "pra", "que", "quando", "mas", "sobre", "com", "ou",
                    "porque", "de", "do", "quero", "preciso", "gostaria", "minha", "uma"]
        return (pauses + open).contains { words == $0 || words.hasSuffix(" " + $0) }
    }

    var wait: Double {
        if ["e", "hum", "humm", "hm", "ahn", "ah", "entao", "deixa eu pensar", "como e que fala"].contains(partial.spokenWords) {
            return .infinity
        }
        if Self.seemsIncomplete(partial) { return max(5.8, timing.silence + 2.8) }
        if partial.isEmpty { return max(3.1, timing.silence) }
        return timing.silence
    }

    /// Hipóteses finais do Speech não encerram o turno. A decisão vem do silêncio ou do botão.
    mutating func hypothesis(_ text: String, at seconds: Double) {
        guard phase == .listening || phase == .userPaused || phase == .interrupted,
              seconds.isFinite, hasSpeech else { return }
        let clean = text.trimmed.limited(5000)
        guard !clean.isEmpty, clean != partial else { return }
        let changed = clean.spokenWords != partial.spokenWords
        partial = clean
        // Uma revisão tardia de pontuação não deve manter o turno aberto para sempre.
        if changed, let last = lastSpeech, seconds - last < 0.75 {
            lastSpeech = max(last, seconds)
        }
    }

    /// Usado pelo microfone. Se o dispositivo deixou de entregar amostras, o período perdido
    /// não é evidência de silêncio. Testes temporais também podem fornecer níveis contínuos via observe.
    mutating func observeFrame(db: Double, at seconds: Double) -> Event {
        if let previous = lastFrame, let voice = lastSpeech, hasSpeech, seconds.isFinite, db.isFinite,
           seconds - previous > 0.35 {
            lastSpeech = min(seconds, voice + seconds - previous)
            audioGaps += 1
        }
        return observe(db: db, at: seconds)
    }

    /// Requer voz sustentada durante 50 ms, ou 130 ms ao interromper a reprodução.
    /// Um único pico não abre um turno.
    mutating func observe(db: Double, at seconds: Double) -> Event {
        guard phase != .idle && phase != .error && seconds.isFinite && seconds >= lastClock && db.isFinite
        else { return .none }
        lastClock = seconds
        if let last = lastFrame, seconds - last > 0.35 { candidateStart = nil }
        lastFrame = seconds
        let isReply = phase == .speaking || phase == .processing
        let gate = timing.thresholdDB + (phase == .speaking ? 7 : 0)
        if db >= gate {
            if candidateStart == nil { candidateStart = seconds }
            let sustained = seconds - (candidateStart ?? seconds)
            if !hasSpeech, sustained < (isReply ? 0.13 : 0.05) { return .none }
            let justOpened = !hasSpeech
            if justOpened, let submittedAt = lastAutoSubmit {
                if seconds - submittedAt <= 1.5 { quickResumptions += 1 }
                lastAutoSubmit = nil
            }
            if phase == .userPaused { resumedPauses += 1 }
            lastSpeech = seconds
            hasSpeech = true
            if isReply {
                partial = ""
                phase = .interrupted
                interruptions += 1
                return .interrupt
            }
            phase = .listening
            return justOpened ? .begin : .none
        }
        candidateStart = nil
        guard hasSpeech, let last = lastSpeech, !isReply else { return .none }
        let silent = seconds - last
        if silent >= wait && !timing.manual { return submit(manual: false) }
        if silent >= 0.32 { phase = .userPaused }
        return .none
    }

    @discardableResult
    mutating func submit(manual: Bool = true) -> Event {
        guard hasSpeech, [.listening, .interrupted, .userPaused].contains(phase) else { return .none }
        hasSpeech = false
        candidateStart = nil
        submitted += 1
        if manual { manualSubmissions += 1 }
        lastAutoSubmit = manual ? nil : lastClock
        phase = .processing
        return .submit
    }

    mutating func willSpeak() {
        guard phase == .processing else { return }
        clearTurn()
        phase = .speaking
    }

    mutating func replyFinished() {
        guard phase == .processing || phase == .speaking else { return }
        clearTurn()
        phase = .listening
    }

    /// Contadores de calibração, sem hipótese, amostra de áudio ou data de gravação.
    struct Metrics: Equatable {
        let automatic: Int
        let manual: Int
        let pauses: Int
        let interruptions: Int
        let quickResumptions: Int
        let gaps: Int
    }
    var metrics: Metrics {
        Metrics(automatic: submitted - manualSubmissions, manual: manualSubmissions, pauses: resumedPauses,
                interruptions: interruptions, quickResumptions: quickResumptions, gaps: audioGaps)
    }
}

/// Detecta o nível de áudio em buffers PCM16 little-endian. Usado também nos testes com ondas geradas.
enum PCMLevel {
    static func decibels(_ data: Data) -> Double {
        guard data.count >= 2 else { return -120 }
        var sum = 0.0
        var low: UInt8?
        var samples = 0
        for b in data {
            if let first = low {
                let raw = UInt16(first) | (UInt16(b) << 8)
                let v = Double(Int16(bitPattern: raw)) / 32768
                sum += v * v
                samples += 1
                low = nil
            } else { low = b }
        }
        return 10 * log10(max(1e-12, sum / Double(max(1, samples))))
    }
}
