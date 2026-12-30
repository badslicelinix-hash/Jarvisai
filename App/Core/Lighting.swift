import Foundation

struct LightConfiguration: Equatable, Codable {
    var server = ""
    var lights: [LightBinding] = []
    var synced: Date?

    static func validatedServer(_ input: String) throws -> URL {
        guard let url = URLComponents(string: input.trimmed), url.scheme == "https", let hostname = url.host,
              !hostname.isEmpty, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/", let endpoint = url.url else { throw AssistantError.invalidValue }
        return endpoint
    }
}

struct LightBinding: Identifiable, Equatable, Codable {
    var id: String
    var name: String
    var room = ""
    var group = ""
    var enabled = false
    static func validID(_ input: String) -> Bool {
        input.hasPrefix("light.") && (7...160).contains(input.count) &&
        input.dropFirst(6).utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
    }
}

enum LightScene: String, CaseIterable, Equatable, Codable {
    case off = "Apagar", on = "Acender", brightness = "Brilho", color = "Cor", warm = "Luz quente", cinema = "Filme", night = "Descanso"
}
struct LightAdjustment: Equatable, Codable {
    var scene: LightScene = .on
    var tint: TintChoice = .blue
    var brightness = 70
    var kelvin = 3000
    var rgb: [Int] {
        switch tint {
        case .cyan: return [0, 210, 255]
        case .blue: return [0, 0, 255]
        case .violet: return [145, 0, 255]
        case .mint: return [0, 255, 100]
        case .amber: return [255, 135, 0]
        case .white: return [255, 255, 255]
        case .rose: return [255, 40, 130]
        }
    }
    var targetBrightness: Int? {
        switch scene {
        case .off, .on: return nil
        case .night: return 10
        case .cinema: return 20
        default: return brightness
        }
    }
    var summary: String {
        var label = scene.rawValue
        if scene == .color { label += " · " + tint.rawValue }
        if scene == .warm { label += " · \(kelvin) K" }
        if let pct = targetBrightness { label += " · \(pct)%" }
        return label
    }
}

enum DeviceActionState: String, Equatable {
    case requested = "Solicitado", sent = "Enviado", accepted = "Aceito", confirmed = "Confirmado"
    case unknown = "Sem confirmação", offline = "Indisponível"
}

struct LightSnapshot: Equatable, Decodable, Identifiable {
    struct Attributes: Equatable, Decodable {
        var friendly_name: String?
        var brightness: Int?
        var supported_color_modes: [String]?
        var rgb_color: [Int]?
        var color_temp_kelvin: Int?
        var min_color_temp_kelvin: Int?
        var max_color_temp_kelvin: Int?
    }
    let entity_id: String
    let state: String
    let attributes: Attributes
    var id: String { entity_id }
    var online: Bool { state == "on" || state == "off" }
    var name: String { attributes.friendly_name ?? id }
    var modes: [String] { attributes.supported_color_modes ?? [] }
    var supportsColor: Bool { modes.contains { ["hs", "xy", "rgb", "rgbw", "rgbww"].contains($0) } }
    var supportsBrightness: Bool { modes.contains { ["brightness", "color_temp", "white", "hs", "xy", "rgb", "rgbw", "rgbww"].contains($0) } }
    var summary: String {
        if !online { return "Sem resposta" }
        if state == "off" { return "Apagada" }
        var text = "Acesa"
        if let level = attributes.brightness { text += " · \(Int((Double(level) / 2.55).rounded()))%" }
        if let temperature = attributes.color_temp_kelvin { text += " · \(temperature) K" }
        return text
    }

    struct Body: Encodable {
        var entity_id: String
        var brightness_pct: Int?
        var rgb_color: [Int]?
        var color_temp_kelvin: Int?
    }

    func payload(_ action: LightAdjustment) throws -> Data {
        guard online && LightBinding.validID(id) else { throw AssistantError.unsupportedLight }
        var result = Body(entity_id: id)
        if let b = action.targetBrightness {
            guard (1...100).contains(b), supportsBrightness else { throw AssistantError.unsupportedLight }
            result.brightness_pct = b
        }
        if action.scene == .color {
            guard supportsColor else { throw AssistantError.unsupportedLight }
            result.rgb_color = action.rgb
        } else if action.scene == .warm {
            let low = max(1000, attributes.min_color_temp_kelvin ?? 2000)
            let high = min(10000, attributes.max_color_temp_kelvin ?? 6500)
            guard modes.contains("color_temp"), low <= high, action.kelvin >= low && action.kelvin <= high
            else { throw AssistantError.unsupportedLight }
            result.color_temp_kelvin = action.kelvin
        }
        return try JSONEncoder().encode(result)
    }

    func confirms(_ action: LightAdjustment) -> Bool {
        guard online else { return false }
        if action.scene == .off { return state == "off" }
        guard state == "on" else { return false }
        if let expected = action.targetBrightness {
            guard let actual = attributes.brightness, abs(Double(actual) - Double(expected) * 2.55) <= 5.2 else { return false }
        }
        if action.scene == .warm {
            guard let value = attributes.color_temp_kelvin, abs(Double(value) - Double(action.kelvin)) <= 100 else { return false }
        }
        if action.scene == .color {
            guard let rgb = attributes.rgb_color, rgb.count == 3 else { return false }
            return zip(rgb, action.rgb).allSatisfy { abs(Double($0.0) - Double($0.1)) < 20 }
        }
        return true
    }
}
