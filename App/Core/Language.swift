import Foundation

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalizedPT: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
            .lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    var spokenWords: String {
        normalizedPT.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
    func limited(_ count: Int) -> String { String(prefix(count)) }
}

/// Defesa complementar, nunca uma promessa de identificar todos os dados sensíveis.
enum ContentGuard {
    static func privateText(_ text: String) -> Bool {
        let lower = text.normalizedPT
        let markers = ["aiza", "aq.", "sk-proj-", "sk-ant-", "-----begin ", "bearer ", "x-goog-api-key",
                       "api_key=", "api-key:", "token=", "access_token", "minha senha", "senha:",
                       "senha e ", "senha=", "chave de api", "chave da api", "meu pin", "password:",
                       "cvv:", "codigo de seguranca", "secret_key", "private key"]
        if markers.contains(where: { lower.contains($0) }) { return true }
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            if word.count >= 32 && word.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) })
                && word.contains(where: { $0.isNumber }) && word.contains(where: { $0.isLetter }) {
                return true
            }
        }
        var digits = 0
        for char in text {
            if char.isNumber { digits += 1 }
            else if !" -.".contains(char) { digits = 0 }
            if digits >= 13 { return true }
        }
        return false
    }

    static func clean(_ text: String, limit: Int = 300) throws -> String {
        let value = text.trimmed
        guard !value.isEmpty else { throw AssistantError.empty }
        guard value.count <= limit else { throw AssistantError.tooLong(limit) }
        guard !privateText(value) else { throw AssistantError.secret }
        return value
    }
}

enum AssistantError: Error, LocalizedError, Equatable {
    case empty, tooLong(Int), secret, unavailable, rejected, quota, network, noContent
    case badModel, malformed, unauthorized, missing, conflict, storage, stale, interrupted
    case noSources, invalidDate, blocked, fileSize, fileType, noText
    case unsupportedVersion, uncertain, needsApproval, disabled, invalidState
    case devicePermission, noCalendar, noDestination
    case invalidProfile, noExercise, prerequisites, invalidValue, noTime, unsupportedLight, invalidBackup

    var errorDescription: String? { message }
    var message: String {
        switch self {
        case .empty: return "Escreva algo antes de continuar."
        case .tooLong(let n): return "Use até \(n) caracteres."
        case .secret: return "O texto parece conter um segredo ou dado sensível. Retire esse trecho antes de continuar."
        case .unavailable: return "Serviço indisponível. As funções locais continuam acessíveis."
        case .rejected: return "O Google recusou a solicitação. Verifique o modelo e os recursos escolhidos."
        case .quota: return "Limite de uso do Gemini atingido. Confira sua cota ou tente mais tarde."
        case .network: return "Não foi possível conectar. Confira a internet ou use o modo local."
        case .noContent: return "O modelo não retornou uma resposta utilizável."
        case .badModel: return "Confira o identificador do modelo e se ele está disponível para sua chave."
        case .malformed: return "A resposta recebida não tem o formato esperado."
        case .unauthorized: return "Confira a chave e as permissões da API no Google AI Studio."
        case .missing: return "Esse item não está mais disponível."
        case .conflict: return "Já existe um item com esse nome. Revise o conteúdo antes de substituir."
        case .storage: return "Falha ao salvar no aparelho. A alteração não foi confirmada."
        case .stale: return "O conteúdo mudou. Revise a etapa novamente."
        case .interrupted: return "A operação foi interrompida."
        case .noSources: return "A pesquisa não retornou fontes verificáveis. Não foi possível confirmar dados atuais."
        case .invalidDate: return "Escolha uma data e hora futuras."
        case .blocked: return "A solicitação foi bloqueada pelos filtros do serviço."
        case .fileSize: return "Este arquivo excede o limite de leitura local."
        case .fileType: return "Use uma imagem, PDF, TXT ou Markdown."
        case .noText: return "Não encontrei texto legível. Tente outra imagem ou um PDF com texto."
        case .unsupportedVersion: return "Esta base exige uma versão mais recente. Os dados foram preservados."
        case .uncertain: return "O resultado ficou incerto. Confira o destino antes de decidir o que fazer."
        case .needsApproval: return "Revise e autorize esta etapa para continuar."
        case .disabled: return "Esta ferramenta está desativada nas configurações."
        case .invalidState: return "Esta ação não está disponível no estado atual."
        case .devicePermission: return "Permissão negada. Revise o acesso nos Ajustes do iPhone."
        case .noCalendar: return "Não encontrei uma lista ou calendário disponível para gravação."
        case .noDestination: return "Não foi possível abrir o destino solicitado."
        case .invalidProfile: return "Confirme peso, altura e idade no perfil de treino. Atualize os dados a cada 90 dias."
        case .noExercise: return "O catálogo não tem exercícios compatíveis. Revise o plano com orientação profissional."
        case .prerequisites: return "Há etapas dependentes. Confira as tarefas anteriores e a ordem de conclusão."
        case .invalidValue: return "Confira os valores e preencha os campos solicitados."
        case .noTime: return "Informe a disponibilidade ou libere um horário antes de planejar."
        case .unsupportedLight: return "Dispositivo indisponível ou sem suporte para esse ajuste. Consulte o estado novamente."
        case .invalidBackup: return "Backup inválido ou inconsistente. Os dados atuais foram preservados."
        }
    }
}

func friendlyError(_ error: Error) -> String {
    if let error = error as? AssistantError { return error.message }
    if error is CancellationError { return AssistantError.interrupted.message }
    return AssistantError.unavailable.message
}

enum LocalDate {
    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let months = ["jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"]
        let i = max(0, min(11, calendar.component(.month, from: date) - 1))
        return "\(calendar.component(.day, from: date)) de \(months[i])"
    }

    static func time(_ date: Date, calendar: Calendar = .current) -> String {
        func pad(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return pad(calendar.component(.hour, from: date)) + ":" + pad(calendar.component(.minute, from: date))
    }

    static func label(_ date: Date) -> String { day(date) + " · " + time(date) }
}
